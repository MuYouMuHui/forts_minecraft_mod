-- _MCF_items / config.lua —— 物品系统配置
MCFItems = MCFItems or {}
MCFItems.Config = {
    Enabled = true,
-- 25 Hz physics; all values are world units / seconds
    Gravity = 981.0,
    MaxFallSpeed = 350.0,
-- 生成时向上的初速度（世界单位/秒）；实际方向按世界纵轴换算
    SpawnPopSpeed = 100.0,
    Bounce = 0.28,
    Drag = 0.3,
-- world units (1 cell = 128 units by default; falls back to grid info)
    ItemSize = 53.0,
    ItemZ = -165,
-- 每显示帧最多新建多少个掉落物控件（批量生成时给引擎留余量，避免整批被拒）
    MaxViewCreatesPerFrame = 8,
-- 每显示帧补建预算（RepairViews 用）
    ViewRepairBudget = 8,
-- 同一颗掉落物连续补建多少次后转入低频重试（每 500 帧一次，不再永久放弃）
    ViewRepairMaxTries = 120,
-- pick up radius in cells（玩家模块会显式传半径；这里只是兜底）
    PickupRadius = 2,
-- 拾取时间限制（需求：重新加回 1 秒拾取间隔，并彻底堵住重复拾取）：
-- ① PickupDelaySeconds —— 新掉落物至少存在这么久才允许被捡起（秒）。
--    对所有玩家一视同仁；单颗掉落自带的 pickupDelay 只会更长，不会更短。
--    这段窗口同时充当"跨端同步窗口"：掉落刚生成的那一秒里谁都不能捡，
--    各端先把同一个 key 的掉落记录收敛成一份，再谈抢。
-- ② PickupIntervalFrames —— 同一名玩家两次拾取之间的最小间隔（物理帧）。
--    25 帧 = 1 秒（本文件头注：25 Hz 物理）。本地按住不放也只按这个节拍发请求，
--    权威端（共同事件）还会再校验一次，改客户端也绕不过去。
-- ③ SelfPickupDelaySeconds —— 丢出者本人重捡自己刚丢的东西的额外延迟，
--    防止按 Q 松手就被自己吸回背包。
    PickupDelaySeconds = 1,
    PickupIntervalFrames = 25,
    SelfPickupDelaySeconds = 1,
    LifetimeSeconds = 0,
    MaxDrops = 0,
-- 掉落物合堆（掉落物合并最近的同类掉落物，对齐原版行为）：
-- 合堆判定只用共同数据（位置 / 数量 / item / age / pickupDelay / settled），
-- 各端在同一物理帧算出同一结果 —— 确定性模拟，不需要任何同步事件。
    MergeEnabled = true,
-- 合堆半径（格，1 格 = 128 世界单位）；<= 0 关闭合堆
    MergeRadius = 0.5,
-- 每隔多少物理帧扫一次合堆（25Hz 物理，10 帧 = 0.4 秒）
    MergeIntervalFrames = 10,
-- 掉落物至少存在这么久才参与合堆；同时也要等它自己的 pickupDelay 过完
-- （死亡掉落 pickupDelay=3、Q 键丢弃也带延迟，飞行途中的东西不会被吸走）
    MergeDelaySeconds = 0.5,
-- 只合堆已经落定（settled）的掉落物：飞行中不会半路吸进别的堆
    MergeSettledOnly = true,
    SqueezeLiftCells = 64,
-- log every spawn/pickup only when true (spammy in normal play)
    Debug = false,
-- 物品定义表
    DefaultMaxStack = 64,
    Items = {
        dirt = {
            label = "泥土", maxStack = 64, category = "soil",
            description = "常见的土壤方块，可种树苗。",
        },
        stone = {
            label = "石头", maxStack = 64, category = "rock",
-- 石头不再是任何方块的掉落物（挖石头掉圆石），方块系统不会把
-- 它的贴图同步过来，所以这里显式指定世界掉落物贴图。
            sprite = "MCF_BLOCK_STONE",
            description = "地下最常见的岩石，圆石烧炼可得。",
        },
        deepslate_top = {
            label = "深板岩顶面", maxStack = 64, category = "rock",
            sprite = "MCF_BLOCK_DEEPSLATE_TOP",
            description = "深板岩层的顶面，往下就是深层岩石。",
        },
        deepslate = {
            label = "深板岩", maxStack = 64, category = "rock",
            sprite = "MCF_BLOCK_DEEPSLATE",
            description = "深处的岩石，比石头更难挖。",
        },
        bedrock = {
            label = "基岩", maxStack = 64, category = "rock",
            description = "世界最底层，几乎挖不动。",
        },
        coal_ore = {
            label = "煤矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，常见于石头层。",
        },
        copper_ore = {
            label = "铜矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，带青绿色斑点。",
        },
        iron_ore = {
            label = "铁矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，米黄色斑点。",
        },
        gold_ore = {
            label = "金矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，金黄色斑点。",
        },
        redstone_ore = {
            label = "红石矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，暗红色斑点。",
        },
        lapis_ore = {
            label = "青金石矿石", maxStack = 64, category = "ore",
            description = "浅层矿石，深蓝色斑点。",
        },
        diamond_ore = {
            label = "钻石矿石", maxStack = 64, category = "ore",
            description = "浅层稀有矿石，青色斑点。",
        },
        emerald_ore = {
            label = "绿宝石矿石", maxStack = 64, category = "ore",
            description = "浅层稀有矿石，翠绿斑点。",
        },
        deepslate_coal_ore = {
            label = "深层煤矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的煤矿。",
        },
        deepslate_copper_ore = {
            label = "深层铜矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的铜矿。",
        },
        deepslate_iron_ore = {
            label = "深层铁矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的铁矿。",
        },
        deepslate_gold_ore = {
            label = "深层金矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的金矿。",
        },
        deepslate_redstone_ore = {
            label = "深层红石矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的红石矿。",
        },
        deepslate_lapis_ore = {
            label = "深层青金石矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的青金石矿。",
        },
        deepslate_diamond_ore = {
            label = "深层钻石矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的钻石矿。",
        },
        deepslate_emerald_ore = {
            label = "深层绿宝石矿石", maxStack = 64, category = "ore",
            description = "生成在深板岩层里的绿宝石矿。",
        },
-- 群系：草方块掉泥土，所以这里主要登记原木 / 树叶 / 树苗
        biomes_oak_log = {
            label = "橡木原木", maxStack = 64, category = "log",
            description = "橡树的树干。",
        },
        biomes_spruce_log = {
            label = "云杉原木", maxStack = 64, category = "log",
            description = "云杉的树干。",
        },
        biomes_birch_log = {
            label = "白桦原木", maxStack = 64, category = "log",
            description = "白桦的树干。",
        },
        biomes_jungle_log = {
            label = "丛林原木", maxStack = 64, category = "log",
            description = "丛林树的树干。",
        },
        biomes_acacia_log = {
            label = "金合欢原木", maxStack = 64, category = "log",
            description = "金合欢树的树干。",
        },
        biomes_dark_oak_log = {
            label = "深色橡木原木", maxStack = 64, category = "log",
            description = "深色橡树的树干。",
        },
        biomes_cherry_log = {
            label = "樱花原木", maxStack = 64, category = "log",
            description = "樱花树的树干。",
        },
-- 树叶：7 个群系各一种，挖掉会掉自己（树叶不参与碰撞）
        biomes_oak_leaves = {
            label = "橡木树叶", maxStack = 64, category = "leaves",
            description = "橡树的树冠。",
        },
        biomes_spruce_leaves = {
            label = "云杉树叶", maxStack = 64, category = "leaves",
            description = "云杉的树冠，呈深蓝绿色。",
        },
        biomes_birch_leaves = {
            label = "白桦树叶", maxStack = 64, category = "leaves",
            description = "白桦的树冠，颜色比橡木浅。",
        },
        biomes_jungle_leaves = {
            label = "丛林树叶", maxStack = 64, category = "leaves",
            description = "丛林木的树冠，最浓密的一层。",
        },
        biomes_acacia_leaves = {
            label = "金合欢树叶", maxStack = 64, category = "leaves",
            description = "金合欢的平顶树冠。",
        },
        biomes_dark_oak_leaves = {
            label = "深色橡木树叶", maxStack = 64, category = "leaves",
            description = "深色橡木的树冠，厚而低垂。",
        },
        biomes_cherry_leaves = {
            label = "樱花树叶", maxStack = 64, category = "leaves",
            description = "樱花树的粉色树冠。",
        },
-- 树苗：7 个群系各一种。玩家种下后等 growMin~growMax 秒长成对应群系的树。
        biomes_oak_sapling = {
            label = "橡树树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成橡树。",
        },
        biomes_spruce_sapling = {
            label = "云杉树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成云杉。",
        },
        biomes_birch_sapling = {
            label = "白桦树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成白桦。",
        },
        biomes_jungle_sapling = {
            label = "丛林树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成丛林木。",
        },
        biomes_acacia_sapling = {
            label = "金合欢树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成金合欢。",
        },
        biomes_dark_oak_sapling = {
            label = "深色橡树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成深色橡木。",
        },
        biomes_cherry_sapling = {
            label = "樱花树苗", maxStack = 64, category = "sapling",
            description = "种在泥土/草上长成樱花树。",
        },
-- 原石 / 木板 / 矿物压缩块
-- 都是方块物品：sprite 不在这里写（方块系统会同步方块贴图），
-- 物品栏图标用自动拼的 MCF_ICON_<名字大写>。
        cobblestone = {
            label = "圆石", maxStack = 64, category = "rock",
            description = "石头掉落的原石，可烧回石头。",
        },
        cobbled_deepslate = {
            label = "深板岩圆石", maxStack = 64, category = "rock",
            description = "深板岩掉落的原石，可烧回深板岩。",
        },
-- 苔石：地牢墙体的圆石苔藓变种
        mossy_cobblestone = {
            label = "苔石", maxStack = 64, category = "rock",
            description = "长满青苔的圆石，地牢里常见。",
        },
-- 水碰岩浆源凝结出来的黑曜石（方块 id 62）
        obsidian = {
            label = "黑曜石", maxStack = 64, category = "rock",
            description = "水遇岩浆源凝结，需钻石镐开采。",
        },
        oak_planks = {
            label = "橡木木板", maxStack = 64, category = "planks",
            description = "把橡木原木分解成 4 块木板。",
        },
        spruce_planks = {
            label = "云杉木板", maxStack = 64, category = "planks",
            description = "把云杉原木分解成 4 块木板。",
        },
        birch_planks = {
            label = "白桦木板", maxStack = 64, category = "planks",
            description = "把白桦原木分解成 4 块木板。",
        },
        jungle_planks = {
            label = "丛林木板", maxStack = 64, category = "planks",
            description = "把丛林原木分解成 4 块木板。",
        },
        acacia_planks = {
            label = "金合欢木板", maxStack = 64, category = "planks",
            description = "把金合欢原木分解成 4 块木板。",
        },
        dark_oak_planks = {
            label = "深色橡木木板", maxStack = 64, category = "planks",
            description = "把深色橡木原木分解成 4 块木板。",
        },
        cherry_planks = {
            label = "樱花木板", maxStack = 64, category = "planks",
            description = "把樱花原木分解成 4 块木板。",
        },
        iron_block = {
            label = "铁块", maxStack = 64, category = "metal",
            description = "9 个铁锭压成一块，也能拆回 9 个铁锭。",
        },
        pumpkin = {
            label = "南瓜", maxStack = 64, category = "block",
            sprite = "MCF_ICON_PUMPKIN", blockIcon = "MCF_ICON_PUMPKIN",
            description = "草地上自然生长的方块。按 空-南瓜-空 / 铁块-铁块-铁块 / 空-铁块-空 摆成十字可召唤铁傀儡。",
        },
        jack_o_lantern = {
            label = "南瓜灯", maxStack = 64, category = "block",
            sprite = "MCF_ICON_JACK_O_LANTERN", blockIcon = "MCF_ICON_JACK_O_LANTERN",
            description = "南瓜与火把合成的发光方块，亮度与荧石相同（15 级），用斧采集。",
        },
        leather = {
            label = "皮革", maxStack = 64, category = "item",
            sprite = "MCF_ICON_LEATHER", blockIcon = "MCF_ICON_LEATHER",
            description = "耐用的皮革材料，可通过下界猪灵以物易物获得。",
        },
        nether_brick = {
            label = "下界砖", maxStack = 64, category = "item",
            sprite = "MCF_ICON_NETHER_BRICK", blockIcon = "MCF_ICON_NETHER_BRICK",
            description = "单块下界砖，由下界岩烧炼而成；四块摆成 2×2 可合成下界砖块。",
        },
        melon = {
            label = "西瓜", maxStack = 64, category = "block",
            sprite = "MCF_ICON_MELON", blockIcon = "MCF_ICON_MELON",
            description = "草地上自然生长与蔓延的绿色方块，普通挖掘掉落 3~7 个西瓜片，精准采集掉方块本身。",
        },
-- 16 色混凝土：颜色纯正的硬质建材，用镐采集
        white_concrete = {
            label = "白色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_WHITE_CONCRETE", blockIcon = "MCF_ICON_WHITE_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        orange_concrete = {
            label = "橙色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_ORANGE_CONCRETE", blockIcon = "MCF_ICON_ORANGE_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        magenta_concrete = {
            label = "品红色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_MAGENTA_CONCRETE", blockIcon = "MCF_ICON_MAGENTA_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        light_blue_concrete = {
            label = "淡蓝色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_LIGHT_BLUE_CONCRETE", blockIcon = "MCF_ICON_LIGHT_BLUE_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        yellow_concrete = {
            label = "黄色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_YELLOW_CONCRETE", blockIcon = "MCF_ICON_YELLOW_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        lime_concrete = {
            label = "黄绿色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_LIME_CONCRETE", blockIcon = "MCF_ICON_LIME_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        pink_concrete = {
            label = "粉红色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_PINK_CONCRETE", blockIcon = "MCF_ICON_PINK_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        gray_concrete = {
            label = "灰色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_GRAY_CONCRETE", blockIcon = "MCF_ICON_GRAY_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        light_gray_concrete = {
            label = "淡灰色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_LIGHT_GRAY_CONCRETE", blockIcon = "MCF_ICON_LIGHT_GRAY_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        cyan_concrete = {
            label = "青色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_CYAN_CONCRETE", blockIcon = "MCF_ICON_CYAN_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        purple_concrete = {
            label = "紫色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_PURPLE_CONCRETE", blockIcon = "MCF_ICON_PURPLE_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        blue_concrete = {
            label = "蓝色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_BLUE_CONCRETE", blockIcon = "MCF_ICON_BLUE_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        brown_concrete = {
            label = "棕色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_BROWN_CONCRETE", blockIcon = "MCF_ICON_BROWN_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        green_concrete = {
            label = "绿色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_GREEN_CONCRETE", blockIcon = "MCF_ICON_GREEN_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        red_concrete = {
            label = "红色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_RED_CONCRETE", blockIcon = "MCF_ICON_RED_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        black_concrete = {
            label = "黑色混凝土", maxStack = 64, category = "block",
            sprite = "MCF_ICON_BLACK_CONCRETE", blockIcon = "MCF_ICON_BLACK_CONCRETE",
            description = "颜色纯正的硬质建材方块，用镐采集。",
        },
        gold_block = {
            label = "金块", maxStack = 64, category = "metal",
            description = "9 个金锭压成一块，也能拆回 9 个金锭。",
        },
        copper_block = {
            label = "铜块", maxStack = 64, category = "metal",
            description = "9 个铜锭压成一块，也能拆回 9 个铜锭。",
        },
        coal_block = {
            label = "煤炭块", maxStack = 64, category = "metal",
            description = "9 个煤炭压成一块，也能拆回 9 个煤炭。",
        },
        diamond_block = {
            label = "钻石块", maxStack = 64, category = "metal",
            description = "9 颗钻石压成一块，也能拆回 9 颗钻石。",
        },
        emerald_block = {
            label = "绿宝石块", maxStack = 64, category = "metal",
            description = "9 颗绿宝石压成一块，也能拆回 9 颗绿宝石。",
        },
        lapis_block = {
            label = "青金石块", maxStack = 64, category = "metal",
            description = "9 个青金石压成一块，也能拆回 9 个青金石。",
        },
        redstone_block = {
            label = "红石块", maxStack = 64, category = "metal",
            description = "9 个红石压成一块，也能拆回 9 个红石。",
        },
        crafting_table = {
            label = "工作台", maxStack = 64, category = "functional",
            description = "3x3 合成台，4 块木板合成。",
        },
        furnace = {
            label = "熔炉", maxStack = 64, category = "functional",
            description = "矿石加燃料烧成锭。",
        },
        chest = {
            label = "箱子", maxStack = 64, category = "functional",
            description = "27 格储物箱，单格使用，不与邻箱合并。",
        },
-- 末影箱：外观是石头质的箱子，储物空间**每人一份**，与放在哪一格无关。
-- 打开的是自己的个人仓库（_MCF_world 侧 station 的 EnderState）。
-- 图标由 blockIcon 的默认值 MCF_ICON_ENDER_CHEST 提供（等距方块图）。
        ender_chest = {
            label = "末影箱", maxStack = 64, category = "functional",
            description = "27 格个人仓库，随身携带：换一座末影箱打开的还是同一份内容。",
        },
-- 附魔三设备（附魔台 / 铁砧 / 书架）：方块本体由 _MCF_enchant 注册，
-- 这里补物品表条目。★ 必须写在配置表里 —— 方块掉落同步（mcf_api_GetBlockDrops）
-- 给的 label 是方块名（英文 id），且每 100 帧重跑一次；配置表优先级最高，才压得住。
        enchanting_table = {
            label = "附魔台", maxStack = 64, category = "functional",
            description = "右键放入装备与青金石，消耗经验等级随机附魔。"
                .. "周围 2 格内的书架越多，可选的词条等级越高（上限 15 个）。",
        },
        anvil = {
            label = "铁砧", maxStack = 64, category = "functional",
            description = "左格放装备、右格放附魔书或同类装备：附魔书添加词条，"
                .. "同类装备合并词条并修复耐久。每次消耗经验等级。",
        },
        bookshelf = {
            label = "书架", maxStack = 64, category = "functional",
            description = "摆在附魔台周围可提升附魔等级，半径 2 格内最多计入 15 个。",
        },
-- 烈焰棒 / 击退棒（同一件物品，两个名字）：烈焰棒外观的近战武器，命中把目标推开 3 格
-- （上限见 config/vitals.lua）。knockbackCells 是"水平推开多少格"，实际速度在
-- vitals 的 knockbackStick 里换算；接收端还有一条 maxCells 硬上限，写多大都推不过 3 格。
-- ★ 这里的 label / description 写的是**非起床战争**那一份（生存对抗 / 饥饿游戏 /
--   还没投票）。起床战争下它叫"击退棒"，由运行期按 data.mcfMode 现算 ——
--   真源是 modules/items/script/01_definitions.lua 的 MODE_NAMES，
--   不要在这里写死成"击退棒"，那样别的模式也会跟着改名。
        knockback_stick = {
            label = "烈焰棒", maxStack = 1, category = "weapon",
            sprite = "MCF_ICON_KNOCKBACK_STICK",
            weapon = "knockback", damage = 1, reach = 3.4, knockbackCells = 3,
-- 原版没有对照物：耐久取木剑数值（自定义决策，注释留档）
            durability = 59,
            description = "烈焰人的掉落物，握在手里也能当钝器用；起床战争里它被改造成击退棒。",
        },
-- 烈焰粉（需求）：烈焰棒磨成的粉，火焰弹的原料之一。原版口径：1 根烈焰棒 = 2 份。
-- 配方在 _MCF_world/modules/functions/scripts/recipes.lua 的 craft_blaze_powder。
        blaze_powder = {
            label = "烈焰粉", maxStack = 64, category = "item",
            sprite = "MCF_ICON_BLAZE_POWDER",
            description = "烈焰棒磨成的粉末，火焰弹的原料之一。",
        },
-- 火药（需求）：本模组没有苦力怕，改用"3 个煤炭炼 1 份火药"的自定无序配方
-- （见 recipes.lua 的 craft_gunpowder）；主要用途是火焰弹。
        gunpowder = {
            label = "火药", maxStack = 64, category = "item",
            sprite = "MCF_ICON_GUNPOWDER",
            description = "爆炸物的原料，和烈焰粉、煤炭一起能做出火焰弹。",
        },
-- 兑换箱（chest_iron/gold/diamond/emerald）已移到 BedwarsItems（见文件尾部）：
-- **起床战争限定物品**，仅床战局挂进注册表（其他模式不进物品列表）。
-- 矿石掉落物 / 纯物品
        coal = {
            label = "煤炭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_COAL",
            description = "煤矿石掉落的燃料。",
        },
        raw_iron = {
            label = "粗铁", maxStack = 64, category = "item",
            sprite = "MCF_ICON_RAW_IRON",
            description = "铁矿石的原产物。放进熔炉烧成铁锭。",
        },
        raw_copper = {
            label = "粗铜", maxStack = 64, category = "item",
            sprite = "MCF_ICON_RAW_COPPER",
            description = "铜矿石的原产物。放进熔炉烧成铜锭。",
        },
        raw_gold = {
            label = "粗金", maxStack = 64, category = "item",
            sprite = "MCF_ICON_RAW_GOLD",
            description = "金矿石的原产物。放进熔炉烧成金锭。",
        },
-- 桶：对着水 / 岩浆右键收集，装满的桶右键倾倒（交互在 _MCF 的 blocks/bucket.lua）
        bucket = {
            label = "桶", maxStack = 16, category = "item",
            sprite = "MCF_ICON_BUCKET",
            description = "铁锭合成，右键收集水或岩浆。",
        },
        water_bucket = {
            label = "水桶", maxStack = 1, category = "item",
            sprite = "MCF_ICON_WATER_BUCKET",
            description = "装满水的桶，右键倒出。",
        },
        lava_bucket = {
            label = "熔岩桶", maxStack = 1, category = "item",
            sprite = "MCF_ICON_LAVA_BUCKET",
            description = "装满岩浆的桶，可作燃料，烧完返空桶。",
        },
        -- 奶桶：手持空桶右键牛获得；右键饮用，清除自身全部 BUFF。
        milk_bucket = {
            label = "奶桶", maxStack = 1, category = "item",
            sprite = "MCF_ICON_MILK_BUCKET",
            description = "对牛使用空桶获得。饮用后清除自身全部增益与减益。",
        },
        -- 鸡蛋：鸡定时下蛋，作为独立掉落物存在。
        egg = {
            label = "鸡蛋", maxStack = 16, category = "item",
            sprite = "MCF_ICON_EGG",
            description = "鸡下蛋时掉落；暂不用于合成。",
        },
        charcoal = {
            label = "木炭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_CHARCOAL",
            description = "把原木放进熔炉烧出来的燃料。",
        },
        iron_ingot = {
            label = "铁锭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_IRON_INGOT",
            description = "铁矿石的产物。9 个可以压成铁块。",
        },
        gold_ingot = {
            label = "金锭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_GOLD_INGOT",
            description = "金矿石的产物。9 个可以压成金块。",
        },
        copper_ingot = {
            label = "铜锭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_COPPER_INGOT",
            description = "铜矿石的产物。9 个可以压成铜块。",
        },
        diamond = {
            label = "钻石", maxStack = 64, category = "item",
            sprite = "MCF_ICON_DIAMOND",
            description = "钻石矿石掉落的稀有宝石。9 颗可以压成钻石块。",
        },
        emerald = {
            label = "绿宝石", maxStack = 64, category = "item",
            sprite = "MCF_ICON_EMERALD",
            description = "绿宝石矿石掉落的稀有宝石。9 颗可以压成绿宝石块。",
        },
        lapis_lazuli = {
            label = "青金石", maxStack = 64, category = "item",
            sprite = "MCF_ICON_LAPIS_LAZULI",
            description = "青金石矿石掉落的蓝色宝石。9 个可以压成青金石块。",
        },
        redstone = {
            label = "红石", maxStack = 64, category = "item",
            sprite = "MCF_ICON_REDSTONE",
            description = "红石矿石掉落的红色粉末。9 个可以压成红石块。",
        },
        netherite_scrap = {
            label = "下界合金碎片", maxStack = 64, category = "item",
            sprite = "MCF_ICON_NETHERITE_SCRAP",
            description = "远古残骸烧成，4 碎片 + 4 金锭合成下界合金锭。",
        },
        totem_of_undying = {
            label = "不死图腾", maxStack = 1, category = "item",
            sprite = "MCF_ICON_TOTEM_OF_UNDYING",
            description = "放在背包里即可生效：受到致命伤害时自动消耗 1 个，"
                .. "把生命救回到 1 点，并给予短时间伤害吸收、生命恢复、抗性与抗火，"
                .. "同时清空身上的其它状态。",
        },
-- 木棍 / 下界合金锭
        stick = {
            label = "木棍", maxStack = 64, category = "item",
            sprite = "MCF_ICON_STICK",
            description = "工具手柄，2 木板合成 4 根。",
        },
-- 火把：可放置的非实心照明方块物品
        torch = {
            label = "火把", maxStack = 64, category = "item",
            sprite = "MCF_ICON_TORCH",
            description = "放置后照亮周围黑暗，不阻挡移动，空手即可挖下。",
        },
-- 梯子：可穿透的攀爬方块物品
        ladder = {
            label = "梯子", maxStack = 64, category = "item",
            sprite = "MCF_ICON_LADDER",
            description = "可以穿过去、也能沿着它爬：按住跳跃键上爬，按住蹲键下滑，松开就停在原处。",
        },
-- 普通书（原版材料）：附魔书与书架的基础
        book = {
            label = "书", maxStack = 64, category = "item",
            sprite = "MCF_ICON_BOOK",
            description = "原版普通的书，附魔书与书架的基础材料。",
        },
        netherite_ingot = {
            label = "下界合金锭", maxStack = 64, category = "item",
            sprite = "MCF_ICON_NETHERITE_INGOT",
            description = "4 碎片 + 4 金锭合成的最高级材料。",
        },
-- 下界合金块 / 远古残骸 / 铁粒 / 金粒
        netherite_block = {
            label = "下界合金块", maxStack = 64, category = "metal",
            description = "9 个下界合金锭压成一块，可拆回。",
        },
        ancient_debris = {
            label = "远古残骸", maxStack = 64, category = "item",
            sprite = "MCF_ORE_ANCIENT_DEBRIS",
            description = "深板岩层稀有残骸，烧成下界合金碎片。",
        },
        iron_nugget = {
            label = "铁粒", maxStack = 64, category = "item",
            sprite = "MCF_ICON_IRON_NUGGET",
            description = "1 铁锭拆 9 粒，锁链甲材料。",
        },
        gold_nugget = {
            label = "金粒", maxStack = 64, category = "item",
            sprite = "MCF_ICON_GOLD_NUGGET",
            description = "1 金锭拆 9 粒，金胡萝卜材料。",
        },
    },
}
-- 工具 / 护具批量登记
do
    local Items = MCFItems.Config.Items
