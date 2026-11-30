-- 70_cursor.lua —— 自 station.lua 拆出（原 2462-3182 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local ANCHOR_BR = E.ANCHOR_BR
local ANCHOR_TL = E.ANCHOR_TL
local B = E.B
local CHEST_SLOTS = E.CHEST_SLOTS
local DeleteOne = E.DeleteOne
local EMPTY_SPRITE = E.EMPTY_SPRITE
local F = E.F
local H = E.H
local ICON = E.ICON
local LangPick = E.LangPick
local ResetSetterCache = E.ResetSetterCache
local ST = E.ST
local STLog = E.STLog
local SetSprite = E.SetSprite
local SetText = E.SetText
local StT = E.StT
local StackCount = E.StackCount
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 前向声明：归还流程在文件后段实现，但这里的取物函数也要用它
-- （背包满时把物品丢在脚下，而不是直接 B.Add 失败后凭空消失）
local GiveToBagLater
-- 前向声明：商店开面板 / 购买后清空容器手持（实现在光标工具函数之后）
local ClearShopHand
-- 前向声明：容器 -> 背包的原子搬运（先进包、再按实际进包数量扣容器格）
local MoveContainerToBag
-- 前向声明：取物护栏（几帧后对账，加货被回滚时把物品放回容器格）
local QueueTakeGuard
-- 原子事务 —— 拒绝时整体回滚，权威值经 mcf_functions_station_cursor_sync
-- 写回这里。语义与背包一致：空手左键拿起整摞 / 右键拿一半；手持左键
-- 全放下（同类合并）/异类交换，右键放 1 个；Shift+左键仍是整组快速转移。
local function MousePos()  -- 只在熔炉界面开着时生效：点格子就拿放，点面板外不处理。
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if not ok or type(pos) ~= "table" then return nil, nil end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if x == nil or y == nil or x ~= x or y ~= y then return nil, nil end
    return x, y
end
ST.cursor = nil  -- { item = "...", count = n } 或 nil
local CURSOR_CTL = "MCFF_CURSOR"  -- 光标图标控件名
local CURSOR_CNT = "MCFF_CURSOR_CNT"  -- 光标数量角标控件名
-- 调玩家模组的容器光标接口（失败按"没镜像成功"处理，不影响本机操作）
local function CursorPlayersCall(fnName, args)
    if type(CallScript) ~= "function" then return nil end
    local ok, res = MCF_Invoke(CallScript, MCF_Target("_mcf_players"), -1, fnName, args, nil)
    if not ok then return nil end
    return res
end
-- 跨脚本参数表是按连续数组 unpack 的：中间夹一个 nil，它后面的参数会被整段
-- 截掉。附魔包排在耐久后面，耐久一空词条就整包丢失 —— 这就是"附魔过的物品
-- 搬一次就变干净"的根因。耐久统一补成数字：没写按满耐久（0 = 本来没有耐久段）。
local function DurOrFull(item, dur)
    local d = tonumber(dur)
    if d ~= nil then return math.floor(d) end
    if type(B) ~= "table" or type(B.MaxDurOf) ~= "function" then return 0 end
    local max = tonumber(B.MaxDurOf(item))
    if max == nil or max < 0 then return 0 end
    return math.floor(max)
end
-- 本机光标变化后镜像出去（item 空 = 清空；dur 可选 = 光标上物品的耐久，需求 2026-11-22）
local function CursorMirror(item, count, dur, ench)
-- 词条统一打包串再进玩家记录，嵌套表跨脚本会丢
    local pack = ench
    if type(pack) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(pack)
    end
    CursorPlayersCall("mcf_players_station_cursor_set",
        { tostring(item or ""), math.floor(tonumber(count) or 0), DurOrFull(item, dur), pack })
end
local function CursorClear()
    ST.cursor = nil
    CursorMirror("", 0)
end
-- dur（可选）：光标上这摞物品的耐久（工具拿起来 → 放回去不丢耐久）
-- ench（可选）：附魔（数字等级表或包串）。必须跟着光标走 ——
-- 以前只搬 item/count/dur，玩家把附魔好的剑从台面/背包格拿起来那一刻词条就被扔了，
-- 落到新格子里的是一把干净剑（"点了附魔却没属性"的根因）。
local function CursorSet(item, count, dur, ench)
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        CursorClear()
        return true
    end
-- 光标上只存包串：下游（玩家记录 / 掉落 / 归还）都按字符串走，避免嵌套表
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        ench = MCF_ENCH.Pack(ench)
    end
    ST.cursor = { item = item, count = count, dur = tonumber(dur), ench = ench }
    CursorMirror(item, count, dur, ench)
    return true
end
-- 权威值写回（回滚/死亡后由 _MCF_players 的 RestorePanels 调过来）
function mcf_functions_station_cursor_sync(item, count, dur, ench)
-- 容器界面现在和背包同款用光标：光标是玩家记录里 cursors.ch 的一部分，
-- 事务被拒绝 / 人物死亡回滚时，记录里的值才是权威值，这里写回 ST.cursor
-- （空串 = 空手）。dur 可选：记录里的光标耐久（需求 2026-11-22）
    if ST.visible ~= true then return false end
    count = math.floor(tonumber(count) or 0)
    ST.cursor = type(item) == "string" and item ~= "" and count > 0
        and { item = item, count = count, dur = tonumber(dur), ench = ench } or nil
    STLog("cursor-sync item=" .. tostring(item) .. " n=" .. tostring(count))
    return true
