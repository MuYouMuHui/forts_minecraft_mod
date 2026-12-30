-- 08_jei_data.lua —— 自 08_jei.lua 拆出（原 343-976 行）
-- 共享状态经全局环境表 MCF_JEI_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_JEI_ENV
local JEI = E.JEI
local LogLine = E.LogLine
local UI = E.UI
local __MCF_SCOPE = E.__MCF_SCOPE
-- 以下为原 08_jei.lua 原文（未改动，除标注处）
local GROUP_BLOCK = 1
local GROUP_FUNCTIONAL = 2
local GROUP_ARMOR = 3
local GROUP_SWORD = 4
local GROUP_TOOL = 5
local GROUP_BOW = 6
local GROUP_OTHER_WEAPON = 7
local GROUP_AMMO = 8
local GROUP_FOOD = 9
local GROUP_MISC = 10
-- 药水组：跟食物同属"能消费的东西"，排在食物后面、杂项前面
local GROUP_POTION = 11
-- 附魔书组：排在药水之后、杂项之前。附魔书每个等级各是一件独立物品
-- （ench_book_<词条>_<等级>，满级那本不带等级后缀，见 _MCF_enchant/02_register.lua），
-- 一共 129 件。不单独成组的话它们会落进 GROUP_MISC，按物品名字母序和
-- 桶 / 打火石这些杂物混在一起，翻起来毫无规律。
local GROUP_ENCH_BOOK = 12
-- 附魔书的组内次序：按词条分组（剑 -> 工具 -> 全物品 -> 弓 -> 弩 -> 三叉戟 -> 护甲 -> 重锤 -> 钓竿），
-- 同词条内按等级升序。这张表与 sid.lua 的 MCF_ENCH.Register 清单顺序一致。
local ENCH_BOOK_ORDER = {
    sharpness = 1, smite = 2, bane_of_arthropods = 3,
    knockback = 4, fire_aspect = 5, looting = 6,
    sweeping = 7, lunge = 8,
    efficiency = 9, silk_touch = 10, fortune = 11,
    unbreaking = 12, mending = 13, vanishing_curse = 14,
    power = 15, punch = 16, flame = 17, infinity = 18,
    quick_charge = 19, piercing = 20, multishot = 21,
    loyalty = 22, impaling = 23, channeling = 24, riptide = 25,
    protection = 26, fire_protection = 27, projectile_protection = 28,
    blast_protection = 29, feather_falling = 30, thorns = 31,
    respiration = 32, aqua_affinity = 33, depth_strider = 34,
    frost_walker = 35, soul_speed = 36, swift_sneak = 37, binding_curse = 38,
    density = 39, breach = 40, wind_burst = 41,
    lure = 42, luck_of_the_sea = 43,
}
-- 药水在组内的次序：先普通，再喷溅；同族按色表顺序
local POTION_FORM_ORDER = { potion = 1, splash = 2 }
-- 药水在组内的次序按**效果**排，同一种效果的普通 / 喷溅挨在一起。
-- 开头是水瓶（基底），然后是各色效果药水。
-- ★ water 必须登记：漏了会落到兜底 500，水瓶就会排到所有药水后面。
local POTION_COLOR_ORDER = {
    water = 1,
    swiftness = 10, slowness = 11,
    jump_boost = 12,
    strength = 13,
    instant_health = 14, instant_damage = 15,
    poison = 16,
    regeneration = 17, weakness = 18,
    fire_resistance = 19,
    water_breathing = 20,
    night_vision = 21, invisibility = 22,
    slow_falling = 23,
    turtle_i = 30, turtle_ii = 31,
}
-- 工具按用途排，镐在最前、锄在最后
-- ★ 剪刀（tool = "shears"）显式登记在锄后面：用户要求的顺序是
--   "剪刀 → 弓 → 弩 → 击退棒 → 盾牌 → 箭"，剪刀在巴掌大的工具组里排最后，
--   紧接着就是弓（BOW 组）。不写这一条它会落到兜底 9（= 900 + 材质），
--   虽然眼下结果一样，但以后加任何 tool 类型都可能把它挤到中间去。
local TOOL_ORDER = { pickaxe = 1, axe = 2, shovel = 3, hoe = 4, shears = 5 }
-- 其它武器（非剑非弓）组内次序：弩 -> 击退棒 -> 盾牌 -> 长矛（7 材质）。
-- ★ 以前这一组和其它武器一样只按材质排，7 把长矛（材质 1..7）正好插在
--   弓与弩之间，JEI 里看到的是 剪刀 → 弓 → 木/石/铜/铁/金/钻/下界合金长矛
--   → 弩 → 击退棒 → 盾牌 → 箭。用户要的六件相对顺序是
--   剪刀 → 弓 → 弩 → 击退棒（烈焰棒外观）→ 盾牌 → 箭，
--   所以给这几种武器显式档位、长矛整体退到它们后面（箭仍在最末的弹药组）。
local WEAPON_ORDER = { crossbow = 1, knockback = 2, shield = 3, spear = 10 }
-- 护甲按穿戴顺序：头 -> 胸 -> 腿 -> 脚
local ARMOR_ORDER = { head = 1, chest = 2, legs = 3, feet = 4 }
-- 功能方块：和原版背包一个顺序。
-- ★ 末影箱必须紧跟箱子（= 3），否则 rank 落到兜底 90，再按名字排序时
-- "ender_chest" 正好插进 cyan_bed 与 gray_bed 之间 —— 看起来像随机乱入。
local FUNCTIONAL_ORDER = {
    crafting_table = 1, chest = 2, ender_chest = 3, furnace = 4,
-- 附魔三设备跟在熔炉后面：附魔台 -> 铁砧 -> 书架（书架是耗材，放最后）
    enchanting_table = 5, anvil = 6, bookshelf = 7,
}
-- 材质顺序：木头 -> 石头 -> 铜 -> 铁 -> 金 -> 钻石 -> 下界合金。
-- 不能拿物品定义里的 tier 排：石头和铜的 tier 都是 2，同分再按名字排会把 copper_*
-- 排到 stone_* 前面（就是"锄头/工具材质乱序"的根因）。所以一律按名字前缀查这张表。
local MATERIAL_ORDER = {
    wooden = 1, stone = 2, copper = 3, iron = 4, golden = 5, diamond = 6, netherite = 7,
}
-- 树种顺序（原木 / 木板 / 树叶 / 树苗共用），同一树种内 原木 -> 木板 -> 树叶 -> 树苗
local WOOD_ORDER = { oak = 1, spruce = 2, birch = 3, jungle = 4, acacia = 5, dark_oak = 6, cherry = 7 }
local WOOD_KIND = { log = 1, planks = 2, leaves = 3, sapling = 4 }
-- 矿石与金属的先后：煤 -> 铜 -> 铁 -> 金 -> 红石 -> 青金石 -> 钻石 -> 绿宝石 -> 下界合金
local ORE_ORDER = {
    coal = 1, copper = 2, iron = 3, gold = 4, redstone = 5,
    lapis = 6, diamond = 7, emerald = 8, netherite = 9,
}
-- 岩石：基岩必须排第一位（挖不动的边界方块放最前），然后石头 -> 圆石 -> 深板岩一族
local ROCK_ORDER = {
    bedrock = 1, stone = 2, cobblestone = 3,
    deepslate_top = 4, deepslate = 5, cobbled_deepslate = 6, dirt = 7,
}
-- 材料组（锭 / 粒 / 宝石 / 燃料）：先粗料，再锭，再粒，最后宝石与杂项
local MISC_ORDER = {
    coal = 1, charcoal = 2,
    raw_copper = 3, raw_iron = 4, raw_gold = 5, ancient_debris = 6,
    copper_ingot = 7, iron_ingot = 8, gold_ingot = 9,
    iron_nugget = 10, gold_nugget = 11,
    netherite_scrap = 12, netherite_ingot = 13,
    diamond = 20, emerald = 21, lapis_lazuli = 22, redstone = 23,
-- 烈焰粉 / 火药（v0.8.1 新增材料）：跟在宝石那一段后面、木棍之前 ——
-- 它们和红石一样属于"磨成粉的原料"，排在最后那堆杂项（桶 / 火焰弹 / 打火石）
-- 前面才不会显得随机乱入。
    blaze_powder = 24, gunpowder = 25,
    stick = 30, totem_of_undying = 31,
}
local function Lower(value)
    if type(value) ~= "string" then return "" end
    return string.lower(value)
