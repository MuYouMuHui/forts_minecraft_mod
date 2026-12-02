local __MCF_SCOPE = MCFModules.blocks_mining -- 本机模块上下文
-- blocks/mining.lua —— 挖掘（调试版：按住鼠标左键持续挖，暂不掉落物）
Blocks.Mining = {}
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
-- 调试挖掘开关 / debug mining toggle
Blocks.Mining.enabled = false
-- 鼠标左键是否按住
Blocks.Mining.holding = false
-- 当前目标格
Blocks.Mining.col = nil
Blocks.Mining.row = nil
-- 当前进度 0~1
Blocks.Mining.progress = 0
-- 当前这一块开始挖的真实时间（秒）；nil = 还没开始/不可用
Blocks.Mining.startedAt = nil
-- 上一次 Frame 的真实时间，用来算音效和 fallback 的 dt
Blocks.Mining.lastUpdate = nil
-- 当前显示的裂纹阶段（-1 = 没有控件）
Blocks.Mining.stage = -1
-- 当前裂纹控件名
Blocks.Mining.control = nil
-- 调试统计：一共挖掉多少块
Blocks.Mining.broken = 0
-- 音效计时：离下一次播放还剩多久 / 本次间隔
Blocks.Mining.soundTimer = 0
Blocks.Mining.soundInterval = 0
-- 音效随机间隔：音频是纯本机的，用引擎**本地**随机 GetRandomFloatLocal
-- （不碰共享确定性流；项目规则：不允许用哈希/LCG 获取随机数）
local function SoundRandom()
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            return v
        end
    end
    return 0.5
end
-- 抽一个 [Min, Max] 的播放间隔
local function NextSoundInterval()
    local low = Config.MiningSoundMinInterval
    local high = Config.MiningSoundMaxInterval
    if not Util.IsFinite(low) or low < 0 then low = 0.18 end
    if not Util.IsFinite(high) or high < low then high = low + 0.24 end
    return low + (high - low) * SoundRandom()
end
-- 播一次挖掘音效：具体播什么由方块注册表决定（material 分组 / 单块覆盖）
-- 解析顺序和默认值见 blocks/sound.lua 与 blocks/config.lua 的 MaterialSounds
local function PlayMiningSound(col, row)
    local typeId = Blocks.TypeAt(col, row)
    if typeId == nil or typeId == 0 then return end
-- 挖掘循环音效交给统一的音效系统：按方块类型查配置表（草/土/石/木/矿…）
    if Grid.Sound ~= nil and type(Grid.Sound.Block) == "function" then
        MCF_Invoke(Grid.Sound.Block, "mine", typeId, col, row)
        return
    end
-- 音效模块不可用时的旧路径兜底
    Blocks.Sound.PlayAt(typeId, "mine", col, row)
end
-- 裂纹贴图同步
-- 挖掘进度本来各端各算各的（谁按住左键谁推进），但"裂纹画在第几格、裂到
-- 在挖哪一格，多人合挖时各人画面里的裂纹也各不相同。
-- 做法：本机裂纹阶段变化时广播一条很短的包（"col|row|stage|client"），
-- 收端用独立命名空间在世界坐标里画同名裂纹；对方停手/挖穿会再发一条
-- stage=-1 清掉，另外每条远程裂纹有 60 帧 TTL，防止丢包后永远挂着。
-- 为什么走 Grid.Api.SendEventLater：直接 SendScriptEvent 在别的模组的
-- MCF_CallScript 帧里会被引擎静默丢弃，排队到框架自己的物理帧发才可靠。
Blocks.Mining.Remote = Blocks.Mining.Remote or {}  -- "col:row" -> { stage, untilTime, control }
Blocks.Mining.remoteTime = Blocks.Mining.remoteTime or 0  -- 累计秒数（渲染帧率不同也不影响过期）
Blocks.Mining.REMOTE_TTL = 3.0  -- 3 秒没更新 = 对方停手了 / 包丢了
local function LocalClientIndex()  -- 本机客户端号（引擎没这个 API 时返回 nil）
    if Blocks.Mining.localClient ~= nil then return Blocks.Mining.localClient end
    if type(GetLocalClientIndex) == "function" then
        local ok, value = MCF_Invoke(GetLocalClientIndex)
        if ok and tonumber(value) ~= nil then
            Blocks.Mining.localClient = math.floor(tonumber(value))
        end
    end
    return Blocks.Mining.localClient
end
local function RemoteKey(col, row)  -- 远程裂纹的 key（和 Grid 的 CellKey 同形）
    return Util.FmtInt(col) .. ":" .. Util.FmtInt(row)
