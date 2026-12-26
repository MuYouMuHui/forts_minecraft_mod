-- config/sound.lua —— MCF 音效总配置（纯数据）
Grid.SoundConfig = Grid.SoundConfig or {}
local C = Grid.SoundConfig
-- 总参数
C.Settings = {
    -- 总开关：false = 整套音效静音（方块、人物一起关）
    Enabled = true,
    -- 播放位置的 3D 声场深度：0 = 和人物/方块同一世界平面
    Z = 0,
    -- 行走循环：每走这么久播一次脚步；奔跑缩短、潜行拉长
    StepInterval = 0.42,
    StepRunScale = 0.72,
    StepCrouchScale = 1.35,
    MinStepInterval = 0.16,
    -- 一次性音效的最小间隔（秒）：防止网络重发 / 同一帧多次触发叠成一团
    JumpCooldown = 0.25,
    LandCooldown = 0.12,
    AttackCooldown = 0.15,
    HurtCooldown = 0.12,
    EatCooldown = 0.05,
    -- 喝药水：一个冷却时长内只响一声（连点 / 网络重发不叠音）
    DrinkCooldown = 0.30,
    ShieldBlockCooldown = 0.20,
    BowDrawCooldown = 0.08,
    BowFullCooldown = 0.15,
    BowFireCooldown = 0.05,
    BowNoArrowCooldown = 0.30,
    BowHitCooldown = 0.03,
-- 弩：装填起 / 中 / 末共用同一个冷却，发射与命中各自一条
    CrossbowLoadCooldown = 0.30,
    CrossbowShootCooldown = 0.05,
    CrossbowHitCooldown = 0.03,
-- 长矛：发动冲锋 / 冲锋命中 / 戳刺命中 / 戳刺落空 各自一条
    SpearUseCooldown = 0.30,
    SpearAttackCooldown = 0.05,
    SpearHitCooldown = 0.05,
    SpearMissCooldown = 0.05,
    -- 重锤：三段击中音效共用一条冷却（ground / ground_heavy / air）
    MaceHitCooldown = 0.05,
    EatLoopInterval = 0.21,
    EatLoopCount = 7,
    EatBurpDelay = 0,
    -- 饮用读条：吞咽循环的间隔（秒），读条结束（完成 / 中断）即停
    DrinkLoopInterval = 0.21,
    -- 液体 / 火焰一次性音效的最小间隔（秒）
    EnterWaterCooldown = 0.30,   -- 进水（蹚水入水）
    ExitWaterCooldown = 0.30,    -- 出水（上岸）
    FallWaterCooldown = 0.50,    -- 坠落进水（空中入水，重落水声）
    OnFireCooldown = 0.50,       -- 点燃瞬间
    FireOutCooldown = 0.30,      -- 进水灭火（嘶的一声）
    BucketCooldown = 0.15,       -- 桶收集 / 倾倒（同一种音效的最小间隔）
    BlockEditCooldown = 0.05,    -- 岩浆浇灭嘶声（同一帧大量浇灭只响一声）
    -- 岩浆浸入 / 离开：需求 m00003「进入熔岩的音效与水不同且应为无音效」。
    -- true = 进 / 出岩浆一律静音：只更新泡液状态，绝不复用
    -- enter_water / exit_water / fall_water 那三条"水"音效；
    -- false = 进 / 出岩浆改用 LavaWetCooldown 节流、播 Conf.Player.enterLava /
    -- exitLava（默认没配 = 依旧静音，想要声音自己往配置表加条目）。
    LavaWetSilent = true,
    LavaWetCooldown = 0.40,      -- 岩浆浸入 / 离开的最小间隔（LavaWetSilent=false 时才用）
    -- 岩浆环境音：每这么久随机挑一格岩浆播一次（秒），播放时再乘 0.6~1.4 抖动
    LavaAmbientInterval = 10.0,  -- 迸裂 / 环境声
    -- 地狱传送门：环境循环的重触发间隔（秒）与可闻半径（格）。
    -- FMOD 事件是一次性的，"循环"用节拍重触发补出来（与岩浆环境音同款）
    PortalAmbientInterval = 5.0,
    PortalAmbientRadius = 7.0,
    -- 进门音的最小间隔（秒）：单次进门只响一声，
    -- 冷却只用来挡站在门口边缘时进 / 出抖动造成的连响
    PortalInsideCooldown = 3.0,
    -- 村民待机环境音：靠近村民时的重触发间隔（秒）与可闻半径（格）
    VillagerAmbientInterval = 6.0,
    VillagerAmbientRadius = 7.0,
    -- 环境动物 / 怪物待机音：玩家靠近后的重触发间隔（秒）与各自可闻半径（格）
    EntityAmbientInterval = 7.0,
    EntityAnimalRadius = 2.0,
    EntityMonsterRadius = 6.0,
    -- 实体音效从脚底抬高多少格（声音从身体中段发出，不闷在地面）
    EntityVoiceHeight = 0.7,
    -- 摔伤判定：伤害 >= 这个值才用 fallHurt（没配 fallHurt 时退回 hurt）
    FallHurtMinDamage = 1,
    -- 人物音效相对脚底的抬高量（格）：跳跃 / 攻击 / 受伤 / 进食从胸口发出
    ChestHeight = 0.9,
    -- 多久没收到某个玩家的运动事件就清掉他的脚步节拍状态（秒）
    StateTimeout = 2.5,
    -- 调试日志：true = 每次播放打一行（只在排查路径时开）
    Debug = false,
}
-- 一、方块音效类型表（先定义表，再被 id 复用）
-- 每种类型五个时机：
-- step 站在这种方块上行走（循环，按间隔重触发）
-- land 落到这种方块上（着陆一次）
-- mine 挖掘过程中（循环，由挖掘逻辑按随机间隔调用）
-- break 方块被破坏后（一次）
-- place 方块被放置后（一次）
C.Tables = {
    -- 草方块：草皮 / 草径 / 菌丝 等 category = "grass" 的方块
    grass = {
        step  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        land  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        mine  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        ["break"] = {
            "Minecraft/Sounds/grass/Grass_dig"
        },
        place = {
            "Minecraft/Sounds/grass/Grass_dig"
        },
    },
    -- 泥土 / 沙 / 黏土 等松软地面
    dirt = {
        step  = {
            "Minecraft/Sounds/gravel/Gravel_step"
        },
        land  = {
            "Minecraft/Sounds/gravel/Gravel_step"
        },
        mine  = {
            "Minecraft/Sounds/gravel/Gravel_step"
        },
        ["break"] = {
            "Minecraft/Sounds/gravel/Gravel_dig"
        },
        place = {
            "Minecraft/Sounds/gravel/Gravel_dig"
        },
    },
    -- 石头 / 圆石 / 砖 等硬岩
    stone = {
        step  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        land  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        mine  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        ["break"] = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
        place = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
    },
    -- 深板岩系（比石头更闷）
    deepslate = {
        step  = {
            "Minecraft/Sounds/deepslate/Deepslate_step"
        },
        land  = {
            "Minecraft/Sounds/deepslate/Deepslate_step"
        },
        mine  = {
            "Minecraft/Sounds/deepslate/Deepslate_step"
        },
        ["break"] = {
            "Minecraft/Sounds/deepslate/Deepslate_break"
        },
        place = {
            "Minecraft/Sounds/deepslate/Deepslate_place"
        },
    },
    -- 木头：原木 / 木板 / 工作台 / 箱子 / 木门
    wood = {
        step  = {
            "Minecraft/Sounds/wood/Wood_step"
        },
        land  = {
            "Minecraft/Sounds/wood/Wood_step"
        },
        mine  = {
            "Minecraft/Sounds/wood/Wood_step"
        },
        ["break"] = {
            "Minecraft/Sounds/wood/Wood_dig"
        },
        place = {
            "Minecraft/Sounds/wood/Wood_dig"
        },
    },
    -- 树叶（脚步轻、带沙沙声）
    leaves = {
        step  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        land  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        mine  = {
            "Minecraft/Sounds/grass/Grass_step"
        },
        ["break"] = {
            "Minecraft/Sounds/grass/Grass_dig"
        },
        place = {
            "Minecraft/Sounds/grass/Grass_dig"
        },
    },
    -- 矿石（石头 + 金属颗粒感）
    ore = {
        step  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        land  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        mine  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        ["break"] = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
        place = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
    },
    -- 金属块 / 矿物块（铁块、金块、钻石块……）
    metal = {
        step  = {
            "Minecraft/Sounds/metal_block/Metal_block_step"
        },
        land  = {
            "Minecraft/Sounds/metal_block/Metal_block_step"
        },
        mine  = {
            "Minecraft/Sounds/metal_block/Metal_block_step"
        },
        ["break"] = {
            "Minecraft/Sounds/metal_block/Metal_block_dig"
        },
        place = {
            "Minecraft/Sounds/metal_block/Metal_block_dig"
        },
    },
    -- 兜底：没有归类的方块 / 没有登记的新方块
    generic = {
        step  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        land  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        mine  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        ["break"] = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
        place = {
            "Minecraft/Sounds/stone/Stone_dig"
        },
    },
    -- 羊毛（16 色）：bank 里没有独立 wool 事件，复用草地软质路径。
    -- 关键是与放置 / 破坏共用同一个 Grid.Sound.Block 接口和唯一发声点。
    wool = {
        step = {
            "Minecraft/Sounds/Cloth"
        },
        land = {
            "Minecraft/Sounds/Cloth"
        },
        mine = {
            "Minecraft/Sounds/Cloth"
        },
        ["break"] = {
            "Minecraft/Sounds/Cloth"
        },
        place = {
            "Minecraft/Sounds/Cloth"
        },
    },
    -- 玻璃：只有破坏用玻璃碎裂声，其余时机一律走石头行走声
    glass = {
        step  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        land  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        mine  = {
            "Minecraft/Sounds/stone/Stone_step"
        },
        ["break"] = {
            "Minecraft/Sounds/glass/glass_break"
        },
        place = {
            "Minecraft/Sounds/stone/Stone_step"
        },
    },
    -- 黏液块：破坏用黏液的踩踏声，其余时机一律走 slime_dig
    slime = {
        step  = {
            "Minecraft/Sounds/slime/slime_dig"
        },
        land  = {
            "Minecraft/Sounds/slime/slime_dig"
        },
        mine  = {
            "Minecraft/Sounds/slime/slime_dig"
        },
        ["break"] = {
            "Minecraft/Sounds/slime/slime_step"
        },
        place = {
            "Minecraft/Sounds/slime/slime_dig"
        },
    },
}
-- 二、方块 -> 音效类型 的登记表
C.BlockTypes = {
    -- [Codex 2026-11-20] Nether wood and shroomlights use wood sounds.
    crimson_stem = "wood", warped_stem = "wood",
    crimson_planks = "wood", warped_planks = "wood",
    crimson_hyphae = "wood", warped_hyphae = "wood",
    stripped_crimson_stem = "wood", stripped_warped_stem = "wood",
    stripped_crimson_hyphae = "wood", stripped_warped_hyphae = "wood",
    shroomlight = "wood",
    -- 泥土系
    dirt = "dirt", 
    coarse_dirt = "dirt",
    rooted_dirt = "dirt",
    mud = "dirt",
    sand = "dirt",
    red_sand = "dirt",
    gravel = "dirt",
    clay = "dirt",
    -- TNT（需求：放置 / 破坏 / 踩踏三种音效全部走草方块那一套）
    -- ★ TNT 方块注册时 material = "dirt"（blocks/registry.lua），不登记的话
    -- 三种音效都会落到泥土组；名字查表优先级最高（sound.lua 的 TypeOfDef
    -- 先查 BlockTypes 再查 material），所以这一行就够了。
    tnt = "grass",
    -- 石头系
    stone = "stone",
    cobblestone = "stone",
    bedrock = "stone",
    brick = "stone",
    stone_brick = "stone",
    -- 深板岩系
    deepslate_top = "deepslate",
    deepslate = "deepslate",
    cobbled_deepslate = "deepslate",
    -- 木质：原木 / 木板 / 功能方块
    oak_log = "wood",
    spruce_log = "wood",
    birch_log = "wood",
    jungle_log = "wood",
    acacia_log = "wood",
    dark_oak_log = "wood",
    cherry_log = "wood",
    oak_planks = "wood",
    spruce_planks = "wood",
    birch_planks = "wood",
    jungle_planks = "wood",
    acacia_planks = "wood",
    dark_oak_planks = "wood",
    cherry_planks = "wood",
    crafting_table = "wood",
    chest = "wood",
-- 末影箱：石头质感（放置 / 破坏 / 踩踏都走 stone 那一套）
    ender_chest = "stone",
    -- 树叶
    oak_leaves = "leaves",
    spruce_leaves = "leaves",
    birch_leaves = "leaves",
    jungle_leaves = "leaves",
    acacia_leaves = "leaves",
    dark_oak_leaves = "leaves",
    cherry_leaves = "leaves",
    -- 金属块
    iron_block = "metal",
    pumpkin = "wood",
    melon = "wood",
    gold_block = "metal",
    copper_block = "metal",
    coal_block = "metal",
    diamond_block = "metal",
    emerald_block = "metal",
    lapis_block = "metal",
    redstone_block = "metal",
    netherite_block = "metal",
    -- 石质功能方块
    furnace = "stone",
    furnace_lit = "stone",
    -- 玻璃：玻璃碎裂 / 石头行走（见 C.Tables.glass）
    glass = "glass",
    -- 黏液块：slime_dig / slime_step（见 C.Tables.slime）
    slime_block = "slime",
}
-- 16 色羊毛统一归到 wool 组：新方块只要登记进 BlockTypes 就自动复用
-- place / break / mine 的既有播放链路（actions_sync.lua / mining.lua 零改动）。
local WOOL_COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
for i = 1, #WOOL_COLORS do
    C.BlockTypes[WOOL_COLORS[i] .. "_wool"] = "wool"
