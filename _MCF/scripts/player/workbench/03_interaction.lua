-- interaction：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.workbench -- 本机模块上下文
-- 工作台的拖动平分：和背包面板共用同一套引擎（scripts/player/ui/06b_drag_split.lua）。
-- 键：物品栏槽位 = 数字槽号；合成格 = "b" + 格号。
-- 优先级：按住 Shift → 右键划过每格立刻平分（这里每帧重算 + 刷新）；
-- 否则 → 逐格放 1 个（原 PaintCell / PaintSlotInto）。
local UI_SCOPE = MCFModules.inventory_ui
-- 懒取一次：ui.lua 一般先于 workbench 载入，但热重载顺序不保证，取不到就再试
local function SplitEngine()
    if type(UI_SCOPE) ~= "table" and type(MCFModules) == "table" then
        UI_SCOPE = MCFModules.inventory_ui
    end
    return UI_SCOPE
end
local function BenchKey(index)
    return "b" .. tostring(index)
end
local function BenchHandler(actor)
    return {
        cursorGet = function() return __MCF_SCOPE.WB.cursor end,
-- 拖动平分引擎回调：写光标时把耐久 / 附魔一起带（否则工作台里拖动工具会洗耐久、掉词条）
        cursorSet = function(item, count, dur, ench)
            local n = math.floor(tonumber(count) or 0)
            if type(item) ~= "string" or item == "" or n <= 0 then
                __MCF_SCOPE.WB.cursor = nil
                return
            end
            local cursor = __MCF_SCOPE.WB.cursor
            if type(cursor) ~= "table" then
                cursor = { item = item }
                __MCF_SCOPE.WB.cursor = cursor
            end
            cursor.item = item
            cursor.count = n
            if dur ~= nil then cursor.dur = tonumber(dur) end
            if ench ~= nil then cursor.ench = ench end
        end,
        maxStack = function(item) return __MCF_SCOPE.MaxStackOf(item) end,
        get = function(key)
            if type(key) == "string" then
                local index = tonumber(string.match(key, "^b(%d+)$"))
                if index == nil then return nil end
                local entry = __MCF_SCOPE.WB.cells[index]
                if type(entry) ~= "table" then return nil end
                return entry
            end
            return __MCF_SCOPE.P.Slot(actor, key)
        end,
        set = function(key, item, count, dur, ench)
            local n = math.floor(tonumber(count) or 0)
            if type(key) == "string" then
                local index = tonumber(string.match(key, "^b(%d+)$"))
                if index == nil then return false end
                if n > 0 then return __MCF_SCOPE.SetCell(actor, index, item, n, dur, ench) end
                return __MCF_SCOPE.SetCell(actor, index, nil, 0)
            end
            if type(__MCF_SCOPE.P.SetSlot) ~= "function" then return false end
            local ok
            if n > 0 then ok = __MCF_SCOPE.P.SetSlot(actor, key, item, n, dur, ench)
            else ok = __MCF_SCOPE.P.SetSlot(actor, key, nil, 0) end
            if ok then __MCF_SCOPE.WB.BroadcastSlot(actor, key) end
            return ok
        end,
        keyAt = function(mx, my)
            local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
            if cell ~= nil then return BenchKey(cell) end
            local slot = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
            if slot ~= nil then return slot end
            return nil
        end,
        refresh = function()
            __MCF_SCOPE.WB.Refresh()
            __MCF_SCOPE.WB.UpdateCursor()
        end,
    }
