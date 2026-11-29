local __MCF_SCOPE = MCFModules.terrain_source -- 本机模块上下文
-- 前置分片声明的共用依赖
local S = __MCF_SCOPE.S
local GridGrid = __MCF_SCOPE.GridGrid
local Util = __MCF_SCOPE.Util
local ProfileOf = __MCF_SCOPE.ProfileOf
local WaveHeightSmooth = __MCF_SCOPE.WaveHeightSmooth
-- 波形基准行：生成时固定下来，避免边生成边改 S.topMin 导致后面的列跟着漂
local waveBase = nil
-- 波形地形的统一底面：所有列都铺到这一行，基岩才会连成一条
local waveBottom = nil
-- 去掉地形顶面的整体线性倾斜。
-- 最低频噪声 + 山脉遮罩在 161 列图上只有 3~4 个控制点，天然会产生一条
-- 贯穿全图的大斜坡（玩家看到"左半高右半低"）。这里对已经限速过的顶面
-- 做一次最小二乘拟合，把线性趋势减掉：
-- · 山头/谷底的相对形状完全保留（只是整体不再一边倒）
-- · 换种子照样换形状，不会变得千篇一律
local function DetiltTops(tops, minCol, maxCol, rows)
    local n, sx, sy = 0, 0, 0
    for col = minCol, maxCol do
        local t = tops[col]
        if t ~= nil then n = n + 1; sx = sx + col; sy = sy + t end
    end
    if n < 3 then return end
    local mx, my = sx / n, sy / n
    local num, den = 0, 0
    for col = minCol, maxCol do
        local t = tops[col]
        if t ~= nil then
            num = num + (col - mx) * (t - my)
            den = den + (col - mx) * (col - mx)
        end
    end
    if den <= 0 then return end
    local slope = num / den
    if slope == 0 or slope ~= slope then return end
    for col = minCol, maxCol do
        local t = tops[col]
        if t ~= nil then
            local v = t - slope * (col - mx)
            if v < 0 then v = 0 end
            if v > rows - 1 then v = rows - 1 end
            tops[col] = math.floor(v + 0.5)
        end
    end
end
-- 起伏档位（小 / 大 / 极端）：这一档要让"最高峰到最低谷"等于地图高度的多少。
-- 返回 nil = 没配（走旧的振幅倍率口径）。
local function ReliefRatio(style)  -- 起伏强度（占地图高度比例）或 nil
    local table_ = Terrain.config.WaveStyleRelief
    if type(table_) ~= "table" then return nil end
    local value = tonumber(table_[style])
    if value == nil or value <= 0 then return nil end
    if value > 0.95 then value = 0.95 end
    return value
end
-- 高山档（mountain_ 前缀）：和丘陵档共用同一套生成 / 定标，区别只在参数：
-- · 平滑遍数更少（WaveMountainSmoothPasses）→ 山脊更尖；
-- · 上方留白更小（WaveMountainTopMarginRatio）→ 山尖更靠近地图上沿；
-- · 定标时把最高峰贴到留白线（peakBias）→ 整体抬高，像一片高山。
local function IsMountain(style)  -- 是否高山档（mountain_small / mountain_large / mountain_extreme）
    return type(style) == "string" and style:sub(1, 9) == "mountain_"
end
-- 改一列的顶面行号，并按 stepRow / waveBottom 重算厚度（顶面永远不越过统一底面）
local function SetColumnTop(runs, top, stepRow, rows)  -- 改一列地表行号
    if runs == nil or runs[1] == nil or top == nil then return end
    local lastRow = rows - 1
    if top < 0 then top = 0 end
    if top > lastRow then top = lastRow end
    runs[1].startRow = top
-- 波形地形的每一列都是从地表一路铺到统一底面（waveBottom），所以改完顶面直接
-- 按底面重算厚度，不依赖原来的 len —— 生成阶段它可能已经被夹成 1 了。
    local len = runs[1].len or 1
    if waveBottom ~= nil then
        if stepRow > 0 then
            len = waveBottom - top + 1
        else
            len = top - waveBottom + 1
        end
    end
    if len < 1 then len = 1 end
    runs[1].len = len
