-- interaction：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
-- 本局是否起床战争：与 player/state/02_records.lua 同款判定（读共同 data.mcfMode）
local function BedwarsActive()
    return type(data) == "table" and tostring(data.mcfMode) == "bedwars"
end
function __MCF_SCOPE.CraftAll(actor)
    if actor == nil then return 0 end
    __MCF_SCOPE.UI.SyncCraftCells(actor)
    local _, recipe = __MCF_SCOPE.UI.SubmitCraft()
    if recipe == nil then return 0 end
    local out = recipe.output
    if type(out) ~= "table" or type(out.item) ~= "string" then return 0 end
    local outCount = math.max(1, math.floor(tonumber(out.count) or 1))
    local maxStack = __MCF_SCOPE.P.MaxStackOf(out.item)
-- 先数一下背包最多还能装几份（避免算完才发现塞不下）
    local room = 0
    local slotCount = __MCF_SCOPE.P.SLOT_COUNT or 0
    for i = 1, slotCount do
        local e = __MCF_SCOPE.SlotEntry(actor, i)
        if e == nil then
            room = room + math.floor(maxStack / outCount)
        elseif e.item == out.item then
            room = room + math.floor((maxStack - e.count) / outCount)
        end
    end
    if room <= 0 then return 0 end
    local cells = {}
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do cells[i] = __MCF_SCOPE.UI.craftCells[i] or false end
    local result = __MCF_SCOPE.CallFunctions("mcf_craft_consume_grid_many",
        { cells, 2, recipe.id, room })
    if type(result) ~= "table" or type(result.cells) ~= "table" then
        __MCF_SCOPE.UI.craftSignature = ""
        return 0
    end
    local made = math.floor(tonumber(result.made) or 0)
    if made <= 0 then
        __MCF_SCOPE.UI.craftSignature = ""
        return 0
    end
-- 写回扣完的格子（剩余物耐久跟着回格；扣减结果不带 dur 时沿用原格）
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local cell = result.cells[i]
        if type(cell) == "table" and type(cell.item) == "string"
            and (tonumber(cell.count) or 0) > 0 then
            local prev = __MCF_SCOPE.UI.craftCells[i]
            local cellDur = cell.dur
            if cellDur == nil and type(prev) == "table" and prev.item == cell.item then
                cellDur = prev.dur
            end
            __MCF_SCOPE.SetCraftCell(actor, i, cell.item, cell.count, cellDur)
        else
            __MCF_SCOPE.SetCraftCell(actor, i, nil, 0)
        end
    end
-- 产物按份数塞进背包（同种优先叠）
    local remaining = made * outCount
    -- [Codex 2026-11-20] Fill existing matching stacks before using empty slots.
    for pass = 1, 2 do
    for i = 1, slotCount do
        if remaining <= 0 then break end
        local e = __MCF_SCOPE.SlotEntry(actor, i)
        if e == nil and pass == 2 then
            local put = math.min(maxStack, remaining)
            __MCF_SCOPE.SetSlotAndBroadcast(actor, i, out.item, put)
            remaining = remaining - put
        elseif e ~= nil and pass == 1 and e.item == out.item and e.count < maxStack then
            local put = math.min(maxStack - e.count, remaining)
            if put > 0 then
                __MCF_SCOPE.SetSlotAndBroadcast(actor, i, out.item, e.count + put)
                remaining = remaining - put
            end
        end
    end
    end
    __MCF_SCOPE.UI.craftSignature = ""
    if made > 0 then
        __MCF_SCOPE.UI.craftStatus = MCFPlayers.LangFormat("合成 %d 份 %s", "Crafted x%d %s",
            made, __MCF_SCOPE.ItemLabel(out.item))
    end
    return made
end
__MCF_SCOPE.UI.CraftAll = __MCF_SCOPE.CraftAll
-- 护具槽点击：空手点 = 脱下；手上有对应护具 = 穿上（已有则交换）
function __MCF_SCOPE.ClickArmorSlot(index, button, shiftDown)
    local actor = __MCF_SCOPE.CurrentActor()
    if actor == nil or not __MCF_SCOPE.ActorAlive(actor) then return false end
    local wornSlot = __MCF_SCOPE.P.ARMOR_SLOT_ORDER[index]
    if wornSlot == nil then return false end
    local item = nil
    if type(__MCF_SCOPE.P.WornSlot) == "function" then item = __MCF_SCOPE.P.WornSlot(actor, wornSlot) end
    local cursor = __MCF_SCOPE.UI.cursor
-- 起床战争：不允许脱下护甲 —— 空手点击已穿的护具（含 Shift+点击塞回背包）
-- 一律无效；手上有对应护具时仍然可以穿上 / 交换（需求）。
    if BedwarsActive() and cursor == nil then return false end
-- Shift+点击：直接塞回背包
    if shiftDown == true and cursor == nil and item ~= nil then
        local ok = __MCF_SCOPE.UnequipArmor(actor, index)
        if ok then __MCF_SCOPE.UI.ApplyInventory(actor) end
        return ok
    end
-- 右键在这里没有意义（护具不可堆叠），交给左键逻辑
    if button == "mouse right" then return false end
    if cursor == nil then
