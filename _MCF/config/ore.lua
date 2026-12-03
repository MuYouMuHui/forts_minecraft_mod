-- ore/config.lua —— 矿物生成参数（重写）
Ore = Ore or {}
Ore.config = {}
-- 总开关：关掉就一个矿都不生成
-- master switch for ore generation
Ore.config.Enabled = true
-- 全图矿物总量倍率（1 = 默认）。0.5 = 矿只有一半，2 = 矿区翻倍
-- global ore density multiplier
Ore.config.DensityScale = 1
-- 矿物最多占岩层体积的百分之几（硬上限）
-- 一条脉根本长不满就被旁边的脉挤死，剩下的全靠"挪几格硬塞"补，
-- 于是整片矿层连成一片、只剩零星石柱 —— 看起来就是蜂窝/条纹。
-- 这里按体积封顶，密度倍率再大也只是把矿脉铺得更密，不会把岩层吃掉。
-- 登记表 share 总和
-- 约 38.9%（2026-12：红石 2.5 → 5.0 后），这个封顶必须跟着抬，
-- 否则等比压缩会让提升全部白费，而且会把其它矿一起压小。
-- 40 × 38.89 / 36.39 ≈ 42.7，取整 43（余量 < 0.6%，在脉数取整噪声之内）。
-- hard cap on how much of the rock layer can become ore
Ore.config.MaxFillPercent = 43
-- 一条脉没长到 veinMin 的这个比例就算"碎点"，整条撤销
-- 碎点是最刺眼的那种：一格一格散在石头里，像噪点
-- veins that fail to reach this fraction of veinMin are rolled back entirely
Ore.config.MinKeepRatio = 0.5
-- 往下最多量多少格岩层（量到地图底就停，这里只做上限保护）
-- how many cells downward to probe the rock layer
Ore.config.ProbeDepth = 128
-- 矿脉离基岩顶至少留几格（叠在每种矿自己的 clearance 之上）
-- 基岩不是矿的宿主，但不先算清楚分界就会撞进去白费一次尝试
-- cells of rock kept between the deepest ore and the bedrock layer
Ore.config.BedrockClearance = 1
-- 岩层太薄的地图自动加密：平均岩层厚度低于 ShallowRockDepth 时，
-- 矿物总量乘 ShallowBoost（小图岩层只有十几格，不加密会稀得看不见）
-- thin maps get a density boost
Ore.config.ShallowRockDepth = 24
Ore.config.ShallowBoost = 10
-- 常见矿（煤/铜/铁）有多少配额留给石头层
-- 这个值乘在"深板岩体积占比"上，决定常见矿在两层之间怎么分：
-- 1.0 = 两层密度完全一致（默认；常见矿总量已经调高，不必再偏向浅层）
-- 0.7 = 石头层明显更富，深板岩的煤铜铁会少一些
-- 0.5 = 石头层约拿 70%，深板岩里煤铜铁比较罕见
-- 注：石头带通常只有 15 行、深板岩有 30+ 行，所以同一份配额摊到
-- 石头层时密度天然更高，看起来本来就更富。
-- share of the deepslate quota kept by common ores; lower = more in the stone band
Ore.config.ShallowPreference = 0.78
-- 每种矿最少长几条（再小的图也保证每种矿至少有一条）
-- minimum veins per ore kind
Ore.config.MinVeins = 3
-- 小图补偿：整张图岩层总格数低于 SmallMapCells 时，矿物总量按比例补足
-- （小图只有一两千格岩层，10% 也就一百来块，一局挖两下就没了；
-- 大地图远超这个值，不受影响）
-- small maps get a proportional boost so the absolute ore count stays usable
Ore.config.SmallMapCells = 6000
-- 小图补偿的上限倍数（别把 40x48 的小图补成矿洞）
-- upper bound of the small-map boost
Ore.config.SmallMapMaxBoost = 1.0
-- 小图单独的矿物占岩层上限（低于 MaxFillPercent）
-- 小图岩石格少，跟着 MaxFillPercent 一起抬（21:17 ≈ 34:27 ≈ 38.9:30）
-- 保持同比例，小图与大图的"拥挤观感"才一致。
-- tighter cap for small maps so they don't look like swiss cheese
Ore.config.SmallMapFillPercent = 30
Ore.config.XrayMode = 1
-- 下界岩浆的矿物剔除：0 = 关闭（岩浆始终可见）/ 1 = 随透视（按 Xray 规则遮挡）/ 2 = 始终遮挡
-- 只影响非主世界；主世界的水 / 岩浆湖保持原样
-- nether lava culling: 0 = off, 1 = follow xray rules, 2 = always hidden
Ore.config.XrayLavaMode = 1
-- 切换按键（三种循环）/ hotkey to cycle the modes
Ore.config.XrayKey = "n"
-- 模式 2 的半径（格）/ radius of the nearby mode
Ore.config.XrayRadius = 6
-- 模式 2 方框的颜色 / box colour of the nearby mode
Ore.config.XrayColour = { r = 255, g = 90, b = 220, a = 220 }
-- 模式 2 每帧最多画多少个方框 / max boxes per frame
Ore.config.XrayMaxBoxes = 400
-- 方框的世界 Z / world Z of the boxes
Ore.config.XrayZ = -200
