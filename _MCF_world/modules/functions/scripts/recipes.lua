-- _MCF_functions / recipes.lua —— 现有内容的默认配方
MCFunctions = MCFunctions or {}
local F = MCFunctions
local C = F.Craft
local S = F.Smelt
local R = F.Recipes or {}
F.Recipes = R
-- 附魔三设备由 _MCF_enchant 提供物品与图标；没有该拓展时不注册对应配方。
local ENCHANT_ONLY_OUTPUT = {
    enchanting_table = true,
    anvil = true,
    bookshelf = true,
}
local function EnchantAddonActive()
    if type(ModActive) ~= "function" then return true end
    local numbered, named
    local ok, active = MCF_Invoke(ModActive, "3850058325")
    if ok then numbered = active == true end
    ok, active = MCF_Invoke(ModActive, "_MCF_enchant")
    if ok then named = active == true end
    if numbered == true or named == true then return true end
    if numbered == false or named == false then return false end
    return true
end
-- 群系 id -> 木板名（原木名 = "biomes_" .. id .. "_log"）
local WOODS = {
    { "oak", "oak_planks" },
    { "spruce", "spruce_planks" },
    { "birch", "birch_planks" },
    { "jungle", "jungle_planks" },
    { "acacia", "acacia_planks" },
    { "dark_oak", "dark_oak_planks" },
    { "cherry", "cherry_planks" },
}
-- 材料 -> 压缩块
local COMPRESS = {
    { "iron_ingot", "iron_block" },
    { "gold_ingot", "gold_block" },
    { "copper_ingot", "copper_block" },
    { "coal", "coal_block" },
    { "diamond", "diamond_block" },
    { "emerald", "emerald_block" },
    { "lapis_lazuli", "lapis_block" },
    { "redstone", "redstone_block" },
    { "netherite_ingot", "netherite_block" },
    { "iron_nugget", "iron_ingot" },
    { "gold_nugget", "gold_ingot" },
}
-- 熔炼：原料 -> 产物（燃料默认煤炭）
-- 粗铁/粗铜/粗金是矿石的原产物（挖矿掉这个），烧成对应的锭。
local SMELT = {
    { "raw_iron", "iron_ingot" },
    { "raw_copper", "copper_ingot" },
    { "raw_gold", "gold_ingot" },
    { "iron_ore", "iron_ingot" },
    { "deepslate_iron_ore", "iron_ingot" },
    { "gold_ore", "gold_ingot" },
    { "deepslate_gold_ore", "gold_ingot" },
    { "copper_ore", "copper_ingot" },
    { "deepslate_copper_ore", "copper_ingot" },
    { "cobblestone", "stone" },
    { "cobbled_deepslate", "deepslate" },
    { "ancient_debris", "netherite_scrap" },
}
local function LogLine(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Functions] " .. tostring(msg))
    end
end
function R.RegisterDefaults()
    if R.registered then return R.count or 0 end
    R.registered = true
    local made = 0
    local failed = 0
    local enchantAddon = EnchantAddonActive()
    local function AddCraft(spec)
        local output = type(spec) == "table" and spec.output or nil
        if type(output) == "table" and ENCHANT_ONLY_OUTPUT[output.item] == true
            and not enchantAddon then
            return
        end
        local recipe, err = C.Register(spec)
        if recipe ~= nil then
            made = made + 1
        else
            failed = failed + 1
            LogLine("craft recipe failed: id=" .. tostring(spec and spec.id) ..
                " out=" .. tostring(spec and type(spec.output) == "table" and spec.output.item) ..
                " err=" .. tostring(err or "?"))
        end
    end
    local function AddSmelt(spec)
        local recipe, err = S.Register(spec)
        if recipe ~= nil then
            made = made + 1
        else
            failed = failed + 1
            LogLine("smelt recipe failed: " .. tostring(err or "?"))
        end
    end
-- 1) 原木 -> 4 木板
    for i = 1, #WOODS do
        local wood = WOODS[i]
        AddCraft({
            id = "planks_" .. wood[1],
            output = { item = wood[2], count = 4 },
            ingredients = { { item = "biomes_" .. wood[1] .. "_log", count = 1 } },
            category = "planks",
        })
    end
