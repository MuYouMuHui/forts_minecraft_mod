-- 04_api.lua —— 对外的注册接口（外部模组只需认这一层）
-- 统一约定：所有 mcf_register_* / mcf_registry_* 返回一张表
-- { ok = true, id = "mymod:flame_sword", rev = 12 }
-- { ok = false, err = "item 需要 id（...）", kind = "item", id = "?" }
-- 不会抛异常，不会静默失败 —— 失败原因能从 mcf_registry_errors() 里查。
-- 最常用的五个：
-- mcf_register_item{ ... } 物品（武器/护甲/食物/工具都走这里）
-- mcf_register_block{ ... } 方块
-- mcf_register_recipe{ ... } 合成配方
-- mcf_register_smelting{ ... } 熔炼配方
-- mcf_effect_bind(id, hook, fn) 给 id 挂效果
local __MCF_SCOPE = MCFModules.registry
local R = __MCF_SCOPE.Registry
-- 下游"接线"表：kind -> function(record)。
-- 注册器本身不认识物品系统 / 方块系统；谁想接管某一类，就 AddSink 注册个函数。
-- 注册发生在 sink 之前的内容会先压在 PENDING 里，sink 上线时自动重放。
R.SINKS = {}
R.PENDING = {}
function R.AddSink(kind, fn)
    if type(fn) ~= "function" then return false end
    R.SINKS[kind] = fn
    local pending = R.PENDING[kind]
    if type(pending) == "table" then
        local i
        for i = 1, #pending do MCF_Invoke(fn, pending[i]) end
        R.PENDING[kind] = nil
    end
    return true
