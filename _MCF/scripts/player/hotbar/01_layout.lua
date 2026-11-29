-- layout：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.hotbar -- 本机模块上下文
-- player/hotbar.lua —— 常驻底部快捷栏（数字键 1..9）
MCFPlayers = MCFPlayers or {}
__MCF_SCOPE.P = MCFPlayers
__MCF_SCOPE.UI = __MCF_SCOPE.P.UI
if __MCF_SCOPE.UI == nil then return end
__MCF_SCOPE.Hotbar = {}
__MCF_SCOPE.UI.Hotbar = __MCF_SCOPE.Hotbar
__MCF_SCOPE.ROOT = "MCFP_HOTBAR_ROOT"
__MCF_SCOPE.SELECT = "MCFP_HOTBAR_SELECT"
__MCF_SCOPE.ICON_PREFIX = "MCFP_HOTBAR_ICON_"
__MCF_SCOPE.COUNT_PREFIX = "MCFP_HOTBAR_COUNT_"
-- 耐久条：每格一对控件 —— 彩条（剩余比例定宽 + 红黄绿渐变）叠在灰色垫条上，
-- 灰底表示耐久上限（MC 原版画法）；绘制统一走 UI.DurBarUpdate / UI.DurBarBuild。
__MCF_SCOPE.BAR_PREFIX = "MCFP_HOTBAR_BAR_"
__MCF_SCOPE.BAR_BG_PREFIX = "MCFP_HOTBAR_BARBG_"
-- 滚轮模式提示牌：放在工具栏右侧，点一下切换 缩放 / 选格
__MCF_SCOPE.MODE_ROOT = "MCFP_HOTBAR_MODE"
__MCF_SCOPE.MODE_TEXT = "MCFP_HOTBAR_MODE_TXT"
-- 屏幕尺寸探针（右下角 1x1 透明控件），命中测试兜底用
__MCF_SCOPE.PROBE = "MCFP_HOTBAR_PROBE"
-- 鼠标悬停的半透明遮罩：跟着鼠标高亮当前指向的格子
__MCF_SCOPE.HOVER = "MCFP_HOTBAR_HOVER"
__MCF_SCOPE.HOVER_ALPHA = 40
-- 点击判定的容错边距：格子/文字外再放宽这么多像素，点偏一点也算命中
__MCF_SCOPE.HIT_PAD = 8
-- 隐形按钮：点击交给引擎的按钮事件（OnControlActivated）。
__MCF_SCOPE.BTN_PREFIX = "MCFP_HOTBAR_BTN_"
__MCF_SCOPE.BTN_MODE = "MCFP_HOTBAR_BTN_MODE"
__MCF_SCOPE.BTN_MODE_ID = 100
__MCF_SCOPE.BUTTON_STYLE = "Normal"
-- 锚点一律读引擎自己的全局常量（ANCHOR_TOP_LEFT 等），不自己写数字。
function __MCF_SCOPE.Anchor(name, fallback)
    local value = _G[name]
    if type(value) == "number" then return value end
    return fallback
end
__MCF_SCOPE.ANCHOR_TL = __MCF_SCOPE.Anchor("ANCHOR_TOP_LEFT", 0)
__MCF_SCOPE.ANCHOR_BC = __MCF_SCOPE.Anchor("ANCHOR_BOTTOM_CENTER", 4)
__MCF_SCOPE.ANCHOR_BR = __MCF_SCOPE.Anchor("ANCHOR_BOTTOM_RIGHT", 6)
__MCF_SCOPE.ANCHOR_CC = __MCF_SCOPE.Anchor("ANCHOR_CENTER_CENTER", 8)
-- 字符串锚点 -> 引擎常量
__MCF_SCOPE.ANCHORS = {
    top_left = __MCF_SCOPE.ANCHOR_TL,
    top_center = __MCF_SCOPE.Anchor("ANCHOR_TOP_CENTER", 1),
    left_center = __MCF_SCOPE.Anchor("ANCHOR_LEFT_CENTER", 2),
    right_center = __MCF_SCOPE.Anchor("ANCHOR_RIGHT_CENTER", 3),
    bottom_center = __MCF_SCOPE.ANCHOR_BC,
    bottom_left = __MCF_SCOPE.Anchor("ANCHOR_BOTTOM_LEFT", 5),
    bottom_right = __MCF_SCOPE.ANCHOR_BR,
    top_right = __MCF_SCOPE.Anchor("ANCHOR_TOP_RIGHT", 7),
    center_center = __MCF_SCOPE.Anchor("ANCHOR_CENTER_CENTER", 8),
}
function __MCF_SCOPE.ToAnchor(value, fallback)
    if type(value) == "number" then return value end
    if type(value) == "string" then
        local found = __MCF_SCOPE.ANCHORS[value:lower()]
        if found == nil then found = __MCF_SCOPE.ANCHORS[value:lower():gsub("^anchor_", "")] end
        if found ~= nil then return found end
    end
    return fallback
