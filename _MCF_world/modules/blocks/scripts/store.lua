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
-- 全量替换纪元：重置 / 清空后递增，消费者据此丢弃旧坐标缓存
S.epoch = 0
S.colRev = {} -- 每列方块数据修订号（岩层顶格按列增量重扫）
S.watchers = {} -- 变更事件订阅者列表
S.emptyEvents = {} -- 无变更时供内部订阅者只读遍历
-- 登记一个增量变更订阅者，返回独立游标
function S.Watch()
    local w = { epoch = S.epoch, events = {} } -- 订阅游标
    S.watchers[#S.watchers + 1] = w
    return w
end
-- 注销订阅游标
function S.Unwatch(w)
    local ws = S.watchers
    local i
    for i = #ws, 1, -1 do
        if ws[i] == w then table.remove(ws, i); return true end
    end
    return false
end
-- 把一次真实格子变化分发给全部订阅者
function S.Publish(ev)
    local ws = S.watchers
    local i
    for i = 1, #ws do
        local list = ws[i].events
        list[#list + 1] = ev
    end
end
-- 取走游标自上次读取以来的变化；返回 nil 表示需要按当前数据全量重建
function S.Drain(w)
    if w == nil then return nil end
    if w.epoch ~= S.epoch then
        w.epoch = S.epoch
        w.events = {}
        return nil
    end
    local events = w.events
    if #events == 0 then return S.emptyEvents end
    w.events = {}
    return events
end
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
function S.Reset(rows)
    if not Util.IsFinite(rows) or rows < 1 then return false end
    S.stride = math.floor(rows)
    S.type = {}
    S.layer = {}
    S.colRev = {}
    S.epoch = S.epoch + 1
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
    S.colRev = {}
    S.epoch = S.epoch + 1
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
    local runStart, runLen = nil, 0 -- 连续新增格起点 / 长度
    for row = rowFrom, last do
        local idx = S.Index(col, row)
        if S.type[idx] == nil then
            S.type[idx] = blockType
            S.count = S.count + 1
            added = added + 1
            if runStart == nil then runStart = row end
            runLen = runLen + 1
        elseif runStart ~= nil then
            S.Publish({ col = col, row = runStart, count = runLen, old = 0, new = blockType })
            runStart, runLen = nil, 0
        end
        if layer ~= nil then S.layer[idx] = layer end
    end
    if runStart ~= nil then
        S.Publish({ col = col, row = runStart, count = runLen, old = 0, new = blockType })
    end
    S.segments = S.segments + 1
    if added > 0 then
        S.colRev[col] = (S.colRev[col] or 0) + 1
        S.rev = (S.rev or 0) + 1
    end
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
    local oldType = S.type[idx] -- 写入前的方块类型
    local changed = (oldType ~= blockType)
    if layer ~= nil and S.layer[idx] ~= layer then changed = true end
    if oldType == nil then S.count = S.count + 1 end
    S.type[idx] = blockType
    if layer ~= nil then S.layer[idx] = layer end
    if changed then
        S.colRev[col] = (S.colRev[col] or 0) + 1
        S.rev = (S.rev or 0) + 1
    end
    if oldType ~= blockType then
        S.Publish({ col = col, row = row, old = oldType or 0, new = blockType })
    end
    return true
end
function S.Remove(col, row)
    if S.stride < 1 then return false end
    local idx = S.Index(col, row)
    local oldType = S.type[idx] -- 移除前的方块类型
    if oldType == nil then return false end
    S.type[idx] = nil
-- 岩层标记不清：挖空 / 自然结构挖空后，矿洞背景仍按原地层来画
    S.count = S.count - 1
    S.colRev[col] = (S.colRev[col] or 0) + 1
    S.rev = (S.rev or 0) + 1
    S.Publish({ col = col, row = row, old = oldType, new = 0 })
    return true
end
function S.Total()
    return S.count
end
