-- scripts/04_panel.lua —— 附魔台 / 铁砧面板（纯本机表现 + 点击翻译）。
-- 版面坐标来自 config/ui.lua（底图像素，1:1 当屏幕像素用：底图已是 MC 版面的 2 倍）；
-- 控件一次建好之后只 Set*，值没变不下发。
local B = MCFE.Bridge
local St = MCFE.Station
local P = {}
MCFE.Panel = P
-- 控件名：全部带 MCFE_ 前缀，避免与核心模组的控件撞名
local ROOT = "MCFE_PANEL_ROOT"
local CLOSE = "MCFE_PANEL_CLOSE"
local XP_TEXT = "MCFE_PANEL_XP"
local HINT_TEXT = "MCFE_PANEL_HINT"
local TITLE_TEXT = "MCFE_PANEL_TITLE"
local SLOT_ITEM = "MCFE_PANEL_SLOT_ITEM"
local SLOT_LAPIS = "MCFE_PANEL_SLOT_LAPIS"
local SLOT_LEFT = "MCFE_PANEL_SLOT_LEFT"
local SLOT_RIGHT = "MCFE_PANEL_SLOT_RIGHT"
local SLOT_RESULT = "MCFE_PANEL_SLOT_RESULT"
local BAG_PREFIX = "MCFE_PANEL_BAG_"
local OPT_PREFIX = "MCFE_PANEL_OPT_"
local COUNT_SUFFIX = "_N"
local EMPTY_SPRITE = "MCFP_EMPTY"
local GLINT_FRAMES = 45
local GLINT_HOLD = 4
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
local UI_KEY = "enchant"
-- 面板状态（只在显示帧读写，不进 data）
local UI = {
    visible = false,
    built = false,
    kind = nil,     -- "table" / "anvil"
    col = nil, row = nil,
    glintCounter = 0,
    lastGlints = {},
-- 右键登记、等物理帧落实的打开请求：{ kind=, col=, row=, tries= }
-- （右键回调里不能建控件，见下面 P.RequestOpen 的说明）
    pending = nil,
-- 按住的键（key -> true）：引擎按住时会连发 down，靠它做"按下沿"判定
    held = {},
-- 共同数据的本机镜像：只在物理帧（P.Pull）刷新，显示帧只读它。
-- 显示帧不许碰 data —— 那是各端不同步的入口。
    mirror = {
        item = nil, lapis = 0, shelves = 0, offers = nil,
        left = nil, right = nil, result = nil,
        level = 0, pool = 0,
        bag = {},
        rev = 0,
    },
}
P.UI = UI
-- 版面配置：由根 script.lua 在顶层 dofile 后挂到全局。
-- 这里只读全局，不再 dofile —— 本文件比根脚本深层，dofile 会被引擎拒绝。
local UiCfg = _G.MCF_ENCHANT_UI
local function Layout()
    return UiCfg
end
-- 坐标系：控件都在屏幕空间建（SetControlFrame(0)），建完必须还原
local function WithScreen(fn)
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
        B.Log("panel ui error: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
local function Exists(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, parent, name)
    return ok and value == true
end
P.Exists = Exists
local function DeleteOne(parent, name)
    if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, parent, name) end
end
-- 值缓存：面板每显示帧全量刷一次，内容没变就不下发（SetControlText 会重排布局）
local cache = {}
local function CacheKey(kind, parent, name)
    return kind .. "\1" .. tostring(parent) .. "\1" .. tostring(name)
end
local function SetSprite(parent, name, sprite)
    local key = CacheKey("I", parent, name)
    if cache[key] == sprite then return true end
    local ok = false
    if type(SetControlSpriteByParent) == "function" then
        ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
    elseif type(SetControlSprite) == "function" then
        ok = MCF_Invoke(SetControlSprite, name, sprite)
    end
    if ok then cache[key] = sprite end
    return ok
end
local function SetText(parent, name, text)
    if type(SetControlText) ~= "function" then return false end
    text = tostring(text or "")
    local key = CacheKey("T", parent, name)
    if cache[key] == text then return true end
    local ok = MCF_Invoke(SetControlText, parent, name, text)
    if ok then cache[key] = text end
    return ok
