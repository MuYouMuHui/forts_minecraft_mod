local __MCF_SCOPE = MCFModules.player_remote -- 本机模块上下文
-- 前置分片声明的共用依赖
local R = __MCF_SCOPE.R
local RLog = __MCF_SCOPE.RLog
local Clean = __MCF_SCOPE.Clean
local DestroyGhost = __MCF_SCOPE.DestroyGhost
local ResolveAnim = __MCF_SCOPE.ResolveAnim
local MarkOffline = __MCF_SCOPE.MarkOffline
local MarkParked = __MCF_SCOPE.MarkParked
local RefreshArmor = __MCF_SCOPE.RefreshArmor
local SyncGhostTeam = __MCF_SCOPE.SyncGhostTeam
local CreateGhost = __MCF_SCOPE.CreateGhost
local SyncGhostDraw = __MCF_SCOPE.SyncGhostDraw
local ApplyGhostAim = __MCF_SCOPE.ApplyGhostAim
local IsSelf = __MCF_SCOPE.IsSelf
function R.OnGone(params)
    local pid = tonumber(params)
    if pid == nil then return end
    local g = R.ghosts[pid]
    if g ~= nil then
        DestroyGhost(g)
        R.ghosts[pid] = nil
        RLog("ghost removed: pid=" .. tostring(pid))
    end
-- 人已经不在场：拉弓阶段 / 瞄准缓存一起清
-- （否则同 id 下次出现会先挂一次旧阶段、手臂停在旧角度）
    R.stageByPid[pid] = nil
    R.aimByPid[pid] = nil
    R.zeroStreak[pid] = nil
    R.liveStreak[pid] = nil
-- 真正的"删人"事件（人物被删 / 换局）：停放标记也一起清掉
    if MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
        local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(rec) == "table" then rec.parked = false end
    end
    MarkOffline(pid)
end
-- 对方退出对局但人物留在世界里：params = "pid|x|y|facing|anim|held"
function R.OnPark(params)
    if type(params) ~= "string" then return end
    local pidS, xs, ys, fs, anim, held, skin =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if pidS == nil then
-- 兼容 6 段（没有皮肤）
        pidS, xs, ys, fs, anim, held =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        skin = nil
    end
    if pidS == nil then return end
    local pid = tonumber(pidS)
    local x, y = tonumber(xs), tonumber(ys)
    if pid == nil or pid == 0 or x == nil or y == nil then return end
    if R.selfId ~= nil and pid == R.selfId then return end
    local facing = (tonumber(fs) == -1) and -1 or 1
    local animName = ResolveAnim(anim)
    local g = R.ghosts[pid]
    if g == nil then
        if R.Count() >= R.MAX_GHOSTS then return end
        g = CreateGhost(pid, x, y, facing, animName, skin, R.unit, R.upSign)
        if g == nil then return end
        R.ghosts[pid] = g
        R.built = R.built + 1
    end
    g.tx, g.ty = x, y
    g.anim = animName
    g.parked = true
    g.lastSeen = R.now or 0
    g.actor.x, g.actor.y = x, y
    g.actor.facing = facing
    MCF_Invoke(g.actor.Play, g.actor, animName)
-- 停放 = 对方已经退出对局：拉弓阶段和瞄准一起归零，否则他退出那一刻正
-- 拉着弓的话，这具身体会永远举着弓站在原地（等重进才有新包纠回来）。
    R.stageByPid[pid] = 0
    R.aimByPid[pid] = nil
    R.zeroStreak[pid] = 0
    R.liveStreak[pid] = 0
-- 空串不覆盖：拿不到手持时保留 ghost 原来的物品，别把人变成空手
    local heldClean = Clean(held)
    if heldClean ~= "" then g.held = heldClean end
    if type(__MCF_SCOPE.ApplyBowState) == "function" then
        MCF_Invoke(__MCF_SCOPE.ApplyBowState, g, pid)
    end
    MarkParked(pid, x, y, facing, animName, heldClean)
end
-- 按一条玩家记录保证 ghost 存在（"第一次 Update"重建 / 生成广播时用）
function R.EnsureFromRecord(rec)
    if type(rec) ~= "table" or rec.retired == true then return false end
    if type(rec) ~= "table" then return false end
    local pid = tonumber(rec.id)
    if pid == nil or pid == 0 then return false end
    if R.selfId ~= nil and pid == R.selfId then return true end
    local x, y = tonumber(rec.x), tonumber(rec.y)
    if x == nil or y == nil or x ~= x or y ~= y then return false end