end
__MCF_SCOPE.DEFAULTS = {
    enabled = true,
    slots = 9,
    scale = 2,
    x = nil,
    y = nil,
    bottomMargin = 18,
    backgroundSprite = "MCFP_HOTBAR",
    selectionSprite = "MCFP_HOTBAR_SEL",
    emptySprite = "MCFP_EMPTY",
    missingSprite = "MCF_GRID_TEX",
    countAnchor = "bottom_right",
    countOffsetX = 4,
    countOffsetY = 2,
    countStyle = "Normal",
    countZ = 3,
    selectionZ = 1,
    iconZ = 2,
    modeZ = 4,
    screenWidth = 1920,
    screenHeight = 1080,
-- 滚轮模式："zoom" = 滚轮缩放视角（默认），"select" = 滚轮切快捷栏。
-- V 键切换（热键一览里有），点右边文字也能切换。
    wheelMode = "zoom",
}
__MCF_SCOPE.Hotbar.settings = __MCF_SCOPE.DEFAULTS
__MCF_SCOPE.Hotbar.built = false
__MCF_SCOPE.Hotbar.actor = nil
__MCF_SCOPE.Hotbar.actorId = nil
__MCF_SCOPE.Hotbar.selected = 1
__MCF_SCOPE.Hotbar.selectedBy = {}
__MCF_SCOPE.Hotbar.lastSprites = {}
__MCF_SCOPE.Hotbar.lastTexts = {}
__MCF_SCOPE.Hotbar.frame = 0
__MCF_SCOPE.Hotbar.mode = nil  -- 由 ApplySettings 写入实际模式
function __MCF_SCOPE.SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Players] " .. tostring(msg))
    end
end
-- 每帧失败分支专用：平时静默、一坏就逐帧刷屏，只写 log.txt 不刷控制台
function __MCF_SCOPE.SubLogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] " .. tostring(msg))
    else
        __MCF_SCOPE.SubLog(msg)
    end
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
function __MCF_SCOPE.Bool(value, fallback)
    if type(value) == "boolean" then return value end
    return fallback
end
function __MCF_SCOPE.Text(value, fallback)
    if type(value) == "string" and value ~= "" then return value end
    return fallback
end
function __MCF_SCOPE.OptionalNum(value)
    local n = tonumber(value)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
    return n