end
-- [Codex 2026-11-20] Gather matching bag and craft stacks into the cursor.
local function CollectCursor(actor)
    local WB, P = __MCF_SCOPE.WB, __MCF_SCOPE.P
    local cur = WB.cursor
    if type(cur) ~= "table" or type(cur.item) ~= "string" then return false end
    local item, max = cur.item, __MCF_SCOPE.MaxStackOf(cur.item)
    if max <= 1 then return false end
    local function take(entry, set)
        if type(entry) ~= "table" or entry.item ~= item or cur.count >= max then return end
        local count = math.floor(tonumber(entry.count) or 0)
        local amount = math.min(count, max - cur.count)
        if amount > 0 and set(count - amount) ~= false then cur.count = cur.count + amount end
    end
    for i = 1, tonumber(P.SLOT_COUNT) or 0 do
        local slot = i
        take(P.Slot(actor, slot), function(n)
            local ok = P.SetSlot(actor, slot, n > 0 and item or nil, n)
            if ok then WB.BroadcastSlot(actor, slot) end
            return ok
        end)
    end
    for i = 1, __MCF_SCOPE.CELLS do
        local cell = i
        take(WB.cells[cell], function(n) return __MCF_SCOPE.SetCell(actor, cell, n > 0 and item or nil, n) end)
    end
    return true
end
-- Shift 批量转移拖动：一帧最多搬几格（滑动再快也不让一帧打出长串跨格写入）
local WB_DRAG_MOVE_BUDGET = 4
-- 轨迹采样点上限：沿上一帧到这一帧的直线约每 6 像素采一个点，不会跨过格子
local WB_DRAG_SAMPLES = 20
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
    if n < 1 then n = 1 elseif n > WB_DRAG_SAMPLES then n = WB_DRAG_SAMPLES end
    for i = 1, n do
        local t = i / n
        fn(x0 + dx * t, y0 + dy * t)
    end
end
-- Shift+左键：把合成格这一整摞退回背包（放不下就丢地上）。
-- 返回格子原本有没有东西
local function ShiftCellToBag(actor, cell)
    local cur = __MCF_SCOPE.WB.cells[cell]
    if type(cur) ~= "table" then return false end
    -- ★ 先备份"手上原有那摞"：下面借用 WB.cursor 当作退还的临时载体，
    -- 不备份的话手上的物品会被格子里的物品覆盖、最后又被置 nil ——
    -- 表现出来就是"手持物品被凭空清除"（本轮修的 bug）。
    local held = __MCF_SCOPE.WB.cursor
    local item, count, dur = cur.item, math.floor(tonumber(cur.count) or 0), cur.dur
    local ench = cur.ench
    __MCF_SCOPE.SetCell(actor, cell, nil, 0)
    __MCF_SCOPE.WB.cells[cell] = nil
-- 耐久 / 附魔跟物走：借光标当临时载体时一并带上（否则退回背包时词条就没了）
    __MCF_SCOPE.WB.cursor = { item = item, count = count, dur = dur, ench = ench }
    local left = __MCF_SCOPE.ReturnCursorToInventory(actor, count)
    if left > 0 then
        __MCF_SCOPE.WB.cursor = { item = item, count = left, dur = dur, ench = ench }
        __MCF_SCOPE.WB.DropCursor(actor, left)
    end
    -- 退还的是"格子里的那摞"，手上原有的必须原样放回
    __MCF_SCOPE.WB.cursor = held
    return true
end
-- Shift+左键：把背包这一整摞搬进合成格（先补同类未满，再占空格）。
-- 返回是否搬动了
local function ShiftSlotIntoCells(actor, slot)
    local entry = __MCF_SCOPE.P.Slot(actor, slot)
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return false end
    local item = entry.item
    local remaining = math.floor(tonumber(entry.count) or 0)
    local maxStack = __MCF_SCOPE.MaxStackOf(item)
    local moved = false
-- 先补同类未满
    for i = 1, __MCF_SCOPE.CELLS do
        if remaining <= 0 then break end
        local cur = __MCF_SCOPE.WB.cells[i]
        if type(cur) == "table" and cur.item == item
            and cur.count < maxStack then
            local add = math.min(maxStack - cur.count, remaining)
            if add > 0 then
                local keepEnch = cur.ench or entry.ench
                __MCF_SCOPE.SetCell(actor, i, item, cur.count + add, cur.dur or entry.dur, keepEnch)
                __MCF_SCOPE.WB.cells[i] = { item = item, count = cur.count + add,
                    dur = cur.dur or entry.dur, ench = keepEnch }
                remaining = remaining - add
                moved = true
            end
        end
    end
