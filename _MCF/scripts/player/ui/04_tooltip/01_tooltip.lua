-- tooltip：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
function __MCF_SCOPE.ClickCraftCell(actor, index, button)  -- 处理合成格点击并隔离初始右键格
    if button == "mouse right" then
        __MCF_SCOPE.UI.paintCellDone = __MCF_SCOPE.UI.paintCellDone or {}
        __MCF_SCOPE.UI.paintCellDone[index] = true
    end
    local entry = __MCF_SCOPE.UI.craftCells[index]
    local cursor = __MCF_SCOPE.UI.cursor
    if button == "mouse left" then
        if cursor == nil then
            if entry == nil then return false end
-- 耐久 / 附魔跟摞走：拿起带上 entry.dur 与 entry.ench，放回原样写回
-- （合成格取回损坏工具不回满；附魔工具在合成格里拿放不掉词条）
            __MCF_SCOPE.UI.cursor = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            __MCF_SCOPE.SetCraftCellLocal(actor, index, nil, 0)
            return true
        end
        if entry == nil then
            __MCF_SCOPE.SetCraftCellLocal(actor, index, cursor.item, cursor.count, cursor.dur, cursor.ench)
            __MCF_SCOPE.UI.cursor = nil
            return true
        end
        if entry.item == cursor.item then
            local space = __MCF_SCOPE.P.MaxStackOf(entry.item) - entry.count
            local move = math.min(space, cursor.count)
            if move <= 0 then return false end
            __MCF_SCOPE.SetCraftCellLocal(actor, index, entry.item, entry.count + move)
            cursor.count = cursor.count - move
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
            return true
        end
-- 交换
        local old = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
        __MCF_SCOPE.SetCraftCellLocal(actor, index, cursor.item, cursor.count, cursor.dur, cursor.ench)
        __MCF_SCOPE.UI.cursor = old
        return true
    end
