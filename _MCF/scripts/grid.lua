-- grid/grid.lua —— 网格本体
Grid.Grid = {}
local Config = Grid.config
local Util = Grid.Utils
-- 就绪标记与布局参数
Grid.Grid.ready = false
Grid.Grid.originX = 0
Grid.Grid.originY = 0
Grid.Grid.cellSize = 32
Grid.Grid.columns = 0
Grid.Grid.rows = 0
-- 取地图世界范围
-- GetWorldExtents 返回平铺表：MinX / MaxX / MinY / MaxY / Zoom
function Grid.Grid.GetWorldExtents()
    local extents, err = Util.SafeCall("GetWorldExtents")
    if extents == nil then
        Util.ErrorRate("extents", err or "GetWorldExtents returned nil")
        return nil
    end
    local minX = extents.MinX
    local maxX = extents.MaxX
    local minY = extents.MinY
    local maxY = extents.MaxY
    if not Util.IsFinite(minX) then return nil end
    if not Util.IsFinite(maxX) then return nil end
    if not Util.IsFinite(minY) then minY = 0 end
    if not Util.IsFinite(maxY) then maxY = 0 end
    return { MinX = minX, MaxX = maxX, MinY = minY, MaxY = maxY }
end
-- 按配置算网格原点与格数
function Grid.Grid.ComputeLayout(world)
    if world == nil then return false end
    local cellSize = Config.CellSize
    if type(cellSize) ~= "number" or cellSize <= 0 then cellSize = 32 end
    Grid.Grid.cellSize = cellSize
    local originX, originY
    if Config.OriginMode == "center" then
        originX = (world.MinX + world.MaxX) * 0.5
        originY = (world.MinY + world.MaxY) * 0.5
    else
        originX = world.MinX
        originY = world.MinY
    end
    local side = Config.Side
    if type(side) ~= "number" then side = 0 end
-- ceil 而不是 floor：不足一整格的边缘也给一格，地图被完整覆盖
-- （floor 会在地图右/上边缘留一条不属于任何格子的余量）。
    local columns = math.ceil((world.MaxX - originX) / cellSize)
    local rows = math.ceil((world.MaxY - originY) / cellSize)
    if columns < 1 then
        Util.ErrorRate("layoutcols", "columns computed as " .. tostring(columns)
            .. " (MaxX=" .. Util.Fmt(world.MaxX) .. ", originX=" .. Util.Fmt(originX)
            .. ") -> clamped to 1")
        columns = 1
    end
    if rows < 1 then
        Util.ErrorRate("layoutrows", "rows computed as " .. tostring(rows)
            .. " (MaxY=" .. Util.Fmt(world.MaxY) .. ", originY=" .. Util.Fmt(originY)
            .. ") -> clamped to 1; sky direction may flip")
        rows = 1
    end
-- side >= 1 才封顶；0 = 不封顶，铺满整张地图
    if side >= 1 then
        if columns > side then columns = side end
        if rows > side then rows = side end
    end
    Grid.Grid.originX = originX
    Grid.Grid.originY = originY
    Grid.Grid.columns = columns
    Grid.Grid.rows = rows
    return true
end
-- 懒建网格：Load 时世界范围可能还没就绪，按间隔重试
function Grid.Grid.TryBuild()
    if Grid.Grid.ready then return true end
    if Grid.Grid.attempts == nil then Grid.Grid.attempts = 0 end
    Grid.Grid.attempts = Grid.Grid.attempts + 1
-- 第 1 次立刻试，之后每 interval 帧才真试一次（中间的帧直接跳过）
    local interval = Config.BuildRetryInterval
    if not Util.IsFinite(interval) or interval < 1 then interval = 25 end
    if Grid.Grid.attempts > 1 and ((Grid.Grid.attempts - 1) % interval) ~= 0 then
        return false
    end
    local limit = Config.BuildRetryLimit
    if limit > 0 and Grid.Grid.attempts > limit then
        Util.ErrorRate("giveup", "grid build gave up after " .. Util.FmtInt(limit) .. " attempts")
        return false
    end
    local world = Grid.Grid.GetWorldExtents()
    if world == nil then return false end
    if not Grid.Grid.ComputeLayout(world) then return false end
    Grid.Grid.ready = true
    Grid.Grid.attempts = 0
    Util.LogBoth("grid built: " .. tostring(Grid.Grid.columns) .. " x " .. tostring(Grid.Grid.rows) .. " cells, cell size " .. Util.Fmt(Grid.Grid.cellSize) .. ", origin " .. Util.Fmt(Grid.Grid.originX) .. "," .. Util.Fmt(Grid.Grid.originY), L"[MCF] 网格已建立: ", Grid.Grid.columns, L" x ", Grid.Grid.rows,
        L" 格, 格宽 ", Util.Fmt(Grid.Grid.cellSize),
        L", 原点 ", Util.Fmt(Grid.Grid.originX), L",", Util.Fmt(Grid.Grid.originY))
    return true
end
-- 重建：切图 / 回放定位后调用
function Grid.Grid.Rebuild()
    Grid.Grid.ready = false
    Grid.Grid.attempts = 0
    Grid.Grid.columns = 0
    Grid.Grid.rows = 0
