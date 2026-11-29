-- 08_jei_tip.lua —— 自 08_jei.lua 拆出（原 1567-1804 行）
-- 共享状态经全局环境表 MCF_JEI_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_JEI_ENV
local Exists = E.Exists
local JEI = E.JEI
local LogLine = E.LogLine
local MousePos = E.MousePos
local PFX = E.PFX
local STYLE_SMALL = E.STYLE_SMALL
local UI = E.UI
local __MCF_SCOPE = E.__MCF_SCOPE
-- 以下为原 08_jei.lua 原文（未改动，除标注处）
local TIP_Z = 10           -- 底板层（比界面控件高，但仍在有效层范围内）
-- 说明最多几行。这个数有**两个**用途，必须一致：
-- 1) 内容生成器最多产出这么多行（超出就截断）；
-- 2) 删除时按它扫子控件名（LINE_1 .. LINE_n）。
-- 原来只给了 3，而调用方又按 TIP_MAX_LINES+2 生成 5 行 —— 删只删到第 3 行，
-- 第 4/5 行成了永远删不掉的孤儿，下次 AddTextControl 同名静默失败，
-- 表现就是"提示框更新了、最后两行还是旧的"。
-- 现在两边共用这一个上限，取 12：标题 / id / 属性 / 简介折行都放得下。
local TIP_MAX_LINES = 12
local TIP_LINE_GAP = 3
-- 子控件前缀：TipRender 用它拼 TITLE / ID / LINE_n / BD_n 四个后缀。
-- JEI 的行内容由 TipSpec 组装，序号从 1 开始顺排，所以标题 / id / 说明共用一个前缀。
local TIP_PREFIX = PFX .. "TIP_"
-- 内缩与行高也走通用配置（Settings.Inventory / Settings.Tooltip），默认与背包同值：
-- 9 / 7 / 16 —— 这样两处的框体观感一致，不再是"JEI 更挤一点"。
-- 兜底常量必须与 scripts/player/ui/01_layout.lua 的 DEFAULTS 对齐。
function JEI.TipPad()
    local inv = UI.settings or {}
    return tonumber(inv.tooltipPaddingX) or 9,
        tonumber(inv.tooltipPaddingY) or 7,
        tonumber(inv.tooltipLineHeight) or 16
end
-- 配色是**通用**的：走 04_tooltip.lua 的 TooltipColour（
-- MCFActors.Settings.Tooltip > Settings.Inventory > 兜底），
-- 与背包提示框同一份真源 —— 改配置一处，两处一起变。
function JEI.TipColours()
    local pick = __MCF_SCOPE.TooltipColour
    -- 字段名 -> 配置键 + 兜底色。兜底值只用于 04_tooltip 还没装载的极端情况。
    local fields = {
        { "bg", "tooltipBgColour", { 8, 8, 10, 235 } },
        { "border", "tooltipBorderColour", { 72, 72, 84, 255 } },
        { "title", "tooltipTitleColour", { 255, 255, 255, 255 } },
        { "text", "tooltipTextColour", { 205, 205, 210, 255 } },
        { "sub", "tooltipSubColour", { 150, 150, 158, 255 } },
        { "hint", "tooltipHintColour", { 140, 140, 148, 255 } },
    }
    local out = {}
    for i = 1, #fields do
        local field, key, fallback = fields[i][1], fields[i][2], fields[i][3]
        out[field] = fallback
        if type(pick) == "function" then
            local ok, col = MCF_Invoke(pick, key, fallback)
            if ok and type(col) == "table" and #col >= 3 then out[field] = col end
        end
    end
    return out
end
-- 样式可配置：config/jei.lua 的 tipTitleStyle / tipBodyStyle。
-- 默认用 "Normal" —— 中文在所有语言下都能渲染；"Fine"（tips 字体）对中文
-- 不一定有字形，会退化成"有框没字"。
local function TipStyles()
    local s = JEI.settings or {}
    local title = s.tipTitleStyle
    if type(title) ~= "string" or title == "" then title = "Normal" end
    local body = s.tipBodyStyle
    if type(body) ~= "string" or body == "" then body = "Normal" end
    return title, body
end
local function TextPx(text, style)
    local fn = __MCF_SCOPE.TextPx
    local sp = __MCF_SCOPE.StylePx
    local size = (type(sp) == "function") and sp(style) or 10
    if type(fn) == "function" then
        local ok, w = MCF_Invoke(fn, tostring(text or ""), size)
        if ok and type(w) == "number" then return w end
    end
    return #tostring(text or "") * 6
end
local function TipLines(desc, maxPx)
    if type(desc) ~= "string" or desc == "" then return {} end
    local wrap = __MCF_SCOPE.WrapText
    if type(wrap) == "function" then
        local ok, lines = MCF_Invoke(wrap, desc, STYLE_SMALL, maxPx)
        if ok and type(lines) == "table" and #lines > 0 then return lines end
    end
    return { desc }
