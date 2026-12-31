-- survival：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
-- 本局是否起床战争（需求：床战锁定饱食度满格）。
-- 与 scripts/bedwars/deathexp.lua 同款判定 —— 玩家/物品/世界在同一个
-- data 中运行（见 modules/integration.lua 头注），直接读 data.mcfMode。
local function BedwarsActive()
    return type(data) == "table" and tostring(data.mcfMode) == "bedwars"
end
-- 本局死亡后能不能复活（唯一入口，供本文件与 03_revive 共用）
-- 需求：饥饿游戏死亡后不可复活，最后存活者获胜。
-- ★ 为什么不能只读 data.mcfNoRespawn：
-- 引擎为**每个脚本**各存一份 data（官方文档：data table ... for each script），
-- 饥饿模式在 _MCF 那份 data 里写 mcfNoRespawn，而本文件的复活计时跑在
-- _MCF_actors 里，读的是它自己那份 data —— 那个字段在这里**永远是 nil**。
-- 所以标记必须由 _MCF 通过 MCF_CallScript 推进来（见
-- modules/players/script/01_settings.lua 的 mcf_players_set_no_respawn），
-- 落在本脚本的 MCFPlayers.State 上，本函数只读这个本机状态。
-- 起床战争：把"记录 / 人物对象 / 本机"统一折算成 1（蓝）或 2（红）
-- 队伍归一化与 mode/bedwars.lua 的 BW.LocalTeam 完全一致：奇数队 = 1 队，偶数队 = 2 队。
-- ★ 传了记录 / 人物就**只认它自带的队伍**（rec.teamId / rec.team），查不到返回 nil；
-- 绝不退回 BW.LocalTeam()：那会把"判别谁的床"偷换成"判别本机自己的床"，
-- 各端算出不同结论 —— 站红队的客户端去结算蓝队玩家的死亡时，看到的是
-- "自己队的床还在"，于是照样发复活倒计时（用户实机反馈：
-- "拆床后击杀仍复活、倒计时结束照常起身、再击杀也仍不结算"）。
-- 拿不准时按"床还在"处理（照发机会），真正的纠偏交给共同帧号判据
-- V.RespawnChanceRevoked 在 Step 里逐帧收敛 —— 多给一次只是晚一帧结算，
-- 错收回却会让还能复活的人当场被误判阵亡。
-- 只有**完全没给记录**（观战 HUD 那条路径）才用本机队伍兜底。
local function TeamOf(rec)
    local BW = (type(Grid) == "table") and Grid.BedWars or nil
    local team = nil
    if type(rec) == "table" then
        team = tonumber(rec.teamId) or tonumber(rec.team)
    elseif type(BW) == "table" and type(BW.LocalTeam) == "function" then
        local ok, t = MCF_Invoke(BW.LocalTeam)
        if ok then team = tonumber(t) end
    end
    if team == nil or team <= 0 then return nil end
    if team > 2 then team = ((math.floor(team) % 2) == 1) and 1 or 2 end
    return team
end
-- 取一条记录 / 人物对象的 vitals（vitals 表本身、记录、人物、playerId 都行）
local function VitalsOf(rec)
    if type(rec) ~= "table" then return nil end
    if type(rec.vitals) == "table" then return rec.vitals end
    local P = __MCF_SCOPE.P
    if type(P) == "table" and type(P.RawRecord) == "function" then
        local real = P.RawRecord(rec)
        if type(real) == "table" and type(real.vitals) == "table" then return real.vitals end
    end
    return nil
end
-- 起床战争：这个玩家所在队伍的床是不是已经拆了（拆了 = 死了不再复活，直接观战）
-- 传了 rec 就按这个玩家的队伍查；没传就看本机队伍（观战 HUD 那条路径）。
function __MCF_SCOPE.V.TeamBedDown(rec)
    local BW = (type(Grid) == "table") and Grid.BedWars or nil
    if type(BW) ~= "table" or type(BW.TeamBedDown) ~= "function" then return false end
    local team = TeamOf(rec)
    if team == nil then return false end
    local ok2, down = MCF_Invoke(BW.TeamBedDown, team)
    if ok2 then return down == true end
    return false
end
-- 起床战争：这个玩家所在队伍的床是**哪一帧**被拆的（0 = 没拆 / 帧号未知）
function __MCF_SCOPE.V.BedDownFrameFor(rec)
    local BW = (type(Grid) == "table") and Grid.BedWars or nil
    if type(BW) ~= "table" or type(BW.TeamBedDownFrame) ~= "function" then return 0 end
    local team = TeamOf(rec)
    if team == nil then return 0 end
    local ok2, f = MCF_Invoke(BW.TeamBedDownFrame, team)
    if not ok2 then return 0 end
    local n = math.floor(tonumber(f) or 0)
    if n <= 0 then return 0 end
    return n
end
-- 全局禁复活（饥饿游戏）：与"某队床被拆"分开 —— 后者只对那一队成立，
-- 不能拿来拦别人队的复活请求（各端本机队伍不同，拦错了就会不同步）。
function __MCF_SCOPE.V.NoRespawnMode()
    local P = MCFPlayers
    if type(P) == "table" and type(P.State) == "table" then
        return P.State.noRespawn == true
    end
    return type(data) == "table" and data.mcfNoRespawn == true
end
function __MCF_SCOPE.V.CanRespawn(rec)
    local P = MCFPlayers
    if type(P) == "table" and type(P.State) == "table" then
        if P.State.noRespawn == true then return false end
-- 起床战争：**这个玩家所在队**的床被拆了 → 死了不复活（观战 HUD 会显示"观战"而不是倒计时）
        if __MCF_SCOPE.V.TeamBedDown(rec) == true then return false end
        return true
    end
    -- 极端兜底：玩家模块还没装载时，退回旧字段（正常链路不会走到）
    return not (type(data) == "table" and data.mcfNoRespawn == true)
end
-- 起床战争拆床后，**床被拆之前就已经倒地**的玩家手上那次
-- 复活机会不收回 —— 他还要复活一次，必须等这条命也死掉才算真正死亡。
-- 判据只看共同倒计时 respawnAt > 0（死亡当帧发放、复活时清零、各端一致），
-- 不能看 CanRespawn：那是"床现在还在不在"，拆床之后它对所有本队玩家都为假。
function __MCF_SCOPE.V.RespawnPending(rec)
    local v = VitalsOf(rec)
    if type(v) ~= "table" then return false end
    if v.dead ~= true then return false end
    return (tonumber(v.respawnAt) or 0) > 0
end
-- **这次倒计时还算不算数** —— 拆床与倒地的先后关系。
-- · 床没拆 / 不知道拆床帧（旧存档只写了"拆了"）/ 记录里没有倒地帧（旧档）
-- → 不算作废（宁可多给一次机会，也绝不把还能复活的人误判成永久阵亡）；
-- · 床在倒地**之前**就被拆了 → 作废：这次死亡本来就该永久阵亡，
-- 某个端判据跑偏发出来的倒计时必须收回来，否则局永远不结算。
-- 两个帧号都是共同数据：拆床帧写在 data.mcfBWBedsDown[team]（BW.TeamBedDownFrame），
-- 倒地帧写在 rec.vitals.deathFrame（MarkDead 落笔）—— 各端同一帧得出同一结论。
function __MCF_SCOPE.V.RespawnChanceRevoked(rec, v)
    local bf = __MCF_SCOPE.V.BedDownFrameFor(rec)
    if bf <= 0 then return false end
    local vit = (type(v) == "table") and v or VitalsOf(rec)
    local df = 0
    if type(vit) == "table" then df = math.floor(tonumber(vit.deathFrame) or 0) end
    if df <= 0 then return false end
    return bf < df
end
-- 能不能把这个人扶起来（手动复活 Ctrl+B / 自动复活的统一入口）：
-- · 全局禁复活（饥饿游戏）→ 一律不行；
-- · 手上还握着一次**有效**的复活机会 → 可以（床拆了也不收回，
-- 但"床先拆、之后才倒地"那次已经作废，不能拿来起身）；
-- · 否则看床在不在（CanRespawn）。
function __MCF_SCOPE.V.MayRevive(rec)
    if __MCF_SCOPE.V.NoRespawnMode() == true then return false end
    if __MCF_SCOPE.V.RespawnPending(rec) == true
        and __MCF_SCOPE.V.RespawnChanceRevoked(rec) ~= true then
        return true
    end
    return __MCF_SCOPE.V.CanRespawn(rec) == true
end
function __MCF_SCOPE.V.VanillaDamage(raw, armor, toughness, epf, resistance, bypassArmor)  -- 纯函数（原版三段管线）
    raw = tonumber(raw) or 0
    if raw <= 0 then return 0, nil end
    armor = math.max(0, tonumber(armor) or 0)
    toughness = math.max(0, tonumber(toughness) or 0)
    local armorCut = 0  -- 护甲段减免系数（0 = 没减免）
    if bypassArmor ~= true then
        local e = math.min(20, math.max(armor / 5, armor - raw / (2 + toughness / 4)))
        armorCut = e / 25
        raw = raw * (1 - armorCut)
    end
    local resist = math.min(4, math.max(0, math.floor(tonumber(resistance) or 0)))
    if resist > 0 then raw = raw * (1 - resist * 0.2) end
    local prot = math.min(20, math.max(0, math.floor(tonumber(epf) or 0)))
    if prot > 0 then raw = raw * (1 - prot * 0.04) end
    return raw, { armorCut = armorCut, resist = resist, prot = prot }
