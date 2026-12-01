-- potions/08_brew_ui.lua —— 酿造台界面（建控件 / 刷新 / 鼠标交互）
-- 版面坐标与 AI_WORK/gen_brew_ui.py 逐字对应，改一边必须同步改另一边。
-- 数据全部来自世界侧（_MCF_world 的 station/85_brew.lua），本文件只负责画，
-- 本文件只负责把它画出来、把点击翻译成格子的增删。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
-- 面板根控件名：所有子控件的 parent 都是它
local ROOT = "MCFP_BREW_ROOT"
local CLOSE = "MCFP_BREW_CLOSE"
local ARROW = "MCFP_BREW_ARROW"
local BUBBLE = "MCFP_BREW_BUBBLE"
local FLAME = "MCFP_BREW_FLAME"
local ICON_PREFIX = "MCFP_BREW_ICON_"
local COUNT_PREFIX = "MCFP_BREW_CNT_"
local HOVER = "MCFP_BREW_HOVER"
local CURSOR = "MCFP_BREW_CURSOR"
local CURSOR_COUNT = "MCFP_BREW_CURSORN"
local EMPTY_SPRITE = "MCFP_EMPTY"
-- 版面基准（176x166），与生成脚本 AI_WORK/gen_brew_plate.py 逐字对应
local ATLAS_W, ATLAS_H = 176, 166
-- 以下坐标取自原版酿造台版面（MC 原版 GUI 的 176x166，本模组沿用同一套）。
-- 原版结构图 brewing_stand_background_v2.png 是它的 (55,15) 裁块。
-- 中瓶比左右两个低 7 像素，这是原版版面，不是画歪。
local SLOT_INGREDIENT = { x = 79, y = 17 }
local SLOT_BOTTLES = { { x = 56, y = 51 }, { x = 79, y = 58 }, { x = 102, y = 51 } }
local SLOT_FUEL = { x = 17, y = 17 }
-- 动画区：位置 + 基准尺寸，就是原版 GUI 的 blit 坐标，不需要手调。
-- 遮罩（brew_progress 9x28）里的箭头本体在自身 x=1..7 / y=1..27，
-- 放到 (97,16) 之后正好落在底板 98..104 / 17..43 —— 也就是官方底图
-- 原本预画那枚空箭头的位置。
-- ★★ 以前"怎么挪都偏"的根因是**两枚箭头叠在一起**：官方底板自带一枚
--   完整的空箭头，生成脚本只抹掉了箭头尖、箭杆留在底板上，动画帧又画了一枚。
--   现在 gen_brew_official.py 把整块抹掉（BAKED_ARROW），只留动画这一枚；
--   动画由遮罩驱动：139 是未进度本体、255 是已酿，按帧把已酿段换成纯白。
--   所以改位置请改这里 + 脚本的 ARROW_RECT，两边必须一致。
local ARROW_POS = { x = 97, y = 16, w = 9, h = 28 }
local BUBBLE_POS = { x = 63, y = 14, w = 12, h = 29 }
local FLAME_POS = { x = 60, y = 44, w = 18, h = 4 }
-- 关闭按钮：位置与尺寸跟工作台完全一致（118,3 / 46x15），点击手感才统一
local CLOSE_POS = { x = 118, y = 3 }
local CLOSE_W, CLOSE_H = 46, 15
local INV_ORIGIN = { x = 8, y = 84 }
local HOTBAR_ORIGIN = { x = 8, y = 142 }
local INV_COLS, INV_ROWS = 9, 3
local SLOT_STEP = 18
-- 动画帧数，与生成脚本一致
local ARROW_FRAMES = 17
local BUBBLE_FRAMES = 9
local FLAME_FRAMES = 17
-- 格子的逻辑标识：与 PT.BREW_SLOTS 的字段名同序
-- 顺序：1 原料 / 2 燃料 / 3..5 三个瓶位
local SLOT_FIELDS = { "input", "fuel", "bottle1", "bottle2", "bottle3" }
local SLOT_N = #SLOT_FIELDS
-- 面板状态（本机渲染侧，不进共同 data）
local UI = {
    visible = false,
    built = false,
    col = nil, row = nil,
    cursor = nil,          -- 鼠标上拿着的那一摞 { item, count, dur }
    slotBars = {},
    -- 交互周期状态：按下 / 拖动 / 平分 / 逐格放 / 双击判定
    leftHeld = false,
    rightHeld = false,
    shiftDown = false,
    shiftVisited = nil,    -- Shift 拖动已搬过的格键
    paintDone = nil,       -- 本次右键拖动已放过的格键
    splitStart = nil,      -- 平分会话的起始格键
    splitHandler = nil,    -- 本面板登记的平分 handler（只结算自己开的会话）
    splitPressPending = false,
    lastClick = nil,       -- { key, time, item } 双击判定
    dropSeq = 0,           -- 掉落键序号
}
__MCF_SCOPE.BrewUI = UI
-- 本机模块上下文里的对外表（05_module 的 M.OnUpdate 之类要用）
PT.BrewUIState = UI
-- ---------------------------------------------------------------- 基础工具
local function LogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Potions] brew: " .. tostring(msg))
    end
end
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
        LogFile("ui error: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
local function Exists(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, parent, name)
    return ok and value == true
end
local function DeleteOne(parent, name)
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, parent, name)
    end
end
-- 控件写入的值缓存：面板每显示帧全量刷 5+36 格，
-- SetControlText 会重算父控件下的动态布局，值没变就不下发（与工作台同一套）。
local setterCache = {}
local function CacheKey(kind, parent, name)
    return kind .. "\1" .. tostring(parent) .. "\1" .. tostring(name)
end
local function ResetSetterCache()
    for k in pairs(setterCache) do setterCache[k] = nil end
end
local function SetSprite(parent, name, sprite)
    local key = CacheKey("I", parent, name)
    if setterCache[key] == sprite then return true end
    if type(SetControlSpriteByParent) == "function" then
        local ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok then setterCache[key] = sprite end
        return ok
    end
    if type(SetControlSprite) == "function" then
        local ok = MCF_Invoke(SetControlSprite, name, sprite)
        if ok then setterCache[key] = sprite end
        return ok
    end
    return false
end
local function SetText(parent, name, text)
    if type(SetControlText) ~= "function" then return false end
    text = tostring(text or "")
    local key = CacheKey("T", parent, name)
    if setterCache[key] == text then return true end
    local ok = MCF_Invoke(SetControlText, parent, name, text)
    if ok then setterCache[key] = text end
    return ok
end
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
-- ---------------------------------------------------------------- 几何
-- 面板缩放：跟工作台 / 熔炉共用同一份配置（MCFActors.Settings.Inventory.scale）
local function Scale()
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    local v = 2
    if type(inv) == "table" then
        local s = math.floor(tonumber(inv.scale) or 2)
        if s >= 1 and s <= 4 then v = s end
    end
    return v
end
-- 面板左上角：优先本模组配置，其次功能模块的 StationX / StationY
local originCache = nil
local originTried = false
local function StationOrigin()
    if originCache ~= nil then return originCache[1], originCache[2] end
    local x, y = 250, 70
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    local vx, vy = nil, nil
    if type(inv) == "table" then
        vx = tonumber(inv.workbenchX)
        vy = tonumber(inv.workbenchY)
    end
    if vx ~= nil then x = vx end
    if vy ~= nil then y = vy end
    if (vx == nil or vy == nil) and not originTried then
        originTried = true
        if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
            local ok, res = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
                "mcf_functions_station_pos", {}, nil)
            if ok and type(res) == "table" then
                local sx, sy = tonumber(res.x), tonumber(res.y)
                if sx ~= nil and vx == nil then x = sx end
                if sy ~= nil and vy == nil then y = sy end
            end
        end
    end
    originCache = { x, y }
    return x, y
end
-- 改配置后重开面板要重新取
function PT.ResetBrewOrigin()
    originCache = nil
    originTried = false
end
-- 版面几何：所有 *_Rect 都用它换算屏幕坐标
local function Geometry()
    local s = Scale()
    local px, py = StationOrigin()
    return {
        scale = s,
        width = ATLAS_W * s,
        height = ATLAS_H * s,
        x = px, y = py,
        unit = s,
        iconSize = 16 * s,
        slotStep = SLOT_STEP * s,
    }
end
PT.BrewGeometry = Geometry
local function ToScreen(pos, g)
    return g.x + pos.x * g.unit, g.y + pos.y * g.unit
end
-- 逻辑槽号 -> 基准坐标
-- 1 = 原料，2 = 燃料，3..5 = 三个瓶位
local function SlotPos(index)
    if index == 1 then return SLOT_INGREDIENT end
    if index == 2 then return SLOT_FUEL end
    return SLOT_BOTTLES[index - 2]
