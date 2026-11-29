-- 03_effects.lua —— 效果回调分发
-- 这是"让它触发想要的效果"的那一层：外部模组给某件物品 / 某个方块挂上
-- hook，主框架在关键时刻 Emit，回调可以读 ctx、改数值、或 cancelled=true 拦下。
-- 回调有两种写法（都支持，模组作者按方便选）：
-- 1) 直接给函数 —— 与 _MCF 同环境加载的模组用这种
-- mcf_effect_bind("mymod:flame_sword", "item.attack", function(ctx) ctx.damage = ctx.damage + 3 end)
-- 2) 给 {script=, fn=} —— 别人的 workshop mod 用这种（跨脚本调用）
-- mcf_effect_bind("mymod:flame_sword", "item.attack",
-- { script = "mods/1234567/script.lua", fn = "MyMod_OnHit" })
-- ctx 是可写表：改 ctx.amount / ctx.damage 之类就等于改结果；
-- ctx.cancelled = true 表示"这件事别按默认逻辑走了"，同时后续绑定者不再收到。
local __MCF_SCOPE = MCFModules.registry
local R = __MCF_SCOPE.Registry
-- 钩子清单。写在最上面，外部模组直接 mcf_registry_hooks() 拿全集自检。
R.HOOKS = {
    -- 物品生命周期。ctx: { item=, actor=, team=, amount=, count= }
    "item.define",
    "item.pickup",
    "item.drop",
    "item.use",
    "item.equip",
    "item.unequip",
    -- 吃：ctx.food / ctx.heal / ctx.sat 可改；cancelled 表示不消耗
    "item.eat",
    -- 近战命中前：ctx.damage 可改，ctx.target 是受击者
    "item.attack",
    -- 被攻击时（护甲在这里生效）：ctx.damage 可改，ctx.attacker 是攻击者
    "item.attacked",
    -- 持有者每帧：ctx.actor；别在这里做重活（每帧都调）
    "item.tick",
    -- 方块：ctx.block / ctx.actor / ctx.col / ctx.row / ctx.item
    "block.place",
    "block.break",
    "block.interact",
    "block.tick",
    -- 合成 / 熔炼：ctx.output / ctx.cells / ctx.count 可改；cancelled 阻止
    "craft.before",
    "craft.after",
    "smelt.before",
    "smelt.after",
    -- 玩家：ctx.actor / ctx.team / ctx.amount
    "player.spawn",
    "player.damage",
    "player.heal",
    "player.death",
}
R.HOOK_SET = {}
do
    local i
    for i = 1, #R.HOOKS do R.HOOK_SET[R.HOOKS[i]] = true end
end
R.BINDINGS = {}
R.BIND_LIMIT = 64 -- 单个 hook 的绑定者上限，防外部模组无脑刷
R.BIND_COUNT = 0
local function CallHandler(binding, ctx)
    local handler = binding.handler
    if type(handler) == "function" then
        local ok, ret = MCF_Invoke(handler, ctx)
        if ok and type(ret) == "table" then return ret end
        return nil
    end
    if type(handler) == "table" then
        local script = handler.script or handler.path or handler.callScript
        local fn = handler.fn or handler["function"] or handler.callback
        if type(script) == "string" and type(fn) == "string" then
            local ret = MCF_CallScript(script, -1, fn, { ctx }, nil)
            if type(ret) == "table" then
                if type(ret.data) == "table" then return ret.data end
                if type(ret.ok) == "boolean" then return nil end
                return ret
            end
        end
    end
    return nil
