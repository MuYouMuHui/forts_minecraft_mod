-- world：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
function __MCF_SCOPE.Actors.UpSign()
    local forced = __MCF_SCOPE.Config.forceUpSign
    if forced == 1 or forced == -1 then
        __MCF_SCOPE.State.upSign = forced
        __MCF_SCOPE.Control.UpSign = forced
        return forced
    end
    local s = __MCF_SCOPE.State.upSign
    if s == 1 or s == -1 then return s end
-- 探测限频：WorldToScreen 依赖镜头状态，镜头没好之前每帧白问没意义
    local frame = tonumber(__MCF_SCOPE.State.frameCounter) or 0
    local last = __MCF_SCOPE.State.upSignProbeFrame
    if last ~= nil and (frame - last) < 25 then
        __MCF_SCOPE.Control.UpSign = -1
        return -1
    end
    __MCF_SCOPE.State.upSignProbeFrame = frame
    local probe = __MCF_SCOPE.Actors.DetectUpSign()
    if probe ~= nil then
        __MCF_SCOPE.State.upSign = probe
        __MCF_SCOPE.Control.UpSign = probe
        __MCF_SCOPE.Emit("upSign probe: world +y is screen " .. (probe > 0 and "UP" or "DOWN")
            .. " (physics + part placement follow this)")
        return probe
    end
    if not __MCF_SCOPE.State.upSignWarned then
        __MCF_SCOPE.State.upSignWarned = true
        __MCF_SCOPE.Emit("upSign probe unavailable yet, using temporary -1")
    end
    __MCF_SCOPE.Control.UpSign = -1
    return -1
end
-- 每个部件的 InitialSize（和 effects/part_common.lua 的公式一致）
-- 只用于排错对比：日志里打出来，和特效文件里算出来的值对一下
function __MCF_SCOPE.Actors.EffectSizes()
    return __MCF_SCOPE.Skin.EffectSizes()
end
-- 鼠标的世界坐标（只问引擎）
-- 引擎只给屏幕坐标，ScreenToWorld 换成世界坐标
function __MCF_SCOPE.Actors.MouseWorldRaw()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, screen = MCF_Invoke(GetMousePos)
    if not ok or type(screen) ~= "table" then return nil, nil end
    if type(ScreenToWorld) ~= "function" then return nil, nil end
    local ok2, world = MCF_Invoke(ScreenToWorld, screen)
    if not ok2 or type(world) ~= "table" then return nil, nil end
    local x = tonumber(world.x)
    local y = tonumber(world.y)
    if x == nil or y == nil then return nil, nil end
-- 范围校验（拿得到世界范围才校验，拿不到就放行）
    local ext = __MCF_SCOPE.Actors.WorldExtents()
    if ext ~= nil then
        local padX = (ext.MaxX - ext.MinX) * 0.5 + 50
        local padY = (ext.MaxY - ext.MinY) * 0.5 + 50
        if x < ext.MinX - padX or x > ext.MaxX + padX
            or y < ext.MinY - padY or y > ext.MaxY + padY then
            if not __MCF_SCOPE.State.warnedOutOfRange then
                __MCF_SCOPE.State.warnedOutOfRange = true
                __MCF_SCOPE.Emit(string.format(
                    "mouse world position out of range (%.0f, %.0f), spawn ignored", x, y))
            end
            return nil, nil
        end
    end
    return x, y
end
-- 世界范围（MinX/MaxX/MinY/MaxY）；拿不到返回 nil
function __MCF_SCOPE.Actors.WorldExtents()
    if type(GetWorldExtents) ~= "function" then return nil end
    local ok, ext = MCF_Invoke(GetWorldExtents)
    if not ok or type(ext) ~= "table" then return nil end
    local minX = tonumber(ext.MinX or ext.minX)
    local maxX = tonumber(ext.MaxX or ext.maxX)
    local minY = tonumber(ext.MinY or ext.minY)
    local maxY = tonumber(ext.MaxY or ext.maxY)
    if minX == nil or maxX == nil or minY == nil or maxY == nil then return nil end
    if maxX <= minX or maxY <= minY then return nil end
    return { MinX = minX, MaxX = maxX, MinY = minY, MaxY = maxY }