end
-- 逻辑槽号 -> 屏幕矩形（图标正好铺满 16x16 内格，与背景贴图对齐）
local function SlotRect(index, g)
    local p = SlotPos(index)
    if p == nil then return nil end
    local x, y = ToScreen(p, g)
    return x, y, g.iconSize, g.iconSize
end
PT.BrewSlotRect = SlotRect
-- 背包槽号（1..36）-> 屏幕矩形
local function BagRect(slot, g)
    local px, py
    if slot <= INV_COLS * INV_ROWS then
        local idx = slot - 1
        px = INV_ORIGIN.x + (idx % INV_COLS) * SLOT_STEP
        py = INV_ORIGIN.y + math.floor(idx / INV_COLS) * SLOT_STEP
    else
        px = HOTBAR_ORIGIN.x + (slot - INV_COLS * INV_ROWS - 1) * SLOT_STEP
        py = HOTBAR_ORIGIN.y
    end
    local x, y = ToScreen({ x = px, y = py }, g)
    return x, y, g.iconSize, g.iconSize
end
-- 命中判定用的外扩量：内格 16 + 两侧各 1 = 18（正好接上相邻格，
-- 与工作台 / 熔炉的 gapless 命中一致）。图标本身不内缩。
local function HitPad(g)
    return (g.slotStep - g.iconSize) / 2
end
-- 鼠标命中哪个逻辑槽（1..5）；不是返回 nil
-- 命中区按整格 18x18 判：内格向外各扩 1 像素，与相邻格接上，不留判不到的缝。
local function SlotAtPoint(mx, my)
    local g = Geometry()
    local pad = HitPad(g)
    local i
    for i = 1, SLOT_N do
        local x, y, w, h = SlotRect(i, g)
        if x ~= nil then
            x, y, w, h = x - pad, y - pad, g.slotStep, g.slotStep
            if mx >= x and mx < x + w and my >= y and my < y + h then
                return i
            end
        end
    end
    return nil
end
-- 鼠标命中哪个背包槽（1..36）；不是返回 nil
-- 同样按整格 18x18 判，理由见上面的 SlotAtPoint
local function BagAtPoint(mx, my)
    local g = Geometry()
    local pad = HitPad(g)
    local total = INV_COLS * (INV_ROWS + 1)
    local slot
    for slot = 1, total do
        local x, y, w, h = BagRect(slot, g)
        x, y, w, h = x - pad, y - pad, g.slotStep, g.slotStep
        if mx >= x and mx < x + w and my >= y and my < y + h then return slot end
    end
    return nil
end
-- 鼠标是否落在面板内（面板外不拦输入）
local function InsidePanel(mx, my)
    if mx == nil then return false end
    local g = Geometry()
    return mx >= g.x and mx < g.x + g.width and my >= g.y and my < g.y + g.height
end
-- ---------------------------------------------------------------- 物品图标
-- 物品 id -> 图标精灵名（与工作台同一口径：blockIcon 优先，其次 sprite）
local spriteCache = {}
local function ItemIcon(item)
    if type(item) ~= "string" or item == "" then return EMPTY_SPRITE end
    local hit = spriteCache[item]
    if hit ~= nil then return hit end
    local sprite = EMPTY_SPRITE
    if type(mcf_items_define) == "function" then
        local ok, ret = MCF_Invoke(mcf_items_define, item)
        if ok and type(ret) == "table" then
            local def = (ret.data ~= nil) and ret.data or ret
            if type(def) == "table" then
                local icon = def.blockIcon
                if type(icon) ~= "string" or icon == "" then icon = def.sprite end
                if type(icon) == "string" and icon ~= "" then sprite = icon end
            end
        end
    end
    if sprite ~= EMPTY_SPRITE then spriteCache[item] = sprite end
    return sprite
end
PT.BrewItemIcon = ItemIcon
-- ---------------------------------------------------------------- 取数据
-- 当前玩家的人物对象（读写背包用）
-- 只认 GetControlled / State.controlled：MCFActors.Get 在本模组里没有定义，
-- 别处那几处引用是历史遗留，照着写会拿到 nil。
local function Actor()
    if type(MCFActors) ~= "table" then return nil end
    if type(MCFActors.GetControlled) == "function" then
        local ok, actor = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(actor) == "table" then return actor end
    end
    if type(MCFActors.State) == "table" then
        local actor = MCFActors.State.controlled
        if type(actor) == "table" then return actor end
    end
    return nil
end
-- 背包单格
local function BagSlot(actor, index)
    if actor == nil or type(MCFPlayers) ~= "table" then return nil end
    local P = MCFPlayers
    if type(P.Slot) ~= "function" then return nil end
    local ok, entry = MCF_Invoke(P.Slot, actor, index)
    if ok and type(entry) == "table" then return entry end
    return nil
end
-- 往背包塞若干件，返回没塞进去的数量
-- dur / ench（可选）：随格子一起搬运的耐久与附魔（酿造面板自己只收药水 / 原料 / 燃料，
-- 但数字键对调会把快捷栏里的工具临时挂到光标上，退回去时不能洗掉词条）
local function BagPut(actor, item, count, dur, ench)
    if actor == nil or type(item) ~= "string" or item == "" then return count end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    local P = MCFPlayers
    if type(P.SetSlot) ~= "function" or type(P.MaxStackOf) ~= "function" then return count end
    local okMax, maxStack = MCF_Invoke(P.MaxStackOf, item)
    maxStack = (okMax and tonumber(maxStack)) or 64
    local total = INV_COLS * (INV_ROWS + 1)
    local left = count
    -- 先叠到已有堆，再找空槽
    local pass
    for pass = 1, 2 do
        local i
        for i = 1, total do
            if left <= 0 then break end
            local e = BagSlot(actor, i)
            if pass == 1 then
                if e ~= nil and e.item == item and (tonumber(e.count) or 0) < maxStack then
                    local put = math.min(maxStack - (tonumber(e.count) or 0), left)
                    if P.SetSlot(actor, i, item, (tonumber(e.count) or 0) + put) then
                        left = left - put
                    end
                end
            elseif e == nil then
                local put = math.min(maxStack, left)
-- 耐久 / 附魔跟物走：写进空格时带上（工具类单件，一次放完）
                if P.SetSlot(actor, i, item, put, dur, ench) then left = left - put end
            end
        end
    end
    return left
end
-- ---------------------------------------------------------------- 刷新
-- 动画帧号：把 0..1 的进度换算成帧号
local function FrameOf(prefix, frac, frames)
    if frac == nil or frac ~= frac then frac = 0 end
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    local n = math.floor(frac * (frames - 1) + 0.5)
    if n < 0 then n = 0 end
    if n > frames - 1 then n = frames - 1 end
    return string.format("%s_%02d", prefix, n)
end
-- 画一格：图标 + 数量
local function PaintSlot(index, entry)
    local name = ICON_PREFIX .. tostring(index)
    local sprite = EMPTY_SPRITE
    local text = ""
    if type(entry) == "table" and type(entry.item) == "string" then
        sprite = ItemIcon(entry.item)
        local n = math.floor(tonumber(entry.count) or 0)
        if n > 1 then text = tostring(n) end
    end
    SetSprite(ROOT, name, sprite)
    SetText(name, COUNT_PREFIX .. tostring(index), text)
end
-- 整面板刷新：格子 / 动画 / 背包 / 提示
function PT.BrewRefresh()
    if UI.built ~= true or not Exists("", ROOT) then return false end
    local actor = Actor()
    return WithScreen(function()
        -- 五个格子：一次跨模块取整台快照，再按格拆开
        local info = PT.BrewStateOf(UI.col, UI.row)
        local i
        for i = 1, SLOT_N do
            PaintSlot(i, PT.SlotStackOf(UI.col, UI.row, SLOT_FIELDS[i]))
        end
        -- 进度 / 燃料动画：比例由世界侧算（它才是推进的那一方），
        -- 本机不再自己拿 progress 除一次 —— 两侧算法一旦分叉，条子就会乱走。
        local frac = tonumber(info and info.frac) or 0
        local fuelFrac = tonumber(info and info.fuelFrac) or 0
        SetSprite(ROOT, ARROW, FrameOf("MCFP_BREW_ARROW", frac, ARROW_FRAMES))
        SetSprite(ROOT, FLAME, FrameOf("MCFP_BREW_FLAME", fuelFrac, FLAME_FRAMES))
        -- 气泡只在真的在酿的时候动：用共同帧号驱动，各端同步
        local bubbleFrame = 0
        if type(info) == "table" and info.active == true then
            local f = 0
            if type(data) == "table" then f = math.floor(tonumber(data.mcfFrame) or 0) end
            bubbleFrame = math.floor(f / 3) % BUBBLE_FRAMES
        end
        SetSprite(ROOT, BUBBLE, string.format("MCFP_BREW_BUBBLE_%02d", bubbleFrame))
        -- 背包 36 格
        local total = INV_COLS * (INV_ROWS + 1)
        local slot
        for slot = 1, total do
            local e = BagSlot(actor, slot)
            local name = "MCFP_BREW_BAG_" .. tostring(slot)
            local sprite = EMPTY_SPRITE
            local text = ""
            if e ~= nil and type(e.item) == "string" then
                sprite = ItemIcon(e.item)
                local n = math.floor(tonumber(e.count) or 0)
                if n > 1 then text = tostring(n) end
            end
            SetSprite(ROOT, name, sprite)
            SetText(name, "MCFP_BREW_BAGN_" .. tostring(slot), text)
        end
        return true
    end)