-- 空手点已穿的护具：脱到鼠标上
        if item == nil then return false end
-- 耐久 / 附魔跟装备走：脱下前先读身上的耐久与词条，放进鼠标缓存（放下 / 换穿时原样带回）
        local wornDurValue = nil
        if type(__MCF_SCOPE.P.WornDur) == "function" then
            local okDur, gotDur = MCF_Invoke(__MCF_SCOPE.P.WornDur, actor, wornSlot)
            if okDur and type(gotDur) == "number" and gotDur > 0 then
                wornDurValue = math.floor(gotDur)
            end
        end
        local wornEnchValue = nil
        if type(__MCF_SCOPE.P.WornEnch) == "function" then
            wornEnchValue = __MCF_SCOPE.P.WornEnch(actor, wornSlot)
        end
        if not __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, nil) then return false end
        __MCF_SCOPE.UI.cursor = { item = item, count = 1, dur = wornDurValue, ench = wornEnchValue }
    else
-- 手上有东西：必须是这个槽能穿的护具
        if not __MCF_SCOPE.CanWear(wornSlot, cursor.item) then return false end
        local old = item
-- 被换下来的护具带身上的耐久与词条回鼠标（读在 SetWorn 覆盖之前）
        local oldDur = nil
        if old ~= nil and type(__MCF_SCOPE.P.WornDur) == "function" then
            local okDur, gotDur = MCF_Invoke(__MCF_SCOPE.P.WornDur, actor, wornSlot)
            if okDur and type(gotDur) == "number" and gotDur > 0 then
                oldDur = math.floor(gotDur)
            end
        end
        local oldEnch = nil
        if old ~= nil and type(__MCF_SCOPE.P.WornEnch) == "function" then
            oldEnch = __MCF_SCOPE.P.WornEnch(actor, wornSlot)
        end
        if not __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, cursor.item, cursor.dur, cursor.ench) then return false end
        if old ~= nil then
            __MCF_SCOPE.UI.cursor = { item = old, count = 1, dur = oldDur, ench = oldEnch }
        else
            __MCF_SCOPE.UI.cursor = nil
        end
    end
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
-- 副手槽点击：单槽单堆，左键/右键规则相同
-- 空手点 = 整摞拿到鼠标上；手上有东西 = 放进槽（同类合并，异类交换）
-- Shift+左键（空手）= 退回背包，背包放不下就保持原状
function __MCF_SCOPE.ClickOffhandSlot(button, shiftDown)
    local actor = __MCF_SCOPE.CurrentActor()
    if actor == nil or not __MCF_SCOPE.ActorAlive(actor) then return false end
    local P = __MCF_SCOPE.P
    if type(P.OffhandDisabled) == "function" and P.OffhandDisabled() then return false end
    if type(P.Offhand) ~= "function" or type(P.SetOffhand) ~= "function" then return false end
    local okInfo, info = MCF_Invoke(P.Offhand, actor)
    local entry = nil
    if okInfo and type(info) == "table" and type(info.item) == "string"
        and info.item ~= "" and (tonumber(info.count) or 0) > 0 then
-- dur / ench 随快照带出：副手槽来回拿放工具不能洗耐久、不能掉附魔
        entry = { item = info.item, count = math.floor(tonumber(info.count) or 0),
            dur = tonumber(info.dur), ench = info.ench }
    end
    local cursor = __MCF_SCOPE.UI.cursor
    if shiftDown == true and cursor == nil and entry ~= nil then
        local target = __MCF_SCOPE.FindSlotFor(actor, entry.item, nil)
        if target == nil then return false end
        local dst = __MCF_SCOPE.SlotEntry(actor, target)
        local maxStack = P.MaxStackOf(entry.item)
        local room = maxStack - (dst ~= nil and (tonumber(dst.count) or 0) or 0)
        if room <= 0 then return false end
        local move = math.min(room, entry.count)
        if dst == nil then
            __MCF_SCOPE.SetSlotAndBroadcast(actor, target, entry.item, move, entry.dur, entry.ench)
        else
            __MCF_SCOPE.SetSlotAndBroadcast(actor, target, dst.item, dst.count + move)
        end
        if entry.count > move then
            MCF_Invoke(P.SetOffhand, actor, entry.item, entry.count - move, entry.dur, entry.ench)
        else
            MCF_Invoke(P.SetOffhand, actor, nil, 0)
        end
        __MCF_SCOPE.UI.ApplyInventory(actor)
        return true
    end
    if cursor == nil then
        if entry == nil then return false end
