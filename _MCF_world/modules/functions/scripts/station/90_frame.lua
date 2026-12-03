-- 90_frame.lua —— 自 station.lua 拆出（原 3679-4240 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local CLOSE = E.CLOSE
local CLOSE_BAG_TRIES = E.CLOSE_BAG_TRIES
local CRAFT_BTN = E.CRAFT_BTN
local CURSOR_CNT = E.CURSOR_CNT
local CURSOR_CTL = E.CURSOR_CTL
local ClearShopHand = E.ClearShopHand
local CursorMirror = E.CursorMirror
local CursorPlayersCall = E.CursorPlayersCall
local DeleteOne = E.DeleteOne
local Exists = E.Exists
local FlushCursorReturn = E.FlushCursorReturn
local FlushTakeGuards = E.FlushTakeGuards
local INV_COLS = E.INV_COLS
local INV_ROWS = E.INV_ROWS
local INV_TOTAL = E.INV_TOTAL
local LOAD_FUEL = E.LOAD_FUEL
local LOAD_INPUT = E.LOAD_INPUT
local MousePos = E.MousePos
local MoveContainerToBag = E.MoveContainerToBag
local NEXT = E.NEXT
local PREV = E.PREV
local ResetSetterCache = E.ResetSetterCache
local RestoreToSource = E.RestoreToSource
local RowsPerPage = E.RowsPerPage
local ST = E.ST
local STLog = E.STLog
local SetUIStateOpen = E.SetUIStateOpen
local SplitBegin = E.SplitBegin
local SplitHover = E.SplitHover
local SplitRelease = E.SplitRelease
local SplitTargetAt = E.SplitTargetAt
local TAKE_OUTPUT = E.TAKE_OUTPUT
local ValidateChests = E.ValidateChests
-- 以下为原 station.lua 原文（未改动，除标注处）
function ST.OnMouse(key, down)
    if down ~= true then
-- 鼠标松开才允许下一次商店购买（按住右键时引擎会连发 down）
        if key == "mouse left" or key == "mouse right" then
            ST.shopPressKey = nil
        end
        -- [Codex 2026-11-20] Left drag distributes evenly; right drag places singles.
        if key == "mouse left" then
-- 松开右键：平分会话最终结算（拖动中已经在每帧重分并刷新了界面）
            local mx, my = MousePos()
            local committed = SplitRelease(mx, my)
            local pending = ST.splitPressPending == true
            ST.splitPressPending = false
            ST.leftHeld = false
-- 一格都没分出去 = 这一整次就是一次普通右键：补上原来的单击语义
            if pending and committed < 1 and ST.visible and Exists() then
                local start = ST.splitStart
                local chestIndex = type(start) == "string" and tonumber(start:match("^chest(%d+)$")) or nil
                if chestIndex ~= nil then
                    if ST.ChestClick(chestIndex, false) then ST.Refresh() end
                elseif type(start) == "string" and start:match("^furnace:") then
                    if ST.FurnaceClick(start:match("^furnace:(.+)$"), false) then ST.Refresh() end
                else
                    local bagSlot = type(start) == "string" and tonumber(start:match("^bag(%d+)$")) or nil
                    if bagSlot ~= nil then
                        if ST.BagClick(bagSlot, false) then ST.Refresh() end
                    end
                end
            end
            ST.splitStart = nil
        elseif key == "mouse right" then
            ST.rightHeld = false
            ST.rightDone = nil
            ST.rightPaint = nil -- [Codex 2026-11-20]
        end
-- 松开：结束 Shift 拖动，但仍然吞掉
        if key == "mouse left" then
            ST.leftHeld = false
            ST.dragMode = nil
            ST.dragDone = nil
            ST.downRegion = nil
-- ★ 轨迹插值起点必须一起清：它只在"本次拖动"内有意义。残留会让下一次拖动的
-- 第一帧从上次松手的位置拉出一条直线，把线上从未悬停过的格子全部搬走。
            ST.dragMx, ST.dragMy = nil, nil
-- Shift 批量转移拖动会话一并结束：visited 是"本次拖动"的局部状态
            ST.shiftDrag = nil
        end
        if not ST.visible or not Exists() then return false end
        return true
    end
    if not ST.visible or not Exists() then return false end
    if ST.kind ~= "furnace" and ST.kind ~= "chest" and ST.kind ~= "shop"
        and ST.kind ~= "ench" then
        return false
    end
    local mx, my = MousePos()
    if mx == nil then return true end
    local right = (key == "mouse right")
    -- 附魔台 / 铁砧：容器格交给 87_ench 的格子适配，背包格沿用下面那条通用逻辑。
    -- 光标交换 / Shift 转移 / 右键平分 / 双击并组全部是同一份实现，本分支只做分派。
    if ST.kind == "ench" then
        if ST.shopPressKey ~= key then
            ST.shopPressKey = key
            local shift = (type(ST.shiftHeld) == "function") and ST.shiftHeld() or false
            local enchKey = ST.EnchSlotAt(mx, my)
            if enchKey ~= nil then
                if key == "mouse left" then ST.leftHeld = true end
                if shift then
                    ST.EnchShiftClick(enchKey, right)
                else
                    ST.EnchClick(enchKey, right)
                end
                -- Shift 拖动批量取回：方向锁定为"容器 -> 背包"
                if key == "mouse left" and shift and ST.cursor == nil then
                    ST.shiftDrag = { visited = { ["e" .. enchKey] = true }, mx = mx, my = my }
                    ST.downRegion = "take"
                end
                return true
            end
            local invSlot = ST.InvSlotAt(mx, my)
            if invSlot ~= nil then
                if key == "mouse left" then ST.leftHeld = true end
                if shift and ST.cursor == nil then
