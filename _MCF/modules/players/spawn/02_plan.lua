-- plan：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_spawn -- 本机模块上下文
function __MCF_SCOPE.Actors.TryPlanSpawn()
    if __MCF_SCOPE.Actors.IsObserver() then return false end
    if __MCF_SCOPE.State.autoSpawnDone then return false end
    if not __MCF_SCOPE.State.syncedFromData and __MCF_SCOPE.OwnRecordInSharedData() then
        return false
    end
    local frame = tonumber(__MCF_SCOPE.State.engineFrame) or 0
    if not __MCF_SCOPE.FrameworkWorldReady() then
-- 诊断：世界迟迟不就绪时每 10 秒记一条（降为仅写 log.txt，
-- 这是等待循环，新开局也会刷；真正卡死时看 log.txt 就够）
        if __MCF_SCOPE.State.planWaitLog == nil or frame - __MCF_SCOPE.State.planWaitLog >= 250 then
            __MCF_SCOPE.State.planWaitLog = frame
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, "[MCF.Actors] spawn waiting: world not ready frame=" .. tostring(frame))
            else
                __MCF_SCOPE.Emit("spawn waiting: world not ready frame=" .. tostring(frame))
            end
        end
        return false
    end
-- 自然结构（村庄 / 房屋 / 矿井 / 遗迹）铺完之前不算出生点：
-- 结构还在铺时地表会继续变，那时的坐标可能落在还没建好的地面上。
    if not __MCF_SCOPE.NaturalStructuresDone() then
        if __MCF_SCOPE.State.naturalWaitLog == nil or frame - __MCF_SCOPE.State.naturalWaitLog >= 250 then
            __MCF_SCOPE.State.naturalWaitLog = frame
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, "[MCF.Actors] spawn waiting: natural structures not done frame=" .. tostring(frame))
            else
                __MCF_SCOPE.Emit("spawn waiting: natural structures not done frame=" .. tostring(frame))
            end
        end
        return false
    end
    if __MCF_SCOPE.State.planStartFrame == nil then __MCF_SCOPE.State.planStartFrame = frame end
    local myIndex = 0
    if type(GetLocalClientIndex) == "function" then
        local ok, idx = MCF_Invoke(GetLocalClientIndex)
        if ok and tonumber(idx) ~= nil then myIndex = math.floor(tonumber(idx)) end
    end
    if myIndex == 0 then
        local okPub, published = MCF_Invoke(__MCF_SCOPE.Actors.PublishSpawnPlan)
        if not okPub then
            __MCF_SCOPE.Emit("publish spawn plan failed: " .. tostring(published))
        end
    end
    if #__MCF_SCOPE.State.actors > 0 then
-- 本机已经有人物（读档恢复 / 上一局残留）：本局不再自动生成。
        if myIndex == 0 and __MCF_SCOPE.Actors.SpawnPlan() == nil
            and frame - __MCF_SCOPE.State.planStartFrame <= __MCF_SCOPE.SPAWN_PLAN_WAIT then
            return false
        end
        __MCF_SCOPE.State.autoSpawnDone = true
        return false
    end
-- 等太久：说明房主没写/网络没到，退回原来的"各自出生"，至少能玩
    if frame - __MCF_SCOPE.State.planStartFrame > __MCF_SCOPE.SPAWN_PLAN_WAIT then
        __MCF_SCOPE.Emit("spawn plan timeout, fallback to auto spawn")
        return __MCF_SCOPE.Actors.TryAutoSpawn()
    end
    local plan = __MCF_SCOPE.Actors.SpawnPlan()
-- 本机算过的那份计划缓存起来：避免 6 秒后每帧重算 / 重复打日志
    if plan == nil and type(__MCF_SCOPE.State.localSpawnPlan) == "table" then
        if tonumber(__MCF_SCOPE.State.localSpawnPlan.serial) == __MCF_SCOPE.WorldSerialNumber() then
            plan = __MCF_SCOPE.State.localSpawnPlan
        else
            __MCF_SCOPE.State.localSpawnPlan = nil
        end
    end
    if plan == nil and frame - __MCF_SCOPE.State.planStartFrame >= __MCF_SCOPE.SPAWN_PLAN_LOCAL_WAIT then
        local serial = __MCF_SCOPE.WorldSerialNumber()
        local entries = __MCF_SCOPE.SpawnPlanEntries(serial)
        if next(entries) ~= nil then
            plan = { serial = serial, frame = frame, entries = entries }
            __MCF_SCOPE.State.localSpawnPlan = plan
            __MCF_SCOPE.Emit("spawn plan absent, using local plan")
        end
    end
    if plan == nil then return false end
    if frame < (tonumber(plan.frame) or 0) then return false end
    local entry = plan.entries[tostring(myIndex)]
    if type(entry) == "table" and tonumber(entry.x) ~= nil and tonumber(entry.y) ~= nil then
