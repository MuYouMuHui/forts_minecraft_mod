-- 40_furnace.lua —— 自 station.lua 拆出（原 1517-1833 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local Config = E.Config
local KeyOf = E.KeyOf
local ST = E.ST
local STLog = E.STLog
local Smelt = E.Smelt
local StT = E.StT
local StackCount = E.StackCount
local MoveContainerToBag = function(...) return E.MoveContainerToBag(...) end  -- 晚绑定：定义在 70_cursor.lua
-- 以下为原 station.lua 原文（未改动，除标注处）
local FURNACE_MAX_INPUT = 64
local FURNACE_MAX_FUEL = 64
local FURNACE_MAX_OUTPUT = 64
-- 某物品能不能当原料
local function IsSmeltable(item)
    if type(item) ~= "string" or item == "" then return false end
    local list = Smelt.FindByInput(item)
    return type(list) == "table" and #list > 0
end
-- 某物品能不能当燃料
local function IsFuel(item)
    if type(item) ~= "string" or item == "" then return false end
    local fuels = Config.Fuels or {}
    return (tonumber(fuels[item]) or 0) > 0
end
-- 熔炉槽位同步（玩家手动放料/取料、烧炼结算都走这一条）
-- 需求 2026-12-04：统一广播处理 —— 每次改动把 input / fuel / output 三格各发一条
-- 单格绝对值小包。发件走 _MCF 的发件箱（面板调用在嵌套上下文里，直接
-- SendScriptEvent 会被引擎丢掉，见 mcf_brew_broadcast 的同一条注释）。
-- 口径：可以多发（收端幂等覆盖），绝不能少发。
local FURNACE_SLOT_CODE = { { "input", "i" }, { "fuel", "f" }, { "output", "o" } }
local function LocalClientIndex()  -- 本机客户端号（拿不到 = -1，收端按"不跳过"处理）
    if type(GetLocalClientIndex) ~= "function" then return -1 end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok or tonumber(value) == nil then return -1 end
    return math.floor(tonumber(value))
end
-- 旧整台快照（8 段 "col|row|ii|ic|fi|fc|oi|oc"）仅剩兜底与兼容用
local function SnapshotPayload(state)
    local function Pack(stack)
        if type(stack) ~= "table" or type(stack.item) ~= "string"
            or StackCount(stack) <= 0 then
            return "", "0"
        end
        return stack.item, tostring(StackCount(stack))
    end
    local ii, ic = Pack(state.input)
    local fi, fc = Pack(state.fuel)
    local oi, oc = Pack(state.output)
    return table.concat({ tostring(math.floor(tonumber(state.col) or 0)),
        tostring(math.floor(tonumber(state.row) or 0)), ii, ic, fi, fc, oi, oc }, "|")
end
function ST.BroadcastState(state)
    if type(state) ~= "table" or state.col == nil or state.row == nil then return false end
    local col = math.floor(tonumber(state.col) or 0)
    local row = math.floor(tonumber(state.row) or 0)
    if col == 0 and row == 0 then return false end
    local client = LocalClientIndex()
    local sent = 0
    for index = 1, #FURNACE_SLOT_CODE do
        local field, code = FURNACE_SLOT_CODE[index][1], FURNACE_SLOT_CODE[index][2]
        local stack = state[field]
        local item, count, dur = "", 0, 0
        if type(stack) == "table" and type(stack.item) == "string" then
            count = math.floor(tonumber(stack.count) or 0)
            if count > 0 then
                item = stack.item
                dur = math.floor(tonumber(stack.dur) or 0)
            else
                count = 0
            end
        end
        local payload = table.concat({ tostring(col), tostring(row), code,
            tostring(count), item, tostring(dur), tostring(client) }, "|")
        local ok = false
        if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
            local called, result = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
                "mcf_furnace_broadcast", { payload }, nil)
            ok = called and result == true
        end
        if not ok and type(SendScriptEvent) == "function" then
