-- scripts/load/05_vote_ui.lua —— 1120x640 两页投票界面 + 专属布局工具箱
-- 页 1：4 张横排模式大卡（封面 / 序号 / 票数 / 名称 / 3 行简介 / 计票条 / 得票率条 / 热键）
--      + 底部信息带（左：流程与热键说明；右：热键小卡）+ 页脚提示
-- 页 2：一次只显示 1 组详情（左侧组标题/组图/提示；中间专属布局；下方分页圆点 /
--      10 段进度块 / 指数 / 回车确认 / 重置）
-- 专属布局由 06-09 注册到 Grid.DetailLayouts[layout] = { Build = fn(ctx), Refresh = fn(ctx) }
-- 关键约束：本文件只在显示帧 OnUpdate 里跑（纯本机表现）；点卡片只发 Request，不改 data。
Grid = Grid or {}
Grid.VoteUI = Grid.VoteUI or {}
Grid.DetailLayouts = Grid.DetailLayouts or {}
local UI = Grid.VoteUI
local __MCF_SCOPE = MCFModules.loading_ui
local Panel = __MCF_SCOPE and __MCF_SCOPE.Panel or nil
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["05_vote_ui"] = (tonumber(MCF_LOAD_TRACE["05_vote_ui"]) or 0) + 1

UI.controls = {}
UI.parents = {}
UI.panelPrefixes = {}
UI.page = 0            -- 0 = 未显示，1 = 模式页，2 = 详情页
UI.builtFor = nil      -- 已建页面的指纹（页号:模式:组数:当前组）
UI.detailIndex = 1     -- 第 2 页当前组序号（1 起始）
UI.focusOption = nil   -- 当前焦点选项 id（键盘 1..9 回车确认用）
UI.lastRefresh = -1
UI.modeCards = {}
UI.tiles = {}
UI.headerParts = nil
UI.footerParts = nil
UI.pageHintName = nil
UI.groupHeaderParts = nil
UI.detailProgress = {}

-- 文字取词：语言表 → 内置兜底
local function Text(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local text = MCF_Language.GetOr(key, nil)
        if type(text) == "string" then return text end
    end
    return fallback or ""
end
UI.Text = Text
local function Fmt(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    if ok then return text end
    return fmt
end
UI.Fmt = Fmt
local function Cfg()
    if type(LoadUIConfig) == "table" then return LoadUIConfig end
    return {}
end
UI.Cfg = Cfg
-- 自适应缩放系数（面板超过实测屏幕时等比缩小，只缩不放）
local function FitK()
    if Panel ~= nil and type(Panel.FitScale) == "function" then
        return Panel.FitScale()
    end
    return 1
end
UI.FitK = FitK
-- 设计坐标 → 缩放后屏幕像素
local function S(v)
    return (tonumber(v) or 0) * FitK()
end
UI.S = S
-- 文本宽度估算函数（后文定义，前置声明供居中逻辑引用）
local EstimateTextPx, PxScale, StyleEm
local function WithScreen(fn)  -- 控件操作统一切到屏幕帧
    local U = __MCF_SCOPE and __MCF_SCOPE.Util or nil
    if U ~= nil and type(U.WithControlFrame) == "function" then
        U.WithControlFrame(0, fn)
    else
        fn()
    end
end
UI.WithScreen = WithScreen
local function Origin()
    if Panel ~= nil and type(Panel.ScreenOrigin) == "function" then
        return Panel.ScreenOrigin()
    end
    return 0, 0
end
UI.Origin = Origin
-- 控件登记 / 清理
local function Track(name, parent)
    if type(name) == "string" and name ~= "" then
        UI.controls[#UI.controls + 1] = name
        UI.parents[name] = parent or ""
    end
    return name
end
UI.Track = Track
local function DeleteTracked()
    if type(DeleteControl) ~= "function" then
        UI.controls = {}
        return
    end
    local list = UI.controls
    UI.controls = {}
    WithScreen(function()
        for i = 1, #list do
            local p = UI.parents[list[i]] or ""
            MCF_Invoke(DeleteControl, p, list[i])
            UI.parents[list[i]] = nil
        end
    end)
end
-- 删除用 Panel 九宫格建的部件（按登记的前缀）
local function DestroyPanelPrefixes()
    if Panel == nil or type(Panel.DestroyPrefix) ~= "function" then
        UI.panelPrefixes = {}
        return
    end
    local list = UI.panelPrefixes
    UI.panelPrefixes = {}
    WithScreen(function()
        for i = 1, #list do MCF_Invoke(Panel.DestroyPrefix, list[i]) end
    end)
end
-- 透明根控件（文字 / 图片挂它下面，保证在面板底图之上）
local function EnsureRoot()
    local root = "mcf_load_root"
    if type(Grid) == "table" and type(Grid.Load) == "table"
        and type(Grid.Load.NAME_ROOT) == "string" then
        root = Grid.Load.NAME_ROOT
    end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, "", root)
        if ok and exists == true then return root end
    end
    local ox, oy = Origin()
    local pw, ph = 1120 * FitK(), 640 * FitK()
    if Panel ~= nil and type(Panel.DisplaySize) == "function" then
        pw, ph = Panel.DisplaySize()
    end
    if type(AddSpriteControl) == "function" then
        local prevFrame = nil
        if type(GetControlFrame) == "function" then
            local okF, f = MCF_Invoke(GetControlFrame)
            if okF and type(f) == "number" then prevFrame = f end
        end
        if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
        MCF_Invoke(AddSpriteControl, "", root, "MCFP_EMPTY", ANCHOR_TOP_LEFT or 0,
            { x = pw, y = ph, z = 0 }, { x = ox, y = oy, z = 0 }, false)
        if prevFrame ~= nil and type(SetControlFrame) == "function" then
            MCF_Invoke(SetControlFrame, prevFrame)
        end
    end
    return root
end
UI.EnsureRoot = EnsureRoot
-- 建九宫格：登记前缀 + 摆位 + 控件登记；返回 handle
function UI.BuildPanel(prefix, partName, x, y, w, h, z, opts, clickable)
    if Panel == nil or type(Panel.Build) ~= "function" then return nil end
    local ok, handle = pcall(Panel.Build, prefix, partName, S(x), S(y), S(w), S(h), z, opts, EnsureRoot(), clickable == true)
    if not ok or handle == nil then return nil end
    UI.panelPrefixes[#UI.panelPrefixes + 1] = prefix
    WithScreen(function()
        Panel.PlaceCenteredHandle(handle)
    end)
    for _, name in pairs(handle.controls or {}) do Track(name, (handle.parent ~= "" and handle.parent) or "") end
    return handle
end
function UI.DestroyPanel(prefix)
    if Panel == nil or type(Panel.DestroyPrefix) ~= "function" or prefix == nil then return end
    WithScreen(function() MCF_Invoke(Panel.DestroyPrefix, prefix) end)
end
-- 九宫格内挂子控件的宿主与坐标换算（子控件坐标相对中心片左上角）
function UI.HostOf(handle, fallbackRoot, x, y)
    if handle ~= nil and handle.controls ~= nil and handle.controls.c ~= nil then
        local b = Panel.BorderPx(handle.part)
        -- 边框实际像素不缩放，换算回设计坐标后再由子控件统一乘 k
        local k = FitK()
        if not (k > 0) then k = 1 end
        return handle.controls.c, b[1] / k, b[3] / k, 0, 0
    end
    return fallbackRoot or EnsureRoot(), 0, 0, x or 0, y or 0
end
-- 基础控件
local function AddText(name, text, x, y, style, parent, z)
    if type(AddTextControl) ~= "function" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddTextControl, host, name, tostring(text or ""), ANCHOR_TOP_LEFT or 0,
        { x = math.floor(S(x) + 0.5), y = math.floor(S(y) + 0.5), z = z or 6 },
        false, style or "Normal")
    if not ok then return nil end
    UI.texts = UI.texts or {}
    UI.texts[name] = tostring(text or "")
    return Track(name, host)
end
UI.AddText = AddText
local function AddImage(name, sprite, x, y, w, h, parent, z)
    if type(AddSpriteControl) ~= "function" or type(sprite) ~= "string" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddSpriteControl, host, name, sprite, ANCHOR_TOP_LEFT or 0,
        { x = math.max(1, math.floor(S(w) + 0.5)), y = math.max(1, math.floor(S(h) + 0.5)), z = z or 5 },
        { x = math.floor(S(x) + 0.5), y = math.floor(S(y) + 0.5), z = z or 5 }, false)
    if not ok then return nil end
    return Track(name, host)
end
UI.AddImage = AddImage
local function AddCoverButton(name, x, y, w, h, parent, id, z)
    if type(AddButtonControl) ~= "function" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddButtonControl, host, name, "MCFP_EMPTY", ANCHOR_TOP_LEFT or 0,
        { x = math.max(1, math.floor(S(w) + 0.5)), y = math.max(1, math.floor(S(h) + 0.5)), z = z or 20 },
        { x = math.floor(S(x) + 0.5), y = math.floor(S(y) + 0.5), z = z or 20 }, "Normal")
    if not ok then return nil end
    if type(SetButtonCallback) == "function" and id ~= nil then
        MCF_Invoke(SetButtonCallback, host, name, id)
    end
    return Track(name, host)