-- 本机队伍还没同步时先不调用 TrySpawnAt：它每帧都会打一条失败日志。
-- 等队伍到了再生成（可能比计划帧晚一点，但至少能出生）。
        if __MCF_SCOPE.Actors.LocalTeamId() == nil then return false end
        __MCF_SCOPE.Emit(string.format("unified spawn: client=%d team=%s x=%.1f y=%.1f",
            myIndex, tostring(entry.team), tonumber(entry.x), tonumber(entry.y)))
        __MCF_SCOPE.Actors.TrySpawnAt(tonumber(entry.x), tonumber(entry.y))
        if #__MCF_SCOPE.State.actors > 0 or __MCF_SCOPE.State.pendingIdentity ~= nil
            or __MCF_SCOPE.State.spawnedOnce == true then
            __MCF_SCOPE.State.autoSpawnDone = true
            return true
        end
        return false
    end
-- 计划里没有我（中途加入 / 观战 / 写计划时我还没分队）：
-- 中途加入就按单人出生规则补一个，观战（无队伍）则继续等
-- —— 不能在这里直接标记 autoSpawnDone，否则后来选队的人永远不出生
    local teamId = __MCF_SCOPE.Actors.LocalTeamId()
    if teamId ~= nil then
-- 先用确定性点（全端同一公式），拿不到再退回随机分区
        local mine = __MCF_SCOPE.SpawnPlanEntries(__MCF_SCOPE.WorldSerialNumber())[tostring(myIndex)]
        if type(mine) == "table" and tonumber(mine.x) ~= nil then
            __MCF_SCOPE.Emit(string.format("spawn plan missing my entry, using local point x=%.1f y=%.1f",
                tonumber(mine.x), tonumber(mine.y)))
            __MCF_SCOPE.Actors.TrySpawnAt(tonumber(mine.x), tonumber(mine.y))
            if #__MCF_SCOPE.State.actors > 0 or __MCF_SCOPE.State.pendingIdentity ~= nil
                or __MCF_SCOPE.State.spawnedOnce == true then
                __MCF_SCOPE.State.autoSpawnDone = true
                return true
            end
            return false
        end
        __MCF_SCOPE.Emit("spawn plan missing my entry, spawning by zone fallback")
        return __MCF_SCOPE.Actors.TryAutoSpawn()
    end
    return false
end
-- Ctrl+K 自杀：连按 3 次（警告 -> 确认 -> 执行）
__MCF_SCOPE.SUICIDE_HINT = "MCFP_SUICIDE_HINT"
__MCF_SCOPE.SUICIDE_HINT_FRAMES = 125
function __MCF_SCOPE.SuicideWithScreen(fn)
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local ok, err = MCF_Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return ok, err
end
function __MCF_SCOPE.Actors.SuicideHintSet(text)
    if text == nil then
        __MCF_SCOPE.State.suicideHintText = nil
        return __MCF_SCOPE.SuicideWithScreen(function()
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", __MCF_SCOPE.SUICIDE_HINT)
            end
        end)
    end
    if __MCF_SCOPE.State.suicideHintText == text then return true end
    __MCF_SCOPE.State.suicideHintText = text
    return __MCF_SCOPE.SuicideWithScreen(function()
        local exists = false
        if type(ControlExists) == "function" then
            local ok, has = MCF_Invoke(ControlExists, "", __MCF_SCOPE.SUICIDE_HINT)
            exists = (ok and has == true)
        end
        if exists then
            if type(SetControlText) == "function" then
                MCF_Invoke(SetControlText, "", __MCF_SCOPE.SUICIDE_HINT, text)
            end
        else
            if type(AddTextControl) == "function" then
                MCF_Invoke(AddTextControl, "", __MCF_SCOPE.SUICIDE_HINT, text,
                    (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0,
                    { x = 100, y = 150, z = 0 }, false, "Normal")
            end
            if type(SetControlColour) == "function" and type(Colour) == "function" then
                local okCol, col = MCF_Invoke(Colour, 255, 90, 90, 255)
                if okCol and col ~= nil then
                    MCF_Invoke(SetControlColour, "", __MCF_SCOPE.SUICIDE_HINT, col)
                end
            end
        end
    end)
end
-- 处理一次 Ctrl+K：stage 0->1 警告，1->2 确认，2->执行
function __MCF_SCOPE.Actors.HandleSuicideKey()
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) then
        __MCF_SCOPE.State.suicideStage = 0
        __MCF_SCOPE.State.suicideUntil = nil
        MCF_Invoke(__MCF_SCOPE.Actors.SuicideHintSet, nil)
        return false
    end
    local frame = tonumber(__MCF_SCOPE.State.sharedFrame)
        or tonumber(__MCF_SCOPE.State.engineFrame) or 0
    local stage = tonumber(__MCF_SCOPE.State.suicideStage) or 0
    if stage >= 2 then