end
-- 鼠标所在格：世界坐标 -> 问框架换算成格
-- 返回 { col, row } 或 nil
function __MCF_SCOPE.Actors.MouseCell()
    local x, y = __MCF_SCOPE.Actors.MouseWorldRaw()
    if x == nil then return nil end
    local cell = __MCF_SCOPE.CallFramework("mcf_api_CellFromWorld", x, y)
    if type(cell) == "table" and cell.col ~= nil and cell.row ~= nil then
        return { col = tonumber(cell.col), row = tonumber(cell.row) }
    end
    return nil
end
-- 鼠标所在格 -> 世界坐标（优先问框架；问不到再用引擎鼠标世界坐标）
function __MCF_SCOPE.Actors.MouseWorld()
-- 1) 框架：鼠标格 -> 格中心世界坐标
    local cell = __MCF_SCOPE.Actors.MouseCell()
    if type(cell) == "table" and cell.col ~= nil and cell.row ~= nil then
        local w = __MCF_SCOPE.CallFramework("mcf_api_WorldFromCell", cell.col, cell.row)
        if type(w) == "table" and w.x ~= nil then
            return tonumber(w.x), tonumber(w.y), tonumber(cell.col), tonumber(cell.row)
        end
    end
-- 2) 兜底：引擎的鼠标世界坐标
-- 本模组依赖 MCF 框架，正常路径走上面那条；走到这里说明框架没响应，
-- 或者鼠标落在格子范围之外（框架的 CellFromWorld 会返回失败）。
    local rawX, rawY = __MCF_SCOPE.Actors.MouseWorldRaw()
    if rawX ~= nil then
        if not __MCF_SCOPE.State.warnedNoFramework then
            __MCF_SCOPE.State.warnedNoFramework = true
            __MCF_SCOPE.Emit("warning: mouse not on a grid cell, using raw world position")
        end
        return rawX, rawY, nil, nil
    end
    return nil, nil, nil, nil
end
-- 生成 / 销毁
-- 坐标是否在世界范围内（拿不到范围时不拦截，避免误伤）
function __MCF_SCOPE.Actors.InWorldBounds(x, y)
    local n1 = tonumber(x)
    local n2 = tonumber(y)
    if n1 == nil or n2 == nil then return false end
-- NaN / inf
    if n1 ~= n1 or n2 ~= n2 then return false end
    local ext = __MCF_SCOPE.Actors.WorldExtents()
    if ext == nil then return true end
    local padX = (ext.MaxX - ext.MinX) * 0.5 + 50
    local padY = (ext.MaxY - ext.MinY) * 0.5 + 50
    return n1 >= ext.MinX - padX and n1 <= ext.MaxX + padX
        and n2 >= ext.MinY - padY and n2 <= ext.MaxY + padY
end
-- 分配人物编号：优先走 MCFPlayers 的共享计数器（data.mcfPlayers.nextId），
-- 拿不到 data / 玩家模块时退回本机 State.nextId。
function __MCF_SCOPE.Actors.NextActorId()
    if MCFPlayers ~= nil and type(MCFPlayers.NextActorId) == "function" then
        local ok, id = MCF_Invoke(MCFPlayers.NextActorId)
        if ok and type(id) == "number" and id >= 1 then return id end
    end
    local id = __MCF_SCOPE.State.nextId
    __MCF_SCOPE.State.nextId = id + 1
    return id
end
-- 生成人物
-- x, y 世界坐标（脚底中心）
function __MCF_SCOPE.Actors.Spawn(x, y, opts)
    if __MCF_SCOPE.Actors.IsObserver and __MCF_SCOPE.Actors.IsObserver() then return nil end
-- 生成前先确认碰撞缓存对应最新方块版本（刚挖/刚放的格子）
    __MCF_SCOPE.Actors.SyncSolidCache()
-- 双保险：就算调用方直接传了野坐标，也不生成到地图外
    if not __MCF_SCOPE.Actors.InWorldBounds(x, y) then
        __MCF_SCOPE.Emit(string.format(
            "spawn rejected: position (%.0f, %.0f) is outside the world",
            tonumber(x) or 0, tonumber(y) or 0))
        return nil
    end
    if #__MCF_SCOPE.State.actors >= __MCF_SCOPE.Config.maxActors then
        local victim = nil
        for i = 1, #__MCF_SCOPE.State.actors do
            local a = __MCF_SCOPE.State.actors[i]
            if a.isTestDummy == true then victim = a; break end
        end
        if victim == nil then
            for i = 1, #__MCF_SCOPE.State.actors do
                local a = __MCF_SCOPE.State.actors[i]
                if a ~= __MCF_SCOPE.State.controlled then victim = a; break end
            end
        end
        if victim ~= nil then
            __MCF_SCOPE.Emit("actor limit reached, recycling id " .. tostring(victim.id))
            if victim.isTestDummy == true then
                __MCF_SCOPE.Actors.RemoveDummy(victim)
            else
                __MCF_SCOPE.Actors.Remove(victim.id)
            end
        end
    end
    opts = opts or {}
    opts.x = x
    opts.y = y
    opts.skin = opts.skin or __MCF_SCOPE.Skin.DEFAULT  -- 默认模型 id
    opts.unit = opts.unit or __MCF_SCOPE.Actors.Unit()
    opts.upSign = opts.upSign or __MCF_SCOPE.Actors.UpSign()
    local actor = __MCF_SCOPE.Actor.New(opts)