end
-- ---------------------------------------------------------------- 建 / 拆控件
function PT.BrewDestroy()
    WithScreen(function()
        -- 子控件先删，最后删根
        local i
        for i = 1, SLOT_N do
            DeleteOne(ROOT, ICON_PREFIX .. tostring(i))
            DeleteOne("", ICON_PREFIX .. tostring(i) .. "\1" .. COUNT_PREFIX .. tostring(i))
            DeleteOne(ICON_PREFIX .. tostring(i), COUNT_PREFIX .. tostring(i))
            DeleteOne("", COUNT_PREFIX .. tostring(i))
        end
        local total = INV_COLS * (INV_ROWS + 1)
        local slot
        for slot = 1, total do
            local name = "MCFP_BREW_BAG_" .. tostring(slot)
            DeleteOne(ROOT, name)
            DeleteOne(name, "MCFP_BREW_BAGN_" .. tostring(slot))
            DeleteOne("", name)
            DeleteOne("", "MCFP_BREW_BAGN_" .. tostring(slot))
        end
        DeleteOne(ROOT, ARROW)
        DeleteOne(ROOT, BUBBLE)
        DeleteOne(ROOT, FLAME)
        DeleteOne("", ARROW)
        DeleteOne("", BUBBLE)
        DeleteOne("", FLAME)
        DeleteOne("", CLOSE)
        DeleteOne("", HOVER)
        DeleteOne("", CURSOR)
        DeleteOne(CURSOR, CURSOR_COUNT)
        DeleteOne("", CURSOR_COUNT)
        DeleteOne("", ROOT)
    end)
    UI.built = false
    UI.slotBars = {}
    -- 控件全删了：值缓存一起作废
    ResetSetterCache()
end
-- 建控件：一次建好全部静态结构，之后只 Set* 不重建
function PT.BrewBuild()
    PT.BrewDestroy()
    if type(AddSpriteControl) ~= "function" then return false end
    -- 控件要新建：值缓存整体作废，否则新控件（初始为空）会被旧值挡住
    ResetSetterCache()
    local g = Geometry()
    local ok = WithScreen(function()
        -- 底板
        local addOk = MCF_Invoke(AddSpriteControl, "", ROOT, "MCFP_BREW_BG",
            ANCHOR_TL, { x = g.width, y = g.height, z = 0 }, { x = g.x, y = g.y, z = 0 }, false)
        if not addOk or not Exists("", ROOT) then return false end
        -- 五格图标 + 数量
        local i
        for i = 1, SLOT_N do
            local x, y, w, h = SlotRect(i, g)
            local name = ICON_PREFIX .. tostring(i)
            MCF_Invoke(AddSpriteControl, ROOT, name, EMPTY_SPRITE, ANCHOR_TL,
                { x = w, y = h, z = 2 }, { x = x - g.x, y = y - g.y, z = 2 }, false)
            MCF_Invoke(AddTextControl, name, COUNT_PREFIX .. tostring(i), "",
                ANCHOR_BR, { x = w - 2, y = h - 2, z = 3 }, false, "Normal")
        end
        -- 动画：箭头 / 气泡 / 火焰
        local ax, ay = ToScreen(ARROW_POS, g)
        MCF_Invoke(AddSpriteControl, ROOT, ARROW, "MCFP_BREW_ARROW_00", ANCHOR_TL,
            { x = ARROW_POS.w * g.unit, y = ARROW_POS.h * g.unit, z = 2 },
            { x = ax - g.x, y = ay - g.y, z = 2 }, false)
        local bx, by = ToScreen(BUBBLE_POS, g)
        MCF_Invoke(AddSpriteControl, ROOT, BUBBLE, "MCFP_BREW_BUBBLE_00", ANCHOR_TL,
            { x = BUBBLE_POS.w * g.unit, y = BUBBLE_POS.h * g.unit, z = 2 },
            { x = bx - g.x, y = by - g.y, z = 2 }, false)
        local fx, fy = ToScreen(FLAME_POS, g)
        MCF_Invoke(AddSpriteControl, ROOT, FLAME, "MCFP_BREW_FLAME_00", ANCHOR_TL,
            { x = FLAME_POS.w * g.unit, y = FLAME_POS.h * g.unit, z = 2 },
            { x = fx - g.x, y = fy - g.y, z = 2 }, false)
        -- 背包 36 格
        local total = INV_COLS * (INV_ROWS + 1)
        local slot
        for slot = 1, total do
            local x, y, w, h = BagRect(slot, g)
            local name = "MCFP_BREW_BAG_" .. tostring(slot)
            MCF_Invoke(AddSpriteControl, ROOT, name, EMPTY_SPRITE, ANCHOR_TL,
                { x = w, y = h, z = 2 }, { x = x - g.x, y = y - g.y, z = 2 }, false)
            MCF_Invoke(AddTextControl, name, "MCFP_BREW_BAGN_" .. tostring(slot), "",
                ANCHOR_BR, { x = w - 2, y = h - 2, z = 3 }, false, "Normal")
        end
        -- 关闭按钮
        local cx, cy = ToScreen(CLOSE_POS, g)
        local closeText = "X"
        if MCFPlayers ~= nil and type(MCFPlayers.LangPick) == "function" then
            local okL, txt = MCF_Invoke(MCFPlayers.LangPick, "关闭", "Close")
            if okL and type(txt) == "string" then closeText = txt end
        end
        MCF_Invoke(AddTextButtonControl, "", CLOSE, closeText,
            ANCHOR_TL, { x = cx, y = cy, z = 3 }, false, "Normal")
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, "", CLOSE,
                { x = CLOSE_W * g.unit, y = CLOSE_H * g.unit, z = 0 })
        end
        -- 鼠标手持图标（默认空）
        MCF_Invoke(AddSpriteControl, "", CURSOR, EMPTY_SPRITE, ANCHOR_TL,
            { x = 16, y = 16, z = 50 }, { x = -100, y = -100, z = 50 }, false)
        MCF_Invoke(AddTextControl, CURSOR, CURSOR_COUNT, "", ANCHOR_BR,
            { x = 16, y = 16, z = 51 }, false, "Normal")
        return true
    end)
    if not ok or not Exists("", ROOT) then
        PT.BrewDestroy()
        return false
    end
    UI.built = true
    UI.visible = true
    PT.BrewRefresh()
    return true
end
-- ---------------------------------------------------------------- 开关
-- 丢到世界：实现在文件尾部（交互层），开关面板时就要用来收手持物品，先声明
local DropToWorld
function PT.BrewOpen(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return false end
    -- 上一次没收干净的手持物品先退回背包，不能直接丢弃
    if type(UI.cursor) == "table" then
        local actor = Actor()
        local left = BagPut(actor, UI.cursor.item, UI.cursor.count, UI.cursor.dur, UI.cursor.ench)
        if left > 0 and not DropToWorld(actor, UI.cursor.item, left, UI.cursor.dur, UI.cursor.ench) then
            LogFile("cursor drop failed " .. tostring(UI.cursor.item))
        end
        UI.cursor = nil
    end
    UI.col, UI.row = math.floor(col), math.floor(row)
    -- 交互周期状态全部归零：上一次开面板留下的按键 / 拖动状态不能带进这一炉
    UI.leftHeld = false
    UI.rightHeld = false
    UI.shiftDown = false
    UI.shiftVisited = nil
    UI.paintDone = nil
    UI.splitStart = nil
    UI.splitHandler = nil
    UI.splitPressPending = false
    UI.lastClick = nil
    PT.ResetBrewOrigin()
    -- 先让世界侧建好这台的状态表，避免开了个空面板
    PT.BrewStateOf(UI.col, UI.row)
    -- 背包 / 工作台开着就先关掉，三个界面不叠
    if type(MCFPlayers) == "table" then
        local P = MCFPlayers
        local uiOpen = type(P.UI) == "table" and P.UI.visible == true
        if not uiOpen and type(P.UI) == "table" and type(P.UI.IsOpen) == "function" then
            local okOpen, isOpen = MCF_Invoke(P.UI.IsOpen)
            uiOpen = okOpen and isOpen == true
        end
        if uiOpen and type(P.UI.Close) == "function" then
            MCF_Invoke(P.UI.Close)
        end
        local wbOpen = type(P.Workbench) == "table" and P.Workbench.visible == true
        if not wbOpen and type(P.Workbench) == "table"
            and type(P.Workbench.IsVisible) == "function" then
            local okWb, isWb = MCF_Invoke(P.Workbench.IsVisible)
            wbOpen = okWb and isWb == true
        end
        if wbOpen and type(P.Workbench.Close) == "function" then
            MCF_Invoke(P.Workbench.Close, P.Workbench.actor)
        end
    end
    local built = PT.BrewBuild()
    -- 关掉玩家镜头控制（滚轮 / 拖动会和格子操作抢输入），与工作台同一套
    if built and type(MCFPlayers) == "table" and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.Acquire) == "function" then
        MCF_Invoke(MCFPlayers.UIState.Acquire, "brew")
    end
    return built
