-- 拖动"平均分配"引擎（背包 / 工作台 / 箱子 / 熔炉共用同一套分法）
-- [Codex 2026-11-20] 背包内手持物品按住左键扫过若干格子 —— 每划过一格就
-- 立刻重新平分并刷新界面（不用等松手才看到结果）；松手时再结算一次，零头留在鼠标上。
-- 一格都没划到时由调用方执行普通单击。
-- 每格分 floor(total/n)，受 MaxStack 限制，余数及放不下的物品留在鼠标上。
-- 为什么"每格重新算一遍"而不是"每划一格减半"：后者划 5 格会得到 32/16/8/4/2
-- 这种指数分布，越往后越少；重新算保证最后所有格子数量最多差 1。
-- 引擎与具体面板解耦：调用方传一个 handler（见下面的字段说明），
-- 所以工作台（MCFModules.workbench）和背包面板能共用同一份实现。
local __MCF_SCOPE = MCFModules.inventory_ui
-- 总开关（config/inventory.lua 的 I.dragSplit）：关掉就完全走原版取放逻辑。
-- 读不到配置表时按"开"处理 —— 缺文件不该让功能悄悄消失。
local function SplitEnabled()
    local settings = type(MCFActors) == "table" and MCFActors.Settings or nil
    local cfg = type(settings) == "table" and settings.Inventory or nil
    if type(cfg) ~= "table" then return true end
    return cfg.dragSplit ~= false
end
__MCF_SCOPE.SplitEnabled = SplitEnabled
-- 会话状态（同一时刻只允许一次拖动：面板是互斥的）
-- st = { handler, item, total, slots = { {key, base} }, visited, remaining }
__MCF_SCOPE.UI.splitSession = nil
local function SessionItem(st)
    if type(st) ~= "table" then return nil end
    return st.item
end
-- 登记一格（只记 key 与原有数量，写数据由 Rebalance 统一做）
local function RecordSlot(st, key, base)
    if key == nil then return false end
    if st.visited[key] then return false end
    -- [Codex 2026-11-20] Never add more recipients than there are held items.
    if #st.slots >= st.total then return false end
    st.visited[key] = true
    st.slots[#st.slots + 1] = { key = key, base = base }
    return true
end
-- 重新平分并写回：手里剩下的 + 已经分出去的 = st.total，按 st.slots 的格数算。
-- 返回写入了几格（0 = 没有任何变化）。
local function Rebalance(st)
    if type(st) ~= "table" then return 0 end
    local handler = st.handler
    if type(handler) ~= "table" then return 0 end
    local n = #st.slots
    local total = math.floor(tonumber(st.total) or 0)
    if n < 1 or total <= 0 then return 0 end
    local maxStack = handler.maxStack(st.item)
    if type(maxStack) ~= "number" or maxStack < 1 then maxStack = 1 end
-- 1) 均分：先每格给 floor(total / n)，受每格剩余容量限制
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
-- [Codex 2026-11-20] Remainder and capacity-limited items stay on the cursor.
-- [Codex 2026-11-20] Reclaim successful decreases before spending the cursor balance.
    local written = 0
    local remain = math.max(0, math.floor(tonumber(st.remaining) or 0))
    for pass = 1, 2 do
        for i = 1, n do
            slot = st.slots[i]
            local want = slot.base + slot.alloc
            local entry = handler.get(slot.key)
            local have = 0
            local compatible = entry == nil or (type(entry) == "table" and entry.item == st.item)
            if compatible and type(entry) == "table" then have = math.floor(tonumber(entry.count) or 0) end
            if compatible and pass == 1 and have > want then
                if handler.set(slot.key, st.item, want) ~= false then
                    remain = remain + have - want
                    written = written + 1
                end
            elseif compatible and pass == 2 and have < want and remain > 0 then
                local add = math.min(want - have, remain)
                if handler.set(slot.key, st.item, have + add) ~= false then
                    remain = remain - add
                    written = written + 1
                end
            end
        end
    end
    st.remaining = remain
-- 4) 零头留在鼠标上（0 就拿空）
    handler.cursorSet(st.item, remain)
    if written > 0 and type(handler.refresh) == "function" then
        handler.refresh()
    end
    -- [Codex 2026-11-20] Remember writes already made during hover.
    if written > 0 then st.hadWrites = true end
    return written
