-- potions/02_drink.lua —— 饮用 / 共同结算 / 本地倍率同步
-- 唯一真源是共同 vitals：
--   vitals.potionEffects[注册id] = 到期帧（25 帧 = 1 秒）
--   vitals.potionSeq             = 已结算的饮用序号（去重）
--   vitals.potionDotAt           = 上一次持续结算的帧
--   vitals.potionPoisonAt        = 上一次中毒结算的帧（3 秒一次）
-- 本模块每物理帧按共同表对齐：到期清理 → 按时结算 DoT / 回血 → 写 actor.buffs 倍率。
-- 属性乘子必须落在 actor.buffs 上才会被 Buffs.Scale 消费；
-- 那本书只作用于本机已有的人物实体，正是 Forts 的模拟口径。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local Cfg = __MCF_SCOPE.Config
local FPS = 25
-- MCFPlayers / MCFNet 在装载期可能还没赋值（本文件由 actors_entry 尾部装载），
-- 所以一律运行期现查，绝不在装载期捕获成局部变量。
local function P()
    if type(MCFPlayers) == "table" then return MCFPlayers end
    return nil
end
local function V()
    local players = P()
    if players ~= nil and type(players.Vitals) == "table" then return players.Vitals end
    return nil
end
local function N()
    if type(MCFNet) == "table" then return MCFNet end
    return nil
end
local function Num(value, fallback, lo, hi)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 秒 -> 到期共同帧号；<= 0 表示不生效
function PT.UntilFrame(frame, seconds)
    local span = Num(seconds, 0, 0, 36000)
    if span <= 0 then return 0 end
    return math.floor(tonumber(frame) or 0) + math.floor(span * FPS + 0.5)
end
local function LocalActor()
    if type(MCFActors) ~= "table" then return nil end
    if type(MCFActors.GetControlled) == "function" then
        local ok, actor = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(actor) == "table" then return actor end
    end
    if type(MCFActors.State) == "table" then
        local actor = MCFActors.State.controlled
        if type(actor) == "table" then return actor end
    end
    return nil
end
local function SharedFrame()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
-- 日志：框架日志有就写，没有就跳过；同一类消息 10 秒内只记一行
local logAt = {}
local function LogRate(key, text)
    local now = SharedFrame()
    local last = logAt[key]
    if last ~= nil and now - last < 250 then return end
    logAt[key] = now
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "", text, true)
    end