-- 再占空格
    for i = 1, __MCF_SCOPE.CELLS do
        if remaining <= 0 then break end
        if __MCF_SCOPE.WB.cells[i] == nil then
            local add = math.min(maxStack, remaining)
-- 耐久 / 附魔跟物走：整格搬进工作台带着背包格里的耐久与词条
            __MCF_SCOPE.SetCell(actor, i, item, add, entry.dur, entry.ench)
            __MCF_SCOPE.WB.cells[i] = { item = item, count = add, dur = entry.dur, ench = entry.ench }
            remaining = remaining - add
            moved = true
        end
    end
    if moved then
-- 残量回写带上原耐久与原附魔（工具整组搬进工作台后，背包里的零头不回满、不掉词条）
        if remaining > 0 then
            __MCF_SCOPE.P.SetSlot(actor, slot, item, remaining, entry.dur, entry.ench)
        else
            __MCF_SCOPE.P.SetSlot(actor, slot, nil, 0)
        end
        __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
    end
    return moved
end
-- 右键拖动分流：Shift = 平分（每划过一格立刻重算并刷新）；否则 = 逐格放 1 个
local function RightDragAt(actor, mx, my, shiftDown)
    local WB = __MCF_SCOPE.WB
    if WB.rightHeld ~= true then return false end
    if shiftDown ~= true then
-- 中途松开 Shift：结束平分会话，改成逐格放 1 个
        local SE = SplitEngine()
        if SE ~= nil and type(SE.SplitCancel) == "function" then
            SE.SplitCancel()
        end
        if mx == nil then return false end
        local cell = WB.CellAtPoint(mx, my)
        local slot = cell == nil and WB.SlotAtPoint(mx, my) or nil
        local region = cell and ("c" .. cell) or (slot and ("s" .. slot) or nil)
        if region ~= WB.rightPaintRegion then
            WB.paintDone = nil
            WB.rightPaintRegion = region -- [Codex 2026-11-20]
        end
        if cell ~= nil then
            __MCF_SCOPE.PaintCell(actor, cell)
            return true
        end
        if slot ~= nil then __MCF_SCOPE.PaintSlotInto(actor, slot) end
        return true
    end
-- 平分：会话没建成就补建（按下时可能还没握住整摞 / 事件被吞）
    local SE = SplitEngine()
    if SE == nil or type(SE.SplitBegin) ~= "function" then return false end
    if SE.UI.splitSession == nil then
        local cursor = WB.cursor
        local count = 0
        if type(cursor) == "table" then count = math.floor(tonumber(cursor.count) or 0) end
        if count >= 2 then
            local startKey = WB.splitStart
            if startKey == nil and mx ~= nil then
                startKey = WB.CellAtPoint(mx, my)
                if startKey ~= nil then startKey = BenchKey(startKey)
                else startKey = WB.SlotAtPoint(mx, my) end
            end
            SE.SplitBegin(BenchHandler(actor), startKey, true)
        end
    end
    if SE.UI.splitSession ~= nil then
        -- Shift+长按右键（按住不动 ≥ HOLD_SECONDS 秒）= 原地开始平均分配。
        -- 平时 SplitBegin 传的是 keepStart=true，"按下那一格"要等鼠标移到别的格子
        -- 才会计入（否则一次普通右键就会把整摞倒进去）；按住超过阈值就放行这一格。
        local st = SE.UI.splitSession
        if WB.splitCommitted ~= true and WB.rightPressAt ~= nil
            and type(SE.NowSeconds) == "function" then
            local okNow, now = pcall(SE.NowSeconds)
            now = okNow and tonumber(now) or nil
            if now ~= nil and (now - WB.rightPressAt) >= 0.35 then
                WB.splitCommitted = true
                st.start = nil
            end
        end
        SE.SplitHover(st.handler, mx, my)
    end
    return true