-- 拿起：耐久 / 附魔跟着进鼠标缓存
        MCF_Invoke(P.SetOffhand, actor, nil, 0)
        __MCF_SCOPE.UI.cursor = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
    else
        local maxStack = P.MaxStackOf(cursor.item)
        if entry == nil then
            local put = math.min(maxStack, cursor.count)
            if put <= 0 then return false end
            MCF_Invoke(P.SetOffhand, actor, cursor.item, put, cursor.dur, cursor.ench)
            cursor.count = cursor.count - put
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
        elseif entry.item == cursor.item then
            local space = maxStack - entry.count
            local move = math.min(space, cursor.count)
            if move <= 0 then return false end
            MCF_Invoke(P.SetOffhand, actor, entry.item, entry.count + move)
            cursor.count = cursor.count - move
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
        else
            MCF_Invoke(P.SetOffhand, actor, cursor.item, cursor.count, cursor.dur, cursor.ench)
            __MCF_SCOPE.UI.cursor = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
        end
    end
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
-- [Codex 2026-11-20] Double-click also gathers matching crafting-grid stacks.
local function CollectMatching(actor, cursor)
    local maxStack = __MCF_SCOPE.P.MaxStackOf(cursor.item)
    for i = 1, __MCF_SCOPE.P.SLOT_COUNT do
        local other = __MCF_SCOPE.SlotEntry(actor, i)
        if cursor.count >= maxStack then break end
        if type(other) == "table" and other.item == cursor.item then
            local take = math.min(other.count, maxStack - cursor.count)
            if take > 0 and __MCF_SCOPE.SetSlotAndBroadcast(actor, i,
                other.count > take and other.item or nil, other.count - take) then
                cursor.count = cursor.count + take
            end
        end
    end
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local other = __MCF_SCOPE.UI.craftCells[i]
        if cursor.count >= maxStack then break end
        if type(other) == "table" and other.item == cursor.item then
            local take = math.min(other.count, maxStack - cursor.count)
            if take > 0 and __MCF_SCOPE.SetCraftCell(actor, i,
                other.count > take and other.item or nil, other.count - take) then
                cursor.count = cursor.count + take
                __MCF_SCOPE.UI.craftSignature = ""
            end
        end
    end
    __MCF_SCOPE.UI.ApplyInventory(actor)
end
-- 点击：左键整摞 / 右键一半，目标格空则放下、同类则合并、异类则交换
function __MCF_SCOPE.UI.ClickSlot(slot, button, shiftDown, doubleClick)  -- 处理背包点击并记录本次右键已经经过的格子
    if button == "mouse right" then
        __MCF_SCOPE.UI.paintDone = __MCF_SCOPE.UI.paintDone or {}
        __MCF_SCOPE.UI.paintDone[slot] = true
        doubleClick = false
    end
    local actor = __MCF_SCOPE.CurrentActor()
    if actor == nil or not __MCF_SCOPE.ActorAlive(actor) then return false end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    local cursor = __MCF_SCOPE.UI.cursor
-- Shift+点击：快速转移（手上没东西时）
    if shiftDown == true and cursor == nil and entry ~= nil then
-- QuickMove 返回目标槽号；存到 UI.lastQuickTarget，
-- HandleMouse 用它把"目标格"也标进拖动 visited —— 折返经过
-- 目标格时不会再被搬回去（否则工具栏<->物品栏来回横跳）。
        __MCF_SCOPE.UI.lastQuickTarget = __MCF_SCOPE.QuickMove(actor, slot, button)
        local ok = __MCF_SCOPE.UI.lastQuickTarget ~= nil
        if ok then __MCF_SCOPE.UI.ApplyInventory(actor) end
        return ok
    end
-- 双击：合并同类
    -- [Codex 2026-11-20] The first click picked the stack up; collect into that cursor.
    if doubleClick == true and button == "mouse left" and shiftDown ~= true
        and type(cursor) == "table" and cursor.item == __MCF_SCOPE.UI.lastClickItem then
        CollectMatching(actor, cursor)
        return true
    end
    if button == "mouse left" then
        if cursor == nil then
            if entry == nil then return false end
