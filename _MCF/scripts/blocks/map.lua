-- blocks/map.lua —— 方块数据存储
local Util = Grid.Utils
local GridGrid = Grid.Grid
-- 每维度一份独立的方块表：dim -> { type, layer, id, count, nextId, typeCount, revision }
-- 索引公式与网格布局完全一致（col * stride + row + 1），不含维度偏移，
-- 因此下面所有读取函数都不用知道维度存在。
Blocks.Dims = {}
-- 当前视图维度：读函数默认读它，写函数默认写它
Blocks.viewDim = 0
-- 方块类型数组：idx -> 类型 id（SetViewDim 时重绑到 Blocks.Dims[viewDim].type）
Blocks.type = {}
-- 岩层数组：idx -> "stone" / "deepslate"
Blocks.layer = {}
-- 方块 id 数组：idx -> 全局自增 id（放进来时才分配）
Blocks.id = {}
-- 当前维度的方块表版本号（该维度增删/清空时 +1）
Blocks.dimRevision = 0
-- 建一张空的维度表；维度 0 常驻
local function NewDimTable()
    return { type = {}, layer = {}, id = {}, count = 0, nextId = 1, typeCount = {}, revision = 0 }
end
-- 取某维度的表，没有就建；维度 0 保证存在
function Blocks.EnsureDim(dim)
    local value = tonumber(dim)
    if value == nil or value ~= value then value = 0 end
    value = math.floor(value)
    if value < 0 then value = 0 end
    local entry = Blocks.Dims[value]
    if entry == nil then
        entry = NewDimTable()
        Blocks.Dims[value] = entry
        if value == Blocks.viewDim then
            Blocks.type, Blocks.layer, Blocks.id = entry.type, entry.layer, entry.id
            Blocks.count, Blocks.nextId, Blocks.typeCount = entry.count, entry.nextId, entry.typeCount
            Blocks.dimRevision = entry.revision
        end
    end
    return entry
end
-- 切换视图维度：返回旧维度供恢复（与 SetPredictBlind 同一套保存-恢复用法）
function Blocks.SetViewDim(dim)
    local previous = Blocks.viewDim
    local value = tonumber(dim)
    if value == nil or value ~= value then value = 0 end
    value = math.floor(value)
    if value < 0 then value = 0 end
    local entry = Blocks.EnsureDim(value)
    Blocks.viewDim = value
    Blocks.type, Blocks.layer, Blocks.id = entry.type, entry.layer, entry.id
    Blocks.count, Blocks.nextId, Blocks.typeCount = entry.count, entry.nextId, entry.typeCount
    Blocks.dimRevision = entry.revision
    return previous
end
-- 在指定维度的视图下执行一段代码，结束后必然恢复原视图
function Blocks.WithViewDim(dim, fn, ...)
    if type(fn) ~= "function" then return nil end
    local previous = Blocks.SetViewDim(dim)
    local results = { n = 0 }
    local function Run(...)
        local n = select("#", ...)
        results.n = n
        local i
        for i = 1, n do results[i] = select(i, ...) end
    end
    local ok, err = pcall(function(...) Run(fn(...)) end, ...)
    Blocks.SetViewDim(previous)
    if not ok then error(err, 0) end
    return unpack(results, 1, results.n)
end
-- 视图表的字段写回维度槽（count / nextId / typeCount 是标量，必须回写）
local function FlushViewToDim()
    local entry = Blocks.Dims[Blocks.viewDim]
    if entry == nil then return end
    entry.count = Blocks.count
    entry.nextId = Blocks.nextId
    entry.typeCount = Blocks.typeCount
    entry.revision = Blocks.dimRevision
end
Blocks.FlushViewToDim = FlushViewToDim
-- 写方块时的双版本号：当前维度 +1，全局 +1（全局给跨维度都认的缓存用）
local function BumpRevision()
    Blocks.revision = (Blocks.revision or 0) + 1
    local entry = Blocks.Dims[Blocks.viewDim]
    if entry ~= nil then
        entry.revision = (entry.revision or 0) + 1
        Blocks.dimRevision = entry.revision
    end
    FlushViewToDim()
end
Blocks.BumpRevision = BumpRevision
-- 改动记录的键：维度必须进键，否则重放会把改动塞进错误的维度
function Blocks.EditKey(dim, col, row)
    local d = tonumber(dim) or 0
    return tostring(math.floor(d)) .. ":" .. tostring(col) .. ":" .. tostring(row)
end
-- 建立维度 0 并切过去（文件加载时执行一次）
Blocks.EnsureDim(0)
Blocks.SetViewDim(0)
-- 放置预测叠加表：**按维度分开**，dim -> { idx -> 方块类型 id }（仅本机，绝不进 data）。
-- 玩家右键放置后，广播确认要 1-2 秒；为了"按下秒显"，本机先把方块写进这张表，
-- 渲染 / 碰撞 / 放置预检读 Blocks.At 时优先看到它。权威数组一个字节都不动，
-- 共同事件落格时叠加表清掉即可，天然保持各端确定性。
--
-- ★★ 必须按维度分表：Blocks.Index(col,row) 只按 (col,row) 算，**不含维度**，
--    而每个维度的 stride / columns 是各自独立的。旧版只有一张全局表，
--    在下界放方块时 "col*stride+row+1" 算出的是下界布局下的索引，
--    但 Blocks.At 在下界视图里读的却是同一个整数 —— 一旦两维度 stride 不同，
--    这个索引指向的就是**另一格**（甚至越界成 nil）。实机表现正是：
--    方块贴图出现了（渲染按预测画了一格），但没有碰撞、过一会儿消失
--    （碰撞走 SolidHeight→Blocks.At 读到的是空格；250 帧后 Sweep 判定
--    权威表没落格 -> 回滚拆控件）。
Blocks.Predicted = {}          -- dim -> { [idx] = typeId }
Blocks.PredictedFor = {}       -- dim -> 该维度表的缓存引用（切换视图维度时同步）
-- 蓝图隐藏碰撞的格子：dim -> { [idx] = true }（本机表现，不进 data；
-- 权威状态由蓝图系统按 data 重建）。SolidHeight 命中这里时返回 0。
Blocks.NoCollide = {}
-- 取某维度的预测表（没有就建）。传 nil / 非法值按当前视图维度处理。
function Blocks.PredictTable(dim)
    local value = tonumber(dim)
    if value == nil or value ~= value then value = Blocks.viewDim end
    value = math.floor(value)
    if value < 0 then value = 0 end
    local tbl = Blocks.Predicted[value]
    if tbl == nil then
        tbl = {}
        Blocks.Predicted[value] = tbl
    end
    return tbl
end
-- 当前视图维度的预测表（渲染 / 碰撞 / 预检的热路径用它，避免每次建表）
function Blocks.PredictCurrent()
    return Blocks.PredictTable(Blocks.viewDim)
end
-- 清空全部维度的预测（换局 / 重同步 / 布局重建时调用）
function Blocks.ClearPredicted()
    Blocks.Predicted = {}
    Blocks.PredictedFor = {}
end
-- 预测盲视开关：true 期间 Blocks.At 不看叠加表（返回权威值）。
-- 所有"共同验证 / 共同落格 / 回放重同步"的代码段都要先开着再干活，
-- 保证本机在处理共同事件时和其他端看到同一份世界。
Blocks.predictBlind = false
-- 进入 / 退出盲视上下文：返回旧值供恢复（仿 Actions.shared 的保存-恢复用法）
function Blocks.SetPredictBlind(state)
    local previous = Blocks.predictBlind  -- 调用前的盲视状态
    if state ~= nil then Blocks.predictBlind = state and true or false end
    return previous
end
-- 删除日志（给模块模组 _mcf_blocks 做增量同步用）
-- 模块自己存了一份方块数据，框架这边挖掉的格子要能立刻告诉它，
-- 否则"挖掉方块后画面不更新"的老毛病会在模块那边重演。
-- 这里只记最近的删除，模块每几帧来取一次并回传已消费到的 seq。
Blocks.removedLog = {}
Blocks.removedSeq = 0
-- 记一条删除；最多留 4096 条，超出就丢掉最老的一半。
-- 一次丢一半而不是每条都 table.remove(log,1)：后者在满 4096 条之后
-- 每挖一块都要搬 4096 个槽位，连续挖掘会明显卡顿。
local function LogRemoved(col, row)
    Blocks.removedSeq = Blocks.removedSeq + 1
    local log = Blocks.removedLog
    log[#log + 1] = {
        col = col,
        row = row,
        seq = Blocks.removedSeq,
        dim = Blocks.viewDim,
    }
    if #log > 4096 then
        local compact = {}
        for i = 2049, #log do compact[#compact + 1] = log[i] end
        Blocks.removedLog = compact
    end
