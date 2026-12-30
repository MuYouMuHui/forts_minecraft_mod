-- skins：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
-- 皮肤归属的队伍号（广播键 / 恢复键，两边必须同源）：
-- 优先被操控（或指定）人物身上绑定的 teamId，读不到退回引擎的本机队伍号。
-- 返回 nil = 两边都拿不到（面板/世界没就绪），调用方自行决定跳过还是重试。
local function SkinTeamId(actor)
    local t = nil
    if type(actor) == "table" then t = tonumber(actor.teamId) end
    if t == nil and type(GetLocalTeamId) == "function" then
        local ok, v = pcall(GetLocalTeamId)
        if ok and tonumber(v) ~= nil then t = tonumber(v) end
    end
    if t ~= nil and t > 0 then return math.floor(t) end
    return nil
end
-- 皮肤选择写进共享 data（广播接收端 + 本机选择端都走这一个口）：
-- data.mcfSkinByTeam[teamId] = skinId。data 各端独立演化、中途加入时才从
-- 主机同步快照 —— 所以每个客户端都要存自己收到的那份，重进 / 加入时才有得取。
local function StoreSkinToData(teamId, skinId)
    if type(data) ~= "table" then return false end
    if teamId == nil or teamId <= 0 then return false end
    if type(skinId) ~= "string" or skinId == "" then return false end
    data.mcfSkinByTeam = data.mcfSkinByTeam or {}
    data.mcfSkinByTeam[teamId] = skinId
    return true
end
function __MCF_SCOPE.Actors.SetSkin(skinId, actor, broadcast)
    local def = __MCF_SCOPE.Skin.Get(skinId)
    if def == nil then return false end
-- broadcast：false = 不广播（退出重进后的本地恢复）；nil/true = 广播
--（面板选择 / 外部 API 都算"玩家选择"，按需求下发全端存 data）
    __MCF_SCOPE.State.pendingSkin = {
        skinId = skinId, actor = actor, broadcast = (broadcast ~= false),
    }
    return true
end
-- 在物理帧里兑现皮肤切换请求
function __MCF_SCOPE.Actors.ApplyPendingSkin()
    local req = __MCF_SCOPE.State.pendingSkin
    if req == nil then return end
    __MCF_SCOPE.State.pendingSkin = nil
    local skinId = req.skinId
    local target = req.actor or __MCF_SCOPE.State.controlled
    if target ~= nil and target.dead ~= true then
        if not target:SetSkin(skinId) then return end
-- 模型高度可能不同，重新吸一次地面，避免脚卡进方块
        if __MCF_SCOPE.Control.SettleOnGround ~= nil then
            __MCF_SCOPE.Control.SettleOnGround(target, __MCF_SCOPE.Config)
        end
        target:ApplyPose(__MCF_SCOPE.State.nowSec or 0, 0)
    end
-- 下次 Ctrl+B 生成也用这个皮肤
    __MCF_SCOPE.Skin.SetDefault(skinId)
    if __MCF_SCOPE.State.skinPanel.built then __MCF_SCOPE.Actors.SkinPanelRefresh() end
    local def = __MCF_SCOPE.Skin.Get(skinId)
    __MCF_SCOPE.Emit(string.format("skin -> %s (%s)", tostring(skinId), tostring(def and def.name or "?")))
-- ★ 玩家选择皮肤（需求）：广播 (teamId, skinId) 给全部客户端，各端存进
-- data.mcfSkinByTeam；退出重进 / 中途加入时按队取回再应用。本机先写一份
--（SendScriptEvent 有回环，这里写重复值无副作用 —— 防回环路径失效）。
-- 活着的 ghost 不走这条：对方下一次 pose 广播自带 skinId，OnPose 见皮肤变了
-- 会整套重建 ghost。这条广播只负责"重进之后还能恢复"。
    if req.broadcast ~= false then
        local teamId = SkinTeamId(target)
        if StoreSkinToData(teamId, skinId) then
            if type(SendScriptEvent) == "function" then
                local payload = tostring(teamId) .. "|" .. tostring(skinId)
                MCF_Invoke(SendScriptEvent, "MCF_PlayerSkinSel",
                    string.format("%q", payload), MCF_Target("_mcf_players"), true)
            end
        end
    end
end
-- 接收端：别人的皮肤选择（"teamId|skinId"）—— 只存 data，不动本机模型。
-- 远端玩家的模型由 pose 广播里的 skinId 驱动（OnPose 见皮肤变了自动重建）。
function MCF_PlayerSkinSel(params)
    if type(params) ~= "string" then return false end
    local teamS, skin = params:match("^([^|]+)|([^|]+)$")
    if teamS == nil then return false end
-- 皮肤名理论上是 snake_case，防御性去分隔符，配置写错也不串包
    skin = tostring(skin):gsub("|", "")
    return StoreSkinToData(math.floor(tonumber(teamS) or 0), skin)
