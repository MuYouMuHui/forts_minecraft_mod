-- scripts/mobs/villager_trade_ui.lua —— 自然村民交易面板（JEI 配方样式 + 容器式模态）
-- 显示条件：共同 data.mcfVillagerOpen[本机 pid] 指向一只存在的村民。
-- 每条交易 = 一张卡片：成本格 -> 箭头 -> 成品格，右侧三行文字（成品 / 库存 / 拒绝原因）。
-- 打开方式与容器界面一致：锁镜头、同时打开背包、右键或 E 关闭。
-- 点击只发跨端请求（RequestBuy / RequestClose），本文件不写共同 data。
MCFVillagers = MCFVillagers or {}
local V = MCFVillagers
local PFX = "MCFP_VTRADE_"
local ROOT = PFX .. "ROOT"          -- 底板（挂在根节点）
local BD = PFX .. "BD_"             -- 1px 描边 + 1..4
local COSTSLOT = PFX .. "COSTSLOT_" -- 成本格底 + 序号
local COSTICON = PFX .. "COSTICON_" -- 成本图标 + 序号（数量角标挂它下面）
local COSTNUM = PFX .. "COSTNUM_"   -- 成本数量 + 序号
local ARROW = PFX .. "ARROW_"       -- 箭头 + 序号
local GIVESLOT = PFX .. "GIVESLOT_" -- 成品格底 + 序号
local GIVEICON = PFX .. "GIVEICON_" -- 成品图标 + 序号
local GIVENUM = PFX .. "GIVENUM_"   -- 成品数量 + 序号
local NAME = PFX .. "NAME_"         -- 成品名 + 序号
local STOCK = PFX .. "STOCK_"       -- 库存 / 补货 + 序号
local NEED = PFX .. "NEED_"         -- 拒绝原因 + 序号
local TITLE = PFX .. "TITLE"        -- 标题（职业名 · 交易）
local CLOSE = PFX .. "CLOSE"        -- 右上角关闭按钮
local STATUS = PFX .. "STATUS"      -- 状态行
local PAGE = PFX .. "PAGE"          -- 页码
local HINT = PFX .. "HINT"          -- 操作提示
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
local RETRY_GAP = 30     -- 建控件失败后的重试间隔（显示帧）
local CLOSE_WAIT = 90    -- 关闭请求发出后等待共同 data 清位的上限（显示帧）
local METRICS_TTL = 30   -- 面板几何缓存帧数（换分辨率最迟半秒内跟上）
-- 本机界面状态：一律不进 data
V.ui = V.ui or {}
local ui = V.ui
ui.built = false        -- 控件树是否已建
ui.mobId = nil          -- 当前面板对应的村民 id
ui.page = 1             -- 当前页（1 起）
ui.pageCount = 1        -- 总页数
ui.rows = 0             -- 已建卡片数（固定 = 每页卡片数）
ui.visibleRows = 0      -- 当前页实际有内容的卡片数
ui.leftHeld = false     -- 左键按下沿标记
ui.rightHeld = false    -- 右键按下沿标记
ui.closeSent = false    -- 关闭请求已发（等待 data 清位）
ui.closeFrame = nil     -- 关闭请求发出的显示帧
ui.status = nil         -- 状态行文本
ui.statusFrame = nil    -- 状态行写入时的显示帧
ui.statusColour = nil   -- 状态行颜色
ui.lastSprite = {}      -- 精灵缓存（只在变化时下发）
ui.lastText = {}        -- 文本缓存
ui.lastColour = {}      -- 染色缓存
ui.lastShown = {}       -- 显隐缓存
local clampMeasured = {} -- 已实测收敛过的文本（控件名 -> 收敛后的文本）
ui.invOpened = false    -- 背包是否由本面板打开（关闭时只关自己打开的那次）
ui.invWaited = nil      -- 本次打开已经等过背包摆位
ui.invWaitFrame = nil   -- 开始等背包摆位的显示帧
ui.m = nil              -- 面板几何缓存
ui.mSrc = nil           -- 几何缓存对应的配置表引用
ui.mFrame = nil         -- 几何缓存的显示帧
ui.buildX, ui.buildY = nil, nil -- 建控件时的绝对坐标（摆位变化时重建）
ui.buildFailFrame = nil -- 建控件失败的帧（限频重试）
local drawFrame = 0     -- 面板显示帧号（限频刷新 / 超时兜底）
-- 引擎调用一律包一层：保留多返回值并暴露真实错误
local function Invoke(fn, ...)
    if type(fn) ~= "function" then return false, nil end
    if type(MCF_Invoke) == "function" then return MCF_Invoke(fn, ...) end
    local ok, res = pcall(fn, ...)
    if ok then return true, res end
    return false, res
end
local function Num(value, fallback)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    return n
end
local function Cfg()
    if type(MCFVillagerConfig) ~= "table" then return {} end
    return MCFVillagerConfig
end
local function PanelCfg()
    local p = Cfg().Panel
    if type(p) ~= "table" then return {} end
    return p
end
local function LogLine(text)
    if type(Log) ~= "function" then return end
    Invoke(Log, "[MCF.VTrade] " .. tostring(text))
end
-- 日志限频：同一 key 首次 + 每 25 次留一行（购买连点会刷屏）
local logSeen = {}
local function LogOnce(key, text)
    local k = tostring(key or "")
    local n = (logSeen[k] or 0) + 1
    logSeen[k] = n
    if n == 1 or (n % 25) == 0 then
        LogLine(text .. ((n > 1) and (" x" .. tostring(n)) or ""))
    end
end
-- 当前语言是不是中文（缺省语言表时按英文处理）
local function IsChinese()
    if type(MCF_Language) ~= "table" or type(MCF_Language.current) ~= "string" then return false end
    return string.find(string.lower(MCF_Language.current), "chin", 1, true) ~= nil
end
local function IsRussian()
    if type(MCF_Language) ~= "table" or type(MCF_Language.current) ~= "string" then return false end
    return string.find(string.lower(MCF_Language.current), "russ", 1, true) ~= nil
end
-- 职业名：按当前语言取 name_zh / name_ru / name_en，
-- 缺该语言的字段时依次退到英文、内部 id（俄语曾经直接显示英文职业名）
local function ProfessionName(prof, fallback)
    if type(prof) ~= "table" then return tostring(fallback or "") end
    local order
    if IsChinese() then
        order = { prof.name_zh, prof.name_en }
    elseif IsRussian() then
        order = { prof.name_ru, prof.name_en }
    else
        order = { prof.name_en, prof.name_zh }
    end
    local i
    for i = 1, #order do
        local name = order[i]
        if type(name) == "string" and name ~= "" then return name end
    end
    return tostring(prof.id or fallback or "")
end
-- 语言取词：语言表优先，缺 key 按当前语言二选一
local function Lang(key, zh, en)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local ok, text = Invoke(MCF_Language.GetOr, key, nil)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    if IsChinese() then return zh end
    return en