-- 需求 2026-12-01：附魔台 / 铁砧面板里 Shift+点击背包格必须"塞进台面格"。
-- 原来调的 BagQuickMove 是商店/箱子那套"主栏 <-> 快捷栏"，在台面面板里等于空操作。
                    if type(ST.EnchStoreFromBag) == "function" then
                        ST.EnchStoreFromBag(invSlot, right)
                    else
                        ST.BagQuickMove(invSlot, right)
                    end
                    -- Shift 拖动批量放入：方向锁定为"背包 -> 容器格"
                    if key == "mouse left" then
                        ST.shiftDrag = { visited = { [invSlot] = true }, mx = mx, my = my }
                        ST.downRegion = "store"
                    end
                else
                    ST.BagClick(invSlot, right)
                end
                ST.EnchRefresh()
                return true
            end
        end
        return true
    end
    -- [Codex 2026-11-20] Handle double-click before single-click or drag changes slots.
    if key == "mouse left" and not ST.leftHeld and ST.shopPressKey ~= key then
        local shift = type(ST.shiftHeld) == "function" and ST.shiftHeld() or false
        local target = type(SplitTargetAt) == "function" and SplitTargetAt(mx, my) or nil
        if ST.kind == "furnace" and target == nil then
            local field = ST.FurnaceSlotAt(mx, my)
            if field == "output" then
                local state = ST.FurnaceState(true)
                target = {key = "furnace:output", get = function() return state and state.output end}
            end
        end
        local entry = target and target.get() or nil
        local now = type(GetRealTime) == "function" and tonumber(GetRealTime()) or nil
        local last = ST.mcfLastClick
        local doubled = now and last and target and last.key == target.key
            and now >= last.time and now - last.time <= 0.3
        if doubled and shift and ST.kind == "chest" and type(ST.cursor) == "table" and last.item then
            ST.mcfLastClick = nil
            ST.leftHeld = true; ST.shopPressKey = key
            ST.StoreMatchingBag(last.item)
            ST.Refresh()
            return true
        elseif doubled and not shift and last.empty and type(ST.cursor) == "table"
            and ST.cursor.item == last.item then
            ST.mcfLastClick = nil
            ST.leftHeld = true; ST.shopPressKey = key
            ST.CollectCursorMatching()
            ST.Refresh()
            return true
        end
        ST.mcfLastClick = target and now and {
            key = target.key, time = now, item = type(entry) == "table" and entry.item or nil,
            empty = ST.cursor == nil,
        } or nil
    end
-- 商店：格子区只认"点一下就买"；面板下方的玩家物品栏和箱子面板同一套操作
-- （拿起 / 放下 / 右键分组 / Shift+点击快移），不再整块吞掉。
-- ★ 购买只认"按下沿"：引擎按住鼠标会连发 down，不去重会连续扣等级。
    if ST.kind == "shop" then
        local shopIndex = ST.ChestSlotAt(mx, my)
        if shopIndex ~= nil then
            if ST.shopPressKey ~= key then
                ST.shopPressKey = key
                if ST.ShopClick(shopIndex) then ST.Refresh() end
            end
            return true
        end
        local invSlot = ST.InvSlotAt(mx, my)
        if invSlot ~= nil then
-- ★ 引擎按住鼠标会连发 down：只认"按下沿"，否则左键拿起/放下会来回横跳、
-- 右键取半会一口气把整摞吸到光标上。松开时（函数开头的 up 分支）清掉。
            if ST.shopPressKey ~= key then
                ST.shopPressKey = key
                local shiftNow = (type(ST.shiftHeld) == "function") and ST.shiftHeld() or false
                -- [Codex 2026-11-20] The shop's bag uses the same drag rules.
                if key == "mouse left" then
                    ST.leftHeld = true
                    if not shiftNow and type(ST.cursor) == "table"
                        and (tonumber(ST.cursor.count) or 0) >= 2
                        and SplitBegin("bag" .. tostring(invSlot), true) then
                        ST.splitStart = "bag" .. tostring(invSlot)
                        ST.splitPressPending = true
                        return true
                    end
                elseif right then
                    ST.rightHeld = true; ST.rightDone = { ["bag" .. tostring(invSlot)] = true }
                    ST.rightPaint = ST.cursor ~= nil -- [Codex 2026-11-20]
                    ST.rightPaintRegion = "bag" .. tostring(invSlot) -- [Codex 2026-11-20]
                end
                if shiftNow and ST.cursor == nil then
