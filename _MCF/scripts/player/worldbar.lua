-- player/worldbar.lua —— 世界血条（头顶血条）
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local Bar = {}
P.WorldBar = Bar
-- 配置（Settings.WorldBar 可以逐项覆盖）
local DEFAULTS = {
    enabled = true,
-- 控件名：前缀 + 稳定编号 + 后缀
    prefix = "MCFP_WB_",
    trackSuffix = "_T",
    fillSuffix = "_F",
-- 玩家名称文本控件配置
    showName = true,
    nameSuffix = "_N",
    nameStyle = "Normal",
    nameGap = 6,
    nameZOffset = 1,
-- 纯白可乘色精灵：MCF_GRID_TEX 是 8x8 纯白图，铺开就是纯色块
    sprite = "MCF_GRID_TEX",
-- 世界尺寸（世界单位；1 格 = 128）
    width = 96,
    height = 9,
-- 相对人物脚底向上多少世界单位（要高于人物贴图 ≈ 1.9 格）
    offsetY = 268,
-- 层深：世界层控件 z 数值越大越靠前（方块 -210，遮罩 -206）；
-- 血条取 1000 压过方块与遮罩，名称再 +1 压在血条之上。
    z = 1000,
-- 只显示本机队伍的人物
    localTeamOnly = false,
-- 满血时隐藏（只看得到受过伤的）
    hideFull = false,
-- 旧行为（默认关）：按遮罩快照把"站在被遮格子里"的人的血条藏起来。
-- 用户后来要求血条不再被剔除，所以默认 false；想看旧效果就改成 true。
    hideMasked = false,
-- 只看得到自己操控的那个人（测试用，默认关）
    ownOnly = false,
-- 怪物 / 动物的头顶血条（与玩家同一套样式）：默认开，范围按格算
    mobBars = true,
    mobBarRange = 24,
    beatEnabled = true,
-- 颜色：0..255，第四个是透明度
    trackColour = { 0, 0, 0, 180 },
    colours = {
        ownTeam = { 0, 255, 0, 245 },
-- 同一阵营的其他队伍也算友军 -> 同样绿色（想区分可以改回蓝色）
        allyTeam = { 0, 220, 80, 245 },
        enemyTeam = { 255, 55, 55, 245 },
    },
}
Bar.settings = DEFAULTS
-- 本机缓存：stableId -> { x, y, z, width, height, fraction, visible, track, fill, name, nameClient, teamId, localTeam }
Bar.cache = {}
Bar.diag = { remaining = 120, started = false, lastX = nil }
local PHYSICS_PERIOD = 1 / 25
local MOTION_TELEPORT2 = 512 * 512
Bar.built = 0
Bar.frames = 0
Bar.clientMapRevision = nil  -- 上次采用的客户端映射版本号
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 统一显示帧时间差为秒，兼容引擎毫秒与测试秒两种输入
local function DeltaSeconds(value, fallback)
    local dt = tonumber(value)
    if dt == nil or dt ~= dt then return fallback end
    if dt > 1 then dt = dt / 1000 end
    if dt < 0 then dt = 0 elseif dt > 0.25 then dt = 0.25 end
    return dt
end
-- 显示帧目标追踪：位置目标由 Update 物理帧按 sampleInterval 采集，
-- 只有物理帧发现位置变化时，显示帧才按真实 dt 做平滑靠近
Bar.sampleInterval = 15  -- 物理帧跟踪间隔（画质档位：15/12/10/5）
Bar.motion = {}
Bar.snapshot = nil       -- 物理帧采集的血条快照
Bar.snapshotMap = {}     -- 快照按 key 索引
Bar.needsRedraw = false  -- 物理帧发现位置或状态变化后置 true
Bar.animating = false    -- 当前是否处于平滑位移动画中
Bar.drawnLift = 0        -- 上次绘制使用的心跳抬升
Bar.lastPhysFrame = nil  -- 上次物理帧采集帧号
local function MotionPosition(key, x, y, timeDelta, physicsFrame)
    x = tonumber(x) or 0
    y = tonumber(y) or 0
    local frame = tonumber(physicsFrame)
    if frame == nil then
        Bar.motion[key] = nil
        return x, y, 1
    end
    local dt = DeltaSeconds(timeDelta, 1 / 60)
    local st = Bar.motion[key]
    if st == nil then
        st = {
            sampleFrame = frame, drawX = x, drawY = y,
            fromX = x, fromY = y, toX = x, toY = y, alpha = 1, idle = false,
        }
        Bar.motion[key] = st
        return x, y, 1
    end
    local jx, jy = x - st.drawX, y - st.drawY
    local jumped = (frame < st.sampleFrame) or (jx * jx + jy * jy > MOTION_TELEPORT2)
    if jumped then
        st.sampleFrame = frame
        st.drawX, st.drawY = x, y
        st.fromX, st.fromY = x, y
        st.toX, st.toY = x, y
        st.alpha = 1
        st.idle = false
        return x, y, 1
    end
    local changed = (x ~= st.toX or y ~= st.toY)
    if changed then
        st.sampleFrame = frame
        st.fromX, st.fromY = st.drawX, st.drawY
        st.toX, st.toY = x, y
        st.alpha = 0
        st.idle = false
    elseif st.alpha >= 1 then
        st.idle = true
    end
    if st.alpha < 1 then
        local interval = tonumber(Bar.sampleInterval) or 15
        if interval < 1 then interval = 1 end
        local sampleSeconds = interval * PHYSICS_PERIOD
        local alpha = st.alpha + dt / sampleSeconds
        if alpha > 1 then alpha = 1 end
        st.alpha = alpha
        st.drawX = st.fromX + (st.toX - st.fromX) * alpha
        st.drawY = st.fromY + (st.toY - st.fromY) * alpha
    end
    return st.drawX, st.drawY, st.alpha
