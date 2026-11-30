-- 80_clickdrop.lua —— 自 station.lua 拆出（原 3183-3678 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local COL_BAD_DARK = E.COL_BAD_DARK
local COL_OK_DARK = E.COL_OK_DARK
local CursorClear = E.CursorClear
local CursorExchange = E.CursorExchange
local CursorLog = E.CursorLog
local CursorPlayersCall = E.CursorPlayersCall
local CursorSet = E.CursorSet
local Exists = E.Exists
local INV_COLS = E.INV_COLS
local INV_ROWS = E.INV_ROWS
local INV_TOTAL = E.INV_TOTAL
local IsFuel = E.IsFuel
local IsSmeltable = E.IsSmeltable
local LangPick = E.LangPick
local MaxStackFor = E.MaxStackFor
local MousePos = E.MousePos
local ST = E.ST
local STLog = E.STLog
local ShopWallet = E.ShopWallet
local StT = E.StT
local StackCount = E.StackCount
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 货币是等级 Lv：本机先校验等级，通过后发 MCF_BW_Buy 由共同帧统一扣等级 / 发货。
-- ★ 购买后立刻清空容器手持：商店格是虚拟商品，不能进入"拿起来"的状态。
function ST.ShopClick(index)
    local items = ST.shopItems
    if type(items) ~= "table" then return false end
    local sku = items[math.floor(tonumber(index) or 0)]
    if type(sku) ~= "table" then return false end
-- 点击 = 购买：拿取状态在物理帧里统一清掉（跨模组调用不能放在按键回调里）
    ST.shopClearHand = true
    local pid = ST.shopPid
    if pid == nil then return false end
    local price = math.max(1, math.floor(tonumber(sku.price) or 1))
    local level = ShopWallet(pid)
    local now = math.floor(tonumber(ST.frame) or 0)
    if ST.shopClickFrame and now >= ST.shopClickFrame and now - ST.shopClickFrame < 2 then return false end
    if level < price then
        ST.status = string.format(LangPick("等级不足：需要 %d 级，当前 %d 级",
            "Not enough levels: need %d, have %d"), price, level)
        ST.statusColour = COL_BAD_DARK
        ST.statusUntil = now + 60
        STLog("shop denied-level pid=" .. tostring(pid) .. " sku=" .. tostring(sku.id)
            .. " price=" .. tostring(price) .. " have=" .. tostring(level))
        return true
    end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local payload = string.format("%d|%s", math.floor(pid), tostring(sku.id))