-- 值域夹紧：data 可能被坏存档污染
    if x < -1e7 or x > 1e7 or y < -1e7 or y > 1e7 then return false end
    local facing = (tonumber(rec.facing) == -1) and -1 or 1
    local anim = ResolveAnim(rec.anim)
    local g = R.ghosts[pid]
    if g == nil then
-- ★ 维度隔离：记录明确落在别的维度时不建 ghost（worldIndex 缺失按主世界
-- 处理，与姿态包旧格式的兜底口径一致）。否则 Heal / 生成广播每秒补建、
-- OnPose 收到跨维度姿态包又立刻拆掉 —— 玩家切维度（传送门）后，旧维度的
-- 玩家残影就会周期性"闪现又消失"。已经在场的 ghost 走下面的更新分支，
-- 不受这条影响（它的维度归属由 R.Update 的维度检查清退）。
        local recDim = math.floor(tonumber(rec.worldIndex) or 0)
        local viewDim = math.floor((Blocks ~= nil and Blocks.viewDim) or 0)
        if recDim ~= viewDim then return false end
        if R.Count() >= R.MAX_GHOSTS then return false end
        g = CreateGhost(pid, x, y, facing, anim, rec.skin, R.unit, R.upSign)
        if g == nil then return false end
        R.ghosts[pid] = g
        R.built = R.built + 1
        RefreshArmor(g)
        RLog("ghost from record: pid=" .. tostring(pid)
            .. " team=" .. tostring(rec.absTeamId))
    else
        g.tx, g.ty = x, y
        if g.anim ~= anim then
            g.anim = anim
            MCF_Invoke(g.actor.Play, g.actor, anim)
        end
        RefreshArmor(g)
    end
    g.lastSeen = R.now or 0
    g.absTeamId = math.floor(tonumber(rec.absTeamId) or 0)
-- 设置手持（记录里有 held 就还原，否则保持）
    if type(rec.held) == "string" and rec.held ~= "" then
        g.held = rec.held
        local tool, tier, kind = nil, 0, nil
        if MCFPlayers ~= nil then
            if type(MCFPlayers.ToolOf) == "function" then
                tool, tier = MCFPlayers.ToolOf(rec.held)
            end
            if tool == nil then
-- 分类统一走 HoldKindOf（与 OnPose / authority 端同一入口）：
-- 更拿不到"对方正在拉弓"的阶段（bow_stage 需要 kind == "bow" 才生效）。
                local kindDone = false
                if type(MCFPlayers.HoldKindOf) == "function" then
                    local okK, got = MCF_Invoke(MCFPlayers.HoldKindOf, rec.held)
                    if okK and type(got) == "string" then
                        kind = got
                        kindDone = true
                    end
                end
                if not kindDone then
                    if type(MCFPlayers.WeaponOf) == "function"
                        and MCFPlayers.WeaponOf(rec.held) ~= nil then
                        kind = "sword"
                    elseif type(MCFPlayers.FoodOf) == "function"
                        and MCFPlayers.FoodOf(rec.held) ~= nil then
                        kind = "food"
                    end
                end
            end
        end
-- 阶段：用 MCF_BowStage 记下的那条（中途加入时可能已经有了，也可能还没有）
-- 弩的已装填用阶段 4 表达，而阶段广播只到 0..3，这里按共同记录补足
        local stageKnown = 0
        if kind == "bow" then stageKnown = tonumber(R.stageByPid[pid]) or 0 end
        MCF_Invoke(g.actor.SetHold, g.actor, rec.held, tool, tonumber(tier) or 0,
            kind, stageKnown)
        if kind == "bow" then SyncGhostDraw(g) end    end
-- 记录里已经是死亡状态：按尸体显示，不要站着
    local v = (type(rec.vitals) == "table") and rec.vitals or nil
    if v ~= nil then
        local hp = tonumber(v.hp)
        local dead = (v.dead == true) or (hp ~= nil and hp <= 0)
        if dead then
            g.down = true
            if g.actor ~= nil then
                g.actor.vitalsDown = true
-- 同 OnPose：不能设 actor.dead，否则 ApplyPose 不画 die 姿势
                if g.anim ~= "die" then
                    g.anim = "die"
                    MCF_Invoke(g.actor.Play, g.actor, "die")
                end
            end
        end
    end
    return true
