local __MCF_SCOPE = MCFModules.terrain_sampling -- 本机模块上下文
-- 前置分片声明的共用依赖
local __MCF_SCOPE = __MCF_SCOPE.__MCF_SCOPE
local PoolBucket = __MCF_SCOPE.PoolBucket
local PoolDesc = __MCF_SCOPE.PoolDesc
-- 铺块的填充上下文：每局算一次，之后每列只是调一次 placeColumn。
-- 以前这里就是 PlaceBlocks，每列调用一次，于是每个闭包、每张缓存表、
-- 两次 cells 全表扫描（ComputeSkyStep / MedianRow / 包围盒）都跟着重跑一遍——
-- 200 列的地图光这一项就是几十万次冗余迭代。现在整体上提到 BeginFill。
function Terrain.Sample.BuildContext(cells)
    if not __MCF_SCOPE.Config.BlocksFromTerrain then return 0, 0, 0, 0, 0 end
-- 草皮由群系模组注册（默认草皮 = 第一个注册的草方块）
    local grassId = Blocks.DefaultGrassId()
    local dirtId = Blocks.IdOf("dirt")
-- 群系模组没装/没注册草皮时用土块当"草皮"兜底，至少地表是实心的；
-- 连土块都没有就真的铺不了方块了（框架的基础方块注册失败）
    if grassId == 0 then grassId = dirtId end
    if dirtId == 0 then dirtId = grassId end
    if grassId == 0 then return 0, 0, 0, 0, 0 end
    local stoneId = Blocks.IdOf("stone")
-- 没登记石头就退回土块，否则 Blocks.Place(..., 0) 会直接不放方块，留下大片空洞
    if stoneId == 0 then stoneId = dirtId end
    local skyPal = nil -- 空岛主题调色板（数字 id 表；非空岛 / 主题没配为 nil）
-- 主题给了就用主题方块，否则用默认方块
    local function Pick(themeId, fallback)
        local id = tonumber(themeId) or 0
        if id > 0 then return id end
        return fallback
    end
-- 这一列该用哪种草皮：空岛主题地表优先，其次群系模组按列给的草方块
    local function GrassFor(col)
        local id = Terrain.Sample.GrassFor(col)
        if id == 0 or id == nil then id = grassId end
        if skyPal ~= nil then return Pick(skyPal.Surface, id) end
        return id
    end
-- ★ 空岛（起床战争）模式：岛体只有 5~8 格厚，任何"往下延伸"的东西都会毁掉造型，
-- 所以洞穴 / 水囊 / 岩浆囊 / 补底深板岩全部关掉，岛底就是真的悬空。
    local skyMode = false
    if Terrain.Source ~= nil and type(Terrain.Source.IsSky) == "function" then
        local okSky, isSky = MCF_Invoke(Terrain.Source.IsSky)
        skyMode = okSky and isSky == true
    end
    if skyMode and Terrain.Source ~= nil and type(Terrain.Source.SkyPalette) == "function" then
        local okPal, pal = MCF_Invoke(Terrain.Source.SkyPalette)
        if okPal and type(pal) == "table" then skyPal = pal end
    end
-- 铺块端只认一次调色板：把主题和四个角色的 id 打出来，主题没生效时一眼能对上
    if skyPal ~= nil then
        local Util = __MCF_SCOPE.Util
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            MCF_Invoke(Util.LogBoth, "sky palette: theme=" .. tostring(skyPal.id)
                .. " surface=" .. tostring(skyPal.Surface)
                .. " soil=" .. tostring(skyPal.Soil)
                .. " rock=" .. tostring(skyPal.Rock)
                .. " deep=" .. tostring(skyPal.RockDeep),
                L"[MCF] 空岛调色板: 主题 ", tostring(skyPal.id),
                L" 地表 ", tostring(skyPal.Surface),
                L" 泥土 ", tostring(skyPal.Soil),
                L" 岩石 ", tostring(skyPal.Rock),
                L" 深层 ", tostring(skyPal.RockDeep))
        end
    end
    local skyStep = __MCF_SCOPE.ComputeSkyStep(cells)
-- 探针和"顶点中位数"是两个独立判据：
-- · 探针读引擎的地形查询；
-- · 中位数读已经采样到的顶点行号分布。
-- 两者必须给出同一个方向。不一致时**采信中位数**并记一条限频告警：
-- 中位数只依赖本模组自己的采样结果，不依赖引擎接口是否可用，
-- 中位数判据：顶点行号中位数 > rows*0.5（偏大行号）→ 地形在大行号侧
-- → 天空在小行号侧 → skyStep = -1。与 ComputeSkyStep 的 median 分支同源。
    if __MCF_SCOPE.Config.SkyStepAssert ~= false then
        local probe = __MCF_SCOPE.MedianRow(cells)
        if probe ~= nil then
            local rowsNow = tonumber(__MCF_SCOPE.GridGrid.rows) or 0
            local ratio = tonumber(__MCF_SCOPE.Config.SkyStepMedianRatio) or 0.1
            if ratio < 0 then ratio = 0 end
            local threshold = math.max(1, rowsNow * ratio)
            local deviation = probe - rowsNow * 0.5
            local expect = nil
            if deviation > threshold then expect = -1
            elseif deviation < -threshold then expect = 1 end
            if expect ~= nil and expect ~= skyStep then
                __MCF_SCOPE.Util.ErrorRate("skyassert",
                    "skyStep " .. tostring(skyStep) .. " contradicts vertex median "
                    .. __MCF_SCOPE.Util.Fmt(probe) .. " (expect " .. tostring(expect)
                    .. ") -> using median")
                skyStep = expect
            end
        end
    end
    Terrain.Sample.skyStep = skyStep
    local depth = __MCF_SCOPE.Config.SoilDepth
    if not __MCF_SCOPE.Util.IsFinite(depth) or depth < 0 then depth = 0 end
    depth = math.floor(depth)
-- 源模式：原版地形已经删掉了，IsPointInGround 永远返回 false；
-- 这时"地面"的定义改成 Terrain.Source 缓存/生成的那份地面段表。
    local sourceMode = (Terrain.Source ~= nil) and Terrain.Source.IsActive()
    local canQuery = __MCF_SCOPE.HasGroundQuery() or sourceMode