end
-- 共同玩家记录（只读）
local function Canonical(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    return byId[tostring(pid)]
end
-- 效果槽：确保 vitals 上有 potionEffects 表
local function EffectsOf(v)
    local t = v.potionEffects
    if type(t) ~= "table" then
        t = {}
        v.potionEffects = t
    end
    return t
end
-- 写到期帧：同类取更晚的那个（原版口径：短的不覆盖长的）
local function Grant(v, regId, untilFrame)
    if type(regId) ~= "string" or untilFrame <= 0 then return false end
    local effects = EffectsOf(v)
    local cur = tonumber(effects[regId]) or 0
    if untilFrame > cur then
        effects[regId] = untilFrame
        return true
    end
    return false
end
-- 从背包扣掉 1 件（跨端同步扣格，与 throwables.lua 的 ConsumeOne 同口径）
local function ConsumeOne(actor, item)
    local players = P()
    if type(actor) ~= "table" or players == nil then return false end
    local Set = players.SetSlotAndBroadcast
    if type(Set) ~= "function" or type(players.Slots) ~= "function" then return false end
    local okS, slots = MCF_Invoke(players.Slots, actor)
    if not okS or type(slots) ~= "table" then return false end
    local keys = {}
    local k, entry
    for k, entry in pairs(slots) do
        if type(k) == "number" and type(entry) == "table"
            and entry.item == item and (tonumber(entry.count) or 0) > 0 then
            keys[#keys + 1] = k
        end
    end
    if #keys == 0 then return false end
    table.sort(keys)
    local slot = keys[1]
    local count = tonumber(slots[slot].count) or 0
    if count <= 0 then return false end
    local left = count - 1
    local okW, done
    if left > 0 then
        okW, done = MCF_Invoke(Set, actor, slot, item, left)
    else
        okW, done = MCF_Invoke(Set, actor, slot, nil, 0)
    end
    return okW == true and done == true
end
PT.ConsumeOne = ConsumeOne
-- 本机饮用冷却（只存本机状态，不写 data）
local drinkCooldown = {}
local function CooldownOk(pid, seconds)
    seconds = Num(seconds, 0, 0, 60)
    if seconds <= 0 then return true end
    local key = tostring(pid)
    local now = SharedFrame()
    local readyAt = drinkCooldown[key] or 0
    if now < readyAt then return false end
    drinkCooldown[key] = now + seconds * FPS
    return true
end
-- 只读查询：冷却是否已过（不起读条前先问，避免白按满读条最后一无所获）
function PT.DrinkReady(pid)
    local key = tostring(pid)
    local now = SharedFrame()
    return now >= (tonumber(drinkCooldown[key]) or 0)
end
-- 换局清空本机冷却
function PT.ResetLocalCooldowns()
    drinkCooldown = {}
    return true
end
-- 喷溅药水落点灭火：把一名玩家身上的着火清掉（原版口径，水/任意药水都算）。
-- 着火只写在**本机** actor 的 buffs 里（"fire"），不进共同 vitals：
-- 本人与同机其它人物走 Actors.ActorOf，远端队友走 players.Remote.ghosts 的 ghost。
-- 各端用同一份共同范围各自清各自的份，所以不需要额外的同步事件。
-- 返回 1 = 本来在着火、这次被扑灭；0 = 没火或找不到实体。
function PT.Extinguish(pid)
    local players = P()
    if players == nil or type(players.Buffs) ~= "table" then return 0 end
    local Buffs = players.Buffs
    if type(Buffs.Extinguish) ~= "function" then return 0 end
    local id = tonumber(pid)
    if id == nil then return 0 end
    local actor = nil
    if type(players.ActorOf) == "function" then
        local okA, got = MCF_Invoke(players.ActorOf, id)
        if okA and type(got) == "table" then actor = got end
    end
-- 远端队友：本机只有 ghost（不进 State.actors），按 playerId 取它的表现实体
    if actor == nil and type(players.Remote) == "table"
        and type(players.Remote.ghosts) == "table" then
        local g = players.Remote.ghosts[id]
        if type(g) == "table" and type(g.actor) == "table" then actor = g.actor end
    end
    if type(actor) ~= "table" then return 0 end
    local ok, burned = MCF_Invoke(Buffs.Extinguish, actor)
    if ok and burned == true then return 1 end
    return 0
end
-- 把一件药水的效果写进共同 vitals
-- base 是效果键：普通药水给色表短 id，升级 / 延长版给带档位后缀的键
-- （PT.BaseOf 拼的），所以这里按档位只取一份 buffs，绝不同时发 I 档和 II 档。
-- scale = 时长缩放：直接喝 1.0 / 喷溅 0.5
function PT.GrantEffects(rec, v, base, frame, scale, killerPid)  -- killerPid（可选）：喷溅药水的投掷者，致死时进死亡播报
    if type(rec) ~= "table" or type(v) ~= "table" then return false end
    local fx = PT.EffectOf(base)
    if type(fx) ~= "table" then return false end
    local s = Num(scale, 1, 0, 10)
    local granted = false
-- 1) 通用效果列表：每条自带秒数，注册 id 由前缀 + 短名拼出
--    EffectOf 已经把档位合并好，这里拿到的 buffs 只有一档
    local buffs = fx.buffs
    local i
    if type(buffs) == "table" then
        for i = 1, #buffs do
            local row = buffs[i]
            if type(row) == "table" and type(row.id) == "string" then
                local untilFrame = PT.UntilFrame(frame, Num(row.seconds, 0, 0) * s)
                if Grant(v, PT.KeyOf(row.id), untilFrame) then granted = true end
            end
        end
    end
-- 2) 抗火：同时写 vitals.fireResistUntil —— V.IsFireImmune 的既有消费点
    local fireSecs = Num(fx.fireResistSeconds, 0, 0) * s
    if fireSecs > 0 then
        local untilFrame = PT.UntilFrame(frame, fireSecs)
        if untilFrame > (tonumber(v.fireResistUntil) or 0) then
            v.fireResistUntil = untilFrame
            granted = true
        end
        if Grant(v, PT.KeyOf("fire_resistance"), untilFrame) then granted = true end
    end
