-- MCF Blocks module: block storage.
-- Same layout as the framework: idx = col * rows + row + 1, parallel arrays.
-- Data arrives as run length segments from the framework (one segment = a
-- vertical run of the same block type), so a whole map costs only a few
-- thousand numbers over CallScript instead of one entry per block.
-- 岩层标记 layer 是格子属性（生成期地层快照）：方块被挖掉 / 换成别的方块时标记保留，
-- 矿洞背景与深度档继续按原地层计算。
MCFBlocks = MCFBlocks or {}
local S = {}
MCFBlocks.Store = S
S.type = {}
S.layer = {}
S.stride = 0
S.count = 0
S.segments = 0
-- 方块数据修订号：每次写入 / 清空自增，夜晚光照图据此判断是否需要重算
S.rev = 0
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
function S.Reset(rows)
    if not Util.IsFinite(rows) or rows < 1 then return false end
    S.stride = math.floor(rows)
    S.type = {}
    S.layer = {}
    S.count = 0
    S.segments = 0
    S.rev = (S.rev or 0) + 1
    return true
end
-- 无条件清空镜像内容，但保留 stride。
-- ★ 切维度必须走这里：Reset(rows) 在 rows<1 时直接返回 false 一行都不清，
-- 而切维度时 Grid.rows 不变、旧维度的格子全留着；LoadSegment 又是"只在空格
-- 写入"的幂等实现，残留格会把新维度的数据整批挡掉（日志表现：added=0，
-- total 卡在旧维度的格数），最后按 pass>3 用旧维度内容强行接管渲染。
function S.Clear()
    S.type = {}
    S.layer = {}
    S.count = 0
    S.segments = 0
    S.rev = (S.rev or 0) + 1
    return true
end
function S.Index(col, row)
    return col * S.stride + row + 1
end
function S.At(col, row)
    if S.stride < 1 then return 0 end
    if not Grid.InRange(col, row) then return 0 end
    return S.type[S.Index(col, row)] or 0
end
function S.LayerAt(col, row)
    if S.stride < 1 then return nil end
    return S.layer[S.Index(col, row)]
end
-- one vertical run: rows [rowFrom, rowFrom + count - 1] all have blockType
function S.LoadSegment(col, rowFrom, count, blockType, layer)
    if S.stride < 1 then return 0 end
    if not Util.IsFinite(col) or not Util.IsFinite(rowFrom) or not Util.IsFinite(count) then
        return 0
    end
    if count < 1 then return 0 end
    if not Grid.InRange(col, rowFrom) then return 0 end
    local last = rowFrom + count - 1
    if last >= S.stride then last = S.stride - 1 end
    if last >= Grid.rows - 1 then last = Grid.rows - 1 end
    local added = 0
    for row = rowFrom, last do
        local idx = S.Index(col, row)
        if S.type[idx] == nil then
            S.type[idx] = blockType
            S.count = S.count + 1
            added = added + 1
        end
        if layer ~= nil then S.layer[idx] = layer end
    end
    S.segments = S.segments + 1
    if added > 0 then S.rev = (S.rev or 0) + 1 end
    return added
end
-- 单格写入（群系模组后加的方块、草皮变化走这里）
--  和 LoadSegment 不同，这里会覆盖已有类型：一格从草变成别的草要换得掉。
--  layer 为 nil 时保留该格已有的岩层标记（地层是格子的属性，不随方块改变）。
function S.SetCell(col, row, blockType, layer)
    if S.stride < 1 then return false end
    if not Util.IsFinite(col) or not Util.IsFinite(row) then return false end
    if not Grid.InRange(col, row) then return false end
    if type(blockType) ~= "number" or blockType == 0 then return false end
    local idx = S.Index(col, row)
    local changed = (S.type[idx] ~= blockType)
    if layer ~= nil and S.layer[idx] ~= layer then changed = true end
    if S.type[idx] == nil then S.count = S.count + 1 end
    S.type[idx] = blockType
    if layer ~= nil then S.layer[idx] = layer end
    if changed then S.rev = (S.rev or 0) + 1 end
    return true
end
function S.Remove(col, row)
    if S.stride < 1 then return false end
    local idx = S.Index(col, row)
    if S.type[idx] == nil then return false end
    S.type[idx] = nil
-- 岩层标记不清：挖空 / 自然结构挖空后，矿洞背景仍按原地层来画
    S.count = S.count - 1
    S.rev = (S.rev or 0) + 1
    return true
end
function S.Total()
    return S.count
end