-- 右键：空手拿一半；有东西放 1 个
    if cursor == nil then
        if entry == nil then return false end
        local take = math.ceil(entry.count / 2)
        __MCF_SCOPE.UI.cursor = { item = entry.item, count = take, dur = entry.dur, ench = entry.ench }
        local left = entry.count - take
        if left > 0 then
            __MCF_SCOPE.SetCraftCellLocal(actor, index, entry.item, left)
        else
            __MCF_SCOPE.SetCraftCellLocal(actor, index, nil, 0)
        end
        return true
    end
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.P.MaxStackOf(entry.item) then return false end
    if entry == nil then
        __MCF_SCOPE.SetCraftCellLocal(actor, index, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.SetCraftCellLocal(actor, index, entry.item, entry.count + 1)
    end
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
    return true
end
-- 右键拖动（不按 Shift）：经过的格子每个放 1 个（"快速分开"）
function __MCF_SCOPE.PaintCraftCell(actor, index)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then return false end
    __MCF_SCOPE.UI.paintCellDone = __MCF_SCOPE.UI.paintCellDone or {}
    if __MCF_SCOPE.UI.paintCellDone[index] then return false end
    __MCF_SCOPE.UI.paintCellDone[index] = true
    local entry = __MCF_SCOPE.UI.craftCells[index]
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.P.MaxStackOf(entry.item) then return false end
    if entry == nil then
        __MCF_SCOPE.SetCraftCellLocal(actor, index, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.SetCraftCellLocal(actor, index, entry.item, entry.count + 1)
    end
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
    return true
end
function __MCF_SCOPE.SlotEntry(actor, slot)
    if actor == nil or slot == nil or __MCF_SCOPE.P.Slot == nil then return nil end
    return __MCF_SCOPE.P.Slot(actor, slot)
end
-- 提示框 / 鼠标目标是背包槽号（数字）还是护具槽（"armor1".."armor4"）
function __MCF_SCOPE.EntryForKey(actor, key)
    if type(key) == "number" then
        return __MCF_SCOPE.SlotEntry(actor, key)
    end
    if type(key) == "string" then
        local n = tonumber(string.match(key, "^armor(%d+)$"))
        if n ~= nil then return __MCF_SCOPE.ArmorEntry(actor, n) end
-- 副手槽：读 MCFPlayers.Offhand 的只读快照
        if key == "offhand" then
            if type(__MCF_SCOPE.P.Offhand) ~= "function" then return nil end
            local ok, info = MCF_Invoke(__MCF_SCOPE.P.Offhand, actor)
            if not ok or type(info) ~= "table" then return nil end
            if type(info.item) ~= "string" or info.item == "" then return nil end
            local count = math.floor(tonumber(info.count) or 0)
            if count <= 0 then return nil end
            return { item = info.item, count = count, dur = tonumber(info.dur), ench = info.ench }
        end
-- 工作台 3x3（MCFPlayers.Workbench）：合成格 = "wb1".."wb9"，结果槽 = "wbresult"。
-- 数据都在 Workbench 上（cells / Submit 的匹配结果），这里只读不改。
        local wbCell = tonumber(string.match(key, "^wb(%d+)$"))
        if wbCell ~= nil then
            local wb = MCFPlayers ~= nil and MCFPlayers.Workbench or nil
            local entry = (type(wb) == "table" and type(wb.cells) == "table")
                and wb.cells[wbCell] or nil
            if type(entry) == "table" and type(entry.item) == "string" then
-- 耐久 / 附魔随条目带出：工作台 3x3 的悬停提示也显示"耐久 X / Y"与词条行
                return { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            end
            return nil
        end
        if key == "wbresult" then
            local wb = MCFPlayers ~= nil and MCFPlayers.Workbench or nil
            if type(wb) == "table" and type(wb.Submit) == "function" then
                local okRes, result = MCF_Invoke(wb.Submit)
                local recipe = (okRes and type(result) == "table") and result.recipe or nil
                if type(recipe) == "table" and type(recipe.output) == "table"
                    and type(recipe.output.item) == "string" then
                    return { item = recipe.output.item, count = recipe.output.count }
                end
            end
            return nil
        end
-- 酿造台（modules/potions/08_brew_ui.lua）：格位 = "brew1".."brew5"。
-- 状态存在世界侧（_MCF_world 的 station/85_brew.lua），这里只经
-- PT.SlotStackOf 只读一格。5 个格位顺序与 08_brew_ui.lua 的 SLOT_FIELDS 一致：
-- 1 原料 / 2 燃料 / 3..5 三个瓶位。
        local brewSlot = tonumber(string.match(key, "^brew(%d+)$"))
        if brewSlot ~= nil then
            local potions = MCFModules ~= nil and MCFModules.potions or nil
            local PT = (type(potions) == "table") and potions.Potions or nil
            local UI = (type(PT) == "table") and PT.BrewUIState or nil
            if type(PT) ~= "table" or type(UI) ~= "table" then return nil end
            if UI.col == nil or UI.row == nil then return nil end
            if type(PT.SlotStackOf) ~= "function" then return nil end
            local fields = { "input", "fuel", "bottle1", "bottle2", "bottle3" }
            local field = fields[brewSlot]
            if field == nil then return nil end
            local okStack, raw = MCF_Invoke(PT.SlotStackOf, UI.col, UI.row, field)
            if not okStack or type(raw) ~= "table" then return nil end
            if type(raw.item) ~= "string" then return nil end
            local count = math.floor(tonumber(raw.count) or 0)
            if count <= 0 then return nil end
            return { item = raw.item, count = count, dur = raw.dur }
        end
    end
    return nil
end
-- 物品显示名：物品系统是权威来源，玩家模块的 itemLabels 只做兜底覆盖。
function __MCF_SCOPE.ItemLabel(item)
    local s = __MCF_SCOPE.UI.settings
-- 1) 玩家模块显式配置的覆盖（兼容老配置）
    local label = s.itemLabels[item]
    if type(label) == "string" and label ~= "" then return label end
-- 2) 物品系统同步来的定义
    label = __MCF_SCOPE.UI.itemLabels[item]
    if type(label) == "string" and label ~= "" then return label end
-- 3) 直接问物品系统
    if type(__MCF_SCOPE.P.LabelOf) == "function" then
        label = __MCF_SCOPE.P.LabelOf(item)
        if type(label) == "string" and label ~= "" then return label end
    end
    return item