end
-- 起伏定标：把顶面做一次线性变换（缩放 + 平移），让最高峰到最低谷正好差 targetRows 行。
-- · 只有线性变换能保住噪声形状：山头和谷底的相对高低比例不变，只是整体拉开；
-- · 缩放倍率固定为 targetRows / 实测落差，所以不会把某一档的地形压平或夸大；
-- · 平移量取"可行区间里最靠近 waveBase 的那个值"：小起伏档还是待在原来的高度，
-- 落差大的档位会自动整体抬高，给最低谷留出地面厚度。
local function NormalizeRelief(minCol, maxCol, stepRow, targetRows, marginOverride, peakBias,
    minThicknessOverride)  -- 起伏定标
    local rows = GridGrid.rows
    if rows == nil or rows < 8 then return end
    local low, high = nil, nil
    for col = minCol, maxCol do
        local runs = S.runs[col]
        if runs ~= nil and runs[1] ~= nil then
            local top = runs[1].startRow
            if low == nil or top < low then low = top end
            if high == nil or top > high then high = top end
        end
    end
    if low == nil or high == nil then return end
    local span = high - low
    if span < 1 then span = 1 end
-- 可用的顶面范围：最上面留 WaveReliefTopMarginRatio 的留白（山尖不顶屏幕边），
-- 最下面留 WaveReliefMinThicknessRatio 的厚度（谷底不贴基岩）
-- 高山档会传更薄的谷底（山脚可以很窄），丘陵档用配置里的默认值
    local minRatio = tonumber(minThicknessOverride)
        or tonumber(Terrain.config.WaveReliefMinThicknessRatio) or 0.12
    if minRatio < 0 then minRatio = 0 end
    if minRatio > 0.45 then minRatio = 0.45 end
    local minRows = math.floor(rows * minRatio + 0.5)
    if minRows < 1 then minRows = 1 end
-- 高山档会传更小的留白（山尖更靠近地图上沿），丘陵档用配置里的默认值
    local marginRatio = tonumber(marginOverride)
        or tonumber(Terrain.config.WaveReliefTopMarginRatio) or 0.08
    if marginRatio < 0 then marginRatio = 0 end
    if marginRatio > 0.35 then marginRatio = 0.35 end
    local topRows = math.floor(rows * marginRatio + 0.5)
    if topRows < 0 then topRows = 0 end
    local lo, hi = topRows, rows - 1 - minRows
    if hi < lo then hi = lo end
-- 目标落差放不进可用高度就压到能放下为止（小地图上极端档会退化成"能放下的最大落差"）
    local target = math.floor((tonumber(targetRows) or 0) + 0.5)
    if target < 1 then target = 1 end
    if target > hi - lo then target = hi - lo end
    if target < 1 then target = 1 end
    local scale = target / span
    local aLow = lo - scale * low
    local aHigh = hi - scale * high
    if aLow > aHigh then aLow, aHigh = aHigh, aLow end
    local base = waveBase or (rows * 0.5)
    local aWant = base - scale * (low + high) * 0.5
-- 高山档：平移取 aLow（最高峰正好压在上方留白线上），整片地形往上顶；
-- 丘陵档照旧居中，落在 waveBase 附近。
    if peakBias == true then aWant = aLow end
    local a = aWant
    if a < aLow then a = aLow end
    if a > aHigh then a = aHigh end
    for col = minCol, maxCol do
        local runs = S.runs[col]
        if runs ~= nil and runs[1] ~= nil then
            SetColumnTop(runs, math.floor(a + scale * runs[1].startRow + 0.5), stepRow, rows)
        end
    end