end
function PT.BrewClose()
    -- 手上的东西退回背包，退不掉就丢脚下
    local actor = Actor()
    if type(UI.cursor) == "table" then
        local item, count, dur = UI.cursor.item, UI.cursor.count, UI.cursor.dur
        local left = BagPut(actor, item, count)
        if left > 0 and not DropToWorld(actor, item, left, dur) then
            LogFile("cursor drop failed " .. tostring(item))
        end
        UI.cursor = nil
    end
    PT.BrewDestroy()
    UI.visible = false
    UI.col, UI.row = nil, nil
    -- 拖动 / 平分周期一并作废：本面板开的平分会话必须还给引擎（否则下一帧还在写格子）
    local engine = MCFModules.inventory_ui
    if type(engine) == "table" and type(engine.UI) == "table"
        and type(engine.SplitCancel) == "function" then
        local session = engine.UI.splitSession
        if session ~= nil and session.handler == UI.splitHandler then
            MCF_Invoke(engine.SplitCancel)
        end
    end
    UI.splitHandler, UI.splitStart, UI.splitPressPending = nil, nil, false
    UI.leftHeld, UI.rightHeld, UI.shiftDown = false, false, false
    UI.shiftVisited, UI.paintDone, UI.lastClick = nil, nil, nil
    -- 悬停框 / 提示框是全局控件，不随 ROOT 一起删，必须单独收
    DeleteOne("", HOVER)
    PT.BrewHideTooltip()
    -- 交还镜头控制
    if type(MCFPlayers) == "table" and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.Release) == "function" then
        MCF_Invoke(MCFPlayers.UIState.Release, "brew")
    end
    return true
end
function PT.BrewIsOpen()
    return UI.visible == true and UI.built == true
end
-- 引擎按钮回调。
-- ★ 名字必须是 OnControlActivated，且挂在外壳表 MCFPotions 上：
--   modules/actors_entry.lua 的 Dispatch 按 { "items", "players", "potions" }
--   派发**同名**回调，potions 那张表是 05_module 里的 M，不是 PT（PT 是 M.Items）。
local Shell = __MCF_SCOPE.Module
function Shell.OnControlActivated(name)
    if UI.visible ~= true then return false end
    if name == CLOSE then
        PT.BrewClose()
        return true
    end
    return false
end
-- ---------------------------------------------------------------- 交互
-- 格键：酿造格 = "brew1".."brew5"（1 原料 / 2 燃料 / 3..5 瓶位），背包格 = 槽号 1..36。
-- 拿起 / 放下 / 合并 / 交换 / 右键逐个放 / Shift 批量转移全部沿用工作台语义，
-- 平分引擎直接复用 scripts/player/ui/06b_drag_split.lua（工作台 / 箱子共用同一份）。
local function BenchKeyOf(index)
    return "brew" .. tostring(index)
end
local function IndexOfKey(key)
    if type(key) ~= "string" then return nil end
    return tonumber(string.match(key, "^brew(%d+)$"))
end
local function MaxStack(item)
    local n = 0
    if type(MCFPlayers) == "table" and type(MCFPlayers.MaxStackOf) == "function" then
        local ok, value = MCF_Invoke(MCFPlayers.MaxStackOf, item)
        if ok then n = tonumber(value) or 0 end
    end
    if n < 1 then n = 64 end
    return math.floor(n)
end
-- 酿造格里某一格最多能放几个。
-- 瓶位固定 1：药水物品定义就是 maxStack = 1，一瓶一槽，和三个瓶位的版面一致。
-- 原料 / 燃料按物品自己的堆叠上限。
local function BenchMaxStack(index, item)
    if index >= 3 then return 1 end
    return MaxStack(item)
end
local function GetMouse()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if ok and type(pos) == "table" then
        return tonumber(pos.x), tonumber(pos.y)
    end
    return nil, nil
end
-- 丢到世界里（广播掉落物，各端都会生成一个）；dur / ench 可选 = 随身携带的耐久与附魔
DropToWorld = function(actor, item, count, dur, ench)
    if actor == nil or type(item) ~= "string" or item == "" then return false end
    local n = math.floor(tonumber(count) or 0)
    if n <= 0 then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.BroadcastDrop) ~= "function" then
        return false
    end
    local unit = tonumber(actor.unit) or 128
    local up = 1
    if type(MCFActors.Control) == "table" then
        local v = MCFActors.Control.UpSign
        if v == 1 or v == -1 then up = v end
    end
    UI.dropSeq = (tonumber(UI.dropSeq) or 0) + 1
    local key = string.format("brew:%s:%s:%s",
        tostring(actor.playerId or actor.id), tostring(UI.dropSeq), tostring(item))
    local vx, vy = (actor.facing or 1) * unit * 6, up * unit * 1.0
    if type(MCFActors.MouseWorldRaw) == "function" then
        local ok, wx, wy = MCF_Invoke(MCFActors.MouseWorldRaw)
        if ok and wx ~= nil and wy ~= nil and actor.x ~= nil then
            local dx, dy = wx - actor.x, wy - actor.y
            local len = math.sqrt(dx * dx + dy * dy)
            if len >= unit * 0.5 then
                local speed = unit * 4.2
                vx = dx / len * speed
                vy = dy / len * speed + up * unit * 0.36
            end
        end
    end
    local dropX, dropY = actor.x, actor.y + up * unit * 1.45
    local ok = MCF_Invoke(MCFActors.BroadcastDrop, item, n, dropX, dropY, key, vx, vy,
        nil, tonumber(dur), ench)
    return ok == true
end
-- 写背包一格并广播（和其它面板走同一条同步协议）
local function BagSet(actor, slot, item, count, dur, ench)
    local P = MCFPlayers
    if actor == nil or type(P) ~= "table" or type(P.SetSlot) ~= "function" then return false end
    if not MCF_Invoke(P.SetSlot, actor, slot, item, count, dur, ench) then return false end
    local scope = MCFModules.inventory_ui
    if type(scope) == "table" and type(scope.BroadcastSlot) == "function" then
        MCF_Invoke(scope.BroadcastSlot, actor.playerId or actor.id, slot)
    end
    return true
end
-- 酿造格能不能收这件东西（只判可否，不出提示文字）
local function SlotCheck(index, item)
    if type(item) ~= "string" or item == "" then return false end
    if index >= 3 then
        return PT.IsBottleItem(item)
    end
    if index == 2 then
        return PT.FuelValue(item) > 0
    end
    -- 原料格只收真的在配方表里出现过的材料。
    -- 以前是"只要不是燃料、不是药水就收"，收下没有配方的物品（线、木棍之类）
    -- 之后整台机器就静静地不动，而且没有任何可见反应。
    return PT.IsBrewIngredient(item)
end
-- 读一格（返回副本）。五个格子都从世界侧那份 data 读，本地不存副本。
local function SlotGet(key)
    if type(key) == "string" then
        local index = IndexOfKey(key)
        if index == nil then return nil end
        local s = PT.SlotStackOf(UI.col, UI.row, SLOT_FIELDS[index])
        if s == nil then return nil end
        local n = math.floor(tonumber(s.count) or 0)
        if n <= 0 then return nil end
        return { item = s.item, count = n, dur = tonumber(s.dur) }
    end
    local entry = BagSlot(Actor(), key)
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return nil end
    local n = math.floor(tonumber(entry.count) or 0)
    if n <= 0 then return nil end
    return { item = entry.item, count = n, dur = tonumber(entry.dur), ench = entry.ench }