end
function __MCF_SCOPE.SetSprite(parent, name, sprite)
    if type(SetControlSpriteByParent) == "function" then
        return MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
    elseif type(SetControlSprite) == "function" then
        return MCF_Invoke(SetControlSprite, name, sprite)
    end
    return false
end
function __MCF_SCOPE.BroadcastSlot(playerId, slot)
    if type(SendScriptEvent) ~= "function" or playerId == nil then return end
    local entry = nil
    if __MCF_SCOPE.P.Slot ~= nil then entry = __MCF_SCOPE.P.Slot(playerId, slot) end
    local payload = tostring(playerId) .. "|" .. tostring(slot) .. "|"
        .. tostring(entry and entry.item or "") .. "|"
        .. tostring(entry and entry.count or 0)
    MCF_Invoke(SendScriptEvent, "MCF_PlayerInventorySet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
end
-- 本地改一格 + 广播精确快照；接收端做同样的覆盖，幂等。
-- dur / ench 可选：调用方搬工具时带上耐久与附魔（不带会按惰性规则补满 / 清空词条）。
function __MCF_SCOPE.SetSlotLocal(actor, slot, item, count, dur, ench)
    if actor == nil or __MCF_SCOPE.P.SetSlot == nil then return false end
    local ok = __MCF_SCOPE.P.SetSlot(actor, slot, item, count, dur, ench)
    if ok then __MCF_SCOPE.BroadcastSlot(actor.playerId or actor.id, slot) end
    return ok
end
-- 鼠标上的物品（跟随光标的一摞）
function __MCF_SCOPE.ClearCursorControls()
    __MCF_SCOPE.UI.cursor = nil
    __MCF_SCOPE.UI.cursorSprite = nil
    __MCF_SCOPE.UI.cursorText = nil
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) and not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR_COUNT) then
        return
    end
    __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
end
__MCF_SCOPE.UI.ClearCursorControls = __MCF_SCOPE.ClearCursorControls
function __MCF_SCOPE.UI.UpdateCursor(mx, my)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then
        __MCF_SCOPE.ClearCursorControls()
        return
    end
    if mx == nil or my == nil then return end
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local sizeX = s.iconSize * ux
    local sizeY = s.iconSize * uy
    local textX = sizeX - s.countOffsetX * ux
    local textY = sizeY - s.countOffsetY * uy
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) then
        local ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.CURSOR, "MCFP_SLOT",
            ANCHOR_TOP_LEFT, { x = sizeX, y = sizeY, z = 0 },
            { x = mx + s.cursorOffsetX, y = my + s.cursorOffsetY, z = s.cursorZ }, false)
        if not ok or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) then
            ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.CURSOR, "",
                ANCHOR_TOP_LEFT, { x = sizeX, y = sizeY, z = 0 },
                { x = mx + s.cursorOffsetX, y = my + s.cursorOffsetY, z = s.cursorZ }, false)
        end
        __MCF_SCOPE.UI.cursorSprite = nil
        __MCF_SCOPE.UI.cursorText = nil
    end
    if __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) and not __MCF_SCOPE.ExistsControl(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT) then
        local textOk = MCF_Invoke(AddTextControl, __MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT, "",
            s.countAnchor, { x = textX, y = textY, z = s.cursorZ + 1 },
            false, s.countStyle)
        if not textOk and s.countStyle ~= "Fine" then
            MCF_Invoke(AddTextControl, __MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT, "",
                s.countAnchor, { x = textX, y = textY, z = s.cursorZ + 1 },
                false, "Fine")
        end
        __MCF_SCOPE.UI.cursorText = nil
    end
    local sprite = __MCF_SCOPE.UI.itemSprites[cursor.item] or s.missingItemSprite
    if __MCF_SCOPE.UI.cursorSprite ~= sprite then
        if __MCF_SCOPE.SetSprite("", __MCF_SCOPE.CURSOR, sprite) then __MCF_SCOPE.UI.cursorSprite = sprite end
    end
    local text = cursor.count > 1 and tostring(cursor.count) or ""
    if __MCF_SCOPE.UI.cursorText ~= text and type(SetControlText) == "function" then
        local ok = MCF_Invoke(SetControlText, __MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT, text)
        if not ok then ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.CURSOR_COUNT, text) end
        if ok then __MCF_SCOPE.UI.cursorText = text end
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", __MCF_SCOPE.CURSOR,
            { x = mx + s.cursorOffsetX, y = my + s.cursorOffsetY, z = s.cursorZ })
    end