end
local function RemoteControlName(col, row)  -- 独立前缀，绝不和本机裂纹控件撞名
    return Config.DestroyPrefix .. "n" .. Util.FmtInt(col) .. "_" .. Util.FmtInt(row)
end
local function DeleteRemoteOverlay(key)  -- 删掉某格"别人挖的"裂纹
    local entry = Blocks.Mining.Remote[key]
    if type(entry) ~= "table" then return end
    Blocks.Mining.Remote[key] = nil
    if entry.control == nil then return end
    Util.WithControlFrame(1, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", entry.control)
        end
    end)
end
local function ClearRemoteOverlays()  -- 换局 / 清理：把所有远程裂纹都删掉
    local keys = {}
    for key in pairs(Blocks.Mining.Remote) do keys[#keys + 1] = key end
    for i = 1, #keys do DeleteRemoteOverlay(keys[i]) end
end
local function ShowRemoteOverlay(col, row, stage)  -- 在世界格上画/刷别人的裂纹
    local size = GridGrid.cellSize
    if not Util.IsFinite(size) or size <= 0 then return false end
    local left, bottom = GridGrid.WorldCellCorner(col, row)
    if left == nil then return false end
    local z = Config.DestroyZ
    if not Util.IsFinite(z) then z = -205 end
    local key = RemoteKey(col, row)
    local entry = Blocks.Mining.Remote[key]
    if type(entry) ~= "table" then
        entry = { stage = -1, untilTime = 0, control = nil, shownStage = -1 }
        Blocks.Mining.Remote[key] = entry
    end
    entry.stage = stage
    entry.untilTime = (Blocks.Mining.remoteTime or 0) + Blocks.Mining.REMOTE_TTL
-- 阶段没变、控件还在：只续 TTL，不重建控件
    if entry.control ~= nil and entry.shownStage == stage then return true end
    local name = RemoteControlName(col, row)
    local sprite = Config.DestroySpritePrefix .. Util.FmtInt(stage)
    local oldControl = entry.control
    if oldControl ~= nil then
        Util.WithControlFrame(1, function()
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", oldControl)
            end
        end)
        entry.control = nil
        entry.shownStage = -1
    end
-- 这里是在世界里建控件（FRAME_WORLD），调用是同步的；真正要小心的不是时序，
-- 而是记账：所有状态都必须在创建成功之后写，否则 RemoteTick 删不掉残留裂纹。
    Util.WithControlFrame(1, function()
        if Blocks.Mining.Remote[key] ~= entry then return end
        if type(AddSpriteControl) ~= "function" then return end
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite,
            ANCHOR_TOP_LEFT or 0,
            { x = size, y = size, z = 0 },
            { x = left, y = bottom, z = z }, true)
        if ok and res ~= false then
            entry.control = name
            entry.shownStage = stage
        end
    end)
    return true
end
local function QueueOverlay(col, row, stage)  -- 广播本机裂纹状态（stage < 0 = 清掉）
    if col == nil or row == nil then return false end
    if Grid.Api == nil or type(Grid.Api.SendEventLater) ~= "function" then return false end
    local client = LocalClientIndex()
-- 维度进包：裂纹只应该出现在挖掘者所在的那一维
    local packet = table.concat({
        Util.FmtInt(Blocks.viewDim or 0),
        Util.FmtInt(col), Util.FmtInt(row), Util.FmtInt(stage),
        client ~= nil and tostring(client) or "?",
    }, "|")
    return Grid.Api.SendEventLater("MCF_MiningOverlay", packet, MCF_Target("_mcf")) == true