end
-- 放置日志（给群系模组 -> 方块渲染模块做增量同步用）
Blocks.placedLog = {}
Blocks.placedSeq = 0
Blocks.logPlacements = false
-- 生成 / 还原期的强制日志开关：那两条路径是一次性大批写入，
-- 模块镜像只能靠增量日志跟上，不能因为 logPlacements 关着就静默丢格。
Blocks.placeLogForced = false
-- 增量日志纪元：序号一旦归零，消费者手里的旧游标就全部失效（日志从头计数）。
-- 消费者只能靠 epoch 变化发现这件事，然后回退游标并兜底补拉一次。
Blocks.placedEpoch = 0
Blocks.removedEpoch = 0
-- 清空两条增量日志并把纪元各推进一格；所有"序号归零"的位置都必须走这里，
-- 否则镜像会把新纪元的条目当成旧序号之后的事件而整段跳过。
local function ResetLogSeq()
    Blocks.removedLog = {}
    Blocks.removedSeq = 0
    Blocks.removedEpoch = (Blocks.removedEpoch or 0) + 1
    Blocks.placedLog = {}
    Blocks.placedSeq = 0
    Blocks.placedEpoch = (Blocks.placedEpoch or 0) + 1
end
-- ★ 维度切换专用：清空两条增量日志并推进纪元（不动方块数据本身）。
-- 切维度时渲染模块会把镜像整个清掉按新维度重拉（基准状态来自整批拉取），
-- 旧日志里的增量事件对这个新镜像全是"陈旧回放"：放置日志不做权威状态
-- 过滤，回放会把"曾经放过、后来被拆掉"的格子（传送门填充块、玩家放了
-- 又挖掉的方块）重新画出来 —— 就是没有碰撞、过一会才被镜像自愈拆掉的
-- "幽灵方块"。切维度把日志清空 + 纪元推进后，渲染模块的旧游标按纪元
-- 失效，从 0 重放拿到的是空集，切换之后的新事件从 1 重新计数、照常送达。
function Blocks.ResetIncrementalLogs()
    ResetLogSeq()
end
local function LogPlaced(col, row, blockType, layer)
    if not Blocks.logPlacements and not Blocks.placeLogForced then return end
    Blocks.placedSeq = Blocks.placedSeq + 1
    local log = Blocks.placedLog
    log[#log + 1] = {
        col = col,
        row = row,
        type = blockType,
        layer = layer,
        seq = Blocks.placedSeq,
        dim = Blocks.viewDim,
    }
    if #log > 4096 then
        local compact = {}
        for i = 2049, #log do compact[#compact + 1] = log[i] end
        Blocks.placedLog = compact
    end
end
-- 预测专用日志出口：本地放置预测不走 Blocks.Place（权威表不动），
-- 但 _MCF_world 模块接管渲染后靠 placedLog / removedLog 增量同步镜像，
-- 预测方块也得进日志才能"秒显"在镜像渲染里；回滚时同样要记删除。
-- 这两个出口只是暴露内部日志函数，不改变任何判定。
function Blocks.LogPredictPlaced(col, row, blockType, layer)
    LogPlaced(col, row, blockType, layer)
end
function Blocks.LogPredictRemoved(col, row)
    LogRemoved(col, row)
end
-- 方块数据版本号：任何维度的任何增删/清空/切维度都 +1。
-- _MCF_players 的碰撞缓存、空间遮罩重建、快照节流都只认这一个数，
-- 所以它必须是跨维度的全局计数，不能退化成每维度独立。
Blocks.revision = 0
-- 当前索引用的行数（= GridGrid.rows）；0 表示还没同步过
Blocks.stride = 0
-- 把索引布局同步到当前网格
-- 返回 true = 可用；false = 网格还没就绪
function Blocks.SyncLayout()
    local rows = GridGrid.rows
    if not Util.IsFinite(rows) or rows < 1 then return false end
    rows = math.floor(rows)
    if Blocks.stride == rows then return true end
-- 布局变了：所有维度的旧 idx 全部失效，逐维度换空表（保留维度键）
-- 清空也算数据变化，必须 bump revision：否则碰撞缓存 / 遮罩 / 快照会一直
-- 认为世界还是旧布局的内容。
    local dim, entry
    for dim, entry in pairs(Blocks.Dims) do
        entry.type = {}
        entry.layer = {}
        entry.id = {}
        entry.count = 0
        entry.nextId = 1
        entry.typeCount = {}
        entry.revision = (entry.revision or 0) + 1
    end
    Blocks.ClearPredicted()  -- 旧布局的预测格子索引一并作废（超时清理会兜底登记表）
-- 蓝图 NoCollide 用的是旧索引：布局一变全部失效，由蓝图系统按 data 重建
    Blocks.NoCollide = {}
-- 布局重建：格子编号全变，两条增量日志的旧序号同样失效 → 纪元前进
    Blocks.placedEpoch = (Blocks.placedEpoch or 0) + 1
    Blocks.removedEpoch = (Blocks.removedEpoch or 0) + 1
    Blocks.stride = rows
    BumpRevision()
    Blocks.SetViewDim(Blocks.viewDim)
    return true
end
-- 格子 -> 索引（调用前先 Blocks.SyncLayout 一次，热循环里别每格调）
function Blocks.Index(col, row)
    if type(col) ~= "number" then col = tonumber(col) or col end  -- 数字串按数字算
    if type(row) ~= "number" then row = tonumber(row) or row end
    return col * Blocks.stride + row + 1
end
-- 带范围检查的格子索引：越界返回 nil
function Blocks.IndexSafe(col, row)
    if type(col) ~= "number" then col = tonumber(col) end
    if type(row) ~= "number" then row = tonumber(row) end
    if col == nil or row == nil then return nil end
    local stride = Blocks.stride
    if stride == 0 then return nil end
    if col < 0 or row < 0 then return nil end
    if col >= GridGrid.columns or row >= stride then return nil end
    return col * stride + row + 1
end
-- 索引 -> 格子
function Blocks.CellFromIndex(idx)
    local zero = idx - 1
    local col = math.floor(zero / Blocks.stride)
    return col, zero - col * Blocks.stride
end
-- 兼容旧代码：格子键（现在是数字 idx，字符串键已经废弃）
function Blocks.Key(col, row)
    if Blocks.stride == 0 then Blocks.SyncLayout() end
    return Blocks.IndexSafe(col, row)
end
-- 取一格上的方块类型 id；没有方块返回 0
-- （返回 0 而不是 nil：热循环里少一次 nil 判断，也少一次 record 表分配）
function Blocks.At(col, row)
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return 0 end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return 0 end
-- 放置预测优先：非盲视上下文里，本机刚放还没确认的方块对本地系统可见
-- （渲染 / 碰撞 / 预检都能立刻看到）。盲视开关打开（共同验证、回放、
-- 液体模拟等权威上下文）或处于共同批量写入（Actions.shared）时只看权威表。
    if not Blocks.predictBlind and not (Grid.Actions and Grid.Actions.shared == true) then
-- ★ 只查**当前视图维度**的预测表：索引不含维度，跨维度查会命中另一维度的格子
        local predicted = Blocks.PredictTable(Blocks.viewDim)[idx]
        if predicted ~= nil then return predicted end
    end
    return Blocks.type[idx] or 0
end
-- 一格上的方块名（"cobweb" / "slime_block" …）；没有方块 / 定义缺失返回 nil
-- ★ 和 SolidHeight 的分工：它只看方块类型，不看碰撞体 —— 蜘蛛网这类
--   solid = false 的方块碰撞高度是 0，物理要认出它们只能查名字。
-- block name at a cell (nil when empty); solid=false blocks still resolve here
function Blocks.NameAt(col, row)
    local blockType = Blocks.At(col, row)
    if blockType == 0 then return nil end
    local def = Blocks.byId[blockType]
    if def == nil then return nil end
    local name = def.name
    if type(name) ~= "string" then return nil end
    return name
