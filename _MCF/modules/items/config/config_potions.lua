-- _MCF_items / config_potions.lua —— 药水与酿造材料物品表
-- 药水按瓶型分两族：potion（普通）/ splash_potion（喷溅），
-- 配色与变体由色表 / 变体表生成。另加水瓶、酿造材料与酿造台。
-- 物品 id 与 ui/item 下的贴图同名，精灵名统一为 MCF_ICON_<大写 id>。
-- 三张语言表必须同步：Items 中文 / ItemsEn 英文 / ItemsRu 俄语，缺一条就会有物品没简介。
MCFItems = MCFItems or {}
MCFItems.Config = MCFItems.Config or {}
do
    local Config = MCFItems.Config
    local Items = Config.Items
    if type(Items) ~= "table" then
        Items = {}
        Config.Items = Items
    end
    local ItemsEn = Config.ItemsEn
    if type(ItemsEn) ~= "table" then
        ItemsEn = {}
        Config.ItemsEn = ItemsEn
    end
-- 俄语表由 config_ru.lua 先建好；这里只往里追加药水与材料条目
    local ItemsRu = Config.ItemsRu
    if type(ItemsRu) ~= "table" then
        ItemsRu = {}
        Config.ItemsRu = ItemsRu
    end
-- 药水色表：短 id（贴图后缀）/ 中文名 / 英文名 / 俄语名
    local POTION_COLORS = {
        { "swiftness",       "迅捷",        "Swiftness",        "Скорость" },
        { "slowness",        "迟缓",        "Slowness",         "Замедление" },
        { "jump_boost",      "跳跃提升",    "Leaping",          "Прыгучесть" },
        { "strength",        "力量",        "Strength",         "Сила" },
        { "instant_health",  "瞬间治疗",    "Healing",          "Исцеление" },
        { "instant_damage",  "瞬间伤害",    "Harming",          "Вред" },
        { "poison",          "中毒",        "Poison",           "Отравление" },
        { "regeneration",    "生命恢复",    "Regeneration",     "Регенерация" },
        { "fire_resistance", "抗火",        "Fire Resistance",  "Огнестойкость" },
        { "water_breathing", "水下呼吸",    "Water Breathing",  "Подводное дыхание" },
        { "night_vision",    "夜视",        "Night Vision",     "Ночное зрение" },
        { "invisibility",    "隐身",        "Invisibility",     "Невидимость" },
        { "weakness",        "虚弱",        "Weakness",         "Слабость" },
        { "slow_falling",    "缓降",        "Slow Falling",     "Плавное падение" },
        { "turtle_i",        "神龟药水",    "Turtle Master",    "Черепашья мощь" },
        { "turtle_ii",       "神龟药水 II", "Turtle Master II", "Черепашья мощь II" },
    }
-- 两种瓶型：id 前缀 / 中文后缀 / 英文后缀 / 俄语前缀 / 三语简介
    local POTION_FORMS = {
        {
            prefix = "potion_", kind = "potion",
            zhSuffix = "药水", enSuffix = "", ruPrefix = "Зелье ",
            desc = "右键饮用，获得对应状态效果。",
            enDesc = "Right-click to drink and gain the matching effect.",
            ruDesc = "ПКМ — выпить и получить соответствующий эффект.",
        },
        {
            prefix = "splash_potion_", kind = "splash",
            zhSuffix = "喷溅药水", enSuffix = " Splash", ruPrefix = "Взрывное зелье ",
            desc = "右键扔出，落点范围内的目标全部生效。",
            enDesc = "Right-click to throw; affects every target near the impact.",
            ruDesc = "ПКМ — бросить; эффект получают все цели у места падения.",
        },
    }
-- 短 id -> 色表行（变体表按短 id 反查名字与译名）
    local COLOR_BY_ID = {}
    local c0
    for c0 = 1, #POTION_COLORS do
        COLOR_BY_ID[POTION_COLORS[c0][1]] = POTION_COLORS[c0]
    end
-- 中文名自带"药水"的（神龟药水）先去掉，否则拼上瓶型后缀会得到"神龟药水药水"
    local function ZhBase(name)
        return (string.gsub(tostring(name), "药水$", ""))
    end
-- 46 件药水：potionBase 记录色表短 id，potionKind 记录瓶型
    for f = 1, #POTION_FORMS do
        local form = POTION_FORMS[f]
        for c = 1, #POTION_COLORS do
            local color = POTION_COLORS[c]
            local id = form.prefix .. color[1]
            Items[id] = {
                label = ZhBase(color[2]) .. form.zhSuffix,
                maxStack = 1,
                category = "potion",
                sprite = "MCF_ICON_" .. string.upper(id),
                potionBase = color[1],
                potionKind = form.kind,
                description = form.desc,
            }
            ItemsEn[id] = {
                label = color[3] .. form.enSuffix,
                description = form.enDesc,
            }
            ItemsRu[id] = {
                label = form.ruPrefix .. string.lower(color[4]),
                description = form.ruDesc,
            }
        end
    end