-- 床：16 色 × 1 件 = 16 件（一件物品 = 一整张床）
-- 床是**双格**方块：放下去按玩家放置时的朝向自动铺成床头 + 床尾两格，拆掉任意
-- 一半另一半也跟着消失，整张床固定只掉一件物品 —— 所以物品表里只有 <color>_bed，
-- 没有床头 / 床尾的单独物品（那两个只是方块类型名，见 blocks/registry.lua）。
-- 图标用 MCF_ICON_<COLOR>_BED：一张完整的床（Minecraft Wiki 的 Invicon 床位图标，
-- 最近邻放大到 128×128 放在 ui/item/ 下），和 ui/item 里其它物品图标同规格。
-- 不用原来那套 MCF_ICON_<COLOR>_BED_HEAD（半张床的等距方块预览，看起来像个灰盒子）。
    local BED_COLORS = {
        { "white", "白色" }, { "orange", "橙色" }, { "magenta", "品红色" },
        { "light_blue", "淡蓝色" }, { "yellow", "黄色" }, { "lime", "黄绿色" },
        { "pink", "粉红色" }, { "gray", "灰色" }, { "light_gray", "淡灰色" },
        { "cyan", "青色" }, { "purple", "紫色" }, { "blue", "蓝色" },
        { "brown", "棕色" }, { "green", "绿色" }, { "red", "红色" },
        { "black", "黑色" },
    }
    for i = 1, #BED_COLORS do
        local color = BED_COLORS[i][1]
        local zh = BED_COLORS[i][2]
        local icon = "MCF_ICON_" .. string.upper(color) .. "_BED"
        Items[color .. "_bed"] = {
            label = zh .. "的床",
            maxStack = 1,
            category = "functional",
            sprite = icon,
            blockIcon = icon,
            description = string.format("%s的床，占两格；拆一半整张消失。", zh),
        }
    end
