-- state：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.world_runtime -- 本机模块上下文
-- grid/api.lua —— 网格生命周期 + 对外接口
-- 这一层依赖 grid/ 下所有模块，所以放在最后 dofile。
-- 引擎只认 script.lua 里的全局函数，生命周期全部转发到这里。
-- 分工：物理帧 Update 只做逻辑（建网格、读鼠标格、刷读数），
-- 渲染帧 OnDrawFrame 只画线。这样把绘制关掉时渲染开销真的是 0。
Grid.Api = {}
-- 群系草皮表最多等多少帧才退回默认草皮（25 帧/秒 → 600 ≈ 24 秒）
Grid.Api.GRASS_WAIT_FRAMES = 300
__MCF_SCOPE.Config = Grid.config
__MCF_SCOPE.Util = Grid.Utils
__MCF_SCOPE.GridGrid = Grid.Grid
__MCF_SCOPE.Cells = Grid.Cells
__MCF_SCOPE.Input = Grid.Input
__MCF_SCOPE.Hud = Grid.Hud
__MCF_SCOPE.Marks = Grid.Marks
__MCF_SCOPE.TerrainSample = Terrain.Sample
__MCF_SCOPE.TerrainDraw = Terrain.Draw
-- 返回统一的包：ok / data / err_msg
function __MCF_SCOPE.Ok(data)
    return { ok = true, data = data, err_msg = "" }
end
function __MCF_SCOPE.Fail(msg)
    return { ok = false, data = nil, err_msg = __MCF_SCOPE.Util.Ascii(msg) }
end
-- 进入对局时看到的第一帧（**只作诊断**，不再用于任何判定）。
-- ★ Load(gameStart) 的 gameStart 形参在引擎侧已弃用、**恒为 true**（开发者确认）；
-- 进入帧号同样不可靠：它是**本机**发散值 —— 中途加入的客户端首个物理帧可能是
-- 0/1（主机刚重开、追帧还没上来），全新一局的客户端也可能是 2（引擎预热）。
-- 用它判定"是否新局"会让某一端单独清掉共同方块改动 / 补抽共享随机池 /
-- 跳过地形生成 —— 三种结果都只在那一端发生，世界立刻分叉。
-- 本局身份现在只认 data.mcfBattle 标记 + 明确的新局事件（OnRestart），见下面。
Grid.Api.entryFrame = nil  -- 进入对局时看到的第一个 frame（诊断用）
function Grid.Api.SetEntryFrame(frame)  -- 记录进入帧（由 Grid.Api.OnLoad 调用）
    local f = tonumber(frame)
    if f ~= nil and f == f then Grid.Api.entryFrame = math.floor(f) end
    return Grid.Api.entryFrame
end
-- ── 本局身份标记（同步规范 §5.2 / §7.7）────────────────────────────────
-- 标记是**共同状态**：写在 data 里，各端读到的是同一份结论。
-- 它只在两种时机建立 / 作废：
--   · 第一次物理 Update（data 已经由引擎恢复完，写进去才算数）
--   · OnRestart（唯一公认的"明确新局事件"，只置空 + 打旗标，不建表）
Grid.Api.BATTLE_VERSION = 1
-- 无标记时，最多等这么多帧再下"全新一局"的结论。
-- ★ 退出重进 / 中途加入时，引擎恢复 data 是异步的：第一个物理帧 data 往往
--   还是空表。此时按"没有任何痕迹"判成新局，会把**正在进行的对局**当成
--   新开一局 —— 地形重新生成、方块历史清空、经验账本从零开始（用户看到的
--   "退出对局重新加入后经验清零"）。所以先等快照落地，等不到才认新局。
Grid.Api.BATTLE_WAIT_FRAMES = 200
-- data 里的共同快照是否已经落地：玩家记录表是最早送到的一手数据。
-- 导出成 Grid.Api.BattleDataArrived，ApplyBattleInit 的"清共同表"分支也要用它守卫。
function Grid.Api.BattleDataArrived()
    if type(data) ~= "table" then return false end
    local ps = data.mcfPlayers
    if type(ps) == "table" then
        local byId = ps.byId
        if type(byId) == "table" and next(byId) ~= nil then return true end
        local owners = ps.primaryByOwner
        if type(owners) == "table" and next(owners) ~= nil then return true end
    end
    return Grid.Api.HasBattleTraces()
end
local BattleDataArrived = Grid.Api.BattleDataArrived
-- 读本局标记（只读；没有就返回 nil，不补建）
function Grid.Api.BattleMark()
    if type(data) ~= "table" then return nil end
    local mark = data.mcfBattle
    if type(mark) ~= "table" then return nil end
    return mark
end
-- data 里有没有"上一版本留下的对局痕迹"：没有标记时靠它区分
-- "全新一局"和"没有标记的旧档"。宁可把旧档当已有对局（不清、不抽、不生成），
-- 也不能把旧档当新局 —— 那会把玩家的世界擦掉一截，且无法回滚。
-- ★ 不含 mcfWorld：那是 Load 阶段就会补建的序号表，代表不了"世界跑过"。
function Grid.Api.HasBattleTraces()
    if type(data) ~= "table" then return false end
    if Grid.Api.HasBattleResults() then return true end
    if type(data.mcfGeneration) == "table" then return true end
    if type(data.mcfBiomes) == "table" then return true end
    local edits = data.mcfBlockEdits
    if type(edits) == "table" and next(edits) ~= nil then return true end
    local acts = data.mcfBlockActions
    if type(acts) == "table" and next(acts) ~= nil then return true end
    return false
