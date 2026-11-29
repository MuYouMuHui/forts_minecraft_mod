-- ore/generate.lua —— 矿物生成（重写）
Ore.Generate = {}
Ore.Generate.done = false
Ore.Generate.stats = {}
Ore.Generate.co = nil
Ore.Generate.seedDone = 0
Ore.Generate.seedTotal = 0
local Config = Ore.config
local GridGrid = Grid.Grid
local Util = Grid.Utils
-- 随机源（项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
-- 全部走 Ore.Rand01：同一 (col,row,salt) 键第一次查询时从引擎共享随机流
-- GetRandomFloat 抽一次，之后同键命中缓存 —— "同键同值"的生成语义不变：
-- · 矿脉尺寸 / 抖动 / 旋转的键在生成协程里只查询一次，直接取当次抽取值；
-- · 生成协程由共同物理帧按同一预算驱动，各端访问同一批键的顺序一致
--   → 抽取次序一致 → 各端同值；中途加入的端由引擎按 world dump 的随机流
--   记录回放，同样一致。
-- Ore.salt（每局由投票拆出来的矿物种子）保留为缓存键的组成部分：
-- 换局换盐后旧键不会串缓存；值本身由引擎随机流提供，盐不再参与计算。
Ore.salt = 0
function Ore.SetSalt(value)
    local v = tonumber(value)
    if v == nil or v ~= v then v = 0 end
    Ore.salt = math.floor(v) % 2147483647
end
local oreNoiseCache = {}
-- 0~1 的确定性随机：同一 (col,row,salt,全局盐) 键在任何机器上结果相同
function Ore.Rand01(col, row, salt)
    local key = tostring(col) .. "#" .. tostring(row) .. "#" .. tostring(salt)
        .. "#" .. tostring(Ore.salt)
    local v = oreNoiseCache[key]
    if v ~= nil then return v end
    v = 0.5
    if type(GetRandomFloat) == "function" then
        local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf ore noise")
        if ok and type(value) == "number" and value == value then v = value end
    end
    oreNoiseCache[key] = v
    return v
end
-- 0~(n-1) 的整数
local function IntRange(col, row, salt, n)
    if n <= 1 then return 0 end
    local v = math.floor(Ore.Rand01(col, row, salt) * n)
    if v >= n then v = n - 1 end
    if v < 0 then v = 0 end
    return v
end
-- 量地形
-- 整张图的方块快照：Blocks.Each 一次读进来，之后量列/找宿主都查这张表，
-- 不再一格一格问引擎（引擎调用比查 Lua 表贵得多）。
local mapType, mapRows, mapCols = nil, 0, 0
local mapCount = 0
-- 失败原因计数：脉长被地形卡住时，一眼能看出卡在哪一步
-- （failTouch 保留字段位是为了日志格式不变；护城河去掉后它恒为 0）
local failNoHost, failTouch, failPlace = 0, 0, 0
-- 长不到 MinKeepRatio 而被整条撤销的脉数
local failSmall = 0
local function LoadMap()
    mapRows = math.max(1, math.floor(GridGrid.rows))
    mapCols = math.max(1, math.floor(GridGrid.columns))
    mapType = {}
    mapCount = 0
    Blocks.Each(function(col, row, blockType)
        local c = math.floor(col)
        local r = math.floor(row)
        if c >= 0 and c < mapCols and r >= 0 and r < mapRows then
            mapType[c * mapRows + r] = blockType
            mapCount = mapCount + 1
        end
    end)
-- 一格都没读到：说明方块层还没同步布局，这一帧先别挖洞
    return mapCount > 0
end
local function MapAt(col, row)
    if col < 0 or col >= mapCols or row < 0 or row >= mapRows then return 0 end
    return mapType[col * mapRows + row] or 0
end
-- 一列的地表行号：优先找草皮，没有草皮就取最上面那格实体
local function SurfaceOf(col)
    local topSolid
    for row = 0, mapRows - 1 do
        local t = MapAt(col, row)
        if t ~= 0 then
            if topSolid == nil then topSolid = row end
            if Blocks.IsGrassType(t) then return row end
        end
    end
    return topSolid