-- 正式执行。★ 只有请求真的发出去了才清 stage：
-- 以前不管 SendHit 成功与否都把 stage 归零，于是"共同记录还没建好 / 网络未就绪"
-- 这一类失败被吞掉后，玩家看到的是提示消失、人却没死，得从第一段重新按三下。
-- 现在失败就留在 stage 2 并给提示续期，下次 Ctrl+K 直接重试。
        local pid = tonumber(actor.playerId) or tonumber(actor.id)
        local sent = false
        if pid ~= nil and MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.SendHit) == "function" then
            local okSend, done = MCF_Invoke(MCFPlayers.Vitals.SendHit, pid, 1000, "suicide", frame, 0)
            sent = (okSend == true and done == true)
        end
        if sent then
            __MCF_SCOPE.State.suicideStage = 0
            __MCF_SCOPE.State.suicideUntil = nil
            __MCF_SCOPE.Emit("suicide executed: pid=" .. tostring(pid))
            return true
        end
        __MCF_SCOPE.State.suicideUntil = frame + __MCF_SCOPE.SUICIDE_HINT_FRAMES
        __MCF_SCOPE.Emit("suicide send failed, stay at stage 2: pid=" .. tostring(pid))
        return true
    end
    stage = stage + 1
    __MCF_SCOPE.State.suicideStage = stage
    __MCF_SCOPE.State.suicideUntil = frame + __MCF_SCOPE.SUICIDE_HINT_FRAMES
-- 提示控件不在输入回调里建：只改状态，OnUpdate（本机显示帧）负责画
    __MCF_SCOPE.Emit("suicide warning stage " .. tostring(stage))
    return true
end
-- 测试假人（Ctrl+C）
 __MCF_SCOPE.Actors.dummies = __MCF_SCOPE.Actors.dummies or {}
-- 鼠标附近既有的假人（用来实现"再按一次删掉它"）
function __MCF_SCOPE.Actors.NearestDummy(maxDist)
    if MCFActors == nil or type(__MCF_SCOPE.State.actors) ~= "table" then return nil end
    local mx, my = __MCF_SCOPE.Actors.MouseWorldRaw()
    local best, bestD = nil, nil
    for i = 1, #__MCF_SCOPE.State.actors do
        local a = __MCF_SCOPE.State.actors[i]
        if type(a) == "table" and a.isTestDummy == true then
            local d = 0
            if mx ~= nil and my ~= nil then
                local dx, dy = (a.x or 0) - mx, (a.y or 0) - my
                d = math.sqrt(dx * dx + dy * dy)
            end
            if maxDist == nil or d <= maxDist then
                if bestD == nil or d < bestD then best, bestD = a, d end
            end
        end
    end
    return best
end
-- 删掉一个假人（背包记录一并清掉，避免 data 里越积越多）
function __MCF_SCOPE.Actors.RemoveDummy(actor)
    if type(actor) ~= "table" or actor.isTestDummy ~= true then return false end
    local pid = actor.playerId
    local id = actor.id