-- 带缓存的 IsPointInGround：同格只问引擎一次。
-- 键用数字而不是 "col:row" 字符串 —— 一列一百多格、一百多列下来，
-- 字符串拼接和哈希是扫描阶段最明显的一笔开销。
    local cache = {}
    local cacheStride = math.max(1, __MCF_SCOPE.GridGrid.rows + 1)
    local function GroundAt(col, row)
        if sourceMode then return Terrain.Source.Inside(col, row) end
        if not canQuery then return true end
        local key = col * cacheStride + row
        local value = cache[key]
        if value == nil then
            value = __MCF_SCOPE.InsideGround(col, row)
            cache[key] = value
        end
        return value
    end
    local grassPlaced, dirtPlaced, stonePlaced, deepPlaced, surfaceCells = 0, 0, 0, 0, 0
-- 挖成矿洞的格数（只做统计：矿洞不影响岩层厚度判断，只少放几块方块）
    local cavePlaced = 0
    local deepslateId = Blocks.IdOf("deepslate")
    local deepslateTopId = Blocks.IdOf("deepslate_top")
    local bedrockId = Blocks.IdOf("bedrock")
-- 液体囊（静水 / 岩浆）：按确定性噪声把部分岩石格换成液体方块。
    local waterId = Blocks.IdOf("water")
    local lavaId = Blocks.IdOf("lava")
-- 自然生成倍率：饥饿游戏把液体囊的生成密度（= 池子数量）按配置缩小，默认 0.5 = 砍半。
-- 只缩放"出池子的概率"：半径 / 层数不动，水量与岩浆量因此同步减半。
    local natureScale = 1
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.NatureScale) == "function" then
        local okScale, scale = MCF_Invoke(Grid.Mode.NatureScale)
        if okScale and tonumber(scale) ~= nil then natureScale = tonumber(scale) end
    end
    if natureScale < 0 then natureScale = 0 end
    if natureScale > 1 then natureScale = 1 end
    local waterRatio = (tonumber(__MCF_SCOPE.Config.WaterPocketRatio) or 0) * natureScale
    local waterLattice = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.WaterPocketLattice) or 6))
    local waterSeed = math.floor(tonumber(__MCF_SCOPE.Config.WaterPocketSeed) or 57)
    local lavaRatio = (tonumber(__MCF_SCOPE.Config.LavaPocketRatio) or 0) * natureScale
    local lavaLattice = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.LavaPocketLattice) or 9))
    local lavaSeed = math.floor(tonumber(__MCF_SCOPE.Config.LavaPocketSeed) or 91)
    local lavaPlaced, waterPlaced = 0, 0
-- 池子的形状参数：半宽（列方向）/ 半高（层方向）。
-- 水和岩浆共用同一套"池子"算法（见下面的 PoolTest），只是半径 / 密度不同：
-- 水在地表附近的石头层里，岩浆在深处深板岩里。
-- 半高允许填 0：填 0 = 这种液体不生成（PoolTest 里 ry < 1 直接返回 false）。
    local waterPoolRX = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.WaterPocketRadius) or 3))
    local waterPoolRY = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.WaterPocketLayers) or 2))
    local lavaPoolRX = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.LavaPocketRadius) or 3))
    local lavaPoolRY = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.LavaPocketLayers) or 2))
    local bedrockMin = math.max(0, math.floor(__MCF_SCOPE.Config.BedrockMinLayers or 2))
    local bedrockMax = math.max(bedrockMin, math.floor(__MCF_SCOPE.Config.BedrockMaxLayers or 3))
-- 池子判定：把地图按 Lattice 划成格子，每格用确定性哈希决定"这里有没有池子、
-- 池心在哪、半径多大"，再看这一格落没落在池子的椭圆里。
-- 为什么不用逐格噪声（老做法）：逐格阈值铺出来是"岩石里撒了一把液体"，
-- 边缘支离破碎、形状随机；池子是圆心 + 椭圆，边缘是连续弧线，才像一汪水。
-- 为什么逐格算而不是先枚举池子：铺方块是分帧、逐列流式进行的（onlyCol），
-- 枚举列表得跨帧保存状态；按格哈希算天然与顺序无关，重进存档也一样。
-- 两套参数各取一个缓存桶（同一张图里 lattice / seed / ratio / 半径都不变）
    local waterBucket = PoolBucket(waterLattice, waterRatio, waterSeed, waterPoolRX, waterPoolRY)
    local lavaBucket = PoolBucket(lavaLattice, lavaRatio, lavaSeed, lavaPoolRX, lavaPoolRY)
-- 真正的逐格判定：只查缓存 + 做一次椭圆比较（没有除法、没有噪声）
    local function PoolTest(bucket, col, row, lattice, ratio, seed, rx, ry, fillMode, bottomRow)
        if ratio <= 0 or rx < 1 or ry < 1 then return false end
        local lc = math.floor(col / lattice)
        local lr = math.floor(row / lattice)
        local gc = lc - 1
        while gc <= lc + 1 do
            local gr = lr - 1
            while gr <= lr + 1 do
                local d = PoolDesc(bucket, gc, gr, lattice, ratio, seed, rx, ry)
                if d ~= false then
                    local dx = col - d.cx
                    local dy = row - d.cy
                    if dx * dx * d.ix + dy * dy * d.iy <= 1 then
                        -- [Codex 2026-11-20] Each pocket has one horizontal fluid level.
                        local down = -skyStep
                        local nearBedrock = fillMode ~= "water" and bottomRow ~= nil
                            and (bottomRow - d.cy) * down >= 0
                            and (bottomRow - d.cy) * down <= bedrockMax + lavaPoolRY + 3
                        if fillMode == nil
                            or (nearBedrock and fillMode == "lava")
                            or (not nearBedrock and (row - d.cy) * down >= 0) then
                            return true
                        end
                    end
                end
                gr = gr + 1
            end
            gc = gc + 1
        end
        return false
    end
-- 调用点用的两个包装：避免每格都传一遍参数
-- ★ 空岛模式一律不生成液体囊：水囊半径 6 格对 5~8 格厚的岛等于"半座岛泡水"，
-- 而且会把浮岛掏成蜂窝。所以这里直接短路，调用点不用逐个改。
    local function WaterPoolAt(col, row)
        if skyMode then return false end
        return PoolTest(waterBucket, col, row, waterLattice, waterRatio, waterSeed, waterPoolRX, waterPoolRY, "water")
    end
    local function LavaPoolAt(col, row, bottomRow, openOnly)
        if skyMode then return false end
        return PoolTest(lavaBucket, col, row, lavaLattice, lavaRatio, lavaSeed, lavaPoolRX, lavaPoolRY,
            openOnly and "lavaOpen" or "lava", bottomRow)
    end