end
-- 量一列：石头带 / 深板岩带各是第几行到第几行
local function ScanColumn(col, top, ids, groundStep, maxDepth)
    local info = {
        col = col, top = top,
        stone = 0, deep = 0,
    }
    local seen = false
    for step = 1, maxDepth do
        local row = top + groundStep * step
        if row < 0 or row >= mapRows then break end
        local t = MapAt(col, row)
-- 空气（洞穴、坑）直接跳过继续往下量：不能因为中间有个洞
-- 就把下面整段深板岩当成"不存在"，否则矿会全挤在洞口以上。
        if t ~= 0 then
            seen = true
            if t == ids.bedrock then
                if info.bedrockTop == nil then info.bedrockTop = row end
                break
            elseif Blocks.IsGrassType(t) then
-- 浮空岛掉下来的草皮，不当岩层也不断列
            elseif t == ids.stone then
                info.stone = info.stone + 1
                if info.stoneTop == nil then info.stoneTop = row end
                info.stoneBottom = row
            elseif t == ids.deep or t == ids.deepTop then
                info.deep = info.deep + 1
                if info.deepTop == nil then info.deepTop = row end
                info.deepBottom = row
            end
        end
    end
    return info
end
-- 铺一条矿脉
-- 八个方向（上下左右 + 斜角），团块才自然
local DIRS = {
    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
}
-- 在 (col,row) 附近长一团 kind 矿，返回铺了几格
-- useDeep 只用来决定"起点落在哪个岩层"，一旦开始长，矿脉就可以跨过
-- 石头/深板岩的分界线：每一格按它自己所在的岩层选浅层还是深板岩变体。
-- 这是蜂窝状碎点的第二大来源。
local function GrowBlob(kind, stream, index, col, row, useDeep, ids, clearance)
    local size = kind.veinMin
    if kind.veinMax > kind.veinMin then
        local roll = Ore.Rand01(stream, index, 7)
        size = kind.veinMin + math.floor(roll * roll * (kind.veinMax - kind.veinMin + 1))
        if size > kind.veinMax then size = kind.veinMax end
    end
    local shallowId = kind.shallow.id
    local deepId = kind.deep.id
    local deepOnly = kind.deepOnly == true
-- 这一格能长吗？能的话该放哪个变体？
-- 返回 (blockId, 原类型)；长不了返回 nil
    local function VariantAt(c, r)
        local t = MapAt(c, r)
        if t == ids.stone then
            if deepOnly then return nil end
            return shallowId, t
        end
        if t == ids.deep or t == ids.deepTop then
            return deepId, t
        end
-- 快照和引擎对不上时（例如这一格根本没进快照），问一次引擎再定
        if Blocks.IdAt ~= nil then
            local real = Blocks.IdAt(c, r)
            if real == ids.stone then
                if deepOnly then return nil end
                mapType[c * mapRows + r] = real
                return shallowId, real
            end
            if real == ids.deep or real == ids.deepTop then
                mapType[c * mapRows + r] = real
                return deepId, real
            end
        end
        return nil
    end
    local cells = {}
    local placed = 0
    local function try(c, r)
        if not GridGrid.InRange(c, r) then failNoHost = failNoHost + 1 return false end
-- 矿脉可以跨岩层、跨列生长，所以基岩净距必须按【这一格】查，
-- 不能拿起点那一列的基岩位置去卡别的列。
        if clearance > 0 then
            for d = 1, clearance do
                local below = MapAt(c, r + d)
                if below == ids.bedrock then failNoHost = failNoHost + 1 return false end
            end
        end
        local blockId, original = VariantAt(c, r)
        if blockId == nil then failNoHost = failNoHost + 1 return false end
-- 第 4 个参数是"生成时所在的岩层"：矿物透视（N 键）在暗处要按这个值
-- 透视就把深板岩里的矿统统盖成了石头 —— 看着像石头里长了矿。
-- 按【这一格原本是什么】决定，因为矿脉可以跨岩层生长。
        local blockLayer = (original == ids.deep or original == ids.deepTop)
            and "deepslate" or "stone"
        if Blocks.Place(c, r, blockId, blockLayer) == false then failPlace = failPlace + 1 return false end
        mapType[c * mapRows + r] = blockId
