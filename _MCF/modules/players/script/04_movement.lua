-- movement：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
-- F5: 重进同步闸门的放行上限（帧）：同步闸门（首次重放收敛 / 握手了结）
-- 一直不开时的兜底超时，取首次握手预算窗口 20 次 × 150 帧 = 3000，
-- 防止世界一直补不齐时人物被永久冻住（软锁）。25 帧 = 1 秒。
local REJOIN_SYNC_WAIT_MAX = 3000
-- 队伍 -> 臂章档（1=蓝 / 2=红）：引擎队伍号可能是 1/2/101…，
-- 统一按奇偶归到两边（与 mode.lua 的 side = teamId % sides 同一口径）。
local function BandTeamOf(teamId)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    return (t % 2 == 1) and 1 or 2
end
-- 槽位附魔可能是数字等级表，也可能是同步 / 存档往返后的打包字符串
local function HasEnch(ench)
    if type(ench) == "table" then return next(ench) ~= nil end
    return type(ench) == "string" and ench ~= ""
end
local glintDiag = nil  -- 手持附魔判定上次的签名（只换物品时打一行日志）
-- 丢弃请求没进事务时，把已经预先扣掉的物品放回去，避免"扣了没掉"。
local function RestoreDrop(d)
    local actor = d.actor or __MCF_SCOPE.State.controlled
    if actor == nil then return false end
    local slot = tonumber(d.slot)
    local entry = slot and MCFPlayers.Slot(actor, slot) or nil
    if slot ~= nil and entry == nil then
        return MCFPlayers.SetSlot(actor, slot, d.item, d.count, d.dur, d.ench) == true
    end
    local got = MCFPlayers.AddItem(actor, d.item, d.count, d.dur, d.ench)
    return (tonumber(got) or 0) >= (tonumber(d.count) or 0)
end
function __MCF_SCOPE.Actors.FlushPendingDrops()
    local list = __MCF_SCOPE.State.pendingDrops
    if type(list) ~= "table" or #list == 0 then return 0 end
    __MCF_SCOPE.State.pendingDrops = {}
    local n = 0
    for i = 1, #list do
        local d = list[i]
        if type(d) == "table" and type(d.item) == "string" and d.item ~= "" then
            local ok = __MCF_SCOPE.Actors.BroadcastDrop(d.item, d.count, d.x, d.y,
                d.key, d.vx, d.vy, nil, d.dur, d.ench, d.slot)
            if ok ~= true then
                local back = RestoreDrop(d)
                __MCF_SCOPE.Emit("drop: flush failed for " .. tostring(d.item)
                    .. " restored=" .. tostring(back))
            else
                n = n + 1
            end
        end
    end
    return n
end
function __MCF_SCOPE.Actors.Tick(nowSec)
    __MCF_SCOPE.Actors.RefreshObserverState()
    local dt = 0
    if __MCF_SCOPE.State.nowSec ~= nil and nowSec ~= nil then
        dt = nowSec - __MCF_SCOPE.State.nowSec
        if dt < 0 then dt = 0 end
-- 掉帧保护：一帧最多推进 0.1 秒
        if dt > 0.1 then dt = 0.1 end
    end
    __MCF_SCOPE.State.nowSec = nowSec or __MCF_SCOPE.State.nowSec
    __MCF_SCOPE.State.lastDt = dt
-- Q / 背包丢出的物品：在物理帧里真正生成（输入回调里只入队）
    if type(__MCF_SCOPE.Actors.FlushPendingDrops) == "function" then
        MCF_Invoke(__MCF_SCOPE.Actors.FlushPendingDrops)
    end
-- 共享帧号：三属性 / 所有"到期"判定只能用这个，不能用本机计数器
    __MCF_SCOPE.State.sharedFrame = tonumber(__MCF_SCOPE.State.engineFrame) or __MCF_SCOPE.State.sharedFrame or 0
-- 方块可能刚被挖掉/放上：先按版本号失效碰撞缓存，再跑物理。
    __MCF_SCOPE.Actors.SyncSolidCache()
-- 皮肤切换请求：在物理帧里换模型/重建特效
    __MCF_SCOPE.Actors.ApplyPendingSkin()
-- 右键工作台：这里才真正建 3x3 界面（输入回调里不建控件）
    __MCF_SCOPE.Actors.ApplyPendingWorkbench()
-- Alt+E 加经验：输入回调里只入队，这里才跨脚本加
    if type(__MCF_SCOPE.Actors.ApplyPendingXpGrant) == "function" then
        MCF_Invoke(__MCF_SCOPE.Actors.ApplyPendingXpGrant)
    end
    local tick = (__MCF_SCOPE.State.tickCount or 0) + 1
    __MCF_SCOPE.State.tickCount = tick
-- 复活时间：每秒从共同 data 对齐一次（需求 m00003）。
-- 投票结算把秒数写进 data.mcfRespawnSeconds，但本机 settings 会在每次上电
-- 被 config 的默认值（60 秒）覆盖一次；退出重进后没人再推投票结果，于是
-- "重进后再死一次又等一分钟"。这里把 data 当真源自愈，改完从下一次死亡生效。
    if tick == 1 or tick % 25 == 0 then
        if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.SyncRespawnFromData) == "function" then
            MCF_Invoke(MCFPlayers.Vitals.SyncRespawnFromData)
        end
    end
-- 本地节奏用的 tick（拾取、UI 刷新）保持不变；
-- 共享节奏（三属性）一律用 State.sharedFrame = 引擎物理帧号。
    local sharedFrame = __MCF_SCOPE.State.sharedFrame or 0
    if tick % 25 == 0 and __MCF_SCOPE.State.solidCacheRev == nil then
-- 拿不到版本号的兜底（正常不会走到）；1 秒清一次，
        __MCF_SCOPE.State.solidCache = {}
    end
-- 被操控的人物先跑一遍 WASD 物理，再统一推进动画，
-- 这样同一帧里位置和姿态是一致的
    local controlled = __MCF_SCOPE.State.controlled
-- 换人 / 收起操控：奔跑状态与按键缓存不继承上一个操控者；倒地时先收掉长矛冲锋
    local ctrlSig = nil
    if type(controlled) == "table" then ctrlSig = controlled.id end
    local downSig = (type(controlled) == "table" and controlled.vitalsDown == true) or false
    local lastSig = __MCF_SCOPE.State.controlSig
    local lastDown = __MCF_SCOPE.State.controlDownSig
    local controlChanged = (lastSig ~= nil and ctrlSig ~= lastSig)
    local wentDown = (ctrlSig ~= nil and downSig == true and lastDown ~= true)
    if controlChanged then
        MCF_Invoke(__MCF_SCOPE.Control.Clear)
        __MCF_SCOPE.State.ctrlDown = false
        __MCF_SCOPE.State.shiftDown = false
    end
    if controlChanged or wentDown then
        if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.SpearStop) == "function" then
            MCF_Invoke(MCFPlayers.Vitals.SpearStop, controlled)
        end
    end
    __MCF_SCOPE.State.controlSig = ctrlSig
    __MCF_SCOPE.State.controlDownSig = downSig
-- 人物在背包打开期间死亡 / 被移除 / health 归零：立刻关闭，避免对着
-- 一个已经销毁的 actor 继续刷物品栏（旧实现会留着最后一帧的内容）。
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil and MCFPlayers.UI.visible then
-- 面板可能显示的是“指定玩家”，不一定是当前操控人物；按面板记录的 id 查。
        local uiActor = controlled
        if MCFPlayers.UI.actorId ~= nil then
            uiActor = __MCF_SCOPE.Actors.Get(MCFPlayers.UI.actorId)
        end
        if not __MCF_SCOPE.Actors.IsAlive(uiActor) then
            MCF_Invoke(MCFPlayers.UI.Close)
        elseif tick % 10 == 0 and MCFPlayers.UI.Refresh ~= nil then
