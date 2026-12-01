-- 30_inventory.lua —— 自 station.lua 拆出（原 1228-1516 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local ANCHOR_BR = E.ANCHOR_BR
local ANCHOR_TL = E.ANCHOR_TL
local B = E.B
local CHEST_COLS = E.CHEST_COLS
local CHEST_ORIGIN = E.CHEST_ORIGIN
local CHEST_SLOTS = E.CHEST_SLOTS
local DeleteOne = E.DeleteOne
local EMPTY_SPRITE = E.EMPTY_SPRITE
local Exists = E.Exists
local FURNACE_SLOTS = E.FURNACE_SLOTS
local HOTBAR_ORIGIN = E.HOTBAR_ORIGIN
local INV_COLS = E.INV_COLS
local INV_ORIGIN = E.INV_ORIGIN
local INV_ROWS = E.INV_ROWS
local KeyOf = E.KeyOf
local ResetSetterCache = E.ResetSetterCache
local SLOT_STEP = E.SLOT_STEP
local ST = E.ST
local SetSize = E.SetSize
local SetSprite = E.SetSprite
local SetText = E.SetText
local StackCount = E.StackCount
-- 以下为原 station.lua 原文（未改动，除标注处）
-- · 把每格的图标/数量画出来；
-- · 点击时问玩家模块"这一格现在是什么"，再决定拿去熔炉还是放回背包。
local INV_ICON = "MCFF_INV_SLOT_"
local INV_COUNT = "MCFF_INV_CNT_"
local INV_TOTAL = INV_COLS * (INV_ROWS + 1)
function ST.SetBar(name, fullW, fullH, frac)
    if not Exists() then return end
    if frac == nil or frac ~= frac then frac = 0 end
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    local w = math.floor(fullW * frac + 0.5)
    if w <= 0 then
        SetSize("", name, 0, 0)
        return
    end
    SetSize("", name, w, fullH)
end
-- 物品栏槽号 -> 屏幕矩形（槽号沿用玩家模块的 1..36）
local function InvSlotRect(slot)
    local px, py
    if slot >= 1 and slot <= INV_COLS * INV_ROWS then
        local idx = slot - 1
        px = INV_ORIGIN.x + (idx % INV_COLS) * SLOT_STEP
        py = INV_ORIGIN.y + math.floor(idx / INV_COLS) * SLOT_STEP
    else
        local idx = slot - INV_COLS * INV_ROWS - 1
        px = HOTBAR_ORIGIN.x + idx * SLOT_STEP
        py = HOTBAR_ORIGIN.y
    end
    return E.X + px * E.Unit, E.Y + py * E.Unit, E.ICON, E.ICON
end
ST.InvSlotRect = InvSlotRect
-- 鼠标落在哪个物品栏槽（1..36）
function ST.InvSlotAt(mx, my)
    for slot = 1, INV_TOTAL do
        local x, y, w, h = InvSlotRect(slot)
        local pad = (SLOT_STEP * E.Unit - E.ICON) / 2
        x, y, w, h = x - pad, y - pad, SLOT_STEP * E.Unit, SLOT_STEP * E.Unit
        if mx >= x and mx < x + w and my >= y and my < y + h then return slot end
    end
    return nil
end
-- 鼠标落在熔炉哪个格子上（"input"/"fuel"/"output"）
function ST.FurnaceSlotAt(mx, my)
    local names = { "input", "fuel", "output" }
    for i = 1, #names do
        local name = names[i]
        local pos = FURNACE_SLOTS[name]
        local ix, iy = E.X + pos.x * E.Unit, E.Y + pos.y * E.Unit
        if name == "output" then
            ix = ix + 4 * E.Unit
            iy = iy + 4 * E.Unit
        end
        if mx >= ix and mx < ix + E.ICON and my >= iy and my < iy + E.ICON then
            return name
        end
    end
    return nil
