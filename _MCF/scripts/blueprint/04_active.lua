-- blueprint/04_active.lua —— 激活记录、碰撞隐藏、写钩子与本地缓存
-- 权威状态：data.mcfPortalActive = { rev, records = { recKey -> rec } }
-- 本机缓存（可按 rev/stride 重建）：activeByDim / fillByDim / Blocks.NoCollide
Blueprint.applying = false
Blueprint.echoing = false
Blueprint.cacheRev = nil
Blueprint.cacheStride = nil
Blueprint.activeByDim = {}
Blueprint.fillByDim = {}
Blueprint.fillRecs = {}
Blueprint.pendingSites = {}
local VALIDATE_EVERY = 100
local function Log(text)
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "[MCF.Blueprint] " .. tostring(text))
    end
end
-- ★ 整批写 / 拆方块后立即刷新方块显示：渲染模块（_mcf_world）平时每
-- 10 物理帧才轮询一次增量日志，传送门一次十几格的成形 / 拆除会先看到
-- 半成品画面。这里同步叫它拉一次增量（MCF_CallScript 引擎调用，只在本机
-- 生效、不走网络）。渲染模块没装 / 没就绪时静默忽略 —— 那时的方块显示
-- 本来就由框架自己接管。
local function FlushBlockRender()
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return
    end
    MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_world"), -1,
        "mcf_blocks_sync_now", {}, nil)
end
Blueprint.FlushRender = FlushBlockRender
-- 共享门户对账广播：把"某条记录已成形 / 已拆除"的最终参数广播给所有端。
-- 门蓝图此前完全依赖"各端独立确定性重算"（OnCellWrite → Activate），没有对账：
-- 任何一端因时序差异漏掉一次激活（维度初始化 busy 被拒、事件顺序差、
-- 注册 / 视图切换窗口），该端 data.mcfPortalActive 就**永久**缺这条记录，
-- PortalUse 以 no_rec 拒绝、配对门也不再生成 —— 表现就是"别的玩家建的门
-- 我这端永远出不来"（log.txt 可见成串的 portal use reject: no_rec）。
-- 事件只传最终参数（规则口径：SendScriptEvent 只同步传入参数），
-- 各端按同一参数补建 / 补拆，幂等（记录已存在直接跳过，不会循环广播）。
function Blueprint.Broadcast(payload)
    if Blueprint.echoing == true then return false end
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table"
        or type(Grid.Api.SendEventLater) ~= "function" then return false end
    Grid.Api.SendEventLater("MCF_PortalSync", payload, MCF_Target("_mcf"))
    return true
end
function Blueprint.RecordKey(dim, key, col, row)
    return tostring(dim) .. ":" .. tostring(key) .. ":" .. tostring(col) .. ":" .. tostring(row)
end
local function ActiveRoot(create)
    if type(data) ~= "table" then return nil end
    local root = data.mcfPortalActive
    if type(root) ~= "table" then
        if create ~= true then return nil end
        root = { rev = 0, records = {} }
        data.mcfPortalActive = root
    end
    if type(root.records) ~= "table" then
        if create ~= true then return nil end
        root.records = {}
    end
    return root
end
Blueprint.ActiveRoot = ActiveRoot
-- ★ 新记录宽限窗口：记录在 data（共享表）里，方块编辑走 MCF_BlockSet 事件
-- 队列 —— 两条通道的到达时序没有先后保证。对端建好配对门后，本端可能先
-- 看到记录、后收到那 16 格方块；中途加入的重放窗口同理。窗口里校验必然
-- 失败，直接拆记录的话，对端的 form| 和本端的 break| 会互相触发，两端打
-- 成拆了建、建了拆的死循环（log 里成串的 pattern_broken / peer_sync），
-- 最后往往停在"方块还在、记录没了"的孤儿门上——无记录 = 无 NoCollide
-- （碰撞实心）、挖掘也不触发拆除。规则：本端从未验证成功过的记录，宽限
-- 期内校验失败先容忍；一旦验证成功（方块齐了）立即转为严格校验，之后
-- 再失败就是真坏了，照常拆除。
local SEEN_GRACE = 300  -- 物理帧（约 12 秒）：覆盖 data 同步与编辑事件的时序差
Blueprint.seenAt = {}   -- recKey -> 本端首次发现校验失败的物理帧
Blueprint.verified = {} -- recKey -> 本端已完整验证过一次（方块与图案对上过）
local function FrameNow()
    return tonumber(MCF and MCF.lastFrame) or 0