-- 矿洞：整张图的洞形在铺块开始前一次算完（见文件上半部的 BuildCaveGraph 等），
-- 铺块时每格只查一次 caveMask。
    local rowsTotal = math.max(1, math.floor(__MCF_SCOPE.GridGrid.rows))
-- 离液体池太近就不挖：洞壁贴到水 / 岩浆，遮罩会把整片空间判成"透气"而不遮，
-- 池子也会被切碎成孤立的单格液体
    local caveLiquidMargin = math.max(0,
        math.floor(tonumber(__MCF_SCOPE.Config.CaveLiquidMargin) or 2))
    local caveWaterRX = waterPoolRX + caveLiquidMargin
    local caveWaterRY = waterPoolRY + caveLiquidMargin
    local caveLavaRX = lavaPoolRX + caveLiquidMargin
    local caveLavaRY = lavaPoolRY + caveLiquidMargin
    local waterShellBucket = PoolBucket(waterLattice, waterRatio, waterSeed, caveWaterRX, caveWaterRY)
    local lavaShellBucket = PoolBucket(lavaLattice, lavaRatio, lavaSeed, caveLavaRX, caveLavaRY)
    local function CaveNearLiquid(col, row)
        if caveLiquidMargin <= 0 then return false end
        if waterId ~= 0 and waterRatio > 0 and caveWaterRY >= 1
            and PoolTest(waterShellBucket, col, row, waterLattice, waterRatio, waterSeed,
                caveWaterRX, caveWaterRY) then
            return true
        end
        if lavaId ~= 0 and lavaRatio > 0 and caveLavaRY >= 1
            and PoolTest(lavaShellBucket, col, row, lavaLattice, lavaRatio, lavaSeed,
                caveLavaRX, caveLavaRY) then
            return true
        end
        return false
    end
-- 基岩层参数：洞底安全壳要按基岩厚度让位（CaveBottomCover 是叠在基岩之上算的），
-- 所以先算出来；具体铺法见下面的 BedrockThickness。
-- 整张图的洞形在这里一次算完。依赖只有三样：地面段（Terrain.Source）、
-- 本局种子、本机配置——前两样都进 data，所以各端算出来的洞完全一致。
    local caveMask = nil
    if not skyMode and __MCF_SCOPE.Config.CaveEnabled ~= false and Terrain.Source ~= nil
        and Terrain.Source.Runs ~= nil then
        local caveSeed = math.floor(tonumber(__MCF_SCOPE.Config.CaveSeed) or 157)
-- 每局换一批洞：优先用本局地形种子；地图模式地形种子为 0，退回本局全局种子。
-- 两者都来自共同投票结果，各端算出来是同一批洞。
        local caveSalt = 0
        if Terrain.Source ~= nil then
            caveSalt = math.floor(tonumber(Terrain.Source.seed) or 0)
        end
        if caveSalt == 0 and type(Grid.Api) == "table" then
            caveSalt = math.floor(tonumber(Grid.Api.biomeSeed) or 0)
        end
        if caveSalt ~= 0 then caveSeed = caveSeed + (caveSalt % 100000) end
        local caveCfg = {
            cols = __MCF_SCOPE.GridGrid.columns,
            rows = rowsTotal,
            stepRow = -skyStep,
            soilDepth = depth,
            bedrockMax = bedrockMax,
            minCover = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveMinCover) or 5)),
            bottomCover = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveBottomCover) or 3)),
            edgeMargin = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveEdgeMargin) or 2)),
            bandMinCells = math.max(2, math.floor(tonumber(__MCF_SCOPE.Config.CaveBandMinCells) or 6)),
            systems = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveSystems) or 0)),
            systemMin = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.CaveSystemMin) or 2)),
            systemMax = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.CaveSystemMax) or 4)),
            systemSpan = math.max(8, math.floor(tonumber(__MCF_SCOPE.Config.CaveSystemSpan) or 90)),
            systemGap = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveSystemGap) or 6)),
            chamberSpacing = math.max(4, math.floor(tonumber(__MCF_SCOPE.Config.CaveChamberSpacing) or 16)),
            layerSpan = math.max(2, tonumber(__MCF_SCOPE.Config.CaveChamberLayerSpan) or 14),
            layersMin = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.CaveChamberLayersMin) or 2)),
            layersMax = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.CaveChamberLayersMax) or 12)),
            chamberChance = tonumber(__MCF_SCOPE.Config.CaveChamberChance) or 0.48,
            radiusMin = math.max(1, tonumber(__MCF_SCOPE.Config.CaveChamberRadiusMin) or 1.5),
            radiusMax = math.max(1, tonumber(__MCF_SCOPE.Config.CaveChamberRadiusMax) or 2.2),
            tunnelRadiusMin = math.max(1.4, tonumber(__MCF_SCOPE.Config.CaveTunnelRadiusMin)
                or tonumber(__MCF_SCOPE.Config.CaveTunnelRadius) or 1.5),
            tunnelRadiusMax = math.max(1.4, tonumber(__MCF_SCOPE.Config.CaveTunnelRadiusMax)
                or tonumber(__MCF_SCOPE.Config.CaveTunnelRadius) or 1.8),
            widthWaveLength = math.max(2, tonumber(__MCF_SCOPE.Config.CaveWidthWaveLength) or 10),
            surfaceEntrances = __MCF_SCOPE.Config.CaveSurfaceEntrances ~= false,
            slopeMinAngle = math.max(5, math.min(75,
                tonumber(__MCF_SCOPE.Config.CaveSlopeMinAngle) or 30)),
            slopeMaxAngle = math.max(5, math.min(75,
                tonumber(__MCF_SCOPE.Config.CaveSlopeMaxAngle) or 45)),
            slopeMinRun = math.max(1, tonumber(__MCF_SCOPE.Config.CaveSlopeMinRun) or 4),
            spurChance = math.max(0, math.min(1,
                tonumber(__MCF_SCOPE.Config.CaveSpurChance) or 0.55)),
            spurLengthMin = math.max(2, tonumber(__MCF_SCOPE.Config.CaveSpurLengthMin) or 4),
            spurLengthMax = math.max(2, tonumber(__MCF_SCOPE.Config.CaveSpurLengthMax) or 6),
            spurRadiusMin = math.max(1.4, tonumber(__MCF_SCOPE.Config.CaveSpurRadiusMin) or 1.5),
            spurRadiusMax = math.max(1.4, tonumber(__MCF_SCOPE.Config.CaveSpurRadiusMax) or 1.8),
            sideLayerRange = math.max(0, math.min(4,
                tonumber(__MCF_SCOPE.Config.CaveSideLayerRange) or 2)),
            branchRiseMax = math.max(2, tonumber(__MCF_SCOPE.Config.CaveBranchRiseMax) or 12),
            branchRunMax = math.max(2, tonumber(__MCF_SCOPE.Config.CaveBranchRunMax) or 5),
            chamberGap = math.max(0, tonumber(__MCF_SCOPE.Config.CaveChamberGap) or 2.0),
            loopChance = tonumber(__MCF_SCOPE.Config.CaveLoopChance) or 0.3,
            flatten = tonumber(__MCF_SCOPE.Config.CaveChamberFlatten) or 0.8,
            despeckle = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.CaveDespecklePasses) or 64)),
            seed = caveSeed,
            runsOf = Terrain.Source.Runs,
            nearLiquid = CaveNearLiquid,
        }