end
-- 韧性总和：与 V.Armor 同款按 worn 现算（穿脱即生效，不存副本）
function __MCF_SCOPE.V.Toughness(actorOrId)  -- 韧性总和（worn 现算）
    local total = 0
    local rec = __MCF_SCOPE.P.RawRecord and __MCF_SCOPE.P.RawRecord(actorOrId) or __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) == "table" and type(rec.worn) == "table" then
        if type(__MCF_SCOPE.P.ArmorOf) == "function" then
            for _, slot in ipairs(__MCF_SCOPE.P.ARMOR_SLOT_ORDER or { "head", "chest", "legs", "feet" }) do
                local item = rec.worn[slot]
                if type(item) == "string" and item ~= "" then
                    local info = __MCF_SCOPE.P.ArmorOf(item)
                    if type(info) == "table" then
                        total = total + (tonumber(info.toughness) or 0)
                    end
                end
            end
        end
    end
    local bmState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
    local bmBuffs = (type(bmState) == "table" and type(bmState.bloodmoonBuffs) == "table") and bmState.bloodmoonBuffs or nil
    if bmBuffs ~= nil then total = total + (tonumber(bmBuffs.toughness) or 0) end
    if total < 0 then total = 0 end
    return total
end
-- 共享：扣血 / 回血 / 掉饱食度
-- ★ 图腾抑制开关：死亡确认补算（V.OnKilled 重放致命一击）必须跳过图腾——
-- kill 确认语义 = "别端已按同一命中结算出死亡"（与 ForceDeath 的 skipTotem 同理）。
-- 若补算重问图腾，漏包端手里还没消耗的图腾会再次救活已被别端判死的人，
-- FORCE-DEATH REJECT 放弃纠偏 → 该端假活并持续广播 alive 姿态，
-- 其他端尸体被拉起来 + 血条按 hp=0 隐藏 = "血条清空却不倒地、本机假活"的假死。
-- 开关是本机局部（SharedCall 内设置/清除，同帧同值），只覆盖补算那一跳。
local totemSuppress = false
function __MCF_SCOPE.V.SetTotemSuppress(flag)
    totemSuppress = (flag == true)
end
function __MCF_SCOPE.MarkDead(rec, v, frame, skipTotem, hitSource, hitAttacker, hitMobDef, hitWeapon)  -- 锁屏 / 暂停时也要能跑，所以不能有 GetRealTime 之类的本机依赖。
-- hitSource / hitAttacker / hitMobDef（可选）：致命一击的来源、攻击者编号与生物图鉴 id，供死亡播报读。
-- 不死图腾拦截（唯一死亡出口）：granted = 本次已消耗图腾免死，不进入死亡结算。
-- skipTotem 只给"死亡确认补发"用：那一路的死亡结果已在各端按同一命中结算过。
    if skipTotem ~= true and totemSuppress ~= true
        and type(__MCF_SCOPE.V.TryTotem) == "function" then
        if __MCF_SCOPE.V.TryTotem(rec, v, frame) == "granted" then return end
    end
    local s = __MCF_SCOPE.V.settings
    v.hp = 0
    v.dead = true
-- 死亡落盘：所有死亡唯一出口（伤害 / 饿死 / 虚空 / 强制死亡都走这里），
-- 配合 [MCF:Combat] HIT 行可以直接还原"最后一击"的来源与数值
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:Combat] Death pid=%s frame=%s skipTotem=%s",
            tostring(type(rec) == "table" and rec.id or "?"),
            tostring(frame), tostring(skipTotem == true)))
    end
-- 死亡清空金苹果体系效果：吸收 / 再生 / 抗性 / 抗火都不该带进下一条命
    v.absorbHp = 0
    v.absorbMax = 0
    v.absorbUntil = 0
    v.regenLevel = 0
    v.regenUntil = 0
    v.regenCarry = 0
    v.resistLevel = 0
    v.resistUntil = 0
    v.fireResistUntil = 0
-- 死亡清空饱和度 / 疲劳：复活后从出生饱和度重新开始
    v.saturation = 0
    v.exhaustion = 0
-- 禁复活模式（饥饿游戏）：不排复活倒计时，respawnAt 保持 0。
-- 观战 HUD 只认 respawnAt > 0，于是直接显示"观战"而不是"复活倒计时 N 秒"；
-- Step 里虽然还有一道"全局禁复活"守卫，但源头就不给倒计时更干净。
-- ★ 起床战争：判据是"死亡当帧"的 CanRespawn（床现在还在不在）——
-- 床被拆掉之后死亡 → 不发倒计时 = 这次是真正死亡；
-- 床拆之前倒下的人倒计时早就发出去了，Step 不会收回（见那里的注释）。
-- ★ 倒地帧（deathFrame）永远记下来：拆床与倒地的先后关系要靠它判
-- （见 V.RespawnChanceRevoked）—— 即使这一帧没发机会也要记，
-- 否则"床先拆、后倒地"这种错发出去的倒计时没法被纠回来。
    v.deathFrame = math.floor(tonumber(frame) or 0)
-- 凶手归属（死亡播报用）：玩家击杀记下凶手编号与当时手持物品，
-- 环境 / 自杀 / 饿死为空。显式传入的 hitAttacker 优先，
-- 其次是药水标签里的 killer（见 modules/potions/02_drink 的 NoteDeathSource）。
    local killer = nil
    local mobDef = nil  -- 生物击杀的图鉴 id（如 monster_skeleton）
    if type(hitMobDef) == "string" and #hitMobDef <= 40 and hitMobDef:match("^[%w_]+$") ~= nil then
        mobDef = hitMobDef
    end
    local hitAttackerPid = math.floor(tonumber(hitAttacker) or 0)
    if mobDef == nil and hitAttackerPid > 0 then
        if rec.id == nil or hitAttackerPid ~= tonumber(rec.id) then killer = hitAttackerPid end
    end
-- 死因：致命一击显式带的来源优先；否则接药水 / 其它模组扣血前挂的标签
-- （见 modules/potions/02_drink 的 NoteDeathSource）。
-- 只认死亡前后 1 秒内挂的标签：更早的说明那一击没打死人（比如喝了
-- 瞬间伤害还剩 1 点血），不能拿它的死因去解释后来真正的那次死亡。
-- 读一次就清，避免下一条命沿用上一次的死因。
    local srcTag, srcKiller, srcFrameOk = nil, nil, nil
    if type(rec) == "table" and type(rec.mcfDeathSource) == "table" then
        local srcFrame = math.floor(tonumber(rec.mcfDeathSource.frame) or 0)
        local nowFrame = math.floor(tonumber(frame) or 0)
        if math.abs(nowFrame - srcFrame) <= 25 then
            srcTag = tostring(rec.mcfDeathSource.source or "")
            srcKiller = math.floor(tonumber(rec.mcfDeathSource.killer) or 0)
            if srcKiller > 0 and srcKiller ~= tonumber(rec.id) and killer == nil then
                killer = srcKiller
            end
            srcFrameOk = srcFrame
        end
        rec.mcfDeathSource = nil
    end
    if hitSource ~= nil and hitSource ~= "" then
        v.deathCause = tostring(hitSource)
        v.deathCauseFrame = math.floor(tonumber(frame) or 0)
    elseif srcTag ~= nil then
        v.deathCause = srcTag
        v.deathCauseFrame = srcFrameOk
    else
        v.deathCause = nil
        v.deathCauseFrame = nil
    end
    v.deathKiller = killer
    v.deathMob = mobDef
-- 播报武器只取致命一击透传值：不读攻击者事后可能变化的 held 外观字段，保证各端一致
    v.deathWeapon = nil
    if mobDef ~= nil then
        v.deathWeapon = tostring(hitSource or "")
        if v.deathWeapon == "" then v.deathWeapon = nil end
    elseif type(hitWeapon) == "string" and hitWeapon:match("^[%w_:%-]+$") ~= nil then
        v.deathWeapon = hitWeapon
    end
    if __MCF_SCOPE.V.CanRespawn(rec) == true then
        v.respawnAt = (tonumber(frame) or 0) + s.respawnFrames
        if type(rec) == "table" and rec.online == false then
            v.respawnPausedAt = tonumber(frame) or 0
        else
            v.respawnPausedAt = 0
        end
    else
        v.respawnAt = 0
        v.respawnPausedAt = 0
    end
    v.regenAt = v.respawnAt
    v.regenPauseUntil = 0
    v.starveAt = v.respawnAt
    v.drainAt = v.respawnAt
    if type(rec) == "table" then rec.vitals = v end
    if MCFNet then MCFNet.DropDeath(rec, frame) end
-- 起床战争：死亡经验处理（投票档位 保留 / 一半 / 全部）。
-- 这里是**所有**死亡入口的唯一出口（伤害 / 饿死 / 虚空 / 漏帧补齐），
-- 所以放在这里结算最稳：各端同帧、同数据、同结果，不会重复扣。
    if type(Grid) == "table" and type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.OnDeath) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.OnDeath, rec, frame)
    end
end
-- 强制死亡（防不同步）：跳过伤害管线直接把目标置死。
-- 供"击杀者死亡确认广播"（MCF_PlayerVitalsKilled）的接收端使用：
-- 漏掉命中事件的端收到广播后走这里补齐死亡状态（含死亡掉落 / 动作代数
-- 递增 / 复活计时），与正常死亡完全同一条出口。已经死亡时幂等忽略。
function __MCF_SCOPE.V.ForceDeath(playerId, frame, hitSource, hitAttacker, hitMobDef, hitWeapon)  -- 漏掉命中事件的端收到广播后走这里补齐死亡状态
    local rec = __MCF_SCOPE.P.Record(playerId)
    if type(rec) ~= "table" then return false end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if v.dead then return false end
-- 这一路代表"别端已确认死亡"：不再问图腾，否则落后端会把已判死的人救活。
    __MCF_SCOPE.MarkDead(rec, v, frame, true, hitSource, hitAttacker, hitMobDef, hitWeapon)
    return true