end
-- 直接写一格（绝对值）。写入落到世界侧那份 data。
-- 背包格里 dur / ench 可选：没显式给时沿用这一格原值（工具在面板里挪动不回满、不掉词条）
local function SlotSet(key, item, count, dur, ench)
    local n = math.floor(tonumber(count) or 0)
    if type(key) == "string" then
        local index = IndexOfKey(key)
        if index == nil then return false end
        local field = SLOT_FIELDS[index]
        if type(item) ~= "string" or item == "" or n <= 0 then
            return PT.BrewSet(UI.col, UI.row, field, nil, 0)
        end
        if not SlotCheck(index, item) then return false end
        return PT.BrewSet(UI.col, UI.row, field, item, n)
    end
    local actor = Actor()
    if actor == nil then return false end
    -- 耐久没显式给时沿用这一格原值：工具在面板里挪动不回满
    local keepDur = tonumber(dur)
    local keepEnch = ench
    if keepDur == nil or keepEnch == nil then
        local cur = BagSlot(actor, key)
        if type(cur) == "table" and cur.item == item then
            if keepDur == nil then keepDur = tonumber(cur.dur) end
            if keepEnch == nil then keepEnch = cur.ench end
        end
    end
    return BagSet(actor, key, item, n, keepDur, keepEnch)
end
-- 把一件物品塞进某一格（能塞多少塞多少），返回实际放进去的数量。
-- 燃料槽在这条路上按燃料值换算可酿次数，实物留在槽里。
local function PutInto(key, item, count, dur)
    local n = math.floor(tonumber(count) or 0)
    if n <= 0 or type(item) ~= "string" or item == "" then return 0 end
    if type(key) == "string" then
        local index = IndexOfKey(key)
        if index == nil then return 0 end
        if not SlotCheck(index, item) then return 0 end
        -- 写入落到世界侧那份 data（它才是推进的那一方）
        return PT.BrewAdd(UI.col, UI.row, SLOT_FIELDS[index], item, n)
    end
    local actor = Actor()
    if actor == nil then return 0 end
    local entry = BagSlot(actor, key)
    local maxStack = MaxStack(item)
    if entry == nil then
        local put = math.min(maxStack, n)
        if BagSet(actor, key, item, put, dur) then return put end
        return 0
    end
    if entry.item ~= item then return 0 end
    local have = math.floor(tonumber(entry.count) or 0)
    local put = math.min(maxStack - have, n)
    if put > 0 and BagSet(actor, key, item, have + put) then return put end
    return 0
end
-- 从某格整摞取走，返回取到的条目
local function TakeFrom(key)
    local entry = SlotGet(key)
    if entry == nil then return nil end
    if not SlotSet(key, nil, 0) then return nil end
    return entry
end
-- 单击：左键整摞 / 右键一半；空则放下、同类合并、异类交换
local function ClickAt(key, button)
    if Actor() == nil then return false end
    local entry = SlotGet(key)
    local cursor = UI.cursor
    if button == "mouse left" then
        if type(cursor) ~= "table" then
            local taken = TakeFrom(key)
            if taken == nil then return false end
            UI.cursor = taken
            return true
        end
        if entry == nil then
            local put = PutInto(key, cursor.item, cursor.count, cursor.dur)
            if put <= 0 then return false end
            cursor.count = cursor.count - put
            if cursor.count <= 0 then UI.cursor = nil end
            return true
        end
        if entry.item == cursor.item then
            -- 合并上限用这一格自己的规则：瓶位只能一瓶，硬塞进去会被世界侧拒绝
            local index = IndexOfKey(key)
            local cap = (index ~= nil) and BenchMaxStack(index, entry.item)
                or MaxStack(entry.item)
            local room = cap - entry.count
            local put = math.min(room, cursor.count)
            if put <= 0 then return false end
            if not SlotSet(key, entry.item, entry.count + put, entry.dur) then return false end
            cursor.count = cursor.count - put
            if cursor.count <= 0 then UI.cursor = nil end
            return true
        end
        -- 交换：先验能不能放进这一格，再清格写入，写失败就把原物放回去
        local index = IndexOfKey(key)
        if index ~= nil and not SlotCheck(index, cursor.item) then return false end
        if not SlotSet(key, nil, 0) then return false end
        if not SlotSet(key, cursor.item, cursor.count, cursor.dur) then
            SlotSet(key, entry.item, entry.count, entry.dur)
            return false
        end
        UI.cursor = entry
        return true
    end
    if button ~= "mouse right" then return false end
    if type(cursor) ~= "table" then
        local taken = SlotGet(key)
        if taken == nil then return false end
        local half = math.ceil(taken.count / 2)
        local left = taken.count - half
        if left > 0 then
            if not SlotSet(key, taken.item, left, taken.dur) then return false end
        elseif not SlotSet(key, nil, 0) then
            return false
        end
        taken.count = half
        UI.cursor = taken
        UI.paintDone = UI.paintDone or {}
        UI.paintDone[key] = true
        return true
    end
    local put = PutInto(key, cursor.item, 1, cursor.dur)
    if put <= 0 then return false end
    cursor.count = cursor.count - put
    if cursor.count <= 0 then UI.cursor = nil end
    return true
end
-- 双击收集：把同类物品从酿造格与背包并到鼠标上（与工作台同一套）
local function CollectMatching(item)
    if type(item) ~= "string" or type(UI.cursor) ~= "table" then return false end
    local maxStack = MaxStack(item)
    if maxStack <= 1 then return false end
    local moved = false
    local i
    for i = 1, SLOT_N do
        if UI.cursor == nil or UI.cursor.count >= maxStack then break end
        local entry = SlotGet(BenchKeyOf(i))
        if entry ~= nil and entry.item == item then
            local take = math.min(entry.count, maxStack - UI.cursor.count)
            if take > 0 and SlotSet(BenchKeyOf(i), item, entry.count - take, entry.dur) then
                UI.cursor.count = UI.cursor.count + take
                moved = true
            end
        end
    end
    local total = INV_COLS * (INV_ROWS + 1)
    local slot
    for slot = 1, total do
        if UI.cursor == nil or UI.cursor.count >= maxStack then break end
        local entry = SlotGet(slot)
        if entry ~= nil and entry.item == item then
            local take = math.min(entry.count, maxStack - UI.cursor.count)
            if take > 0 and SlotSet(slot, item, entry.count - take, entry.dur) then
                UI.cursor.count = UI.cursor.count + take
                moved = true
            end
        end
    end
    return moved
end
-- Shift 批量转移：酿造格 -> 背包；背包 -> 对应酿造格（燃料折算成可酿次数）
local function QuickTransfer(key)
    local actor = Actor()
    if actor == nil then return false end
    if type(key) == "string" then
        local entry = TakeFrom(key)
        if entry == nil then return false end
        local left = BagPut(actor, entry.item, entry.count)
        if left > 0 then
            -- 背包塞不下又丢不出去：整件放回原格，绝不凭空少东西
            if not DropToWorld(actor, entry.item, left, entry.dur) then
                SlotSet(key, entry.item, entry.count, entry.dur)
                return false
            end
        end
        return true
    end
    local src = BagSlot(actor, key)
    if type(src) ~= "table" or type(src.item) ~= "string" then return false end
    local item = src.item
    local count = math.floor(tonumber(src.count) or 0)
    if count <= 0 then return false end
    if PT.FuelValue(item) > 0 then
        if PutInto(BenchKeyOf(2), item, count, src.dur) < count then return false end
        BagSet(actor, key, nil, 0)
        return true
    end
    local targets
    if PT.IsBottleItem(item) then
        -- 玻璃瓶 / 水瓶 / 成药都进瓶位
        targets = { 3, 4, 5 }
    else
        targets = { 1 }
    end
    local placed = 0
    local i
    -- 先补同类未满，再占空位
    for i = 1, #targets do
        if placed >= count then break end
        local field = SLOT_FIELDS[targets[i]]
        local cur = PT.SlotStackOf(UI.col, UI.row, field)
        if cur ~= nil and cur.item == item then
            placed = placed + PT.BrewAdd(UI.col, UI.row, field, item, count - placed)
        end
    end
    for i = 1, #targets do
        if placed >= count then break end
        local field = SLOT_FIELDS[targets[i]]
        if PT.SlotStackOf(UI.col, UI.row, field) == nil then
            placed = placed + PT.BrewAdd(UI.col, UI.row, field, item, count - placed)
        end
    end
    if placed <= 0 then return false end
    if placed >= count then
        BagSet(actor, key, nil, 0)
    else
        BagSet(actor, key, item, count - placed, src.dur)
    end
    return true
end
-- ---------------------------------------------------------------- 命中与悬停
-- 悬停白框用的矩形：与点击命中共用同一套 18x18 外扩
local function FullSlotRect(rectFn, index, g)
    local x, y = rectFn(index, g)
    if x == nil then return nil end
    local pad = HitPad(g)
    return x - pad, y - pad, g.slotStep, g.slotStep