-- 材质：前缀 / 中文名 / 等级 / 挖掘速度倍率（和 config.TierSpeed 一致）
-- 耐久度表：数值照 Minecraft 原版 wiki（Java 版），工具 / 剑 / 锄 / 矛按材质同表
-- 同时挂到 MCFItems.Config 上：后面的 do 块（长矛等）跨作用域也要引用
    local DURABILITY_BY_TIER = {
        wooden = 59, stone = 131, copper = 191, iron = 250,
        golden = 32, diamond = 1561, netherite = 2031,
    }
    MCFItems.Config.DurabilityByTier = DURABILITY_BY_TIER
    local TIERS = {
        { "stone", "石", 2 },  -- 石工具与铜工具同采掘等级
        { "wooden",    "木",       1 },
        { "copper",    "铜",       2 },
        { "iron",      "铁",       3 },
        { "golden",    "金",       4 },
        { "diamond",   "钻石",     5 },
        { "netherite", "下界合金", 6 },
    }
    local SHAPES = {
        { "pickaxe", "pickaxe", "镐" },
        { "axe",     "axe",     "斧" },
        { "shovel",  "shovel",  "锹" },
    }
    for i = 1, #TIERS do
        local mat = TIERS[i]
        for k = 1, #SHAPES do
            local shape = SHAPES[k]
            local item = mat[1] .. "_" .. shape[1]
            Items[item] = {
                label = mat[2] .. shape[3],
                maxStack = 1,
                category = "tool",
                tool = shape[2],
                tier = mat[3],
                durability = DURABILITY_BY_TIER[mat[1]],
                description = string.format("等级 %d 的%s。", mat[3], shape[3]),
            }
        end
    end