end
function __MCF_SCOPE.WB.HandleMouse(key, down, shiftDown)
    __MCF_SCOPE.WB.shiftDown = (shiftDown == true)
    return __MCF_SCOPE.WithScreen(function()
        if not __MCF_SCOPE.WB.visible then return false end
        if not __MCF_SCOPE.Exists() then return true end
        local actor = __MCF_SCOPE.WB.actor
        if actor == nil and type(MCFActors) == "table"
            and type(MCFActors.Get) == "function" and __MCF_SCOPE.WB.actorId ~= nil then
            actor = MCFActors.Get(__MCF_SCOPE.WB.actorId)
            __MCF_SCOPE.WB.actor = actor
        end
        local mx, my = nil, nil
        if type(GetMousePos) == "function" then
            local ok, pos = MCF_Invoke(GetMousePos)
            if ok and type(pos) == "table" then
                mx, my = tonumber(pos.x), tonumber(pos.y)
            end
        end
        if key == "mouse right" and __MCF_SCOPE.WB.rightHeld and down == true then
            -- [Codex 2026-11-20] Right drag always places one per slot.
            return RightDragAt(actor, mx, my, false)
        end
        if down ~= true then
            -- [Codex 2026-11-20] Left release commits the deferred split/click.
            if key == "mouse left" then
-- 松开：最终结算（拖动中已经每帧重分并刷新过，这里只补最后一格）
                local committed = 0
                local SE = SplitEngine()
                if SE ~= nil and type(SE.SplitRelease) == "function" then
                    local st = SE.UI.splitSession
                    if st ~= nil then
                        committed = tonumber(SE.SplitRelease(st.handler, mx, my)) or 0
                    end
                end
                local pending = __MCF_SCOPE.WB.splitPressPending == true
                local start = __MCF_SCOPE.WB.splitStart
                __MCF_SCOPE.WB.splitPressPending = false
                __MCF_SCOPE.WB.splitStart = nil
                __MCF_SCOPE.WB.leftHeld = false
-- Shift 批量转移拖动会话一并结束：visited 是"本次拖动"的局部状态
                __MCF_SCOPE.WB.shiftDrag = nil
                __MCF_SCOPE.WB.rightPressAt = nil
                __MCF_SCOPE.WB.splitCommitted = false
-- 一格都没分出去 = 一次普通右键：补上原来的单击语义（拿一半 / 放 1 个）
                if pending and committed < 1 and start ~= nil then
                    local cell = type(start) == "string" and tonumber(start:match("^b(%d+)$")) or nil
                    if cell ~= nil then
                        __MCF_SCOPE.ClickCell(actor, cell, "mouse left")
                        __MCF_SCOPE.WB.Refresh()
                    else
                        if type(start) == "number" then
                            __MCF_SCOPE.ClickSlot(actor, start, "mouse left")
                            __MCF_SCOPE.WB.Refresh()
                        end
                    end
                end
            elseif key == "mouse right" then
                __MCF_SCOPE.WB.rightHeld = false
                __MCF_SCOPE.WB.paintDone = nil
            end
            return true
        end
        if mx == nil then return true end
        -- [Codex 2026-11-20] Recognize double-click after the first click picked up a stack.
        if key == "mouse left" and not __MCF_SCOPE.WB.leftHeld then
            local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
            local slot = cell == nil and __MCF_SCOPE.WB.SlotAtPoint(mx, my) or nil
            local region = cell and BenchKey(cell) or slot
            local entry = cell and __MCF_SCOPE.WB.cells[cell]
                or (slot and __MCF_SCOPE.P.Slot(actor, slot))
            local now = type(GetRealTime) == "function" and tonumber(GetRealTime()) or nil
            local last = __MCF_SCOPE.WB.mcfLastClick
            if shiftDown ~= true and now and last and region == last.key and last.empty
                and now >= last.time and now - last.time <= 0.3
                and type(__MCF_SCOPE.WB.cursor) == "table" and __MCF_SCOPE.WB.cursor.item == last.item then
                __MCF_SCOPE.WB.mcfLastClick = nil
                __MCF_SCOPE.WB.leftHeld = true
                CollectCursor(actor)
                __MCF_SCOPE.WB.Refresh()
                __MCF_SCOPE.WB.UpdateCursor()
                return true
            end
            __MCF_SCOPE.WB.mcfLastClick = region and now and {
                key=region, time=now, empty=__MCF_SCOPE.WB.cursor == nil,
                item=type(entry) == "table" and entry.item or nil,
            } or nil
        end
        if key == "mouse left" then
            if __MCF_SCOPE.WB.leftHeld then return true end
            __MCF_SCOPE.WB.leftHeld = true
-- Shift+左键空手按下：登记"批量转移拖动"会话（滑过的格子每帧补搬）。
-- 方向锁定：起点在合成格只退回背包，起点在背包格只搬进合成格。
            if shiftDown == true and __MCF_SCOPE.WB.cursor == nil then
                local startCell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
                local startSlot = startCell == nil and __MCF_SCOPE.WB.SlotAtPoint(mx, my) or nil
                if startCell ~= nil or startSlot ~= nil then
                    __MCF_SCOPE.WB.shiftDrag = {
                        visited = {},
                        mode = startCell ~= nil and "cell" or "slot",
                        mx = mx, my = my,
                    }
                    if startCell ~= nil then
                        __MCF_SCOPE.WB.shiftDrag.visited[BenchKey(startCell)] = true
                    else
                        __MCF_SCOPE.WB.shiftDrag.visited[startSlot] = true
                    end
                end
            end
        end
        if key == "mouse right" then
            __MCF_SCOPE.WB.rightHeld = true
            local c = __MCF_SCOPE.WB.CellAtPoint(mx, my)
            local s = c == nil and __MCF_SCOPE.WB.SlotAtPoint(mx, my) or nil
            __MCF_SCOPE.WB.rightPaintRegion = c and ("c" .. c) or (s and ("s" .. s) or nil) -- [Codex 2026-11-20]
            __MCF_SCOPE.WB.paintDone = nil
            __MCF_SCOPE.WB.splitPressPending = false
            __MCF_SCOPE.WB.splitStart = nil
            -- 长按计时基准（RightDragAt 里用"按住 ≥ 0.35s"判定平均分配）
            __MCF_SCOPE.WB.splitCommitted = false
            local now = nil
            local SE0 = SplitEngine()
            if SE0 ~= nil and type(SE0.NowSeconds) == "function" then
                local okNow, t = pcall(SE0.NowSeconds)
                now = okNow and tonumber(t) or nil
            end
            __MCF_SCOPE.WB.rightPressAt = now
        end
        local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
        if cell ~= nil then
-- Shift+右键且手里有整摞：建立平分会话，先不放 1 个
            if key == "mouse left" and shiftDown ~= true then
                local SE = SplitEngine()
                local cursor = __MCF_SCOPE.WB.cursor
                if SE ~= nil and type(SE.SplitBegin) == "function"
                    and type(cursor) == "table"
                    and (tonumber(cursor.count) or 0) >= 2 then
                    __MCF_SCOPE.WB.splitStart = BenchKey(cell)
                    SE.SplitBegin(BenchHandler(actor), BenchKey(cell), true)
                    if SE.UI.splitSession ~= nil then
                        __MCF_SCOPE.WB.splitPressPending = true
                        return true
                    end
                end
            end
-- Shift + 左键：整摞退回背包（放不下就丢地上）
            if __MCF_SCOPE.WB.ShiftHeld() and key == "mouse left" then
                ShiftCellToBag(actor, cell)
            else
                __MCF_SCOPE.ClickCell(actor, cell, key)
            end
            __MCF_SCOPE.WB.Refresh()
            return true
        end
        local slot = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
        if slot ~= nil then
-- Shift+右键且手里有整摞：建立平分会话（物品栏槽位也能平分）
            if key == "mouse left" and shiftDown ~= true then
                local SE = SplitEngine()
                local cursor = __MCF_SCOPE.WB.cursor
                if SE ~= nil and type(SE.SplitBegin) == "function"
                    and type(cursor) == "table"
                    and (tonumber(cursor.count) or 0) >= 2 then
                    __MCF_SCOPE.WB.splitStart = slot
                    SE.SplitBegin(BenchHandler(actor), slot, true)
                    if SE.UI.splitSession ~= nil then
                        __MCF_SCOPE.WB.splitPressPending = true
                        return true
                    end
                end
            end
-- Shift + 左键：整摞搬进合成格
            if __MCF_SCOPE.WB.ShiftHeld() and key == "mouse left" then
                ShiftSlotIntoCells(actor, slot)
            else
                __MCF_SCOPE.ClickSlot(actor, slot, key)
            end
            __MCF_SCOPE.WB.Refresh()
            return true
        end
        if __MCF_SCOPE.WB.ResultAtPoint(mx, my) then
            if key == "mouse left" then
-- Shift+点击：一口气合成到材料用完，产物直接进背包
                if __MCF_SCOPE.WB.ShiftHeld() then
                    if __MCF_SCOPE.WB.CraftAll(actor) > 0 then __MCF_SCOPE.WB.Refresh() end
                else
                    __MCF_SCOPE.WB.TakeResult(actor)
                    __MCF_SCOPE.WB.Refresh()
                end
            end
            return true
        end
-- 点面板外面：把光标上的东西丢地上
        if __MCF_SCOPE.WB.cursor ~= nil and not __MCF_SCOPE.WB.Contains(mx, my) then
            if key == "mouse left" then
                __MCF_SCOPE.WB.DropCursor(actor, __MCF_SCOPE.WB.cursor.count)
            else
                __MCF_SCOPE.WB.DropCursor(actor, 1)
            end
            return true
        end
        return true
    end)