end
-- 这次校验失败要不要暂时容忍（从未在本端验证成功 + 还在宽限期内）
local function TolerateMissing(recKey)
    if Blueprint.verified[recKey] == true then return false end
    local seen = Blueprint.seenAt[recKey]
    if seen == nil then
        Blueprint.seenAt[recKey] = FrameNow()
        return true
    end
    return FrameNow() - seen < SEEN_GRACE
end
-- 校验并记账：成功记 verified（此后严格），失败按宽限规则决定是否容忍。
-- 返回 true = 校验通过或（宽限期内）容忍；false = 真的坏了，调用方应拆除。
local function ValidateTolerant(rec, recKey)
    if Blueprint.Validate(rec) then
        Blueprint.verified[recKey] = true
        return true
    end
    return TolerateMissing(recKey)
end
-- 重建本机缓存：NoCollide 集合、fill 格 -> 记录、按维度分组的记录表
local function RebuildCaches()
    local root = ActiveRoot(false)
    local records = root and root.records or {}
    local keys = {}
    local key
    for key in pairs(records) do keys[#keys + 1] = key end
    table.sort(keys)
    Blueprint.activeByDim = {}
    Blueprint.fillByDim = {}
    Blueprint.fillRecs = {}
    local noCollide = {}
    local up = Blueprint.UpSign()
    local i
    for i = 1, #keys do
        local rec = records[keys[i]]
        if type(rec) == "table" then
            local def = Blueprint.Def(rec.key)
            if def ~= nil then
-- 底行黑曜石保留碰撞：它是传送门的地板，落地吸附与站立都以它为准。
-- 只隐藏侧框和顶框的碰撞，玩家仍可从侧面走进门里。
                local groundDr = (up > 0) and 0 or (def.height - 1)
                local dim = math.floor(tonumber(rec.dim) or 0)
                local list = Blueprint.activeByDim[dim]
                if list == nil then list = {}; Blueprint.activeByDim[dim] = list end
                list[#list + 1] = rec
                Blueprint.fillRecs[keys[i]] = rec
                local fillSet = Blueprint.fillByDim[dim]
                if fillSet == nil then fillSet = {}; Blueprint.fillByDim[dim] = fillSet end
                local nc = noCollide[dim]
                local c
                for c = 1, #def.cells do
                    local cell = def.cells[c]
                    local idx = Blocks.IndexSafe(rec.col + cell.dc, rec.row + cell.dr)
                    if idx ~= nil then
                        if cell.kind == "fill" then
                            fillSet[idx] = keys[i]
                        elseif cell.kind == "palette" then
-- 接触黑曜石框也算进入传送门：frame 格同样登记进接触表
                            fillSet[idx] = keys[i]
                            if def.noCollide and cell.dr ~= groundDr then
                                if nc == nil then nc = {}; noCollide[dim] = nc end
                                nc[idx] = true
                            end
                        end
                    end
                end
            end
        end
    end
    Blocks.NoCollide = noCollide
    Blueprint.cacheToken = Blocks.NoCollide
    Blueprint.cacheRev = root ~= nil and (tonumber(root.rev) or 0) or -1
    Blueprint.cacheStride = Blocks.stride
-- 碰撞缓存按 Blocks.revision 失效：NoCollide 变了必须让它重建一次
    Blocks.BumpRevision()
end
function Blueprint.EnsureCache()
    local root = ActiveRoot(false)
    local rev = root ~= nil and (tonumber(root.rev) or 0) or -1
-- ★ cacheToken：Blocks.Clear / ClearAllDims / SyncLayout 会把 Blocks.NoCollide
-- 整表换成空表，但不会碰 root.rev —— 只看 rev 的话缓存"看着是新的"，
-- 实际碰撞集合已经全空（所有门实心）。表引用对不上就强制重建。
    if Blueprint.cacheRev ~= rev or Blueprint.cacheStride ~= Blocks.stride
        or Blocks.NoCollide ~= Blueprint.cacheToken then
        RebuildCaches()
    end
end
function Blueprint.Active(recKey)
    local root = ActiveRoot(false)
    if root == nil or type(recKey) ~= "string" then return nil end
    local rec = root.records[recKey]
    return type(rec) == "table" and rec or nil
end
-- 记录是否仍成立：只校验 palette 与 fill 格；角落空气不参与（下界岩浆可流入）
-- 必须切到记录自己的维度再读方块：校验器每次只看到一份方块表，
-- 用当前视图去校验别的维度的门会误判并拆掉它。
function Blueprint.Validate(rec)
    local def = Blueprint.Def(rec.key)
    if def == nil then return false end
    local function Check()
        local i
        for i = 1, #def.cells do
            local cell = def.cells[i]
            if cell.kind ~= "air" then
                local want = (cell.kind == "palette") and def.palette[cell.ch] or def.fillBlock
                local name = Blueprint.BlockNameAt(rec.col + cell.dc, rec.row + cell.dr)
                if name ~= want then return false end
            end
        end
        return true
    end
    local dim = math.floor(tonumber(rec.dim) or 0)
    if dim == Blocks.viewDim then return Check() end
    return Blocks.WithViewDim(dim, Check) == true
end
local function AddPending(def, dim, baseCol, baseRow)
    local recKey = Blueprint.RecordKey(dim, def.key, baseCol, baseRow)
    Blueprint.pendingSites[recKey] = {
        key = def.key, dim = dim, col = baseCol, row = baseRow,
        frame = tonumber(MCF and MCF.lastFrame) or 0,
    }
end
local function Activate(def, baseCol, baseRow, dim, quiet)
-- 其他维度被禁用时不允许成形：图案留在原地，不点亮传送门
    if Dim ~= nil and Dim.Policy ~= nil and type(Dim.Policy.LinkBlocked) == "function"
        and Dim.Policy.LinkBlocked(dim, def) then
        return false
    end
    local recKey = Blueprint.RecordKey(dim, def.key, baseCol, baseRow)
    local root = ActiveRoot(true)
    if root == nil then return false end
    if root.records[recKey] ~= nil then return true end
-- 先验图案再解析 id：图案不完整时不要登记 pending（否则每次放方块都会多几条）
    if not Blueprint.Test(def, baseCol, baseRow) then return false end
    local fillId, _, missing = Blueprint.Resolve(def)
    if missing then AddPending(def, dim, baseCol, baseRow); return false end
    local prevApplying = Blueprint.applying
    Blueprint.applying = true
-- 先整体检查基岩：避免清到一半才发现内部有基岩，留下半成品
    local i
    for i = 1, #def.cells do
        local cell = def.cells[i]
        if cell.kind == "fill"
            and Blueprint.BlockNameAt(baseCol + cell.dc, baseRow + cell.dr) == "bedrock" then
            Blueprint.applying = prevApplying
            return false
        end
    end
    for i = 1, #def.cells do
        local cell = def.cells[i]
        if cell.kind == "fill" then
            local col, row = baseCol + cell.dc, baseRow + cell.dr
            local fillName = Blueprint.BlockNameAt(col, row)
-- 内部格允许是任意方块：清掉后放传送门
            if fillName ~= "" then
                Blocks.Remove(col, row, true, "blueprint")
                Blueprint.RecordEdit(dim, col, row, "")
            end
            if Blocks.At(col, row) == 0 then
                Blocks.Place(col, row, fillId)
                Blueprint.RecordEdit(dim, col, row, def.fillBlock)
            end
        end
    end
    root.records[recKey] = { key = def.key, dim = dim, col = baseCol, row = baseRow }
    root.rev = (tonumber(root.rev) or 0) + 1
-- ★ 本端亲手建的记录立即视为已验证：Test 通过 + 填充刚落齐，方块在本端
-- 是完整的 —— 宽限窗口只该留给"纯 data 同步到达、没参与本地创建"的记录。
-- 不标记的话，玩家搭好门后的头几秒内挖门会被宽限容忍掉（挖掘不拆蓝图）。
    Blueprint.verified[recKey] = true
    Blueprint.seenAt[recKey] = nil
    Blueprint.applying = prevApplying
    Blueprint.pendingSites[recKey] = nil
    Blueprint.EnsureCache()
    Log(string.format("activate key=%s dim=%d col=%d row=%d",
        def.key, dim, baseCol, baseRow))
-- 成形对账广播：让漏掉这次激活的端按同一参数补建（quiet = 对账回声路径不再广播）
    if quiet ~= true then
        Blueprint.Broadcast("form|" .. recKey .. "|" .. def.key
            .. "|" .. tostring(dim) .. "|" .. tostring(baseCol) .. "|" .. tostring(baseRow))
    end
    FlushBlockRender()
    return true
end
function Blueprint.Deactivate(recKey, reason, quiet)
    local root = ActiveRoot(false)
    local rec = root and root.records[recKey] or nil
    if type(rec) ~= "table" then return false end
    local def = Blueprint.Def(rec.key)
    local prevApplying = Blueprint.applying
    Blueprint.applying = true
    local dim = math.floor(tonumber(rec.dim) or 0)
    if def ~= nil then
-- 填充格清理必须在记录自己的维度上做：ValidateAll 全维度扫描时当前视图
-- 可能停在别的维度，直接读方块会读到错误的表 —— 清错 / 清不掉，编辑还记错维度。
        Blocks.WithViewDim(dim, function()
            local i
            for i = 1, #def.cells do
                local cell = def.cells[i]
                if cell.kind == "fill" then
                    local col, row = rec.col + cell.dc, rec.row + cell.dr
                    if Blueprint.BlockNameAt(col, row) == def.fillBlock then
                        Blocks.Remove(col, row, true, "blueprint")
                        Blueprint.RecordEdit(dim, col, row, "")
                    end
                end
            end
            return true
        end)
    end
    root.records[recKey] = nil
-- 记录没了，宽限 / 验证状态一并清掉（同 key 重建时按新记录重新走宽限流程）
    Blueprint.seenAt[recKey] = nil
    Blueprint.verified[recKey] = nil
-- 配对端解除绑定；遍历必须先排序，保证各端一致
    local keys = {}
    local key
    for key in pairs(root.records) do keys[#keys + 1] = key end
    table.sort(keys)
    if rec.pair ~= nil then
        local i
        for i = 1, #keys do
            local other = root.records[keys[i]]
            if type(other) == "table" and other.pair == rec.pair then
                other.pair = nil
            end
        end
    end
    root.rev = (tonumber(root.rev) or 0) + 1
    Blueprint.applying = prevApplying
    Blueprint.EnsureCache()
    Log(string.format("deactivate key=%s dim=%s col=%s row=%s (%s)",
        tostring(rec.key), tostring(rec.dim), tostring(rec.col), tostring(rec.row),
        tostring(reason)))
-- 拆除对账广播：让记录残留在其他端的端同步拆掉（quiet = 回声路径不再广播）
    if quiet ~= true then
        Blueprint.Broadcast("break|" .. recKey)
    end
    FlushBlockRender()
    return true
end
-- 收端：对账广播处理体（根 script.lua 有同名 MCF_PortalSync 包装）
-- · form：本端没有这条记录才补建 —— 图案块（黑曜石）走 MCF_BlockSet 队列，
--   与本事件同一 FIFO，先到；万一还差几格（乱序 / 补发路上）走 pendingSites
--   的既有重试机制（每 25 帧重试，250 帧超时），不在这里死等。
-- · break：本端有这条记录才补拆；两端都没有就是无操作。
-- 全程 echoing = true：回声路径的 Activate / Deactivate 不再二次广播。
function Blueprint.OnPeerSync(params)
    if type(params) ~= "string" then return false end
    local kind, rest = params:match("^(%a+)|(.+)$")
    if kind == nil or rest == nil then return false end
    if kind == "break" then
        local root = ActiveRoot(false)
        if root == nil or type(root.records) ~= "table"
            or root.records[rest] == nil then return true end
        Blueprint.echoing = true
        local ok = Blueprint.Deactivate(rest, "peer_sync", true)
        Blueprint.echoing = false
        return ok == true
    end
    if kind == "form" then
        local recKey, keyS, dimS, colS, rowS =
            rest:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
        if recKey == nil then return false end
        local root = ActiveRoot(false)
        if root ~= nil and type(root.records) == "table"
            and root.records[recKey] ~= nil then
            return true    -- 本端已成形：确定性路径建过，幂等跳过
        end
        local dim = math.floor(tonumber(dimS) or -1)
        local col = math.floor(tonumber(colS) or -1)
        local row = math.floor(tonumber(rowS) or -1)
        local def = Blueprint.Def(keyS)
        if def == nil or dim < 0 or col < 0 or row < 0 then return false end
        local previousBlind = Blocks.SetPredictBlind(true)
        local okDone = false
        if Blocks.WithViewDim(dim, function()
            return Blueprint.Test(def, col, row)
        end) == true then
            Blueprint.echoing = true
            okDone = Activate(def, col, row, dim, true) == true
            Blueprint.echoing = false
        else
-- 图案还没凑齐：登记候选点等重试（与"方块注册未就绪"同一套机制）
            AddPending(def, dim, col, row)
            okDone = true
        end
        Blocks.SetPredictBlind(previousBlind)
        return okDone
    end
    return false
end
-- 任一格被写后：先拆掉被破坏的活动蓝图，再尝试新成形
function Blueprint.OnCellWrite(col, row)
    if Blueprint.applying then return end
-- ★ 方块同步 / 重放（MCF_BlockSet）落格时不做蓝图对账：这条通道写入的是
--   "发送端已经定型的最终状态"，流中间态不代表最终世界（对端同一次操作的
--   删除编辑 + 放置编辑先后到达）。在这里逐格拆/建记录，会把中间态误判成
--   图案损坏 -> 拆记录 -> 后续放置编辑又把它建回来 -> 两端互相回声，就是
--   log 里每逢传送门必刷的 pattern_broken / activate 风暴（还会把增量日志
--   搅出震荡写入，镜像对账跟着报幽灵方块）。重放结束后的最终状态由
--   ValidateAll（已带 replaySettled 门）与 form| / break| 对账事件兜底。
    local sync = type(Grid) == "table" and Grid.BlockSync or nil
    if sync ~= nil and sync.applying == true then return end
    if type(Blocks) ~= "table" or Blocks.logPlacements ~= true then return end
    if not Grid.Grid.InRange(col, row) then return end
    local previousBlind = Blocks.SetPredictBlind(true)
    local ok, err = pcall(function()
        Blueprint.EnsureCache()
        local dim = Blocks.viewDim
        local list = Blueprint.activeByDim[dim]
        if type(list) == "table" then
            local i
            for i = #list, 1, -1 do
                local rec = list[i]
                local def = Blueprint.Def(rec.key)
                if def ~= nil and col >= rec.col and col < rec.col + def.width
                    and row >= rec.row and row < rec.row + def.height then
                    local recKey = Blueprint.RecordKey(rec.dim, rec.key, rec.col, rec.row)
                    if not ValidateTolerant(rec, recKey) then
                        Blueprint.Deactivate(recKey, "pattern_broken")
                    end
                end
            end
        end
        local defs = Blueprint.All()
        local writtenName = Blueprint.BlockNameAt(col, row)
        local i
        for i = 1, #defs do
            local def = defs[i]
-- 只有写进来的是调色板方块时才可能补全图案；空气写入只走上面的拆除检查
            local relevant = false
            local ch, blockName
            for ch, blockName in pairs(def.palette) do
                if blockName == writtenName then relevant = true; break end
            end
            if relevant and (def.dim == -1 or def.dim == dim) then
                local c
                for c = 1, #def.cells do
                    local cell = def.cells[c]
                    Activate(def, col - cell.dc, row - cell.dr, dim)
                end
            end
        end
    end)
    Blocks.SetPredictBlind(previousBlind)
    if not ok then
        Blueprint.applying = false
        Log("scan failed: " .. tostring(err))
    end
end
-- 注册未完成时先记下候选点，注册好以后按帧重试
local function RetryPending(frame)
    local sites = Blueprint.pendingSites
    local keys = {}
    local key
    for key in pairs(sites) do keys[#keys + 1] = key end
    if #keys == 0 then return end
    table.sort(keys)
    local previousBlind = Blocks.SetPredictBlind(true)
    local i
    for i = 1, #keys do
        local site = sites[keys[i]]
        local def = Blueprint.Def(site.key)
        local done = false
        if def ~= nil and frame <= site.frame + 250 then
-- 重试时视图可能已经切到别的维度：必须回到候选点自己的维度上判定和落块
            done = Blocks.WithViewDim(site.dim, function()
                return Activate(def, site.col, site.row, site.dim)
            end) == true
        end
        if done or frame > site.frame + 250 then sites[keys[i]] = nil end
    end
    Blocks.SetPredictBlind(previousBlind)
end
function Blueprint.ValidateAll()
    local root = ActiveRoot(false)
    local records = root and root.records or {}
    local keys = {}
    local key
    for key in pairs(records) do keys[#keys + 1] = key end
    table.sort(keys)
    local i
    for i = 1, #keys do
        local rec = records[keys[i]]
        if type(rec) == "table" and not ValidateTolerant(rec, keys[i]) then
            Blueprint.Deactivate(keys[i], "validate")
        end
    end
end
function Blueprint.Tick(frame)
    Blueprint.EnsureCache()
    if frame % 25 == 0 then RetryPending(frame) end
    if frame % VALIDATE_EVERY == 0 and Blocks.logPlacements == true then
        local sync = Grid.BlockSync
        if type(sync) ~= "table" or (sync.replaySettled == true
            and sync.pendingReplay ~= true) then
            Blueprint.ValidateAll()
        end
    end
end
-- 哪条活动记录盖着这一格（含维度匹配）：返回 recKey 或 nil。
-- ClearAround 扩圈清空用它排除"别的门"：两扇门距离近时（扩圈 2 格必然撞上），
-- 不跳过就会把邻居门的框拆掉，邻居记录随后被 ValidateAll 判坏拆除 ——
-- 表现就是另一扇门莫名消失、或变成"方块在、记录没"的实心孤儿。
function Blueprint.RecordCovering(dim, col, row)
    local root = ActiveRoot(false)
    if root == nil or type(root.records) ~= "table" then return nil end
    dim = math.floor(tonumber(dim) or 0)
    col = math.floor(tonumber(col) or 0)
    row = math.floor(tonumber(row) or 0)
    local keys = {}
    local key
    for key in pairs(root.records) do keys[#keys + 1] = key end
    table.sort(keys)
    local i
    for i = 1, #keys do
        local rec = root.records[keys[i]]
        if type(rec) == "table" and math.floor(tonumber(rec.dim) or 0) == dim then
            local def = Blueprint.Def(rec.key)
            if def ~= nil and col >= rec.col and col < rec.col + def.width
                and row >= rec.row and row < rec.row + def.height then
                return keys[i]
            end
        end
    end
    return nil
end
-- 站在/贴着传送门里的判定入口：fill 格或 frame（黑曜石）格 -> 记录
function Blueprint.FillAt(col, row, dim)
    Blueprint.EnsureCache()
    if dim == nil then dim = Blocks.viewDim end
    dim = math.floor(tonumber(dim) or 0)
    local fillSet = Blueprint.fillByDim[dim]
    if fillSet == nil then return nil end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return nil end
    local recKey = fillSet[idx]
    if recKey == nil then return nil end
    local rec = Blueprint.fillRecs[recKey]
    if rec == nil then return nil end
    return { recordKey = recKey, key = rec.key, dim = dim, col = rec.col, row = rec.row }
end
-- 身体接触判定：只看脚 / 头实际占据的两格。
-- 脚底向天空侧偏 1/8 格，避免站在门框顶面时取到下方地面那一格。
function Blueprint.BodyRecordAt(x, y)
    local grid = Grid.Grid
    local cell = tonumber(grid.cellSize) or 0
    if cell <= 0 then cell = 32 end
    local up = Blueprint.UpSign()
    local col, row = grid.CellFromWorld(x, y + up * cell * 0.125)
    if col == nil then return nil end
    local got = Blueprint.FillAt(col, row)
    if got ~= nil then return got end
    return Blueprint.FillAt(col, row + up)
end
function Blueprint.Reset()
    Blueprint.applying = false
    Blueprint.echoing = false
    Blueprint.cacheRev = nil
    Blueprint.cacheStride = nil
    Blueprint.cacheToken = nil
    Blueprint.activeByDim = {}
    Blueprint.fillByDim = {}
    Blueprint.fillRecs = {}
    Blueprint.pendingSites = {}
    Blueprint.seenAt = {}
    Blueprint.verified = {}
    Blocks.NoCollide = {}
end
-- 追加写钩子；液体模块已占用单槽钩子，这里不能覆盖它
if type(Blocks.AddCellWriteHook) == "function" then
    Blocks.AddCellWriteHook(Blueprint.OnCellWrite)
end