-- 共享数据可能被别的端 / 别的模组直接改，0.4 秒对一次账。
            MCF_Invoke(MCFPlayers.UI.Refresh, uiActor)
        end
    end
    if controlled ~= nil then
-- 倒地的人不跑物理：血 0 以后原地躺着等复活，否则尸体会继续朝按键方向漂
        local down = controlled.vitalsDown == true
-- F5: 重进端要先等"同步闸门"开了再跑物理：首次重放收敛或握手了结之前，
-- 方块表可能还有洞（SolidHeight=0），跑起来就会穿方块 / 掉下去。
        local gateOpen = true  -- 同步闸门是否已开（非重进路径恒为开）
        if __MCF_SCOPE.State.spawnedFromRecord == true
            and type(__MCF_SCOPE.Actors.RejoinSyncOpen) == "function" then
            gateOpen = __MCF_SCOPE.Actors.RejoinSyncOpen() == true
        end
        if __MCF_SCOPE.State.spawnedFromRecord == true then
            local ff = (__MCF_SCOPE.State.joinFreezeFrames or 0)  -- 进入对局后已冻结的帧数
            local worldReady = __MCF_SCOPE.Actors.WorldReady()  -- 世界能否站人（原有判据）
-- 等地形还原（沿用原 200 帧上限）或等同步闸门（上限 REJOIN_SYNC_WAIT_MAX，
-- 即首次握手 20×150 的预算窗口），任一超时都放行，避免软锁。
            local worldWait = (not worldReady) and ff < 200  -- 原有：等世界能站人
            local gateWait = gateOpen ~= true
                and ff < REJOIN_SYNC_WAIT_MAX  -- 新增：等重放/握手收敛
            if worldWait or gateWait then
-- 等地形还原再跑物理；最多冻 200 帧（8 秒）：
-- 框架的 worldTrusted 万一一直立不起来（还原失败 / 序号不符），
-- 不能把人物永久冻住 —— 那也是"重进后人物站着不动、按键无效"的一种成因。
                __MCF_SCOPE.State.joinFreezeFrames = ff + 1
                __MCF_SCOPE.State.joinPhysicsFrozen = true
            elseif __MCF_SCOPE.State.joinPhysicsFrozen == true then
                __MCF_SCOPE.State.joinPhysicsFrozen = false
                MCF_Invoke(__MCF_SCOPE.Actors.Reanchor, controlled)
-- F5: 放行打一条日志（含冻结帧数与原因），排查"重进后多久放的人"就靠它
                __MCF_SCOPE.Emit(string.format(
                    "rejoin sync gate released: frozen=%d worldReady=%s gateOpen=%s",
                    ff, tostring(worldReady), tostring(gateOpen)))
            end
        elseif __MCF_SCOPE.State.joinPhysicsFrozen == true then
            __MCF_SCOPE.State.joinPhysicsFrozen = false
            MCF_Invoke(__MCF_SCOPE.Actors.Reanchor, controlled)
        end
        if not down and __MCF_SCOPE.State.joinPhysicsFrozen ~= true then
            -- [Codex 2026-11-20] UI pauses player input, not gravity or collision.
            local uiOpen = MCFPlayers ~= nil and MCFPlayers.UIState ~= nil
                and type(MCFPlayers.UIState.AnyOpen) == "function"
                and MCFPlayers.UIState.AnyOpen() == true
            if __MCF_SCOPE.State.mcfInputUiOpen ~= uiOpen then
                MCF_Invoke(__MCF_SCOPE.Control.Clear)
                __MCF_SCOPE.State.mcfInputUiOpen = uiOpen
            end
-- 液体探测必须在 Step 之前：这一帧的重力/速度要按"泡没泡在水里"算
            MCF_Invoke(__MCF_SCOPE.Control.DetectLiquid, controlled)
-- 被方块压住（buried 由外部置位）：这一帧不许跑物理。
-- 方块占住身体时跑 Step 会让 ResolvePenetration 把人往上/往侧面弹出去，
-- 所以原地冻结；窒息由下面 TrackSqueeze 结算。
-- 方块被挖掉 / 被别的方块替换后 CheckSqueeze 不再成立，这里自动解除，不需要外部清理。
            local buried = (controlled.buried == true)
            if buried and MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
                and type(MCFPlayers.Vitals.CheckSqueeze) == "function" then
                local okSq, stillSqueezed = MCF_Invoke(MCFPlayers.Vitals.CheckSqueeze, controlled)
                if not okSq or stillSqueezed ~= true then
                    controlled.buried = nil
                    controlled.buriedFrame = nil
                    buried = false
                end
            end
            if buried then
-- dt = 0：Step 开头直接 return，等于原地不动（也不会触发穿透纠正）
                __MCF_SCOPE.Control.Step(controlled, 0, __MCF_SCOPE.Config, true)
            else
                __MCF_SCOPE.Control.Step(controlled, dt, __MCF_SCOPE.Config, uiOpen)
            end
-- 摔伤：必须在 Control.Step 之后读（这一帧的落地点 / grounded 才是最终值）
            if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil then
                MCF_Invoke(MCFPlayers.Vitals.TrackFall, controlled, sharedFrame)
-- 挤压窒息：头那一格被实心方块占住 -> 每 0.8 秒掉 1 点血
                MCF_Invoke(MCFPlayers.Vitals.TrackSqueeze, controlled, sharedFrame)
-- 岩浆灼烧：泡在岩浆格里就周期性掉血（水没有持续伤害）
                MCF_Invoke(MCFPlayers.Vitals.TrackLava, controlled, sharedFrame)
-- 水中窒息：头埋在水下耗氧气，气尽后按秒掉血；氧气值同时供 HUD 画气泡条
                MCF_Invoke(MCFPlayers.Vitals.TrackAir, controlled, sharedFrame)
-- BUFF：推进计时 / 持续伤害 / 属性乘子（着火就是这里在掉血）
                if MCFPlayers ~= nil and MCFPlayers.Buffs ~= nil then
                    MCF_Invoke(MCFPlayers.Buffs.Step, controlled, dt, sharedFrame)
                end
-- 长矛冲锋：水平前方检测到目标即突刺一次，只在持有者端计算并广播
                if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
                    and type(MCFPlayers.Vitals.SpearStep) == "function" then
                    MCF_Invoke(MCFPlayers.Vitals.SpearStep, controlled, sharedFrame)
                end
-- 弩：推进装填计时（完成时写共同"已装填"标记）
                if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
                    and type(MCFPlayers.Vitals.CrossbowStep) == "function" then
                    MCF_Invoke(MCFPlayers.Vitals.CrossbowStep, controlled, sharedFrame)
                end
            end
        end
-- 背包/拾取：每 10 帧查一次附近掉落物
        if not down and MCFPlayers ~= nil and MCFPlayers.Pickup ~= nil then
            MCF_Invoke(MCFPlayers.Pickup.Tick, controlled, tick)
        end
-- 起床战争：每 25 帧扫一次背包，把铁 / 金 / 钻石 / 绿宝石自动换成经验（需求）
        if not down and type(Grid) == "table" and type(Grid.BedWarsExp) == "table"
            and type(Grid.BedWarsExp.TickInventory) == "function" then
            MCF_Invoke(Grid.BedWarsExp.TickInventory, controlled, tick)
        end
-- 起床战争：每 25 秒（625 帧）扫一次背包，把超过持有上限的 TNT 销毁（需求）
        if not down and type(Grid) == "table" and type(Grid.BedWarsLimits) == "table"
            and type(Grid.BedWarsLimits.EnforceTntLimit) == "function" then
            MCF_Invoke(Grid.BedWarsLimits.EnforceTntLimit, controlled, tick)
        end
