-- dim/generate.lua —— 声明式维度地形生成器
-- 规格来自 data.mcfDim.defs[key].terrain（纯数据，跨 CallScript 只能传这个）。
-- 生成在物理帧上按列推进，结果随整张地形一起进存档，之后不再重算。
Dim.Gen = {}
local Gen = Dim.Gen
-- 每帧最多铺几列；太大会卡帧，太小会让进维度等待过久
Gen.ColumnsPerFrame = 12
-- 生成进度存 data.mcfGen：重进端读到 done 就直接跳过
-- { dims = { ["1"] = { cursor = 0, done = false, placed = 0 } } }
local function Root()
    if type(data) ~= "table" then return nil end
    local root = data.mcfGen
    if type(root) ~= "table" then
        root = { dims = {} }
        data.mcfGen = root
    end
    if type(root.dims) ~= "table" then root.dims = {} end
    return root
end
local function StateOf(dim)
    local root = Root()
    if root == nil then return nil end
    local key = tostring(math.floor(tonumber(dim) or 0))
    local slot = root.dims[key]
    if type(slot) ~= "table" then
        slot = { cursor = 0, done = false, placed = 0 }
        root.dims[key] = slot
    end
    return slot
end
Gen.StateOf = StateOf
-- 每列地表行（本机缓存，只在生成本局时用，不写 data）：
-- 收尾撒矿要知道"这一列地表在哪一行"，才能把矿压在表层以下。
Gen.SurfaceRows = {}
local function SurfaceCache(index)
    local key = tostring(math.floor(tonumber(index) or 0))
    local tbl = Gen.SurfaceRows[key]
    if type(tbl) ~= "table" then
        tbl = {}
        Gen.SurfaceRows[key] = tbl
    end
    return tbl
end
-- 该维度是否已经生成完（重进端直接读 data）
function Gen.Done(dim)
    local slot = StateOf(dim)
    return slot ~= nil and slot.done == true
end
-- 正数 = 行号增大是向上；负数相反
local function SkyStep()
    local v = 0
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        v = tonumber(Terrain.Sample.skyStep) or 0
    end
    if v ~= 1 and v ~= -1 then v = -1 end
    return v
end
-- 确定性噪声：记忆化键控取值（与矿脉生成同一套做法）
-- 生成只在开局铺一次，跨帧顺序固定（列 0..n 递增），各端取值序列一致；
-- 之后结果落进存档，重进不再重算，因此不需要持久化缓存表。
local noiseCache = {}
local function Noise01(col, row, salt)
    local key = tostring(col) .. "#" .. tostring(row) .. "#" .. tostring(salt)
    local v = noiseCache[key]
    if v ~= nil then return v end
    v = 0.5
    if type(GetRandomFloat) == "function" then
        local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf dim noise")
        if ok and type(value) == "number" and value == value then v = value end
    end
    noiseCache[key] = v
    return v
end
Gen.Noise01 = Noise01
-- 桶间插值曲线：线性插值在桶边界有折角，逐桶拼起来就是一排三角尖锥；
-- smoothstep 让边界处斜率为 0，起伏变成圆滑的丘陵 / 起伏的天花板。
local function SmoothStep(t)
    if t <= 0 then return 0 end
    if t >= 1 then return 1 end
    return t * t * (3 - 2 * t)
end
-- 比例 -> 行号：0 = 天空侧，1 = 地心侧；sign>0 时行号大的一头是天空
local function RowOf(ratio, rows, sign)
    local r = ratio
    if r < 0 then r = 0 elseif r > 1 then r = 1 end
    local zero = math.floor(r * (rows - 1) + 0.5)
    if sign > 0 then return (rows - 1) - zero end
    return zero
end
-- rows 字段的两种写法：
--   整数（>= 1）-> 直接是行数
--   小数（0 < x < 1）-> 按地图行数折算（0.01 = 地图高度的 1%），至少 1 行
-- 用比例写的好处是同一份规格在 60 行和 200 行的地图上都保持同样的厚度比例。
local function RowsOf(value, rows)
    local n = tonumber(value)
    if n == nil or n ~= n then return 1 end
    if n > 0 and n < 1 then
        n = math.floor(n * rows + 0.5)
    else
        n = math.floor(n)
    end
    if n < 1 then n = 1 end
    return n
end
Gen.RowsOf = RowsOf
-- 群系的 X 轴跨度（列）区间。优先级从高到低：
--   ① 群系自带 minX / maxX —— 绝对列数，直接在群系记录上写"最小 50 / 最大 80"
--   ② 维度级 biomeMinRatio / biomeMaxRatio —— 占地图宽度的比例
--   ③ 维度级 biomeMinWidth / biomeMaxWidth —— 固定列数
-- ★ 维度级 biomeMinCells / biomeMaxCells 只约束"没写自带区间"的群系：
--   写了 minX/maxX 就以群系为准，否则全局 35/70 会把单群系的 50/80 又夹回去。
-- ★ 两种写法都保留，旧配置（只写维度级字段）行为完全不变。
local function WidthRange(terrain, biome, cols)
    if type(biome) ~= "table" then biome = nil end
    local minW, maxW
    local ownMin = tonumber(biome and (biome.minX or biome.biomeMinWidth))
    local ownMax = tonumber(biome and (biome.maxX or biome.biomeMaxWidth))
    if ownMin ~= nil and ownMax ~= nil then
        minW = math.floor(ownMin)
        maxW = math.floor(ownMax)
    else
-- 比例优先：同一份配置在 83 列和 250 列的图上都是"一段占固定比例"
        local minRatio = tonumber(terrain.biomeMinRatio)
        local maxRatio = tonumber(terrain.biomeMaxRatio)
        if minRatio ~= nil and maxRatio ~= nil and cols ~= nil and cols > 0 then
            minW = math.floor(cols * minRatio + 0.5)
            maxW = math.floor(cols * maxRatio + 0.5)
        else
            minW = math.floor(tonumber(terrain.biomeMinWidth) or 10)
            maxW = math.floor(tonumber(terrain.biomeMaxWidth) or 26)
        end
-- 与地图宽度无关的绝对上下限（旧配置只写这四个字段也能用）
        local minCells = tonumber(terrain.biomeMinCells)
        if minCells ~= nil and minCells > 0 and minW < minCells then minW = math.floor(minCells) end
        local maxCells = tonumber(terrain.biomeMaxCells)
        if maxCells ~= nil and maxCells > 0 and maxW > maxCells then maxW = math.floor(maxCells) end
    end
-- 段宽必须落在图内，且最小段不能吃掉整张图：最宽占图宽 60%，
-- 否则一张窄图上只会剩下一个群系（整张图一个颜色，比色带更糟）。
    if cols ~= nil and cols > 0 then
        local cap = math.max(2, math.floor(cols * 0.6))
        if minW > cap then minW = cap end
        if maxW > cols then maxW = cols end
        if maxW < minW then maxW = minW end
    end
    if minW < 2 then minW = 2 end
-- ★ 比例算出来的段宽上限可能比"最小格数"还小：这时直接夹成 maxW = minW
--   会让全图每一段等宽（像一条条色带）。配置里给了 biomeMaxCells 就让宽度
--   在 [minW, biomeMaxCells] 之间浮动，宽图窄图都有变化。
    if maxW < minW then
        local wideMax = tonumber(terrain.biomeMaxCells)
        local extra = math.max(6, math.floor((cols or 0) * 0.20))
        maxW = minW + extra
        if wideMax ~= nil and wideMax > 0 and maxW > wideMax then maxW = math.floor(wideMax) end
        if maxW < minW then maxW = minW end
    end
    return minW, maxW
end
Gen.WidthRange = WidthRange
-- 该列命中的群系：把地图横轴切成若干**连续段**，每段一个群系。
-- ★★ 必须"逐段累加宽度"，不能把连续噪声直接映射到权重：
--    把噪声值按权重切区间，区间宽度正比于权重、反比于噪声变化率，
--    实测只能切出 5~7 列的小段（看着就是彩色竖纹），还会出现 1 列宽的碎段。
--    这里改成确定性的"分段游走"：
--      · 从第 0 列开始，第 i 段用一个由 (i, salt) 键控的宽度 w_i
--      · w_i ∈ 该群系自己的 [minX, maxX]（没写就用维度级区间）
--      · 群系种类由同一套噪声决定，第 i 段覆盖 [start_i, start_i + w_i - 1]
--    每列只要从 0 走到自己所在的段即可（最多十几步，成本可忽略）。
-- ★ 判定只依赖 (col, salt)，与行号无关 —— 同一列从上到下是同一个群系。
-- ★ 各端 col 相同、salt 相同、噪声序列相同，所以结果必然一致，不需要同步。
local function BiomeAt(terrain, col, cols)
    local list = terrain.biomes
    if type(list) ~= "table" or #list == 0 then return nil end
