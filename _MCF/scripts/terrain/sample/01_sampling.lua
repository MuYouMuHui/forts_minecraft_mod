-- sampling：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.terrain_sampling -- 本机模块上下文
-- terrain/sample.lua —— 一次性地形取样（独立模块，可整体关闭）
Terrain.Sample = {}
__MCF_SCOPE.Config = Terrain.config
__MCF_SCOPE.Util = Grid.Utils
__MCF_SCOPE.GridGrid = Grid.Grid
__MCF_SCOPE.Lines = Grid.Lines
-- 每局只扫一次
Terrain.Sample.done = false
Terrain.Sample.stats = nil
Terrain.Sample.grassByCol = {}
Terrain.Sample.defaultGrassId = 0
-- 这一列该铺哪种草皮：群系表里有就用群系的，否则用默认草皮
function Terrain.Sample.GrassFor(col)
    local id = Terrain.Sample.grassByCol[col]
    if id ~= nil and id ~= 0 then return id end
    local fallback = Terrain.Sample.defaultGrassId
    if fallback ~= nil and fallback ~= 0 then return fallback end
    return Blocks.DefaultGrassId()
end
-- 有没有可用的草皮（群系模组注册过哪怕一种）
function Terrain.Sample.HasGrass()
    if Blocks.DefaultGrassId() ~= 0 then return true end
    local fallback = Terrain.Sample.defaultGrassId
    return fallback ~= nil and fallback ~= 0
end
-- 格子标记：key "col:row" -> { col, row, vertex = bool, edge = bool }
Terrain.Sample.cells = {}
-- 绘制数据
Terrain.Sample.vertexList = {}
Terrain.Sample.dashList = {}
-- 天空在行号的方向：-1 = 行号变小是往上，+1 = 行号变大是往上（扫描时自动判断）
Terrain.Sample.skyStep = -1
-- 岩层平均厚度（岩石格数 / 地表列数），矿物模块用它判断地形是不是太浅
Terrain.Sample.rockDepth = 0
-- 分帧铺方块：铺方块跑在协程里，每铺完一列 yield 一次，
-- 物理帧里按预算 resume，加载界面读 fillDone / fillTotal 得到进度
Terrain.Sample.co = nil
Terrain.Sample.scanned = false
Terrain.Sample.fillDone = 0
Terrain.Sample.fillTotal = 0
-- 扫描阶段的统计（Finish 写日志要用）
Terrain.Sample.scan = nil
function Terrain.Sample.SetCell(col, row, kind, flat)
    if col == nil or row == nil then return false end
    local key = __MCF_SCOPE.GridGrid.CellKey(col, row)
    local cell = Terrain.Sample.cells[key]
    if cell == nil then
        cell = { col = col, row = row, vertex = false, edge = false, flat = false }
        Terrain.Sample.cells[key] = cell
    end
    if kind == "vertex" then
        cell.vertex = true
    elseif kind == "edge" then
        cell.edge = true
        if flat then cell.flat = true end
    end
    return true
end
-- 这一格有没有地形标记
function Terrain.Sample.HasCell(col, row)
    return Terrain.Sample.cells[__MCF_SCOPE.GridGrid.CellKey(col, row)] ~= nil
end
-- 地形标记格数
function Terrain.Sample.CellCount()
    return __MCF_SCOPE.Util.CountKeys(Terrain.Sample.cells)
end
-- 线段裁剪：把一条边切到某个格子矩形里（Liang-Barsky）
-- 返回裁剪后的两端坐标；完全在格外返回 nil
function Terrain.Sample.ClipEdge(x1, y1, x2, y2, minX, minY, maxX, maxY)
    local dx, dy = x2 - x1, y2 - y1
    local t0, t1 = 0, 1
    local function Inside(p, q)
        if p == 0 then return q >= 0 end
        local r = q / p
        if p < 0 then
            if r > t1 then return false end
            if r > t0 then t0 = r end
        else
            if r < t0 then return false end
            if r < t1 then t1 = r end
        end
        return true
    end
    if Inside(-dx, x1 - minX) and Inside(dx, maxX - x1)
        and Inside(-dy, y1 - minY) and Inside(dy, maxY - y1) then
        if t1 <= t0 then return nil end
        return x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1
    end
    return nil