end
-- 站在这一格上时的水平速度倍率（原版：灵魂沙 0.4、蜂蜜块 0.4 …）。
-- 方块自己声明 speedScale（见 config/blocks.lua 的 Blocks.config.GroundSpeed），
-- 没声明就是 1（完全不影响）。按"脚底那一格"取名字判断。
-- ★ 为什么单独做一个接口：移动速度在 rig/control.lua 里算，
--   那里不该知道"灵魂沙"这种方块名的存在 —— 由方块系统给出倍率即可。
function Blocks.GroundSpeedScaleAt(x, y)
    local table_ = (type(Blocks.config) == "table") and Blocks.config.GroundSpeed or nil
    if type(table_) ~= "table" then return 1 end
    if type(GridGrid) ~= "table" or type(GridGrid.CellFromWorld) ~= "function" then return 1 end
-- Up() 是 +1/-1 的世界 y 方向；脚底 = 往"地心"方向偏半格
    local up = 1
    if type(Control) == "table" and type(Control.Up) == "function" then
        local okUp, v = pcall(Control.Up)
        if okUp and (v == 1 or v == -1) then up = v end
    end
    local col, row = GridGrid.CellFromWorld(x, y - up * 0.5)
    if col == nil or row == nil then return 1 end
    local id = Blocks.At(col, row)
    if id == nil or id == 0 then return 1 end
    local def = Blocks.byId[id]
    if def == nil then return 1 end
    local scale = tonumber(table_[def.name])
    if scale == nil or scale <= 0 then return 1 end
    return scale
end
-- 1 = 整格实心（绝大多数方块）；0.5 = 半格方块（床）
-- 半格方块贴着"重力方向"那一侧的格底，上表面用 Blocks.SolidTopY 换算。
function Blocks.SolidHeight(col, row)
    if not GridGrid.InRange(col, row) then return 0 end
    local blockType = Blocks.At(col, row)
    if blockType == 0 then return 0 end
    local noCollide = Blocks.NoCollide[Blocks.viewDim]
    if noCollide ~= nil then
        local ncIdx = Blocks.IndexSafe(col, row)
        if ncIdx ~= nil and noCollide[ncIdx] == true then return 0 end
    end
    local def = Blocks.byId[blockType]
    if def == nil then return 1 end
    if def.solid == false then return 0 end
    local height = def.solidHeight
    if type(height) ~= "number" or height ~= height then return 1 end
    if height <= 0 then return 0 end
    if height > 1 then return 1 end
    return height
end
-- 碰撞体"朝上"那一面的世界 y
-- row：格子行号；height：碰撞体高度（格，1 = 整格）；up：世界纵轴符号（+1/-1）
-- 整格时和旧公式一致（up > 0 取行上边、否则取下边），半格再往回缩 (1 - height) 格。
function Blocks.SolidTopY(row, height, up)
    local cellSize = GridGrid.cellSize
    local originY = GridGrid.originY
    if type(cellSize) ~= "number" or type(originY) ~= "number" then return nil end
    local sign = (up == -1) and -1 or 1
    local h = height
    if type(h) ~= "number" or h ~= h then h = 1 end
    if h <= 0 then h = 0 elseif h > 1 then h = 1 end
    local top = (sign > 0)
        and (originY + (row + 1) * cellSize)
        or (originY + row * cellSize)
    return top - sign * (1 - h) * cellSize
end
-- 这一格是否参与碰撞：树苗等 solid=false 的方块不算实心
-- 床这类半格方块仍然算实心（挖掘视线 / 液体 / 放置占用沿用同一判定），
-- 只是碰撞体矮了半格，具体高度由 Blocks.SolidHeight 给出。
function Blocks.IsSolid(col, row)
    return Blocks.SolidHeight(col, row) > 0
end
-- 兼容旧名字：TypeAt 就是 At
function Blocks.TypeAt(col, row)
    return Blocks.At(col, row)
end
-- 取一格上的岩层（"stone" / "deepslate"），没记返回 nil
function Blocks.LayerAt(col, row)
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return nil end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return nil end
    return Blocks.layer[idx]
end
-- 取一格上的方块 id，没有返回 0
function Blocks.IdAt(col, row)
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return 0 end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return 0 end
    return Blocks.id[idx] or 0
end
-- 物化一份记录表（只有需要 {col,row,type,layer,id} 这种老式记录的低频地方用，
-- 热循环里绝对不要调 —— 每次调用都会新建一张小表）
function Blocks.RecordAt(col, row)
    local t = Blocks.At(col, row)
    if t == 0 then return nil end
    return {
        id = Blocks.IdAt(col, row),
        type = t,
        col = col,
        row = row,
        layer = Blocks.LayerAt(col, row),
    }
end
-- 在格子上放一块；同格已有方块时替换类型并保留原 id
-- 方块写入钩子（事件驱动）：液体模拟不要每帧轮询全图，而是"放置 / 破坏"时被动
-- 收到通知，只重算受影响的部分。四个写入路径（玩家、同步回放、地形生成、外部模组）
-- 都会经过 Place / Remove，所以挂在这里最省事、也不会漏。
-- 钩子内部必须自己保持便宜：地形生成期有几万次写入会打进来。
function Blocks.SetCellWriteHook(fn)
    Blocks.cellWriteHook = fn