end
-- 网格是否就绪
function Grid.Grid.IsReady()
    return Grid.Grid.ready == true
end
-- 坐标换算
-- 游戏坐标 -> 网格坐标，O(1)
function Grid.Grid.CellFromWorld(x, y)
    if not Util.IsFinite(x) or not Util.IsFinite(y) then return nil, nil end
    local col = math.floor((x - Grid.Grid.originX) / Grid.Grid.cellSize)
    local row = math.floor((y - Grid.Grid.originY) / Grid.Grid.cellSize)
    if not Grid.Grid.InRange(col, row) then return nil, nil end
    return col, row
end
-- 网格坐标 -> 格子中心点游戏坐标
function Grid.Grid.WorldFromCell(col, row)
    if not Grid.Grid.InRange(col, row) then return nil, nil end
    local x = Grid.Grid.originX + (col + 0.5) * Grid.Grid.cellSize
    local y = Grid.Grid.originY + (row + 0.5) * Grid.Grid.cellSize
    return x, y
end
-- 网格坐标 -> 格子左下角游戏坐标
function Grid.Grid.WorldCellCorner(col, row)
    if not Grid.Grid.InRange(col, row) then return nil, nil end
    local x = Grid.Grid.originX + col * Grid.Grid.cellSize
    local y = Grid.Grid.originY + row * Grid.Grid.cellSize
    return x, y
end
-- 范围检查：坐标先归一成整数，非数值（键串 / 遗留记录）一律按越界处理
function Grid.Grid.InRange(col, row)
    local c = tonumber(col)  -- 列号
    local r = tonumber(row)  -- 行号
    if not Util.IsFinite(c) or not Util.IsFinite(r) then
        Util.ErrorRate("inrange_bad", "InRange non-numeric col=" .. tostring(col) .. " row=" .. tostring(row))
        return false
    end
    c, r = math.floor(c), math.floor(r)
    if c < 0 or r < 0 then return false end
    if c >= Grid.Grid.columns or r >= Grid.Grid.rows then return false end
    return true
end
-- 夹紧层（负格号护栏）
-- 行号夹紧到 [0, rows-1]；网格未就绪（rows < 1）时返回 0
function Grid.Grid.ClampRow(row)
    local n = math.floor(tonumber(row) or 0)
    local rows = Grid.Grid.rows
    if not Util.IsFinite(rows) or rows < 1 then return 0, true end
    local maxRow = math.floor(rows) - 1
    if n < 0 then return 0, true end
    if n > maxRow then return maxRow, true end
    return n, false
end
-- 列号夹紧到 [0, columns-1]；网格未就绪时返回 0
function Grid.Grid.ClampCol(col)
    local n = math.floor(tonumber(col) or 0)
    local columns = Grid.Grid.columns
    if not Util.IsFinite(columns) or columns < 1 then return 0, true end
    local maxCol = math.floor(columns) - 1
    if n < 0 then return 0, true end
    if n > maxCol then return maxCol, true end
    return n, false
end
-- 格号夹紧：返回 col, row, clamped（clamped = true 表示至少一维被夹紧过）
function Grid.Grid.ClampCell(col, row)
    local c, clampedC = Grid.Grid.ClampCol(col)
    local r, clampedR = Grid.Grid.ClampRow(row)
    return c, r, (clampedC or clampedR) == true
end
-- 世界坐标 -> 夹紧后的格号。越界时返回夹紧值而不是 nil。
-- 需要"是否越界"的调用方看第三个返回值。
function Grid.Grid.CellFromWorldClamped(x, y)
    if not Util.IsFinite(x) or not Util.IsFinite(y) then return nil, nil, false end
    local size = Grid.Grid.cellSize
    if not Util.IsFinite(size) or size <= 0 then size = 32 end
    local rawCol = math.floor((x - Grid.Grid.originX) / size)
    local rawRow = math.floor((y - Grid.Grid.originY) / size)
    local col, row, clamped = Grid.Grid.ClampCell(rawCol, rawRow)
    return col, row, clamped
end
-- 格子键
function Grid.Grid.CellKey(col, row)
    return Util.FmtInt(col) .. ":" .. Util.FmtInt(row)
end
-- 鼠标 -> 世界坐标
-- ScreenToWorld(GetMousePos())：Forts 里屏幕坐标和世界坐标都是 2D 平面，
-- 任何一个环节失败都返回 nil（不该因此打断输入回调）
function Grid.Grid.MouseWorld()
    if type(GetMousePos) ~= "function" then return nil, nil end
    if type(ScreenToWorld) ~= "function" then return nil, nil end
    local screen = Util.SafeCall("GetMousePos")
    if screen == nil then return nil, nil end
    local world = Util.SafeCall("ScreenToWorld", screen)
    if world == nil then return nil, nil end
    local x, y = Util.XY(world)
    if x == nil then return nil, nil end
    return x, y
end
-- 鼠标所在格
function Grid.Grid.MouseCell()
    local x, y = Grid.Grid.MouseWorld()
    if x == nil then return nil, nil end
    return Grid.Grid.CellFromWorld(x, y)
end
