-- layout：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
-- player/ui.lua —— 背包 / 快捷栏界面
MCFPlayers = MCFPlayers or {}
__MCF_SCOPE.P = MCFPlayers
__MCF_SCOPE.UI = {}
__MCF_SCOPE.P.UI = __MCF_SCOPE.UI
-- 日志出口（本组：背包 / JEI / 村民商店共用）
-- "log 一直刷 MCFP 消息，改成 toFile 向文件内输出"。
-- 提示框每帧重建，tip place / panel widened / inventory 这些诊断原先走**裸 Log**，
-- 会直接刷控制台（裸 Log 只有被 scripts/log.lua 的分级补丁接管的那个环境才
-- 自动降为只落盘；本环境的调用点一律显式走下面两个出口，别再写裸 Log）。
-- 口径与 hotbar / workbench / vitals 各组完全一致：
-- SubLog 普通诊断（走分级：默认也只落盘，白名单才上屏）
-- SubLogFile 高频诊断：**只写 log.txt，绝不刷控制台**
function __MCF_SCOPE.SubLog(msg)
    local text = tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.Players] ", text)
        return
    end
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Players] " .. text)
    end
end
-- 只落盘：MCFLog.Write 第三参 true = 写文件；日志器缺失时退回引擎 LogToFile。
-- 两个出口都拿不到 = 这条诊断丢掉（宁可不打，也不刷玩家控制台）。
function __MCF_SCOPE.SubLogFile(msg)
    local text = tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.Players] ", text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] " .. text)
    end