-- 3) 神龟：写 vitals.resistLevel / resistUntil —— 护甲减伤的既有消费点
    if type(buffs) == "table" then
        for i = 1, #buffs do
            local row = buffs[i]
            if type(row) == "table" and (row.id == "turtle_master" or row.id == "turtle_master_ii") then
                local level = (row.id == "turtle_master_ii") and 4 or 3
                local untilFrame = PT.UntilFrame(frame, Num(row.seconds, 0, 0) * s)
                if untilFrame > (tonumber(v.resistUntil) or 0) then
                    v.resistLevel = level
                    v.resistUntil = untilFrame
                    granted = true
                end
            end
        end
    end
-- 4) 专属通道：不占 actor.buffs，由本模块按 until 帧自行结算
    local channels = {
        water_breathing = Num(fx.waterBreathingSeconds, 0, 0) * s,
        night_vision = Num(fx.nightVisionSeconds, 0, 0) * s,
        invisibility = Num(fx.invisibilitySeconds, 0, 0) * s,
        slow_falling = Num(fx.slowFallSeconds, 0, 0) * s,
    }
    local channel, seconds
    for channel, seconds in pairs(channels) do
        if seconds > 0 then
            local untilFrame = PT.UntilFrame(frame, seconds)
            if Grant(v, PT.KeyOf(channel), untilFrame) then granted = true end
        end
    end
-- 5) 瞬间结算：走 Vitals 的伤害 / 治疗出口，和近战 / 环境伤害同一条路。
--    ★ 以前这里直写 v.hp：血量能扣到 1，但死亡结算（MarkDead）没跑，
--      于是"血条空了人却站着"，也不会掉血、不会弹死因提示。
--      ApplyDamage 会在归零时正常进入 MarkDead（含图腾 / 复活计时 / 掉落）。
    local heal = Num(fx.heal, 0, 0) * s
    if heal > 0 then
        PT.HurtOrHeal(rec, v, 0, math.floor(heal + 0.5), frame, "potion_heal")
        granted = true
    end
    local damage = Num(fx.damage, 0, 0) * s
    if damage > 0 then
        PT.HurtOrHeal(rec, v, math.floor(damage + 0.5), 0, frame, "potion_damage", killerPid)
        granted = true
    end
    return granted
end
-- 瞬间伤害 / 治疗：优先走 Vitals 的唯一扣血出口，拿不到时退回直改 hp。
-- damage / heal 二选一，另一个传 0。
-- source 决定死因提示文案（见 player/actions_sync.lua 的 DEATH_SOURCE_TEXT）。
-- killer（可选）：喷溅投掷者编号，透传给 NoteDeathSource / ApplyDamage。
function PT.HurtOrHeal(rec, v, damage, heal, frame, source, killer)
    if type(v) ~= "table" then return false end
    local pid = nil
    if type(rec) == "table" then pid = tonumber(rec.id) end
    local V = (type(MCFPlayers) == "table") and MCFPlayers.Vitals or nil
    local f = math.floor(tonumber(frame) or 0)
    if pid ~= nil and type(V) == "table" then
        if heal > 0 and type(V.ApplyHeal) == "function" then
            local ok = MCF_Invoke(V.ApplyHeal, pid, heal)
            if ok then return true end
        end
        if damage > 0 and type(V.ApplyDamage) == "function" then
            -- 药水致死要能在死亡提示里显示来源：先挂上死因标签再结算
            PT.NoteDeathSource(pid, source, f, killer)
            local ok, real = MCF_Invoke(V.ApplyDamage, pid, damage, f, nil, source, killer)
            if ok and real ~= nil then
                -- 药水伤害不该被当成"挨打回血中断"以外的特殊处理，直接返回
                return true
            end
        end
    end