-- 玩家实体快照落盘：位置 / 朝向 / 动作 / 手持 / 快捷栏索引
        if tick % __MCF_SCOPE.SAVE_EVERY == 0 and MCFPlayers ~= nil and MCFPlayers.Save ~= nil then
            local saveFrame = __MCF_SCOPE.State.sharedFrame or tick
            MCFPlayers.Save(controlled, saveFrame)  -- 本机操控的那个人（原有）
            for i = 1, #__MCF_SCOPE.State.actors do
                local a = __MCF_SCOPE.State.actors[i]
                if a.isTestDummy == true and a.vitalsDown ~= true then
                    MCFPlayers.Save(a, saveFrame)
                end
            end
        end
-- 远端表现层：把自己人物的位置/朝向/动作广播出去
        if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
            and tick % (MCFPlayers.Remote.SEND_EVERY or 2) == 0 then
            MCF_Invoke(MCFPlayers.Remote.SendPose, controlled, __MCF_SCOPE.Actors.IsAlive(controlled))
        end
    end
-- 测试假人：跑"不吃本机输入"的重力 / 碰撞
    for i = 1, #__MCF_SCOPE.State.actors do
        local a = __MCF_SCOPE.State.actors[i]
        if a.isTestDummy == true and a ~= controlled and a.vitalsDown ~= true then
            MCF_Invoke(__MCF_SCOPE.Control.Step, a, dt, __MCF_SCOPE.Config, true)
        end
    end
-- 测试假人：死亡后倒计时销毁
    __MCF_SCOPE.State.dummyDeathTick = __MCF_SCOPE.State.dummyDeathTick or {}
    if tick % 5 == 0 then
        local doomed = nil
        for i = 1, #__MCF_SCOPE.State.actors do
            local a = __MCF_SCOPE.State.actors[i]
            if a.isTestDummy == true then
                if a.vitalsDown == true then
                    local since = __MCF_SCOPE.State.dummyDeathTick[a.id]
                    if since == nil then
                        __MCF_SCOPE.State.dummyDeathTick[a.id] = tick
                    elseif tick - since >= __MCF_SCOPE.Config.dummyDeathFrames then
                        doomed = doomed or {}
                        doomed[#doomed + 1] = a
                    end
                else
                    __MCF_SCOPE.State.dummyDeathTick[a.id] = nil
                end
            end
        end
        if doomed ~= nil then
            for i = 1, #doomed do
                local a = doomed[i]
                __MCF_SCOPE.State.dummyDeathTick[a.id] = nil
                __MCF_SCOPE.Emit("test dummy removed after death: id=" .. tostring(a.id))
                __MCF_SCOPE.Actors.RemoveDummy(a)
            end
        end
    end
    local up = __MCF_SCOPE.Actors.UpSign()
    local uiOpen = (MCFPlayers ~= nil and MCFPlayers.UIState ~= nil
        and type(MCFPlayers.UIState.AnyOpen) == "function"
        and MCFPlayers.UIState.AnyOpen() == true)
    local aimX, aimY = nil, nil
    if controlled ~= nil and __MCF_SCOPE.Config.headFollow ~= false and not uiOpen then
        aimX, aimY = __MCF_SCOPE.Actors.MouseWorldRaw()
    end
    for i = 1, #__MCF_SCOPE.State.actors do
        local actor = __MCF_SCOPE.State.actors[i]
-- 纵轴方向可能探测得很晚（OnStart 时镜头还没初始化），
-- 每帧同步一次，保证摆位和物理用的是同一个符号
        actor.upSign = up
        if actor.grounded == true and actor.vitalsDown ~= true then
            actor.safeX, actor.safeY = actor.x, actor.y
        end
-- 头部追鼠标：只有被操控的那一个；其余人物回退到动画角度
-- ★ 每 actor 的表现链必须逐个包 MCF_Invoke：这里任何一处裸调用抛错，
-- 同帧后面的 UpdateState / Tick / ApplyPose 全部跳过，下一帧在同一处再抛 ——
-- 人物动作就永远定格在出错那一帧（人还能动、动画卡死，日志一行都看不见）。
        MCF_Invoke(actor.SetAim, actor, aimX, aimY,
            controlled ~= nil and actor == controlled and aimX ~= nil)
-- 手持物品：只有被操控的人物有“快捷栏选中格”
        local heldItem, heldTool, heldTier, heldKind = "", nil, 0, nil
        if actor == controlled then
            heldItem = __MCF_SCOPE.Actors.HeldItemName(actor)
            if heldItem ~= "" and MCFPlayers ~= nil then
                if type(MCFPlayers.ToolOf) == "function" then
                    heldTool, heldTier = MCFPlayers.ToolOf(heldItem)
                end
                if heldTool == nil and type(MCFPlayers.HoldKindOf) == "function" then
                    local okK, kind = MCF_Invoke(MCFPlayers.HoldKindOf, heldItem)
                    if okK and type(kind) == "string" then heldKind = kind end
                end
            end
        end
        local heldStage = 0
        if heldKind == "bow" and actor == controlled and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil then
            local stageFn = nil
-- 弩：阶段 0..3 = 装填进度，4 = 已装填（贴图换成 crossbow_arrow）
            if type(MCFPlayers.WeaponKindOf) == "function"
                and MCFPlayers.WeaponKindOf(heldItem) == "crossbow" then
                stageFn = MCFPlayers.Vitals.CrossbowStage
            else
                stageFn = MCFPlayers.Vitals.BowStage
            end
            if type(stageFn) == "function" then
                local okS, stage = MCF_Invoke(stageFn, actor)
                if okS then heldStage = math.floor(tonumber(stage) or 0) end
            end
        end
        MCF_Invoke(actor.SetHold, actor, heldItem, heldTool, heldTier, heldKind, heldStage)
-- 条件：本机操控者 + 手持是弓/弩 + 确实在蓄力（拉弓或装填）。
        local drawActive = false
        if actor == controlled and heldKind == "bow" and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil then
            if type(MCFPlayers.Vitals.IsDrawing) == "function" then
                local okD, drawing = MCF_Invoke(MCFPlayers.Vitals.IsDrawing, actor)
                if okD then drawActive = (drawing == true) end
            end
            if not drawActive and type(MCFPlayers.Vitals.IsCrossbowLoading) == "function" then
                local okC, loading = MCF_Invoke(MCFPlayers.Vitals.IsCrossbowLoading, actor)
                if okC then drawActive = (loading == true) end
            end
        end
        actor.drawActive = drawActive
-- 上膛的弩"一直举着"：这是独立于 drawActive 的**姿势开关**。
-- 为什么不能复用 drawActive：control.lua 把 drawActive 当"拉弓中"，
-- 会把移速压到蹲速（见 rig/control.lua 的 DrawCrouchScale 那段）——
-- 端着一把已经上膛的弩不应该走得比走路还慢。所以拆成两个布尔量：
-- drawActive 只管"真在拉弓/装填"（含减速），raisedPose 只管姿势。
        local raisedPose = false
        if actor == controlled and drawActive ~= true and type(heldItem) == "string"
            and heldItem ~= "" and MCFPlayers ~= nil
            and type(MCFPlayers.Vitals) == "table"
            and type(MCFPlayers.WeaponKindOf) == "function"
-- 必须确认手里拿的真是弩：只看"背包里有上膛的弩"会让拿着镐的人也被举起来
            and MCFPlayers.WeaponKindOf(heldItem) == "crossbow"
            and type(MCFPlayers.Vitals.IsCrossbowLoadedHeld) == "function" then
            local okR, raised = MCF_Invoke(MCFPlayers.Vitals.IsCrossbowLoadedHeld, actor)
            if okR then raisedPose = (raised == true) end
        end
        actor.raisedPose = raisedPose
-- 条件：本机操控者 + 手持是盾 + ShieldStep 认为"盾已经展开"。
        local blockActive = false
        if actor == controlled and MCFPlayers ~= nil
            and type(MCFPlayers.Vitals) == "table"
            and type(MCFPlayers.Vitals.ShieldStep) == "function" then
            local okSh, blocking = MCF_Invoke(MCFPlayers.Vitals.ShieldStep, actor,
                __MCF_SCOPE.State.sharedFrame or 0)
            if okSh then blockActive = (blocking == true) end
        end
        actor.blockActive = blockActive
-- 告诉框架手上是什么：挖掘速度 / 掉落判定 都靠它
-- 手持词条：从当前选中格共同记录直接解包，避免依赖 Vitals 内部函数是否暴露。
        local heldEnch = nil
        if actor == controlled and MCFPlayers ~= nil and type(MCFPlayers.Slot) == "function" then
            local slot = __MCF_SCOPE.Actors.SelectedBagSlot(actor)
            local entry = slot and MCFPlayers.Slot(actor, slot) or nil
            if type(entry) == "table" then
                local e = entry.ench
                if type(e) == "string" and type(MCF_ENCH) == "table"
                    and type(MCF_ENCH.Unpack) == "function" then
                    e = MCF_ENCH.Unpack(e)
                end
                if type(e) == "table" then heldEnch = e end
            end
        end
-- 词条签名：同一把工具被铁砧补上效率 / 时运时，物品名和等级都没变，
-- 只靠 heldItem / heldTool / heldTier 不会触发下发，必须把词条本身算进变化判定。
        local heldEnchSig = ""
        if type(heldEnch) == "table" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Pack) == "function" then
            heldEnchSig = MCF_ENCH.Pack(heldEnch) or ""
        end
        local frameworkTool = heldTool
        if frameworkTool == nil and heldKind == "sword" then
            frameworkTool = "sword"
        end
        local holdChanged = (__MCF_SCOPE.State.heldItem ~= heldItem or __MCF_SCOPE.State.heldTool ~= frameworkTool
            or (__MCF_SCOPE.State.heldTier or 0) ~= (heldTier or 0)
            or (__MCF_SCOPE.State.heldEnchSig or "") ~= heldEnchSig)
        if actor == controlled and (holdChanged or tick % 10 == 0) then
            __MCF_SCOPE.State.heldItem = heldItem
            __MCF_SCOPE.State.heldTool = frameworkTool
            __MCF_SCOPE.State.heldTier = heldTier or 0
            __MCF_SCOPE.State.heldEnchSig = heldEnchSig
            MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_SetHeldBlock", heldItem,
                frameworkTool or "", heldTier or 0, heldEnch)
