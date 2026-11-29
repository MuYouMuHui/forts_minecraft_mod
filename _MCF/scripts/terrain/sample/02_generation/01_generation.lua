-- generation：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.terrain_sampling -- 本机模块上下文
-- 液体池子的"每格判定"缓存（性能关键）：
-- PoolHit 原来对每一格都要遍历 3x3 个 lattice 格、每格最多 4 次噪声
-- （水 + 岩浆两套，一张 128x80 的图 ≈ 70 万次噪声调用），铺方块时明显掉帧。
-- 池子的参数（lattice / seed / ratio / 半径）在一次生成里是固定的，所以把
-- "这个 lattice 格有没有池心、池心在哪、多扁"算一次缓存起来，之后每格只做
-- 9 次整数哈希查表 + 椭圆比较。
-- 缓存按参数签名分桶，改配置（或换图换种子）会自然落到新桶里；老桶留着无害。
local PoolCache = {}
local function PoolBucket(lattice, ratio, seed, rx, ry)
    local key = tostring(lattice) .. ":" .. tostring(seed) .. ":" .. tostring(ratio)
        .. ":" .. tostring(rx) .. ":" .. tostring(ry)
    local bucket = PoolCache[key]
    if bucket == nil then
        bucket = {}
        PoolCache[key] = bucket
    end
    return bucket
end
-- 一个 lattice 格的池子描述：nil = 没有池子；false = 查过了确实没有；
-- 否则 { cx, cy, ix, iy }（池心 + 1/半轴平方，省掉每格的除法）。
local function PoolDesc(bucket, gc, gr, lattice, ratio, seed, rx, ry)
    local col0 = bucket[gc]
    if col0 == nil then
        col0 = {}
        bucket[gc] = col0
    end
    local d = col0[gr]
    if d ~= nil then return d end
    if __MCF_SCOPE.Noise(gc, gr, seed) < ratio then
        local ox = math.floor(__MCF_SCOPE.Noise(gc, gr, seed + 11) * lattice)
        local oy = math.floor(__MCF_SCOPE.Noise(gc, gr, seed + 23) * lattice)
        local cx = gc * lattice + ox
        local cy = gr * lattice + oy
-- 半径在 60%~100% 之间浮动，池子大小不一才自然
        local scale = 0.6 + 0.4 * __MCF_SCOPE.Noise(gc, gr, seed + 37)
        local sx = rx * scale
        local sy = ry * scale
        d = { cx = cx, cy = cy, ix = 1 / (sx * sx), iy = 1 / (sy * sy) }
    else
        d = false
    end
    col0[gr] = d
    return d
end
-- 点到线段的距离平方：矿道判定用，和半径平方比，省掉开方
local function SegmentDist2(px, py, ax, ay, bx, by)
    local vx, vy = bx - ax, by - ay
    local wx, wy = px - ax, py - ay
    local len2 = vx * vx + vy * vy
    local t = 0
    if len2 > 0 then
        t = (wx * vx + wy * vy) / len2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local dx, dy = wx - vx * t, wy - vy * t
    return dx * dx + dy * dy, t
end
-- 所有巷道共用可变宽度参数。r 保留为栅格包围盒使用的最大半径；
-- widthSeed / widthPeriod 让宽度只由本局种子和路径位置决定，不走 math.random。
local function AddCaveLink(links, a, b, cfg, widthSeed, kind, system)
    if a == nil or b == nil then return false end
    local dx, dy = b.cx - a.cx, b.cy - a.cy
    if dx * dx + dy * dy < 0.01 then return false end
    links[#links + 1] = {
        a = a, b = b, r = cfg.tunnelRadiusMax,
        rMin = cfg.tunnelRadiusMin, rMax = cfg.tunnelRadiusMax,
        widthSeed = widthSeed, widthPeriod = cfg.widthWaveLength,
        kind = kind or "tunnel", system = system,
        entrance = kind == "entrance",
    }
    return true
