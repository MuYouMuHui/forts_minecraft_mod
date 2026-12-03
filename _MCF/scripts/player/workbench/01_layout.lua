-- layout：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.workbench -- 本机模块上下文
-- player/workbench.lua —— 工作台 3x3 合成界面
MCFPlayers = MCFPlayers or {}
__MCF_SCOPE.P = MCFPlayers
__MCF_SCOPE.WB = __MCF_SCOPE.P.Workbench or {}
__MCF_SCOPE.P.Workbench = __MCF_SCOPE.WB
__MCF_SCOPE.EMPTY_SPRITE = "MCFP_EMPTY"
__MCF_SCOPE.ROOT = "MCFP_WB_ROOT"
__MCF_SCOPE.LIST_BG = "MCFP_WB_LISTBG"
__MCF_SCOPE.TITLE = "MCFP_WB_TITLE"
__MCF_SCOPE.CLOSE = "MCFP_WB_CLOSE"
__MCF_SCOPE.CRAFT_BTN = "MCFP_WB_CRAFT"
__MCF_SCOPE.RESULT = "MCFP_WB_RESULT"
__MCF_SCOPE.CELL_PREFIX = "MCFP_WB_CELL_"
__MCF_SCOPE.COUNT_PREFIX = "MCFP_WB_CNT_"
__MCF_SCOPE.HINT = "MCFP_WB_HINT"
__MCF_SCOPE.CELLS = 9
-- 工作台容器贴图（176x166 放大 2 倍 = 352x332）
__MCF_SCOPE.ATLAS_W, __MCF_SCOPE.ATLAS_H = 176, 166
__MCF_SCOPE.ATLAS_SCALE = 2
__MCF_SCOPE.CELL_POS = {
    { x = 30, y = 17 }, { x = 48, y = 17 }, { x = 66, y = 17 },
    { x = 30, y = 35 }, { x = 48, y = 35 }, { x = 66, y = 35 },
    { x = 30, y = 53 }, { x = 48, y = 53 }, { x = 66, y = 53 },
}
-- 结果槽（实测 120..143 / 31..54，是普通格的两倍大，这里居中放图标）
__MCF_SCOPE.RESULT_POS = { x = 120, y = 31 }
-- 玩家物品栏：贴图里自带的 3x9 + 快捷栏 1x9。
-- 实测 slot 原点：主栏 x = 8 + 18c，y = 84 / 102 / 120；快捷栏 y = 142
__MCF_SCOPE.INV_COLS = 9
__MCF_SCOPE.INV_ROWS = 3
__MCF_SCOPE.INV_ORIGIN = { x = 8, y = 84 }
__MCF_SCOPE.HOTBAR_ORIGIN = { x = 8, y = 142 }
__MCF_SCOPE.SLOT_STEP = 18
-- 每个物品栏槽位一个图标控件 + 一个数量文字
__MCF_SCOPE.SLOT_ICON = "MCFP_WB_SLOT_"
__MCF_SCOPE.SLOT_COUNT = "MCFP_WB_SLOTN_"
-- 悬停框（和背包同一张按缩放生成的白框）
__MCF_SCOPE.HOVER = "MCFP_WB_HOVER"
-- 鼠标上拿着的那一摞（和工作台格子一样，拿起就该跟着鼠标走）
__MCF_SCOPE.CURSOR = "MCFP_WB_CURSOR"
__MCF_SCOPE.CURSOR_COUNT = "MCFP_WB_CURSORN"
__MCF_SCOPE.ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
__MCF_SCOPE.ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
__MCF_SCOPE.WB.visible = false
__MCF_SCOPE.WB.built = false
__MCF_SCOPE.WB.cell = nil  -- { col =, row = } 打开的是哪一台工作台
__MCF_SCOPE.WB.cells = {}  -- 本机渲染缓存：1..9 -> { item=, count=, dur= }
__MCF_SCOPE.WB.cellBars = {}  -- 合成格耐久条账本：1..9 -> 上次画的状态
__MCF_SCOPE.WB.slotBars = {}  -- 背包格耐久条账本：1..36 -> 上次画的状态
-- 附魔遮罩：cache 记每格上次精灵，clock 按秒累计后换算成 60 帧计数（和背包 / 快捷栏同速）
__MCF_SCOPE.WB.glintCache = {}
__MCF_SCOPE.WB.glintClock = 0
__MCF_SCOPE.WB.glintCounter = 0
__MCF_SCOPE.WB.matched = nil
__MCF_SCOPE.WB.signature = ""
__MCF_SCOPE.WB.status = ""
__MCF_SCOPE.WB.actorId = nil
__MCF_SCOPE.WB.playerKey = nil
__MCF_SCOPE.WB.dropSeq = 0
__MCF_SCOPE.WB.rightHeld = false
__MCF_SCOPE.WB.paintDone = nil
-- Shift+右键长按计时：按住不动 ≥ 0.35 秒 = 原地开始平均分配（见 03_interaction）
__MCF_SCOPE.WB.rightPressAt = nil
__MCF_SCOPE.WB.splitCommitted = false
__MCF_SCOPE.WB.lastClickSlot = nil
__MCF_SCOPE.WB.lastClickTime = nil
function __MCF_SCOPE.SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Players] workbench: " .. tostring(msg))
    end
