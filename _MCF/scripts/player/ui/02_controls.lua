-- controls：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
function __MCF_SCOPE.UI.ApplySettings(cfg, inv)
    cfg = type(cfg) == "table" and cfg or {}
    inv = type(inv) == "table" and inv or nil
-- 先按旧布局拆掉已有控件，避免槽位数量变化后留下孤儿控件。
    if __MCF_SCOPE.UI.built or __MCF_SCOPE.UI.visible or __MCF_SCOPE.Exists() then
        if type(__MCF_SCOPE.UI.Close) == "function" then __MCF_SCOPE.UI.Close() end
    end
    local function Read(key, flatKey, fallback)
        local value = nil
-- 通用层优先：config/tooltip.lua 的 MCFActors.Settings.Tooltip 是背包与 JEI 共用的真源，
        if string.sub(key, 1, 7) == "tooltip" then
            local shared = nil
            if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
                shared = MCFActors.Settings.Tooltip
            end
            if type(shared) == "table" then value = shared[key] end
        end
        if value == nil and inv ~= nil then value = inv[key] end
        if value == nil and flatKey ~= nil then value = cfg[flatKey] end
        if value == nil then return fallback end
        return value
    end
    local s = __MCF_SCOPE.UI.settings
    s.atlasWidth = __MCF_SCOPE.Num(Read("atlasWidth", nil, __MCF_SCOPE.DEFAULTS.atlasWidth), __MCF_SCOPE.DEFAULTS.atlasWidth, 1, 4096)
    s.atlasHeight = __MCF_SCOPE.Num(Read("atlasHeight", nil, __MCF_SCOPE.DEFAULTS.atlasHeight), __MCF_SCOPE.DEFAULTS.atlasHeight, 1, 4096)
    s.scale = __MCF_SCOPE.Int(Read("scale", "inventoryScale", __MCF_SCOPE.DEFAULTS.scale), __MCF_SCOPE.DEFAULTS.scale, 1, 4)
    s.x = __MCF_SCOPE.Num(Read("x", "inventoryX", __MCF_SCOPE.DEFAULTS.x), __MCF_SCOPE.DEFAULTS.x, -100000, 100000)
    s.y = __MCF_SCOPE.Num(Read("y", "inventoryY", __MCF_SCOPE.DEFAULTS.y), __MCF_SCOPE.DEFAULTS.y, -100000, 100000)
-- 贴 JEI：false（默认）= 背包按上面的 x/y 固定摆位，不受 JEI 影响；
-- true = 背包右缘跟着 JEI 面板左缘自动走（x 失效，只用 jeiGap）
    s.anchorJEI = __MCF_SCOPE.Bool(Read("anchorJEI", nil, __MCF_SCOPE.DEFAULTS.anchorJEI), __MCF_SCOPE.DEFAULTS.anchorJEI) == true
    s.jeiGap = __MCF_SCOPE.Num(Read("jeiGap", nil, __MCF_SCOPE.DEFAULTS.jeiGap), __MCF_SCOPE.DEFAULTS.jeiGap, 0, 4096)
-- 宽高：显式值优先；只给一个时按贴图比例补另一个，避免拉伸。
    local function Dimension(value)
        local n = tonumber(value)
        if n == nil or n ~= n or n <= 0 or n == math.huge then return nil end
        return n
    end
    local w = Dimension(Read("width", "inventoryWidth", nil))
    local h = Dimension(Read("height", "inventoryHeight", nil))
    if w == nil and h ~= nil then
        w = h * s.atlasWidth / s.atlasHeight
    elseif h == nil and w ~= nil then
        h = w * s.atlasHeight / s.atlasWidth
    end
    s.width = w or (s.atlasWidth * s.scale)
    s.height = h or (s.atlasHeight * s.scale)
    s.columns = __MCF_SCOPE.Int(Read("columns", nil, __MCF_SCOPE.DEFAULTS.columns), __MCF_SCOPE.DEFAULTS.columns, 1, 64)
    s.rows = __MCF_SCOPE.Int(Read("rows", nil, __MCF_SCOPE.DEFAULTS.rows), __MCF_SCOPE.DEFAULTS.rows, 0, 64)
    s.hotbarSlots = __MCF_SCOPE.Int(Read("hotbarSlots", nil, __MCF_SCOPE.DEFAULTS.hotbarSlots), __MCF_SCOPE.DEFAULTS.hotbarSlots, 0, 64)
    s.mainCount = s.columns * s.rows
    s.slotCount = s.mainCount + s.hotbarSlots
    if s.slotCount < 1 then
-- 配置把两段都写成 0：退回 3x9 + 9，保证 UI 至少能建出来。
        s.columns, s.rows, s.hotbarSlots = 9, 3, 9
        s.mainCount = 27
        s.slotCount = 36
    end
-- 共享背包数据的格数以 state.lua 的 P.SLOT_COUNT 为准（同一个配置算出来的）。
    if type(__MCF_SCOPE.P.SLOT_COUNT) == "number" and __MCF_SCOPE.P.SLOT_COUNT >= 1 then
        s.slotCount = __MCF_SCOPE.P.SLOT_COUNT
    end
    s.mainOriginX = __MCF_SCOPE.Num(Read("mainOriginX", nil, __MCF_SCOPE.DEFAULTS.mainOriginX), __MCF_SCOPE.DEFAULTS.mainOriginX, -100000, 100000)
    s.mainOriginY = __MCF_SCOPE.Num(Read("mainOriginY", nil, __MCF_SCOPE.DEFAULTS.mainOriginY), __MCF_SCOPE.DEFAULTS.mainOriginY, -100000, 100000)
    s.hotbarOriginX = __MCF_SCOPE.Num(Read("hotbarOriginX", nil, __MCF_SCOPE.DEFAULTS.hotbarOriginX), __MCF_SCOPE.DEFAULTS.hotbarOriginX, -100000, 100000)
    s.hotbarOriginY = __MCF_SCOPE.Num(Read("hotbarOriginY", nil, __MCF_SCOPE.DEFAULTS.hotbarOriginY), __MCF_SCOPE.DEFAULTS.hotbarOriginY, -100000, 100000)
    s.stepX = __MCF_SCOPE.Num(Read("stepX", nil, __MCF_SCOPE.DEFAULTS.stepX), __MCF_SCOPE.DEFAULTS.stepX, 1, 4096)
    s.stepY = __MCF_SCOPE.Num(Read("stepY", nil, __MCF_SCOPE.DEFAULTS.stepY), __MCF_SCOPE.DEFAULTS.stepY, 1, 4096)
    s.slotOffsetX = __MCF_SCOPE.Num(Read("slotOffsetX", nil, __MCF_SCOPE.DEFAULTS.slotOffsetX), __MCF_SCOPE.DEFAULTS.slotOffsetX, -100000, 100000)
    s.slotOffsetY = __MCF_SCOPE.Num(Read("slotOffsetY", nil, __MCF_SCOPE.DEFAULTS.slotOffsetY), __MCF_SCOPE.DEFAULTS.slotOffsetY, -100000, 100000)
