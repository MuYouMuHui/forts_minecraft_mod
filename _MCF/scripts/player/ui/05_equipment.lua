-- equipment：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
-- 本局是否起床战争：与 player/state/02_records.lua 同款判定（读共同 data.mcfMode）
local function BedwarsActive()
    return type(data) == "table" and tostring(data.mcfMode) == "bedwars"
end
-- ★ 已装填的弩 = "crossbow_loaded" 物品（装填状态写在物品本身上）：
--   背包里挪动 / 丢出 / 捡回 / 进箱子，状态跟物品自动走，UI 层不需要
--   再做任何标记搬运（旧版 cursorLoaded + 排队落笔机制已整体退役）。
function __MCF_SCOPE.UI.ShowHoverRect(key, x, y, w, h)
    local s = __MCF_SCOPE.UI.settings
    if not s.showHover or key == nil or not __MCF_SCOPE.Exists() then
        __MCF_SCOPE.HideHover()
        return
    end
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
        local hoverSprite = s.hoverSprite
-- 按 UI 缩放选同尺寸的悬停框：MCFP_HOVER_<scale>；
-- 配置里显式指定了 sprite 的以配置为准（方便换风格）。
        if hoverSprite == nil or hoverSprite == "MCFP_HOTBAR_SEL" then
            hoverSprite = "MCFP_HOVER_" .. tostring(math.floor(tonumber(s.scale) or 2))
        end
        local ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.HOVER, hoverSprite,
            ANCHOR_TOP_LEFT, { x = w, y = h, z = 0 },
            { x = x, y = y, z = s.hoverZ }, false)
        if not ok or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
            ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.HOVER, "MCFP_HOVER_BORDER",
                ANCHOR_TOP_LEFT, { x = w, y = h, z = 0 },
                { x = x, y = y, z = s.hoverZ }, false)
        end
        if not ok or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
            MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.HOVER, "MCFP_SLOT",
                ANCHOR_TOP_LEFT, { x = w, y = h, z = 0 },
                { x = x, y = y, z = s.hoverZ }, false)
        end
    end
-- 尺寸可能因为缩放而变，每次都对齐到当前格子
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", __MCF_SCOPE.HOVER, { x = w, y = h, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", __MCF_SCOPE.HOVER, { x = x, y = y, z = s.hoverZ })
    end
-- 创建失败就把 hoverSlot 留空，下一帧还会再试。
    __MCF_SCOPE.UI.hoverSlot = __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) and key or nil
end
-- 兼容旧调用：按背包槽号画悬停框
function __MCF_SCOPE.UI.UpdateHover(slot)
    if slot == nil then
        __MCF_SCOPE.HideHover()
        return
    end
    local x, y, w, h = __MCF_SCOPE.SlotRect(slot)
    __MCF_SCOPE.UI.ShowHoverRect(slot, x, y, w, h)
end
-- 鼠标现在指着什么：背包格 / 合成格 / 结果槽。返回 key + 矩形。
function __MCF_SCOPE.HoverTarget(mx, my)
    local slot = __MCF_SCOPE.SlotAtPoint(mx, my)
    if slot ~= nil then
        local x, y, w, h = __MCF_SCOPE.SlotRect(slot)
        return slot, x, y, w, h
    end
    local armorIdx = __MCF_SCOPE.ArmorSlotAtPoint(mx, my)
    if armorIdx ~= nil then
        local x, y, w, h = __MCF_SCOPE.ArmorSlotRect(armorIdx)
        return "armor" .. tostring(armorIdx), x, y, w, h
    end
    if __MCF_SCOPE.OffhandSlotAtPoint(mx, my) then
        local x, y, w, h = __MCF_SCOPE.OffhandSlotRect()
        return "offhand", x, y, w, h
    end
    if __MCF_SCOPE.PanelContains(mx, my) then
        for i = 1, __MCF_SCOPE.CRAFT_CELLS do
            local x, y, w, h = __MCF_SCOPE.CellRect(__MCF_SCOPE.CraftPos(i))
            if mx >= x and mx < x + w and my >= y and my < y + h then
                return "craft" .. tostring(i), x, y, w, h
            end
        end
        local x, y, w, h = __MCF_SCOPE.CellRect(__MCF_SCOPE.CraftResultPos())
        if mx >= x and mx < x + w and my >= y and my < y + h then
            return "craftresult", x, y, w, h
        end
    end
    return nil