end
-- 每帧失败分支专用：一坏就逐帧刷屏，只写 log.txt 不刷控制台
function __MCF_SCOPE.SubLogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] workbench: " .. tostring(msg))
    else
        __MCF_SCOPE.SubLog(msg)
    end
end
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
        __MCF_SCOPE.SubLogFile("ui error: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
function __MCF_SCOPE.Exists()
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, "", __MCF_SCOPE.ROOT)
    return ok and value == true
end
function __MCF_SCOPE.ExistsControl(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, parent, name)
    return ok and value == true
end
function __MCF_SCOPE.DeleteOne(parent, name)
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, parent, name)
    end
end
-- 控件写入的值缓存 ------------------------------------------------------------
-- WB.Refresh 每显示帧全量刷 9+1+36 格（约 92 次写），其中 SetText(ROOT, HINT, ...)
-- 的父节点是面板底板，SetControlText 会重算它下面的全部动态布局（API 文档明写很贵）。
-- 这里在低层 setter 做"值没变就不下发"；控件重建处必须调 ResetSetterCache()。
local setterCache = {}
local function ResetSetterCache()
    for k in pairs(setterCache) do setterCache[k] = nil end
end
local function CacheKey(kind, parent, name)
    return kind .. "\1" .. tostring(parent) .. "\1" .. tostring(name)
end
function __MCF_SCOPE.ResetSetterCache()
    ResetSetterCache()
end
function __MCF_SCOPE.SetText(parent, name, text)
    if type(SetControlText) ~= "function" then return end
    text = tostring(text or "")
    local key = CacheKey("T", parent, name)
    if setterCache[key] == text then return end
    if MCF_Invoke(SetControlText, parent, name, text) then setterCache[key] = text end
end
function __MCF_SCOPE.SetColour(parent, name, colour)
    if type(SetControlColour) ~= "function" then return end
-- 颜色都是模块级常量（COL_OK / COL_NO …），引用相等即可
    local key = CacheKey("C", parent, name)
    if setterCache[key] == colour then return end
    if MCF_Invoke(SetControlColour, parent, name, colour) then setterCache[key] = colour end
end
function __MCF_SCOPE.SetSprite(parent, name, sprite)
    local key = CacheKey("I", parent, name)
    if setterCache[key] == sprite then return true end
    if type(SetControlSpriteByParent) == "function" then
        local ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok then
            setterCache[key] = sprite
            return true
        end
    end
    if type(SetControlSprite) == "function" then
        local ok = MCF_Invoke(SetControlSprite, name, sprite)
        if ok then setterCache[key] = sprite end
        return ok
    end
    return false
end
function __MCF_SCOPE.MakeColour(r, g, b, a)
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
    end
    return { r = r, g = g, b = b, a = a }
end
__MCF_SCOPE.COL_TITLE = __MCF_SCOPE.MakeColour(255, 226, 120, 255)
__MCF_SCOPE.COL_OK = __MCF_SCOPE.MakeColour(120, 225, 140, 255)
__MCF_SCOPE.COL_NO = __MCF_SCOPE.MakeColour(150, 150, 158, 255)
__MCF_SCOPE.COL_BAD = __MCF_SCOPE.MakeColour(235, 120, 120, 255)
-- 布局（单位：屏幕像素）
function __MCF_SCOPE.Settings()
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    local scale = 2
    if type(inv) == "table" then
        local v = math.floor(tonumber(inv.scale) or 2)
        if v >= 1 and v <= 4 then scale = v end
    end
    return scale