end
-- 控件坐标系是全局状态，进出必须还原，否则会把掉落物/方块渲染切到屏幕坐标。
function __MCF_SCOPE.WithScreen(fn)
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
        __MCF_SCOPE.SubLogFile("hotbar failed: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
function __MCF_SCOPE.ExistsControl(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return false end
    return exists == true
end
function __MCF_SCOPE.DeleteOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    MCF_Invoke(DeleteControl, parent, name)
end
function __MCF_SCOPE.ActorKey(actor)
    if type(actor) ~= "table" then return nil end
    return actor.playerId or actor.id
end
function __MCF_SCOPE.IsAlive(actor)
    if type(actor) ~= "table" then return false end
    if type(MCFActors) == "table" and type(MCFActors.IsAlive) == "function" then
        local ok, alive = MCF_Invoke(MCFActors.IsAlive, actor)
        if ok then return alive == true end
    end
    return actor.dead ~= true and actor.alive ~= false
end
function __MCF_SCOPE.SetSprite(parent, name, sprite)
    if type(SetControlSpriteByParent) == "function" then
        local ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok then return true end
    end
    if type(SetControlSprite) == "function" then
        local ok = MCF_Invoke(SetControlSprite, name, sprite)
        if ok then return true end
    end
    return false
end
-- 物品图标表来自物品系统（_MCF_items）；每 10 帧刷新一次，成本很低。
function __MCF_SCOPE.SyncItemSprites()
    if type(mcf_items_list) ~= "function" then return end
    local ok, ret = MCF_Invoke(mcf_items_list)
    if not ok then return end
    if type(ret) == "table" and ret.ok == false then return end
    if type(ret) == "table" and ret.data ~= nil then ret = ret.data end
    if type(ret) ~= "table" then return end
    for i = 1, #ret do
        local it = ret[i]
        if type(it) == "table" and type(it.item) == "string" then
-- 优先用等距小方块预览图标（blockIcon）
            local icon = it.blockIcon
            if type(icon) == "string" and icon ~= "" then
                __MCF_SCOPE.UI.itemSprites[it.item] = icon
            else
                __MCF_SCOPE.UI.itemSprites[it.item] = __MCF_SCOPE.Text(it.sprite, __MCF_SCOPE.Hotbar.settings.missingSprite)
            end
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
-- 几何：贴图是原版 182x22（hotbar.png）按 scale 整数倍放大。
-- 槽位间距原版 20 像素，图标 16 像素放在 18 像素的格子中间。
function __MCF_SCOPE.Geometry()
    local s = __MCF_SCOPE.Hotbar.settings
    local scale = s.scale
    return {
        scale = scale,
        width = 182 * scale,
        height = 22 * scale,
        pitch = 20 * scale,
        slotInset = scale,
        iconSize = 16 * scale,
        selectionW = 24 * scale,
        selectionH = 23 * scale,
    }
end
-- 布局脚本：和 SLK_Framework 的 SLKTankHUD 完全同一套做法。
function __MCF_SCOPE.ApplyLayout(name, xScript, yScript, wScript)
    if type(SetControlLayoutX) == "function" and xScript ~= nil then
        MCF_Invoke(SetControlLayoutX, "", name, xScript)
    end
    if type(SetControlLayoutY) == "function" and yScript ~= nil then
        MCF_Invoke(SetControlLayoutY, "", name, yScript)
    end
    if type(SetControlLayoutW) == "function" and wScript ~= nil then
        MCF_Invoke(SetControlLayoutW, "", name, wScript)
    end
    if type(EvaluateLayoutScript) == "function" then
        MCF_Invoke(EvaluateLayoutScript, "", name, true)
    end
end
-- 第 i 格左边界（相对根控件左上角）
function __MCF_SCOPE.SlotX(index, g)
    return (index - 1) * g.pitch + g.slotInset
end
-- 图标左边界：格子内部（18 格）居中放 16 格图标
function __MCF_SCOPE.IconX(index, g)
    return __MCF_SCOPE.SlotX(index, g) + g.slotInset + (18 * g.scale - g.iconSize) * 0.5
end
function __MCF_SCOPE.IconY(g)
    return g.slotInset + (18 * g.scale - g.iconSize) * 0.5
end
-- 选中框比格子大，往左上偏一点（和原版一致）
function __MCF_SCOPE.SelectionPos(index, g)
    return (index - 1) * g.pitch - 2 * g.scale, -2 * g.scale
end
-- 快捷栏第 i 格对应的背包槽号（默认 28..36）。
function __MCF_SCOPE.SlotIndexFor(i)
    local total = tonumber(__MCF_SCOPE.P.SLOT_COUNT) or 0
    if total < 1 then return nil end
    local base
    if type(__MCF_SCOPE.P.HotbarRange) == "function" then
        local first = __MCF_SCOPE.P.HotbarRange()
        base = first
    end
    if base == nil then
        if __MCF_SCOPE.UI.settings ~= nil and tonumber(__MCF_SCOPE.UI.settings.mainCount) ~= nil then
            base = math.floor(tonumber(__MCF_SCOPE.UI.settings.mainCount)) + 1
        else
            base = total - __MCF_SCOPE.Hotbar.settings.slots + 1
        end
    end
    if base < 1 then base = 1 end
    local slot = base + i - 1
    if slot > total then return nil end
    return slot
end
function __MCF_SCOPE.SelectedFor(actor)
    local key = __MCF_SCOPE.ActorKey(actor)
    local n = key ~= nil and __MCF_SCOPE.Hotbar.selectedBy[tostring(key)] or nil
-- 本地没有记录（重进 / 中途加入 / 换人）：以 data 里的 hotbarIndex 为准
    if n == nil and type(__MCF_SCOPE.P.HotbarIndex) == "function" then
        local ok, v = MCF_Invoke(__MCF_SCOPE.P.HotbarIndex, actor)
        if ok then n = v end
        if key ~= nil and n ~= nil then __MCF_SCOPE.Hotbar.selectedBy[tostring(key)] = n end
    end
    n = math.floor(tonumber(n) or __MCF_SCOPE.Hotbar.selected or 1)
    if n < 1 then n = 1 end
    if n > __MCF_SCOPE.Hotbar.settings.slots then n = __MCF_SCOPE.Hotbar.settings.slots end
    return n
end
-- 选中框是根控件的子控件，用相对坐标跟着快捷栏走。
function __MCF_SCOPE.Hotbar.MoveSelection(actor)
    local s = __MCF_SCOPE.Hotbar.settings
    local index = __MCF_SCOPE.SelectedFor(actor)
    __MCF_SCOPE.Hotbar.selected = index
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, __MCF_SCOPE.SELECT) then return false end
    local g = __MCF_SCOPE.Geometry()
    local x, y = __MCF_SCOPE.SelectionPos(index, g)
    return __MCF_SCOPE.WithScreen(function()
        if type(SetControlRelativePos) == "function" then
            local ok = MCF_Invoke(SetControlRelativePos, __MCF_SCOPE.ROOT, __MCF_SCOPE.SELECT,
                { x = x, y = y, z = s.selectionZ })
            if ok then return true end
        end
-- 老引擎上相对定位可能失败：退回"相对根控件"的绝对定位写法
        if type(SetControlAbsolutePos) == "function" then
            local ok2 = MCF_Invoke(SetControlAbsolutePos, __MCF_SCOPE.ROOT, __MCF_SCOPE.SELECT,
                { x = x, y = y, z = s.selectionZ })
            if ok2 then return true end
        end
        return false
    end)
end
function __MCF_SCOPE.Hotbar.Select(index)
    local n = math.floor(tonumber(index) or 0)
    if n < 1 or n > __MCF_SCOPE.Hotbar.settings.slots then return false end
    local prevName = __MCF_SCOPE.Hotbar.heldBlock
    local key = __MCF_SCOPE.ActorKey(__MCF_SCOPE.Hotbar.actor)
    if key ~= nil then __MCF_SCOPE.Hotbar.selectedBy[tostring(key)] = n end
    __MCF_SCOPE.Hotbar.selected = n
-- 手持索引记到人物身上，由 Update 里的 P.Save 落盘进 data
    if __MCF_SCOPE.Hotbar.actor ~= nil then __MCF_SCOPE.Hotbar.actor.hotbarIndex = n end
    local moved = false
    if __MCF_SCOPE.Hotbar.built then moved = __MCF_SCOPE.Hotbar.MoveSelection(__MCF_SCOPE.Hotbar.actor) end
    __MCF_SCOPE.Hotbar.SyncHeldBlock()
-- 装备钩子：切换选中格时先卸旧的再上新，外部模组可以挂 item.equip / item.unequip
    if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local nowName = __MCF_SCOPE.Hotbar.heldBlock
        if prevName ~= nowName then
            local actor = __MCF_SCOPE.Hotbar.actor
            if type(prevName) == "string" and prevName ~= "" then
                MCF_Invoke(MCFRegistry.EmitItem, "item.unequip", prevName, actor, {})
            end
            if type(nowName) == "string" and nowName ~= "" then
                MCF_Invoke(MCFRegistry.EmitItem, "item.equip", nowName, actor, {})
            end
        end
    end
    __MCF_SCOPE.SubLogFile(string.format("hotbar: select %d moved=%s", n, tostring(moved)))
    return true
end
-- 滚轮模式：缩放 / 选格
-- 工具栏右边的文字显示当前模式：
-- · "zoom" ：滚轮 = 放大缩小视角（默认，老行为）；
-- · "select" ：滚轮 = 循环切换快捷栏格子。
-- V 键切换两种模式（热键一览里有这一条）；点文字也能切换。
-- 文字挂在一个透明锚点控件上，锚点用引擎布局脚本贴在工具栏正右方，
-- 分辨率变化自动跟随；锚点本身不画任何背景（早期版本用工具栏底图铺了一块黑框）。
__MCF_SCOPE.MODE_WIDTH = 150  -- 原版像素（乘 scale）；透明锚点比文字宽，整块都能点
__MCF_SCOPE.MODE_GAP = 8
function __MCF_SCOPE.ModeName()
    if __MCF_SCOPE.Hotbar.mode == "zoom" then return "zoom" end
    return "select"
end
function __MCF_SCOPE.ModeLabel()
-- 界面文案跟着引擎语言走（中文 / 英文），不再固定中文
    local zh = (__MCF_SCOPE.ModeName() == "zoom") and "滚轮·缩放 V键切换" or "滚轮·选格 V键切换"
    local en = (__MCF_SCOPE.ModeName() == "zoom") and "wheel: zoom · V switch" or "wheel: hotbar · V switch"
    if type(MCFPlayers) == "table" and type(MCFPlayers.LangPick) == "function" then
        local ok, text = MCF_Invoke(MCFPlayers.LangPick, zh, en)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return zh
end
function __MCF_SCOPE.MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if not ok or type(pos) ~= "table" then return nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if x == nil or y == nil or x ~= x or y ~= y then return nil, nil end
    return x, y
end
-- 控件在屏幕上的矩形（绝对坐标 + 尺寸）；取不到返回 nil
function __MCF_SCOPE.ControlRect(name, parent)
    parent = type(parent) == "string" and parent or ""
    if not __MCF_SCOPE.ExistsControl(parent, name) then return nil end
    if type(GetControlAbsolutePos) ~= "function"
        or type(GetControlSize) ~= "function" then return nil end
    local okPos, pos = MCF_Invoke(GetControlAbsolutePos, parent, name)
    local okSize, size = MCF_Invoke(GetControlSize, parent, name)
    if not okPos or not okSize or type(pos) ~= "table" or type(size) ~= "table" then
        return nil
    end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    local w, h = tonumber(size.x), tonumber(size.y)
    if x == nil or y == nil or w == nil or h == nil then return nil end
    return x, y, w, h
end
function __MCF_SCOPE.Hotbar.RefreshModeBadge()
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.MODE_ROOT) then return false end
    local label = __MCF_SCOPE.ModeLabel()
    __MCF_SCOPE.WithScreen(function()
        if type(SetControlText) == "function" then
-- 文字控件是 MODE_ROOT 的子控件：第一个参数必须是父控件名
            local okText = MCF_Invoke(SetControlText, __MCF_SCOPE.MODE_ROOT, __MCF_SCOPE.MODE_TEXT, label)
            if not okText then MCF_Invoke(SetControlText, "", __MCF_SCOPE.MODE_TEXT, label) end
        end
        if type(SetControlColour) == "function" and type(Colour) == "function" then
            local okCol, col
            if __MCF_SCOPE.ModeName() == "zoom" then
                okCol, col = MCF_Invoke(Colour, 130, 170, 225, 255)
            else
                okCol, col = MCF_Invoke(Colour, 255, 220, 110, 255)
            end
            if okCol and col ~= nil then
                local okSet = MCF_Invoke(SetControlColour, __MCF_SCOPE.MODE_ROOT, __MCF_SCOPE.MODE_TEXT, col)
                if not okSet then MCF_Invoke(SetControlColour, "", __MCF_SCOPE.MODE_TEXT, col) end
            end
        end
        return true
    end)
    __MCF_SCOPE.Hotbar.RefreshModeSize()
    return true