end
-- 洞室间距检查：椭圆按半径和归一化后必须落在单位圆外（gap 是额外留的格数）。
-- 侧室 / 支洞在加入前都要过这一关。没有这一步时，多个洞囊会叠成一间大厅：
-- 每个洞囊单独看都只有 4~6 格宽，叠三四个就是十几格宽的整片空腔。
local function ChamberFits(chambers, node, gap)
    gap = gap or 0
    for i = 1, #chambers do
        local ch = chambers[i]
        local sx = node.rx + ch.rx + gap
        local sy = node.ry + ch.ry + gap
        if sx > 0 and sy > 0 then
            local dx = (node.cx - ch.cx) / sx
            local dy = (node.cy - ch.cy) / sy
            if dx * dx + dy * dy < 1 then return false end
        end
    end
    return true
end
-- 每个洞系从第一处浅层脊线洞室向地表修一条斜坡。
-- 入口端点取入口列真正的地表行；迭代两次抵消地形起伏对坡长的影响。
local function AddSurfaceEntrance(links, target, cfg, system, cmin, cmax)
    if not cfg.surfaceEntrances or target == nil then return false end
    local anchor = math.floor(target.cx + 0.5)
    local targetRuns = cfg.runsOf(anchor)
    if targetRuns == nil or targetRuns[1] == nil then return false end
    local angle = cfg.slopeMinAngle + (cfg.slopeMaxAngle - cfg.slopeMinAngle)
        * __MCF_SCOPE.Noise(system, 0, cfg.seed + 457)
    local tangent = math.tan(angle * math.pi / 180)
    if tangent < 0.1 then tangent = 0.1 end
    local targetDepth = (target.cy - targetRuns[1].startRow) * cfg.stepRow
    if targetDepth < 2 then return false end
    local preferred = -1
    if __MCF_SCOPE.Noise(system, 1, cfg.seed + 461) >= 0.5 then preferred = 1 end
-- 直线斜坡穿过起伏地表时不能中途露出天空，否则会把入口切成两段。
-- 两个方向都试算，选"中心线埋在地下"采样点最多的那条。
    local function TrailGaps(entryCol, surfaceRow)
        local dx = target.cx - entryCol
        local dy = target.cy - surfaceRow
        local samples = math.max(2, math.floor(math.abs(dx) + 0.5))
        local gaps = 0
        for i = 1, samples - 1 do
            local col = math.floor(entryCol + dx * (i / samples) + 0.5)
            local row = surfaceRow + dy * (i / samples)
            local runs = cfg.runsOf(col)
            if runs == nil or runs[1] == nil then
                gaps = gaps + 1
            else
                local depth = (row - runs[1].startRow) * cfg.stepRow
                if depth < 0.5 then gaps = gaps + 1 end
            end
        end
        return gaps
    end
    local candidates = {}
    for attempt = 0, 1 do
        local direction = attempt == 0 and preferred or -preferred
        local run = targetDepth / tangent
        if run < cfg.slopeMinRun then run = cfg.slopeMinRun end
        local entryCol, surfaceRow = nil, nil
        for _ = 1, 3 do
            entryCol = math.floor(target.cx + direction * run + 0.5)
            if entryCol < cmin or entryCol > cmax then break end
            local runs = cfg.runsOf(entryCol)
            if runs == nil or runs[1] == nil then break end
            surfaceRow = runs[1].startRow
            local depth = (target.cy - surfaceRow) * cfg.stepRow
            if depth < 2 then break end
            run = depth / tangent
            if run < cfg.slopeMinRun then run = cfg.slopeMinRun end
        end
        if entryCol ~= nil and surfaceRow ~= nil and entryCol >= cmin and entryCol <= cmax then
            local dx = math.abs(entryCol - target.cx)
            local depth = (target.cy - surfaceRow) * cfg.stepRow
            if dx >= cfg.slopeMinRun and depth >= 2 then
                candidates[#candidates + 1] = {
                    col = entryCol, row = surfaceRow,
                    gaps = TrailGaps(entryCol, surfaceRow),
                }
            end
        end
    end
    if #candidates == 0 then return false end
    local best = candidates[1]
    for i = 2, #candidates do
        if candidates[i].gaps < best.gaps then best = candidates[i] end
    end
    local surface = { cx = best.col, cy = best.row }
    return AddCaveLink(links, surface, target, cfg,
        system * 100003 + 887, "entrance", system)
