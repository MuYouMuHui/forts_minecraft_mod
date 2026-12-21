-- 画质档位、自动调档、全屏滑条界面与模组设置右侧按钮
Grid = Grid or {}
Grid.Graphics = Grid.Graphics or {}
local G = Grid.Graphics
local Cfg = Grid.QualityConfig or {}
local UI = G.ui or {}
G.ui = UI
local PANEL_NAME = "MCF_GFX_MODAL"
local CARD_NAME = "MCF_GFX_CARD"
local BTN_NAME = "MCF_GFX_OPEN"
local CLOSE_NAME = "MCF_GFX_CLOSE"
local TITLE_NAME = "MCF_GFX_TITLE"
local SUB_NAME = "MCF_GFX_SUB"
local STATUS1_NAME = "MCF_GFX_STATUS1"
local STATUS2_NAME = "MCF_GFX_STATUS2"
local AUTOHINT_NAME = "MCF_GFX_AUTOHINT"
local HINT_NAME = "MCF_GFX_HINT"
local TRACK_NAME = "MCF_GFX_TRACK"
local FILL_NAME = "MCF_GFX_FILL"
local KNOB_NAME = "MCF_GFX_KNOB"
local CHILD_NAMES = {
    TITLE_NAME, SUB_NAME, STATUS1_NAME, STATUS2_NAME, AUTOHINT_NAME, HINT_NAME,
    TRACK_NAME, FILL_NAME, KNOB_NAME, CLOSE_NAME,
    "MCF_GFX_L1", "MCF_GFX_L2", "MCF_GFX_L3", "MCF_GFX_L4", "MCF_GFX_L5",
}
local PRESET_NAMES = { [0] = "Auto", [1] = "Low", [2] = "Medium", [3] = "High", [4] = "Ultra" }
local FALLBACK_PRESETS = {
    [1] = { key = "Low", caveBg = false, nightMask = false, lod = false, barInterval = 15 },
    [2] = { key = "Medium", caveBg = true, nightMask = false, lod = false, barInterval = 12 },
    [3] = { key = "High", caveBg = true, nightMask = true, lod = false, barInterval = 10 },
    [4] = { key = "Ultra", caveBg = true, nightMask = false, lod = false, barInterval = 5 },
}
-- 中 / 英 / 俄三语界面文本
local STRINGS = {
    Chinese = {
        button = "画质设置",
        title = "画质设置",
        subtitle = "拖动滑条选择画质档位（默认自动）",
        autoHint = "自动档：每 25 个物理帧按 OnUpdate / OnDraw 平均延迟调档",
        current = "当前档位：",
        active = "实际生效：",
        caveBg = "方块背景",
        nightMask = "夜晚黑幕",
        lod = "LOD 技术",
        barTrack = "血条名称跟踪",
        frames = "帧",
        on = "开",
        off = "关",
        close = "关闭",
        hint = "Esc 或点击卡片外关闭",
        preset0 = "自动",
        preset1 = "低",
        preset2 = "中",
        preset3 = "高",
        preset4 = "最高",
    },
    English = {
        button = "Graphics",
        title = "Graphics Quality",
        subtitle = "Drag the slider to choose quality (default Auto)",
        autoHint = "Auto: checks every 25 physics frames using OnUpdate / OnDraw average latency",
        current = "Current: ",
        active = "Active: ",
        caveBg = "Cave background",
        nightMask = "Night mask",
        lod = "LOD",
        barTrack = "Name/bar tracking",
        frames = "frames",
        on = "On",
        off = "Off",
        close = "Close",
        hint = "Esc or click outside to close",
        preset0 = "Auto",
        preset1 = "Low",
        preset2 = "Medium",
        preset3 = "High",
        preset4 = "Ultra",
    },
    Russian = {
        button = "Графика",
        title = "Качество графики",
        subtitle = "Перетащите ползунок, чтобы выбрать качество (по умолчанию Авто)",
        autoHint = "Авто: проверка каждые 25 физ. кадров по средней задержке OnUpdate / OnDraw",
        current = "Текущий режим: ",
        active = "Активно: ",
        caveBg = "Фон пещер",
        nightMask = "Ночная маска",
        lod = "LOD",
        barTrack = "Отслеживание полос",
        frames = "кадр.",
        on = "Вкл",
        off = "Выкл",
        close = "Закрыть",
        hint = "Esc или клик вне окна — закрыть",
        preset0 = "Авто",
        preset1 = "Низк.",
        preset2 = "Средн.",
        preset3 = "Высок.",
        preset4 = "Макс.",
    },
}
-- 数值读取（带范围裁剪）
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 当前语言归一化到三语表键
local function PickLang()
    local raw = nil
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        raw = MCF_Language.current
    elseif type(Language) == "function" then
        local ok, v = MCF_Invoke(Language)
        if ok and type(v) == "string" then raw = v end
    end
    if type(raw) == "string" then
        local lower = string.lower(raw)
        if lower == "chinese" or lower == "schinese" or lower == "zh" or string.find(lower, "chin", 1, true) ~= nil then
            return "Chinese"
        end
        if lower == "russian" or lower == "ru" or lower == "ru_ru" or lower == "rus" or string.find(lower, "рус", 1, true) ~= nil then
            return "Russian"
        end
    end
    return "English"