end
local function SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.WorldBar] " .. tostring(msg))
    end
end
-- 每帧失败分支专用：一坏就逐帧刷屏，只写 log.txt 不刷控制台
local function SubLogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.WorldBar] " .. tostring(msg))
    else
        SubLog(msg)
    end
end
-- 心跳模块（rig 分组里的 actor_rig.Shake / 全局 MCFShake / 本模块引用）
local function BeatModule()
    if type(_G) == "table" and type(_G.MCFShake) == "table" then return _G.MCFShake end
    if type(MCFModules) == "table" then
        local rig = MCFModules.actor_rig
        if type(rig) == "table" and type(rig.Shake) == "table" then return rig.Shake end
    end
    if type(Bar.Shake) == "table" then return Bar.Shake end
    return nil
end
local function CopyColour(entry, fallback)
    if type(entry) ~= "table" then return fallback end
    return {
        Num(entry[1], 255, 0, 255), Num(entry[2], 255, 0, 255),
        Num(entry[3], 255, 0, 255), Num(entry[4], 255, 0, 255),
    }
end
function Bar.ApplySettings(cfg)
    local s = {}
    for k, v in pairs(DEFAULTS) do s[k] = v end
    if type(cfg) == "table" then
        s.enabled = (cfg.enabled ~= false)
        s.localTeamOnly = (cfg.localTeamOnly == true)
        s.hideFull = (cfg.hideFull == true)
        s.hideMasked = (cfg.hideMasked ~= false)
        s.ownOnly = (cfg.ownOnly == true)
        s.width = Num(cfg.width, s.width, 4, 4096)
        s.height = Num(cfg.height, s.height, 1, 1024)
        s.offsetY = Num(cfg.offsetY, s.offsetY, -4096, 4096)
        s.z = Num(cfg.z, s.z, -100000, 100000)
        if type(cfg.prefix) == "string" and cfg.prefix ~= "" then s.prefix = cfg.prefix end
        if type(cfg.trackSuffix) == "string" then s.trackSuffix = cfg.trackSuffix end
        if type(cfg.fillSuffix) == "string" then s.fillSuffix = cfg.fillSuffix end
        s.showName = (cfg.showName ~= false)
        if type(cfg.nameSuffix) == "string" and cfg.nameSuffix ~= "" then s.nameSuffix = cfg.nameSuffix end
        if type(cfg.nameStyle) == "string" and cfg.nameStyle ~= "" then s.nameStyle = cfg.nameStyle end
        s.nameGap = Num(cfg.nameGap, s.nameGap, -4096, 4096)
        s.nameZOffset = Num(cfg.nameZOffset, s.nameZOffset, -100000, 100000)
        if type(cfg.sprite) == "string" and cfg.sprite ~= "" then s.sprite = cfg.sprite end
        s.trackColour = CopyColour(cfg.trackColour, s.trackColour)
        if type(cfg.colours) == "table" then
            s.colours = {
                ownTeam = CopyColour(cfg.colours.ownTeam, s.colours.ownTeam),
                allyTeam = CopyColour(cfg.colours.allyTeam, s.colours.allyTeam),
                enemyTeam = CopyColour(cfg.colours.enemyTeam, s.colours.enemyTeam),
            }
        end
    end
    Bar.Clear()
    Bar.settings = s
    return s
end
-- 工具
-- 控件坐标系是全局状态，进出必须还原（和 _MCF_items 里的 WithControlFrame 同理）
local function WithWorldFrame(fn)
    if type(fn) ~= "function" then return end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, (FRAME_WORLD ~= nil) and FRAME_WORLD or 1)
    end
    local ok, err = MCF_Invoke(fn)
    if not ok then SubLogFile("world frame call failed: " .. tostring(err)) end
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
end
-- 名称文字走屏幕层：世界层文本即使 z 再大也会被方块 sprite 盖住，屏幕层不受方块深度影响
local function WithScreenFrame(fn)
    if type(fn) ~= "function" then return end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, (FRAME_SCREEN ~= nil) and FRAME_SCREEN or 0)
    end
    local ok, err = MCF_Invoke(fn)
    if not ok then SubLogFile("screen frame call failed: " .. tostring(err)) end
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
end
-- 把 {r,g,b,a} 变成引擎要的颜色对象。
local warnedColour = false
local function MakeColour(entry)
    if type(entry) ~= "table" then entry = {} end
    local r = entry[1] or 255
    local g = entry[2] or 255
    local b = entry[3] or 255
    local a = entry[4] or 255
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
        if not warnedColour then
            warnedColour = true
            SubLog("Colour() failed, falling back to plain table")
        end
    elseif not warnedColour then
        warnedColour = true
        SubLog("Colour is not a function here; using plain {r,g,b,a} table")
    end
    return { r, g, b, a }
end
-- 控件名：前缀 + 稳定编号 + 后缀
function Bar.Name(id, suffix)
    return Bar.settings.prefix .. tostring(id) .. suffix