end
__MCF_SCOPE.SplitRebalance = Rebalance
-- 开始一次拖动分配。handler 必需字段：
-- item 相关： cursorGet() / cursorSet(item, count)（count<=0 = 清空）
-- get(key) -> { item, count } | nil；set(key, item, count)；maxStack(item)
-- keyAt(mx, my) -> key | nil（鼠标底下那一格的键）
-- refresh()（可选：写完之后刷新界面）
-- startKey = 按下时那一格的键；keepStart = true 时先记着，等移到别的格子再一起分。
function __MCF_SCOPE.SplitBegin(handler, startKey, keepStart)
    local UI = __MCF_SCOPE.UI
    UI.splitSession = nil
    if type(handler) ~= "table" then return false end
    if not SplitEnabled() then return false end
    local cursor = handler.cursorGet()
    if type(cursor) ~= "table" then return false end
    if type(cursor.item) ~= "string" or cursor.item == "" then return false end
    local count = math.floor(tonumber(cursor.count) or 0)
-- 只有 1 个没什么可分的：留着让普通点击逻辑处理
    if count < 2 then return false end
    local st = {
        handler = handler,
        item = cursor.item,
        total = count,
        slots = {},
        visited = {},
        remaining = count,
    }
    if startKey ~= nil then
        if keepStart == true then
            st.start = startKey
        else
            st.visited[startKey] = true
        end
    end
    UI.splitSession = st
    return true
end
-- 把鼠标底下的格子登记进来并立刻重新平分（每帧 / 每次鼠标事件都调用）。
-- 返回 true = 这一帧确实写了格子（界面已刷新）。
function __MCF_SCOPE.SplitHover(handler, mx, my)
    local st = __MCF_SCOPE.UI.splitSession
    if type(st) ~= "table" then return false end
    if handler ~= nil and st.handler ~= handler then return false end
    local h = st.handler
    if mx == nil or my == nil then return false end
    local key = h.keyAt(mx, my)
    if key == nil then return false end
-- 还停在"按下那一格"：这一格不算划过（否则原地按住右键就变成把整摞倒进去）。
-- 真正的第一次登记发生在鼠标移到别的格子时，那时再把这一格一起算上。
    if st.start ~= nil and key == st.start then return false end
    local changed = false
    if st.start ~= nil then
        local startKey = st.start
        st.start = nil
        local entry0 = h.get(startKey)
        local base0 = 0
        if type(entry0) == "table" then base0 = math.floor(tonumber(entry0.count) or 0) end
        local max0 = h.maxStack(st.item)
        if type(max0) ~= "number" or max0 < 1 then max0 = 1 end
        if (entry0 == nil or entry0.item == st.item) and base0 < max0 then
            changed = RecordSlot(st, startKey, base0) or changed
        else
            st.visited[startKey] = true
        end
    end
    if not st.visited[key] then
        local entry = h.get(key)
        local base = 0
        if type(entry) == "table" then base = math.floor(tonumber(entry.count) or 0) end
        local maxStack = h.maxStack(st.item)
        if type(maxStack) ~= "number" or maxStack < 1 then maxStack = 1 end
        if type(entry) == "table" and entry.item ~= st.item then
-- 不同物品：标成看过，别每帧重试
            st.visited[key] = true
        elseif base >= maxStack then
-- 已经满了：同样标成看过
            st.visited[key] = true
        else
            changed = RecordSlot(st, key, base) or changed
        end
    end
    if not changed then return false end
    Rebalance(st)
    return true
end
-- 松手：再登记一次当前位置并做最终结算，返回写入了几格（0 = 等于单击）。
function __MCF_SCOPE.SplitRelease(handler, mx, my)
    local st = __MCF_SCOPE.UI.splitSession
    if type(st) ~= "table" then return 0 end
    if handler ~= nil and st.handler ~= handler then return 0 end
    if mx ~= nil and my ~= nil then __MCF_SCOPE.SplitHover(handler, mx, my) end
    local written = Rebalance(st)
    if #st.slots > 0 and written < 1 then written = 1 end
    __MCF_SCOPE.UI.splitSession = nil
    if written > 0 then __MCF_SCOPE.UI.splitDistributed = true end
    return written