end
-- 退出重进 / 中途加入 / 新一局：从共享 data 取回本队选过的皮肤再应用。
-- ★ 时机（需求）：Update 第一次调用且 frame ~= 1 —— data 要到 Update 首帧
-- 才从主机同步，frame 1 上读到的还是同步前的空表。调用方保证只在
-- frame ~= 1 时进来；这里内部决定"完成 / 继续等"：
-- · data 还没同步出 mcfSkinByTeam / 队伍号没就绪 -> 等下一帧再试
-- · 没有记录（本队从来没选过皮肤）/ 皮肤本机没注册   -> 完成，不再试
-- · 人物还没重建好（重进接管流程未完成）             -> 等下一帧再试
-- · 应用成功                                         -> 完成
function __MCF_SCOPE.Actors.RestoreSkinFromData()
    if type(data) ~= "table" then return end
    local byTeam = data.mcfSkinByTeam
    if type(byTeam) ~= "table" then
        __MCF_SCOPE.State.skinRestoreDone = true
        return
    end
    local teamId = SkinTeamId(__MCF_SCOPE.State.controlled)
    if teamId == nil then return end   -- 队伍号没就绪：下一帧再试
    local skinId = byTeam[teamId]
    if type(skinId) ~= "string" or skinId == ""
        or __MCF_SCOPE.Skin.Get(skinId) == nil then
-- 没选过 / 皮肤包不在本机：到此为止，不再每帧尝试
        __MCF_SCOPE.State.skinRestoreDone = true
        return
    end
    local ctl = __MCF_SCOPE.State.controlled
    if ctl == nil or ctl.dead == true then return end   -- 人物未重建好：下一帧再试
    __MCF_SCOPE.State.skinRestoreDone = true
-- 恢复是本机行为，不回播广播（broadcast = false）
    __MCF_SCOPE.Actors.SetSkin(skinId, nil, false)
    __MCF_SCOPE.Emit("skin restored from data: " .. tostring(skinId))
end
-- 右键工作台后延迟到物理帧打开：输入回调里不建控件。
function __MCF_SCOPE.Actors.ApplyPendingWorkbench()
    local req = __MCF_SCOPE.State.pendingWorkbench
    if req == nil then return end
    __MCF_SCOPE.State.pendingWorkbench = nil
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) then return end
    if MCFPlayers == nil or MCFPlayers.Workbench == nil then return end
    local ok, opened = MCF_Invoke(MCFPlayers.Workbench.Open, actor, req.col, req.row)
    if not ok or opened ~= true then
        __MCF_SCOPE.Emit("workbench open failed: " .. tostring(opened))
    end
end
-- Alt+E 加经验：同样等到物理帧再跨脚本调用（输入回调里会被引擎丢弃）。
-- 载荷 "pid|levels"，由 _MCF 的 MCF_XP_GrantLevels 落到 data.mcfXP。
function __MCF_SCOPE.Actors.ApplyPendingXpGrant()
    local req = __MCF_SCOPE.State.pendingXpGrant
    if req == nil then return end
-- 输入回调不能跨脚本，权限在物理帧校验：见 config/grid.lua 的 DebugKeys
-- （"auto" = Skirmish/Sandbox 或装了 #Debug 解锁模组的多人局；"always" / "never"）。
    local allowed = false
    if type(McfDebugKeysAllowed) == "function" then
        local okD, value = MCF_Invoke(McfDebugKeysAllowed)
        allowed = (okD and value == true)
    end
    if not allowed then
        __MCF_SCOPE.State.pendingXpGrant = nil
        __MCF_SCOPE.State.pendingXpWait = nil
        __MCF_SCOPE.Emit("alt+e blocked: debug keys not allowed (config/grid.lua DebugKeys)")
        return
    end
-- ★ 重进对局的坑：载荷里的 pid 段是 0 表示按键那一刻还没认出本机人物
--   （重进后控制要等人物恢复 / SetControlled 接上才有 localPlayerId）。
--   旧实现直接丢掉请求 = "重进后 Alt+E 不生效"。现在每帧重试，
--   控制一接上就补发，最多等 250 帧（25 帧/秒 => 10 秒）。
    local pidS, lvS = tostring(req):match("^(%d+)|(%d+)$")
    local pid = tonumber(pidS) or 0
    if pid <= 0 then
        local controlled = __MCF_SCOPE.Actors.GetControlled()
        local resolved = (controlled and tonumber(controlled.playerId))
            or tonumber(__MCF_SCOPE.State.localPlayerId)
        if resolved == nil or resolved <= 0 then
            local wait = (tonumber(__MCF_SCOPE.State.pendingXpWait) or 0) + 1
            __MCF_SCOPE.State.pendingXpWait = wait
            if wait < 250 then return end
            __MCF_SCOPE.State.pendingXpGrant = nil
            __MCF_SCOPE.State.pendingXpWait = nil
            __MCF_SCOPE.Emit("alt+e dropped: no local player")
            return
        end
        pid = math.floor(resolved)
        req = string.format("%d|%s", pid, lvS or "100")
    end
    __MCF_SCOPE.State.pendingXpGrant = nil
    __MCF_SCOPE.State.pendingXpWait = nil
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), __MCF_SCOPE.TeamAny(),
        "MCF_XP_GrantLevels", { req }, nil)
    __MCF_SCOPE.Emit("alt+e xp grant " .. tostring(req) .. " ok=" .. tostring(ok)
        .. " ret=" .. tostring(ret))
-- ★ 共同快照还没到（重进时主包 data 实测要等上千帧）：请求不能丢，
--   放回队列下一帧重试，快照一落地就补发 —— 否则这一次按键白按，
--   还会被误当成"经验已经归零"。
    if ret ~= true then
        local wait = (tonumber(__MCF_SCOPE.State.pendingXpWait) or 0) + 1
        __MCF_SCOPE.State.pendingXpWait = wait
        if wait < 1500 then
            __MCF_SCOPE.State.pendingXpGrant = req
        else
            __MCF_SCOPE.State.pendingXpGrant = nil
            __MCF_SCOPE.State.pendingXpWait = nil
            __MCF_SCOPE.Emit("alt+e dropped: xp ledger not ready")
        end
    end
