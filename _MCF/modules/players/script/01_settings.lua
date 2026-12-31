-- settings：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
-- players 模块（原 _MCF_players，已并入 _MCF_actors）
__MCF_SCOPE.SID = MCF_SID
-- 中英双语日志由合并后的根 script.lua 最先载入并安装（前缀 [MCF.Actors]），
-- 这里直接开始载入各层。
MCFActors = MCFActors or {}
__MCF_SCOPE.Actors = MCFActors
__MCF_SCOPE.Actors.version = "0.9.8"
-- 启动期日志只写 log.txt：模块载入早于上屏分级的全局补丁，
-- 这一段的裸 Log 会绕过白名单直接刷控制台（skin / config / upSign 探针都在这段）
local function BootLog(msg)
    local text = "[MCF.Actors] " .. tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", text, true)
        if okWrite and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return
    end
    if type(Log) == "function" then Log(text) end
end
-- 只落盘的高频诊断日志：绝不刷控制台。
-- 本模块环境拿不到上屏分级的全局补丁（裸 Log 会直接上屏），
-- 所以逐条诊断都必须走这个出口。两个出口都拿不到就丢掉这条日志，
-- 宁可少一条也不刷玩家的控制台。
function __MCF_SCOPE.LogFile(msg)
    local text = "[MCF.Actors] " .. tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", text, true)
        if okWrite and wrote ~= false then return true end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return true
    end
    return false
end
-- 载入各层
__MCF_SCOPE.SID.Load("config/config.lua")
__MCF_SCOPE.SID.Load("config/skins.lua")
__MCF_SCOPE.SID.Load("scripts/characters.lua")
__MCF_SCOPE.SID.Load("scripts/anim/anim.lua")
__MCF_SCOPE.SID.Load("scripts/skin/skin.lua")
__MCF_SCOPE.SID.Load("scripts/skin/models/init.lua")
__MCF_SCOPE.SID.Load("scripts/rig/rig.lua")
__MCF_SCOPE.SID.Load("scripts/rig/actor.lua")
__MCF_SCOPE.SID.Load("scripts/rig/control.lua")
__MCF_SCOPE.SID.Load("scripts/rig/camera.lua")
__MCF_SCOPE.SID.Load("scripts/player/lang_ru.lua")
__MCF_SCOPE.SID.Load("scripts/player/state.lua")
-- 人物音效事件源：行走 / 跳跃 / 落地每帧上报，攻击 / 受伤 / 进食按动作上报
__MCF_SCOPE.SID.Load("scripts/player/sound_events.lua")
__MCF_SCOPE.SID.Load("scripts/player/ui.lua")
__MCF_SCOPE.SID.Load("scripts/player/hotbar.lua")
__MCF_SCOPE.SID.Load("scripts/player/pickup.lua")
-- 远端人物表现层：其他客户端的人物 ghost（只读渲染，不参与物理/操控）
__MCF_SCOPE.SID.Load("scripts/player/remote.lua")
__MCF_SCOPE.SID.Load("scripts/player/workbench.lua")
-- 三属性（生命 / 饱食度 / 护甲）+ 快捷栏上方的三条状态条
__MCF_SCOPE.SID.Load("scripts/player/vitals.lua")
-- 不死图腾触发动画：必须在 vitals 之后（10_totem.lua 触发时要用它）
__MCF_SCOPE.SID.Load("scripts/player/totemanim.lua")
-- 状态效果（BUFF）：注册表 + 临时属性乘子 + 着火效果（岩浆触发）
__MCF_SCOPE.SID.Load("scripts/player/buffs.lua")
-- 战斗特效 + 四类攻击音效：横扫 / 暴击 / 重击 / 轻击 / 受伤粒子
__MCF_SCOPE.SID.Load("scripts/player/combat_fx.lua")
__MCF_SCOPE.SID.Load("scripts/player/vitalsbar.lua")
-- 左侧 BUFF 列表 + 身上的火焰叠加层（读 Buffs.Active / Buffs.Has）
__MCF_SCOPE.SID.Load("scripts/player/buffbar.lua")
-- 客户端槽位 -> 稳定 ClientId 映射（名称与死亡播报共用）
__MCF_SCOPE.SID.Load("scripts/player/clientmap.lua")
-- 世界血条（头顶血条）：照抄 control_framework 的世界血条实现
__MCF_SCOPE.SID.Load("scripts/player/worldbar.lua")
-- 攻击蓄力条：跟随鼠标的白色进度条，读 Vitals.AttackCharge 画蓄力
__MCF_SCOPE.SID.Load("scripts/player/attackbar.lua")
-- 界面打开时的镜头 / HUD 状态（背包 / 工作台 / 熔炉共用，见文件内说明）
__MCF_SCOPE.SID.Load("scripts/player/uistate.lua")
-- 死亡观战（A/D 切换跟踪目标）+ 复活倒计时 HUD
__MCF_SCOPE.SID.Load("scripts/player/spectate.lua")
-- 死亡全端播报（右上角弹条）：读 MarkDead 落的共同死因 / 凶手
__MCF_SCOPE.SID.Load("scripts/player/deathfeed.lua")
if MCFPlayers.DeathFeed ~= nil and type(MCFPlayers.DeathFeed.LoadStrings) == "function" then
    MCF_Invoke(MCFPlayers.DeathFeed.LoadStrings)
