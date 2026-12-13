-- items：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_records -- 本机模块上下文
MCFPlayers = MCFPlayers or {}
__MCF_SCOPE.P = MCFPlayers
-- 副手总开关（config/inventory.lua 的 offhandDisabled）
function __MCF_SCOPE.P.OffhandDisabled()
    local settings = type(MCFActors) == "table" and MCFActors.Settings or nil
    local inv = type(settings) == "table" and settings.Inventory or nil
    return type(inv) == "table" and inv.offhandDisabled == true
end
-- 背包格数：跟随 config.lua 的 Settings.Inventory（默认 3x9 + 9 = 36）。
-- 上限 256 是防御值，正常配置不会碰到。
__MCF_SCOPE.P.MAX_STACK = 64
-- 物品系统查询（名称 / 最大堆叠数都归物品系统管）
__MCF_SCOPE.P.itemMaxStack = {}
__MCF_SCOPE.P.itemLabel = {}
__MCF_SCOPE.P.itemDesc = {}
-- 耐久度上限缓存：物品名 -> 上限（0 = 查过、没有耐久定义）
__MCF_SCOPE.P.itemMaxDur = {}
-- 工具 / 护具信息缓存：物品名 -> { tool=, tier= } / { armor=, mask=, defense= }
__MCF_SCOPE.P.itemTool = {}
__MCF_SCOPE.P.itemArmor = {}
-- 武器 / 食物信息缓存：物品名 -> 伤害 / { food=, heal= }
__MCF_SCOPE.P.itemWeapon = {}
__MCF_SCOPE.P.itemFood = {}
-- 攻击距离缓存：物品名 -> 格数（false = 这个物品没写 reach，走全局值）
__MCF_SCOPE.P.itemReach = {}
-- 击退格数缓存：物品名 -> 格数（false = 这个物品没写 knockbackCells）
__MCF_SCOPE.P.itemKnockback = {}
-- 长矛缓存：攻速 / 最短距离 / 冲锋参数（false = 这个物品不是长矛或没写）
__MCF_SCOPE.P.itemAttackSpeed = {}
__MCF_SCOPE.P.itemMinReach = {}
__MCF_SCOPE.P.itemSpear = {}
-- 物品模块已并入本模组：直接调同环境的全局函数，不再走 MCF_CallScript。
function __MCF_SCOPE.CallItems(fnName, ...)
    local fn = _G[fnName]
    if type(fn) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(fn, ...)
    if not ok then return nil end
    return ret
end
-- 某种物品的最大堆叠数（查物品系统，失败退回 P.MAX_STACK）
function __MCF_SCOPE.P.MaxStackOf(item)
    if type(item) ~= "string" or item == "" then return __MCF_SCOPE.P.MAX_STACK end
    local cached = __MCF_SCOPE.P.itemMaxStack[item]
    if cached ~= nil then return cached end
    local n = tonumber(__MCF_SCOPE.CallItems("mcf_items_max_stack", item))
    if n == nil or n < 1 then return math.floor(__MCF_SCOPE.P.MAX_STACK) end
    n = math.floor(n)
    __MCF_SCOPE.P.itemMaxStack[item] = n
    return n
end
-- 某种物品的耐久度上限（查物品系统）；没有耐久定义的物品返回 0
function __MCF_SCOPE.P.MaxDurOf(item)
    if type(item) ~= "string" or item == "" then return 0 end
    local cached = __MCF_SCOPE.P.itemMaxDur[item]
    if cached ~= nil then return cached end
    local n = tonumber(__MCF_SCOPE.CallItems("mcf_items_max_durability", item)) or 0
    n = math.floor(n)
    if n < 0 then n = 0 end
    __MCF_SCOPE.P.itemMaxDur[item] = n
    return n
end
-- 起床战争局禁用耐久系统：所有扣耐久入口（共同结算 + 本机预测）和耐久显示
-- 都先问这里 —— 床战里工具 / 武器 / 护甲当无限耐久用。
-- 模式读共同 data.mcfMode（Grid.Mode.Current），各端任意时刻结论一致，
-- 所以共同事件里调用也不会产生分叉。查不到模式层时按"未禁用"兜底。
function __MCF_SCOPE.P.DurabilityDisabled()
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table"
        or type(Grid.Mode.Current) ~= "function" then return false end
    local ok, mode = MCF_Invoke(Grid.Mode.Current)
    return ok and tostring(mode) == "bedwars"
end
-- 某种物品的显示名（查物品系统，失败退回物品名）
function __MCF_SCOPE.P.LabelOf(item)
    if type(item) ~= "string" or item == "" then return tostring(item) end
    local cached = __MCF_SCOPE.P.itemLabel[item]
    if cached ~= nil then return cached end
    local label = __MCF_SCOPE.CallItems("mcf_items_label", item)
    if type(label) ~= "string" or label == "" then label = item end
    __MCF_SCOPE.P.itemLabel[item] = label
    return label
end
-- 某种物品的简介（查物品系统；没有就返回 ""）
function __MCF_SCOPE.P.DescriptionOf(item)
    if type(item) ~= "string" or item == "" then return "" end
    local cached = __MCF_SCOPE.P.itemDesc[item]
    if cached ~= nil then return cached end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local desc = ""
    if type(def) == "table" and type(def.description) == "string" then
        desc = def.description
    end
    __MCF_SCOPE.P.itemDesc[item] = desc
    return desc
