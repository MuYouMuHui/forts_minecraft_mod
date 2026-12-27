-- combat：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
-- 重锤"重击"的高档下落门槛（格）：下落超过 5 格时击中地面实体播
-- ground_heavy（原版 1.21 口径：attacker.fallDistance > 5.0），否则播 ground。
local MACE_HEAVY_FALL_CELLS = 5.0
-- 重锤重击命中的目标"是否站在地面上"（决定 ground / ground_heavy 还是 air）：
-- 本机目标从 id 拿真实 actor 读 grounded（Actors.List 的快照不带这个字段，
-- 真身才有）；远端目标只有 ghost（Remote.Targets 的快照也不带），按 ghost 的
-- 动画名推断（jump* = 空中，与音效端运动事件同一口径），再退回 ghost 身体的
-- grounded 字段；都拿不到就按地面目标算（宁可播地面音也不漏播空中音）。
local function SmashTargetGrounded(cand)
    if type(cand) ~= "table" then return true end
    if cand.grounded ~= nil then return cand.grounded == true end
-- ① 本机目标：真实 actor 对象（State.byId）有引擎维护的 grounded
    local aid = tonumber(cand.aid)
    if aid ~= nil and type(MCFActors) == "table"
        and type(MCFActors.Get) == "function" then
        local okA, body = MCF_Invoke(MCFActors.Get, aid)
        if okA and type(body) == "table"
            and type(body.grounded) == "boolean" then
            return body.grounded
        end
    end
-- ② 远端目标：ghost 动画名 / 身体字段
    local pid = tonumber(cand.pid)
    if pid == nil or type(MCFPlayers) ~= "table"
        or type(MCFPlayers.Remote) ~= "table"
        or type(MCFPlayers.Remote.ghosts) ~= "table" then
        return true
    end
    local g = MCFPlayers.Remote.ghosts[pid]
    if type(g) ~= "table" then return true end
    local ghostBody = g.actor
    if type(ghostBody) == "table" and type(ghostBody.grounded) == "boolean" then
        return ghostBody.grounded
    end
    local anim = tostring(g.anim or "")
    return anim:find("jump", 1, true) == nil
end
-- 荆棘反弹（原版口径）：被打的人身上护甲有 thorns，就把伤害弹回攻击者。
-- 按最高等级结算：I/II/III => 1/2/3 点。走共同命中通道（SendHit），各端结果一致。
-- ★ 在攻击者这一端触发：只有它知道这一刀命中了谁，也能从共同记录读到对方的护甲词条。
local ARMOR_SLOT_ORDER = { "chest", "legs", "head", "feet" }
function __MCF_SCOPE.V.ThornsBack(attacker, targetPid, frame)
    if type(attacker) ~= "table" or targetPid == nil then return 0 end
    if type(__MCF_SCOPE.P.WornEnch) ~= "function" then return 0 end
    local best = 0
    for i = 1, #ARMOR_SLOT_ORDER do
        local ok, ench = MCF_Invoke(__MCF_SCOPE.P.WornEnch, targetPid, ARMOR_SLOT_ORDER[i])
        if ok and type(ench) == "table" then
            local lv = math.floor(tonumber(ench.thorns) or 0)
            if lv > best then best = lv end
        end
    end
    if best <= 0 then return 0 end
    if best > 3 then best = 3 end
    local dmg = math.max(1, best)
    __MCF_SCOPE.V.HurtLocal(attacker, dmg, "thorns", frame)
    return dmg
end
function __MCF_SCOPE.V.Attack(actor, frame, nowSec, forceSwing)
    if type(actor) ~= "table" then return false end
-- 弓 / 弩 / 长矛：各自的攻击语义完全独立，入口处直接分流
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
        local item = ""
        if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
            local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
            if ok and type(name) == "string" then item = name end
        end
        if item ~= "" then
            local wk = __MCF_SCOPE.P.WeaponKindOf(item)
            if wk == "bow" or wk == "crossbow" then
-- 弓 / 弩左键的语义完全由 06_lifecycle 的拉弓 / 装填分支负责
                return false
            elseif wk == "spear" then
-- 长矛：刺击（强制满冷却、可穿多个目标、最短 2 格）
                if type(__MCF_SCOPE.V.SpearJab) == "function" then
                    return __MCF_SCOPE.V.SpearJab(actor, frame, nowSec)
                end
                return false
            end
        end
    end
    local s = __MCF_SCOPE.V.settings
-- 手持词条只读一次：横扫 / 突进 / 重锤三段都要用，必须放在最早的分支判断之前。
    local heldEnch = __MCF_SCOPE.V.HeldEnch(actor)
    local lungeLv = math.floor(tonumber(heldEnch.lunge) or 0)
    if lungeLv < 0 then lungeLv = 0 elseif lungeLv > 3 then lungeLv = 3 end
--  火焰附加等级：打动物分支在本文件靠前处就分流，必须在这里统一读出来
    local fireEnchLv = math.floor(tonumber(heldEnch.fire_aspect) or 0)
    if fireEnchLv < 0 then fireEnchLv = 0 elseif fireEnchLv > 2 then fireEnchLv = 2 end
    frame = math.floor(tonumber(frame) or 0)
    local tool, tier = __MCF_SCOPE.V.HeldTool(actor)
    local isAxe = (tool == "axe")
    local isSword = __MCF_SCOPE.V.IsSwingWeapon(actor)
    local cooldownFrames = __MCF_SCOPE.V.AttackCooldown(actor)
-- 换手（掏出别的武器 / 空手）→ 蓄力从 0 起：这一刀按很小的蓄力结算
    __MCF_SCOPE.V.SyncHeld(actor, frame)
    local lastAttack = __MCF_SCOPE.Local.lastAttackFrame
    local origin = lastAttack or __MCF_SCOPE.Local.chargeBaseFrame
    local since = frame - (origin or (frame - cooldownFrames))
-- 早刀门：早刀比例由 earlyAttackWindow 决定（0.35 = 冷却走到 35% 就能再出刀）
    local gate = math.floor(cooldownFrames * (tonumber(s.earlyAttackWindow) or 0.35) + 0.5)
    if gate < 1 then gate = 1 end
    local swingFrames = math.floor((tonumber(s.attackSwingSeconds) or 0.40) * __MCF_SCOPE.FPS + 0.5)
    if swingFrames < 1 then swingFrames = 1 end
-- since < 0 = 帧号倒退的重进/回放边界，放行
    if lastAttack ~= nil and since >= 0 and since < gate then return false end
    if lastAttack == nil and since >= 0 and since < swingFrames then return false end
    local charge = since / cooldownFrames
    if charge > 1 then charge = 1 end
    if charge < 0 then charge = 0 end
    __MCF_SCOPE.Local.lastAttackFrame = frame
    __MCF_SCOPE.Local.attackCharge = charge  -- 最近一击的蓄力（调试/HUD 用）
    local dmgMin = math.max(0, math.min(1, tonumber(s.chargeDamageMin) or 0.2))
    local dmgPow = math.max(1, math.min(4, tonumber(s.chargeDamagePower) or 2))
    local scale = dmgMin + (1 - dmgMin) * (charge ^ dmgPow)
    local baseDamage = __MCF_SCOPE.V.HeldDamage(actor)