-- 头部追鼠标 / 朝向规则的可调参数（全部来自 config.lua，经 Config 表转进来）
    actor.aimEnabled = (__MCF_SCOPE.Config.headFollow ~= false)
    actor.lookUpMax = __MCF_SCOPE.Config.lookUpMax
    actor.lookDownMax = __MCF_SCOPE.Config.lookDownMax
    actor.headTurnSpeed = __MCF_SCOPE.Config.headTurnSpeed
    actor.flipDeadzone = __MCF_SCOPE.Config.headFlipDeadzone
    actor.flipDelay = __MCF_SCOPE.Config.headFlipDelay
    actor.mirrorHead = (__MCF_SCOPE.Config.headMirror ~= false)
    actor.facingFromMouse = (__MCF_SCOPE.Config.facingFromMouse ~= false)
-- 人物编号：默认走共享计数器（data.mcfPlayers.nextId）。
    local wantId = math.floor(tonumber(opts.id) or 0)
    if wantId >= 1 and __MCF_SCOPE.State.byId[wantId] == nil then
        actor.id = wantId
        if (__MCF_SCOPE.State.nextId or 1) <= wantId then __MCF_SCOPE.State.nextId = wantId + 1 end
    else
        actor.id = __MCF_SCOPE.Actors.NextActorId()
    end