end
-- 颜色：配置写 {R,G,B,A} 数组，下发给引擎时转成 Colour 对象
local function ColourOf(value)
    if type(value) ~= "table" or type(Colour) ~= "function" then return nil end
    local ok, col = pcall(Colour, Num(value[1], 255), Num(value[2], 255),
        Num(value[3], 255), Num(value[4], 255))
    if ok and col ~= nil then return col end
    return nil
end
-- 玩家记录：优先走玩家模块的 RawRecord（本机预测副本 + 共同记录，与起床战争商店同一口径）。
-- 直接读 data.mcfPlayers.byId 只能看到共同权威快照：刚捡到的物品还在本机预测里，
-- 会表现成"明明有 8 个绿宝石却显示 0/1"。
local function PlayerRecord(pid)
    if pid == nil then return nil end
    if type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local ok, rec = Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(rec) == "table" then return rec end
    end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    return byId[pid] or byId[tostring(pid)] or byId[tonumber(pid)]
end
-- 背包槽区间：与起床战争结算同一口径（快捷栏 + 主背包），查不到按 1..9 / 10..36
local function SlotRanges()
    local first, last, mainFirst, mainLast = 1, 9, 10, 36
    if type(MCFPlayers) == "table" then
        if type(MCFPlayers.HotbarRange) == "function" then
            local ok, a, b = Invoke(MCFPlayers.HotbarRange)
            if ok and Num(a, nil) ~= nil and Num(b, nil) ~= nil then
                first, last = math.floor(Num(a, 1)), math.floor(Num(b, 9))
            end
        end
        if type(MCFPlayers.MainRange) == "function" then
            local ok, a, b = Invoke(MCFPlayers.MainRange)
            if ok and Num(a, nil) ~= nil and Num(b, nil) ~= nil then
                mainFirst, mainLast = math.floor(Num(a, 10)), math.floor(Num(b, 36))
            end
        end
    end
    return first, last, mainFirst, mainLast
end
-- 背包里某物品的总数（只读共同 data，不跨模组）
local function CountHeld(rec, item)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    item = tostring(item or "")
    local first, last, mainFirst, mainLast = SlotRanges()
    local total = 0
    for i = first, last do
        local entry = rec.slots[i]
        if type(entry) == "table" and entry.item == item then
            total = total + math.max(0, math.floor(Num(entry.count, 0)))
        end
    end
    for i = mainFirst, mainLast do
        local entry = rec.slots[i]
        if type(entry) == "table" and entry.item == item then
            total = total + math.max(0, math.floor(Num(entry.count, 0)))
        end
    end
    return total
end
-- 计算扣除本次材料后可收货的容量，不改预览背包。
local function FreeCapacity(rec, item, cost, price)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    local maxStack = MCFPlayers.MaxStackOf(item)
    local free, remaining = 0, price
    for i = 1, MCFPlayers.SLOT_COUNT do
        local entry = rec.slots[i]
        if type(entry) == "table" then
            local cur = math.max(0, math.floor(Num(entry.count, 0)))
            if entry.item == cost and remaining > 0 then
                local take = math.min(cur, remaining)
                cur, remaining = cur - take, remaining - take
            end
            if cur == 0 then free = free + maxStack
            elseif entry.item == item then free = free + math.max(0, maxStack - cur) end
        else
            free = free + maxStack
        end
    end
    return free
end
-- 玩家模块（背包 / 物品表）上下文：装载期还不存在，只能在运行期取
local function Scope()
    if type(MCFModules) ~= "table" then return nil end
    local scope = MCFModules.inventory_ui
    if type(scope) ~= "table" then return nil end
    return scope
end
local function StylePx(style)
    local scope = Scope()
    if scope ~= nil and type(scope.StylePx) == "function" then
        local ok, size = Invoke(scope.StylePx, style)
        if ok and type(size) == "number" then return size end
    end
    return 12