-- 伤害 <= 0：这一刀连挥击都不会播（点了没反应）。只可能来自物品定义缺 damage
-- 或配置把这件物品的伤害关掉，留一条限频日志，不要安静地什么都不做。
    if baseDamage == nil or baseDamage <= 0 then
        if __MCF_SCOPE.Local.zeroDmgFrame == nil
            or frame - (tonumber(__MCF_SCOPE.Local.zeroDmgFrame) or -9999) >= 40 then
            __MCF_SCOPE.Local.zeroDmgFrame = frame
            local nm = ""
            if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
                local okN, got = MCF_Invoke(MCFActors.HeldItemName, actor)
                if okN and type(got) == "string" then nm = got end
            end
            __MCF_SCOPE.SubLogFile("atk drop: baseDamage<=0 item=" .. tostring(nm))
        end
        return false
    end
-- 重锤重击（原版 1.21 口径）：空中且下落 ≥ 1.5 格时触发 —— 基础伤害 ×2，
-- 超出 1.5 格的部分分档加成（前 3 格 +4/格，再 5 格 +2/格，之后 +1/格）；
-- 命中成功后免本次摔落伤害（V.ResetFall，与珍珠传送同一机制）。
-- 下落数据读 vitals 摔落追踪（03_revive.lua V.TrackFall 维护的 fallTakeoffY）；
-- 攻击只由本机操控角色的输入发起，本地状态可用。口径与 TrackFall 一致：
-- drop = (takeoffY - y) × up / unit。
    local isMace = false
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
        local heldName = ""
        if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
            local okN, nm = MCF_Invoke(MCFActors.HeldItemName, actor)
            if okN and type(nm) == "string" then heldName = nm end
        end
        isMace = (__MCF_SCOPE.P.WeaponKindOf(heldName) == "mace")
    end
    local maceFall = 0   -- 当前下落距离（格）：站地平挥 = 0，三段击中音判定用
    if isMace and actor.grounded ~= true
        and type(__MCF_SCOPE.Local) == "table"
        and __MCF_SCOPE.Local.fallActive == true then
        local takeoffY = tonumber(__MCF_SCOPE.Local.fallTakeoffY)
        local ay0 = tonumber(actor.y)
        if takeoffY ~= nil and ay0 ~= nil then
            local unit0 = tonumber(actor.unit) or 128
            if unit0 <= 0 then unit0 = 128 end
            local ctl = MCFActors and MCFActors.Control or nil
            local up0 = tonumber(ctl and ctl.UpSign) or 1
            if up0 >= 0 then up0 = 1 else up0 = -1 end
            maceFall = (takeoffY - ay0) * up0 / unit0
            if maceFall < 0 then maceFall = 0 end
        end
    end
    local smashOver = maceFall - 1.5  -- 超过 1.5 格重击门槛的下落距离（格）
    local maceSmash = (isMace and smashOver > 0)
-- 重锤词条：密度 / 破甲 / 风爆。只在重锤重击时结算，普通平挥不读。
    local densityLv = math.floor(tonumber(heldEnch.density) or 0)
    if densityLv < 0 then densityLv = 0 elseif densityLv > 5 then densityLv = 5 end
    local breachLv = math.floor(tonumber(heldEnch.breach) or 0)
    if breachLv < 0 then breachLv = 0 elseif breachLv > 4 then breachLv = 4 end
    local windBurstLv = math.floor(tonumber(heldEnch.wind_burst) or 0)
    if windBurstLv < 0 then windBurstLv = 0 elseif windBurstLv > 3 then windBurstLv = 3 end
    local crit = false
    if s.critEnabled == true
        and charge >= (tonumber(s.critMinCharge) or 0.30)
        and actor.grounded == false
        and actor.inWater ~= true then
        crit = true
    end
    local damage = baseDamage * scale
    if maceSmash then
-- 重击不吃蓄力档（原版：重击无视冷却进度）：基础 ×2 + 下落分档加成
        damage = baseDamage * 2
            + 4 * math.min(smashOver, 3)
            + 2 * math.max(0, math.min(smashOver - 3, 5))
            + math.max(0, smashOver - 8)
-- 密度：每级每格下落 +0.5 伤害，最多按 10 格计，避免高空无限放大。
            + densityLv * 0.5 * math.min(maceFall, 10)
    end
-- BUFF 的攻击乘子（力量 / 虚弱）：buffs.lua 可能比本文件晚载入，运行时现查
    if type(MCFActors) == "table" and type(MCFActors.Buffs) == "table"
        and type(MCFActors.Buffs.Scale) == "function" then
        local atkScale = MCFActors.Buffs.Scale(actor, "attack")
        if type(atkScale) == "number" and atkScale > 0 then damage = damage * atkScale end
    end
    if crit then damage = damage * (tonumber(s.critMultiplier) or 1.5) end
    damage = math.floor(damage + 0.5)
-- 突进：每级固定 +1 伤害，与延长后的攻击距离同一条词条。
    if lungeLv > 0 then damage = damage + lungeLv end
    if damage < 1 then damage = 1 end
-- 挖方块时让出动画（播 mine），其余情况一律播 swing。
-- forceSwing：点的是没有方块的格子，这一下确定是攻击，必须出刀。
    local now = tonumber(nowSec)
    local mining = (actor.mineActive == true) and (forceSwing ~= true)
    if now ~= nil and not mining then
        actor:Swing(now, s.attackSwingSeconds)
-- 攻击音效/粒子不在这里发：要等结算完知道是轻击/重击/暴击/横扫，
-- 由 combat_fx 在分支里按 kind 播放（见下面的 V.PlayCombatFx）。
    end
    local unit = tonumber(actor.unit) or 128
-- 突进（lunge）延长攻击距离并加伤；横扫 / 重锤词条在后面读取。
-- 只读本机操控者手里的共同词条，命中结算仍由 SendHit 广播给各端。
    local reachCells = __MCF_SCOPE.V.HeldReach(actor)
    if reachCells == nil then reachCells = s.attackReachCells end
    if lungeLv > 0 then reachCells = reachCells + 0.5 * lungeLv end
    local reach = reachCells * unit
