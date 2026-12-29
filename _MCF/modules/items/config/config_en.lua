--  _MCF_items / config_en.lua —— 物品英文名 / 英文简介表
--  key 与 config.lua 的 Items 表一一对应（物品名）。英文模式（引擎语言不是
--  中文）下 Items.LabelFor / mcf_items_define 会用这里的 label / description
--  顶替中文字段；中文模式完全不读这张表。
--  循环生成的物品（工具/护甲/剑/食物）在本文件末尾用英文词表镜像生成，
--  两边的物品名必须保持同步。
MCFItems = MCFItems or {}
MCFItems.Config = MCFItems.Config or {}
MCFItems.Config.ItemsEn = {
-- 方块物品 / 矿石
    dirt = { label = "Dirt", description = "Common soil; saplings need dirt or grass." },
    stone = { label = "Stone", description = "Common underground rock; smelt cobblestone to get it." },
    deepslate_top = { label = "Deepslate Top", description = "Top face of a deepslate layer." },
    deepslate = { label = "Deepslate", description = "Deep rock, harder than stone." },
    bedrock = { label = "Bedrock", description = "The bottom of the world. Nearly unbreakable." },
    coal_ore = { label = "Coal Ore", description = "Shallow ore, common in the stone layer." },
    copper_ore = { label = "Copper Ore", description = "Shallow ore with teal speckles." },
    iron_ore = { label = "Iron Ore", description = "Shallow ore with beige speckles." },
    gold_ore = { label = "Gold Ore", description = "Shallow ore with golden speckles." },
    redstone_ore = { label = "Redstone Ore", description = "Shallow ore, dark red speckles." },
    lapis_ore = { label = "Lapis Lazuli Ore", description = "Shallow ore, deep blue speckles." },
    diamond_ore = { label = "Diamond Ore", description = "Rare shallow ore with cyan speckles." },
    emerald_ore = { label = "Emerald Ore", description = "Rare shallow ore with green speckles." },
    deepslate_coal_ore = { label = "Deepslate Coal Ore", description = "Coal ore in the deepslate layer." },
    deepslate_copper_ore = { label = "Deepslate Copper Ore", description = "Copper ore in the deepslate layer." },
    deepslate_iron_ore = { label = "Deepslate Iron Ore", description = "Iron ore in the deepslate layer." },
    deepslate_gold_ore = { label = "Deepslate Gold Ore", description = "Gold ore in the deepslate layer." },
    deepslate_redstone_ore = { label = "Deepslate Redstone Ore", description = "Redstone ore in the deepslate layer." },
    deepslate_lapis_ore = { label = "Deepslate Lapis Ore", description = "Lapis ore in the deepslate layer." },
    deepslate_diamond_ore = { label = "Deepslate Diamond Ore", description = "Diamond ore in the deepslate layer." },
    deepslate_emerald_ore = { label = "Deepslate Emerald Ore", description = "Emerald ore in the deepslate layer." },
-- 群系原木 / 树叶 / 树苗
    biomes_oak_log = { label = "Oak Log", description = "The trunk of an oak tree." },
    biomes_spruce_log = { label = "Spruce Log", description = "The trunk of a spruce tree." },
    biomes_birch_log = { label = "Birch Log", description = "The trunk of a birch tree." },
    biomes_jungle_log = { label = "Jungle Log", description = "The trunk of a jungle tree." },
    biomes_acacia_log = { label = "Acacia Log", description = "The trunk of an acacia tree." },
    biomes_dark_oak_log = { label = "Dark Oak Log", description = "The trunk of a dark oak tree." },
    biomes_cherry_log = { label = "Cherry Log", description = "The trunk of a cherry tree." },
    biomes_oak_leaves = { label = "Oak Leaves", description = "The canopy of an oak. Does not collide." },
    biomes_spruce_leaves = { label = "Spruce Leaves", description = "The canopy of a spruce, dark green. Does not collide." },
    biomes_birch_leaves = { label = "Birch Leaves", description = "The canopy of a birch, lighter than oak. Does not collide." },
    biomes_jungle_leaves = { label = "Jungle Leaves", description = "The canopy of a jungle tree, the densest. Does not collide." },
    biomes_acacia_leaves = { label = "Acacia Leaves", description = "The flat canopy of an acacia. Does not collide." },
    biomes_dark_oak_leaves = { label = "Dark Oak Leaves", description = "The canopy of a dark oak, thick and low. Does not collide." },
    biomes_cherry_leaves = { label = "Cherry Leaves", description = "The pink canopy of a cherry tree. Does not collide." },
    biomes_oak_sapling = { label = "Oak Sapling", description = "Plant on dirt or grass to grow an oak." },
    biomes_spruce_sapling = { label = "Spruce Sapling", description = "Plant on dirt or grass to grow a spruce." },
    biomes_birch_sapling = { label = "Birch Sapling", description = "Plant on dirt or grass to grow a birch." },
    biomes_jungle_sapling = { label = "Jungle Sapling", description = "Plant on dirt or grass to grow a jungle tree." },
    biomes_acacia_sapling = { label = "Acacia Sapling", description = "Plant on dirt or grass to grow an acacia." },
    biomes_dark_oak_sapling = { label = "Dark Oak Sapling", description = "Plant on dirt or grass to grow a dark oak." },
    biomes_cherry_sapling = { label = "Cherry Sapling", description = "Plant on dirt or grass to grow a cherry tree." },
-- 原石 / 木板 / 压缩块
    cobblestone = { label = "Cobblestone", description = "Stone rubble; smelt into stone or use for crafting." },
    cobbled_deepslate = { label = "Cobbled Deepslate", description = "Deepslate rubble; smelt back into deepslate." },
    mossy_cobblestone = { label = "Mossy Cobblestone", description = "Cobblestone overgrown with moss; common in dungeons." },
    obsidian = { label = "Obsidian", description = "Water + lava source; needs a diamond pickaxe." },
    oak_planks = { label = "Oak Planks", description = "Craft an oak log into 4 planks." },
    spruce_planks = { label = "Spruce Planks", description = "Craft a spruce log into 4 planks." },
    birch_planks = { label = "Birch Planks", description = "Craft a birch log into 4 planks." },
    jungle_planks = { label = "Jungle Planks", description = "Craft a jungle log into 4 planks." },
    acacia_planks = { label = "Acacia Planks", description = "Craft an acacia log into 4 planks." },
    dark_oak_planks = { label = "Dark Oak Planks", description = "Craft a dark oak log into 4 planks." },
    cherry_planks = { label = "Cherry Planks", description = "Craft a cherry log into 4 planks." },
    iron_block = { label = "Block of Iron", description = "Compress 9 ingots into a block, or unpack it back." },
    pumpkin = { label = "Pumpkin", description = "Grows on grass. Place above a 3-wide iron T to build an Iron Golem." },
    jack_o_lantern = { label = "Jack o'Lantern", description = "A glowing carved pumpkin crafted from a pumpkin and a torch. Emits light level 15 and is mined with an axe." },
    leather = { label = "Leather", description = "A durable hide material, obtained through piglin bartering." },
    nether_brick = { label = "Nether Brick", description = "A single Nether brick smelted from netherrack. Craft four in a 2x2 square into Nether Bricks." },
    melon = { label = "Melon", description = "Grows on grass. Drops 3-7 melon slices when mined, or itself with Silk Touch." },
-- 16 colors of concrete: solid, evenly colored building blocks mined with a pickaxe
    white_concrete = { label = "White Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    orange_concrete = { label = "Orange Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    magenta_concrete = { label = "Magenta Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    light_blue_concrete = { label = "Light Blue Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    yellow_concrete = { label = "Yellow Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    lime_concrete = { label = "Lime Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    pink_concrete = { label = "Pink Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    gray_concrete = { label = "Gray Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    light_gray_concrete = { label = "Light Gray Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    cyan_concrete = { label = "Cyan Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    purple_concrete = { label = "Purple Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    blue_concrete = { label = "Blue Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    brown_concrete = { label = "Brown Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    green_concrete = { label = "Green Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    red_concrete = { label = "Red Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    black_concrete = { label = "Black Concrete", description = "A solid, evenly colored building block. Mine with a pickaxe." },
    gold_block = { label = "Block of Gold", description = "Compress 9 ingots into a block, or unpack it back." },
    copper_block = { label = "Block of Copper", description = "Compress 9 ingots into a block, or unpack it back." },
    coal_block = { label = "Block of Coal", description = "Compress 9 coal into a block, or unpack it back." },
    diamond_block = { label = "Block of Diamond", description = "Compress 9 diamonds into a block, or unpack it back." },
    emerald_block = { label = "Block of Emerald", description = "Compress 9 emeralds into a block, or unpack it back." },
    lapis_block = { label = "Block of Lapis Lazuli", description = "Compress 9 lapis into a block, or unpack it back." },
    redstone_block = { label = "Block of Redstone", description = "Compress 9 redstone into a block, or unpack it back." },
    crafting_table = { label = "Crafting Table", description = "3x3 crafting grid; craft from 4 planks." },
    furnace = { label = "Furnace", description = "Smelt ore with fuel into ingots." },
    chest = { label = "Chest", description = "27 storage slots; single cell, does not merge." },
    ender_chest = { label = "Ender Chest", description = "27 personal slots shared by every ender chest you open." },
-- Enchanting devices: the block body is registered by _MCF_enchant; the item entry lives here.
    enchanting_table = { label = "Enchanting Table", description = "Right-click to place gear and lapis, then spend XP levels on random enchantments. More bookshelves within 2 cells means higher-level offers (max 15)." },
    anvil = { label = "Anvil", description = "Gear on the left, an enchanted book or a matching item on the right: books add enchantments, matching items merge enchantments and repair durability. Each use costs XP levels." },
    bookshelf = { label = "Bookshelf", description = "Place around an enchanting table to raise enchantment levels; up to 15 count within a 2-cell radius." },
    knockback_stick = { label = "Knockback Stick", description = "Knocks the target back 3 cells (capped) for very little damage." },
    chest_iron = { label = "Iron Exchange Chest", description = "Worth 10 iron (10 levels). Right-click to redeem for your own levels." },
    chest_gold = { label = "Gold Exchange Chest", description = "Worth 5 gold (50 levels). Right-click to redeem for your own levels." },
    chest_diamond = { label = "Diamond Exchange Chest", description = "Worth 1 diamond (100 levels). Right-click to redeem for your own levels." },
    chest_emerald = { label = "Emerald Exchange Chest", description = "Worth 1 emerald (200 levels). Right-click to redeem for your own levels." },
    coal = { label = "Coal", description = "Fuel dropped by coal ore." },
    raw_iron = { label = "Raw Iron", description = "Raw output of iron ore. Smelt into an iron ingot." },
    raw_copper = { label = "Raw Copper", description = "Raw output of copper ore. Smelt into a copper ingot." },
    raw_gold = { label = "Raw Gold", description = "Raw output of gold ore. Smelt into a gold ingot." },
-- Buckets: right-click water / lava to collect, right-click an empty cell to pour (blocks/bucket.lua)
    bucket = { label = "Bucket", description = "3 iron ingots; collects water or lava." },
    water_bucket = { label = "Water Bucket", description = "Filled with water; right-click to pour." },
    lava_bucket = { label = "Lava Bucket", description = "Filled with lava; furnace fuel, returns empty bucket." },
    milk_bucket = { label = "Milk Bucket", description = "Use an empty bucket on a cow. Drink to clear all buffs and debuffs." },
    egg = { label = "Egg", description = "Laid by chickens. Not used in crafting yet." },
    charcoal = { label = "Charcoal", description = "Fuel smelted from logs in a furnace." },
    iron_ingot = { label = "Iron Ingot", description = "Smelted from iron ore. 9 make a block." },
    gold_ingot = { label = "Gold Ingot", description = "Smelted from gold ore. 9 make a block." },
    copper_ingot = { label = "Copper Ingot", description = "Smelted from copper ore. 9 make a block." },
    diamond = { label = "Diamond", description = "Rare gem dropped by diamond ore. 9 make a block." },
    emerald = { label = "Emerald", description = "Rare gem dropped by emerald ore. 9 make a block." },
    lapis_lazuli = { label = "Lapis Lazuli", description = "Blue gem dropped by lapis ore. 9 make a block." },
    redstone = { label = "Redstone", description = "Red dust dropped by redstone ore. 9 make a block." },
    netherite_scrap = { label = "Netherite Scrap", description = "From ancient debris; 4 + 4 gold = ingot." },
    totem_of_undying = { label = "Totem of Undying", description = "Kept in the inventory: on a fatal hit it is consumed automatically, restores you to 1 health and grants a short burst of Absorption, Regeneration, Resistance and Fire Resistance, clearing any other effects." },
    stick = { label = "Stick", description = "Tool handle; 4 from 2 planks." },
    torch = { label = "Torch", description = "Places a non-solid light source that lights up nearby darkness without blocking movement; can be picked up by hand." },
    ladder = { label = "Ladder", description = "A pass-through block you can climb: hold jump to climb up, hold crouch to slide down, release to hang where you are." },
    book = { label = "Book", description = "A plain vanilla book; the base for enchanted books and bookshelves." },
    netherite_ingot = { label = "Netherite Ingot", description = "Top-tier material: 4 scrap + 4 gold ingots." },
    netherite_block = { label = "Block of Netherite", description = "9 ingots compressed into a block." },
    ancient_debris = { label = "Ancient Debris", description = "Rare deepslate ore; smelt into scrap." },
    iron_nugget = { label = "Iron Nugget", description = "1 ingot = 9 nuggets; used for chainmail." },
    gold_nugget = { label = "Gold Nugget", description = "1 ingot = 9 nuggets; used for golden carrots." },
}
--  循环生成物品的英文条目（与 config.lua 的循环 / 字面条目一一对应）
do
    local EN = MCFItems.Config.ItemsEn
-- 床：16 色（与 config.lua BED_COLORS 同序）
    local BED_COLORS = {
        { "white", "White" }, { "orange", "Orange" }, { "magenta", "Magenta" },
        { "light_blue", "Light Blue" }, { "yellow", "Yellow" }, { "lime", "Lime" },
        { "pink", "Pink" }, { "gray", "Gray" }, { "light_gray", "Light Gray" },
        { "cyan", "Cyan" }, { "purple", "Purple" }, { "blue", "Blue" },
        { "brown", "Brown" }, { "green", "Green" }, { "red", "Red" },
        { "black", "Black" },
    }
    for i = 1, #BED_COLORS do
        local color = BED_COLORS[i][1]
        local name = BED_COLORS[i][2]
        EN[color .. "_bed"] = {
            label = name .. " Bed",
            description = name .. " bed. Two cells; breaks as one.",
        }
    end
-- 工具：材质前缀 / 英文材质名 / 等级（与 config.lua TIERS 同序）
    local TIERS = {
        { "stone", "Stone", 2 },
        { "wooden", "Wooden", 1 },
        { "copper", "Copper", 2 },
        { "iron", "Iron", 3 },
        { "golden", "Golden", 4 },
        { "diamond", "Diamond", 5 },
        { "netherite", "Netherite", 6 },
    }
    local SHAPES = {
        { "pickaxe", "Pickaxe", "pickaxe" },
        { "axe", "Axe", "axe" },
        { "shovel", "Shovel", "shovel" },
    }
    for i = 1, #TIERS do
        local mat = TIERS[i]
        for k = 1, #SHAPES do
            local shape = SHAPES[k]
            local item = mat[1] .. "_" .. shape[1]
            EN[item] = {
                label = mat[2] .. " " .. shape[2],
                description = string.format("Tier %d %s.", mat[3], shape[2]),
            }
        end
    end
-- 护甲：{头, 胸, 腿, 靴} 点数与韧性 /件（与 config.lua ARMOR_MATS 同序）
    local ARMOR_MATS = {
        { "copper", "Copper", { 2, 4, 3, 1 }, 0 },
        { "chainmail", "Chainmail", { 2, 5, 4, 1 }, 0 },
        { "iron", "Iron", { 2, 6, 5, 2 }, 0 },
        { "golden", "Golden", { 2, 5, 3, 1 }, 0 },
        { "diamond", "Diamond", { 3, 8, 6, 3 }, 2 },
        { "netherite", "Netherite", { 3, 8, 6, 3 }, 3 },
    }
    local PIECES = {
        { "helmet", "Helmet", 1 },
        { "chestplate", "Chestplate", 2 },
        { "leggings", "Leggings", 3 },
        { "boots", "Boots", 4 },
    }
    for i = 1, #ARMOR_MATS do
        local mat = ARMOR_MATS[i]
        for k = 1, #PIECES do
            local piece = PIECES[k]
            local item = mat[1] .. "_" .. piece[1]
            local defense = mat[3][piece[3]]
            EN[item] = {
                label = mat[2] .. " " .. piece[2],
                description = string.format("%s %s: defense %d, toughness %d.",
                    mat[2], piece[2], defense, mat[4]),
            }
        end
    end
-- 剑（与 config.lua WEAPONS 同序同伤害）
    local WEAPONS = {
        { "wooden", "Wooden", 4 },
        { "stone", "Stone", 5 },
        { "copper", "Copper", 5 },
        { "iron", "Iron", 6 },
        { "golden", "Golden", 4 },
        { "diamond", "Diamond", 7 },
        { "netherite", "Netherite", 8 },
    }
    for i = 1, #WEAPONS do
        local w = WEAPONS[i]
        EN[w[1] .. "_sword"] = {
            label = w[2] .. " Sword",
            description = string.format("Melee weapon, %d base damage.", w[3]),
        }
    end
-- 三叉戟（物品定义在 config.lua：核心模组自己注册，不再依赖附魔拓展）
    EN.trident = {
        label = "Trident",
        description = "Melee, 8 damage. Right-click to throw: it damages on hit and"
            .. " sticks into the block; walk up to it to pick it back up.",
    }
-- 锄头：材质 / 等级 / 伤害 / 攻击距离（与 config.lua HOES 同序同数值）
    local HOES = {
        { "wooden", "Wooden", 1, 1, 4.4 },
        { "stone", "Stone", 2, 1, 4.5 },
        { "copper", "Copper", 2, 1, 4.6 },
        { "iron", "Iron", 3, 1, 4.8 },
        { "golden", "Golden", 4, 1, 4.7 },
        { "diamond", "Diamond", 5, 1, 5.0 },
        { "netherite", "Netherite", 6, 1, 5.4 },
    }
    for i = 1, #HOES do
        local h = HOES[i]
        EN[h[1] .. "_hoe"] = {
            label = h[2] .. " Hoe",
            description = string.format("Hoe: %.1f-tile reach, %d damage.", h[5], h[4]),
        }
    end
-- 远程武器 / 盾牌（与 config.lua 的字面条目一致）
    EN["bow"] = {
        label = "Bow",
        description = "Ranged weapon; full draw crits. Uses 1 arrow per shot.",
    }
    EN["arrow"] = {
        label = "Arrow",
        description = "Ammunition for the bow. Each shot uses 1 arrow.",
    }
    EN["shield"] = {
        label = "Shield",
        description = "Blocks frontal damage; an axe hit breaks your guard.",
    }
-- 骨头（自然结构战利品）
    EN["bone"] = {
        label = "Bone",
        description = "Common dungeon chest loot.",
    }
-- 食物：饱食度 / 治疗 / 饱和度（与 config.lua FOODS 同序同数值）
    local FOODS = {
-- Raw
        { "beef", "Raw Beef", 3, 0, 1.8 },
        { "porkchop", "Raw Porkchop", 3, 0, 1.8 },
        { "chicken", "Raw Chicken", 2, 0, 1.2 },
        { "mutton", "Raw Mutton", 2, 0, 1.2 },
        { "rabbit", "Raw Rabbit", 3, 0, 1.8 },
        { "cod", "Raw Cod", 2, 0, 0.4 },
        { "salmon", "Raw Salmon", 2, 0, 0.4 },
        { "tropical_fish", "Tropical Fish", 1, 0, 0.2 },
        { "pufferfish", "Pufferfish", 1, 0, 0.2 },
-- Cooked
        { "cooked_beef", "Steak", 8, 0, 12.8 },
        { "cooked_porkchop", "Cooked Porkchop", 8, 0, 12.8 },
        { "cooked_chicken", "Cooked Chicken", 6, 0, 7.2 },
        { "cooked_mutton", "Cooked Mutton", 6, 0, 9.6 },
        { "cooked_rabbit", "Cooked Rabbit", 5, 0, 6.0 },
        { "cooked_cod", "Cooked Cod", 5, 0, 6.0 },
        { "cooked_salmon", "Cooked Salmon", 6, 0, 9.6 },
-- Crops and fruit
        { "apple", "Apple", 4, 0, 2.4 },
        { "bread", "Bread", 5, 0, 6.0 },
        { "carrot", "Carrot", 3, 0, 3.6 },
        { "potato", "Potato", 1, 0, 0.6 },
        { "baked_potato", "Baked Potato", 5, 0, 6.0 },
        { "poisonous_potato", "Poisonous Potato", 2, 0, 1.2 },
        { "beetroot", "Beetroot", 1, 0, 1.2 },
        { "sweet_berries", "Sweet Berries", 2, 0, 0.4 },
        { "glow_berries", "Glow Berries", 2, 0, 0.4 },
        { "melon_slice", "Melon Slice", 2, 0, 1.2 },
        { "wheat", "Wheat", 2, 0, 1.2 },
-- Stews and baked goods
        { "beetroot_soup", "Beetroot Soup", 6, 0, 7.2 },
        { "rabbit_stew", "Rabbit Stew", 10, 0, 12.0 },
        { "suspicious_stew", "Suspicious Stew", 6, 0, 7.2 },
        { "mushroom_stew", "Mushroom Stew", 6, 3, 7.2 },
        { "cookie", "Cookie", 2, 0, 0.4 },
        { "pumpkin_pie", "Pumpkin Pie", 8, 0, 4.8 },
        { "dried_kelp", "Dried Kelp", 1, 0, 0.6 },
-- Misc
        { "rotten_flesh", "Rotten Flesh", 4, 0, 0.8 },
        { "spider_eye", "Spider Eye", 2, 0, 3.2 },
        { "chorus_fruit", "Chorus Fruit", 4, 0, 2.4 },
        { "honey_bottle", "Honey Bottle", 6, 2, 1.2 },
        { "golden_carrot", "Golden Carrot", 6, 4, 14.4 },
        { "golden_apple", "Golden Apple", 4, 0, 9.6 },
        { "enchanted_golden_apple", "Enchanted Golden Apple", 4, 0, 9.6 },
    }
    for i = 1, #FOODS do
        local f = FOODS[i]
        local desc
        if f[4] > 0 then
            desc = string.format("Food: restores %d hunger and %d health.", f[3], f[4])
        else
            desc = string.format("Food: restores %d hunger.", f[3])
        end
        EN[f[1]] = { label = f[2], description = desc }
    end
end
--  Bed Wars additions: shears + 16 wool colours (English labels / descriptions)
do
    local EN = MCFItems.Config.ItemsEn
    EN.shears = { label = "Shears", description = "Quickly breaks wool blocks." }
    local WOOL = {
        { "white", "White" }, { "orange", "Orange" }, { "magenta", "Magenta" },
        { "light_blue", "Light Blue" }, { "yellow", "Yellow" }, { "lime", "Lime" },
        { "pink", "Pink" }, { "gray", "Gray" }, { "light_gray", "Light Gray" },
        { "cyan", "Cyan" }, { "purple", "Purple" }, { "blue", "Blue" },
        { "brown", "Brown" }, { "green", "Green" }, { "red", "Red" },
        { "black", "Black" },
    }
    for i = 1, #WOOL do
        EN[WOOL[i][1] .. "_wool"] = {
            label = WOOL[i][2] .. " Wool",
            description = WOOL[i][2] .. " wool block: a soft building material; shears break it quickly.",
        }
    end
end
--  Explosives & throwables (ender pearl / fire charge / TNT / flint and steel)
do
    local EN = MCFItems.Config.ItemsEn
    EN.tnt = {
        label = "TNT",
        description = "Explodes after a short fuse once ignited: breaks low-resistance blocks and blasts nearby creatures. Crafted from 8 redstone in a ring.",
    }
    EN.ender_pearl = {
        label = "Ender Pearl",
        description = "Right-click to throw: you teleport to where it lands. Costs one pearl.",
    }
    EN.fire_charge = {
        label = "Fire Charge",
        description = "Right-click to throw: explodes on impact, dealing 4 damage and knocking back nearby creatures.",
    }
    EN.flint_and_steel = {
        label = "Flint and Steel",
        description = "Right-click a TNT block to ignite it. Crafted from 1 iron ingot and 1 redstone.",
    }
end
--  V0.7.3 additions: end stone / spears (7 tiers) / crossbow / enchanted golden apple
do
    local EN = MCFItems.Config.ItemsEn
    EN.end_stone = {
        label = "End Stone",
        description = "End-themed building block: hardness 3, blast resistance 9.",
    }
    local SPEARS = {
        { "wooden", "Wooden", 1, 1.54 },
        { "stone", "Stone", 2, 1.33 },
        { "copper", "Copper", 2, 1.18 },
        { "iron", "Iron", 3, 1.05 },
        { "golden", "Golden", 1, 1.05 },
        { "diamond", "Diamond", 4, 0.95 },
        { "netherite", "Netherite", 5, 0.87 },
    }
    for i = 1, #SPEARS do
        local sp = SPEARS[i]
        EN[sp[1] .. "_spear"] = {
            label = sp[2] .. " Spear",
            description = string.format(
                "Spear: jab deals %d damage at %.2f attacks/s; hold use to charge and thrust once at the first enemy detected ahead.",
                sp[3], sp[4]),
        }
    end
    EN.crossbow = {
        label = "Crossbow",
        description = "Ranged weapon: hold use for 1.25s to load - 1 arrow is consumed when the load completes"
            .. " (it cannot be loaded without an arrow). Once loaded, right-click to fire: 6 damage,"
            .. " a slightly faster bolt than a fully drawn bow, and firing costs no arrow."
            .. " Wait 0.2s after a shot before loading again.",
    }
    EN.crossbow_loaded = {
        label = "Crossbow (Loaded)",
        description = "A loaded crossbow: it holds one bolt - right-click to fire it (6 damage)."
            .. " The loaded state travels with the item: moving it in the inventory,"
            .. " dropping it and picking it back up all keep it loaded.",
    }
    EN.golden_apple = {
        label = "Golden Apple",
        description = "Food: restores 4 hunger; grants Absorption I (2:00) and Regeneration II (0:05).",
    }
    EN.enchanted_golden_apple = {
        label = "Enchanted Golden Apple",
        description = "Food: restores 4 hunger; grants Absorption IV (2:00), Regeneration II (0:20), Resistance I and Fire Resistance I (5:00 each).",
    }
-- Blaze rod / knockback stick is one item with two names (bedwars only).
-- 这里写的是**非起床战争**的名字；起床战争下 01_definitions.lua 的 MODE_NAMES
-- 会把它换成 "Knockback Stick"（连同简介）。
    EN.knockback_stick = {
        label = "Blaze Rod",
        description = "Dropped by blazes; doubles as a blunt weapon. In Bed Wars it is repurposed as a Knockback Stick.",
    }
    EN.blaze_powder = {
        label = "Blaze Powder",
        description = "Ground blaze rods; one of the ingredients of a fire charge.",
    }
    EN.gunpowder = {
        label = "Gunpowder",
        description = "Explosive ingredient: gunpowder + blaze powder + coal makes a fire charge.",
    }
-- V0.7.6: fishing rod / mace / wind charge + material chain
    EN.fishing_rod = {
        label = "Fishing Rod",
        description = "Right-click to cast the bobber: it rests where it lands and can be reeled back;"
            .. " hook a player, then right-click again to reel them toward you.",
    }
    EN.mace = {
        label = "Mace",
        description = "Falling 1.5+ blocks before a hit triggers a smash attack: the further you fall,"
            .. " the more damage; a successful smash negates your fall damage.",
    }
    EN.wind_charge = {
        label = "Wind Charge",
        description = "Right-click to throw: bursts into a radial gust on impact, launching creatures"
            .. " (mobs and players, yourself included) high and away without breaking blocks.",
    }
    EN.string = {
        label = "String",
        description = "Material for crafting a fishing rod.",
    }
    EN.breeze_rod = {
        label = "Breeze Rod",
        description = "Core material for crafting wind charges and the mace.",
    }
    EN.heavy_core = {
        label = "Heavy Core",
        description = "A rare core used to craft the mace.",
    }
end
-- Nether / End block items (drops of _MCF_nether and _MCF_end). Labels only; the
-- icon names MCF_ICON_<NAME> are registered by those mods' db/sprites.lua.
do
    local EN = MCFItems.Config.ItemsEn
    local DIM_ITEMS = {
        { "netherrack", "Netherrack", "The most common Nether rock; fireproof." },
        { "soul_sand", "Soul Sand", "Sand that slows whatever walks on it." },
        { "soul_soil", "Soul Soil", "The dirt-like version of soul sand." },
        { "glowstone", "Glowstone", "A glowing block; breaks into glowstone dust." },
        { "magma_block", "Magma Block", "Burns units standing on it." },
        { "nether_bricks", "Nether Bricks", "Dark red bricks of the Nether." },
        { "nether_quartz_ore", "Nether Quartz Ore", "Mined for nether quartz." },
        { "nether_gold_ore", "Nether Gold Ore", "Mined for gold nuggets." },
        { "quartz", "Nether Quartz", "Material mined from nether quartz ore." },
        { "basalt", "Basalt", "Nether volcanic rock; can face any direction." },
        { "blackstone", "Blackstone", "The Nether's all-purpose stone." },
        { "crimson_nylium", "Crimson Nylium", "Ground of the crimson forest." },
        { "warped_nylium", "Warped Nylium", "Ground of the warped forest." },
        { "crimson_stem", "Crimson Stem", "Crimson forest log; fireproof." },
        { "warped_stem", "Warped Stem", "Warped forest log; fireproof." },
        { "crimson_planks", "Crimson Planks", "Planks sawn from crimson stems; fireproof." },
        { "warped_planks", "Warped Planks", "Planks sawn from warped stems; fireproof." },
        { "stripped_crimson_stem", "Stripped Crimson Stem", "Crimson stem with the bark removed." },
        { "stripped_warped_stem", "Stripped Warped Stem", "Warped stem with the bark removed." },
        { "crimson_hyphae", "Crimson Hyphae", "Crimson stem with bark on every face." },
        { "warped_hyphae", "Warped Hyphae", "Warped stem with bark on every face." },
        { "stripped_crimson_hyphae", "Stripped Crimson Hyphae", "Crimson hyphae stripped on every face." },
        { "stripped_warped_hyphae", "Stripped Warped Hyphae", "Warped hyphae stripped on every face." },
        { "nether_wart_block", "Nether Wart Block", "Red block grown from nether wart." },
        { "warped_wart_block", "Warped Wart Block", "Blue wart block forming huge warped fungus caps." },
        { "shroomlight", "Shroomlight", "A glowing fungal block." },
        { "nether_sprouts", "Nether Sprouts", "Small teal plants of the crimson forest." },
        { "crimson_roots", "Crimson Roots", "Small red roots of the crimson forest." },
        { "warped_roots", "Warped Roots", "Small blue roots of the warped forest." },
        { "crimson_fungus", "Crimson Fungus", "Grows into a huge crimson fungus on crimson nylium." },
        { "warped_fungus", "Warped Fungus", "Grows into a huge warped fungus on warped nylium." },
        { "weeping_vines", "Weeping Vines", "Red vines hanging from ceilings and fungus caps." },
        { "twisting_vines", "Twisting Vines", "Teal vines hanging from ceilings." },
        { "polished_basalt", "Polished Basalt", "Smooth, polished basalt." },
        { "smooth_basalt", "Smooth Basalt", "Basalt with a flat surface." },
        { "bone_block", "Bone Block", "A block of compacted bone meal." },
        { "gilded_blackstone", "Gilded Blackstone", "Blackstone veined with gold." },
        { "cracked_nether_bricks", "Cracked Nether Bricks", "Nether bricks with cracked faces." },
        { "red_nether_bricks", "Red Nether Bricks", "Dark red nether bricks." },
        { "crying_obsidian", "Crying Obsidian", "Obsidian streaked with purple tears; needs a diamond pickaxe." },
-- Doors / signs removed on request (decorative items with no placement in 2D).
        { "end_stone_bricks", "End Stone Bricks", "Bricks made from end stone." },
        { "purpur_block", "Purpur Block", "End city decorative block." },
        { "purpur_pillar", "Purpur Pillar", "A directional purpur block." },
        { "chorus_plant", "Chorus Plant", "Branch of the End's chorus trees." },
        { "chorus_flower", "Chorus Flower", "Top of a chorus tree; drops chorus fruit." },
        { "end_rod", "End Rod", "A glowing rod that can face any direction." },
        { "dragon_egg", "Dragon Egg", "The egg at the center of the End's dragon nest." },
        { "end_portal_frame", "End Portal Frame", "An End portal frame without an Eye of Ender." },
        { "end_portal_frame_eye", "End Portal Frame (Eye)", "An End portal frame fitted with an Eye of Ender." },
        { "ender_eye", "Eye of Ender", "An Eye of Ender placed into an End portal frame." },
    }
    for i = 1, #DIM_ITEMS do
        local name = DIM_ITEMS[i][1]
        if EN[name] == nil then
            EN[name] = { label = DIM_ITEMS[i][2], description = DIM_ITEMS[i][3] }
        end
    end
end
