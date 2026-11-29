-- blocks/bottle.lua —— 玻璃瓶：对着水方块右键装水，变成水瓶。
-- 和桶的区别：水方块不会被取走（原版口径），只换手里的那一件物品。
-- 背包交换复用玩家模块的同步背包接口，这里只做本地校验，绝不直接改共同状态。
Blocks.Bottle = {}
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local B = Blocks.Bottle
-- 统计：排错时看这两个数就知道右键链路有没有走到
B.fills = 0
B.lastFailReason = nil
-- 空瓶 -> 装水后的物品
local FILL_ITEM = "glass_bottle"
local FILLED_ITEM = "water_bottle"
-- 把选中格里的 fromItem 换成 toItem（玩家模块负责扣/给并广播）
local function SwapHeld(fromItem, toItem)
    if type(MCF_CallScript) ~= "function" then return false end
    local ok, swapped = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_bucket_swap", { fromItem, toItem }, false)
    return ok and swapped == true
end
-- 记一次失败原因（排错用，只留最后一条）
local function Fail(reason)
    B.lastFailReason = reason
    return false
end
-- 视线检查：与桶同一条射线判定（mining.lua 的 PathBlockedTo），失败不换背包
local function PathBlocked(col, row)
    if type(Blocks.Mining.PathBlockedTo) ~= "function" then return nil end
    local bc = Blocks.Mining.PathBlockedTo(col, row, Config.BucketPathCheck, true)
    return bc
end
-- 这一格是不是水（源头与流动格都算：原版拿瓶子在流动水里也能装）
local function IsWaterCell(col, row)
    local typeId = Blocks.TypeAt(col, row)
    if typeId == nil or typeId == 0 then return false end
    local def = Blocks.Get(typeId)
    return type(def) == "table" and def.liquid == "water"
end
-- 音效：和"空桶舀水"同一段（config/sound.lua 的 C.Bucket.fillWater）。
-- 水方块不变，没有方块编辑事件可搭，所以走一遍 MCF_BottleFill 共同事件：
-- 各端在同一帧读同一份玩家坐标各播一声（含本机），与桶的全端听感一致。
-- 右键来自 OnKey，直接 SendScriptEvent 会被引擎丢弃，必须走发件箱。
-- 发送失败只影响听感，不影响已经完成的换物，所以不因它回退。
local function BroadcastFillSound(pid)
    local key = tonumber(pid)
    if key == nil or key <= 0 then return false end
    local payload = tostring(math.floor(key))
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function" then
        return MCF_Invoke(Grid.Api.SendEventLater, "MCF_BottleFill", payload,
            MCF_Target("_mcf")) == true
    end
    if type(SendScriptEvent) ~= "function" then return false end
    local ok = MCF_Invoke(SendScriptEvent, "MCF_BottleFill",
        string.format("%q", payload), MCF_Target("_mcf"), true)
    return ok == true
end
-- 本机玩家 id（与床 / 商店 / 村民同一口径）
function B.LocalPid()
    if type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        local state = MCFActors.State
        local pid = tonumber(state.localPlayerId)
        if pid ~= nil then return math.floor(pid) end
        if type(state.controlled) == "table" then
            pid = tonumber(state.controlled.playerId)
            if pid ~= nil then return math.floor(pid) end
        end
    end
    return nil
end
-- 右键入口。返回 true = 这次右键被玻璃瓶吃掉（input.lua 不再往下走）。
function B.RightClick()
    B.lastFailReason = nil
    local held = Blocks.Mining.heldBlock
    if held ~= FILL_ITEM then return false end
    local col, row = GridGrid.MouseCell()
    if col == nil or row == nil then return Fail("no cell") end
    if not GridGrid.InRange(col, row) then return Fail("out of grid") end
    if type(Blocks.Mining.InReachAnyCell) ~= "function"
        or not Blocks.Mining.InReachAnyCell(col, row) then
        return Fail("too far")
    end
    if not IsWaterCell(col, row) then return Fail("no water") end
-- 视线检查：隔墙的水装不到；失败不动背包
    if PathBlocked(col, row) ~= nil then return Fail("path_blocked") end
-- 背包塞不下水瓶就整体失败（堆叠 64 只时水瓶 maxStack=1 要单独占格）
    if not SwapHeld(FILL_ITEM, FILLED_ITEM) then return Fail("swap failed") end
    B.fills = B.fills + 1
-- 手臂挥一下，给个"操作生效"的反馈（和桶收集同款）
    Blocks.Mining.lastPlaceAt = Util.SafeCall("GetRealTime")
    Blocks.Mining.lastPlaceItem = FILLED_ITEM
    BroadcastFillSound(B.LocalPid())
    return true
end