-- 命中方向与粒子方向统一按鼠标：避免"移动时朝向被移动方向覆盖"导致打反
    local face, mx, my = __MCF_SCOPE.V.AimFace(actor)
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return true end
    local best, bestScore = nil, nil
    local list = {}
    if MCFActors ~= nil and type(MCFActors.List) == "function" then
        local ok, got = MCF_Invoke(MCFActors.List)
        if ok and type(got) == "table" then list = got end
    end
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.Targets) == "function" then
        local okR, remotes = MCF_Invoke(MCFPlayers.Remote.Targets)
        if okR and type(remotes) == "table" then
            for i = 1, #remotes do
                list[#list + 1] = remotes[i]
            end
        end
    end
-- 队伍号：优先用被操控人物的 teamId，拿不到再问本机队伍
    local myTeam = tonumber(actor.teamId)
    if myTeam == nil and type(GetLocalTeamId) == "function" then
        myTeam = tonumber(GetLocalTeamId())
    end
    local selfPid = actor.playerId
    local cands = {}
-- 被攻击视线检查挡掉的候选数 / 最后一个挡路的格子（打不着时写日志定位）
    local blockedCount = 0
-- 在近战距离内、但落在"身后"被身前判定挡掉的候选数（调试用）
    local behindCount = 0
    local lastBlockedCol, lastBlockedRow = nil, nil
    for i = 1, #list do
        local other = list[i]
        if type(other) == "table" then
            local pid = tonumber(other.playerId)
            if pid == nil and other.id ~= nil and MCFActors ~= nil
                and type(MCFActors.Get) == "function" then
                local target = MCFActors.Get(other.id)
                if type(target) == "table" then pid = tonumber(target.playerId) end
            end
            local ox, oy = tonumber(other.x), tonumber(other.y)
            if pid ~= nil and ox ~= nil and oy ~= nil
                and other.id ~= actor.id
                and (selfPid == nil or pid ~= tonumber(selfPid))
                and __MCF_SCOPE.V.TargetAlive(pid)
-- 测试假人和自己同队，但必须能被打，否则"打假人没伤害"
-- 敌我判定统一走 Grid.Mode.Hostile：饥饿游戏按 8 阵营，其余按引擎同一边
                and (other.isTestDummy == true or s.friendlyFire == true
                    or __MCF_SCOPE.V.IsHostile(pid, __MCF_SCOPE.V.TargetTeam(pid, other), myTeam)) then
                local dx, dy = ox - ax, oy - ay
                local dist = math.sqrt(dx * dx + dy * dy)
-- 近战距离内都算候选，但"身后"的一律不算命中：
                if dist <= reach then
-- 攻击视线检查：和挖掘 / 放置完全同一套规则 ——
-- 攻击者眼睛到目标胸口连一条线，中间夹着别的实心方块就打不到。
-- 两端人物自己的身体格都不算挡路，所以贴脸、同层、上下台阶
-- 都不受影响，只有真正隔墙 / 隔着整层地板才拦。
                    local blockedCol, blockedRow = nil, nil
                    if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                        blockedCol, blockedRow = MCFPlayers.AttackBlocked(ax, ay, ox, oy)
                    end
                    if blockedCol ~= nil then
                        blockedCount = blockedCount + 1
                        lastBlockedCol, lastBlockedRow = blockedCol, blockedRow
                    else
                        local cell = nil
                        if MCFPlayers ~= nil and type(MCFPlayers.CellOf) == "function" then
                            local col, row = MCFPlayers.CellOf(ox, oy)
                            if col ~= nil and row ~= nil then cell = col .. ":" .. row end
                        end
                        local isDummy = (other.isTestDummy == true)
                        local front = __MCF_SCOPE.V.InFront(dx, face, unit)
                        if not front then behindCount = behindCount + 1 end
                        local cand = {
                            pid = pid, x = ox, y = oy, dist = dist, cell = cell,
                            front = front, dummy = isDummy,
                            -- 本机目标的 actor id（快照没带 grounded，SmashTargetGrounded
                            -- 用它回查真身）；远端 ghost 条目没有 id = nil
                            aid = other.id,
                            -- 快照若带 grounded（未来扩字段）就直接用
                            grounded = other.grounded,
                        }
                        cands[#cands + 1] = cand
-- 谁离鼠标近就打谁：鼠标指着的人优先；没有鼠标信息时退回离人物最近
                        if front then
                            local score = dist
                            if mx ~= nil and my ~= nil then
                                local tx, ty = ox - mx, oy - my
                                score = tx * tx + ty * ty
                            end
                            if bestScore == nil or score < bestScore then
                                best, bestScore = cand, score
                            end
                        end
                    end
                end
            end
        end
    end
-- 动物：同一刀也砍得到。距离 / 身前 / 视线三条判定和打人完全一样，
-- 鼠标离谁近就打谁；身前没人时也走这条路，所以打猎不需要另设按键。
-- 严格一轮（维度 + 竖直 1.2 格）一个都没选中时，再放一轮宽松兜底
-- （同维度、竖直 1.6 格、身前容差 0.35 格、距离 ×1.15）。
    local bestMob, bestMobScore = nil, nil
    local mobFound, mobBlocked, mobErr = 0, 0, nil
    local mobLooseHit = false
    if type(MCFMob) == "table" and type(MCFMob.HitCandidates) == "function" then
        local function PickMobs(loose)
            local okMob, mobList = MCF_Invoke(MCFMob.HitCandidates, ax, ay, reach, face, unit,
                loose and { loose = true } or nil)
            if not okMob then
                if mobErr == nil then mobErr = tostring(mobList) end
                return 0
            end
            if type(mobList) ~= "table" then return 0 end
            local found = 0
            for i = 1, #mobList do
                local c = mobList[i]
                found = found + 1
                local blocked = nil
                if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                    blocked = MCFPlayers.AttackBlocked(ax, ay, c.x, c.y)
                end
                if blocked == nil then
                    local score = c.dist
                    if mx ~= nil and my ~= nil then
                        local tx, ty = c.x - mx, c.y - my
                        score = tx * tx + ty * ty
                    end
                    if bestMobScore == nil or score < bestMobScore then
                        bestMob, bestMobScore = c, score
                    end
                else
                    mobBlocked = mobBlocked + 1
                end
            end
            return found
        end
        mobFound = PickMobs(false)
        if bestMob == nil then
            local looseFound = PickMobs(true)
            mobLooseHit = (bestMob ~= nil and looseFound > 0)
        end
    end
    if bestMob ~= nil and (best == nil or bestScore == nil or bestMobScore < bestScore) then
        local mobKind = "light"
        if isAxe or charge >= (tonumber(s.heavyChargeThreshold) or 0.90) then
            mobKind = "heavy"
        end
        if crit then mobKind = "crit" end
        local okHit = __MCF_SCOPE.V.HitMob(actor, bestMob, damage, frame, face, mobKind, maceSmash, fireEnchLv)
        if okHit == true then
            __MCF_SCOPE.SubLogFile(string.format("mob hit id=%s dmg=%d kind=%s loose=%s face=%d",
                tostring(bestMob.id), math.floor(tonumber(damage) or 1), mobKind,
                mobLooseHit and "y" or "n", face))
        end
        return okHit
    end
    if best == nil then
        local by = ""
        if lastBlockedCol ~= nil then
            by = string.format(" by=%d:%d", lastBlockedCol, lastBlockedRow)
        end
        -- 动物侧计数：mobs = 严格一轮的候选数，mobBlocked = 被视线挡下的，
        -- mobNear = 4 格内最近一只（id:距离:dy:维度/视图维度），
        -- mobErr = 候选扫描报错文本。三样合起来能直接判断"没动物 / 有动物但被筛掉"。
        local near = ""
        if type(MCFMob) == "table" and type(MCFMob.NearInfo) == "function" then
            local okN, info = MCF_Invoke(MCFMob.NearInfo, ax, ay, unit * 4)
            if okN and type(info) == "table" then
                near = string.format(" mobNear=%s:%.0f:%.0f:%s/%s", tostring(info.id),
                    tonumber(info.dist) or 0, tonumber(info.dy) or 0,
                    tostring(info.dim), tostring(info.viewDim))
            end
        end
        local errText = (mobErr ~= nil) and (" mobErr=" .. tostring(mobErr)) or ""
        __MCF_SCOPE.SubLogFile(string.format(
            "atk miss list=%d cands=%d blocked=%d behind=%d reach=%.0f face=%d myTeam=%s mobs=%d mobBlocked=%d looseHit=%s%s%s%s",
            #list, #cands, blockedCount, behindCount, reach, face, tostring(myTeam),
            mobFound, mobBlocked, mobLooseHit and "y" or "n", near, errText, by))
        -- [Codex 2026-11-20] A missed attack keeps the swing animation but has no hit effect.
        return true
    end
    if s.debugAttack == true then
        __MCF_SCOPE.SubLogFile(string.format(
            "atk hit pid=%s dummy=%s face=%d lateral=%.0f dist=%.0f behind=%d mouse=%s",
            tostring(best.pid), (best.dummy == true) and "y" or "n", face,
            (best.x - ax) * face, best.dist, behindCount,
            (mx ~= nil) and "y" or "n"))
    end
-- 横扫之刃
-- · 只有剑、蓄力 >= heavyChargeThreshold（0.90）才可能扫；空中同刀可同时暴击 + 横扫
-- · 主目标周围 sweepRadiusCells（默认 1.5 格）内的身前目标算"被扫到"
-- · 被扫到的额外目标数 > sweepMinPlayers（默认 1，即身前 2 个人就扫）
-- · sweepChance（默认 1.0 = 必定）概率触发
-- · 每人伤害 = 原始伤害 / 人数，但不低于原始伤害 * sweepMinScale（默认 40%）
    local hitList = { best }
    local swept = false
-- 重锤命中实体的三段击中音效种类（手持重锤且命中时非 nil，普通平挥也算）：
-- · 目标站在地面 + 下落 ≤ 5 格 -> mace_ground（原版 smash_ground）
-- · 目标站在地面 + 下落 > 5 格 -> mace_ground_heavy（原版 smash_ground_heavy）
-- · 目标在空中                -> mace_air（原版 smash_air）
-- 它只覆盖**音效**：视觉特效仍按 light/heavy/crit 的原粒子出
-- （PlayCombatFx 的第 5 参 soundKind，包里第 9 段带音效覆盖码）。
    local maceKind = nil
    if isMace then
        maceKind = "mace_air"
        if SmashTargetGrounded(best) then
            maceKind = (maceFall > MACE_HEAVY_FALL_CELLS)
                and "mace_ground_heavy" or "mace_ground"
        end
    end
-- 击退棒这类"推人"武器不参与横扫：横扫分支硬编码 source = "sweep"，
-- 会把慢速普通击退一起带出去，等于把推人武器降级成短距离木棍。
    local knockbackHeld = (__MCF_SCOPE.V.HeldKnockbackCells(actor) ~= nil)
-- 手持武器 / 工具的词条：击退 / 火焰附加在下面命中段生效（锋利在 V.HeldDamage）
    local kbEnchLv = math.floor(tonumber(heldEnch.knockback) or 0)
    if kbEnchLv < 0 then kbEnchLv = 0 elseif kbEnchLv > 2 then kbEnchLv = 2 end
-- 横扫之刃：等级由手持剑词条提供。没有词条时沿用旧配置开关；
-- 有词条时即使配置关闭也强制启用，并且每级多扫 1 个额外目标。
    local sweepLv = math.floor(tonumber(heldEnch.sweeping) or 0)
    if sweepLv < 0 then sweepLv = 0 elseif sweepLv > 3 then sweepLv = 3 end
    if (s.sweepEnabled == true or sweepLv > 0) and isSword == true
        and knockbackHeld ~= true
        and charge >= (tonumber(s.heavyChargeThreshold) or 0.90) then
        local sweepR = (tonumber(s.sweepRadiusCells) or 1.5) * unit
        if sweepLv > 0 then sweepR = sweepR + 0.25 * sweepLv * unit end
        local sweepR2 = sweepR * sweepR
-- 横扫的纵向容差（格）：与主目标高度差超出的目标不算被扫到，避免扫穿楼层
        local sweepHeight = (tonumber(s.sweepHeightCells) or 1.0) * unit
        local maxTargets = (sweepLv > 0) and (1 + sweepLv) or 9999
        for i = 1, #cands do
            local c = cands[i]
            if #hitList >= maxTargets then break end
            if c ~= best and c.front then
                local ddx, ddy = c.x - best.x, c.y - best.y
                if ddx * ddx + ddy * ddy <= sweepR2 and math.abs(ddy) <= sweepHeight then
                    hitList[#hitList + 1] = c
                end
            end
        end
        local sweepChance = tonumber(s.sweepChance) or 1.0
        if sweepLv > 0 then sweepChance = 1.0 end
        if #hitList > s.sweepMinPlayers
            and __MCF_SCOPE.V.SweepRoll(frame, actor) < sweepChance then
            swept = true
        end
    end
    if swept then
        local n = #hitList
        local per = math.floor(damage / n + 0.5)
        local sweepMinScale = tonumber(s.sweepMinScale) or 0.4
        if sweepLv > 0 then sweepMinScale = sweepMinScale + 0.10 * sweepLv end
        local minPer = math.floor(damage * sweepMinScale + 0.5)
        if per < minPer then per = minPer end
        if per < 1 then per = 1 end
-- 横扫命中也吃击退附魔：原来固定 source = "sweep"，接收端只按普通玩家攻击
-- 算倍率，剑上的击退词条在多目标横扫时完全不会生效。
        local sweepSource = (kbEnchLv > 0) and ("melee_kb" .. tostring(kbEnchLv)) or "sweep"
        for i = 1, n do
            local c = hitList[i]
            local kbDir = ((c.x - ax) >= 0) and 1 or -1
            __MCF_SCOPE.SendHit(c.pid, per, sweepSource, frame, kbDir)
        end
-- 横扫特效：空中暴击 + 横扫同刀时用组合 kind（爆闪 + 弧形一次广播、一声暴击音效）
-- 重锤扫中多人时音效换成三段击中音（按主目标判定；横扫不算独立的攻击形态）
        local sweepKind = crit and "crit_sweep" or "sweep"
        __MCF_SCOPE.V.PlayCombatFx(actor, sweepKind, frame, best, maceKind)
        __MCF_SCOPE.V.lastAttackSweepCount = n
        __MCF_SCOPE.V.lastAttackTarget = best.pid
        __MCF_SCOPE.V.lastAttackFrame = frame
        if s.debugAttack == true then
            __MCF_SCOPE.SubLogFile(string.format(
                "atk sweep n=%d per=%d damage=%d crit=%s radius=%.2f height=%.2f",
                n, per, damage, tostring(crit), tonumber(s.sweepRadiusCells) or 1.5,
                tonumber(s.sweepHeightCells) or 1.0))
        end
        return true
    end
-- 普通单体命中
    local pid = best.pid
    local kbDir = 1
    local bx = best.x
    if bx ~= nil then
        kbDir = ((bx - ax) >= 0) and 1 or -1
    else
        kbDir = face or 1
        if kbDir >= 0 then kbDir = 1 else kbDir = -1 end
    end
-- 攻击种类：斧头 / 蓄满 = 重击（strong），跳劈 = 暴击（crit），其余轻击（weak）
-- 视觉特效按这个口径出；手持重锤时声音由 maceKind 覆盖成三段击中音
    local kind = "light"
    if isAxe or charge >= (tonumber(s.heavyChargeThreshold) or 0.90) then
        kind = "heavy"
    end
    if crit then kind = "crit" end
-- 斧头破盾
    local shieldBroken = false
    if isAxe then
        local shieldCfg = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            shieldCfg = MCFActors.Settings.Shield
        end
        if type(shieldCfg) == "table" and shieldCfg.Enabled ~= false
            and shieldCfg.AxeBreaksShield ~= false then
            local targetActor = nil
            if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
                local okList, list = MCF_Invoke(MCFActors.List)
                if okList and type(list) == "table" then
                    for i = 1, #list do
                        local a = list[i]
                        if type(a) == "table" then
                            local apid = a.playerId or a.id
                            if apid == pid then targetActor = a break end
                        end
                    end
                end
            end
-- 共同记录优先（远端目标也能破）；记录缺失才退回本机表现态
            local blocking = nil
            if type(__MCF_SCOPE.V.IsBlockingShared) == "function" then
                local okB, got = MCF_Invoke(__MCF_SCOPE.V.IsBlockingShared, pid)
                if okB then blocking = (got == true) end
            end
            if blocking == nil and targetActor ~= nil then
                blocking = (targetActor.blockActive == true)
            end
            if blocking == true then
                shieldBroken = true
-- 本机表现：盾立刻放下
                if targetActor ~= nil then targetActor.blockActive = false end
-- 先在本机走一遍破盾状态机再广播，省掉"事件绕一圈"的空窗。
-- 被破的是 ghost 时不能调 V.ShieldBroken：BreakCore 会把本机的盾状态
-- 过户给 ghost，之后 ShieldStep 一直 owner 不匹配而罢工。
                if targetActor ~= nil and type(__MCF_SCOPE.V.ShieldBroken) == "function" then
                    local me = nil
                    if type(MCFActors) == "table"
                        and type(MCFActors.GetControlled) == "function" then
                        local okMe, got = MCF_Invoke(MCFActors.GetControlled)
                        if okMe then me = got end
                    end
                    if me ~= nil and me == targetActor then
                        MCF_Invoke(__MCF_SCOPE.V.ShieldBroken, targetActor, actor, frame, kbDir)
                    end
                end
                if type(__MCF_SCOPE.V.SendShieldBreak) == "function" then
                    MCF_Invoke(__MCF_SCOPE.V.SendShieldBreak, pid, frame, kbDir)
                end
                if type(__MCF_SCOPE.V.PlayCombatFx) == "function" then
-- 复用"重击"特效当破盾反馈：木屑/火花一看就知道"盾碎了"
                    MCF_Invoke(__MCF_SCOPE.V.PlayCombatFx, actor, "crit", frame, best)
                end
                if s.debugAttack == true then
                    __MCF_SCOPE.SubLogFile(string.format(
                        "shield break pid=%s by=%s frame=%d", tostring(pid),
                        tostring(actor.playerId), frame))
                end
            end
        end
    end
-- 破盾那一下的伤害：配置为 false 时这一击只拆盾不扣血
    if shieldBroken and type(MCFActors) == "table"
        and type(MCFActors.Settings) == "table"
        and type(MCFActors.Settings.Shield) == "table"
        and MCFActors.Settings.Shield.BreakHitDamage == false then
        damage = 0
    end
    if damage > 0 then
-- 击退棒这类"推人"武器：命中来源换成 knockback，接收端据此换用大力度击退
-- 击退附魔：来源带等级，接收端把玩家击退量再放大
        local hitSource = "melee"
        if maceSmash and breachLv > 0 then
-- 破甲：来源写进 breach，接收端把护甲段整段跳过（EPF / 抗性仍结算）。
            hitSource = "breach"
        elseif knockbackHeld then
            hitSource = "knockback"
        elseif kbEnchLv > 0 then
            hitSource = "melee_kb" .. tostring(kbEnchLv)
        end
        __MCF_SCOPE.SendHit(pid, damage, hitSource, frame, kbDir)
-- 荆棘：这一刀命中的目标身上有 thorns，就把伤害弹回攻击者自己
        __MCF_SCOPE.V.ThornsBack(actor, pid, frame)
-- 火焰附加：2D 版没有跨端燃烧计时，按每级 1 点火焰伤害立即结算（免护甲）
        if fireEnchLv > 0 then
            __MCF_SCOPE.SendHit(pid, fireEnchLv, "fire", frame, kbDir)
        end
-- 风爆：重锤重击命中后，以主目标为中心把周围敌人向外推开。
-- 复用爆炸风弹来源（explosion_wind），伤害 1 只用于触发既有击退块。
        if maceSmash and windBurstLv > 0 then
            local windR = (2.0 + 0.5 * windBurstLv) * unit
            local windR2 = windR * windR
            for i = 1, #cands do
                local c = cands[i]
                if c ~= best and c.pid ~= pid then
                    local dx, dy = c.x - best.x, c.y - best.y
                    local d2 = dx * dx + dy * dy
                    if d2 > 1e-6 and d2 <= windR2 then
                        local len = math.sqrt(d2)
                        local kbText = string.format("%.3f:%.3f", dx / len, dy / len)
                        __MCF_SCOPE.SendHit(c.pid, 1, "explosion_wind", frame, kbText)
                    end
                end
            end
        end
    end
-- 重击命中成功：免本次摔落伤害（重置摔落基准；与珍珠传送同机制）。
-- 未命中不打折——摔伤照算（原版口径：成功命中才重置）。
    if maceSmash and type(__MCF_SCOPE.V.ResetFall) == "function" then
        MCF_Invoke(__MCF_SCOPE.V.ResetFall)
    end
-- 特效方向由 combat_fx 按 best 目标位置 / 面向处理
-- 重锤：第 5 参把音效覆盖成三段击中音（视觉特效仍按 kind 的原粒子）
    __MCF_SCOPE.V.PlayCombatFx(actor, kind, frame, best, maceKind)
    __MCF_SCOPE.V.lastAttackTarget = pid
    __MCF_SCOPE.V.lastAttackFrame = frame
    __MCF_SCOPE.V.lastAttackSweepCount = nil
    return true
end
-- 打生物：扣血走共同命中事件，出刀端只负责广播与本地表现。
-- 标记位为空串、q 或 f；来源编号取本机玩家编号，取不到时不发玩家命中。
local function LocalMobSourcePid()
    if type(mcf_player_self_pid) == "function" then
        local okP, resP = MCF_Invoke(mcf_player_self_pid)
        if okP and type(resP) == "table" then
            local pid = tonumber(resP.pid)
            if pid ~= nil and pid >= 1 and pid <= 159999 then
                return math.floor(pid)
            end
        end
    end
    if type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table" then
        local st = MCFPlayers.Internal.State
        if type(st) == "table" then
            local pid = tonumber(st.localPlayerId)
            if pid == nil and type(st.controlled) == "table" then
                pid = tonumber(st.controlled.playerId)
            end
            if pid ~= nil and pid >= 1 and pid <= 159999 then
                return math.floor(pid)
            end
        end
    end
    return nil
end
function __MCF_SCOPE.V.SendMobHit(id, damage, dir, frame, fireCause)
    if type(id) ~= "string" or id == "" then return false end
    local dmg = math.floor(tonumber(damage) or 0)
    if dmg <= 0 then return false end
    local fire = (fireCause == true)
    local srcPid = LocalMobSourcePid()
    if srcPid == nil then return false end
-- 结算主体统一在 MCFMob.RequestHit（近战 / 远程同一个出口），这里只做转发
    if type(MCFMob) == "table" and type(MCFMob.RequestHit) == "function" then
        local okReq, done = MCF_Invoke(MCFMob.RequestHit, id, dmg, dir, false, fire, srcPid)
        return okReq and done == true
    end
    local d = (tonumber(dir) == -1) and -1 or 1
    local flag = fire and "f" or ""
    local sp = tostring(math.floor(srcPid))
    local payload = id .. "|" .. tostring(dmg) .. "|" .. tostring(d) .. "|" .. flag .. "|" .. sp
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function"
        and type(MCF_Target) == "function" then
        if Grid.Api.SendEventLater("MCF_MobHit", payload, MCF_Target("_mcf")) == true then
            return true
        end
    end
-- 事件层拿不到（极端情况）：本机直接结算，至少这一下打得到
    if type(MCFMob) == "table" and type(MCFMob.ApplyHit) == "function" then
        local ok, applied = MCF_Invoke(MCFMob.ApplyHit, id, dmg, d, false, fire, srcPid)
        return ok and applied == true
    end
    return false
end
function __MCF_SCOPE.V.HitMob(actor, mob, damage, frame, face, kind, maceSmash, fireLv)
    if type(actor) ~= "table" or type(mob) ~= "table" then return false end
    local dmg = math.floor(tonumber(damage) or 0)
    if dmg < 1 then dmg = 1 end
    -- 血月筑城「淬火刀锋」：近战打生物伤害按增益倍率放大
    local bmState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table")
        and MCFPlayers.Internal.State or nil
    local bmBuffs = (type(bmState) == "table") and bmState.bloodmoonBuffs or nil
    local meleeBuff = (type(bmBuffs) == "table" and tonumber(bmBuffs.melee_dmg)) or 0
    if meleeBuff > 0 then dmg = math.floor(dmg * (1 + meleeBuff) + 0.5) end
    local dir = (tonumber(face) == -1) and -1 or 1
    local fire = math.floor(tonumber(fireLv) or 0)
    if fire < 0 then fire = 0 elseif fire > 2 then fire = 2 end
-- 死亡时仍在燃烧的动物也要掉熟肉：出手端查一次燃烧状态，随包带给各端
    local burning = false
    if type(MCFMob) == "table" and type(MCFMob.IsBurning) == "function" then
        local okB, b = MCF_Invoke(MCFMob.IsBurning, mob.id, frame)
        burning = (okB and b == true)
    end
    __MCF_SCOPE.V.SendMobHit(mob.id, dmg, dir, frame, burning or fire > 0)
-- 火焰附加：与打人同一口径，每级追加 1 点火焰伤害（同样算火属性击杀）
    if fire > 0 then
        __MCF_SCOPE.V.SendMobHit(mob.id, fire, dir, frame, true)
    end
-- 重锤重击命中：免本次摔落伤害（与打人同一口径）
    if maceSmash and type(__MCF_SCOPE.V.ResetFall) == "function" then
        MCF_Invoke(__MCF_SCOPE.V.ResetFall)
    end
    if type(__MCF_SCOPE.V.PlayCombatFx) == "function" then
        MCF_Invoke(__MCF_SCOPE.V.PlayCombatFx, actor, kind or "light", frame, mob)
    end
    __MCF_SCOPE.V.lastAttackTarget = mob.id
    return true
end
-- 命中目标辅助：存活 / 队伍 / 横扫随机
function __MCF_SCOPE.V.TargetTeam(pid, other)
    local tid = nil
    if type(other) == "table" then tid = tonumber(other.teamId) end
    if tid == nil and MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
        local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(rec) == "table" then tid = tonumber(rec.teamId) end
    end
    return tid
end
-- 只打活着的人：data 里的 vitals 是共享状态，所有端看到的一致
function __MCF_SCOPE.V.TargetAlive(pid)
    if MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
        local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(rec) == "table" and type(rec.vitals) == "table" then
            if rec.vitals.dead == true then return false end
            local hp = tonumber(rec.vitals.hp)
            if hp ~= nil and hp <= 0 then return false end
        end
    end
    return true
end
-- 同一边（1 / 2）：Forts 的 teamId % MAX_SIDES 相同
function __MCF_SCOPE.V.SameSide(a, b)
    a, b = tonumber(a), tonumber(b)
    if a == nil or b == nil or a <= 0 or b <= 0 then return false end
    local sides = tonumber(MAX_SIDES) or 100
    return (a % sides) == (b % sides)
end
-- 敌我判定的唯一入口：先问模式层（饥饿游戏按 8 阵营），
-- 模式层不可用时退回"同一边 = 友好"的引擎口径。
-- pid 对方玩家编号（只有饥饿游戏用得上）
-- teamB 对方队伍（引擎 teamId）
-- myTeam 我方队伍
function __MCF_SCOPE.V.IsHostile(pid, teamB, myTeam)
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Hostile) == "function" then
        -- 本机玩家编号：必须走 MCFActors.GetControlled 接口。
        -- ★ 旧代码读 MCFActors.State.controlled —— 那个字段**从来没有被赋值过**
        -- （玩家模块的运行时状态挂在 MCFPlayers.Internal.State 上，不会挂到
        -- MCFActors 全局表），于是 me 恒为 nil，饥饿游戏里
        -- Grid.Mode.Hostile(nil, ...) 直接 return true，敌我判定退化成"全员敌对"，
        -- 同时又让"同队玩家互相打不动"这类问题难以定位。
        local me = nil
        if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
            local okC, controlled = MCF_Invoke(MCFActors.GetControlled)
            if okC and type(controlled) == "table" then
                me = tonumber(controlled.playerId) or tonumber(controlled.id)
            end
        end
        local ok, hostile = MCF_Invoke(Grid.Mode.Hostile, me, myTeam, pid, teamB)
        if ok and type(hostile) == "boolean" then return hostile end
    end
    return not __MCF_SCOPE.V.SameSide(teamB, myTeam)
end
-- 本机横扫随机：只影响这一端的判定结果，命中后由 SendHit 广播。
-- 用引擎**本地**随机 GetRandomFloatLocal（非确定性、不进共享确定性流）：
-- 这一掷只在攻击者本机发生，其余端不掷也不会分叉。
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
function __MCF_SCOPE.V.SweepRoll(frame, actor)
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            return v
        end
    end
    -- API 缺失（仅加载早期 / 单测）：不触发横扫
    return 1
end
-- 手持工具查询：返回 tool, tier, item；不是工具返回 nil, 0, item
function __MCF_SCOPE.V.HeldTool(actor)
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" or type(__MCF_SCOPE.P.ToolOf) ~= "function" then return nil, 0, item end
    local tool, tier = __MCF_SCOPE.P.ToolOf(item)
    if type(tool) ~= "string" or tool == "" then return nil, 0, item end
    return tool, math.max(1, math.floor(tonumber(tier) or 1)), item
end
-- 手持物品的额外攻击距离（格）；物品定义里没写 reach 就返回 nil，
-- 调用方回退到 settings.attackReachCells。锄头靠这个做到"最远"。
function __MCF_SCOPE.V.HeldReach(actor)
    if type(__MCF_SCOPE.P.WeaponReach) ~= "function" then return nil end
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" then return nil end
    return __MCF_SCOPE.P.WeaponReach(item)
end
-- 手持物品声明的"击退格数"（击退棒 = 10）；不是推人类武器返回 nil。
-- 命中时据此把来源改成 knockback，由接收端统一换算成速度。
-- ★ 必须走 __MCF_SCOPE.P.WeaponKnockbackCells（挂在 MCFPlayers 上）。
-- 旧代码写的是 __MCF_SCOPE.CallItems —— 那是 player_records / inventory_ui
-- 两个模块的**局部函数**，vitals 模块的上下文里根本没有这个字段，
-- 于是 type(...) ~= "function" 恒真、这个函数永远返回 nil，
-- 击退棒被当成普通近战：速度 = 6 + 0.45×1 ≈ 6.5 格/秒、阻尼 7，
-- 位移 ≈ 0.9 格 —— 表现就是"只能推一格"。
function __MCF_SCOPE.V.HeldKnockbackCells(actor)
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" then return nil end
    if type(__MCF_SCOPE.P) ~= "table"
        or type(__MCF_SCOPE.P.WeaponKnockbackCells) ~= "function" then
        return nil
    end
    return __MCF_SCOPE.P.WeaponKnockbackCells(item)
end
function __MCF_SCOPE.V.HeldDamageRaw(actor)
    local s = __MCF_SCOPE.V.settings
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" then return s.fistDamage end
-- 锄头：原版锄头伤害与材质无关、固定 1 点，不走剑的 swordDamageScale
-- 缩放（按 0.55 缩完再取整会变成 1，但语义不对，换材质也不该变）。
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function"
        and __MCF_SCOPE.P.WeaponKindOf(item) == "hoe" then
        local dmg = tonumber(__MCF_SCOPE.P.WeaponOf(item)) or 1
        return math.max(1, math.floor(dmg + 0.5))
    end
-- 重锤：基础 6 点（原版口径），同样不走剑的 swordDamageScale 缩放；
-- 重击（下落 ≥1.5 格）的额外伤害在 V.Attack 里按下落距离分档叠加。
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function"
        and __MCF_SCOPE.P.WeaponKindOf(item) == "mace" then
        local dmg = tonumber(__MCF_SCOPE.P.WeaponOf(item)) or 6
        return math.max(1, math.floor(dmg + 0.5))
    end
    if type(__MCF_SCOPE.P.WeaponOf) == "function" then
        local dmg = __MCF_SCOPE.P.WeaponOf(item)
        if dmg ~= nil and dmg > 0 then
            local scale = tonumber(s.swordDamageScale)
            if scale == nil or scale ~= scale or scale <= 0 then scale = 1 end
            return math.floor(dmg * scale + 0.5)
        end
    end
-- 工具近战：先查斧头表（斧头是重击武器，伤害最高），再查通用工具表
    if type(__MCF_SCOPE.P.ToolOf) == "function" then
        local tool, tier = __MCF_SCOPE.P.ToolOf(item)
        if type(tool) == "string" and tool ~= "" then
            local lv = math.max(1, math.floor(tonumber(tier) or 1))
            local table_ = (tool == "axe") and s.axeDamageByTier or s.toolDamageByTier
            local dmg = type(table_) == "table" and tonumber(table_[lv]) or nil
            if dmg == nil then
                local base = tonumber(s.toolDamageBase) or 1
                local step = tonumber(s.toolDamagePerTier) or 1
                dmg = math.floor(base + (lv - 1) * step + 0.5)
            end
            if dmg ~= nil and dmg > 0 then return dmg end
        end
    end
    return s.fistDamage
end
-- 当前手持格的附魔表；拿不到时返回空表
function __MCF_SCOPE.V.HeldEnch(actor)
    if type(actor) ~= "table" then return {} end
    local slot = nil
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local ok, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if ok then slot = got end
    end
    if slot == nil then return {} end
-- ★ 优先走权威存储 MCFPlayers.Slot（跨脚本组，直接读共同记录）。
--   MCFNet.Canonical 是本机缓存的副本，刚换手 / 刚被铁砧改词条时还是旧值，
--   多重射击 / 穿透 / 锋利 / 荆棘会因此读不到而"看起来不生效"。
    local entry = nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.Slot) == "function" then
        local okS, gotS = MCF_Invoke(MCFPlayers.Slot, actor, slot)
        if okS and type(gotS) == "table" then entry = gotS end
    end
    if type(entry) ~= "table" then
        local rec = MCFNet.Canonical(actor.playerId or actor.id)
        entry = rec and rec.slots and rec.slots[slot]
    end
    if type(entry) ~= "table" then return {} end
    local ench = entry.ench
    if type(ench) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        ench = MCF_ENCH.Unpack(ench)
    end
    if type(ench) ~= "table" then return {} end
    return ench
end
-- 对外入口：先算基础伤害，再让注册器上的"手持物品效果"改它。
-- 外部模组这么写就能做出一把吸血/增伤的武器：
-- mcf_effect_bind("mymod:flame_sword", "item.attack", function(ctx)
-- ctx.damage = ctx.damage + 4
-- end)
-- 只有当前手持的那件物品的效果会被触发（EmitItem 内部按 owner 过滤）。
function __MCF_SCOPE.V.HeldDamage(actor)
    local damage = __MCF_SCOPE.V.HeldDamageRaw(actor)
    -- 锋利：每级 +0.5，取整后 I=+1 / III=+2 / V=+3
    local sharp = math.floor(tonumber(__MCF_SCOPE.V.HeldEnch(actor).sharpness) or 0)
    if sharp > 0 then damage = damage + math.floor(0.5 * sharp + 0.5) end
    if type(MCFRegistry) ~= "table" or type(MCFRegistry.EmitItem) ~= "function" then
        return damage
    end
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" then return damage end
    local ctx = { damage = damage, amount = damage, actor = actor }
    local ok, ret = MCF_Invoke(MCFRegistry.EmitItem, "item.attack", item, actor, {})
    if ok and type(ret) == "table" and type(ret.damage) == "number" then
        damage = math.max(0, ret.damage)
    end
    return damage
end
function __MCF_SCOPE.V.IsSwingWeapon(actor)
    local item = ""
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == "" then return false end
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
        local wk = __MCF_SCOPE.P.WeaponKindOf(item)
        if wk == "bow" then return false end
    end
    if type(__MCF_SCOPE.P.WeaponOf) ~= "function" then return false end
    local dmg = __MCF_SCOPE.P.WeaponOf(item)
    return dmg ~= nil and dmg > 0
end
-- 吃东西
-- F 键：把快捷栏选中格里的食物吃掉一个。
function __MCF_SCOPE.V.Eat(actor, frame)
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    frame = math.floor(tonumber(frame) or 0)
    if frame < (__MCF_SCOPE.Local.eatCoolUntil or 0) - 3600 then
        __MCF_SCOPE.Local.eatCoolUntil = 0
    end
    if frame < (__MCF_SCOPE.Local.eatCoolUntil or 0) then return false end
    local slot = nil
    if MCFActors ~= nil and type(MCFActors.SelectedBagSlot) == "function" then
        local ok, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if ok then slot = got end
    end
    if slot == nil then return false end
    local entry = __MCF_SCOPE.P.Slot(actor, slot)
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return false end
    local info = nil
    if type(__MCF_SCOPE.P.FoodOf) == "function" then info = __MCF_SCOPE.P.FoodOf(entry.item) end
    if type(info) ~= "table" then return false end
    local have = math.floor(tonumber(entry.count) or 0)
    if have <= 0 then return false end
    local v = __MCF_SCOPE.V.Get(actor)
    if v ~= nil and v.dead then return false end
-- 已经吃饱 + 满血 + 饱和度也满，就不浪费食物
    if v ~= nil and v.hunger >= v.hungerMax and v.hp >= v.hpMax
        and (tonumber(info.heal) or 0) <= 0
        and (tonumber(v.saturation) or 0) >= s.saturationMax then
        return false
    end
-- 1) 扣物品（和 Q 丢物品走同一套广播）
    if have > 1 then
        __MCF_SCOPE.P.SetSlot(actor, slot, entry.item, have - 1)
    else
        __MCF_SCOPE.P.SetSlot(actor, slot, "", 0)
    end
    if type(MCFActors.BroadcastSlot) == "function" then
        MCF_Invoke(MCFActors.BroadcastSlot, actor.playerId or actor.id, slot)
    end
