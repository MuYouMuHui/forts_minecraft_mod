-- MCF Blocks module: grid math.
-- The framework owns the grid, the module only needs the layout numbers
-- (origin, cell size, columns, rows) to place sprites at the same cells.
MCFBlocks = MCFBlocks or {}
local G = {}
MCFBlocks.Grid = G
G.ready = false
G.originX = 0
G.originY = 0
G.cellSize = 32
G.columns = 0
G.rows = 0
local Util = MCFBlocks.Util
-- layout table comes from the framework: columns, rows, cellSize, originX, originY
function G.SetLayout(t)
    if type(t) ~= "table" then return false end
    if not Util.IsFinite(t.columns) or not Util.IsFinite(t.rows) then return false end
    if t.columns < 1 or t.rows < 1 then return false end
    G.columns = math.floor(t.columns)
    G.rows = math.floor(t.rows)
    G.originX = t.originX or 0
    G.originY = t.originY or 0
    if Util.IsFinite(t.cellSize) and t.cellSize > 0 then
        G.cellSize = t.cellSize
    else
        G.cellSize = 32
    end
    G.ready = true
    return true
end
function G.IsReady()
    return G.ready == true and G.rows >= 1 and G.columns >= 1
end
function G.InRange(col, row)
    if col == nil or row == nil then return false end
    if col < 0 or row < 0 then return false end
    if col >= G.columns or row >= G.rows then return false end
    return true
end
-- lower left corner of a cell in world coordinates
function G.WorldCellCorner(col, row)
    if not G.InRange(col, row) then return nil, nil end
    local x = G.originX + col * G.cellSize
    local y = G.originY + row * G.cellSize
    return x, y
end
-- world position -> cell (nil when outside the grid).
-- The framework uses its own CellFromWorld; the module only needs the
-- reverse of WorldCellCorner, so the math is kept local and cheap.
function G.CellAtWorld(x, y)
    if not Util.IsFinite(x) or not Util.IsFinite(y) then return nil, nil end
    local size = G.cellSize
    if not Util.IsFinite(size) or size <= 0 then return nil, nil end
    local col = math.floor((x - G.originX) / size)
    local row = math.floor((y - G.originY) / size)
    if not G.InRange(col, row) then return nil, nil end
    return col, row
end
-- mouse cell: 和框架一样走 GetMousePos + ScreenToWorld。
--  没有 GetMouseWorld 这个接口——上一版用它，结果永远是 nil：
--  Xray 模式 2 拿不到鼠标格，就把所有矿都盖住了，看起来就是“功能失效”。
function G.MouseCell()
    if type(GetMousePos) ~= "function" or type(ScreenToWorld) ~= "function" then
        return nil, nil
    end
    local ok, screen = MCF_Invoke(GetMousePos)
    if not ok or type(screen) ~= "table" then return nil, nil end
    local ok2, world = MCF_Invoke(ScreenToWorld, screen)
    if not ok2 or type(world) ~= "table" then return nil, nil end
    local x = world.x or world.X
    local y = world.y or world.Y
    return G.CellAtWorld(x, y)
end
-- visible camera rectangle -> cell range. Same math as the framework lines.lua
function G.ViewExtents(padCells)
    local columns, rows = G.columns, G.rows
    if columns < 1 or rows < 1 then return 0, 0, 0, 0 end
    local size = G.cellSize
    local originX, originY = G.originX, G.originY
    local minX, maxX = originX, originX + columns * size
    local minY, maxY = originY, originY + rows * size
    if type(GetCamera) == "function" then
        local ok, cam = MCF_Invoke(GetCamera)
        if ok and type(cam) == "table"
            and Util.IsFinite(cam.MinX) and Util.IsFinite(cam.MaxX)
            and Util.IsFinite(cam.MinY) and Util.IsFinite(cam.MaxY) then
            minX, maxX = cam.MinX, cam.MaxX
            minY, maxY = cam.MinY, cam.MaxY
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