end
__MCF_SCOPE.UI.HoverTarget = __MCF_SCOPE.HoverTarget
-- 点击规则（和原版背包一致）
__MCF_SCOPE.DOUBLE_CLICK_SECONDS = 0.32
function __MCF_SCOPE.NowSeconds()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" and t == t then return t end
    end
    return nil
end
-- 记下"本地改过但还没广播"的格子；关闭面板时统一补发
function __MCF_SCOPE.MarkDirty(slot)
    __MCF_SCOPE.UI.dirtySlots = __MCF_SCOPE.UI.dirtySlots or {}
    if slot ~= nil then __MCF_SCOPE.UI.dirtySlots[slot] = true end
end
-- 立刻把某个格子的当前状态广播出去（放下 / 移动 / 交换都走这里）
function __MCF_SCOPE.BroadcastSlotNow(playerId, slot)
    if type(SendScriptEvent) ~= "function" or playerId == nil or __MCF_SCOPE.P.Slot == nil then
        return
    end
    local entry = __MCF_SCOPE.P.Slot(playerId, slot)
    local item, count = "", 0
    if type(entry) == "table" and type(entry.item) == "string" then
        item = entry.item
        count = math.floor(tonumber(entry.count) or 0)
    end
    local payload = tostring(playerId) .. "|" .. tostring(slot) .. "|"
        .. item .. "|" .. tostring(count)
    MCF_Invoke(SendScriptEvent, "MCF_PlayerInventorySet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
    if __MCF_SCOPE.UI.dirtySlots ~= nil then __MCF_SCOPE.UI.dirtySlots[slot] = nil end
end
-- 关闭面板前：把本地改过、还没广播的格子补发一遍
function __MCF_SCOPE.UI.FlushDirty()
    local playerId = __MCF_SCOPE.UI.playerKey
    if playerId == nil or type(__MCF_SCOPE.UI.dirtySlots) ~= "table" then return end
    for slot in pairs(__MCF_SCOPE.UI.dirtySlots) do
        __MCF_SCOPE.BroadcastSlotNow(playerId, slot)
    end
    __MCF_SCOPE.UI.dirtySlots = {}
end
-- 本地改一格（不广播，只记脏）；dur 可选 = 随格携带的耐久（残量回写不洗满）
-- ench 可选 = 随格携带的附魔（拿起 / 放下 / 交换必须一起搬，否则词条被清空）
function __MCF_SCOPE.SetSlotQuiet(actor, slot, item, count, dur, ench)
    if actor == nil or __MCF_SCOPE.P.SetSlot == nil then return false end
    local ok = __MCF_SCOPE.P.SetSlot(actor, slot, item, count, dur, ench)
    if ok then __MCF_SCOPE.MarkDirty(slot) end
    return ok
end
-- 本地改一格并立刻广播（放下 / 移动用）；dur / ench 可选 = 随格携带的耐久与附魔
function __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, item, count, dur, ench)
    if actor == nil or __MCF_SCOPE.P.SetSlot == nil then return false end
    local ok = __MCF_SCOPE.P.SetSlot(actor, slot, item, count, dur, ench)
    if ok then
        __MCF_SCOPE.MarkDirty(slot)
        __MCF_SCOPE.BroadcastSlotNow(actor.playerId or actor.id, slot)
    end
    return ok
end
-- 找第一个能放下这种物品的格子（同类未满优先，其次空格）
-- range: "hotbar" / "main" / nil（全部）
function __MCF_SCOPE.FindSlotFor(actor, item, range)
    local first, last
    if range == "hotbar" then
        first, last = __MCF_SCOPE.P.HotbarRange()
    elseif range == "main" then
        first, last = __MCF_SCOPE.P.MainRange()
    else
        first, last = 1, __MCF_SCOPE.P.SLOT_COUNT
    end
    local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
    for i = first, last do
        local entry = __MCF_SCOPE.SlotEntry(actor, i)
        if type(entry) == "table" and entry.item == item
            and (tonumber(entry.count) or 0) < maxStack then
            return i
        end
    end
    for i = first, last do
        if __MCF_SCOPE.SlotEntry(actor, i) == nil then return i end
    end
    return nil