end
-- 文字上色：SetControlColour 需要 Colour(r,g,b,a) 句柄，这里按 { r,g,b,a } 表转一次。
-- 颜色表来自 sid.lua 的 MCF_ENCH.ColourOf（与提示框同一份词条配色，等级越高越深）。
local function SetColour(parent, name, rgb)
    if type(SetControlColour) ~= "function" or type(Colour) ~= "function" then return false end
    if type(rgb) ~= "table" then return false end
    local key = CacheKey("C", parent, name)
    local sign = table.concat({ tostring(rgb[1]), tostring(rgb[2]),
        tostring(rgb[3]), tostring(rgb[4] or 255) }, ",")
    if cache[key] == sign then return true end
    local okCol, col = MCF_Invoke(Colour, rgb[1], rgb[2], rgb[3], rgb[4] or 255)
    if not okCol or col == nil then return false end
    local ok = MCF_Invoke(SetControlColour, parent, name, col)
    if ok then cache[key] = sign end
    return ok
end
local function ResetCache()
    for k in pairs(cache) do cache[k] = nil end
end
-- 界面文案：按引擎语言三选一
local function Lang(zh, en, ru)
    local name = "en"
    if type(Language) == "function" then
        local ok, value = pcall(Language)
        value = ok and tostring(value) or ""
        if string.find(value, "chin", 1, true) then name = "zh"
        elseif string.find(value, "russ", 1, true) then name = "ru" end
    end
    if name == "zh" then return zh end
    if name == "ru" and type(ru) == "string" then return ru end
    return en
end
P.Lang = Lang
-- 物品图标：等距方块图标优先，其次物品贴图
local iconCache = {}
local function ItemIcon(item)
    if type(item) ~= "string" or item == "" then return EMPTY_SPRITE end
    local hit = iconCache[item]
    if hit ~= nil then return hit end
    local sprite = EMPTY_SPRITE
    local def = B.ItemDef(item)
    if type(def) == "table" then
        if type(def.blockIcon) == "string" and def.blockIcon ~= "" then
            sprite = def.blockIcon
        elseif type(def.sprite) == "string" and def.sprite ~= "" then
            sprite = def.sprite
        end
    end
    if sprite ~= EMPTY_SPRITE then iconCache[item] = sprite end
    return sprite
end
-- 附魔闪光遮罩：本模组自己的一份实现（核心模组那份是本环境的全局，取不到）
local function GlintSeries(item)
    if type(item) ~= "string" or item == "" then return nil end
    local def = B.ItemDef(item)
    if type(def) == "table" and type(def.glint) == "string" and def.glint ~= "" then
        return def.glint
    end
    return nil
end
local function GlintSprite(stack, counter)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return nil end
    local hasEnch = type(stack.ench) == "table" and next(stack.ench) ~= nil
    if not hasEnch and string.find(stack.item, "^ench_book_", 1) == nil then return nil end
    local series = GlintSeries(stack.item)
    if series == nil then return nil end
    local idx = (math.floor((tonumber(counter) or 0) / GLINT_HOLD) % GLINT_FRAMES) + 1
    return series .. "_F" .. string.format("%02d", idx)
end
-- 附魔闪光遮罩：本模组自己的一份实现（核心模组那份是本环境的全局，取不到）。
-- 遮罩建成**图标控件的子控件**并取 0 偏移：这样它跟着格子移动，
-- 也不会跑到面板左上角（父控件用 ROOT 就会）。
local function PaintGlint(iconName, stack, size, counter)
    local facet = "__glint"
    local sprite = GlintSprite(stack, counter)
    local state = sprite or "hidden"
    local key = iconName .. "\1" .. facet
    if UI.lastGlints[key] == state then return end
    UI.lastGlints[key] = state
    if sprite == nil then
        if Exists(iconName, facet) and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, iconName, facet, false)
        end
        return
    end
    if not Exists(iconName, facet) and type(AddSpriteControl) == "function" then
        MCF_Invoke(AddSpriteControl, iconName, facet, sprite, ANCHOR_TL,
            { x = size, y = size, z = 1 }, { x = 0, y = 0, z = 1 }, false)
    end
    if not Exists(iconName, facet) then return end
    SetSprite(iconName, facet, sprite)
    if type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, iconName, facet, true)
    end