-- 拿起：进缓存，只改本机数据，不广播
-- ★ 已装填的弩 = "crossbow_loaded" 物品（装填状态写在物品本身上），
--   拿起 / 放下 / 交换搬的就是物品本身，装填状态天然跟走，无需额外处理。
-- 耐久 / 附魔跟摞走：拿起带上 entry.dur 与 entry.ench，放下 / 交换原样写回
-- （不带 dur 会被 SetSlot 按惰性规则补成满耐久 —— 背包里挪一下工具就"修好了"；
--   不带 ench 则附魔被清空 —— 这就是"拿起后放下掉附魔"的根因）。
            local picked = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            if not __MCF_SCOPE.SetSlotQuiet(actor, slot, nil, 0) then return false end
            __MCF_SCOPE.UI.cursor = picked
        elseif entry == nil then
            if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, cursor.item, cursor.count, cursor.dur, cursor.ench) then
                return false
            end
            __MCF_SCOPE.UI.cursor = nil
        elseif entry.item == cursor.item then
            local space = __MCF_SCOPE.P.MaxStackOf(entry.item) - entry.count
            local move = math.min(space, cursor.count)
            if move <= 0 then return false end
            if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, entry.count + move) then
                return false
            end
            cursor.count = cursor.count - move
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
        else
            local old = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, cursor.item, cursor.count, cursor.dur, cursor.ench) then
                return false
            end
            __MCF_SCOPE.UI.cursor = old
        end
    elseif button == "mouse right" then
        if cursor == nil then
            if entry == nil then return false end
            local take = math.ceil(entry.count / 2)
            local remain = entry.count - take
            local picked = { item = entry.item, count = take, dur = entry.dur, ench = entry.ench }
            local ok
            if remain > 0 then
                ok = __MCF_SCOPE.SetSlotQuiet(actor, slot, entry.item, remain, entry.dur)
            else
                ok = __MCF_SCOPE.SetSlotQuiet(actor, slot, nil, 0)
            end
            if not ok then return false end
            __MCF_SCOPE.UI.cursor = picked
            __MCF_SCOPE.UI.paintDone = __MCF_SCOPE.UI.paintDone or {}
            __MCF_SCOPE.UI.paintDone[slot] = true
        elseif entry == nil then
            if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, cursor.item, 1, cursor.dur, cursor.ench) then return false end
            cursor.count = cursor.count - 1
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
        elseif entry.item == cursor.item and entry.count < __MCF_SCOPE.P.MaxStackOf(entry.item) then
            if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, entry.count + 1) then
                return false
            end
            cursor.count = cursor.count - 1
            if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
        else
            return false
        end
    else
        return false
    end
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
-- [Codex 2026-11-20] Right drag places one item in each visited slot.
function __MCF_SCOPE.UI.RightDragAt(actor, mx, my, shiftDown)
    local UI = __MCF_SCOPE.UI
    if UI.rightHeld ~= true then return false end
    if mx == nil then return false end
    local slot = __MCF_SCOPE.SlotAtPoint(mx, my)
    local cell = slot == nil and __MCF_SCOPE.CraftCellAtPoint(mx, my) or nil
    -- [Codex 2026-11-20] Remember only the currently hovered slot, not the whole drag.
    local region = slot and ("s" .. slot) or (cell and ("c" .. cell) or nil)
    if region ~= UI.rightPaintRegion then
        UI.paintDone, UI.paintCellDone = nil, nil
        UI.rightPaintRegion = region
    end
    if slot ~= nil then
        __MCF_SCOPE.PaintSlot(actor, slot)
        return true
    end
    if cell ~= nil then
        __MCF_SCOPE.PaintCraftCell(actor, cell)
        UI.ApplyInventory(actor)
    end
    return true
