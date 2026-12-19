-- spear：长矛（水平戳刺 / 右键冲锋）—— 只在持有者一端计算命中并广播，避免多端重复结算。
-- 数值全部来自物品定义（config.lua 的 7 种材质）：
-- · 刺击伤害 = 物品 damage，强制满冷却，不暴击、不横扫、最短 2 格；
-- · 冲锋在生效延迟后沿水平前方检测敌对目标，检测到立即突刺一次，
--   **戳中即结束冲锋状态**（需求：不拖进"疲劳 / 脱力"两段）；要再冲一次
--   必须重新按右键。同一目标跨冲锋仍有 0.5 秒命中间隔，避免松手重按重复结算。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
local V = __MCF_SCOPE.V
local P = __MCF_SCOPE.P
-- 本地冲锋状态：只有发起者在推进；字段只增不改，供输入与动画只读
V.spear = V.spear or {}
local S = V.spear
S.owner = nil
S.startFrame = nil
S.stage = 0
S.hitAt = S.hitAt or {}
-- 本次冲锋是否已经突刺 / 突刺帧 / 突刺目标 / 阶段名（动画只读）
-- ★ thrustOwner 与 owner 分开：戳中之后冲锋状态会被**立刻取消**（owner = nil），
--   而那一记突刺动作还要播完，动画层读的就是 thrustOwner + thrustFrame。
S.thrustDone = false
S.thrustFrame = nil
S.thrustOwner = nil
S.hitTarget = nil
S.phase = nil
-- 最近推进帧：识别回放定位 / 重开导致的帧号倒退
S.lastFrame = nil
-- 冲锋参数：击退速度门槛 / 同目标跨冲锋命中间隔（秒）/ 冲锋最长持续（秒）
local CHARGE_KB_SPEED = 5.1
local CHARGE_HIT_INTERVAL = 0.5
local CHARGE_TIMEOUT = 30
-- 水平前方的纵向容差（格）：超出看作不同楼层，不算"水平前方"
local spearHeightTol = 1.0
-- 是否有 MCF 功能面板开着（背包 / 工作台 / 箱子等）：开着时强制收矛
local function AnyPanelOpen()
    local U = (type(MCFPlayers) == "table") and MCFPlayers.UIState or nil
    if type(U) == "table" and type(U.AnyOpen) == "function" then
        local ok, open = MCF_Invoke(U.AnyOpen)
        if ok and open == true then return true end
    end
    if type(MCFPlayers) == "table" then
        if MCFPlayers.UI ~= nil and MCFPlayers.UI.visible == true then return true end
        if MCFPlayers.Workbench ~= nil and MCFPlayers.Workbench.visible == true then return true end
    end
    return false
end
-- 取手持物品名（空串 = 空手）
local function HeldItem(actor)
    if type(MCFActors) ~= "table" or type(MCFActors.HeldItemName) ~= "function" then
        return ""
    end
    local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
    if ok and type(name) == "string" then return name end
    return ""
end
-- 手持的是不是长矛
local function HeldSpear(actor)
    local item = HeldItem(actor)
    if item == "" then return nil end
    if type(P.WeaponKindOf) ~= "function" or P.WeaponKindOf(item) ~= "spear" then
        return nil
    end
    return item
end
-- 长矛音效：统一走人物事件总线（全端都能听到），事件名带 spear_ 前缀。
-- item = 手持物品名，音效端用它选材质组（木矛走 wood，见 config/sound.lua 的 C.Spear）
local function SpearSound(kind, actor, frame, item)
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.SoundEvents) ~= "table"
        or type(MCFPlayers.SoundEvents.Fx) ~= "function" then
        return false
    end
    if type(actor) ~= "table" then return false end
    local pid = actor.playerId or actor.id
    local ok = MCF_Invoke(MCFPlayers.SoundEvents.Fx, "spear_" .. tostring(kind),
        pid, { item = item }, frame)
    return ok == true