end
function __MCF_SCOPE.WB.OnControlActivated(name)
    if not __MCF_SCOPE.WB.visible then return false end
    if name == __MCF_SCOPE.CLOSE then
        __MCF_SCOPE.WB.Close(__MCF_SCOPE.WB.actor)
        return true
    end
    if name == __MCF_SCOPE.CRAFT_BTN then
        local actor = __MCF_SCOPE.WB.actor
        if actor ~= nil and __MCF_SCOPE.WB.TakeResult(actor) then __MCF_SCOPE.WB.Refresh() end
        return true
    end
    return false
end
-- 悬停物品信息：复用背包面板的 tooltip 引擎（TipRender / TooltipLines 都在
-- MCFModules.inventory_ui 里）。key 约定（EntryForKey 里有 workbench 分支）：
-- 背包格 = 槽号 1..36；合成格 = "wb1".."wb9"；结果槽 = "wbresult"。
function __MCF_SCOPE.WB.UpdateTooltip()
    local UI_SCOPE = MCFModules.inventory_ui
    if type(UI_SCOPE) ~= "table" or type(UI_SCOPE.UI) ~= "table"
        or type(UI_SCOPE.UI.UpdateTooltip) ~= "function" then return end
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local ok, pos = MCF_Invoke(GetMousePos)
        if ok and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    local key = nil
    if mx ~= nil and __MCF_SCOPE.WB.visible and __MCF_SCOPE.Exists() then
        key = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
        if key == nil then
            local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
            if cell ~= nil then
                key = "wb" .. tostring(cell)
            elseif __MCF_SCOPE.WB.ResultAtPoint(mx, my) then
                key = "wbresult"
            end
        end
    end