end
-- 绑定：owner 通常是物品/方块的 id，方便用 mcf_effect_unbind 整组摘掉
function R.Bind(owner, hook, handler)
    if type(hook) ~= "string" or R.HOOK_SET[hook] ~= true then
        return R.Fail("effect", tostring(hook), "未知 hook: " .. tostring(hook))
    end
    if type(handler) ~= "function" and type(handler) ~= "table" then
        return R.Fail("effect", tostring(owner), "handler 必须是函数或 {script=,fn=}")
    end
    local list = R.BINDINGS[hook]
    if list == nil then
        list = {}
        R.BINDINGS[hook] = list
    end
    if #list >= R.BIND_LIMIT then
        return R.Fail("effect", tostring(hook), "绑定数超过上限 " .. tostring(R.BIND_LIMIT))
    end
    local binding = {
        owner = tostring(owner or "?"),
        hook = hook,
        handler = handler,
    }
    list[#list + 1] = binding
    R.BIND_COUNT = R.BIND_COUNT + 1
    return { ok = true, hook = hook, owner = binding.owner, count = #list }
end
function R.Unbind(owner, hook)
    local key = tostring(owner or "?")
    local removed = 0
    local hooks = {}
    if type(hook) == "string" then
        hooks[1] = hook
    else
        local i
        for i = 1, #R.HOOKS do hooks[#hooks + 1] = R.HOOKS[i] end
    end
    local h
    for h = 1, #hooks do
        local list = R.BINDINGS[hooks[h]]
        if list ~= nil then
            local kept = {}
            local i
            for i = 1, #list do
                if list[i].owner ~= key then
                    kept[#kept + 1] = list[i]
                else
                    removed = removed + 1
                end
            end
            R.BINDINGS[hooks[h]] = kept
        end
    end
    R.BIND_COUNT = R.BIND_COUNT - removed
    if R.BIND_COUNT < 0 then R.BIND_COUNT = 0 end
    return { ok = true, removed = removed }
end
-- spec.effects = { ["item.attack"] = fn 或 {script=,fn=} } 批量绑定
function R.BindEffects(owner, effects)
    if type(effects) ~= "table" then return 0 end
    local n = 0
    local hook, handler
    for hook, handler in pairs(effects) do
        local ret = R.Bind(owner, hook, handler)
        if type(ret) == "table" and ret.ok == true then n = n + 1 end
    end
    return n
end
-- spec.effects 还允许引用已登记的效果 id：effects = {"mymod:burning"}
function R.BindEffectRefs(owner, refs)
    if type(refs) ~= "table" then return 0 end
    local n = 0
    local i
    for i = 1, #refs do
        local effect = R.Get("effect", refs[i])
        if effect ~= nil then n = n + R.BindEffects(owner, effect.handlers) end
    end
    return n
end
function R.HasBindings(hook)
    local list = R.BINDINGS[hook]
    return list ~= nil and #list > 0
end
-- 分发。ctx 会被就地修改并返回；调用方只看 ctx.cancelled 和数值字段。
-- ctx.owner 给了就只叫该 owner 的绑定（外加 owner=="*" 的全局监听），
-- 这样"手上这把剑"的效果不会串到"背包里另外十把"上去。
function R.Emit(hook, ctx)
    local list = R.BINDINGS[hook]
    if list == nil or #list == 0 then return ctx end
    if type(ctx) ~= "table" then ctx = {} end
    ctx.hook = hook
    local owner = ctx.owner
    local i
    for i = 1, #list do
        local binding = list[i]
        if owner == nil or binding.owner == owner or binding.owner == "*" then
            local ret = CallHandler(binding, ctx)
            if type(ret) == "table" then
                local k, v
                for k, v in pairs(ret) do
                    if k ~= "hook" then ctx[k] = v end
                end
            end
            if ctx.cancelled == true then break end
        end
    end
    return ctx
end
-- 给调用方的便捷包装：拿一个默认 ctx，Emit，返回几个常用字段
function R.EmitItem(hook, item, actor, extra)
    local ctx = {
        owner = item,
        item = item,
        actor = actor,
        cancelled = false,
    }
    if type(extra) == "table" then
        local k, v
        for k, v in pairs(extra) do ctx[k] = v end
    end
    return R.Emit(hook, ctx)
end
function R.Hooks()
    local out = {}
    local i
    for i = 1, #R.HOOKS do out[i] = R.HOOKS[i] end
    return out
end
function R.BindingCount()
    return R.BIND_COUNT
end