end
-- 引擎回调
function MCFActors.OnLoad()
-- 玩家数据表：中途加入时 data 已由房主恢复，Ensure 只补缺失结构
    if MCFPlayers ~= nil and MCFPlayers.Ensure ~= nil then MCFPlayers.Ensure() end
    __MCF_SCOPE.Emit("diag ui ui=" .. type(MCFPlayers and MCFPlayers.UI)
        .. " wb=" .. type(MCFPlayers and MCFPlayers.Workbench)
        .. " vitals=" .. type(MCFPlayers and MCFPlayers.Vitals)
        .. " uiState=" .. type(MCFPlayers and MCFPlayers.UIState))
-- 预编译全部动作（加载期一次性，运行期零字符串比较）
    local n = __MCF_SCOPE.Anim.BuildAll()
    __MCF_SCOPE.State.ready = true
-- 观战状态每局重置（控件是上一局删掉后重建的）
    if MCFPlayers ~= nil and MCFPlayers.Spectate ~= nil
        and type(MCFPlayers.Spectate.Reset) == "function" then
        MCF_Invoke(MCFPlayers.Spectate.Reset)
    end
-- 死亡播报每局重置（水印 / 行池 / 控件一并清掉）
    if MCFPlayers ~= nil and MCFPlayers.DeathFeed ~= nil
        and type(MCFPlayers.DeathFeed.Reset) == "function" then
        MCF_Invoke(MCFPlayers.DeathFeed.Reset)
    end
    __MCF_SCOPE.Emit("loaded v" .. tostring(__MCF_SCOPE.Actors.version) .. "  actions=" .. tostring(n))
-- 几何自检：脚底 / 胯 / 肩 / 头顶对不对得上
    local ok, why = __MCF_SCOPE.Skin.Validate()
    if ok then
        __MCF_SCOPE.EmitVerbose("skin geometry ok")
    else
        __MCF_SCOPE.Emit("SKIN GEOMETRY BAD: " .. tostring(why))
    end
end
-- 引擎入口：战斗开始（新局 / 中途加入 / 回放恢复共用）
function MCFActors.Load(gameStart)
    __MCF_SCOPE.State.disabled = nil
    __MCF_SCOPE.State.debugKeys = nil
    if __MCF_SCOPE.ScriptDisabled() then
        __MCF_SCOPE.Emit("script disabled: editor mode")
        return
    end
    MCFActors.OnLoad()
    OnStart()
end
-- 引擎回调：离开对局回菜单
function MCFActors.Cleanup()
    if __MCF_SCOPE.ScriptDisabled() then return end
    local controlled = __MCF_SCOPE.State.controlled
    if controlled ~= nil and MCFPlayers ~= nil
        and type(MCFPlayers.Save) == "function" then
        MCF_Invoke(MCFPlayers.Save, controlled, __MCF_SCOPE.State.sharedFrame or 0)
    end
-- 再主动广播一次"停放"：对端收到后立刻把这具身体原地留下、位置写回
-- data，不用干等 3 秒超时。网络若已断开，事件自然发不出去（有 MCF_Invoke
-- 兜底），对端照样会自己超时停放 —— 两条路都通向"人留在世界里"。
    if controlled ~= nil and MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.SendPark) == "function" then
        MCF_Invoke(MCFPlayers.Remote.SendPark, controlled)
    end
end
-- 引擎入口：重开战斗
function MCFActors.OnRestart()
    if __MCF_SCOPE.ScriptDisabled() then return end
    OnStart()
end
-- 对局开始：清掉上一局残留的人物、按键、地形缓存
function OnStart()
    __MCF_SCOPE.Actors.RemoveAll()
    __MCF_SCOPE.Control.Clear()
-- 开局：隐藏原版 HUD，并把镜头控制权交还
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table" then
        local U = MCFPlayers.UIState
        if type(U.ResetHUD) == "function" then MCF_Invoke(U.ResetHUD) end
        if type(U.Reset) == "function" then MCF_Invoke(U.Reset) end
        if type(U.HideHUD) == "function" then MCF_Invoke(U.HideHUD) end
    end
    __MCF_SCOPE.State.ctrlDown = false
    __MCF_SCOPE.State.shiftDown = false
    __MCF_SCOPE.State.nowSec = nil
-- 每局重置"开局自动出生"标记（见 Actors.TryAutoSpawn）
    __MCF_SCOPE.State.autoSpawnDone = false
    __MCF_SCOPE.State.localSpawnPlan = nil
    __MCF_SCOPE.State.autoSpawnTick = 0
-- 统一下发出生计划：等待计时清零，新一局重新等房主下发
    __MCF_SCOPE.State.planStartFrame = nil
    __MCF_SCOPE.State.planWaitLog = nil
    __MCF_SCOPE.State.autoSpawnErr = nil
-- Ctrl+K 自杀确认：新一局回到第一段
    __MCF_SCOPE.State.suicideStage = 0
    __MCF_SCOPE.State.suicideUntil = nil
    MCF_Invoke(__MCF_SCOPE.Actors.SuicideHintSet, nil)
    __MCF_SCOPE.State.solidCache = {}
    __MCF_SCOPE.State.solidCacheRev = nil
    __MCF_SCOPE.State.grid = nil
    __MCF_SCOPE.State.aliveCheck = nil
    __MCF_SCOPE.State.upSign = nil
    __MCF_SCOPE.State.pendingSkin = nil
-- 皮肤恢复：新一局 / 重进接管都要重新走一遍（从共享 data 按队取回）；
-- 25 帧延迟锚点也一并清零（见 Update 里的恢复门）
    __MCF_SCOPE.State.skinRestoreDone = false
    __MCF_SCOPE.State.skinRestoreAt = nil