end
function JEI.GroupOf(def)
    if type(def) ~= "table" then return GROUP_MISC end
    local item = Lower(def.item)
    local cat = Lower(def.category)
-- 附魔书必须排在最前：它们 category = "item"，不先拦就会掉进 GROUP_MISC
    if string.find(item, "^ench_book_", 1) ~= nil then return GROUP_ENCH_BOOK end
    if cat == "food" or def.food ~= nil or def.heal ~= nil then return GROUP_FOOD end
    if cat == "potion" or def.potionBase ~= nil then return GROUP_POTION end
    if cat == "armor" or def.armor ~= nil then return GROUP_ARMOR end
    if cat == "ammo" then return GROUP_AMMO end
    -- 工具判定必须排在武器判定**前面**：锄头同时带 weapon="hoe" 和 tool="hoe"，
    -- 先判武器的话它会掉进"其它武器"组、排到弓后面去，而用户要的是锄跟在锹后面。
    if cat == "tool" or def.tool ~= nil then return GROUP_TOOL end
    local weapon = Lower(def.weapon)
    if weapon == "bow" then return GROUP_BOW end
    if weapon == "sword" then return GROUP_SWORD end
    if weapon ~= "" then return GROUP_OTHER_WEAPON end
    if cat == "weapon" then
        -- 没写 weapon 形状的武器：名字带 bow 的算弓，其余归剑那一档
        if string.find(item, "bow", 1, true) ~= nil then return GROUP_BOW end
        return GROUP_SWORD
    end
    -- 弹药（箭）在物品系统里没有 weapon 字段，靠名字兜住
    if string.find(item, "arrow", 1, true) ~= nil then return GROUP_AMMO end
    if cat == "functional" then return GROUP_FUNCTIONAL end
    -- 金属块（iron_block）归方块组，和矿石/木材一起排；锭/粒/宝石才是"材料"
    if cat == "metal" then
        if string.find(item, "_block", 1, true) ~= nil then return GROUP_BLOCK end
        return GROUP_MISC
    end
    -- 矿石 / 岩石 / 泥土 / 木材 全部算方块（以前 ore 落进 else 分支侥幸对了，
    -- log/planks/leaves/sapling 则靠名字摸进 GROUP_BLOCK，现在写明白）
    if cat == "ore" or cat == "rock" or cat == "soil" then return GROUP_BLOCK end
    if cat == "log" or cat == "planks" or cat == "leaves" or cat == "sapling" then return GROUP_BLOCK end
    if cat == "item" then return GROUP_MISC end
    return GROUP_BLOCK