end
-- 取三语文本，未知键回落英文
local function T(key)
    local tab = STRINGS[PickLang()] or STRINGS.English
    local v = tab[key]
    if v == nil then v = STRINGS.English[key] end
    return v or tostring(key)
end
-- 普通 Log 输出（仅英文 ASCII，供用户检查自动档调档）
local function QLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Quality] " .. tostring(msg))
    end
end
-- 创建颜色对象（失败时退回普通表）
local function Col(r, g, b, a)
    if type(Colour) == "function" then
        local ok, c = MCF_Invoke(Colour, r, g, b, a or 255)
        if ok and c ~= nil then return c end
    end
    return { r = r, g = g, b = b, a = a or 255 }
end
-- 设置控件颜色
local function SetCol(parent, name, r, g, b, a)
    if type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, parent, name, Col(r, g, b, a))
    end
end
-- 构造相对坐标向量
local function RelPos(x, y)
    if type(Vec3) == "function" then
        local ok, v = MCF_Invoke(Vec3, x, y)
        if ok and v ~= nil then return v end
    end
    return { x = x, y = y }
end
-- 取画质档位配置
local function PresetOf(index)
    local list = (type(Cfg.Presets) == "table") and Cfg.Presets or FALLBACK_PRESETS
    return list[index] or FALLBACK_PRESETS[index] or FALLBACK_PRESETS[2]
end
-- 取真实屏幕尺寸（读不到时兜底 1600x900）
local function ScreenSize()
    if type(MCF_ScreenSize) == "function" then
        local ok, w, h = MCF_Invoke(MCF_ScreenSize)
        if ok and tonumber(w) ~= nil and tonumber(h) ~= nil then
            return math.floor(tonumber(w)), math.floor(tonumber(h))
        end
    end
    return 1600, 900
end
-- 取鼠标屏幕坐标（读取前切到屏幕控件帧并还原）
local function GetMouse()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local prev = nil
    if type(GetControlFrame) == "function" then
        local ok, v = MCF_Invoke(GetControlFrame)
        if ok then prev = v end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local ok, pos = MCF_Invoke(GetMousePos)
    if prev ~= nil and type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, prev) end
    if ok and type(pos) == "table" then
        local x = tonumber(pos.x or pos.X or pos[1])
        local y = tonumber(pos.y or pos.Y or pos[2])
        if x ~= nil and y ~= nil then return x, y end
    end
    return nil, nil
end
-- 运行时状态
G.selected = 0          -- 玩家选择：0 自动 / 1 低 / 2 中 / 3 高 / 4 最高
G.applied = nil         -- 当前实际应用的档位 1..4
G.autoChoice = nil      -- 自动档最近选择的档位
G.nextCheckFrame = nil  -- 下次自动检查的物理帧
G.worldSynced = false   -- 世界模块画质开关是否已同步
G.lastSyncFrame = nil   -- 上次尝试同步世界模块的物理帧
G.lastNote = { onupdate = nil, ondraw = nil } -- OnUpdate / OnDraw 上次进入时间
G.samples = {
    onupdate = { sum = 0, count = 0, next = 1, items = {} },
    ondraw = { sum = 0, count = 0, next = 1, items = {} },
}
UI.open = false
UI.panelBuilt = false
UI.dragging = false
UI.leftDown = false
UI.button = false
UI.buttonLang = nil
UI.lang = nil
UI.textCache = {}
UI.stepNames = {}
-- 清空 OnUpdate / OnDraw 帧间隔样本
local function ResetSamples()
    local names = { "onupdate", "ondraw" }
    local i
    for i = 1, #names do
        local win = G.samples[names[i]]
        win.sum = 0
        win.count = 0
        win.next = 1
        win.items = {}
        G.lastNote[names[i]] = nil
    end