end
-- 护具槽：穿上 / 脱下
-- 广播一个护具槽：params = "playerId|slot|item"（item 为空 = 脱下）
function __MCF_SCOPE.BroadcastArmor(playerId, slot)
    if type(SendScriptEvent) ~= "function" or playerId == nil then return end
    local item = nil
    if type(__MCF_SCOPE.P.WornSlot) == "function" then item = __MCF_SCOPE.P.WornSlot(playerId, slot) end
    local payload = tostring(playerId) .. "|" .. tostring(slot or "") .. "|"
        .. tostring(item or "")
    MCF_Invoke(SendScriptEvent, "MCF_PlayerArmorSet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
end
-- 本地写护具槽 + 广播
-- dur / ench 可选：穿上时把背包格里的耐久与附魔一起带到身上（脱下由调用方读回）
function __MCF_SCOPE.SetWornAndBroadcast(actor, slot, item, dur, ench)
    if actor == nil or type(__MCF_SCOPE.P.SetWorn) ~= "function" then return false end
    local ok = __MCF_SCOPE.P.SetWorn(actor, slot, item, dur, ench)
    if ok then
        __MCF_SCOPE.BroadcastArmor(actor.playerId or actor.id, slot)
-- 穿 / 脱护甲：立刻补一包姿态（armorMask / 外观变化这一帧就发出去，
-- 不等 2 帧周期；其他端"显示未穿戴"靠这条兜底）
        if type(mcf_api_RefreshPose) == "function" then
            mcf_api_RefreshPose(actor.playerId or actor.id)
        end
-- 本机人物：立刻换遮罩，不用等 Actors.Tick 的 10 帧轮询
        if type(actor.SetArmor) == "function" and type(__MCF_SCOPE.P.WornArmor) == "function" then
            local okA, worn = MCF_Invoke(__MCF_SCOPE.P.WornArmor, actor)
            if okA and type(worn) == "table" then
                MCF_Invoke(actor.SetArmor, actor, worn)
            end
        end
    end
    return ok
end
-- 这个物品能不能穿到这个槽
function __MCF_SCOPE.CanWear(slot, item)
    if type(item) ~= "string" or item == "" then return false end
    if type(__MCF_SCOPE.P.ArmorOf) ~= "function" then return false end
    local info = __MCF_SCOPE.P.ArmorOf(item)
    return info ~= nil and info.armor == slot
end
-- 把一个背包格的护具穿到对应槽（shift+点击用）。
-- 槽里已经有东西就交换：旧护具回到这个背包格。
function __MCF_SCOPE.EquipArmorFromSlot(actor, slot)
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if entry == nil then return false end
    if type(__MCF_SCOPE.P.ArmorOf) ~= "function" then return false end
    local info = __MCF_SCOPE.P.ArmorOf(entry.item)
    if info == nil or info.armor == nil then return false end
    local wornSlot = info.armor
    local old = nil
    if type(__MCF_SCOPE.P.WornSlot) == "function" then old = __MCF_SCOPE.P.WornSlot(actor, wornSlot) end
-- 耐久跟装备走：穿上的带上格子里的耐久，被换下来的带身上的耐久回格子
    local wornDur = nil
    if type(__MCF_SCOPE.P.WornDur) == "function" and old ~= nil then
        wornDur = __MCF_SCOPE.P.WornDur(actor, wornSlot)
    end
-- 附魔跟装备走：穿上的带格子里的词条，被换下来的带身上的词条回格子（读在 SetWorn 覆盖之前）
    local oldEnch = nil
    if type(__MCF_SCOPE.P.WornEnch) == "function" and old ~= nil then
        oldEnch = __MCF_SCOPE.P.WornEnch(actor, wornSlot)
    end
    local entryDur = (type(entry) == "table") and entry.dur or nil
    local entryEnch = (type(entry) == "table") and entry.ench or nil
    if not __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, entry.item, entryDur, entryEnch) then return false end
    if old ~= nil then
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, old, 1, wornDur, oldEnch) then
            __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, old, wornDur, oldEnch)  -- 回滚
            return false
        end
    else
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, nil, 0) then
            __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, old, wornDur, oldEnch)  -- 回滚
            return false
        end
    end
    return true