end
-- 直接扣血（已经算好减伤）；返回实际扣掉的血量。
-- skipTotem = true 时跳过图腾（虚空致死：源 "void"，见 OnHit 调用点）——
-- 掉进虚空不应消耗图腾救回（救回后还悬在虚空里，只会连环再烧图腾）。
-- hitSource / hitAttacker / hitMobDef（可选）：死亡播报读的来源、攻击者与生物图鉴 id，透传给 MarkDead。
function __MCF_SCOPE.V.ApplyDamage(playerId, amount, frame, skipTotem, hitSource, hitAttacker, hitMobDef, hitWeapon)
    local s = __MCF_SCOPE.V.settings
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return 0 end
-- 伤害钩子：外部模组可以在 player.damage 里改 amount / 直接取消
    if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local hctx = { playerId = playerId, amount = amount, frame = frame, owner = playerId }
        local ret = MCF_Invoke(MCFRegistry.Emit, "player.damage", hctx)
        if ret ~= nil and hctx.cancelled == true then return 0 end
        amount = math.floor(tonumber(hctx.amount) or amount)
        if amount <= 0 then return 0 end
    end
    local rec = __MCF_SCOPE.P.Record(playerId)
    if type(rec) ~= "table" then return 0 end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if v.dead then return 0 end
    local before = v.hp
    v.hp = v.hp - amount
    if v.hp <= 0 then
        v.hp = 0
        __MCF_SCOPE.MarkDead(rec, v, frame, skipTotem, hitSource, hitAttacker, hitMobDef, hitWeapon)
    else
-- 挨打会打断自然回血的节拍，避免"边打边回"
        v.regenPauseUntil = (tonumber(frame) or 0) + s.regenHitPauseFrames
        v.regenAt = v.regenPauseUntil
    end
    return before - v.hp
end
function __MCF_SCOPE.V.ApplyHeal(playerId, amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return 0 end
-- 治疗钩子：外部模组可以在 player.heal 里加/减治疗量
    if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local hctx = { playerId = playerId, amount = amount, owner = playerId }
        MCF_Invoke(MCFRegistry.Emit, "player.heal", hctx)
        if hctx.cancelled == true then return 0 end
        amount = math.floor(tonumber(hctx.amount) or amount)
        if amount <= 0 then return 0 end
    end
    local rec = __MCF_SCOPE.P.Record(playerId)
    if type(rec) ~= "table" then return 0 end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if v.dead then return 0 end
    local before = v.hp
    v.hp = math.min(v.hpMax, v.hp + amount)
    return v.hp - before
end
function __MCF_SCOPE.V.ApplyFood(playerId, amount, saturation)
    local s = __MCF_SCOPE.V.settings
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return 0 end
    local rec = __MCF_SCOPE.P.Record(playerId)
    if type(rec) ~= "table" then return 0 end
    local v = __MCF_SCOPE.V.Normalize(rec)
    local before = v.hunger
    v.hunger = math.min(v.hungerMax, v.hunger + amount)
-- 原版：吃东西同时补饱和度（先补满饱食度，再加饱和度缓冲）
    local sat = tonumber(saturation) or 0
    if sat > 0 then
        local satMax = s.saturationMax
        v.saturation = math.min(satMax, (tonumber(v.saturation) or 0) + sat)
    end
    return v.hunger - before
end
-- 需求：在下界（或任何非主世界维度）死亡后，复活时回到主世界。
-- 只改共享记录 rec（data.mcfPlayers 里的那一份），因此**所有端算出同一个
-- worldIndex**，不会出现"本机在别处、别人看到你在原维度"的分叉。
-- 真正切视图只对本机自己的 pid 做一次：RequestView 只是登记，Frame 才是执行，
-- 这里顺手把 Frame 也推一下，保证紧接着的 SettleRespawn（同帧晚几步调用）
-- 取复活点时 Blocks.viewDim 已经是主世界，床/出生点不会取到错误维度上。
-- ★ 位置按维度分开存（posByDim），和 Switch.Apply 同一套语义：
-- 下次再进下界还站在原处，而不是被复活点覆盖掉。
function __MCF_SCOPE.ReturnToOverworldOnRevive(rec)
    if type(rec) ~= "table" then return false end
    if type(Dim) ~= "table" or Dim.OVERWORLD == nil then return false end
    local from = math.floor(tonumber(rec.worldIndex) or 0)
-- 已经在主世界：什么都不做（绝大多数死亡都走这条快路）
    if from == Dim.OVERWORLD then return false end
    local byDim = rec.posByDim
    if type(byDim) ~= "table" then
        byDim = {}
        rec.posByDim = byDim
    end
-- 先把躺在地上的坐标存进"离开的维度"，再决定主世界的落点
    if type(rec.x) == "number" and type(rec.y) == "number" then
        byDim[tostring(from)] = { x = rec.x, y = rec.y }
    end
    local target = byDim[tostring(Dim.OVERWORLD)]
    if type(target) == "table" and type(target.x) == "number"
        and type(target.y) == "number" then
        rec.x = target.x
        rec.y = target.y
    end
    rec.worldIndex = Dim.OVERWORLD
-- 通知人物模块重锚（该函数内部只对 localPlayerId 生效，多播也是安全的）
    if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
        local pid = tonumber(rec.id)
        if pid ~= nil then
            MCF_CallScript(MCF_Target("_mcf_players"), -1,
                "mcf_players_dim_apply", { pid, Dim.OVERWORLD }, nil)
        end
    end
-- 只有本机自己的记录才切画面；别人的维度由他们自己那端切
    local pid2 = tonumber(rec.id)
    if pid2 ~= nil and type(__MCF_SCOPE.LocalClientIndex) == "function"
        and math.floor(pid2 / 10000) == __MCF_SCOPE.LocalClientIndex() then
        if type(Dim.Switch) == "table"
            and type(Dim.Switch.RequestView) == "function" then
            Dim.Switch.RequestView(Dim.OVERWORLD)
            if type(Dim.Switch.Frame) == "function" then
                MCF_Invoke(Dim.Switch.Frame)
            end
        end
    end
    __MCF_SCOPE.SubLog("revive to overworld: pid=" .. tostring(pid2)
        .. " from=" .. tostring(from))
    return true
end
-- 复活：原地满血、半饱（所有端同帧算出同一个结果）
function __MCF_SCOPE.Revive(rec, v, frame)
    local s = __MCF_SCOPE.V.settings
    v.dead = false
    v.hp = v.hpMax
-- 起床战争（需求）：复活直接满饱食度（锁定 20），不走"半饱"。
    if BedwarsActive() then
        v.hunger = v.hungerMax
    else
        v.hunger = math.max(1, math.floor(v.hungerMax * s.respawnHungerRatio))
    end
    v.saturation = math.min(s.saturationMax, s.spawnSaturation)
    v.exhaustion = 0
    v.respawnAt = 0
-- 复活即清掉离线暂停标记（下次死亡重新决定是否暂停）
    v.respawnPausedAt = 0
    local f = tonumber(frame) or 0
    v.drainAt = f + s.hungerDrainFrames
    v.regenAt = f + s.regenFrames
    v.regenPauseUntil = 0
    v.starveAt = f + s.starveFrames
    __MCF_SCOPE.V.revivedSerial = (__MCF_SCOPE.V.revivedSerial or 0) + 1
-- 需求（下界死亡 → 回主世界复活）：复活这一刻把玩家从"非主世界维度"拽回主世界。
-- 只改共享记录（data.mcfPlayers），所有端用同一份数据算出同一个结果；
-- 真正切视图只在本机自己身上发一次，否则会把别人的画面也切走。
    __MCF_SCOPE.ReturnToOverworldOnRevive(rec)
    if type(rec) == "table" then rec.vitals = v end
    if type(__MCF_SCOPE.P) == "table" and type(__MCF_SCOPE.P.FillRespawnItems) == "function" then
        local filled = MCF_Invoke(__MCF_SCOPE.P.FillRespawnItems, rec)
        if filled == true and type(rec) == "table" then
            MCFNet.BumpInventory(rec)
        end
    end
end
-- 共享食物效果计时：吸收到期清空、再生逐帧攒血、抗性 / 抗火到期清零。
-- 只在 V.Step 的共享上下文里按共同帧推进，各端结果一致。
function __MCF_SCOPE.V.StepEffects(rec, v, frame)
    if type(v) ~= "table" then return end
-- 1) 伤害吸收到期：剩余吸收值一并清掉（原版效果结束就没了）
    if (tonumber(v.absorbUntil) or 0) > 0 and frame >= v.absorbUntil then
        if (tonumber(v.absorbHp) or 0) > 0 then
            __MCF_SCOPE.SubLogFile("absorb expire pid=" .. tostring(rec.id)
                .. " left=" .. tostring(v.absorbHp) .. " frame=" .. tostring(frame))
        end
        v.absorbHp = 0
        v.absorbMax = 0
        v.absorbUntil = 0
    end
-- 2) 生命恢复：每级 0.4 点/秒（原版 I 级 50 tick、II 级 25 tick 回 1 点）
    if (tonumber(v.regenLevel) or 0) > 0 and frame < (tonumber(v.regenUntil) or 0) then
        local rate = 0.4 * (tonumber(v.regenLevel) or 0)
        v.regenCarry = (tonumber(v.regenCarry) or 0) + rate / __MCF_SCOPE.FPS
        if v.regenCarry >= 1 then
            local amount = math.floor(v.regenCarry)
            v.regenCarry = v.regenCarry - amount
            if v.dead ~= true and (tonumber(v.hp) or 0) > 0 then
                v.hp = math.min(v.hpMax, v.hp + amount)
            end
        end
    elseif (tonumber(v.regenLevel) or 0) > 0 then
        v.regenLevel = 0
        v.regenCarry = 0
    end