end
-- 纵轴正方向：-1 表示 y 向下为下、向上为负，1 表示 y 向上为正
local function UpSign()
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local ok, v = MCF_Invoke(MCFActors.UpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return -1
end
-- 血条左上角的世界坐标（水平居中于人物，向上偏移）
local function BarPoint(actor, width, offsetY, z)
    local x = tonumber(actor.x) or 0
    local y = tonumber(actor.y) or 0
    return x - width * 0.5, y + UpSign() * offsetY, z
end
-- 名称文本底边中点的世界坐标（与血条同一纵轴和抬升）
local function NamePoint(actor, offsetY, z)
    local x = tonumber(actor.x) or 0
    local y = tonumber(actor.y) or 0
    return x, y + UpSign() * offsetY, z
end
-- 名称文本底边中点的屏幕坐标：世界坐标经 WorldToScreen 投影，每显示帧重算跟随镜头
local function NameScreen(actor, offsetY, z)
    local wx, wy = NamePoint(actor, offsetY, z)
    if type(WorldToScreen) ~= "function" then return nil, nil, z end
    local ok, pt = MCF_Invoke(WorldToScreen, { x = wx, y = wy, z = 0 })
    if not ok or type(pt) ~= "table" then return nil, nil, z end
    local sx, sy = tonumber(pt.x), tonumber(pt.y)
    if sx == nil or sy == nil then return nil, nil, z end
    return sx, sy, z
end
-- 屏幕坐标文本锚点：底边居中，缺常量时退回引擎枚举值 4
local function NameAnchor()
    if ANCHOR_BOTTOM_CENTER ~= nil then return ANCHOR_BOTTOM_CENTER end
    return 4
end
-- 按人物与本机的关系选颜色（自己 / 友军 / 敌军）
-- target = NormalizeTarget 归一化后的对象（一定有 teamId，通常有 playerId）
-- ★ 敌我判定必须走 Grid.Mode.Hostile（唯一入口），不能只看引擎队伍：
-- 饥饿游戏是"各自为战"，引擎里 8 个人可能同属一边（teamId % MAX_SIDES 相同），
-- 只看引擎队伍会把他们全判成友军 —— 血条就是绿色的。模式层按阵营号判定，
-- 饥饿游戏里每个参战者各自一个阵营，所以必然是红色的敌军。
local function ColourEntry(target, localTeam, selfPid)
    local colours = Bar.settings.colours or {}
-- 怪物 / 动物：直接由收集阶段给定配色键（enemyTeam = 敌对红，allyTeam = 中立绿）
    local key = type(target) == "table" and target.colourKey or nil
    if type(key) == "string" and colours[key] ~= nil then return colours[key] end
    local teamId = tonumber(target and target.teamId) or 0
    local lt = tonumber(localTeam) or 0
    local targetPid = tonumber(target and target.playerId)
    -- 自己：永远用本队颜色
    if selfPid ~= nil and targetPid ~= nil and targetPid == selfPid then
        return colours.ownTeam
    end
    -- 模式层优先（饥饿游戏 = 全员敌对；其余模式退回引擎同一边口径）
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Hostile) == "function" then
        local ok, hostile = MCF_Invoke(Grid.Mode.Hostile, selfPid, localTeam, targetPid, teamId)
        if ok and type(hostile) == "boolean" then
            if hostile then return colours.enemyTeam end
            return colours.allyTeam
        end
    end
    -- 兜底：引擎口径（同侧不同队算友军）
    if lt > 0 and teamId == lt then return colours.ownTeam end
    local sides = tonumber(MAX_SIDES) or 100
    if lt > 0 and teamId > 0 and sides > 1
        and (teamId % sides) == (lt % sides) then
        return colours.allyTeam
    end
    return colours.enemyTeam
end
-- 单个血条
local function ControlExistsSafe(parent, name)
    if type(ControlExists) ~= "function" then return nil end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return nil end
    return exists == true
end
local function OwnerClientOf(target)
    if type(target) ~= "table" or target.mob ~= nil or target.isTestDummy == true then return nil end
    local pid = tonumber(target.playerId)
    if pid == nil or pid < 1 then return nil end
    local rec = nil
    if type(P.RawRecord) == "function" then
        local ok, got = MCF_Invoke(P.RawRecord, pid)
        if ok and type(got) == "table" then rec = got end
    end
    if rec ~= nil and rec.isTestDummy == true then return nil end
    local owner = nil
    if rec ~= nil then owner = tonumber(rec.owner) end
-- 旧记录缺少 owner 时按 playerId = clientIndex * 10000 + actorId 反推
    if owner == nil then owner = math.floor(pid / 10000) end
    if owner == nil or owner < 0 or owner ~= math.floor(owner) then return nil end
    return math.floor(owner)
end
-- 查询槽位对应的稳定 ClientId；解析失败返回 nil
function Bar.ResolveClientId(owner)
    local M = P.ClientMap
    if type(M) ~= "table" or type(M.Resolve) ~= "function" then return nil end
    local ok, cid = MCF_Invoke(M.Resolve, owner)
    if not ok then return nil end
    cid = tonumber(cid)
    if cid == nil or cid <= 0 or cid ~= math.floor(cid) then return nil end
    return math.floor(cid)
end
-- 名称接口缺失时的槽位占位文本
local function FallbackLabel(owner)
    return "P" .. tostring((tonumber(owner) or 0) + 1)
end
-- 清空名称控件文本，避免残留旧名字
local function ClearNameText(controlName)
    if controlName == nil or type(SetControlText) ~= "function" then return false end
    local applied = false
    WithScreenFrame(function()
        local ok = MCF_Invoke(SetControlText, "", controlName, "")
        if ok then applied = true end
    end)
    return applied
end
-- 写入槽位占位文本（仅在名称接口缺失时使用）
local function SetNameFallback(controlName, owner)
    if controlName == nil or type(SetControlText) ~= "function" then return false end
    local applied = false
    WithScreenFrame(function()
        local ok = MCF_Invoke(SetControlText, "", controlName, FallbackLabel(owner))
        if ok then applied = true end
    end)
    return applied