end
-- 悬停提示（黑色信息栏）
__MCF_SCOPE.TIP_BD = "MCFP_INV_TIP_BD_"  -- 1..4 = 上/下/左/右
__MCF_SCOPE.TIP_LINE = "MCFP_INV_TIP_LINE_"
-- 最多支持多少行：防御性上限，改简介最多用到这里
__MCF_SCOPE.TIP_MAX_LINES = 16
-- 提示框锚点：**恒为左上角**，参数只为兼容旧调用方。
-- 为什么不再用 ANCHOR_TOP_RIGHT —— 引擎在创建子控件时，是拿**父控件的锚点**当坐标
-- 原点的。底板一改成右上角对齐，子控件虽然自己写的是 ANCHOR_TOP_LEFT，坐标原点却
-- 变成了底板的右上角：文字整块被推到框右边（截图里就是"左边一个黑框、文字飘在框外"）。
-- 实测日志也印证了这一点：右锚点探针读到 absolute x 就等于传进去的 pos.x，
-- 说明这套锚点在子控件坐标上的解释完全不能依赖。
-- 所以"靠换锚点把框翻到左边"这条路是错的。正确做法：锚点钉死在左上角，
-- 要往左展开就把 x 算成"鼠标 x - 偏移 - 框宽"（纯坐标钳位），效果就是
-- "跟常规悬浮一样跟着鼠标走，只是朝向左"。附带两个好处：
-- 1) 子控件在底板的局部坐标系里恒定，文字必然跟着底板走，不会再错位；
-- 2) 锚点从头到尾不变 —— 重建判定恒为假，每帧只 SetControlRelativePos，
-- 提示框平滑跟随鼠标，不会因为换列而整块重建。
function __MCF_SCOPE.TipAnchorId(rightAligned) -- luacheck: ignore rightAligned
    local a = __MCF_SCOPE.ANCHORS
    if type(a) == "table" and type(a.top_left) == "number" then return a.top_left end
    return 0  -- ANCHOR_TOP_LEFT
end
-- 列判定：鼠标所在**格子**在横排里的位置决定框该往哪边展开。
-- 为什么按格子而不是按鼠标：鼠标在一个 36px 的格子里左右移动，用鼠标 x 判定会让
-- 同一个格子时翻时不翻（每翻一次就是整块重建，肉眼看到的是提示框来回跳）。
-- 用格子（固定几何）判定，同一个格子里鼠标怎么动，锚点都不变。
-- 规则（9 列为例，col 从 1 数）：第 5~9 列 -> true（往左展开，用右上角对齐）；
-- 第 1~4 列 -> false。10 列时第 6 列起。
function __MCF_SCOPE.TipCellRightAligned(col, cols)
    col = tonumber(col) or 0
    cols = tonumber(cols) or 0
    if cols < 2 or col <= 0 then return false end
    if col > cols then col = cols end
    return col > cols * 0.5