end
__MCF_SCOPE.ROOT = "MCFP_INV_PANEL"
__MCF_SCOPE.TITLE = "MCFP_INV_TITLE"
__MCF_SCOPE.ITEM_PREFIX = "MCFP_INV_ITEM_"
__MCF_SCOPE.COUNT_PREFIX = "MCFP_INV_COUNT_"
-- 耐久条控件名前缀：彩条 / 灰底各一条，挂在对应图标控件下面。
-- key 与 lastSprite 账本同一套：主背包格 = 槽号，护具槽 = "armorN"。
__MCF_SCOPE.BAR_PREFIX = "MCFP_INV_BAR_"
__MCF_SCOPE.BARBG_PREFIX = "MCFP_INV_BARBG_"
__MCF_SCOPE.TIP = "MCFP_INV_TIP"
__MCF_SCOPE.TIP_TEXT = "MCFP_INV_TIP_TEXT"
__MCF_SCOPE.HOVER = "MCFP_INV_HOVER"
__MCF_SCOPE.CURSOR = "MCFP_INV_CURSOR"
__MCF_SCOPE.CURSOR_COUNT = "MCFP_INV_CURSOR_COUNT"
__MCF_SCOPE.SCREEN_PROBE = "MCFP_INV_SCREEN_PROBE"
-- 背包贴图自带的 2x2 合成格 + 结果槽（坐标从 inventory.png 量出来的）
__MCF_SCOPE.CRAFT_ICON = "MCFP_INV_CRAFT_"
__MCF_SCOPE.CRAFT_RESULT = "MCFP_INV_CRAFT_RESULT"
-- 合成格数量（2x2）
__MCF_SCOPE.CRAFT_CELLS = 4
-- 护具槽（4 个）：只有穿上才有模型 / 遮罩
__MCF_SCOPE.ARMOR_ICON = "MCFP_INV_ARMOR_"
__MCF_SCOPE.ARMOR_CELLS = 4
-- 副手槽（1 个）：图标控件名（数量文字挂它下面）
__MCF_SCOPE.OFFHAND_ICON = "MCFP_INV_OFFHAND"
-- 兜底布局。单位 = 原版 GUI 像素（176x166）。
-- config.lua 里 Settings.Inventory 的同名字段会覆盖这里。
__MCF_SCOPE.DEFAULTS = {
-- 贴图与屏幕位置
    atlasWidth = 176,  -- inventory.png 的原版宽度（不要改，除非换贴图）
    atlasHeight = 166,  -- inventory.png 的原版高度
    scale = 2,  -- 整数倍贴图：1 / 2 / 3 / 4
    x = 350,  -- 面板左上角屏幕 x（右移 50）
    y = 75,  -- 面板左上角屏幕 y
    anchorJEI = false,  -- false = 背包按下面的 x/y 固定摆位（默认）；true = 背包右缘贴住 JEI 面板左缘
    jeiGap = 14,  -- 仅 anchorJEI=true 时生效：背包右缘与 JEI 面板左缘的间隙（屏幕像素）
    width = nil,  -- 显式宽度；nil = atlasWidth * scale
    height = nil,  -- 显式高度；nil = 按贴图比例算
    backgroundSprite = nil,  -- 显式背景精灵名；nil = 按最接近的倍率自动选
    backgroundZ = 0,
-- 主背包（3x9）与快捷栏（9）
    columns = 9,
    rows = 3,
    hotbarSlots = 9,
-- 护具槽：4 个竖排（头盔 / 胸甲 / 护腿 / 靴子），默认摆在背包左侧那块空处
    armorSlots = true,
    armorOriginX = 30,
    armorOriginY = 8,
-- 副手槽：1 个，摆进玩家模型右下角的小格（图标左上角，原版像素）
    offhandSlots = true,
    offhandOriginX = 77,
    offhandOriginY = 62,
-- 槽位原点（原版像素）与间距
    mainOriginX = 8,
    mainOriginY = 84,
    hotbarOriginX = 8,
    hotbarOriginY = 142,
    stepX = 18,
    stepY = 18,
    slotOffsetX = 0,  -- 所有槽位的整体微调
    slotOffsetY = 0,
-- 物品图标：16x16 贴图正好等于槽格内芯（原版 18x18 格 = 1px 边框 + 16x16 内芯）
    iconSize = 16,
    iconOffsetX = 0,
    iconOffsetY = 0,
    iconZ = 2,
    frameInset = 1,
-- 2x2 合成格 + 结果槽：坐标 = **内芯左上角**，实测自 inventory_1x.png。
    craftCells = {
        { x = 98,  y = 18 },
        { x = 116, y = 18 },
        { x = 98,  y = 36 },
        { x = 116, y = 36 },
    },
    craftResult = { x = 154, y = 28 },
    craftResultPad = 0,
    craftOffsetX = 0,
    craftOffsetY = 0,
-- 数量文字：默认钉在图标右下角，偏移从右下角往内算
    countAnchor = "bottom_right",
    countOffsetX = 2,
    countOffsetY = 1,
    countStyle = "Normal",
    countZ = 3,
    title = "",
    titleAnchor = "top_center",
    titleOffsetX = 0,
    titleOffsetY = 4,
    titleStyle = "Heading",
-- 空槽 / 未知物品的替代精灵
    emptyItemSprite = "MCFP_EMPTY",
    missingItemSprite = "MCF_GRID_TEX",
-- 逐格微调：{ [槽号] = { dx = 原版像素, dy = 原版像素 } }
    slotTweaks = {},
-- 交互：悬停提示 / 拖动物品
    showTooltips = true,
    tooltipWidth = 300,  -- 提示框最大宽度（内容更窄时自动收窄）
    tooltipMinWidth = 128,  -- 最小宽度，太窄会让标题挤成两行
    tooltipHeight = 84,  -- 兜底高度（正常按行数算出来）
    tooltipOffsetX = 16,  -- 提示框相对鼠标的偏移
    tooltipOffsetY = 16,
    tooltipPaddingX = 9,  -- 文字在提示框内的内缩
    tooltipPaddingY = 7,
    tooltipLineHeight = 16,  -- 单行行高（和 Normal 的 12px 字配套）
    tooltipLineGap = 3,  -- 分段之间的额外行距
    tooltipSprite = "MCFP_SLOT",  -- 兼容字段：纯色底板缺失时的兜底贴图
-- 样式：用 "Normal"。中文在 Normal（dnk 字体）里一定有字形；
-- "Fine"（tips 字体）对中文不一定有字，会退化成"有黑框、没文字"。
    tooltipStyle = "Normal",  -- 正文样式
    tooltipTitleStyle = "Normal",  -- 标题样式
-- 层级：HUD 的层数有限，z 写 90 会被并到最上层，结果文字被底板压住。
-- 底板与文字差 1 层即可（04_tooltip 里文字用 tooltipZ + 1）。
    tooltipZ = 10,
    tooltipHint = "左键拿起 / 右键拖动逐个放（Shift 平分）",
-- 贴边处理：true = 右边放不下（或按格子列判定第 5~9 列）时，框贴到鼠标**左边**展开；
-- false = 永远贴鼠标右边（右侧溢出也不翻）。
-- 注意：翻方向**只改坐标**，底板锚点恒为 ANCHOR_TOP_LEFT。引擎创建子控件时拿
-- 父控件的锚点当坐标原点，改底板锚点会把文字整体推出框外（黑框在左、字在右）。
    tooltipRightAnchor = true,
-- 提示框配色（数组 = { R, G, B, A }）
-- 照原版做成"黑色信息栏"：黑底 + 一圈深灰描边，
-- 文字靠颜色分层（标题白 / 正文浅灰 / 提示中灰），字号统一小一号。
    tooltipBgColour = { 8, 8, 10, 235 },  -- 底板
    tooltipBorderColour = { 72, 72, 84, 255 },  -- 1px 描边
    tooltipTitleColour = { 255, 255, 255, 255 },
    tooltipSubColour = { 150, 150, 158, 255 },
    tooltipTextColour = { 205, 205, 210, 255 },
    tooltipAttrColour = { 150, 200, 255, 255 },  -- 工具/护具属性行
    tooltipWornColour = { 130, 220, 150, 255 },
    tooltipHintColour = { 140, 140, 148, 255 },
    screenWidth = 1920,  -- 提示框贴边翻转用的屏幕尺寸
    screenHeight = 1080,
    showHover = true,
-- 悬停框精灵：写成 MCFP_HOTBAR_SEL 时按 UI 缩放自动换成 MCFP_HOVER_<scale>
-- （和格子同尺寸的白框）；写别的名字则原样使用。
    hoverSprite = "MCFP_HOTBAR_SEL",
-- 必须高于 itemIcon 的 iconZ（2），否则边框会被图标盖住 = "悬停没边框"
    hoverZ = 5,
    cursorOffsetX = 8,  -- 鼠标上拿着的那摞物品的偏移
    cursorOffsetY = 8,
    cursorZ = 100,
    itemLabels = {},
}
-- 字符串锚点 -> 引擎常量。用数字兜底，避免 ANCHOR_* 被别的东西覆盖。
__MCF_SCOPE.ANCHORS = {
    top_left = 0,
    top_center = 1,
    left_center = 2,
    right_center = 3,
    bottom_center = 4,
    bottom_left = 5,
    bottom_right = 6,
    top_right = 7,
    center_center = 8,
}
function __MCF_SCOPE.ToAnchor(value, fallback)
    if type(value) == "number" then return value end
    if type(value) == "string" then
        local key = value:lower()
        local found = __MCF_SCOPE.ANCHORS[key]
        if found == nil then