-- 中转缺位（老存档 / 半装）时的兜底：直接发整台快照给世界脚本
            MCF_Invoke(SendScriptEvent, "MCF_FurnaceSet",
                string.format("%q", SnapshotPayload(state)),
                MCF_Target("_mcf_functions"), true)
            ok = true
        end
        if ok then sent = sent + 1 end
    end
    return sent > 0
end
-- 接收端：应用一份槽位快照（幂等覆盖）；本机正开着这个炉子时刷新界面
function ST.ApplySnapshot(params)
    if type(params) ~= "string" then return end
    local colS, rowS, ii, ic, fi, fc, oi, oc =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local col, row = tonumber(colS), tonumber(rowS)
    if col == nil or row == nil or type(data) ~= "table" then return end
    col = math.floor(col)
    row = math.floor(row)
    data.mcfFurnace = data.mcfFurnace or {}
    local key = KeyOf(col, row)
    local state = data.mcfFurnace[key]
    if type(state) ~= "table" then
        state = { col = col, row = row, burn = 0, burnMax = 0, cook = 0, lit = false }
        data.mcfFurnace[key] = state
    end
    local function Apply(field, item, count)
        count = math.floor(tonumber(count) or 0)
        if type(item) ~= "string" or item == "" or count <= 0 then
            state[field] = nil
        else
            state[field] = { item = item, count = count }
        end
    end
    Apply("input", ii, ic)
    Apply("fuel", fi, fc)
    Apply("output", oi, oc)
    if ST.cell ~= nil and ST.cell.col == col and ST.cell.row == row
        and type(ST.Refresh) == "function" then
        MCF_Invoke(ST.Refresh)
    end
    return true