-- 护具槽：4 个竖排，默认在背包左侧空处（原版玩家模型那块）
    s.armorSlots = __MCF_SCOPE.Bool(Read("armorSlots", nil, __MCF_SCOPE.DEFAULTS.armorSlots), __MCF_SCOPE.DEFAULTS.armorSlots)
    s.armorOriginX = __MCF_SCOPE.Num(Read("armorOriginX", nil, __MCF_SCOPE.DEFAULTS.armorOriginX), __MCF_SCOPE.DEFAULTS.armorOriginX, -100000, 100000)
    s.armorOriginY = __MCF_SCOPE.Num(Read("armorOriginY", nil, __MCF_SCOPE.DEFAULTS.armorOriginY), __MCF_SCOPE.DEFAULTS.armorOriginY, -100000, 100000)
-- 副手槽：1 个，默认在玩家模型右下角的小格
-- 总开关禁用时强制隐藏，优先于单独的 offhandSlots
    local offhandDisabled = inv ~= nil and inv.offhandDisabled == true
    s.offhandSlots = (offhandDisabled ~= true)
        and __MCF_SCOPE.Bool(Read("offhandSlots", nil, __MCF_SCOPE.DEFAULTS.offhandSlots), __MCF_SCOPE.DEFAULTS.offhandSlots)
    s.offhandOriginX = __MCF_SCOPE.Num(Read("offhandOriginX", nil, __MCF_SCOPE.DEFAULTS.offhandOriginX), __MCF_SCOPE.DEFAULTS.offhandOriginX, -100000, 100000)
    s.offhandOriginY = __MCF_SCOPE.Num(Read("offhandOriginY", nil, __MCF_SCOPE.DEFAULTS.offhandOriginY), __MCF_SCOPE.DEFAULTS.offhandOriginY, -100000, 100000)
    s.iconSize = __MCF_SCOPE.Num(Read("iconSize", nil, __MCF_SCOPE.DEFAULTS.iconSize), __MCF_SCOPE.DEFAULTS.iconSize, 1, 4096)
    s.iconOffsetX = __MCF_SCOPE.Num(Read("iconOffsetX", nil, __MCF_SCOPE.DEFAULTS.iconOffsetX), __MCF_SCOPE.DEFAULTS.iconOffsetX, -100000, 100000)
    s.iconOffsetY = __MCF_SCOPE.Num(Read("iconOffsetY", nil, __MCF_SCOPE.DEFAULTS.iconOffsetY), __MCF_SCOPE.DEFAULTS.iconOffsetY, -100000, 100000)
    s.iconZ = __MCF_SCOPE.Num(Read("iconZ", nil, __MCF_SCOPE.DEFAULTS.iconZ), __MCF_SCOPE.DEFAULTS.iconZ, -100000, 100000)
    s.frameInset = __MCF_SCOPE.Num(Read("frameInset", nil, __MCF_SCOPE.DEFAULTS.frameInset), __MCF_SCOPE.DEFAULTS.frameInset, 0, 8)
    s.countAnchor = __MCF_SCOPE.ToAnchor(Read("countAnchor", nil, __MCF_SCOPE.DEFAULTS.countAnchor), __MCF_SCOPE.ANCHORS.bottom_right)
    s.countOffsetX = __MCF_SCOPE.Num(Read("countOffsetX", nil, __MCF_SCOPE.DEFAULTS.countOffsetX), __MCF_SCOPE.DEFAULTS.countOffsetX, -100000, 100000)
    s.countOffsetY = __MCF_SCOPE.Num(Read("countOffsetY", nil, __MCF_SCOPE.DEFAULTS.countOffsetY), __MCF_SCOPE.DEFAULTS.countOffsetY, -100000, 100000)
    s.countStyle = __MCF_SCOPE.TextValue(Read("countStyle", nil, __MCF_SCOPE.DEFAULTS.countStyle), __MCF_SCOPE.DEFAULTS.countStyle, false)
    s.countZ = __MCF_SCOPE.Num(Read("countZ", nil, __MCF_SCOPE.DEFAULTS.countZ), __MCF_SCOPE.DEFAULTS.countZ, -100000, 100000)
    s.title = __MCF_SCOPE.TextValue(Read("title", nil, __MCF_SCOPE.DEFAULTS.title), __MCF_SCOPE.DEFAULTS.title, true)
-- 用户配置里显式写过 title 就按配置原样显示；没写过才走双语默认
    s.titleCustom = (inv ~= nil and type(inv.title) == "string" and inv.title ~= ""
        and inv.title ~= __MCF_SCOPE.DEFAULTS.title)
    s.titleAnchor = __MCF_SCOPE.ToAnchor(Read("titleAnchor", nil, __MCF_SCOPE.DEFAULTS.titleAnchor), __MCF_SCOPE.ANCHORS.top_center)
    s.titleOffsetX = __MCF_SCOPE.Num(Read("titleOffsetX", nil, __MCF_SCOPE.DEFAULTS.titleOffsetX), __MCF_SCOPE.DEFAULTS.titleOffsetX, -100000, 100000)
    s.titleOffsetY = __MCF_SCOPE.Num(Read("titleOffsetY", nil, __MCF_SCOPE.DEFAULTS.titleOffsetY), __MCF_SCOPE.DEFAULTS.titleOffsetY, -100000, 100000)
    s.titleStyle = __MCF_SCOPE.TextValue(Read("titleStyle", nil, __MCF_SCOPE.DEFAULTS.titleStyle), __MCF_SCOPE.DEFAULTS.titleStyle, false)
    s.emptyItemSprite = __MCF_SCOPE.TextValue(Read("emptyItemSprite", nil, __MCF_SCOPE.DEFAULTS.emptyItemSprite), __MCF_SCOPE.DEFAULTS.emptyItemSprite, false)
    s.missingItemSprite = __MCF_SCOPE.TextValue(Read("missingItemSprite", nil, __MCF_SCOPE.DEFAULTS.missingItemSprite), __MCF_SCOPE.DEFAULTS.missingItemSprite, false)
    local bg = Read("backgroundSprite", nil, __MCF_SCOPE.DEFAULTS.backgroundSprite)
    s.backgroundSprite = (type(bg) == "string" and bg ~= "") and bg or nil
    s.backgroundZ = __MCF_SCOPE.Num(Read("backgroundZ", nil, __MCF_SCOPE.DEFAULTS.backgroundZ), __MCF_SCOPE.DEFAULTS.backgroundZ, -100000, 100000)
