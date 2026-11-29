-- potions/10_fx.lua —— 投掷药水特效调度：飞行环绕 / 落点爆开
-- 句柄只留在本文件的局部表里，data 只放颜色序号这类标量。
-- 对外：FX.Spawn(base, kind, x, y, ownerPid, frame, dim) / FX.Step(dt) / FX.Update(frame)
--       FX.Clear() / FX.ClearShot() / FX.ClearPlayers()
--       FX.Index(base) / FX.BaseOfIndex(n) / FX.Count / FX.ColourKey(key)
--       FX.BaseOf(rec) / FX.ColourOfEffect(short) / FX.ColourOfRegId(regId)
--       FX.StepPlayers(dt) / PT.ProjectileEffectName(rec)
-- 资源：effects/fx_potion_<swirl|break>_<色表短 id>.lua，由特效侧生成，这里只按名调用。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local SID = MCF_SID -- 装载期捕获本模组路径实例（别的模组执行特效文件时会改指全局）
local FX = {}
PT.Fx = FX
-- 数值清洗：配置项可能是别人写错的类型，越界一律夹紧
local function Num(value, fallback, lo, hi)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 颜色序号表：顺序与 09_colour 的 COLOURS 一致，序号 1..16 进网络载荷第 11 段。
-- 顺序必须写死：pairs 的遍历次序各端不同，序号随端漂移会配错颜色。
-- 水瓶没有效果：只做饮用消耗，不参与投掷，不进这张表。
local BASE_ORDER = {
    "swiftness", "slowness", "jump_boost", "strength",
    "instant_health", "instant_damage", "poison", "regeneration",
    "fire_resistance", "water_breathing", "night_vision", "invisibility",
    "weakness", "slow_falling", "turtle_i", "turtle_ii",
}
local BASE_INDEX = {}
local i
for i = 1, #BASE_ORDER do BASE_INDEX[BASE_ORDER[i]] = i end
FX.Count = #BASE_ORDER
-- 效果键 -> 色表短 id：档位键（swiftness_ii / swiftness_long / slowness_iv）剥回基础色，
-- 认不出的键返回 nil。
-- 文件名与颜色序号只用归一后的色 id，结算仍拿原始的档位键。
local function ColourKey(key)
    if type(key) ~= "string" or key == "" then return nil end
    if BASE_INDEX[key] ~= nil then return key end
    local base = nil
    if type(PT.SplitTier) == "function" then
        local ok, b = MCF_Invoke(PT.SplitTier, key)
        if ok and type(b) == "string" and b ~= "" then base = b end
    end
    if base == nil then base = string.match(key, "^(.+)_(ii|iv|long)$") end
    if type(base) == "string" and base ~= "" and BASE_INDEX[base] ~= nil then
        return base
    end
    if type(PT.BasePlainOf) == "function" then
        local okP, plain = MCF_Invoke(PT.BasePlainOf, key)
        if okP and type(plain) == "string" and BASE_INDEX[plain] ~= nil then return plain end
    end
    return nil
end
FX.ColourKey = ColourKey
-- 注册 id 与色表短 id 不同名的几种效果，在这里对齐。
-- 键 = Buffs 注册名去掉 potion_ 前缀后的短名，值 = 色表短 id。
local EFFECT_COLOUR = {
    turtle_master = "turtle_i",
    turtle_master_ii = "turtle_ii",
}
-- 效果短名（不带 potion_ 前缀）-> 色表短 id；认不出返回 nil
function FX.ColourOfEffect(short)
    if type(short) ~= "string" or short == "" then return nil end
    local mapped = EFFECT_COLOUR[short]
    if mapped ~= nil then return mapped end
    return ColourKey(short)
end
-- 注册 id（带 potion_ 前缀）-> 色表短 id；认不出返回 nil
function FX.ColourOfRegId(regId)
    if type(regId) ~= "string" or regId == "" then return nil end
    if type(PT.ShortOf) == "function" then
        local ok, short = MCF_Invoke(PT.ShortOf, regId)
        if ok and type(short) == "string" and short ~= "" then
            return FX.ColourOfEffect(short)
        end
    end
    return FX.ColourOfEffect(regId)