end
-- 面板左上角：读配置，三级优先（见下面 PanelOrigin）：
-- 1) MCFActors.Settings.Inventory.workbenchX / workbenchY（本模组配置，最具体）
-- 2) _mcf_functions 模块的 StationX / StationY（工作台 / 熔炉 / 箱子共用同一份，
-- 在 _MCF_world/modules/functions/config/config.lua 里）
-- 3) 内置兜底 250 / 70
-- 跨模块取值只在第一次开面板时问一次（CallScript 不能每帧调），结果缓存在
-- __MCF_SCOPE.workbenchOrigin 里；改配置后重开面板 / 重开一局生效。
__MCF_SCOPE.WORKBENCH_X = 250
__MCF_SCOPE.WORKBENCH_Y = 70
__MCF_SCOPE.workbenchOrigin = nil  -- 缓存：{ x, y }
local originTried = false
local function FetchStationOrigin()
    if originTried then return nil end
    originTried = true
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return nil end
    if type(MCF_Invoke) ~= "function" then return nil end
    local ok, res = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        "mcf_functions_station_pos", {}, nil)
    if not ok or type(res) ~= "table" then return nil end
    local x = tonumber(res.x)
    local y = tonumber(res.y)
    if x == nil or y == nil then return nil end
    return x, y
end
local function PanelOrigin()
    if __MCF_SCOPE.workbenchOrigin ~= nil then
        return __MCF_SCOPE.workbenchOrigin[1], __MCF_SCOPE.workbenchOrigin[2]
    end
-- 逐轴覆盖：写了一个轴就只盖这一个轴，另一个轴继续跟 StationX/StationY 走
    local x, y = __MCF_SCOPE.WORKBENCH_X, __MCF_SCOPE.WORKBENCH_Y
    local vx, vy = nil, nil
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    if type(inv) == "table" then
        vx = tonumber(inv.workbenchX)
        vy = tonumber(inv.workbenchY)
    end
    if vx ~= nil then x = vx end
    if vy ~= nil then y = vy end
-- 有一轴没被本模组配置覆盖 → 问功能模块要 StationX / StationY（和熔炉 / 箱子对齐）
    if vx == nil or vy == nil then
        local sx, sy = FetchStationOrigin()
        if sx ~= nil then
            if vx == nil then x = sx end
            if vy == nil then y = sy end
        end
    end
    __MCF_SCOPE.workbenchOrigin = { x, y }
    return x, y
end
__MCF_SCOPE.PanelOrigin = PanelOrigin
-- 改配置后想立刻重新取：面板重建前调一下（不清缓存时 CellRect 之类不会每帧问跨模块）
function __MCF_SCOPE.ResetPanelOrigin()
    __MCF_SCOPE.workbenchOrigin = nil
    originTried = false
end
local panelGeometry
function __MCF_SCOPE.Geometry(refresh)
    if panelGeometry and not refresh then return panelGeometry end
    local px, py = PanelOrigin()
    local screen = mcf_container_ui_metrics()
    local fit = MCF_FitContainer(__MCF_SCOPE.ATLAS_W, __MCF_SCOPE.ATLAS_H, __MCF_SCOPE.Settings(),
        px, py, screen.w, screen.h)
    local scale = fit.Unit
    px, py = fit.X, fit.Y
    panelGeometry = {
        scale = scale,
        width = __MCF_SCOPE.ATLAS_W * scale,
        height = __MCF_SCOPE.ATLAS_H * scale,
        x = px,
        y = py,
        unitX = scale,
        unitY = scale,
        iconSize = 16 * scale,
        slotStep = 18 * scale,
    }
    return panelGeometry
end
function __MCF_SCOPE.ToScreen(pos, g)
    return g.x + pos.x * g.unitX, g.y + pos.y * g.unitY
end
function __MCF_SCOPE.CellRect(index, g)
    local p = __MCF_SCOPE.CELL_POS[index]
    local x, y = __MCF_SCOPE.ToScreen(p, g)
-- 贴图里格子是 16x16，图标就按 16x16 放（不内缩，和 MC 差不多）
    return x, y, g.iconSize, g.iconSize
end
function __MCF_SCOPE.ResultRect(g)
-- 结果槽 24x24：图标 16x16 居中 -> 内缩 4 像素
    local x, y = __MCF_SCOPE.ToScreen(__MCF_SCOPE.RESULT_POS, g)
    return x + 4 * g.unitX, y + 4 * g.unitY, g.iconSize, g.iconSize
end
-- 物品栏槽号 -> 屏幕矩形。槽号沿用玩家模块的 1..36（前 27 主栏，后 9 快捷栏）。
function __MCF_SCOPE.SlotPos(slot, g)
    if slot >= 1 and slot <= __MCF_SCOPE.INV_COLS * __MCF_SCOPE.INV_ROWS then
        local idx = slot - 1
        return __MCF_SCOPE.INV_ORIGIN.x + (idx % __MCF_SCOPE.INV_COLS) * __MCF_SCOPE.SLOT_STEP,
            __MCF_SCOPE.INV_ORIGIN.y + math.floor(idx / __MCF_SCOPE.INV_COLS) * __MCF_SCOPE.SLOT_STEP
    end
    local idx = slot - __MCF_SCOPE.INV_COLS * __MCF_SCOPE.INV_ROWS - 1
    return __MCF_SCOPE.HOTBAR_ORIGIN.x + idx * __MCF_SCOPE.SLOT_STEP, __MCF_SCOPE.HOTBAR_ORIGIN.y