-- 先销毁人物，再清记录：Actors.Remove 会顺手写一次 Save（online=false），
-- 记录还在这两步都走得通，不会留下半条。
    __MCF_SCOPE.Actors.dummies[pid or -1] = nil
    local removed = __MCF_SCOPE.Actors.Remove(id)
    if pid ~= nil and MCFPlayers ~= nil
        and type(MCFPlayers.ForgetPlayer) == "function" then
        if MCFNet ~= nil and type(MCFNet.SharedCall) == "function" then
            MCF_Invoke(MCFNet.SharedCall, MCFPlayers.ForgetPlayer, pid)
        end
        MCF_Invoke(MCFPlayers.ForgetPlayer, pid)
    end
    __MCF_SCOPE.Emit("test dummy removed: id=" .. tostring(id) .. " pid=" .. tostring(pid))
    return removed
end
-- 引擎的 data 每个脚本各一份，MCFNet 又在脚本内部把它分成两张表：
-- · 本机预测副本 N.LocalRoot() —— 普通调用（Register / EnsureRecord /
-- ForgetPlayer / NextActorId / AddItem ...）读写的都是它；
-- · 共同 data —— 只有 N.SharedCall 内部才切过去。
-- 预测副本，共同 data 里根本没有这个 playerId。于是：
-- · 表现层看起来一切正常：MCFActors.List 里有他、血条也在（读预测副本）；
-- · 命中结算却必然失败：MCF_PlayerVitalsHit -> V.OnHit ->
-- N.Canonical(pid) == nil -> type(target) ~= "table" -> return false，
-- 伤害被**静默丢弃**，连 "hit drop norecord" 都不会打
-- （那句日志在内层 oldHit 里，外层根本没走到）。
-- 用户看到的就是"打假人有挥刀动作、掉不了血，怎么打都打不死"。
-- 所以身份分配 / 生成 / 注册这三段必须包进 MCFNet.SharedCall：
-- 预测副本和共同 data 同时拥有这条记录，命中 / 死亡 / 掉落才走得通。
function __MCF_SCOPE.SpawnDummyInShared(teamId, x, y)
-- 身份：和真人同一条路径（PlanSpawn 内部走共享计数器 + 绝对 teamId 号段）
    local playerId, actorId, absTeamId = nil, nil, nil
    if type(MCFPlayers.PlanSpawn) == "function" then
        local okPlan, a, b, c = MCF_Invoke(MCFPlayers.PlanSpawn)
        if okPlan then playerId, actorId, absTeamId = a, b, c end
    end
    if playerId == nil then
-- PlanSpawn 不可用（物品/玩家模块没就绪）：退回本机分配，保证还能测
        actorId = __MCF_SCOPE.Actors.NextActorId()
        playerId = actorId
    end
    local unit = __MCF_SCOPE.Actors.Unit()
    local spawnY = (y or 0) + __MCF_SCOPE.Config.spawnLift * unit
-- Actors.Spawn 内部会无条件调用 SetControlled(新人物)（给 Ctrl+B 用的）。
-- 假人走同一条路，如果不先存下原来的操控对象，镜头和 WASD 会直接
-- 跳到假人身上 —— 这也是"假人和真人不一致"的第一类假象。
-- 同时把 spawnedOnce 存下来：Spawn 里会把它改掉，真人就再也按不出 Ctrl+B。
    local prevControlled = __MCF_SCOPE.State.controlled
    local prevSpawnedOnce = __MCF_SCOPE.State.spawnedOnce
    local prevPendingIdentity = __MCF_SCOPE.State.pendingIdentity
    local prevBoundTeamId = __MCF_SCOPE.State.boundTeamId
    local actor = __MCF_SCOPE.Actors.Spawn(x, spawnY, {
        id = actorId,
        playerId = playerId,
        absTeamId = absTeamId,
        teamId = teamId,
        skin = "steve",
    })
-- 无论成功与否，先把"本局已生成"这套状态还原，真实玩家的 Ctrl+B 不受影响
    __MCF_SCOPE.State.spawnedOnce = prevSpawnedOnce
    __MCF_SCOPE.State.pendingIdentity = prevPendingIdentity
    __MCF_SCOPE.State.boundTeamId = prevBoundTeamId
    if actor == nil then
        __MCF_SCOPE.Emit("dummy spawn failed: Actors.Spawn returned nil")
        return nil
    end