-- 护具：按原版分槽防御值（头盔/胸甲/护腿/靴子各不同）+ 护甲韧性 + 耐久度
    local ARMOR_MATS = {
-- 前缀 中文名 {头, 胸, 腿, 靴} 韧性/件 遮罩目录 {头耐久, 胸耐久, 腿耐久, 靴耐久}
        { "copper",    "铜",       { 2, 4, 3, 1 },  0, "copper",    { 121, 176, 165, 143 } },
        { "chainmail", "锁链",     { 2, 5, 4, 1 },  0, "chainmail", { 165, 240, 225, 195 } },
        { "iron",      "铁",       { 2, 6, 5, 2 },  0, "iron",      { 165, 240, 225, 195 } },
        { "golden",    "金",       { 2, 5, 3, 1 },  0, "gold",      { 77, 112, 105, 91 } },
        { "diamond",   "钻石",     { 3, 8, 6, 3 },  2, "diamond",   { 363, 528, 495, 429 } },
        { "netherite", "下界合金", { 3, 8, 6, 3 },  3, "netherite", { 407, 592, 555, 481 } },
    }
    local PIECES = {
        { "helmet",     "head",  "头盔", 1 },
        { "chestplate", "chest", "胸甲", 2 },
        { "leggings",   "legs",  "护腿", 3 },
        { "boots",      "feet",  "靴子", 4 },
    }
    for i = 1, #ARMOR_MATS do
        local mat = ARMOR_MATS[i]
        for k = 1, #PIECES do
            local piece = PIECES[k]
            local item = mat[1] .. "_" .. piece[1]
            local defense = mat[3][piece[4]]
            Items[item] = {
                label = mat[2] .. piece[3],
                maxStack = 1,
                category = "armor",
                armor = piece[2],
                defense = defense,
                toughness = mat[4],
                armorMask = mat[5],
                durability = mat[6][piece[4]],
                description = string.format("%s护具（%s）：防御 %d，韧性 %d。",
                    mat[2], piece[3], defense, mat[4]),
            }
        end
    end