-- 血月永久回血：团队再生增益按物理帧累加，与药水再生独立叠加
    local bmRegenState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
    local bmRegenBuffs = (type(bmRegenState) == "table" and type(bmRegenState.bloodmoonBuffs) == "table") and bmRegenState.bloodmoonBuffs or nil
    local bmRegenRate = bmRegenBuffs and tonumber(bmRegenBuffs.regen_hp) or 0
    if bmRegenRate > 0 and v.dead ~= true and (tonumber(v.hp) or 0) > 0
        and (tonumber(v.hpMax) or 0) > 0 and v.hp < v.hpMax then
        v.bmRegenCarry = (tonumber(v.bmRegenCarry) or 0) + math.min(20, bmRegenRate) / __MCF_SCOPE.FPS
        if v.bmRegenCarry >= 1 then
            local bmHeal = math.floor(v.bmRegenCarry)
            v.bmRegenCarry = v.bmRegenCarry - bmHeal
            v.hp = math.min(v.hpMax, v.hp + bmHeal)
        end
    end
-- 3) 抗性 / 抗火到期清零（读取端也按 until 判，这里让 HUD 与数据一致）
    if (tonumber(v.resistLevel) or 0) > 0 and frame >= (tonumber(v.resistUntil) or 0) then
        v.resistLevel = 0
        v.resistUntil = 0
    end
    if (tonumber(v.fireResistUntil) or 0) > 0 and frame >= v.fireResistUntil then
        v.fireResistUntil = 0
    end
end
-- 共享步进：全端同帧、同数据、同结果
function __MCF_SCOPE.V.Step(frame)  -- 用同一个帧号重跑，没有这道门会一帧掉两点饱食度。
    local s = __MCF_SCOPE.V.settings
    if s.enabled == false then return end
    frame = math.floor(tonumber(frame) or 0)
    if frame <= 0 then return end
-- 幂等门：同一帧只推进一次
    if data.mcfVitalsFrame == frame then return end
    if __MCF_SCOPE.V.lastStepFrame ~= nil then
        if frame == (data.mcfVitalsFrame or -1) then return end
        if frame < __MCF_SCOPE.V.lastStepFrame then __MCF_SCOPE.V.lastStepFrame = nil end
    end
    __MCF_SCOPE.V.lastStepFrame = frame
    data.mcfVitalsFrame = frame
    local shared = nil
    if type(data) == "table" then shared = data.mcfPlayers end
    if type(shared) ~= "table" or type(shared.byId) ~= "table" then return end
    for _, rec in MCF_SortedPairs(shared.byId) do
        if type(rec) == "table" then
            local v = __MCF_SCOPE.V.Normalize(rec)
-- 0) 护甲快照：由 worn 现算后写回 data（供重进 / HUD 读）
            v.armor = __MCF_SCOPE.V.Armor(rec)
-- 0b) 食物效果计时（吸收 / 再生 / 抗性 / 抗火）
            __MCF_SCOPE.V.StepEffects(rec, v, frame)
-- ★ 离线冻结（需求）：退出对局的人物（online=false，
-- 停放身体）时间冻结 —— 不掉饱食度、不回血、不饿死、不自动复活。
-- 重进时必须是"退出前那一刻"的状态；唯一还能改它血量的入口是
-- 命中同步（停放身体要能被打，见 actions_sync 的 V.OnHit）。
-- 节拍表照常推进：解冻瞬间不会把积压的掉血/回血一次性爆发。
            local offline = (rec.online == false)
-- ★ 僵尸态收敛（hp<=0 但未进入死亡结算）：正常路径扣到 0 的当帧就进 MarkDead，
-- 图腾救回也会把 hp 拉回 >=1 —— 这个状态只可能来自极端分叉残留。
-- 在共同上下文补一次死亡结算：全端对同一份 data 得出同一结论，图腾仍可救回；
-- 没有图腾则正常倒地 —— 杜绝"血条清空却不倒地、本机假活"的永久卡死
-- （此态下 OnHit 的 hp>0 门槛会拒绝一切命中，没有这个出口就永远无法收敛）。
            if v.dead ~= true and (tonumber(v.hp) or 1) <= 0 then
                __MCF_SCOPE.MarkDead(rec, v, frame)
            end
-- 1) 倒地：到点复活
            if v.dead then
-- 全局禁复活模式（饥饿游戏）：死亡是终局，永远不再起身。
-- · 倒计时清零 —— 观战 HUD 不会显示"复活倒计时"，直接显示"观战"；
-- · 同时把离线暂停标记清掉，避免残留状态影响下一局。
-- 这里必须放在 offline 判定之前：离线 / 在线都不该复活。
-- ★ 这里**只认全局禁复活**，绝不能再问 CanRespawn：
-- 起床战争拆床之后 CanRespawn 对本队所有玩家都为假，那样会把
-- "床拆之前就已经倒地、倒计时已经发出"的那次复活机会一并抹掉
-- （用户实机反馈：拆床后正在复活中的玩家直接不复活了）。
-- 需求是拆床只影响**之后的新死亡**，已发出的机会要留到这条命死掉为止；
-- 新死亡由 MarkDead 走 CanRespawn 判，发不出倒计时（respawnAt = 0）。
                if __MCF_SCOPE.V.NoRespawnMode() == true then
                    if (tonumber(v.respawnAt) or 0) ~= 0 then
                        v.respawnAt = 0
                        v.respawnPausedAt = 0
                        __MCF_SCOPE.SubLogFile("respawn denied (no-respawn mode) pid="
                            .. tostring(rec.id) .. " frame=" .. tostring(frame))
                    end
                elseif offline == true then
                    if (tonumber(v.respawnAt) or 0) > 0
                        and (tonumber(v.respawnPausedAt) or 0) <= 0 then
                        v.respawnPausedAt = frame
                        __MCF_SCOPE.SubLogFile("respawn paused (offline death) pid="
                            .. tostring(rec.id) .. " at=" .. tostring(v.respawnAt))
                    end
                else
-- 从离线恢复：把离线冻结的那段时长整体后移，倒计时接着走
                    local pausedAt = tonumber(v.respawnPausedAt) or 0
                    if pausedAt > 0 then
                        local paused = frame - pausedAt
                        if paused > 0 and (tonumber(v.respawnAt) or 0) > 0 then
                            v.respawnAt = v.respawnAt + paused
                        end
                        v.respawnPausedAt = 0
                        __MCF_SCOPE.SubLogFile("respawn resumed (rejoined) pid="
                            .. tostring(rec.id) .. " at=" .. tostring(v.respawnAt)
                            .. " paused=" .. tostring(pausedAt))
                    end
-- 二次确认：能不能起身看 MayRevive（床还在，或手上还握着已发出的机会）；
-- 这里保留旧字段判断作为兜底。
-- ★ 起床战争：respawnAt 是死亡当帧发的，拆床之后照样到点复活 ——
-- "这次机会"必须用掉，之后再死 MarkDead 才会给出 respawnAt = 0（真正死亡）。
-- ★★ 但"床先被拆、之后才倒地"的那次倒计时是**错发**的（床已拆就不该发），
-- 必须先按共同帧号作废掉再谈复活：作废不只是"别起身"，
-- 还要把 respawnAt 清成 0 —— 观战 HUD 与胜负判定（BW.Evaluate 的 pending）
-- 读的都是它，清掉之后对方全队立刻满足"全灭 + 无有效机会 + 床已拆"，
-- 下一次胜负检查就结算。反过来"人先倒地、床才被拆"（拆床帧 > 倒地帧）
-- 一律不动，他照常到点复活。
                    if v.respawnAt > 0
                        and __MCF_SCOPE.V.RespawnChanceRevoked(rec, v) == true then
                        v.respawnAt = 0
                        v.respawnPausedAt = 0
                        __MCF_SCOPE.SubLogFile("respawn revoked (bed destroyed before death) pid="
                            .. tostring(rec.id) .. " deathFrame=" .. tostring(v.deathFrame)
                            .. " bedFrame=" .. tostring(__MCF_SCOPE.V.BedDownFrameFor(rec))
                            .. " frame=" .. tostring(frame))
                    end
                    if s.autoRevive == true and data.mcfNoRespawn ~= true
                        and v.respawnAt > 0 and frame >= v.respawnAt then
                        __MCF_SCOPE.Revive(rec, v, frame)
                    end
                end
            elseif offline == true then
                if frame >= v.drainAt then v.drainAt = frame + s.hungerDrainFrames end
                if frame >= v.regenAt then v.regenAt = frame + s.regenFrames end
                if frame >= v.starveAt then v.starveAt = frame + s.starveFrames end
            else
-- 2) 掉饱食度 / 饱和度（原版：先耗饱和度）
                -- [Codex 2026-11-20] Exhaustion comes from actions, not idle time.
-- 2b) 起床战争：锁定饱食度满格（需求）
-- 饱食度恒为满（hungerMax=20）；饱和度不锁定 —— 耗竭照常先吃饱和度，
-- 吃光后也扣不到饱食度（这里立刻拉回满格）。复活半饱同样被拉回。
-- 放在回血判定之前：床战局饱食度恒 >= regenHungerMin，自然回血常开
-- （饱和度>0 快速回血，耗尽后慢速回血），与床战常规一致。
                if BedwarsActive() then
                    v.hunger = s.hungerMax
                end
-- 3) 自然回血（照原版 1.9+）
-- [Codex 2026-11-20] 九格饱食且有饱和度时快速回血。
                local canRegen = v.hunger >= s.regenHungerMin and v.hp < v.hpMax
                -- [Codex 2026-11-20] Respect the configured nine-drumstick threshold.
                local fastRegen = canRegen and (tonumber(v.saturation) or 0) > 0
                local interval = fastRegen and s.regenFastFrames or s.regenFrames
                if canRegen then
                    local pauseUntil = tonumber(v.regenPauseUntil) or 0
                    if frame < pauseUntil then
