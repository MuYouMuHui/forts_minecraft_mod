-- 09_bw_shop.lua —— 起床战争「脚本化村民商店」独立面板（装配 / 状态 / 生命周期）
-- 契约：C-SHOP-PANEL@1（plan §2.2.5）
-- 形态：6 列 x 6 行 = 36 格自绘网格；31 号位置（6 行 1 列）= 上一页、36 号位置
-- （6 行 6 列）= 下一页，两格固定显示绿色羊毛；其余 34 格是商品槽。
-- 标题条（页名 + 页码 + 状态行）与底部信息条（余额 + 操作提示）都在网格之外。
-- 分工（三个文件，一次装载）：
-- · 09_bw_shop.lua —— 本文件：常量 / 几何 / 目录查询包装 / 状态 / 开合 / 分页
-- · 09_bw_shop_view.lua —— 建控件（只建一次）/ 翻页只改值 / 悬停高亮 / 提示框
-- · 09_bw_shop_input.lua —— 命中测试 / 鼠标与滚轮 / 按下沿
-- ★ 本面板只做本机表现：
-- · 不写任何共享 data（页码是本机 UI 状态）；
-- · 不发同步事件（购买一律转调 Grid.BedWarsShop.RequestBuy）；
-- · 不改 data.mcfLevel（等级只读，用于禁用外观与提示框文案）。
-- ★ 目录未就绪（T1 未落地 / 物理帧校验尚未完成）时按"空面板"渲染，绝不报错。
-- ★ 文件热重载：引擎禁止运行期 dofile（见 08_ui_parts.lua 的实测注释），改配置
-- 必须重载模组；调试路径是 Grid.BedWarsShopCatalog.Rebuild()，面板只在
-- Revision() 变化后夹取页码并重铺当前页。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文（与背包 / JEI 同一作用域）
local UI = __MCF_SCOPE.UI
MCFPlayers = MCFPlayers or {}
local S = {}
MCFPlayers.Shop = S
-- 控件命名（固定，见 C-SHOP-PANEL@1 行为约定第 1 条）---------------------
local PFX = "MCFBW_SHP_"
S.PFX = PFX
S.ROOT = PFX .. "ROOT"        -- 底板
S.BD = PFX .. "BD_"           -- 描边 + 1..4
S.SLOT = PFX .. "SLOT_"       -- 格子底 + pos
S.ICON = PFX .. "ICON_"       -- 图标 + pos
S.CNT = PFX .. "CNT_"         -- 数量文字 + pos
S.HL = PFX .. "HL"            -- 悬停高亮
S.TITLE = PFX .. "TITLE"      -- 标题（村民商店）
S.PAGE = PFX .. "PAGE"        -- 页码
S.WALLET = PFX .. "WALLET"    -- 余额（等级）
S.PAGENAME = PFX .. "PAGENAME"-- 当前页名
S.STATUS = PFX .. "STATUS"    -- 状态行（购买成功 / 拒绝 / 空页）
S.HINT = PFX .. "HINT"        -- 操作提示
-- 提示框底板名：约定 1 固定为 MCFBW_SHP_TIP（运行期验证按控件名查找）。
-- 约定 7 写作 "Panel.tipPrefix .. TIP"；默认配置里 tipPrefix = MCFBW_SHP_TIP_，
-- 两者拼出来的名字不同。这里取**固定名**（约定 1），子控件前缀仍用 Panel.tipPrefix
-- （约定 7 后半），并在删除时把两种拼法的残留一起清掉。
S.TIP = PFX .. "TIP"
-- 层级（约定 2）：底板 zBase / 描边与槽 +1 / 图标 +2 / 文字 +3 / 高亮 +4 /
-- 提示框底板 +5、提示文字 +6（TipRender 内部用 z+1）。
-- zBase 默认 14 → 最大 20，落在引擎实测上限内（见 PANEL_DEFAULTS.zBase）。
local TIP_MAX_LINES = 16
-- 固定常量（与 plan §2.2.2 逐字一致；T1 的 ShopCatalog 提供同名常量时以它为准）
local DEFAULT_PREV_POS = 31
local DEFAULT_NEXT_POS = 36
local SLOT_COUNT = 36
local ITEM_SLOT_COUNT = 34
local WHITE = { 255, 255, 255, 255 }
local TEXT_COLOUR = { 232, 234, 240, 255 }
local DIM_COLOUR = { 168, 172, 182, 255 }
local COUNT_COLOUR = { 226, 226, 232, 255 }
local RED_COLOUR = { 255, 96, 96, 255 }
local GREEN_COLOUR = { 130, 220, 150, 255 }
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
-- 面板几何默认值（plan §2.2.1 表格；配置没升级时这些就是最终值）--------------
-- cell 36 -> 48、icon 32 -> 44：面板从 240x292 放大到 316x380，网格仍是 6x6。
-- followInventory：面板位置跟随背包面板（打开商店时会同时打开背包），
-- 优先贴在背包右侧，右侧放不下（含给 JEI 留出的宽度）时改贴左侧。
local PANEL_DEFAULTS = {
    x = 350, y = 75, scale = 2,
    cell = 48, icon = 44, cols = 6, rows = 6,
    padX = 14, padY = 14, titleH = 34, footerH = 30,
    followInventory = true,
    inventoryGap = 16,
    screenMargin = 12,
    bgColour = { 20, 22, 28, 238 },
    borderColour = { 72, 72, 84, 255 },
    slotSprite = "MCFP_JEI_SLOT",
    slotTint = { 176, 180, 192, 255 },
    hoverSprite = "MCFP_HOTBAR_SEL",  -- 与背包同款：Build 时按缩放换算成 MCFP_HOVER_<scale> 白框
    disabledTint = { 96, 96, 104, 255 },
    titleStyle = "Normal",
    textStyle = "Normal",
-- ★ 层级上限 0..20（08_jei_view.lua:615 实测："z 写 90/91 会被并到同一层，
-- 所以层值统一压在 0..20"；仓库其余 HUD 面板均 ≤10）。zBase = 14 时派生层为
-- 底板 14 / 描边与槽 15 / 图标 16 / 文字 17 / 高亮 18 / 提示框底板 19 /
-- 提示文字 20 —— 正好顶到上限，不越界。
    zBase = 14,
    tipPrefix = PFX .. "TIP_",
}
-- 工具 ----------------------------------------------------------------------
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
-- 例行日志只写首次：面板复用 / 背包随商店开关都是高频路径，
-- 同一 key 再出现就静默（异常分支仍走 LogLine 每次全写）。
local logSeen = {}
local function LogOnceKey(key, fmt, ...)
    local k = tostring(key or "")
    if logSeen[k] == true then return end
    logSeen[k] = true
    LogLine(fmt, ...)
end
-- 语言取词：MCF_Lang(key, zh, en) —— 当前语言表 -> 英文 -> 调用方 zh 兜底。
-- 缺 key（T5 还没落地）时永远返回中文兜底，不会出现空白文本（R6.3）。
local function Lang(key, zh, en)
    if type(MCF_Lang) == "function" then
        local ok, text = MCF_Invoke(MCF_Lang, key, zh, en)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return zh
