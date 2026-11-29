-- rejoin：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_spawn -- 本机模块上下文
function __MCF_SCOPE.Actors.ReacquireControl() -- 只接管本机原人物，不修写共同生命状态
    if __MCF_SCOPE.Actors.IsObserver() then return false end
    if __MCF_SCOPE.State.controlled ~= nil then return false end
    local owner = __MCF_SCOPE.Actors.LocalClientIndex() -- 本机客户端槽号
    if owner == nil then return false end
    for i = 1, #__MCF_SCOPE.State.actors do
        local actor = __MCF_SCOPE.State.actors[i] -- 本机已重建的人物
        local pid = tonumber(actor.playerId) -- 稳定人物编号
        if pid and math.floor(pid / 10000) == owner and actor.isTestDummy ~= true
            and __MCF_SCOPE.Actors.IsAlive(actor) then
            __MCF_SCOPE.Actors.SetupControl()
            __MCF_SCOPE.Actors.SetControlled(actor)
            return __MCF_SCOPE.State.controlled == actor
        end
    end
    return false
end
function __MCF_SCOPE.Actors.RejoinSelfHeal() -- 有原人物记录时继续恢复，绝不重新分配身份
    local records = MCFPlayers.OwnedByClient() -- 本机原有记录
    if #records > 0 then
        __MCF_SCOPE.State.syncedFromData = false
        __MCF_SCOPE.State.autoSpawnDone = true
        __MCF_SCOPE.State.rejoin = nil
        return false
    end
    __MCF_SCOPE.State.spawnedOnce = false
    __MCF_SCOPE.State.autoSpawnDone = false
    __MCF_SCOPE.State.autoSpawnErr = nil
    return true
end
function __MCF_SCOPE.Actors.RejoinUpdate(frame)  -- 重进接管每帧驱动
    if __MCF_SCOPE.Actors.IsObserver() then return false end
-- 操控已在手：控制器待机（死亡解绑 / 再次重进时重新走流程）
    if __MCF_SCOPE.State.controlled ~= nil then
        if __MCF_SCOPE.State.rejoin ~= nil then __MCF_SCOPE.State.rejoin = nil end
        return
    end
-- 世界不在（对局结束 / 退回菜单 / 闪断）：什么都别做
    if __MCF_SCOPE.State.worldDead == true then return end
    local now = math.floor(tonumber(frame) or tonumber(__MCF_SCOPE.State.engineFrame) or 0)
    local rj = __MCF_SCOPE.State.rejoin
    if rj == nil then
        rj = { phase = "wait", waited = 0, tries = 0, nextTry = 0,
               rebuiltAgain = 0, healed = false, errLogged = false }
        __MCF_SCOPE.State.rejoin = rj
    end
-- 阶段 1：等世界能站人
    if rj.phase == "wait" then
        if not __MCF_SCOPE.Actors.IsReady() then __MCF_SCOPE.Actors.RefreshGrid() end
-- 网格晚就绪时碰撞接口还没注入：补一次，否则 Control 完全不认方块
        if __MCF_SCOPE.Actors.IsReady() and type(__MCF_SCOPE.Control.HasTerrain) == "function"
            and not __MCF_SCOPE.Control.HasTerrain() then
            __MCF_SCOPE.Actors.SetupControl()
        end
        rj.waited = rj.waited + 1
-- 兜底：最多等 8 秒。真等不到（没有方块的测试地形）也先把人物建出来，
-- 否则会让人永远不出生。
        local ready = __MCF_SCOPE.Actors.IsReady()
            and (__MCF_SCOPE.Actors.WorldReady() or rj.waited >= __MCF_SCOPE.REJOIN_WAIT_MAX)
        if ready then
            rj.phase = "rebuild"
            rj.nextTry = now
        elseif rj.waited % 50 == 0 then
-- 重进诊断：等世界就绪时打一次"为什么没就绪"
-- grid=网格布局 trusted=方块表可信标记 blocks=MCF方块数
            local diag = ""
            if type(__MCF_SCOPE.CallFramework) == "function" then
                local okD, info = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_WorldReadyDiag")
                if okD and type(info) == "table" then
                    diag = string.format(" grid=%s trusted=%s blocks=%s",
                        tostring(info.grid), tostring(info.trusted), tostring(info.blocks))
                end
            end
-- 日志精简：等待循环每 50 帧一条，新开局也会刷
-- （日志实锤），降为仅写 log.txt；阶段切换仍走 Emit 控制台。
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format("[MCF.Actors] rejoin: waiting world f=%d%s", rj.waited, diag))
            end
        end
        return
    end
-- 阶段 2：从 data 重建（不再一次定生死，节流重试）
    if rj.phase == "rebuild" then
-- 已经有人物（哪怕倒地）就绝不再重建：重复 Spawn 会跟记录撞车
        if #__MCF_SCOPE.State.actors > 0 then
            rj.phase = "watch"
            return
        end
        if now < (rj.nextTry or 0) then return end
        rj.nextTry = now + __MCF_SCOPE.REJOIN_RETRY_FRAMES
        local okCall = MCF_Invoke(__MCF_SCOPE.Actors.SyncFromData)
        if not okCall then
-- 重建过程抛了异常：记一条（只记第一次），按节流继续重试
            rj.tries = rj.tries + 1
            if not rj.errLogged then
                rj.errLogged = true
                __MCF_SCOPE.Emit("rejoin: rebuild raised an error, will retry")
            end
        elseif (__MCF_SCOPE.State.rejoinMine or 0) > 0 then