-- 记下原类型，长不成团的时候要按原样还原
        cells[#cells + 1] = { c, r, original }
        placed = placed + 1
        return true
    end
-- 起点：先按算出来的位置试，不行就在上下左右挪几格找个宿主
    if not try(col, row) then
        local found = false
        for d = 1, 4 do
            if try(col, row + d) or try(col, row - d)
                or try(col + d, row) or try(col - d, row) then
                found = true
                break
            end
        end
        if not found then return 0 end
    end
-- 长成团：广度优先扩张（BFS）
    local queue = { { col, row } }
    local qhead = 1
-- 每格最多 8 个邻居，留 3 倍余量足够把一个团填满
    local maxTries = size * 8 * 3
    local tries = 0
    while placed < size and qhead <= #queue and tries < maxTries do
        local cur = queue[qhead]
        qhead = qhead + 1
        local cc, cr = cur[1], cur[2]
-- 邻居顺序每次随机起点，避免所有脉都朝同一个方向长成方块
        local startDir = 1 + IntRange(stream, index * 17 + cc, 23, #DIRS)
        for k = 0, #DIRS - 1 do
            if placed >= size then break end
            tries = tries + 1
            local dir = DIRS[1 + ((startDir - 1 + k) % #DIRS)]
            local nc, nr = cc + dir[1], cr + dir[2]
            if try(nc, nr) then
-- 新格子排进队尾，下一层再从它四周扩张
                queue[#queue + 1] = { nc, nr }
            end
        end
    end
-- 碎点撤销：只铺了寥寥几格的脉是画面里最刺眼的噪点。
-- 宁可不生成，也不要在地图上撒一格一格的孤点。
    local keep = math.max(1, math.floor(kind.veinMin * (Config.MinKeepRatio or 0.5)))
    if placed > 0 and placed < keep then
        for i = 1, #cells do
            local cell = cells[i]
-- 还原时同样要带上原岩层，否则这几格的 layer 会丢，
-- 透视时会退化成按石头处理
            local restoreLayer = (cell[3] == ids.deep or cell[3] == ids.deepTop)
                and "deepslate" or "stone"
            Blocks.Place(cell[1], cell[2], cell[3], restoreLayer)
            mapType[cell[1] * mapRows + cell[2]] = cell[3]
        end
        failSmall = failSmall + 1
        return 0
    end
    return placed
end
-- 按厚度加权的层列表
local function BuildLayer(cols, topKey, bottomKey)
    local layer = { cols = {}, cum = {}, total = 0, any = false, topKey = topKey, bottomKey = bottomKey }
    local acc = 0
    local minTop, maxBottom
    for col = 0, GridGrid.columns - 1 do
        local info = cols[col]
        if info ~= nil then
            local top, bottom = info[topKey], info[bottomKey]
            if top ~= nil and bottom ~= nil and bottom >= top then
                local thick = bottom - top + 1
                acc = acc + thick
                layer.cols[#layer.cols + 1] = col
                layer.cum[#layer.cum + 1] = acc
                if minTop == nil or top < minTop then minTop = top end
                if maxBottom == nil or bottom > maxBottom then maxBottom = bottom end
            end
        end
    end
    layer.total = acc
    layer.any = acc > 0
    layer.minTop = minTop
    layer.maxBottom = maxBottom
-- 按【绝对行号】统计每行有多少格属于这一层 —— 体积轴用行优先排列，
-- 这样等间距采样出来的脉是"从上往下一层层走"的，垂直方向天然均匀。
-- 如果按列优先排，脉会在同一列里上下跳，换列时又跳一次，
-- 垂直方向就会出现一段一段的空白（这就是之前的 4 行空窗）。
    if minTop ~= nil then
        local rows = maxBottom - minTop + 1
        layer.rowCells = {}
        layer.rowCum = {}
        for r = 1, rows do
            layer.rowCells[r] = 0
        end
        for i = 1, #layer.cols do
            local info = cols[layer.cols[i]]
            local top, bottom = info[topKey], info[bottomKey]
            for r = top, bottom do
                local idx = r - minTop + 1
                if idx >= 1 and idx <= rows then
                    layer.rowCells[idx] = layer.rowCells[idx] + 1
                end
            end
        end
        local run = 0
        for r = 1, rows do
            run = run + layer.rowCells[r]
            layer.rowCum[r] = run
        end
    end
    return layer
end
-- 按体积均匀采样（这就是"按厚度平均分布"）
local function SampleLayer(layer, cols, u)
    if not layer.any or layer.rowCum == nil then return nil end
    if u < 0 then u = 0 end
    if u >= 1 then u = 1 - 1e-9 end
    local target = u * layer.total
    local rows = #layer.rowCum
-- 二分：找第一个 rowCum > target 的行
    local i, j = 1, rows
    while i < j do
        local mid = math.floor((i + j) * 0.5)
        if layer.rowCum[mid] <= target then i = mid + 1 else j = mid end
    end
    local before = 0
    if i > 1 then before = layer.rowCum[i - 1] end
    local row = layer.minTop + i - 1
-- 这一行里的第几列（off 是 0 起的序号）
    local off = math.floor(target - before)
    local k = 0
    for c = 0, GridGrid.columns - 1 do
        local info = cols[c]
        if info ~= nil then
            local top = info[layer.topKey]
            local bottom = info[layer.bottomKey]
            if top ~= nil and bottom ~= nil and row >= top and row <= bottom then
                if k == off then return c, row end
                k = k + 1
            end
        end
    end
-- 越界兜底：返回这一行里最后一个符合的列
    for c = GridGrid.columns - 1, 0, -1 do
        local info = cols[c]
        if info ~= nil then
            local top = info[layer.topKey]
            local bottom = info[layer.bottomKey]
            if top ~= nil and bottom ~= nil and row >= top and row <= bottom then
                return c, row
            end
        end
    end
    return nil
end
-- 给一种矿挑一个起点并长一团；返回铺了几格
-- job 里已经定好"这条脉属于哪一层、在这一层里排第几条"（见 Run 里的分层配额），
-- 这里只负责把它换算成体积轴上的位置，再长成团。
local function PlaceVein(job, cols, layers, ids)
    local kind = job.kind
    local stream, index = job.stream, job.index
    local layerName = job.layer
    local layer = layers[layerName]
    if layer == nil or not layer.any then
-- 这一层根本没格子（陡坡图），退回另一层
        layerName = (layerName == "deep") and "stone" or "deep"
        layer = layers[layerName]
        if layer == nil or not layer.any then return 0, nil end
    end
    local n = job.total or 1
    if n < 1 then n = 1 end
-- 体积轴上的位置：把 n 条脉等间距钉在 (0,1) 上。
-- jitter 只用来打散"完全等距"的机械感，幅度压得很小，
-- 不会破坏均匀性（0.6 格脉距以内）。
    local jitter = Ore.Rand01(stream, index, 1)
    local u = ((index - 1 + 0.5) + (jitter - 0.5) * 0.6) / n
-- 整体旋转：让"整条矿脉梯子"沿体积轴平移一个随种子变化的量。
-- 只挪 0.16 行（层厚 48 行）——深度几乎不变，只是左右洗牌，玩家看到
-- 的就是"矿总在同一个位置"。旋转后脉与脉仍严格等距（不会重新出现
-- 空窗），但整批脉的深度每局都会换一遍。
    local spin = Ore.Rand01(stream, 0, 977)  -- stream 已含矿种，每种矿转得不一样
    u = (u + spin) % 1.0
    if u < 0 then u = u + 1 end
    if u >= 1 then u = 1 - 1e-9 end
-- bias：越大越贴这一层的底部（红石/青金石本来就该在深处）。
-- 注意顺序：先旋转，再压深度。
    local gamma = 1 / (1 + math.max(0, kind.bias or 0))
    u = u ^ gamma
    local col, row = SampleLayer(layer, cols, u)
    if col == nil then return 0, nil end
    local info = cols[col]
    if info == nil then return 0, nil end
    local useDeep = (layerName == "deep")
-- 基岩净距：脉跨层生长时每格都要守住
    local clearance = math.floor(Config.BedrockClearance) + (kind.clearance or 0)
    if info.bedrockTop ~= nil then
        local limit = info.bedrockTop - 1 - clearance
        if row > limit then row = limit end
    end
    local bottom = info[layer.bottomKey]
    if bottom ~= nil and row > bottom then row = bottom end
    if row < 0 then return 0, nil end
    local placed = GrowBlob(kind, stream, index, col, row, useDeep, ids, clearance)
    return placed, info
end
-- 主流程
function Ore.Generate.Run()
    if Ore.Generate.done then return true end
    if not Config.Enabled then
        Ore.Generate.done = true
        Util.Log("ore: generation disabled by config")
        return false
    end
-- ★ 空岛（起床战争）不长矿脉：岛体只有 5~8 格厚，一条矿脉就能把浮岛掏空，
-- 而且床战的矿物必须来自岛屿发生器（铁 / 金 / 钻 / 绿宝石），不能靠挖。
-- ★ 必须置 done：api/03_restore.lua 的流水线在等这个阶段结束，不置位会一直卡住。
-- ★ 判定放在"地形已经采样完"之后：岛屿数量 / 地形风格是投票结算后才定的，
-- 太早问会拿到上一局的模式，可能把这一局的矿误关掉。
    if not Terrain.Sample.done then return false end
    if Terrain.Source ~= nil and type(Terrain.Source.IsSky) == "function" then
        local okSky, isSky = pcall(Terrain.Source.IsSky)
        if okSky and isSky == true then
            Ore.Generate.done = true
            Util.Log("ore: sky island mode skipped")
            return false
        end
    end
    if not GridGrid.IsReady() then return false end
    local stoneId = Blocks.IdOf("stone")
    local deepslateId = Blocks.IdOf("deepslate")
    local deepslateTopId = Blocks.IdOf("deepslate_top")
    local bedrockId = Blocks.IdOf("bedrock")
    if stoneId == 0 or deepslateId == 0 then
-- 方块还没注册好，下一帧再试
        return false
    end
    if Ore.Count() == 0 then
        Ore.Generate.done = true
        return false
    end
    local started = Util.SafeCall("GetRealTime")
    local skyStep = Terrain.Sample.skyStep
    if not Util.IsFinite(skyStep) or skyStep == 0 then skyStep = -1 end
    local groundStep = -skyStep
    local ids = {
        stone = stoneId,
        deep = deepslateId,
        deepTop = deepslateTopId,
        bedrock = bedrockId,
    }
    local probeDepth = math.floor(Config.ProbeDepth or 96)
    if probeDepth < 8 then probeDepth = 8 end
-- 0) 先把整张图读成快照，后面量列、找宿主都查这张表
    if not LoadMap() then
        Ore.Generate.mapTries = (Ore.Generate.mapTries or 0) + 1
        if Ore.Generate.mapTries < 120 then return false end
        Ore.Generate.done = true
        Util.Log("ore: block map empty, generation skipped")
        return false
    end
-- 1) 量每一列
    local cols = {}
    local stoneCells, deepCells, depthSum, depthCols = 0, 0, 0, 0
    for col = 0, GridGrid.columns - 1 do
        local top = SurfaceOf(col)
        if top ~= nil then
            local info = ScanColumn(col, top, ids, groundStep, probeDepth)
            if info.stone > 0 or info.deep > 0 then
                cols[col] = info
                stoneCells = stoneCells + info.stone
                deepCells = deepCells + info.deep
                depthSum = depthSum + info.stone + info.deep
                depthCols = depthCols + 1
            end
        end
    end
    local rockCells = stoneCells + deepCells
    if rockCells <= 0 then
        Ore.Generate.done = true
        Util.Log("ore: no rock layer found, skipped")
        return false
    end
-- 1b) 按体积建两张"体积轴"（石头层 / 深板岩层）
-- 这就是自适应：厚的地方格子多、分到的脉也多，每一格被选中的概率相同，
-- 所以深板岩再厚也不会出现空窗，再薄也不会被挤爆。
    local layers = {
        stone = BuildLayer(cols, "stoneTop", "stoneBottom"),
        deep = BuildLayer(cols, "deepTop", "deepBottom"),
    }
    Util.Log(string.format(
        "ore layers: stone cols=%d cells=%d range=%s..%s | deep cols=%d cells=%d range=%s..%s",
        #layers.stone.cols, layers.stone.total,
        tostring(layers.stone.minTop), tostring(layers.stone.maxBottom),
        #layers.deep.cols, layers.deep.total,
        tostring(layers.deep.minTop), tostring(layers.deep.maxBottom)))
-- 2) 算密度：岩层薄的小图加密一点
    local rockDepth = depthSum / math.max(1, depthCols)
    local boost = 1.0
    if rockDepth < (Config.ShallowRockDepth or 24) then
        boost = math.max(1, tonumber(Config.ShallowBoost) or 1)
    end
    local scale = tonumber(Config.DensityScale) or 1
    local minVeins = math.max(1, math.floor(Config.MinVeins or 1))
-- 2b) 小图补偿：小地图的岩层总格数少，按百分比算出来的矿块绝对值太小
-- （40x48 的图只有 1000 多格岩层，10% 才 100 多块，一局挖两下就没了）。
-- 这里按"整张图的岩层总格数"补一个下限：
-- rockCells 越少，补得越多，但最多补到 SmallMapMaxBoost 倍。
-- 只对小图生效，大地图 boost 仍然是 1。
    local smallBoost = 1.0
    local smallTarget = tonumber(Config.SmallMapCells) or 0
    local smallMax = tonumber(Config.SmallMapMaxBoost) or 1
    if smallTarget > 0 and smallMax > 1 and rockCells < smallTarget then
        smallBoost = smallTarget / math.max(1, rockCells)
        if smallBoost > smallMax then smallBoost = smallMax end
        if smallBoost < 1 then smallBoost = 1 end
    end
    boost = boost * smallBoost
-- 总量封顶：按体积算出这张图最多能变成矿多少格，超了就按比例压回去。
-- 没有这一步时 DensityScale = 20 会算出"要铺 47% 的岩层"，岩层装不下，
-- 剩下的全靠挪几格硬塞，整片矿连成一块、只剩零星石柱（蜂窝）。
    local maxFill = tonumber(Config.MaxFillPercent) or 0
    if maxFill > 0 then
-- 小图的岩石格本来就少，同样的封顶百分比看起来会更"挤"
-- （周围全是矿、石头没几块）。小图单独再压一点。
        local smallFill = tonumber(Config.SmallMapFillPercent) or 0
        if smallFill > 0 and smallFill < maxFill and rockCells < (smallTarget > 0 and smallTarget or 0) then
            maxFill = smallFill
        end
        local requested = 0
        for _, kind in ipairs(Ore.registry) do
            requested = requested + math.max(0, tonumber(kind.share) or 0)
        end
        requested = rockCells * requested / 100 * scale * boost
        local capacity = rockCells * maxFill / 100
        if requested > capacity and requested > 0 then
            scale = scale * capacity / requested
        end
    end
-- 3) 把每条脉摊成一个 job，并且【先定好它是浅层还是深层、在这层里排第几】
-- 只有在生成 job 时就知道"这一层总共有几条脉"，才能把脉等间距钉在
-- 那样无法保证每层的配额比例，空窗就是从这儿来的。
    local jobs = {}
    local kindBudget, kindPlaced = {}, {}
    local stoneLayer, deepLayer = layers.stone, layers.deep
    for kIndex, kind in ipairs(Ore.registry) do
        local share = math.max(0, tonumber(kind.share) or 0)
        local target = rockCells * share / 100 * scale * boost
        local avg = (kind.veinMin + kind.veinMax) / 2
-- GrowBlob 抽大小用的是平方分布（越小的脉越多），期望值在 1/3 处，
-- 按 (min+max)/2 算脉数会系统性高估，补足那一步就会疯狂补单格。
        avg = kind.veinMin + (kind.veinMax - kind.veinMin + 1) / 3
        local count = math.floor(target / math.max(0.5, avg) + 0.5)
-- 每种矿自己的最少脉数：登记表 minVeins 优先，
-- 没登记的矿种退回全局 Config.MinVeins
        local kindMin = math.floor(tonumber(kind.minVeins) or 0)
        if kindMin < 1 then kindMin = minVeins end
        if count < kindMin then count = kindMin end
        kindBudget[kIndex] = math.max(count, math.floor(target + 0.5))
        kindPlaced[kIndex] = 0
        local deepShare
        if kind.deepOnly or not stoneLayer.any then
            deepShare = 1
        elseif not deepLayer.any then
            deepShare = 0
        else
            local total = stoneLayer.total + deepLayer.total
            deepShare = (total > 0) and (deepLayer.total / total) or 0.5
            if kind.depthPref == "shallow" then
-- 石头层偏好：常见矿（煤/铜/铁）主要长在石头层。
-- 玩家在浅层挖矿还是觉得稀。
-- 现在按 Config.ShallowPreference（默认 0.5）压深层配额：
-- 深板岩通常占 60%+ 体积，乘以 0.5 后深层只拿约 30%，
-- 石头层拿 70%，浅层明显变富。
-- 稀有矿不填 depthPref，仍然两层按体积均分。
                local pref = tonumber(Config.ShallowPreference) or 0.5
                if pref < 0.05 then pref = 0.05 end
                if pref > 1 then pref = 1 end
                deepShare = deepShare * pref
            elseif kind.depthPref == "deep" then
                deepShare = math.min(0.97, deepShare * 1.15)
            end
        end
        local deepCount = math.floor(count * deepShare + 0.5)
        if deepCount > count then deepCount = count end
        if deepCount < 0 then deepCount = 0 end
        local stoneCount = count - deepCount
        local stream = kIndex * 101
        for i = 1, deepCount do
            jobs[#jobs + 1] = { kind = kind, stream = stream, index = i, total = deepCount,
                                layer = "deep", kindIndex = kIndex }
        end
        for i = 1, stoneCount do
            jobs[#jobs + 1] = { kind = kind, stream = stream, index = i, total = stoneCount,
                                layer = "stone", kindIndex = kIndex }
        end
    end
    Ore.Generate.seedTotal = #jobs
    Ore.Generate.seedDone = 0
-- 4) 逐条长
    failNoHost, failTouch, failPlace, failSmall = 0, 0, 0, 0
    local veins, oreBlocks, misses = 0, 0, 0
    for j, job in ipairs(jobs) do
        local placed = PlaceVein(job, cols, layers, ids)
        if placed > 0 then
            veins = veins + 1
            oreBlocks = oreBlocks + placed
            kindPlaced[job.kindIndex] = (kindPlaced[job.kindIndex] or 0) + placed
        else
            misses = misses + 1
        end
        Ore.Generate.seedDone = j
        if Ore.Generate.co ~= nil then coroutine.yield() end
    end