end
function __MCF_SCOPE.SlotRectAt(slot, g)
    local px, py = __MCF_SCOPE.SlotPos(slot, g)
    local x, y = __MCF_SCOPE.ToScreen({ x = px, y = py }, g)
    return x, y, g.iconSize, g.iconSize
end
__MCF_SCOPE.WB.SlotRectAt = __MCF_SCOPE.SlotRectAt
-- 鼠标落在哪个物品栏槽（1..36）；不是返回 nil
function __MCF_SCOPE.WB.SlotAtPoint(mx, my)
    local g = __MCF_SCOPE.Geometry()
    local total = __MCF_SCOPE.INV_COLS * (__MCF_SCOPE.INV_ROWS + 1)
    for slot = 1, total do
        local x, y, w, h = __MCF_SCOPE.SlotRectAt(slot, g)
        local pad = (g.slotStep - g.iconSize) / 2 -- [Codex 2026-11-20] Full slot pitch for hit testing.
        x, y, w, h = x - pad, y - pad, g.slotStep, g.slotStep
        if mx >= x and mx < x + w and my >= y and my < y + h then return slot end
    end
    return nil
end
-- 鼠标落在哪一格（1..9）
function __MCF_SCOPE.WB.CellAtPoint(mx, my)
    local g = __MCF_SCOPE.Geometry()
    for i = 1, __MCF_SCOPE.CELLS do
        local x, y, w, h = __MCF_SCOPE.CellRect(i, g)
        local pad = (g.slotStep - g.iconSize) / 2 -- [Codex 2026-11-20]
        x, y, w, h = x - pad, y - pad, g.slotStep, g.slotStep
        if mx >= x and mx < x + w and my >= y and my < y + h then return i end
    end
    return nil
end
function __MCF_SCOPE.WB.ResultAtPoint(mx, my)
    local g = __MCF_SCOPE.Geometry()
    local x, y, w, h = __MCF_SCOPE.ResultRect(g)
    if mx >= x and mx < x + w and my >= y and my < y + h then return true end
    return false
end
function __MCF_SCOPE.WB.Contains(mx, my)
    local g = __MCF_SCOPE.Geometry()
    return mx >= g.x and mx <= g.x + g.width
        and my >= g.y and my <= g.y + g.height
end
-- 跨模组：提交 / 扣材料
function __MCF_SCOPE.CallFunctions(fnName, args)
    if type(MCF_CallScript) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1, fnName, args or {}, nil)
    if not ok then return nil end
    if type(ret) == "table" and ret.ok == false then return nil end
    if type(ret) == "table" and ret.data ~= nil then return ret.data end
    return ret
end
-- 把 9 个格子打包提交；内容没变就复用上次结果（避免每帧跨模组）
function __MCF_SCOPE.WB.Submit()
    -- 起床战争禁用合成（需求）：直接当成"没有配方"，结果槽永远空着。
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.CraftBlocked) == "function" then
        local okBlk, blocked = MCF_Invoke(Grid.BedWars.CraftBlocked)
        if okBlk and blocked == true then
            __MCF_SCOPE.WB.matched = nil
            __MCF_SCOPE.WB.signature = ""
            return nil
        end
    end
    local cells, any = {}, false
    local sig = {}
    for i = 1, __MCF_SCOPE.CELLS do
        local entry = __MCF_SCOPE.WB.cells[i]
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
            cells[i] = { item = entry.item, count = math.floor(entry.count) }
            any = true
            sig[i] = entry.item .. "x" .. tostring(math.floor(entry.count))
        else
            cells[i] = false
            sig[i] = "-"
        end
    end
    sig = table.concat(sig, "|")
    if not any then
        __MCF_SCOPE.WB.matched = nil
        __MCF_SCOPE.WB.signature = ""
        return nil
    end
    if sig == __MCF_SCOPE.WB.signature and __MCF_SCOPE.WB.matched ~= nil then
        return __MCF_SCOPE.WB.matched
    end
    local result = __MCF_SCOPE.CallFunctions("mcf_craft_match", { cells, 3 })
    __MCF_SCOPE.WB.signature = sig
    if type(result) == "table" and result.matched == true then
        __MCF_SCOPE.WB.matched = result
        return result
    end
    __MCF_SCOPE.WB.matched = nil
    return nil