end
-- 调用文档接口把文本控件内容设为指定客户端名称
local function SetNameClient(controlName, clientId)
    if controlName == nil or type(SetControlTextToClientName) ~= "function" then return false end
    if type(clientId) ~= "number" or clientId <= 0 or clientId ~= math.floor(clientId) then return false end
    local applied = false
    WithScreenFrame(function()
        local ok = MCF_Invoke(SetControlTextToClientName, "", controlName, clientId)
        if ok then applied = true end
    end)
    return applied
end
-- 创建屏幕坐标名称文本控件；名称接口可用时立即写入客户端名称
local function CreateNameControl(id, x, y, z, style, owner, clientId)
    if type(AddTextControl) ~= "function" then
        return nil, false
    end
    local name = Bar.Name(id, Bar.settings.nameSuffix)
    local initial = ""
    if type(SetControlTextToClientName) ~= "function" then
        initial = FallbackLabel(owner)
    end
    local created = false
    WithScreenFrame(function()
-- 同名残留先删，避免重复创建静默失败
        if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", name) end
        MCF_Invoke(AddTextControl, "", name, initial, NameAnchor(),
            { x = x, y = y, z = z }, false, style)
        if ControlExistsSafe("", name) == true then created = true end
    end)
    if not created then return nil, false end
    if clientId ~= nil and SetNameClient(name, clientId) then
        return name, true
    end
    return name, false
end
local function DeleteBar(id)
    local cache = Bar.cache[id]
    if cache == nil then return end
    Bar.cache[id] = nil
    Bar.motion[id] = nil
    if type(DeleteControl) ~= "function" then return end
    WithWorldFrame(function()
        MCF_Invoke(DeleteControl, "", cache.track)
        MCF_Invoke(DeleteControl, "", cache.fill)
    end)
    if cache.name ~= nil then
        WithScreenFrame(function()
            MCF_Invoke(DeleteControl, "", cache.name)
        end)
    end
end
local function DrawBar(target, id, hp, hpMax, visible, localTeam, lift, selfPid)
    local s = Bar.settings
    if type(AddSpriteControl) ~= "function" then return end
    local width, height = s.width, s.height
    local maximum = tonumber(hpMax) or 0
    local current = tonumber(hp) or 0
    local fraction = 0
    if maximum > 0 then fraction = current / maximum end
    if fraction < 0 then fraction = 0 elseif fraction > 1 then fraction = 1 end
    if s.hideFull == true and fraction >= 1 then visible = false end
-- 怪物 / 动物可以带自己的抬升高度（target.liftY），否则用玩家那套 offsetY
    local liftBase = tonumber(target and target.liftY) or s.offsetY
    local barOffset = liftBase + (tonumber(lift) or 0)
    local x, y, z = BarPoint(target, width, barOffset, s.z)
    local nameOwner = nil
    if s.showName ~= false and target ~= nil and target.mob == nil then
        nameOwner = OwnerClientOf(target)
    end
    local nameClient = nil
    if nameOwner ~= nil then
        nameClient = Bar.ResolveClientId(nameOwner)
    end
    local nameFallback = (nameOwner ~= nil and nameClient == nil
        and type(SetControlTextToClientName) ~= "function")
    local nameReady = (nameOwner ~= nil) and (nameClient ~= nil or nameFallback)
    local nameX, nameY, nameZ = nil, nil, nil
    if nameReady then
        nameX, nameY, nameZ = NameScreen(target, barOffset + s.nameGap, s.nameZOffset)
        if nameX == nil then nameReady = false end
    end
    local cache = Bar.cache[id]
    localTeam = tonumber(localTeam) or 0
    if cache == nil then
        if not visible then return end
        local track = Bar.Name(id, s.trackSuffix)
        local fill = Bar.Name(id, s.fillSuffix)
        local created = false
        WithWorldFrame(function()
-- 同名残留先删（上一局 / 控件被顶掉后重建）
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", track)
                MCF_Invoke(DeleteControl, "", fill)
            end
            local okT = MCF_Invoke(AddSpriteControl, "", track, s.sprite,
                (ANCHOR_TOP_LEFT or 0),
                { x = width, y = height, z = 0 }, { x = x, y = y, z = z }, true)
            if not okT then return end
-- 填充后建立，所以绘制在轨道之上
            local okF = MCF_Invoke(AddSpriteControl, "", fill, s.sprite,
                (ANCHOR_TOP_LEFT or 0),
                { x = width * fraction, y = height, z = 0 },
                { x = x, y = y, z = z }, true)
            if not okF then
                MCF_Invoke(DeleteControl, "", track)
                return
            end
            local trackCol = MakeColour(s.trackColour)
            if trackCol ~= nil and type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", track, trackCol)
            end
            local fillCol = MakeColour(ColourEntry(target, localTeam, selfPid))
            if fillCol ~= nil and type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", fill, fillCol)
            end
-- 建立后立刻按本帧可见状态显隐，不依赖引擎默认值
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, "", track, visible)
                MCF_Invoke(ShowControl, "", fill, visible)
            end
            created = true
        end)
        if not created then return end
        local nameControl, nameApplied = nil, false
        if nameReady then
            nameControl, nameApplied = CreateNameControl(id, nameX, nameY, nameZ,
                s.nameStyle, nameOwner, nameClient)
            if nameControl ~= nil and type(ShowControl) == "function" then
                WithScreenFrame(function()
                    MCF_Invoke(ShowControl, "", nameControl, true)
                end)
            end
        end
        Bar.cache[id] = {
            track = track, fill = fill,
            name = nameControl,
            nameOwner = (nameControl ~= nil) and nameOwner or nil,
            nameClient = (nameApplied and nameClient or nil),
            nameFallback = (nameFallback == true and nameControl ~= nil),
            nameShown = (nameControl ~= nil),
            nameX = nameX, nameY = nameY, nameZ = nameZ,
            x = x, y = y, z = z, width = width, height = height,
            fraction = fraction, visible = visible,
            teamId = tonumber(target.teamId) or 0, localTeam = localTeam,
-- 记录 playerId：饥饿游戏里 8 个人可能同属一个引擎队伍，
-- 只比 teamId 会让"同一队伍、不同阵营"的颜色永远不刷新。
            targetPid = tonumber(target.playerId),
        }
        Bar.built = Bar.built + 1
        return
    end