end
-- 右键穿戴**手里拿着的护甲**
function __MCF_SCOPE.WearHeldArmor(actor)
    if actor == nil then return "noactor" end
    local P = __MCF_SCOPE.P
    if type(P.HotbarIndex) ~= "function" or type(P.Slot) ~= "function" then return "failed" end
    local idx = math.floor(tonumber(P.HotbarIndex(actor)) or 1)
    if idx < 1 then idx = 1 end
    local hFirst = 1
    local hLast = idx
    if type(P.HotbarRange) == "function" then
        local okR, first, last = MCF_Invoke(P.HotbarRange)
        if okR and first ~= nil and last ~= nil then
            hFirst, hLast = first, last
        end
    end
    local slot = hFirst + idx - 1
    if slot > hLast then slot = hLast end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if entry == nil or entry.item == nil then return "empty" end
    if type(P.ArmorOf) ~= "function" then return "notarmor" end
    local info = P.ArmorOf(entry.item)
    if info == nil or info.armor == nil then return "notarmor" end
    local wornSlot = info.armor
    local old = nil
    if type(P.WornSlot) == "function" then old = P.WornSlot(actor, wornSlot) end
    if old ~= nil then
-- 护甲栏里已有其他护甲 → 不穿。**不交换**（交换是 Shift+点击的行为）。
        return "occupied"
    end
-- 耐久跟装备走：穿上的带上格子里的耐久；附魔同样跟着这件护具走
    local entryDur = (type(entry) == "table") and entry.dur or nil
    local entryEnch = (type(entry) == "table") and entry.ench or nil
    if not __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, entry.item, entryDur, entryEnch) then
        return "failed"
    end
    local left = math.floor(tonumber(entry.count) or 1) - 1
    if left > 0 then
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, left, entry.dur, entry.ench) then
            __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, nil)  -- 回滚
            return "failed"
        end
    else
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, nil, 0) then
            __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, nil)  -- 回滚
            return "failed"
        end
    end
    return "worn"
end
if type(__MCF_SCOPE.P) == "table" then
    __MCF_SCOPE.P.WearHeldArmor = __MCF_SCOPE.WearHeldArmor
-- 弓要"扣 1 支箭"并让各端看到 —— 作用域外的脚本（vitals/07_ranged）也要能写格子
    __MCF_SCOPE.P.SetSlotAndBroadcast = __MCF_SCOPE.SetSlotAndBroadcast
end
-- 脱下护具槽，放回背包；背包塞不下就失败（保持原状，不丢东西）
function __MCF_SCOPE.UnequipArmor(actor, index)
-- 起床战争：护甲买定离手，不允许脱下（需求）。商店购买的甲由购买流程
-- 直接写 rec.worn，不走这里，不受影响。
    if BedwarsActive() then return false end
    local wornSlot = __MCF_SCOPE.P.ARMOR_SLOT_ORDER[index]
    if wornSlot == nil then return false end
    local item = nil
    if type(__MCF_SCOPE.P.WornSlot) == "function" then item = __MCF_SCOPE.P.WornSlot(actor, wornSlot) end
    if item == nil then return false end
    local target = __MCF_SCOPE.FindSlotFor(actor, item, nil)
    if target == nil then return false end
    local dst = __MCF_SCOPE.SlotEntry(actor, target)
-- 耐久跟装备走：脱下的护具把身上的耐久带回背包格
    local wornDur = nil
    if type(__MCF_SCOPE.P.WornDur) == "function" then
        wornDur = __MCF_SCOPE.P.WornDur(actor, wornSlot)
    end
-- 附魔跟装备走：脱下的护具把身上的词条带回背包格（读在 SetWorn 清空之前）
    local wornEnch = nil
    if type(__MCF_SCOPE.P.WornEnch) == "function" then
        wornEnch = __MCF_SCOPE.P.WornEnch(actor, wornSlot)
    end
    if not __MCF_SCOPE.SetWornAndBroadcast(actor, wornSlot, nil) then return false end
    if dst == nil then
        __MCF_SCOPE.SetSlotAndBroadcast(actor, target, item, 1, wornDur, wornEnch)
    else
        __MCF_SCOPE.SetSlotAndBroadcast(actor, target, dst.item, dst.count + 1)
    end
    return true