-- 退回直写：没有 Vitals 的极端时序下至少让数值生效
    if heal > 0 then
        v.hp = math.min(tonumber(v.hpMax) or 20, (tonumber(v.hp) or 0) + heal)
        return true
    end
    if damage > 0 then
        v.hp = math.max(0, (tonumber(v.hp) or 0) - damage)
        return true
    end
    return false
end
-- 死因标签：写进共同记录，死亡结算与死因提示都读它
-- 只留最近一次，且带帧号防串（同帧多个来源按后写的算）
-- killer（可选）：喷溅投掷者编号，死亡播报读它归属凶手
function PT.NoteDeathSource(pid, source, frame, killer)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return false end
    local rec = byId[tostring(pid)]
    if type(rec) ~= "table" then return false end
    rec.mcfDeathSource = {
        source = tostring(source or ""),
        frame = math.floor(tonumber(frame) or 0),
        killer = math.floor(tonumber(killer) or 0),
    }
    return true
end
-- 共同结算：所有端在同一帧对同一份 data 得出同一结果
-- 载荷："pid|seq|slot|item|scale"
function PT.ApplyPacket(params)
    if type(params) ~= "string" then return false end
    local ps, ss, slotText, item, scaleText =
        params:match("^(%d+)|(%d+)|(%d+)|([%w_]+)|([%d%.]+)$")
    if ps == nil then return false end
    local pid = tonumber(ps)
    local seq = tonumber(ss)
    local slot = tonumber(slotText)
    local scale = tonumber(scaleText)
    if pid == nil or seq == nil or slot == nil or scale == nil then return false end
    local vitals = V()
    local players = P()
    if vitals == nil or players == nil then return false end
    local rec = Canonical(pid)
    if type(rec) ~= "table" then return false end
    if rec.online == false or rec.retired == true then return false end
    local v = vitals.Normalize(rec)
    if v.dead == true then return false end
-- 幂等门：同一序号只结算一次，序号必须比记录里的新
    if seq <= (tonumber(v.potionSeq) or 0) then return false end
-- 校验手里的东西还是那件药水（读共同记录，不采信客户端自报的效果值）
    local entry = nil
    if type(rec.slots) == "table" then entry = rec.slots[slot] end
    if type(entry) ~= "table" or entry.item ~= item or (tonumber(entry.count) or 0) < 1 then
        return false
    end
    local base = PT.BaseOf(item)
    if base == nil then return false end
-- 先扣再上效果：扣不掉就不上，避免白喝
-- ★ 必须带上 slot：手里那瓶才是本次喝掉的。药水 maxStack = 1，
--   同种药水在背包里会散在好几格，不带槽号就会扣到扫到的第一格，
--   表现是"手里的还在、背包里另一瓶不见了"。
    local consumed = nil
    if type(players.ConsumeItem) == "function" then
        local okC, got = MCF_Invoke(players.ConsumeItem, pid, item, 1, slot)
        if okC then consumed = math.floor(tonumber(got) or 0) end
    end
    if consumed == nil or consumed < 1 then return false end
    v.potionSeq = seq
    PT.GrantEffects(rec, v, base, SharedFrame(), scale)
    -- 空瓶返还（原版口径）：在共同结算里直接写各端的共同记录。以前塞瓶走
    -- 本机预测 + 背包事务，事务一旦被对账拒绝整笔回滚，瓶子就凭空没了；
    -- 共享路径不经过事务，天然全端一致。
    if players ~= nil and type(players.AddItem) == "function" then
        local okAdd, added = MCF_Invoke(players.AddItem, pid, "glass_bottle", 1)
        if okAdd then
            MCFNet.BumpInventory(rec)
        end
        local rest = 1 - (okAdd and math.floor(tonumber(added) or 0) or 0)
        if rest > 0 and type(MCFActors) == "table"
            and type(MCFActors.BroadcastDrop) == "function" then
            -- 塞不下丢在脚下：key 带上 pid + seq，各端同 key 去重只掉一瓶
            MCF_Invoke(MCFActors.BroadcastDrop, "glass_bottle", rest,
                tonumber(rec.x) or 0, tonumber(rec.y) or 0,
                "potion-refund:" .. tostring(pid) .. ":" .. tostring(seq),
                0, 64, 0, nil)
        end
    end
    -- 收尾一声：读条循环已停，这里补最后一下吞咽（drink_end 是一次性事件，
    -- 不能复用 kind "drink" —— 那是读条循环的启动键，误发会重新起循环）
    if type(MCFPlayers) == "table" and type(MCFPlayers.SoundEvents) == "table"
        and type(MCFPlayers.SoundEvents.Fx) == "function" then
        MCF_Invoke(MCFPlayers.SoundEvents.Fx, "drink_end", pid, nil, SharedFrame())
    end
    return true