-- Shift+点击：背包 <-> 快捷栏 整组快速转移（和背包面板同款语义）
                    ST.BagQuickMove(invSlot, right)
                else
-- 普通点击：拿起背包这一格（空手）/ 把光标上的放回去（手持）
                    ST.BagClick(invSlot, right)
                end
                ST.Refresh()
-- 商店背包区也支持 Shift 拖动：方向由按下那一格在主栏还是快捷栏决定
                if key == "mouse left" and shiftNow and ST.cursor == nil then
                    local mainCount = INV_COLS * INV_ROWS
                    ST.shiftDrag = { visited = { [invSlot] = true }, mx = mx, my = my }
                    if invSlot <= mainCount then
-- 起点在主栏：本次拖动只把主栏格子搬进快捷栏
                        ST.shiftDrag.rangeStart, ST.shiftDrag.rangeEnd = 1, mainCount
                    else
-- 起点在快捷栏：本次拖动只把快捷栏格子搬回主栏
                        ST.shiftDrag.rangeStart, ST.shiftDrag.rangeEnd = mainCount + 1, INV_TOTAL
                    end
                end
            end
            return true
        end
        return true
    end
    if right then
        ST.rightDone = ST.rightDone or {}
        local hit = ST.ChestSlotAt(mx, my)  -- 箱子目标槽位
        local region = hit and ("chest" .. tostring(hit)) or nil  -- 当前鼠标操作区域
        if ST.kind == "furnace" then region = ST.FurnaceSlotAt(mx, my) end
        if region == nil then
            hit = ST.InvSlotAt(mx, my)
            region = hit and ("bag" .. tostring(hit)) or "outside"
        end
        if ST.rightDone[region] then return true end
        ST.rightHeld = true
        ST.rightPaint = ST.cursor ~= nil -- [Codex 2026-11-20]
        ST.rightPaintRegion = region -- [Codex 2026-11-20]
        ST.rightDone[region] = true
-- 箱子：手里有整摞且没按 Shift → 进"平分拖动"，这一下先不放 1 个。
-- 熔炉维持原样（每格放 1 个）：炉子格子少、规则多，平分意义不大。
        local shiftNow = (type(ST.shiftHeld) == "function") and ST.shiftHeld() or false
    elseif key == "mouse left" and ST.leftHeld then
        return true
    end
    local shift = (type(ST.shiftHeld) == "function") and ST.shiftHeld() or false
-- 左键按下：开始一个新的拖动周期
    if key == "mouse left" then
        ST.leftHeld = true
        ST.dragMode = nil
        ST.dragDone = {}
        ST.downRegion = nil
-- 新一次拖动：插值起点归零，本帧只认当前鼠标所在格
        ST.dragMx, ST.dragMy = nil, nil
        if ST.kind == "chest" then
            if ST.ChestSlotAt(mx, my) ~= nil then
                ST.downRegion = "take"
            elseif ST.InvSlotAt(mx, my) ~= nil then
                ST.downRegion = "store"
            end
        elseif ST.kind == "furnace" then
            if ST.FurnaceSlotAt(mx, my) ~= nil then
                ST.downRegion = "take"
            elseif ST.InvSlotAt(mx, my) ~= nil then
                ST.downRegion = "store"
            end
        end
-- Shift+左键空手按下：登记"批量转移拖动"会话（滑过的格子每帧补搬）。
-- 按下那一格的转移由下面的 Shift+点击路径完成，这里只把它标进 visited。
        if shift and ST.cursor == nil and ST.downRegion ~= nil then
            ST.shiftDrag = { visited = {}, mx = mx, my = my }
            if ST.downRegion == "take" then
                if ST.kind == "chest" then
                    local ci = ST.ChestSlotAt(mx, my)
                    if ci ~= nil then ST.shiftDrag.visited["c" .. tostring(ci)] = true end
                elseif ST.kind == "furnace" then
                    local f = ST.FurnaceSlotAt(mx, my)
                    if f ~= nil then ST.shiftDrag.visited["f" .. tostring(f)] = true end
                end
            else
                local bi = ST.InvSlotAt(mx, my)
                if bi ~= nil then ST.shiftDrag.visited[bi] = true end
            end
        end
        -- [Codex 2026-11-20] Defer a held-stack chest click until drag or release.
        if not shift and type(ST.cursor) == "table"
            and (tonumber(ST.cursor.count) or 0) >= 2 then
            local target = type(SplitTargetAt) == "function" and SplitTargetAt(mx, my) or nil
            local start = target and target.key or nil
            if start and SplitBegin(start, true) then
                ST.splitStart = start
                ST.splitPressPending = true
                return true
            end
        end
    end