-- 交互：悬停提示 / 光标物品 / 高亮
    s.showTooltips = __MCF_SCOPE.Bool(Read("showTooltips", nil, __MCF_SCOPE.DEFAULTS.showTooltips), __MCF_SCOPE.DEFAULTS.showTooltips)
    s.showHover = __MCF_SCOPE.Bool(Read("showHover", nil, __MCF_SCOPE.DEFAULTS.showHover), __MCF_SCOPE.DEFAULTS.showHover)
    s.tooltipWidth = __MCF_SCOPE.Num(Read("tooltipWidth", nil, __MCF_SCOPE.DEFAULTS.tooltipWidth), __MCF_SCOPE.DEFAULTS.tooltipWidth, 1, 4096)
    s.tooltipMinWidth = __MCF_SCOPE.Num(Read("tooltipMinWidth", nil, __MCF_SCOPE.DEFAULTS.tooltipMinWidth), __MCF_SCOPE.DEFAULTS.tooltipMinWidth, 1, 4096)
    s.tooltipHeight = __MCF_SCOPE.Num(Read("tooltipHeight", nil, __MCF_SCOPE.DEFAULTS.tooltipHeight), __MCF_SCOPE.DEFAULTS.tooltipHeight, 1, 4096)
    s.tooltipOffsetX = __MCF_SCOPE.Num(Read("tooltipOffsetX", nil, __MCF_SCOPE.DEFAULTS.tooltipOffsetX), __MCF_SCOPE.DEFAULTS.tooltipOffsetX, -100000, 100000)
    s.tooltipOffsetY = __MCF_SCOPE.Num(Read("tooltipOffsetY", nil, __MCF_SCOPE.DEFAULTS.tooltipOffsetY), __MCF_SCOPE.DEFAULTS.tooltipOffsetY, -100000, 100000)
    s.tooltipPaddingX = __MCF_SCOPE.Num(Read("tooltipPaddingX", nil, __MCF_SCOPE.DEFAULTS.tooltipPaddingX), __MCF_SCOPE.DEFAULTS.tooltipPaddingX, -100000, 100000)
    s.tooltipPaddingY = __MCF_SCOPE.Num(Read("tooltipPaddingY", nil, __MCF_SCOPE.DEFAULTS.tooltipPaddingY), __MCF_SCOPE.DEFAULTS.tooltipPaddingY, -100000, 100000)
    s.tooltipLineHeight = __MCF_SCOPE.Num(Read("tooltipLineHeight", nil, __MCF_SCOPE.DEFAULTS.tooltipLineHeight), __MCF_SCOPE.DEFAULTS.tooltipLineHeight, 4, 512)
    s.tooltipLineGap = __MCF_SCOPE.Num(Read("tooltipLineGap", nil, __MCF_SCOPE.DEFAULTS.tooltipLineGap), __MCF_SCOPE.DEFAULTS.tooltipLineGap, 0, 512)
    s.tooltipSprite = __MCF_SCOPE.TextValue(Read("tooltipSprite", nil, __MCF_SCOPE.DEFAULTS.tooltipSprite), __MCF_SCOPE.DEFAULTS.tooltipSprite, false)
    s.tooltipStyle = __MCF_SCOPE.TextValue(Read("tooltipStyle", nil, __MCF_SCOPE.DEFAULTS.tooltipStyle), __MCF_SCOPE.DEFAULTS.tooltipStyle, false)
    s.tooltipTitleStyle = __MCF_SCOPE.TextValue(Read("tooltipTitleStyle", nil, __MCF_SCOPE.DEFAULTS.tooltipTitleStyle), __MCF_SCOPE.DEFAULTS.tooltipTitleStyle, false)
    s.tooltipHint = __MCF_SCOPE.TextValue(Read("tooltipHint", nil, __MCF_SCOPE.DEFAULTS.tooltipHint), __MCF_SCOPE.DEFAULTS.tooltipHint, true)
    s.tooltipZ = __MCF_SCOPE.Num(Read("tooltipZ", nil, __MCF_SCOPE.DEFAULTS.tooltipZ), __MCF_SCOPE.DEFAULTS.tooltipZ, -100000, 100000)
    s.tooltipBgColour = __MCF_SCOPE.ColourValue(Read("tooltipBgColour", nil, __MCF_SCOPE.DEFAULTS.tooltipBgColour), __MCF_SCOPE.DEFAULTS.tooltipBgColour)
    s.tooltipBorderColour = __MCF_SCOPE.ColourValue(Read("tooltipBorderColour", nil, __MCF_SCOPE.DEFAULTS.tooltipBorderColour), __MCF_SCOPE.DEFAULTS.tooltipBorderColour)
    s.tooltipTitleColour = __MCF_SCOPE.ColourValue(Read("tooltipTitleColour", nil, __MCF_SCOPE.DEFAULTS.tooltipTitleColour), __MCF_SCOPE.DEFAULTS.tooltipTitleColour)
    s.tooltipSubColour = __MCF_SCOPE.ColourValue(Read("tooltipSubColour", nil, __MCF_SCOPE.DEFAULTS.tooltipSubColour), __MCF_SCOPE.DEFAULTS.tooltipSubColour)
    s.tooltipTextColour = __MCF_SCOPE.ColourValue(Read("tooltipTextColour", nil, __MCF_SCOPE.DEFAULTS.tooltipTextColour), __MCF_SCOPE.DEFAULTS.tooltipTextColour)
    s.tooltipAttrColour = __MCF_SCOPE.ColourValue(Read("tooltipAttrColour", nil, __MCF_SCOPE.DEFAULTS.tooltipAttrColour), __MCF_SCOPE.DEFAULTS.tooltipAttrColour)
    s.tooltipWornColour = __MCF_SCOPE.ColourValue(Read("tooltipWornColour", nil, __MCF_SCOPE.DEFAULTS.tooltipWornColour), __MCF_SCOPE.DEFAULTS.tooltipWornColour)
    s.tooltipHintColour = __MCF_SCOPE.ColourValue(Read("tooltipHintColour", nil, __MCF_SCOPE.DEFAULTS.tooltipHintColour), __MCF_SCOPE.DEFAULTS.tooltipHintColour)
