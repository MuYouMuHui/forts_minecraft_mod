-- structure/02_registry.lua —— 结构注册表
-- 定义存进 data.mcfStruct，让每个端都能看到同一份权威结构表；
-- 注册调用本身只在本地入队，物化发生在物理帧。
-- 注册表：key -> def（本端）
Structure.defs = {}
-- 本端新登记、还没物化的 key 列表
Structure.pending = {}
-- 注册失败记录：key -> 原因
Structure.failed = {}
-- 版本号：任何定义变化 +1
Structure.rev = 0
-- 按维度分组的 key 列表缓存
local byDimCache, byDimRev = nil, -1
-- 登记一份结构；同 key 幂等（重复登记不覆盖已物化的定义）
function Structure.Register(spec)
    local def, err = Structure.Normalize(spec)
    if def == nil then return { ok = false, err = err } end
    local key = def.key
    local existing = Structure.defs[key]
    if existing ~= nil then
        return { ok = true, key = key, existed = true }
    end
    if Structure.failed[key] ~= nil then
        return { ok = false, err = Structure.failed[key] }
    end
    Structure.defs[key] = def
    Structure.salts[def.salt] = key
    Structure.pending[#Structure.pending + 1] = key
    Structure.rev = Structure.rev + 1
    return { ok = true, key = key, pending = true }
end
-- 物理帧调用：把本端新登记的定义写进 data，各端据此得到同一份结构表
function Structure.Materialise()
    if type(data) ~= "table" then return false end
    if #Structure.pending == 0 then return false end
    local root = data.mcfStruct
    if type(root) ~= "table" then
        root = { rev = 0, keys = {}, defs = {} }
        data.mcfStruct = root
    end
    local defs = root.defs
    local keys = root.keys
    local i
    for i = 1, #Structure.pending do
        local key = Structure.pending[i]
        local def = Structure.defs[key]
        if def ~= nil and defs[key] == nil then
            defs[key] = def
            keys[#keys + 1] = key
        end
    end
    Structure.pending = {}
    table.sort(keys)
    root.rev = (tonumber(root.rev) or 0) + 1
    byDimCache = nil
    return true
end
-- 权威定义：优先 data，回退本端
function Structure.Def(key)
    if type(key) ~= "string" then return nil end
    if type(data) == "table" and type(data.mcfStruct) == "table" then
        local def = data.mcfStruct.defs[key]
        if def ~= nil then return def end
    end
    return Structure.defs[key]
end
-- 某维度的全部结构（按 key 升序，保证各端遍历顺序一致）
function Structure.ForDim(dim)
    local value = tonumber(dim) or 0
    local root = (type(data) == "table") and data.mcfStruct or nil
    local rev = root ~= nil and (tonumber(root.rev) or 0) or Structure.rev
    if byDimCache == nil or byDimRev ~= rev then
        byDimCache = {}
        byDimRev = rev
        local source = root ~= nil and root.defs or Structure.defs
        local key, def
        for key, def in pairs(source) do
            local d = tonumber(def.dim) or 0
            local bucket = byDimCache[d]
            if bucket == nil then bucket = {}; byDimCache[d] = bucket end
            bucket[#bucket + 1] = key
        end
        local d, bucket
        for d, bucket in pairs(byDimCache) do table.sort(bucket) end
    end
    return byDimCache[value] or {}
end
-- 结构总数
function Structure.Count()
    local root = (type(data) == "table") and data.mcfStruct or nil
    local source = root ~= nil and root.defs or Structure.defs
    local n = 0
    local _
    for _ in pairs(source) do n = n + 1 end
    return n
end
-- 换局清空本端登记（data 由引擎按局清理）
function Structure.Reset()
    Structure.defs = {}
    Structure.pending = {}
    Structure.failed = {}
    Structure.salts = {}
    Structure.rev = 0
    byDimCache = nil
    byDimRev = -1
end