end
-- 估算字宽偏小时的补偿量（像素）。中文/长物品 id 的实测宽度常常比 TextPx 估的宽，
-- 不留这点余量的话"判定说放得下、实际右半边被裁掉"。
__MCF_SCOPE.TIP_WIDTH_SLACK = 14
-- 返回 posX, posY, leftSide：
-- posX 永远是**控件左缘的屏幕 x**（锚点恒为左上角，所以 pos.x 就是左缘），
-- leftSide == true 只表示"这一帧框翻到了鼠标左边"，供日志 / 自检使用，
-- 不再参与锚点选择（引擎对子控件坐标的锚点解释不可依赖，见 TipAnchorId）。
-- 第 9 个参数 rightAllowed=false 时永不翻转、永远贴鼠标右下方（config 的回退开关）。
-- 第 10 个参数 hint（可选表）：
-- hint.forceRight = true -> 倾向往左展开（调用方按格子列算出来的结论）；
-- hint.cellRight = 数值 -> 判定用的"格子右缘"屏幕 x（缺省用鼠标 x）；
-- hint.slack = 数值 -> 宽度补偿（缺省 TIP_WIDTH_SLACK）；
-- hint.screenW = 数值 -> 实测屏幕宽（JEI 遮罩回读，最可靠）；
-- hint.screenH = 数值 -> 实测屏幕高（同上，一般用不到）。
-- screenW / screenH 由调用方从 TipScreenBounds 取，缺省时本函数不自己探测：
-- 探针那一套放在 TipScreenBounds 里统一管，这里只做纯坐标计算。
function __MCF_SCOPE.PlaceTipRect(mx, my, w, h, offsetX, offsetY, screenW, screenH, rightAllowed, hint)
    w = tonumber(w) or 0
    h = tonumber(h) or 0
    offsetX = tonumber(offsetX) or 16
    offsetY = tonumber(offsetY) or 16
    screenW = tonumber(screenW) or 1920
    screenH = tonumber(screenH) or 1080
    mx = tonumber(mx) or 0
    my = tonumber(my) or 0
    if rightAllowed == nil then rightAllowed = true end
    if type(hint) ~= "table" then hint = nil end
    -- 判定用的"占位右缘"：给了格子右缘就用它（稳定），否则退回鼠标 x。
    local probe = mx
    local slack = __MCF_SCOPE.TIP_WIDTH_SLACK
    local forceRight = false
    if hint ~= nil then
        if type(hint.cellRight) == "number" then probe = hint.cellRight end
        if type(hint.slack) == "number" then slack = hint.slack end
        if hint.forceRight == true then forceRight = true end
    end
    local left = mx + offsetX
    local leftSide = false
-- X 判定：**按框宽算**（"把信息框宽度加进右缘，再决定框往哪边放"）——
-- rightNeed = 探针 + 偏移 + 框宽 + 补偿；
-- · rightNeed 没越过屏幕右缘 -> 贴鼠标右边（常规悬浮）；
-- · 越过了、且 "鼠标 x - 偏移 - 框宽" >= 0 -> 翻到鼠标左边；
-- · 两边都不够（框比屏幕还宽，配置写飞了）-> 不翻，只做屏幕钳制，接受溢出。
-- 右半屏的 JEI 格子因此把框顶出屏幕 —— 现在 forceRight 也必须先确认左边放得下。
    local rightNeed = probe + offsetX + w + slack
    local fitsRight = rightNeed <= screenW
    local leftLeft = mx - offsetX - w
    local fitsLeft = leftLeft >= 0
    if rightAllowed and w < screenW then
        if forceRight then
            if fitsLeft then
                leftSide = true
                left = leftLeft
            end
        elseif not fitsRight and fitsLeft then
            leftSide = true
            left = leftLeft
        end
    end
    if left < 0 then left = 0 end
    if left + w > screenW then left = math.max(0, screenW - w) end
-- Y 方向同理，只做数值平移：下缘出屏就往上挪，仍然贴着鼠标。
    local top = my + offsetY
    if top + h > screenH then top = my - offsetY - h end
    if top < 0 then top = 0 end
    if top + h > screenH then top = math.max(0, screenH - h) end
    return math.floor(left + 0.5), math.floor(top + 0.5), leftSide
