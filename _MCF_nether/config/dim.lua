-- config/dim.lua —— 下界维度声明（纯数据；校验 / 分配索引 / 物化进 data 全由 _MCF 负责）
-- 固定索引的字段名是 fixed（1..99 是给具名拓展模组预留的号段），不是 index。
--
-- ★ 地形形态按"原版下界的观感"来：上下两头**都是**实心岩层，
--   中间留一条洞窟带（玩家活动空间），而不是一整块实心或满屏空心。
--
--   纵向布局（比例：0 = 天空侧，1 = 地心侧）：
--     0%   ~ 1%    天空侧基岩盖（ceiling.rows 由框架按 1% 折算）
--     1%   ~ 20%   倒置岩层：头顶厚厚一层下界岩（inverted 段）
--     10%  ~ 40%   玩家活动带的起伏地表（surface + noise，规格要求 10%~40%）
--     20%  ~ 99%   倒置岩层下沿 + 地心侧实心岩体（由 base 填充到 floor）
--     99%  ~ 100%  地心侧基岩底（floor.rows 同样按 1% 折算）
--
--   "倒置"指的是顶部岩层从天花板往下长（像倒挂的地面），洞窟在中间被挖穿，
--   所以玩家看到的既有天花板也有地板。caves 只删不填，两条基岩封边挖不穿。
MCF_NETHER_DIM = {
    key = "nether",
    fixed = 1,
    name = "下界",
    solid = true,
    terrain = {
-- 盐：地形噪声的键，全模组唯一（下界段 51xx）
        salt = 5101,
-- 地表以下填下界岩；open 省略 = 地表以上留空
        base = "netherrack",
-- 表层比例：0 = 天空侧，1 = 地心侧。
-- ★★ 关键：这个比例量的是"地面最上层那一行"，**它下面是实心、上面是空气**。
--    所以"正常水平高度 10%~55%"必须换算成**从天空侧**的比例：
--      从底部 55%  ==  从天空侧 45%
--    取 0.48（= 从底部 52%）。振幅用 amp（见下），实际范围由 surfaceClamp 兜底。
--    （最早误写成 surface = 0.25 = 从天空侧 25%，地面被抬到接近天花板、
--      下面 90% 全是实心，实机看到的就是"满屏下界岩、没有活动空间"。）
-- ★★ 需求5「地形占比调到 66%」：这里的 surface 直接决定"地表以下有多厚"，
--    是整张地图实心占比的第一参数。实心占比 = 基岩盖 + 倒置岩层 + 地表以下岩体，
--    再减掉主廊与洞窟挖掉的量。按 125 行的图估算：
--      0.8%(盖) + 24%(倒置) + 52%(地表以下) ≈ 77%  →  挖掉约 11%  ≈  66% 实心
--    上一版 surface = 0.675（地表以下只有 33%）算出来只有约 52% 实心，
--    实机上就是"洞多得能飞起来、一眼看不到几块岩体"。改这一个数最直接。
        surface = 0.48,
-- 起伏：amp 决定高差（±amp × 图高），scale 是噪声桶宽（列，越大越平缓）。
-- 当前 amp = 0.08、scale = 36：139 行的图上总高差约 22 行，是平缓的丘陵起伏。
-- surfaceClamp 必须包住 surface ± amp 的区间，否则噪声会被整段裁掉（地形变水平）。
        -- [Codex 2026-11-20] More frequent, steeper terrain relief.
        noise = { amp = 0.12, scale = 13, salt = 5101 },
-- 起伏的纵向夹紧（比例，从底部量）：30% ~ 78%。
-- 只做"别顶穿天花板 / 别贴近地心"的安全网，不是整形工具。
        surfaceClamp = { min = 0.30, max = 0.78 },
-- 地心侧硬底 / 天空侧硬顶：整层基岩封死，防止挖穿掉进虚空。
-- rows 用"比例"写法（< 1 时按地图行数折算，见 _MCF/scripts/dim/registry.lua
-- 的 RowsOf），规格要求顶部基岩只占 1%，所以这里写 0.01。
-- ★ 底部同样是 1%：上下对称，不会出现"底下厚厚一层基岩"把 99% 的岩体挤掉。
        floor = { block = "bedrock", rows = 0.01 },
        ceiling = { block = "bedrock", rows = 0.01 },
-- 倒置岩层：从天花板往下再压一层下界岩（"倒置生长"的岩体），
-- 这样萤石是挂在下界岩底面、而不是直接贴在基岩上 —— 和原版观感一致。
--   rows  = 从天花板（基岩盖下沿）往下铺几行（比例写法：0.18 = 地图高度的 18%）
--   block = 铺什么（下界岩）
--   amp   = 顶板厚度的起伏幅度（比例）；scale = 起伏桶宽（列）。
--           小振幅 + 宽桶，天花板底面是缓坡，不会出现一排垂下来的尖锥。
--   salt  = 起伏噪声的键（下界段 55xx）
-- ★ 铺在基岩盖**下方**，不与基岩抢行；0.18 让倒置岩占到 1%~19%（随起伏浮动）。
        inverted = {
            block = "netherrack", rows = 0.18, salt = 5501,
            amp = 0.045, scale = 36,
        },
-- 主洞窟层：保证**横贯全图、始终连通**的活动空间。
-- ★ 光靠 caves 噪声挖出来的是不连通气泡，运气差整片实心（实机就是这样）。
--   这一段改成按列强制开凿：从"倒置岩层底行 + ceilingGap"挖到
--   "本列地表行 - floorGap"，边界再用平滑噪声上下抖 wobbleRows 行。
--   ceilingGap = 天花板留多厚（保顶板不塌）
--   floorGap   = 地面留多厚（保地表不被挖穿，挖到地表上方为止）
--   maxRows    = 主廊最大高度（行）。不设限会一次性挖空整段，看着是个空盒子
--   wobbleRows = 主廊高度起伏幅度（行）；越大越像天然洞窟
--   scale      = 边界噪声桶宽（列）
--   salt       = 噪声键（下界段 59xx）
        gallery = {
            salt = 5901, scale = 6,
            ceilingGap = 2, floorGap = 3, maxRows = 9, wobbleRows = 2,
        },
-- 洞窟：两套噪声都过阈才挖，成片连通、不是麻点。
-- ★ V0.9 把阈值继续抬高、maxRatio 调低：主洞窟层已经负责"能走"，
--   噪声洞窟只用来在主廊之外挖出支洞和洞室，不需要挖得多。
--   shell = 4 表示地表往下 4 行不挖：台地顶只有 3 行厚时，shell=2 会把它
--   掏成"一层薄壳 + 底下大空腔"，实机看就是台地像悬在天上的石板。
--   加到 4 行后台地顶是实心的，洞窟从台地内部才开始。
        caves = {
            -- [Codex 2026-11-20] Continuous narrow underground passages.
            tunnelMode = true, tunnelBands = { 0.62, 0.76, 0.89 },
            tunnelRadius = 1, tunnelJitter = 0.025, tunnelScale = 12,
            salt = 5401,
            scaleX = 5, scaleY = 4, threshold = 0.60,
            scaleX2 = 26, scaleY2 = 18, threshold2 = 0.58,
            shell = 4, maxRatio = 0.22,
        },
        -- [Codex 2026-11-20] Small floating formations in the open gallery.
        floating = { span = 15, width = 4, chance = 0.7, aboveSurface = 4, salt = 5480 },
-- 岩浆湖：原版下界最标志性的地貌，规格要求"应该很多"。
-- ★★ 第四轮重做（用户反馈"大片岩浆应该是一个点向周围扩散的，而不是统一生成在固定层数"）：
--    之前那套参数是"surfaceOffset 定池面 + depth 定池厚 + wobble 轻微抖动"，
--    本质是**跟着地表走的一条水平带** —— 实机 Ctrl+P 的 50 行 dump 里，
--    83 列的岩浆全挤在 row 27~36（见 AI_WORK/dump_nether.txt），就是横向一条，
--    完全没有"一潭湖"的形态。
--    现在框架侧换成**椭圆池**：按列切桶（poolSpan 列一个桶），每桶抽一次
--    "有没有池 / 池心列 / 池心行 / 横半径 / 纵半径"，列内用椭圆方程
--    half = ry * sqrt(1 - (dx/rx)^2) 算出该列应有几行岩浆。
--    同一桶的所有列共享同一组池心与半径，于是相邻列拼成
--    "中间最深、两头收尖"的一整潭湖，池岸从中心向外自然扩散。
--   block       = 填什么（lava）
--   chance      = 每个桶里出现一个池子的概率（1.0 = 每桶一个，最密）
--                 实际取 0.92：留一点空隙，不然整张图几乎被岩浆铺满
--   poolSpan    = 桶宽（列）：越大池子越少越大，越小越密越碎
--   poolWidth   = 横半径上限（列）：池子最宽 = 2 * poolWidth + 1
--   poolHeight  = 纵半径上限（行）：池子最深 = 2 * poolHeight + 1
--   poolRowMin/Max = 池心所在的纵向比例带（0 = 天空侧，1 = 地心侧）
--                   0.55~0.94 落在岩体内部，不会飘到地表以上的空气里；
--                   ★ 不能用"地表往下偏移"定位池心，因为地表逐列起伏，
--                     同一潭湖会在相邻列错开高度，椭圆被折断成锯齿。
--   salt        = 噪声盐，换一局换一种分布
-- ★ 密度靠 poolSpan 控制，不靠逐列掷骰子（逐列掷骰正是上一版"像带子"的原因之一）。
--   离线复算（AI_WORK/pool_probe.py，83x50、岩体约 20 行/列）：
--     span 9 / w6 / h4 / ch1.00 → 岩浆约占实心 13%，池子彼此连成一大片；
--     span 12 / w5 / h5 / ch0.92 → 约 9%，5~6 潭独立湖，最厚约 13 行  ← 当前值
--     span 15 / w5 / h6 / ch1.00 → 约 7.4%，5 潭，最厚 12 行
--   想要更多更碎就减 span，想要更少更稀就加 span；池子太浅就加 poolHeight。
        sea = {
            -- [Codex 2026-11-20] Disable buried isolated lava pools.
            block = "lava", chance = 0, poolSpan = 12,
            poolWidth = 5, poolHeight = 5,
            poolRowMin = 0.55, poolRowMax = 0.94,
            salt = 5601,
        },
-- 贴顶 / 贴地装饰：on 只认 ceiling / floor / surface 三种落点
-- ★★ 第四轮修正（用户反馈"萤石应该是倒置生成在上方的，但他生成在了基岩层的下方"）：
--    上一版 on = "ceiling" 走的是 SkywardSolidRow = "这一列最靠天空的实心格"，
--    而基岩盖正下方紧挨着就是倒置岩层的第一行 —— 所以萤石被写进了
--    "贴着基岩盖下沿"的那一格，实机看就是长在基岩层下面，玩家一眼就看出不对。
--    现在框架侧改用 ColumnCells 回带的 invBottomRow（倒置岩层朝地心的最后一行），
--    装饰挂在那里才是"从洞顶垂下来"，也就是下界岩的底面 —— 与原版一致。
--    surface = 贴地表那一格；floor = 这一列最靠地心的实心格（基岩底之上）。
        patches = {
-- ★ biomes 字段 = 允许落这个装饰的群系白名单（框架 AttachPatches 逐列先算
--   BiomeAt，再拿 patch.biomes 比对；没写 biomes 的 patch 仍然全维度生效）。
--   上一版 18 条 patch 一条都没写白名单，于是猩红菌岩/诡异菌岩/菌光体/垂泪藤
--   会被 Noise01 均匀撒到**每一个**群系上 —— 灵魂沙峡谷里长着荧光菌光体、
--   玄武岩三角洲地表突然冒出一块鲜红菌岩，实机看就是"群系掺杂着乱七八糟的方块"。
--   现在按原版的分区语义逐一收口，下界荒野只留最朴素的下界岩地表。
--   spread = 落点生成后向四周空气随机扩散的最大格数（1~3 格成簇，萤石用）
--   length = 沿地心方向垂挂的最大格数（藤蔓 / 菌光体用）
            -- ★ 萤石单团调大（用户反馈"单团数量太少"）：spread 3 → 6，落点概率略升。
            { block = "glowstone", salt = 5201, chance = 0.090, on = "ceiling",
                spread = 6 },
-- ★ 菌光体不再作为天花板装饰生成：原版菌光体只长在巨型菌伞盖里
--   （以及堡垒遗迹），挂在洞顶会和萤石混淆。之前这条 patch 就是用户看到的
--   "菌光体生成在了萤石位置"的来源，已删除。
            { block = "soul_sand", salt = 5202, chance = 0.070, on = "floor" },
            { block = "soul_soil", salt = 5206, chance = 0.050, on = "floor" },
-- magma_block 本来就是全下界的岩浆湖岸产物，不设白名单
            { block = "magma_block", salt = 5203, chance = 0.060, on = "surface" },
-- ★ 装饰必须写 decor = true：落在"地表之上那一格"而不是顶掉地表。
--   不写的话同一列会出现"地表菌岩被菌索替换、下面又是菌岩"的两层错位。
-- ★ 下界苗只长在诡异森林（原版口径）：下界苗是诡异森林的植被，
--   绯红森林和荒野都不该有；以前白名单写成了绯红森林，青色小苗会冒错地方。
            { block = "nether_sprouts", salt = 5204, chance = 0.070, on = "surface",
                biomes = { "warped_forest" }, decor = true },
-- ★ 群系地表点缀：菌岩这一格已经由 biomes 段的 surfaceBlock 铺好了
--   （crimson_forest → crimson_nylium、warped_forest → warped_nylium），
--   原来这里又各挂一条 surface patch，等于在同一格上写两遍菌岩 ——
--   在"地表层厚度 ≥2 行"的旧参数下就成了用户看到的"两层地表"。
--   这两条已经删除，菌岩统一由群系段负责。
            { block = "crimson_roots", salt = 5209, chance = 0.028, on = "surface",
                biomes = { "crimson_forest" }, decor = true },
            { block = "warped_roots", salt = 5210, chance = 0.024, on = "surface",
                biomes = { "warped_forest" }, decor = true },
            { block = "crimson_fungus", salt = 5211, chance = 0.020, on = "surface",
                biomes = { "crimson_forest" }, decor = true },
            { block = "warped_fungus", salt = 5212, chance = 0.018, on = "surface",
                biomes = { "warped_forest" }, decor = true },
-- ★ 垂泪藤 / 缠怨藤已删除（用户需求：诡异 / 绯红两种藤都不要，不需要垂吊在天花板）。
--   这里不再生成任何挂在洞顶的藤；巨型菌的蓝图也同步去掉了 V 格（见 config/growth.lua）。
--   方块定义仍保留在 config/blocks.lua：老存档里已经长出来的藤还能正常挖掉 / 掉落，
--   只是新地图不会再出现。
-- 玄武岩三角洲的地表是磨制 / 平滑玄武岩（别的群系不该出现玄武岩柱残块）
            { block = "polished_basalt", salt = 5215, chance = 0.022, on = "surface",
                biomes = { "basalt_deltas" } },
            { block = "smooth_basalt", salt = 5216, chance = 0.018, on = "surface",
                biomes = { "basalt_deltas" } },
-- 灵魂沙峡谷的骨块残骸
            { block = "bone_block", salt = 5217, chance = 0.026, on = "floor",
                biomes = { "soul_sand_valley" } },
        },
-- 团块矿脉：row 是纵向比例带（0 = 天空侧，1 = 地心侧）。
-- 每条脉在宿主岩里按八方向长成团块（GrowBlob，做法与主世界矿物一致），
-- 洞窟挖空以后矿脉会自然地贴在洞壁上，和原版观感一致。
--   chance = 每列出脉概率；size = 脉的格数范围；probe = 落点落空时向地心顺延的格数
--   rolls  = 每列独立掷骰次数：6 = 期望矿脉数量是原来的 6 倍（chance 不封顶）
-- 下界没有石头 / 深板岩分层，矿只替换下界岩（含倒置岩层），不碰空气、液体、基岩。
-- 若嫌少优先加 rolls / chance，若嫌多优先减 size。
        blobs = {
-- ★ 下界合金密度减半（用户要求）：rolls 4 → 2，回到最初的密度。
            -- [Codex 2026-11-20] Deep rare debris, no quartz or gold in deltas.
            { block = "ancient_debris", salt = 5301, chance = 0.025, rolls = 1, size = { 1, 3 }, row = { 0.70, 0.97 }, probe = 10 },
            { block = "nether_quartz_ore", salt = 5302, chance = 0.180, rolls = 6, size = { 2, 7 }, row = { 0.05, 0.99 }, probe = 10, biomes = { "crimson_forest", "warped_forest", "soul_sand_valley", "nether_wastes" } },
            { block = "nether_gold_ore", salt = 5303, chance = 0.160, rolls = 6, size = { 2, 7 }, row = { 0.05, 0.99 }, probe = 10, biomes = { "crimson_forest", "warped_forest", "soul_sand_valley", "nether_wastes" } },
            { block = "lava", salt = 5306, chance = 0.12, rolls = 2, size = { 1, 1 }, row = { 0.50, 0.95 }, probe = 10 },
            { block = "magma_block", salt = 5307, chance = 0.12, rolls = 2, size = { 2, 5 }, row = { 0.20, 0.95 }, probe = 10, biomes = { "basalt_deltas" } },
-- ★ 黑色岩 / 玄武岩团块加回，但限定在玄武岩三角洲（blob.biomes 白名单）：
--   它们是三角洲的"突起"岩体，其它群系不该出现（上一版全群系乱撒被当成"奇怪方块"）。
--   堡垒建材（镶金黑石 / 裂纹砖 / 红色下界砖）仍然不撒：原版只在堡垒遗迹结构里。
            { block = "blackstone", salt = 5304, chance = 0.050, size = { 2, 5 }, row = { 0.30, 0.95 }, probe = 6, biomes = { "basalt_deltas" } },
            { block = "basalt", salt = 5305, chance = 0.045, size = { 2, 5 }, row = { 0.25, 0.90 }, probe = 6, biomes = { "basalt_deltas" } },
        },
-- 群系分带：按列（X 轴）把下界切成原版的五种群系，每段用自己的一组方块。
-- 框架在 ColumnCells 里按 col 判定命中的群系，命中后：
--   · surfaceBlock —— 这一段的地表方块（菌岩 / 灵魂沙 / 玄武岩…）
--   · surfaceDepth —— 地表往下这么多行都铺 surfaceBlock（形成"地表层"）
-- ★★ 群系宽度用**绝对列数**（X 轴跨度），与地图宽度无关：
--   所有群系默认最小 35 列、最大 70 列（用户口径：X 范围 35~70）。
--   单个群系可以在自己的记录里写 minX / maxX 覆盖全局值（例如灵魂沙峡谷 50~80）。
--   generate.lua 的 WidthRange 优先读群系自带的 minX/maxX，没有再走这里的全局值，
--   所以调单个群系只改它自己那一行，不用动全局。
--   不写 biomeMinRatio / biomeMaxRatio，框架就走 biomeMinWidth / biomeMaxWidth。
--   四个字段必须一起改：全局值走的是 WidthRange 的 cells 上下限，
--   只改 Width 不改 Cells 等于没改。
--   WidthRange 还有一道保护：最小段宽不超过图宽的 60%，窄图上至少保留两个群系。
-- ★ weight 是"这一段抽到哪个群系"的相对权重，五种各 20（合计 100）：
--   一段宽的图最多也就两三个群系，权重再压低某一项，那种群系整局都可能见不到。
-- ★★ surfaceDepth 写**行数**，不再写比例（比例会随地图行数放大成多层）。
--   菌岩在原版里只有最上面那一格，所以写 1；灵魂沙是厚土层，写区间 { 3, 4 }
--   让每列在 3~4 层之间随机，整片一样厚反而像贴上去的一块板。
--   框架侧（ColumnCells）把厚度统一夹在 [1,4]。
-- ★ biomeMinCells / biomeMaxCells 是全局硬性上下限（只约束没写 minX/maxX 的群系）。
        biomeMinWidth = 35,
        biomeMaxWidth = 70,
        biomeMinCells = 35,
        biomeMaxCells = 70,
        biomes = {
-- 1) 绯红森林：绯红菌岩地表
            { key = "crimson_forest", salt = 5701, weight = 20,
              surfaceBlock = "crimson_nylium", surfaceDepth = 1 },
-- 2) 诡异森林：诡异菌岩地表
            { key = "warped_forest", salt = 5702, weight = 20,
              surfaceBlock = "warped_nylium", surfaceDepth = 1 },
-- 3) 灵魂沙峡谷：灵魂沙 / 灵魂土混铺，厚度 3~4 层（原版就是厚厚一层）
--    ★ crevice 已重写为"按段分配"：一段灵魂沙峡谷里**必定**挖 1~2 条，
--      不再按 span 逐桶掷骰（旧写法一段里要么一条都没有，
--      要么连成筛子，两次实机截图分别是"没峡谷"和"到处都是坑"）。
--        count  = 一段里几条（{1,2} = 1 或 2）
--        width  = 谷宽（列），5~9
--        depth  = 谷深（图高比例），0.10~0.16；139 行的图约 14~22 行
--        inset  = 距段边界至少留几列，避免峡谷贴着群系分界断开
--      断面是"宽平底 + 陡壁"：中心 70% 宽度保持全深，两侧各 15% 宽度起坡，
--      谷缘每列再抖 1 行，砍口不会齐成一条直线。
--    ★ 单群系 X 跨度覆盖（用户需求）：灵魂沙峡谷 50~80 列，比其它群系更宽。
--      minX / maxX 是绝对列数，优先于上面的全局 35~70；地图太窄时按图宽收边。
            { key = "soul_sand_valley", salt = 5703, weight = 20,
              minX = 50, maxX = 80,
              surfaceBlock = "soul_sand", surfaceDepth = { 3, 4 },
              crevice = { count = { 1, 2 }, width = { 5, 9 },
                          depth = { 0.12, 0.18 }, inset = 10, salt = 5753 } },
