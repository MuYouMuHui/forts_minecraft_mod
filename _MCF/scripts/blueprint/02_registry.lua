-- blueprint/02_registry.lua —— 蓝图定义登记与 data 物化
-- 定义写进 data.mcfBlueprint 后各端看到同一份蓝图表；登记本身只在本地入队。
Blueprint.defs = {}
Blueprint.pending = {}
Blueprint.failed = {}
Blueprint.rev = 0
-- 登记一份蓝图；同 key 幂等（重复登记不覆盖已物化的定义）
function Blueprint.Register(spec)
    local def, err = Blueprint.Normalize(spec)
    if def == nil then return { ok = false, err = err } end
    local key = def.key
    if Blueprint.defs[key] ~= nil then
        return { ok = true, key = key, existed = true }
    end
    if Blueprint.failed[key] ~= nil then
        return { ok = false, err = Blueprint.failed[key] }
    end
    Blueprint.defs[key] = def
    Blueprint.pending[#Blueprint.pending + 1] = key
    Blueprint.rev = Blueprint.rev + 1
    return { ok = true, key = key, pending = true }
end
-- 物理帧调用：把本端新登记的定义写进 data
function Blueprint.Materialise()
    if type(data) ~= "table" then return false end
    if #Blueprint.pending == 0 then return false end
    local root = data.mcfBlueprint
    if type(root) ~= "table" then
        root = { rev = 0, keys = {}, defs = {} }
        data.mcfBlueprint = root
    end
    local defs, keys = root.defs, root.keys
    local i
    for i = 1, #Blueprint.pending do
        local key = Blueprint.pending[i]
        local def = Blueprint.defs[key]
        if def ~= nil and defs[key] == nil then
            defs[key] = def
            keys[#keys + 1] = key
        end
    end
    Blueprint.pending = {}
    table.sort(keys)
    root.rev = (tonumber(root.rev) or 0) + 1
    Blueprint.cacheRev = nil
    Blueprint.allCache = nil
    return true
end
-- 权威定义：优先 data，回退本端
function Blueprint.Def(key)
    if type(key) ~= "string" then return nil end
    if type(data) == "table" and type(data.mcfBlueprint) == "table" then
        local def = data.mcfBlueprint.defs[key]
        if def ~= nil then return def end
    end
    return Blueprint.defs[key]
end
-- 全部定义（按 key 升序，保证各端遍历顺序一致）；按 rev 缓存，热路径不再每次排序
Blueprint.allCache = nil
Blueprint.allRev = nil
function Blueprint.All()
    local source = Blueprint.defs
    local rev = Blueprint.rev
    if type(data) == "table" and type(data.mcfBlueprint) == "table"
        and type(data.mcfBlueprint.defs) == "table" then
        source = data.mcfBlueprint.defs
        rev = tonumber(data.mcfBlueprint.rev) or rev
    end
    if Blueprint.allCache ~= nil and Blueprint.allRev == rev then
        return Blueprint.allCache
    end
    local keys = {}
    local key
    for key in pairs(source) do keys[#keys + 1] = key end
    table.sort(keys)
    local out = {}
    local i
    for i = 1, #keys do out[#out + 1] = source[keys[i]] end
    Blueprint.allCache = out
    Blueprint.allRev = rev
    return out
end
-- 换局清空本端登记（data 由引擎按局清理）
function Blueprint.Reset()
    Blueprint.defs = {}
    Blueprint.pending = {}
    Blueprint.failed = {}
    Blueprint.rev = 0
    Blueprint.cacheRev = nil
    Blueprint.allCache = nil
    Blueprint.allRev = nil
end