end
-- 回退开关：Settings.Inventory.tooltipRightAnchor == false 时提示框永不往左展开。
function __MCF_SCOPE.TipRightAllowed()
    local s = __MCF_SCOPE.UI.settings
    if s ~= nil and s.tooltipRightAnchor == false then return false end
    return true
end
-- 按当前尺寸与鼠标位置算出该用哪个锚点（给重建判定用）。
-- 现在恒为左上角 —— 保留这个函数是为了让调用方不必关心"锚点怎么算"。
function __MCF_SCOPE.TipAnchorFor(panelW, panelH, mx, my, offsetX, offsetY, hint)
    -- 屏幕边界与 Measure / PlaceFor 同源（TipScreenBounds），不再各自读 ScreenSize。
    local sw, sh = __MCF_SCOPE.TipScreenBounds(hint)
    local _, _, leftSide = __MCF_SCOPE.PlaceTipRect(mx, my, panelW, panelH,
        offsetX, offsetY, sw, sh, __MCF_SCOPE.TipRightAllowed(), hint)
    return __MCF_SCOPE.TipAnchorId(leftSide)
end
-- 内容没变时每帧只做这一步：把底板挪到鼠标旁边（文字是底板子控件，自动跟随）。
-- 锚点恒定，所以这里不再有"对不上就交给调用方重建"的分支 —— 每帧都是纯 Move，
-- 这正是"跟常规悬浮一样跟随鼠标，只是朝向左"的效果。
function __MCF_SCOPE.PlaceTipWhenAnchored(panelW, panelH, mx, my, anchor, hint) -- luacheck: ignore anchor
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.TIP) then return false end
    local s = __MCF_SCOPE.UI.settings
    -- 每帧的"只挪位置"快路径也必须用同一份屏幕边界：
    -- 若这里退回 ScreenSize() 的 1920，框会先被摆回屏外再被重建拉回来，来回抖。
    local sw, sh = __MCF_SCOPE.TipScreenBounds(hint)
    local x, y = __MCF_SCOPE.PlaceTipRect(mx, my, panelW, panelH,
        s.tooltipOffsetX, s.tooltipOffsetY, sw, sh, __MCF_SCOPE.TipRightAllowed(), hint)
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", __MCF_SCOPE.TIP, { x = x, y = y, z = s.tooltipZ })
    end
    return true
end
-- 提示框面板尺寸：背包与 JEI 共用这一套算式。
-- contentW / contentH 是**内容**的宽高（不含内缩），返回值是底板尺寸。
-- 两处高度差几个像素、肉眼就是"两边的框不一样高"。现在只留这一份。
function __MCF_SCOPE.TipPanelSize(contentW, contentH, padX, padY, minW, maxW)
    padX = tonumber(padX) or 9
    padY = tonumber(padY) or 7
    minW = tonumber(minW) or 128
    maxW = tonumber(maxW) or 300
    if minW > maxW then minW = maxW end
    local w = math.floor((tonumber(contentW) or 0) + 2 * padX + 2)
    if w < minW then w = minW end
    if w > maxW then w = maxW end
    local h = math.floor((tonumber(contentH) or 0) + 2 * padY + 2)
    return w, h
end
-- 内容高度：逐行累加"行高 + 分行间距"。背包与 JEI 都用这一个。
function __MCF_SCOPE.TipContentHeight(lineCount, lineHeight, gapTotal)
    lineCount = tonumber(lineCount) or 0
    lineHeight = tonumber(lineHeight) or 16
    return lineCount * lineHeight + (tonumber(gapTotal) or 0)
