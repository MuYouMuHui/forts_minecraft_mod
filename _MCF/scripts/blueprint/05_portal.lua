-- blueprint/05_portal.lua —— 配对门生成、落点计算与共享传送事件
local function Log(text)
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "[MCF.Blueprint] " .. tostring(text))
    end
end
-- 记录键必须排序后再遍历：配对选择 / 解除绑定都要求各端顺序一致
function Blueprint.RecordList(records)
    local keys = {}
    local key
    for key in pairs(records) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end
-- 来源维度 -> 目标维度：linkKey 指向的维度，若来源已在其中则回主世界 0
function Blueprint.LinkTarget(sourceDim, def)
    if type(def) ~= "table" or def.linkKey == nil then return nil end
    if type(Dim) ~= "table" or type(Dim.Def) ~= "function" then return nil end
    local targetDef = Dim.Def(def.linkKey)
    if targetDef == nil then return nil end
    local target = math.floor(tonumber(targetDef.index) or 0)
    if target <= 0 then return nil end
    if math.floor(tonumber(sourceDim) or 0) == target then return 0 end
    return target
end
-- 世界纵轴符号：+1 = 行号增大是向上，-1 = 行号增大是向下
function Blueprint.UpSign()
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local v = tonumber(mcf_api_GetUpSign())
        if v == 1 or v == -1 then up = v end
    end
    return up
end
-- 图案里靠地面那一行的行号（底行 frame）
function Blueprint.GroundFrameRow(def, rec)
    if Blueprint.UpSign() > 0 then return rec.row end
    return rec.row + def.height - 1
end
-- 内部落地列：4 列图案取靠中心的一列（+2，正好是填充列）
local function CenterColumn(def, rec)
    return rec.col + math.floor(def.width / 2)
end
-- 落点：靠地面那行 frame 上方一格（填充格中心）。
-- 底行黑曜石是门的实心地板；落点放在它上面，物理吸附只会下沉半格站到地板上，
-- 不会取到地板格中心（那会被判成"脚在方块内部"而继续往下掉）。
function Blueprint.LandingFor(rec, def)
    local col = CenterColumn(def, rec)
    local row = Blueprint.GroundFrameRow(def, rec) + Blueprint.UpSign()
    local x, y = Grid.Grid.WorldFromCell(col, row)
    if x == nil then return nil end
    return { x = x, y = y, col = col, row = row }
end
-- 目标维度的安全地表行：
--   主世界从天空侧向下扫，避免从中部起扫直接落进地下；
--   下界从高度中部向下扫，避开顶部基岩盖。
function Blueprint.SurfaceRow(dim, x)
    local grid = Grid.Grid
    local rows = math.floor(tonumber(grid.rows) or 0)
    local cols = math.floor(tonumber(grid.columns) or 0)
    local cell = tonumber(grid.cellSize) or 0
    if rows < 5 or cols < 5 or cell <= 0 then return nil end
    if type(mcf_api_GroundSurfaceAtWorld) ~= "function" then return nil end
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local v = tonumber(mcf_api_GetUpSign())
        if v == 1 or v == -1 then up = v end
    end
    local startY
    if math.floor(tonumber(dim) or 0) == 0 then
        local skyRow = (up > 0) and (rows - 1) or 0
        startY = grid.originY + (skyRow + 0.5) * cell
    else
        startY = grid.originY + rows * 0.5 * cell
    end
    local top = mcf_api_GroundSurfaceAtWorld(x, startY, math.max(12, rows), 3)
    if top == nil then return nil end
-- 表面点回退半格落进实心块内部，再换算成行号
    local _, row = grid.CellFromWorld(x, top - up * 0.5 * cell)
    return row
end
-- 锚点包围盒里只要有基岩就换一个位置，避免生成门时把基岩挖掉
function Blueprint.AnchorHasBedrock(def, baseCol, baseRow)
    local i
    for i = 1, #def.cells do
        local cell = def.cells[i]
        local name = Blueprint.BlockNameAt(baseCol + cell.dc, baseRow + cell.dr)
        if name == "bedrock" then return true end
    end
    return false
