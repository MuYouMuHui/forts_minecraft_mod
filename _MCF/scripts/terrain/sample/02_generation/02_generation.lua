local __MCF_SCOPE = MCFModules.terrain_sampling -- 本机模块上下文
-- 前置分片声明的共用依赖
local __MCF_SCOPE = __MCF_SCOPE.__MCF_SCOPE
local SegmentDist2 = __MCF_SCOPE.SegmentDist2
local CaveBandOfRuns = __MCF_SCOPE.CaveBandOfRuns
local BuildCaveGraph = __MCF_SCOPE.BuildCaveGraph
-- 把洞室椭圆与巷道胶囊打到一张布尔表上。
-- mask 的下标和 Blocks.Index 完全一致（col * rows + row + 1），铺块时直接查表。
-- touched 记下真正写过的下标：后面的去尖刺与连通剪枝只扫这一小撮，不扫全图。
-- bounds = 每个洞系的列范围：普通洞室 / 巷道按所属洞系硬夹，
-- 保证 CaveSystemGap 列的岩石永远完整（入口除外，允许跨洞系）。
local function RasterizeCaves(hi, lo, chambers, links, cfg, bounds)
    local mask, touched = {}, {}
    local cols, rows = cfg.cols, cfg.rows
    local cmin, cmax = cfg.edgeMargin, cols - 1 - cfg.edgeMargin
    local nearLiquid = cfg.nearLiquid
    local function InGround(col, row)
        local runs = cfg.runsOf(col)
        if runs == nil then return false end
        for i = 1, #runs do
            local run = runs[i]
            local depth = (row - run.startRow) * cfg.stepRow
            if depth >= 0 and depth < run.len then return true end
        end
        return false
    end