-- 1.1) 下界菌柄 -> 4 木板（菌柄名不是 "biomes_<树>_log"，不能走上面的表）
    AddCraft({
        id = "planks_crimson",
        output = { item = "crimson_planks", count = 4 },
        ingredients = { { item = "crimson_stem", count = 1 } },
        category = "planks",
    })
    AddCraft({
        id = "planks_warped",
        output = { item = "warped_planks", count = 4 },
        ingredients = { { item = "warped_stem", count = 1 } },
        category = "planks",
    })
-- 1.2) 绯红 / 诡异门与告示牌的配方已删除（用户需求：这两种"木门 / 木告示牌"属于
--      被错误添加的装饰物品，2D 场景里既不能开合也不能写字，物品定义已一并移除）。
-- 1.5) 任意 4 块木板摆成 2x2 -> 工作台（有序配方）
    AddCraft({
        id = "crafting_table",
        output = { item = "crafting_table", count = 1 },
        pattern = { "PP", "PP" },
        key = { P = { tag = "planks" } },
        category = "functional",
    })
-- 1.6) 8 块任意木板围成一圈 -> 箱子（中间留空）
    AddCraft({
        id = "chest",
        output = { item = "chest", count = 1 },
        pattern = { "PPP", "P P", "PPP" },
        key = { P = { tag = "planks" } },
        category = "functional",
    })
-- 1.7) 8 块"任意原石"围成一圈 -> 熔炉（中间留空，和原版合成表一致）
    AddCraft({
        id = "furnace",
        output = { item = "furnace", count = 1 },
        pattern = { "CCC", "C C", "CCC" },
        key = { C = { tag = "cobble" } },
        category = "functional",
    })
-- 1.8) 8 个红石围成一圈、中间 1 个火药 -> 1 个 TNT（有序配方）
-- ★ 2026-11 需求："中间一个火药 四周一圈红石 有序配方"（原版 TNT 是
-- 5 火药 + 4 沙，这里是模组口径的红石圈变体，中心由空心改成火药）。
-- ★ 需求：生存对抗 / 饥饿游戏模式下，"八个红石跟熔炉一样的有序配方"
-- 现在 TNT 放下 6 秒自动激活（见 _MCF/config/explosion.lua 的
-- Ignite.PlaceFuse / PlaceBlock），打火石不再是必需品，
-- 改由下面 1.9 的新配方产出，老玩法不至于断档。
    AddCraft({
        id = "tnt",
        output = { item = "tnt", count = 1 },
        pattern = { "RRR", "RGR", "RRR" },
        key = { R = { item = "redstone" }, G = { item = "gunpowder" } },
        category = "functional",
    })
-- 1.9) 打火石（可选点火具）：1 铁锭 + 1 红石（无序）
-- 留着这条，免得"手持打火石左键点燃 TNT"这条路彻底消失。
    AddCraft({
        id = "flint_and_steel",
        output = { item = "flint_and_steel", count = 1 },
        ingredients = {
            { item = "iron_ingot", count = 1 },
            { item = "redstone", count = 1 },
        },
        category = "functional",
    })
-- 2) 9 合 1 / 1 拆 9
    for i = 1, #COMPRESS do
        local pair = COMPRESS[i]
        local itemName, blockName = pair[1], pair[2]
        AddCraft({
            id = "pack_" .. itemName,
            output = { item = blockName, count = 1 },
            pattern = { "MMM", "MMM", "MMM" },
            key = { M = { item = itemName } },
            category = "compress",
        })
        AddCraft({
            id = "unpack_" .. blockName,
            output = { item = itemName, count = 9 },
            ingredients = { { item = blockName, count = 1 } },
            category = "compress",
        })
    end
-- 2.5) 木棍：两块任意木板竖着摆 -> 4 根（2x2 背包里就能合）
    AddCraft({
        id = "craft_stick",
        output = { item = "stick", count = 4 },
        pattern = { "P", "P" },
        key = { P = { tag = "planks" } },
        category = "material",
    })
-- 2.55) 火把：1 煤炭/木炭 + 1 木棍 -> 4 个（和原版一致，竖排，2x2 背包可合）
    AddCraft({
        id = "craft_torch",
        output = { item = "torch", count = 4 },
        pattern = { "C", "S" },
        key = { C = { tag = "coal_any" }, S = { item = "stick" } },
        category = "functional",
    })