-- key 为 nil（没指着任何格子）时 UpdateTooltip 自己会收起提示框。
-- 建 / 删提示框控件必须在屏幕帧里做（背包 OnFrame 的 RunScreen 同理）。
-- 提示引擎靠 MCFModules.inventory_ui.UI.actorId 找当前人物（CurrentActor），
-- 那个字段只由背包面板在 Show / Refresh 里写；工作台打开时背包已经关掉，
-- 这里临时借用一次，否则 EntryForKey 拿不到人物，物品栏那 36 格没有悬停信息。
    local prevId, prevKey = UI_SCOPE.UI.actorId, UI_SCOPE.UI.playerKey
    local actor = __MCF_SCOPE.WB.actor
    if actor ~= nil then
        UI_SCOPE.UI.actorId = actor.id
        UI_SCOPE.UI.playerKey = actor.playerId or actor.id
    end
    __MCF_SCOPE.WithScreen(function()
        MCF_Invoke(UI_SCOPE.UI.UpdateTooltip, key, mx, my)
    end)
    UI_SCOPE.UI.actorId, UI_SCOPE.UI.playerKey = prevId, prevKey
end
-- Shift 批量转移拖动：沿轨迹采样，把扫过的格子逐格搬（方向由拖动起点锁定）。
-- 返回是否有搬动
local function WBShiftDragSweep(actor, mx, my)
    local sd = __MCF_SCOPE.WB.shiftDrag
    if type(sd) ~= "table" or type(sd.visited) ~= "table" then return false end
    local moved = false