end
UI.AddCoverButton = AddCoverButton
local function AddTextButton(name, text, x, y, w, h, style)
    if type(AddTextButtonControl) ~= "function" then return nil end
    local root = EnsureRoot()
    local ok = MCF_Invoke(AddTextButtonControl, root, name, tostring(text or ""), ANCHOR_TOP_LEFT or 0,
        { x = math.floor(S(x) + 0.5), y = math.floor(S(y) + 0.5), z = 7 },
        false, style or "Normal")
    if not ok then return nil end
    local sw = math.max(1, math.floor(S(w) + 0.5))
    local sh = math.max(1, math.floor(S(h) + 0.5))
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, root, name, { x = sw, y = sh, z = 0 })
    end
    UI.texts = UI.texts or {}
    UI.texts[name] = tostring(text or "")
    Track(name, root)
    return name
end
UI.AddTextButton = AddTextButton
local function SetText(name, text)
    if type(SetControlText) ~= "function" or name == nil then return end
    local p = (UI.parents and UI.parents[name]) or ""
    MCF_Invoke(SetControlText, p, name, tostring(text or ""))
    if UI.texts then UI.texts[name] = tostring(text or "") end
    if UI.centerInfo ~= nil and UI.centerInfo[name] ~= nil then
        UI.LayoutCenteredText(name)
        UI.centerDirty = 3
    end
end
UI.SetText = SetText
-- 居中登记（不再使用引擎 CenterControl：它在本模组的父子九宫格控件上会算错位置）
function UI.RegisterCenter(name, host, boxW, boxH, borderL, borderT, z, style)
    if type(name) ~= "string" or type(host) ~= "string" then return end
    UI.centerInfo = UI.centerInfo or {}
    UI.centerInfo[name] = {
        host = host,
        boxW = tonumber(boxW) or 1,
        boxH = tonumber(boxH) or 1,
        bL = tonumber(borderL) or 0,
        bT = tonumber(borderT) or 0,
        z = tonumber(z) or 7,
        style = style or "Normal",
        lastX = nil, lastY = nil,
    }
    UI.centerDirty = 3
    UI.LayoutCenteredText(name)
end
function UI.LayoutCenteredText(name)
    local info = UI.centerInfo and UI.centerInfo[name]
    if info == nil then return end
    local text = (UI.texts and UI.texts[name]) or ""
    local tw, th = nil, nil
    if type(GetControlSize) == "function" then
        local ok, size = MCF_Invoke(GetControlSize, info.host, name)
        if ok and type(size) == "table" then
            tw = tonumber(size.x) or tonumber(size[1])
            th = tonumber(size.y) or tonumber(size[2])
        end
    end
    if not (tw ~= nil and tw == tw and tw > 0) then
        tw = EstimateTextPx(text, info.style) * PxScale()
    end
    if not (th ~= nil and th == th and th > 0) then
        th = StyleEm(info.style) * PxScale() * 1.25
    end
    local x = (info.boxW - tw) / 2 - info.bL
    local y = (info.boxH - th) / 2 - info.bT
    x = math.floor(x + 0.5)
    y = math.floor(y + 0.5)
    if info.lastX == x and info.lastY == y then return end
    info.lastX, info.lastY = x, y
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, info.host, name, { x = x, y = y, z = info.z })
    end
end
function UI.SettleCentered()
    if UI.centerInfo == nil then return end
    for name in pairs(UI.centerInfo) do
        if (UI.parents and UI.parents[name]) ~= nil then
            UI.LayoutCenteredText(name)
        end
    end
end
local function SetSprite(name, sprite)
    if type(SetControlSprite) ~= "function" or name == nil or type(sprite) ~= "string" then return end
    if type(SetControlSpriteByParent) == "function" then
        MCF_Invoke(SetControlSpriteByParent, UI.parents[name] or "", name, sprite)
    else
        MCF_Invoke(SetControlSprite, name, sprite)
    end
end
UI.SetSprite = SetSprite
local function Tint(name, tint)
    if type(SetControlColour) ~= "function" or type(Colour) ~= "function" then return end
    if type(tint) ~= "table" then return end
    local ok, col = pcall(Colour, tint[1] or 255, tint[2] or 255, tint[3] or 255, tint[4] or 255)
    if ok and col ~= nil then MCF_Invoke(SetControlColour, "", name, col) end
end
UI.Tint = Tint
local function ResizeSprite(name, w, h)
    if type(SetControlSize) ~= "function" or name == nil then return end
    local p = (UI.parents and UI.parents[name]) or ""
    MCF_Invoke(SetControlSize, p, name,
        { x = math.max(1, math.floor(S(w) + 0.5)),
          y = math.max(1, math.floor(S(h) + 0.5)), z = 0 })
end
UI.ResizeSprite = ResizeSprite
local function VoteLog(msg)
    if type(Log) ~= "function" then return end
    MCF_Invoke(Log, "[MCF.Load] vote: " .. tostring(msg))
end

-- ── 文本排版估算（沿用旧实现：UTF-8 宽度估算 + 实测收敛） ──────────────
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local STYLE_EM = { Fine = 10, Readout = 8, Tip = 8, Normal = 12, Heading = 21, Title = 35 }
StyleEm = function(style)
    local em = STYLE_EM[style]
    if type(em) == "number" then return em end
    return STYLE_EM.Readout
end
local function CharPx(ch, style)
    local em = StyleEm(style)
    local b = (type(ch) == "string") and string.byte(ch, 1) or nil
    if b == nil then return 0 end
    if b < 0x80 then
        if b == 32 then return em * 0.34 end
        return em * 0.55
    end
    if b == 0xD0 or b == 0xD1 then return em * 0.62 end
    return em
end
EstimateTextPx = function(text, style)
    if type(text) ~= "string" or text == "" then return 0 end
    local w = 0
    for ch in string.gmatch(text, UTF8_CHAR) do w = w + CharPx(ch, style) end
    return w
end
UI.EstimateTextPx = EstimateTextPx
PxScale = function()
    local s = tonumber(UI.pxScale)
    if s ~= nil and s > 0.5 and s < 4 then return s end
    return 1
end
local function WideShare(text, style)
    local all = EstimateTextPx(text, style)
    if all <= 0 then return 0 end
    local wide = 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        if (string.byte(ch, 1) or 0) >= 0xE0 then wide = wide + CharPx(ch, style) end
    end
    return wide / all
end
local function LearnScale(text, style, w)
    if UI.pxScale ~= nil then return end
    local width = tonumber(w)
    if width == nil or width <= 0 then return end
    local est = EstimateTextPx(text, style)
    if est < 60 or WideShare(text, style) < 0.5 then return end
    local k = width / est
    if k > 0.5 and k < 4 then UI.pxScale = k end
