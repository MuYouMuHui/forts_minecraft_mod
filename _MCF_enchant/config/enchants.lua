-- config/enchants.lua —— 附魔拓展数据表。
-- 词条定义（上限 / 分组 / 三语名）在 sid.lua 的 MCF_ENCH 里（全家族共用一份）；
-- 本文件只描述"哪些词条出书"以及三台设备 / 三叉戟的可调参数。
-- 同时给全局与 return 值：dofile 的返回值在某些装载阶段拿不到，两边都认。
MCF_ENCHANT_CONFIG = {
    -- 附魔书清单（39 条，分组顺序与 sid.lua 的 Register 一致）
    -- 物品 id = BookItemPrefix .. id，图标 = MCF_ICON_BOOK_<大写 id>
    Books = {
        { id = "sharpness" },
        { id = "smite" },
        { id = "bane_of_arthropods" },
        { id = "knockback" },
        { id = "fire_aspect" },
        { id = "looting" },
        { id = "sweeping" },
        { id = "lunge" },
        { id = "efficiency" },
        { id = "silk_touch" },
        { id = "fortune" },
        { id = "unbreaking" },
        { id = "mending" },
        { id = "power" },
        { id = "punch" },
        { id = "flame" },
        { id = "infinity" },
        { id = "quick_charge" },
        { id = "piercing" },
        { id = "multishot" },
        { id = "loyalty" },
        { id = "impaling" },
        { id = "channeling" },
        { id = "riptide" },
        { id = "protection" },
        { id = "fire_protection" },
        { id = "projectile_protection" },
        { id = "blast_protection" },
        { id = "feather_falling" },
        { id = "thorns" },
        { id = "respiration" },
        { id = "aqua_affinity" },
        { id = "depth_strider" },
        { id = "frost_walker" },
        { id = "soul_speed" },
        { id = "swift_sneak" },
        { id = "density" },
        { id = "breach" },
        { id = "wind_burst" },
    },
    BookItemPrefix = "ench_book_",
    -- 附魔台：书架按切比雪夫距离计数（含斜角，不含台子自身格）
    Table = {
        BookshelfRadius = 2,
        BookshelfCap = 15,
        -- 个人附魔种子：开局第一帧给每个队伍定一枚，之后每次附魔成功换一枚
        -- （种子只决定出哪几条词条，等级仍由档位与书架数决定；Enabled=false 回到按台面重掷）
        Seed = { Enabled = true, Max = 2147483647 },
        -- 三档：等级消耗 / 青金石消耗 / 词条等级权重（书架越多等级越高）
        -- 档位本身也逐档 +1 级（同一件东西、没书架时第 3 档就是 3 级）
        -- extraChance：该档有概率再多挂一条词条；extraChance2：再挂第三条的概率
        Options = {
            { levels = 1, lapis = 1, scale = 0.30 },
            { levels = 2, lapis = 2, scale = 0.60, extraChance = 0.40 },
            { levels = 3, lapis = 3, scale = 1.00, extraChance = 0.80, extraChance2 = 0.35 },
        },
    },
    -- 铁砧：词条合并 / 附魔书应用 / 同物品修复的经验等级消耗
    Anvil = {
        LevelsPerEnchantLevel = 1,
        LevelsPerBook = 1,
        LevelsPerRepair = 2,
        RepairPerMaterial = 0.25,  -- 同类物品合成修复的耐久比例（原版 25%）
        MaxLevels = 39,            -- 原版"过于昂贵"阈值
    },
    -- 三叉戟（投掷与近战参数；近战走剑链路，投掷走射弹系统）
    Trident = {
        item = "trident",
        damage = 8,
        durability = 250,
        ThrowSpeed = 18,        -- 初速（格/秒）
        ThrowGravity = 12,      -- 重力（格/秒²）
        ThrowLife = 8,          -- 飞行寿命（秒）
        ThrowCooldown = 0.6,    -- 出手冷却（秒）
        ImpalingBonus = 2.5,    -- 穿刺对水生 / 潮湿目标的每级额外伤害
        LoyaltyReturnSpeed = 26,-- 忠诚回飞的接近速度（格/秒）
        -- 插在地上当实体存在时：多久能被捡 / 多久后还没人捡就变掉落物
        LandedPickupDelayFrames = 13,   -- 落地后多少物理帧才能捡（约 0.5 秒）
        LandedPickupRadius = 1.6,       -- 拾取半径（格）
        LandedLifeFrames = 1500,        -- 插住存在时间（物理帧，约 60 秒）
    },
    -- 经验球拾取半径（格）
    OrbPickupRadius = 0.9,
}
return MCF_ENCHANT_CONFIG
