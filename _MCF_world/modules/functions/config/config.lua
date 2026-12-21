--  _MCF_functions / config.lua —— 功能模块配置
MCFunctions = MCFunctions or {}
MCFunctions.Config = {
--  合成标签：材料可以写成 { tag = "planks", count = 4 }，表示“任意木板”
    Tags = {
        planks = {
            label = "任意木板",
            label_en = "Any planks",
            label_ru = "Любые доски",
            items = {
                "oak_planks", "spruce_planks", "birch_planks",
                "jungle_planks", "acacia_planks", "dark_oak_planks",
                "cherry_planks", "crimson_planks", "warped_planks",
            },
        },
        cobble = {
            label = "任意原石",
            label_en = "Any cobblestone",
            label_ru = "Любой булыжник",
            items = {
                "cobblestone", "cobbled_deepslate",
            },
        },
        coal_any = {
            label = "煤炭或木炭",
            label_en = "Coal or charcoal",
            label_ru = "Уголь или древесный уголь",
            items = {
                "coal", "charcoal",
            },
        },
    },
--  功能方块 GUI
-- 面板左上角（屏幕像素）；容器贴图是 352x332（176x166 放大 2 倍）
    StationX = 350,
    StationY = 75,
-- 右侧配方列表宽度
    StationListWidth = 330,
-- 每页显示多少条配方
    StationRowsPerPage = 7,
--  熔炉
-- 烧好一份产物需要多少秒（25Hz 物理帧换算）
    SmeltSeconds = 8,
-- 燃料 -> 能烧多少秒（一次只消耗 1 个）
    Fuels = {
        coal = 128,
        charcoal = 128,
        coal_block = 1024,
-- 岩浆桶：烧完由 station 的点火逻辑返还空桶（原版行为）
        lava_bucket = 80,
        oak_planks = 24,
        spruce_planks = 24,
        birch_planks = 24,
        jungle_planks = 24,
        acacia_planks = 24,
        dark_oak_planks = 24,
        cherry_planks = 24,
        biomes_oak_log = 24,
        biomes_spruce_log = 24,
        biomes_birch_log = 24,
        biomes_jungle_log = 24,
        biomes_acacia_log = 24,
        biomes_dark_oak_log = 24,
        biomes_cherry_log = 24,
        stick = 8,
        wooden_pickaxe = 16,
        wooden_axe = 16,
        wooden_shovel = 16,
        wooden_hoe = 16,
        wooden_sword = 16,
        biomes_oak_leaves = 4,
        biomes_spruce_leaves = 4,
        biomes_birch_leaves = 4,
        biomes_jungle_leaves = 4,
        biomes_acacia_leaves = 4,
        biomes_dark_oak_leaves = 4,
        biomes_cherry_leaves = 4,
    },
-- 原料 / 燃料槽的堆叠上限
    FurnaceMaxInput = 64,
    FurnaceMaxFuel = 64,
    FurnaceMaxOutput = 64,
-- 一次“放入原料”最多从背包搬多少个
    FurnaceLoadCount = 16,
}