end
S.Lang = Lang
-- UTF-8 安全截断（Lua 5.1 没有 utf8 库；模式串与 04_tooltip.lua 一致）
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local function Clip(text, maxChars)
    text = tostring(text or "")
    local limit = tonumber(maxChars)
    if limit == nil or limit <= 0 then return text end
    local out, count = {}, 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        count = count + 1
        if count > limit then break end
        out[#out + 1] = ch
    end
    return table.concat(out)
end
S.Clip = Clip
-- 颜色归一化（配置可能写成 {R,G,B,A} / {R,G,B} / 缺项）
local function ReadColour(value, fallback)
    if type(value) ~= "table" then return fallback end
    local r = tonumber(value[1] or value.r)
    local g = tonumber(value[2] or value.g)
    local b = tonumber(value[3] or value.b)
    local a = tonumber(value[4] or value.a) or 255
    if r == nil or g == nil or b == nil then return fallback end
    return { math.floor(r), math.floor(g), math.floor(b), math.floor(a) }
end
-- 配置 / 目录读取（全部防御性：表不在就按默认值走）---------------------------
local function Config()
    if type(Grid) ~= "table" then return nil end
    if type(Grid.BedWarsShopConfig) ~= "table" then return nil end
    return Grid.BedWarsShopConfig
end
function S.Catalog()
    if type(Grid) ~= "table" then return nil end
    if type(Grid.BedWarsShopCatalog) ~= "table" then return nil end
    return Grid.BedWarsShopCatalog
end
-- 会话层（T3 提供）：RequestBuy / RequestClose / LocalStock / LocalTeam
function S.Session()
    if type(Grid) ~= "table" then return nil end
    if type(Grid.BedWarsShop) ~= "table" then return nil end
    return Grid.BedWarsShop
end
-- 屏幕尺寸 / JEI 占位 / 与背包的相对摆位 -----------------------------------
-- 引擎没有直接的"屏幕宽高"查询，沿用 03_crafting.lua 的探针实现（ScreenSize），
-- 探针未就绪时返回 nil，由调用方退回配置坐标。
-- ★ ScreenSize 会走两次引擎查询（探针绝对坐标 + 尺寸），而 PanelM 每帧被
-- Refresh / UpdateHover / SlotRect / HitPanel 调用多次；这里按显示帧缓存
-- 30 帧，换分辨率时最迟半秒内跟上，避免每帧十几次引擎调用。
local SCREEN_TTL = 30
local function ScreenSize()
    local frames = S.frames or 0
    if S.screenCache ~= nil and (frames - (S.screenFrame or -1e9)) < SCREEN_TTL then
        return S.screenCache[1], S.screenCache[2]
    end
    local fn = __MCF_SCOPE.ScreenSize
    if type(fn) == "function" then
        local ok, w, h = MCF_Invoke(fn)
        if ok and type(w) == "number" and w > 320 then
            local hh = (type(h) == "number" and h > 240) and h or nil
            S.screenCache = { w, hh }
            S.screenFrame = frames
            return w, hh
        end
    end
    S.screenCache = nil
    S.screenFrame = frames
    return nil, nil
end
-- JEI（右侧物品列表）在背包打开时会自动出现，摆位时必须把它占掉的宽度让出来，
-- 否则窄窗口上商店右缘会压在 JEI 上面。JEI 配置未就绪时用它的 DEFAULTS。
local function JeiLeft(screenW)
    local jei = __MCF_SCOPE.JEI
    if type(jei) ~= "table" then return nil end
    local st = jei.settings
    if type(st) ~= "table" then st = jei.DEFAULTS end
    if type(st) ~= "table" or st.enabled == false then return nil end
    local cols = tonumber(st.cols) or 9
    local cell = tonumber(st.cell) or 36
    local padX = tonumber(st.padX) or 6
    local margin = tonumber(st.margin) or 12
    return screenW - margin - (cols * cell + padX * 2)
end
-- 摆位：打开商店时背包一定同时打开。商店放在背包**左侧**；
-- 左侧贴到屏幕边缘放不下时改贴背包右侧；两边都放不下时才夹回屏幕内
-- （此时可能与背包重叠，这是极端窄窗口下的兜底，不作为常态）。
-- ★ 每次调用都重算：背包的 anchorJEI 校正、换分辨率都会改变 x/width，
-- 面板在 OnDraw 里检测到建控件时的坐标变了会重建一次。
local function PlacePanel(m)
    local inv = UI.settings
    local invX = type(inv) == "table" and tonumber(inv.x) or nil
    local invY = type(inv) == "table" and tonumber(inv.y) or nil
    local invW = type(inv) == "table" and tonumber(inv.width) or nil
    if m.followInventory ~= true or invX == nil or invW == nil or invW <= 0 then
        m.x, m.y = m.cfgX, m.cfgY
        return
    end
    local sw, sh = ScreenSize()
    if sw == nil then sw = 1920 end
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
    if sh ~= nil then
        local maxY = math.floor(sh - margin - m.height)
        if maxY < margin then maxY = margin end
        if y > maxY then y = maxY end
    end
    if y < margin then y = margin end
    m.x, m.y = x, y
end
-- 面板几何：合并配置 + 默认值。缓存按"配置里 Panel 表的引用"失效，
-- 因此 T1 重建配置（换了一张表）时会自动重算，平时每帧零分配。
function S.PanelM()
    local cfg = Config()
    local src = cfg and cfg.Panel or nil
    if S.panelCache ~= nil and S.panelSrc == src then
        PlacePanel(S.panelCache)
        return S.panelCache
    end
    local m = {}
    for key, value in pairs(PANEL_DEFAULTS) do
        if type(value) == "table" then
            local copy = {}
            for i = 1, #value do copy[i] = value[i] end
            m[key] = copy
        else
            m[key] = value
        end
    end
    if type(src) == "table" then
        for key, value in pairs(PANEL_DEFAULTS) do
            local raw = src[key]
            if type(value) == "number" then
                local n = tonumber(raw)
                if n ~= nil and n == n then m[key] = n end
            elseif type(value) == "string" then
                if type(raw) == "string" and raw ~= "" then m[key] = raw end
            elseif type(value) == "boolean" then
                if type(raw) == "boolean" then m[key] = raw end
            elseif type(value) == "table" then
                m[key] = ReadColour(raw, m[key])
            end
        end
    end
    -- 6x6 是需求硬约束（R2.1）：配置写别的数也按 6 处理（诊断由 T1 的编译期输出）
    m.cols, m.rows = 6, 6
    m.pageSize = SLOT_COUNT
    m.cell = math.max(8, math.floor(m.cell))
    m.icon = math.max(4, math.floor(m.icon))
    m.padX = math.max(0, math.floor(m.padX))
    m.padY = math.max(0, math.floor(m.padY))
    m.titleH = math.max(0, math.floor(m.titleH))
    m.footerH = math.max(0, math.floor(m.footerH))
    -- ★ 俄文界面适配（用户反馈：俄文村民商店有些文本重叠）：
    -- 标题条要放"标题 / 页名 / 页码"一行 + "状态"一行，底部条要放"余额"一行 +
    -- "操作提示"一行。俄文行高比中文高，配置里写死的 34 / 30 会让状态行顶到
    -- 标题行的下缘、提示行压到面板底边。这里按当前字号反推最小高度，
    -- 只往上抬、不往下压（配置写大仍按配置走），三语都不会再叠。
    local titlePx = 12
    local textPx = 12
    if type(__MCF_SCOPE.StylePx) == "function" then
        local okT, sizeT = MCF_Invoke(__MCF_SCOPE.StylePx, m.titleStyle)
        if okT and tonumber(sizeT) then titlePx = tonumber(sizeT) end
        local okX, sizeX = MCF_Invoke(__MCF_SCOPE.StylePx, m.textStyle)
        if okX and tonumber(sizeX) then textPx = tonumber(sizeX) end
    end
    if titlePx < 8 then titlePx = 12 end
    if textPx < 8 then textPx = 12 end
-- 标题条现在放三行：标题 / 页码一行，页名单独一行，状态一行。
-- ★ 页名必须独占一行：俄文 "Оружие и инструменты" 在 316px 面板里
--   和标题挤同一行只能显示 "Оружие и инст…"（用户反馈"文本被大量省略"）。
    local minTitleH = 4 + titlePx + 2 + textPx + 2 + textPx + 4
    if m.titleH < minTitleH then m.titleH = minTitleH end
-- 余额行 + 提示行 + 上下各 4px
    local minFooterH = 4 + textPx + 2 + textPx + 4
    if m.footerH < minFooterH then m.footerH = minFooterH end
-- 三行文本的基线（面板内局部坐标）：标题 4，页名紧跟标题字高 + 2，状态再下一行
    m.titleLineY = 4
    m.pageNameLineY = 4 + titlePx + 2
    m.statusLineY = m.pageNameLineY + textPx + 2
-- 底部条两行的行内偏移（相对"底部条顶边"）：余额 4，提示再下移一行
    m.footerRow1Y = 4
    m.footerRow2Y = 4 + textPx + 2
    m.zBase = math.floor(m.zBase)
    m.width = m.padX * 2 + m.cols * m.cell
    m.height = m.padY * 2 + m.titleH + m.rows * m.cell + m.footerH
    -- 提示框沿用背包那套尺寸（config/tooltip.lua 是两份 UI 共用的真源）
    local inv = UI.settings or {}
    m.tipPadX = tonumber(inv.tooltipPaddingX) or 9
    m.tipPadY = tonumber(inv.tooltipPaddingY) or 7
    m.tipLineH = tonumber(inv.tooltipLineHeight) or 16
    m.tipMaxWidth = tonumber(inv.tooltipWidth) or 300
    m.tipMinWidth = tonumber(inv.tooltipMinWidth) or 128
    -- 配置里的绝对坐标先记下来：跟随背包时它只作为"背包信息不可用"的兜底。
    m.cfgX, m.cfgY = m.x, m.y
    PlacePanel(m)
    S.panelSrc = src
    S.panelCache = m
    return m
end
-- 屏幕矩形 -> 局部坐标用的换算（底板在 Panel.x / Panel.y）
function S.LocalRect(pos, m)
    local sx, sy, w, h = S.SlotRect(pos, m)
    if sx == nil then return nil end
    m = m or S.PanelM()
    return sx - m.x, sy - m.y, w, h
end
-- 槽位矩形：唯一真源是 Grid.BedWarsShopCatalog.SlotRect（§2.2.2 公式），
-- 这里只做防御性兜底 —— T1 未就绪时用同一套公式算，命中矩形与控件位置仍然同源。
function S.SlotRect(pos, m)
    m = m or S.PanelM()
    local p = math.floor(tonumber(pos) or 0)
    if p < 1 or p > SLOT_COUNT then return nil end
    local cat = S.Catalog()
    if cat ~= nil and type(cat.SlotRect) == "function" then
        local ok, sx, sy, w, h = MCF_Invoke(cat.SlotRect, p, m)
        if ok and type(sx) == "number" and type(sy) == "number" then
            return sx, sy, tonumber(w) or m.cell, tonumber(h) or m.cell
        end
    end
    local row = math.ceil(p / 6)
    local col = ((p - 1) % 6) + 1
    return m.x + m.padX + (col - 1) * m.cell,
        m.y + m.padY + m.titleH + (row - 1) * m.cell,
        m.cell, m.cell
end
function S.PanelRect()
    local m = S.PanelM()
    return m.x, m.y, m.width, m.height
end
-- 31 / 36 以目录常量为准（禁止各自硬编码，§2.2.4）
function S.PrevPos()
    local cat = S.Catalog()
    local pos = cat and tonumber(cat.PREV_POS)
    return pos or DEFAULT_PREV_POS
end
function S.NextPos()
    local cat = S.Catalog()
    local pos = cat and tonumber(cat.NEXT_POS)
    return pos or DEFAULT_NEXT_POS
end
function S.ItemSlotCount()
    local cat = S.Catalog()
    local n = cat and tonumber(cat.ITEM_SLOTS)
    return n or ITEM_SLOT_COUNT
end
-- 目录查询（全部纯读；未就绪时返回空值，不报错）----------------------------
function S.PageCount()
    local cat = S.Catalog()
    if cat ~= nil and type(cat.PageCount) == "function" then
        local ok, value = MCF_Invoke(cat.PageCount)
        if ok and type(value) == "number" and value >= 1 then
            return math.floor(value)
        end
    end
    return 1 -- 目录未就绪 / 配置为空：永远至少 1 页（R5.3）
end
function S.PageAt(index)
    local cat = S.Catalog()
    if cat ~= nil and type(cat.PageAt) == "function" then
        local ok, page = MCF_Invoke(cat.PageAt, index)
        if ok and type(page) == "table" then return page end
    end
    return nil
end
function S.SlotAt(page, pos)
    local cat = S.Catalog()
    if cat ~= nil and type(cat.SlotAt) == "function" then
        local ok, sku = MCF_Invoke(cat.SlotAt, page, pos)
        if ok and type(sku) == "table" then return sku end
        return nil
    end
    -- 兜底：直接读编译产物 ShopPage.slots[pos]（§2.2.1 结构）
    local compiled = S.PageAt(page)
    if type(compiled) == "table" and type(compiled.slots) == "table" then
        local sku = compiled.slots[pos]
        if type(sku) == "table" then return sku end
    end
    return nil
end
function S.Sku(id)
    if type(id) ~= "string" or id == "" then return nil end
    local cat = S.Catalog()
    if cat ~= nil and type(cat.Sku) == "function" then
        local ok, sku = MCF_Invoke(cat.Sku, id)
        if ok and type(sku) == "table" then return sku end
    end
    return nil
end
-- 按 id 在当前页的槽位缓存里找回 skuRef。目录的 Sku(id) 对 invalid 商品返回 nil
-- （§2.2.4 语义 2），但面板点击仍要能拿到那一格的对象来显示"未上架"提示。
function S.PageSkuById(id)
    if type(id) ~= "string" then return nil end
    if type(S.pageSkus) == "table" then
        for pos = 1, SLOT_COUNT do
            local sku = S.pageSkus[pos]
            if type(sku) == "table" and sku.id == id then return sku end
        end
    end
    return nil
end
-- 当前页的槽位内容缓存：Refresh 时按页取一次，悬停 / 点击直接读表，
-- 避免同一帧内对同一个 pos 反复走目录查询（目录 Revision 变化时 Refresh 会重建）。
function S.PageSku(pos)
    local cached = S.pageSkus and S.pageSkus[pos]
    if type(cached) == "table" then return cached end
    local sku = S.SlotAt(S.page or 1, pos)
    if type(sku) == "table" then
        if type(S.pageSkus) ~= "table" then S.pageSkus = {} end
        S.pageSkus[pos] = sku
    end
    return sku
end
function S.PageLabel(index)
    local cat = S.Catalog()
    if cat ~= nil and type(cat.PageLabel) == "function" then
        local ok, text = MCF_Invoke(cat.PageLabel, index)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    local page = S.PageAt(index)
    if type(page) == "table" then
        if type(page.label) == "string" and page.label ~= "" then return page.label end
        if type(page.source_id) == "string" then return page.source_id end
    end
    return ""
end
function S.CatalogRevision()
    local cat = S.Catalog()
    if cat ~= nil and type(cat.Revision) == "function" then
        local ok, value = MCF_Invoke(cat.Revision)
        if ok and type(value) == "number" then return math.floor(value) end
    end
    return 0
end
-- 队伍可见性：sku == nil -> false；sku.team 或 team 缺失 -> true（兜底现有行为）
function S.TeamVisible(sku, team)
    if type(sku) ~= "table" then return false end
    local cat = S.Catalog()
    if cat ~= nil and type(cat.TeamVisible) == "function" then
        local ok, visible = MCF_Invoke(cat.TeamVisible, sku, team)
        if ok then return visible == true end
    end
    if sku.team == nil or team == nil then return true end
    return sku.team == team
end
function S.LocalTeam()
    local shop = S.Session()
    if type(shop) == "table" and type(shop.LocalTeam) == "function" then
        local ok, value = MCF_Invoke(shop.LocalTeam)
        if ok and type(value) == "number" then return value end
    end
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.LocalTeam) == "function" then
        local ok, value = MCF_Invoke(Grid.BedWars.LocalTeam)
        if ok and type(value) == "number" then return value end
    end
    return nil