-- 武器（剑）
    local WEAPONS = {
        { "wooden",    "木",       4 },
        { "stone",     "石",       5 },
        { "copper",    "铜",       5 },
        { "iron",      "铁",       6 },
        { "golden",    "金",       4 },
        { "diamond",   "钻石",     7 },
        { "netherite", "下界合金", 8 },
    }
    for i = 1, #WEAPONS do
        local w = WEAPONS[i]
        local item = w[1] .. "_sword"
        Items[item] = {
            label = w[2] .. "剑",
            maxStack = 1,
            category = "weapon",
            weapon = "sword",
            damage = w[3],
            durability = DURABILITY_BY_TIER[w[1]],
            description = string.format("近战武器，基础伤害 %d。", w[3]),
        }
    end
-- 三叉戟：近战走剑链路（weapon = "sword"），右键投掷由 scripts/throwables.lua
-- 的 item.use 绑定接管（投出去是一支 length 1.5 的射弹，插在方块上等主人捡）。
-- ★ 这件物品原先**只在 _MCF_enchant 里注册**（scripts/02_register.lua 的
--   RegisterTrident）。没装附魔拓展时物品根本不存在 —— 用户报的
--   "JEI 不显示三叉戟" 就是这个原因：图鉴只画真实存在的物品，注册都没发生
--   自然一格都没有。投掷、贴图、手持件、耐久都已经是核心模组自己的东西，
--   物品定义也应该留在核心模组，拓展只负责往上叠附魔词条（忠诚 / 穿刺 / 引雷）。
-- ★ 物品字段只认**配置表**：有配置条目时，外部模组 spec 里的 weapon / damage /
--   durability / sprite 会被忽略（见 01_definitions 的 "if type(cfg) ~= 'table'"），
--   所以这里的数值必须与 _MCF_enchant/config/enchants.lua 的 Trident 保持一致。
    Items.trident = {
        label = "三叉戟",
        maxStack = 1,
        category = "weapon",
        weapon = "sword",
        damage = 8,
        durability = 250,
        -- 附魔闪光遮罩（与 01_definitions 的 GearGlintSeries 同一套命名）
        glint = "MCF_GLINT_TRIDENT",
        -- 图标：MCF_ICON_TRIDENT -> ui/item/trident.png（db/sprites.lua 登记）
        description = "近战 8 点伤害；右键投掷：命中造成伤害并插在方块上，走近可捡回。",
    }
-- 锄头：7 种材质
-- 数据照 Minecraft 原版 wiki：
-- 伤害 —— 锄头是「1 点」，所有材质都一样（不是靠伤害，靠攻击距离）
-- 本模组额外加了 reach（攻击距离，单位=格）：这是"锄头 = 最远攻击距离"的实现，
-- vitals 里 attackReachCells 的全局值是 3.0，这里给 4.4~5.4，一档比一档远。
-- 字段说明见 modules/items/script/01_definitions.lua 的 reach 分支。
    local HOES = {
-- 物品前缀 中文名 等级 伤害 攻击距离(格)
        { "wooden",    "木",       1,   1,    4.4 },
        { "stone",     "石",       2,   1,    4.5 },
        { "copper",    "铜",       2,   1,    4.6 },
        { "iron",      "铁",       3,   1,    4.8 },
        { "golden",    "金",       4,   1,    4.7 },
        { "diamond",   "钻石",     5,   1,    5.0 },
        { "netherite", "下界合金", 6,   1,    5.4 },
    }
    for i = 1, #HOES do
        local h = HOES[i]
        local item = h[1] .. "_hoe"
        Items[item] = {
            label = h[2] .. "锄头",
            maxStack = 1,
            category = "tool",
            tool = "hoe",
            tier = h[3],
            weapon = "hoe",
            damage = h[4],
            reach = h[5],
            durability = DURABILITY_BY_TIER[h[1]],
            description = string.format("长柄农具：攻击距离 %.1f 格，伤害 %d 点。",
                h[5], h[4]),
        }
    end
-- 弓与箭
    Items["bow"] = {
        label = "弓",
        maxStack = 1,
        category = "weapon",
        weapon = "bow",
        damage = 5,
        durability = 384,
        description = "远程武器，拉满可暴击；背包里没有箭就拉不开弓，每射出一箭消耗 1 支箭。",
    }
    Items["arrow"] = {
        label = "箭",
        maxStack = 64,
        category = "ammo",
        description = "弓与弩的弹药。弓每射一箭消耗 1 支；弩在装填完成时消耗 1 支。",
    }
-- 盾牌
    Items["shield"] = {
        label = "盾牌",
        maxStack = 1,
        category = "weapon",
        weapon = "shield",
        durability = 336,
        description = "举盾挡正面伤害；被斧击中破盾。",
    }
-- 食物
-- 饱食度 / 饱和度全部取自原版数据（wiki「Food」表）。
-- 生食与熟食成对出现：同一种肉熟吃恢复更高（熔炼配方见 _MCF_world 的 COOK 表）。
-- heal 是本模组扩展（原版食物不直接回血），只在汤 / 金类食物上给。
    local FOODS = {
-- 物品名 中文名 饱食度 治疗 饱和度
-- 生食：肉 / 鱼
        { "beef",           "生牛肉",      3,  0,   1.8 },
        { "porkchop",       "生猪排",      3,  0,   1.8 },
        { "chicken",        "生鸡肉",      2,  0,   1.2 },
        { "mutton",         "生羊肉",      2,  0,   1.2 },
        { "rabbit",         "生兔肉",      3,  0,   1.8 },
        { "cod",            "生鳕鱼",      2,  0,   0.4 },
        { "salmon",         "生鲑鱼",      2,  0,   0.4 },
        { "tropical_fish",  "热带鱼",      1,  0,   0.2 },
        { "pufferfish",     "河豚",        1,  0,   0.2 },
-- 熟食：肉 / 鱼（熔炼产物）
        { "cooked_beef",    "牛排",        8,  0,  12.8 },
        { "cooked_porkchop","熟猪排",      8,  0,  12.8 },
        { "cooked_chicken", "熟鸡肉",      6,  0,   7.2 },
        { "cooked_mutton",  "熟羊肉",      6,  0,   9.6 },
        { "cooked_rabbit",  "熟兔肉",      5,  0,   6.0 },
        { "cooked_cod",     "熟鳕鱼",      5,  0,   6.0 },
        { "cooked_salmon",  "熟鲑鱼",      6,  0,   9.6 },
-- 作物 / 果实
        { "apple",          "苹果",        4,  0,   2.4 },
        { "bread",          "面包",        5,  0,   6.0 },
        { "carrot",         "胡萝卜",      3,  0,   3.6 },
        { "potato",         "马铃薯",      1,  0,   0.6 },
        { "baked_potato",   "烤马铃薯",    5,  0,   6.0 },
        { "poisonous_potato","毒马铃薯",   2,  0,   1.2 },
        { "beetroot",       "甜菜根",      1,  0,   1.2 },
        { "sweet_berries",  "甜浆果",      2,  0,   0.4 },
        { "glow_berries",   "发光浆果",    2,  0,   0.4 },
        { "melon_slice",    "西瓜片",      2,  0,   1.2 },
        { "wheat",          "小麦",        2,  0,   1.2 },
-- 烹饪品 / 汤（碗装的不堆叠）
        { "beetroot_soup",  "甜菜汤",      6,  0,   7.2 },
        { "rabbit_stew",    "兔肉煲",     10,  0,  12.0 },
        { "suspicious_stew","迷之炖菜",    6,  0,   7.2 },
        { "mushroom_stew",  "蘑菇煲",      6,  3,   7.2 },
        { "cookie",         "曲奇",        2,  0,   0.4 },
        { "pumpkin_pie",    "南瓜派",      8,  0,   4.8 },
        { "dried_kelp",     "干海带",      1,  0,   0.6 },
-- 杂项
        { "rotten_flesh",   "腐肉",        4,  0,   0.8 },
        { "spider_eye",     "蜘蛛眼",      2,  0,   3.2 },
        { "chorus_fruit",   "紫颂果",      4,  0,   2.4 },
        { "honey_bottle",   "蜂蜜瓶",      6,  2,   1.2 },
        { "golden_carrot",  "金胡萝卜",    6,  4,  14.4 },
-- 金苹果 / 附魔金苹果：原版食物值是 4 点饱食度 / 9.6 饱和度，
-- 不再直接回血；治疗效果改由食物附带 BUFF（吸收 / 再生 / 抗性 / 抗火）结算。
        { "golden_apple",   "金苹果",      4,  0,   9.6 },
        { "enchanted_golden_apple", "附魔金苹果", 4, 0, 9.6 },
    }
    for i = 1, #FOODS do
        local f = FOODS[i]
        local item = f[1]
        local maxStack = 64
