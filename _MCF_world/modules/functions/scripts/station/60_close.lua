-- 60_close.lua —— 自 station.lua 拆出（原 2164-2461 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local AddStack = E.AddStack
local B = E.B
local Config = E.Config
local Craft = E.Craft
local F = E.F
local H = E.H
local ST = E.ST
local STLog = E.STLog
local SelectedRecipe = E.SelectedRecipe
local SetUIStateOpen = E.SetUIStateOpen
local StT = E.StT
local StackCount = E.StackCount
local MoveContainerToBag = function(...) return E.MoveContainerToBag(...) end  -- 晚绑定：定义在 70_cursor.lua
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 关闭面板：手上 / 归还队列里剩下的东西一律 "进背包 -> 装不下丢地上"
local CLOSE_BAG_TRIES = 120
local function BagBoxNow(box)  -- 返回 unplaced = 既没进包也没掉出来的数量
    if type(box) ~= "table" then return 0 end
    local item = box.item
    local n = math.floor(tonumber(box.count) or 0)
    if type(item) ~= "string" or item == "" or n <= 0 then return 0 end
-- 需求 2026-11-22：进包带上原耐久（关面板时手上的工具不回满）
-- 2026-11-30：词条同样要跟着走（手上拿着附魔剑直接关面板，不能洗成干净剑）
    local moved, added, dropped, unplaced = MoveContainerToBag(item, n, box.refundKey, box.dur, box.ench)
    STLog("close-bag item=" .. tostring(item) .. " n=" .. tostring(n)
        .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped)
        .. " moved=" .. tostring(moved) .. " unplaced=" .. tostring(unplaced)
        .. " refund=" .. tostring(box.refundKey))
    return unplaced
end
local function BagHandOnClose()
    local boxes = {}