end
-- 确立 / 读取本局标记。返回 true = 本帧刚确立**全新一局**。
-- ★ 只在物理 Update 里调用：data 的读写只允许出现在物理帧。
-- 三种输入分别落成三种结论：
--   · data.mcfBattleNew == true  → OnRestart 打过旗标：明确的新局，fresh = true
--   · data 有痕迹但没标记         → 无标记旧档：已有对局，fresh = false
--   · data 什么都没有             → 全新一局，fresh = true
function Grid.Api.EnsureBattle(frame)
    if type(data) ~= "table" then return false end
    local mark = data.mcfBattle
    if type(mark) == "table" then
        if tonumber(mark.version) ~= Grid.Api.BATTLE_VERSION then
-- 旧版本标记：就地升级结构，仍然算"已有对局"（绝不因为版本号变成新局）
            mark.version = Grid.Api.BATTLE_VERSION
            if mark.startedFrame == nil then
                mark.startedFrame = math.floor(tonumber(frame) or 0)
            end
        end
-- 第一次问到时把标记里的 fresh 记成**粘性结论**（本局之内不再改变）；
-- 之后每次问都读这一份，避免"标记里的 fresh 已经抹掉"导致结论翻转。
        if Grid.Api.battleFresh == nil then
            Grid.Api.battleFresh = (mark.fresh == true)
        end
-- fresh 只在确立的那一帧有意义：读过就抹掉，避免"迟到的一帧"再触发清理
        mark.fresh = nil
        Grid.Api.battleReady = true
        return false
    end
    local fresh
    if data.mcfBattleNew == true then
-- ★ OnRestart 每次进对局都会被引擎调（真新局和重进都一样），这个旗标不能
--   单独当"新局"的铁证。先等共同快照落地：快照里有痕迹 => 这是重进，
--   撤销旗标按已有对局处理；否则才是真新局。
        if not BattleDataArrived() then
            local left = tonumber(Grid.Api.battleWaitLeft)
            if left == nil then left = Grid.Api.BATTLE_WAIT_FRAMES end
            if left > 0 then
                Grid.Api.battleWaitLeft = left - 1
                Grid.Api.battleDeferred = true
                return false
            end
        elseif Grid.Api.HasBattleTraces() then
            data.mcfBattleNew = nil
        end
        fresh = true
    else
-- ★ 快照还没到：暂缓判定，别把在跑的对局当新局
--   （重进 / 中途加入的 data 是异步恢复的，首帧常常只有空表）
        if not BattleDataArrived() then
            local left = tonumber(Grid.Api.battleWaitLeft)
            if left == nil then left = Grid.Api.BATTLE_WAIT_FRAMES end
            if left > 0 then
                Grid.Api.battleWaitLeft = left - 1
                Grid.Api.battleDeferred = true
                return false
            end
        end
        fresh = not Grid.Api.HasBattleTraces()
    end
    Grid.Api.battleDeferred = nil
-- ★ 没等到快照就下的"新局"结论只留在本机（battleFresh），**不写进共同标记**：
--   否则这份没经确认的结论会被同步给其他端，让下一次重进也跟着清一遍。
    local confirmed = BattleDataArrived()
    data.mcfBattle = {
        version = Grid.Api.BATTLE_VERSION,
        fresh = (confirmed and fresh) or nil,
        startedFrame = math.floor(tonumber(frame) or 0),
    }
    data.mcfBattleNew = nil
    Grid.Api.battleFresh = fresh
    Grid.Api.battleReady = true
    return fresh
end
-- 本局是否"刚确立的新局"（同一次 Update 里后续步骤读它）。
-- 还没确立时给保守答案：没有痕迹才算新局。
function Grid.Api.IsNewBattle()
    if Grid.Api.battleFresh ~= nil then return Grid.Api.battleFresh == true end
    local mark = Grid.Api.BattleMark()
    if mark ~= nil then return mark.fresh == true end
    return not Grid.Api.HasBattleTraces()
end
function Grid.Api.HasBattleResults()  -- data 里是否已有本局投票结算的痕迹
    if type(data) ~= "table" then return false end
    local modeVote = data.mcfModeVote
    if type(modeVote) == "table" and modeVote.phase == "done" then return true end
    local detailVote = data.mcfDetailVote
    if type(detailVote) == "table" and detailVote.phase == "done" then return true end
    if type(data.mcfDetail) == "table" then return true end
    if type(data.mcfMode) == "string" then return true end
    if tonumber(data.mcfRespawnSeconds) ~= nil then return true end
    if type(data.mcfDeathDropMode) == "string" then return true end
    if type(data.mcfProtect) == "table" then return true end
-- 空间遮罩开关：只有本文件写得出布尔值，出现即代表本局已结算过（重进判据）
    if type(data.mcfMaskEnabled) == "boolean" then return true end
    return false
end
-- 每局开始：网格还没建，等 Update 里懒建
function Grid.Api.EnsureWorldSerial(bump)
    if type(data) ~= "table" then data = {} end
    local w = data.mcfWorld
    if type(w) ~= "table" then
        local legacy = tonumber(data.mcfWorldSerial)
        local n = math.max(1, math.floor(legacy or 1))
        w = { serial = n, count = n }
        data.mcfWorld = w
        data.mcfWorldSerial = nil
        return w
    end
    w.serial = math.max(1, math.floor(tonumber(w.serial) or 1))
    w.count = math.max(w.serial, math.floor(tonumber(w.count) or w.serial))
    if bump == true then
        w.serial = w.serial + 1
        w.count = w.count + 1
    end
    return w
end
-- 读世界序号（只读；没有 data 时返回 0）
function Grid.Api.WorldSerial()
    if type(data) ~= "table" then return 0 end
    local w = data.mcfWorld
    local n = (type(w) == "table") and tonumber(w.serial) or nil
    if n == nil then n = tonumber(data.mcfWorldSerial) end
    if n == nil or n ~= n then return 0 end
    return math.floor(n)