-- 箱子：和背包面板一样的操作（鼠标拿起 / 放下 / 右键分组）
    ST.dragDone = ST.dragDone or {}
    if ST.kind == "chest" then
        local shift = (type(ST.shiftHeld) == "function") and ST.shiftHeld() or false
        local chestIndex = ST.ChestSlotAt(mx, my)
        if chestIndex ~= nil then
            if shift then
                ST.TakeChestSlot(chestIndex, right)
            else
                ST.ChestClick(chestIndex, right)
            end
            ST.dragMode = "take"
            ST.dragDone[chestIndex] = true   -- 右键点击时没有上面的左键初始化
            ST.Refresh()
            return true
        end
        local invSlot = ST.InvSlotAt(mx, my)
        if invSlot ~= nil then
            if shift then
-- Shift+左键：背包这一格整摞（右键一个）直接塞进箱子
                local moved = ST.StoreChest(invSlot, right)
                if moved > 0 then
                    ST.dragMode = "store"
                    ST.dragDone[invSlot] = true
                end
            else
-- 普通点击：拿起背包这一格（空手）/ 把光标上的放回去（手持）
                ST.BagClick(invSlot, right)
                ST.dragMode = "store"
                ST.dragDone[invSlot] = true
            end
            ST.Refresh()
            return true
        end
        return true
    end
-- 熔炉三个格子：和箱子一致 —— 鼠标拿起 / 放下 / 右键分组
-- Shift+点击 = 整摞（右键一半）快速转移：炉子格 -> 背包
    local field = ST.FurnaceSlotAt(mx, my)
    if field ~= nil then
        if shift then
            ST.FurnaceShiftTake(field, right)
        else
            ST.FurnaceClick(field, right)
        end
        ST.dragMode = "take"
        ST.dragDone[field] = true
        ST.Refresh()
        return true
    end
-- 玩家物品栏：普通点击 = 光标拿起/放下；Shift+点击 = 直接塞进对应炉子格
-- （能烧的进原料格，燃料进燃料格；右键只塞一半）
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then
        if shift then
            local entry = B.InventorySlot(slot)
            local want = nil
            if entry ~= nil then
                want = entry.count
                if right then want = math.max(1, math.ceil(entry.count / 2)) end
            end
            ST.ClickInventorySlot(slot, want)
        else
            ST.BagClick(slot, right)
        end
        ST.dragMode = "store"
        ST.dragDone[slot] = true
        ST.Refresh()
        return true
    end
    return true
