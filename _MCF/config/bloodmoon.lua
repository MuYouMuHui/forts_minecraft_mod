-- config/bloodmoon.lua —— 血月筑城（Nightfall）模式配置（纯数据，无运行期副作用）
-- 所有数值集中在这里，运行时只读本表，不在业务脚本里写魔法数字。
-- 与 config/mode.lua 的关系：mode.lua 只管"投票界面上有什么、投出来什么值"，
-- 本文件管"这些值落地后每波多少怪、多少钱、多硬"。
Mode = Mode or {}
local BM = {}

-- ── 阶段时长（秒） ─────────────────────────────────────────────
BM.Phases = {
    Dawn = 12,       -- 日出缓冲：天光渐亮，玩家复活 / 补给站刷新
    Prep = 180,      -- 白天备战：默认值；实际取详情投票 prep 组（120/180/300）
    Dusk = 10,       -- 黄昏预警：红光渐起，提示"准备守夜"
    Night = 150,     -- 普通夜晚：常规波次
    Bloodmoon = 120, -- 血月之夜：高压波 + 血月指挥官（Boss）
    Victory = 25,    -- 胜利演出：守住最后一波后的收尾
}

-- ── 难度档位倍率 ─────────────────────────────────────────────
-- hp / dmg / speed / reward 乘到对应基础值上；count 乘到本波数量权重分母上。
-- ★ 2026-12-24 全档削弱：寻路修好后僵尸真的会挖穿 / 垫桥走到玩家身边，
--   旧面板第一夜就能围死人。dmg 降约 25%~30%、hp 降约 15%、count 降约 15%，
--   easy→doom 的相对强弱顺序保持不变。
BM.Difficulty = {
    easy    = { hp = 0.70, dmg = 0.65, speed = 0.88, reward = 1.10, count = 0.75, label_key = "detail_opt_diff_easy" },
    normal  = { hp = 0.85, dmg = 0.75, speed = 0.95, reward = 1.00, count = 0.85, label_key = "detail_opt_diff_normal" },
    hard    = { hp = 1.15, dmg = 0.95, speed = 1.02, reward = 1.10, count = 1.00, label_key = "detail_opt_diff_hard" },
    extreme = { hp = 1.45, dmg = 1.15, speed = 1.10, reward = 1.25, count = 1.15, label_key = "detail_opt_diff_extreme" },
    doom    = { hp = 2.05, dmg = 1.45, speed = 1.20, reward = 1.50, count = 1.35, label_key = "detail_opt_diff_doom" },
}

-- ── 波次导演：普通夜 / 血月夜 ────────────────────────────────
-- 每夜总怪数 = Base + PerWave * wave（再乘难度 count，四舍五入，至少 3）
-- 第一夜额外乘 FirstNightMul：刚开局只有一把木剑，别一上来就满编围殴
-- 单个刷新点每批数量 = BatchBase + floor((wave-1)/BatchStepWave)，上限 BatchMax
-- 批量间隔 = BatchInterval 秒（随时间从 BatchInterval 压到 BatchIntervalMin）
BM.Director = {
    BaseCount = 3,
    PerWaveCount = 1.7,
    FirstNightMul = 0.70,      -- 第 1 夜总怪数倍率（新手缓冲）
    BatchBase = 2,
    BatchStepWave = 3,
    BatchMax = 5,
    BatchInterval = 2.8,
    BatchIntervalMin = 1.1,
    SpawnEdgeMargin = 14,      -- 刷怪口距地图左右边缘的格数
    SpawnDepth = 3,            -- 刷怪口离地表下挖深度（挖进实心层）
    SpawnSpread = 2,           -- 刷怪口水平散布半径（格）
    BloodmoonCountMul = 1.45,  -- 血月夜总怪数倍率
    BloodmoonGolemCount = 1,   -- 血月夜额外石甲僵尸数（≥ 1 时每夜至少 1 只）
    MaxAlive = 10,             -- 同屏存活血月怪上限（含 Boss，死亡空出名额才刷下一批）
}