-- 提示框贴边处理：true（默认）= 右侧放不下时翻到鼠标左侧并改用右上角对齐；
-- false = 永远左上角对齐（只在某个引擎版本对右锚点父控件下的子控件坐标
-- 解释不同时，用来一键退回旧行为）。
    s.tooltipRightAnchor = __MCF_SCOPE.Bool(
        Read("tooltipRightAnchor", nil, __MCF_SCOPE.DEFAULTS.tooltipRightAnchor),
        __MCF_SCOPE.DEFAULTS.tooltipRightAnchor)
    s.screenWidth = __MCF_SCOPE.Num(Read("screenWidth", nil, __MCF_SCOPE.DEFAULTS.screenWidth), __MCF_SCOPE.DEFAULTS.screenWidth, 1, 100000)
    s.screenHeight = __MCF_SCOPE.Num(Read("screenHeight", nil, __MCF_SCOPE.DEFAULTS.screenHeight), __MCF_SCOPE.DEFAULTS.screenHeight, 1, 100000)
    s.hoverSprite = __MCF_SCOPE.TextValue(Read("hoverSprite", nil, __MCF_SCOPE.DEFAULTS.hoverSprite), __MCF_SCOPE.DEFAULTS.hoverSprite, false)
    s.hoverZ = __MCF_SCOPE.Num(Read("hoverZ", nil, __MCF_SCOPE.DEFAULTS.hoverZ), __MCF_SCOPE.DEFAULTS.hoverZ, -100000, 100000)
    s.cursorOffsetX = __MCF_SCOPE.Num(Read("cursorOffsetX", nil, __MCF_SCOPE.DEFAULTS.cursorOffsetX), __MCF_SCOPE.DEFAULTS.cursorOffsetX, -100000, 100000)
    s.cursorOffsetY = __MCF_SCOPE.Num(Read("cursorOffsetY", nil, __MCF_SCOPE.DEFAULTS.cursorOffsetY), __MCF_SCOPE.DEFAULTS.cursorOffsetY, -100000, 100000)
    s.cursorZ = __MCF_SCOPE.Num(Read("cursorZ", nil, __MCF_SCOPE.DEFAULTS.cursorZ), __MCF_SCOPE.DEFAULTS.cursorZ, -100000, 100000)
-- 2x2 合成格 / 结果槽的位置（原版像素，指向 18x18 槽格左上角）。
    local function Point(value, fallbackX, fallbackY)
        local px, py = fallbackX, fallbackY
        if type(value) == "table" then
            px = __MCF_SCOPE.Num(value.x or value[1], fallbackX, -100000, 100000)
            py = __MCF_SCOPE.Num(value.y or value[2], fallbackY, -100000, 100000)
        end
        return { x = px, y = py }
    end
    local cells = Read("craftCells", nil, nil)
    s.craftCells = {}
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local d = __MCF_SCOPE.DEFAULTS.craftCells[i]
        local v = (type(cells) == "table") and cells[i] or nil
        s.craftCells[i] = Point(v, d.x, d.y)
    end
    s.craftResult = Point(Read("craftResult", nil, nil),
        __MCF_SCOPE.DEFAULTS.craftResult.x, __MCF_SCOPE.DEFAULTS.craftResult.y)
    s.craftResultPad = __MCF_SCOPE.Num(Read("craftResultPad", nil, __MCF_SCOPE.DEFAULTS.craftResultPad),
        __MCF_SCOPE.DEFAULTS.craftResultPad, 0, 4096)
    s.craftOffsetX = __MCF_SCOPE.Num(Read("craftOffsetX", nil, __MCF_SCOPE.DEFAULTS.craftOffsetX),
        __MCF_SCOPE.DEFAULTS.craftOffsetX, -100000, 100000)
    s.craftOffsetY = __MCF_SCOPE.Num(Read("craftOffsetY", nil, __MCF_SCOPE.DEFAULTS.craftOffsetY),
        __MCF_SCOPE.DEFAULTS.craftOffsetY, -100000, 100000)
    s.itemLabels = {}
    local labels = Read("itemLabels", nil, nil)
    if type(labels) == "table" then
        for item, label in pairs(labels) do
            if type(item) == "string" and type(label) == "string" and label ~= "" then
                s.itemLabels[item] = label
            end
        end
    end
-- 逐格微调：允许写在任意键上，数字/数字字符串都认。
    s.slotTweaks = {}
    local tweaks = Read("slotTweaks", nil, nil)
    if type(tweaks) == "table" then
        for key, value in pairs(tweaks) do
            local index = tonumber(key)
            if index ~= nil and index >= 1 and index <= s.slotCount and type(value) == "table" then
                index = math.floor(index)
                s.slotTweaks[index] = {
                    dx = __MCF_SCOPE.Num(value.dx, 0, -100000, 100000),
                    dy = __MCF_SCOPE.Num(value.dy, 0, -100000, 100000),
                }
            end
        end
    end
-- 背景贴图选最接近实际宽度的预缩放版本（显式指定 backgroundSprite 时不自动选）。
    s.backgroundScale = __MCF_SCOPE.Int(s.width / s.atlasWidth, s.scale, 1, 4)
-- 面板尺寸 / 位置来源打出来：改 x 没反应时先看这两行，就知道最终生效的是哪个数。
-- ★ 只落盘（SubLogFile，见 ui/01_layout.lua）：这两行走裸 Log 时会在每次
-- 重载配置 / 打开面板时刷控制台（"log 一直刷 MCFP 消息"那批里就有它）。
    if type(__MCF_SCOPE.SubLogFile) == "function" then
        __MCF_SCOPE.SubLogFile(string.format(
            "inventory: %.0fx%.0f px, %d slot(s), scale=%d, bg=%s",
            s.width, s.height, s.slotCount, s.backgroundScale,
            s.backgroundSprite or ("MCFP_INV_BG_" .. tostring(s.backgroundScale))))
        __MCF_SCOPE.SubLogFile(string.format(
            "inventory pos: x=%.0f y=%.0f anchorJEI=%s jeiGap=%.0f",
            tonumber(s.x) or -1, tonumber(s.y) or -1, tostring(s.anchorJEI), tonumber(s.jeiGap) or 0))
    end
    __MCF_SCOPE.UI.ResetCache()
