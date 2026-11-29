-- restore：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.terrain_sampling -- 本机模块上下文
function Terrain.Sample.Run()  -- 扫一遍全图地形：块 -> 顶点 -> 相邻顶点之间的边 -> 格子标记 -> 方块
    if Terrain.Sample.done then return true end
    if Terrain.Sample.scanned then return false end
    if not __MCF_SCOPE.Config.SampleEnabled then return false end
    if not __MCF_SCOPE.GridGrid.IsReady() then return false end
    if type(GetBlockCount) ~= "function" then
        __MCF_SCOPE.Util.LogBoth("GetBlockCount unavailable, skipping terrain sampling", L"[MCF] 取不到 GetBlockCount，跳过地形采样")
        Terrain.Sample.done = true
        return false
    end
    local started = __MCF_SCOPE.Util.SafeCall("GetRealTime")
    local blockCount = __MCF_SCOPE.ReadNumber("GetBlockCount")
    local blocks, vertices, edges = 0, 0, 0
    local vertexList, dashList = {}, {}
    local seenPieces, seenVertex = {}, {}
    local segments, segSeen = {}, {}
    for block = 0, blockCount - 1 do
        local vertexCount = __MCF_SCOPE.ReadNumber("GetBlockVertexCount", block)
        if vertexCount >= 2 then
            blocks = blocks + 1
-- 先把顶点读完再连边，避免同一个点读两次
            local xs, ys, zs = {}, {}, {}
            for v = 0, vertexCount - 1 do
                local pos = __MCF_SCOPE.Util.SafeCall("GetBlockVertexPos", block, v)
                local x, y = __MCF_SCOPE.Util.XY(pos)
                if x ~= nil then
                    xs[v], ys[v] = x, y
                    zs[v] = 0
                    if type(pos) == "table" and __MCF_SCOPE.Util.IsFinite(pos.z) then zs[v] = pos.z end
                    vertices = vertices + 1
                end
            end
