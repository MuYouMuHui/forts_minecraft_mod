-- player/totemanim.lua —— 不死图腾触发动画（世界 + 屏幕两份）
-- 世界动画的进度写进共同 data（各端同帧推导，中途加入能续播）；
-- 屏幕动画纯本机，只在触发者自己的客户端播放。
-- ★ 共享记录只在物理帧（TA.Step）里增删，显示帧（TA.OnFrame）只读不改。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local TA = {}
P.TotemAnim = TA
local FRAME_SCREEN = 0
local FRAME_WORLD = 1
local ANCHOR_CC = ANCHOR_CENTER_CENTER or 8
local WORLD_PREFIX = "MCFP_TOTEM_W_"
local SCREEN_PREFIX = "MCFP_TOTEM_S_"
-- 本机控件登记：控件名 -> true（世界 / 屏幕各一张）
TA.liveWorld = TA.liveWorld or {}
TA.liveScreen = TA.liveScreen or {}
-- 屏幕动画记录（纯本机，不进 data）
TA.screen = TA.screen or {}
TA.screenSerial = TA.screenSerial or 0
local function Cfg()
    if type(MCFActors) ~= "table" or type(MCFActors.Settings) ~= "table" then return nil end
    local cfg = MCFActors.Settings.TotemAnim
    if type(cfg) ~= "table" then return nil end
    return cfg
end
local function Num(value, fallback, lo, hi)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 帧数 / 节拍 / 保持帧数（配置缺失时用内置值）
local function Timing()
    local cfg = Cfg()
    local count = math.max(1, math.floor(Num(cfg and cfg.last, 60, 1, 10000)))
    local step = math.max(1, math.floor(Num(cfg and cfg.frameStep, 1, 1, 120)))
    local hold = math.max(0, math.floor(Num(cfg and cfg.holdFrames, 15, 0, 5000)))
    return count, step, hold
end
local function SpriteOf(index)
    local cfg = Cfg()
    local prefix = "MCF_FX_TOTEM_"
    if type(cfg) == "table" and type(cfg.spritePrefix) == "string" and cfg.spritePrefix ~= "" then
        prefix = cfg.spritePrefix
    end
    return string.format("%s%03d", prefix, math.floor(tonumber(index) or 0))
end
-- 控件坐标系是全局状态：进出都要还原
local function WithFrame(frame, fn)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, frame) end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then return nil end
    return unpack(results, 2)
end
local function MakeVec3(x, y, z)
    if type(Vec3) == "function" then
        local ok, value = pcall(Vec3, x, y, z)
        if ok and value ~= nil then return value end
    end
    return { x = x, y = y, z = z }
end
local function Exists(name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, "", name)
    return ok and exists == true
end
-- SetControlSprite 只有 (name, sprite)；SetControlSpriteByParent 是
-- (parent, name, sprite)——两个都试，父级优先
local function SetSprite(name, sprite)
    if type(name) ~= "string" or type(sprite) ~= "string" then return false end
    if type(SetControlSpriteByParent) == "function" then
        local ok, res = MCF_Invoke(SetControlSpriteByParent, "", name, sprite)
        if ok and res ~= false then return true end
    end
    if type(SetControlSprite) == "function" then
        local ok, res = MCF_Invoke(SetControlSprite, name, sprite)
        if ok and res ~= false then return true end
    end
    return false
end
local function KillControl(name)
    if type(name) ~= "string" then return false end
    if type(DeleteControl) ~= "function" then return false end
    if not Exists(name) then return false end
    MCF_Invoke(DeleteControl, "", name)
    return true
end
-- 屏幕尺寸：优先用 load.lua 的探针实测值（引擎单位下的真实分辨率）。
-- 屏幕动画必须靠它算屏幕中心：屏幕坐标系的原点在左上角，
-- 而 anchor = ANCHOR_CENTER_CENTER 时 pos 指的是控件**中心点**，
-- 直接给 (0,0) 就等于"中心在屏幕左上角"，图案只有右下四分之一露在画面里。
local function ScreenSize()
    if type(MCF_ScreenSize) == "function" then
        local okS, w, h = MCF_Invoke(MCF_ScreenSize)
        w = okS and tonumber(w) or nil
        h = okS and tonumber(h) or nil
        if w ~= nil and h ~= nil and w > 0 and h > 0 then return w, h end
    end
    return 1600, 900
end
-- 屏幕动画的中心锚点：offset 是相对屏幕中心的像素偏移，
-- 配置写 offsetX = 0 / offsetY = 0 时正好落在屏幕正中。
-- ★ 传回去的是**中心坐标**（anchor 是 ANCHOR_CENTER_CENTER），不要再减半个尺寸。
local function ScreenCentrePoint(offX, offY)
    local sw, sh = ScreenSize()
    return (sw * 0.5) + offX, (sh * 0.5) + offY