end
function ST.OnControlActivated(name)
    if not ST.visible or type(name) ~= "string" then return false end
    if name == CLOSE
        or (type(ST.EnchIsCloseControl) == "function" and ST.EnchIsCloseControl(name)) then
        ST.Close()
        return true
    end
    if name == PREV then
        ST.page = ST.page - 1
        if ST.page < 1 then ST.page = 1 end
        ST.Build()
        return true
    end
    if name == NEXT then
        local list = ST.List()
        local pages = math.max(1, math.ceil(#list / RowsPerPage()))
        ST.page = ST.page + 1
        if ST.page > pages then ST.page = pages end
        ST.Build()
        return true
    end
    if name == CRAFT_BTN then
        ST.CraftSelected()
        return true
    end
    if name == LOAD_INPUT then
        ST.LoadInput()
        return true
    end
    if name == LOAD_FUEL then
        ST.LoadFuel()
        return true
    end
    if name == TAKE_OUTPUT then
        ST.TakeOutput()
        return true
    end
    local index = tonumber(string.match(name, "^MCFF_STATION_ROW_(%d+)$"))
    if index ~= nil then
        local rows = RowsPerPage()
        local target = (ST.page - 1) * rows + index
        local list = ST.List()
        if target >= 1 and target <= #list then
            ST.selected = target
            ST.Build()
        end
        return true
    end
    return false
end
-- 生命周期
-- Shift 拖动：这一格到底"搬动了没有"
-- ★ 各条路径的返回值不统一：箱子取物返回 true/false，而
-- StoreChest / FurnaceShiftTake 返回**搬动的数量**（number）。
-- 以前这里只认 `== true`，于是"背包 -> 箱子"这条路上每次搬完
-- 都不会重画界面，只能等每 15 帧那次兜底刷新 —— 表现就是
-- Shift 拖动往箱子里塞东西时画面一顿一顿的
local function DidMove(v)
    if v == true then return true end
    return (type(v) == "number") and v > 0
end
-- 快速滑动补搬：引擎只在按下 / 松开时发鼠标事件，拖动中间没有回调，
-- 只能每帧补搬；而一帧里鼠标可能跨过好几个格子，只处理"当前正下方
-- 那一格"会漏掉中间经过的格子。这里沿上一帧 -> 这一帧的轨迹采样，
-- 把扫过的格子依次补上（每格仍然只搬一次，靠 ST.dragDone 去重）。
local DRAG_SAMPLES = 20
-- 一帧最多真正搬动几格：滑动再快也不会一帧里打出一长串跨模组调用
-- （那会让这一帧突然变卡）；没搬完的部分由拖动指针带到下一帧继续补齐。
local DRAG_MOVE_BUDGET = 4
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
    local n = math.ceil(dist / 6)     -- 约每 6 像素采一个点，不会跨过格子
    if n < 1 then n = 1 elseif n > DRAG_SAMPLES then n = DRAG_SAMPLES end
    for i = 1, n do
        local t = i / n
        fn(x0 + dx * t, y0 + dy * t)
    end
end
-- Shift 批量转移拖动：沿轨迹采样，把扫过的格子逐格搬（方向由拖动起点锁定）
local function STShiftDragSweep(mx, my)
    local sd = ST.shiftDrag
    if type(sd) ~= "table" or type(sd.visited) ~= "table" then return end
    local moved = false
-- 预算按"尝试"计：搬不动的格子也标记 visited，不会每帧空转重试
    local budget = DRAG_MOVE_BUDGET
    ForEachSweptPoint(sd.mx, sd.my, mx, my, function(sx, sy)
        if budget <= 0 then return end
-- 容器格（取方向）：箱子格 / 熔炉三格 / 附魔台与铁砧的格子 -> 背包
        if ST.downRegion == "take" then
            if ST.kind == "chest" then
                local ci = ST.ChestSlotAt(sx, sy)
                if ci ~= nil and sd.visited["c" .. tostring(ci)] ~= true then
                    sd.visited["c" .. tostring(ci)] = true
                    budget = budget - 1
                    moved = DidMove(ST.TakeChestSlot(ci, false)) or moved
                end
            elseif ST.kind == "furnace" then
                local f = ST.FurnaceSlotAt(sx, sy)
                if f ~= nil and sd.visited["f" .. tostring(f)] ~= true then
                    sd.visited["f" .. tostring(f)] = true
                    budget = budget - 1
                    moved = DidMove(ST.FurnaceShiftTake(f, false)) or moved
                end
            elseif ST.kind == "ench" and type(ST.EnchShiftClick) == "function" then
                local ek = ST.EnchSlotAt(sx, sy)
                if ek ~= nil and sd.visited["e" .. tostring(ek)] ~= true then
                    sd.visited["e" .. tostring(ek)] = true
                    budget = budget - 1
                    moved = DidMove(ST.EnchShiftClick(ek, false)) or moved
                end
            end
        end
-- 背包格：存方向（背包 -> 箱子 / 熔炉）；商店背包区 = 主栏 <-> 快捷栏
        local bi = ST.InvSlotAt(sx, sy)
        if bi == nil then return end
        if ST.kind == "shop" then
            if bi >= sd.rangeStart and bi <= sd.rangeEnd and sd.visited[bi] ~= true then
                sd.visited[bi] = true
                budget = budget - 1
                moved = DidMove(ST.BagQuickMove(bi, false)) or moved
            end
        elseif ST.downRegion == "store" and sd.visited[bi] ~= true then
            sd.visited[bi] = true
            budget = budget - 1
            if ST.kind == "furnace" then
-- 熔炉：整摞塞进去（能烧的进原料格，燃料进燃料格）
                local entry = B.InventorySlot(bi)
                local want = entry ~= nil and entry.count or nil
                moved = DidMove(ST.ClickInventorySlot(bi, want)) or moved
            elseif ST.kind == "ench" and type(ST.EnchStoreFromBag) == "function" then
-- 需求 2026-12-01：附魔台 / 铁砧面板的 Shift 拖动批量放入（StoreChest 在这里会
-- 按箱子坐标去建记录，方向完全错）
                moved = DidMove(ST.EnchStoreFromBag(bi, false)) or moved
            else
                moved = DidMove(ST.StoreChest(bi, false)) or moved
            end
        end
    end)
    if moved then ST.Refresh() end
end
-- 显示帧：面板开着时定期刷新（背包数量 / 熔炉进度会变）
function ST.OnFrame(timeDelta)
    if ST.visible and ST.kind == "ench" then ST.EnchPaint() end
    ST.frame = (tonumber(ST.frame) or 0) + 1  -- 旧存档/热重载可能留下 nil，先兜底再自增
    if not ST.visible then return end
-- 容器里的附魔遮罩：按真实时间推进换帧，和快捷栏 / 背包同一速度
    if type(ST.EnchGlintTick) == "function" then
        ST.EnchGlintTick(timeDelta)
    end
-- 光标渲染：跟鼠标走（，面板根级控件 + 数量角标）
    CursorVisualUpdate()
-- 附魔台三档按钮：悬停换图要即时，不能等 15 帧兜底
    if ST.kind == "ench" and type(ST.EnchHoverSync) == "function" then ST.EnchHoverSync() end
-- 按住右键的拖动（起 MC 语义）：
-- · 手上拿着东西 -> 拖过箱子格 / 熔炉原料·燃料格，每格放 1 个（原版行为）
    -- [Codex 2026-11-20] Only a drag begun with a held stack places items.
    if ST.rightHeld == true and ST.rightPaint == true and ST.cursor ~= nil then
        local mx, my = MousePos()
        if mx ~= nil then
            if ST.cursor ~= nil then
-- 手持拖动：每经过一个新格子放 1 个（箱子格 / 背包格都放，MC 同款）
                local hitChest = (ST.kind == "chest") and ST.ChestSlotAt(mx, my) or nil
                local hitBag = ST.InvSlotAt(mx, my)
                local hitField = (ST.kind == "furnace") and ST.FurnaceSlotAt(mx, my) or nil
                local region = nil
                if hitChest ~= nil then
                    region = "chest" .. tostring(hitChest)
                elseif hitBag ~= nil then
                    region = "bag" .. tostring(hitBag)
                elseif hitField ~= nil then
                    region = tostring(hitField)
                end
                if region ~= ST.rightPaintRegion then
                    ST.rightDone = nil
                    ST.rightPaintRegion = region -- [Codex 2026-11-20]
                end
                if region ~= nil then
                    ST.rightDone = ST.rightDone or {}
                    if not ST.rightDone[region] then
                        ST.rightDone[region] = true
                        local changed = false
                        if hitChest ~= nil then
-- 手持右键拖过箱子格：每格放 1 个
                            changed = ST.ChestClick(hitChest, true)
                        elseif hitBag ~= nil then
-- 手持右键拖过背包格：每格放回 1 个
                            changed = ST.BagClick(hitBag, true)
                        elseif hitField ~= nil then
                            changed = ST.FurnaceClick(hitField, true)
                        end
                        if changed then ST.Refresh() end
                    end
                end
            end
        end
    end
    -- [Codex 2026-11-20] Advance chest left-drag splitting while held.
    if ST.leftHeld == true and type(ST.splitSession) == "table" then
        local mx, my = MousePos()
        if mx ~= nil then SplitHover(mx, my) end
    end
-- Shift+左键按住拖动：滑过的格子逐格批量转移（每帧现查 Shift，松开即暂停）
    if ST.leftHeld == true and type(ST.shiftDrag) == "table" then
        local mx, my = MousePos()
        if mx ~= nil then
            if ST.shiftHeld() then STShiftDragSweep(mx, my) end
-- 轨迹终点每帧都要更新：Shift 松开再按回时不会从旧位置拉直线
            ST.shiftDrag.mx, ST.shiftDrag.my = mx, my
        end
    end
    if ST.frame % 15 == 0 then
        ST.Refresh()
    end
-- 面板悬停提示框（箱子 / 熔炉 / 商店 / 面板下方的玩家物品栏）：
-- 面板是 _MCF_world 自己的控件，_MCF 那边的背包 tooltip 够不到，
-- 这里每帧跟着鼠标画（只在换格 / 内容变化时才重建控件）
    ST.SlotTipFrame()
-- 悬停白框（与背包同款观感）：跟在提示框后面每帧驱动（独立控件，互不影响）
    ST.SlotHoverFrame()
end
-- 物理帧兜底：把"关面板时没送进背包"的物品继续送（进包 -> 丢地上 -> 退回原格）
local function FlushCloseBag(frame)
    local queue = ST.closeBag
    if type(queue) ~= "table" then return end
    if #queue == 0 then
        ST.closeBag = nil
        return
    end
    local index = 1
    while index <= #queue do
        local box = queue[index]
        local n = math.floor(tonumber(box.count) or 0)
        if n <= 0 then
            table.remove(queue, index)
        else
            box.tries = (tonumber(box.tries) or 0) + 1
-- 需求 2026-11-22：重试进包同样带上原耐久（关面板兜底路径的工具不回满）
            local moved, added, dropped = MoveContainerToBag(box.item, n, box.refundKey, box.dur, box.ench)
            if moved > 0 then
                box.count = n - moved
                STLog("close-bag retry item=" .. tostring(box.item) .. " left=" .. tostring(box.count)
                    .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped)
                    .. " try=" .. tostring(box.tries))
            end
            if box.count <= 0 then
                table.remove(queue, index)
            elseif box.tries > CLOSE_BAG_TRIES then
                table.remove(queue, index)
                local left = box.count
                local restored = RestoreToSource(box, box.item, left)  -- 最后一招 1：放回原容器格
                if not restored and box.col ~= nil and box.row ~= nil then
                    local wx, wy = B.WorldFromCell(box.col, box.row)
                    if wx ~= nil and wy ~= nil then
                        local key = box.refundKey or StationNextTakeKey("closebag", box.item)
                        restored = B.DropItemLocal(box.item, left, wx, wy, key, 0, box.dur, box.ench)
                    end
                end
                if not restored then
-- 最后一招 3：再要一次玩家模块的"进包 / 装不下丢脚下"
-- （容器格已经关了，退回原格也可能失败；这一步不依赖容器坐标）
                    local moved3 = MoveContainerToBag(box.item, left, box.refundKey, box.dur, box.ench)
                    if moved3 > 0 then
                        left = left - moved3
                        restored = left <= 0
                    end
                end
                STLog("close-bag give-up item=" .. tostring(box.item) .. " n=" .. tostring(left)
                    .. " restored=" .. tostring(restored))
                if not restored then
                    STLog("close-bag LOST item=" .. tostring(box.item) .. " n=" .. tostring(left))
                end
            else
                index = index + 1
            end
        end
    end
end
-- 物理帧：推进炉子；顺便处理“背包打开了 / 人物没了”时自动关闭
function ST.Update(frame)
    ST.frame = frame or ST.frame  -- 取物护栏/延迟流程要用当前物理帧
    -- 新开局第一帧：所有队伍的附魔种子一次性定下来（各端同序取同步随机，结果一致）
    if ST.EnchPrepare then ST.EnchPrepare(); ST.EnchFlushBroken() end
    if MCFContainerSync then MCFContainerSync.RestoreExperienceOrbs(frame or 0) end
    ST.ProcessPending()
    MCF_Invoke(ST.FlushDropHovered) -- 处理本机排队的容器丢弃
-- 商店购买 / 关闭：按键回调里只排队，物理帧里交给 _MCF 自己的广播入口
-- （跨模组 SendScriptEvent 从 _MCF_world 发不到 _mcf，必须由 _MCF 转发）。
    if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
        local queue = ST.shopBuyQueue
        if type(queue) == "table" and #queue > 0 then
            ST.shopBuyQueue = nil
            for i = 1, #queue do
                local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
                    "mcf_bw_buy_request", { queue[i] }, nil)
                STLog("shop-buy-request " .. tostring(queue[i])
                    .. " ok=" .. tostring(ok) .. " ret=" .. tostring(ret))
            end
        end
        if type(ST.shopClosePending) == "table" then
            local pending = ST.shopClosePending
            pending.tries = (tonumber(pending.tries) or 0) + 1
            local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
                "mcf_bw_close_request", { pending.pid }, nil)
            STLog("shop-close-request pid=" .. tostring(pending.pid)
                .. " ok=" .. tostring(ok) .. " ret=" .. tostring(ret)
                .. " try=" .. tostring(pending.tries))
            if (ok == true and ret == true) or pending.tries >= 3 then
                ST.shopClosePending = nil
            end
        end
    end