-- Ctrl+B 一次性生成：新一局重新允许
    __MCF_SCOPE.State.spawnedOnce = false
-- Update 要重新走"从 data 重建玩家"（退出重进 / 中途加入共用）
    __MCF_SCOPE.State.syncedFromData = false
-- 重进接管控制器复位（wait -> rebuild -> watch，见 Actors.RejoinUpdate）
    __MCF_SCOPE.Actors.RejoinReset()
    __MCF_SCOPE.State.pendingIdentity = nil
    __MCF_SCOPE.State.pendingDrops = {}
-- 从记录恢复的人物要等世界就绪才跑物理；新一局从干净状态开始
    __MCF_SCOPE.State.spawnedFromRecord = false
    __MCF_SCOPE.State.joinPhysicsFrozen = false
    __MCF_SCOPE.State.joinFreezeFrames = nil
-- 背包脏格同步的上一帧快照（换了人物 / 重进对局都要重发一次全量）
    __MCF_SCOPE.State.invSig = nil
    __MCF_SCOPE.State.invSigPid = nil
    __MCF_SCOPE.State.invPending = nil
-- 新一局：物品模块的掉落物 id 会从 1 重新开始，拾取去重表必须一起清掉，
-- 否则上一局记下的 id 会把这一局的掉落物当成"已经捡过"而跳过。
    if MCFPlayers ~= nil and MCFPlayers.ClearPickupLog ~= nil then
        MCF_Invoke(MCFPlayers.ClearPickupLog)
    end
    __MCF_SCOPE.State.boundTeamId = nil
    __MCF_SCOPE.State.heldItem = nil
    __MCF_SCOPE.State.heldTool = nil
    __MCF_SCOPE.State.heldTier = 0
-- 世界存活判定：新一局重新观测（开局前几帧网格未就绪不算"世界没了"）
    __MCF_SCOPE.State.everWorldAlive = nil
    __MCF_SCOPE.State.aliveCheck = nil
    __MCF_SCOPE.State.aliveFrame = nil
    if __MCF_SCOPE.State.skinPanel.built then __MCF_SCOPE.Actors.SkinPanel(false) end
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil and MCFPlayers.UI.Reset ~= nil then
        MCFPlayers.UI.Reset()
    end
-- 物品系统可能在开局时补全/改动物品定义：清掉玩家模块的名称/堆叠缓存，
-- 顺便按当前配置重算快捷栏/背包分区。
    if MCFPlayers ~= nil then
        if type(MCFPlayers.ClearItemCache) == "function" then
            MCF_Invoke(MCFPlayers.ClearItemCache)
        end
        if type(MCFPlayers.RefreshLayout) == "function" then
            MCF_Invoke(MCFPlayers.RefreshLayout)
        end
    end
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
        and type(MCFPlayers.UI.Hotbar) == "table"
        and type(MCFPlayers.UI.Hotbar.Destroy) == "function" then
        MCF_Invoke(MCFPlayers.UI.Hotbar.Destroy)
    end
-- 三属性：清本机冷却 / 摔伤追踪；状态图标也一起删掉重建
    if MCFPlayers ~= nil then
        if MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.Reset) == "function" then
            MCF_Invoke(MCFPlayers.Vitals.Reset)
        end
        if MCFPlayers.UI ~= nil and type(MCFPlayers.UI.VitalsBar) == "table"
            and type(MCFPlayers.UI.VitalsBar.Destroy) == "function" then
            MCF_Invoke(MCFPlayers.UI.VitalsBar.Destroy)
        end
-- 世界血条也是控件：换局要全删，否则上一局的控件会留在世界里
        if type(MCFPlayers.WorldBar) == "table"
            and type(MCFPlayers.WorldBar.Clear) == "function" then
            MCF_Invoke(MCFPlayers.WorldBar.Clear)
        end
-- 攻击蓄力条同理：控件是世界坐标的，换局 / 回放后必须删掉重建
        if type(MCFPlayers.AttackBar) == "table"
            and type(MCFPlayers.AttackBar.Clear) == "function" then
            MCF_Invoke(MCFPlayers.AttackBar.Clear)
        end
-- BUFF 列表 + 身上火焰：屏幕/世界两套控件都在这里清掉
        if type(MCFPlayers.BuffBar) == "table"
            and type(MCFPlayers.BuffBar.Destroy) == "function" then
            MCF_Invoke(MCFPlayers.BuffBar.Destroy)
        end
-- 图腾触发动画：世界 / 屏幕两套控件 + 本机屏幕记录
        if type(MCFPlayers.TotemAnim) == "table"
            and type(MCFPlayers.TotemAnim.Reset) == "function" then
            MCF_Invoke(MCFPlayers.TotemAnim.Reset)
        end
    end
    if MCFActors.Camera ~= nil then MCFActors.Camera.Reset() end
-- 重新读网格，再把地形接口注入控制器
    if __MCF_SCOPE.Actors.RefreshGrid() then
        __MCF_SCOPE.Actors.SetupControl()
        local g = __MCF_SCOPE.State.grid
        __MCF_SCOPE.Emit(string.format("world start: grid %dx%d cell=%.1f origin=(%.1f,%.1f)",
            g.columns, g.rows, g.cellSize, g.originX, g.originY))
    else
        __MCF_SCOPE.Emit("world start: grid not ready yet")
    end