end
__MCF_SCOPE.Actor = MCFActors.Actor
__MCF_SCOPE.Rig = MCFActors.Rig
__MCF_SCOPE.Skin = MCFActors.Skin
__MCF_SCOPE.Anim = MCFActors.Anim
__MCF_SCOPE.Control = MCFActors.Control
-- 配置
-- 完整说明见「CONFIG.md」。
-- Config 的兜底默认值（config.lua 缺项/写错时才用）
__MCF_SCOPE.DEFAULT_CONFIG = {
    maxActors = 8,
    spawnLift = 0.5,
-- 拾取半径（格）：只捡脚边一小圈，避免隔着一格多就吸走
    pickupRadius = 0.9,
    walkSpeed = 1.6,
    runSpeed = 3.4,
    gravity = 26.0,
    jumpSpeed = 5.4,
    bodyHalfWidth = 0.16,
    bodyHeight = 1.75,
    crouchSpeedScale = 0.55,
-- 液体（水/岩浆）物理默认值；config/control.lua 的同名项会盖掉这里
    liquidSinkSpeed = 1.2,
    liquidSinkFast = 7.0,
    liquidMoveScale = 0.5,
-- 液体里按住跳跃键（W / 空格）的上浮速度（格/秒）
    liquidRiseSpeed = 4.0,
-- 梯子攀爬速度（格/秒）：按住跳跃键上爬 / 按住蹲键下滑
    ladderClimbUpSpeed = 2.4,
    ladderClimbDownSpeed = 3.2,
    keyLeft = "a",
    keyRight = "d",
    keyJump = "w",
-- 空格也是跳跃键（液体里就是上浮键）
    keyJumpAlt = "space",
-- [Codex 2026-11-20] 按住 Shift / Ctrl 奔跑，仍可切换模式。
    sprintMode = "hold",
-- 奔跑惯性时间常数（秒）：加速 / 转向 / 滑行；0 = 瞬时变速
    sprintAccelTau = 0.05,
    sprintTurnTau = 0.10,
    sprintCoastTau = 0.08,
    keyCrouch = "s",
-- 自杀（要同时按住 Ctrl）：连按 3 次才执行（第一次警告 / 第二次确认）
    keySuicide = "k",
    keySkinPanel = "p",
    keyInventory = "e",
-- 丢出当前选中格的物品（Ctrl+<键> = 整叠丢）
    keyDrop = "q",
-- 吃掉选中格里的一个食物（三属性系统）
    keyEat = "mouse right",
-- 生成 / 清理测试假人（Ctrl+<键>）
    keyTestDummy = "c",
-- 锁定 / 解锁"游戏操控"（Ctrl+<键>）：锁定时模组一直拿着镜头，
-- 玩家按键不动镜头（EnableCameraControls(false)）
    keyCameraLock = "l",
-- 背包开着时按 Q 扔掉鼠标指着的格子：true = 整格，false = 只扔 1 个
    uiDropWholeStack = true,
-- 测试假人死亡后多少物理帧销毁（25fps -> 125 = 5 秒）
    dummyDeathFrames = 125,
    inventoryScale = 2,
    inventoryWidth = 0,
    inventoryHeight = 0,
-- 背包面板左上角（屏幕像素）。这里**故意留空**：
-- 背包的 x/y 真源是 scripts/player/ui/01_layout.lua 的 DEFAULTS.x / DEFAULTS.y，
-- 用户想临时挪位也可以写在 config/inventory.lua 的 I.x / I.y（优先级更高）。
-- 以前这里写死 300/50，会把上面两处都盖掉 —— 改 x 怎么改都不动，就是它干的。
    inventoryX = nil,
    inventoryY = nil,
    forceUpSign = nil,
    followCamera = true,
    cameraFocusLift = 0.9,
    cameraReleaseSeconds = 3,
    cameraMoveEps = 0.5,
    cameraLockedByDefault = true,
-- 锁定态下静止不动时是否把镜头交还给玩家
    cameraAutoRelease = false,
-- 滚轮缩放镜头。注意：背包 / 工作台 / 熔炉 / 箱子等功能界面开着时滚轮一律不动镜头
-- （界面里滚轮属于界面，见 06_lifecycle.lua 的 AnyPanelOpen），这个开关只影响关着界面时。
    wheelZoom = true,
    headFollow = true,
    lookUpMax = 75,
    lookDownMax = 60,
    headTurnSpeed = 16,
    headFlipDeadzone = 0.12,
    headFlipDelay = 0.06,
    headMirror = true,
-- 人物朝向跟鼠标还是跟移动方向
    facingFromMouse = true,
    debugKeys = false,
    verbose = false,
-- 出生点分区（地图 X 轴百分比）：1 队 / 2 队各一段
    SpawnZone = {
        Team1MinSpawnX = 10,
        Team1MaxSpawnX = 30,
        Team2MinSpawnX = 70,
        Team2MaxSpawnX = 90,
    },
}
-- 字符串项 / 布尔项的兜底类型
__MCF_SCOPE.STRING_KEYS = {
    keyLeft = true, keyRight = true,
    keyJump = true, keyJumpAlt = true, keyCrouch = true,
    keySuicide = true,
    keySkinPanel = true,
    keyInventory = true,
    keyDrop = true,
    keyEat = true,
    keyTestDummy = true,
    keyCameraLock = true,
    sprintMode = true,
}
__MCF_SCOPE.BOOLEAN_KEYS = {
    followCamera = true, wheelZoom = true, headFollow = true,
    headMirror = true,
    cameraLockedByDefault = true,
    cameraAutoRelease = true,
    facingFromMouse = true,
    uiDropWholeStack = true,
    debugKeys = true,
    verbose = true,
}
-- 把 config.lua 的 Settings 合并进 Config
function __MCF_SCOPE.MergeSettings(cfg, src)
    if type(src) ~= "table" then return end
    for k, def in pairs(__MCF_SCOPE.DEFAULT_CONFIG) do
        local v = src[k]
        if v ~= nil then
            local ok = true
            if __MCF_SCOPE.STRING_KEYS[k] then
                ok = (type(v) == "string" and v ~= "")
            elseif __MCF_SCOPE.BOOLEAN_KEYS[k] then
                ok = (type(v) == "boolean")
            elseif k == "forceUpSign" then
                ok = (v == 1 or v == -1)
            elseif k == "SpawnZone" then
                ok = (type(v) == "table")
            else
                ok = (type(v) == "number") and v == v
            end
            if ok then
                cfg[k] = v
            else
                BootLog("config: Settings." .. k .. " has a bad value, using default")
            end
        end
    end