-- 也接受 "ANCHOR_BOTTOM_RIGHT" 这种写法
            found = __MCF_SCOPE.ANCHORS[key:gsub("^anchor_", "")]
        end
        if found ~= nil then return found end
    end
    return fallback
end
-- 把 (offsetX, offsetY) 按锚点换算成相对父控件左上角的 pos。
-- top_left 一般直接在左上角加偏移；top_center 先取宽度一半再偏移；
-- bottom_right 从右下角往内缩。标题 / 数量文字都用它，避免“锚点和坐标各算各的”。
function __MCF_SCOPE.AnchorPos(anchor, width, height, offsetX, offsetY)
    local x, y
    if anchor == 0 or anchor == 2 or anchor == 5 then  -- 左
        x = offsetX
    elseif anchor == 3 or anchor == 6 or anchor == 7 then  -- 右
        x = width - offsetX
    else  -- 水平居中
        x = width * 0.5 + offsetX
    end
    if anchor == 0 or anchor == 1 or anchor == 7 then  -- 上
        y = offsetY
    elseif anchor == 4 or anchor == 5 or anchor == 6 then  -- 下
        y = height - offsetY
    else  -- 垂直居中
        y = height * 0.5 + offsetY
    end
    return x, y
end
function __MCF_SCOPE.Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
function __MCF_SCOPE.Int(value, fallback, minValue, maxValue)
    local n = __MCF_SCOPE.Num(value, fallback, minValue, maxValue)
    if n >= 0 then return math.floor(n + 0.5) end
    return math.floor(n - 0.5)
end
-- 字符串配置：类型不对 / 空串时退回兜底；title 允许空串（= 不显示标题）。
function __MCF_SCOPE.TextValue(value, fallback, allowEmpty)
    if type(value) ~= "string" then return fallback end
    if not allowEmpty and value == "" then return fallback end
    return value
end
function __MCF_SCOPE.Bool(value, fallback)
    if type(value) == "boolean" then return value end
    return fallback