end
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local ELLIPSIS = "…"
-- 文本像素宽：与玩家 UI 的折行同一口径，名字截断才和背包里看到的一致
local function TextPx(text, style)
    text = tostring(text or "")
    if text == "" then return 0 end
    local scope = Scope()
    if scope ~= nil and type(scope.TextPx) == "function" then
        local ok, width = Invoke(scope.TextPx, text, StylePx(style))
        if ok and type(width) == "number" then return width end
    end
    local size = StylePx(style)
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
-- 按像素宽截尾（保留头部，放不下补 …）
local function FitText(text, style, maxPx)
    text = tostring(text or "")
    local limit = Num(maxPx, nil)
    if limit == nil or limit <= 0 or limit <= TextPx(ELLIPSIS, style) then return text end
    if TextPx(text, style) <= limit then return text end
    local budget = limit - TextPx(ELLIPSIS, style)
    local out, used = {}, 0
    for ch in string.gmatch(text, UTF8_CHAR) do
        local w = TextPx(ch, style)
        if used + w > budget then break end
        out[#out + 1] = ch
        used = used + w
    end
    return table.concat(out) .. ELLIPSIS
end
-- 物品图标：玩家 UI 的图标表优先，其次问物品系统，最后退回格子底图
local function ItemIcon(item)
    item = tostring(item or "")
    local scope = Scope()
    if scope ~= nil and type(scope.UI) == "table"
        and type(scope.UI.itemSprites) == "table" then
        local sprite = scope.UI.itemSprites[item]
        if type(sprite) == "string" and sprite ~= "" then return sprite end
    end
    if type(mcf_items_list) == "function" then
        local ok, list = Invoke(mcf_items_list)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local it = list[i]
                if type(it) == "table" and it.item == item then
                    local sprite = it.blockIcon or it.sprite
                    if type(sprite) == "string" and sprite ~= "" then return sprite end
                end
            end
        end
    end
    return "MCFP_JEI_SLOT"
end
-- 物品显示名：物品系统优先，查不到直接显示内部名
-- "nil" 是旧存档里 item 字段缺失被 tostring 出来的产物，不是真物品：按空名处理
local function ItemLabel(item)
    item = tostring(item or "")
    if item == "" or item == "nil" or item == "null" then return "" end
    local scope = Scope()
    if scope ~= nil and type(scope.UI) == "table"
        and type(scope.UI.itemLabels) == "table" then
        local label = scope.UI.itemLabels[item]
        if type(label) == "string" and label ~= "" then return label end
    end
    return item
end
-- 控件坐标系是全局状态：建 / 刷 / 删控件前切到屏幕空间，做完还原
local function WithScreen(fn)
    if type(fn) ~= "function" then return false end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then Invoke(SetControlFrame, 0) end
    local ok, ret = Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        Invoke(SetControlFrame, previous)
    end
    return ok and ret
end
-- 屏幕尺寸：优先框架探针，拿不到按 1920x1080 兜底
local function ScreenSize()
    if type(MCF_ScreenSize) == "function" then
        local ok, w, h = Invoke(MCF_ScreenSize)
        local width, height = Num(w, nil), Num(h, nil)
        if ok and width ~= nil and width > 320 then
            return math.floor(width), math.floor(height or 1080)
        end
    end
    return 1920, 1080
end
-- 背包面板的当前矩形（背包也开着时用来避免两块面板叠在一起）
local function InventoryRect()
    local scope = Scope()
    if scope == nil or type(scope.UI) ~= "table" then return nil end
    local s = scope.UI.settings
    if type(s) ~= "table" then return nil end
    -- 背包没开时它的坐标仍留在配置里，不能当占位用
    if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table"
        and type(MCFPlayers.UI.IsOpen) == "function" then
        local ok, open = Invoke(MCFPlayers.UI.IsOpen)
        if not ok or open ~= true then return nil end
    end
    local x, w = Num(s.x, nil), Num(s.width, nil)
    if x == nil or w == nil or w <= 0 then return nil end
    return x, w
end
-- 页面文字块宽度：与语言无关。面板宽度必须钉死（换语言不换布局），
-- 长文案靠语言表写短 + 建完后按实测宽度截断（ClampCards）收进这一列。
local function TextWidthFor(src)
    return math.max(40, math.floor(Num(src.textWidth, 150)))
end
-- 面板几何：配置 + 屏幕夹取 + 贴屏幕左侧。按显示帧缓存，避免每帧十几次查询。
-- 行数固定 = 每页卡片数：面板尺寸不随交易条数跳，翻页时整块不抖。
local function Metrics()
    local src = PanelCfg()
    -- 缓存键要带当前语言：textWidth 按语言取值，切语言后宽度会变，得重算
    local lang = tostring(type(MCF_Language) == "table" and MCF_Language.current or "")
    if ui.m ~= nil and ui.mSrc == src and ui.mLang == lang
        and (drawFrame - Num(ui.mFrame, -1e9)) < METRICS_TTL then
        return ui.m
    end
    local pad = math.max(0, math.floor(Num(src.padding, 12)))
    local cell = math.max(16, math.floor(Num(src.cell, 48)))
    local icon = math.max(8, math.min(cell, math.floor(Num(src.icon, 40))))
    local arrowW = math.max(8, math.floor(Num(src.arrowWidth, 40)))
    local arrowH = math.max(6, math.floor(Num(src.arrowWidth, 40) * 0.9))
    local arrowGap = math.max(0, math.floor(Num(src.arrowGap, 6)))
    local textGap = math.max(0, math.floor(Num(src.textGap, 8)))
    local textW = TextWidthFor(src)
    local cardGap = math.max(0, math.floor(Num(src.cardGap, 8)))
    local pageSize = math.max(1, math.floor(Num(src.pageSize, 6)))
    local titleH = math.max(0, math.floor(Num(src.titleHeight, 34)))
    local footerH = math.max(0, math.floor(Num(src.footerHeight, 44)))
    local sw, sh = ScreenSize()
    local edge = math.max(0, math.floor(Num(src.margin, 16)))
    pageSize = math.max(1, math.min(pageSize,
        math.floor((sh - 2 * (edge + pad) - titleH - footerH + cardGap) / (cell + cardGap))))
    textW = math.max(36, math.min(textW, sw - 2 * (edge + pad + cell + arrowGap) - arrowW - textGap))
    local m = {
        pad = pad, cell = cell, icon = icon,
        arrowW = arrowW, arrowH = arrowH, arrowGap = arrowGap,
        textGap = textGap, textW = textW, cardGap = cardGap,
        pageSize = pageSize, titleH = titleH, footerH = footerH,
        -- 三处行高分开配：标题条 / 卡片内三行 / 页脚两行互不挤
        titleLineH = math.max(10, math.floor(Num(src.titleLineHeight, 20))),
        lineH = math.max(10, math.floor(Num(src.textLineHeight, 18))),
        footerLineH = math.max(10, math.floor(Num(src.footerLineHeight, 18))),
        zBase = math.floor(Num(src.zBase, 14)),
        slotSprite = src.slotSprite,
        slotTint = src.slotTint,
        arrowSprite = src.arrowSprite,
        arrowOutSprite = src.arrowOutSprite,
        bgColour = src.bgColour,
        borderColour = src.borderColour,
        textColour = src.textColour,
        dimColour = src.dimColour,
        okColour = src.okColour,
        errColour = src.errColour,
        iconColour = src.iconColour or { 255, 255, 255, 255 },
        iconDimColour = src.iconDimColour or { 96, 96, 104, 255 },
    }
    m.cardW = cell + arrowGap * 2 + arrowW + cell + textGap + textW
    m.width = pad * 2 + m.cardW
    m.rows = pageSize
    m.height = pad * 2 + titleH + m.rows * cell + (m.rows - 1) * cardGap + footerH
    local side = tostring(src.side or "left")
    -- 贴屏幕边缘：默认左侧（背包在右边时不打架），side = "right" 可切到右侧
    local leftX = edge
    local rightX = sw - edge - m.width
    local x = (side == "right") and rightX or leftX
    -- 背包也开在默认侧时镜像到另一边：面板本来就是"打开容器"式的附属窗，
    -- 让玩家同时看得见背包余量比死守某一侧重要。
    local invX, invW = InventoryRect()
    if invX ~= nil and invW ~= nil and invW > 0 then
        local invRight = invX + invW
        local clash = not (x + m.width <= invX or x >= invRight)
        if clash then
            local otherX = (x == leftX) and rightX or leftX
            if not (otherX + m.width <= invX or otherX >= invRight) then
                otherX = (invRight + m.width <= rightX) and invRight or leftX
            end
            x = otherX
        end
    end
    local y = math.floor(Num(src.y, 90))
    if x + m.width > sw - edge then x = sw - edge - m.width end
    if x < edge then x = edge end
    if y + m.height > sh - edge then y = sh - edge - m.height end
    if y < edge then y = edge end
    m.x, m.y = x, y
    ui.m, ui.mSrc, ui.mFrame = m, src, drawFrame
    ui.mLang = lang
    return m
end
-- 单张卡片的局部矩形（相对底板左上角）
local function CardRect(index, m)
    m = m or Metrics()
    local idx = math.floor(Num(index, 0))
    if idx < 1 then return nil end
    return m.pad, m.pad + m.titleH + (idx - 1) * (m.cell + m.cardGap), m.cardW, m.cell
end
-- 鼠标命中的卡片序号：面板外 / 卡片间距内 / 空行都算没命中
local function HitCard(mx, my, m)
    m = m or Metrics()
    if mx == nil or my == nil then return nil end
    if mx < m.x or mx >= m.x + m.width or my < m.y or my >= m.y + m.height then return nil end
    local ly = my - m.y - m.pad - m.titleH
    if ly < 0 then return nil end
    local step = m.cell + m.cardGap
    local idx = math.floor(ly / step) + 1
    if idx < 1 or idx > (ui.visibleRows or 0) then return nil end
    if (ly - (idx - 1) * step) >= m.cell then return nil end
    return idx
end
-- 标题条右上关闭区（容器界面的 X 位置）
local function HitClose(mx, my, m)
    m = m or Metrics()
    if mx == nil or my == nil then return false end
    local lx, ly = mx - m.x, my - m.y
    local x, y, side = MCF_PanelCloseRect(m.width, math.min(2, m.titleH / 14))
    return lx >= x and lx < x + side and ly >= y and ly < y + side
end
local function HitPanel(mx, my, m)
    m = m or Metrics()
    if mx == nil or my == nil then return false end
    return mx >= m.x and mx < m.x + m.width and my >= m.y and my < m.y + m.height
end
-- 本机鼠标坐标（屏幕像素）
local function MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, first, second = Invoke(GetMousePos)
    if not ok then return nil, nil end
    if type(first) == "table" then return tonumber(first.x), tonumber(first.y) end
    if type(first) == "number" then return tonumber(first), tonumber(second) end
    return nil, nil
end
-- 控件父节点：数量角标挂图标下（与快捷栏同款渲染路径），其余挂底板
local function ParentOf(name)
    local key = tostring(name)
    local cost = string.match(key, "^" .. COSTNUM .. "(%d+)$")
    if cost ~= nil then return COSTICON .. cost end
    local give = string.match(key, "^" .. GIVENUM .. "(%d+)$")
    if give ~= nil then return GIVEICON .. give end
    return ROOT
end
local function ExistsIn(parent, name)
    if type(ControlExists) ~= "function" then return true end
    local ok, exists = Invoke(ControlExists, parent, name)
    if not ok then return true end
    return exists == true
end
local function DelOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, exists = Invoke(ControlExists, parent, name)
        if ok and not exists then return end
    end
    Invoke(DeleteControl, parent, name)
end
-- 建贴图控件：按候选精灵逐个复核（贴图名写错不会报错，只是建不出控件）
local function AddSprite(parent, name, candidates, x, y, w, h, z)
    if type(AddSpriteControl) ~= "function" then return false end
    for i = 1, #candidates do
        local sprite = candidates[i]
        if type(sprite) == "string" and sprite ~= "" then
            DelOne(parent, name)
            Invoke(AddSpriteControl, parent, name, sprite, ANCHOR_TL,
                { x = w, y = h, z = z }, { x = x, y = y, z = z }, false)
            if ExistsIn(parent, name) then return true end
        end
    end
    return false
end
local function AddText(parent, name, text, x, y, z, style, anchor)
    if type(AddTextControl) ~= "function" then return false end
    DelOne(parent, name)
    Invoke(AddTextControl, parent, name, tostring(text or ""), anchor or ANCHOR_TL,
        { x = x, y = y, z = z }, false, style or "Normal")
    return ExistsIn(parent, name)
end
local function ShowCtl(name, on)
    on = (on == true)
    if ui.lastShown[name] == on then return true end
    if type(ShowControl) ~= "function" then return false end
    local ok = Invoke(ShowControl, ParentOf(name), name, on)
    if ok == true then ui.lastShown[name] = on end
    return ok == true
end
local function SetSprite(name, sprite, force)
    if type(sprite) ~= "string" or sprite == "" then return end
    if force ~= true and ui.lastSprite[name] == sprite then return end
    local done = false
    if type(SetControlSpriteByParent) == "function" then
        done = Invoke(SetControlSpriteByParent, ParentOf(name), name, sprite) == true
    end
    if not done and type(SetControlSprite) == "function" then
        done = Invoke(SetControlSprite, name, sprite) == true
    end
    if done then ui.lastSprite[name] = sprite end
end
local function SetText(name, text, force)
    text = tostring(text or "")
    if force ~= true and ui.lastText[name] == text then return end
    if type(SetControlText) ~= "function" then return end
    local ok = Invoke(SetControlText, ParentOf(name), name, text)
    if ok == true then ui.lastText[name] = text end
end
local function SetColor(parent, name, colour, key)
    if type(colour) ~= "table" then return end
    local col = ColourOf(colour)
    if col == nil or type(SetControlColour) ~= "function" then return end
    local stamp = string.format("%d,%d,%d,%d", Num(colour[1], 255), Num(colour[2], 255),
        Num(colour[3], 255), Num(colour[4], 255))
    key = key or name
    if ui.lastColour[key] == stamp then return end
    if Invoke(SetControlColour, parent, name, col) == true then
        ui.lastColour[key] = stamp
    end
end
-- 清空整棵控件树：先子后底板（顺序反了子控件成孤儿，同名重建会静默失败）
local function Destroy()
    local rows = math.max(0, math.floor(Num(ui.rows, 0)))
    WithScreen(function()
        local fixed = { TITLE, CLOSE, STATUS, PAGE, HINT }
        for i = 1, 4 do fixed[#fixed + 1] = BD .. i end
        for i = 1, rows do
            DelOne(COSTICON .. i, COSTNUM .. i)
            DelOne(GIVEICON .. i, GIVENUM .. i)
            fixed[#fixed + 1] = COSTSLOT .. i
            fixed[#fixed + 1] = COSTICON .. i
            fixed[#fixed + 1] = ARROW .. i
            fixed[#fixed + 1] = GIVESLOT .. i
            fixed[#fixed + 1] = GIVEICON .. i
            fixed[#fixed + 1] = NAME .. i
            fixed[#fixed + 1] = STOCK .. i
            fixed[#fixed + 1] = NEED .. i
        end
        for i = 1, #fixed do DelOne(ROOT, fixed[i]) end
        DelOne("", ROOT)
        -- 兜底：底板已不在时，同名孤儿只能从根节点删
        for i = 1, #fixed do DelOne("", fixed[i]) end
        return true
    end)
    ui.built = false
    ui.mobId = nil
    ui.rows = 0
    ui.visibleRows = 0
    ui.lastSprite = {}
    ui.lastText = {}
    ui.lastColour = {}
    ui.lastShown = {}
    clampMeasured = {}
end
V.DestroyUI = Destroy
-- 一条交易是不是"画得出来"：两边都要有真物品名。
-- ★ item 缺失时旧存档里存的是字符串 "nil"（tostring(nil) 的产物），
--   不是真物品 —— 面板会画出一格空图标。所以这里必须把 "nil" 也判掉。
--   ★ 判定口径必须与下面 Refresh 的 inPage 完全一致，否则会出现
--   "这一行被算进页数、却画不出来"的空洞（页码多一页、卡片中间空一格）。
local function TradeUsable(t)
    if type(t) ~= "table" then return false end
    if type(t.cost) ~= "table" or type(t.give) ~= "table" then return false end
    local costItem, giveItem = tostring(t.cost.item or ""), tostring(t.give.item or "")
    if costItem == "" or giveItem == "" then return false end
    if costItem == "nil" or giveItem == "nil" then return false end
    return true
end
-- 交易表整形：只留画得出来的条目，并保证是连续数组。
-- 交易表若带空洞，页码会多算一页、卡片也会空出一格。
-- keys[i] = 第 i 张卡片在 rec.trades 里的真实下标：成交请求按它发，
-- 否则空洞还在时会买到隔壁那一条。
local function TradeList(rec)
    local out, keys = {}, {}
    local src = type(rec) == "table" and rec.trades or nil
    if type(src) ~= "table" then return out, keys end
    local max = 0
    for k in pairs(src) do
        if type(k) == "number" and k > max then max = math.floor(k) end
    end
    for i = 1, max do
        local t = src[i]
        if TradeUsable(t) then
            out[#out + 1] = t
            keys[#keys + 1] = i
        end
    end
    return out, keys
end
-- 建整棵控件树：卡片数固定 = 每页上限，翻页只改内容不重建
local function Build(rec)
    local trades = TradeList(rec)
    local m = Metrics()
    local pageSize = m.pageSize
    ui.pageCount = math.max(1, math.ceil(#trades / pageSize))
    ui.page = math.max(1, math.min(ui.pageCount, math.floor(Num(ui.page, 1))))
    local scope = Scope()
    if scope ~= nil and type(scope.SyncItemSprites) == "function" then
        Invoke(scope.SyncItemSprites)
    end
    Destroy()
    local z = m.zBase
    local okBuild = WithScreen(function()
        local slot = m.slotSprite or "MCFP_JEI_SLOT"
        if not AddSprite("", ROOT, { "MCFP_TIP_SOLID", "MCFP_GRID_TEX" },
            m.x, m.y, m.width, m.height, z) then
            return false
        end
        SetColor("", ROOT, m.bgColour)
        local strips = {
            { -1, -1, m.width + 2, 1 },
            { -1, m.height, m.width + 2, 1 },
            { -1, 0, 1, m.height },
            { m.width, 0, 1, m.height },
        }
        for i = 1, 4 do
            local st = strips[i]
            if not AddSprite(ROOT, BD .. i, { "MCFP_TIP_SOLID", "MCF_GRID_TEX" },
                st[1], st[2], st[3], st[4], z + 1) then
                return false
            end
            SetColor(ROOT, BD .. i, m.borderColour)
        end
        local inset = math.floor((m.cell - m.icon) / 2)
        local arrowY = math.floor((m.cell - m.arrowH) / 2)
        for i = 1, m.rows do
            local cardX, cardY, cardW = CardRect(i, m)
            if cardW == nil then return false end
            if not AddSprite(ROOT, COSTSLOT .. i, { slot, "MCFP_JEI_SLOT", "MCF_GRID_TEX" },
                cardX, cardY, m.cell, m.cell, z + 2) then
                return false
            end
            SetColor(ROOT, COSTSLOT .. i, m.slotTint)
            if not AddSprite(ROOT, COSTICON .. i, { "MCFP_JEI_SLOT" },
                cardX + inset, cardY + inset, m.icon, m.icon, z + 3) then
                return false
            end
            if not AddText(COSTICON .. i, COSTNUM .. i, "", m.icon - 2, m.icon - 1,
                z + 4, "Normal", ANCHOR_BR) then
                return false
            end
            SetColor(ROOT, COSTICON .. i, m.iconColour)
            SetColor(COSTICON .. i, COSTNUM .. i, m.textColour)
            local arrowX = cardX + m.cell + m.arrowGap
            if not AddSprite(ROOT, ARROW .. i,
                { m.arrowSprite or "MCFP_VTRADE_ARROW", "MCFP_EMPTY" },
                arrowX, cardY + arrowY, m.arrowW, m.arrowH, z + 3) then
                -- 箭头贴图缺失：退成文字箭头，整块面板不因此建废
                if not AddText(ROOT, ARROW .. i, "->", arrowX, cardY + arrowY,
                    z + 3, "Normal") then
                    return false
                end
            end
            local giveX = cardX + m.cell + m.arrowGap * 2 + m.arrowW
            if not AddSprite(ROOT, GIVESLOT .. i, { slot, "MCFP_JEI_SLOT", "MCF_GRID_TEX" },
                giveX, cardY, m.cell, m.cell, z + 2) then
                return false
            end
            SetColor(ROOT, GIVESLOT .. i, m.slotTint)
            if not AddSprite(ROOT, GIVEICON .. i, { "MCFP_JEI_SLOT" },
                giveX + inset, cardY + inset, m.icon, m.icon, z + 3) then
                return false
            end
            if not AddText(GIVEICON .. i, GIVENUM .. i, "", m.icon - 2, m.icon - 1,
                z + 4, "Normal", ANCHOR_BR) then
                return false
            end
            SetColor(ROOT, GIVEICON .. i, m.iconColour)
            SetColor(GIVEICON .. i, GIVENUM .. i, m.textColour)
            local textX = giveX + m.cell + m.textGap
            -- 三行文字在卡片里竖直居中：整块高 = 2 个行距 + 一行字高
            local textY = cardY + math.max(0, math.floor((m.cell - m.lineH * 2 - 12) / 2))
            if not AddText(ROOT, NAME .. i, "", textX, textY, z + 3, "Normal") then
                return false
            end
            SetColor(ROOT, NAME .. i, m.textColour)
            if not AddText(ROOT, STOCK .. i, "", textX, textY + m.lineH, z + 3, "Normal") then
                return false
            end
            SetColor(ROOT, STOCK .. i, m.okColour)
            if not AddText(ROOT, NEED .. i, "", textX, textY + m.lineH * 2,
                z + 3, "Normal") then
                return false
            end
            SetColor(ROOT, NEED .. i, m.dimColour)
        end
        local prof = V.ProfessionById(rec.profession)
        local profName = ProfessionName(prof, rec.profession)
        local titleY = math.max(0, math.floor((m.titleH - m.titleLineH) / 2))
        if not AddText(ROOT, TITLE,
            string.format(Lang("mcf_villager_trade_title", "%s · 交易", "%s - Trade"), profName),
            m.pad, titleY, z + 3, "Normal") then
            return false
        end
        SetColor(ROOT, TITLE, m.textColour)
        if not MCF_AddPanelClose(ROOT, CLOSE, 0, 0, m.width, math.min(2, m.titleH / 14), z + 4) then
            return false
        end
        -- 页脚两行：第一行状态行（左）+ 页码（右），第二行操作提示
        local footerY = m.height - m.pad - m.footerH + 2
        if not AddText(ROOT, STATUS, "", m.pad, footerY, z + 3, "Normal") then
            return false
        end
        SetColor(ROOT, STATUS, m.okColour)
        if not AddText(ROOT, PAGE, "", m.width - m.pad - 48, footerY, z + 3, "Normal") then
            return false
        end
        SetColor(ROOT, PAGE, m.dimColour)
        if not AddText(ROOT, HINT,
            Lang("mcf_villager_trade_close_hint", "右键 / E 关闭", "Right-click / E to close"),
            m.pad, footerY + m.footerLineH, z + 3, "Normal") then
            return false
        end
        SetColor(ROOT, HINT, m.dimColour)
        return true
    end)
    if okBuild ~= true then
        Destroy()
        return false
    end
    ui.built = true
    ui.mobId = rec.id
    ui.rows = m.rows
    -- 重建（换人 / 换分辨率 / 背包摆位变化）保留当前页，只夹到有效范围
    ui.page = math.max(1, math.min(ui.pageCount, math.floor(Num(ui.page, 1))))
    ui.buildX, ui.buildY = m.x, m.y
    return true
end
-- 设置状态行（短暂停留，避免一条提示永久挂在面板上）
function V.SetStatus(text, colour)
    ui.status = tostring(text or "")
    ui.statusFrame = drawFrame
    ui.statusColour = colour
    -- 立刻落到控件：状态行是点击反馈，等 6 帧的例行刷新会显得没反应
    if ui.built == true and ui.visible == true then
        WithScreen(function()
            SetText(STATUS, ui.status)
            SetColor(ROOT, STATUS, colour or Metrics().okColour)
            return true
        end)
    end
end
-- 状态行当前文本（超时自动收起）
local function StatusText()
    if type(ui.status) ~= "string" or ui.status == "" then return "" end
    local hold = Num(Cfg().StatusHoldFrames, 120)
    if ui.statusFrame ~= nil and (drawFrame - ui.statusFrame) > hold then
        ui.status = nil
        ui.statusColour = nil
        return ""
    end
    return ui.status
end
-- 卡片对应的交易条目（按当前页换算成绝对索引）
local function TradeAt(rec, index, m)
    m = m or Metrics()
    local trades, keys = TradeList(rec)
    local page = math.max(1, math.floor(Num(ui.page, 1)))
    local at = (page - 1) * m.pageSize + index
    local trade = trades[at]
    if type(trade) ~= "table" then return nil, at end
    return trade, keys[at] or at
end
-- 实测收敛：FitText 用的是估算字宽，俄语 / 英语的真实排版常常更宽，
-- 长名字会把第三行顶出面板。刷新后量一次真实宽度，超了就按"实测 / 估算"
-- 的比例精确重截（按字节截会过冲，末尾会贴到边框上）。
-- 一帧最多量 32 个，量过的同文本不重复量。
local function ClampCards(m)
    if type(GetControlSize) ~= "function" or type(SetControlText) ~= "function" then return end
    local budgetLeft = 32
    local style = "Normal"
    local fields = { NAME, STOCK, NEED }
    local i, fi
    for i = 1, math.max(1, math.floor(Num(ui.rows, 0))) do
        for fi = 1, #fields do
            if budgetLeft <= 0 then return end
            local name = fields[fi] .. i
            local text = ui.lastText[name]
            if type(text) == "string" and text ~= "" and clampMeasured[name] ~= text then
                local ok, size = Invoke(GetControlSize, ParentOf(name), name)
                if ok and type(size) == "table" then
                    local w = tonumber(size.x) or tonumber(size[1])
                    local est = TextPx(text, style)
                    if w ~= nil and w > 0 and est > 0 then
                        budgetLeft = budgetLeft - 1
                        if w > m.textW then
                            local out = FitText(text, style, math.floor(m.textW * (est / w)))
                            if out ~= text
                                and Invoke(SetControlText, ParentOf(name), name, out) == true then
                                ui.lastText[name] = out
                            end
                        end
                        clampMeasured[name] = ui.lastText[name] or text
                    end
                end
            end
        end
    end
end
-- 标题条与页脚是整块面板的宽：长职业名 / 长提示会顶出底板右边框。
-- 这两处不是卡片那一列，按"到面板右边界的距离"单独收一次。
local function ClampChrome(m)
    if type(GetControlSize) ~= "function" or type(SetControlText) ~= "function" then return end
    local jobs = {
        { TITLE, m.width - m.pad * 2 - 28 },   -- 右边给关闭按钮留位
        { HINT, m.width - m.pad * 2 },
        { STATUS, m.width - m.pad * 2 - 52 },  -- 右边给页码留位
    }
    local i
    for i = 1, #jobs do
        local name, limit = jobs[i][1], jobs[i][2]
        local text = ui.lastText[name]
        if type(text) == "string" and text ~= "" and limit > 0
            and clampMeasured[name] ~= text then
            local ok, size = Invoke(GetControlSize, ParentOf(name), name)
            if ok and type(size) == "table" then
                local w = tonumber(size.x) or tonumber(size[1])
                local est = TextPx(text, "Normal")
                if w ~= nil and w > 0 and est > 0 then
                    if w > limit then
                        local out = FitText(text, "Normal", math.floor(limit * (est / w)))
                        if out ~= text
                            and Invoke(SetControlText, ParentOf(name), name, out) == true then
                            ui.lastText[name] = out
                        end
                    end
                    clampMeasured[name] = ui.lastText[name] or text
                end
            end
        end
    end
end
-- 刷新：只改文字 / 精灵 / 染色 / 显隐，不删不重建
local function Refresh(rec)
    local m = Metrics()
    local trades = TradeList(rec)
    local page = math.max(1, math.min(ui.pageCount, math.floor(Num(ui.page, 1))))
    ui.page = page
    ui.pageCount = math.max(1, math.ceil(#trades / m.pageSize))
    local first = (page - 1) * m.pageSize + 1
    local visible = math.min(m.pageSize, math.max(0, #trades - first + 1))
    ui.visibleRows = visible
    local frame = Num(data and data.mcfFrame, 0)
    local prec = PlayerRecord(V.LocalPid())
    local style = "Normal"
    local shown = (ui.visible == true)
    for i = 1, m.rows do
        local trade = trades[first + i - 1]
        -- 判定口径与 TradeList 完全一致（TradeUsable）：
        -- 这里若另写一套，"算进页数却画不出来"的行就会在卡片中间留个空洞。
        local inPage = (i <= visible) and TradeUsable(trade)
        if inPage then
            local costItem = tostring(trade.cost.item or "")
            local giveItem = tostring(trade.give.item or "")
            local costCount = math.max(1, math.floor(Num(trade.cost.count, 1)))
            local giveCount = math.max(1, math.floor(Num(trade.give.count, 1)))
            SetSprite(COSTICON .. i, ItemIcon(costItem))
            SetText(COSTNUM .. i, (costCount > 1) and ("x" .. tostring(costCount)) or "")
            SetSprite(GIVEICON .. i, ItemIcon(giveItem))
            SetText(GIVENUM .. i, (giveCount > 1) and ("x" .. tostring(giveCount)) or "")
            local stock = math.floor(Num(trade.stock, 0))
            -- 箭头跟着库存换图：售罄走原版的红叉箭头，一眼看出这条点不了
            if stock > 0 then
                SetSprite(ARROW .. i, m.arrowSprite or "MCFP_VTRADE_ARROW")
            else
                SetSprite(ARROW .. i, m.arrowOutSprite or "MCFP_VTRADE_ARROW_OUT")
            end
            SetText(NAME .. i, FitText(ItemLabel(giveItem), style, m.textW))
            local stockText, stockColour
            if stock > 0 then
                stockText = string.format(
                    Lang("mcf_villager_trade_stock", "库存 %d", "Stock %d"), stock)
                stockColour = m.okColour
            else
                local left = V.RestockSeconds(trade, frame) or 0
                stockText = string.format(
                    Lang("mcf_villager_trade_restock", "%d 秒后补货", "Restock in %ds"), left)
                stockColour = m.errColour
            end
            SetText(STOCK .. i, FitText(stockText, style, m.textW))
            SetColor(ROOT, STOCK .. i, stockColour)
            -- 第三行只在点不了时给原因；能买的卡片留空，不重复"库存"已经说过的数量
            local have = CountHeld(prec, costItem)
            local needText, needColour, canBuy = "", m.dimColour, false
            if stock <= 0 then
                needText = Lang("mcf_villager_trade_out", "已售罄", "Sold out")
            elseif have < costCount then
                -- 成本图标就在同一行左边，这里不再重复物品名（俄语带名字必溢出）
                needText = string.format(Lang("mcf_villager_trade_poor_need",
                    "不足 %d/%d", "Need %d/%d"), have, costCount)
                needColour = m.errColour
            elseif FreeCapacity(prec, giveItem, costItem, costCount) < giveCount then
                needText = Lang("mcf_villager_trade_full", "背包已满", "Inventory full")
                needColour = m.errColour
            else
                canBuy = true
            end
            SetText(NEED .. i, FitText(needText, style, m.textW))
            SetColor(ROOT, NEED .. i, needColour)
            SetColor(ROOT, NAME .. i, (stock > 0) and m.textColour or m.dimColour)
            -- 格子底始终保持同一色调：只有图标本身变暗表示"点不了"。
            -- 给格子底单独染灰色会变成一块灰板，看着像掉了图。
            SetColor(ROOT, COSTSLOT .. i, m.slotTint)
            SetColor(ROOT, GIVESLOT .. i, m.slotTint)
            SetColor(ROOT, COSTICON .. i, canBuy and m.iconColour or m.iconDimColour)
            SetColor(ROOT, GIVEICON .. i, (stock > 0) and m.iconColour or m.iconDimColour)
        end
        ShowCtl(COSTSLOT .. i, shown and inPage)
        ShowCtl(COSTICON .. i, shown and inPage)
        ShowCtl(COSTNUM .. i, shown and inPage)
        ShowCtl(ARROW .. i, shown and inPage)
        ShowCtl(GIVESLOT .. i, shown and inPage)
        ShowCtl(GIVEICON .. i, shown and inPage)
        ShowCtl(GIVENUM .. i, shown and inPage)
        ShowCtl(NAME .. i, shown and inPage)
        ShowCtl(STOCK .. i, shown and inPage)
        ShowCtl(NEED .. i, shown and inPage)
    end
    SetText(STATUS, StatusText())
    SetColor(ROOT, STATUS, ui.statusColour or m.okColour)
    SetText(PAGE, string.format(
        Lang("mcf_villager_trade_page", "%d/%d 页", "%d/%d"), page, ui.pageCount))
    ClampCards(m)
    ClampChrome(m)
end
-- 整块显隐：打开 / 关闭只切换可见性（控件保留，重开省掉一次全量重建）
local function ShowAll(on)
    if ui.built ~= true then return false end
    ui.visible = (on == true)
    local show = ui.visible
    WithScreen(function()
        ShowCtl(ROOT, show)
        for i = 1, 4 do ShowCtl(BD .. i, show) end
        ShowCtl(TITLE, show)
        ShowCtl(CLOSE, show)
        ShowCtl(STATUS, show)
        ShowCtl(PAGE, show)
        ShowCtl(HINT, show)
        if not show then
            for i = 1, math.max(1, ui.rows) do
                ShowCtl(COSTSLOT .. i, false)
                ShowCtl(COSTICON .. i, false)
                ShowCtl(COSTNUM .. i, false)
                ShowCtl(ARROW .. i, false)
                ShowCtl(GIVESLOT .. i, false)
                ShowCtl(GIVEICON .. i, false)
                ShowCtl(GIVENUM .. i, false)
                ShowCtl(NAME .. i, false)
                ShowCtl(STOCK .. i, false)
                ShowCtl(NEED .. i, false)
            end
        end
        return true
    end)
    return true
end
-- 本机预检：给玩家即时反馈（权威判定仍在共同帧的 OnBuy）
local function TryBuy(rec, pid, index)
    local m = Metrics()
    local trade, abs = TradeAt(rec, index, m)
    if type(trade) ~= "table" then return false end
    if math.floor(Num(trade.stock, 0)) <= 0 then
        V.SetStatus(Lang("mcf_villager_trade_out", "已售罄", "Sold out"), m.errColour)
        V.RequestSound(pid, "no")
        return false
    end
    local prec = PlayerRecord(pid)
    if type(prec) ~= "table" then return false end
    local costItem = tostring(trade.cost.item or "")
    local costCount = math.max(1, math.floor(Num(trade.cost.count, 1)))
    if CountHeld(prec, costItem) < costCount then
        V.SetStatus(Lang("mcf_villager_trade_poor", "材料不足", "Not enough items"),
            m.errColour)
        V.RequestSound(pid, "no")
        return false
    end
    local giveItem = tostring(trade.give.item or "")
    local giveCount = math.max(1, math.floor(Num(trade.give.count, 1)))
    if FreeCapacity(prec, giveItem, costItem, costCount) < giveCount then
        V.SetStatus(Lang("mcf_villager_trade_full", "背包已满", "Inventory full"), m.errColour)
        V.RequestSound(pid, "no")
        return false
    end
    if not V.RequestBuy(pid, rec.id, abs) then return false end
    V.SetStatus(Lang("mcf_villager_trade_sent", "已发送交易请求", "Trade sent"), m.okColour)
    LogOnce("buy:" .. tostring(pid) .. ":" .. tostring(abs),
        "request buy pid=" .. tostring(pid) .. " mob=" .. tostring(rec.id)
        .. " idx=" .. tostring(abs))
    return true
end
-- 镜头登记：面板开着时锁住镜头（与容器界面共用同一套引用计数）
function V.AcquireCamera()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.UIState) ~= "table" then return false end
    local state = MCFPlayers.UIState
    if type(state.Acquire) ~= "function" then return false end
    Invoke(state.Acquire, "villager")
    return true
end
function V.ReleaseCamera()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.UIState) ~= "table" then return false end
    local state = MCFPlayers.UIState
    if type(state.Release) ~= "function" then return false end
    Invoke(state.Release, "villager")
    return true
end
-- 背包联动：容器式交互 —— 打开交易面板时把背包一起拉出来，关闭时只关自己开的那个
function V.OpenInventory()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.UI) ~= "table" then return false end
    local inv = MCFPlayers.UI
    if type(inv.IsOpen) == "function" then
        local ok, open = Invoke(inv.IsOpen)
        if ok and open == true then return true end
    end
    if Cfg().OpenInventory == false then return false end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, got = Invoke(MCFActors.GetControlled)
        if ok and type(got) == "table" then actor = got end
    end
    if actor == nil or type(inv.Show) ~= "function" then return false end
    local ok, shown = Invoke(inv.Show, actor, true)
    if ok and shown == true then
        ui.invOpened = true
        return true
    end
    return false
end
-- 只关本面板打开的那次背包；玩家自己开的背包不动
function V.CloseInventory()
    if ui.invOpened ~= true then return false end
    ui.invOpened = false
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.UI) ~= "table" then return false end
    local inv = MCFPlayers.UI
    if type(inv.Close) ~= "function" then return false end
    Invoke(inv.Close)
    return true
end
-- 请求关闭：面板立刻隐藏，跨端事件清掉共同 data 里的打开记录
function V.RequestClosePanel(pid)
    if ui.closeSent then return end
    if pid == nil then return false end
    ui.closeSent = true
    ui.closeFrame = drawFrame
    V.RequestClose(pid)
    return true
end
function V.ActivatePanelClose(name)
    if name ~= CLOSE or not ui.visible then return false end
    local rec, pid = V.PanelTarget()
    if not rec or not pid then return false end
    V.RequestClosePanel(pid)
    return true
end
-- 翻页：卡片数固定，只重铺当前页内容
local function ChangePage(delta)
    local rec = V.PanelTarget()
    if rec == nil then return false end
    local count = math.max(1, math.ceil(#TradeList(rec) / Metrics().pageSize))
    if count <= 1 then return false end
    local page = math.floor(Num(ui.page, 1)) + delta
    if page < 1 then page = count end
    if page > count then page = 1 end
    if page == ui.page then return false end
    ui.page = page
    WithScreen(function()
        Refresh(rec)
    end)
    return true
end
-- 鼠标：命中面板内才吞（面板外放行给背包 / 其它界面，与商店面板同款）
function V.HandleMouse(key, down, shiftDown)
    local rec, pid = V.PanelTarget()
    if rec == nil or pid == nil then
        if ui.built and ui.visible then ui.resetPending = true end
        ui.leftHeld = false
        ui.rightHeld = false
        return false
    end
    if ui.built ~= true or ui.visible ~= true then return false end
    local isLeft = (key == "left mouse" or key == "mouse left")
    local isRight = (key == "right mouse" or key == "mouse right")
    if not isLeft and not isRight then return false end
    local mx, my = MousePos()
    local m = Metrics()
    local inside = HitPanel(mx, my, m)
    if down ~= true then
        if isLeft then ui.leftHeld = false end
        if isRight then ui.rightHeld = false end
        return inside
    end
    if inside ~= true then return false end
    local isPress
    if isLeft then
        isPress = (ui.leftHeld ~= true)
        ui.leftHeld = true
    else
        isPress = (ui.rightHeld ~= true)
        ui.rightHeld = true
    end
    if isPress ~= true then return true end
    if isRight then
        V.RequestClosePanel(pid)
        return true
    end
    if HitClose(mx, my, m) then
        V.RequestClosePanel(pid)
        return true
    end
    local pos = HitCard(mx, my, m)
    if pos ~= nil then TryBuy(rec, pid, pos) end
    return true
end
-- 滚轮：面板内翻页并吞掉，面板外放行给镜头
function V.HandleWheel(downward)
    local rec = V.PanelTarget()
    if rec == nil or ui.built ~= true or ui.visible ~= true then return false end
    local mx, my = MousePos()
    if HitPanel(mx, my) ~= true then return false end
    ChangePage((downward == true) and 1 or -1)
    return true
end
-- 显示帧：按共同 data 决定建 / 刷新 / 销毁
function V.OnDraw()
    drawFrame = drawFrame + 1
    if ui.resetPending == true then
        ui.resetPending = false
        if ui.built then WithScreen(Destroy) end
        ui.visible = false
        V.CloseInventory()
        V.ReleaseCamera()
        return
    end
    local rec, pid = V.PanelTarget()
    if rec == nil then
        -- 连线已断（关闭请求生效 / 走远 / 死亡）：连同等待标记一起复位，
        -- 下次打开才能立刻重建，不会被上一次的关闭窗口挡住。
        ui.closeSent = false
        ui.closeFrame = nil
        ui.invWaited = nil
        ui.invWaitFrame = nil
        if ui.built then
            WithScreen(Destroy)
            ui.visible = false
            V.CloseInventory()
            V.ReleaseCamera()
        end
        return
    end
    -- 关闭请求在途：等共同帧清掉 data.mcfVillagerOpen，别把面板重新拉起来
    if ui.closeSent == true then
        if (drawFrame - Num(ui.closeFrame, 0)) < CLOSE_WAIT then
            if ui.visible == true then ShowAll(false) end
            return
        end
        ui.closeSent = false
    end
    -- 容器式交互：先把背包拉出来，等它的矩形稳定一帧再按它给面板摆位，
    -- 否则按旧坐标建控件，下一帧摆位一变就会反复重建。
    if ui.built ~= true and ui.invWaited ~= true then
        if V.OpenInventory() then
            ui.invWaited = true
            if ui.invWaitFrame == nil then
                ui.invWaitFrame = drawFrame
                return
            end
            if (drawFrame - ui.invWaitFrame) < 1 then return end
        end
    end
    ui.invWaitFrame = nil
    local m = Metrics()
    local needBuild = (ui.built ~= true) or (ui.mobId ~= rec.id)
        or (ui.buildX ~= m.x) or (ui.buildY ~= m.y)
    if needBuild then
        if ui.buildFailFrame ~= nil and (drawFrame - ui.buildFailFrame) < RETRY_GAP then return end
        local built = WithScreen(function() return Build(rec) end)
        if built ~= true then
            ui.buildFailFrame = drawFrame
            ui.visible = false
            return
        end
        ui.buildFailFrame = nil
        ui.invWaited = nil
        ui.invWaitFrame = nil
        ShowAll(true)
        V.AcquireCamera()
        WithScreen(function() Refresh(rec) end)
        LogOnce("build:" .. tostring(rec.id), "build mob=" .. tostring(rec.id)
            .. " cards=" .. tostring(ui.rows) .. " pageSize=" .. tostring(m.pageSize))
        return
    end
    if ui.visible ~= true then
        ShowAll(true)
        V.AcquireCamera()
    end
    if drawFrame % 6 == 0 then
        WithScreen(function() Refresh(rec) end)
    end
end
-- 换局 / 关闭所有面板时调用（控件销毁交给下一个显示帧）
function V.ResetUI()
    ui.resetPending = true
    ui.status = nil
    ui.statusFrame = nil
    ui.statusColour = nil
    ui.page = 1
    ui.pageCount = 1
    ui.leftHeld = false
    ui.rightHeld = false
    ui.closeSent = false
    ui.m = nil
    ui.mSrc = nil
    ui.mFrame = nil
    ui.visible = false
    ui.invWaited = nil
    ui.invWaitFrame = nil
    logSeen = {}
    V.pending = {}
end
-- 面板是否可见（E 键 / 设置面板 / 其它模块据此判断）
function V.IsVisible()
    if ui.built ~= true or ui.visible ~= true then return false end
    return V.PanelTarget() ~= nil
end
V.uiState = ui