-- 标记：物理里不吃本机输入；清理时只删这一类
    actor.isTestDummy = true
    actor.externalDriven = true
    if MCFPlayers ~= nil and type(MCFPlayers.Register) == "function" then
        local okReg, rec = MCF_Invoke(MCFPlayers.Register, actor, absTeamId)
        if not okReg then
            __MCF_SCOPE.Emit("test dummy register failed: pid=" .. tostring(playerId))
        elseif type(rec) == "table" then
            rec.isTestDummy = true
        end
    end
    if type(actor.SetHold) == "function" then
        MCF_Invoke(actor.SetHold, actor, "", nil, 0, nil)
    end
-- 操控权交回给原来的真人（没有真人时就不接管任何人）
    if prevControlled ~= nil and prevControlled ~= actor then
        MCF_Invoke(__MCF_SCOPE.Actors.SetControlled, prevControlled)
    else
        __MCF_SCOPE.State.controlled = nil
    end
-- 记录到本机假人表（清理用）
    if playerId ~= nil then __MCF_SCOPE.Actors.dummies[playerId] = actor end
-- 广播位置：别的端也能看见这个假人（走和真人相同的 pose 流）
    if MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.SendPose) == "function" then
        MCF_Invoke(MCFPlayers.Remote.SendPose, actor, true)
    end
    __MCF_SCOPE.Emit(string.format(
        "test dummy spawned: id=%s pid=%s abs=%s at=%.1f,%.1f",
        tostring(actor.id), tostring(actor.playerId),
        tostring(actor.absTeamId), actor.x, actor.y))
    return { playerId = playerId, actor = actor }
end
-- 测试假人（Ctrl+C）：校验 -> 敌队 -> 在共同存储里生成
function __MCF_SCOPE.Actors.SpawnTestDummy()
    if MCFPlayers == nil then return nil end
    if __MCF_SCOPE.DummyKeysAllowed() ~= true then
        __MCF_SCOPE.Emit("test dummy refused: multiplayer or unsupported mode")
        return nil
    end
    if MCFPlayers.Vitals ~= nil
        and MCFPlayers.Vitals.settings ~= nil
        and MCFPlayers.Vitals.settings.testDummyEnabled == false then
        return nil
    end
    local x, y = __MCF_SCOPE.Actors.MouseWorld()
    if x == nil or y == nil then
        __MCF_SCOPE.Emit("dummy spawn failed: mouse world position unavailable")
        return nil
    end
    local teamId = __MCF_SCOPE.Actors.LocalTeamId()
    if type(teamId) == "number" then
        local sides = tonumber(MAX_SIDES) or 100
        local enemyTeam
        if (teamId % sides) == ((teamId + 1) % sides) then
            enemyTeam = teamId - 1
        else
            enemyTeam = teamId + 1
        end
        __MCF_SCOPE.Emit(string.format("dummy team: local=%d enemy=%d", teamId, enemyTeam))
        teamId = enemyTeam
    end
    local result = nil
    if MCFNet ~= nil and type(MCFNet.SharedCall) == "function" then
        local okShared, got = MCF_Invoke(MCFNet.SharedCall,
            __MCF_SCOPE.SpawnDummyInShared, teamId, x, y)
        if okShared then
            result = got
        else
            __MCF_SCOPE.Emit("test dummy shared spawn failed: " .. tostring(got))
        end
    else
        result = __MCF_SCOPE.SpawnDummyInShared(teamId, x, y)
    end
    if type(result) ~= "table" or result.actor == nil then return nil end
-- 共同记录立刻刷新到预测副本：本机血条 / IsAlive / 命中判定下一帧就读得到
    if MCFNet ~= nil and type(MCFNet.Refresh) == "function" then
        MCF_Invoke(MCFNet.Refresh)
    end
    return result.actor
end
-- 身份广播（Ctrl+B 触发）
function __MCF_SCOPE.Actors.BroadcastIdentity(playerId, absTeamId, teamId, x, y)
-- 配置开关（Settings.PlayerSync.broadcastMessage = false 时只发状态包）
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.PlayerSync) == "table"
        and __MCF_SCOPE.Settings.PlayerSync.broadcastMessage == false then
        return false
    end
    local pid = tonumber(playerId)
    local abs = tonumber(absTeamId)
    local tid = tonumber(teamId)
    local line = string.format(
        "player identity: absTeamId=%s teamId=%s playerId=%s at %.1f,%.1f",
        tostring(abs or "-"), tostring(tid or "-"), tostring(pid or "-"),
        tonumber(x) or 0, tonumber(y) or 0)