-- 刚挨过打：至少等到这次停顿结束（战斗外才回血）
                        if v.regenAt < pauseUntil then v.regenAt = pauseUntil end
                    elseif v.regenAt <= 0 or v.regenAt > frame + interval then
-- 慢速切快速时把下一次回血提前到快环节拍
                        v.regenAt = frame + interval
                    end
                    if frame >= v.regenAt then
                        v.regenAt = frame + interval
                        v.hp = math.min(v.hpMax, v.hp + s.regenAmount)
                        __MCF_SCOPE.AddExhaustion(v, s.regenExhaustion, s)
                    end
                elseif frame >= v.regenAt then
-- 不满足回血条件也把节拍推走，避免一进门前积压一大堆立刻结算
                    v.regenAt = frame + s.regenFrames
                end
-- 4) 饿到 0 开始掉血
                -- [Codex 2026-11-20] Start a fresh four-second starvation interval on entering hunger zero.
                if v.hunger <= 0 and v.hp > 0 then
                    if v.mcfStarving ~= true then
                        v.mcfStarving = true
                        v.starveAt = frame + s.starveFrames
                    end
                    if frame >= v.starveAt then
                        v.starveAt = frame + s.starveFrames
                        v.hp = v.hp - s.starveDamage
                        if v.hp <= 0 then
                            __MCF_SCOPE.MarkDead(rec, v, frame, nil, "starve")
                        end
                    end
                else
                    v.mcfStarving = false
                    v.starveAt = frame + s.starveFrames
                end
            end
        end
    end
end
-- [Codex 2026-11-20] Apply action exhaustion in hundredths through the shared event.
function __MCF_SCOPE.V.OnHungerSprint(params)
    if type(params) ~= "string" then return end
    local id, count = params:match("^(%d+)|(%d+)$")
    count = tonumber(count)
    if id == nil or count == nil or count < 1 or count > 1000 then return end
    local rec = __MCF_SCOPE.P.RawRecord(tonumber(id))
    if not rec then return end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if v and not v.dead then
        __MCF_SCOPE.AddExhaustion(v, count / 100, __MCF_SCOPE.V.settings)
    end
end
-- 爆炸弹种的击退倍率（需求：火焰弹"冲击力度增加 1.3 倍"；风弹 = 火焰弹 ×1.5 ≈ 2.0）。
-- 数值来源 = config/explosion.lua 的 FireCharge / WindCharge / TNT 段的 KnockbackScale。
-- ★ 为什么在这里（接收端）读：命中包由权威端广播给所有实例，每个实例都在
-- V.OnHit 里现读**同一份** config（联机时是同一个模组文件）+ 同一个弹种，
-- 所以倍率各端恒等，不会像"权威端替所有人算"那样出现分歧。
-- ★ 只作用于击退速度链（kbSpeed），不碰伤害、不碰抬升量。
-- 键没写 / 值非法 = 1.0，与改动前的行为完全一致。
local function ExplosionKbScale(kind)
    if type(MCFExplosion) ~= "table" or type(MCFExplosion.config) ~= "table" then
        return 1.0
    end
    local params = MCFExplosion.config[kind == "fire_charge" and "FireCharge"
        or kind == "wind_charge" and "WindCharge"
        or kind == "creeper" and "Creeper" or "TNT"]
    if type(params) ~= "table" then return 1.0 end
    local n = tonumber(params.KnockbackScale)
    if n == nil or n ~= n or n < 0 then return 1.0 end
-- ★ 需求:非起床战争模式下火焰弹 / 风弹的冲击减半(TNT 不动)。
-- 模式是共享状态(data.mcfMode),各端在同一帧读到同一结论,不会分叉。
    if (kind == "fire_charge" or kind == "wind_charge")
        and (type(data) == "table" and tostring(data.mcfMode) or "") ~= "bedwars" then
        n = n / 2
    end
    if n > 10 then n = 10 end
    return n
end
-- 玩家发起的攻击来源：近战 / 横扫 / 长矛（都走 melee 或 sweep）与箭矢（arrow）。
-- R4 只削这些来源的击退；爆炸、击退棒（knockback）与环境来源不在此表。
local PLAYER_ATTACK_SOURCES = {
    melee = true,
    sweep = true,
    arrow = true,
-- 重锤破甲：仍是玩家攻击，击退走玩家倍率；破甲本身由 ARMOR_BYPASS_SOURCES 处理。
    breach = true,
}
-- 同步消息：挨打 / 吃东西
-- 参数串格式（和别的模组一致，全部是纯 ASCII 数字）：
-- MCF_PlayerVitalsHit "playerId|seq|damage|source|kb"
-- MCF_PlayerVitalsEat "playerId|seq|food|heal|sat"
-- kb 两种口径：整数（±1 水平方向）或 "x:y" 小数向量（360° 径向，爆炸系统）。
-- 序号幂等：网络重发 / 双击 / 迟到重放都只会生效一次。
function __MCF_SCOPE.V.OnHit(params, frame, hitAttacker, hitMobDef, hitWeapon)  -- hitAttacker / hitMobDef / hitWeapon（可选）：攻击者编号、生物图鉴 id 与致命武器标识，供死亡播报读
    if type(params) ~= "string" then return end
-- 5 段（新）：playerId|seq|damage|source|kb；4 段（旧）：没有 kb
    local pid, seq, dmg, source, kb =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if pid == nil then
        pid, seq, dmg, source = params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    end
-- ★ 火焰弹命中带的是来源变体 "explosion_fire"（scripts/explosion.lua 发出）：
-- 这里先拆出弹种，再把 source **归一成** "explosion" —— 下面的盾牌格挡 /
-- 免护甲来源表 / 抗性 / 保护附魔 / 死亡提示全部继续走原来的分支，
-- 整个变体只影响一处：爆炸击退的弹种倍率（kbScaleKind）。
-- 风弹同理："explosion_wind" → 弹种 "wind_charge"（击退 ×2.0）。
    local kbScaleKind = nil
    if source == "explosion_fire" then
        source = "explosion"
        kbScaleKind = "fire_charge"
    elseif source == "explosion_wind" then
        source = "explosion"
        kbScaleKind = "wind_charge"
    elseif source == "explosion_creeper" then
-- 苦力怕自爆：同一个爆炸管线，只换击退倍率（用户反馈"冲击力太强"）
        source = "explosion"
        kbScaleKind = "creeper"
    end
-- 击退附魔：来源归一成 melee，等级留给下面的玩家击退段放大
    local kbEnchantLv = 0
    local kbLvText = type(source) == "string" and source:match("^melee_kb(%d+)$") or nil
    if kbLvText ~= nil then
        source = "melee"
        kbEnchantLv = math.max(0, math.min(2, math.floor(tonumber(kbLvText) or 0)))
    end
-- 弓的冲击（punch）附魔：来源写进 arrow_punchN，接收端拆成 arrow + 击退等级，
-- 和近战击退附魔共用同一条玩家击退倍率链。
    local punchLvText = type(source) == "string" and source:match("^arrow_punch(%d+)$") or nil
    if punchLvText ~= nil then
        source = "arrow"
        kbEnchantLv = math.max(kbEnchantLv,
            math.min(2, math.floor(tonumber(punchLvText) or 0)))
    end
-- 弩箭来源 crossbow_arrow 归一成 arrow 走护盾/伤害结算，仅保留 hitWeapon 区分播报文案
    if source == "crossbow_arrow" then
        source = "arrow"
        if hitWeapon == nil then hitWeapon = "crossbow" end
    end
    pid = tonumber(pid)
    seq = tonumber(seq)
    dmg = tonumber(dmg)
    if pid == nil or seq == nil or dmg == nil then return end
    if seq < 1 or seq > 16000000 then return end
    if dmg < 0 or dmg > 1000 then return end
    local rec = __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" then
        __MCF_SCOPE.SubLogFile("hit drop norecord pid=" .. tostring(pid))
        return
    end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if seq <= v.hitSeq then
        __MCF_SCOPE.SubLogFile("hit drop stale pid=" .. tostring(pid) ..
            " seq=" .. tostring(seq) .. " have=" .. tostring(v.hitSeq))
        return
    end
    v.hitSeq = seq
-- 抗火（附魔金苹果）：火 / 岩浆来源整段免伤，仍消耗命中序号防重放
    if (source == "fire" or source == "lava") and __MCF_SCOPE.V.IsFireImmune(pid) == true then
        __MCF_SCOPE.SubLogFile("hit fire-immune pid=" .. tostring(pid)
            .. " src=" .. tostring(source) .. " frame=" .. tostring(frame))
        return
    end
-- 护甲减免在应用端算：所有端读的是同一份 worn，结果一致。
    local s = __MCF_SCOPE.V.settings
    local real
-- 盾牌格挡
    local blockedAll = false
    local rawDmg = dmg -- 原始伤害（格挡/护甲之前的请求值，仅用于明细核对）
    if type(__MCF_SCOPE.V.BlockDamage) == "function" then
        local okB, scaled, all = MCF_Invoke(__MCF_SCOPE.V.BlockDamage, pid, dmg, source)
        if okB and tonumber(scaled) ~= nil then
            local n = tonumber(scaled)
            if n < 0 then n = 0 end
            if n < dmg then
                dmg = n
                blockedAll = (all == true)
            end
        end
    end