end
function ST.ChestState(create)
-- 末影箱：内容按玩家分桶，交给 container_sync 的 E 通道（不看格子坐标）
    if ST.ender == true and type(ST.EnderState) == "function" then
        return ST.EnderState(create)
    end
    if ST.cell == nil or type(data) ~= "table" then return nil end
    data.mcfChests = data.mcfChests or {}
    local key = KeyOf(ST.cell.col, ST.cell.row)
    local chest = data.mcfChests[key]
    if type(chest) ~= "table" then
        if create ~= true then return nil end
        chest = { col = ST.cell.col, row = ST.cell.row, slots = {} }
        data.mcfChests[key] = chest
    end
    chest.slots = chest.slots or {}
    return chest
end
local function ChestRect(index)
    local idx = math.floor(tonumber(index) or 0) - 1
    if idx < 0 or idx >= CHEST_SLOTS then return nil end
    local col = idx % CHEST_COLS
    local row = math.floor(idx / CHEST_COLS)
    local px = CHEST_ORIGIN.x + col * SLOT_STEP
    local py = CHEST_ORIGIN.y + row * SLOT_STEP
    return E.X + px * E.Unit, E.Y + py * E.Unit, E.ICON, E.ICON
end
ST.ChestSlotRect = ChestRect
function ST.ChestSlotAt(mx, my)
    for index = 1, CHEST_SLOTS do
        local x, y, w, h = ChestRect(index)
        if x ~= nil then
            local pad = (SLOT_STEP * E.Unit - w) / 2
            x, y, w, h = x - pad, y - pad, SLOT_STEP * E.Unit, SLOT_STEP * E.Unit
        end
        if x ~= nil and mx >= x and mx < x + w and my >= y and my < y + h then
            return index
        end
    end
    return nil
end
-- 广播一格（col/row 显式传，拆箱子时界面可能已经关了）
-- 载荷：col|row|index|item|count|dur|ench
-- 后两段是 2026-11-30 加的：附魔剑放进箱子再拿出来，词条不能没（dur 之前也没发，
-- 别的机器上看到的箱子工具全是满耐久）。收到旧格式（5 段）时按无耐久 / 无词条处理。
local function ChestEnchPack(ench)
    if ench == nil then return "" end
    if type(ench) == "string" then return ench end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
        return MCF_ENCH.Pack(ench) or ""
    end
    return ""
end
local function ChestEnchUnpack(text)
    if type(text) ~= "string" or text == "" then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function" then
        return MCF_ENCH.Unpack(text)
    end
    return nil
end
function ST.BroadcastChestSlot(col, row, index)
    if type(SendScriptEvent) ~= "function" then return end
    col, row, index = tonumber(col), tonumber(row), tonumber(index)
    if col == nil or row == nil or index == nil then return end
    local item, count, dur, ench = "", 0, 0, ""
    if type(data) == "table" and type(data.mcfChests) == "table" then
        local chest = data.mcfChests[KeyOf(col, row)]
        local stack = type(chest) == "table" and type(chest.slots) == "table"
            and chest.slots[index] or nil
        if type(stack) == "table" and type(stack.item) == "string"
            and StackCount(stack) > 0 then
            item, count = stack.item, StackCount(stack)
            dur = math.floor(tonumber(stack.dur) or 0)
            ench = ChestEnchPack(stack.ench)
        end
    end
    local payload = table.concat({ tostring(col), tostring(row),
        tostring(index), item, tostring(count), tostring(dur), tostring(ench) }, "|")
    MCF_Invoke(SendScriptEvent, "MCF_ChestSet", string.format("%q", payload),
        MCF_Target("_mcf_functions"), true)