end
-- 面板原点：配置里的固定左上角（屏幕像素）
local function Origin()
    local cfg = Layout()
    local x = (type(cfg) == "table" and tonumber(cfg.PanelX)) or 320
    local y = (type(cfg) == "table" and tonumber(cfg.PanelY)) or 60
    return x, y
end
-- 底图尺寸
local function SizeOf(kind)
    local cfg = Layout()
    local node = (type(cfg) == "table") and cfg[kind == "anvil" and "Anvil" or "Table"] or nil
    local w = (type(node) == "table" and tonumber(node.Width)) or 352
    local h = (type(node) == "table" and tonumber(node.Height)) or 332
    return w, h
end
-- 背包格矩形：前三行主体 + 最后一行快捷栏
local function BagRect(slot)
    local cfg = Layout()
    local bag = (type(cfg) == "table" and type(cfg.Bag) == "table") and cfg.Bag or {}
    local cell = (type(cfg) == "table" and tonumber(cfg.Cell)) or 36
    local cols = (type(cfg) == "table" and tonumber(cfg.BagCols)) or 9
    local rows = (type(cfg) == "table" and tonumber(cfg.BagRows)) or 4
    local ox = tonumber(bag.X) or 14
    local oy = tonumber(bag.Y) or 166
    local hy = tonumber(bag.HotbarY) or 282
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 or slot > cols * rows then return nil end
    local idx = slot - 1
    if slot <= cols * (rows - 1) then
        local r = math.floor(idx / cols)
        return ox + (idx % cols) * cell, oy + r * cell, cell
    end
    return ox + (slot - cols * (rows - 1) - 1) * cell, hy, cell
end
-- 格坐标 -> 屏幕矩形（面板原点 + 底图坐标）
local function RectOf(x, y, cell)
    local px, py = Origin()
    return px + x, py + y, cell or ((type(Layout()) == "table" and Layout().Cell) or 36)
end
-- 图标内尺寸
local function IconSize(cell)
    local cfg = Layout()
    local icon = (type(cfg) == "table" and tonumber(cfg.Icon)) or 32
    if cell ~= nil and icon > cell then icon = cell end
    return icon
end
-- 命中检测：返回 { kind = "bag"|"item"|"lapis"|"left"|"right"|"result"|"opt"|"close", index= }
local function HitTest(mx, my)
    local cfg = Layout()
    if type(cfg) ~= "table" then return nil end
    local px, py = Origin()
    local w, h = SizeOf(UI.kind)
    if mx < px or mx >= px + w or my < py or my >= py + h then return nil end
    local lx, ly = mx - px, my - py
    local cell = tonumber(cfg.Cell) or 36
    local function Inside(nx, ny)
        return lx >= nx and lx < nx + cell and ly >= ny and ly < ny + cell
    end
    -- 关闭按钮：右上角 40x28
    if lx >= w - 44 and lx < w - 4 and ly >= 4 and ly < 32 then return { kind = "close" } end
    local slot
    for slot = 1, 9 * 4 do
        local bx, by = BagRect(slot)
        if bx ~= nil and Inside(bx, by) then return { kind = "bag", index = slot } end
    end
    if UI.kind == "anvil" then
        local a = cfg.Anvil or {}
        local left, right, result = a.LeftSlot, a.RightSlot, a.ResultSlot
        if type(left) == "table" and Inside(left.x, left.y) then return { kind = "left" } end
        if type(right) == "table" and Inside(right.x, right.y) then return { kind = "right" } end
        if type(result) == "table" and Inside(result.x, result.y) then
            return { kind = "result" }
        end
    else
        local t = cfg.Table or {}
        local itemSlot, lapisSlot = t.ItemSlot, t.LapisSlot
        if type(itemSlot) == "table" and Inside(itemSlot.x, itemSlot.y) then
            return { kind = "item" }
        end
        if type(lapisSlot) == "table" and Inside(lapisSlot.x, lapisSlot.y) then
            return { kind = "lapis" }
        end
        local oy = type(t.OptionY) == "table" and t.OptionY or {}
        local ox = tonumber(t.OptionX) or 158
        local ow = tonumber(t.OptionW) or 176
        local oh = tonumber(t.OptionH) or 34
        local i
        for i = 1, 3 do
            local y = tonumber(oy[i])
            if y ~= nil and lx >= ox and lx < ox + ow and ly >= y and ly < y + oh then
                return { kind = "opt", index = i }
            end
        end
    end
    return nil