end
-- 追加型写钩子：液体模块已占用单槽 SetCellWriteHook，其它系统（蓝图）
-- 只能追加，不能把液体钩子顶掉。同一函数重复添加只保留一份。
Blocks.cellWriteHooks = {}
function Blocks.AddCellWriteHook(fn)
    if type(fn) ~= "function" then return false end
    local list = Blocks.cellWriteHooks
    local i
    for i = 1, #list do
        if list[i] == fn then return true end
    end
    list[#list + 1] = fn
    return true
end
local function NotifyCellWrite(col, row)
    local fn = Blocks.cellWriteHook
    if fn ~= nil then MCF_Invoke(fn, col, row) end
    local list = Blocks.cellWriteHooks
    local i
    for i = 1, #list do
        MCF_Invoke(list[i], col, row)
    end
end
-- 一格被移除后的联动钩子：双格方块（床）靠它把另一半一起拆掉。
-- 挂在数据层而不是玩家操作层：玩家挖掘 / 同步回放 / 外部模组 API 都走同一条规则。
-- 参数：col, row, 被移除的方块类型 id, silent, source
function Blocks.SetCellRemoveHook(fn)
    Blocks.cellRemoveHook = fn
end
local function NotifyCellRemoved(col, row, oldType, silent, source)
    local fn = Blocks.cellRemoveHook
    if fn == nil then return end
    MCF_Invoke(fn, col, row, oldType, silent, source)
end
-- 天空方向：+1 = 行号增大是向上，-1 = 行号减小是向上
local function SkyStepSign()
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return v end
    end
    return -1
end
function Blocks.BelowCell(col, row)
    return col, row - SkyStepSign()
end
function Blocks.HasSolidSupport(col, row)
    if col == nil or row == nil then return false end
    local belowCol, belowRow = Blocks.BelowCell(col, row)
    if not GridGrid.InRange(belowCol, belowRow) then return false end
    local belowDef = Blocks.byId[Blocks.At(belowCol, belowRow)]
    return belowDef ~= nil and belowDef.solid == true
end
-- 支撑破坏：上方那格如果是“需要支撑”的植物，而当前写入的方块名不在它的
-- support 白名单里，就把植物一起移除。菌 / 菌索 / 苗 / 藤都靠这条规则。
-- supportGone = true 用于“支撑格被挖掉”的场合：此时白名单天然包含被挖的方块名，
-- 不能拿它当“还受支撑”的依据，否则菌类会悬空（只按白名单判会直接 return）。
local function RemoveUnsupportedAbove(col, row, supportName, silent, source, heldTool, supportGone, heldEnch)
    if type(supportName) ~= "string" or supportName == "" then return end
    local aboveRow = row + SkyStepSign()
    if not GridGrid.InRange(col, aboveRow) then return end
    local aboveDef = Blocks.byId[Blocks.At(col, aboveRow)]
    if aboveDef == nil or type(aboveDef.support) ~= "table" then return end
-- 悬挂植物（藤）的支撑在上方：下方方块被挖不该把它带走，链式掉落由
-- RemoveHangingBelow 从上往下处理。
    if supportGone == true and aboveDef.hangs == true then return end
    if supportGone ~= true then
        local i
        for i = 1, #aboveDef.support do
            if aboveDef.support[i] == supportName then return end
        end
    end
    Blocks.Remove(col, aboveRow, silent, source, heldTool, heldEnch)
end
-- 悬挂植物（藤）：靠上方支撑，上方方块没了就往下逐节移除。
-- 放在这里而不是并进 support：支撑方向相反（support 管上方、hangs 管下方），
-- 而且藤要求“任何支撑方块被拆都会掉”，不该用白名单判断。
local function RemoveHangingBelow(col, row, silent, source, heldTool, heldEnch)
    local belowRow = row - SkyStepSign()
    if not GridGrid.InRange(col, belowRow) then return end
    local belowDef = Blocks.byId[Blocks.At(col, belowRow)]
    if belowDef ~= nil and belowDef.hangs == true then
        Blocks.Remove(col, belowRow, silent, source, heldTool, heldEnch)
    end
end
-- 依赖下方实心支撑的方块（火把）：下方格被拆除或改成非实心时一并移除。
local function RemoveRestingAbove(col, row, silent, source, heldTool, heldEnch)
    local aboveRow = row + SkyStepSign()
    if not GridGrid.InRange(col, aboveRow) then return end
    local aboveDef = Blocks.byId[Blocks.At(col, aboveRow)]
    if aboveDef ~= nil and aboveDef.restsOnSolid == true then
        Blocks.Remove(col, aboveRow, silent, source, heldTool, heldEnch)
    end
end
-- 方块总数硬上限（0 = 不封顶）：饥饿游戏每局 9000 格。
-- 生成期铺地形 / 自然结构 / 箱子全部走这里，超预算的新格直接拒绝写入，
-- 保证任何生成路径（结构、箱子、矿脉）都突破不了这个数。
Blocks.blockLimit = 0
function Blocks.SetBlockLimit(limit)
    local n = math.floor(tonumber(limit) or 0)
    if n < 0 then n = 0 end
    Blocks.blockLimit = n
    return n
end
function Blocks.BlockLimit()
    return Blocks.blockLimit or 0
end
-- 是否还有预算放新格（已存在的格子改类型不受限）：预算闸门的只读查询入口
function Blocks.HasRoom()
    local limit = Blocks.blockLimit or 0
    if limit <= 0 then return true end
    return (Blocks.count or 0) < limit
end
function Blocks.Place(col, row, blockType, layer)
    if not GridGrid.InRange(col, row) then return false end
    if Blocks.byId[blockType] == nil then return false end
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return false end
    local idx = Blocks.Index(col, row)
    local old = Blocks.type[idx]
-- 预算闸门：新格（old == nil）超过总数上限就拒绝，已存在的格子照常改写
    if old == nil then
        local limit = Blocks.blockLimit or 0
        if not Blocks.syncRepair and limit > 0 and (Blocks.count or 0) >= limit then return false end
    end
-- 运行时覆盖支撑格（玩家放置 / 外部写入）：上方失去支撑的植物一起移除。
-- 地形生成期 logPlacements 为假，几万次铺底不会触发这条。
    if not Blocks.syncRepair and old ~= nil and old ~= blockType and Blocks.logPlacements == true then
        local newDef = Blocks.byId[blockType]
-- 覆盖支撑格属于“改地形”而不是“玩家挖植物”：静默移除，避免同步回放时
-- 每个客户端各自掉一份植物（Place 没有 silent 参数可透传）。
        RemoveUnsupportedAbove(col, row, newDef and newDef.name, true, "place")
        RemoveHangingBelow(col, row, true, "place")
        if newDef == nil or newDef.solid ~= true then
            RemoveRestingAbove(col, row, true, "place", nil, nil)
        end
    end
    if old == nil then
-- 新的一块：占一个槽位、发一个 id、总数 +1
        Blocks.count = Blocks.count + 1
        Blocks.id[idx] = Blocks.nextId
        Blocks.nextId = Blocks.nextId + 1
    elseif old ~= blockType then
-- 同格换类型：把旧的类型计数减掉
        local oldCount = Blocks.typeCount[old] or 0
        if oldCount > 1 then
            Blocks.typeCount[old] = oldCount - 1
        else
            Blocks.typeCount[old] = nil
        end
    else
-- 同格放同一种方块（矿脉重复写、重复铺）：只更新岩层，计数不动，
-- 否则 typeCount 会被同一个方块重复加，HUD 上的分类数字越跑越大
        Blocks.type[idx] = blockType
        if layer ~= nil then Blocks.layer[idx] = layer end
-- 同类型覆盖也会让碰撞缓存失效，版本号照旧 +1；放在写完之后，
-- 让 BumpRevision 里的 FlushViewToDim 回写的是新值而不是旧值。
        BumpRevision()
        return true
    end
    Blocks.type[idx] = blockType
    if layer ~= nil then Blocks.layer[idx] = layer end
    Blocks.typeCount[blockType] = (Blocks.typeCount[blockType] or 0) + 1
-- 群系模组后加的方块（草皮变化、树苗、原木、树叶）记进放置日志，
-- 渲染模块按这个日志补控件；地形生成期日志是关的，不会白记几万条
    LogPlaced(col, row, blockType, layer)
-- 注册器钩子：只在"玩家/AI 真的在动方块"的时期触发（logPlacements 为真），
-- 地形生成期那几万块不会惊动外部模组。
    if not Blocks.syncRepair and Blocks.logPlacements and type(MCFRegistry) == "table"
        and type(MCFRegistry.Emit) == "function" then
        local placedDef = Blocks.byId[blockType]
        local ctx = {
            block = placedDef and placedDef.name or nil,
            blockId = blockType,
            col = col, row = row,
            owner = placedDef and placedDef.name or nil,
        }
        MCF_Invoke(MCFRegistry.Emit, "block.place", ctx)
    end
-- ★ 版本号必须在 count / typeCount 写完之后再提：BumpRevision 会把视图计数
-- 回写维度槽（FlushViewToDim），放在改数据之前会让 TotalOf(dim) 永远滞后一次
-- 操作，镜像对账用 TotalOf 判"幽灵方块"，就会把正常世界误判成多格而整批重建。
    BumpRevision()
    NotifyCellWrite(col, row)
    return true
end
-- 掉落数量：固定值 / 随机区间（项目规则：不允许用哈希函数获取随机数，
-- 随机值必须来自 API 文档内的随机函数）
-- localRoll = true：只在单一端执行的路径（爆炸权威端的 SpawnExplosionDrop），
-- 用引擎**本地**随机 GetRandomIntegerLocal，不碰共享确定性流 —— 结果随
-- SpawnBroadcast 广播同步，其余端不做本次抽取也不会分叉。
-- 缺省（nil/false）：共同路径（玩家挖掘共同事件 / 编辑重放，全端按同一顺序走到），
-- 用引擎**确定性**随机 GetRandomInteger，各端消费同一条共享流 → 同值。
function Blocks.RollDropCount(dropCount, blockName, col, row, localRoll, fortuneLv)
-- 时运：在基础数量上追加 25%/级 的额外数量（四舍五入）。
-- 固定 1 颗的钻石矿在 3 级时约 2 颗；范围掉落按区间放大。
    local function ApplyFortune(n)
        local f = math.floor(tonumber(fortuneLv) or 0)
        if f <= 0 or n <= 0 then return n end
        if f > 3 then f = 3 end
-- 固定掉 1 个的矿石（钻石 / 绿宝石等）在 I 级也必须看到变化：
-- 先按 25%/级 算额外数量，至少 +1。
        local extra = math.floor(n * 0.25 * f + 0.5)
        if extra < 1 then extra = 1 end
        return n + extra
    end
    if type(dropCount) == "number" then
        local n = math.floor(dropCount)
        if n < 0 then return 0 end
        return ApplyFortune(n)
    end
    if type(dropCount) ~= "table" then return 0 end
    local lo = math.floor(tonumber(dropCount[1]) or tonumber(dropCount.min) or 1)
    local hi = math.floor(tonumber(dropCount[2]) or tonumber(dropCount.max) or lo)
    if lo < 0 then lo = 0 end
    if hi < lo then hi = lo end
    if hi == lo then return ApplyFortune(lo) end
    if localRoll == true then
        if type(GetRandomIntegerLocal) ~= "function" then return ApplyFortune(lo) end
        local okL, vL = MCF_Invoke(GetRandomIntegerLocal, lo, hi)
        if okL and type(vL) == "number" and vL == vL then
            return ApplyFortune(math.max(lo, math.min(hi, math.floor(vL))))
        end
        return ApplyFortune(lo)
    end
    -- 共同路径（挖掘共同事件 / 编辑重放，全端按同一顺序走到）：走**共享随机池**
    -- （开局阶段从引擎 GetRandomInteger 系抽满存进 data，游戏中按 data 游标取用）。
    -- ★ world dump 实证：引擎在玩家重进时不恢复共享随机流，重进端直接抽流
    -- 必然分叉并被判 desync；池随 data 恢复，重进端与各端一致。
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        return ApplyFortune(MCFRandPool.TakeInt(lo, hi))
    end
    return ApplyFortune(lo)
end
-- 树叶掉苹果的诊断账（本机，绝不写 data）。
-- 这条链路上任何一环静默返回 false，表现都是"什么都不发生" ——
-- 连着两轮反馈"还是不掉苹果"，靠读代码已经分不清到底是
-- 概率没中 / 类别没认出来 / 桥没接上。所以这里留一份可 grep 的账。
-- ★ 只写 log.txt，不刷控制台；miss 只记前 12 条（10% 命中率下九成判定是未中，
--   全记会刷屏 —— 用户已经抱怨过 VitalsBar 日志太多）。
local LeafDiag = { test = 0, hit = 0, queued = 0, missShown = 0, armed = false }
local LEAF_MISS_LOG_MAX = 12
local function LeafLog(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "[MCF.Leaf] ", text, true)
        return true
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Leaf] " .. text)
        return true
    end
    return false
