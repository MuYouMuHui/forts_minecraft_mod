-- player/buffs.lua —— 状态效果（BUFF）系统
-- 设计目标（用户需求 m00629）：
-- · 能注册 BUFF：任何模组 / 本模组其它系统都能调 Buffs.Register{...}
-- · 对玩家属性产生"临时"效果：激活期间按乘子改移速 / 跳跃 / 攻击，
-- 到时间自动消失，不需要谁去手动收尾
-- · 岩浆烫到玩家 -> 自动获得"着火"BUFF（持续掉血，进水熄灭）
-- 接口一览：
-- Buffs.Register(spec) -> rec 注册一种 BUFF（同名幂等）
-- Buffs.Get(id) / Buffs.List() -> rec/数组 查询
-- Buffs.Apply(actor, id, seconds) -> bool 施加（已存在则续到更长的那个）
-- Buffs.Remove(actor, id) -> bool 立刻结束
-- Buffs.Has(actor, id) -> bool 在不在生效
-- Buffs.Remaining(actor, id) -> 秒数 还剩多久
-- Buffs.Active(actor) -> {{id, rec, remaining}, ...} HUD 用
-- Buffs.Scale(actor, key) -> 乘子 属性乘子连乘（缺失 = 1）
-- Buffs.Step(actor, dt, frame) -> 活跃数 每帧推进（04_movement 调）
-- Buffs.Clear(actor) -> 清空 死亡 / 重生时清场
-- spec 字段：
-- id 必需，字符串，全局唯一（"fire" / "swiftness" ...）
-- name / nameEn 显示名（中文 / 英文）
-- seconds 默认持续时间（秒），Apply 没给秒数时用它
-- damagePerSecond 每秒掉血（0 = 无持续伤害）
-- healPerSecond 每秒回血（0 = 无）
-- modifiers 属性乘子表：{ speed = 1.3, jump = 1.1, attack = 1.25, ... }
-- extinguishInWater true = 一进水就结束（着火用）
-- icon HUD 图标精灵名（本文件不画，留给以后的状态栏）
-- onApply / onExpire (actor, rec) 回调
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local Buffs = {}
P.Buffs = Buffs
MCFActors = MCFActors or {}
MCFActors.Buffs = Buffs
Buffs.registry = {}
Buffs.order = {}
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 音效事件：点燃 / 灭火。走 SoundEvents 的事件总线（scripts/sound.lua 消费，
-- config/sound.lua 的 C.Player.onFire / C.Player.fireOut 决定播什么）。
-- 音效模块没装载 / 没订阅时是无害的空操作。
-- ★ 必须定义在 Buffs.Step 之前：Step 的进水熄灭分支要调它，Lua 局部变量
-- 先声明才能被后面的函数引用，放文件尾 Step 里拿到的就是全局 nil。
local function FireSoundFx(kind, actor, frame)
    if type(P.SoundEvents) ~= "table" or type(P.SoundEvents.Fx) ~= "function" then
        return false
    end
    if type(actor) ~= "table" then return false end
-- 远端 ghost 上的点火 / 灭火不往外广播（需求 m00003）：
-- ghost 的着火是"每台机器按共同数据各自补的一次表现"，而 SoundEvents.Fx
-- 本身就是全端广播 —— 四台机器都补一次就是四声叠在一起。真正的点燃音效由
-- 对方本机（他自己的 TrackLava）广播，所有人都听得到，这里保持安静即可。
    if actor.mcfNoBroadcastFx == true then return false end
    MCF_Invoke(P.SoundEvents.Fx, kind, actor.playerId or actor.id, nil, frame)
    return true
end
local function BuffLog(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Buffs] " .. tostring(msg))
    end
end
-- 注册
function Buffs.Register(spec)
    if type(spec) ~= "table" then return false end
    local id = spec.id
    if type(id) ~= "string" or id == "" then return false end