end
-- 以内层 Lua 参数字符串的字节数限长，包含引号和转义。
Grid.Api.SyncConfig = { paramBytes = 112, outboxPerFrame = 16, bulkPerFrame = 2, bulkMax = 5121 }
-- 持续补发仅在实时多人战局启动。
function Grid.Api.SyncMultiplayer()
    return type(GetGameMode) == "function" and GetGameMode() == "Multiplayer"
        and (type(InReplay) ~= "function" or not InReplay())
end
-- 房主资格只用于发送，不决定正常玩法写入。
function Grid.Api.IsSyncHost()
    return type(GetLocalClientIndex) == "function" and GetLocalClientIndex() == 0
end
-- 校验新协议的引擎参数长度。
function Grid.Api.IsSyncPacket(packet)
    return type(packet) == "string" and #string.format("%q", packet) <= Grid.Api.SyncConfig.paramBytes
end
-- 在当前脚本的物理帧发送短事件。
function Grid.Api.SendSyncPacket(name, packet, script)
    if type(SendScriptEvent) ~= "function" or not Grid.Api.IsSyncPacket(packet) then return false end
    return MCF_Invoke(SendScriptEvent, name, string.format("%q", packet), script, true) == true
end
-- 整数滚动校验，用于发现截断与传输错误。
function Grid.Api.SyncHash(text)
    local hash = 0.0 -- 53 位浮点精度内的整数运算
    for i = 1, #text do hash = (hash * 131 + text:byte(i)) % 2147483647 end
    return math.floor(hash)
end
-- 玩法与追帧分开排队，补发不阻挡互动事件。
function Grid.Api.ResetSyncQueues()
    Grid.Api.Outbox, Grid.Api.BulkOutbox = {}, {}
    Grid.Api.resyncHostNext, Grid.Api.resyncRound, Grid.Api.resyncNotice = 0, nil, nil
    Grid.Api.resyncTries, Grid.Api.resyncNextFrame, Grid.Api.resyncDone = 0, nil, false
end
Grid.Api.ResetSyncQueues()
-- 批量补发要先预留整批位置。
function Grid.Api.CanQueueBulk(count)
    return #Grid.Api.BulkOutbox + count <= Grid.Api.SyncConfig.bulkMax
end
-- 把待发送消息统一存为已检查的短载荷。
local function Enqueue(queue, limit, name, payload, script)
    if #queue >= limit or not Grid.Api.IsSyncPacket(payload) then return false end
    queue[#queue + 1] = { name = name, payload = payload, script = script or MCF_Target("_mcf") }
    return true
end
-- 普通玩法发件箱不会被重进分片占用。
function Grid.Api.SendEventLater(name, payload, script)
    return Enqueue(Grid.Api.Outbox, 256, name, tostring(payload or ""), script)
end
-- 重进补发每帧最多发送少量分片。
function Grid.Api.SendBulkEvent(name, payload, script)
    return Enqueue(Grid.Api.BulkOutbox, Grid.Api.SyncConfig.bulkMax, name, payload, script)
end
-- 连续发送失败只阻塞自己的队列，达到上限后留痕。
local function Flush(queue, budget)
    local n = 0 -- 本帧已发送数量
    for _ = 1, budget do
        local e = queue[1] -- 同一队列保持先入先出
        if not e then break end
        if not Grid.Api.SendSyncPacket(e.name, e.payload, e.script) then
            e.tries = (e.tries or 0) + 1
            if e.tries >= 25 then
                table.remove(queue, 1)
                if type(LogToFile) == "function" then MCF_Invoke(LogToFile, "[MCF.Outbox] drop name=" .. e.name) end
            end
            break
        end
        table.remove(queue, 1)
        n = n + 1
    end
    return n
end
-- 在主包物理帧同时推进两个发送通道。
function Grid.Api.FlushOutbox()
    if type(SendScriptEvent) ~= "function" then return 0 end
    return Flush(Grid.Api.Outbox, Grid.Api.SyncConfig.outboxPerFrame)
        + Flush(Grid.Api.BulkOutbox, Grid.Api.SyncConfig.bulkPerFrame)
end
function Grid.Api.IsGameStarted()
    local first = tonumber(Grid.Api.firstSeenFrame)
-- 引擎跑过至少一帧 Update 就算"战局已开始"。
    return first ~= nil
end
-- 回来后先从引擎 data 恢复，随后请求有限的增量补发。
local resyncTriesMax, resyncRetryFrames = 20, 150 -- 请求预算与退避
function Grid.Api.ResyncStep(frame)
    if Grid.Api.resyncDone or not Grid.Api.SyncMultiplayer() or Grid.Api.IsSyncHost()
        or Grid.Api.terrainFromData ~= true then return end
    if Grid.Api.resyncNotice then
        Grid.Api.CheckResyncNotice(frame)
        if Grid.Api.resyncNotice or Grid.Api.resyncDone then return end
    end
    if not __MCF_SCOPE.GridGrid.IsReady() or not Terrain.Sample.done then return end
    local recv = Grid.BlockSync.resyncRecv -- 在途轮次有进展时不耗请求预算
    if recv and recv.last then
-- 一页收齐 = 后面可能还有页（分页补发）：短等 25 帧就续请求；
-- 页内还不齐就按老口径退避，别把请求预算打光
        local settled = (recv.seenCount == recv.total)
        local wait = settled and 25 or resyncRetryFrames
        if frame - recv.last <= wait then return end
    end
    if frame < (Grid.Api.resyncNextFrame or 0) then return end
    if Grid.Api.resyncTries >= resyncTriesMax then
        Grid.Api.resyncDone = true
        if type(LogToFile) == "function" then MCF_Invoke(LogToFile, "[MCF.BlockSync] resync retry limit") end
        return
    end
    if Grid.Api.SendEventLater("MCF_WorldResyncRequest",
        GetLocalClientIndex() .. "|" .. Grid.Api.WorldSerial(), MCF_Target("_mcf")) then
        Grid.Api.resyncTries = Grid.Api.resyncTries + 1
        Grid.Api.resyncNextFrame = frame + resyncRetryFrames
    end
end
-- 同一轮对所有重进端有效；上一轮仍在出站时不生成新轮次。
function Grid.Api.ResyncRespond(params)
    if not Grid.Api.IsSyncHost() or not Grid.Api.IsSyncPacket(params) then return false end
    local c, w = params:match("^(%d+)|(%d+)$") -- 请求端与局号
    local client, serial, frame = tonumber(c), tonumber(w), tonumber(data.mcfFrame) or 0
    if not client or client < 1 or client > 15 or serial ~= Grid.Api.WorldSerial()
        or frame < (Grid.Api.resyncHostNext or 0) or #Grid.Api.BulkOutbox > 0 or not Terrain.Sample.done then return false end
-- ★ 分页补发：整张改动表可能远超一页的容量（resyncMax 包）。旧实现只发一轮、
--   装不下的格直接丢，却照样报"完成" —— 长局重进必然少一截方块。
--   现在游标存在 Grid.Api.resyncJob 里，跨请求继续翻页；只有翻完才发完成消息。
--   游标是本机状态，**绝不写 data**（这条路径只有房主走）。
    local job = Grid.Api.resyncJob
    if type(job) == "table" and job.client ~= client then job = nil end
    local cells, packets, round, newJob = Grid.BlockSync.BroadcastAll(job)
    if not round then return false end
    newJob.client = client
    Grid.Api.resyncJob = newJob
    local last = newJob.done == true
    local containers = 0
-- 容器数据只在最后一页补：分页补发中途不需要反复搬同一份容器内容
    if last then
        local ok, chunks = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
            "mcf_container_resync_packets", { serial, frame }, nil)
        containers = ok and type(chunks) == "table" and #chunks or 0 -- 共用出站确认
        if containers > 1024 or not Grid.Api.CanQueueBulk(containers + 1) then containers = 0 end
        for i = 1, containers do Grid.Api.SendBulkEvent("MCF_ContainerRepair", chunks[i]) end
        MCF_Invoke(mcf_items_resync_broadcast)
    end