end
-- 第一次真正走到这里时打一行"装配状态"，专门回答"到底为什么一个都没掉"：
-- 概率多少、方块类别认没认出来、入队通道在不在、当前是不是共同事件上下文。
-- 只打一次，不刷屏。
local function LeafArmReport(col, row, def, chance, bridge)
    if LeafDiag.armed then return end
    LeafDiag.armed = true
    local shared = "nil"
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        shared = tostring(Grid.Actions.shared)
    end
    local known = 0
    if type(Blocks.byId) == "table" then
        for _ in pairs(Blocks.byId) do known = known + 1 end
    end
    LeafLog(string.format(
        "armed chance=%.3f blocks=%d category=%s block=%s cell=%d,%d "
        .. "queue=%s grid=%s shared=%s",
        chance, known, tostring(def and def.category),
        tostring(def and def.name), math.floor(tonumber(col) or 0),
        math.floor(tonumber(row) or 0), tostring(bridge), type(Grid), shared))
end
-- 树叶额外掉苹果：概率骰用引擎**本地**随机（见 QueueLeafApple 内说明）。
-- 只负责入队，生成仍走 ItemsBridge。
-- ★ source 决定 authorityOnly：ItemsBridge 在非房主端会丢掉 authorityOnly 的请求，
--   所以这里必须把来源真正传进来。块同步（block_sync）那条路是"重放别人的编辑"，
--   source 为 nil —— 以前按 (source ~= "player") 算成 authorityOnly = true，
--   非房主端的苹果全被静默丢弃，表现就是"树叶从来不掉苹果"。
--   苹果是每个端都会各自算一遍、谁都能代发的东西（和液体冲刷同类），
--   所以恒不需要 authorityOnly。
-- ★ 剪刀判定：heldTool 是**挖矿者的共享工具类型**（actions_sync 从共同事件
--   参数解析后传入），只在 source == "player" 时判 —— 重放/爆炸链路拿不到
--   挖矿者工具，不套剪刀过滤（与旧口径一致）。
-- ★ 剪刀过滤必须用它而不是本机 Blocks.Mining.heldTool：本函数跑在共同事件里，
--   全端都会执行，读本机手持物会把"别的端自己拿的东西"当成挖矿者的工具。
function Blocks.QueueLeafApple(col, row, def, source, heldTool, heldEnch)
    local cfg = Blocks.config
    local chance = tonumber(cfg and cfg.LeafAppleChance) or 0
    if chance <= 0 then return false end
    if type(def) ~= "table" or def.category ~= "leaves" then return false end
    -- [Codex 2026-11-20] Only natural oak and dark oak leaves can drop apples.
    if def.name ~= "biomes_oak_leaves" and def.name ~= "biomes_dark_oak_leaves" then return false end
    local edits = type(data) == "table" and data.mcfBlockEdits or nil
    local edit = type(edits) == "table" and edits[Blocks.EditKey(Blocks.viewDim, col, row)] or nil
    if type(edit) == "table" and edit.playerLeaf == true then return false end
    if source == "player" and heldTool == "shears" then return false end -- [Codex 2026-11-20]
-- 时运：苹果概率按每级 +25% 放大；精准采集已在调用处跳过苹果。
    if source == "player" and type(heldEnch) == "table" then
        local f = math.floor(tonumber(heldEnch.fortune) or 0)
        if f > 3 then f = 3 end
        if f > 0 then chance = chance * (1 + 0.25 * f) end
    end
    -- 概率骰：引擎**本地**随机 GetRandomFloatLocal（非确定性、不碰共享流）。
    -- ★ 苹果本来就是"每个端都会各自算一遍、谁都能代发"的设计：哪一端掷中，
    --   哪一端就把苹果排进桥队列（dropKey 幂等去重），其余端照收广播 ——
    --   各端掷出的值不必相同，最终结果也一致。
    -- 收敛论证：dropKey 在共享上下文用 Actions.dropSeed、非共享用 WorldSerial
    -- （格子 + 局号，全端逐字相同），物品模块按 key 幂等去重 ⇒
    -- 多端各自掷本机骰，最终也收敛为同一颗苹果。
    if type(GetRandomFloatLocal) ~= "function" then return false end
    local okR, rv = MCF_Invoke(GetRandomFloatLocal, 0, 1)
    if not okR or type(rv) ~= "number" or rv ~= rv then return false end
    local roll = math.max(0, math.min(1000000, math.floor(rv * 1000000)))
    local cut = math.floor(chance * 1000000)
    local bridge = (type(Grid) == "table" and type(Grid.ItemsBridge) == "table"
        and type(Grid.ItemsBridge.Queue) == "function")
    LeafArmReport(col, row, def, chance, bridge)
    LeafDiag.test = LeafDiag.test + 1
    if roll >= cut then
-- 未命中：只写前 12 条（带实际掷骰值，够看出分布是否均匀），之后静默
        if LeafDiag.missShown < LEAF_MISS_LOG_MAX then
            LeafDiag.missShown = LeafDiag.missShown + 1
            LeafLog(string.format("miss %d/%d cell=%d,%d roll=%d cut=%d",
                LeafDiag.missShown, LEAF_MISS_LOG_MAX,
                math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0),
                roll, cut))
        end
        return false
    end
    LeafDiag.hit = LeafDiag.hit + 1
    if not bridge then
        LeafLog(string.format("HIT but no bridge: cell=%d,%d roll=%d grid=%s",
            math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0),
            roll, type(Grid)))
        return false
    end
    local wx, wy = GridGrid.WorldFromCell(col, row)
    if wx == nil then return false end
    local serial = 0
    if Grid.Api ~= nil and type(Grid.Api.WorldSerial) == "function" then
        local okS, v = MCF_Invoke(Grid.Api.WorldSerial)
        if okS then serial = tonumber(v) or 0 end
    end
    local dropKey = nil
    if Grid.Actions and Grid.Actions.shared then
        local seed = Grid.Actions.dropSeed
        if type(seed) == "string" and seed ~= "" then
            dropKey = string.format("apple:%d:%d:%d:act:%s", col, row, serial, seed)
        end
    end
    if dropKey == nil then