-- 换手 / 词条变化：立刻补一包姿态，其他端的"手持物品"靠这条兜底
-- （周期包是每 2 帧一次，漏包时最多错两帧；换手这一下必须是即时的）
            if holdChanged and type(__MCF_SCOPE.CallFramework) == "function" then
                MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_RefreshPose",
                    tonumber(actor.playerId) or tonumber(actor.id))
            end
        end
-- 护具遮罩：背包可能被别的端改，每 10 帧重算一次
        if tick % 10 == 0 and MCFPlayers ~= nil
            and type(MCFPlayers.WornArmor) == "function" then
            local okArmor, worn = MCF_Invoke(MCFPlayers.WornArmor, actor)
            if okArmor and type(worn) == "table" then
                MCF_Invoke(actor.SetArmor, actor, worn)
            end
        end
-- 附魔叠层：只对本地操控者读背包词条；远端幽灵的开关由 pose 包写入
        if actor == controlled and type(actor.SetGlint) == "function" then
            local heldGlint = false
            local slot = nil
            local entry = nil
            if type(heldItem) == "string" and heldItem ~= "" then
                local heldBase = heldItem
                if type(MCF_ItemBase) == "function" then heldBase = MCF_ItemBase(heldItem) end
                if string.sub(heldBase, 1, 10) == "ench_book_" then
                    heldGlint = true
                elseif MCFPlayers ~= nil and type(MCFPlayers.Slot) == "function"
                    and type(__MCF_SCOPE.Actors.SelectedBagSlot) == "function" then
                    slot = __MCF_SCOPE.Actors.SelectedBagSlot(actor)
                    entry = slot and MCFPlayers.Slot(actor, slot) or nil
                    if type(entry) == "table" and HasEnch(entry.ench) then
                        heldGlint = true
                    end
                end
            end
-- 手持附魔判定留痕：只在物品 / 槽位 / 附魔类型变化时打一行，便于对照日志。
-- 该判定每帧都会重算，手持附魔书 / 切换槽位时会连续刷屏，默认关闭；
-- 需要排查 glint 时把 MCF_GLINT_DEBUG 设为 true。
            local sig = table.concat({ tostring(heldItem), tostring(slot),
                tostring(type(entry) == "table" and entry.item or nil),
                tostring(type(entry) == "table" and type(entry.ench) or nil),
                tostring(heldGlint) }, "|")
            if MCF_GLINT_DEBUG == true and type(Log) == "function" and sig ~= glintDiag then
                glintDiag = sig
                Log("[MCF.Actors] glint held " .. sig)
            end
            local armorGlint = {}
            if MCFPlayers ~= nil and type(MCFPlayers.WornEnch) == "function" then
                local slots = { "head", "chest", "legs", "feet" }
                for i = 1, #slots do
                    local okE, ench = MCF_Invoke(MCFPlayers.WornEnch, actor, slots[i])
                    armorGlint[slots[i]] = (okE and HasEnch(ench))
                end
            end
            MCF_Invoke(actor.SetGlint, actor, heldGlint, armorGlint)
        end
-- 队伍臂章：1 队蓝 / 2 队红（和村民袖口同款，SetTeam 变化才重建）
        local bandTeam = BandTeamOf(actor.teamId)
        if bandTeam == nil and actor == controlled then
            bandTeam = BandTeamOf(__MCF_SCOPE.Actors.LocalTeamId())
        end
        if type(actor.SetTeam) == "function" then
            MCF_Invoke(actor.SetTeam, actor, bandTeam)
        end
-- 低血量 / 低饱食度：上下跳动
        local shakeCfg = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            shakeCfg = MCFActors.Settings.Shake
        end
        if shakeCfg ~= nil and shakeCfg.Enabled == true
            and type(actor.ShakeUpdate) == "function" then
            local hpRatio, hungerRatio = 1, 1
            local V = MCFPlayers and MCFPlayers.Vitals or nil
            if type(V) == "table" and type(V.Get) == "function" then
                local okV, v = MCF_Invoke(V.Get, actor)
                if okV and type(v) == "table" then
                    local hpMax = tonumber(v.hpMax)
                    local hgMax = tonumber(v.hungerMax)
                    if hpMax ~= nil and hpMax > 0 then
                        hpRatio = (tonumber(v.hp) or hpMax) / hpMax
                    end
                    if hgMax ~= nil and hgMax > 0 then
                        hungerRatio = (tonumber(v.hunger) or hgMax) / hgMax
                    end
                end
            end
-- 倒地 / 死亡不抖（ShakeUpdate 内部也会按比例收到 0，这里只是省掉一次取数）
            if type(actor.dead) == "boolean" and actor.dead then
                hpRatio, hungerRatio = 1, 1
            end
            MCF_Invoke(actor.ShakeUpdate, actor, dt, hpRatio, hungerRatio)
        end
-- 动画三件套同样逐个隔离：单个 actor 的任何异常不再冻结全部动画。
        MCF_Invoke(actor.UpdateState, actor, dt, __MCF_SCOPE.State.nowSec)
        MCF_Invoke(actor.Tick, actor, dt, __MCF_SCOPE.State.nowSec)
        MCF_Invoke(actor.ApplyPose, actor, __MCF_SCOPE.State.nowSec, dt)
    end
-- 远端人物（ghost）：插值 + 播放 + 渲染 + 超时清理
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        local selfIds = {}
        for i = 1, #__MCF_SCOPE.State.actors do
            local a = __MCF_SCOPE.State.actors[i]
            if type(a) == "table" and a.playerId ~= nil then
                selfIds[a.playerId] = true
            end
        end
        if type(MCFPlayers.Remote.SetSelfIds) == "function" then
            MCF_Invoke(MCFPlayers.Remote.SetSelfIds, selfIds)
        end
        MCF_Invoke(MCFPlayers.Remote.Update, dt, __MCF_SCOPE.State.nowSec,
            (controlled ~= nil) and controlled.playerId or nil,
            __MCF_SCOPE.Actors.Unit(), up)
    end