end
-- 根 script.lua 的事件入口转发到这里
function PT.OnDrink(params)
    local net = N()
    if net == nil or type(net.SharedCall) ~= "function" then return false end
    local ok, ret = MCF_Invoke(net.SharedCall, PT.ApplyPacket, params)
    return ok and ret == true
end
-- 本机发起饮用（item.use 绑定回调）
-- 普通药水先起 2 秒读条（02b_drink_hold），走完才真正结算；
-- 喷溅药水交给 03_throw，立即投出、不读条。
local function UsePotion(ctx)
    if type(ctx) ~= "table" or type(ctx.item) ~= "string" then return false end
    local item = ctx.item
    if not PT.IsPotion(item) then return false end
    -- 任何 MCF 面板开着时，右键属于面板（拿放 / 逐个放），不该顺手把药水喝掉。
    -- 以前没有这道闸门：面板里右键挪一瓶药水，引擎的 item.use 也一起触发，
    -- 手一抖药水就没了。
    if type(MCFPlayers) == "table"
        and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.AnyOpen) == "function" then
        local okOpen, opened = MCF_Invoke(MCFPlayers.UIState.AnyOpen)
        if okOpen and opened == true then return false end
    end
    -- 背包 / 工作台 / 箱子 / 熔炉 / 酿造台
    if type(MCFPlayers) == "table" then
        local P = MCFPlayers
        if type(P.UI) == "table" and type(P.UI.IsOpen) == "function" then
            local okUi, isOpen = MCF_Invoke(P.UI.IsOpen)
            if okUi and isOpen == true then return false end
        end
        if type(P.Workbench) == "table" and type(P.Workbench.IsVisible) == "function" then
            local okWb, isWb = MCF_Invoke(P.Workbench.IsVisible)
            if okWb and isWb == true then return false end
        end
        if type(P.UI) == "table" and type(P.UI.CallFunctions) == "function" then
            local open = P.UI.CallFunctions("mcf_functions_station_visible", {})
            if open == true then return false end
        end
    end
    -- 酿造台面板（世界侧状态，不登记在 station_visible 里）
    if type(PT.BrewIsOpen) == "function" then
        local okBrew, openBrew = MCF_Invoke(PT.BrewIsOpen)
        if okBrew and openBrew == true then return false end
    end
    local actor = LocalActor()
    if type(actor) ~= "table" then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    local kind = PT.KindOf(item)
    if kind ~= "potion" then
        return PT.ThrowPotion(actor, ctx, item)
    end
    -- 效果键可能带档位后缀（swiftness_ii / turtle_i_long，PT.BaseOf 拼的）。
    -- 共同结算在 ApplyPacket 里用同一条口径重新拼一次，两处必须一致；
    -- 带后缀的键一路走 PT.EffectOf / PT.KeyOf，落到 potion_<短名>_<档位> 注册项上。
    local base = PT.BaseOf(item)
    if base == nil then return false end
