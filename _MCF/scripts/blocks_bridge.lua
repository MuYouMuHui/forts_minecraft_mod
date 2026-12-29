-- 方块桥（框架侧）
Grid.BlocksBridge = Grid.BlocksBridge or {}
local Bridge = Grid.BlocksBridge
local GridGrid = Grid.Grid
local Util = Grid.Utils
-- 当前模式 id：模式层优先，其次读共同 data；拿不到按生存模式
local function CurrentModeId()
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and type(mode) == "string" and mode ~= "" then return mode end
    end
    if type(data) == "table" and type(data.mcfMode) == "string" then
        return data.mcfMode
    end
    return "survival"
end
-- 一批多少列。列数越大，传输次数越少，但单次表越大。
Bridge.BATCH_COLUMNS = 64
-- 生成期岩层快照：在自然结构挖空之前，把每列最靠天空的 岩石 / 深板岩 / 泥土 标记格压成
-- "col,row;col,row;" 文本（地层标记不随挖空清除，快照 = 原始地形地层），方块模块的矿洞背景与深度档靠它兜底
local function StrataText(dim)
    local empty = { rock = "", deep = "", dirt = "" } -- 没有快照时的空文本
    local rows = math.floor(tonumber(GridGrid.rows) or 0) -- 网格行数
    local cols = math.floor(tonumber(GridGrid.columns) or 0) -- 网格列数
    if type(Blocks.SyncLayout) == "function" then Blocks.SyncLayout() end
    if rows < 1 or cols < 1 or Blocks.stride ~= rows then return empty end
    local skyStep = -1 -- 天空在哪一头：-1 = 行号小的一头是天空
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 then skyStep = 1 end
    end
    local startRow, step = 0, 1 -- 从天空一侧往地心扫描的起点与步长
    if skyStep == 1 then startRow, step = rows - 1, -1 end
    local parts = { rock = {}, deep = {}, dirt = {} } -- 三类地层的 "col,row" 片段
    Blocks.WithViewDim(dim, function()
        local stride = Blocks.stride -- 列索引步长（= 行数）
        local layers = Blocks.layer -- 当前维度的岩层标记表
        local col, row, layer, top, deep, dirt -- 列 / 行 / 当前格标记 / 三个顶格
        for col = 0, cols - 1 do
            top, deep, dirt = nil, nil, nil
            row = startRow
            while row >= 0 and row < rows do
                layer = layers[col * stride + row + 1]
                if layer ~= nil then
                    if top == nil and (layer == "stone" or layer == "deepslate") then top = row end
                    if deep == nil and layer == "deepslate" then deep = row end
                    if dirt == nil and layer == "dirt" then dirt = row end
                    if top ~= nil and deep ~= nil and dirt ~= nil then break end
                end
                row = row + step
            end
            if top ~= nil then parts.rock[#parts.rock + 1] = col .. "," .. top end
            if deep ~= nil then parts.deep[#parts.deep + 1] = col .. "," .. deep end
            if dirt ~= nil then parts.dirt[#parts.dirt + 1] = col .. "," .. dirt end
        end
    end)
    return { rock = table.concat(parts.rock, ";"), deep = table.concat(parts.deep, ";"), dirt = table.concat(parts.dirt, ";") }
end
-- 布局：模块靠这些数把方块摆到和框架完全一致的格子里
function Bridge.Layout(args)
    local batches = 0
    if GridGrid.columns > 0 then
        batches = math.ceil(GridGrid.columns / Bridge.BATCH_COLUMNS)
    end
    local dim = Blocks.viewDim or 0
    if type(args) == "table" and args.dim ~= nil then dim = math.floor(tonumber(args.dim) or 0) end
-- 矿被遮住时画哪种岩石：非主世界用该维度的主岩（下界 = 下界岩 / 末地 = 末地石），
-- 主世界返回 nil，由渲染层按 layer 区分石头 / 深板岩
    local maskRock = nil
    if dim > 0 and type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
        local def = Dim.DefByIndex(dim)
        local terrain = def and def.terrain
        if type(terrain) == "table" then
            if type(terrain.base) == "string" then maskRock = terrain.base end
            if type(maskRock) ~= "string" and type(terrain.inverted) == "table" then
                maskRock = terrain.inverted.block
            end
        end
    end
    local strata = StrataText(dim) -- 生成期岩层快照文本（岩石 / 深板岩 / 泥土的每列顶格）
    return {
        columns = GridGrid.columns,
        rows = GridGrid.rows,
        cellSize = GridGrid.cellSize,
        originX = GridGrid.originX,
        originY = GridGrid.originY,
        blocks = Blocks.TotalOf(dim),
        dim = dim,
        batches = batches,
        batchColumns = Bridge.BATCH_COLUMNS,
        maskRock = maskRock,
-- 这一份布局是不是主世界：矿洞岩石背景 / 加深黑幕只在主世界生效
        overworld = (dim == ((type(Dim) == "table") and tonumber(Dim.OVERWORLD) or 0)),
-- 是否允许生成矿洞岩石背景方块：起床战争是悬空空岛，禁用背景方块生成
        caveBg = (CurrentModeId() ~= "bedwars"),
-- 天空在哪一头：-1 = 行号小的那一头是天空（surface 从 row 0 往下找），
-- +1 = 行号大的那一头是天空。群系模组靠这个判断"地表在哪一格"。
        skyStep = Terrain.Sample.skyStep or -1,
-- 生成期岩层快照（"col,row;..."）：自然结构挖空之前录下的原始地层，矿洞背景按它兜底
        strataRock = strata.rock,
        strataDeep = strata.deep,
        strataDirt = strata.dirt,
    }
end
-- 方块定义：类型 id -> 贴图名（模块要自己建控件，必须知道贴图）
-- ore 标记让模块知道哪些是矿（透视模式下要被岩石盖住）
-- 主世界矿走 Ore.isOreId；下界的石英 / 金 / 远古残骸不在那张表里，
-- 按名字补上，否则模块不会给它们做遮罩
local function IsOreName(name)
    if type(name) ~= "string" then return false end
    return name == "ancient_debris" or string.sub(name, -4) == "_ore"
end
function Bridge.Defs()
    local out = {}
    for id, def in pairs(Blocks.byId) do
        if def ~= nil and type(def.sprite) == "string" then
            out[#out + 1] = {
                id = id,
                name = def.name,
                sprite = def.sprite,
                ore = (Ore.isOreId ~= nil and Ore.isOreId[id] == true) or IsOreName(def.name),
-- 帧动画参数（下界传送门用）；液体不再带 anim
                anim = def.anim,
-- 液体种类：渲染层按它选静态贴图与厚度档
                liquid = def.liquid,
-- 是否整格不透明（液体 / 整格实心且不是玻璃、树叶）：不透明格后面不用画矿洞岩石背景
-- background = true 的方块贴图有透明区域，仍要在其后铺矿洞背景垫底
                opaque = def.background ~= true and ((def.liquid ~= nil)
                    or (def.solid == true and (tonumber(def.solidHeight) or 1) >= 0.99
                        and def.material ~= "glass" and def.category ~= "leaves")),
            }
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end
-- 厚度档开关（纯样式）：模块据此按平淌距离选变薄贴图
function Bridge.Flow()
    return {
        perCell = Blocks.config.FluidThicknessPerCell ~= false,
    }
end
-- 透视状态：模块接管渲染后，矿的遮罩要由它自己算，
-- 模式和半径在这里取一份（N 键切换只改框架，模块定期来拉）
function Bridge.Xray()
    local x = Ore.Xray
    if x == nil then return { mode = 3, radius = 0, lava = 1 } end
-- 鼠标格也带过去，作为模块自己算不出来时的兜底
    local mcol, mrow = GridGrid.MouseCell()
    return {
        mode = x.mode or 1,
        radius = x.radius or 6,
-- 下界岩浆剔除：0 = 关闭 / 1 = 随透视 / 2 = 始终遮挡（模块自己落地）
        lava = x.lavaMode or 1,
        col = mcol,
        row = mrow,
    }
end
-- 遮罩盖住的空气格：模块接管渲染后只认自己 store 里的方块，
-- 看不到框架的闭合空间遮罩，会把"洞里贴墙的矿"当成露天矿点画出来。
-- 这里把"被遮住的空气格"发过去，模块据此判定矿是不是真的露在外面。
-- 只发空气格：实心格由遮罩控件自己盖，模块不用再判。
-- 返回 { rev = 遮罩发布序号, data = "c,r;c,r;..." }
local hiddenRev, hiddenData = nil, nil
function Bridge.Hidden()
    local mask = Blocks.Mask
    local rev = 0
    if mask ~= nil and tonumber(mask.publishRev) ~= nil then
        rev = math.floor(tonumber(mask.publishRev))
    end
    if hiddenRev == rev then
        return { rev = rev, data = hiddenData or "" }
    end
    hiddenRev, hiddenData = rev, ""
    local snap = (mask ~= nil) and mask.snapshot or nil
    if snap == nil or type(snap.tiles) ~= "table" then
        return { rev = rev, data = "" }
    end
    local stride = Blocks.stride
    if stride == nil or stride < 1 then return { rev = rev, data = "" } end
    local parts, n = {}, 0
    for idx in pairs(snap.tiles) do
        local zero = idx - 1
        local col = math.floor(zero / stride)
        local row = zero - col * stride
-- 只收空气：这格空气被遮罩盖着（或属于本机房内豁免），贴墙的矿都不该画矿点
        if Blocks.At(col, row) == 0 then
            n = n + 1
            parts[n] = tostring(col) .. "," .. tostring(row)
        end
    end
    hiddenData = table.concat(parts, ";")
    return { rev = rev, data = hiddenData }
end
-- 把一列压成连续行段
local function CompressColumn(col, out)
    local stride = Blocks.stride
    if stride == nil or stride < 1 then return end
    local rows = GridGrid.rows
    local types = Blocks.type
    local layers = Blocks.layer
    local row = 0
    while row < rows do
        local idx = col * stride + row + 1
        local blockType = types[idx]
        if blockType == nil then
            row = row + 1
        else
            local layer = layers[idx]
            local startRow = row
            row = row + 1
            while row < rows do
                local nextIdx = col * stride + row + 1
                if types[nextIdx] ~= blockType or layers[nextIdx] ~= layer then break end
                row = row + 1
            end
            out[#out + 1] = {
                col = col,
                row = startRow,
                count = row - startRow,
                type = blockType,
                layer = layer,
            }
        end
    end
end
-- 一批方块段。参数是 { batch = n, dim = d }
function Bridge.Segments(args)
    local out = {}
    local batch = 1
    local dim = Blocks.viewDim or 0
    if type(args) == "table" and type(args.batch) == "number" then
        batch = math.floor(args.batch)
    end
    if type(args) == "table" and args.dim ~= nil then
        dim = math.floor(tonumber(args.dim) or 0)
    end
-- 回带本次实际取数的维度：模块拿到后自检，维度对不上就当场拒绝——
-- 漏传维度的老写法（只收一个参数）会在这里立刻暴露，而不是画成半套世界
    out.dim = dim
    if batch < 1 then return out end
    if Blocks.stride == nil or Blocks.stride < 1 then return out end
    local from = (batch - 1) * Bridge.BATCH_COLUMNS
    local to = from + Bridge.BATCH_COLUMNS - 1
    if to > GridGrid.columns - 1 then to = GridGrid.columns - 1 end
-- 按目标维度取数：模块只镜像当前渲染的那一个维度
    Blocks.WithViewDim(dim, function()
        for col = from, to do
            CompressColumn(col, out)
        end
    end)
-- 空批要留一行日志：模块那边只看得到"这批没加到东西"，
-- 真凶可能是列数比预期小、或者 stride 变了，这里把现场打出来。
    if #out == 0 then
        Util.LogBoth("empty block batch: dim " .. tostring(dim) .. " batch " .. tostring(batch) .. " columns " .. tostring(from) .. ".." .. tostring(to) .. " total columns " .. tostring(GridGrid.columns) .. " stride " .. tostring(Blocks.stride) .. " blocks " .. tostring(Blocks.TotalOf(dim)), L"[MCF] 方块批次为空: 维度 ", dim, L" 第 ", batch, L" 批, 列 ",
            from, L"..", to,
            L" 总列 ", tostring(GridGrid.columns),
            L" 跨距 ", tostring(Blocks.stride),
            L" 方块 ", tostring(Blocks.TotalOf(dim)))
    end
    return out
end
-- 交接渲染：清掉框架画的方块控件并关闸，之后由模块自己画
function Bridge.Takeover()
    if not GridGrid.ready then return false end
    Blocks.Render.Clear()
-- 先标记再关闸：SetGate 看到 handedOver 会把闸门永久锁死
    Blocks.Render.handedOver = true
    Blocks.Render.SetGate(false)
    Util.LogBoth("block rendering handed over to _mcf_world", L"[MCF] 方块渲染已交给 _mcf_world 模块")
    return true
end
-- 生成状态：模块靠它决定"现在拿到的方块数据是不是最终版"
-- 开局有投票/分帧铺方块，模块刚加载时数据是空的，
-- 这时候接管渲染会画不出东西，所以必须等 done=true。
-- predicted = 本机放置预测叠加层当前登记的格数：模块的镜像也会同步这些
-- "还没确认的预测方块"（Predictions.Create 会记进 placedLog），所以模块对账
-- "镜像格数 vs 框架格数"时必须把它加上，否则预测期内的镜像会比框架多几格，
-- 被误判成幽灵方块而触发无谓的整批重建。
-- 只数个数、不决定任何执行顺序（纯本机诊断用），所以这里的 pairs 无副作用。
local function CountPredicted()
    local predicted = Blocks.PredictTable(Blocks.viewDim)
    if type(predicted) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(predicted) do n = n + 1 end
    return n
end
function Bridge.Status(args)
    local done = false
    if Terrain ~= nil and Terrain.Sample ~= nil and Terrain.Sample.done == true
        and Ore.Generate ~= nil and Ore.Generate.done == true then
        done = true
    end
    local dim = Blocks.viewDim or 0
    if type(args) == "table" and args.dim ~= nil then dim = math.floor(tonumber(args.dim) or 0) end
    local blocks = Blocks.TotalOf(dim)
-- 非 0 维度：主世界好了还不够，该维度的地形生成也得跑完
    if done and dim > 0 and Dim ~= nil and Dim.Gen ~= nil then
        done = Dim.Gen.Done(dim)
    end
    return { done = done, blocks = blocks, dim = dim, predicted = CountPredicted(),
        logging = Blocks.logPlacements == true or Blocks.placeLogForced == true }
end
-- 增量删除：模块带上自己已经处理到的 seq，这里只回新的。
-- 条目带维度：只在目标维度的视图下取数，跨维度不互相消费。
function Bridge.Removed(args)
    local since = 0
    local dim = Blocks.viewDim or 0
    if type(args) == "table" then
        if type(args.seq) == "number" then since = args.seq end
        if args.dim ~= nil then dim = math.floor(tonumber(args.dim) or dim) end
    end
    local out = { seq = since, cells = {}, epoch = Blocks.removedEpoch }
    out.dim = dim
    local log = Blocks.removedLog
    if type(log) ~= "table" or #log == 0 then return out end
    local served = since  -- 最后一条真正处理过的序号（单调推进，绝不回退）
    Blocks.WithViewDim(dim, function()
        for i = 1, #log do
            local entry = log[i]
-- 其它维度的条目既不交给模块，也不影响本维度游标
            if entry.seq > since and (entry.dim or 0) == dim then
-- 本机未确认的放置预测正遮着这一格：这条删除**不交给模块**（模块会去删一块
-- 玩家正在放的方块），但序号照常推进 —— 游标是单个单调序号，停在这里等于把
-- 后面所有删除一起扣押（最长 250 帧 = 10 秒），表现就是"画面里方块还在、
-- 人能穿过去"。跳过它是安全的：预测的每一条终止路径都会重新记账 ——
-- 回滚会重新记一次删除（Predictions.Rollback 的 LogPredictRemoved），
-- 确认则说明这一格最终有方块、本来就不该删。
                local shadowIdx = Blocks.IndexSafe(entry.col, entry.row)  -- 预测遮挡检查用索引
                local shadowed = (shadowIdx ~= nil and Blocks.PredictTable(Blocks.viewDim)[shadowIdx] ~= nil)
-- 只有当前仍然是空气、且没有被预测遮住的格子才需要通知模块删除
                if not shadowed and Blocks.At(entry.col, entry.row) == 0 then
                    out.cells[#out.cells + 1] = { col = entry.col, row = entry.row }
                end
                served = entry.seq  -- 跳过（已被重新放上方块 / 被预测遮住）也推进
            end
        end
    end)
    out.seq = served
    return out
end
-- 地表快照（群系模组用）
function Bridge.Surface(args)
    local out = {}
-- 快照给的是权威地表：盲视读取，本机未确认的放置预测不影响快照结果
-- （群系模块拿快照重算草皮，混入预测会在回滚后留下错的草皮判断）
    local previousBlind = Blocks.SetPredictBlind(true)  -- 进入盲视前的旧状态
    local okSurface, result = pcall(function()
    if Blocks.stride == nil or Blocks.stride < 1 then return out end
    if GridGrid.columns < 1 or GridGrid.rows < 1 then return out end
    local from = 0
    local count = Bridge.BATCH_COLUMNS
    if type(args) == "table" then
        from = tonumber(args.colFrom) or tonumber(args[1]) or 0
        count = tonumber(args.count) or tonumber(args[2]) or Bridge.BATCH_COLUMNS
    end
    local to = from + math.floor(count) - 1
    if from < 0 then from = 0 end
    if to > GridGrid.columns - 1 then to = GridGrid.columns - 1 end
    if to < from then return out end
    local rows = GridGrid.rows
    local skyStep = Terrain.Sample.skyStep or -1
    for col = from, to do
        local foundRow, blockType, layer = -1, 0, nil
        if skyStep < 0 then
-- 天空在 row 0 那一头：从 0 往下找第一块非空气
            for row = 0, rows - 1 do
                local t = Blocks.At(col, row)
                if t ~= 0 then
                    foundRow, blockType, layer = row, t, Blocks.LayerAt(col, row)
                    break
                end
            end
        else
            for row = rows - 1, 0, -1 do
                local t = Blocks.At(col, row)
                if t ~= 0 then
                    foundRow, blockType, layer = row, t, Blocks.LayerAt(col, row)
                    break
                end
            end
        end
        out[#out + 1] = { col = col, row = foundRow, type = blockType, layer = layer }
    end
    return out
    end)  -- pcall 包住快照主体 保证盲视状态必然恢复
    Blocks.SetPredictBlind(previousBlind)  -- 无论成败都恢复盲视状态
    if not okSurface then error(result) end
    return result
end
-- 增量放置：群系模组加的草皮/树苗/树，模块需要补画。
-- 返回 { seq = 最新序号, cells = { {col,row,type,layer}, ... } }
-- 条目带维度：只把目标维度的条目交给模块，其它维度的条目既不消费也不推游标
-- （旧协议在这里用权威表过滤，被过滤的格序号照样推进 → 该格永久丢失）。
function Bridge.Placed(args)
    local since = 0
    local dim = Blocks.viewDim or 0
    if type(args) == "table" then
        if type(args.seq) == "number" then since = args.seq end
        if args.dim ~= nil then dim = math.floor(tonumber(args.dim) or dim) end
    end
    local served = since  -- 本维度最后一条处理过的序号（单调推进，绝不回退）
    local out = { seq = served, cells = {}, epoch = Blocks.placedEpoch }
    out.dim = dim
    Blocks.WithViewDim(dim, function()
        local predicted = Blocks.PredictTable(dim)
        local entries = Blocks.PlacedSince(since)
        for i = 1, #entries do
            local entry = entries[i]
            if (entry.dim or 0) == dim then
-- ★ 只交"这一格现在仍然是这个方块"的条目（与 Removed 只交"现在仍然是
-- 空气"的口径对称）；序号照样推进 —— 权威状态已经翻篇，陈旧放置不值得
-- 回放。没有这条过滤的话，游标归零重放（中途加入 / 维度切换后游标重置）
-- 会把"曾经放过、后来被拆掉"的格子（传送门填充块、放后又挖的方块）重新
-- 喂给镜像，画成没有碰撞、等镜像自愈才消失的幽灵方块。
-- 例外：本机未确认的放置预测正遮着这一格 —— 预测不走权威表，靠这条日志
-- "秒显"，必须照常交给模块。
                local idx = Blocks.IndexSafe(entry.col, entry.row)
                local shadowed = (idx ~= nil and predicted[idx] ~= nil)
                if shadowed or Blocks.At(entry.col, entry.row) == entry.type then
                    out.cells[#out.cells + 1] = {
                        col = entry.col,
                        row = entry.row,
                        type = entry.type,
                        layer = entry.layer,
                    }
                end
                served = entry.seq
            end
        end
    end)
    out.seq = served
    return out
end
