-- scripts/items/milk.lua —— 奶桶：空桶右键牛获得，饮用清空自身全部 BUFF
-- 交互：
--  · 右键牛：input.lua 在桶逻辑之前调 MCFMilk.RightClick，换手持物品并广播挤奶音。
--  · 右键饮用：MCFRegistry 的 item.use -> MCFMilk.Use；走共同事件扣奶桶、返空桶、
--    清空 vitals 里的药水 / 金苹果效果，并清掉本机 actor.buffs（含着火）。
-- 同步口径与药水一致：事件先在本机结算一次（SendScriptEvent 不保证回环到发送端），
-- 再发 MCF_MilkDrink；收端用 milkSeq 幂等，重复包不会重复扣物品 / 清 BUFF。
MCFMilk = MCFMilk or {}
local M = MCFMilk -- 本模块别名
-- 数值兜底转换：nil / NaN 返回 fallback
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 统一带前缀写日志
local function LogLine(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Milk] " .. tostring(text))
    end
end
-- 取当前本机控制的人物
local function LocalActor()
    if type(MCFActors) ~= "table" then return nil end
    if type(MCFActors.GetControlled) == "function" then
        local ok, actor = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(actor) == "table" then return actor end
    end
    return nil
end
-- 人物的稳定玩家键
local function PlayerIdOf(actor)
    if type(actor) ~= "table" then return nil end
    return math.floor(Num(actor.playerId or actor.id, 0))
end
-- 共同玩家记录
local function Canonical(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    return byId[tostring(pid)]
end
-- vitals 模块
local function Vitals()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.Vitals) ~= "table" then return nil end
    return MCFPlayers.Vitals
end
-- Forts 的向上符号（+1 或 -1）
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and Num(sign) == -1 then return -1 end
    end
    return 1
end
-- 一格的世界尺寸
local function Unit()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = Num(Grid.Grid.cellSize, 0)
        if n > 0 then return n end
    end
    return 128
end
-- 清空共同 vitals 里的全部效果（药水 / 吸收 / 再生 / 抗性 / 抗火）
-- 本地 actor.buffs 也清：着火、药水倍率这些表现与属性书都挂在那里。
local function ClearAllBuffs(pid, rec, v)
    if type(v) ~= "table" then return false end
    v.potionEffects = {}
    v.potionPoisonAt = 0
    v.potionDotAt = 0
    v.absorbHp = 0
    v.absorbMax = 0
    v.absorbUntil = 0
    v.regenLevel = 0
    v.regenUntil = 0
    v.regenCarry = 0
    v.resistLevel = 0
    v.resistUntil = 0
    v.fireResistUntil = 0
    if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
        local ok, list = MCF_Invoke(MCFActors.List)
        if ok and type(list) == "table" then
            local i
            for i = 1, #list do
                local snap = list[i]
                if type(snap) == "table" and math.floor(Num(snap.playerId, -1)) == pid then
                    local okA, actor = MCF_Invoke(MCFActors.Get, snap.id)
                    if okA and type(actor) == "table" and type(MCFPlayers.Buffs) == "table"
                        and type(MCFPlayers.Buffs.Clear) == "function" then
                        MCF_Invoke(MCFPlayers.Buffs.Clear, actor)
                    end
                end
            end
        end
    elseif type(MCFActors) == "table" and type(MCFActors.ByPlayerId) == "function" then
        local okA, actor = MCF_Invoke(MCFActors.ByPlayerId, pid)
        if okA and type(actor) == "table" and type(MCFPlayers.Buffs) == "table"
            and type(MCFPlayers.Buffs.Clear) == "function" then
            MCF_Invoke(MCFPlayers.Buffs.Clear, actor)
        end
    end
    LogLine("cleared buffs pid=" .. tostring(pid)
        .. " frame=" .. tostring(type(data) == "table" and data.mcfFrame or "?"))
    return true
