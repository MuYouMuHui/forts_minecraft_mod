-- config/villagers.lua —— 自然村民：职业交易表 / 补货 / 面板参数（纯数据）
MCFVillagerConfig = {
    Enabled = true,
--  衣服样式：村民的"衣服样式标记"，对应 config/villager_parts.lua 的 Styles 键
--  （7 种群系名）。留空 = 自动按生成点的群系取，
--  取不到（维度没声明群系）就按 seed 在全部样式里确定性挑一个。
--  写成具体名字则全村统一穿那一款。
    Style = nil,
    RestockFrames = 7500,   -- 单项缺货后的补货间隔：7500 帧 = 5 分钟（25 帧/秒）
    TradeReachCells = 3,    -- 玩家开面板 / 成交的最大距离（格）
    CloseExtraCells = 2,    -- 交易中走远多少格后自动关闭面板
    StatusHoldFrames = 120, -- 面板状态行停留帧数
    MaxNameLength = 20,     -- 标题里职业名的最大字符数
    OpenInventory = true,   -- 打开交易面板时同开背包（容器式交互，材料余量看得见）
--  购买调试日志：每次成交把"玩家 / 物品 / 数量 / 库存"写进文件。
--  只落盘不刷控制台（开日志时玩家在挖矿，控制台一刷就看不清战况）。
--  排查"东西没到手 / 价格不对"时把它改成 true。
--  写入位置：PurchaseLogFile 指定路径；留空 = 写进模组目录的 villager_buy.log。
--  模组目录只读或引擎没有 io 时自动退回 log.txt（内容一样，只是混在一起）。
    PurchaseDebugLog = false,
    PurchaseLogFile = nil,
--  交易随机生成：每只村民生成时按职业权重抽 6-15 条，生成后固定不再变
--  排布固定为"卖、卖、收"三连循环：'绿宝石买成品' 占三分之二，'材料换绿宝石' 占三分之一。
--  这样每页六条里是四条卖货 + 两条收购，翻页不会看到同一批材料反复出现。
    RandomTrades = {
        Enabled = true,     -- false = 用 Professions[].trades 的固定表
        min = 6,            -- 最少交易条数（对齐前下限）
        max = 15,           -- 最多交易条数（对齐前上限）
        alignMin = 6,       -- 实际条数在这个下限...
        alignMax = 12,      -- ...和上限之间按"每页卡片数"整页对齐
        minStock = 2,       -- 单条交易的最低库存
        maxStock = 12,      -- 单条交易的最高库存
        rareMin = 1,        -- 每只村民至少挂几件稀有品
        rareMax = 2,        -- 最多挂几件稀有品
    },
--  稀有成品池：任何职业都可能挂 1-2 件。价格走上面的 SellPrice 分档（都在最贵那两档），
--  库存固定走 RareStockRange（稀有品不该像面包一样一挂 12 件）。
    RareStockRange = { min = 1, max = 2 },
    RareSells = {
        { item = "totem_of_undying", count = 1 },
        { item = "golden_apple", count = 1 },
        { item = "enchanted_golden_apple", count = 1 },
        { item = "ender_pearl", count = 2 },
        { item = "diamond", count = 1 },
        { item = "netherite_scrap", count = 1 },
        { item = "mace", count = 1 },
        { item = "wind_charge", count = 4 },
        { item = "tnt", count = 4 },
        { item = "obsidian", count = 8 },
    },
--  交易面板几何：一张卡片 = 成本格 -> 箭头 -> 成品格 + 右侧三行文字
--  宽度 = padding*2 + cell*2 + arrowGap*2 + arrowWidth + textGap + textWidth
--  想更窄就调 textWidth（文字列是唯一富余的一列，200 能撑到 382 宽，152 收到 322）
    Panel = {
        side = "left",       -- 屏幕侧：left / right（面板贴这一侧的边缘）
        margin = 16,         -- 面板到屏幕边缘的留白
        y = 90,              -- 面板顶部（超出屏幕时自动上移夹回来）
        padding = 12,        -- 底板内边距
        titleHeight = 34,    -- 标题条高度（职业名 / 关闭按钮）
        footerHeight = 44,   -- 页脚高度（状态行 / 页码 / 操作提示）
        cell = 48,           -- 格子边长（与商店 6x6 面板同尺寸）
        icon = 40,           -- 物品图标边长（居中压在格子底上）
        arrowWidth = 32,     -- 成本格与成品格之间的箭头宽（贴图 80x72，按比例缩）
        arrowGap = 5,        -- 箭头左右的留白
        textGap = 8,         -- 成品格到文字块的间距
        textWidth = 152,     -- 文字块宽：按最坏情况量出来是 151px（9 字名字 + "不足 999/999"）
--  ★ 面板宽度不随语言变：以前这里按语言给宽（英文 206 / 俄文 300），
--  面板整块被撑宽、和背包叠在一起还挤掉页脚。现在一律用 textWidth，
--  各语言靠语言表把文案写短 + 渲染时按实测宽度截断来收进这一列。
        cardGap = 8,         -- 卡片之间的竖直间距
        pageSize = 6,        -- 每页卡片数（也是面板固定行数）
        titleLineHeight = 20,-- 标题行高
        textLineHeight = 19,-- 卡片内三行文字的行高（中文 12px 字体需要 19 才不挤）
        footerLineHeight = 18, -- 页脚行高
        zBase = 14,          -- 底板层（描边 / 格子 / 图标 / 文字依次 +1）
        slotSprite = "MCFP_JEI_SLOT",
        slotTint = { 176, 180, 192, 255 },
        arrowSprite = "MCFP_VTRADE_ARROW",
        arrowOutSprite = "MCFP_VTRADE_ARROW_OUT",
        bgColour = { 20, 22, 28, 238 },
        borderColour = { 72, 72, 84, 255 },
        textColour = { 232, 234, 240, 255 },
        dimColour = { 168, 172, 182, 255 },
        okColour = { 130, 220, 150, 255 },
        errColour = { 255, 96, 96, 255 },
        iconColour = { 255, 255, 255, 255 },   -- 图标原色（保持不变色缩放）
        iconDimColour = { 96, 96, 104, 255 },  -- 点不了的交易把图标压暗
    },
--  职业：皮肤 = characters.lua 里的 villager_<id>
--  pays  = 这个职业收的材料（成本池），数量按 SellCostRange 抽
--  sells = 这个职业卖的成品（成品池），价格按 BuyCostRange 抽
--  trades = 固定交易表：RandomTrades.Enabled = false 时改用它
--  物品名必须与 modules/items/config/config.lua 注册名逐字一致，否则图标空白
    BuyCostRange = { min = 1, max = 5 },   -- 用绿宝石买东西时的价格区间（未列在 SellPrice 里的物品）
    SellCostRange = { min = 4, max = 16 }, -- 拿材料换绿宝石时的数量区间
--  售卖价格分档：同档物品共用价格区间。不在这里的物品退回 BuyCostRange。
--  不分档的话钻石护腿和面包一个价，玩家会只挑值钱的买。
    SellPrice = {
        { min = 1, max = 2, items = {
            "stick", "string", "bone", "arrow", "fire_charge", "apple", "wheat",
            "beetroot", "melon_slice", "glow_berries",
            "cookie", "dried_kelp", "spider_eye",
        } },
        { min = 2, max = 3, items = {
            "bread", "baked_potato", "carrot", "potato", "sweet_berries", "rotten_flesh",
            "poisonous_potato", "tropical_fish", "pufferfish",
            "beef", "porkchop", "chicken", "mutton", "rabbit", "cod", "salmon",
            "cooked_beef", "cooked_chicken", "cooked_porkchop", "cooked_salmon",
            "cooked_mutton", "cooked_cod", "cooked_rabbit",
            "bucket", "shears", "fishing_rod", "crossbow",
        } },
        { min = 3, max = 5, items = {
            "mushroom_stew", "honey_bottle", "golden_carrot", "bow", "shield",
            "beetroot_soup", "rabbit_stew", "suspicious_stew", "pumpkin_pie",
            "chorus_fruit",
            "iron_helmet", "iron_chestplate", "iron_leggings", "iron_boots",
            "chainmail_chestplate", "iron_sword", "iron_pickaxe", "iron_axe",
            "iron_shovel", "iron_hoe", "iron_spear",
-- 药水 I 档：与铁装同档
            "potion_swiftness", "potion_slowness", "potion_jump_boost",
            "potion_strength", "potion_instant_health", "potion_instant_damage",
            "potion_poison", "potion_regeneration", "potion_fire_resistance",
            "potion_water_breathing", "potion_night_vision", "potion_invisibility",
            "potion_weakness", "potion_slow_falling",
            "potion_turtle_i", "potion_turtle_ii",
            "splash_potion_swiftness",
        } },
        { min = 4, max = 6, items = {
            "wind_charge", "ender_pearl", "diamond_helmet", "diamond_boots",
-- 药水 II 档 / 延长版：比 I 档贵一档
            "potion_swiftness_ii", "potion_swiftness_long",
            "potion_strength_ii", "potion_strength_long",
            "potion_regeneration_ii", "potion_regeneration_long",
            "potion_poison_ii", "potion_poison_long",
            "potion_turtle_long",
            "splash_potion_instant_health",
        } },
        { min = 6, max = 9, items = {
            "diamond_chestplate", "diamond_leggings", "diamond_pickaxe",
            "diamond_axe", "tnt", "diamond",
        } },
        { min = 8, max = 12, items = { "obsidian", "netherite_scrap", "mace" } },
        { min = 10, max = 12, items = { "golden_apple" } },
        { min = 13, max = 17, items = { "totem_of_undying", "enchanted_golden_apple" } },
    },
    Professions = {
        {
            id = "farmer",
            name_zh = "农夫",
            name_en = "Farmer",
            name_ru = "Фермер",
            pays = { "wheat", "carrot", "potato", "beetroot", "apple", "sweet_berries",
                "glow_berries", "melon_slice", "rotten_flesh" },
            sells = {
                { item = "bread", count = 4 }, { item = "baked_potato", count = 4 },
                { item = "golden_carrot", count = 2 }, { item = "apple", count = 3 },
                { item = "honey_bottle", count = 1 }, { item = "mushroom_stew", count = 1 },
                { item = "beetroot_soup", count = 1 }, { item = "cookie", count = 6 },
                { item = "pumpkin_pie", count = 2 }, { item = "melon_slice", count = 4 },
                { item = "rabbit_stew", count = 1 }, { item = "suspicious_stew", count = 1 },
                { item = "chorus_fruit", count = 2 }, { item = "poisonous_potato", count = 2 },
                { item = "cooked_beef", count = 2 }, { item = "cooked_chicken", count = 2 },
                { item = "cooked_porkchop", count = 2 }, { item = "cooked_salmon", count = 2 },
            },
            trades = {
                { cost = { item = "wheat", count = 10 }, give = { item = "emerald", count = 1 }, stock = 8 },
                { cost = { item = "potato", count = 8 }, give = { item = "emerald", count = 1 }, stock = 8 },
                { cost = { item = "emerald", count = 1 }, give = { item = "bread", count = 4 }, stock = 6 },
            },
        },
        {
            id = "librarian",
            name_zh = "图书管理员",
            name_en = "Librarian",
            name_ru = "Библиотекарь",
            pays = { "lapis_lazuli", "blaze_powder", "gunpowder", "redstone", "string" },
            sells = {
                { item = "stick", count = 8 }, { item = "string", count = 4 },
                { item = "flint_and_steel", count = 1 }, { item = "arrow", count = 16 },
                { item = "bow", count = 1 }, { item = "crossbow", count = 1 },
                { item = "bone", count = 6 }, { item = "fire_charge", count = 3 },
            },
            trades = {
                { cost = { item = "emerald", count = 1 }, give = { item = "stick", count = 8 }, stock = 8 },
                { cost = { item = "emerald", count = 2 }, give = { item = "string", count = 4 }, stock = 6 },
                { cost = { item = "emerald", count = 3 }, give = { item = "flint_and_steel", count = 1 }, stock = 4 },
            },
        },
        {
            id = "toolsmith",
            name_zh = "工具匠",
            name_en = "Toolsmith",
            name_ru = "Инструментальщик",
            pays = { "coal", "iron_ingot", "copper_ingot", "raw_iron", "raw_copper", "charcoal" },
            sells = {
                { item = "iron_pickaxe", count = 1 }, { item = "iron_axe", count = 1 },
                { item = "iron_shovel", count = 1 }, { item = "iron_hoe", count = 1 },
                { item = "shears", count = 1 }, { item = "bucket", count = 1 },
                { item = "fishing_rod", count = 1 }, { item = "diamond_pickaxe", count = 1 },
                { item = "diamond_axe", count = 1 }, { item = "iron_spear", count = 1 },
            },
            trades = {
                { cost = { item = "iron_ingot", count = 3 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "coal", count = 12 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 3 }, give = { item = "iron_pickaxe", count = 1 }, stock = 3 },
            },
        },
        {
            id = "armorer",
            name_zh = "盔甲匠",
            name_en = "Armorer",
            name_ru = "Бронник",
            pays = { "coal", "iron_ingot", "copper_ingot", "raw_iron", "netherite_scrap" },
            sells = {
                { item = "iron_helmet", count = 1 }, { item = "iron_chestplate", count = 1 },
                { item = "iron_leggings", count = 1 }, { item = "iron_boots", count = 1 },
                { item = "chainmail_chestplate", count = 1 }, { item = "shield", count = 1 },
                { item = "diamond_helmet", count = 1 }, { item = "diamond_chestplate", count = 1 },
                { item = "diamond_leggings", count = 1 }, { item = "diamond_boots", count = 1 },
                { item = "iron_sword", count = 1 },
            },
            trades = {
                { cost = { item = "coal", count = 10 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "iron_ingot", count = 4 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 5 }, give = { item = "iron_chestplate", count = 1 }, stock = 3 },
            },
        },
--  以下 9 个职业与 vk_profession 的衣服样式一一对应：
--  id 必须与 config/villager_parts.lua 的 Works 键逐字一致，否则叠不上职业层
        {
            id = "butcher",
            name_zh = "屠夫",
            name_en = "Butcher",
            name_ru = "Мясник",
            pays = { "cooked_beef", "cooked_porkchop", "cooked_chicken", "cooked_mutton",
                "cooked_cod", "cooked_rabbit", "beef", "porkchop", "chicken", "mutton",
                "rabbit" },
            sells = {
                { item = "cooked_beef", count = 2 }, { item = "cooked_porkchop", count = 2 },
                { item = "cooked_chicken", count = 3 }, { item = "cooked_mutton", count = 3 },
                { item = "cooked_cod", count = 3 }, { item = "cooked_salmon", count = 2 },
                { item = "cooked_rabbit", count = 3 },
                { item = "beef", count = 3 }, { item = "porkchop", count = 3 },
                { item = "chicken", count = 3 }, { item = "mutton", count = 3 },
                { item = "rabbit", count = 3 },
            },
            trades = {
                { cost = { item = "cooked_beef", count = 4 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "cooked_chicken", count = 6 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 2 }, give = { item = "cooked_porkchop", count = 2 }, stock = 4 },
            },
        },
        {
            id = "cartographer",
            name_zh = "制图师",
            name_en = "Cartographer",
            name_ru = "Картограф",
            pays = { "gold_ingot", "lapis_lazuli", "iron_ingot", "emerald" },
            sells = {
                { item = "ender_pearl", count = 1 }, { item = "ender_chest", count = 1 },
                { item = "flint_and_steel", count = 1 }, { item = "end_stone", count = 8 },
            },
            trades = {
                { cost = { item = "lapis_lazuli", count = 12 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 2 }, give = { item = "ender_pearl", count = 1 }, stock = 4 },
                { cost = { item = "emerald", count = 1 }, give = { item = "end_stone", count = 8 }, stock = 6 },
            },
        },
        {
            id = "cleric",
            name_zh = "牧师",
            name_en = "Cleric",
            name_ru = "Священник",
            pays = { "redstone", "lapis_lazuli", "blaze_powder", "gunpowder" },
            sells = {
                { item = "lapis_lazuli", count = 3 }, { item = "redstone", count = 6 },
                { item = "blaze_powder", count = 2 }, { item = "gunpowder", count = 2 },
                { item = "ender_pearl", count = 1 }, { item = "spider_eye", count = 2 },
-- 药水：牧师的主货，普通瓶型（喝了生效，喷溅留给随机稀有池）
                { item = "potion_swiftness", count = 1 },
                { item = "potion_strength", count = 1 },
                { item = "potion_instant_health", count = 1 },
                { item = "potion_regeneration", count = 1 },
                { item = "potion_fire_resistance", count = 1 },
                { item = "potion_water_breathing", count = 1 },
                { item = "potion_night_vision", count = 1 },
                { item = "potion_slow_falling", count = 1 },
                { item = "potion_invisibility", count = 1 },
                { item = "potion_swiftness_long", count = 1 },
                { item = "potion_strength_ii", count = 1 },
                { item = "potion_regeneration_ii", count = 1 },
            },
            trades = {
                { cost = { item = "redstone", count = 12 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 3 }, give = { item = "ender_pearl", count = 1 }, stock = 3 },
                { cost = { item = "emerald", count = 1 }, give = { item = "lapis_lazuli", count = 3 }, stock = 5 },
-- 固定药水货：随机交易关掉时牧师也一定有药水卖
-- 价格与 SellPrice 分档同区间（I 档 3~5、II 档 4~6），两种模式报价口径一致
                { cost = { item = "emerald", count = 4 }, give = { item = "potion_instant_health", count = 1 }, stock = 2 },
                { cost = { item = "emerald", count = 4 }, give = { item = "potion_swiftness", count = 1 }, stock = 2 },
                { cost = { item = "emerald", count = 4 }, give = { item = "potion_strength", count = 1 }, stock = 2 },
                { cost = { item = "emerald", count = 5 }, give = { item = "potion_fire_resistance", count = 1 }, stock = 2 },
            },
        },
        {
            id = "fisherman",
            name_zh = "渔夫",
            name_en = "Fisherman",
            name_ru = "Рыбак",
            pays = { "cooked_cod", "cooked_salmon", "cod", "salmon", "tropical_fish",
                "pufferfish", "string" },
            sells = {
                { item = "fishing_rod", count = 1 }, { item = "cooked_cod", count = 4 },
                { item = "cooked_salmon", count = 3 }, { item = "bucket", count = 1 },
                { item = "cod", count = 4 }, { item = "salmon", count = 4 },
                { item = "tropical_fish", count = 2 }, { item = "dried_kelp", count = 8 },
            },
            trades = {
                { cost = { item = "cooked_cod", count = 6 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 2 }, give = { item = "fishing_rod", count = 1 }, stock = 3 },
                { cost = { item = "emerald", count = 1 }, give = { item = "cooked_salmon", count = 3 }, stock = 5 },
            },
        },
        {
            id = "fletcher",
            name_zh = "制箭师",
            name_en = "Fletcher",
            name_ru = "Лучник",
            pays = { "stick", "string", "flint_and_steel", "bone" },
            sells = {
                { item = "arrow", count = 16 }, { item = "bow", count = 1 },
                { item = "crossbow", count = 1 }, { item = "flint_and_steel", count = 1 },
            },
            trades = {
                { cost = { item = "stick", count = 24 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 1 }, give = { item = "arrow", count = 16 }, stock = 6 },
                { cost = { item = "emerald", count = 4 }, give = { item = "bow", count = 1 }, stock = 2 },
            },
        },
        {
            id = "leatherworker",
            name_zh = "皮革匠",
            name_en = "Leatherworker",
            name_ru = "Кожевник",
            pays = { "string", "iron_ingot", "bone", "rotten_flesh" },
            sells = {
                { item = "shears", count = 1 },
                { item = "iron_helmet", count = 1 }, { item = "shield", count = 1 },
                { item = "bone", count = 4 },
            },
            trades = {
                { cost = { item = "string", count = 8 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 3 }, give = { item = "shield", count = 1 }, stock = 3 },
                { cost = { item = "emerald", count = 2 }, give = { item = "shears", count = 1 }, stock = 4 },
            },
        },
        {
            id = "mason",
            name_zh = "切石工匠",
            name_en = "Mason",
            name_ru = "Каменщик",
            pays = { "cobblestone", "deepslate", "stone", "coal" },
            sells = {
                { item = "cobblestone", count = 16 }, { item = "stone", count = 8 },
                { item = "cobblestone", count = 16 }, { item = "deepslate_top", count = 8 },
            },
            trades = {
                { cost = { item = "cobblestone", count = 16 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 1 }, give = { item = "stone", count = 8 }, stock = 6 },
                { cost = { item = "emerald", count = 2 }, give = { item = "deepslate", count = 8 }, stock = 5 },
            },
        },
        {
            id = "shepherd",
            name_zh = "牧羊人",
            name_en = "Shepherd",
            name_ru = "Пастух",
            pays = { "white_wool", "string", "rotten_flesh", "bone" },
            sells = {
                { item = "white_wool", count = 4 }, { item = "red_wool", count = 4 },
                { item = "string", count = 3 }, { item = "shears", count = 1 },
                { item = "blue_wool", count = 4 }, { item = "green_wool", count = 4 },
            },
            trades = {
                { cost = { item = "white_wool", count = 12 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 1 }, give = { item = "white_wool", count = 4 }, stock = 6 },
                { cost = { item = "emerald", count = 2 }, give = { item = "string", count = 3 }, stock = 5 },
            },
        },
        {
            id = "weaponsmith",
            name_zh = "武器匠",
            name_en = "Weaponsmith",
            name_ru = "Оружейник",
            pays = { "coal", "iron_ingot", "copper_ingot", "diamond" },
            sells = {
                { item = "iron_sword", count = 1 }, { item = "iron_axe", count = 1 },
                { item = "diamond_sword", count = 1 }, { item = "diamond_axe", count = 1 },
                { item = "iron_spear", count = 1 },
            },
            trades = {
                { cost = { item = "iron_ingot", count = 5 }, give = { item = "emerald", count = 1 }, stock = 6 },
                { cost = { item = "emerald", count = 4 }, give = { item = "iron_sword", count = 1 }, stock = 3 },
                { cost = { item = "emerald", count = 8 }, give = { item = "diamond_sword", count = 1 }, stock = 2 },
            },
        },
    },
}
return MCFVillagerConfig