end
-- 配对门生成前的扩圈清空：图案外再清两圈，避免门被整面包在地形里只露出一个火柴盒。
-- 靠地面那一侧的扩圈不挖：脚下必须保持实心，否则落点会直接掉进洞里。
local CLEAR_RING = 2
local function ClearAround(def, dim, baseCol, baseRow)
    local grid = Grid.Grid
    local cols = math.floor(tonumber(grid.columns) or 0)
    local rows = math.floor(tonumber(grid.rows) or 0)
    if cols < 1 or rows < 1 then return end
    local up = Blueprint.UpSign()
    local bottomRow = baseRow + def.height - 1
    local c0 = baseCol - CLEAR_RING
    local c1 = baseCol + def.width - 1 + CLEAR_RING
    local r0 = baseRow - CLEAR_RING
    local r1 = bottomRow + CLEAR_RING
    if up > 0 then
        if r0 < baseRow then r0 = baseRow end
    else
        if r1 > bottomRow then r1 = bottomRow end
    end
    if c0 < 0 then c0 = 0 end
    if c1 >= cols then c1 = cols - 1 end
    if r0 < 0 then r0 = 0 end
    if r1 >= rows then r1 = rows - 1 end
-- 固定行列顺序：各端删除顺序一致，编辑记录也一致
-- ★ 蓝图记录盖着的格子一律不挖（RecordCovering，见 04_active.lua）：
--   本门的图案矩形由 Stamp(clear=true) 清掉并写回最终状态（只记最终态，
--   见 03_match.lua 的注释）；别的门的格子更不能碰 —— 扩圈只有 2 格，
--   两扇门离得近时必然撞进邻居门的框，挖了就是把邻居门拆坏，邻居记录
--   随后被 ValidateAll 判坏拆除（log: deactivate (validate)），玩家看到
--   的是"另一扇门莫名消失 / 变成实心孤儿"。
    local row, col
    for row = r0, r1 do
        for col = c0, c1 do
            if Blueprint.RecordCovering(dim, col, row) ~= nil then
-- 图案矩形 / 其他门户的格子：跳过
            else
                local name = Blueprint.BlockNameAt(col, row)
                if name ~= "" and name ~= "bedrock" then
                    Blocks.Remove(col, row, true, "blueprint")
                    Blueprint.RecordEdit(dim, col, row, "")
                end
            end
        end
    end
end
-- 在目标维度生成一座现成的配对门；返回记录
function Blueprint.CreatePartner(def, targetDim, centerCol)
    local _, _, missing = Blueprint.Resolve(def)
    if missing then return nil, "unregistered" end
    local grid = Grid.Grid
    local cols = math.floor(tonumber(grid.columns) or 0)
    local rows = math.floor(tonumber(grid.rows) or 0)
    local width, height = def.width, def.height
    local baseCol = math.floor(tonumber(centerCol) or 0) - math.floor(width / 2)
    if baseCol < 0 then baseCol = 0 end
    if baseCol + width > cols then baseCol = cols - width end
    if baseCol < 0 then return nil, "no_space" end
    local cell = tonumber(grid.cellSize) or 0
    local wx = grid.originX + (baseCol + width * 0.5) * cell
    local surfaceRow = Blueprint.SurfaceRow(targetDim, wx)
    if surfaceRow == nil then return nil, "no_surface" end
-- 让靠地面那一行 frame 落在 surfaceRow：纵轴方向不同时锚点要放在另一端
    local baseRow
    if Blueprint.UpSign() > 0 then
        baseRow = surfaceRow
    else
        baseRow = surfaceRow - (height - 1)
    end