end
P.HitTest = HitTest
-- 建控件：一次建好静态结构，之后只 Set*
local function AddSlotPanel(parent, name, x, y, cell)
    local icon = IconSize(cell)
    local pad = math.floor((cell - icon) / 2)
    MCF_Invoke(AddSpriteControl, parent, name, EMPTY_SPRITE, ANCHOR_TL,
        { x = icon, y = icon, z = 2 }, { x = pad, y = pad, z = 2 }, false)
-- 数量角标：与酿造台面板同一套（右下角内缩 2px）
    MCF_Invoke(AddTextControl, name, name .. COUNT_SUFFIX, "", ANCHOR_BR,
        { x = icon - 2, y = icon - 2, z = 3 }, false, "Normal")
end
function P.Destroy()
    WithScreen(function()
        local i
        for i = 1, 9 * 4 do
            local name = BAG_PREFIX .. tostring(i)
            DeleteOne(name, name .. COUNT_SUFFIX)
            DeleteOne(ROOT, name)
            DeleteOne("", name)
        end
        for i = 1, 3 do DeleteOne("", OPT_PREFIX .. tostring(i)) end
        local names = { SLOT_ITEM, SLOT_LAPIS, SLOT_LEFT, SLOT_RIGHT, SLOT_RESULT,
            XP_TEXT, HINT_TEXT, TITLE_TEXT, CLOSE }
        for i = 1, #names do
            DeleteOne(names[i], names[i] .. COUNT_SUFFIX)
            DeleteOne("", names[i])
        end
        DeleteOne("", ROOT)
        return true
    end)
    UI.built = false
    UI.visible = false
    UI.lastGlints = {}
    UI.held = {}
    ResetCache()
end
-- 建面板：底图 + 槽位 + 背包 + 按钮 + 文本行
function P.Build(kind, col, row)
    P.Destroy()
    if type(AddSpriteControl) ~= "function" then return false end
    local cfg = Layout()
    if type(cfg) ~= "table" then return false end
    ResetCache()
    UI.kind = kind
    UI.col, UI.row = math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0)
    local px, py = Origin()
    local w, h = SizeOf(kind)
    local cell = tonumber(cfg.Cell) or 36
    local bg = (kind == "anvil") and "MCFE_UI_ANVIL" or "MCFE_UI_ENCHANT_TABLE"
    local ok = WithScreen(function()
        MCF_Invoke(AddSpriteControl, "", ROOT, bg, ANCHOR_TL,
            { x = w, y = h, z = 0 }, { x = px, y = py, z = 0 }, false)
        if not Exists("", ROOT) then return false end
        -- 关闭按钮（纯精灵，点击在 OnKey 里按坐标判定）
        MCF_Invoke(AddSpriteControl, ROOT, CLOSE, "MCFP_TIP_SOLID", ANCHOR_TL,
            { x = 40, y = 28, z = 4 }, { x = w - 44, y = 4, z = 4 }, false)
        MCF_Invoke(AddTextControl, CLOSE, CLOSE .. COUNT_SUFFIX, "X", ANCHOR_TL,
            { x = 20, y = 10, z = 5 }, false, "Normal")
        -- 标题 / 经验 / 提示
        MCF_Invoke(AddTextControl, ROOT, TITLE_TEXT, "", ANCHOR_TL,
            { x = 12, y = 6, z = 5 }, false, "Normal")
        MCF_Invoke(AddTextControl, ROOT, XP_TEXT, "", ANCHOR_TL,
            { x = 12, y = 30, z = 5 }, false, "Normal")
        MCF_Invoke(AddTextControl, ROOT, HINT_TEXT, "", ANCHOR_TL,
            { x = 12, y = h - 26, z = 5 }, false, "Normal")
        if kind == "anvil" then
            local a = cfg.Anvil or {}
            local left, right, result = a.LeftSlot, a.RightSlot, a.ResultSlot
            if type(left) == "table" then
                AddSlotPanel(ROOT, SLOT_LEFT, left.x, left.y, cell)
            end
            if type(right) == "table" then
                AddSlotPanel(ROOT, SLOT_RIGHT, right.x, right.y, cell)
            end
            if type(result) == "table" then
                AddSlotPanel(ROOT, SLOT_RESULT, result.x, result.y, cell)
            end
        else
            local t = cfg.Table or {}
            local itemSlot, lapisSlot = t.ItemSlot, t.LapisSlot
            if type(itemSlot) == "table" then
                AddSlotPanel(ROOT, SLOT_ITEM, itemSlot.x, itemSlot.y, cell)
            end
            if type(lapisSlot) == "table" then
                AddSlotPanel(ROOT, SLOT_LAPIS, lapisSlot.x, lapisSlot.y, cell)
            end
            local oy = type(t.OptionY) == "table" and t.OptionY or {}
            local ox = tonumber(t.OptionX) or 158
            local ow = tonumber(t.OptionW) or 176
            local oh = tonumber(t.OptionH) or 34
            local i
            for i = 1, 3 do
                local y = tonumber(oy[i]) or (30 + (i - 1) * 38)
                MCF_Invoke(AddTextControl, ROOT, OPT_PREFIX .. tostring(i), "", ANCHOR_TL,
                    { x = ox + 8, y = y + 8, z = 5 }, false, "Normal")
            end
        end
        local i
        for i = 1, 9 * 4 do
            local bx, by = BagRect(i)
            if bx ~= nil then AddSlotPanel(ROOT, BAG_PREFIX .. tostring(i), bx, by, cell) end
        end
        return true
    end)
    if not ok or not Exists("", ROOT) then
        P.Destroy()
        return false
    end
    UI.built = true
    UI.visible = true
    P.Refresh()
    return true
