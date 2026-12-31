-- scripts/mode/bloodmoon/11_shop_ui.lua —— 血月筑城商店：村民商店 6×6 网格面板（纯本机表现）
-- 复用起床战争村民商店（09_bw_shop*.lua）的视觉与交互骨架：
-- 6 列 × 6 行格子、31/36 绿色羊毛翻页槽、图标 + 数量/等级角标、悬停高亮与 TipRender 提示框、
-- 标题/页名/页码/状态行与底部夜烬余额、打开商店时联动背包并贴在背包一侧。
-- 购买只调 B.RequestBuy 走共同事件；不写共享 data、不用本地数据改游戏状态。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local S = {}
Grid.BloodmoonShop = S
B.ShopUI = S
local PFX = "mcf_bm_shop_"
S.PFX = PFX
S.ROOT = PFX .. "root"
S.BD = PFX .. "bd_"
S.SLOT = PFX .. "slot_"
S.ICON = PFX .. "icon_"
S.CNT = PFX .. "cnt_"
S.HL = PFX .. "hl"
S.TITLE = PFX .. "title"
S.PAGENAME = PFX .. "pagename"
S.PAGE = PFX .. "page"
S.STATUS = PFX .. "status"
S.WALLET = PFX .. "wallet"
S.HINT = PFX .. "hint"
S.CLOSE_BG = PFX .. "close_bg"
S.CLOSE_LABEL = PFX .. "close_x"
S.TIP = PFX .. "tip"
S.TIP_PFX = PFX .. "tip_"
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local parentMemo = {}
local DEFAULTS = {
    PageCategories = { "supply", "buff", "defense", "gear", "armor", "food", "item" }, Pages = nil,
    Cols = 6, Rows = 6, ItemSlots = 34, PrevPos = 31, NextPos = 36, SlotCount = 36,
    x = 18, y = 75, cell = 48, icon = 44,
    padX = 14, padY = 14, titleH = 58, footerH = 32,
    followInventory = true, inventoryGap = 16, screenMargin = 12,
    scale = 2, zBase = 14,
    PageIcon = "MCF_ICON_GREEN_WOOL", PageIconFallback = "MCFP_JEI_SLOT",
    SlotSprite = "MCFP_JEI_SLOT", BgSprite = "MCFP_TIP_SOLID", BgFallback = "MCFP_JEI_SLOT",
    HoverSprite = "MCFP_HOVER_2", HoverFallback = "MCFP_HOVER_BORDER",
    TextStyle = "Normal", TitleStyle = "Normal",
    BgColour = { 20, 22, 28, 242 }, BorderColour = { 86, 74, 92, 255 },
    SlotTint = { 176, 180, 192, 255 }, DisabledTint = { 96, 96, 104, 255 },
    White = { 255, 255, 255, 255 }, Text = { 232, 234, 240, 255 }, Muted = { 168, 172, 182, 255 },
    Count = { 226, 226, 232, 255 }, Red = { 255, 96, 96, 255 }, Green = { 130, 220, 150, 255 },
    Gold = { 255, 200, 113, 255 }, Accent = { 255, 142, 96, 255 },
    TipBg = { 8, 8, 10, 235 }, TipPadX = 9, TipPadY = 7, TipLineH = 16,
    TipMinW = 128, TipMaxW = 300, TipMaxLines = 16,
    StatusHoldFrames = 180, RetryGapFrames = 30, AliveCheckFrames = 20, ScreenTtlFrames = 30,
    DataRefreshFrames = 5, InventorySyncFrames = 20,
    CloseSize = 20, CloseMargin = 8,
    CloseBg = { 186, 46, 52, 255 }, CloseBgHover = { 224, 68, 72, 255 },
    CloseTextColour = { 255, 255, 255, 255 }, CloseTextStyle = "Normal",
    PageColour = { 226, 206, 150, 255 },
    HintLangKey = "bm_shop_villager_hint",
    PrevLangKey = "bm_shop_prev_page", NextLangKey = "bm_shop_next_page",
}
S.visible = false
S.built = false
S.page = 1
S.frames = 0
-- 读取商店配置表（纯本机配置，不修改原表）
local function Cfg()
    local raw = type(B.Config) == "function" and B.Config() or nil
    return (type(raw) == "table" and type(raw.ShopUI) == "table") and raw.ShopUI or {}
end
-- 数值读取：非法或缺失时取兜底
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 多语言取词：优先 MCF_Lang，其次 MCF_Language.GetOr，最后兜底中文
local function Lang(key, zh, en)
    if type(key) == "string" and key ~= "" then
        if type(MCF_Lang) == "function" then
            local ok, text = MCF_Invoke(MCF_Lang, key, zh, en or zh)
            if ok and type(text) == "string" and text ~= "" then return text end
        end
        if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
            local ok, text = MCF_Invoke(MCF_Language.GetOr, key, nil)
            if ok and type(text) == "string" and text ~= "" then return text end
        end
    end
    return zh
end
-- 带默认兜底的词条查询
local function TextKey(key, fallback)
    if type(key) == "string" and key ~= "" and type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local ok, got = MCF_Invoke(MCF_Language.GetOr, key, nil)
        if ok and type(got) == "string" and got ~= "" then return got end
    end
    return fallback or key or ""
end
-- 背包 UI 模块上下文（同一 Lua 环境内共享）
local function InvScope()
    if type(MCFModules) == "table" and type(MCFModules.inventory_ui) == "table" then
        return MCFModules.inventory_ui
    end
    return nil
end
-- 在屏幕控件坐标系（FRAME_SCREEN = 0）下执行函数并恢复原坐标系
local function RunScreen(fn)
    if type(fn) ~= "function" then return false end
    local scope = InvScope()
    if scope ~= nil and type(scope.RunScreen) == "function" then
        local ok, ret = MCF_Invoke(scope.RunScreen, fn)
        return ok and ret ~= false
    end
    local prev = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then prev = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local ok, ret = pcall(fn)
    if prev ~= nil and type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, prev) end
    return ok and ret ~= false
end
-- 颜色表转引擎 Colour（无 Colour 时原样传数组，测试桩可用）
local function ToColour(t)
    if type(t) ~= "table" then return nil end
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, t[1] or 255, t[2] or 255, t[3] or 255, t[4] or 255)
        if ok and col ~= nil then return col end
    end
    return t
end
-- 读配置颜色并夹成 4 段整数数组
local function ReadColour(v, fallback)
    if type(v) ~= "table" then return fallback end
    local r, g, b = tonumber(v[1]), tonumber(v[2]), tonumber(v[3])
    if r == nil or g == nil or b == nil then return fallback end
    return { math.floor(r), math.floor(g), math.floor(b), math.floor(tonumber(v[4]) or 255) }
end
-- 逻辑屏幕宽高（缓存 ttl 帧，避免每帧重复探针查询）
local function ScreenSize(force)
    local ttl = tonumber(Cfg().ScreenTtlFrames) or 30
    if not force and S.screenCache ~= nil and (S.frames - (S.screenFrame or -100000)) < ttl then
        return S.screenCache[1], S.screenCache[2]
    end
    local sw, sh = nil, nil
    if type(MCF_ScreenSize) == "function" then
        local ok, w, h = pcall(MCF_ScreenSize, true)
        if ok and tonumber(w) ~= nil then sw, sh = tonumber(w), tonumber(h) end
    end
    local scope = InvScope()
    if sw == nil and scope ~= nil and type(scope.ScreenSize) == "function" then
        local ok, w, h = MCF_Invoke(scope.ScreenSize)
        if ok and tonumber(w) ~= nil and tonumber(w) > 320 then sw, sh = tonumber(w), tonumber(h) end
    end
    if sw ~= nil and sw > 100 then
        S.screenCache = { sw, sh or 900 }
        S.screenFrame = S.frames
        return sw, sh or 900
    end
    return 1920, 1080