end
-- 起伏档位的圆坡化：把顶面做几遍 1-2-1 平滑（每个点 = 自己 ×2 + 左右各 ×1）。
-- · 只动顶面行号，不动底面；边界的邻居用钳制取值，最外两列不会被拉低；
-- · 平滑一定会削掉一部分落差，所以调用方平滑完要再定标一次，把落差补回目标值；
-- · 遍数读 Terrain.config.WaveReliefSmoothPasses（0 = 不平滑）。
local function SmoothRelief(minCol, maxCol, stepRow, passesOverride)  -- 起伏档位平滑
    local rows = GridGrid.rows
    if rows == nil or rows < 8 then return end
    local passes = math.floor(tonumber(passesOverride)
        or tonumber(Terrain.config.WaveReliefSmoothPasses) or 0)
    if passes < 1 then return end
    if passes > 6 then passes = 6 end
    local tops = {}
    for col = minCol, maxCol do
        local runs = S.runs[col]
        tops[col] = (runs ~= nil and runs[1] ~= nil) and runs[1].startRow or nil
    end
    local function at(col)
        if col < minCol then col = minCol end
        if col > maxCol then col = maxCol end
        return tops[col]
    end
    for _ = 1, passes do
        local nextTops = {}
        for col = minCol, maxCol do
            local center = tops[col]
            if center == nil then
                nextTops[col] = nil
            else
                local sum, count = center * 2, 2
                local left = at(col - 1)
                if left ~= nil then sum = sum + left; count = count + 1 end
                local right = at(col + 1)
                if right ~= nil then sum = sum + right; count = count + 1 end
                local v = sum / count
                if v < 0 then v = 0 end
                if v > rows - 1 then v = rows - 1 end
                nextTops[col] = math.floor(v + 0.5)
            end
        end
        tops = nextTops
    end
    for col = minCol, maxCol do
        local t = tops[col]
        local runs = S.runs[col]
        if t ~= nil and runs ~= nil and runs[1] ~= nil then
            SetColumnTop(runs, t, stepRow, rows)
        end
    end
end
-- 造一列新的地面段：从起伏的顶面一路铺到统一底面。
-- 现在底面统一（取原图最深的那一行），只让顶面起伏，整块地形是连着的。
local function GenerateColumn(col, seed)
    local rows = GridGrid.rows
    local step = S.stepRow
    if step == 0 then step = 1 end
    local base = waveBase
    if base == nil then
        if S.topMin ~= nil and S.topMax ~= nil then
            base = (S.topMin + S.topMax) * 0.5
        else
            base = rows * 0.5
        end
    end
-- 底面：原图地形最低的那一行（没有缓存就用地图底边）
    local bottom = waveBottom
    if bottom == nil then
        if step > 0 then bottom = rows - 1 else bottom = 0 end
    end
-- 起伏：振幅由这个种子的地形风格定（平原 10% ~ 高山 26% 地图高度），
-- 这样有的图是缓坡，有的图是高山，而不是每张图都一样高。
    local profile = ProfileOf(S.seed)
    local relief = ReliefRatio(S.waveStyle)  -- 该档位的目标起伏强度（nil = 旧倍率模式）
    local styleAmp = 1.0
    local amp
    if relief ~= nil then
-- 起伏档位：先按"目标强度的一半"造原始波形，之后 GenerateWave 再统一线性定标。
-- 这里不做去倾斜补偿（补偿是给旧倍率模式补削顶用的），也不按 base/bottom 之间的
-- 可用高度夹紧 —— 否则落差大的档位会被先削掉一大截，定标也补不回来。
-- 基准回到地图正中，给上下两个方向留出同样的空间。
        amp = rows * relief * 0.5
        base = rows * 0.5
    else
        do
            local table_ = Terrain.config.WaveStyleAmp
            if type(table_) == "table" then
                local v = tonumber(table_[S.waveStyle])
                if v ~= nil and v > 0 then styleAmp = v end
            end
        end
        amp = rows * profile.amp * styleAmp
-- 去倾斜会削掉一部分起伏，这里补回来（默认 1.3）
        amp = amp * (tonumber(Terrain.config.WaveAmpCompensate) or 1.0)
        local room = math.abs(base - bottom)
        if room > 4 and amp > room * 1.2 then amp = room * 1.2 end
    end
    local h = WaveHeightSmooth(col, seed, GridGrid.columns)
    local topRow = math.floor(base - h * amp)
    local clamped
    topRow, clamped = S.ClampRow(topRow)
    if base ~= nil then
        local baseRow, baseClamped = S.ClampRow(base)
        if baseClamped then base = baseRow end
    end
    local bottomRow, bottomClamped = S.ClampRow(bottom)
    if bottomClamped then bottom = bottomRow end