end
-- 写一格并广播；item 为空 / count<=0 = 清空
-- dur（可选）：写带耐久的物品时把当前耐久一起带上（需求 2026-11-22：工具进箱子
-- 不回满）。没带 dur 且原格还是同一件物品时保留旧耐久（残量回写）。
-- ench（可选）：附魔（数字等级表或包串）；同一件物品回写时没带就沿用旧词条。
function ST.ChestSetSlot(index, item, count, dur, ench)
    local chest = ST.ChestState(true)
    if chest == nil then return false end
    index = math.floor(tonumber(index) or 0)
    if index < 1 or index > CHEST_SLOTS then return false end
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        chest.slots[index] = nil
    else
        local prev = chest.slots[index]
        local same = type(prev) == "table" and prev.item == item
        if dur == nil and same
            and count < (tonumber(prev.count) or 0)
            and tonumber(prev.dur) ~= nil then
-- 只在"数量变少"的残量回写时沿用旧耐久；整格换入（同数量 / 空→满）按满耐久，
-- 否则新工具换进同物品旧格会继承旧伤
            dur = math.floor(tonumber(prev.dur))
        end
-- 词条同理：同一件物品的回写没带词条就沿用旧的（残量回写 / 面板刷新不会把附魔洗掉）
        if ench == nil and same then ench = prev.ench end
        chest.slots[index] = { item = item, count = count, dur = tonumber(dur), ench = ench }
    end
    ST.BroadcastChestSlot(chest.col, chest.row, index)
    return true
end
-- 接收端：幂等覆盖一格
function ST.ApplyChestSlot(params)
    if type(params) ~= "string" then return end
