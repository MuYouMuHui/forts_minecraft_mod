local __MCF_SCOPE = MCFModules.terrain_source -- 本机模块上下文
-- terrain/source.lua —— 地形数据源（缓存原版地面 / 随机波形重新生成）
Terrain.Source = Terrain.Source or {}
local S = Terrain.Source
local Config = Terrain.config
local GridGrid = Grid.Grid
local Util = Grid.Utils
-- 模式：map / wave（wave 下面还按振幅分 small/large/extreme 三档）/ skyisland（空岛）
S.MODE_MAP = "map"
S.MODE_WAVE = "wave"
S.MODE_SKY = "skyisland"
S.mode = S.MODE_MAP
S.waveStyle = "wave"  -- 投票选中的档位：wave_small / wave_large / wave_extreme（wave = 旧默认档）
S.reliefRatio = nil  -- 当前档位的起伏强度（地图高度比例）；nil = 旧振幅倍率口径
S.seed = 0
S.active = false  -- true 时 PlaceBlocks 只认这张表，不再问引擎
S.captured = false  -- 原版地面是否已经缓存完
S.runs = {}  -- [col] = { {startRow, len}, ... }
S.minCol = 0
S.maxCol = 0
S.skyStep = -1
S.stepRow = 1
S.topMin = nil  -- 缓存时每列第一段地面的行号范围（波形生成拿它当基准）
S.topMax = nil
S.depthAvg = 0  -- 缓存时地面平均厚度（格）
S.cellCount = 0  -- 缓存了多少格地面
S.captureState = nil  -- 分帧缓存进度
S.generated = false  -- wave 模式的地形段是否已经算好
-- 空岛布局（起床战争）：[i] = { colMin, colMax, topRow, kind = "team"|"center", index }
S.islands = nil
-- 所有地面段占到的行范围：波形地形可能比原图更高或更深，
-- 铺方块时按这个范围扫，否则高出来的山头会被裁掉。
S.boundTop = nil
S.boundBottom = nil
-- 基础
function S.Reset()
    -- 波形噪声缓存跟着作废：噪声值来自引擎随机流，换局必须重新抽取
    waveNoiseCache = {}
    S.mode = S.MODE_MAP
    S.waveStyle = "wave"
    S.reliefRatio = nil
    S.seed = 0
    S.active = false
    S.captured = false
    S.runs = {}
    S.minCol, S.maxCol = 0, 0
    S.skyStep, S.stepRow = -1, 1
    S.topMin, S.topMax = nil, nil
    S.depthAvg = 0
    S.cellCount = 0
    S.captureState = nil
    S.generated = false
    S.boundTop, S.boundBottom = nil, nil
    S.islands = nil
end
-- 地面段占用的行范围（没有就返回 nil）
function S.Bounds()
    return S.boundTop, S.boundBottom
end
function S.IsActive()
    return S.active == true
end
-- 行号夹紧：所有写进 S.runs 的行号都必须先过这里
function S.ClampRow(row)
    local n = math.floor(tonumber(row) or 0)
    local rows = tonumber(GridGrid.rows) or 0
    if rows < 1 then return 0, true end
    local maxRow = rows - 1
    if n < 0 then
        if Terrain.config.ClampWarn ~= false then
            Util.ErrorRate("srcrowlo", "row " .. tostring(n) .. " clamped to 0")
        end
        return 0, true
    end
    if n > maxRow then
        if Terrain.config.ClampWarn ~= false then
            Util.ErrorRate("srcrowhi", "row " .. tostring(n) .. " clamped to " .. tostring(maxRow))
        end
        return maxRow, true
    end
    return n, false