-- 还有下一批：给客户端留出"继续请求"的窗口（比整轮重试短得多）
    local waitFrames = last and resyncRetryFrames or 50
    Grid.Api.resyncHostNext = frame + math.ceil((packets + containers + 1) / Grid.Api.SyncConfig.bulkPerFrame) + waitFrames
    if not last then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.BlockSync] resync page client=%d round=%d cells=%d packets=%d cursor=%d",
                client, newJob.rounds, cells, packets, newJob.cursor or 0))
        end
        return true
    end
    Grid.Api.resyncJob = nil
-- 完成消息带整次作业的摘要：轮数 / 格数 / 包数（第 6~8 段，旧客户端不认就退回 5 段校验）
    return Grid.Api.SendBulkEvent("MCF_WorldResyncDone", table.concat({
        serial, round, newJob.cells or cells, newJob.packets or packets, containers,
        newJob.jobId or round, newJob.rounds or 1 }, "|"))
end
-- 收发走主包事件，容器数据仍由其所属脚本校验并提交。
function MCF_ContainerRepair(packet)
    if Grid.Api.IsSyncHost() or Grid.Api.terrainFromData ~= true or not Grid.Api.IsSyncPacket(packet) then return false end
    local w = tonumber(packet:match("^(%d+)|"))
    if w ~= Grid.Api.WorldSerial() then return false end
    return MCF_CallScript(MCF_Target("_mcf_functions"), -1, "MCF_ContainerSync", { packet, tonumber(data.mcfFrame) or 0 }, false)
end
-- 完成通知可以先到；方块与容器分片都按相同轮次确认。
-- ★ 分页补发的完成消息多带三段：作业号 / 轮数 / 整次作业的格数·包数，
--   收端拿 Sync.resyncJob 的累计值对摘要 —— 少一页就对不上，会重新请求，
--   不会再出现"只到了一半却报成功"（同步规范 §7.7）。
function Grid.Api.ResyncMarkDone(params)
    if Grid.Api.IsSyncHost() or Grid.Api.terrainFromData ~= true or not Grid.Api.IsSyncPacket(params) then return false end
    local w, t, c, p, n, j, rounds = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$")
    if w == nil then
        w, t, c, p, n = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$")  -- 旧 5 段
    end
    local stamp, cells, packets, containers = tonumber(t), tonumber(c), tonumber(p), tonumber(n)
    local jobId, roundCount = tonumber(j), tonumber(rounds)
    local frame = tonumber(data.mcfFrame) or 0
    if tonumber(w) ~= Grid.Api.WorldSerial() or not stamp or stamp <= (Grid.Api.resyncRound or -1)
        or not cells or not packets or not containers or stamp > frame + 1 or frame - stamp > 3000
        or packets > Grid.BlockSync.CFG.resyncMax * 256 or containers > 1024 then return false end
    Grid.Api.resyncRound = stamp
    Grid.Api.resyncNotice = { round = stamp, cells = cells, packets = packets, containers = containers,
        jobId = jobId, rounds = roundCount, deadline = frame + 150 }
    return Grid.Api.CheckResyncNotice(frame)