-- 本机人物建出来了：进看门狗阶段（Spawn 里已经 SetControlled，
-- 万一被 IsAlive 挡掉 —— 记录是倒地状态 —— 复活流程会接手）
            __MCF_SCOPE.State.syncedFromData = true
            rj.tries = 0
            rj.phase = "watch"
            __MCF_SCOPE.Emit(string.format("rejoin: rebuilt %d actor(s) (waited %d frames)",
                __MCF_SCOPE.State.rejoinMine, rj.waited))
            __MCF_SCOPE.Actors.ReacquireControl()
            return
        else
            rj.tries = rj.tries + 1
-- data 已经到了但一条都不是本机名下的（重连换了客户端槽位 /
-- 本局还没轮到自己出生）：重试不会有结果，3 次后就自愈，
-- 交还出生流水线重新给自己发人物（旧身体会留作远端 ghost）。
            if (__MCF_SCOPE.State.rejoinRecords or 0) > 0 and __MCF_SCOPE.WorldSerialNumber() > 0
                and rj.tries >= 3 and rj.tries < __MCF_SCOPE.REJOIN_RETRY_MAX
                and not __MCF_SCOPE.SpawnInFlight(now) then
                __MCF_SCOPE.Emit(string.format(
                    "rejoin: data present (%d records) but none mine (myClient=%s owners=%s), healing early",
                    __MCF_SCOPE.State.rejoinRecords, tostring(__MCF_SCOPE.RejoinMyClient()),
                    tostring(__MCF_SCOPE.State.rejoinOwners or "?")))
                __MCF_SCOPE.State.syncedFromData = true
                __MCF_SCOPE.Actors.RejoinSelfHeal()
                rj.phase = "watch"
                return
            end
            if rj.tries >= __MCF_SCOPE.REJOIN_RETRY_MAX and not __MCF_SCOPE.SpawnInFlight(now) then
-- 窗口用完还是没有人（data 一直没到）：自愈，交还给出生流水线兜底
                __MCF_SCOPE.State.syncedFromData = true
                __MCF_SCOPE.Actors.RejoinSelfHeal()
                rj.phase = "watch"
                return
            end
            if rj.tries % 5 == 0 then
                __MCF_SCOPE.Emit(string.format("rejoin: rebuild empty, try %d/%d records=%s",
                    rj.tries, __MCF_SCOPE.REJOIN_RETRY_MAX, tostring(__MCF_SCOPE.State.rejoinRecords)))
            end
        end
        return
    end
-- 阶段 3：看门狗（已同步，但操控还没回到手上）
-- 有人物没操控：重新接管自己名下的活人（每帧查一次，命中即收工）
    if #__MCF_SCOPE.State.actors > 0 then
        if __MCF_SCOPE.Actors.ReacquireControl() ~= true then
-- 接不上：每 2 秒打一次每个人物的判定明细，
-- 定位"人物在场却接不上操控"卡在哪一条（alive / owner / 假人）
            rj.diagTick = (rj.diagTick or 0) + 1
            if rj.diagTick % 50 == 1 then
                local myClient = __MCF_SCOPE.RejoinMyClient()
                for i = 1, #__MCF_SCOPE.State.actors do
                    local a = __MCF_SCOPE.State.actors[i]
                    local pid = tonumber(a.playerId)
                    __MCF_SCOPE.Emit(string.format(
                        "rejoin diag: actor id=%s pid=%s owner=%s alive=%s dead=%s aliveFlag=%s byIdOk=%s dummy=%s hp=%s vitalsDown=%s myClient=%d",
                        tostring(a.id), tostring(a.playerId),
                        tostring((pid ~= nil) and math.floor(pid / 10000) or "nil"),
                        tostring(__MCF_SCOPE.Actors.IsAlive(a)), tostring(a.dead),
                        tostring(a.alive),
                        tostring(__MCF_SCOPE.State.byId[a.id] == a),
                        tostring(a.isTestDummy == true),
                        tostring(a.health), tostring(a.vitalsDown), myClient))
                end
            end
        end
        return
    end
-- 一个人物都没有：
    if (__MCF_SCOPE.State.rejoinMine or 0) > 0 then
-- 明明重建出过却全没了（世界闪断被清）：重开重建窗口（限次防刷）
        if (rj.rebuiltAgain or 0) < __MCF_SCOPE.REJOIN_REBUILD_AGAIN_MAX then
            rj.rebuiltAgain = (rj.rebuiltAgain or 0) + 1
            __MCF_SCOPE.State.syncedFromData = false
            __MCF_SCOPE.State.spawnedFromRecord = false
            __MCF_SCOPE.State.rejoinMine = 0
            __MCF_SCOPE.State.joinFreezeFrames = nil
            rj.phase = "wait"
            rj.waited = 0
            __MCF_SCOPE.Emit("rejoin: actors lost after rebuild, reopening rebuild window")
        end
        return
    end
-- 重建从来没建出过本机人物：出生流水线收工了还没人 -> 自愈一次重新开闸
    if __MCF_SCOPE.State.syncedFromData == true and __MCF_SCOPE.State.autoSpawnDone == true
        and rj.healed ~= true and not __MCF_SCOPE.SpawnInFlight(now) then
        rj.healed = true
        __MCF_SCOPE.Actors.RejoinSelfHeal()
    end
end