end
local function RemoteTick(timeDelta)  -- 每渲染帧：按秒累计，过期就清（别让丢包的裂纹永远挂着）
    local dt = tonumber(timeDelta) or 0
    if not Util.IsFinite(dt) or dt <= 0 then
        dt = 1 / 60
    elseif dt > 1 then
        dt = dt / 1000  -- 和 Frame 一样：>1 视为毫秒
    end
    if dt > 0.1 then dt = 0.1 end  -- 卡顿/切后台回来时别一次跳过太久
    local now = (Blocks.Mining.remoteTime or 0) + dt
    Blocks.Mining.remoteTime = now
    local stale = nil
    for key, entry in pairs(Blocks.Mining.Remote) do
        if type(entry) ~= "table" or (tonumber(entry.untilTime) or 0) <= now then
            stale = stale or {}
            stale[#stale + 1] = key
        end
    end
    if stale ~= nil then
        for i = 1, #stale do DeleteRemoteOverlay(stale[i]) end
    end
end
-- 收端入口（根 script.lua 的 MCF_MiningOverlay 转发到这里）
-- params = "dim|col|row|stage|client"；没有维度段的老包按主世界处理
function Blocks.Mining.OnOverlayEvent(params)
    if type(params) ~= "string" then return false end
    local dimS, colS, rowS, stageS, clientS = params:match("^(%d+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|([^|]*)$")
    if colS == nil then
-- 旧格式 "col|row|stage|client"
        colS, rowS, stageS, clientS = params:match("^(%-?%d+)|(%-?%d+)|(%-?%d+)|([^|]*)$")
        dimS = "0"
    end
    if colS == nil then return false end
    local col = tonumber(colS)
    local row = tonumber(rowS)
    local stage = tonumber(stageS)
    local dim = math.floor(tonumber(dimS) or 0)
    if col == nil or row == nil or stage == nil then return false end
-- 别的维度的裂纹不画：玩家看不到另一维的挖掘过程
    if dim ~= (Blocks.viewDim or 0) then return true end
-- 自己发的回声不画（本机已经有一张更准的裂纹了）
    local mine = LocalClientIndex()
    local sender = tonumber(clientS)
    if mine ~= nil and sender ~= nil and mine == sender then return true end
-- 拿不到本机 client 号时（旧引擎）：自己发的包也会回到自己这里。
-- 本机正在画的那一格以本机为准，直接忽略回声，避免两张裂纹叠在一起。
    if Blocks.Mining.overlayCol == col and Blocks.Mining.overlayRow == row then
        return true
    end
    if type(GridGrid.IsReady) == "function" then
        local ok, ready = MCF_Invoke(GridGrid.IsReady)
        if not ok or ready ~= true then return false end
    end
    if stage < 0 then
        DeleteRemoteOverlay(RemoteKey(col, row))
        return true
    end
-- 格子已经被挖掉了（包到得比方块同步晚）：别在空气上画裂纹
    local blockType = Blocks.TypeAt(col, row)
    if blockType == nil or blockType == 0 then
        DeleteRemoteOverlay(RemoteKey(col, row))
        return false
    end
-- 远程裂纹最多挂 64 条：地图再大也不该为了几条视觉特效无限建控件
    local count = 0
    for _ in pairs(Blocks.Mining.Remote) do count = count + 1 end
    if count >= 64 then
        local oldKey = next(Blocks.Mining.Remote)
        if oldKey ~= nil then DeleteRemoteOverlay(oldKey) end
    end
    return ShowRemoteOverlay(col, row, stage) ~= false
end
-- 删掉裂纹控件
-- silent = true：只是换阶段/内部重建，不通知别人擦（新阶段紧跟着会广播）
-- 每次显示/清除都递增 showToken：ShowOverlay 在回调里对号，
-- 万一坐标/方块状态在建控件前又变了，已经过期的这次就不会把裂纹画回去。
local showSeq = 0
local function DeleteOverlay(silent)
    local name = Blocks.Mining.control
    local oldCol, oldRow = Blocks.Mining.overlayCol, Blocks.Mining.overlayRow
    showSeq = showSeq + 1
    Blocks.Mining.showToken = showSeq
    Blocks.Mining.control = nil
    Blocks.Mining.stage = -1
    Blocks.Mining.overlayCol = nil
    Blocks.Mining.overlayRow = nil
    if name == nil then return end
-- 本机停手/挖穿/换目标：告诉别人这一格的裂纹可以擦了
    if silent ~= true and oldCol ~= nil and oldRow ~= nil then
        QueueOverlay(oldCol, oldRow, -1)
    end
    Util.WithControlFrame(1, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
    end)
end
-- 在格子上盖一张裂纹贴图
local function ShowOverlay(col, row, stage)
    local size = GridGrid.cellSize
    if not Util.IsFinite(size) or size <= 0 then return end
    local left, bottom = GridGrid.WorldCellCorner(col, row)
    if left == nil then return end
    local z = Config.DestroyZ
    if not Util.IsFinite(z) then z = -205 end
    local name = Config.DestroyPrefix .. Util.FmtInt(col) .. "_" .. Util.FmtInt(row)
    local sprite = Config.DestroySpritePrefix .. Util.FmtInt(stage)
-- 换阶段就重建同名控件，简单且不会残留旧阶段
    DeleteOverlay(true)
    local token = Blocks.Mining.showToken
    Util.WithControlFrame(1, function()
        if Blocks.Mining.showToken ~= token then return end  -- 已停手/已换目标
        if type(AddSpriteControl) ~= "function" then return end
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite,
            ANCHOR_TOP_LEFT or 0,
            { x = size, y = size, z = 0 },
            { x = left, y = bottom, z = z }, true)
        if not ok or res == false then return end
        Blocks.Mining.control = name
        Blocks.Mining.stage = stage
        Blocks.Mining.overlayCol = col
        Blocks.Mining.overlayRow = row
-- 阶段真的变了才广播：同一阶段重复 ShowOverlay 的情况很少，多一条也无害
        QueueOverlay(col, row, stage)
    end)