end
-- 到货不全时保留引擎状态，等待下一轮补发。
function Grid.Api.CheckResyncNotice(frame)
    local want, recv = Grid.Api.resyncNotice, Grid.BlockSync.resyncRecv
    if not want then return false end
-- 摘要核对：最后一页必须齐（part 1..total 全到、无失败、无等待），
-- 且整次作业的轮数 / 格数 / 包数与房主报的一致。
    local job = Grid.BlockSync.resyncJob
    local jobOk = true
    if want.rounds ~= nil and want.rounds > 0 then
        jobOk = (type(job) == "table"
            and tonumber(job.rounds) == want.rounds
            and tonumber(job.cells) == want.cells
            and tonumber(job.packets) == want.packets)
    end
    local blocks = want.packets == 0 or (recv and recv.round == want.round
        and recv.seenCount == recv.total
        and recv.failed == 0 and next(recv.waiting) == nil and jobOk)
    local containers = want.containers == 0 -- 空轮没有容器正文
    if blocks and not containers then
        local script, serial = MCF_Target("_mcf_functions"), Grid.Api.WorldSerial()
        local args = { serial, want.round, want.containers }
        local candidates = MCF_CallScript(script, -1, "mcf_container_repair_candidates", args, nil)
        if type(candidates) == "table" then
            local allowed, edits = {}, data.mcfBlockEdits or {}
            for i = 1, #candidates do
                local c = candidates[i]
                local kind, col, row = c[1], tonumber(c[2]), tonumber(c[3])
                local block = Grid.BlockSync.NameAt(0, col, row)
                local edit = edits[Blocks.EditKey(0, col, row)]
                if (not edit or (tonumber(edit.frame) or 0) <= want.round) and
                    ((kind == "H" and block == "chest") or (kind == "F" and (block == "furnace" or block == "furnace_lit"))) then
                    allowed[tostring(i)] = true
                end
            end
            args[4] = allowed
            containers = MCF_CallScript(script, -1, "mcf_container_repair_commit", args, false) == true
        end
    end
    if blocks and containers then
        Grid.Api.resyncNotice, Grid.Api.resyncDone = nil, true
        return true
    end
    if frame >= want.deadline then
        Grid.Api.resyncNotice = nil
        Grid.Api.resyncNextFrame = frame + 75
        if type(LogToFile) == "function" then MCF_Invoke(LogToFile, "[MCF.BlockSync] incomplete round=" .. want.round) end
    end
    return false
end
function Grid.Api.IsWorldReady()
    local okGrid, readyGrid = MCF_Invoke(__MCF_SCOPE.GridGrid.IsReady)
    if not okGrid or readyGrid ~= true then return false end
    if Grid.Api.worldTrusted ~= true then return false end
    local total = 0
    if type(Blocks) == "table" and type(Blocks.Total) == "function" then
        local okTotal, n = MCF_Invoke(Blocks.Total)
        if okTotal then total = tonumber(n) or 0 end
    end
    return total > 0
end
-- 地形快照与还原（重进游戏不重置地图）
Grid.Api.SNAPSHOT_FRAMES = 125
-- 上一次快照时的 Blocks.revision；nil = 还没存过
Grid.Api.snapshotRevision = nil
-- 本地方块表是否"可信"（自己生成的 / 从快照成功还原的）。
Grid.Api.worldTrusted = false
-- 哪些维度自上次快照后变过：dim -> true
-- 用每维度 revision 与上次落盘时记下的值比较，只有真变过的维度才值得导出
function Grid.Api.DirtyDims()
    local dirty = {}
    local marks = Grid.Api.dimSnapshotRevision
    if type(marks) ~= "table" then marks = {}; Grid.Api.dimSnapshotRevision = marks end
    local dim, entry
    for dim, entry in pairs(Blocks.Dims) do
        if (entry.count or 0) > 0 or dim == (Blocks.viewDim or 0) then
            if marks[dim] ~= entry.revision then dirty[dim] = true end
        end
    end
    return dirty
end
-- 记下某维度已经落盘到哪个 revision
function Grid.Api.MarkDimSnapshotted(dim, revision)
    local marks = Grid.Api.dimSnapshotRevision
    if type(marks) ~= "table" then marks = {}; Grid.Api.dimSnapshotRevision = marks end
    marks[tonumber(dim) or 0] = tonumber(revision) or 0
end
-- data 里是否有"本局"的有效快照（serial 对得上且内容非空）
function Grid.Api.HasSnapshot()
    if type(data) ~= "table" then return false end
    local w = data.mcfWorld
    if type(w) ~= "table" then return false end
    if type(Grid.Api.EnsureWorldSerial(false).terrain) ~= "string" or Grid.Api.EnsureWorldSerial(false).terrain == "" then return false end
    local serial = tonumber(Grid.Api.EnsureWorldSerial(false).terrainSerial)
    if serial ~= nil and serial ~= Grid.Api.WorldSerial() then return false end
    return true
end
-- ===== 维度地形归属：非主世界的世界数据存在各自的维度模组里 =====
-- 用户要求："其他维度存在对应的维度模组内，比如下届维度就存放在下届模组内"。
-- 每个脚本的 data 表由引擎**各自**自动写入并还原（见 API 文档 "automatically
-- written and restored by the game for each script"），所以只有把下界的游程
-- 文本存进 _MCF_nether 自己的 data，卸载那个模组时它才会跟着一起走。
-- ★ 本地槽（data.mcfWorld.dims）继续保留：老存档只有本地槽，镜像读不到时
--   还得靠它；新存档两边都写，谁在就信谁。
local DIM_OWNER_TOKEN = { nether = "_mcf_nether", ["end"] = "_mcf_end" }
-- 维度索引 -> 归属模组 token；没有独立模组的维度（主世界 / 未分包）返回 nil
local function DimOwnerToken(index)
    if type(Dim) ~= "table" or type(Dim.DefByIndex) ~= "function" then return nil end
    local def = Dim.DefByIndex(index)
    if type(def) ~= "table" then return nil end
    return DIM_OWNER_TOKEN[def.key]