end
-- 记录一次显示回调进入时间，并累计相邻进入间隔（毫秒）
function G.NoteDisplay(name, timeValue)
    if (Cfg.Enabled == false) or G.selected ~= 0 then return end
    if MCF == nil or MCF.lastFrame == nil then return end
    if type(Grid.Load) == "table" and Grid.Load.shown == true then return end
    local win = G.samples[name]
    if win == nil then return end
    local now = tonumber(timeValue)
    if now == nil and type(GetRealTime) == "function" then
        local ok, v = MCF_Invoke(GetRealTime)
        if ok then now = tonumber(v) end
    end
    if now == nil then return end
    local last = G.lastNote[name]
    G.lastNote[name] = now
    if last == nil then return end
    local ms = (now - last) * 1000
    if ms <= 0 then return end
    local maxMs = Num(Cfg.MaxSampleMs, 1000, 50, 60000)
    if ms > maxMs then return end
    local cap = math.floor(Num(Cfg.SampleWindow, 120, 5, 2000))
    if win.count < cap then
        win.count = win.count + 1
        win.items[win.count] = ms
        win.sum = win.sum + ms
    else
        local idx = win.next
        local old = win.items[idx] or 0
        win.sum = win.sum - old + ms
        win.items[idx] = ms
        idx = idx + 1
        if idx > cap then idx = 1 end
        win.next = idx
    end
end
-- 取某项滚动窗口的平均帧间隔与样本数
local function AvgOf(name)
    local win = G.samples[name]
    if win == nil or win.count <= 0 then return nil, 0 end
    return win.sum / win.count, win.count
end
-- 同步画质开关到世界模块；返回是否成功送达
local function SendWorld(flags)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return false end
    local okTarget, target = pcall(MCF_Target, "_mcf_world")
    if not okTarget or type(target) ~= "string" or target == "" then return false end
    local args = {
        flags.caveBg == true and 1 or 0,
        flags.nightMask == true and 1 or 0,
        flags.lod == true and 1 or 0,
    }
    local ok, res = pcall(MCF_CallScript, target, -1, "mcf_blocks_set_quality", args, nil)
    return ok and res ~= nil and res ~= false
end
-- 给血条模块设置物理帧跟踪间隔
local function SetBarInterval(interval)
    local WB = (type(MCFPlayers) == "table") and MCFPlayers.WorldBar or nil
    if type(WB) == "table" and type(WB.SetSampleInterval) == "function" then
        local ok, res = MCF_Invoke(WB.SetSampleInterval, interval)
        return ok == true and res ~= nil
    end
    return false
end
local RefreshUI, CloseUI, OpenUI, DestroyButton, UpdateButton, PollDrag
-- 应用一个具体画质档位（1..4）
local function ApplyConcrete(concrete, source, frame)
    concrete = math.floor(Num(concrete, 2, 1, 4) + 0.5)
    local flags = PresetOf(concrete)
    G.applied = concrete
    if G.selected == 0 then G.autoChoice = concrete end
    local barOk = SetBarInterval(flags.barInterval)
    G.barSynced = barOk
    local synced = SendWorld(flags)
    G.worldSynced = synced
    G.lastSyncFrame = tonumber(frame)
    QLog(string.format("apply preset=%s caveBg=%d nightMask=%d lod=%d barInterval=%d world=%s source=%s frame=%s",
        PRESET_NAMES[concrete] or tostring(concrete),
        flags.caveBg == true and 1 or 0,
        flags.nightMask == true and 1 or 0,
        flags.lod == true and 1 or 0,
        tonumber(flags.barInterval) or 15,
        synced and "ok" or "pending",
        tostring(source or "manual"),
        tostring(frame)))
    if UI.open then RefreshUI() end
    return true
end
-- 世界模块 / 血条模块未同步成功时定期重试
local function SyncPending(frame)
    local f = tonumber(frame) or 0
    if G.applied == nil then return end
    local flags = PresetOf(G.applied)
    if G.barSynced ~= true then
        G.barSynced = SetBarInterval(flags.barInterval)
    end
    if G.worldSynced ~= true then
        if G.lastSyncFrame == nil or (f - G.lastSyncFrame) >= 10 then
            G.worldSynced = SendWorld(flags)
            G.lastSyncFrame = f
        end
    end
end
-- 取按钮父级 / 当前悬停与布局信息
local function MSFPanelOpen()
    local bridge = rawget(_G, "MCF_MSF")
    if type(bridge) == "table" and type(bridge.PanelOpen) == "function" then
        local ok, open = MCF_Invoke(bridge.PanelOpen)
        return ok and open == true
    end
    return false
