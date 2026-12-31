-- 09_bw_shop_view.lua —— 起床战争商店面板的**纯渲染**部分
-- 职责（C-SHOP-PANEL@1）：
-- · Build —— 36 格底 + 36 图标 + 36 数量文字 + 描边/标题/页码/余额/页名/
-- 状态/操作提示，**只在首次打开时建一次**（之后只改值，R3.4）；
-- · Refresh —— 翻页只重铺当前页的精灵/文字/显隐，不删不重建；
-- · ShowAll —— 整块显隐（关闭面板用逐控件 ShowControl，不反复 DeleteControl）；
-- · UpdateHover—— 悬停高亮 + 悬停提示框（鼠标离开面板或翻页必须删除提示框）。
-- 三条实测约束（沿用 08_jei_view.lua 的结论）：
-- 1) 子控件必须挂在底板（MCFBW_SHP_ROOT）下面：根节点上的同层文字会被底板盖住；
-- 2) AddSpriteControl / AddTextControl 返回 void，建完必须 ControlExists 复核；
-- 3) 内容没变就不要下发 SetControlText（会触发父节点布局重算）。
local E = MCF_BWSHOP_ENV
local S = E.S
local UI = E.UI
local __MCF_SCOPE = E.__MCF_SCOPE
local SLOT_COUNT = 36
-- 标题条第一行：TITLE 在 padX，页码从右缘内缩 40；页名单独占第二行（整行宽），
-- 俄文长页名（"Оружие и инструменты"）不再被裁成半截。更长的按像素截尾。
local PAGE_RIGHT = 40
local WHITE = E.WHITE
local TEXT_COLOUR = E.TEXT_COLOUR
local DIM_COLOUR = E.DIM_COLOUR
local RED_COLOUR = E.RED_COLOUR
local ANCHOR_BR = E.ANCHOR_BR
local function LogLine(fmt, ...)
    local text = tostring(fmt or "")
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, text, ...)
        if ok then text = formatted end
    end
-- 商店 UI 日志只落文件：面板每帧 / 每次刷新都会写例行行，走 Log 会刷控制台。
    local line = "[MCF.BWShop] " .. text
    if type(LogToFile) == "function" then
        local ok = MCF_Invoke(LogToFile, line)
        if ok then return end
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok then return end
    end
    if type(Log) == "function" then
        MCF_Invoke(Log, line)
    end
end
-- 文本测宽与按像素裁剪 -------------------------------------------------------
-- 引擎没有"文本控件实际宽度"的查询接口；这里用 04_tooltip.lua 的 TextPx
-- （UTF-8 逐字估算：ASCII ≈ 0.55em、空格 ≈ 0.34em、中文/西里尔 ≈ 1em）作为
-- 唯一测宽口径 —— 与提示框折行用的是同一份实现，两处算出来的宽度不会打架。
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local ELLIPSIS = "…"
local function StyleSize(style)
    local fn = __MCF_SCOPE.StylePx
    if type(fn) == "function" then
        local ok, size = MCF_Invoke(fn, style)
        if ok and type(size) == "number" then return size end
    end
    return 12
end
local function TextWidth(text, style)
    text = tostring(text or "")
    if text == "" then return 0 end
    local fn = __MCF_SCOPE.TextPx
    if type(fn) == "function" then
        local ok, width = MCF_Invoke(fn, text, StyleSize(style))
        if ok and type(width) == "number" then return width end
    end
    -- 兜底（TextPx 不可用）：按 0.55em / 1em 估
    local size = StyleSize(style)
    local total = 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local b = ch:byte(1)
        if b ~= nil and b < 0x80 then
            total = total + ((ch == " ") and size * 0.34 or size * 0.55)
        else
            total = total + size
        end
    end
    return total
