-- 01_core.lua —— 注册表存储层（唯一真源）
-- 设计要点
-- · 五种"东西"共用一套存储：item / block / recipe / smelt / kind（武器护甲分类）
-- · 注册是**幂等追加**：同 id 再注册一次会替换旧记录并 revision+1，
-- 外部模组可以放心在每局开始时重新登记自己的内容
-- · 任何非法输入都只写一条错误并返回 {ok=false, err=...}，绝不抛异常
-- （外部模组的 bug 不该让主框架整块挂掉）
-- · Revision 是全局面包屑：物品/方块/配方 UI 借它判断"要不要重建缓存"
local __MCF_SCOPE = MCFModules.registry
local R = {}
__MCF_SCOPE.Registry = R
MCFRegistry = R -- 全局别名：_MCF_world / 外部模组直接用它
R.VERSION = "1.0.0"
R.KINDS = { "item", "block", "recipe", "smelt", "weapon", "armor", "effect" }
R.STORES = {}
R.REVISION = 0
R.ERROR_LIMIT = 64
R.ERRORS = {}
R.CHANGE_LISTENERS = {}
local function Store(kind)
    local store = R.STORES[kind]
    if store ~= nil then return store end
    store = { list = {}, byId = {}, order = {}, nextSeq = 1 }
    R.STORES[kind] = store
    return store
end
R.Store = Store
-- 错误记录（只保留最近 ERROR_LIMIT 条，供 mcf_registry_errors 诊断）
function R.Fail(kind, id, message)
    local entry = {
        kind = tostring(kind or "?"),
        id = tostring(id or "?"),
        err = tostring(message or "unknown"),
    }
    R.ERRORS[#R.ERRORS + 1] = entry
    while #R.ERRORS > R.ERROR_LIMIT do table.remove(R.ERRORS, 1) end
    return { ok = false, err = entry.err, kind = entry.kind, id = entry.id }
end
function R.Errors(since)
    local out = {}
    local from = tonumber(since) or 1
    for i = from, #R.ERRORS do out[#out + 1] = R.ERRORS[i] end
    return out
end
-- 变更通知：签名 fn(kind, action, id, record)
function R.OnChange(fn)
    if type(fn) ~= "function" then return false end
    R.CHANGE_LISTENERS[#R.CHANGE_LISTENERS + 1] = fn
    return true
end
function R.Notify(kind, action, id, record)
    R.REVISION = R.REVISION + 1
    local i
    for i = 1, #R.CHANGE_LISTENERS do
        MCF_Invoke(R.CHANGE_LISTENERS[i], kind, action, id, record)
    end
end
function R.Version()
    return R.VERSION
end
function R.Revision()
    return R.REVISION
end
-- id 规范化：`mod:name` 命名空间原样保留；空 id 拒绝；
-- 不带命名空间的 id 若已存在，说明是"重新注册"，覆盖。
function R.NormalizeId(kind, id)
    if type(id) ~= "string" then return nil end
    local trimmed = id:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then return nil end
    if #trimmed > 96 then return nil end
    return trimmed
end
-- 注册/替换一条记录
-- spec 已由 Normalize(kind, spec) 处理过；raw 保留原始输入供诊断
function R.Put(kind, spec, raw, source)
    local store = Store(kind)
    local id = spec.id
    local existing = store.byId[id]
    local record = spec
    record.kind = kind
    record.source = source or (existing and existing.source) or "unknown"
    if existing ~= nil then
        record.seq = existing.seq
-- 替换后新表也要带 index：否则第二次替换读不到位置，list 写入直接抛 nil 索引
        local index = existing.index
        if type(index) ~= "number" or store.list[index] == nil or store.list[index].id ~= id then
            index = nil
            local i
            for i = 1, #store.list do
                if store.list[i] == existing or store.list[i].id == id then
                    index = i
                    break
                end
            end
        end
        if index == nil then index = #store.list + 1 end
        store.list[index] = record
        record.index = index
        store.byId[id] = record
        R.Notify(kind, "replace", id, record)
        return record
    end
    record.seq = store.nextSeq
    store.nextSeq = store.nextSeq + 1
    store.list[#store.list + 1] = record
    record.index = #store.list
    store.byId[id] = record
    store.order[#store.order + 1] = id
    R.Notify(kind, "add", id, record)
    return record
end
function R.Get(kind, id)
    local store = R.STORES[kind]
    if store == nil or type(id) ~= "string" then return nil end
    return store.byId[id]
end
function R.List(kind)
    local store = R.STORES[kind]
    if store == nil then return {} end
    return store.list
end
function R.Count(kind)
    local store = R.STORES[kind]
    if store == nil then return 0 end
    return #store.list
end
function R.Each(kind, fn)
    if type(fn) ~= "function" then return 0 end
    local list = R.List(kind)
    local n = 0
    local i
    for i = 1, #list do
        if MCF_Invoke(fn, list[i], i) then n = n + 1 end
    end
    return n
end
function R.Remove(kind, id)
    local store = R.STORES[kind]
    if store == nil then return false end
    local record = store.byId[id]
    if record == nil then return false end
    local rebuilt = {}
    local i
    for i = 1, #store.list do
        local item = store.list[i]
        if item.id ~= id then
            rebuilt[#rebuilt + 1] = item
            item.index = #rebuilt
        end
    end
    store.list = rebuilt
    store.byId[id] = nil
    local order = {}
    for i = 1, #store.order do
        if store.order[i] ~= id then order[#order + 1] = store.order[i] end
    end
    store.order = order
    R.Notify(kind, "remove", id, record)
    return true
end
function R.Clear(kind)
    local store = R.STORES[kind]
    if store == nil then return 0 end
    local n = #store.list
    R.STORES[kind] = nil
    R.Notify(kind, "clear", "*", nil)
    return n
end
-- 按名字/标签查找（配方匹配与 UI 搜索用）
function R.FindByName(kind, name)
    if type(name) ~= "string" then return nil end
    local list = R.List(kind)
    local i
    for i = 1, #list do
        local rec = list[i]
        if rec.id == name or rec.name == name then return rec end
    end
    return nil
end
-- 带标签检索：rec.tags = {"planks", "wood"} 这种
function R.FindByTag(kind, tag)
    local out = {}
    if type(tag) ~= "string" then return out end
    local list = R.List(kind)
    local i
    for i = 1, #list do
        local rec = list[i]
        local tags = rec.tags
        if type(tags) == "table" then
            local k
            for k = 1, #tags do
                if tags[k] == tag then
                    out[#out + 1] = rec
                    break
                end
            end
        end
    end
    return out
end
-- 整表导出（跨端复制给 _MCF_world 时用，字段全部是可序列化的标量）
function R.Export(kind)
    local out = {}
    local list = R.List(kind)
    local i
    for i = 1, #list do out[#out + 1] = list[i] end
    return out
end
function R.Summary()
    local parts = {}
    local i
    for i = 1, #R.KINDS do
        local kind = R.KINDS[i]
        parts[#parts + 1] = string.format("%s=%d", kind, R.Count(kind))
    end
    return string.format("v%s rev%d %s", R.VERSION, R.REVISION, table.concat(parts, " "))
end