end
-- 丢弃会话（关面板 / 切人 / 中途松开 Shift 转逐格放时用）
function __MCF_SCOPE.SplitCancel()
    local st = __MCF_SCOPE.UI.splitSession
    __MCF_SCOPE.UI.splitSession = nil
    if st == nil then return 0 end
    return st.remaining or 0
end
-- 调试：这次拖动登记了几格、还剩多少
function __MCF_SCOPE.SplitState()
    local st = __MCF_SCOPE.UI.splitSession
    if st == nil then return nil end
    return { item = st.item, total = st.total, slots = #st.slots, remaining = st.remaining }
end
-- 背包面板的专用包装（保持 06_interaction.lua 里的调用签名不变）
-- 键：背包槽 = 数字槽号；合成格 = "c" + 格号
local function CraftKey(index)
    return "c" .. tostring(index)
end
local function InvHandler(actor)
    local scope = __MCF_SCOPE
    return {
        cursorGet = function() return scope.UI.cursor end,
        cursorSet = function(item, count)
            local n = math.floor(tonumber(count) or 0)
            if type(item) ~= "string" or item == "" or n <= 0 then
                scope.UI.cursor = nil
                return
            end
            local cursor = scope.UI.cursor
            if type(cursor) ~= "table" then
                cursor = { item = item }
                scope.UI.cursor = cursor
            end
            cursor.item = item
            cursor.count = n
        end,
        maxStack = function(item) return scope.P.MaxStackOf(item) end,
        get = function(key)
            if type(key) == "string" then
                local index = tonumber(string.match(key, "^c(%d+)$"))
                if index == nil then return nil end
                local cells = scope.UI.craftCells
                local entry = (type(cells) == "table") and cells[index] or nil
                if type(entry) ~= "table" then return nil end
                return entry
            end
            return scope.SlotEntry(actor, key)
        end,
        set = function(key, item, count)
            local n = math.floor(tonumber(count) or 0)
            if type(key) == "string" then
                local index = tonumber(string.match(key, "^c(%d+)$"))
                if index == nil then return false end
                if n > 0 then return scope.SetCraftCellLocal(actor, index, item, n) end
                return scope.SetCraftCellLocal(actor, index, nil, 0)
            end
            if n > 0 then return scope.SetSlotAndBroadcast(actor, key, item, n) end
            return scope.SetSlotAndBroadcast(actor, key, nil, 0)
        end,
        keyAt = function(mx, my)
            local slot = scope.SlotAtPoint(mx, my)
            if slot ~= nil then return slot end
            local cell = scope.CraftCellAtPoint(mx, my)
            if cell ~= nil then return CraftKey(cell) end
            return nil
        end,
        refresh = function() scope.UI.ApplyInventory(actor) end,
    }
end
-- Shift+右键按下时调一次：登记起点，准备平分（不写背包）
function __MCF_SCOPE.UI.BeginDragSplit(actor, slot, keepStart)
    local handler = InvHandler(actor)
    return __MCF_SCOPE.SplitBegin(handler, slot, keepStart)
end
-- 拖动中每帧 / 每次鼠标事件调一次：划过一格就立刻重新平分并刷新界面
function __MCF_SCOPE.UI.DragSplitAt(actor, mx, my)
    local st = __MCF_SCOPE.UI.splitSession
    if st == nil then return false end
    return __MCF_SCOPE.SplitHover(st.handler, mx, my)
end
-- 松开右键：最终结算
function __MCF_SCOPE.UI.CommitDragSplit(actor, mx, my)
    local st = __MCF_SCOPE.UI.splitSession
    if st == nil then return 0 end
    return __MCF_SCOPE.SplitRelease(st.handler, mx, my)
end
function __MCF_SCOPE.UI.EndDragSplit()
    local st = __MCF_SCOPE.UI.splitSession
    if st == nil then return 0 end
    return __MCF_SCOPE.SplitCancel()
end
function __MCF_SCOPE.UI.DragSplitState()
    return __MCF_SCOPE.SplitState()
end