end
-- 收集身前的候选目标（与近战同一套敌我 / 视线规则）
-- heightTol 是纵向容差（世界单位），只保留与攻击者同层的目标
local function CollectTargets(actor, ax, ay, face, minReach, reach, unit, heightTol)
    local out = {}
    local list = {}
    if MCFActors ~= nil and type(MCFActors.List) == "function" then
        local ok, got = MCF_Invoke(MCFActors.List)
        if ok and type(got) == "table" then list = got end
    end
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.Targets) == "function" then
        local okR, remotes = MCF_Invoke(MCFPlayers.Remote.Targets)
        if okR and type(remotes) == "table" then
            for i = 1, #remotes do list[#list + 1] = remotes[i] end
        end
    end
    local myTeam = tonumber(actor.teamId)
    if myTeam == nil and type(GetLocalTeamId) == "function" then
        myTeam = tonumber(GetLocalTeamId())
    end
    local selfPid = actor.playerId
    local s = V.settings
    for i = 1, #list do
        local other = list[i]
        if type(other) == "table" then
            local pid = tonumber(other.playerId)
            if pid ~= nil and other.id ~= actor.id
                and (selfPid == nil or pid ~= tonumber(selfPid))
                and V.TargetAlive(pid)
                and (other.isTestDummy == true or s.friendlyFire == true
                    or V.IsHostile(pid, V.TargetTeam(pid, other), myTeam)) then
                local ox, oy = tonumber(other.x), tonumber(other.y)
                if ox ~= nil and oy ~= nil then
                    local dx, dy = ox - ax, oy - ay
                    local dist = math.sqrt(dx * dx + dy * dy)
                    if dist >= minReach and dist <= reach
                        and math.abs(dy) <= heightTol
                        and V.InFront(dx, face, unit) then
                        local blocked = nil
                        if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                            blocked = MCFPlayers.AttackBlocked(ax, ay, ox, oy)
                        end
                        if blocked == nil then
                            out[#out + 1] = { pid = pid, x = ox, y = oy, dist = dist }
                        end
                    end
                end
            end
        end
    end
-- 动物：同一个锥形窗口里一起收（已按身前 / reach / 竖直容差筛过一遍，
-- 这里再叠一层长矛自己的 minReach / heightTol）；调用方按 dist 统一排序。
    if type(MCFMob) == "table" and type(MCFMob.HitCandidates) == "function" then
        local okMob, mobList = MCF_Invoke(MCFMob.HitCandidates, ax, ay, reach, face, unit)
        -- 严格一轮空手而归时补一轮宽松兜底（与近战同口径：忽略维度 / 放宽竖直）
        if okMob and type(mobList) == "table" and #mobList == 0 then
            local okLoose, looseList = MCF_Invoke(MCFMob.HitCandidates, ax, ay, reach, face, unit,
                { loose = true })
            if okLoose and type(looseList) == "table" then mobList = looseList end
        end
        if okMob and type(mobList) == "table" then
            for i = 1, #mobList do
                local c = mobList[i]
                if c.dist >= minReach and math.abs(c.y - ay) <= heightTol then
                    local blocked = nil
                    if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                        blocked = MCFPlayers.AttackBlocked(ax, ay, c.x, c.y)
                    end
                    if blocked == nil then
                        out[#out + 1] = { mob = c.id, x = c.x, y = c.y, dist = c.dist }
                    end
                end
            end
        end
    end
    return out
end
-- 突刺伤害：物品 damage，最低 1 点
local function ThrustDamage(item)
    local damage = 1
    if type(P.WeaponOf) == "function" then
        local got = P.WeaponOf(item)
        if got ~= nil then damage = got end
    end
    if damage < 1 then damage = 1 end
    return damage
end
-- 长矛在 MCF_ENCH.GroupOf 里归 sword 组，附魔台 / 铁砧可以把剑词条打上去；
-- 但刺击走的是本文件自己的伤害链，原来完全没读词条，表现为"锋利 / 击退 /
-- 火焰附加对长矛全无效"。这里与 V.Attack 保持同一口径：
-- 锋利每级 +0.5 取整；击退按等级写进来源；火焰附加每级追加 1 点火焰伤害。
local function EnchThrust(actor, item)
    local damage = ThrustDamage(item)
    local ench = V.HeldEnch(actor)
    local sharpLv = math.floor(tonumber(ench.sharpness) or 0)
    if sharpLv > 0 then damage = damage + math.floor(0.5 * sharpLv + 0.5) end
    local kbLv = math.floor(tonumber(ench.knockback) or 0)
    if kbLv < 0 then kbLv = 0 elseif kbLv > 2 then kbLv = 2 end
    local fireLv = math.floor(tonumber(ench.fire_aspect) or 0)
    if fireLv < 0 then fireLv = 0 elseif fireLv > 2 then fireLv = 2 end
    local source = (kbLv > 0) and ("melee_kb" .. tostring(kbLv)) or "melee"
    return damage, source, fireLv
end
-- 死亡时仍在燃烧的目标也算火属性击杀（掉落轮据此给动物换熟肉）
local function MobBurning(id, frame)
    if type(MCFMob) ~= "table" or type(MCFMob.IsBurning) ~= "function" then return false end
    local okB, b = MCF_Invoke(MCFMob.IsBurning, id, frame)
    return okB and b == true
end
-- 刺击（左键）：沿水平前方戳刺一次，可穿多个目标，强制满冷却，无暴击/横扫
function V.SpearJab(actor, frame, nowSec)
    if type(actor) ~= "table" then return false end
    local item = HeldSpear(actor)
    if item == nil then return false end
    local s = V.settings
    frame = math.floor(tonumber(frame) or 0)
    local cooldownFrames = V.AttackCooldown(actor)
    V.SyncHeld(actor, frame)
    local lastAttack = __MCF_SCOPE.Local.lastAttackFrame
    local origin = lastAttack or __MCF_SCOPE.Local.chargeBaseFrame
    local since = frame - (origin or (frame - cooldownFrames))
-- 刺击必须等冷却走满（原版 100% 充能才能出手）
    if since >= 0 and since < cooldownFrames then return false end
    __MCF_SCOPE.Local.lastAttackFrame = frame
    __MCF_SCOPE.Local.attackCharge = 1
    local now = tonumber(nowSec)
    if now ~= nil then actor:Swing(now, s.attackSwingSeconds) end
    local unit = tonumber(actor.unit) or 128
    local maxReach = P.WeaponReach(item)
    if maxReach == nil then maxReach = s.attackReachCells end
    local minReach = P.WeaponMinReach(item)
    if minReach == nil then minReach = 2.0 end
    local face = V.AimFace(actor)
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return true end
    local cands = CollectTargets(actor, ax, ay, face, minReach * unit, maxReach * unit,
        unit, spearHeightTol * unit)
    local baseDamage, hitSource, fireLv = EnchThrust(actor, item)
    local best = nil
    for i = 1, #cands do
        local c = cands[i]
        local kbDir = ((c.x - ax) >= 0) and 1 or -1
        if c.mob ~= nil then
            V.SendMobHit(c.mob, baseDamage, kbDir, frame, MobBurning(c.mob, frame) or fireLv > 0)
            if fireLv > 0 then V.SendMobHit(c.mob, fireLv, kbDir, frame, true) end
        else
            V.SendHit(c.pid, baseDamage, hitSource, frame, kbDir)
            if fireLv > 0 then V.SendHit(c.pid, fireLv, "fire", frame, kbDir) end
        end
        if best == nil or c.dist < best.dist then best = c end
    end
    -- [Codex 2026-11-20] Only play the thrust effect when a target was hit.
    if best ~= nil then V.PlayCombatFx(actor, "spear_thrust", frame, best) end
    V.lastAttackTarget = best and (best.pid or best.mob) or nil
    V.lastAttackFrame = frame
    if best == nil then
        SpearSound("miss", actor, frame, item)
        __MCF_SCOPE.SubLogFile("spear jab miss reach=" .. tostring(maxReach))
    else
        SpearSound("hit", actor, frame, item)
    end
    return true
end
-- 冲锋开始（右键按下）：重置本次冲锋的突刺门
function V.SpearStart(actor, frame)
    if type(actor) ~= "table" then return false end
    local item = HeldSpear(actor)
    if item == nil then return false end
    if actor.vitalsDown == true then return false end
    if AnyPanelOpen() then return false end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil then return false end
    local f = math.floor(tonumber(frame) or 0)
    if S.owner == pid and S.startFrame ~= nil then return true end
    if S.lastFrame ~= nil and f < S.lastFrame then S.hitAt = {} end
    S.owner = pid
    S.startFrame = f
    S.stage = 1
    S.phase = "delay"
    S.thrustDone = false
-- 新一次冲锋：上一次的突刺播放标记一起作废
-- （不清的话动画层看到旧的 thrustFrame 会在刚起手时重播一记突刺）
    S.thrustFrame = nil
    S.thrustOwner = nil
    S.hitTarget = nil
    S.lastFrame = f
    __MCF_SCOPE.SubLogFile("spear charge start pid=" .. tostring(pid)
        .. " frame=" .. tostring(f))
    SpearSound("use", actor, f, item)
    return true
end
-- 冲锋结束（松开右键 / 换武器 / 倒地 / 面板打开 / 阶段走完 / 超时 / 戳中）
-- 同目标命中间隔 hitAt 保留，避免松手重按后立刻重复结算
-- ★ thrustFrame / thrustOwner **故意不清**：戳中会立刻走到这里，
--   而那一记突刺动作还要在动画层播完（SpearAction 读这两个字段）。
--   它们由下一次 SpearStart 负责清空。
function V.SpearStop(actor)
    if S.owner == nil then return false end
    __MCF_SCOPE.SubLogFile("spear charge stop pid=" .. tostring(S.owner))
    S.owner = nil
    S.startFrame = nil
    S.stage = 0
    S.phase = nil
    S.thrustDone = false
    S.hitTarget = nil
    return true
end
-- 是否在冲锋
function V.IsSpearCharging(actor)
    if S.owner == nil or S.startFrame == nil then return false end
    if type(actor) ~= "table" then return true end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    return pid == nil or pid == S.owner
end
-- 当前冲锋阶段（0 = 未冲锋；1 压制 / 2 疲劳 / 3 脱力）
function V.SpearStage()
    if S.owner == nil then return 0 end
    return math.floor(tonumber(S.stage) or 0)
end
-- 本次冲锋开始帧（动画计时用；没有冲锋返回 nil）
function V.SpearStartFrame()
    if S.owner == nil then return nil end
    return S.startFrame
end
-- 冲锋推进：每物理帧由被操控人物调用；检测到水平前方目标立即突刺一次
function V.SpearStep(actor, frame)
    if type(actor) ~= "table" or S.owner == nil or S.startFrame == nil then return false end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil or pid ~= S.owner then return V.SpearStop(actor) end
    local f = math.floor(tonumber(frame) or 0)
-- 帧号倒退（重开 / 回放定位）：同目标间隔表作废，避免早先的帧号长期卡住命中
    if S.lastFrame ~= nil and f < S.lastFrame then S.hitAt = {} end
    S.lastFrame = f
    local item = HeldSpear(actor)
    if item == nil or actor.vitalsDown == true then return V.SpearStop(actor) end
-- 面板打开：冲锋立刻结束，避免对着界面继续结算伤害
    if AnyPanelOpen() then return V.SpearStop(actor) end
    local prof = P.WeaponSpearProfile(item)
    if type(prof) ~= "table" then return V.SpearStop(actor) end
    local elapsed = (f - (tonumber(S.startFrame) or f)) / __MCF_SCOPE.FPS
    if elapsed < 0 then return V.SpearStop(actor) end
-- 生效延迟内不检测（原版各材质 0.4~0.75 秒）
    local delay = tonumber(prof.delay) or 0.7
    if elapsed < delay then
        S.phase = "delay"
        return true
    end
    local st1 = math.max(0, tonumber(prof.stages[1]) or 5)
    local st2 = math.max(0, tonumber(prof.stages[2]) or 5)
    local st3 = math.max(0, tonumber(prof.stages[3]) or 5)
    local t1 = delay + st1
    local t2 = t1 + st2
    local t3 = t2 + st3
-- 阶段走完或超时：收矛
    if elapsed >= t3 or elapsed >= (delay + CHARGE_TIMEOUT) then
        V.SpearStop(actor)
        return false
    end
    local stage = 1
    if elapsed >= t1 then stage = 2 end
    if elapsed >= t2 then stage = 3 end
    S.stage = stage
    if stage == 1 then
        S.phase = "engaged"
    elseif stage == 2 then
        S.phase = "tired"
    else
        S.phase = "exhausted"
    end
-- 本次冲锋已经突刺过：只推进阶段与退出条件，不再结算
    if S.thrustDone == true then return true end
    local unit = tonumber(actor.unit) or 128
    local maxReach = P.WeaponReach(item)
    if maxReach == nil then maxReach = 4.5 end
-- 冲锋近身也能命中（原版对玩家最低 1 格的一半）
    local minReach = 0.5
    local face = V.AimFace(actor)
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return true end
    local cands = CollectTargets(actor, ax, ay, face, minReach * unit, maxReach * unit,
        unit, spearHeightTol * unit)
    local interval = CHARGE_HIT_INTERVAL * __MCF_SCOPE.FPS
    local best = nil
    for i = 1, #cands do
        local c = cands[i]
        local last = tonumber(S.hitAt[c.pid or c.mob])
        if last == nil or f - last >= interval then
            if best == nil or c.dist < best.dist then best = c end
        end
    end
    if best == nil then return true end
    local damage, hitSource, fireLv = EnchThrust(actor, item)
-- 自身速度够快且仍在前两阶段才附带击退
    local speedX = (tonumber(actor.speedX) or 0) / unit
    local attackToward = math.max(0, speedX * (face or 1))
    local kb = 0
    if attackToward >= CHARGE_KB_SPEED and stage <= 2 then
        kb = ((best.x - ax) >= 0) and 1 or -1
    end
    local hitKey = best.pid or best.mob
    if best.mob ~= nil then
        V.SendMobHit(best.mob, damage, kb, f, MobBurning(best.mob, f) or fireLv > 0)
        if fireLv > 0 then V.SendMobHit(best.mob, fireLv, kb, f, true) end
    else
        V.SendHit(best.pid, damage, hitSource, f, kb)
        if fireLv > 0 then V.SendHit(best.pid, fireLv, "fire", f, kb) end
    end
    S.hitAt[hitKey] = f
    S.thrustDone = true
    S.thrustFrame = f
    S.thrustOwner = S.owner
    S.hitTarget = hitKey
    V.PlayCombatFx(actor, "spear_thrust", f, best)
    SpearSound("attack", actor, f, item)
    V.lastAttackTarget = hitKey
    V.lastAttackFrame = f
    __MCF_SCOPE.SubLogFile(string.format(
        "spear thrust pid=%s dmg=%d stage=%d kb=%d frame=%d",
        tostring(hitKey), damage, stage, kb, f))
-- 需求：戳中之后**立刻结束冲锋状态**（不再往后推进疲劳 / 脱力两段）。
-- 以前这里只是置 thrustDone 然后继续跑：人还锁在冲锋姿势里好几秒，
-- 松开右键才能停下。终止之后要再冲一次得重新按右键（hitAt 的同目标
-- 0.5 秒间隔仍然生效，所以狂点也不会连击同一个目标）。
-- 注意：先写好 thrustFrame/thrustOwner，再调 SpearStop ——
-- SpearStop 不清这两个字段，动画层才播得出这一记突刺。
    V.SpearStop(actor)
    return false
end
V.SpearProfile = P.WeaponSpearProfile