end
-- 从数据层读一次（打开 / 收到同步时用）
function __MCF_SCOPE.WB.SyncCells(actor)
    __MCF_SCOPE.WB.cells = {}
    if actor == nil or __MCF_SCOPE.P.BenchSlot == nil then return end
    for i = 1, __MCF_SCOPE.CELLS do
        local entry = __MCF_SCOPE.P.BenchSlot(actor, i)
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
            __MCF_SCOPE.WB.cells[i] = { item = entry.item, count = entry.count,
                dur = tonumber(entry.dur), ench = entry.ench }
        end
    end
    __MCF_SCOPE.WB.signature = ""
end
-- 写一格（数据 + 广播）；dur 可选 = 随格携带的耐久（工具在 3x3 里拿起 / 放下不回满）
-- ench 可选 = 随格携带的附魔（附魔工具在 3x3 里拿放不掉词条）
function __MCF_SCOPE.SetCell(actor, index, item, count, dur, ench)
    if actor == nil or __MCF_SCOPE.P.SetBenchSlot == nil then return false end
    local ok = __MCF_SCOPE.P.SetBenchSlot(actor, index, item, count, dur, ench)
    if ok then
        if type(item) == "string" and item ~= "" and (tonumber(count) or 0) > 0 then
-- 耐久 / 附魔以数据层落表值为准（同物品残量回写时 SetBenchSlot 会沿用旧值，
-- 本地缓存跟着存同一份，tooltip 的"耐久 X / Y"与词条行才不会出错）
            local stored = type(__MCF_SCOPE.P.BenchSlot) == "function"
                and __MCF_SCOPE.P.BenchSlot(actor, index) or nil
            __MCF_SCOPE.WB.cells[index] = {
                item = item,
                count = math.floor(tonumber(count)),
                dur = type(stored) == "table" and tonumber(stored.dur) or tonumber(dur),
                ench = type(stored) == "table" and stored.ench or nil,
            }
        else
            __MCF_SCOPE.WB.cells[index] = nil
        end
        local pid = actor.playerId or actor.id
        if type(SendScriptEvent) == "function" and pid ~= nil then
            local payload = tostring(pid) .. "|" .. tostring(index) .. "|"
                .. tostring(item or "") .. "|" .. tostring(count or 0) .. "|"
                .. (tonumber(dur) ~= nil and tostring(math.floor(tonumber(dur))) or "")
            MCF_Invoke(SendScriptEvent, "MCF_PlayerBenchSet",
                string.format("%q", payload), MCF_Target("_mcf_players"), true)
        end
    end
    return ok
end
__MCF_SCOPE.WB.SetCell = __MCF_SCOPE.SetCell
-- 鼠标上那摞（工作台有自己的光标，和背包互不干扰）
__MCF_SCOPE.WB.cursor = nil
function __MCF_SCOPE.MaxStackOf(item)
    if type(__MCF_SCOPE.P.MaxStackOf) == "function" then return __MCF_SCOPE.P.MaxStackOf(item) end
    return 64
end
-- 物品 -> 图标精灵名。
__MCF_SCOPE.spriteCache = {}
function __MCF_SCOPE.ItemIcon(item)
    if type(item) ~= "string" or item == "" then return __MCF_SCOPE.EMPTY_SPRITE end
    if type(__MCF_SCOPE.P.UI) == "table" and type(__MCF_SCOPE.P.UI.itemSprites) == "table" then
        local cached = __MCF_SCOPE.P.UI.itemSprites[item]
        if type(cached) == "string" and cached ~= "" then return cached end
    end
    local hit = __MCF_SCOPE.spriteCache[item]
    if hit ~= nil then return hit end
    local sprite = __MCF_SCOPE.EMPTY_SPRITE
-- 物品模块已并入本模组：直接调同环境的全局函数，不再走 MCF_CallScript
    if type(mcf_items_define) == "function" then
        local ok, ret = MCF_Invoke(mcf_items_define, item)
        if ok and type(ret) == "table" then
            local def = (ret.data ~= nil) and ret.data or ret
            if type(def) == "table" then
-- 和背包一致：优先等距小方块图标，其次方块贴图
                local icon = def.blockIcon
                if type(icon) ~= "string" or icon == "" then icon = def.sprite end
                if type(icon) == "string" and icon ~= "" then sprite = icon end
            end
        end
    end
    if sprite ~= __MCF_SCOPE.EMPTY_SPRITE then __MCF_SCOPE.spriteCache[item] = sprite end
    return sprite
end
__MCF_SCOPE.WB.ItemIcon = __MCF_SCOPE.ItemIcon
function __MCF_SCOPE.ItemLabel(item)
    if type(__MCF_SCOPE.P.LabelOf) == "function" then return __MCF_SCOPE.P.LabelOf(item) end
    return tostring(item)