end
-- 加载是否完成且已拿到操控人物
local function GameLoaded()
    if MCF == nil or MCF.lastFrame == nil then return false end
    if type(Grid) == "table" and type(Grid.Load) == "table" and Grid.Load.shown == true then
        return false
    end
    if type(MCFActors) == "table" then
        if type(MCFActors.State) == "table" and MCFActors.State.controlled ~= nil then return true end
        if type(MCFActors.GetControlled) == "function" then
            local ok, actor = MCF_Invoke(MCFActors.GetControlled)
            if ok and actor ~= nil then return true end
        end
    end
    return false
end
-- 计算“模组设置”按钮右侧的位置与尺寸
local function MeasureButtonRect()
    local uic = (type(Cfg.UI) == "table") and Cfg.UI or {}
    local gap = Num(uic.ButtonGap, 8, 1, 200)
    local fallbackX = Num(uic.FallbackToggleX, 328, 0, 10000) + Num(uic.FallbackToggleW, 104, 1, 10000) + gap
    local x = fallbackX
    local y = Num(uic.FallbackToggleY, 10, 0, 10000)
    local w = Num(uic.ButtonWidth, 104, 40, 500)
    local h = Num(uic.ButtonHeight, 28, 16, 200)
    local prev = nil
    if type(GetControlFrame) == "function" then
        local ok, v = MCF_Invoke(GetControlFrame)
        if ok then prev = v end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    if type(ControlExists) == "function" then
        local okE, exists = MCF_Invoke(ControlExists, "HUD", "MSF_Toggle")
        if okE and exists == true then
            local okP, pos = MCF_Invoke(GetControlAbsolutePos, "HUD", "MSF_Toggle")
            local okS, size = MCF_Invoke(GetControlSize, "HUD", "MSF_Toggle")
            if okP and type(pos) == "table" and okS and type(size) == "table" then
                local px = tonumber(pos.x)
                local py = tonumber(pos.y)
                local sw = tonumber(size.x)
                local sh = tonumber(size.y)
                if px ~= nil and py ~= nil and sw ~= nil and sw > 0 then
                    x = math.floor(px + sw + gap)
                    y = math.floor(py)
                    w = math.floor(sw)
                    if sh ~= nil and sh > 0 then h = math.floor(sh) end
                end
            end
        end
    end
    if prev ~= nil and type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, prev) end
    return x, y, w, h
end
-- 删除控件（存在才删）
local function SafeDelete(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, parent, name)
        if not ok or exists ~= true then return end
    end
    MCF_Invoke(DeleteControl, parent, name)
end
-- 创建文字控件（失败返回 false）
local function AddText(parent, name, text, style)
    if type(AddTextControl) ~= "function" then return false end
    local ok = MCF_Invoke(AddTextControl, parent, name, text or "",
        ANCHOR_TOP_LEFT or 0, { x = 0, y = 0, z = 2 }, false, style or "Normal")
    return ok ~= false
end
-- 创建纯色矩形子控件
local function AddBox(parent, name, x, y, w, h, z, r, g, b, a)
    if type(AddSpriteControl) ~= "function" then return false end
    local ok = MCF_Invoke(AddSpriteControl, parent, name, "MCF_GRID_TEX",
        ANCHOR_TOP_LEFT or 0, { x = w, y = h, z = 0 }, { x = x, y = y, z = z or 1 }, false)
    if ok == false then return false end
    SetCol(parent, name, r, g, b, a)
    return true
end
-- 控件文字缓存更新
local function SetText(parent, name, text)
    text = tostring(text or "")
    if UI.textCache[name] == text then return end
    UI.textCache[name] = text
    if type(SetControlText) == "function" then
        MCF_Invoke(SetControlText, parent, name, text)
    end
end
-- 移动文字控件并使其水平居中于指定坐标
local function CenterOn(parent, name, centerX, y)
    if type(SetControlRelativePos) ~= "function" then return end
    local w = 0
    if type(GetControlSize) == "function" then
        local ok, size = MCF_Invoke(GetControlSize, parent, name)
        if ok and type(size) == "table" then w = tonumber(size.x) or 0 end
    end
    local x = math.floor(centerX - w * 0.5)
    if x < 0 then x = 0 end
    MCF_Invoke(SetControlRelativePos, parent, name, RelPos(x, y))
end
-- 布尔开关的本地化文本
local function BoolText(v)
    if v == true then return T("on") end
    return T("off")
