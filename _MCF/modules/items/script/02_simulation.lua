-- simulation：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.items -- 本机模块上下文
local spawnTTL = 250 -- 生成与重进补发的有效期
-- 离场 key 的墓碑防止在途生成或补发复活物品。
local function Retire(state, key)
    if not key or key == "" then return end
    state.byKey[key] = nil
    state.retiredKeys = state.retiredKeys or {}
    state.retiredKeys[key] = (tonumber(data.mcfFrame) or 0) + spawnTTL + 2
end
local function IsRetired(state, key)
    local expires = state.retiredKeys and state.retiredKeys[key]
    return expires ~= nil and (tonumber(data.mcfFrame) or 0) <= expires
end
local fragments
function __MCF_SCOPE.Items.BindSpawnFragments()
    local world = Grid.Api.WorldSerial()
    if not data.mcfDropFragments or data.mcfDropFragments.world ~= world then
        data.mcfDropFragments = { world = world, byKey = {}, count = 0 }
    end
    fragments = data.mcfDropFragments
end
local function pruneFragments(frame)
    for key, record in pairs(fragments.byKey) do
        if frame - record.stamp > spawnTTL then
            fragments.byKey[key] = nil
            fragments.count = fragments.count - 1
        end
    end
end
function __MCF_SCOPE.Items.PruneSpawnKeys(frame)
    if fragments and fragments.count > 0 and frame % 25 == 0 then pruneFragments(frame) end
    local state = data and data.mcfItems
    if not state or not state.retiredKeys then return end
    for key, expires in pairs(state.retiredKeys) do
        if expires < frame then state.retiredKeys[key] = nil end
    end
end
-- 严格拾取账本：记录"这条掉落记录历史上最多有过多少个"。
-- 合堆（count 变大）、数量同步（MCF_DropCount）都会让它变大，只增不减。
-- consumed 只由 TakeStrict 递增，于是 consumed + count 就是这条记录的总供给；
-- 任何"凭空多出来的第二份"都会在 consumed >= capacity 时被拒绝。
-- 返回值：更新后的 capacity。
function __MCF_SCOPE.Items.SyncCapacity(state, it)
    if type(state) ~= "table" or type(it) ~= "table" then return 0 end
    if type(state.capacity) ~= "table" then state.capacity = {} end
    if type(state.consumed) ~= "table" then state.consumed = {} end
    local id = math.floor(tonumber(it.id) or 0)
    if id <= 0 then return 0 end
    local consumed = math.max(0, math.floor(tonumber(state.consumed[id]) or 0))
    local have = math.max(0, math.floor(tonumber(it.count) or 0))
    local need = consumed + have
    local cap = math.max(0, math.floor(tonumber(state.capacity[id]) or 0))
    if need > cap then
        state.capacity[id] = need
        return need
    end
    return cap
end
-- 一条掉落记录的稳定令牌：有 key 用 key（跨端唯一），否则退到 id。
-- 只用于日志与跨端删除同步，不参与"能不能捡"的判定（判定一律读 id 账本）。
function __MCF_SCOPE.Items.ClaimToken(it)
    if type(it) ~= "table" then return "" end
    if type(it.key) == "string" and it.key ~= "" then return "k:" .. it.key end
    return "i:" .. tostring(math.floor(tonumber(it.id) or 0))
end
-- 这条记录是不是已经彻底结算过（被捡空 / 被销毁 / 被合堆吞掉）。
-- 只读共同账本，各端结果必然一致；taken 一旦写true，本局永不再发。
function __MCF_SCOPE.Items.IsTaken(state, id)
    if type(state) ~= "table" then return false end
    id = math.floor(tonumber(id) or 0)
    if id <= 0 then return true end
    if type(state.taken) == "table" and state.taken[id] == true then return true end
    local cap = 0
    if type(state.capacity) == "table" then cap = math.floor(tonumber(state.capacity[id]) or 0) end
    if cap <= 0 then return false end
    local used = 0
    if type(state.consumed) == "table" then used = math.floor(tonumber(state.consumed[id]) or 0) end
    return used >= cap
end
-- 账本回收：id 单调递增，远小于 nextId 的记录早就不在世界上了，
-- 对应的 taken / consumed / capacity / claims 可以直接丢掉，
-- 否则一局打下来 data 里会堆几十万条数字键（重进恢复会明显变慢）。
-- 只清"比 nextId 小 4096 以上"的键：在场记录与最近结算的记录都不会被清到。
function __MCF_SCOPE.Items.PruneLedger(state)
    if type(state) ~= "table" then return 0 end
    local nextId = math.floor(tonumber(state.nextId) or 1)
    local cut = nextId - 4096
    if cut <= 0 then return 0 end
    local fields = { "taken", "consumed", "capacity", "claims" }
    local removed = 0
    for i = 1, #fields do
        local map = state[fields[i]]
        if type(map) == "table" then
            for key in pairs(map) do
                if type(key) == "number" and key < cut then
                    map[key] = nil
                    removed = removed + 1
                end
            end
        end
    end
    if removed > 0 then
        __MCF_SCOPE.ItemsLog("prune pickup ledger: " .. tostring(removed)
            .. " entries below id " .. tostring(cut))
    end
    return removed
end
-- 记一笔认领信息，只用于排查（谁在第几帧把哪颗认领走了）。
function __MCF_SCOPE.Items.NoteClaim(state, id, pid, frame, seq, count)
    if type(state) ~= "table" then return end
    if type(state.claims) ~= "table" then state.claims = {} end
    state.claims[math.floor(tonumber(id) or 0)] = {
        pid = tonumber(pid) or 0,
        frame = math.floor(tonumber(frame) or 0),
        seq = math.floor(tonumber(seq) or 0),
        count = math.max(0, math.floor(tonumber(count) or 0)),
    }
end
-- 严格取走（全局唯一出口）：任何拾取路径都必须走这里，不许自己改 count。
-- 先查共同账本 → 再一次性扣减 → 最后按剩余数量决定"整条删除 / 只改数量"。
-- 返回 { ok = true, item =, granted =, left =, token = } 或 { ok = false, reason = }
-- 保证：同一条记录累计发放量永不超过 capacity；taken 为真时永不再发。
-- 幂等：重复调用同一 id 只会拿到"已经取走过了"的拒绝，不会多出一份。
function __MCF_SCOPE.Items.TakeStrict(id, amount, pid, frame, seq)
    local state = __MCF_SCOPE.EnsureShared()
    id = math.floor(tonumber(id) or 0)
    amount = math.floor(tonumber(amount) or 0)
    if id <= 0 or amount <= 0 then return { ok = false, reason = "bad_args" } end
    if __MCF_SCOPE.Items.IsTaken(state, id) then
        return { ok = false, reason = "taken" }
    end
    local index = nil
    for i = 1, #state.items do
        if math.floor(tonumber(state.items[i].id) or -1) == id then index = i; break end
    end
    if index == nil then return { ok = false, reason = "missing" } end
    local it = state.items[index]
    local have = math.max(0, math.floor(tonumber(it.count) or 0))
    if have <= 0 then
        state.taken[id] = true
        return { ok = false, reason = "empty" }
    end