end
-- 收到身份广播：给已有 ghost 打上绝对 teamId
function R.SetIdentity(pid, absTeamId)
    local id = tonumber(pid)
    if id == nil then return false end
    local g = R.ghosts[id]
    if g == nil then return false end
    g.absTeamId = math.floor(tonumber(absTeamId) or 0)
    return true
end
-- 某个 ghost 现在是否应该渲染 / 是否属于本机维度。
-- 隔离依据：共同记录里的 worldIndex（由姿态包维护）对比 Dim.LocalIndex()。
-- 跨维度的 ghost 不画、不索敌、也不进攻击候选 —— 否则在末地能打到主世界的人。
-- ★ 必须定义在 R.Targets 之前：Lua 的 local 只在声明语句之后可见，
-- 放在后面时 Targets 里的调用会被编译成全局查找（恒为 nil），
-- 一有 ghost 调 R.Targets 就抛 "attempt to call global 'GhostOnLocalDim'"，
-- 错误被 MCF_Invoke 吞掉 —— 表现就是近战打不到人、头顶血条不显示、
-- 复活 / 长矛索敌失效，而箭矢走另一条路径所以能打（见 log.txt [MCF.Invoke] 行）。
local function GhostOnLocalDim(pid)
    local myDim = 0
    if Dim ~= nil and type(Dim.LocalIndex) == "function" then
        myDim = math.floor(tonumber(Dim.LocalIndex()) or 0)
    end
    local gDim = 0
    if MCFNet ~= nil and type(MCFNet.Canonical) == "function" then
        local rec = MCFNet.Canonical(pid)
        if type(rec) == "table" and rec.worldIndex ~= nil then
            gDim = math.floor(tonumber(rec.worldIndex) or 0)
        end
    end
    return gDim == myDim