-- 预算按"尝试"计：搬不动的格子也标记 visited，不会每帧空转重试
    local budget = WB_DRAG_MOVE_BUDGET
    ForEachSweptPoint(sd.mx, sd.my, mx, my, function(sx, sy)
        if budget <= 0 then return end
        if sd.mode == "cell" then
            local cell = __MCF_SCOPE.WB.CellAtPoint(sx, sy)
            if cell ~= nil then
                local key = BenchKey(cell)
                if sd.visited[key] ~= true then
                    sd.visited[key] = true
                    budget = budget - 1
                    if ShiftCellToBag(actor, cell) then moved = true end
                end
            end
        else
            local slot = __MCF_SCOPE.WB.SlotAtPoint(sx, sy)
            if slot ~= nil and sd.visited[slot] ~= true then
                sd.visited[slot] = true
                budget = budget - 1
                if ShiftSlotIntoCells(actor, slot) then moved = true end
            end
        end
    end)
    return moved
end
function __MCF_SCOPE.WB.OnFrame(timeDelta, shiftDown)
    if not __MCF_SCOPE.WB.visible then
        if __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) or __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR_COUNT) then
            __MCF_SCOPE.WithScreen(function()
                __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
                __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
                __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
            end)
        end
        return
    end
    if not __MCF_SCOPE.Exists() then
        __MCF_SCOPE.WB.visible = false
        __MCF_SCOPE.WB.built = false
        __MCF_SCOPE.WB.rightHeld = false
-- 面板被引擎清掉时，鼠标上的物品控件同样是根级孤儿，必须一起删
        __MCF_SCOPE.WithScreen(function()
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
        end)
        return
    end
-- 遮罩时钟优先共用背包的墙钟；取不到时再按显示帧步长自行累加
    local clock = nil  -- 遮罩秒数
    if type(MCFModules) == "table" and type(MCFModules.inventory_ui) == "table"
        and type(MCFModules.inventory_ui.EnchGlintNow) == "function" then
        clock = MCFModules.inventory_ui.EnchGlintNow(timeDelta)
    end
    if clock == nil then
        local step = tonumber(timeDelta) or (1 / 60)  -- 兜底秒步长
        if step > 1 then step = step / 1000 end
        if step <= 0 or step > 0.25 then step = 1 / 60 end
        clock = (tonumber(__MCF_SCOPE.WB.glintClock) or 0) + step
    end
    __MCF_SCOPE.WB.glintClock = clock
    __MCF_SCOPE.WB.glintCounter = clock * 60
-- 右键拖动：Shift = 平分；否则 = 逐格放 1 个（每帧按当前 Shift 现判）
    if __MCF_SCOPE.WB.rightHeld then
        local actor = __MCF_SCOPE.WB.actor
        if actor ~= nil then
            local mx, my = nil, nil
            if type(GetMousePos) == "function" then
                local ok, pos = MCF_Invoke(GetMousePos)
                if ok and type(pos) == "table" then
                    mx, my = tonumber(pos.x), tonumber(pos.y)
                end
            end
            if mx ~= nil then
                RightDragAt(actor, mx, my, false)
            end
        end
    end
    -- [Codex 2026-11-20] Rebalance only during a left-drag session.
    if __MCF_SCOPE.WB.leftHeld and __MCF_SCOPE.WB.splitPressPending then
        local SE = SplitEngine()
        local st = SE and SE.UI and SE.UI.splitSession
        if st and type(GetMousePos) == "function" then
            local ok, pos = MCF_Invoke(GetMousePos)
            if ok and type(pos) == "table" then SE.SplitHover(st.handler, tonumber(pos.x), tonumber(pos.y)) end
        end
    end