-- 4) 玄武岩三角洲：整片玄武岩（原版这一带就是玄武岩台地 + 黑石斑块 + 岩浆湖）。
--    ★ 整片黑石会发黑得看不出层次，所以填充岩与地表层都用 basalt，
--      黑石只由下面的 blob 零星成团。
--    ★ terrace = 台地：在**本列原有起伏**上加 0~8 行台阶高度，
--      每 span 列一条，相邻两条的落差必须超过 2 行（gap 最低按 3 算），
--      不够就沿当前方向逐格累积到达标；条内等高、条间硬切；
--      靠近群系边界 fade 列内高度收回 0，
--      所以三角洲是"原地貌上叠了一层台地"，不再是悬在邻段之上的一堵城墙。
--    ★ lake = 台地湖：只有比左右两条都低的"盆"才蓄岩浆，占整条（两端留 inset 列岸），
--      深度 depth 行。三角洲的岩浆湖就嵌在台地之间，而不是全局椭圆池被逐列夹出来的橙团。
--    ★ noSea = 关掉全局椭圆池（原因见上）。
            { key = "basalt_deltas", salt = 5704, weight = 20,
              surfaceBlock = "basalt", surfaceDepth = 3,
-- 整列填充岩换成玄武岩：洞壁 / 地表 / 台地壁都是玄武岩
              -- [Codex 2026-11-20] Blackstone throughout, including inverted ceiling.
              baseBlock = "blackstone", invertedBlock = "blackstone",
              -- [Codex 2026-11-20] Scattered one-cell lava and magma on the surface.
              surfaceScatter = { lava = 0.20, magma = 0.35, salt = 5774 },
-- 与邻段交界处的过渡列数：这几列按噪声逐渐退回下界岩，边界不是一条直色墙
              blend = 0,
              noSea = true,
              terrace = { span = 8, low = 0, high = 8, gap = 3, fade = 12,
                          lake = { chance = 0.70, depth = { 2, 5 }, inset = 1 },
                          salt = 5764 } },
-- 5) 下界荒地（默认）：下界岩，什么都不换
            { key = "nether_wastes", salt = 5705, weight = 20,
              surfaceBlock = "netherrack", surfaceDepth = 1 },
        },
    },
}
return MCF_NETHER_DIM
