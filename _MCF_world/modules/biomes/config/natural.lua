--  natural.lua —— 主世界自然结构：字符蓝图 + 群系数量规则 + 破损度 + 奖励箱
--  结构全部由 rows 字符画 + palette（字符 -> 方块）描述；palette 的值可写成候选数组，
--  按顺序取第一个已注册的方块，拓展模组的方块没装时自动回退。
MCFBiomes = MCFBiomes or {}
MCFBiomes.NaturalConfig = {
    Enabled = true,
    PerFrame = 1,       -- 每物理帧最多铺几个结构
    EdgeMargin = 4,     -- 离地图左右边缘 / 群系边界留几列
    Gap = 2,            -- 同层结构之间最少隔几列
    MaxStructures = 256, -- 全图结构数量上限（防配置写太大卡死）
    MaxWidth = 27,      -- 村庄 3 连屋宽 27
    MaxHeight = 12,
-- 破损算法：r < Break 挖掉；Break <= r < Shift 位移；其它保留。
-- 位移格数 = 1 + floor(decay * MaxShift * 噪声)。
    DecayBreak = 0.65,
    DecayShift = 0.95,
    DecayMaxShift = 3,

--  村庄木料池：每栋房子随机抽一种木头，整栋统一
--  （屋顶 / 地板用它的木板，两侧墙用它的原木）。缺注册名的那一项自动跳过；
--  一件都取不到时退回 palette 里的候选数组。
    HouseWoods = {
        { planks = "oak_planks",      log = "biomes_oak_log" },
        { planks = "spruce_planks",   log = "biomes_spruce_log" },
        { planks = "birch_planks",    log = "biomes_birch_log" },
        { planks = "jungle_planks",   log = "biomes_jungle_log" },
        { planks = "acacia_planks",   log = "biomes_acacia_log" },
        { planks = "dark_oak_planks", log = "biomes_dark_oak_log" },
        { planks = "cherry_planks",   log = "biomes_cherry_log" },
    },

--  结构定义；placement.decay 写数字 = 固定破损度，写 {min,max} = 每座随机
--  placement.foundation = 地板下补石基的方块候选；foundationMax = 单栋最大补深，
--  超过时整栋下沉贴地（高侧略微埋进山体）。perHouse = 按每栋房子各自找平。
--  foundationGap = 石基离真实地表留几格空档：留空是给玩家出生 / 复活落脚用的，
--  补满会把那片地面整体抬高，SettleOnGround 就会把人吸到石柱顶或被挤进石头里。
--  placement.spacing = 与同模式其它结构的最小水平空格数（默认用全局 Gap）。
--  placement.tunnels = { length = {min,max}, frameEvery = n }：从房间两侧各挖一条
--  3 格高的水平主巷道，每隔 n 格打一圈木支架（顶梁 + 地板），中段再向下开竖井。
--  placement.shaft = { length = {min,max}, supportEvery = n, entrance = bool }：
--  地下的竖直矿道，从蓝图底行的空位向下直挖，每隔 n 行打一圈两格高的支架，
--  井底留小屋和箱子；entrance 为真时再从地表开一条竖井直通巷道顶并搭木井架。
    structures = {
--  地下地牢：岩石里的封闭石室（刷怪笼 + 箱子），从地表开一条带木石井架的竖井
--  直通室内并铺梯子，既保证地牢本体埋在地下，又能在地表看到入口找到它。
        dungeon = {
            variants = {
                { rows = {
                    "#MM###MM#",
                    "#.......#",
                    "M.......M",
                    "#.......#",
                    "#..C....#",
                    "%%%%%%%%%",
                } },
                { rows = {
                    "#MM###MM#",
                    "#.......#",
                    "M...#...M",
                    "#...#...#",
                    "#.C...C.#",
                    "%%%%%%%%%",
                } },
                { rows = {
                    "##MM###",
                    "#.....#",
                    "M.....#",
                    "#..C..#",
                    "%%%%%%%",
                } },
            },
            palette = {
                ["#"] = { "cobbled_deepslate", "cobblestone" },
                M = { "mossy_cobblestone", "cobbled_deepslate" },
                ["%"] = "cobbled_deepslate",
                ["."] = "air",
                ["C"] = "chest",
            },
            anchor = "bottom",
            mirror = false,
            placement = {
                mode = "underground",
-- 埋在地下浅层到中层（12~24 格），不要放到地表
                depth = { 12, 24 },
                spacing = 8,                  -- 与其它地牢至少隔开的空格数
-- 地表入口竖井：x=1 对三套蓝图都落在室内净空列，竖井带梯子可直接上下
                entrance = { x = 1, frame = "mossy_cobblestone", ladder = true,
                    frameSpan = 1 },
                decay = { 0.10, 0.25 },
            },
            loot = "dungeon",
        },
--  废弃矿井：地下巷道口 + 竖直矿道。底行的空位就是井口，井道由 placement.shaft
--  向下笔直挖出，隔几格留一圈两格高的木支架，井底一间小屋带箱子。
        mineshaft = {
            variants = {
                { rows = {
                    "#########",
                    "#.W...W.#",
                    "#.W...W.#",
                    "#.......#",
                    "#M.C....#",
                    "%%%%.%%%%",
                } },
                { rows = {
                    "#######",
                    "#.W.W.#",
                    "#.....#",
                    "#.C..M#",
                    "%%%.%%%",
                } },
                { rows = {
                    "###########",
                    "#.W.....W.#",
                    "#.W.....W.#",
                    "#.........#",
                    "#...C.....#",
                    "#.M....C..#",
                    "%%%%%.%%%%%",
                } },
            },
            palette = {
                ["#"] = { "cobblestone", "cobbled_deepslate" },
                ["%"] = { "cobbled_deepslate", "cobblestone" },
                M = { "mossy_cobblestone", "cobbled_deepslate" },
                W = { "dark_oak_planks", "spruce_planks", "oak_planks" },
                S = { "dark_oak_planks", "spruce_planks", "oak_planks" },
                F = { "oak_planks", "spruce_planks" },
                R = { "mossy_cobblestone", "cobbled_deepslate" },
                ["."] = "air",
                C = "chest",
            },
            anchor = "bottom",
            mirror = true,
            placement = {
                mode = "underground",
                depth = { 24, 42 },
                spacing = 10,
-- 主巷道：从房间两侧各向外挖 18~40 格、3 格高；每隔 frameEvery 格打一圈木支架
-- （顶梁 + 地板），尽头放箱子；巷道中段还会向下开一条竖井。
                tunnels = { length = { 18, 40 }, frameEvery = 5 },
-- 井道长度（格）：计划阶段定值；落点离世界底部太近时自动截短。
-- entrance = true 时从井口列地表往下开一条竖井直通巷道顶，地表留木井架。
                shaft = { length = { 8, 20 }, supportEvery = 4, entrance = true },
                decay = { 0.10, 0.30 },
            },
            loot = "mineshaft",
        },
--  陆地废弃传送门：黑曜石框 + 哭泣的黑曜石点缀 + 零散下界岩堆 + 零散岩浆。
--  O = 黑曜石主体，X = 哭泣的黑曜石点缀（没装下界拓展时回退黑曜石），
--  L = 岩浆，单个嵌在下界岩里，不成池；b = 散落的下界岩，允许悬空碎块。
        ruined_portal = {
            variants = {
                { rows = {
                    "    XOOOX    ",
                    "    O...O    ",
                    "    O....    ",
                    "   bO...O b  ",
                    "  b O...O  b ",
                    " b ..b...b b ",
                    "  b.b...b.b  ",
                    "C.bLb.bLbLb  ",
                } },
                { rows = {
                    "    XOOOOOX    ",
                    "    O.....O    ",
                    "    O.....     ",
                    "   bO.....O b  ",
                    "  b O.....O  b ",
                    " b ..b...b.. b ",
                    "  b.b...b...b  ",
                    "C.bLb..bLbLb   ",
                } },
                { rows = {
                    "   XOOOX   ",
                    "   O...O   ",
                    "   O....   ",
                    "  bO...O b ",
                    "  b .... b ",
                    " b.b...b.b ",
                    "  b.b.b.b  ",
                    "C.bLb.bLbLb",
                } },
            },
            palette = {
                O = "obsidian",
                X = { "crying_obsidian", "obsidian" },
                b = { "netherrack", "blackstone", "cobbled_deepslate" },
                L = "lava",
                ["."] = "air",
                C = "chest",
            },
            anchor = "bottom",
            mirror = true,
            placement = {
                mode = "surface",
                randomChest = true,  -- 箱子从有落地的下界岩列里随机挑位置
-- 破损度接近最初那版：框会缺角、下界岩会散落；岩浆块周围被挖开就会自己流出来。
                decay = { 0.30, 0.55 },
            },
            loot = "ruined_portal",
        },
--  末地传送门：严格按 "-***-" 生成，* 是空气，- 是无眼默认框架。
--  两端只放默认框架，不放置末影之眼。
--  本体埋在地下（12~24 格），由 placement.chamber 自动围出一间小苔石石室，
--  再用 placement.entrance 从地表挖一条带梯子的井口下去，绝不放地表。
        end_portal = {
            variants = {
                { rows = {
                    "-***-",
                } },
            },
            palette = {
                ["-"] = { "end_portal_frame", "obsidian" },
                ["*"] = "air",
            },
            anchor = "bottom",
            mirror = false,
            placement = {
                mode = "underground",
                depth = { 12, 24 },
                spacing = 10,
                chamber = {
                    halfWidth = 3,
                    height = 4,
                    wall = { "mossy_cobblestone", "cobbled_deepslate" },
                    floor = { "cobbled_deepslate", "cobblestone" },
-- 中间 3 格往下保持空心 2 格，最底层 5 格铺岩浆
                    pit = { width = 3, depth = 2, bottomWidth = 5, bottom = "lava" },
                },
                entrance = { x = 3, frame = "mossy_cobblestone", ladder = true,
                    frameSpan = 1, bottomOffset = 0 },
                decay = { 0, 0 },
            },
        },
--  村庄房子：两壁原木 + 木板屋顶/地板；屋内固定一张随机颜色床 + 一个箱子。
--  W = 原木（两侧墙），B = 床（单字符占两格：床尾在本格、床头在右一格），C = 箱子。
        village_house = {
            variants = {
                { rows = {
                    "  RRR  ",
                    " RRRRR ",
                    "RRRRRRR",
                    "W.....W",
                    "W.....W",
                    "W.....W",
                    "W.B.C.W",
                    "WPPPPPW",
                } },
                { rows = {
                    "   RRR   ",
                    "  RRRRR  ",
                    " RRRRRRR ",
                    " W.....W ",
                    " W.....W ",
                    " W.....W ",
                    " W.B.C.W ",
                    " WPPPPPW ",
                } },
                { rows = {
                    "    RRR    ",
                    "   RRRRR   ",
                    "  RRRRRRR  ",
                    " RRRRRRRRR ",
                    " W.......W ",
                    " W.......W ",
                    " W.......W ",
                    " W.B...C.W ",
                    " WPPPPPPPW ",
                } },
            },
            palette = {
                R = { "dark_oak_planks", "spruce_planks" },
                P = { "oak_planks", "birch_planks" },
                W = { "biomes_dark_oak_log", "biomes_oak_log", "biomes_spruce_log" },
                B = "bed",
                ["."] = "air",
                C = "chest",
            },
-- 木料：每栋房子随机抽一种木头，屋顶 / 地板用它的木板、两侧墙用它的原木（整栋统一）。
-- palette 里 R / P / W 三项只在木种对应的方块没注册时兜底。
            woodRoles = { R = "planks", P = "planks", W = "log" },
            anchor = "bottom",
            mirror = true,
            placement = {
                mode = "surface",
                perHouse = true,
                foundation = { "cobblestone", "cobbled_deepslate" },
                foundationMax = 6,       -- 补石上限（格）：太高会把整片地形堆成石柱
                foundationGap = 2,       -- 离地表留几格空档：玩家出生点要能落地
                decay = { 0.02, 0.12 },
-- 野生单屋：每栋屋内按概率刷 1 个村民
                villagers = { perHouse = 1, chance = 0.55 },
            },
            loot = "village_house",
        },
--  村庄：同一结构里并排 2~3 栋房子，形成村落
        village = {
            variants = {
                { rows = {
                    "  RRR       RRR  ",
                    " RRRRR     RRRRR ",
                    "RRRRRRR   RRRRRRR",
                    "W.....W   W.....W",
                    "W.....W   W.....W",
                    "W.....W   W.....W",
                    "W.B.C.W   W.B.C.W",
                    "WPPPPPW   WPPPPPW",
                } },
                { rows = {
                    "  RRR       RRR       RRR  ",
                    " RRRRR     RRRRR     RRRRR ",
                    "RRRRRRR   RRRRRRR   RRRRRRR",
                    "W.....W   W.....W   W.....W",
                    "W.....W   W.....W   W.....W",
                    "W.....W   W.....W   W.....W",
                    "W.B.C.W   W.B.C.W   W.B.C.W",
                    "WPPPPPW   WPPPPPW   WPPPPPW",
                } },
            },
            palette = {
                R = { "dark_oak_planks", "spruce_planks" },
                P = { "oak_planks", "birch_planks" },
                W = { "biomes_dark_oak_log", "biomes_oak_log", "biomes_spruce_log" },
                B = "bed",
                ["."] = "air",
                C = "chest",
            },
-- 木料：每栋房子随机抽一种木头，屋顶 / 地板用它的木板、两侧墙用它的原木（整栋统一）。
-- palette 里 R / P / W 三项只在木种对应的方块没注册时兜底。
            woodRoles = { R = "planks", P = "planks", W = "log" },
            anchor = "bottom",
            mirror = true,
            placement = {
                mode = "surface",
                anchorSurface = "center",  -- 宽蓝图；实际每栋房子再各自贴地
                perHouse = true,
                foundation = { "cobblestone", "cobbled_deepslate" },
                foundationMax = 6,       -- 补石上限（格）：太高会把整片地形堆成石柱
                foundationGap = 2,       -- 离地表留几格空档：玩家出生点要能落地
                decay = { 0.02, 0.10 },
-- 村庄：每栋房屋刷 1 个村民
                villagers = { perHouse = 1 },
            },
            loot = "village_house",
        },
    },

--  群系规则：每个群系分段独立掷 min..max；min = 0 表示 0..max 随机。
--  chance = 这个群系段是否参与本规则（0~1，留空 = 每段都参与）；
--  参与后再掷 min..max。分散结构靠 chance 控制稀有度，数量仍按段独立。
--  biomes 写 "*" = 不限群系；写群系 id 则只在这些群系生效（可多条叠加）。
    rules = {
        --  地牢参与时每段掷 2~3 座；间距 8 格下全图能铺 8~9 座，
        --  被跳过也会由中心向外找空位补满。
        { structure = "dungeon",       biomes = { "*" }, min = 2, max = 3, chance = 1.00, salt = 9401 },
--  废弃矿井比地牢浅，和地牢共用地下占位表，靠 spacing 互相错开
        { structure = "mineshaft",     biomes = { "*" }, min = 1, max = 2, chance = 0.60, salt = 9406 },
        { structure = "ruined_portal", biomes = { "*" }, min = 1, max = 1, chance = 0.40, salt = 9402 },
--  主世界固定生成一座末地传送门（简化 "-***-" 形态），全图合计上限 1 座
        { structure = "end_portal",    biomes = { "*" }, min = 1, max = 1, chance = 1.00, salt = 9407, maxTotal = 1 },
        { structure = "village_house", biomes = { "oak" }, min = 1, max = 1, chance = 0.85, salt = 9403 },
        { structure = "village_house", biomes = { "birch", "acacia", "dark_oak", "cherry", "jungle", "spruce" }, min = 0, max = 1, chance = 0.35, salt = 9404 },
        --  村落：一条结构里并排 2~3 栋房子，按群系段独立掷一次
        { structure = "village",       biomes = { "oak", "birch", "acacia", "dark_oak", "cherry", "jungle", "spruce" }, min = 0, max = 1, chance = 0.40, salt = 9405 },
    },

--  战利品表（参照《我的世界》原版箱子，缺失物品用现有物品映射）
--  rolls = 占几个箱子格；entries = { item, weight, min, max }
--  guaranteed = 保底件（先占格，数量仍随机），目前村庄箱子固定有绿宝石
    loot = {
        dungeon = {  -- chests/simple_dungeon
            rolls = { 3, 8 },
            entries = {
                { item = "golden_apple", weight = 15, min = 1, max = 1 },
                { item = "iron_ingot",   weight = 10, min = 1, max = 4 },
                { item = "gold_ingot",   weight = 5,  min = 1, max = 4 },
                { item = "bread",        weight = 20, min = 1, max = 3 },
                { item = "wheat",        weight = 20, min = 1, max = 4 },
                { item = "bucket",       weight = 10, min = 1, max = 1 },
                { item = "redstone",     weight = 15, min = 1, max = 4 },
                { item = "coal",         weight = 15, min = 1, max = 4 },
                { item = "bone",         weight = 10, min = 1, max = 8 },
                { item = "gunpowder",    weight = 10, min = 1, max = 8 },
                { item = "rotten_flesh", weight = 10, min = 1, max = 8 },
                { item = "string",       weight = 10, min = 1, max = 8 },
            },
        },
        mineshaft = {  -- chests/abandoned_mineshaft
            rolls = { 3, 8 },
            entries = {
                { item = "oak_planks",   weight = 20, min = 1, max = 12 },
                { item = "stick",        weight = 15, min = 1, max = 6 },
                { item = "coal",         weight = 20, min = 1, max = 8 },
                { item = "bread",        weight = 10, min = 1, max = 3 },
                { item = "apple",        weight = 8,  min = 1, max = 4 },
                { item = "iron_ingot",   weight = 8,  min = 1, max = 4 },
                { item = "gold_ingot",   weight = 4,  min = 1, max = 2 },
                { item = "redstone",     weight = 10, min = 1, max = 6 },
                { item = "lapis_lazuli", weight = 4,  min = 1, max = 6 },
                { item = "gunpowder",    weight = 6,  min = 1, max = 4 },
                { item = "string",       weight = 6,  min = 1, max = 4 },
                { item = "bone",         weight = 6,  min = 1, max = 6 },
                { item = "bucket",       weight = 3,  min = 1, max = 1 },
                { item = "golden_apple", weight = 1,  min = 1, max = 1 },
                { item = "diamond",      weight = 1,  min = 1, max = 1 },
            },
        },
        village_house = {  -- chests/village/village_*_house
            rolls = { 3, 8 },
            guaranteed = {
                { item = "emerald", min = 1, max = 4 },
            },
            entries = {
                { item = "bread",              weight = 20, min = 1, max = 3 },
                { item = "apple",              weight = 20, min = 1, max = 5 },
                { item = "potato",             weight = 10, min = 1, max = 7 },
                { item = "wheat",              weight = 15, min = 1, max = 4 },
                { item = "carrot",             weight = 10, min = 1, max = 5 },
                { item = "emerald",            weight = 5,  min = 1, max = 4 },
                { item = "iron_ingot",         weight = 5,  min = 1, max = 3 },
                { item = "gold_ingot",         weight = 3,  min = 1, max = 3 },
                { item = "coal",               weight = 10, min = 1, max = 4 },
                { item = "stick",              weight = 10, min = 1, max = 4 },
                { item = "oak_planks",         weight = 10, min = 1, max = 8 },
                { item = "bucket",             weight = 5,  min = 1, max = 1 },
                { item = "biomes_oak_sapling", weight = 8,  min = 1, max = 2 },
                { item = "diamond",            weight = 2,  min = 1, max = 1 },
                { item = "golden_apple",       weight = 2,  min = 1, max = 1 },
-- 酿造材料：村庄箱子按原版口径会刷出全部酿造材料（含水瓶基底与档位材料），
-- 权重与"建造台/熔炉/炼药"路线同量级 —— 6~8 格一箱里大约稳定出 1~2 件。
                { item = "glass_bottle",           weight = 12, min = 1, max = 4 },
                { item = "water_bottle",           weight = 10, min = 1, max = 3 },
                { item = "nether_wart",            weight = 12, min = 1, max = 3 },
                { item = "sugar",                  weight = 10, min = 1, max = 3 },
                { item = "glowstone_dust",         weight = 8,  min = 1, max = 2 },
                { item = "redstone",               weight = 8,  min = 1, max = 3 },
                { item = "fermented_spider_eye",   weight = 6,  min = 1, max = 2 },
                { item = "ghast_tear",             weight = 3,  min = 1, max = 1 },
                { item = "blaze_powder",           weight = 6,  min = 1, max = 2 },
                { item = "spider_eye",             weight = 8,  min = 1, max = 3 },
                { item = "pufferfish",             weight = 5,  min = 1, max = 2 },
                { item = "magma_cream",            weight = 6,  min = 1, max = 2 },
                { item = "rabbit_foot",            weight = 3,  min = 1, max = 1 },
                { item = "phantom_membrane",       weight = 3,  min = 1, max = 1 },
                { item = "turtle_shell",           weight = 3,  min = 1, max = 1 },
                { item = "glistering_melon_slice", weight = 4,  min = 1, max = 2 },
                { item = "golden_carrot",          weight = 4,  min = 1, max = 2 },
                { item = "melon_slice",            weight = 12, min = 1, max = 4 },
-- 食物：补齐熟食与汤类，箱子内容不再只靠面包 / 苹果。
                { item = "beetroot",               weight = 8,  min = 1, max = 4 },
                { item = "beetroot_soup",          weight = 4,  min = 1, max = 1 },
                { item = "cooked_cod",             weight = 6,  min = 1, max = 3 },
                { item = "cooked_salmon",          weight = 5,  min = 1, max = 3 },
                { item = "cooked_chicken",         weight = 5,  min = 1, max = 3 },
                { item = "cooked_beef",            weight = 4,  min = 1, max = 2 },
                { item = "cookie",                 weight = 8,  min = 1, max = 6 },
                { item = "pumpkin_pie",            weight = 4,  min = 1, max = 2 },
                { item = "honey_bottle",           weight = 4,  min = 1, max = 1 },
                { item = "sweet_berries",          weight = 8,  min = 1, max = 4 },
            },
        },
        ruined_portal = {  -- chests/ruined_portal
            rolls = { 3, 8 },
            entries = {
                { item = "golden_apple",           weight = 15, min = 1, max = 1 },
                { item = "golden_carrot",          weight = 10, min = 1, max = 3 },
                { item = "enchanted_golden_apple", weight = 2,  min = 1, max = 1 },
                { item = "flint_and_steel",        weight = 10, min = 1, max = 1 },
                { item = "fire_charge",            weight = 5,  min = 1, max = 3 },
                { item = "obsidian",               weight = 10, min = 1, max = 3 },
                { item = "iron_ingot",             weight = 10, min = 1, max = 3 },
                { item = "gold_ingot",             weight = 8,  min = 1, max = 3 },
                { item = "gold_nugget",            weight = 10, min = 1, max = 9 },
                { item = "iron_nugget",            weight = 10, min = 1, max = 9 },
                { item = "diamond",                weight = 3,  min = 1, max = 3 },
                { item = "emerald",                weight = 3,  min = 1, max = 2 },
                { item = "gunpowder",              weight = 5,  min = 1, max = 4 },
                { item = "netherite_scrap",        weight = 1,  min = 1, max = 1 },
                { item = "netherite_ingot",        weight = 1,  min = 1, max = 1 },
                { item = "cobblestone",            weight = 10, min = 2, max = 6 },
                { item = "string",                 weight = 5,  min = 1, max = 3 },
            },
        },
    },
}
return MCFBiomes.NaturalConfig