end
-- 背包快照：slot -> { item, count, dur, ench }
local function BagMap(pid)
    local out = {}
    local map = B.SlotMap(pid)
    if type(map) ~= "table" then return out end
    local i
    for i = 1, #map.items do
        local e = map.items[i]
        local slot = tonumber(e.slot)
        if slot ~= nil then
            out[slot] = { item = e.item, count = e.count, dur = e.dur,
                ench = St.UnpackEnch(e.ench) }
        end
    end
    return out
end
P.BagMap = BagMap
-- 画一格：图标 + 数量 + 附魔闪光
local function PaintSlot(parent, name, stack)
    local sprite, count = EMPTY_SPRITE, 0
    if type(stack) == "table" and type(stack.item) == "string" then
        sprite = ItemIcon(stack.item)
        count = math.floor(tonumber(stack.count) or 0)
    end
    SetSprite(parent, name, sprite)
    SetText(name, name .. COUNT_SUFFIX, (count > 1) and tostring(count) or "")
    PaintGlint(name, stack, IconSize(), UI.glintCounter)
end
-- 词条行：把一条词条拼成 "锋利 III"
local function EnchLine(ench)
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.List) ~= "function" then return nil end
    local list = MCF_ENCH.List(ench)
    if list == nil then return nil end
    local parts = {}
    local i
    for i = 1, #list do
        local text = MCF_ENCH.Line(list[i].id, list[i].level)
        if text ~= nil then parts[#parts + 1] = text end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, " ")
end
P.EnchLine = EnchLine
-- 物理帧拉取：把共同记录与本机背包抄进镜像，之后显示帧只画镜像。
-- 只在本机面板打开时跑；读 data 必须落在物理帧。
function P.Pull()
    if UI.visible ~= true or UI.built ~= true then return end
    local m = UI.mirror
    local pid = B.LocalPid()
    local level, _, pool = B.XpSnapshot(pid or 0)
    m.level, m.pool = level, pool
    if UI.kind == "anvil" then
        local rec = St.AnvilState(UI.col, UI.row, false)
        m.left = type(rec) == "table" and rec.left or nil
        m.right = type(rec) == "table" and rec.right or nil
        m.result = St.AnvilResult(rec)
    else
        local rec = St.TableState(UI.col, UI.row, false)
        m.item = type(rec) == "table" and rec.item or nil
        m.lapis = type(rec) == "table" and math.floor(tonumber(rec.lapis) or 0) or 0
        m.shelves = type(rec) == "table" and math.floor(tonumber(rec.shelves) or 0) or 0
        m.offers = type(rec) == "table" and rec.offers or nil
    end
    m.bag = BagMap(pid)
    m.rev = (m.rev + 1) % 1000000
end
-- 整面板刷新：只画镜像，值没变不下发
function P.Refresh()
    if UI.built ~= true or not Exists("", ROOT) then return false end
    UI.glintCounter = (UI.glintCounter + 1) % 100000
    local m = UI.mirror
    return WithScreen(function()
        SetText(ROOT, XP_TEXT, string.format(Lang("等级 %d（经验 %d）", "Level %d (XP %d)", "Уровень %d (опыт %d)"),
            m.level or 0, m.pool or 0))
        if UI.kind == "anvil" then
            PaintSlot(ROOT, SLOT_LEFT, m.left)
            PaintSlot(ROOT, SLOT_RIGHT, m.right)
            PaintSlot(ROOT, SLOT_RESULT, m.result)
            SetText(ROOT, TITLE_TEXT, Lang("铁砧", "Anvil", "Наковальня"))
            local hint
            if type(m.result) == "table" then
                local line = EnchLine(m.result.ench)
                hint = string.format(Lang("消耗 %d 级", "Cost %d levels", "Цена %d ур."), m.result.levels)
                if line ~= nil then hint = hint .. "  ·  " .. line end
            else
                hint = Lang("左放物品，右放同类物品或附魔书", "Item on left, same item or book on right",
                    "Слева предмет, справа такой же предмет или книга")
            end
            SetText(ROOT, HINT_TEXT, hint)
        else
            PaintSlot(ROOT, SLOT_ITEM, m.item)
            local lapis = nil
            if (m.lapis or 0) > 0 then lapis = { item = "lapis_lazuli", count = m.lapis } end
            PaintSlot(ROOT, SLOT_LAPIS, lapis)
            SetText(ROOT, TITLE_TEXT, Lang("附魔台", "Enchanting Table", "Стол зачарований"))
            local i
            for i = 1, 3 do
                local text = ""
                local col = nil
                local pick = type(m.offers) == "table" and m.offers[i] or nil
                if type(pick) == "table" then
                    local line = MCF_ENCH.Line(pick.id, pick.level)
                    local canPay = ((m.level or 0) >= pick.levels) and ((m.lapis or 0) >= pick.lapis)
                    text = string.format("%s  ·  %s", tostring(line or pick.id),
                        string.format(Lang("%d 级 + %d 青金石", "%d lv + %d lapis", "%d ур. + %d лаз."),
                            pick.levels, pick.lapis))
                    if not canPay then
                        text = text .. Lang("  (不足)", "  (not enough)", "  (мало)")
                    end
-- 档位行按词条上色（与提示框同一份配色）；付不起时压成灰，颜色本身也表达"能不能选"
                    if canPay and type(MCF_ENCH.ColourOf) == "function" then
                        local okCol, value = MCF_Invoke(MCF_ENCH.ColourOf, pick.id, pick.level)
                        if okCol and type(value) == "table" then col = value end
                    elseif not canPay then
                        col = { 138, 138, 146, 255 }
                    end
                end
                SetText(ROOT, OPT_PREFIX .. tostring(i), text)
                SetColour(ROOT, OPT_PREFIX .. tostring(i), col)
            end
            local hint = string.format(Lang("书架 %d 个", "Bookshelves: %d", "Полок: %d"), m.shelves or 0)
            if type(m.item) == "table" then
                local line = EnchLine(m.item.ench)
                if line ~= nil then hint = hint .. "  ·  " .. line end
            end
            SetText(ROOT, HINT_TEXT, hint)
        end
        local slot
        for slot = 1, 9 * 4 do
            local bx, by = BagRect(slot)
            if bx ~= nil then
                PaintSlot(ROOT, BAG_PREFIX .. tostring(slot), m.bag[slot])
            end
        end
        return true
    end)
end
-- 本机预检：附魔台只收可附魔物品（附魔书 / 有词条分组的装备）；
-- 铁砧两格都收任意物品 —— 同类物品合成修复不要求有词条。
local function AcceptsItem(item, kind)
    if type(item) ~= "string" or item == "" then return false end
    if kind == "anvil" then return true end
    if string.find(item, "^ench_book_", 1) ~= nil then return true end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.GroupOf) == "function" then
        return MCF_ENCH.GroupOf(item) ~= nil
    end
    return false