end
function __MCF_SCOPE.UX()
    return __MCF_SCOPE.UI.settings.width / __MCF_SCOPE.UI.settings.atlasWidth
end
function __MCF_SCOPE.UY()
    return __MCF_SCOPE.UI.settings.height / __MCF_SCOPE.UI.settings.atlasHeight
end
-- 第 i 个槽位左上角（原版像素）。1..mainCount = 主背包，之后是快捷栏。
function __MCF_SCOPE.SlotOrigin(i)
    local s = __MCF_SCOPE.UI.settings
    local x, y
    if i <= s.mainCount then
        local idx = i - 1
        local col = idx % s.columns
        local row = math.floor(idx / s.columns)
        x = s.mainOriginX + col * s.stepX
        y = s.mainOriginY + row * s.stepY
    else
        local idx = i - s.mainCount - 1
        x = s.hotbarOriginX + idx * s.stepX
        y = s.hotbarOriginY
    end
    x = x + s.slotOffsetX
    y = y + s.slotOffsetY
    local tweak = s.slotTweaks[i]
    if tweak ~= nil then
        x = x + (tweak.dx or 0)
        y = y + (tweak.dy or 0)
    end
    return x, y
end
-- 第 i 个护具槽左上角（原版像素）：1 头盔 / 2 胸甲 / 3 护腿 / 4 靴子
function __MCF_SCOPE.ArmorSlotOrigin(i)
    local s = __MCF_SCOPE.UI.settings
    local ox = tonumber(s.armorOriginX) or __MCF_SCOPE.DEFAULTS.armorOriginX
    local oy = tonumber(s.armorOriginY) or __MCF_SCOPE.DEFAULTS.armorOriginY
    return ox + (tonumber(s.slotOffsetX) or 0),
        oy + (i - 1) * (tonumber(s.stepY) or __MCF_SCOPE.DEFAULTS.stepY)
            + (tonumber(s.slotOffsetY) or 0)
end
-- 副手槽左上角（原版像素，指向图标本身）
function __MCF_SCOPE.OffhandSlotOrigin()
    local s = __MCF_SCOPE.UI.settings
    local ox = tonumber(s.offhandOriginX) or __MCF_SCOPE.DEFAULTS.offhandOriginX
    local oy = tonumber(s.offhandOriginY) or __MCF_SCOPE.DEFAULTS.offhandOriginY
    return ox + (tonumber(s.slotOffsetX) or 0),
        oy + (tonumber(s.slotOffsetY) or 0)
end
-- 2x2 合成格 / 结果槽的坐标
__MCF_SCOPE.CRAFT_CELL_POS = __MCF_SCOPE.DEFAULTS.craftCells
__MCF_SCOPE.CRAFT_RESULT_POS = __MCF_SCOPE.DEFAULTS.craftResult
-- 第 i 个合成格的位置（原版像素，指向 18x18 槽格左上角）
function __MCF_SCOPE.CraftPos(i)
    local cells = __MCF_SCOPE.UI.settings.craftCells
    if type(cells) == "table" and type(cells[i]) == "table" then return cells[i] end
    return __MCF_SCOPE.CRAFT_CELL_POS[i]
end
-- 结果槽的位置
function __MCF_SCOPE.CraftResultPos()
    local pos = __MCF_SCOPE.UI.settings.craftResult
    if type(pos) == "table" then return pos end
    return __MCF_SCOPE.CRAFT_RESULT_POS
end
-- 合成区某个位置的槽格矩形：左上角就是 pos（内芯），返回的仍是**外框**。
function __MCF_SCOPE.CellRect(pos)
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local fi = s.frameInset or 0
    return s.x + (pos.x + s.craftOffsetX - fi) * ux,
        s.y + (pos.y + s.craftOffsetY - fi) * uy,
        (s.stepX - fi) * ux, (s.stepY - fi) * uy
end
-- 创建图标控件用的**相对面板坐标**。
function __MCF_SCOPE.IconRectRel(pos, pad)
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    pad = pad or 0
    return (pos.x + s.craftOffsetX + s.iconOffsetX) * ux,
        (pos.y + s.craftOffsetY + s.iconOffsetY) * uy,
        (s.iconSize + pad * 2) * ux, (s.iconSize + pad * 2) * uy
end
-- 物品图标 / 名称 / 堆叠上限全部来自物品系统（_MCF_items）。
-- 物品模块已并入本模组：直接调同环境的全局函数，不再走 MCF_CallScript。
function __MCF_SCOPE.CallItems(fnName, ...)
    local fn = _G[fnName]
    if type(fn) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(fn, ...)
    if not ok then return nil end
    return ret
end
function __MCF_SCOPE.SyncItemSprites()
    local list = __MCF_SCOPE.CallItems("mcf_items_list")
    if type(list) ~= "table" then return end
    for i = 1, #list do
        local it = list[i]
        if type(it) == "table" and type(it.item) == "string" then
-- 物品栏图标优先用等距小方块预览（blockIcon），
-- 缺这个字段才退回方块贴图本身——方块贴图是平铺纹理，当图标不好看。
            local icon = it.blockIcon
            if type(icon) == "string" and icon ~= "" then
                __MCF_SCOPE.UI.itemSprites[it.item] = icon
            else
                local sprite = it.sprite
                if type(sprite) ~= "string" or sprite == "" then
                    sprite = __MCF_SCOPE.UI.settings.missingItemSprite
                end
                __MCF_SCOPE.UI.itemSprites[it.item] = sprite
            end
-- 名称由物品系统定义；玩家模块的 itemLabels 只作为兜底覆盖
            if type(it.label) == "string" and it.label ~= "" then
                __MCF_SCOPE.UI.itemLabels[it.item] = it.label
            end
-- 堆叠上限也来自物品系统
            if type(it.maxStack) == "number" and it.maxStack >= 1 then
                __MCF_SCOPE.P.itemMaxStack[it.item] = math.floor(it.maxStack)
            end
-- 简介
            if type(it.description) == "string" and it.description ~= "" then
                __MCF_SCOPE.UI.itemDescriptions[it.item] = it.description
            end
        end
    end