end
local function KeyAtPoint(mx, my)
    local index = SlotAtPoint(mx, my)
    if index ~= nil then return BenchKeyOf(index) end
    return BagAtPoint(mx, my)
end
-- 平分 / 逐格放的目标格：五个酿造格与背包格都算
local function SplitKeyAt(mx, my)
    local index = SlotAtPoint(mx, my)
    if index ~= nil then return BenchKeyOf(index) end
    return BagAtPoint(mx, my)
end
local function RectAtPoint(mx, my)
    local g = Geometry()
    local index = SlotAtPoint(mx, my)
    if index ~= nil then return FullSlotRect(SlotRect, index, g) end
    local slot = BagAtPoint(mx, my)
    if slot ~= nil then return FullSlotRect(BagRect, slot, g) end
    return nil
end
local function HitClose(mx, my)
    local g = Geometry()
    local cx, cy = ToScreen(CLOSE_POS, g)
    local cw, ch = CLOSE_W * g.unit, CLOSE_H * g.unit
    return mx >= cx and mx < cx + cw and my >= cy and my < cy + ch
end
-- 悬停白框：精灵名与背包 / 工作台一致，三个面板的白框看起来完全一样
function PT.BrewUpdateHover()
    local mx, my = GetMouse()
    if mx == nil or UI.visible ~= true or not Exists("", ROOT) then
        DeleteOne("", HOVER)
        return
    end
    local x, y, w, h = RectAtPoint(mx, my)
    if x == nil then
        DeleteOne("", HOVER)
        return
    end
    if not Exists("", HOVER) then
        local g = Geometry()
        local sprite = "MCFP_HOVER_" .. tostring(g.scale)
        local ok = MCF_Invoke(AddSpriteControl, "", HOVER, sprite, ANCHOR_TL,
            { x = w, y = h, z = 0 }, { x = x, y = y, z = 4 }, false)
        if not ok or not Exists("", HOVER) then
            MCF_Invoke(AddSpriteControl, "", HOVER, "MCFP_HOVER_BORDER", ANCHOR_TL,
                { x = w, y = h, z = 0 }, { x = x, y = y, z = 4 }, false)
        end
    end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", HOVER, { x = w, y = h, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", HOVER, { x = x, y = y, z = 4 })
    end
end
-- 悬停提示框：复用背包的 tooltip 引擎（MCFModules.inventory_ui.UI.UpdateTooltip）。
-- key 传 "brew1".."brew5"（原料 / 燃料 / 三个瓶位）或背包槽号 1..36，
-- 内容解析在 scripts/player/ui/04_tooltip/01_tooltip.lua 的 EntryForKey 里。
function PT.BrewUpdateTooltip()
    local scope = MCFModules.inventory_ui
    if type(scope) ~= "table" or type(scope.UI) ~= "table"
        or type(scope.UI.UpdateTooltip) ~= "function" then return end
    local mx, my = GetMouse()
    local key = nil
    if mx ~= nil and UI.visible == true and Exists("", ROOT) then
        key = KeyAtPoint(mx, my)
    end
    -- 提示引擎靠 <scope>.UI.actorId 找当前人物（CurrentActor）；那个字段平时只由
    -- 背包面板在 Show/Refresh 里写。酿造面板要自己挂上，否则 actor 为 nil，
    -- EntryForKey 直接返回 nil，悬停框永远不出现。
    local actor = Actor()
    if actor ~= nil then
        scope.UI.actorId = actor.id
        scope.UI.playerKey = actor.playerId or actor.id
    end
    WithScreen(function()
        MCF_Invoke(scope.UI.UpdateTooltip, key, mx, my)
    end)
end
-- 收起提示框（关面板时调，别让提示框留在屏幕上）
function PT.BrewHideTooltip()
    local scope = MCFModules.inventory_ui
    if type(scope) == "table" and type(scope.UI) == "table"
        and type(scope.UI.HideTooltip) == "function" then
        WithScreen(function()
            MCF_Invoke(scope.UI.HideTooltip)
        end)
    end
end
-- ---------------------------------------------------------------- 光标
-- 引擎没有"改控件坐标"的 API，只有 SetControlRelativePos：控件首次需要时建好，
-- 之后只改位置和图标（与工作台 UpdateCursor 同一套做法）。
local function EnsureCursorControl(g)
    if Exists("", CURSOR) then return true end
    if type(AddSpriteControl) ~= "function" then return false end
    MCF_Invoke(AddSpriteControl, "", CURSOR, EMPTY_SPRITE, ANCHOR_TL,
        { x = g.iconSize, y = g.iconSize, z = 0 }, { x = -200, y = -200, z = 100 }, false)
    MCF_Invoke(AddTextControl, CURSOR, CURSOR_COUNT, "", ANCHOR_BR,
        { x = g.iconSize - 2, y = g.iconSize - 2, z = 101 }, false, "Normal")
    -- 新控件初始为空：值缓存作废，否则下面的 SetSprite 会被旧值挡住
    ResetSetterCache()
    return Exists("", CURSOR)
end
local function UpdateCursor(mx, my)
    if mx == nil then return end
    local g = Geometry()
    if type(UI.cursor) ~= "table" then
        if Exists("", CURSOR) or Exists("", CURSOR_COUNT) then
            DeleteOne(CURSOR, CURSOR_COUNT)
            DeleteOne("", CURSOR_COUNT)
            DeleteOne("", CURSOR)
            ResetSetterCache()
        end
        return
    end
    if not EnsureCursorControl(g) then return end
    SetSprite("", CURSOR, ItemIcon(UI.cursor.item))
    SetText(CURSOR, CURSOR_COUNT,
        UI.cursor.count > 1 and tostring(UI.cursor.count) or "")
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", CURSOR, { x = g.iconSize, y = g.iconSize, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", CURSOR, { x = mx + 8, y = my + 8, z = 100 })
    end
end
-- ---------------------------------------------------------------- 拖动
-- 平分引擎全在 06b_drag_split.lua；本文件只提供 handler 与命中函数
local function SplitEngine()
    local scope = MCFModules.inventory_ui
    if type(scope) == "table" and type(scope.SplitBegin) == "function" then return scope end
    return nil
end
local function BrewHandler()
    return {
        cursorGet = function()
            if type(UI.cursor) ~= "table" then return nil end
            return UI.cursor
        end,
        cursorSet = function(item, count, dur, ench)
            local n = math.floor(tonumber(count) or 0)
            if type(item) ~= "string" or item == "" or n <= 0 then
                UI.cursor = nil
                return
            end
            local keep = tonumber(dur)
            if keep == nil and type(UI.cursor) == "table" and UI.cursor.item == item then
                keep = tonumber(UI.cursor.dur)
            end
            local keepEnch = ench
            if keepEnch == nil and type(UI.cursor) == "table" and UI.cursor.item == item then
                keepEnch = UI.cursor.ench
            end
            UI.cursor = { item = item, count = n, dur = keep, ench = keepEnch }
        end,
        maxStack = MaxStack,
        get = function(key) return SlotGet(key) end,
        set = function(key, item, count, dur, ench)
            return SlotSet(key, item, count, dur, ench) ~= false
        end,
        keyAt = SplitKeyAt,
        refresh = function() PT.BrewRefresh() end,
    }
end
-- 右键拖动：划过的每格放 1 个（同一格一次拖动只放一次）
-- 命中用 KeyAtPoint（含燃料位）：燃料位每次只折算 1 个，重复经过不会超烧
local function PaintAt(mx, my)
    if type(UI.cursor) ~= "table" then return false end
    local key = KeyAtPoint(mx, my)
    if key == nil then return false end
    UI.paintDone = UI.paintDone or {}
    if UI.paintDone[key] then return false end
    UI.paintDone[key] = true
    if not ClickAt(key, "mouse right") then return false end
    PT.BrewRefresh()
    return true
end
-- Shift+左键拖动：划过的格子逐格批量转移（方向由格子自己决定）
local function ShiftDragAt(mx, my)
    if type(UI.shiftVisited) ~= "table" then return false end
    local key = SplitKeyAt(mx, my)
    if key == nil or UI.shiftVisited[key] then return false end
    UI.shiftVisited[key] = true
    if not QuickTransfer(key) then return false end
    PT.BrewRefresh()
    return true