-- 明细用（lastHitInfo）：护甲 / 韧性 / 抗性 / EPF 的实际参与值
    local armor, toughness, resistLvl, protEPF = 0, 0, 0, 0
    local bypass = (source == "fall" and s.fallDamageIgnoreArmor == true)
        or (__MCF_SCOPE.V.ARMOR_BYPASS_SOURCES[source] == true)
    if not bypass then
        armor = __MCF_SCOPE.V.Armor(pid)
        toughness = __MCF_SCOPE.V.Toughness(pid)
    end
    if type(__MCF_SCOPE.V.GetResistanceLevel) == "function" then
        resistLvl = math.max(0, math.floor(tonumber(__MCF_SCOPE.V.GetResistanceLevel(pid, source)) or 0))
    end
    if type(__MCF_SCOPE.V.GetProtectionEPF) == "function" then
        protEPF = math.max(0, math.floor(tonumber(__MCF_SCOPE.V.GetProtectionEPF(pid, source)) or 0))
    end
    local final, detail = __MCF_SCOPE.V.VanillaDamage(dmg, armor, toughness, protEPF, resistLvl, bypass)
-- 血月团队伤害抗性与爆炸抗性：与护甲/抗性药水叠乘，爆炸来源再叠一层爆炸抗性
    local bmResState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
    local bmResBuffs = (type(bmResState) == "table" and type(bmResState.bloodmoonBuffs) == "table") and bmResState.bloodmoonBuffs or nil
    if bmResBuffs ~= nil and source ~= "rod" then
        local bmDr = math.min(0.75, math.max(0, tonumber(bmResBuffs.damage_resist) or 0))
        if source == "explosion" then
            local bmBr = math.min(0.85, math.max(0, tonumber(bmResBuffs.blast_resist) or 0))
            bmDr = 1 - (1 - bmDr) * (1 - bmBr)
        end
        final = final * (1 - math.min(0.85, bmDr))
    end
-- 取整保持"至少 1 点"：模组血量是整数，原版可以为小数（唯一刻意偏差）
-- ★ 例外：钓鱼竿拉拽（source = "rod"）原版口径是 0 伤害纯位移，
-- 保持 0 不抬高（击退块的下面对 rod 来源单独放行，见 hasKb 门）。
    real = math.floor(final + 0.5)
    if real < 1 then real = blockedAll and 0 or (source == "rod" and 0 or 1) end
-- ★ 伤害调试：每次命中结算落盘，含摔落 / 岩浆 / 虚空等环境伤害
-- （MCF_KB_DEBUG 见 config/explosion.lua）。real 此处尚未扣吸收（金心）。
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:Combat] HIT pid=%d src=%s raw=%d shielded=%d real=%d bypass=%s hpB=%d frame=%s",
            tonumber(pid) or 0, tostring(source), math.floor(rawDmg + 0.5),
            tonumber(dmg) or 0, tonumber(real) or 0, tostring(bypass == true),
            math.floor(tonumber(v.hp) or 0), tostring(frame)))
    end
-- 耐久结算（原版口径）：盾牌格挡扣盾（伤害 > 3 时 扣 floor(伤害)+1），
-- 非绕过来源按每件 max(1, floor(伤害/4)) 扣护具 —— 都直接改共享记录，
-- 各端读同一份 worn / slots，结论一致；伤害为 0（完全格挡 / 拉拽）不扣护具。
    local shieldDmg = rawDmg - dmg  -- 盾牌实际吃下的伤害（> 0 = 盾牌参与了格挡）
    if shieldDmg > 0 and rawDmg > 3 then
        local shieldSlot = __MCF_SCOPE.P.HeldSlotOf(pid)
        local shieldEntry = (shieldSlot ~= nil) and __MCF_SCOPE.P.Slot(pid, shieldSlot) or nil
        if shieldSlot ~= nil and type(shieldEntry) == "table"
            and __MCF_SCOPE.P.WeaponKindOf(shieldEntry.item) == "shield" then
            mcf_players_shared_damage_item(pid, shieldSlot, shieldEntry.item, nil,
                math.floor(rawDmg) + 1)
        end
    end
    if not bypass and dmg > 0 then
        local armorCost = math.floor(dmg / 4)  -- 每 4 点吸收伤害扣 1 点耐久
        if armorCost < 1 then armorCost = 1 end
        local worn = __MCF_SCOPE.P.Worn(pid)
        for i = 1, 4 do
            local armorSlotName = __MCF_SCOPE.P.ARMOR_SLOT_ORDER[i]
            if type(worn[armorSlotName]) == "string" and worn[armorSlotName] ~= "" then
                mcf_players_shared_damage_worn(pid, armorSlotName, armorCost)
            end
        end
    end
-- 伤害吸收（金心）：先扣吸收值，剩余伤害才进 hp（原版顺序）
    local absorbed = 0
    local absorbLeft = tonumber(v.absorbHp) or 0
    if absorbLeft > 0 and real > 0 then
        absorbed = math.min(real, absorbLeft)
        v.absorbHp = absorbLeft - absorbed
        real = real - absorbed
        __MCF_SCOPE.SubLogFile(string.format(
            "absorb hit pid=%s dmg=%d absorbed=%d left=%d",
            tostring(pid), tonumber(dmg) or 0, absorbed, v.absorbHp))
-- ★ 金心全部打光 = 伤害吸收提前结束（用户需求：额外金心血量消耗完成后
--   BUFF 自动销毁）。不能只等 absorbUntil 到期：时长是 2 分钟，金心可能
--   十几秒就被打空，剩下的时间会挂着一个"没有金心"的吸收图标。
--   这里把三件套一起清零：hud 状态条（absorbHp/absorbMax）与 BUFF 列表
--   的剩余时长（absorbUntil）同时消失，之后再吃金苹果会重新上满。
        if (tonumber(v.absorbHp) or 0) <= 0 then
            v.absorbHp = 0
            v.absorbMax = 0
            v.absorbUntil = 0
            __MCF_SCOPE.SubLogFile("absorb depleted pid=" .. tostring(pid)
                .. " frame=" .. tostring(frame))
        end
    end
    local lost = 0
-- 本次击退实际使用的玩家攻击倍率（nil / 1 = 未削；爆炸 / 击退棒 / 环境来源也是 1）
    local kbPlayerScale = nil
    -- 虚空致死（起床战争触底 / vitals CheckVoid，来源 "void"）不触发不死图腾
    if real > 0 then
        lost = __MCF_SCOPE.V.ApplyDamage(pid, real, frame, source == "void",
            source, hitAttacker, hitMobDef, hitWeapon)
    end
    if absorbed > 0 then
-- 吸收吃满整下伤害也算"挨打了"：击退与特效照常，但 hp 没掉
        __MCF_SCOPE.V.lastHitFrame = tonumber(frame) or 0
        __MCF_SCOPE.V.lastHitSource = source
    end
    if lost <= 0 and not blockedAll and absorbed <= 0 then
        __MCF_SCOPE.SubLogFile("hit drop nodmg pid=" .. tostring(pid) ..
            " real=" .. tostring(real) .. " dead=" .. tostring(v.dead) ..
            " hp=" .. tostring(v.hp))
    end
-- ★ rod 来源单独放行：钓鱼竿拉拽伤害恒 0（real = 0 → lost = 0），
-- 但拉拽本身就是它唯一的结算内容，必须照常进击退块。
    if lost > 0 or absorbed > 0 or source == "rod" then
        __MCF_SCOPE.V.lastHitFrame = tonumber(frame) or 0
        __MCF_SCOPE.V.lastHitSource = source
-- （360° 径向，爆炸系统专用；x 水平、y 上正，长度 ≤ 1）。
        local kx, ky = nil, nil
        if type(kb) == "string" then
            local sx, sy = kb:match("^(.-):(.-)$")
            if sx ~= nil and sx ~= "" and sy ~= nil and sy ~= "" then
                local nx, ny = tonumber(sx), tonumber(sy)
                if nx ~= nil and ny ~= nil and nx == nx and ny == ny then
                    kx, ky = nx, ny
                end
            end
        end
        local hasKb
        if kx ~= nil then
            hasKb = (kx ~= 0 or ky ~= 0)
        else
            hasKb = (tonumber(kb) or 0) ~= 0
        end
-- ★ 击退调试：命中结算落盘（含击退参数；所有来源都记，MCF_KB_DEBUG 见 config/explosion.lua）。
-- hpA = 扣血后的血量；real 此处已扣过吸收（金心），与 [MCF:Combat] HIT 行的 real 口径不同。
        if MCF_KB_DEBUG == true then
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF:KB] OnHit pid=%d src=%s kind=%s dmg=%d real=%d lost=%d kbRaw=%s kx=%s ky=%s hasKb=%s hpA=%d",
                    tonumber(pid) or 0, tostring(source), tostring(kbScaleKind or "-"),
                    tonumber(dmg) or 0,
                    tonumber(real) or 0, tonumber(lost) or 0, tostring(kb),
                    tostring(kx), tostring(ky), tostring(hasKb),
                    math.floor(tonumber(v.hp) or 0)))
            end
        end
        if hasKb then
-- 爆炸击退增强（原口径下爆炸比近战一半还弱）：
-- 整条速度链一起乘倍率 (base + perDmg × dmg) × knockbackScaleExplosion，
-- 抬升 = knockbackLift + knockbackExplosionLift + liftPerDamage × dmg
-- （随爆炸强度一起长：TNT 爆心 ~9.4 格，与水平位移 ~11 格同量级；
-- 固定 1.85 格的年代，径向口径下 TNT 扔脚底只跳一小下，"弹不起来"）。
-- 360° 径向口径（此前冲击方向只有左右）：抬升量在 Control.ApplyKnockback
-- 里按方向向量的 y 分量缩放 —— 脚下爆炸向上弹、斜向爆炸斜着飞、爆心在头顶
-- 往下砸。TNT 爆心 78 格/秒（位移 ~11 格）；火焰弹 ×1.3 之后
-- (6 + 0.45×6) × 4.0 × 1.3 ≈ 45 格/秒（位移 ~6.5 格，改前是 ~31 / ~4.5 格），
-- 近战只有 ~9 格/秒 —— 爆炸远超近战。V.OnHit 在所有端的同一共享事件里跑，
-- 纯确定性算术，各端不分叉。
            local kbDmg, kbLift, kbSpeed = dmg, nil, nil
