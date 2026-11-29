-- scripts/load/05_vote_ui.lua —— 两页投票界面
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["05_vote_ui"] = (tonumber(MCF_LOAD_TRACE["05_vote_ui"]) or 0) + 1
-- 需求：把后续所有投票轮次整合在同一个界面内、30 秒内固定玩家全部完成投票、
-- 每个投票项要有详细介绍和缩略图。
-- 实现：
-- · 同一块面板里的两页：
-- 页 1 = 模式投票（3 张大卡：缩略图 + 名称 + 票数 + 3 行介绍）
-- 页 2 = 详情投票（5 组，每组一组选项卡：缩略图 + 名称 + 票数）
-- · 页 1 结算后自动切页 2；页 2 可以一次把所有组都投掉。
-- · 每张卡片点一下就投（不选中、不确认），再点别的就是改选 —— 这正是
-- "30 秒内全部完成"的前提：没有任何二次确认。
-- · 控件全部按名字登记在图里，删的时候一批清掉（引擎不认"父控件删了子控件
-- 就自动没"）。
-- 关键约束：
-- · 本文件在**显示帧 OnUpdate** 里跑（建控件 / 改文本），这是纯本机表现；
-- · 点卡片只调 Vote.Request / DetailVote.Request，绝不直接改 data。
Grid = Grid or {}
Grid.VoteUI = Grid.VoteUI or {}
local UI = Grid.VoteUI
local __MCF_SCOPE = MCFModules.loading_ui
local Panel = __MCF_SCOPE and __MCF_SCOPE.Panel or nil
-- 每张卡片 / 选项卡登记的控件名（清理时按前缀扫）
UI.controls = {}
UI.parents = {}
UI.page = 0            -- 0 = 未显示，1 = 模式页，2 = 详情页
UI.builtFor = nil      -- 已建页面的指纹（模式 + 组数），变了就重建
UI.focusGroup = nil    -- 键盘投票的焦点组
UI.lastRefresh = -1
-- 文字取词：语言表 → 内置兜底
local function Text(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local text = MCF_Language.GetOr(key, nil)
        if type(text) == "string" then return text end
    end
    return fallback or ""
end
local function Fmt(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    if ok then return text end
    return fmt
end
local function Cfg()
    if type(LoadUIConfig) == "table" then return LoadUIConfig end
    return {}
end
local function PanelOrigin()
    local cfg = Cfg()
    local p = cfg.panel or {}
    return tonumber(p.width) or 860, tonumber(p.height) or 560
end
local function WithScreen(fn)  -- 控件操作统一切到屏幕帧
    local U = __MCF_SCOPE and __MCF_SCOPE.Util or nil
    if U ~= nil and type(U.WithControlFrame) == "function" then
        U.WithControlFrame(0, fn)
    else
        fn()
    end
end
-- 控件登记 / 清理
local function Track(name, parent)
    if type(name) == "string" and name ~= "" then
        UI.controls[#UI.controls + 1] = name
        UI.parents[name] = parent or ""
    end
    return name
end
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
-- 绝对屏幕坐标里加上"面板原点"（与 04_panel 一致）。
-- 见 04_panel.PlaceCentered 的注释：加载期布局脚本还没求值过，
-- 依赖 ScreenW/ScreenH 的写法会让控件看不见。
local function Origin()
    if Panel ~= nil and type(Panel.ScreenOrigin) == "function" then
        return Panel.ScreenOrigin()
    end
    return 0, 0
end
-- 文字 / 按钮 / 缩略图统一挂到加载面板的透明根控件下：
-- 引擎里同级的 text 和 sprite 谁压谁不稳定，父子控件才稳定（同 hotkeys 面板）。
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
    local pw, ph = 860, 560
    if Panel ~= nil and type(Panel.PanelSize) == "function" then
        local ok, w, h = pcall(Panel.PanelSize)
        if ok and type(w) == "number" and type(h) == "number" then pw, ph = w, h end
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
local function AddText(name, text, x, y, style, parent)
    if type(AddTextControl) ~= "function" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddTextControl, host, name, text, ANCHOR_TOP_LEFT or 0,
        { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = 6 },
        false, style or "Normal")
    if not ok then return nil end
    UI.texts = UI.texts or {}
    UI.texts[name] = tostring(text or "")
    return Track(name, host)
end
local function VoteLog(msg)
    if type(Log) ~= "function" then return end
    MCF_Invoke(Log, "[MCF.Load] vote: " .. tostring(msg))
end
-- 文本显示宽度估算（像素）：先按估算排版，真正的保险是 Refresh 里的实测收敛。
-- ASCII 约 0.55em（空格 0.34em）、西里尔（UTF-8 首字节 D0/D1）约 0.62em、全角 1em。
-- ★ 名义字号只是"控制单位"，引擎按玩家的界面缩放倍率渲染；实测宽度 / 名义宽度
-- 就是那个倍率（UI.pxScale），学到之后所有排版一次到位。
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
-- 每种样式的名义字宽：引擎的 Style 名 -> 1em 的控制单位数
local STYLE_EM = { Fine = 10, Readout = 8, Tip = 8, Normal = 12, Heading = 21, Title = 35 }
local function StyleEm(style)
    local em = STYLE_EM[style]
    if type(em) == "number" then return em end
    return STYLE_EM.Readout
end
-- 单字符名义宽度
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
-- 整串文字的名义宽度（不含界面缩放）
local function EstimateTextPx(text, style)
    if type(text) ~= "string" or text == "" then return 0 end
    local w = 0
    for ch in string.gmatch(text, UTF8_CHAR) do w = w + CharPx(ch, style) end
    return w
end
-- 已学到的界面缩放倍率；还没实测到时按 1（后续由 ClampTextWidths 纠正）
local function PxScale()
    local s = tonumber(UI.pxScale)
    if s ~= nil and s > 0.5 and s < 4 then return s end
    return 1
end
-- 全角字（3/4 字节 UTF-8：汉字 / 假名 / 全角标点）在名义宽度里占的比例。
-- 只有"全角为主"的样本才适合反推界面缩放：全角就是 1em、模型精确；
-- 纯 ASCII 样本要靠 0.55em 这个假设，反推出来的倍率会偏。
local function WideShare(text, style)
    local all = EstimateTextPx(text, style)
    if all <= 0 then return 0 end
    local wide = 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        if (string.byte(ch, 1) or 0) >= 0xE0 then wide = wide + CharPx(ch, style) end
    end
    return wide / all
end
-- 用一次实测宽度反推界面缩放；学到一次就固定（界面缩放整局不变）
local function LearnScale(text, style, w)
    if UI.pxScale ~= nil then return end
    local width = tonumber(w)
    if width == nil or width <= 0 then return end
    local est = EstimateTextPx(text, style)
    if est < 60 or WideShare(text, style) < 0.5 then return end
    local k = width / est
    if k > 0.5 and k < 4 then UI.pxScale = k end
end
-- 按像素宽度截断，末尾加 "…"；按字符切，不会切出半个汉字。
-- scale = 实际像素 / 名义像素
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
    return FitWithScale(text, style, maxPx, PxScale())
end
-- 折行（最多 maxLines 行）：每行都压在 maxPx 内，最后一行放不下时用 "…" 收尾。
-- realPx = 整串文字的实测宽度（有实测就按它反推字宽，比全局缩放更准）。
local function LayoutTextPx(text, style, maxPx, maxLines, realPx)
    text = tostring(text or "")
    local budget = tonumber(maxPx)
    if text == "" then return { "" } end
    if budget == nil or budget <= 0 then return { text } end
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
    -- 只切前 lines-1 行：最后一行整段交给 FitWithScale（放不下才截），
    -- 否则会多出一行顶出卡片。
    while i <= #chars and #out < lines - 1 do
        local ch, cw = chars[i], widths[i]
        if lineW + cw > budget and i > start then
            -- 需要断行：优先断在最近的空格（英文），否则断在当前字符前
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
        if rest ~= "" then
            out[#out + 1] = FitWithScale(rest, style, budget, scale)
        end
    end
    if #out == 0 then out[1] = text end
    return out
end
-- 登记"单行文本控件"的可用宽度 + 样式：卡片 / 分组里这些字都是**单行控件**，
-- 语言表一长就直接顶出卡片甚至顶出屏幕（俄语投票说明就是这样）。
-- 名义字号不是像素，真实 UI 有缩放，所以建完之后必须再用实测宽度收敛。
UI.clampNames = UI.clampNames or {}
UI.clampStyles = UI.clampStyles or {}
local clampDone = {}
local function RegisterClamp(name, maxPx, style)
    if type(name) ~= "string" then return end
    local budget = tonumber(maxPx)
    if budget == nil or budget <= 0 then return end
    UI.clampNames[name] = budget
    if type(style) == "string" then UI.clampStyles[name] = style end
end
-- 实测收敛：量到真实宽度后
-- · 反推界面缩放（长文本样本才用，短串误差大）→ 后续 FitTextPx / 折行一次到位；
-- · 超预算的控件按"实测宽度 / 名义宽度"的比例精确截断（比例法按字节算会过冲，
--   结果就是文字贴到卡片边框上）。
-- 每次刷新最多量 32 个（够铺满一整页），每个控件只处理一次。
local function ClampTextWidths()
    if type(GetControlSize) ~= "function" or type(SetControlText) ~= "function" then return end
    local budgetLeft = 32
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
                            VoteLog("text clamped: " .. name .. " " ..
                                math.floor(w) .. " -> " .. math.floor(budget))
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
-- 换页 / 重建时清空：控件名会复用，不清就会把新页的文字当成"已经量过"而漏截。
-- UI.pxScale 留着不清 —— 界面缩放全局不变，学到一次整局都受用。
function UI.ResetClamps()
    for k in pairs(clampDone) do clampDone[k] = nil end
    UI.clampNames = {}
    UI.clampStyles = {}
end
-- 实测收敛的调用点：Refresh 里在屏幕帧内跑一次；一次能扫完一整页（32 个），
-- 所以建页当帧的那一发就把估算误差全部纠掉，不会先甩一帧超宽的字出来。
function UI.ClampTexts()
    if next(UI.clampNames) == nil then return end
    WithScreen(function()
        ClampTextWidths()
    end)
end
local function AddImage(name, sprite, x, y, w, h, parent)
    if type(AddSpriteControl) ~= "function" or type(sprite) ~= "string" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddSpriteControl, host, name, sprite, ANCHOR_TOP_LEFT or 0,
        { x = w, y = h, z = 5 },
        { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = 5 }, false)
    if not ok then return nil end
    return Track(name, host)
end
local function SetText(name, text)
    if type(SetControlText) ~= "function" or name == nil then return end
    local p = (UI.parents and UI.parents[name]) or ""
    MCF_Invoke(SetControlText, p, name, tostring(text or ""))
end
local function SetSprite(name, sprite)
    if type(SetControlSprite) ~= "function" or name == nil or type(sprite) ~= "string" then return end
    if type(SetControlSpriteByParent) == "function" then
        MCF_Invoke(SetControlSpriteByParent, UI.parents[name] or "", name, sprite)
    else
        MCF_Invoke(SetControlSprite, name, sprite)
    end
end
-- 文本按钮（带尺寸 + 回调 id，和旧加载界面的做法一致）。
-- 显式给按钮一个矩形：不写大小时某些分辨率下点击区只有文字那一小块。
local function AddTextButton(name, text, x, y, w, h, style)
    if type(AddTextButtonControl) ~= "function" then return nil end
    local root = EnsureRoot()
    local ok = MCF_Invoke(AddTextButtonControl, root, name, text, ANCHOR_TOP_LEFT or 0,
        { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = 7 },
        false, style or "Normal")
    if not ok then return nil end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, root, name, { x = w, y = h, z = 0 })
    end
    return Track(name, root)
end
-- 透明按钮：卡片/选项卡的点击层。AddSpriteControl 只是图，不会触发
-- OnControlActivated；必须用 AddButtonControl（和 hotbar 的隐形按钮同招）。
local function AddCoverButton(name, x, y, w, h, parent, id)
    if type(AddButtonControl) ~= "function" then return nil end
    local host = parent or EnsureRoot()
    local ok = MCF_Invoke(AddButtonControl, host, name, "MCFP_EMPTY", ANCHOR_TOP_LEFT or 0,
        { x = w, y = h, z = 20 },
        { x = math.floor(x + 0.5), y = math.floor(y + 0.5), z = 20 }, "Normal")
    if not ok then return nil end
    if type(SetButtonCallback) == "function" and id ~= nil then
        MCF_Invoke(SetButtonCallback, host, name, id)
    end
    return Track(name, host)
end
local function Tint(name, tint)
    if type(SetControlColour) ~= "function" or type(Colour) ~= "function" then return end
    if type(tint) ~= "table" then return end
    local ok, col = pcall(Colour, tint[1] or 255, tint[2] or 255, tint[3] or 255, tint[4] or 255)
    if ok and col ~= nil then MCF_Invoke(SetControlColour, "", name, col) end
end
-- 页码点
function UI.BuildDots(count, current)
    local cfg = Cfg()
    local pages = cfg.pages or {}
    local prefixes = cfg.prefixes or {}
    for i = 1, count do
        local name = string.format("%s_%d", prefixes.pageDot or "mcfv_dot", i)
        local sprite = (i == current)
            and (pages.onSprite or "MCFV_CARD_ON_C")
            or (pages.offSprite or "MCFV_CARD_C")
        local size = tonumber(pages.dotSize) or 10
        AddImage(name, sprite,
            (tonumber(pages.x) or 28) + (i - 1) * (tonumber(pages.dotGap) or 18),
            tonumber(pages.y) or 166, size, size)
    end
end
-- 页 1：模式卡
function UI.BuildModePage()
    local cfg = Cfg()
    local root = EnsureRoot()
    local mc = cfg.modeCard or {}
    local prefixes = cfg.prefixes or {}
    local options = (type(Vote) == "table" and type(Vote.Options) == "function") and Vote.Options() or {}
    local counts = {}
    if type(Vote) == "table" and type(Vote.Tally) == "function" then
        local ok, got = MCF_Invoke(Vote.Tally)
        if ok and type(got) == "table" then counts = got end
    end
    local localChoice = (type(Vote) == "table" and type(Vote.LocalVote) == "function")
        and Vote.LocalVote() or nil
    local cardW = tonumber(mc.width) or 252
    local cardH = tonumber(mc.height) or 216
    local gapX = tonumber(mc.gapX) or 18
    local baseX = tonumber(mc.x) or 28
    local baseY = tonumber(mc.y) or 190
    local thumb = tonumber(mc.thumbSize) or 96
    UI.modeHandles = {}
    WithScreen(function()
        for i = 1, #options do
            local id = options[i]
            local x = baseX + (i - 1) * (cardW + gapX)
            local disabled = (type(Vote) == "table" and type(Vote.OptionDisabled) == "function")
                and Vote.OptionDisabled(id) or false
            local selected = (not disabled) and (localChoice == id)
            local suffix = string.format("_%d", i)
            -- 卡片底（九宫格）：禁用项固定置灰，不显示为已选择
            local handle = nil
            if Panel ~= nil then
                local tint = mc.tintNormal
                if disabled then
                    tint = mc.tintDim or { 150, 150, 158, 255 }
                elseif selected then
                    tint = mc.tintSelected
                end
                handle = Panel.Build((prefixes.modeCard or "mcfv_mode") .. suffix,
                    selected and (mc.onPart or "card_on") or (mc.part or "card"),
                    x, baseY, cardW, cardH, 1,   -- z=1：卡片压在面板底图（z=0）之上
                    { tint = tint }, root, false)
                if handle ~= nil then
                    Panel.PlaceCenteredHandle(handle)
                    for _, name in pairs(handle.controls) do Track(name) end
                end
            end
            UI.modeHandles[#UI.modeHandles + 1] = handle
            -- 文字 / 缩略图挂到卡片中心切片下：同一父级里 sprite 会压在 text 上，
            -- 挂到卡片自己下面才能保证文字在卡片底图之上。
            -- ax/ay：卡片中心片缺失时的兜底偏移。没有中心片时把文字按卡片
            -- 的绝对位置挂到 root 上，绝不能全部堆到面板左上角（(8,42) 重叠）。
            local host, bx, by, ax, ay = root, 0, 0, x, baseY
            if handle ~= nil and handle.controls.c ~= nil then
                host = handle.controls.c
                local b = Panel.BorderPx(handle.part)
                bx, by = b[1], b[3]
                ax, ay = 0, 0
            end
            -- 缩略图
            local thumbName = (prefixes.modeThumb or "mcfv_modethumb") .. suffix
            if type(Vote) == "table" and type(Vote.OptionThumb) == "function" then
                local ok, sprite = MCF_Invoke(Vote.OptionThumb, id)
                if ok and type(sprite) == "string" then
                    AddImage(thumbName, sprite,
                        (cardW - thumb) / 2 - bx + ax, (tonumber(mc.thumbY) or 12) - by + ay,
                        thumb, thumb, host)
                end
            end
            -- 名称
            local title = id
            if type(Vote) == "table" and type(Vote.OptionText) == "function" then
                local ok, text = MCF_Invoke(Vote.OptionText, id)
                if ok and type(text) == "string" then title = text end
            end
            AddText((prefixes.modeTitle or "mcfv_modetitle") .. suffix, title,
                10 - bx + ax, (tonumber(mc.titleY) or 116) - by + ay, mc.titleStyle or "Normal", host)
            -- 票数：禁用项不显示 0 票，避免看起来仍然可投
            local tally = counts[id] or 0
            local countText = disabled and "" or Fmt(Text("vote_count", "%d 票"), tally)
            AddText((prefixes.modeCount or "mcfv_modecount") .. suffix,
                countText,
                10 - bx + ax, (tonumber(mc.countY) or 136) - by + ay, mc.countStyle or "Readout", host)
            -- 介绍（最多 3 行：把 \n 拆开）
            local desc = ""
            if type(Vote) == "table" and type(Vote.OptionDesc) == "function" then
                local ok, text = MCF_Invoke(Vote.OptionDesc, id)
                if ok and type(text) == "string" then desc = text end
            end
            local lineGap = tonumber(mc.descLineGap) or 14
            local descY = (tonumber(mc.descY) or 156) - by
            local lineIndex = 0
            for line in string.gmatch(desc .. "\n", "([^\n]*)\n") do
                if lineIndex >= 3 then break end
                -- 单行控件：先按卡片内宽截断（末尾 "…"），Refresh 里再用实测宽度兜底。
                -- ★ 卡片只画前 3 行：语言表写成 4 行时第 4 行会被静默丢掉，别给语言表留悬念。
                local descName = (prefixes.modeDesc or "mcfv_modedesc") .. suffix .. "_" .. tostring(lineIndex + 1)
                local descBudget = cardW - 20
                local descStyle = mc.descStyle or "Readout"
                AddText(descName, FitTextPx(line, descStyle, descBudget),
                    10 - bx + ax, descY + lineIndex * lineGap + ay, descStyle, host)
                RegisterClamp(descName, descBudget, descStyle)
                lineIndex = lineIndex + 1
            end
            -- ★ 点击层必须是**按钮**且不能是卡片的父级：Forts 里按钮的子控件
            -- （文字 / 缩略图）不渲染，所以卡片本体用 sprite，点击另建透明覆盖层。
            -- 禁用项不建按钮：连“可点击但请求被拒”的手感都不给。
            if not disabled then
                AddCoverButton((prefixes.modeCard or "mcfv_mode") .. suffix .. "_BTN",
                    x, baseY, cardW, cardH, root, 1000 + i)
            end
        end
    end)
end
-- 页 2：详情分组
function UI.BuildDetailPage()
    local cfg = Cfg()
    local root = EnsureRoot()
    local g = cfg.group or {}
    local prefixes = cfg.prefixes or {}
    local DV = Grid.DetailVote
    if DV == nil or type(DV.Groups) ~= "function" then return end
    local groups = DV.Groups()
    local groupW = tonumber(g.width) or 268
    local groupH = tonumber(g.height) or 138
    local gapX = tonumber(g.gapX) or 8
    local gapY = tonumber(g.gapY) or 10
    local baseX = tonumber(g.x) or 28
    local baseY = tonumber(g.y) or 186
    local optW = tonumber(g.optW) or 41
    local optH = tonumber(g.optH) or 78
    local optGapX = tonumber(g.optGapX) or 3
    local optGapY = tonumber(g.optGapY) or 3
    local optPerRow = math.max(1, math.floor(tonumber(g.optPerRow) or 1))
    local optX = tonumber(g.optX) or 4
    local optY = tonumber(g.optY) or 40
    local thumb = tonumber(g.optThumbSize) or 28
    -- 每行几列来自配置（生存对抗 5 组 → 3 列 × 2 行）。
    -- 列数变了只改 config/LoadUI.lua，这里不写死。
    local columns = math.max(1, math.floor(tonumber(g.columns) or 2))
    UI.detailHandles = {}
    WithScreen(function()
        for i = 1, #groups do
            local group = groups[i]
            local col = (i - 1) % columns
            local row = math.floor((i - 1) / columns)
            local gx = baseX + col * (groupW + gapX)
            local gy = baseY + row * (groupH + gapY)
            local suffix = string.format("_%d", i)
            -- 组底
            local handle = nil
            if Panel ~= nil then
                handle = Panel.Build((prefixes.groupBg or "mcfv_group") .. suffix,
                    g.part or "card", gx, gy, groupW, groupH, 1, nil, root)  -- z=1：压住面板底
                if handle ~= nil then
                    Panel.PlaceCenteredHandle(handle)
                    for _, name in pairs(handle.controls) do Track(name) end
                end
            end
            UI.detailHandles[#UI.detailHandles + 1] = handle
            local ghost, gbx, gby, gax, gay = root, 0, 0, gx, gy
            if handle ~= nil and handle.controls.c ~= nil then
                ghost = handle.controls.c
                local b = Panel.BorderPx(handle.part)
                gbx, gby = b[1], b[3]
                gax, gay = 0, 0
            end
            -- 组标题 + 组说明。可用宽度 = 分组宽 - 左内缩 16 - 右侧余量 10。
            -- 标题是**单行**；说明允许**两行**（组卡片下半部到选项卡之间还有一行的高度），
            -- 长句折行而不是被截断 —— 说明本来就是给玩家读的，截掉等于没有。
            -- 两处都先按估算排版，Refresh 里再用实测宽度兜底收一刀。
            local groupBudget = groupW - 26
            local titleName = (prefixes.groupTitle or "mcfv_grouptitle") .. suffix
            local titleStyle = g.titleStyle or "Normal"
            AddText(titleName, FitTextPx(DV.GroupText(group.id), titleStyle, groupBudget),
                16 - gbx + gax, (tonumber(g.titleY) or 12) - gby + gay, titleStyle, ghost)
            RegisterClamp(titleName, groupBudget, titleStyle)
            UI.groupTitleNames = UI.groupTitleNames or {}
            UI.groupTitleNames[group.id] = titleName
            local hintName = (prefixes.groupHint or "mcfv_grouphint") .. suffix
            local hintStyle = g.hintStyle or "Readout"
            local hintX = 16 - gbx + gax
            local hintY = (tonumber(g.hintY) or 30) - gby + gay
            local hintGap = tonumber(g.hintLineGap) or 12
            local hintMaxLines = math.max(1, math.floor(tonumber(g.hintMaxLines) or 2))
            local hintLines = LayoutTextPx(DV.GroupHint(group.id), hintStyle, groupBudget, hintMaxLines)
            for li = 1, #hintLines do
                -- 第一行沿用老控件名（外部按前缀清理 / 检索都不受影响）
                local nm = (li == 1) and hintName or (hintName .. "_" .. tostring(li))
                AddText(nm, hintLines[li], hintX, hintY + (li - 1) * hintGap, hintStyle, ghost)
                RegisterClamp(nm, groupBudget, hintStyle)
            end
            -- 选项卡
            local options = group.options or {}
            local localChoice = DV.LocalVote(group.id)
            local counts = DV.Tally(group.id)
            for k = 1, #options do
                local option = options[k]
                local ocol = (k - 1) % optPerRow
                local orow = math.floor((k - 1) / optPerRow)
                local ox = gx + optX + ocol * (optW + optGapX)
                local oy = gy + optY + orow * (optH + optGapY)
                local oSuffix = string.format("_%d_%d", i, k)
                local selected = (localChoice == option.id)
                local oh = nil
                if Panel ~= nil then
                    oh = Panel.Build((prefixes.optionBg or "mcfv_opt") .. oSuffix,
                        selected and (g.optOnPart or "card_on") or (g.optPart or "slot"),
                        ox, oy, optW, optH, 2,   -- z=2：选项压住组底（z=1）
                        { tint = selected and (cfg.modeCard or {}).tintSelected
                            or (cfg.modeCard or {}).tintNormal }, root, false)
                    if oh ~= nil then
                        Panel.PlaceCenteredHandle(oh)
                        for _, name in pairs(oh.controls) do Track(name) end
                    end
                end
                local ohost, obx, oby, oax, oay = root, 0, 0, ox, oy
                if oh ~= nil and oh.controls.c ~= nil then
                    ohost = oh.controls.c
                    local b = Panel.BorderPx(oh.part)
                    obx, oby = b[1], b[3]
                    oax, oay = 0, 0
                end
                local othumb = (prefixes.optionThumb or "mcfv_optthumb") .. oSuffix
                if type(DV.OptionThumb) == "function" then
                    local ok, sprite = MCF_Invoke(DV.OptionThumb, group.id, option.id)
                    if ok and type(sprite) == "string" then
                        AddImage(othumb, sprite, (tonumber(g.optThumbX) or 6) - obx + oax,
                            (tonumber(g.optThumbY) or 6) - oby + oay, thumb, thumb, ohost)
                    end
                end
                -- 名称：图标右侧的单行文本，可用宽度 = optW - optTitleX - 3。
                -- optW 必须给够（当前 2 格/行 × 144 宽）：格宽不足时中文四字名
                -- （丘陵·极端）和俄语长名会被折行，折出来的第二行把票数顶出格子底边，
                -- 而且只有折行的格子被撑高，同一行高矮不齐。
                local optTitleName = (prefixes.optionTitle or "mcfv_opttitle") .. oSuffix
                local optTitleX = tonumber(g.optTitleX) or 3
                local optTitleBudget = optW - optTitleX - 3
                if optTitleBudget < 12 then optTitleBudget = 12 end
                local optTitleStyle = g.optTitleStyle or "Readout"
                local optTitleGap = tonumber(g.optTitleLineGap) or 10
                local optTitleMaxLines = math.max(1, math.floor(tonumber(g.optTitleMaxLines) or 2))
                local optTitleY = tonumber(g.optTitleY) or 24
                local titleLines = LayoutTextPx(DV.OptionText(group.id, option.id),
                    optTitleStyle, optTitleBudget, optTitleMaxLines)
                -- 记下这张选项的名称行数：Refresh 要按行数逐行上色 / 清控件
                UI.optionTitleLines = UI.optionTitleLines or {}
                UI.optionTitleLines[oSuffix] = #titleLines
                for li = 1, #titleLines do
                    -- 第一行沿用老控件名（外部按前缀清理 / 检索都不受影响）
                    local nm = (li == 1) and optTitleName or (optTitleName .. "_" .. tostring(li))
                    AddText(nm, titleLines[li], optTitleX - obx + oax,
                        optTitleY + (li - 1) * optTitleGap - oby + oay, optTitleStyle, ohost)
                    RegisterClamp(nm, optTitleBudget, optTitleStyle)
                end
                -- 票数落在名称实际占用的行之后（单行名称时就是 optCountY）
                local optCountName = (prefixes.optionCount or "mcfv_optcount") .. oSuffix
                local optCountX = tonumber(g.optCountX) or 3
                local optCountY = tonumber(g.optCountY) or 36
                local countY = math.max(optCountY,
                    optTitleY + #titleLines * optTitleGap)
                AddText(optCountName,
                    FitTextPx(tostring(counts[option.id] or 0), g.optCountStyle or "Readout",
                        optW - optCountX - 3),
                    optCountX - obx + oax,
                    countY - oby + oay, g.optCountStyle or "Readout", ohost)
                AddCoverButton((prefixes.optionBg or "mcfv_opt") .. oSuffix .. "_BTN",
                    ox, oy, optW, optH, root, 2000 + (i - 1) * 100 + k)
            end
        end
    end)
end
-- 刷新（每 LoadUpdateFrames 帧一次）
function UI.Refresh()
    local cfg = Cfg()
    local prefixes = cfg.prefixes or {}
    local DV = Grid.DetailVote
    if UI.page == 1 then
        if type(Vote) ~= "table" then return end
        local counts = {}
        if type(Vote.Tally) == "function" then
            local ok, got = MCF_Invoke(Vote.Tally)
            if ok and type(got) == "table" then counts = got end
        end
        local localChoice = (type(Vote.LocalVote) == "function") and Vote.LocalVote() or nil
        local options = (type(Vote.Options) == "function") and Vote.Options() or {}
        local mc = cfg.modeCard or {}
        WithScreen(function()
            for i = 1, #options do
                local id = options[i]
                local suffix = string.format("_%d", i)
                local disabled = (type(Vote.OptionDisabled) == "function")
                    and Vote.OptionDisabled(id) or false
                SetText((prefixes.modeCount or "mcfv_modecount") .. suffix,
                    disabled and "" or Fmt(Text("vote_count", "%d 票"), counts[id] or 0))
                -- 选中态换切片 + 换色；禁用项始终置灰
                local handle = UI.modeHandles and UI.modeHandles[i]
                if Panel ~= nil and handle ~= nil then
                    local selected = (not disabled) and (localChoice == id)
                    Panel.SetSprite(handle,
                        selected and (mc.onPart or "card_on") or (mc.part or "card"))
                    local tint = mc.tintDim or { 150, 150, 158, 255 }
                    if not disabled then
                        tint = selected and mc.tintSelected or mc.tintNormal
                    end
                    Panel.SetTint(handle, tint)
                    local titleName = (prefixes.modeTitle or "mcfv_modetitle") .. suffix
                    Tint(titleName, tint)
                end
            end
        end)
    elseif UI.page == 2 then
        if DV == nil or type(DV.Groups) ~= "function" then return end
        local groups = DV.Groups()
        WithScreen(function()
            for i = 1, #groups do
                local group = groups[i]
                local suffix = string.format("_%d", i)
                local counts = DV.Tally(group.id)
                local localChoice = DV.LocalVote(group.id)
                local options = group.options or {}
                for k = 1, #options do
                    local option = options[k]
                    local oSuffix = string.format("_%d_%d", i, k)
                    SetText((prefixes.optionCount or "mcfv_optcount") .. oSuffix,
                        tostring(counts[option.id] or 0))
                    local titleName = (prefixes.optionTitle or "mcfv_opttitle") .. oSuffix
                    -- 名称可能折成多行：每一行都要跟着换色，否则只有第一行高亮
                    local tint = (localChoice == option.id)
                        and (cfg.modeCard or {}).tintSelected
                        or (cfg.modeCard or {}).tintNormal
                    local lineCount = (UI.optionTitleLines and UI.optionTitleLines[oSuffix]) or 1
                    for li = 1, lineCount do
                        local nm = (li == 1) and titleName or (titleName .. "_" .. tostring(li))
                        Tint(nm, tint)
                    end
                end
                -- 焦点组高亮（键盘 1..9 投给焦点组）
                local titleName = UI.groupTitleNames and UI.groupTitleNames[group.id]
                if titleName ~= nil then
                    Tint(titleName, (UI.focusGroup == group.id)
                        and (cfg.modeCard or {}).tintSelected or nil)
                end
            end
        end)
    end
    -- 文字实测收敛：估算按"字号 = 像素"假设，真实 UI 有缩放；
    -- 这里量一次真实宽度，超宽的再截一刀（每个控件只做一次，之后直接跳过）。
    if type(UI.ClampTexts) == "function" then UI.ClampTexts() end
end
-- 建页 / 切页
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
    if type(UI.ResetClamps) == "function" then UI.ResetClamps() end
    UI.texts = {}
    UI.groupTitleNames = {}
    UI.modeHandles = {}
    UI.detailHandles = {}
    UI.optionTitleLines = {}
    UI.page = page
    -- 两页是自动推进的（模式投票结算后直接进详情页），不提供翻页按钮。
    if page == 1 then
        UI.BuildModePage()
        UI.BuildDots(2, 1)
    elseif page == 2 then
        UI.BuildDetailPage()
        UI.BuildDots(2, 2)
    end
    -- 指纹：页号 + 当前模式的组数。模式变了（不同分组的详情页）要重建。
    local groupCount = 0
    if type(Grid.DetailVote) == "table" and type(Grid.DetailVote.Groups) == "function" then
        local ok, groups = MCF_Invoke(Grid.DetailVote.Groups)
        if ok and type(groups) == "table" then groupCount = #groups end
    end
    UI.builtFor = tostring(page) .. ":" .. tostring(groupCount)
    UI.Refresh()
end
-- 隐藏 / 关闭
-- ★ 只清投票界面自己的九宫格：加载界面骨架（前缀 mcf_load_root）由
-- Grid.Load.DeleteControls 管，这里一起清会把进度面板也删掉。
function UI.Hide()
    DeleteTracked()
    if Panel ~= nil then
        local cfg = Cfg()
        local prefixes = cfg.prefixes or {}
        local cardPrefix = prefixes.modeCard or "mcfv_mode"
        local groupPrefix = prefixes.groupBg or "mcfv_group"
        local optPrefix = prefixes.optionBg or "mcfv_opt"
        for prefix in pairs(Panel.HANDLES) do
            if string.sub(prefix, 1, #cardPrefix) == cardPrefix
                or string.sub(prefix, 1, #groupPrefix) == groupPrefix
                or string.sub(prefix, 1, #optPrefix) == optPrefix then
                Panel.DestroyPrefix(prefix)
            end
        end
    end
    UI.page = 0
    UI.builtFor = nil
    UI.focusGroup = nil
    UI.groupTitleNames = {}
    UI.modeHandles = {}
    UI.detailHandles = {}
    UI.optionTitleLines = {}
    -- 加载界面已经收起时，投票页的透明根也要一起删，避免它继续挡住鼠标。
    if type(Grid) == "table" and (Grid.Load == nil or Grid.Load.shown ~= true) then
        local root = (Grid.Load and Grid.Load.NAME_ROOT) or "mcf_load_root"
        if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", root) end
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
    local want = UI.WantedPage()
    if want == 0 then
        if UI.page ~= 0 then UI.Hide() end
        return
    end
    if want ~= UI.page then
        UI.builtFor = nil
        UI.ShowPage(want)
        return
    end
    -- 同一页也要刷新计数与选中态
    local every = 10
    local last = tonumber(UI.lastRefresh) or -1
    local f = tonumber(frame) or 0
    if f - last >= every then
        UI.lastRefresh = f
        UI.Refresh()
    end
end
-- 控件点击路由
function UI.OnControlActivated(name)
    if type(name) ~= "string" then return false end
    local cfg = Cfg()
    local pager = cfg.pager or {}
    -- 翻页按钮
    if name == (pager.prevName or "mcf_vote_prev") then
        if UI.page == 2 then UI.ShowPage(1) end
        return true
    end
    if name == (pager.nextName or "mcf_vote_next") then
        if UI.page == 1 and Grid.DetailVote ~= nil
            and type(Grid.DetailVote.IsActive) == "function"
            and Grid.DetailVote.IsActive() then
            UI.ShowPage(2)
        end
        return true
    end
    -- 模式卡：name 里带 _<i> 后缀
    local prefixes = cfg.prefixes or {}
    local modePrefix = prefixes.modeCard or "mcfv_mode"
    local indexText = string.match(name, "^" .. modePrefix:gsub("%-", "%%-") .. "_(%d+)_C$")
        or string.match(name, "^" .. modePrefix:gsub("%-", "%%-") .. "_(%d+)_TL$")
        or string.match(name, "^mcfv_mode_(%d+)_BTN$")
        or string.match(name, "^mcfv_modetitle_(%d+)$")
        or string.match(name, "^mcfv_modecount_(%d+)$")
        or string.match(name, "^mcfv_modethumb_(%d+)$")
        or string.match(name, "^mcfv_modedesc_(%d+)_%d+$")
    if indexText ~= nil and type(Vote) == "table" and type(Vote.Options) == "function" then
        local index = tonumber(indexText)
        local options = Vote.Options()
        if index ~= nil and options[index] ~= nil then
            if type(Vote.OptionDisabled) == "function" and Vote.OptionDisabled(options[index]) then
                return true  -- 禁用卡片：吞掉点击，不发送选票
            end
            MCF_Invoke(Vote.Request, options[index])
            UI.Refresh()
            return true
        end
    end
    -- 选项卡：name 形如 mcfv_opt_<group>_<option>_C
    local optPrefix = prefixes.optionBg or "mcfv_opt"
    local gs, os = string.match(name, "^" .. optPrefix:gsub("%-", "%%-") .. "_(%d+)_(%d+)_C$")
    if gs == nil then gs, os = string.match(name, "^mcfv_opt_(%d+)_(%d+)_BTN$") end
    if gs == nil then gs, os = string.match(name, "^mcfv_opttitle_(%d+)_(%d+)$") end
    if gs == nil then gs, os = string.match(name, "^mcfv_optcount_(%d+)_(%d+)$") end
    if gs == nil then gs, os = string.match(name, "^mcfv_optthumb_(%d+)_(%d+)$") end
    if gs ~= nil and os ~= nil and Grid.DetailVote ~= nil then
        local groups = Grid.DetailVote.Groups()
        local group = groups[tonumber(gs)]
        if group ~= nil then
            local option = (group.options or {})[tonumber(os)]
            if option ~= nil then
                UI.focusGroup = group.id
                MCF_Invoke(Grid.DetailVote.Request, group.id, option.id)
                UI.Refresh()
                return true
            end
        end
    end
    return false
end
-- 键盘投票：页 1 按 1..3 选模式；页 2 按 1..9 投给焦点组
function UI.OnKey(key, down)
    if down ~= true then return false end
    local index = tonumber(key)
    if index == nil then return false end
    index = math.floor(index)
    if UI.page == 1 and type(Vote) == "table" and type(Vote.Options) == "function" then
        local options = Vote.Options()
        if index >= 1 and index <= #options then
            if type(Vote.OptionDisabled) == "function" and Vote.OptionDisabled(options[index]) then
                return true  -- 禁用卡片：数字键也不提交选票
            end
            MCF_Invoke(Vote.Request, options[index])
            UI.Refresh()
            return true
        end
        return false
    end
    if UI.page == 2 and Grid.DetailVote ~= nil and type(Grid.DetailVote.Groups) == "function" then
        local groups = Grid.DetailVote.Groups()
        -- Tab（key = "tab"）切焦点组
        local group = nil
        for i = 1, #groups do
            if groups[i].id == UI.focusGroup then group = groups[i] end
        end
        if group == nil and groups[1] ~= nil then
            group = groups[1]
            UI.focusGroup = group.id
        end
        if group == nil then return false end
        local options = group.options or {}
        if index >= 1 and index <= #options then
            MCF_Invoke(Grid.DetailVote.Request, group.id, options[index].id)
            UI.Refresh()
            return true
        end
    end
    return false
end
function UI.CycleFocus()  -- Tab：焦点组循环（页 2）
    if UI.page ~= 2 or Grid.DetailVote == nil or type(Grid.DetailVote.Groups) ~= "function" then
        return false
    end
    local groups = Grid.DetailVote.Groups()
    if #groups == 0 then return false end
    local current = 1
    for i = 1, #groups do
        if groups[i].id == UI.focusGroup then current = i end
    end
    local nextIndex = current % #groups + 1
    UI.focusGroup = groups[nextIndex].id
    UI.Refresh()
    return true
end
function UI.IsVisible()
    return UI.page ~= 0
end
MCF_LOAD_TRACE["05_vote_ui_done"] = true