end
-- ---------------------------------------------------------------- 鼠标入口
-- 返回 true = 这次输入已被面板消费。
-- 面板是模态的：开着时一律吞掉鼠标输入（否则会在面板外面挥剑 / 挖方块），
-- 只有落在面板内、落在具体格子上的点击才真的改变数据。
function PT.BrewHandleMouse(key, down, shiftDown)
    if UI.visible ~= true then return false end
    UI.shiftDown = (shiftDown == true)
    local mx, my = GetMouse()
    if down ~= true then
        if key == "mouse left" then
            local committed = 0
            local engine = SplitEngine()
            -- 只结算本面板开的会话：别的面板（工作台 / 背包）留下的会话不归这里收
            if engine ~= nil and type(engine.SplitRelease) == "function" then
                local session = engine.UI.splitSession
                if session ~= nil and session.handler == UI.splitHandler then
                    committed = tonumber(engine.SplitRelease(session.handler, mx, my)) or 0
                end
            end
            local pending = UI.splitPressPending == true
            local start = UI.splitStart
            UI.splitPressPending, UI.splitStart = false, nil
            UI.splitHandler = nil
            UI.leftHeld, UI.shiftVisited = false, nil
            -- 一格都没分出去 = 一次普通单击
            if pending and committed < 1 and start ~= nil then
                if ClickAt(start, "mouse left") then PT.BrewRefresh() end
            end
        elseif key == "mouse right" then
            UI.rightHeld = false
            UI.paintDone = nil
        end
        if mx ~= nil then
            UpdateCursor(mx, my)
            PT.BrewUpdateHover()
            PT.BrewUpdateTooltip()
        end
        return true
    end
    if mx == nil then return true end
    UpdateCursor(mx, my)
    -- 关闭按钮在面板版图内但不在格子上，先单独判掉
    if key == "mouse left" and HitClose(mx, my) then
        PT.BrewClose()
        return true
    end
    local cellKey = KeyAtPoint(mx, my)
    if not InsidePanel(mx, my) then
        -- 面板外点击：左键整摞 / 右键 1 个丢到地上（与工作台一致）
        if type(UI.cursor) == "table" then
            local n = 1
            if key == "mouse left" then n = UI.cursor.count end
            local item, dur = UI.cursor.item, UI.cursor.dur
            if DropToWorld(Actor(), item, n, dur) then
                UI.cursor.count = UI.cursor.count - n
                if UI.cursor.count <= 0 then UI.cursor = nil end
                PT.BrewRefresh()
                UpdateCursor(mx, my)
            end
        end
        return true
    end
    if key == "mouse right" then
        UI.rightHeld = true
        UI.paintDone = nil
        if cellKey ~= nil then PaintAt(mx, my) end
        return true
    end
    if key ~= "mouse left" then return true end
    if UI.leftHeld then return true end
    UI.leftHeld = true
    if cellKey == nil then return true end
    local now = nil
    if type(GetRealTime) == "function" then
        local okNow, value = MCF_Invoke(GetRealTime)
        if okNow then now = tonumber(value) end
    end
    -- 双击（同一格 0.3 秒内第二次按下）：把同类物品并到鼠标上
    local last = UI.lastClick
    if UI.shiftDown ~= true and type(UI.cursor) == "table" and type(last) == "table"
        and last.key == cellKey and last.item == UI.cursor.item and now ~= nil
        and now >= last.time and (now - last.time) <= 0.3 then
        UI.lastClick = nil
        if CollectMatching(UI.cursor.item) then
            PT.BrewRefresh()
            UpdateCursor(mx, my)
        end
        return true
    end
    local entry = SlotGet(cellKey)
    UI.lastClick = (now ~= nil) and {
        key = cellKey, time = now,
        item = (type(entry) == "table") and entry.item or nil,
    } or nil
    -- Shift+左键空手：批量转移（酿造格 -> 背包，背包 -> 酿造格）
    if UI.shiftDown == true and type(UI.cursor) ~= "table" then
        UI.shiftVisited = { [cellKey] = true }
        if QuickTransfer(cellKey) then
            PT.BrewRefresh()
            UpdateCursor(mx, my)
        end
        return true
    end
    -- 手里有整摞：先挂平分会话，等鼠标移到别的格子才真正分（与工作台一致）
    if UI.shiftDown ~= true and type(UI.cursor) == "table"
        and (tonumber(UI.cursor.count) or 0) >= 2 then
        local engine = SplitEngine()
        if engine ~= nil and type(engine.SplitBegin) == "function"
            and SplitKeyAt(mx, my) ~= nil then
            local handler = BrewHandler()
            engine.SplitBegin(handler, cellKey, true)
            if engine.UI.splitSession ~= nil then
                UI.splitStart = cellKey
                UI.splitHandler = handler
                UI.splitPressPending = true
                return true
            end
        end
    end
    if ClickAt(cellKey, "mouse left") then
        PT.BrewRefresh()
        UpdateCursor(mx, my)
    end
    return true
end
-- ---------------------------------------------------------------- 便捷操作
-- 数字键 1..9：与背包 / 工作台一样，把鼠标指着的那摞送去快捷栏第 n 格
function PT.BrewQuickToHotbar(n, craftFirstPress)
    if UI.visible ~= true then return false end
    local actor = Actor()
    if actor == nil then return false end
    n = math.floor(tonumber(n) or 0)
    if n < 1 or n > 9 then return false end
    local P = MCFPlayers
    if type(P) ~= "table" or type(P.HotbarRange) ~= "function" then return false end
    local okRange, first, last = MCF_Invoke(P.HotbarRange)
    if not okRange then return false end
    first, last = tonumber(first), tonumber(last)
    if first == nil or last == nil then return false end
    local target = first + n - 1
    if target > last then return false end
    -- 按住连发：同一格只处理一次
    if craftFirstPress == false then return true end
    -- 手里拿着东西：与快捷栏第 n 格整组对调
    if type(UI.cursor) == "table" then
        -- BagSlot 返回活表：先快照，写完再挂回光标
        local dst = BagSlot(actor, target)
        local dstItem = dst and dst.item or nil
        local dstCount = dst and dst.count or 0
        local dstDur = dst and dst.dur or nil
        local dstEnch = dst and dst.ench or nil
-- 耐久 / 附魔跟格子走：整组对调双方各带原值（快捷栏里的附魔工具对调后不能变白板）
        if not BagSet(actor, target, UI.cursor.item, UI.cursor.count, UI.cursor.dur, UI.cursor.ench) then
            return false
        end
        UI.cursor = dstItem and { item = dstItem, count = dstCount, dur = dstDur, ench = dstEnch } or nil
        PT.BrewRefresh()
        return true
    end
    local mx, my = GetMouse()
    if mx == nil then return false end
    local cellKey = KeyAtPoint(mx, my)
    if cellKey == nil then return false end
    if cellKey == target then return true end
    local src = SlotGet(cellKey)
    local dst = BagSlot(actor, target)
    if src == nil and dst == nil then return false end
    if type(cellKey) == "string" then
        local index = IndexOfKey(cellKey)
        if index == nil or index == 2 then return false end
        -- 对调顺序：先清源格再写，任何一步失败都还原，绝不出现两份
        if not SlotSet(cellKey, nil, 0) then return false end
        if dst ~= nil then
            if not SlotSet(cellKey, dst.item, dst.count, dst.dur) then
                SlotSet(cellKey, src and src.item or nil, src and src.count or 0,
                    src and src.dur or nil)
                return false
            end
        end
        if src ~= nil then
            if not BagSet(actor, target, src.item, src.count, src.dur) then
                SlotSet(cellKey, src.item, src.count, src.dur)
                return false
            end
        elseif not BagSet(actor, target, nil, 0) then
            SlotSet(cellKey, nil, 0)
            return false
        end
        PT.BrewRefresh()
        return true
    end
    -- 背包格对调：先把两侧内容快照（BagSlot 返回活表，写完就变），再逐个写回
    local srcItem = src and src.item or nil
    local srcCount = src and src.count or 0
    local srcDur = src and src.dur or nil
    local dstItem = dst and dst.item or nil
    local dstCount = dst and dst.count or 0
    local dstDur = dst and dst.dur or nil
    if not BagSet(actor, cellKey, nil, 0) then return false end
    if not BagSet(actor, cellKey, dstItem, dstCount, dstDur) then
        BagSet(actor, cellKey, srcItem, srcCount, srcDur)
        return false
    end
    if not BagSet(actor, target, srcItem, srcCount, srcDur) then
        BagSet(actor, cellKey, srcItem, srcCount, srcDur)
        return false
    end
    PT.BrewRefresh()
    return true
end
-- Q 键：只丢鼠标指着的那一格（面板开着时由 players 的 Q 分支调用）
function PT.BrewDropHovered(actor, whole)
    if UI.visible ~= true then return false end
    if type(UI.cursor) == "table" then
        local n = whole and UI.cursor.count or 1
        local item, dur = UI.cursor.item, UI.cursor.dur
        if not DropToWorld(actor, item, n, dur) then return false end
        UI.cursor.count = UI.cursor.count - n
        if UI.cursor.count <= 0 then UI.cursor = nil end
        PT.BrewRefresh()
        return true
    end
    local mx, my = GetMouse()
    if mx == nil then return false end
    local cellKey = KeyAtPoint(mx, my)
    if cellKey == nil then return false end
    local entry = SlotGet(cellKey)
    if entry == nil then return false end
    local n = whole and entry.count or 1
    local left = entry.count - n
    if left > 0 then SlotSet(cellKey, entry.item, left, entry.dur) else SlotSet(cellKey, nil, 0) end
    if DropToWorld(actor, entry.item, n, entry.dur) then
        PT.BrewRefresh()
        return true
    end
    -- 丢不出去：原样放回，绝不悄悄少东西
    SlotSet(cellKey, entry.item, entry.count, entry.dur)
    return false