-- 击退棒专用阻尼（nil = 用全局 knockbackDamping）
            local kbDamping = nil
            if source == "knockback" then
-- 击退棒：速度按"推开多少格"反推（≈ 位移 × 阻尼），与伤害无关。
-- 只有 config/vitals.lua 的 knockbackStick 一份参数，各端读的是同一份配置。
                local kcfg = s.knockbackStick
                if type(kcfg) ~= "table" then kcfg = {} end
                kbSpeed = tonumber(kcfg.speedCells) or 21
                kbLift = tonumber(kcfg.liftCells) or 0.4
                kbDamping = tonumber(kcfg.knockbackDamping) or 7
-- ★ 位移硬上限（用户需求：「击退棒最多只能击退三格」）。
-- Control.Step 里位移 = 初速度 × ∫e^(-阻尼t)dt = speedCells / knockbackDamping，
-- 所以把速度夹到 maxCells × 阻尼就能保证距离不超过 maxCells。
-- 放在接收端做（而不是只改配置）：配置被调大、或某件物品写了更大的
-- knockbackCells，都越不过这条上限。0 = 不限制。
                local maxCells = tonumber(kcfg.maxCells) or 0
                if maxCells > 0 and kbDamping > 0 then
                    local speedCap = maxCells * kbDamping
                    if kbSpeed > speedCap then kbSpeed = speedCap end
                end
            elseif source == "explosion" then
-- 弹种倍率（火焰弹 ×1.3）：叠在爆炸总倍率上，只放大速度、不改方向与抬升。
                local kbScale = tonumber(s.knockbackScaleExplosion) or 4.0
                if kbScaleKind ~= nil then
                    kbScale = kbScale * ExplosionKbScale(kbScaleKind)
                end
                kbSpeed = ((tonumber(s.knockbackSpeed) or 0)
                    + (tonumber(s.knockbackPerDamage) or 0) * dmg)
                    * kbScale
                kbLift = (tonumber(s.knockbackLift) or 0)
                    + (tonumber(s.knockbackExplosionLift) or 0)
                    + (tonumber(s.knockbackExplosionLiftPerDamage) or 0) * dmg
-- 向上额外加成（约 2 倍向上的力）：方向朝上时抬升再乘倍数 ——
-- 脚下 / 斜下方的爆炸弹得更高；爆心在头顶的往下砸不加成。
-- 旧向量口径（kx == nil，整数 ±1）不在此列，近战 / 弓的抬升不受影响。
                if kx ~= nil and ky > 0 then
                    kbLift = kbLift * (tonumber(s.knockbackExplosionUpScale) or 2.0)
                end
            elseif PLAYER_ATTACK_SOURCES[source] == true then
-- 玩家攻击（近战 / 横扫 / 长矛 / 箭矢）：整条击退初速度链乘倍率
-- speed = (knockbackSpeed + knockbackPerDamage × 伤害) × knockbackPlayerScale
                local scale = tonumber(s.knockbackPlayerScale) or 0.6
                kbPlayerScale = scale
                kbSpeed = ((tonumber(s.knockbackSpeed) or 0)
                    + (tonumber(s.knockbackPerDamage) or 0) * dmg) * scale
-- 击退附魔：I / II 再乘 1.45 / 1.90
                if kbEnchantLv > 0 then
                    kbSpeed = kbSpeed * (1 + 0.45 * kbEnchantLv)
                end
            elseif source == "rod" then
-- 钓鱼竿拉拽（scripts/fishing_rod.lua 发出）：拉拽包的方向已按"力分配"编码
-- （|kx| = 水平份额 1-upShare，ky = 竖直份额 upShare，长度恒 ≤ 1 不被归一化）。
-- 总位移 rodPullDistance（格）按份额拆进两个通道，保证各端同算：
-- · 竖直位移 = ky × kbLift → kbLift = D；
-- · 水平位移 = kx × kbSpeed / damping → kbSpeed = damping × D。
-- 例：D = 2.5、upShare = 0.8 → 抬 2.0 格、朝施法者拉 0.5 格（80% 向上）。
                local power = tonumber(s.rodPullDistance) or 2.5
                kbSpeed = (tonumber(s.knockbackDamping) or 7) * power
                kbLift = power
            end
-- 血月抗击退：缩减击退初速度与抬升（钓鱼竿拉拽不减免）
            local bmKbState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
            local bmKbBuffs = (type(bmKbState) == "table" and type(bmKbState.bloodmoonBuffs) == "table") and bmKbState.bloodmoonBuffs or nil
            local bmKbRes = bmKbBuffs and math.min(0.85, math.max(0, tonumber(bmKbBuffs.kb_resist) or 0)) or 0
            if bmKbRes > 0 and source ~= "rod" then
                if type(kbSpeed) == "number" then kbSpeed = kbSpeed * (1 - bmKbRes) end
                if type(kbLift) == "number" then kbLift = kbLift * (1 - bmKbRes) end
            end
            local dir = (kx ~= nil) and { x = kx, y = ky } or (tonumber(kb) or 0)
-- ★ 击退调试：应用参数落盘
            if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
                local dirText
                if type(dir) == "table" then
                    dirText = string.format("vec(%.3f,%.3f)", tonumber(dir.x) or 0, tonumber(dir.y) or 0)
                else
                    dirText = "num(" .. tostring(dir) .. ")"
                end
                MCF_Invoke(LogToFile, string.format(
                    "[MCF:KB] APPLY pid=%d dir=%s dmg=%s liftOv=%s speedOv=%s playerScale=%s",
                    tonumber(pid) or 0, dirText, tostring(kbDmg),
                    tostring(kbLift), tostring(kbSpeed), tostring(kbPlayerScale)))
            end
            MCF_Invoke(__MCF_SCOPE.V.ApplyKnockback, pid, dir, kbDmg, frame, kbLift, kbSpeed, kbDamping)
        end
-- 受伤音效：只有真掉血才发（掉 0 伤害不响）
        if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
            and type(MCFPlayers.SoundEvents.Fx) == "function" then
            MCF_Invoke(MCFPlayers.SoundEvents.Fx, "hurt", pid,
                { source = source, damage = lost }, frame)
        end
-- 受伤粒子（damage.png 红色块）：命中结算每个端都会走到这里，
-- 各自在本地目标胸口生成一次，不需要再广播
        MCF_Invoke(__MCF_SCOPE.V.PlayHurtFx, pid, frame, lost)
    end
-- 最近一次伤害明细（调试/核对数值用；不参与任何判定）
    __MCF_SCOPE.V.lastHitInfo = {
        pid = pid,
        raw = math.floor(rawDmg + 0.5),
        blocked = blockedAll and 1 or 0,
        armor = armor,
        toughness = toughness,
        resist = resistLvl,
        epf = protEPF,
        armorCut = detail and math.floor(detail.armorCut * 100 + 0.5) or 0,
        real = real,
        lost = lost,
-- 这次击退实际使用的玩家攻击倍率（1 = 未削；爆炸 / 击退棒 / 环境来源也是 1）
        kbPlayerScale = kbPlayerScale or 1,
    }
end
function __MCF_SCOPE.V.OnEat(params)
    if type(params) ~= "string" then return end
-- 5 段（新）：playerId|seq|food|heal|saturation；4 段（旧）：没有饱和度
    local pid, seq, food, heal, sat =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if pid == nil then
        pid, seq, food, heal = params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    end
    pid = tonumber(pid)
    seq = tonumber(seq)
    food = tonumber(food)
    heal = tonumber(heal)
    sat = tonumber(sat)
    if pid == nil or seq == nil or food == nil then return end
    if seq < 1 or seq > 16000000 then return end
    if food < 0 or food > 1000 then return end
    if heal == nil or heal < 0 or heal > 1000 then heal = 0 end
-- 旧消息没有饱和度：按原版的大致比例（1 点食物 ≈ 1.2 点饱和度）补
    if sat == nil or sat < 0 or sat > 1000 then sat = food * 1.2 end
    local rec = __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" then return end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if seq <= v.eatSeq then return end
    v.eatSeq = seq
    v.hunger = math.min(v.hungerMax, v.hunger + math.floor(food))
    v.saturation = math.min(__MCF_SCOPE.V.settings.saturationMax,
        (tonumber(v.saturation) or 0) + sat)
    if heal > 0 then __MCF_SCOPE.V.ApplyHeal(pid, math.floor(heal)) end
end
-- 本机：挨打请求 / 吃东西 / 摔伤 / 近战
__MCF_SCOPE.Local = {
-- 近战冷却到期帧
    attackCoolUntil = 0,
-- 上一刀落在哪一帧（nil = 换手/还没出过刀）
    lastAttackFrame = nil,
-- 上一次明确指过的瞄准侧（±1，nil = 还没指过）：鼠标压在人物身上时用它顶方向
    aimSide = nil,
-- 蓄力起点帧：上一刀之后、或换手之后；蓄力条从这里开始长
    chargeBaseFrame = nil,
-- 上一帧手里拿的物品名（"" = 空手），用于识别换手
    lastHeldItem = nil,
-- 摔伤跟踪：上一帧跟踪的是哪个人物（playerId）；换人时重建基准
    fallActor = nil,
-- 摔伤跟踪：上一帧是否在空中（true = 已离地、还没结算）
    fallActive = false,
-- 摔伤跟踪：起跳点，最后一次站在地面上时的脚底世界坐标 y（世界单位）
    fallTakeoffY = nil,
-- 摔伤跟踪：上一帧脚底的世界坐标 y（用来识别复活 / 传送这类瞬移）
    fallLastY = nil,
}
-- 清空本机的摔伤跟踪状态。
function __MCF_SCOPE.V.ResetFall()
    __MCF_SCOPE.Local.fallActor = nil
    __MCF_SCOPE.Local.fallActive = false
    __MCF_SCOPE.Local.fallTakeoffY = nil
    __MCF_SCOPE.Local.fallLastY = nil