-- 2) 广播饱食度 / 治疗
    __MCF_SCOPE.Local.eatCoolUntil = frame + s.eatCooldownFrames
    local pid = actor.playerId or actor.id
    local rec = __MCF_SCOPE.P.Record(pid)
    local seq = 1
    if type(rec) == "table" then
        seq = (tonumber(__MCF_SCOPE.V.Normalize(rec).eatSeq) or 0) + 1
    end
    local food = math.floor(tonumber(info.food) or 0)
    local heal = math.floor(tonumber(info.heal) or 0)
    local sat = tonumber(info.sat) or (food * 1.2)
    if sat < 0 then sat = 0 end
    if type(SendScriptEvent) == "function" then
        local payload = string.format("%s|%d|%d|%d|%.3f",
            tostring(pid), seq, food, heal, sat)
        MCF_Invoke(SendScriptEvent, "MCF_PlayerVitalsEat",
            string.format("%q", payload), MCF_Target("_mcf_players"), true)
    end
-- 本机立刻生效（不等回包），其它端由事件覆盖
    __MCF_SCOPE.V.OnEat(string.format("%s|%d|%d|%d|%.3f", tostring(pid), seq, food, heal, sat))
-- 3) 刷 UI：物品变少了，快捷栏 / 背包都要重画
    if __MCF_SCOPE.P.UI ~= nil then
        if type(__MCF_SCOPE.P.UI.Hotbar) == "table" and type(__MCF_SCOPE.P.UI.Hotbar.Refresh) == "function" then
            MCF_Invoke(__MCF_SCOPE.P.UI.Hotbar.Refresh, actor, true)
        end
        if type(__MCF_SCOPE.P.UI.Refresh) == "function" then
            MCF_Invoke(__MCF_SCOPE.P.UI.Refresh, actor)
        end
    end
    return true
end
-- 死亡 / 复活：把共享状态同步到本机的 actor 上
function __MCF_SCOPE.LocalClientIndex()
    if type(GetLocalClientIndex) ~= "function" then return 0 end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok then return 0 end
    return math.max(0, math.floor(tonumber(value) or 0))
end
function __MCF_SCOPE.V.IsOwnActor(actor)
    if type(actor) ~= "table" then return false end
    local pid = tonumber(actor.playerId)
    if pid == nil then return false end
    return math.floor(pid / 10000) == __MCF_SCOPE.LocalClientIndex()
end