end
-- 折行宽度：跟背包提示框用同一个算式（config 的 tooltipWidth 减去左右内缩与余量），
-- 这样"同一个物品说明"在两处折出来的行数和行宽一致，肉眼不会觉得是两个模组做的。
function JEI.TipWrapPx()
    -- 共享算式（04_tooltip.lua 的 __MCF_SCOPE.TipWrapWidth）：
    -- min(配置 tooltipWidth, 屏幕宽) - 左右内缩 - 余量。
    -- 三个提示框用同一个预算，折出来的行宽才一致，也不会宽过屏幕。
    if type(__MCF_SCOPE.TipWrapWidth) == "function" then
        local ok, px = MCF_Invoke(__MCF_SCOPE.TipWrapWidth)
        if ok and tonumber(px) then return tonumber(px) end
    end
    local inv = UI.settings or {}
    local w = tonumber(inv.tooltipWidth) or 300
    local padX = tonumber(inv.tooltipPaddingX) or 9
    return math.max(40, w - 2 * padX - 10)
end
-- 屏幕宽实测：JEI 面板贴屏幕右缘，遮罩的绝对 x + 宽就是真实屏幕宽（引擎单位）。
-- 为什么非要这一手：只开 JEI（背包 / 工作台都没开）时背包的屏幕探针不存在，
-- ScreenSize 会退回 config 的 1920；而窗口可能只有 1366 —— 框就会按 1920 摆，
-- 右缘被真窗口裁掉。遮罩是贴右的，回读它比任何推算都可靠。
function JEI.MaskScreenW()
    if type(GetControlAbsolutePos) ~= "function" or type(GetControlSize) ~= "function" then
        return nil
    end
    local ok, pos = MCF_Invoke(GetControlAbsolutePos, "", JEI.MASK)
    if not ok or type(pos) ~= "table" or type(pos.x) ~= "number" or pos.x <= 0 then
        return nil
    end
    local w = 0
    local okSize, size = MCF_Invoke(GetControlSize, "", JEI.MASK)
    if okSize and type(size) == "table" then
        w = tonumber(size.x) or tonumber(size[1]) or 0
    end
    local total = pos.x + w
    if total > 200 then return total end
    return nil
end
-- 这一帧的提示框该往哪边展开 —— 按**格子列**判定，不看鼠标 x。
-- JEI 面板本身就是 9 列网格：第 5~9 列（9*0.5 之后）一律贴到鼠标左边展开。
-- 用格子而不是鼠标的理由同背包：鼠标在同一个格子里左右滑动不该让提示框来回翻
-- （每翻一次都是整块重建，视觉上就是提示框在抖）。
-- 面板贴屏幕右缘，所以右半屏的列必然放不下 —— 按列判比按像素判更早、更稳。
-- 返回 hint 表（给 PlaceTipRect 用）：forceRight / cellRight。
function JEI.TipHint()
    local m = JEI.M()
    local hint = { forceRight = false }
    -- 实测屏幕宽交给 PlaceTipRect / Measure（优先于探针与 config）。
    local maskW = JEI.MaskScreenW()
    if maskW ~= nil then hint.screenW = maskW end
    local mx, my = MousePos()
    if mx == nil then return hint end
    local x, y = JEI.PanelRect()
    local lx, ly = mx - x, my - y
    local cols = math.max(1, math.floor(m.cols or 9))
-- 只有鼠标真在格区里才按列判；标题 / 页脚 / 面板外都退回纯空间检查。
    if ly < m.titleH or ly >= m.titleH + m.rows * m.cell then return hint end
    if lx < 0 or lx >= m.cols * m.cell + m.padX * 2 then return hint end
    local col = math.floor((lx - m.padX) / m.cell) + 1
    if col < 1 then col = 1 end
    if col > cols then col = cols end
    local fn = __MCF_SCOPE.TipCellRightAligned
    if type(fn) == "function" then
        local ok, value = MCF_Invoke(fn, col, cols)
        if ok then hint.forceRight = value == true end
    else
        hint.forceRight = col > cols * 0.5
    end
-- 格子右缘的屏幕 x：空间检查用（框特别宽时靠左的列也可能放不下）
    local rx = m.padX + (col - 1) * m.cell + m.cell
    hint.cellRight = (JEI.baseX or 0) + rx
    return hint
end
function JEI.HideTip()
    __MCF_SCOPE.TipRender.Delete(JEI.TipSpec(nil, nil, nil, { forceRight = false }))
    JEI.tipFor = nil
    JEI.tipLines = {}
    JEI.tipW = nil
    JEI.tipH = nil
    JEI.tipAnchor = nil