-- 4b) 不再补单格：单格铺出来是碎点，看着像随机噪点。
-- 长不满的脉在 GrowBlob 里换起点续着长，长不到 MinKeepRatio 的整条撤销。
    local scatter, scatterMiss = 0, 0
-- 5) 真实统计：扫一遍方块，按 id 数名字、左右半图、深度
    local byName = {}
    local bandHelper = { 0, 0, 0, 0 }
    local deepest = 0
    local halfCols = math.floor(GridGrid.columns * 0.5)
    local deepL, deepR, oreL, oreR, diaL, diaR = 0, 0, 0, 0, 0, 0
    local diamondShallow = Blocks.IdOf("diamond_ore")
    local diamondDeep = Blocks.IdOf("deepslate_diamond_ore")
-- 方块 id -> 名字，扫图时别每次翻一遍 8 条登记
    local idToName = {}
    for _, entry in ipairs(Ore.registry) do
        idToName[entry.shallow.id] = entry.shallow.name
        idToName[entry.deep.id] = entry.deep.name
    end
    local topByCol = {}
    for col, info in pairs(cols) do topByCol[col] = info.top end
    Blocks.Each(function(col, row, blockType)
        local left = col < halfCols
        if blockType == deepslateId or blockType == deepslateTopId then
            if left then deepL = deepL + 1 else deepR = deepR + 1 end
        end
        if Ore.isOreId[blockType] == true then
            if left then oreL = oreL + 1 else oreR = oreR + 1 end
            local name = idToName[blockType]
            if name ~= nil then
                byName[name] = (byName[name] or 0) + 1
            end
            local top = topByCol[col]
            if top ~= nil then
                local depth = math.abs(row - top)
                if depth > deepest then deepest = depth end
                if depth >= 21 then bandHelper[4] = bandHelper[4] + 1
                elseif depth >= 11 then bandHelper[3] = bandHelper[3] + 1
                elseif depth >= 6 then bandHelper[2] = bandHelper[2] + 1
                else bandHelper[1] = bandHelper[1] + 1 end
            end
        end
        if blockType == diamondShallow or blockType == diamondDeep then
            if left then diaL = diaL + 1 else diaR = diaR + 1 end
        end
    end)
    local elapsed = 0
    local ended = Util.SafeCall("GetRealTime")
    if Util.IsFinite(started) and Util.IsFinite(ended) then
        elapsed = math.floor((ended - started) * 1000)
    end
    local parts = {}
    for name, count in pairs(byName) do parts[#parts + 1] = name .. "=" .. count end
    table.sort(parts)
    Ore.Generate.done = true
    Ore.Generate.stats = {
        veins = veins,
        blocks = oreBlocks,
        deepest = deepest,
        salvaged = 0,
        misses = misses,
        scatter = scatter,
        scatter_miss = scatterMiss,
        fail_no_host = failNoHost,
        fail_touch = failTouch,
        fail_small = failSmall,
        fail_place = failPlace,
        depth_bands = bandHelper,
        rock_depth = rockDepth,
        boost = boost,
        by_name = byName,
        ms = elapsed,
        deep_left = deepL,
        deep_right = deepR,
        ore_left = oreL,
        ore_right = oreR,
        diamond_left = diaL,
        diamond_right = diaR,
    }
-- 英文版（ASCII，会进 log.txt）；中文环境走下面那条中文宽字符行
    local totalBlocks = 0
    if Blocks.Total ~= nil then totalBlocks = Blocks.Total() or 0 end
    local english = string.format(
        "ore: veins=%d blocks=%d pct=%.2f rock=%d depth=%.2f boost=%.1f misses=%d scatter=%d scatterMiss=%d noHost=%d touch=%d placeFail=%d small=%d map=%d total=%d diamond=%d/%d in %d ms",
        veins, oreBlocks, oreBlocks * 100 / math.max(1, rockCells), rockCells,
        rockDepth, boost, misses, scatter, scatterMiss,
        failNoHost, failTouch, failPlace, failSmall, mapCount, totalBlocks, diaL, diaR, elapsed)
    Util.LogBoth(english, L"[MCF] 矿物生成完成: 岩深 ", Util.Fmt(rockDepth),
        L" 加成 ", Util.Fmt(boost),
        L" 矿脉 ", tostring(veins),
        L" 矿块 ", tostring(oreBlocks),
        L" 占岩层 ", Util.Fmt(oreBlocks * 100 / math.max(1, rockCells)), L"%",
        L" 最深 ", tostring(deepest),
        L" 落空 ", tostring(misses),
        L" | 深度 3-5格 ", tostring(bandHelper[1]),
        L" 6-10格 ", tostring(bandHelper[2]),
        L" 11-20格 ", tostring(bandHelper[3]),
        L" 21格以上 ", tostring(bandHelper[4]),
        L" | 分类 ", Util.N(table.concat(parts, " ")),
        L" | 左右半图 深板岩 ", deepL, L"/", deepR,
        L" 矿 ", oreL, L"/", oreR,
        L" 钻石 ", diaL, L"/", diaR,
        L" | 耗时 ", tostring(elapsed), L" 毫秒")
    return true
end
-- 分帧推进（框架每帧调 Step）
function Ore.Generate.Start()
    if Ore.Generate.done then return false end
    if Ore.Generate.co ~= nil then return true end
    Ore.Generate.seedDone = 0
    Ore.Generate.seedTotal = 0
    if coroutine == nil then return false end
    Ore.Generate.co = coroutine.create(Ore.Generate.Run)
    return true
end
function Ore.Generate.Step(budget)
    local co = Ore.Generate.co
    if co == nil then
        if not Ore.Generate.done then
            Ore.Generate.Run()
        end
        return Ore.Generate.done
    end
    local n = 0
    local maxSteps = math.max(1, math.floor(budget or 1)) * 8
    while n < maxSteps do
        local ok, err = coroutine.resume(co)
        if not ok then
            Util.Log("ore generate failed: " .. tostring(err))
            Ore.Generate.co = nil
            Ore.Generate.Run()
            return Ore.Generate.done
        end
        n = n + 1
        if coroutine.status(co) == "dead" then
            Ore.Generate.co = nil
            return Ore.Generate.done
        end
    end
    return Ore.Generate.done
end
function Ore.Generate.Progress()
    local total = Ore.Generate.seedTotal
    if Ore.Generate.done then return 1 end
    if total == nil or total <= 0 then return 0 end
    return Util.Clamp(Ore.Generate.seedDone / total, 0, 1)
end
function Ore.Generate.Reset()
    -- 噪声缓存跟着作废：噪声值来自引擎随机流，换局必须重新抽取
    oreNoiseCache = {}
    Ore.Generate.done = false
    Ore.Generate.stats = {}
    Ore.Generate.co = nil
    Ore.Generate.seedDone = 0
    Ore.Generate.seedTotal = 0
    Ore.Generate.mapTries = 0
    mapType, mapRows, mapCols, mapCount = nil, 0, 0, 0
end