end
-- 刷新全屏画质面板内的文字、档位高亮与滑条位置
RefreshUI = function()
    if not UI.open or not UI.panelBuilt then return end
    local selected = math.floor(Num(G.selected, 0, 0, 4) + 0.5)
    local concrete = selected
    if selected == 0 then concrete = G.applied or G.autoChoice or 2 end
    local flags = PresetOf(concrete)
    local centerX = UI.cardW * 0.5
    SetText(CARD_NAME, TITLE_NAME, T("title"))
    SetText(CARD_NAME, SUB_NAME, T("subtitle"))
    local status1 = T("current") .. T("preset" .. selected)
    if selected == 0 then
        status1 = status1 .. "   |   " .. T("active") .. T("preset" .. concrete)
    end
    SetText(CARD_NAME, STATUS1_NAME, status1)
    local status2 = T("caveBg") .. ": " .. BoolText(flags.caveBg)
        .. "   |   " .. T("nightMask") .. ": " .. BoolText(flags.nightMask)
        .. "   |   " .. T("lod") .. ": " .. BoolText(flags.lod)
        .. "   |   " .. T("barTrack") .. ": " .. tostring(tonumber(flags.barInterval) or 15) .. " " .. T("frames")
    SetText(CARD_NAME, STATUS2_NAME, status2)
    SetText(CARD_NAME, AUTOHINT_NAME, T("autoHint"))
    SetText(CARD_NAME, HINT_NAME, T("hint"))
    SetText(CARD_NAME, CLOSE_NAME, T("close"))
    CenterOn(CARD_NAME, TITLE_NAME, centerX, 22)
    CenterOn(CARD_NAME, SUB_NAME, centerX, 58)
    CenterOn(CARD_NAME, STATUS1_NAME, centerX, 88)
    CenterOn(CARD_NAME, STATUS2_NAME, centerX, 112)
    CenterOn(CARD_NAME, AUTOHINT_NAME, centerX, 246)
    CenterOn(CARD_NAME, HINT_NAME, centerX, 280)
    local i
    for i = 1, 5 do
        local name = UI.stepNames[i]
        if name ~= nil then
            local idx = i - 1
            SetText(CARD_NAME, name, T("preset" .. idx))
            local px = UI.trackX + UI.trackW * (idx / 4)
            CenterOn(CARD_NAME, name, px, UI.trackY + UI.trackH + 22)
            if idx == selected then
                SetCol(CARD_NAME, name, 120, 205, 255, 255)
            else
                SetCol(CARD_NAME, name, 175, 185, 200, 235)
            end
        end
    end
    local pct = tonumber(UI.knobPct)
    if pct == nil then pct = selected / 4 end
    if not UI.dragging then pct = selected / 4 end
    if pct < 0 then pct = 0 elseif pct > 1 then pct = 1 end
    local fillW = math.floor(UI.trackW * pct + 0.5)
    if fillW < 1 then fillW = 1 end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, CARD_NAME, FILL_NAME, { x = fillW, y = UI.trackH, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        local kx = math.floor(UI.trackX + UI.trackW * pct - UI.knobSize * 0.5 + 0.5)
        local ky = math.floor(UI.trackY + (UI.trackH - UI.knobSize) * 0.5 + 0.5)
        MCF_Invoke(SetControlRelativePos, CARD_NAME, KNOB_NAME, RelPos(kx, ky))
    end
end
-- 销毁全屏面板内的全部控件
local function DestroyPanel()
    local i
    for i = 1, #CHILD_NAMES do SafeDelete(CARD_NAME, CHILD_NAMES[i]) end
    SafeDelete(PANEL_NAME, CARD_NAME)
    SafeDelete("", PANEL_NAME)
    UI.panelBuilt = false
    UI.textCache = {}
end
-- 关闭全屏画质面板
CloseUI = function()
    if not UI.open then return end
    UI.open = false
    UI.dragging = false
    UI.leftDown = false
    UI.knobPct = nil
    DestroyPanel()
end
-- 打开全屏画质面板（背景遮罩 + 居中卡片 + 五档滑条）
OpenUI = function()
    if UI.open then return true end
    if Cfg.Enabled == false then return false end
    if type(mcf_players_close_all_panels) == "function" then
        MCF_Invoke(mcf_players_close_all_panels)
    end
    local screenW, screenH = ScreenSize()
    local uic = (type(Cfg.UI) == "table") and Cfg.UI or {}
    local cardW = math.floor(Num(uic.CardWidth, 820, 320, 2000))
    if cardW > screenW - 60 then cardW = math.max(280, screenW - 60) end
    local cardH = math.floor(Num(uic.CardHeight, 360, 260, 2000))
    if cardH > screenH - 40 then cardH = math.max(240, screenH - 40) end
    local cardX = math.floor((screenW - cardW) * 0.5)
    local cardY = math.floor((screenH - cardH) * 0.5)
    local trackH = math.floor(Num(uic.TrackHeight, 18, 8, 80))
    local knobSize = math.floor(Num(uic.KnobSize, 26, 10, 120))
    local margin = 80
    if cardW < 480 then margin = 36 end
    local trackX = margin
    local trackW = cardW - margin * 2
    local trackY = math.floor(cardH * 0.44)
    UI.open = true
    UI.dragging = false
    UI.leftDown = false
    UI.lastDragX = nil
    UI.lang = PickLang()
    UI.cardW, UI.cardH = cardW, cardH
    UI.cardX, UI.cardY = cardX, cardY
    UI.trackX, UI.trackY = trackX, trackY
    UI.trackW, UI.trackH = trackW, trackH
    UI.knobSize = knobSize
    UI.trackAbsX = cardX + trackX
    UI.trackAbsY = cardY + trackY
    UI.knobPct = math.floor(Num(G.selected, 0, 0, 4) + 0.5) / 4
    UI.closeX, UI.closeY = cardW - 116, 18
    UI.closeW, UI.closeH = 96, 28
    UI.stepNames = { "MCF_GFX_L1", "MCF_GFX_L2", "MCF_GFX_L3", "MCF_GFX_L4", "MCF_GFX_L5" }
    UI.textCache = {}
    if not AddBox("", PANEL_NAME, 0, 0, screenW, screenH, 30, 0, 0, 0, 175) then
        UI.open = false
        return false
    end
    if not AddBox(PANEL_NAME, CARD_NAME, cardX, cardY, cardW, cardH, 1, 18, 21, 30, 242) then
        CloseUI()
        return false
    end
    AddText(CARD_NAME, TITLE_NAME, T("title"), "Normal")
    AddText(CARD_NAME, SUB_NAME, T("subtitle"), "Fine")
    AddText(CARD_NAME, STATUS1_NAME, "", "Normal")
    AddText(CARD_NAME, STATUS2_NAME, "", "Fine")
    AddText(CARD_NAME, AUTOHINT_NAME, "", "Fine")
    AddText(CARD_NAME, HINT_NAME, "", "Fine")
    SetCol(CARD_NAME, TITLE_NAME, 240, 244, 255, 255)
    SetCol(CARD_NAME, SUB_NAME, 170, 185, 210, 240)
    SetCol(CARD_NAME, STATUS1_NAME, 255, 222, 120, 255)
    SetCol(CARD_NAME, STATUS2_NAME, 205, 220, 240, 255)
    SetCol(CARD_NAME, AUTOHINT_NAME, 150, 200, 240, 240)
    SetCol(CARD_NAME, HINT_NAME, 150, 158, 175, 220)
    AddBox(CARD_NAME, TRACK_NAME, trackX, trackY, trackW, trackH, 1, 58, 66, 84, 255)
    AddBox(CARD_NAME, FILL_NAME, trackX, trackY, 1, trackH, 1, 70, 160, 255, 255)
    AddBox(CARD_NAME, KNOB_NAME, trackX, trackY, knobSize, knobSize, 2, 238, 245, 255, 255)
    local idx
    for idx = 0, 4 do
        local name = UI.stepNames[idx + 1]
        AddText(CARD_NAME, name, T("preset" .. idx), "Fine")
        SetCol(CARD_NAME, name, 175, 185, 200, 235)
    end
    if type(AddTextButtonControl) == "function" then
        local okBtn = MCF_Invoke(AddTextButtonControl, CARD_NAME, CLOSE_NAME, T("close"),
            ANCHOR_TOP_LEFT or 0, { x = UI.closeX, y = UI.closeY, z = 2 }, false, "Normal")
        if okBtn ~= false then
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, CARD_NAME, CLOSE_NAME, { x = UI.closeW, y = UI.closeH, z = 0 })
            end
            SetCol(CARD_NAME, CLOSE_NAME, 62, 78, 108, 255)
        end
    end
    UI.panelBuilt = true
    RefreshUI()
    return true
