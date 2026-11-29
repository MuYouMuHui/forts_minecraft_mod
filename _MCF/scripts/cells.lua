--  grid/cells.lua —— 格子占用表
--  格子本身是隐式的（O(1) 反解），但"这个格子里有什么"需要记录，
--  所以只有被用过的格子才会在这里留下一条记录。
--  这是网格检查函数里"指定格子是否有某物体"的实现。
Grid.Cells = {}
local GridGrid = Grid.Grid
local Util = Grid.Utils
-- cellKey -> { col, row, payload }
Grid.Cells.map = {}
-- 某一格是否有物体
function Grid.Cells.Has(col, row)
    if not GridGrid.InRange(col, row) then return false end
    return Grid.Cells.map[GridGrid.CellKey(col, row)] ~= nil
end
-- 取某一格的记录
function Grid.Cells.Get(col, row)
    if not GridGrid.InRange(col, row) then return nil end
    return Grid.Cells.map[GridGrid.CellKey(col, row)]
end
-- 占格：payload 只存纯数据，key 天然去重
function Grid.Cells.Put(col, row, payload)
    if not GridGrid.InRange(col, row) then return false end
    Grid.Cells.map[GridGrid.CellKey(col, row)] = {
        col = col,
        row = row,
        payload = payload,
    }
    return true
end
-- 释放格子
function Grid.Cells.Release(col, row)
    if not GridGrid.InRange(col, row) then return false end
    local key = GridGrid.CellKey(col, row)
    if Grid.Cells.map[key] == nil then return false end
    Grid.Cells.map[key] = nil
    return true
end
-- 清空
function Grid.Cells.Clear()
    Grid.Cells.map = {}
end
function Grid.Cells.Count()
    return Util.CountKeys(Grid.Cells.map)
end
--  相邻格（Pawn 行走 / 方块连接判定要用）
-- 上下左右四邻，返回合法邻居的 col, row 列表
function Grid.Cells.Neighbours(col, row)
    local out = {}
    local deltas = {
        { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    }
    for i = 1, #deltas do
        local c = col + deltas[i][1]
        local r = row + deltas[i][2]
        if GridGrid.InRange(c, r) then
            out[#out + 1] = { col = c, row = r }
        end
    end
    return out
end
-- 指定格是否被四周包围（用于判断方块是否悬空）
function Grid.Cells.IsEnclosed(col, row)
    local neighbours = Grid.Cells.Neighbours(col, row)
    if #neighbours < 4 then return false end
    for i = 1, #neighbours do
        if not Grid.Cells.Has(neighbours[i].col, neighbours[i].row) then
            return false
        end
    end
    return true
end