-- 按键回调里不做跨模组调用：排队，物理帧里交给 _MCF 的广播入口
    ST.shopBuyQueue = ST.shopBuyQueue or {}
    ST.shopBuyQueue[#ST.shopBuyQueue + 1] = payload
    if #ST.shopBuyQueue > 8 then table.remove(ST.shopBuyQueue, 1) end
    ST.shopClickFrame = now
    ST.status = LangPick("等待交易确认", "Awaiting purchase confirmation")
    ST.statusColour = COL_OK_DARK
    ST.statusUntil = now + 60
    STLog("shop buy pid=" .. tostring(pid) .. " sku=" .. tostring(sku.id))
    return true
end
-- 光标 <-> 箱子某一格
-- 空手：左键拿起整摞 / 右键拿起一半（分组）
-- 手持：左键放下（同类合并、异类交换）/ 右键放 1 个
function ST.ChestClick(index, right)
    index = math.floor(tonumber(index) or 0)
    if index < 1 then return false end
    local chest = ST.ChestState(true)
    if type(chest) ~= "table" then return false end
    chest.slots = chest.slots or {}
-- 需求 2026-11-22：set 第三参带上耐久（工具放回箱子 / 交换不回满）
    local changed = CursorExchange(right,
        function() return chest.slots[index] end,
        function(item, count, dur, ench) ST.ChestSetSlot(index, item, count, dur, ench) end,
        { maxStack = MaxStackFor })
    CursorLog("chest" .. tostring(index) .. (right and "-right" or "-left")
        .. " changed=" .. tostring(changed == true))
    if changed then ST.status = "" end
    return changed
end
-- 光标 <-> 背包某一格（同款语义：拿起 / 放下 / 分组 / 交换）
function ST.BagClick(slot, right)
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 then return false end
    if B.PlayerId() == nil then
        ST.status = StT("no_actor")
        return false
    end
-- 需求 2026-11-22：set 第三参带上耐久（工具放回背包另一格 / 交换不回满）
-- 第四参附魔同理：带词条的剑在背包格里挪位置，不能把词条扔掉
    local function setSlot(item, count, dur, ench)
        count = math.floor(tonumber(count) or 0)
        if type(item) ~= "string" or item == "" or count <= 0 then
            B.SetInventorySlot(slot, "", 0)
        else
            B.SetInventorySlot(slot, item, count, dur, nil, ench)
        end
    end
    local changed = CursorExchange(right,
        function() return B.InventorySlot(slot) end,
        setSlot,
        { maxStack = MaxStackFor })
    CursorLog("bag" .. tostring(slot) .. (right and "-right" or "-left")
        .. " changed=" .. tostring(changed == true))
    if changed then ST.status = "" end
    return changed
end
-- 光标 <-> 熔炉某一格（和箱子 ChestClick 完全同款语义）
-- 空手：左键拿起整摞 / 右键拿起一半
-- 手持：左键放下（同类合并、异类交换）/ 右键放 1 个
function ST.FurnaceClick(field, right)
    local state = ST.FurnaceState(true)
    if type(state) ~= "table" then return false end
    local function canPlace(item)
        if field == "input" then return IsSmeltable(item) end
        if field == "fuel" then return IsFuel(item) end
        return false
    end
    local changed = CursorExchange(right,
        function() return state[field] end,
        function(item, count, dur) return ST.FurnaceSetSlot(field, item, count, dur) end,
        { maxStack = MaxStackFor, canPlace = canPlace,
          pickOnly = (field == "output") })
    CursorLog("furnace-" .. tostring(field) .. (right and "-right" or "-left")
        .. " changed=" .. tostring(changed == true))
    if changed then ST.status = "" end
    return changed
end
-- Q 键：只丢鼠标悬浮的那一格
-- 优先级：光标里拖着的那摞 → 箱子格 / 熔炉格 → 背包格。
-- 整摞 or 1 个由 whole 决定（Ctrl+Q 只丢 1 个）。丢不出去就原样留着。
-- 丢弃与对应背包或容器槽位更新共用同一笔玩家事务。
local function DropToWorld(item, count, dur, ench)
    if type(item) ~= "string" or item == "" then return 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        ench = MCF_ENCH.Pack(ench)
    end
    local info = CursorPlayersCall("mcf_player_input_state", {})
    if type(info) ~= "table" or not info.alive then return 0 end
    local x, y = tonumber(info.x), tonumber(info.y)
    if not x or not y then return 0 end
    ST.dropSeq = (tonumber(ST.dropSeq) or 0) + 1
    local key = "stq:" .. ST.dropSeq
    if CursorPlayersCall("mcf_items_drop_from_player",
        { item, count, x, y, key, 0, 0, 0.5, 0.8, 0, dur, ench }) ~= true then return 0 end
    return count, key
end
local function CancelDrop(key)
    CursorPlayersCall("mcf_items_cancel_pending_drop", { key })
    return false
end
-- 输入回调只记录本机目标；跨脚本读写在功能站 Update 执行。
function ST.DropHovered(whole)
    if not ST.visible or not Exists() or ST.dropIntent then return false end
    local x, y = MousePos()
    if not ST.cursor and not x then return false end
    ST.dropIntent = { whole = whole == true, pid = ST.pid, kind = ST.kind, cell = ST.cell,
        cursor = ST.cursor, x = x, y = y }
    return true
end
function ST.FlushDropHovered()
    local request = ST.dropIntent
    ST.dropIntent = nil
    if not request or not ST.visible or not Exists() or request.pid ~= ST.pid
        or request.kind ~= ST.kind or request.cell ~= ST.cell or request.cursor ~= ST.cursor then return false end
    local whole, cursor = request.whole, ST.cursor
    if type(cursor) == "table" and StackCount(cursor) > 0 then
        local dropped, key = DropToWorld(cursor.item, whole and StackCount(cursor) or 1,
            cursor.dur, cursor.ench)
        if dropped <= 0 then return false end
        local left = StackCount(cursor) - dropped
        if CursorPlayersCall("mcf_players_station_cursor_set",
            { left > 0 and cursor.item or "", left, cursor.dur, cursor.ench }) ~= true then return CancelDrop(key) end
        ST.cursor = left > 0 and { item = cursor.item, count = left, dur = cursor.dur,
            ench = cursor.ench } or nil
        ST.status = ""
        return true
    end
    local mx, my = request.x, request.y
    -- 附魔台 / 铁砧：容器格由 87_ench 丢到方块旁边（背包格已在上面的光标段处理）
    if ST.kind == "ench" and type(ST.EnchDropAt) == "function" then
        return ST.EnchDropAt(mx, my, whole) == true
    end
    if ST.kind ~= "chest" and ST.kind ~= "furnace" then return false end
    if mx == nil then return false end
    if ST.kind == "chest" then
        local index = ST.ChestSlotAt(mx, my)
        if index ~= nil then
            local chest = ST.ChestState(false)
            local stack = type(chest) == "table" and chest.slots and chest.slots[index] or nil
            local have = StackCount(stack)
            if have <= 0 then return false end
            local n = have
            if not whole then n = 1 end
            local dropped, key = DropToWorld(stack.item, n, stack.dur, stack.ench)
            if dropped <= 0 then return false end
            if ST.ChestSetSlot(index, stack.item, have - dropped, stack.dur, stack.ench) ~= true then return CancelDrop(key) end
            ST.status = ""
            return true
        end
    else
        local field = ST.FurnaceSlotAt(mx, my)
        if field ~= nil then
            local state = ST.FurnaceState(false)
            local stack = type(state) == "table" and state[field] or nil
            local have = StackCount(stack)
            if have <= 0 then return false end
            local n = have
            if not whole then n = 1 end
            local dropped, key = DropToWorld(stack.item, n, stack.dur, stack.ench)
            if dropped <= 0 then return false end
            if ST.FurnaceSetSlot(field, stack.item, have - dropped, stack.dur) ~= true then return CancelDrop(key) end
            ST.status = ""
            return true
        end
    end
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then
        local entry = B.InventorySlot(slot)
        local have = StackCount(entry)
        if have <= 0 then return false end
        if B.PlayerId() == nil then
            ST.status = StT("no_actor")
            return false
        end
        local n = have
        if not whole then n = 1 end
        local dropped, key = DropToWorld(entry.item, n, entry.dur, entry.ench)
        if dropped <= 0 then return false end
        local left = have - dropped
        if B.SetInventorySlot(slot, left > 0 and entry.item or "", left, entry.dur, nil,
            left > 0 and entry.ench or nil) ~= true then return CancelDrop(key) end
        ST.status = ""
        return true
    end
    return false
end
-- 右键按住拖动：每经过一格取 1 个到光标（MC 同款；光标上已有别的物品就不动）
-- 右键按住拖动：每经过一格取 1 个到光标（MC 同款；光标上已有别的物品就不动）
-- 需求 2026-11-22：从格子取 1 个工具（maxStack=1 的整拿）时把耐久挂到光标
local function DripPickup(get, set)
    local slot = get()
    local have = StackCount(slot)
    if have <= 0 then return false end
    local cursor = ST.cursor
    local holding = 0
    if type(cursor) == "table" then
        if cursor.item ~= slot.item then return false end  -- 拖动不换物品
        holding = math.floor(tonumber(cursor.count) or 0)
    end
    if holding >= MaxStackFor(slot.item) then return false end
-- 拖动取 1 个也要把耐久 / 词条挂到光标，否则附魔剑拖一下就洗白
    set(slot.item, have - 1, slot.dur, slot.ench)
    CursorSet(slot.item, holding + 1, slot.dur, slot.ench)
    return true
end
function ST.ChestDripPickup(index)
    index = math.floor(tonumber(index) or 0)
    if index < 1 then return false end
    local chest = ST.ChestState(true)
    if type(chest) ~= "table" then return false end
    chest.slots = chest.slots or {}
    local changed = DripPickup(function() return chest.slots[index] end,
        function(item, count, dur, ench) ST.ChestSetSlot(index, item, count, dur, ench) end)
    CursorLog("chest" .. tostring(index) .. "-drip changed=" .. tostring(changed == true))
    return changed
end
function ST.FurnaceDripPickup(field)
    local state = ST.FurnaceState(false)
    if type(state) ~= "table" then return false end
-- 和箱子一样：产物格也能右键拖着一个个拿（FurnaceSetSlot 允许产物格减量）
    if field ~= "input" and field ~= "fuel" and field ~= "output" then return false end
    local changed = DripPickup(function() return state[field] end,
        function(item, count, dur) ST.FurnaceSetSlot(field, item, count, dur) end)
    CursorLog("furnace-" .. tostring(field) .. "-drip changed=" .. tostring(changed == true))
    return changed
end
function ST.BagDripPickup(slot)
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 then return false end
    if B.PlayerId() == nil then return false end
    local changed = DripPickup(function() return B.InventorySlot(slot) end,
        function(item, count, dur, ench)
            if type(item) ~= "string" or item == "" or (tonumber(count) or 0) <= 0 then
                B.SetInventorySlot(slot, "", 0)
            else
                B.SetInventorySlot(slot, item, math.floor(tonumber(count) or 0), dur, nil, ench)
            end
        end)
    CursorLog("bag" .. tostring(slot) .. "-drip changed=" .. tostring(changed == true))
    return changed
end
-- 鼠标事件（由 _MCF_functions/script.lua 的 OnKey 转进来）
-- 只在熔炉界面开着时生效：点格子就拿放，点面板外不处理。
-- 快捷操作（补齐，和背包面板对齐）
-- 数字键 1..9：把鼠标指着的那件物品送去快捷栏第 n 格
-- 覆盖范围（和背包面板对齐）：
-- · 背包格（箱子 / 熔炉 / 商店面板下方的 27+9 格都算）→ 整组搬去 / 合并 / 对调；
-- · 箱子格 → 和 MC 一样整组对调到快捷栏第 n 格（同种先合并）。
function ST.QuickToHotbar(n)
    n = math.floor(tonumber(n) or 0)
    if n < 1 or n > 9 then return false end
    -- [Codex 2026-11-20] Match inventory number keys when carrying a stack.
    if type(ST.cursor) == "table" then
        local target = INV_TOTAL - 9 + n
        local dst = B.InventorySlot(target)
        local oldItem, oldCount = dst and dst.item, dst and dst.count
-- 需求 2026-11-22：光标上的工具放去快捷栏带耐久；换下来的旧物品挂回光标也带耐久
-- 2026-11-30：词条同样要跟着走（第六参）
        if B.SetInventorySlot(target, ST.cursor.item, ST.cursor.count, ST.cursor.dur, nil,
            ST.cursor.ench) == false then return false end
        if oldItem then CursorSet(oldItem, oldCount, dst and dst.dur, dst and dst.ench) else CursorClear() end
        ST.Refresh()
        return true
    end
    local mx, my = MousePos()
    if mx == nil then return false end
-- 箱子格：整组对调 / 合并到快捷栏第 n 格
    if ST.kind == "chest" then
        local index = ST.ChestSlotAt(mx, my)
        if index ~= nil then
            return ST.ChestSwapToHotbar(index, n)
        end
    end
    local slot = ST.InvSlotAt(mx, my)
    if slot == nil then return false end
-- 快捷栏是背包最后 9 格
    local total = INV_TOTAL
    local target = total - 9 + n
    if target == slot then return true end
    local src = B.InventorySlot(slot)  -- { item=, count=, dur=? } 或 nil
    local dst = B.InventorySlot(target)
    -- [Codex 2026-11-20] Inventory number keys swap, never merge equal stacks.
    if src == nil and dst == nil then return false end
    local srcItem, srcCount = src and src.item or "", src and src.count or 0
    local dstItem, dstCount = dst and dst.item or "", dst and dst.count or 0
-- 需求 2026-11-22：对调双方各自带原耐久（工具交换不回满）；2026-11-30 补词条
    if B.SetInventorySlot(target, srcItem, srcCount, src and src.dur, nil,
        src and src.ench) == false then return false end
    if B.SetInventorySlot(slot, dstItem, dstCount, dst and dst.dur, nil,
        dst and dst.ench) == false then return false end
    return true
end
-- 数字键入口（由 _MCF_players 的 OnKey 转发进来）
-- Shift 是否按着（由根脚本 OnKey 维护）
function ST.shiftHeld()
    if ST.shiftDown == true then return true end
-- _MCF_players 可能先收到 Shift 并把它当成"人物操控键"吞掉，
-- 导致本模组的 shiftDown 收不到；向玩家模组查实时状态兜底。
    if type(CallScript) ~= "function" then return false end
    local ok, held = MCF_Invoke(CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_shift_down", {})
    return ok and held == true
end
-- 箱子格 -> 快捷栏第 n 格：和背包的 QuickToHotbar 同一套语义
-- （同种先合并，异类 / 空格整组对调；合并放不下的零头留在箱子格里）。
-- 格子写入都走 ChestSetSlot / SetInventorySlot，广播和同步跟点击路径一致。
function ST.ChestSwapToHotbar(index, n)
    index = math.floor(tonumber(index) or 0)
    n = math.floor(tonumber(n) or 0)
    if index < 1 or n < 1 or n > 9 then return false end
    if B.PlayerId() == nil then
        ST.status = StT("no_actor")
        return false
    end
    local chest = ST.ChestState(true)
    if type(chest) ~= "table" then return false end
    chest.slots = chest.slots or {}
    local src = chest.slots[index]
    local target = INV_TOTAL - 9 + n
    local dst = B.InventorySlot(target)
    -- [Codex 2026-11-20] Chest and hotbar stacks also swap when their items match.
    if src == nil and dst == nil then return false end
    local srcItem, srcCount = src and src.item or "", StackCount(src)
    local dstItem, dstCount = dst and dst.item or "", StackCount(dst)
-- 需求 2026-11-22：对调双方各自带原耐久（工具箱子 ↔ 快捷栏交换不回满）
-- 2026-11-30：词条一起搬（箱子里的附魔剑换到快捷栏不掉词条）
    if B.SetInventorySlot(target, srcItem, srcCount, src and src.dur, nil,
        src and src.ench) == false then return false end
    if ST.ChestSetSlot(index, dstItem, dstCount, dst and dst.dur,
        dst and dst.ench) == false then return false end
    return true
end
-- 背包 <-> 快捷栏 整组快速转移（Shift+点击；商店面板的背包区用）。
-- 和背包面板的 QuickMove 同语义：主栏 <-> 快捷栏，先补同种未满的格子，再占空格。
-- 返回是否搬动了东西。
function ST.BagQuickMove(slot, right)
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 or slot > INV_TOTAL then return false end
    if B.PlayerId() == nil then
        ST.status = StT("no_actor")
        return false
    end
    local src = B.InventorySlot(slot)
    if type(src) ~= "table" or type(src.item) ~= "string" or StackCount(src) <= 0 then
        return false
    end
    local mainCount = INV_COLS * INV_ROWS
    local first, last
    if slot <= mainCount then
        first, last = mainCount + 1, INV_TOTAL   -- 主栏 -> 快捷栏
    else
        first, last = 1, mainCount               -- 快捷栏 -> 主栏
    end
    local maxStack = B.MaxStackOf(src.item)
    local left = StackCount(src)
    if right == true then left = math.max(1, math.ceil(left / 2)) end  -- 右键只搬一半
-- 1) 补同种未满
    for t = first, last do
        if left <= 0 then break end
        local e = B.InventorySlot(t)
        if type(e) == "table" and e.item == src.item and e.count < maxStack then
            local move = math.min(maxStack - e.count, left)
            B.SetInventorySlot(t, e.item, e.count + move)
            left = left - move
        end
    end
-- 2) 占空格（只搬一半时不找空格，零头留在原格，避免"半摞"散得到处都是）
    if left > 0 and right ~= true then
        for t = first, last do
            if left <= 0 then break end
            if B.InventorySlot(t) == nil then
                local put = math.min(maxStack, left)
