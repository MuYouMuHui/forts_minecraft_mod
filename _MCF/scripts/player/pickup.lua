-- player/pickup.lua —— 附近物品 -> 快捷栏（优先）-> 背包
-- ★ 拾取安全模型（需求：同一掉落物只允许被一名玩家拾取且仅生效一次）：
-- ① 本地只做两件事：只读查询（mcf_items_peek_near）+ 发拾取请求（MCF_PickupRequest）；
--    绝不在本地先把物品加进背包，也绝不本地删除世界掉落物 —— 这两步正是以前
--    "附近有几名玩家就刷出几份"的根源（每台机器各自加一份、各自删一份）。
-- ② 真正结算只发生在共同事件 MCF_PickupRequest -> ApplyPickup 里，
--    物品模块的 TakeStrict 用共同账本（taken / consumed / capacity）保证
--    "同一颗记录只发一份"，重复包 / 抢同一颗 / 晚到包都会被直接拒绝。
-- ③ 1 秒拾取间隔：本地按 PickupIntervalFrames 节流（25 帧 = 1 秒），
--    共同事件里还会用 rec.pickupUntilFrame 再校验一次，改客户端也绕不过去。
-- ④ 没有任何同步通道时（极端环境 / 单机退化）走同一套 TakeStrict 认领兜底：
--    先加包、再认领，认领失败立刻退回，任何情况下都不会凭空多出第二份。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
P.Pickup = P.Pickup or {}
local Pickup = P.Pickup
-- 拾取日志（写进 Forts 的 log.txt）：排查"捡到的和丢出去的对不上"用。
local function PickupVerbose()
    local cfg = nil
    if MCFActors ~= nil then cfg = MCFActors.Config or MCFActors.Settings end
    return type(cfg) == "table" and cfg.verbose == true
end
local function PickupLog(msg)
    msg = "[MCF.Pickup] " .. tostring(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, msg) end
end
-- 加载横幅：log 里出现这行才说明这份 pickup.lua 真的被加载了
PickupLog("pickup.lua loaded (strict claim v5)")
-- 1 秒拾取间隔（物理帧）：读物品模块配置，拿不到按 25 帧兜底
local function IntervalFrames()
    local cfg = (type(MCFItems) == "table") and MCFItems.Config or nil
    local n = math.floor(tonumber(cfg and cfg.PickupIntervalFrames) or 25)
    if n < 1 then n = 1 end
    return n
end
-- 当前共同物理帧：优先 data.mcfFrame（引擎按物理帧推进），退到调用方给的帧
local function SharedFrame(fallback)
    local frame = tonumber(type(data) == "table" and data.mcfFrame or nil)
    if frame == nil then frame = tonumber(fallback) end
    return math.floor(frame or 0)
end
-- 单颗掉落当前是否可捡（冷却 / 严格账本），只读共同数据
local function Ready(info, pid)
    if type(info) ~= "table" then return false end
    if type(mcf_items_pickup_delay) == "function" then
        local okG, gate = MCF_Invoke(mcf_items_pickup_delay, info, pid)
        if okG and (tonumber(info.age) or 0) < (tonumber(gate) or 0) then return false end
    end
    return (tonumber(info.count) or 0) > 0
end
-- 单机兜底：没有同步通道时本地结算，同样必须经过 TakeStrict 认领
local function LocalTake(actor, pid, id, frame)
    if type(mcf_items_get) ~= "function" or type(mcf_items_claim) ~= "function" then return 0 end
    local info = mcf_items_get(id)
    if not Ready(info, pid) then return 0 end
    local want = math.max(1, math.floor(tonumber(info.count) or 1))
    local added = P.AddItem(actor, info.item, want)
    added = math.max(0, math.min(want, math.floor(tonumber(added) or 0)))
    if added <= 0 then return 0 end
    local res = mcf_items_claim(info.id, added, pid, frame, 0)
    local granted = 0
    if type(res) == "table" and res.ok == true then
        granted = math.max(0, math.min(added, math.floor(tonumber(res.granted) or 0)))
    end
    if granted < added and type(P.RemoveItem) == "function" then
        MCF_Invoke(P.RemoveItem, actor, info.item, added - granted)
    end
    if granted <= 0 then return 0 end
    if type(P.Save) == "function" then MCF_Invoke(P.Save, actor, frame) end
    if P.UI ~= nil and type(P.UI.Refresh) == "function" then MCF_Invoke(P.UI.Refresh, actor) end
    return granted
end
function Pickup.Tick(actor, frame)
    if type(actor) ~= "table" then return 0 end
    frame = math.floor(tonumber(frame) or 0)
    local pid = actor.playerId or actor.id
    if pid == nil then return 0 end
    local key = tostring(pid)
    Pickup.nextFrame = Pickup.nextFrame or {}
    Pickup.sequences = Pickup.sequences or {}