end
R.OnLocalDim = GhostOnLocalDim
-- 供近战判定用：远端玩家的位置快照（只读）
-- ★ 只交回**和本机同一个维度**的 ghost：跨维度的玩家不可见、也不该被索敌命中。
-- 隔离依据是共同记录里的 worldIndex（姿态包维护），不读本机 actor 的任何本地态。
function R.Targets()
    local out = {}
    for pid, g in pairs(R.ghosts) do
        if GhostOnLocalDim(pid) then
            local z = 0
            if g.actor ~= nil and type(g.actor.z) == "number" then z = g.actor.z end
            out[#out + 1] = { playerId = pid, x = g.actor.x, y = g.actor.y, z = z }
        end
    end
    table.sort(out, function(a, b)
        return (tonumber(a.playerId) or 0) < (tonumber(b.playerId) or 0)
    end)
    return out
end
-- 每物理帧：插值 + 播放 + 渲染 + 超时清理
-- selfId 本机自己的 playerId（自己的人物不画 ghost）
-- unit/upSign 本机网格单位与纵轴方向（全端一致）
function R.Update(dt, nowSec, selfId, unit, upSign)
    R.now = tonumber(nowSec) or R.now or 0
    R.selfId = selfId
    R.unit = unit
    R.upSign = upSign
    dt = tonumber(dt) or 0
    R.armorFrame = (R.armorFrame or 0) + 1
    local armorTick = (R.armorFrame % (R.ARMOR_EVERY or 10) == 0)
    local keys = {}
    for pid in pairs(R.ghosts) do keys[#keys + 1] = pid end
    for i = 1, #keys do
        local pid = keys[i]
        local g = R.ghosts[pid]
        if g ~= nil then
            local common = MCFNet and MCFNet.Canonical(pid) -- 共同身份决定是否保留表现
            if IsSelf(pid) or (common and common.retired == true) then
-- 兜底：本机自己的人绝不能留 ghost
                DestroyGhost(g)
                R.ghosts[pid] = nil
-- 自己的人物不留 ghost，也不留阶段 / 瞄准缓存
                R.stageByPid[pid] = nil
                R.aimByPid[pid] = nil
                R.zeroStreak[pid] = nil
                R.liveStreak[pid] = nil
                RLog("ghost removed (self, update): pid=" .. tostring(pid))
            elseif type(common) == "table" and common.worldIndex ~= nil
                and math.floor(tonumber(common.worldIndex) or 0)
                    ~= math.floor((Blocks ~= nil and Blocks.viewDim) or 0) then
-- ★ 维度隔离：记录落在别的维度（对方在别的世界 / 已切维度离开）——
-- ghost 立刻清掉。OnPose 收到跨维度姿态包本来也会拆，但对方掉线 /
-- 停放之后没有姿态包可拆，这里就是唯一防线；不拆的话旧维度的玩家
-- 残影会一直留在当前维度的画面里。
                DestroyGhost(g)
                R.ghosts[pid] = nil
                R.stageByPid[pid] = nil
                R.aimByPid[pid] = nil
                R.zeroStreak[pid] = nil
                R.liveStreak[pid] = nil
                RLog("ghost removed (dim): pid=" .. tostring(pid))
            elseif g.parked == true then
-- 对方已退出对局（停放）：人物留在地图上，不超时删除。
-- 位置吸附到停放点、按停放时的动作静置，等对方重进时接回。
                local actor = g.actor
                local u = tonumber(unit) or 128
                actor.upSign = (upSign == -1) and -1 or 1
                if (g.tx - actor.x) ^ 2 + (g.ty - actor.y) ^ 2 > (u * 3) ^ 2 then
                    actor.x, actor.y = g.tx, g.ty
                end
                MCF_Invoke(actor.Tick, actor, 0, R.now)
                MCF_Invoke(actor.ApplyPose, actor, R.now, 0)
-- 停放身体同样戴臂章（同一节拍）
                if armorTick then SyncGhostTeam(g, common) end
-- 停放身体的生命状态对账（需求）：停放身体现在能被打
-- （见 actions_sync 的 V.OnHit），但 ghost 没有本地模拟，倒地 /
-- 站起只能靠读共同 data。低频（护甲同款 10 帧节拍）对账：
-- 被打死（vitals.dead / hp<=0）-> 播 die 倒下；
-- 记录回到存活（重进接管前被救起等）-> 拉回站姿。
                if armorTick and MCFPlayers ~= nil
                    and type(MCFPlayers.RawRecord) == "function" then
                    local okV, pv = MCF_Invoke(MCFPlayers.RawRecord, pid)
                    if okV and type(pv) == "table" then
                        local vv = pv.vitals
                        local dead = false
                        if type(vv) == "table" then
                            dead = (vv.dead == true)
                                or ((tonumber(vv.hp) or 1) <= 0)
                        end
                        if dead and g.down ~= true then
                            g.down = true
                            g.anim = "die"
                            actor.vitalsDown = true
                            MCF_Invoke(actor.Play, actor, "die")
                            RLog("ghost parked down (killed while offline): pid="
                                .. tostring(pid))
                        elseif not dead and g.down == true then
                            g.down = false
                            actor.vitalsDown = false
                            g.anim = "idle"
                            MCF_Invoke(actor.Play, actor, "idle")
                            RLog("ghost parked up: pid=" .. tostring(pid))
                        end
                    end
                end
            elseif g.lastSeen <= 0 then
                g.lastSeen = R.now
            elseif R.now - g.lastSeen > ((g.down == true) and (R.TIMEOUT * 40) or R.TIMEOUT) then
                g.parked = true
                g.lastSeen = R.now or g.lastSeen or 0
                if g.down == true then
                    g.anim = "die"
                elseif type(g.anim) ~= "string" or g.anim == "" then
                    g.anim = "idle"
                end
                local held = ""
                if MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
                    local okRec, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
                    if okRec and type(rec) == "table" then
                        held = Clean(rec.held or "")
                    end
                end
                MarkParked(pid, g.tx, g.ty, g.actor.facing, g.anim, held)
-- 超时停放等于"人已经不在了"：拉弓阶段 / 瞄准一起归零并重挂贴图，
-- 否则掉线那一刻正拉着弓，残影会一直举着弓站在原地。
                R.stageByPid[pid] = 0
                R.aimByPid[pid] = nil
                R.zeroStreak[pid] = 0
                R.liveStreak[pid] = 0
                if held ~= "" then g.held = held end
                if type(__MCF_SCOPE.ApplyBowState) == "function" then
                    MCF_Invoke(__MCF_SCOPE.ApplyBowState, g, pid)
                end
                RLog("ghost parked (peer left): pid=" .. tostring(pid)
                    .. string.format(" at %.1f,%.1f", g.tx, g.ty))
            else
                local actor = g.actor
                actor.upSign = (upSign == -1) and -1 or 1
                local u = tonumber(unit) or 128
                local dx, dy = g.tx - actor.x, g.ty - actor.y
                if dx * dx + dy * dy > (u * 3) * (u * 3) then
-- 远距离（重生 / 传送 / 长时间丢包）：直接吸附，
-- 否则 ghost 会从旧位置一路"飘"过去，看起来像滑行。
                    actor.x, actor.y = g.tx, g.ty
                else
                    local k = math.min(1, dt * R.FOLLOW)
                    if k < 0 then k = 0 end
                    actor.x = actor.x + dx * k
                    actor.y = actor.y + dy * k
                end
                if armorTick then RefreshArmor(g) end
-- 队伍臂章：与护甲同一节拍（1 队蓝 / 2 队红，SetTeam 变化才重建）
                if armorTick then SyncGhostTeam(g, common) end
-- 瞄准点跟着位置每帧重算：方向包只有 AimSendEvery 帧一条，
-- 而 ghost 的位置是逐帧插值的 —— 只按包到达时算一次的话，
-- 人一边走一边拉弓，手臂会一顿一顿地跳。
                ApplyGhostAim(g)
-- 岩浆：远端玩家没有本机物理，用共同位置 + 共同方块表就地判定（各端一致）。
-- 命中岩浆就给这个 ghost 补上着火 BUFF（火焰贴图由 buffbar 画在 ghost 身上），
-- 伤害仍由对方本机结算 —— 见 vitals/03_revive.lua 的 V.TrackGhostLava。
                if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
                    and type(MCFPlayers.Vitals.TrackGhostLava) == "function" then
                    MCF_Invoke(MCFPlayers.Vitals.TrackGhostLava, g, dt, R.armorFrame)
                end
                MCF_Invoke(actor.Tick, actor, dt, R.now)
                MCF_Invoke(actor.ApplyPose, actor, R.now, dt)
            end
        end
    end
    R.Heal()
end
-- 自愈：data 里"这一局已生成"的远端玩家，本端却没有 ghost 时补建。
function R.Heal()  -- 建出来如果一直收不到 pose，3 秒超时会走 MarkOffline 自动清掉。
    if MCFPlayers == nil or type(MCFPlayers.All) ~= "function" then return end
    local now = R.now or 0
    R.healAt = R.healAt or 0
    if R.healAt > now then return end
    R.healAt = now + 1.0
    local okAll, list = MCF_Invoke(MCFPlayers.All)
    if not okAll or type(list) ~= "table" then return end
    local myClient = nil
    if type(MCFPlayers.LocalClientIndex) == "function" then
        local okC, v = MCF_Invoke(MCFPlayers.LocalClientIndex)
        if okC and tonumber(v) ~= nil then myClient = math.floor(tonumber(v)) end
    end
    local viewDim = math.floor((Blocks ~= nil and Blocks.viewDim) or 0)
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" then
            local pid = tonumber(rec.id)
            if pid ~= nil and pid ~= 0 and R.ghosts[pid] == nil
                and not IsSelf(pid)
                and rec.isTestDummy ~= true
                and not (myClient ~= nil and math.floor(pid / 10000) == myClient)
                and (rec.online == true or rec.parked == true)
-- ★ 维度隔离：别的维度的玩家不补建（与 OnPose 的拆除、R.Update 的清退
-- 同一口径）。不然就是"补建 -> 姿态包按维度不符拆掉 -> 再补建"的循环，
-- 玩家传送切维度后人物部件会周期性闪现又消失。
                and math.floor(tonumber(rec.worldIndex) or 0) == viewDim then
                R.EnsureFromRecord(rec)
            end
        end
    end
end
-- 换局 / 回到菜单：全部清掉（各端都会走 OnStart，不需要广播）
function R.Clear()
    local keys = {}
    for pid in pairs(R.ghosts) do keys[#keys + 1] = pid end
    for i = 1, #keys do
        local g = R.ghosts[keys[i]]
        DestroyGhost(g)
        R.ghosts[keys[i]] = nil
    end
-- 阶段 / 瞄准缓存都是纯本机表现数据，换局一起清空
    R.stageByPid = {}
    R.aimByPid = {}
    R.zeroStreak = {}
    R.liveStreak = {}
-- 物品分类缓存也清：换局可能重算物品定义（P.ClearItemCache）
    if type(__MCF_SCOPE.ClearHoldPartCache) == "function" then
        __MCF_SCOPE.ClearHoldPartCache()
    end
    R.selfId = nil
end
function R.Count()
    local n = 0
    for _ in pairs(R.ghosts) do n = n + 1 end
    return n
end
-- 某个远端玩家现在在哪（ghost 的插值目标点）
function R.PositionOf(pid)
    local key = tonumber(pid)
    if key == nil then return nil end
    local g = R.ghosts[key]
    if type(g) ~= "table" or type(g.actor) ~= "table" then return nil end
    local x = tonumber(g.tx)
    local y = tonumber(g.ty)
    if x == nil or y == nil or x ~= x or y ~= y then
        x = tonumber(g.actor.x)
        y = tonumber(g.actor.y)
    end
    if x == nil or y == nil or x ~= x or y ~= y then return nil end
    return x, y
end
-- 调试：当前 ghost 摘要（给 HUD / 日志用）
function R.Debug()
    local out = {}
    for pid, g in pairs(R.ghosts) do
        out[#out + 1] = {
            playerId = pid,
            x = g.actor.x, y = g.actor.y,
            anim = g.anim,
            age = (R.now or 0) - (g.lastSeen or 0),
        }
    end
    return out
end
-- 发送端：把自己的人物状态广播出去
function R.SendPose(actor, alive)  -- 背包、血量这些业务数据走各自的同步事件，不混在这条高频流里。
    if type(actor) ~= "table" or type(SendScriptEvent) ~= "function" then return end
    local pid = tonumber(actor.playerId)
    if pid == nil then return end
-- 头部世界朝向角：只有正在瞄准（headWorld 非空）时才发，空串表示走动画角度
    local head = actor.headWorld
    local headText = ""
    if type(head) == "number" and head == head and head > -1e6 and head < 1e6 then
        headText = string.format("%.1f", head)
    end
-- 手持阶段：弓 0..3 / 弩 0..4。和姿态同一条流发（每 2 帧一包）：
-- MCF_BowStage 是边沿事件，漏掉一包"收弓"远端就会一直卡在拉弓姿势；
-- 姿态包是周期全量快照，漏包的下一包就能把它纠回来。
    local holdStage = math.floor(tonumber(actor.holdStage) or 0)
    if holdStage < 0 then holdStage = 0 end
    if holdStage > 4 then holdStage = 4 end
-- 附魔叠层开关：手持 0/1 + 四件护具位掩码（head=1, chest=2, legs=4, feet=8）
-- 只发布尔量，远端不需要知道具体词条；换装/换手持都会在下一包纠正
    local heldGlint = 0
    local heldItem = Clean(actor.holdItem or "")
    if heldItem ~= "" then
        if string.sub(heldItem, 1, 10) == "ench_book_" then
            heldGlint = 1
        elseif MCFPlayers ~= nil and type(MCFPlayers.Slot) == "function"
            and type(MCFPlayers.HeldSlotOf) == "function" then
            local slot = MCFPlayers.HeldSlotOf(actor)
            local entry = slot and MCFPlayers.Slot(actor, slot) or nil
            if type(entry) == "table" and type(entry.ench) == "table"
                and next(entry.ench) ~= nil then
                heldGlint = 1
            end
        end
    end
    local armorMask = 0
    if MCFPlayers ~= nil and type(MCFPlayers.WornEnch) == "function" then
        local slots = { "head", "chest", "legs", "feet" }
        local bits = { 1, 2, 4, 8 }
        for i = 1, #slots do
            local ench = MCFPlayers.WornEnch(actor, slots[i])
            if ench ~= nil and next(ench) ~= nil then armorMask = armorMask + bits[i] end
        end
    end
    local fields = {
        tostring(pid),
        tostring(Blocks.viewDim or 0),
        string.format("%.2f", tonumber(actor.x) or 0),
        string.format("%.2f", tonumber(actor.y) or 0),
        tostring(actor.facing or 1),
        Clean(actor.animName or "idle"),
        Clean(actor.skinId or ""),
        heldItem,
        alive and "1" or "0",
        headText,
        tostring(holdStage),
    }
-- 只有真的带附魔叠层时才追加后两段：没附魔的玩家仍然是 11 段旧包，
-- 老版本客户端仍能正常显示，不会因为多两个字段整包解析失败。
    if heldGlint ~= 0 or armorMask ~= 0 then
        fields[#fields + 1] = tostring(heldGlint)
        fields[#fields + 1] = tostring(armorMask)
    end
    local payload = table.concat(fields, "|")
    MCF_Invoke(SendScriptEvent, "MCF_PlayerPose", string.format("%q", payload),
        MCF_Target("_mcf_players"), true)
end
-- 发送端：拉弓阶段（4 = 弩已装填）
-- payload = "pid|stage"，例如 "10001|2"
function R.SendBowStage(pid, stage)
    if type(SendScriptEvent) ~= "function" then return false end
    local id = tonumber(pid)
    if id == nil or id == 0 then return false end
    local st = math.floor(tonumber(stage) or 0)
    if st < 0 then st = 0 end
    if st > 4 then st = 4 end
    local payload = tostring(id) .. "|" .. tostring(st)
    local ok, err = MCF_Invoke(SendScriptEvent, "MCF_BowStage",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
    if not ok then
        RLog("bow-stage send failed: pid=" .. tostring(id)
            .. " stage=" .. tostring(st) .. " err=" .. tostring(err))
    end
    return ok == true
end
-- 发送端：瞄准方向（手臂持弓跟随鼠标 -> 其他客户端看到同样的角度）
-- payload = "pid|dx|dy"，dx/dy 是单位化方向 ×AimDistance×1000 的整数
function R.SendBowAim(pid, dx, dy)
    if type(SendScriptEvent) ~= "function" then return false end
    local id = tonumber(pid)
    if id == nil or id == 0 then return false end
    local ax = math.floor(tonumber(dx) or 0)
    local ay = math.floor(tonumber(dy) or 0)
    if ax < -20000 then ax = -20000 end
    if ax > 20000 then ax = 20000 end
    if ay < -20000 then ay = -20000 end
    if ay > 20000 then ay = 20000 end
    local payload = tostring(id) .. "|" .. tostring(ax) .. "|" .. tostring(ay)
    local ok, err = MCF_Invoke(SendScriptEvent, "MCF_BowAim",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
    if not ok then
        RLog("bow-aim send failed: pid=" .. tostring(id)
            .. " d=" .. ax .. "," .. ay .. " err=" .. tostring(err))
    end
    return ok == true
end
-- 人物被删除：让其他端立刻移除 ghost（不用等 3 秒超时）
function R.SendGone(pid)
    pid = tonumber(pid)
    if pid == nil or type(SendScriptEvent) ~= "function" then return end
    MCF_Invoke(SendScriptEvent, "MCF_PlayerGone", string.format("%q", tostring(pid)),
        MCF_Target("_mcf_players"), true)
end
function R.SendPark(actor)
    if type(actor) ~= "table" or type(SendScriptEvent) ~= "function" then return end
    local pid = tonumber(actor.playerId)
    if pid == nil then return end
    local payload = table.concat({
        tostring(pid),
        string.format("%.2f", tonumber(actor.x) or 0),
        string.format("%.2f", tonumber(actor.y) or 0),
        tostring(actor.facing or 1),
        Clean(actor.animName or "idle"),
        Clean(actor.holdItem or ""),
        Clean(actor.skinId or ""),
    }, "|")
    MCF_Invoke(SendScriptEvent, "MCF_PlayerPark", string.format("%q", payload),
        MCF_Target("_mcf_players"), true)
end
-- 手持 / 护甲刚变化：立刻补一包姿态，不等下一个 2 帧周期。
-- _mcf_players 那边换手时通过 CallFramework("mcf_api_RefreshPose", pid) 调这里，
-- 保证"刚切换的物品"这一帧就发出去，不会让其他端多显示两帧旧物品。
function mcf_api_RefreshPose(pid)
    if type(MCFActors) ~= "table" then return false end
    local id = tonumber(pid)
    local actor = nil
    if type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(got) == "table" then actor = got end
    end
    if type(actor) ~= "table" and id ~= nil and MCFPlayers ~= nil
        and type(MCFPlayers.ActorOf) == "function" then
        local ok2, got2 = MCF_Invoke(MCFPlayers.ActorOf, id)
        if ok2 and type(got2) == "table" then actor = got2 end
    end
    if type(actor) ~= "table" then return false end
    if id ~= nil and tonumber(actor.playerId) ~= id then return false end
    R.SendPose(actor, true)
    return true
end