end
P.AcceptsItem = AcceptsItem
-- 点背包格：把物品放进台面 / 铁砧（扣背包由事务同步，台面写走共同事件）。
-- 判定只用镜像（物理帧抄来的那一份）：按键回调不许读共同 data。
local function TakeFromBag(pid, slot, kind)
    local m = UI.mirror
    local entry = type(m.bag) == "table" and m.bag[slot] or nil
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return false end
    local stack = { item = entry.item, count = math.floor(tonumber(entry.count) or 1),
        dur = tonumber(entry.dur), ench = entry.ench }
    if entry.item == "lapis_lazuli" and kind == "table" then
        local have = math.floor(tonumber(m.lapis) or 0)
        local take = math.min(stack.count, 64 - have)
        if take <= 0 then return false end
        local left = stack.count - take
        if left > 0 then
            B.SetSlot(pid, slot, entry.item, left, entry.dur, stack.ench)
        else
            B.SetSlot(pid, slot, nil, 0)
        end
        return St.SetLapis(UI.col, UI.row, have + take)
    end
    if not AcceptsItem(entry.item, kind) then return false end
    local accepted = false
    if kind == "anvil" then
        if m.left == nil then
            accepted = St.SetAnvilStack(UI.col, UI.row, "left", stack)
        elseif m.right == nil then
            accepted = St.SetAnvilStack(UI.col, UI.row, "right", stack)
        end
    elseif m.item == nil then
        accepted = St.SetTableStack(UI.col, UI.row, stack)
    end
    if accepted then B.SetSlot(pid, slot, nil, 0) end
    return accepted
