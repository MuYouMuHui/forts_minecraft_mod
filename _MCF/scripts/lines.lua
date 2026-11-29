-- grid/lines.lua —— 网格线绘制底层（SpawnLine）
Grid.Lines = {}
local Util = Grid.Utils
-- 本帧已画线数 / 本帧预算
Grid.Lines.Count = 0
Grid.Lines.Budget = math.huge
-- 开始新的一帧：清计数、设预算
function Grid.Lines.Begin(budget)
    if not Util.IsFinite(budget) or budget <= 0 then budget = 4000 end
    Grid.Lines.Count = 0
    Grid.Lines.Budget = budget
end
-- 配置里的颜色表 -> 引擎 Colour；alpha 可覆盖（都是 0~255 字节值）
function Grid.Lines.MakeColour(spec, alpha)
    if type(spec) ~= "table" then return nil end
    if type(Colour) ~= "function" then return nil end
    local a = alpha or spec.a or 255
    if not Util.IsFinite(a) then a = 255 end
    local r = Util.Clamp(math.floor((spec.r or 255) + 0.5), 0, 255)
    local g = Util.Clamp(math.floor((spec.g or 255) + 0.5), 0, 255)
    local b = Util.Clamp(math.floor((spec.b or 255) + 0.5), 0, 255)
    a = Util.Clamp(math.floor(a + 0.5), 0, 255)
    return Colour(r, g, b, a)
end
-- 画一条线。返回 false = 本帧预算耗尽，调用方应停止绘制
function Grid.Lines.Spawn(x1, y1, x2, y2, colour, z, duration)
    if type(SpawnLine) ~= "function" then return true end
    if Grid.Lines.Count >= Grid.Lines.Budget then return false end
    if colour == nil then return true end
    if not Util.IsFinite(z) then z = -200 end
    if not Util.IsFinite(duration) or duration <= 0 then duration = 0.25 end
    local ok = MCF_Invoke(SpawnLine,
        { x = x1, y = y1, z = z },
        { x = x2, y = y2, z = z },
        colour, duration)
    if ok then Grid.Lines.Count = Grid.Lines.Count + 1 end
    return true
end
-- 视野 -> 格子区间
-- GetCamera 给的是当前可见世界范围，拿不到就退回整张网格
function Grid.Lines.ViewExtents(padCells)
    local GridGrid = Grid.Grid
    local columns, rows = GridGrid.columns, GridGrid.rows
    if columns < 1 or rows < 1 then return 0, 0, 0, 0 end
    local size = GridGrid.cellSize
    local originX, originY = GridGrid.originX, GridGrid.originY
    local minX, maxX = originX, originX + columns * size
    local minY, maxY = originY, originY + rows * size
    if type(GetCamera) == "function" then
        local ok, cam = MCF_Invoke(GetCamera)
        if ok and type(cam) == "table"
            and Util.IsFinite(cam.MinX) and Util.IsFinite(cam.MaxX)
            and Util.IsFinite(cam.MinY) and Util.IsFinite(cam.MaxY) then
            minX, maxX = cam.MinX, cam.MaxX
            minY, maxY = cam.MinY, cam.MaxY
-- 反向区间归一化，免得 floor 出负数
            if maxX < minX then minX, maxX = maxX, minX end
            if maxY < minY then minY, maxY = maxY, minY end
        end
    end
    local pad = 0
    if Util.IsFinite(padCells) and padCells > 0 then pad = padCells * size end
    local colFrom = Util.Clamp(math.floor((minX - pad - originX) / size), 0, columns - 1)
    local colTo = Util.Clamp(math.floor((maxX + pad - originX) / size), 0, columns - 1)
    local rowFrom = Util.Clamp(math.floor((minY - pad - originY) / size), 0, rows - 1)
    local rowTo = Util.Clamp(math.floor((maxY + pad - originY) / size), 0, rows - 1)
    return colFrom, colTo, rowFrom, rowTo
end
-- 抽稀：列数 + 行数超预算就把步长加大，优先保住整个视野铺满
function Grid.Lines.PickSkip(colFrom, colTo, rowFrom, rowTo, budget, maxSkip, scale)
    if not Util.IsFinite(maxSkip) or maxSkip < 1 then maxSkip = 1 end
    if not Util.IsFinite(scale) or scale < 1 then scale = 1 end
    if not Util.IsFinite(budget) or budget <= 0 then return 1 end
    local skip = 1
    while skip < maxSkip do
        local cols = math.floor((colTo - colFrom) / skip) + 2
        local rows = math.floor((rowTo - rowFrom) / skip) + 2
        if (cols + rows) * scale <= budget then break end
        skip = skip + 1
    end
    return skip
end