end
-- 点击区跟着文字长度走：先把透明锚点量一次文字尺寸，再把它撑到能包住整句话。
function __MCF_SCOPE.Hotbar.RefreshModeSize()
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.MODE_ROOT) then return false end
    if not __MCF_SCOPE.ExistsControl(__MCF_SCOPE.MODE_ROOT, __MCF_SCOPE.MODE_TEXT) then return false end
    if type(GetControlSize) ~= "function" or type(SetControlSize) ~= "function" then return false end
    local g = __MCF_SCOPE.Geometry()
    local okSz, sz = MCF_Invoke(GetControlSize, __MCF_SCOPE.MODE_ROOT, __MCF_SCOPE.MODE_TEXT)
    if not okSz or type(sz) ~= "table" then return false end
    local tw, th = tonumber(sz.x) or 0, tonumber(sz.y) or 0
    if tw <= 0 then return false end
    local needW = 30 + tw + 20
    local needH = math.max(g.height, th + 12)
    if needW <= __MCF_SCOPE.MODE_WIDTH * g.scale and needH <= g.height then return true end
    if needW < __MCF_SCOPE.MODE_WIDTH * g.scale then needW = __MCF_SCOPE.MODE_WIDTH * g.scale end
    local size = nil
    if type(Vec3) == "function" then size = Vec3(needW, needH, 0) end
    if size == nil then size = { x = needW, y = needH, z = 0 } end
    MCF_Invoke(SetControlSize, "", __MCF_SCOPE.MODE_ROOT, size)
    return true