end
-- 确保背包用的右下角 1x1 透明探针存在。
-- 它是锚点定位（ANCHOR_BOTTOM_RIGHT），绝对坐标 + 尺寸 == 引擎单位下的真实屏幕尺寸，
-- 不受布局脚本求值时机影响。原来只有背包面板打开时才建它，
-- 于是"只开村民商店 / 只开 JEI 时悬停"就没探针可读，屏幕尺寸退回 config 的 1920 ——
-- 这就是"框按 1920 摆、却被 1366 的窗口右缘裁掉"的根因。这里按需补建。
function __MCF_SCOPE.EnsureScreenProbe()
    local name = __MCF_SCOPE.SCREEN_PROBE
    if type(name) ~= "string" or name == "" then return false end
    if type(__MCF_SCOPE.ExistsControl) == "function"
        and __MCF_SCOPE.ExistsControl("", name) then
        return true
    end
    if type(AddSpriteControl) ~= "function" or type(ANCHOR_BOTTOM_RIGHT) ~= "number" then
        return false
    end
    -- 建控件要进屏幕帧；失败也不能把提示框一起带崩，所以整段 pcall。
    local function build()
        MCF_Invoke(AddSpriteControl, "", name, "MCFP_EMPTY", ANCHOR_BOTTOM_RIGHT,
            { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
    end
    if type(__MCF_SCOPE.RunScreen) == "function" then
        pcall(__MCF_SCOPE.RunScreen, build)
    else
        pcall(build)
    end
    if type(__MCF_SCOPE.ExistsControl) == "function" then
        return __MCF_SCOPE.ExistsControl("", name)
    end
    return true
end
-- 探针结果缓存：一帧里 Measure / Build / PlaceFor 会连着取好几次，
-- 每次去读引擎太浪费。用调用计数节流，每 8 次重探一遍（改分辨率能跟上）。
local screenProbeTick = 0
local screenProbeW, screenProbeH = nil, nil
-- 屏幕边界（像素）：提示框定位与折行只认这一份数值。
-- 取数顺序（先拿到的先用）：
-- 1) 调用方给的实测值 hint.screenW / hint.screenH（贴右的 JEI 遮罩回读最稳）；
-- 2) 现场探针（不存在就按需补建）；
-- 3) 加载期缓存（可能只是它的 1600x900 缺省值，所以只在更小时才采纳）；
-- 4) config 的 screenWidth / screenHeight。
-- ★ 多来源都有值时**取小的**：宁可提前折行 / 向左翻转，也不能让框出屏。
function __MCF_SCOPE.TipScreenBounds(hint)
    local s = __MCF_SCOPE.UI.settings or {}
    local sw, sh = nil, nil
    if type(hint) == "table" then
        local hw, hh = tonumber(hint.screenW), tonumber(hint.screenH)
        if hw ~= nil and hw == hw and hw > 32 then sw = hw end
        if hh ~= nil and hh == hh and hh > 32 then sh = hh end
    end
    if sw == nil then
        screenProbeTick = screenProbeTick + 1
        if screenProbeW == nil or screenProbeTick % 8 == 0 then
            screenProbeW, screenProbeH = nil, nil
            __MCF_SCOPE.EnsureScreenProbe()
            if type(__MCF_SCOPE.ScreenSize) == "function" then
                -- ScreenSize() 返回 (w, h)：分开接，别整个喂给 tonumber（会当成进制）。
                local pw, ph = __MCF_SCOPE.ScreenSize()
                pw, ph = tonumber(pw), tonumber(ph)
                if pw ~= nil and pw == pw and pw > 32 then
                    screenProbeW, screenProbeH = pw, ph
                end
            end
        end
        sw, sh = screenProbeW, screenProbeH
    end
    if type(MCF_ScreenSize) == "function" then
        local ok, lw, lh = MCF_Invoke(MCF_ScreenSize)
        lw, lh = tonumber(lw), tonumber(lh)
        if ok and lw ~= nil and lw == lw and lw > 32 and (sw == nil or lw < sw) then
            sw, sh = lw, lh
        end
    end
    if sw == nil or sw ~= sw or sw <= 32 then sw = tonumber(s.screenWidth) or 1920 end
    if sh == nil or sh ~= sh or sh <= 32 then sh = tonumber(s.screenHeight) or 1080 end
    return sw, sh