end
-- 主巷道沿线的短支洞：从主通道中段斜出一条窄巷，尽头是一个小洞囊。
-- 支洞是死胡同（不连别的洞系），每条主巷道最多一个：
-- · 锚点固定在巷道中段（t≈0.5），不再靠近两端节点；
-- · 长度收紧到 6 格，半径收紧到 CaveSpurRadiusMax（默认 1.8）；
-- · 目标列夹在本洞系范围内，并且必须过 ChamberFits 间距检查。
local function AddSpurPockets(chambers, links, a, b, cfg, widthSeed, system, smin, smax)
    if cfg.spurChance <= 0 then return end
    local dx, dy = b.cx - a.cx, b.cy - a.cy
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 6 then return end
    if __MCF_SCOPE.Noise(widthSeed, 7, cfg.seed + 471) >= cfg.spurChance then return end
    local t = 0.45 + 0.1 * __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 475)
    local anchor = { cx = a.cx + dx * t, cy = a.cy + dy * t }
    local angle = cfg.slopeMinAngle + (cfg.slopeMaxAngle - cfg.slopeMinAngle)
        * __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 477)
    local tangent = math.tan(angle * math.pi / 180)
    if tangent < 0.1 then tangent = 0.1 end
    local vDir = 1
    if __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 479) >= 0.5 then vDir = -1 end
    local hDir = 1
    if __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 481) >= 0.5 then hDir = -1 end
    local len = cfg.spurLengthMin + (cfg.spurLengthMax - cfg.spurLengthMin)
        * __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 483)
    if len > 6 then len = 6 end
    local hRun = len / math.sqrt(1 + tangent * tangent)
    local r = cfg.radiusMin + (cfg.radiusMax - cfg.radiusMin)
        * __MCF_SCOPE.Noise(widthSeed, 1, cfg.seed + 485)
    if r > cfg.spurRadiusMax then r = cfg.spurRadiusMax end
    local cx = anchor.cx + hDir * hRun
    if smin ~= nil and cx < smin then cx = smin end
    if smax ~= nil and cx > smax then cx = smax end