end
-- 工具 / 护具查询
-- 工具信息：返回 tool, tier（不是工具就是 nil, 0）
-- ★ 剪刀（tool = "shears"）也必须算工具：它靠框架的剪刀×34 羊毛倍率吃饭，
-- 白名单漏掉它 => mcf_api_SetHeldBlock 收到 tool="" => 挖羊毛没有速度加成。
function __MCF_SCOPE.P.ToolOf(item)
    if type(item) ~= "string" or item == "" then return nil, 0 end
    local cached = __MCF_SCOPE.P.itemTool[item]
    if cached ~= nil then return cached.tool, cached.tier end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    if type(def) ~= "table" then return nil, 0 end
    local tool, tier = nil, 0
    if type(def) == "table" then
        if def.tool == "pickaxe" or def.tool == "axe" or def.tool == "shovel"
            or def.tool == "hoe" or def.tool == "shears" then
            tool = def.tool
        end
        tier = math.floor(tonumber(def.tier) or 0)
        if tier < 0 then tier = 0 end
    end
    __MCF_SCOPE.P.itemTool[item] = { tool = tool, tier = tier }
    return tool, tier
end
-- 护具信息：返回 { armor=槽位, mask=遮罩目录, defense=防御, toughness=韧性 }；不是护具返回 nil
function __MCF_SCOPE.P.ArmorOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemArmor[item]
    if cached ~= nil then
        if cached.armor == nil then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local info = { armor = nil, mask = nil, defense = 0, toughness = 0 }
    if type(def) == "table" and type(def.armor) == "string" then
        local slot = def.armor
        if slot == "head" or slot == "chest" or slot == "legs" or slot == "feet" then
            info.armor = slot
            info.mask = def.armorMask
            if type(info.mask) ~= "string" or info.mask == "" then info.mask = "iron" end
            info.defense = math.floor(tonumber(def.defense) or 1)
-- 护甲韧性（原版 toughness，）：旧定义没写按 0
            info.toughness = math.floor(tonumber(def.toughness) or 0)
        end
    end
    __MCF_SCOPE.P.itemArmor[item] = info
    if info.armor == nil then return nil end
    return info