end
-- 源侧独立方向判定：用已缓存的 runs 顶面行号中位数与地图中线比较
-- 返回 1 / -1 / nil（判不出）。与 Terrain.Sample.ComputeSkyStep 交叉校验用。
function S.DetectSkyStep(cells)
    local rows = tonumber(GridGrid.rows) or 0
    if rows < 2 then return nil end
    local values = {}
    for col = S.minCol, S.maxCol do
        local runs = S.runs[col]
        if runs ~= nil and runs[1] ~= nil then
            local top = tonumber(runs[1].startRow)
            if top ~= nil and top >= 0 and top < rows then
                values[#values + 1] = top
            end
        end
    end
    if #values < 1 then
-- 首次调用（BeginCapture 阶段 S.runs 还是空的）：退回用采样顶点行号，
-- 这样交叉校验在"还没缓存任何地面"时也有意义。
        if type(cells) == "table" then
            for _, cell in pairs(cells) do
                if cell.edge then
                    local r = tonumber(cell.row)
                    if r ~= nil and r >= 0 and r < rows then
                        values[#values + 1] = r
                    end
                end
            end
            if #values > 0 then table.sort(values) end
        end
    end
    if #values < 1 then return nil end
    local n = #values
    local median
    if n % 2 == 1 then
        median = values[(n + 1) / 2]
    else
        median = (values[n / 2] + values[n / 2 + 1]) * 0.5
    end
    local ratio = tonumber(Terrain.config.SkyStepMedianRatio) or 0.1
    if ratio < 0 then ratio = 0 end
    local threshold = math.max(1, rows * ratio)
    local deviation = median - rows * 0.5
    if deviation > threshold then return -1 end
    if deviation < -threshold then return 1 end
    return nil
end
-- 扫描方向：stepRow = -skyStep（skyStep 是"天空在哪一侧"，反过来就是往下走）
local function StepFor(skyStep)
    if skyStep == nil or skyStep == 0 then skyStep = -1 end
    return -skyStep
end
-- 缓存原版地面段（必须在删地形之前跑完）
-- 计算扫描范围，和 PlaceBlocks 里铺方块用的范围保持一致，
local function ComputeRange(cells)
    local margin = math.max(1, math.floor(Config.ScanMargin or 4))
    local minCol, maxCol = GridGrid.columns - 1, 0
    local minRow, maxRow = GridGrid.rows - 1, 0
    for _, cell in pairs(cells) do
        if cell.col ~= nil then
            if cell.col < minCol then minCol = cell.col end
            if cell.col > maxCol then maxCol = cell.col end
        end
        if cell.row ~= nil then
            if cell.row < minRow then minRow = cell.row end
            if cell.row > maxRow then maxRow = cell.row end
        end
    end
    if maxCol < minCol then
        minCol, maxCol = 0, GridGrid.columns - 1
        minRow, maxRow = 0, GridGrid.rows - 1
    end
    if minRow < 0 then minRow = 0 end
    if maxRow < 0 then maxRow = 0 end
    if minRow > GridGrid.rows - 1 then minRow = GridGrid.rows - 1 end
    if maxRow > GridGrid.rows - 1 then maxRow = GridGrid.rows - 1 end
    minCol = math.max(0, minCol - margin)
    maxCol = math.min(GridGrid.columns - 1, maxCol + margin)
    local skyStep = Terrain.Sample.ComputeSkyStep(cells)
-- 地形侧（Sample.ComputeSkyStep）与源侧各算一次方向，不一致时代价极高——
-- stepRow 会用错方向，cache/波形地形整块铺反。这里不静默吞掉：
-- 记一条限频告警，并把"源侧自己的判据"作为最终结果（源侧掌握 runs 真值）。
    local diff = S.DetectSkyStep(cells)
    if diff ~= nil and diff ~= skyStep then
        Util.ErrorRate("skystep", "skyStep mismatch: sample=" .. tostring(skyStep)
            .. " source=" .. tostring(diff) .. " -> using source")
        skyStep = diff
    end
    local startRow, endRow = 0, GridGrid.rows - 1
    if skyStep > 0 then
        startRow = math.min(GridGrid.rows - 1, maxRow + margin)
        endRow = 0
    else
        startRow = math.max(0, minRow - margin)
        endRow = GridGrid.rows - 1
    end
    startRow = S.ClampRow(startRow)
    endRow = S.ClampRow(endRow)
    return minCol, maxCol, startRow, endRow, skyStep
end
-- 开始缓存：只做范围与状态的初始化，真正的活分帧干
function S.BeginCapture(cells)
    if type(cells) ~= "table" then return false end
    if S.captured then return true end
    if type(IsPointInGround) ~= "function" then
-- 引擎没有地面查询：干脆不缓存，直接按旧的一次性铺法走
        return false
    end
    local minCol, maxCol, startRow, endRow, skyStep = ComputeRange(cells)
    S.skyStep = skyStep
    S.stepRow = StepFor(skyStep)
    S.minCol, S.maxCol = minCol, maxCol
    S.runs = {}
    S.cellCount = 0
    S.topMin, S.topMax = nil, nil
    S.depthAvg = 0
    S.captured = false
    S.captureState = {
        cells = cells,
        col = minCol,
        minCol = minCol,
        maxCol = maxCol,
        startRow = startRow,
        endRow = endRow,
    }
    return true
end
-- 缓存一列：从 startRow 沿 stepRow 走到 endRow，遇到地面就攒一段
local function CaptureColumn(col, startRow, endRow, stepRow, cacheStride)
    local runs = {}
    local count = 0
    local current = nil
    if GridGrid.rows >= 1 then
        local lo = 0
        local hi = GridGrid.rows - 1
        startRow = math.max(lo, math.min(hi, math.floor(tonumber(startRow) or lo)))
        endRow = math.max(lo, math.min(hi, math.floor(tonumber(endRow) or hi)))
    end
    if stepRow == nil or stepRow == 0 then stepRow = 1 end
    local row = startRow
-- 方向必须与两端一致，否则 startRow > endRow 时 stepRow = +1 会立刻越界然后死循环
    if (endRow - startRow) * stepRow < 0 then stepRow = -stepRow end
    local guard = 0
    local guardMax = math.abs(endRow - startRow) + 2
    while true do
        local inside = Terrain.Sample.InsideGround(col, row)
        if inside then
            if current == nil then
                current = { startRow = row, len = 0 }
            end
            current.len = current.len + 1
        elseif current ~= nil then
            count = count + 1
            runs[count] = current
            current = nil
        end
        if row == endRow then break end
        row = row + stepRow
-- 死循环护栏：正常情况走不到这里，走到说明行号已经跑飞（方向/夹紧失效）
        guard = guard + 1
        if guard > guardMax then
            Util.ErrorRate("capguard", "CaptureColumn overshoot: col=" .. tostring(col)
                .. " row=" .. tostring(row) .. " start=" .. tostring(startRow)
                .. " end=" .. tostring(endRow) .. " step=" .. tostring(stepRow))
            break
        end
    end
    if current ~= nil then
        count = count + 1
        runs[count] = current
    end
    return runs
end
-- 分帧缓存：每次最多缓存 budget 列，返回 true 表示全部缓存完
function S.CaptureStep(budget)
    local state = S.captureState
    if state == nil then return true end
    local limit = math.floor(budget or 8)
    if limit < 1 then limit = 1 end
    local n = 0
    while state.col <= state.maxCol and n < limit do
        local col = state.col
        local runs = CaptureColumn(col, state.startRow, state.endRow, S.stepRow, state.cacheStride)
        S.runs[col] = runs
        local first = runs[1]
        if first ~= nil then
            local top = first.startRow
            if S.topMin == nil or top < S.topMin then S.topMin = top end
            if S.topMax == nil or top > S.topMax then S.topMax = top end
            for i = 1, #runs do
                S.cellCount = S.cellCount + runs[i].len
-- 记录最外沿：铺方块时按这个范围扫行，波形地形可能比原图更高/更深
                local firstRow = runs[i].startRow
                local lastRow = firstRow + S.stepRow * (runs[i].len - 1)
                local lo = math.min(firstRow, lastRow)
                local hi = math.max(firstRow, lastRow)
                if S.boundTop == nil or lo < S.boundTop then S.boundTop = lo end
                if S.boundBottom == nil or hi > S.boundBottom then S.boundBottom = hi end
            end
        end
        state.col = state.col + 1
        n = n + 1
    end
    if state.col > state.maxCol then
        local columns = state.maxCol - state.minCol + 1
        if columns > 0 then S.depthAvg = S.cellCount / columns end
        S.captureState = nil
        S.captured = true
        Util.LogBoth("terrain data cached: cells=" .. tostring(S.cellCount) .. " columns=" .. tostring(columns) .. " avg depth " .. Util.Fmt(S.depthAvg) .. " surface rows " .. tostring(S.topMin) .. ".." .. tostring(S.topMax), L"[MCF] 地形数据已缓存: 格 ", S.cellCount,
            L" 列 ", columns,
            L" 平均厚度 ", Util.Fmt(S.depthAvg),
            L" 地表行 ", tostring(S.topMin), L"..", tostring(S.topMax))
        return true
    end
    return false
end
-- 缓存进度 0~1（加载界面显示用）
function S.CaptureProgress()
    local state = S.captureState
    if state == nil then
        if S.captured then return 1 end
        return 0
    end
    local total = state.maxCol - state.minCol + 1
    if total <= 0 then return 1 end
    return (state.col - state.minCol) / total
end
-- 波形噪声（wave 模式）
-- 噪声键缓存：同一个 (a,b,salt) 键第一次查询时从引擎共享随机流 GetRandomFloat
-- 抽一次，之后同键命中缓存 —— "同键同值"的噪声语义不变：
-- · SmoothNoise 的格点被窗口内每一列反复查询，命中缓存拿到同一个值；
-- · ProfileOf 的地形风格每个种子只抽一轮，抽完缓存在 profileCache；
-- · 生成阶段全端按同一顺序访问同一批键（帧驱动、逐列推进），
--   抽取次序一致 → 各端同值；中途加入的端由引擎按 world dump 的随机流
--   记录回放，同样一致。
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
local waveNoiseCache = {}
local function WaveNoise(a, b, salt)
    local key = tostring(a) .. "#" .. tostring(b) .. "#" .. tostring(salt)
    local v = waveNoiseCache[key]
    if v ~= nil then return v end
    v = 0.5
    if type(GetRandomFloat) == "function" then
        local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf terrain wave noise")
        if ok and type(value) == "number" and value == value then v = value end
    end
    waveNoiseCache[key] = v
    return v
end
-- 平滑噪声：把白噪声"拉宽"到 scale 格一个格点，再用 smoothstep 插值。
-- 逐列噪声是白噪声（相邻列跳变十几格），拉宽之后才是连绵起伏，像地形而不是噪点。
local function SmoothNoise(col, scale, seed, salt)
    if scale < 1 then scale = 1 end
    local p = col / scale
    local i0 = math.floor(p)
    local f = p - i0
    local a = WaveNoise(i0, seed, salt)
    local b = WaveNoise(i0 + 1, seed, salt)
    local t = f * f * (3 - 2 * f)  -- smoothstep
    return a + (b - a) * t
end
-- 每个种子的"地形风格"：整幅图只抽一次，之后每列都按它算。
-- 眼睛看着还是同一张图。现在让种子决定：
-- amp 振幅（平原 10% ~ 高山 26% 地图高度）
-- w1..w4 四个八度的权重（低频多的图是大缓坡，高频多的图是碎丘陵）
-- mask* 山脉遮罩的阈值和增益（有的图多山，有的图多盆地）
-- terrace 台地比例（抽到就整张图压成 4~8 级台阶，出现断崖和平顶山）
local profileCache = {}
local function ProfileOf(seed)
    local cached = profileCache[seed]
    if cached ~= nil then return cached end
    local p = {}
    local a = WaveNoise(seed, 0, 41)  -- 0 = 平原，1 = 高山
    p.amp = 0.10 + 0.16 * a
    p.w1 = 0.32 - 0.12 * a  -- 大缓坡
    p.w2 = 0.30 + 0.04 * a  -- 丘陵
    p.w3 = 0.24  -- 小丘
    p.w4 = 0.16 - 0.04 * a  -- 细节
    p.maskUp = 0.56 + 0.14 * WaveNoise(seed, 0, 43)
    p.maskDown = 0.20 + 0.14 * WaveNoise(seed, 0, 47)
    p.maskGain = 2.0 + 1.6 * WaveNoise(seed, 0, 51)
    p.bias = (WaveNoise(seed, 0, 59) - 0.5) * 0.30
    p.terrace = 0
    local t = WaveNoise(seed, 0, 53)
    if t > 0.55 then
        p.terrace = (t - 0.55) * 1.6
        if p.terrace > 0.75 then p.terrace = 0.75 end
        p.steps = 4 + math.floor(WaveNoise(seed, 0, 57) * 5)
    end
    profileCache[seed] = p
    return p
end
-- 波形高度（-1~1）：多层平滑噪声叠成地形，再叠一层"山脉遮罩"。
local function WaveHeightSmooth(col, seed, columns)
    local p = ProfileOf(seed)
    local cfg = Terrain.config
    local sc = cfg.WaveOctaveScales
    local s1 = (type(sc) == "table" and tonumber(sc[1]) > 0) and tonumber(sc[1]) or 64
    local s2 = (type(sc) == "table" and tonumber(sc[2]) > 0) and tonumber(sc[2]) or 32
    local s3 = (type(sc) == "table" and tonumber(sc[3]) > 0) and tonumber(sc[3]) or 16
    local s4 = (type(sc) == "table" and tonumber(sc[4]) > 0) and tonumber(sc[4]) or 7
    local s5 = tonumber(cfg.WaveMaskScale) or 48
    if s5 < 1 then s5 = 48 end
-- 地图比波长还窄时按比例缩小，否则整张图只落在一个格子点里
    local total = math.max(1, columns or GridGrid.columns)
    local fit = math.min(1, total / (s1 * 1.5))
    if fit < 1 then
        s1, s2, s3, s4, s5 = s1 * fit, s2 * fit, s3 * fit, s4 * fit, s5 * fit
    end
    local n1 = SmoothNoise(col, s1, seed, 21) * 2 - 1  -- 大缓坡
    local n2 = SmoothNoise(col, s2, seed, 22) * 2 - 1  -- 丘陵
    local n3 = SmoothNoise(col, s3, seed, 23) * 2 - 1  -- 小丘
    local n4 = SmoothNoise(col, s4, seed, 24) * 2 - 1  -- 细节
    local h = n1 * p.w1 + n2 * p.w2 + n3 * p.w3 + n4 * p.w4
-- 每个种子的整体高低也抖一下，免得两种子恰好只是形状不同、高度一样
    h = h + p.bias
-- 山脉遮罩：超过 maskUp 抬高，低于 maskDown 压成盆地
    local mask = SmoothNoise(col, s5, seed, 31)
    local gain = p.maskGain * (tonumber(cfg.WaveMaskGainScale) or 0.6)
    if mask > p.maskUp then
        h = h + (mask - p.maskUp) * gain
    elseif mask < p.maskDown then
        h = h - (p.maskDown - mask) * 0.9
    end
    if h > 1 then h = 1 end
    if h < -1 then h = -1 end
-- 台地：把高度压到 4~8 级台阶上，出现平顶山和断崖（按种子决定要不要）
    if p.terrace > 0 then
        local steps = math.max(3, p.steps or 5)
        local q = 2 / (steps - 1)
        local snapped = math.floor((h + 1) / q + 0.5) * q - 1
        h = h + (snapped - h) * p.terrace
    end
    return h
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.S = S
__MCF_SCOPE.GridGrid = GridGrid
__MCF_SCOPE.Util = Util
__MCF_SCOPE.ProfileOf = ProfileOf
__MCF_SCOPE.WaveHeightSmooth = WaveHeightSmooth