end
function MCFActors.Update(frame)
    if __MCF_SCOPE.ScriptDisabled() then return end
    __MCF_SCOPE.Actors.RefreshObserverState()
-- 日志器自愈：本环境的 Log 在 dofile 那一刻可能还不存在（引擎没准备好），
-- 那样中文日志就整局打不出来。装好之后这里立刻变 no-op。
    if MCFLog ~= nil and MCFLog.patched ~= true and type(MCFLog.Ensure) == "function" then
        MCF_Invoke(MCFLog.Ensure)
    end
-- 共享帧号：引擎传进来的 frame 是全端同帧的物理帧号（25Hz）。
-- 三属性 / 拾取冷却 / 战斗冷却这些"到期"判定全部以它为时钟。
    local engineFrame = tonumber(frame)
    if engineFrame ~= nil then __MCF_SCOPE.State.engineFrame = engineFrame end
-- 计时：优先用引擎的 GetRealTime（秒，浮点，最准）。
-- 兜底用帧号换算：物理帧固定 25Hz（见 API 规则文档）。
    local now = nil
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" then now = t end
    end
    if now == nil then
        now = (tonumber(frame) or 0) / 25.0
    end
-- 世界可能已经销毁（对局结束 / 退回菜单）：这时 Update 还会被调，
-- 但网格、方块、坐标全都不可用。继续跑会产生越界坐标和一堆空转，
-- 所以先做个存活检查，世界不在了就直接返回。
    if not __MCF_SCOPE.Actors.WorldAlive() then
        if not __MCF_SCOPE.State.worldDead then
            __MCF_SCOPE.State.worldDead = true
            __MCF_SCOPE.Emit("world is gone, actors suspended")
            __MCF_SCOPE.Actors.RemoveAll()
            __MCF_SCOPE.Actors.ReleaseCamera()
            if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
                and type(MCFPlayers.UI.Hotbar) == "table"
                and type(MCFPlayers.UI.Hotbar.Destroy) == "function" then
                MCF_Invoke(MCFPlayers.UI.Hotbar.Destroy)
            end
        end
        return
    end
    if __MCF_SCOPE.State.worldDead then
-- 从"世界没了"恢复：重新读网格、清缓存
        __MCF_SCOPE.State.worldDead = false
        __MCF_SCOPE.State.solidCache = {}
        __MCF_SCOPE.State.solidCacheRev = nil
        __MCF_SCOPE.State.grid = nil
        __MCF_SCOPE.Actors.RefreshGrid()
        __MCF_SCOPE.Actors.SetupControl()
        __MCF_SCOPE.State.syncedFromData = false
        __MCF_SCOPE.Actors.RejoinReset()
    end
-- 重进接管（重写）：退出重进 / 中途加入后重新拿到操控权
    __MCF_SCOPE.Actors.RejoinUpdate(frame)
-- 皮肤恢复（需求改版）：重进后**延迟 25 帧（1 秒）**才开始从 data 取回。
-- data 的主机同步 / 人物重建都要在重进后的头几帧才落稳：太早读 data 拿到
-- 的还是同步前的旧快照（表现：重进后皮肤回到史蒂夫），太早应用又会被随后
-- 的人物重建覆盖。首个 frame ~= 1 的 Update 记锚点，到 +25 帧才开始尝试；
-- RestoreSkinFromData 内部自己决定完成 / 等下一帧（人物 / 队伍号未就绪时
-- 重试；没有记录或皮肤不在本机则就此打住）。
    if __MCF_SCOPE.State.skinRestoreDone ~= true
        and frame ~= nil and math.floor(tonumber(frame) or 1) ~= 1 then
        local f = math.floor(tonumber(frame))
        local at = __MCF_SCOPE.State.skinRestoreAt
        if at == nil then
            at = f + 25
            __MCF_SCOPE.State.skinRestoreAt = at
        end
        if f >= at then
            __MCF_SCOPE.Actors.RestoreSkinFromData()
        end
    end
-- 开局自动出生：投票结束 + 地形铺完之后，按队伍分区把本机玩家放到
-- 地图 10%~30%（1 队）/ 70%~90%（2 队）之间的随机位置。
    if not __MCF_SCOPE.State.autoSpawnDone then
-- 每帧试一次：统一出生要求所有端在同一个物理帧落地，
-- 用 %15 的节流会让不同端最多差 15 帧（0.6 秒），跨模组调用的开销可接受。
        __MCF_SCOPE.State.autoSpawnTick = (__MCF_SCOPE.State.autoSpawnTick or 0) + 1
        local okAuto, errAuto = MCF_Invoke(__MCF_SCOPE.Actors.TryPlanSpawn)
        if not okAuto then
-- 只在第一次报错时记日志，避免每帧刷屏
            if not __MCF_SCOPE.State.autoSpawnErr then
                __MCF_SCOPE.State.autoSpawnErr = tostring(errAuto)
                __MCF_SCOPE.Emit("spawn plan error: " .. __MCF_SCOPE.State.autoSpawnErr)
            end
            __MCF_SCOPE.State.autoSpawnDone = true
        end
    end