end
-- 等级（货币）：只读 data.mcfLevel[pid]，每显示帧取一次 —— 捡矿升级 / 购买扣级 /
-- 被击杀掉级都能在 1 帧内反映（§2.3.1「余额一致性」）。
function S.LocalLevel()
    local level = 1
    if type(data) == "table" and type(data.mcfLevel) == "table" and S.pid ~= nil then
-- 读口径与经验条一致：字符串键 + 整数四舍五入（experience.lua 的 E.Get/E.Int）
        local exp = (type(Grid) == "table") and Grid.BedWarsExp or nil
        if type(exp) == "table" and type(exp.Get) == "function" and type(exp.Int) == "function" then
            level = exp.Int(exp.Get(data.mcfLevel, S.pid), 1)
        else
            local raw = tonumber(data.mcfLevel[S.pid]) or tonumber(data.mcfLevel[tostring(S.pid)])
            if raw ~= nil then level = raw end
        end
    end
    if level < 0 then level = 0 end
    return math.floor(level)
end
-- 本机玩家队伍号（引擎 GetLocalTeamId）：只用来算"队伍边"，失败返回 nil
function S.LocalTeamId()
    if type(GetLocalTeamId) ~= "function" then return nil end
    local ok, value = MCF_Invoke(GetLocalTeamId)
    local teamId = ok and tonumber(value) or nil
    if teamId ~= nil and teamId > 0 then return math.floor(teamId) end
