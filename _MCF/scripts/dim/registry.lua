-- dim/registry.lua —— 维度注册表：声明校验、索引分配、物化到 data
Dim = {}
-- 主世界索引固定为 0，永远不写进 data：旧存档天然就是"只有主世界"
Dim.OVERWORLD = 0
-- 固定索引留给具名拓展模组，动态索引从 100 起，上限 255（载荷里最多 3 位十进制）
Dim.FIXED_MAX = 99
Dim.DYNAMIC_MIN = 100
Dim.INDEX_MAX = 255
Dim.VERSION = 1
-- 待物化的声明：key -> def（本端已登记，索引还没确认）
Dim.pending = {}
-- 本端声明过的全部 def：key -> def（物化前的索引查询走这里）
Dim.known = {}
-- 注册被拒的原因：key -> 原因串
Dim.failed = {}
-- 本机玩家当前所在维度，只用于渲染 / 碰撞 / HUD，不参与任何共享判定
Dim.localIndex = Dim.OVERWORLD
-- 协议整数的统一校验：排除非数、无穷、小数与越界
local function Integer(value, minimum, maximum)
    local number = tonumber(value)
    if not number or number ~= number or number < minimum or number > maximum then return nil end
    if number ~= math.floor(number) then return nil end
    return number
end
Dim.Integer = Integer
-- 主世界定义：常驻，不进 data
local OVERWORLD_DEF = {
    key = "overworld", index = 0, name = "overworld", solid = true,
}
function Dim.OverworldDef()
    return OVERWORLD_DEF
end
-- data.mcfDim；还没物化时返回 nil
function Dim.Root()
    if type(data) ~= "table" then return nil end
    local root = data.mcfDim
    if type(root) ~= "table" then return nil end
    if type(root.defs) ~= "table" then return nil end
    return root
end
-- 把一份外部声明归一化成内部 def；失败返回 nil + 原因
function Dim.Normalize(spec)
    if type(spec) ~= "table" then return nil, "not_table" end
    local key = spec.key
    if type(key) ~= "string" or key == "" or #key > 32 then return nil, "bad_key" end
-- 键要原样进同步载荷（"dim" 字段不支持字符串，索引才是载荷里的形态），
-- 所以这里只允许小写字母 / 数字 / 下划线，避免跨端大小写与转义差异
    if string.match(key, "^[%l%d_]+$") == nil then return nil, "bad_key" end
    if key == OVERWORLD_DEF.key then return nil, "reserved_key" end
    local fixed = 0
    if spec.fixed ~= nil and spec.fixed ~= 0 then
        fixed = Integer(spec.fixed, 1, Dim.FIXED_MAX)
        if fixed == nil then return nil, "bad_fixed" end
    end
    local name = spec.name
    if type(name) ~= "string" or name == "" or #name > 48 then name = key end
    local def = {
        key = key,
        index = 0,
        name = name,
        fixed = fixed,
        priority = Integer(spec.priority, -9999, 9999) or 0,
        solid = spec.solid ~= false,
        terrain = spec.terrain,
    }
    return def
end
-- 登记一份维度声明：纯本地入队，不写 data、不发事件
-- 返回 { ok, key, index, pending }；index = -1 表示还没物化
function Dim.Register(spec)
    local def, err = Dim.Normalize(spec)
    if def == nil then return { ok = false, err = err } end
    local key = def.key
    local root = Dim.Root()
    if root ~= nil then
-- data 里的键是带前缀的存储键（见 Dim.StoredKey），幂等判断必须同键
        local existing = root.defs[Dim.StoredKey(key)]
        if existing ~= nil then
-- 幂等：同键重复登记直接回已冻结的索引，绝不改定义
            Dim.known[key] = def
            def.index = existing.index
            return { ok = true, key = key, index = existing.index, pending = false, existed = true }
        end
    end
    local taken = Dim.known[key]
    if taken ~= nil then
        if taken.fixed == def.fixed and Dim.failed[key] == nil then
            return { ok = true, key = key, index = taken.index, pending = true, existed = true }
        end
    end
    if Dim.failed[key] ~= nil then
        return { ok = false, err = Dim.failed[key] }
    end
    Dim.known[key] = def
    Dim.pending[key] = def
    return { ok = true, key = key, index = def.fixed > 0 and def.fixed or -1, pending = true }
end
-- 索引是否已被某个键占用
local function Occupied(defs, index)
    for key, def in pairs(defs) do
        if def.index == index then return key end
    end
    return nil
end
-- 物理帧调用：把本端新登记的声明写进 data，索引在此刻冻结
-- 同批到达的多个声明按 (priority 升序, key 升序) 排序后再分配，保证各端结果一致
function Dim.Materialise()
    if type(data) ~= "table" then return false end
    local root = Dim.Root()
    if root == nil or root.version ~= Dim.VERSION then
        root = { version = Dim.VERSION, rev = 0, nextDynamic = Dim.DYNAMIC_MIN, order = {}, defs = {} }
        data.mcfDim = root
    end
    local defs = root.defs
    local fresh = {}
    for key, def in pairs(Dim.pending) do