-- 碗装食物与蜂蜜瓶原版不堆叠
        if item == "honey_bottle" or item == "mushroom_stew"
            or item == "beetroot_soup" or item == "rabbit_stew"
            or item == "suspicious_stew" then
            maxStack = 1
        end
        local desc
        if f[4] > 0 then
            desc = string.format("食物：回复 %d 点饱食度和 %d 点生命。", f[3], f[4])
        else
            desc = string.format("食物：回复 %d 点饱食度。", f[3])
        end
        Items[item] = {
            label = f[2],
            maxStack = maxStack,
            category = "food",
            food = f[3],
            heal = f[4],
            sat = f[5],
            description = desc,
        }
    end
end
-- 起床战争新增物品：剪刀 + 16 色羊毛（方块介绍由三语配置表提供）
do
    local Items = MCFItems.Config.Items
    Items.shears = {
        label = "剪刀",
        maxStack = 1,
        category = "tool",
        sprite = "MCF_ICON_SHEARS",
        tool = "shears",
        tier = 1,
        durability = 238,
        description = "可快速破坏羊毛类型方块。",
    }
    local WOOL = {
        { "white", "白色" }, { "orange", "橙色" }, { "magenta", "品红色" },
        { "light_blue", "淡蓝色" }, { "yellow", "黄色" }, { "lime", "黄绿色" },
        { "pink", "粉红色" }, { "gray", "灰色" }, { "light_gray", "淡灰色" },
        { "cyan", "青色" }, { "purple", "紫色" }, { "blue", "蓝色" },
        { "brown", "棕色" }, { "green", "绿色" }, { "red", "红色" },
        { "black", "黑色" },
    }
    for i = 1, #WOOL do
        local name, zh = WOOL[i][1], WOOL[i][2]
        Items[name .. "_wool"] = {
            label = zh .. "羊毛",
            maxStack = 64,
            category = "block",
            sprite = "MCF_ICON_" .. string.upper(name) .. "_WOOL",
            description = zh .. "羊毛方块：柔软的建筑材料，用剪刀可以快速破坏。",
        }
    end
end
-- 爆炸与投掷物：
-- · tnt 方块物品：放置后按模式引爆（放置即燃 / 打火石点燃 / 饥饿游戏扔出）
-- · ender_pearl 右键投掷，命中把自己传送过去（原版末影珍珠行为）
-- · fire_charge 右键投掷，命中产生爆炸（4 点伤害 + 范围击退，可配置破坏方块）
-- · flint_and_steel 右键点燃已放置的 TNT（2026-11 从左键改右键；1 铁锭 + 1 红石合成；
-- 8 个红石绕一圈合成的是 TNT 本身）
-- 这几个都不写 tool / weapon 字段：手持按"方块类"渲染，不镜像、不需要 _flip 贴图。
do
    local Items = MCFItems.Config.Items
    Items["tnt"] = {
        label = "TNT",
        maxStack = 64,
        category = "block",
        sprite = "MCF_ICON_TNT",
        description = "点燃后短引信爆炸：炸坏抗性低的方块，并震退、炸伤附近的生物。8 个红石绕一圈合成。",
    }
    Items["ender_pearl"] = {
        label = "末影珍珠",
        maxStack = 16,
        category = "item",
        sprite = "MCF_ICON_ENDER_PEARL",
        description = "右键投出：命中后你会被传送到落点，消耗 1 颗。",
    }
    Items["fire_charge"] = {
        label = "火焰弹",
        maxStack = 16,
        category = "item",
        sprite = "MCF_ICON_FIRE_CHARGE",
        description = "右键丢出：直线飞行，命中位置爆炸，造成 4 点伤害并震退附近生物。",
    }
    Items["flint_and_steel"] = {
        label = "打火石",
        maxStack = 1,
        category = "item",
        sprite = "MCF_ICON_FLINT_AND_STEEL",
        durability = 64,
        description = "右键点一下 TNT 就能点燃它。1 个铁锭 + 1 个红石合成。",
    }
end
-- V0.7.3 新增：末地石 / 长矛（7 材质）/ 弩 / 附魔金苹果（数值全部取原版）
do
    local Items = MCFItems.Config.Items
-- 末地石：方块物品，图标用等距方块预览（MCF_ICON_END_STONE）
    Items["end_stone"] = {
        label = "末地石",
        maxStack = 64,
        category = "block",
        sprite = "MCF_BLOCK_END_STONE",
        description = "末地风格的方块：硬度 3、爆炸抗性 9，适合搭建防御。",
    }
-- 长矛：刺击伤害 / 攻速 / 冲锋倍率（保留字段）/ 生效延迟 / 三段时长
-- 字段说明见 modules/items/script/01_definitions.lua 的 spear 分支
    local SPEARS = {
-- 前缀 中文名 刺击伤害 攻速(次/秒) 冲锋倍率 生效延迟(秒) {engaged, tired, disengaged}
        { "wooden",    "木",       1, 1.54, 0.700, 0.75, { 5.00, 5.00, 5.00 } },
        { "stone",     "石",       2, 1.33, 0.820, 0.70, { 4.50, 4.50, 4.75 } },
        { "copper",    "铜",       2, 1.18, 0.820, 0.65, { 4.00, 4.25, 4.25 } },
        { "iron",      "铁",       3, 1.05, 0.950, 0.60, { 2.50, 4.25, 4.50 } },
        { "golden",    "金",       1, 1.05, 0.700, 0.70, { 3.50, 5.00, 5.25 } },
        { "diamond",   "钻石",     4, 0.95, 1.075, 0.50, { 3.00, 3.50, 3.50 } },
        { "netherite", "下界合金", 5, 0.87, 1.200, 0.40, { 2.50, 3.00, 3.25 } },
    }
    for i = 1, #SPEARS do
        local sp = SPEARS[i]
        Items[sp[1] .. "_spear"] = {
            label = sp[2] .. "长矛",
            maxStack = 1,
            category = "weapon",
            weapon = "spear",
            damage = sp[3],
            reach = 4.5,
            minReach = 2.0,
            attackSpeed = sp[4],
            spearMult = sp[5],
            spearDelay = sp[6],
            spearStages = sp[7],
-- 原版没有长矛：耐久取同级剑的数值（自定义决策，注释留档）
            durability = MCFItems.Config.DurabilityByTier[sp[1]],
            description = string.format(
                "长矛：左键刺击 %d 点伤害，攻速 %.2f；按住右键冲锋，前方检测到目标时突刺一次。",
                sp[3], sp[4]),
        }
    end