-- 优先保持同一地表行；被基岩卡住时先往天空侧挪（不会把门埋进地下），再往反方向
    local up = Blueprint.UpSign()
    local offsets = { 0 }
    local k
    for k = 1, 8 do
        offsets[#offsets + 1] = up * k
        offsets[#offsets + 1] = -up * k
    end
    local chosen = nil
    local i
    for i = 1, #offsets do
        local candidate = baseRow + offsets[i]
        if candidate >= 0 and candidate + height <= rows
            and not Blueprint.AnchorHasBedrock(def, baseCol, candidate) then
            chosen = candidate
            break
        end
    end
    if chosen == nil then return nil, "blocked" end
    local prevApplying = Blueprint.applying
    Blueprint.applying = true
    ClearAround(def, targetDim, baseCol, chosen)
    local ok, placed = Blueprint.Stamp(def, targetDim, baseCol, chosen, true)
    if not ok then
        Blueprint.applying = prevApplying
        return nil, tostring(placed)
    end
    local root = (type(data) == "table") and data.mcfPortalActive or nil
    if type(root) ~= "table" then
        root = { rev = 0, records = {} }
        data.mcfPortalActive = root
    end
    local recKey = Blueprint.RecordKey(targetDim, def.key, baseCol, chosen)
    root.records[recKey] = {
        key = def.key, dim = targetDim, col = baseCol, row = chosen,
    }
    root.rev = (tonumber(root.rev) or 0) + 1
-- ★ 本端亲手建的配对门立即视为已验证（方块刚由 Stamp 落齐）：
-- 宽限窗口只留给"纯 data 同步到达、没参与本地创建"的记录，
-- 否则落地头几秒内挖门会被宽限容忍掉（挖掘不拆蓝图）。
    Blueprint.verified[recKey] = true
    Blueprint.seenAt[recKey] = nil
    Blueprint.applying = prevApplying
    Blueprint.EnsureCache()
    Log(string.format("create partner key=%s dim=%d col=%d row=%d placed=%s",
        def.key, targetDim, baseCol, chosen, tostring(placed)))
-- 配对门成形对账广播：PortalUse / PortalFinish 在各端独立跑，任何一端
-- （维度初始化 busy 被拒、事件窗口）漏掉生成就永久缺这条记录，
-- 之后它对这扇门的 PortalUse 全部 no_rec 拒绝。按同一参数补建是幂等的。
    Blueprint.Broadcast("form|" .. recKey .. "|" .. def.key
        .. "|" .. tostring(targetDim) .. "|" .. tostring(baseCol)
        .. "|" .. tostring(chosen))
-- 扩圈清空 + 整门落块都是直接写方块：同样立即刷新显示（见 04_active 的
-- FlushBlockRender 注释）
    if type(Blueprint.FlushRender) == "function" then
        MCF_Invoke(Blueprint.FlushRender)
    end
    return root.records[recKey], nil, recKey
end
-- 找/建目标维度的配对门
function Blueprint.EnsurePartner(sourceRec)
    local def = Blueprint.Def(sourceRec.key)
    if def == nil then return nil, "no_def" end
    local target = Blueprint.LinkTarget(sourceRec.dim, def)
    if target == nil then return nil, "no_target" end
    if target ~= 0 and (type(Dim) ~= "table" or Dim.Gen == nil
        or type(Dim.Gen.Done) ~= "function" or not Dim.Gen.Done(target)) then
        return nil, "dim_pending"
    end
    local root = Blueprint.ActiveRoot(false)
    if root == nil or type(root.records) ~= "table" then return nil, "no_data" end
    local records = root.records
    local keys = Blueprint.RecordList(records)
    local sourceKey = Blueprint.RecordKey(sourceRec.dim, sourceRec.key,
        sourceRec.col, sourceRec.row)
    local i
-- 1) 已有绑定：找同 pair 且位于目标维度的记录
    if sourceRec.pair ~= nil then
        for i = 1, #keys do
            local rec = records[keys[i]]
            if type(rec) == "table" and rec ~= sourceRec
                and rec.pair == sourceRec.pair
                and math.floor(tonumber(rec.dim) or 0) == target
                and Blueprint.Validate(rec) then
                return rec, nil, keys[i]
            end
        end
    end
-- 2) 没有绑定（对面门被拆掉过）：按来源门的列重新生成一座，不再去认领
--    其它未配对的门——绑定必须是一对一，认领会让回程跑到别人的门上。
    local preferred = sourceRec.col + math.floor(def.width / 2)
    local rec, err, recKey = Blueprint.CreatePartner(def, target, preferred)
    if rec == nil then return nil, err end
    local pair = sourceRec.pair or sourceKey
    sourceRec.pair = pair
    rec.pair = pair
    root.rev = (tonumber(root.rev) or 0) + 1
    Blueprint.EnsureCache()
    return rec, nil, recKey