end
-- 创建“模组设置”右侧的画质按钮
local function BuildButton()
    DestroyButton()
    if type(AddTextButtonControl) ~= "function" then return false end
    local x, y, w, h = MeasureButtonRect()
    local ok = MCF_Invoke(AddTextButtonControl, "", BTN_NAME, T("button"),
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 30 }, false, "Normal")
    if ok == false then return false end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", BTN_NAME, { x = w, y = h, z = 0 })
    end
    SetCol("", BTN_NAME, 30, 42, 62, 242)
    UI.button = true
    UI.buttonLang = PickLang()
    UI.buttonX, UI.buttonY, UI.buttonW, UI.buttonH = x, y, w, h
    return true
end
-- 移除画质按钮
DestroyButton = function()
    SafeDelete("", BTN_NAME)
    UI.button = false
    UI.buttonLang = nil
end
-- 根据加载状态 / 面板状态刷新画质按钮显隐
UpdateButton = function()
    local show = GameLoaded() and (not UI.open) and (not MSFPanelOpen())
    if show then
        local lang = PickLang()
        if UI.button ~= true or UI.buttonLang ~= lang then
            if not BuildButton() then return end
        end
        if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", BTN_NAME, true) end
    elseif UI.button == true then
        if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", BTN_NAME, false) end
    end