-- 可见状态变化
    if cache.visible ~= visible then
        WithWorldFrame(function()
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, "", cache.track, visible)
                MCF_Invoke(ShowControl, "", cache.fill, visible)
            end
        end)
        if cache.name ~= nil then
            WithScreenFrame(function()
                if type(ShowControl) == "function" then
                    MCF_Invoke(ShowControl, "", cache.name, visible)
                end
            end)
            cache.nameShown = (visible == true)
        end
        cache.visible = visible
    end
    if not visible then return end
-- 位置 / 尺寸变化
    if cache.x ~= x or cache.y ~= y or cache.z ~= z
        or cache.width ~= width or cache.height ~= height then
        WithWorldFrame(function()
            local pos = { x = x, y = y, z = z }
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", cache.track, pos)
                MCF_Invoke(SetControlAbsolutePos, "", cache.fill, pos)
            end
            if (cache.width ~= width or cache.height ~= height)
                and type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", cache.track, { x = width, y = height, z = 0 })
                cache.fraction = -1  -- 强制下面按新宽度重设填充
            end
        end)
        cache.x, cache.y, cache.z = x, y, z
        cache.width, cache.height = width, height
    end
-- 名称控件：首次缺失时补建，位置变化时跟随血条移动，ClientId 变化时重设名称
    if nameReady then
        if cache.name == nil then
            local nameControl, nameApplied = CreateNameControl(id, nameX, nameY, nameZ,
                s.nameStyle, nameOwner, nameClient)
            if nameControl ~= nil then
                cache.name = nameControl
                cache.nameOwner = nameOwner
                cache.nameClient = (nameApplied and nameClient or nil)
                cache.nameFallback = (nameFallback == true)
                cache.nameX, cache.nameY, cache.nameZ = nameX, nameY, nameZ
                cache.nameShown = true
                if type(ShowControl) == "function" then
                    WithScreenFrame(function()
                        MCF_Invoke(ShowControl, "", nameControl, visible)
                    end)
                end
            end
        end
        if cache.name ~= nil then
            if cache.nameShown ~= true and type(ShowControl) == "function" then
                WithScreenFrame(function()
                    MCF_Invoke(ShowControl, "", cache.name, true)
                end)
                cache.nameShown = true
            end
            if cache.nameX ~= nameX or cache.nameY ~= nameY or cache.nameZ ~= nameZ then
                WithScreenFrame(function()
                    if type(SetControlAbsolutePos) == "function" then
                        MCF_Invoke(SetControlAbsolutePos, "", cache.name,
                            { x = nameX, y = nameY, z = nameZ })
                    end
                end)
                cache.nameX, cache.nameY, cache.nameZ = nameX, nameY, nameZ
            end
            if nameClient ~= nil then
                if cache.nameClient ~= nameClient or cache.nameOwner ~= nameOwner then
                    if SetNameClient(cache.name, nameClient) then
                        cache.nameClient = nameClient
                        cache.nameOwner = nameOwner
                        cache.nameFallback = false
                    else
                        if cache.nameClient ~= nil or cache.nameFallback == true then
                            ClearNameText(cache.name)
                        end
                        cache.nameClient = nil
                        cache.nameFallback = false
                        cache.nameOwner = nameOwner
                    end
                end
            elseif nameFallback then
                if cache.nameFallback ~= true or cache.nameOwner ~= nameOwner then
                    SetNameFallback(cache.name, nameOwner)
                    cache.nameFallback = true
                    cache.nameClient = nil
                    cache.nameOwner = nameOwner
                end
            end
        end
    elseif cache.name ~= nil then
        if cache.nameClient ~= nil or cache.nameFallback == true then
            ClearNameText(cache.name)
        end
        cache.nameClient = nil
        cache.nameFallback = false
        cache.nameOwner = nil
        if cache.nameShown ~= false and type(ShowControl) == "function" then
            WithScreenFrame(function()
                MCF_Invoke(ShowControl, "", cache.name, false)
            end)
            cache.nameShown = false
        end
    end
-- 血量比例变化：缩放填充宽度
    if cache.fraction ~= fraction then
        WithWorldFrame(function()
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", cache.fill,
                    { x = width * fraction, y = height, z = 0 })
            end
        end)
        cache.fraction = fraction
    end
-- 队伍变化（换边 / 换局 / 换阵营）：重设填充颜色
-- target.playerId 也要参与比较：饥饿游戏里 8 个人可能同队但不同阵营，
-- 只看 teamId 会漏掉"同一队伍、阵营变了"的情况。
    local teamId = tonumber(target.teamId) or 0
    local targetPid = tonumber(target.playerId)
    if cache.teamId ~= teamId or cache.localTeam ~= localTeam
        or cache.targetPid ~= targetPid then
        cache.teamId = teamId
        cache.localTeam = localTeam
        cache.targetPid = targetPid
        local fillCol = MakeColour(ColourEntry(target, localTeam, selfPid))
        if fillCol ~= nil and type(SetControlColour) == "function" then
            WithWorldFrame(function()
                MCF_Invoke(SetControlColour, "", cache.fill, fillCol)
            end)
        end
        cache.teamId, cache.localTeam = teamId, localTeam
    end
