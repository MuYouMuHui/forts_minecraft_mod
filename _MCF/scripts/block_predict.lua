-- block_predict.lua —— 方块放置本地预测登记表
-- 玩家右键放置后，共同广播确认要 1-2 秒；为了"按下秒显"，放置端先把方块写进
-- 叠加表 Blocks.Predicted（见 blocks/map.lua），渲染 / 碰撞 / 放置预检立刻可见。
-- 这里负责登记每一条预测：共同事件回来时做调和 ——
-- 确认（共同落格成功）-> 只清叠加，控件不动（权威方块已生成真控件）；
-- 拒绝（目标格被占 / 校验失败）或超时 -> 清叠加并当场拆控件，视觉回滚。
-- 登记表与叠加表都只在本机内存里，绝不写 data，不影响各端确定性。
-- 背包不在预测范围内：扣物仍只发生在共同事件里，本机只按槽位记"在途扣减数"，
-- 供放置预检拦住延迟窗口内的超量放置（见 actions_sync.lua 的放置闸门）。
Grid.Predictions = {}
local Predictions = Grid.Predictions  -- 模块引用
local list = {}   -- 未确认预测记录数组（按创建顺序，超时清理用）
local bySeq = {}  -- "pid:sequence" -> 记录（共同事件调和用）
local holds = {}  -- 快捷栏槽位 -> 在途扣减数
-- 超时回滚日志的模块级计数器：首条必打，之后每 20 条打一条
local sweepRollbackCount = 0
-- 当前物理帧号（预测过期计时用）
local function Frame()
    return math.floor(tonumber(Grid.Utils and Grid.Utils.frame) or 0)
end
-- 释放一条预测占用的槽位在途扣减
local function Release(entry)
    local slot = tonumber(entry.slot)  -- 预测记录的槽位
    if slot == nil then return end
    local left = (holds[slot] or 0) - 1  -- 剩余在途数
    if left > 0 then holds[slot] = left else holds[slot] = nil end
end
-- 清掉一条预测的叠加表占用（只清自己写的那个类型，别格的预测不受影响）
-- ★ 必须按该预测**登记时的维度**取表：Blocks.Predicted 是按维度分开的，
--   清错维度会留下一个永远擦不掉的幽灵预测（画面留着、碰撞没有）。
local function ClearOverlay(cells, dim)
    if type(cells) ~= "table" then return end
    local tbl = Blocks.PredictTable(dim)
    for index = 1, #cells do
        local cell = cells[index]  -- 单个预测格子
        local idx = Blocks.IndexSafe(cell.col, cell.row)  -- 当前布局下的格子索引
        if idx ~= nil and tbl[idx] == cell.id then
            tbl[idx] = nil
        end
    end
end
-- 登记一条放置预测：把方块写进叠加表并记下槽位在途扣减。
-- col/row：目标格；name：方块物品名；state：mcf_player_input_state 的本机状态；
-- sequence：Actions.Request 生成的请求序号（共同事件回来时按它调和）。
-- 床是双格（床头在朝向那侧、床尾压目标格），按本机朝向一次登记两格。
function Predictions.Create(col, row, name, state, sequence)
    if type(col) ~= "number" or type(row) ~= "number" then return false end
    if type(name) ~= "string" or name == "" then return false end
    if type(state) ~= "table" or type(sequence) ~= "number" then return false end
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return false end
    local cells  -- 预测要占的格子列表（普通方块一格，床两格）
    if type(Blocks.Bed) == "table" and Blocks.Bed.IsBedItem(name) then
        local color = Blocks.Bed.ColorOfItem(name)  -- 床颜色（决定方块名）
        local dir = Blocks.Bed.LocalFacing(col, row)  -- 本机放置朝向
        local headCol, headRow, footCol, footRow = Blocks.Bed.Cells(col, row, dir)
        local headName = color and Blocks.Bed.HeadName(color, dir) or nil
        local footName = color and Blocks.Bed.FootName(color, dir) or nil
        local headId = headName and Blocks.IdOf(headName) or 0
        local footId = footName and Blocks.IdOf(footName) or 0
        if headId == 0 or footId == 0 then return false end
        cells = {
            { col = footCol, row = footRow, id = footId },
            { col = headCol, row = headRow, id = headId },
        }
    else
        local id = Blocks.IdOf(name)  -- 普通方块的类型 id
        if id == 0 then return false end
        cells = { { col = col, row = row, id = id } }
    end
