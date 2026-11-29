-- grid/items_bridge.lua —— 方块系统 -> _MCF_items 的发送队列
Grid.ItemsBridge = Grid.ItemsBridge or {}
Grid.ItemsBridge.queue = {}
Grid.ItemsBridge.MAX = 512
-- 兼容旧名字：其它模块可能还在引用 Grid.DropsBridge
Grid.DropsBridge = Grid.ItemsBridge
function Grid.ItemsBridge.Queue(event)
    if type(event) ~= "table" then return false end
    local q = Grid.ItemsBridge.queue
    if #q >= Grid.ItemsBridge.MAX then
-- 丢了比无限涨好；正常不会到这么多
        table.remove(q, 1)
    end
    q[#q + 1] = event
    return true
end
function Grid.ItemsBridge.Flush()
    local q = Grid.ItemsBridge.queue
    if #q == 0 then return true end
    if type(MCF_CallScript) ~= "function" then return false end
    local events = {}
    for i = 1, #q do events[i] = q[i] end
    local ok = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_items"), -1,
        "mcf_items_spawn_batch", { events }, nil)
    if ok then
        Grid.ItemsBridge.queue = {}
        Grid.ItemsBridge.failCount = 0
        return true
    end
-- 失败（物品模块没装/未加载/调用抛错）：保留，下一帧再试。
    Grid.ItemsBridge.failCount = (Grid.ItemsBridge.failCount or 0) + 1
    if Grid.ItemsBridge.failCount >= 25 then
        Grid.ItemsBridge.failCount = 0
        if #q > 0 then table.remove(q, 1) end
    end
    return false
end