end
-- 光标渲染：面板根级图标 + 数量角标，跟鼠标走（OnFrame 每帧调）
local cursorSpriteCache = nil
local cursorTextCache = nil
local function CtlExists(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, parent, name)
    return ok and value == true
end
function CursorVisualUpdate()
    local cursor = ST.cursor
    if cursor == nil then
        if cursorSpriteCache ~= nil or cursorTextCache ~= nil then
            DeleteOne("", CURSOR_CNT)
            DeleteOne("", CURSOR_CTL)
            cursorSpriteCache = nil
            cursorTextCache = nil
        end
        return
    end
    local mx, my = MousePos()
    if mx == nil then return end
    if not CtlExists("", CURSOR_CTL) then
        local ok = MCF_Invoke(AddSpriteControl, "", CURSOR_CTL, EMPTY_SPRITE, ANCHOR_TL,
            { x = ICON, y = ICON, z = 0 }, { x = mx + 6, y = my + 6, z = 60 }, false)
        if not ok or not CtlExists("", CURSOR_CTL) then return end
        cursorSpriteCache = nil
        cursorTextCache = nil
-- 控件是新建的（初始空图标）：值缓存必须作废，否则 SetSprite 会被旧值挡住，光标永远空白
        ResetSetterCache()
    end
    if not CtlExists(CURSOR_CTL, CURSOR_CNT) then
        local textOk = MCF_Invoke(AddTextControl, CURSOR_CTL, CURSOR_CNT, "",
            ANCHOR_BR, { x = ICON - 2, y = ICON - 2, z = 61 }, false, "Normal")
        if not textOk then
            MCF_Invoke(AddTextControl, CURSOR_CTL, CURSOR_CNT, "",
                ANCHOR_BR, { x = ICON - 2, y = ICON - 2, z = 61 }, false, "Fine")
        end
        cursorTextCache = nil
        ResetSetterCache()
    end
    local sprite = B.ItemIcon(cursor.item)
    if cursorSpriteCache ~= sprite then
        if SetSprite("", CURSOR_CTL, sprite) then cursorSpriteCache = sprite end
    end
    local text = cursor.count > 1 and tostring(cursor.count) or ""
    if cursorTextCache ~= text then
        if SetText(CURSOR_CTL, CURSOR_CNT, text) then cursorTextCache = text end
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", CURSOR_CTL,
            { x = mx + 6, y = my + 6, z = 60 })
    end
end
-- 商店打开 / 购买后：清空容器手持，手上原有的物品退回背包。
-- 商店格子是虚拟商品，不参与拿放；点一下结算后不允许留下"拿起来"的状态。
function ClearShopHand()
    local cursor = ST.cursor
    if type(cursor) == "table" and (tonumber(cursor.count) or 0) > 0 then
        GiveToBagLater(cursor.item, cursor.count, nil, cursor.dur, cursor.ench)
    end
    CursorClear()
    DeleteOne("", CURSOR_CNT)
    DeleteOne("", CURSOR_CTL)
    cursorSpriteCache = nil
    cursorTextCache = nil
end
-- 面板打开：登记归属并恢复记录里残留的光标（对应背包 Open 的同款恢复）
function MCFStationCursorOpen()
    local pid = B.PlayerId()
    if pid == nil then return end
    ST.pendingCursorClose = nil
    ST.pid = pid  -- 记下归属：关界面时光标物品要还给他（那时人物可能已脱离操控）
-- 容器光标重新启用：ST.cursor 每次变化都镜像进玩家记录（cursors.ch），
-- 和箱子格子的变更走同一笔原子事务（拒绝就整体回滚，见 sync.lua 的 "ch"）。
-- 这里登记 proxy.visible / playerKey，CaptureCursors 才肯收。
    local restored = CursorPlayersCall("mcf_players_station_cursor_open", { pid })
    if type(restored) == "table" and (tonumber(restored.count) or 0) > 0 then
-- 上次退出/崩溃时手上还拿着东西：照背包的做法放回鼠标上（看得见、能放下），
-- 不是凭空补一份到背包里 —— 记录里的那份已经清掉了，不会复制。
        CursorSet(restored.item, restored.count, restored.dur, restored.ench)
        ST.status = LangPick("上次离开时手上还有物品，已放回鼠标上",
            "Restored the item you were holding")
        STLog("cursor-restore item=" .. tostring(restored.item)
            .. " n=" .. tostring(restored.count) .. " pid=" .. tostring(pid))
    end
end
-- 面板关闭时鼠标上还拿着的物品：只登记，不在本函数里处理。
-- 本函数会在按键回调（OnKey）、控件回调（OnControlActivated）、
-- 引擎自动关面板（ST.Update）里被调到 —— 这些时刻跨模组 CallScript
-- 不可靠：mcf_player_input_state 拿不到人物时 x/y 会落到 0,0，
-- 掉落物于是被丢到地图原点（玩家看到的就是"物品瞬移到地图中心"）；
-- B.Add / 掉落队列整次失败则是物品既没进背包也没掉出来。
-- 真正的归还在世界物理帧 ST.Update 里做（FlushCursorReturn）。
ST.pendingReturn = nil  -- { item, count, kind, col, row, tries, key } 关闭界面时待归还的物品
ST.returnQueue = nil  -- 前一件还在重试时又关了面板：排队等下一轮归还
local cursorReturnSeq = 0  -- 归还批次序号：同批重试共用一把 key，掉落物不会重复生成
local function EnqueueCursorReturn(box)  -- 进归还队列（同类物品合并，绝不覆盖还没还完的那件）
    local current = ST.pendingReturn
    if current == nil then
        ST.pendingReturn = box
        return
    end
    if current.item == box.item
        and (current.ench == nil) == (box.ench == nil)
        and (current.ench == nil or current.ench == box.ench) then
        current.count = (tonumber(current.count) or 0) + (tonumber(box.count) or 0)