-- 环上相邻顶点连边，最后一根回到第一个顶点；公共边按坐标去重
            for v = 0, vertexCount - 1 do
                local nextIndex = (v + 1) % vertexCount
                local x1, y1 = xs[v], ys[v]
                local x2, y2 = xs[nextIndex], ys[nextIndex]
                if x1 ~= nil and x2 ~= nil then
                    edges = edges + 1
                    local segKey = __MCF_SCOPE.PieceKey(x1, y1, x2, y2)
                    if not segSeen[segKey] then
                        segSeen[segKey] = true
                        local segZ = ((zs[v] or 0) + (zs[nextIndex] or 0)) * 0.5
                        segments[#segments + 1] = { x1, y1, x2, y2, segZ }
                    end
                end
            end
        end
    end
-- 过滤：地形块的多边形还有封口的直边（天上/地下的长直线），只留贴地表的
    local kept, dropped = segments, 0
    if __MCF_SCOPE.Config.SurfaceOnly then
        kept, dropped = {}, 0
        for _, seg in ipairs(segments) do
            local isSurface = Terrain.Sample.IsSurfaceSegment(seg[1], seg[2], seg[3], seg[4], seg[5])
            if isSurface == nil then
                kept = segments
                dropped = 0
                break
            elseif isSurface then
                kept[#kept + 1] = seg
            else
                dropped = dropped + 1
            end
        end
        if #kept == 0 and #segments > 0 then
            kept = segments
            dropped = 0
            __MCF_SCOPE.Util.LogBoth("surface filter matched nothing, keeping all edges", L"[MCF] 地表过滤没有命中，保留全部边")
        end
    end
-- 逐条边切成"一格一段"，并收集地表顶点
    local edgeCells, pieces = 0, 0
    for _, seg in ipairs(kept) do
        Terrain.Sample.AddVertex(seg[1], seg[2], vertexList, seenVertex)
        Terrain.Sample.AddVertex(seg[3], seg[4], vertexList, seenVertex)
        local marked, made = Terrain.Sample.SegmentPieces(seg[1], seg[2], seg[3], seg[4],
            dashList, seenPieces)
        edgeCells = edgeCells + marked
        pieces = pieces + made
    end
-- 顶点所在格打标记
    local vertexCells = 0
    for _, point in ipairs(vertexList) do
        local col, row = __MCF_SCOPE.GridGrid.CellFromWorld(point[1], point[2])
        if col ~= nil then
            Terrain.Sample.SetCell(col, row, "vertex")
            vertexCells = vertexCells + 1
        end
    end
-- 以"最高的地形顶点"作为向下遍历的起点（需求）：
-- 天空方向由 ComputeSkyStep 判定，顶点行号取对应方向的最值。
-- 这样铺方块只从地形最高点往下走 MaxDepth 行，不再从地图底部/顶部空扫。
    local vertexMinRow, vertexMaxRow = nil, nil
    for _, point in ipairs(vertexList) do
        local _, row = __MCF_SCOPE.GridGrid.CellFromWorld(point[1], point[2])
        if row ~= nil then
            if vertexMinRow == nil or row < vertexMinRow then vertexMinRow = row end
            if vertexMaxRow == nil or row > vertexMaxRow then vertexMaxRow = row end
        end
    end
-- 扫描阶段结束，记下统计给 Finish 用
    Terrain.Sample.scan = {
        started = started,
        blocks = blocks,
        edges = #kept,
        totalEdges = edges,
        dropped = dropped,
        vertices = #vertexList,
        pieces = pieces,
        vertexCells = vertexCells,
        edgeCells = edgeCells,
    }
    Terrain.Sample.scanned = true
    Terrain.Sample.vertexList = vertexList
    Terrain.Sample.dashList = dashList
-- 顶点最高/最低行：PlaceBlocks 从这里开始往下铺
    local skyStep = __MCF_SCOPE.ComputeSkyStep(Terrain.Sample.cells)
    if vertexMinRow ~= nil then
        Terrain.Sample.topRow = (skyStep > 0) and vertexMaxRow or vertexMinRow
        Terrain.Sample.bottomRow = (skyStep > 0) and vertexMinRow or vertexMaxRow
    end
-- 延迟铺方块（开局投票流程）：
-- 扫描完先别铺 —— 这时原版地形还在，先把每列地面段缓存下来，
-- 然后删原版地形、等所有玩家投票选地形来源，再按结果铺方块。
-- （缓存在 Terrain.Source 里，铺的时候只认那张表，不再问引擎）
    if __MCF_SCOPE.Config.DeferFill == true and __MCF_SCOPE.Config.FillGround and __MCF_SCOPE.HasGroundQuery()
        and Terrain.Source ~= nil then
        if Terrain.Source.BeginCapture(Terrain.Sample.cells) then
            Terrain.Sample.deferred = true
            __MCF_SCOPE.Util.LogBoth("terrain filling deferred: caching per-column ground segments first", L"[MCF] 地形铺块延后: 先缓存每列地面段")
            return false
        end
    end
-- 分帧铺方块：Forts 的 Lua 没有 coroutine（游戏 log 里报过
-- "coroutine unavailable, terrain fill runs in one frame"），
-- 所以这里自己按列切分：每帧只铺 FillColumnsPerFrame 列。
    if __MCF_SCOPE.HasGroundQuery() and __MCF_SCOPE.Config.FillGround and __MCF_SCOPE.Config.StepGeneration ~= false then
        if Terrain.Sample.BeginFill(Terrain.Sample.cells) then
            __MCF_SCOPE.Util.LogBoth("terrain filling: frame-sliced mode", L"[MCF] 地形铺块: 分帧模式")
            return false
        end
    end
-- 全填充模式：铺方块跑进协程，物理帧里一列一列推进（加载界面要进度）
-- 引擎没有 coroutine 时退回一次性生成（Step 里还有一层兜底）
    local canCoroutine = type(coroutine) == "table" and type(coroutine.create) == "function"
    if __MCF_SCOPE.HasGroundQuery() and __MCF_SCOPE.Config.FillGround and canCoroutine then
        local cells = Terrain.Sample.cells
        Terrain.Sample.co = coroutine.create(function()
            return Terrain.Sample.PlaceBlocks(cells)
        end)
        __MCF_SCOPE.Util.LogBoth("terrain filling: coroutine mode", L"[MCF] 地形铺块: 协程模式")
        return false
    end
-- 兜底路径（引擎没有 IsPointInGround）：一次性铺完
    local grass, dirt, stone, deepslate, surfaceCells = Terrain.Sample.PlaceBlocks(Terrain.Sample.cells)
    Terrain.Sample.Finish(grass, dirt, stone, deepslate, surfaceCells)
    return true
end
-- 铺方块全部完成：写统计 + 日志 + 标记 done
function Terrain.Sample.Finish(grass, dirt, stone, deepslate, surfaceCells)
    local scan = Terrain.Sample.scan or {}
    local elapsed = 0
    local ended = __MCF_SCOPE.Util.SafeCall("GetRealTime")
    if __MCF_SCOPE.Util.IsFinite(scan.started) and __MCF_SCOPE.Util.IsFinite(ended) then
        elapsed = (ended - scan.started) * 1000
    end
    grass, dirt, stone, deepslate, surfaceCells = grass or 0, dirt or 0, stone or 0, deepslate or 0, surfaceCells or 0
    Terrain.Sample.done = true
    Terrain.Sample.co = nil
-- 做法：铺完方块后逐列取最上面那格草，看它上下的材质方向：
-- · 正常：草上方是空气、下方是实心（土 / 石）；
-- · 倒置：草上方是实心、下方是空气。
-- 按列计数，倒置列多于正常列才判失败 → 告警并重建一次（带闸门，绝不循环）。
-- 不拿"草块中位数 vs 地图中线"判：波形地形按 WaveBaseRatio(0.55) 放地表，
-- 地表本来就该在中线以下，那种判法会把正常地图误判成倒置。
    if __MCF_SCOPE.Config.SelfCheck == true then
        __MCF_SCOPE.RunSelfCheck()
    end
-- 洞形表是几十万条布尔、上下文里还挂着一批闭包：铺完立刻放掉，不占着内存等下一局
    Terrain.Sample.ctx = nil
    Terrain.Sample.caveMask = nil
    Terrain.Sample.stats = {
        blocks = scan.blocks or 0,
        vertices = scan.vertices or 0,
        edges = scan.edges or 0,
        dropped = scan.dropped or 0,
        pieces = scan.pieces or 0,
        vertex_cells = scan.vertexCells or 0,
        edge_cells = scan.edgeCells or 0,
        grass = grass,
        dirt = dirt,
        stone = stone,
        deepslate = deepslate,
        bedrock = Terrain.Sample.bedrockPlaced or 0,
        caves = Terrain.Sample.caveCarved or 0,
        surface_cells = surfaceCells,
        rock_depth = Terrain.Sample.rockDepth,
        sky_step = Terrain.Sample.skyStep,
        ms = elapsed,
    }
    __MCF_SCOPE.Util.LogBoth("terrain scan done: blocks=" .. tostring(scan.blocks or 0) .. " edges=" .. tostring(scan.edges or 0) .. "/" .. tostring(scan.totalEdges or 0) .. " dropped=" .. tostring(scan.dropped or 0) .. " vertices=" .. tostring(scan.vertices or 0) .. " pieces=" .. tostring(scan.pieces or 0) .. " cells=" .. tostring(Terrain.Sample.CellCount()) .. " grass=" .. tostring(grass) .. " dirt=" .. tostring(dirt) .. " stone=" .. tostring(stone) .. " caves=" .. tostring(Terrain.Sample.caveCarved or 0) .. " in " .. __MCF_SCOPE.Util.FmtInt(elapsed) .. " ms", L"[MCF] 地形扫描完成: 方块 ", scan.blocks or 0,
        L" 边 ", scan.edges or 0, L"/", scan.totalEdges or 0,
        L" (丢弃 ", scan.dropped or 0, L")",
        L" 顶点 ", scan.vertices or 0,
        L" 段 ", scan.pieces or 0,
        L" 格 ", Terrain.Sample.CellCount(),
        L" | 草 ", grass, L" 土 ", dirt, L" 石 ", stone,
        L" 深板岩 ", deepslate, L" 基岩 ", Terrain.Sample.bedrockPlaced or 0,
        L" 矿洞 ", Terrain.Sample.caveCarved or 0,
        L" | 天空步长 ", Terrain.Sample.skyStep,
        L" 岩深 ", __MCF_SCOPE.Util.Fmt(Terrain.Sample.rockDepth),
        L" 地表格 ", surfaceCells,
        L" | 耗时 ", __MCF_SCOPE.Util.FmtInt(elapsed), L" 毫秒")
end
-- 生成收尾自检：逐列看草块上下的材质方向，判断整图是否倒置
function __MCF_SCOPE.RunSelfCheck()
    local GridGrid = __MCF_SCOPE.GridGrid
    local rows = tonumber(GridGrid.rows) or 0
    if rows < 4 then return false end
    local skyStep = tonumber(Terrain.Sample.skyStep) or -1
    local values = {}
-- 每列最上面那一格草的行号：判"地形反了"要看每列自己的上下关系，光看中位数不够
    local grassRow = {}
-- 只统计地表草块：用方块注册表判断，避免把"树苗/草方块"混进去
    for col = 0, GridGrid.columns - 1 do
        for row = 0, rows - 1 do
            local t = Blocks.At(col, row)
            if t ~= 0 and Blocks.IsGrassType ~= nil and Blocks.IsGrassType(t) then
                grassRow[col] = row
                values[#values + 1] = row
                break  -- 每列只取最上面那一格草
            end
        end
    end
    local n = #values
    if n < 4 then return false end
    table.sort(values)
    local median
    if n % 2 == 1 then
        median = values[(n + 1) / 2]
    else
        median = (values[n / 2] + values[n / 2 + 1]) * 0.5
    end
-- 判"地形反了"不能用中线当基准：波形地形按 WaveBaseRatio(0.55) 放地表，
-- 地表行本来就该落在中线以下，拿中线判会把好图判成反的，还会白重建一次整图。
-- 改成看每列自身的方向：正常 = 草上方是空气、下方是实心；反了 = 上方实心、下方空气。
    local normal, flipped = 0, 0
    for col = 0, GridGrid.columns - 1 do
        local row = grassRow[col]
        if row ~= nil then
            local aboveAir, belowSolid = true, true
            for d = 1, 2 do
                local up = row - d
                if up >= 0 and Blocks.At(col, up) ~= 0 then aboveAir = false end
                local down = row + d
                if down <= rows - 1 and Blocks.At(col, down) == 0 then belowSolid = false end
            end
            if aboveAir and belowSolid then
                normal = normal + 1
            elseif (not aboveAir) and (not belowSolid) then
                flipped = flipped + 1
            end
        end
    end
    if flipped > normal then
        __MCF_SCOPE.Util.ErrorRate("gencheck",
            "self check FAILED: terrain looks inverted (flipped=" .. tostring(flipped)
            .. " normal=" .. tostring(normal) .. ", grass median=" .. __MCF_SCOPE.Util.Fmt(median)
            .. ", skyStep=" .. tostring(skyStep) .. ") -> rebuilding once")
-- 一次性重建闸门：同一局只允许触发一次，避免"重建 -> 重新生成 -> 又失败"的死循环
        if Terrain.Sample.selfCheckRebuilt ~= true then
            Terrain.Sample.selfCheckRebuilt = true
            if type(GridGrid.Rebuild) == "function" then
                __MCF_SCOPE.Util.ErrorRate("gencheckrb",
                    "triggering a single grid rebuild after a failed self check")
                GridGrid.Rebuild()
            end
        end
        return false
    end
    __MCF_SCOPE.Util.LogBoth(
        "terrain self check ok: grass median row " .. __MCF_SCOPE.Util.Fmt(median)
        .. " skyStep " .. tostring(skyStep)
        .. " normal=" .. tostring(normal) .. " flipped=" .. tostring(flipped),
        L"[MCF] 地形自检通过: 草块行中位数 ", __MCF_SCOPE.Util.Fmt(median),
        L", 天空步长 ", skyStep)
    return true
end
-- 分帧铺方块（Forts 没有 coroutine 的替代方案）
-- BeginFill(cells) 算好列范围、状态清零
-- FillStep(budget) 每次最多铺 budget 列，铺完调 Finish 收尾
-- 每一列都直接调 PlaceBlocks(cells, col)，铺法与一次性生成是同一份代码。
function Terrain.Sample.BeginFill(cells)
    if not __MCF_SCOPE.Config.BlocksFromTerrain then return false end
-- 草皮由群系模组注册；它没就绪时退化成"土块当地表"（见 PlaceBlocks），
-- 只有连土块都没有（基础方块注册都失败）才真的不铺。
    if Blocks.DefaultGrassId() == 0 and Blocks.IdOf("dirt") == 0 then return false end
    local sourceReady = (Terrain.Source ~= nil) and Terrain.Source.IsActive()
    if not ((__MCF_SCOPE.HasGroundQuery() or sourceReady) and __MCF_SCOPE.Config.FillGround) then return false end
-- 地形铺方块（缓存模组已移除，纯本机表）
    local margin = math.max(1, math.floor(__MCF_SCOPE.Config.ScanMargin or 4))
    local lo, hi = __MCF_SCOPE.GridGrid.columns - 1, 0
    for _, cell in pairs(cells) do
        if cell.col ~= nil then
            if cell.col < lo then lo = cell.col end
            if cell.col > hi then hi = cell.col end
        end
    end
    local minCol = 0
    local maxCol = __MCF_SCOPE.GridGrid.columns - 1
    if hi >= lo then
        minCol = math.max(0, lo - margin)
        maxCol = math.min(__MCF_SCOPE.GridGrid.columns - 1, hi + margin)
    end
    Terrain.Sample.fillState = {
        cells = cells,
        col = minCol,
        minCol = minCol,
        maxCol = maxCol,
        grass = 0, dirt = 0, stone = 0, deepslate = 0, bedrock = 0, surface = 0,
    }
    Terrain.Sample.fillTotal = maxCol - minCol + 1
    Terrain.Sample.fillDone = 0
-- 基岩 / 矿洞计数：分帧模式按列累加，这里先清零
    Terrain.Sample.bedrockPlaced = 0
    Terrain.Sample.caveCarved = 0
-- 矿洞洞形表按图缓存：换图 / 重铺时必须清空，否则会沿用上一张图的洞
    if Terrain.Sample.ResetCaveCache ~= nil then
        MCF_Invoke(Terrain.Sample.ResetCaveCache)
    end
-- 填充上下文（方块 id / 天空方向 / 池子 / 洞形表 / 岩层参数）整局只建一次：
-- 之后每列只是调一次 ctx.placeColumn，不再重跑那一段 prologue。
    Terrain.Sample.ctx = Terrain.Sample.BuildContext(cells)
-- 标记"真的开始铺方块了"：延迟流程靠它区分"等投票"和"正在铺"
    Terrain.Sample.fillStarted = true
    return true
end
function Terrain.Sample.FillStep(budget)
    local S = Terrain.Sample.fillState
    if S == nil then return true end
    local limit = math.floor(budget or 4)
    if limit < 1 then limit = 1 end
    local n = 0
    while S.col <= S.maxCol and n < limit do
        local grass, dirt, stone, deepslate, surface = Terrain.Sample.PlaceBlocks(S.cells, S.col)
        S.grass = S.grass + (grass or 0)
        S.dirt = S.dirt + (dirt or 0)
        S.stone = S.stone + (stone or 0)
        S.deepslate = S.deepslate + (deepslate or 0)
        S.surface = S.surface + (surface or 0)
-- 基岩数由 PlaceBlocks 自己累加在全局里，这里直接取总数给加载界面显示
        S.bedrock = Terrain.Sample.bedrockPlaced or 0
        S.col = S.col + 1
        n = n + 1
        Terrain.Sample.fillDone = S.col - S.minCol
    end
    if S.col > S.maxCol then
        Terrain.Sample.fillState = nil
-- 单列调用会把 rockDepth 算成"这一列"的值，这里按整图累计值重算一遍，
-- 矿物模块的深浅判断要靠它（否则分帧模式会误判地形太浅）
        local rockCells = (S.stone or 0) + (S.deepslate or 0)
        if (S.surface or 0) > 0 then
            Terrain.Sample.rockDepth = rockCells / S.surface
        else
            Terrain.Sample.rockDepth = 0
        end
        Terrain.Sample.Finish(S.grass, S.dirt, S.stone, S.deepslate, S.surface)
        return true
    end
    return false
end
-- 分帧推进：每次最多铺 budget 列，返回 true = 全部铺完
function Terrain.Sample.Step(budget)
-- 延迟流程还没轮到铺方块（正在缓存地面段或等投票）：
-- 这里必须直接返回，否则下面的兜底分支会立刻一次性铺完。
    if Terrain.Sample.deferred and not Terrain.Sample.fillStarted then return false end
-- 分帧铺方块（没有 coroutine 时的主路径）
    if Terrain.Sample.fillState ~= nil then
        return Terrain.Sample.FillStep(budget)
    end
    local co = Terrain.Sample.co
    if co == nil then
-- 没有协程（引擎不支持 coroutine，或初始化失败）：退回一次性生成，
-- 不能一直卡在 0% 那儿 —— 宁可卡一帧也要把方块铺出来
        if Terrain.Sample.done then return true end
        __MCF_SCOPE.Util.LogBoth("no coroutine, terrain filling completes in one frame", L"[MCF] 没有协程，地形铺建立刻一帧内完成")
        local grass, dirt, stone, deepslate, surfaceCells =
            Terrain.Sample.PlaceBlocks(Terrain.Sample.cells)
        Terrain.Sample.Finish(grass, dirt, stone, deepslate, surfaceCells)
        return true
    end
    local steps = math.max(1, math.floor(budget or 4))
    for _ = 1, steps do
        if coroutine.status(co) == "dead" then break end
        local packed = { coroutine.resume(co) }
        if not packed[1] then
-- 协程里出错：退回一次性生成，别让加载界面永远停在 0%
            __MCF_SCOPE.Util.LogBoth("terrain filling coroutine failed, finishing in one frame: " .. tostring(packed[2]), L"[MCF] 地形铺协程出错，改为一帧内完成: ", tostring(packed[2]))
            Terrain.Sample.co = nil
            local grass, dirt, stone, deepslate, surfaceCells =
                Terrain.Sample.PlaceBlocks(Terrain.Sample.cells)
            Terrain.Sample.Finish(grass, dirt, stone, deepslate, surfaceCells)
            return true
        end
-- 协程刚跑完：resume 的返回值就是 PlaceBlocks 的五个计数
        if coroutine.status(co) == "dead" then
            Terrain.Sample.Finish(packed[2], packed[3], packed[4], packed[5], packed[6])
            return true
        end
    end
    return false
end
-- 铺方块进度 0~1
function Terrain.Sample.FillProgress()
    local total = Terrain.Sample.fillTotal
    if not __MCF_SCOPE.Util.IsFinite(total) or total <= 0 then return 0 end
    return __MCF_SCOPE.Util.Clamp(Terrain.Sample.fillDone / total, 0, 1)
end
-- 重置，下一局重新扫
function Terrain.Sample.Reset()
    -- 噪声缓存跟着作废：噪声值来自引擎随机流，换局必须重新抽取
    Terrain.Sample.NoiseCache = {}
    Terrain.Sample.done = false
    Terrain.Sample.scanned = false
    Terrain.Sample.co = nil
    Terrain.Sample.deferred = false
    Terrain.Sample.fillStarted = false
    Terrain.Sample.fillState = nil
    Terrain.Sample.fillMinCol = nil
    Terrain.Sample.fillMaxCol = nil
    Terrain.Sample.fillDone = 0
    Terrain.Sample.fillTotal = 0
    Terrain.Sample.scan = nil
    Terrain.Sample.rockDepth = 0
    Terrain.Sample.bedrockPlaced = 0
    Terrain.Sample.caveCarved = 0
-- 矿洞缓存跟着地形一起作废
    if Terrain.Sample.ResetCaveCache ~= nil then
        MCF_Invoke(Terrain.Sample.ResetCaveCache)
    end
    Terrain.Sample.stats = nil
    Terrain.Sample.cells = {}
    Terrain.Sample.vertexList = {}
    Terrain.Sample.dashList = {}
-- 地面段缓存也要清：上一局的原版地形不能留给下一局用
    if Terrain.Source ~= nil and Terrain.Source.Reset ~= nil then
        Terrain.Source.Reset()
    end
end