-- 引擎接口拿不到时退回会话层给的 1/2 队伍号（只影响显示，购买端仍按真 teamId 校验）
    local fallback = S.LocalTeam()
    if type(fallback) == "number" then return math.floor(fallback) end
    return nil
end
-- 队伍边：teamId % MAX_SIDES（与 04_bedwars_api.lua 的 TeamSideOf 同一口径）
function S.LocalTeamSide()
    local teamId = S.LocalTeamId()
    if teamId == nil then return nil end
    local sides = tonumber(MAX_SIDES) or 2
    if sides < 1 then sides = 2 end
    return math.floor(teamId) % sides
end
-- 本边当前团队附魔档位（0 = 未解锁）
function S.LocalTeamEnchant(kind)
    if type(kind) ~= "string" or kind == "" then return 0 end
    local side = S.LocalTeamSide()
    if side == nil then return 0 end
    if type(data) ~= "table" or type(data.mcfBWTeamEnch) ~= "table" then return 0 end
    local bucket = data.mcfBWTeamEnch[tostring(side)]
    if type(bucket) ~= "table" then return 0 end
    local level = tonumber(bucket[kind]) or 0
    if level < 0 then level = 0 end
    return math.floor(level)
end
-- 该商店（island）已购买的件数快照由会话层提供；nil = 不限购
-- 本边指定陷阱是否已布置激活（true = 已激活，限购不可再买）
local function LocalTrapSide()
    local trapsMod = type(Grid) == "table" and Grid.BedWarsTraps or nil
    if trapsMod ~= nil and type(trapsMod.SideOf) == "function" then
        return trapsMod.SideOf(S.LocalTeamId())
    end
    local teamId = S.LocalTeamId()
    if teamId == nil then return nil end
    return (math.floor(tonumber(teamId) or 0) % 2 == 1) and 1 or 2
end
function S.LocalTrapActive(kind)
    if type(kind) ~= "string" then return false end
    local side = LocalTrapSide()
    local trapsMod = type(Grid) == "table" and Grid.BedWarsTraps or nil
    if trapsMod and type(trapsMod.IsActive) == "function" then
        local ok, v = pcall(trapsMod.IsActive, side, kind)
        if ok then return v == true end
    end
    return false
end
-- 本边陷阱激活签名（供禁用表缓存失效判断）
function S.TrapStateStamp()
    local side = LocalTrapSide()
    if side == nil or type(data) ~= "table" or type(data.mcfBWTraps) ~= "table" then return "" end
    local b = data.mcfBWTraps[tostring(side)]
    if type(b) ~= "table" then return "" end
    local parts = {}
    for k, v in pairs(b) do
        if type(v) == "table" then parts[#parts + 1] = tostring(k) .. "=" .. tostring(v.untilFrame or v.armedFrame or 1) end
    end
    table.sort(parts)
    return table.concat(parts, ";")
end
function S.LocalStockUsed(skuId)
    local shop = S.Session()
    if type(shop) == "table" and type(shop.LocalStock) == "function" then
        local ok, used = MCF_Invoke(shop.LocalStock, skuId)
        if ok and type(used) == "number" then return used end
    end
    return nil
end
-- 剩余库存：nil = 不限购；0 = 已售完
function S.StockLeft(sku)
    if type(sku) ~= "table" then return nil end
-- 团队附魔增效按"队伍边"状态锁，不占本店库存（data.mcfBWTeamEnch 才是真源）
    if type(sku.teamEnchant) == "table" or type(sku.teamTrap) == "table" then return nil end
    local cap = tonumber(sku.stock)
    if cap == nil or cap < 1 then return nil end
    local used = 0
    local snapshot = S.LocalStockUsed(sku.id)
    if snapshot ~= nil then used = snapshot end
    return math.max(0, math.floor(cap) - math.floor(used))
end
-- 禁用外观判定（约定 5）：invalid / 售完 / 等级不足 -> true。注意"禁用"只是外观，
-- 点击仍然要给出拒绝提示（不静默）。
function S.IsDisabled(sku, level)
    if type(sku) ~= "table" then return false, nil end
    if sku.invalid == true then
-- 缺附魔拓展单独一个原因：点击提示要说清缺的是什么，不能笼统写"物品未注册"
        if sku.invalidReason == "enchant" then return true, "no_enchant" end
        return true, "invalid"
    end
-- 团队附魔增效：已买过的档（含更低档）永久灰掉；跳档购买也要灰掉并给出原因
    if type(sku.teamEnchant) == "table" then
        local kind = sku.teamEnchant.kind
        local want = math.floor(tonumber(sku.teamEnchant.level) or 0)
        local have = S.LocalTeamEnchant(kind)
        if want < 1 or want > 3 then return true, "invalid" end
        if have >= want then return true, "team_owned" end
        if want > have + 1 then return true, "team_locked" end
    end
    if type(sku.teamTrap) == "table" then
        if S.LocalTrapActive(sku.teamTrap.kind) then return true, "trap_active" end
    end
    local left = S.StockLeft(sku)
    if left ~= nil and left <= 0 then return true, "stock" end
    local price = tonumber(sku.price) or 1
    local current = tonumber(level) or S.LocalLevel()
    if current < price then return true, "level" end
    return false, nil
end
-- 31 / 36 的图标：绿色羊毛。解析顺序（约定 4）：
-- 物品图标表 -> MCF_ICON_GREEN_WOOL -> MCF_GRID_TEX
-- 核实结论：green_wool 是**已注册物品**（modules/items/config/config.lua 的 16 色羊毛
-- 循环，label 绿色羊毛，sprite = MCF_ICON_GREEN_WOOL），因此正常情况下第一条就命中。
function S.PagIcon()
    local sprites = UI.itemSprites or {}
    local sprite = sprites["green_wool"]
    if type(sprite) ~= "string" or sprite == "" then sprite = "MCF_ICON_GREEN_WOOL" end
-- ★ 最后一级兜底不用 MCF_GRID_TEX（8x8 纯白，会画成白色方块）：翻页键宁可退成
--   格子底图（灰底）也不要糊一块白。商店里"大量白色方块"的观感就是这么来的。
    if type(sprite) ~= "string" or sprite == "" then sprite = "MCFP_JEI_SLOT" end
    return sprite
end
-- 控件小工具 ----------------------------------------------------------------
-- 父控件名 Memo：名字集合固定（36 槽 × 2 + 几个固定控件），每次 regex 匹配
-- 纯属浪费 —— 商店开着时每帧 150~250 次 ShowCtl/SetPos/SetSprite/SetText 都要
-- 问一遍父控件，缓存后变成一次表读。
local parentMemo = {}
function S.ParentOf(name)
    -- 底板自己挂在根节点；其余子控件一律挂底板（约定 2）。
    -- 例外：数量角标 CNT_<pos> 挂在对应图标控件 ICON_<pos> 下 —— 与快捷栏的
    -- ANCHOR_TL 硬编码偏移，实测角标不渲染，改挂图标控件后走快捷栏已验证的
    -- 渲染路径。
    local cached = parentMemo[name]
    if cached ~= nil then return cached end
    local result
    if name == S.ROOT then
        result = ""
    else
        local pos = string.match(tostring(name), "^" .. S.CNT .. "(%d+)$")
        result = (pos ~= nil) and (S.ICON .. pos) or S.ROOT
    end
    parentMemo[name] = result
    return result
end
-- 存在性复核：AddSpriteControl / AddTextControl 返回 void，
-- MCF_Invoke 因此永远"成功"，贴图名校验只能靠 ControlExists。
function S.ExistsIn(parent, name)
    if type(ControlExists) ~= "function" then return true end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return true end
    return exists == true
end
-- 一次购买实际给到的数量（槽位角标 / 悬停提示"数量 xN"共用口径）：
-- armor_set 商品一次买全套 4 件（头/胸/腿/靴）-> 显示 4；
-- 普通商品就是 sku.count（箭 x16 -> 16）。返回 <=1 表示不显示角标。
function S.EffectiveCount(sku)
    if type(sku) ~= "table" then return 1 end
    if type(sku.armorSet) == "string" and sku.armorSet ~= "" then
        return 4
    end
    return math.max(1, math.floor(tonumber(sku.count) or 1))
end
function S.DelOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, parent, name)
        if ok and not exists then return end
    end
    MCF_Invoke(DeleteControl, parent, name)