-- 配置写反了也不让算法崩：就地收紧到合法区间，而不是抛错中断整图生成
        if caveCfg.systemMin > caveCfg.systemMax then caveCfg.systemMin = caveCfg.systemMax end
        if caveCfg.layersMin > caveCfg.layersMax then caveCfg.layersMin = caveCfg.layersMax end
        if caveCfg.radiusMax < caveCfg.radiusMin then caveCfg.radiusMax = caveCfg.radiusMin end
        if caveCfg.tunnelRadiusMax < caveCfg.tunnelRadiusMin then
            caveCfg.tunnelRadiusMax = caveCfg.tunnelRadiusMin
        end
        if caveCfg.slopeMaxAngle < caveCfg.slopeMinAngle then
            caveCfg.slopeMaxAngle = caveCfg.slopeMinAngle
        end
        if caveCfg.spurLengthMax < caveCfg.spurLengthMin then
            caveCfg.spurLengthMax = caveCfg.spurLengthMin
        end
        if caveCfg.spurRadiusMax < caveCfg.spurRadiusMin then
            caveCfg.spurRadiusMax = caveCfg.spurRadiusMin
        end
        local mask, carved, systems = Terrain.Sample.BuildCaveMask(caveCfg)
        caveMask = mask
        Terrain.Sample.caveSystems = systems
        Terrain.Sample.caveMaskCells = carved
        if caveMask ~= nil and type(__MCF_SCOPE.Util.LogFile) == "function" then
            __MCF_SCOPE.Util.LogFile("cave layout(v3-narrow): systems="
                .. tostring(systems or 0)
                .. " carved=" .. tostring(carved or 0)
                .. " map=" .. tostring(caveCfg.cols) .. "x" .. tostring(rowsTotal)
                .. " seed=" .. tostring(caveCfg.seed))
        end
    end
    Terrain.Sample.caveMask = caveMask
-- 岩石层（石头）：从土往下最多 StoneMaxDepth 层，再往下全是深板岩。
-- 分界每列用平滑噪声抖一点，免得整张图拉出一条笔直的水平线。
    local stoneMax = __MCF_SCOPE.Config.StoneMaxDepth
    if not __MCF_SCOPE.Util.IsFinite(stoneMax) or stoneMax < 0 then stoneMax = 8 end
    stoneMax = math.floor(stoneMax)
    local stoneJitter = math.max(0, math.floor(__MCF_SCOPE.Config.StoneJitter or 2))
-- 随机地形的最小岩层（只有 wave 模式、且地图网格高度够高时才生效）
-- · 最小石头层：rows >= MinStoneLayerMinRows（默认 60）才保证
-- · 最小深板岩层：rows >= MinDeepslateLayerMinRows（默认 125）才保证
-- 矮图不强制：地面本来就薄，硬塞岩层会把地表顶穿。
    local minStoneLayers, minDeepLayers = 0, 0
    if Terrain.Source ~= nil and Terrain.Source.IsActive ~= nil and Terrain.Source.IsActive()
        and Terrain.Source.mode == "wave" then
        local rows = __MCF_SCOPE.GridGrid.rows
        if rows >= (tonumber(__MCF_SCOPE.Config.MinStoneLayerMinRows) or 60) then
            minStoneLayers = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.MinStoneLayers) or 0))
        end
        if rows >= (tonumber(__MCF_SCOPE.Config.MinDeepslateLayerMinRows) or 125) then
            minDeepLayers = math.max(0, math.floor(tonumber(__MCF_SCOPE.Config.MinDeepslateLayers) or 0))
        end
    end
-- 基岩层：只铺在每列真正落到填充底部的那段地面的底部，
-- 厚度 BedrockMinLayers~BedrockMaxLayers。每格厚度由噪声决定，所以底面参差；
-- 露出地表的那一侧永远不是基岩，浮空岛/洞穴下方的段也不会多出一条基岩带。
    local bedrockLattice = math.max(1, math.floor(__MCF_SCOPE.Config.BedrockLattice or 3))
    local bedrockPlaced = 0
-- 这一格基岩有多厚（2~3 格）：同一列从上往下也会变，铺出来边缘是碎的
    local function BedrockThickness(col, row)
        if bedrockMax <= 0 then return 0 end
        local noise = __MCF_SCOPE.ValueNoise(col, row, bedrockLattice, 23)
        local span = bedrockMax - bedrockMin + 1
        local thick = bedrockMin + math.floor(noise * span)
        if thick > bedrockMax then thick = bedrockMax end
        if thick < bedrockMin then thick = bedrockMin end
        return thick
    end