-- 末影箱复用 chest 面板，但归属的是"个人仓库"而不是坐标箱：
-- 这甲只做日志/退款标记用途，不能让下游按 "H" 去写 data.mcfChests。
    local handKind = nil
    if ST.kind == "chest" then
        handKind = (ST.ender == true) and "E" or "H"
    elseif ST.kind == "furnace" then
        handKind = "F"
    end
    if type(ST.cursor) == "table" and (tonumber(ST.cursor.count) or 0) > 0 then
        boxes[#boxes + 1] = {
            item = ST.cursor.item, count = ST.cursor.count,
            dur = ST.cursor.dur,  -- 需求 2026-11-22：手上的工具进包带原耐久
            ench = ST.cursor.ench,  -- 2026-11-30：手上的词条一起进包
            kind = handKind,
            col = ST.cell and ST.cell.col,
            row = ST.cell and ST.cell.row,
        }
    end
    if type(ST.pendingReturn) == "table" then boxes[#boxes + 1] = ST.pendingReturn end
    if type(ST.returnQueue) == "table" then
        for i = 1, #ST.returnQueue do boxes[#boxes + 1] = ST.returnQueue[i] end
    end
    ST.cursor = nil
    ST.pendingReturn = nil
    ST.returnQueue = nil
-- 同一批退款共用稳定编号：按键回调里跨模组返回丢失、closeBag 再重试时，
-- 玩家模块据此保证同一批物品只入账一次（否则重试 = 第二份）。
    ST.closeSeq = (tonumber(ST.closeSeq) or 0) + 1
    for i = 1, #boxes do
        local box = boxes[i]
        box.refundKey = string.format("cb:%s:%s:%s", tostring(ST.closeSeq), tostring(i),
            tostring(box.item))
        local unplaced = BagBoxNow(box)
        if unplaced > 0 then
            ST.closeBag = ST.closeBag or {}
            ST.closeBag[#ST.closeBag + 1] = {
                item = box.item, count = unplaced, dur = box.dur, kind = box.kind, source = box.source,
                ench = box.ench,
                col = box.col, row = box.row, field = box.field, index = box.index, tries = 0,
                refundKey = box.refundKey,
            }
        end
    end
end
function ST.Close()  -- 关闭容器并清理按键周期
-- 附魔台 / 铁砧：先拆自己的那几个控件并把台面物品登记归还，
-- 再落到下面的通用收尾（光标物品进包 / 镜头解锁）—— 两边共用同一段收尾。
    if ST.kind == "ench" and type(ST.EnchClose) == "function" then
        ST.EnchClose()
    end
-- 调试日志：关的是哪个容器、手下/归还队列里还剩多少，
-- 对照 close-bag item=... 那几行就能确认"拿走的东西到底进没进包"。
    local handCount = 0
    if type(ST.cursor) == "table" then handCount = math.floor(tonumber(ST.cursor.count) or 0) end
    local returnCount = 0
    if type(ST.pendingReturn) == "table" then
        returnCount = math.floor(tonumber(ST.pendingReturn.count) or 0)
    end
    local queueCount = 0
    if type(ST.returnQueue) == "table" then
        for i = 1, #ST.returnQueue do
            queueCount = queueCount + math.floor(tonumber(ST.returnQueue[i].count) or 0)
        end
    end
    STLog("close kind=" .. tostring(ST.kind)
        .. " col=" .. tostring(ST.cell and ST.cell.col)
        .. " row=" .. tostring(ST.cell and ST.cell.row)
        .. " pid=" .. tostring(ST.pid)
        .. " cursor=" .. tostring(handCount)
        .. " return=" .. tostring(returnCount)
        .. " queue=" .. tostring(queueCount))
    ST.rightHeld = false
    ST.rightDone = nil
-- 平分会话作废（面板要关了，鼠标上的东西下面会收进背包）
    ST.splitSession = nil
    ST.splitPressPending = false
    -- [Codex 2026-11-20] Do not carry click/drag state into the next panel.
    ST.splitStart = nil
    ST.mcfLastClick = nil
    ST.leftHeld = false
    ST.dragMx, ST.dragMy = nil, nil
-- 先把手上 / 队列里的物品收进背包（装不下丢地上），再拆控件：
    local okBag, bagErr = MCF_Invoke(BagHandOnClose)
    if not okBag then STLog("close-bag failed: " .. tostring(bagErr)) end
    ST.Destroy()
    ST.visible = false
-- 光标控件 / 玩家记录里的光标登记还要清掉：箱子和熔炉都用光标拿放，
-- 关面板后记录里若还留着那一摞，下次开箱会被“恢复”出来 = 凭空多一份。
    MCFStationCursorClose()
-- 商店关掉：通知 _MCF 清掉 data.mcfBWShopOpen，
-- 否则那边"面板还开着"的状态会把面板反复拉起来。
-- ★ 按键 / 控件回调里不做跨模组调用：只记下来，物理帧里走 mcf_bw_close_request。
    if ST.kind == "shop" and ST.shopPid ~= nil then
        ST.shopClosePending = { pid = math.floor(ST.shopPid), tries = 0 }
    end
    ST.shopItems = nil
    ST.shopLevel = nil
    ST.shopPid = nil
    ST.shopTitle = nil
    ST.kind = nil
    ST.cell = nil
    ST.ender = nil
    ST.selected = 1
    ST.page = 1
    ST.status = ""
    ST.statusColour = nil
    ST.statusUntil = nil
    ST.leftHeld = false
    ST.dragMode = nil
    ST.dragDone = nil
    ST.downRegion = nil
    ST.dragMx, ST.dragMy = nil, nil
    ST.shopPressKey = nil
    ST.shopClearHand = nil
    ST.shopInit = nil
-- 熔炉关了：把镜头控制权还回去
    SetUIStateOpen("station", false)
    return true
end
function ST.IsVisible()
    return ST.visible == true
end
-- 延迟打开：只记一个请求，真正建控件在下一个物理帧（ST.ProcessPending）
function ST.RequestOpenAt(col, row, block)
    if col == nil or row == nil then return false end
    ST.pending = { kind = "at", col = col, row = row, block = block }
    return true
end
function ST.RequestOpenCraft(gridSize)
    ST.pending = { kind = "craft", grid = gridSize }
    return true
end
function ST.ProcessPending()
    local pending = ST.pending
    if pending == nil then return end
    ST.pending = nil
    if pending.kind == "craft" then
        ST.OpenCrafting(pending.grid)
    else
        ST.OpenAt(pending.col, pending.row, pending.block)
    end
end
-- 操作
function ST.CraftSelected()
    local recipe = SelectedRecipe()
    if recipe == nil then return false end
    local ok, err = false, "unknown"
    if Craft ~= nil then
        ok, err = Craft.Make(recipe.id)
    end
    if ok then
        ST.status = StT("crafted", B.ItemLabel(recipe.output.item))
    else
        ST.status = StT("craft_failed", tostring(err))
    end
    ST.Refresh()
    return ok
end
function ST.LoadInput()
    local recipe = SelectedRecipe()
    if recipe == nil then
        ST.status = StT("pick_recipe")
        ST.Refresh()
        return false
    end
    local state = ST.FurnaceState(true)
    if state == nil then
        ST.status = StT("furnace_unavailable")
        ST.Refresh()
        return false
    end
    local item = recipe.input.item
    local maxInput = tonumber(Config.FurnaceMaxInput) or 64
    if type(state.input) == "table" and state.input.item ~= item then
        ST.status = StT("input_occupied")
        ST.Refresh()
        return false
    end
    local have = B.Count(nil, item)
    if have <= 0 then
        ST.status = StT("bag_missing", B.ItemLabel(item))
        ST.Refresh()
        return false
    end
    local room = maxInput - StackCount(state.input)
    local want = math.min(tonumber(Config.FurnaceLoadCount) or 16, room, have)
    if want <= 0 then
        ST.status = StT("input_full")
        ST.Refresh()
        return false
    end
    if B.Remove(nil, item, want) then
        AddStack(state, "input", item, want, maxInput)
        ST.status = StT("input_added", B.ItemLabel(item), want)
    else
        ST.status = StT("input_add_failed")
    end
    ST.Refresh()
    return true
end
-- 燃料优先级：先煤/木炭，再煤块，再木板/原木
local FUEL_PREFERENCE = {
    "coal", "charcoal", "coal_block",
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks",
    "acacia_planks", "dark_oak_planks", "cherry_planks",
    "biomes_oak_log", "biomes_spruce_log", "biomes_birch_log",
    "biomes_jungle_log", "biomes_acacia_log", "biomes_dark_oak_log",
    "biomes_cherry_log",
}
local function PickFuel()
    local fuels = Config.Fuels or {}
    for i = 1, #FUEL_PREFERENCE do
        local item = FUEL_PREFERENCE[i]
        if (tonumber(fuels[item]) or 0) > 0 and B.Count(nil, item) > 0 then
            return item
        end
    end
    return nil
end
function ST.LoadFuel()
    local state = ST.FurnaceState(true)
    if state == nil then
        ST.status = StT("furnace_unavailable")
        ST.Refresh()
        return false
    end
    local item = nil
    if type(state.fuel) == "table" and StackCount(state.fuel) > 0 then
        item = state.fuel.item
    else
        item = PickFuel()
    end
    if item == nil then
        ST.status = StT("no_fuel")
        ST.Refresh()
        return false
    end
    local maxFuel = tonumber(Config.FurnaceMaxFuel) or 64
    local have = B.Count(nil, item)
    local room = maxFuel - StackCount(state.fuel)
    local want = math.min(have, room, tonumber(Config.FurnaceLoadCount) or 16)
    if want <= 0 then
        ST.status = StT("fuel_full")
        ST.Refresh()
        return false
    end
    if B.Remove(nil, item, want) then
        AddStack(state, "fuel", item, want, maxFuel)
        ST.status = StT("fuel_added", B.ItemLabel(item), want)
    else
        ST.status = StT("fuel_add_failed")
    end
    ST.Refresh()
    return true
end
function ST.TakeOutput()
    local state = ST.FurnaceState(false)
    if state == nil then return false end
    local item = type(state.output) == "table" and state.output.item or nil
    local count = StackCount(state.output)
    local outDur = type(state.output) == "table" and tonumber(state.output.dur) or nil
    -- 需求 2026-12-01：产物格取物也带词条（与箱子 / 熔炉各格同一口径）
    local outEnch = type(state.output) == "table" and state.output.ench or nil
    if item == nil or count <= 0 then
        ST.status = StT("no_output")
        ST.Refresh()
        return false
    end
-- 需求 2026-11-23：产物格里的耐久随取物带回背包
    local moved, added, dropped, unplaced = MoveContainerToBag(item, count,
        StationNextTakeKey("output", item), outDur, outEnch)
    if moved <= 0 then
        if ST.lastTakeCallOk == false then
            ST.status = StT("take_failed_output")
        else
            ST.status = StT("bag_full_output")
        end
        STLog("take-output FAILED item=" .. tostring(item) .. " count=" .. tostring(count)
            .. " call=" .. tostring(ST.lastTakeCallOk))
        ST.Refresh()
        return false
    end
    local target = ST.FurnaceState(true)
    if type(target) == "table" then
        local left = count - moved
-- 残量回写带上原耐久（工具类产物留在炉子里不回满）
        if left > 0 then
            target.output = { item = item, count = left, dur = outDur }
        else
            target.output = nil
        end
        ST.BroadcastState(target)
    end
    if unplaced > 0 then
        ST.status = StT("take_output_left", B.ItemLabel(item), added, unplaced)
    elseif dropped > 0 then
        ST.status = StT("take_output_dropped", B.ItemLabel(item), added, dropped)
    else
        ST.status = StT("take_output", B.ItemLabel(item), moved)
    end
    STLog("take-output item=" .. tostring(item) .. " count=" .. tostring(count)
        .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped) .. " moved=" .. tostring(moved))
    ST.Refresh()
    return true
end
-- 控件点击
-- 容器面板鼠标手持（，对齐背包的 MC 式操作）
-- 光标本体在 ST.cursor；每次变化镜像进 _MCF_players 的 cursors.ch 记录
-- （跨模组接口 mcf_players_station_cursor_*），与箱子/熔炉格子变更同走
-- 导出本文件定义（后续文件经 E 解包）
E.CLOSE_BAG_TRIES = CLOSE_BAG_TRIES