end
-- 取回一格：先发放再清格；发放失败就整条放弃，物品不脱离控制
local function ReturnToBag(pid, kind, side)
    local m = UI.mirror
    if kind == "anvil" then
        local stack = (side == "left") and m.left or m.right
        if type(stack) ~= "table" then return false end
        if B.GiveEnchanted(pid, stack.item, stack.count or 1, stack.dur, stack.ench) ~= true then
            return false
        end
        return St.SetAnvilStack(UI.col, UI.row, side, nil)
    end
    if side == "lapis" then
        local n = math.floor(tonumber(m.lapis) or 0)
        if n <= 0 then return false end
        if B.GiveEnchanted(pid, "lapis_lazuli", n) ~= true then return false end
        return St.SetLapis(UI.col, UI.row, 0)
    end
    if type(m.item) ~= "table" then return false end
    local stack = m.item
    if B.GiveEnchanted(pid, stack.item, stack.count or 1, stack.dur, stack.ench) ~= true then
        return false
    end
    return St.SetTableStack(UI.col, UI.row, nil)
end
-- 开 / 关：打开只建本机控件 + 发一条"开台面"共同事件（建记录 / 记主人）
-- ★ 延迟打开（照 _MCF_world 的 ST.RequestOpenAt / ST.ProcessPending 口径）：
--   本函数是在**右键回调链**里被跨模组 CallScript 调到的，此时直接
--   AddSpriteControl 会被引擎丢弃（日志表现：ok=true 但 opened=false，
--   面板一个控件都没建出来，右键完全没反应）。所以这里只登记请求，
--   真正建控件放到本脚本自己的物理帧（P.FlushPending，由 Update 调用）。
function P.RequestOpen(kind, col, row)
    if kind ~= "table" and kind ~= "anvil" then return false end
    if tonumber(col) == nil or tonumber(row) == nil then return false end
    UI.pending = { kind = kind, col = math.floor(tonumber(col)),
        row = math.floor(tonumber(row)), tries = 0 }
    return true
end
-- 物理帧：把登记的打开请求落实成控件。失败时重试几帧再放弃（开局控件层可能还没就绪）。
function P.FlushPending()
    local pending = UI.pending
    if type(pending) ~= "table" then return end
    pending.tries = (tonumber(pending.tries) or 0) + 1
    local ok, opened = pcall(P.Open, pending.kind, pending.col, pending.row)
    if ok and opened == true then
        UI.pending = nil
        return
    end
    if pending.tries >= 40 then
        UI.pending = nil
        B.Log("panel open gave up: " .. tostring(pending.kind) .. " "
            .. tostring(pending.col) .. "," .. tostring(pending.row)
            .. " err=" .. tostring(opened))
    end