end
-- 物品图标的**唯一解析口**：静态图 + 弩的"蓄力中 / 已装填"动态图。
-- 为什么必须只有一份：同一把弩在 HUD 工具栏、背包格、2x2 合成格、JEI 里各走一条
-- 渲染路径，而"已装填 -> 带箭图"这套判断原来只写在 hotbar/02_render.lua 里。
-- 结果就是用户截图里的"背包里是空弦、工具栏上是带箭"——同一格、同一帧、两张图。
-- 现在四处都问这里，谁也别再自己判断。
-- slot：背包槽号。nil（JEI / 合成格 / 结果槽）只能是静态图 —— 那些位置不是
--       背包槽，不存在"这一格上膛了"这回事。
-- selected：这一格是不是**手持**的那一格（只有手持的弩会蓄力）。
-- fallback：物品系统没有这张图时用的兜底贴图（JEI 用 MCF_GRID_TEX，背包用 missingItemSprite）。
function __MCF_SCOPE.ItemIconFor(actor, item, slot, selected, fallback)
    local s = __MCF_SCOPE.UI.settings
    local sprite = (__MCF_SCOPE.UI.itemSprites or {})[item] or fallback or s.missingItemSprite
    if type(item) ~= "string" or item ~= "crossbow" then return sprite end
    local P = __MCF_SCOPE.P
    local V = (type(P) == "table") and P.Vitals or nil
    if type(V) ~= "table" then return sprite end
    local pid = nil
    if type(actor) == "table" then pid = tonumber(actor.playerId or actor.id) end
-- ① 已装填：这一格里的弩上膛了 -> 带箭图（和手持贴图 crossbow_arrow 同一个语义）
    if pid ~= nil and slot ~= nil and type(V.CrossbowIsLoaded) == "function" then
        local okL, loaded = MCF_Invoke(V.CrossbowIsLoaded, pid, slot)
        if okL and loaded == true then
            return "MCF_ICON_CROSSBOW_ARROW"
        end
    end
-- ② 装填中：按装填进度显示 pulling_0/1/2（装填状态只属于手持的那把）
-- ★ sprite 名与阶段是**错一位**的：阶段 1/2/3 对应 pulling_0/1/2
--   （手持贴图同一套映射，见 config/ranged.lua 的 crossbowStageEffect）。
--   老代码直接拼 "PULLING_" .. stage，阶段 3 会拼出 PULLING_3，而 db/sprites.lua
--   的 EXTRA_CROSSBOW_STAGES 只注册了 0..2 ⇒ 装填走到最后一段（chargeTime 的 80%
--   之后）每刷新一次就报 "Error: loading texture MCF_ICON_CROSSBOW_PULLING_3.jpg"
--   （用户截图那条）。这里既改成 stage − 1，也保留 1..3 的夹紧：阶段 4 = 已装填，
--   走上面的带箭图，万一 slot 读不到落到这里也不会去要一张不存在的图。
    if selected == true and type(V.CrossbowStage) == "function" then
        local okS, stage = MCF_Invoke(V.CrossbowStage, actor)
        if okS and type(stage) == "number" then
            stage = math.floor(stage)
            if stage >= 1 and stage <= 3 then
                return "MCF_ICON_CROSSBOW_PULLING_" .. (stage - 1)
            end
        end
    end
    return sprite
end
-- ★ 跨作用域出口：背包 / JEI 在 MCFModules.inventory_ui，快捷栏（HUD 工具栏）在
--   MCFModules.hotbar —— 两个**不同**的模块表。v0.8.3 把图标判断搬到这里后，
--   hotbar/02_render.lua 里的 __MCF_SCOPE.ItemIconFor 一直是 nil（那是背包作用域的
--   字段，hotbar 表里没有），于是弩的 pulling_0/1/2 / 带箭图在工具栏上全部不生效，
--   而背包 / JEI 正常 —— 用户看到的就是"装填状态在工具栏里不显示了"。
--   两边唯一共享的表是 UI（hotbar/01_layout.lua: __MCF_SCOPE.UI = P.UI，
--   ui/01_layout.lua: P.UI = UI），所以这里把同一份函数挂到 UI 上，
--   跨组调用一律走 __MCF_SCOPE.UI.ItemIconFor。
__MCF_SCOPE.UI.ItemIconFor = __MCF_SCOPE.ItemIconFor
-- 耐久条灰底的配色（MC 原版风格的深灰）：背包格 / 护具槽 / 快捷栏共用同一份，
-- 想调深浅只改这里。
__MCF_SCOPE.DUR_BAR_BG_RGB = { 70, 70, 70 }
-- 耐久条的**唯一绘制口**：背包格 / 护具槽 / HUD 快捷栏三处都调这里，
-- 渐变配色、底边定位、灰底垫条只有这一份实现（同一把工具在哪都是同一个画法）。
-- parent：图标控件名 —— 条是图标的**子控件**，跟着图标走；
-- fillName / bgName：彩条 / 灰底控件名（同一父控件下各自唯一）；
-- frac：剩余耐久比例 0..1；nil = 满耐久 / 无耐久 → 两块都隐藏；
-- geom：图标几何（px）：w / h = 图标宽高。条的内缩与厚度按图标比例推出
--（条厚 = 图标高/8 再缩减 1px、最低 1px：2 倍缩放下 32px 图标 → 4px 缩到 3px）。
-- 定位用 top_left 锚点 + 显式偏移：子控件坐标从父控件左上角起算、偏移点放的是
-- 子控件自己的左上角（数量文字 / 悬停遮罩同款已验证）；每次更新位置 + 尺寸
-- 一起写，改宽窄都不会跑位。返回是否生效。
function __MCF_SCOPE.UI.DurBarUpdate(parent, fillName, bgName, frac, geom)
    if type(ShowControl) ~= "function" then return false end
    geom = type(geom) == "table" and geom or {}
    local w = math.max(4, math.floor(tonumber(geom.w) or 16))
    local h = math.max(4, math.floor(tonumber(geom.h) or 16))
-- 按图标比例推几何：条厚 = h/8 再缩减 1px（最低 1px；2 倍缩放下 32px 图标 4→3px）
    local insetX = math.max(1, math.floor(w / 16))
    local insetY = math.max(1, math.floor(h / 16))
    local barH = math.max(1, math.floor(h / 8) - 1)
    local fullW = w - insetX * 2
    local barY = h - barH - insetY
    if frac == nil then
        if __MCF_SCOPE.ExistsControl(parent, fillName) then
            MCF_Invoke(ShowControl, parent, fillName, false)
        end
        if __MCF_SCOPE.ExistsControl(parent, bgName) then
            MCF_Invoke(ShowControl, parent, bgName, false)
        end
        return true
    end