-- 顶面不能越过统一底面：否则这一列算出来的厚度是负数，铺出来是个空列
    if step > 0 then
        if topRow > bottom then topRow = bottom end
    else
        if topRow < bottom then topRow = bottom end
    end
    local thickness
    if step > 0 then
        thickness = bottom - topRow + 1
    else
        thickness = topRow - bottom + 1
    end
    if thickness < 1 then thickness = 1 end
    local runs = { { startRow = topRow, len = thickness } }
    return runs
end
-- 把所有列都换成波形地形（一次性，列数不多，几毫秒级）
function S.GenerateWave(seed, style)
    S.seed = seed or 0
    S.waveStyle = style or "wave"
    local reliefRatio = ReliefRatio(S.waveStyle)  -- 目标起伏强度（nil = 旧倍率模式）
    S.reliefRatio = reliefRatio
    S.mode = S.MODE_WAVE
    S.runs = {}
    S.cellCount = 0
-- 统一底面：直接铺到地图最底一行（行号往上是天空，所以"底"= 0 或 rows-1）。
-- 截图里那条贴在水面上的地形就是这么来的。现在一律铺到底，
-- 上面 8~10 层石头、下面全是深板岩、最底两三格基岩，跟原版挖下去的手感一致。
    local stepRow = S.stepRow or 1
    if stepRow == 0 then stepRow = 1 end
    if stepRow > 0 then
        waveBottom = GridGrid.rows - 1
    else
        waveBottom = 0
    end
    S.boundTop, S.boundBottom = nil, nil
-- 基准行：地图高度的 55%（不跟着原图地面走）。
-- 原图地形如果贴在最下面，跟着它算出来的顶面也会贴在最下面，
-- 就是用户说的"地势过低"；固定取中间偏上，随机地形才站得起来。
    local baseRatio = tonumber(Terrain.config.WaveBaseRatio) or 0.55
    waveBase = math.floor(GridGrid.rows * baseRatio)
    S.topMin, S.topMax = nil, nil
    local minCol = S.minCol
    local maxCol = S.maxCol
    if minCol == nil or maxCol == nil or maxCol < minCol then
        minCol, maxCol = 0, GridGrid.columns - 1
    end
    local total = 0
    for col = minCol, maxCol do
        S.runs[col] = GenerateColumn(col, S.seed)
    end
-- 斜坡限速：噪声偶尔会在一两列里窜出一根针（孤立细高柱），
-- 把相邻列的高度差压到最多 maxSlope 格，锯齿就变成缓坡或崖壁。
    do
        local maxSlope = 2
        local tops = {}
        for col = minCol, maxCol do
            local runs = S.runs[col]
            tops[col] = (runs ~= nil and runs[1] ~= nil) and runs[1].startRow or nil
        end
        local function lim(a, b)
            if a == nil or b == nil then return b end
            if b < a - maxSlope then b = a - maxSlope end
            if b > a + maxSlope then b = a + maxSlope end
            if b < 0 then b = 0 end
            if b > GridGrid.rows - 1 then b = GridGrid.rows - 1 end
            return b
        end
        for col = minCol + 1, maxCol do
            tops[col] = lim(tops[col - 1], tops[col])
        end
        for col = maxCol - 1, minCol, -1 do
            tops[col] = lim(tops[col + 1], tops[col])
        end
        for col = minCol, maxCol do
            local runs = S.runs[col]
            local t = tops[col]
            if runs ~= nil and runs[1] ~= nil and t ~= nil then
                runs[1].startRow = t
                local len = runs[1].len
                local bottomRow = t + stepRow * (len - 1)
                if stepRow > 0 then
                    if bottomRow > waveBottom then len = waveBottom - t + 1 end
                else
                    if bottomRow < waveBottom then len = t - waveBottom + 1 end
                end
                if len < 1 then len = 1 end
                runs[1].len = len
            end
        end
-- 去倾斜：直接修掉"左半边永远高、右半边永远低"
        if Terrain.config.WaveDetilt == true then
            DetiltTops(tops, minCol, maxCol, GridGrid.rows)
            for col = minCol, maxCol do
                local runs = S.runs[col]
                local t = tops[col]
                if runs ~= nil and runs[1] ~= nil and t ~= nil then
                    runs[1].startRow = t
                    local len = runs[1].len
                    local bottomRow = t + stepRow * (len - 1)
                    if stepRow > 0 then
                        if bottomRow > waveBottom then len = waveBottom - t + 1 end
                    else
                        if bottomRow < waveBottom then len = t - waveBottom + 1 end
                    end
                    if len < 1 then len = 1 end
                    runs[1].len = len
                end
            end
        end
    end