end
-- 颜色
-- 配置里写成 { R, G, B, A } 或 { R, G, B }（A 缺省 255）。
function __MCF_SCOPE.ToColour(r, g, b, a)  -- 真正下发给 SetControlColour 时才用 ToColour() 转成引擎对象。
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
    end
    return { r, g, b, a }
end
-- 归一化成 {r,g,b,a} 数组；非法值退回 fallback 数组。
function __MCF_SCOPE.ColourValue(value, fallback)
    local function fromTable(t)
        if type(t) ~= "table" then return nil end
        local r = tonumber(t[1] or t.r)
        local g = tonumber(t[2] or t.g)
        local b = tonumber(t[3] or t.b)
        local a = tonumber(t[4] or t.a) or 255
        if r == nil or g == nil or b == nil then return nil end
        return { math.floor(r), math.floor(g), math.floor(b), math.floor(a) }
    end
    return fromTable(value) or fromTable(fallback) or { 255, 255, 255, 255 }
end
function __MCF_SCOPE.SetColour(parent, name, colour)
    if type(SetControlColour) ~= "function" or type(colour) ~= "table" then return false end
    local col = __MCF_SCOPE.ToColour(colour[1] or 255, colour[2] or 255, colour[3] or 255, colour[4] or 255)
    local ok = MCF_Invoke(SetControlColour, parent, name, col)
    return ok == true
end
function __MCF_SCOPE.Exists()
    return type(ControlExists) == "function" and ControlExists("", __MCF_SCOPE.ROOT)
end
function __MCF_SCOPE.ExistsControl(parent, name)
    return type(ControlExists) == "function" and ControlExists(parent, name)
end
-- 控件坐标系是全局状态：进背包 UI 前切到 FRAME_SCREEN，做完必须还原。
function __MCF_SCOPE.RunScreen(fn)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then
        if type(Log) == "function" then
            MCF_Invoke(Log, "[MCF.Players] inventory UI failed: " .. tostring(results[2]))
        end
        return nil
    end
    return unpack(results, 2)