-- data 里的键是带前缀的存储键（见 Dim.StoredKey）
        if defs[Dim.StoredKey(key)] == nil then fresh[#fresh + 1] = def end
    end
    if #fresh == 0 then return false end
    table.sort(fresh, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        return a.key < b.key
    end)
    local assigned = 0
    local i
    for i = 1, #fresh do
        local def = fresh[i]
        local key = def.key
        local index = 0
        local reason = nil
        if def.fixed > 0 then
            if Occupied(defs, def.fixed) ~= nil then
                reason = "index_taken"
            else
                index = def.fixed
            end
        else
            local candidate = tonumber(root.nextDynamic) or Dim.DYNAMIC_MIN
            while candidate <= Dim.INDEX_MAX and Occupied(defs, candidate) ~= nil do
                candidate = candidate + 1
            end
            if candidate <= Dim.INDEX_MAX then
                index = candidate
                root.nextDynamic = candidate + 1
            else
                reason = "index_range"
            end
        end
        if reason ~= nil then
-- 分配失败的键停止重试：每帧重排队只会刷日志，索引也不会自己变出来
            Dim.pending[key] = nil
            Dim.failed[key] = reason
            Dim.known[key].index = -1
        else
-- 键名不能原样进 data：引擎序列化器对"像标识符"的键不加引号，
-- Lua 关键字（如 _mcf_end 的 key = "end"）会把恢复代码写成非法 Lua。
            defs[Dim.StoredKey(key)] = {
                key = key, index = index, name = def.name,
                fixed = def.fixed, solid = def.solid, terrain = def.terrain,
            }
            Dim.pending[key] = nil
            Dim.known[key].index = index
            assigned = assigned + 1
        end
    end
    if assigned == 0 then return false end
    local order = {}
    for key in pairs(defs) do order[#order + 1] = key end
    table.sort(order, function(a, b)
        local ia = tonumber(defs[a].index) or 0
        local ib = tonumber(defs[b].index) or 0
        if ia ~= ib then return ia < ib end
        return a < b
    end)
    root.order = order
    root.rev = (tonumber(root.rev) or 0) + 1
    return true
end
-- 按 key 取权威定义；data 里没有就回退到本端声明
function Dim.Def(key)
    if type(key) ~= "string" then return nil end
    local root = Dim.Root()
    if root ~= nil then
-- data 里的键是带前缀的存储键（见 Dim.StoredKey）
        local def = root.defs[Dim.StoredKey(key)]
        if def ~= nil then return def end
    end
    local local_ = Dim.known[key]
    if local_ ~= nil and local_.index > 0 then return local_ end
    return nil
end
-- 索引 -> 定义；rev 变化时重建一次缓存
local byIndexCache, byIndexRev = nil, -1
function Dim.DefByIndex(index)
    local value = tonumber(index)
    if value == nil or value ~= value then return nil end
    value = math.floor(value)
    if value == Dim.OVERWORLD then return OVERWORLD_DEF end
    local root = Dim.Root()
    if root == nil then return nil end
    local rev = tonumber(root.rev) or 0
    if byIndexCache == nil or byIndexRev ~= rev then
        byIndexCache = {}
        local order = root.order
        local i
        for i = 1, #(order or {}) do
            local def = root.defs[order[i]]
            if def ~= nil then byIndexCache[tonumber(def.index) or 0] = def end
        end
        byIndexRev = rev
    end
    return byIndexCache[value]
end
-- 已物化的维度数量（不含主世界）
function Dim.Count()
    local root = Dim.Root()
    if root == nil then return 0 end
    return #(root.order or {})
end
-- 定义版本号；0 表示还没物化
function Dim.Revision()
    local root = Dim.Root()
    if root == nil then return 0 end
    return tonumber(root.rev) or 0
end
-- data 存储键：引擎的中途加入状态（join_state.fgs）会把 data 序列化成 Lua 代码，
-- "看起来像标识符"的字符串键不加引号原样写出；而维度 key 允许 `^[%l%d_]+$`，
-- Lua 全部小写关键字（end / nil / true / function / do ...）都能通过校验 ——
-- _mcf_end 注册的 key = "end" 一物化就会写出 `end = {...}`，
-- 重进对局解析状态文件时 `unexpected symbol near 'end'`，
-- 模组脚本恢复失败，玩家永远卡在加载界面。
-- 存储键统一加前缀（带下划线的键永远不可能是关键字），读取方全部走这里。
function Dim.StoredKey(key)
    return "dim_" .. tostring(key)
end
-- 维度名（HUD / 日志用），未知索引回退成 "dim<index>"
function Dim.NameOf(index)
    local def = Dim.DefByIndex(index)
    if def ~= nil then return def.name end
    return "dim" .. tostring(index)
end
-- 本机玩家的维度：只影响渲染 / 碰撞 / HUD，绝不作为共享判定依据
function Dim.LocalIndex()
    return Dim.localIndex
end
function Dim.SetLocalIndex(index)
    local value = Integer(index, 0, Dim.INDEX_MAX)
    if value == nil then return Dim.localIndex end
    local previous = Dim.localIndex
    Dim.localIndex = value
    return previous
end
-- 换局：本端声明一起作废（data 由引擎按局清理，不在这里动）
function Dim.Reset()
    Dim.pending = {}
    Dim.known = {}
    Dim.failed = {}
    Dim.localIndex = Dim.OVERWORLD
    byIndexCache = nil
    byIndexRev = -1
end
return Dim