-- 2.56) 梯子：7 根木棍摆成 H 形 -> 3 个（和原版一致，3x3 工作台可合）
    AddCraft({
        id = "craft_ladder",
        output = { item = "ladder", count = 3 },
        pattern = { "S S", "SSS", "S S" },
        key = { S = { item = "stick" } },
        category = "functional",
    })
-- 2.6) 下界合金锭：4 个下界合金碎片 + 4 个金锭（无序）
    AddCraft({
        id = "craft_netherite_ingot",
        output = { item = "netherite_ingot", count = 1 },
        ingredients = {
            { item = "netherite_scrap", count = 4 },
            { item = "gold_ingot", count = 4 },
        },
        category = "material",
    })
-- 2.7b) 桶：原版 V 形 3 铁锭。对着水/岩浆右键收集，倾倒/收集逻辑在 _MCF 的 blocks/bucket.lua
    AddCraft({
        id = "craft_bucket",
        output = { item = "bucket", count = 1 },
        pattern = { "M M", " M " },
        key = { M = { item = "iron_ingot" } },
        category = "material",
    })
    local TOOL_MATS = {
-- 石工具用"任意原石"：圆石 与 深板岩圆石 都算。
-- ★ 以前写死成 { item = "cobblestone" }，于是手里只有深板岩圆石时
-- 石镐 / 石斧 / 石锹 / 石锄 全都合不出来（熔炉早就用 tag = "cobble"，
-- 所以"熔炉能吃深板岩圆石、工具不能"）。这里对齐成同一个标签。
        { "stone",     { tag = "cobble" } },
        { "wooden",    { tag = "planks" } },
        { "copper",    { item = "copper_ingot" } },
        { "iron",      { item = "iron_ingot" } },
        { "golden",    { item = "gold_ingot" } },
        { "diamond",   { item = "diamond" } },
    }
    for i = 1, #TOOL_MATS do
        local prefix = TOOL_MATS[i][1]
        local ing = TOOL_MATS[i][2]
        AddCraft({
            id = "craft_" .. prefix .. "_pickaxe",
            output = { item = prefix .. "_pickaxe", count = 1 },
            pattern = { "MMM", " S ", " S " },
            key = { M = ing, S = "stick" },
            category = "tool",
        })
        AddCraft({
            id = "craft_" .. prefix .. "_axe",
            output = { item = prefix .. "_axe", count = 1 },
            pattern = { "MM", "MS", " S" },
            key = { M = ing, S = "stick" },
            category = "tool",
        })
        AddCraft({
            id = "craft_" .. prefix .. "_shovel",
            output = { item = prefix .. "_shovel", count = 1 },
            pattern = { "M", "S", "S" },
            key = { M = ing, S = "stick" },
            category = "tool",
        })
-- 锄头：原版合成表 "MM" / " S" / " S"（2 个材质 + **2 根木棍**，
-- 竖排在材质下方同列）。三行配方，和镐/锹一样只能在**工作台** 3x3 里合成，
-- 背包 2x2 合不出来。
        AddCraft({
            id = "craft_" .. prefix .. "_hoe",
            output = { item = prefix .. "_hoe", count = 1 },
            pattern = { "MM", " S", " S" },
            key = { M = ing, S = "stick" },
            category = "tool",
        })
    end
-- 2.8b) 长矛：原版配方 = 材质 + 2 根木棍（对角摆：右上材质 / 中间木棍 / 左下木棍）
    local SPEAR_MATS = {
        { "wooden",    { tag = "planks" } },
        { "stone",     { tag = "cobble" } },
        { "copper",    { item = "copper_ingot" } },
        { "iron",      { item = "iron_ingot" } },
        { "golden",    { item = "gold_ingot" } },
        { "diamond",   { item = "diamond" } },
    }
    for i = 1, #SPEAR_MATS do
        local mat = SPEAR_MATS[i]
        AddCraft({
            id = "craft_" .. mat[1] .. "_spear",
            output = { item = mat[1] .. "_spear", count = 1 },
            pattern = { "  M", " S ", "S  " },
            key = { M = mat[2], S = "stick" },
            category = "weapon",
        })
    end