-- 需求 2026-11-22：合并时耐久取先到者（同类堆叠物品本就无耐久；单件工具不会合并到已占用格）
        if current.dur == nil and box.dur ~= nil then current.dur = box.dur end
        return
    end
    local queue = ST.returnQueue
    if queue == nil then
        queue = {}
        ST.returnQueue = queue
    end
    for i = 1, #queue do
        if queue[i].item == box.item
            and (queue[i].ench == nil) == (box.ench == nil)
            and (queue[i].ench == nil or queue[i].ench == box.ench) then
            queue[i].count = (tonumber(queue[i].count) or 0) + (tonumber(box.count) or 0)
            if queue[i].dur == nil and box.dur ~= nil then queue[i].dur = box.dur end
            return
        end
    end
    queue[#queue + 1] = box
end
local function ShiftCursorReturn()  -- 上一件处理完：接着处理排队的那件
    local queue = ST.returnQueue
    ST.pendingReturn = (queue ~= nil and #queue > 0) and table.remove(queue, 1) or nil
end
local function TryGiveNow(item, count, dur, ench)  -- 立即尝试入包，返回真正收下的数量（0 = 背包没位置/没送到）
    if type(item) ~= "string" or item == "" then return 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
-- 带附魔的件（工具 / 护甲）：普通加货通道只按物品名加，词条和耐久在写入后无处安放，
-- 走"找能盛下的格子整格写入"那条（铁砧取件用的也是它）。装不下 = 0（调用方按"背包已满"处理）。
    if ench ~= nil then
        local pack = ench
        if type(ench) == "table" then
            if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Pack) ~= "function" then return 0 end
            pack = MCF_ENCH.Pack(ench)
        end
        if type(pack) ~= "string" or pack == "" then return 0 end
        local pid = ST.pid
        if pid == nil then pid = B.PlayerId() end
        if pid == nil then return 0 end
        local okGive = CursorPlayersCall("actors_inventory_give_enchanted",
            { pid, item, count, DurOrFull(item, dur), pack })
        return (okGive == true) and count or 0
    end
    local got = CursorPlayersCall("mcf_players_give", { item, count, ST.pid, tonumber(dur) })
    if type(got) == "table" then got = got.added end
    got = math.floor(tonumber(got) or 0)
    if got < 0 then got = 0 end
    if got > count then got = count end
    return got
end
-- 容器 <-> 背包 的原子搬运（重写版）
-- 现在改成和 MCFPlayers.Workbench（工作台）一样的搬法：
-- 一次点击 = 一次本地数据层搬运，先把物品放进背包，再按“真正进包的
-- 数量”扣容器格；进不去就一格都不扣。没有光标、没有队列、没有延迟，
-- 也就不存在“卡在中间”的窗口。
local function InvCountOf(item)  -- 背包里这种物品的总数（回读校验用）
    local n = tonumber(B.Count(nil, item))
    if n == nil or n < 0 then return 0 end
    return math.floor(n)
end
-- 从容器拿 count 个放进背包；背包装不下的部分由玩家模块直接丢到地上。
-- 返回 moved(真正离开容器的数量), added(进背包), dropped(掉在地上), unplaced(哪都没去)
-- refundKey（可选）：关面板退款时传稳定的批次编号，玩家模块据此去重，
-- 同一批东西只会真正入账一次（跨模组返回值丢失时的复投兜底）。
-- 每次点击取物都生成一个独立批次号：跨脚本返回值被吞成 nil 时，
-- 用 mcf_players_take_result 把这个批次真正进包/掉地的数量查回来。
-- （重试路径必须复用同一个号，所以 closeBag 里的箱子自带 refundKey。）
local takeKeySeq = 0
function StationNextTakeKey(tag, item)  -- 取物批次号（定义在后面也能被前面的取物函数调用）
    takeKeySeq = takeKeySeq + 1
    return string.format("mt:%s:%s:%s:%s", tostring(ST.closeSeq or 0),
        tostring(takeKeySeq), tostring(tag), tostring(item))
end
MoveContainerToBag = function(item, count, refundKey, dur, ench)
    if type(item) ~= "string" or item == "" then return 0, 0, 0, 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0, 0, 0, 0 end
-- 带附魔：正常那条是"按物品名加货"，词条写不进去（货物会变成一把干净物品）。
-- 先试整格写入（附魔件都是单格一件）；整件进包 = 全部搬走。
-- 进不去就落回下面那条普通通道 —— 物品本身绝不能丢，只是这一件没有词条。
    local enchAdded = 0
    if ench ~= nil then
        local gotEnch = TryGiveNow(item, count, dur, ench)
        if gotEnch >= count then
            STLog("toBag enchanted item=" .. item .. " n=" .. tostring(count))
            return count, count, 0, 0
        end
        enchAdded = gotEnch
    end
    if enchAdded > 0 then
-- 罕见：一部分带词条进去了，剩下的继续走普通通道（先把已进包的量扣出来，避免重复记账）
        count = count - enchAdded
    end
    local before = InvCountOf(item)
-- 每次取物都刷新一次归属：玩家重生后 playerId 可能已经变了，
-- 用打开面板时记下的旧 pid 会加到别人的记录上（取物消失的老根因）。
    local livePid = B.PlayerId()
    if livePid ~= nil then ST.pid = livePid end
-- 一次跨模组调用完成"进背包 + 装不下丢地上"，两件事在同一次背包事务里提交。
    local args = { item, count, ST.pid }
    if refundKey ~= nil then args[4] = tostring(refundKey) end
-- 需求 2026-11-22：第 5 参耐久（容器里的工具搬回背包不回满）
    if tonumber(dur) ~= nil then args[5] = math.floor(tonumber(dur)) end
    local got = CursorPlayersCall("mcf_players_take_to_bag", args)
-- 返回值被吞掉时，按批次号把玩家模块记下的真实结果捞回来：
-- 否则 added 还能靠背包回读凑出来，dropped（装不下丢地上的）永远看不到，
-- 那部分就会既留在地上又被容器当成“没搬走”再给一次。
    if type(got) ~= "table" and refundKey ~= nil then
        local recovered = CursorPlayersCall("mcf_players_take_result", { tostring(refundKey), item, count })
        if type(recovered) == "table" then
            got = recovered
            STLog("toBag recovered refund=" .. tostring(refundKey))
        end
    end
-- 调用是否成功要和"背包满"分开报：拿不出来时状态栏写"背包已满"会把
-- 跨模组调用失败（按键回调里最常见）误导成玩家背包问题。
    local callOk = type(got) == "table"
    ST.lastTakeCallOk = callOk
    local added, dropped = 0, 0
    if type(got) == "table" then
        added = math.floor(tonumber(got.added) or 0)
        dropped = math.floor(tonumber(got.dropped) or 0)
        if got.key ~= nil then ST.lastKey = tostring(got.key) end
    end
    if added < 0 then added = 0 end
    if added > count then added = count end
    if dropped < 0 then dropped = 0 end
    if dropped > count - added then dropped = count - added end
    local after = InvCountOf(item)
    local gained = after - before
    if gained > added then
        added = math.min(count, gained)
        if dropped > count - added then dropped = count - added end
        STLog("toBag readback item=" .. item .. " gained=" .. tostring(gained)
            .. " call=" .. tostring(callOk) .. " refund=" .. tostring(refundKey))
    end
    local moved = added + dropped + enchAdded
    local unplaced = count - (added + dropped)
    STLog("toBag item=" .. item .. " want=" .. tostring(count)
        .. " added=" .. tostring(added + enchAdded) .. " dropped=" .. tostring(dropped)
        .. " moved=" .. tostring(moved) .. " unplaced=" .. tostring(unplaced)
        .. " before=" .. tostring(before) .. " after=" .. tostring(after)
        .. " pid=" .. tostring(ST.pid) .. " key=" .. tostring(ST.lastKey)
        .. " call=" .. tostring(callOk) .. " refund=" .. tostring(refundKey))
    return moved, added + enchAdded, dropped, unplaced
end
-- 点箱子格：直接进背包（左键整摞，右键一半）
function ST.TakeChestSlot(index, right)
    local chest = ST.ChestState(false)
    if type(chest) ~= "table" or type(chest.slots) ~= "table" then return false end
    index = math.floor(tonumber(index) or 0)
    local stack = chest.slots[index]
    local have = StackCount(stack)
    if have <= 0 then
        ST.status = StT("slot_empty")
        return false
    end
    local item = stack.item
    local want = have
    if right then want = math.max(1, math.ceil(have / 2)) end
-- 需求 2026-11-22：箱子格里的耐久一并带回背包（stack.dur 可能为 nil = 无耐久）
-- 词条同理：箱子里的附魔剑点进背包不能变成干净剑
    local moved, added, dropped, unplaced = MoveContainerToBag(item, want,
        StationNextTakeKey("chest", item), stack.dur, stack.ench)
    if moved <= 0 then
        if ST.lastTakeCallOk == false then
            ST.status = StT("take_failed_chest")
        else
            ST.status = StT("bag_full_chest")
        end
        STLog("take-slot chest idx=" .. tostring(index) .. " item=" .. item
            .. " want=" .. tostring(want) .. " moved=0 (keep slot)"
            .. " call=" .. tostring(ST.lastTakeCallOk))
        return false
    end
    ST.ChestSetSlot(index, item, have - moved)
    if unplaced > 0 then
        ST.status = StT("bag_full_left_chest", unplaced)
    elseif dropped > 0 then
        ST.status = StT("bag_full_dropped", dropped)
    else
        ST.status = ""
    end
    STLog("take-slot chest idx=" .. tostring(index) .. " item=" .. item .. " have=" .. tostring(have)
        .. " want=" .. tostring(want) .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped)
        .. " moved=" .. tostring(moved) .. " left=" .. tostring(have - moved))
    return true