end
__MCF_SCOPE.Config = {}
for k, v in pairs(__MCF_SCOPE.DEFAULT_CONFIG) do __MCF_SCOPE.Config[k] = v end
__MCF_SCOPE.Settings = MCFActors.Settings
if type(__MCF_SCOPE.Settings) == "table" then
    __MCF_SCOPE.MergeSettings(__MCF_SCOPE.Config, __MCF_SCOPE.Settings)
-- 子段交给各自模块读取（config.lua 里的 Actor / Camera / Rig）
    if type(MCFActors.Actor.ApplySettings) == "function" then
        MCFActors.Actor.ApplySettings(__MCF_SCOPE.Settings.Actor or {})
    end
    if type(MCFActors.Camera.ApplySettings) == "function" then
        MCFActors.Camera.ApplySettings(__MCF_SCOPE.Settings.Camera or {})
    end
    if type(MCFActors.Rig.ApplySettings) == "function" then
        MCFActors.Rig.ApplySettings(__MCF_SCOPE.Settings.Rig or {})
    end
else
    BootLog("config: config.lua did not provide MCFActors.Settings, using defaults")
end
__MCF_SCOPE.Actors.Config = __MCF_SCOPE.Config
if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
    and type(MCFPlayers.UI.ApplySettings) == "function" then
    local inventorySettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.Inventory) == "table" then
        inventorySettings = __MCF_SCOPE.Settings.Inventory
    end
    MCFPlayers.UI.ApplySettings(__MCF_SCOPE.Config, inventorySettings)
end
-- 快捷栏布局（独立于背包面板）
if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
    and type(MCFPlayers.UI.Hotbar) == "table"
    and type(MCFPlayers.UI.Hotbar.ApplySettings) == "function" then
    local hotbarSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.Hotbar) == "table" then
        hotbarSettings = __MCF_SCOPE.Settings.Hotbar
    end
    MCFPlayers.UI.Hotbar.ApplySettings(hotbarSettings)
end
if MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
    and type(MCFPlayers.Vitals.ApplySettings) == "function" then
    local vitalsSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.Vitals) == "table" then
        vitalsSettings = __MCF_SCOPE.Settings.Vitals
    end
    MCFPlayers.Vitals.ApplySettings(vitalsSettings)
end
if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
    and type(MCFPlayers.UI.VitalsBar) == "table"
    and type(MCFPlayers.UI.VitalsBar.ApplySettings) == "function" then
    local barSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.VitalsBar) == "table" then
        barSettings = __MCF_SCOPE.Settings.VitalsBar
    end
    MCFPlayers.UI.VitalsBar.ApplySettings(barSettings)
end
-- 世界血条（头顶血条）配置：Settings.WorldBar
if MCFPlayers ~= nil and type(MCFPlayers.WorldBar) == "table"
    and type(MCFPlayers.WorldBar.ApplySettings) == "function" then
    local wbSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.WorldBar) == "table" then
        wbSettings = __MCF_SCOPE.Settings.WorldBar
    end
    MCFPlayers.WorldBar.ApplySettings(wbSettings)
end
-- 攻击蓄力条配置：Settings.AttackBar
if MCFPlayers ~= nil and type(MCFPlayers.AttackBar) == "table"
    and type(MCFPlayers.AttackBar.ApplySettings) == "function" then
    local abSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.AttackBar) == "table" then
        abSettings = __MCF_SCOPE.Settings.AttackBar
    end
    MCFPlayers.AttackBar.ApplySettings(abSettings)
end
-- 左侧 BUFF 列表配置：Settings.BuffBar
if MCFPlayers ~= nil and type(MCFPlayers.BuffBar) == "table"
    and type(MCFPlayers.BuffBar.ApplySettings) == "function" then
    local bbSettings = nil
    if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.BuffBar) == "table" then
        bbSettings = __MCF_SCOPE.Settings.BuffBar
    end
    MCFPlayers.BuffBar.ApplySettings(bbSettings)
end
-- 玩家数据落盘间隔（物理帧）：data.mcfPlayers 的位置 / 动作 / 手持快照频率
__MCF_SCOPE.SAVE_EVERY = 10
if type(__MCF_SCOPE.Settings) == "table" and type(__MCF_SCOPE.Settings.PlayerSync) == "table" then
    __MCF_SCOPE.SAVE_EVERY = math.floor(tonumber(__MCF_SCOPE.Settings.PlayerSync.saveFrames) or 10)
end
if __MCF_SCOPE.SAVE_EVERY < 1 then __MCF_SCOPE.SAVE_EVERY = 1 end
-- config.lua 读取结果：排错时看一眼日志就知道配置有没有生效
do
    local nModels, nAnims = 0, 0
    if type(__MCF_SCOPE.Settings) == "table" then
        if type(__MCF_SCOPE.Settings.Models) == "table" then
            for _ in pairs(__MCF_SCOPE.Settings.Models) do nModels = nModels + 1 end
        end
        if type(__MCF_SCOPE.Settings.Anim) == "table" then
            for _ in pairs(__MCF_SCOPE.Settings.Anim) do nAnims = nAnims + 1 end
        end
    end
    BootLog(string.format("config.lua: %d model(s), %d action(s), walk=%.2f",
        nModels, nAnims, tonumber(__MCF_SCOPE.Config.walkSpeed) or 0))
