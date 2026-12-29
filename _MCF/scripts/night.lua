-- scripts/night.lua —— 黑夜机制（24 小时昼夜循环 + 物理光 + 月相 + 日月 + 天空盒）
-- 设计要点：
--   · 通常模式 24 小时制：每秒推进 3 游戏分钟（1 小时默认 HourFrames=500 帧）；
--     血月筑城模式阶段与时钟严格绑定：06:00-18:00 备战（15 游戏分/秒），18:00-06:00 黑夜（5 游戏分/秒）；
--     血月阶段的时间直接由共享阶段 phaseTotal/phaseLeft 推导，全端一致。
--   · 起床战争模式：昼夜冻结在 12:00 正午（不随时间流逝、不受调试偏移影响），天空固定白昼色，且不显示右上角时钟 HUD；
--   · 黑幕本体在 _MCF_world 方块模块（随视野分块与方块同帧渲染），本脚本只负责算透明度、
--     调试光亮区并输出 mcf_night_mask_state 给方块模块读取。
--   · 透明度随昼夜关键帧渐变，并按当天随机月相圆缺调整（满月更亮 / 新月最黑）。
--   · 天空盒、星星、太阳弧线、月亮圆缺、晨昏霞光全部走引擎特效层；右上角显示当前小时时钟。
MCFNight = MCFNight or {}
local N = MCFNight
-- 配置表（config/night.lua 里定义；缺失 / 缺项时用下面的内联兜底）
local C = {}
if type(Grid) == "table" and type(Grid.config) == "table" and type(Grid.config.Night) == "table" then
    C = Grid.config.Night
end
N.Config = C
-- 挂到 Grid 命名空间（input.lua 等按 Grid.Night 取模块）
if type(Grid) == "table" then Grid.Night = N end
-- 黑幕矩形控件名前缀（世界层控件名：MCF_NIGHT_MASK_1 ...；改名避开旧版残留控件）
local RECT_NAME = "MCF_NIGHT_MASK_"
-- 旧版本残留控件名：旧版世界天空 / 星星控件、旧版黑幕矩形
local LEGACY_RECT_PREFIX = "MCF_NIGHT_RECT_"
local LEGACY_SKY_NAME = "MCF_NIGHT_SKY"
local LEGACY_STAR_NAME = "MCF_NIGHT_STARS"
-- 默认兜底参数（配置缺项时使用）
local DEFAULTS = {
    HoursPerDay = 24,
    HourFrames = 500,
    StartHour = 8,
    Alpha = 205,
    LayerZ = -215,
    Sprite = "MCF_GRID_TEX",
    LightRadiusCells = 2,
    MaxLights = 8,
    MaxRects = 256,
    TileCells = 64,
    WorldMarginCells = 8,
    BloodSkyTop = 0.44,
    ToastSeconds = 2,
-- 矿洞：岩层深处透明度（白天 / 新月夜）、每档递增量、天光延伸格数
    CaveEnabled = true,
    CaveAlpha = 200,
    CaveNightAlpha = 240,
    CaveStep = 30,
    CaveLightCells = 5,
}
-- 调试光快捷键 id（与 keybinds.lua / input.lua / hotkeys.lua 对应）
N.ActionId = "night_light"
-- 调试光提示用的动态 HUD 控件名
local TOAST_NAME = "mcf_night_light"
local CLOCK_NAME = "mcf_night_clock"
-- 本局昼夜锚点（共同 data.mcfNightAnchor 的本机缓存）
N.anchor = nil
-- 调试时间偏移（小时）：共同 data.mcfNightDebugOffset 的本机缓存，Alt+C 广播后各端共用
N.debugHourOffset = 0
-- 每帧复用缓冲：调试光亮区世界矩形
local litBuf = {}
local litCount = 0
-- 旧版残留控件清理标记（每次脚本装载只扫一次；换局 ResetLocal 再扫一次）
local legacyCleaned = false
-- 读配置数值（缺项 / 非法值回落兜底）
local function Num(key, fallback)
    local v = tonumber(C[key])
    if v == nil then v = fallback end
    return v
end
-- 把小时偏移归一到 [0, HoursPerDay)，返回 偏移, 每天小时数
local function NormalizeShift(v)
    local hours = tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay)) or 24
    if hours <= 0 then hours = 24 end
    local x = tonumber(v) or 0
    x = x % hours
    if x < 0 then x = x + hours end
    return x, hours
end
-- 起床战争局冻结的正午时刻（小时）
local BEDWARS_FROZEN_HOUR = 12
-- 本局是不是起床战争模式（读共同 data.mcfMode，全端一致）
local function BedwarsFrozen()
    if type(data) == "table" and tostring(data.mcfMode) == "bedwars" then return true end
    return false
end
-- 当前模式是否按配置关闭夜晚黑幕（读 data.mcfMode，缺失再问模式层）
local function MaskDisabledForMode()
    local modes = (type(C) == "table") and C.MaskDisabledModes or nil
    if type(modes) ~= "table" then return false end
    if type(data) == "table" and data.mcfMode ~= nil and modes[tostring(data.mcfMode)] == true then
        return true
    end
    if type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local ok, cur = MCF_Invoke(Grid.Mode.Current)
        if ok and cur ~= nil and modes[tostring(cur)] == true then return true end
    end
    return false
end
-- 血月阶段检测：定义在文件后段，黑幕状态（MaskState）需要提前引用
local BloodmoonActive
-- 生成纯黑 RGBA 颜色对象（引擎 Colour 缺失时退回普通表）
local function MakeBlack(alphaByte)
    local a = math.floor(math.max(0, math.min(255, alphaByte + 0.5)))
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, 0, 0, 0, a)
        if ok and col ~= nil then return col end
    end
    return { r = 0, g = 0, b = 0, a = a }
end
-- 提示文案：key 走语言表 / dui.lua 宽串，fallback 是英文兜底
local function ToastText(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.Get) == "function" then
        local got = MCF_Language.Get(key)
        if type(got) == "string" and got ~= "" then return got end
    end
    return fallback
end
-- 弹一条调试光提示（失败静默，不影响按键）
local function Toast(key, fallback)
    if type(MCF_DuiToast) == "function" then
        local colour = nil
        if type(Colour) == "function" then
            local okC, value = MCF_Invoke(Colour, 255, 235, 150, 255)
            if okC then colour = value end
        end
        local seconds = Num("ToastSeconds", DEFAULTS.ToastSeconds)
        return MCF_DuiToast(key, TOAST_NAME, ToastText(key, fallback), seconds, colour) == true
    end
    return false
end
-- 右上角时钟 HUD：DynamicUI 常驻条，只在整点小时变化时改文本
local CLOCK_DURATION = 864000
local clockShown = false
local clockMinuteCache = nil
local function ClockColour()
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, 255, 255, 255, 255)
        if ok and col ~= nil then return col end
    end
    return nil
end
local function HideClock()
    if clockShown and type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, CLOCK_NAME)
    end
    clockShown = false
    clockMinuteCache = nil
end
local function UpdateClock(frame)
-- 起床战争局不显示时间：隐藏右上角时钟 HUD
    if BedwarsFrozen() then
        HideClock()
        return
    end
    if type(MCF_DynamicUI_Show) ~= "function" then return end
    local minute = N.ClockMinuteOfDay(frame)
    if minute == nil then
        HideClock()
        return
    end
    if clockMinuteCache == minute then return end
    local text = N.ClockText(frame)
    if clockShown and type(MCF_DynamicUI_Update) == "function" then
        local okU, code = MCF_Invoke(MCF_DynamicUI_Update, CLOCK_NAME, text)
        if okU and tonumber(code) == 1 then
            clockMinuteCache = minute
            return
        end
    end
    local okS, id = MCF_Invoke(MCF_DynamicUI_Show, "HUD", CLOCK_NAME, text, CLOCK_DURATION, ClockColour())
    if okS and (tonumber(id) or 0) > 0 then
        clockShown = true
    else
        clockShown = false
    end
    clockMinuteCache = minute
end
-- 24 小时关键帧兜底（配置缺失时使用）
local DEFAULT_KEYFRAMES = {
    { hour = 0, sky = { 6, 10, 32 }, darkness = 1.00 },
    { hour = 4, sky = { 6, 10, 32 }, darkness = 1.00 },
    { hour = 5, sky = { 44, 52, 104 }, darkness = 0.86 },
    { hour = 6, sky = { 255, 150, 90 }, darkness = 0.35 },
    { hour = 7, sky = { 120, 167, 255 }, darkness = 0.00 },
    { hour = 17, sky = { 120, 167, 255 }, darkness = 0.00 },
    { hour = 18, sky = { 255, 122, 62 }, darkness = 0.35 },
    { hour = 19, sky = { 88, 54, 98 }, darkness = 0.80 },
    { hour = 20, sky = { 6, 10, 32 }, darkness = 1.00 },
    { hour = 24, sky = { 6, 10, 32 }, darkness = 1.00 },
}
local function ClockKeyframes()
    if type(C.Keyframes) == "table" and #C.Keyframes >= 2 then return C.Keyframes end
    return DEFAULT_KEYFRAMES
end
local function ClockTriple(raw)
    if type(raw) == "table" then
        local r, g, b = tonumber(raw[1]), tonumber(raw[2]), tonumber(raw[3])
        if r ~= nil and g ~= nil and b ~= nil then return r, g, b end
    end
    return nil
end
-- 按小时（0-24）线性插值：返回黑夜程度 d 与肉眼可见天空色 r,g,b
local function SampleClock(hour)
    local keys = ClockKeyframes()
    local n = #keys
    local h = tonumber(hour) or 0
    if n < 2 then return 0, 120, 167, 255 end
    local ka, kb = keys[1], keys[n]
    local i
    for i = 1, n - 1 do
        local ha = tonumber(keys[i].hour) or 0
        local hb = tonumber(keys[i + 1].hour) or 24
        if h >= ha and h <= hb then
            ka, kb = keys[i], keys[i + 1]
            break
        end
    end
    local ha = tonumber(ka.hour) or 0
    local hb = tonumber(kb.hour) or 24
    local u = 0
    if hb > ha then
        u = (h - ha) / (hb - ha)
        if u < 0 then u = 0 elseif u > 1 then u = 1 end
    end
    local da = tonumber(ka.darkness) or 0
    local db = tonumber(kb.darkness) or 0
    local d = da + (db - da) * u
    if d < 0 then d = 0 elseif d > 1 then d = 1 end
    local ar, ag, ab = ClockTriple(ka.sky)
    local br, bg, bb = ClockTriple(kb.sky)
    if ar == nil then ar, ag, ab = 120, 167, 255 end
    if br == nil then br, bg, bb = ar, ag, ab end
    return d, ar + (br - ar) * u, ag + (bg - ag) * u, ab + (bb - ab) * u
end
-- 血月筑城阶段时钟：prep 06:00->18:00，night/bloodmoon 18:00->06:00；非血月局返回 nil
local function BloodmoonPhaseHour()
    if type(data) == "table" and data.mcfMode ~= nil and tostring(data.mcfMode) ~= "bloodmoon" then return nil end
    local B = (type(Grid) == "table") and Grid.Bloodmoon or nil
    if type(B) ~= "table" or type(B.Shared) ~= "function" then return nil end
    local okS, st = pcall(B.Shared, false)
    if not okS or type(st) ~= "table" then return nil end
    local phase = st.phase
    local total = tonumber(st.phaseTotal) or 0
    local left = tonumber(st.phaseLeft) or 0
    local prog = 0
    if total > 0 then
        prog = (total - left) / total
        if prog < 0 then prog = 0 elseif prog > 1 then prog = 1 end
    end
    if phase == "prep" then return 6 + prog * 12 end
    if phase == "night" or phase == "bloodmoon" then return (18 + prog * 12) % 24 end
    return 6