end
function P.HasPending()
    return type(UI.pending) == "table"
end
function P.Open(kind, col, row)
    local pid = B.LocalPid()
    if pid == nil then return false end
-- ★ 顺序不能反：先建控件，成功了才发"开台面"共同事件。
--   FlushPending 会重试（开局控件层可能没就绪），若先发事件后建控件，
--   每次失败都会多排一条共同事件 —— 重试 40 次就是 40 条，
--   而发件箱上限只有 64 条，会把真正的事件挤掉。
    if not P.Build(kind, col, row) then return false end
    St.RequestOpen(kind, col, row, pid)
    B.UiAcquire(UI_KEY)
    return true
end
-- 关闭：台面格物品交回主人背包（共同事件），然后拆控件交还镜头
function P.Close()
    local kind = UI.kind
    local col, row = UI.col, UI.row
    if kind ~= nil and col ~= nil then
        St.RequestClear(kind, col, row)
    end
    P.Destroy()
    B.UiRelease(UI_KEY)
    UI.kind, UI.col, UI.row = nil, nil, nil
    return true
end
function P.IsOpen()
    return UI.visible == true and UI.built == true
end
-- 鼠标位置（屏幕像素）
local function MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if not ok or type(pos) ~= "table" then return nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if x == nil or y == nil then return nil, nil end
    return x, y
end
P.MousePos = MousePos
-- 显示帧：只画镜像并推进闪光帧；镜像由物理帧的 P.Pull 更新
function P.OnFrame()
    if UI.visible ~= true then return end
    P.Refresh()
end
-- 输入：只认按下沿；返回 true = 吃掉这次按键
-- ★ 引擎在按住鼠标时会对**同一个按键连发一整串 down**（见 vitals/08_shield.lua 的注释），
--   所以必须自己记账"这个键还按着"：不记的话长按左键会一口气把背包同一格
--   反复搬进台面 / 连发附魔，长按右键会把面板开了又关。
--   _MCF_world 的 ST.shopPressKey 就是同一个做法。
function P.OnKey(key, down)
    if down ~= true then
-- 松开沿：清掉记账，允许下一次按下生效
        if key ~= nil then UI.held[key] = nil end
        if UI.visible ~= true then return false end
        return false
    end
    if UI.visible ~= true then return false end
    if type(UI.held) ~= "table" then UI.held = {} end
    if UI.held[key] == true then
-- 这个键还按着：重复的 down 一律吃掉（不重复触发动作，也不漏给游戏）
        return key == "mouse left" or key == "mouse right" or key == "escape"
    end
    UI.held[key] = true
    if key == "escape" then
        P.Close()
        return true
    end
    if key ~= "mouse left" and key ~= "mouse right" then return false end
    local mx, my = MousePos()
    if mx == nil then return false end
    local hit = HitTest(mx, my)
    if hit == nil then
        -- 点面板外：右键关掉面板，左键继续交给游戏
        if key == "mouse right" then
            P.Close()
            return true
        end
        return false
    end
    local pid = B.LocalPid()
    if pid == nil then return false end
    if hit.kind == "close" then
        P.Close()
        return true
    end
    if key == "mouse right" then
        -- 右键 = 取回（台面格 -> 背包）
        if hit.kind == "item" then return ReturnToBag(pid, "table", "item") end
        if hit.kind == "lapis" then return ReturnToBag(pid, "table", "lapis") end
        if hit.kind == "left" then return ReturnToBag(pid, "anvil", "left") end
        if hit.kind == "right" then return ReturnToBag(pid, "anvil", "right") end
        return true
    end
    if hit.kind == "bag" then return TakeFromBag(pid, hit.index, UI.kind) end
    if hit.kind == "opt" then
        return St.RequestApply(UI.col, UI.row, pid, hit.index)
    end
    if hit.kind == "result" then
        return St.RequestTake(UI.col, UI.row, pid)
    end
    return true
end