end
-- 共享落地：写落点 + 记录已用序号 + 切维度
-- 传送请求与"初始化完成后的补做"都走这里，保证两端逻辑只有一份
function Blueprint.ApplyUse(pid, seq, recordKey, target, landing)
    if type(data) ~= "table" then return false, "no_data" end
    if type(landing) ~= "table" then return false, "no_landing" end
    local playerKey = tostring(pid)
    local store = data.mcfPlayers
    local rec = type(store) == "table" and type(store.byId) == "table"
        and store.byId[playerKey] or nil
    if type(rec) ~= "table" then return false, "no_player" end
    local byDim = rec.posByDim
    if type(byDim) ~= "table" then
        byDim = {}
        rec.posByDim = byDim
    end
    byDim[tostring(target)] = { x = landing.x, y = landing.y }
    local useSeq = data.mcfPortalUseSeq
    if type(useSeq) ~= "table" then
        useSeq = {}
        data.mcfPortalUseSeq = useSeq
    end
    useSeq[playerKey] = seq
    if type(Dim) ~= "table" or Dim.Switch == nil then return false, "no_switch" end
    local applied = Dim.Switch.Apply(pid, seq, target)
    if applied ~= true then return false, "switch_failed" end
    Log(string.format("portal use pid=%d %s -> dim=%d landing=%d,%d",
        math.floor(tonumber(pid) or 0), tostring(recordKey), target,
        math.floor(tonumber(landing.col) or 0), math.floor(tonumber(landing.row) or 0)))
-- 传送落地音效：这条路径全端同帧结算，各端各自在落点播一声
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.PortalTravel) == "function" then
        MCF_Invoke(Grid.Sound.PortalTravel, landing.x, landing.y)
    end
    return true, target
end
-- 共享传送事件的处理体：所有端同帧执行，写方块 / 数据的结果必须一致
function Blueprint.PortalUse(pid, seq, recordKey)
    local function Reject(reason)
        Log(string.format("portal use reject: %s pid=%s seq=%s key=%s",
            tostring(reason), tostring(pid), tostring(seq), tostring(recordKey)))
        return false, reason
    end
    if type(data) ~= "table" then return Reject("no_data") end
    local root = data.mcfPortalActive
    if type(root) ~= "table" or type(root.records) ~= "table" then
        return Reject("no_ports")
    end
    local source = root.records[recordKey]
    if type(source) ~= "table" then return Reject("no_rec") end
    local def = Blueprint.Def(source.key)
    if def == nil then return Reject("no_def") end
    local target = Blueprint.LinkTarget(source.dim, def)
    if target == nil then return Reject("no_target") end
    local useSeq = data.mcfPortalUseSeq
    if type(useSeq) ~= "table" then
        useSeq = {}
        data.mcfPortalUseSeq = useSeq
    end
    local playerKey = tostring(pid)
    local previous = tonumber(useSeq[playerKey])
    if previous ~= nil and seq <= previous then return Reject("stale") end
-- 其他维度被禁用：不建门也不传送
    if Dim ~= nil and Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(target) then
        return Reject("dim_disabled")
    end