end
local function SplitChars(text)
    local out = {}
    for ch in string.gmatch(tostring(text or ""), UTF8_CHAR) do out[#out + 1] = ch end
    return out
end
-- 截尾：保留头部，放不下就换成 …
local function FitHead(text, style, maxPx)
    if TextWidth(text, style) <= maxPx then return text end
    local ellW = TextWidth(ELLIPSIS, style)
    local budget = maxPx - ellW
    if budget <= 0 then return ELLIPSIS end
    local chars = SplitChars(text)
    local out, used = {}, 0
    for i = 1, #chars do
        local w = TextWidth(chars[i], style)
        if used + w > budget then break end
        out[#out + 1] = chars[i]
        used = used + w
    end
    return table.concat(out) .. ELLIPSIS
end
-- 截中间（**尾部优先**）：状态行末尾的「xN（-N 级）」是三语里最关键的两组信息，
-- 必须完整保留；头部按剩余宽度保留，并回退到最近的词边界（英文/俄文按空格，
-- 中文没有空格就按字）。末尾固定先取 16 个字符 —— " x8 (-4 Lv)" /
-- " x8 (-4 ур.)" / " x8（-4 级）" 都落在这一段里。
local function FitMid(text, style, maxPx)
    text = tostring(text or "")
    if TextWidth(text, style) <= maxPx then return text end
    local ellW = TextWidth(ELLIPSIS, style)
    local budget = maxPx - ellW
    if budget <= 0 then return ELLIPSIS end
    local chars = SplitChars(text)
    local total = #chars
    local tailStart = math.max(1, total - 15)
    -- 尾部起点若落在单词中间，后移到下一个空格（避免出现 "…рсть" 这种残词）。
    -- 只在后移后仍能保住末尾片段（≥ 8 个字符）时采用 —— 中文没有空格，不会命中。
    if tailStart > 1 and chars[tailStart] ~= " " and chars[tailStart - 1] ~= " " then
        for i = tailStart, total do
            if chars[i] == " " then
                if total - i >= 8 then tailStart = i end
                break
            end
        end
    end
    -- 尾部宽度；若尾部本身就超预算，从末尾按宽度往前裁（最后一个字一定保留）
    local tailW = 0
    for i = tailStart, total do tailW = tailW + TextWidth(chars[i], style) end
    local tailLimit = budget * 0.75
    if tailW > tailLimit then
        local used, from = 0, total + 1
        for i = total, 1, -1 do
            local w = TextWidth(chars[i], style)
            if used + w > tailLimit and from <= total then break end
            used = used + w
            from = i
        end
        tailStart, tailW = from, used
    end
    -- 头部：剩余预算，先逐字填满，再回退到词边界（不损失超过 40% 宽度）
    local headBudget = budget - tailW
    local headChars, headUsed = {}, 0
    for i = 1, tailStart - 1 do
        local w = TextWidth(chars[i], style)
        if headUsed + w > headBudget then break end
        headChars[#headChars + 1] = chars[i]
        headUsed = headUsed + w
    end
    if #headChars > 0 and #headChars < tailStart - 1 and headChars[#headChars] ~= " " then
        for i = #headChars, 1, -1 do
            if headChars[i] == " " then
                local trimmed, trimmedWidth = {}, 0
                for k = 1, i - 1 do
                    trimmed[#trimmed + 1] = headChars[k]
                    trimmedWidth = trimmedWidth + TextWidth(headChars[k], style)
                end
                if trimmedWidth >= headUsed * 0.6 then
                    headChars, headUsed = trimmed, trimmedWidth
                end
                break
            end
        end
    end
    return table.concat(headChars) .. ELLIPSIS .. table.concat(chars, "", tailStart, total)
end
-- 对外：按像素宽度排版文本。keepTail = true 时截中间（保尾部关键信息），
-- 否则截尾（页名之类只需要能看到开头）。
function S.FitText(text, style, maxPx, keepTail)
    text = tostring(text or "")
    local limit = tonumber(maxPx)
    if limit == nil or limit <= 0 then return text end
    if keepTail == true then return FitMid(text, style, limit) end
    return FitHead(text, style, limit)
end
-- 建一张贴图控件，并按候选精灵顺序逐个复核（引擎没有"精灵是否存在"查询接口，
-- 只能靠 ControlExists 实测；贴图名写错时 Add 不会报错，只是控件没建出来）。
local function AddSpriteIn(parent, name, candidates, x, y, w, h, z)
    if type(AddSpriteControl) ~= "function" then return false end
    for i = 1, #candidates do
        local sprite = candidates[i]
        if type(sprite) == "string" and sprite ~= "" then
            S.DelOne(parent, name)
            MCF_Invoke(AddSpriteControl, parent, name, sprite, E.ANCHOR_TL,
                { x = w, y = h, z = z }, { x = x, y = y, z = z }, false)
            if S.ExistsIn(parent, name) then return true end
        end
    end
    return false
end
local function AddTextIn(parent, name, text, x, y, z, style, anchor)
    if type(AddTextControl) ~= "function" then return false end
    S.DelOne(parent, name)
    MCF_Invoke(AddTextControl, parent, name, tostring(text or ""),
        anchor or E.ANCHOR_TL,
        { x = x, y = y, z = z }, false, style or "Normal")
    return S.ExistsIn(parent, name)
end
-- 建整棵控件树。返回 true = 全部建好（任一关键控件失败就整体失败，
-- 由调用方删干净，绝不留下"半成品面板"）。
local function BuildAll(m)
    local root = S.ROOT
    local base = m.zBase
    -- 底板（根节点，绝对坐标 Panel.x / Panel.y —— 不用 SetControlLayoutX）
    local okBase = AddSpriteIn("", root,
        { "MCFP_TIP_SOLID", "MCFP_GRID_TEX" },
        m.x, m.y, m.width, m.height, base)
    if okBase ~= true then return false end
    S.SetColourIn("", root, m.bgColour)
    -- 描边：1px 上 / 下 / 左 / 右（子控件，局部坐标允许负数，同 TipRender）
    local strips = {
        { -1, -1, m.width + 2, 1 },
        { -1, m.height, m.width + 2, 1 },
        { -1, 0, 1, m.height },
        { m.width, 0, 1, m.height },
    }
    for i = 1, 4 do
        local name = S.BD .. i
        local st = strips[i]
        if AddSpriteIn(root, name, { "MCFP_TIP_SOLID", "MCF_GRID_TEX" },
            st[1], st[2], st[3], st[4], base + 1) ~= true then
            return false
        end
        S.SetColourIn(root, name, m.borderColour)
    end
    -- 36 个格子底 + 36 个图标 + 36 个数量文字（一次性建好，翻页只改值）
    local pagIcon = S.PagIcon()
    local inset = math.floor((m.cell - m.icon) / 2)
    for pos = 1, SLOT_COUNT do
        local lx, ly = S.LocalRect(pos, m)
        if lx == nil then return false end
        local slotName = S.SLOT .. pos
        if AddSpriteIn(root, slotName,
            { m.slotSprite, "MCFP_JEI_SLOT", "MCF_GRID_TEX" },
            lx, ly, m.cell, m.cell, base + 1) ~= true then
            return false
        end
        S.SetColourIn(root, slotName, m.slotTint)
        local ix, iy = lx + inset, ly + inset
        local iconName = S.ICON .. pos
        local candidates
        if pos == S.PrevPos() or pos == S.NextPos() then
            -- 翻页槽：固定绿色羊毛（约定 4 的三级兜底链）
            candidates = { pagIcon, "MCF_ICON_GREEN_WOOL", "MCF_GRID_TEX" }
        else
            candidates = { "MCF_GRID_TEX" }
        end
        if AddSpriteIn(root, iconName, candidates,
            ix, iy, m.icon, m.icon, base + 2) ~= true then
            return false
        end
        S.SetColourIn(root, iconName, WHITE)
        -- 数量文字：挂在**图标控件**下、bottom_right 锚点内缩 (2,1)px，
        -- 与快捷栏物品数量（hotbar/02_render.lua，截图里箭矢 x63 那个）完全同款。
        -- 不渲染；快捷栏这条父控件 + 锚点路径是实机验证过能渲染的。
        local cntName = S.CNT .. pos
        if AddTextIn(iconName, cntName, "",
            m.icon - 2, m.icon - 1, 3, m.textStyle, ANCHOR_BR) ~= true then
            return false
        end
    end
    -- 悬停高亮（z = base + 4，压在图标之上、提示框之下）。
    -- 精灵与背包 ShowHoverRect 同款：MCFP_HOTBAR_SEL 按面板缩放换算成
    -- MCFP_HOVER_<scale> 白框，失败降级 MCFP_HOVER_BORDER —— 观感与背包一致。
    local hlSprite = m.hoverSprite
    if hlSprite == nil or hlSprite == "MCFP_HOTBAR_SEL" then
        hlSprite = "MCFP_HOVER_" .. tostring(math.floor(tonumber(m.scale) or 2))
    end
    if AddSpriteIn(root, S.HL, { hlSprite, "MCFP_HOVER_BORDER", "MCF_GRID_TEX" },
        0, 0, m.cell, m.cell, base + 4) ~= true then
        return false
    end
    -- 文本（z = base + 3）。标题条三行：标题 + 页码 / 页名 / 状态；
    -- 底部信息条两行：余额 + 操作提示。
    local textZ = base + 3
-- 行基线由 PanelM 按当前字号算（俄文行高比中文高，写死 18 会顶到标题行）
    local titleY = tonumber(m.titleLineY) or 4
    local pageNameY = tonumber(m.pageNameLineY) or (titleY + 14)
    local statusY = tonumber(m.statusLineY) or (pageNameY + 14)
    if statusY < 2 then statusY = 2 end
    local footerY = m.height - m.padY - m.footerH
    local walletY = footerY + (tonumber(m.footerRow1Y) or 4)
    local hintY = footerY + (tonumber(m.footerRow2Y) or 16)
    if AddTextIn(root, S.TITLE,
        (function()
-- 标题独占第一行左半：右端要给页码留位置，按像素宽裁剪
            local text = S.Lang("mcf_shop_title", "村民商店", "Villager Shop")
            if type(S.FitText) == "function" then
                local titleMaxPx = math.max(24,
                    m.width - m.padX * 2 - PAGE_RIGHT - 4)
                text = S.FitText(text, m.titleStyle, titleMaxPx, false)
            end
            return text
        end)(),
        m.padX, titleY, textZ, m.titleStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.TITLE, TEXT_COLOUR)
    if AddTextIn(root, S.PAGENAME, "",
        m.padX, pageNameY, textZ, m.textStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.PAGENAME, DIM_COLOUR)
    if AddTextIn(root, S.PAGE, "",
        m.width - m.padX - PAGE_RIGHT, titleY, textZ, m.textStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.PAGE, DIM_COLOUR)
    if AddTextIn(root, S.STATUS, "", m.padX, statusY, textZ, m.textStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.STATUS, RED_COLOUR)
    if AddTextIn(root, S.WALLET, "", m.padX, walletY, textZ, m.textStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.WALLET, TEXT_COLOUR)
    if AddTextIn(root, S.HINT,
        S.Lang("mcf_shop_close_hint", "右键空白处关闭", "Right-click background to close"),
        m.padX, hintY, textZ, m.textStyle) ~= true then
        return false
    end
    S.SetColourIn(root, S.HINT, DIM_COLOUR)
    -- 建出来默认可见：必须先全部收起来，避免开场闪一帧（08_jei_view 同款做法）
    S.ShowCtl(root, false)
    S.ShowCtl(S.HL, false)
    S.ShowCtl(S.TITLE, false)
    S.ShowCtl(S.PAGENAME, false)
    S.ShowCtl(S.PAGE, false)
    S.ShowCtl(S.STATUS, false)
    S.ShowCtl(S.WALLET, false)
    S.ShowCtl(S.HINT, false)
    for i = 1, 4 do S.ShowCtl(S.BD .. i, false) end
    for pos = 1, SLOT_COUNT do
        S.ShowCtl(S.SLOT .. pos, false)
        S.ShowCtl(S.ICON .. pos, false)
        S.ShowCtl(S.CNT .. pos, false)
    end
    return true
end
-- Build：清干净 -> 一次性建 36x3 + 文本 -> 复核。失败返回 false（调用方负责删除）。
function S.Build()
    if type(AddSpriteControl) ~= "function" then return false end
    local m = S.PanelM()
    -- 物品图标表（SyncItemSprites 会把 mcf_items_list 的 blockIcon 灌进
    -- UI.itemSprites；翻页槽的 green_wool 图标也靠它解析）
    if type(__MCF_SCOPE.SyncItemSprites) == "function" then
        MCF_Invoke(__MCF_SCOPE.SyncItemSprites)
    end
    S.DeleteControls()
    S.lastSprite = {}
    S.lastText = {}
    local ok = __MCF_SCOPE.RunScreen(function() return BuildAll(m) end)
    if ok ~= true then
        LogLine("build failed (controls removed)")
        S.DeleteControls()
        return false
    end
    S.built = true
    S.buildCount = (S.buildCount or 0) + 1
    -- 记录本次建控件用的绝对坐标：OnDraw 据此判断背包搬家 / 换分辨率后要不要重建
    S.buildX, S.buildY = m.x, m.y
    -- ★ 验收②：本行只应在"首次打开 / 控件被引擎清掉后重建"时出现；
    -- 翻页（SetPage / NextPage / PrevPage）走 Refresh，绝不会重建控件。
    LogLine("build #%d grid=%dx%d slots=%d texts=6 z=%d",
        S.buildCount, m.cols, m.rows, SLOT_COUNT, m.zBase)
    return true
end
-- 整块显隐（打开 / 关闭用；关闭时不删控件，重建代价高于隐藏）
function S.ShowAll(on)
    if S.built ~= true then return false end
    local show = (on == true)
    __MCF_SCOPE.RunScreen(function()
        S.ShowCtl(S.ROOT, show)
        for i = 1, 4 do S.ShowCtl(S.BD .. i, show) end
        S.ShowCtl(S.HL, show and S.hover ~= nil)
        S.ShowCtl(S.TITLE, show)
        S.ShowCtl(S.PAGENAME, show)
        S.ShowCtl(S.PAGE, show)
        S.ShowCtl(S.WALLET, show)
        S.ShowCtl(S.HINT, show)
        S.ShowCtl(S.STATUS, show and type(S.status) == "string")
        for pos = 1, SLOT_COUNT do
            S.ShowCtl(S.SLOT .. pos, show)
            if not show then
                S.ShowCtl(S.ICON .. pos, false)
                S.ShowCtl(S.CNT .. pos, false)
            end
        end
        return true
    end)
    if show == true then S.Refresh() end
    return true
end
-- 重铺当前页（R3.4：只改精灵 / 文字 / 显隐，不删不重建）----------------------
-- ★ 性能口径（商店开着时本函数每显示帧跑一遍）：
-- · 本页目录快照（SlotAt 36 次跨模块查询）只在 翻页 / 目录版本变化 时重建；
-- · 逐槽禁用判定（IsDisabled -> StockLeft -> LocalStock 跨界调用）只在
-- 等级 / 目录版本 / 页码 / 购买 变化时重算（S.Buy 会主动作废）；
-- · 其余每帧工作退化为"值缓存比对"（ShowCtl/SetSpriteIf/SetTextIf/SetColourIf
-- 全部带缓存），稳定状态下不再下发任何引擎调用。
function S.Refresh()
    if S.built ~= true then return false end
    local m = S.PanelM()
    local count = S.PageCount()
    local page = math.floor(tonumber(S.page) or 1)
    if page < 1 then page = 1 end
    if page > count then page = count end
    S.page = page
    local level = S.LocalLevel()
    local team = S.LocalTeam()
    local prevPos, nextPos = S.PrevPos(), S.NextPos()
    local pagIcon = S.PagIcon()
    local canPage = (count > 1)
    local hasItem = false
    -- 引擎的父控件隐藏不一定连带隐藏子控件（08_jei_view 的 Refresh 也按 shown 逐控件
    -- 下发），所以重铺时一律带上"面板当前是否可见"，避免关闭后图标残留在屏幕上。
    local shown = S.visible == true
    -- 本页槽位内容快照：翻页 / 目录重建时才重扫 36 格（悬停 / 点击同帧直接读表）
    local rev = S.CatalogRevision()
    if type(S.pageSkus) ~= "table" or S.pageSkusPage ~= page or S.pageSkusRev ~= rev then
        local snapshot = {}
        for pos = 1, SLOT_COUNT do
            local sku = S.SlotAt(page, pos)
            if type(sku) == "table" then snapshot[pos] = sku end
        end
        S.pageSkus = snapshot
        S.pageSkusPage, S.pageSkusRev = page, rev
        S.pageDisabled = nil  -- 内容变了，禁用表随之作废
    end
    local pageSkus = S.pageSkus
    -- 逐槽禁用表：等级 / 版本 / 页码没变就沿用（购买时 S.Buy 已作废）
    local trapStamp = (type(S.TrapStateStamp) == "function") and S.TrapStateStamp() or ""
    if S.pageDisabled == nil or S.disLevel ~= level
        or S.disRev ~= rev or S.disPage ~= page or S.disTrapStamp ~= trapStamp then
        local disabledMap = {}
        for pos = 1, SLOT_COUNT do
            local sku = pageSkus[pos]
            if type(sku) == "table" then
                disabledMap[pos] = (S.IsDisabled(sku, level) == true)
            end
        end
        S.pageDisabled = disabledMap
        S.disLevel, S.disRev, S.disPage, S.disTrapStamp = level, rev, page, trapStamp
    end
    local disabledByPos = S.pageDisabled
    __MCF_SCOPE.RunScreen(function()
        for pos = 1, SLOT_COUNT do
            local iconName = S.ICON .. pos
            local cntName = S.CNT .. pos
            if pos == prevPos or pos == nextPos then
                -- 翻页槽：绿色羊毛 + 无数量；总页数 = 1 时染禁用色（约定 5）
                S.SetSpriteIf(iconName, pagIcon)
                S.SetColourIf(S.ROOT, iconName, canPage and WHITE or m.disabledTint)
                S.SetTextIf(cntName, "")
                S.ShowCtl(iconName, shown)
                S.ShowCtl(cntName, false)
            else
                local sku = pageSkus[pos]
                if type(sku) == "table" and S.TeamVisible(sku, team) then
                    hasItem = true
                    local sprite = (type(sku.icon) == "string" and sku.icon ~= "") and sku.icon
                    if type(sprite) ~= "string" or sprite == "" then
                        sprite = (UI.itemSprites or {})[sku.item]
                    end
-- ★ 兜底不能用 MCF_GRID_TEX（8x8 纯白）：商品图标一旦没解析出来，
--   整格就是一个大白色方块 —— 实机看到的"起床战争商店大量白色方块"就是它。
--   退回格子底图（灰底），至少不会糊出一片白。
                    if type(sprite) ~= "string" or sprite == "" then
                        sprite = (type(m.slotSprite) == "string" and m.slotSprite ~= "")
                            and m.slotSprite or "MCFP_JEI_SLOT"
                    end
                    S.SetSpriteIf(iconName, sprite)
                    local disabled = (disabledByPos[pos] == true)
                    S.SetColourIf(S.ROOT, iconName, disabled and m.disabledTint or WHITE)
                    local n = S.EffectiveCount(sku)
                    if n > 1 then
                        S.SetTextIf(cntName, tostring(n))
                        S.ShowCtl(cntName, shown)
-- 一次性诊断：角标路径写一行日志（父控件 / 数量），实测不渲染时有迹可循
                        if S.cntDiag ~= true then
                            S.cntDiag = true
                            LogLine("count badge set pos=%d n=%d parent=%s",
                                pos, n, tostring(S.ParentOf(cntName)))
                        end
                    else
                        S.SetTextIf(cntName, "")
                        S.ShowCtl(cntName, false)
                    end
                    S.ShowCtl(iconName, shown)
                else
                    -- 空槽（含队伍过滤留下的洞，§2.3.7）：格子底照铺，图标不画
                    S.SetTextIf(cntName, "")
                    S.ShowCtl(iconName, false)
                    S.ShowCtl(cntName, false)
                end
            end
        end
        -- 标题条：页名 + 页码；底部：余额 + 操作提示。
        -- 页名按**像素宽**裁剪（俄文页名比中/英长得多，固定字符数会顶到页码控件），
        -- 可用宽 = 页码控件左缘 - 页名控件左缘。结果缓存：页名没变就不重新测宽。
        local pageName = S.PageLabel(page)
-- 页名独占标题条第二行：整行宽度都给它（俄文长页名不再被裁成半截）
        local nameMaxPx = math.max(24, m.width - m.padX * 2)
        if S.pageNameKey ~= pageName or S.pageNameMaxPx ~= nameMaxPx then
            S.pageNameKey, S.pageNameMaxPx = pageName, nameMaxPx
            S.pageNameFit = S.FitText(pageName, m.textStyle, nameMaxPx, false)
        end
        S.SetTextIf(S.PAGENAME, S.pageNameFit or pageName)
        S.SetTextIf(S.PAGE, string.format("%d/%d", page, count))
-- 余额 / 提示也按像素宽裁剪：俄文两句都比中/英长，底部条只有 panel 宽
        local lineMaxPx = math.max(24, m.width - m.padX * 2)
        local walletText = string.format(
            S.Lang("mcf_shop_wallet", "等级 Lv %d", "Lv %d"), level)
        local hintText = S.Lang("mcf_shop_close_hint",
            "右键空白处关闭", "Right-click background to close")
        if type(S.FitText) == "function" then
            walletText = S.FitText(walletText, m.textStyle, lineMaxPx, false)
            hintText = S.FitText(hintText, m.textStyle, lineMaxPx, false)
        end
        S.SetTextIf(S.WALLET, walletText)
        S.SetTextIf(S.HINT, hintText)
        -- 状态行：优先显示最近一次购买 / 拒绝提示，没有就显示空页提示（R5.3）
        local status = S.status
        local colour = S.statusColour
        if type(status) ~= "string" or status == "" then
            status = nil
            if hasItem ~= true then
                status = S.Lang("mcf_shop_empty_page", "本页暂无商品", "No items on this page")
                colour = DIM_COLOUR
            end
        end
        if type(status) == "string" and status ~= "" then
            -- 按 STATUS 控件的**实际可用像素宽度**排版（整行：width - 2*padX）。
            -- 尾部（"xN（-N 级）"）完整保留、头部按剩余宽度保留并省略 —— 三语下
            -- 「商品数量」与「扣减等级」两组关键信息都不会被截掉。
            -- ★ 只改排版：语言表 mcf_shop_buy_ok 的 %s/%d/%d 占位符契约不变。
            local statusMaxPx = math.max(24, m.width - m.padX * 2)
            local statusKey = status .. "|"
                .. tostring(colour and (tostring(colour[1]) .. ","
                    .. tostring(colour[2]) .. "," .. tostring(colour[3]))) .. "|"
                .. tostring(statusMaxPx) .. "|" .. tostring(m.textStyle)
            if S.statusKey ~= statusKey then
                S.statusKey = statusKey
                S.statusFit = S.FitText(status, m.textStyle, statusMaxPx, true)
            end
            S.SetTextIf(S.STATUS, S.statusFit or status)
            S.SetColourIf(S.ROOT, S.STATUS, colour or RED_COLOUR)
            S.ShowCtl(S.STATUS, shown)
        else
            S.ShowCtl(S.STATUS, false)
        end
        return true
    end)
    return true
end
-- 悬停高亮 + 提示框（每显示帧）---------------------------------------------
-- ★ 整体包 RunScreen：本函数所有 SetPos / ShowControl / 建框都必须落在
-- 坐标系，是"商店悬停和背包不一样"的主要嫌疑。
-- ★ 高亮每帧重对齐（与背包 ShowHoverRect 同款自愈）：只在换格时挪框的话，
-- 一次 SetPos 静默失败就会一直失效。
function S.UpdateHover()
    if S.built ~= true or S.visible ~= true then return false end
    return __MCF_SCOPE.RunScreen(function()
        local m = S.PanelM()
        local function ClearHover()
            if S.hover ~= nil then
                S.hover = nil
                S.ShowCtl(S.HL, false)
            end
            if S.tipKey ~= nil then S.HideTip() end
        end
        local mx, my = S.MousePos()
        if mx == nil then
            ClearHover()
            return true
        end
        -- 鼠标离开面板：高亮与提示框都必须消失（约定 7）
        if S.HitPanel(mx, my) ~= true then
            ClearHover()
            return true
        end
        local pos = S.HitPos(mx, my, m)
        if pos ~= nil then
            local lx, ly = S.LocalRect(pos, m)
            if lx ~= nil then
                S.SetPos(S.HL, lx, ly, m.zBase + 4)
                S.ShowCtl(S.HL, true)
            else
                S.ShowCtl(S.HL, false)
            end
        elseif S.hover ~= nil then
            S.ShowCtl(S.HL, false)
        end
        S.hover = pos
        -- 提示框内容：翻页槽 -> 上一页 / 下一页；商品槽 -> 明细；空槽 -> 不显示
        local rows, key, tipSku = nil, nil, nil
        if pos == S.PrevPos() or pos == S.NextPos() then
            local isPrev = (pos == S.PrevPos())
            key = string.format("page:%d:%d", pos, S.PageCount())
            rows = {
                {
                    text = isPrev
                        and S.Lang("mcf_shop_prev_page", "上一页", "Previous page")
                        or S.Lang("mcf_shop_next_page", "下一页", "Next page"),
                    colour = WHITE,
                    style = m.textStyle,
                },
            }
            if S.PageCount() <= 1 then
                rows[#rows + 1] = {
                    text = S.Lang("mcf_shop_empty_page", "本页暂无商品", "No items on this page"),
                    colour = DIM_COLOUR,
                    style = m.textStyle,
                }
            end
        elseif type(pos) == "number" then
            local sku = S.PageSku(pos)
            if type(sku) == "table" and S.TeamVisible(sku, S.LocalTeam()) then
                local disabled = S.IsDisabled(sku)
                key = string.format("sku:%s:%d:%s:%s", tostring(sku.id), S.LocalLevel(),
                    tostring(S.StockLeft(sku)), tostring(disabled))
                tipSku = sku
            end
        end
        if key == nil and rows == nil then
            if S.tipKey ~= nil then S.HideTip() end
            return true
        end
        local hint = S.TipHint(mx, my, pos, m)
        if key ~= nil and tipSku ~= nil then
            -- ★ 商品提示懒计算：SkuTipRows 含 4 次跨语言查表 + WrapText，悬停期间
            -- 每帧都会走到这里 —— 只有 key 变了（内容真要变）或框丢了才重算。
            if S.tipKey ~= key then
                S.ShowTip(S.SkuTipRows(tipSku), mx, my, hint, key)
            elseif S.TipFollow(mx, my, hint) ~= true then
                -- 框被别的路径删掉了：重建一次（内容与尺寸按当前鼠标位置重新量）
                S.ShowTip(S.SkuTipRows(tipSku), mx, my, hint, key)
            end
            return true
        end
        -- 翻页槽提示：rows 已经在手（单行，代价可忽略），走原路径
        if type(rows) ~= "table" or #rows == 0 then
            if S.tipKey ~= nil then S.HideTip() end
            return true
        end
        if S.tipKey ~= key then
            S.ShowTip(rows, mx, my, hint, key)
        elseif S.TipFollow(mx, my, hint) ~= true then
            -- 框被别的路径删掉了：重建一次（内容与尺寸按当前鼠标位置重新量）
            S.ShowTip(rows, mx, my, hint, key)
        end
        return true
    end)
end
-- 整块重建提示框（内容变化时）。几何 / 描边 / 逐行文字全部交给 TipRender。
function S.ShowTip(rows, mx, my, hint, key)
    local R = __MCF_SCOPE.TipRender
    if type(R) ~= "table" or type(R.Build) ~= "function" then return false end
    local m = S.PanelM()
    local spec = S.TipSpec(rows, mx, my, hint, m)
    local ok, w, h = MCF_Invoke(R.Build, spec)
    if ok ~= true or w == nil then
        S.tipKey = nil
        S.tipW, S.tipH = nil, nil
        return false
    end
    S.tipW, S.tipH = tonumber(w), tonumber(h)
    S.tipKey = key
    return true
end
-- 内容没变：只挪底板（文字是底板的子控件，跟着走）
function S.TipFollow(mx, my, hint)
    local R = __MCF_SCOPE.TipRender
    if type(R) ~= "table" then return false end
    if S.ExistsIn("", S.TIP) ~= true then
        S.tipKey = nil
        return false
    end
    local m = S.PanelM()
    local spec = S.TipSpec(nil, mx, my, hint, m)
    local w, h = tonumber(S.tipW), tonumber(S.tipH)
    if (w == nil or h == nil) and type(R.Measure) == "function" then
        local ok, mw, mh = MCF_Invoke(R.Measure, spec)
        if ok == true then w, h = mw, mh end
    end
    if type(R.PlaceFor) ~= "function" or type(R.Move) ~= "function" then return false end
    local okPlace, x, y = MCF_Invoke(R.PlaceFor, spec, w or 0, h or 0)
    if okPlace ~= true or x == nil then return false end
    MCF_Invoke(R.Move, spec, x, y)
    return true
end