end
-- 背包格 -> 箱子：返回实际搬进箱子的数量（0 = 没搬）
function ST.StoreChest(slot, right)
    local entry = B.InventorySlot(slot)
    if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
        return 0
    end
    local chest = ST.ChestState(true)
    if type(chest) ~= "table" then return 0 end
    chest.slots = chest.slots or {}
    local item = entry.item
    local maxStack = tonumber(B.MaxStackOf(item)) or 64
    if maxStack <= 0 then maxStack = 64 end
    local target, targetCount = nil, 0
    for index = 1, CHEST_SLOTS do
        local stack = chest.slots[index]
        local n = StackCount(stack)
        if n > 0 and stack.item == item and n < maxStack then
            target, targetCount = index, n
            break
        end
    end
    if target == nil then
        for index = 1, CHEST_SLOTS do
            if StackCount(chest.slots[index]) <= 0 then
                target, targetCount = index, 0
                break
            end
        end
    end
    if target == nil then
        ST.status = StT("chest_full")
        return 0
    end
    local room = maxStack - targetCount
    local want = entry.count
    if right then want = 1 end
    local move = math.min(want, room)
    if move <= 0 then
        ST.status = StT("chest_full")
        return 0
    end
-- 先扣背包：扣不动就整次不搬，箱子保持原样（宁可不动，也不复制/吞物品）
    local left = entry.count - move
    local okSlot
    if left > 0 then okSlot = B.SetInventorySlot(slot, item, left, entry.dur)
    else okSlot = B.SetInventorySlot(slot, "", 0) end
    if okSlot == false then
        ST.status = StT("bag_write_failed")
        return 0
    end