-- ── 开局基础基地与刷怪范围 ───────────────────────────────────
BM.StarterBase = {
    HouseWidth = 9,            -- 房子总宽（含左右墙，格）；底座居中，取奇数最整齐
    HouseWallHeight = 4,       -- 房子墙体高度（格）；门洞固定占最下面 2 格
    RoofOverhang = 1,          -- 屋顶向左右外挑的格数（0 = 不外挑）
    Gap = 5,                   -- 房子外墙到围墙内侧的间隔格数（院子宽度）
    WallThickness = 2,         -- 围墙厚度（格）
    WallHeight = 8,            -- 围墙高出地面的格数（不封顶，也不留门洞；玩家跳 2.81 格，只能靠梯子翻出去）
    WallTorch = true,          -- 墙顶靠外那一列再插一根火把（脚下是墙顶石头，当照明用）
    EdgeMargin = 2,            -- 对抗模式基地距地图左右边缘的格数
    SpawnRangeGap = 8,         -- 刷怪 X 范围与基地围墙外缘的安全间距（格）
    NaturalStructures = false, -- 血月局是否还刷自然结构（村庄/遗迹/矿井）：false = 整局不刷，基地绝不会被压
    NaturalKeepOutMargin = 4,  -- 自然结构禁建区（仅 NaturalStructures=true 时有用）：围墙外再各留几格
}

-- ── 僵尸基础面板（普通夜晚；血月夜在 Director 里叠倍率） ──────
-- 玩家满血 20、走路 2 格/秒、奔跑 4 格/秒：
--   · 伤害：普通难度每下 3 点、1 秒一击 → 满血挨 7 下（旧版 5 点 / 0.8 秒 = 4 下）
--   · 移速：基础 1.5，普通难度 ×0.95 ≈ 1.43，只有玩家走速的七成——
--     僵尸必须慢于走速，靠数量 + 拆墙施压，不能靠追人（旧版 2.4 比奔跑还难甩）
BM.Zombie = {
    hp = 20,
    dmg = 4,
    speed = 1.5,            -- 格/秒（普通难度 ≈ 1.43，明显慢于玩家走速 2）
    attackInterval = 1.0,   -- 秒
    attackRange = 1.3,      -- 格
    jumpHeight = 1.05,      -- 可跃上一格台阶
    nightHpMul = 1.0,
    bloodmoonHpMul = 1.6,
    bloodmoonSpeedMul = 1.25,
    goldDrop = 2,           -- 基础夜烬掉落
    goldPerWave = 1,        -- 每波额外夜烬
}

-- ── 石甲僵尸 / 血月 Boss（血月指挥官） ───────────────────────
BM.Golem = {
    hp = 100,
    dmg = 7,
    speed = 1.2,
    attackInterval = 1.2,
    attackRange = 1.8,
    goldDrop = 8,
    armor = 2,              -- 每次受击固定减伤
}

BM.Boss = {
    hp = 520,
    dmg = 13,
    speed = 1.5,
    attackInterval = 1.1,
    attackRange = 2.0,
    goldDrop = 60,
    slamRadius = 3,
    slamDamage = 10,
    slamCooldown = 8,
    summonCount = 3,
    summonCooldown = 12,
    chargeSpeed = 3.9,      -- 冲锋也只比玩家走速快一点，跑起来能甩掉
    chargeDamage = 16,
    chargeCooldown = 18,
    chargeRange = 12,
}

-- ── 夜烬经济与补给站 ─────────────────────────────────────────
-- 夜烬：击杀掉落 + 守夜完成结算奖励；只存在本局共同 data（全端同步）。
BM.Economy = {
    StartingGold = 40,
    WaveClearBonus = 10,
    WaveClearBonusPerWave = 3,
    BloodmoonClearBonus = 35,
    MaxGold = 9999,
    ShopRadius = 6,          -- 距补给站多少格内可购买（保留字段；当前按 B 随时打开）
    ReviveCostBase = 30,     -- 战地复苏：复活一名阵亡队友
}