end
-- 显隐缓存：商店开着时 Refresh 每帧对 36 槽 × 2（图标 + 角标）共 72 次
-- ShowControl —— 内容没变就不再下发（与 SetSpriteIf / SetTextIf 同一套思路）。
-- 缓存随 DeleteControls 一起清；ShowControl 失败不落缓存（下一帧重试）。
function S.ShowCtl(name, on)
    on = (on == true)
    local last = S.lastShown
    if last == nil then
        last = {}
        S.lastShown = last
    end
    if last[name] == on then return true end
    if type(ShowControl) ~= "function" then return false end
    local ok = MCF_Invoke(ShowControl, S.ParentOf(name), name, on) == true
    if ok then last[name] = on end
    return ok
end
function S.SetPos(name, x, y, z)
    if type(SetControlRelativePos) ~= "function" then return false end
    return MCF_Invoke(SetControlRelativePos, S.ParentOf(name), name,
        { x = x, y = y, z = z }) == true
end
function S.SetColourIn(parent, name, colour)
    if type(colour) ~= "table" then return false end
    return __MCF_SCOPE.SetColour(parent, name, colour) == true
end
-- 颜色缓存：翻页后每格都要重设染色，没变就不要每帧下发 36 次 SetControlColour。
function S.SetColourIf(parent, name, colour)
    if type(colour) ~= "table" then return false end
    local last = S.lastColour[name]
    if last ~= nil
        and last[1] == colour[1] and last[2] == colour[2]
        and last[3] == colour[3] and last[4] == colour[4] then
        return false
    end
    local ok = S.SetColourIn(parent, name, colour)
    if ok then
        S.lastColour[name] = { colour[1], colour[2], colour[3], colour[4] }
    end
    return ok
end
function S.SetSprite(name, sprite)
    if type(sprite) ~= "string" or sprite == "" then return false end
    if type(SetControlSpriteByParent) == "function" then
        local ok, ret = MCF_Invoke(SetControlSpriteByParent, S.ParentOf(name), name, sprite)
        if ok and ret ~= false then return true end
    end
    if type(SetControlSprite) == "function" then
        local ok, ret = MCF_Invoke(SetControlSprite, name, sprite)
        return ok == true and ret ~= false
    end
    return false
end
-- 值缓存：内容没变就不下发（SetControlText 会触发父节点布局重算，见 00_uikit.lua）
function S.SetSpriteIf(name, sprite)
    if type(sprite) ~= "string" or sprite == "" then return false end
    if S.lastSprite[name] == sprite then return false end
    local ok = S.SetSprite(name, sprite)
    if ok then S.lastSprite[name] = sprite end
    return ok
end
function S.SetText(name, text)
    if type(SetControlText) ~= "function" then return false end
    return MCF_Invoke(SetControlText, S.ParentOf(name), name, tostring(text or "")) == true
end
function S.SetTextIf(name, text)
    text = tostring(text or "")
    if S.lastText[name] == text then return false end
    local ok = S.SetText(name, text)
    if ok then S.lastText[name] = text end
    return ok
end
function S.MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, first, second = MCF_Invoke(GetMousePos)
    if ok then
        if type(first) == "table" then
            return tonumber(first.x), tonumber(first.y)
        end
        if type(first) == "number" then
            return tonumber(first), tonumber(second)
        end
    end
    return nil, nil
end
-- 提示框 ---------------------------------------------------------------------
function S.TipPrefix(m)
    m = m or S.PanelM()
    local prefix = m.tipPrefix
    if type(prefix) ~= "string" or prefix == "" then prefix = PFX .. "TIP_" end
    return prefix
end
-- 提示框 spec：复用 TipRender.Build（04_tooltip_render.lua 是唯一实现）
function S.TipSpec(rows, mx, my, hint, m)
    m = m or S.PanelM()
    return {
        root = S.TIP,                     -- 底板挂根节点，名字固定（约定 1）
        prefix = S.TipPrefix(m),          -- 子控件前缀（约定 7）
        maxLines = TIP_MAX_LINES,
        bgColour = { 8, 8, 10, 235 },
        borderColour = m.borderColour,
        padX = m.tipPadX,
        padY = m.tipPadY,
        lineHeight = m.tipLineH,
        minWidth = m.tipMinWidth,
        maxWidth = m.tipMaxWidth,
        z = m.zBase + 5,                  -- 底板 +5；文字由 TipRender 用 z+1（= +6）
        offsetX = 16,
        offsetY = 18,
        mx = mx,
        my = my,
        hint = hint,
        rows = rows or {},
    }
end
-- 按商店与背包的相对位置决定提示框翻向：
-- · 商店在背包**左侧**（默认）：提示框贴鼠标左侧展开，宁可压住商店自己，
-- 也不盖住右侧背包 —— 用户需要在购买时一直看见背包余量；
-- · 商店在背包右侧（左侧放不下的窄窗口兜底）：恢复向右展开。
-- 仍保留 cellRight 供 PlaceTipRect 在屏幕边缘二次判定。
function S.TipHint(mx, my, pos, m)
    m = m or S.PanelM()
    local hint = { forceRight = false }
    local p = tonumber(pos)
    if p == nil then return hint end
    local sx = S.SlotRect(p, m)
    if sx == nil then return hint end
    local invX = type(UI.settings) == "table" and tonumber(UI.settings.x) or nil
    if invX ~= nil and (m.x + m.width) <= invX then
        hint.forceRight = true
    else
        hint.forceRight = false
    end
    hint.cellRight = sx + m.cell
    return hint
end
-- 提示框行内容（§2.2.5 约定 7）：标题 / 数量 / 经验购买 N 级 / 等级不足红字 /
-- 剩余 N / 描述折行。无效商品直接给"未上架"红字。
function S.SkuTipRows(sku)
    if type(sku) ~= "table" then return nil end
    local m = S.PanelM()
    local style = m.textStyle
    local rows = {}
    rows[#rows + 1] = {
        text = tostring(sku.label or sku.id or ""),
        colour = WHITE,
        style = style,
    }
    local count = S.EffectiveCount(sku)
    if count > 1 then
        rows[#rows + 1] = {
            text = string.format(
                Lang("mcf_shop_count", "数量 x%d", "Amount x%d"), math.floor(count)),
            colour = TEXT_COLOUR,
            style = style,
        }
    end
    local price = math.max(1, math.floor(tonumber(sku.price) or 1))
    rows[#rows + 1] = {
        text = string.format(
            Lang("mcf_shop_price", "经验购买 %d 级", "Buy with %d Lv"), price),
        colour = TEXT_COLOUR,
        style = style,
    }