end
-- 背包里按 1..9：把物品在"鼠标指向的格子"与"快捷栏第 n 格"之间快速转移
function __MCF_SCOPE.UI.QuickToHotbar(n, craftFirstPress)
    local actor = __MCF_SCOPE.CurrentActor()
    if actor == nil or not __MCF_SCOPE.ActorAlive(actor) then return false end
    n = math.floor(tonumber(n) or 0)
    local hFirst, hLast = __MCF_SCOPE.P.HotbarRange()
    local target = hFirst + n - 1
    if n < 1 or target > hLast then return false end
    -- [Codex 2026-11-20] The crafting result has priority over ordinary slot swaps.
    local mxResult, myResult = __MCF_SCOPE.MousePos()
    if mxResult ~= nil and __MCF_SCOPE.ResultAtPoint(mxResult, myResult) then
        if craftFirstPress == false then return true end -- [Codex 2026-11-20]
        local made = __MCF_SCOPE.TakeCraftResult(actor, target)
        if made then __MCF_SCOPE.UI.ApplyInventory(actor) end
        return true
    end
    local dst = __MCF_SCOPE.SlotEntry(actor, target)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor ~= nil then
-- 手上有东西：和第 n 格交换（格子里原有物品回到手上）
-- 耐久跟物走：两边各带原耐久（工具在光标 ↔ 快捷栏之间交换不回满）
        local old = dst
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, target, cursor.item, cursor.count, cursor.dur, cursor.ench) then
            return false
        end
        if old ~= nil then
            __MCF_SCOPE.UI.cursor = { item = old.item, count = old.count, dur = old.dur, ench = old.ench }
        else
            __MCF_SCOPE.UI.cursor = nil
        end
        __MCF_SCOPE.UI.ApplyInventory(actor)
        return true
    end
-- 手上没东西：看鼠标指着哪一格
    local mx, my = __MCF_SCOPE.MousePos()
    if mx == nil then return false end
    local slot = __MCF_SCOPE.SlotAtPoint(mx, my)
    if slot == nil then return false end
    if slot == target then
-- 鼠标指着的就是目标快捷栏格本身：没有可搬的东西。
        __MCF_SCOPE.UI.lastQuickResult = "same-slot"
        return true
    end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if entry == nil then
        if dst == nil then
            __MCF_SCOPE.UI.lastQuickResult = "both-empty"
            return false
        end
        local dstCount = math.floor(tonumber(dst.count) or 0)
        if dstCount <= 0 then
            __MCF_SCOPE.UI.lastQuickResult = "both-empty"
            return false
        end
-- 先把物品写进悬停的空格，再清空快捷栏那一格（耐久 / 附魔跟物走）。
        if not __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, dst.item, dstCount, dst.dur, dst.ench) then
            return false
        end
        __MCF_SCOPE.SetSlotAndBroadcast(actor, target, nil, 0)
        __MCF_SCOPE.UI.ApplyInventory(actor)
        __MCF_SCOPE.UI.lastQuickResult = "moved-to-hover"
        return true
    end
    -- [Codex 2026-11-20] Number keys swap whole stacks, including identical items.
    local dstItem = dst and dst.item or nil
    local dstCount = dst and dst.count or 0
-- 耐久 / 附魔跟物走：整组对调双方各带原耐久与原词条（工具背包 ↔ 快捷栏交换不回满、不掉附魔）
    if not __MCF_SCOPE.SetSlotAndBroadcast(actor, target, entry.item, entry.count, entry.dur, entry.ench) then
        return false
    end
    __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, dstItem, dstCount, dst and dst.dur or nil, dst and dst.ench or nil)
    __MCF_SCOPE.UI.ApplyInventory(actor)
    __MCF_SCOPE.UI.lastQuickResult = "moved"
    return true
end
-- 把鼠标上那摞放进某个区间；放不下返回 false（调用方决定是否丢地上）
function __MCF_SCOPE.UI.PutCursorInRange(actor, range)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then return true end
    local slot = __MCF_SCOPE.FindSlotFor(actor, cursor.item, range)
    if slot == nil then return false end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    local maxStack = __MCF_SCOPE.P.MaxStackOf(cursor.item)
    if entry == nil then
        local put = math.min(maxStack, cursor.count)
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, cursor.item, put, cursor.dur, cursor.ench)
        cursor.count = cursor.count - put
    else
        local space = maxStack - entry.count
        local put = math.min(space, cursor.count)
        if put > 0 then
            __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, entry.count + put)
            cursor.count = cursor.count - put
        end
    end
    if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
    return true