-- ★ key 必须各端**逐字相同**，否则同一个苹果会被当成两件事各生成一份。
-- 这里用"格子 + 局号"的确定性组合；绝不能掺 Blocks.dropSeq ——
-- 那是一个每端独立的局部计数器（只有本地挖掘才会 +1），各端数值不同。
        dropKey = string.format("apple:%d:%d:%d", col, row, serial)
    end
    LeafDiag.queued = LeafDiag.queued + 1
-- ★ 把 Queue 的返回值一并记下来：这是整条链路的最后一道关。
--   共同事件里 Grid.ItemsBridge.Queue 被 actions_sync.lua 换成了
--   "直接调用 mcf_items_spawn_shared"，返回值就是物品模块到底收没收。
--   ok=false 说明物品模块自己拒了（重复 key / 未注册 / 配置关闭），
--   与"概率没中"是两件完全不同的事，必须分得开。
    local accepted = Grid.ItemsBridge.Queue({
        item = "apple",
        count = 1,
        x = wx,
        y = wy,
        key = dropKey,
-- 恒 false：各端各自算一遍、任何端都能代发，不会因为"非房主"被丢掉
        authorityOnly = false,
    })
    LeafLog(string.format("hit cell=%d,%d roll=%d n=%d accepted=%s x=%.1f y=%.1f key=%s",
        math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0), roll,
        LeafDiag.queued, tostring(accepted), wx, wy, dropKey))
    return accepted ~= false
end
function Blocks.Remove(col, row, silent, source, heldTool, heldEnch)
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return false end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return false end
    local old = Blocks.type[idx]
    if old == nil then return false end
-- 方块系统负责“方块 -> 掉落物”的唯一映射；掉落物模块只接收事件。
-- 先查注册表，再把世界坐标/唯一 key 交给 ItemsBridge 异步发送，
-- 避免方块被删掉后查不到类型。
    local def = Blocks.byId[old]
-- 玩家手持词条：精准采集 / 时运。heldEnch 可能是 table 或打包字符串。
    local heldEnchTable = heldEnch
    if type(heldEnchTable) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        heldEnchTable = MCF_ENCH.Unpack(heldEnchTable)
    end
    if type(heldEnchTable) ~= "table" then heldEnchTable = nil end
    local silk = (type(heldEnchTable) == "table")
        and math.floor(tonumber(heldEnchTable.silk_touch) or 0) > 0 or false
    local fortuneLv = (type(heldEnchTable) == "table")
        and math.floor(tonumber(heldEnchTable.fortune) or 0) or 0
    if fortuneLv < 0 then fortuneLv = 0 elseif fortuneLv > 3 then fortuneLv = 3 end
-- 时运只作用于矿石 / 作物；泥土、石头等普通方块不能因为附魔多掉一份。
    local fortuneBlockLv = fortuneLv
    if def ~= nil then
        local n = tostring(def.name)
        if def.category ~= "ore" and def.category ~= "crop"
            and n:match("_ore$") == nil and n ~= "ancient_debris" then
            fortuneBlockLv = 0
        end
    end
-- 注册器钩子：外部模组给某种方块挂过 block.break 的话，这里先问一遍。
-- ctx.cancelled = true 就把这块当"打不烂"（守护方块 / 上锁的箱子）。
-- silent = true 是地形清理，不触发。
    if silent ~= true and type(MCFRegistry) == "table"
        and type(MCFRegistry.Emit) == "function" then
        local ctx = {
            block = def and def.name or nil,
            blockId = old,
            col = col, row = row,
            source = source,
            owner = def and def.name or nil,
        }
        MCF_Invoke(MCFRegistry.Emit, "block.break", ctx)
        if ctx.cancelled == true then return false end
    end
-- 通用支撑规则：菌 / 菌索 / 苗 / 藤下面那一格被挖或被替换时，它们一起移除。
-- 行号大的方向不一定是天空，统一用 SkyStepSign 判断“上方”。
    if not Blocks.syncRepair and def ~= nil then
-- 支撑格没了（不是被换成别的方块）：上方植物必须一起掉，不能再按白名单放行
        RemoveUnsupportedAbove(col, row, def.name, silent, source, heldTool, true, heldEnchTable)
        RemoveHangingBelow(col, row, silent, source, heldTool, heldEnchTable)
        RemoveRestingAbove(col, row, silent, source, heldTool, heldEnchTable)
    end
-- 草方块上面的树苗跟着草一起被破坏：
-- 行号大的方向不一定是天空，用地形模块算出来的 skyStep 判断“上方”。
    if not Blocks.syncRepair and def ~= nil and (def.grass == true or def.name == "grass") then
        local skyStep = -1
        if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
            local v = tonumber(Terrain.Sample.skyStep)
            if v == 1 or v == -1 then skyStep = v end
        end
        local aboveRow = row + skyStep
        if GridGrid.InRange(col, aboveRow) then
            local aboveDef = Blocks.byId[Blocks.At(col, aboveRow)]
            if aboveDef ~= nil
                and (aboveDef.sapling == true
                    or tostring(aboveDef.name):match("_sapling$") ~= nil) then
                Blocks.Remove(col, aboveRow, silent, source, heldTool, heldEnchTable)
            end
        end
    end
    local drop = (def ~= nil) and Blocks.drops[def.name] or nil
-- 精准采集：直接掉方块本体（物品名与方块名一致），不再走原掉落表。
    if silk and def ~= nil
        and (type(MCFItems) ~= "table" or type(MCFItems.items) ~= "table"
            or MCFItems.items[def.name] ~= nil) then
        drop = { item = def.name, count = 1 }
    -- [Codex 2026-11-20] Ordinary mining does not drop the leaf block itself.
    elseif def ~= nil and def.category == "leaves" and heldTool ~= "shears" then
        drop = nil
    end
-- 掉落过滤钩子：模式层可以说不掉（起床战争里床被拆 = 不掉床），
-- 钩子返回 false 就把这一格的掉落整个掐掉，静默移除（silent）本来就不掉。
-- 两种挂法都认：Blocks.DropAllowed（方块层自己挂）或 Grid.BedWars.DropAllowed
-- （模式层挂，加载顺序不影响）。
    local dropFilter = Blocks.DropAllowed
    if type(dropFilter) ~= "function" and type(Grid) == "table"
        and type(Grid.BedWars) == "table" then
        dropFilter = Grid.BedWars.DropAllowed
    end
    if not Blocks.syncRepair and silent ~= true and drop ~= nil and type(dropFilter) == "function" then
        local okA, allowed = MCF_Invoke(dropFilter, def.name, col, row, source, def)
        if okA and allowed == false then drop = nil end
    end
    if drop ~= nil and silent ~= true and Grid.ItemsBridge ~= nil
        and type(Grid.ItemsBridge.Queue) == "function" then
        local wx, wy = GridGrid.WorldFromCell(col, row)
        if wx ~= nil then
-- 掉落数量：支持固定值和随机区间
            local useFortune = (silk == true) and 0 or fortuneBlockLv
            local count = Blocks.RollDropCount(drop.count, def.name, col, row, false, useFortune)
            if count > 0 then
-- key 的组成：块名:格子:局号:来源:序号
                local serial = 0
                if Grid ~= nil and Grid.Api ~= nil
                    and type(Grid.Api.WorldSerial) == "function" then
                    local okS, v = MCF_Invoke(Grid.Api.WorldSerial)
                    if okS then serial = tonumber(v) or 0 end
                end
                local dropKey = nil
                if Grid.Actions and Grid.Actions.shared then
                    local seed = Grid.Actions.dropSeed
                    if type(seed) == "string" and seed ~= "" then
                        dropKey = string.format("%s:%d:%d:%d:act:%s",
                            tostring(def.name), col, row, serial, seed)
                    end
                end
                if dropKey == nil then