end
-- 共同结算：扣 1 桶奶、返空桶、清效果。各端对同一 seq 只结算一次。
function M.ApplyPacket(params)
    local ps, ss, slotText = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)$")
    if ps == nil then return false end
    local pid = math.floor(tonumber(ps) or 0)
    local seq = math.floor(tonumber(ss) or 0)
    local slot = math.floor(tonumber(slotText) or 0)
    if pid <= 0 or seq <= 0 or slot <= 0 then return false end
    local rec = Canonical(pid)
    local vitals = Vitals()
    if type(rec) ~= "table" or vitals == nil then return false end
    if rec.online == false or rec.retired == true then return false end
    local v = vitals.Normalize(rec)
    if type(v) ~= "table" or v.dead == true then return false end
    if seq <= (tonumber(v.milkSeq) or 0) then return true end
    local consumed = 0
    local entry = (type(rec.slots) == "table") and rec.slots[slot] or nil
    if type(entry) == "table" and entry.item == "milk_bucket"
        and math.floor(Num(entry.count, 0)) >= 1
        and type(MCFPlayers.ConsumeItem) == "function" then
        local okC, got = MCF_Invoke(MCFPlayers.ConsumeItem, pid, "milk_bucket", 1, slot)
        if okC then consumed = math.max(0, math.floor(Num(got, 0))) end
    end
    -- 本地先结算时，其它端的背包广播可能已把奶桶换成空桶：
    -- 这时不再扣，但仍然要把共同效果清掉（事件才是清 BUFF 的权威）。
    ClearAllBuffs(pid, rec, v)
    v.milkSeq = seq
    if consumed > 0 and type(MCFPlayers.AddItem) == "function" then
        local okA, added = MCF_Invoke(MCFPlayers.AddItem, pid, "bucket", 1)
        if okA and type(MCFNet) == "table" and type(MCFNet.BumpInventory) == "function" then
            MCF_Invoke(MCFNet.BumpInventory, rec)
        end
        local rest = 1 - (okA and math.floor(Num(added, 0)) or 0)
        if rest > 0 and type(MCFItems) == "table"
            and type(MCFItems.SpawnBroadcast) == "function" then
            local x, y = Num(rec.x, 0), Num(rec.y, 0)
            MCF_Invoke(MCFItems.SpawnBroadcast, "bucket", rest, x, y,
                "milk-bucket:" .. tostring(pid) .. ":" .. tostring(seq),
                0, 0, 0.5, 0.85, tonumber(rec.dim) or 0, nil, nil)
        end
    end
    return true
end
-- 根 script.lua 的 MCF_MilkDrink 入口
function M.OnDrink(params)
    local ok, applied = pcall(M.ApplyPacket, params)
    return ok and applied == true
end
-- 是否有会抢右键的面板打开
local function UiOpen()
    if type(MCFPlayers) ~= "table" then return false end
    local P = MCFPlayers
    if type(P.UIState) == "table" and type(P.UIState.AnyOpen) == "function" then
        local ok, opened = MCF_Invoke(P.UIState.AnyOpen)
        if ok and opened == true then return true end
    end
    if type(P.UI) == "table" and type(P.UI.IsOpen) == "function" then
        local ok, opened = MCF_Invoke(P.UI.IsOpen)
        if ok and opened == true then return true end
    end
    if type(P.Workbench) == "table" and type(P.Workbench.IsVisible) == "function" then
        local ok, opened = MCF_Invoke(P.Workbench.IsVisible)
        if ok and opened == true then return true end
    end
    if type(P.UI) == "table" and type(P.UI.CallFunctions) == "function" then
        local opened = P.UI.CallFunctions("mcf_functions_station_visible", {})
        if opened == true then return true end
    end
    if type(MCFPotions) == "table" and type(MCFPotions.BrewIsOpen) == "function" then
        local ok, opened = MCF_Invoke(MCFPotions.BrewIsOpen)
        if ok and opened == true then return true end
    end
    return false
end
-- 发共同饮用事件：目标路径 + 空 filename 广播，最后直发兜底
local function SendEvent(packet)
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table" then return false end
    local target = (type(MCF_Target) == "function") and MCF_Target("_mcf") or nil
    local sent = false
    if type(Grid.Api.SendEventLater) == "function" then
        local ok, got = pcall(Grid.Api.SendEventLater, "MCF_MilkDrink", packet, target)
        if ok and got == true then sent = true end
        -- 目标路径和空 filename 广播都发：前者可能因本地文件夹 / 工坊编号路径分叉
        -- 死信，后者兜底；收端按 milkSeq 幂等。
        local ok2, got2 = pcall(Grid.Api.SendEventLater, "MCF_MilkDrink", packet, "")
        if ok2 and got2 == true then sent = true end
    end
    if not sent and type(Grid.Api.SendSyncPacket) == "function" then
        local ok, got = pcall(Grid.Api.SendSyncPacket, "MCF_MilkDrink", packet, "")
        sent = ok and got == true
    end
    return sent
end
-- 真正结算：读条走完后调用（也可在药水读条系统缺席时直接调用）。
-- 参数是按下右键时选中的槽位；这里重新按共同记录校验，避免读条期间换格。
function M.UseNow(slot)
    local actor = LocalActor()
    local pid = PlayerIdOf(actor)
    if pid == nil or pid <= 0 then return false end
    local rec = Canonical(pid)
    local vitals = Vitals()
    if type(rec) ~= "table" or vitals == nil then return false end
    local v = vitals.Normalize(rec)
    if type(v) ~= "table" or v.dead == true then return false end
    slot = math.floor(Num(slot, 0))
    if slot <= 0 then return false end
    -- 读条结束前若已经被别的广播换走，不能再凭空清一次 BUFF
    local entry = (type(rec.slots) == "table") and rec.slots[slot] or nil
    if type(entry) ~= "table" or entry.item ~= "milk_bucket" then return false end
    local seq = (tonumber(v.milkSeq) or 0) + 1
    local packet = string.format("%d|%d|%d", pid, seq, slot)
    -- 本机先结算，避免发送端收不到自己的事件；收端按 seq 去重。
    if M.ApplyPacket(packet) ~= true then return false end
    SendEvent(packet)
    return true