-- capacity 必须先同步：合堆之后 count 变大，不刷新会把正常数量误判成超发
    local cap = __MCF_SCOPE.Items.SyncCapacity(state, it)
    local consumed = math.max(0, math.floor(tonumber(state.consumed[id]) or 0))
    local room = cap - consumed
    if room <= 0 then
        state.taken[id] = true
        return { ok = false, reason = "exhausted" }
    end
    local take = math.min(amount, have, room)
    if take <= 0 then return { ok = false, reason = "empty" } end
    state.consumed[id] = consumed + take
    local item = it.item
    local token = __MCF_SCOPE.Items.ClaimToken(it)
    __MCF_SCOPE.Items.NoteClaim(state, id, pid, frame, seq, take)
    local left = have - take
    if left <= 0 then
-- 捡空了：先标记 taken 再删记录，顺序不能反 —— 中间抛错也不会留下"空壳还能再捡"
        state.taken[id] = true
        table.remove(state.items, index)
        Retire(state, it.key)
        __MCF_SCOPE.DeleteView(id)
        -- 共同拾取已在此帧扣账，不再广播迟到的绝对删除。
        if MCFLog then MCFLog.Count("drop_claim") end
        return { ok = true, item = item, granted = take, left = 0, token = token }
    end
    it.count = left
-- 数量变了再同步一次：capacity 至少 = consumed + left，后续部分拾取仍有额度
    __MCF_SCOPE.Items.SyncCapacity(state, it)
    if MCFLog then MCFLog.Count("drop_claim") end
    return { ok = true, item = item, granted = take, left = left, token = token }
end
-- 玩家拾取的权威入口（共同事件里调用；外部模组也可以直接调）：
-- 账本 / 上限 / 幂等全部在 TakeStrict 里完成，这里只暴露稳定名字。
function mcf_items_claim(id, amount, pid, frame, seq)
    return __MCF_SCOPE.Items.TakeStrict(id, amount, pid, frame, seq)
end
-- 只读查询一颗掉落（不删、不改）：拾取结算前先拿它做年龄 / 距离闸门。
-- 返回 { id=, item=, count=, key=, x=, y=, age=, pickupDelay=, dim= } 或 nil。
-- ★★ 名字必须是 mcf_items_get：本文件下面还有一个历史接口
--    `mcf_items_drop(item, x, y, ...)` = "替玩家丢一个物品出去"（见文件末尾的兼容别名）。
--    两个同名全局函数会互相覆盖 —— 后面的定义赢，拾取侧拿到的就是我们这个函数，
--    结果每次拾取都把"掉落 id"当成物品名去丢东西，永远捡不起来（实测踩过）。
function mcf_items_get(id)
    local state = __MCF_SCOPE.EnsureShared()
    local it = __MCF_SCOPE.FindById(state, id)
    if type(it) ~= "table" then return nil end
    if __MCF_SCOPE.Items.IsTaken(state, it.id) then return nil end
    return {
        id = math.floor(tonumber(it.id) or 0),
        item = it.item,
        count = math.max(0, math.floor(tonumber(it.count) or 0)),
        key = it.key,
        x = tonumber(it.x) or 0,
        y = tonumber(it.y) or 0,
        age = tonumber(it.age) or 0,
        pickupDelay = it.pickupDelay,
        dim = __MCF_SCOPE.ItemDimOf(it),
        dur = it.dur,
        ench = it.ench,
    }
end
function __MCF_SCOPE.Items.CanSpawn(item, x, y, key, state)
    if __MCF_SCOPE.Config.Enabled == false or type(item) ~= "string" or item == ""
        or not x or not y or x ~= x or y ~= y or math.abs(x) > 10000000 or math.abs(y) > 10000000 then return false end
    local s = state or (data and data.mcfItems) or {}
    return not key or key == "" or (not (s.byKey and s.byKey[key]) and not IsRetired(s, key))
end
function __MCF_SCOPE.Items.Spawn(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench)
    if item == "experience_orb" then return Grid.ExperienceOrbs.Spawn(count, x, y, dim, key) end
    if __MCF_SCOPE.Config.Enabled == false then return false end
    if type(item) ~= "string" or item == "" then return false end
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil or x ~= x or y ~= y then return false end
-- 维度归属（需求：掉落物增加不同维度的生成渲染拾取检查）。
-- 掉落物的物理/渲染/拾取全都绑定在"它生成时所在维度"上：下界掉的东西
-- 不该在主世界被看见、也不该在主世界被捡走。调用方没显式给维度时，
-- 按本机当前视图维度兜底（本机生成 = 在眼前发生的事）。
    dim = tonumber(dim)
    dim = math.floor(dim or 0)
    if dim < 0 then dim = 0 end
    count = math.max(1, math.floor(tonumber(count) or 1))
    local state = __MCF_SCOPE.EnsureShared()
    key = tostring(key or "")
    if not __MCF_SCOPE.Items.CanSpawn(item, x, y, key, state) then return false end
    local softCap = math.floor(tonumber(__MCF_SCOPE.Config.MaxDrops) or 0)
    if softCap > 0 and #state.items >= softCap and not __MCF_SCOPE.Items.capWarned then
        __MCF_SCOPE.Items.capWarned = true
        __MCF_SCOPE.ItemsLog("drop count hit soft cap " .. tostring(softCap)
            .. " (nothing removed; set Config.MaxDrops = 0 to silence)")
    end
    local id = state.nextId
    state.nextId = id + 1