end
local function FitWithScale(text, style, maxPx, scale)
    if type(text) ~= "string" or text == "" then return text end
    local budget = tonumber(maxPx)
    if budget == nil or budget <= 0 then return text end
    local k = tonumber(scale) or PxScale()
    if k <= 0 then k = 1 end
    local chars, widths, total = {}, {}, 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local cw = CharPx(ch, style) * k
        chars[#chars + 1] = ch
        widths[#widths + 1] = cw
        total = total + cw
    end
    if total <= budget then return text end
    local ell = CharPx("…", style) * k
    local keep, used = 0, 0
    for i = 1, #chars do
        if used + widths[i] > budget - ell then break end
        used = used + widths[i]
        keep = i
    end
    if keep < 1 then return "…" end
    return table.concat(chars, "", 1, keep) .. "…"
end
local function FitTextPx(text, style, maxPx)
    local budget = tonumber(maxPx)
    if budget ~= nil then budget = budget * FitK() end
    return FitWithScale(text, style, budget, PxScale())
end
UI.FitTextPx = FitTextPx
local function LayoutTextPx(text, style, maxPx, maxLines, realPx)
    text = tostring(text or "")
    local budget = tonumber(maxPx)
    if budget == nil or budget <= 0 then
        if text == "" then return { "" } end
        return { text }
    end
    budget = budget * FitK()
    if text == "" then return { "" } end
    local lines = math.max(1, math.floor(tonumber(maxLines) or 1))
    local scale = PxScale()
    local est = EstimateTextPx(text, style)
    local real = tonumber(realPx)
    if real ~= nil and real > 0 and est > 0 then scale = real / est end
    local chars, widths, total = {}, {}, 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local cw = CharPx(ch, style) * scale
        chars[#chars + 1] = ch
        widths[#widths + 1] = cw
        total = total + cw
    end
    if total <= budget then return { text } end
    if lines <= 1 then return { FitWithScale(text, style, budget, scale) } end
    local out = {}
    local start, lineW, lastSpace, i = 1, 0, nil, 1
    while i <= #chars and #out < lines - 1 do
        local ch, cw = chars[i], widths[i]
        if lineW + cw > budget and i > start then
            local cut = i - 1
            if ch ~= " " and lastSpace ~= nil and lastSpace > start then
                local prefixW = 0
                for k = start, lastSpace - 1 do prefixW = prefixW + widths[k] end
                if prefixW >= budget * 0.5 then cut = lastSpace - 1 end
            end
            out[#out + 1] = (string.gsub(table.concat(chars, "", start, cut), "%s+$", ""))
            start = cut + 1
            while start <= #chars and chars[start] == " " do start = start + 1 end
            lineW, lastSpace = 0, nil
            for k = start, i - 1 do lineW = lineW + widths[k] end
        else
            if ch == " " then lastSpace = i end
            lineW = lineW + cw
            i = i + 1
        end
    end
    if start <= #chars then
        local rest = string.gsub(table.concat(chars, "", start), "^%s+", "")
        if rest ~= "" then out[#out + 1] = FitWithScale(rest, style, budget, scale) end
    end
    if #out == 0 then out[1] = text end
    return out
end
UI.LayoutTextPx = LayoutTextPx
-- 实测收敛
UI.clampNames = UI.clampNames or {}
UI.clampStyles = UI.clampStyles or {}
local clampDone = {}
local function RegisterClamp(name, maxPx, style)
    if type(name) ~= "string" then return end
    local budget = tonumber(maxPx)
    if budget == nil or budget <= 0 then return end
    UI.clampNames[name] = budget * FitK()
    if type(style) == "string" then UI.clampStyles[name] = style end
end
UI.RegisterClamp = RegisterClamp
local function ClampTextWidths()
    if type(GetControlSize) ~= "function" or type(SetControlText) ~= "function" then return end
    local budgetLeft = 48
    for name, budget in pairs(UI.clampNames) do
        if not clampDone[name] then
            if budgetLeft <= 0 then return end
            local text = UI.texts and UI.texts[name]
            if type(text) == "string" and text ~= "" then
                local p = (UI.parents and UI.parents[name]) or ""
                local ok, size = MCF_Invoke(GetControlSize, p, name)
                if ok and type(size) == "table" then
                    local w = tonumber(size.x) or tonumber(size[1])
                    if w ~= nil and w == w and w > 0 then
                        budgetLeft = budgetLeft - 1
                        local style = (UI.clampStyles and UI.clampStyles[name]) or "Normal"
                        LearnScale(text, style, w)
                        local est = EstimateTextPx(text, style)
                        local k = (est > 0) and (w / est) or PxScale()
                        if w > budget then
                            local out = FitWithScale(text, style, budget, k)
                            MCF_Invoke(SetControlText, p, name, out)
                            UI.texts[name] = out
                        end
                        local cparent = UI.centerInfo and UI.centerInfo[name]
                        if cparent ~= nil then
                            UI.LayoutCenteredText(name)
                            UI.centerDirty = 2
                        end
                        clampDone[name] = true
                    end
                end
            else
                clampDone[name] = true
            end
        end
    end
end
function UI.ResetClamps()
    for k in pairs(clampDone) do clampDone[k] = nil end
    UI.clampNames = {}
    UI.clampStyles = {}
end
UI.centerInfo = UI.centerInfo or {}
UI.centerDirty = 0
function UI.ClampTexts()
    if next(UI.clampNames) == nil then return end
    WithScreen(function() ClampTextWidths() end)
end
-- 多行文本组：统一建控件（第 1 行用 baseName，后续 baseName .. "_2" ...）
function UI.AddLines(baseName, lines, x, y, lineGap, style, host, budget, maxLines)
    local names = {}
    for i = 1, #lines do
        local nm = (i == 1) and baseName or (baseName .. "_" .. tostring(i))
        AddText(nm, lines[i], x, y + (i - 1) * lineGap, style, host)
        if budget ~= nil then RegisterClamp(nm, budget, style) end
        names[#names + 1] = nm
    end
    return names
end

-- ── 公共部件 ─────────────────────────────────────────────────────
-- 胶囊：九宫格底 + 文本（失败时退化为图片/文本，不让界面缺块）
function UI.Pill(prefix, x, y, w, h, text, opts)
    opts = opts or {}
    local part = opts.on and (opts.onPart or "pill_on") or (opts.part or "pill")
    local handle = UI.BuildPanel(prefix, part, x, y, w, h, opts.z or 3, nil, false)
    local host, bx, by, ax, ay = UI.HostOf(handle, EnsureRoot(), x, y)
    local textName = prefix .. "_TXT"
    local style = opts.textStyle or "Readout"
    -- 胶囊文字按实测尺寸在胶囊框内手动居中
    AddText(textName, text or "", (opts.textX or 8) - bx + ax, (opts.textY or 4) - by + ay, style, host, 7)
    if handle ~= nil and handle.rects ~= nil and handle.rects.c ~= nil then
        UI.RegisterCenter(textName, host, handle.w, handle.h, handle.rects.c[1], handle.rects.c[2], 7, style)
    end
    if opts.maxPx ~= nil then RegisterClamp(textName, opts.maxPx, style) end
    return { handle = handle, textName = textName, prefix = prefix }
end
-- 单图拉伸进度条（底槽 + 前景）：ratio 0..1
function UI.Bar(prefix, x, y, w, h, ratio, opts)
    opts = opts or {}
    local bgSprite = opts.bgSprite or "MCFV_BAR_C"
    local fgSprite = opts.fgSprite or "MCFV_BAR_FG_C"
    local bgName = prefix .. "_BG"
    local fgName = prefix .. "_FG"
    local parent = opts.parent
    AddImage(bgName, bgSprite, x, y, w, h, parent, opts.z or 4)
    local fw = math.max(1, math.floor(w * math.max(0, math.min(1, tonumber(ratio) or 0)) + 0.5))
    AddImage(fgName, fgSprite, x, y, fw, h, parent, (opts.z or 4) + 1)
    return { bgName = bgName, fgName = fgName, x = x, y = y, w = w, h = h, ratio = ratio or 0 }
end
function UI.SetBar(bar, ratio)
    if bar == nil then return end
    ratio = math.max(0, math.min(1, tonumber(ratio) or 0))
    if bar.ratio == ratio then return end
    bar.ratio = ratio
    local fw = math.max(1, math.floor(bar.w * ratio + 0.5))
    ResizeSprite(bar.fgName, fw, bar.h)
end

-- ── 页头：轮次胶囊 + 倒计时胶囊 ─────────────────────────────────
local function CurrentRoundInfo()
    local DV = Grid.DetailVote
    if UI.page == 1 then
        local left = 0
        if type(Vote) == "table" and type(Vote.Countdown) == "function" then
            local ok, v = MCF_Invoke(Vote.Countdown, UI.lastFrame or 0)
            if ok then left = tonumber(v) or 0 end
        end
        return 1, 2, left
    end
    local left = 0
    if DV ~= nil and type(DV.Countdown) == "function" then
        local ok, v = MCF_Invoke(DV.Countdown, UI.lastFrame or 0)
        if ok then left = tonumber(v) or 0 end
    end
    return 2, 2, left
end
local function BuildHeader()
    local cfg = Cfg()
    local hp = cfg.header or {}
    local prefixes = cfg.prefixes or {}
    local pre = prefixes.header or "mcfv_head"
    -- 轮次胶囊
    local roundText = Fmt(Text("vote_round_fmt", "第 %d / %d 轮"), 1, 2)
    UI.headerParts = {
        round = UI.Pill(pre .. "_round", tonumber(hp.modePillX) or 766, tonumber(hp.modePillY) or 14,
            tonumber(hp.modePillW) or 170, tonumber(hp.modePillH) or 36, roundText,
            { on = true, part = hp.modePillPart, onPart = hp.modePillOnPart,
              textStyle = hp.modeTextStyle or "Readout",
              textX = hp.modeTextX or 14, textY = hp.modeTextY or 5,
              maxPx = (tonumber(hp.modePillW) or 170) - 20 }),
        timer = UI.Pill(pre .. "_timer", tonumber(hp.timerPillX) or 944, tonumber(hp.timerPillY) or 14,
            tonumber(hp.timerPillW) or 148, tonumber(hp.timerPillH) or 36, "",
            { on = true, part = hp.timerPillPart, onPart = hp.timerPillPart,
              textStyle = hp.timerTextStyle or "Normal",
              textX = hp.timerTextX or 16, textY = hp.timerTextY or 5,
              maxPx = (tonumber(hp.timerPillW) or 148) - 24 }),
    }
end
local function RefreshHeader()
    if UI.headerParts == nil then return end
    local round, total, left = CurrentRoundInfo()
    if round > total then round = total end
    if left < 0 then left = 0 end
    SetText(UI.headerParts.round.textName,
        Fmt(Text("vote_round_fmt", "第 %d / %d 轮"), round, total))
    SetText(UI.headerParts.timer.textName,
        Fmt(Text("vote_timer_fmt", "剩余 %d 秒"), math.floor(left + 0.5)))
end

-- ── 第 1 页：模式投票（4 张横排大卡） ───────────────────────────
local function ModeCardTint(mc, disabled, selected, isLead)
    if disabled then return mc.tintDim or { 150, 150, 158, 255 } end
    if selected then return mc.tintSelected or { 255, 226, 130, 255 } end
    if isLead then return { 255, 236, 200, 255 } end
    return mc.tintNormal or { 255, 255, 255, 255 }
end
local function ModeCardPart(mc, disabled, selected, isLead)
    if disabled then return mc.part or "card" end
    if selected then return mc.onPart or "card_on" end
    if isLead then return mc.leadPart or "card_lead" end
    return mc.part or "card"
end
function UI.BuildModePage()
    local cfg = Cfg()
    local root = EnsureRoot()
    local mc = cfg.modePage or {}
    local prefixes = cfg.prefixes or {}
    local options = (type(Vote) == "table" and type(Vote.Options) == "function") and Vote.Options() or {}
    local counts = {}
    if type(Vote) == "table" and type(Vote.Tally) == "function" then
        local ok, got = MCF_Invoke(Vote.Tally)
        if ok and type(got) == "table" then counts = got end
    end
    local localChoice = (type(Vote) == "table" and type(Vote.LocalVote) == "function")
        and Vote.LocalVote() or nil
    local totalVotes = 0
    for _, v in pairs(counts) do totalVotes = totalVotes + (tonumber(v) or 0) end
    local cardX = tonumber(mc.cardX) or 29
    local cardY = tonumber(mc.cardY) or 150
    local cardW = tonumber(mc.cardW) or 255
    local cardH = tonumber(mc.cardH) or 322
    local gapX = tonumber(mc.gapX) or 14
    local leadIndex = tonumber(mc.leadIndex) or 4
    local coverW = tonumber(mc.coverW) or 235
    local coverH = tonumber(mc.coverH) or 132
    UI.modeCards = {}
    WithScreen(function()
        for i = 1, #options do
            local id = options[i]
            local x = cardX + (i - 1) * (cardW + gapX)
            local disabled = (type(Vote) == "table" and type(Vote.OptionDisabled) == "function")
                and Vote.OptionDisabled(id) == true or false
            local selected = (not disabled) and (localChoice == id)
            local isLead = (i == leadIndex)
            local suffix = string.format("_%d", i)
            local handle = UI.BuildPanel((prefixes.modeCard or "mcfv_mode") .. suffix,
                ModeCardPart(mc, disabled, selected, isLead),
                x, cardY, cardW, cardH, 1,
                { tint = ModeCardTint(mc, disabled, selected, isLead) }, false)
            local host, bx, by, ax, ay = UI.HostOf(handle, root, x, cardY)
            local function LX(v) return (tonumber(v) or 0) - bx + ax end
            local function LY(v) return (tonumber(v) or 0) - by + ay end
            -- 封面图
            local coverName = (prefixes.modeCover or "mcfv_modecover") .. suffix
            if type(Vote) == "table" and type(Vote.OptionThumb) == "function" then
                local ok, sprite = MCF_Invoke(Vote.OptionThumb, id)
                if ok and type(sprite) == "string" then
                    AddImage(coverName, sprite,
                        LX(tonumber(mc.coverX) or 10), LY(tonumber(mc.coverY) or 10),
                        coverW, coverH, host, 4)
                    if disabled then
                        Tint(coverName, ModeCardTint(mc, disabled, false, isLead))
                    end
                end
            end
            -- 序号胶囊 01..04
            local idxPill = UI.Pill((prefixes.modeIndex or "mcfv_modeidx") .. suffix,
                x + (tonumber(mc.indexPillX) or 18), cardY + (tonumber(mc.indexPillY) or 15),
                tonumber(mc.indexPillW) or 40, tonumber(mc.indexPillH) or 26,
                string.format("%02d", i),
                { part = mc.indexPillPart or "pill", on = false,
                  textStyle = "Readout", textX = tonumber(mc.indexTextX) or 10,
                  textY = tonumber(mc.indexTextY) or 5, z = 4 })
            -- 票数胶囊（右上）
            local cntPill = UI.Pill((prefixes.modeCount or "mcfv_modecount") .. suffix,
                x + (tonumber(mc.countPillX) or (cardW - 62)), cardY + (tonumber(mc.countPillY) or 15),
                tonumber(mc.countPillW) or 44, tonumber(mc.countPillH) or 26,
                disabled and "" or tostring(counts[id] or 0),
                { on = true, part = mc.countPillPart or "pill_on",
                  textStyle = "Readout", textX = tonumber(mc.countTextX) or 10,
                  textY = tonumber(mc.countTextY) or 5, z = 4,
                  maxPx = (tonumber(mc.countPillW) or 44) - 10 })
            -- 名称
            local title = id
            if type(Vote) == "table" and type(Vote.OptionText) == "function" then
                local ok, text = MCF_Invoke(Vote.OptionText, id)
                if ok and type(text) == "string" then title = text end
            end
            local titleName = (prefixes.modeTitle or "mcfv_modetitle") .. suffix
            local titleStyle = mc.titleStyle or "Normal"
            local titleBudget = cardW - 36
            AddText(titleName, FitTextPx(title, titleStyle, titleBudget),
                LX(tonumber(mc.titleX) or 18), LY(tonumber(mc.titleY) or 158), titleStyle, host, 6)
            RegisterClamp(titleName, titleBudget, titleStyle)
            if disabled then
                Tint(titleName, ModeCardTint(mc, disabled, false, isLead))
            end
            -- 3 行介绍（禁用的模式改为显示未完成提示）
            local desc = ""
            if disabled then
                desc = Text("mode_disabled_note", "未完成，暂时禁用")
            elseif type(Vote) == "table" and type(Vote.OptionDesc) == "function" then
                local ok, text = MCF_Invoke(Vote.OptionDesc, id)
                if ok and type(text) == "string" then desc = text end
            end
            local descStyle = mc.descStyle or "Readout"
            local descX = LX(tonumber(mc.descX) or 18)
            local descY = LY(tonumber(mc.descY) or 184)
            local descGap = tonumber(mc.descLineGap) or 16
            local descMax = math.max(1, math.floor(tonumber(mc.descMaxLines) or 3))
            local descBudget = cardW - 36
            local lineIndex = 0
            for line in string.gmatch(desc .. "\n", "([^\n]*)\n") do
                if lineIndex >= descMax then break end
                local descName = (prefixes.modeDesc or "mcfv_modedesc") .. suffix .. "_" .. tostring(lineIndex + 1)
                AddText(descName, FitTextPx(line, descStyle, descBudget),
                    descX, descY + lineIndex * descGap, descStyle, host, 6)
                RegisterClamp(descName, descBudget, descStyle)
                lineIndex = lineIndex + 1
            end
            -- 分隔线（1px 进度条底）
            local linePart = mc.hintLinePart or "bar"
            UI.BuildPanel((prefixes.modeLine or "mcfv_modeline") .. suffix, linePart,
                x + (tonumber(mc.hintLineX) or 18), cardY + (tonumber(mc.hintLineY) or 286),
                tonumber(mc.hintLineW) or (cardW - 36), tonumber(mc.hintLineH) or 1, 2, nil, false)
            -- 计票条 + 得票率条
            local barX = x + (tonumber(mc.barX) or 18)
            local barW = tonumber(mc.barW) or (cardW - 36)
            local tally = tonumber(counts[id]) or 0
            local ratio = (totalVotes > 0) and (tally / totalVotes) or 0
            local bar = UI.Bar((prefixes.modeBar or "mcfv_modebar") .. suffix,
                barX, cardY + (tonumber(mc.barY) or 238), barW, tonumber(mc.barH) or 8, ratio,
                { bgSprite = "MCFV_BAR_C", fgSprite = "MCFV_BAR_FG_C", parent = root, z = 3 })
            local rate = UI.Bar((prefixes.modeRate or "mcfv_moderate") .. suffix,
                barX, cardY + (tonumber(mc.rateY) or 250), tonumber(mc.rateW) or barW,
                tonumber(mc.rateH) or 6, tally / math.max(1, #options),
                { bgSprite = "MCFV_BAR_C", fgSprite = "MCFV_BAR_FG_C", parent = root, z = 3 })
            local rateName = (prefixes.modeRate or "mcfv_moderate") .. suffix .. "_TXT"
            local rateStyle = mc.rateTextStyle or "Readout"
            AddText(rateName, "", LX(tonumber(mc.rateTextX) or 18),
                LY(tonumber(mc.rateTextY) or 262), rateStyle, host, 6)
            -- 热键提示已全部移除
            UI.modeCards[i] = {
                id = id, suffix = suffix, handle = handle,
                countName = cntPill.textName, countPrefix = cntPill.prefix,
                bar = bar, rate = rate, rateName = rateName,
                rateStyle = rateStyle, rateBudget = barW,
                titleName = titleName,
                disabled = disabled, isLead = isLead,
            }
            if not disabled then
                AddCoverButton((prefixes.modeCard or "mcfv_mode") .. suffix .. "_BTN",
                    x, cardY, cardW, cardH, root, 1000 + i, 20)
            end
        end
        -- 底部信息带
        local ib = cfg.infoBand or {}
        local bx = tonumber(ib.x) or 28
        local by = tonumber(ib.y) or 486
        local bw = tonumber(ib.w) or 1064
        local bh = tonumber(ib.h) or 108
        local bandHandle = UI.BuildPanel(prefixes.infoBand or "mcfv_info",
            ib.part or "panel", bx, by, bw, bh, 1, { tint = { 230, 230, 236, 255 } }, false)
        local bhost, bbx, bby, bax, bay = UI.HostOf(bandHandle, root, bx, by)
        local lines = cfg.infoLines or {}
        local textX = (tonumber(ib.textX) or 22) - bbx + bax
        local textY = (tonumber(ib.textY) or 14) - bby + bay
        local lineGap = tonumber(ib.lineGap) or 24
        local textMaxPx = bw - 40
        for i = 1, #lines do
            local item = lines[i]
            local nm = (prefixes.infoText or "mcfv_infotext") .. "_" .. tostring(i)
            local txt = Text(item.key, "")
            AddText(nm, FitTextPx(txt, item.style or "Readout", textMaxPx),
                textX, textY + (i - 1) * lineGap, item.style or "Readout", bhost, 6)
            RegisterClamp(nm, textMaxPx, item.style or "Readout")
        end
        -- 右侧热键小卡与页脚热键提示已全部移除
    end)
end

local function RefreshModePage()
    if type(Vote) ~= "table" then return end
    local cfg = Cfg()
    local mc = cfg.modePage or {}
    local counts = {}
    if type(Vote.Tally) == "function" then
        local ok, got = MCF_Invoke(Vote.Tally)
        if ok and type(got) == "table" then counts = got end
    end
    local localChoice = (type(Vote.LocalVote) == "function") and Vote.LocalVote() or nil
    local totalVotes = 0
    for _, v in pairs(counts) do totalVotes = totalVotes + (tonumber(v) or 0) end
    local optionsCount = 0
    if type(Vote.Options) == "function" then
        local ok, list = MCF_Invoke(Vote.Options)
        if ok and type(list) == "table" then optionsCount = #list end
    end
    local totalVoters = 0
    if type(Vote.EligibleCount) == "function" then
        local okE, n = MCF_Invoke(Vote.EligibleCount)
        if okE then totalVoters = tonumber(n) or 0 end
    end
    WithScreen(function()
        for i = 1, #UI.modeCards do
            local rec = UI.modeCards[i]
            local disabled = (type(Vote.OptionDisabled) == "function")
                and Vote.OptionDisabled(rec.id) == true or false
            local selected = (not disabled) and (localChoice == rec.id)
            local tally = tonumber(counts[rec.id]) or 0
            SetText(rec.countName, disabled and "" or tostring(tally))
            local ratio = (totalVotes > 0) and (tally / totalVotes) or 0
            UI.SetBar(rec.bar, ratio)
            local rateRatio = 0
            if totalVoters > 0 then
                rateRatio = tally / totalVoters
            elseif optionsCount > 0 then
                rateRatio = tally / optionsCount
            end
            if rateRatio > 1 then rateRatio = 1 end
            UI.SetBar(rec.rate, rateRatio)
            local rateText = ""
            if not disabled then
                rateText = Fmt(Text("mode_rate_fmt", "%d%% · %d 票"), math.floor(ratio * 100 + 0.5), tally)
            end
            SetText(rec.rateName, FitTextPx(rateText, rec.rateStyle, rec.rateBudget))
            if Panel ~= nil and rec.handle ~= nil then
                Panel.SetSprite(rec.handle, ModeCardPart(mc, disabled, selected, rec.isLead))
                Panel.SetTint(rec.handle, ModeCardTint(mc, disabled, selected, rec.isLead))
                Tint(rec.titleName, ModeCardTint(mc, disabled, selected, rec.isLead))
            end
        end
    end)
end

-- ── 第 2 页通用：选项卡片 Tile（四套专属布局共用） ─────────────
-- variant 决定排版：
--   duo(376x300) / tri(244x324) / quad(232x244) / five(268x178) / five_wide(564x178)
-- 返回记录并登记到 UI.tiles（Refresh 时更新票数与选中态）
function UI.Tile(prefix, group, option, gi, oi, x, y, w, h, variant, root)
    local cfg = Cfg()
    local dp = cfg.detailPage or {}
    local prefixes = cfg.prefixes or {}
    local DV = Grid.DetailVote
    local selected = DV ~= nil and type(DV.LocalVote) == "function" and DV.LocalVote(group.id) == option.id
    local focused = (UI.focusOption == option.id)
    local handle = UI.BuildPanel(prefix, selected and (dp.cardOnPart or "card_on") or (dp.cardPart or "card"),
        x, y, w, h, 2, { tint = selected and (cfg.modePage or {}).tintSelected or nil }, false)
    local host, bx, by, ax, ay = UI.HostOf(handle, root or EnsureRoot(), x, y)
    local function HX(v) return (tonumber(v) or 0) - bx + ax end
    local function HY(v) return (tonumber(v) or 0) - by + ay end
    local suffix = string.format("_%d_%d", gi, oi)
    local optStyle = dp.optTitleStyle or "Normal"
    local descStyle = dp.optDescStyle or "Readout"
    local countText = ""
    if DV ~= nil and type(DV.Tally) == "function" then
        local okT, tally = MCF_Invoke(DV.Tally, group.id)
        if okT and type(tally) == "table" then countText = tostring(tally[option.id] or 0) end
    end
    local title = (DV ~= nil and type(DV.OptionText) == "function") and DV.OptionText(group.id, option.id) or option.id
    local desc = (DV ~= nil and type(DV.OptionDesc) == "function") and DV.OptionDesc(group.id, option.id) or ""
    -- 缩略图与文本布局（按 variant）
    local tSize, tX, tY = 64, 18, 18
    local titleX, titleY, titleBudget = 96, 22, w - 110
    local descX, descY, descGap, descMax, descBudget = 18, 100, 20, 4, w - 36
    local countX, countY, countW, countH = w - 118, h - 38, 100, 24
    local markX, markY, markW, markH = 18, h - 38, 110, 24
    if variant == "duo" then
        tSize, tX, tY = 64, 18, 18
        titleX, titleY, titleBudget = 96, 22, w - 110
        descX, descY, descGap, descMax, descBudget = 18, 104, 22, 4, w - 36
    elseif variant == "tri" then
        tSize, tX, tY = 64, math.floor((w - 64) / 2), 20
        titleX, titleY, titleBudget = 18, 98, w - 36
        descX, descY, descGap, descMax, descBudget = 18, 132, 20, 5, w - 36
        markX, markY, markW, markH = 18, h - 38, 100, 24
        countX, countY, countW, countH = w - 118, h - 38, 100, 24
    elseif variant == "quad" then
        tSize, tX, tY = 48, 14, 14
        titleX, titleY, titleBudget = 72, 20, w - 82
        descX, descY, descGap, descMax, descBudget = 14, 76, 18, 4, w - 28
        markX, markY, markW, markH = 14, h - 34, 96, 22
        countX, countY, countW, countH = w - 110, h - 34, 96, 22
    elseif variant == "five" then
        tSize, tX, tY = 48, 14, 14
        titleX, titleY, titleBudget = 72, 16, w - 82
        descX, descY, descGap, descMax, descBudget = 14, 68, 16, (h < 150) and 2 or 3, w - 28
        markX, markY, markW, markH = 14, h - 32, 92, 22
        countX, countY, countW, countH = w - 106, h - 32, 92, 22
    elseif variant == "five_wide_small" then
        tSize, tX, tY = 48, 12, 12
        titleX, titleY, titleBudget = 68, 14, w - 78
        descX, descY, descGap, descMax, descBudget = 12, 64, 15, 2, w - 24
        markX, markY, markW, markH = 12, h - 28, 84, 20
        countX, countY, countW, countH = w - 100, h - 28, 88, 20
    elseif variant == "five_wide" then
        tSize, tX, tY = 64, 18, 18
        titleX, titleY, titleBudget = 96, 18, w - 220
        descX, descY, descGap, descMax, descBudget = 96, 48, 18, 3, w - 220
        markX, markY, markW, markH = 18, h - 34, 100, 24
        countX, countY, countW, countH = w - 118, h - 34, 100, 24
    end
    local thumbName = (prefixes.optionThumb or "mcfv_optthumb") .. suffix
    if DV ~= nil and type(DV.OptionThumb) == "function" then
        local okS, sprite = MCF_Invoke(DV.OptionThumb, group.id, option.id)
        if okS and type(sprite) == "string" then
            AddImage(thumbName, sprite, HX(tX), HY(tY), tSize, tSize, host, 5)
        end
    end
    local titleName = (prefixes.optionTitle or "mcfv_opttitle") .. suffix
    AddText(titleName, FitTextPx(title, optStyle, titleBudget), HX(titleX), HY(titleY), optStyle, host, 6)
    RegisterClamp(titleName, titleBudget, optStyle)
    local descName = (prefixes.optionDesc or "mcfv_optdesc") .. suffix
    local lines = LayoutTextPx(desc, descStyle, descBudget, descMax)
    local descNames = UI.AddLines(descName, lines, HX(descX), HY(descY), descGap, descStyle, host, descBudget, descMax)
    -- 选中胶囊（胶囊里文字："已选" / "选择"）
    local markPill = UI.Pill((prefixes.optionMark or "mcfv_optmark") .. suffix,
        x + markX, y + markY, markW, markH,
        Text(selected and "option_selected" or "option_select",
            selected and "已选" or "选择"),
        { on = selected, part = dp.pillPart or "pill", onPart = dp.pillOnPart or "pill_on",
          textStyle = "Readout", textX = 8, textY = 4, z = 4, maxPx = markW - 12 })
    -- 票数胶囊
    local countPill = UI.Pill((prefixes.optionCount or "mcfv_opt_count") .. suffix,
        x + countX, y + countY, countW, countH,
        Fmt(Text("vote_count", "%d 票"), tonumber(countText) or 0),
        { on = false, part = dp.pillPart or "pill", onPart = dp.pillOnPart or "pill_on",
          textStyle = "Readout", textX = 8, textY = 4, z = 4, maxPx = countW - 12 })
    AddCoverButton((prefixes.optionBg or "mcfv_opt") .. suffix .. "_BTN",
        x, y, w, h, root or EnsureRoot(), 2000 + (gi - 1) * 100 + oi, 20)
    local rec = {
        prefix = prefix, groupId = group.id, groupIndex = gi, optionIndex = oi, optionId = option.id,
        handle = handle, x = x, y = y, w = w, h = h, variant = variant,
        titleName = titleName, descNames = descNames,
        markPill = markPill, countPill = countPill, focused = focused,
    }
    UI.tiles[#UI.tiles + 1] = rec
    return rec
end
-- 刷新所有 Tile 的票数 / 选中态
function UI.RefreshTiles()
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Tally) ~= "function" then return end
    local cfg = Cfg()
    local dp = cfg.detailPage or {}
    local tintSel = (cfg.modePage or {}).tintSelected or { 255, 226, 130, 255 }
    WithScreen(function()
        for i = 1, #UI.tiles do
            local rec = UI.tiles[i]
            local group = nil
            if type(DV.GroupDef) == "function" then group = DV.GroupDef(rec.groupId) end
            local selected = (type(DV.LocalVote) == "function") and DV.LocalVote(rec.groupId) == rec.optionId
            if Panel ~= nil and rec.handle ~= nil then
                Panel.SetSprite(rec.handle, selected and (dp.cardOnPart or "card_on") or (dp.cardPart or "card"))
                Panel.SetTint(rec.handle, selected and tintSel or { 255, 255, 255, 255 })
            end
            Tint(rec.titleName, selected and tintSel or nil)
            if rec.markPill ~= nil then
                if Panel ~= nil and rec.markPill.handle ~= nil then
                    Panel.SetSprite(rec.markPill.handle,
                        selected and (dp.pillOnPart or "pill_on") or (dp.pillPart or "pill"))
                end
                SetText(rec.markPill.textName,
                    Text(selected and "option_selected" or "option_select",
                        selected and "已选" or "选择"))
            end
            if rec.countPill ~= nil then
                local tally = 0
                local okT, counts = MCF_Invoke(DV.Tally, rec.groupId)
                if okT and type(counts) == "table" then tally = tonumber(counts[rec.optionId]) or 0 end
                SetText(rec.countPill.textName, Fmt(Text("vote_count", "%d 票"), tally))
            end
        end
    end)
end
-- 第 2 页：左侧组标题区（标题 / 组图 / 提示）
local function BuildGroupHeader(group, index, total)
    local cfg = Cfg()
    local dp = cfg.detailPage or {}
    local prefixes = cfg.prefixes or {}
    local root = EnsureRoot()
    local DV = Grid.DetailVote
    local function DVText(fn, ...)
        if DV ~= nil and type(DV[fn]) == "function" then
            local ok, v = MCF_Invoke(DV[fn], ...)
            if ok then return v end
        end
        return nil
    end
    UI.groupHeaderParts = {}
    WithScreen(function()
        local bx = tonumber(dp.groupBandX) or 28
        local by = tonumber(dp.groupBandY) or 120
        local bw = tonumber(dp.groupBandW) or 1064
        local bh = tonumber(dp.groupBandH) or 78
        local bandName = (prefixes.groupBg or "mcfv_group") .. "_band"
        local bandHandle = UI.BuildPanel(bandName, dp.groupBandPart or "slot",
            bx, by, bw, bh, 2, nil, false)
        -- 文字挂到信息带中心片内部：root 级文本会被同级面板底图盖住变成暗色
        local bhost, bbx, bby, bax, bay = UI.HostOf(bandHandle, root, bx, by)
        -- 子控件坐标相对中心片左上角：需同时减去信息带原点 (bx,by) 与中心片边框
        local offX, offY = (bax - bbx) - bx, (bay - bby) - by
        UI.groupHeaderParts = { band = bandHandle, host = bhost, offX = offX, offY = offY,
            x = bx, y = by, w = bw, h = bh }
        -- 组序号胶囊（01 / 06）
        UI.Pill((prefixes.groupBg or "mcfv_group") .. "_idx",
            tonumber(dp.groupIdxX) or 44, tonumber(dp.groupIdxY) or 146,
            tonumber(dp.groupIdxW) or 64, tonumber(dp.groupIdxH) or 24,
            string.format("%02d / %02d", index, total),
            { on = true, part = dp.pillPart or "pill", onPart = dp.pillOnPart or "pill_on",
              textStyle = "Readout", z = 4, maxPx = (tonumber(dp.groupIdxW) or 64) - 10 })
        -- 组图缩略图
        local thumbName = prefixes.groupThumb or "mcfv_groupthumb"
        local thumb = DVText("GroupThumb", group.id)
        if type(thumb) == "string" then
            local ts = tonumber(dp.groupThumbSize) or 48
            AddImage(thumbName, thumb,
                (tonumber(dp.groupThumbX) or 118) + offX, (tonumber(dp.groupThumbY) or 135) + offY,
                ts, ts, bhost, 6)
        end
        -- 组标题
        local titleName = prefixes.groupTitle or "mcfv_grouptitle"
        local titleText = tostring(DVText("GroupText", group.id) or group.id)
        local titleW = tonumber(dp.groupTitleW) or 424
        local titleStyle = dp.groupTitleStyle or "Heading"
        AddText(titleName, FitTextPx(titleText, titleStyle, titleW),
            (tonumber(dp.groupTitleX) or 178) + offX, (tonumber(dp.groupTitleY) or 126) + offY,
            titleStyle, bhost, 6)
        RegisterClamp(titleName, titleW, titleStyle)
        -- 组提示（信息带内标题下方）
        local hintName = prefixes.groupHint or "mcfv_grouphint"
        local hint = tostring(DVText("GroupHint", group.id) or "")
        local hintStyle = dp.hintStyle or "Readout"
        local hintW = tonumber(dp.groupHintW) or tonumber(dp.hintW) or 424
        local hintMax = tonumber(dp.hintMaxLines) or 2
        local lines = LayoutTextPx(hint, hintStyle, hintW, hintMax)
        local names = UI.AddLines(hintName, lines,
            (tonumber(dp.groupHintX) or tonumber(dp.hintX) or 178) + offX,
            (tonumber(dp.groupHintY) or tonumber(dp.hintY) or 158) + offY,
            tonumber(dp.hintLineGap) or 16, hintStyle, bhost, hintW, hintMax)
        UI.groupHeaderParts.hintNames = names
    end)
end
-- 第 2 页底部：页脚提示 / 分组圆点 / 确认重置按钮 / 10 段进度块
local function BuildFooter(group, index, total)
    local cfg = Cfg()
    local dp = cfg.detailPage or {}
    local prefixes = cfg.prefixes or {}
    local root = EnsureRoot()
    UI.footerParts = { dots = {}, blocks = {} }
    WithScreen(function()
        local dotSize = tonumber(dp.dotSize) or 10
        local dotGap = tonumber(dp.dotGap) or 14
        local dotX = tonumber(dp.dotX) or 700
        local dotY = tonumber(dp.dotY) or 580
        for i = 1, total do
            local nm = (prefixes.pageDot or "mcfv_dot") .. "_" .. tostring(i)
            AddImage(nm, "MCFV_PILL_C", dotX + (i - 1) * dotGap, dotY, dotSize, dotSize, root, 6)
            AddCoverButton(nm .. "_BTN", dotX + (i - 1) * dotGap - 2, dotY - 2,
                dotSize + 4, dotSize + 4, root, 4000 + i, 21)
            UI.footerParts.dots[i] = { name = nm, x = dotX + (i - 1) * dotGap }
        end
        -- 页脚热键提示已移除（只保留分组圆点 / 按钮 / 进度块）
        local fhName = prefixes.detailFooter or "mcfv_dtlf"
        -- 10 段进度块（横向均分内容区 1064）
        local blocksY = tonumber(dp.blocksY) or 610
        local blocksH = tonumber(dp.blocksH) or 8
        local areaX = tonumber(dp.blocksX) or 28
        local areaW = tonumber(dp.blocksW) or 1064
        local n = math.max(1, math.min(10, total))
        local step = areaW / n
        for i = 1, 10 do
            local nm = fhName .. "_blk_" .. tostring(i)
            local on = (i <= n) and (i <= index)
            if i <= n then
                AddImage(nm, on and "MCFV_PILL_ON_C" or "MCFV_PILL_C",
                    math.floor(areaX + (i - 1) * step), blocksY, math.max(4, math.floor(step) - 4), blocksH, root, 5)
            end
            UI.footerParts.blocks[i] = { name = nm, exists = (i <= n), on = on, x = areaX + (i - 1) * step,
                w = math.max(4, math.floor(step) - 4), y = blocksY, h = blocksH }
        end
        -- 确认 / 重置 按钮：胶囊底图 + 内部居中文字 + 顶层透明点击层
        local confirmTxt = Text("btn_confirm_group", "确认本组")
        local resetTxt = Text("btn_reset_group", "重置")
        local cName = fhName .. "_confirm"
        local rName = fhName .. "_reset"
        local cX, cY = tonumber(dp.confirmX) or 858, tonumber(dp.confirmY) or 572
        local cW, cH = tonumber(dp.confirmW) or 112, tonumber(dp.confirmH) or 34
        local rX, rY = tonumber(dp.resetX) or 978, tonumber(dp.resetY) or 572
        local rW, rH = tonumber(dp.resetW) or 112, tonumber(dp.resetH) or 34
        local function FooterButton(name, text, x, y, w, h, part, id)
            local bg = UI.BuildPanel(name .. "_bg", part, x, y, w, h, 5, nil, false)
            local host, bbx2, bby2, bax2, bay2 = UI.HostOf(bg, root, x, y)
            local txtName = name .. "_TXT"
            AddText(txtName, text, 0, 0, "Normal", host, 8)
            if bg ~= nil and bg.rects ~= nil and bg.rects.c ~= nil then
                UI.RegisterCenter(txtName, host, bg.w, bg.h, bg.rects.c[1], bg.rects.c[2], 8, "Normal")
            end
            AddCoverButton(name, x, y, w, h, root, id, 21)
        end
        FooterButton(cName, confirmTxt, cX, cY, cW, cH, dp.pillOnPart or "pill_on", 5101)
        FooterButton(rName, resetTxt, rX, rY, rW, rH, dp.pillPart or "pill", 5102)
    end)
end
local function RefreshFooter()
    if UI.footerParts == nil then return end
    local DV = Grid.DetailVote
    local total = 1
    if DV ~= nil and type(DV.Groups) == "function" then
        local ok, groups = MCF_Invoke(DV.Groups)
        if ok and type(groups) == "table" then total = math.max(1, #groups) end
    end
    WithScreen(function()
        for i = 1, #(UI.footerParts.dots or {}) do
            local dot = UI.footerParts.dots[i]
            SetSprite(dot.name, (i == UI.detailIndex) and "MCFV_PILL_ON_C" or "MCFV_PILL_C")
        end
        local blocks = UI.footerParts.blocks or {}
        for i = 1, #blocks do
            local b = blocks[i]
            if b.exists then
                SetSprite(b.name, (i <= UI.detailIndex) and "MCFV_PILL_ON_C" or "MCFV_PILL_C")
            end
        end
    end)
end
-- 通用回退布局
function UI.BuildGenericLayout(ctx)
    local group = ctx.group
    local options = group.options or {}
    local dp = ctx.dp
    local count = #options
    local variant = "five"
    if count == 2 then variant = "duo"
    elseif count == 3 then variant = "tri"
    elseif count == 4 then variant = "quad"
    elseif count == 5 then variant = "five" end
    for k = 1, count do
        local x, y, w, h = 72, 238, 480, 260
        if variant == "duo" then
            x = (tonumber(dp.duoX) or 72) + (k - 1) * ((tonumber(dp.duoW) or 376) + (tonumber(dp.duoGapX) or 224))
            y, w, h = tonumber(dp.duoY) or 238, tonumber(dp.duoW) or 376, tonumber(dp.duoH) or 300
        elseif variant == "tri" then
            x = (tonumber(dp.triX) or 72) + (k - 1) * ((tonumber(dp.triW) or 244) + (tonumber(dp.triGapX) or 138))
            y, w, h = tonumber(dp.triY) or 230, tonumber(dp.triW) or 244, tonumber(dp.triH) or 324
        elseif variant == "quad" then
            x = (tonumber(dp.quadX) or 71) + (k - 1) * ((tonumber(dp.quadW) or 232) + (tonumber(dp.quadGapX) or 46))
            y, w, h = tonumber(dp.quadY) or 200, tonumber(dp.quadW) or 232, tonumber(dp.quadH) or 244
        elseif variant == "five" then
            local fiveW = tonumber(dp.fiveW) or 280
            local fiveH = tonumber(dp.fiveH) or 164
            local fiveGap = tonumber(dp.fiveGapX) or 20
            local panelW = tonumber(((ctx.cfg or Cfg()).panel or {}).width) or 1120
            if k <= 3 then
                x = (tonumber(dp.fiveX) or 130) + (k - 1) * (fiveW + fiveGap)
                y, w, h = tonumber(dp.fiveY) or 216, fiveW, fiveH
            else
                local rowCount = math.max(1, count - 3)
                local rowW = rowCount * fiveW + (rowCount - 1) * fiveGap
                local startX = math.floor((panelW - rowW) / 2 + 0.5)
                x = startX + (k - 4) * (fiveW + fiveGap)
                y, w, h = tonumber(dp.fiveRow2Y) or 392, fiveW, fiveH
            end
        end
        local prefix = (ctx.prefixes.optionBg or "mcfv_opt") .. string.format("_%d_%d", ctx.groupIndex, k)
        UI.Tile(prefix, group, options[k], ctx.groupIndex, k, x, y, w, h, variant, ctx.root)
    end
end
Grid.DetailLayouts.generic = {
    Build = function(ctx) UI.BuildGenericLayout(ctx) end,
    Refresh = function(ctx) UI.RefreshTiles() end,
}
-- 第 2 页：专属布局分发
function UI.BuildDetailPage()
    local cfg = Cfg()
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Groups) ~= "function" then return end
    local groups = DV.Groups()
    if #groups == 0 then return end
    if UI.detailIndex < 1 then UI.detailIndex = 1 end
    if UI.detailIndex > #groups then UI.detailIndex = #groups end
    local group = groups[UI.detailIndex]
    UI.tiles = {}
    local ctx = {
        UI = UI, cfg = cfg, dp = cfg.detailPage or {}, prefixes = cfg.prefixes or {},
        group = group, groupIndex = UI.detailIndex, groupCount = #groups,
        groups = groups, root = EnsureRoot(),
    }
    UI.context = ctx
    BuildGroupHeader(group, UI.detailIndex, #groups)
    WithScreen(function()
        local layoutName = (type(DV.CurrentLayout) == "function") and DV.CurrentLayout() or "generic"
        local mod = Grid.DetailLayouts[layoutName] or Grid.DetailLayouts.generic
        UI.activeLayout = mod
        if mod ~= nil and type(mod.Build) == "function" then
            MCF_Invoke(mod.Build, ctx)
        else
            UI.BuildGenericLayout(ctx)
        end
        -- 页脚提示（第 2 页）
        local ph = cfg.pageHint or {}
        local hintName = cfg.prefixes and cfg.prefixes.pageHint or "mcfv_pagehint"
        -- 第 2 页提示放在底部页脚区，不占第 1 页的页脚文本名字布局
    end)
    BuildFooter(group, UI.detailIndex, #groups)
end

-- ── 刷新 ─────────────────────────────────────────────────────────
function UI.Refresh()
    RefreshHeader()
    if UI.page == 1 then
        RefreshModePage()
    elseif UI.page == 2 then
        local DV = Grid.DetailVote
        if DV == nil or type(DV.Groups) ~= "function" then return end
        local groups = DV.Groups()
        local group = groups[UI.detailIndex]
        if group ~= nil then
            local ctx = UI.context or {}
            ctx.group = group
            ctx.groupIndex = UI.detailIndex
            ctx.groupCount = #groups
            if UI.activeLayout ~= nil and type(UI.activeLayout.Refresh) == "function" then
                MCF_Invoke(UI.activeLayout.Refresh, ctx)
            else
                UI.RefreshTiles()
            end
        end
        RefreshFooter()
    end
    if type(UI.ClampTexts) == "function" then UI.ClampTexts() end
end
-- ── 建页 / 切页 ──────────────────────────────────────────────────
function UI.ShowPage(page)
    local cfg = Cfg()
    if Panel ~= nil and type(Panel.MeasureScreen) == "function" then
        Panel.MeasureScreen(false)
    end
    if UI.page == page and UI.builtFor ~= nil then
        UI.Refresh()
        return
    end
    DeleteTracked()
    DestroyPanelPrefixes()
    if type(UI.ResetClamps) == "function" then UI.ResetClamps() end
    UI.texts = {}
    UI.centerInfo = {}
    UI.centerDirty = 3
    UI.modeCards = {}
    UI.tiles = {}
    UI.groupHeaderParts = nil
    UI.footerParts = nil
    UI.headerParts = nil
    UI.page = page
    if page == 1 then
        WithScreen(function() BuildHeader() end)
        UI.BuildModePage()
    elseif page == 2 then
        WithScreen(function() BuildHeader() end)
        UI.BuildDetailPage()
    end
    local groupCount = 0
    if type(Grid.DetailVote) == "table" and type(Grid.DetailVote.Groups) == "function" then
        local ok, groups = MCF_Invoke(Grid.DetailVote.Groups)
        if ok and type(groups) == "table" then groupCount = #groups end
    end
    UI.builtFor = tostring(page) .. ":" .. tostring(groupCount) .. ":" .. tostring(UI.detailIndex)
    UI.Refresh()
    -- 立即重画页头，避免切页时残留上一页的详情行造成重叠
    if type(Grid.Load) == "table" and type(Grid.Load.Paint) == "function" then
        MCF_Invoke(Grid.Load.Paint)
    end
end
-- 只重建第 2 页当前组的内容（换组 / 布局变化时）
function UI.RebuildDetailGroup()
    if UI.page ~= 2 then return end
    -- 清理当前第 2 页控件后重建（保留页头由 ShowPage 统一重建）
    UI.builtFor = nil
    UI.ShowPage(2)
end
-- 隐藏 / 关闭
function UI.Hide()
    DeleteTracked()
    DestroyPanelPrefixes()
    UI.page = 0
    UI.builtFor = nil
    UI.focusOption = nil
    UI.detailIndex = 1
    UI.modeCards = {}
    UI.tiles = {}
    UI.centerInfo = {}
    UI.centerDirty = 0
    UI.headerParts = nil
    UI.footerParts = nil
    UI.groupHeaderParts = nil
    UI.context = nil
    UI.activeLayout = nil
    if type(Grid) == "table" and (Grid.Load == nil or Grid.Load.shown ~= true) then
        local root = (Grid.Load and Grid.Load.NAME_ROOT) or "mcf_load_root"
        if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", root) end
    end
end
-- 屏幕原点或缩放变化时立即清掉旧坐标的投票页，让下一次 Step 用新屏幕尺寸重建归位
function UI.ForceRebuild()
    if UI.page == 0 and next(UI.controls or {}) == nil then return end
    DeleteTracked()
    DestroyPanelPrefixes()
    UI.page = 0
    UI.builtFor = nil
    UI.modeCards = {}
    UI.tiles = {}
    UI.texts = {}
    UI.centerInfo = {}
    UI.centerDirty = 0
    UI.headerParts = nil
    UI.footerParts = nil
    UI.groupHeaderParts = nil
    UI.detailProgress = {}
    UI.context = nil
    UI.activeLayout = nil
    if type(Grid) == "table" and (Grid.Load == nil or Grid.Load.shown ~= true) then
        local root = (Grid.Load and Grid.Load.NAME_ROOT) or "mcf_load_root"
        if type(DeleteControl) == "function" then
            WithScreen(function() MCF_Invoke(DeleteControl, "", root) end)
        end
    end
end
-- 决策：现在该显示哪一页（0 = 不显示）
function UI.WantedPage()
    if type(Vote) ~= "table" or type(Vote.IsActive) ~= "function" then return 0 end
    if Vote.IsActive() then return 1 end
    local DV = Grid.DetailVote
    if DV ~= nil and type(DV.IsActive) == "function" and DV.IsActive() then return 2 end
    return 0
end
-- 每帧驱动（由 load.lua 的 Update 调）
function UI.Step(frame)
    UI.lastFrame = tonumber(frame) or UI.lastFrame or 0
-- 屏幕尺寸未量完时不建投票页，等真实尺寸就绪再一次性按正确缩放/居中位置建好
    if type(MCF_ScreenMeasured) == "function" and MCF_ScreenMeasured() ~= true then
        if Panel ~= nil and type(Panel.MeasureScreen) == "function" then
            Panel.MeasureScreen(false)
        end
        return
    end
    local want = UI.WantedPage()
    if want == 0 then
        if UI.page ~= 0 then UI.Hide() end
        return
    end
    if want ~= UI.page then
        UI.builtFor = nil
        UI.detailIndex = 1
        UI.focusOption = nil
        UI.ShowPage(want)
        return
    end
    local every = 10
    local last = tonumber(UI.lastRefresh) or -1
    local f = tonumber(frame) or 0
    if f - last >= every then
        UI.lastRefresh = f
        UI.Refresh()
    end
    -- 居中文本按实测尺寸收敛（改字/重建后的接下来几帧）
    if (UI.centerDirty or 0) > 0 then
        UI.centerDirty = UI.centerDirty - 1
        WithScreen(function() UI.SettleCentered() end)
    end
end
-- 切到第 2 页某组（1 起始；循环）
local function GoGroup(index)
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Groups) ~= "function" then return false end
    local groups = DV.Groups()
    if #groups == 0 then return false end
    local idx = math.floor(tonumber(index) or 1)
    while idx < 1 do idx = idx + #groups end
    while idx > #groups do idx = idx - #groups end
    if idx == UI.detailIndex and UI.page == 2 then return true end
    UI.detailIndex = idx
    UI.focusOption = nil
    UI.RebuildDetailGroup()
    return true
end
UI.GoGroup = GoGroup
local function ConfirmCurrentGroup()
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Groups) ~= "function" then return false end
    local group = DV.Groups()[UI.detailIndex]
    if group == nil or type(group.options) ~= "table" or #group.options == 0 then return false end
    local chosen = nil
    if UI.focusOption ~= nil then
        for k = 1, #group.options do
            if group.options[k].id == UI.focusOption then chosen = group.options[k] end
        end
    end
    if chosen == nil then
        local localChoice = (type(DV.LocalVote) == "function") and DV.LocalVote(group.id) or nil
        for k = 1, #group.options do
            if group.options[k].id == localChoice then chosen = group.options[k] end
        end
    end
    if chosen == nil then chosen = group.options[1] end
    UI.focusOption = chosen.id
    local okReq, sent = MCF_Invoke(DV.Request, group.id, chosen.id)
    if not okReq or sent == false then
        UI.Refresh()
        return true
    end
    -- 本组选择完成：非最后一组直接进入下一组投票（最后一组停留）
    local groups = DV.Groups()
    if UI.detailIndex < #groups then
        GoGroup(UI.detailIndex + 1)
    else
        UI.Refresh()
    end
    return true
end
local function ResetCurrentGroup()
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Groups) ~= "function" then return false end
    local group = DV.Groups()[UI.detailIndex]
    if group == nil or type(group.options) ~= "table" or #group.options == 0 then return false end
    UI.focusOption = group.options[1].id
    MCF_Invoke(DV.Request, group.id, group.options[1].id)
    UI.Refresh()
    return true
end
-- 控件点击路由
function UI.OnControlActivated(name)
    if type(name) ~= "string" then return false end
    local cfg = Cfg()
    local prefixes = cfg.prefixes or {}
    local fhName = prefixes.detailFooter or "mcfv_dtlf"
    -- 页 2 底部按钮
    if name == fhName .. "_confirm" then
        ConfirmCurrentGroup()
        return true
    end
    if name == fhName .. "_reset" then
        ResetCurrentGroup()
        return true
    end
    -- 分页圆点
    local dotIdx = string.match(name, "^" .. (prefixes.pageDot or "mcfv_dot") .. "_(%d+)_BTN$")
    if dotIdx ~= nil then
        GoGroup(tonumber(dotIdx))
        return true
    end
    -- 页 1 模式卡（整卡按钮 / 文本 / 图片 / 九宫格切片）
    local modePrefix = prefixes.modeCard or "mcfv_mode"
    local escaped = string.gsub(modePrefix, "%-", "%%-")
    local indexText = string.match(name, "^" .. escaped .. "_(%d+)_BTN$")
        or string.match(name, "^" .. escaped .. "_(%d+)_C$")
        or string.match(name, "^" .. escaped .. "_(%d+)_TL$")
        or string.match(name, "^" .. (prefixes.modeTitle or "mcfv_modetitle") .. "_(%d+)$")
        or string.match(name, "^" .. (prefixes.modeCount or "mcfv_modecount") .. "_(%d+)$")
        or string.match(name, "^" .. (prefixes.modeCount or "mcfv_modecount") .. "_(%d+)_TXT$")
        or string.match(name, "^" .. (prefixes.modeCover or "mcfv_modecover") .. "_(%d+)$")
        or string.match(name, "^" .. (prefixes.modeDesc or "mcfv_modedesc") .. "_(%d+)_%d+$")
    if indexText ~= nil and type(Vote) == "table" and type(Vote.Options) == "function" then
        local index = tonumber(indexText)
        local options = Vote.Options()
        if index ~= nil and options[index] ~= nil then
            if type(Vote.OptionDisabled) == "function" and Vote.OptionDisabled(options[index]) then
                return true
            end
            MCF_Invoke(Vote.Request, options[index])
            UI.Refresh()
            return true
        end
    end
    -- 页 2 选项卡：name 形如 mcfv_opt_<gi>_<oi>_BTN / 文本 / 图片 / 胶囊
    local optPrefix = string.gsub(prefixes.optionBg or "mcfv_opt", "%-", "%%-")
    local gs, os = string.match(name, "^" .. optPrefix .. "_(%d+)_(%d+)_BTN$")
    if gs == nil then gs, os = string.match(name, "^" .. optPrefix .. "_(%d+)_(%d+)_C$") end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionTitle or "mcfv_opttitle") .. "_(%d+)_(%d+)$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionThumb or "mcfv_optthumb") .. "_(%d+)_(%d+)$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionDesc or "mcfv_optdesc") .. "_(%d+)_(%d+)$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionDesc or "mcfv_optdesc") .. "_(%d+)_(%d+)_%d+$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionCount or "mcfv_opt_count") .. "_(%d+)_(%d+)_TXT$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionMark or "mcfv_optmark") .. "_(%d+)_(%d+)_TXT$")
    end
    if gs == nil then
        gs, os = string.match(name, "^" .. (prefixes.optionMark or "mcfv_optmark") .. "_(%d+)_(%d+)_C$")
    end
    if gs ~= nil and os ~= nil and Grid.DetailVote ~= nil then
        local groups = Grid.DetailVote.Groups()
        local gi, oi = tonumber(gs), tonumber(os)
        local group = groups[gi]
        if group ~= nil then
            local option = (group.options or {})[oi]
            if option ~= nil then
                UI.focusOption = option.id
                local okReq, sent = MCF_Invoke(Grid.DetailVote.Request, group.id, option.id)
                if not okReq or sent == false then
                    UI.Refresh()
                    return true
                end
                if gi ~= UI.detailIndex and gi >= 1 and gi <= #groups then
                    -- 点到非当前组的卡片（理论上不显示，稳妥起见切过去）
                    UI.detailIndex = gi
                    UI.RebuildDetailGroup()
                elseif gi < #groups then
                    -- 选择完成后直接进入下一组详情投票
                    GoGroup(gi + 1)
                else
                    UI.Refresh()
                end
                return true
            end
        end
    end
    return false
end
-- 键盘：页 1 数字 1..4 选模式；页 2 1..9 选当前组选项 / ←→ 切组 / 回车确认 / 空格重置
function UI.OnKey(key, down)
    if down ~= true then return false end
    if type(key) ~= "string" then return false end
    local k = string.lower(key)
    if UI.page == 1 and type(Vote) == "table" and type(Vote.Options) == "function" then
        local index = tonumber(k)
        if index ~= nil then
            index = math.floor(index)
            local options = Vote.Options()
            if index >= 1 and index <= #options then
                if type(Vote.OptionDisabled) == "function" and Vote.OptionDisabled(options[index]) then
                    return true
                end
                MCF_Invoke(Vote.Request, options[index])
                UI.Refresh()
                return true
            end
        end
        return false
    end
    if UI.page == 2 and Grid.DetailVote ~= nil and type(Grid.DetailVote.Groups) == "function" then
        if k == "left" or k == "left arrow" or k == "arrowleft" then
            return GoGroup(UI.detailIndex - 1)
        end
        if k == "right" or k == "right arrow" or k == "arrowright" then
            return GoGroup(UI.detailIndex + 1)
        end
        if k == "return" or k == "enter" then
            return ConfirmCurrentGroup()
        end
        if k == "space" then
            return ResetCurrentGroup()
        end
        local groups = Grid.DetailVote.Groups()
        local group = groups[UI.detailIndex]
        if group == nil then return false end
        local index = tonumber(k)
        if index ~= nil then
            index = math.floor(index)
            local options = group.options or {}
            if index >= 1 and index <= #options then
                UI.focusOption = options[index].id
                local okReq, sent = MCF_Invoke(Grid.DetailVote.Request, group.id, options[index].id)
                if okReq and sent ~= false and UI.detailIndex < #groups then
                    GoGroup(UI.detailIndex + 1)
                else
                    UI.Refresh()
                end
                return true
            end
        end
    end
    return false
end
function UI.CycleFocus()  -- Tab：第 2 页切到下一组
    if UI.page ~= 2 then return false end
    return GoGroup(UI.detailIndex + 1)
end
function UI.IsVisible()
    return UI.page ~= 0
end
MCF_LOAD_TRACE["05_vote_ui_done"] = true