-- 按 "|" 切段（不能用固定段数的模式：2026-11-30 起是 7 段，老格式 5 段也要认）
    local parts = {}
    for part in string.gmatch(params, "([^|]*)") do
        parts[#parts + 1] = part
        if #parts >= 7 then break end
    end
    local col, row, index = tonumber(parts[1]), tonumber(parts[2]), tonumber(parts[3])
    local item, countS = parts[4], parts[5]
    if col == nil or row == nil or index == nil or type(data) ~= "table" then return end
    col = math.floor(col)
    row = math.floor(row)
    index = math.floor(index)
    if index < 1 or index > CHEST_SLOTS then return end
    data.mcfChests = data.mcfChests or {}
    local key = KeyOf(col, row)
    local chest = data.mcfChests[key]
    if type(chest) ~= "table" then
        chest = { col = col, row = row, slots = {} }
        data.mcfChests[key] = chest
    end
    chest.slots = chest.slots or {}
    local count = math.floor(tonumber(countS) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        chest.slots[index] = nil
    else
        local dur = tonumber(parts[6])
        chest.slots[index] = { item = item, count = count,
            dur = (dur ~= nil and dur > 0) and math.floor(dur) or nil,
            ench = ChestEnchUnpack(parts[7]) }
    end
    if ST.cell ~= nil and ST.cell.col == col and ST.cell.row == row
        and ST.kind == "chest" and type(ST.Refresh) == "function" then
        MCF_Invoke(ST.Refresh)
    end
end
-- 背包还能装多少个 item（空格按最大堆叠算）
local function InventoryRoomFor(item)
    local maxStack = B.MaxStackOf(item)
    if maxStack == nil or maxStack <= 0 then maxStack = 64 end
    local room = 0
    for slot = 1, INV_TOTAL do
        local entry = B.InventorySlot(slot)
        if entry == nil then
            room = room + maxStack
        elseif entry.item == item and entry.count < maxStack then
            room = room + (maxStack - entry.count)
        end
    end
    return room
end
-- 箱子 -> 背包：点箱子格（右键只拿一半；左键整摞）
function ST.ClickChestSlot(index, right)
    return ST.TakeChestSlot(index, right)
end
-- 背包 -> 箱子：先找同种未满的格子，再找空格；一次只搬一格能装下的量
function ST.ClickInventorySlotToChest(slot, right)
    return ST.StoreChest(slot, right)
end
-- 方块被拆：把箱子里的东西全部丢到世界上，并清空数据
function ST.OnChestBroken(col, row, seed)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil or type(data) ~= "table" then return 0 end
    col, row = math.floor(col), math.floor(row)
    data.mcfChests = data.mcfChests or {}
    local key = KeyOf(col, row)
    local chest = data.mcfChests[key]
    if type(chest) ~= "table" then return 0 end
    chest.slots = chest.slots or {}
    local wx, wy = B.WorldFromCell(col, row)
    local dropSequence = nil
    if type(seed) == "string" and seed ~= "" then
        dropSequence = "act_" .. seed
    else
        data.mcfContainerDropSequence = (data.mcfContainerDropSequence or 0) + 1
        dropSequence = tostring(data.mcfContainerDropSequence)
    end
    local dropped = 0
    for index = 1, CHEST_SLOTS do
        local stack = chest.slots and chest.slots[index] or nil
        local count = StackCount(stack)
        if count > 0 and wx ~= nil and wy ~= nil then
            local ok = B.DropItem(stack.item, count, wx, wy,
                "chest_" .. tostring(col) .. "_" .. tostring(row) .. "_" .. tostring(dropSequence) .. "_" .. tostring(index),
                stack.dur, stack.ench)
            if ok then dropped = dropped + count end
        end
        chest.slots[index] = nil
        ST.BroadcastChestSlot(col, row, index)
    end
    data.mcfChests[key] = nil
    if type(data.mcfChestSeeds) == "table" then data.mcfChestSeeds[key] = nil end
    if ST.kind == "chest" and ST.cell ~= nil
        and ST.cell.col == col and ST.cell.row == row then
        ST.Close()
    end
    return dropped
end
-- 清箱并返回有序内容，坐标换算与掉落由主包执行。
function ST.TakeChestContents(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil or type(data) ~= "table" then return nil end
    col, row = math.floor(col), math.floor(row)
    data.mcfChests = data.mcfChests or {}
    local key = KeyOf(col, row)
    local chest = data.mcfChests[key]
    if type(chest) ~= "table" then return nil end
    chest.slots = chest.slots or {}
    local parts = {}
    for index = 1, CHEST_SLOTS do
        local stack = chest.slots[index]
        local count = StackCount(stack)
        if count > 0 and type(stack.item) == "string" and stack.item ~= "" then
-- 需求 2026-12-01：取件文本带第 5 段词条包串（挖 / 炸掉箱子时，里面的附魔件不能变干净件）。
-- 段位口径：槽位:物品:数量:耐久[:词条]；词条为空就不写尾段，老解析器仍能认。
            local line = table.concat({ index, stack.item, count,
                math.floor(tonumber(stack.dur) or 0) }, ":")
            local pack = ChestEnchPack(stack.ench)
            if pack ~= "" then line = line .. ":" .. pack end
            parts[#parts + 1] = line
        end
        chest.slots[index] = nil
        ST.BroadcastChestSlot(col, row, index)
    end
    data.mcfChests[key] = nil
    if type(data.mcfChestSeeds) == "table" then data.mcfChestSeeds[key] = nil end
    if ST.kind == "chest" and ST.cell ~= nil
        and ST.cell.col == col and ST.cell.row == row then
        ST.Close()
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "|")
end
function ST.BuildInventory()
-- 整片物品栏控件重建：值缓存作废
    ResetSetterCache()
-- 控件是全新的（空白），下一次刷新必须真画一遍，不能走"保留上一帧"的捷径
    ST.invShown = nil
    for slot = 1, INV_TOTAL do
        local x, y, w, h = InvSlotRect(slot)
        local icon = INV_ICON .. tostring(slot)
        MCF_Invoke(AddSpriteControl, "", icon, EMPTY_SPRITE, ANCHOR_TL,
            { x = w, y = h, z = 2 }, { x = x, y = y, z = 2 }, false)
        MCF_Invoke(AddTextControl, icon, INV_COUNT .. tostring(slot), "",
            ANCHOR_BR, { x = w - 3, y = h - 3, z = 3 }, false, "Normal")
-- 耐久条：面板下方背包格里的工具 / 护具显示耐久（需求 2026-11-23）
        if type(ST.DurBarBuild) == "function" then
            ST.DurBarBuild(icon, "inv" .. tostring(slot), w, h)
        end
    end
end
function ST.DestroyInventory()
    for slot = 1, INV_TOTAL do
        local icon = INV_ICON .. tostring(slot)
        if type(ST.DurBarDelete) == "function" then
            ST.DurBarDelete(icon, "inv" .. tostring(slot))
        end
        DeleteOne(icon, INV_COUNT .. tostring(slot))
        DeleteOne("", icon)
    end
end
-- 从玩家模块读一格：{ item=, count= } 或 nil
local function InvEntry(slot)
    if type(B.InventorySlot) == "function" then
        local ok, e = MCF_Invoke(B.InventorySlot, slot)
        if ok and type(e) == "table" then return e end
    end
    return nil
end
function ST.RefreshInventory()
-- ★ 一次跨模组调用拿整片背包（原来逐格问 36 次）。逐格读有个致命副作用：
-- "格空"和"这一帧没读到"都返回 nil —— 购买结算那几帧玩家模块拿不到人时，
-- 36 格会在同一帧一起变空、15 帧后再恢复，看上去就是背包闪一下。
-- 现在：读不到（nil）就整片不动，保留上一帧画面；拿到表（哪怕是空表）才重画。
    local map = nil
    if type(B.InventorySlotMap) == "function" then
        local ok, value = MCF_Invoke(B.InventorySlotMap)
        if ok and type(value) == "table" then map = value end
    end
    if map == nil then
        if ST.invShown == true then return end  -- 还没成功画过一次，才退回逐格读
        for slot = 1, INV_TOTAL do
            local entry = InvEntry(slot)
            local sprite = EMPTY_SPRITE
            local text = ""
            if entry ~= nil then
                sprite = B.ItemIcon(entry.item)
                if entry.count > 1 then text = tostring(entry.count) end
            end
            local icon = INV_ICON .. tostring(slot)
            SetSprite("", icon, sprite)
            SetText(icon, INV_COUNT .. tostring(slot), text)
            if type(ST.DurBarUpdate) == "function" then
                ST.DurBarUpdate(icon, "inv" .. tostring(slot), ST.BarFracOf(entry), E.ICON, E.ICON)
            end
-- 带词条的物品在容器面板里也叠一层闪光（87_ench 定义的，晚加载 -> 运行时取）
            if type(ST.EnchGlintUpdate) == "function" then
                ST.EnchGlintUpdate(icon, entry)
            end
        end
        return
    end
    for slot = 1, INV_TOTAL do
        local entry = map[slot]
        local sprite = EMPTY_SPRITE
        local text = ""
        if entry ~= nil then
            sprite = B.ItemIcon(entry.item)
            if entry.count > 1 then text = tostring(entry.count) end
        end
        local icon = INV_ICON .. tostring(slot)
        SetSprite("", icon, sprite)
        SetText(icon, INV_COUNT .. tostring(slot), text)
        if type(ST.DurBarUpdate) == "function" then
            ST.DurBarUpdate(icon, "inv" .. tostring(slot), ST.BarFracOf(entry), E.ICON, E.ICON)
        end
-- 带词条的物品在容器面板里也叠一层闪光（和附魔台格同一套帧名）
        if type(ST.EnchGlintUpdate) == "function" then
            ST.EnchGlintUpdate(icon, entry)
        end
    end
    ST.invShown = true
end
-- 熔炉格子交互（和 MC 一样：点击格子拿放，不用按钮）
-- 三个格子的规则（尽量贴原版）：
-- · 原料格：只能放"能烧的东西"（有熔炼配方）；
-- · 燃料格：只能放燃料（Config.Fuels 里有秒数的）；
-- · 产物格：只能往外拿，不能往里放。
-- 导出本文件定义（后续文件经 E 解包）
E.ChestRect = ChestRect
E.INV_TOTAL = INV_TOTAL
