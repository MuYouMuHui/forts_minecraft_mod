local __MCF_SCOPE = MCFModules.terrain_source -- 本机模块上下文
-- 前置分片声明的共用依赖
local S = __MCF_SCOPE.S
local GridGrid = __MCF_SCOPE.GridGrid
local Util = __MCF_SCOPE.Util
local GenerateColumn = __MCF_SCOPE.GenerateColumn
local LNum = __MCF_SCOPE.LNum
local LClamp = __MCF_SCOPE.LClamp
local SkyNature = __MCF_SCOPE.SkyNature
local SkyTierOf = __MCF_SCOPE.SkyTierOf
local SkyEffCfg = __MCF_SCOPE.SkyEffCfg
local SkyRandInt = __MCF_SCOPE.SkyRandInt
local SkyRandFloat = __MCF_SCOPE.SkyRandFloat
function S.GenerateSkyIslands(seed)
    S.seed = seed or 0
    S.mode = S.MODE_SKY
    S.waveStyle = "skyisland"
    S.reliefRatio = nil
    S.runs = {}
    S.cellCount = 0
    S.topMin, S.topMax = nil, nil
    S.boundTop, S.boundBottom = nil, nil
    local rows = GridGrid.rows
    local columns = GridGrid.columns
    if rows == nil or rows < 16 or columns == nil or columns < 16 then
        S.islands = nil
        S.active = true
        return false
    end
    -- 配置：优先用 Mode.config.BedWars，缺了就按内置默认值
    local cfg = (type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table") and Mode.config.BedWars or {}
    -- ★ 家岛宽度要按"基础配置"拟合（不受大小投票影响），先把合并前的
    -- 原始配置留一份 —— 见下面 shapes 循环里 i == 1 分支的解耦说明。
    local baseCfg = cfg
    -- ★ 投票档位合并：空岛大小（SizeTiers）/ 波动高度（HeightTiers）。
    -- 这里用同名 local 覆盖上面的 cfg —— 函数内后续所有 cfg 引用（宽度 /
    -- 间隙 / 深度 / SkyNature / BedYJitter）自动读到投票后的生效值，
    -- 而全局 Mode.config 本体一个字都不动（它跨局共享）。
    do
        local sizeTier = SkyTierOf(cfg, "SizeTiers", "SizeTierDefault",
            "mcfBWIslandSize", "islandsize")
        local heightTier = SkyTierOf(cfg, "HeightTiers", "HeightTierDefault",
            "mcfBWHeightVar", "heightvar")
        cfg = SkyEffCfg(cfg, sizeTier, heightTier)
    end
    -- 本局岛屿数量：详情投票结算一定早于本函数（api/02_generation.lua:328-372），
    -- 所以读 data.mcfBWIslandCount / data.mcfDetail.islandcount 即可拿到确定值。
    local wanted = 0
    if type(data) == "table" then
        wanted = math.floor(tonumber(data.mcfBWIslandCount) or 0)
        if wanted <= 0 and type(data.mcfDetail) == "table" then
            wanted = math.floor(tonumber(data.mcfDetail.islandcount) or 0)
        end
    end
    if wanted < 3 then wanted = math.floor(tonumber(cfg.DefaultIslandCount) or 5) end
    if wanted < 3 then wanted = 3 end
    -- ★ 只保留奇数档：奇数才有唯一一座正中央岛，资源环 1-2-3-2-1 才成立
    if wanted % 2 == 0 then wanted = wanted + 1 end
    -- 岛宽 / 间隙 / 岛心间距：与投票端同一份公式（S.IslandWidthFor）。
    -- 地图太窄时按 2 递减降档（每次减 2 = 仍然是奇数，中央岛不会跑掉）。
    local islandW, gap, pitch = 0, 0, 0
    while wanted > 5 do
        islandW, gap, pitch = S.IslandWidthFor(columns, wanted, cfg)
        if (tonumber(islandW) or 0) > 0 then break end
        wanted = wanted - 2
    end
    islandW, gap, pitch = S.IslandWidthFor(columns, wanted, cfg)
    if (tonumber(islandW) or 0) <= 0 then
        -- 极窄地图：5 岛都放不下时按 2 递减降级（3 岛仍然有唯一的中央岛），
        -- 宽度按破例公式算，不再守 IslandWidthMin。
        wanted = 5
        while wanted > 3 and (wanted * 3 + (wanted - 1)) > columns do
            wanted = wanted - 2
        end
        islandW = S.IslandForceWidth(columns, wanted, cfg)
        gap = S.IslandMetrics(columns, cfg)
        -- 岛心间距还要单独夹一次，否则破例宽度 + 最小间隙仍可能铺出地图
        pitch = math.min(islandW + gap,
            math.floor((columns - islandW) / math.max(1, wanted - 1)))
        if pitch < islandW + 1 then pitch = islandW + 1 end
        Util.LogBoth("sky islands: map too narrow, fallback islands="
            .. tostring(wanted) .. " w=" .. tostring(islandW),
            L"[MCF] 空岛: 地图过窄，降级为 ", wanted, L" 岛，岛宽 ", islandW)
    end
    islandW = math.max(3, math.floor(tonumber(islandW) or 0))
    gap = math.max(1, math.floor(tonumber(gap) or 2))
    pitch = math.max(islandW + 1, math.floor(tonumber(pitch) or 0))
    -- 家岛贴边留白（HomeEdgeMargin）：定位与"中央岛放不放得下"共用同一个值
    local _, edge = S.IslandMetrics(columns, cfg)
    if edge < 0 then edge = 0 end
    local bedRatio = tonumber(cfg.BedYRatio) or 0.55
    local jitter = tonumber(cfg.BedYJitter) or 0.015  -- 兜底值与 config/mode.lua 现值一致
    local yOffset = math.max(1, math.floor(tonumber(cfg.TerrainYOffsetFromBed) or 1))
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    if up == 0 then up = 1 end
    -- 每座岛的左边列号（奇数岛时钉住中央那座，严格镜像对称）
    local lefts = S.IslandLeftEdges(columns, wanted, islandW, pitch, cfg)
    if #lefts < wanted then
        -- 布局返回空：退化成等距摆放，保证每局一定有岛
        local span = islandW * wanted + gap * (wanted - 1)
        local startCol = math.max(0, math.floor((columns - span) * 0.5))
        lefts = {}
        for i = 1, wanted do
            lefts[i] = startCol + (i - 1) * (islandW + gap)
        end
    end
    local recipe = S.IslandRecipe(wanted)
    -- ★ 自然化参数：Mode.config.BedWars.Nature（字段缺省回退 Level 预设）
    local nat = SkyNature(cfg)
    -- 本局地图主题：从随机池抽一次引擎随机（各端同序），主题的自然化覆盖合进 nat
    local themeId, themeDef = S.SkyThemePick()
    nat = S.SkyThemeNature(themeDef, nat)
    local wMin = math.max(3, math.floor(LNum(cfg, "IslandWidthMin", 6)))
    local wMax = math.max(wMin, math.floor(LNum(cfg, "IslandWidthMax", 18)))
    local mid = math.floor(wanted * 0.5) + 1
    -- 中央岛必须比其它所有岛都大（含两座家岛）。
    -- · CenterWidthBonus = 中央岛相对野岛骨架宽的加成（格）；
    -- · CenterGapWeight = 中央岛两侧虚空相对"普通岛间虚空"的倍率，
    -- 1 = 一样宽，>1 = 中央岛周围更空（原口径下其它空岛离中岛太近）。
    -- 两者都只影响生成端的定位 / 宽度，容量账在 S.IslandWidthFor 里对齐。
    local centerBonus = math.max(0, math.floor(LNum(cfg, "CenterWidthBonus", 5)))
    local centerGapWeight = LNum(cfg, "CenterGapWeight", 1.5)
    if centerGapWeight < 1 then centerGapWeight = 1 end
    local centerWanted = islandW + centerBonus
    if centerWanted < 3 then centerWanted = 3 end
    local islands = {}
    S.islands = islands
    S.minCol = 0
    S.maxCol = columns - 1
    -- ★ 镜像策略：只为左半（含中央岛）掷随机数，右半复用镜像值 ——
    -- 岛对 (i, wanted+1-i) 的宽度 / 高度 / 轮廓严格镜像，蓝红地形对称，
    -- 随机消耗也减半。中央岛轮廓自镜像（左半翻到右半）。
    local shapes = {}
    -- ★ 家岛（初始岛屿）宽度与"空岛大小"投票解耦（用户需求：大小投票不应
    -- 影响初始岛屿的大小）：家岛只按基础配置（baseCfg，不吃 SizeTiers 对
    -- 宽度 / 间隙的覆盖）拟合 —— 地图放不下时用破例公式兜底，宽度随物理
    -- 容量收缩。标称宽 + HomeWidthBonus 后夹到
    -- [基础IslandWidthMin+1, 基础IslandWidthMax+HomeWidthBonus]；
    -- 上限放行加宽位（正好是 IslandWidthFor 容量公式给两座家岛预留的
    -- bonus2 空间），默认档家岛因此恒为 17 格宽。
    -- 已取消 —— 家岛固定后它会把大档位压死到和中档一样大，投票失效。
    -- 代价：大档位下野岛可以比家岛宽（小 / 中档仍严格最宽）。
    for i = 1, mid do
        local w
        if i == 1 then
            local bonus = math.max(0, math.floor(LNum(baseCfg, "HomeWidthBonus", 3)))
            local homeFit = S.IslandWidthFor(columns, wanted, baseCfg)
            if (tonumber(homeFit) or 0) <= 0 then
                homeFit = S.IslandForceWidth(columns, wanted, baseCfg)
            end
            local bwMin = math.max(3, math.floor(LNum(baseCfg, "IslandWidthMin", 6)))
            local bwMax = math.max(bwMin, math.floor(LNum(baseCfg, "IslandWidthMax", 18)))
            w = math.floor(tonumber(homeFit) or 0) + bonus
            if w < bwMin + 1 then w = bwMin + 1 end
            if w > bwMax + bonus then w = bwMax + bonus end
            -- 中央岛恒为全图最大的岛 —— 家岛不许比它宽
            -- （小额档位下家岛本来会比"野岛 + 加成"的中央岛宽，这里压回去）。
            if w > centerWanted - 1 then w = centerWanted - 1 end
            if w < 3 then w = 3 end
        elseif i == mid then
            -- ★ 中央岛：地图正中的地标，宽度 = 野岛骨架宽 + CenterWidthBonus。
            -- 不吃 WidthJitter（各端恒定、左右自镜像），再夹到"两侧各留出
            -- 最少虚空之后还放得下"的上限 —— 极窄地图上自动收缩，绝不重叠。
            -- 上限用**物理下限**（虚空压到 1 格）而不是配置里的 gap：
            -- 野岛宽度抖动最多 ±WidthJitter，用配置 gap 算出来的上限偏保守，
            -- 抖动拉宽时会把中央岛挤得比家岛还小（用户需求：中央岛最大）。
            w = centerWanted
            local sideMin = edge
            for k = 1, mid - 1 do
                local sk = shapes[k]
                if sk ~= nil then sideMin = sideMin + sk.w + 1 end
            end
            local maxCenter = columns - 2 * sideMin
            if maxCenter < 3 then maxCenter = 3 end
            if w > maxCenter then w = maxCenter end
            if w < 3 then w = 3 end
        else
            -- 岛宽抖动（镜像伙伴同宽）：厚度随后面的 IslandDepthFor(w) 联动；
            -- 只受本档位的 [IslandWidthMin, Max] 约束（与 config 注释一致）
            w = islandW + SkyRandInt(-nat.WidthJitter, nat.WidthJitter, "mcf sky island width")
            if w < wMin then w = wMin end
            if w > wMax then w = wMax end
            if w < 3 then w = 3 end
        end
        -- 横移：中央岛钉死在正中（保证两侧间隙对称），其余 ±1 格。
        -- ★ 注意：左半最终位置由下面的 leftCols（"普通虚空 / 中央虚空"求解）
        -- 显式给出，这个 ±1 抖动不再参与定位 —— 但它**必须照掷**：
        -- 引擎随机数是共同序列，少掷一次会让后面所有形状全部错位（各端仍
        -- 一致，但和旧存档 / 旧回放的地形对不上）。只在退化兜底里用到它。
        local xJit = 0
        if i ~= mid then
            xJit = SkyRandInt(-1, 1, "mcf sky island x offset")
        end
        -- 高度抖动：家岛用 BedYJitter（两队严格同高），资源/中央岛用 HeightSpread
        local isHome = (recipe[i] ~= nil and recipe[i].kind == "home")
        local spread = isHome and jitter or nat.HeightSpread
        local yRandF = SkyRandFloat(-1, 1, "mcf sky island y offset") * spread
        -- 底部轮廓参数：随机指数（小=胖墩圆润，大=尖锐收底）+ 左右半宽独立缩放
        local powK = SkyRandFloat(nat.AsymPowMin, nat.AsymPowMax, "mcf sky taper pow")
        local asymL = SkyRandFloat(0.7, 1.3, "mcf sky left half")
        local asymR = SkyRandFloat(0.7, 1.3, "mcf sky right half")
        local d = S.IslandDepthFor(w, cfg)
        if d < 3 then d = 3 end
        -- 岛心平坦区：家岛必须盖住床（岛心后退 2~3 格，见 mode/bedwars.lua 布床），
        -- 野岛盖住发生器（岛心）；平台外两侧只降不升
        local relMid = math.floor((w - 1) * 0.5)
        local pad = math.max(2, math.floor((nat.PlateauMinCols - 1) * 0.5))
        -- ★ 家岛平台加宽 1 格（pad 2→3）：床已移到岛心后 2~3 格，床头那格
        -- 必须仍是平地，否则床会半截悬在台阶上
        if isHome then pad = pad + 1 end
        local platL = relMid - pad
        local platR = relMid + pad
        if platL < 0 then platL = 0 end
        if platR > w - 1 then platR = w - 1 end
        -- 顶面台阶：平台外两侧随机行走下沉（0..EdgeDropMax，只降不升，
        -- 保证床 / 村民 / 出生点永远不会被抬高的地面埋住）
        local drop = {}
        for j = 0, w - 1 do drop[j] = 0 end
        for j = platL - 1, 0, -1 do
            local step = SkyRandInt(-1, 1, "mcf sky terrace")
            drop[j] = LClamp((drop[j + 1] or 0) + step, 0, nat.EdgeDropMax)
        end
        for j = platR + 1, w - 1 do
            local step = SkyRandInt(-1, 1, "mcf sky terrace")
            drop[j] = LClamp((drop[j - 1] or 0) + step, 0, nat.EdgeDropMax)
        end
        -- 最外列强制下沉 ≥1：圆角剪影，平台再窄也不是"切平的砖块"
        if w > 2 then
            if drop[0] < 1 then drop[0] = 1 end
            if drop[w - 1] < 1 then drop[w - 1] = 1 end
        end
        -- 底部厚度：不对称锥形 + 平滑噪声 + 中段钟乳尖刺
        local noise = {}
        for j = 0, w - 1 do
            noise[j] = SkyRandInt(-nat.BottomJitter, nat.BottomJitter, "mcf sky bottom noise")
        end
        local edgeLen = math.max(3, math.floor(LNum(cfg, "IslandEdgeDepthMin", 3)))
        if edgeLen > d then edgeLen = d end
        local midF = (w - 1) * 0.5
        local halfBase = math.max(0.5, (w - 1) * 0.5)
        local len = {}
        for j = 0, w - 1 do
            local halfEff = (j < midF) and asymL or asymR
            local t = math.abs(j - midF) / (halfBase * halfEff)
            if t > 1 then t = 1 end
            local base = edgeLen + (d - edgeLen) * (1 - t ^ powK)
            -- 噪声过一遍平滑（与邻列加权平均）：锯齿自然，不会一格一格乱跳
            local a = noise[j - 1] or noise[j]
            local b = noise[j + 1] or noise[j]
            local nz = math.floor((a + 2 * noise[j] + b) / 4 + 0.5)
            local l = math.floor(base + nz + 0.5)
            -- 中段钟乳尖刺：条件取决于已同步的随机值，各端判定一致
            if t < 0.6 and SkyRandFloat(0, 1, "mcf sky spike roll") < nat.SpikeChance then
                l = l + SkyRandInt(1, nat.SpikeDepth, "mcf sky spike depth")
            end
            if l < 3 then l = 3 end
            if l > d + nat.SpikeDepth then l = d + nat.SpikeDepth end
            len[j] = l
        end
        -- 中央岛自镜像：右半轮廓 = 左半翻转（整图镜像对称的最后一块）
        if i == mid then
            for j = 0, w - 1 do
                local jm = w - 1 - j
                if jm > j then
                    drop[jm], len[jm] = drop[j], len[j]
                end
            end
        end
        -- 主题底型 / 顶型：在已定型的随机轮廓上做纯算术改写（不消耗随机数）
        S.SkyShapeProfile(themeDef, drop, len, w, d, d + nat.SpikeDepth)
        -- 岛底悬浮碎石规格（相对列 / 宽 / 深 / 悬空格数），落位在第二遍做
        local debris = {}
        if nat.DebrisMax > 0 then
            local lo = math.max(0, math.floor(nat.DebrisMin))
            local hi = math.max(lo, math.floor(nat.DebrisMax))
            local count = SkyRandInt(lo, hi, "mcf sky debris count")
            for k = 1, count do
                local pos = SkyRandInt(0, w - 1, "mcf sky debris x")
                -- 平台正下方不放（床 / 出生点脚下保持干净）：挪到最近一侧的平台外
                if platL > 0 or platR < w - 1 then
                    if pos >= platL and pos <= platR then
                        if pos <= relMid and platL - 1 >= 0 then
                            pos = platL - 1
                        elseif platR + 1 <= w - 1 then
                            pos = platR + 1
                        else
                            pos = platL - 1
                        end
                    end
                end
                if pos >= 0 and pos <= w - 1 then
                    debris[#debris + 1] = {
                        pos = pos,
                        cw = SkyRandInt(1, 2, "mcf sky debris w"),
                        dep = SkyRandInt(2, 3, "mcf sky debris d"),
                        gapB = SkyRandInt(2, 4, "mcf sky debris gap"),
                    }
                end
            end
        end
        shapes[i] = { w = w, xJit = xJit, yRandF = yRandF, depth = d,
            drop = drop, len = len, platL = platL, platR = platR, debris = debris }
    end
    -- ★ 左半（含中央岛）显式定位（需求：中央岛最大 + 其它空岛离中岛别太近）。
    -- 旧实现是"从中央岛按固定 pitch 向两侧摊开"，而两座家岛又被钉在地图
    -- 左右边缘 —— 结果靠外的岛被拉到很远（虚空 30+ 格），紧挨中央岛的两座
    -- 反而挤在一起（虚空只有 10 来格），用户看到的就是"其它空岛离中岛太近"。
    -- 现在改成：中央岛钉在地图正中，左半其余岛从左边贴边起依次铺开，
    -- 并解出"普通岛间虚空 g、中央岛两侧虚空 g × CenterGapWeight"：
    -- Σw(左半，不含中央岛) + (n-1)·g + g·weight = 中央岛左边到地图左边界的宽度
    -- g 向下取整，余量全部落到中央岛两侧 —— 中央岛周围始终最空。
    -- 右半照旧由镜像得到（colMin = columns-1-伙伴.colMax），左右严格对称。
    local leftCols = {}
    do
        local centerW = (shapes[mid] ~= nil) and shapes[mid].w or islandW
        local centerMin = math.floor((columns - centerW) * 0.5)
        if centerMin < edge then centerMin = edge end
        leftCols[mid] = centerMin
        local nLeft = mid - 1
        if nLeft > 0 and shapes[1] ~= nil then
            local sumW = 0
            for i = 1, nLeft do
                local sk = shapes[i]
                if sk == nil then break end
                sumW = sumW + sk.w
            end
            local regionW = centerMin - edge          -- 左半可用总宽（不含中央岛）
            local span = nLeft - 1 + centerGapWeight  -- (n-1) 段普通虚空 + 1 段中央虚空
            local g = math.floor((regionW - sumW) / span)
            if g < 1 then g = 1 end                   -- 物理下限：不许挨在一起
            local cursor = edge
            for i = 1, nLeft do
                local sk = shapes[i]
                if sk == nil then break end
                leftCols[i] = cursor
                cursor = cursor + sk.w + g
            end
        end
    end
    -- 第二遍：从左到右落位。右半岛的位置 = 左侧伙伴关于地图中线翻转，
    -- 逐列轮廓取伙伴形状的镜像列 —— 整张图严格左右镜像。
    for i = 1, wanted do
        local spec = recipe[i]
        if spec == nil then break end
        local srcIdx = (i <= mid) and i or (wanted + 1 - i)
        local shape = shapes[srcIdx]
        if shape == nil then break end
        local w = shape.w
        local colMin, colMax
        if i <= mid then
            colMin = leftCols[i]
            if colMin == nil then
                -- 退化兜底（理论上不会走到）：仍按旧的 lefts + 横向抖动定位
                colMin = math.max(0, math.floor(tonumber(lefts[i]) or 0)) + shape.xJit
                if i == mid then
                    colMin = math.floor((columns - w) * 0.5)
                end
                -- ★ 家岛贴边（需求：尽量靠近地图最小/最大 X）：左家岛钉在
                -- HomeEdgeMargin 格（默认 0 = 完全贴边）；右家岛由镜像逻辑
                -- （colMin = columns-1-伙伴.colMax）自动贴最右，无需特判。
                if i == 1 then
                    colMin = math.max(0, math.floor(LNum(cfg, "HomeEdgeMargin", 0)))
                end
            end
            colMin = math.max(0, math.floor(tonumber(colMin) or 0))
            colMax = colMin + w - 1
        else
            local partner = islands[wanted + 1 - i]
            if partner == nil then break end
            colMin = columns - 1 - partner.colMax
            colMax = columns - 1 - partner.colMin
        end
        -- 夹取：与前一座岛至少留 2 格虚空（整段平移，岛宽不变）
        -- ★ 只对"退化路径"生效：左半走 leftCols 的显式定位、右半是左半的严格
        -- 镜像，两边的虚空都由公式保证（>= 1 格）—— 再补一道 +3 的平移会把
        -- 中央岛顶离地图正中、把整张图推成左右不对称。
        local explicit = (i > mid) or (leftCols[i] ~= nil)
        if (not explicit) and i > 1 and #islands > 0 then
            local prev = islands[#islands]
            local minCol = prev.colMax + 3
            if colMin < minCol then
                colMax = colMax + (minCol - colMin)
                colMin = minCol
            end
        end
        if colMin < 0 then colMin = 0 end
        if colMax > columns - 1 then colMax = columns - 1 end
        if colMax - colMin + 1 < 3 then
            colMin = math.max(0, colMax - 2)
            if colMax - colMin + 1 < 3 then break end
        end
        -- 床行：地图高度百分比 + 本岛抖动（镜像伙伴同值 → 严格同高）
        -- ★ 抖动掷出的是占 rows 的比例，大地图上会被放大成十几格的上下起伏
        -- （用户反馈：起伏太大）。换算成格数后再夹到 ±HeightJitterMaxBlocks
        -- 格内，任何地图尺寸下岛间高度差都有硬上限。纯算术夹取，不新增随机
        -- 数调用，各端确定性不变；镜像伙伴共用同一次掷骰，仍然严格同高。
        local yOff = shape.yRandF * rows
        local yCap = math.max(1, math.floor(tonumber(cfg.HeightJitterMaxBlocks) or 2))
        if yOff > yCap then yOff = yCap end
        if yOff < -yCap then yOff = -yCap end
        -- 布局高度模式：主题的纯公式偏移（镜像伙伴同值），同样受下面的床行夹取
        yOff = yOff + S.SkyLayoutOffset(themeDef, i, wanted, up)
        local bedRow = math.floor(rows * bedRatio + yOff + 0.5)
        local d = shape.depth
        -- 定向夹取：从床往"地下"走 d 格必须落在地图内（含尖刺余量；尖底主题再加长）
        local spikePad = math.max(1, math.floor(nat.SpikeDepth)) + S.SkySpikeExtra(themeDef)
        local bedMin, bedMax
        if up < 0 then
            bedMin = 4
            bedMax = rows - 1 - d - spikePad
        else
            bedMin = d + spikePad + 2
            bedMax = rows - 2
        end
        if bedMax < bedMin then bedMax = bedMin end
        if bedRow > bedMax then bedRow = bedMax end
        if bedRow < bedMin then bedRow = bedMin end
        if bedRow < 0 then bedRow = 0 end
        if bedRow > rows - 1 then bedRow = rows - 1 end
        -- ★ 床坐在岛面正上方那一格：topRow 是岛心平台的顶格
        local topRow = bedRow - up * yOffset
        if topRow < 0 then topRow = 0 end
        if topRow > rows - 1 then topRow = rows - 1 end
        local island = {
            colMin = colMin, colMax = colMax, topRow = topRow, bedRow = bedRow,
            depth = d, kind = spec.kind, profile = spec.profile,
            index = i - 1, home = spec.home or 0,
            plateauL = colMin + shape.platL, plateauR = colMin + shape.platR,
            top = {},
        }
        islands[#islands + 1] = island
        -- 逐列铺岛体主段：台阶顶面（top[col] 记下每列地表行，种树要用）
        for j = 0, w - 1 do
            local col = colMin + j
            if col >= 0 and col < columns then
                local dj, lj = shape.drop[j], shape.len[j]
                if i > mid then
                    dj, lj = shape.drop[w - 1 - j], shape.len[w - 1 - j]
                end
                local startRow = topRow - up * dj
                if startRow < 0 then startRow = 0 end
                if startRow > rows - 1 then startRow = rows - 1 end
                S.runs[col] = nil
                S.AddRun(col, startRow, lj, up)
                island.top[col] = startRow
            end
        end
        -- 岛底悬浮碎石：主段下方留 gapB 格空气再挂一小段（右侧伙伴位置镜像）
        if #shape.debris > 0 then
            for k = 1, #shape.debris do
                local db = shape.debris[k]
                local pos = db.pos
                if i > mid then pos = w - 1 - db.pos - (db.cw - 1) end
                for jj = 0, db.cw - 1 do
                    local col = colMin + pos + jj
                    if col >= colMin and col <= colMax and col >= 0 and col < columns then
                        local main = (S.runs[col] ~= nil) and S.runs[col][1] or nil
                        if main ~= nil and S.runs[col][2] == nil then
                            local bottomRow = main.startRow - up * (main.len - 1)
                            local dTop = bottomRow - up * db.gapB
                            -- 段底也要留在地图内：放不下就缩短这块碎石，实在不行跳过
                            local dep = db.dep
                            while dep > 1 do
                                local depBot = dTop - up * (dep - 1)
                                if depBot >= 0 and depBot <= rows - 1 then break end
                                dep = dep - 1
                            end
                            local depBot = dTop - up * (dep - 1)
                            if dTop >= 1 and dTop <= rows - 2
                                and depBot >= 0 and depBot <= rows - 1 and dep >= 1 then
                                S.AddRun(col, dTop, dep, up)
                            end
                        end
                    end
                end
            end
        end
        -- 双层平台：主题启用时在平坦区上方再挂一条薄段（右侧伙伴同相对位置）
        local deck = (type(themeDef.Layout) == "table") and themeDef.Layout.Deck or nil
        if type(deck) == "table" and deck.Enabled == true then
            S.SkyAddDeck(island, shape, rows, up, deck, i > mid)
        end
    end
    -- 间隙迷你踏脚岛：只为左半间隙掷随机（i < mid），右半间隙按各自的
    -- 间隙边界居中落一份（深度数组镜像）。顶面取两侧岛平台的均值再往下
    -- 0-2 格 —— 跳得上去，也不挡桥面。
    if nat.MiniIsleChance > 0 then
        for i = 1, mid - 1 do
            local a, b = islands[i], islands[i + 1]
            if a == nil or b == nil then break end
            local gapCols = b.colMin - a.colMax - 1
            if gapCols >= nat.MiniIsleMinGap
                and SkyRandFloat(0, 1, "mcf sky mini isle roll") < nat.MiniIsleChance then
                local iw = SkyRandInt(1, 2, "mcf sky mini isle w")
                if gapCols - iw < 2 then iw = gapCols - 2 end
                if iw >= 1 then
                    local startCol = a.colMax + 1 + math.floor((gapCols - iw) * 0.5)
                    local topAvg = math.floor((a.topRow + b.topRow) * 0.5 + 0.5)
                    local isleTop = topAvg - up * SkyRandInt(0, 2, "mcf sky mini isle y")
                    if isleTop < 1 then isleTop = 1 end
                    if isleTop > rows - 2 then isleTop = rows - 2 end
                    local lens = {}
                    for j = 0, iw - 1 do
                        lens[j] = SkyRandInt(2, 3, "mcf sky mini isle len")
                    end
                    -- 落两份：左半间隙 + 右半镜像间隙（各自的边界内居中）
                    local ra, rb = islands[wanted + 1 - i], islands[wanted - i]
                    local spans = { { a.colMax + 1, false } }
                    if ra ~= nil and rb ~= nil and rb.colMin - ra.colMax - 1 >= iw + 2 then
                        local mGap = rb.colMin - ra.colMax - 1
                        spans[#spans + 1] = { ra.colMax + 1 + math.floor((mGap - iw) * 0.5), true }
                    end
                    for s = 1, #spans do
                        local sc, flip = spans[s][1], spans[s][2]
                        for j = 0, iw - 1 do
                            local col = sc + j
                            local lj = flip and lens[iw - 1 - j] or lens[j]
                            -- 段底同样要留在地图内：放不下就缩短这一列
                            local bot = isleTop - up * (lj - 1)
                            while lj > 1 and (bot < 0 or bot > rows - 1) do
                                lj = lj - 1
                                bot = isleTop - up * (lj - 1)
                            end
                            if col >= 0 and col < columns and S.runs[col] == nil
                                and bot >= 0 and bot <= rows - 1 then
                                S.AddRun(col, isleTop, lj, up)
                            end
                        end
                    end
                end
            end
        end
    end
    -- 实际生效的岛数写回共享数据：掉落发生器 / 商店都按这个数走
    -- （降档后的真实值，与投票选的档位可能不同，各端算出来一致）
    if type(data) == "table" and #islands > 0 then
        data.mcfBWIslandCount = #islands
    end
    S.generated = true
    Util.LogBoth("sky islands generated: islands=" .. tostring(#islands)
        .. " columns=" .. tostring(columns)
        .. " width=" .. tostring(islandW)
        .. " gap=" .. tostring(gap)
        .. " cells=" .. tostring(S.cellCount)
        .. " up=" .. tostring(up)
        .. " seed=" .. tostring(S.seed)
        .. " nature=" .. tostring(nat.Level)
        .. " theme=" .. tostring(themeId),
        L"[MCF] 空岛地形生成: 岛 ", #islands,
        L" 列 ", columns,
        L" 岛宽 ", islandW,
        L" 间隙 ", gap,
        L" 格 ", S.cellCount,
        L" 方向 ", up,
        L" 种子 ", S.seed,
        L" 自然化 ", nat.Level,
        L" 主题 ", themeId)
    return true
end
function S.IslandOf(col)  -- 某列属于哪座岛（nil = 虚空）
    if type(S.islands) ~= "table" then return nil end
    for i = 1, #S.islands do
        local island = S.islands[i]
        if col >= island.colMin and col <= island.colMax then return island end
    end
    return nil
end
function S.TeamIslands()  -- 两座带床的家岛（1 队蓝 / 2 队红），起床战争只有这两队
    local out = {}
    if type(S.islands) ~= "table" then return out end
    for i = 1, #S.islands do
        if S.islands[i].kind == "home" then out[#out + 1] = S.islands[i] end
    end
    return out
end
function S.CenterIsland()
    if type(S.islands) ~= "table" then return nil end
    for i = 1, #S.islands do
        if S.islands[i].kind == "center" then return S.islands[i] end
    end
    return nil
end
-- 生效：投票之后调用，决定铺方块时读哪份数据
function S.Activate(mode, seed)
    local id = tostring(mode or S.MODE_MAP)
    if id == S.MODE_SKY then
        S.GenerateSkyIslands(seed or 0)
    elseif id == "siege" then
        local worldStyle = "random"
        if type(data) == "table" and type(data.mcfDetail) == "table"
            and type(data.mcfDetail.world) == "string" then
            worldStyle = data.mcfDetail.world
        end
        if type(S.GenerateSiege) ~= "function" and type(MCF_SID) == "table"
            and type(MCF_SID.Load) == "function" then
            MCF_SID.Load("scripts/terrain/source/05_siege.lua")
        end
        if type(S.GenerateSiege) == "function" then
            S.GenerateSiege(seed or 0, worldStyle)
        else
            S.GenerateWave(seed or 0, "wave")
        end
    elseif id == S.MODE_WAVE or id:sub(1, 5) == "wave_"
        or id:sub(1, 9) == "mountain_" or id == "hunger_hills" then
        S.GenerateWave(seed or 0, id)
    else
        S.mode = S.MODE_MAP
        S.waveStyle = "wave"
        S.reliefRatio = nil
        S.seed = seed or 0
    end
    S.active = true
    Util.LogBoth("terrain source decided: mode " .. tostring(S.mode) .. " style " .. tostring(S.waveStyle) .. " seed " .. tostring(S.seed) .. " cells=" .. tostring(S.cellCount), L"[MCF] 地形来源确定: 模式 ", tostring(S.mode), L" 档位 ", tostring(S.waveStyle),
        L" 种子 ", tostring(S.seed),
        L" 格 ", S.cellCount)
    return true
end
-- 查询接口（PlaceBlocks 用）
-- 取一列的地面段；没有这段数据返回 nil
function S.Runs(col)
    local runs = S.runs[col]
    if runs ~= nil then return runs end
    if S.mode == S.MODE_WAVE and S.generated == false then
-- 理论上 GenerateWave 会铺满范围，这里是兜底（比如地图列数中途变了）
        runs = GenerateColumn(col, S.seed)
        S.runs[col] = runs
    end
    return runs
end
-- 这一格是不是地面（源模式下的 IsPointInGround 替代品）
function S.Inside(col, row)
    if not S.active then return false end
    local runs = S.Runs(col)
    if runs == nil then return false end
    local step = S.stepRow
    for i = 1, #runs do
        local run = runs[i]
        local offset = (row - run.startRow) * step
        if offset >= 0 and offset < run.len then return true end
    end
    return false
end
-- 统计（加载界面/日志）
function S.Stats()
    return {
        mode = S.mode,
        seed = S.seed,
        relief = S.reliefRatio,
        cells = S.cellCount,
        columns = math.max(0, S.maxCol - S.minCol + 1),
        depth_avg = S.depthAvg,
        top_min = S.topMin,
        top_max = S.topMax,
    }
end
function S.Pending()
    return S.captureState ~= nil
end
