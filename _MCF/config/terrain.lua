-- terrain/config.lua —— 地形取样与地形绘制配置
Terrain = Terrain or {}
Terrain.config = {}
-- 取样
-- 是否扫描地形 / run the terrain scan
Terrain.config.SampleEnabled = true
-- 是否按地形铺方块（地表草块 + 下面土块）/ place blocks from the scan
Terrain.config.BlocksFromTerrain = true
-- 地表下面再铺几层土块（1 = 只铺地表草块和一层土）
-- 只在 FillGround = false 的"只铺表皮"模式下使用
-- how many dirt layers under the grass surface (only when FillGround = false)
Terrain.config.SoilDepth = 3
-- 填满整块地形：每个在地形内部的格子都放方块，露天的放草块、被埋的放土块
-- 关掉就只沿着地形轮廓铺一层表皮（会有缝，看起来像梳齿）
-- fill every cell inside the terrain: grass on top, dirt underneath
Terrain.config.FillGround = true
Terrain.config.DeferFill = true
-- 缓存地面段时每帧处理多少列（开局限速主要在这一步，别调太大）
-- columns captured per physics frame
Terrain.config.CaptureColumnsPerFrame = 12
-- 岩石层（石头）：从土往下最多这么多层，再往下全是深板岩。
-- 现在改成固定深度：石头最多这么多层，剩下的全归深板岩，跟原版分层一致。
-- 从 10 改到 20：石头带太薄的话玩家刚挖下去就进深板岩，
-- 而且浅层矿（石头里的那批）几乎没有落脚的地方。
-- how many stone layers sit under the soil; everything deeper is deepslate
Terrain.config.StoneMaxDepth = 16
-- 石头/深板岩分界的每列抖动（格）：0 = 一条笔直的水平线
-- per-column jitter of the stone/deepslate boundary
Terrain.config.StoneJitter = 3
-- 随机地形（wave 系列档位）的最小岩层保证：
-- · 只对随机地形生效，地形种子 / 原版地图模式完全不动
-- · 最小石头层：只有地图网格高度（GridGrid.rows）>= MinStoneLayerMinRows 时才生效，
-- 小于这个高度时按原来的 StoneMaxDepth 走（矮图本来就铺不出那么多层）
-- · 最小深板岩层：只有地图网格高度 >= MinDeepslateLayerMinRows 时才生效
-- minimum rock layer guarantees for the generated (wave) terrain
Terrain.config.MinStoneLayers = 24
Terrain.config.MinStoneLayerMinRows = 60
Terrain.config.MinDeepslateLayers = 10
Terrain.config.MinDeepslateLayerMinRows = 125
-- 基岩层：只铺在每列真正落到填充底部的那段地面的底部，厚度在这个区间里由噪声决定，
-- 所以边缘参差、整体 2~3 格，跟原版世界底的基岩一样。
-- 整段地面太薄（比基岩还薄）时不铺，否则浮空小岛会整块变成基岩；
-- 浮空岛/洞穴下方还有补底深板岩的段不会在半空额外生成基岩带。
-- bedrock thickness range, picked per cell by noise
Terrain.config.BedrockMinLayers = 2
Terrain.config.BedrockMaxLayers = 3
-- 基岩厚度的噪声斑块尺寸（格）：越大基岩底面越平，1 = 每格乱跳
-- lattice size of the bedrock thickness noise
Terrain.config.BedrockLattice = 3
-- 液体囊（静水 / 岩浆）：铺岩石时按"池心 + 椭圆"生成一汪汪的池子。
-- 同一个种子同一张图，所有端算出同一份分布；池子是静态方块，挖开就见，
-- 不会自己流动扩散（流动是 fluid 模拟的事，源头被挖掉才消退）。
-- liquid pools: deterministic pool centres + ellipse fill (water and lava share
-- the same algorithm, only the density/radius/depth differ)
-- 水囊：地表附近的石头层里撒池心，半宽 WaterPocketRadius、半高 WaterPocketLayers
-- WaterPocketRatio = 每个 lattice 格出池子的概率（0 = 关掉水）
-- 结果是池子数量降到原来的约三分之一、单个变大成一片水洼，总水量反而略降
-- （排除壳变小 → 给矿洞让出的空间更多）。标定见 docs/tools/cave_sim.py。
-- 液体扩散由 config/blocks.lua 的 FluidEnabled 控制（默认开启）。
Terrain.config.WaterPocketRatio = 0.15
Terrain.config.WaterPocketLattice = 11
Terrain.config.WaterPocketSeed = 57
Terrain.config.WaterPocketRadius = 6
Terrain.config.WaterPocketLayers = 2
-- 岩浆池：同一套池子算法，深度换到深板岩里，池子略大一点
-- LavaPocketLayers 同时是岩浆池的半高（层数）
-- 同样改"少量成片"：格距 7→13、半宽 3→5、半高 2→3、概率 0.15→0.18。
Terrain.config.LavaPocketRatio = 0.18
Terrain.config.LavaPocketLayers = 3
Terrain.config.LavaPocketLattice = 13
Terrain.config.LavaPocketSeed = 91
Terrain.config.LavaPocketRadius = 5
-- 矿洞（洞穴）：深度带 + 斜坡洞系图 + 可变宽度栅格化 + 连通剪枝。
-- 普通洞室仍只挖岩石并保留顶 / 底 / 左右 / 液体安全壳；地表入口是单独标记的
-- 斜坡巷道，可以挖开草皮和土，但仍不能挖基岩。洞系之间用实体岩石隔开。
-- 主巷道沿线按 CaveSpurChance 撒短支洞（死胡同 + 末端小洞囊），配合更密的
-- 洞室间距 / 更高的侧室概率，整体呈"窄主道 + 密集小分支"的蜿蜒矿网。
-- CaveEnabled = 总开关
-- CaveSystems = 洞系数量；0 = 自动（按地图宽度 / CaveSystemSpan 推，夹在 Min~Max）
-- CaveSystemSpan = 自动模式下每个洞系大约占多少列
-- CaveSystemGap = 洞系之间至少留几列完全不挖
-- CaveChamberSpacing = 洞室 / 分叉点横向间距（列）：越小分叉越密
-- CaveChamberLayerSpan / LayersMin / LayersMax = 洞室层间距（行）与层数上下限；
-- 层数 = 平均可用带宽 / LayerSpan，这样"每单位地层面积有多少洞室"不随地图尺寸变化
-- CaveChamberChance = 非脊线层出现洞室的概率（脊线层必出，保证贯通）
-- CaveChamberRadiusMin / Max = 洞室（分叉点洞囊 / 支洞尽头小洞囊）半宽（格）
-- CaveChamberFlatten = 洞室纵向压扁系数
-- CaveTunnelRadiusMin / Max = 主巷道半径沿路径随机变化的范围（格）；
-- 下限 1.5 是斜向巷道不断成对角相邻的最小值，默认 1.5~1.8，窄矿道
-- CaveWidthWaveLength = 宽度控制点沿中心线的间距（格）；相邻控制点平滑插值，
-- 默认 10，即大约每 20 格完成一次放宽 / 收窄周期，不会逐格抖动
-- CaveSurfaceEntrances = 每个洞系是否生成一个地表斜坡入口
-- CaveSlopeMinAngle / MaxAngle = 入口相对水平面的目标倾角（度，30~45）；
-- 侧室斜巷与短支洞按同一角度范围取角度，实际坡度还受 CaveBranchRunMax
-- 的位移上限约束（最陡约 70°，再陡就丢弃，绝不使用零水平位移的竖井）
-- CaveSlopeMinRun = 斜坡最小水平位移（格），避免边界附近退化成竖井
-- CaveBranchRiseMax = 侧室短斜巷的竖直最大抬升（行）；超过就丢弃这个侧室
-- CaveBranchRunMax = 侧室短斜巷的水平最大位移（列）；超过就按这个值夹住
-- （再陡会接近竖井，所以实际坡度还受 ~70° 上限过滤）
-- CaveChamberGap = 洞室 / 支洞之间的最小间隔（格，按椭圆半径和之外再留）
-- 这个检查是"防大厅"的关键：洞囊各自 3~5 格宽，叠三四个就是十几格空腔
-- CaveSpurLengthMin / Max = 短支洞中心线长度（格）；支洞是死胡同，尽头带小洞囊
-- 实际还会再夹到 6 格，避免支洞自己撑成大厅
-- CaveSpurRadiusMin / Max = 短支洞巷道 / 洞囊半径（格），比主巷道更窄形成层级差
-- CaveSideLayerRange = 侧室允许偏离脊线几层（0=只有脊线洞室）；实际还受
-- CaveBranchRiseMax / RunMax 限制，够不着的深层侧室会被丢弃而不是拉长折线
-- CaveLoopChance = 同层相邻侧室额外补横向环路的概率（只连相邻网格列）
-- 折线斜坡连接。地图越高层越厚，一条折线就能横跨整个洞系并跨多层，多条
-- 叠加后出现一大片空腔（几十格宽的空窗）。现在侧室一律是短直线斜巷，
-- 并用 CaveChamberGap 防止洞囊叠在一起。
-- 视觉上主道约 3 格高、洞室约 4~5 格，接近窄矿道而不是大厅。
-- CaveDespecklePasses = 去 1 格尖刺的最多遍数（收敛即停，0 = 关）
-- CaveBandMinCells = 可用带宽小于这个值就不在这一列挖普通洞室
-- CaveMinCover = 普通洞顶往上至少留几格岩石（不含草块与土层；入口除外）
-- CaveBottomCover = 洞底往下至少留几格岩石（叠在基岩厚度之上）
-- CaveEdgeMargin = 离地图左右边界至少几格不挖
-- CaveLiquidMargin = 离水 / 岩浆池至少几格不挖
-- CaveSeed = 形状种子；会再叠上本局种子（地形种子 / 全局种子），每局换一批洞
-- caves: depth band -> sloped chamber graph -> variable-width raster -> connected components
Terrain.config.CaveEnabled = true
Terrain.config.CaveSystems = 0
Terrain.config.CaveSystemMin = 2
Terrain.config.CaveSystemMax = 4
Terrain.config.CaveSystemSpan = 90
Terrain.config.CaveSystemGap = 6
Terrain.config.CaveChamberSpacing = 11
Terrain.config.CaveChamberLayerSpan = 12
Terrain.config.CaveChamberLayersMin = 2
Terrain.config.CaveChamberLayersMax = 12
Terrain.config.CaveChamberChance = 0.72
Terrain.config.CaveChamberRadiusMin = 1.5
Terrain.config.CaveChamberRadiusMax = 2.2
Terrain.config.CaveChamberFlatten = 0.8
Terrain.config.CaveTunnelRadiusMin = 1.5
Terrain.config.CaveTunnelRadiusMax = 1.8
Terrain.config.CaveWidthWaveLength = 10
Terrain.config.CaveSurfaceEntrances = true
Terrain.config.CaveSlopeMinAngle = 30
Terrain.config.CaveSlopeMaxAngle = 45
Terrain.config.CaveSlopeMinRun = 4
Terrain.config.CaveBranchRiseMax = 12
Terrain.config.CaveBranchRunMax = 5
Terrain.config.CaveChamberGap = 2.0
Terrain.config.CaveSpurChance = 0.55
Terrain.config.CaveSpurLengthMin = 4
Terrain.config.CaveSpurLengthMax = 6
Terrain.config.CaveSpurRadiusMin = 1.5
Terrain.config.CaveSpurRadiusMax = 1.8
Terrain.config.CaveSideLayerRange = 2
Terrain.config.CaveLoopChance = 0.38
Terrain.config.CaveDespecklePasses = 64
Terrain.config.CaveBandMinCells = 6
Terrain.config.CaveMinCover = 5
Terrain.config.CaveBottomCover = 3
Terrain.config.CaveEdgeMargin = 2
Terrain.config.CaveLiquidMargin = 2
Terrain.config.CaveSeed = 157
-- 随机地形（wave 模式）整体抬升：
-- 平均顶面低于地图高度 WaveLiftBelowRatio 时，所有列统一抬 WaveLiftRows 行。
-- wave terrain lift: raise the whole generated terrain when it sits too low
Terrain.config.WaveLiftRows = 20
Terrain.config.WaveLiftBelowRatio = 0.5
-- 随机地形的地面基准高度（占地图高度的比例）：0.55 = 中间偏上。
-- 不跟着原图地形走——原图贴底的图，跟着它生成出来整块地形也贴底。
-- base height of the generated (wave) terrain, as a ratio of map rows
Terrain.config.WaveBaseRatio = 0.55
-- 最低地图百分比高度：每一列的地表"离地图底面的厚度"至少占地图高度的这个比例。
-- 抬升 / 去倾斜只管平均值，边上塌一块时那一列仍可能贴着地图底变成水塘底；
-- 这里逐列兜底，不够就整列往天空方向抬（只抬不压，厚度不变）。
-- 0 = 关闭；0.35 表示 50 行高的图，任何一列至少要有 18 行厚的地面。
-- minimum ground thickness per column as a ratio of map rows (0 = off)
Terrain.config.WaveMinHeightRatio = 0.35
-- 投票里那几档"随机地形"的振幅倍率（旧口径，只对没配 WaveStyleRelief 的档位生效）：
-- wave 默认档，按种子在地图高度的 10%~26% 之间自己挑
-- amplitude multiplier per vote option (legacy, used when no relief ratio exists)
Terrain.config.WaveStyleAmp = {
    wave = 1.0,
}
-- 投票里三档"随机地形"的起伏强度：最高峰到最低谷的行数差 = 地图总高度 * 这个比例。
-- 这一项优先于上面的 WaveStyleAmp：生成完先按噪声形状造一遍，
-- 再由 scripts/terrain/source.lua 的 NormalizeRelief 做一次线性定标，
-- 所以实际落差是精确值，不会被基面/底面之间的可用高度削顶。
-- 数值调过一轮：0.50/0.70/0.90 做出来是"一条贯穿全图的高山"，玩家反馈太夸张，
-- 现在压到 0.16/0.24/0.34（丘陵级），想要更夸张就往上调。
-- relief strength (peak-to-trough span) per vote option, as a ratio of map rows
Terrain.config.WaveStyleRelief = {
    wave_small = 0.16,
    wave_large = 0.24,
    wave_extreme = 0.34,
-- 高山档（投票里的"高山（小起伏/大起伏/极端）"）：数值回到夸张档，
-- 并且 mountain_ 前缀在这份表里同时让 source.lua 走"少平滑 + 山尖顶到留白线"，
-- 所以是又高又尖的山，和上面的丘陵档明显不同。
    mountain_small = 0.50,
    mountain_large = 0.70,
    mountain_extreme = 0.90,
-- 饥饿游戏专用档：丘陵但要给"收缩区 + 四处跑图"留出空间，
-- 起伏取在 small 与 large 之间；不带 mountain_ 前缀，走常规平滑。
    hunger_hills = 0.22,
}
-- 起伏档位下每一列地表至少要留的地面厚度（占地图高度的比例）。
-- 定标会把最低谷往下压，这里留一点余量，避免那一列只剩一两格土。
-- 0.12 ≈ 地图高度的一成二是地面，谷底不会贴到基岩。
-- minimum ground thickness per column for relief styles, as a ratio of map rows
Terrain.config.WaveReliefMinThicknessRatio = 0.12
-- 起伏档位下最高峰离地图上沿至少留的高度（占地图高度的比例）。
-- 留白之后山尖不会顶到屏幕边，视觉上更像"丘陵"而不是"撑满整张图的高山"。
-- top margin kept above the highest peak for relief styles, as a ratio of map rows
Terrain.config.WaveReliefTopMarginRatio = 0.08
-- 起伏定标之后再做几遍 1-2-1 平滑（0 = 不平滑）。
-- 平滑把尖锥山头磨成圆坡，代价是落差被削掉一点 —— 定标会再做一次把它补回来。
-- smoothing passes applied to relief styles after normalization (0 = off)
Terrain.config.WaveReliefSmoothPasses = 2
-- 高山档（mountain_ 前缀）单独的平滑遍数与顶部留白：
-- 遍数越少山脊越尖（2 → 1），留白越小山越高（0.08 → 0.03）。
Terrain.config.WaveMountainSmoothPasses = 1
Terrain.config.WaveMountainTopMarginRatio = 0.03
-- 高山档谷底至少留的地面厚度（比丘陵档薄，山脚可以很窄）；
-- 0.90 档要占满 58/64 行，这里必须够薄，否则落差会被可用高度截掉。
Terrain.config.WaveMountainMinThicknessRatio = 0.05
-- 波形噪声的波长（单位：格，不是地图宽度比例）。
-- 3 个控制点，山脉遮罩又占约 41% 的起伏方差 —— 结构上就是一条贯穿全图
-- 的大斜坡，玩家看到的就是"左半边永远高、右半边永远低"。
-- 改成绝对格数后，地形特征密度不再随地图宽度变化（大图也有一样多的山头）。
Terrain.config.WaveOctaveScales = { 64, 32, 16, 7 }  -- n1/n2/n3/n4
Terrain.config.WaveMaskScale = 48  -- 山脉遮罩
-- 山脉遮罩增益倍率（原 2.0~3.6 太强，压到 0.6 倍）
Terrain.config.WaveMaskGainScale = 0.6
-- 生成后是否去掉整体线性倾斜（直接修"左高右低"）
Terrain.config.WaveDetilt = true
-- 去倾斜会削掉一部分起伏，这里补回来
Terrain.config.WaveAmpCompensate = 1.3
-- 扫地形时，只在地形包围盒外扩这么多格的范围里问 IsPointInGround
-- 范围越小开局越快；外扩太小会漏掉地形最外圈，别改到 1 以下
-- scan only inside the terrain bounds plus this margin
Terrain.config.ScanMargin = 4
-- 只取样贴地表的边，丢掉地形多边形的封口直边（天上/地下的长直线）
-- keep only surface edges, drop polygon closing edges
Terrain.config.SurfaceOnly = true
-- 判定模式：
-- "probe" = 先用引擎地面探针，探不出来退回中位数（默认，推荐）
-- "median" = 只用顶点行号中位数
-- "fixed" = 只用下面的 SkyStepFixed（调试/兜底）
-- sky direction detection mode: "probe" | "median" | "fixed"
Terrain.config.SkyStepMode = "probe"
-- fixed 模式的固定方向：-1 = 行号变小是往上，+1 = 行号变大是往上
-- -1 与下面 RowLow = 0 的地形行号约定一致
-- fixed sky direction: -1 = smaller row is up, +1 = larger row is up
Terrain.config.SkyStepFixed = -1
-- 探针取几列（等距取样，两端都取到）。列数越多越稳，但每列要问两次引擎
-- how many columns to probe; each probe asks the engine twice
Terrain.config.ProbeColumns = 5
-- 中位数判据的"明显偏离中线"阈值（占地图行数的比例）：
-- 中位数与 rows*0.5 的差要超过这个值才算看得出方向，否则当作无法判定
-- median must deviate from the map middle by this fraction of rows
Terrain.config.SkyStepMedianRatio = 0.1
-- 生成收尾自检：草块行的中位数与 skyStep 期望方向不一致时记日志并触发一次重建
-- one-shot self check after generation; logs and rebuilds the grid once on mismatch
Terrain.config.SelfCheck = true
-- 铺块前的方向反证：探针判出的 skyStep 必须与"顶点行号中位数"给的方向一致。
-- 不一致时采信中位数并记 `skyassert` 告警。
-- cross-check the probe result against the vertex-row median before filling
Terrain.config.SkyStepAssert = true
-- 行号被夹紧时是否记日志（排查倒置时打开，正常游玩可关）
-- log every clamped row number (useful while debugging the inversion bug)
Terrain.config.ClampWarn = true
-- 调试描线（默认开，按 O 键或改这里关掉）
-- 地形调试描线总开关：关掉后一帧都不画，不产生任何开销
-- master switch of the terrain debug overlay
Terrain.config.DebugDraw = false
-- 分项开关：地表线 / 顶点小叉各自可关，方便只看其中一层
-- sub switches: surface dashes and vertex crosses
Terrain.config.DebugEdges = true
Terrain.config.DebugVertices = true
-- 每帧轮廓线硬上限 / hard cap of outline lines per frame
Terrain.config.DrawMaxLines = 8000
-- 轮廓线存活时长（秒）/ outline lifetime in seconds
Terrain.config.DrawDuration = 0.25
-- 轮廓线世界 Z（z <= -100 才画在地形之上）/ world Z of outline lines
Terrain.config.DrawZ = -200
-- 顶点小叉颜色 / vertex cross colour
Terrain.config.VertexColour = { r = 80, g = 170, b = 255, a = 220 }
-- 顶点叉号大小占格子的比例 / vertex cross size ratio
Terrain.config.VertexScale = 0.28
-- 地表线段颜色 / surface dash colour
Terrain.config.EdgeColour = { r = 255, g = 150, b = 40, a = 220 }
-- 每格那段地表线两端各收缩多少（0.2 = 各缩 20%，格与格之间留缝）
-- shrink each per-cell dash at both ends so cells do not join into one line
Terrain.config.CellInset = 0.2
-- 地形上下限（行号）
-- 地形只从最高处（Y=50 那一行）往下生成，不再扫到地图底部：
-- 地图很高时下面几万格都是空的，白扫会卡死、方块数也会爆。
-- 行号方向由 skyStep 自动判断，这里只给绝对范围。
-- 地形最低行（再往下不铺方块）
Terrain.config.RowLow = 0
-- 地形最高行（Y 值最高的那一行；截图里的"地形最高是 50"）
Terrain.config.RowHigh = 1000000
Terrain.config.MaxDepth = 0
-- 原版地形删除逻辑已整体移除（terrain/clear.lua 已删除）。
-- 原版地形永远保留当背景，铺方块 / 采样 / 投票 / 波形地形不受影响。