end
function __MCF_SCOPE.Hotbar.SetMode(mode)
    if mode ~= "zoom" then mode = "select" end
    __MCF_SCOPE.Hotbar.mode = mode
    __MCF_SCOPE.Hotbar.settings.wheelMode = mode
    __MCF_SCOPE.Hotbar.RefreshModeBadge()
    return mode
end
function __MCF_SCOPE.Hotbar.ToggleMode()
    if __MCF_SCOPE.ModeName() == "zoom" then
        return __MCF_SCOPE.Hotbar.SetMode("select")
    end
    return __MCF_SCOPE.Hotbar.SetMode("zoom")
end
-- 命中测试失败时记一条日志（最多 8 条）：点工具栏没反应时能直接看出
-- 鼠标坐标和控件矩形差多少，不用靠猜。
__MCF_SCOPE.missLogs = 0
function __MCF_SCOPE.RectText(x, y, w, h)
    if x == nil then return "nil" end
    return string.format("%.0f,%.0f %.0fx%.0f", x, y, w, h)
end
function __MCF_SCOPE.HotbarLogMiss(mx, my, rootText, modeText, extra)
    if __MCF_SCOPE.missLogs >= 8 then return end
    __MCF_SCOPE.missLogs = __MCF_SCOPE.missLogs + 1
    __MCF_SCOPE.SubLogFile(string.format("hotbar click miss mouse=%.0f,%.0f root=%s mode=%s %s",
        mx, my, rootText or "nil", modeText or "nil", extra or ""))