end
-- 把一份游程文本镜像给归属模组；成功返回 true
local function MirrorStoreTerrain(index, text, count)
    local token = DimOwnerToken(index)
    if token == nil then return false end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return false end
    local target = MCF_Target(token)
    if target == nil then return false end
-- 跨脚本返回值只认表（裸数字/布尔经编组可能变 nil），接端返回 { ok = true }
    local ok, ret = MCF_Invoke(MCF_CallScript, target, -1, "mcf_dim_store_terrain",
        { math.floor(index), text, Grid.Api.WorldSerial(), math.floor(tonumber(count) or 0) }, nil)
    return ok and type(ret) == "table" and ret.ok == true
end
-- 向所有归属模组要一遍地形槽，合成 { ["<index>"] = { terrain, terrainCount } }
local function MirrorLoadTerrain()
    local out = nil
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return out end
    local key, token
    for key, token in pairs(DIM_OWNER_TOKEN) do
        if key ~= nil then
            local target = MCF_Target(token)
            if target ~= nil then
                local ok, ret = MCF_Invoke(MCF_CallScript, target, -1, "mcf_dim_load_terrain", {}, nil)
                if ok and type(ret) == "table" and type(ret.slots) == "table" then
                    local i
                    for i = 1, #ret.slots do
                        local slot = ret.slots[i]
                        local index = type(slot) == "table" and math.floor(tonumber(slot.index) or 0) or 0
                        if index > 0 and type(slot.terrain) == "string" and slot.terrain ~= "" then