end
-- 把一段两端各缩一点，格与格之间就留出缝
function Terrain.Sample.InsetPiece(aX, aY, bX, bY, ratio)
    local dx, dy = bX - aX, bY - aY
    local length = math.sqrt(dx * dx + dy * dy)
    if not __MCF_SCOPE.Util.IsFinite(length) or length <= 0 then return nil end
    if not __MCF_SCOPE.Util.IsFinite(ratio) then ratio = 0 end
    if ratio < 0 then ratio = 0 end
    if ratio > 0.45 then ratio = 0.45 end
    return aX + dx * ratio, aY + dy * ratio, bX - dx * ratio, bY - dy * ratio
end
-- 两个块共用同一条边，按坐标归一化去重（顺序反过来也算同一条）
function __MCF_SCOPE.PieceKey(x1, y1, x2, y2)
    local ax, ay, bx, by = x1, y1, x2, y2
    if ax > bx or (ax == bx and ay > by) then
        ax, ay, bx, by = bx, by, ax, ay
    end
    return math.floor(ax * 2 + 0.5) .. "," .. math.floor(ay * 2 + 0.5) .. ","
        .. math.floor(bx * 2 + 0.5) .. "," .. math.floor(by * 2 + 0.5)
end
-- 顶点去重键
function __MCF_SCOPE.VertexKey(x, y)
    return math.floor(x * 2 + 0.5) .. "," .. math.floor(y * 2 + 0.5)
end
-- 一条边：标出经过的格，并为每格产出一小段真实坐标写进 out
-- 返回标了多少格、产出多少段
function Terrain.Sample.SegmentPieces(x1, y1, x2, y2, out, seenPieces)
    if x1 == nil or x2 == nil then return 0, 0 end
    local dx, dy = x2 - x1, y2 - y1
    local length = math.sqrt(dx * dx + dy * dy)
    if not __MCF_SCOPE.Util.IsFinite(length) or length <= 0 then return 0, 0 end
    local size = __MCF_SCOPE.GridGrid.cellSize
    local steps = math.max(1, math.ceil(length / (size * 0.25)))
    local marked, pieces = 0, 0
    local lastCol, lastRow
    local seen = {}
