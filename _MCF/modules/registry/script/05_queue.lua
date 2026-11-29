-- 05_queue.lua —— 延迟注册队列
-- 为什么需要它：Forts 的 mod 加载顺序由玩家的 mod 列表决定，外部模组很可能
-- 在 _MCF 之前被 dofile。那时 mcf_register_item 还不存在，直接调用就是 nil。
-- 于是约定一张全局表：
-- -- 外部模组 script.lua 开头，随便什么时候都能跑
-- MCF_REGISTRY_QUEUE = MCF_REGISTRY_QUEUE or {}
-- MCF_REGISTRY_QUEUE[#MCF_REGISTRY_QUEUE + 1] = {
-- kind = "item",
-- spec = { id = "mymod:flame_sword", weapon = "sword", damage = 12 },
-- }
-- _MCF 载入后会调 mcf_registry_drain() 把它们一次性登记掉，顺序与入队一致。
-- kind 也可以省略 —— 按字段猜（见 GuessKind），省得模组作者记种类名。
local __MCF_SCOPE = MCFModules.registry
local R = __MCF_SCOPE.Registry
-- 省略 kind 时的推断规则，从最特征化的字段往一般化排
function __MCF_SCOPE.GuessKind(spec)
    if type(spec) ~= "table" then return nil end
    if spec.output ~= nil and (spec.cells ~= nil or spec.inputs ~= nil
        or spec.pattern ~= nil or spec.ingredients ~= nil) then
        return "recipe"
    end
    if spec.output ~= nil and spec.input ~= nil then return "smelt" end
    if spec.hardness ~= nil or spec.material ~= nil then return "block" end
    if spec.handlers ~= nil or spec.hooks ~= nil then return "effect" end
    if spec.damage ~= nil and spec.id ~= nil and spec.maxStack == nil
        and spec.food == nil and spec.defense == nil then
        -- 伤害但没别的特征：多半是"武器种类"，也可能是物品；
        -- 有 sprite 就按物品走（物品更常见）
        if spec.sprite == nil and spec.icon == nil then return "weapon" end
    end
    return "item"
end
function __MCF_SCOPE.Drain()
    local queue = _G.MCF_REGISTRY_QUEUE
    if type(queue) ~= "table" or #queue == 0 then
        return { ok = true, added = 0, failed = 0 }
    end
    local added, failed = 0, 0
    local firstErr = nil
    local i
    for i = 1, #queue do
        local entry = queue[i]
        local kind, spec = nil, nil
        if type(entry) == "table" then
            kind = entry.kind or entry.type
            spec = entry.spec or entry.data or entry
        end
        if kind == nil then kind = __MCF_SCOPE.GuessKind(spec) end
        if type(kind) == "string" and type(spec) == "table" then
            local ret = R.Register(kind, spec, entry and (entry.source or "queue") or "queue")
            if type(ret) == "table" and ret.ok == true then
                added = added + 1
            else
                failed = failed + 1
                if firstErr == nil and type(ret) == "table" then firstErr = ret.err end
            end
        else
            failed = failed + 1
            if firstErr == nil then
                firstErr = "第 " .. i .. " 项既没 kind 也猜不出类型"
            end
        end
    end
    _G.MCF_REGISTRY_QUEUE = {}
    if added > 0 or failed > 0 then
        R.Fail("queue", "*", string.format("延迟队列: 成功 %d 失败 %d（%s）",
            added, failed, tostring(firstErr)))
    end
    return { ok = failed == 0, added = added, failed = failed, err = firstErr }
end