end
-- 背包 UI 实例
local function InvUI()
    if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table" then return MCFPlayers.UI end
    return nil
end
-- 右侧 JEI 面板左边缘屏幕坐标（让开 JEI 占位）
local function JeiLeft(sw)
    local scope = InvScope()
    local jei = scope ~= nil and scope.JEI or nil
    local st = type(jei) == "table" and (jei.settings or jei.DEFAULTS) or nil
    if type(st) ~= "table" or st.enabled == false then return nil end
    local cols = Num(st.cols, 9)
    local cell = Num(st.cell, 36)
    local padX = Num(st.padX, 6)
    local margin = Num(st.margin, 12)
    return sw - margin - (cols * cell + padX * 2)
end
-- 商店摆位：跟随背包贴左侧，左侧不够贴右侧，两边都不够夹回屏幕内
local function PlacePanel(m)
    local ui = InvUI()
    local inv = type(ui) == "table" and ui.settings or nil
    local invX = type(inv) == "table" and tonumber(inv.x) or nil
    local invY = type(inv) == "table" and tonumber(inv.y) or nil
    local invW = type(inv) == "table" and tonumber(inv.width) or nil
    if invW == nil or invW <= 0 then
        invW = (type(inv) == "table" and Num(inv.atlasWidth, 176) or 176) * (type(inv) == "table" and Num(inv.scale, 2) or 2)
    end
    if m.followInventory ~= true or invX == nil or invW <= 0 then
        local sw, sh = ScreenSize()
        m.x = math.floor(math.max(m.screenMargin, (sw - m.width) / 2))
        m.y = math.floor(math.max(m.screenMargin, math.min(m.cfgY, sh - m.screenMargin - m.height)))
        return
    end
    local sw, sh = ScreenSize()
    local margin = math.max(0, math.floor(m.screenMargin))
    local limit = sw - margin
    local jeiLeft = JeiLeft(sw)
    if jeiLeft ~= nil and jeiLeft - 8 < limit then limit = jeiLeft - 8 end
    local gap = math.max(0, math.floor(m.inventoryGap))
    local rightX = math.floor(invX + invW + gap)
    local leftX = math.floor(invX - gap - m.width)
    local x
    if leftX >= margin then
        x = leftX
    elseif rightX + m.width <= limit then
        x = rightX
    else
        x = math.max(margin, math.min(rightX, sw - margin - m.width))
    end
    local y = math.floor(invY or m.cfgY)
    local maxY = math.floor(sh - margin - m.height)
    if maxY < margin then maxY = margin end
    if y > maxY then y = maxY end
    if y < margin then y = margin end
    m.x, m.y = x, y
end
-- 字体像素高度（从背包样式测宽模块取，失败回退 12）
local function StylePx(style)
    local scope = InvScope()
    if scope ~= nil and type(scope.StylePx) == "function" then
        local ok, size = MCF_Invoke(scope.StylePx, style)
        if ok and tonumber(size) ~= nil then return tonumber(size) end
    end
    return 12
end
local widthMemo = {}
-- 文本像素宽度估算（与背包提示框同一口径，带结果缓存）
local function TextWidth(text, style)
    text = tostring(text or "")
    if text == "" then return 0 end
    local memoKey = tostring(style) .. "\0" .. text
    local hit = widthMemo[memoKey]
    if hit ~= nil then return hit end
    local size = StylePx(style)
    local scope = InvScope()
    if scope ~= nil and type(scope.TextPx) == "function" then
        local ok, width = MCF_Invoke(scope.TextPx, text, size)
        if ok and tonumber(width) ~= nil then return tonumber(width) end
    end
    local total = 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local b = ch:byte(1)
        if b ~= nil and b < 0x80 then
            total = total + ((ch == " ") and size * 0.34 or size * 0.55)
        else
            total = total + size
        end
    end
    widthMemo[memoKey] = total
    return total