end
function __MCF_SCOPE.V.LocalReset()
    __MCF_SCOPE.Local.attackCoolUntil = 0
-- 换局 / 复活：蓄力与换手缓存一起清掉，否则会拿上一局的帧号算蓄力
    __MCF_SCOPE.Local.lastAttackFrame = nil
    __MCF_SCOPE.Local.chargeBaseFrame = nil
    __MCF_SCOPE.Local.lastHeldItem = nil
    __MCF_SCOPE.Local.attackCharge = 0
-- 瞄准侧也一起清：换人 / 换图后不该继承上一局的朝向记忆
    __MCF_SCOPE.Local.aimSide = nil
    __MCF_SCOPE.V.ResetFall()
end
function __MCF_SCOPE.SendHit(pid, damage, source, frame, kb, igniteSeconds, mobDef)  -- 所有伤害请求带上共同可校验的攻击者身份
    if MCFNet == nil or type(MCFNet.SendHit) ~= "function" then return false end
    return MCFNet.SendHit(pid, damage, source, frame, kb, igniteSeconds, mobDef)
end
__MCF_SCOPE.V.SendHit = __MCF_SCOPE.SendHit
-- 本机主动扣自己的血（调试 / 摔伤 / 环境伤害都走这里）
function __MCF_SCOPE.V.HurtLocal(actor, damage, source, frame, kb, igniteSeconds, mobDef)
    if type(actor) ~= "table" then return false end
    local pid = actor.playerId or actor.id
    if pid == nil then return false end
    return __MCF_SCOPE.SendHit(pid, damage, source, frame, kb, igniteSeconds, mobDef)
end
-- 击退
function __MCF_SCOPE.LocalActorByPid(pid)
    pid = tonumber(pid)
    if pid == nil or MCFActors == nil then return nil end
-- ① 优先：List 只用来枚举 id，取本体走 Get
    if type(MCFActors.List) == "function"
        and type(MCFActors.Get) == "function" then
        local ok, list = MCF_Invoke(MCFActors.List)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local snap = list[i]
                if type(snap) == "table" and tonumber(snap.playerId) == pid then
                    local real = MCFActors.Get(snap.id)
                    if type(real) == "table" then return real end
                end
            end
        end
    end
-- ② 兜底：直接问玩家模块要这个 playerId 的本体
    if MCFPlayers ~= nil and type(MCFPlayers.ActorOf) == "function" then
        local ok2, a = MCF_Invoke(MCFPlayers.ActorOf, pid)
        if ok2 and type(a) == "table" then return a end
    end
    return nil
end
function __MCF_SCOPE.V.ApplyKnockback(pid, dir, damage, frame, liftOverride, speedOverride, dampingOverride)
    local s = __MCF_SCOPE.V.settings
    local base = tonumber(s.knockbackSpeed) or 0
    local perDmg = tonumber(s.knockbackPerDamage) or 0
-- ★ 击退调试：入口 + 失败原因落盘
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:KB] ApplyKB pid=%s dirType=%s dmg=%s frame=%s base=%.2f perDmg=%.2f",
            tostring(pid), type(dir), tostring(damage), tostring(frame), base, perDmg))
    end
    if base <= 0 and perDmg <= 0 then
        if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] ApplyKB FAIL base<=0 and perDmg<=0")
        end
        return false
    end
    local actor = __MCF_SCOPE.LocalActorByPid(tonumber(pid))
    if actor == nil then
        if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] ApplyKB FAIL no actor pid=" .. tostring(pid))
        end
        return false
    end
    local v = __MCF_SCOPE.V.Get(actor)
    if v == nil or v.dead then
        if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] ApplyKB FAIL dead/void pid=" .. tostring(pid))
        end
        return false
    end
    local Control = MCFActors and MCFActors.Control or nil
    if type(Control) ~= "table" or type(Control.ApplyKnockback) ~= "function" then
        if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] ApplyKB FAIL no Control.ApplyKnockback")
        end
        return false
    end
    local speed = base + perDmg * (tonumber(damage) or 0)
    if speedOverride ~= nil and tonumber(speedOverride) ~= nil then
        speed = tonumber(speedOverride)
    end
-- 抬升（格）：默认走 knockbackLift；爆炸来源传 liftOverride 叠加项（见 V.OnHit）
    local lift = tonumber(s.knockbackLift) or 0
    if liftOverride ~= nil and tonumber(liftOverride) ~= nil then
        lift = tonumber(liftOverride)
    end
-- 阻尼：默认走全局 knockbackDamping；击退棒这类"推人"武器可以单独给一份
    local damping = tonumber(s.knockbackDamping) or 7
    if dampingOverride ~= nil and tonumber(dampingOverride) ~= nil then
        damping = math.max(0.5, tonumber(dampingOverride))
    end
    local ok = MCF_Invoke(Control.ApplyKnockback, actor, dir, speed,
        lift, damping)
    if ok then
        __MCF_SCOPE.V.lastKnockback = { pid = tonumber(pid), dir = dir, speed = speed }
    end
    return ok
end
-- 掉出地图
-- 脚底低于地图底边 voidMarginCells 格 = 直接死亡。
function __MCF_SCOPE.V.CheckVoid(actor)
    local s = __MCF_SCOPE.V.settings
    local margin = tonumber(s.voidMarginCells) or 0
    if margin <= 0 then return false end
    local Control = MCFActors and MCFActors.Control or nil
    local grid = Control and Control.Grid or nil
    if type(grid) ~= "table" then return false end
    local y = tonumber(actor and actor.y)
    local cell = tonumber(grid.cellSize)
    local rows = tonumber(grid.rows)
    local originY = tonumber(grid.originY)
    if y == nil or cell == nil or rows == nil or originY == nil or cell <= 0 then
        return false
    end
    local up = tonumber(Control.UpSign) or 1
    if up >= 0 then up = 1 else up = -1 end
-- 世界纵轴可能是反的：bottom 永远是"掉下去"的那一侧
    local bottom = (up >= 0) and originY or (originY + rows * cell)
    local below = (bottom - y) * up
    return below > cell * margin
end
-- 方块挤压 / 窒息
function __MCF_SCOPE.V.CheckSqueeze(actor)
    if type(actor) ~= "table" then return false end
    local Control = MCFActors and MCFActors.Control or nil
    local grid = Control and Control.Grid or nil
    if type(grid) ~= "table" then return false end
    if type(Control.SolidCell) ~= "function" then return false end
    local x = tonumber(actor.x)
    local y = tonumber(actor.y)
    local cs = tonumber(grid.cellSize)
    local cols = tonumber(grid.columns)
    local rows = tonumber(grid.rows)
    local ox = tonumber(grid.originX)
    local oy = tonumber(grid.originY)
    if x == nil or y == nil or cs == nil or cs <= 0 then return false end
    if cols == nil or rows == nil or ox == nil or oy == nil then return false end
    local up = tonumber(Control.UpSign) or 1
    if up >= 0 then up = 1 else up = -1 end
    local cfg = (MCFActors and MCFActors.Config) or {}
    local height = tonumber(cfg.bodyHeight) or 1.75
-- 头顶那一格
    local headY = y + up * height * cs * 0.98
    local col = math.floor((x - ox) / cs)
    local row = math.floor((headY - oy) / cs)
    if col < 0 or row < 0 or col >= cols or row >= rows then return false end
    -- [Codex 2026-11-20] Collision solidity is not the same as suffocation.
    local internal = __MCF_SCOPE.P and __MCF_SCOPE.P.Internal
    local call = type(internal) == "table" and internal.CallFramework or nil
    if type(call) == "function" then
        local okName, name = MCF_Invoke(call, "mcf_api_GetBlockAt", col, row)
        if okName and type(name) == "string" and name ~= "" then
            local okCategory, category = MCF_Invoke(call, "mcf_api_GetBlockCategory", name)
            if (okCategory and category == "leaves") or name == "leaves"
                or name:match("_leaves$") or name == "glass" or name == "glass_pane"
                or name:match("_glass$") or name:match("_glass_pane$") then
                return false
            end
        end
    end
-- 半格方块（床）只有下半格是实心：头在床面以上时不算被挤。
-- 新接口没注入（旧 players 模块）就退回整格布尔判定。
    if type(Control.SolidHeightCell) == "function" then
        local okH, gotHeight = MCF_Invoke(Control.SolidHeightCell, col, row)
        if okH then
            local h = tonumber(gotHeight) or 0
            if h <= 0 then return false end
            if h >= 1 then return true end
            local surface = nil
            if type(Blocks) == "table" and type(Blocks.SolidTopY) == "function" then
                surface = Blocks.SolidTopY(row, h, up)
            end
            if surface == nil then return true end
-- 头顶在碰撞体上表面以下（往重力方向）才算挤进方块
            return (surface - headY) * up >= 0
        end
    end
    local ok, solid = MCF_Invoke(Control.SolidCell, col, row)
    if not ok then return false end
    return solid == true
end
-- 挤压结算：每 suffocateFrames 帧掉 suffocateDamage 点，离开方块立刻归零。