-- 需求 2026-11-22：新占格时带上背包槽的耐久（工具进箱子不回满）；并入旧堆时
-- ChestSetSlot 内部的"同物品保留旧耐久"规则兜底
    ST.ChestSetSlot(target, item, targetCount + move, (targetCount <= 0) and entry.dur or nil,
        (targetCount <= 0) and entry.ench or nil)
    ST.status = ""
    return move
end
-- 取物护栏（take-guard）
-- 取物是“先加背包、再扣容器格”的两步，两步分别走不同模组的同步：
-- 背包写进 _MCF_actors 的预测记录，容器格走 _MCF_world 的容器事务。
-- 正常情况下两帧内都会落地；但如果背包那次写入随后被共同事务**回滚**
-- （版本冲突 / 死亡 / 重进），容器格却已经扣掉了，物品就净损失——
-- 也就是玩家看到的“取出来东西没了”。
-- 护栏不改写任何同步逻辑，只在几帧后做一次对账：
-- · 容器格确实已经变成 have-moved（扣减落地了），
-- · 但背包里这种物品的数量回到了取物前（加货被回滚了），
-- 才把容器格恢复成 have，把物品原样放回去（净损失 → 复原）。
-- 如果物品只是被用掉了/挪走了（背包数量 > before），护栏只记录、不动手，
-- 所以不会复制物品。
local TAKE_GUARD_CHECKS = 8  -- 取物后对账的物理帧数（约 0.3 秒，足够让事务回滚落地）
local takeGuards = {}
function ST.ResetTakeGuards() takeGuards = {} end  -- 拆分接口：90_frame 的 ST.Reset 经这里清空护栏
QueueTakeGuard = function(kind, col, row, key, item, have, moved, before)
    takeGuards[#takeGuards + 1] = {
        kind = kind, col = col, row = row, key = key,
        item = item, have = have, moved = moved, before = before,
        age = 0,
    }