end
-- 把光标上的东西放回背包（放不下返回剩余数量）
function __MCF_SCOPE.ReturnCursorToInventory(actor, count)
    local cursor = __MCF_SCOPE.WB.cursor
    if cursor == nil then return 0 end
    local n = math.floor(tonumber(count) or cursor.count)
    if n <= 0 then return 0 end
    if n > cursor.count then n = cursor.count end
    local left = n
    if actor ~= nil and type(__MCF_SCOPE.P.Slot) == "function" and type(__MCF_SCOPE.P.SetSlot) == "function" then
        local maxStack = __MCF_SCOPE.MaxStackOf(cursor.item)
        for i = 1, (__MCF_SCOPE.P.SLOT_COUNT or 0) do
            if left <= 0 then break end
            local entry = __MCF_SCOPE.P.Slot(actor, i)
            if type(entry) ~= "table" then
                local put = math.min(maxStack, left)
-- 耐久 / 附魔跟着光标走：退回空槽的工具不能洗成满耐久、不能掉词条
                __MCF_SCOPE.P.SetSlot(actor, i, cursor.item, put, cursor.dur, cursor.ench)
                __MCF_SCOPE.WB.BroadcastSlot(actor, i)
                left = left - put
            elseif entry.item == cursor.item and entry.count < maxStack then
                local put = math.min(maxStack - entry.count, left)
                if put > 0 then
                    __MCF_SCOPE.P.SetSlot(actor, i, entry.item, entry.count + put)
                    __MCF_SCOPE.WB.BroadcastSlot(actor, i)
                    left = left - put
                end
            end
        end
    end
    cursor.count = cursor.count - (n - left)
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return left
end
__MCF_SCOPE.WB.ReturnCursorToInventory = __MCF_SCOPE.ReturnCursorToInventory
function __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
    if type(SendScriptEvent) ~= "function" or actor == nil or __MCF_SCOPE.P.Slot == nil then return end
    local entry = __MCF_SCOPE.P.Slot(actor, slot)
    local item, count = "", 0
    if type(entry) == "table" and type(entry.item) == "string" then
        item = entry.item
        count = math.floor(tonumber(entry.count) or 0)
    end
    local payload = tostring(actor.playerId or actor.id) .. "|" .. tostring(slot)
        .. "|" .. item .. "|" .. tostring(count)
    MCF_Invoke(SendScriptEvent, "MCF_PlayerInventorySet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
end
-- 丢到地上（广播掉落物）
function __MCF_SCOPE.WB.DropCursor(actor, count)
    local cursor = __MCF_SCOPE.WB.cursor
    if cursor == nil or actor == nil then return false end
    local n = math.floor(tonumber(count) or cursor.count)
    if n <= 0 then return false end
    if n > cursor.count then n = cursor.count end
    if type(MCFActors) ~= "table" or type(MCFActors.BroadcastDrop) ~= "function" then
        return false
    end
    local unit = tonumber(actor.unit) or 128
    local up = 1
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table" then
        local v = MCFActors.Control.UpSign
        if v == 1 or v == -1 then up = v end
    end
    __MCF_SCOPE.WB.dropSeq = __MCF_SCOPE.WB.dropSeq + 1
    local key = string.format("wb:%s:%s:%s",
        tostring(actor.playerId or actor.id), tostring(__MCF_SCOPE.WB.dropSeq),
        tostring(cursor.item))
    local vx, vy = (actor.facing or 1) * unit * 6, up * unit * 1.0
    if type(MCFActors) == "table" and type(MCFActors.MouseWorldRaw) == "function" then
        local ok2, wx, wy = MCF_Invoke(MCFActors.MouseWorldRaw)
        if ok2 and wx ~= nil and wy ~= nil and actor.x ~= nil then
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
    if type(MCFActors) ~= "table" or type(MCFActors.BroadcastDrop) ~= "function" then
        return false
    end
    local ok = MCF_Invoke(MCFActors.BroadcastDrop, cursor.item, n, dropX, dropY, key, vx, vy,
        nil, cursor.dur, cursor.ench)
    if not ok then return false end
    cursor.count = cursor.count - n
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return true
end
-- Q 键：只丢鼠标悬浮的那一格（工作台打开时由 players 的 Q 分支调用）
-- 优先级：光标里拖着的那摞 → 合成格 → 背包格。
function __MCF_SCOPE.MouseXY()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if not ok or type(pos) ~= "table" then return nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if x == nil or y == nil or x ~= x or y ~= y then return nil, nil end
    return x, y
end
function __MCF_SCOPE.WB.DropHovered(actor, wholeStack)
    if __MCF_SCOPE.WB.visible ~= true then return false end
    if type(__MCF_SCOPE.WB.cursor) == "table" and (tonumber(__MCF_SCOPE.WB.cursor.count) or 0) > 0 then
        local n = 1
        if wholeStack then n = tonumber(__MCF_SCOPE.WB.cursor.count) or 1 end
        return __MCF_SCOPE.WB.DropCursor(actor, n) == true
    end
    local mx, my = __MCF_SCOPE.MouseXY()
    if mx == nil then return false end
    local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
    if cell ~= nil then
        local entry = __MCF_SCOPE.WB.cells and __MCF_SCOPE.WB.cells[cell] or nil
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
            return false
        end
        local have = math.floor(tonumber(entry.count) or 0)
        if have <= 0 then return false end
        local n = have
        if wholeStack ~= true then n = 1 end
-- 先进光标再丢：BroadcastDrop 成功才扣数量，失败就整个还原，物品不会丢没（耐久 / 附魔跟光标走）
        __MCF_SCOPE.WB.cursor = { item = entry.item, count = n, dur = entry.dur, ench = entry.ench }
        local left = have - n
        if left > 0 then
            __MCF_SCOPE.SetCell(actor, cell, entry.item, left, entry.dur)
        else
            __MCF_SCOPE.SetCell(actor, cell, nil, 0)
        end
        if __MCF_SCOPE.WB.DropCursor(actor, n) then return true end
        __MCF_SCOPE.WB.cursor = nil
        __MCF_SCOPE.SetCell(actor, cell, entry.item, have, entry.dur, entry.ench)
        return false
    end
    local slot = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
    if slot ~= nil and MCFPlayers.UI ~= nil
        and type(MCFPlayers.UI.DropSlot) == "function" then
        local ok, dropped = MCF_Invoke(MCFPlayers.UI.DropSlot, actor, slot,
            wholeStack and nil or 1)
        return ok and dropped == true
    end
    return false
end
-- 交互
-- 耐久 / 附魔跟摞走：拿起的 entry.dur / entry.ench 放进光标，放下 / 交换时原样写回
-- （工具在工作台 3x3 里挪动不回满、不掉词条）
function __MCF_SCOPE.ClickCell(actor, index, button)
    if button == "mouse right" then
        __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
        __MCF_SCOPE.WB.paintDone[index] = true
    end
    local entry = __MCF_SCOPE.WB.cells[index]
    local cursor = __MCF_SCOPE.WB.cursor
    if button == "mouse left" then
        if cursor == nil then
            if entry == nil then return false end
            __MCF_SCOPE.WB.cursor = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            __MCF_SCOPE.SetCell(actor, index, nil, 0)
            return true
        end
        if entry == nil then
            __MCF_SCOPE.SetCell(actor, index, cursor.item, cursor.count, cursor.dur, cursor.ench)
            __MCF_SCOPE.WB.cursor = nil
            return true
        end
        if entry.item == cursor.item then
            local space = __MCF_SCOPE.MaxStackOf(entry.item) - entry.count
            local move = math.min(space, cursor.count)
            if move <= 0 then return false end
            __MCF_SCOPE.SetCell(actor, index, entry.item, entry.count + move)
            cursor.count = cursor.count - move
            if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
            return true
        end
        local old = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
        __MCF_SCOPE.SetCell(actor, index, cursor.item, cursor.count, cursor.dur, cursor.ench)
        __MCF_SCOPE.WB.cursor = old
        return true
    end
-- 右键：拿一半 / 放 1 个
    if cursor == nil then
        if entry == nil then return false end
        local take = math.ceil(entry.count / 2)
        __MCF_SCOPE.WB.cursor = { item = entry.item, count = take, dur = entry.dur, ench = entry.ench }
        local left = entry.count - take
        if left > 0 then
            __MCF_SCOPE.SetCell(actor, index, entry.item, left, entry.dur)
        else
            __MCF_SCOPE.SetCell(actor, index, nil, 0)
        end
        __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
        __MCF_SCOPE.WB.paintDone[index] = true
        return true
    end
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.MaxStackOf(entry.item) then return false end
    if entry == nil then
        __MCF_SCOPE.SetCell(actor, index, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.SetCell(actor, index, entry.item, entry.count + 1)
    end
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return true
end
-- 右键拖动（不按 Shift）：经过的格子每格放 1 个
function __MCF_SCOPE.PaintCell(actor, index)
    local cursor = __MCF_SCOPE.WB.cursor
    if cursor == nil then return false end
    __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
    if __MCF_SCOPE.WB.paintDone[index] then return false end
    local entry = __MCF_SCOPE.WB.cells[index]
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.MaxStackOf(entry.item) then return false end
    __MCF_SCOPE.WB.paintDone[index] = true
    if entry == nil then
        __MCF_SCOPE.SetCell(actor, index, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.SetCell(actor, index, entry.item, entry.count + 1)
    end
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return true
end
-- 点结果槽：按功能模块算出的结果扣格子，产物进光标
function __MCF_SCOPE.WB.TakeResult(actor, targetSlot)
    local result = __MCF_SCOPE.WB.Submit()
    if result == nil or result.recipe == nil then return false end
    -- [Codex 2026-11-20] One craft may fill an empty or compatible numbered slot.
    local output = result.recipe.output
    local targetCount = nil
    if targetSlot ~= nil then
        if type(output) ~= "table" or type(output.item) ~= "string" or output.item == "" then return false end
        local made = tonumber(output.count) or 1
        if made < 1 or made ~= math.floor(made) then return false end
        local dst = __MCF_SCOPE.P.Slot(actor, targetSlot)
        if dst ~= nil and (type(dst) ~= "table" or dst.item ~= output.item) then return false end
        targetCount = (dst and tonumber(dst.count) or 0) + made
        if targetCount > __MCF_SCOPE.MaxStackOf(output.item) then return false end
    end
    local cells = {}
    for i = 1, __MCF_SCOPE.CELLS do cells[i] = __MCF_SCOPE.WB.cells[i] or false end
    local consumed = __MCF_SCOPE.CallFunctions("mcf_craft_consume_grid",
        { cells, 3, result.recipe.id })
    local after = nil
    if type(consumed) == "table" and type(consumed.cells) == "table" then
        after = consumed.cells
    end
    if after == nil then
        __MCF_SCOPE.WB.signature = ""
        return false
    end
    if targetSlot ~= nil then
        if not __MCF_SCOPE.P.SetSlot(actor, targetSlot, output.item, targetCount) then return false end
        __MCF_SCOPE.WB.BroadcastSlot(actor, targetSlot) -- [Codex 2026-11-20]
    end
    for i = 1, __MCF_SCOPE.CELLS do
        local cell = after[i]
        if type(cell) == "table" and type(cell.item) == "string"
            and (tonumber(cell.count) or 0) > 0 then
-- 剩余材料回格：配方扣减不负责搬耐久，同物品沿用原格耐久与附魔（工具类原料不回满、不掉词条）
            local prev = __MCF_SCOPE.WB.cells[i]
            local cellDur = cell.dur
            local cellEnch = cell.ench
            if type(prev) == "table" and prev.item == cell.item then
                if cellDur == nil then cellDur = prev.dur end
                if cellEnch == nil then cellEnch = prev.ench end
            end
            __MCF_SCOPE.SetCell(actor, i, cell.item, cell.count, cellDur, cellEnch)
        else
            __MCF_SCOPE.SetCell(actor, i, nil, 0)
        end
    end
    if targetSlot ~= nil then
        __MCF_SCOPE.WB.signature = "" -- [Codex 2026-11-20]
        return true
    end
    local out = result.recipe.output
    if __MCF_SCOPE.WB.cursor ~= nil and (__MCF_SCOPE.WB.cursor.item ~= out.item
        or __MCF_SCOPE.WB.cursor.count + out.count > __MCF_SCOPE.MaxStackOf(out.item)) then
        local left = __MCF_SCOPE.ReturnCursorToInventory(actor, __MCF_SCOPE.WB.cursor.count)
        if left > 0 then __MCF_SCOPE.WB.DropCursor(actor, left) end
    end
    if __MCF_SCOPE.WB.cursor == nil then
-- 新合成的工具是满耐久：光标上显式带上满值 —— 否则放进同物品的旧格时
-- "没带 dur"会被当成残量回写、沿用旧耐久（新工具继承旧伤）。
        local freshDur = nil
        if type(__MCF_SCOPE.P.MaxDurOf) == "function" then
            local maxDur = tonumber(__MCF_SCOPE.P.MaxDurOf(out.item)) or 0
            if maxDur > 0 then freshDur = math.floor(maxDur) end
        end
        __MCF_SCOPE.WB.cursor = { item = out.item, count = out.count, dur = freshDur }
    else
        __MCF_SCOPE.WB.cursor.count = __MCF_SCOPE.WB.cursor.count + out.count
    end
    __MCF_SCOPE.WB.signature = ""
-- "已合成 X" 的文字提示不再设置：产物进了鼠标光标，看得见。
-- WB.status 字段保留（恒为空），底部那行因此永远不显示文字。
    return true
end
-- Shift+点结果槽：一口气合成到材料用完