-- 同名注册：直接返回原来那条（模组重复加载 / 别处先注册过都不报错）
    local exist = Buffs.registry[id]
    if exist ~= nil then return exist end
    local rec = {
        id = id,
        name = (type(spec.name) == "string" and spec.name ~= "") and spec.name or id,
        nameEn = (type(spec.nameEn) == "string" and spec.nameEn ~= "") and spec.nameEn or id,
        seconds = Num(spec.seconds, 10.0, 0.05, 3600),
        damagePerSecond = Num(spec.damagePerSecond, 0, 0, 100),
        healPerSecond = Num(spec.healPerSecond, 0, 0, 100),
        modifiers = (type(spec.modifiers) == "table") and spec.modifiers or {},
        extinguishInWater = spec.extinguishInWater == true,
        icon = (type(spec.icon) == "string" and spec.icon ~= "") and spec.icon or nil,
        onApply = (type(spec.onApply) == "function") and spec.onApply or nil,
        onExpire = (type(spec.onExpire) == "function") and spec.onExpire or nil,
        source = (type(spec.source) == "string") and spec.source or nil,
    }
    Buffs.registry[id] = rec
    Buffs.order[#Buffs.order + 1] = rec
    return rec
end
-- 别名：注册器风格的名字
Buffs.Define = Buffs.Register
function Buffs.Get(id)
    if type(id) ~= "string" then return nil end
    return Buffs.registry[id]
end
function Buffs.List()
    local out = {}
    local i
    for i = 1, #Buffs.order do out[i] = Buffs.order[i] end
    return out
end
function Buffs.Count()
    return #Buffs.order
end
-- 施加 / 结束
local function Book(actor, create)
    if type(actor) ~= "table" then return nil end
    local book = actor.buffs
    if type(book) ~= "table" then
        if create ~= true then return nil end
        book = {}
        actor.buffs = book
    end
    return book
end
function Buffs.Has(actor, id)
    local book = Book(actor, false)
    if book == nil then return false end
    return (tonumber(book[id]) or 0) > 0
end
function Buffs.Remaining(actor, id)
    local book = Book(actor, false)
    if book == nil then return 0 end
    local n = tonumber(book[id]) or 0
    if n < 0 then n = 0 end
    return n
end
function Buffs.Apply(actor, id, seconds, source)
    local rec = Buffs.registry[id]
    if rec == nil then return false end
    local book = Book(actor, true)
    if book == nil then return false end
    local span = Num(seconds, rec.seconds, 0.05, 3600)
    local cur = tonumber(book[id]) or 0
    if cur <= 0 then
        book[id] = span
-- 每秒伤害的零头也重置：新一层从 0 开始攒，不然会继承上一层的余数
        if rec.damagePerSecond > 0 then actor.buffDot = 0 end
        if rec.onApply ~= nil then MCF_Invoke(rec.onApply, actor, rec) end
        BuffLog("apply " .. tostring(id) .. " " .. string.format("%.1f", span) .. "s"
            .. (source ~= nil and (" src=" .. tostring(source)) or "")
            .. " pid=" .. tostring(actor.playerId or actor.id))
        return true
    end
-- 已经在生效：续时间，只往长了续，不会被短的一次覆盖
    if span > cur then book[id] = span end
    return false
end
function Buffs.Remove(actor, id)
    local book = Book(actor, false)
    if book == nil then return false end
    local rec = Buffs.registry[id]
    if (tonumber(book[id]) or 0) <= 0 then return false end
    book[id] = nil
    if rec ~= nil and rec.onExpire ~= nil then MCF_Invoke(rec.onExpire, actor, rec) end
    BuffLog("remove " .. tostring(id) .. " pid=" .. tostring(actor.playerId or actor.id))
    return true
end
-- 扑灭着火：清掉 "fire" 并按进水熄灭的同一套处理播一声"嘶"。
-- 供喷溅药水落点结算调用（modules/potions/03_throw 的 ImpactShared）；
-- 各端用同一份共同记录各自调用，所以表现一致，不需要额外的同步事件。
-- force = true 时即使不在着火也播一声（落点范围内本来就没火时不播，避免空响）。
function Buffs.Extinguish(actor, force)
    if type(actor) ~= "table" then return false end
    local book = Book(actor, false)
    local burning = book ~= nil and (tonumber(book["fire"]) or 0) > 0
    if burning then
        book["fire"] = nil
        BuffLog("extinguish pid=" .. tostring(actor.playerId or actor.id))
    end
    if (burning or force == true) and actor.mcfNoBroadcastFx ~= true then
        FireSoundFx("fire_out", actor)
    end
    return burning
end
function Buffs.Clear(actor)
    local book = Book(actor, false)
    if book == nil then return 0 end
    local ids = {}
    local id
    for id in pairs(book) do ids[#ids + 1] = id end
    local n = 0
    for i = 1, #ids do
        if book[ids[i]] ~= nil then
            book[ids[i]] = nil
            n = n + 1
        end
    end
    actor.buffDot = 0
    actor.buffHeal = 0
    actor.buffDotSource = nil
    return n
end
-- 属性乘子
-- 连乘所有激活 BUFF 里同名的乘子；没有 = 1（原值）。
-- 只认 > 0 的数，写错 / 写 0 的条目当没有，避免把速度乘成 0 卡死人物。
function Buffs.Scale(actor, key)
    if type(key) ~= "string" then return 1 end
    local book = Book(actor, false)
    if book == nil then return 1 end
    local out = 1
    local id, remaining
    for id, remaining in pairs(book) do
        if (tonumber(remaining) or 0) > 0 then
            local rec = Buffs.registry[id]
            local mods = rec and rec.modifiers
            local v = mods and tonumber(mods[key]) or nil
            if v ~= nil and v > 0 then out = out * v end
        end
    end
    if out <= 0 then return 1 end
    return out
end
-- HUD 用：按注册顺序返回当前生效的 BUFF
-- 金苹果体系的效果（吸收 / 再生 / 抗性 / 抗火）时间存在共同 vitals 里，
-- 这里按共同帧换算成剩余秒数并合成同样的条目，左侧 BUFF 列表才能显示。
local SHARED_EFFECTS = {
    { id = "absorption", untilKey = "absorbUntil" },
    { id = "regeneration_ii", untilKey = "regenUntil" },
    { id = "resistance", untilKey = "resistUntil" },
    { id = "fire_resistance", untilKey = "fireResistUntil" },
}
function Buffs.Active(actor)
    local out = {}
-- 共同物理帧：药水条目的剩余时长与金苹果体系共用同一个时钟
    local frame = (type(data) == "table" and tonumber(data.mcfFrame)) or 0
    local book = Book(actor, false)
    if book == nil then
        book = {}
    end
    local i
    for i = 1, #Buffs.order do
        local rec = Buffs.order[i]
        local left = tonumber(book[rec.id]) or 0
        if left > 0 then
            out[#out + 1] = { id = rec.id, rec = rec, remaining = left }
        end
    end
-- 共享效果：没有本地书条目，直接读 vitals 的到期帧
    local V = (type(P) == "table") and P.Vitals or nil
    local v = nil
    if type(V) == "table" and type(V.Get) == "function" then
        local ok, got = MCF_Invoke(V.Get, actor)
        if ok and type(got) == "table" then v = got end
    end
    if type(v) == "table" then
        for i = 1, #SHARED_EFFECTS do
            local def = SHARED_EFFECTS[i]
            local rec = Buffs.registry[def.id]
            local untilFrame = tonumber(v[def.untilKey]) or 0
            local show = untilFrame > frame
-- 伤害吸收：金心全部消耗完 = 效果提前结束（用户需求）。
-- 时长通常还在（2 分钟），但 absorbHp 已经为 0，不该继续挂在 BUFF 列表上；
-- 正常命中路径会在 02_survival 里把 absorbUntil 一起清零，这里再兜一层，
-- 防止别的来源（旧存档 / 中途加入 / 事件顺序）留下"只有时长没有金心"的条目。
            if show and def.id == "absorption" then
                show = (tonumber(v.absorbHp) or 0) > 0
            end
            if rec ~= nil and show then
                out[#out + 1] = {
                    id = def.id, rec = rec,
                    remaining = (untilFrame - frame) / 25,
                }
            end
        end
    end
-- 药水效果：全部存在 vitals.potionEffects 里，由 modules/potions 结算
-- 本文件不重复实现，只把那份列表并进同一个 HUD 通道。
    if type(MCFPotions) == "table" and type(MCFPotions.HudEntries) == "function" then
        local okP, list = MCF_Invoke(MCFPotions.HudEntries, actor, frame)
        if okP and type(list) == "table" then
            for i = 1, #list do out[#out + 1] = list[i] end
        end
    end
    return out
end
-- 每帧推进
-- dt 用秒（04_movement 的 dt）；掉帧时钳到 0.5 秒，免得一帧吃掉整个 BUFF。
-- 返回这一帧仍在生效的 BUFF 数量。
-- silent = true（可选，第 4 个参数）：
-- 只在"给别人看"的 ghost（远端玩家表现层）上推进计时用。它照样会走
-- 到期 / 进水熄灭（贴图要跟着灭），但不结算持续伤害 / 回血 —— 远端玩家
-- 的血量由他自己那台机器按共同事务结算，这里再打一次就是双倍掉血 +
-- 只在本机生效的假伤害。见 vitals/03_revive.lua 的 V.TrackGhostLava。
function Buffs.Step(actor, dt, frame, silent)
    if type(actor) ~= "table" then return 0 end
    local visualOnly = (silent == true)
-- 死亡 / 倒地：效果全清（复活后不会带着火跑）
    if actor.vitalsDown == true or actor.dead == true then
        Buffs.Clear(actor)
        return 0
    end
    local book = Book(actor, false)
    if book == nil then return 0 end
    local delta = tonumber(dt) or 0
    if delta <= 0 then return 0 end
    if delta > 0.5 then delta = 0.5 end
    local f = math.floor(tonumber(frame) or 0)
    local active = 0
    local expired = nil
    local id, remaining
-- 收集到期的，出去以后再删：边遍历边把别的键置 nil 不可靠
    for id, remaining in pairs(book) do
        local left = (tonumber(remaining) or 0) - delta
        local rec = Buffs.registry[id]
        if left <= 0 then
            expired = expired or {}
            expired[#expired + 1] = id
        else
            book[id] = left
            active = active + 1
            if rec ~= nil then
-- 进水熄灭：着火这类效果一泡水就没了（原版也是）
-- 但注意：DetectLiquid 对"任何液体"都会置 inWater = true（岩浆也是），
-- 只判 inWater 会把岩浆里刚点上的火同一帧就掐掉 —— 岩浆必须留着火。
-- 所以这里要求"在水里，且不在岩浆里"才算被浇灭。
                local soaked = (actor.inWater == true) and (actor.inLava ~= true)
                if rec.extinguishInWater and soaked then
                    -- 进水灭火：嘶的一声（自然烧完 / 岩浆里不算，不走这里）
                    FireSoundFx("fire_out", actor, f)
                    expired = expired or {}
                    expired[#expired + 1] = id
                elseif rec.damagePerSecond > 0 then
                    if not visualOnly then
                        actor.buffDot = (tonumber(actor.buffDot) or 0) + rec.damagePerSecond * delta
                        actor.buffDotSource = id
                    end
                elseif rec.healPerSecond > 0 then
                    if not visualOnly then
                        actor.buffHeal = (tonumber(actor.buffHeal) or 0) + rec.healPerSecond * delta
                    end
                end
            end
        end
    end
    if expired ~= nil then
        local i
        for i = 1, #expired do
            local key = expired[i]
            if book[key] ~= nil then
                book[key] = nil
                local rec = Buffs.registry[key]
                if rec ~= nil and rec.onExpire ~= nil then
                    MCF_Invoke(rec.onExpire, actor, rec)
                end
                BuffLog("expire " .. tostring(key) .. " pid=" .. tostring(actor.playerId or actor.id))
            end
        end
    end
-- 持续伤害：攒够 1 点才打一次（0.05 点/帧会把受伤接口刷爆）
    local dot = tonumber(actor.buffDot) or 0
    if visualOnly then
        -- 纯表现的 ghost：把攒着的零头丢掉，免得哪天真去结算时突然爆发
        actor.buffDot, actor.buffHeal = 0, 0
    -- [Codex 2026-11-20] Avoid losing a tick to floating-point rounding at 25 FPS.
    elseif dot >= 1 - 1e-9 and P.Vitals ~= nil then
        local dmg = math.floor(dot + 1e-9)
        actor.buffDot = math.max(0, dot - dmg)
        if type(P.Vitals.HurtLocal) == "function" then
            MCF_Invoke(P.Vitals.HurtLocal, actor, dmg,
                tostring(actor.buffDotSource or "buff"), f)
        end
    elseif dot < 0 then
        actor.buffDot = 0
    end
-- 持续回血：同样攒整点
    local heal = tonumber(actor.buffHeal) or 0
    if visualOnly then
        actor.buffHeal = 0
    elseif heal >= 1 and P.Vitals ~= nil then
        local amount = math.floor(heal)
        actor.buffHeal = heal - amount
        if type(P.Vitals.ApplyHeal) == "function" then
            MCF_Invoke(P.Vitals.ApplyHeal, actor.playerId or actor.id, amount, f)
        else
            actor.hp = (tonumber(actor.hp) or 0) + amount
        end
    elseif heal < 0 then
        actor.buffHeal = 0
    end
    return active
end
-- 内置 BUFF
-- 着火：碰到岩浆 / 被点着时获得，进水熄灭。
-- [Codex 2026-11-20] 秒伤默认 2，累计每 1 点结算一次。
-- 改 config/vitals.lua 就生效；Buffs.Step 每帧现读 rec.damagePerSecond，
-- 所以运行期改数值也不用重启。
-- 伤害走 HurtLocal 的 "fire" 通道，在 vitals 的 ARMOR_BYPASS_SOURCES 里免护甲。
local function FireDamagePerSecond()
    local V = (type(P.Vitals) == "table") and P.Vitals or nil
    local st = (type(V) == "table") and V.settings or nil
    local n = tonumber(st and st.fireDamagePerSecond)
    if n == nil then n = 2.0 end
    if n ~= n or n < 0 then n = 0 end
    if n > 100 then n = 100 end
    return n
end
Buffs.FireDamagePerSecond = FireDamagePerSecond
Buffs.Register({
    id = "fire",
    name = "着火",
    nameEn = "Burning",
    seconds = 8.0,
    damagePerSecond = FireDamagePerSecond(),
    extinguishInWater = true,
    icon = "MCFP_BUFF_FIRE",
    -- 从无到有点燃时播一声（续时间不重播——Apply 只在新生效时回调 onApply）
    onApply = function(actor, rec)
        FireSoundFx("on_fire", actor)
    end,
})
-- 配置改完（vitals 的 ApplySettings）后把秒伤重新灌进注册表。
-- vitals 比本文件先装载，但 ApplySettings 在两者之后才跑，所以在那边调用一次。
function Buffs.SyncFromSettings()
    local rec = Buffs.registry["fire"]
    if type(rec) == "table" then rec.damagePerSecond = FireDamagePerSecond() end
    -- 持续时间同理：vitals 的 fireSeconds 决定烧多久（Apply 时也会带上，这里只是兜底）
    local V = (type(P.Vitals) == "table") and P.Vitals or nil
    local st = (type(V) == "table") and V.settings or nil
    local secs = tonumber(st and st.fireSeconds)
    if type(rec) == "table" and secs ~= nil and secs > 0 then
        if secs < 0.05 then secs = 0.05 end
        if secs > 3600 then secs = 3600 end
        rec.seconds = secs
    end
    return true
end
-- 下面几条是"能改属性"的示例 / 给别的模组拿来用的基础效果：
-- 本模组不主动施加，注册在这儿的目的是 Buffs.Scale 有东西可乘、
-- 外部模组写 Buffs.Apply(actor, "swiftness", 15) 就能直接生效。
Buffs.Register({
    id = "swiftness",
    name = "迅捷",
    nameEn = "Swiftness",
    seconds = 30.0,
    modifiers = { speed = 1.30, jump = 1.10 },
    icon = "MCFP_BUFF_SPEED",
})
Buffs.Register({
    id = "slowness",
    name = "缓慢",
    nameEn = "Slowness",
    seconds = 15.0,
    modifiers = { speed = 0.60, jump = 0.90 },
    icon = "MCFP_BUFF_SLOWNESS",
})
Buffs.Register({
    id = "strength",
    name = "力量",
    nameEn = "Strength",
    seconds = 30.0,
    modifiers = { attack = 1.30 },
    icon = "MCFP_BUFF_STRENGTH",
})
Buffs.Register({
    id = "weakness",
    name = "虚弱",
    nameEn = "Weakness",
    seconds = 30.0,
    modifiers = { attack = 0.70 },
    icon = "MCFP_BUFF_WEAKNESS",
})
Buffs.Register({
    id = "regeneration",
    name = "生命恢复",
    nameEn = "Regeneration",
    seconds = 10.0,
    healPerSecond = 1.0,
    icon = "MCFP_BUFF_REGEN",
})
-- 金苹果体系效果：只用于 HUD 显示，实际计时在共同 vitals 里（见 02_survival）
Buffs.Register({
    id = "absorption",
    name = "伤害吸收",
    nameEn = "Absorption",
    seconds = 120.0,
    icon = "MCFP_BUFF_ABSORPTION",
})
Buffs.Register({
    id = "regeneration_ii",
    name = "生命恢复 II",
    nameEn = "Regeneration II",
    seconds = 20.0,
    icon = "MCFP_BUFF_REGEN",
})
Buffs.Register({
    id = "resistance",
    name = "抗性提升",
    nameEn = "Resistance",
    seconds = 300.0,
    icon = "MCFP_BUFF_RESISTANCE",
})
Buffs.Register({
    id = "fire_resistance",
    name = "抗火",
    nameEn = "Fire Resistance",
    seconds = 300.0,
    icon = "MCFP_BUFF_FIRE_RESIST",
})
BuffLog("ready: " .. tostring(#Buffs.order) .. " buffs")