-- 关闭面板的跨模组通知在按键回调里可能整个丢掉：物理帧里补发两遍（幂等）。
-- mcf_players_station_cursor_close 只清代理与 cursors.ch，多调几次没有副作用。
    local pendingClose = ST.pendingCursorClose
    if type(pendingClose) == "table" then
        pendingClose.tries = (tonumber(pendingClose.tries) or 0) + 1
        CursorPlayersCall("mcf_players_station_cursor_close", { pendingClose.pid })
-- 镜头状态同样补发：只在面板确实没开时发，避免把刚打开的工作台/合成台镜头又解锁
        if not ST.visible then SetUIStateOpen("station", false) end
        if pendingClose.tries >= 3 then ST.pendingCursorClose = nil end
    end
-- 关闭界面时拿着的物品在这里归还（背包 -> 脚下）。必须放在 visible 提前返回之前：
-- 关面板的那一帧 ST.visible 已经是 false 了。
    local okReturn, returnErr = MCF_Invoke(FlushCursorReturn, frame or 0)
    if not okReturn then STLog("return-cursor failed: " .. tostring(returnErr)) end
    local okCloseBag, closeBagErr = MCF_Invoke(FlushCloseBag, frame or 0)
    if not okCloseBag then STLog("close-bag flush failed: " .. tostring(closeBagErr)) end
    local okGuard, guardErr = MCF_Invoke(FlushTakeGuards, frame or 0)
    if not okGuard then STLog("take-guard failed: " .. tostring(guardErr)) end
    ST.TickFurnaces(frame or 0)