-- 诊断：每 50 帧打一次"Update 活着 / 谁在被操控 / 在哪"
-- 用来区分三种情况：Update 根本没跑、跑了但没操控对象、操控了但位置不动
    if __MCF_SCOPE.Config.debugKeys then
        local count = (__MCF_SCOPE.State.debugFrame or 0) + 1
        __MCF_SCOPE.State.debugFrame = count
        if count % 50 == 0 then
            local ctl = __MCF_SCOPE.State.controlled
            if ctl == nil then
                __MCF_SCOPE.Emit(string.format(
                    "Update f=%d alive=1 controlled=NONE actors=%d held[A=%s D=%s W=%s S=%s]",
                    tonumber(frame) or 0, #__MCF_SCOPE.State.actors,
                    tostring(__MCF_SCOPE.Control.IsHeld(__MCF_SCOPE.Config.keyLeft)),
                    tostring(__MCF_SCOPE.Control.IsHeld(__MCF_SCOPE.Config.keyRight)),
                    tostring(__MCF_SCOPE.Control.IsHeld(__MCF_SCOPE.Config.keyJump)),
                    tostring(__MCF_SCOPE.Control.IsHeld(__MCF_SCOPE.Config.keyCrouch))))
            else
                local w, h = ctl:Span()
                local headRot = (ctl.pose and ctl.pose.head and ctl.pose.head.rot) or 0
                __MCF_SCOPE.Emit(string.format(
                    "Update f=%d %s state=%s anim=%s face=%d head=%.1f aim=%s size=%.2fx%.2f格 held[D=%s]",
                    tonumber(frame) or 0, __MCF_SCOPE.Control.Report(ctl),
                    tostring(ctl.state), tostring(ctl.animName), ctl.facing or 1,
                    headRot, tostring(ctl.aimActive),
                    (w or 0) / ctl.unit, (h or 0) / ctl.unit,
                    tostring(__MCF_SCOPE.Control.IsHeld(__MCF_SCOPE.Config.keyRight))))
            end
        end
    end
    __MCF_SCOPE.Actors.Tick(now)
-- 把被操控人物的世界坐标告诉框架：挖掘/放置要用它算距离。
    local ctl = __MCF_SCOPE.State.controlled
-- 世界血条：物理帧按画质档位间隔采集位置/血量快照，变化才通知显示帧平滑更新
    if MCFPlayers ~= nil and type(MCFPlayers.WorldBar) == "table"
        and type(MCFPlayers.WorldBar.OnPhysicsFrame) == "function" then
        MCF_Invoke(MCFPlayers.WorldBar.OnPhysicsFrame, engineFrame, ctl)
    end
-- 弓箭：物理帧步进 + 拉弓推进
    local RangedMod = (MCFModules ~= nil) and MCFModules.ranged or nil
    if RangedMod ~= nil then
        local rangedFrame = __MCF_SCOPE.State.sharedFrame or 0
-- 拉弓蓄力（只推进本机被操控者）
        if ctl ~= nil and MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.BowStep) == "function" then
            MCF_Invoke(MCFPlayers.Vitals.BowStep, ctl, rangedFrame)
        end
-- 箭矢物理
        if type(RangedMod.Physics) == "table"
            and type(RangedMod.Physics.Step) == "function" then
            MCF_Invoke(RangedMod.Physics.Step, rangedFrame)
        end
-- 销毁通知攒到帧末统一发（省包体：一帧多支箭只发几条）
        if type(RangedMod.Sync) == "table"
            and type(RangedMod.Sync.FlushGone) == "function" then
            MCF_Invoke(RangedMod.Sync.FlushGone)
        end
    end
    if ctl ~= nil then
        MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_SetMiningActor", ctl.x, ctl.y)
    end
-- 挖掘 / 放置的手臂动作：问框架当前状态，写到人物身上。
    if ctl ~= nil then
        local st = __MCF_SCOPE.CallFramework("mcf_api_GetMiningState")
        if type(st) == "table" then
            local attackNearbyMob = false
            if ctl.mcfLeftMouseDown == true and MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
                and type(MCFPlayers.Vitals.MeleeTarget) == "function" then
                local okT, mobId = MCF_Invoke(MCFPlayers.Vitals.MeleeTarget, ctl, true)
                if okT and mobId ~= nil then
                    attackNearbyMob = true
                    local fNow = __MCF_SCOPE.State.sharedFrame or 0
                    MCF_Invoke(MCFPlayers.Vitals.Attack, ctl, fNow, now, true)
                end
            end
            MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_SetCombatMiningHold", attackNearbyMob)
            ctl.mineActive = (not attackNearbyMob) and (st.holding == true and st.hasTarget == true)
            local placeAt = tonumber(st.lastPlaceAt)
            if placeAt ~= nil and placeAt ~= ctl.lastPlaceSeen then
                ctl.lastPlaceSeen = placeAt
                ctl.placeUntil = now + 0.45
            end
        end
    end
end
-- OnUpdate 第一参是物理插值时间（秒）；用相邻显示帧差值还原真实 delta（秒）
local function DisplaySeconds(time)
    local now = tonumber(time)
    if now == nil or now ~= now then return 1 / 60 end
    if now > 1000 then now = now / 1000 end
    local last = tonumber(__MCF_SCOPE.State.lastDisplayTime)
    __MCF_SCOPE.State.lastDisplayTime = now
    if last == nil then return 1 / 60 end
    local dt = now - last
    if dt <= 0 or dt > 0.25 then return 1 / 60 end
    return dt
end
-- 渲染帧：背包的鼠标跟随 / 悬停提示只影响本机表现
function MCFActors.OnUpdate(timeDelta, interpolationFactor)
    if __MCF_SCOPE.ScriptDisabled() then return end
    local dtSec = DisplaySeconds(timeDelta)
    timeDelta = dtSec * 1000
    local displayTick = (tonumber(__MCF_SCOPE.State.displayTick) or 0) + 1
    __MCF_SCOPE.State.displayTick = displayTick