-- 需求 2026-11-23：占空格带上原耐久（工具在主栏 ↔ 快捷栏快速转移不回满）
                B.SetInventorySlot(t, src.item, put, src.dur, nil, src.ench)
                left = left - put
            end
        end
    end
    local moved = StackCount(src) - left
    if moved <= 0 then return false end
    local remain = StackCount(src) - moved
-- 残量回写同样带原耐久
    if remain > 0 then
        B.SetInventorySlot(slot, src.item, remain, src.dur)
    else
        B.SetInventorySlot(slot, "", 0)
    end
    return true
end
function ST.OnDigitKey(n)
    if not ST.visible or not Exists() then return false end
-- 商店也算：商店面板下方的玩家物品栏同样支持"数字键送去快捷栏"
    if ST.kind == "ench" then
        if type(ST.EnchQuickToHotbar) ~= "function" then return false end
        local okEnch = ST.EnchQuickToHotbar(n)
        if okEnch then ST.Refresh() end
        return okEnch
    end
    if ST.kind ~= "furnace" and ST.kind ~= "chest" and ST.kind ~= "shop" then return false end
    local ok = ST.QuickToHotbar(n)
    if ok then ST.Refresh() end
    return ok
end
-- [Codex 2026-11-20] Double-click collects matching stacks into the held stack.
function ST.CollectCursorMatching()
    local cursor = ST.cursor
    if type(cursor) ~= "table" or type(cursor.item) ~= "string" then return false end
    local item, count = cursor.item, StackCount(cursor)
    local maxStack = MaxStackFor(item)
    if maxStack <= 1 or count >= maxStack then return false end
    local changed = false
    local function collect(entry, setter)
        if count >= maxStack or type(entry) ~= "table" or entry.item ~= item then return end
        local have = StackCount(entry)
        local take = math.min(have, maxStack - count)
        if take > 0 and setter(item, have - take) ~= false then
            count = count + take
            CursorSet(item, count)
            changed = true
        end
    end
    for i = 1, INV_TOTAL do
        local slot = i
        collect(B.InventorySlot(slot), function(name, n) return B.SetInventorySlot(slot, n > 0 and name or "", n) end)
    end
    if ST.kind == "chest" then
        local chest = ST.ChestState(true)
        if type(chest) == "table" and type(chest.slots) == "table" then
            for i = 1, (tonumber(E.CHEST_SLOTS) or 0) do
                local slot = i
                collect(chest.slots[slot], function(name, n) return ST.ChestSetSlot(slot, name, n) end)
            end
        end
    elseif ST.kind == "furnace" then
        local state = ST.FurnaceState(true)
        if type(state) == "table" then
            for _, field in ipairs({ "input", "fuel", "output" }) do
                local key = field
                collect(state[key], function(name, n) return ST.FurnaceSetSlot(key, name, n) end)
            end
        end
    end
    return changed