end
-- 提示框数据表：JEI 这一侧**唯一**需要准备的东西。
-- 行内容由调用方给（标题 / 物品 id / 说明），建框描边逐行文字全交给
-- __MCF_SCOPE.TipRender —— 与背包走的是同一份实现，不存在"两边各写一套"。
-- spec 为 nil / 只给 rows 空表时用于删除。
function JEI.TipSpec(rows, mx, my, hint)
    local col = JEI.TipColours()
    local padX, padY, lineH = JEI.TipPad()
    local inv = UI.settings or {}
    if type(hint) ~= "table" then hint = JEI.TipHint() end
    return {
        root = JEI.TIP,
        prefix = TIP_PREFIX,
        maxLines = TIP_MAX_LINES,
        bgColour = col.bg,
        borderColour = col.border,
        padX = padX,
        padY = padY,
        lineHeight = lineH,
        minWidth = tonumber(inv.tooltipMinWidth) or 128,
        maxWidth = tonumber(inv.tooltipWidth) or 300,
        z = TIP_Z,
        offsetX = 16,
        offsetY = 18,
        mx = mx,
        my = my,
        hint = hint,
        rows = rows or {},
    }
end
-- 整块重建：内容行交给**共享生成器** __MCF_SCOPE.TooltipLines（背包同一个），
-- 几何 / 锚点 / 描边 / 建控件交给 __MCF_SCOPE.TipRender。
-- 这一侧不再自己拼行：以前 JEI 只拼"标题+id+简介"，缺了属性行与底部提示，
-- 同一个物品在两处显示不一样 —— 现在两边内容必然一致。
function JEI.ShowTip(item, title, desc, mx, my, anchor, hint)
    if type(item) ~= "string" or item == "" then
        item = tostring(title or "")
    end
    if item == "" then return end
    -- JEI 是"物品图鉴"：没有槽位数量、也不能左键拿起，所以不带 count / showHint。
    -- 标题与简介优先用调用方给的（图鉴里已经查好了），缺省再让共享生成器自己查。
    -- 注意：label 只在"确实是标签"时才传 —— 传空串或传成物品 id 会让共享生成器
    -- 放弃自己去问物品系统，标题就退化成原始 id（中文名丢失）。
    local entry = {
        item = item,
        showHint = false,
        maxLines = TIP_MAX_LINES,
    }
    if JEI.CheatActive() then
-- 作弊模式：底部加一行操作提示（走 entry.hintText 覆盖，04_tooltip.lua 支持），
-- 悬停物品时就能看到三个键各是什么，不用猜
        entry.hintText = JEI.Lang(
            "作弊：左键取1 · Shift取一组 · 右键配方",
            "Cheat: LMB take 1 · Shift+LMB stack · RMB recipes")
    end
    if type(title) == "string" and title ~= "" and title ~= item then entry.label = title end
    if type(desc) == "string" and desc ~= "" then entry.desc = desc end
    local rows = __MCF_SCOPE.TooltipLines(entry, { wrapPx = JEI.TipWrapPx() })
    -- anchor 参数只为兼容老调用方：TipRender 的锚点恒为左上角，
    -- "往左展开"靠坐标算，不靠换锚点（换锚点会把文字推到框外）。
    local spec = JEI.TipSpec(rows, mx, my, hint)
    local builtW, builtH, builtAnchor = __MCF_SCOPE.TipRender.Build(spec)
    if builtW == nil then
        JEI.tipW, JEI.tipH = nil, nil
        JEI.tipAnchor = nil
        JEI.tipFor = nil
        if JEI.settings and JEI.settings.debug then
            LogLine("tip build failed for " .. tostring(item))
        end
        return
    end
    JEI.tipW, JEI.tipH = builtW, builtH
    JEI.tipLines = rows
    JEI.tipAnchor = builtAnchor
    JEI.tipFor = item
end
-- 内容没变：只把底板（连同下面的文字）挪到鼠标旁边 —— 每帧一次，不重建。
-- 返回 false 只有一种情况：框已经不存在（被别的路径删了），调用方要重建。
-- 往左展开时左缘 = 鼠标 - 偏移 - **实际框宽**，所以必须传上一帧建出来的尺寸；
-- 拿空 rows 重新 Measure 得到的是最小宽度，框会盖住鼠标。
function JEI.TipFollow(mx, my, hint)
    if not Exists(JEI.TIP) then
        JEI.tipFor = nil
        return false
    end
    if type(hint) ~= "table" then hint = JEI.TipHint() end
    local spec = JEI.TipSpec(nil, mx, my, hint)
    local w = tonumber(JEI.tipW)
    local h = tonumber(JEI.tipH)
    if w == nil or h == nil then
        local mw, mh = __MCF_SCOPE.TipRender.Measure(spec)
        w, h = mw, mh
    end
    local x, y = __MCF_SCOPE.TipRender.PlaceFor(spec, w, h)
    __MCF_SCOPE.TipRender.Move(spec, x, y)
    return true
end
-- 开关 / 每帧 ----------------------------------------------------------------