-- cells；分帧模式 6 列/帧，200 列的地图等于白跑几十万次迭代。
    -- 只扫地形大概所在的范围，不再每列从地图顶问到底：
    -- IsPointInGround 是引擎调用，这是开局限速最大的一笔。
    -- 天空那一侧按地形最高点裁掉，地下那一侧一直扫到地图边缘
    -- （不能裁，地下不知道有多深）。
    -- cells 在整次填充里是同一张表，所以这段包围盒扫描整个填充只做一次
    local fillMargin = math.max(1, math.floor(__MCF_SCOPE.Config.ScanMargin or 4))
    local scanMinCol, scanMaxCol = __MCF_SCOPE.GridGrid.columns - 1, 0
    local scanMinRow, scanMaxRow = __MCF_SCOPE.GridGrid.rows - 1, 0
    local fillReady = canQuery and __MCF_SCOPE.Config.FillGround
    if fillReady then
        for _, cell in pairs(cells) do
            if cell.col ~= nil then
                if cell.col < scanMinCol then scanMinCol = cell.col end
                if cell.col > scanMaxCol then scanMaxCol = cell.col end
            end
            if cell.row ~= nil then
                if cell.row < scanMinRow then scanMinRow = cell.row end
                if cell.row > scanMaxRow then scanMaxRow = cell.row end
            end
        end
        if scanMaxCol < scanMinCol then
            scanMinCol, scanMaxCol = 0, __MCF_SCOPE.GridGrid.columns - 1
            scanMinRow, scanMaxRow = 0, __MCF_SCOPE.GridGrid.rows - 1
        end
        scanMinCol = math.max(0, scanMinCol - fillMargin)
        scanMaxCol = math.min(__MCF_SCOPE.GridGrid.columns - 1, scanMaxCol + fillMargin)
    -- 源模式（原版地形已删）：地面段来自缓存或波形生成，行范围以它为准。
    -- 波形地形可能比原图更高/更深，不扩范围的话高出来的山头会被裁掉。
        if sourceMode and Terrain.Source ~= nil and Terrain.Source.Bounds ~= nil then
            local boundTop, boundBottom = Terrain.Source.Bounds()
            if boundTop ~= nil and boundBottom ~= nil then
                if boundTop - fillMargin < scanMinRow then scanMinRow = boundTop - fillMargin end
                if boundBottom + fillMargin > scanMaxRow then scanMaxRow = boundBottom + fillMargin end
            end
        end
    end
    -- 分帧铺方块：范围先记下来（onlyCol 覆盖之前），BeginFill 要用
    Terrain.Sample.fillMinCol = scanMinCol
    Terrain.Sample.fillMaxCol = scanMaxCol
    -- [Codex 2026-11-20] Sparse, shallow surface ponds only where both banks and the bed are solid.
    local pondCache = {}
    local function SurfacePondDepth(col, top, down)
        if skyMode or waterId == 0 or not canQuery then return 0 end
        local bucket = math.floor(col / 56)
        local center = bucket * 56 + 10 + math.floor(__MCF_SCOPE.Noise(bucket, 0, 1307) * 36)
        local offset = col - center
        if math.abs(offset) > 1 or center - 2 < scanMinCol or center + 2 > scanMaxCol then return 0 end
        local key = tostring(bucket) .. ':' .. tostring(top)
        local valid = pondCache[key]
        if valid == nil then
            valid = __MCF_SCOPE.Noise(bucket, 1, 1309) < 0.7
            if top - down < 0 or top - down >= rowsTotal
                or top + 2 * down < 0 or top + 2 * down >= rowsTotal then valid = false end
            if valid then
                for c = center - 2, center + 2 do
                    if GroundAt(c, top - down) or not GroundAt(c, top)
                        or not GroundAt(c, top + down) or not GroundAt(c, top + 2 * down) then
                        valid = false; break
                    end
                    if caveMask ~= nil then
                        for d = 0, 2 do
                            if caveMask[c * rowsTotal + top + d * down + 1] then valid = false; break end
                        end
                        if not valid then break end
                    end
                end
            end
            pondCache[key] = valid
        end
        if not valid then return 0 end
        return offset == 0 and 2 or 1
    end