end
-- 武器伤害：物品名 -> 伤害值；不是武器返回 nil
function __MCF_SCOPE.P.WeaponOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemWeapon[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local damage = nil
    if type(def) == "table" and type(def.weapon) == "string" and def.weapon ~= "" then
        damage = math.floor(tonumber(def.damage) or 0)
        if damage < 1 then damage = nil end
    end
    __MCF_SCOPE.P.itemWeapon[item] = damage or false
    return damage
end
-- 近战攻击距离（格）：物品定义里的 reach 字段；没写返回 nil，由调用方回退
-- 到 vitals 的全局 attackReachCells。锄头就是吃这一个字段。
function __MCF_SCOPE.P.WeaponReach(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemReach[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local reach = nil
    if type(def) == "table" then
        local n = tonumber(def.reach)
        if n ~= nil and n > 0 then reach = n end
    end
    __MCF_SCOPE.P.itemReach[item] = reach or false
    return reach
end
-- 击退格数（格）：物品定义里的 knockbackCells 字段；没写返回 nil。
-- 击退棒就是靠这一个字段走"推人"分支（04_combat 的 HeldKnockbackCells）。
-- ★ 推人（击退棒）是**起床战争**专属玩法：同一件物品在其它模式叫"烈焰棒"，
--   只是普通钝器（伤害 1、走正常近战击退）。物品定义里的 knockbackCells 是
--   静态配置，而名字 / 简介已经按 data.mcfMode 现算（items 的 MODE_NAMES），
--   行为必须用同一把尺子 —— 否则生存对抗 / 饥饿游戏里烈焰棒也能推 3 格
--   （用户反馈："非起床战争模式下烈焰棒也拥有击退棒的击退效果"）。
--   这条判断必须放在缓存**之前**：脚本只开局载入一次，一局游戏里能打完床战
--   再开生存；缓存里留着上一局的 3 会让烈焰棒继续推人。
function __MCF_SCOPE.P.WeaponKnockbackCells(item)
    if type(item) ~= "string" or item == "" then return nil end
    local bedwars = (type(data) == "table" and tostring(data.mcfMode) == "bedwars")
    if not bedwars then
        local kind = nil
        if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
            kind = __MCF_SCOPE.P.WeaponKindOf(item)
        end
        if kind == "knockback" or item == "knockback_stick" then return nil end
    end
    local cached = __MCF_SCOPE.P.itemKnockback[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local cells = nil
    if type(def) == "table" then
        local n = tonumber(def.knockbackCells)
        if n ~= nil and n == n and n > 0 then cells = n end
    end
    __MCF_SCOPE.P.itemKnockback[item] = cells or false
    return cells
end
-- 长矛：物品定义里的攻击冷却（次/秒）；没写返回 nil
function __MCF_SCOPE.P.WeaponAttackSpeed(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemAttackSpeed[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local speed = nil
    if type(def) == "table" then
        local n = tonumber(def.attackSpeed)
        if n ~= nil and n == n and n > 0 then speed = n end
    end
    __MCF_SCOPE.P.itemAttackSpeed[item] = speed or false
    return speed
end
-- 长矛最短攻击距离（格）；没写返回 nil
function __MCF_SCOPE.P.WeaponMinReach(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemMinReach[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local reach = nil
    if type(def) == "table" then
        local n = tonumber(def.minReach)
        if n ~= nil and n == n and n > 0 then reach = n end
    end
    __MCF_SCOPE.P.itemMinReach[item] = reach or false
    return reach
end
-- 长矛冲锋参数：{ mult=倍率, delay=生效延迟秒, stages={a,b,c} }；不是长矛返回 nil
function __MCF_SCOPE.P.WeaponSpearProfile(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemSpear[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local profile = nil
    if type(def) == "table" and def.weapon == "spear" then
        local mult = tonumber(def.spearMult)
        local delay = tonumber(def.spearDelay)
        local stages = type(def.spearStages) == "table" and def.spearStages or nil
        profile = {
            mult = (mult ~= nil and mult > 0) and mult or 1,
            delay = (delay ~= nil and delay > 0) and delay or 0.7,
            stages = stages or { 5, 5, 5 },
        }
    end
    __MCF_SCOPE.P.itemSpear[item] = profile or false
    return profile
end
-- 食物信息：返回 { food=回复饱食度, heal=回复生命 }；不是食物返回 nil
function __MCF_SCOPE.P.FoodOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cached = __MCF_SCOPE.P.itemFood[item]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    local info = nil
    if type(def) == "table" then
        local food = math.floor(tonumber(def.food) or 0)
        local heal = math.floor(tonumber(def.heal) or 0)
        if food > 0 or heal > 0 then
-- 饱和度：物品定义里没有就按原版大致比例（1 点食物 ≈ 1.2）补
            local sat = tonumber(def.sat)
            if sat == nil or sat < 0 then sat = food * 1.2 end
            info = { food = math.max(0, food), heal = math.max(0, heal), sat = sat }
        end
    end
    __MCF_SCOPE.P.itemFood[item] = info or false
    return info
end
-- 手持分类
-- 类别（与 rig/actor 的握点/角度分派一一对应）：
-- "tool" = 镐/斧/锹（ToolOf 有值）
-- "sword" = 剑（WeaponOf 有值）
-- "bow" = 弓
-- "food" = 食物（FoodOf 有值）
-- "armor" = 护具（ArmorOf 有值）——只有在配置允许时才挂
-- "shield"= 盾牌（weapon == "shield"）
-- "block" = 其余一切（方块/矿石/锭/材料）
-- nil = 空手
function __MCF_SCOPE.P.HoldKindOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local cache = __MCF_SCOPE.P.itemHoldKind
    if cache ~= nil then
        local cached = cache[item]
        if cached ~= nil then
            if cached == false then return nil end
            return cached
        end
    end
    local kind = nil
-- ① 工具：镐 / 斧 / 锹
    local tool = nil
    if type(__MCF_SCOPE.P.ToolOf) == "function" then
        tool = __MCF_SCOPE.P.ToolOf(item)
    end
    if tool ~= nil then
        kind = "tool"
    else
        local weaponKind = nil
-- ② 兵器：先看是不是弓（weapon == "bow"），再退回剑
        if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
            weaponKind = __MCF_SCOPE.P.WeaponKindOf(item)
        end
        if weaponKind == "bow" then
            kind = "bow"
        elseif weaponKind == "crossbow" then
-- 弩：握点 / 角度 / 阶段贴图都复用弓那一套（HoldEffectFor 按 weaponKind 选阶段表）
            kind = "bow"
        elseif weaponKind == "spear" then
-- 长矛：长柄武器，借用工具那一套斜持握点
            kind = "tool"
        elseif weaponKind == "hoe" then
-- ②b 锄头：weapon == "hoe"，有 damage 但不是剑。挂在 "tool" 上借镐的
-- 握点/角度（双手斜持、刃朝前），否则会落进下面的剑分支变成平举。
            kind = "tool"
        elseif weaponKind == "knockback" then
-- ②c 击退棒：长柄推人武器，握点同样借工具那一套（斜持、刃朝前）
            kind = "tool"
        elseif weaponKind == "fishing_rod" then
-- ②d 钓鱼竿：工具式斜持（借镐的握点/角度），带 1 点弱近战
            kind = "tool"
        elseif weaponKind == "mace" then
-- ②e 重锤：单手握持，借剑那一套（斜持、可挥动）
            kind = "sword"
        elseif weaponKind == "shield" then
-- ⑤ 盾牌：weapon = "shield" 且没有 damage —— 不能落进下面的剑分支
            kind = "shield"
        elseif weaponKind == "sword" or (type(__MCF_SCOPE.P.WeaponOf) == "function"
            and __MCF_SCOPE.P.WeaponOf(item) ~= nil) then
            kind = "sword"
        elseif type(__MCF_SCOPE.P.FoodOf) == "function"
            and __MCF_SCOPE.P.FoodOf(item) ~= nil then
-- ③ 食物
            kind = "food"
        elseif type(__MCF_SCOPE.P.ArmorOf) == "function"
            and __MCF_SCOPE.P.ArmorOf(item) ~= nil then
-- ④ 护具（默认不挂手持模型，见 config/components.lua 的 HoldArmor）
            kind = "armor"
        else
-- ⑤ 兜底：能放进背包的其它东西一律按方块类处理
            kind = "block"
        end
    end
    if cache == nil then
        cache = {}
        __MCF_SCOPE.P.itemHoldKind = cache
    end
    cache[item] = kind or false
    return kind
end
-- 物品的武器子类型："sword" / "bow" / nil
function __MCF_SCOPE.P.WeaponKindOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local def = __MCF_SCOPE.CallItems("mcf_items_define", item)
    if type(def) ~= "table" then return nil end
    local w = def.weapon
    if type(w) == "string" and w ~= "" then return w end
    return nil
end
-- 身上穿着的护具 -> 遮罩材质（给 rig/actor.lua 用）。
function __MCF_SCOPE.P.WornArmor(actorOrId)
    local worn = __MCF_SCOPE.P.Worn(actorOrId)
    local function MaskOf(item)
        if type(item) ~= "string" or item == "" then return nil end
        local info = __MCF_SCOPE.P.ArmorOf(item)
        if info == nil then return nil end
        return info.mask
    end
    return {
        head = MaskOf(worn.head),
        chest = MaskOf(worn.chest),
        legs = MaskOf(worn.legs),
        feet = MaskOf(worn.feet),
    }
end
-- 开局清缓存：物品定义可能随配置变化
function __MCF_SCOPE.P.ClearItemCache()
    __MCF_SCOPE.P.itemMaxStack = {}
    __MCF_SCOPE.P.itemLabel = {}
    __MCF_SCOPE.P.itemDesc = {}
    __MCF_SCOPE.P.itemTool = {}
    __MCF_SCOPE.P.itemArmor = {}
    __MCF_SCOPE.P.itemWeapon = {}
    __MCF_SCOPE.P.itemFood = {}
    __MCF_SCOPE.P.itemReach = {}
    __MCF_SCOPE.P.itemKnockback = {}
    __MCF_SCOPE.P.itemAttackSpeed = {}
    __MCF_SCOPE.P.itemMinReach = {}
    __MCF_SCOPE.P.itemSpear = {}
    __MCF_SCOPE.P.itemHoldKind = {}
end
function __MCF_SCOPE.ConfiguredSlotCount()
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    if type(inv) ~= "table" then return 36 end
    local cols = math.floor(tonumber(inv.columns) or 9)
    local rows = math.floor(tonumber(inv.rows) or 3)
    local hotbar = math.floor(tonumber(inv.hotbarSlots) or 9)
    local n = cols * rows + hotbar
    if n < 1 then return 36 end
    if n > 256 then n = 256 end
    return n
end
__MCF_SCOPE.P.SLOT_COUNT = __MCF_SCOPE.ConfiguredSlotCount()
__MCF_SCOPE.P.ARMOR_SLOT_ORDER = { "head", "chest", "legs", "feet" }
__MCF_SCOPE.P.ARMOR_SLOT_INDEX = { head = 1, chest = 2, legs = 3, feet = 4 }
__MCF_SCOPE.P.ARMOR_SLOT_LABEL = { head = "头盔", chest = "胸甲", legs = "护腿", feet = "靴子" }
-- 界面文案语言选择：背包 / 工作台 / 提示框共用。
-- 判定与物品系统和框架一致：引擎语言含 "chin" 用中文，
-- 含 "russ" 或以 "ru" 开头用俄语（译文表见 player/lang_ru.lua），
-- 其它一律英文。
__MCF_SCOPE.langRawSeenUi = "？"  -- 上次问到的原始语言名（"？"=还没问过）
__MCF_SCOPE.langModeUi = "en"  -- 上次判定的界面语言："zh" / "ru" / "en"
function __MCF_SCOPE.UiLang()  -- 界面语言判定（带缓存）
    if type(Language) == "function" then
        local ok, raw = MCF_Invoke(Language)
        if ok and type(raw) == "string" then
            local key = string.lower(raw)
            if key ~= __MCF_SCOPE.langRawSeenUi then
                __MCF_SCOPE.langRawSeenUi = key
                if string.find(key, "chin", 1, true) ~= nil then
                    __MCF_SCOPE.langModeUi = "zh"
                elseif string.find(key, "russ", 1, true) ~= nil
                    or string.find(key, "ru", 1, true) == 1 then
                    __MCF_SCOPE.langModeUi = "ru"
                else
                    __MCF_SCOPE.langModeUi = "en"
                end
            end
        end
    end
    return __MCF_SCOPE.langModeUi
end
function MCFPlayers.IsChineseUi()  -- 界面文案是否用中文
    return __MCF_SCOPE.UiLang() == "zh"
end
function MCFPlayers.IsRussianUi()  -- 界面文案是否用俄语
    return __MCF_SCOPE.UiLang() == "ru"
end
function MCFPlayers.LangPick(zh, en)  -- 界面文案：中文 / 俄语 / 英文
    local mode = __MCF_SCOPE.UiLang()
    if mode == "zh" then return zh end
    if mode == "ru" and type(__MCF_SCOPE.P.TextRu) == "table" then
        local ru = __MCF_SCOPE.P.TextRu[zh]
        if ru ~= nil then return ru end
    end
    return en
end
function MCFPlayers.LangFormat(zhFmt, enFmt, ...)  -- 界面格式串按语言取，再套参数
    return string.format(MCFPlayers.LangPick(zhFmt, enFmt), ...)
end
-- 护甲槽名（双语）：ui.lua 提示框"护具 · <槽名> · 防御 n"用
function __MCF_SCOPE.P.ArmorSlotLabel(slot)  -- 护甲槽名（按语言）
    local zh = __MCF_SCOPE.P.ARMOR_SLOT_LABEL[slot]
    if zh == nil then return tostring(slot) end
    local en = ({ head = "Helmet", chest = "Chest", legs = "Leggings", feet = "Boots" })[slot]
    return MCFPlayers.LangPick(zh, en or zh)
end
-- 开局物品（Settings.Inventory.startItems + BonusStartItems）
-- 格式：{ "物品名", 数量 } 或 { item =, count =, dur =, ench = }
-- 返回规范化后的数组；配置写错就返回空表，不会影响模组启动。
-- 附魔数据原样保留（数字等级表或包串），由填槽 / 补差逻辑负责比对。
function __MCF_SCOPE.NormalizeItemList(list)  -- 混写格式统一成 { item=, count=, dur=, ench= }
    local out = {}
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local entry = list[i]
        local item, count, dur, ench = nil, 1, nil, nil
        if type(entry) == "string" then
            item = entry
        elseif type(entry) == "table" then
            item = entry.item or entry[1]
            count = tonumber(entry.count or entry[2]) or 1
            dur = tonumber(entry.dur)
            ench = entry.ench
        end
        if type(item) == "string" and item ~= "" then
            count = math.floor(count)
            if count >= 1 then
                local spec = { item = item, count = count }
                if dur ~= nil and dur > 0 then spec.dur = math.floor(dur) end
                if type(ench) == "string" then
                    if ench ~= "" then spec.ench = ench end
                elseif type(ench) == "table" and next(ench) ~= nil then
                    spec.ench = ench
                end
                out[#out + 1] = spec
            end
        end
    end
    return out
end
-- 附魔数据打包成包串（无附魔返回 nil），用于同词条判定
function __MCF_SCOPE.P.EnchPackOf(ench)
    if ench == nil or ench == "" then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
        local ok, pack = pcall(MCF_ENCH.Pack, ench)
        if ok then return pack end
    end
    return (type(ench) == "string") and ench or nil
end
-- 条件开局包（config/inventory.lua 的 BonusStartItems）：
-- · BonusStartItemsMod 非空 -> 必须装了那个模组（ModActive）才发；
-- · BonusStartItemsModes 非空 -> 当前模式必须在名单里才发。
-- 两个条件都是"实时问引擎"，开局生成人物时才判定；不满足返回空表。
function __MCF_SCOPE.BonusStartItems(inv)  -- 条件开局包判定
    if type(inv) ~= "table" then return {} end
    local list = inv.BonusStartItems
    if type(list) ~= "table" or #list == 0 then return {} end
    local modId = inv.BonusStartItemsMod
    if type(modId) == "string" and modId ~= "" then
        if type(ModActive) ~= "function" or ModActive(modId) ~= true then
            return {}
        end
    end
    local modes = inv.BonusStartItemsModes
    if type(modes) == "table" and #modes > 0 then
        local mode = nil
        if type(GetGameMode) == "function" then
            local ok, value = MCF_Invoke(GetGameMode)
            if ok then mode = value end
        end
        local hit = false
        for i = 1, #modes do
            if modes[i] == mode then hit = true break end
        end
        if not hit then return {} end
    end
    local out = __MCF_SCOPE.NormalizeItemList(list)
-- 附魔拓展专属物品（铁砧 / 附魔台 / 书架）的方块本体由 _MCF_enchant 注册：
-- 没装拓展就整条剔掉，否则开局发一个放不出来的空壳物品。
-- 带词条的护具同理：没有附魔台与附魔书，词条既补不回来也洗不掉。
    local addonActive = true  -- 附魔拓展现时可用性（引擎答不上来按可用处理）
    if type(MCFItems) == "table" and type(MCFItems.EnchantAddonActive) == "function" then
        addonActive = MCFItems.EnchantAddonActive() == true
    end
    for i = #out, 1, -1 do
        local spec = out[i]  -- 当前检查的开局条目
        local drop = false  -- 这一条是否要剔除
        if type(MCFItems) == "table" and type(MCFItems.IsAvailable) == "function"
            and MCFItems.IsAvailable(spec.item) ~= true then
            drop = true
        elseif addonActive ~= true and spec.ench ~= nil then
            drop = true
        end
        if drop then table.remove(out, i) end
    end
    return out
end
function __MCF_SCOPE.ConfiguredStartItems()  -- 返回规范化后的数组；配置写错就返回空表，不会影响模组启动。
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    local out = __MCF_SCOPE.NormalizeItemList(type(inv) == "table" and inv.startItems or nil)
    local bonus = __MCF_SCOPE.BonusStartItems(inv)
    for i = 1, #bonus do
        out[#out + 1] = bonus[i]
    end
    return out
end
__MCF_SCOPE.P.ConfiguredStartItems = __MCF_SCOPE.ConfiguredStartItems
-- 是否只给新建记录发一次（false = 每次开局都补齐）
function __MCF_SCOPE.StartItemsOnce()
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    if type(inv) ~= "table" then return true end
    return inv.startItemsOnce ~= false
end
-- 槽位分区
-- 背包布局：[1 .. mainCount] 是背包主体，[mainCount+1 .. SLOT_COUNT] 是快捷栏。
-- 拾取优先快捷栏，所以 AddItem 先扫快捷栏那一段。
function __MCF_SCOPE.MainCount()  -- 两边必须一致，否则"放进快捷栏"和"快捷栏显示哪一格"会对不上。
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    local n = nil
    if type(inv) == "table" then
        local cols = math.floor(tonumber(inv.columns) or 9)
        local rows = math.floor(tonumber(inv.rows) or 3)
        n = cols * rows
    end
    if n == nil or n < 0 then n = 27 end
    if n > __MCF_SCOPE.P.SLOT_COUNT then n = __MCF_SCOPE.P.SLOT_COUNT end
    return n
end
__MCF_SCOPE.P.MAIN_COUNT = __MCF_SCOPE.MainCount()
-- 快捷栏槽位区间（含两端）；快捷栏为空时返回 1,0（空区间）
function __MCF_SCOPE.P.HotbarRange()
    local first = __MCF_SCOPE.P.MAIN_COUNT + 1
    local last = __MCF_SCOPE.P.SLOT_COUNT
    if first > last then return 1, 0 end
    return first, last
end
-- 手持格对应的背包槽号（共享口径）：记录的 hotbarIndex -> 快捷栏区背包槽。
-- 共同事件里扣盾牌 / 武器耐久都要用它（远端人物的格子从共同记录算，全端一致）。
function __MCF_SCOPE.P.HeldSlotOf(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) ~= "table" then return nil end
    local first, last = __MCF_SCOPE.P.HotbarRange()
    if last < first then return nil end
    local index = math.floor(tonumber(rec.hotbarIndex) or 1)
    if index < 1 then index = 1 end
    local slot = first + index - 1
    if slot > last then return nil end
    return slot
end
-- 背包主体槽位区间（含两端）
function __MCF_SCOPE.P.MainRange()
    local first = 1
    local last = __MCF_SCOPE.P.MAIN_COUNT
    if last < first then return 1, 0 end
    if last > __MCF_SCOPE.P.SLOT_COUNT then last = __MCF_SCOPE.P.SLOT_COUNT end
    return first, last
end
-- 开局按配置重算分区（配置可能在 ApplySettings 之后才生效）
function __MCF_SCOPE.P.RefreshLayout()
    __MCF_SCOPE.P.SLOT_COUNT = __MCF_SCOPE.ConfiguredSlotCount()
    __MCF_SCOPE.P.MAIN_COUNT = __MCF_SCOPE.MainCount()
end
function __MCF_SCOPE.Shared()  -- 根据调用来源选择共同记录或本地预测副本
    if type(data) ~= "table" then data = {} end
    local root = MCFNet and MCFNet.LocalRoot() or data  -- 当前存储上下文
    local s = root.mcfPlayers
    if type(s) ~= "table" then
        s = { nextId = 1, byId = {} }
        root.mcfPlayers = s
    end
    if type(s.byId) ~= "table" then s.byId = {} end
    s.nextId = math.max(1, math.floor(tonumber(s.nextId) or 1))
-- 绝对 teamId 分配器（见 P.NextAbsTeamId）：老存档没有就补建，
-- 并从现有记录里最大的那个往后接，保证"不重复"。
    if tonumber(s.nextTeamId) == nil then
        local maxId = 0
        for _, rec in pairs(s.byId) do
            if type(rec) == "table" then
                local v = math.floor(tonumber(rec.absTeamId) or 0)
                if v > maxId then maxId = v end
            end
        end
        s.nextTeamId = maxId + 1
    end
    s.nextTeamId = math.max(1, math.floor(tonumber(s.nextTeamId) or 1))
    return s
end
-- 公共玩家数据表只读入口（data.mcfPlayers）；外部模块查名单 / 对账时用
function __MCF_SCOPE.P.Data()
    return __MCF_SCOPE.Shared()
end
-- 本机客户端号（0 起）；供 script.lua 判定"这条记录是不是我的"用
function __MCF_SCOPE.ClientIndex()
    if type(GetLocalClientIndex) ~= "function" then return 0 end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok then return 0 end
    return math.max(0, math.floor(tonumber(value) or 0))
end
__MCF_SCOPE.P.LocalClientIndex = __MCF_SCOPE.ClientIndex
function __MCF_SCOPE.KeyOf(id)
    if id == nil then return nil end
    return tostring(id)
end
-- 稳定的玩家编号：客户端号 * 10000 + 本机 actor id。
-- 只用 actor id 的话，两台机器都会出现 "1 号玩家"，共享 data 会互相覆盖。
function __MCF_SCOPE.StablePlayerId(actor)
    local localId = math.floor(tonumber(actor.id) or 0)
    return __MCF_SCOPE.ClientIndex() * 10000 + localId
end
-- 规整工作台 3x3 格（越界 / 非法数据直接清掉）
function __MCF_SCOPE.NormalizeBenchSlots(rec)
    if type(rec.benchSlots) ~= "table" then rec.benchSlots = {} end
    for i = 1, __MCF_SCOPE.P.BENCH_SLOTS do
        local entry = rec.benchSlots[i]
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
            rec.benchSlots[i] = nil
        else
            local count = math.floor(tonumber(entry.count) or 0)
            local maxStack = __MCF_SCOPE.P.MaxStackOf(entry.item)
            if count <= 0 then
                rec.benchSlots[i] = nil
            elseif count > maxStack then
                entry.count = maxStack
            else
                entry.count = count
            end
        end
    end
    for key in pairs(rec.benchSlots) do
        if type(key) == "number" and (key < 1 or key > __MCF_SCOPE.P.BENCH_SLOTS) then
            rec.benchSlots[key] = nil
        end
    end
end
-- 规整合成格（越界 / 非法数据直接清掉）
function __MCF_SCOPE.NormalizeCraft(rec)
    if type(rec.craftSlots) ~= "table" then rec.craftSlots = {} end
    for i = 1, __MCF_SCOPE.P.CRAFT_SLOTS do
        local entry = rec.craftSlots[i]
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
            rec.craftSlots[i] = nil
        else
            local count = math.floor(tonumber(entry.count) or 0)
            local maxStack = __MCF_SCOPE.P.MaxStackOf(entry.item)
            if count <= 0 then
                rec.craftSlots[i] = nil
            elseif count > maxStack then
                entry.count = maxStack
            else
                entry.count = count
            end
        end
    end
    for key in pairs(rec.craftSlots) do
        if type(key) == "number" and (key < 1 or key > __MCF_SCOPE.P.CRAFT_SLOTS) then
            rec.craftSlots[key] = nil
        end
    end
end
-- 把 slots 聚合回 inventory（旧接口 / 外部模组用）。
function __MCF_SCOPE.SyncAggregate(rec)
    local agg = {}
    local slots = rec.slots
    if type(slots) == "table" then
        for i = 1, __MCF_SCOPE.P.SLOT_COUNT do
            local entry = slots[i]
            if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
                local count = math.floor(tonumber(entry.count) or 0)
                if count > 0 then
                    agg[entry.item] = (agg[entry.item] or 0) + count
                end
            end
        end
    end
    rec.inventory = agg
end
-- 规整一条玩家记录：
-- * 新记录：slots 已初始化，inventory 为空；
-- * 旧记录（只有 inventory 聚合表）：按物品名排序拆成 64 个一摞的堆叠；
-- * 任何非法槽位（空 item / count <= 0 / 超上限）都清理掉；
-- * 最后重建 inventory 聚合缓存。
function __MCF_SCOPE.NormalizeRecord(rec)
    if type(rec) ~= "table" then return nil end
    if type(rec.slots) ~= "table" then rec.slots = {} end
    if type(rec.inventory) ~= "table" then rec.inventory = {} end
-- 护具槽：只保留 4 个合法槽位里的非空物品名。
    if type(rec.worn) ~= "table" then rec.worn = {} end
    for key in pairs(rec.worn) do
        if __MCF_SCOPE.P.ARMOR_SLOT_INDEX[key] == nil then rec.worn[key] = nil end
    end
    for i = 1, 4 do
        local slot = __MCF_SCOPE.P.ARMOR_SLOT_ORDER[i]
        local v = rec.worn[slot]
        if type(v) ~= "string" or v == "" then rec.worn[slot] = nil end
    end
-- 护具耐久（worn 的并行表，worn 本体是纯字符串不能带字段）：
-- 只保留"还穿着的槽位"；缺值的按满耐久补（旧存档 / 刚穿戴都走这里兜底），
-- 归零的直接脱掉（读档自动销毁已损坏的护具）。
    if type(rec.wornDur) ~= "table" then rec.wornDur = {} end
    for key in pairs(rec.wornDur) do
        if rec.worn[key] == nil then rec.wornDur[key] = nil end
    end
    for i = 1, 4 do
        local slot = __MCF_SCOPE.P.ARMOR_SLOT_ORDER[i]
        local wornItem = rec.worn[slot]
        if wornItem == nil then
            rec.wornDur[slot] = nil
        else
            local maxDur = __MCF_SCOPE.P.MaxDurOf(wornItem)
            if maxDur <= 0 then
                rec.wornDur[slot] = nil  -- 该物品无耐久定义：不用记
            else
                local dur = math.floor(tonumber(rec.wornDur[slot]) or maxDur)
                if dur <= 0 then
                    rec.worn[slot] = nil     -- 已损坏：脱掉
                    rec.wornDur[slot] = nil
                elseif dur > maxDur then
                    rec.wornDur[slot] = maxDur
                else
                    rec.wornDur[slot] = dur
                end
            end
        end
    end
-- 护具附魔（wornEnch 并行表，和 wornDur 同一套口径）：
-- 只保留"还穿着的槽位"；空表 / 非法值直接清掉，读档不留下幽灵词条。
    if type(rec.wornEnch) ~= "table" then rec.wornEnch = {} end
    for key, value in pairs(rec.wornEnch) do
        if rec.worn[key] == nil or type(value) ~= "table" or next(value) == nil then
            rec.wornEnch[key] = nil
        end
    end
-- 副手槽：单格数组，非法项清掉；数量夹到物品堆叠上限
    if rec.offhand ~= nil and type(rec.offhand) ~= "table" then rec.offhand = nil end
    if type(rec.offhand) == "table" then
        local oh = rec.offhand[1]
        if type(oh) ~= "table" or type(oh.item) ~= "string" or oh.item == "" then
            rec.offhand[1] = nil
        else
            local ohCount = math.floor(tonumber(oh.count) or 0)
            local ohMax = __MCF_SCOPE.P.MaxStackOf(oh.item)
            if ohCount <= 0 then
                rec.offhand[1] = nil
            elseif ohCount > ohMax then
                oh.count = ohMax
            else
                oh.count = ohCount
            end
        end
    end
    rec.offhandFrame = math.floor(tonumber(rec.offhandFrame) or 0)
    local overflow = {}  -- 超上限的格子：旧存档里“工具 ×3”这种，拆到空格里而不是删掉
    for i = 1, __MCF_SCOPE.P.SLOT_COUNT do
        local entry = rec.slots[i]
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
            rec.slots[i] = nil
        else
            local count = math.floor(tonumber(entry.count) or 0)
-- 单格上限由物品系统决定
            local maxStack = __MCF_SCOPE.P.MaxStackOf(entry.item)
            if count <= 0 then
                rec.slots[i] = nil
            else
-- 耐久校验：dur <= 0 的格子在存档恢复时直接清（损坏的物品不再回来）；
-- 没写 dur = 满耐久（等惰性初始化补），超上限的夹回合法区间
                local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
                if maxDur > 0 then
                    local dur = tonumber(entry.dur)
                    if dur ~= nil then
                        dur = math.floor(dur)
                        if dur <= 0 then
                            rec.slots[i] = nil
                            entry = nil
                        elseif dur > maxDur then
                            entry.dur = maxDur
                        else
                            entry.dur = dur
                        end
                    end
                else
                    entry.dur = nil  -- 无耐久定义的物品不保留 dur 字段
                end
-- 附魔字段校验：只接受非空数字等级表；非法 / 空表一律清掉（旧存档脏数据）
                if type(entry.ench) ~= "table" or next(entry.ench) == nil then
                    entry.ench = nil
                end
            end
            if entry ~= nil then
                if count > maxStack then
                    entry.count = maxStack
                    overflow[#overflow + 1] = { item = entry.item, count = count - maxStack }
                else
                    entry.count = count
                end
            end
        end
    end
-- 把溢出的部分拆进空格：工具/护具上限 1，所以每件占一格。
    if #overflow > 0 then
        local nextSlot = 1
        for k = 1, #overflow do
            local o = overflow[k]
            local remaining = o.count
            while remaining > 0 do
                while nextSlot <= __MCF_SCOPE.P.SLOT_COUNT and rec.slots[nextSlot] ~= nil do
                    nextSlot = nextSlot + 1
                end
                if nextSlot > __MCF_SCOPE.P.SLOT_COUNT then break end
                local take = math.min(__MCF_SCOPE.P.MaxStackOf(o.item), remaining)
                if take <= 0 then break end
                rec.slots[nextSlot] = { item = o.item, count = take }
                remaining = remaining - take
                nextSlot = nextSlot + 1
            end
        end
    end
-- 配置把格子数调小后，旧数据里多出来的槽位不再可见，直接清掉。
    for key in pairs(rec.slots) do
        if type(key) == "number" and key > __MCF_SCOPE.P.SLOT_COUNT then
            rec.slots[key] = nil
        end
    end
    if rec.slotsInitialized ~= true then
        local names = {}
        for item, count in pairs(rec.inventory) do
            if type(item) == "string" and item ~= "" and (tonumber(count) or 0) > 0 then
                names[#names + 1] = item
            end
        end
        table.sort(names)
        local slot = 1
        for i = 1, #names do
            local item = names[i]
            local remaining = math.floor(tonumber(rec.inventory[item]) or 0)
            local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
            while remaining > 0 and slot <= __MCF_SCOPE.P.SLOT_COUNT do
                local take = math.min(maxStack, remaining)
                rec.slots[slot] = { item = item, count = take }
                remaining = remaining - take
                slot = slot + 1
            end
        end
        rec.slotsInitialized = true
    end
    __MCF_SCOPE.SyncAggregate(rec)
    __MCF_SCOPE.NormalizeCraft(rec)
    __MCF_SCOPE.NormalizeBenchSlots(rec)
    return rec
end
-- 中途加入 / 读档：把共享表里所有旧记录都迁移成 slots 结构。
function __MCF_SCOPE.P.Ensure()
    local s = __MCF_SCOPE.Shared()
    for _, rec in pairs(s.byId) do
        __MCF_SCOPE.NormalizeRecord(rec)
    end
    return s
end
-- 取 / 建一条玩家记录（不要求人物存在；远端同步事件可能先到）
-- 往一张空记录里塞开局物品：先快捷栏（从第 1 格起），满了再进背包主体。
-- 这里不复用 P.AddItem：那个函数定义在文件后面，而且会走 RRecord 查表，
-- 记录刚建出来时更直接地按槽位填最稳。