-- 附魔台 / 铁砧：结算请求与关闭归还都排在物理帧（跨模组扣经验不能在按键回调里做）
    if type(ST.EnchFlushQueue) == "function" then
        local okEnch, enchErr = MCF_Invoke(ST.EnchFlushQueue)
        if not okEnch then STLog("ench-queue failed: " .. tostring(enchErr)) end
    end
    if type(ST.EnchFlushClose) == "function" then
        local okClose2, closeErr2 = MCF_Invoke(ST.EnchFlushClose)
        if not okClose2 then STLog("ench-close failed: " .. tostring(closeErr2)) end
    end
    if type(ST.EnchFlushOrders) == "function" then
        local okOrder, orderErr = MCF_Invoke(ST.EnchFlushOrders)
        if not okOrder then STLog("ench-order failed: " .. tostring(orderErr)) end
    end
    if type(ST.EnchFlushDeliver) == "function" then
        local okDeliver, deliverErr = MCF_Invoke(ST.EnchFlushDeliver)
        if not okDeliver then STLog("ench-deliver failed: " .. tostring(deliverErr)) end
    end
    if ST.kind == "ench" and frame % 5 == 0 and type(ST.EnchPullLevel) == "function" then
        MCF_Invoke(ST.EnchPullLevel)
    end
-- 酿造台：和熔炉同一条物理帧路径（世界侧权威推进，面板没开也酿）
    if type(ST.TickBrew) == "function" then
        local okBrew, brewErr = MCF_Invoke(ST.TickBrew, frame or 0)
        if not okBrew then STLog("brew tick failed: " .. tostring(brewErr)) end
    end