-- 显示路径必须有彩条控件：没有就什么也别画（只留一条灰底更奇怪）
    if __MCF_SCOPE.ExistsControl(parent, fillName) ~= true then return false end
    frac = tonumber(frac) or 0
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
-- 灰底垫条：全宽固定，表示耐久上限（MC 原版画法）
    local hasBg = __MCF_SCOPE.ExistsControl(parent, bgName)
    if hasBg then
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, parent, bgName,
                { x = insetX, y = barY, z = 0 })
        end
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, parent, bgName, { x = fullW, y = barH, z = 0 })
        end
        if type(SetControlColour) == "function" then
            local bgCol = nil
            if type(Colour) == "function" then
                local okC, c = MCF_Invoke(Colour, __MCF_SCOPE.DUR_BAR_BG_RGB[1],
                    __MCF_SCOPE.DUR_BAR_BG_RGB[2], __MCF_SCOPE.DUR_BAR_BG_RGB[3], 255)
                if okC then bgCol = c end
            end
            if bgCol == nil then
                bgCol = { r = __MCF_SCOPE.DUR_BAR_BG_RGB[1] / 255,
                    g = __MCF_SCOPE.DUR_BAR_BG_RGB[2] / 255,
                    b = __MCF_SCOPE.DUR_BAR_BG_RGB[3] / 255, a = 1 }
            end
            MCF_Invoke(SetControlColour, parent, bgName, bgCol)
        end
        MCF_Invoke(ShowControl, parent, bgName, true)
    end
-- 彩条：宽度按剩余比例，颜色红→黄→绿两段渐变（原版口径）
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, parent, fillName,
            { x = insetX, y = barY, z = 0.1 })
    end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, parent, fillName,
            { x = math.max(1, math.floor(fullW * frac)), y = barH, z = 0 })
    end
    if type(SetControlColour) == "function" then
        local rr, gg
        if frac >= 0.5 then
            rr = math.floor(255 * (2 - 2 * frac) + 0.5)
            gg = 255
        else
            rr = 255
            gg = math.floor(255 * 2 * frac + 0.5)
        end
        local col = nil
        if type(Colour) == "function" then
            local okC, c = MCF_Invoke(Colour, rr, gg, 0, 255)
            if okC then col = c end
        end
        if col ~= nil then
            MCF_Invoke(SetControlColour, parent, fillName, col)
        end
    end
    MCF_Invoke(ShowControl, parent, fillName, true)
    return true
end
-- 建一对耐久条控件（都是图标控件的子控件）：灰底**先建**、彩条**后建** ——
-- 子控件的叠放顺序 = 创建顺序，彩条必然盖在灰底上面。
-- top_left 锚点 + "底边内侧"偏移建出（几何比例与 DurBarUpdate 同一套），
-- 建完默认隐藏，首刷由 DurBarUpdate 接管（位置 / 尺寸 / 颜色都由它统一写）。
-- 返回彩条控件是否建成功；个别引擎能力缺失时调用方照常刷新即可，
-- DurBarUpdate 对不存在的控件会直接跳过，不会报错。
function __MCF_SCOPE.UI.DurBarBuild(parent, fillName, bgName, w, h)
    if type(AddSpriteControl) ~= "function" then return false end
    w = math.max(4, math.floor(tonumber(w) or 16))
    h = math.max(4, math.floor(tonumber(h) or 16))
-- 与 DurBarUpdate 同一套比例：条厚 = h/8 再缩减 1px（最低 1px）
    local insetX = math.max(1, math.floor(w / 16))
    local insetY = math.max(1, math.floor(h / 16))
    local barH = math.max(1, math.floor(h / 8) - 1)
    local anchor = __MCF_SCOPE.ANCHORS.top_left
    MCF_Invoke(AddSpriteControl, parent, bgName, "MCFP_TIP_SOLID", anchor,
        { x = 1, y = barH, z = 0 }, { x = insetX, y = h - barH - insetY, z = 0 }, false)
    MCF_Invoke(AddSpriteControl, parent, fillName, "MCFP_TIP_SOLID", anchor,
        { x = 1, y = barH, z = 0 }, { x = insetX, y = h - barH - insetY, z = 0.1 }, false)
    if type(ShowControl) == "function" then
        if __MCF_SCOPE.ExistsControl(parent, bgName) then
            MCF_Invoke(ShowControl, parent, bgName, false)
        end
        if __MCF_SCOPE.ExistsControl(parent, fillName) then
            MCF_Invoke(ShowControl, parent, fillName, false)
        end
    end
    return __MCF_SCOPE.ExistsControl(parent, fillName)
end
-- 人物必须同时满足：表对象、未 Destroy、没标 dead、血量 > 0、仍在 State.byId 里。
function __MCF_SCOPE.ActorAlive(actor)
    if type(actor) ~= "table" then return false end
    if type(MCFActors) == "table" and type(MCFActors.IsAlive) == "function" then
        local ok, alive = MCF_Invoke(MCFActors.IsAlive, actor)
        if ok then return alive == true end
    end
    return actor.dead ~= true and actor.alive ~= false
end
-- 控件树创建 / 删除
function __MCF_SCOPE.DeleteOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, parent, name)
        if ok and not exists then return end
    end
    MCF_Invoke(DeleteControl, parent, name)
end
function __MCF_SCOPE.ActorKey(actor)
    if type(actor) ~= "table" then return nil end
    return actor.playerId or actor.id
end
-- 面板当前是不是这个人物 / 这个玩家编号的。用于避免“给 B 加物品却刷了 A 的面板”。
function __MCF_SCOPE.UI.IsShowing(actor)
    if not __MCF_SCOPE.UI.visible or type(actor) ~= "table" then return false end
    if __MCF_SCOPE.UI.actorId ~= nil and actor.id == __MCF_SCOPE.UI.actorId then return true end
    local key = __MCF_SCOPE.ActorKey(actor)
    return key ~= nil and __MCF_SCOPE.UI.playerKey ~= nil and key == __MCF_SCOPE.UI.playerKey
end
function __MCF_SCOPE.UI.Close()
    __MCF_SCOPE.UI.rightHeld = false
    __MCF_SCOPE.UI.rightMode = nil
    __MCF_SCOPE.UI.splitPressPending = false
    __MCF_SCOPE.UI.paintDone = nil
    __MCF_SCOPE.UI.paintCellDone = nil
