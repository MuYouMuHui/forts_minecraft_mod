-- config/potions.lua —— 药水与酿造系统参数（纯数据）
-- ★ 本文件只在装载期执行一次（script/01_bootstrap.lua 的 SID.Load），
-- 改完要重载模组；运行期读取全部带兜底，写错不会抛错。
-- 分四块：Bottle（瓶型与堆叠）/ Effects（每色药水效果）/ Brew（酿造配方）/ Throw（喷溅投掷）
MCFPotions = MCFPotions or {}
MCFPotions.Config = {
-- 瓶型与堆叠
    StackSize = 1,          -- 药水单格堆叠上限（原版不可堆叠），调大可放宽
    DrinkCooldownSeconds = 0,  -- 两次饮用的最小间隔（秒）。读条模式下读条本身就是
                               -- 节奏，无需额外冷却；只有 DrinkHoldSeconds = 0
                               -- （按下即饮）时才需要它防连点
-- 长按右键喝药：满这么多秒才真正喝下（默认 2 秒）。设 0 = 按下即饮。
    DrinkHoldSeconds = 2,
    DrinkSoundDisabled = false,  -- true = 饮用不播打嗝音效
-- 效果强度：等级 I / II 的倍率（II 档在效果表里用 level = 2 表示）
    LevelTwoScale = 2.0,    -- II 档时长 / 强度相对 I 档的缩放（部分效果单独覆盖）
-- 喷溅投掷
    Throw = {
        Enabled = true,
        Speed = 20,         -- 初速（格/秒）
        Gravity = 9,        -- 重力（格/秒²）
-- 空气阻力：1/秒的指数衰减（速度每个时间单位乘 e^(-Drag)）。
-- 这组参数的弹道：水平约 25 格、抛起约 75 格高。
        Drag = 0.8,
        Life = 8,           -- 最长飞行时间（秒）
        Cooldown = 0.5,     -- 投掷冷却（秒）
        SplashRadius = 2.5, -- 喷溅生效半径（格）
-- 友伤：true = 喷溅对同队也生效（原版口径）；false = 只影响敌人与自己
        AffectAllies = true,
-- 投掷特效的图层深度（世界 z）。本模组的人物部件在 -1000.1 ~ -1000.7
-- （effects/part_common.lua 统一 `spec.z - 1000`），所以层深必须比它更负才画在人物前面。
-- 这里取与 fx_sweep / fx_explosion 同一档的 -1000.x。改这几个值即时生效，不用重载模组。
        SwirlZ = -1000.50,  -- 飞行环绕
        BreakZ = -1000.45,  -- 落点爆开
    },
-- 玩家身上的药水螺旋（纯本机表现，由 modules/potions/10_fx 的 StepPlayers 每显示帧推进）
-- 形状在 effects/fx_potion_aura_<色表短 id>.lua 里铺好，这里只决定挂在哪、挂几条、画在哪一层
    BuffSwirl = {
        Enabled = true,
        Z = -1000.55,           -- 图层深度：比人物部件再靠前一档，免得被躯干挡住
        HeightCells = 0.0,      -- 锚点相对人物脚底的抬高（格）：螺旋文件自己从脚下往上铺
        MaxColours = 8,         -- 同一个玩家最多同时几条（按剩余时长取最久的几条）
        MaxEffects = 96,        -- 全场同时存在的上限（超出的人不再画）
        RetrySeconds = 1.0,     -- 生成失败后的重试间隔（秒）
    },
-- 酿造：每条 = 一个"基底 + 材料 = 产物"的转换
-- 链条：水瓶 + 材料 -> 具体效果；荧石粉升档、红石延长
-- 一炉耗时（秒）、燃料消耗在 Brew 段
    Brew = {
        Enabled = true,
        SecondsPerStep = 20,      -- 每一步酿造耗时（秒）；原版 20 秒
        MaxStepsQueued = 3,       -- 同时可排队几步
    },
-- 每色药水的效果定义（id 对应 ui/item 的 <瓶型><id>.png 后缀）
--   buffs = { { id = "swiftness", seconds = 180 }, ... }   I 档（默认档）
--   tiers = { ii = { ... }, long = { ... } }               升级 / 延长档：只写覆盖字段
--   其余专属字段：heal / damage（instant 类）、fireResistSeconds、waterBreathingSeconds、
--   nightVisionSeconds、invisibilitySeconds、slowFallSeconds
-- 时长按原版：I 档 3:00、II 档 1:30、延长版 8:00；迟缓 / 中毒 / 生命恢复 / 神龟 /
-- 缓降 / 瞬间类按原版单项覆盖。tiers 没写到的档位就没有对应物品。
    Effects = {
        swiftness = {
            label = "迅捷",
            buffs = { { id = "swiftness", seconds = 180 } },
            tiers = {
                ii = { buffs = { { id = "swiftness_ii", seconds = 90 } } },
                long = { buffs = { { id = "swiftness", seconds = 480 } } },
            },
        },
        slowness = {
            label = "迟缓",
            buffs = { { id = "slowness", seconds = 90 } },
            tiers = {
-- 原版迟缓 II 档的强度就是"迟缓 IV"
                ii = { buffs = { { id = "slowness_iv", seconds = 20 } } },
                long = { buffs = { { id = "slowness", seconds = 240 } } },
            },
        },
        jump_boost = {
            label = "跳跃提升",
            buffs = { { id = "jump_boost", seconds = 180 } },
            tiers = {
                ii = { buffs = { { id = "jump_boost_ii", seconds = 90 } } },
                long = { buffs = { { id = "jump_boost", seconds = 480 } } },
            },
        },
        strength = {
            label = "力量",
            buffs = { { id = "strength", seconds = 180 } },
            tiers = {
                ii = { buffs = { { id = "strength_ii", seconds = 90 } } },
                long = { buffs = { { id = "strength", seconds = 480 } } },
            },
        },
        instant_health = {
            label = "瞬间治疗",
            instant = true,
            heal = 4,          -- I 档回 4 点（2 颗心）；II 档 8 点
            tiers = { ii = { heal = 8 } },
        },
        instant_damage = {
            label = "瞬间伤害",
            instant = true,
            damage = 6,        -- I 档扣 6 点；II 档 12 点
            tiers = { ii = { damage = 12 } },
        },
        poison = {
            label = "中毒",
            buffs = { { id = "poison", seconds = 45 } },
            tiers = {
                ii = { buffs = { { id = "poison_ii", seconds = 21 } } },
                long = { buffs = { { id = "poison", seconds = 90 } } },
            },
        },
        regeneration = {
            label = "生命恢复",
            buffs = { { id = "regeneration", seconds = 45 } },
            tiers = {
                ii = { buffs = { { id = "regeneration_ii", seconds = 22 } } },
                long = { buffs = { { id = "regeneration", seconds = 90 } } },
            },
        },
        fire_resistance = {
            label = "抗火",
            fireResistSeconds = 180,
            buffs = { { id = "fire_resistance", seconds = 180 } },
            tiers = {
                long = {
                    fireResistSeconds = 480,
                    buffs = { { id = "fire_resistance", seconds = 480 } },
                },
            },
        },
        water_breathing = {
            label = "水下呼吸",
            waterBreathingSeconds = 180,
            buffs = { { id = "water_breathing", seconds = 180 } },
            tiers = {
                long = {
                    waterBreathingSeconds = 480,
                    buffs = { { id = "water_breathing", seconds = 480 } },
                },
            },
        },
        night_vision = {
            label = "夜视",
            nightVisionSeconds = 180,
            buffs = { { id = "night_vision", seconds = 180 } },
            tiers = {
                long = {
                    nightVisionSeconds = 480,
                    buffs = { { id = "night_vision", seconds = 480 } },
                },
            },
        },
        invisibility = {
            label = "隐身",
            invisibilitySeconds = 180,
            buffs = { { id = "invisibility", seconds = 180 } },
            tiers = {
                long = {
                    invisibilitySeconds = 480,
                    buffs = { { id = "invisibility", seconds = 480 } },
                },
            },
        },
        weakness = {
            label = "虚弱",
            buffs = { { id = "weakness", seconds = 90 } },
        },
        slow_falling = {
            label = "缓降",
            slowFallSeconds = 90,
            buffs = { { id = "slow_falling", seconds = 90 } },
            tiers = {
                long = {
                    slowFallSeconds = 240,
                    buffs = { { id = "slow_falling", seconds = 240 } },
                },
            },
        },
        turtle_i = {
            label = "神龟药水",
            buffs = { { id = "turtle_master", seconds = 20 } },
            tiers = {
                long = { buffs = { { id = "turtle_master", seconds = 40 } } },
            },
        },
-- 神龟 II 档已有独立物品，档位数值就写在本条里，不再挂 tiers
        turtle_ii = {
            label = "神龟药水 II",
            buffs = { { id = "turtle_master_ii", seconds = 20 } },
        },
    },
-- 喷溅效果衰减：投掷命中时按这个系数缩短时长（原版口径）
    SplashDurationScale = 0.5,   -- 喷溅 = 直接喝的 50%
}
