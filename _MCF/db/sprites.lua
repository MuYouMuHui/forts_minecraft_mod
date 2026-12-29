dofile(path .. "/sid.lua")
-- db/sprites.lua —— 数据库阶段精灵注册
if type(Sprite) ~= "function" then
    MCF_Invoke(dofile, "ui/uihelper.lua")
end
-- 中英双语日志：db 阶段也走同一份实现（拿不到就退回纯英文，绝不抛错）
local savedPath = path
local logOk, logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = savedPath
local Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    Logger = MCFLog
elseif logOk and type(logMod) == "table" and type(logMod.Write) == "function" then
    Logger = logMod
end
local function DbLog(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write("", msg, true)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, msg) end
end
-- 注册一张贴图；失败只记日志，绝不往上抛（db 阶段抛错会毁掉整个模组数据库）
local function RegisterSprite(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then return false end
    local ok, err = MCF_Invoke(table.insert, Sprites, Sprite(name, path .. file))
    if not ok then
        DbLog("MCF: sprite registration failed: " .. name .. " (" .. tostring(err) .. ")")
    end
    return ok
end
-- DUI 图标按钮使用引擎自带的交互状态。
local function panelFace(state)
    return { Frames = { { texture = path .. "/ui/panel_close_" .. state .. ".png" } } }
end
table.insert(Sprites, { Name = "MCF_PANEL_CLOSE", States = {
    Normal = panelFace("normal"), Rollover = panelFace("rollover"),
    Pressed = panelFace("pressed"), Disabled = panelFace("normal") } })
-- 经验球七帧循环，播放由引擎精灵状态驱动。
local orbFrames = { duration = 0.10, blendColour = false, blendCoordinates = false, mipmap = false }
for i = 1, 7 do
    orbFrames[i] = { texture = path .. string.format("/ui/item/experience_orb_%02d.png", i) }
end
table.insert(Sprites, { Name = "MCF_XP_ORB", States = {
    Default = { Frames = orbFrames, NextState = "Default" } } })
-- 网格线用的纯白底图
RegisterSprite("MCF_GRID_TEX", "/ui/tex.png")
-- 血月红日与光晕：控件层绘制，避免被夜间黑幕压暗
RegisterSprite("MCF_SUN_BLOOD", "/ui/sun_blood.png")
RegisterSprite("MCF_BLOOD_GLOW", "/ui/blood_glow.png")
-- 方块系统的基础方块
-- 草方块的“方块定义”归群系模组，但贴图仍由框架注册：
-- 群系模组的 db 阶段在自己的目录里，引用不到框架目录的图片，
-- 而精灵名是跨模组全局可见的，所以这里注册一次、群系直接写这个名字。
RegisterSprite("MCF_BLOCK_GRASS", "/ui/block/Block_garss.png")
RegisterSprite("MCF_BLOCK_DIRT", "/ui/block/Block_dirt.png")
RegisterSprite("MCF_BLOCK_STONE", "/ui/block/Ore/stone.png")
-- 深板岩：顶面一张、整块一张
RegisterSprite("MCF_BLOCK_DEEPSLATE_TOP", "/ui/block/Ore/deepslate_top.png")
RegisterSprite("MCF_BLOCK_DEEPSLATE", "/ui/block/Ore/deepslate.png")
-- 原石：岩石（石头 / 深板岩）被挖掉后掉落的方块
-- 现在石头掉 cobblestone、深板岩掉 cobbled_deepslate。
RegisterSprite("MCF_BLOCK_COBBLESTONE", "/ui/block/Ore/cobblestone.png")
RegisterSprite("MCF_BLOCK_COBBLED_DEEPSLATE", "/ui/block/Ore/cobbled_deepslate.png")
-- 苔石：地牢墙体的圆石苔藓变种
RegisterSprite("MCF_BLOCK_MOSSY_COBBLESTONE", "/ui/block/Ore/mossy_cobblestone.png")
-- 基岩：世界最底层，厚度 2~3 格、边缘参差
RegisterSprite("MCF_BLOCK_BEDROCK", "/ui/block/bedrock.png")
-- 黑曜石：岩浆源被水浇到时的产物（贴图来自 MC 资源包 block/obsidian.png）
RegisterSprite("MCF_BLOCK_OBSIDIAN", "/ui/block/obsidian.png")
-- 木板 / 矿物压缩块：贴图从 MC 资源包复制到 ui/block/ 下
-- 木板给 7 个群系各一种；压缩块给合成模块的“9 合 1 / 1 拆 9”配方用。
local EXTRA_BLOCK_SPRITES = {
    { "MCF_BLOCK_OAK_PLANKS", "/ui/block/oak_planks.png" },
    { "MCF_BLOCK_SPRUCE_PLANKS", "/ui/block/spruce_planks.png" },
    { "MCF_BLOCK_BIRCH_PLANKS", "/ui/block/birch_planks.png" },
    { "MCF_BLOCK_JUNGLE_PLANKS", "/ui/block/jungle_planks.png" },
    { "MCF_BLOCK_ACACIA_PLANKS", "/ui/block/acacia_planks.png" },
    { "MCF_BLOCK_DARK_OAK_PLANKS", "/ui/block/dark_oak_planks.png" },
    { "MCF_BLOCK_CHERRY_PLANKS", "/ui/block/cherry_planks.png" },
    { "MCF_BLOCK_IRON_BLOCK", "/ui/block/iron_block.png" },
    { "MCF_BLOCK_GOLD_BLOCK", "/ui/block/gold_block.png" },
    { "MCF_BLOCK_COPPER_BLOCK", "/ui/block/copper_block.png" },
    { "MCF_BLOCK_COAL_BLOCK", "/ui/block/coal_block.png" },
    { "MCF_BLOCK_DIAMOND_BLOCK", "/ui/block/diamond_block.png" },
    { "MCF_BLOCK_EMERALD_BLOCK", "/ui/block/emerald_block.png" },
    { "MCF_BLOCK_LAPIS_BLOCK", "/ui/block/lapis_block.png" },
    { "MCF_BLOCK_REDSTONE_BLOCK", "/ui/block/redstone_block.png" },
    { "MCF_BLOCK_NETHERITE_BLOCK", "/ui/block/netherite_block.png" },
-- 功能方块：工作台 / 熔炉（未燃烧 / 燃烧）/ 箱子
    { "MCF_BLOCK_CRAFTING_TABLE", "/ui/block/crafting_table_front.png" },
    { "MCF_BLOCK_FURNACE", "/ui/block/furnace_front.png" },
    { "MCF_BLOCK_FURNACE_LIT", "/ui/block/furnace_front_on.png" },
    { "MCF_BLOCK_CHEST", "/ui/block/chest_block.png" },
-- 末影箱：世界方块贴图（正面 128x128），等距图标在 ICON_BLOCKS 里
    { "MCF_BLOCK_ENDER_CHEST", "/ui/block/ender_chest.png" },
-- 末地石：世界方块贴图（16x16 最近邻放大到 128x128），等距图标在 ICON_BLOCKS 里
    { "MCF_BLOCK_END_STONE", "/ui/block/end_stone.png" },
-- 爆炸类：TNT（世界方块贴图，最近邻 8 倍放大；等距图标在 ICON_BLOCKS 里）
    { "MCF_BLOCK_TNT", "/ui/block/tnt.png" },
-- 火把：世界方块贴图，物品图标走下方 ITEM_SPRITES
    { "MCF_BLOCK_TORCH", "/ui/block/torch.png" },
-- 主世界地牢 / 末地传送门 / 龙蛋所需方块（核心始终登记，不依赖末地拓展）
    { "MCF_BLOCK_DRAGON_EGG", "/ui/block/dragon_egg.png" },
    { "MCF_BLOCK_END_PORTAL_FRAME", "/ui/block/end_portal_frame.png" },
    { "MCF_BLOCK_END_PORTAL_FRAME_EYE", "/ui/block/end_portal_frame_eye.png" },
}
for _, entry in ipairs(EXTRA_BLOCK_SPRITES) do
    RegisterSprite(entry[1], entry[2])
end
-- 功能方块的 GUI 背景（176x166 的 MC 容器贴图，已用最近邻居放大 2 倍）
RegisterSprite("MCFF_UI_CRAFTING", "/ui/crafting_table_2x.png")
RegisterSprite("MCFF_UI_FURNACE", "/ui/furnace_2x.png")
RegisterSprite("MCFF_UI_CHEST", "/ui/chest_2x.png")
-- 方块选中框：128x128 白色描边、中心透明的贴图。
-- 世界控件按格子尺寸缩放，框宽跟着缩小，不用再手算线条坐标。
RegisterSprite("MCF_SELECTION_BORDER", "/ui/block/selection_border.png")
-- 矿物贴图：文件名 -> 精灵名，注册名必须和 blocks/registry 里的一致
local ORE_SPRITES = {
    { "MCF_ORE_COAL", "/ui/block/Ore/coal_ore.png" },
    { "MCF_ORE_COPPER", "/ui/block/Ore/copper_ore.png" },
    { "MCF_ORE_IRON", "/ui/block/Ore/iron_ore.png" },
    { "MCF_ORE_GOLD", "/ui/block/Ore/gold_ore.png" },
    { "MCF_ORE_REDSTONE", "/ui/block/Ore/redstone_ore.png" },
    { "MCF_ORE_LAPIS", "/ui/block/Ore/lapis_ore.png" },
    { "MCF_ORE_DIAMOND", "/ui/block/Ore/diamond_ore.png" },
    { "MCF_ORE_EMERALD", "/ui/block/Ore/emerald_ore.png" },
    { "MCF_ORE_DEEPSLATE_COAL", "/ui/block/Ore/deepslate_coal_ore.png" },
    { "MCF_ORE_DEEPSLATE_COPPER", "/ui/block/Ore/deepslate_copper_ore.png" },
    { "MCF_ORE_DEEPSLATE_IRON", "/ui/block/Ore/deepslate_iron_ore.png" },
    { "MCF_ORE_DEEPSLATE_GOLD", "/ui/block/Ore/deepslate_gold_ore.png" },
    { "MCF_ORE_DEEPSLATE_REDSTONE", "/ui/block/Ore/deepslate_redstone_ore.png" },
    { "MCF_ORE_DEEPSLATE_LAPIS", "/ui/block/Ore/deepslate_lapis_ore.png" },
    { "MCF_ORE_DEEPSLATE_DIAMOND", "/ui/block/Ore/deepslate_diamond_ore.png" },
    { "MCF_ORE_DEEPSLATE_EMERALD", "/ui/block/Ore/deepslate_emerald_ore.png" },
    { "MCF_ORE_ANCIENT_DEBRIS", "/ui/block/Ore/ancient_debris.png" },
}
for _, entry in ipairs(ORE_SPRITES) do
    RegisterSprite(entry[1], entry[2])
end
-- 挖掘裂纹：10 个阶段，名字必须是 MCF_DESTROY_0 ~ MCF_DESTROY_9
-- （blocks/mining.lua 按进度算阶段号，再拼这个名字）
for stage = 0, 9 do
    RegisterSprite("MCF_DESTROY_" .. stage, "/ui/block/destroy/destroy_stage_" .. stage .. ".png")
end
-- 水 / 岩浆：静态贴图，每套只保留第 0 帧（静态流体 + 流动态基准名）。
local FLUID_STRIPS = {
    { "MCF_BLOCK_WATER", "/ui/block/water/water_still" },
    { "MCF_BLOCK_WATER_FLOW", "/ui/block/water/water_flow" },
    { "MCF_BLOCK_LAVA", "/ui/block/lava/lava_still" },
    { "MCF_BLOCK_LAVA_FLOW", "/ui/block/lava/lava_flow" },
}
for _, strip in ipairs(FLUID_STRIPS) do
    RegisterSprite(strip[1], strip[2] .. "_00.png")
end
-- 厚度档：平淌距离每多 1 格降一档（越远越薄，同目录下的 _t<N>.png）。
-- 精灵名沿用基准名的 _T<N> 后缀。
local FLOW_THICK = { 1, 2, 3, 4, 5, 6, 7, 8 }
local STILL_STRIPS = {
    { "MCF_BLOCK_WATER", "/ui/block/water/water_still" },
    { "MCF_BLOCK_LAVA", "/ui/block/lava/lava_still" },
}
for _, strip in ipairs(STILL_STRIPS) do
    for _, level in ipairs(FLOW_THICK) do
        RegisterSprite(string.format("%s_T%d", strip[1], level),
            string.format("%s_t%d.png", strip[2], level))
    end
end
-- 加载界面：全屏泥土背景 + 进度条底槽 / 进度
RegisterSprite("MCF_UI_DIRT_BG", "/ui/Dirt_background.png")
RegisterSprite("MCF_UI_BAR_BG", "/ui/bar/green_background.png")
RegisterSprite("MCF_UI_BAR_FG", "/ui/bar/green_progress.png")
-- 起床战争经验条：102x5 原版像素条按 4 倍重采样成 728x20，
-- 显示时缩到 快捷栏宽 x 10（默认 364x10），每个源像素正好 3.5 屏像素，硬边不糊。
-- 不能用上面的 MCF_UI_BAR_*：那是 1092x30 的加载条，横向压到 364 会拉变形。
-- 两张图同源：xp_track 用底槽素材，xp_fill 是它的内芯三行（描边行透明）。
RegisterSprite("MCF_UI_XP_TRACK", "/ui/bar/xp_track.png")
RegisterSprite("MCF_UI_XP_FILL", "/ui/bar/xp_fill.png")
-- 物品贴图（_MCF_items 用）
local ITEM_SPRITES = {
    "coal", "charcoal", "iron_ingot", "gold_ingot", "copper_ingot",
    "diamond", "emerald", "lapis_lazuli", "redstone",
    "netherite_scrap", "totem_of_undying",
-- 矿石的原产物（挖矿掉这些，熔炉再烧成锭）
    "raw_iron", "raw_copper", "raw_gold",
    "iron_nugget", "gold_nugget",
-- 桶（右键收集水 / 岩浆）；奶桶由牛挤奶获得
    "bucket", "water_bucket", "lava_bucket", "milk_bucket",
-- 鸡蛋（鸡下蛋掉落）
    "egg",
-- 投掷物 / 点火具（末影珍珠 / 火焰弹 / 打火石）
    "ender_pearl", "fire_charge", "flint_and_steel",
-- 击退棒（烈焰棒贴图）与其素材原图
    "blaze_rod", "blaze_powder",
-- 击退棒的物品图标与 blaze_rod 同一张图，只是按物品自己的名字登记
    "knockback_stick",
-- 火药（需求）：ui/item/gunpowder.png，16x16 原图最近邻居 8 倍放大
    "gunpowder",
-- V0.7.6：钓鱼竿 / 重锤 / 风弹 + 材料链（线 / 旋风棒 / 沉重核心）
    "fishing_rod", "mace", "wind_charge",
    "string", "breeze_rod", "heavy_core",
-- 自然结构战利品：骨头 / 腐肉 / 马铃薯
    "bone", "rotten_flesh", "potato",
-- 哭泣的黑曜石（下界 / 末地拓展注册方块，核心统一登记物品图标）
    "crying_obsidian",
-- 经验球（矿物掉落实体，物品配置里 sprite 写的就是这个名字）
    "experience_orb",
-- 普通书（附魔书另由 _MCF_enchant 按词条登记 MCF_ICON_BOOK_<词条>）
    "book",
-- 火把：平面物品图标，不参与等距方块图标
    "torch",
-- 梯子：平面物品图标（世界贴图另走 MCF_BLOCK_LADDER）
    "ladder",
-- 皮革 / 下界砖：平面材料图标
    "leather", "nether_brick",
-- 末影之眼：末地传送门框架镶嵌所需的物品图标
    "ender_eye",
}
for i = 1, #ITEM_SPRITES do
    local itemName = ITEM_SPRITES[i]
    RegisterSprite("MCF_ICON_" .. string.upper(itemName),
        "/ui/item/" .. itemName .. ".png")
end
-- 木棍 / 下界合金锭 / 工具 / 护具
local GEAR_SPRITES = {
    "stick", "netherite_ingot",
-- 工具：6 个等级 × 3 种（木 / 铜 / 铁 / 金 / 钻石 / 下界合金）
    "wooden_pickaxe", "wooden_axe", "wooden_shovel",
    "stone_pickaxe", "stone_axe", "stone_shovel",  -- 石工具图标精灵
    "copper_pickaxe", "copper_axe", "copper_shovel",
    "iron_pickaxe", "iron_axe", "iron_shovel",
    "golden_pickaxe", "golden_axe", "golden_shovel",
    "diamond_pickaxe", "diamond_axe", "diamond_shovel",
    "netherite_pickaxe", "netherite_axe", "netherite_shovel",
-- 锄头：7 种材质
    "wooden_hoe", "stone_hoe", "copper_hoe", "iron_hoe",
    "golden_hoe", "diamond_hoe", "netherite_hoe",
-- 护具：6 种材质 × 4 件
    "copper_helmet", "copper_chestplate", "copper_leggings", "copper_boots",
    "chainmail_helmet", "chainmail_chestplate", "chainmail_leggings", "chainmail_boots",
    "iron_helmet", "iron_chestplate", "iron_leggings", "iron_boots",
    "golden_helmet", "golden_chestplate", "golden_leggings", "golden_boots",
    "diamond_helmet", "diamond_chestplate", "diamond_leggings", "diamond_boots",
    "netherite_helmet", "netherite_chestplate", "netherite_leggings", "netherite_boots",
-- 武器（剑）7 种材质
    "wooden_sword", "stone_sword", "copper_sword", "iron_sword",
    "golden_sword", "diamond_sword", "netherite_sword",
-- 长矛 7 种材质（弩的图标在下面的 EXTRA_V073 里，路径与物品名不同）
    "wooden_spear", "stone_spear", "copper_spear", "iron_spear",
    "golden_spear", "diamond_spear", "netherite_spear",
-- 弓与箭
    "bow", "arrow", "shield",
-- 三叉戟：物品定义已从 _MCF_enchant 挪回核心模组（没装拓展也要能在 JEI / 背包
-- 里看到），图标跟着一起放核心：ui/item/trident.png（原图取自附魔拓展，128x128）。
    "trident",
-- 食物：生食 / 熟食 / 作物 / 汤，与 config.lua 的 FOODS 表一一对应
-- 饱食度系统（_MCF_players/player/vitals.lua）不在这里查名字，
-- 它只看物品定义的 food / heal 字段；这里只管图标。
    "beef", "porkchop", "chicken", "mutton", "rabbit",
    "cod", "salmon", "tropical_fish", "pufferfish",
    "cooked_beef", "cooked_porkchop", "cooked_chicken", "cooked_mutton",
    "cooked_rabbit", "cooked_cod", "cooked_salmon",
    "apple", "bread", "carrot", "baked_potato", "poisonous_potato",
    "beetroot", "sweet_berries", "glow_berries", "melon_slice", "wheat",
    "beetroot_soup", "rabbit_stew", "suspicious_stew", "mushroom_stew",
    "cookie", "pumpkin_pie", "dried_kelp",
    "spider_eye", "chorus_fruit",
    "honey_bottle", "golden_carrot", "golden_apple",
}
local gearCount = 0
for i = 1, #GEAR_SPRITES do
    local name = GEAR_SPRITES[i]
    if RegisterSprite("MCF_ICON_" .. string.upper(name),
        "/ui/item/" .. name .. ".png") then
        gearCount = gearCount + 1
    end
end
DbLog("MCF: gear icons " .. gearCount .. "/" .. #GEAR_SPRITES)
-- 药水与酿造材料图标：物品 id 与 ui/item 下的贴图同名
-- 药水两族共用同一张色表，精灵名 = MCF_ICON_<大写 id>
local POTION_SLUGS = {
    "swiftness", "slowness", "jump_boost", "strength", "instant_health",
    "instant_damage", "poison", "regeneration", "fire_resistance",
    "water_breathing", "night_vision", "invisibility", "weakness",
    "slow_falling", "turtle_i", "turtle_ii",
}
local POTION_FORMS = { "potion_", "splash_potion_" }
-- 升级 / 延长版药水：与 config_potions.lua 的变体表逐条对应。
-- 迟缓 II 档照原版叫 slowness_iv；神龟延长版接在 turtle_i 上（turtle_long）。
local POTION_VARIANT_SLUGS = {
    "swiftness_ii", "swiftness_long",
    "jump_boost_ii", "jump_boost_long",
    "strength_ii", "strength_long",
    "poison_ii", "poison_long",
    "regeneration_ii", "regeneration_long",
    "slowness_iv", "slowness_long",
    "turtle_long",
    "instant_health_ii", "instant_damage_ii",
    "fire_resistance_long", "water_breathing_long",
    "night_vision_long", "invisibility_long", "slow_falling_long",
}
-- 非药水的酿造相关物品（材料 / 水瓶）
-- ★ 这里只放**纯物品**。沙子 / 玻璃 / 酿造台是方块，方块物品图标走下面的
--   ICON_BLOCKS（ui/block/icon/*.png 的等距小方块）。两边都登记会撞同名，
--   引擎取先插入的那条平铺纹理，物品栏就显示成一张 128x128 的贴图。
-- ★ 只放上面两张表没登记过的条目：spider_eye / pufferfish / golden_carrot 在
--   GEAR_SPRITES（食物）、breeze_rod 在 ITEM_SPRITES，贴图路径同为 /ui/item/<id>.png。
--   重复登记会让引擎刷 "duplicate sprite name" 警告，后登的那条也不会生效。
local POTION_MATERIALS = {
    "nether_wart", "glowstone_dust", "fermented_spider_eye", "ghast_tear",
    "sugar", "magma_cream", "glistering_melon_slice", "rabbit_foot",
    "phantom_membrane", "turtle_shell", "water_bottle",
    "glass_bottle",
-- 冰不在这里（见下），粘液球在
    "wither_rose", "slime_ball",
}
-- ★ ice 不在这里：它是**方块**，物品图标要走 ICON_BLOCKS 那条等距立方体路线。
--   放在这里会先注册 MCF_ICON_ICE -> /ui/item/ice.png（平铺面图），
--   而引擎对同名精灵只认第一次注册，后面 ICON_BLOCKS 的等距图标就永远盖不上，
--   物品栏里显示成一张平的蓝色方块图。sand / glass 当初就是踩的这个坑。
local potionSprites = {}
do
    local i, f
    for i = 1, #POTION_SLUGS do
        for f = 1, #POTION_FORMS do
            potionSprites[#potionSprites + 1] = POTION_FORMS[f] .. POTION_SLUGS[i]
        end
    end
    for i = 1, #POTION_VARIANT_SLUGS do
        for f = 1, #POTION_FORMS do
            potionSprites[#potionSprites + 1] = POTION_FORMS[f] .. POTION_VARIANT_SLUGS[i]
        end
    end
    for i = 1, #POTION_MATERIALS do
        potionSprites[#potionSprites + 1] = POTION_MATERIALS[i]
    end
end
local potionIconCount = 0
for i = 1, #potionSprites do
    local id = potionSprites[i]
    if RegisterSprite("MCF_ICON_" .. string.upper(id), "/ui/item/" .. id .. ".png") then
        potionIconCount = potionIconCount + 1
    end
end
DbLog("MCF: potion icons " .. potionIconCount .. "/" .. #potionSprites)
-- V0.7.3 新增：弩 / 附魔金苹果的图标路径与物品名不一致，单独登记
-- 附魔金苹果图标指向动画首帧（effects/media/enchanted_golden_apple_0.png）——
-- 手持动画与图标统一用同一份帧序列资产（gen_enchanted_apple_anim.py 生成）
local EXTRA_V073 = {
    { "MCF_ICON_CROSSBOW", "/ui/item/crossbow_standby.png" },
    { "MCF_ICON_ENCHANTED_GOLDEN_APPLE", "/effects/media/enchanted_golden_apple_0.png" },
}
-- 弩的装填阶段 / 已装填 icon（hotbar 按蓄力阶段换图用，素材与物品同名但
-- 物品名本身没注册成 sprite —— 只注册了 standby 的 MCF_ICON_CROSSBOW）
local EXTRA_CROSSBOW_STAGES = {
    { "MCF_ICON_CROSSBOW_PULLING_0", "/ui/item/crossbow_pulling_0.png" },
    { "MCF_ICON_CROSSBOW_PULLING_1", "/ui/item/crossbow_pulling_1.png" },
    { "MCF_ICON_CROSSBOW_PULLING_2", "/ui/item/crossbow_pulling_2.png" },
    { "MCF_ICON_CROSSBOW_ARROW", "/ui/item/crossbow_arrow.png" },
}
for i = 1, #EXTRA_CROSSBOW_STAGES do
    RegisterSprite(EXTRA_CROSSBOW_STAGES[i][1], EXTRA_CROSSBOW_STAGES[i][2])
end
for i = 1, #EXTRA_V073 do
    RegisterSprite(EXTRA_V073[i][1], EXTRA_V073[i][2])
end
-- 不死图腾触发动画：60 帧序列（256x256 png，带透明通道）
-- 精灵名规则与 config/totemanim.lua 的 spritePrefix + 三位补零序号一致
local totemAnimCount, totemAnimWant = 0, 0
do
    local animCfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        animCfg = MCFActors.Settings.TotemAnim
    end
    local prefix = "MCF_FX_TOTEM_"
    local first, last = 1, 60
    if type(animCfg) == "table" then
        if type(animCfg.spritePrefix) == "string" and animCfg.spritePrefix ~= "" then
            prefix = animCfg.spritePrefix
        end
        local f = tonumber(animCfg.first)
        local l = tonumber(animCfg.last)
        if f ~= nil and f >= 1 then first = math.floor(f) end
        if l ~= nil and l >= first then last = math.floor(l) end
    end
    for index = first, last do
        totemAnimWant = totemAnimWant + 1
        if RegisterSprite(string.format("%s%03d", prefix, index),
            string.format("/ui/totem_undying/frame_%03d.png", index)) then
            totemAnimCount = totemAnimCount + 1
        end
    end
end
DbLog("MCF: totem animation frames " .. totemAnimCount .. "/" .. totemAnimWant)
-- 物品栏图标：等距（isometric）小方块预览
local ICON_BLOCKS = {
-- 基础方块
    "dirt", "stone", "deepslate_top", "deepslate", "bedrock",
-- 原石
    "cobblestone", "cobbled_deepslate", "mossy_cobblestone", "obsidian",
-- 末地石（起床战争商店方块）
    "end_stone",
-- 木板
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks",
    "acacia_planks", "dark_oak_planks", "cherry_planks",
-- 矿物压缩块
    "iron_block", "gold_block", "copper_block", "coal_block",
    "diamond_block", "emerald_block", "lapis_block", "redstone_block",
    "netherite_block", "ancient_debris",
-- 功能方块
    "crafting_table", "furnace", "chest", "ender_chest",
-- 兑换箱（起床战争村民商店：只能手持右键兑换成经验；
-- 图标 = 箱子 + 阶位色宝石，见 ui/block/icon/chest_*.png）
    "chest_iron", "chest_gold", "chest_diamond", "chest_emerald",
-- 爆炸类：TNT（等距图标 + 世界贴图两张都要）
    "tnt",
-- 酿造相关：沙子 / 玻璃 / 蜘蛛网 / 黏液块 / 酿造台
-- 这五个之前只登记了世界贴图或物品定义，物品栏图标一直缺
-- （装载期会刷 "Error: loading texture MCF_ICON_COBWEB.jpg"）
    "sand", "glass", "cobweb", "slime_block", "brewing_stand",
-- 冰：可放置方块，物品图标要等距立方体
    "ice", "pumpkin", "melon", "jack_o_lantern",
-- 主世界地牢 / 末地传送门 / 龙蛋的等距方块图标（核心始终登记）
    "dragon_egg", "end_portal_frame", "end_portal_frame_eye",
-- 浅层矿
    "coal_ore", "copper_ore", "iron_ore", "gold_ore",
    "redstone_ore", "lapis_ore", "diamond_ore", "emerald_ore",
-- 深层矿
    "deepslate_coal_ore", "deepslate_copper_ore", "deepslate_iron_ore",
    "deepslate_gold_ore", "deepslate_redstone_ore", "deepslate_lapis_ore",
    "deepslate_diamond_ore", "deepslate_emerald_ore",
}
-- 群系：草 / 原木 / 树叶 / 树苗
local BIOME_ICON = { "acacia", "birch", "cherry", "dark_oak", "jungle", "oak", "spruce" }
local BIOME_KINDS = { "grass", "log", "leaves", "sapling" }
for i = 1, #BIOME_ICON do
    for k = 1, #BIOME_KINDS do
        ICON_BLOCKS[#ICON_BLOCKS + 1] =
            "biomes_" .. BIOME_ICON[i] .. "_" .. BIOME_KINDS[k]
    end
end
-- 16 色混凝土：等距物品图标（世界贴图登记见下方 MCF_BLOCK_*_CONCRETE）
local CONCRETE_COLORS = { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black" }
for i = 1, #CONCRETE_COLORS do
    ICON_BLOCKS[#ICON_BLOCKS + 1] = CONCRETE_COLORS[i] .. "_concrete"
end
local iconCount = 0
for i = 1, #ICON_BLOCKS do
    local name = ICON_BLOCKS[i]
    if RegisterSprite("MCF_ICON_" .. string.upper(name),
        "/ui/block/icon/" .. name .. ".png") then
        iconCount = iconCount + 1
    end
end
DbLog("MCF: item icons " .. iconCount .. "/" .. #ICON_BLOCKS)
-- JEI（右侧物品列表 + 配方书）界面贴图，按 2 倍放大，与背包 / 功能方块界面缩放一致。
-- 选中的格子框统一走背包的 MCFP_HOVER_* 精灵，这里只注册 JEI 专用图。
-- 只登记**磁盘上真的存在、且真被代码用到**的那几张：以前这里还挂着
-- panel/craft_bg/furnace_bg/btn/btn_hl 五条，对应的 png 从来没生成过，装载期就会刷出
-- 五条 "Error: loading texture mods/_mcf/ui/jei/panel_2x.jpg"（引擎找不到文件会退到
-- .jpg 再试一次然后报错）。那五个名字在 Lua 侧一个引用都没有 —— JEI 面板底色走
-- MCFP_TIP_SOLID 纯色块、格子底走 MCFP_JEI_SLOT。以后要加面板美术：先出图，再登记。
local JEI_SPRITES = {
    { "MCFP_JEI_SLOT", "/ui/jei/slot_2x.png" },
    { "MCFP_JEI_SLOT_HL", "/ui/jei/slot_hl_2x.png" },
-- 熔炼布局中央的火苗（单簇）。不要拿 ui/nei/icons/flame.png：那张是 28x28 的三帧
-- 并排动画条，当单格图标会显示成"一排小火苗"。这张由 tools/gen_jei_flame.py 生成。
    { "MCFP_JEI_FLAME", "/ui/jei/flame_2x.png" },
    { "MCFP_JEI_SHADE_TEX", "/ui/jei/shade.png" },
}
local jeiCount = 0
for i = 1, #JEI_SPRITES do
    if RegisterSprite(JEI_SPRITES[i][1], JEI_SPRITES[i][2]) then
        jeiCount = jeiCount + 1
    end
end
DbLog("MCF: jei sprites " .. jeiCount .. "/" .. #JEI_SPRITES)
-- 村民交易面板：成本 -> 成品的箭头（原版 trade_arrow 8 倍最近邻放大，80x72）
local TRADE_SPRITES = {
    { "MCFP_VTRADE_ARROW", "/ui/villager/arrow.png" },
    { "MCFP_VTRADE_ARROW_OUT", "/ui/villager/arrow_out.png" },
}
local tradeCount = 0
for i = 1, #TRADE_SPRITES do
    if RegisterSprite(TRADE_SPRITES[i][1], TRADE_SPRITES[i][2]) then
        tradeCount = tradeCount + 1
    end
end
DbLog("MCF: trade sprites " .. tradeCount .. "/" .. #TRADE_SPRITES)
-- NEI 界面贴图：tools/gen_nei_textures.py 把资源包里的原子贴图切成九宫格九片，
-- 再由 scripts/player/ui/08_ui_parts.lua 在运行时拼成面板。
-- 清单真源是 ui/nei/manifest.lua（生成产物，别手改）：这里只照着它逐条注册，
-- 所以换一套素材只要重跑生成器，Lua 侧一行都不用动。
do
-- 引擎的 dofile 只执行、不返回 chunk 的返回值，所以清单内容读全局
-- MCF_NEI_MANIFEST（manifest.lua 自己写进去的），return 值只作兜底。
-- 这里在装载期跑，dofile 合法；换成运行期调用会被引擎拒绝。
    local okLoad, ret = pcall(MCF_SID.Load, "ui/nei/manifest.lua")
    local manifest = MCF_NEI_MANIFEST
    if type(manifest) ~= "table" then manifest = ret end
    if type(manifest) ~= "table" then
        DbLog("MCF: nei manifest missing (run tools/gen_nei_textures.py)"
            .. (okLoad and "" or (" | " .. tostring(ret))))
    else
        local neiCount = 0
        local neiWant = 0
        local neiParts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" }
        local slices = manifest.slices or {}
        for name, part in pairs(slices) do
            for i = 1, #neiParts do
                local spriteName = part[neiParts[i]]
                if type(spriteName) == "string" then
                    neiWant = neiWant + 1
                    if RegisterSprite(spriteName, "/ui/nei/slices/" .. name .. "/" ..
                        neiParts[i] .. ".png") then
                        neiCount = neiCount + 1
                    end
                end
            end
        end
        local fixed = manifest.fixed or {}
        for name, item in pairs(fixed) do
            if type(item.sprite) == "string" then
                neiWant = neiWant + 1
                if RegisterSprite(item.sprite, "/ui/nei/fixed/" .. name .. ".png") then
                    neiCount = neiCount + 1
                end
            end
        end
        local icons = manifest.icons or {}
        for name, item in pairs(icons) do
            if type(item.sprite) == "string" then
                neiWant = neiWant + 1
                if RegisterSprite(item.sprite, "/ui/nei/icons/" .. name .. ".png") then
                    neiCount = neiCount + 1
                end
            end
        end
        DbLog("MCF: nei sprites " .. neiCount .. "/" .. neiWant)
    end
end
-- 床方块：16 色 × 头/脚 × 2 个朝向 = 64 张
-- 贴图由 docs/tools/gen_bed_textures.py 用最近邻放大 8 倍生成（16→128）：
-- 床头（床头在东）<color>_bed_head.png <- block/<color>_bed_head_east.png
-- 床尾（床尾在西）<color>_bed_foot.png <- block/<color>_bed_foot_east.png
-- 床头（床头在西）<color>_bed_head_west.png <- block/<color>_bed_head_west.png
-- 床尾（床尾在东）<color>_bed_foot_west.png <- block/<color>_bed_foot_west.png
-- 两个朝向各一组：放床时按玩家朝向选组（scripts/blocks/bed.lua），
-- 这样朝左朝右摆，两格拼起来都是"外侧有腿、枕头朝外"的完整床。
-- 取侧视而不是俯视的 *_up：Forts 是侧面视角，俯视图在格子里看不出是一张床。
-- 精灵名规则必须和 blocks/registry.lua 的方块名一一对应：
-- MCF_BLOCK_BED_<COLOR>_<HEAD|FOOT> <-> <color>_bed_<head|foot>
-- MCF_BLOCK_BED_<COLOR>_<HEAD|FOOT>_WEST <-> <color>_bed_<head|foot>_west
local BED_COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
-- 形态：{ 部件, 精灵名后缀, 文件名后缀 }
-- 文件名后缀只区分朝向：默认组就是 <color>_bed_<head|foot>.png，
-- 镜像组是 <color>_bed_<head|foot>_west.png（**没有** _east 文件，
-- 引擎找不到 .png 会退到 .jpg 再报 "loading texture ..._east.jpg"）。
local BED_BLOCK_SHAPES = {
    { "head", "", "" },
    { "foot", "", "" },
    { "head", "_WEST", "_west" },
    { "foot", "_WEST", "_west" },
}
local bedBlockCount, bedBlockWant = 0, 0
for i = 1, #BED_COLORS do
    local color = BED_COLORS[i]
    for _, shape in ipairs(BED_BLOCK_SHAPES) do
        local kind, nameSuffix = shape[1], shape[2]
        bedBlockWant = bedBlockWant + 1
        if RegisterSprite("MCF_BLOCK_BED_" .. string.upper(color) .. "_" .. string.upper(kind) .. nameSuffix,
            "/ui/block/bed/" .. color .. "_bed_" .. kind .. shape[3] .. ".png") then
            bedBlockCount = bedBlockCount + 1
        end
    end
end
DbLog("MCF: bed block sprites " .. bedBlockCount .. "/" .. bedBlockWant)
-- 床物品（<color>_bed）自己的图标：一张完整的床，128×128 平铺。
-- 素材 = Minecraft Wiki 的 Invicon_<Color>_Bed.png（32×32 等距整床），
-- 由 docs/tools/gen_bed_textures.py 最近邻放大 4 倍生成到 ui/item/。
-- 物品栏走 blockIcon 优先（见 hotbar / ui / workbench 的取图逻辑），
-- 所以这里注册的就是快捷栏 / 背包 / 工作台 / 掉落物上看到的那张图；
-- 旧的 MCF_ICON_<COLOR>_BED_HEAD|FOOT（半张床的等距方块预览）已整体删除：
-- 代码里没有任何引用（物品改用整床图标），注册只会让引擎加载不存在的
-- ui/block/icon/<color>_bed_*.png，每次开局刷 32 条 "Error: loading texture"。
local bedItemIconCount = 0
for i = 1, #BED_COLORS do
    local color = BED_COLORS[i]
    if RegisterSprite("MCF_ICON_" .. string.upper(color) .. "_BED",
        "/ui/item/" .. color .. "_bed.png") then
        bedItemIconCount = bedItemIconCount + 1
    end
end
DbLog("MCF: bed item icons (whole bed) " .. bedItemIconCount .. "/" .. #BED_COLORS)
-- 投票界面：九宫格切片 + 缩略图
-- 清单来自 ui/vote/manifest.lua（生成器产物），与 db 阶段的 NEI 清单同一套
-- "载入期只读一次、运行期不再 dofile"的约定。
do
    local okLoad, ret = pcall(MCF_SID.Load, "ui/vote/manifest.lua")
    local manifest = MCF_UI_MANIFEST
    if type(manifest) ~= "table" then manifest = ret end
    if type(manifest) ~= "table" then
        DbLog("MCF: vote manifest missing (run docs/plans/tools/gen_vote_ui_textures.py)"
            .. (okLoad and "" or (" | " .. tostring(ret))))
    else
        -- manifest 里每一片的 parts 是**数组**（{ "tl", "t", ... }），
        -- 结果一条切片都没登记（实机日志 "vote ui sprites 0/0"）。
        local voteCount, voteWant = 0, 0
        local slices = manifest.slices or {}
        for name, part in pairs(slices) do
            local present = part.parts or {}
            for i = 1, #present do
                local key = present[i]
                if type(key) == "string" and key ~= "" then
                    voteWant = voteWant + 1
                    if RegisterSprite("MCFV_" .. string.upper(name) .. "_" .. string.upper(key),
                        "/ui/vote/slices/" .. name .. "/" .. key .. ".png") then
                        voteCount = voteCount + 1
                    end
                end
            end
        end
        DbLog("MCF: vote ui sprites " .. voteCount .. "/" .. voteWant)
    end
end
-- 投票缩略图：模式卡 / 分组标题 / 选项卡片
-- 名字规则必须与 config/mode.lua 的 thumb 字段逐字一致（MCFV_THUMB_<ID>）。
local VOTE_THUMBS = {
    "mode_survival", "mode_hunger", "mode_bedwars",
    "group_terrain", "group_protect", "group_respawn", "group_drop", "group_zone",
    "group_chestdensity",
    "group_chestitemcount",
-- 空间遮罩组（生存对抗详情投票第 5 组）
    "group_mask",
    "opt_map", "opt_wave_small", "opt_wave_large", "opt_wave_extreme",
    "opt_hunger_hills", "opt_skyisland",
    "opt_p0", "opt_p5", "opt_p10", "opt_p15", "opt_p30",
    "opt_r30", "opt_r60", "opt_r120", "opt_r180", "opt_r300", "opt_r600",
    "opt_drop_all", "opt_drop_half", "opt_drop_none",
    "opt_zone_m1", "opt_zone_m5", "opt_zone_m10",
    "opt_zone_m15", "opt_zone_m20", "opt_zone_m25",
    "opt_cd_low", "opt_cd_mid", "opt_cd_high", "opt_cd_max", "opt_cd_ultra",
    "opt_ci_low", "opt_ci_mid", "opt_ci_high", "opt_ci_max", "opt_ci_ultra",
-- 空间遮罩的两个选项（开启 = 实心岩壁，关闭 = 透明可见）
    "opt_mask_on", "opt_mask_off",
-- 连锁破坏：开 = 铁镐（同 item 图标口径），关 = 铁镐加红斜杠（独立图标）
    "opt_chain_on", "opt_chain_off", "group_chain",
-- 起床战争：岛屿数量 / 死亡经验 / 空岛大小 独立缩略图
    "group_islands",
    "opt_islands_5", "opt_islands_7", "opt_islands_9", "opt_islands_11", "opt_islands_13", "opt_islands_15",
    "group_deathexp", "opt_de_keep", "opt_de_half", "opt_de_all",
    "group_islandsize", "opt_size_medium", "opt_size_small", "opt_size_large",
-- 血月筑城（模式 4 号卡封面 + 6 组详情 + 19 个选项缩略图）
    "mode_bloodmoon",
    "group_formation", "group_waves", "group_bloodmoon", "group_prep", "group_world", "group_difficulty",
    "opt_coop", "opt_versus",
    "opt_w10", "opt_w12", "opt_wendless",
    "opt_bm3", "opt_bm5", "opt_bm8",
    "opt_prep2", "opt_prep3", "opt_prep5",
    "opt_world_random", "opt_world_classic", "opt_world_chaos",
    "opt_diff_easy", "opt_diff_normal", "opt_diff_hard", "opt_diff_extreme", "opt_diff_doom",
}
local thumbCount = 0
for i = 1, #VOTE_THUMBS do
    if RegisterSprite("MCFV_THUMB_" .. string.upper(VOTE_THUMBS[i]),
        "/ui/vote/thumb/" .. VOTE_THUMBS[i] .. ".png") then
        thumbCount = thumbCount + 1
    end
end
DbLog("MCF: vote thumbs " .. thumbCount .. "/" .. #VOTE_THUMBS)
-- 加载 / 投票界面背后的全屏泥土底（盖住游戏原本的画面）
if RegisterSprite("MCFV_DIRT_BG", "/ui/vote/dirt_bg.png") then
    DbLog("MCF: dirt backdrop registered")
else
    DbLog("MCF: dirt backdrop MISSING (ui/vote/dirt_bg.png)")
end
-- 起床战争新增资源：16 色羊毛 / 剪刀 / 村民 / 经验球
-- 贴图来源 C:/Users/xm/Desktop/textures，已拷进本模组 ui 目录。
-- ★ 方块贴图（MCF_BLOCK_*）用 128x128 的 16x16 逻辑像素最近邻放大图：
-- 和本模组其它方块贴图同一口径（世界里一格一格渲染靠它）。
-- ★ 物品图标（MCF_ICON_*）必须用 ui/block/icon/ 下的 64x64 **等距立方体**，
-- 和其它方块的物品图标一致；直接拿平铺图当图标的话，快捷栏里就是一块纯色方片。
do
    local WOOL_COLORS = {
        "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
        "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
    }
    local woolCount, woolIconCount = 0, 0
    for i = 1, #WOOL_COLORS do
        local color = WOOL_COLORS[i]
        local name = color .. "_wool"
        local flat = "/ui/block/" .. name .. ".png"
        local icon = "/ui/block/icon/" .. name .. ".png"
        if RegisterSprite("MCF_BLOCK_" .. string.upper(color) .. "_WOOL", flat) then
            woolCount = woolCount + 1
        end
        -- 物品栏 / 掉落物图标：mcf_api_GetBlockDrops 会自动取 MCF_ICON_<NAME>
        if RegisterSprite("MCF_ICON_" .. string.upper(color) .. "_WOOL", icon) then
            woolIconCount = woolIconCount + 1
        end
    end
    DbLog("MCF: wool sprites " .. woolCount .. "/" .. #WOOL_COLORS
        .. " icons " .. woolIconCount .. "/" .. #WOOL_COLORS)
    RegisterSprite("MCF_ICON_SHEARS", "/ui/item/shears.png")
    -- 村民已经不是单张精灵了（改成 effects/media/villager_*.png 的分段部件，
    -- 由 scripts/mobs/mobs.lua 用玩家同一套骨架拼出来），这里不再注册旧图。
end
-- 岛屿数量 / 死亡经验 / 空岛大小 / 连锁破坏缩略图已改为独立绘制文件，
-- 全部在 VOTE_THUMBS 里直接注册，不再走别名复用。
-- 酿造相关方块的世界贴图
RegisterSprite("MCF_BLOCK_COBWEB", "/ui/block/cobweb.png")
RegisterSprite("MCF_BLOCK_SLIME_BLOCK", "/ui/block/slime_block.png")
RegisterSprite("MCF_BLOCK_BREWING_STAND", "/ui/block/brewing_stand.png")
-- 梯子：可穿透的攀爬方块（世界贴图是整格梯子，物品图标走下面的 ITEM_SPRITES 平面图）
RegisterSprite("MCF_BLOCK_LADDER", "/ui/block/ladder.png")
RegisterSprite("MCF_BLOCK_PUMPKIN", "/ui/block/pumpkin.png")
RegisterSprite("MCF_BLOCK_JACK_O_LANTERN", "/ui/block/jack_o_lantern.png")
RegisterSprite("MCF_BLOCK_MELON", "/ui/block/melon.png")
-- 16 色混凝土：世界贴图（物品图标走上面 ICON_BLOCKS 的等距立方体）
for i = 1, #CONCRETE_COLORS do
    local colorName = CONCRETE_COLORS[i] -- 当前颜色名
    RegisterSprite("MCF_BLOCK_" .. string.upper(colorName) .. "_CONCRETE",
        "/ui/block/" .. colorName .. "_concrete.png")
end
-- 沙子 / 玻璃：药水材料，同时也是可放置方块
RegisterSprite("MCF_BLOCK_SAND", "/ui/block/sand.png")
RegisterSprite("MCF_BLOCK_GLASS", "/ui/block/glass.png")
-- 冰：可放置方块
RegisterSprite("MCF_BLOCK_ICE", "/ui/block/ice.png")
-- 酿造台界面（modules/potions/08_brew_ui.lua）
-- 底板 + 三组动画帧。帧数必须与 08_brew_ui.lua 的 ARROW_FRAMES / BUBBLE_FRAMES /
-- FLAME_FRAMES 以及 AI_WORK/gen_brew_ui.py 的常量逐字一致，
-- 否则动画会挑到不存在的精灵名（引擎会刷 loading texture 报错）。
RegisterSprite("MCFP_BREW_BG", "/ui/brew/brew_bg.png")
-- 三组动画：精灵名前缀 / 帧数 / 文件名前缀
-- 火焰的文件名是 brew_fuel_*（燃料条），精灵名前缀却是 FLAME，
-- 所以这里必须显式写文件名前缀，不能靠名字推导。
do
    local groups = {
        { "MCFP_BREW_ARROW", 17, "brew_arrow" },
        { "MCFP_BREW_BUBBLE", 9, "brew_bubble" },
        { "MCFP_BREW_FLAME", 17, "brew_fuel" },
    }
    local gi, fi
    for gi = 1, #groups do
        local base = groups[gi][1]
        local frames = groups[gi][2]
        local file = groups[gi][3]
        for fi = 0, frames - 1 do
            RegisterSprite(string.format("%s_%02d", base, fi),
                string.format("/ui/brew/%s_%02d.png", file, fi))
        end
    end
end
MCF_SID.Load("db/actors_sprites.lua")