-- Shift+左键按住拖动：滑过的格子逐格批量转移（每帧现查 Shift，松开即暂停）
    if __MCF_SCOPE.WB.leftHeld and type(__MCF_SCOPE.WB.shiftDrag) == "table" then
        local mx, my = nil, nil
        if type(GetMousePos) == "function" then
            local ok, pos = MCF_Invoke(GetMousePos)
            if ok and type(pos) == "table" then
                mx, my = tonumber(pos.x), tonumber(pos.y)
            end
        end
        if mx ~= nil then
-- shiftDown 由调用方传入；老调用点不传时退回 WB.ShiftHeld()（鼠标事件刷新）
            local shiftNow = shiftDown == true or (shiftDown == nil and __MCF_SCOPE.WB.ShiftHeld())
            if shiftNow and __MCF_SCOPE.WB.actor ~= nil then
                if WBShiftDragSweep(__MCF_SCOPE.WB.actor, mx, my) then __MCF_SCOPE.WB.Refresh() end
            end
-- 轨迹终点每帧都要更新：Shift 松开再按回时不会从旧位置拉直线
            __MCF_SCOPE.WB.shiftDrag.mx, __MCF_SCOPE.WB.shiftDrag.my = mx, my
        end
    end
    __MCF_SCOPE.WB.Refresh()
    __MCF_SCOPE.WB.UpdateHover()
    __MCF_SCOPE.WB.UpdateCursor()
    __MCF_SCOPE.WB.UpdateTooltip()
end
-- 收起悬停提示框（关面板 / 换局时调，别让提示框留在屏幕上）
function __MCF_SCOPE.WB.HideTooltip()
    local UI_SCOPE = MCFModules.inventory_ui
    if type(UI_SCOPE) == "table" and type(UI_SCOPE.HideTooltip) == "function" then
        __MCF_SCOPE.WithScreen(function()
            MCF_Invoke(UI_SCOPE.HideTooltip)
        end)
    end
end
function __MCF_SCOPE.WB.Reset()
-- 换局 / 引擎自己清控件时不会走 Destroy，值缓存要手工作废
    __MCF_SCOPE.ResetSetterCache()
    __MCF_SCOPE.WB.visible = false
    __MCF_SCOPE.WB.built = false
    __MCF_SCOPE.WB.cell = nil
    __MCF_SCOPE.WB.cells = {}
    __MCF_SCOPE.WB.cursor = nil
    __MCF_SCOPE.WB.matched = nil
    __MCF_SCOPE.WB.signature = ""
    __MCF_SCOPE.WB.status = ""
    __MCF_SCOPE.WB.actor = nil
    __MCF_SCOPE.WB.actorId = nil
    __MCF_SCOPE.WB.playerKey = nil
    __MCF_SCOPE.WB.paintDone = nil
    __MCF_SCOPE.WB.rightHeld = false
    __MCF_SCOPE.WB.rightPressAt = nil
    __MCF_SCOPE.WB.splitCommitted = false
    __MCF_SCOPE.WB.splitStart = nil
    __MCF_SCOPE.WB.splitPressPending = false
-- 拖动周期状态一并清：面板关了"左键还按着"不应影响下一次打开
    __MCF_SCOPE.WB.leftHeld = false
    __MCF_SCOPE.WB.shiftDrag = nil
    __MCF_SCOPE.WB.shiftDown = false
    __MCF_SCOPE.spriteCache = {}
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
    __MCF_SCOPE.WB.HideTooltip()
-- 光标物品控件也一起清（根级控件，不随 ROOT 一起删）
    __MCF_SCOPE.WithScreen(function()
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
    end)
end