-- 人物音效：行走 / 跳跃 / 下落每帧广播
    if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
        and type(MCFPlayers.SoundEvents.Frame) == "function" then
        MCF_Invoke(MCFPlayers.SoundEvents.Frame, __MCF_SCOPE.State.actors, dt, sharedFrame, up)
    end
-- 三属性：共享步进 + 镜像到本机 actor
    if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil then
        local V = MCFPlayers.Vitals
        MCF_Invoke(V.Step, sharedFrame)
        for i = 1, #__MCF_SCOPE.State.actors do
            local actor = __MCF_SCOPE.State.actors[i]
            if actor.playerId ~= nil then
                MCF_Invoke(V.SyncActor, actor, sharedFrame)
            end
        end
    end
-- 图腾触发动画：物理帧里摘掉播完的共享记录（显示帧只读）
    if MCFPlayers ~= nil and type(MCFPlayers.TotemAnim) == "table"
        and type(MCFPlayers.TotemAnim.Step) == "function" then
        MCF_Invoke(MCFPlayers.TotemAnim.Step, sharedFrame)
    end
-- 死亡观战：本机人物倒地时推进 A/D 目标列表与倒计时 HUD
    local spectate = (MCFPlayers ~= nil) and MCFPlayers.Spectate or nil
    if spectate ~= nil and type(spectate.Update) == "function" then
        MCF_Invoke(spectate.Update, controlled, __MCF_SCOPE.State.sharedFrame or tick, __MCF_SCOPE.State.localPlayerId)
    end
-- 死亡播报：读共同记录里刚落下的死亡，各端各自弹右上角弹条
    if MCFPlayers ~= nil and type(MCFPlayers.DeathFeed) == "table"
        and type(MCFPlayers.DeathFeed.Update) == "function" then
        MCF_Invoke(MCFPlayers.DeathFeed.Update, __MCF_SCOPE.State.sharedFrame or tick)
    end
-- 镜头在物理帧末尾更新：此时人物坐标、落地吸附和姿态已全部确定
    MCF_Invoke(__MCF_SCOPE.Actors.UpdateFollowCamera, dt)
end
-- 物理帧镜头跟随：镜头、人物 rig、血条统一使用同一个物理坐标，不做任何额外缓动
function __MCF_SCOPE.Actors.UpdateFollowCamera(stepDt)
    if not __MCF_SCOPE.Config.followCamera then
        __MCF_SCOPE.Actors.ReleaseCamera()
        return false
    end
    local spectate = (MCFPlayers ~= nil) and MCFPlayers.Spectate or nil
    local focus = nil
    if spectate ~= nil and type(spectate.FocusActor) == "function" then
        local okFocus, got = MCF_Invoke(spectate.FocusActor)
        if okFocus then focus = got end
    end
    local spectating = (spectate ~= nil and spectate.active == true)
    local camActor = focus
    if camActor == nil and not spectating then camActor = __MCF_SCOPE.State.controlled end
    if camActor == nil then return false end
    return __MCF_SCOPE.Actors.FollowCamera(camActor, camActor.x, camActor.y, true, stepDt)
end
-- 镜头跟随被操控的人物
function __MCF_SCOPE.Actors.FollowCamera(actor, footX, footY, direct, stepDt)
    if actor == nil then return false end
    local Camera = MCFActors.Camera
    if Camera == nil then return false end
    local unit = __MCF_SCOPE.Control.UnitOf(actor)
    local sup = __MCF_SCOPE.Actors.UpSign()
-- 人物坐标是脚底，镜头对准腰部（cameraFocusLift 格）才在画面正中
    local x = tonumber(footX) or actor.x
    local y = (tonumber(footY) or actor.y) + sup * (__MCF_SCOPE.Config.cameraFocusLift * unit)
    local st = __MCF_SCOPE.State.follow
-- 还有操控键按着（尤其是蹲下的 S）：不算静止，镜头必须留在脚本手里。
    local inputHeld = __MCF_SCOPE.Control.AnyActionKeyHeld(__MCF_SCOPE.Config)
    local userLocked = false
    do
        local UIState = (MCFPlayers ~= nil) and MCFPlayers.UIState or nil
        if type(UIState) == "table" and type(UIState.IsUserLocked) == "function" then
            local okU, v = MCF_Invoke(UIState.IsUserLocked)
            if okU and v == true then userLocked = true end
        end
    end
    if not userLocked then
        if Camera.locked then Camera.Unlock() end
-- 记录点清空：下次重新锁定时按"首次接管"处理（moved = true → 强制写一次）
        st.x, st.y = nil, nil
        st.still = 0
        return false
    end
    local thr = tonumber(__MCF_SCOPE.Config.cameraMoveEps) or 0.5
    if direct then thr = 0.05 end
    local moved
    if st.x == nil then
        moved = true
    else
        moved = (math.abs(x - st.x) > thr) or (math.abs(y - st.y) > thr)
    end
    if moved or inputHeld then
        if moved then
            st.x, st.y = x, y
        end
        st.still = 0
-- 从"已交还"重新接管时要强制写一次镜头：lastX 还是交还前的值，
-- 不强制的话 Follow 会以为镜头没动，玩家看不到镜头被收回人物身上。
        local relock = not Camera.locked
        Camera.Lock()
-- 每局第一次接管镜头：把视角缩放到操控的人物身上（config/camera.lua 的
-- START_ZOOM，0 = 引擎允许的最近一档）。之后玩家自己缩放/平移不再覆盖。
-- ★ Begin 必须在 FocusOnActor 之前：Begin 会读回并记下玩家原来的视角，
--   反过来的话它读回的旧缩放会把刚设置的开局缩放盖掉，开局看起来没放大。
--   写失败（镜头接口还没就绪）时 startZoomDone 不会置位，下一帧继续重试。
        if Camera.startZoomDone ~= true and type(Camera.Begin) == "function" then
            Camera.Begin()
            if type(Camera.FocusOnActor) == "function" then
                Camera.FocusOnActor(x, y)
            end
        end
        return Camera.Follow(x, y, relock, direct)
    end
    local dtStill = tonumber(stepDt)
    if dtStill == nil then dtStill = __MCF_SCOPE.State.lastDt or 0 end
    st.still = st.still + dtStill
    if __MCF_SCOPE.Config.cameraAutoRelease == true
        and st.still >= (__MCF_SCOPE.Config.cameraReleaseSeconds or 3) then
-- 静止够久且没有按键：交还镜头让玩家自己缩放/平移，这时也不再写镜头
        Camera.Unlock()
        return true
    end
    return Camera.Follow(x, y, false, direct)
end
-- 停止跟随（交还镜头）
function __MCF_SCOPE.Actors.ReleaseCamera()
    __MCF_SCOPE.State.follow = { x = nil, y = nil, still = 0 }
    local Camera = MCFActors.Camera
    if Camera ~= nil then Camera.Release() end
end
-- 皮肤面板（按 P 打开）
-- 说明：
-- · 控件名统一 MCFA_ 前缀，避免和其他模组撞名；
-- · 面板是纯 HUD 控件，屏幕坐标，不参与世界渲染；
-- · 点击按钮 -> Actors.SetSkin -> 立即换掉当前操控人物的模型；
-- · 没有操控人物时，切换的是“默认皮肤”，下次 Ctrl+B 生成就用它。
__MCF_SCOPE.SKIN_PANEL_NAME = "MCFA_SKIN_PANEL"
__MCF_SCOPE.SKIN_TITLE_NAME = "MCFA_SKIN_TITLE"
__MCF_SCOPE.SKIN_STATUS_NAME = "MCFA_SKIN_STATUS"
__MCF_SCOPE.SKIN_HINT_NAME = "MCFA_SKIN_HINT"
__MCF_SCOPE.SKIN_BTN_PREFIX = "MCFA_SKIN_BTN_"
__MCF_SCOPE.SKIN_FACE_PREFIX = "MCFA_SKIN_FACE_"
__MCF_SCOPE.SKIN_LABEL_PREFIX = "MCFA_SKIN_LABEL_"
__MCF_SCOPE.SKIN_PG_PREV = "MCFA_SKIN_PG_PREV"
__MCF_SCOPE.SKIN_PG_NEXT = "MCFA_SKIN_PG_NEXT"
__MCF_SCOPE.SKIN_PG_TXT = "MCFA_SKIN_PG_TXT"
function __MCF_SCOPE.SkinPanelExists()
    return type(ControlExists) == "function" and ControlExists("", __MCF_SCOPE.SKIN_PANEL_NAME)