end
-- [Codex 2026-11-20] Use the existing capacity-checked transfer for each matching bag stack.
function ST.StoreMatchingBag(item)
    if ST.kind ~= "chest" or type(item) ~= "string" or item == "" then return 0 end
    local moved = 0
    for slot = 1, INV_TOTAL do
        for _ = 1, 64 do
            local entry = B.InventorySlot(slot)
            if type(entry) ~= "table" or entry.item ~= item or StackCount(entry) <= 0 then break end
            local before = StackCount(entry)
            local n = tonumber(ST.StoreChest(slot, false)) or 0
            if n <= 0 then return moved end
            moved = moved + n
            local after = B.InventorySlot(slot)
            if type(after) == "table" and after.item == item and StackCount(after) >= before then break end
        end
    end
    return moved
end
-- 箱子界面的"右键拖动平均分配"
-- 和背包 / 工作台同一套语义：手里拿着一摞，按住右键扫过箱子格 / 背包格，
-- **每划过一格就立刻重新平分并刷新界面**；松手时再结算一次，零头留在鼠标上。
-- 一格都没扫到 = 一次普通右键（拿一半 / 放 1 个），单手点击手感不变。
-- 熔炉维持原来的"每格放 1 个"：炉子格子少、容量规则也多，平分意义不大。
ST.splitSession = nil  -- 平分会话：{ item, total, slots = {{key, base, get, set}}, visited, remaining, start }
-- [Codex 2026-11-20] Resolve only real writable slots; shop offers are not slots.
local function SplitTargetByKey(key)
    local chestIndex = type(key) == "string" and tonumber(key:match("^chest(%d+)$")) or nil
    if chestIndex ~= nil then
        local chest = ST.ChestState(true)
        if type(chest) ~= "table" then return nil end
        chest.slots = chest.slots or {}
        local index = chestIndex
        return {
            key = "chest" .. tostring(index),
            get = function() return chest.slots[index] end,
            set = function(item, count) return ST.ChestSetSlot(index, item, count) end,
        }
    end
    local field = type(key) == "string" and key:match("^furnace:(.+)$") or nil
    if field == "input" or field == "fuel" then
        local state = ST.FurnaceState(true)
        if type(state) ~= "table" then return nil end
        return {
            key = key,
            get = function() return state[field] end,
            set = function(item, count) return ST.FurnaceSetSlot(field, item, count) end,
            accept = function(item)
                return (field == "input" and IsSmeltable(item)) or (field == "fuel" and IsFuel(item))
            end,
        }
    end
    local enchBody = type(key) == "string" and key:match("^ench:(.+)$") or nil
    if enchBody ~= nil then
        return {
            key = key,
            get = function() return ST.EnchSlotGet(key) end,
            set = function(item, count, dur)
                return ST.EnchSlotSet(key, item, count, dur)
            end,
            accept = function(item) return ST.EnchSlotAccepts(key, item) end,
        }
    end
    local slot = type(key) == "string" and tonumber(key:match("^bag(%d+)$")) or nil
    if slot == nil then return nil end
    return {
        key = "bag" .. tostring(slot),
        get = function() return B.InventorySlot(slot) end,
        set = function(item, count)
            if type(item) ~= "string" or item == "" or (tonumber(count) or 0) <= 0 then
                return B.SetInventorySlot(slot, "", 0)
            end
            return B.SetInventorySlot(slot, item, math.floor(tonumber(count) or 0))
        end,
    }