end
__MCF_SCOPE.hitLogs = 0
function __MCF_SCOPE.HotbarLogHit(mx, my, hit, extra)
    if __MCF_SCOPE.hitLogs >= 8 then return end
    __MCF_SCOPE.hitLogs = __MCF_SCOPE.hitLogs + 1
    __MCF_SCOPE.SubLogFile(string.format("hotbar click hit=%s mouse=%.0f,%.0f mode=%s %s",
        tostring(hit), mx, my, tostring(__MCF_SCOPE.ModeName()), extra or ""))
end
-- 屏幕尺寸探针：右下角 1x1 透明控件（和背包 UI 的 SCREEN_PROBE 同一招）。
-- 引擎布局脚本按真实分辨率摆控件，但 GetControlAbsolutePos 对"布局脚本定位"
-- 的控件可能给出摆好之前的值；探针是锚点定位，稳稳能读出屏幕尺寸。
function __MCF_SCOPE.ScreenSize()
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.PROBE) then return nil end
    if type(GetControlAbsolutePos) ~= "function"
        or type(GetControlSize) ~= "function" then return nil end
    local okPos, pos = MCF_Invoke(GetControlAbsolutePos, "", __MCF_SCOPE.PROBE)
    local okSize, size = MCF_Invoke(GetControlSize, "", __MCF_SCOPE.PROBE)
    if not okPos or not okSize or type(pos) ~= "table" or type(size) ~= "table" then
        return nil
    end
    local w = (tonumber(pos.x) or 0) + (tonumber(size.x) or 0)
    local h = (tonumber(pos.y) or 0) + (tonumber(size.y) or 0)
    if w > 32 and h > 32 then return w, h end
    return nil