-- 横平竖直的判断：偏横向的边才算"地表"，竖边是悬崖侧壁
    local flat = math.abs(dy) <= math.abs(dx)
    for i = 0, steps do
        local t = i / steps
        local col, row = __MCF_SCOPE.GridGrid.CellFromWorld(x1 + dx * t, y1 + dy * t)
        if col ~= nil and (col ~= lastCol or row ~= lastRow) then
            marked = marked + 1
            lastCol, lastRow = col, row
            Terrain.Sample.SetCell(col, row, "edge", flat)
            local key = col .. ":" .. row
            if not seen[key] then
                seen[key] = true
                local minX, minY = __MCF_SCOPE.GridGrid.WorldCellCorner(col, row)
                local aX, aY, bX, bY = Terrain.Sample.ClipEdge(x1, y1, x2, y2,
                    minX, minY, minX + size, minY + size)
                if aX ~= nil then
                    local pX1, pY1, pX2, pY2 = Terrain.Sample.InsetPiece(aX, aY, bX, bY, __MCF_SCOPE.Config.CellInset)
                    if pX1 ~= nil then
                        local pieceKey = __MCF_SCOPE.PieceKey(pX1, pY1, pX2, pY2)
                        if not seenPieces[pieceKey] then
                            seenPieces[pieceKey] = true
                            out[#out + 1] = { pX1, pY1, pX2, pY2 }
                            pieces = pieces + 1
                        end
                    end
                end
            end
        end
    end
    return marked, pieces
end
-- 这条边是不是"地表边"：在边内部取几个点问引擎是否在地形表面
-- 返回 true/false；引擎没这个接口时返回 nil（调用方就不过滤）
function Terrain.Sample.IsSurfaceSegment(x1, y1, x2, y2, z)
    if type(IsPointOnGround) ~= "function" then return nil end
    if not __MCF_SCOPE.Util.IsFinite(z) then z = 0 end
    local dx, dy = x2 - x1, y2 - y1
    local fractions = { 0.2, 0.5, 0.8 }
    for _, t in ipairs(fractions) do
        local ok, onGround = MCF_Invoke(IsPointOnGround,
            { x = x1 + dx * t, y = y1 + dy * t, z = z }, 0)
        if ok and onGround then return true end
    end
    return false
end
-- 这条边的一个端点算不算地形顶点：标格 + 收进顶点表（去重）
function Terrain.Sample.AddVertex(x, y, vertexList, seenVertex)
    local col, row = __MCF_SCOPE.GridGrid.CellFromWorld(x, y)
    if col == nil then return end
    Terrain.Sample.SetCell(col, row, "vertex")
    local key = __MCF_SCOPE.VertexKey(x, y)
    if not seenVertex[key] then
        seenVertex[key] = true
        vertexList[#vertexList + 1] = { x, y }
    end
end
-- 确定性噪声（项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
-- 逐格噪声 0~1：同一个 (col,row,salt) 键**第一次**查询时从引擎共享随机流
-- GetRandomFloat 抽一次，之后同键直接命中缓存 —— "同键同值"的噪声语义不变：
-- · 晶格插值 / 跨模块复用（矿物模块也调 DeepJitterOffset）重复查询同一键，
--   命中缓存拿到同一个值；
-- · 生成阶段全端按同一顺序访问同一批键（帧驱动协程、逐列推进），
--   抽取次序一致 → 各端同值；中途加入的端由引擎按 world dump 的随机流
--   记录回放，同样一致。
__MCF_SCOPE.NoiseCache = __MCF_SCOPE.NoiseCache or {}
function __MCF_SCOPE.Noise(col, row, salt)
    local key = tostring(col) .. "," .. tostring(row) .. "," .. tostring(salt or 0)
    local v = __MCF_SCOPE.NoiseCache[key]
    if v ~= nil then return v end
    v = 0.5
    if type(GetRandomFloat) == "function" then
        local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf terrain noise")
        if ok and type(value) == "number" and value == value then v = value end
    end
    __MCF_SCOPE.NoiseCache[key] = v
    return v
end
-- 平滑值噪声：晶格点取噪声（缓存化引擎随机），格内双线性插值
-- 比逐格随机更像"岩块"，而且不会顺着列方向拉出竖条纹
function __MCF_SCOPE.ValueNoise(col, row, lattice, salt)
    local size = lattice or 4
    local x = col / size
    local y = row / size
    local x0 = math.floor(x)
    local y0 = math.floor(y)
    local fx = x - x0
    local fy = y - y0
-- smoothstep：格内过渡更自然
    fx = fx * fx * (3 - 2 * fx)
    fy = fy * fy * (3 - 2 * fy)
    local n00 = __MCF_SCOPE.Noise(x0, y0, salt)
    local n10 = __MCF_SCOPE.Noise(x0 + 1, y0, salt)
    local n01 = __MCF_SCOPE.Noise(x0, y0 + 1, salt)
    local n11 = __MCF_SCOPE.Noise(x0 + 1, y0 + 1, salt)
    local a = n00 + (n10 - n00) * fx
    local b = n01 + (n11 - n01) * fx
    return a + (b - a) * fy
end
-- 深板岩分界的每列抖动：用平滑噪声，避免相邻列各跳一格拉出竖条纹
-- 矿物模块也调这个函数，保证两边分界完全一致
function Terrain.Sample.DeepJitterOffset(col, jitter)
    if not __MCF_SCOPE.Util.IsFinite(jitter) or jitter <= 0 then return 0 end
    return math.floor((__MCF_SCOPE.ValueNoise(col, 0, 16, 7) - 0.5) * jitter)
end
-- 按地形铺方块：地表草块 + 下面几层土块
-- 某格中心是否在地形内部（引擎没接口时一律当作在内部）
function __MCF_SCOPE.HasGroundQuery()
    return type(IsPointInGround) == "function"
end
function __MCF_SCOPE.InsideGround(col, row)
    if type(Terrain) == "table" and type(Terrain.Source) == "table"
        and Terrain.Source.IsActive ~= nil and Terrain.Source.IsActive() then
        return Terrain.Source.Inside(col, row) == true
    end
    if not __MCF_SCOPE.HasGroundQuery() then return true end
    local cx, cy = __MCF_SCOPE.GridGrid.WorldFromCell(col, row)
    if cx == nil then return false end
    local ok, inside = MCF_Invoke(IsPointInGround, { x = cx, y = cy, z = 0 })
    if not ok then return true end
    return inside == true
end
-- 天空在地图的哪一侧（行号方向）
-- 返回值：-1 = 行号变小是往上（天空在 row 小的一侧）
-- +1 = 行号变大是往上（天空在 row 大的一侧）
-- 一列上从"天空侧"和"地形侧"各探一次，返回 1 / -1 / nil（探不出来）
-- 探针：topRow = 0（小行号），bottomRow = rows-1（大行号）
-- · inAtBottom 为真 → 大行号那一端在地形里 → 地形在大行号侧
-- → 天空在 **小行号** 侧 → skyStep = **-1**
-- · inAtTop 为真 → 小行号那一端在地形里 → 地形在小行号侧
-- → 天空在 **大行号** 侧 → skyStep = **+1**
-- （inAtBottom → +1、inAtTop → -1），因为变量名 votesHigh/votesLow
-- 听起来像 skyStep、实际语义与它相反。现在把变量名也改成
-- 与"哪一端在地形里"直接对应，杜绝二次误读。
function __MCF_SCOPE.ProbeSkyStep()
    local GridGrid = __MCF_SCOPE.GridGrid
    local rows = tonumber(GridGrid.rows) or 0
    local columns = tonumber(GridGrid.columns) or 0
    if rows < 2 or columns < 1 then return nil end
    local topRow, bottomRow = 0, rows - 1
    local probeCount = math.floor(tonumber(__MCF_SCOPE.Config.ProbeColumns) or 5)
    if probeCount < 1 then probeCount = 1 end
    if probeCount > columns then probeCount = columns end
-- 计数含义：groundAtBottom = 大行号端在地形里的列数
-- groundAtTop = 小行号端在地形里的列数
    local groundAtBottom, groundAtTop, valid = 0, 0, 0
    for i = 1, probeCount do
-- 等距取样，两端都取到（避免只有中间几列可判）
        local t = (probeCount == 1) and 0.5 or (i - 1) / (probeCount - 1)
        local col = math.floor(t * (columns - 1) + 0.5)
        local inAtTop = __MCF_SCOPE.InsideGround(col, topRow) == true
        local inAtBottom = __MCF_SCOPE.InsideGround(col, bottomRow) == true
        if inAtBottom ~= inAtTop then
            valid = valid + 1
            if inAtBottom then
                groundAtBottom = groundAtBottom + 1
            else
                groundAtTop = groundAtTop + 1
            end
        end
    end
    if valid < 1 then return nil end
-- 地形在大行号侧 → 天空在小行号侧 → -1
    if groundAtBottom > groundAtTop then return -1 end
-- 地形在小行号侧 → 天空在大行号侧 → +1
    if groundAtTop > groundAtBottom then return 1 end
    return nil
end
-- 顶点行号中位数（抗离群）：越界/负行号的顶点直接丢弃，不参与统计
function __MCF_SCOPE.MedianRow(cells)
    local GridGrid = __MCF_SCOPE.GridGrid
    local rows = tonumber(GridGrid.rows) or 0
    if rows < 1 then return nil, 0 end
    local values = {}
    for _, cell in pairs(cells) do
        if cell.edge then
            local r = tonumber(cell.row)
            if r ~= nil and r >= 0 and r < rows then
                values[#values + 1] = r
            end
        end
    end
    local n = #values
    if n < 1 then return nil, 0 end
    table.sort(values)
-- 偶数个取中间两个的平均再 floor，奇数个取正中
    local median
    if n % 2 == 1 then
        median = values[(n + 1) / 2]
    else
        median = (values[n / 2] + values[n / 2 + 1]) * 0.5
    end
    return median, n
end
function __MCF_SCOPE.ComputeSkyStep(cells)
    local GridGrid = __MCF_SCOPE.GridGrid
    local rows = tonumber(GridGrid.rows) or 0
    local mode = tostring(__MCF_SCOPE.Config.SkyStepMode or "probe")
-- ① 探针：最可信。地形总堆在地图一侧，"一端在地形里、一端不在"就是方向。
    if mode ~= "fixed" and mode ~= "median" then
        local probe = __MCF_SCOPE.ProbeSkyStep()
        if probe ~= nil then
            __MCF_SCOPE.skyStepSource = "probe"
            return probe
        end
    end
-- ② 中位数：探针不可用（引擎没有 IsPointInGround 且不是 source 模式）时用。
-- 要求重心明显偏离中线（> rows*0.1）才采信，否则视为"看不出方向"。
    if mode ~= "fixed" then
        local median, n = __MCF_SCOPE.MedianRow(cells)
        if median ~= nil and n > 0 then
            local middleRow = rows * 0.5
            local deviation = median - middleRow
            local ratio = tonumber(__MCF_SCOPE.Config.SkyStepMedianRatio) or 0.1
            if ratio < 0 then ratio = 0 end
            local threshold = math.max(1, rows * ratio)
            if deviation > threshold then
                __MCF_SCOPE.skyStepSource = "median"
                return -1
            elseif deviation < -threshold then
                __MCF_SCOPE.skyStepSource = "median"
                return 1
            end
        end
    end
-- ③ 兜底：配置的固定方向（默认 -1，与 config/terrain.lua 的 RowLow = 0 语义一致）
    local fixed = tonumber(__MCF_SCOPE.Config.SkyStepFixed) or -1
    __MCF_SCOPE.skyStepSource = "fixed"
    if fixed >= 0 then return 1 end
    return -1
end
-- 四邻方向（列 +1 / 行 +1）
__MCF_SCOPE.NEIGHBOURS = { { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }
-- 下面几个是本文件的 local 函数，但 terrain/source.lua 是另一个文件、
-- 拿不到本文件的 local 作用域，所以这里导出到 Terrain.Sample 表上给它用。
-- （source.lua 缓存原版地面段时用的就是这同一套判断，两边结果必须一致）
function Terrain.Sample.HasGroundQuery()
    return __MCF_SCOPE.HasGroundQuery()
end
function Terrain.Sample.InsideGround(col, row)
    return __MCF_SCOPE.InsideGround(col, row)
end
function Terrain.Sample.ComputeSkyStep(cells)
    return __MCF_SCOPE.ComputeSkyStep(cells)
end
-- 导出方向反证要用的两个判据（02_generation 的 SkyStepAssert / source 的交叉校验）
function Terrain.Sample.ProbeSkyStep()
    return __MCF_SCOPE.ProbeSkyStep()
end
function Terrain.Sample.MedianRow(cells)
    return __MCF_SCOPE.MedianRow(cells)
end
-- 把扫描到的地表格变成方块
-- 逐格判断，不看边的倾斜角度，倒悬的洞顶和陡坡一样能铺：
-- 1. 在这一格和周围 3x3 里找一块"在地形里、且至少有一面是空气"的格子当落点
-- （边缘格子的格心常常落在空气里，所以要往地形那一侧找）
-- 2. 朝天空那一面是空气 → 草块；朝地下那一面是空气（洞顶、倒悬）→ 土块；
-- 只有侧面是空气（悬崖壁）→ 土块，不往下堆
-- 3. 草块和洞顶再朝地形深处多铺 SoilDepth 层土块，再往下是岩石层
-- onlyCol 非 nil 时只铺这一列（加载界面的分帧铺方块按列调用它）
