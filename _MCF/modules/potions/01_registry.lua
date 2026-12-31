-- potions/01_registry.lua —— 药水效果注册与物品索引
-- 数值通道统一由本模块结算（02_drink 的 TickDots / AlignActor），
-- Buffs 注册表里的条目只负责两件事：给 Buffs.Scale 提供属性乘子、给 HUD 提供名字与图标。
-- 因此这里所有条目的 damagePerSecond / healPerSecond 一律为 0，绝不与自有结算重复扣血。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local Cfg = __MCF_SCOPE.Config
local FPS = 25
-- Buffs 注册 id 一律带 potion_ 前缀：
-- 与食物体系已有的 regeneration_ii / resistance / fire_resistance 完全隔离，
-- 两边同时生效也不会互相覆盖或重复显示。
PT.PREFIX = "potion_"
-- 效果短名 -> 注册项描述
-- modifiers 只写引擎真正消费的 key：speed / jump / attack（见 Buffs.Scale 的三处读取点）
local EFFECT_SPECS = {
    swiftness = { name = "迅捷", nameEn = "Swiftness", icon = "MCFP_BUFF_SPEED",
        modifiers = { speed = 1.20, jump = 1.05 } },
    swiftness_ii = { name = "迅捷 II", nameEn = "Swiftness II", icon = "MCFP_BUFF_SPEED",
        modifiers = { speed = 1.40, jump = 1.10 } },
    slowness = { name = "迟缓", nameEn = "Slowness", icon = "MCFP_BUFF_SLOWNESS",
        modifiers = { speed = 0.85, jump = 0.95 } },
    slowness_iv = { name = "迟缓 IV", nameEn = "Slowness IV", icon = "MCFP_BUFF_SLOWNESS",
        modifiers = { speed = 0.40, jump = 0.80 } },
    mining_fatigue = { name = "挖掘疲劳", nameEn = "Mining Fatigue", nameRu = "Усталость добычи",
        icon = "MCFP_BUFF_FATIGUE" },
    jump_boost = { name = "跳跃提升", nameEn = "Jump Boost", icon = "MCFP_BUFF_JUMP",
        modifiers = { jump = 1.25 } },
    jump_boost_ii = { name = "跳跃提升 II", nameEn = "Jump Boost II", icon = "MCFP_BUFF_JUMP",
        modifiers = { jump = 1.50 } },
    strength = { name = "力量", nameEn = "Strength", icon = "MCFP_BUFF_STRENGTH",
        modifiers = { attack = 1.30 } },
    strength_ii = { name = "力量 II", nameEn = "Strength II", icon = "MCFP_BUFF_STRENGTH",
        modifiers = { attack = 1.60 } },
    weakness = { name = "虚弱", nameEn = "Weakness", icon = "MCFP_BUFF_WEAKNESS",
        modifiers = { attack = 0.75 } },
    turtle_master = { name = "神龟之力", nameEn = "Turtle Master", icon = "MCFP_BUFF_RESISTANCE",
        modifiers = { speed = 0.40 } },
    turtle_master_ii = { name = "神龟之力 II", nameEn = "Turtle Master II", icon = "MCFP_BUFF_RESISTANCE",
        modifiers = { speed = 0.25 } },
    poison = { name = "中毒", nameEn = "Poison", icon = "MCFP_BUFF_POISON" },
    poison_ii = { name = "中毒 II", nameEn = "Poison II", icon = "MCFP_BUFF_POISON" },
    regeneration = { name = "生命恢复", nameEn = "Regeneration", icon = "MCFP_BUFF_REGEN" },
    regeneration_ii = { name = "生命恢复 II", nameEn = "Regeneration II", icon = "MCFP_BUFF_REGEN" },
    fire_resistance = { name = "抗火", nameEn = "Fire Resistance", icon = "MCFP_BUFF_FIRE_RESIST" },
    water_breathing = { name = "水下呼吸", nameEn = "Water Breathing", icon = "MCFP_BUFF_WATER" },
    night_vision = { name = "夜视", nameEn = "Night Vision", icon = "MCFP_BUFF_NIGHT" },
    invisibility = { name = "隐身", nameEn = "Invisibility", icon = "MCFP_BUFF_INVIS" },
    slow_falling = { name = "缓降", nameEn = "Slow Falling", icon = "MCFP_BUFF_SLOWFALL" },
}
-- 带属性乘子的效果：只有这些需要写进 actor.buffs 才会被 Buffs.Scale 读走。
-- 其余（毒 / 再生 / 抗火 / 呼吸 / 夜视 / 隐身 / 缓降 …）走 vitals 专属通道，不占 actor.buffs。
PT.SCALING = {}
for id, spec in pairs(EFFECT_SPECS) do
    if type(spec.modifiers) == "table" and next(spec.modifiers) ~= nil then
        PT.SCALING[PT.PREFIX .. id] = true
    end
end
-- 效果短名 -> 写进 vitals.potionEffects 的键（带前缀，与食物体系隔离）
function PT.KeyOf(effectId)
    if type(effectId) ~= "string" or effectId == "" then return nil end
    return PT.PREFIX .. effectId