end
-- 引擎的 Colour() 在 core 里；万一没有就退回普通表，至少不崩
function __MCF_SCOPE.SkinColour(r, g, b, a)
    if type(Colour) == "function" then return Colour(r, g, b, a) end
    return { r, g, b, a }
end
-- 当前应该高亮的皮肤：被操控人物的 skinId，否则默认皮肤
function __MCF_SCOPE.Actors.CurrentSkin()
    local a = __MCF_SCOPE.State.controlled
    if a ~= nil and a.skinId ~= nil then return a.skinId end
    return __MCF_SCOPE.Skin.DEFAULT
end
-- 已注册皮肤列表：{ { id=, name= }, ... }
-- panelHidden 的模型（村民等 NPC）只在世界里用，不进玩家的皮肤面板
function __MCF_SCOPE.Actors.SkinList()
    local out = {}
    local ids = __MCF_SCOPE.Skin.Names()
    for i = 1, #ids do
        local id = ids[i]
        local def = __MCF_SCOPE.Skin.Get(id)
        if def == nil or def.panelHidden ~= true then
            out[#out + 1] = { id = id, name = (def and def.name) or id }
        end
    end
    return out
end
-- 刷新面板文字 / 当前项高亮
-- 界面文案二选一：_MCF_actors 没有语言表，按引擎语言判断中文/英文
function __MCF_SCOPE.LangPickLine(zh, en)
    if type(MCFPlayers) == "table" and type(MCFPlayers.LangPick) == "function" then
        return MCFPlayers.LangPick(zh, en)
    end
    return zh
end
-- 奔跑模式：Config.sprintMode 是唯一真源，Control.SprintActive 每帧现读，
-- 所以这里直接改运行期配置即可生效，不需要重载或跨端同步。
function __MCF_SCOPE.Actors.SprintModeIsHold()
    local cfg = __MCF_SCOPE.Config
    return type(cfg) == "table" and cfg.sprintMode == "hold"
end
function __MCF_SCOPE.Actors.SprintModeToast(mode)
    local colour = __MCF_SCOPE.SkinColour(180, 220, 255, 255)
-- 中文环境由 MCF_DuiToast 取 lang/dui.lua 的宽字符词条；其它语言用英文兜底
    if type(MCF_DuiToast) == "function" then
        local key = (mode == "hold") and "toast_run_mode_hold" or "toast_run_mode_toggle"
        local fallback = (mode == "hold")
            and "Sprint mode: hold (hold Shift to run)"
            or "Sprint mode: toggle (press again to toggle)"
        local ok = MCF_DuiToast(key, "MCF_RUN_MODE", fallback, 3, colour)
        return ok == true
    end
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local text = (mode == "hold")
        and "Sprint mode: hold (hold Shift to run)"
        or "Sprint mode: toggle (press again to toggle)"
    local ok = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_RUN_MODE", text, 3, colour)
    return ok == true
end
function __MCF_SCOPE.Actors.SetSprintMode(mode, silent)
    local cfg = __MCF_SCOPE.Config
    if type(cfg) ~= "table" then return "toggle" end
    local nextMode = (mode == "hold") and "hold" or "toggle"
    local changed = (cfg.sprintMode ~= nextMode)
    cfg.sprintMode = nextMode
-- 切到按住模式时清掉上一次"切换模式"留下的奔跑态，否则一进按住模式就在跑
    if nextMode == "hold" and type(__MCF_SCOPE.Control) == "table"
        and type(__MCF_SCOPE.Control.SetSprint) == "function" then
        MCF_Invoke(__MCF_SCOPE.Control.SetSprint, false)
    end
    if changed and silent ~= true then
        __MCF_SCOPE.Actors.SprintModeToast(nextMode)
    end
    return nextMode
end
function __MCF_SCOPE.Actors.ToggleSprintMode()
    local nextMode = __MCF_SCOPE.Actors.SprintModeIsHold() and "toggle" or "hold"
    return __MCF_SCOPE.Actors.SetSprintMode(nextMode)
end
function __MCF_SCOPE.Actors.SkinPanelRefresh()
    if not __MCF_SCOPE.SkinPanelExists() then return false end
    local current = __MCF_SCOPE.Actors.CurrentSkin()
    local def = __MCF_SCOPE.Skin.Get(current)
    local name = (def and def.name) or tostring(current or "?")
    local prefix
    if __MCF_SCOPE.State.controlled ~= nil then
        prefix = __MCF_SCOPE.LangPickLine("当前操控: ", "controlling: ")
    else
        prefix = __MCF_SCOPE.LangPickLine("默认皮肤: ", "default skin: ")
    end
    if type(SetControlText) == "function" then
        MCF_Invoke(SetControlText, __MCF_SCOPE.SKIN_PANEL_NAME, __MCF_SCOPE.SKIN_STATUS_NAME, prefix .. name)
    end
-- 当前皮肤头像全亮 + 名字黄色，其他头像压暗 + 名字灰色
    local parent = __MCF_SCOPE.SKIN_PANEL_NAME
    if type(ControlExists) ~= "function" then return true end
    for _, tile in pairs(__MCF_SCOPE.State.skinPanel.tiles or {}) do
        local cur = tile.id == current
        if ControlExists(parent, tile.face) then
            MCF_Invoke(SetControlColour, parent, tile.face,
                cur and __MCF_SCOPE.SkinColour(255, 255, 255, 255)
                    or __MCF_SCOPE.SkinColour(150, 150, 150, 255))
        end
        if ControlExists(parent, tile.label) then
            MCF_Invoke(SetControlColour, parent, tile.label,
                cur and __MCF_SCOPE.SkinColour(255, 230, 120, 255)
                    or __MCF_SCOPE.SkinColour(165, 165, 165, 255))
        end
    end
    return true
end
-- 控件坐标系：SetControlFrame(1) 是 FRAME_WORLD（世界坐标），items 模块的
-- 掉落物图标是世界锚定的才用它；HUD 控件必须在 FRAME_SCREEN(0) 里建。
-- 上一版把面板控件包进了世界帧，结果整个面板散落到了地图上（白色方块）。
-- 这里显式设回屏幕帧再建，用完恢复（0=屏幕 1=世界 2=右键菜单）。
local function WithScreenFrame(fn)
    if type(fn) ~= "function" then return nil end
    local previous
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return results[1]
end
-- 面板布局：6 列头像格，每页 24 个（4 行）。头像贴图预生成 64x64
-- （ui/skin64/），原生 1:1 显示，不经过引擎缩放，像素不会糊。
-- ★ 改 SKIN_CELL 时必须同步重生成头像贴图（tools/gen_skin_preview_small.py
--   写 _MCF/ui/skin64 与各皮肤包 ui/skin64），否则引擎会缩放贴图、像素发糊。
local SKIN_COLS = 6
local SKIN_PAGE = 24      -- 每页头像数（6 列 x 4 行），超出自动出翻页条
local SKIN_CELL = 64
local SKIN_PAD_X = 12
local SKIN_PAD_Y = 10
local SKIN_PITCH_X = 78   -- 列距 = 64 + 14 缝
local SKIN_PITCH_Y = 88   -- 行距 = 64 + 名字行 + 空
local SKIN_GRID_Y = 62   -- 标题行 + 当前皮肤行各占一行，网格从第二行下方开始
-- 皮肤名字号自适应：64px 格宽只放得下约 3 个 ASCII 字符，
-- 超出就降一号字；降完还超列距（78px）的名字截尾加 "…"，
-- 否则会压到右边相邻的格子。
local SKIN_LABEL_STYLE_BIG = "Normal"
local SKIN_LABEL_STYLE_SMALL = "Fine"
local SKIN_LABEL_PX_BIG = 17   -- Normal 的 ASCII 字宽估算
local SKIN_LABEL_PX_SMALL = 10 -- Fine 的 ASCII 字宽估算
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
-- 按像素宽估算（ASCII 半角、非 ASCII 按全角算）
local function LabelPx(text, asciiPx)
    local total = 0
    for ch in string.gmatch(tostring(text or ""), UTF8_CHAR) do
        local b = ch:byte(1)
        if b ~= nil and b < 0x80 then
            total = total + ((ch == " ") and asciiPx * 0.62 or asciiPx)
        else
            total = total + asciiPx * 2
        end
    end
    return total
end
local function SkinLabelStyle(text)
    if LabelPx(text, SKIN_LABEL_PX_BIG) > SKIN_CELL then return SKIN_LABEL_STYLE_SMALL end
    return SKIN_LABEL_STYLE_BIG
end
-- 名字显示文本：先定字号，再用该字号量；比列距还宽就截尾加 "…"
local function SkinLabelText(text)
    local s = tostring(text or "")
    local style = SkinLabelStyle(s)
    local asciiPx = (style == SKIN_LABEL_STYLE_SMALL) and SKIN_LABEL_PX_SMALL or SKIN_LABEL_PX_BIG
    local budget = SKIN_PITCH_X - 4
    if LabelPx(s, asciiPx) <= budget then return s end
    local ellPx = LabelPx("…", asciiPx)
    local out, used = {}, 0
    for ch in string.gmatch(s, UTF8_CHAR) do
        local w = LabelPx(ch, asciiPx)
        if used + w > budget - ellPx then break end
        out[#out + 1] = ch
        used = used + w
    end
    if #out == 0 then return "…" end
    return table.concat(out) .. "…"
end
-- 建面板（只建一次）
function __MCF_SCOPE.Actors.SkinPanelBuild()
-- 上一局/旧脚本留下的控件先删掉，保证按钮列表和当前皮肤表一致
    if __MCF_SCOPE.SkinPanelExists() and type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, "", __MCF_SCOPE.SKIN_PANEL_NAME)
    end
    __MCF_SCOPE.State.skinPanel.buttons = {}
    __MCF_SCOPE.State.skinPanel.tiles = nil
    __MCF_SCOPE.State.skinPanel.tilesPending = nil
    __MCF_SCOPE.State.skinPanel.tileTries = nil
    if type(AddSpriteControl) ~= "function" or type(AddTextButtonControl) ~= "function" then
        return false
    end
    local list = __MCF_SCOPE.Actors.SkinList()
    if #list == 0 then return false end
-- 分页：每页 24 个（6x4），页数 > 1 时底部出翻页条
    local pageCount = math.max(1, math.ceil(#list / SKIN_PAGE))
    local page = math.max(1, math.min(tonumber(__MCF_SCOPE.State.skinPanel.page) or 1, pageCount))
    __MCF_SCOPE.State.skinPanel.page = page
    __MCF_SCOPE.State.skinPanel.pageCount = pageCount
    __MCF_SCOPE.State.skinPanel.lastBuiltPage = page
    local start = (page - 1) * SKIN_PAGE + 1
    local stop = math.min(start + SKIN_PAGE - 1, #list)
    local rows = math.ceil((stop - start + 1) / SKIN_COLS)
    local pageRowH = (pageCount > 1) and 22 or 0
    local w = SKIN_PAD_X * 2 + SKIN_COLS * SKIN_PITCH_X - (SKIN_PITCH_X - SKIN_CELL)
-- 底部预留：皮肤名行(14) + 翻页条(pageRowH) + 提示行(18) + 边距
    local h = SKIN_GRID_Y + (rows - 1) * SKIN_PITCH_Y + SKIN_CELL + 38 + pageRowH
-- 根控件就是背景：纯白 8x8 贴图 + 深色 tint，子控件跟着一起显示/隐藏
    WithScreenFrame(function()
        MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.SKIN_PANEL_NAME,
            path .. "/ui/tex.png", ANCHOR_TOP_LEFT,
            Vec3(w, h, 0), Vec3(40, 120, 0), false)
    end)
    if not __MCF_SCOPE.SkinPanelExists() then return false end
    MCF_Invoke(SetControlColour, "", __MCF_SCOPE.SKIN_PANEL_NAME, __MCF_SCOPE.SkinColour(16, 16, 20, 230))
    local parent = __MCF_SCOPE.SKIN_PANEL_NAME
-- 标题条：标题在上，当前皮肤名另起一行放在标题下方
    WithScreenFrame(function()
        MCF_Invoke(AddTextControl, parent, __MCF_SCOPE.SKIN_TITLE_NAME,
            __MCF_SCOPE.LangPickLine("人物皮肤 / Skin", "Character skin"),
            ANCHOR_TOP_LEFT, Vec3(SKIN_PAD_X, SKIN_PAD_Y, 0), false, "Heading")
        MCF_Invoke(AddTextControl, parent, __MCF_SCOPE.SKIN_STATUS_NAME, "",
            ANCHOR_TOP_LEFT, Vec3(SKIN_PAD_X, SKIN_PAD_Y + 24, 0), false, "Readout")
    end)
    MCF_Invoke(SetControlColour, parent, __MCF_SCOPE.SKIN_TITLE_NAME, __MCF_SCOPE.SkinColour(255, 230, 120, 255))
    __MCF_SCOPE.State.skinPanel.buttons = {}
    local tiles = {}
    WithScreenFrame(function()
        for i = start, stop do
            local entry = list[i]
            local k = i - start + 1  -- 页内序号：控件名按页稳定
            local col = (k - 1) % SKIN_COLS
            local row = math.floor((k - 1) / SKIN_COLS)
            local x = SKIN_PAD_X + col * SKIN_PITCH_X
            local y = SKIN_GRID_Y + row * SKIN_PITCH_Y
            local btn = __MCF_SCOPE.SKIN_BTN_PREFIX .. k
            local face = __MCF_SCOPE.SKIN_FACE_PREFIX .. k
            local label = __MCF_SCOPE.SKIN_LABEL_PREFIX .. k
            __MCF_SCOPE.State.skinPanel.buttons[btn] = entry.id
            local def = __MCF_SCOPE.Skin.Get(entry.id)
            local hasFace = def ~= nil and def.preview ~= nil
-- 头像贴图按模型自己的模组根拼（内置皮肤 = 本模组，皮肤包皮肤 = 皮肤包模组，
-- 注册时 def.path 已冻结为皮肤包的模组根）
            local texBase = nil
            if hasFace then
                texBase = tostring(def.path or MCFActors.MOD_PATH or path)
            end
-- 头像 + 名字 + 盖在"头像+名字"上的透明点击区（空格文本 = 不可见按钮）
            if hasFace then
                MCF_Invoke(AddSpriteControl, parent, face,
                    texBase .. "/ui/skin64/" .. tostring(def.preview),
                    ANCHOR_TOP_LEFT, Vec3(SKIN_CELL, SKIN_CELL, 0), Vec3(x, y, 0), false)
            end
            MCF_Invoke(AddTextControl, parent, label, SkinLabelText(entry.name),
                ANCHOR_TOP_LEFT, Vec3(x, y + SKIN_CELL + 2, 0), false, SkinLabelStyle(entry.name))
            MCF_Invoke(AddTextButtonControl, parent, btn, " ",
                ANCHOR_TOP_LEFT, Vec3(x, y, 0), false, "Normal")
            MCF_Invoke(SetControlSize, parent, btn, Vec3(SKIN_CELL, SKIN_CELL + 14, 0))
            tiles[#tiles + 1] = {
                id = entry.id, name = entry.name,
                face = face, label = label, btn = btn,
                tex = hasFace and (texBase .. "/ui/skin64/" .. tostring(def.preview)) or nil,
                hasFace = hasFace, x = x, y = y,
            }
        end
    end)
    __MCF_SCOPE.State.skinPanel.tiles = tiles
    __MCF_SCOPE.State.skinPanel.tilesPending = true
-- 翻页条（只有一页时不显示）
    if pageCount > 1 then
        local pageY = h - 34
        WithScreenFrame(function()
            MCF_Invoke(AddTextButtonControl, parent, __MCF_SCOPE.SKIN_PG_PREV, "<",
                ANCHOR_TOP_LEFT, Vec3(w / 2 - 46, pageY, 0), false, "Normal")
            MCF_Invoke(SetControlSize, parent, __MCF_SCOPE.SKIN_PG_PREV, Vec3(26, 20, 0))
            MCF_Invoke(AddTextControl, parent, __MCF_SCOPE.SKIN_PG_TXT,
                tostring(page) .. "/" .. tostring(pageCount),
                ANCHOR_TOP_LEFT, Vec3(w / 2 - 10, pageY + 3, 0), false, "Normal")
            MCF_Invoke(AddTextButtonControl, parent, __MCF_SCOPE.SKIN_PG_NEXT, ">",
                ANCHOR_TOP_LEFT, Vec3(w / 2 + 18, pageY, 0), false, "Normal")
            MCF_Invoke(SetControlSize, parent, __MCF_SCOPE.SKIN_PG_NEXT, Vec3(26, 20, 0))
        end)
    end
    WithScreenFrame(function()
        MCF_Invoke(AddTextControl, parent, __MCF_SCOPE.SKIN_HINT_NAME,
            __MCF_SCOPE.LangPickLine("P 关闭 · 点头像切换", "P close · click to switch"),
            ANCHOR_TOP_LEFT, Vec3(SKIN_PAD_X, h - 20, 0), false, "Fine")
    end)
    MCF_Invoke(SetControlColour, parent, __MCF_SCOPE.SKIN_HINT_NAME, __MCF_SCOPE.SkinColour(180, 180, 180, 255))
    __MCF_SCOPE.State.skinPanel.built = true
    return true
end
-- 头像补建：万一仍有控件创建失败，这里兜底。
-- 本函数只在显示帧（SkinPanelFrameTick）里跑，缺什么补什么，补齐或重试超限为止
function __MCF_SCOPE.Actors.SkinPanelEnsureTiles()
    local sp = __MCF_SCOPE.State.skinPanel
    if sp == nil or sp.built ~= true or sp.tilesPending ~= true then return end
    if type(ControlExists) ~= "function" then return end
    local parent = __MCF_SCOPE.SKIN_PANEL_NAME
    if not __MCF_SCOPE.SkinPanelExists() then return end
    sp.tileTries = (sp.tileTries or 0) + 1
    local missing = false
    for _, tile in ipairs(sp.tiles or {}) do
        local need = nil
        if tile.hasFace and tile.tex ~= nil and not ControlExists(parent, tile.face) then
            need = need or {}
            need[#need + 1] = "face"
        end
        if not ControlExists(parent, tile.label) then
            need = need or {}
            need[#need + 1] = "label"
        end
        if not ControlExists(parent, tile.btn) then
            need = need or {}
            need[#need + 1] = "btn"
        end
        if need ~= nil then
            missing = true
            WithScreenFrame(function()
                for _, what in ipairs(need) do
                    if what == "face" then
                        MCF_Invoke(AddSpriteControl, parent, tile.face, tile.tex,
                            ANCHOR_TOP_LEFT, Vec3(SKIN_CELL, SKIN_CELL, 0), Vec3(tile.x, tile.y, 0), false)
                    elseif what == "label" then
                        MCF_Invoke(AddTextControl, parent, tile.label, SkinLabelText(tile.name),
                            ANCHOR_TOP_LEFT, Vec3(tile.x, tile.y + SKIN_CELL + 2, 0), false, SkinLabelStyle(tile.name))
                    elseif what == "btn" then
                        MCF_Invoke(AddTextButtonControl, parent, tile.btn, " ",
                            ANCHOR_TOP_LEFT, Vec3(tile.x, tile.y, 0), false, "Normal")
                        MCF_Invoke(SetControlSize, parent, tile.btn, Vec3(SKIN_CELL, SKIN_CELL + 14, 0))
                    end
                end
            end)
        end
    end
    if not missing or sp.tileTries >= 60 then
        sp.tilesPending = nil
    else
        __MCF_SCOPE.Actors.SkinPanelRefresh()
    end
end
-- 显示 / 隐藏 / 切换面板
-- 按键回调里只改状态，控件的实际 创建/显示/隐藏 延迟到显示帧兑现
-- （SkinPanelFrameTick，由 OnUpdate 驱动）：
-- · 物理帧上下文（按键回调）里建控件会被引擎丢掉一部分（items 模块同款怪癖）；
-- · 建出来的面板必须落在 FRAME_SCREEN，SkinPanelBuild 内部用 WithScreenFrame 保底
function __MCF_SCOPE.Actors.SkinPanel(show)
    local sp = __MCF_SCOPE.State.skinPanel
    if show == nil then
        show = not (sp.visible or sp.pendingShow == true)
    end
    if show then
-- 状态立即生效（再按 P 马上能关），控件操作等下一显示帧
        sp.visible = true
        sp.pendingShow = true
        sp.pendingHide = nil
        return true
    end
    sp.visible = false
    sp.pendingShow = nil
    sp.pendingHide = true
    return true
end
function __MCF_SCOPE.Actors.ToggleSkinPanel()
    return __MCF_SCOPE.Actors.SkinPanel(not __MCF_SCOPE.State.skinPanel.visible)
end
-- 显示帧兑现面板的 延迟显示 / 延迟隐藏 / 翻页重建 / 头像补建（每显示帧最多做一件）
function __MCF_SCOPE.Actors.SkinPanelFrameTick()
    local sp = __MCF_SCOPE.State.skinPanel
    if sp == nil then return end
    if sp.pendingShow == true or sp.pendingRebuild == true then
        local showing = sp.visible == true
        sp.pendingShow = nil
        sp.pendingRebuild = nil
        if showing then
            if not __MCF_SCOPE.Actors.SkinPanelBuild() then return end
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, "", __MCF_SCOPE.SKIN_PANEL_NAME, true)
            end
            __MCF_SCOPE.Actors.SkinPanelRefresh()
        end
    elseif sp.pendingHide == true then
        sp.pendingHide = nil
        if __MCF_SCOPE.SkinPanelExists() and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", __MCF_SCOPE.SKIN_PANEL_NAME, false)
        end
    elseif sp.visible == true then
        __MCF_SCOPE.Actors.SkinPanelEnsureTiles()
    end
end
-- 翻页：循环式（末页">"回到第 1 页）。面板开着时下一显示帧整版重建
function __MCF_SCOPE.Actors.SkinPage(delta)
    local sp = __MCF_SCOPE.State.skinPanel
    if sp == nil then return false end
    local count = math.max(1, tonumber(sp.pageCount) or 1)
    local page = ((tonumber(sp.page) or 1) - 1 + (tonumber(delta) or 0)) % count + 1
    sp.page = page
-- 面板开着且页码真的变了才重建（滚轮在同一页上滚动时只吞事件不重建）
    if (sp.visible == true or sp.pendingShow == true)
        and page ~= (tonumber(sp.lastBuiltPage) or 0) then
        sp.pendingShow = nil
        sp.pendingRebuild = true
    end
    return true
end
-- 切换皮肤：actor 省略时切当前被操控的人物；没有操控人物就只改默认皮肤。