-- 掉落序号：每次成功移除 +1，给物品模块一个进程内唯一的去重 key
                    if Grid.Actions and Grid.Actions.shared then
                        data.mcfBlockDropSequence = (data.mcfBlockDropSequence or 0) + 1
                        Blocks.dropSeq = data.mcfBlockDropSequence
                    else
                        Blocks.dropSeq = (Blocks.dropSeq or 0) + 1
                    end
                    local client = 0
                    if not (Grid.Actions and Grid.Actions.shared) and type(GetLocalClientIndex) == "function" then
                        local okC, v = MCF_Invoke(GetLocalClientIndex)
                        if okC then client = tonumber(v) or 0 end
                    end
                    dropKey = string.format("%s:%d:%d:%d:%d:%d",
                        tostring(def.name), col, row, serial, client,
                        Blocks.dropSeq or 0)
                end
                Grid.ItemsBridge.Queue({
                    item = drop.item,
                    count = count,
                    x = wx,
                    y = wy,
                    key = dropKey,
-- authorityOnly = 只有房主能代发这种请求（物品模块的 authority 门）。
-- ★ 适合"每个端都会各自算一遍"的来源（如液体冲刷：各端都会走 FlowInto，
-- 房主那份负责广播）；**不适合"只有一个非房主端会执行"的来源** ——
-- 那种请求在非房主端会被静默丢掉、房主又不知道，全端一颗都不掉。
-- 爆炸掉落就是这个坑：它由 explosion.lua 的 RemoveExploded 自己用
-- MCFItems.SpawnBroadcast 发（本机生成 + 广播，任何端都能代发），
-- 不走这里。新加来源前先确认它属于哪一类。
                    authorityOnly = (source ~= "player"),
                })
            end
        end
    end
-- 树叶额外掉苹果（概率与剪刀规则见 config/blocks.lua 的 LeafAppleChance）
    if silent ~= true and def ~= nil and not silk then
        Blocks.QueueLeafApple(col, row, def, source, heldTool, heldEnchTable)
    end
    if not Blocks.syncRepair and Grid.Actions and Grid.Actions.shared and Grid.BlockSync then
        Grid.BlockSync.Remember(Blocks.viewDim, col, row, "")
    end
    Blocks.type[idx] = nil
-- 岩层标记不随方块删除清空：它是地层快照，挖空后矿洞背景 / 深度档仍按原地层计算
    Blocks.id[idx] = nil
    Blocks.count = Blocks.count - 1
    local oldCount = Blocks.typeCount[old] or 0
    if oldCount > 1 then
        Blocks.typeCount[old] = oldCount - 1
    else
        Blocks.typeCount[old] = nil
    end
-- 通知渲染：这一格的控件必须当场删掉。
-- 表现就是挖掉后方块还在，镜头移开再回来才消失。
    if Blocks.Render ~= nil and Blocks.Render.OnBlockRemoved ~= nil then
        Blocks.Render.OnBlockRemoved(col, row)
    end
-- 版本号在 count / typeCount 写完之后再提（同 Place：FlushViewToDim 要把新值
-- 回写维度槽，放在删数据之前会让 TotalOf(dim) 多算一格，触发镜像误判重建）。
    BumpRevision()
-- 再记进删除日志，模块模组会来取（见文件头的说明）
    LogRemoved(col, row)
    NotifyCellWrite(col, row)
-- 联动钩子放在最后：此时这一格已经真的没了，钩子里去拆另一半不会打架
    if not Blocks.syncRepair then NotifyCellRemoved(col, row, old, silent, source) end
    return true
end
-- 清空当前视图维度的方块数据（不动 stride：布局没变，索引规则还能用）
function Blocks.Clear()
    BumpRevision()
    local entry = Blocks.Dims[Blocks.viewDim]
    Blocks.type = {}
    Blocks.layer = {}
    Blocks.id = {}
    Blocks.count = 0
    Blocks.nextId = 1
    Blocks.typeCount = {}
    if entry ~= nil then
        entry.type = Blocks.type
        entry.layer = Blocks.layer
        entry.id = Blocks.id
        entry.count = 0
        entry.nextId = 1
        entry.typeCount = Blocks.typeCount
    end
    ResetLogSeq()
-- 换局/换图：上一局残留的"待注册类型"作废
    Blocks.pendingTypes = nil
    Blocks.pendingFrames = nil
-- 换局/换图：放置预测叠加与登记表一起作废（登记表里可能有没确认的预测）
    Blocks.ClearPredicted()
    Blocks.NoCollide = {}
    if type(Grid) == "table" and type(Grid.Predictions) == "table"
        and type(Grid.Predictions.Reset) == "function" then
        MCF_Invoke(Grid.Predictions.Reset)
    end
end
-- 清空全部维度（换局用）：定义保留，内容清空
function Blocks.ClearAllDims()
    local dim, entry
    for dim, entry in pairs(Blocks.Dims) do
        entry.type = {}
        entry.layer = {}
        entry.id = {}
        entry.count = 0
        entry.nextId = 1
        entry.typeCount = {}
        entry.revision = (entry.revision or 0) + 1
    end
    Blocks.SetViewDim(Blocks.viewDim)
    Blocks.Clear()