end
-- 材质档位：先看名字前缀（wooden_/stone_/copper_…），没有前缀再退回物品定义里的 tier。
local function MaterialRank(def, item)
    local prefix = string.match(Lower(item), "^([a-z_]-)_")
    if prefix ~= nil and MATERIAL_ORDER[prefix] ~= nil then return MATERIAL_ORDER[prefix] end
    local tier = tonumber(def.tier)
    if tier ~= nil then return 50 + tier end
    return 99
end
-- 方块组内部次序（数值越小越靠前）：
-- 0~ 岩石/泥土（基岩第一）
-- 100~ 木材：原木 -> 木板 -> 树叶 -> 树苗，树种按 WOOD_ORDER
-- 200~ 矿石：材质按 ORE_ORDER，同材质先普通矿、再深板岩矿
-- 300~ 金属块：按 ORE_ORDER
-- 400~ 爆炸物（TNT），排在一切建筑方块之后
-- 500~ 染色方块（16 色羊毛 / 16 色床），按颜色名 + 色序排
-- 900~ 其它方块（按名字）
-- ★ 羊毛和床以前落在兜底 900，靠名字排序 —— 于是 tnt（t）夹在 red（r）和
-- white（w）之间，正好插到羊毛 / 床的队伍中间。现在给它们独立档位，
-- TNT 就固定跟在建筑方块后面，不再随字母漂。
local DYE_COLORS = {
    white = 1, orange = 2, magenta = 3, light_blue = 4, yellow = 5, lime = 6,
    pink = 7, gray = 8, light_gray = 9, cyan = 10, purple = 11, blue = 12,
    brown = 13, green = 14, red = 15, black = 16,
}
-- 爆炸物：只有 TNT 一个，但留成表方便以后加。
local BLOCK_EXPLOSIVE_ORDER = { tnt = 1 }
local function BlockRank(def, item)
    local name = Lower(item)
    if ROCK_ORDER[name] ~= nil then return ROCK_ORDER[name] end
    local short = string.gsub(name, "^biomes_", "")
    local wood, kind = string.match(short, "^(%a[%a_]-)_(log)$")
    if wood == nil then wood, kind = string.match(short, "^(%a[%a_]-)_(planks)$") end
    if wood == nil then wood, kind = string.match(short, "^(%a[%a_]-)_(leaves)$") end
    if wood == nil then wood, kind = string.match(short, "^(%a[%a_]-)_(sapling)$") end
    if wood ~= nil then
        local w = WOOD_ORDER[wood] or 90
        return 100 + w * 10 + (WOOD_KIND[kind] or 9)
    end
    local mat = string.match(short, "^(%a+)_ore$")
    if mat ~= nil then
        return 200 + (ORE_ORDER[mat] or 90) * 10
    end
    mat = string.match(short, "^deepslate_(%a+)_ore$")
    if mat ~= nil then
        -- 深板岩矿跟同材质的普通矿挨着，排在它后面
        return 200 + (ORE_ORDER[mat] or 90) * 10 + 1
    end
    mat = string.match(short, "^(%a+)_block$")
    if mat ~= nil then
        return 300 + (ORE_ORDER[mat] or 90) * 10
    end
-- 爆炸物：固定排在建筑方块之后、染色方块之前
    local boom = BLOCK_EXPLOSIVE_ORDER[name]
    if boom ~= nil then return 400 + boom end
-- 染色方块：羊毛在前（501~516），床在后（601~616），各自按色序。
-- ★ 必须用 %a[%a_]- 而不是 %a+：light_blue / light_gray 这两个颜色名自带下划线，
-- %a+ 匹配不到它们，会直接掉进兜底 900 —— 那两张就又会跑到队伍末尾。
    local color = string.match(short, "^(%a[%a_]-)_wool$")
    if color ~= nil then return 500 + (DYE_COLORS[color] or 90) end
    color = string.match(short, "^(%a[%a_]-)_bed$")
    if color ~= nil then return 600 + (DYE_COLORS[color] or 90) end
    return 900