end
local function FlushTakeGuards(frame)
    if #takeGuards == 0 then return end
    local keep = {}
    for i = 1, #takeGuards do
        local g = takeGuards[i]
        g.age = (g.age or 0) + 1
        if g.age < TAKE_GUARD_CHECKS then
            keep[#keep + 1] = g
        else
            local ok, err = MCF_Invoke(function()
                local now = InvCountOf(g.item)
                local hold = g.have - g.moved  -- 容器格扣减后应当剩下的数量
                local gained = now - g.before  -- 背包实际多出来的数量
                local missing = g.moved - gained  -- 没留在背包里的部分 = 需要放回容器的数量
                if missing <= 0 then
                    STLog("take-guard ok item=" .. g.item .. " bag=" .. tostring(now) .. " before=" .. tostring(g.before))
                    return
                end
                -- 只有容器格的扣减确实落地了（当前数量 == hold）才复原，
                -- 否则说明事务没提交，容器格本来就没少，复原会凭空多东西。
                local restoreTo
                if g.kind == "chest" then
                    local chest = ST.ChestState(false)
                    local stack = type(chest) == "table" and chest.slots and chest.slots[g.key] or nil
                    local cur = StackCount(stack)
                    local curItem = type(stack) == "table" and stack.item or ""
                    if cur ~= hold or (cur > 0 and curItem ~= g.item) then
                        STLog("take-guard skip chest idx=" .. tostring(g.key) .. " cur=" .. tostring(cur) .. " hold=" .. tostring(hold))
                        return
                    end
                    restoreTo = cur + missing
                    ST.ChestSetSlot(g.key, g.item, restoreTo)
                    STLog("take-guard RESTORED chest idx=" .. tostring(g.key) .. " item=" .. g.item .. " n=" .. tostring(missing) .. " now=" .. tostring(restoreTo))
                else
                    local state = ST.FurnaceState(false)
                    local stack = type(state) == "table" and state[g.key] or nil
                    local cur = StackCount(stack)
                    local curItem = type(stack) == "table" and stack.item or ""
                    if cur ~= hold or (cur > 0 and curItem ~= g.item) then
                        STLog("take-guard skip furnace field=" .. tostring(g.key) .. " cur=" .. tostring(cur) .. " hold=" .. tostring(hold))
                        return
                    end
                    local target = ST.FurnaceState(true)
                    if type(target) == "table" then
-- 需求 2026-11-23：复原时带上原耐久（回滚不把工具洗成满耐久）
                        target[g.key] = { item = g.item, count = cur + missing, dur = stack.dur }
                        ST.BroadcastState(target)
                    end
                    STLog("take-guard RESTORED furnace field=" .. tostring(g.key) .. " item=" .. g.item .. " n=" .. tostring(missing))
                end
            end)
            if not ok then STLog("take-guard failed: " .. tostring(err)) end
        end
    end
    takeGuards = keep
end
function GiveToBagLater(item, count, source, dur, ench)  -- 排队把一件物品塞进背包（背包满则由归还流程丢在脚下/退回原格）
    if type(item) ~= "string" or item == "" then return false end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    local pid = ST.pid
    local got = TryGiveNow(item, count, dur, ench)  -- 需求 2026-11-22：先带耐久进包；词条同理
    count = count - got
    if count <= 0 then
        STLog("toBag immediate item=" .. item .. " n=" .. tostring(got))
        return true
    end
    local col, row = nil, nil
    if type(ST.cell) == "table" then  -- 容器格坐标：拿不到人物位置时丢回容器旁
        col, row = tonumber(ST.cell.col), tonumber(ST.cell.row)
    end
    cursorReturnSeq = cursorReturnSeq + 1
    local box = { item = item, count = count, dur = tonumber(dur), ench = ench,
        kind = ST.kind, col = col, row = row, tries = 0,
        pid = pid, key = "mcf:cursor:" .. tostring(cursorReturnSeq) .. ":" .. tostring(item) }
    if type(source) == "table" then  -- 记住这件东西来自哪个容器格：全部投递失败时原样放回去
        box.source = { kind = source.kind, field = source.field, index = source.index,
            col = tonumber(source.col) or col, row = tonumber(source.row) or row }
    end
    EnqueueCursorReturn(box)
    return true
end
local function QueueCursorReturn()  -- 登记关闭界面时光标里的物品
    local cursor = ST.cursor
    if type(cursor) ~= "table" then return false end
    return GiveToBagLater(cursor.item, cursor.count, nil, cursor.dur, cursor.ench)
end
function MCFStationCursorClose()
    QueueCursorReturn()
    ST.cursor = nil
    CursorMirror("", 0)
    CursorPlayersCall("mcf_players_station_cursor_close", {})
    ST.pendingCursorClose = { pid = ST.pid, tries = 0 }
-- 关面板后 OnFrame 提前返回，光标控件在这里显式删掉（否则冻在屏幕上）
    DeleteOne("", CURSOR_CNT)
    DeleteOne("", CURSOR_CTL)
    cursorSpriteCache = nil
    cursorTextCache = nil
end
-- 世界物理帧里归还光标物品：背包优先 -> 丢在人物脚下（绝不再用 0,0 兜底）
local RETURN_RETRY_FRAMES = 150  -- 投放失败时最多重试的帧数（约 6 秒）
local RETURN_WAIT_FRAMES = 50  -- 人物坐标暂时拿不到时先等（约 2 秒；开着背包时就是这种情况）
-- 全部投递都失败时的最后一招：把物品原样放回它出来的那个容器格。
local function RestoreToSource(box, item, count)
    local source = box.source
    if type(source) ~= "table" then return false end
    if source.kind == "H" then
        local chest = ST.ChestState(true)
        if type(chest) ~= "table" or type(chest.slots) ~= "table" then return false end
        local index = math.floor(tonumber(source.index) or 0)
        if index < 1 then return false end
        if StackCount(chest.slots[index]) > 0 then return false end
-- 需求 2026-11-22：放回原格的工具带上原耐久（box.dur）
        chest.slots[index] = { item = item, count = count, dur = box.dur, ench = box.ench }
        ST.BroadcastChestSlot(index)
        return true
    elseif source.kind == "F" then
        local furnace = ST.FurnaceState(true)
        if type(furnace) ~= "table" then return false end
        local field = source.field
        if field ~= "input" and field ~= "fuel" and field ~= "output" then return false end
        if StackCount(furnace[field]) > 0 then return false end
        furnace[field] = { item = item, count = count, dur = box.dur, ench = box.ench }
        ST.BroadcastState(furnace)
        return true
    end
    return false
end
-- 彻底投不出去时的收尾：放回原容器格 -> 挂回玩家光标 -> 放弃（绝不静默删除）
local function GiveUpCursorReturn(box, item, left)
    if RestoreToSource(box, item, left) then
        STLog("return-cursor restored item=" .. item .. " n=" .. tostring(left)
            .. " source=" .. tostring(box.source and (box.source.index or box.source.field)))
        ShiftCursorReturn()
        return
    end
    local ack = CursorPlayersCall("mcf_players_station_cursor_set",
        { item, left, DurOrFull(item, box.dur), box.ench })
    STLog("return-cursor parked item=" .. item .. " n=" .. tostring(left) .. " ack=" .. tostring(ack))
    ShiftCursorReturn()
end
local function FlushCursorReturn(frame)
    local box = ST.pendingReturn
    if box == nil then return end
    local item = box.item
    local left = math.floor(tonumber(box.count) or 0)
    if type(item) ~= "string" or item == "" or left <= 0 then
        ShiftCursorReturn()
        return
    end
    box.tries = (tonumber(box.tries) or 0) + 1
-- 记录里的光标同步清掉：关面板那一下是按键/控件回调，跨模组 CallScript 可能没送到，
-- 残留在记录里的光标会在下次开箱时"复活"（和已经还进背包的那份重复）。物理帧里重试直到清掉。
    CursorPlayersCall("mcf_players_station_cursor_close", {})
-- 人物真实位置：只有在物理帧里查才可靠（回调里的 CallScript 会拿到空壳）
    local px, py, alive = nil, nil, false
    local info = CursorPlayersCall("mcf_player_input_state", {})
    if type(info) == "table" then
        alive = (info.alive == true)
        px, py = tonumber(info.x), tonumber(info.y)
        if px == nil or py == nil or px ~= px or py ~= py then px, py = nil, nil end
    end
-- 1) 背包：走玩家模组的数据层加货（不要求人物可操控，背包面板开着也能收）
    local pid = box.pid
    if pid == nil and type(info) == "table" then pid = tonumber(info.pid) end