end
-- 折行预算宽度（像素）：提示框**内容行**允许的最大宽度。
-- min(配置 tooltipWidth, 当前屏幕宽) - 左右内缩 - 10px 余量。
-- "夹上屏幕宽"这一步很关键：配置把 tooltipWidth 写得比屏幕还大时，
-- 折行预算若不跟着缩，文字仍然宽过屏幕（底板再宽也只能贴到屏幕边）。
-- 背包 / JEI / 村民商店三处都调它，折出来的行宽必然一致。
function __MCF_SCOPE.TipWrapWidth(hint)
    local s = __MCF_SCOPE.UI.settings or {}
    local padX = tonumber(s.tooltipPaddingX) or 9
    local w = tonumber(s.tooltipWidth) or 300
    local sw = __MCF_SCOPE.TipScreenBounds(hint)
    if sw ~= nil and sw > 0 and w > sw then w = sw end
    return math.max(40, w - 2 * padX - 10)
end
-- "实测宽度 / 估算宽度"的比例（TipRender 每次建完框后用 GetControlSize 回写，
-- 这里只给一个中性初值）。仅用于估行宽：估算偏小时底板会立刻按实测撑开。
__MCF_SCOPE.TipRealScale = tonumber(__MCF_SCOPE.TipRealScale) or 1
-- 各样式字号（像素）。只用于排版估算，真实字号由引擎按 style 决定。
__MCF_SCOPE.STYLE_PX = { Fine = 10, Readout = 8, Tip = 8, Normal = 12, Heading = 21, Title = 35 }
-- 提示框配色（**通用**层）：背包与 JEI 的悬停提示都从这里取色，只有一处真源。
-- 优先级：MCFActors.Settings.Tooltip[key] > Settings.Inventory[key]（本文件用的 s.*）
-- > 传入的兜底值。
-- 这样想让两处同时变色，只改 config/tooltip.lua 一处即可；
-- 只改 config/inventory.lua 也仍然同时生效（那是历史位置，保留兼容）。
__MCF_SCOPE.TOOLTIP_COLOUR_KEYS = {
    "tooltipBgColour",       -- 底板
    "tooltipBorderColour",   -- 1px 描边
    "tooltipTitleColour",    -- 标题（物品名）
    "tooltipSubColour",      -- 物品 id / 数量
    "tooltipTextColour",     -- 简介正文
    "tooltipAttrColour",     -- 工具 / 护具属性行
    "tooltipWornColour",     -- "已穿戴"
    "tooltipHintColour",     -- 底部操作提示
}
function __MCF_SCOPE.TooltipColour(key, fallback)
    local shared = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        shared = MCFActors.Settings.Tooltip
    end
    if type(shared) == "table" and shared[key] ~= nil then
        return __MCF_SCOPE.ColourValue(shared[key], fallback)
    end
    local s = __MCF_SCOPE.UI.settings
    if type(s) == "table" and type(s[key]) == "table" then
        return __MCF_SCOPE.ColourValue(s[key], fallback)
    end
    return __MCF_SCOPE.ColourValue(fallback, nil)
end
function __MCF_SCOPE.StylePx(style)
    local px = __MCF_SCOPE.STYLE_PX[style]
    if type(px) == "number" then return px end
    return 10
end
-- 逐字符迭代 UTF-8（Lua 5.1 没有 utf8 库）
__MCF_SCOPE.UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
-- 单个字符的估算宽度（像素）
-- ASCII：约 0.55 em（空格 0.34 em）；中文/全角：1 em
function __MCF_SCOPE.CharPx(ch, size)
    local b = ch:byte(1)
    if b == nil then return 0 end
    if b < 0x80 then
        if ch == " " then return size * 0.34 end
        return size * 0.55
    end
    return size
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.__MCF_SCOPE = __MCF_SCOPE