end
-- 组内的次序：方块走 BlockRank，工具/护甲按用途+材质，武器按材质，其余按固定表
function JEI.GroupRank(def)
    local group = JEI.GroupOf(def)
    local item = Lower(def.item)
    if group == GROUP_BLOCK then return BlockRank(def, item) end
    if group == GROUP_FUNCTIONAL then return FUNCTIONAL_ORDER[item] or 90 end
    if group == GROUP_TOOL then
        local order = TOOL_ORDER[Lower(def.tool)] or 9
        return order * 100 + MaterialRank(def, item)
    end
    if group == GROUP_ARMOR then
        local order = ARMOR_ORDER[Lower(def.armor)] or 9
        return order * 100 + MaterialRank(def, item)
    end
    -- 剑 / 弓 / 弹药：一律按材质顺序（以前剑按伤害排，金剑伤害 4 会跑到
    -- 木剑旁边，用户要的是"金"在"铁"后面）
    if group == GROUP_SWORD or group == GROUP_BOW or group == GROUP_AMMO then
        return MaterialRank(def, item)
    end
    -- 其它武器：按武器类型（WEAPON_ORDER），同类型再按材质
    if group == GROUP_OTHER_WEAPON then
        local w = WEAPON_ORDER[Lower(def.weapon)]
        if w ~= nil then return w * 100 + MaterialRank(def, item) end
        -- 没登记的武器形状：排在已登记武器之后、长矛之前
        return 500 + MaterialRank(def, item)
    end
    -- 药水：先瓶型（瓶装 -> 喷溅），同瓶型内再按色表顺序。
    -- 以前是先色后瓶型：同一种效果的普通 / 喷溅挨着，但要对比"所有喷溅药水"
    -- 得整段翻。现在的顺序是：全部瓶装排一段、全部喷溅排一段。
    if group == GROUP_POTION then
        local form = POTION_FORM_ORDER[Lower(def.potionKind) or "potion"] or 1
        local color = POTION_COLOR_ORDER[Lower(def.potionBase)] or 500
        return form * 1000 + color
    end