end
-- 当前帧在 24 小时制中的连续小时（0 <= h < HoursPerDay）；无锚点返回 nil
local function ClockHourFloat(frame)
    local hours = tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay))
    if hours == nil or hours <= 0 then hours = 24 end
    local hourFrames = tonumber(Num("HourFrames", DEFAULTS.HourFrames))
    if hourFrames == nil or hourFrames <= 0 then hourFrames = 500 end
-- 起床战争：时间冻结在 12:00 正午（不随帧推进，也不受调试偏移影响）
    if BedwarsFrozen() then return BEDWARS_FROZEN_HOUR end
-- 血月筑城：时钟完全由共享阶段驱动，不依赖自然锚点与调试偏移
    local bmH = BloodmoonPhaseHour()
    if bmH ~= nil then return bmH end
    local anchor = tonumber(N.anchor)
    local f = tonumber(frame)
    if anchor == nil or f == nil then return nil end
    local period = hours * hourFrames
    local t = (f - anchor) % period
    if t < 0 then t = t + period end
    local start = tonumber(Num("StartHour", DEFAULTS.StartHour)) or 0
    local shift = tonumber(N.debugHourOffset) or 0
    local h = (start + t / hourFrames + shift) % hours
    if h < 0 then h = h + hours end
    return h
end
-- 当前游戏日序号（以 06:00 换日：整夜月相不变；ignoreDebug=true 时不计调试时间偏移）
local function ClockDayIndex(frame, ignoreDebug)
    local hours = tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay))
    if hours == nil or hours <= 0 then hours = 24 end
    local hourFrames = tonumber(Num("HourFrames", DEFAULTS.HourFrames))
    if hourFrames == nil or hourFrames <= 0 then hourFrames = 500 end
    local anchor = tonumber(N.anchor)
    local f = tonumber(frame)
    if anchor == nil or f == nil then return nil end
    local period = hours * hourFrames
    local start = tonumber(Num("StartHour", DEFAULTS.StartHour)) or 0
    local shift = 0
    if ignoreDebug ~= true then shift = tonumber(N.debugHourOffset) or 0 end
    local days = (f - anchor) / period + (start + shift - 6) / hours
    return math.floor(days)
end
-- 当前整点小时（0-23）；无锚点返回 nil
function N.ClockHour(frame)
    local h = ClockHourFloat(frame)
    if h == nil then return nil end
    local hours = math.floor(tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay)) or 24)
    if hours < 1 then hours = 24 end
    return math.floor(h + 1e-6) % hours
end
-- 当前游戏分钟（0 .. HoursPerDay*60-1）；无锚点返回 nil
function N.ClockMinuteOfDay(frame)
    local h = ClockHourFloat(frame)
    if h == nil then return nil end
    local hours = math.floor(tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay)) or 24)
    if hours < 1 then hours = 24 end
    local total = hours * 60
    return math.floor(h * 60 + 1e-6) % total
end
-- 右上角时钟文本（HH:MM）；无锚点返回 nil
function N.ClockText(frame)
    local minute = N.ClockMinuteOfDay(frame)
    if minute == nil then return nil end
    local hh = math.floor(minute / 60)
    local mm = minute % 60
    return string.format("%02d:%02d", hh, mm)
end
-- 按当前帧算"黑夜程度"：0 = 完全白天，1 = 完全黑夜（24 小时关键帧线性插值）
function N.DarknessFor(frame)
    if BedwarsFrozen() then return 0 end
    local h = ClockHourFloat(frame)
    if h == nil then return 0 end
    local d = SampleClock(h)
    if d < 0 then return 0 end
    if d > 1 then return 1 end
    return d
end
-- 当天月相：0 新月 .. 4 满月 .. 7 残月；返回 phase, illumination(0-1)
-- 同一天全端按共同锚点 + 游戏日序号确定性哈希出同一相位，每天随机变化
function N.MoonPhaseFor(frame)
    local day = ClockDayIndex(frame, true) or 0
    local anchor = math.floor(tonumber(N.anchor) or 0)
    local d = day % 100003
    if d < 0 then d = d + 100003 end
    local seed = anchor % 100003
    if seed < 0 then seed = seed + 100003 end
-- 两级整数混合（先取模到 100003，乘法全程在 2^53 精确范围内），按游戏日得到伪随机 0-7 月相
    local state = (d * d * 7919 + d * 104729 + seed * 7919 + 17) % 100003
    state = (state * state * 17 + state * 65537 + 12345) % 100003
    local phases = 8
    if type(C.Moon) == "table" and tonumber(C.Moon.Phases) ~= nil then
        phases = math.floor(tonumber(C.Moon.Phases))
        if phases < 2 then phases = 2 end
    end
    local phase = math.floor(state * phases / 100003) % phases
    local illum = (1 - math.cos(2 * math.pi * phase / phases)) * 0.5
    return phase, illum
end
-- 月相亮度对夜晚黑幕透明度的倍率：新月 = MaxAlphaScale，满月 = MinAlphaScale
function N.MoonAlphaScaleFor(frame)
    local _, illum = N.MoonPhaseFor(frame)
    local Moon = (type(C.Moon) == "table") and C.Moon or {}
    local full = tonumber(Moon.MinAlphaScale) or 0.60
    local nw = tonumber(Moon.MaxAlphaScale) or 1.00
    if full < 0 then full = 0 elseif full > 1 then full = 1 end
    if nw < 0 then nw = 0 elseif nw > 1 then nw = 1 end
    return nw + (full - nw) * illum
end
-- 按当前帧算黑幕透明度（0-255 字节，0 = 不显示）：昼夜曲线 × 月相圆缺
function N.AlphaFor(frame)
    if BedwarsFrozen() then return 0 end
    local d = N.DarknessFor(frame)
    if d <= 0 then return 0 end
    local maxAlpha = Num("Alpha", DEFAULTS.Alpha)
    if maxAlpha < 0 then maxAlpha = 0 end
    if maxAlpha > 255 then maxAlpha = 255 end
    local moonScale = N.MoonAlphaScaleFor(frame)
    local factor = 1 - (1 - moonScale) * d
    local a = math.floor(maxAlpha * d * factor + 0.5)
    if a < 0 then a = 0 end
    if a > 255 then a = 255 end
    return a
end
-- 读矿洞配置数值（缺项 / 非法值回落兜底）
local function CaveNum(key, fallback)
    local cave = (type(C) == "table") and C.Cave or nil
    local v = nil
    if type(cave) == "table" then v = tonumber(cave[key]) end
    if v == nil then v = fallback end
    return v
end
-- 矿洞是否参与（配置总开关）
local function CaveEnabled()
    local cave = (type(C) == "table") and C.Cave or nil
    if type(cave) == "table" and cave.Enabled == false then return false end
    return true
end
-- 矿洞岩层深处的黑幕透明度（0-255 字节）：白天 = Cave.Alpha；
-- 夜间在"满月 Cave.Alpha ~ 新月 Cave.NightAlpha"之间按月相线性，并随黑夜程度从白天值过渡过去
function N.CaveAlphaFor(frame)
    if BedwarsFrozen() then return 0 end
    if not CaveEnabled() then return 0 end
    local day = CaveNum("Alpha", DEFAULTS.CaveAlpha)
    local night = CaveNum("NightAlpha", DEFAULTS.CaveNightAlpha)
    if day < 0 then day = 0 elseif day > 255 then day = 255 end
    if night < 0 then night = 0 elseif night > 255 then night = 255 end
    local d = N.DarknessFor(frame)
    local _, illum = N.MoonPhaseFor(frame)
    return math.floor(day + (night - day) * illum * d + 0.5)
end
-- 把 pid 规整成共同表里的键（字符串形式，避免数字 / 字符串键差异）
local function PidKey(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return nil end
    return tostring(n)
end
-- 本机玩家稳定编号（只读；失败返回 nil）
local function SelfPid()
    if type(mcf_player_self_pid) == "function" then
        local ok, res = MCF_Invoke(mcf_player_self_pid)
        if ok and type(res) == "table" and res.ok == true then
            local pid = math.floor(tonumber(res.pid) or 0)
            if pid > 0 then return pid end
        end
    end
    return nil
end
-- 本机操控人物的实时世界坐标：优先 mcf_player_pos（玩家模块每帧刷新），再退回 MCFActors
local function LocalActorPos()
    if type(mcf_player_pos) == "function" then
        local ok, res = MCF_Invoke(mcf_player_pos)
        if ok and type(res) == "table" and res.ok ~= false then
            local x, y = tonumber(res.x), tonumber(res.y)
            if x ~= nil and y ~= nil and x == x and y == y then return x, y end
        end
    end
    if type(MCFActors) == "table" then
        local actor = nil
        if type(MCFActors.GetControlled) == "function" then
            local ok, a = MCF_Invoke(MCFActors.GetControlled)
            if ok and type(a) == "table" then actor = a end
        end
        if actor == nil and type(MCFActors.State) == "table" then
            actor = MCFActors.State.controlled
        end
        if type(actor) == "table" then
            local x, y = tonumber(actor.x), tonumber(actor.y)
            if x ~= nil and y ~= nil and x == x and y == y then return x, y end
        end
    end
    return nil, nil
end
-- 世界 y 轴方向：+1 表示 y 向上，-1 表示 y 向下（与玩家骨架同一权威来源）
local function DefaultUpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, v = MCF_Invoke(mcf_api_GetUpSign)
        if ok and (tonumber(v) == 1 or tonumber(v) == -1) then return math.floor(tonumber(v)) end
    end
    return -1
end
-- 某个玩家的调试光是否开着（只读共同 data）
function N.IsLightOn(pid)
    if type(data) ~= "table" then return false end
    local key = PidKey(pid)
    if key == nil then return false end
    local lights = data.mcfNightLights
    if type(lights) ~= "table" then return false end
    return lights[key] == true
end
-- 写某个玩家的调试光开关（只允许在共同事件回调里调用）
function N.SetLight(pid, on)
    if type(data) ~= "table" then return false end
    local key = PidKey(pid)
    if key == nil then return false end
    if on == true then
        local lights = data.mcfNightLights
        if type(lights) ~= "table" then
            lights = {}
            data.mcfNightLights = lights
        end
        lights[key] = true
    else
        local lights = data.mcfNightLights
        if type(lights) == "table" then
            lights[key] = nil
            if next(lights) == nil then data.mcfNightLights = nil end
        end
    end
    N.lightScanDirty = true
    return true
end
-- 清空全部调试光（换局初始化时用）
function N.ClearLights()
    if type(data) ~= "table" then return end
    data.mcfNightLights = nil
    N.lightScanDirty = true
end
-- 读当前世界序号（过滤上一局残留的事件包）
local function CurrentSerial()
    local serial = 0
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.WorldSerial) == "function" then
        local ok, s = MCF_Invoke(Grid.Api.WorldSerial)
        if ok then serial = math.floor(tonumber(s) or 0) end
    end
    return serial
end
-- 共同事件入口：params = "pid|on|serial"（根 script.lua 的 MCF_NightLight 转发进来）
-- 所有端（含发起者）在同一共同帧执行同一次写 data，保证一致。
function N.OnLightEvent(params)
    local sPid, sOn, sSerial = tostring(params or ""):match("^(%d+)|([01])|(%d+)$")
    local pid, on, serial = tonumber(sPid), tonumber(sOn), tonumber(sSerial)
    if pid == nil or on == nil then return false end
    local nowSerial = CurrentSerial()
    if serial ~= nil and nowSerial > 0 and serial ~= nowSerial then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("night light event stale serial=" .. tostring(serial) .. " now=" .. tostring(nowSerial))
        end
        return false
    end
    local applied = N.SetLight(pid, on == 1) == true
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("night light event applied=" .. tostring(applied) .. " pid=" .. tostring(pid) .. " on=" .. tostring(on == 1))
    end
    return applied
