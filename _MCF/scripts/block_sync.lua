-- 方块事件、世界重放与近期格子对账。
Grid.BlockSync = {}
local Sync = Grid.BlockSync -- 同步状态与入口
local Layout = Grid.Grid -- 共同网格布局
Sync.CFG = { interval = 75, recentMax = 256, recentPerFrame = 2, recentTTL = 250,
    retryPerFrame = 8, retryMax = 512, retryTimeoutFrames = 125, resyncMax = 4096 }
-- 物理帧同时充当编辑时间戳。
local function Frame()
    return math.floor(tonumber(data and data.mcfFrame) or 0)
end
-- 引擎恢复的改动表是持久存储，收发状态只保存在本机。
local function Shared()
    data = data or {}
    data.mcfBlockEdits = data.mcfBlockEdits or {}
    return data.mcfBlockEdits
end
-- 诊断统计进入文件日志。
local function Report(msg)
    if type(LogToFile) == "function" then MCF_Invoke(LogToFile, "[MCF.BlockSync] " .. msg) end
end
-- 环形缓存只保留最近被修改的格，同一格重复变更合并为最新值。
function Sync.Remember(dim, col, row, name, leaf, stamp)
    local k = Blocks.EditKey(dim, col, row) -- 维度参与唯一键
    local edits = Shared() -- 持久改动表
    local e = { dim = dim, col = col, row = row, name = name or "", playerLeaf = leaf == true or nil,
        frame = stamp or Frame() } -- 绝对值及时间戳
    edits[k] = e
    if stamp or Sync.applying then return e end
    local recent = Sync.recent -- 本机最近修改顺序
    local entry = recent.lookup[k]
    if entry then
        if entry.prev then entry.prev.next = entry.next else recent.head = entry.next end
        if entry.next then entry.next.prev = entry.prev else recent.tail = entry.prev end
    else
        entry = { key = k }
        recent.lookup[k], recent.size = entry, recent.size + 1
    end
    entry.prev, entry.next, entry.expires = recent.tail, nil, Frame() + Sync.CFG.recentTTL
    if recent.tail then recent.tail.next = entry else recent.head = entry end
    recent.tail = entry
    if recent.size > Sync.CFG.recentMax then
        recent.lookup[recent.head.key] = nil
        recent.head = recent.head.next
        recent.head.prev, recent.size = nil, recent.size - 1
    end
    return e
end
-- 网格或扩展维度未完成时延迟对账。
local function Ready(dim)
    if not Layout.IsReady() then return false end
    if dim == 0 then return Terrain.Sample.done == true end
    return type(Dim) == "table" and type(Dim.Observer) == "table"
        and type(Dim.Observer.Generated) == "function" and Dim.Observer.Generated(dim) == true
end
-- 只读目标维度的实格，不把本机预测当成已提交结果。
function Sync.NameAt(dim, col, row)
    if not Ready(dim) or not Layout.InRange(col, row) then return nil end
    local previous = Blocks.SetPredictBlind(true) -- 查询完成后恢复本机视图
    local ok, value = pcall(Blocks.WithViewDim, dim, Blocks.NameAt, col, row)
    Blocks.SetPredictBlind(previous)
    if ok then return value or "" end
    return nil
end
local function ApplyOne(e, repair, quiet)
    if not Ready(e.dim) or not Layout.InRange(e.col, e.row) then return nil end
    local wanted = e.name == "" and 0 or Blocks.IdOf(e.name) -- 注册表中的目标类型
    if wanted == 0 and e.name ~= "" then return nil end
    local old = Blocks.At(e.col, e.row) -- 盲视权威格
    if old == wanted then return true end
    if repair and old ~= 0 and not Blocks.Remove(e.col, e.row, true, "sync_repair") then return false end
    local done = true -- 置换或删除结果
    if wanted ~= 0 then done = Blocks.Place(e.col, e.row, wanted)
    elseif not repair then done = Blocks.Remove(e.col, e.row, true, "sync") end
    if done == true and not quiet and Grid.Sound and type(Grid.Sound.BlockEdit) == "function" then
        MCF_Invoke(Grid.Sound.BlockEdit, old, e.name, e.col, e.row)
    end
    if done and not repair and wanted ~= 0 and Grid.BiomeBridge and type(Grid.BiomeBridge.NotifyBlockPlaced) == "function" then
        MCF_Invoke(Grid.BiomeBridge.NotifyBlockPlaced, e.col, e.row, e.name, e.dim)
    end
    return done == true and Blocks.At(e.col, e.row) == wanted