-- 面板没了，Shift 批量转移拖动必须结束：否则左键还按着时拖动状态
-- 残留，下次随便一拖又把物品搬走（且 visited 表还是上次的）。
-- leftHeld / dragArmed / pressConsumed 一起清：面板都关了，
-- "左键还按着"这个事实也不该再影响下一次打开。
    __MCF_SCOPE.UI.leftHeld = false
    -- [Codex 2026-11-20] Discard any deferred left-click when closing the panel.
    __MCF_SCOPE.UI.leftSplitSlot = nil
    __MCF_SCOPE.UI.dragArmed = false
    __MCF_SCOPE.UI.pressConsumed = false
    __MCF_SCOPE.UI.ResetShiftDrag()
-- Shift+右键"平均分配"拖动同理：面板一关就作废，零头交给 CleanupAux 处理
    if __MCF_SCOPE.UI.EndDragSplit ~= nil then
        __MCF_SCOPE.UI.EndDragSplit()
    end
    __MCF_SCOPE.UI.splitSession = nil
    __MCF_SCOPE.UI.rightSlot = nil
    local acquired = false
    local result = __MCF_SCOPE.RunScreen(function()  -- 处理背包界面中的回调逻辑 result为结果
        if __MCF_SCOPE.UI.closing then return true end
        __MCF_SCOPE.UI.closing = true
        acquired = true
-- 控件坐标系是脚本级全局状态；背包控件全部建在 FRAME_SCREEN。
        MCF_Invoke(__MCF_SCOPE.UI.ReturnCraftCells, nil)
-- 关面板不能把物品弄丢：处理鼠标上拿着的那一摞。
        if type(__MCF_SCOPE.UI.CleanupAux) == "function" then
            MCF_Invoke(__MCF_SCOPE.UI.CleanupAux)
        end
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.SCREEN_PROBE)
-- 没建过 / 已经删干净：不要每次换局都空跑 70 多次引擎调用。
        if not __MCF_SCOPE.UI.built and not __MCF_SCOPE.UI.visible and not __MCF_SCOPE.Exists() then
            __MCF_SCOPE.UI.actorId = nil
            __MCF_SCOPE.UI.playerKey = nil
            __MCF_SCOPE.UI.ResetCache()
            __MCF_SCOPE.UI.closing = false
            return true
        end
        local slots = __MCF_SCOPE.UI.settings.slotCount or 0
        for i = 1, slots do
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ITEM_PREFIX .. i, __MCF_SCOPE.COUNT_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ITEM_PREFIX .. i)
-- 兜底：万一某个引擎版本没按父控件挂数量文字，也从根节点清一次。
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.COUNT_PREFIX .. i)
-- 耐久条（彩条 + 灰底）跟着图标删，根节点再兜一遍底。
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ITEM_PREFIX .. i, __MCF_SCOPE.BAR_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BAR_PREFIX .. i)
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ITEM_PREFIX .. i, __MCF_SCOPE.BARBG_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BARBG_PREFIX .. i)
        end
-- 护具槽（4 个）：图标 + 各自的耐久条一起清。
        for i = 1, __MCF_SCOPE.ARMOR_CELLS do
            local akey = "armor" .. tostring(i)
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ARMOR_ICON .. tostring(i), __MCF_SCOPE.BAR_PREFIX .. akey)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BAR_PREFIX .. akey)
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ARMOR_ICON .. tostring(i), __MCF_SCOPE.BARBG_PREFIX .. akey)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BARBG_PREFIX .. akey)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ARMOR_ICON .. tostring(i))
        end
-- 副手槽（1 个）
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.OFFHAND_ICON, __MCF_SCOPE.COUNT_PREFIX .. "offhand")
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.OFFHAND_ICON)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CRAFT_RESULT)
        for i = 1, __MCF_SCOPE.CRAFT_CELLS do
            local name = __MCF_SCOPE.CRAFT_ICON .. tostring(i)
            __MCF_SCOPE.DeleteOne(name, __MCF_SCOPE.COUNT_PREFIX .. "craft" .. tostring(i))
            __MCF_SCOPE.DeleteOne("", name)
        end
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.TITLE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ROOT)
        __MCF_SCOPE.UI.built = false
        __MCF_SCOPE.UI.visible = false
        __MCF_SCOPE.UI.actorId = nil
        __MCF_SCOPE.UI.playerKey = nil
        __MCF_SCOPE.UI.ResetCache()
        __MCF_SCOPE.UI.closing = false
        return true
    end)
-- RunScreen 内部出错时也要解除 closing，避免 UI 永久认为自己在关闭。
-- 只有真正拿到 guard 的这一层才能解除，否则内层递归 Close 会提前放锁。
    if acquired then __MCF_SCOPE.UI.closing = false end
-- 以前这里会 Destroy 一次快捷栏，好让它在关闭后重建。
-- 现在快捷栏在面板开着时根本不销毁（见 hotbar/02_render.lua 的 OnFrame），
-- 再拆一次只会让工具栏闪一下重建，所以这段撤掉。
-- 背包关了：把镜头控制权还回去（如果工作台/熔炉还开着，uistate 会自己保留）
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.Release) == "function" then
        MCF_Invoke(MCFPlayers.UIState.Release, "inventory")
    end
    return result
end
function __MCF_SCOPE.UI.Reset()
    return __MCF_SCOPE.UI.Close()
end
function __MCF_SCOPE.AddBackground()
    local s = __MCF_SCOPE.UI.settings
    local bg = s.backgroundSprite
    if bg == nil then
        bg = "MCFP_INV_BG_" .. tostring(s.backgroundScale)
    end
    local ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, bg, ANCHOR_TOP_LEFT,
        { x = s.width, y = s.height, z = 0 },
        { x = s.x, y = s.y, z = s.backgroundZ }, false)
    if ok and __MCF_SCOPE.Exists() then return true end
-- 1x/3x/4x 精灵没注册时的兜底：用 2x 背景拉伸。
    ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, "MCFP_INV_BG", ANCHOR_TOP_LEFT,
        { x = s.width, y = s.height, z = 0 },
        { x = s.x, y = s.y, z = s.backgroundZ }, false)
    return ok and __MCF_SCOPE.Exists()
end
-- 创建整棵控件树。只在 UI.Show 里对“存活人物”调用。