end
-- Alt+V：切换本机玩家的调试光（按键回调里只发事件，不直接写共享 data）
-- 返回 true + 新状态（事件已发出）；返回 false + nil（没有操控人物 / 发送失败）
function N.ToggleLocalLight()
    if type(data) ~= "table" then return false, nil end
    local pid = nil
    if type(mcf_player_self_pid) == "function" then
        local ok, res = MCF_Invoke(mcf_player_self_pid)
        if ok and type(res) == "table" and res.ok == true then
            pid = math.floor(tonumber(res.pid) or 0)
        end
    end
    if pid == nil or pid <= 0 then
        Toast("night_light_no_player", "Debug light: no controlled player")
        return false, nil
    end
    local on = not N.IsLightOn(pid)
    local payload = string.format("%d|%d|%d", pid, on and 1 or 0, CurrentSerial())
    local sent = false
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function" then
        local okE, res = MCF_Invoke(Grid.Api.SendEventLater, "MCF_NightLight", payload, MCF_Target("_mcf"))
        sent = (okE and res == true)
    end
    if not sent and type(SendScriptEvent) == "function" then
        -- SendScriptEvent 的 payload 要走 Lua 源码字面量（与 bed_spawn / 01_state 同款 %q）
        local okD, res = MCF_Invoke(SendScriptEvent, "MCF_NightLight", string.format("%q", payload), MCF_Target("_mcf"), true)
        sent = (okD and res == true)
    end
-- 调试光只影响本机视觉：即使跨端事件被延后 / 丢失，也立刻在本机 data 上生效一次；
-- 事件到达后各端执行的是同一个幂等 SetLight，不会互相覆盖出问题。
    local applied = N.SetLight(pid, on) == true
    if not sent and not applied then return false, nil end
    if on then
        Toast("night_light_on", "Debug light: ON (2-cell radius)")
    else
        Toast("night_light_off", "Debug light: OFF")
    end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("night debug light toggled pid=" .. tostring(pid) .. " on=" .. tostring(on)
            .. " sent=" .. tostring(sent) .. " applied=" .. tostring(applied))
    end
    return true, on
end
-- 调试跳时读取当前游戏小时（优先物理帧号）
local function DebugNowHour()
    local frame = nil
    if type(MCF) == "table" and tonumber(MCF.lastFrame) ~= nil then
        frame = tonumber(MCF.lastFrame)
    elseif type(data) == "table" and tonumber(data.mcfFrame) ~= nil then
        frame = tonumber(data.mcfFrame)
    end
    if frame == nil then return nil end
    return ClockHourFloat(frame)
end
-- 广播调试跳时事件到指定整点：只发共同事件，各端在 OnDebugEvent 写入同一偏移
local function SendDebugHour(target)
    local cur = DebugNowHour()
    if cur == nil then return false end
    local shift, hours = NormalizeShift((tonumber(N.debugHourOffset) or 0) + (target - cur))
-- 偏移量按千分之一小时整数编码，避免浮点文本在各端解析出不同结果
    local milli = math.floor(shift * 1000 + 0.5) % math.floor(hours * 1000 + 0.5)
    local payload = string.format("%d|%d|%d", milli, target, CurrentSerial())
    local sent = false
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function" then
        local okE, res = MCF_Invoke(Grid.Api.SendEventLater, "MCF_NightDebug", payload, MCF_Target("_mcf"))
        sent = (okE and res == true)
    end
    if not sent and type(SendScriptEvent) == "function" then
        local okD, res = MCF_Invoke(SendScriptEvent, "MCF_NightDebug", string.format("%q", payload), MCF_Target("_mcf"), true)
        sent = (okD and res == true)
    end
    if not sent then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("night debug event send failed")
        end
        return false
    end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth(string.format("night debug jump target=%02d:00", target))
    end
    return true
end
-- 调试跳到指定整点（0-23）：血月调试与其它调试入口共用；allowed=false 只提示不发事件
function N.SetDebugHour(hour, allowed)
    if allowed == false then
        Toast("night_debug_denied", "Night debug: debug keys required")
        return false
    end
-- 起床战争局时间已冻结在 12:00，调试跳时不生效也不广播
    if BedwarsFrozen() then return false end
    local target = math.floor(tonumber(hour) or 21) % 24
    if target < 0 then target = target + 24 end
    return SendDebugHour(target)
end
-- Alt+C：广播调试跳时事件，全端在同一共同帧写入 data.mcfNightDebugOffset，
-- 跳到 21:00 黑夜 / 12:00 白天；allowed = false 只弹提示不发事件
function N.ToggleForceNight(allowed)
    if allowed == false then
        Toast("night_debug_denied", "Night debug: debug keys required")
        return false
    end
-- 起床战争局时间已冻结在 12:00，Alt+C 不生效也不广播
    if BedwarsFrozen() then return false end
    local cur = DebugNowHour()
    if cur == nil then return false end
    local target = 21
    if cur >= 19 or cur < 6 then target = 12 end
    return SendDebugHour(target)
end
-- 共同事件入口：params = "offsetMilli|targetHour|serial"（根 script.lua 的 MCF_NightDebug 转发进来）
-- 所有端（含发起者）在同一共同帧写入同一个偏移值，并刷新本机缓存与提示
function N.OnDebugEvent(params)
    local sMilli, sTarget, sSerial = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)$")
    local milli, target = tonumber(sMilli), tonumber(sTarget)
    if milli == nil or target == nil then return false end
    local serial = tonumber(sSerial)
    local nowSerial = CurrentSerial()
    if serial ~= nil and nowSerial > 0 and serial ~= nowSerial then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("night debug event stale serial=" .. tostring(serial) .. " now=" .. tostring(nowSerial))
        end
        return false
    end
    local shift = NormalizeShift(milli / 1000)
    if type(data) == "table" then data.mcfNightDebugOffset = shift end
    N.debugHourOffset = shift
    local msgKey = "night_debug_on"
    local msgFallback = "Night debug: jump to 21:00 night"
    if target == 12 then
        msgKey = "night_debug_off"
        msgFallback = "Night debug: jump to 12:00 day"
    end
    Toast(msgKey, msgFallback)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth(string.format("night debug applied target=%02d:00 offset=%.3f", target, shift))
    end
    return true
end
-- 物理帧：确立 / 缓存本局的昼夜锚点（共同 data，只写一次；后加入 / 重进读同一份）
-- 同时把共同调试时间偏移同步到本机缓存（事件写入 / 中途加入恢复都会跟上）
function N.Update(frame)
    if C.Enabled == false then return end
    if type(data) ~= "table" or type(frame) ~= "number" then return end
    local sharedShift = NormalizeShift(data.mcfNightDebugOffset)
    if N.debugHourOffset ~= sharedShift then N.debugHourOffset = sharedShift end
    if N.anchor ~= nil then return end
    local anchor = tonumber(data.mcfNightAnchor)
    if anchor == nil then
        local gen = data.mcfGeneration
        local complete = (type(gen) == "table" and gen.complete == true)
        local ready = false
        if not complete and type(Grid) == "table" and type(Grid.Api) == "table"
            and type(Grid.Api.IsWorldReady) == "function" then
            local okR, r = MCF_Invoke(Grid.Api.IsWorldReady)
            ready = (okR and r == true)
        end
        if complete then
            anchor = math.floor(frame)
            data.mcfNightAnchor = anchor
        elseif ready or frame >= 1200 then
            anchor = math.floor(frame)
            data.mcfNightAnchor = anchor
        end
    end
    if anchor ~= nil then N.anchor = math.floor(anchor) end
end
-- 删掉引擎里可能残留的旧控件（跨局 / 热重载时旧控件不会随脚本状态消失）
local function DeleteByName(name)
    if type(name) ~= "string" or name == "" then return false end
    if type(ControlExists) == "function" then
        local okE, ex = MCF_Invoke(ControlExists, "", name)
        if not (okE and ex == true) then return false end
    end
    if type(DeleteControl) == "function" then
        local okD, res = MCF_Invoke(DeleteControl, "", name)
        return okD and res ~= false
    end
-- 没有 DeleteControl 时至少先隐藏，避免旧图层继续盖住新天空
    if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", name, false) end
    return false
end
-- 清掉旧版本用过的天空 / 星星 / 黑幕控件名（只在本机执行，世界层帧）
function N.CleanupLegacyControls()
    if type(Util) ~= "table" or type(Util.WithControlFrame) ~= "function" then return end
    local maxOld = math.floor(Num("MaxRects", DEFAULTS.MaxRects))
    if maxOld < 64 then maxOld = 64 end
    if maxOld > 256 then maxOld = 256 end
    Util.WithControlFrame(1, function()
        DeleteByName(LEGACY_SKY_NAME)
        DeleteByName(LEGACY_STAR_NAME)
        local i
        for i = 1, maxOld do
            DeleteByName(LEGACY_RECT_PREFIX .. tostring(i))
            DeleteByName(RECT_NAME .. tostring(i))
        end
    end)
    legacyCleaned = true
end
-- 换局 / 离开对局：清掉旧版本残留控件痕迹，再作废本机缓存与按键状态
function N.ResetLocal()
    HideClock()
-- 天空盒 / 日月特效先取消并清空缓存（函数在文件下方特效段定义）
    if type(N.ResetSkyLocal) == "function" then N.ResetSkyLocal() end
    if type(N.ResetCelestialLocal) == "function" then N.ResetCelestialLocal() end
-- 顺带清掉旧版本残留控件（旧版天空 / 星星 / 黑幕），避免旧控件跨局继续显示
    N.CleanupLegacyControls()
    N.anchor = nil
-- 换局一并清掉本机调试时间偏移缓存（共同 data 的字段由新局清理）
    N.debugHourOffset = 0
    if type(Grid) == "table" and type(Grid.Input) == "table" then
        Grid.Input.nightHeld = false
        Grid.Input.nightDebugHeld = false
    end
end
-- 当前本机查看的维度（默认主世界 0）
local function ViewDim()
    local d = 0
    if type(Dim) == "table" and type(Dim.LocalIndex) == "function" then
        local ok, v = MCF_Invoke(Dim.LocalIndex)
        if ok and tonumber(v) ~= nil then d = math.floor(tonumber(v)) end
    end
    return d
end
-- 维度索引转维度 key（主世界 0 返回 "overworld"；未知维度返回 nil）
local function DimKeyOf(dim)
    if dim == 0 then return "overworld" end
    if type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
        local ok, def = MCF_Invoke(Dim.DefByIndex, dim)
        if ok and type(def) == "table" and type(def.key) == "string" then return def.key end
    end
    return nil
end
-- 当前查看维度是否禁用黑夜与光照系统（config.night.DisabledDims 按维度 key 开关）
local function LightingDisabledForView()
    local list = (type(C) == "table") and C.DisabledDims or nil
    if type(list) ~= "table" then return false end
    local key = DimKeyOf(ViewDim())
    return key ~= nil and list[key] == true
end
-- 方块光源配置归一化：传给 _MCF_world 方块模块（0-255 亮度，按 MC 原版方块亮度级 ×17）
local blockLightCache = nil
-- 读取手持火把配置（返回开关、亮度、人数上限）
local function HeldTorchConfig()
    local raw = (type(C) == "table" and type(C.BlockLight) == "table") and C.BlockLight or nil
    local ht = (raw ~= nil) and raw.HeldTorch or nil
    local enabled = true -- 手持火把发光开关
    local level = 238 -- 手持火把亮度（0-255）
    local maxPlayers = 16 -- 同屏最多手持火把玩家数
    local headCells = 1.65 -- 光源中心相对脚底的头部高度（格）
    if type(ht) == "table" then
        if ht.Enabled == false then enabled = false end
        local lv = tonumber(ht.Level)
        if lv ~= nil and lv >= 1 then level = math.floor(lv) end
        local mp = tonumber(ht.MaxPlayers)
        if mp ~= nil and mp >= 1 then maxPlayers = math.floor(mp) end
        local hc = tonumber(ht.HeadOffset)
        if hc ~= nil and hc >= 0 then headCells = hc end
    end
    if level > 255 then level = 255 end
    if maxPlayers > 64 then maxPlayers = 64 end
    if headCells > 4 then headCells = 4 end
    return enabled, level, maxPlayers, headCells