-- 皮肤面板：延迟显示 / 隐藏 / 头像补建都在显示帧兑现（见 04_movement 的
-- SkinPanelFrameTick 注释——按键回调里建控件会被引擎丢，且不能碰世界帧）
    if __MCF_SCOPE.State.skinPanel ~= nil then
        MCF_Invoke(__MCF_SCOPE.Actors.SkinPanelFrameTick)
    end
-- Ctrl+K 自杀确认：5 秒过期 / 人物已死不保留确认状态
    if (__MCF_SCOPE.State.suicideStage or 0) > 0 then
        local nowFrame = tonumber(__MCF_SCOPE.State.engineFrame) or 0
        local untilFrame = tonumber(__MCF_SCOPE.State.suicideUntil) or 0
        if nowFrame > untilFrame or not __MCF_SCOPE.Actors.IsAlive(__MCF_SCOPE.State.controlled) then
            __MCF_SCOPE.State.suicideStage = 0
            __MCF_SCOPE.State.suicideUntil = nil
        end
    end
    if (__MCF_SCOPE.State.suicideStage or 0) > 0 then
-- 控件在显示帧里建 / 更新；SuicideHintSet 内部按文本做缓存
        local text = ((__MCF_SCOPE.State.suicideStage or 0) >= 2)
            and __MCF_SCOPE.LangPickLine("最后确认：再按一次 Ctrl+K 立即自杀", "final confirm: press Ctrl+K again to die now")
            or __MCF_SCOPE.LangPickLine("按 Ctrl+K 确认自杀（5 秒内再按一次）", "press Ctrl+K to confirm suicide (press again within 5 s)")
        MCF_Invoke(__MCF_SCOPE.Actors.SuicideHintSet, text)
    elseif __MCF_SCOPE.State.suicideHintText ~= nil then
-- 执行完 / 超时 / 人物死亡：把还在屏幕上的提示删掉
        MCF_Invoke(__MCF_SCOPE.Actors.SuicideHintSet, nil)
    end
-- MSF 设置面板开着时收起本模组的常驻 HUD（工具栏含 V 键切换提示 / 三条状态条 /
-- 头顶血条 / BUFF 列表 / 攻击条）。边沿触发：面板一开销毁一次控件，
-- 面板关掉后各模块的 OnFrame 自己重建。交互界面（背包 / 工作台 / JEI）不受影响。
    local msfBridge = (type(MCF_MSF) == "table") and MCF_MSF or nil
    local msfHudOpen = (type(msfBridge) == "table"
        and type(msfBridge.PanelOpen) == "function" and msfBridge.PanelOpen() == true)
    if msfHudOpen ~= (__MCF_SCOPE.State.msfHudHidden == true) then
        __MCF_SCOPE.State.msfHudHidden = msfHudOpen
        if msfHudOpen then
-- 开沿同时关掉所有交互面板：面板开着时再开设置会和设置界面叠在一起
            if type(mcf_players_close_all_panels) == "function" then
                MCF_Invoke(mcf_players_close_all_panels)
            end
            local hudBars = {
                (MCFPlayers ~= nil and MCFPlayers.UI ~= nil) and MCFPlayers.UI.Hotbar or nil,
                (MCFPlayers ~= nil and MCFPlayers.UI ~= nil) and MCFPlayers.UI.VitalsBar or nil,
                (MCFPlayers ~= nil) and MCFPlayers.BuffBar or nil,
                (MCFPlayers ~= nil) and MCFPlayers.WorldBar or nil,
                (MCFPlayers ~= nil) and MCFPlayers.AttackBar or nil,
            }
            local i
            for i = 1, #hudBars do
                local bar = hudBars[i]
                if type(bar) == "table" then
                    if type(bar.Destroy) == "function" then
                        MCF_Invoke(bar.Destroy)
                    elseif type(bar.Clear) == "function" then
                        MCF_Invoke(bar.Clear)
                    end
                end
            end
        end
    end
-- 工作台 3x3 界面（每显示帧刷新格子 / 结果槽）
    if MCFPlayers ~= nil and MCFPlayers.Workbench ~= nil then
        local wb = MCFPlayers.Workbench
        if type(wb.OnFrame) == "function" then
-- shiftDown：工作台 Shift+左键拖动批量转移时，拖动中途松开 Shift 当帧生效
            MCF_Invoke(wb.OnFrame, timeDelta, __MCF_SCOPE.State.shiftDown == true)
        end
    end
-- 酿造台面板：控件刷新 / 悬停框 / 提示框 / 拖动补刀全在显示帧里做，
-- 和背包、工作台一致（面板关着时它自己会清掉光标控件）
    if type(MCFPotions) == "table" and type(MCFPotions.BrewOnFrame) == "function" then
        MCF_Invoke(MCFPotions.BrewOnFrame, timeDelta, __MCF_SCOPE.State.shiftDown == true)
    end
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
        if type(MCFPlayers.UI.OnFrame) == "function" then
-- shiftDown：Shift+左键拖动批量转移时，拖动中途松开 Shift 要能
-- 在下一帧就结束拖动（否则左键还按着时会继续搬）。
            MCF_Invoke(MCFPlayers.UI.OnFrame, timeDelta, __MCF_SCOPE.State.shiftDown == true)
        end
-- JEI 右侧物品列表 / 配方书：背包、工作台、箱子、熔炉任一界面开着都要显示，
-- 所以放在这里无条件每显示帧驱动一次（它自己判断该不该出现）。
        if type(MCFPlayers.UI.JEI) == "table"
            and type(MCFPlayers.UI.JEI.OnFrame) == "function" then
            MCF_Invoke(MCFPlayers.UI.JEI.OnFrame, timeDelta)
        end