-- 夹取后离锚点太近就放弃：支洞至少要有 2 格水平位移，否则只是把主巷道加粗
    if math.abs(cx - anchor.cx) < 2 then return end
    local pocket = {
        cx = cx, cy = anchor.cy + vDir * hRun * tangent,
        rx = r, ry = r * cfg.flatten, system = system,
    }
    if not ChamberFits(chambers, pocket, cfg.chamberGap) then return end
    chambers[#chambers + 1] = pocket
    links[#links + 1] = {
        a = anchor, b = pocket, r = cfg.spurRadiusMax,
        rMin = cfg.spurRadiusMin, rMax = cfg.spurRadiusMax,
        widthSeed = widthSeed * 31 + 1, widthPeriod = cfg.widthWaveLength,
        kind = "spur", system = system, entrance = false,
    }
end
-- 矿洞：深度带 → 洞系图 → 栅格化 → 连通剪枝。
-- 旧做法是"逐格噪声阈值 + 5 格形态学"：一格一算，天然等距冒出一堆直径 4~8 格的
-- 小鼓包，彼此不连通（实测 160x90 有 20 个连通块、最大只占 41%；320x200 有 95~108
-- 个），而且每格要算 8 次 ValueNoise（= 32 次 Noise ≈ 64 次整数混合）。
-- 新做法把洞当成"图"来造：
-- ① 逐列解析出允许挖洞的深度带：安全壳 / 左右边界 / 液体排除全部折叠进去；
-- ② 在深度带上铺 2~4 个洞系，每个洞系 = 一条竖向随机游走的脊线 + 短侧室。
-- 脊线相邻两列最多差一层，所以脊线链按构造一定连得上——连通性是对构造的
-- 归纳证明，不是概率结果；
-- ③ 把洞室椭圆 / 巷道胶囊打到一张布尔表上；
-- ④ 灌水求连通块：最大的 K 个必留，其余的只清 < minSize 的碎斑。
-- 液体安全壳会把细巷道切成几段，全按"非最大块"擦掉会把整片支网删光。
-- 铺方块时洞判定退化成查一次表，比原来便宜两个数量级。
-- 洞系图的两条硬约束都在这里定死：
-- · 脊线层号相邻列最多走 ±1，保证巷道总能连上；
-- · 洞系之间留 CaveSystemGap 列完全不挖，保证 K 个洞系不会粘连成一个。
local function CaveBandOfRuns(runs, cfg)
    if runs == nil or runs[1] == nil then return nil, nil end
    local firstRow = runs[1].startRow
    local bestHi, bestLo, bestSpan = nil, nil, -1
    local soil = cfg.soilDepth
    for i = 1, #runs do
        local run = runs[i]
        local offset = run.startRow - firstRow
        if offset < 0 then offset = -offset end
-- 与铺块守卫同源：距本列最高地面至少 soil+minCover 格才允许挖（顶壳），
-- 距这段地面底部至少 bottomCover+bedrockMax 格才允许挖（底壳）。
        local startI = soil + cfg.minCover - offset
        if startI < 0 then startI = 0 end
        local lastI = run.len - 1
        local endI = lastI - cfg.bottomCover - cfg.bedrockMax
        if endI > lastI then endI = lastI end
        if endI >= startI then
            local span = endI - startI
            if span > bestSpan then
                bestSpan = span
                local a = run.startRow + cfg.stepRow * startI
                local b = run.startRow + cfg.stepRow * endI
                if a <= b then bestHi, bestLo = a, b else bestHi, bestLo = b, a end
            end
        end
    end
    if bestHi == nil or bestSpan < cfg.bandMinCells then return nil, nil end
    return bestHi, bestLo
end
-- 洞室层数按平均可用带宽推，让"每单位地层面积有多少洞室"不随地图尺寸变化。
-- 固定层数会让矮图几乎挖穿、高图只剩零星几个点——正是旧模型在大图上碎成上百块的原因。
local function CaveLayers(hi, lo, cols, cfg)
    local total, n = 0, 0
    for col = 0, cols - 1 do
        local a = hi[col]
        if a ~= nil then
            total = total + (lo[col] - a)
            n = n + 1
        end
    end
    if n == 0 then return cfg.layersMin end
    local layers = math.floor((total / n) / cfg.layerSpan + 0.5)
    if layers < cfg.layersMin then layers = cfg.layersMin end
    if layers > cfg.layersMax then layers = cfg.layersMax end
    return layers
end
-- 造洞系图。返回 chambers / links / 实际成形的洞系数 / 每个洞系的列范围。
-- 每个洞系一条脊线：spineK 从浅层出发，每列 ±1 步随机游走并夹在 [0, lastK]。
-- 分两遍构造：
-- ① 先把本洞系所有脊线节点铺好（必须存在，主巷道按构造一定连通）；
-- ② 再放侧室（短直线斜巷）、支洞、环路。侧室的横向位移由坡度算出并夹在
-- CaveBranchRunMax 内，竖直抬升不超过 CaveBranchRiseMax；够不着就丢弃，
-- 绝不再用 V/W 折线硬连——折线横跨整个洞系正是大空腔的来源。
-- 侧室 / 支洞都要过 ChamberFits，避免多个洞囊叠成一间大厅。
-- 同层相邻侧室按 CaveLoopChance 补环路，但只连相邻的两个网格列。
local function BuildCaveGraph(hi, lo, cols, cfg)
    local chambers, links, bounds = {}, {}, {}
    local cmin, cmax = cfg.edgeMargin, cols - 1 - cfg.edgeMargin
    if cmax - cmin < 8 then return chambers, links, 0, bounds end
    local systems = cfg.systems
    if systems <= 0 then
        systems = math.floor((cmax - cmin + 1) / math.max(8, cfg.systemSpan) + 0.5)
    end
    if systems < cfg.systemMin then systems = cfg.systemMin end
    if systems > cfg.systemMax then systems = cfg.systemMax end
    local span = math.floor((cmax - cmin + 1) / systems)
    if span < 6 then systems = 1; span = cmax - cmin + 1 end
    local spacing = math.max(4, cfg.chamberSpacing)
    local runMax = math.max(2, math.min(cfg.branchRunMax, spacing - 1))
    local layers = CaveLayers(hi, lo, cols, cfg)
    local lastK = layers - 1
    local gapHalf = math.floor(cfg.systemGap / 2)
    local seed = cfg.seed
    local made = 0
    for s = 1, systems do
        local smin = cmin + (s - 1) * span
        local smax = smin + span - 1
        if s == systems then smax = cmax end
-- 洞系之间留实体岩石：两侧各让出半个间隔，相邻两个洞系之间就正好是完整的 gap
        smin = smin + gapHalf
        smax = smax - gapHalf
        if smax - smin >= spacing then
            bounds[s] = { smin = smin, smax = smax }
            local gxCount = math.floor((smax - smin) / spacing)
-- 窄地图（洞系里放不下两个洞室节点）也至少留一个洞室：一个孤立洞室仍然是
-- 一个合法的洞系，比整张图一个洞都没有好
            if gxCount >= 1 then
                local chamberBase = #chambers
-- 第一遍：脊线节点。从浅层起步，既有向下的主矿道，也给地表斜坡入口留下合理水平距离
                local spineK = 0
                local spines = {}
                for gxi = 0, gxCount - 1 do
                    local base = smin + gxi * spacing
                    local col = base + math.floor((__MCF_SCOPE.Noise(s, gxi, seed + 409) - 0.5)
                        * spacing * 0.5)
                    if col < smin then col = smin end
                    if col > smax then col = smax end
                    local bHi, bLo = hi[col], lo[col]
                    if bHi ~= nil and bLo - bHi >= cfg.bandMinCells then
                        if gxi > 0 then
                            local step = __MCF_SCOPE.Noise(s, gxi, seed + 419)
                            if step < 0.34 then spineK = spineK - 1
                            elseif step > 0.66 then spineK = spineK + 1 end
                            if spineK < 0 then spineK = 0 end
                            if spineK > lastK then spineK = lastK end
                        end
                        local frac = (spineK + 0.5) / layers
                        frac = frac + (__MCF_SCOPE.Noise(s * 131 + gxi, spineK, seed + 431) - 0.5)
                            * (0.7 / layers)
                        if frac < 0.10 then frac = 0.10 end
                        if frac > 0.90 then frac = 0.90 end
                        local cy = bHi + frac * (bLo - bHi)
                        local r = cfg.radiusMin + (cfg.radiusMax - cfg.radiusMin)
                            * __MCF_SCOPE.Noise(s * 131 + gxi, spineK, seed + 433)
-- 半径夹在带内：洞室不许顶破顶壳 / 底壳，否则遮罩会把它判成透气
                        local room = math.min(cy - bHi, bLo - cy) * 0.9
                        if room < 1.6 then room = 1.6 end
                        if r > room then r = room end
                        local node = {
                            cx = col, cy = cy, rx = r, ry = r * cfg.flatten,
                            system = s,
                        }
                        chambers[#chambers + 1] = node
                        spines[#spines + 1] = {
                            gxi = gxi, k = spineK, node = node, hi = bHi, lo = bLo,
                        }
                    end
                end
-- 第二遍：侧室（短直线斜巷）、主巷道连接、支洞、环路、地表入口
                local prevSpine = nil
                local firstSpine = nil
                local prevSide = {}
                for i = 1, #spines do
                    local entry = spines[i]
                    local spineNode = entry.node
                    local col, cy = spineNode.cx, spineNode.cy
                    if firstSpine == nil then firstSpine = spineNode end
                    for k = 0, lastK do
                        if k ~= entry.k then
                            local drop = k - entry.k
                            if drop < 0 then drop = -drop end
                            if drop <= cfg.sideLayerRange
                                and __MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 421)
                                    < cfg.chamberChance then
                                local frac = (k + 0.5) / layers
                                frac = frac + (__MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 431)
                                    - 0.5) * (0.7 / layers)
                                if frac < 0.10 then frac = 0.10 end
                                if frac > 0.90 then frac = 0.90 end
                                local scy = entry.hi + frac * (entry.lo - entry.hi)
                                local dy = scy - cy
                                local ady = dy < 0 and -dy or dy
                                if ady <= cfg.branchRiseMax then
                                    local angle = cfg.slopeMinAngle
                                        + (cfg.slopeMaxAngle - cfg.slopeMinAngle)
                                        * __MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 449)
                                    local tangent = math.tan(angle * math.pi / 180)
                                    if tangent < 0.1 then tangent = 0.1 end
                                    local need = ady / tangent
                                    local reach = math.floor(need + 0.5)
                                    if reach < cfg.slopeMinRun then reach = cfg.slopeMinRun end
                                    if reach > runMax then reach = runMax end