-- 每 512 颗顺手回收一次账本（只清已经离场 4096 个 id 以上的旧键）
    if state.nextId % 512 == 0 then
        __MCF_SCOPE.Items.PruneLedger(state)
    end
    local pop = tonumber(__MCF_SCOPE.Config.SpawnPopSpeed) or 118
    pickupDelay = tonumber(pickupDelay)
    if pickupDelay ~= nil and pickupDelay < 0 then pickupDelay = 0 end
    drag = tonumber(drag)
    if drag ~= nil and (drag <= 0 or drag >= 1) then drag = nil end
    local it = {
        id = id,
        item = item,
        count = count,
        x = x,
        y = y,
        vx = tonumber(vx) or ((id % 7) - 3) * 9,
        vy = tonumber(vy) or (__MCF_SCOPE.UpSign() * pop),
        age = 0,
        settled = false,
        key = (key ~= "") and key or nil,
        pickupDelay = pickupDelay,
        drag = drag,
-- 维度随记录一起进共同账本：所有端从 data.mcfItems 读到的是同一个值，
-- 于是"该不该画、该不该捡"各端算出的结论必然一致（与岩浆烧毁同一个套路）。
        dim = dim,
-- 耐久随掉落保留（丢地 / 死亡掉落再捡回来不回满）；nil = 满耐久
        dur = (tonumber(dur) ~= nil and tonumber(dur) > 0) and math.floor(tonumber(dur)) or nil,
-- 附魔随掉落保留（丢地 / 死亡掉落再捡回来不丢词条）；包串在此统一解包
        ench = __MCF_SCOPE.EnchOf(ench),
    }
    state.items[#state.items + 1] = it
    if it.key ~= nil then state.byKey[it.key] = id end
-- 新记录先把 capacity 立起来（= 生成数量）：之后合堆 / 数量同步只会把它抬高。
-- "这条记录最多能发多少"永远从 consumed + capacity 算，不再依赖某个瞬时 count。
    __MCF_SCOPE.Items.SyncCapacity(state, it)
    MCF_Invoke(__MCF_SCOPE.CreateView, it)
    if MCFLog then MCFLog.Count("drop_spawn") end
    return true, it
end
function __MCF_SCOPE.Items.Remove(id)
    local state = __MCF_SCOPE.EnsureShared()
    local key = math.floor(tonumber(id) or 0)
    if key <= 0 then return false end
-- 掉出世界（被别人捡走 / 岩浆 / 超时 / 合堆）一律进 taken 账本：
-- 晚到的拾取包即使还看得见这条 id，也会在 TakeStrict 里被直接拒绝。
    state.taken[key] = true
    for i = #state.items, 1, -1 do
        local it = state.items[i]
        if math.floor(tonumber(it.id) or -1) == key then
            table.remove(state.items, i)
            Retire(state, it.key)
            __MCF_SCOPE.DeleteView(key)
            return true
        end
    end
    return false
end
function __MCF_SCOPE.Items.Clear()
    local state = __MCF_SCOPE.EnsureShared()
    for i = 1, #state.items do __MCF_SCOPE.DeleteView(state.items[i].id) end
    state.items = {}
    state.byKey = {}
end
-- 新对局开始：清空上一局遗留的掉落物和 id 计数。
-- 由框架在真正的新一局（OnRestart）通过 MCF_CallScript 调用。
-- 中途加入走的是地形还原路径，不会调到这里，所以不会误清新一局的掉落物。
function mcf_items_reset_match(broadcast)
    if broadcast ~= false then
        if type(SendScriptEvent) ~= "function" then return { 0 } end
        __MCF_SCOPE.Items.outbox = __MCF_SCOPE.Items.outbox or {}
        __MCF_SCOPE.Items.outbox[#__MCF_SCOPE.Items.outbox + 1] = { name = "MCF_DropClear", payload = "", script = MCF_Target("_mcf_items") }
        return { 1 }
    end
    local state = __MCF_SCOPE.EnsureShared()
    for i = 1, #state.items do __MCF_SCOPE.DeleteView(state.items[i].id) end
    state.items = {}
    state.byKey = {}
    state.nextId = 1
    state.lastPhysicsFrame = nil
-- 严格拾取账本必须和 id 一起归零：新一局 id 从 1 重来，
-- 不清就会把上一局的 taken 套到这一局同名 id 的新掉落上（表现为怎么也捡不起来）。
    state.taken = {}
    state.consumed = {}
    state.capacity = {}
    state.claims = {}
    state.retiredKeys = {}
    __MCF_SCOPE.Items.outbox, __MCF_SCOPE.Items.wireSeq = {}, 0
    __MCF_SCOPE.Items.repairTries = {}
    __MCF_SCOPE.Items.pendingDel = {}
    __MCF_SCOPE.Items.recvCount = 0
    if type(data) == "table" and type(data.mcfItems) == "table" then
        data.mcfItems.nextId = 1
        data.mcfItems.items = {}
        data.mcfItems.byKey = {}
        data.mcfItems.taken = {}
        data.mcfItems.consumed = {}
        data.mcfItems.capacity = {}
        data.mcfItems.claims = {}
    end
    __MCF_SCOPE.ItemsLog("reset match: drops cleared (new battle)")
    return { 1 }
end
-- 同步事件接收端：任意客户端收到就清掉本端掉落物（新对局开始时由房主广播）
function MCF_DropClear(params)
    mcf_items_reset_match(false)
end
-- 同步事件
function __MCF_SCOPE.Payload(parts)
    return table.concat(parts, "|")
end
function __MCF_SCOPE.LuaString(s)
    return string.format("%q", tostring(s))
end
-- 坐标与速度使用定点编码，避免长浮点尾数增加分片。
function __MCF_SCOPE.SpawnNum(value, decimals, blankWhenEmpty)
    if value == nil or value == "" then
        return (blankWhenEmpty == true) and "" or "0"
    end
    local n = tonumber(value)
    if n == nil or n ~= n then
        return (blankWhenEmpty == true) and "" or "0"
    end
    local d = math.floor(tonumber(decimals) or 2)
    if d < 0 then d = 0 elseif d > 6 then d = 6 end
    return string.format("%." .. tostring(d) .. "f", n)
end
-- 附魔数据规范值：包串/表 -> 数字等级表（掉落生成与载荷解析共用，非法归 nil）
function __MCF_SCOPE.EnchOf(ench)
    if ench == nil then return nil end
    if type(ench) == "string" then
        if ench == "" then return nil end
        if type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function" then
            return MCF_ENCH.Unpack(ench)
        end
        return nil
    end
    if type(ench) ~= "table" or next(ench) == nil then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Clone) == "function" then
        return MCF_ENCH.Clone(ench)
    end
    return ench
end
-- 生成正文：item|count|x|y|key|vx|vy|dim|delay|drag[|dur[|ench]]。
-- 附魔为包串（MCF_ENCH.Pack），排在耐久段之后；没耐久写 0 占位。
function __MCF_SCOPE.BuildSpawnPayload(item, count, x, y, key, vx, vy, delay, drag, dim, dur, ench)
    local number = __MCF_SCOPE.SpawnNum -- 定点格式化
    local body = table.concat({ item, count, number(x, 2), number(y, 2), key or "",
        number(vx, 1), number(vy, 1), math.floor(tonumber(dim) or 0),
        number(delay, 2, true), number(drag, 3, true) }, "|")
    local d = tonumber(dur)
    if d and d > 0 then body = body .. "|" .. math.floor(d) end
    local pack = (type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function")
        and MCF_ENCH.Pack(ench) or nil
    if pack ~= nil then
        if not (d and d > 0) then body = body .. "|0" end
        body = body .. "|" .. pack
    end
    return body
end
-- 生成载荷保留维度、延迟、耐久与附魔；长载荷分片，短载荷沿用单包。
local dropPartBytes, dropMaxParts = 56, 16 -- 掉落分片预算（长载荷：工具耐久 + 词条）
-- 排队前预检全部载荷，避免只发送半条记录。
function __MCF_SCOPE.QueueSpawnBroadcast(item, count, x, y, key, vx, vy, delay, drag, what, dim, dur, ench)
    local body = __MCF_SCOPE.BuildSpawnPayload(item, count, x, y, key, vx, vy, delay, drag, dim, dur, ench) -- 完整生成记录
    local target = MCF_Target("_mcf_items") -- 同主包广播接收入口
    local frame, world = tonumber(data.mcfFrame) or 0, Grid.Api.WorldSerial()
    local short = world .. "|" .. frame .. "|" .. Grid.Api.SyncHash(body) .. "|" .. body
    if Grid.Api.IsSyncPacket(short) then return __MCF_SCOPE.QueueEvent("MCF_DropSpawn", short, target) end
    local total = math.ceil(#body / dropPartBytes) -- 同一正文的原始字节切片数
    if total > dropMaxParts or #__MCF_SCOPE.Items.outbox + total > 512 then
        MCFLog.Count("drop_queue_reject", 1, "Warn")
        return false
    end
    local seq = (__MCF_SCOPE.Items.wireSeq or 0) + 1 -- 本机序号仅用于分片重组键
    local header = table.concat({ world, frame,
        type(GetLocalClientIndex) == "function" and GetLocalClientIndex() or 0, seq }, "|") -- 跨端唯一消息标识
    local hash, packets = Grid.Api.SyncHash(body), {} -- 全串校验值与待发送集合
    for part = 1, total do
        local packet = table.concat({ header, part, total, hash,
            body:sub((part - 1) * dropPartBytes + 1, part * dropPartBytes) }, "|") -- 固定长度片段
        if not Grid.Api.IsSyncPacket(packet) then return false end
        packets[part] = packet
    end
    __MCF_SCOPE.Items.wireSeq = seq
    for i = 1, #packets do __MCF_SCOPE.QueueEvent("MCF_DropSpawnPart", packets[i], target) end
    return true
end
__MCF_SCOPE.Items.outbox = {} -- 本机待寄送的掉落消息
-- 玩法与重进掉落共享同一个有界队列。
function __MCF_SCOPE.QueueEvent(name, payload, script)
    local q = __MCF_SCOPE.Items.outbox -- 待发送消息
    if #q >= 512 or not Grid.Api.IsSyncPacket(payload) then return false end
    q[#q + 1] = { name = name, payload = payload, script = script or MCF_Target("_mcf_items") }
    return true
end
-- 发送失败保留队头到下一帧，有界重试。
function __MCF_SCOPE.Items.FlushOutbox()
    if type(SendScriptEvent) ~= "function" then return 0 end
    local q, n = __MCF_SCOPE.Items.outbox, 0 -- 本机队列与发送计数
    for _ = 1, 8 do
        local e = q[1] -- 保持相同来源的发送顺序
        if not e then break end
        if not Grid.Api.SendSyncPacket(e.name, e.payload, e.script) then
            e.tries = (e.tries or 0) + 1
            if e.tries >= 25 then table.remove(q, 1); MCFLog.Count("drop_send_expired", 1, "Warn") end
            break
        end
        table.remove(q, 1)
        n = n + 1
    end
    return n
end
-- 本机来源只发送意图，收到共同事件后生成。
function MCFItems.SpawnBroadcast(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench)
    local state = data and data.mcfItems or {} -- 只读共同掉落索引
    if not __MCF_SCOPE.Items.CanSpawn(item, tonumber(x), tonumber(y), key, state) then
        local dup = key ~= nil and key ~= "" and type(state.byKey) == "table" and state.byKey[key] ~= nil
        return dup == true, nil
    end
    dim = tonumber(dim) or __MCF_SCOPE.CurrentViewDim()
    local quant = __MCF_SCOPE.SpawnNum -- 稳定小数编码
    x, y = tonumber(quant(x, 2)), tonumber(quant(y, 2))
    vx = tonumber(quant(vx or (((tonumber(state.nextId) or 1) % 7) - 3) * 9, 1))
    vy = tonumber(quant(vy or __MCF_SCOPE.UpSign() * (tonumber(__MCF_SCOPE.Config.SpawnPopSpeed) or 118), 1))
    pickupDelay = pickupDelay and tonumber(quant(pickupDelay, 2, true)) or nil
    drag = drag and tonumber(quant(drag, 3, true)) or nil
-- 本机先落地：事件丢失也不会出现"扣了背包却没掉东西"
    local spawned = __MCF_SCOPE.Items.Spawn(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench)
    if type(SendScriptEvent) ~= "function" or not key or key == "" then return spawned == true end
-- 一次丢弃 = 一次广播：入队后立刻发出，不等下一帧的批量预算
    local queued = __MCF_SCOPE.QueueSpawnBroadcast(item, count, x, y, key, vx, vy, pickupDelay, drag, "spawn", dim, dur, ench)
    if queued then __MCF_SCOPE.Items.FlushOutbox() end
    return spawned == true or queued == true
end
-- 跨脚本本机入口仅排队，由主包物理帧发送。
function mcf_items_spawn_later(item, count, x, y, key, dim, dur, ench)
    return MCFItems.SpawnBroadcast(item, count, x, y, key, 0, 0, 0.5, 0.8, dim, dur, ench) == true
end
-- 玩家与外部脚本使用的生成入口。
function mcf_items_drop_from_player(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench)
    return MCFItems.SpawnBroadcast(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench) == true
end
-- 单个物品掉落接口。
function mcf_items_drop(item, x, y, key, vx, vy)
    return mcf_items_drop_from_player(item, 1, x, y, key, vx, vy)
end
local function SplitPayload(params)
    local out = {}
    local start = 1
    while true do
        local pos = string.find(params, "|", start, true)
        if pos == nil then
            out[#out + 1] = string.sub(params, start)
            return out
        end
        out[#out + 1] = string.sub(params, start, pos - 1)
        start = pos + 1
    end
end
function __MCF_SCOPE.SpawnFromPayload(params, via)
    if type(params) ~= "string" then return false end
    local parts = SplitPayload(params)
    local total = #parts
    local item, count, x, y, key, vx, vy, dim, delay, drag, dur, ench
    if total == 12 then
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
        dim, delay, drag, dur, ench = parts[8], parts[9], parts[10], parts[11], parts[12]
    elseif total == 11 then
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
        dim, delay, drag, dur = parts[8], parts[9], parts[10], parts[11]
    elseif total == 10 then
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
        dim, delay, drag = parts[8], parts[9], parts[10]
    elseif total == 9 then
-- 旧版 9 段：第 8 段是 pickupDelay 而不是维度，按"无维度=主世界"处理。
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
        delay, drag = parts[8], parts[9]
    elseif total == 8 then
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
        dim = parts[8]
    elseif total == 7 then
        item, count, x, y, key, vx, vy = parts[1], parts[2], parts[3], parts[4], parts[5], parts[6], parts[7]
    end
    if item == nil then
        MCFLog.Count("drop_decode", 1, "Warn")
        return false
    end
    local ok, it = __MCF_SCOPE.Items.Spawn(item, tonumber(count), tonumber(x), tonumber(y),
        key ~= "" and key or nil, tonumber(vx), tonumber(vy),
        tonumber(delay), tonumber(drag), tonumber(dim), tonumber(dur), ench)
-- 现在 log 里直接看得到 "recv spawn via=... key=..." 这些行。
    __MCF_SCOPE.Items.recvCount = (__MCF_SCOPE.Items.recvCount or 0) + 1
    if __MCF_SCOPE.Items.recvCount <= 30 or __MCF_SCOPE.Items.recvCount % 25 == 0 then
        MCFLog.Count("drop_receive")
    end
    return ok == true
end
function MCF_DropSpawn(params)
    if not Grid.Api.IsSyncPacket(params) then return false end
    local w, f, h, body = params:match("^(%d+)|(%d+)|(%d+)|(.+)$")
    local stamp, frame = tonumber(f), tonumber(data.mcfFrame) or 0
    if tonumber(w) ~= Grid.Api.WorldSerial() or not stamp or stamp > frame + 25 or frame - stamp > spawnTTL
        or Grid.Api.SyncHash(body) ~= tonumber(h) then return false end
    return __MCF_SCOPE.SpawnFromPayload(body, "event")
end
-- 完整校验长包并防止重复回调。
function MCF_DropSpawnPart(packet)
    if not Grid.Api.IsSyncPacket(packet) then return false end
    local w, f, c, s, p, n, h, text = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(.*)$") -- 片段信封
    local world, stamp, part, total, hash = tonumber(w), tonumber(f), tonumber(p), tonumber(n), tonumber(h) -- 包边界
    local frame = tonumber(data.mcfFrame) or 0 -- 当前共同帧
    if world ~= Grid.Api.WorldSerial() or not stamp or frame - stamp > spawnTTL or stamp > frame + 25
        or not part or not total or part < 1 or part > total or total > dropMaxParts
        or #text == 0 or #text > dropPartBytes or (part < total and #text ~= dropPartBytes) then return false end
    if not fragments or fragments ~= data.mcfDropFragments or fragments.world ~= world then return false end
    local key = table.concat({ f, c, s }, "|")
    local b = fragments.byKey[key]
    if not b then
        if fragments.count >= 512 then pruneFragments(frame) end
        if fragments.count >= 512 then return false end
        b = { stamp = stamp, total = total, hash = hash, parts = {}, got = 0 }
        fragments.byKey[key], fragments.count = b, fragments.count + 1
    end
    if b.done or b.total ~= total or b.hash ~= hash then return false end
    if b.parts[part] then return b.parts[part] == text end
    b.parts[part], b.got = text, b.got + 1
    if b.got < total then return true end
    local body = table.concat(b.parts) -- 已重组的原始掉落正文
    b.done, b.parts = true, nil
    return Grid.Api.SyncHash(body) == hash and __MCF_SCOPE.SpawnFromPayload(body, "parts")
end
-- 由 _MCF_players 的 MCF_PlayerDrop 事件转发进来（玩家模块 -> 本模组，跨脚本调用）。
-- 为什么不直接让玩家模块把事件发给本模组：SendScriptEvent 的 filename 只认
-- 调用方自己模组的脚本路径，跨模组发事件在引擎里投递不到。所以玩家模块先广播
-- 给"自己"，由它的根脚本再 MCF_CallScript 到这里。
function mcf_items_receive_spawn(params)
    return { __MCF_SCOPE.SpawnFromPayload(params, "players") and 1 or 0 }
end
-- 按记录 id 查共同账本里那一颗（严格拾取 / 数量同步共用）。
function __MCF_SCOPE.FindById(state, id)
    if type(state) ~= "table" or type(state.items) ~= "table" then return nil end
    id = math.floor(tonumber(id) or 0)
    if id <= 0 then return nil end
    for i = 1, #state.items do
        local it = state.items[i]
        if type(it) == "table" and math.floor(tonumber(it.id) or -1) == id then
            return it
        end
    end
    return nil
end
function __MCF_SCOPE.FindByToken(state, token)
    if type(state) ~= "table" or type(token) ~= "string" then return nil end
    local kind, body = token:match("^([ki]):(.*)$")
    local id = nil
    if kind == "k" then
        id = state.byKey[body]
    elseif kind == "i" then
        id = tonumber(body)
    else
        id = tonumber(token)
        if id == nil then id = state.byKey[token] end
    end
    if id == nil then return nil end
    return __MCF_SCOPE.FindById(state, id)
end
-- 部分拾取：只改地上那颗的数量（不删）——其它端跟着改。
function __MCF_SCOPE.BroadcastCount(it)
    if type(SendScriptEvent) ~= "function" or type(it) ~= "table" then return end
    local token = (it.key ~= nil and it.key ~= "")
        and ("k:" .. tostring(it.key)) or ("i:" .. tostring(it.id))
    __MCF_SCOPE.QueueEvent("MCF_DropCount", token .. "|" .. tostring(it.count), MCF_Target("_mcf_items"))
end
function MCF_DropPickup(params)
    local s = tostring(params)
    local state = __MCF_SCOPE.EnsureShared()
    local kind, body = s:match("^([ki]):(.*)$")
    if kind ~= nil then s = body end
    local id = (kind ~= "k") and tonumber(s) or nil
    if id ~= nil then
        local ok = __MCF_SCOPE.Items.Remove(id)
        MCFLog.Count("drop_remove_id")
        return
    end
-- 新格式：按 key 删（跨端唯一）；老的 id 格式仍然兼容
    local byKey = state.byKey[s]
    if byKey ~= nil then
        __MCF_SCOPE.Items.Remove(byKey)
        MCFLog.Count("drop_remove_key")
    else
        Retire(state, s)
        MCFLog.Count("drop_remove_key")
    end
end
-- 玩家模块转进来的拾取 / 数量同步
function mcf_items_receive_pickup(params)  -- 也走：玩家模块广播 -> 各端根脚本 MCF_PlayerPickup -> MCF_CallScript 到这里。
    if type(params) ~= "string" then return { 0 } end
    MCF_DropPickup(params)
    return { 1 }
end
function mcf_items_receive_count(params)
    if type(params) ~= "string" then return { 0 } end
    MCF_DropCount(params)
    return { 1 }
end
-- 部分拾取后同步"地上还剩几个"
-- 协议：<k:key|i:id|裸id|裸key>|<剩余数量>
function MCF_DropCount(params)
    if type(params) ~= "string" then return end
    local token, count = params:match("^(.-)|([^|]*)$")
    if token == nil or token == "" then return end
    local n = math.floor(tonumber(count) or 0)
    if n <= 0 then return end
    local state = __MCF_SCOPE.EnsureShared()
    local it = __MCF_SCOPE.FindByToken(state, token)
    if it == nil then
-- 对端可能已经把这颗捡空了：交给"删除"路径去兜底（不报错）
        return
    end
    if (tonumber(it.count) or 0) ~= n then
        it.count = n
-- 部分拾取后的剩余数量只能变大或变小，capacity 必须跟着抬到 consumed + n：
-- 只按本地算不刷新的话，之后别人再捡会被"超发"误判成重复拾取。
        __MCF_SCOPE.Items.SyncCapacity(state, it)
        MCFLog.Count("drop_count")
    end
end
-- 方块系统 -> 本模块（由 _MCF 的 ItemsBridge 批量调用）
function mcf_items_spawn_batch(events)  -- 旧批量接口仅排队 共同事件到达后才生成掉落
    if type(events) ~= "table" or type(SendScriptEvent) ~= "function" then return { 0 } end
    local count = 0  -- 成功进入发送队列的请求数量
    local authority = __MCF_SCOPE.IsAuthority()  -- 仅决定本机是否代发限制为房主的请求
    for index = 1, #events do  -- 保持调用者提供的批次数序
        local event = events[index]  -- 当前输入掉落请求
        if type(event) == "table" and (event.authorityOnly ~= true or authority) then
            local item = event.item or event[1]  -- 请求的物品名称
            local amount = tonumber(event.count or event[2]) or 1  -- 请求的物品数量
            local x, y = tonumber(event.x or event[3]), tonumber(event.y or event[4])  -- 请求中显式提供的坐标
            local key = event.key or event[5]  -- 调用者提供的跨端去重键
-- 请求里的维度：调用方没给就按本机当前视图维度兜底（batch 一般是本机
-- 方块系统在眼前炸出来的掉落，本机视图维度就是它该在的维度）。
            local dim = tonumber(event.dim)
            if dim == nil then dim = __MCF_SCOPE.CurrentViewDim() end
            if type(item) == "string" and item:match("^[%w_]+$") and x and y and x == x and y == y and amount > 0 and amount < 65536 then
                -- 与常规生成共用带校验值的信封。
                if __MCF_SCOPE.QueueSpawnBroadcast(item, math.floor(amount), x, y, key,
                    event.vx, event.vy, event.pickupDelay, event.drag, "batch", dim, event.dur, event.ench) then
                    count = count + 1
                end
            end
        end
    end
    return { count }
end
-- 兼容旧名字（方块系统可能还在用 mcf_drops_spawn_batch）
mcf_drops_spawn_batch = mcf_items_spawn_batch
-- 世界重同步补发：房主把在场掉落物全量重发一遍。
-- 重进/中途加入的端虽然能从引擎恢复的 data.mcfItems 里看到账本，
-- 但本地的掉落实体是各端自己生成的，恢复窗口错过广播就会缺。
-- 走同一批量接口排队广播，收端按 key 去重，已同步的端不会出现双份。
function mcf_items_resync_broadcast()  -- 房主重发全部在场掉落物
    local state = __MCF_SCOPE.EnsureShared()  -- 共同掉落账本
    if type(state) ~= "table" or type(state.items) ~= "table" then return { 0 } end
    local events = {}
    for i = 1, #state.items do
        local it = state.items[i]  -- 当前掉落物记录
        if type(it) == "table" and type(it.item) == "string" and (tonumber(it.count) or 0) > 0
            and type(it.key) == "string" and it.key ~= "" then
            events[#events + 1] = {
                item = it.item, count = it.count, x = it.x, y = it.y,
                key = it.key or "", vx = it.vx or 0, vy = it.vy or 0,
                pickupDelay = it.pickupDelay or "", drag = it.drag or "",
-- 重发必须带维度：中途加入的端只拿到这一份广播，缺了 dim 会把下界的
-- 掉落物当成主世界的掉落在自己视口里画出来（且位置全靠基岩盖附近）。
                dim = __MCF_SCOPE.ItemDimOf(it), dur = it.dur, ench = it.ench,
            }
        end
    end
    return mcf_items_spawn_batch(events)
end
-- 某端掉落生成失败时向房主请求一次全量重发（限频 5 秒），按 key 去重。
function MCF_DropResyncRequest(params)
    if not __MCF_SCOPE.IsAuthority() then return false end
    local frame = tonumber(type(data) == "table" and data.mcfFrame or nil) or 0
    if frame - (tonumber(data.mcfDropResyncAt) or -9999) < 125 then return false end
    data.mcfDropResyncAt = frame
    mcf_items_resync_broadcast()
    return true
end
-- 这颗掉落是不是这名玩家自己丢出来的。
-- 判定丢出者：掉落 key 形如 "drop:<客户端号>:…"（第二段是客户端号
-- 0..15）、"wb:<客户端号或playerId>:…"（工作台两种都可能出现）或
-- "tx:<playerId>:…"（共同事务生成，第二段是 playerId；
-- floor(pid/10000) 即客户端号，与 MCF_PlayerSpawn 的身份规则一致）。
function __MCF_SCOPE.IsDropper(it, playerId)
    if playerId == nil or type(it) ~= "table" then return false end
    local prefix, seg = tostring(it.key or ""):match("^(%w+):(%d+):")
    if prefix ~= "drop" and prefix ~= "wb" and prefix ~= "tx" then return false end
    seg = tonumber(seg)
    if seg == nil then return false end
    local client = math.floor((tonumber(playerId) or -1) / 10000)
-- 第二段可能是客户端号（drop/wb），也可能是 playerId（wb 工作台 / tx）——
-- 两种都对上才算"自己丢的"；房主 pid<10000 也正确
    return (seg == client) or (math.floor(seg / 10000) == client)
end
-- 有效拾取延迟（需求：重新加回 1 秒拾取时间限制）：
-- · 全局 PickupDelaySeconds（默认 1 秒）对**所有玩家**一视同仁：
--   掉落刚生成的那一秒谁也捡不走，各端先把同一个 key 的记录收敛成一份；
-- · 单颗自带 pickupDelay 的只可能更长（Q 键丢出 / 死亡掉落要飞一会儿）；
-- · 丢出者本人再叠一层 SelfPickupDelaySeconds，防止松手就被自己吸回背包；
-- · 该延迟只决定"能不能捡"，不参与"发给谁"——归属由共同账本决定。
function __MCF_SCOPE.EffectivePickupDelay(it, playerId)
    local cfg = __MCF_SCOPE.Config
    local delay = math.max(0, tonumber(cfg and cfg.PickupDelaySeconds) or 0)
    local own = tonumber(it and it.pickupDelay)
    if own ~= nil and own > delay then delay = own end
    if playerId ~= nil and __MCF_SCOPE.IsDropper(it, playerId) then
        local selfDelay = math.max(0, tonumber(cfg and cfg.SelfPickupDelaySeconds) or 0)
        if selfDelay > delay then delay = selfDelay end
    end
    return delay
end
mcf_items_pickup_delay = __MCF_SCOPE.EffectivePickupDelay  -- 全局别名：玩家模块的共同拾取结算用
-- 玩家模块接口：查询/拾取附近物品（共同事务内调用的破坏性入口）
-- ★ 这里以前自己 table.remove + DeleteView，完全绕开账本；现在统一交给
--   TakeStrict：同一条记录的发放量受 consumed/capacity 约束，绝不可能发两份。
function mcf_items_collect_near(x, y, radius, playerId)
    if type(MCFNet) ~= "table" or MCFNet.shared ~= true then return {} end
    x, y = tonumber(x), tonumber(y)
    radius = tonumber(radius) or (tonumber(__MCF_SCOPE.Config.PickupRadius) or 1.8) * 128
    if x == nil or y == nil then return {} end
    local state = __MCF_SCOPE.EnsureShared()
    local out = {}
    local r2 = radius * radius
    local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
    local player = MCFNet.Canonical(playerId)
    if not player then return out end
    local viewDim = tonumber(player.worldIndex) or 0
-- 先把候选 id 抓成快照：TakeStrict 会删记录，边遍历边删会跳行
    local ids = {}
    for i = 1, #state.items do
        local it = state.items[i]
        if type(it) == "table" then
            local dx, dy = (tonumber(it.x) or 0) - x, (tonumber(it.y) or 0) - y
            local delay = __MCF_SCOPE.EffectivePickupDelay(it, playerId)
            if __MCF_SCOPE.ItemDimOf(it) == viewDim
                and dx * dx + dy * dy <= r2
                and (tonumber(it.age) or 0) >= delay
                and not __MCF_SCOPE.Items.IsTaken(state, it.id) then
                ids[#ids + 1] = it.id
            end
        end
    end
    for i = 1, #ids do
        local id = ids[i]
        local probe = __MCF_SCOPE.FindById(state, id)
        if probe ~= nil then
-- 注册器钩子：外部模组可以让某件东西"这一下捡不起来"（任务物品 / 上锁的战利品）。
            local allowed = true
            if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
                local ctx = {
                    item = probe.item, count = probe.count, id = probe.id,
                    actor = playerId, owner = probe.item,
                }
                MCF_Invoke(MCFRegistry.Emit, "item.pickup", ctx)
                if ctx.cancelled == true then allowed = false end
            end
            if allowed then
                local res = __MCF_SCOPE.Items.TakeStrict(id,
                    math.max(1, math.floor(tonumber(probe.count) or 1)),
                    playerId, frame, 0)
                if res.ok == true then
                    out[#out + 1] = {
                        item = res.item, count = res.granted,
                        id = id, key = probe.key,
                    }
                end
            end
        end
    end
    return out
end
mcf_drops_collect_near = mcf_items_collect_near
-- 注：远端"被别人捡走"的同步由上面的 MCF_DropPickup(id) 处理（V0.1.5 原版，
-- 内部调 Items.Remove：删列表 + 清 byKey + DeleteView），不要重复定义。
function mcf_items_peek_near(x, y, radius, playerId)
    x, y = tonumber(x), tonumber(y)
    radius = tonumber(radius) or (tonumber(__MCF_SCOPE.Config.PickupRadius) or 1.8) * 128
    if x == nil or y == nil then return {} end
    local state = __MCF_SCOPE.EnsureShared()
    local out = {}
    local r2 = radius * radius
-- 维度闸门同 collect_near：只看本机当前维度里的掉落物。
-- peek 是拾取模块（Pickup.Tick）的唯一查询入口，这里过滤等于同时修好了
-- "看得见"和"捡得到"两条路径，不必再在玩家模块里各写一遍。
    local viewDim = __MCF_SCOPE.CurrentViewDim()
    for i = 1, #state.items do
        local it = state.items[i]
        local dx, dy = it.x - x, it.y - y
-- 冷却：全局 1 秒（PickupDelaySeconds）+ 单颗自带延迟 + 丢出者自拾延迟
        local delay = __MCF_SCOPE.EffectivePickupDelay(it, playerId)
-- 严格账本：已经彻底结算过的记录不再出现在候选列表里。
-- 这一步是"看起来还能捡、其实一捡就被拒"的唯一防线，漏了就会反复发空请求。
        if __MCF_SCOPE.ItemDimOf(it) == viewDim
            and dx * dx + dy * dy <= r2 and (it.age or 0) >= delay
            and not __MCF_SCOPE.Items.IsTaken(state, it.id) then
            out[#out + 1] = {
                item = it.item,
                count = math.max(1, math.floor(tonumber(it.count) or 1)),
                id = it.id,
                key = it.key,
            }
        end
    end
    if MCFLog then MCFLog.Count("pickup_scan") end
    return out
end
mcf_drops_peek_near = mcf_items_peek_near
-- 从指定掉落物里取走 amount 个（兼容旧接口）。
-- 返回：{ left = 剩余数量 }（0 = 这颗已经空了、控件也删了）；{ missing = true } = 这颗已经不在
-- ★ 实现统一转发到 TakeStrict：账本、上限、taken 幂等全部只有一套。
--   旧调用方（包括残留的本地拾取代码）就算重复调用，也只会拿到 missing，
--   再也不会"本地加一份、地上还没删"地刷出第二份。
function mcf_items_take(id, amount)
    id = math.floor(tonumber(id) or 0)
    amount = math.floor(tonumber(amount) or 0)
    if id <= 0 or amount <= 0 then
        MCFLog.Count("drop_take_reject", 1, "Warn")
        return nil
    end
    local res = __MCF_SCOPE.Items.TakeStrict(id, amount, nil, nil, nil)
    if res.ok == true then
        return { left = math.max(0, math.floor(tonumber(res.left) or 0)) }
    end
    if res.reason == "missing" or res.reason == "taken"
        or res.reason == "exhausted" or res.reason == "empty" then
        MCFLog.Count("drop_take_missing", 1, "Warn")
        return { missing = true }
    end
    return nil
end
mcf_drops_take = mcf_items_take
-- 物品列表（含名称 / 图标 / 最大堆叠数）
function mcf_items_list()
    return __MCF_SCOPE.Items.ItemList()
end
mcf_drops_items = mcf_items_list
-- 物品表版本号：外部模组（附魔拓展 / 维度拓展）在**运行期**才注册物品，
-- 而 JEI 在 Load 阶段只取一次 mcf_items_list。没有版本号时后注册的东西
-- 永远进不了图鉴（表现：JEI 里一本附魔书都没有）。
-- 每次有新物品落进 itemOrder 就把版本号 +1，JEI 比对到变化就重取。
function __MCF_SCOPE.Items.BumpRevision()
    local cfg = __MCF_SCOPE.Config
    if type(cfg) ~= "table" then return 0 end
    cfg.itemRevision = (tonumber(cfg.itemRevision) or 0) + 1
    return cfg.itemRevision
end
function mcf_items_revision()
    local cfg = __MCF_SCOPE.Config
    if type(cfg) ~= "table" then return 0 end
    return math.floor(tonumber(cfg.itemRevision) or 0)
end
-- 单个物品定义；未知物品返回默认定义（不会返回 nil）
function mcf_items_define(item)
    if type(item) ~= "string" or item == "" then return nil end
-- 工坊编号物品常用 "命名空间:基础名"（"3850058325:sword"）引用。本机注册表
-- 只认真实注册名：带前缀的查询先归一到基础名，否则 weapon / tool / armor /
-- glint 这些字段全部读不到，手持模型、附魔遮罩、附魔分组会一起失配。
    if __MCF_SCOPE.Items.items[item] == nil and type(MCF_ItemBase) == "function" then
        local base = MCF_ItemBase(item)
        if base ~= item and base ~= "" and __MCF_SCOPE.Items.items[base] ~= nil then
            item = base
        end
    end
    if __MCF_SCOPE.Items.items[item] == nil then __MCF_SCOPE.Items.RegisterItem({ item = item }) end
    local def = __MCF_SCOPE.Items.items[item]
-- 对应语言表：返回替换过 label/description 的**副本**（中文模式返回原定义）。
-- 不改原定义：副本只被 ToolOf/ArmorOf/FoodOf 这类只读查询消费。
    local en = __MCF_SCOPE.LangDef(item)
    local langLabelSet = false
    if type(en) == "table"
        and ((type(en.label) == "string" and en.label ~= "")
            or (type(en.description) == "string" and en.description ~= "")) then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        if type(en.label) == "string" and en.label ~= "" then
            copy.label = en.label
            langLabelSet = true
        end
        if type(en.description) == "string" and en.description ~= "" then
            copy.description = en.description
        end
        def = copy
    end
-- 语言表里没有这条物品（外部模组注册的方块 / 附魔书都不在表里）时，
-- 退到定义自带的外语简介 —— 与 LabelFor 对 labelEn / labelRu 的处理同一套口径。
-- 漏了这一段，英文 / 俄语模式下这几件东西的提示框就只剩标题。
    local mode = __MCF_SCOPE.ItemLang()
    if mode == "en" and type(def.descriptionEn) == "string" and def.descriptionEn ~= "" then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        copy.description = def.descriptionEn
        def = copy
    elseif mode == "ru" and type(def.descriptionRu) == "string" and def.descriptionRu ~= "" then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        copy.description = def.descriptionRu
        def = copy
    end
-- 名称同样要有外语兜底：附魔书这类运行期注册的物品不在语言表里，
-- 只换简介不换名字时提示框标题会一直停在中文（英文 / 俄文客户端都复现）。
    if langLabelSet ~= true and mode == "en"
        and type(def.labelEn) == "string" and def.labelEn ~= "" then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        copy.label = def.labelEn
        def = copy
    elseif langLabelSet ~= true and mode == "ru"
        and type(def.labelRu) == "string" and def.labelRu ~= "" then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        copy.label = def.labelRu
        def = copy
    end
-- 模式化名称 / 简介：与 ItemList / LabelFor 同一套规则（见 01_definitions.lua 的
-- MODE_NAMES）。提示框拿简介走的就是这里，漏了这一步就会出现
-- "标题是击退棒、简介还是烈焰棒那一段"。
    local modeName = __MCF_SCOPE.ModeNameOf(item)
    if type(modeName) == "table" then
        local copy = {}
        for key, value in pairs(def) do copy[key] = value end
        if type(modeName.label) == "string" and modeName.label ~= "" then
            copy.label = modeName.label
        end
        if type(modeName.description) == "string" and modeName.description ~= "" then
            copy.description = modeName.description
        end
        return copy
    end
    return def
end
-- 最大堆叠数（玩家模块背包合并/溢出判定用）
function mcf_items_max_stack(item)
    if type(item) == "string" and item ~= "" and __MCF_SCOPE.Items.items[item] == nil then
        __MCF_SCOPE.Items.RegisterItem({ item = item })
    end
    return __MCF_SCOPE.MaxStackOf(item)
end
-- 耐久度上限（玩家模块扣耐久 / 悬浮提示用）；没有耐久定义的物品返回 0
function mcf_items_max_durability(item)
    if type(item) ~= "string" or item == "" then return 0 end
    if __MCF_SCOPE.Items.items[item] == nil then __MCF_SCOPE.Items.RegisterItem({ item = item }) end
    local maxDur = __MCF_SCOPE.MaxDurOf(item)
    return (maxDur ~= nil) and maxDur or 0
end
-- 显示名
function mcf_items_label(item)
    return __MCF_SCOPE.Items.LabelFor(item)
end
-- 物理
function __MCF_SCOPE.RemoveAt(state, i, it, reason)
-- 离开世界的记录一律进 taken 账本（岩浆 / 超时 / 合堆 / 掉出地图）：
-- 之后再出现同 id 的拾取请求（晚到包 / 重放包）都会被 TakeStrict 直接拒绝。
    local rid = math.floor(tonumber(it.id) or 0)
    if rid > 0 then
        if type(state.taken) ~= "table" then state.taken = {} end
        state.taken[rid] = true
    end
    table.remove(state.items, i)
    Retire(state, it.key)
    __MCF_SCOPE.DeleteView(it.id)
    MCFLog.Count("drop_remove")
end