end
-- 是否处于"关闭"状态（HUD / 玩家模块读它来决定要不要提示）
function Blocks.Mining.IsEnabled()
    return Blocks.Mining.enabled == true
end
-- 鼠标左键按下 / 松开
function Blocks.Mining.SetHolding(down)
    Blocks.Mining.holding = down == true
    if not Blocks.Mining.holding then
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        DeleteOverlay()
    end
end
Blocks.Mining.actorX = nil
Blocks.Mining.actorY = nil
-- 手上拿的方块名（快捷栏选中格的物品）；"" = 空手，右键不放置
Blocks.Mining.heldBlock = ""
Blocks.Mining.heldTool = nil
Blocks.Mining.heldTier = 0
Blocks.Mining.heldEnch = nil
-- 当前目标能不能掉落（HUD / 提示用）
Blocks.Mining.lastHarvestOk = true
function Blocks.Mining.SetActorPos(x, y)
    Blocks.Mining.actorX = tonumber(x)
    Blocks.Mining.actorY = tonumber(y)
end
-- 玩家脚底所在的格子（没有坐标时返回 nil）
function Blocks.Mining.ActorCell()
    local ax, ay = Blocks.Mining.actorX, Blocks.Mining.actorY
    if ax == nil or ay == nil then return nil, nil end
    local skyStep = -1
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then skyStep = v end
    end
    local cell = GridGrid.cellSize
    if not Util.IsFinite(cell) or cell <= 0 then cell = 32 end
-- 往天空方向挪 1/8 格：脚底仍在同一格内，但离开边界
    local probeY = ay + skyStep * (cell * 0.125)
    return GridGrid.CellFromWorld(ax, probeY)
end
-- 这一格是否被人物身体占着（会挡住放置）。
local function CellBlockedByActor(col, row)
    local ac, ar = Blocks.Mining.ActorCell()
    if ac == nil then return false end
-- 世界纵轴方向：天空在 ar + skyStep 那边
    local skyStep = -1
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then skyStep = v end
    end
-- 人物占用的行：脚底格 + 往上 1 格（1.75 格高，头顶那格还空着）
    for k = 0, 1 do
        if col == ac and row == ar + skyStep * k then return true end
    end
    return false
end
-- 目标格中心到玩家的距离（格）；没有玩家坐标时返回 0（不限制）
local function DistanceToCell(col, row)
    local ax, ay = Blocks.Mining.actorX, Blocks.Mining.actorY
    if ax == nil or ay == nil then return 0 end
    local wx, wy = GridGrid.WorldFromCell(col, row)
    if wx == nil or wy == nil then return 0 end
    local cell = GridGrid.cellSize
    if not Util.IsFinite(cell) or cell <= 0 then return 0 end
    local dx, dy = wx - ax, wy - ay
    return math.sqrt(dx * dx + dy * dy) / cell
end
-- 破坏 / 放置检查（"眼睛到目标格"的视线判定）
local function BodySkyStep()
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return v end
    end
    return -1
end
-- 眼睛离脚底的高度（格）：碰撞盒 1.75 格，1.2 格正好落在头部那格里
local EYE_HEIGHT_CELLS = 1.2
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.Config = Config
__MCF_SCOPE.Util = Util
__MCF_SCOPE.GridGrid = GridGrid
__MCF_SCOPE.NextSoundInterval = NextSoundInterval
__MCF_SCOPE.PlayMiningSound = PlayMiningSound
__MCF_SCOPE.ClearRemoteOverlays = ClearRemoteOverlays
__MCF_SCOPE.RemoteTick = RemoteTick
__MCF_SCOPE.DeleteOverlay = DeleteOverlay
__MCF_SCOPE.ShowOverlay = ShowOverlay
__MCF_SCOPE.CellBlockedByActor = CellBlockedByActor
__MCF_SCOPE.DistanceToCell = DistanceToCell
__MCF_SCOPE.BodySkyStep = BodySkyStep
__MCF_SCOPE.EYE_HEIGHT_CELLS = EYE_HEIGHT_CELLS