end
-- 按像素宽截尾（保留 UTF-8 完整字符）
local function FitHead(text, style, maxPx)
    text = tostring(text or "")
    if TextWidth(text, style) <= maxPx then return text end
    local ell = "…"
    local budget = maxPx - TextWidth(ell, style)
    if budget <= 0 then return ell end
    local out, used = {}, 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local w = TextWidth(ch, style)
        if used + w > budget then break end
        out[#out + 1] = ch
        used = used + w
    end
    return table.concat(out) .. ell
end
-- 按像素宽截中间（保留尾部价格/数量等关键信息）
local function FitMid(text, style, maxPx)
    text = tostring(text or "")
    if TextWidth(text, style) <= maxPx then return text end
    local ell = "…"
    local budget = maxPx - TextWidth(ell, style)
    if budget <= 0 then return ell end
    local chars = {}
    for ch in string.gmatch(text, UTF8_CHAR) do chars[#chars + 1] = ch end
    local total = #chars
    local tailStart = math.max(1, total - 15)
    local tailW = 0
    for i = tailStart, total do tailW = tailW + TextWidth(chars[i], style) end
    if tailW > budget * 0.75 then
        local used = 0
        tailStart = total + 1
        for i = total, 1, -1 do
            local w = TextWidth(chars[i], style)
            if used + w > budget * 0.75 and tailStart <= total then break end
            used = used + w
            tailStart = i
        end
        tailW = used
    end
    local headBudget = budget - tailW
    local head, headUsed = {}, 0
    for i = 1, tailStart - 1 do
        local w = TextWidth(chars[i], style)
        if headUsed + w > headBudget then break end
        head[#head + 1] = chars[i]
        headUsed = headUsed + w
    end
    return table.concat(head) .. ell .. table.concat(chars, "", tailStart, total)
end
-- 面板几何：合并配置与默认值，按字号抬升标题栏/底栏高度，缓存按配置表引用失效
function S.PanelM()
    local src = Cfg()
    if S.panelCache ~= nil and S.panelSrc == src then
        PlacePanel(S.panelCache)
        return S.panelCache
    end
    local m = {}
    for k, v in pairs(DEFAULTS) do
        if type(v) == "table" then
            local copy = {}
            for i = 1, #v do copy[i] = v[i] end
            m[k] = copy
        else
            m[k] = v
        end
    end
    for k, v in pairs(DEFAULTS) do
        local raw = src[k]
        if type(v) == "number" then
            local n = tonumber(raw)
            if n ~= nil and n == n then m[k] = n end
        elseif type(v) == "string" then
            if type(raw) == "string" and raw ~= "" then m[k] = raw end
        elseif type(v) == "boolean" then
            if type(raw) == "boolean" then m[k] = raw end
        elseif type(v) == "table" then
            if k == "PageCategories" then
                if type(raw) == "table" and #raw > 0 then
                    local list = {}
                    for i = 1, #raw do list[i] = tostring(raw[i]) end
                    m[k] = list
                end
            else
                m[k] = ReadColour(raw, m[k])
            end
        end
    end
    m.cols, m.rows = 6, 6
    m.slotCount = 36
    m.itemSlots = 34
    m.prevPos = math.floor(Num(m.PrevPos, 31))
    m.nextPos = math.floor(Num(m.NextPos, 36))
    m.cell = math.max(16, math.floor(m.cell))
    m.icon = math.max(8, math.min(m.cell, math.floor(m.icon)))
    m.padX = math.max(0, math.floor(m.padX))
    m.padY = math.max(0, math.floor(m.padY))
    local titlePx = math.max(8, StylePx(m.TitleStyle))
    local textPx = math.max(8, StylePx(m.TextStyle))
    local minTitleH = 4 + titlePx + 2 + textPx + 2 + textPx + 4
    if m.titleH < minTitleH then m.titleH = minTitleH end
    local minFooterH = 4 + textPx + 2 + textPx + 4
    if m.footerH < minFooterH then m.footerH = minFooterH end
    m.titleLineY = 4
    m.pageNameLineY = 4 + titlePx + 2
    m.statusLineY = m.pageNameLineY + textPx + 2
    m.footerRow1Y = 4
    m.footerRow2Y = 4 + textPx + 2
    m.titleH = math.floor(m.titleH)
    m.footerH = math.floor(m.footerH)
    m.zBase = math.floor(m.zBase)
    m.width = m.padX * 2 + m.cols * m.cell
    m.height = m.padY * 2 + m.titleH + m.rows * m.cell + m.footerH
    local inv = (type(InvUI()) == "table") and InvUI().settings or {}
    m.tipPadX = Num(m.TipPadX, 9)
    m.tipPadY = Num(m.TipPadY, 7)
    m.tipLineH = Num(m.TipLineH, 16)
    m.tipMinW = Num(m.TipMinW, tonumber(inv.tooltipMinWidth) or 128)
    m.tipMaxW = Num(m.TipMaxW, tonumber(inv.tooltipWidth) or 300)
    m.tipMaxLines = math.max(4, math.floor(Num(m.TipMaxLines, 16)))
    m.closeSize = math.max(12, math.floor(m.CloseSize))
    m.cfgX, m.cfgY = m.x, m.y
    PlacePanel(m)
    S.panelSrc = src
    S.panelCache = m
    return m
end
-- 槽位屏幕矩形：31/36 同样是网格槽位，命中与绘制共用本公式
function S.SlotRect(pos, m)
    m = m or S.PanelM()
    local p = math.floor(Num(pos, 0))
    if p < 1 or p > m.slotCount then return nil end
    local row = math.ceil(p / m.cols)
    local col = ((p - 1) % m.cols) + 1
    return m.x + m.padX + (col - 1) * m.cell,
        m.y + m.padY + m.titleH + (row - 1) * m.cell,
        m.cell, m.cell
end
-- 关闭按钮与页码的几何位置（相对面板左上角），保证两者完全分开
local function CloseLayout(m)
    local size = math.max(16, math.floor(m.closeSize))
    local margin = math.max(0, math.floor(Num(m.CloseMargin, 8)))
    local bx = m.width - margin - size
    local by = margin
    local style = m.CloseTextStyle or m.TitleStyle
    local pageText = string.format("%d/%d", S.page or 1, #(S.pages or {}) or 1)
    if type(S.pages) == "table" and #S.pages > 0 then
        pageText = string.format("%d/%d", S.page or 1, #S.pages)
    else
        pageText = "1/1"
    end
    local pageW = TextWidth(pageText, m.TextStyle)
    local pageX = math.floor(bx - 10 - pageW)
    local pageY = math.floor(by + (size - StylePx(m.TextStyle)) * 0.5)
    return bx, by, size, pageX, pageY
end
-- 槽位相对底板的局部坐标
local function LocalRect(pos, m)
    local sx, sy, w, h = S.SlotRect(pos, m)
    if sx == nil then return nil end
    return sx - m.x, sy - m.y, w, h
end
-- 是否商品槽（排除翻页槽）
local function IsItemPos(pos, m)
    m = m or S.PanelM()
    return pos ~= nil and pos >= 1 and pos <= m.slotCount and pos ~= m.prevPos and pos ~= m.nextPos
end
-- 当前补给站绑定键显示文本（如 B / CTRL+B，跟随 F8 改键）
function S.ShopKeyLabel()
    local KB = type(Grid) == "table" and Grid.Keybinds or nil
    if type(KB) == "table" and type(KB.BindingOf) == "function" and type(KB.DisplayChips) == "function" then
        if type(KB.EnsureLoaded) == "function" then MCF_Invoke(KB.EnsureLoaded) end
        local chips = KB.DisplayChips(KB.BindingOf("bloodmoon_shop"))
        if type(chips) == "table" and #chips > 0 then
            return table.concat(chips, "+")
        end
    end
    return "B"
end
-- 按显式 Pages 配置（缺省退回类别）构建分页列表：超过每页 34 件自动续页，页名带序号
function S.BuildPages()
    local m = S.PanelM()
    local all = type(B.ShopOptions) == "function" and B.ShopOptions() or {}
    local pages = {}
    local rawPages = Cfg().Pages
    local labelOf = function(key, fallback)
        local text = TextKey(key, nil)
        if type(text) == "string" and text ~= "" and text ~= key then return text end
        return fallback
    end
    local function PushGroup(kind, items)
        local chunkSize = m.itemSlots
        local chunks = math.max(1, math.ceil(#items / chunkSize))
        for c = 1, chunks do
            local list = {}
            for i = (c - 1) * chunkSize + 1, math.min(#items, c * chunkSize) do
                list[#list + 1] = items[i]
            end
            local label = TextKey("bm_tab_" .. tostring(kind), tostring(kind))
            if chunks > 1 then label = label .. " " .. tostring(c) .. "/" .. tostring(chunks) end
            pages[#pages + 1] = { kind = kind, label = label, items = list }
        end
    end
    if type(rawPages) == "table" and #rawPages > 0 then
        local byId, used = {}, {}
        for j = 1, #all do byId[tostring(all[j].id)] = all[j] end
        for gi = 1, #rawPages do
            local g = rawPages[gi]
            local items = {}
            local ids = type(g.ids) == "table" and g.ids or {}
            for ii = 1, #ids do
                local id = tostring(ids[ii])
                local sku = byId[id]
                if sku ~= nil and not used[id] then
                    used[id] = true
                    items[#items + 1] = sku
                end
            end
            local kinds = type(g.kinds) == "table" and g.kinds or {}
            for j = 1, #all do
                local sku = all[j]
                local id = tostring(sku.id)
                local match = false
                for ki = 1, #kinds do
                    if sku.kind == kinds[ki] then match = true break end
                end
                if match and not used[id] then
                    used[id] = true
                    items[#items + 1] = sku
                end
            end
            if #items > 0 then
                local groupKey = tostring(g.key or g.kind or "supply")
                local labelKey = g.label_key or ("bm_tab_" .. groupKey)
                local itemsCount = #items
                local chunkSize = m.itemSlots
                local chunks = math.max(1, math.ceil(itemsCount / chunkSize))
                for c = 1, chunks do
                    local list = {}
                    for i = (c - 1) * chunkSize + 1, math.min(itemsCount, c * chunkSize) do
                        list[#list + 1] = items[i]
                    end
                    local label = labelOf(labelKey, groupKey)
                    if chunks > 1 then label = label .. " " .. tostring(c) .. "/" .. tostring(chunks) end
                    pages[#pages + 1] = { kind = groupKey, label = label, items = list }
                end
            end
        end
        local extra = {}
        for j = 1, #all do
            local id = tostring(all[j].id)
            if not used[id] then extra[#extra + 1] = all[j] end
        end
        if #extra > 0 then PushGroup("supply", extra) end
    else
        local cats = m.PageCategories or DEFAULTS.PageCategories
        for i = 1, #cats do
            local kind = cats[i]
            local items = {}
            for j = 1, #all do
                if all[j].kind == kind then items[#items + 1] = all[j] end
            end
            if #items > 0 then PushGroup(kind, items) end
        end
        local extra = {}
        for i = 1, #all do
            local found = false
            for k = 1, #cats do
                if all[i].kind == cats[k] then found = true break end
            end
            if not found then extra[#extra + 1] = all[i] end
        end
        if #extra > 0 then PushGroup("supply", extra) end
    end
    if #pages == 0 then pages[1] = { kind = "supply", label = TextKey("bm_shop_title", "营地补给"), items = {} } end
    S.pages = pages
    if S.page < 1 then S.page = 1 end
    if S.page > #pages then S.page = #pages end
    return pages
end
-- 取分页列表（复用缓存，不在每帧重复构建）
local function EnsurePages()
    local pages = S.pages
    if type(pages) ~= "table" or #pages == 0 then pages = S.BuildPages() end
    S.page = math.max(1, math.min(S.page or 1, #pages))
    return pages
end
-- 当前页某槽位对应的商品（1..30 -> 1..30，32..35 -> 31..34）
function S.SlotAt(pos)
    local pages = S.pages
    if type(pages) ~= "table" or #pages == 0 then pages = S.BuildPages() end
    local page = pages[S.page or 1]
    if type(page) ~= "table" then return nil end
    local p = math.floor(Num(pos, 0))
    if not IsItemPos(p) then return nil end
    local prev = S.PanelM().prevPos
    local idx = (p < prev) and p or (p - 1)
    return page.items[idx]
end
-- 翻页：环绕到 1..PageCount
function S.SetPage(index)
    local pages = EnsurePages()
    local count = #pages
    local p = math.floor(Num(index, 1))
    p = ((p - 1) % count) + 1
    if p == S.page then return false end
    S.page = p
    S.hover = nil
    S.HideTip()
    if S.visible then S.Refresh() end
    return true
end
-- 商品图标精灵：优先商品显式 icon，再取物品图标表，最后退格子底图（绝不白块）
local function IconFor(sku)
    local m = S.PanelM()
    if type(sku) == "table" and type(sku.icon) == "string" and sku.icon ~= "" then
        return sku.icon
    end
    if type(sku) == "table" and type(sku.item) == "string" then
        local scope = InvScope()
        if scope ~= nil and scope.UI ~= nil and type(scope.UI.itemSprites) == "table" then
            local s = scope.UI.itemSprites[sku.item]
            if type(s) == "string" and s ~= "" then return s end
        end
        local bdef = type(Blocks) == "table" and Blocks.byName ~= nil and Blocks.byName[sku.item] or nil
        if type(bdef) == "table" and type(bdef.sprite) == "string" and bdef.sprite ~= "" then
            return bdef.sprite
        end
    end
    return m.SlotSprite
end
-- 翻页槽绿色羊毛图标
local function PageIcon(m)
    local s = m.PageIcon
    if type(s) ~= "string" or s == "" then s = "MCF_ICON_GREEN_WOOL" end
    return s
end
-- 控件父节点映射：数量角标挂图标下，其余挂底板下，底板挂根节点
function S.ParentOf(name)
    local cached = parentMemo[name]
    if cached ~= nil then return cached end
    local result
    if name == S.ROOT or name == S.TIP then
        result = ""
    else
        if name == S.CLOSE_LABEL then
            result = S.CLOSE_BG
        else
            local pos = string.match(tostring(name), "^" .. S.CNT .. "(%d+)$")
            result = (pos ~= nil) and (S.ICON .. pos) or S.ROOT
        end
    end
    parentMemo[name] = result
    return result
end
-- 复核控件是否存在（Add 返回 void，只能靠 ControlExists）
function S.ExistsIn(parent, name)
    if type(ControlExists) ~= "function" then return true end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return true end
    return exists == true
end
-- 删除单个控件（存在才删）
function S.DelOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, parent, name)
        if ok and not exists then return end
    end
    MCF_Invoke(DeleteControl, parent, name)
end
-- 显隐缓存
function S.ShowCtl(name, on)
    on = (on == true)
    if S.lastShown == nil then S.lastShown = {} end
    if S.lastShown[name] == on then return true end
    if type(ShowControl) ~= "function" then return false end
    local ok = MCF_Invoke(ShowControl, S.ParentOf(name), name, on) == true
    if ok then S.lastShown[name] = on end
    return ok
end
-- 设置子控件相对位置
function S.SetPos(name, x, y, z)
    if type(SetControlRelativePos) ~= "function" then return false end
    S.lastPos = S.lastPos or {}
    local prev = S.lastPos[name]
    if prev ~= nil and prev[1] == x and prev[2] == y and prev[3] == z then return true end
    local ok = MCF_Invoke(SetControlRelativePos, S.ParentOf(name), name, { x = x, y = y, z = z }) == true
    if ok then S.lastPos[name] = { x, y, z } end
    return ok
end
-- 颜色设置与缓存
function S.SetColourIf(parent, name, colour)
    if type(colour) ~= "table" then return false end
    S.lastColour = S.lastColour or {}
    local last = S.lastColour[name]
    if last ~= nil and last[1] == colour[1] and last[2] == colour[2]
        and last[3] == colour[3] and last[4] == colour[4] then return false end
    if type(SetControlColour) ~= "function" then return false end
    local ok = MCF_Invoke(SetControlColour, parent, name, ToColour(colour)) == true
    if ok then S.lastColour[name] = { colour[1], colour[2], colour[3], colour[4] } end
    return ok
end
-- 换精灵贴图（带缓存与双接口回退）
function S.SetSpriteIf(name, sprite)
    if type(sprite) ~= "string" or sprite == "" then return false end
    S.lastSprite = S.lastSprite or {}
    if S.lastSprite[name] == sprite then return false end
    local parent = S.ParentOf(name)
    local ok = false
    if type(SetControlSpriteByParent) == "function" then
        local o, ret = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        ok = o and ret ~= false
    end
    if not ok and type(SetControlSprite) == "function" then
        local o, ret = MCF_Invoke(SetControlSprite, name, sprite)
        ok = o and ret ~= false
    end
    if ok then S.lastSprite[name] = sprite end
    return ok
end
-- 改文本（内容没变不下发，避免触发布局重算）
function S.SetTextIf(name, text)
    text = tostring(text or "")
    S.lastText = S.lastText or {}
    if S.lastText[name] == text then return false end
    if type(SetControlText) ~= "function" then return false end
    local ok = MCF_Invoke(SetControlText, S.ParentOf(name), name, text) == true
    if ok then S.lastText[name] = text end
    return ok
end
-- 鼠标屏幕坐标
function S.MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, first, second = MCF_Invoke(GetMousePos)
    if ok then
        if type(first) == "table" then return tonumber(first.x), tonumber(first.y) end
        if type(first) == "number" then return tonumber(first), tonumber(second) end
    end
    return nil, nil
end
-- 建贴图控件并按候选精灵逐个复核
local function AddSpriteIn(parent, name, candidates, x, y, w, h, z)
    if type(AddSpriteControl) ~= "function" then return false end
    for i = 1, #candidates do
        local sprite = candidates[i]
        if type(sprite) == "string" and sprite ~= "" then
            S.DelOne(parent, name)
            MCF_Invoke(AddSpriteControl, parent, name, sprite, ANCHOR_TL,
                { x = w, y = h, z = z }, { x = x, y = y, z = z }, false)
            if S.ExistsIn(parent, name) then return true end
        end
    end
    return false
end
-- 建文字控件并复核
local function AddTextIn(parent, name, text, x, y, z, style, anchor)
    if type(AddTextControl) ~= "function" then return false end
    S.DelOne(parent, name)
    MCF_Invoke(AddTextControl, parent, name, tostring(text or ""), anchor or ANCHOR_TL,
        { x = x, y = y, z = z }, false, style or "Normal")
    return S.ExistsIn(parent, name)
end
-- 创建整棵面板控件树（挂根节点）
local function BuildAll(m)
    local root = S.ROOT
    local base = m.zBase
    if not AddSpriteIn("", root, { m.BgSprite, m.BgFallback, "MCF_GRID_TEX" },
        m.x, m.y, m.width, m.height, base) then return false end
    S.SetColourIf("", root, m.BgColour)
    local strips = {
        { -1, -1, m.width + 2, 1 },
        { -1, m.height, m.width + 2, 1 },
        { -1, 0, 1, m.height },
        { m.width, 0, 1, m.height },
    }
    for i = 1, 4 do
        if not AddSpriteIn(root, S.BD .. i, { "MCFP_TIP_SOLID", "MCF_GRID_TEX" },
            strips[i][1], strips[i][2], strips[i][3], strips[i][4], base + 1) then return false end
        S.SetColourIf(root, S.BD .. i, m.BorderColour)
    end
    local inset = math.floor((m.cell - m.icon) / 2)
    for pos = 1, m.slotCount do
        local lx, ly = LocalRect(pos, m)
        if lx == nil then return false end
        if not AddSpriteIn(root, S.SLOT .. pos, { m.SlotSprite, "MCF_GRID_TEX" },
            lx, ly, m.cell, m.cell, base + 1) then return false end
        S.SetColourIf(root, S.SLOT .. pos, m.SlotTint)
        if not AddSpriteIn(root, S.ICON .. pos, { m.SlotSprite, "MCF_GRID_TEX" },
            lx + inset, ly + inset, m.icon, m.icon, base + 2) then return false end
        S.SetColourIf(root, S.ICON .. pos, m.White)
        if not AddTextIn(S.ICON .. pos, S.CNT .. pos, "",
            m.icon - 2, m.icon - 1, 3, m.TextStyle, ANCHOR_BR) then return false end
    end
    if not AddSpriteIn(root, S.HL, { m.HoverSprite, m.HoverFallback, "MCFP_TIP_SOLID" },
        0, 0, m.cell, m.cell, base + 4) then return false end
    local textZ = base + 3
    local titleText = TextKey("bm_shop_title", Lang("mcf_shop_title", "村民商店", "Villager Shop"))
    local titleMax = math.max(24, m.width - m.padX * 2 - 34)
    if not AddTextIn(root, S.TITLE, FitHead(titleText, m.TitleStyle, titleMax),
        m.padX, m.titleLineY, textZ, m.TitleStyle) then return false end
    S.SetColourIf(root, S.TITLE, m.Text)
    if not AddTextIn(root, S.PAGENAME, "", m.padX, m.pageNameLineY, textZ, m.TextStyle) then return false end
    S.SetColourIf(root, S.PAGENAME, m.Muted)
    local bx, by, csize, pageX, pageY = CloseLayout(m)
    local closeTextStyle = m.CloseTextStyle or m.TitleStyle
    if not AddTextIn(root, S.PAGE, "", pageX, pageY, textZ + 1, m.TextStyle) then return false end
    S.SetColourIf(root, S.PAGE, m.PageColour or m.Text)
    if not AddSpriteIn(root, S.CLOSE_BG, { "MCFP_TIP_SOLID", m.BgSprite, "MCF_GRID_TEX" },
        bx, by, csize, csize, textZ + 1) then return false end
    S.SetColourIf(root, S.CLOSE_BG, m.CloseBg)
    local crossStylePx = math.max(10, StylePx(closeTextStyle))
    local crossX = math.floor(bx + (csize - crossStylePx * 0.56) * 0.5)
    local crossY = math.floor(by + (csize - crossStylePx) * 0.5 - 1)
    if not AddTextIn(S.CLOSE_BG, S.CLOSE_LABEL, "×", crossX - bx, crossY - by, 3, closeTextStyle) then return false end
    S.SetColourIf(S.CLOSE_BG, S.CLOSE_LABEL, m.CloseTextColour or m.White)
    if not AddTextIn(root, S.STATUS, "", m.padX, m.statusLineY, textZ, m.TextStyle) then return false end
    S.SetColourIf(root, S.STATUS, m.Red)
    local footerY = m.height - m.padY - m.footerH
    if not AddTextIn(root, S.WALLET, "", m.padX, footerY + m.footerRow1Y, textZ, m.TextStyle) then return false end
    S.SetColourIf(root, S.WALLET, m.Gold)
    if not AddTextIn(root, S.HINT, "", m.padX, footerY + m.footerRow2Y, textZ, m.TextStyle) then return false end
    S.SetColourIf(root, S.HINT, m.Muted)
    return true
end
-- 彻底删除面板控件与提示框
function S.DeleteControls()
    S.HideTip()
    RunScreen(function()
        S.DelOne(S.ROOT, S.HL)
        S.DelOne(S.ROOT, S.TITLE)
        S.DelOne(S.ROOT, S.PAGENAME)
        S.DelOne(S.ROOT, S.PAGE)
        S.DelOne(S.CLOSE_BG, S.CLOSE_LABEL)
        S.DelOne(S.ROOT, S.CLOSE_BG)
        S.DelOne(S.ROOT, S.CLOSE_LABEL)
        S.DelOne(S.ROOT, S.STATUS)
        S.DelOne(S.ROOT, S.WALLET)
        S.DelOne(S.ROOT, S.HINT)
        for i = 1, 4 do S.DelOne(S.ROOT, S.BD .. i) end
        for pos = 1, 36 do
            S.DelOne(S.ICON .. pos, S.CNT .. pos)
            S.DelOne(S.ROOT, S.ICON .. pos)
            S.DelOne(S.ROOT, S.SLOT .. pos)
        end
        S.DelOne("", S.ROOT)
        for i = 1, 4 do S.DelOne("", S.BD .. i) end
        for pos = 1, 36 do
            S.DelOne("", S.CNT .. pos)
            S.DelOne("", S.ICON .. pos)
            S.DelOne("", S.SLOT .. pos)
        end
        return true
    end)
    S.built = false
    S.lastSprite, S.lastText, S.lastColour, S.lastShown, S.lastPos = {}, {}, {}, {}, {}
end
-- 整块显隐
function S.ShowAll(on)
    if not S.built then return false end
    local show = (on == true)
    RunScreen(function()
        S.ShowCtl(S.ROOT, show)
        for i = 1, 4 do S.ShowCtl(S.BD .. i, show) end
        S.ShowCtl(S.HL, show and S.hover ~= nil)
        S.ShowCtl(S.TITLE, show)
        S.ShowCtl(S.PAGENAME, show)
        S.ShowCtl(S.PAGE, show)
        S.ShowCtl(S.CLOSE_BG, show)
        S.ShowCtl(S.CLOSE_LABEL, show)
        S.ShowCtl(S.WALLET, show)
        S.ShowCtl(S.HINT, show)
        S.ShowCtl(S.STATUS, show and type(S.status) == "string")
        for pos = 1, 36 do
            S.ShowCtl(S.SLOT .. pos, show)
            S.ShowCtl(S.ICON .. pos, false)
            S.ShowCtl(S.CNT .. pos, false)
        end
        return true
    end)
    return true
end
-- 写面板状态行（购买成功/拒绝原因），到期自动清除
function S.SetStatus(text, colour, holdFrames)
    if type(text) ~= "string" or text == "" then
        S.status, S.statusColour, S.statusFrame = nil, nil, nil
        return false
    end
    S.status = text
    S.statusColour = type(colour) == "table" and colour or nil
    S.statusFrame = S.frames
    S.statusHold = tonumber(holdFrames) or tonumber(Cfg().StatusHoldFrames) or 180
    if S.visible then S.Refresh() end
    return true
end
-- 按商品禁用原因返回提示文案（与 B.PurchaseBlockReason 键对应）
local function ReasonText(sku)
    local r = sku.reason
    if sku.cooldown ~= nil and tonumber(sku.cooldown) > 0 then
        return TextKey("bm_cooldown", "冷却中") .. " " .. tostring(sku.cooldown) .. " s"
    end
    local map = {
        gold = { "bm_msg_no_gold", "夜烬不足" },
        max = { "bm_msg_max_level", "已达最高等级" },
        full = { "bm_full", "背包满" },
        healthy = { "bm_healthy", "满血" },
        no_ally = { "bm_msg_no_ally", "没有可复活的阵亡队友" },
        empty = { "bm_empty", "附近没有可作用目标" },
        item = { "bm_shop_bad_item", "商品不可用" },
        dead = { "bm_msg_dead", "等待黎明复活" },
        finished = { "bm_msg_finished", "对局已结束" },
        no_player = { "bm_msg_no_player", "不可用" },
    }
    local m = map[r]
    if m ~= nil then return TextKey(m[1], m[2]) end
    return nil
end
-- 重铺当前页（商品数据按 DataRefreshFrames 节流刷新，精灵/文本本身有缓存不重复下发）
function S.Refresh(forceData)
    if not S.built then return false end
    local m = S.PanelM()
    local ttl = math.max(1, math.floor(tonumber(Cfg().DataRefreshFrames) or 5))
    local stale = (type(S.pages) ~= "table") or (S.lastDataFrame == nil)
        or ((S.frames - S.lastDataFrame) >= ttl)
    if forceData == true or stale then
        S.BuildPages()
        S.lastDataFrame = S.frames
    else
        EnsurePages()
    end
    local pages = EnsurePages()
    local count = #pages
    local pageNo = S.page
    local page = pages[pageNo]
    local gold = type(B.GetGold) == "function" and B.GetGold() or 0
    local shown = S.visible == true
    local canPage = count > 1
    local pagIcon = PageIcon(m)
    local hasItem = false
    RunScreen(function()
        for pos = 1, m.slotCount do
            local iconName, cntName = S.ICON .. pos, S.CNT .. pos
            if pos == m.prevPos or pos == m.nextPos then
                S.SetSpriteIf(iconName, pagIcon)
                S.SetColourIf(S.ROOT, iconName, canPage and m.White or m.DisabledTint)
                S.SetTextIf(cntName, "")
                S.ShowCtl(iconName, shown)
                S.ShowCtl(cntName, false)
            else
                local sku = S.SlotAt(pos)
                if type(sku) == "table" then
                    hasItem = true
                    S.SetSpriteIf(iconName, IconFor(sku))
                    S.SetColourIf(S.ROOT, iconName, sku.blocked and m.DisabledTint or m.White)
                    local n = math.max(1, math.floor(tonumber(sku.count) or 1))
                    local badge = ""
                    if (sku.kind == "buff" or sku.kind == "defense") and sku.max_level ~= nil then
                        badge = tostring(sku.level or 0) .. "/" .. tostring(sku.max_level)
                    elseif n > 1 then
                        badge = tostring(n)
                    end
                    S.SetTextIf(cntName, badge)
                    S.ShowCtl(cntName, shown and badge ~= "")
                    S.ShowCtl(iconName, shown)
                else
                    S.SetTextIf(cntName, "")
                    S.ShowCtl(iconName, false)
                    S.ShowCtl(cntName, false)
                end
            end
        end
        local lineMax = math.max(24, m.width - m.padX * 2)
        S.SetTextIf(S.PAGENAME, FitHead(page.label or "", m.TextStyle, lineMax))
        local _, _, _, pageX, pageY = CloseLayout(m)
        S.SetPos(S.PAGE, pageX, pageY, m.zBase + 4)
        S.SetTextIf(S.PAGE, string.format("%d/%d", pageNo, count))
        S.SetColourIf(S.ROOT, S.PAGE, m.PageColour or m.Text)
        S.SetColourIf(S.ROOT, S.CLOSE_BG, m.CloseBg)
        S.SetColourIf(S.CLOSE_BG, S.CLOSE_LABEL, m.CloseTextColour or m.White)
        S.SetTextIf(S.WALLET, FitHead(string.format(TextKey("bm_shop_gold_fmt", "夜烬 %d"), math.floor(gold)), m.TextStyle, lineMax))
        local hintFmt = Lang(m.HintLangKey, "左键购买 · 右键关闭 · 滚轮翻页", "Left-click buy · Right-click close · Wheel page")
        local okFmt, fmtHint = pcall(string.format, hintFmt, S.ShopKeyLabel())
        local hint = (okFmt and fmtHint) and fmtHint or hintFmt
        S.SetTextIf(S.HINT, FitHead(hint, m.TextStyle, lineMax))
        local status, colour = S.status, S.statusColour
        if type(status) ~= "string" or status == "" then
            status = nil
            if not hasItem then
                status = Lang("mcf_shop_empty_page", "本页暂无商品", "No items on this page")
                colour = m.Muted
            end
        end
        if type(status) == "string" and status ~= "" then
            S.SetTextIf(S.STATUS, FitMid(status, m.TextStyle, lineMax))
            S.SetColourIf(S.ROOT, S.STATUS, colour or m.Red)
            S.ShowCtl(S.STATUS, shown)
        else
            S.ShowCtl(S.STATUS, false)
        end
        return true
    end)
end
-- 提示框 spec 组装
local function TipSpec(rows, mx, my, hint, m)
    return {
        root = S.TIP, prefix = S.TIP_PFX, maxLines = m.tipMaxLines,
        bgColour = m.TipBg, borderColour = m.BorderColour,
        padX = m.tipPadX, padY = m.tipPadY, lineHeight = m.tipLineH,
        minWidth = m.tipMinW, maxWidth = m.tipMaxW,
        z = m.zBase + 5, offsetX = 16, offsetY = 18,
        mx = mx, my = my, hint = hint, rows = rows or {},
    }
end
-- 提示框翻向：商店在背包左侧时贴鼠标左侧展开，避免盖住背包
local function TipHint(mx, my, pos, m)
    local hint = { forceRight = false }
    local sx = S.SlotRect(pos, m)
    local ui = InvUI()
    local invX = type(ui) == "table" and type(ui.settings) == "table" and tonumber(ui.settings.x) or nil
    hint.forceRight = (invX ~= nil and (m.x + m.width) <= invX)
    hint.cellRight = (sx or mx) + m.cell
    return hint
end
-- 删除提示框
function S.HideTip()
    local scope = InvScope()
    local R = scope ~= nil and scope.TipRender or nil
    if type(R) == "table" and type(R.Delete) == "function" then
        MCF_Invoke(R.Delete, { root = S.TIP, prefix = S.TIP_PFX, maxLines = 16 })
    else
        RunScreen(function()
            for i = 1, 16 do S.DelOne(S.TIP, S.TIP_PFX .. "LINE_" .. i) end
            for i = 1, 4 do S.DelOne(S.TIP, S.TIP_PFX .. "BD_" .. i) end
            S.DelOne(S.TIP, S.TIP_PFX .. "TITLE")
            S.DelOne(S.TIP, S.TIP_PFX .. "ID")
            S.DelOne("", S.TIP)
            return true
        end)
    end
    S.tipKey = nil
    S.tipW, S.tipH = nil, nil
end
-- 建提示框
function S.ShowTip(rows, mx, my, hint, key)
    local scope = InvScope()
    local R = scope ~= nil and scope.TipRender or nil
    if type(R) ~= "table" or type(R.Build) ~= "function" then return false end
    local m = S.PanelM()
    local okCall, w, h = MCF_Invoke(R.Build, TipSpec(rows, mx, my, hint, m))
    if not okCall or type(w) ~= "number" or type(h) ~= "number" then
        S.tipKey, S.tipW, S.tipH = nil, nil, nil
        return false
    end
    S.tipW, S.tipH = w, h
    S.tipKey = key
    return true
end
-- 提示框跟随鼠标（内容不变只挪底板）
function S.TipFollow(mx, my, hint)
    if S.ExistsIn("", S.TIP) ~= true then
        S.tipKey = nil
        return false
    end
    local scope = InvScope()
    local R = scope ~= nil and scope.TipRender or nil
    if type(R) ~= "table" or type(R.PlaceFor) ~= "function" or type(R.Move) ~= "function" then return false end
    local m = S.PanelM()
    local spec = TipSpec(nil, mx, my, hint, m)
    local w, h = S.tipW, S.tipH
    if (w == nil or h == nil) and type(R.Measure) == "function" then
        local ok, mw, mh = MCF_Invoke(R.Measure, spec)
        if ok and type(mw) == "number" then w, h = mw, mh end
    end
    local okP, x, y = MCF_Invoke(R.PlaceFor, spec, w or 0, h or 0)
    if okP ~= true or x == nil then return false end
    MCF_Invoke(R.Move, spec, x, y)
    return true
end
-- 商品悬停提示行：名称 / 数量或等级 / 价格 / 描述折行 / 拒绝原因
function S.SkuTipRows(sku)
    if type(sku) ~= "table" then return nil end
    local m = S.PanelM()
    local style = m.TextStyle
    local rows = {}
    local title = TextKey(sku.name_key, sku.id)
    if (sku.kind == "buff" or sku.kind == "defense") and sku.max_level ~= nil then
        title = title .. string.format("  (%d/%d)", tonumber(sku.level) or 0, tonumber(sku.max_level) or 1)
    end
    rows[#rows + 1] = { text = title, colour = sku.blocked and m.Muted or m.White, style = style }
    local count = math.max(1, math.floor(tonumber(sku.count) or 1))
    if count > 1 then
        rows[#rows + 1] = {
            text = string.format(Lang("mcf_shop_count", "数量 x%d", "Amount x%d"), count),
            colour = m.Text, style = style,
        }
    end
    rows[#rows + 1] = {
        text = string.format(TextKey("bm_shop_buy_fmt", "购买 %d"), math.floor(tonumber(sku.price) or 0)),
        colour = m.Gold, style = style,
    }
    local desc = TextKey(sku.desc_key, "")
    if desc ~= "" then
        local wrapPx = math.max(40, m.tipMaxW - 2 * m.tipPadX - 10)
        local scope = InvScope()
        local lines = nil
        if scope ~= nil and type(scope.WrapText) == "function" then
            local ok, wrapped = MCF_Invoke(scope.WrapText, desc, style, wrapPx)
            if ok and type(wrapped) == "table" then lines = wrapped end
        end
        if type(lines) ~= "table" or #lines == 0 then lines = { desc } end
        for i = 1, #lines do
            rows[#rows + 1] = { text = tostring(lines[i]), colour = m.Muted, style = style }
        end
    end
    local reason = ReasonText(sku)
    if reason ~= nil then
        rows[#rows + 1] = { text = reason, colour = m.Red, style = style }
    end
    return rows
end
-- 悬停高亮与提示框（每显示帧调用）
function S.UpdateHover()
    if not S.built or not S.visible then return false end
    local m = S.PanelM()
    local mx, my = S.MousePos()
    local pos = nil
    if mx ~= nil and S.HitPanel(mx, my) then pos = S.HitPos(mx, my, m) end
    if pos ~= S.hover then
        S.hover = pos
        S.HideTip()
    end
    local hoverClose = false
    if mx ~= nil and S.HitPanel(mx, my) then
        local bx, by, csize = CloseLayout(m)
        local lx0, ly0 = mx - m.x, my - m.y
        hoverClose = (lx0 >= bx and lx0 < bx + csize and ly0 >= by and ly0 < by + csize) == true
    end
    RunScreen(function()
        if pos ~= nil then
            local lx, ly = LocalRect(pos, m)
            if lx ~= nil then
                S.SetPos(S.HL, lx, ly, m.zBase + 4)
                S.ShowCtl(S.HL, true)
            end
        else
            S.ShowCtl(S.HL, false)
        end
        S.SetColourIf(S.ROOT, S.CLOSE_BG, hoverClose and m.CloseBgHover or m.CloseBg)
        return true
    end)
    if pos == nil then
        if S.tipKey ~= nil then S.HideTip() end
        return true
    end
    local hint = TipHint(mx, my, pos, m)
    local key, rows = nil, nil
    if pos == m.prevPos or pos == m.nextPos then
        local isPrev = pos == m.prevPos
        key = "page:" .. tostring(pos)
        rows = { { text = TextKey(isPrev and m.PrevLangKey or m.NextLangKey,
            isPrev and "上一页" or "下一页"), colour = m.White, style = m.TextStyle } }
        if #(S.pages or {}) <= 1 then
            rows[#rows + 1] = { text = Lang("mcf_shop_empty_page", "本页暂无商品", "No items on this page"),
                colour = m.Muted, style = m.TextStyle }
        end
    else
        local sku = S.SlotAt(pos)
        if type(sku) == "table" then
            key = string.format("sku:%s:%s:%s:%s:%s:%s", tostring(sku.id), tostring(sku.price),
                tostring(sku.level), tostring(sku.cooldown), tostring(sku.reason),
                tostring(type(B.GetGold) == "function" and B.GetGold() or 0))
            rows = S.SkuTipRows(sku)
        end
    end
    if key == nil or rows == nil then
        if S.tipKey ~= nil then S.HideTip() end
        return true
    end
    if S.tipKey ~= key then
        S.ShowTip(rows, mx, my, hint, key)
    else
        S.TipFollow(mx, my, hint)
    end
    return true
end
-- 面板矩形命中测试
function S.HitPanel(mx, my)
    if mx == nil or my == nil then return false end
    local m = S.PanelM()
    return mx >= m.x and mx < m.x + m.width and my >= m.y and my < m.y + m.height
end
-- 槽位命中测试（半开区间，相邻格不串）
function S.HitPos(mx, my, m)
    m = m or S.PanelM()
    local col = math.floor((mx - m.x - m.padX) / m.cell) + 1
    local row = math.floor((my - m.y - m.padY - m.titleH) / m.cell) + 1
    if col < 1 or col > m.cols or row < 1 or row > m.rows then return nil end
    local pos = (row - 1) * m.cols + col
    local sx, sy, w, h = S.SlotRect(pos, m)
    if sx == nil or mx < sx or mx >= sx + w or my < sy or my >= sy + h then return nil end
    return pos
end
-- 背包是否已打开
local function InventoryOpen()
    local ui = InvUI()
    if type(ui) ~= "table" then return false end
    if type(ui.IsOpen) == "function" then
        local ok, open = MCF_Invoke(ui.IsOpen)
        if ok then return open == true end
    end
    return ui.visible == true
end
-- 打开背包（商店会话期间记 invOpened，关店时一并收起）
function S.OpenInventory()
    local ui = InvUI()
    if type(ui) ~= "table" or type(ui.Show) ~= "function" then return false end
    if InventoryOpen() then
        S.invOpened = true
        return true
    end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(got) == "table" then actor = got end
    end
    if actor == nil then return false end
    local ok, shown = MCF_Invoke(ui.Show, actor, true)
    if ok and shown == true then
        S.invOpened = true
        return true
    end
    return false
end
-- 收起随商店打开的背包
function S.CloseInventory()
    if S.invOpened ~= true then return false end
    S.invOpened = nil
    local ui = InvUI()
    if type(ui) ~= "table" or type(ui.Close) ~= "function" then return false end
    if not InventoryOpen() then return false end
    MCF_Invoke(ui.Close)
    return true
end
-- 镜头控制锁定登记
local function SetCameraHold(on)
    if type(MCFPlayers) == "table" and type(MCFPlayers.UIState) == "table" then
        local st = MCFPlayers.UIState
        local fn = on and st.Acquire or st.Release
        if type(fn) == "function" then MCF_Invoke(fn, "bmshop") end
    end
end
-- 购买入口：调共同事件结算；禁用项同时写状态行提示
function S.Buy(skuId)
    if type(skuId) ~= "string" or skuId == "" then return false end
    local sku = nil
    local pages = S.pages or {}
    for i = 1, #pages do
        local list = pages[i].items or {}
        for j = 1, #list do
            if list[j].id == skuId then sku = list[j] break end
        end
        if sku ~= nil then break end
    end
    if type(sku) == "table" and sku.blocked then
        local r = ReasonText(sku)
        if r ~= nil then S.SetStatus(r, S.PanelM().Red) end
    end
    if type(B.RequestBuy) == "function" then
        B.RequestBuy(skuId)
        S.lastDataFrame = nil
        return true
    end
    return false
end
-- 鼠标处理：由人物输入链 06_lifecycle.lua 调用；只有命中面板才吞掉
function S.HandleMouse(key, down, shiftDown)
    if not S.visible then return false end
    local mx, my = S.MousePos()
    if mx == nil or not S.HitPanel(mx, my) then return false end
    local isLeft = (key == "left mouse" or key == "mouse left")
    local isRight = (key == "right mouse" or key == "mouse right")
    if down ~= true then
        if isLeft then S.leftHeld = false end
        if isRight then S.rightHeld = false end
        return true
    end
    local isPress = true
    if isLeft then
        isPress = (S.leftHeld ~= true)
        S.leftHeld = true
    elseif isRight then
        isPress = (S.rightHeld ~= true)
        S.rightHeld = true
    end
    if not isPress then return true end
    local m = S.PanelM()
    local lx, ly = mx - m.x, my - m.y
    if isRight then
        S.Close("right-click")
        return true
    end
    if not isLeft then return true end
    local cbx, cby, csize = CloseLayout(m)
    if lx >= cbx and lx < cbx + csize and ly >= cby and ly < cby + csize then
        S.Close("close-box")
        return true
    end
    local pos = S.HitPos(mx, my, m)
    if pos == m.prevPos or pos == m.nextPos then
        if #(S.pages or {}) > 1 then
            S.SetPage((S.page or 1) + ((pos == m.prevPos) and -1 or 1))
        end
        return true
    end
    if pos ~= nil then
        local sku = S.SlotAt(pos)
        if type(sku) == "table" then S.Buy(sku.id) end
    end
    return true
end
-- 滚轮处理：鼠标命中面板内翻页并吞掉滚轮
function S.HandleWheel(downward)
    if not S.visible then return false end
    local mx, my = S.MousePos()
    if mx == nil or not S.HitPanel(mx, my) then return false end
    if #(S.pages or {}) > 1 then
        S.SetPage((S.page or 1) + ((downward == true) and 1 or -1))
    end
    return true
end
-- 模式与玩家状态判定
local function ModeActive()
    if type(Mode) == "table" and type(Mode.Is) == "function" and Mode.ID_BLOODMOON ~= nil then
        return Mode.Is(Mode.ID_BLOODMOON) == true
    end
    return B.Shared(false) ~= nil
end
local function CanOpen()
    if not ModeActive() then return false, "finished" end
    local st = B.Shared(false)
    if st == nil or st.finished == true then return false, "finished" end
    local rec = B.PlayerRecord(B.LocalPid())
    if type(rec) ~= "table" then return false, "no_player" end
    local v = type(rec.vitals) == "table" and rec.vitals or nil
    if v ~= nil and (v.dead == true or (tonumber(v.hp) ~= nil and tonumber(v.hp) <= 0)) then
        return false, "dead"
    end
    return true
end
-- 关闭面板（保留控件隐藏，重开直接复用）
function S.Close(reason)
    S.HideTip()
    if S.built then S.ShowAll(false) end
    S.CloseInventory()
    S.visible = false
    S.hover = nil
    S.leftHeld, S.rightHeld = false, false
    S.status, S.statusColour = nil, nil
    S.page = 1
    SetCameraHold(false)
    return true
end
-- 打开面板：联动打开背包并贴背包摆位
function S.Open()
    local can, reason = CanOpen()
    if not can then
        if reason == "dead" then B.NotifyText("bm_msg_dead", "Waiting for dawn revive")
        elseif reason == "finished" then B.NotifyText("bm_msg_finished", "The match has ended")
        else B.NotifyText("bm_msg_no_player", "Local player not found") end
        return false
    end
    if S.visible then return true end
    S.page = 1
    S.status, S.statusColour = nil, nil
    S.hover = nil
    S.leftHeld, S.rightHeld = false, false
    S.BuildPages()
    S.lastDataFrame = S.frames
    local scope = InvScope()
    if scope ~= nil and type(scope.SyncItemSprites) == "function" then
        MCF_Invoke(scope.SyncItemSprites)
    end
    S.OpenInventory()
    local m = S.PanelM()
    local alive = S.built and S.ExistsIn("", S.ROOT) and S.ExistsIn(S.ROOT, S.CLOSE_BG)
    local needBuild = not alive or S.buildX ~= m.x or S.buildY ~= m.y or S.buildCell ~= m.cell
    if needBuild then
        local f = S.frames
        if f - (S.failFrame or -100000) < (tonumber(Cfg().RetryGapFrames) or 30) then return false end
        S.DeleteControls()
        S.lastColour = {}
        local ok = RunScreen(function() return BuildAll(m) end)
        if not ok then
            S.failFrame = f
            S.DeleteControls()
            return false
        end
        S.built = true
        S.buildX, S.buildY, S.buildCell = m.x, m.y, m.cell
    end
    S.visible = true
    S.failFrame = nil
    S.ShowAll(true)
    S.Refresh()
    SetCameraHold(true)
    return true
end
-- 开关切换
function S.Toggle()
    if S.visible then
        S.Close("toggle")
        return true
    end
    return S.Open()
end
function S.IsVisible()
    return S.visible == true
end
-- 键盘入口（integration.OnKey 在 actors 之前派发）：绑定键开关，打开时 E / Esc 一并关闭
function S.OnKey(key, down)
    local k = type(key) == "string" and string.lower(key) or ""
    local KB = type(Grid) == "table" and Grid.Keybinds or nil
    local matched = false
    if type(KB) == "table" and type(KB.MatchAny) == "function" then
        matched = KB.MatchAny("bloodmoon_shop", key) == true
    elseif k == "b" then
        matched = true
    end
    if matched then
        if down == true then
            if S.toggleHeld ~= true then
                S.toggleHeld = true
                S.Toggle()
            end
        else
            S.toggleHeld = nil
        end
        return true
    end
    if not S.visible then return false end
    if k == "escape" or k == "esc" or k == "e" then
        if down == true then S.Close("key") end
        return true
    end
    return false
end
-- 按钮回调兼容入口（本面板不使用引擎按钮，鼠标统一走 HandleMouse）
function S.OnControlActivated(name)
    if type(name) ~= "string" or string.sub(name, 1, #PFX) ~= PFX then return false end
    return true
end
-- 显示帧驱动（由 OnUpdate 的 OnUpdateDisplay 调用，纯本机表现）
function S.OnUpdateDisplay()
    S.frames = (S.frames or 0) + 1
    if not S.visible then return end
    if not CanOpen() then S.Close("state-closed"); return end
    if S.status ~= nil and type(S.statusFrame) == "number"
        and (S.frames - S.statusFrame) > (S.statusHold or 180) then
        S.status, S.statusColour = nil, nil
    end
    local syncInvEvery = math.max(1, math.floor(tonumber(Cfg().InventorySyncFrames) or 20))
    if (S.frames % syncInvEvery) == 1 then S.OpenInventory() end
    local m = S.PanelM()
    local aliveEvery = math.max(1, tonumber(Cfg().AliveCheckFrames) or 20)
    local controlsOk = true
    if (S.frames % aliveEvery) == 0 then controlsOk = S.ExistsIn("", S.ROOT) end
    if not controlsOk or S.buildX ~= m.x or S.buildY ~= m.y or S.buildCell ~= m.cell then
        local f = S.frames
        local gap = tonumber(Cfg().RetryGapFrames) or 30
        if f - (S.failFrame or -100000) >= gap then
            S.DeleteControls()
            S.lastColour = {}
            local ok = RunScreen(function() return BuildAll(m) end)
            if ok then
                S.built = true
                S.buildX, S.buildY, S.buildCell = m.x, m.y, m.cell
                S.ShowAll(true)
            else
                S.DeleteControls()
                S.failFrame = f
                S.visible = false
                SetCameraHold(false)
                return
            end
        end
    end
    if not S.visible then return end
    S.Refresh()
    S.UpdateHover()
end
-- 退出战局清理
function S.Cleanup()
    S.HideTip()
    S.DeleteControls()
    S.CloseInventory()
    S.visible = false
    S.pages = nil
    S.panelCache, S.panelSrc = nil, nil
    SetCameraHold(false)
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_shop_ui"] = true
return S