-- 弩：装填 1.25 秒后保持已装填状态，再按右键发射（伤害 6）
-- 简介写全：装填时长 / 扣箭时机 / 没箭装不上 / 伤害 / 箭速 / 发射后重装延迟。
-- 这些数字全部来自 config/ranged.lua 的 R.Crossbow（改配置时顺手改这里）。
    Items["crossbow"] = {
        label = "弩",
        maxStack = 1,
        category = "weapon",
        weapon = "crossbow",
        durability = 465,
        description = "远程武器：按住右键装填 1.25 秒，装填完成时消耗 1 支箭上膛（背包里没有箭就装不上）；"
            .. "上膛后按右键发射，伤害 6 点、箭速比满蓄力弓略快，发射不再消耗箭矢；"
            .. "射完要等 0.2 秒才能重新装填。",
    }
-- ★ 已装填的弩是**另一个物品**：装填状态写在物品本身上（原版同款做法）。
--   装填完成 = 格子里的 "crossbow" 换成 "crossbow_loaded"，发射 = 换回
--   "crossbow"。这样状态跟着物品走：背包里挪动 / 丢出再捡回 / 进箱子 /
--   死亡掉落全部自动保留，不需要在任何 UI / 同步路径上单独搬运标记。
--   weapon = "crossbow" 让它复用弩的全部武器逻辑（手持 / 蓄力 / 音效 / 弹道）；
--   sprite 直接用已注册的 MCF_ICON_CROSSBOW_ARROW（ui/item/crossbow_arrow.png）。
    Items["crossbow_loaded"] = {
        label = "弩（已装填）",
        maxStack = 1,
        category = "weapon",
        weapon = "crossbow",
        durability = 465,
-- ★ blockIcon 必须显式指定：RegisterItem 会按物品名自动派生
--   blockIcon = "MCF_ICON_" .. 名字大写（这里会拼出 MCF_ICON_CROSSBOW_LOADED，
--   这张贴图不存在 -> 掉落物 / 图标全变白块 + 每帧刷 Error loading texture）。
--   blockIcon 的优先级高于 sprite（SpriteFor / SyncItemSprites 都先看它），
--   所以直接指到已注册的带箭图标 ui/item/crossbow_arrow.png。
        blockIcon = "MCF_ICON_CROSSBOW_ARROW",
        sprite = "MCF_ICON_CROSSBOW_ARROW",
        description = "已经上膛的弩：里面有一支箭，按右键直接发射（伤害 6 点）。"
            .. "装填状态跟着物品走——放进背包、丢在地上再捡回来都还是上膛状态。",
    }
-- 金苹果 / 附魔金苹果：把 BUFF 写进简介（三语文案同步）
    if Items["golden_apple"] ~= nil then
        Items["golden_apple"].description =
            "食物：回复 4 点饱食度；获得伤害吸收 I（2 分钟）与生命恢复 II（5 秒）。"
    end
    if Items["enchanted_golden_apple"] ~= nil then
        Items["enchanted_golden_apple"].sprite = "MCF_ICON_ENCHANTED_GOLDEN_APPLE"
        Items["enchanted_golden_apple"].description =
            "食物：回复 4 点饱食度；获得伤害吸收 IV（2 分钟）、生命恢复 II（20 秒）、抗性 I 与抗火（各 5 分钟）。"
    end
end
-- 兑换箱（chest_iron/gold/diamond/emerald）：**起床战争限定物品**（需求）。
-- 定义常驻 BedwarsItems；是否挂进注册表（Config.Items）由 data.mcfMode 决定：
-- · 本文件加载时按恢复的本局模式挂载一次（MCFItems.Load 里也会再调一次，双保险）；
-- · 投票结算晚于物品模块加载，模式定下来之后由 MCFItems.Update 的变更轮询
--   挂载（床战）/ 摘除（其他模式）——非床战局不注册：不进物品列表（NEI/JEI）、
--   不能合成、不能被生成，手持右键兑换逻辑自然无从触发。
MCFItems.Config.BedwarsItems = {
    chest_iron = {
        label = "铁兑换箱", maxStack = 64, category = "item",
        sprite = "MCF_ICON_CHEST_IRON",
        description = "等价 10 个铁（10 级）。手持右键：兑换成自己的 10 级。",
    },
    chest_gold = {
        label = "金兑换箱", maxStack = 64, category = "item",
        sprite = "MCF_ICON_CHEST_GOLD",
        description = "等价 5 个金（50 级）。手持右键：兑换成自己的 50 级。",
    },
    chest_diamond = {
        label = "钻石兑换箱", maxStack = 64, category = "item",
        sprite = "MCF_ICON_CHEST_DIAMOND",
        description = "等价 1 个钻石（100 级）。手持右键：兑换成自己的 100 级。",
    },
    chest_emerald = {
        label = "绿宝石兑换箱", maxStack = 64, category = "item",
        sprite = "MCF_ICON_CHEST_EMERALD",
        description = "等价 1 个绿宝石（200 级）。手持右键：兑换成自己的 200 级。",
    },
}
-- 按 mode 挂载 / 摘除床战限定物品（MCFItems.Load 与 Update 的变更轮询调用）
function MCFItems.ApplyModeItems(mode)
    local items = MCFItems.Config.Items
    local gated = MCFItems.Config.BedwarsItems
    if type(items) ~= "table" or type(gated) ~= "table" then return false end
    if mode == "bedwars" then
        for name, def in pairs(gated) do items[name] = def end
    else
        for name in pairs(gated) do items[name] = nil end
    end
    return true
end
-- 本文件加载时按当前恢复的本局模式挂载一次（重进端 data 里就有 mcfMode；
-- 全新一局此刻 mcfMode 还没定 = nil，等投票结算后由 Update 轮询挂载）
do
    local modeNow = (type(data) == "table") and data.mcfMode or nil
    if modeNow == "bedwars" then
        MCFItems.ApplyModeItems(modeNow)
    end
end
-- V0.7.6 新增:钓鱼竿 / 重锤 / 风弹 + 原版材料链(线 / 旋风棒 / 沉重核心)
do
    local Items = MCFItems.Config.Items
-- 钓鱼竿:右键抛鱼饵(落地停留 / 可勾玩家),勾中后再右键拉拽;近战 1 点(原版口径)
    Items["fishing_rod"] = {
        label = "钓鱼竿",
        maxStack = 1,
        category = "weapon",
        weapon = "fishing_rod",
        damage = 1,
        durability = 64,
        description = "右键抛出鱼饵:落点停留可收回;勾中玩家后再按右键把对方拉过来。",
    }
-- 重锤:基础 6 伤 / 攻速 0.6(全游戏最慢);下落 >= 1.5 格触发重击(原版 1.21 口径)
    Items["mace"] = {
        label = "重锤",
        maxStack = 1,
        category = "weapon",
        weapon = "mace",
        damage = 6,
        attackSpeed = 0.6,
        durability = 500,
        description = "下落 1.5 格以上攻击触发重击:下落越高伤害越高,命中后免疫本次摔落伤害。",
    }
-- 风弹:投掷物,命中风爆(伤害 1 / 强击退 / 不破坏方块,可弹飞自己)
    Items["wind_charge"] = {
        label = "风弹",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_WIND_CHARGE",
        description = "右键投出：命中产生风爆，把范围内生物（怪物与玩家，含自己）按径向大力吹飞卷起，不破坏方块。",
    }
-- 材料链:线 / 旋风棒 / 沉重核心(配方在 _MCF_world)
    Items["string"] = {
        label = "线",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_STRING",
        description = "合成钓鱼竿的材料。",
    }
-- 自然结构战利品：骨头（地牢箱子）
    Items["bone"] = {
        label = "骨头",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_BONE",
        description = "地牢箱子里常见的战利品。",
    }
    Items["breeze_rod"] = {
        label = "旋风棒",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_BREEZE_ROD",
        description = "合成风弹与重锤的核心材料。",
    }
    Items["heavy_core"] = {
        label = "沉重核心",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_HEAVY_CORE",
        description = "合成重锤的稀有核心。",
    }