end
-- 鼠标事件入口：背包打开时鼠标点击全部由背包消费，不穿透到游戏。
function __MCF_SCOPE.UI.HandleMouse(key, down, shiftDown)
    return __MCF_SCOPE.RunScreen(function()
        if not __MCF_SCOPE.UI.visible then return false end
        if not __MCF_SCOPE.Exists() then return true end
        local actor = __MCF_SCOPE.CurrentActor()
        local mx, my = __MCF_SCOPE.MousePos()
-- 右键按住拖动：分流逻辑统一在 UI.RightDragAt（Shift 状态每帧现判，见那里）
        if key == "mouse right" and __MCF_SCOPE.UI.rightHeld and down == true then
            return __MCF_SCOPE.UI.RightDragAt(actor, mx, my, shiftDown)
        end
        if down ~= true then
            if key == "mouse right" then
-- 右键松开：最终结算（拖动中已经在每帧重分并刷新了界面，这里只补最后一格）
                __MCF_SCOPE.UI.splitPressPending = false
                __MCF_SCOPE.UI.rightHeld = false
                __MCF_SCOPE.UI.rightMode = nil
                __MCF_SCOPE.UI.rightSlot = nil
                __MCF_SCOPE.UI.splitDistributed = false
                __MCF_SCOPE.UI.paintDone = nil
                __MCF_SCOPE.UI.paintCellDone = nil
            end
-- 任何松开都结束本次按下周期：连发语境归零，下一次按下才算
-- 一次真点击（双击判定也依赖这个边界）
            __MCF_SCOPE.UI.pressConsumed = false
-- 左键松开：Shift 批量转移拖动结束（左键不再负责平分，平分已经挪到右键）
            if key == "mouse left" then
                -- [Codex 2026-11-20] Commit left-drag distribution or perform the deferred click.
                local pendingSlot = __MCF_SCOPE.UI.leftSplitSlot
                local committed = 0
                if __MCF_SCOPE.UI.CommitDragSplit ~= nil then
                    committed = tonumber(__MCF_SCOPE.UI.CommitDragSplit(actor, mx, my)) or 0
                end
                __MCF_SCOPE.UI.leftSplitSlot = nil
                if pendingSlot ~= nil and committed < 1 then
                    if type(pendingSlot) == "string" then
                        local cell = tonumber(pendingSlot:match("^c(%d+)$"))
                        if cell then __MCF_SCOPE.ClickCraftCell(actor, cell, "mouse left") end
                        __MCF_SCOPE.UI.ApplyInventory(actor)
                    else
                        __MCF_SCOPE.UI.ClickSlot(pendingSlot, "mouse left", false, false)
                    end
                end
                __MCF_SCOPE.UI.leftHeld = false
                __MCF_SCOPE.UI.dragArmed = false
                __MCF_SCOPE.UI.ResetShiftDrag()
            end
            return true
        end
        if mx == nil then return true end
-- 记录右键按下，拖动时才开始涂 / 才开始平分
        if key == "mouse right" then
            __MCF_SCOPE.UI.rightHeld = true
-- rightMode 只是旧状态兜底：真正分流在 UI.RightDragAt，按每帧的 Shift 现判
            __MCF_SCOPE.UI.rightMode = (shiftDown == true) and "split" or "paint"
            __MCF_SCOPE.UI.splitPressPending = false
            __MCF_SCOPE.UI.splitDistributed = false
            __MCF_SCOPE.UI.paintDone = nil
            __MCF_SCOPE.UI.paintCellDone = nil
-- 记下按下时对准的背包槽：拖动前几帧才补建平分会话时，用它当"起点格"
            __MCF_SCOPE.UI.rightSlot = __MCF_SCOPE.SlotAtPoint(mx, my)
            local c = __MCF_SCOPE.UI.rightSlot == nil and __MCF_SCOPE.CraftCellAtPoint(mx, my) or nil
            __MCF_SCOPE.UI.rightPaintRegion = __MCF_SCOPE.UI.rightSlot and ("s" .. __MCF_SCOPE.UI.rightSlot)
                or (c and ("c" .. c) or nil) -- [Codex 2026-11-20]
        end
        if key == "mouse left" and __MCF_SCOPE.UI.leftHeld then return true end
        __MCF_SCOPE.UI.pressConsumed = true
-- Shift+左键按下：开启"批量转移拖动"
        if key == "mouse left" then
            __MCF_SCOPE.UI.leftHeld = true
            if not __MCF_SCOPE.UI.dragArmed then
                __MCF_SCOPE.UI.dragArmed = true
                if shiftDown == true and __MCF_SCOPE.UI.cursor == nil then
                    __MCF_SCOPE.UI.shiftHeld = true
                    __MCF_SCOPE.UI.shiftDone = {}
                else
                    __MCF_SCOPE.UI.ResetShiftDrag()
                end
            end
        end
        local slot = __MCF_SCOPE.SlotAtPoint(mx, my)
        local armorIdx = slot == nil and __MCF_SCOPE.ArmorSlotAtPoint(mx, my) or nil
        local offhandHit = (slot == nil and armorIdx == nil)
            and __MCF_SCOPE.OffhandSlotAtPoint(mx, my) or nil
        if slot ~= nil then
-- 双击判定：同一格在短时间内点了两下
            local now = __MCF_SCOPE.NowSeconds()
            local isDouble = false
            if key == "mouse left" and now ~= nil and __MCF_SCOPE.UI.lastClickSlot == slot
                and __MCF_SCOPE.UI.lastClickTime ~= nil
                and (now - __MCF_SCOPE.UI.lastClickTime) <= __MCF_SCOPE.DOUBLE_CLICK_SECONDS then
                isDouble = true
                __MCF_SCOPE.UI.lastClickSlot = nil
                __MCF_SCOPE.UI.lastClickTime = nil
            elseif key == "mouse left" and now ~= nil then
                __MCF_SCOPE.UI.lastClickSlot = slot
                __MCF_SCOPE.UI.lastClickTime = now
                -- [Codex 2026-11-20] Double-click collection starts with an empty cursor.
                local first = __MCF_SCOPE.SlotEntry(actor, slot)
                __MCF_SCOPE.UI.lastClickItem = (__MCF_SCOPE.UI.cursor == nil and type(first) == "table")
                    and first.item or nil
            end
            __MCF_SCOPE.UI.lastQuickTarget = nil
-- [Codex 2026-11-20] Defer left click while deciding whether this is a drag.
            local splitArmed = false
            if key == "mouse left" and shiftDown ~= true and not isDouble and __MCF_SCOPE.UI.BeginDragSplit ~= nil then
                local cursorNow = __MCF_SCOPE.UI.cursor
                if cursorNow ~= nil and (tonumber(cursorNow.count) or 0) >= 2 then
-- keepStart = true：这一格先记着，等鼠标移到别的格子才一起分
                    __MCF_SCOPE.UI.BeginDragSplit(actor, slot, true)
-- 用"会话建出来了没有"判定，而不是看返回值：多一层兜底，宁可多分不可漏分
                    if __MCF_SCOPE.UI.splitSession ~= nil then
                        __MCF_SCOPE.UI.leftSplitSlot = slot
                        splitArmed = true
                    end
                end
            end
            if not splitArmed then
                __MCF_SCOPE.UI.ClickSlot(slot, key, shiftDown == true, isDouble)
            end
-- 按下时对准的这格登记为"搬过"：
-- OnFrame 的拖动循环跳过它（否则同一格会被搬两次——虽然 QuickMove
-- 搬完格就空了、重入也只是空转，但"搬不动"的槽会被每帧重试）。
-- 目标格一起记：折返经过它不会再搬回去（防横跳）。
            if key == "mouse left" and __MCF_SCOPE.UI.shiftDone ~= nil then
                __MCF_SCOPE.UI.shiftDone[slot] = true
                local qt = __MCF_SCOPE.UI.lastQuickTarget
                if type(qt) == "number" and qt >= 1 then __MCF_SCOPE.UI.shiftDone[qt] = true end
            end
        elseif armorIdx ~= nil then
-- 护具槽：穿上 / 脱下
            __MCF_SCOPE.ClickArmorSlot(armorIdx, key, shiftDown == true)
-- Shift+左键点过的护具槽登记到本次拖动，避免拖动循环重复处理
            if key == "mouse left" and shiftDown == true
                and type(__MCF_SCOPE.UI.shiftDone) == "table" then
                __MCF_SCOPE.UI.shiftDone["armor" .. tostring(armorIdx)] = true
            end
        elseif offhandHit ~= nil then
-- 副手槽：放入 / 取出
            __MCF_SCOPE.ClickOffhandSlot(key, shiftDown == true)
        else
-- 合成格 / 结果槽
            local cell = __MCF_SCOPE.CraftCellAtPoint(mx, my)
            if cell ~= nil then
                -- [Codex 2026-11-20] Craft slots can initiate the same double-click collection.
                local now, cellKey = __MCF_SCOPE.NowSeconds(), "c" .. cell
                local cur, last = __MCF_SCOPE.UI.cursor, __MCF_SCOPE.UI.lastClickSlot
                if key == "mouse left" and shiftDown ~= true and now ~= nil
                    and last == cellKey and __MCF_SCOPE.UI.lastClickTime ~= nil
                    and now >= __MCF_SCOPE.UI.lastClickTime
                    and now - __MCF_SCOPE.UI.lastClickTime <= __MCF_SCOPE.DOUBLE_CLICK_SECONDS
                    and type(cur) == "table" and cur.item == __MCF_SCOPE.UI.lastClickItem then
                    __MCF_SCOPE.UI.lastClickSlot, __MCF_SCOPE.UI.lastClickTime = nil, nil
                    CollectMatching(actor, cur)
                    return true
                elseif key == "mouse left" and now ~= nil then
                    local first = __MCF_SCOPE.UI.craftCells[cell]
                    __MCF_SCOPE.UI.lastClickSlot, __MCF_SCOPE.UI.lastClickTime = cellKey, now
                    __MCF_SCOPE.UI.lastClickItem = cur == nil and type(first) == "table" and first.item or nil
                end
                -- [Codex 2026-11-20] Craft cells participate in left-drag splitting.
                local cursor = __MCF_SCOPE.UI.cursor
                local armed = key == "mouse left" and shiftDown ~= true
                    and type(cursor) == "table" and (tonumber(cursor.count) or 0) >= 2
                    and type(__MCF_SCOPE.UI.BeginDragSplit) == "function"
                    and __MCF_SCOPE.UI.BeginDragSplit(actor, "c" .. cell, true)
                if armed then
                    __MCF_SCOPE.UI.leftSplitSlot = "c" .. cell
                else
                    __MCF_SCOPE.ClickCraftCell(actor, cell, key)
                    __MCF_SCOPE.UI.ApplyInventory(actor)
                end
            elseif __MCF_SCOPE.ResultAtPoint(mx, my) then
                if key == "mouse left" then
-- Shift+点击：一口气合成到材料用完，产物直接进背包
                    if shiftDown == true then
                        if __MCF_SCOPE.CraftAll(actor) > 0 then __MCF_SCOPE.UI.ApplyInventory(actor) end
                    elseif __MCF_SCOPE.TakeCraftResult(actor) then
                        __MCF_SCOPE.UI.ApplyInventory(actor)
                    end
                end
            elseif __MCF_SCOPE.UI.cursor ~= nil and not __MCF_SCOPE.PanelContains(mx, my) then
-- 点面板外面：丢到地上（左键整摞 / 右键 1 个）
                if key == "mouse left" then
                    __MCF_SCOPE.UI.DropCursor(actor, __MCF_SCOPE.UI.cursor.count)
                else
                    __MCF_SCOPE.UI.DropCursor(actor, 1)
                end
                __MCF_SCOPE.UI.ApplyInventory(actor)
            end
        end
        __MCF_SCOPE.UI.UpdateCursor(mx, my)
        local tipKey = slot
        if tipKey == nil and armorIdx ~= nil then tipKey = "armor" .. tostring(armorIdx) end
        if tipKey == nil and offhandHit ~= nil then tipKey = "offhand" end
        __MCF_SCOPE.UI.UpdateTooltip(tipKey, mx, my)
        return true
    end)