-- 槽号必须与共同记录的槽位号一致：共同端按它校验手里拿的确实是这件药水
    local slot = nil
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local okS, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if okS and type(got) == "number" then slot = math.floor(got) end
    end
    if slot == nil then return false end
-- 长按读条：按下右键只起读条，满 2 秒由 DrinkHoldStep 调 UsePotionNow 结算
    if type(PT.DrinkHoldStart) == "function" then
        local total = tonumber(Cfg.DrinkHoldSeconds) or 2
        if total > 0 then
-- 冷却没过就不起读条：起读条意味着要按满 total 秒，中途必然被结算挡回，
-- 玩家只会看到"按了很久什么都没发生"
            if type(PT.DrinkReady) == "function" and PT.DrinkReady(pid) ~= true then
                return false
            end
            PT.DrinkHoldStart(item, slot)
            if ctx ~= nil then ctx.handled = true end
            return true
        end
    end
    return PT.UsePotionNow(item, slot)
end
PT.UsePotion = UsePotion
-- 真正结算：读条走完后由 02b_drink_hold 调用，参数是已经确定的手里那一件。
-- 冷却 / 序号 / 广播 / 空瓶返还全部在这里，与"立即喝"（读条时长配成 0）共用。
function PT.UsePotionNow(item, slot)
    if type(item) ~= "string" or item == "" then return false end
    -- 奶桶也走同一条读条：DrinkHoldStep 统一调这里结算
    if item == "milk_bucket" then
        if type(MCFMilk) == "table" and type(MCFMilk.UseNow) == "function" then
            local okMilk, doneMilk = MCF_Invoke(MCFMilk.UseNow, slot)
            return okMilk == true and doneMilk == true
        end
        return false
    end
    local actor = LocalActor()
    if type(actor) ~= "table" then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    if PT.KindOf(item) ~= "potion" then return false end
    local base = PT.BaseOf(item)
    if base == nil then return false end
    if CooldownOk(pid, Num(Cfg.DrinkCooldownSeconds, 0.6, 0, 10)) ~= true then
        return true
    end
    if slot == nil then
        if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
            local okS, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
            if okS and type(got) == "number" then slot = math.floor(got) end
        end
    end
    if slot == nil then return false end
    local seq = 1
    local rec = Canonical(pid)
    local vitals = V()
    if type(rec) == "table" and vitals ~= nil then
        local v = vitals.Normalize(rec)
        seq = (tonumber(v.potionSeq) or 0) + 1
    end
    local packet = string.format("%d|%d|%d|%s|1.0", pid, seq, slot, item)
-- SendScriptEvent 是 void：只看调用有没有抛错，不看返回值。
-- 本机不补调 OnDrink / ApplyPacket —— 事件回到本机时会再执行一次，补调就是双发。
    if type(SendScriptEvent) ~= "function" then
        LogRate("drink-unavailable", "[MCF.Potions] drink event unavailable")
        return false
    end
    if MCF_Invoke(SendScriptEvent, "MCF_PotionDrink",
        string.format("%q", packet), MCF_Target("_mcf"), true) ~= true then
        LogRate("drink-send:" .. tostring(pid),
            "[MCF.Potions] drink event send failed pid=" .. tostring(pid)
            .. " item=" .. tostring(item)
            .. " slot=" .. tostring(slot)
            .. " seq=" .. tostring(seq))
        return false
    end
    -- 空瓶返还与溢出掉落都在 ApplyPacket 的共同结算里做（见那条注释）
    return true
end
-- 每物理帧推进：共同表结算 + 本机倍率对齐
-- data 驱动的持续状态一律由 Update 物理帧推进，不使用 ScheduleCall 自循环。
function PT.Step(frame)
    local net = N()
    if net == nil or type(net.SharedCall) ~= "function" then return 0 end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 0 end
    local ok, n = MCF_Invoke(net.SharedCall, PT.StepShared, frame)
    PT.SyncLocalBooks(tonumber(frame) or 0)
    if not ok then return 0 end
    return tonumber(n) or 0