end
-- 数据源：本机人物 + 远端 ghost
-- 取一个人物的血量（读共享 data，各端一致）
local function HealthOf(actor)
    local V = P.Vitals
    if V == nil or type(V.Get) ~= "function" then return 0, 0 end
    local ok, v = MCF_Invoke(V.Get, actor)
    if not ok or type(v) ~= "table" then return 0, 0 end
    return tonumber(v.hp) or 0, tonumber(v.hpMax) or 0
end
-- 空间遮罩判定：这个坐标（世界单位）是不是被"密闭空间假遮罩"盖住了
-- 读的是框架侧 Blocks.Mask 快照（纯本端表现层）：本机所在的空间被
-- MaskLetInsideSee 豁免，所以"我自己在屋里"时血条照常显示，只有
-- 被挡在外面的那些人（别的端的人物 / 假人）血条才会藏起来。
-- 返回 true = 被遮住。
local function MaskedAt(x, y)
    if type(Blocks) ~= "table" or type(Blocks.Mask) ~= "table" then return false end
    local Mask = Blocks.Mask
    if type(Mask.Resolve) ~= "function" then return false end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    local gg = Grid.Grid
    if type(gg.CellFromWorld) ~= "function" then return false end
    local px = tonumber(x)
    local py = tonumber(y)
    if px == nil or py == nil then return false end
-- 探三个点：脚底格 + 身体中段（脚正好踩在地面/墙上时脚底格可能落在实心格上）。
-- "身体中段"按 UpSign 的方向走：UpSign = -1 的地图（y 向下为正）要减，不然会探到
-- 脚底下那一格 —— 万一那格属于隔壁密室，站在上方的正常玩家会被误判成被遮。
    local cell = tonumber(gg.cellSize) or 128
    local sup = 1
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local okU, upSign = MCF_Invoke(MCFActors.UpSign)
        if okU and (upSign == 1 or upSign == -1) then sup = upSign end
    end
    local probes = { py, py + sup * cell * 0.5 }
    for i = 1, #probes do
        local okC, col, row = MCF_Invoke(gg.CellFromWorld, px, probes[i])
        if okC and col ~= nil and row ~= nil then
            local okR, typeId = MCF_Invoke(Mask.Resolve, col, row)
            if okR and typeId ~= nil then return true end
        end
    end
    return false
end
-- 收集要画血条的对象：{ { key=稳定编号, actor=..., } }
local function CollectTargets(selfPid, localTeam, ownOnly)
    local out = {}