end
-- 按布局脚本同一套公式自己算矩形（不依赖 ROOT 的绝对坐标）。
-- 返回：提示牌 x,y,w,h、工具栏 x,y,w,h
function __MCF_SCOPE.ComputedRects()
    local sw, sh = __MCF_SCOPE.ScreenSize()
    if sw == nil then return nil end
    local s = __MCF_SCOPE.Hotbar.settings
    local g = __MCF_SCOPE.Geometry()
    local bx, by
    if s.x ~= nil then bx = s.x else bx = (sw - g.width) / 2 end
    if s.y ~= nil then by = s.y else by = sh - g.height - s.bottomMargin end
    local mx, my
    if s.x ~= nil then mx = s.x + g.width + __MCF_SCOPE.MODE_GAP else mx = bx + g.width + __MCF_SCOPE.MODE_GAP end
    my = by
    return mx, my, __MCF_SCOPE.MODE_WIDTH * g.scale, g.height,
        bx, by, g.width, g.height
end
function __MCF_SCOPE.RectContains(rx, ry, rw, rh, mx, my, pad)
    pad = pad or 0
    return mx >= rx - pad and mx < rx + rw + pad
        and my >= ry - pad and my < ry + rh + pad
end
-- 每个图标的绝对矩形：命中测试直接"图标画在哪就点哪格"，
-- 不再单靠"根控件左边界 + 固定间距"推算（绝对坐标偶发整体偏一格时也能对上）。
function __MCF_SCOPE.IconRects()
    if not __MCF_SCOPE.Hotbar.built then return nil end
    if type(GetControlAbsolutePos) ~= "function"
        or type(GetControlSize) ~= "function" then return nil end
    local slots = __MCF_SCOPE.Hotbar.settings.slots
    local rects = {}
    for i = 1, slots do
        local x, y, w, h = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ICON_PREFIX .. i, __MCF_SCOPE.ROOT)
        if x == nil or w == nil or w <= 0 or h <= 0 then return nil end
        rects[i] = { x = x, y = y, w = w, h = h }
    end
-- 取到的是"相对父控件"坐标（x 很小）时没法当屏幕坐标用，放弃
    if rects[1].x < 40 then return nil end
    return rects
end
function __MCF_SCOPE.IconHit(icons, mx, my)
    local g = __MCF_SCOPE.Geometry()
    local pitch = g.pitch
    if icons[2] ~= nil then
        local d = icons[2].x - icons[1].x
        if d > 1 then pitch = d end
    end
    local best, bestDist = nil, nil
    for i = 1, #icons do
        local ic = icons[i]
        local cx = ic.x + ic.w * 0.5
        local cy = ic.y + ic.h * 0.5
        local dy = math.abs(my - cy)
        if dy <= ic.h * 0.5 + __MCF_SCOPE.HIT_PAD then
            local dx = math.abs(mx - cx)
            if dx <= pitch * 0.5 + __MCF_SCOPE.HIT_PAD then
                if bestDist == nil or dx < bestDist then
                    best, bestDist = i, dx
                end
            end
        end
    end
    return best
end
function __MCF_SCOPE.SlotInRect(rx, ry, rw, rh, mx, my, pad)
    pad = pad or 0
    if not __MCF_SCOPE.RectContains(rx, ry, rw, rh, mx, my, pad) then return nil end
    local g = __MCF_SCOPE.Geometry()
    local relative = mx - rx - g.slotInset
    if relative < 0 then return nil end
    local index = math.floor(relative / g.pitch) + 1
    if index < 1 or index > __MCF_SCOPE.Hotbar.settings.slots then return nil end
    return index
end
-- 鼠标落在提示文字 / 第几格；返回 "mode"、格子编号，或 nil
-- 另外再按"居中贴底"公式自己算一份矩形做兜底：布局脚本定位的控件
-- 拿不到绝对坐标时，仍然能点。