end
-- 布局写进这张表；外部只读 UI.settings 也能拿到最终像素值。
__MCF_SCOPE.UI.settings = {}
for k, v in pairs(__MCF_SCOPE.DEFAULTS) do __MCF_SCOPE.UI.settings[k] = v end
__MCF_SCOPE.UI.settings.slotTweaks = {}
__MCF_SCOPE.UI.settings.width = __MCF_SCOPE.DEFAULTS.atlasWidth * __MCF_SCOPE.DEFAULTS.scale
__MCF_SCOPE.UI.settings.height = __MCF_SCOPE.DEFAULTS.atlasHeight * __MCF_SCOPE.DEFAULTS.scale
__MCF_SCOPE.UI.settings.mainCount = __MCF_SCOPE.DEFAULTS.columns * __MCF_SCOPE.DEFAULTS.rows
__MCF_SCOPE.UI.settings.slotCount = __MCF_SCOPE.UI.settings.mainCount + __MCF_SCOPE.DEFAULTS.hotbarSlots
__MCF_SCOPE.UI.settings.backgroundScale = __MCF_SCOPE.DEFAULTS.scale
__MCF_SCOPE.UI.settings.countAnchor = __MCF_SCOPE.ANCHORS.bottom_right
__MCF_SCOPE.UI.settings.titleAnchor = __MCF_SCOPE.ANCHORS.top_center
__MCF_SCOPE.UI.visible = false
__MCF_SCOPE.UI.built = false
__MCF_SCOPE.UI.itemSprites = {}
__MCF_SCOPE.UI.itemLabels = {}
__MCF_SCOPE.UI.itemDescriptions = {}
__MCF_SCOPE.UI.lastSprite = {}
__MCF_SCOPE.UI.lastText = {}
-- 耐久条刷新账本：key 与 lastSprite 同一套（主背包格 = 槽号，护具槽 = "armorN"），
-- 值 = "hidden" 或剩余比例的百分数，变了才动控件。
__MCF_SCOPE.UI.lastBars = {}
__MCF_SCOPE.UI.actorId = nil  -- 当前面板正在显示哪个人物
__MCF_SCOPE.UI.playerKey = nil  -- 对应的稳定玩家编号（actor.playerId 或 actor.id）
__MCF_SCOPE.UI.cursor = nil  -- 鼠标上拿着的那一摞：{ item=, count= }
__MCF_SCOPE.UI.cursorSprite = nil
__MCF_SCOPE.UI.cursorText = nil
__MCF_SCOPE.UI.hoverSlot = nil
__MCF_SCOPE.UI.tipText = nil
-- 悬停提示的分行状态：当前内容签名 / 行数 / 底板尺寸
__MCF_SCOPE.UI.tipKey = nil
-- 当前提示框的锚点：**恒为 ANCHOR_TOP_LEFT**，这里只作为"重建判定"的记账字段保留。
-- 往左展开是靠坐标算的（左缘 = 鼠标 x - 偏移 - 框宽），不是靠换锚点 ——
-- 换锚点会让引擎拿底板右上角当子控件原点，文字整体被推出框外。
__MCF_SCOPE.UI.tipAnchor = nil
__MCF_SCOPE.UI.tipLineCount = 0
__MCF_SCOPE.UI.tipW = 0
__MCF_SCOPE.UI.tipH = 0
__MCF_SCOPE.UI.closing = false
-- 2x2 合成格：本机渲染缓存（权威数据在 P 的 craftSlots 里）
__MCF_SCOPE.UI.craftCells = {}
-- 上一帧提交给功能模块的合成表签名 / 匹配结果（避免每帧跨模组查询）
__MCF_SCOPE.UI.craftSignature = ""
__MCF_SCOPE.UI.craftMatched = nil
-- 本地改过、还没广播的背包格子（关闭面板时补发）
__MCF_SCOPE.UI.dirtySlots = {}
-- 右键拖动 / 双击的临时状态
__MCF_SCOPE.UI.rightHeld = false
-- "paint" = 逐格放 1 个（默认）/ "split" = 平分（按住 Shift）。
-- 只是旧状态兜底：真正的分流在 UI.RightDragAt 里按每帧的 Shift 现判。
__MCF_SCOPE.UI.rightMode = nil
-- 右键按下为了"等拖动"没有立刻放 1 个：松手时一格都没划到就补一次普通右键
__MCF_SCOPE.UI.splitPressPending = false
__MCF_SCOPE.UI.paintDone = nil
__MCF_SCOPE.UI.lastClickSlot = nil
__MCF_SCOPE.UI.lastClickTime = nil
__MCF_SCOPE.UI.dropSeq = 0
__MCF_SCOPE.UI.leftHeld = false
__MCF_SCOPE.UI.dragArmed = false
__MCF_SCOPE.UI.pressConsumed = false
__MCF_SCOPE.UI.shiftHeld = false
__MCF_SCOPE.UI.shiftDone = nil
-- 右键拖动"平均分配"（按住 Shift）的进行状态（见 06b_drag_split.lua 的 SplitBegin/SplitHover/SplitRelease）
__MCF_SCOPE.UI.splitSession = nil
__MCF_SCOPE.UI.rightSlot = nil
__MCF_SCOPE.UI.splitDistributed = false
__MCF_SCOPE.UI.splitPressPending = false
-- 背包是否真的开着：visible 标记可能和控件不同步（引擎清控件后标记还在），
-- 所以这里两个都看，控件没了就当没开。
function __MCF_SCOPE.UI.IsOpen()
    if not __MCF_SCOPE.UI.visible then return false end
    return __MCF_SCOPE.Exists()
end
function __MCF_SCOPE.UI.ResetCache()
    __MCF_SCOPE.UI.lastSprite = {}
    __MCF_SCOPE.UI.lastText = {}
    __MCF_SCOPE.UI.lastBars = {}
    __MCF_SCOPE.UI.lastGlints = {}
    __MCF_SCOPE.UI.glintClock = 0
    __MCF_SCOPE.UI.glintCounter = 0
    __MCF_SCOPE.UI.craftSignature = ""
end
-- 结束 / 复位 Shift 批量转移拖动。三个结束条件共用：
-- 左键松开（HandleMouse 收到 mouse left up）、Shift 松开（OnFrame 发现
-- shiftDown 变了）、面板关闭（UI.Close）。
-- visited 表必须一起清掉：它是"本次拖动"的局部状态，不是跨拖动持久的。
function __MCF_SCOPE.UI.ResetShiftDrag()
    __MCF_SCOPE.UI.shiftHeld = false
    __MCF_SCOPE.UI.shiftDone = nil
-- 轨迹上一帧坐标也要清：残留会让下一次拖动的第一帧从旧位置拉直线
    __MCF_SCOPE.UI.shiftMx = nil
    __MCF_SCOPE.UI.shiftMy = nil
end
-- 配置合并
-- 参数：
-- inv = config.lua 的 Settings.Inventory（新版详细布局，优先）