-- 起伏定标（小 / 大 / 极端三档）：把顶面做一次线性变换，让"最高峰到最低谷"
-- 正好等于地图总高度的目标比例（Terrain.config.WaveStyleRelief）。
-- · 只有线性变换（缩放 + 平移）能保持噪声形状不变，山头/谷底的比例原样保留；
-- · 放在去倾斜之后：先去掉整图大斜坡，量出来的落差才是地形自己的起伏。
-- · 定标 → 平滑 → 再定标：平滑把尖锥山头磨圆（会削掉一点落差），
-- 第二次定标把落差补回精确值，最后既圆滑又是目标高度。
    if reliefRatio ~= nil then
        local targetRows = math.floor(GridGrid.rows * reliefRatio + 0.5)
-- 高山档：少平滑（山脊尖）+ 小留白（山更高）+ 峰值贴顶（整体抬高）
        local mountain = IsMountain(S.waveStyle)
        local passes = nil
        local margin = nil
        local floor = nil
        if mountain then
            passes = tonumber(Terrain.config.WaveMountainSmoothPasses) or 1
            margin = tonumber(Terrain.config.WaveMountainTopMarginRatio) or 0.03
            floor = tonumber(Terrain.config.WaveMountainMinThicknessRatio) or 0.05
        end
        NormalizeRelief(minCol, maxCol, stepRow, targetRows, margin, mountain, floor)
        SmoothRelief(minCol, maxCol, stepRow, passes)
        NormalizeRelief(minCol, maxCol, stepRow, targetRows, margin, mountain, floor)
    end
-- 地势过低就整体抬升：有些地图原地形就贴着地图底部，照它生成出来
-- 整块地形都窝在最下面（截图那种贴水面的一条）。
-- 量一遍平均顶面，低于地图高度一半就把所有列统一抬 WaveLiftRows 行，
-- 抬到顶不动（最高的一行到 rows-1 就停），底面也跟着上去。
    local avgTop = 0
    local cols = 0
    local highest = -1
    for col = minCol, maxCol do
        local runs = S.runs[col]
        if runs ~= nil and runs[1] ~= nil then
            avgTop = avgTop + runs[1].startRow
            cols = cols + 1
            for i = 1, #runs do
                local lastRow = runs[i].startRow + stepRow * (runs[i].len - 1)
                local hi = math.max(runs[i].startRow, lastRow)
                if hi > highest then highest = hi end
            end
        end
    end
    if cols > 0 then avgTop = avgTop / cols end
    local liftRows = tonumber(Terrain.config.WaveLiftRows) or 20
    local liftBelow = tonumber(Terrain.config.WaveLiftBelowRatio) or 0.5
    local lift = 0
    if reliefRatio == nil and cols > 0 and liftRows > 0 and avgTop < GridGrid.rows * liftBelow then
        lift = math.min(liftRows, GridGrid.rows - 1 - highest)
        if lift < 1 then lift = 0 end
    end
    if lift > 0 then
        for col = minCol, maxCol do
            local runs = S.runs[col]
            if runs ~= nil then
                for i = 1, #runs do
                    runs[i].startRow = runs[i].startRow + lift
                end
            end
        end
    end
-- 最低地图百分比高度（WaveMinHeightRatio，0 = 关闭）
-- 上面两段（限速 / 去倾斜 / 整体抬升）都在管"平均高度"，单看某几列仍然可能
-- 低到贴着地图底：噪声在边上塌一块，那一列就成了水塘底。
-- 这里逐列兜底：地表"离底面的厚度"不许低于 rows * ratio，不够就把这一列
-- 整体往天空方向抬（厚度不变，只抬不压），抬到地图上沿为止。
    local minRatio = tonumber(Terrain.config.WaveMinHeightRatio) or 0