end
-- Shift 批量转移拖动：一帧最多搬几格（滑动再快也不让一帧打出长串跨格写入）
local SHIFT_DRAG_MOVE_BUDGET = 4
-- 轨迹采样点上限：沿上一帧到这一帧的直线约每 6 像素采一个点，不会跨过格子
local SHIFT_DRAG_SAMPLES = 20
local function ForEachSweptPoint(x0, y0, x1, y1, fn)
    if x0 == nil or y0 == nil then
        fn(x1, y1)
        return
    end
    local dx, dy = x1 - x0, y1 - y0
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= 0.5 then
        fn(x1, y1)
        return
    end
    local n = math.ceil(dist / 6)
    if n < 1 then n = 1 elseif n > SHIFT_DRAG_SAMPLES then n = SHIFT_DRAG_SAMPLES end
    for i = 1, n do
        local t = i / n
        fn(x0 + dx * t, y0 + dy * t)
    end
end
-- Shift+左键按住拖动：沿轨迹采样，把扫过的背包格逐格快速转移，
-- 扫过护具槽则直接卸下（主栏 <-> 快捷栏 / 可穿护具，QuickMove 按各格自身语义定方向）。
-- 返回是否有搬动，调用方据此刷新界面
function __MCF_SCOPE.UI.ShiftDragAt(actor, mx, my)
    local UI = __MCF_SCOPE.UI
    if type(UI.shiftDone) ~= "table" then return false end
    if mx == nil then return false end
    local moved = false
    local budget = SHIFT_DRAG_MOVE_BUDGET
    ForEachSweptPoint(UI.shiftMx, UI.shiftMy, mx, my, function(sx, sy)
        if budget <= 0 then return end
-- 护具槽：Shift+左键扫过即卸下，每槽一次
        local armorIdx = __MCF_SCOPE.ArmorSlotAtPoint(sx, sy)
        if armorIdx ~= nil then
            local key = "armor" .. tostring(armorIdx)
            if UI.shiftDone[key] then return end
            UI.shiftDone[key] = true
            if __MCF_SCOPE.ClickArmorSlot(armorIdx, "mouse left", true) then
                moved = true
                budget = budget - 1
            end
            return
        end
        local slot = __MCF_SCOPE.SlotAtPoint(sx, sy)
        if slot == nil or UI.shiftDone[slot] then return end
        UI.shiftDone[slot] = true
        local qt = __MCF_SCOPE.QuickMove(actor, slot, "mouse left")
        if qt ~= nil then
            moved = true
            budget = budget - 1
-- 目标格一起记：折返经过它不会再搬回去（防工具栏<->物品栏来回横跳）
            if type(qt) == "number" and qt >= 1 then UI.shiftDone[qt] = true end
        end
    end)
    UI.shiftMx, UI.shiftMy = mx, my
    return moved