end
-- ---------------------------------------------------------------- 显示帧
-- 刷新 / 悬停 / 提示 / 拖动补刀都在显示帧里做（与背包、工作台一致）：
-- 物理帧只推进共同数据，控件一律留给显示帧。
function PT.BrewOnFrame(timeDelta, shiftDown)
    if UI.visible ~= true then
        if Exists("", CURSOR) or Exists("", CURSOR_COUNT) then
            WithScreen(function()
                DeleteOne(CURSOR, CURSOR_COUNT)
                DeleteOne("", CURSOR_COUNT)
                DeleteOne("", CURSOR)
            end)
        end
        return false
    end
    if not Exists("", ROOT) then
        -- 面板被引擎清掉：控件已被回收，这里只收状态。
        -- 手上的东西退回背包、镜头交还、平分会话还回引擎（同 BrewClose）。
        local actor = Actor()
        if type(UI.cursor) == "table" then
            local left = BagPut(actor, UI.cursor.item, UI.cursor.count)
            if left > 0 and not DropToWorld(actor, UI.cursor.item, left, UI.cursor.dur) then
                LogFile("cursor drop failed " .. tostring(UI.cursor.item))
            end
            UI.cursor = nil
        end
        local engine = MCFModules.inventory_ui
        if type(engine) == "table" and type(engine.UI) == "table"
            and type(engine.SplitCancel) == "function" then
            local session = engine.UI.splitSession
            if session ~= nil and session.handler == UI.splitHandler then
                MCF_Invoke(engine.SplitCancel)
            end
        end
        if type(MCFPlayers) == "table" and type(MCFPlayers.UIState) == "table"
            and type(MCFPlayers.UIState.Release) == "function" then
            MCF_Invoke(MCFPlayers.UIState.Release, "brew")
        end
        UI.visible = false
        UI.built = false
        UI.col, UI.row = nil, nil
        UI.leftHeld, UI.rightHeld, UI.shiftDown = false, false, false
        UI.splitHandler, UI.splitStart, UI.splitPressPending = nil, nil, false
        UI.shiftVisited, UI.paintDone, UI.lastClick = nil, nil, nil
        WithScreen(function()
            DeleteOne(CURSOR, CURSOR_COUNT)
            DeleteOne("", CURSOR_COUNT)
            DeleteOne("", CURSOR)
            DeleteOne("", HOVER)
        end)
        PT.BrewHideTooltip()
        ResetSetterCache()
        return false
    end
    UI.shiftDown = (shiftDown == true)
    PT.BrewRefresh()
    -- 面板每 200 显示帧留一行状态：和世界侧的 [MCF.ST] brew 物理帧日志对照，
    -- 就能区分"物理帧没推进"和"面板没刷新"这两种看起来一样的不动。
    if type(LogToFile) == "function" then
        local n = (tonumber(UI.diagTick) or 0) + 1
        UI.diagTick = n
        if n % 200 == 0 then
            local info = PT.BrewStateOf(UI.col, UI.row)
            MCF_Invoke(LogToFile, string.format(
                "[MCF.BrewUI] tick=%d active=%s prog=%s frac=%.2f fuelFrac=%.2f in=%s fuel=%s b1=%s b2=%s b3=%s",
                n,
                tostring(info and info.active),
                tostring(info and info.progress),
                tonumber(info and info.frac) or 0,
                tonumber(info and info.fuelFrac) or 0,
                tostring(info and info.input), tostring(info and info.fuel),
                tostring(info and info.bottle1), tostring(info and info.bottle2),
                tostring(info and info.bottle3)))
        end
    end
    local mx, my = GetMouse()
    if mx ~= nil then
        UpdateCursor(mx, my)
        if UI.rightHeld then PaintAt(mx, my) end
        if UI.leftHeld and UI.splitPressPending then
            local engine = SplitEngine()
            if engine ~= nil and type(engine.SplitHover) == "function" then
                local session = engine.UI.splitSession
                if session ~= nil and session.handler == UI.splitHandler then
                    engine.SplitHover(session.handler, mx, my)
                elseif session ~= nil then
                    -- 会话被别的面板接管了：本面板不再追着它推
                    UI.splitPressPending, UI.splitStart, UI.splitHandler = false, nil, nil
                end
            end
        end
        if UI.leftHeld and UI.shiftDown and type(UI.shiftVisited) == "table" then
            ShiftDragAt(mx, my)
        end
    end
    PT.BrewUpdateHover()
    PT.BrewUpdateTooltip()
    return true
end
-- 物理帧只负责面板存活判定（控件刷新交给显示帧）
function PT.BrewStep(frame)
    if UI.visible ~= true then return 0 end
    return 1
end
-- ---------------------------------------------------------------- 方块右键
-- 右键酿造台 -> 开面板。
-- 走 MCFRegistry 的 "block.interact" 钩子：挖掘系统在右键功能方块前先 Emit，
-- ctx.handled = true 就吃掉这次右键，不再走放置 / 挖掘。
local function OnBrewInteract(ctx)
    if type(ctx) ~= "table" or ctx.block ~= "brewing_stand" then return end
    if ctx.col == nil or ctx.row == nil then return end
    if PT.BrewOpen(ctx.col, ctx.row) then
        ctx.handled = true
    end
end
-- 绑定在模块装配时做一次；MCFRegistry 缺席（极早加载）时留到物理帧补绑
local boundBrew = false
-- 方块被拆：把五格里的东西吐出来，并关掉开着的面板。
-- 挖掘系统在方块消失时 Emit "block.break"，这里接住。
local function OnBrewBreak(ctx)
    if type(ctx) ~= "table" or ctx.block ~= "brewing_stand" then return end
    local col, row = tonumber(ctx.col), tonumber(ctx.row)
    if col == nil or row == nil then return end
    -- 面板正好开在这台上面 -> 先关（否则会继续往已经不存在的方块写数据）
    if UI.visible == true and UI.col == col and UI.row == row then
        PT.BrewClose()
    end
    local actor = Actor()
    PT.DropStation(col, row, function(item, count)
        -- 优先塞回背包，塞不下的丢到世界
        local left = BagPut(actor, item, count)
        if left > 0 then
            if type(mcf_items_drop_from_player) == "function" then
                -- x / y 传 nil 时由物品模块按当前人物位置落点
                local ok = MCF_Invoke(mcf_items_drop_from_player, item, left)
                if not ok then LogFile("drop failed " .. tostring(item)) end
            elseif not DropToWorld(actor, item, left) then
                LogFile("drop failed " .. tostring(item))
            end
        end
    end)
end
function PT.BindBrewStation()
    if boundBrew then return 1 end
    if type(MCFRegistry) ~= "table" or type(MCFRegistry.Bind) ~= "function" then return 0 end
    local okA = MCF_Invoke(MCFRegistry.Bind, "mcf_potions_brew", "block.interact", OnBrewInteract)
    local okB = MCF_Invoke(MCFRegistry.Bind, "mcf_potions_brew", "block.break", OnBrewBreak)
    if okA then
        boundBrew = true
        -- break 绑定失败不影响主流程（只是拆方块时不自动吐物）
        if not okB then LogFile("bind block.break failed") end
        return 1
    end
    return 0
end
-- ---------------------------------------------------------------- 外壳导出
-- 引擎回调与玩家模块派发都打在 MCFPotions（外壳表）上而非 PT 子表，
-- 所以交互入口必须同时挂到 Shell，否则 type(MCFPotions.BrewHandleMouse) 为 nil。
Shell.BrewHandleMouse = PT.BrewHandleMouse
Shell.BrewOnFrame = PT.BrewOnFrame
Shell.BrewQuickToHotbar = PT.BrewQuickToHotbar
Shell.BrewDropHovered = PT.BrewDropHovered
Shell.BrewStep = PT.BrewStep
Shell.BrewUpdateHover = PT.BrewUpdateHover
Shell.BrewUpdateTooltip = PT.BrewUpdateTooltip
Shell.BrewHideTooltip = PT.BrewHideTooltip
Shell.BrewRefresh = PT.BrewRefresh
Shell.BrewIsOpen = PT.BrewIsOpen
Shell.BrewClose = PT.BrewClose
Shell.BrewOpen = PT.BrewOpen
PT.BindBrewStation()