-- 主世界地牢 / 末地传送门 / 龙窝物品：方块本体已挪到核心 _MCF 始终注册，
-- 这里无条件定义物品，不依赖可选拓展 _MCF_end 是否启用（末地组里的同名条目
-- 会在 ApplyDimItems 中因 items[name] ~= nil 自动跳过，不重复注册）。
    Items["dragon_egg"] = {
        label = "龙蛋",
        maxStack = 64,
        category = "block",
        sprite = "MCF_ICON_DRAGON_EGG",
        description = "末地主空岛龙窝正中的龙蛋。",
    }
    Items["end_portal_frame"] = {
        label = "末地传送门框架",
        maxStack = 64,
        category = "block",
        sprite = "MCF_ICON_END_PORTAL_FRAME",
        description = "未镶嵌末影之眼的传送门框架。",
    }
    Items["end_portal_frame_eye"] = {
        label = "末地传送门框架（末影之眼）",
        maxStack = 64,
        category = "block",
        sprite = "MCF_ICON_END_PORTAL_FRAME_EYE",
        description = "镶嵌了末影之眼的末地传送门框架。",
    }
    Items["ender_eye"] = {
        label = "末影之眼",
        maxStack = 64,
        category = "item",
        sprite = "MCF_ICON_ENDER_EYE",
        description = "末地传送门框架需要放置的末影之眼。",
    }
-- 下界 / 末地维度方块物品（_MCF_nether、_MCF_end 的方块掉落物）
-- ★ 只有对应维度拓展真的注册了方块之后才挂进物品表。
--   这两个拓展的方块 / 贴图（MCFN_* / MCFE_*、MCF_ICON_*）都在它们自己的模组里，
--   没装拓展却把这些名字当物品注册，只会在 JEI / 背包里留下一排加载失败的图标
--   （实机日志：Error: loading texture MCF_ICON_PURPUR_BLOCK.jpg）。
-- ★ 维度拓展在自己的物理帧里注册方块，晚于物品模块的 Load，所以这里只登记
--   "待挂载"清单，由 Items.ApplyDimItems 在运行期检测到方块存在后再补挂。
do
    local Config = MCFItems.Config
    Config.DimItemGroups = {
        {
            key = "nether",
-- 探针：这个方块只有 _MCF_nether 会注册；id > 0 即代表拓展已就绪。
            probe = "netherrack",
            items = {
                { "netherrack", "下界岩", "下界最常见的岩石，耐火。" },
                { "soul_sand", "灵魂沙", "踩在上面会被减速的灵魂沙。" },
                { "soul_soil", "灵魂土", "灵魂沙的土状版本。" },
                { "glowstone", "荧石", "会发光的方块，可拆成荧石粉。" },
                { "magma_block", "岩浆块", "会灼伤站在上面的单位。" },
                { "nether_bricks", "下界砖块", "由下界砖合成的深红色砖块。" },
                { "nether_quartz_ore", "下界石英矿石", "敲碎后得到下界石英。" },
                { "nether_gold_ore", "下界金矿石", "敲碎后得到金粒。" },
-- 矿石产物（不是方块）：挖掘时由方块掉落表直接产出
                { "quartz", "下界石英", "挖掘下界石英矿石获得的材料。", "item", "MCF_ICON_QUARTZ" },
                { "basalt", "玄武岩", "下界火山岩，可朝不同方向摆放。" },
                { "blackstone", "黑石", "下界通用的石料替代品。" },
                { "crimson_nylium", "绯红菌岩", "绯红森林的地表方块。" },
                { "warped_nylium", "诡异菌岩", "诡异森林的地表方块。" },
                { "crimson_stem", "绯红菌柄", "绯红森林的原木，耐火。" },
                { "warped_stem", "诡异菌柄", "诡异森林的原木，耐火。" },
                { "crimson_planks", "绯红木板", "由绯红菌柄锯成的木板，不怕火。" },
                { "warped_planks", "诡异木板", "由诡异菌柄锯成的木板，不怕火。" },
                { "stripped_crimson_stem", "去皮绯红菌柄", "剥去外皮的绯红菌柄。" },
                { "stripped_warped_stem", "去皮诡异菌柄", "剥去外皮的诡异菌柄。" },
                { "crimson_hyphae", "绯红菌丝", "六面都是树皮的绯红菌柄。" },
                { "warped_hyphae", "诡异菌丝", "六面都是树皮的诡异菌柄。" },
                { "stripped_crimson_hyphae", "去皮绯红菌丝", "六面都已去皮的绯红菌丝。" },
                { "stripped_warped_hyphae", "去皮诡异菌丝", "六面都已去皮的诡异菌丝。" },
                { "nether_wart_block", "下界疣块", "由下界疣长成的红色方块。" },
                { "warped_wart_block", "诡异疣块", "诡异森林的蓝色疣块，巨型诡异菌的伞盖。" },
                { "shroomlight", "菌光体", "会发光的菌类方块。" },
                { "nether_sprouts", "下界苗", "绯红森林里矮小的青色植物。" },
                { "crimson_roots", "绯红菌索", "绯红森林地表的小型红色菌索。" },
                { "warped_roots", "诡异菌索", "诡异森林地表的小型蓝色菌索。" },
                { "crimson_fungus", "绯红菌", "种在绯红菌岩上会长成巨型绯红菌。" },
                { "warped_fungus", "诡异菌", "种在诡异菌岩上会长成巨型诡异菌。" },
                { "weeping_vines", "垂泪藤", "从菌伞或洞顶向下垂挂的红色藤。" },
                { "twisting_vines", "缠怨藤", "向下垂挂的青色藤。" },
                { "polished_basalt", "磨制玄武岩", "打磨过的玄武岩柱。" },
                { "smooth_basalt", "平滑玄武岩", "表面平整的玄武岩。" },
                { "bone_block", "骨块", "由骨粉压缩成的方块。" },
                { "gilded_blackstone", "镶金黑石", "嵌着金粒的黑石。" },
                { "cracked_nether_bricks", "裂纹下界砖块", "出现裂纹的下界砖块。" },
                { "red_nether_bricks", "红色下界砖块", "暗红色的下界砖块。" },
                { "crying_obsidian", "哭泣的黑曜石", "会渗出紫色泪痕的黑曜石，钻石镐才挖得动。" },
            },
        },
        {
            key = "end",
-- 探针：末地石（end_stone）本体框架自带（起床战争商店），不能当探针；
-- 紫珀块只有 _MCF_end 注册。
            probe = "purpur_block",
            items = {
-- ★ 木门 / 木告示牌（crimson_door / warped_door / *_sign / *_hanging_sign）已移除（用户需求）：
--   它们是纯装饰物品、2D 场景里没有开合与写字，属于"被错误添加"的一批。
--   物品定义、合成配方与图标注册一起删掉，避免它们出现在 JEI / 背包 / 合成表里。
                { "end_stone_bricks", "末地石砖", "由末地石合成的砖块。" },
                { "purpur_block", "紫珀块", "末地城风格的装饰方块。" },
                { "purpur_pillar", "紫珀柱", "有方向的紫珀方块。" },
                { "chorus_plant", "紫颂植株", "末地紫颂树的分枝。" },
                { "chorus_flower", "紫颂花", "紫颂树的顶端，可采到紫颂果。" },
                { "end_rod", "末地烛", "会发光、可朝任意方向摆放的烛台。" },
-- 哭泣的黑曜石也由末地拓展注册（只装末地时仍能挖到对应物品）
                { "crying_obsidian", "哭泣的黑曜石", "会渗出紫色泪痕的黑曜石，钻石镐才挖得动。" },
                { "dragon_egg", "龙蛋", "末地主空岛龙窝正中的龙蛋。" },
                { "end_portal_frame", "末地传送门框架", "未镶嵌末影之眼的传送门框架。" },
                { "end_portal_frame_eye", "末地传送门框架（末影之眼）", "镶嵌了末影之眼的末地传送门框架。" },
                { "ender_eye", "末影之眼", "末地传送门框架需要放置的末影之眼。", "item", "MCF_ICON_ENDER_EYE" },
            },
        },
    }
-- dimKey -> true（进程内只挂一次；物品 / 方块表都是进程级常驻）
    Config.DimItemApplied = {}
-- JEI 按这个版本号判断要不要重取物品表（它 Load 阶段只取一次）
    Config.dimItemRevision = 0
end
end