-- 需求 2026-11-22：归还时带上原耐久（box.dur 可能为 nil = 无耐久）；词条同样要带
    local added = 0
    if box.ench ~= nil and pid ~= nil then
        local pack = box.ench
        if type(pack) == "table" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Pack) == "function" then
            pack = MCF_ENCH.Pack(pack)
        end
        local okGive = CursorPlayersCall("actors_inventory_give_enchanted",
            { pid, item, left, DurOrFull(item, box.dur), pack })
        if okGive == true then added = left end
    else
        local got = CursorPlayersCall("mcf_players_give", { item, left, pid, box.dur })
        if type(got) == "table" then got = got.added end  -- 跨脚本返回值走表，数字兜底
        added = tonumber(got) or 0
    end
    if added > 0 then left = left - math.floor(added) end
-- 部分收进背包后立刻记下剩余量：这一件还要在后续物理帧重试，
-- 期间玩家再点同物品的容器格会合并计数（EnqueueCursorReturn），
-- 不先扣掉已收的那部分就会重复入包。
    box.count = left > 0 and left or 0
    if left <= 0 then
        ShiftCursorReturn()
        STLog("return-cursor bag item=" .. item)
        return
    end
-- 2) 背包放不下：丢在人物脚下；坐标暂时取不到（开着背包/换界面）先等，最后才退回容器格
    local dropX, dropY = px, py
    if dropX == nil or dropY == nil then
        if box.tries < RETURN_WAIT_FRAMES then return end  -- 等人物位置恢复，别急着用格子坐标
        if box.col ~= nil and box.row ~= nil then dropX, dropY = B.WorldFromCell(box.col, box.row) end
    end
    if dropX == nil or dropY == nil then
        if box.tries < RETURN_RETRY_FRAMES then return end  -- 下一帧再定位
        GiveUpCursorReturn(box, item, left)  -- 放回原格 / 挂回光标，绝不删
        return
    end
    box.count = left
    local key = box.key or ("mcf:cursor:" .. tostring(math.floor(tonumber(frame) or 0)))
    local dropped = false
    if alive then  -- 玩家事务掉落队列（带归属和落地动画）
        dropped = (CursorPlayersCall("mcf_items_drop_from_player",
            { item, left, dropX, dropY - 24, key, 0, 0, 3, 0.94, 0, box.dur, box.ench }) == true)
    end
    if not dropped and not alive then
        dropped = B.DropItemLocal(item, left, dropX, dropY,
            key .. ":" .. tostring(pid or 0) .. ":" .. tostring(frame or 0), 0, box.dur, box.ench)
    end
    if dropped then
        STLog("return-cursor drop item=" .. item .. " n=" .. tostring(left)
            .. " at=" .. tostring(math.floor(dropX)) .. "," .. tostring(math.floor(dropY)))
        ShiftCursorReturn()
    elseif box.tries >= RETURN_RETRY_FRAMES then
        GiveUpCursorReturn(box, item, left)  -- 放回原格 / 挂回光标，绝不删
    end
end
-- 通用：光标与一个格子的 MC 式交换
-- 箱子格 / 熔炉格 / 背包格共用这一套（ST.ChestClick / ST.FurnaceClick /
-- ST.BagClick）；熔炉靠 opts.canPlace 拦原料/燃料、pickOnly 让产物格只出不进。
-- 关面板时 BagHandOnClose 会把手上的东西收进背包，并清掉记录里的 cursors.ch，
-- 所以“拿起来又关掉”既不会丢、也不会在下次开面板时变出第二份。
-- get() -> { item, count } | nil；set(item, count)（count<=0 = 清空）
-- opts.maxStack(item) 堆叠上限；opts.canPlace(item) 能否放入；
-- opts.pickOnly 只出不进（熔炉产物格）
-- 返回 true = 有变化（调用方负责 Refresh）
local function CursorExchange(right, get, set, opts)
    opts = opts or {}
    local cur = ST.cursor
    local slot = get()
    local have = StackCount(slot)
    local function maxOf(item)
        if type(opts.maxStack) == "function" then return opts.maxStack(item) or 64 end
        return 64
    end
    if cur == nil then
        if have <= 0 then return false end
        if right then
            local take = math.ceil(have / 2)  -- 右键拿一半（向上取整，MC 同款）
            if opts.toBag == true then  -- 容器格：单击拿起直接收进背包（背包满就原样留在格子里）
                local name = slot.item  -- ★ 先取名字：set() 可能重建/清空同一个表
                local got = TryGiveNow(name, take, slot.dur, slot.ench)  -- ★ 先进包再扣格子（带耐久 / 词条）
                if got <= 0 then
                    ST.status = LangPick("背包已满", "Inventory full")
                    return false
                end
                set(name, have - got)
                return true
            end
            CursorSet(slot.item, take, slot.dur, slot.ench)  -- 工具整拿把耐久挂到光标（需求 2026-11-22）
            set(slot.item, have - take)
        else
            if opts.toBag == true then
                local name = slot.item
                local got = TryGiveNow(name, have, slot.dur, slot.ench)  -- ★ 先进包再扣格子（带耐久 / 词条）
                if got <= 0 then
                    ST.status = LangPick("背包已满", "Inventory full")
                    return false
                end
                set(name, have - got)
                return true
            end
            CursorSet(slot.item, have, slot.dur, slot.ench)
            set(slot.item, 0)
        end
        return true
    end