end
-- 色表短 id / 档位效果键 -> 序号 1..16（认不出返回 0）
function FX.Index(base)
    local colour = ColourKey(base)
    if colour == nil then return 0 end
    return BASE_INDEX[colour] or 0
end
-- 序号 -> 色表短 id（超范围返回 nil，旧客户端 / 脏载荷都走这条路）
function FX.BaseOfIndex(index)
    local n = math.floor(tonumber(index) or 0)
    if n < 1 or n > #BASE_ORDER then return nil end
    return BASE_ORDER[n]
end
-- 日志：框架日志有就写，没有就跳过；同一类消息只记一行
local logged = {}
local function LogOnce(key, text)
    if logged[key] == true then return end
    logged[key] = true
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "", text, true)
    end
end
--  引擎调用（统一走 MCF_Invoke，失败不抛错）
local function EffectFile(kind, base)
    local sid = SID
    if type(sid) ~= "table" or type(sid.Join) ~= "function" then return nil end
    local colour = ColourKey(base) or base
    return sid.Join("effects/fx_potion_" .. tostring(kind) .. "_" .. tostring(colour) .. ".lua")
end
local function Spawn(file, x, y, dx, dy, z)
    if type(file) ~= "string" or file == "" then return nil end
    if type(SpawnEffectEx) ~= "function" then return nil end
    local ok, id = MCF_Invoke(SpawnEffectEx, file,
        { x = x, y = y, z = tonumber(z) or 0 }, { x = dx or 1, y = dy or 0, z = 0 })
    if not ok then return nil end
    local n = tonumber(id)
    if n == nil or n <= 0 then return nil end
    return n
end
-- 把已有句柄挪到新位置；返回 false = 引擎已经回收了这个句柄，调用方重建
-- 只在坐标真的变了才写引擎：每帧无条件 SetEffectPosition 会把引擎侧的
-- "按新原点重算粒子" 跑满，粒子看着像在原地抖
local function Move(fxId, x, y, dx, dy, z)
    if fxId == nil then return false end
    if type(SetEffectPosition) ~= "function" then return true end
    local ok, found = MCF_Invoke(SetEffectPosition, fxId,
        { x = x, y = y, z = tonumber(z) or 0 })
    if not ok then return false end
    if found == false then return false end
    if type(SetEffectDirection) == "function"
        and type(dx) == "number" and type(dy) == "number" then
        MCF_Invoke(SetEffectDirection, fxId, { x = dx, y = dy, z = 0 })
    end
    return true
end
local function Kill(fxId)
    if fxId == nil then return end
    if type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, fxId)
    elseif type(DisableEffect) == "function" then
        MCF_Invoke(DisableEffect, fxId)
    end
end
--  运行环境查询
local function NowFrame()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
local function ViewDim()
    if type(Blocks) == "table" and Blocks.viewDim ~= nil then
        return math.floor(tonumber(Blocks.viewDim) or 0)
    end
    return 0
end
-- 维度闸：载荷没带维度（旧格式）时不拦，带了就必须是本机视图维度
local function DimOk(dim)
    if dim == nil then return true end
    local d = tonumber(dim)
    if d == nil then return true end
    return math.floor(d) == ViewDim()
end
local function UpSign()
-- 优先用框架的权威接口：mcf_api_GetUpSign（世界 y 变大是朝上还是朝下）。
-- 射弹层与人物层的探测都退到它，符号口径必须一致。
    if type(mcf_api_GetUpSign) == "function" then
        local ok, v = MCF_Invoke(mcf_api_GetUpSign)
        if ok and (tonumber(v) == 1 or tonumber(v) == -1) then return tonumber(v) end
    end
    local R = type(MCFModules) == "table" and MCFModules.ranged or nil
    if type(R) == "table" and type(R.Physics) == "table"
        and type(R.Physics.UpSign) == "function" then
        local ok, v = MCF_Invoke(R.Physics.UpSign)
        if ok and (tonumber(v) == 1 or tonumber(v) == -1) then return tonumber(v) end
    end