-- 团队附魔增效：显示本边当前档位 / 需要先买哪一档 / 已解锁
    if type(sku.teamEnchant) == "table" then
        local kind = sku.teamEnchant.kind
        local want = math.floor(tonumber(sku.teamEnchant.level) or 0)
        local have = S.LocalTeamEnchant(kind)
        local kindZh = (kind == "sharpness") and "锋利" or "保护"
        local kindEn = (kind == "sharpness") and "Sharpness" or "Protection"
        rows[#rows + 1] = {
            text = string.format(
                Lang("mcf_shop_team_ench_now",
                    "团队附魔：%s %s　（本边当前 %s）",
                    "Team enchant: %s %s (team has %s)"),
                kindZh, tostring(want), tostring(have)),
            colour = GREEN_COLOUR,
            style = style,
        }
        if have >= want then
            rows[#rows + 1] = {
                text = Lang("mcf_shop_team_ench_owned",
                    "本边已解锁该档（同一档只能买一次）",
                    "Already unlocked for your team"),
                colour = DIM_COLOUR,
                style = style,
            }
        elseif want > have + 1 then
            rows[#rows + 1] = {
                text = string.format(
                    Lang("mcf_shop_team_ench_locked",
                        "需先解锁 %s %d", "Unlock %s %d first"),
                    kindZh, have + 1),
                colour = RED_COLOUR,
                style = style,
            }
        end
    end
    if type(sku.teamTrap) == "table" then
        local active = S.LocalTrapActive(sku.teamTrap.kind)
        local text = nil
        local col = active and GREEN_COLOUR or DIM_COLOUR
        if active then
            local trapsMod = type(Grid) == "table" and Grid.BedWarsTraps or nil
            local left = 0
            if trapsMod ~= nil and type(trapsMod.CooldownLeft) == "function" then
                local okL, v = pcall(trapsMod.CooldownLeft, LocalTrapSide(), sku.teamTrap.kind)
                if okL and tonumber(v) ~= nil and v > 0 then left = tonumber(v) end
            end
            if left > 0 then
                local secs = math.max(1, math.ceil(left / 25))
                text = string.format(Lang("mcf_bw_trap_status_cooldown", "状态：已布防 · 冷却剩余 %d 秒", "Status: armed · cooldown %ds"), secs)
            else
                text = Lang("mcf_bw_trap_status_active", "状态：已永久布防（反复触发）", "Status: permanently armed (reusable)")
            end
        else
            text = Lang("mcf_bw_trap_status_idle", "状态：未布置（购买后永久布防在本队基地）", "Status: not armed (buy to arm permanently)")
        end
        rows[#rows + 1] = { text = text, colour = col, style = style }
    end
    if sku.invalid == true then
        local text = Lang("mcf_shop_invalid_item",
            "商品未上架（物品未注册）", "Item unavailable (not registered)")
        if sku.invalidReason == "enchant" then
            text = Lang("mcf_shop_need_enchant",
                "需要附魔拓展（_MCF_enchant）才能购买",
                "Requires the Enchantment add-on to buy")
        end
        rows[#rows + 1] = {
            text = text,
            colour = RED_COLOUR,
            style = style,
        }
    else
        local level = S.LocalLevel()
        if level < price then
            rows[#rows + 1] = {
                text = string.format(
                    Lang("mcf_shop_deny_level", "等级不足：需要 %d 级，当前 %d 级",
                        "Not enough levels: need %d, have %d"),
                    price, level),
                colour = RED_COLOUR,
                style = style,
            }
        end
        local left = S.StockLeft(sku)
        if left ~= nil then
            if left <= 0 then
                rows[#rows + 1] = {
                    text = string.format(
                        Lang("mcf_shop_deny_stock", "本店该商品已售完（上限 %d）",
                            "Sold out at this shop (limit %d)"),
                        math.floor(tonumber(sku.stock) or 0)),
                    colour = RED_COLOUR,
                    style = style,
                }
            else
                rows[#rows + 1] = {
                    text = string.format(
                        Lang("mcf_shop_stock_left", "剩余 %d", "%d left"), left),
                    colour = GREEN_COLOUR,
                    style = style,
                }
            end
        end
    end
    local desc = tostring(sku.desc or "")
    if desc ~= "" then
        -- 折行预算走共享算式（04_tooltip.lua 的 TipWrapWidth）：min(配置宽, 屏幕宽)，
        -- 与背包 / JEI 同一份，长简介不会宽过屏幕。
        local wrapPx = math.max(40, m.tipMaxWidth - 2 * m.tipPadX - 10)
        if type(__MCF_SCOPE.TipWrapWidth) == "function" then
            local okPx, sharedPx = MCF_Invoke(__MCF_SCOPE.TipWrapWidth)
            if okPx and tonumber(sharedPx) then wrapPx = tonumber(sharedPx) end
        end
        local lines = nil
        if type(__MCF_SCOPE.WrapText) == "function" then
            local ok, wrapped = MCF_Invoke(__MCF_SCOPE.WrapText, desc, style, wrapPx)
            if ok and type(wrapped) == "table" then lines = wrapped end
        end
        if type(lines) ~= "table" or #lines == 0 then lines = { desc } end
        for i = 1, #lines do
            rows[#rows + 1] = {
                text = tostring(lines[i]),
                colour = DIM_COLOUR,
                style = style,
            }
        end
    end
    return rows
end
-- 删除提示框（翻页 / 鼠标离开面板 / 关闭时必须调用）
function S.HideTip()
    local m = S.PanelM()
    local R = __MCF_SCOPE.TipRender
    if type(R) == "table" and type(R.Delete) == "function" then
        R.Delete({ root = S.TIP, prefix = S.TipPrefix(m), maxLines = TIP_MAX_LINES })
        -- 约定 7 的另一种拼法（prefix .. "TIP"）产生的残留也一并清掉
        local alternative = S.TipPrefix(m) .. "TIP"
        if alternative ~= S.TIP then
            R.Delete({ root = alternative, prefix = S.TipPrefix(m), maxLines = TIP_MAX_LINES })
        end
    end
    S.tipKey = nil
    S.tipW = nil
    S.tipH = nil
end
-- 状态行（T3 的 RequestBuy 预检结果也写到这里；面板侧只在点击禁用商品时写提示）
function S.SetStatus(text, colour, holdFrames)
    if type(text) ~= "string" or text == "" then
        S.status, S.statusColour, S.statusFrame = nil, nil, nil
        return false
    end
    S.status = text
    S.statusColour = (type(colour) == "table") and colour or nil
    S.statusFrame = S.frames or 0
    S.statusHold = tonumber(holdFrames) or 180
    if S.visible == true and type(S.Refresh) == "function" then S.Refresh() end
    return true
end
-- 镜头登记（R4.8）：key 固定 "bwshop"，Acquire / Release 自身幂等
function S.AcquireCamera()
    local state = (type(MCFPlayers) == "table") and MCFPlayers.UIState or nil
    if type(state) == "table" and type(state.Acquire) == "function" then
        MCF_Invoke(state.Acquire, "bwshop")
        return true
    end
    return false
end
function S.ReleaseCamera()
    local state = (type(MCFPlayers) == "table") and MCFPlayers.UIState or nil
    if type(state) == "table" and type(state.Release) == "function" then
        MCF_Invoke(state.Release, "bwshop")
        return true
    end
    return false
end
-- 背包联动：打开商店时把 E 键那个背包面板一起打开，关商店时一起关。
-- ★ invOpened 只在"商店会话期间打开过背包"时置位；从未与商店组合过的背包
-- （例如玩家单独按 E 打开后商店被 Reset 清掉）不受影响，避免顺手关掉它。
-- ★ 背包面板与商店同在 MCFModules.inventory_ui 作用域，这里直接取 UI。
function S.Inventory()
    if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table" then
        return MCFPlayers.UI
    end
    if type(UI) == "table" then return UI end
    return nil
end
function S.InventoryOpen()
    local inv = S.Inventory()
    if type(inv) ~= "table" then return false end
    if type(inv.IsOpen) == "function" then
        local ok, open = MCF_Invoke(inv.IsOpen)
        return ok and open == true
    end
    return inv.visible == true
end
function S.OpenInventory()
    local inv = S.Inventory()
    if type(inv) ~= "table" then return false end
    if S.InventoryOpen() then
        S.invOpened = true
        return true
    end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(got) == "table" then actor = got end
    end
    if actor == nil or type(inv.Show) ~= "function" then return false end
    local ok, shown = MCF_Invoke(inv.Show, actor, true)
    local ready = ok and shown == true
    if ready then
        S.invOpened = true
    else
        LogLine("inventory open failed pid=%s", tostring(S.pid))
    end
    return ready
end
function S.CloseInventory()
    if S.invOpened ~= true then return false end
    S.invOpened = nil
    local inv = S.Inventory()
    if type(inv) ~= "table" or type(inv.Close) ~= "function" then return false end
    if not S.InventoryOpen() then return false end
    MCF_Invoke(inv.Close)
    return true
end
-- 开合与生命周期 -------------------------------------------------------------
-- RETRY_GAP 对齐 08_jei.lua：构建失败 30 帧后重试，不每帧重建。
S.RETRY_GAP = 30
function S.CanBuild()
    return ((S.frames or 0) - (S.failFrame or -1e9)) >= S.RETRY_GAP
end
function S.ControlsAlive()
    if S.built ~= true then return false end
    return S.ExistsIn("", S.ROOT)
end
-- 只删控件（不碰页码 / 镜头），供 Build 重建与 Destroy 共用。
-- ★ 删除顺序是硬约束：先删底板下的子控件，再删底板，最后兜底清根节点上的同名
-- 孤儿。反过来（先删底板）会让子控件成孤儿、parent 一变就再也删不掉，
-- 下一次同名 Add 静默失败 —— 表现就是"重建之后面板还是老样子"。
function S.DeleteControls()
    S.HideTip()
    __MCF_SCOPE.RunScreen(function()
        -- 1) 底板下的正常子控件
        S.DelOne(S.ROOT, S.HL)
        S.DelOne(S.ROOT, S.TITLE)
        S.DelOne(S.ROOT, S.PAGE)
        S.DelOne(S.ROOT, S.PAGENAME)
        S.DelOne(S.ROOT, S.WALLET)
        S.DelOne(S.ROOT, S.STATUS)
        S.DelOne(S.ROOT, S.HINT)
        for i = 1, 4 do S.DelOne(S.ROOT, S.BD .. i) end
        for pos = 1, SLOT_COUNT do
            S.DelOne(S.ICON .. pos, S.CNT .. pos)
            S.DelOne(S.ROOT, S.ICON .. pos)
            S.DelOne(S.ROOT, S.SLOT .. pos)
        end
        -- 2) 底板本身最后删
        S.DelOne("", S.ROOT)
        S.DelOne("", S.HL)
        S.DelOne("", S.TITLE)
        S.DelOne("", S.PAGE)
        S.DelOne("", S.PAGENAME)
        S.DelOne("", S.WALLET)
        S.DelOne("", S.STATUS)
        S.DelOne("", S.HINT)
        for i = 1, 4 do S.DelOne("", S.BD .. i) end
        for pos = 1, SLOT_COUNT do
            S.DelOne("", S.CNT .. pos)
            S.DelOne("", S.ICON .. pos)
            S.DelOne("", S.SLOT .. pos)
        end
        return true
    end)
    S.built = false
    S.lastSprite = {}
    S.lastText = {}
    S.lastColour = {}
    S.lastShown = {}
    S.pageSkus = {}
    S.pageSkusPage, S.pageSkusRev = nil, nil
    S.pageDisabled = nil
    S.disLevel, S.disRev, S.disPage = nil, nil, nil
    -- 文本排版缓存（状态行 / 页名按像素宽裁剪的结果）随之失效
    S.statusKey, S.statusFit = nil, nil
    S.pageNameKey, S.pageNameFit, S.pageNameMaxPx = nil, nil, nil
