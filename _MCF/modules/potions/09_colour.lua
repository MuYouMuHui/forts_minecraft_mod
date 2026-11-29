-- potions/09_colour.lua —— 药水效果色表（按原版 CustomPotionColor）
--
-- 用途：物品提示里的效果名按药水自身的颜色渲染，
-- 一眼能对上药水颜色与效果，不用去记"这瓶蓝色的是什么"。
--
-- 数值来自 Minecraft 原版 CustomPotionColor：
--   CustomPotionColor = R * 65536 + G * 256 + B
-- 水瓶归到无效果的中性色 #385DC6。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions

-- 短 id -> { r, g, b }
local COLOURS = {
    swiftness        = { 51,  235, 255 },  -- #33EBFF 迅捷
    slowness         = { 139, 175, 224 },  -- #8BAFE0 迟缓
    jump_boost       = { 253, 255, 132 },  -- #FDFF84 跳跃提升
    strength         = { 255, 199, 0   },  -- #FFC700 力量
    instant_health   = { 248, 36,  35  },  -- #F82423 瞬间治疗
    instant_damage   = { 169, 101, 106 },  -- #A9656A 瞬间伤害
    poison           = { 135, 163, 99  },  -- #87A363 中毒
    regeneration     = { 205, 92,  171 },  -- #CD5CAB 生命恢复
    fire_resistance  = { 255, 153, 0   },  -- #FF9900 抗火
    water_breathing  = { 152, 218, 192 },  -- #98DAC0 水下呼吸
    night_vision     = { 194, 255, 102 },  -- #C2FF66 夜视
    invisibility     = { 246, 246, 246 },  -- #F6F6F6 隐身
    weakness         = { 72,  77,  72  },  -- #484D48 虚弱
    slow_falling     = { 243, 207, 185 },  -- #F3CFB9 缓降
    turtle_i         = { 141, 130, 230 },  -- #8D82E6 神龟药水 I
    turtle_ii        = { 141, 133, 230 },  -- #8D85E6 神龟药水 II
    -- 水瓶：无效果，归到唯一的中性色
    water            = { 56,  93,  198 },  -- #385DC6
}
PT.PotionColours = COLOURS

-- 短 id -> { r, g, b, a }；查不到时给无效果类的那种蓝
function PT.PotionColour(base)
    local c = COLOURS[base]
    if type(c) ~= "table" then c = COLOURS.water end
    return { c[1], c[2], c[3], 255 }
end
-- 短 id -> "#RRGGBB"（日志 / 调试用）
function PT.PotionHex(base)
    local c = PT.PotionColour(base)
    return string.format("#%02X%02X%02X", c[1], c[2], c[3])
end
-- 物品 id -> 颜色。水瓶 / 药水都认，非药水返回 nil。
function PT.ColourOfItem(item)
    if type(item) ~= "string" or item == "" then return nil end
    if not PT.IsPotion(item) then return nil end
    return PT.PotionColour(PT.BaseOf(item))
end