end
-- 去前缀：注册 id -> 效果短名
function PT.ShortOf(regId)
    if type(regId) ~= "string" then return nil end
    if regId:sub(1, #PT.PREFIX) ~= PT.PREFIX then return nil end
    return regId:sub(#PT.PREFIX + 1)
end
-- 色表短 id -> 效果定义（config/potions.lua 的 Effects 表）
-- 键可以是基础短 id，也可以是带档位后缀的效果键（swiftness_ii / turtle_i_long）：
-- 后者把基础条目与 tiers[档位] 合并成一份临时定义，只在这一份上结算。
PT.TIERS = { ii = true, long = true }
-- 合并缓存：键 -> { owner = 基础条目, spec = 合并结果 }。
-- 带上 owner 是为了配置重载后不会拿旧合并结果。
local tierCache = {}
-- 效果键 -> 基础短 id / 档位；不是档位键时返回 nil
function PT.SplitTier(key)
    if type(key) ~= "string" or key == "" then return nil, nil end
    local base, tier = string.match(key, "^(.-)_(long)$")
    if base == nil then base, tier = string.match(key, "^(.-)_(ii)$") end
    if base == nil or base == "" then return nil, nil end
    return base, tier
end
function PT.EffectOf(key)
    if type(key) ~= "string" or key == "" then return nil end
    local list = Cfg.Effects
    if type(list) ~= "table" then return nil end
    local spec = list[key]
    if type(spec) == "table" then return spec end
    local base, tier = PT.SplitTier(key)
    if base == nil then return nil end
    local owner = list[base]
    if type(owner) ~= "table" or type(owner.tiers) ~= "table" then return nil end
    local over = owner.tiers[tier]
    if type(over) ~= "table" then return nil end
    local cached = tierCache[key]
    if type(cached) == "table" and cached.owner == owner then return cached.spec end
-- 浅合并：档位写到的字段（buffs / heal / damage / 专属秒数）覆盖 I 档，其余沿用
    local merged = {}
    local k, v
    for k, v in pairs(owner) do merged[k] = v end
    for k, v in pairs(over) do merged[k] = v end
    merged.tier = tier
    tierCache[key] = { owner = owner, spec = merged }
    return merged
end
-- 物品定义缓存（config 在装载期就绪；取不到时按 nil 处理）
local function ItemDef(item)
    local cfg = MCFItems and MCFItems.Config and MCFItems.Config.Items
    if type(cfg) ~= "table" or type(item) ~= "string" then return nil end
    return cfg[item]
end
-- 档位："ii" / "long"；I 档与普通药水一律 nil
function PT.TierOf(item)
    local def = ItemDef(item)
    if type(def) ~= "table" then return nil end
    local tier = def.potionTier
    if tier == "ii" or tier == "long" then return tier end
    return nil
end
-- 配置里写的 potionBase（不带档位后缀）
function PT.BasePlainOf(item)
    local def = ItemDef(item)
    if type(def) ~= "table" then return nil end
    local base = def.potionBase
    if type(base) ~= "string" or base == "" then return nil end
    return base
end
-- 色表别名：档位键沿用基础色的 RGB。
-- 09_colour 在本文件之后装载，所以只能等表出现后补，补一次就够。
local colourAliased = false
function PT.InstallColourAliases()
    if colourAliased then return true end
    local colours = PT.PotionColours
    if type(colours) ~= "table" then return false end
    local cfg = MCFItems and MCFItems.Config and MCFItems.Config.Items
    if type(cfg) ~= "table" then return false end
    colourAliased = true
    local def
    for _, def in pairs(cfg) do
        if type(def) == "table" then
            local base, tier = def.potionBase, def.potionTier
            if type(base) == "string" and (tier == "ii" or tier == "long") then
                local key = base .. "_" .. tier
                if colours[key] == nil and type(colours[base]) == "table" then
                    colours[key] = colours[base]
                end
            end
        end
    end
    return true
end
-- 是不是药水物品
function PT.IsPotion(item)
    local def = ItemDef(item)
    if type(def) ~= "table" then return false end
    return type(def.potionBase) == "string" and def.potionBase ~= ""
end
-- 瓶型："potion" 直接喝 / "splash" 喷溅
function PT.KindOf(item)
    local def = ItemDef(item)
    if type(def) ~= "table" then return "potion" end
    if def.potionKind == "splash" then
        return def.potionKind
    end
    return "potion"
end
-- 效果键：基础短 id + 档位后缀。
-- ★ 变体药水一律返回带后缀的键：效果表按它选档，投掷射弹也靠它把档位
--   带过跨端事件（03_throw 只搬这一串，不带物品 id）。
function PT.BaseOf(item)
    local base = PT.BasePlainOf(item)
    if base == nil then return nil end
    local tier = PT.TierOf(item)
    if tier ~= nil then
        local key = base .. "_" .. tier
        if PT.EffectOf(key) ~= nil then
            PT.InstallColourAliases()
            return key
        end
    end
    return base
end
-- 把所有效果灌进 Buffs 注册表
-- Buffs.Register 对同名 id 幂等（返回旧条目），重复装载不会叠加。
function PT.RegisterBuffs()
    local Buffs = MCFPlayers and MCFPlayers.Buffs
    if type(Buffs) ~= "table" or type(Buffs.Register) ~= "function" then return 0 end
-- 装配期先补一次色表别名（09_colour 已装载完毕），别的入口就不必再等首次查询
    PT.InstallColourAliases()
    local n = 0
    local id, spec
    for id, spec in pairs(EFFECT_SPECS) do
        local rec = Buffs.Register({
            id = PT.PREFIX .. id,
            name = spec.name,
            nameEn = spec.nameEn,
            nameRu = spec.nameRu,
            seconds = 1.0,
            modifiers = spec.modifiers,
            icon = spec.icon or "MCFP_BUFF_DEFAULT",
            source = "potion",
        })
        if type(rec) == "table" then n = n + 1 end
    end
    return n
end