end
-- 鼠标 x 坐标换算为滑条 0..1 比例
local function PctFromX(mx)
    if UI.trackW == nil or UI.trackW <= 0 then return 0 end
    local pct = ((tonumber(mx) or 0) - (UI.trackAbsX or 0)) / UI.trackW
    if pct < 0 then pct = 0 elseif pct > 1 then pct = 1 end
    return pct
end
-- 根据鼠标 x 位置更新最近档位与旋钮位置（拖动中连续跟手）
local function ApplyMouseX(mx, final)
    if not UI.open then return end
    local pct = PctFromX(mx)
    local idx = math.floor(pct * 4 + 0.5)
    if idx < 0 then idx = 0 elseif idx > 4 then idx = 4 end
    if final then
        UI.knobPct = idx / 4
    else
        UI.knobPct = pct
    end
    G.SetPreset(idx, "slider")
    if final then
        UI.knobPct = idx / 4
        RefreshUI()
    end
end
-- 松手 / 点击后旋钮吸附到选中档位
local function SnapKnob()
    if not UI.open then return end
    local idx = math.floor(Num(G.selected, 0, 0, 4) + 0.5)
    UI.knobPct = idx / 4
    RefreshUI()
end
-- 物理帧轮询拖动中的鼠标位置
PollDrag = function()
    if not UI.open or not UI.dragging then return end
    if UI.leftDown ~= true then
        UI.dragging = false
        SnapKnob()
        return
    end
    local mx = GetMouse()
    if mx == nil then return end
    if UI.lastDragX ~= nil and math.abs(mx - UI.lastDragX) < 0.5 then return end
    UI.lastDragX = mx
    ApplyMouseX(mx, false)
end
-- 选择画质档位：0 自动 / 1 低 / 2 中 / 3 高 / 4 最高
function G.SetPreset(index, source)
    index = math.floor(Num(index, 0, 0, 4) + 0.5)
    if G.selected == index then
        if UI.open then RefreshUI() end
        return G.selected
    end
    G.selected = index
    ResetSamples()
    G.nextCheckFrame = nil
    G.autoChoice = nil
    QLog(string.format("select preset=%s mode=%s source=%s",
        PRESET_NAMES[index] or tostring(index),
        index == 0 and "auto" or "manual",
        tostring(source or "ui")))
    if index > 0 then
        ApplyConcrete(index, source or "ui", MCF ~= nil and MCF.lastFrame or nil)
    else
        local base = G.applied
        if base == nil or base < 1 or base > 4 then base = 2 end
        G.autoChoice = base
        if G.applied == nil then
            ApplyConcrete(base, "auto-init", MCF ~= nil and MCF.lastFrame or nil)
        end
    end
    if UI.open then RefreshUI() end
    return G.selected
end
-- 自动档：取 OnUpdate / OnDraw 平均帧间隔，按阈值选择档位并输出 Log
local function AutoCheck(frame)
    local f = tonumber(frame) or 0
    local u, nu = AvgOf("onupdate")
    local d, nd = AvgOf("ondraw")
    if u == nil or d == nil then
        local keep = G.applied or 2
        G.autoChoice = keep
        QLog(string.format("auto check frame=%d OnUpdate=NA OnDraw=NA avg=NA samples=%d/%d keep=%s",
            f, nu, nd, PRESET_NAMES[keep] or tostring(keep)))
        if G.applied == nil then ApplyConcrete(keep, "auto-default", f) end
        return
    end
    local th = (type(Cfg.Thresholds) == "table") and Cfg.Thresholds or {}
    local ultraMax = Num(th.UltraMaxMs, 8.5, 0, 10000)
    local highMax = Num(th.HighMaxMs, 17.0, 0, 10000)
    local mediumMax = Num(th.MediumMaxMs, 34.0, 0, 10000)
    if highMax < ultraMax then highMax = ultraMax end
    if mediumMax < highMax then mediumMax = highMax end
    local avg = (u + d) * 0.5
    local choice = 1
    if avg <= ultraMax then
        choice = 4
    elseif avg <= highMax then
        choice = 3
    elseif avg <= mediumMax then
        choice = 2
    end
    if choice ~= G.applied then
        QLog(string.format("auto check frame=%d OnUpdate=%.2fms OnDraw=%.2fms avg=%.2fms samples=%d/%d -> %s",
            f, u, d, avg, nu, nd, PRESET_NAMES[choice] or tostring(choice)))
        G.autoChoice = choice
        ApplyConcrete(choice, "auto", f)
    else
        QLog(string.format("auto check frame=%d OnUpdate=%.2fms OnDraw=%.2fms avg=%.2fms samples=%d/%d keep=%s",
            f, u, d, avg, nu, nd, PRESET_NAMES[choice] or tostring(choice)))
        G.autoChoice = choice
    end