end
-- 方块光源配置（dynamic 非空时附带当帧动态光源与变化签名）
local function BlockLightState(dynamic)
    if blockLightCache == nil then
        local out = { enabled = true, maxLevel = 255, falloff = 40, maxSources = 512,
            sources = {}, transparent = {}, key = "default" }
        local raw = (type(C) == "table" and type(C.BlockLight) == "table") and C.BlockLight or nil
        if raw ~= nil then
            if raw.Enabled == false then out.enabled = false end
            local ml = tonumber(raw.MaxLevel)
            if ml ~= nil and ml >= 1 then
                out.maxLevel = math.floor(ml)
                if out.maxLevel > 255 then out.maxLevel = 255 end
            end
            local fo = tonumber(raw.Falloff)
            if fo ~= nil and fo >= 1 then
                out.falloff = fo
                if out.falloff > 255 then out.falloff = 255 end
            end
            local ms = tonumber(raw.MaxSources)
            if ms ~= nil and ms >= 1 then out.maxSources = math.floor(ms) end
            local names = {}
            if type(raw.Sources) == "table" then
                for k, v in pairs(raw.Sources) do
                    local lv = tonumber(v)
                    if type(k) == "string" and lv ~= nil and lv > 0 then
                        local lvFloor = math.floor(lv)
                        if lvFloor > out.maxLevel then lvFloor = out.maxLevel end
                        out.sources[k] = lvFloor
                        names[#names + 1] = k .. "=" .. tostring(lvFloor)
                    end
                end
            end
            if type(raw.Transparent) == "table" then
                for k, v in pairs(raw.Transparent) do
                    if type(k) == "string" and (v == true or v == 1) then
                        out.transparent[k] = true
                        names[#names + 1] = k
                    end
                end
            end
            table.sort(names)
            out.key = (out.enabled and "1" or "0") .. ":" .. tostring(out.maxLevel) .. ":"
                .. tostring(out.falloff) .. ":" .. table.concat(names, ",")
        end
        blockLightCache = out
    end
    if type(dynamic) ~= "table" or #dynamic == 0 then return blockLightCache end
    local copy = {} -- 附带动态光源的配置副本
    local k -- 遍历键
    for k, v in pairs(blockLightCache) do copy[k] = v end
    copy.dynamic = dynamic
    local parts = {} -- 动态光源签名片段
    local i -- 动态光源索引
    for i = 1, #dynamic do
        local d = dynamic[i] -- 当前动态光源
        parts[#parts + 1] = tostring(d.col) .. "," .. tostring(d.row) .. "," .. tostring(d.level)
    end
    copy.key = tostring(blockLightCache.key or "") .. "|h:" .. table.concat(parts, ";")
    return copy
end
-- 黑幕覆盖的世界框（整张网格 + 四周留边，相机拉到边缘也全黑；与屏幕尺寸 / 相机无关）
local function WorldBox()
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return nil end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return nil end
    local margin = math.floor(Num("WorldMarginCells", DEFAULTS.WorldMarginCells))
    if margin < 0 then margin = 0 end
    local m = margin * cell
    local tileCells = math.floor(Num("TileCells", DEFAULTS.TileCells))
    if tileCells < 1 then tileCells = 64 end
    return { x1 = gx - m, y1 = gy - m, x2 = gx + cols * cell + m, y2 = gy + rows * cell + m, tile = tileCells * cell }
end
-- 收集本维度里开着调试光、在线且活着玩家的亮区（所在格 ± 半径 → 世界矩形，已裁到黑幕世界框）
-- 返回 true = 至少 1 个亮区，可以镂空；返回 false = 没有亮区
-- 兼容：共享记录缺少 vitals / 坐标为旧值 / 本机记录未及时写 pose 时，本机玩家直接用 mcf_player_pos 实时坐标兜底
local lastLightsNote = ""
local function CollectLights(box)
    litCount = 0
    lastLightsNote = ""
    if type(data) ~= "table" or box == nil then return false end
    local lights = data.mcfNightLights
    if type(lights) ~= "table" then return false end
    local players = data.mcfPlayers
    local byId = (type(players) == "table") and players.byId or nil
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return false end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return false end
-- 按 pid 升序取前 MaxLights 个，保证各端 / 各帧遍历顺序一致
    local ord = {}
    local seenPid = {}
    local k
    for k, on in pairs(lights) do
        if on == true then
            local num = tonumber(k)
            if num ~= nil and num > 0 and not seenPid[num] then
                seenPid[num] = true
                ord[#ord + 1] = { key = tostring(k), pid = math.floor(num) }
            end
        end
    end
    if #ord <= 0 then return false end
    table.sort(ord, function(a, b) return a.pid < b.pid end)
    local radius = math.floor(Num("LightRadiusCells", DEFAULTS.LightRadiusCells))
    if radius < 0 then radius = 0 end
    local maxLights = math.floor(Num("MaxLights", DEFAULTS.MaxLights))
    if maxLights < 1 then maxLights = 1 end
    local viewDim = ViewDim()
    local selfPid = SelfPid()
    local notes = {}
    local i
    for i = 1, #ord do
        if litCount >= maxLights then break end
        local item = ord[i]
        local rec = nil
        if type(byId) == "table" then
            rec = byId[item.key] or byId[tostring(item.pid)] or byId[item.pid]
        end
        local px, py = nil, nil
        local why = ""
        if selfPid ~= nil and item.pid == selfPid then
            local lx, ly = LocalActorPos()
            if lx ~= nil and ly ~= nil then
                px, py = lx, ly
                why = "self"
            end
        end
        if px == nil and type(rec) == "table" then
            local v = rec.vitals
            local dead = false
            if type(v) == "table" then
                if v.dead == true then
                    dead = true
                else
                    local hp = tonumber(v.hp)
                    if hp ~= nil and hp <= 0 then dead = true end
                end
            end
            local online = rec.online ~= false
            local rdim = math.floor(tonumber(rec.worldIndex) or 0)
            local rx, ry = tonumber(rec.x), tonumber(rec.y)
            if online and not dead and rdim == viewDim and rx ~= nil and ry ~= nil then
                px, py = rx, ry
                if why == "" then why = "rec" end
            elseif why == "" then
                if not online then why = "offline"
                elseif dead then why = "dead"
                elseif rdim ~= viewDim then why = "dim=" .. tostring(rdim) .. "/" .. tostring(viewDim)
                elseif rx == nil or ry == nil then why = "noxy"
                else why = "reject" end
            end
        elseif px == nil and why == "" then
            why = "norec"
        end
        if px ~= nil and py ~= nil then
            local cc = math.floor((px - gx) / cell)
            local cr = math.floor((py - gy) / cell)
            local rr = radius
            local c1, c2 = cc - rr, cc + rr
            local r1, r2 = cr - rr, cr + rr
            if c1 < 0 then c1 = 0 end
            if r1 < 0 then r1 = 0 end
            if c2 > cols - 1 then c2 = cols - 1 end
            if r2 > rows - 1 then r2 = rows - 1 end
            if c2 >= c1 and r2 >= r1 then
                local wx1, wx2 = gx + c1 * cell, gx + (c2 + 1) * cell
                local wy1, wy2 = gy + r1 * cell, gy + (r2 + 1) * cell
                if wx1 < box.x1 then wx1 = box.x1 end
                if wy1 < box.y1 then wy1 = box.y1 end
                if wx2 > box.x2 then wx2 = box.x2 end
                if wy2 > box.y2 then wy2 = box.y2 end
                if wx2 - wx1 > 0.5 and wy2 - wy1 > 0.5 then
                    litCount = litCount + 1
                    local rect = litBuf[litCount]
                    if rect == nil then
                        rect = {}
                        litBuf[litCount] = rect
                    end
                    rect.x1, rect.y1, rect.x2, rect.y2 = wx1, wy1, wx2, wy2
                else
                    why = why .. ":outside"
                end
            else
                why = why .. ":gridout"
            end
        end
        if litCount == 0 or why ~= "self" then
            if why ~= "" then notes[#notes + 1] = tostring(item.pid) .. ":" .. why .. "(" .. tostring(px) .. "," .. tostring(py) .. ")" end
        end
    end
    lastLightsNote = table.concat(notes, ";")
    return litCount > 0
end
-- 收集当前维度手持火把的玩家格（返回按格子排序去重后的动态光源列表）
local function CollectHeldTorchLights()
    local enabled, level, maxPlayers, headCells = HeldTorchConfig()
    if not enabled then return nil end
    if type(data) ~= "table" then return nil end
    local players = data.mcfPlayers
    local byId = (type(players) == "table") and players.byId or nil
    if type(byId) ~= "table" then return nil end
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return nil end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return nil end
    local viewDim = ViewDim() -- 当前查看维度
    local up = DefaultUpSign() -- 世界 y 轴向上方向
    local cand = {} -- 候选光源格
    local key -- 遍历键
    local rec -- 当前玩家记录
    for key, rec in pairs(byId) do
        if type(rec) == "table" and tostring(rec.held or "") == "torch" and rec.online ~= false then
            local v = rec.vitals
            local dead = false -- 是否已死亡
            if type(v) == "table" then
                if v.dead == true then
                    dead = true
                else
                    local hp = tonumber(v.hp)
                    if hp ~= nil and hp <= 0 then dead = true end
                end
            end
            local rdim = math.floor(tonumber(rec.worldIndex) or 0)
            local rx, ry = tonumber(rec.x), tonumber(rec.y)
            if not dead and rdim == viewDim and rx ~= nil and ry ~= nil then
                local cc = math.floor((rx - gx) / cell)
                local headY = ry + up * headCells * cell -- 从脚底上移到头部中心再取格
                local cr = math.floor((headY - gy) / cell)
                if cc >= 0 and cr >= 0 and cc < cols and cr < rows then
                    local pid = tonumber(rec.id) or tonumber(key) or 0 -- 玩家编号
                    cand[#cand + 1] = { pid = pid, col = cc, row = cr }
                end
            end
        end
    end
    if #cand <= 0 then return nil end
    table.sort(cand, function(a, b)
        if a.col ~= b.col then return a.col < b.col end
        if a.row ~= b.row then return a.row < b.row end
        return a.pid < b.pid
    end)
    local out = {} -- 去重后的动态光源
    local seen = {} -- 已收录格子表
    local i -- 候选索引
    for i = 1, #cand do
        local c = cand[i] -- 当前候选
        local cellKey = tostring(c.col) .. "," .. tostring(c.row)
        if seen[cellKey] ~= true then
            seen[cellKey] = true
            out[#out + 1] = { col = c.col, row = c.row, level = level }
            if #out >= maxPlayers then break end
        end
    end
    if #out <= 0 then return nil end
    return out
end
-- 收集血月夜晚在线存活玩家的头部格：作为方块动态光源，按墙体遮挡传播
local function CollectBloodmoonPlayerLights()
    local cfg = C.BloodmoonPlayerLight
    if type(cfg) ~= "table" or cfg.Enabled == false then return nil end
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table" then return nil end
    local BM = Grid.Bloodmoon
    if type(BM.IsNightPhase) ~= "function" or BM.IsNightPhase() ~= true then return nil end
    local extra = 0 -- 夜灯提供的 vision_radius 等级
    if type(BM.BuffValue) == "function" then
        extra = math.max(0, math.floor(tonumber(BM.BuffValue("vision_radius")) or 0))
    end
    local level = math.floor(tonumber(cfg.Level) or 100) + extra * math.floor(tonumber(cfg.PerVision) or 40)
    local maxLevel = 255 -- 亮度上限
    if type(C.BlockLight) == "table" then
        maxLevel = math.floor(tonumber(C.BlockLight.MaxLevel) or 255)
    end
    if level > maxLevel then level = maxLevel end
    if level < 1 then return nil end
    if type(data) ~= "table" then return nil end
    local players = data.mcfPlayers
    local byId = (type(players) == "table") and players.byId or nil
    if type(byId) ~= "table" then return nil end
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return nil end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return nil end
    local viewDim = ViewDim() -- 当前查看维度
    local up = DefaultUpSign() -- 世界 y 轴向上方向
    local headCells = tonumber(cfg.HeadOffset) or 1.65 -- 光源取头部所在格
    local sides = tonumber(MAX_SIDES) or 100
    if sides <= 0 then sides = 100 end
    local maxPlayers = math.floor(tonumber(cfg.MaxPlayers) or 8)
    if maxPlayers < 1 then maxPlayers = 1 end
    local selfPid = SelfPid() -- 本机玩家编号
    local cand = {} -- 候选光源
    local key, rec -- 遍历键 / 玩家记录
    for key, rec in pairs(byId) do
        if type(rec) == "table" and rec.isTestDummy ~= true and rec.retired ~= true
            and rec.online ~= false then
            local team = tonumber(rec.teamId) or 0
            local side = team > 0 and (team % sides) or 0
            local v = type(rec.vitals) == "table" and rec.vitals or nil
            local dead = v ~= nil and (v.dead == true or (tonumber(v.hp) or 1) <= 0)
            local pid = tonumber(rec.id) or tonumber(key) or 0
            local isSelf = pid > 0 and pid == selfPid -- 本机玩家用实时坐标
            local px, py = nil, nil
            if isSelf then
                px, py = LocalActorPos()
            else
                px, py = tonumber(rec.x), tonumber(rec.y)
            end
            local rdim = math.floor(tonumber(rec.worldIndex) or 0)
            if (side == 1 or side == 2) and not dead and pid > 0
                and (isSelf or rdim == viewDim)
                and px ~= nil and py ~= nil then
                local cc = math.floor((px - gx) / cell)
                local cr = math.floor((py + up * headCells * cell - gy) / cell)
                if cc >= 0 and cr >= 0 and cc < cols and cr < rows then
                    cand[#cand + 1] = { pid = pid, col = cc, row = cr }
                end
            end
        end
    end
    if #cand <= 0 then return nil end
    table.sort(cand, function(a, b)
        if a.col ~= b.col then return a.col < b.col end
        if a.row ~= b.row then return a.row < b.row end
        return a.pid < b.pid
    end)
    local out = {} -- 去重后的动态光源
    local seen = {} -- 已收录格子
    local i -- 候选索引
    for i = 1, #cand do
        local c = cand[i]
        local cellKey = tostring(c.col) .. "," .. tostring(c.row)
        if seen[cellKey] ~= true then
            seen[cellKey] = true
            out[#out + 1] = { col = c.col, row = c.row, level = level }
            if #out >= maxPlayers then break end
        end
    end
    if #out <= 0 then return nil end
    return out
end
-- 人物 / 生物与方块同处世界层，由 _MCF_world 整块黑幕统一压暗（调试光镂空照常生效）
-- 方块乘色用的地面夜间黑幕透明度（0-255）：与 MaskState 的 alpha 同口径，不含矿洞加深层
function N.LandAlphaFor(frame)
    local frameNow = tonumber(frame)
    if C.Enabled == false or frameNow == nil then return 0 end
    if type(data) ~= "table" or tonumber(data.mcfFrame) == nil then return 0 end
    if LightingDisabledForView() or BedwarsFrozen() or MaskDisabledForMode() then return 0 end
    if type(Grid) == "table" and type(Grid.Load) == "table" then
        local Load = Grid.Load
        if Load.shown == true and Load.userHidden ~= true and Load.timeoutHidden ~= true then return 0 end
    end
    return N.AlphaFor(frameNow)
end
-- 给 _MCF_world 方块模块每帧拉取的黑夜遮罩状态：
-- alpha = 当前应显示的黑幕透明度（0 表示不用画）；lights = 需要镂空的世界矩形列表
function N.MaskState()
    local alpha = 0
    local caveAlpha = 0
    local frameNow = nil
    if C.Enabled ~= false
        and type(MCF) == "table" and MCF.lastFrame ~= nil
        and type(data) == "table" and tonumber(data.mcfFrame) ~= nil then
        frameNow = tonumber(data.mcfFrame)
        local loading = false
        if type(Grid) == "table" and type(Grid.Load) == "table" then
            local Load = Grid.Load
            if Load.shown == true and Load.userHidden ~= true and Load.timeoutHidden ~= true then
                loading = true
            end
        end
        if not loading then
            alpha = N.AlphaFor(frameNow)
            caveAlpha = N.CaveAlphaFor(frameNow)
        end
    end
    if LightingDisabledForView() then
        alpha = 0
        caveAlpha = 0
    end
-- 起床战争：强制关闭夜晚黑幕与矿洞加深层，避免任何遮罩残留
    if BedwarsFrozen() then
        alpha = 0
        caveAlpha = 0
    end
    if MaskDisabledForMode() then
        alpha = 0
        caveAlpha = 0
    end
    local lights = {}
-- 白天有矿洞加深层时调试光也要镂空
    if alpha > 0 or caveAlpha > 0 then
        local box = WorldBox()
        if box ~= nil and CollectLights(box) then
            local i
            for i = 1, litCount do
                local rect = litBuf[i]
                if rect ~= nil then
                    lights[#lights + 1] = { x1 = rect.x1, y1 = rect.y1, x2 = rect.x2, y2 = rect.y2 }
                end
            end
        end
    end
    if N.lightScanDirty then
        N.lightScanDirty = false
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("night lights scan alpha=" .. tostring(alpha) .. " accepted=" .. tostring(litCount)
                .. " note=" .. tostring(lastLightsNote))
        end
    end
    local tileCells = math.floor(Num("TileCells", DEFAULTS.TileCells))
    if tileCells < 1 then tileCells = 64 end
    local maxRects = math.floor(Num("MaxRects", DEFAULTS.MaxRects))
    if maxRects < 1 then maxRects = 1 end
    local caveStep = CaveNum("Step", DEFAULTS.CaveStep)
    if caveStep < 0 then caveStep = 0 elseif caveStep > 255 then caveStep = 255 end
    local caveCells = math.floor(CaveNum("LightCells", DEFAULTS.CaveLightCells))
    if caveCells < 0 then caveCells = 0 elseif caveCells > 64 then caveCells = 64 end
    local caveDay = CaveNum("Alpha", DEFAULTS.CaveAlpha)
    if caveDay < 1 then caveDay = 1 end
    -- 动态方块光源：手持火把 + 血月夜晚玩家随身光（都按墙体遮挡传播）
    local dynLights = nil
    if alpha > 0 or caveAlpha > 0 then
        local torch = CollectHeldTorchLights()
        local player = CollectBloodmoonPlayerLights()
        if torch ~= nil or player ~= nil then
            dynLights = {}
            local i
            if torch ~= nil then
                for i = 1, #torch do dynLights[#dynLights + 1] = torch[i] end
            end
            if player ~= nil then
                for i = 1, #player do dynLights[#dynLights + 1] = player[i] end
            end
        end
    end
    -- 血月阶段：黑幕保持纯黑；红色由独立红色夜空叠层提供（BloodMaskTint 默认 0,0,0）
    local blood = (alpha > 0 and BloodmoonActive ~= nil and BloodmoonActive())
    local tint = nil
    if blood then
        local tc = (type(C) == "table") and C.BloodMaskTint or nil
        if type(tc) == "table" then
            local tr = tonumber(tc[1] or tc.r) or 0
            local tg = tonumber(tc[2] or tc.g) or 0
            local tb = tonumber(tc[3] or tc.b) or 0
            tr = math.floor(math.max(0, math.min(255, tr)))
            tg = math.floor(math.max(0, math.min(255, tg)))
            tb = math.floor(math.max(0, math.min(255, tb)))
            if tr > 0 or tg > 0 or tb > 0 then tint = { r = tr, g = tg, b = tb } end
        end
    end
-- 血月红色夜空占视野顶部，此线以上不盖黑幕；由 _MCF_world 按相机视野换算成矩形
    local skyTop = nil
    if blood then
        local ratio = tonumber(Num("BloodSkyTop", DEFAULTS.BloodSkyTop)) or DEFAULTS.BloodSkyTop
        if type(Grid) == "table" and type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.Shared) == "function" then
            local okB, stB = pcall(Grid.Bloodmoon.Shared, false)
            if okB and type(stB) == "table" and stB.phase == "bloodmoon" then
                -- 05:00-06:00 最后一小时平滑收掉红色夜空顶带，06:00 切入备战无硬切线
                local hb = (frameNow ~= nil) and ClockHourFloat(frameNow) or nil
                if hb ~= nil and hb >= 5 and hb < 6 then ratio = ratio * (6 - hb) end
            end
        end
        if ratio > 0.01 then skyTop = ratio end
    end
    return {
        ok = true,
        alpha = alpha,
        tint = tint,
        skyTop = skyTop,
        layerZ = Num("LayerZ", DEFAULTS.LayerZ),
        tileCells = tileCells,
        maxRects = maxRects,
        sprite = C.Sprite or DEFAULTS.Sprite,
        lights = lights,
-- 白天矿洞里的手持火把也是光源：有矿洞加深层时同样要收集
        blockLight = (not LightingDisabledForView()) and BlockLightState(dynLights) or nil,
        cave = {
            enabled = CaveEnabled() and not LightingDisabledForView() and not blood and not BedwarsFrozen()
                and not MaskDisabledForMode(),
            alpha = caveAlpha,
            step = caveStep,
            cells = caveCells,
            ref = caveDay,
        },
    }
end
-- ===== 天空盒（引擎特效层）=====
-- 世界层控件永远盖在引擎特效（人物 / 生物 / 特效）上面，所以天空底色与星星改用特效精灵：
-- 天空底色特效 z = Sky.LayerZ（-900），星星特效 z = Sky.StarLayerZ（-950）；特效层里数值越小越靠前，
-- 因此两者都在人物 / 生物（-1000.x）后面。天空不再被全屏黑幕压暗（黑夜改为方块控件自身着色），
-- 直接使用肉眼目标色。effects/mcf_night_sky_h00..h23.lua 是 24 个整日循环动画文件（每个起点对应一个整点，
-- 每个文件被所有日期复用），星星只用 1 个静态特效 effects/mcf_night_star.lua，白天用 SetEffectPosition 移到屏幕外隐藏。
-- 只在开局 / 换维度 / 调试跳时间 / 大幅漂移时生成一次，普通时间流逝只由引擎循环换色或 SetEffectPosition 挪星层。
-- 天空色档文件映射：288 个时间档共用 24 个代表色特效文件（mcf_skyc_00..23.lua），同色档不重建
local SKY_BUCKET_FILE = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 5, 6, 6, 6, 7, 7, 7, 8, 8, 8,
    9, 9, 9, 10, 10, 10, 11, 11, 11, 12, 12, 12, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13,
    13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 14, 14, 14, 15, 15, 15, 16, 16, 16, 17, 17, 17,
    18, 18, 18, 19, 19, 19, 20, 20, 20, 21, 21, 21, 22, 22, 22, 23, 23, 23, 24, 24, 24, 25, 25, 25,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
}
local SKY_FX_PREFIX = "effects/mcf_night_sky_"
local STAR_FX_FILE = "effects/mcf_night_star.lua"
local STAR_OFFSCREEN_X = -1000000000
local STAR_OFFSCREEN_Y = -1000000000
-- 天空目标配色兜底（可见色，0-255）：主世界四段渐变 + 下界 / 末地固定色
local SKY_DEFAULTS = {
    Enabled = true,
    LayerZ = -900,
    SkySize = 49152,
    ClockSteps = 288,
    DimSteps = 16,
    Stars = true,
    StarLayerZ = -950,
    StarTile = 8192,
    StarSteps = 16,
    StarAlpha = 255,
    StarStart = 0.25,
    Day = { 120, 167, 255 },
    Dusk = { 255, 122, 62 },
    Night = { 6, 10, 32 },
    Dawn = { 255, 150, 90 },
    Nether = { 92, 20, 16 },
    End = { 14, 10, 28 },
}
local SKY_ZERO = { 0, 0, 0 }
-- 特效缓存：天空底色 1 个 id + 星星按贴图块多 id（复用同一份静态星星特效）；循环动画持续播放，不随时钟档位重建
-- mode = "anim"（主世界 288 帧循环）/ "flat"（无锚点 day / 下界 / 末地固定色）
local skyFx = { id = nil, key = nil, mode = nil, cx = nil, cy = nil, layer = 0, startStep = nil, lastFrame = nil, lastStep = nil }
-- 天空换色尾迹层：旧层先留在场景中，等新层渲染数帧后再取消，避免换色瞬间露出底色
local SKY_TRAIL_FRAMES = 3 -- 旧天空层延迟取消的显示帧数
local skyTrail = {} -- 延迟回收的旧天空层 { id, layer, frames }
-- 血月红色夜空叠层（画在天空底色之前，星星之后）
local BLOOD_SKY_FILE = "effects/mcf_night_sky_blood.lua"
local bloodSkyFx = { id = nil, cx = nil, cy = nil }
local starFx = { ids = {}, pos = {}, geom = nil, shown = nil }
-- 取天空盒配置表（缺失时返回 nil，统一走兜底）
local function SkyCfg()
    if type(C.Sky) == "table" then return C.Sky end
    return nil
end
-- 读某个天空盒配置项（缺项回落到内置兜底）
local function SkyOpt(key)
    local S = SkyCfg()
    if S ~= nil and S[key] ~= nil then return S[key] end
    return SKY_DEFAULTS[key]
end
-- 把配置里的颜色三元组规整成 r,g,b（非法时回退 fallback）
local function SkyTriple(raw, fallback)
    if type(raw) == "table" then
        local r, g, b = tonumber(raw[1]), tonumber(raw[2]), tonumber(raw[3])
        if r ~= nil and g ~= nil and b ~= nil then return r, g, b end
    end
    return fallback[1], fallback[2], fallback[3]
end
-- 非主世界维度 key：下界 / 末地返回字符串，未知拓展维度返回 nil（按主世界渐变）
local function SkyDimKey(dim)
    if dim == 0 then return nil end
    if type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
        local ok, def = MCF_Invoke(Dim.DefByIndex, dim)
        if ok and type(def) == "table" then
            if def.key == "nether" or def.key == "end" then return def.key end
        end
    end
    return nil
end
-- 非主世界维度的固定配色：下界 = Nether，末地 = End；未知拓展维度返回 nil（按主世界渐变）
local function SkyDimFlat(dim)
    local key = SkyDimKey(dim)
    if key == "nether" then return SkyOpt("Nether") end
    if key == "end" then return SkyOpt("End") end
    return nil
end
-- 床战地图主题的固定天空：主题配了 Sky 才有，返回 (键, 特效文件)。
-- 特效文件由 tools/gen_bedwars_theme_sky.py 按主题表烘焙；文件缺失时回退白昼色
local function SkyThemeFlat()
    if type(Terrain) ~= "table" or type(Terrain.Source) ~= "table"
        or type(Terrain.Source.SkyTheme) ~= "function" then return nil end
    local okT, theme = MCF_Invoke(Terrain.Source.SkyTheme)
    if not okT or type(theme) ~= "table" or type(theme.def) ~= "table"
        or type(theme.def.Sky) ~= "table" then return nil end
    local id = tostring(theme.id or "") -- 主题 id
    if id == "" then return nil end
    return "bw_" .. id, "effects/mcf_bw_sky_" .. id .. ".lua"
end
-- 当前帧"肉眼可见"的天空目标色（未做黑幕补偿）：返回 r,g,b（0-255）
function N.SkyTargetFor(frame, dim)
    local flat = SkyDimFlat(dim)
    if flat ~= nil then return SkyTriple(flat, SKY_ZERO) end
-- 床战主题固定色：主世界 + 床战时优先（纯本机表现，只读共享主题字段）
    if dim == 0 and BedwarsFrozen() and SkyThemeFlat() ~= nil
        and type(Terrain.Source.SkyThemeSky) == "function" then
        local okT, themeSky = MCF_Invoke(Terrain.Source.SkyThemeSky)
        if okT and type(themeSky) == "table" then return SkyTriple(themeSky, SKY_DEFAULTS.Day) end
    end
    local h = ClockHourFloat(frame)
    if h == nil then
        return SkyTriple(SkyOpt("Day"), SKY_DEFAULTS.Day)
    end
    local _, r, g, b = SampleClock(h)
    return r, g, b
end
-- 天空盒可见色：黑幕已改为方块自身着色，特效层不再被压暗，直接返回目标色
function N.SkyColourFor(frame)
    local dim = ViewDim()
    return N.SkyTargetFor(frame, dim)
end
-- 夜空星星透明度：随黑夜程度淡入（d <= StarStart 为 0；之后线性升到 StarAlpha）
function N.StarAlphaFor(frame)
    if BedwarsFrozen() then return 0 end
    local maxA = tonumber(SkyOpt("StarAlpha")) or SKY_DEFAULTS.StarAlpha
    if maxA < 0 then maxA = 0 end
    if maxA > 255 then maxA = 255 end
    local start = tonumber(SkyOpt("StarStart")) or SKY_DEFAULTS.StarStart
    if start < 0 then start = 0 end
    if start > 0.99 then start = 0.99 end
    local d = N.DarknessFor(frame)
    if d <= start then return 0 end
    local k = (d - start) / (1 - start)
    if k > 1 then k = 1 end
    local a = math.floor(maxA * k + 0.5)
    if a < 0 then a = 0 end
    if a > 255 then a = 255 end
    return a
end
-- 天空循环动画档数（与 gen_night_sky_effects.py 的 ClockSteps 一致，s000..sNNN）
local function ClockStepsCount()
    local steps = math.floor(tonumber(SkyOpt("ClockSteps")) or SKY_DEFAULTS.ClockSteps)
    if steps < 4 then steps = 4 end
    if steps > 999 then steps = 999 end
    return steps
end
-- 主世界当前小时对应的循环动画档位序号 0..steps-1；无锚点返回 nil
local function ClockStepIndex(frame)
    local h = ClockHourFloat(frame)
    if h == nil then return nil end
    local hours = tonumber(Num("HoursPerDay", DEFAULTS.HoursPerDay))
    if hours == nil or hours <= 0 then hours = 24 end
    local steps = ClockStepsCount()
    local idx = math.floor(h / hours * steps + 1e-6)
    if idx < 0 then idx = 0 end
    if idx >= steps then idx = steps - 1 end
    return idx
end
-- 主世界当前小时对应的天空循环动画起点文件 key：h00..h23（每个文件 288 帧整日循环，24 个文件跨天复用）
local function SkyHourKey(frame)
    local h = N.ClockHour(frame)
    if h == nil then h = 0 end
    return string.format("h%02d", h % 24)
end
-- 下界 / 末地固定天空色文件后缀（不再随时间档位做黑幕补偿）
local function DimFixedKey(dimKey)
    if dimKey == nil then return nil end
    return dimKey .. "_00"
end
-- 拼模组内特效的完整路径（引擎要带模组根目录，不能只传 effects/...）
local function FxPath(rel)
    if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then return MCF_SID.Join(rel) end
    return rel
end
-- 生成一个特效精灵（失败返回 nil）
local function FxSpawn(file, x, y, z)
    if type(SpawnEffectEx) ~= "function" then return nil end
    local ok, id = MCF_Invoke(SpawnEffectEx, FxPath(file), { x = x, y = y, z = z or 0 }, { x = 0, y = 1, z = 0 })
    if ok and id ~= nil and id ~= 0 then return id end
    return nil
end
-- 取消一个特效精灵
local function FxCancel(id)
    if id == nil or id == 0 then return end
    if type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, id) end
end
-- 把旧天空层加入延迟回收队列
local function RetireSkyFx(id, layer)
    if id == nil or id == 0 then return end
    skyTrail[#skyTrail + 1] = { id = id, layer = layer or 0, frames = SKY_TRAIL_FRAMES }
end
-- 每个显示帧推进回收队列，倒计时归零后取消旧天空层
local function StepSkyTrail()
    if #skyTrail == 0 then return end
    local keep = {} -- 仍需保留的旧天空层
    for i = 1, #skyTrail do
        local rec = skyTrail[i]
        rec.frames = rec.frames - 1
        if rec.frames <= 0 then
            FxCancel(rec.id)
        else
            keep[#keep + 1] = rec
        end
    end
    skyTrail = keep
end
-- 立即取消所有延迟回收的旧天空层
local function FlushSkyTrail()
    for i = 1, #skyTrail do FxCancel(skyTrail[i].id) end
    skyTrail = {}
end
local function LogSky(msg)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth(msg)
    end
end
local function ClearStarFx()
    if #starFx.ids > 0 then
        for i = 1, #starFx.ids do FxCancel(starFx.ids[i]) end
        starFx.ids = {}
    end
    starFx.pos = {}
    starFx.geom = nil
    starFx.shown = nil
end
-- 隐藏天空盒与星星层特效（本来就没有时零开销）
function N.HideSky()
    FlushSkyTrail()
    if skyFx.id ~= nil then
        FxCancel(skyFx.id)
        skyFx.id = nil
    end
    if bloodSkyFx.id ~= nil then
        FxCancel(bloodSkyFx.id)
        bloodSkyFx.id = nil
    end
    bloodSkyFx.cx, bloodSkyFx.cy = nil, nil
    skyFx.key, skyFx.mode = nil, nil
    skyFx.cx, skyFx.cy = nil, nil
    skyFx.layer = 0
    skyFx.startStep = nil
    skyFx.lastFrame, skyFx.lastStep = nil, nil
    ClearStarFx()
end
-- 换局 / 定位：取消并清空天空盒与星星特效缓存
function N.ResetSkyLocal()
    N.HideSky()
end
-- 显示帧：天空/星星用整日循环动画特效持续播放；
-- 只在首次、换维度、几何变化、换局，或显式跳时间（Alt+C 这类档位突变）时重建一次。
-- 不靠显示帧 timeDelta 累计值判断漂移：循环动画由引擎按真实时间自己逐帧改 RGBA，
-- 普通帧脚本零 spawn/cancel（也不受 OnUpdate 调用次数/毫秒单位影响）。
function N.UpdateSky(frame, timeDelta)
    local S = SkyCfg()
    if S ~= nil and S.Enabled == false then
        N.HideSky()
        return
    end
    StepSkyTrail()
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    local cell = (type(GG) == "table") and tonumber(GG.cellSize) or nil
    local cols, rows = 0, 0
    local ox, oy = nil, nil
    if type(GG) == "table" then
        ox, oy = tonumber(GG.originX), tonumber(GG.originY)
        cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    end
    if cell == nil or cell <= 0 or ox == nil or oy == nil or cols < 1 or rows < 1 then
        N.HideSky()
        return
    end
    local w, h = cols * cell, rows * cell
    local cx, cy = ox + w * 0.5, oy + h * 0.5
    local dimKey = SkyDimKey(ViewDim())
    local function SpawnFlat(key, label, file)
        if skyFx.id ~= nil and skyFx.mode == "flat" and skyFx.key == key
            and skyFx.cx == cx and skyFx.cy == cy then
            return true
        end
        local newId = FxSpawn(file or (SKY_FX_PREFIX .. key .. ".lua"), cx, cy)
        if newId ~= nil then
            FlushSkyTrail()
            FxCancel(skyFx.id)
            skyFx.id = newId
            skyFx.key = key
            skyFx.mode = "flat"
            skyFx.cx, skyFx.cy = cx, cy
            skyFx.layer = 0
            skyFx.startStep = nil
            skyFx.lastFrame, skyFx.lastStep = nil, nil
            ClearStarFx()
            LogSky("night sky flat=" .. tostring(label) .. " id=" .. tostring(newId))
            return true
        end
        return false
    end
    -- 下界 / 末地：固定色，只在换维度时生成一次
    if dimKey ~= nil then
        SpawnFlat(DimFixedKey(dimKey), dimKey)
        ClearStarFx()
        return
    end
-- 起床战争：时间冻结在 12:00 正午，天空固定；主题配了固定色就用主题特效，缺失回退白昼色
    if BedwarsFrozen() then
        local themeKey, themeFile = SkyThemeFlat()
        if themeKey ~= nil and SpawnFlat(themeKey, themeKey, themeFile) then return end
        SpawnFlat("day", "bedwars_noon")
        return
    end
    -- 静态色阶天空：同色不重生成（消除每 5 游戏分钟一次的无谓重建闪烁），跨色档时先建新再删旧
    local hNow = ClockHourFloat(frame)
    if hNow == nil then
        SpawnFlat("day", "day")
        return
    end
    local spanSize = tonumber(Num("SkySize", 49152)) or 49152
    local bucket = math.floor((hNow % 24) * 12 + 0.5) % 288
    local rC, gC, bC = SampleClock((bucket % 288) * 24.0 / 288.0)
    local ckey = tostring(math.floor((rC or 120) + 0.5)) .. "_" .. tostring(math.floor((gC or 167) + 0.5)) .. "_" .. tostring(math.floor((bC or 255) + 0.5))
    local key = "skyc_c_" .. ckey
    local needSpawn = (skyFx.mode ~= "anim") or skyFx.key ~= key or skyFx.id == nil or skyFx.size ~= spanSize
    if not needSpawn and (skyFx.cx == nil or math.abs(skyFx.cx - cx) > 64 or math.abs(skyFx.cy - cy) > 64) then
        needSpawn = true
    end
    if needSpawn then
        local file = string.format("effects/mcf_skyc_%02d.lua", SKY_BUCKET_FILE[bucket + 1] or 0)
        local oldId, oldLayer = skyFx.id, skyFx.layer or 0
-- 新层放到与旧层不同的深度层：旧层在前台时新层预建在底层，并存数帧后再回收旧层
        local newLayer = 0
        if oldId ~= nil then newLayer = 1 - oldLayer end
        local newId = FxSpawn(file, cx, cy, newLayer)
        if newId ~= nil then
            if oldId ~= nil then RetireSkyFx(oldId, oldLayer) end
            skyFx.id = newId
            skyFx.key = key
            skyFx.mode = "anim"
            skyFx.cx, skyFx.cy = cx, cy
            skyFx.size = spanSize
            skyFx.layer = newLayer
            skyFx.lastFrame, skyFx.lastStep = frame, bucket
        end
    elseif skyFx.cx ~= nil and (skyFx.cx ~= cx or skyFx.cy ~= cy) then
        if type(SetEffectPosition) == "function" then
            local okM, found = MCF_Invoke(SetEffectPosition, skyFx.id, { x = cx, y = cy, z = skyFx.layer or 0 })
            if not okM or found == false then
                skyFx.id = nil
                skyFx.key = nil
            else
                skyFx.cx, skyFx.cy = cx, cy
            end
        else
            skyFx.cx, skyFx.cy = cx, cy
        end
    end
    -- 星星层：只有主世界渐变天空、开启星星才显示；整日透明动画循环播放，不按透明度档重建
    local starsOn = not (S ~= nil and S.Stars == false)
    if not starsOn then
        ClearStarFx()
        return
    end
    if skyFx.mode ~= "anim" or skyFx.id == nil or skyFx.startStep == nil then return end
    local tile = tonumber(SkyOpt("StarTile")) or SKY_DEFAULTS.StarTile
    if tile < 1 then tile = SKY_DEFAULTS.StarTile end
    local tc = math.ceil(w / tile)
    local tr = math.ceil(h / tile)
    if tc < 1 then tc = 1 end
    if tr < 1 then tr = 1 end
-- 异常超大网格时限制最多 16 块，避免一次生成过多特效
    local maxTiles = 16
    if tc * tr > maxTiles then
        tc = math.min(tc, maxTiles)
        tr = math.min(tr, math.max(1, math.floor(maxTiles / tc)))
    end
    local geom = tostring(ox) .. "|" .. tostring(oy) .. "|" .. tostring(tile) .. "|" .. tostring(tc) .. "|" .. tostring(tr)
    -- 星星：所有日期 / 所有时段复用同一个静态特效文件；白天/黑夜只靠 SetEffectPosition 移出/移入视野，不删建
    local visible = N.StarAlphaFor(frame) > 0
    if starFx.geom ~= geom or #starFx.ids == 0 then
        local newIds, newPos = {}, {}
        local r, c
        for r = 0, tr - 1 do
            for c = 0, tc - 1 do
                local sx = ox + (c + 0.5) * tile
                local sy = oy + (r + 0.5) * tile
                local px, py = sx, sy
                if not visible then
                    px, py = STAR_OFFSCREEN_X, STAR_OFFSCREEN_Y
                end
                local id = FxSpawn(STAR_FX_FILE, px, py)
                if id ~= nil then
                    newIds[#newIds + 1] = id
                    newPos[#newPos + 1] = { x = sx, y = sy }
                end
            end
        end
        if #newIds > 0 then
            for i = 1, #starFx.ids do FxCancel(starFx.ids[i]) end
            starFx.ids = newIds
            starFx.pos = newPos
            starFx.geom = geom
            starFx.shown = visible
            LogSky("night star reuse tiles=" .. tostring(#newIds) .. " visible=" .. tostring(visible))
        end
    elseif starFx.shown ~= visible then
        local moved = false
        if type(SetEffectPosition) == "function" then
            moved = true
            for i = 1, #starFx.ids do
                local p = starFx.pos[i]
                local tx, ty = STAR_OFFSCREEN_X, STAR_OFFSCREEN_Y
                if visible and p ~= nil then
                    tx, ty = p.x, p.y
                end
                local ok, found = MCF_Invoke(SetEffectPosition, starFx.ids[i], { x = tx, y = ty, z = 0 })
                if not ok or found == false then
                    moved = false
                    break
                end
            end
        end
        if moved then
            starFx.shown = visible
        else
            ClearStarFx()
        end
    end
end
-- 读当前相机视图（中心 + 缩放或视野跨度）；不可用返回 nil
local function ReadCameraView()
    if type(GetCamera) ~= "function" then return nil end
    local ok, cam = MCF_Invoke(GetCamera)
    if not ok or type(cam) ~= "table" then return nil end
    local minX, maxX = tonumber(cam.MinX), tonumber(cam.MaxX)
    local minY, maxY = tonumber(cam.MinY), tonumber(cam.MaxY)
    if minX == nil or maxX == nil or minY == nil or maxY == nil then return nil end
    if minX ~= minX or maxX ~= maxX or minY ~= minY or maxY ~= maxY then return nil end
    local span = maxX - minX
    local spanY = maxY - minY
    if span <= 0.0001 or spanY <= 0.0001 then return nil end
    local zoom = tonumber(cam.Zoom)
    if zoom == nil or zoom <= 0 then zoom = span end
    return { cx = (minX + maxX) * 0.5, cy = (minY + maxY) * 0.5, zoom = zoom,
        minX = minX, maxX = maxX, minY = minY, maxY = maxY, spanX = span, spanY = spanY }
end
-- ===== 太阳 / 月亮圆缺 / 晨昏霞光（引擎特效层，跟随镜头视野的弧线） =====
local CEL_DEFAULTS = {
    Enabled = true,
    LayerZ = -960,
    MoonLayerZ = -962,
    GlowLayerZ = -912,
    SunSize = 384,
    MoonSize = 336,
    SmallSunSize = 192,
    SmallMoonSize = 168,
    LargeSunSize = 576,
    LargeMoonSize = 504,
    SmallMaxSpan = 3000,
    LargeMinSpan = 5500,
    TierHysteresis = 0.10,
    GlowWidth = 6144,
    ArcWidth = 0.72,
    ArcApex = 0.20,
    ArcHorizon = 0.44,
    MoveEpsilon = 0.5,
    GlowLevels = 5,
    BloodLayerZ = -962,
    BloodGlowLayerZ = -960,
    BloodGlowScale = 1.8,
    BloodMoonPhase = 4,
}
local GLOW_FX_FMT = "effects/mcf_night_glow_%02d.lua"
-- 日/月按小(s)/中(m)/大(l)三档预烘焙特效（太阳 2 种配色 + 月亮 8 相 = 10 种贴图 × 3 档 = 30 个文件），
-- 同一档内位置由 SetEffectPosition 更新，只有缩放跨档才切文件。
local sunFx = { id = nil, file = nil, x = nil, y = nil }
local moonFx = { id = nil, file = nil, x = nil, y = nil }
local glowFx = { id = nil, file = nil, x = nil, y = nil }
local bloodGlowFx = { id = nil, file = nil, x = nil, y = nil } -- 血月光晕（红日外圈泛光）
-- 当前选中的日月大小档位（"s" / "m" / "l"），带滞回防抖
local celSizeTier = nil
-- 日月兜底亮区采样时的相机矩形
local function CelCfg()
    if type(C.Celestial) == "table" then return C.Celestial end
    return nil
end
local function CelOpt(key)
    local cfg = CelCfg()
    if cfg ~= nil and cfg[key] ~= nil then return cfg[key] end
    return CEL_DEFAULTS[key]
end
local function CancelRec(rec)
    if rec == nil then return end
    if rec.id ~= nil then FxCancel(rec.id) end
    rec.id, rec.file, rec.x, rec.y = nil, nil, nil, nil
end
local function CelShow(rec, file, x, y)
    local eps = tonumber(CelOpt("MoveEpsilon")) or CEL_DEFAULTS.MoveEpsilon
    if eps < 0 then eps = 0 end
    -- 换文件（晨昏配色 / 月相 / 缩放档）：先建新特效再取消旧特效，避免切换瞬间闪空
    if rec.id ~= nil and rec.file ~= file then
        local id = FxSpawn(file, x, y)
        if id ~= nil then
            FxCancel(rec.id)
            rec.id, rec.file, rec.x, rec.y = id, file, x, y
        end
        return
    end
    if rec.id == nil then
        local id = FxSpawn(file, x, y)
        if id ~= nil then
            rec.id, rec.file, rec.x, rec.y = id, file, x, y
        end
        return
    end
    if rec.x == nil or rec.y == nil or math.abs(x - rec.x) > eps or math.abs(y - rec.y) > eps then
        if type(SetEffectPosition) == "function" then
            local ok, found = MCF_Invoke(SetEffectPosition, rec.id, { x = x, y = y, z = 0 })
            if not ok or found == false then
                CancelRec(rec)
                return
            end
        end
        rec.x, rec.y = x, y
    end
end
-- 隐藏太阳 / 月亮 / 霞光
function N.HideCelestials()
    CancelRec(sunFx)
    CancelRec(moonFx)
    CancelRec(glowFx)
    CancelRec(bloodGlowFx)
    celSizeTier = nil
end
-- 换局 / 定位：取消日月特效缓存
function N.ResetCelestialLocal()
    N.HideCelestials()
end
-- 按相机视野宽度选日月大小档：视野小(拉近)用小档，视野大(拉远)用大档；跨边界留滞回
local function CelTierForView(v)
    local span = (type(v) == "table") and tonumber(v.spanX) or nil
    if span == nil or span <= 0 then return celSizeTier or "m" end
    local smallMax = tonumber(CelOpt("SmallMaxSpan")) or CEL_DEFAULTS.SmallMaxSpan
    local largeMin = tonumber(CelOpt("LargeMinSpan")) or CEL_DEFAULTS.LargeMinSpan
    local hyst = tonumber(CelOpt("TierHysteresis")) or CEL_DEFAULTS.TierHysteresis
    if hyst < 0 then hyst = 0 elseif hyst > 0.5 then hyst = 0.5 end
    if largeMin < smallMax then largeMin = smallMax end
    local cur = celSizeTier
    local pick = nil
    if cur == "s" then
        if span <= smallMax * (1 + hyst) then pick = "s" end
    elseif cur == "l" then
        if span >= largeMin * (1 - hyst) then pick = "l" end
    elseif cur == "m" then
        if span >= smallMax * (1 - hyst) and span <= largeMin * (1 + hyst) then pick = "m" end
    end
    if pick == nil then
        if span <= smallMax then pick = "s"
        elseif span >= largeMin then pick = "l"
        else pick = "m" end
    end
    celSizeTier = pick
    return pick
end
-- 某档位对应的太阳 / 月亮世界边长
local function CelSizeForTier(tier)
    if tier == "s" then
        return tonumber(CelOpt("SmallSunSize")) or CEL_DEFAULTS.SmallSunSize,
            tonumber(CelOpt("SmallMoonSize")) or CEL_DEFAULTS.SmallMoonSize
    elseif tier == "l" then
        return tonumber(CelOpt("LargeSunSize")) or CEL_DEFAULTS.LargeSunSize,
            tonumber(CelOpt("LargeMoonSize")) or CEL_DEFAULTS.LargeMoonSize
    end
    return tonumber(CelOpt("SunSize")) or CEL_DEFAULTS.SunSize,
        tonumber(CelOpt("MoonSize")) or CEL_DEFAULTS.MoonSize
end
local function CelSunFile(warm, tier)
    local t = tier or "m"
    if warm then
        return "effects/mcf_night_sun_warm_" .. t .. ".lua"
    end
    return "effects/mcf_night_sun_day_" .. t .. ".lua"
end
-- 血月阶段检测：仅读取共享阶段，非血月模式或未处于血月阶段返回 false
BloodmoonActive = function()
    local B = (type(Grid) == "table") and Grid.Bloodmoon or nil
    if type(B) ~= "table" or type(B.Shared) ~= "function" then return false end
    local ok, st = pcall(B.Shared, false)
    return ok and type(st) == "table" and st.phase == "bloodmoon" and st.finished ~= true
end
-- 血月月相特效路径：独立月相血月纹理 moon_blood_XX.png，按小/中/大档切换文件
local function CelBloodMoonFile(phase, tier)
    return string.format("effects/mcf_night_moon_blood_%02d_%s.lua", phase, tier or "m")
end
-- 血月光晕特效路径：红月外圈红色泛光，按小/中/大档切换文件
local function CelBloodGlowFile(tier)
    return "effects/mcf_night_bloodglow_" .. (tier or "m") .. ".lua"
end
local function CelMoonFile(phase, tier)
    return string.format("effects/mcf_night_moon_%02d_%s.lua", phase, tier or "m")
end
-- 当前相机的天空矩形；读不到相机时退回网格范围
local function CelestialView()
    local v = ReadCameraView()
    if v ~= nil then return v end
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return nil end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return nil end
    local w, h = cols * cell, rows * cell
    return { cx = gx + w * 0.5, cy = gy + h * 0.5, spanX = w, spanY = h,
        minX = gx, maxX = gx + w, minY = gy, maxY = gy + h, zoom = w }
end
-- 清晨 / 黄昏的霞光强度（0-1，6:00 与 18:00 最强）
local function DawnDuskGlow(h)
    local function tri(a, peak, c)
        if h < a or h > c then return 0 end
        if h <= peak then
            if peak <= a then return 0 end
            return (h - a) / (peak - a)
        end
        if c <= peak then return 0 end
        return (c - h) / (c - peak)
    end
    local k = tri(5.0, 6.0, 7.5)
    local k2 = tri(16.5, 18.0, 19.5)
    if k2 > k then k = k2 end
    if k < 0 then k = 0 elseif k > 1 then k = 1 end
    return k
end
-- 血月红色夜空：在天空底色之上叠一层红色渐变，只在血月阶段显示
function N.UpdateBloodSky()
    local blood = (BloodmoonActive ~= nil and BloodmoonActive() == true)
    local frame = (type(data) == "table") and tonumber(data.mcfFrame) or nil
    local alpha = (frame ~= nil) and N.AlphaFor(frame) or 0
    if not blood or C.Enabled == false or alpha <= 0 then
        if bloodSkyFx.id ~= nil then FxCancel(bloodSkyFx.id) end
        bloodSkyFx.id, bloodSkyFx.cx, bloodSkyFx.cy = nil, nil, nil
        return
    end
    local GG = (type(Grid) == "table") and Grid.Grid or nil
    if type(GG) ~= "table" then return end
    local cell = tonumber(GG.cellSize) or 0
    local gx, gy = tonumber(GG.originX), tonumber(GG.originY)
    local cols, rows = tonumber(GG.columns) or 0, tonumber(GG.rows) or 0
    if cell <= 0 or gx == nil or gy == nil or cols < 1 or rows < 1 then return end
    local cx, cy = gx + cols * cell * 0.5, gy + rows * cell * 0.5
    if bloodSkyFx.id ~= nil and bloodSkyFx.cx == cx and bloodSkyFx.cy == cy then return end
    local id = FxSpawn(BLOOD_SKY_FILE, cx, cy)
    if id ~= nil then
        FxCancel(bloodSkyFx.id)
        bloodSkyFx.id, bloodSkyFx.cx, bloodSkyFx.cy = id, cx, cy
    end
end
-- 显示帧：按当前小时 / 相机视野 / 月相摆放太阳、月亮与晨昏霞光
function N.UpdateCelestials(frame)
    if CelOpt("Enabled") == false then
        N.HideCelestials()
        return
    end
    if ViewDim() ~= 0 then
        N.HideCelestials()
        return
    end
    local h = ClockHourFloat(frame)
    local v = CelestialView()
    if h == nil or v == nil then
        N.HideCelestials()
        return
    end
    local aw = tonumber(CelOpt("ArcWidth")) or CEL_DEFAULTS.ArcWidth
    if aw < 0 then aw = 0 elseif aw > 1 then aw = 1 end
    local apex = tonumber(CelOpt("ArcApex")) or CEL_DEFAULTS.ArcApex
    local horizon = tonumber(CelOpt("ArcHorizon")) or CEL_DEFAULTS.ArcHorizon
    if apex < 0 then apex = 0 end
    if horizon > 1 then horizon = 1 end
    if horizon < apex then horizon = apex end
    local horizonY = v.minY + v.spanY * horizon
    local apexY = v.minY + v.spanY * apex
-- 按当前镜头视野选小/中/大档：贴图世界尺寸随档位变化，弧线留边用当前档实际尺寸
    local tier = CelTierForView(v)
    local sunSize, moonSize = CelSizeForTier(tier)
    local half = math.max(sunSize, moonSize) * 0.5
    if half < 0 then half = 0 end
    local pad = math.min(v.spanX, v.spanY) * 0.015
    if pad < 4 then pad = 4 end
    local topLimit = v.minY + half + pad
    local bottomLimit = v.maxY - half - pad
    if apexY < topLimit then apexY = topLimit end
    if horizonY > bottomLimit then horizonY = bottomLimit end
    if horizonY < apexY then horizonY = apexY end
    local halfSpanX = v.spanX * aw * 0.5
    local maxHalfX = v.spanX * 0.5 - half - pad
    if maxHalfX < 0 then maxHalfX = 0 end
    if halfSpanX > maxHalfX then halfSpanX = maxHalfX end
    local arcH = horizonY - apexY
    if arcH < 0 then arcH = 0 end
    local function ArcPoint(u)
        if u < 0 then u = 0 elseif u > 1 then u = 1 end
        local x = v.cx + halfSpanX * (2 * u - 1)
        local y = horizonY - arcH * math.sin(math.pi * u)
        return x, y
    end
    -- 血月红月弧线：18:00 -> 06:00 全夜按 12 小时弧推进，06:00 红月落山即切回白天
    local blood = (CelOpt("BloodSun") ~= false) and BloodmoonActive()
    if blood then
        CancelRec(sunFx)
        CancelRec(glowFx)
        local u = (h >= 18) and ((h - 18) / 12) or ((h + 6) / 12)
        local bx, by = ArcPoint(u)
        local bloodPhase = math.floor(tonumber(CelOpt("BloodMoonPhase")) or 4)
        if bloodPhase < 0 or bloodPhase > 7 then bloodPhase = 4 end
        if h >= 18 or h < 6.0 then
            CelShow(moonFx, CelBloodMoonFile(bloodPhase, tier), bx, by)
            CelShow(bloodGlowFx, CelBloodGlowFile(tier), bx, by)
        else
            -- 过渡段 06:00 红月沉下地平线后立即交棒给普通暖橙太阳，避免双球同框或突切
            CancelRec(moonFx)
            CancelRec(bloodGlowFx)
            local sx, sy = ArcPoint((h - 6) / 12)
            CelShow(sunFx, CelSunFile(h < 7.0, tier), sx, sy)
            local gk = DawnDuskGlow(h)
            if gk > 0.12 then
                local lv = math.max(1, math.min(5, math.ceil(gk * 5)))
                CelShow(glowFx, string.format(GLOW_FX_FMT, lv), v.cx, horizonY)
            end
        end
    else
        CancelRec(bloodGlowFx)
        -- 太阳：06:00 升起，18:00 落下；清晨 / 傍晚换暖橙贴图
        if h >= 6 and h <= 18 then
            local sx, sy = ArcPoint((h - 6) / 12)
            local warm = (h < 7.0) or (h > 17.0)
            CelShow(sunFx, CelSunFile(warm, tier), sx, sy)
        else
            CancelRec(sunFx)
        end
        -- 月亮：18:00 升起，06:00 落下；按当天随机月相换圆缺贴图
        if h >= 18 or h < 6 then
            local u = (h >= 18) and ((h - 18) / 12) or ((h + 6) / 12)
            local mx, my = ArcPoint(u)
            local phase = N.MoonPhaseFor(frame)
            CelShow(moonFx, CelMoonFile(phase, tier), mx, my)
        else
            CancelRec(moonFx)
        end
    end
    -- 晨昏霞光：血月阶段隐藏（避免和血日光晕叠成第二个红月）
    if blood then
        CancelRec(glowFx)
    else
        local gk = DawnDuskGlow(h)
        if gk > 0.12 then
            local levels = math.floor(tonumber(CelOpt("GlowLevels")) or CEL_DEFAULTS.GlowLevels)
            if levels < 1 then levels = 1 elseif levels > 5 then levels = 5 end
            local lv = math.ceil(gk * levels)
            if lv < 1 then lv = 1 elseif lv > levels then lv = levels end
            CelShow(glowFx, string.format(GLOW_FX_FMT, lv), v.cx, horizonY)
        else
            CancelRec(glowFx)
        end
    end
end
-- 显示帧（本机渲染）：算透明度 → 画 / 更新黑幕矩形与调试光镂空
function N.OnDrawFrame(timeDelta)
-- 每次脚本装载首帧清一次旧版本残留控件（旧天空 / 星星 / 主脚本黑幕）
    if not legacyCleaned then N.CleanupLegacyControls() end
    if C.Enabled == false then
        N.HideSky()
        N.HideCelestials()
        HideClock()
        return
    end
-- 不在对局（菜单 / 物理循环还没跑）不画
    if type(MCF) ~= "table" or MCF.lastFrame == nil then
        N.HideSky()
        N.HideCelestials()
        HideClock()
        return
    end
-- 加载界面开着（且玩家没主动隐藏）时不压黑，避免盖住菜单
    if type(Grid) == "table" then
        local Load = Grid.Load
        if type(Load) == "table" and Load.shown == true
            and Load.userHidden ~= true and Load.timeoutHidden ~= true then
            HideClock()
            return
        end
    end
    if type(data) ~= "table" then
        N.HideSky()
        N.HideCelestials()
        HideClock()
        return
    end
    local frame = tonumber(data.mcfFrame)
    if frame == nil then
        N.HideSky()
        N.HideCelestials()
        HideClock()
        return
    end
    UpdateClock(frame)
-- 天空盒 / 日月：每个显示帧按 24 小时相位、镜头视野与月相刷新（稳态零多余引擎调用）
    N.UpdateSky(frame, timeDelta)
    N.UpdateBloodSky()
    N.UpdateCelestials(frame)
end