-- 坡度上限 ~70°：再陡就不是斜坡而是竖井，宁可不要这个侧室
                                    if ady <= reach * 2.75 then
                                        local dir = -1
                                        if __MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 457) >= 0.5 then
                                            dir = 1
                                        end
                                        local scx = col + dir * reach
                                        if scx < smin or scx > smax then
                                            dir = -dir
                                            scx = col + dir * reach
                                        end
                                        if scx >= smin and scx <= smax then
                                            local tHi, tLo = hi[scx], lo[scx]
                                            if tHi ~= nil and tLo - tHi >= cfg.bandMinCells then
                                                local rr = cfg.radiusMin
                                                    + (cfg.radiusMax - cfg.radiusMin)
                                                    * __MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 433)
                                                local tcy = scy
-- 目标列的顶 / 底壳也要守住：地面起伏时把洞室中心夹回带内
                                                local marginY = rr * cfg.flatten
                                                if tcy < tHi + marginY then tcy = tHi + marginY end
                                                if tcy > tLo - marginY then tcy = tLo - marginY end
                                                if tcy >= tHi and tcy <= tLo then
                                                    local room = math.min(tcy - tHi, tLo - tcy) * 0.9
                                                    if room < 1.6 then room = 1.6 end
                                                    if rr > room then rr = room end
                                                    local node = {
                                                        cx = scx, cy = tcy, rx = rr,
                                                        ry = rr * cfg.flatten, system = s,
                                                    }
                                                    if ChamberFits(chambers, node, cfg.chamberGap) then
                                                        chambers[#chambers + 1] = node
                                                        AddCaveLink(links, node, spineNode, cfg,
                                                            s * 100003 + entry.gxi * 1009 + k * 37 + 17,
                                                            "ramp", s)
                                                        local prev = prevSide[k]
                                                        if prev ~= nil and prev.gxi == entry.gxi - 1
                                                            and math.abs(prev.node.cx - node.cx)
                                                                <= spacing * 1.4
                                                            and __MCF_SCOPE.Noise(s * 131 + entry.gxi, k, seed + 443)
                                                                < cfg.loopChance then
                                                            AddCaveLink(links, prev.node, node, cfg,
                                                                s * 100003 + entry.gxi * 1009 + k * 37 + 23,
                                                                "loop", s)
                                                        end
                                                        prevSide[k] = { gxi = entry.gxi, node = node }
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                    if prevSpine ~= nil then
                        local wseed = s * 100003 + entry.gxi * 101 + 5
                        AddCaveLink(links, prevSpine, spineNode, cfg, wseed, "spine", s)
-- 主巷道沿线撒短支洞：密布的死胡同小分支，形成蜿蜒分叉的矿网
                        AddSpurPockets(chambers, links, prevSpine, spineNode,
                            cfg, wseed, s, smin, smax)
                    end
                    prevSpine = spineNode
                end
-- 入口保持全图范围：允许从别的洞系上方下坡，不强行限制在本洞系
                if firstSpine ~= nil then
                    AddSurfaceEntrance(links, firstSpine, cfg, s, cmin, cmax)
                end
-- 只把"真的长出了洞室"的洞系算进去：剪枝时按这个数保留最大的几块，
-- 把空洞系算进去会多留一块碎片
                if #chambers > chamberBase then made = made + 1 end
            end
        end
    end
    return chambers, links, made, bounds
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.__MCF_SCOPE = __MCF_SCOPE
__MCF_SCOPE.PoolBucket = PoolBucket
__MCF_SCOPE.PoolDesc = PoolDesc
__MCF_SCOPE.SegmentDist2 = SegmentDist2
__MCF_SCOPE.CaveBandOfRuns = CaveBandOfRuns
__MCF_SCOPE.BuildCaveGraph = BuildCaveGraph