-- 手持中
    if opts.pickOnly == true then
-- 产物格：同类合进光标，异类不动，永不放入
        if have <= 0 then return false end
        if opts.toBag == true then  -- 产物格：单击直接收进背包
            local name = slot.item
            local got = TryGiveNow(name, have, slot.dur, slot.ench)  -- ★ 先进包再扣格子
            if got <= 0 then
                ST.status = LangPick("背包已满", "Inventory full")
                return false
            end
            set(name, have - got)
            return true
        end
        if slot.item == cur.item then
-- 和箱子一致：左键把同类并进光标（不超堆叠上限），右键只拿 1 个
            local room = maxOf(cur.item) - cur.count
            if room <= 0 then return false end
            local take = math.min(have, room)
            if right then take = math.min(take, 1) end
            if take <= 0 then return false end
            CursorSet(cur.item, cur.count + take, cur.dur, cur.ench)
            set(slot.item, have - take)
            return true
        end
        return false
    end
    if have <= 0 then
        if type(opts.canPlace) == "function" and not opts.canPlace(cur.item) then return false end
        if right then
            CursorSet(cur.item, cur.count - 1, cur.dur, cur.ench)
            set(cur.item, 1, cur.dur, cur.ench)  -- 需求 2026-11-22：放下的工具带光标耐久 / 词条
        else
            CursorClear()
            set(cur.item, cur.count, cur.dur, cur.ench)
        end
        return true
    end
    if slot.item == cur.item then
        if right then
            local room = maxOf(cur.item) - have
            if room <= 0 then return false end
            set(cur.item, have + 1)
-- 需求 2026-11-22：光标余量保留耐久字段（同类可堆物品本无耐久，防御性携带）
            CursorSet(cur.item, cur.count - 1, cur.dur, cur.ench)
        else
            local room = maxOf(cur.item) - have
            if room <= 0 then return false end
            local move = math.min(room, cur.count)
            set(cur.item, have + move)
            CursorSet(cur.item, cur.count - move, cur.dur, cur.ench)
        end
        return true
    end
    if right then return false end
-- 异类交换
    if type(opts.canPlace) == "function" and not opts.canPlace(cur.item) then return false end
    if opts.toBag == true then  -- 容器格：换出来的旧物品直接进背包，不留在光标上
        local oldItem, oldCount, oldDur = slot.item, have, slot.dur  -- ★ 先存旧值：set() 之后 slot 可能失效
        local oldEnch = slot.ench
        local got = TryGiveNow(oldItem, oldCount, oldDur, oldEnch)  -- ★ 先把旧物品收进背包（带耐久 / 词条）
        if got <= 0 then
            ST.status = LangPick("背包已满", "Inventory full")
            return false
        end
        set(cur.item, cur.count, cur.dur, cur.ench)
        if got < oldCount then
            CursorSet(oldItem, oldCount - got, oldDur, oldEnch)
        else
            CursorClear()
        end
        return true
    end
-- 需求 2026-11-22：交换双方各自带自己的耐久（工具在背包格 / 箱子格之间对调不回满）
-- 附魔同理：词条跟着各自的物品走，交换不会把一把附魔剑洗成干净剑
    set(cur.item, cur.count, cur.dur, cur.ench)
    CursorSet(slot.item, have, slot.dur, slot.ench)
    return true
end
-- 箱子 / 背包格子的“鼠标拿起 + 分组”操作（和背包面板同款）
local function MaxStackFor(item)
    local n = tonumber(B.MaxStackOf(item)) or 64
    if n <= 0 then n = 64 end
    return math.floor(n)
end
-- 调试流水：当前光标上拿着什么
local function CursorLog(tag)
    local cursor = ST.cursor
    if type(cursor) ~= "table" or (tonumber(cursor.count) or 0) <= 0 then
        STLog("cursor " .. tag .. " hand=empty")
        return
    end
    STLog("cursor " .. tag .. " hand=" .. tostring(cursor.item) .. " x" .. tostring(cursor.count))
end
-- 商店某一格：点一下（拿取）= 购买，不搬动任何物品。
-- 导出本文件定义（后续文件经 E 解包）
E.CURSOR_CNT = CURSOR_CNT
E.CURSOR_CTL = CURSOR_CTL
E.ClearShopHand = ClearShopHand
E.CursorClear = CursorClear
E.CursorExchange = CursorExchange
E.CursorLog = CursorLog
E.CursorMirror = CursorMirror
E.CursorPlayersCall = CursorPlayersCall
E.CursorSet = CursorSet
E.FlushCursorReturn = FlushCursorReturn
E.FlushTakeGuards = FlushTakeGuards
E.MaxStackFor = MaxStackFor
E.MousePos = MousePos
E.MoveContainerToBag = MoveContainerToBag
E.RestoreToSource = RestoreToSource