-- 世代号必须对得上：维度模组的 data 比核心模组的存档活得更久
-- （换局时它不会自动清空），不加这道校验，上一局的下界会被还原进本局。
                            local slotSerial = tonumber(slot.serial)
                            if slotSerial == nil or slotSerial == Grid.Api.WorldSerial() then
                                out = out or {}
                                out[tostring(index)] = {
                                    terrain = slot.terrain,
                                    terrainCount = math.floor(tonumber(slot.terrainCount) or 0),
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end
-- 立即把当前视图维度的方块表写进 data；成功返回 true
-- 维度 0 沿用旧的 terrain 槽，其它维度写进 dims["<index>"]，旧存档天然就是"只有主世界"
function Grid.Api.SnapshotTerrain()
    if type(data) ~= "table" then return false end
    if not __MCF_SCOPE.GridGrid.IsReady() then return false end
    if Grid.Api.worldTrusted ~= true then return false end
    local dim = Blocks.viewDim or 0
    local text = Blocks.ExportTerrain()
    if text == nil then return false end
    local w = Grid.Api.EnsureWorldSerial(false)
    if dim == 0 then
        w.terrain = text
        w.terrainSerial = Grid.Api.WorldSerial()
        w.terrainRevision = nil  -- 本地缓存版本不进入共享存档
        w.terrainCount = Blocks.Total()
    else
        local dims = w.dims
        if type(dims) ~= "table" then dims = {}; w.dims = dims end
-- 世代号变了就把整套扩展维度作废：半个旧世界比没有更危险
        if w.dimsSerial ~= Grid.Api.WorldSerial() then
            dims = {}
            w.dims = dims
            w.dimsSerial = Grid.Api.WorldSerial()
        end
        dims[tostring(math.floor(dim))] = {
            terrain = text,
            terrainCount = Blocks.Total(),
        }
-- 再往归属模组镜像一份：这一步失败不影响本地槽，只是把数据搬到
-- 真正属于它的模组里去（下界 -> _MCF_nether，末地 -> _MCF_end）
        if MirrorStoreTerrain(dim, text, Blocks.Total()) then
            Grid.Api.dimMirrorOk = (Grid.Api.dimMirrorOk or 0) + 1
        end
    end
    Grid.Api.snapshotRevision = Blocks.revision or 0
    Grid.Api.terrainExported = true
    Grid.Api.MarkDimSnapshotted(dim, Blocks.dimRevision)
    return true
end
-- 把某个已建表的维度刷进 data（快照轮转用）
function Grid.Api.SnapshotDim(dim)
    local index = tonumber(dim) or 0
    local previous = Blocks.SetViewDim(index)
    local ok, applied = pcall(Grid.Api.SnapshotTerrain)
    Blocks.SetViewDim(previous)
    return ok and applied == true
end
-- 每物理帧调：方块变过 + 节流到点 -> 刷一次快照
-- 主世界走 terrain 槽，其余脏维度按索引升序轮转，每帧最多刷一个维度
function Grid.Api.MaybeSnapshot(frame)
    if type(data) ~= "table" then return end
    if not __MCF_SCOPE.GridGrid.IsReady() then return end
    if not __MCF_SCOPE.TerrainSample.done or not Ore.Generate.done then return end
    local revision = Blocks.revision or 0
    if Grid.Api.snapshotRevision == revision then return end
    local now = tonumber(frame) or 0
    local last = tonumber(Grid.Api.snapshotFrame) or -100000
    if Grid.Api.snapshotRevision ~= nil and (now - last) < Grid.Api.SNAPSHOT_FRAMES then
        return
    end
    Grid.Api.snapshotFrame = now
    local target = 0
-- 当前视图维度优先：玩家看到的那一维最需要立刻落盘
    local view = Blocks.viewDim or 0
    local dirty = Grid.Api.DirtyDims()
    if dirty[view] == true then
        target = view
    elseif dirty[0] == true then
        target = 0
    else
        local cursor = tonumber(Grid.Api.snapshotDimCursor) or 0
        local list = Blocks.DimList()
        local i
        for i = 1, #list do
            local candidate = list[((cursor + i - 1) % #list) + 1]
            if dirty[candidate] == true then
                target = candidate
                Grid.Api.snapshotDimCursor = (cursor + i) % #list
                break
            end
        end
    end
    local previous = Blocks.SetViewDim(target)
    local applied = Grid.Api.SnapshotTerrain()
    Blocks.SetViewDim(previous)
    if applied then
-- 高频（每次方块变动都可能导出一次）：降为仅文件 + 每 10 次记一条，
-- 控制台不再刷"地形快照"。快照本身照常导出（重进恢复靠它）。
        Grid.Api.snapshotLogCount = (Grid.Api.snapshotLogCount or 0) + 1
        if Grid.Api.snapshotLogCount % 10 == 1 then
            local msg = "terrain snapshot: dim=" .. tostring(target)
                .. " rev=" .. tostring(revision)
                .. " blocks=" .. tostring(Blocks.Total())
            if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
                MCFLog.Write("[MCF.Grid] ", msg, true)
            end
        end
    end
end
function __MCF_SCOPE.RestoreFailOnce(reason, en, cn)  -- 每个失败原因只记一次日志
    Grid.Api.restoreFailSeen = Grid.Api.restoreFailSeen or {}
    if Grid.Api.restoreFailSeen[reason] == true then return end
    Grid.Api.restoreFailSeen[reason] = true
    __MCF_SCOPE.Util.LogBoth(en, cn)
end
function Grid.Api.RestoreTerrain()
    if type(data) ~= "table" then
        __MCF_SCOPE.RestoreFailOnce("nodata", "terrain restore: no data table",
            L"[MCF] 地形还原: data 表不存在")
        return false
    end
    local text = Grid.Api.EnsureWorldSerial(false).terrain
    if type(text) ~= "string" or text == "" then
        __MCF_SCOPE.RestoreFailOnce("notext", "terrain restore: no terrain text in data",
            L"[MCF] 地形还原: data 里没有地形文本")
        return false
    end
    if not __MCF_SCOPE.GridGrid.IsReady() then
        __MCF_SCOPE.RestoreFailOnce("grid", "terrain restore waiting: grid not ready yet",
            L"[MCF] 地形还原等待: 网格尚未就绪")
        return false
    end
    local serial = tonumber(Grid.Api.EnsureWorldSerial(false).terrainSerial)
    if serial ~= nil and serial ~= Grid.Api.WorldSerial() then
        __MCF_SCOPE.RestoreFailOnce("serial", "terrain restore: serial mismatch snapshot="
            .. tostring(serial) .. " world=" .. tostring(Grid.Api.WorldSerial()),
            L"[MCF] 地形还原: 序号不符 快照=", tostring(serial),
            L" 当前=", tostring(Grid.Api.WorldSerial()))
        return false
    end
    local ok, applied = MCF_Invoke(Blocks.ImportTerrain, text)
    if not ok and type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
        MCF_Invoke(MCFLog.Err, "API", "Blocks.ImportTerrain raised: " .. tostring(applied))
    end
    if not ok or applied ~= true then
        __MCF_SCOPE.Util.LogBoth("terrain restore failed: layout mismatch or corrupted data", L"[MCF] 地形还原失败: 布局不一致或数据损坏")
        return false
    end
    Grid.Api.MarkDimSnapshotted(0, Blocks.dimRevision)
-- 地形已就绪：把生成流水线的完成标志直接置位，跳过扫描/缓存/投票/铺块/撒矿
    __MCF_SCOPE.TerrainSample.done = true
    __MCF_SCOPE.TerrainSample.scanned = true
    __MCF_SCOPE.TerrainSample.fillStarted = true
    __MCF_SCOPE.TerrainSample.deferred = false
    Ore.Generate.done = true
    Blocks.logPlacements = true
    Blocks.placeLogForced = true
-- 渲染：模块模组可能在本帧之前已经"接管"并在 Load 期拉过一份空数据，
-- 导入后必须把渲染接回框架（否则模块那边是空的，地图看不见）。
    if Blocks.Render ~= nil and type(Blocks.Render.ResetHandover) == "function" then
        MCF_Invoke(Blocks.Render.ResetHandover)
    end
    if Blocks.Render ~= nil and Blocks.Render.SetGate ~= nil then
        Blocks.Render.SetGate(true)
    end
    if Grid.Load ~= nil and type(Grid.Load.Hide) == "function" then
        MCF_Invoke(Grid.Load.Hide)
    end
    Grid.Api.terrainRestored = true
-- 本局地形来自 data（退出重进 / 中途加入 / 读档）：地形采样闸门看这个标记，
-- 不能看 terrainRestored（那个只是"已经做过一次判定"，新局也会置 true）。
    Grid.Api.terrainFromData = true
    Grid.Api.terrainExported = true
    Grid.Api.worldTrusted = true
-- 刚导入的快照就是当前 revision，避免下一帧立刻重复导出
    Grid.Api.snapshotRevision = Blocks.revision or 0
    Grid.Api.snapshotFrame = tonumber(__MCF_SCOPE.Util.frame) or 0
    __MCF_SCOPE.Util.LogBoth("terrain restored from data: blocks=" .. tostring(Blocks.Total())
        .. " serial=" .. tostring(Grid.Api.WorldSerial()), L"[MCF] 地形已从 data 还原: ", Blocks.Total(), L" 块 (序号 ",
        Grid.Api.WorldSerial(), L")")
    return true
end
-- 重进 / 中途加入：本机视图维度必须跟回自己的共同记录
-- 本机视图（Dim.localIndex / Blocks.viewDim）是纯本机变量，脚本重载后必回主世界；
-- 而 rec.worldIndex 在共同 data 里，重进后仍是离开时的维度。不补这一步，
-- 人在下界退出、重进就会按记录的 x/y（下界坐标）建人物，镜头却留在主世界。
-- 必须在地形还原之后执行：ImportTerrain 写的是当前视图维度，
-- 提前切视图会把主世界快照倒进下界表。
Grid.Api.localDimRestored = false
function Grid.Api.RestoreLocalDim(frame)
    if Grid.Api.localDimRestored == true then return false end
-- 主世界地形还没落定就不动手：此时 viewDim 必须仍是 0
    if Grid.Api.terrainRestored ~= true then return false end
    if Grid.Api.terrainFromData ~= true then
-- 本局没有存档地形（新局 / 存档缺失）：视图本来就是主世界
        Grid.Api.localDimRestored = true
        return false
    end
    if Dim == nil or type(Dim.Switch) ~= "table"
        or type(Dim.Switch.RequestView) ~= "function" then
        return false
    end
    if type(GetLocalClientIndex) ~= "function" then return false end
    local okC, rawClient = MCF_Invoke(GetLocalClientIndex)
    if not okC then return false end
    local myClient = math.floor(tonumber(rawClient) or 0)
    local store = (type(data) == "table") and data.mcfPlayers or nil
    local byId = (type(store) == "table") and store.byId or nil
    if type(byId) ~= "table" then return false end
-- 按记录的 owner 找本机人物：老档没有 owner 时退回 playerId 号段
    local target = nil
    local pidKey, rec
    for pidKey, rec in pairs(byId) do
        if type(rec) == "table" and rec.isTestDummy ~= true and rec.retired ~= true then
            local id = tonumber(rec.id) or tonumber(pidKey)
            local owner = tonumber(rec.owner)
            if owner == nil and id ~= nil then owner = math.floor(id / 10000) end
            if owner == myClient then
                local dim = math.floor(tonumber(rec.worldIndex) or 0)
-- 同一客户端名下有多条时取索引最小的那条：只恢复视图，不涉及身份选择
                if target == nil or dim < target then target = dim end
            end
        end
    end
    if target == nil then return false end
    Grid.Api.localDimRestored = true
    if target == Dim.LocalIndex() and target == Blocks.viewDim then return true end
    MCF_Invoke(Dim.Switch.RequestView, target)
-- 视图必须在本帧内落定：人物重建读的是 Blocks.viewDim 的碰撞表
    MCF_Invoke(Dim.Switch.Frame)
    __MCF_SCOPE.Util.LogBoth("local dimension view restored to " .. tostring(target),
        L"[MCF] 本机视图维度已恢复为 ", tostring(target))
    return true
end
-- 还原扩展维度（非 0 维度）：主世界还原成功后调用
-- 每个维度独立判断，失败的那一维留空等生成器重建，不影响其它维度
function Grid.Api.RestoreDims()
    if type(data) ~= "table" then return 0 end
    local w = Grid.Api.EnsureWorldSerial(false)
    local dims = w.dims
    if type(dims) ~= "table" then dims = {} end
    if w.dimsSerial ~= nil and tonumber(w.dimsSerial) ~= Grid.Api.WorldSerial() then
-- 世代号不符：整批扩展维度作废（旧局的维度地形不能混进本局）
        dims = {}
        w.dims = nil
        w.dimsSerial = nil
    end
-- 归属模组里还有一份（用户要求维度数据存在各自模组），本地槽没有的键用它的补
    local mirrored = MirrorLoadTerrain()
    if type(mirrored) == "table" then
        local key
        for key in pairs(mirrored) do
            if type(dims) ~= "table" then dims = {} end
            if dims[key] == nil then dims[key] = mirrored[key] end
        end
    end
    if type(dims) ~= "table" or next(dims) == nil then return 0 end
    local restored = 0
    local keys = {}
    local key
    for key in pairs(dims) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
    local i
    for i = 1, #keys do
        local index = tonumber(keys[i])
        local slot = dims[keys[i]]
        if index ~= nil and index > 0 and type(slot) == "table" and type(slot.terrain) == "string" then
            Blocks.EnsureDim(index)
            if Blocks.ImportTerrainOf(index, slot.terrain) then
                Grid.Api.MarkDimSnapshotted(index, (Blocks.Dims[index] or {}).revision)
-- ★ 还原成功必须把生成器的进度槽也标成 done：维度地形是"生成 → 存档 →
--   重进还原"，如果只还原方块表却不标 done，下一帧 Gen.Step 会从第 0 列
--   重新铺一遍，把刚还原的世界盖掉（尤其是从归属模组镜像取回数据的路径，
--   data.mcfGen 里的进度未必还在）。
                if type(Dim) == "table" and type(Dim.Gen) == "table"
                    and type(Dim.Gen.StateOf) == "function" then
                    local genSlot = Dim.Gen.StateOf(index)
                    if type(genSlot) == "table" then genSlot.done = true end
                end
                restored = restored + 1
            else
                __MCF_SCOPE.Util.LogBoth("dimension " .. tostring(index)
                    .. " restore failed: layout mismatch or corrupted data",
                    L"[MCF] 维度 ", tostring(index), L" 还原失败: 布局不一致或数据损坏")
            end
        end
    end
    if restored > 0 then
        __MCF_SCOPE.Util.LogBoth("restored " .. tostring(restored) .. " extra dimensions from data",
            L"[MCF] 已从 data 还原 ", tostring(restored), L" 个扩展维度")
    end
    return restored
end