end
function __MCF_SCOPE.UI.OnFrame(timeDelta, shiftDown)
    return __MCF_SCOPE.RunScreen(function()
        if __MCF_SCOPE.UI.closing or not __MCF_SCOPE.UI.visible then return end
        if not __MCF_SCOPE.Exists() then
            MCF_Invoke(__MCF_SCOPE.UI.Close)
            return
        end
        local actor = __MCF_SCOPE.CurrentActor()
        if type(__MCF_SCOPE.UI.RefreshGlint) == "function" then
            __MCF_SCOPE.UI.RefreshGlint(actor, timeDelta)
        end
        local mx, my = __MCF_SCOPE.MousePos()
        if mx == nil then
            __MCF_SCOPE.HideTooltip()
            __MCF_SCOPE.HideHover()
            return
        end
        local key, hx, hy, hw, hh = __MCF_SCOPE.HoverTarget(mx, my)
        if key ~= __MCF_SCOPE.UI.hoverSlot then
            if key == nil then
                __MCF_SCOPE.HideHover()
            else
                __MCF_SCOPE.UI.ShowHoverRect(key, hx, hy, hw, hh)
            end
        elseif key ~= nil then
-- 同一格但面板可能被拖动过：每帧重新对齐一次，保证框贴着格子
            __MCF_SCOPE.UI.ShowHoverRect(key, hx, hy, hw, hh)
        end
-- 右键拖动：两个模式
-- · paint（默认）：逐格放 1 个（PaintSlot 自带去重，每格只放一次）
-- · split（按住 Shift）：平分（06b_drag_split）
-- 右键拖动：平分 / 逐格放 1 个都在 RightDragAt 里按当前 Shift 现判。
-- 这条路是关键：引擎只在按下/松开时发鼠标事件，拖动过程中没有事件，
-- 所以"长按右键扫过格子"全靠这里每帧补一刀。
        if __MCF_SCOPE.UI.rightHeld then
            __MCF_SCOPE.UI.RightDragAt(actor, mx, my, shiftDown)
        end
        -- [Codex 2026-11-20] Only left drag distributes; Shift never paints quick moves.
        if __MCF_SCOPE.UI.leftHeld and __MCF_SCOPE.UI.leftSplitSlot ~= nil
            and type(__MCF_SCOPE.UI.DragSplitAt) == "function" then
            __MCF_SCOPE.UI.DragSplitAt(actor, mx, my)
        end
-- Shift+左键按住拖动：滑过的背包格逐格批量转移（每帧现查 Shift，松开即暂停）
        if __MCF_SCOPE.UI.leftHeld and __MCF_SCOPE.UI.shiftHeld == true
            and shiftDown == true and type(__MCF_SCOPE.UI.ShiftDragAt) == "function" then
            if __MCF_SCOPE.UI.ShiftDragAt(actor, mx, my) then
                __MCF_SCOPE.UI.ApplyInventory(actor)
            end
        end
-- 拖动中每帧更新轨迹终点：Shift 松开再按回时不会从旧位置拉直线
        if __MCF_SCOPE.UI.leftHeld then
            __MCF_SCOPE.UI.shiftMx, __MCF_SCOPE.UI.shiftMy = mx, my
        end
        __MCF_SCOPE.UI.UpdateTooltip(key, mx, my)
        __MCF_SCOPE.UI.UpdateCursor(mx, my)
    end)