-- ① 本机人物（含测试假人）
    if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
        local okL, list = MCF_Invoke(MCFActors.List)
        if okL and type(list) == "table" then
            for i = 1, #list do
                local snap = list[i]
                if type(snap) == "table" and snap.id ~= nil then
                    out[#out + 1] = { key = snap.id, id = snap.id }
                end
            end
        end
    end
-- ② 远端 ghost（别的端的人物）：ghost 上有真实 actor 对象与 playerId
    if P.Remote ~= nil and type(P.Remote.Targets) == "function" then
        local okR, remotes = MCF_Invoke(P.Remote.Targets)
        if okR and type(remotes) == "table" then
            for i = 1, #remotes do
                local r = remotes[i]
                if type(r) == "table" and r.playerId ~= nil then
                    out[#out + 1] = { key = "p" .. tostring(r.playerId), remote = r }
                end
            end
        end
    end
    return out
end
--  ③ 怪物 / 动物：与玩家同一套血条（用户需求 2026-12-08）
--  数据来自 MCFMob.ListAlive()（共享记录：id / def / hp / x / y），
--  hp 上限取 def.hp（MCFMob.Health 统一算，护甲减伤不影响上限）。
local function CollectMobs(out, cx, cy, range)
    if type(MCFMob) ~= "table" or type(MCFMob.ListAlive) ~= "function" then return end
    local ok, list = MCF_Invoke(MCFMob.ListAlive)
    if not ok or type(list) ~= "table" then return end
    local myDim = 0 -- 本机视图维度
    if type(MCFMob.ViewDim) == "function" then
        local okD, v = MCF_Invoke(MCFMob.ViewDim)
        if okD and tonumber(v) ~= nil then myDim = math.floor(tonumber(v)) end
    end
    local r2 = nil
    if cx ~= nil and cy ~= nil and tonumber(range) ~= nil then
        local r = tonumber(range) * 128
        r2 = r * r
    end
    for i = 1, #list do
        local rec = list[i]
        local sameDim = true -- 与视图维度是否一致
        if type(rec) == "table" and type(MCFMob.DimOf) == "function" then
            local okDim, d = MCF_Invoke(MCFMob.DimOf, rec)
            sameDim = okDim and math.floor(tonumber(d) or 0) == myDim
        end
        if type(rec) == "table" and rec.id ~= nil and sameDim then
-- 远处的怪不建控件（每只 2 个 sprite 控件，全图怪都建会拖帧）
            local keep = true
            if r2 ~= nil then
                local dx = (tonumber(rec.x) or 0) - cx
                local dy = (tonumber(rec.y) or 0) - cy
                keep = (dx * dx + dy * dy) <= r2
            end
            if keep then
                out[#out + 1] = { key = "mob_" .. tostring(rec.id), mob = rec }
            end
        end
    end
end
-- ghost 快照 → 统一字段（x/y/teamId/playerId）
local function NormalizeTarget(t)
    if type(t) ~= "table" then return nil end
-- 怪物 / 动物：hp / hpMax / 是否敌对 全由 MCFMob.Health 给，位置取共享记录
    if t.mob ~= nil then
        local rec = t.mob
        local hp, hpMax, hostile = 0, 0, true
        local liftY = 268
        if type(MCFMob.Health) == "function" then
            local ok, h, m, host = MCF_Invoke(MCFMob.Health, rec)
            if ok then
                hp = tonumber(h) or 0
                hpMax = tonumber(m) or 0
                if host ~= nil then hostile = host == true end
            end
        end
        if type(MCFMob.BarLift) == "function" then
            local okL, v = MCF_Invoke(MCFMob.BarLift, rec)
            if okL and tonumber(v) ~= nil then liftY = tonumber(v) end
        end
        return {
            key = t.key, mob = rec,
            x = tonumber(rec.x) or 0, y = tonumber(rec.y) or 0,
            teamId = 0, hp = hp, hpMax = hpMax, liftY = liftY,
            colourKey = hostile and "enemyTeam" or "allyTeam",
        }
    end
    if t.remote ~= nil then
        local r = t.remote
        local pid = tonumber(r.playerId)
        local teamId, isDummy = 0, false
        if type(MCFPlayers.RawRecord) == "function" then
            local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
            if ok and type(rec) == "table" then
                teamId = tonumber(rec.teamId) or 0
                isDummy = (rec.isTestDummy == true)
            end
        end
        return {
            key = t.key, x = tonumber(r.x) or 0, y = tonumber(r.y) or 0,
            teamId = teamId, playerId = pid, isTestDummy = isDummy,
        }
    end
-- 本机人物：从 State 里拿真对象（List 返回的是快照，没有 teamId/vitals）
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.Get) == "function" then
        local ok, a = MCF_Invoke(MCFActors.Get, t.id)
        if ok then actor = a end
    end
    if type(actor) ~= "table" then return nil end
    return {
        key = t.key, actor = actor,
        x = tonumber(actor.x) or 0, y = tonumber(actor.y) or 0,
        teamId = tonumber(actor.teamId) or 0,
        playerId = tonumber(actor.playerId),
        isTestDummy = (actor.isTestDummy == true),
    }
end
-- 坐标差值（nil 安全，用于物理帧快照比较）
local function DiffAbs(a, b)
    local na = tonumber(a) or 0
    local nb = tonumber(b) or 0
    return math.abs(na - nb)
end
-- 按当前设置收集目标并计算血量 / 可见性快照（只在物理帧调用）
local function BuildSnapshot(s, controlled, selfPid, localTeam)
    local list = {}
    local map = {}
    local rawList = CollectTargets(selfPid, localTeam, s.ownOnly)
    if s.mobBars ~= false then
        local cx, cy = nil, nil
        if controlled ~= nil then
            cx, cy = tonumber(controlled.x), tonumber(controlled.y)
        end
        CollectMobs(rawList, cx, cy, s.mobBarRange)
    end
    for i = 1, #rawList do
        local t = NormalizeTarget(rawList[i])
        if t ~= nil then
            local skip = false
            if s.ownOnly == true then
                if selfPid == nil or t.playerId ~= selfPid then skip = true end
            end
            if not skip and s.localTeamOnly == true and localTeam > 0 and t.teamId ~= localTeam then
                skip = true
            end
            if not skip then
                local hp, hpMax = 0, 0
                if t.mob ~= nil then
                    hp, hpMax = tonumber(t.hp) or 0, tonumber(t.hpMax) or 0
                elseif t.actor ~= nil then
                    hp, hpMax = HealthOf(t.actor)
                elseif t.playerId ~= nil then
                    local V = P.Vitals
                    if V ~= nil and type(V.Get) == "function" then
                        local ok, v = MCF_Invoke(V.Get, t.playerId)
                        if ok and type(v) == "table" then
                            hp, hpMax = tonumber(v.hp) or 0, tonumber(v.hpMax) or 0
                        end
                    end
                end
                local visible = (hpMax > 0) and (hp > 0) and (t.actor == nil or t.actor.vitalsDown ~= true)
                if visible and s.hideMasked ~= false and MaskedAt(t.x, t.y) then
                    visible = false
                end
                local entry = {
                    key = t.key, target = t,
                    x = tonumber(t.x) or 0, y = tonumber(t.y) or 0,
                    hp = hp, hpMax = hpMax, visible = visible,
                }
                list[#list + 1] = entry
                map[t.key] = entry
            end
        end
    end
    return list, map
end
-- 物理帧入口：按 sampleInterval 采集位置与状态，只有发生变化才通知显示帧重绘
function Bar.OnPhysicsFrame(frame, controlledArg)
    local s = Bar.settings
    if s.enabled ~= true then
        if Bar.snapshot ~= nil or next(Bar.cache) ~= nil then Bar.Clear() end
        return false
    end
    local f = tonumber(frame)
    if f == nil then return false end
    local interval = math.floor(tonumber(Bar.sampleInterval) or 15)
    if interval < 1 then interval = 1 end
    if Bar.lastPhysFrame ~= nil and f >= Bar.lastPhysFrame and (f - Bar.lastPhysFrame) < interval then
        return false
    end
    Bar.lastPhysFrame = f
    local localTeam = 0
    if type(GetLocalTeamId) == "function" then
        local ok, v = MCF_Invoke(GetLocalTeamId)
        if ok then localTeam = tonumber(v) or 0 end
    end
    local controlled = controlledArg
    if controlled == nil and type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, a = MCF_Invoke(MCFActors.GetControlled)
        if ok then controlled = a end
    end
    local selfPid = (controlled ~= nil) and tonumber(controlled.playerId) or nil
    local clientMapChanged = false
    if type(P.ClientMap) == "table" and type(P.ClientMap.Refresh) == "function" then
        local okMap, wasChanged = MCF_Invoke(P.ClientMap.Refresh)
        local rev = tonumber(P.ClientMap.revision)
        if rev ~= nil then
            if Bar.clientMapRevision ~= rev then
                clientMapChanged = (Bar.clientMapRevision ~= nil)
                Bar.clientMapRevision = rev
            end
        elseif okMap and wasChanged == true then
            clientMapChanged = true
        end
    end
    local list, map = BuildSnapshot(s, controlled, selfPid, localTeam)
    local old = Bar.snapshotMap or {}
    local changed = (Bar.snapshot == nil) or clientMapChanged
    local k, entry, prev
    for k, entry in pairs(map) do
        prev = old[k]
        if prev == nil then
            changed = true
        else
            if DiffAbs(prev.x, entry.x) > 0.01 or DiffAbs(prev.y, entry.y) > 0.01 then changed = true end
            if prev.visible ~= entry.visible or prev.hp ~= entry.hp or prev.hpMax ~= entry.hpMax
                or prev.target.teamId ~= entry.target.teamId
                or prev.target.playerId ~= entry.target.playerId
                or prev.target.liftY ~= entry.target.liftY then
                changed = true
            end
        end
    end
    for k in pairs(old) do
        if map[k] == nil then
            changed = true
            Bar.motion[k] = nil
        end
    end
    Bar.snapshot = {
        frame = f, list = list, map = map,
        selfPid = selfPid, localTeam = localTeam, controlled = controlled,
    }
    Bar.snapshotMap = map
    if changed then Bar.needsRedraw = true end
    return changed
end
-- 设置物理帧跟踪间隔（1..250；画质档位 15/12/10/5）
function Bar.SetSampleInterval(n)
    local v = math.floor(Num(n, 15, 1, 250) + 0.5)
    if Bar.sampleInterval ~= v then
        Bar.sampleInterval = v
        Bar.lastPhysFrame = nil
    end
    return Bar.sampleInterval
end
-- 快照坐标 -> 显示坐标（仅玩家走平滑，怪物保持原坐标）
local function SmoothPosition(entry, timeDelta, physicsFrame)
    local x = tonumber(entry.x) or 0
    local y = tonumber(entry.y) or 0
    local t = entry.target
    if t.mob ~= nil then return x, y, 1 end
    return MotionPosition(t.key, x, y, timeDelta, physicsFrame)
end
-- 每显示帧入口（由 script.lua 的 OnUpdate 调用）
-- 只有物理帧快照发现位置 / 状态变化或平滑动画尚未完成时才重绘
function Bar.OnFrame(timeDelta, interpolationFactor, physicsFrame, displayTick)
    local s = Bar.settings
    if s.enabled ~= true then
        Bar.Clear()
        return
    end
    Bar.frames = Bar.frames + 1
    local snap = Bar.snapshot
    if snap == nil then return end
    local localTeam = tonumber(snap.localTeam) or 0
    local controlled = snap.controlled
    local selfPid = snap.selfPid
    local lift = 0
    if s.beatEnabled ~= false and controlled ~= nil then
        local SRB = BeatModule()
        if type(SRB) == "table" and type(SRB.WorldBeatStep) == "function" then
            local chp, chpMax = HealthOf(controlled)
            local cratio = 1
            if chpMax > 0 then cratio = chp / chpMax end
            local dt = DeltaSeconds(timeDelta, 1 / 60)
            local okL, vL = MCF_Invoke(SRB.WorldBeatStep, dt, cratio)
            if okL and type(vL) == "number" and vL == vL then lift = vL end
        end
    end
    local liftChanged = math.abs((tonumber(lift) or 0) - (tonumber(Bar.drawnLift) or 0)) > 0.001
    if Bar.needsRedraw ~= true and Bar.animating ~= true and not liftChanged then
        return
    end
    local seen = {}
    local list = snap.list or {}
    local animating = false
    for i = 1, #list do
        local entry = list[i]
        local t = entry.target
        local sx, sy, alpha = SmoothPosition(entry, timeDelta, physicsFrame)
        if alpha ~= nil and alpha < 1 then animating = true end
        if t.mob ~= nil then
            t.x, t.y = entry.x, entry.y
        else
            t.x, t.y = sx, sy
        end
        seen[t.key] = true
        DrawBar(t, t.key, entry.hp, entry.hpMax, entry.visible, localTeam, lift, selfPid)
    end
-- 已经消失的对象：删控件
    local stale = nil
    for id in pairs(Bar.cache) do
        if not seen[id] then
            stale = stale or {}
            stale[#stale + 1] = id
        end
    end
    if stale ~= nil then
        for i = 1, #stale do DeleteBar(stale[i]) end
    end
    for id in pairs(Bar.motion) do
        if not seen[id] then Bar.motion[id] = nil end
    end
    Bar.animating = animating
    Bar.needsRedraw = false
    Bar.drawnLift = tonumber(lift) or 0
end
-- 换局 / 关闭界面：清掉全部血条控件并重置物理帧快照
function Bar.Clear()
    local ids = {}
    for id in pairs(Bar.cache) do ids[#ids + 1] = id end
    for i = 1, #ids do DeleteBar(ids[i]) end
    Bar.cache = {}
    Bar.motion = {}
    Bar.snapshot = nil
    Bar.snapshotMap = {}
    Bar.needsRedraw = false
    Bar.animating = false
    Bar.drawnLift = 0
    Bar.lastPhysFrame = nil
    Bar.built = 0
    Bar.clientMapRevision = nil
end
-- 调试：当前血条数量
function Bar.Count()
    local n = 0
    for _ in pairs(Bar.cache) do n = n + 1 end
    return n
end
SubLog("world bar module loaded")