end
-- 载入即编译全部动作。
-- 按键（甚至不触发），那样动作表是空的，自动出生生成出来的人
-- 会一直站着不动。放在这里，dofile 完就一定可用。
__MCF_SCOPE.Anim.BuildAll()
-- 运行时状态
__MCF_SCOPE.State = {
    actors = {},  -- 有序数组
    byId = {},  -- id -> actor
    nextId = 1,
    ctrlDown = false,
    lastFrame = 0,
    nowSec = 0,
    ready = false,
    spawnCount = 0,
    grid = nil,  -- { columns, rows, cellSize, originX, originY }
    solidCache = {},  -- "col:row" -> 碰撞体高度（0 / 0.5 / 1），按方块版本号失效
    solidCacheRev = nil,  -- 上次缓存对应的 Blocks.revision
    upSign = nil,  -- 世界纵轴方向（+1/-1），WorldToScreen 探测
    lastDt = 0,  -- 上一帧的秒数（镜头静止判定用）
    follow = { x = nil, y = nil, still = 0 },
    skinPanel = {
        built = false, visible = false,
        buttons = {},  -- button control name -> skin id
    },
    pendingSkin = nil,  -- { skinId=, actor= } 等下一个物理帧换模型
-- 右键工作台：等下一个物理帧再建界面
    pendingWorkbench = nil,
-- Alt+E：等下一个物理帧再跨脚本加经验
    pendingXpGrant = nil,
-- 本机是否已经生成过人物（自动出生流水线用；防止重复生成）
    spawnedOnce = false,
-- 死亡后是否禁止复活（由 _MCF 的饥饿模式跨脚本推送，见 mcf_players_set_no_respawn）
-- true = 死亡即终局，复活倒计时与复活入口全部失效
    noRespawn = false,
-- 血月筑城跨脚本增益：近战倍率 / 移速倍率 / 等待黎明复活标记
    bloodmoonBuffs = { melee_dmg = 0, move_speed = 0, armor = 0, toughness = 0, regen_hp = 0, damage_resist = 0, blast_resist = 0, kb_resist = 0, arrow_dmg = 0 },
    bloodmoonHold = false,
-- 生成时绑定的队伍 id（GetLocalTeamId）；nil = 还没生成过
    boundTeamId = nil,
-- 本机手上拿着的物品 / 工具（只在变化时推给框架，避免每帧跨模组调用）
    heldItem = nil,
    heldTool = nil,
    heldTier = 0,
-- 是否已经在第一次 Update 里从 data 表重建过全部玩家（每个进程只做一次）
    syncedFromData = false,
-- 最近一次"从 data 重建"建出了几个本机人物（重进接管看门狗用）
    rejoinMine = 0,
-- 最近一次"从 data 重建"看到的记录数 / 归属列表（提前自愈判定用）
    rejoinRecords = 0,
    rejoinOwners = "",
-- 自动出生规划好的身份（playerId / actorId / absTeamId），只在本次生成用
    pendingIdentity = nil,
-- Q/背包丢出的"待生成"队列：输入回调里只入队，物理帧里再真正生成
    pendingDrops = {},
}
__MCF_SCOPE.Actors.State = __MCF_SCOPE.State
-- 日志
function __MCF_SCOPE.Emit(msg)  -- 这里统一叫 Emit。
    BootLog(msg)
end
function __MCF_SCOPE.EmitVerbose(msg)
    if __MCF_SCOPE.Config.verbose then __MCF_SCOPE.Emit(msg) end
end
-- 容器取物专用：Emit 本身已经只写 log.txt，这里不再重复写第二遍
function __MCF_SCOPE.EmitFile(msg)
    BootLog(msg)
end
function __MCF_SCOPE.TeamAny()
    if type(TEAM_ANY) == "number" then return TEAM_ANY end
    return -1
end
-- 调框架的某个接口；失败返回 nil
-- 参数永远传表：引擎内部会 fn(unpack(arg))，传 nil 会在对端报错
function __MCF_SCOPE.CallFramework(fnName, ...)
    if type(MCF_CallScript) ~= "function" then return nil end
    local args = { ... }
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), __MCF_SCOPE.TeamAny(), fnName, args, nil)
    if not ok then
        if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
            MCF_Invoke(MCFLog.Err, "Actors", "MCF_CallScript raised on " .. tostring(fnName))
        end
        return nil
    end
    if type(ret) == "table" and ret.ok == false then return nil end
    if type(ret) == "table" and ret.data ~= nil then return ret.data end
    return ret
end
-- 世界坐标 -> 网格坐标（给 vitals 的横扫判定用）。
MCFPlayers = MCFPlayers or {}
function MCFPlayers.CellOf(x, y)
    local wx, wy = tonumber(x), tonumber(y)
    if wx == nil or wy == nil then return nil end
    local ok, cell = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_CellFromWorld", wx, wy)
    if not ok or type(cell) ~= "table" then return nil end
    local col, row = tonumber(cell.col), tonumber(cell.row)
    if col == nil or row == nil then return nil end
    return math.floor(col), math.floor(row)
end
-- 网格坐标 -> 格子中心世界坐标（给火焰叠加层定位用）；失败返回 nil
function MCFPlayers.WorldOf(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return nil end
    local ok, w = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_WorldFromCell",
        math.floor(c), math.floor(r))
    if not ok or type(w) ~= "table" then return nil end
    local x, y = tonumber(w.x), tonumber(w.y)
    if x == nil or y == nil then return nil end
    return x, y