end
-- 关闭 / 重开 / 切人前的收尾：把鼠标上拿着的物品放回背包。
function __MCF_SCOPE.UI.ReturnCraftCells(actor)
    if actor == nil then actor = __MCF_SCOPE.CurrentActor() end
    local key = nil
    if actor ~= nil then
        key = actor.playerId or actor.id
    else
        key = __MCF_SCOPE.UI.playerKey
    end
    if key == nil then return 0 end
    if type(__MCF_SCOPE.P.CraftSlot) ~= "function" then return 0 end
-- 数据读写统一用 key（P.* 同时接受 actor 和 id）
    local who = key
    local returned = 0
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local entry = __MCF_SCOPE.P.CraftSlot(who, i)
        if type(entry) == "table" and type(entry.item) == "string"
            and entry.item ~= "" then
            local item = entry.item
            local count = math.floor(tonumber(entry.count) or 0)
            local cellDur = entry.dur
            local cellEnch = entry.ench
-- 先清这一格的数据（并广播），避免中途失败导致物品被复制
            if type(__MCF_SCOPE.P.SetCraftSlot) == "function" then
                __MCF_SCOPE.P.SetCraftSlot(who, i, nil, 0)
            end
-- 广播这一格已清空（和 UI 里其它合成格操作同一套协议）
            if type(SendScriptEvent) == "function" then
                local payload = tostring(key) .. "|" .. tostring(i) .. "||0"
                MCF_Invoke(SendScriptEvent, "MCF_PlayerCraftSet",
                    string.format("%q", payload),
                    MCF_Target("_mcf_players"), true)
            end
            if count > 0 then
                if actor ~= nil then
-- 有人物：按正常路径塞回背包（会广播每一格）
                    local rest = count
                    local first, last = __MCF_SCOPE.P.HotbarRange()
                    local mFirst, mLast = __MCF_SCOPE.P.MainRange()
                    local ranges = { { first, last }, { mFirst, mLast } }
-- 1) 补同类未满
                    for r = 1, #ranges do
                        local from, to = ranges[r][1], ranges[r][2]
                        for slot = from, to do
                            if rest <= 0 then break end
                            local e = __MCF_SCOPE.SlotEntry(actor, slot)
                            if type(e) == "table" and e.item == item then
                                local space = __MCF_SCOPE.P.MaxStackOf(item) - e.count
                                if space > 0 then
                                    local put = math.min(space, rest)
                                    __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, item, e.count + put)
                                    rest = rest - put
                                end
                            end
                        end
                    end
-- 2) 占空格
                    for r = 1, #ranges do
                        local from, to = ranges[r][1], ranges[r][2]
                        for slot = from, to do
                            if rest <= 0 then break end
                            if __MCF_SCOPE.SlotEntry(actor, slot) == nil then
                                local put = math.min(__MCF_SCOPE.P.MaxStackOf(item), rest)
-- 耐久 / 附魔跟物走：合成格退回背包时带上原耐久与原词条（工具不回满、不掉附魔）
                                __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, item, put, cellDur, cellEnch)
                                rest = rest - put
                            end
                        end
                    end
-- 3) 背包实在放不下：丢地上
                    if rest > 0 then
                        __MCF_SCOPE.UI.cursor = { item = item, count = rest, dur = cellDur, ench = cellEnch }
                        local dropped = MCF_Invoke(__MCF_SCOPE.UI.DropCursor, actor, rest)
                        if not dropped then
                            if type(Log) == "function" then
                                MCF_Invoke(Log, "[MCF.Players] craft return lost: "
                                    .. tostring(item) .. " x" .. tostring(rest))
                            end
                        end
                        __MCF_SCOPE.UI.cursor = nil
                    end
                else
-- 人物已删除：直接写进玩家记录（没有 actor 可丢物品，
-- 少数量也一起塞进去，塞不下就算了 —— 至少不会静默消失）
                    if type(__MCF_SCOPE.P.AddItem) == "function" then
                        local added = __MCF_SCOPE.P.AddItem(who, item, count)
                        if (tonumber(added) or 0) < count and type(Log) == "function" then
                            MCF_Invoke(Log, "[MCF.Players] craft return partial (no actor): "
                                .. tostring(item) .. " " .. tostring(added) .. "/" .. tostring(count))
                        end
                    end
                end
                returned = returned + count
            end
        end
    end
    return returned
end
function __MCF_SCOPE.UI.CleanupAux()
    local actor = __MCF_SCOPE.CurrentActor()
    if __MCF_SCOPE.UI.cursor ~= nil then
        local ok = MCF_Invoke(__MCF_SCOPE.UI.PutCursorInRange, actor, nil)
        if not ok or __MCF_SCOPE.UI.cursor ~= nil then
            MCF_Invoke(__MCF_SCOPE.UI.DropCursor, actor, __MCF_SCOPE.UI.cursor and __MCF_SCOPE.UI.cursor.count or 0)
        end
    end
    MCF_Invoke(__MCF_SCOPE.UI.FlushDirty)
    __MCF_SCOPE.HideTooltip()
    __MCF_SCOPE.HideHover()
    __MCF_SCOPE.ClearCursorControls()
end
-- 对外状态机
-- 显示 / 隐藏。show=true 时 actor 必须是存活人物，否则直接返回 false 并保持关闭。
-- show=nil 时按当前可见状态切换。