-- 箱子没有每帧逻辑，只在低频节拍做一次"方块还在不在"的自愈。
-- 不能放进 TickFurnaces：那里没有炉子数据会提前 return。
    if (frame or 0) % 50 == 0 and type(data) == "table" then
        ValidateChests()
    end
    if not ST.visible then return end
-- 商店：物理帧里登记光标代理（恢复上次残留手持），随后把手持退回背包 ——
-- 商店格是虚拟商品，不允许出现"拿起来"的状态。
    if ST.shopInit == true then
        ST.shopInit = nil
        if ST.kind == "shop" then
            MCFStationCursorOpen()
            ST.shopClearHand = true
        end
    end
    if ST.shopClearHand == true then
        ST.shopClearHand = nil
        if ST.kind == "shop" then
            ClearShopHand()
            ST.Refresh()
        end
    end
    if (frame or 0) % 25 == 0 then
        if B.InventoryVisible() or B.PlayerId() == nil then
            ST.Close()
        end
    end
end
function ST.Reset()
-- 换局：控件由引擎自己清了，这里不走 Destroy，值缓存必须手工作废
    ResetSetterCache()
    ST.visible = false
    ST.rightHeld = false
    ST.rightDone = nil
    ST.splitSession = nil
    ST.splitPressPending = false
-- 拖动周期状态一并清：面板关了"左键还按着"不应影响下一次打开
    ST.leftHeld = false
    ST.dragMode = nil
    ST.dragDone = nil
    ST.downRegion = nil
    ST.shiftDrag = nil
    ST.built = false
    ST.kind = nil
    ST.cell = nil
    ST.ender = nil
    ST.enchKind = nil
    ST.enchDim = nil
    ST.enchQueue = nil
    ST.enchCloseQueue = nil
    ST.enchBootFrame = nil  -- 新一局重新做一次台面遗留回收
    ST.enchSwept = nil
    ST.enchOrderRetry = nil
    ST.enchOutbox = nil
    ST.enchDelivered = nil
    ST.enchDeliverRx = nil
    ST.enchHoverBtn = nil
    ST.selected = 1
    ST.page = 1
    ST.status = ""
    ST.statusColour = nil
    ST.statusUntil = nil
    ST.shopPressKey = nil
    ST.shopClearHand = nil
    ST.shopInit = nil
    ST.shopBuyQueue = nil
    ST.shopClosePending = nil
    ST.shopItems = nil
    ST.shopLevel = nil
    ST.shopPid = nil
    ST.shopTitle = nil
    ST.pending = nil
    ST.pid = nil
    ST.pendingCursorClose = nil
    ST.tipShown = nil
    ST.tipKey = nil
    ST.tipRetry = nil
-- 提示框内容缓存也要作废：换局 / 换语言后旧文案不能继续用
    if type(ST.ClearTipDataCache) == "function" then ST.ClearTipDataCache() end
    ST.invShown = nil
-- 容器光标一并清（换局不退款：物品随对局重置）
    ST.pendingReturn = nil
    ST.returnQueue = nil
    ST.cursor, ST.dropIntent = nil, nil
    if type(ST.closeBag) == "table" and #ST.closeBag > 0 then
        local pending = ST.closeBag
        ST.closeBag = nil
        for i = 1, #pending do
            local box = pending[i]
            local n = math.floor(tonumber(box.count) or 0)
            if n > 0 and type(box.item) == "string" then
-- 需求 2026-12-01：换局重置的兜底回包也要带耐久 / 词条，否则"手里还拿着附魔剑就重开一局"会洗白
                local moved, added, dropped, unplaced = MoveContainerToBag(box.item, n,
                    box.refundKey or StationNextTakeKey("reset", box.item), box.dur, box.ench)
                if unplaced > 0 then
                    local left = n - moved
                    local wx, wy = B.WorldFromCell(box.col, box.row)
                    local okDrop = B.DropItem(box.item, left, wx, wy,
                        "closebag-reset:" .. tostring(i) .. ":" .. tostring(box.item), box.dur, box.ench)
                    STLog("closebag-reset item=" .. tostring(box.item) .. " n=" .. tostring(n)
                        .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped)
                        .. " fallback=" .. tostring(left) .. " ok=" .. tostring(okDrop))
                end
            end
        end
    else
        ST.closeBag = nil
    end
    CursorMirror("", 0)
    CursorPlayersCall("mcf_players_station_cursor_close", {})
    DeleteOne("", CURSOR_CNT)
    DeleteOne("", CURSOR_CTL)
-- 取物护栏清空：换局后旧容器已经不存在，留着只会空转刷日志
    ST.ResetTakeGuards()  -- 护栏队列属主在 70_cursor：经 ST 清空，不重绑定本地副本
-- 第一帧会直接抛 "attempt to perform arithmetic on field 'frame' (a nil value)"。
    ST.frame = 0
end