-- 设置面板开着时跳过常驻 HUD 的每帧驱动（控件已收起，驱动了也会立刻重建出来）
        if not msfHudOpen then
-- 快捷栏也是屏幕控件，在显示帧里维护最稳。
            local hotbar = MCFPlayers.UI.Hotbar
            if type(hotbar) == "table" and type(hotbar.OnFrame) == "function" then
                MCF_Invoke(hotbar.OnFrame, __MCF_SCOPE.State.controlled, timeDelta)
            end
-- 三条状态条（护甲 / 饱食度 / 生命）画在快捷栏正上方：
            local vitalsBar = MCFPlayers.UI.VitalsBar
            if type(vitalsBar) == "table" and type(vitalsBar.OnFrame) == "function" then
-- timeDelta 必须传：低血量/低饱食抖动（Bar.ShakeApply）的相位靠它推进，
-- 不传的话 OnFrame 里只能按 60fps 估，高刷屏上抖动会偏快。
                MCF_Invoke(vitalsBar.OnFrame, __MCF_SCOPE.State.controlled, timeDelta)
            end
        end
    end
-- 设置面板开着时同样跳过世界侧 HUD（头顶血条 / 攻击条 / BUFF 列表）
    if not msfHudOpen then
-- 世界血条（头顶血条）：画在每个"人物 / 远端 ghost"头上
        if MCFPlayers ~= nil and type(MCFPlayers.WorldBar) == "table"
            and type(MCFPlayers.WorldBar.OnFrame) == "function" then
            MCF_Invoke(MCFPlayers.WorldBar.OnFrame, timeDelta, interpolationFactor,
                __MCF_SCOPE.State.engineFrame, displayTick)
        end
-- 攻击蓄力条：跟随鼠标的白色进度条
        if MCFPlayers ~= nil and type(MCFPlayers.AttackBar) == "table"
            and type(MCFPlayers.AttackBar.OnFrame) == "function" then
            MCF_Invoke(MCFPlayers.AttackBar.OnFrame, timeDelta)
        end
-- 左侧 BUFF 列表 + 身上火焰叠加层
        if MCFPlayers ~= nil and type(MCFPlayers.BuffBar) == "table"
            and type(MCFPlayers.BuffBar.OnFrame) == "function" then
            MCF_Invoke(MCFPlayers.BuffBar.OnFrame, __MCF_SCOPE.State.controlled, timeDelta)
        end
    end
-- 不死图腾触发动画：世界（读共享记录）/ 屏幕（本机）两套控件
    if MCFPlayers ~= nil and type(MCFPlayers.TotemAnim) == "table"
        and type(MCFPlayers.TotemAnim.OnFrame) == "function" then
        MCF_Invoke(MCFPlayers.TotemAnim.OnFrame, timeDelta)
    end
-- 弓箭：箭矢绘制
    local RangedMod = (MCFModules ~= nil) and MCFModules.ranged or nil
    if RangedMod ~= nil and type(RangedMod.Draw) == "table"
        and type(RangedMod.Draw.Frame) == "function" then
        MCF_Invoke(RangedMod.Draw.Frame, timeDelta)
    end
end
-- 世界是否还在（网格就绪）
function __MCF_SCOPE.Actors.WorldAlive()
    local frame = tonumber(__MCF_SCOPE.State.aliveFrame) or -1000
    local nowFrame = (tonumber(__MCF_SCOPE.State.frameCounter) or 0)
    __MCF_SCOPE.State.frameCounter = nowFrame + 1
    local cached = __MCF_SCOPE.State.aliveCheck
    if cached ~= nil and (nowFrame - frame) < 25 then
        return cached
    end
    __MCF_SCOPE.State.aliveFrame = nowFrame
    local ok = false
    local info = __MCF_SCOPE.CallFramework("mcf_api_GetGridInfo")
    if type(info) == "table" then
        local cols = tonumber(info.columns)
        local rows = tonumber(info.rows)
        if cols ~= nil and rows ~= nil and cols >= 1 and rows >= 1 then
            ok = true
-- 顺手把网格信息刷进来（格宽 / 原点变了也能跟上）
            local cell = tonumber(info.cell_size) or tonumber(info.cellSize)
            if cell ~= nil and cell > 0 then
                local old = __MCF_SCOPE.State.grid
                local changed = (old == nil or old.cellSize ~= cell
                    or old.columns ~= cols or old.rows ~= rows
                    or old.originX ~= (tonumber(info.origin_x or info.originX) or 0)
                    or old.originY ~= (tonumber(info.origin_y or info.originY) or 0))
                __MCF_SCOPE.State.grid = {
                    columns = cols,
                    rows = rows,
                    cellSize = cell,
                    originX = tonumber(info.origin_x or info.originX) or 0,
                    originY = tonumber(info.origin_y or info.originY) or 0,
                }
                __MCF_SCOPE.State.ready = true
                if changed then
-- 网格变了（换图 / 第一次就绪）：重新注入地形接口，
-- 否则 Control.Grid 还是上一局的，碰撞全错
                    __MCF_SCOPE.State.solidCache = {}
                    __MCF_SCOPE.State.solidCacheRev = nil
                    __MCF_SCOPE.Actors.SetupControl()
                end
            end
        end
    end
    if not ok and not __MCF_SCOPE.State.everWorldAlive then ok = true end
    if ok then __MCF_SCOPE.State.everWorldAlive = true end
    __MCF_SCOPE.State.aliveCheck = ok
    return ok
end
-- 按键