-- 起伏档位已经由 NormalizeRelief 保证了逐列最小厚度，旧兜底会把定标好的
-- 落差又抬掉一部分，这里直接停用。
    if reliefRatio ~= nil then minRatio = 0 end
    local clamped = 0
    if minRatio > 0 and minRatio < 1 then
        local minRows = math.floor(GridGrid.rows * minRatio + 0.5)
        if minRows < 1 then minRows = 1 end
        if minRows > GridGrid.rows then minRows = GridGrid.rows end
        for col = minCol, maxCol do
            local runs = S.runs[col]
            if runs ~= nil and runs[1] ~= nil then
                local top = runs[1].startRow
-- 厚度 = 地表到地图底面的格数（row 越大越深，和 stepRow 方向无关）
                local thickness = 0
                if stepRow > 0 then
                    thickness = (GridGrid.rows - top)
                else
                    thickness = (top + 1)
                end
                if thickness < minRows then
                    local need = minRows - thickness
                    if need > 0 then
                        clamped = clamped + 1
                        local lastRow = GridGrid.rows - 1
                        for i = 1, #runs do
                            local nr = runs[i].startRow - stepRow * need
-- 顶到地图边就停：不能把地形推出网格（超出的部分自然会变成薄层）
                            if nr < 0 then nr = 0 end
                            if nr > lastRow then nr = lastRow end
                            runs[i].startRow = nr
                        end
                    end
                end
            end
        end
    end
-- 方块预算：饥饿游戏每局硬限制 9000 格。地形按「预算 ÷ 列数」等比压缩厚度，
-- 底面固定在地图底：地表起伏形状与相对高低比例不变，只是整体变薄。
-- 这一步必须放在所有抬升 / 兜底之后 —— 只有它知道最终总量。
    local rowBudget = 0
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.TerrainRowBudget) == "function" then
        local okBudget, rows = MCF_Invoke(Grid.Mode.TerrainRowBudget, maxCol - minCol + 1)
        if okBudget and tonumber(rows) ~= nil then rowBudget = math.floor(tonumber(rows)) end
    end
    local budgetCut = 0
    if rowBudget > 0 then
        local cols = maxCol - minCol + 1
        local cells = 0
        local col, i
        for col = minCol, maxCol do
            local runs = S.runs[col]
            if runs ~= nil then
                for i = 1, #runs do cells = cells + runs[i].len end
            end
        end
        local limit = rowBudget * cols
        if cells > limit and cells > 0 then
    -- 等比系数：每列厚度按同一比例压缩，峰谷关系保持原样
            local k = limit / cells
            local made = 0
            for col = minCol, maxCol do
                local runs = S.runs[col]
                if runs ~= nil and runs[1] ~= nil then
                    local len = runs[1].len
                    local newLen = math.floor(len * k + 0.5)
                    if newLen < 1 then newLen = 1 end
                    if newLen > len then newLen = len end
                    if newLen ~= len then
                        local bottom = runs[1].startRow + S.stepRow * (len - 1)
                        runs[1].startRow = bottom - S.stepRow * (newLen - 1)
                        runs[1].len = newLen
                        budgetCut = budgetCut + (len - newLen)
                    end
                    made = made + newLen
                end
            end
    -- 取整后的零头按列补齐 / 削掉，保证总量正好压进预算
            local guard = 0
            while made > limit and guard < cols * 4 do
                guard = guard + 1
                for col = minCol, maxCol do
                    if made <= limit then break end
                    local runs = S.runs[col]
                    if runs ~= nil and runs[1] ~= nil and runs[1].len > 1 then
                        local bottom = runs[1].startRow + S.stepRow * (runs[1].len - 1)
                        runs[1].len = runs[1].len - 1
                        runs[1].startRow = bottom - S.stepRow * (runs[1].len - 1)
                        made = made - 1
                        budgetCut = budgetCut + 1
                    end
                end
            end
        end
    end
