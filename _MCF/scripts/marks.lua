--  grid/marks.lua —— 玩家格子标记（左键点选）
--  只做一件事：记住玩家点过哪些格子，并把它们画成一个红色方框。
--  左键：标记 / 再点一次取消；右键：取消。
--  地形取样和地形方块已经拆到 terrain/ 与 blocks/，这里不再碰地形数据。
--  标记只存在本机，不写共享状态（data），不影响战局，也不参与同步。
Grid.Marks = {}
local Config = Grid.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Lines = Grid.Lines
-- 键 "col:row" -> { col, row, user = true }
Grid.Marks.map = {}
-- 本帧画出的标记线数（给读数面板看）
Grid.Marks.DrawCount = 0
-- 格子键（和 Grid.Grid.CellKey 保持一致）
function Grid.Marks.Key(col, row)
    return GridGrid.CellKey(col, row)
end
-- 取一格的标记，没有返回 nil
function Grid.Marks.Get(col, row)
    return Grid.Marks.map[Grid.Marks.Key(col, row)]
end
-- 取一格的标记，没有就建一个空壳
function Grid.Marks.Ensure(col, row)
    local key = Grid.Marks.Key(col, row)
    local cell = Grid.Marks.map[key]
    if cell == nil then
        cell = { col = col, row = row }
        Grid.Marks.map[key] = cell
    end
    return cell
end
-- 左键：同一格再点一次就是取消。返回 true = 现在是已标记状态
function Grid.Marks.ToggleUser(col, row)
    if col == nil or row == nil then return false end
    if not GridGrid.InRange(col, row) then return false end
    local cell = Grid.Marks.Ensure(col, row)
    if cell.user then
        cell.user = nil
        return false
    end
    cell.user = true
    return true
end
-- 右键：取消这一格的玩家标记
function Grid.Marks.RemoveUser(col, row)
    local cell = Grid.Marks.Get(col, row)
    if cell == nil or not cell.user then return false end
    cell.user = nil
    return true
end
-- 这一格有没有玩家标记
function Grid.Marks.HasUser(col, row)
    local cell = Grid.Marks.Get(col, row)
    return cell ~= nil and cell.user == true
end
-- 清空所有标记
function Grid.Marks.Clear()
    Grid.Marks.map = {}
    Grid.Marks.DrawCount = 0
end
-- 有标记的格子总数
function Grid.Marks.Count()
    return Util.CountKeys(Grid.Marks.map)
end
-- 玩家标记的格子数
function Grid.Marks.CountUser()
    local n = 0
    for _, cell in pairs(Grid.Marks.map) do
        if cell.user then n = n + 1 end
    end
    return n
end
--  绘制（渲染帧，SpawnLine 每帧重画）
-- 画一个方框（4 条线），返回 false = 本帧预算耗尽
local function DrawBox(cx, cy, half, colour, z, duration)
    local x0, x1 = cx - half, cx + half
    local y0, y1 = cy - half, cy + half
    if not Lines.Spawn(x0, y0, x1, y0, colour, z, duration) then return false end
    if not Lines.Spawn(x1, y0, x1, y1, colour, z, duration) then return false end
    if not Lines.Spawn(x1, y1, x0, y1, colour, z, duration) then return false end
    if not Lines.Spawn(x0, y1, x0, y0, colour, z, duration) then return false end
    return true
end
function Grid.Marks.Draw(timeDelta)
    Grid.Marks.DrawCount = 0
    if not Config.MarkEnabled then return end
    if not GridGrid.IsReady() then return end
    if Util.CountKeys(Grid.Marks.map) == 0 then return end
    local userColour = Lines.MakeColour(Config.MarkUserColour)
    if userColour == nil then return end
    local z = Config.MarkZ
    if not Util.IsFinite(z) then z = -200 end
    local duration = Config.MarkDuration
    if not Util.IsFinite(duration) or duration <= 0 then duration = 0.25 end
    Lines.Begin(Config.MarkMaxLines)
    local colFrom, colTo, rowFrom, rowTo = Lines.ViewExtents(0)
    local size = GridGrid.cellSize
    local userHalf = size * Config.MarkUserScale * 0.5
    if not Util.IsFinite(userHalf) or userHalf <= 0 then userHalf = size * 0.46 end
    for _, cell in pairs(Grid.Marks.map) do
        if cell.user then
            local col, row = cell.col, cell.row
            if col >= colFrom and col <= colTo and row >= rowFrom and row <= rowTo then
                local cx, cy = GridGrid.WorldFromCell(col, row)
                if cx ~= nil then
                    if not DrawBox(cx, cy, userHalf, userColour, z, duration) then
                        Grid.Marks.DrawCount = Lines.Count
                        return
                    end
                end
            end
        end
    end
    Grid.Marks.DrawCount = Lines.Count
end