end
-- 世界"向上"符号：+1 = 世界 y 越大越靠上，-1 = 越大越靠下。
-- ★ 唯一真源是框架的 mcf_api_GetUpSign（_MCF/script/01_bootstrap.lua），
--   它用 WorldToScreen 探一次真实纵轴方向并缓存。
--   也不要从 MCFActors 上找同名接口 —— 那里根本没有挂过 UpSign，
--   取不到会静默回落到常量，看起来能跑、方向却是错的。
--   本项目实测 up = -1（世界 y 越大越靠下）。
TA.upSignCache = TA.upSignCache or nil
local function WorldUpSign()
-- 缓存一次：跨模组调用每帧都问太贵，纵轴方向整局不变
    if TA.upSignCache == 1 or TA.upSignCache == -1 then return TA.upSignCache end
    if type(MCF_CallScript) == "function" then
        local ok, v = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
            "mcf_api_GetUpSign", {}, nil)
        v = tonumber(v)
        if ok and (v == 1 or v == -1) then
            TA.upSignCache = v
            return v
        end
    end
    if type(__MCF_SCOPE.CallFramework) == "function" then
        local v = tonumber(__MCF_SCOPE.CallFramework("mcf_api_GetUpSign"))
        if v == 1 or v == -1 then
            TA.upSignCache = v
            return v
        end
    end
    return -1
end
-- 共享帧号：全端一致（sync/02_sync 的 N.Prune 每帧写入）
local function SharedFrame()
    if type(data) == "table" then
        local f = tonumber(data.mcfFrame)
        if f ~= nil then return math.floor(f) end
    end
    return 0
end
-- 世界动画记录存在 data 里（纯数据，可序列化）
local function EnsureShared()
    if type(data) ~= "table" then return nil end
    local s = data.mcfTotemAnims
    if type(s) ~= "table" then
        s = {}
        data.mcfTotemAnims = s
    end
    if type(s.world) ~= "table" then s.world = {} end
    if type(s.nextSerial) ~= "number" then s.nextSerial = 0 end
    return s
end
-- 由 startFrame 推导当前帧号；返回 nil = 这条动画已经播完
local function FrameIndexAt(startFrame, now, count, step, hold)
    local start = tonumber(startFrame)
    if start == nil then return nil end
    local elapsed = now - start
    if elapsed < 0 then return 1 end
    local index = math.floor(elapsed / step) + 1
    if index <= count then return index end
-- 播完最后一帧：再保持 hold 帧
    local over = (index - count) * step
    if over >= hold then return nil end
    return count
end
-- 触发一次世界动画（共享）：startFrame 取自共同帧号，各端推导出同一进度
function TA.PlayWorld(pid, x, y)
    local s = EnsureShared()
    if s == nil then return 0 end
    local cx, cy = tonumber(x), tonumber(y)
    if cx == nil or cy == nil then return 0 end
    local cfg = Cfg()
    local maxWorld = math.max(1, math.floor(Num(cfg and cfg.maxWorld, 8, 1, 64)))
-- 超出上限：淘汰最早的一条（startFrame 最小）
    while #s.world >= maxWorld do
        local oldest, oldestAt = nil, nil
        for i = 1, #s.world do
            local rec = s.world[i]
            local at = tonumber(rec and rec.startFrame) or 0
            if oldestAt == nil or at < oldestAt then oldest, oldestAt = i, at end
        end
        if oldest == nil then break end
        table.remove(s.world, oldest)
    end
    s.nextSerial = math.floor(Num(s.nextSerial, 0) + 1)
    s.world[#s.world + 1] = {
        serial = s.nextSerial,
        pid = math.floor(Num(pid, 0, 0, 16000000)),
        x = cx, y = cy,
        startFrame = SharedFrame(),
    }
    return s.nextSerial
end
-- 触发一次屏幕动画（纯本机）：只给触发者自己的客户端
function TA.PlayScreen(pid, x, y)
    local cx, cy = tonumber(x), tonumber(y)
    if cx == nil or cy == nil then return 0 end
    TA.screenSerial = math.floor(Num(TA.screenSerial, 0) + 1)
    TA.screen[#TA.screen + 1] = {
        serial = TA.screenSerial,
        pid = math.floor(Num(pid, 0, 0, 16000000)),
        startFrame = SharedFrame(),
    }
    return TA.screenSerial
end
-- 物理帧：只清掉播完的共享记录（不改别的字段）
function TA.Step(frame)
    local now = math.floor(tonumber(frame) or SharedFrame())
    local count, step, hold = Timing()
    local s = (type(data) == "table") and data.mcfTotemAnims or nil
    local list = (type(s) == "table") and s.world or nil
    if type(list) ~= "table" then return 0 end
    local removed = 0
    for i = #list, 1, -1 do
        local rec = list[i]
        if type(rec) ~= "table"
            or FrameIndexAt(rec.startFrame, now, count, step, hold) == nil then
            table.remove(list, i)
            removed = removed + 1
        end
    end
    return removed
