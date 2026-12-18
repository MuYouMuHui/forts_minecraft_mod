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
BM.Difficulty = {
    easy    = { hp = 0.75, dmg = 0.75, speed = 0.90, reward = 1.10, count = 0.80, label_key = "detail_opt_diff_easy" },
    normal  = { hp = 1.00, dmg = 1.00, speed = 1.00, reward = 1.00, count = 1.00, label_key = "detail_opt_diff_normal" },
    hard    = { hp = 1.35, dmg = 1.25, speed = 1.08, reward = 1.10, count = 1.15, label_key = "detail_opt_diff_hard" },
    extreme = { hp = 1.80, dmg = 1.55, speed = 1.18, reward = 1.25, count = 1.35, label_key = "detail_opt_diff_extreme" },
    doom    = { hp = 2.60, dmg = 2.00, speed = 1.30, reward = 1.50, count = 1.60, label_key = "detail_opt_diff_doom" },
}

-- ── 波次导演：普通夜 / 血月夜 ────────────────────────────────
-- 每夜总怪数 = Base + PerWave * wave（再乘难度 count，四舍五入，至少 3）
-- 单个刷新点每批数量 = BatchBase + floor((wave-1)/BatchStepWave)，上限 BatchMax
-- 批量间隔 = BatchInterval 秒（随时间从 BatchInterval 压到 BatchIntervalMin）
BM.Director = {
    BaseCount = 4,
    PerWaveCount = 2.2,
    BatchBase = 2,
    BatchStepWave = 3,
    BatchMax = 6,
    BatchInterval = 2.4,
    BatchIntervalMin = 0.9,
    SpawnEdgeMargin = 14,      -- 刷怪口距地图左右边缘的格数
    SpawnDepth = 3,            -- 刷怪口离地表下挖深度（挖进实心层）
    SpawnSpread = 2,           -- 刷怪口水平散布半径（格）
    BloodmoonCountMul = 1.75,  -- 血月夜总怪数倍率
    BloodmoonGolemCount = 1,   -- 血月夜额外石甲僵尸数（≥ 1 时每夜至少 1 只）
    MaxAlive = 48,             -- 同屏存活上限（防止极端难度卡死）
}

-- ── 开局基础基地与刷怪范围 ───────────────────────────────────
BM.StarterBase = {
    YardOffset = 3,            -- 房屋外墙到基地围墙的间隔格数（中间留出小院）
    RoofOverhang = 1,          -- 屋顶与围墙顶的外挑格数
    OuterWallHeightBonus = 1,  -- 围墙顶高出房屋最高屋顶的格数
    SpawnRangeGap = 8,         -- 刷怪 X 范围与基地围墙外缘的安全间距（格）
}

-- ── 僵尸基础面板（普通夜晚；血月夜在 Director 里叠倍率） ──────
BM.Zombie = {
    hp = 24,
    dmg = 5,
    speed = 2.4,            -- 格/秒（Forts 一格约等于 1 方块宽）
    attackInterval = 0.8,   -- 秒
    attackRange = 1.4,      -- 格
    jumpHeight = 1.05,      -- 可跃上一格台阶
    nightHpMul = 1.0,
    bloodmoonHpMul = 1.6,
    bloodmoonSpeedMul = 1.25,
    goldDrop = 2,           -- 基础夜烬掉落
    goldPerWave = 1,        -- 每波额外夜烬
}

-- ── 石甲僵尸 / 血月 Boss（血月指挥官） ───────────────────────
BM.Golem = {
    hp = 120,
    dmg = 10,
    speed = 1.7,
    attackInterval = 1.1,
    attackRange = 1.8,
    goldDrop = 8,
    armor = 2,              -- 每次受击固定减伤
}

BM.Boss = {
    hp = 600,
    dmg = 18,
    speed = 2.0,
    attackInterval = 1.0,
    attackRange = 2.0,
    goldDrop = 60,
    slamRadius = 3,
    slamDamage = 14,
    slamCooldown = 8,
    summonCount = 3,
    summonCooldown = 12,
    chargeSpeed = 5.0,
    chargeDamage = 22,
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
    ShopRadius = 6,          -- 距补给站多少格内可购买
    ReviveCostBase = 30,     -- 队友复活（待实现，先保留字段）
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