-- 补给站商品：id / name_key / desc_key / cost / kind / effect
-- kind = "buff"（团队永久强化）/ "item"（一次性消耗品）/ "repair"（修墙）
BM.Shop = {
    { id = "iron_wall",   name_key = "bm_shop_iron_wall",   desc_key = "bm_shop_iron_wall_desc",
      cost = 35, kind = "buff", effect = "wall_hp",        value = 0.25, max_level = 3 },
    { id = "sharp_blade", name_key = "bm_shop_sharp_blade", desc_key = "bm_shop_sharp_blade_desc",
      cost = 40, kind = "buff", effect = "melee_dmg",      value = 0.20, max_level = 3 },
    { id = "swift_boots", name_key = "bm_shop_swift_boots", desc_key = "bm_shop_swift_boots_desc",
      cost = 30, kind = "buff", effect = "move_speed",     value = 0.12, max_level = 3 },
    { id = "night_lamp",  name_key = "bm_shop_night_lamp",  desc_key = "bm_shop_night_lamp_desc",
      cost = 25, kind = "buff", effect = "vision_radius",  value = 2.0,  max_level = 2 },
    { id = "field_ration", name_key = "bm_shop_field_ration", desc_key = "bm_shop_field_ration_desc",
      cost = 15, kind = "item", effect = "heal_full",      value = 1 },
    { id = "ember_charge", name_key = "bm_shop_ember_charge", desc_key = "bm_shop_ember_charge_desc",
      cost = 20, kind = "item", effect = "ember_strike",   value = 40 },
    { id = "field_revive", name_key = "bm_shop_field_revive", desc_key = "bm_shop_field_revive_desc",
      cost = BM.Economy.ReviveCostBase, kind = "item", effect = "revive_ally", value = 1, max_level = 1 },
}
BM.EmberStrike = {
    Radius = 12,             -- 余烬爆弹半径（格）
    MaxTargets = 8,          -- 单次最多命中的 bm_ 怪物数
}

-- ── 调试快捷键参数（仅调试权限生效） ─────────────────────────
BM.Debug = {
    GoldAdd = 100,           -- 加夜烬快捷键单次增加的夜烬
}

-- ── 怪物 AI：寻路 / 挖穿 / 垫方块 / 搭高 / 随身工具 ─────────
-- 代价是"格"口径的整数权重：平走 10 ≈ 一格路；挖一格 = DigBaseCost + 方块血/DigHpDiv；
-- 垫一格 = PlaceCost；搭高一格 = TowerCost。place / tower 各消耗一块随身泥土。
BM.AI = {
    Path = {
        WalkCost = 10,        -- 平走一格
        StepUpCost = 16,      -- 上一格台阶
        FallCost = 6,         -- 下落每格
        DigBaseCost = 12,     -- 挖一格基础代价（再叠方块血 / DigHpDiv）
        DigHpDiv = 3,         -- 方块血换算成额外代价的除数
        PlaceCost = 26,       -- 垫一格代价
        TowerCost = 34,       -- 脚下垫一格把自己抬上去（搭高）的代价
        BuilderDiscount = 0.5,-- 带 2 块以上泥土的怪：垫 / 搭高的造价打折（更愿意绕上墙）
        MaxFall = 3,          -- 单次下落最多格数（旧字段，被 MaxFallHigh 顶替）
        MaxFallHigh = 10,     -- 允许规划的最大落差（格）：从墙顶直接跳下去
        MaxCost = 900,        -- 单条路径代价上限（≈ 90 格平走）
        MaxNodes = 200,       -- 单次普通 A* 搜索展开节点上限（压单帧峰值防卡帧）
        ClimbHeuristicCost = 6,  -- 向上爬 1 格的启发估价（<= StepUpCost-WalkCost 保证 A* 启发一致性，不亏本堆柱子也不爆节点）
        DetourMaxCost = 2000, -- 脱困第 1 级绕远路允许的最大路径代价（能绕更远的大圈）
        DetourMaxNodes = 1000,-- 脱困第 1 级绕远路的搜索节点上限（仅脱困档短暂使用）
        EscapeSearchesPerFrame = 1, -- 脱困档重搜索每帧全局最多占满全部预算份额（不与普通搜索同帧叠加）
        StuckFrames = 35,     -- 连续约 1.4 秒无移动与进度推进 -> 进入绕远路脱困
        UnlockAfterFrames = 90,-- 连续约 3.6 秒仍脱困失败 -> 解除其他僵尸放置方块的锁定
        DigActiveFrames = 90, -- 距上次真正挥镐不超过该帧数视为连续挖掘中，冻结当前脱困档位不来回抖动
        PartialRetryFrames = 25,-- 半截路走完后隔多少帧接下一截（比彻底无路的退避短，连续往前拱）
        MaxPlanActions = 72,  -- 一条计划最多动作数
        PlanFrames = 150,     -- 计划闲置有效期（帧）；每次沿计划推进一步都会续期，正在正常走的好路不中途作废
        MaxDigDepth = 8,      -- 地表以下最多挖多深（格），防止往地心打洞
        SearchesPerFrame = 2, -- 同帧最多重算几条计划（给几十只怪分帧摊平）
        MaxPlaces = 12,       -- 单条计划里最多用几块方块（再受随身方块数与背包容量限制）
        RetryFrames = 40,     -- 彻底找不到路时的重搜退避帧数（脱困阶段切换会立即绕开退避）
        TargetSlackCells = 2, -- 目标格横向往复容差（格），竖向容差取 max(该值, 4)，抖动不重搜
        ProtectPlaced = true, -- 正常寻路不挖怪物垫的方块；仅困死解锁档允许拆其他僵尸的方块
    },
    Dig = {
        Interval = 0.85,      -- 每下拍击间隔（秒）：总时长按"玩家空手挖这块"反推
        SpeedMul = 1.0,       -- 挖方块整体快慢：1 = 与玩家空手同速，0.5 = 慢一倍
        DamageMul = 1.2,      -- 查不到硬度时的兜底：伤害 = 近战 × 这个倍率
        ClaimFrames = 25,     -- 单格挖掘认领时长（帧）：已被队友认领的格先让队友挖，避免一窝蜂抢同一格
    },
    Inventory = {
        DirtMin = 1,          -- 出生随身泥土下限（块）
        DirtMax = 3,          -- 出生随身泥土上限（块）
    },
    Tool = {
        Empty = 40,           -- 空手权重
        Shovel = 20,          -- 铁铲权重（挖土 / 沙）
        Pickaxe = 20,         -- 镐子权重（挖石 / 矿）
        Axe = 20,             -- 斧头权重（砍木，近战暴击）
        Tier = 1,             -- 工具等级：挖掘速度取 config/blocks.lua 的 TierSpeed[Tier]
        CritMul = 1.5,        -- 斧头僵尸的近战伤害倍率（暴击）
    },
    Fall = {
        StepDownCells = 10,   -- 允许主动走下的最大落差（格）：墙顶直接跳下去，别站在边缘不敢动
    },
    Place = {
        Enabled = true,       -- 总开关：允许僵尸垫方块搭桥 / 垫脚 / 搭高
        Block = "cobblestone",-- 身上方块列表缺失时的兜底方块（正常优先放随身携带/拾到的方块）
        Interval = 0.6,       -- 垫方块间隔（秒）
        MaxPerMob = 0,        -- 单只怪一夜最多垫几块：0 = 不限制
        MaxPerNight = 0,      -- 全队一夜最多垫几块：0 = 不限制
        CleanupOnDawn = true, -- 白天把怪物垫出来的方块清掉
    },
    Pick = {
        Enabled = true,       -- 总开关：僵尸自动拾取附近可放置的方块用来搭桥 / 搭高
        Radius = 2.6,         -- 拾取半径（格）
        MaxCarry = 12,        -- 单只僵尸最多随身携带方块数（块）
        RetryFrames = 12,     -- 每只僵尸发起一次拾取请求的间隔（帧，按怪编号错开）
    },
    Sight = {
        AttackDy = 2.2,       -- 允许出刀的最大竖直差（格）；超过就先去挖/垫
    },
}