end
-- 共同上下文：遍历全部玩家记录，结算到期与 DoT / 回血
-- 遍历键先排序，保证各端处理顺序一致。
function PT.StepShared(frame)
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 then return 0 end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 0 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 0 end
    local vitals = V()
    if vitals == nil then return 0 end
    local sorted = {}
    local key
    for key in pairs(byId) do sorted[#sorted + 1] = key end
    table.sort(sorted)
    local active = 0
    local i
    for i = 1, #sorted do
        local rec = byId[sorted[i]]
        if type(rec) == "table" then
            local v = vitals.Normalize(rec)
            local effects = v.potionEffects
            if type(effects) == "table" then
                local expired = nil
                local regId, untilFrame
                for regId, untilFrame in pairs(effects) do
                    if (tonumber(untilFrame) or 0) <= f then
                        expired = expired or {}
                        expired[#expired + 1] = regId
                    else
                        active = active + 1
                    end
                end
                if expired ~= nil then
                    local j
                    for j = 1, #expired do effects[expired[j]] = nil end
                end
-- 倒地：药水效果一并清掉，复活后不会带着跑
                if v.dead == true and next(effects) ~= nil then
                    v.potionEffects = {}
                end
                if v.dead ~= true then
                    PT.TickDots(rec, v, f)
                end
            end
        end
    end
    return active
end
-- 毒每 3 秒结算一次，生命恢复仍每秒结算
-- 中毒一律不致死：最低保留 1 点，倒地交给战斗系统结算。
function PT.TickDots(rec, v, frame)
    local effects = v.potionEffects
    if type(effects) ~= "table" then return false end
    local hurt = 0
    local healed = 0
    local regId
-- 生命恢复：每秒一次
    local last = tonumber(v.potionDotAt) or 0
    if last <= 0 then
        v.potionDotAt = frame
    else
        local ticks = math.floor((frame - last) / FPS)
        if ticks > 5 then ticks = 5 end
        if ticks >= 1 then
            v.potionDotAt = last + ticks * FPS
            for regId in pairs(effects) do
                if regId == PT.PREFIX .. "regeneration" then
                    healed = healed + 1 * ticks
                elseif regId == PT.PREFIX .. "regeneration_ii" then
                    healed = healed + 2 * ticks
                end
            end
        end
    end
-- 中毒：每 3 秒一次；效果消失时重置计时，重新中毒不会立刻结算
    local poisonOn = effects[PT.PREFIX .. "poison"] ~= nil
        or effects[PT.PREFIX .. "poison_ii"] ~= nil
    if not poisonOn then
        if (tonumber(v.potionPoisonAt) or 0) ~= 0 then v.potionPoisonAt = 0 end
    else
        local lastPoison = tonumber(v.potionPoisonAt) or 0
        if lastPoison <= 0 then
            v.potionPoisonAt = frame
        else
            local span = FPS * 3
            local poisonTicks = math.floor((frame - lastPoison) / span)
            if poisonTicks > 5 then poisonTicks = 5 end
            if poisonTicks >= 1 then
                v.potionPoisonAt = lastPoison + poisonTicks * span
                if effects[PT.PREFIX .. "poison_ii"] ~= nil then
                    hurt = hurt + 2 * poisonTicks
                else
                    hurt = hurt + 1 * poisonTicks
                end
            end
        end
    end
    local hpMax = tonumber(v.hpMax) or 20
    if hurt > 0 then
        PT.HurtOrHeal(rec, v, math.floor(hurt + 0.5), 0, frame, "potion_poison")
    end
    if healed > 0 then
        v.hp = math.min(hpMax, (tonumber(v.hp) or 0) + healed)
    end
    return (hurt > 0 or healed > 0)
end
-- 本机倍率对齐：把共同表里的"带乘子"效果同步进 actor.buffs
-- 只处理本端已有的 actor 实体（本人与幽灵），不写 data。
function PT.SyncLocalBooks(frame)
    local players = P()
    if players == nil or type(players.Buffs) ~= "table" then return end
    if type(MCFActors) ~= "table" or type(MCFActors.List) ~= "function" then return end
    local ok, list = MCF_Invoke(MCFActors.List)
    if not ok or type(list) ~= "table" then return end
    local i
    for i = 1, #list do
        local snap = list[i]
        if type(snap) == "table" and snap.playerId ~= nil then
            local rec = Canonical(snap.playerId)
            if type(rec) == "table" and rec.vitals ~= nil then
                local actor = nil
                if type(MCFActors.Get) == "function" then
                    local okG, got = MCF_Invoke(MCFActors.Get, snap.id)
                    if okG and type(got) == "table" then actor = got end
                end
                if actor ~= nil then
                    PT.AlignActor(actor, rec.vitals.potionEffects, frame)
                end
            end
        end
    end
end
-- 把共同效果表里带乘子的条目同步进 actor.buffs，其余一律不占书位
function PT.AlignActor(actor, effects, frame)
    local players = P()
    if players == nil or type(players.Buffs) ~= "table" then return end
    local Buffs = players.Buffs
    local book = actor.buffs
    if type(book) ~= "table" then
        book = {}
        actor.buffs = book
    end
    local SCALING = PT.SCALING
-- 先清掉本模块上过、但共同表里已经没有的效果
    local regId
    for regId in pairs(SCALING) do
        if type(effects) ~= "table" or effects[regId] == nil then
            book[regId] = nil
        end
    end
    if type(effects) ~= "table" then return end
-- 再按剩余时长续写：Buffs.Apply 只在"从无到有"时回调，不会重复播特效
    local untilFrame
    for regId, untilFrame in pairs(effects) do
        if SCALING[regId] == true then
            local left = ((tonumber(untilFrame) or 0) - frame) / FPS
            if left > 0 then
                MCF_Invoke(Buffs.Apply, actor, regId, left, "potion")
            else
                book[regId] = nil
            end
        end
    end
end
-- 某玩家当前是否带某个通道（供 04_channels 的专属结算查询）
function PT.HasChannel(rec, channel, frame)
    if type(rec) ~= "table" or type(rec.vitals) ~= "table" then return false end
    local effects = rec.vitals.potionEffects
    if type(effects) ~= "table" then return false end
    local regId = PT.KeyOf(channel)
    if regId == nil then return false end
    return ((tonumber(effects[regId]) or 0) - math.floor(tonumber(frame) or 0)) > 0
end
-- 注册 item.use。
-- ★ 必须用 owner = "*" 的通配绑定，不能每件药水各绑一次：
--   一是 R.BIND_LIMIT = 64（registry/script/03_effects.lua），而药水有 73 件
--   （72 件成药 + 水瓶），逐件绑定会在第 65 件起全部失败 ——
--   Bind 返回 {ok=false}，但旧的 PT.BindUse 只统计成功的，
--   第 64 件之后被静默丢弃，表现就是"右键喝不了药水"，且日志里一行都不留。
--   二是逐件绑定会让日后加药水又撞上限。
-- Emit 的 owner 过滤里 binding.owner == "*" 是放行的（见 R.Emit），
-- 所以一个通配绑定就能覆盖全部物品，实际用哪件由 ctx.item 判定。
function PT.BindUse()
    if type(MCFRegistry) ~= "table" or type(MCFRegistry.Bind) ~= "function" then return 0 end
    local Items = MCFItems and MCFItems.Config and MCFItems.Config.Items
    if type(Items) ~= "table" then return 0 end
    local ret = MCFRegistry.Bind("*", "item.use", UsePotion)
    local ok = (type(ret) == "table" and ret.ok == true)
    if not ok then
        local reason = (type(ret) == "table") and tostring(ret.err) or "bind returned non-table"
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Potions] item.use bind FAILED: " .. reason)
        end
        return 0
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Potions] item.use bound (wildcard, all items)")
    end
    return 1
end