-- 先检查全部格子都还没被别的预测占用，再统一写入，避免半张床残影
-- ★ 只查当前视图维度的表：索引不含维度，跨维度查会误判"被占用"而拒绝登记
    local preDim = Blocks.viewDim or 0
    local preTbl = Blocks.PredictTable(preDim)
    for index = 1, #cells do
        local cell = cells[index]  -- 待检查的预测格子
        local idx = Blocks.IndexSafe(cell.col, cell.row)
        if idx == nil or preTbl[idx] ~= nil then return false end
    end
-- ★ 写进**登记时所在维度**的预测表（不是全局表）：索引不含维度，
--   混用会让下界放的方块落到主世界的同一索引上，表现为"贴图有、碰撞没有"。
    local predictDim = Blocks.viewDim or 0
    local ptbl = Blocks.PredictTable(predictDim)
    for index = 1, #cells do
        local cell = cells[index]  -- 待写入的预测格子
        ptbl[Blocks.Index(cell.col, cell.row)] = cell.id
-- 同步进放置日志：_MCF_world 模块接管渲染后靠日志增量同步镜像，
-- 不记的话预测方块只在框架渲染里可见，镜像渲染那边要等确认才出现。
        Blocks.LogPredictPlaced(cell.col, cell.row, cell.id, nil)
    end
    local entry = {
        sequence = sequence,
        pid = state.pid,
        slot = tonumber(state.slot),
        item = name,
        cells = cells,
        dim = predictDim,  -- 登记时所在维度：Commit/Rollback 必须回到同一张表
        expires = Frame() + 250,  -- 与请求节流同款上限：事件丢失也能自动回滚
    }
    list[#list + 1] = entry
    bySeq[tostring(entry.pid) .. ":" .. tostring(sequence)] = entry
    local slot = tonumber(entry.slot)  -- 记录在途扣减的槽位
    if slot ~= nil then holds[slot] = (holds[slot] or 0) + 1 end
    return true
end
-- 按（操作者编号 + 请求序号）取出一条未确认预测并从登记表摘除。
-- 只在共同事件调和时调用；摘除后由调用方决定 Commit 还是 Rollback。
-- 没有对应预测（重复事件 / 别人的请求）返回 nil，天然幂等。
function Predictions.Take(sequence, pid)
    if type(sequence) ~= "number" or type(pid) ~= "number" then return nil end
    local key = tostring(pid) .. ":" .. tostring(sequence)  -- 登记键
    local entry = bySeq[key]  -- 待调和的预测记录
    if entry == nil then return nil end
    bySeq[key] = nil
    for index = 1, #list do
        if list[index] == entry then
            table.remove(list, index)
            break
        end
    end
    return entry
end
-- 确认调和：共同事件已在本机权威落格成功，只需撤掉叠加遮罩。
-- 不拆控件：权威落格生成的控件与预测控件同名同图，拆了反而闪一下。
function Predictions.Commit(entry)
    if type(entry) ~= "table" then return false end
    ClearOverlay(entry.cells, entry.dim)
    Release(entry)
    return true
end
-- 回滚调和：共同校验拒绝了这次放置（常见：目标格被别人抢先占了）。
-- 清叠加 + 当场拆控件（渲染补建有镜头停稳押后，不手动拆会残留到镜头停稳）。
-- 日志同步：记删除让镜像（_MCF_world）也拆掉预测方块；若这一格在预测期间
-- 被别的共同事件放上了真方块（抢格失败的典型局面），再把真方块补记一次放置，
-- 否则镜像会永远缺这一块（它的增量序号不会回头重取）。
function Predictions.Rollback(entry)
    if type(entry) ~= "table" then return false end
    ClearOverlay(entry.cells, entry.dim)
    local cells = entry.cells or {}  -- 需要回滚的格子
    for index = 1, #cells do
        local cell = cells[index]  -- 待回滚的预测格子
        if Blocks.Render ~= nil and type(Blocks.Render.OnBlockRemoved) == "function" then
            MCF_Invoke(Blocks.Render.OnBlockRemoved, cell.col, cell.row)
        end
        Blocks.LogPredictRemoved(cell.col, cell.row)
        local idx = Blocks.IndexSafe(cell.col, cell.row)  -- 回滚后这一格的权威内容
        if idx ~= nil then
            local realType = Blocks.type[idx]  -- 被预测遮住的真实方块（抢格赢家）
            if realType ~= nil then
                Blocks.LogPredictPlaced(cell.col, cell.row, realType, Blocks.layer[idx])
            end
        end
    end
    Release(entry)
    return true
end
-- 超时回滚日志：预测 250 帧仍未等到共同事件是隐性失效（画面闪一下方块就没了），
-- 打一条带格子 / 存活帧数 / 请求号的日志，日志限流在调用方计数。
local function LogSweepRollback(entry, now)
    local cells = entry.cells
    local head = (type(cells) == "table") and cells[1] or nil
    local expires = tonumber(entry.expires) or 0
    if type(Util) ~= "table" or type(Util.LogBoth) ~= "function" then return end
    MCF_Invoke(Util.LogBoth, "[MCF.Predict] sweep rollback col=" .. tostring(head and head.col)
        .. " row=" .. tostring(head and head.row)
        .. " age=" .. tostring(now - (expires - 250))
        .. " pid=" .. tostring(entry.pid)
        .. " seq=" .. tostring(entry.sequence))
end
-- 权威表里是否已经真的落了这条预测的方块。
-- 超时判定前的兜底：只要权威表里每格都已是预测的方块类型，说明共同事件其实成功
-- 落格了（只是调和没取到登记，比如协议解析漂移 / 事件重复），此时绝不能拆控件，
-- 否则会把已经在世界里的真方块从画面上抹掉。
local function AuthoritativePlaced(entry)
    if type(Blocks.type) ~= "table" then return false end
    local cells = entry.cells
    if type(cells) ~= "table" or #cells == 0 then return false end
    for index = 1, #cells do
        local cell = cells[index]  -- 待核对的预测格子
        local idx = Blocks.IndexSafe(cell.col, cell.row)
        if idx == nil or Blocks.type[idx] ~= cell.id then return false end
    end
    return true
end
-- 每物理帧超时清理：事件丢失（理论上不该发生）时预测不能永远糊在画面上。
-- 过期即按回滚处理；若事件之后才到，共同落格仍会正常生效（叠加已清，不冲突）。
function Predictions.Sweep(frame)
    local now = math.floor(tonumber(frame) or 0)  -- 当前物理帧
    for index = #list, 1, -1 do
        local entry = list[index]  -- 待检查的预测记录
        if now >= (tonumber(entry.expires) or 0) then
            table.remove(list, index)
            bySeq[tostring(entry.pid) .. ":" .. tostring(entry.sequence)] = nil
-- 权威表已落格 = 其实成功了：按确认处理（只清叠加 + 释放在途扣减），不拆控件
            if AuthoritativePlaced(entry) then
                Predictions.Commit(entry)
            else
            sweepRollbackCount = sweepRollbackCount + 1
            if sweepRollbackCount % 20 == 1 then
                LogSweepRollback(entry, now)
            end
            Predictions.Rollback(entry)
            end
        end
    end
end
-- 某个快捷栏槽位当前的在途扣减数（放置闸门用：真实数量必须大于它才能再放）
function Predictions.HoldCount(slot)
    return holds[tonumber(slot)] or 0
end
-- 全部作废：换局 / 回放定位 / 中途重同步时调用。
-- 叠加表直接清空（权威世界会整体重建），登记与在途扣减一并归零。
function Predictions.Reset()
    list = {}
    bySeq = {}
    holds = {}
    Blocks.ClearPredicted()
    return true
end