-- ── 世界群系（详情 world 组） ───────────────────────────────
-- random = 按种子从三套里随机拼接；classic = 平原+森林；chaos = 沙漠/雪原/山地混合
BM.Worlds = {
    random = { label_key = "detail_opt_world_random" },
    classic = { label_key = "detail_opt_world_classic" },
    chaos = { label_key = "detail_opt_world_chaos" },
}

-- ── 规则常量 ─────────────────────────────────────────────────
BM.Rules = {
    MaxRevivesPerDawn = 1,     -- 每次日出每名玩家最多复活 1 次
    BaseCoreHP = 100,          -- 基地核心（若接入）基础值
    WallProtectionSeconds = 999999, -- 预留：保护期内禁止僵尸破坏方块
    TeamKillGoldShare = 1.0,   -- 击杀奖励全队共享倍率
}

-- ── 世界尺寸（生成器与 HUD 共用） ────────────────────────────
BM.Grid = {
    Width = 160,
    Height = 96,
    SurfaceBase = 0.62,  -- 地表基准高度占地图高比例（自上而下）
    HillAmp = 6,
}

-- ── 阶段显示名/文案 key ──────────────────────────────────────
BM.PhaseText = {
    dawn = "bm_phase_dawn",
    prep = "bm_phase_prep",
    dusk = "bm_phase_dusk",
    night = "bm_phase_night",
    bloodmoon = "bm_phase_bloodmoon",
    victory = "bm_phase_victory",
    defeat = "bm_phase_defeat",
}

Mode.config.Bloodmoon = Mode.config.Bloodmoon or {}
Mode.config.Bloodmoon.config = BM
Mode.config.Bloodmoon.Config = BM
return BM