end
-- 画一批控件：entries 是 { serial, x, y, startFrame } 或 { serial, startFrame }
-- screen = true 走屏幕坐标系（位置用配置偏移），否则走世界坐标系（位置用记录坐标）
-- 返回本次真正在画的控件名集合；建失败的控件不进集合，下一帧会重试
local function DrawBatch(entries, screen, live, now)
    local count, step, hold = Timing()
    local cfg = Cfg()
    local section = (type(cfg) == "table")
        and ((screen and cfg.screen) or cfg.world) or nil
    local size = Num(section and section.size, screen and 320 or 260, 8, 4000)
    local ox = Num(section and section.offsetX, screen and 0 or 0, -10000, 10000)
    local oy = Num(section and section.offsetY, screen and 0 or 40, -10000, 10000)
    local z = Num(section and section.z, -190, -100000, 100000)
    local alpha = Num(section and section.alpha, 1, 0, 1)
    local prefix = screen and SCREEN_PREFIX or WORLD_PREFIX
    local frameKind = screen and FRAME_SCREEN or FRAME_WORLD
    local alive = {}
    WithFrame(frameKind, function()
        for i = 1, #entries do
            local rec = entries[i]
            local index = FrameIndexAt(rec.startFrame, now, count, step, hold)
            if index ~= nil then
                local name = prefix .. tostring(rec.serial)
                local sprite = SpriteOf(index)
                if not Exists(name) then
                    local px, py
                    if screen then
-- 屏幕动画：offset 相对屏幕中心，pos 给的是控件中心（anchor = CENTER_CENTER）。
-- 老写法直接把 (offsetX, offsetY) 当中心点喂进去，屏幕坐标系原点在左上角，
-- 于是图案中心被摆在屏幕左上角，屏幕上只露出右下四分之一。
                        px, py = ScreenCentrePoint(ox, oy)
                    else
-- 世界动画：rec.x / rec.y 是人物**脚底**坐标（共享记录里的落点），
-- offsetY 按"离脚底再往上多少世界单位"理解，所以要乘上世界的"向上符号"。
-- 世界纵轴 +y 到底是向上还是向下由引擎决定（本项目实测 up = -1），
-- 直接写 y + offsetY 等于把图案往地面以下推 —— 表现就是图腾压在脚上 / 偏下。
                        local up = WorldUpSign()
                        px = (tonumber(rec.x) or 0) + ox
                        py = (tonumber(rec.y) or 0) + up * oy
                    end
                    local made = MCF_Invoke(AddSpriteControl, "", name, sprite,
                        ANCHOR_CC, MakeVec3(size, size, 0), MakeVec3(px, py, z), not screen)
                    if made == true then
                        if alpha < 1 and type(SetControlAlpha) == "function" then
                            MCF_Invoke(SetControlAlpha, "", name, alpha)
                        end
-- 建成功才登记：建失败留到下一帧重试，不能被当成"已经在画"
                        alive[name] = true
                    end
                else
                    SetSprite(name, sprite)
                    alive[name] = true
                end
            end
        end
-- 本机控件回收：不在可见集合里的旧控件一并删掉（换局 / 记录被清时兜底）
        for name in pairs(live) do
            if alive[name] ~= true then KillControl(name) end
        end
    end)
    return alive
end
function TA.ClearScreenControls()
    if type(TA.liveScreen) ~= "table" then return false end
    local names = TA.liveScreen
    TA.liveScreen = {}
    WithFrame(FRAME_SCREEN, function()
        for name in pairs(names) do KillControl(name) end
    end)
    return true
end
function TA.ClearWorldControls()
    if type(TA.liveWorld) ~= "table" then return false end
    local names = TA.liveWorld
    TA.liveWorld = {}
    WithFrame(FRAME_WORLD, function()
        for name in pairs(names) do KillControl(name) end
    end)
    return true
end
-- 显示帧入口（players/05_skins 的 OnUpdate 调用）：只读共享数据、只改本机控件
function TA.OnFrame(timeDelta)
    local now = SharedFrame()
    local s = (type(data) == "table") and data.mcfTotemAnims or nil
    local list = (type(s) == "table") and s.world or nil
    if type(list) ~= "table" then list = {} end
    TA.liveWorld = DrawBatch(list, false, TA.liveWorld or {}, now)
    TA.liveScreen = DrawBatch(TA.screen, true, TA.liveScreen or {}, now)
end
-- 换局 / 回菜单：控件与屏幕记录全清（世界记录由 data 一并丢弃）
function TA.Reset()
    TA.ClearWorldControls()
    TA.ClearScreenControls()
    TA.screen = {}
    return true
end