-- 目标维度还没地形：转成异步初始化，完成后由 Dim.Init 补做本次传送
    if target ~= 0 and (type(Dim) ~= "table" or Dim.Gen == nil
        or type(Dim.Gen.Done) ~= "function" or not Dim.Gen.Done(target)) then
        if Dim.Init ~= nil and type(Dim.Init.Portal) == "function" then
            local okInit, errInit = Dim.Init.Portal(pid, seq, target, recordKey)
            if okInit == true then return false, "initializing" end
            return Reject(tostring(errInit))
        end
        return Reject("dim_pending")
    end
-- 配门/生成门会写方块：套上共同上下文与盲视，和玩家改方块走同一套记录
    local prevBlind = Blocks.SetPredictBlind(true)
    local prevShared = false
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        prevShared = Grid.Actions.shared
        Grid.Actions.shared = true
    end
    local previousDim = Blocks.SetViewDim(target)
    local ok, partner, err = pcall(function()
        return Blueprint.EnsurePartner(source)
    end)
    Blocks.SetViewDim(previousDim)
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        Grid.Actions.shared = prevShared
    end
    Blocks.SetPredictBlind(prevBlind)
    if not ok or type(partner) ~= "table" then
        Blueprint.applying = false
        Log("portal use failed: " .. tostring(partner or err))
        return false, tostring(partner or err)
    end
    local landing = Blueprint.LandingFor(partner, def)
    if landing == nil then return Reject("no_landing") end
    local okUse, errUse = Blueprint.ApplyUse(pid, seq, recordKey, target, landing)
    if okUse ~= true then return Reject(tostring(errUse)) end
    return true, target
end
-- 初始化完成后的补做：物理帧内由 Dim.Init 调用，所有端同帧执行
function Blueprint.PortalFinish(target, pending)
    if type(data) ~= "table" then return false end
    if type(pending) ~= "table" then return false end
    local pid = math.floor(tonumber(pending.pid) or 0)
    local seq = math.floor(tonumber(pending.seq) or 0)
    local recordKey = pending.recordKey
    local dim = math.floor(tonumber(target) or tonumber(pending.dim) or 0)
    if pid <= 0 or seq <= 0 or type(recordKey) ~= "string" or dim <= 0 then
        return false
    end
-- 规则在初始化期间变过（切到饥饿 / 起床战争）：不传送
    if Dim ~= nil and Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(dim) then
        Log("portal finish reject: dim_disabled dim=" .. tostring(dim))
        return false
    end
    if type(Dim) ~= "table" or Dim.Gen == nil or type(Dim.Gen.Done) ~= "function"
        or not Dim.Gen.Done(dim) then
        Log("portal finish reject: dim_pending dim=" .. tostring(dim))
        return false
    end
    local root = data.mcfPortalActive
    if type(root) ~= "table" or type(root.records) ~= "table" then return false end
    local source = root.records[recordKey]
    if type(source) ~= "table" then return false end
    local def = Blueprint.Def(source.key)
    if def == nil then return false end
-- 配对门会写方块：套上共同上下文与盲视，和玩家改方块走同一套记录
    local prevBlind = Blocks.SetPredictBlind(true)
    local prevShared = false
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        prevShared = Grid.Actions.shared
        Grid.Actions.shared = true
    end
    local previousDim = Blocks.SetViewDim(dim)
    local ok, partner = pcall(function()
        return Blueprint.EnsurePartner(source)
    end)
    Blocks.SetViewDim(previousDim)
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        Grid.Actions.shared = prevShared
    end
    Blocks.SetPredictBlind(prevBlind)
    if not ok or type(partner) ~= "table" then
        Blueprint.applying = false
        Log("portal finish failed: " .. tostring(partner))
        return false
    end
    local landing = Blueprint.LandingFor(partner, def)
    if landing == nil then return false end
    local okUse = Blueprint.ApplyUse(pid, seq, recordKey, dim, landing)
    if okUse ~= true then
        Log("portal finish apply failed: " .. tostring(recordKey))
        return false
    end
    return true
end