end
function S.Destroy()
    S.DeleteControls()
    S.CloseInventory()
    S.visible = false
    S.hover = nil
    S.leftHeld = false
    S.rightHeld = false
    S.ReleaseCamera()
    return true
end
-- Open：只由会话层调用（C-SHOP-SESSION@1）。重复调用幂等（同一 pid 直接返回）。
-- ★ 性能（打开掉帧的根治）：关店只隐藏不删控件（见 S.Close），重开时控件还在、
-- 几何没变就整体复用 —— 省掉一帧内 ~120 个控件的 Delete+Add+复核。
-- 控件被引擎清掉 / 换人 / 摆位变化时照旧走完整重建（下面的老路径）。
function S.Open(pid, island)
    if pid == nil then return false end
    if type(pid) ~= "number" then pid = tonumber(pid) end
    if pid == nil then return false end
    if S.visible == true and S.pid == pid and S.ControlsAlive() then
        if island ~= nil then S.island = island end
        -- 背包被外部关掉（死亡 / 控件丢失）后又重开了商店：补开一次
        S.OpenInventory()
        return true
    end
    -- 复用路径：控件健在 + 摆位没变（PanelM 与建控件时同源）→ 直接点亮
    local mNow = S.PanelM()
    if S.built == true and S.ControlsAlive()
        and S.buildX == mNow.x and S.buildY == mNow.y then
        S.pid = pid
        if island ~= nil then S.island = island end
        S.visible = true
        S.failFrame = nil
        S.revision = S.CatalogRevision()
        S.hover = nil
        S.status, S.statusColour = nil, nil
        S.leftHeld, S.rightHeld = false, false
        if type(S.HideTip) == "function" then S.HideTip() end
        if type(S.ShowAll) == "function" then S.ShowAll(true) end
        S.AcquireCamera()
        S.OpenInventory()
        LogOnceKey("reuse:" .. tostring(pid), "reuse pid=%s island=%s build=%d",
            tostring(pid), tostring(island), S.buildCount or 0)
        return true
    end
    -- 换人 / 重开 / 控件丢失：先清干净（Destroy 释放镜头并关掉随商店打开的背包）
    if S.built == true or S.visible == true then S.Destroy() end
    S.pid = pid
    if island ~= nil then S.island = island end
    S.page = 1                 -- R2.6：打开默认第 1 页
    S.hover = nil
    S.status, S.statusColour = nil, nil
    S.leftHeld, S.rightHeld = false, false
    if not S.CanBuild() then return false end
    local built = false
    if type(S.Build) == "function" then built = (S.Build() == true) end
    if built ~= true then
        S.failFrame = S.frames or 0
        S.visible = false
        LogLine("open failed pid=%s (retry in %d frames)", tostring(pid), S.RETRY_GAP)
        return false
    end
    S.built = true
    S.visible = true
    S.failFrame = nil
    S.revision = S.CatalogRevision()
    if type(S.ShowAll) == "function" then S.ShowAll(true) end
    if type(S.Refresh) == "function" then S.Refresh() end
    S.AcquireCamera()
    -- 需求：商店与背包同时打开，购买时能直接看见 / 操作背包物品（R7.1）
    S.OpenInventory()
    LogLine("open pid=%s island=%s build=%d", tostring(pid), tostring(island), S.buildCount or 0)
    return true
end
-- Close：隐藏面板（保留控件）+ 释放镜头 + 清悬停/提示 + 页码归 1。
-- ★ 性能：不再 DeleteControls —— 重建一整套 ~120 控件正是"打开商店掉几帧"
-- 的主因。控件留在外部（隐藏状态，引擎不画），重开商店时 S.Open 走复用路径
-- 直接点亮。控件真被引擎清掉时，S.OnDraw 的 ControlsAlive 自检会重建兜底。
-- 完整销毁（换模式 / Reset）仍走 S.Destroy。
function S.Close(reason)
    if type(S.HideTip) == "function" then S.HideTip() end
    if S.built == true and type(S.ShowAll) == "function" then
        S.ShowAll(false)
    end
    S.CloseInventory()
    S.visible = false
    S.hover = nil
    S.leftHeld = false
    S.rightHeld = false
    S.ReleaseCamera()
    S.page = 1                 -- R2.6：关掉就回到第 1 页
    S.status, S.statusColour = nil, nil
    LogLine("close %s", tostring(reason or ""))
    return true
end
function S.IsVisible()
    return S.visible == true
end
function S.OwnerPid()
    return S.pid