end
-- 攻击视线检查（挖 / 放同款规则）：两端世界坐标 -> 挡路的格子 col,row。
function MCFPlayers.AttackBlocked(x1, y1, x2, y2)
    local ax, ay = tonumber(x1), tonumber(y1)
    local bx, by = tonumber(x2), tonumber(y2)
    if ax == nil or ay == nil or bx == nil or by == nil then return nil end
    local ok, got = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_AttackPathBlocked", ax, ay, bx, by)
    if not ok or type(got) ~= "table" then return nil end
    local col, row = tonumber(got.col), tonumber(got.row)
    if col == nil or row == nil then return nil end
    return math.floor(col), math.floor(row)
end
-- 复活等待时间（外部模组接口）
function MCFPlayers.SetRespawnSeconds(seconds)
    local sec = tonumber(seconds)
    if sec == nil or sec ~= sec then return nil end
    if sec < 0 then sec = 0 end
    if sec > 86400 then sec = 86400 end
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.SetRespawnSeconds) == "function" then
        MCF_Invoke(V.SetRespawnSeconds, sec)
    end
-- 需求 m00003：改了就写进共同 data，退出重进后还能接回来
-- （players 模块每次上电都会用 config 默认值覆盖一次 settings）
    if type(data) == "table" then
        data.mcfRespawnSeconds = sec
    end
-- 广播给所有端（含自己，幂等）
    if type(SendScriptEvent) == "function" then
        MCF_Invoke(SendScriptEvent, "MCF_PlayerRespawnTime",
            string.format("%q", string.format("%.3f", sec)),
            MCF_Target("_mcf_players"), true)
    end
    return sec
end
-- 读当前复活等待时间（秒）
function MCFPlayers.RespawnSeconds()
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.RespawnSeconds) == "function" then
        local ok, sec = MCF_Invoke(V.RespawnSeconds)
        if ok and sec ~= nil then return sec end
    end
    return 300
end
-- 引擎事件转发：MCF_PlayerRespawnTime "<秒>"
-- 需求 m00003「复活时间投票完成后使用 data 进行赋值保存」：
-- 收到投票结果就顺手写进共同 data（data.mcfRespawnSeconds）。data 是引擎
-- 按脚本自动写入/恢复的那张表，退出重进后依然在；players 模块每次上电都会
-- 先 ApplySettings（拿 config 的默认 60 秒覆盖），靠这份 data 才能把
-- 投票结果接回来 —— 见 vitals/03_revive.lua 的 V.SyncRespawnFromData。
function MCF_PlayerRespawnTime(params)
    local sec = tonumber(params)
    if sec == nil or sec ~= sec then return end
    if sec < 0 then sec = 0 end
    if sec > 86400 then sec = 86400 end
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.SetRespawnSeconds) == "function" then
        MCF_Invoke(V.SetRespawnSeconds, sec)
    end
    if type(data) == "table" then
        data.mcfRespawnSeconds = sec
    end
end
-- 死亡掉落档位（外部接口）：开局投票结算后由 _MCF 的死亡掉落投票推过来
-- "all" = 全部掉落 / "half" = 每格掉一半 / "none" = 一件不掉 /
-- "clear" = 清空背包且不产生掉落物（起床战争的模式硬规则）
function MCFPlayers.SetDeathDropMode(mode)
    local text = tostring(mode or ""):lower()
    if text ~= "all" and text ~= "half" and text ~= "none" and text ~= "clear" then
        return nil
    end
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.SetDeathDropMode) == "function" then
        MCF_Invoke(V.SetDeathDropMode, text)
    end
-- 广播给所有端（含自己，幂等）
    if type(SendScriptEvent) == "function" then
        MCF_Invoke(SendScriptEvent, "MCF_PlayerDeathDropMode",
            string.format("%q", text),
            MCF_Target("_mcf_players"), true)
    end
    return text
end
-- 读当前死亡掉落档位（"all"/"half"/"none"）
function MCFPlayers.DeathDropMode()
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.DeathDropMode) == "function" then
        local ok, mode = MCF_Invoke(V.DeathDropMode)
        if ok and type(mode) == "string" then return mode end
    end
    return "all"
end
-- 引擎事件转发：MCF_PlayerDeathDropMode "<档位>"
function MCF_PlayerDeathDropMode(params)
    local text = tostring(params or ""):lower()
    if text ~= "all" and text ~= "half" and text ~= "none" and text ~= "clear" then return end
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.SetDeathDropMode) == "function" then
        MCF_Invoke(V.SetDeathDropMode, text)
    end
end
-- 玩家花名册（给规则模组 _MCF_rules 用）
-- 返回数组，每项：
-- { playerId, clientIndex, teamId, side, online, alive, hp, hpMax,
-- hunger, hungerMax, armor, armorMax, respawnAt, deathFrame, x, y }
function __MCF_SCOPE.RosterEntry(pid, rec)  -- 纯读共享 data，各端结果一致，可以放心用来判定胜负。
    local v = (type(rec) == "table") and rec.vitals or nil
    if type(v) ~= "table" then v = {} end
    local id = tonumber(pid) or 0
    local teamId = tonumber(rec and rec.teamId) or 0
    local sides = 8
    if type(MAX_SIDES) == "number" and MAX_SIDES > 0 then sides = MAX_SIDES end
    local hp = tonumber(v.hp) or 0
    local dead = (v.dead == true) or hp <= 0
-- 没写过 online 的老记录按"在线"处理；显式 false 才是退出对局。
    local online = 1
    if type(rec) == "table" and rec.online == false then online = 0 end
    return {
        playerId = id,
        clientIndex = math.floor(id / 10000),
        teamId = teamId,
        side = teamId % sides,
        online = online,
-- 用 1/0 而不是布尔：跨模组 MCF_CallScript 的返回值走序列化，数字最稳
        alive = (not dead) and 1 or 0,
        hp = hp,
        hpMax = tonumber(v.hpMax) or 20,
        hunger = tonumber(v.hunger) or 0,
        hungerMax = tonumber(v.hungerMax) or 20,
        armor = tonumber(v.armor) or 0,
        armorMax = tonumber(v.armorMax) or 20,
        respawnAt = tonumber(v.respawnAt) or 0,
-- 倒地帧（起床战争判"床先拆、后倒地"用；见 vitals/02_survival 的 RespawnChanceRevoked）
        deathFrame = tonumber(v.deathFrame) or 0,
        x = tonumber(rec and rec.x) or 0,
        y = tonumber(rec and rec.y) or 0,
    }