-- 本地节流：1 秒一个批次（frame <= 0 是手动触发，不做节流）。
-- 帧号大幅回退（换局 / 中途加入从第 1 帧重新计数）时不沿用上一局的节流值。
    local nextFrame = tonumber(Pickup.nextFrame[key]) or 0
    if nextFrame > frame + 2500 then nextFrame = 0 end
    if frame > 0 and frame < nextFrame then return 0 end
    local cfg = MCFActors ~= nil and MCFActors.Config or nil
    local radiusCells = tonumber(cfg and cfg.pickupRadius) or 0.9
    if radiusCells <= 0 then radiusCells = 0.9 end
    local radius = radiusCells * (tonumber(actor.unit) or 128)
    local list = nil
    if type(mcf_items_peek_near) == "function" then
        local okP, got = MCF_Invoke(mcf_items_peek_near, actor.x, actor.y, radius, pid)
        if okP and type(got) == "table" then list = got end
    end
    if type(list) ~= "table" or #list == 0 then
-- 脚边没货：按 10 帧（0.4 秒）扫一次就够，不必每帧都遍历共同账本
        Pickup.nextFrame[key] = frame + 10
        return 0
    end
    local now = SharedFrame(frame)
-- 背包事务在途 / 本机预测与共同记录还没对齐时先不发请求：
-- 否则共同拾取写 slots 的时机正好撞上事务提交，事务会被 REJECT 打回。
    local net = MCFNet
    if type(net) == "table" then
        if type(net.pending) == "table" and net.pending[key] ~= nil then
            Pickup.nextFrame[key] = frame + 10
            return 0
        end
        if type(net.Canonical) == "function" and type(net.Build) == "function"
            and type(net.LocalRoot) == "function" then
            local common = net.Canonical(pid)
            local predicted = nil
            local okRoot, root = pcall(net.LocalRoot)
            if okRoot and type(root) == "table" and type(root.mcfPlayers) == "table" then
                predicted = root.mcfPlayers.byId[key]
            end
            if type(common) == "table" and predicted ~= nil
                and net.Build(key, predicted, common) ~= nil then
                Pickup.nextFrame[key] = frame + 10
                return 0
            end
        end
    end
-- 首选：把请求交给共同事件，由它做唯一一次结算
    if type(SendScriptEvent) == "function" then
        local rec = nil
        if type(MCFPlayers.Record) == "function" then
            local okR, got = MCF_Invoke(MCFPlayers.Record, pid)
            if okR then rec = got end
        end
        local generation = math.floor(tonumber(rec and rec.actionGeneration) or 0)
        local sent = 0
        for i = 1, math.min(#list, 8) do
            local it = list[i]
            if type(it) == "table" and it.id ~= nil then
                local sequence = math.max(tonumber(Pickup.sequences[key]) or 0,
                    tonumber(rec and rec.pickupSequence) or 0) + 1
                Pickup.sequences[key] = sequence
                local packet = table.concat({
                    tostring(pid), tostring(generation),
                    tostring(sequence), tostring(math.floor(tonumber(it.id) or 0)),
                }, "|")
                local okS = MCF_Invoke(SendScriptEvent, "MCF_PickupRequest",
                    string.format("%q", packet), MCF_Target("_mcf_players"), true)
                if okS then sent = sent + 1 end
            end
        end
        Pickup.nextFrame[key] = frame + IntervalFrames()
        if PickupVerbose() then
            PickupLog(string.format("request pid=%s frame=%d sent=%d seen=%d",
                tostring(pid), now, sent, #list))
        end
        return 0
    end
-- 兜底：没有任何同步通道，本机就是唯一实例 —— 直接走严格认领。
-- 包一层 SharedCall 让背包写入落在共同 data（否则只会写进本地预测副本，
-- 而没有发包通道时那份预测永远不会被提交）。
    local call = nil
    if type(MCFNet) == "table" and type(MCFNet.SharedCall) == "function" then
        call = MCFNet.SharedCall
    end
    local n = 0
    for i = 1, #list do
        local it = list[i]
        if type(it) == "table" and it.id ~= nil then
            if call ~= nil then
                local okC, got = MCF_Invoke(call, LocalTake, actor, pid, it.id, now)
                if okC then n = n + (tonumber(got) or 0) end
            else
                n = n + LocalTake(actor, pid, it.id, now)
            end
        end
    end
    Pickup.nextFrame[key] = frame + IntervalFrames()
    if PickupVerbose() then
        PickupLog(string.format("local pid=%s frame=%d taken=%d", tostring(pid), now, n))
    end
    return n
end