-- 升级版 / 延长版：id = <瓶型><变体短 id>，potionBase 仍写基础短 id，potionTier 记档位
-- 短 id 有两处照原版叫法：迟缓 II 档 = slowness_iv；神龟延长版接在 turtle_i 上
    local POTION_VARIANTS = {
        { slug = "swiftness_ii",       base = "swiftness",       tier = "ii" },
        { slug = "swiftness_long",     base = "swiftness",       tier = "long" },
        { slug = "jump_boost_ii",      base = "jump_boost",      tier = "ii" },
        { slug = "jump_boost_long",    base = "jump_boost",      tier = "long" },
        { slug = "strength_ii",        base = "strength",        tier = "ii" },
        { slug = "strength_long",      base = "strength",        tier = "long" },
        { slug = "poison_ii",          base = "poison",          tier = "ii" },
        { slug = "poison_long",        base = "poison",          tier = "long" },
        { slug = "regeneration_ii",    base = "regeneration",    tier = "ii" },
        { slug = "regeneration_long",  base = "regeneration",    tier = "long" },
        { slug = "slowness_iv",        base = "slowness",        tier = "ii", level = "IV" },
        { slug = "slowness_long",      base = "slowness",        tier = "long" },
        { slug = "turtle_long",        base = "turtle_i",        tier = "long" },
        { slug = "instant_health_ii",  base = "instant_health",  tier = "ii" },
        { slug = "instant_damage_ii",  base = "instant_damage",  tier = "ii" },
        { slug = "fire_resistance_long", base = "fire_resistance", tier = "long" },
        { slug = "water_breathing_long", base = "water_breathing", tier = "long" },
        { slug = "night_vision_long",  base = "night_vision",    tier = "long" },
        { slug = "invisibility_long",  base = "invisibility",    tier = "long" },
        { slug = "slow_falling_long",  base = "slow_falling",    tier = "long" },
    }
-- 档位后缀 / 简介补充：三语各一套，缺一条就会有物品没简介。
-- 减缓 II 档在原版叫"迟缓 IV"，变体行的 level 字段覆盖罗马数字。
    local TIER_ZH = { ii = " II", long = "（延长版）" }
    local TIER_EN = { ii = " II", long = " Extended" }
    local TIER_RU = { ii = " II", long = " (продлённое)" }
    local TIER_DESC_ZH = { ii = " 效果升一级，持续时间缩短。", long = " 持续时间延长。" }
    local TIER_DESC_EN = { ii = " One level stronger, shorter duration.", long = " Lasts much longer." }
    local TIER_DESC_RU = { ii = " Уровень выше, время короче.", long = " Длится дольше." }
    for f = 1, #POTION_FORMS do
        local form = POTION_FORMS[f]
        for v = 1, #POTION_VARIANTS do
            local var = POTION_VARIANTS[v]
            local color = COLOR_BY_ID[var.base]
            if type(color) == "table" then
                local id = form.prefix .. var.slug
                local roman = type(var.level) == "string" and (" " .. var.level) or nil
                Items[id] = {
                    label = ZhBase(color[2]) .. form.zhSuffix .. (roman or TIER_ZH[var.tier]),
                    maxStack = 1,
                    category = "potion",
                    sprite = "MCF_ICON_" .. string.upper(id),
                    potionBase = var.base,
                    potionTier = var.tier,
                    potionKind = form.kind,
                    description = form.desc .. TIER_DESC_ZH[var.tier],
                }
                ItemsEn[id] = {
                    label = color[3] .. (roman or TIER_EN[var.tier]) .. form.enSuffix,
                    description = form.enDesc .. TIER_DESC_EN[var.tier],
                }
                ItemsRu[id] = {
                    label = form.ruPrefix .. string.lower(color[4]) .. (roman or TIER_RU[var.tier]),
                    description = form.ruDesc .. TIER_DESC_RU[var.tier],
                }
            end
        end
    end
-- 水瓶：全部药水的基底
    Items.water_bottle = {
        label = "水瓶", maxStack = 1, category = "potion",
        sprite = "MCF_ICON_WATER_BOTTLE",
        potionBase = "water", potionKind = "potion",
        description = "药水的基底，可以直接喝（喝下无效果，返还空玻璃瓶）。放进酿造台加材料就能酿出药水。",
    }
    ItemsEn.water_bottle = {
        label = "Water Bottle",
        description = "Base of every potion. Drinkable on its own (no effect, returns the empty bottle); put it in a brewing stand with an ingredient to start.",
    }
    ItemsRu.water_bottle = {
        label = "Бутылочка воды",
        description = "Основа всех зелий. Её можно выпить (без эффекта, вернётся пустая бутылочка); поставьте в варочную стойку с ингредиентом.",
    }