end
-- 显示帧驱动：构建 / 刷新 / 悬停与提示 / 自动隐藏（控件被引擎清掉时重建）。
-- 返回 true 表示本帧面板处理过（会话层据此决定是否继续 OnDraw 链）。
function S.OnDraw()
    S.frames = (S.frames or 0) + 1
    if S.visible ~= true then return false end
    -- 状态行过期（默认约 3 秒），避免一条拒绝提示永久挂在面板上
    if S.status ~= nil and type(S.statusFrame) == "number"
        and (S.frames - S.statusFrame) > (S.statusHold or 180) then
        S.status, S.statusColour = nil, nil
    end
    -- 控件存活自检限频（每 20 帧）：引擎清控件只发生在切场景 / 换分辨率这类
    -- 低频事件上，没必要每帧 ControlExists。延迟最多 20 帧（<0.4s），期间面板
    -- 隐藏不渲染，观感无差。S.Open 复用路径上的检查是即时的，不受这里限频。
    if ((S.frames or 0) % 20) == 0 and not S.ControlsAlive() then
        if not S.CanBuild() then return true end
        -- 被引擎清掉（切场景 / 换分辨率 / 界面重载）：重建一次，失败就等下一轮
        if type(S.Build) ~= "function" or S.Build() ~= true then
            S.failFrame = S.frames
            S.visible = false
            return true
        end
        S.built = true
        S.visible = true
        S.failFrame = nil
        S.revision = S.CatalogRevision()
        if type(S.ShowAll) == "function" then S.ShowAll(true) end
        S.AcquireCamera()
    end
    -- 目录被重建（调试路径）：R3.5 夹取页码，然后按当前页重铺
    local revision = S.CatalogRevision()
    if revision ~= S.revision then
        S.revision = revision
        local count = S.PageCount()
        local page = math.floor(tonumber(S.page) or 1)
        if page < 1 then page = 1 end
        if page > count then page = count end
        S.page = page
        S.hover = nil
        if type(S.HideTip) == "function" then S.HideTip() end
    end
    -- 摆位变化（背包 anchorJEI 校正 / 换分辨率 / 开关 JEI）：控件按打开时的
    -- 绝对坐标建的，必须重建一次才能让"看得见"与"点得到"重新同源。
    local m = S.PanelM()
    if S.buildX ~= m.x or S.buildY ~= m.y then
        if not S.CanBuild() then return true end
        if type(S.Build) ~= "function" or S.Build() ~= true then
            S.failFrame = S.frames
            S.visible = false
            return true
        end
        S.built = true
        S.failFrame = nil
        S.revision = S.CatalogRevision()
        if type(S.ShowAll) == "function" then S.ShowAll(true) end
        S.AcquireCamera()
        LogLine("relayout x=%d y=%d", m.x, m.y)
    end
    if type(S.Refresh) == "function" then S.Refresh() end
    if type(S.UpdateHover) == "function" then S.UpdateHover() end
    return true
end
function S.Reset()
    S.Destroy()
    logSeen = {}
    S.page = 1
    S.pid = nil
    S.island = nil
    S.revision = nil
    S.frames = 0
    S.failFrame = nil
    S.buildCount = 0
    S.screenCache, S.screenFrame = nil, nil
    return true
end
-- 分页 ----------------------------------------------------------------------
function S.Page()
    return math.floor(tonumber(S.page) or 1), S.PageCount()
end
-- SetPage：越界自动环绕（R3.2）；同页返回 false。
-- 只改本机页码 + 重铺 + 清 hover + 删提示框，**不**改 data / 不动等级显示（R3.3）。
function S.SetPage(index)
    local count = S.PageCount()
    local page = tonumber(index)
    if page == nil or page ~= page then return false end
    page = math.floor(page)
    page = ((page - 1) % count) + 1
    if page == (S.page or 1) then return false end
    S.page = page
    S.hover = nil
    if type(S.HideTip) == "function" then S.HideTip() end
    if S.visible == true and type(S.Refresh) == "function" then S.Refresh() end
    if S.visible == true and type(S.UpdateHover) == "function" then S.UpdateHover() end
    return true
end
function S.NextPage()
    return S.SetPage((S.page or 1) + 1)
end
function S.PrevPage()
    return S.SetPage((S.page or 1) - 1)
end
-- 购买：面板不直接发同步事件，一律转调会话层（C-SHOP-SESSION@1 的 RequestBuy）。
-- 禁用商品也照样调用（权威判定在 RequestBuy / MCF_BW_Buy），但先写一条本地拒绝
-- 提示，保证点击不会"看起来什么都没发生"（约定 5）。
function S.Buy(skuId)
    if type(skuId) ~= "string" or skuId == "" then return false end
    -- 先查当前页缓存（invalid 商品在目录 Sku() 里查不到，但点击仍要给出提示），
    -- 再退回目录的全局索引。
    local sku = S.PageSkuById(skuId) or S.Sku(skuId)
    if type(sku) == "table" then
        local disabled, reason = S.IsDisabled(sku)
        if disabled then
            if reason == "invalid" then
                S.SetStatus(Lang("mcf_shop_invalid_item",
                    "商品未上架（物品未注册）", "Item unavailable (not registered)"), RED_COLOUR)
            elseif reason == "no_enchant" then
                S.SetStatus(Lang("mcf_shop_need_enchant",
                    "需要附魔拓展（_MCF_enchant）才能购买",
                    "Requires the Enchantment add-on to buy"), RED_COLOUR)
            elseif reason == "stock" then
                S.SetStatus(string.format(
                    Lang("mcf_shop_deny_stock", "本店该商品已售完（上限 %d）",
                        "Sold out at this shop (limit %d)"),
                    math.floor(tonumber(sku.stock) or 0)), RED_COLOUR)
            elseif reason == "trap_active" then
                S.SetStatus(Lang("mcf_shop_deny_trap_active",
                    "该陷阱已在本队基地永久布防，无需重复购买",
                    "This trap is already permanently armed at your base"), RED_COLOUR)
            elseif reason == "level" then
                S.SetStatus(string.format(
                    Lang("mcf_shop_deny_level", "等级不足：需要 %d 级，当前 %d 级",
                        "Not enough levels: need %d, have %d"),
                    math.max(1, math.floor(tonumber(sku.price) or 1)), S.LocalLevel()), RED_COLOUR)
            end
        end
    end
    local shop = S.Session()
    if type(shop) == "table" and type(shop.RequestBuy) == "function" then
        -- 购买会动库存 / 等级：逐槽禁用表立刻作废（Refresh 下一帧重算）
        S.pageDisabled = nil
        S.disLevel, S.disRev, S.disPage = nil, nil, nil
        MCF_Invoke(shop.RequestBuy, skuId)
        return true
    end
    return false
end
-- 关闭手势：必须转调会话层（禁止面板自己清 data）
function S.RequestClose()
    local shop = S.Session()
    if type(shop) == "table" and type(shop.RequestClose) == "function" then
        MCF_Invoke(shop.RequestClose)
        return true
    end
    return false
end
-- 调试 / 验证辅助（T7 读日志与调用计数）
function S.Stats()
    return {
        builds = S.buildCount or 0,
        page = S.page or 1,
        pages = S.PageCount(),
        visible = S.visible == true,
        pid = S.pid,
    }
end
-- 初始状态 ------------------------------------------------------------------
S.visible = false
S.built = false
S.pid = nil
S.island = nil
S.page = 1
S.frames = 0
S.failFrame = nil
S.buildCount = 0
S.hover = nil
S.leftHeld = false
S.rightHeld = false
S.status = nil
S.statusColour = nil
S.statusFrame = nil
S.statusHold = 180
S.revision = nil
S.tipKey = nil
S.tipW = nil
S.tipH = nil
S.lastSprite = {}
S.lastText = {}
S.lastColour = {}
S.pageSkus = {}
-- 文本排版缓存（见 09_bw_shop_view.lua 的 FitText）
S.statusKey = nil
S.statusFit = nil
S.pageNameKey = nil
S.pageNameFit = nil
S.pageNameMaxPx = nil
S.panelSrc = nil
S.panelCache = nil
-- 建控件时用的绝对坐标（OnDraw 的"背包搬家 → 重建"判据）与背包联动标记
S.buildX = nil
S.buildY = nil
S.invOpened = nil
S.screenCache = nil
S.screenFrame = nil
S.SLOT_COUNT = SLOT_COUNT
S.ITEM_SLOT_COUNT = ITEM_SLOT_COUNT
-- 交接给 09_bw_shop_view.lua / 09_bw_shop_input.lua（dofile 返回值不可靠，走全局）
MCF_BWSHOP_ENV = {
    S = S,
    UI = UI,
    __MCF_SCOPE = __MCF_SCOPE,
    PFX = PFX,
    ANCHOR_TL = ANCHOR_TL,
    ANCHOR_BR = ANCHOR_BR,
    TIP_MAX_LINES = TIP_MAX_LINES,
    WHITE = WHITE,
    TEXT_COLOUR = TEXT_COLOUR,
    DIM_COLOUR = DIM_COLOUR,
    COUNT_COLOUR = COUNT_COLOUR,
    RED_COLOUR = RED_COLOUR,
}
LogLine("panel module loaded")