end
function R.Commit(kind, record)
    local sink = R.SINKS[kind]
    if type(sink) == "function" then
        local ok, err = MCF_Invoke(sink, record)
        if not ok then
            return R.Fail(kind, record.id, "下游接线失败: " .. tostring(err))
        end
        return true
    end
    local pending = R.PENDING[kind]
    if pending == nil then
        pending = {}
        R.PENDING[kind] = pending
    end
    pending[#pending + 1] = record
    return true
end
local function NextId(kind)
    local store = R.Store(kind)
    local n = store.nextSeq
    local id
    repeat
        id = string.format("%s%d", string.sub(kind, 1, 1), n)
        n = n + 1
    until store.byId[id] == nil
    return id
end
-- 统一注册入口 --------------------------------------------------------------
function R.Register(kind, input, source)
    if R.STORES[kind] == nil and kind ~= "effect" then
        local known = false
        local i
        for i = 1, #R.KINDS do
            if R.KINDS[i] == kind then known = true end
        end
        if not known then
            return R.Fail(kind, "?", "未知注册类型: " .. tostring(kind))
        end
    end
    local spec, err = R.Normalize(kind, input)
    if spec == nil then
        local hint = "?"
        if type(input) == "table" then hint = input.id or input.name or input.item or "?" end
        return R.Fail(kind, hint, tostring(err))
    end
    if spec.id == nil then spec.id = NextId(kind) end
    local record = R.Put(kind, spec, input, source)
    R.Commit(kind, record)
-- spec.effects：{hook = handler} 直接绑；spec.effectRefs = {"mymod:burn"} 引已有效果
    if type(spec.effects) == "table" then R.BindEffects(record.id, spec.effects) end
    if type(spec.effectRefs) == "table" then R.BindEffectRefs(record.id, spec.effectRefs) end
    if kind == "effect" and type(spec.handlers) == "table" then
        R.BindEffects(record.id, spec.handlers)
    end
    R.Emit(kind .. ".define", { owner = record.id, record = record })
    return { ok = true, id = record.id, kind = kind, rev = R.REVISION }
end
function R.RegisterMany(list, source)
    if type(list) ~= "table" then
        return R.Fail("many", "?", "需要数组")
    end
    local okCount, failCount = 0, 0
    local firstErr = nil
    local i
    for i = 1, #list do
        local entry = list[i]
        local kind, spec = nil, nil
        if type(entry) == "table" then
            kind = entry.kind or entry.type
            spec = entry.spec or entry.data or entry
        end
        if type(kind) == "string" then
            local ret = R.Register(kind, spec, source)
            if ret.ok == true then
                okCount = okCount + 1
            else
                failCount = failCount + 1
                if firstErr == nil then firstErr = ret end
            end
        else
            failCount = failCount + 1
            if firstErr == nil then firstErr = R.Fail("many", "?", "第 " .. i .. " 项缺 kind") end
        end
    end
    return {
        ok = failCount == 0,
        added = okCount,
        failed = failCount,
        err = firstErr and firstErr.err or nil,
        rev = R.REVISION,
    }
end
-- 对外全局函数 --------------------------------------------------------------
local function Alias(name, fn)
    if type(_G[name]) ~= "function" then _G[name] = fn end
end
Alias("mcf_registry_version", function() return R.Version() end)
Alias("mcf_registry_revision", function() return R.Revision() end)
Alias("mcf_registry_summary", function() return R.Summary() end)
Alias("mcf_registry_hooks", function() return { ok = true, data = R.Hooks() } end)
Alias("mcf_registry_errors", function(since)
    local list = R.Errors(since)
    return { ok = true, data = list, count = #list }
end)
Alias("mcf_registry_list", function(kind)
    if type(kind) ~= "string" then
        local all = {}
        local i
        for i = 1, #R.KINDS do
            all[R.KINDS[i]] = R.Export(R.KINDS[i])
        end
        return { ok = true, data = all }
    end
    return { ok = true, data = R.Export(kind) }
end)
Alias("mcf_registry_get", function(kind, id)
    local rec = R.Get(kind, id)
    if rec == nil then return { ok = false, err = "not found", kind = kind, id = id } end
    return { ok = true, data = rec }
end)
Alias("mcf_registry_count", function(kind)
    return R.Count(kind)
end)
Alias("mcf_registry_remove", function(kind, id)
    local removed = R.Remove(kind, id)
    if removed then R.Unbind(tostring(id)) end
    return { ok = removed, id = id, kind = kind }
end)
Alias("mcf_registry_tags", function(kind, tag)
    return { ok = true, data = R.FindByTag(kind, tag) }
end)
-- 注册入口
Alias("mcf_register_item", function(spec) return R.Register("item", spec, "api") end)
Alias("mcf_register_block", function(spec) return R.Register("block", spec, "api") end)
Alias("mcf_register_recipe", function(spec) return R.Register("recipe", spec, "api") end)
Alias("mcf_register_smelting", function(spec) return R.Register("smelt", spec, "api") end)
Alias("mcf_register_weapon", function(spec) return R.Register("weapon", spec, "api") end)
Alias("mcf_register_armor", function(spec) return R.Register("armor", spec, "api") end)
Alias("mcf_register_effect", function(spec) return R.Register("effect", spec, "api") end)
Alias("mcf_register_many", function(list) return R.RegisterMany(list, "api") end)
-- 效果
Alias("mcf_effect_bind", function(owner, hook, handler)
    return R.Bind(owner, hook, handler)
end)
Alias("mcf_effect_unbind", function(owner, hook)
    return R.Unbind(owner, hook)
end)
Alias("mcf_effect_emit", function(hook, ctx)
    return { ok = true, data = R.Emit(hook, ctx) }
end)
Alias("mcf_effect_count", function(hook)
    if type(hook) == "string" then
        local list = R.BINDINGS[hook]
        return (list ~= nil) and #list or 0
    end
    return R.BindingCount()
end)
-- 队列：给"在 _MCF 之前加载"的模组用。他们只要能写全局表就能登记内容。
Alias("mcf_registry_queue", function(entry)
    if type(entry) ~= "table" then return { ok = false, err = "entry 必须是表" } end
    local queue = _G.MCF_REGISTRY_QUEUE
    if type(queue) ~= "table" then
        queue = {}
        _G.MCF_REGISTRY_QUEUE = queue
    end
    queue[#queue + 1] = entry
    return { ok = true, pending = #queue }
end)
Alias("mcf_registry_drain", function()
    return __MCF_SCOPE.Drain()
end)
Alias("mcf_registry_import", function(kind, list, source)
    if type(list) ~= "table" then return { ok = false, err = "需要数组" } end
    return R.ImportMany(kind, list, source)
end)
-- 导入：把框架自带的既有内容登记进注册器，让外部模组查得到、读得到、覆盖得了。
-- 与 Register 的区别：不落 sink、不触发 define 效果 —— 这些内容本来就已经
-- 在各自的表里生效了，再走一遍 sink 会重复注册。
function R.Import(kind, input, source)
    local spec, err = R.Normalize(kind, input)
    if spec == nil then
        local hint = "?"
        if type(input) == "table" then hint = input.id or input.name or input.item or "?" end
        return R.Fail(kind, hint, tostring(err))
    end
    if spec.id == nil then spec.id = NextId(kind) end
    local record = R.Put(kind, spec, input, source or "builtin")
    return { ok = true, id = record.id, kind = kind, rev = R.REVISION }
end
function R.ImportMany(kind, list, source)
    if type(list) ~= "table" then return { ok = false, added = 0, failed = 0 } end
    local added, failed = 0, 0
    local i
    for i = 1, #list do
        local ret = R.Import(kind, list[i], source)
        if ret.ok == true then added = added + 1 else failed = failed + 1 end
    end
    return { ok = failed == 0, added = added, failed = failed }
end
MCFRegistry.Internal = {
    NextId = NextId,
    Import = R.Import,
    ImportMany = R.ImportMany,
}