-- 酿造材料：第 2 项中文名 / 第 3 项中文简介 / 第 4 项英文名 / 第 5 项英文简介
-- 第 6 项俄语名 / 第 7 项俄语简介
-- 第 8 项类别（省略 = item）与第 9 项图标（省略 = MCF_ICON_<大写 id>）
    local MATERIALS = {
        { "nether_wart", "地狱疣",
          "下界要塞里长在灵魂沙上的红色疣块。",
          "Nether Wart",
          "Red warts on soul sand in nether fortresses.",
          "Адский нарост",
          "Красные наросты на песке душ в крепостях Нижнего мира." },
        { "glowstone_dust", "荧石粉",
          "荧石敲碎后的粉末。加进药水能把效果提升一档，但持续时间减半。",
          "Glowstone Dust",
          "Dust from crushed glowstone. Raises a potion's potency one tier at half the duration.",
          "Светопыль",
          "Пыль из разбитого светокамня. Усиливает зелье на уровень, но вдвое сокращает время." },
        { "fermented_spider_eye", "发酵蛛眼",
          "蜘蛛眼加糖与棕色蘑菇发酵而成。能把药水效果整个反转（治疗变伤害、迅捷变迟缓）。",
          "Fermented Spider Eye",
          "Spider eye fermented with sugar and a brown mushroom. Reverses a potion's effect.",
          "Маринованный паучий глаз",
          "Паучий глаз, сброженный с сахаром и коричневым грибом. Обращает эффект зелья." },
        { "ghast_tear", "恶魂之泪",
          "恶魂死亡时落下的泪珠。生命恢复药水的核心材料。",
          "Ghast Tear",
          "A tear dropped by a dying ghast. The core ingredient of a regeneration potion.",
          "Слеза гаста",
          "Слеза, выпадающая из погибшего гаста. Основной ингредиент зелья регенерации." },
        { "sugar", "糖",
          "甘蔗提炼的糖。加进水瓶得到迅捷药水。",
          "Sugar",
          "Refined from sugar cane. Water bottle plus this makes a potion of swiftness.",
          "Сахар",
          "Получают из сахарного тростника. Бутылочка воды + сахар = зелье скорости." },
        { "magma_cream", "岩浆膏",
          "岩浆球与烈焰粉调成的膏状物。抗火药水的材料。",
          "Magma Cream",
          "Magma blended with blaze powder. The ingredient for a fire resistance potion.",
          "Огненный крем",
          "Магма, смешанная с огненным порошком. Ингредиент зелья огнестойкости." },
        { "glistering_melon_slice", "闪烁西瓜片",
          "金粒镶边的西瓜片。瞬间治疗药水的材料。",
          "Glistering Melon Slice",
          "A melon slice rimmed with gold nuggets. The ingredient for a healing potion.",
          "Сверкающий ломтик арбуза",
          "Ломтик арбуза в золотых крупинках. Ингредиент зелья исцеления." },
        { "rabbit_foot", "兔子脚",
          "兔子掉落的小脚。跳跃提升药水的材料。",
          "Rabbit's Foot",
          "A small foot dropped by rabbits. The ingredient for a leaping potion.",
          "Кроличья лапка",
          "Лапка, выпадающая из кроликов. Ингредиент зелья прыгучести." },
        { "phantom_membrane", "幻翼膜",
          "幻翼掉落的薄膜。缓降药水的材料。",
          "Phantom Membrane",
          "Thin membrane from a phantom. The ingredient for a slow falling potion.",
          "Мембрана фантома",
          "Тонкая мембрана фантома. Ингредиент зелья плавного падения." },
        { "turtle_shell", "海龟壳",
          "海龟鳞甲合成的壳。神龟药水的材料。",
          "Turtle Shell",
          "A shell made from scutes. The ingredient for a potion of the turtle master.",
          "Черепаший панцирь",
          "Панцирь из чешуек черепахи. Ингредиент зелья черепашьей мощи." },
        { "spider_eye", "蜘蛛眼",
          "蜘蛛掉落的眼睛。直接吃会中毒，但酿成中毒药水就是武器。",
          "Spider Eye",
          "An eye dropped by spiders. Eating it poisons you; brewed, it becomes a poison potion.",
          "Паучий глаз",
          "Глаз паука. В пищу ядовит, но в зелье превращается в оружие." },
        { "pufferfish", "河豚",
          "暖水海洋里的带刺小鱼。水下呼吸药水的材料。",
          "Pufferfish",
          "A spiny fish from warm oceans. The ingredient for a water breathing potion.",
          "Иглобрюх",
          "Колючая рыба тёплых океанов. Ингредиент зелья подводного дыхания." },
        { "golden_carrot", "金胡萝卜",
          "金粒包住的胡萝卜。夜视药水的材料，也能直接吃。",
          "Golden Carrot",
          "A carrot wrapped in gold nuggets. The ingredient for a night vision potion.",
          "Золотая морковь",
          "Морковь в золотых крупинках. Ингредиент зелья ночного зрения." },
        { "breeze_rod", "旋风棒",
          "旋风人的掉落物。",
          "Breeze Rod",
          "Dropped by a breeze.",
          "Стержень вихря",
          "Выпадает из вихря." },
        { "wither_rose", "凋零玫瑰",
          "凋灵击杀生物时在地上留下的黑玫瑰。",
          "Wither Rose",
          "A black rose left where the wither kills something.",
          "Роза иссушения",
          "Чёрная роза, остающаяся там, где иссушитель убил существо." },
-- 冰 / 粘液球：冰是方块（category="block" 走 blockIcon 等距图标），
-- 粘液球是纯物品（没有方块形态，走 sprite 平铺图）
        { "ice", "冰",
          "冻住的冰块。",
          "Ice",
          "A frozen block of water.",
          "Лёд",
          "Замёрзший блок воды.",
          "block" },
        { "slime_ball", "粘液球",
          "史莱姆掉下的小球。",
          "Slimeball",
          "A ball of slime dropped by slimes.",
          "Слизистый шарик",
          "Шарик слизи, выпадающий из слизней." },
        { "glass_bottle", "玻璃瓶",
          "空玻璃瓶。装满水就是水瓶，是全部药水的起点。",
          "Glass Bottle",
          "An empty glass bottle. Filled with water it becomes the base of every potion.",
          "Стеклянная бутылочка",
          "Пустая стеклянная бутылочка. С водой становится основой любого зелья." },
-- 下面三件是方块物品：category = "block" 才走 blockIcon（等距小方块）那条路
        { "cobweb", "蜘蛛网",
          "洞穴角落里的黏网，踩上去会被拖慢。",
          "Cobweb",
          "A sticky web found in cave corners; slows whatever walks into it.",
          "Паутина",
          "Липкая сеть из углов пещер; замедляет всех, кто в неё попал.",
          "block" },
        { "slime_block", "黏液块",
          "黏液球压成的弹性方块，踩上去会弹起。",
          "Slime Block",
          "A bouncy block pressed from slimeballs.",
          "Блок слизи",
          "Упругий блок из слизи.",
          "block" },
        { "sand", "沙子",
          "细软的沙粒。烧炼后得到玻璃，玻璃再做药水瓶。",
          "Sand",
          "Fine loose sand. Smelts into glass, which becomes potion bottles.",
          "Песок",
          "Мелкий сыпучий песок. Переплавляется в стекло для бутылочек.",
          "block" },
        { "glass", "玻璃",
          "透明易碎的方块。三个玻璃能吹出药水瓶。",
          "Glass",
          "Transparent and brittle. Three glass make the potion bottles.",
          "Стекло",
          "Прозрачное и хрупкое. Из трёх стекла делают бутылочки для зелий.",
          "block" },
    }
    for i = 1, #MATERIALS do
        local row = MATERIALS[i]
        local id = row[1]
        local isBlock = row[8] == "block"
        local icon = "MCF_ICON_" .. string.upper(id)
        Items[id] = {
            label = row[2], maxStack = 64,
            category = isBlock and "block" or "item",
            sprite = icon,
            description = row[3],
        }
-- 方块物品必须显式给 blockIcon，否则 RegisterItem 会按物品名派生，
-- 而方块图标实际登记在 ui/block/icon 下（见 db/sprites.lua 的 ICON_BLOCKS）
        if isBlock then Items[id].blockIcon = icon end
        ItemsEn[id] = { label = row[4], description = row[5] }
        ItemsRu[id] = { label = row[6], description = row[7] }
    end
-- 酿造台：功能方块物品（放置后右键开酿造界面）
    Items.brewing_stand = {
        label = "酿造台", maxStack = 64, category = "functional",
        sprite = "MCF_ICON_BREWING_STAND",
        description = "放下后右键打开，把水瓶一步步酿成药水。",
    }
    ItemsEn.brewing_stand = {
        label = "Brewing Stand",
        description = "Place it and right-click to brew potions from water bottles.",
    }
    ItemsRu.brewing_stand = {
        label = "Варочная стойка",
        description = "Поставьте и нажмите ПКМ, чтобы варить зелья из бутылочек воды.",
    }
end