-- 累加权重表（用于按比例挑群系种类）
    local total = 0
    local i
    for i = 1, #list do
        local b = list[i]
        if type(b) == "table" then
            total = total + math.max(0, tonumber(b.weight) or 0)
        end
    end
    if total <= 0 then
        return list[#list], 0, (cols ~= nil and cols > 0) and (cols - 1) or 0, #list
    end
    local salt = tonumber(terrain.salt) or 0
-- 上一段的种类：避免相邻两段是同一个群系（那样看起来就像一段超长的群系）
    local prevKind = -1
    local start = 0
    local guard = 0
    while start <= col and guard < 4096 do
        guard = guard + 1
-- ① 先挑种类（按权重 + 不与上一段重复）：
--    段宽要看"这一段是哪个群系"，所以种类必须先定下来。
        local pick = Noise01(start, 52, salt + 812) * total
        local acc = 0
        local kind = #list
        for i = 1, #list do
            local b = list[i]
            if type(b) == "table" then
                acc = acc + math.max(0, tonumber(b.weight) or 0)
                if pick <= acc then kind = i; break end
            end
        end
        if #list > 1 and kind == prevKind then
-- 撞到上一段就顺延到下一个（环形），保证相邻段一定换群系
            kind = (kind % #list) + 1
        end
-- ② 再按"这个群系自己的 X 区间"算段宽（支持单群系覆盖全局值）
        local minW, maxW = WidthRange(terrain, list[kind], cols)
        local span = maxW - minW + 1
        local w = minW + math.floor(Noise01(start, 51, salt + 811) * span)
        if w > maxW then w = maxW end
        if w < minW then w = minW end
        if w < 1 then w = 1 end
-- ★ 除群系本体外，还回带这一段的列区间 [start, start+w-1]：
--   台地要按"离群系边界还有几列"做收边，峡谷要按段宽均分，
--   都离不开这个区间。旧版只回群系本体，调用方只能自己再猜边界。
        if col < start + w then return list[kind], start, start + w - 1, kind end
        prevKind = kind
        start = start + w
    end
    return list[#list], start, (cols ~= nil and cols > 0) and (cols - 1) or start, #list
end
Gen.BiomeAt = BiomeAt
-- 行号 -> 比例
local function RatioOf(row, rows, sign)
    if rows <= 1 then return 0 end
    local zero
    if sign > 0 then zero = (rows - 1) - row else zero = row end
    return zero / (rows - 1)
end
-- 把一张"比例 -> 方块名"的层带表解析成每行一个方块名
local function BandBlocks(terrain, rows, sign)
    local out = {}
    local bands = terrain.bands
    if type(bands) ~= "table" then return out end
    local i
    for i = 1, #bands do
        local band = bands[i]
        if type(band) == "table" and type(band.block) == "string" then
            local from = tonumber(band.from) or 0
            local to = tonumber(band.to) or 1
            local rowFrom = RowOf(from, rows, sign)
            local rowTo = RowOf(to, rows, sign)
            local lo = math.min(rowFrom, rowTo)
            local hi = math.max(rowFrom, rowTo)
            local row
            for row = lo, hi do
                out[row] = band.block
            end
        end
    end
    return out
end
-- 解析方块名到 id：名字是跨端唯一身份，未注册的名字整条规则跳过
local function IdOf(name)
    if type(name) ~= "string" or name == "" then return 0 end
    if Blocks.byName == nil then return 0 end
    local def = Blocks.byName[name]
    if def == nil then return 0 end
    return tonumber(def.id) or 0
end
Gen.IdOf = IdOf
-- 生成一列：返回 { {row, id, layer}, ... }
-- 岛的水平范围（列号，含两端）：center 是岛心比例，radius 是半宽比例。
-- 轮廓抖动只改左右两条边，同一列各端算出来一样。
local function IslandSpan(isl, cols)
    local center = tonumber(isl.center) or 0.5
    local radius = math.max(0.01, tonumber(isl.radius) or 0.2)
    local falloff = tonumber(isl.falloff) or 0.03
    local salt = tonumber(isl.salt) or 0
    local mid = math.floor(center * (cols - 1) + 0.5)
    local half = math.max(2, math.floor(radius * (cols - 1) + 0.5))
-- 左右各自抖一点：岛缘不是直边，但整体仍是"一块一块"的岛
    local jL = math.floor((Noise01(mid - half, 1, salt) - 0.5) * 2 * falloff * cols)
    local jR = math.floor((Noise01(mid + half, 2, salt) - 0.5) * 2 * falloff * cols)
    local left = mid - half + jL
    local right = mid + half + jR
    if left < 0 then left = 0 end
    if right > cols - 1 then right = cols - 1 end
    return left, right
end
-- 列是否属于这块岛：在上面那个"平均轮廓"的基础上，用逐列噪声扰动**岛的半径**。
-- ★ 只有这一处判定，各端 col/salt 相同 -> 结果一致，不需要同步。
--   notch = 0 时退化成老行为（规则边缘），> 0 时边缘参差。
--   做法是"半径 = 基准半径 × (1 + notch × 噪声)"：
--   噪声沿列变化，于是岛的外轮廓整体变成一条起伏的曲线（海湾 / 凸角），
--   而不是把边界一列一列随机打洞（那种做法只会得到锯齿毛边）。
local function IslandContains(isl, col, cols, left, right)
    if col < left or col > right then return false end
    local salt = tonumber(isl.salt) or 0
    local notch = tonumber(isl.notch) or 0
    if notch <= 0 then return true end
    local center = tonumber(isl.center) or 0.5
    local mid = math.floor(center * (cols - 1) + 0.5)
    local half = math.max(1, (right - left) * 0.5)
    local dist = math.abs(col - mid)
-- 平台保护：岛心这一段半径永远不打折，出生点 / 床 / 结构必须落在实地上
    local pad = tonumber(isl.plateau) or 1
    if dist <= pad then return true end
-- t = 0 在平台边，1 在原来的岛缘：噪声越靠近岛缘威力越大，
-- 岛体的中段保持实心（不然岛会被啃成几段孤岛，床 / 建筑无处可落）
    local t = (dist - pad) / math.max(1, half - pad)
    if t > 1 then t = 1 end
    local strength = t * t
-- 两段不同频率的噪声：低频做出大块海湾，高频做出边缘碎角
    local big = (Noise01(col, 21, salt) - 0.5) * 2
    local small = (Noise01(col * 3, 22, salt) - 0.5) * 2
    local wobble = big * 0.7 + small * 0.3
-- 半径随列噪声伸缩：notch 是"岛缘"处的最大伸缩比例
    local radius = half * (1 + wobble * notch * strength)
    if radius < pad then radius = pad end
    return dist <= radius
end
Gen.IslandContains = IslandContains
-- 空岛一列的形状（起床战争同款）：岛心平台 + 只降不升的台阶边 + 不对称锥形底。
-- 返回 topRow（这一列的岛面行号）与 len（往下填几格，再下面是虚空）。
-- 全部由 Noise01 键控，同一列各端结果一致；不再是一块方砖。
local function IslandColumnShape(isl, index, j, w, rows, cols, sign, baseRow)
    local isalt = tonumber(isl.salt) or 0
-- 地形"往下"的方向：skyStep < 0 时行号大的一头是地心
    local down = (sign < 0) and 1 or -1
    local mid = (w - 1) * 0.5
    local half = math.max(0.5, mid)
-- 岛心平台：床 / 出生点 / 结构都落在这段绝对平坦的面上
    local pad = tonumber(isl.plateau)
    if pad == nil then
        pad = math.floor(w * 0.16)
        if pad > 3 then pad = 3 end
        if pad < 1 then pad = 1 end
    end
    local relMid = math.floor(mid)
    local platL = relMid - pad
    local platR = relMid + pad
-- 平台外到岛缘的归一化距离：0 = 平台边，1 = 岛缘
    local tEdge = 0
    if j < platL then
        tEdge = (platL - j) / math.max(1, platL)
    elseif j > platR then
        tEdge = (j - platR) / math.max(1, (w - 1) - platR)
    end
    if tEdge < 0 then tEdge = 0 elseif tEdge > 1 then tEdge = 1 end
-- 台阶下沉：越靠外降得越多，指数 > 1 让中间缓、边缘陡（岛缘因此有厚度）
    local dropMax = tonumber(isl.edgeDrop)
    if dropMax == nil then
        dropMax = math.max(1, math.floor(rows * 0.06))
    end
    local drop = math.floor(dropMax * (tEdge ^ 2.2) + 0.5)
-- 台阶噪声：±1 的锯齿，让"台阶"看起来是一级一级而不是斜坡
    if tEdge > 0 and tEdge < 1 then
        local n = Noise01(index * 131 + j, 3, isalt) - 0.5
        drop = drop + math.floor(n * 2 + 0.5)
        if drop < 0 then drop = 0 end
    end
-- 最外两列强制下沉 ≥1：圆角剪影，平台再宽也不是"切平的砖块"
    if w > 3 and (j == 0 or j == w - 1) and drop < 1 then drop = 1 end
    local topRow = baseRow + down * drop
-- 底部收锥：中段最厚、两端最薄，不对称指数 + 平滑噪声 + 中段钟乳尖刺
    local depth = tonumber(isl.depth) or 0.16
    local thick = math.max(2, math.floor(depth * rows))
    local edgeLen = tonumber(isl.edgeThick)
    if edgeLen == nil then
        edgeLen = math.max(2, math.floor(thick * 0.35))
    end
    local pow = tonumber(isl.taper) or 1.6
    local t = math.abs(j - mid) / half
    if t > 1 then t = 1 end
    local base = edgeLen + (thick - edgeLen) * (1 - (t ^ pow))
    local nz = (Noise01(index * 197 + j, 4, isalt) - 0.5) * 2
    local nz2 = (Noise01(index * 197 + j + 1, 5, isalt) - 0.5) * 2
    local smoothNz = (nz + nz2) * 0.5
    local len = math.floor(base + smoothNz * (thick * 0.18) + 0.5)
-- 中段钟乳尖刺：条件只看已同步的噪声值，各端判定一致
    local spike = tonumber(isl.spike) or 0
    if spike > 0 and t < 0.55 then
        local roll = Noise01(index * 263 + j, 6, isalt)
        if roll < spike then
            local extra = 1 + math.floor(Noise01(index * 263 + j, 7, isalt) * 3)
            len = len + extra
        end
    end
    if len < 2 then len = 2 end
    if len > thick + 6 then len = thick + 6 end
    return topRow, len
end
-- 二维平滑噪声（双线性插值）：洞窟 / 洞穴靠它做出成片的空腔，
-- 而不是逐格乱挖的麻点。只用 (col,row,salt) 键控，各端取值序列一致。
local function Noise2D(col, row, scaleX, scaleY, salt)
    local sx = math.max(1, scaleX)
    local sy = math.max(1, scaleY)
    local bx = math.floor(col / sx)
    local by = math.floor(row / sy)
    local tx = (col % sx) / sx
    local ty = (row % sy) / sy
    local n00 = Noise01(bx, by, salt)
    local n10 = Noise01(bx + 1, by, salt)
    local n01 = Noise01(bx, by + 1, salt)
    local n11 = Noise01(bx + 1, by + 1, salt)
    local a = n00 + (n10 - n00) * tx
    local b = n01 + (n11 - n01) * tx
    return a + (b - a) * ty
end
-- 主洞窟层：在"倒置岩层下沿"和"地表上方"之间挖出一条**连续可走**的空间。
-- ★★ 这是下界"活动空间"的唯一保证。光靠 caves 噪声阈值做不到：
--    噪声挖出来的是不连通的气泡，运气不好整片都是实心 —— 实机就是这样，
--    满屏下界岩、寸步难行。这里改成按列强制开凿：
--      ceiling = 倒置岩层底行 + ceilingGap（天花板留多厚）
--      floor   = 这一列的地表行 - floorGap（地面留多厚，不能挖穿地表）
--    两者之间整段挖空，再用 caveScale 列的平滑噪声上下抖动边界，
--    于是得到一条横贯全图、宽窄起伏、始终连通的洞窟主廊。
-- ★ 只挖 caves 允许挖的区域：基岩封边 / 岩浆池不碰（由 lavaRows 与
--   硬底硬顶的位置共同保证 —— 主廊上下界都按"倒置岩层"和"地表"算，
--    天然落在两者之间，不会碰到基岩）。
-- ★ 全部由 (col, salt) 键控，各端一致。
local function CarveMainGallery(terrain, col, rows, sign, cells, surfaceRow,
    invertBottom, lavaRows)
    local spec = terrain.gallery
    if type(spec) ~= "table" then return cells end
    if surfaceRow == nil or invertBottom == nil then return cells end
-- "往下"的方向：sign<0 时行号增大是往下
    local down = (sign < 0) and 1 or -1
    local salt = tonumber(spec.salt) or (tonumber(terrain.salt) or 0) + 901
    local scale = math.max(2, math.floor(tonumber(spec.scale) or 6))
-- 边界抖动：桶间插值，走廊高度平滑起伏而不是逐列跳
    local bucket = math.floor(col / scale)
    local t = SmoothStep((col % scale) / scale)
    local n1 = Noise01(bucket, 41, salt)
    local n2 = Noise01(bucket + 1, 41, salt)
    local wobble = (n1 + (n2 - n1) * t) - 0.5      -- -0.5 .. 0.5
    local ampRows = math.max(0, math.floor(tonumber(spec.wobbleRows) or 2))
    local shift = math.floor(wobble * 2 * ampRows + 0.5)
-- 天花板：倒置岩层底行再留 ceilingGap 行（这些行不挖，作为顶板）
    local ceilGap = math.max(1, math.floor(tonumber(spec.ceilingGap) or 2))
    local airTop = invertBottom + down * ceilGap + down * shift
-- 地面：这一列地表行往上留 floorGap 行（挖到地表上方为止，地表本身不动）
    local floorGap = math.max(1, math.floor(tonumber(spec.floorGap) or 1))
    local airBottom = surfaceRow - down * floorGap + down * shift
-- 归一化成一个 [lo, hi] 行号区间（与 down 的方向无关）
    local lo = math.min(airTop, airBottom)
    local hi = math.max(airTop, airBottom)
-- ★ 高度上限：不设限的话"倒置岩层下沿 -> 地表"整段会被一次性挖空，
--   中间一点岩壁都不剩，看着就是个巨大的空盒子（实机验证过）。
--   maxRows 把主廊压成一条**有顶有底**的走廊：
--   超限时以区间中点为中心截断，上下各留一段实心岩。
    local maxRows = math.max(2, math.floor(tonumber(spec.maxRows) or 10))
    if hi - lo + 1 > maxRows then
        local mid = math.floor((lo + hi) * 0.5)
        lo = mid - math.floor(maxRows * 0.5)
        hi = lo + maxRows - 1
-- 截断后仍要落在原来的区间里（不能顶穿倒置岩层或挖穿地表）
        if lo < math.min(airTop, airBottom) then
            lo = math.min(airTop, airBottom)
            hi = lo + maxRows - 1
        end
        if hi > math.max(airTop, airBottom) then
            hi = math.max(airTop, airBottom)
            lo = hi - maxRows + 1
        end
    end
    if hi - lo < 1 then return cells end
    local killed = {}
    local i
    for i = 1, #cells do
        local cell = cells[i]
        local row = cell[1]
        if row >= lo and row <= hi then
-- 岩浆池不挖（挖掉会露出黑洞），基岩也不挖
            if lavaRows == nil or lavaRows[row] ~= true then
                local def = Blocks.byId ~= nil and Blocks.byId[cell[2]] or nil
                local isBedrock = def ~= nil and def.name == "bedrock"
                if not isBedrock then killed[i] = true end
            end
        end
    end
    local kept = {}
    for i = 1, #cells do
        if not killed[i] then kept[#kept + 1] = cells[i] end
    end
    if #kept == #cells then return cells end
    return kept
end
-- 只删不填，所以不会破坏已有的硬底硬顶；表层留 shell 行"壳"，岛面不会被筛成蜂窝。
-- lavaRows（可选）= 岩浆海的格行号集合，这些格子一律不挖（挖掉会变成空洞漏光）。
local function CarveCaves(terrain, col, rows, sign, cells, surfaceRow, lavaRows)
    local spec = terrain.caves
    if type(spec) ~= "table" then return cells end
    local salt = tonumber(spec.salt) or (tonumber(terrain.salt) or 0) + 311
    -- [Codex 2026-11-20] Nether passages are continuous bands, not isolated noise chambers.
    if spec.tunnelMode == true and type(spec.tunnelBands) == "table" then
        local centers = {}
        local scale = math.max(1, math.floor(tonumber(spec.tunnelScale) or 12))
        local bucket = math.floor(col / scale)
        local mix = SmoothStep((col % scale) / scale)
        local jitter = math.max(0, tonumber(spec.tunnelJitter) or 0.025)
        local radius = math.max(0, math.floor(tonumber(spec.tunnelRadius) or 1))
        for i = 1, #spec.tunnelBands do
            local a = Noise01(bucket, 710 + i, salt)
            local b = Noise01(bucket + 1, 710 + i, salt)
            local ratio = (tonumber(spec.tunnelBands[i]) or 0.75)
                + ((a + (b - a) * mix) - 0.5) * 2 * jitter
            centers[#centers + 1] = RowOf(ratio, rows, sign)
        end
        local shell = math.max(0, math.floor(tonumber(spec.shell) or 4))
        local down = sign < 0 and 1 or -1
        local kept = {}
        for i = 1, #cells do
            local cell = cells[i]
            local row = cell[1]
            local def = Blocks.byId and Blocks.byId[cell[2]] or nil
            local remove = false
            if (row - surfaceRow) * down >= shell and (not def or def.name ~= "bedrock")
                and (lavaRows == nil or lavaRows[row] ~= true) then
                for j = 1, #centers do
                    if math.abs(row - centers[j]) <= radius then remove = true; break end
                end
            end
            if not remove then kept[#kept + 1] = cell end
        end
        return kept
    end
    local scaleX = math.floor(tonumber(spec.scaleX) or 5)
    local scaleY = math.floor(tonumber(spec.scaleY) or 4)
    local threshold = tonumber(spec.threshold) or 0.45
-- 第二套噪声用更粗的桶：大洞窟 + 小洞道叠在一起，洞与洞之间才是连通的
    local scaleX2 = math.floor(tonumber(spec.scaleX2) or (scaleX * 2))
    local scaleY2 = math.floor(tonumber(spec.scaleY2) or (scaleY * 2))
    local threshold2 = tonumber(spec.threshold2) or 0.43
-- 表层保护：岛面往下 shell 行不挖，站人的地面必须连续
    local shell = math.max(0, math.floor(tonumber(spec.shell) or 1))
    local down = (sign < 0) and 1 or -1
-- 挖空比例上限：单列最多挖掉这么多格，防止整列被抽空成"看不见地形"
    local maxRatio = tonumber(spec.maxRatio) or 0.55
    local maxCarve = math.floor(#cells * maxRatio)
    local carved = 0
    local kept = {}
    local i
    for i = 1, #cells do
        local cell = cells[i]
        local row = cell[1]
        local dist = (row - surfaceRow) * down
        local kill = false
-- 岩浆海的格子永远不挖：池子必须连成一片，挖穿会露出黑色的空洞
        if lavaRows ~= nil and lavaRows[row] == true then
            kill = false
        elseif dist >= shell and carved < maxCarve then
            local big = Noise2D(col, row, scaleX2, scaleY2, salt + 1)
            local small = Noise2D(col, row, scaleX, scaleY, salt + 2)
-- 两套噪声都过阈才算洞：单套过阈只会挖出孤立麻点
            if big > threshold and small > threshold2 then kill = true end
        end
        if kill then
            carved = carved + 1
        else
            kept[#kept + 1] = cell
        end
    end
    if carved < 1 then return cells end
    return kept
end
-- ══════════════════════════════════════════════════════════════════════
-- 群系台地（biome.terrace）
-- 玄武岩三角洲的地表由一长条一长条的台地拼成：条内等高、条间硬切。
-- 旧版（stair）是在一条**固定基准线**上往上堆台阶，既不看本列原有起伏、
-- 也不管群系边界 —— 实机就是"整片三角洲比周围高出十几行 + 边界一堵直墙"。
-- 新版改成"在原有地表上叠一个有界台阶高度"：
--   · 高度取整数档 low..high（默认 0..8），相邻两条的高度差必须"超过 2"
--   · 差值不够就沿抽到的方向逐格累积，达标才落定；这一端顶到档位端点
--     还不够就改朝另一端累积，绝不落下一个差不足 3 的台阶
--   · 靠近群系边界 fade 列内高度线性收回 0，边界不再是悬崖
-- 纯函数，只依赖 (index, 配置)，各端算出来的台阶完全一致。
local function TerraceOf(biome, salt)
    local cfg = biome and biome.terrace
    if type(cfg) ~= "table" then return nil end
    local t = {
        span = math.max(2, math.floor(tonumber(cfg.span) or 6)),
        low = math.floor(tonumber(cfg.low) or 0),
        high = math.floor(tonumber(cfg.high) or 8),
-- 相邻两条的差值要"超过 2"：步进至少 3，配置里写 1 / 2 也按 3 处理
        gap = math.max(3, math.floor(tonumber(cfg.gap) or 3)),
        fade = math.max(0, math.floor(tonumber(cfg.fade) or 10)),
        lake = type(cfg.lake) == "table" and cfg.lake or nil,
        salt = tonumber(cfg.salt) or ((tonumber(biome.salt) or salt or 0) + 601),
    }
    if t.high < t.low then t.low, t.high = t.high, t.low end
-- 档位区间至少要放得下一个 gap，否则"相邻差超过 2"永远无解
    if t.high - t.low < t.gap then t.high = t.low + t.gap end
    return t
end
Gen.TerraceOf = TerraceOf
-- 第 index 条台地的高度：逐条对比前一条，差值取绝对值（凸起 / 凹陷同一套判定），
-- 不超过 2 就把高度朝当前方向逐格累积，直到差值达标再落定。
local function TerraceHeight(t, index)
    if t == nil then return 0 end
    local low, high = t.low, t.high
    local range = high - low
    if range <= 0 then return low end
-- 第 0 条固定落在最低档：边界处收边回 0 高度时正好接上邻段地表
    local value = low
    local i
    for i = 1, index do
        local picked = low + math.floor(Noise01(i, 86, t.salt) * (range + 1))
        if picked > high then picked = high end
-- 累积方向先跟着抽到的值走；这一端到端点都凑不够差值，就改朝另一端
        local dir = (picked >= value) and 1 or -1
        if value + dir * t.gap < low or value + dir * t.gap > high then
            dir = -dir
        end
        local guard = 0
        while math.abs(picked - value) < t.gap and guard <= range + 1 do
            guard = guard + 1
            local step = picked + dir
            if step < low or step > high then break end
            picked = step
        end
-- 区间窄到放不下 gap 时必然无解：取离前一条最远的端点，至少不贴在一起
        if math.abs(picked - value) < t.gap then
            if (value - low) > (high - value) then picked = low else picked = high end
        end
        value = picked
    end
    return value
end
Gen.TerraceHeight = TerraceHeight
-- 群系峡谷（灵魂沙峡谷）：每段群系固定挖 1~2 条。
-- 旧版按 span 列掷骰"这一段有没有裂缝"，一段 75~150 列里要么一条都没有、
-- 要么连成筛子，全看运气（实机两次分别是"没有峡谷"和"到处都是"）。
-- 新版按**段**分配：段宽均分成 count 个槽，每个槽里放一条，起点在槽内偏移，
-- 宽度 / 深度 / 谷缘抖动仍由噪声决定 —— 一段里必有 1~2 条，位置互不重叠。
-- 断面改成"宽平底 + 陡壁"：中心 70% 宽度保持全深，两侧各 15% 宽度起坡。
local function CarveCrevice(crev, biome, col, rows, sign, cells, surfaceRow,
    lavaRows, segStart, segEnd)
    if type(crev) ~= "table" or surfaceRow == nil then return cells end
    if segStart == nil or segEnd == nil then return cells end
    local len = (segEnd - segStart) + 1
    if len < 12 then return cells end
    local csalt = tonumber(crev.salt) or ((tonumber(biome and biome.salt) or 0) + 97)
    local function Num(value, def)
        local n = tonumber(value)
        if n == nil then n = def end
        return n
    end
    local function Range(spec, defLo, defHi, scale)
        local function One(value, def)
            local n = Num(value, def)
            if scale ~= nil and n > 0 and n < 1 then n = n * scale end
            n = math.floor(n)
            if n < 1 then n = 1 end
            return n
        end
        if type(spec) == "table" then
            local lo = One(spec[1], defLo)
            local hi = One(spec[2], lo)
            if hi < lo then hi = lo end
            return lo, hi
        elseif spec ~= nil then
            local v = One(spec, defLo)
            return v, v
        end
        return defLo, math.max(defLo, defHi)
    end
    local wmin, wmax = Range(crev.width, 5, 9)
    if wmax > len - 8 then wmax = math.max(wmin, len - 8) end
    local dmin, dmax = Range(crev.depth, 0.10, 0.16, rows)
    local cmin, cmax = Range(crev.count, 1, 2)
    if cmax > 2 then cmax = 2 end
    if cmin > cmax then cmin = cmax end
    local count = cmin + math.floor(Noise01(segStart, 91, csalt) * (cmax - cmin + 1))
    if count > cmax then count = cmax end
-- 太短的段塞不下两条：强行减到一条，不然两条会叠成一条超宽沟
    if count > 1 and len < (wmax + 6) * 2 then count = 1 end
    local inset = math.max(2, math.floor(Num(crev.inset, 10)))
    local down = (sign < 0) and 1 or -1
    local bottomLimit = (sign < 0) and (rows - 3) or 2
    local slot = len / count
    local ci
    for ci = 1, count do
        local slotStart = segStart + math.floor((ci - 1) * slot)
        local slotLen = math.floor(slot)
        local width = wmin + math.floor(Noise01(slotStart, 93, csalt) * (wmax - wmin + 1))
        if width > wmax then width = wmax end
-- 槽内可移动余量：两侧各让出 inset 列岸，再扣掉整条沟的宽度
        local room = slotLen - width - inset * 2
        if room < 0 then room = 0 end
        local start = slotStart + inset
            + math.floor(Noise01(slotStart, 92, csalt) * (room + 1))
        if col >= start and col < start + width then
            local depth = dmin + math.floor(Noise01(slotStart, 94, csalt) * (dmax - dmin + 1))
            if depth > dmax then depth = dmax end
            local t = (col - start + 0.5) / width
            local dEdge = math.min(t, 1 - t)
-- 起坡宽度：宽沟用 0.15，窄沟至少留 1.5 列，谷壁永远是陡的
            local wall = math.max(0.15, math.min(0.34, 1.5 / width))
            local ramp = math.min(1, dEdge / wall)
            local useDepth = math.max(3, math.floor(depth * (0.28 + 0.72 * ramp)))
-- 谷缘参差：每列再抖 1 行，砍口不会齐成一条直线
            useDepth = useDepth + math.floor((Noise01(col, 95, csalt) - 0.5) * 2 + 0.5)
            if useDepth < 3 then useDepth = 3 end
            local drop = {}
            local removed = 0
            local k
            for k = 0, useDepth - 1 do
                local row2 = surfaceRow + k * down
                if row2 < 2 or row2 > rows - 3 then break end
                if down > 0 and row2 > bottomLimit then break end
                if down < 0 and row2 < bottomLimit then break end
-- 岩浆池的格子不挖：裂缝不能把池壁凿穿露出空洞
                if lavaRows == nil or lavaRows[row2] ~= true then
                    drop[row2] = true
                    removed = removed + 1
                end
            end
            local kept = {}
            local i
            for i = 1, #cells do
                if drop[cells[i][1]] ~= true then kept[#kept + 1] = cells[i] end
            end
-- 第二个返回值 = 实际挖掉几行：调用方要拿它更新"这一列的真实地表"，
-- 否则贴地表的装饰会按挖之前的地表行落点，悬在峡谷半空。
            return kept, removed
        end
    end
    return cells
end
local function ColumnCells(terrain, col, rows, cols, sign, bandMap)
    local cells = {}
    local salt = tonumber(terrain.salt) or 0
local surface = tonumber(terrain.surface) or 0
-- 岛屿布局：每块岛一个列区间，岛与岛之间是真虚空。
-- 命中多块时先比 priority，再比离岛心远近，保证同一列只归属一块。
    local islandCfg = nil
    local islandIndex = 0
    local islandJ = 0
    local islandW = 0
    local islandVoid = false
    local islands = terrain.islands
    local islandMode = (type(islands) == "table" and #islands > 0 and cols > 1)
    if islandMode then
        islandVoid = true
        local best = nil
        local bestPrio = nil
        local ii
        for ii = 1, #islands do
            local isl = islands[ii]
            if type(isl) == "table" then
                local left, right = IslandSpan(isl, cols)
                if IslandContains(isl, col, cols, left, right) then
                    local w = right - left + 1
                    local j = col - left
                    local mid = (w - 1) * 0.5
                    local prio = tonumber(isl.priority) or 0
-- 归一化距离只用来在多岛重叠时挑一个，不参与形状
                    local score = math.abs(j - mid) / math.max(0.5, mid)
-- 高优先级岛先占位：主岛盖住的列不再让浮岛挖穿
                    if bestPrio == nil or prio > bestPrio
                        or (prio == bestPrio and score < best) then
                        bestPrio = prio
                        best = score
                        islandCfg = isl
                        islandIndex = ii
                        islandJ = j
                        islandW = w
                        islandVoid = false
                    end
                end
            end
        end
    end
    if islandCfg ~= nil then
        local own = tonumber(islandCfg.surface)
        if own ~= nil then surface = own end
    end
-- 表层比例：地形起伏由噪声决定，噪声只用 (col, 盐) 键控，同一列各端一致
-- 群系提前算：噪声衰减 / 填充岩 / 地表层 / 台地 / 峡谷都要用它。
-- 后三个返回值是这一段的列区间 [segStart, segEnd]：台地收边、峡谷分段都要用。
    local biome, segStart, segEnd = BiomeAt(terrain, col, cols)
-- 最后一段的宽度可能超出图宽：按图宽裁掉，否则峡谷会有一段落在图外，
-- 边界收边也永远不会在图边生效。
    if segEnd ~= nil and cols ~= nil and segEnd > cols - 1 then segEnd = cols - 1 end
    if segStart ~= nil and segStart < 0 then segStart = 0 end
    local noise = terrain.noise
    if type(noise) == "table" then
        local amp = tonumber(noise.amp) or 0
-- 群系可以压低起伏（biome.noiseScale）：缓坡压小，地貌细节才不会被大起伏冲平
        if biome ~= nil and tonumber(biome.noiseScale) ~= nil then
            amp = amp * (tonumber(biome.noiseScale) or 1)
        end
        local scale = math.max(1, math.floor(tonumber(noise.scale) or 1))
        local nsalt = tonumber(noise.salt) or salt
        local bucket = math.floor(col / scale)
        local n = Noise01(bucket, 0, nsalt) - 0.5
-- 两条相邻桶做平滑插值，避免整列整列地跳台阶，也避免折角
        local n2 = Noise01(bucket + 1, 0, nsalt) - 0.5
        local t = SmoothStep((col % scale) / scale)
        local blended = n + (n2 - n) * t
        surface = surface + blended * amp * 2
    end
    local surfaceRow = RowOf(surface, rows, sign)
-- 表层比例的硬夹紧（可选）：surfaceClamp = { min, max }，单位是**从底部量的比例**。
-- ★ 噪声 + RowOf 的行号取整（+0.5）在极小地图上会溢出窗口：
--   30 行的图 1 行 = 3.4%，55% 能被取整顶到 55.2%。
--   这里按列把"从底部量的比例"夹进 [min, max] 再换算回行号，
--   保证任何地图尺寸下地表都严格落在给定区间内。
    local clamp = terrain.surfaceClamp
    if type(clamp) == "table" then
        local cmin = tonumber(clamp.min)
        local cmax = tonumber(clamp.max)
        if cmin ~= nil and cmax ~= nil and cmax >= cmin then
-- 当前"从底部量"的比例 = 1 - 从天空侧量的比例（sign 已在 RowOf 里处理方向）
            local fromBottom = 1 - surface
-- ★ 夹紧边界本身也要留 1 行余量：夹到正好 cmax 之后 RowOf 的 +0.5 取整
--   仍可能把它推过界（30 行的图 1 行 = 3.4%，实测 55.0% 会落到 55.2%）。
--   这里按行数换算出"1 行相当于多少比例"，两端各让出一行再夹。
            local oneRow = 1 / math.max(1, rows - 1)
            local lo = cmin + oneRow
            local hi = cmax - oneRow
            if hi < lo then lo, hi = cmin, cmax end
            local clamped = fromBottom
            if clamped < lo then clamped = lo end
            if clamped > hi then clamped = hi end
            if clamped ~= fromBottom then
                surfaceRow = RowOf(1 - clamped, rows, sign)
                surface = 1 - clamped
            end
        end
    end
-- 群系台地（biome.terrace）：在**本列原有地表**上叠台阶高度，不另起基准线。
--   旧版 stair 用 RowOf(baseRatio) 直接把地表拍平再往上堆，于是整片三角洲
--   和左右群系完全脱节：边界是一堵十几行的直墙，段内是一排等宽城墙。
--   现在只在噪声地表上加 0..high 行，靠近边界 fade 列线性收回 0。
--   配置：span / low / high / gap / fade / lake / salt（见 _MCF_nether/config/dim.lua）
    local lakeDepth = 0
    local terrace = TerraceOf(biome, salt)
    if terrace ~= nil then
        local index = math.floor(col / terrace.span)
-- 离群系边界还有几列：边界处高度收到 0，正好接上邻段地表
        local scale = 1
        if terrace.fade > 0 and segStart ~= nil and segEnd ~= nil then
            local dist = math.min(col - segStart, segEnd - col)
            if dist < terrace.fade then
                scale = (dist + 1) / (terrace.fade + 1)
            end
        end
-- 朝天空侧的行号方向：sign<0 时行号减小是向上
        local dir = (sign > 0) and 1 or -1
        local height = TerraceHeight(terrace, index)
        local applied = height
        if scale < 1 then applied = math.floor(height * scale + 0.5) end
        surfaceRow = surfaceRow + applied * dir
-- 夹在可用范围内：不顶穿天空侧、也不掉到地心侧硬底
        if surfaceRow < 1 then surfaceRow = 1 end
        if surfaceRow > rows - 2 then surfaceRow = rows - 2 end
-- 台地湖：只有比左右两条都低的"盆"才蓄岩浆，湖面不会溢到隔壁台地上。
-- 湖占整条（两端各留 inset 列做岸），深度 lake.depth 行。
        local lake = terrace.lake
        if lake ~= nil and scale >= 1 then
            local chance = tonumber(lake.chance) or 0
            local inset = math.max(0, math.floor(tonumber(lake.inset) or 1))
            local startCol = index * terrace.span + inset
            local endCol = (index + 1) * terrace.span - 1 - inset
            if chance > 0 and col >= startCol and col <= endCol
                and height < TerraceHeight(terrace, index - 1)
                and height < TerraceHeight(terrace, index + 1)
                and Noise01(index, 186, terrace.salt) < chance then
                local dmin, dmax = 2, 4
                if type(lake.depth) == "table" then
                    dmin = math.max(1, math.floor(tonumber(lake.depth[1]) or 2))
                    dmax = math.max(dmin, math.floor(tonumber(lake.depth[2]) or dmin))
                end
                lakeDepth = dmin + math.floor(Noise01(index, 187, terrace.salt)
                    * (dmax - dmin + 1))
                if lakeDepth > dmax then lakeDepth = dmax end
                if lakeDepth < 1 then lakeDepth = 1 end
            end
        end
    end
-- 主填充：从表层到地心一侧填 base 方块
-- ★ 群系可以覆盖填充岩（biome.baseBlock）：玄武岩三角洲整列玄武岩。
--   只把最上面几行换掉、下面还是红色下界岩，实机看仍不像原版三角洲。
    local baseName = islandCfg ~= nil and islandCfg.base or terrain.base
    if biome ~= nil and type(biome.baseBlock) == "string"
        and biome.baseBlock ~= "" then
        baseName = biome.baseBlock
    end
-- 群系边界过渡：紧贴边界 blend 列内按噪声退回地形本体岩，免得两段群系之间
-- 出现一条刀切一样的垂直色墙（实机截图里最刺眼的就是这条线）。
    if biome ~= nil and type(biome.baseBlock) == "string"
        and segStart ~= nil and segEnd ~= nil then
        local blend = math.floor(tonumber(biome.blend) or 0)
        if blend > 0 then
            local dist = math.min(col - segStart, segEnd - col)
            if dist < blend then
                local p = 1 - (dist + 1) / (blend + 1)
                if Noise01(col, 76, tonumber(biome.salt) or salt) < p then
                    baseName = islandCfg ~= nil and islandCfg.base or terrain.base
                end
            end
        end
    end
    local baseId = IdOf(baseName) or 0
    local openId = IdOf(islandCfg ~= nil and islandCfg.open or terrain.open) or 0
-- 岛厚 / 岛面：空岛模式交给 IslandColumnShape 逐列算（平台 + 台阶 + 锥形底），
-- 不再是一个固定比例的水泥块。depthRows 只在非岛模式下为 nil。
    local depthRows = nil
    if islandCfg ~= nil then
        local topRow, len = IslandColumnShape(islandCfg, islandIndex, islandJ,
            islandW, rows, cols, sign, surfaceRow)
        surfaceRow = topRow
        depthRows = len
    end
-- 径向掩码：单岛维度靠它开洞，半径外的列只留地心侧硬底，其余全空。
    local maskOutside = false
    local mask = terrain.mask
    if type(mask) == "table" and mask.kind == "radial" and cols > 1 then
        local radius = tonumber(mask.radius) or 0.35
        local falloff = tonumber(mask.falloff) or 0.08
        local msalt = tonumber(mask.salt) or salt
        local center = tonumber(mask.center) or 0.5
        local dx = (col / (cols - 1)) - center
        local wobble = (Noise01(col, 0, msalt) - 0.5) * 2 * falloff
        if math.sqrt(dx * dx) > radius + wobble then maskOutside = true end
    end
    local i
    if not maskOutside and not islandVoid then
        for row = 0, rows - 1 do
            local isBelow
            if sign > 0 then isBelow = (row <= surfaceRow) else isBelow = (row >= surfaceRow) end
            if depthRows ~= nil and isBelow then
                local dist
                if sign > 0 then dist = surfaceRow - row else dist = row - surfaceRow end
                if dist >= depthRows then isBelow = false end
            end
            local id = isBelow and baseId or openId
            if id > 0 then cells[#cells + 1] = { row, id } end
        end
    end
-- 倒置岩层：从天空侧往下再压一层岩体（"倒挂的地面"）。
-- ★ 只在下界这类"上下都封死"的维度用；岛屿模式（末地）没有天花板，不能铺。
--   inverted.rows 支持比例写法（0.19 = 地图高度的 19%），RowsOf 折算成行数。
--   这一层和地表岩体之间留出洞窟带，中间由 caves 雕刻打通。
--   放在"地心侧硬底 / 天空侧硬顶"之前铺，后铺的基岩会盖住最外面几行（顺序见下）。
    local inverted = terrain.inverted
    if (not islandMode) and type(inverted) == "table"
        and type(inverted.block) == "string" then
        -- [Codex 2026-11-20] A biome may replace the inverted ceiling rock.
        local invId = IdOf((biome and biome.invertedBlock) or inverted.block)
        local invRows = RowsOf(inverted.rows, rows)
        if invId > 0 and invRows > 0 then
-- 先记下已经被主填充占掉的行：倒置岩层和地表岩体在"地表很高"的列会重叠，
-- 重叠时**保留主填充**（否则同一行会被 append 两次，placed 计数虚高）。
            local taken = {}
            local i
            for i = 1, #cells do taken[cells[i][1]] = true end
-- ★ 从"天空侧基岩盖的下沿"开始铺，不是从第 0 行开始：
--   否则倒置岩层会和 ceiling 抢同一批行（重复 append 同一行，行号互相覆盖）。
            local ceilRows = 0
            if type(terrain.ceiling) == "table" then
                ceilRows = RowsOf(terrain.ceiling.rows, rows)
            end
-- ★★ 顶板也要起伏：原来每列都是"ceilRows + invRows"固定行数，
--    实机上就是一块笔直的板子横在天上。这里给每列叠一层平滑噪声抖动，
--    抖动量按比例（inverted.amp，默认 0.05 = 地图高度的 5%）折算成行数，
--    桶间插值保证相邻列只差一两行 —— 于是顶板变成起伏的天花板，
--    和下方地表的起伏互相呼应，中间的活动空间宽窄也就不一样了。
            local amp = tonumber(inverted.amp) or 0.05
            local scale = math.max(1, math.floor(tonumber(inverted.scale) or 9))
            local isalt = tonumber(inverted.salt) or (tonumber(terrain.salt) or 0) + 401
            local bucket = math.floor(col / scale)
            local t = SmoothStep((col % scale) / scale)
            local n1 = Noise01(bucket, 61, isalt)
            local n2 = Noise01(bucket + 1, 61, isalt)
            local blended = (n1 + (n2 - n1) * t) - 0.5   -- -0.5 .. 0.5
-- 抖动量（行）：amp*2 让噪声铺满 ±amp，再按地图行数折算
            local wobbleRows = math.floor(blended * 2 * amp * rows + 0.5)
-- 顶板总厚度 = 基础厚度 + 抖动；夹在 [1, 剩余可用高度] 之间，绝不吃掉整段空气
            local thick = invRows + wobbleRows
            local maxThick = rows - ceilRows - 2
            if thick > maxThick then thick = maxThick end
            if thick < 1 then thick = 1 end
            local k
            for k = 0, thick - 1 do
                local row2
-- sign<0 时天空侧是 row 0，所以从 ceilRows 往下数；sign>0 时从最大行号往回数
                local offset = ceilRows + k
                if sign > 0 then row2 = (rows - 1) - offset else row2 = offset end
                if row2 >= 0 and row2 < rows and not taken[row2] then
                    cells[#cells + 1] = { row2, invId }
                    taken[row2] = true
                end
            end
        end
    end
-- 层带覆盖：在已填的格子上按行替换（液体海 / 表层方块 / 装饰层）
    local row, blockName
    for row, blockName in pairs(bandMap) do
        local id = IdOf(blockName)
        if id > 0 then
            local found = nil
            for i = 1, #cells do
                if cells[i][1] == row then found = i; break end
            end
            if found ~= nil then
                cells[found][2] = id
            else
                cells[#cells + 1] = { row, id }
            end
        end
    end
-- 地心侧硬底与天空侧硬顶：任何情况下都不允许漏出去
-- 岛屿模式下不铺硬底硬顶：厚度由每块岛的 depth 决定，铺了会拉出贯穿全图的横带。
-- ★ rows 走 RowsOf：既接受整数行数，也接受比例写法（0.01 = 地图高度的 1%）。
    local hardBase = not islandMode
    local floorSpec = terrain.floor
    if hardBase and type(floorSpec) == "table" and type(floorSpec.block) == "string" then
        local id = IdOf(floorSpec.block)
        local n = RowsOf(floorSpec.rows, rows)
        if id > 0 then
            local k
            for k = 0, n - 1 do
                local row2
                if sign > 0 then row2 = k else row2 = (rows - 1) - k end
                cells[#cells + 1] = { row2, id, "deepslate" }
            end
        end
    end
    local ceilSpec = terrain.ceiling
    if hardBase and type(ceilSpec) == "table" and type(ceilSpec.block) == "string" then
        local id = IdOf(ceilSpec.block)
        local n = RowsOf(ceilSpec.rows, rows)
        if id > 0 then
            local k
            for k = 0, n - 1 do
                local row2
                if sign > 0 then row2 = (rows - 1) - k else row2 = k end
                cells[#cells + 1] = { row2, id, "stone" }
            end
        end
    end
-- 群系地表：这一列命中的群系把自己的地表方块铺在"地表往下 surfaceDepth 行"。
-- ★ 必须在硬底硬顶之后、洞窟雕刻之前铺：
--   · 之后铺才能盖住 base 方块（不然地表还是下界岩）
--   · 之前铺才会被 caves 一起挖掉（否则地表会出现一层挖不穿的壳）
-- ★ surfaceRow 是这一列的**真实地表行**（下界是地表岩体的顶，不是天花板），
--   往下数 depth 行，只替换已经有格子的位置，不会凭空造出新地形。
    if biome ~= nil and type(biome.surfaceBlock) == "string"
        and surfaceRow ~= nil and (not islandVoid) then
        local surfId = IdOf(biome.surfaceBlock)
-- 厚度两种写法：数字（行数 / 比例，走 RowsOf）或 { min, max } 区间。
-- 区间写法按列从区间里抽一个厚度：灵魂沙这类地表本来就是 3~4 层，
-- 整片一样厚反而像贴上去的一块板。
        local depth
        local depthSpec = biome.surfaceDepth
        if type(depthSpec) == "table" then
            local dmin = math.max(1, math.floor(tonumber(depthSpec[1]) or 1))
            local dmax = math.max(dmin, math.floor(tonumber(depthSpec[2]) or dmin))
            local roll = Noise01(col, 71, tonumber(biome.salt) or salt)
            depth = dmin + math.floor(roll * (dmax - dmin + 1))
            if depth > dmax then depth = dmax end
        else
            depth = RowsOf(depthSpec, rows)
        end
-- 厚度上限 4：菌岩类仍按配置只铺 1 行，灵魂沙 / 灵魂土这类允许厚层
        if depth > 4 then depth = 4 end
        if surfId > 0 and depth > 0 then
            local k
            for k = 0, depth - 1 do
-- 往下 = 行号沿 sign 的反方向走
                local row2 = surfaceRow + k * (sign < 0 and 1 or -1)
                local i
                for i = 1, #cells do
                    if cells[i][1] == row2 then
                        cells[i][2] = surfId
                        break
                    end
                end
            end
        end
    end
-- 台地湖：把这一段台地顶上的 lakeDepth 行换成岩浆。
-- 湖面 = 本列地表，四周是比它高 gap 行以上的台地壁，所以不会溢出去。
-- 必须在"群系地表"之后执行：先铺地表再倒岩浆，湖底才是玄武岩而不是下界岩。
-- 行号记进 lavaRows，后面的主廊 / 洞窟 / 峡谷都会跳过它们。
    local lavaRows = nil
    if lakeDepth > 0 and surfaceRow ~= nil then
        local lakeId = IdOf("lava")
        if lakeId > 0 then
            local downLake = (sign < 0) and 1 or -1
            local k
            for k = 0, lakeDepth - 1 do
                local row2 = surfaceRow + k * downLake
                if row2 < 0 or row2 >= rows then break end
                local i
                for i = 1, #cells do
                    if cells[i][1] == row2 then
                        cells[i][2] = lakeId
                        lavaRows = lavaRows or {}
                        lavaRows[row2] = true
                        break
                    end
                end
            end
        end
    end
-- 岩浆湖：把岩体里的一块实心格换成岩浆。
-- ★ 玄武岩三角洲用上面的"台地湖"，这一段全局池子对它关闭（biome.noSea）：
--   全局池按绝对行带取池心、再夹到本列地表以下，台地一抬一落，
--   同一潭湖在相邻列就被夹到不同高度，实机就是一堆挂在崖壁上的橙色团块。
-- ★ 第四轮已整体换成"椭圆池"（用户反馈：岩浆应该是从一个点往四周扩散，
--   而不是统一生成在固定层数）。桶内所有列共享同一组池心与半径，
--   half = ry*sqrt(1-(dx/rx)^2) 让相邻列拼成中间最深、两头收尖的一潭湖。
--   历史写法（已废弃，仅注释留档）：surfaceOffset 相对地表偏移定池面、
--   level 绝对比例定池面 —— 两者都是"每列各自决定池面 + 全图等厚"，
--   实机 dump 里岩浆必然挤在一条水平带上。
-- ★ 池子本身不参与后面的 caves 雕刻（岩浆格被挖掉会露出空洞），
--   所以记下这些行号，CarveCaves 会跳过它们。
    local sea = terrain.sea
    if type(sea) == "table" and type(sea.block) == "string" and surfaceRow ~= nil
        and not (biome ~= nil and biome.noSea == true) then
        local seaId = IdOf(sea.block)
        local chance = tonumber(sea.chance) or 0
-- 群系加成（可选）：biome.lavaBonus 乘成"这一段的有效出池概率"，
-- 其它群系没有这个字段，按 0 加成处理。玄武岩三角洲现在走台地湖、不开全局池。
        if biome ~= nil and type(biome.lavaBonus) == "number" then
            local bonus = biome.lavaBonus
            if bonus < 0 then bonus = 0 end
            chance = chance * (1 + bonus)
            if chance > 1 then chance = 1 end
        end
        local seaSalt = tonumber(sea.salt) or (salt + 501)
-- ★★ 池子形状（第四轮重做）：上一版是"每列各自定池面高度 + 全图等厚"，
--    虽然加了两层噪声和抖动，但池面整体仍跟着地表走，实机 Ctrl+P 的 50 行
--    dump 里岩浆全挤在 row 27~36（见 AI_WORK/dump_nether.txt），就是
--    "统一生成在固定层数"，而不是一潭从中心往四周扩散的湖。
--    现在改成**椭圆池**：把地图按列切成若干候选桶（poolSpan 列一个桶），
--    每个桶用噪声一次性决定"有没有池、池心在哪一列、池心行号、横半径、纵半径"，
--    然后每一列用椭圆方程算出自己该有几行岩浆：
--        half = ry * sqrt(1 - (dx/rx)^2)
--    桶内所有列读到的池心/半径完全一致，于是相邻列拼成一整潭
--    "中间最深、两头收尖"的湖，池岸从池心向外自然扩散。
-- ★ 池心行号用 RowOf(绝对比例)，不用 surfaceRow + 偏移：surfaceRow 逐列变化，
--   拿它当池心会让同一潭湖在相邻列错开高度，椭圆被折断成锯齿。池子本就是
--   岩体里的空腔，与地表起伏无关；比例带 poolRowMin~poolRowMax（0=天空侧）
--   默认 0.55~0.94，正好落在岩体内部，不会飘到地表以上的空气里。
-- ★ 池子占用的行号记进 lavaRows，后面的 CarveCaves 会跳过它们 ——
--   否则洞窟噪声会把岩浆挖掉，只在边缘留下零散几格。
        local span = math.max(3, math.floor(tonumber(sea.poolSpan) or 9))
        local rxMax = math.max(2, math.floor(tonumber(sea.poolWidth) or 6))
        local ryMax = math.max(1, math.floor(tonumber(sea.poolHeight) or 4))
        local loRatio = tonumber(sea.poolRowMin) or 0.55
        local hiRatio = tonumber(sea.poolRowMax) or 0.94
        if hiRatio < loRatio then loRatio, hiRatio = hiRatio, loRatio end
-- 群系可覆盖池心纵向带（lavaRowMin / lavaRowMax），没写的群系用 sea 的默认带。
        if biome ~= nil then
            local blo = tonumber(biome.lavaRowMin)
            local bhi = tonumber(biome.lavaRowMax)
            if blo ~= nil then loRatio = blo end
            if bhi ~= nil then hiRatio = bhi end
            if hiRatio < loRatio then loRatio, hiRatio = hiRatio, loRatio end
        end
        if seaId > 0 and chance > 0 then
-- 一个池子的池心最多偏离桶起点 span 列、横半径最多 rxMax 列，
-- 所以只看"当前桶"和左右各一个桶，就能覆盖这一列可能落在的所有池子。
            local baseBucket = math.floor(col / span)
            local bi
            for bi = baseBucket - 1, baseBucket + 1 do
                if Noise01(bi, 21, seaSalt) < chance then
                    local cx = bi * span + math.floor(Noise01(bi, 22, seaSalt) * span)
                    local rx = 2 + math.floor(Noise01(bi, 23, seaSalt) * (rxMax - 1))
                    local ry = 1 + math.floor(Noise01(bi, 24, seaSalt) * ryMax)
                    local dx = col - cx
                    if rx > 0 and dx >= -rx and dx <= rx then
                        local ratio = loRatio + (hiRatio - loRatio) * Noise01(bi, 26, seaSalt)
                        local cy = RowOf(ratio, rows, sign)
-- ★ 池顶不能越过该列地表：地表逐列起伏（本局 row 16~30 都有），
--   池心行号是绝对比例算的，某些列上池子会有一截悬在空气里 ——
--   那几行本来就没有实心格可换，表现出来就是"池面被削平一条直线"。
--   这里把池心往地心方向推，直到整个椭圆都落在地表以下的岩体里。
                        local surf = surfaceRow or 0
                        if sign < 0 then
                            if cy - ry < surf then cy = surf + ry end
                            if cy > rows - 1 then cy = rows - 1 end
                        else
                            if cy + ry > surf then cy = surf - ry end
                            if cy < 0 then cy = 0 end
                        end
                        local t = dx / rx
                        local half = ry * math.sqrt(math.max(0, 1 - t * t))
                        local up = math.floor(half + 0.5)
                        local k
                        for k = -up, up do
                            local row2 = cy + k
                            if row2 >= 0 and row2 < rows then
                                local i
                                for i = 1, #cells do
                                    if cells[i][1] == row2 then
                                        cells[i][2] = seaId
                                        lavaRows = lavaRows or {}
                                        lavaRows[row2] = true
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
-- 洞窟雕刻放在最后：硬底硬顶已经铺好，只删不填，所以地板/天花板不会被挖穿
-- ★ 先挖主洞窟层（保底的可走空间），再跑噪声洞窟（额外的连通支洞）。
--   顺序不能反：主廊要能覆盖噪声挖出来的零散气泡，否则保底空间会被噪声切碎。
    local invBottomRow = nil
    if (not islandMode) and type(terrain.inverted) == "table"
        and type(terrain.inverted.block) == "string" then
-- 倒置岩层的**底行绝对行号**：必须和上面铺岩体时用同一套厚度公式
-- （基础厚度 + 逐列噪声抖动），否则主廊会按错误的顶板定位、把顶板挖穿。
        local invRows = RowsOf(terrain.inverted.rows, rows)
        if IdOf(terrain.inverted.block) > 0 and invRows > 0 then
            local ceilRows = 0
            if type(terrain.ceiling) == "table" then
                ceilRows = RowsOf(terrain.ceiling.rows, rows)
            end
            local amp = tonumber(terrain.inverted.amp) or 0.05
            local scale = math.max(1, math.floor(tonumber(terrain.inverted.scale) or 9))
            local isalt = tonumber(terrain.inverted.salt) or (tonumber(terrain.salt) or 0) + 401
            local bucket = math.floor(col / scale)
            local t = SmoothStep((col % scale) / scale)
            local n1 = Noise01(bucket, 61, isalt)
            local n2 = Noise01(bucket + 1, 61, isalt)
            local blended = (n1 + (n2 - n1) * t) - 0.5
            local wobbleRows = math.floor(blended * 2 * amp * rows + 0.5)
            local thick = invRows + wobbleRows
            local maxThick = rows - ceilRows - 2
            if thick > maxThick then thick = maxThick end
            if thick < 1 then thick = 1 end
            local offset = ceilRows + thick - 1
            if sign > 0 then
                invBottomRow = (rows - 1) - offset
            else
                invBottomRow = offset
            end
        end
    end
    if type(terrain.gallery) == "table" then
        cells = CarveMainGallery(terrain, col, rows, sign, cells, surfaceRow,
            invBottomRow, lavaRows)
    end
    if type(terrain.caves) == "table" then
        cells = CarveCaves(terrain, col, rows, sign, cells, surfaceRow, lavaRows)
    end
    -- [Codex 2026-11-20] Add discontinuous suspended shelves in the Nether gallery.
    local floating = terrain.floating
    if type(floating) == "table" and surfaceRow ~= nil and invBottomRow ~= nil and baseId > 0 then
        local span = math.max(2, math.floor(tonumber(floating.span) or 15))
        local width = math.min(span - 1, math.max(1, math.floor(tonumber(floating.width) or 4)))
        local bucket = math.floor(col / span)
        local saltFloat = tonumber(floating.salt) or 5480
        local start = math.floor(Noise01(bucket, 801, saltFloat) * (span - width + 1))
        local offset = col % span
        local down = sign < 0 and 1 or -1
        local row = surfaceRow - down * math.max(2, math.floor(tonumber(floating.aboveSurface) or 4))
        local between = (surfaceRow - invBottomRow) * down
        if offset >= start and offset < start + width and between >= 8
            and Noise01(bucket, 802, saltFloat) < (tonumber(floating.chance) or 0) then
            local occupied = false
            for i = 1, #cells do if cells[i][1] == row then occupied = true; break end end
            if not occupied and row >= 0 and row < rows then cells[#cells + 1] = { row, baseId } end
        end
    end
-- 群系裂缝（灵魂沙峡谷）：洞窟之后、返回之前，只删不填。
-- 传段区间 [segStart, segEnd]，由它按段均分 1~2 条，不再逐桶掷骰。
-- 第二个返回值 = 实际挖掉的行数：要把这一列的真实地表行跟着下移，
-- 否则贴地表的装饰 / 骨块会落在挖之前的高度，悬在峡谷半空。
    if biome ~= nil and type(biome.crevice) == "table" then
        local carved
        cells, carved = CarveCrevice(biome.crevice, biome, col, rows, sign, cells,
            surfaceRow, lavaRows, segStart, segEnd)
        if (carved or 0) > 0 then
            local downCarve = (sign < 0) and 1 or -1
            surfaceRow = surfaceRow + carved * downCarve
-- 谷底补一层群系地表（灵魂沙 / 灵魂土）：峡谷挖穿了原来那 3~4 行地表层，
-- 不补的话谷底就是裸露的下界岩，和"灵魂沙峡谷"这个名字对不上。
            if type(biome.surfaceBlock) == "string" then
                local surfId = IdOf(biome.surfaceBlock)
                if surfId > 0 then
                    local k
                    for k = 0, 1 do
                        local row2 = surfaceRow + k * downCarve
                        local i
                        for i = 1, #cells do
                            if cells[i][1] == row2 then
                                cells[i][2] = surfId
                                break
                            end
                        end
                    end
                end
            end
        end
    end
-- 第二个返回值 = 这一列"该贴地表装饰的那一行"。
-- ★ 必须显式回带：下界有基岩天花板，靠 SurfaceRowOf 反推会把装饰贴到天花板上。
-- ★ 第三个返回值 invBottomRow = 倒置岩层的底行（贴顶装饰要挂在它下面，见 AttachPatches）
-- ★ 第四个返回值 lakeDepth = 这一列是台地湖（>0 时地表已是岩浆，贴地表斑块要跳过）
    -- [Codex 2026-11-20] Replace scattered biome surface cells without disturbing lakes.
    local scatter = biome and biome.surfaceScatter
    if type(scatter) == "table" and surfaceRow ~= nil and (lakeDepth or 0) <= 0 then
        local roll = Noise01(col, 821, tonumber(scatter.salt) or salt)
        local lavaChance = math.max(0, math.min(1, tonumber(scatter.lava) or 0))
        local magmaChance = math.max(0, math.min(1 - lavaChance, tonumber(scatter.magma) or 0))
        local name = nil
        if roll < lavaChance then name = "lava"
        elseif roll < lavaChance + magmaChance then name = "magma_block" end
        local id = IdOf(name)
        if id > 0 then
            for i = 1, #cells do
                local cell = cells[i]
                if cell[1] == surfaceRow then
                    local def = Blocks.byId and Blocks.byId[cell[2]] or nil
                    if def and def.name ~= "bedrock" and def.liquid == nil then cell[2] = id end
                end
            end
        end
    end
    return cells, surfaceRow, invBottomRow, lakeDepth
end
-- 导出给调试脚本 / 离线复算用（只读调用，不参与运行时逻辑）
Gen.ColumnCells = ColumnCells
-- 一串格子里"最靠天空的那个实心格"的行号：sign<0 取最小 row，sign>0 取最大 row。
-- 装饰要贴的是**真实能站的那一面**，不能用固定行号（下界有基岩天花板）。
local function SkywardSolidRow(cells, sign, skipRows)
    local out = nil
    local i
    for i = 1, #cells do
        local row = cells[i][1]
        if row ~= nil and (skipRows == nil or skipRows[row] ~= true) then
            if out == nil then
                out = row
            elseif sign > 0 then
                if row > out then out = row end
            else
                if row < out then out = row end
            end
        end
    end
    return out
end
-- 地心侧 / 天空侧最靠边的实心格（贴地 / 贴顶装饰用）
local function EarthwardSolidRow(cells, sign)
    local out = nil
    local i
    for i = 1, #cells do
        local row = cells[i][1]
        if row ~= nil then
            if out == nil then
                out = row
            elseif sign > 0 then
                if row < out then out = row end
            else
                if row > out then out = row end
            end
        end
    end
    return out
end
-- 从这一列的格子里挑"最上层实心格"的行号：sign>0 取最大 row，sign<0 取最小 row。
-- 首格直接作为基线赋值，不得与 nil 比较（否则首格就抛错，整列生成中断）。
local function SurfaceRowOf(cells, sign)
    local out = nil
    local i
    for i = 1, #cells do
        local row = cells[i][1]
        if row ~= nil then
            if out == nil then
                out = row
            elseif sign > 0 then
                if row > out then out = row end
            else
                if row < out then out = row end
            end
        end
    end
    return out
end
-- 每批列推进一行的诊断；按列区间节流，避免逐帧刷屏
local function DiagGen(index, cursor, last, done)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, "[MCF.DimGen] dim=" .. index .. " cols " .. cursor .. ".." .. last
            .. " done=" .. tostring(done))
    end
end
-- 布局摘要写日志：群系分段 + 玄武岩台地每条的高度。
-- 贴 log.txt 时可以直接对上截图里是哪一段、台阶是不是按 3~8 行在跳。
local function LogLayout(index, terrain)
    if type(terrain) ~= "table" or type(terrain.biomes) ~= "table" then return end
    local cols = math.floor(tonumber(Grid.Grid.columns) or 0)
    if cols < 1 then return end
    local parts = {}
    local col = 0
    local guard = 0
    while col < cols and guard < 512 do
        guard = guard + 1
        local b, s, e = BiomeAt(terrain, col, cols)
        if b == nil or s == nil or e == nil or e < col then break end
        parts[#parts + 1] = string.format("%d-%d:%s", s, e, tostring(b.key))
        col = e + 1
    end
    local lines = { "[MCF.DimGen] dim=" .. tostring(index)
        .. " biomes " .. table.concat(parts, " | ") }
    local salt = tonumber(terrain.salt) or 0
    local i
    for i = 1, #terrain.biomes do
        local b = terrain.biomes[i]
        local t = TerraceOf(b, salt)
        if t ~= nil then
            local hs = {}
            local n = math.floor(cols / t.span)
            local k
            for k = 0, n do
                hs[#hs + 1] = tostring(TerraceHeight(t, k))
            end
            lines[#lines + 1] = "[MCF.DimGen] terrace " .. tostring(b.key)
                .. " span=" .. tostring(t.span) .. " low/high=" .. tostring(t.low)
                .. "/" .. tostring(t.high) .. " heights=" .. table.concat(hs, ",")
        end
    end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        local k
        for k = 1, #lines do MCF_Invoke(Util.LogBoth, lines[k]) end
    end
end
-- 生成收尾：装饰扩散、矿脉与结构只在 done 由 false 变 true 的那一帧注入一次
local function FinishGeneration(index)
    local def = Dim.DefByIndex(index)
    LogLayout(index, def and def.terrain)
    local decor = Gen.SpreadPatches(index)
    local ores = Gen.ScatterBlobs(index)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, "[MCF.DimGen] dim=" .. tostring(index)
            .. " decorSpread=" .. tostring(decor) .. " oreCells=" .. tostring(ores))
    end
    if type(Structure) == "table" and type(Structure.InjectDim) == "function" then
        MCF_Invoke(Structure.InjectDim, index)
    end
end
-- 群系过滤：patch.biomes 是"只在这些群系里生成"的白名单（写群系 key）。
-- 需求6：之前 18 条 patch 在全维度无差别生效，猩红菌岩/诡异菌岩/菌类/根须
-- 全混在一起刷，玩家看到的就是"每个群系都掺着别的群系方块"。
-- 现在按列算出该列属于哪个群系，只有白名单命中（或没写白名单）才落这一格。
-- ★ 返回 true = 允许落。白名单缺失或不是表时一律允许，保持既有维度（主世界）
--   的声明式配置完全不受影响 —— 这是"只收窄、不放开"的兼容做法。
local function PatchAllowedForBiome(patch, biome)
    local list = patch.biomes
    if type(list) ~= "table" then return true end
    local key = (type(biome) == "table") and biome.key or nil
    if key == nil then return false end
    local i
    for i = 1, #list do
        if list[i] == key then return true end
    end
    return false
end
local function AttachPatches(terrain, col, rows, cols, sign, cells, surfaceRow, invBottomRow,
    lakeDepth)
    local patches = terrain.patches
    if type(patches) ~= "table" then return end
    local salt = tonumber(terrain.salt) or 0
-- 这一列属于哪个群系：与 ColumnCells 的群系地表用的是同一个纯函数（同参数同结果），
-- 所以"地表铺了猩红菌岩"和"地表点缀猩红菌索"必然落在同一列上，不会错位。
    local biome = nil
    if type(cols) == "number" then biome = BiomeAt(terrain, col, cols) end
-- 需求3：下界最高一格必须是纯基岩。ceiling 段铺出来的那几行是"硬顶"，
-- 但它和 inverted 段一样只是 cells 里的普通格子，SkywardSolidRow 会把它当成
-- "最靠天空的实心格"选回去 —— 于是萤石/垂泪藤被写进基岩盖那一行，基岩层花纹全部顶掉。
-- 这里先把硬顶占用的行号收集成集合，交给 SkywardSolidRow 的 skipRows 排除，
-- 让贴顶装饰落在硬顶内侧（倒置岩层底面），既满足注释里的设计意图，又不动基岩。
    local ceilingRows = nil
    if type(terrain.ceiling) == "table" and terrain.ceiling.block ~= nil then
        local ceilCount = RowsOf(terrain.ceiling.rows, rows)
        if ceilCount ~= nil and ceilCount > 0 then
            ceilingRows = {}
            local k
            for k = 0, ceilCount - 1 do
-- 与 ColumnCells 的 ceiling 段保持同一个换行公式，sign>0 时行号大的那头才是天空
                ceilingRows[(sign > 0) and ((rows - 1) - k) or k] = true
            end
        end
    end
    local i
    for i = 1, #patches do
        local patch = patches[i]
        if type(patch) == "table" and type(patch.block) == "string"
            and PatchAllowedForBiome(patch, biome) then
            local psalt = tonumber(patch.salt) or salt
            local chance = tonumber(patch.chance) or 0
-- 台地湖那一列的地表已经是岩浆：贴地表的斑块（磨制 / 平滑玄武岩）不能盖到湖面上，
-- 否则湖里会冒出一格格石头。挂在空气里的装饰（decor）不受影响。
            if (lakeDepth or 0) > 0 and patch.on == "surface" and patch.decor ~= true then
                chance = 0
            end
            if chance > 0 and Noise01(col, i, psalt) < chance then
                local id = IdOf(patch.block)
                if id > 0 then
                    local target
-- 贴顶：挂在**倒置岩层的底面**（下界岩下沿），而不是紧贴基岩盖的那一行。
-- ★ 第四轮修的就是这里：上一版用 SkywardSolidRow 取"最靠天空的实心格"，
--   只把硬顶（第 0 行基岩）排除掉，于是选中的是倒置岩层最上面那一行 ——
--   实机看上去萤石就长在基岩层下面（用户反馈"萤石生成在了基岩层下方"）。
--   现在改成直接用 ColumnCells 回带的 invBottomRow：那正是倒置岩层朝地心的
--   最后一行，萤石/垂泪藤写在这里就是"从洞顶垂下来"，这才是原版的挂法。
--   没有倒置岩层的维度（例如末地空岛）退回老逻辑，行为不变。
                        if patch.on == "ceiling" then
                            if invBottomRow ~= nil then
-- ★ 挂"倒置岩层底面之下"那一格（朝地心方向 +1），而不是底面本身：
--   写底面会把那格下界岩顶掉，看起来像"嵌在石头里"；
--   写到它下面那一格才是原版那样"悬在洞顶下方"的萤石簇。
                                local hangRow = invBottomRow + ((sign < 0) and 1 or -1)
                                if hangRow >= 0 and hangRow < rows then
                                    target = hangRow
                                else
                                    target = invBottomRow
                                end
                            else
                                target = SkywardSolidRow(cells, sign, ceilingRows)
                            end
                        elseif patch.on == "floor" then
                            target = EarthwardSolidRow(cells, sign)
                        else
                            target = surfaceRow
-- ★★ 装饰方块（菌索 / 根须 / 菌类 / 藤蔓）必须落在**地表之上的空格**里，
--    不能顶掉地表那一格：用户反馈"地表方块生成的不对 怎么是两层"，
--    截图里同一列能看到"厚菌岩 + 薄装饰 + 又一格菌岩"，就是因为同一列的
--    地表先被群系铺成菌岩，又被 surface 装饰 patch 覆盖成非实心方块，
--    再往下又是菌岩 —— 视觉上就是两条青绿色带夹一层别的颜色。
--    这里把 patch.decor = true 的落点抬到地表之上（sign 方向的天侧一格）。
                            if patch.decor == true and surfaceRow ~= nil then
                                target = surfaceRow + sign
                            end
                        end
-- ★★ 钟乳石长度：用户反馈"萤石生成怎么只有一个方块？能不能弄成跟钟乳石一样"。
--    旧写法每个 patch 每列只 append 一格。现在支持 patch.length（上限行数），
--    长度用 Noise01 按列键控，从落点沿地心方向逐格 append，
--    于是每一列都能得到 1..length 格长短不一的垂挂，才是原版萤石簇的样子。
                        local length = math.floor(tonumber(patch.length) or 1)
                        if target ~= nil then
                            local inward = (sign < 0) and 1 or -1
-- ★★ 挂件（贴顶装饰 / 地表装饰）必须长在**空气**里，不能压在岩体上：
--   gallery.ceilingGap 会在倒置岩层底下留 1~2 行顶板，贴顶落点常常正好压在那行
--   下界岩上。旧写法直接 append 同一行号，等于把顶板那格改成萤石 ——
--   实机上看着就是"萤石嵌在石头里"而不是"从洞顶垂下来"。
--   这里先沿地心方向找第一个空位，从那里开始长。
--   落地的 patch（floor / surface 铺块）不走这条路：它们本来就是要覆盖那一格。
-- 生长方向：贴顶挂件朝地心（垂下来），地表装饰朝天（冒出去），
-- 二者正好相反 —— 都用 inward 会让地表装饰往土里扎。
                            local growDir = inward
                            local hanging = (patch.on == "ceiling")
                            if patch.decor == true then
                                growDir = -inward
                                hanging = true
                            end
                            local base = target
                            if hanging then
                                base = nil
                                local probe = 0
                                while probe < rows do
                                    local r = target + probe * growDir
                                    if r < 0 or r >= rows then break end
                                    local occupied = false
                                    local c
                                    for c = 1, #cells do
                                        if cells[c][1] == r then occupied = true; break end
                                    end
                                    if not occupied then base = r; break end
                                    probe = probe + 1
                                end
                            end
                            if base ~= nil then
                                local n = 1
                                if length > 1 then
                                    n = 1 + math.floor(Noise01(col, i * 31, psalt) * length)
                                    if n > length then n = length end
                                end
                                local j
                                for j = 0, n - 1 do
                                    local r = base + j * growDir
                                    if r < 0 or r >= rows then break end
-- 碰到实心格就收尖（钟乳石末端就是这么变细的），别把岩体捅穿
                                    local blocked = false
                                    local c
                                    for c = 1, #cells do
                                        if cells[c][1] == r then blocked = true; break end
                                    end
                                    if blocked then break end
                                    cells[#cells + 1] = { r, id }
                                end
                            end
                        end
                end
            end
        end
    end
end
-- 生成一个维度（分帧）：返回 { done, cursor, total }
function Gen.Step(dim)
    if type(data) ~= "table" then return { done = false, cursor = 0, total = 0 } end
    local index = tonumber(dim) or 0
    if index <= 0 then return { done = true, cursor = 0, total = 0 } end
    local def = Dim.DefByIndex(index)
    local terrain = def and def.terrain
    if type(terrain) ~= "table" then
-- 没声明地形：该维度是空的，直接算完成（不阻塞其它维度）
        local slot0 = StateOf(index)
        if slot0 ~= nil then slot0.done = true end
        return { done = true, cursor = 0, total = 0 }
    end
    local slot = StateOf(index)
    if slot == nil or slot.done == true then
        return { done = true, cursor = slot and slot.cursor or 0, total = 0 }
    end
    local GridGrid = Grid.Grid
    local rows = math.floor(tonumber(GridGrid.rows) or 0)
    local cols = math.floor(tonumber(GridGrid.columns) or 0)
    if rows < 1 or cols < 1 then return { done = false, cursor = 0, total = cols } end
    local sign = SkyStep()
    local bandMap = BandBlocks(terrain, rows, sign)
    local cursor = math.max(0, math.floor(tonumber(slot.cursor) or 0))
    if cursor >= cols then
        slot.done = true
        FinishGeneration(index)
        return { done = true, cursor = cursor, total = cols }
    end
    local last = math.min(cols - 1, cursor + Gen.ColumnsPerFrame - 1)
    Blocks.EnsureDim(index)
-- 这一批列的地表行记进本机缓存：FinishGeneration 撒矿时要按它避开地表
    local surfaceCache = SurfaceCache(index)
    Blocks.WithViewDim(index, function()
        local col
        for col = cursor, last do
            local cells, surfaceRow, invBottomRow, lakeDepth = ColumnCells(terrain, col, rows, cols, sign, bandMap)
-- 装饰落点用 ColumnCells 回带的真实地表行：
-- 下界有基岩天花板，用 SurfaceRowOf 反推会把"地表"判到天花板上去
            if surfaceRow == nil then surfaceRow = SurfaceRowOf(cells, sign) end
            surfaceCache[col] = surfaceRow
            AttachPatches(terrain, col, rows, cols, sign, cells, surfaceRow, invBottomRow, lakeDepth)
            local k
            for k = 1, #cells do
                local cell = cells[k]
                Blocks.Place(col, cell[1], cell[2], cell[3])
            end
            slot.placed = (tonumber(slot.placed) or 0) + #cells
        end
    end)
    slot.cursor = last + 1
    local wasDone = slot.done == true
    if slot.cursor >= cols then slot.done = true end
    if slot.done == true and not wasDone then FinishGeneration(index) end
    if slot.cursor % Gen.ColumnsPerFrame == 0 or slot.done == true then
        DiagGen(index, cursor, last, slot.done)
    end
    return { done = slot.done == true, cursor = slot.cursor, total = cols }
end
-- 矿脉 / 团块：生成完成后在固体区撒一次（确定性抽样，不碰共享随机池）
-- 八方向邻居：矿脉按广度优先向外长成团，形状与主世界 ore/generate.lua 的
-- GrowBlob 一致，而不是沿单列上下排成竖条。
local BLOB_DIRS = {
    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
}
-- 矿脉只替换宿主岩（地形主体 / 倒置岩层 / 各岛材质），
-- 不碰空气、液体、基岩、群系地表与装饰方块
local function BlobHosts(terrain)
    local hosts = {}
    local function Add(name)
        if type(name) ~= "string" or name == "" then return end
        local id = IdOf(name)
        if id > 0 then hosts[id] = true end
    end
    Add(terrain.base)
    if type(terrain.inverted) == "table" then Add(terrain.inverted.block) end
-- 群系覆盖填充岩（如玄武岩三角洲的 baseBlock = blackstone）也算矿脉宿主，
-- 否则那一段的岩体不是 terrain.base，矿脉会一个都长不出来。
    if type(terrain.biomes) == "table" then
        local i
        for i = 1, #terrain.biomes do
            local b = terrain.biomes[i]
            if type(b) == "table" then Add(b.baseBlock) end
        end
    end
    if type(terrain.islands) == "table" then
        local i
        for i = 1, #terrain.islands do
            local isl = terrain.islands[i]
            if type(isl) == "table" then Add(isl.base) end
        end
    end
    return hosts
end
-- 从 (col,row) 长一团 size 格的矿，返回实际铺下的格数。
-- 起点不是宿主岩时先在上下左右找一格；随后八方向 BFS 扩张，
-- 每格的扩张顺序由 Noise01 决定（引擎确定性随机 + 键控缓存，不用哈希）。
-- 只有仍是宿主岩的格子能被替换，所以矿脉不会长进空气、液体或其它方块。
-- surfaceCache / down：整张"列 -> 地表行"表与"向下"的行号方向。
-- ★ 必须按**每一格所在列**查地表，不能只用起点那一列：台地每 6 列就跳
--   3~8 行，矿脉横向长 2~5 格时很容易越过隔壁那条更高的台地顶，
--   用起点的地表判定就会把矿石顶到隔壁台地的地面上（实机截图里地表冒矿）。
-- [Codex 2026-11-20] Check biome restrictions for every cell, not just the seed.
local function GrowBlob(hosts, id, bsalt, stream, col, row, size, surfaceCache, down, allowed)
    local placed = 0
    local queue, qhead = {}, 1
    local step = down or 1
    local function SurfaceAt(c)
        if type(surfaceCache) == "table" then return surfaceCache[c] end
        if type(surfaceCache) == "number" then return surfaceCache end
        return nil
    end
    local function Try(c, r)
        if placed >= size then return false end
        if not Grid.Grid.InRange(c, r) then return false end
        if allowed ~= nil and not allowed(c) then return false end
-- 地表（含地表以下两行）不长矿：否则矿会顶在玄武岩台地顶或地面上，一眼就看见
        local sr = SurfaceAt(c)
        if sr ~= nil then
            local depthBelow = (r - sr) * step
            if depthBelow >= 0 and depthBelow < 2 then return false end
        end
-- Blocks.At 返回方块类型 id；Blocks.IdAt 是每格唯一的实例编号，不能拿来比类型
        if not hosts[Blocks.At(c, r)] then return false end
        if not Blocks.Place(c, r, id) then return false end
        placed = placed + 1
        queue[#queue + 1] = { c, r }
        return true
    end
    if not Try(col, row) then
        local found = false
        local d
        for d = 1, 4 do
            if Try(col, row + d) or Try(col, row - d)
                or Try(col + d, row) or Try(col - d, row) then
                found = true
                break
            end
        end
        if not found then return 0 end
    end
    local tries = 0
    local maxTries = size * #BLOB_DIRS * 3
    while placed < size and qhead <= #queue and tries < maxTries do
        local cur = queue[qhead]
        qhead = qhead + 1
        local cc, cr = cur[1], cur[2]
        local startDir = 1 + math.floor(Noise01(cc, stream, bsalt) * #BLOB_DIRS)
        if startDir > #BLOB_DIRS then startDir = #BLOB_DIRS end
        local k
        for k = 0, #BLOB_DIRS - 1 do
            if placed >= size then break end
            tries = tries + 1
            local dir = BLOB_DIRS[1 + ((startDir - 1 + k) % #BLOB_DIRS)]
            Try(cc + dir[1], cr + dir[2])
        end
    end
    return placed
end
-- 贴顶挂件扩散：萤石这类装饰落点生成后，从每个落点向四周的空气里
-- 再随机长 1~spread 格，形成一小簇而不是一条竖线。
-- 逐列生成阶段不能横向写别的列（可能还没生成），所以放在收尾阶段跑一次；
-- 随机值同样来自 Noise01 键控缓存，各端结果一致。
function Gen.SpreadPatches(dim)
    local index = tonumber(dim) or 0
    if index <= 0 then return 0 end
    local def = Dim.DefByIndex(index)
    local terrain = def and def.terrain
    if type(terrain) ~= "table" then return 0 end
    local patches = terrain.patches
    if type(patches) ~= "table" then return 0 end
    local slot = StateOf(index)
    if slot == nil or slot.spreadDone == true then return 0 end
    local rows = math.floor(tonumber(Grid.Grid.rows) or 0)
    local cols = math.floor(tonumber(Grid.Grid.columns) or 0)
    if rows < 1 or cols < 1 then return 0 end
    local placed = 0
    Blocks.WithViewDim(index, function()
        local i
        for i = 1, #patches do
            local patch = patches[i]
            if type(patch) == "table" and type(patch.block) == "string" then
                local spread = math.floor(tonumber(patch.spread) or 0)
                local id = IdOf(patch.block)
                local salt = tonumber(patch.salt) or 0
                if spread > 0 and id > 0 then
-- 先收齐这一种方块当前的所有格子作为种子，再逐颗向外长，
-- 避免同一轮里越滚越多（扩散量只由 spread 决定）
                    local anchors = {}
                    Blocks.Each(function(c, r, t)
                        if t == id then anchors[#anchors + 1] = { c, r } end
                    end)
                    local ai
                    for ai = 1, #anchors do
                        local seed = anchors[ai]
                        local want = 1 + math.floor(Noise01(ai, i * 43, salt) * spread)
                        if want > spread then want = spread end
                        local cluster = { { seed[1], seed[2] } }
                        local grown = 0
                        local tries = 0
                        while grown < want and tries < want * 12 do
                            tries = tries + 1
                            local pick = 1 + math.floor(Noise01(ai * 131 + tries, i * 47, salt)
                                * #cluster)
                            if pick > #cluster then pick = #cluster end
                            local from = cluster[pick]
                            local dirIdx = 1 + math.floor(Noise01(ai * 131 + tries, i * 53, salt)
                                * #BLOB_DIRS)
                            if dirIdx > #BLOB_DIRS then dirIdx = #BLOB_DIRS end
                            local dir = BLOB_DIRS[dirIdx]
                            local nc, nr = from[1] + dir[1], from[2] + dir[2]
                            if Grid.Grid.InRange(nc, nr) and Blocks.At(nc, nr) == 0 then
                                if Blocks.Place(nc, nr, id) then
                                    cluster[#cluster + 1] = { nc, nr }
                                    grown = grown + 1
                                    placed = placed + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    slot.spreadDone = true
    return placed
end
-- 矿脉群系白名单：blob.biomes 写了就只在这些群系里出脉；
-- 没写 / 该维度没有群系表时照旧全维度生效（主世界、末地行为不变）。
local function BlobBiomeAllowed(blob, terrain, col, cols)
    local list = blob.biomes
    if type(list) ~= "table" or #list == 0 then return true end
    local biome = BiomeAt(terrain, col, cols)
    local key = (type(biome) == "table") and biome.key or nil
    if type(key) ~= "string" then return false end
    local i
    for i = 1, #list do
        if list[i] == key then return true end
    end
    return false
end
function Gen.ScatterBlobs(dim)
    local index = tonumber(dim) or 0
    if index <= 0 then return 0 end
    local def = Dim.DefByIndex(index)
    local terrain = def and def.terrain
    if type(terrain) ~= "table" then return 0 end
    local blobs = terrain.blobs
    if type(blobs) ~= "table" then return 0 end
    local slot = StateOf(index)
    if slot == nil or slot.blobsDone == true then return 0 end
    local GridGrid = Grid.Grid
    local rows = math.floor(tonumber(GridGrid.rows) or 0)
    local cols = math.floor(tonumber(GridGrid.columns) or 0)
    if rows < 1 or cols < 1 then return 0 end
    local sign = SkyStep()
    local hosts = BlobHosts(terrain)
    local surfaceCache = Gen.SurfaceRows[tostring(index)] or {}
    local down = (sign < 0) and 1 or -1
    local placed = 0
    Blocks.WithViewDim(index, function()
        local i
        for i = 1, #blobs do
            local blob = blobs[i]
            if type(blob) == "table" and type(blob.block) == "string" then
                local id = IdOf(blob.block)
                local chance = tonumber(blob.chance) or 0
                local bsalt = tonumber(blob.salt) or 0
-- rolls = 每列独立掷骰次数：6 次 = 期望矿脉数量是原来的 6 倍。
-- 用"多次掷骰"而不是把 chance 直接乘上去：chance 不会被 1 封顶，倍数准确。
                local rolls = math.floor(tonumber(blob.rolls) or 1)
                if rolls < 1 then rolls = 1 end
                if id > 0 and chance > 0 then
                    local sizeMin = 1
                    local sizeMax = 1
                    if type(blob.size) == "table" then
                        sizeMin = math.max(1, math.floor(tonumber(blob.size[1]) or 1))
                        sizeMax = math.max(sizeMin, math.floor(tonumber(blob.size[2]) or sizeMin))
                    end
                    local band = blob.row
                    local col
                    for col = 0, cols - 1 do
                        local v
                        for v = 1, rolls do
-- 每次掷骰用自己的键：v=1 与原单次掷骰的键完全一致，其它矿行为不变
                            local keyBase = i * 7 + (v - 1) * 31
                            if BlobBiomeAllowed(blob, terrain, col, cols)
                                and Noise01(col, keyBase, bsalt) < chance then
-- 落点行：比例带内再抽一次，避免整条矿脉压在同一行
                                local lo, hi = 0.15, 0.9
                                if type(band) == "table" then
                                    lo = tonumber(band[1]) or lo
                                    hi = tonumber(band[2]) or hi
                                end
                                local t = Noise01(col, keyBase + 1, bsalt)
                                local ratio = lo + (hi - lo) * t
                                local row = RowOf(ratio, rows, sign)
                                local n = sizeMin + math.floor(Noise01(col, keyBase + 2, bsalt)
                                    * (sizeMax - sizeMin + 1))
-- 宿主容错：目标行常常落在主廊 / 洞窟里，往地心方向顺延最多 probe 行，
-- 找到第一格宿主岩再开始长
                                local hostProbe = math.max(0, math.floor(tonumber(blob.probe) or 8))
                                local hostRow = nil
                                local probe
                                for probe = 0, hostProbe do
                                    local r = row + probe * down
                                    if hosts[Blocks.At(col, r)] then
                                        hostRow = r
                                        break
                                    end
                                end
                                if hostRow ~= nil then
                                    placed = placed + GrowBlob(hosts, id, bsalt,
                                        i * 17 + 3 + (v - 1) * 7, col, hostRow, n,
                                        surfaceCache, down, function(c)
                                            return BlobBiomeAllowed(blob, terrain, c, cols)
                                        end)
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    slot.blobsDone = true
    return placed
end
-- 换局清空进度（data.mcfGen 由引擎按局清理，这里只清本机缓存）
function Gen.Reset()
    noiseCache = {}
    Gen.SurfaceRows = {}
end
-- 收集地形规格里用到的全部方块名
local function NamesOf(terrain, out)
    if type(terrain) ~= "table" then return out end
    local function Add(name)
        if type(name) == "string" and name ~= "" then out[name] = true end
    end
    Add(terrain.base)
    Add(terrain.open)
    local function ScanList(list, field)
        if type(list) ~= "table" then return end
        local i
        for i = 1, #list do
            local item = list[i]
            if type(item) == "table" then Add(item[field or "block"]) end
        end
    end
    ScanList(terrain.bands)
    ScanList(terrain.patches)
    ScanList(terrain.blobs)
    ScanList(terrain.islands)
-- 岛屿可以各自换材质，名字也要参与 Ready 校验
    if type(terrain.islands) == "table" then
        local i
        for i = 1, #terrain.islands do
            local isl = terrain.islands[i]
            if type(isl) == "table" then
                Add(isl.base)
                Add(isl.open)
            end
        end
    end
    if type(terrain.floor) == "table" then Add(terrain.floor.block) end
    if type(terrain.ceiling) == "table" then Add(terrain.ceiling.block) end
    if type(terrain.sea) == "table" then Add(terrain.sea.block) end
-- 倒置岩层与群系地表也引用方块名，同样要参与 Ready 校验，
-- 否则这些方块还没注册就会先开生成，地表会被当成空气跳过留下空洞
    if type(terrain.inverted) == "table" then Add(terrain.inverted.block) end
    if type(terrain.biomes) == "table" then
        local i
        for i = 1, #terrain.biomes do
            local b = terrain.biomes[i]
            if type(b) == "table" then
                Add(b.surfaceBlock)
                -- [Codex 2026-11-20] Wait for biome interior and ceiling blocks too.
                Add(b.baseBlock)
                Add(b.invertedBlock)
                -- [Codex 2026-11-20] Surface scatter references these registered blocks.
                if type(b.surfaceScatter) == "table" then Add("lava"); Add("magma_block") end
            end
        end
    end
    return out
end
-- 该维度是否可以开始生成：规格里用到的方块都已注册
-- 拓展模组注册方块要重试若干帧，太快开始生成会把这些方块当空气跳过
function Gen.Ready(dim)
    local index = tonumber(dim) or 0
    if index <= 0 then return false end
    local def = Dim.DefByIndex(index)
    if def == nil then return false end
    local terrain = def.terrain
    if type(terrain) ~= "table" then return true end
    local names = NamesOf(terrain, {})
    local missing = 0
    local name
    for name in pairs(names) do
        if IdOf(name) <= 0 then missing = missing + 1 end
    end
    return missing == 0
end
-- 物理帧入口：维度地形不再后台预生成，只推进玩家正在进入的那一个维度
-- 会话由 Dim.Init 持有，Session 为空时本函数什么也不做
function Gen.Frame(frame)
    if Dim.Init == nil or type(Dim.Init.Frame) ~= "function" then return false end
    local ok, done = MCF_Invoke(Dim.Init.Frame, frame)
    if not ok then return false end
    return done == true
end
-- 全部维度是否都生成完（HUD / 加载界面用）
function Gen.Pending()
    local root = Dim.Root()
    if root == nil then return 0 end
    local order = root.order or {}
    local n = 0
    local i
    for i = 1, #order do
        local def = root.defs[order[i]]
        if def ~= nil then
            local index = tonumber(def.index) or 0
            if index > 0 and type(def.terrain) == "table" then
                local slot = StateOf(index)
                if slot ~= nil and slot.done ~= true then n = n + 1 end
            end
        end
    end
    return n
end