-- 真正逐列铺方块的那一段，做成闭包：上面这些"每局只算一次"的东西（方块 id、
-- 天空方向、地面段读取、池子、洞形表、岩层参数、铺块范围）全部按 upvalue 复用，
-- 分帧铺块时每列只调一次这里，不再重建任何东西。
    local function PlaceColumn(onlyCol)
        grassPlaced, dirtPlaced, stonePlaced, deepPlaced, surfaceCells = 0, 0, 0, 0, 0
        cavePlaced = 0
        bedrockPlaced = 0
    -- 全填充模式：逐格问引擎在不在地形里，在就放方块
    -- 每列先量出各段连续地面（浮空岛/洞穴各自一段），再按段内深度铺：
    -- 第 1 格草块 -> 往下 SoilDepth 层土 -> 最多 StoneMaxDepth 层石头
    -- -> 再往下全是深板岩 -> 真正落到填充底部的那段地面底部 2~3 格基岩
    -- 石头/深板岩分界是从这一列最高地面往下数的固定层数（带每列抖动），
    -- 跟原版一样：地表附近是石头，深处才换成深板岩。
        if fillReady then
            local margin = fillMargin
            local minCol, maxCol = scanMinCol, scanMaxCol
            local minRow, maxRow = scanMinRow, scanMaxRow
            if onlyCol ~= nil then
                minCol, maxCol = onlyCol, onlyCol
            end
            local startRow, endRow, stepRow = 0, __MCF_SCOPE.GridGrid.rows - 1, 1
            if skyStep > 0 then
    -- 天空在大行号一侧：从地形最高点往下扫到 0
                startRow = math.min(__MCF_SCOPE.GridGrid.rows - 1, maxRow + margin)
                endRow = 0
                stepRow = -1
            else
    -- 天空在小行号一侧：从地形最高点往上扫到最大行
                startRow = math.max(0, minRow - margin)
                endRow = __MCF_SCOPE.GridGrid.rows - 1
                stepRow = 1
            end
    -- 地形上下限：只在 [RowLow, RowHigh] 之间扫。
    -- 地图很高时下面是空的，扫到地图底会白跑几千行、方块数也爆掉。
            local rowLow = __MCF_SCOPE.Config.RowLow
            local rowHigh = __MCF_SCOPE.Config.RowHigh
            local rows = __MCF_SCOPE.GridGrid.rows
            if not __MCF_SCOPE.Util.IsFinite(rowLow) then rowLow = 0 end
            if not __MCF_SCOPE.Util.IsFinite(rowHigh) then rowHigh = rows - 1 end
            rowLow = math.floor(rowLow)
            rowHigh = math.floor(rowHigh)
            if rowLow < 0 then
                if __MCF_SCOPE.Config.ClampWarn ~= false then
                    __MCF_SCOPE.Util.ErrorRate("rowlowneg",
                        "RowLow " .. tostring(rowLow) .. " clamped to 0")
                end
                rowLow = 0
            end
            if rowHigh > rows - 1 then rowHigh = rows - 1 end
            if rowHigh < 0 then rowHigh = 0 end
            if rowLow > rowHigh then
                if __MCF_SCOPE.Config.ClampWarn ~= false then
                    __MCF_SCOPE.Util.ErrorRate("rowswap",
                        "RowLow " .. tostring(rowLow) .. " > RowHigh " .. tostring(rowHigh)
                        .. " -> normalised (no swap: a reversed range would invert the fill)")
                end
                rowLow, rowHigh = rowHigh, rowLow
            end
            if stepRow < 0 then
                if startRow > rowHigh then startRow = rowHigh end
                if endRow < rowLow then endRow = rowLow end
            else
                if startRow < rowLow then startRow = rowLow end
                if endRow > rowHigh then endRow = rowHigh end
            end
    -- 深度硬上限：从这一列的最高地面往下最多 MaxDepth 行，
    -- 地图再高也不会从顶扫到底（RowHigh 写反了也安全）
            local maxDepth = __MCF_SCOPE.Config.MaxDepth
            if __MCF_SCOPE.Util.IsFinite(maxDepth) and maxDepth > 0 then
                local limitRow = startRow + stepRow * math.floor(maxDepth)
                if stepRow > 0 then
                    if endRow > limitRow then endRow = limitRow end
                else
                    if endRow < limitRow then endRow = limitRow end
                end
            end
            if onlyCol == nil then
                Terrain.Sample.fillTotal = maxCol - minCol + 1
                Terrain.Sample.fillDone = 0
    -- 一次性铺整图：基岩 / 矿洞计数从头开始（分帧模式按列累加，不在这里清）
                Terrain.Sample.bedrockPlaced = 0
                Terrain.Sample.caveCarved = 0
    -- 洞形表与填充上下文由调用方（BeginFill / 一次性路径）在进来之前就绪，
    -- 这里不能再清：清掉就等于把当前这一遍要用的 caveMask 自己擦掉了。
            end
            for col = minCol, maxCol do
    -- 先量这一列的所有地面段
    -- 源模式：地面段已经由 Terrain.Source 缓存/生成好了，直接取来用；
    -- 否则逐行问引擎 IsPointInGround 现场量（这是开局限速最大的一笔）。
                local runs = nil
                local runCount = 0
                if sourceMode then
                    runs = Terrain.Source.Runs(col)
                end
                if runs == nil then
                    runs = {}
                    local current = nil
                    local row = startRow
                    while true do
                        if GroundAt(col, row) then
                            if current == nil then
                                current = { col = col, startRow = row, len = 0 }
                            end
                            current.len = current.len + 1
                        elseif current ~= nil then
                            runCount = runCount + 1
                            runs[runCount] = current
                            current = nil
                        end
                        if row == endRow then break end
                        row = row + stepRow
                    end
                    if current ~= nil then
                        runCount = runCount + 1
                        runs[runCount] = current
                    end
                else
                    runCount = #runs
                end
    -- 石头/深板岩分界：从这一列最高地面往下数固定层数，
    -- 再加一点每列抖动（平滑噪声，相邻列不会一格一格乱跳）
    -- 这一列要不要铺岩浆池：形状由 LavaPoolAt 逐格判定，不再整列同开同关
    -- （整列门控是旧做法：会铺出一条横贯全图的岩浆地板）。
                local lavaCol = lavaId ~= 0 and lavaRatio > 0 and lavaPoolRY > 0
                if runCount > 0 then
                    local firstRow = runs[1].startRow
                    local pondDepth = SurfacePondDepth(col, firstRow, stepRow) -- [Codex 2026-11-20]
                    local columnStoneDepth = stoneMax + Terrain.Sample.DeepJitterOffset(col, stoneJitter)
                    if columnStoneDepth < 0 then columnStoneDepth = 0 end
    -- 随机地形的最小岩层：只对 wave 模式生效，且按地图网格高度分档开关
                    if minStoneLayers > 0 or minDeepLayers > 0 then
                        local runCells = 0
                        for r = 1, runCount do runCells = runCells + runs[r].len end
    -- 草块那一格不算岩层；再扣掉土层
                        local rockAvailable = runCells - 1 - depth
                        if rockAvailable < 0 then rockAvailable = 0 end
                        if minStoneLayers > 0 and columnStoneDepth < minStoneLayers then
                            columnStoneDepth = math.min(minStoneLayers, rockAvailable)
                        end
    -- 最小深板岩层：石头层最多只能占到"可用岩层 - 最小深板岩层"
                        if minDeepLayers > 0 then
                            local cap = rockAvailable - minDeepLayers
                            if cap < 0 then cap = 0 end
                            if columnStoneDepth > cap then columnStoneDepth = cap end
                        end
                        if columnStoneDepth > rockAvailable then columnStoneDepth = rockAvailable end
                    end
                    local lastDeep = false
                    for r = 1, runCount do
                        local run = runs[r]
                            local runOffset = math.abs(run.startRow - firstRow)
    -- 双层平台段自成地层：土层从平台顶格起算
                            if run.deck == true then runOffset = 0 end
    -- 这一段是否真的落到填充区的底部。只有落到底的那一段才在
    -- 段底铺基岩；浮空岛/洞穴下方还有补底深板岩的段不能铺，
    -- 否则会在半空多出一条基岩带。
                        local runBottom = run.startRow + stepRow * (run.len - 1)
                        local reachesBottom = false
                        if r == runCount then
                            if stepRow > 0 then
                                reachesBottom = runBottom >= endRow
                            else
                                reachesBottom = runBottom <= endRow
                            end
                        end
    -- 每段重新开始：段顶朝的是空气，所以第一块深板岩要用顶面贴图
                        lastDeep = false
                        for i = 0, run.len - 1 do
                            local cellRow = run.startRow + stepRow * i
                            if cellRow < 0 or cellRow >= __MCF_SCOPE.GridGrid.rows then
                                __MCF_SCOPE.Util.ErrorRate("genrow",
                                    "cellRow " .. tostring(cellRow) .. " out of [0,"
                                    .. tostring(__MCF_SCOPE.GridGrid.rows - 1)
                                    .. "] during fill (skyStep=" .. tostring(skyStep) .. ")")
                                break
                            end
    -- 距这一列最高地面多少格：地表只有最顶上那一格
                            local fromTop = runOffset + i
                            local caveCell = nil
                            if caveMask ~= nil then
                                caveCell = caveMask[col * rowsTotal + cellRow + 1]
                            end
    -- 岩层标记（dirt / stone / deepslate）是生成期地层快照：每种地形方块（含液体）都按所在土层记，
    -- 方块模块据此算矿洞背景与深度档，自然结构挖空 / 替换后仍按原地层画
                            if r == 1 and i < pondDepth then
                                Blocks.Place(col, cellRow, waterId, "dirt") -- [Codex 2026-11-20]
                                waterPlaced = waterPlaced + 1
                                lastDeep = false
                            elseif i == 0 then
    -- 地表入口可以挖开草皮；普通洞室的顶壳不变
                                if caveCell == 2 then
                                    cavePlaced = cavePlaced + 1
                                    lastDeep = false
                                else
    -- 每段的最顶格都铺草：浮空岛、主地形、洞穴地板各自有草皮
    -- 用这一列所属群系的草皮（群系模组按列给的 id）
                                    Blocks.Place(col, cellRow, GrassFor(col), "dirt")
                                    grassPlaced = grassPlaced + 1
                                    surfaceCells = surfaceCells + 1
                                    lastDeep = false
                                end
                            elseif fromTop <= depth then
                                if caveCell == 2 then
                                    cavePlaced = cavePlaced + 1
                                else
                                    Blocks.Place(col, cellRow, Pick(skyPal and skyPal.Soil, dirtId), "dirt")
                                    dirtPlaced = dirtPlaced + 1
                                end
                                lastDeep = false
                            else
                                local rockDepth = fromTop - depth
    -- 基岩：只铺在真正到达填充底部的这一段的最底部。
    -- 每格厚度 2~3 格由噪声决定，所以底面是参差的；
    -- 整段太薄就不铺，不然浮空小岛会整块变成基岩。
                                local isBedrock = false
                                if bedrockId ~= 0 and bedrockMax > 0 and reachesBottom then
                                    local fromBottom = run.len - 1 - i
                                    if run.len > bedrockMax + 1 and fromBottom < bedrockMax then
                                        if fromBottom < BedrockThickness(col, cellRow) then
                                            isBedrock = true
                                        end
                                    end
                                end
                                -- [Codex 2026-11-20] Leave a short air chamber above underground liquid pockets.
                                local liquidAir = false
                                if not isBedrock and not caveCell and fromTop > depth + 2 then
                                    local bottom = run.len - 1 - i
                                    local waterHere = rockDepth <= columnStoneDepth and WaterPoolAt(col, cellRow)
                                    local lavaHere = lavaCol and reachesBottom and bottom >= bedrockMax
                                        and rockDepth > columnStoneDepth and LavaPoolAt(col, cellRow, endRow)
                                    if not waterHere and not lavaHere then
                                        for k = 1, 2 do
                                            local lower = cellRow + stepRow * k
                                            local lowerRock = rockDepth + k
                                            if lowerRock <= columnStoneDepth and waterId ~= 0 and waterRatio > 0
                                                and WaterPoolAt(col, lower) then liquidAir = true; break end
                                            if lowerRock > columnStoneDepth and lavaCol and reachesBottom
                                                and bottom - k >= bedrockMax and LavaPoolAt(col, lower, endRow, true) then
                                                liquidAir = true; break
                                            end
                                        end
                                    end
                                end
                                if isBedrock then
                                    Blocks.Place(col, cellRow, bedrockId, "deepslate")
                                    bedrockPlaced = bedrockPlaced + 1
                                    lastDeep = false
                                elseif caveCell then
    -- 矿洞：这一格不放方块 = 空气。普通洞室只落在岩石带；入口可以穿过土层。
    -- 顶 / 底 / 左右边界 / 液体四周的壳在栅格化时已经折算进 caveMask。
    -- 基岩分支排在矿洞之前，因此入口也不能挖穿世界底部。
                                    cavePlaced = cavePlaced + 1
                                    lastDeep = false
                                elseif liquidAir then
                                    cavePlaced = cavePlaced + 1 -- [Codex 2026-11-20]
                                    lastDeep = false
                                elseif rockDepth <= columnStoneDepth then
    -- 岩石层：土下面最多 StoneMaxDepth 层石头。
    -- 水囊：池心 + 椭圆判定（和岩浆同一套），边缘是圆滑的一汪水
                                    if waterId ~= 0 and waterRatio > 0
                                        and WaterPoolAt(col, cellRow) then
                                        Blocks.Place(col, cellRow, waterId, "stone")
                                        waterPlaced = waterPlaced + 1
                                        lastDeep = false
                                    else
                                        Blocks.Place(col, cellRow, Pick(skyPal and skyPal.Rock, stoneId), "stone")
                                        stonePlaced = stonePlaced + 1
                                        lastDeep = false
                                    end
                                else
    -- 再往下全是深板岩：这一段的第一块用顶面贴图（上面压着石头）。
    -- 岩浆池：同样是池心 + 椭圆，只是深度换到深板岩里、半径略小；
    -- 池子不再整列铺满，所以地下不会再出现一条横贯全图的岩浆地板。
                                    local fromBottom = run.len - 1 - i
                                    if lavaCol and reachesBottom and fromBottom >= bedrockMax
                                        and LavaPoolAt(col, cellRow, endRow) then
                                        Blocks.Place(col, cellRow, lavaId, "deepslate")
                                        lavaPlaced = lavaPlaced + 1
                                        lastDeep = true
                                    else
                                        Blocks.Place(col, cellRow,
                                            Pick(skyPal and skyPal.RockDeep, lastDeep and deepslateId or deepslateTopId), "deepslate")
                                        deepPlaced = deepPlaced + 1
                                        lastDeep = true
                                    end
                                end
                            end
                        end
                    end
                end
    -- 补底：最深那段地面没有铺到地图底边时，下面还是空气。
    -- 挖到最下面会直接挖穿掉进虚空，所以用深板岩往下补齐，
    -- 最底再压 2~3 层基岩（跟原版一样挖不穿）。
    -- ★ 空岛（起床战争）例外：补底会把每座浮岛接成一根直插地图底的高柱，
    -- 这正是"看起来像柱子而不是空岛"的主因。所以空岛模式整段跳过，
    -- 岛底保持悬空；玩家挖穿掉进虚空由 Grid.BedWars.Update 的虚空判死接管。
                if not skyMode and runCount > 0 and deepslateId ~= 0 then
                    local run = runs[runCount]
                    local bottomRow = run.startRow + stepRow * (run.len - 1)
                    local gap
                    if stepRow > 0 then gap = endRow - bottomRow else gap = bottomRow - endRow end
                    if gap > 0 then
                        for k = 1, gap do
                            local cellRow = bottomRow + stepRow * k
                            if cellRow < 0 or cellRow >= __MCF_SCOPE.GridGrid.rows then break end
                            local tail = gap - k
                            local thickness = BedrockThickness(col, cellRow)
                            if bedrockId ~= 0 and thickness > 0 and tail < thickness then
                                Blocks.Place(col, cellRow, bedrockId, "deepslate")
                                bedrockPlaced = bedrockPlaced + 1
                            elseif lavaCol and LavaPoolAt(col, cellRow, endRow) then
    -- 补底段同样用池子判定（不再是"紧贴基岩上方整层铺满"）
                                Blocks.Place(col, cellRow, lavaId, "deepslate")
                                lavaPlaced = lavaPlaced + 1
                            else
                                Blocks.Place(col, cellRow, deepslateId, "deepslate")
                                deepPlaced = deepPlaced + 1
                            end
                        end
                    end
                end
    -- 这一列铺完了：更新进度，分帧模式让出执行权
                Terrain.Sample.fillDone = Terrain.Sample.fillDone + 1
                if Terrain.Sample.co ~= nil then coroutine.yield() end
            end
            local rockCells = stonePlaced + deepPlaced
            local rockDepth = 0
            if surfaceCells > 0 then rockDepth = rockCells / surfaceCells end
            Terrain.Sample.rockDepth = rockDepth
    -- 累加基岩 / 矿洞计数（分帧模式逐列调用，Finish 里读总数）
            Terrain.Sample.bedrockPlaced = (Terrain.Sample.bedrockPlaced or 0) + bedrockPlaced
            Terrain.Sample.caveCarved = (Terrain.Sample.caveCarved or 0) + cavePlaced
            return grassPlaced, dirtPlaced, stonePlaced, deepPlaced, surfaceCells
        end
        for _, cell in pairs(cells) do
            if cell.edge or cell.vertex then
                local col, row = cell.col, cell.row
                if not canQuery then
    -- 引擎没提供 IsPointInGround 时的退路：基本横着的边直接按草块铺
                    if cell.flat then
                        surfaceCells = surfaceCells + 1
                        Blocks.Place(col, row, GrassFor(col), "dirt")
                        grassPlaced = grassPlaced + 1
                        for d = 1, depth do
                            local soilRow = row - skyStep * d
                            if not __MCF_SCOPE.GridGrid.InRange(col, soilRow) then break end
                            Blocks.Place(col, soilRow, dirtId, "dirt")
                            dirtPlaced = dirtPlaced + 1
                        end
                    end
                else
    -- 3x3 里挑落点：暴露面越多越好，同分取离得近的
                    local bestCol, bestRow, bestScore = nil, nil, -1
                    for dr = -1, 1 do
                        for dc = -1, 1 do
                            local c, r = col + dc, row + dr
                            if __MCF_SCOPE.GridGrid.InRange(c, r) and GroundAt(c, r) then
                                local expose = 0
                                for i = 1, 4 do
                                    local dir = __MCF_SCOPE.NEIGHBOURS[i]
                                    if not GroundAt(c + dir[1], r + dir[2]) then
                                        expose = expose + 1
                                    end
                                end
                                local score = expose * 10 - (math.abs(dc) + math.abs(dr))
                                if score > bestScore then
                                    bestScore, bestCol, bestRow = score, c, r
                                end
                            end
                        end
                    end
    -- 至少要有 1 个暴露面（score = 10 - 距离）才算地表
                    if bestCol ~= nil and bestScore >= 9 then
                        surfaceCells = surfaceCells + 1
                        local airUp = not GroundAt(bestCol, bestRow + skyStep)
                        local airDown = not GroundAt(bestCol, bestRow - skyStep)
                        local blockId, fillStep = dirtId, nil
                        if airUp then
                            blockId = GrassFor(bestCol)
                            fillStep = -skyStep
                        elseif airDown then
    -- 洞顶、倒悬：放土块，往地形里侧铺
                            fillStep = skyStep
                        end
                        Blocks.Place(bestCol, bestRow, blockId, "dirt")
                        if Blocks.IsGrassType(blockId) then
                            grassPlaced = grassPlaced + 1
                        else
                            dirtPlaced = dirtPlaced + 1
                        end
                        if fillStep ~= nil then
                            for d = 1, depth do
                                local soilRow = bestRow + fillStep * d
                                if not __MCF_SCOPE.GridGrid.InRange(bestCol, soilRow) then break end
                                if not GroundAt(bestCol, soilRow) then break end
                                Blocks.Place(bestCol, soilRow, dirtId, "dirt")
                                dirtPlaced = dirtPlaced + 1
                            end
                        end
                    end
                end
            end
        end
        return grassPlaced, dirtPlaced, stonePlaced, deepPlaced, surfaceCells
    end
    return { cells = cells, placeColumn = PlaceColumn }
end
-- 取（或懒建）填充上下文并铺一列。cells 换了就重建：换图 / 重铺必须重算洞形。
function Terrain.Sample.PlaceBlocks(cells, onlyCol)
    if not __MCF_SCOPE.Config.BlocksFromTerrain then return 0, 0, 0, 0, 0 end
    local ctx = Terrain.Sample.ctx
    if ctx == nil or ctx.cells ~= cells then
        if Terrain.Sample.ResetCaveCache ~= nil then
            MCF_Invoke(Terrain.Sample.ResetCaveCache)
        end
        ctx = Terrain.Sample.BuildContext(cells)
        Terrain.Sample.ctx = ctx
    end
    if ctx == nil then return 0, 0, 0, 0, 0 end
    return ctx.placeColumn(onlyCol)
end
-- 读一个返回数字的引擎接口，取不到就当 0
function __MCF_SCOPE.ReadNumber(name, ...)
    local value = __MCF_SCOPE.Util.SafeCall(name, ...)
    if not __MCF_SCOPE.Util.IsFinite(value) then return 0 end
    return math.floor(value)
end
-- 扫一遍全图地形：块 -> 顶点 -> 相邻顶点之间的边 -> 格子标记 -> 方块
