-- config/enchants.lua —— 附魔拓展数据表。
-- 词条定义（上限 / 分组 / 三语名）在 sid.lua 的 MCF_ENCH 里（全家族共用一份）；
-- 本文件只描述"哪些词条出书"以及三台设备 / 三叉戟的可调参数。
-- 同时给全局与 return 值：dofile 的返回值在某些装载阶段拿不到，两边都认。
MCF_ENCHANT_CONFIG = {
    -- 附魔书清单：物品 id = BookItemPrefix .. id，图标 = MCF_ICON_BOOK_<大写 id>
    Books = {
        { id = "sharpness" },
        { id = "smite" },
        { id = "bane_of_arthropods" },
        { id = "knockback" },
        { id = "fire_aspect" },
        { id = "looting" },
        { id = "sweeping" },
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
        { id = "loyalty" },
        { id = "impaling" },
        { id = "protection" },
        { id = "fire_protection" },
        { id = "projectile_protection" },
        { id = "blast_protection" },
    },
    BookItemPrefix = "ench_book_",
    -- 附魔台：书架按切比雪夫距离计数（含斜角，不含台子自身格）
    Table = {
        BookshelfRadius = 2,
        BookshelfCap = 15,
        -- 三档：等级消耗 / 青金石消耗 / 词条等级权重（书架越多等级越高）
        Options = {
            { levels = 1, lapis = 1, scale = 0.30 },
            { levels = 2, lapis = 2, scale = 0.60 },
            { levels = 3, lapis = 3, scale = 1.00 },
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
    },
    -- 经验球拾取半径（格）
    OrbPickupRadius = 0.9,
}
return MCF_ENCHANT_CONFIG