end
-- 把 item × n 扔到世界里（广播掉落物，各端都会生成一个）；成功返回 true
-- ★ 丢出去的东西是什么物品就落什么物品 —— 已装填的弩丢出去是
--   "crossbow_loaded"，捡回来还是它，装填状态天然跟走。
-- dur 可选 = 随掉落保留的耐久（nil / <=0 = 满耐久）；装备面板丢出的工具 /
-- 护具必须带上，否则捡回来耐久回满（与 Q 键丢出同一口径）。
-- ench 可选 = 随掉落保留的附魔（第 10 参与物品模块 / 事务统一的公开口径一致）。
function __MCF_SCOPE.ThrowToWorld(actor, item, n, dur, ench)
    if actor == nil or type(item) ~= "string" or item == "" then return false end
    n = math.floor(tonumber(n) or 0)
    if n <= 0 then return false end
    if type(MCFActors) ~= "table"
        or type(MCFActors.BroadcastDrop) ~= "function" then
        return false
    end
    local unit = tonumber(actor.unit) or 128
    local up = 1
    if type(MCFActors.Control) == "table" then
        local v = MCFActors.Control.UpSign
        if v == 1 or v == -1 then up = v end
    end
    __MCF_SCOPE.UI.dropSeq = (__MCF_SCOPE.UI.dropSeq or 0) + 1
    local key = string.format("drop:%s:%s:%s",
        tostring(actor.playerId or actor.id), tostring(__MCF_SCOPE.UI.dropSeq),
        tostring(item))
    local vx, vy = (actor.facing or 1) * unit * 6, up * unit * 1.0
    if type(MCFActors.MouseWorldRaw) == "function" then
        local ok2, wx, wy = MCF_Invoke(MCFActors.MouseWorldRaw)
        if ok2 and wx ~= nil and wy ~= nil and actor.x ~= nil then
            local dx, dy = wx - actor.x, wy - actor.y
            local len = math.sqrt(dx * dx + dy * dy)
            local minLen = unit * 0.5
            if len >= minLen then
-- 鼠标在人物脚下时不丢方向（除零 + 手感差）
                local speed = unit * 4.2
                vx = dx / len * speed
                vy = dy / len * speed + up * unit * 0.36
            end
        end
    end
    local dropX, dropY = actor.x, actor.y + up * unit * 1.45
    local durValue = tonumber(dur)  -- BroadcastDrop 第 9 参 = 掉落保留的耐久
    local ok, spawned = MCF_Invoke(MCFActors.BroadcastDrop, item, n,
        dropX, dropY, key, vx, vy, nil, durValue, ench)  -- 第 10 参 = 掉落保留的附魔
    if not ok or spawned == false then return false end
    return true
end
-- 把鼠标上那摞丢到世界里（广播掉落物，各端都会生成一个）
function __MCF_SCOPE.UI.DropCursor(actor, count)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then return false end
    local n = math.floor(tonumber(count) or cursor.count)
    if n <= 0 then return false end
    if n > cursor.count then n = cursor.count end
-- 手里那摞的耐久 / 附魔跟走（耐久物品 maxStack=1，n 一定等于整摞）
    if not __MCF_SCOPE.ThrowToWorld(actor, cursor.item, n, cursor.dur, cursor.ench) then return false end
    cursor.count = cursor.count - n
    if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
    return true
end
-- 把背包某一格的物品扔到世界里；count 省略 = 整格
-- 先扣格子再生成掉落物：生成失败就一个都不扣，绝不凭空少东西。
function __MCF_SCOPE.UI.DropSlot(actor, slot, count)
    if actor == nil or slot == nil then return false end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if type(entry) ~= "table" or type(entry.item) ~= "string"
        or entry.item == "" then
        return false
    end
    local have = math.floor(tonumber(entry.count) or 0)
    if have <= 0 then return false end
    local n = have
    if count ~= nil then
        n = math.floor(tonumber(count) or have)
        if n < 1 then return false end
        if n > have then n = have end
    end