end
-- 方块 category -> 类型（注册表自动推断的 category）
C.CategoryTypes = {
    grass = "grass",
    soil = "soil", -- [Codex 2026-11-20]
    sapling = "grass",
    log = "wood",
    planks = "wood",
    leaves = "leaves",
    ore = "ore",
    rock = "stone",
    metal = "metal",
    block = "generic",
}
-- 方块 material -> 类型（category 没给结果时用；深板岩优先于 rock）
-- ★ wood 必须在这里登记：床这类 category = "functional" 的木制家具走不到
--   category 的 planks / log 分支，只有 material 能把它归到木声组。
C.MaterialTypes = {
    dirt = "dirt",
    stone = "stone",
    deepslate = "deepslate",
    wood = "wood",
}
-- 全都没命中时的兜底类型
C.DefaultType = "generic"
-- 三、人物音效（一次性 + 兜底脚步）
-- 这些音效每台客户端都会收到同一份事件；行走 / 着陆仍按“脚下方块类型”取表，
-- 这里只在脚下方块没有配置时兜底（例如悬空 / 未知方块）。
C.Player = {
    -- 起跳（每帧广播里检测到“刚离地”时播一次）
    jump = {},       -- 例：{ "event:/mcf/player/jump" }
    -- 攻击 / 空挥：按蓄力与武器分四档，由出刀端广播、各端复刻
    attack = {
        "Minecraft/Sounds/player/attack/Sweep"
    },          -- 兜底：例 { "event:/mcf/player/swing_1" }
    attack_light = {
        "Minecraft/Sounds/player/attack/Weak"
    },    -- 轻击 weak：提前出刀 / 蓄力不足
    attack_heavy = {
        "Minecraft/Sounds/player/attack/Strong"
    },    -- 重击 strong：蓄满或斧头
    attack_crit = {
        "Minecraft/Sounds/player/attack/Critical"
    },     -- 暴击 crit：跳劈（离地且蓄力达标）
    attack_sweep = {
        "Minecraft/Sounds/player/attack/Sweep"
    },    -- 横扫 sweep：剑同时扫到多人
    -- 受击（普通伤害）
    hurt = {
        "Minecraft/Sounds/player/hurt"
    },       -- 例：{ "event:/mcf/player/hurt" }
    -- 物品耐久耗尽断裂：由扣耐久的共同结算处按人物位置播（mcf_players_shared_damage_item /
    -- mcf_players_shared_damage_worn）。空表 = 静默（默认关：音库里的对应音效路径
    -- 未逐一验证，想开就填一条已验证的路径，例如 { "Minecraft/Sounds/player/attack/Weak" }）
    itemBreak = {},
    -- 不死图腾复活（kind = "totem"）：触发时由复活结算处广播；"NULL" 占位 = 静默
    totem = { 
        "Minecraft/Sounds/Totem_of_Undying" 
    },
    -- 盾牌格挡成功：举着盾被打中时由受击结算处广播（_MCF_actors 的 V.OnHit）
    shieldBlock = {
        "Minecraft/Sounds/shield/Shield_block"
    },
    -- 摔伤（source == "fall" 且伤害达到 FallHurtMinDamage；没配就退回 hurt）
    fallHurt = {},   -- 例：{ "event:/mcf/player/fall_hurt" }
    -- 着火掉血（source == "fire"，着火 BUFF 的持续伤害；没配就退回 hurt）
    fireHurt = {
        "Minecraft/Sounds/player/hurt_fire"
    },
    -- 点燃瞬间：着火 BUFF 从无到有时播一次（onApply 回调发出）
    onFire = {
        "Minecraft/Sounds/player/hurt_fire"
    },
    -- 进水灭火：着火中泡进水里被浇灭时播一次（Step 的 extinguishInWater 分支发出）
    fireOut = {
        "Minecraft/Sounds/Fizz"
    },
    -- 进水（干 -> 湿、着地状态）：MC 原版入水声
    enterWater = {
        "Minecraft/Sounds/Entering_water"
    },
    -- 出水（湿 -> 干）：MC 原版出水声
    exitWater = {
        "Minecraft/Sounds/Exiting_water"
    },
    -- 坠落进水（干 -> 湿、此前在空中）：重落水声（库里带 heavy_splash 变体）
    fallWater = {
        "Minecraft/Sounds/player/water_splash"
    },
    -- 岩浆（需求 m00003）：进 / 出岩浆默认 **静音** —— 这里故意不配条目，
    -- sound.lua 的 PlayWet 拿到 nil 路径就直接不发声；而且岩浆绝不会复用
    -- 上面 enterWater / exitWater / fallWater 那三条"水"音效（由
    -- C.Settings.LavaWetSilent 控制走到哪条分支）。
    -- 想给岩浆配自己的声音：取消下面两行注释填上路径，再把
    -- C.Settings.LavaWetSilent 改成 false。
    -- enterLava = { "Minecraft/Sounds/lava/..." },
    -- exitLava = { "Minecraft/Sounds/lava/..." },
    -- 进食：eat 是“咀嚼”循环里的一帧，由 sound.lua 按 EatLoopInterval 连播
    eat = {
        "Minecraft/Sounds/player/eat"
    },        -- 例：{ "event:/mcf/player/eat" }
    -- 打嗝：咀嚼循环结束后补一声（MC 的 burp）
    burp = {
        "Minecraft/Sounds/player/burp"
    },       -- 例：{ "event:/mcf/player/burp" }
    -- 喝药水：读条期间循环连播，结算完成再补收尾一声（各端各播）
    drink = {
        "Minecraft/Sounds/player/drink"
    },
    -- 兜底脚步（脚下方块类型没配 step 时）
    step = {},
    -- 兜底着陆（脚下方块类型没配 land 时）
    land = {},
}
-- 四、弓（弓 / 箭）音效
C.Ranged = {
    -- ---- 拉弓 ----------------------------------------------------------------
    -- 开始拉弓（stage 0 起手）。空 = 静默。
    draw = {},
    -- draw = { "Minecraft/Sounds/player/attack/Weak" },
    -- 按阶段挑路径：drawStages[stage] 覆盖 draw，只对 kind=draw 生效。
    -- 阶段号来自 config/ranged.lua 的 Stage0/1/2（0..fullStage），默认 0/1/2/3。
    -- 想让"越拉越紧"有层次，就逐级填不同的（或同一）事件。
    drawStages = {
        -- [1] = { "Minecraft/Sounds/player/attack/Weak" },
        -- [2] = { "Minecraft/Sounds/player/attack/Sweep" },
    },
    -- 拉满：stage 达到 fullStage 时播一次（同一发箭只播一次，去重靠
    -- sound.lua 的 bowStates[pid].fullPlayed，放箭后自动复位）。
    full = {},
    -- full = { "Minecraft/Sounds/player/attack/Critical" },
    -- ---- 放箭 ----------------------------------------------------------------
    fire = {
        "Minecraft/Sounds/bow/Bow_shoot"
    },
    -- ---- 没有箭 --------------------------------------------------------------
    -- 空弦：没有弹药还想放箭。默认借用轻挥（短、弱），符合"空放"的听感。
    noarrow = {
    },
    -- ---- 箭命中 --------------------------------------------------------------
    -- 命中玩家 / 生物：原版的"叮"，音频库里叫 Succesfull_Hit（少一个 l，拼写别改）
    hit_entity = {
        "Minecraft/Sounds/bow/Succesfull_Hit"
    },
    -- 命中地形 / 方块：留空 = 按命中格方块类型取它自己的 break 撞击声
    -- （草是 Grass_dig、石头是 Stone_dig、木头是 Wood_dig……）
    -- scripts/sound.lua 的 ResolveBow() 会自动去查 C.Tables[类型].break，
    -- 所以这里留空反而更好：地面材质有变化，听感更准。
    -- 想全部统一成一声，就在这儿填固定路径（填了就不再按方块查）。
    hit_terrain = {},
    -- ---- 位置与阶段 ----------------------------------------------------------
    -- 弓音效相对脚底抬高多少（格）：拉/放从举弓高度发，比脚步高
    -- 不填就用 C.Settings.ChestHeight（0.9）
    height = 1.1,
    -- 命中类（hit_entity / hit_terrain）的抬高量：命中点在箭的位置，
    -- 不宜过高。不填 = 用上面的 height
    hitHeight = 0.5,
    -- 拉满的判定阶段号：stage >= 这个值算拉满。和 config/ranged.lua 的
    -- Stage0/1/2（0.20/0.55/0.90）对应，0/1/2 三级之后的第四级 = 3
    fullStage = 3,
}
-- 五、世界事件音效（跟人无关、以格子为源的一次性音效）
-- 播放入口：scripts/sound.lua 的 S.BlockEdit —— 方块编辑事件在全端应用时
-- 播放，所以联机时每个客户端都能听到（和挖/放方块的音效同一条路）。
C.World = {
    -- 岩浆被水浇灭：岩浆源 -> 黑曜石 / 流动岩浆 -> 圆石，转换成功的那一声嘶
    lavaQuench = {
        "Minecraft/Sounds/Fizz"
    },
    -- 岩浆环境音：每隔一段时间随机挑一格岩浆播（sound.lua 的 S.Update 驱动）
    lavaAmbient = {
        "Minecraft/Sounds/lava/Lava_ambient"
    },
    -- 经验收集 / 升级：与羊毛 place / break 共用同一套 C.Tables / S.PlayAt 机制，
    -- 由 scripts/bedwars/sound.lua 的 Sound.XP 读取并交给唯一发声点。
    -- bank 里没有独立 experience / levelup 事件，复用已存在的路径保证能响。
    xpCollect = {
        "Minecraft/Sounds/level"
    },
    levelUp = {
        "Minecraft/Sounds/levelup"
    },
    -- 爆炸（TNT 引信到点 / 火焰弹命中，scripts/explosion.lua 的 PlaySound 调 S.PlayAt）：
    -- 事件名取自 audio/Minecraft.strings.bank 的字符串表（"plosion" 片段 =>
    -- Minecraft/Sounds/explosion），是 bank 里真实存在的事件，不需要额外资源。
    explosion = {
        "Minecraft/Sounds/Explosion"
    },
    -- 箱子 / 末影箱打开（关闭不配）。事件名来自 audio/Minecraft.strings.bank，
    -- 读取方是 scripts/sound.lua 的 S.ChestOpen，空表 = 静默。
    chestOpen = {
        "Minecraft/Sounds/Chest_open"
    },
    enderChestOpen = {
        "Minecraft/Sounds/EnderChest_open"
    },
    -- 铁砧落地：坠落结束时按落点播一次（读取方 scripts/blocks/gravity.lua）
    anvilLand = {
        "Minecraft/Sounds/anvil/Anvil_land"
    },
}
-- 五点五、床被破坏音效（起床战争拆床 / blocks/bed.lua 的 OnCellRemoved 上报）
-- 事件名取自 audio/Minecraft.strings.bank 的字符串表（"b" + "ed_breaking"），
-- bank 里确实有 bed_breaking 事件，所以拆床能直接响。
C.Bed = {
    -- 床被拆掉（一拆就是两格一起没，只播一次）
    break_ = {
        "Minecraft/Sounds/bed_breaking"
    },
    -- 注：Lua 里 break 是关键字，不能写成 C.Bed.break —— 配置键统一叫 break_，
    -- 读取方（scripts/sound.lua 的 S.BedBreak）也用 break_，别改成别的名字。
}
-- 五点六、弩（装填 / 发射 / 命中）音效
-- 事件名与 scripts/player/vitals/07_ranged.lua 的 crossbow_* 一一对应；
-- 空表 = 该时机静音；enabled = false = 整套弩音效关闭。
-- bank 里没有弩原生样本，默认复用已有事件，想换成别的路径直接改这里。
C.Crossbow = {
    enabled = true,
    load_start = {
        "Minecraft/Sounds/crossBow/loading_start"
    },
    load_middle = {
        "Minecraft/Sounds/crossBow/middle"
    },
    load_end = {
        "Minecraft/Sounds/crossBow/loading_end"
    },
    shoot = {
        "Minecraft/Sounds/crossBow/shoot"
    },
    hit = {
        "Minecraft/Sounds/bow/Succesfull_Hit"
    },
-- 音效相对脚底抬高（格）：装填 / 发射从胸口发出，命中贴命中点
    height = 1.1,
    hitHeight = 0.5,
}
-- 五点七、长矛音效（发动冲锋 / 冲锋命中 / 戳刺命中 / 戳刺落空）
-- 事件名带 spear_ 前缀，经 MCFPlayers.SoundEvents.Fx 广播（全端复刻）；
-- 播放时机都在持矛者一端判定：
-- · use    右键发动冲锋（09_spear.lua 的 V.SpearStart 起手成功）
-- · attack 冲锋突刺命中目标（V.SpearStep 结算那一击）
-- · hit    左键戳刺命中（V.SpearJab 打到至少一个目标）
-- · miss   左键戳刺落空（V.SpearJab 一个目标都没打到）
-- 材质分两套（bank 里只有这两组 Spear 事件）：默认组给石 / 铜 / 铁 /
-- 金 / 钻石 / 下界合金，木矛走 classes.wood。
C.Spear = {
    enabled = true,
    use = {
        "Minecraft/Sounds/Spear/Spear_use"
    },
    attack = {
        "Minecraft/Sounds/Spear/Spear_attack"
    },
    hit = {
        "Minecraft/Sounds/Spear/Spear_hit"
    },
    miss = {
        "Minecraft/Sounds/Spear/Spear_miss"
    },
    -- 材质覆盖表：键 = 音效类名，结构同上；某时机没配就退回默认组
    classes = {
        wood = {
            use = {
                "Minecraft/Sounds/Spear/wood/Spear_use"
            },
            attack = {
                "Minecraft/Sounds/Spear/wood/Spear_attack"
            },
            hit = {
                "Minecraft/Sounds/Spear/wood/Spear_hit"
            },
            miss = {
                "Minecraft/Sounds/Spear/wood/Spear_miss"
            },
        },
    },
    -- 手持物品名 -> 音效类：木矛用 wood 组，其余材质不登记 = 走默认组
    materialClass = {
        wooden_spear = "wood",
    },
    -- 音效相对脚底抬高（格）：四条都从持矛者胸口发出
    height = 1.1,
}
-- 五点七点五、重锤（下落重击）击中音效
-- 事件名带 mace_ 前缀，经 MCFPlayers.SoundEvents.Fx 广播（全端复刻）；
-- 播放时机在持锤者一端的重击命中结算处（04_combat.lua 的 V.Attack）：
-- · ground       目标站在地面 + 下落 ≤ 5 格（原版 1.21 的 smash_ground）
-- · ground_heavy 目标站在地面 + 下落 > 5 格（原版的 smash_ground_heavy）
-- · air          目标在空中（原版的 smash_air）
-- 普通挥击（没触发下落重击）不走这里，仍按四档攻击音效播。
C.Mace = {
    enabled = true,
    ground = {
        "Minecraft/Sounds/mace/ground"
    },
    ground_heavy = {
        "Minecraft/Sounds/mace/ground_heavy"
    },
    air = {
        "Minecraft/Sounds/mace/air"
    },
    -- 音效相对脚底抬高（格）：从持锤者胸口发出（命中点就在近战距离内）
    height = 1.1,
}
-- 六、可投掷物品音效
-- 播放入口（都在全端共同路径上，各端各自播一次）：
-- · throw 出手瞬间（scripts/throwables.lua 的 Throw 成功后）
-- · hit 命中瞬间（火焰弹命中爆炸 / 末影珍珠命中落点）
-- · teleport 末影珍珠命中传送（throwables.lua 的 PearlHit 钩子）
-- · place TNT 方块放下（scripts/explosion.lua 的 E.OnPlacedShared）
-- · destroy TNT 方块被挖掉（explosion.lua 挂在 block.break 上）
-- · ignite TNT 被点燃开始闪烁（scripts/explosion.lua 的 E.Prime）
-- · explode TNT 爆炸（E.Explode 的 PlaySound 走 C.World.explosion）
-- 填法与 C.World 一致：事件路径数组，空表 = 静默（不报错）。
-- ★ 事件名都取自 audio/Minecraft.strings.bank 的字符串表：
-- "hast_fireball" => ghast_fireball、"plosion" => explosion、
-- "b"+"ed_breaking" => bed_breaking、"ortal" => portal、
-- "tone/Stone_" => stone/Stone_（s + tone/ 共享前缀）。
C.Throwable = {
    ender_pearl = {
        throw = {
            "Minecraft/Sounds/bow/Bow_shoot"
        },
        -- 命中落点：末影珍珠落地 / 命中生物都是"啪"的一下传送（bank 里没有专用事件，
        -- 用 portal 的传送音最贴）。
        hit = {
            "Minecraft/Sounds/portal"
        },
        -- 命中传送：与 hit 同源，留空避免同一瞬间响两遍
        teleport = {},
    },
    fire_charge = {
        -- 出手：恶魂火球（火焰弹飞行物的原版原型）
        throw = {
            "Minecraft/Sounds/Ghast_fireball"
        },
        -- 命中：爆炸事件（命中即炸）
        hit = {
            "Minecraft/Sounds/Explosion"
        },
    },
    tnt = {
        throw = {
            "Minecraft/Sounds/bow/Bow_shoot"
        },       -- 扔出点燃的 TNT（饥饿游戏）
        -- 放下 TNT 方块：石头落地声（bank 里没有 TNT 专用 place 事件）
        place = {
            "Minecraft/Sounds/stone/Stone_place"
        },
        -- TNT 方块被挖掉：石头破坏声
        destroy = {
            "Minecraft/Sounds/stone/Stone_break"
        },
        -- 点燃（打火石 / 放置即燃 / 连锁）：嘶嘶引信声
        ignite = {
            "Minecraft/Sounds/Fuse"
        },
        -- 爆炸：与 C.World.explosion 同源（E.Explode 走 PlaySound，这里只作语义别名）
        explode = {
            "Minecraft/Sounds/Explosion"
        },
        -- 点燃统一用上面的 ignite，不再有 fuse 键。
    },
-- 风弹：出手借弓的射击声；风爆用 1.21 风弹专用的风爆声
--（E.Explode 的 PlaySound 走这里的 hit 键）
    wind_charge = {
        throw = {
            "Minecraft/Sounds/bow/Bow_shoot"
        },
        hit = {
            "Minecraft/Sounds/wind/Wind_charge_wind_burst"
        },
    },
-- 喷溅药水：出手借弓的射击声，落点碎裂用玻璃破坏声
--（throw 在 03_throw 的 ThrowPotion 与 ranged/07_sync 的远端补播，
--  hit 在 10_fx 的 FX.Spawn，与落点特效共用去重键）
    splash_potion = {
        throw = {
            "Minecraft/Sounds/bow/Bow_shoot"
        },
        hit = {
            "Minecraft/Sounds/glass/glass_break"
        },
    },
-- 钓鱼竿：抛竿 / 收杆用原版钓具音效（Fishing_rod_cast / Bobber_retrieve）；
-- 勾中玩家 = 箭命中的"叮"（Succesfull_Hit）
    fishing_rod = {
        throw = {
            "Minecraft/Sounds/Fishing_rod/Fishing_rod_cast"
        },
        hook = {
            "Minecraft/Sounds/bow/Succesfull_Hit"
        },
        reel = {
            "Minecraft/Sounds/Fishing_rod/Bobber_retrieve"
        },
    },
}
-- 七、桶音效（收集 / 倾倒，格子为源，同走 S.BlockEdit 全端播放）
C.Bucket = {
    -- 空桶舀水（源头水面右键）
    fillWater = {
        "Minecraft/Sounds/water/fill_water"
    },
    -- 水桶倒水
    emptyWater = {
        "Minecraft/Sounds/water/empty_water"
    },
    -- 空桶舀岩浆
    fillLava = {
        "Minecraft/Sounds/lava/fill_lava"
    },
    -- 熔岩桶倒岩浆
    emptyLava = {
        "Minecraft/Sounds/lava/empty_lava"
    },
}
-- 八、地狱传送门音效（环境循环 / 站入门内 / 传送落地）
-- 事件名取自 audio/Minecraft.strings.bank 的字符串表（"ortal" 片段 =>
-- Minecraft/Sounds/portal），bank 里 portal / portal2 两个样本由事件随机抽播。
-- 三个时机走不同入口，空表 = 该时机静默：
-- · ambient 靠近激活传送门的环境循环：sound.lua 的 StepPortal 按间隔在门上重触发
--   （事件是一次性的，"循环" = 节拍补出来；各端各自计时，不进共享状态）
-- · inside 身体进入传送门填充格：进门边沿播一声，门内不补播
--   （传送落地前后人都站在门里 = 没有进门边沿，不会与 travel 叠成两声）
-- · travel 传送落地：Blueprint.ApplyUse 在全端结算成功时调 S.PortalTravel，
--   各端各自在落点播一声（与方块编辑音效同一条全端可闻的路）
C.Portal = {
    ambient = {
        "Minecraft/Sounds/Nether_Portal/Nether_Portal_ambient"
    },
    inside = {
        "Minecraft/Sounds/Nether_Portal/Nether_Portal_trigger"
    },
    travel = {
        "Minecraft/Sounds/Nether_Portal/Nether_Portal_travel"
    },
}
-- 九、村民音效（事件名取自 audio/Minecraft.strings.bank 的 Minecraft/Sounds/villager/）
-- · ambient 待机：靠近村民时按间隔随机重触发，各端各自计时（与传送门环境音同款）
-- · death 死亡：共享记录 alive 变 false 时各端在村民位置播一次
-- · hurt 受击：村民当前不可被攻击，条目先配好，等伤害入口接入后生效
-- · trade 打开交易界面 / yes 成交 / no 无法成交：全端在玩家位置同步播放
C.Villager = {
    ambient = {
        "Minecraft/Sounds/villager/ambient"
    },
    hurt = {
        "Minecraft/Sounds/villager/hurt"
    },
    death = {
        "Minecraft/Sounds/villager/death"
    },
    trade = {
        "Minecraft/Sounds/villager/trade"
    },
    yes = {
        "Minecraft/Sounds/villager/yes"
    },
    no = {
        "Minecraft/Sounds/villager/no"
    },
}
-- 九点五、环境动物 / 怪物音效
-- 路径统一为 Minecraft/Sounds/entity/<实体>/<事件>。
-- · ambient：玩家进入 kind 对应的半径后按 EntityAmbientInterval 随机重触发；
--   鸡 / 牛 / 羊 / 僵尸 / 骷髅 / 蜘蛛 / 苦力怕都配 say。
-- · hurt / death：共享记录 hurtFrame / alive 变化时各端本地播一次。
-- · plop：鸡下蛋；milk：空桶挤奶；fuse：苦力怕引燃。
-- 目录缺少 cow/death、sheep/hurt、chicken/death 时按 hurt / say 回落。
C.Entity = {
    chicken = {
        kind = "animal",
        ambient = { "Minecraft/Sounds/entity/chicken/say" },
        hurt = { "Minecraft/Sounds/entity/chicken/hurt" },
        death = { "Minecraft/Sounds/entity/chicken/hurt" },
        plop = { "Minecraft/Sounds/entity/chicken/plop" },
    },
    cow = {
        kind = "animal",
        ambient = { "Minecraft/Sounds/entity/cow/say" },
        hurt = { "Minecraft/Sounds/entity/cow/hurt" },
        death = { "Minecraft/Sounds/entity/cow/hurt" },
        milk = { "Minecraft/Sounds/entity/cow/milk" },
    },
    pig = {
        kind = "animal",
        ambient = { "Minecraft/Sounds/entity/pig/say" },
        hurt = { "Minecraft/Sounds/entity/pig/say" },
        death = { "Minecraft/Sounds/entity/pig/death" },
    },
    sheep = {
        kind = "animal",
        ambient = { "Minecraft/Sounds/entity/sheep/say" },
        hurt = { "Minecraft/Sounds/entity/sheep/say" },
        death = { "Minecraft/Sounds/entity/sheep/say" },
    },
    zombie = {
        kind = "monster",
        ambient = { "Minecraft/Sounds/entity/zombie/say" },
        hurt = { "Minecraft/Sounds/entity/zombie/hurt" },
        death = { "Minecraft/Sounds/entity/zombie/death" },
    },
    skeleton = {
        kind = "monster",
        ambient = { "Minecraft/Sounds/entity/skeleton/say" },
        hurt = { "Minecraft/Sounds/entity/skeleton/hurt" },
        death = { "Minecraft/Sounds/entity/skeleton/death" },
        -- bank 没有 skeleton/shoot；原版骷髅射箭就是弓的放弦声
        shoot = { "Minecraft/Sounds/bow/Bow_shoot" },
    },
    spider = {
        kind = "monster",
        ambient = { "Minecraft/Sounds/entity/spider/say" },
        hurt = { "Minecraft/Sounds/entity/spider/say" },
        death = { "Minecraft/Sounds/entity/spider/death" },
    },
    creeper = {
        kind = "monster",
        ambient = { "Minecraft/Sounds/entity/creeper/say" },
        hurt = { "Minecraft/Sounds/entity/creeper/say" },
        death = { "Minecraft/Sounds/entity/creeper/death" },
        fuse = { "Minecraft/Sounds/entity/creeper/fuse" },
    },
}
-- 十、酿造台音效
-- 事件名取自 audio/Minecraft.bank（"brewing_stand" 事件，bank 里有 1 / 2 两个样本，
-- 引擎自行随机抽播，所以这里只写一条路径）。
-- 播放时机：一炉酿完那一刻（85_brew 的 FinishStep 成功）。
-- 走的是全端共同的构路：TickBrew 每物理帧在所有端对同一份 data.mcfBrewing 推进，
-- 条件满足的帧各端一致 → 各端各自播一次，不需要额外广播。
C.Brew = {
    done = {
        "Minecraft/Sounds/brewing_stand"
    },
}
-- 十一、起床战争商店音效
-- 事件名取自 audio/Minecraft.strings.bank 的字符串表（"b" + "ed_pling"，与
-- bed_breaking 同一条前缀压缩规则），bank 里确实有 bed_pling 事件。
-- · buy 购买成功：全端在玩家位置同步播放（读取方 script/04_bedwars_api.lua 的
--   MCF_BW_Buy -> sound.lua 的 S.ShopBuyAtPid）。
-- · 购买失败不在这里配：复用村民音效 C.Villager.no。
C.BedWarsShop = {
    buy = {
        "Minecraft/Sounds/bed_pling"
    },
}
-- 十二、附魔台 / 铁砧成功音效
-- 附魔台按玩家位置播，铁砧按方块所在格播；读取方 scripts/sound.lua 的 S.EnchantAtPid / S.AnvilUseAt。
C.Enchant = {
    -- 附魔台出货成功
    success = {
        "Minecraft/Sounds/enchanting_table"
    },
    -- 铁砧合成 / 修复成功
    anvilUse = {
        "Minecraft/Sounds/anvil/Anvil_use"
    },
}