end
-- 接收端（新格式，单格绝对值）：载荷 = "col|row|slot|count|item|dur|client"
-- 幂等覆盖：收到的就是这一格的最终值，重复包只是再写一次同样的值。
-- 自己发出去的回环包按 client 号丢掉（旧数量会把期间刚结算掉的料倒回去）。
local FURNACE_FIELD_BY_CODE = { i = "input", f = "fuel", o = "output" }
function ST.FurnaceApplyPacket(params)
    if type(params) ~= "string" or params == "" then return false end
    local pieces = {}
    for piece in (params .. "|"):gmatch("(.-)|") do pieces[#pieces + 1] = piece end
    if #pieces == 8 then return ST.ApplySnapshot(params) == true end  -- 旧整台快照
    if #pieces ~= 7 then return false end
    local col, row = tonumber(pieces[1]), tonumber(pieces[2])
    local field = FURNACE_FIELD_BY_CODE[pieces[3]]
    if col == nil or row == nil or field == nil then return false end
    local count = math.floor(tonumber(pieces[4]) or 0)
    local item = pieces[5]
    local dur = math.floor(tonumber(pieces[6]) or 0)
    local from = tonumber(pieces[7])
    local mine = LocalClientIndex()
    if from ~= nil and mine >= 0 and from == mine then return true end
    if count < 0 or count > 64 then return false end
    if count > 0 and (type(item) ~= "string" or item == ""
        or #item > 80 or item:find("[^%w_]")) then return false end
    if count <= 0 then item, dur = "", 0 end
    if type(data) ~= "table" then return false end
    data.mcfFurnace = data.mcfFurnace or {}
    local colI, rowI = math.floor(col), math.floor(row)
    local key = KeyOf(colI, rowI)
    local state = data.mcfFurnace[key]
    if type(state) ~= "table" then
        state = { col = colI, row = rowI, burn = 0, burnMax = 0, cook = 0, lit = false }
        data.mcfFurnace[key] = state
    end
    local current = state[field]
    local have = StackCount(current)
    local same = have == count and (count == 0
        or (current.item == item and math.floor(tonumber(current.dur) or 0) == dur))
    if same then return true end  -- 幂等：已经是这个值，不动
    if count <= 0 then
        state[field] = nil
    else
        state[field] = { item = item, count = count, dur = dur > 0 and dur or nil }
    end
-- 原料格换了内容，烧炼进度就作废（配方可能已经对不上）
    if field == "input" then state.cook = 0 end
    STLog("furnace set " .. tostring(key) .. " " .. field .. "="
        .. tostring(item) .. "x" .. tostring(count) .. " from=" .. tostring(from))
    if ST.cell ~= nil and math.floor(tonumber(ST.cell.col) or 0) == colI
        and math.floor(tonumber(ST.cell.row) or 0) == rowI
        and type(ST.Refresh) == "function" then
        MCF_Invoke(ST.Refresh)
    end
    return true
end
-- 往熔炉某个格子放 count 个；返回实际放进去的数量
-- dur（可选）：新占格时随物品带上的耐久（工具进熔炉不回满）
function ST.FurnaceAdd(field, item, count, dur)
    local state = ST.FurnaceState(true)
    if state == nil then return 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    if field == "input" then
        if not IsSmeltable(item) then return 0 end
    elseif field == "fuel" then
        if not IsFuel(item) then return 0 end
    elseif field ~= "output" then
        return 0
    end
    local maxStack = FURNACE_MAX_INPUT
    if field == "fuel" then maxStack = FURNACE_MAX_FUEL end
    if field == "output" then maxStack = FURNACE_MAX_OUTPUT end
    local stack = state[field]
    if type(stack) == "table" and stack.item == item then
        local room = maxStack - StackCount(stack)
        local add = math.min(room, count)
        if add <= 0 then return 0 end
        stack.count = StackCount(stack) + add
        ST.BroadcastState(state)
        return add
    end
    if stack ~= nil and StackCount(stack) > 0 then return 0 end
    local add = math.min(maxStack, count)
    state[field] = { item = item, count = add, dur = tonumber(dur) }
    ST.BroadcastState(state)
    return add
end
-- 从熔炉某个格子拿走 count 个；返回 (item, 实际拿出的数量)
function ST.FurnaceTake(field, count)
    local state = ST.FurnaceState(false)
    if state == nil then return nil, 0 end
    local stack = state[field]
    local have = StackCount(stack)
    if have <= 0 then return nil, 0 end
    count = math.floor(tonumber(count) or have)
    if count <= 0 or count > have then count = have end
    local item = stack.item
    local left = have - count
    if left > 0 then
        stack.count = left
    else
        state[field] = nil
    end
    ST.BroadcastState(state)
    return item, count
end
-- 写熔炉某一格（光标交换 / 拖动共用）：调用方已经算好最终数量
-- dur（可选）：写带耐久的物品时一起带上（工具进熔炉不回满）；没带且目标格
-- 还是同一件物品时保留旧耐久（残量回写不洗满）。
function ST.FurnaceSetSlot(field, item, count, dur)
    local state = ST.FurnaceState(true)
    if type(state) ~= "table" then return false end
    if field ~= "input" and field ~= "fuel" and field ~= "output" then return false end
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        state[field] = nil
        ST.BroadcastState(state)
        return true
    end
-- 没带 dur 且原格同物品且数量变少（残量回写）：沿用旧耐久；
-- 整格换入（同数量 / 空→满）不带 dur 时按满耐久，避免新工具继承旧伤
    local current = state[field]
    if dur == nil and type(current) == "table" and current.item == item
        and count < StackCount(current) then
        dur = tonumber(current.dur)
    end
    local keepDur = tonumber(dur)
    if field == "output" then
-- 产物格只出不进：允许“同物品、数量变少”（右键拿一半 / 全部拿走），
-- 但拒绝换物品或加数量 —— 否则右键拿一半时格子没扣，光标却多出一半。
        local currentCount = StackCount(current)
        if type(current) ~= "table" or current.item ~= item
            or count > currentCount then
            return false
        end
        state.output = { item = item, count = count, dur = keepDur }
        ST.BroadcastState(state)
        return true
    end
    if field == "input" and not IsSmeltable(item) then return false end
    if field == "fuel" and not IsFuel(item) then return false end
    local maxStack = FURNACE_MAX_INPUT
    if field == "fuel" then maxStack = FURNACE_MAX_FUEL end
    if count > maxStack then count = maxStack end
    state[field] = { item = item, count = count, dur = keepDur }
    ST.BroadcastState(state)
    return true
end
-- 产物格能装下多少（同种物品按上限叠）
function ST.FurnaceOutputRoom(item)
    local state = ST.FurnaceState(false)
    if state == nil then return FURNACE_MAX_OUTPUT end
    local stack = state.output
    if type(stack) ~= "table" or StackCount(stack) <= 0 then
        return FURNACE_MAX_OUTPUT
    end
    if stack.item ~= item then return 0 end
    return FURNACE_MAX_OUTPUT - StackCount(stack)
end
-- 熔炉点击（左键=整摞 / 右键=1 个）
-- "背包 -> 炉子" 和 "炉子 -> 背包" 两个方向都要处理：
-- · 点背包格：把东西搬进对应的炉子格（能不能放由 IsSmeltable / IsFuel 决定）；
-- · 点产物格：产物搬回背包；
-- · 点原料/燃料格：把东西退回背包。
local function ShiftOrOne(count, right)
    if right then return 1 end
    return count
end
-- 背包某格 -> 熔炉某格
-- rightOrCount：true = 只放 1 个，数字 = 放这么多，nil = 整摞
local function MoveInvToFurnace(slot, field, rightOrCount)
    local entry = B.InventorySlot(slot)
    if entry == nil then return false end
-- 目标格定了放哪种就只搬那种
    local want = entry.count
    if type(rightOrCount) == "number" then
        want = math.max(1, math.floor(rightOrCount))
    elseif rightOrCount == true then
        want = 1
    end
    if want > entry.count then want = entry.count end
-- 需求 2026-11-23：新占格时带上背包槽的耐久（工具进熔炉不回满）
    local moved = ST.FurnaceAdd(field, entry.item, want, entry.dur)
    STLog("put slot=" .. tostring(slot) .. " " .. tostring(entry.item) .. "x" .. tostring(entry.count) .. " field=" .. tostring(field) .. " want=" .. tostring(want) .. " moved=" .. tostring(moved))
-- 需求 2026-12-04：放不进去就静默退回，不再写「%s 不是燃料 / %s 不能烧」。
-- 那两句在"槽里已经压着另一种燃料/原料"时也会弹（熔岩桶本身就是燃料），
-- 说法是错的；只看格子没变就够了，跟原版一样不给文字。
    if moved <= 0 then
        return false
    end
    local left = entry.count - moved
    local okSlot
-- 需求 2026-11-22：残量回写带上原耐久（同物品保留规则兜底；工具本就进不了炉子，保险起见带上）
    if left > 0 then okSlot = B.SetInventorySlot(slot, entry.item, left, entry.dur)
    else okSlot = B.SetInventorySlot(slot, "", 0) end
-- 背包没扣掉：把刚放进炉子的那部分原样退回，绝不让同一样东西两边都有
    if okSlot == false then
        ST.FurnaceTake(field, moved)
        ST.status = StT("bag_write_failed")
        return false
    end
    ST.status = ""
    return true
end
-- 熔炉某格 -> 背包（先进包、再按实际进包数量扣炉子；进不去就原样留着）
-- rightOrCount：true = 只拿 1 个（老右键语义），数字 = 拿这么多，nil = 整摞
local function MoveFurnaceToInv(field, rightOrCount)
    local state = ST.FurnaceState(false)
    local stack = type(state) == "table" and state[field] or nil
    local have = StackCount(stack)
    if have <= 0 then
        ST.status = StT("slot_empty")
        return false
    end
    local item = stack.item
    local want = have
    if type(rightOrCount) == "number" then
        want = math.max(1, math.floor(rightOrCount))
    elseif rightOrCount == true then
        want = 1
    end
    if want > have then want = have end
-- 需求 2026-11-22：耐久带回背包（熔炉槽本无耐久概念，stack.dur 为 nil 时无效果）
-- 需求 2026-12-01：词条一起带（万一炉子里就是附魔件，取出来不能洗白）
    local moved, added, dropped, unplaced = MoveContainerToBag(item, want,
        StationNextTakeKey("furnace", item), stack.dur, stack.ench)
    STLog("take field=" .. tostring(field) .. " item=" .. tostring(item) .. " want=" .. tostring(want)
        .. " added=" .. tostring(added) .. " dropped=" .. tostring(dropped) .. " moved=" .. tostring(moved))
    if moved <= 0 then
        if ST.lastTakeCallOk == false then
            ST.status = StT("take_failed_furnace")
        else
            ST.status = StT("bag_full_furnace")
        end
        return false
    end
    local target = ST.FurnaceState(true)
    if type(target) == "table" then
        local left = have - moved
-- 需求 2026-11-23：残量回写带上原耐久（工具残量留在炉子里不回满）
        if left > 0 then
            target[field] = { item = item, count = left, dur = stack.dur, ench = stack.ench }
        else
            target[field] = nil
        end
        ST.BroadcastState(target)
    end
    if unplaced > 0 then
        ST.status = StT("bag_full_left_furnace", unplaced)
    elseif dropped > 0 then
        ST.status = StT("bag_full_dropped", dropped)
    else
        ST.status = ""
    end
    return true
end
-- 点背包格：智能判断往哪个炉子格放
function ST.ClickInventorySlot(slot, right)
    local entry = B.InventorySlot(slot)
    if entry == nil then return false end
-- 先试原料，再试燃料
    if IsSmeltable(entry.item) then
        return MoveInvToFurnace(slot, "input", right)
    end
    if IsFuel(entry.item) then
        return MoveInvToFurnace(slot, "fuel", right)
    end
    ST.status = StT("not_smeltable_fuel", B.ItemLabel(entry.item))
    return false
end
-- 点熔炉格
function ST.ClickFurnaceSlot(field, right)
    if field == "output" then
        return MoveFurnaceToInv("output", right)
    end
    return MoveFurnaceToInv(field, right)
end
-- Shift+点击熔炉格：整摞（右键拿一半）直接进背包，和箱子 Shift 操作一致
function ST.FurnaceShiftTake(field, right)
    local state = ST.FurnaceState(false)
    local stack = type(state) == "table" and state[field] or nil
    local have = StackCount(stack)
    if have <= 0 then
        ST.status = StT("slot_empty")
        return false
    end
    local want = have
    if right then want = math.max(1, math.ceil(have / 2)) end
    return MoveFurnaceToInv(field, want)
end
-- 兼容旧按钮：整摞放料 / 放燃料 / 取产物
function ST.FurnaceDumpBag(field)
    local moved = 0
    for slot = 1, 36 do
        local entry = B.InventorySlot(slot)
        if entry ~= nil then
            local add = ST.FurnaceAdd(field, entry.item, entry.count, entry.dur)
            if add > 0 then
                local left = entry.count - add
-- 需求 2026-11-22：残量回写带上原耐久
                if left > 0 then
                    B.SetInventorySlot(slot, entry.item, left, entry.dur)
                else
                    B.SetInventorySlot(slot, "", 0)
                end
                moved = moved + add
            end
        end
    end
    return moved
end
-- 导出本文件定义（后续文件经 E 解包）
E.IsFuel = IsFuel
E.IsSmeltable = IsSmeltable