end
function MCFPlayers.Roster()
    local out = {}
    if type(data) ~= "table" then return out end
    local shared = data.mcfPlayers
    if type(shared) ~= "table" or type(shared.byId) ~= "table" then return out end
    for key, rec in pairs(shared.byId) do
        if type(rec) == "table" then
            out[#out + 1] = __MCF_SCOPE.RosterEntry(key, rec)
        end
    end
    table.sort(out, function(a, b) return a.playerId < b.playerId end)
    return out
end
-- 跨模组入口：别的模组用 MCF_CallScript(..., "mcf_players_roster", {}, nil) 拿花名册
function mcf_players_roster()
    return MCFPlayers.Roster()
end
-- 跨模组入口：设置复活时间（秒）
function mcf_players_set_respawn_seconds(sec)
    return MCFPlayers.SetRespawnSeconds(sec)
end
-- 跨模组入口：读复活时间（秒）
function mcf_players_respawn_seconds()
    return MCFPlayers.RespawnSeconds()
end
-- 跨模组入口：设置死亡掉落档位（"all"/"half"/"none"）
function mcf_players_set_death_drop_mode(mode)
    return MCFPlayers.SetDeathDropMode(mode)
end
-- 跨模组入口：读死亡掉落档位
function mcf_players_death_drop_mode()
    return MCFPlayers.DeathDropMode()
end
-- 跨模组入口：设置"死亡后不可复活"（1 = 禁止复活，0 = 允许复活）
-- 为什么必须走跨脚本推送：每个脚本的 data 互不可见，
-- 饥饿模式在 _MCF 的 data 里写 mcfNoRespawn，而复活计时/复活入口在
-- _MCF_actors 里读的是它自己那份 data —— 直接读对方的字段永远读不到，
-- 这就是"饥饿游戏里死亡后依然能复活"的根因。
function mcf_players_set_no_respawn(flag)
    local banned = (flag == true or flag == 1)
    __MCF_SCOPE.State.noRespawn = banned
    return banned and 1 or 0
end
-- 跨模组入口：读"死亡后不可复活"当前值（1 / 0）
function mcf_players_no_respawn()
    if __MCF_SCOPE.State.noRespawn == true then return 1 end
    return 0
end
-- 跨模组入口：血月筑城团队永久增益（近战/移速/护甲/韧性/回血/减伤/抗击退/箭伤 + 等待黎明标记）
-- 兼容位置参数展开或 { melee_dmg, move_speed, ... } 表传入
function mcf_players_set_bloodmoon_buffs(a, b, c, d, e, f, g, h, i, j)
    local melee, speed, hold, armor, tough = a, b, c, d, e
    local regen, dmgRes, blastRes, kbRes, arrowDmg = f, g, h, i, j
    if type(a) == "table" then
        melee = a[1] or a.melee_dmg or a.melee
        speed = a[2] or a.move_speed or a.speed
        hold = a[3]
        if hold == nil then hold = a.hold end
        armor = a[4] or a.armor or 0
        tough = a[5] or a.toughness or 0
        regen = a[6] or a.regen_hp or 0
        dmgRes = a[7] or a.damage_resist or 0
        blastRes = a[8] or a.blast_resist or 0
        kbRes = a[9] or a.kb_resist or 0
        arrowDmg = a[10] or a.arrow_dmg or 0
    end
    melee = math.max(0, math.min(5, tonumber(melee) or 0))
    speed = math.max(0, math.min(5, tonumber(speed) or 0))
    armor = math.max(0, math.min(40, tonumber(armor) or 0))
    tough = math.max(0, math.min(20, tonumber(tough) or 0))
    regen = math.max(0, math.min(20, tonumber(regen) or 0))
    dmgRes = math.max(0, math.min(0.75, tonumber(dmgRes) or 0))
    blastRes = math.max(0, math.min(0.85, tonumber(blastRes) or 0))
    kbRes = math.max(0, math.min(0.85, tonumber(kbRes) or 0))
    arrowDmg = math.max(0, math.min(5, tonumber(arrowDmg) or 0))
    __MCF_SCOPE.State.bloodmoonBuffs = {
        melee_dmg = melee, move_speed = speed, armor = armor, toughness = tough,
        regen_hp = regen, damage_resist = dmgRes, blast_resist = blastRes, kb_resist = kbRes, arrow_dmg = arrowDmg,
    }
    __MCF_SCOPE.State.bloodmoonHold = (tonumber(hold) == 1 or hold == true)
    return 1
end
-- 跨模组入口：读本机当前被操控人物的世界坐标
-- 返回 { ok = true, x =, y = }；没人操控 / 人物倒地时 { ok = false }。
-- _MCF_world 每十几帧轮询一次，用来做"玩家在封闭空间里就揭示该区域"的
-- 地下遮罩（表现层状态，各端只关心自己的操控人物，不需要广播）。
function mcf_player_pos()
    local actor = __MCF_SCOPE.State.controlled
    if type(actor) ~= "table" or actor.vitalsDown == true then
        return { ok = false }
    end
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if x == nil or y == nil then return { ok = false } end
    return { ok = true, x = x, y = y }
end
-- 跨模组入口：本机玩家的稳定编号（客户端号 * 10000 + 角色号）
-- 框架的维度切换事件要用它判断"这一跳是不是本机玩家自己的"
function mcf_player_self_pid()
    local pid = tonumber(__MCF_SCOPE.State.localPlayerId)
    if pid == nil then
        local actor = __MCF_SCOPE.State.controlled
        if type(actor) == "table" then pid = tonumber(actor.playerId) end
    end
    if pid == nil then return { ok = false } end
    return { ok = true, pid = math.floor(pid) }
end
-- 跨模组入口：维度切换已写进记录，把本机被操控人物重锚到新维度的位置
-- pid 不是本机玩家时什么也不做（远端人物由它自己的姿态同步负责）
function mcf_players_dim_apply(a, b, c, d)
-- MCF_CallScript 在对端按位置展开：可传 {pid, dim, x, y}，也可能直接收到整表
    local args = a
    if type(a) ~= "table" then args = { a, b, c, d } end
    local pid = args[1]
    local dim = args[2]
    if dim == nil then dim = args.dim end
-- 可选落点：传送门把共同记录里的 posByDim 坐标直接带过来。
-- 人物模块自己的预测记录可能还是旧维度的坐标，按那份重锚会掉进地形深处。
    local wantX = tonumber(args[3])
    local wantY = tonumber(args[4])
    local target = tonumber(pid)
    if target == nil then return false end
    local selfPid = tonumber(__MCF_SCOPE.State.localPlayerId)
    if selfPid == nil or math.floor(target) ~= math.floor(selfPid) then return false end
    local actor = __MCF_SCOPE.State.controlled
    if type(actor) ~= "table" then return false end
-- 换维度后脚下方块表换了：碰撞缓存靠 Blocks.revision 失效，这里显式同步一次
    if __MCF_SCOPE.Actors ~= nil and type(__MCF_SCOPE.Actors.SyncSolidCache) == "function" then
        MCF_Invoke(__MCF_SCOPE.Actors.SyncSolidCache)
    end
    if wantX ~= nil and wantY ~= nil then
-- 落点在传送门地板/填充格附近：只允许上下 2 格吸附，
-- 不能像普通重锚那样一路往下找地形（浮空门上会直接掉到谷底）。
        actor.x, actor.y = wantX, wantY
        local okS, moved = MCF_Invoke(__MCF_SCOPE.Control.SettleOnGround, actor,
            __MCF_SCOPE.Config, 2, 2)
        return okS and moved == true
    end
    local ok, moved = MCF_Invoke(__MCF_SCOPE.Actors.Reanchor, actor)
    return ok and moved == true
end
-- 是否已经能确定网格布局
function __MCF_SCOPE.Actors.IsReady()
    return __MCF_SCOPE.State.ready
end
-- 世界是否已经"能站人"（网格 + 地形方块都就绪）
function __MCF_SCOPE.Actors.WorldReady()
    if not __MCF_SCOPE.Actors.IsReady() then return false end
    local ok, info = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_IsWorldReady")
    if ok and type(info) == "table" and info.ready ~= nil then
        return tonumber(info.ready) == 1
    end
    local g = __MCF_SCOPE.CallFramework("mcf_api_GetGridInfo")
    if type(g) ~= "table" or g.ok ~= true then return false end
    local total = tonumber(g.block_total)
    if total == nil then return false end
    return total > 0
end
-- F5: 重进同步闸门是否已开（首次重放收敛 或 握手了结 / 放弃）。
-- 开了才允许重进人物的物理跑起来，否则方块表还有洞时会穿方块。
function __MCF_SCOPE.Actors.RejoinSyncOpen()
    local ok, gate = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_WorldSyncGate")
    if ok and type(gate) == "table" and gate.ok == true then
        return tonumber(gate.open) == 1
    end
    return true
end
-- 地形刚就绪时把人物放回地面。
-- 重进时人物在"地形还没还原"的那几帧里就被建出来了，物理已经往下掉了一截；
-- 这里把位置拉回记录点（data 里最后一帧落盘的坐标）再吸附到地面。
function __MCF_SCOPE.Actors.Reanchor(actor)
    if type(actor) ~= "table" then return false end
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if MCFPlayers ~= nil and type(MCFPlayers.Record) == "function" then
        local okR, rec = MCF_Invoke(MCFPlayers.Record, actor.playerId)
        if okR and type(rec) == "table" then
            x = tonumber(rec.x) or x
            y = tonumber(rec.y) or y
        end
    end
    if x == nil or y == nil then return false end
-- ★ 换维度后原坐标可能悬在虚空里（末地的岛与岛之间、下界的洞窟空腔）。
-- 先把坐标夹进网格，再让下面按"这一维度"的方块表找落点 —— 否则人物一站上去
-- 就踩空：末地掉虚空直接判死（日志 void landing death），下界落进洞里。
    x, y = __MCF_SCOPE.Actors.ClampSpawn(x, y)
-- 位置直接写回（Control 的状态里也有一份，Step 之前以 actor.x/y 为准）
    actor.x, actor.y = x, y
    local ms = nil
    if type(__MCF_SCOPE.Control) == "table" and type(__MCF_SCOPE.Control.EnsureState) == "function" then
        local okS, st = MCF_Invoke(__MCF_SCOPE.Control.EnsureState, actor)
        if okS and type(st) == "table" then ms = st end
    end
    if ms ~= nil then
        ms.vy = 0
        if ms.vx ~= nil then ms.vx = 0 end
    end
    if type(__MCF_SCOPE.Control) == "table" and type(__MCF_SCOPE.Control.SettleOnGround) == "function" then
        MCF_Invoke(__MCF_SCOPE.Control.SettleOnGround, actor, __MCF_SCOPE.Config)
    end
    __MCF_SCOPE.Emit(string.format("reanchor: pid=%s -> %.0f,%.0f (terrain ready)",
        tostring(actor.playerId), actor.x, actor.y))
    return true
end
-- 把坐标夹进网格内（留一格边），并尽量落在一块实心方块的地面上。
-- 找法：先看脚底那一列的"正下方最近实心格"，再不行左右各试几列。
-- 只读本机网格 + 当前视图维度的方块表，不改共享状态。
function __MCF_SCOPE.Actors.ClampSpawn(x, y)
    local g = __MCF_SCOPE.State.grid
    if type(g) ~= "table" then return x, y end
    local cell = tonumber(g.cellSize)
    local cols = tonumber(g.columns)
    local rows = tonumber(g.rows)
    if cell == nil or cols == nil or rows == nil then return x, y end
    if cell <= 0 or cols < 3 or rows < 3 then return x, y end
    local originX = tonumber(g.originX) or 0
    local originY = tonumber(g.originY) or 0
    local up = 1
    if type(__MCF_SCOPE.Actors.UpSign) == "function" then
        local v = tonumber(__MCF_SCOPE.Actors.UpSign())
        if v == 1 or v == -1 then up = v end
    end
-- 世界坐标 -> 格子
    local col = math.floor((x - originX) / cell)
    local row = math.floor((y - originY) / cell)
    if col < 1 then col = 1 elseif col > cols - 2 then col = cols - 2 end
    if row < 1 then row = 1 elseif row > rows - 2 then row = rows - 2 end
-- 一格能不能站人：脚下实心、本格与头顶都不是实心
    local function Usable(c, r)
        if c < 0 or c > cols - 1 then return false end
        local okB, belowSolid = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_IsSolidCell", c, r - up)
        if not okB or belowSolid ~= true then return false end
        local okH, hereSolid = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_IsSolidCell", c, r)
        if okH and hereSolid == true then return false end
        local okA, aboveSolid = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_IsSolidCell", c, r + up)
        if okA and aboveSolid == true then return false end
        return true
    end
-- 先竖直找（同一列往下 / 往上），再左右扩散：
-- 末地的岛是横向排布的，横向搜索比纵向有效；下界的洞窟同理。
    local function CellX(c) return originX + (c + 0.5) * cell end
    local function CellY(r) return originY + (r + 0.5) * cell end
    if Usable(col, row) then return CellX(col), CellY(row) end
    local dr
    for dr = 1, rows do
        local r1 = row + dr * up
        if r1 < 0 or r1 > rows - 1 then break end
        if Usable(col, r1) then return CellX(col), CellY(r1) end
        local r2 = row - dr * up
        if r2 >= 0 and r2 <= rows - 1 and Usable(col, r2) then
            return CellX(col), CellY(r2)
        end
    end
    local dc
    for dc = 1, cols do
        local c1 = col + dc
        if c1 > cols - 1 then break end
        if Usable(c1, row) then return CellX(c1), CellY(row) end
        local c2 = col - dc
        if c2 >= 0 and Usable(c2, row) then return CellX(c2), CellY(row) end
    end
-- 实在没找到：只夹进网格，交给 SettleOnGround 自己往下找
    return CellX(col), CellY(row)
end
-- 问框架要网格信息（列数/行数/格宽/原点），成功一次就缓存
function __MCF_SCOPE.Actors.RefreshGrid()
    local info = __MCF_SCOPE.CallFramework("mcf_api_GetGridInfo")
    if type(info) ~= "table" then return false end
    local cols = tonumber(info.columns)
    local rows = tonumber(info.rows)
    local cell = tonumber(info.cell_size) or tonumber(info.cellSize)
    if cols == nil or rows == nil or cell == nil or cell <= 0 then return false end
    __MCF_SCOPE.State.grid = {
        columns = cols,
        rows = rows,
        cellSize = cell,
        originX = tonumber(info.origin_x or info.originX) or 0,
        originY = tonumber(info.origin_y or info.originY) or 0,
    }
    __MCF_SCOPE.State.ready = true
    return true
end
function __MCF_SCOPE.Actors.CellSize()
    if type(__MCF_SCOPE.State.grid) == "table" then
        local v = tonumber(__MCF_SCOPE.State.grid.cellSize)
        if v ~= nil and v > 0 then return v end
    end
    return nil
end
-- 1 格 = 多少世界单位；拿不到网格时按 128 兜底
function __MCF_SCOPE.Actors.Unit()
    local cell = __MCF_SCOPE.Actors.CellSize()
    if cell == nil then
        __MCF_SCOPE.Actors.RefreshGrid()
        cell = __MCF_SCOPE.Actors.CellSize()
    end
    return cell or 128
end
function __MCF_SCOPE.Actors.DetectUpSign()
    if type(WorldToScreen) ~= "function" then return nil end
    local baseX, baseY, probe = 1000, 1000, 128
    local g = __MCF_SCOPE.State.grid
    if type(g) == "table" and g.cellSize > 0 then
        probe = g.cellSize
        baseX = g.originX + g.cellSize * 10
        baseY = g.originY + g.cellSize * 10
    end
    local okA, a = MCF_Invoke(WorldToScreen, { x = baseX, y = baseY, z = 0 })
    if not okA or type(a) ~= "table" then return nil end
    local okB, b = MCF_Invoke(WorldToScreen, { x = baseX, y = baseY + probe, z = 0 })
    if not okB or type(b) ~= "table" then return nil end
    local ay, by = tonumber(a.y), tonumber(b.y)
    if ay == nil or by == nil then return nil end
    local dy = by - ay
    if math.abs(dy) < 1e-6 then return nil end
-- 世界 y 变大而屏幕 y 变小 -> 世界 +y 朝上
    return (dy < 0) and 1 or -1
end
-- 取纵轴符号