-- 耐久 / 附魔跟掉落走：整格丢出带上这一格的耐久与词条（耐久物品 maxStack=1，必然整格）；
-- 部分丢出只可能发生在堆叠类物品上，耐久 / 附魔本来就是 nil
    if not __MCF_SCOPE.ThrowToWorld(actor, entry.item, n, (n >= have) and entry.dur or nil,
        (n >= have) and entry.ench or nil) then return false end
    if have - n > 0 then
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, have - n)
    else
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, nil, 0)
    end
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
-- 背包开着时按 Q：扔掉鼠标指着的那一格
-- 手里正拖着东西（UI.cursor）时优先扔手里那摞 —— 视觉上它就贴在鼠标上。
-- 鼠标没指着任何格子时返回 false；调用方照样会吞掉 Q，
-- 所以绝不会落回"丢快捷栏选中格"的默认行为。
function __MCF_SCOPE.UI.DropHovered(actor, wholeStack)
    if actor == nil then return false end
    if __MCF_SCOPE.UI.cursor ~= nil then
        local n = 1
        if wholeStack then n = __MCF_SCOPE.UI.cursor.count end
        return __MCF_SCOPE.UI.DropCursor(actor, n) == true
    end
    local mx, my = __MCF_SCOPE.MousePos()
    if mx == nil then return false end
    local slot = __MCF_SCOPE.SlotAtPoint(mx, my)
    if slot == nil then return false end
    if wholeStack then
        return __MCF_SCOPE.UI.DropSlot(actor, slot) == true
    end
    return __MCF_SCOPE.UI.DropSlot(actor, slot, 1) == true
end
-- 双击：把背包里所有同类物品并到这一格（不超过堆叠上限）
function __MCF_SCOPE.CollectSameItem(actor, slot)
    local base = __MCF_SCOPE.SlotEntry(actor, slot)
    if base == nil then return false end
    local maxStack = __MCF_SCOPE.P.MaxStackOf(base.item)
    local total = base.count
    local moved = false
    for i = 1, __MCF_SCOPE.P.SLOT_COUNT do
        if i ~= slot and total < maxStack then
            local entry = __MCF_SCOPE.SlotEntry(actor, i)
            if type(entry) == "table" and entry.item == base.item then
                local take = math.min(entry.count, maxStack - total)
                if take > 0 then
                    total = total + take
                    if entry.count > take then
                        __MCF_SCOPE.SetSlotAndBroadcast(actor, i, entry.item, entry.count - take)
                    else
                        __MCF_SCOPE.SetSlotAndBroadcast(actor, i, nil, 0)
                    end
                    moved = true
                end
            end
        end
    end
    if moved then
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, base.item, total)
    end
    return moved
end
-- Shift+点击：背包 <-> 快捷栏 快速转移（鼠标上不能有东西）
-- 返回目标槽号（>=1）；-1 = 护甲穿戴（没有"槽位转移"）；nil = 失败。
function __MCF_SCOPE.QuickMove(actor, slot, button)
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if entry == nil then return nil end
-- 护具：Shift+点击 / Shift+拖动
    if type(__MCF_SCOPE.P.ArmorOf) == "function" then
        local info = __MCF_SCOPE.P.ArmorOf(entry.item)
        if info ~= nil and info.armor ~= nil then
            local wornItem = nil
            if type(__MCF_SCOPE.P.WornSlot) == "function" then
                wornItem = __MCF_SCOPE.P.WornSlot(actor, info.armor)
            end
            local alreadyWorn = type(wornItem) == "string" and wornItem ~= ""
            if not alreadyWorn then
                return __MCF_SCOPE.EquipArmorFromSlot(actor, slot) and -1 or nil
            end
-- 已穿戴：不替换，落到下面的"放进背包"分支
        end
    end
    local hotFirst, hotLast = __MCF_SCOPE.P.HotbarRange()
    local mFirst, mLast = __MCF_SCOPE.P.MainRange()
    local target
    if slot >= hotFirst and slot <= hotLast then
        target = __MCF_SCOPE.FindSlotFor(actor, entry.item, "main")
        if target == nil then return nil end
    else
        target = __MCF_SCOPE.FindSlotFor(actor, entry.item, "hotbar")
        if target == nil then