-- 射弹系统缺席时退回人物层同一个符号（反重力地图里两边必须一致）
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local ok, v = MCF_Invoke(MCFActors.UpSign)
        if ok and (tonumber(v) == 1 or tonumber(v) == -1) then return tonumber(v) end
    end
-- 兜底：普通地图（世界 +y 朝下）。写成 1 会把整份特效上下颠倒。
    return -1
end
local function Projectiles()
    local R = type(MCFModules) == "table" and MCFModules.ranged or nil
    if type(R) ~= "table" then return nil end
    local p = R.Projectile
    if type(p) ~= "table" then return nil end
    return p
end
local function ThrowCfg()
    local Cfg = __MCF_SCOPE.Config
    if type(Cfg) ~= "table" then return {} end
    return type(Cfg.Throw) == "table" and Cfg.Throw or {}
end
--  本机缓存（句柄绝不进 data）
local swirl = {}    -- 射弹 id -> { fxId, angle, x, y, retry }
local bursts = {}   -- 一次性爆开句柄（Clear 时统一取消）
local clock = 0     -- 显示帧累计秒（重建节流）
-- 落点去重：权威端先结算一次、事件回到本机再结算一次，两次的载荷完全一致，
-- 用"发射者|颜色|类型|格|帧"当键，同一发只播一次画面。环形表，满了顶掉最老的。
-- 键里的颜色段取原始效果键（swiftness_ii ≠ swiftness），档位之间同格同帧不互吞。
local IMPACT_KEYS_MAX = 64
local impactSeen = {}
local impactOrder = {}
local function ImpactSeen(key)
    if impactSeen[key] == true then return true end
    impactSeen[key] = true
    impactOrder[#impactOrder + 1] = key
    if #impactOrder > IMPACT_KEYS_MAX then
        local old = table.remove(impactOrder, 1)
        impactSeen[old] = nil
    end
    return false
end
local BURSTS_MAX = 48
-- 落点特效的默认层深：配置没写时用它（比地形与人物部件靠前，但不到最顶层）
local IMPACT_Z_FALLBACK = -1000.45
-- 玩家螺旋的默认层深与自转速度（配置没写时的兜底）
local AURA_Z_FALLBACK = -1000.55
local AURA_SPIN_STEP = 0.55   -- 弧度/秒：不同人不同色各按自己的随机相位慢慢转
-- 句柄续命：在每个句柄到期前这段时间就生成接替者，两代重叠一段时间再收旧句柄。
-- ★ 必须重叠：所有螺旋都在同一帧生成 -> LifeSpan 也在同一帧到寿 -> 引擎同帧把它们
--   全部回收。只靠"发现句柄没了再重建"，中间要等一个 RetrySeconds，表现就是
--   带多个 BUFF 时身上的螺旋整片闪没。单 BUFF 时只有一条，肉眼几乎看不出来。
local AURA_LIFE = 4.0         -- 与 effects/potion_common.lua 的 AURA_LIFE 一致
local AURA_OVERLAP = 1.0      -- 提前多久生成接替者（秒）
local SWIRL_LIFE = 2.0        -- 与 effects/potion_common.lua 的 SWIRL_LIFE 一致
local SWIRL_OVERLAP = 0.6     -- 提前多久生成接替者（秒）
local function KeepBurst(fxId)
    bursts[#bursts + 1] = fxId
    if #bursts > BURSTS_MAX then table.remove(bursts, 1) end
end
--  落点表现：爆开
-- 从 ImpactShared 调用，所有端同帧各播一次；dim 只用于本机视图维度闸。
function FX.Spawn(base, kind, x, y, ownerPid, frame, dim)
    if type(base) ~= "string" or base == "" then return false end
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    if x ~= x or y ~= y then return false end
    if DimOk(dim) ~= true then return false end
    local key = tostring(math.floor(tonumber(ownerPid) or 0)) .. "|" .. base .. "|"
        .. tostring(kind) .. "|" .. tostring(math.floor(x)) .. "|"
        .. tostring(math.floor(y)) .. "|" .. tostring(math.floor(tonumber(frame) or 0))
    if ImpactSeen(key) then return false end
-- 命中音效：玻璃碎裂。与落点特效共用同一个去重键，
-- 权威端本机那次与事件回环那次只响一声
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.Throwable) == "function" then
        MCF_Invoke(Grid.Sound.Throwable, "splash_potion", "hit", x, y)
    end
    local up = UpSign()
    local colour = ColourKey(base) or base
    local throwCfg = ThrowCfg()
    local burstFile = EffectFile("break", colour)
    local bid = Spawn(burstFile, x, y, 0, up, Num(throwCfg.BreakZ, IMPACT_Z_FALLBACK, -100000, 100000))
    if bid == nil then
        LogOnce("break:" .. base, "[MCF.Potions] impact effect missing " .. tostring(burstFile))
    else
        KeepBurst(bid)
    end
    return true
end
--  显示帧：为每个可见的药水射弹维护一个环绕特效
local TWO_PI = math.pi * 2
local SWIRL_TURNS = 7.5   -- 环绕转速（圈/秒）
local SWIRL_ORBIT = 0.09  -- 环绕半径（格）；光环本身的螺旋臂由特效文件给，这里只加一点绕行
local SWIRL_MAX_ANGLE = TWO_PI * 64
local function CellSize()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    return cell
end
local function IsPotionShot(rec)
    local ids = PT.PotionArrowIds
    if type(ids) ~= "table" then return false end
    return ids[rec.arrow] == true
end
-- 射弹的色键：本机投出的看 potionBase（可能是档位键），远端复制品看广播带来的颜色序号
function FX.BaseOf(rec)
    if type(rec) ~= "table" then return nil end
    local base = rec.potionBase
    if type(base) == "string" and base ~= "" then return base end
    return FX.BaseOfIndex(rec.potionColourIndex)
end
-- 药水射弹的贴图名：<kind>_potion_<色表短 id>，绘制层再拼成 effects/proj_<名字>.lua。
-- 非药水射弹 / 旧载荷拿不到颜色时返回 nil，绘制层落回注册表里的统一贴图。
function PT.ProjectileEffectName(rec)
    if type(rec) ~= "table" then return nil end
    local shot = rec.arrow
    local kind = nil
    if shot == "splash_potion_shot" then
        kind = "splash"
    end
    if kind == nil then return nil end
    local colour = ColourKey(FX.BaseOf(rec))
    if colour == nil then return nil end
    return kind .. "_potion_" .. colour
end
-- 回收已到寿的旧句柄：续命时旧的那份不 Kill（Kill 会连粒子一起清掉），
-- 让它自然死亡；这里只把已经失效的引用从表里摘掉，避免句柄泄漏。
local function PruneRetired(entry, life, now)
    local list = entry.retired
    if list == nil or #list == 0 then return end
    local kept = {}
    local i
    for i = 1, #list do
        local r = list[i]
        if (r.at or 0) + life > now then
            kept[#kept + 1] = r
        end
    end
    entry.retired = kept
end
-- 收掉一个条目的全部句柄：当前的 + 已到寿等待自然死亡的旧句柄
local function KillEntry(entry)
    if type(entry) ~= "table" then return end
    Kill(entry.fxId)
    local list = entry.retired
    if type(list) == "table" then
        local i
        for i = 1, #list do Kill(list[i].id) end
    end
    entry.retired = nil
end
-- 句柄续命：给已有特效加寿命，而不是新建一份。
-- ★ 为什么不用"新建接替者"：新建的特效会从零开始喷自己的粒子，
--   旧特效的粒子还没死 —— 每续一次命就多一批在飞的粒子，几轮下来
--   粒子数翻好几倍，看着就是"一直生成、越积越多、循环播放"。
--   AddToEffectLifeSpan 给同一个句柄加寿命，粒子流不会重开，
--   画面就是一条连续的流。
-- 引擎接口缺失时退回"新建接替者"（旧句柄自然到寿，不 Kill）。
local function Renew(entry, file, spawn, px, py, dx, dy, z, life, overlap, now)
    if entry.fxId ~= nil then
        if (entry.bornAt or 0) + life - overlap > now then return end
        if type(AddToEffectLifeSpan) == "function" then
            local ok = MCF_Invoke(AddToEffectLifeSpan, entry.fxId, life)
            if ok then
                entry.bornAt = now
                return
            end
        end
        local nextId = spawn(file, px, py, dx, dy, z)
        if nextId == nil then return end
        -- 旧句柄不 Kill：让它自己到寿，粒子自然淡出。
        -- 但仍要记下来，等它确实被引擎回收后清掉引用，避免句柄泄漏。
        local old = entry.fxId
        entry.retired = entry.retired or {}
        entry.retired[#entry.retired + 1] = { id = old, at = now }
        entry.fxId = nextId
        entry.bornAt = now
        return
    end
    if now < (entry.retry or 0) then return end
    local id = spawn(file, px, py, dx, dy, z)
    if id == nil then
        entry.retry = now + 1
        return
    end
    entry.fxId = id
    entry.bornAt = now
end
-- 环绕：句柄缺失 / 到寿前都走这里
local function EnsureSwirl(entry, base, px, py, dx, dy, z)
    local colour = ColourKey(base) or base
    local file = EffectFile("swirl", colour)
    if file == nil then return end
    local before = entry.fxId
    PruneRetired(entry, SWIRL_LIFE, clock)
    Renew(entry, file, Spawn, px, py, dx, dy, z, SWIRL_LIFE, SWIRL_OVERLAP, clock)
    if before == nil and entry.fxId == nil then
        LogOnce("swirl:" .. base, "[MCF.Potions] swirl effect missing " .. tostring(file))
    end
end
function FX.Step(timeDelta)
    local dt = tonumber(timeDelta) or (1 / 60)
    if dt ~= dt or dt <= 0 then dt = 1 / 60 end
    if dt > 0.25 then dt = 0.25 end
    clock = clock + dt
    local P = Projectiles()
    if P == nil or type(P.Enabled) ~= "function" then
        -- 只收射弹环绕与落点句柄：玩家螺旋走自己的时钟，射弹系统缺席时照常画
        FX.ClearShot()
        return false
    end
    local okE, enabled = MCF_Invoke(P.Enabled)
    if not okE or enabled ~= true then
        FX.ClearShot()
        return false
    end
    local ids = {}
    local okL, live = MCF_Invoke(P.LiveIds)
    if okL and type(live) == "table" then ids = live end
    local alive = {}
    local view = ViewDim()
    local radius = CellSize() * SWIRL_ORBIT
    local swirlZ = Num(ThrowCfg().SwirlZ, IMPACT_Z_FALLBACK, -100000, 100000)
    local iter
    for iter = 1, #ids do
        local id = ids[iter]
        local okG, rec = MCF_Invoke(P.Get, id)
        if okG and type(rec) == "table" then
            local base = nil
-- 维度闸：只画本机视图维度的药水（切维度 / 回放时射弹还在别的维度飞）
            if math.floor(tonumber(rec.dim) or 0) == view and IsPotionShot(rec) then
                base = FX.BaseOf(rec)
            end
            if base ~= nil then
                alive[id] = true
                local tx = tonumber(rec.x) or 0
                local ty = tonumber(rec.y) or 0
                local entry = swirl[id]
                if entry == nil then
                    entry = { angle = 0, x = tx, y = ty, retry = 0 }
                    swirl[id] = entry
                end
-- 角度按帧累加：位置绕射弹转圈、朝向取切向，连起来就是螺旋
                entry.angle = (entry.angle + TWO_PI * SWIRL_TURNS * dt) % SWIRL_MAX_ANGLE
                entry.x = entry.x + (tx - entry.x) * 0.35
                entry.y = entry.y + (ty - entry.y) * 0.35
                local ca, sa = math.cos(entry.angle), math.sin(entry.angle)
                local px, py = entry.x + ca * radius, entry.y + sa * radius
                local dx, dy = -sa, ca
                if entry.fxId ~= nil and Move(entry.fxId, px, py, dx, dy, swirlZ) ~= true then
                    entry.fxId = nil
                    entry.bornAt = nil
                    entry.retry = 0
                end
                EnsureSwirl(entry, base, px, py, dx, dy, swirlZ)
            end
        end
    end
-- 回收：射弹销毁 / 切维度 / 颜色丢了都走这里
    local id, entry
    for id, entry in pairs(swirl) do
        if alive[id] ~= true then
            Kill(entry.fxId)
            swirl[id] = nil
        end
    end
    return true
end
--  物理帧：显示帧缺席时也要能回收句柄，否则换局前的特效会残留
function FX.Update(frame)
    local P = Projectiles()
    if P == nil then
        FX.ClearShot()
        return false
    end
    if next(swirl) == nil then return true end
    local ids = {}
    local okL, live = MCF_Invoke(P.LiveIds)
    if okL and type(live) == "table" then ids = live end
    local exists = {}
    local n
    for n = 1, #ids do exists[ids[n]] = true end
    local id, entry
    for id, entry in pairs(swirl) do
        if exists[id] ~= true then
            Kill(entry.fxId)
            swirl[id] = nil
        end
    end
    return true
end
--  玩家身上的药水螺旋
-- 纯本机表现：读共同记录里的 vitals.potionEffects（到期帧）决定颜色，
-- 位置取本机可见实体（本机人物走 MCFActors，远端 ghost 走 players.Remote），
-- 句柄只留在本文件，不进 data、不写共同状态。
local playerSwirl = {}   -- "玩家id|色表短 id" -> { fxId, x, y, retry }
local playerClock = 0    -- 玩家螺旋自己的显示时钟（射弹系统关掉时也照常走）
-- 配置：config/potions.lua 的 BuffSwirl 段
function FX.BuffSwirlCfg()
    local Cfg = __MCF_SCOPE.Config
    if type(Cfg) ~= "table" then return {} end
    return type(Cfg.BuffSwirl) == "table" and Cfg.BuffSwirl or {}
end
-- 本机可见人物的位置：本机人物优先真对象（有实时坐标），远端 ghost 用表现层坐标
local function PlayerPositions()
    local out = {}
    if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
        local okL, list = MCF_Invoke(MCFActors.List)
        if okL and type(list) == "table" then
            local i
            for i = 1, #list do
                local snap = list[i]
                if type(snap) == "table" and snap.playerId ~= nil then
                    local pid = math.floor(tonumber(snap.playerId) or 0)
                    if pid > 0 then
                        local src = snap
                        if type(MCFActors.Get) == "function" then
                            local okG, actor = MCF_Invoke(MCFActors.Get, snap.id)
                            if okG and type(actor) == "table" then src = actor end
                        end
                        local x, y = tonumber(src.x), tonumber(src.y)
                        if x ~= nil and y ~= nil and x == x and y == y then
                            out[pid] = {
                                x = x, y = y,
                                down = (src.dead == true or src.vitalsDown == true),
                            }
                        end
                    end
                end
            end
        end
    end
    local players = (type(MCFPlayers) == "table") and MCFPlayers or nil
    local remote = (players ~= nil) and players.Remote or nil
    if type(remote) == "table" and type(remote.Targets) == "function" then
        local okR, list = MCF_Invoke(remote.Targets)
        if okR and type(list) == "table" then
            local i
            for i = 1, #list do
                local r = list[i]
                if type(r) == "table" and r.playerId ~= nil then
                    local pid = math.floor(tonumber(r.playerId) or 0)
                    local x, y = tonumber(r.x), tonumber(r.y)
                    if pid > 0 and out[pid] == nil
                        and x ~= nil and y ~= nil and x == x and y == y then
                        out[pid] = { x = x, y = y, down = (r.down == true) }
                    end
                end
            end
        end
    end
    return out
end
-- 某玩家当前生效的药水颜色：同色只留一条（I 档与延长档并存不重复画）
-- 排序：剩余久的在前，同长按色表序号，保证同一帧内顺序稳定
local function PlayerColours(pid, frame)
    local out = {}
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return out end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return out end
    local rec = byId[tostring(pid)]
    if type(rec) ~= "table" then return out end
    if rec.online == false or rec.retired == true then return out end
    local v = rec.vitals
    if type(v) ~= "table" or v.dead == true then return out end
    local untilOf = {}
-- 药水效果：键带 potion_ 前缀，按色表还原颜色
    local effects = v.potionEffects
    if type(effects) == "table" then
        local regId, untilFrame
        for regId, untilFrame in pairs(effects) do
            local at = math.floor(tonumber(untilFrame) or 0)
            if at > frame then
                local colour = FX.ColourOfRegId(regId)
                if colour ~= nil and (untilOf[colour] or 0) < at then untilOf[colour] = at end
            end
        end
    end
-- 金苹果体系：抗火与抗性提升由 02_survival 按到期帧记账，同色共用一条螺旋
    local fireAt = math.floor(tonumber(v.fireResistUntil) or 0)
    if fireAt > frame and (untilOf.fire_resistance or 0) < fireAt then
        untilOf.fire_resistance = fireAt
    end
    local resistAt = math.floor(tonumber(v.resistUntil) or 0)
    if (tonumber(v.resistLevel) or 0) > 0 and resistAt > frame
        and (untilOf.turtle_i or 0) < resistAt then
        untilOf.turtle_i = resistAt
    end
    local colour
    for colour in pairs(untilOf) do out[#out + 1] = colour end
    table.sort(out, function(a, b)
        if untilOf[a] ~= untilOf[b] then return untilOf[a] > untilOf[b] end
        return (BASE_INDEX[a] or 0) < (BASE_INDEX[b] or 0)
    end)
    return out
end
-- 显示帧：为每个带药水 BUFF 的可见人物挂一条绕身螺旋
-- 锚点钉在人物身上、只做位移与跟随；螺旋的形状由 effects/fx_potion_aura_<色>.lua 自己铺开
-- 返回这一帧画了几条
function FX.StepPlayers(timeDelta)
    local cfg = FX.BuffSwirlCfg()
    if cfg.Enabled == false then
        FX.ClearPlayers()
        return 0
    end
    local dt = tonumber(timeDelta) or (1 / 60)
    if dt ~= dt or dt <= 0 then dt = 1 / 60 end
    if dt > 0.25 then dt = 0.25 end
    playerClock = playerClock + dt
    local frame = NowFrame()
    local positions = PlayerPositions()
    local pids = {}
    local pid
    for pid in pairs(positions) do pids[#pids + 1] = pid end
    table.sort(pids)
    local up = UpSign()
    local cell = CellSize()
    local lift = cell * Num(cfg.HeightCells, 0.0, -8, 8)
    local maxColours = math.floor(Num(cfg.MaxColours, 3, 1, 16))
    local maxEffects = math.floor(Num(cfg.MaxEffects, 48, 1, 200))
    local retry = Num(cfg.RetrySeconds, 1.0, 0.05, 30)
-- 层深由配置给：比地形与人物部件靠前，但不像 -1000 那样压到最顶层
    local auraZ = Num(cfg.Z, AURA_Z_FALLBACK, -100000, 100000)
    local alive = {}
    local drawn = 0
    local i
    for i = 1, #pids do
        local pos = positions[pids[i]]
        if type(pos) == "table" and pos.down ~= true then
            local colours = PlayerColours(pids[i], frame)
            local used = 0
            local j = 1
            while j <= #colours and used < maxColours and drawn < maxEffects do
                local colour = colours[j]
                local key = tostring(pids[i]) .. "|" .. colour
                alive[key] = true
                drawn = drawn + 1
                used = used + 1
                local entry = playerSwirl[key]
                if entry == nil then
                    entry = { x = pos.x, y = pos.y, retry = 0 }
                    playerSwirl[key] = entry
                end
-- 位置向人物的实时坐标靠拢：远端 ghost 走插值，本机人物几乎立刻贴合
                entry.x = entry.x + (pos.x - entry.x) * 0.35
                entry.y = entry.y + (pos.y - entry.y) * 0.35
                local px = entry.x
                local py = entry.y + up * lift
-- 朝向：特效的 dir 必须竖直向上（(0, up)），出射角 Angle=0 才是"朝头顶飞"。
-- 之前传的是旋转向量（水平切线），Angle=0 就变成朝侧面射 —— 粒子从脚底横着飞出去，
-- 看着像在脚边打转而不是往上飘。同样的写法见 scripts/ranged/05_draw.lua 的
-- SpawnEffect(..., rec.x, rec.y, 0, upSign)。
                local dx, dy = 0, up
                if entry.fxId ~= nil
                    and Move(entry.fxId, px, py, dx, dy, auraZ) ~= true then
                    entry.fxId = nil
                    entry.bornAt = nil
                    entry.retry = 0
                end
-- 到寿前生成接替者：单条螺旋的 LifeSpan 是整份特效的，同一批生成的会在同一帧
-- 一起到期，不提前续就会整片闪没
                local file = EffectFile("aura", colour)
                if file ~= nil then
                    local before = entry.fxId
                    PruneRetired(entry, AURA_LIFE, playerClock)
                    Renew(entry, file, Spawn, px, py, dx, dy, auraZ,
                        AURA_LIFE, AURA_OVERLAP, playerClock)
                    if before == nil and entry.fxId == nil
                        and playerClock >= (tonumber(entry.retry) or 0) then
                        entry.retry = playerClock + retry
                        LogOnce("aura:" .. colour,
                            "[MCF.Potions] aura effect missing " .. tostring(file))
                    end
                end
                j = j + 1
            end
        end
    end
-- 回收：buff 结束 / 人走了 / 倒地 / 超出上限
    local key, entry
    for key, entry in pairs(playerSwirl) do
        if alive[key] ~= true then
            KillEntry(entry)
            playerSwirl[key] = nil
        end
    end
    return drawn
end
-- 收掉全部玩家螺旋句柄（换局 / 关掉配置 / 自己倒地离屏时）
function FX.ClearPlayers()
    local key, entry
    for key, entry in pairs(playerSwirl) do
        KillEntry(entry)
        playerSwirl[key] = nil
    end
    playerSwirl = {}
    return true
end
-- 只收射弹侧的句柄（环绕 / 爆开），不碰玩家身上的螺旋。
-- 显示帧的射弹分支会在"射弹系统缺席"时每帧调它 —— 用 FX.Clear 会连玩家螺旋
-- 一起清掉，带药水 BUFF 的人身上就成了每帧闪一次。
function FX.ClearShot()
    local id, entry
    for id, entry in pairs(swirl) do
        KillEntry(entry)
        swirl[id] = nil
    end
    local n
    for n = 1, #bursts do Kill(bursts[n]) end
    swirl = {}
    bursts = {}
    return true
end
--  全清（换局 / 回放定位 / 重开）
function FX.Clear()
    FX.ClearShot()
    FX.ClearPlayers()
    impactSeen = {}
    impactOrder = {}
    return true
end
