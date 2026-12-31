-- config/bloodmoon.lua —— 血月筑城（Nightfall）模式配置（纯数据，无运行期副作用）
-- 所有数值集中在这里，运行时只读本表，不在业务脚本里写魔法数字。
-- 与 config/mode.lua 的关系：mode.lua 只管"投票界面上有什么、投出来什么值"，
-- 本文件管"这些值落地后每波多少怪、多少钱、多硬"。
Mode = Mode or {}
local BM = {}
-- ── 时钟与阶段时长（秒） ───────────────────────────────────────
-- 阶段与 24 小时制严格绑定：06:00-18:00 为白天备战，18:00-06:00 为黑夜。
-- 实时推进速度：白天每真实秒 15 游戏分钟（12h = 48s），夜晚每真实秒 5 游戏分钟（12h = 144s）。
-- 备战/夜晚时长由 BM.Clock 推导，不再取详情投票 prep 组（旧 120/180/300 秒不再生效）。
BM.Clock = {
    DayStartHour = 6,           -- 白天开始整点（备战开始）
    DayEndHour = 18,            -- 白天结束整点（黑夜开始）
    DayMinutesPerSecond = 15,   -- 白天时钟速度：游戏分钟 / 真实秒
    NightMinutesPerSecond = 5,  -- 夜晚时钟速度：游戏分钟 / 真实秒
}
-- 白天阵亡等待复活秒数（06:00-18:00 备战阶段）
BM.Respawn = {
    DaySeconds = 10, -- 白天死亡后等待 10 秒自动复活
}
BM.Phases = {
    Dawn = 0,        -- 已取消：06:00 直接从黑夜切入备战
    Prep = 48,       -- 推导值 = (18-6)*60/15；实际由 BM.Clock 实时计算
    Dusk = 0,        -- 已取消：18:00 直接从备战切入黑夜
    Night = 144,     -- 推导值 = (24-18+6)*60/5；实际由 BM.Clock 实时计算
    Bloodmoon = 144, -- 血月夜同样覆盖 18:00-06:00 全夜
    BloodmoonDawn = 0, -- 已取消：06:00 直接进入备战
    Victory = 25,    -- 胜利演出：守住最后一波后的收尾
}
-- 人数 × 难度系数综合倍率：同时作用于每夜出兵数量、怪物血量与怪物攻击伤害（1 人普通 = 1 倍）。
-- 难度系数按 0.5 递增：简单 0.5、普通(中等) 1.0、困难 1.5、极难 2.0、末日 2.5。
BM.PlayerScale = {
    DifficultyFactors = { easy = 0.5, normal = 1.0, hard = 1.5, extreme = 2.0, doom = 2.5 },
    MinScale = 0.5, MaxScale = 25,
}
-- 难度依次调整移速、收益和基础数值（数量/血量/伤害由上方 PlayerScale 接管）。
BM.Difficulty = {
    easy={hp=0.80,dmg=0.76,speed=0.91,reward=1.15,count=0.78,label_key="detail_opt_diff_easy"},
    normal={hp=1,dmg=1,speed=1,reward=1,count=1,label_key="detail_opt_diff_normal"},
    hard={hp=1.20,dmg=1.14,speed=1.06,reward=1.10,count=1.20,label_key="detail_opt_diff_hard"},
    extreme={hp=1.44,dmg=1.30,speed=1.12,reward=1.22,count=1.38,label_key="detail_opt_diff_extreme"},
    doom={hp=1.72,dmg=1.50,speed=1.18,reward=1.38,count=1.60,label_key="detail_opt_diff_doom"},
}
-- 按夜分批出兵，常规兵位按 SpawnWeights 权重抽取，预警后投放精锐。
BM.Director = {
    BaseCount=8, PerWaveCount=2.0, FirstNightMul=1.0,
    BatchBase=2, BatchStepWave=4, BatchMax=4, BatchInterval=7, BatchIntervalMin=4,
    SpawnEdgeMargin=12, BloodmoonCountMul=1.25, BloodmoonGolemCount=1,
    MaxAlive=18, BloodmoonRefillAlive=8, BloodmoonRefillInterval=3, BloodmoonEmptyDelay=1.5, BloodmoonOvertimeMax=20, RaidWarning=5, RaidAt=0.50, RaidSize=1, GolemNight=3,
    EngineerEvery=5, ScoutEvery=4, GolemEvery=9, SpawnScan=10,
}
-- 坡顶工坊 + 外墙外 6 格院子 + 两侧石围墙（内壁贴梯子）。
BM.StarterBase = {
    HouseWidth=9, HouseWallHeight=3,
    WallGap=6, WallBlock="stone", WallThickness=2, WallHeight=8,
    WallTorch=true, WallLadder=true, WallBothSides=true,
    EdgeMargin=3, SpawnRangeGap=12,
    NaturalStructures=true, NaturalKeepOutMargin=6,
    Roof="spruce_planks", Trim="birch_planks", Floor="oak_planks",
    Stations={"crafting_table","chest","furnace"},
}
-- 近战按玩家满血 20 校准，护具走通用材质槽。
-- 全局怪物倍率：血月筑城模式下所有怪物血量与攻击伤害按此缩放（0.5 = 减半）
BM.MobScale = { Hp = 0.35, Dmg = 0.5 }
-- 血月怪穿戴护具的减伤保留比例（0.25 = 只保留四分之一减伤）
BM.Armor = { ReductionScale = 0.25 }
BM.Zombie={hp=23,dmg=4,speed=1.68,attackInterval=1.04,attackRange=1.28,bloodmoonHpMul=1.1,bloodmoonSpeedMul=1.12,goldDrop=3,digMul=1}
BM.Sapper={hp=27,dmg=3,speed=1.40,attackInterval=1.16,attackRange=1.25,goldDrop=6,digMul=1.75,dirt=6,tool="pickaxe",armor={head="gold"}}
BM.Scout={hp=15,dmg=3,speed=2.78,attackInterval=0.88,attackRange=1.18,goldDrop=4,digMul=0.62,dirt=1,armor={feet="leather"}}
BM.Golem={hp=82,dmg=7,speed=1.22,attackInterval=1.36,attackRange=1.65,goldDrop=13,digMul=1.6,dirt=2,armor={chest="iron",head="iron"}}
BM.Boss={
    hp=550,dmg=11,speed=1.74,attackInterval=1.24,attackRange=1.95,
    goldDrop=70,digMul=2.2,dirt=5,armor={head="diamond"},
    slamRadius=2,slamDamage=19,slamCooldown=8,slamWarning=1.4,
    summonCount=3,summonCooldown=14,chargeSpeed=4.2,chargeCooldown=14,
    chargeSeconds=2,chargeRange=14,chargeWarning=1.2,chargeDamage=14,
    PhaseTwo=0.66,PhaseThree=0.33,PhaseTwoDelay=0.82,PhaseThreeDelay=0.65,
}
BM.Skeleton={
    hp=20,dmg=4,speed=1.0,attackInterval=1.92,attackRange=2.0,goldDrop=5,digMul=1,dirt=0,
    TntChance=10,MaxRange=50,DrawFrames=12,CooldownFrames=48,AngleDeg=60,MaxAngleDeg=82,
    MinSpeed=12,MaxSpeed=38,MinSpeedFloor=4,MaxFlightSeconds=6,Gravity=10,MuzzleUp=1.25,MuzzleForward=0.55,AimUp=1.0,
    FallbackAngles={48,38,30,22,14,6},FlatMinSpeed=8,FlatMaxSpeed=55,MoveRetryFrames=15,TraceFrames=100,
    ApproachJumpSpeed=13,ApproachJumpCooldown=20,AimCheckInterval=5,
}
BM.Creeper={
    hp=20,dmg=0,speed=1.2,attackInterval=1.0,attackRange=1.2,goldDrop=5,digMul=1,dirt=0,
    MinRange=5,MaxRange=45,MinFlightSeconds=1.2,MaxHorizSpeed=22,StuckExplodeSeconds=3,CenterLift=0.5,
    FuseRange=2.4,FuseReachY=2.5,FuseFrames=30,MaxFallSpeed=22,BodyClearCells=2,AimLiftCells=0.3,MaxFlightFrames=250,
}
BM.TntZombie={
    hp=23,dmg=4,speed=1.55,attackInterval=1.04,attackRange=1.28,goldDrop=4,digMul=1,dirt=2,
    TntCount=1,TntFuseSeconds=2.0,TntHoldLen=0.6,HoldZ=-0.66,TntReqInterval=10,
    TntStuckFrames=40,TntNoPathHoldFrames=25,TntEscapeRadius=4,TntEscapeMargin=0.75,
}
BM.Roster={bm_zombie="Zombie",bm_sapper="Sapper",bm_scout="Scout",bm_golem="Golem",bm_boss="Boss",
    bm_skeleton="Skeleton",bm_creeper="Creeper",bm_zombie_tnt="TntZombie"}