end
-- 物理帧入口：自动调档、同步世界开关、按钮显隐与拖动轮询
function G.Update(frame)
    if Cfg.Enabled == false then
        if UI.open then CloseUI() end
        if UI.button == true and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", BTN_NAME, false)
        end
        return
    end
    local f = tonumber(frame) or 0
    if not GameLoaded() then
        if UI.open then CloseUI() end
        if UI.button == true and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", BTN_NAME, false)
        end
        return
    end
    if G.selected == 0 and G.applied == nil then
        G.autoChoice = 2
        ApplyConcrete(2, "auto-init", f)
    end
    if G.selected > 0 and G.applied ~= G.selected then
        ApplyConcrete(G.selected, "manual", f)
    end
    SyncPending(f)
    if G.selected == 0 then
        local interval = math.floor(Num(Cfg.AutoIntervalFrames, 25, 1, 250))
        if G.nextCheckFrame == nil then G.nextCheckFrame = f + interval end
        if f >= G.nextCheckFrame then
            local guard = 0
            while G.nextCheckFrame <= f and guard < 8 do
                G.nextCheckFrame = G.nextCheckFrame + interval
                guard = guard + 1
            end
            AutoCheck(f)
        end
    end
    PollDrag()
    if UI.open and UI.panelBuilt and UI.lang ~= PickLang() then
        CloseUI()
        OpenUI()
    end
    UpdateButton()
end
-- 是否打开全屏画质面板
function G.IsOpen()
    return UI.open == true
end
-- 处理全屏面板的按键 / 鼠标事件（由 integration 在面板打开时转发）
function G.OnKey(key, down)
    if not UI.open then return false end
    if type(key) == "string" then
        local lower = string.lower(key)
        if down == true and (lower == "escape" or lower == "esc") then
            CloseUI()
            return true
        end
        if lower == "mouse left" then
            UI.leftDown = (down == true)
            if down == true then
                local mx, my = GetMouse()
                if mx ~= nil and my ~= nil and UI.trackW ~= nil then
                    local lx = mx - (UI.trackAbsX or 0)
                    local ly = my - (UI.trackAbsY or 0)
                    if lx >= -14 and lx <= UI.trackW + 14
                        and ly >= -18 and ly <= (UI.trackH or 18) + 18 then
                        UI.dragging = true
                        UI.lastDragX = mx
                        ApplyMouseX(mx, false)
                        return true
                    end
                    local bx, by = UI.cardX + UI.closeX, UI.cardY + UI.closeY
                    if mx >= bx and mx <= bx + UI.closeW
                        and my >= by and my <= by + UI.closeH then
                        CloseUI()
                        return true
                    end
                    if mx < UI.cardX or mx > UI.cardX + UI.cardW
                        or my < UI.cardY or my > UI.cardY + UI.cardH then
                        CloseUI()
                        return true
                    end
                end
            elseif UI.dragging then
                UI.dragging = false
                SnapKnob()
            end
            return true
        end
    end
    return true
end
-- 处理按钮控件激活（由 integration 转发）
function G.OnControlActivated(name, code, doubleClick)
    if name == BTN_NAME then
        if not UI.open then OpenUI() end
        return true
    end
    if name == CLOSE_NAME then
        if UI.open then CloseUI() end
        return true
    end
    if UI.open then return true end
    return false
end
-- 换局 / 退出时重置档位、采样与界面
function G.Reset(reason)
    CloseUI()
    DestroyButton()
    G.selected = math.floor(Num(Cfg.DefaultPreset, 0, 0, 4) + 0.5)
    G.applied = nil
    G.autoChoice = nil
    G.nextCheckFrame = nil
    G.worldSynced = false
    G.barSynced = false
    G.lastSyncFrame = nil
    ResetSamples()
    UI.dragging = false
    UI.leftDown = false
    UI.knobPct = G.selected / 4
    QLog("reset reason=" .. tostring(reason or "game"))
end
QLog("graphics quality module loaded")