-- 抬升之后才统计边界/顶面范围（这些值决定 PlaceBlocks 的扫描行范围）
    for col = minCol, maxCol do
        local runs = S.runs[col]
        if runs ~= nil then
            for i = 1, #runs do
                total = total + runs[i].len
                local firstRow = runs[i].startRow
                local lastRow = firstRow + stepRow * (runs[i].len - 1)
                local lo = math.min(firstRow, lastRow)
                local hi = math.max(firstRow, lastRow)
                if S.boundTop == nil or lo < S.boundTop then S.boundTop = lo end
                if S.boundBottom == nil or hi > S.boundBottom then S.boundBottom = hi end
            end
            local top = runs[1].startRow
            if S.topMin == nil or top < S.topMin then S.topMin = top end
            if S.topMax == nil or top > S.topMax then S.topMax = top end
        end
    end
    S.cellCount = total
    S.generated = true
    Util.LogBoth("wave terrain generated: cells=" .. tostring(total) .. " columns=" .. tostring(maxCol - minCol + 1) .. " surface rows " .. tostring(S.topMin) .. ".." .. tostring(S.topMax) .. " bottom row " .. tostring(waveBottom) .. " lift " .. tostring(lift) .. " clamp " .. tostring(clamped) .. " budget=" .. tostring(rowBudget) .. " cut=" .. tostring(budgetCut) .. " relief " .. tostring(reliefRatio) .. " seed " .. tostring(S.seed), L"[MCF] 波形地形生成: 格 ", total,
        L" 列 ", maxCol - minCol + 1,
        L" 地表行 ", tostring(S.topMin), L"..", tostring(S.topMax),
        L" 底行 ", tostring(waveBottom),
        L" 抬升 ", lift,
        L" 兜底列 ", clamped,
        L" 预算 ", rowBudget, L" 截断 ", budgetCut,
        L" 起伏 ", tostring(reliefRatio),
        L" 种子 ", tostring(S.seed))
end
-- 空岛布局的纯数学层（放在本文件里，不单独成文件）。
-- 为什么不再拆一个 scripts/bedwars/layout.lua：那张表要在 bootstrap 最前面
-- 跨文件写、又要在生成端读，一旦两边不是同一张表就会在生成中途炸掉
-- （现场就是 `attempt to call field 'WidthFor' (a nil value)`）。
-- 放在这里的好处：投票端（vote/detail.lua）在投票时才调用 S.Fits，
-- 那时本文件早就装载完了，天然不存在加载顺序问题。
-- ★ 所有参数由调用方传进来（通常是 Mode.config.BedWars），本段不读别的全局。
-- ★ 只用整数运算与确定性公式，禁止 math.random（各端必须算出同一份布局）。
-- 从配置表取一个数值，缺失 / 非法时退回默认值
local function LNum(cfg, key, fallback)
    if type(cfg) == "table" then
        local v = tonumber(cfg[key])
        if v ~= nil and v == v then return v end
    end
    return fallback
end
-- 区间夹取
local function LClamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
-- ★ 空岛自然化：三档预设（Mode.config.BedWars.Nature.Level）。
-- Nature 表里显式写了数值的字段覆盖预设值 —— 想微调单独一项不用抄整套。
local SKY_NATURE_PRESETS = {
    light = { WidthJitter = 1, HeightSpread = 0.10, EdgeDropMax = 1, BottomJitter = 1,
        SpikeChance = 0.10, SpikeDepth = 1, AsymPowMin = 1.2, AsymPowMax = 1.8,
        DebrisMin = 0, DebrisMax = 1, MiniIsleChance = 0.35, MiniIsleMinGap = 5 },
    medium = { WidthJitter = 2, HeightSpread = 0.12, EdgeDropMax = 2, BottomJitter = 1,
        SpikeChance = 0.20, SpikeDepth = 2, AsymPowMin = 1.0, AsymPowMax = 2.2,
        DebrisMin = 1, DebrisMax = 3, MiniIsleChance = 0.50, MiniIsleMinGap = 4 },
    strong = { WidthJitter = 3, HeightSpread = 0.16, EdgeDropMax = 3, BottomJitter = 2,
        SpikeChance = 0.30, SpikeDepth = 2, AsymPowMin = 0.8, AsymPowMax = 2.6,
        DebrisMin = 2, DebrisMax = 4, MiniIsleChance = 0.70, MiniIsleMinGap = 4 },
}
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.GenerateColumn = GenerateColumn
__MCF_SCOPE.LNum = LNum
__MCF_SCOPE.LClamp = LClamp
__MCF_SCOPE.SKY_NATURE_PRESETS = SKY_NATURE_PRESETS