BM.SpawnWeights={bm_zombie=20,bm_zombie_tnt=20,bm_skeleton=25,bm_creeper=15,bm_sapper=8,bm_scout=7,bm_golem=5,
    bm_vanilla_skeleton=5,bm_vanilla_creeper=3,bm_vanilla_spider=2} -- 普通原版骷髅/苦力怕低权重混入，蜘蛛少量刷新
-- 权重抽取的固定遍历次序（不得改用 pairs）
BM.SpawnOrder={"bm_zombie","bm_zombie_tnt","bm_skeleton","bm_creeper","bm_sapper","bm_scout","bm_golem",
    "bm_vanilla_skeleton","bm_vanilla_creeper","bm_vanilla_spider"}
-- 波次内普通原版怪映射：波次抽取键 -> 原版怪物类型与夜烬掉落配置段（行为沿用普通怪自身 AI，不拆墙不垫方块）
BM.VanillaMobMap={bm_vanilla_skeleton={kind="skeleton",goldDrop=5},bm_vanilla_creeper={kind="creeper",goldDrop=5},bm_vanilla_spider={kind="spider",goldDrop=4}}
BM.Economy={StartingGold=60,WaveClearBonus=14,WaveClearBonusPerWave=3,BloodmoonClearBonus=32,MaxGold=9999,PriceStep=0.30,ReviveCostBase=36}
-- 血月降临补贴、完美守夜奖励与单夜清剿里程碑（均受夜烬猎手增益加成）
BM.Economy.BloodmoonEnterBonus=24
BM.Economy.BloodmoonEnterPerNight=4
BM.Economy.PerfectNightBonus=20
BM.Economy.PerfectNightBonusPerNight=3
BM.Economy.KillMilestones={{kills=15,bonus=12},{kills=30,bonus=22},{kills=50,bonus=36}}
-- 建材整包入袋，永久升级按等级计价，应急品各自冷却。
-- 商品配置：kind = supply 建材 / buff 强化 / gear 装备 / food 补给 / item 应急
BM.Shop={
    {id="timber",item="oak_planks",count=24,cost=8,kind="supply",icon="MCF_ICON_OAK_PLANKS"},
    {id="masonry",item="cobblestone",count=20,cost=12,kind="supply",icon="MCF_ICON_COBBLESTONE"},
    {id="rungs",item="ladder",count=10,cost=5,kind="supply",icon="MCF_ICON_LADDER"},
    {id="windows",item="glass",count=12,cost=6,kind="supply",icon="MCF_ICON_GLASS"},
    {id="lights",item="torch",count=10,cost=5,kind="supply",icon="MCF_ICON_TORCH"},
    {id="snares",item="cobweb",count=4,cost=15,kind="supply",icon="MCF_ICON_COBWEB"},
    {id="spruce",item="spruce_planks",count=24,cost=8,kind="supply",icon="MCF_ICON_SPRUCE_PLANKS"},
    {id="birch",item="birch_planks",count=24,cost=8,kind="supply",icon="MCF_ICON_BIRCH_PLANKS"},
    {id="dirt_pack",item="dirt",count=32,cost=6,kind="supply",icon="MCF_ICON_DIRT"},
    {id="sand_pack",item="sand",count=16,cost=10,kind="supply",icon="MCF_ICON_SAND"},
    {id="mossy_pack",item="mossy_cobblestone",count=16,cost=11,kind="supply",icon="MCF_ICON_MOSSY_COBBLESTONE"},
    {id="endstone_pack",item="end_stone",count=12,cost=22,kind="supply",icon="MCF_ICON_END_STONE"},
    {id="obsidian_pack",item="obsidian",count=4,cost=32,kind="supply",icon="MCF_ICON_OBSIDIAN"},
    {id="iron_block_pack",item="iron_block",count=4,cost=38,kind="supply",icon="MCF_ICON_IRON_BLOCK"},
    {id="tnt_pack",item="tnt",count=2,cost=24,kind="supply",icon="MCF_ICON_TNT"},
    {id="iron_wall",cost=32,kind="buff",effect="wall_hp",value=0.30,max_level=3,icon="MCF_ICON_SHIELD"},
    {id="sharp_blade",cost=38,kind="buff",effect="melee_dmg",value=0.18,max_level=3,icon="MCF_ICON_IRON_SWORD"},
    {id="swift_boots",cost=30,kind="buff",effect="move_speed",value=0.10,max_level=3,icon="MCF_ICON_IRON_BOOTS"},
    {id="night_lamp",cost=19,kind="buff",effect="vision_radius",value=2,max_level=2,icon="MCF_ICON_TORCH"},
    {id="plate_guard",cost=34,kind="buff",effect="armor",value=3,max_level=4,icon="MCF_ICON_IRON_CHESTPLATE"},
    {id="tough_hide",cost=36,kind="buff",effect="toughness",value=2,max_level=3,icon="MCF_ICON_DIAMOND_CHESTPLATE"},
    {id="bastion_wall",cost=42,kind="buff",effect="wall_hp",value=0.25,max_level=3,icon="MCF_ICON_IRON_BLOCK"},
    {id="berserk",cost=48,kind="buff",effect="melee_dmg",value=0.25,max_level=2,icon="MCF_ICON_DIAMOND_SWORD"},
    {id="regen_aura",cost=44,kind="buff",effect="regen_hp",value=0.4,max_level=5,icon="MCF_ICON_POTION_REGENERATION"},
    {id="iron_skin",cost=50,kind="buff",effect="damage_resist",value=0.08,max_level=5,icon="MCF_ICON_SHIELD"},
    {id="blast_ward",cost=32,kind="buff",effect="blast_resist",value=0.15,max_level=4,icon="MCF_ICON_POTION_FIRE_RESISTANCE"},
    {id="ember_hunter",cost=40,kind="buff",effect="ember_gain",value=0.12,max_level=5,icon="MCF_ICON_GOLD_INGOT"},
    {id="steady_stance",cost=28,kind="buff",effect="kb_resist",value=0.18,max_level=4,icon="MCF_ICON_SLIME_BALL"},
    {id="power_shot",cost=34,kind="buff",effect="arrow_dmg",value=0.20,max_level=4,icon="MCF_ICON_BOW"},
    {id="iron_sword_buy",item="iron_sword",count=1,cost=28,kind="gear",icon="MCF_ICON_IRON_SWORD"},
    {id="diamond_sword_buy",item="diamond_sword",count=1,cost=62,kind="gear",icon="MCF_ICON_DIAMOND_SWORD"},
    {id="bow_buy",item="bow",count=1,cost=26,kind="gear",icon="MCF_ICON_BOW"},
    {id="arrow_pack",item="arrow",count=32,cost=14,kind="gear",icon="MCF_ICON_ARROW"},
    {id="iron_pickaxe_buy",item="iron_pickaxe",count=1,cost=24,kind="gear",icon="MCF_ICON_IRON_PICKAXE"},
    {id="diamond_pickaxe_buy",item="diamond_pickaxe",count=1,cost=54,kind="gear",icon="MCF_ICON_DIAMOND_PICKAXE"},
    {id="shield_buy",item="shield",count=1,cost=22,kind="gear",icon="MCF_ICON_SHIELD"},
    {id="wooden_sword_buy",item="wooden_sword",count=1,cost=6,kind="gear"},
    {id="stone_sword_buy",item="stone_sword",count=1,cost=12,kind="gear"},
    {id="netherite_sword_buy",item="netherite_sword",count=1,cost=96,kind="gear"},
    {id="iron_axe_buy",item="iron_axe",count=1,cost=30,kind="gear"},
    {id="diamond_axe_buy",item="diamond_axe",count=1,cost=68,kind="gear"},
    {id="netherite_axe_buy",item="netherite_axe",count=1,cost=100,kind="gear"},
    {id="iron_spear_buy",item="iron_spear",count=1,cost=24,kind="gear"},
    {id="diamond_spear_buy",item="diamond_spear",count=1,cost=56,kind="gear"},
    {id="netherite_spear_buy",item="netherite_spear",count=1,cost=88,kind="gear"},
    {id="crossbow_buy",item="crossbow",count=1,cost=32,kind="gear"},
    {id="ender_pearl_buy",item="ender_pearl",count=2,cost=26,kind="gear"},
    {id="wind_charge_pack",item="wind_charge",count=2,cost=24,kind="gear"},
    {id="enchanted_gapple_buy",item="enchanted_golden_apple",count=1,cost=36,kind="gear"},
    {id="armor_copper_set",kind="armor",gear_pack={"copper_helmet","copper_chestplate","copper_leggings","copper_boots"},item="copper_chestplate",cost=42},
    {id="armor_chainmail_set",kind="armor",gear_pack={"chainmail_helmet","chainmail_chestplate","chainmail_leggings","chainmail_boots"},item="chainmail_chestplate",cost=62},
    {id="iron_armor_set",kind="armor",gear_pack={"iron_helmet","iron_chestplate","iron_leggings","iron_boots"},item="iron_chestplate",icon="MCF_ICON_IRON_CHESTPLATE",cost=88},
    {id="armor_gold_set",kind="armor",gear_pack={"golden_helmet","golden_chestplate","golden_leggings","golden_boots"},item="golden_chestplate",cost=52},
    {id="diamond_armor_set",kind="armor",gear_pack={"diamond_helmet","diamond_chestplate","diamond_leggings","diamond_boots"},item="diamond_chestplate",icon="MCF_ICON_DIAMOND_CHESTPLATE",cost=190},
    {id="armor_netherite_set",kind="armor",gear_pack={"netherite_helmet","netherite_chestplate","netherite_leggings","netherite_boots"},item="netherite_chestplate",cost=260},
    {id="copper_chest_buy",kind="armor",gear_pack={"copper_chestplate"},item="copper_chestplate",cost=15},
    {id="iron_helmet_buy",kind="armor",gear_pack={"iron_helmet"},item="iron_helmet",icon="MCF_ICON_IRON_HELMET",cost=24},
    {id="iron_chest_buy",kind="armor",gear_pack={"iron_chestplate"},item="iron_chestplate",icon="MCF_ICON_IRON_CHESTPLATE",cost=32},
    {id="iron_legs_buy",kind="armor",gear_pack={"iron_leggings"},item="iron_leggings",cost=26},
    {id="iron_boots_buy",kind="armor",gear_pack={"iron_boots"},item="iron_boots",cost=18},
    {id="diamond_helmet_buy",kind="armor",gear_pack={"diamond_helmet"},item="diamond_helmet",cost=44},
    {id="diamond_chest_buy",kind="armor",gear_pack={"diamond_chestplate"},item="diamond_chestplate",icon="MCF_ICON_DIAMOND_CHESTPLATE",cost=70},
    {id="diamond_legs_buy",kind="armor",gear_pack={"diamond_leggings"},item="diamond_leggings",cost=58},
    {id="diamond_boots_buy",kind="armor",gear_pack={"diamond_boots"},item="diamond_boots",cost=40},
    {id="netherite_helmet_buy",kind="armor",gear_pack={"netherite_helmet"},item="netherite_helmet",cost=54},
    {id="netherite_chest_buy",kind="armor",gear_pack={"netherite_chestplate"},item="netherite_chestplate",cost=86},
    {id="netherite_legs_buy",kind="armor",gear_pack={"netherite_leggings"},item="netherite_leggings",cost=72},
    {id="netherite_boots_buy",kind="armor",gear_pack={"netherite_boots"},item="netherite_boots",cost=48},
    {id="bread_pack",item="bread",count=8,cost=14,kind="food",icon="MCF_ICON_BREAD"},
    {id="beef_pack",item="cooked_beef",count=6,cost=18,kind="food",icon="MCF_ICON_COOKED_BEEF"},
    {id="golden_apple_pack",item="golden_apple",count=3,cost=36,kind="food",icon="MCF_ICON_GOLDEN_APPLE"},
    {id="heal_potion_pack",item="potion_instant_health",count=2,cost=24,kind="food",icon="MCF_ICON_POTION_INSTANT_HEALTH"},
    {id="swift_potion_pack",item="potion_swiftness",count=2,cost=20,kind="food",icon="MCF_ICON_POTION_SWIFTNESS"},
    {id="strength_potion_pack",item="potion_strength",count=1,cost=24,kind="food",icon="MCF_ICON_POTION_STRENGTH"},
    {id="field_ration",cost=16,kind="item",effect="heal_full",cooldown=10,icon="MCF_ICON_BREAD"},
    {id="ember_charge",cost=26,kind="item",effect="ember_strike",value=36,cooldown=16,icon="MCF_ICON_FIRE_CHARGE"},
    {id="field_revive",cost=BM.Economy.ReviveCostBase,kind="item",effect="revive_ally",max_level=1,icon="MCF_ICON_TOTEM_OF_UNDYING"},
    {id="team_mend",cost=68,kind="item",effect="team_heal",cooldown=40,icon="MCF_ICON_POTION_INSTANT_HEALTH"},
    {id="frost_nova",cost=52,kind="item",effect="frost_slow",value=6,seconds=5,cooldown=25,icon="MCF_ICON_GLASS"},
    {id="mega_blast",cost=64,kind="item",effect="mega_strike",value=90,cooldown=32,icon="MCF_ICON_FIRE_CHARGE"},
    {id="trap_spike",cost=44,kind="defense",effect="trap_spike",max_level=5,icon="MCF_ICON_TRIDENT"},
    {id="trap_blast",cost=76,kind="defense",effect="trap_blast",max_level=5,icon="MCF_ICON_FIRE_CHARGE"},
    {id="trap_launch",cost=84,kind="defense",effect="trap_launch",max_level=5,icon="MCF_ICON_WIND_CHARGE"},
    {id="trap_frost",cost=60,kind="defense",effect="trap_frost",max_level=5,icon="MCF_ICON_POTION_SLOWNESS"},
}
-- 统一翻译键。
for i=1,#BM.Shop do
    local entry=BM.Shop[i] -- 当前商品
    entry.name_key="bm_shop_"..entry.id
    entry.desc_key=entry.name_key.."_desc"