-- mask=1：普通岩石矿洞；mask=2：地表入口（允许铺块阶段挖开草皮 / 土）。
-- 入口只登记本来就属于地形的格子，地表之外的空气不重复计数。
    local function Put(col, row, entrance)
        if entrance and not InGround(col, row) then return end
        local idx = col * rows + row + 1
        if mask[idx] == nil then
            mask[idx] = entrance and 2 or 1
            touched[#touched + 1] = idx
        elseif entrance then
            mask[idx] = 2
        end
    end
    for i = 1, #chambers do
        local ch = chambers[i]
        local cx, cy, rx, ry = ch.cx, ch.cy, ch.rx, ch.ry
        local bound = nil
        if ch.system ~= nil and bounds ~= nil then bound = bounds[ch.system] end
        local c0 = math.floor(cx - rx)
        local c1 = math.ceil(cx + rx)
        if c0 < cmin then c0 = cmin end
        if c1 > cmax then c1 = cmax end
        if bound ~= nil then
            if c0 < bound.smin then c0 = bound.smin end
            if c1 > bound.smax then c1 = bound.smax end
        end
        for col = c0, c1 do
            local bHi, bLo = hi[col], lo[col]
            if bHi ~= nil then
                local dx = (col - cx) / rx
                local dx2 = dx * dx
                if dx2 <= 1 then
                    local r0 = math.floor(cy - ry)
                    local r1 = math.ceil(cy + ry)
                    if r0 < bHi then r0 = bHi end
                    if r1 > bLo then r1 = bLo end
                    for row = r0, r1 do
                        local dy = (row - cy) / ry
                        if dx2 + dy * dy <= 1
                            and (nearLiquid == nil or not nearLiquid(col, row)) then
                            Put(col, row, false)
                        end
                    end
                end
            end
        end
    end
    for i = 1, #links do
        local link = links[i]
        local a, b = link.a, link.b
        local minR = link.rMin or link.r or cfg.tunnelRadiusMax
        local maxR = link.rMax or link.r or cfg.tunnelRadiusMax
        local dx, dy = b.cx - a.cx, b.cy - a.cy
        local length = math.sqrt(dx * dx + dy * dy)
        local period = math.max(2, link.widthPeriod or cfg.widthWaveLength)
        local steps = math.max(1, math.ceil(length / period))
        local profile = {}
        for p = 0, steps do
            profile[p] = minR + (maxR - minR)
                * __MCF_SCOPE.Noise(link.widthSeed or i, p, cfg.seed + 467)
        end
        local bound = nil
        if not link.entrance and link.system ~= nil and bounds ~= nil then
            bound = bounds[link.system]
        end
        local first, second = a.cx, b.cx
        if second < first then first, second = second, first end
        local c0 = math.floor(first - maxR)
        local c1 = math.ceil(second + maxR)
        if c0 < cmin then c0 = cmin end
        if c1 > cmax then c1 = cmax end
        if bound ~= nil then
            if c0 < bound.smin then c0 = bound.smin end
            if c1 > bound.smax then c1 = bound.smax end
        end
        local top, bottom = a.cy, b.cy
        if bottom < top then top, bottom = bottom, top end
        for col = c0, c1 do
            local bHi, bLo = hi[col], lo[col]
            if link.entrance or bHi ~= nil then
                local r0 = math.floor(top - maxR)
                local r1 = math.ceil(bottom + maxR)
                if link.entrance then
                    if r0 < 0 then r0 = 0 end
                    if r1 > rows - 1 then r1 = rows - 1 end
                else
                    if r0 < bHi then r0 = bHi end
                    if r1 > bLo then r1 = bLo end
                end
                for row = r0, r1 do
                    local dist2, t = SegmentDist2(col, row, a.cx, a.cy, b.cx, b.cy)
                    local pos = t * steps
                    local p = math.floor(pos)
                    if p >= steps then p = steps - 1 end
                    local frac = pos - p
                    if frac < 0 then frac = 0 end
                    if frac > 1 then frac = 1 end
                    frac = frac * frac * (3 - 2 * frac)
                    local radius = profile[p] + (profile[p + 1] - profile[p]) * frac
                    if dist2 <= radius * radius
                        and (nearLiquid == nil or not nearLiquid(col, row)) then
                        Put(col, row, link.entrance)
                    end
                end
            end
        end
    end
    return mask, touched
end
-- 去 1 格尖刺：4 邻里只有 <=1 个邻居的洞格擦掉，反复到不再变化。
-- 尖刺全部来自"深度带 / 液体壳把胶囊斜切出来的细边"，不是形状本身的问题；
-- 只扫 touched，代价 O(洞格数)。旧实现的 5 格形态学会自己制造单格孤岛，
-- 这里不会：擦掉的永远是邻居最少的那些。
local function DespeckleCaves(mask, touched, rows, maxPasses)
    for _ = 1, maxPasses do
        local kill = nil
        for i = 1, #touched do
            local idx = touched[i]
            if mask[idx] then
                local zero = idx - 1
                local col = math.floor(zero / rows)
                local row = zero - col * rows
                local n = 0
                if row > 0 and mask[idx - 1] then n = n + 1 end
                if row < rows - 1 and mask[idx + 1] then n = n + 1 end
                if mask[idx - rows] then n = n + 1 end
                if mask[idx + rows] then n = n + 1 end
                if n <= 1 then
                    kill = kill or {}
                    kill[#kill + 1] = idx
                end
            end
        end
        if kill == nil then return end
        for i = 1, #kill do mask[kill[i]] = nil end
    end
end
-- 连通剪枝：4 邻灌水求出所有连通块。
-- 保留规则：最大的 keep 个（= 洞系数）必留；此外任何 >= minSize 的块也保留。
-- 为什么不再只留 K 个：液体安全壳会把细巷道切成几段，只留 K 个会把整片支网
-- 当碎片擦掉（实测某些种子只剩 1/4 的洞）。minSize 只用来清 1~2 格的碎斑。
-- 排序必须带 minIdx 兜底：table.sort 不稳定，同尺寸分量的顺序不定会让不同客户端
-- 剪掉不同的块，直接 desync。
local function RepairCaves(mask, touched, cols, rows, keep, minSize)
    minSize = minSize or 1
    local seen = {}
    local comps = {}
    local stack = {}
    for i = 1, #touched do
        local startIdx = touched[i]
        if mask[startIdx] and seen[startIdx] == nil then
            local sp = 1
            stack[1] = startIdx
            seen[startIdx] = true
            local cells = {}
            local minIdx = startIdx
            while sp > 0 do
                local cur = stack[sp]
                sp = sp - 1
                cells[#cells + 1] = cur
                if cur < minIdx then minIdx = cur end
                local zero = cur - 1
                local col = math.floor(zero / rows)
                local row = zero - col * rows
                local n
                if row > 0 then
                    n = cur - 1
                    if mask[n] and seen[n] == nil then seen[n] = true; sp = sp + 1; stack[sp] = n end
                end
                if row < rows - 1 then
                    n = cur + 1
                    if mask[n] and seen[n] == nil then seen[n] = true; sp = sp + 1; stack[sp] = n end
                end
                if col > 0 then
                    n = cur - rows
                    if mask[n] and seen[n] == nil then seen[n] = true; sp = sp + 1; stack[sp] = n end
                end
                if col < cols - 1 then
                    n = cur + rows
                    if mask[n] and seen[n] == nil then seen[n] = true; sp = sp + 1; stack[sp] = n end
                end
            end
            comps[#comps + 1] = { size = #cells, min = minIdx, cells = cells }
        end
    end
    table.sort(comps, function(x, y)
        if x.size ~= y.size then return x.size > y.size end
        return x.min < y.min
    end)
    local carved = 0
    local kept = 0
    for i = 1, #comps do
        local comp = comps[i]
        if i <= keep or comp.size >= minSize then
            kept = kept + 1
            carved = carved + comp.size
        else
            local cells = comp.cells
            for j = 1, #cells do mask[cells[j]] = nil end
        end
    end
-- 返回剪枝后保留的连通块数：调用方关心的是最终形态，不是修剪前的碎片数
    return carved, kept
end
-- 一次性把整张图的矿洞算出来。返回 mask / 挖空格数 / 成形洞系数 / 保留块数。
-- cfg.runsOf(col) 取该列地面段（Terrain.Source.Runs），cfg.nearLiquid 是液体排除。
function Terrain.Sample.BuildCaveMask(cfg)
    local hi, lo = {}, {}
    local usable = 0
    for col = 0, cfg.cols - 1 do
        local a, b = CaveBandOfRuns(cfg.runsOf(col), cfg)
        if a ~= nil then
            hi[col], lo[col] = a, b
            usable = usable + 1
        end
    end
    if usable == 0 then return nil, 0, 0, 0 end
    local chambers, links, systems, bounds = BuildCaveGraph(hi, lo, cfg.cols, cfg)
    if #chambers == 0 then return nil, 0, 0, 0 end
    local mask, touched = RasterizeCaves(hi, lo, chambers, links, cfg, bounds)
    if cfg.despeckle > 0 then DespeckleCaves(mask, touched, cfg.rows, cfg.despeckle) end
    local carved, comps = RepairCaves(mask, touched, cfg.cols, cfg.rows,
        math.max(1, systems), math.max(8, cfg.bandMinCells))
    return mask, carved, systems, comps
end
-- 换图 / 重铺 / 换局时清空：洞形依赖地面段与种子，换图必须重算
function Terrain.Sample.ResetCaveCache()
    Terrain.Sample.caveMask = nil
    Terrain.Sample.ctx = nil
    -- 噪声缓存跟着作废：噪声值来自引擎随机流，换局必须重新抽取
    Terrain.Sample.NoiseCache = {}
end