end
local function SplitTargetAt(mx, my)
    if ST.kind == "ench" and type(ST.EnchSlotAt) == "function" then
        local ek = ST.EnchSlotAt(mx, my)
        if ek ~= nil then return SplitTargetByKey(ek) end
    end
    if ST.kind == "chest" then
        local i = ST.ChestSlotAt(mx, my)
        if i ~= nil then return SplitTargetByKey("chest" .. tostring(i)) end
    elseif ST.kind == "furnace" then
        local field = ST.FurnaceSlotAt(mx, my)
        if field ~= nil then return SplitTargetByKey("furnace:" .. tostring(field)) end
    end
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then return SplitTargetByKey("bag" .. tostring(slot)) end
end
E.SplitTargetAt = SplitTargetAt
-- 重新平分并写回（每格先 floor(total/n)，余数从第一格起补 1，受堆叠上限限制）
local function SplitRebalance()
    local st = ST.splitSession
    if type(st) ~= "table" then return 0 end
    local n = #st.slots
    local total = math.floor(tonumber(st.total) or 0)
    if n < 1 or total <= 0 then return 0 end
    local maxStack = MaxStackFor(st.item)
    local share = math.floor(total / n)
    local left = total
    local i, slot
    for i = 1, n do
        slot = st.slots[i]
        local room = maxStack - slot.base
        if room < 0 then room = 0 end
        local take = share
        if take > room then take = room end
        if take > left then take = left end
        slot.alloc = take
        left = left - take
    end
    -- [Codex 2026-11-20] Keep the remainder on the cursor.
    local written = 0
    local remain = math.max(0, math.floor(tonumber(st.remaining) or 0))
    -- [Codex 2026-11-20] Reclaim successful decreases before spending cursor items.
    for pass = 1, 2 do
        for i = 1, n do
            slot = st.slots[i]
            local want = slot.base + slot.alloc
            local entry = slot.get()
            local compatible = entry == nil or (type(entry) == "table" and entry.item == st.item)
            local have = compatible and type(entry) == "table" and math.floor(tonumber(entry.count) or 0) or 0
            if compatible and pass == 1 and have > want then
                if slot.set(st.item, want) ~= false then
                    remain = remain + have - want; written = written + 1
                end
            elseif compatible and pass == 2 and have < want and remain > 0 then
                local add = math.min(want - have, remain)
                if slot.set(st.item, have + add) ~= false then
                    remain = remain - add; written = written + 1
                end
            end
        end
    end
    st.remaining = remain
    if remain > 0 then CursorSet(st.item, remain) else CursorClear() end
    if written > 0 then ST.Refresh() end
    return written