-- 附魔书：词条顺序 * 100 + 等级。等级从 id 尾部的 _<n> 取；
-- 满级那本不带后缀，用定义里的 enchLevel（注册时写入）兜底，再不行按 1。
    if group == GROUP_ENCH_BOOK then
        local body = string.sub(item, #("ench_book_") + 1)
        local base, digits = string.match(body, "^(.+)_(%d+)$")
        local level = 1
        if digits ~= nil then
            level = math.floor(tonumber(digits) or 1)
        else
            base = body
            local tag = tonumber(def.enchLevel)
            if tag ~= nil then level = math.floor(tag) end
        end
        local order = ENCH_BOOK_ORDER[base] or 90
        return order * 100 + level
    end    local rank = MISC_ORDER[item]
    if rank ~= nil then return rank end
    return 500
end
function JEI.LessItem(a, b)
    local ga, gb = JEI.GroupOf(a), JEI.GroupOf(b)
    if ga ~= gb then return ga < gb end
    local ra, rb = JEI.GroupRank(a), JEI.GroupRank(b)
    if ra ~= rb then return ra < rb end
    return tostring(a.item or "") < tostring(b.item or "")
end
-- 图鉴收录判断：按配置决定是否收录附魔书，再查物品可用性。
function JEI.ItemVisible(def)
    if type(def) ~= "table" then return false end
    local item = def.item
    local s = JEI.settings or JEI.ApplySettings()
    if s.showEnchBooks == false and type(item) == "string"
        and string.find(item, "^ench_book_", 1) ~= nil then
        return false
    end
    if type(item) == "string" and type(MCFItems) == "table"
        and type(MCFItems.IsAvailable) == "function" then
        return MCFItems.IsAvailable(item) == true
    end
    return true
end
-- 数据 -----------------------------------------------------------------------
function JEI.LoadItems()
    local out, seen = {}, {}
    local list = __MCF_SCOPE.CallItems("mcf_items_list")
    if type(list) == "table" then
        for i = 1, #list do
            local it = list[i]
            if type(it) == "table" and type(it.item) == "string" and not seen[it.item]
                and JEI.ItemVisible(it) then
                seen[it.item] = true
                out[#out + 1] = it
            end
        end
    end
    local cfg = nil
    if type(MCFItems) == "table" and type(MCFItems.Config) == "table" then
        cfg = MCFItems.Config.Items
    end
    if type(cfg) == "table" then
        for name, def in pairs(cfg) do
            if type(name) == "string" and not seen[name] then
                seen[name] = true
                -- 把配置表里的分类字段一起带过来：排序靠 category / tool / weapon /
                -- armor / food / tier 这些字段分组，缺了它们就全被当成方块了。
                local entry = { item = name }
                if type(def) == "table" then
                    for k, v in pairs(def) do
                        entry[k] = v
                    end
                end
                if type(entry.label) ~= "string" or entry.label == "" then
                    entry.label = name
                end
                entry.item = name
                if JEI.ItemVisible(entry) then out[#out + 1] = entry end
            end
        end
    end
    table.sort(out, JEI.LessItem)
    JEI.items = out
    JEI.top = 1
    return out
end
function JEI.ItemLabel(name)
    local labels = UI.itemLabels or {}
    if type(labels[name]) == "string" and labels[name] ~= "" then return labels[name] end
    return tostring(name or "")
end
function JEI.ItemDesc(name)
    local descs = UI.itemDescriptions or {}
    if type(descs[name]) == "string" and descs[name] ~= "" then return descs[name] end
    return nil
end
-- tag（如 planks）-> 一个能代表它的物品名
-- 木板 / 原木这类"标签材料"在 JEI 里必须画成**具体物品**，否则那几格只能靠
-- 下面的模糊匹配乱猜（匹配不到就退成万能格纹，看着像贴图丢了）。用户指定示例统一用
-- 橡木：木板 -> 橡木木板、原木 -> 橡木原木。左键点橡木木板时，所有"~planks"配方
-- （工作台 / 箱子 / 木棍 / 木制工具）也会跟着列出来，靠的就是这里。
local TAG_EXAMPLE = {
    planks = "oak_planks",
    plank = "oak_planks",
    wood = "oak_planks",
    logs = "biomes_oak_log",
    log = "biomes_oak_log",
    cobble = "cobblestone",
    coal_any = "coal",             -- 煤炭或木炭标签取煤炭作代表
    cobblestone = "cobblestone",
    stone = "stone",
    woods = "oak_planks",
}
function JEI.TagLookup(tag)
    if type(tag) ~= "string" or tag == "" then return nil end
    local key = string.lower(tag)
    local sample = TAG_EXAMPLE[key]
    if type(sample) == "string" then return sample end
    if string.sub(key, -1) == "s" then
        sample = TAG_EXAMPLE[string.sub(key, 1, #key - 1)]
        if type(sample) == "string" then return sample end
    end
    local keys = { key }
    if string.sub(key, -1) == "s" then keys[#keys + 1] = string.sub(key, 1, #key - 1) end
    local list = JEI.items or {}
    for i = 1, #list do
        local name = list[i].item
        if type(name) == "string" then
            local lower = string.lower(name)
            for k = 1, #keys do
                if string.find(lower, keys[k], 1, true) ~= nil then return name end
            end
        end
    end
    return nil
end
function JEI.QueryRevision()
    local craft = tonumber(__MCF_SCOPE.CallFunctions("mcf_craft_revision", {}))
    local smelt = tonumber(__MCF_SCOPE.CallFunctions("mcf_smelt_revision", {}))
    if craft == nil or smelt == nil then return nil end
    return craft .. ":" .. smelt
end
-- 扁平快照还原 ---------------------------------------------------------------
-- 配方数据在 _MCF_world 进程里，客户端只能通过跨模组 CallScript 拿。那边的
-- recipe.cells 是三层嵌套表（配方数组 -> 行数组 -> 格子表），过引擎的 LuaObject
-- 转换会被截断，客户端收到的常常是空表 —— 这就是「物品列表正常、点进去一条
-- 配方都没有」的原因。所以服务端另外提供 mcf_craft_flat / mcf_smelt_flat：
-- 每条配方压成一行字符串，只传一层字符串数组，这里再拆回原来的结构，
-- 下游的 RecipesFor / RecipeCells / RefreshRecipes / HitAt 完全不用改。
local FLAT_SEP = "|"
local FLAT_CELL = ";"
local FLAT_ITEM = ","
local FLAT_KV = ":"
local FLAT_TAG = "~"
local function SplitText(text, sep)
    local out = {}
    text = tostring(text or "")
    local start = 1
    while true do
        local pos = string.find(text, sep, start, true)
        if pos == nil then
            out[#out + 1] = string.sub(text, start)
            return out
        end
        out[#out + 1] = string.sub(text, start, pos - 1)
        start = pos + #sep
    end
end
local function ParseCount(text, fallback)
    local n = tonumber(text)
    if n == nil then return fallback or 1 end
    n = math.floor(n)
    if n < 1 then return fallback or 1 end
    return n
end
-- "item:count" / "~tag:count" -> { item=, tag=, count= }；空段返回 nil
local function ParseFlatCell(token)
    if type(token) ~= "string" or token == "" then return nil end
    local name, count = string.match(token, "^(.-):(%d+)$")
    if name == nil then
        name, count = token, "1"
    end
    if name == "" then return nil end
    local cell = { count = ParseCount(count, 1) }
    if string.sub(name, 1, 1) == FLAT_TAG then
        cell.tag = string.sub(name, 2)
        if cell.tag == "" then return nil end
    else
        cell.item = name
    end
    return cell
end
function JEI.ParseFlatCraft(line)
    if type(line) ~= "string" or line == "" then return nil end
    local f = SplitText(line, FLAT_SEP)
    if f[1] ~= "craft" then return nil end
    local outputItem = f[3]
    if type(outputItem) ~= "string" or outputItem == "" then return nil end
    local rec = {
        id = f[2],
        output = { item = outputItem, count = ParseCount(f[4], 1) },
    }
    local width = math.max(1, math.min(3, ParseCount(f[5], 3)))
    local height = math.max(1, math.min(3, ParseCount(f[6], 3)))
    rec.width = width
    rec.height = height
    local rawCells = SplitText(f[7] or "", FLAT_CELL)
    local cells = {}
    for r = 1, height do
        cells[r] = {}
        for c = 1, width do
            cells[r][c] = ParseFlatCell(rawCells[(r - 1) * width + c])
        end
    end
    rec.cells = cells
    -- 第 9 字段：有序 / 无序（服务端 recipe.pattern ~= nil 就是有序）。老服务端不发这个
    -- 字段，读不到就按"有 pattern 格子"当有序 —— 布局宽度 width/height 已经能反映出来。
    rec.shaped = (f[9] ~= "u")
    local rawIngredients = SplitText(f[8] or "", FLAT_ITEM)
    local ingredients = {}
    for i = 1, #rawIngredients do
        local ing = ParseFlatCell(rawIngredients[i])
        if ing ~= nil then ingredients[#ingredients + 1] = ing end
    end
    rec.ingredients = ingredients
    return rec
end
function JEI.ParseFlatSmelt(line)
    if type(line) ~= "string" or line == "" then return nil end
    local f = SplitText(line, FLAT_SEP)
    if f[1] ~= "smelt" then return nil end
    local outputItem = f[3]
    if type(outputItem) ~= "string" or outputItem == "" then return nil end
    return {
        id = f[2],
        output = { item = outputItem, count = ParseCount(f[4], 1) },
        input = ParseFlatCell(f[5]),
        fuel = ParseFlatCell(f[6]),
    }
end
-- 把一层的字符串数组还原成配方表；一条都解析不出来时返回 nil（好让调用方回退）
local function ParseFlatList(texts, parser)
    if type(texts) ~= "table" then return nil end
    local out = {}
    for i = 1, #texts do
        local rec = parser(texts[i])
        if rec ~= nil then out[#out + 1] = rec end
    end
    if #out == 0 then return nil end
    return out
end
-- 单字符串通道：服务端把整张配方表拼成 "\n" 分隔的一段文本。
-- 跨模组返回字符串最稳（不用赌引擎怎么序列化表），所以这条排在最前面试。
local function ParseFlatText(text, parser)
    if type(text) ~= "string" or text == "" then return nil end
    local out = {}
    local lines = SplitText(text, "\n")
    for i = 1, #lines do
        local line = lines[i]
        if line ~= "" then
            local rec = parser(line)
            if rec ~= nil then out[#out + 1] = rec end
        end
    end
    if #out == 0 then return nil end
    return out
end
-- 分块拉取：整表一次性过桥被引擎截断时（拿到空表），按 offset/limit 逐块取。
-- 块大小取 24：够小能过、够大不至于几百次调用。
local FLAT_CHUNK = 24
local function PullFlatChunks(fnName, parser)
    local out = {}
    local offset = 0
    local guard = 0
    while guard < 128 do
        guard = guard + 1
        local chunk = __MCF_SCOPE.CallFunctions(fnName, { offset, FLAT_CHUNK })
        if type(chunk) ~= "table" or #chunk == 0 then break end
        for i = 1, #chunk do
            local rec = parser(chunk[i])
            if rec ~= nil then out[#out + 1] = rec end
        end
        if #chunk < FLAT_CHUNK then break end
        offset = offset + #chunk
    end
    if #out == 0 then return nil end
    return out
end
-- 通道自检：服务端返回的短字符串，配方为空时直接铺在面板上（截图就能定位问题）
function JEI.ProbeChannel()
    local text = __MCF_SCOPE.CallFunctions("mcf_jei_probe", {})
    if type(text) == "string" and text ~= "" then
        JEI.probe = text
    elseif type(text) == "number" then
        JEI.probe = tostring(text)
    else
        JEI.probe = "probe(-)"
    end
    return JEI.probe
end
function JEI.LoadRecipes()
-- 四条通道从最稳的往下试：单字符串 -> 字符串数组 -> 分块 -> 老的结构化表
    local flatCraft = ParseFlatText(__MCF_SCOPE.CallFunctions("mcf_craft_flat_text", {}), JEI.ParseFlatCraft)
    local flatSmelt = ParseFlatText(__MCF_SCOPE.CallFunctions("mcf_smelt_flat_text", {}), JEI.ParseFlatSmelt)
    if flatCraft == nil then
        flatCraft = ParseFlatList(__MCF_SCOPE.CallFunctions("mcf_craft_flat", {}), JEI.ParseFlatCraft)
    end
    if flatSmelt == nil then
        flatSmelt = ParseFlatList(__MCF_SCOPE.CallFunctions("mcf_smelt_flat", {}), JEI.ParseFlatSmelt)
    end
    -- 整表空 -> 分块再来一遍（单次返回体过大被截断时的唯一出路）
    if flatCraft == nil then flatCraft = PullFlatChunks("mcf_craft_flat_chunk", JEI.ParseFlatCraft) end
    if flatSmelt == nil then flatSmelt = PullFlatChunks("mcf_smelt_flat_chunk", JEI.ParseFlatSmelt) end
    local craft = flatCraft or __MCF_SCOPE.CallFunctions("mcf_craft_list", {})
    local smelt = flatSmelt or __MCF_SCOPE.CallFunctions("mcf_smelt_list", {})
    JEI.flatCraft = flatCraft ~= nil
    JEI.flatSmelt = flatSmelt ~= nil
    JEI.craftList = (type(craft) == "table") and craft or {}
    JEI.smeltList = (type(smelt) == "table") and smelt or {}
    JEI.revision = JEI.QueryRevision()
    if #JEI.craftList == 0 and #JEI.smeltList == 0 then
        JEI.ProbeChannel()
    else
        JEI.probe = nil
    end
    if JEI.settings and JEI.settings.debug then
        LogLine(string.format("recipes craft=%d(flat=%s) smelt=%d(flat=%s) rev=%s probe=%s",
            #JEI.craftList, tostring(JEI.flatCraft), #JEI.smeltList, tostring(JEI.flatSmelt),
            tostring(JEI.revision), tostring(JEI.probe)))
    end
    return JEI.craftList, JEI.smeltList
end
function JEI.EnsureRecipes()
    local rev = JEI.QueryRevision()
    if JEI.craftList == nil or JEI.smeltList == nil
        or (rev ~= nil and rev ~= JEI.revision) then
        JEI.LoadRecipes()
    end
    -- 酿造配方来自药水模块自己的表，随 REV 一起定期重取
    if JEI.brewList == nil or (rev ~= nil and rev ~= JEI.revision) then
        JEI.LoadBrewRecipes()
    end
end
-- 兜底：按单个物品问一次（返回体只有几条配方，跨模组调用比全量表可靠）
function JEI.QueryRecipesFor(item)
    if type(item) ~= "string" or item == "" then return {} end
    local out, seen = {}, {}
    local function push(kind, role, rec)
        if type(rec) ~= "table" then return end
        local id = tostring(rec.id or rec.output and rec.output.item or "") .. "|" .. kind .. "|" .. role
        if seen[id] then return end
        seen[id] = true
        out[#out + 1] = { kind = kind, rec = rec, role = role }
    end
    local craft = __MCF_SCOPE.CallFunctions("mcf_craft_find", { item })
    if type(craft) == "table" then
        for i = 1, #craft do push("craft", "make", craft[i]) end
    end
    local smelt = __MCF_SCOPE.CallFunctions("mcf_smelt_find", { item })
    if type(smelt) == "table" then
        for i = 1, #smelt do push("smelt", "make", smelt[i]) end
    end
    if JEI.settings and JEI.settings.debug then
        LogLine(string.format("recipe query %s -> %d", tostring(item), #out))
    end
    return out
end
-- 酿造配方：直接读药水模块的配方表（同进程，不用跨模组通道）。
-- 每条压成 kind = "brew" 的条目，字段形状与合成 / 熔炼一致：
-- cells 里只放"基底"和"材料"两格，RefreshRecipes 按酿造布局摆位。
function JEI.LoadBrewRecipes()
    local potions = (type(MCFModules) == "table") and MCFModules.potions or nil
    local PT = (type(potions) == "table") and potions.Potions or nil
    if type(PT) ~= "table" or type(PT.BrewRecipeList) ~= "function" then
        JEI.brewList = {}
        return JEI.brewList
    end
    local ok, raw = MCF_Invoke(PT.BrewRecipeList)
    if not ok or type(raw) ~= "table" then
        JEI.brewList = {}
        return JEI.brewList
    end
    local out = {}
    -- 同一个产物只留一条配方：水瓶直接起步的那条优先，
    -- 走不通（瞬间伤害 / 隐身 / 神龟II / 虚弱）才退回逆转那条。
    local best = {}
    local i
    for i = 1, #raw do
        local row = raw[i]
        if type(row) == "table" and type(row.base) == "string"
            and type(row.material) == "string" and type(row.output) == "string" then
            local prev = best[row.output]
            -- 优先级：水瓶起步 > 其它基底
            if prev == nil or (prev.base ~= "water_bottle" and row.base == "water_bottle") then
                best[row.output] = row
            end
        end
    end
    local name, row
    for name, row in pairs(best) do
        out[#out + 1] = {
            id = "brew:" .. row.base .. "+" .. row.material,
            base = { item = row.base, count = 1 },
            material = { item = row.material, count = 1 },
            output = { item = row.output, count = 1 },
            -- 酿造台没有 3x3：给一个单格布局，避免下游按 cells 铺 3x3
            cells = nil,
            ingredients = { { item = row.base, count = 1 },
                { item = row.material, count = 1 } },
            shaped = false,
        }
    end
    -- 排序：按产物名固定，各端翻页顺序一致
    table.sort(out, function(a, b2)
        return tostring(a.output.item) < tostring(b2.output.item)
    end)
    JEI.brewList = out
    return out
end
-- 这条物品的配方：先"怎么做出它"，再"它能拿来做什么"
function JEI.RecipesFor(item)
    if type(item) ~= "string" or item == "" then return {} end
    local out, seen = {}, {}
    -- id 缺失的老配方用下标兜底，避免两条不同配方被当成同一条去重掉
    local function add(kind, rec, role, idx)
        local id = tostring(rec.id or ("#" .. tostring(idx))) .. "|" .. kind .. "|" .. role
        if seen[id] then return end
        seen[id] = true
        out[#out + 1] = { kind = kind, rec = rec, role = role }
    end
    local craft = JEI.craftList or {}
    for i = 1, #craft do
        local rec = craft[i]
        if type(rec) == "table" and type(rec.output) == "table"
            and rec.output.item == item then
            add("craft", rec, "make", i)
        end
    end
    local smelt = JEI.smeltList or {}
    for i = 1, #smelt do
        local rec = smelt[i]
        if type(rec) == "table" then
            if type(rec.output) == "table" and rec.output.item == item then
                add("smelt", rec, "make", i)
            elseif type(rec.input) == "table" and rec.input.item == item then
                add("smelt", rec, "use", i)
            end
        end
    end
    for i = 1, #craft do
        local rec = craft[i]
        if type(rec) == "table" and type(rec.ingredients) == "table" then
            for k = 1, #rec.ingredients do
                local ing = rec.ingredients[k]
                if type(ing) == "table" then
                    local name = ing.item
                    if type(name) ~= "string" or name == "" then
                        name = JEI.TagLookup(ing.tag)
                    end
                    if name == item then
                        add("craft", rec, "use", i)
                        break
                    end
                end
            end
        end
    end
    -- 酿造配方：产物那一侧是"怎么做出它"，基底 / 材料那一侧是"它能用来做什么"
    if JEI.brewList == nil then JEI.LoadBrewRecipes() end
    local brew = JEI.brewList or {}
    for i = 1, #brew do
        local rec = brew[i]
        if type(rec) == "table" and type(rec.output) == "table" then
            if rec.output.item == item then
                add("brew", rec, "make", i)
            elseif type(rec.base) == "table" and rec.base.item == item then
                add("brew", rec, "use", i)
            elseif type(rec.material) == "table" and rec.material.item == item then
                add("brew", rec, "use", i)
            end
        end
    end
    return out
end
-- 配方里的一个格子 ->（精灵, 数量）
function JEI.CellInfo(cell)
    if type(cell) ~= "table" then return nil, 0 end
    local name = cell.item
    if type(name) ~= "string" or name == "" then name = JEI.TagLookup(cell.tag) end
    local count = tonumber(cell.count) or 0
    if name == nil then return nil, count end
    local sprite = (UI.itemSprites or {})[name] or "MCF_GRID_TEX"
    return sprite, count
end
-- 配方格（cells[r][c] = { item=, tag=, count= }）。
-- cells、或 cells 丢了），按 ingredients 的顺序铺一个 3x3，至少能看出材料。
function JEI.RecipeCells(rec)
    if type(rec) ~= "table" then return nil, 3, 3 end
    if type(rec.cells) == "table" then
        return rec.cells,
            math.max(1, math.min(3, tonumber(rec.width) or 3)),
            math.max(1, math.min(3, tonumber(rec.height) or 3))
    end
    local cells = { {}, {}, {} }
    local list = rec.ingredients
    if type(list) ~= "table" then return cells, 3, 3 end
    local idx = 0
    for i = 1, #list do
        local ing = list[i]
        if type(ing) == "table" then
            local n = math.floor(tonumber(ing.count) or 1)
            if n < 1 then n = 1 end
            for _ = 1, n do
                idx = idx + 1
                if idx <= 9 then
                    local r = math.floor((idx - 1) / 3) + 1
                    local c = (idx - 1) % 3 + 1
                    cells[r][c] = ing
                end
            end
        end
    end
    return cells, 3, 3
end
-- 材料一行文字：木材×2 + 木棍×1
function JEI.IngredientText(rec, kind)
    local parts = {}
    local function push(ing)
        if type(ing) ~= "table" or #parts >= 4 then return end
        local name = ing.item
        if type(name) ~= "string" or name == "" then name = JEI.TagLookup(ing.tag) end
        if name == nil then return end
        local n = tonumber(ing.count) or 1
        parts[#parts + 1] = string.format("%s×%d", JEI.ItemLabel(name), n)
    end
    if kind == "smelt" then
        push(rec.input)
        push(rec.fuel)
    elseif type(rec.ingredients) == "table" then
        for i = 1, #rec.ingredients do push(rec.ingredients[i]) end
    end
    if #parts == 0 then return "" end
    return table.concat(parts, " + ")
end
-- 按"字符"截断（UTF-8 中文 3 字节，不能按字节切）
local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"
local function ClipUtf8(text, maxChars)
    text = tostring(text or "")
    local i, count = 1, 0
    while i <= #text do
        local s, e = string.find(text, UTF8_CHAR, i)
        if s == nil then break end
        count = count + 1
        if count > maxChars then return string.sub(text, 1, s - 1) .. ".." end
        i = e + 1
    end
    return text
end
-- 建 / 拆 --------------------------------------------------------------------
-- 导出本文件定义（后续文件经 E 解包）
E.ClipUtf8 = ClipUtf8