end
BM.MegaStrike={Radius=18,MaxTargets=20}
BM.FrostNova={Radius=14}
BM.EmberStrike={Radius=10,MaxTargets=6}
-- 自动防御陷阱参数：全部按基地独立冷却，升级提升效果并缩短冷却
BM.Defense={
    VerticalAboveCells=8, VerticalBelowCells=4, -- 相对基地地表的垂直覆盖范围（格）
    Spike={DamageBase=4,DamageStep=1.5,KbSpeedCells=4,KbUpCells=3,RadiusBase=2.2,RadiusStep=0.15,CooldownBase=10,CooldownStep=0.75,MinCooldown=6.5},
    Blast={DamageBase=8,DamageStep=2,RadiusBase=2.8,RadiusStep=0.2,CooldownBase=22,CooldownStep=1.5,MinCooldown=14},
    Launch={DamageBase=2,DamageStep=1,UpSpeedBase=16,UpSpeedStep=1.5,PushSpeedBase=2.5,PushSpeedStep=0.2,StunSecondsBase=0.8,StunSecondsStep=0.08,RadiusBase=2.8,RadiusStep=0.2,CooldownBase=24,CooldownStep=1.5,MinCooldown=16},
    Frost={SlowMulBase=0.68,SlowMulStep=0.04,MinSlowMul=0.48,SecondsBase=3,SecondsStep=0.5,RadiusBase=3.2,RadiusStep=0.2,CooldownBase=22,CooldownStep=1.2,MinCooldown=15},
}
-- 村民商店样式：6×6 自绘网格，31/36 绿色羊毛翻页槽，悬停提示框，背包联动摆位。
BM.ShopUI={
    PageCategories={"supply","buff","defense","gear","armor","food","item"}, -- 兼容兜底：未配置 Pages 时按类别分页
    Pages={ -- 3 页压缩布局：建材城防 / 武器强化 / 护甲补给，ids 定顺序，kinds 自动收纳新增同类商品
        {key="build",label_key="bm_tab_build",kinds={"supply","defense"},ids={
            "dirt_pack","sand_pack","timber","spruce","birch","masonry","mossy_pack","windows","lights","rungs","snares",
            "endstone_pack","iron_block_pack","obsidian_pack",
            "iron_wall","bastion_wall","trap_spike","trap_blast","trap_launch","trap_frost","tnt_pack"}},
        {key="combat",label_key="bm_tab_combat",kinds={"gear","buff"},ids={
            "wooden_sword_buy","stone_sword_buy","iron_sword_buy","diamond_sword_buy","netherite_sword_buy",
            "iron_axe_buy","diamond_axe_buy","netherite_axe_buy",
            "iron_spear_buy","diamond_spear_buy","netherite_spear_buy",
            "bow_buy","crossbow_buy","arrow_pack","shield_buy","iron_pickaxe_buy","diamond_pickaxe_buy",
            "sharp_blade","berserk","power_shot","swift_boots","plate_guard","tough_hide","iron_skin","blast_ward",
            "regen_aura","steady_stance","night_lamp","ember_hunter"}},
        {key="survival",label_key="bm_tab_survival",kinds={"armor","food","item"},ids={
            "armor_copper_set","armor_chainmail_set","armor_gold_set","iron_armor_set","diamond_armor_set","armor_netherite_set",
            "copper_chest_buy",
            "iron_helmet_buy","iron_chest_buy","iron_legs_buy","iron_boots_buy",
            "diamond_helmet_buy","diamond_chest_buy","diamond_legs_buy","diamond_boots_buy",
            "netherite_helmet_buy","netherite_chest_buy","netherite_legs_buy","netherite_boots_buy",
            "bread_pack","beef_pack","golden_apple_pack","enchanted_gapple_buy",
            "heal_potion_pack","swift_potion_pack","strength_potion_pack",
            "field_ration","field_revive","team_mend","ember_charge","frost_nova","mega_blast"}},
    },
    Cols=6, Rows=6, ItemSlots=34, PrevPos=31, NextPos=36, SlotCount=36,
    x=18, y=75, cell=48, icon=44,
    padX=14, padY=14, titleH=58, footerH=32,
    followInventory=true, inventoryGap=16, screenMargin=12,
    scale=2, zBase=14,
    PageIcon="MCF_ICON_GREEN_WOOL", PageIconFallback="MCFP_JEI_SLOT",
    SlotSprite="MCFP_JEI_SLOT",
    BgSprite="MCFP_TIP_SOLID", BgFallback="MCFP_JEI_SLOT",
    HoverSprite="MCFP_HOVER_2", HoverFallback="MCFP_HOVER_BORDER",
    TextStyle="Normal", TitleStyle="Normal",
    BgColour={20,22,28,242}, BorderColour={86,74,92,255},
    SlotTint={176,180,192,255}, DisabledTint={96,96,104,255},
    White={255,255,255,255}, Text={232,234,240,255}, Muted={168,172,182,255},
    Count={226,226,232,255}, Red={255,96,96,255}, Green={130,220,150,255},
    Gold={255,200,113,255}, Accent={255,142,96,255},
    TipBg={8,8,10,235}, TipPadX=9, TipPadY=7, TipLineH=16,
    TipMinW=128, TipMaxW=300, TipMaxLines=16,
    StatusHoldFrames=180, RetryGapFrames=30, AliveCheckFrames=20, ScreenTtlFrames=30, DataRefreshFrames=5, InventorySyncFrames=20,
    CloseSize=20, CloseMargin=8, CloseBg={186,46,52,255}, CloseBgHover={224,68,72,255},
    CloseTextColour={255,255,255,255}, CloseTextStyle="Normal",
    PageColour={226,206,150,255}, HintLangKey="bm_shop_villager_hint",
    PrevLangKey="bm_shop_prev_page", NextLangKey="bm_shop_next_page",
}
-- ── 调试快捷键参数（仅调试权限生效） ─────────────────────────
BM.Debug = {
    GoldAdd = 100,           -- 加夜烬快捷键单次增加的夜烬
    SpeedMul = 5,            -- Ctrl+Alt+J 调试倍速：时间流速倍率
}
-- ── 怪物 AI：寻路 / 挖穿 / 垫方块 / 搭高 / 随身工具 ─────────
-- 代价是"格"口径的整数权重：平走 10 ≈ 一格路；挖一格 = DigBaseCost + 方块血/DigHpDiv；
-- 垫一格 = PlaceCost；搭高一格 = TowerCost。place / tower 各消耗一块随身泥土。
BM.Cracks = { ResetIdleSeconds = 1.0 } -- 僵尸停手 / 换目标 / 死亡超过该秒数后，墙血重置并清除裂纹
BM.AI = {
    WebSpeed=0.35, -- 蛛网内的水平速度比例
    Lava={Damage=4,Interval=20,BurnFrames=75,BurnDamage=1,BurnInterval=25}, -- 接触和余火
    Squad={BlockedWait=8,Spacing=0.72,Reach=1.65,WorkTTL=40,PlaceTimeout=42,DigTimeout=125,Retry=30,WalkTimeout=24}, -- 队列与施工
    Path = {
        LavaCost=210,WaterCost=12,WebCost=35,ClaimCost=30,JumpReach=1.90, -- 危险代价与跨沟速度下限
        WalkCost = 10,        -- 平走一格
        StepUpCost = 16,      -- 上一格台阶
        FallCost = 6,         -- 下落每格
        DigBaseCost = 12,     -- 挖一格基础代价（再叠方块血 / DigHpDiv）
        DigHpDiv = 3,         -- 方块血换算成额外代价的除数
        PlaceCost = 26,       -- 垫一格代价
        TowerCost = 34,       -- 脚下垫一格把自己抬上去（搭高）的代价
        BuilderDiscount = 0.70,-- 带 2 块以上泥土的怪：垫 / 搭高的造价打折（更愿意绕上墙）
        MaxFall = 3,          -- 单次下落最多格数（旧字段，被 MaxFallHigh 顶替）
        MaxFallHigh = 10,     -- 允许规划的最大落差（格）：从墙顶直接跳下去
        MaxCost = 900,        -- 单条路径代价上限（≈ 90 格平走）
        MaxNodes = 260,       -- 单次普通 A* 搜索展开节点上限（压单帧峰值防卡帧）
        ClimbHeuristicCost = 6,  -- 向上爬 1 格的启发估价（<= StepUpCost-WalkCost 保证 A* 启发一致性，不亏本堆柱子也不爆节点）
        DetourMaxCost = 2000, -- 脱困第 1 级绕远路允许的最大路径代价（能绕更远的大圈）
        DetourMaxNodes = 620,-- 脱困第 1 级绕远路的搜索节点上限（仅脱困档短暂使用）
        EscapeSearchesPerFrame = 1, -- 脱困档重搜索每帧全局最多占满全部预算份额（不与普通搜索同帧叠加）
        StuckFrames = 35,     -- 连续约 1.4 秒无移动与进度推进 -> 进入绕远路脱困
        UnlockAfterFrames = 90,-- 连续约 3.6 秒仍脱困失败 -> 解除其他僵尸放置方块的锁定
        DigActiveFrames = 32, -- 距上次真正挥镐不超过该帧数视为连续挖掘中，冻结当前脱困档位不来回抖动
        PartialRetryFrames = 12,-- 半截路走完后隔多少帧接下一截（比彻底无路的退避短，连续往前拱）
        MaxPlanActions = 72,  -- 一条计划最多动作数
        PlanFrames = 150,     -- 计划闲置有效期（帧）；每次沿计划推进一步都会续期，正在正常走的好路不中途作废
        MaxDigDepth = 12,      -- 地表以下最多挖多深（格），防止往地心打洞
        SearchesPerFrame = 4, -- 同帧最多重算几条计划（给同屏怪物分帧摊平）
        MaxPlaces = 12,       -- 单条计划里最多用几块方块（再受随身方块数与背包容量限制）
        RetryFrames = 15,     -- 彻底找不到路时的重搜退避帧数（脱困阶段切换会立即绕开退避）
        TargetSlackCells = 3, -- 目标格横向往复容差（格），竖向容差取 max(该值, 4)，抖动不重搜
        OpenFieldRowSlack = 1, -- 平地直达允许的目标行容差（格），容差内尾段直接朝目标推进
        ProtectPlaced = true, -- 正常寻路不挖怪物垫的方块；仅困死解锁档允许拆其他僵尸的方块
    },
    Dig = {
        Interval = 0.85,      -- 每下拍击间隔（秒）：总时长按玩家空手挖这块的秒数反推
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
        CritMul = 1.35,        -- 斧头僵尸的近战伤害倍率（暴击）
    },
    Fall = {
        StepDownCells = 10,   -- 允许主动走下的最大落差（格）：墙顶直接跳下去，别站在边缘不敢动
    },
    Place = {
        Enabled = true,       -- 总开关：允许僵尸垫方块搭桥 / 垫脚 / 搭高
        Infinite = false,     -- 无限放置开关：false = 按随身方块数量放置
        BaseDirt = 2,         -- 僵尸出生基础携带方块数（第 1 夜）
        PerNightDirt = 1,     -- 每过一夜僵尸携带方块增加数
        Block = "dirt",       -- 身上方块列表缺失时的兜底方块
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
-- 血月顶部独立状态面板（屏幕像素坐标，替代原先右上角裸文字条）
BM.HudPanel = {
    Enabled = true,
    Width = 248, Height = 58, PadX = 10, Y = 54, RightMargin = 22,
    RefreshFrames = 25, Style = "Fine",
    Backdrop = { 20, 22, 28, 238 }, Border = { 108, 66, 76, 230 },
    Line1Colour = { 242, 226, 206, 255 }, Line2Colour = { 214, 182, 116, 255 }, Line3Colour = { 186, 206, 226, 255 },
}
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