-- 2.8) 护具：helmet / chestplate / leggings / boots × 5 种材质 + 锁链甲
    local ARMOR_MATS = {
        { "copper",    { item = "copper_ingot" } },
        { "chainmail", { item = "iron_nugget" } },
        { "iron",      { item = "iron_ingot" } },
        { "golden",    { item = "gold_ingot" } },
        { "diamond",   { item = "diamond" } },
    }
    local ARMOR_PATTERNS = {
        { "helmet",     { "MMM", "M M" } },
        { "chestplate", { "M M", "MMM", "MMM" } },
        { "leggings",   { "MMM", "M M", "M M" } },
        { "boots",      { "M M", "M M" } },
    }
    for i = 1, #ARMOR_MATS do
        local prefix = ARMOR_MATS[i][1]
        local ing = ARMOR_MATS[i][2]
        for k = 1, #ARMOR_PATTERNS do
            local piece = ARMOR_PATTERNS[k]
            AddCraft({
                id = "craft_" .. prefix .. "_" .. piece[1],
                output = { item = prefix .. "_" .. piece[1], count = 1 },
                pattern = piece[2],
                key = { M = ing },
                category = "armor",
            })
        end
    end
-- 2.9) 武器（剑）× 6 种材质（下界合金剑走 2.95 升级式）
    local SWORD_MATS = {
        { "wooden",    { tag = "planks" } },
-- 石剑同样吃"任意原石"（和上面的 TOOL_MATS 保持一致）
        { "stone",     { tag = "cobble" } },
        { "copper",    { item = "copper_ingot" } },
        { "iron",      { item = "iron_ingot" } },
        { "golden",    { item = "gold_ingot" } },
        { "diamond",   { item = "diamond" } },
    }
    for i = 1, #SWORD_MATS do
        local prefix = SWORD_MATS[i][1]
        AddCraft({
            id = "craft_" .. prefix .. "_sword",
            output = { item = prefix .. "_sword", count = 1 },
            pattern = { "M", "M", "S" },
            key = { M = SWORD_MATS[i][2], S = "stick" },
            category = "weapon",
        })
    end
-- 2.95) 下界合金装备升级（，等价原版锻造台）
    local UPGRADE = {
        { "pickaxe",    "tool" },
        { "axe",        "tool" },
        { "shovel",     "tool" },
        { "hoe",        "tool" },
        { "sword",      "weapon" },
        { "spear",      "weapon" },
        { "helmet",     "armor" },
        { "chestplate", "armor" },
        { "leggings",   "armor" },
        { "boots",      "armor" },
    }
    for i = 1, #UPGRADE do
        local piece, cat = UPGRADE[i][1], UPGRADE[i][2]
        AddCraft({
            id = "upgrade_netherite_" .. piece,
            output = { item = "netherite_" .. piece, count = 1 },
            ingredients = {
                { item = "diamond_" .. piece, count = 1 },
                { item = "netherite_ingot", count = 1 },
            },
            category = cat,
        })
    end
-- 2.10) 食物
    AddCraft({
        id = "craft_bread",
        output = { item = "bread", count = 1 },
        pattern = { "PPP" },
        key = { P = { tag = "planks" } },
        category = "food",
    })
-- 金苹果：原版**有序**配方 —— 中间 1 个苹果，四周一圈 8 个金锭（工作台 3x3）
    AddCraft({
        id = "craft_golden_apple",
        output = { item = "golden_apple", count = 1 },
        pattern = { "GGG", "GAG", "GGG" },
        key = { G = "gold_ingot", A = "apple" },
        category = "food",
    })
-- 附魔金苹果：原版**有序**配方 —— 中间 1 个苹果，四周一圈 8 个金块（工作台 3x3）
    AddCraft({
        id = "craft_enchanted_golden_apple",
        output = { item = "enchanted_golden_apple", count = 1 },
        pattern = { "GGG", "GAG", "GGG" },
        key = { G = "gold_block", A = "apple" },
        category = "food",
    })
    AddCraft({
        id = "craft_golden_carrot",
        output = { item = "golden_carrot", count = 1 },
        ingredients = {
            { item = "gold_nugget", count = 8 },
            { item = "carrot", count = 1 },
        },
        category = "food",
    })
-- 闪烁西瓜片（金西瓜片）：原版口径 —— 8 个金粒围 1 片西瓜。无序配方。
-- 之前这条缺失，瞬间治疗药水在生存里只能靠开箱 / 村民买，酿不出来。
    AddCraft({
        id = "craft_glistering_melon_slice",
        output = { item = "glistering_melon_slice", count = 1 },
        ingredients = {
            { item = "gold_nugget", count = 8 },
            { item = "melon_slice", count = 1 },
        },
        category = "food",
    })