-- 恢复 / 广播带来的稳定玩家键：显式指定时直接采用，
-- 避免 Register 再按 clientIndex*10000+actor.id 推出另一个键。
    local wantPid = math.floor(tonumber(opts.playerId) or 0)
    if wantPid >= 1 then actor.playerId = wantPid end
    __MCF_SCOPE.State.actors[#__MCF_SCOPE.State.actors + 1] = actor
    __MCF_SCOPE.State.byId[actor.id] = actor
    __MCF_SCOPE.State.spawnCount = __MCF_SCOPE.State.spawnCount + 1
-- 玩家数据 / 背包：生成时登记；同一个 actor id 重进保留原背包。
    if MCFPlayers ~= nil and MCFPlayers.Register ~= nil then
        local rec = MCFPlayers.Register(actor, opts.absTeamId)
        if rec ~= nil then
            actor.absTeamId = rec.absTeamId
-- 当前手持工具栏索引也属于实体状态，来自 data（重进时恢复）
            actor.hotbarIndex = opts.hotbarIndex or rec.hotbarIndex or 1
        end
    end
    actor.bornSec = __MCF_SCOPE.State.nowSec
    actor:Play("idle")
    actor:Tick(0, __MCF_SCOPE.State.nowSec)
-- 新生成的人物自动接管 WASD（同一时刻只操控一个人）
    __MCF_SCOPE.Actors.SetupControl()
    __MCF_SCOPE.Actors.SetControlled(actor)
-- 摆姿态要在 SetControlled 之后：落地吸附会改 y
    actor:UpdateState(0, __MCF_SCOPE.State.nowSec)
    actor:ApplyPose(__MCF_SCOPE.State.nowSec, 0)
    __MCF_SCOPE.Emit(string.format(
        "spawned actor id=%s at %.1f,%.1f (cell %.2f,%.2f) unit=%s actors=%d",
        tostring(actor.id), actor.x, actor.y,
        actor.x / actor.unit, actor.y / actor.unit,
        tostring(actor.unit), #__MCF_SCOPE.State.actors))
    return actor
end
function __MCF_SCOPE.Actors.Remove(id)
    local actor = __MCF_SCOPE.State.byId[id]
    if actor == nil then return false end
    if MCFPlayers ~= nil and MCFPlayers.Save ~= nil then
        MCFPlayers.Save(actor, __MCF_SCOPE.State.tickCount)
        local rec = MCFPlayers.Record(actor)
        if rec ~= nil then rec.online = false end
    end
-- 背包正显示这个人：不管他是不是“当前操控”，删了就先关界面。
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil and MCFPlayers.UI.visible
        and type(MCFPlayers.UI.IsShowing) == "function"
        and MCFPlayers.UI.IsShowing(actor) then
        MCF_Invoke(MCFPlayers.UI.Close)
    end
-- 删掉的正好是被操控的人：解除操控，并把按下的键清掉，
-- 否则会一直拿一个已销毁的对象跑物理
    if __MCF_SCOPE.State.controlled == actor then
        __MCF_SCOPE.State.controlled = nil
        __MCF_SCOPE.Control.Clear()
        __MCF_SCOPE.Actors.ReleaseCamera()
        if __MCF_SCOPE.State.skinPanel.built then __MCF_SCOPE.Actors.SkinPanelRefresh() end
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
            MCF_Invoke(MCFPlayers.UI.Close)
        end
    end
    actor:Destroy()
    __MCF_SCOPE.State.byId[id] = nil
-- 远端表现层：告诉其他端立刻移除这个人的 ghost（不用等 3 秒超时）
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and actor.playerId ~= nil then
        MCF_Invoke(MCFPlayers.Remote.SendGone, actor.playerId)
    end
    for i = #__MCF_SCOPE.State.actors, 1, -1 do
        if __MCF_SCOPE.State.actors[i] == actor then
            table.remove(__MCF_SCOPE.State.actors, i)
        end
    end
    return true
end
function __MCF_SCOPE.Actors.RemoveAll()
    for i = #__MCF_SCOPE.State.actors, 1, -1 do
        local actor = __MCF_SCOPE.State.actors[i]
        actor:Destroy()
        __MCF_SCOPE.State.actors[i] = nil
    end
    __MCF_SCOPE.State.actors = {}
    __MCF_SCOPE.State.byId = {}
    __MCF_SCOPE.State.controlled = nil
    __MCF_SCOPE.Control.Clear()
    __MCF_SCOPE.Actors.ReleaseCamera()
-- 远端 ghost 也一起清（换局 / 世界销毁时各端都会走这里，不需要广播）
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.Clear)
    end
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
        MCF_Invoke(MCFPlayers.UI.Close)
    end
    return true
end
function __MCF_SCOPE.Actors.Get(id)
    return __MCF_SCOPE.State.byId[id]
end
-- 按**稳定玩家编号**（playerId = 客户端号 * 10000 + actor id）找本端活着的人物。
function __MCF_SCOPE.Actors.ByPlayerId(pid)
    local want = tonumber(pid)
    if want == nil then return nil end
    local actors = __MCF_SCOPE.State.actors
    for i = 1, #actors do
        local a = actors[i]
        if type(a) == "table" and tonumber(a.playerId) == want then return a end
    end
    return nil
end
-- 人物是否“存活”
-- 背包只允许对存活人物打开；人物死亡 / 被删除 / 换局清理时 UI 自动关闭。
-- 判定条件：对象仍在 State.byId 里、没有被 Destroy、没有标 dead，
-- 并且 health / hp > 0（三属性系统：血量归零 = 倒地，等复活）。
function __MCF_SCOPE.Actors.IsAlive(actor)
    if type(actor) ~= "table" then return false end
    if actor.dead == true or actor.alive == false then return false end
    if actor.vitalsDown == true then return false end
    local health = tonumber(actor.health)
    if health == nil then health = tonumber(actor.hp) end
    if health ~= nil and health <= 0 then return false end
    local id = tonumber(actor.id)
    if id == nil or __MCF_SCOPE.State.byId[id] ~= actor then return false end
    return true
end
function __MCF_SCOPE.Actors.Count()
    return #__MCF_SCOPE.State.actors
end
function __MCF_SCOPE.Actors.List()
    local out = {}
    for i = 1, #__MCF_SCOPE.State.actors do
        local a = __MCF_SCOPE.State.actors[i]
        out[i] = {
            id = a.id,
-- 稳定玩家键：近战判定/伤害广播都用它（也是 data 里记录的 key）
            playerId = a.playerId,
            x = a.x,
            y = a.y,
            state = a.state,
            anim = a.animName,
            facing = a.facing,
-- 引擎队伍号：列表是"给别的模块用的只读快照"，敌我判定读不到它就只能退化成
-- "全员友好 / 全员敌对"。近战靠 TargetTeam 回查共同记录（所以一直是对的），
-- 弓箭命中（scripts/ranged/04_collision.lua）直接读这个字段，缺了就会把同队
-- 当成未知队伍 —— 表现就是"箭能打队友"。这里补上，两套判定从此同一口径。
            teamId = a.teamId,
-- 测试假人：和玩家同队，但必须能被打（见 vitals 的候选目标过滤）
            isTestDummy = a.isTestDummy == true,
        }
    end
    return out
end
-- 鼠标位置生成（调试命令 / 测试假人路径用；正式出场走自动出生）
-- 本机队伍 id；拿不到返回 nil
function __MCF_SCOPE.Actors.LocalTeamId()
    if type(GetLocalTeamId) ~= "function" then return nil end
    local ok, value = MCF_Invoke(GetLocalTeamId)
    if not ok then return nil end
    value = tonumber(value)
    if value == nil then return nil end
    return math.floor(value)
end
-- 本机客户端号（0 起）；拿不到返回 nil
function __MCF_SCOPE.Actors.LocalClientIndex()
    if type(GetLocalClientIndex) ~= "function" then return nil end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok then return nil end
    value = tonumber(value)
    if value == nil then return nil end
    return math.floor(value)
end
-- 游戏模式闸门（需求）
__MCF_SCOPE.DEBUG_UNLOCK_MOD_ID = "3776674378"
function __MCF_SCOPE.CurrentGameMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
-- 当前模式是否允许调试快捷键
function __MCF_SCOPE.DebugKeysAllowed()
    local mode = __MCF_SCOPE.CurrentGameMode()
    if mode == "Skirmish" or mode == "Sandbox" then return true end
    if mode == "Multiplayer" then
        if type(ModActive) ~= "function" then return false end
        local ok, active = MCF_Invoke(ModActive, __MCF_SCOPE.DEBUG_UNLOCK_MOD_ID)
        return ok and active == true
    end
    return __MCF_SCOPE.Config.debugKeys == true
end
function __MCF_SCOPE.DummyKeysAllowed()  -- 测试假人专用门：仅单人模式
    local mode = __MCF_SCOPE.CurrentGameMode()
    return mode == "Skirmish" or mode == "Sandbox"
end
-- Editor 里整套脚本停摆（结果缓存，每个入口先问这里）
function __MCF_SCOPE.ScriptDisabled()
    if __MCF_SCOPE.State.disabled == nil then
        __MCF_SCOPE.State.disabled = (__MCF_SCOPE.CurrentGameMode() == "Editor")
    end
    return __MCF_SCOPE.State.disabled == true
end
-- 调试快捷键开关（结果缓存；每局 Load 时重算）
function __MCF_SCOPE.DebugKeysOn()
    if __MCF_SCOPE.State.debugKeys == nil then
        __MCF_SCOPE.State.debugKeys = __MCF_SCOPE.DebugKeysAllowed()
    end
    return __MCF_SCOPE.State.debugKeys == true
end
-- 本机发起生成：检查一次性 + 队伍，然后把请求广播出去。
function __MCF_SCOPE.Actors.TrySpawnAt(xArg, yArg)
    if __MCF_SCOPE.Actors.IsObserver() then return false end
    if __MCF_SCOPE.State.spawnedOnce then
        __MCF_SCOPE.Emit("spawn ignored: already spawned once this match")
        return nil
    end
-- 本局是否已生成过：以 data 里的在线记录为准。
    if MCFPlayers ~= nil and type(MCFPlayers.HasSpawnedThisMatch) == "function" then
        local okS, spawned = MCF_Invoke(MCFPlayers.HasSpawnedThisMatch)
        if okS and spawned == true then
            __MCF_SCOPE.State.spawnedOnce = true
            __MCF_SCOPE.Emit("spawn ignored: already spawned this match (shared data)")
            return nil
        end
    end
-- 本机已经有自己的控制对象：不再生成（避免同一端重复创建）
    if #__MCF_SCOPE.State.actors > 0 then
        __MCF_SCOPE.Emit("spawn ignored: local controlled actor already exists")
        return nil
    end
-- 传了坐标就用坐标（开局自动出生 / 分区出生），没传才退回鼠标位置
    local x, y = tonumber(xArg), tonumber(yArg)
    if x == nil or y == nil then
        local mx, my = __MCF_SCOPE.Actors.MouseWorld()
        if x == nil then x = mx end
        if y == nil then y = my end
    end
    if x == nil or y == nil then
        __MCF_SCOPE.Emit("spawn failed: mouse world position unavailable")
        return nil
    end
    local teamId = __MCF_SCOPE.Actors.LocalTeamId()
    if teamId == nil then
        __MCF_SCOPE.Emit("spawn failed: local team id unavailable")
        return nil
    end
-- 身份先行：playerId / actorId / 绝对 teamId 在广播之前就定下来。
    local playerId, actorId, absTeamId = nil, nil, nil
    if MCFPlayers ~= nil and type(MCFPlayers.PlanSpawn) == "function" then
        local okPlan, a, b, c = MCF_Invoke(MCFPlayers.PlanSpawn)
        if okPlan then playerId, actorId, absTeamId = a, b, c end
    end
-- spawnLift 是"格"，乘格宽换成世界单位
    local unit = __MCF_SCOPE.Actors.Unit()
    local spawnY = (y or 0) + __MCF_SCOPE.Config.spawnLift * unit
    __MCF_SCOPE.State.spawnedOnce = true
    __MCF_SCOPE.State.boundTeamId = teamId
-- 本机待用身份：没有同步接口时直接创建，有接口时由 MCF_PlayerSpawn 用
    __MCF_SCOPE.State.pendingIdentity = {
        playerId = playerId, actorId = actorId, absTeamId = absTeamId,
    }
-- 在途标记：广播已发出、事件回环还没建出人物的这段窗口里，
-- 重进控制器绝不能自愈重开出生流水线 —— 否则会连环广播第二、第三个
-- 生成请求，凭空多出一串"幽灵记录"（别的端还会为它们建 ghost，
-- 表现就是"开局/重进后多出几个人"）。
    __MCF_SCOPE.State.pendingIdentityAt = math.floor(tonumber(__MCF_SCOPE.State.engineFrame) or 0)
    local clientIndex = __MCF_SCOPE.Actors.LocalClientIndex()
    if type(SendScriptEvent) == "function" then
-- 数据包 1：MCF_PlayerSpawn（状态）
-- "x|y|teamId|clientIndex|absTeamId|playerId|skin"
-- 接收端：只有 clientIndex 相同的一端创建人物（其余端只登记记录）；
-- 身份号原样落到 data.mcfPlayers，全端一致。
-- skin：本机当前默认皮肤（切过皮肤就是选中的那个）。别的端登记记录 /
-- 建 ghost 直接用对的模型，不用等第一条 pose 广播才把默认模型纠正过来。
-- 坐标取 1 位小数：既够精确又短（SendScriptEvent 的 128 字节硬限制）
        local payload = string.format("%.1f|%.1f|%s|%s|%s|%s|%s",
            x, spawnY, tostring(teamId),
            tostring(clientIndex or ""), tostring(absTeamId or ""),
            tostring(playerId or ""),
            tostring(__MCF_SCOPE.Skin.DEFAULT or ""))
        MCF_Invoke(SendScriptEvent, "MCF_PlayerSpawn",
            string.format("%q", payload), MCF_Target("_mcf_players"), true)
-- 数据包 2：MCF_PlayerAnnounce（消息）
-- 广播"某个绝对 teamId 在这一刻加入了战局"；所有端（含本机）
-- 在日志里看到同一行，并把它记到对应玩家记录上。
        __MCF_SCOPE.Actors.BroadcastIdentity(playerId, absTeamId, teamId, x, spawnY)
        __MCF_SCOPE.Emit(string.format("spawn request broadcast: %.1f,%.1f team=%s client=%s abs=%s pid=%s skin=%s",
            x, spawnY, tostring(teamId), tostring(clientIndex),
            tostring(absTeamId), tostring(playerId),
            tostring(__MCF_SCOPE.Skin.DEFAULT or "")))
        return nil
    end
    return __MCF_SCOPE.Actors.SpawnAt(x, spawnY, teamId, {
        id = actorId, absTeamId = absTeamId,
    })
end
-- 兼容旧调用名：不传坐标 = 鼠标位置
-- 世界序号（用于确定性出生点种子）
function __MCF_SCOPE.WorldSerialNumber()
    local serial = 1
    if MCFPlayers ~= nil and type(MCFPlayers.WorldSerial) == "function" then
        local ok, s = MCF_Invoke(MCFPlayers.WorldSerial)
        if ok and tonumber(s) ~= nil then serial = math.floor(tonumber(s)) end
    end
    return serial
end
-- 重建一次：从 data 表把本机名下（和远端）的人物建出来