-- 本机先显示一次（发送端不会收到自己发的脚本事件时也有反馈）
    __MCF_SCOPE.Emit(line)
    if type(SendScriptEvent) ~= "function" then return false end
    local payload = string.format("%s|%s|%s|%.1f|%.1f",
        tostring(pid or ""), tostring(abs or ""), tostring(tid or ""),
        tonumber(x) or 0, tonumber(y) or 0)
    local ok = MCF_Invoke(SendScriptEvent, "MCF_PlayerAnnounce",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
    return ok == true
end
-- 真正创建人物（所有端都会执行到这里，参数一致 => 结果一致）
-- opts：{ id = 复用的 actorId, absTeamId = 绝对 teamId }（可省略）
function __MCF_SCOPE.Actors.SpawnAt(x, y, teamId, opts)
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil then return nil end
    teamId = tonumber(teamId)
    opts = (type(opts) == "table") and opts or {}
    opts.teamId = teamId
    local actor = __MCF_SCOPE.Actors.Spawn(x, y, opts)
    if actor ~= nil and teamId ~= nil then
        actor.teamId = math.floor(teamId)
    end
    return actor
end
-- 重进接管控制器（重写）
-- 旧实现是一次性的：进图后等世界就绪，调一次 SyncFromData，不管有没有重建
-- 出人物都把 State.syncedFromData 置 true 收工。只要那一帧没建成（data 还没
-- 同步到 / 记录坐标非法 / All 调用失败 / 调用抛异常），以后就永远不再重试；
-- 兜底的自动出生又被 HasSpawnedThisMatch（data 里记录还是 online）拦死 ——
-- 最终表现就是"统一加载能玩，退出重进后控制不了人物"。
-- 现在改成自愈式三阶段（Actors.RejoinUpdate，每个物理帧驱动）：
-- wait 等世界能站人（网格 + 方块就绪，最多 8 秒）
-- rebuild 从 data 重建本机人物；没建成按 1 秒节流重试（不再一次定生死）
-- watch 看门狗：有人物没操控 -> 把操控接回自己名下的活人；
-- 人物全丢了 -> 重开重建窗口；出生流水线收工还没人 -> 自愈兜底
__MCF_SCOPE.REJOIN_WAIT_MAX = 200  -- 等世界就绪的帧数上限（25fps 下约 8 秒）
__MCF_SCOPE.REJOIN_RETRY_FRAMES = 25  -- 重建重试间隔（1 秒）
__MCF_SCOPE.REJOIN_RETRY_MAX = 20  -- 重建最多重试次数（窗口约 20 秒）
__MCF_SCOPE.REJOIN_REBUILD_AGAIN_MAX = 4  -- "重建过又全丢了"最多重开几次窗口
-- 出生请求是否还在途中：广播已发出、事件回环还没建出人物的
-- 这段窗口里，任何自愈都必须让路 —— 自愈会重开出生流水线（autoSpawnDone
-- spawnedOnce=false），TryPlanSpawn 立刻再广播一个新 pid，旧事件回环又被
-- "已有人物"跳过创建、但记录已被 EnsureRemoteRecord 建出并置 online，
-- 于是凭空多出一串没人认领的记录（别的端为它们建 ghost、超时后停放成
-- 永久假人）。实锤日志：统一开局连续广播 pid=10001/10002/10003。
function __MCF_SCOPE.SpawnInFlight(now)  -- 出生请求在途判定
    if __MCF_SCOPE.State.pendingIdentity == nil then return false end
    local at = tonumber(__MCF_SCOPE.State.pendingIdentityAt) or 0
    return (tonumber(now) or 0) - at < 250  -- 10 秒宽限（正常事件回环只要几帧）
end
-- 重进接管状态复位（OnStart / 世界恢复时调用）
function __MCF_SCOPE.Actors.RejoinReset()  -- 重进接管状态复位
    __MCF_SCOPE.State.rejoin = nil
    __MCF_SCOPE.State.rejoinMine = 0
    __MCF_SCOPE.State.rejoinRecords = 0
    __MCF_SCOPE.State.rejoinOwners = ""
    return true
end
-- 看门狗：把操控权接回"本机名下的活人"