end
-- 整张方块表 <-> data（重进游戏不重置地图）
local LAYER_TO_ID = { stone = 1, deepslate = 2, dirt = 3 }
local ID_TO_LAYER = { [1] = "stone", [2] = "deepslate", [3] = "dirt" }
-- 把当前方块表导出成游程字符串；布局不对返回 nil
function Blocks.ExportTerrain()
    if Blocks.stride < 1 or Blocks.stride ~= GridGrid.rows then return nil end
    local cols = GridGrid.columns
    local rows = GridGrid.rows
    if cols < 1 or rows < 1 then return nil end
    local parts = { tostring(rows), tostring(cols) }
    local total = cols * rows
    local curType, curLayer, curCount = 0, 0, 0
    local function Flush()
        if curCount > 0 then
            parts[#parts + 1] = string.format("%d:%d:%d", curType, curLayer, curCount)
        end
    end
    for idx = 1, total do
        local t = Blocks.type[idx]
        local layer = Blocks.layer[idx]
        local tid = (type(t) == "number" and t > 0) and math.floor(t) or 0
        local lid = LAYER_TO_ID[layer] or 0
        if tid == curType and lid == curLayer then
            curCount = curCount + 1
        else
            Flush()
            curType, curLayer, curCount = tid, lid, 1
        end
    end
    Flush()
    return table.concat(parts, "|")
end
-- 从游程字符串还原方块表；布局不一致 / 数据损坏返回 false
function Blocks.ImportTerrain(text)
    if type(text) ~= "string" or text == "" then return false end
    local rowsS, colsS, rest = text:match("^(%-?%d+)|(%-?%d+)|(.*)$")
    if rowsS == nil then return false end
    local rows = math.floor(tonumber(rowsS) or 0)
    local cols = math.floor(tonumber(colsS) or 0)
    if rows < 1 or cols < 1 then return false end
    if rows ~= GridGrid.rows then return false end
-- 先整体清空当前视图维度，再按段填（索引布局与导出时一致）
    BumpRevision()
    local viewEntry = Blocks.Dims[Blocks.viewDim]
    Blocks.type = {}
    Blocks.layer = {}
    Blocks.id = {}
    Blocks.count = 0
    Blocks.nextId = 1
    Blocks.typeCount = {}
    Blocks.stride = rows
    if viewEntry ~= nil then
        viewEntry.type = Blocks.type
        viewEntry.layer = Blocks.layer
        viewEntry.id = Blocks.id
        viewEntry.count = 0
        viewEntry.nextId = 1
        viewEntry.typeCount = Blocks.typeCount
    end
    local idx = 1
    local total = rows * cols
    local start = 1
    local pending = nil
    local badSegment = false
    while start <= #rest and idx <= total do
        local stop = rest:find("|", start, true)
        local seg
        if stop == nil then
            seg = rest:sub(start)
            start = #rest + 1
        else
            seg = rest:sub(start, stop - 1)
            start = stop + 1
        end
        local ts, ls, cs = seg:match("^(%d+):(%d+):(%d+)$")
        local t = tonumber(ts)
        local l = tonumber(ls)
        local n = tonumber(cs)
        if t == nil or l == nil or n == nil or n <= 0 then
-- 段格式不认识：整份数据视为损坏，直接放弃（宁可重新生成也不要半张地图）
            badSegment = true
            break
        end
        t = math.floor(t)
        n = math.floor(n)
        if t > 0 and Blocks.byId[t] == nil then
            pending = pending or {}
            pending[t] = (pending[t] or 0) + n
        end
        local layer = ID_TO_LAYER[math.floor(l)]
        for k = 1, n do
            if idx > total then break end
            local col = math.floor((idx - 1) / rows)
            local row = (idx - 1) % rows
            if col < GridGrid.columns and row < GridGrid.rows then
                local cur = idx  -- rows 相同 => 索引与存档完全一致
-- 空气格也要还原岩层标记：地层快照随存档走，被挖空 / 自然结构挖空的格子不能丢
                if layer ~= nil then Blocks.layer[cur] = layer end
                if t > 0 then
                    Blocks.type[cur] = t
                    Blocks.id[cur] = Blocks.nextId
                    Blocks.nextId = Blocks.nextId + 1
                    Blocks.count = Blocks.count + 1
                    Blocks.typeCount[t] = (Blocks.typeCount[t] or 0) + 1
                end
            end
            idx = idx + 1
        end
    end
-- 完整性校验：段必须覆盖满整张图，且没有多余尾巴。
-- 旧实现在这里只返回 idx > 1，截断的存档会被当成还原成功，世界静默变半空。
    if badSegment or idx - 1 ~= total or start <= #rest then
        Blocks.type = {}
        Blocks.layer = {}
        Blocks.id = {}
        Blocks.count = 0
        Blocks.nextId = 1
        Blocks.typeCount = {}
        if viewEntry ~= nil then
            viewEntry.type = Blocks.type
            viewEntry.layer = Blocks.layer
            viewEntry.id = Blocks.id
            viewEntry.count = 0
            viewEntry.nextId = 1
            viewEntry.typeCount = Blocks.typeCount
        end
        BumpRevision()
        Util.LogBoth("terrain import rejected: segment coverage " .. tostring(idx - 1)
            .. "/" .. tostring(total) .. " cells", L"[MCF] 地形还原被拒: 覆盖 ",
            tostring(idx - 1), "/", tostring(total), L" 格")
        return false
    end
    FlushViewToDim()
    ResetLogSeq()
-- 记下"导进来时还没注册的类型"，交给每帧的 ResolvePendingTypes 跟注册表对
-- ★ 重进一次会连着导入主世界 + 各扩展维度（RestoreTerrain 后紧跟 RestoreDims）：
-- 直接覆盖会把上一份导入的待注册类型记录冲掉，对应格子从此没人认领。
-- 这里改成按类型 id 合并累计；本次没有待注册类型时保留上一份继续跟踪。
    if pending ~= nil then
        local mergedPending = Blocks.pendingTypes  -- 上一份导入留下的待注册表
        if type(mergedPending) ~= "table" then mergedPending = {} end
        local pendingId, pendingCount  -- 合并游标
        for pendingId, pendingCount in pairs(pending) do
            mergedPending[pendingId] = (tonumber(mergedPending[pendingId]) or 0) + pendingCount
        end
        Blocks.pendingTypes = mergedPending
    end
    Blocks.pendingFrames = 0
    local pendingCells, pendingKinds = 0, 0
    if pending ~= nil then
        for _, n in pairs(pending) do
            pendingCells = pendingCells + n
            pendingKinds = pendingKinds + 1
        end
    end
    if pendingKinds > 0 then
        Util.LogBoth("terrain imported: " .. tostring(Blocks.count) .. " blocks, "
            .. tostring(pendingKinds) .. " types not registered yet ("
            .. tostring(pendingCells) .. " cells kept, waiting for registration)",
            L"[MCF] 地形已还原: ", tostring(Blocks.count), L" 块, 还有 ",
            tostring(pendingKinds), L" 种方块未注册（", tostring(pendingCells),
            L" 格先保留，等注册）")
    end
    return idx > 1
end
-- 重进对局：把"导入时还没注册的方块类型"跟注册表对一遍
local PENDING_GRACE_FRAMES = 900
function Blocks.ResolvePendingTypes(frame)
    local pending = Blocks.pendingTypes
    if pending == nil then return end
    local remaining, left = nil, 0
    for id, n in pairs(pending) do
        if Blocks.byId[id] == nil then
            remaining = remaining or {}
            remaining[id] = n
            left = left + n  -- luacheck: ignore
        end
    end
    if remaining == nil then
        Blocks.pendingTypes = nil
        Blocks.pendingFrames = nil
        Util.Log("imported terrain: all pending block types are registered now")
        return
    end
    Blocks.pendingTypes = remaining
    local waited = (Blocks.pendingFrames or 0) + 1
    Blocks.pendingFrames = waited
    if waited < PENDING_GRACE_FRAMES then return end
-- 宽限期到：还没注册的类型当成残留清掉（跨版本存档 / 模组被移除）
    local stride = Blocks.stride
    local dropped = 0
    if stride ~= nil and stride >= 1 then
        for idx, t in pairs(Blocks.type) do
            if remaining[t] ~= nil then
                local zero = idx - 1
                local col = math.floor(zero / stride)
                local row = zero - col * stride
                Blocks.type[idx] = nil
                Blocks.layer[idx] = nil
                Blocks.id[idx] = nil
                Blocks.count = Blocks.count - 1
                local c = Blocks.typeCount[t] or 0
                if c > 1 then
                    Blocks.typeCount[t] = c - 1
                else
                    Blocks.typeCount[t] = nil
                end
                if Blocks.Render ~= nil and Blocks.Render.OnBlockRemoved ~= nil then
                    MCF_Invoke(Blocks.Render.OnBlockRemoved, col, row)
                end
                MCF_Invoke(LogRemoved, col, row)
                dropped = dropped + 1
            end
        end
    end
    BumpRevision()
    Blocks.pendingTypes = nil
    Blocks.pendingFrames = nil
    Util.LogBoth("terrain import gave up on " .. tostring(dropped)
        .. " cells of never-registered block types",
        L"[MCF] 地形还原放弃 ", tostring(dropped), L" 格：对应方块类型始终没注册")
end
-- 取 seq 之后新放下的方块（模块增量同步用）
-- 返回 { {col,row,type,layer,seq}, ... }, 最新 seq
function Blocks.PlacedSince(seq)
    local out = {}
    local newest = seq or 0
    local log = Blocks.placedLog
    for i = 1, #log do
        local entry = log[i]
        if entry.seq > newest then
            out[#out + 1] = entry
            newest = entry.seq
        end
    end
    return out, newest
end
-- 方块总数（O(1)）
function Blocks.Total()
    return Blocks.count
end
-- 某种方块有多少块（O(1)）
function Blocks.CountType(blockType)
    return Blocks.typeCount[blockType] or 0
end
-- 遍历所有方块：fn(col, row, typeId, layer, id)
-- 用 pairs 走稀疏数组，只碰真正有方块的槽位（空格子没进表，不花时间）
function Blocks.Each(fn)
    if Blocks.stride == 0 and not Blocks.SyncLayout() then return end
    local stride = Blocks.stride
    local types = Blocks.type
    local layers = Blocks.layer
    local ids = Blocks.id
    for idx, t in MCF_SortedPairs(types) do
        local zero = idx - 1
        local col = math.floor(zero / stride)
        local row = zero - col * stride
        fn(col, row, t, layers[idx], ids[idx])
    end
end
-- 按维度导出 / 导入：内部用视图切换包装，读写的是目标维度的表
function Blocks.ExportTerrainOf(dim)
    local previous = Blocks.SetViewDim(dim)
    local ok, text = pcall(Blocks.ExportTerrain)
    Blocks.SetViewDim(previous)
    if not ok then return nil end
    return text
end
function Blocks.ImportTerrainOf(dim, text)
    local previous = Blocks.SetViewDim(dim)
    local ok, applied = pcall(Blocks.ImportTerrain, text)
    Blocks.SetViewDim(previous)
    if not ok then return false end
    return applied == true
end
-- 已建表的维度索引（升序）；快照 / 还原 / 生成器按这个列表遍历
function Blocks.DimList()
    local list = {}
    local dim
    for dim in pairs(Blocks.Dims) do list[#list + 1] = dim end
    table.sort(list)
    return list
end
-- 某维度的方块总数（不动视图）
function Blocks.TotalOf(dim)
    local entry = Blocks.Dims[tonumber(dim) or 0]
    if entry == nil then return 0 end
    return tonumber(entry.count) or 0
end