-- 2.20) 弓 / 箭 / 盾
    AddCraft({
        id = "craft_bow",
        output = { item = "bow", count = 1 },
        ingredients = {
            { item = "stick", count = 3 },
        },
        category = "weapon",
    })
-- 弩：原版需要线 + 绊线钩，本模组没有这两种物品，改用 4 木棍 + 1 铁锭
    AddCraft({
        id = "craft_crossbow",
        output = { item = "crossbow", count = 1 },
        pattern = { "SIS", " S ", " S " },
        key = { S = "stick", I = "iron_ingot" },
        category = "weapon",
    })
    AddCraft({
        id = "craft_arrow",
-- 一次合成 8 支：弓每射一箭消耗 1 支，小批量产出跟不上消耗速度
        output = { item = "arrow", count = 8 },
        ingredients = {
            { item = "iron_ingot", count = 1 },
            { item = "stick", count = 1 },
            { tag = "cobble", count = 1 },
        },
        category = "weapon",
    })
-- ◆ 盾牌配方（唯一的一种摆法）：
-- 木板 铁锭 木板
-- 木板 木板 木板
-- 空 木板 空 ← 第 3 行中间那格必须留空
    AddCraft({
        id = "craft_shield_alt",
        output = { item = "shield", count = 1 },
        pattern = { "PIP", "PPP", " P " },
        key = {
            P = { tag = "planks" },
            I = "iron_ingot",
        },
        category = "weapon",
    })
-- 2.21) 烈焰粉 / 火药 / 火焰弹（全部无序）
-- 需求：1 根烈焰棒 → 2 份烈焰粉；3 个煤炭 → 1 份火药；2 份火药 + 1 个煤炭 → 1 个火焰弹。
-- ★ 原料写的是 knockback_stick：它就是"烈焰棒"这件物品 ——
--   起床战争里它叫击退棒，其它模式叫烈焰棒（改名规则在
--   _MCF/modules/items/script/01_definitions.lua 的 MODE_NAMES），但 item 名不变。
-- ★ 为什么火药给"3 煤炼 1"：模组里没有苦力怕，火药没有任何天然来源，
--   不给配方的话火焰弹就成了"只能在村民商店买"的孤品。
    AddCraft({
        id = "craft_blaze_powder",
        output = { item = "blaze_powder", count = 2 },
        ingredients = { { item = "knockback_stick", count = 1 } },
        category = "material",
    })
    AddCraft({
        id = "craft_gunpowder",
        output = { item = "gunpowder", count = 1 },
        ingredients = { { item = "coal", count = 3 } },
        category = "material",
    })
    AddCraft({
        id = "craft_fire_charge",
        output = { item = "fire_charge", count = 1 },
        ingredients = {
            { item = "gunpowder", count = 2 },
            { item = "coal", count = 1 },
        },
        category = "weapon",
    })
-- 2.22) 钓鱼竿 / 重锤 / 风弹 + 材料链（线 / 旋风棒 / 重质核心）
-- ★ 原版配方链需要的蜘蛛（线）、旋风怪（旋风棒）、试炼密室（重质核心）
--   在模组里都没有对应物，所以两个材料按"火药先例"给替代来源；
--   钓鱼竿 / 风弹 / 重锤本体则是 1:1 的原版配方。
    AddCraft({
        id = "craft_string",
        output = { item = "string", count = 2 },
        ingredients = { { item = "white_wool", count = 1 } },
        category = "material",
    })
    AddCraft({
        id = "craft_breeze_rod",
        output = { item = "breeze_rod", count = 1 },
        ingredients = {
            { item = "knockback_stick", count = 1 },
            { item = "gunpowder", count = 2 },
        },
        category = "material",
    })
    AddCraft({
        id = "craft_heavy_core",
        output = { item = "heavy_core", count = 1 },
        ingredients = {
            { item = "diamond", count = 4 },
            { item = "copper_ingot", count = 4 },
        },
        category = "material",
    })
    AddCraft({
        id = "craft_fishing_rod",
        output = { item = "fishing_rod", count = 1 },
        -- 原版是"两木棍斜对 + 一根线"的定形配方；这里改成无序材料表（2 木棍 + 1 线），
        -- 材料与数量一致，避免 pattern/key 的字母映射出问题。
        ingredients = {
            { item = "stick", count = 2 },
            { item = "string", count = 1 },
        },
        category = "weapon",
    })
    AddCraft({
        id = "craft_wind_charge",
        output = { item = "wind_charge", count = 4 },
        ingredients = { { item = "breeze_rod", count = 1 } },
        category = "weapon",
    })
    AddCraft({
        id = "craft_mace",
        output = { item = "mace", count = 1 },
        pattern = { "B", "H" },
        key = {
            B = { item = "breeze_rod" },
            H = { item = "heavy_core" },
        },
        category = "weapon",
    })