end
local function SplitBegin(startKey, keepStart)
    ST.splitSession = nil
    local cursor = ST.cursor
    if type(cursor) ~= "table" then return false end
    if type(cursor.item) ~= "string" or cursor.item == "" then return false end
    local count = math.floor(tonumber(cursor.count) or 0)
    if count < 2 then return false end
    local st = {
        item = cursor.item,
        total = count,
        slots = {},
        visited = {},
        remaining = count,
    }
    if startKey ~= nil then
        if keepStart == true then st.start = startKey else st.visited[startKey] = true end
    end
    ST.splitSession = st
    return true
end
local function SplitHover(mx, my)
    local st = ST.splitSession
    if type(st) ~= "table" then return false end
    if mx == nil or my == nil then return false end
    local target = SplitTargetAt(mx, my)
    if target == nil then return false end
-- 还停在"按下那一格"：这一格不算划过（否则原地按住右键就变成把整摞倒进去）
    if st.start ~= nil and target.key == st.start then return false end
    local changed = false
    local function Record(t)
        if t == nil or st.visited[t.key] then return false end
        if #st.slots >= st.total then return false end -- [Codex 2026-11-20]
        if type(t.accept) == "function" and not t.accept(st.item) then
            st.visited[t.key] = true
            return false
        end
        local entry = t.get()
        local base = 0
        if type(entry) == "table" then base = math.floor(tonumber(entry.count) or 0) end
        local maxStack = MaxStackFor(st.item)
        if type(entry) == "table" and entry.item ~= st.item then
            st.visited[t.key] = true
            return false
        end
        if base >= maxStack then
            st.visited[t.key] = true
            return false
        end
        st.visited[t.key] = true
        st.slots[#st.slots + 1] = { key = t.key, base = base, get = t.get, set = t.set }
        return true
    end
    if st.start ~= nil then
        local startKey = st.start
        st.start = nil
-- 起点格按当前鼠标位置反查（箱子格 / 背包格都能命中）
        changed = Record(SplitTargetByKey(startKey)) or changed
    end
    changed = Record(target) or changed
    if not changed then return false end
    SplitRebalance()
    return true
end
local function SplitRelease(mx, my)
    if type(ST.splitSession) ~= "table" then return 0 end
    if mx ~= nil and my ~= nil then SplitHover(mx, my) end
    local written = SplitRebalance()
    -- [Codex 2026-11-20] A completed drag must not fall back to a click.
    if #ST.splitSession.slots > 0 and written < 1 then written = 1 end
    ST.splitSession = nil
    return written
end
-- 导出本文件定义（后续文件经 E 解包）
E.SplitBegin = SplitBegin
E.SplitHover = SplitHover
E.SplitRelease = SplitRelease