end
-- item.use 回调：右键开始喝奶读条；没有药水读条系统时才立即结算
function M.Use(ctx)
    if type(ctx) ~= "table" or tostring(ctx.item or "") ~= "milk_bucket" then return false end
    if UiOpen() then return false end
    local actor = LocalActor()
    local pid = PlayerIdOf(actor)
    if pid == nil or pid <= 0 then return false end
    local rec = Canonical(pid)
    local vitals = Vitals()
    if type(rec) ~= "table" or vitals == nil then return false end
    local v = vitals.Normalize(rec)
    if type(v) ~= "table" or v.dead == true then return false end
    local slot = nil
    if type(MCFActors.SelectedBagSlot) == "function" then
        local ok, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if ok and type(got) == "number" then slot = math.floor(got) end
    end
    if slot == nil or slot <= 0 then return false end
    -- 与药水共用同一套 2 秒读条：按下只起读条，满帧后才结算
    local P = (type(MCFPotions) == "table" and type(MCFPotions.Items) == "table")
        and MCFPotions.Items or nil
    if P ~= nil and type(P.DrinkHoldStart) == "function" then
        if type(P.DrinkHolding) == "function" and P.DrinkHolding() == true then
            if ctx ~= nil then ctx.handled = true end
            return true
        end
        if P.DrinkHoldStart("milk_bucket", slot) == true then
            if ctx ~= nil then ctx.handled = true end
            return true
        end
    end
    -- 兼容单机 / 药水模块未装载：没有读条就直接结算
    local okUse = M.UseNow(slot)
    if okUse and ctx ~= nil then ctx.handled = true end
    return okUse
end
-- 右键牛：空桶 -> 奶桶。只做本地预检，背包交换由玩家模块广播。
function M.RightClick()
    if type(Blocks) ~= "table" or type(Blocks.Mining) ~= "table" then return false end
    if Blocks.Mining.heldBlock ~= "bucket" then return false end
    if type(data) ~= "table" or type(data.mcfMobs) ~= "table" then return false end
    local actor = LocalActor()
    local pid = PlayerIdOf(actor)
    if pid == nil or pid <= 0 or type(actor) ~= "table" then return false end
    local mx, my = nil, nil
    if type(Grid) == "table" and type(Grid.Grid) == "table"
        and type(Grid.Grid.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(Grid.Grid.MouseWorld)
        if ok then mx, my = x, y end
    end
    if mx == nil or my == nil then return false end
    local unit, up = Unit(), UpSign()
    local viewDim = math.floor(Num(Blocks.viewDim, 0))
    local best, bestD = nil, nil
    local _, rec
    for _, rec in pairs(data.mcfMobs.list or {}) do
        if type(rec) == "table" and rec.alive == true
            and (rec.def == "animal_cow" or rec.def == "cow")
            and math.floor(Num(rec.dim, 0)) == viewDim then
            local rx, ry = Num(rec.x), Num(rec.y)
            if rx ~= nil and ry ~= nil then
                -- 牛脚底到头部约 1.34 格：用身体中段做点击盒，鼠标点在身上都算
                local bx, by = rx, ry + up * 0.7 * unit
                local dx, dy = mx - bx, my - by
                if math.abs(dx) <= 0.95 * unit and math.abs(dy) <= 0.95 * unit then
                    local pdx, pdy = rx - Num(actor.x, rx), ry - Num(actor.y, ry)
                    if math.abs(pdx) <= 4.5 * unit and math.abs(pdy) <= 3.5 * unit then
                        local d = dx * dx + dy * dy
                        if bestD == nil or d < bestD then
                            best, bestD = rec, d
                        end
                    end
                end
            end
        end
    end
    if best == nil then return false end
    local okS, swapped = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_bucket_swap", { "bucket", "milk_bucket" }, false)
    if not okS or swapped ~= true then
        LogLine("cow swap failed id=" .. tostring(best.id))
        return false
    end
    local f = math.floor(Num(type(data) == "table" and data.mcfFrame, 0))
    local token = "cowmilk:" .. tostring(best.id) .. ":" .. tostring(f)
    if type(Grid.Sound) == "table" and type(Grid.Sound.BroadcastEntity) == "function" then
        MCF_Invoke(Grid.Sound.BroadcastEntity, "cow", "milk", best.x, best.y, token)
    end
    LogLine("milked cow id=" .. tostring(best.id) .. " pid=" .. tostring(pid))
    return true
end
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function" then
    MCFRegistry.Bind("milk_bucket", "item.use", M.Use)
end