-- 2.96) 床 / 书架 / 附魔台 / 铁砧
    local BED_COLORS = {
        "white", "orange", "magenta", "light_blue", "yellow", "lime",
        "pink", "gray", "light_gray", "cyan", "purple", "blue",
        "brown", "green", "red", "black",
    }
    for i = 1, #BED_COLORS do
        local color = BED_COLORS[i]
        AddCraft({
            id = "craft_" .. color .. "_bed",
            output = { item = color .. "_bed", count = 1 },
            pattern = { "WWW", "PPP" },
            key = { W = { item = color .. "_wool" }, P = { tag = "planks" } },
            category = "functional",
        })
    end
    AddCraft({
        id = "craft_bookshelf",
        output = { item = "bookshelf", count = 1 },
        pattern = { "PPP", "BBB", "PPP" },
        key = { P = { tag = "planks" }, B = { item = "book" } },
        category = "functional",
    })
    AddCraft({
        id = "craft_enchanting_table",
        output = { item = "enchanting_table", count = 1 },
        pattern = { " B ", "DOD", "OOO" },
        key = { B = { item = "book" }, D = { item = "diamond" }, O = { item = "obsidian" } },
        category = "functional",
    })
    AddCraft({
        id = "craft_anvil",
        output = { item = "anvil", count = 1 },
        pattern = { "BBB", " I ", "III" },
        key = { B = { item = "iron_block" }, I = { item = "iron_ingot" } },
        category = "functional",
    })
-- 3) 熔炼：矿石 -> 锭 / 圆石 -> 石头 / 深板岩圆石 -> 深板岩
    for i = 1, #SMELT do
        local pair = SMELT[i]
        AddSmelt({
            id = "smelt_" .. pair[1],
            input = pair[1],
            output = pair[2],
            fuel = "coal",
            fuelCount = 1,
        })
    end
-- 4) 原木 -> 木炭
    for i = 1, #WOODS do
        local wood = WOODS[i]
        AddSmelt({
            id = "charcoal_" .. wood[1],
            input = "biomes_" .. wood[1] .. "_log",
            output = "charcoal",
            fuel = "coal",
            fuelCount = 1,
        })
    end
-- 5) 食物链：生肉 -> 熟肉
    local COOK = {
        { "beef",       "cooked_beef" },
        { "porkchop",   "cooked_porkchop" },
        { "chicken",    "cooked_chicken" },
        { "mutton",     "cooked_mutton" },
        { "rabbit",     "cooked_rabbit" },
        { "cod",        "cooked_cod" },
        { "salmon",     "cooked_salmon" },
        { "potato",     "baked_potato" },
    }
    for i = 1, #COOK do
        AddSmelt({
            id = "cook_" .. COOK[i][1],
            input = COOK[i][1],
            output = COOK[i][2],
            fuel = "coal",
            fuelCount = 1,
        })
    end
    AddCraft({
        id = "craft_jack_o_lantern",
        output = { item = "jack_o_lantern", count = 1 },
        ingredients = { { item = "pumpkin", count = 1 }, { item = "torch", count = 1 } },
        category = "functional",
    })
    AddCraft({
        id = "craft_nether_bricks",
        output = { item = "nether_bricks", count = 1 },
        pattern = { "NN", "NN" },
        key = { N = { item = "nether_brick" } },
        category = "block",
    })
    AddSmelt({
        id = "smelt_netherrack_brick",
        input = "netherrack",
        output = "nether_brick",
        fuel = "coal",
        fuelCount = 1,
    })
    R.count = made
    LogLine("default recipes: " .. tostring(made) .. " ok, "
        .. tostring(failed) .. " failed"
        .. "  craft=" .. tostring(#C.recipes)
        .. " smelt=" .. tostring(#S.recipes))
    return made
end
-- 加载期就注册好：其它模组即使在自己的 Load 里立刻查询也能查到
R.RegisterDefaults()