end
-- 对账只写目标格，不重播注册器、掉落、支撑连锁与拆床事件。
local function Apply(e, repair, quiet)
    local wasBlind, wasApplying, wasRepair = Blocks.SetPredictBlind(true), Sync.applying, Blocks.syncRepair -- 上层作用域
    Sync.applying, Blocks.syncRepair = true, repair == true
    local ok, result = pcall(Blocks.WithViewDim, e.dim, ApplyOne, e, repair, quiet) -- 保证上下文成对恢复
    Blocks.SetPredictBlind(wasBlind)
    Sync.applying, Blocks.syncRepair = wasApplying, wasRepair
    if not ok then
        if Frame() >= (Sync.nextError or 0) then Report("apply exception: " .. tostring(result)); Sync.nextError = Frame() + 75 end
        return false
    end
    return result
end
-- 共同直接写入保持原功能钩子，目标维度取当前共同调用上下文。
function Sync.Apply(col, row, name, _, quiet)
    return Apply({ col = col, row = row, name = name or "", dim = Blocks.viewDim or 0 }, false, quiet)
end
-- 每格只允许最新的绝对值占用重试队列。
local function Retry(e, repair)
    local key = Blocks.EditKey(e.dim, e.col, e.row) -- 重试格标识
    local entry = Sync.retryKeys[key] -- 已排队的格
    if entry then
        if entry.edit.name ~= e.name or entry.edit.playerLeaf ~= e.playerLeaf then
            entry.expires = Frame() + Sync.CFG.retryTimeoutFrames
        end
        entry.edit, entry.repair = e, repair
        return true
    end
    if #Sync.retryQueue >= Sync.CFG.retryMax then return false end
    entry = { key = key, edit = e, repair = repair, expires = Frame() + Sync.CFG.retryTimeoutFrames }
    Sync.retryKeys[key] = entry
    Sync.retryQueue[#Sync.retryQueue + 1] = entry
    return true
end
-- 实时编辑先进入世界历史，布局未就绪时保留绝对目标。
local function Live(e)
    if not Layout.InRange(e.col, e.row) and Layout.IsReady() then return false end
    local edit = Sync.Remember(e.dim, e.col, e.row, e.name, false) -- 本次共同编辑
    local ok = Apply(edit, false, false) -- 同帧应用结果
    if ok ~= true then Retry(edit, false) end
    return ok == true
end
-- 协议字段同时限制数字长度、分隔符与可用坐标。
local function Cell(ds, cs, rs, name, leaf)
    local dim, col, row = tonumber(ds), tonumber(cs), tonumber(rs) -- 目标维度与格坐标
    if not dim or dim > 255 or not col or col > 1000000 or not row or row > 1000000
        or type(name) ~= "string" or #name > 80 or name:find("[^%w_]") then return nil end
    return { dim = dim, col = col, row = row, name = name, playerLeaf = leaf == "1" or nil }
end
-- 非共同来源只提交一个短请求；不在发起端提前记入共同表。
function Sync.RecordEdit(col, row, name, dim)
    if Sync.applying or not Layout.InRange(col, row) then return false end
    local useDim = math.floor(tonumber(dim) or Blocks.viewDim or 0) -- 实际归属维度
    local body = table.concat({ col, row, name or "" }, ":")
    local packet = table.concat({ Grid.Api.WorldSerial(), useDim, Grid.Api.SyncHash(body), body }, "|")
    if type(SendScriptEvent) ~= "function" then Sync.Remember(useDim, col, row, name); return true end
    return Grid.Api.SendEventLater("MCF_BlockSet", packet, MCF_Target("_mcf"))
end
-- 实时单格载荷。
function Sync.OnEvent(params)
    if not Grid.Api.IsSyncPacket(params) then return false end
    local w, d, h, body = params:match("^(%d+)|(%d+)|(%d+)|(.+)$")
    if tonumber(w) ~= Grid.Api.WorldSerial() or not body or Grid.Api.SyncHash(body) ~= tonumber(h) then return false end
    local c, r, name = body:match("^(%d+):(%d+):([%w_]*)$")
    local e = Cell(d, c, r, name) -- 已校验格子
    return e ~= nil and Live(e)
end
-- 确定性批量写入只记账；外部批量请求按实际参数长度分包。
function Sync.RecordBatch(cells)
    if type(cells) ~= "table" or Sync.applying then return 0 end
    local dim = Blocks.viewDim or 0 -- 批次归属维度
    local head = Grid.Api.WorldSerial() .. "|" .. dim .. "|" -- 一包共用世界号与维度
    local body, count = "", 0 -- 当前批次文本及已接纳格数
    local function Packet(text) return head .. Grid.Api.SyncHash(text) .. "|" .. text end
    local function Flush()
        if body == "" then return true end
        local ok = Grid.Api.SendEventLater("MCF_BlockBatch", Packet(body), MCF_Target("_mcf")) -- 批量入队结果
        body = ""
        return ok
    end
    for i = 1, #cells do
        local c = cells[i] -- 本批改动
        local col, row, name = c[1] or c.col, c[2] or c.row, c[3] or c.name or "" -- 格子绝对值
        if Layout.InRange(col, row) then
            if (Grid.Actions and Grid.Actions.shared) or type(SendScriptEvent) ~= "function" then
                Sync.Remember(dim, col, row, name)
            else
                local rowText = table.concat({ col, row, name }, ":") -- 独立格编码
                local trial = body == "" and rowText or body .. ";" .. rowText -- 合并后的长度
                if not Grid.Api.IsSyncPacket(Packet(trial)) then
                    if not Flush() or not Grid.Api.IsSyncPacket(Packet(rowText)) then return count end
                    trial = rowText
                end
                body = trial
            end
            count = count + 1
        end
    end
    return Flush() and count or 0
end
-- 实时批量先校验整包，再按原顺序应用。
function Sync.OnBatch(params)
    if not Grid.Api.IsSyncPacket(params) then return false end
    local world, dim, hash, body = params:match("^(%d+)|(%d+)|(%d+)|(.+)$") -- 同维度批次
    if not body or tonumber(world) ~= Grid.Api.WorldSerial() or Grid.Api.SyncHash(body) ~= tonumber(hash) then return false end
    local edits = {} -- 校验完成的格子
    for line in (body .. ";"):gmatch("(.-);") do
        local c, r, name = line:match("^(%d+):(%d+):([%w_]*)$") -- 单格字段
        local e = Cell(dim, c, r, name) -- 有效格记录
        if not e then return false end
        edits[#edits + 1] = e
    end
    for i = 1, #edits do Live(edits[i]) end
    return true
end
-- 本机更新晚于采样帧时，旧快照不得回滚已收到的实时编辑。
local function Reconcile(e, stamp)
    local key = Blocks.EditKey(e.dim, e.col, e.row) -- 共同格记录键
    local old = Shared()[key] -- 最近的实时或补发编辑
    local different = not old or old.name ~= e.name or old.playerLeaf ~= e.playerLeaf
    if stamp < (Sync.samples[key] or -1) then return true end
    if different and old and (tonumber(old.frame) or -1) >= stamp then return true end
    if Ready(e.dim) and not Layout.InRange(e.col, e.row) then return false end
    local ok = Apply(e, true, true)
    local target = different and Sync.Remember(e.dim, e.col, e.row, e.name, e.playerLeaf, stamp) or old
    if ok ~= true and not Retry(target, true) then return false end
    Sync.samples[key] = stamp -- 一致格只更新本机采样水位
    if ok ~= true then return true, key end
    return true
end
-- 编码附带玩家种植属性，空名明确表示移除。
local function Row(e)
    return table.concat({ e.dim or 0, e.col, e.row, e.playerLeaf and 1 or 0, e.name or "" }, ":")
end
-- 全包校验后再落格，截断的最后一行也不会成为空格指令。
local function Decode(body, hash)
    if body == "" or Grid.Api.SyncHash(body) ~= tonumber(hash) then return nil end
    local edits = {} -- 独立校验的一批格子
    for line in (body .. ";"):gmatch("(.-);") do
        local d, c, r, leaf, name = line:match("^(%d+):(%d+):(%d+):([01]):([%w_]*)$") -- 绝对值行
        local e = Cell(d, c, r, name, leaf) -- 验证后的坐标和类型
        if not e then return nil end
        edits[#edits + 1] = e
    end
    return edits
end
-- 客户端只检查近期发生变化的格子。
function MCF_BlockRecent(params)
    if Grid.Api.IsSyncHost() or not Grid.Api.IsSyncPacket(params) then return false end
    local w, t, h, body = params:match("^(%d+)|(%d+)|(%d+)|(.+)$") -- 世界、采样帧和校验值
    local stamp = tonumber(t) -- 快照时点
    if tonumber(w) ~= Grid.Api.WorldSerial() or not stamp or stamp > Frame() + 1
        or Frame() - stamp > Sync.CFG.recentTTL then return false end
    local edits = Decode(body, h) -- 已校验的完整载荷
    if not edits then return false end
    for i = 1, #edits do Reconcile(edits[i], stamp) end
    return true
end
-- 按长度拼合近期格，未变动时一包也不发。
local function RecentStep(frame)
    local cache = Sync.recent -- 房主近期格循环队列
    local cfg = Sync.CFG -- 周期和切片预算
    if frame >= cache.next and cache.cursor > #cache.round then
        cache.round, cache.cursor, cache.next = {}, 1, frame + cfg.interval
        local entry = cache.tail -- 先发送最近被编辑的格子
        while entry and entry.expires >= frame do
            cache.round[#cache.round + 1] = entry.key
            entry = entry.prev
        end
    end
    local function Packet(body)
        return table.concat({ Grid.Api.WorldSerial(), frame, Grid.Api.SyncHash(body), body }, "|")
    end
    for _ = 1, cfg.recentPerFrame do
        local body = "" -- 本包可合并的绝对格子
        while cache.cursor <= #cache.round do
            local entry = cache.lookup[cache.round[cache.cursor]]
            local e
            if entry and entry.expires >= frame then e = Shared()[entry.key] end
            -- 只发送仍有记录且与实格一致的编辑。
            if type(e) == "table" and type(e.name) == "string"
                and Sync.NameAt(e.dim, e.col, e.row) == e.name then
                local row = Row(e) -- 一个不可拆开的格子记录
                local trial = body == "" and row or body .. ";" .. row -- 尝试合并
                if Grid.Api.IsSyncPacket(Packet(trial)) then body = trial
                elseif body ~= "" then break
                elseif frame >= (Sync.nextSizeLog or 0) then
                    Sync.nextSizeLog = frame + cfg.interval
                    Report("oversize recent edit key=" .. entry.key)
                end
            end
            cache.cursor = cache.cursor + 1
        end
        if body ~= "" then Grid.Api.SendSyncPacket("MCF_BlockRecent", Packet(body), MCF_Target("_mcf")) end
        if cache.cursor > #cache.round then break end
    end
end
-- 旧主世界键只在缺少正规记录时迁移；同一格只重放一次。
local function NormalizeEdits()
    local edits, legacy = Shared(), {} -- 归一化后删除无维度别名
    for key, old in MCF_SortedPairs(edits) do
        if type(old) == "table" and old.col and old.row then
            local dim = tonumber(old.dim) or 0
            local canonical = Blocks.EditKey(dim, old.col, old.row)
            old.dim = dim
            if key ~= canonical then legacy[#legacy + 1] = { key, canonical, old } end
        end
    end
    for i = 1, #legacy do
        local e = legacy[i]
        if not edits[e[2]] then edits[e[2]] = e[3] end
        edits[e[1]] = nil
    end
    return edits
end
-- 中途加入先应用引擎快照中的覆盖层。
function Sync.Replay()
    local applied = 0 -- 已恢复的实际格数
    for _, e in MCF_SortedPairs(NormalizeEdits()) do
        if type(e) == "table" and e.col and e.row then
            if Apply(e, true, true) == true then applied = applied + 1 else Retry(e, true) end
        end
    end
    return applied
end
-- 重进补发按房主采样帧分轮；与近期对账使用相同的格编码。
function Sync.BroadcastAll()
    local frame, world = Frame(), Grid.Api.WorldSerial() -- 采样时点与世界
    local packets, body, cells, skipped = {}, "", 0, 0 -- 有界整轮发送缓冲
    local function Packet(part, total, text)
        return table.concat({ world, frame, part, total, Grid.Api.SyncHash(text), text }, "|")
    end
    for _, e in MCF_SortedPairs(NormalizeEdits()) do
        if type(e) == "table" and e.col and e.row and Sync.NameAt(e.dim, e.col, e.row) == e.name then
            local row = Row(e) -- 下一格绝对值
            local trial = body == "" and row or body .. ";" .. row -- 尝试放到同包
            if not Grid.Api.IsSyncPacket(Packet(Sync.CFG.resyncMax, Sync.CFG.resyncMax, trial)) then
                if body ~= "" and #packets < Sync.CFG.resyncMax - 1 then
                    packets[#packets + 1] = body
                    body, trial = "", row
                else
                    trial = nil
                end
            end
            if trial and Grid.Api.IsSyncPacket(Packet(Sync.CFG.resyncMax, Sync.CFG.resyncMax, trial)) then
                body, cells = trial, cells + 1
            else
                skipped = skipped + 1
            end
        end
    end
    if body ~= "" then packets[#packets + 1] = body end
    -- 为完成消息和容器数据预留批量发件箱空间。
    if not Grid.Api.CanQueueBulk(#packets + 1) then return nil, nil end
    if skipped > 0 then Report("resync cells outside send budget=" .. skipped) end
    for i = 1, #packets do
        Grid.Api.SendBulkEvent("MCF_ResyncBatch", Packet(i, #packets, packets[i]), MCF_Target("_mcf"))
    end
    return cells, #packets, frame
end
-- 每轮独立计数；同序号的重发不重复落地。
function Sync.OnResyncBatch(params)
    if Grid.Api.IsSyncHost() or not Grid.Api.IsSyncPacket(params) then return false end
    local w, t, p, n, h, body = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(.+)$") -- 补发头
    local stamp, part, total = tonumber(t), tonumber(p), tonumber(n) -- 轮次、片号、片数
    if tonumber(w) ~= Grid.Api.WorldSerial() or not stamp or stamp > Frame() + 1
        or Frame() - stamp > 3000 or not part or not total or part < 1 or part > total
        or total > Sync.CFG.resyncMax then return false end
    local recv = Sync.resyncRecv -- 当前世界最后一轮对账
    if recv and stamp < recv.round then return false end
    local edits = Decode(body, h) -- 截断或损坏的分片不计到货
    if not edits then return false end
    if not recv or stamp > recv.round then
        recv = { round = stamp, total = total, seen = {}, waiting = {}, seenCount = 0, cells = 0, failed = 0 }
        Sync.resyncRecv = recv
    end
    if recv.total ~= total then return false end
    if recv.seen[part] then return true end
    recv.seen[part], recv.seenCount, recv.last = true, recv.seenCount + 1, Frame()
    for i = 1, #edits do
        recv.cells = recv.cells + 1
        local ok, key = Reconcile(edits[i], stamp)
        if not ok then recv.failed = recv.failed + 1
        elseif key then recv.waiting[key] = true end
    end
    return true
end
-- 补发轮次必须区分成功重试和超时移出。
local function FinishRetry(key, ok)
    Sync.retryKeys[key] = nil
    local recv = Sync.resyncRecv
    if recv and recv.waiting[key] then
        recv.waiting[key] = nil
        if not ok then recv.failed = recv.failed + 1 end
    end
end
-- 重试必须重新核对持久目标，避免旧队列项覆盖新改动。
local function StepRetry(frame)
    local budget = math.min(#Sync.retryQueue, Sync.CFG.retryPerFrame) -- 检查次数也受预算约束
    for _ = 1, budget do
        local item = table.remove(Sync.retryQueue, 1) -- 轮转避免未注册扩展块饿死其他格
        local e, current = item.edit, Shared()[item.key] -- 在途值与最近绝对值
        if current and (current.name ~= e.name or current.playerLeaf ~= e.playerLeaf) then
            FinishRetry(item.key, Sync.NameAt(current.dim, current.col, current.row) == current.name)
        elseif frame > item.expires then
            FinishRetry(item.key, false)
            Sync.gaveUp = Sync.gaveUp + 1
        elseif Apply(e, item.repair, true) == true then
            FinishRetry(item.key, true)
        else
            Sync.retryQueue[#Sync.retryQueue + 1] = item
        end
    end
end
-- 第一物理帧恢复缓存，随后按固定预算维护近期格和重试。
function Sync.Step(frame)
    if not Ready(0) then return end
    if Sync.pendingReplay then
        Sync.pendingReplay = false
        Report("replayed cells=" .. Sync.Replay())
    end
    StepRetry(frame)
    Sync.replaySettled = #Sync.retryQueue == 0
    if Grid.Api.SyncMultiplayer() and Grid.Api.IsSyncHost() then RecentStep(frame) end
    if frame % Sync.CFG.interval == 0 then
        for key, stamp in pairs(Sync.samples) do
            if frame - stamp > 3000 then Sync.samples[key] = nil end
        end
        if Sync.gaveUp > 0 then
            Report("retry expired cells=" .. Sync.gaveUp)
            Sync.gaveUp = 0
        end
    end
end
-- 换局和回放定位清理所有本机同步缓存。
function Sync.Reset()
    Sync.applying, Sync.pendingReplay, Sync.replaySettled = false, false, false
    Sync.retryQueue, Sync.retryKeys, Sync.samples, Sync.resyncRecv = {}, {}, {}, nil
    Sync.recent = { lookup = {}, size = 0, round = {}, cursor = 1, next = 0 }
    Sync.gaveUp, Sync.nextError, Sync.nextSizeLog = 0, nil, nil
end
Sync.Reset()