-- 快捷栏满了退回背包主体（原版行为）
            target = __MCF_SCOPE.FindSlotFor(actor, entry.item, "main")
            if target == nil or target == slot then return nil end
        end
    end
    local dst = __MCF_SCOPE.SlotEntry(actor, target)
    local maxStack = __MCF_SCOPE.P.MaxStackOf(entry.item)
    if dst == nil then
-- 耐久 / 附魔跟格走：整格转移一起带上（不带会被 SetSlot 按惰性规则补满、词条还会没）
        __MCF_SCOPE.SetSlotAndBroadcast(actor, target, entry.item, entry.count, entry.dur, entry.ench)
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, nil, 0)
    elseif dst.item == entry.item then
        local space = maxStack - dst.count
        local move = math.min(space, entry.count)
        if move <= 0 then return nil end
        __MCF_SCOPE.SetSlotAndBroadcast(actor, target, dst.item, dst.count + move)
        if entry.count > move then
            __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, entry.count - move)
        else
            __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, nil, 0)
        end
    else
-- 异类：交换（原版 shift 点击不交换，这里保守起见也不换）
        return nil
    end
    return target
end
function __MCF_SCOPE.PaintSlot(actor, slot)
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then return false end
    __MCF_SCOPE.UI.paintDone = __MCF_SCOPE.UI.paintDone or {}
    if __MCF_SCOPE.UI.paintDone[slot] then return false end
    local entry = __MCF_SCOPE.SlotEntry(actor, slot)
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.P.MaxStackOf(entry.item) then return false end
    __MCF_SCOPE.UI.paintDone[slot] = true
    if entry == nil then
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.SetSlotAndBroadcast(actor, slot, entry.item, entry.count + 1)
    end
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.UI.cursor = nil end
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
function __MCF_SCOPE.UI.ReturnCursor()
    local cursor = __MCF_SCOPE.UI.cursor
    if cursor == nil then return end
    local actor = __MCF_SCOPE.CurrentActor()
    local id = __MCF_SCOPE.UI.playerKey or __MCF_SCOPE.UI.actorId
    if id == nil or __MCF_SCOPE.P.AddItem == nil then return end
-- 先塞回背包；塞不下的部分丢到地上（广播），不能消失
    local put = cursor.count
    if actor ~= nil then
        local slotCount = __MCF_SCOPE.P.SLOT_COUNT or 0
        local moved = 0
        local rest = cursor.count
        for i = 1, slotCount do
            if rest <= 0 then break end
            local entry = __MCF_SCOPE.SlotEntry(actor, i)
            local maxStack = __MCF_SCOPE.P.MaxStackOf(cursor.item)
            if entry == nil then
                local n = math.min(maxStack, rest)
-- 耐久 / 附魔跟摞走：放回空格带上鼠标缓存里的耐久与词条（耐久物品 maxStack=1，一次放完）
                __MCF_SCOPE.SetSlotAndBroadcast(actor, i, cursor.item, n, cursor.dur, cursor.ench)
                rest = rest - n
                moved = moved + n
            elseif entry.item == cursor.item and entry.count < maxStack then
                local n = math.min(maxStack - entry.count, rest)
                __MCF_SCOPE.SetSlotAndBroadcast(actor, i, entry.item, entry.count + n)
                rest = rest - n
                moved = moved + n
            end
        end
        put = moved
        if rest > 0 then
            __MCF_SCOPE.UI.cursor = { item = cursor.item, count = rest, dur = cursor.dur, ench = cursor.ench }  -- 只丢出放不回的剩余物品（耐久 / 附魔跟走）
            MCF_Invoke(__MCF_SCOPE.UI.DropCursor, actor, rest)
        end
    end
    if type(Log) == "function" and put < cursor.count then
        MCF_Invoke(Log, string.format(
            "[MCF.Players] inventory full on close: item=%s kept=%d/%d (rest dropped)",
            tostring(cursor.item), put, cursor.count))
    end
    __MCF_SCOPE.UI.cursor = nil
    MCF_Invoke(__MCF_SCOPE.UI.FlushDirty)
end
-- 悬停提示 / 高亮
