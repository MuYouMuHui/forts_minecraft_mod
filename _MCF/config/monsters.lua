-- config/monsters.lua —— 怪物数值表（僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵）
-- ★ 为什么单独一份 config 而不是塞进 scripts/mobs/monsters.lua：
--   ① MCFMob.Register 只保留它认识的字段（hp / speed / attackDamage …），
--      自定义字段（ranged / fuse / climb / loot）传进去会被丢掉，
--      所以怪物私有的调参统一放这张表，行为函数按 rec.def 现查；
--   ② 数值调整不该逼着脚本文件重载，config 装载一次、运行期每次现读，
--      改完重载模组即可生效（与 config/explosion.lua 同一个口径）。
-- ★ 尺寸口径：MC 模型里 1 像素 = 1/16 格，文件里 height 直接写格数。
--   人形三只（僵尸 / 骷髅 / 猪灵）的骨架与玩家逐项相同（腿 0.675 / 躯干 0.775 /
--   臂 0.675 / 头 0.45），所以玩家能穿的护甲遮罩它们穿上去严丝合缝。
--
-- ★★ 血量口径（2026-12-13 按"实际每刀伤害"重算）★★
--   关键前提：物品表里的 damage **不是**玩家打出去的数字。近战链是
--   V.Attack → HeldDamageRaw，会先乘 swordDamageScale（scripts/player/vitals/01_settings.lua，0.55）
--   再取整，所以"物品伤害"和"实际每刀"差一倍。满蓄力平砍（charge = 1）的实际值：
--     空手 1 · 锄头 1（不吃缩放）
--     木剑 / 金剑 4×0.55 → 2      石 / 铜 / 铁剑 5~6×0.55 → 3
--     钻石 / 合金剑 7~8×0.55 → 4  三叉戟 8×0.55 → 4（weapon = "sword"，同吃缩放）
--     斧 4~5（axeDamageByTier 不走缩放，比同级剑高一档）
--     长矛 1 / 2 / 2 / 3 / 1 / 4 / 5（SpearJab 固定吃满伤，攻速 0.87~1.54 次/秒）
--     弓满蓄力 5（暴击 6）· 弩 6（暴击 8）· 重锤 6
--     投掷三叉戟 8（射弹 rec.damage 直接取 Trident.damage，**不吃** swordDamageScale）
--   划一条模糊的"设计带"：基础怪 木剑 4~5 刀 / 铁剑 3~4 刀 / 钻石 2~3 刀 / 满弓 2 箭。
--   于是血量按下表配（而不是按 8 / 9 这种看着顺眼的数）：
--
--   | 目标      | hp | 空手 | 木剑2 | 铁剑3 | 钻剑4 | 斧5 | 满弓5 | 弩6 | 投三叉戟8 |
--   | 僵尸      | 10 | 10   | 5     | 4     | 3     | 2   | 2     | 2   | 2         |
--   | 骷髅      | 10 | 10   | 5     | 4     | 3     | 2   | 2     | 2   | 2         |
--   | 苦力怕    |  8 | 8    | 4     | 3     | 2     | 2   | 2     | 2   | 1         |
--   | 蜘蛛      |  8 | 8    | 4     | 3     | 2     | 2   | 2     | 2   | 1         |
--   | 猪灵      | 14 | 14   | 7     | 5     | 4     | 3   | 3     | 3   | 2         |
--   | 蜘蛛 Boss | 30 | 30   | 15    | 10    | 8     | 6   | 6     | 5   | 4         |
--
--   · 僵尸 / 骷髅 取 10 的理由：**投掷三叉戟（8）和弩暴击（8）不能一击秒掉它们**——
--     否则刚做完的三叉戟投掷等于"一次性处决"，远程也压过所有近战。10 血正好逼第二下。
--   · 苦力怕 / 蜘蛛 故意留在 8（一击能秒）：苦力怕本来就该抢在引信（1.2 秒）前打死，
--     蜘蛛是"跑得快 + 会爬"的代价。想让它们也吃两刀，把 hp 改成 10 即可，别的都不用动。
--   · 猪灵 14 是"精英"档（它不穿甲，`MCFMonsterArmored` 里没有它）：以前 9 只比僵尸多 1 点，
--     铁剑 3 刀就没了，完全没有下界怪的分量。
--   · 蜘蛛 Boss 30：以前 hp = 6，跟普通蜘蛛一模一样，是占位值。现在铁剑 10 刀 / 满弓 6 箭 /
--     投掷三叉戟 4 支，才算一场"Boss 战"。
--   ⚠ 改任何一件武器的 damage、swordDamageScale、弓弩伤害，都要回来重算这张表。
--     harness/check_mob_hp_budget.py 会把"刀数越出设计带"直接判失败（它读的是真实
--     物品表 + 真实的 01_settings 数值，不是写死的常量）。
MCFMonsterConfig = {
    -- 僵尸：只会走过来挠人（复用 mobs 的 hostile 行为，零新增代码）。
    -- 数值口径（2026-12-08 用户反馈"攻击 TTK 太短 / 怪血太厚"）：
    --   伤害 3→2、间隔 25→32 帧（1 秒 → 1.28 秒），玩家 20 点血从"挨 7 下约 7 秒"
    --   拉长到"挨 10 下约 12.8 秒"，单只僵尸不再能瞬秒人；
    --   血量 10（原 8）：木剑 5 刀 / 铁剑 4 刀 / 钻石 3 刀 / 满弓 2 箭 / 投掷三叉戟 2 支。
    --   取 10 而不是 8 的原因见文件头：8 点刚好等于投掷三叉戟与弩暴击的单击伤害，
    --   8 血会让"一叉处决"成立；10 血保证任何单体一击都杀不死一只僵尸。
    zombie = {
        name = "Zombie",
        height = 1.9,          -- 碰撞体高度（格）：腿 0.675 + 躯干 0.775 + 头 0.45
        hp = 10,
        speed = 0.55,          -- 巡逻 / 追击速度（格/秒），比玩家慢一拍
        damage = 2,
        aggroRange = 16,       -- 索敌半径（格）
        -- 出手距离（格，中心到中心）：前举的手 0.675 + 玩家半宽 0.125 ≈ 0.8。
        -- 旧值 0.9 会隔着半个身位就开挠（用户反馈"攻击范围太大"），现在压到 0.65：
        -- 手正好按在玩家身上，再近就被碰撞体挡住，视觉和判定一致。
        attackRange = 0.65,
        attackCooldown = 32,   -- 两次出手间隔（物理帧，32 帧 ≈ 1.28 秒）
        armorChance = 30,      -- 生成时穿护甲的概率（百分比，0 = 永远裸奔）
        loot = { { item = "rotten_flesh", min = 0, max = 2 } },
    },
    -- 骷髅：站定拉弓，玩家贴脸就后退（monster_archer 行为）。
    -- attackDamage 不写 = 0：骷髅的近战是"不存在"的，
    -- 一旦给了正值，hostile 行为会贴着人开始砍（与弓箭手定位冲突）。
    skeleton = {
        name = "Skeleton",
        height = 1.9,
        -- 10（原 8）：和僵尸同档。骷髅的威胁是"隔着 9 格射箭"，血量给到 10 才能让
        -- "顶着箭雨摸上去"这一段有意义：木剑 5 刀 / 铁剑 4 刀 / 满弓 2 箭。
        -- （25% 概率穿甲，铁甲套减伤 57% → 铁剑 3 点变 2 点，实际要 5 刀，仍可接受）
        hp = 10,
        speed = 0.42,
        damage = 3,            -- 箭矢伤害（写进射弹记录，见 monsters.FireArrow；实际结算约 2）
        aggroRange = 20,
        keepDist = 3.6,        -- 太近就后退的距离（格）
-- 视野 / 追击（2026-12-08 用户需求）：每 repathFrames 帧用 BFS 算一次"走到玩家要几格"，
--   路径 ≤ sightPath 就算"视野内"—— 停止移动、拉弓射箭；
--   路径在 sightPath ~ chasePath 之间则沿最短路径靠近；走不通或更远就待机（不隔墙空射）。
        sightPath = 9,         -- 视野半径（格，按寻路步数算）
        chasePath = 13,        -- 追击上限（格）：超过它就不再追
        repathFrames = 10,     -- 多久重算一次路径（物理帧）
        attackCooldown = 48,   -- 两箭间隔（物理帧）≈ 1.9 秒
        arrowSpeed = 22,       -- 出手速度（格/秒）
        drawFrames = 12,       -- 拉弓耗时（物理帧）= 0.48 秒，拉满才松弦
        -- 出手点（格，从脚底算）：胸口 1.25 格、身前 0.55 格
        muzzleUp = 1.25,
        muzzleForward = 0.55,
        -- 瞄准高度（格）：瞄玩家胸口 1.0。旧值 0.6 是膝盖 —— 从 1.25 格一路往下压，
        -- 箭到 2~3 格处就贴着地面飞，洞里一级台阶就把它拦下来（"箭悬在半空"的根因）。
        aimUp = 1.0,
        armorChance = 25,
        -- 手持弓：effects/tool_mcf_bow.lua（由 build_weapon_sprites.py 转正的竖直弓）。
        -- 握点在弓身中段，所以 holdLen = 0：贴图中心正好压在手上。
        hold = "mcf_bow",
        holdLen = 0,
        holdFollowArm = false,  -- 弓身保持竖直，不跟手臂一起转
        -- 拉弓分级贴图（对应 effects/tool_<名>.lua / _flip.lua）：
        -- 拉弓进度 0~0.34 / 0.34~0.67 / 0.67~1 各用一张，收弓时回 tool_mcf_bow。
        holdStages = { "mcf_bow_pulling_0", "mcf_bow_pulling_1", "mcf_bow_pulling_2" },
        loot = {
            { item = "bone", min = 0, max = 2 },
            { item = "arrow", min = 0, max = 2 },
        },
    },
    -- 苦力怕：靠近到 fuseRange 就点火，站住闪白，fuseFrames 帧后自爆。
    -- 自己炸死的不掉东西（原版口径），被玩家砍死照常掉火药。
    creeper = {
        name = "Creeper",
        height = 1.625,        -- 躯干 0.75 + 头 0.5 + 短腿 0.375
        -- 8（原 7）：4 / 3 / 2 刀的整档，且"满弓 5 点打掉 62%、剩 3 点"看得清楚。
        -- 故意留在 8 这一档（= 投掷三叉戟一击能秒）—— 苦力怕本来就该抢在引信（1.2 秒）前打死。
        hp = 8,
        speed = 0.7,
        aggroRange = 6,        -- 索敌半径（格）：用户口径"还是太大，减半"，只对凑得很近的玩家有反应
        fuseRange = 2.2,       -- 进入这个距离（格，只算水平差）就点火
        fuseReachUp = 2.2,     -- 高度带（格）：竖直差在此之内才算"够得着"，可以点火
        fuseFrames = 30,       -- 引信时长（物理帧）= 1.2 秒
-- 引爆途中玩家跑远就熄灭引信（用户需求）：水平距离超过 defuseRange 格、或玩家死亡 / 换维度
-- （env.nearest() 返回空）就终止引爆，恢复追击；玩家再贴上来会重新点火。
-- 取 6 = 索敌半径：超出索敌就说明"跑掉了"，不会出现刚熄灭又立刻点着的抖动。
        defuseRange = 6,
-- 引爆时的闪白节奏（用户需求："跟 TNT 一样，一会变白一个恢复，间隔 0.5 秒"）：
-- 每隔 fuseFlashSeconds 秒白一下（0.08 秒就恢复），不是常亮。
        fuseFlashSeconds = 0.5,
        fuseFlashSecondsHold = 0.08,
        centerLift = 0.5,      -- 爆心抬高（格）：从脚底挪到身体中段，贴身才炸得准
        loot = { { item = "gunpowder", min = 0, max = 2 } },
    },
    -- 蜘蛛：贴墙会往上爬（引擎侧 StepPhysicsIn 读 climb），近战咬人。
    spider = {
        name = "Spider",
        height = 1.2,
        -- 8（原 6）：6 血在铁剑（3）手里只要 2 刀，比僵尸还好打，和"跑得快、会爬墙"的定位不符。
        -- 8 = 木剑 4 / 铁剑 3 / 钻石 2，和苦力怕同一档；仍留在一击可秒（投掷三叉戟 / 弩暴击）的档位。
        hp = 8,
        speed = 0.8,           -- 蜘蛛比玩家快，逃跑要付出代价
        damage = 2,
        aggroRange = 16,
        attackRange = 1.1,
        attackCooldown = 26,
        climb = true,          -- 允许爬方块（mobs.StepPhysicsIn 的爬墙分支）
        climbSpeed = 1.5,      -- 爬墙速度（格/秒）：比走路慢，看得出在"爬"
        loot = {
            { item = "string", min = 0, max = 2 },
            { item = "spider_eye", min = 0, max = 1 },
        },
    },
    -- 蜘蛛 Boss：旧版折线腿形态（贴图 / 特效 / 动画独立）。默认不参与自然刷新，
    -- 只在手动生成时出现。
    -- ★ 血量 6 → 30：以前与普通蜘蛛同值（占位），"Boss"既不比小怪耐打、也没有战斗长度。
    --   30 血 = 铁剑 10 刀 / 钻石 8 刀 / 战斧 6 刀 / 满弓 6 箭 / 投掷三叉戟 4 支；
    --   它不穿甲（MCFMonsterArmored 里没有），所以这一串刀数就是实打实的刀数。
    --   伤害 / 攻速与普通蜘蛛一致 —— Boss 靠血量和体型，不靠"一刀秒人"。
    spider_boss = {
        name = "Spider Boss",
        height = 1.2,
        hp = 30,
        speed = 0.8,
        damage = 2,
        aggroRange = 16,
        attackRange = 1.1,
        attackCooldown = 26,
        climb = true,
        climbSpeed = 1.5,
        loot = {
            { item = "string", min = 0, max = 2 },
            { item = "spider_eye", min = 0, max = 1 },
        },
    },
    -- 猪灵：按生成时抽到的武器主动索敌（金剑近战 / 金矛中距刺击 / 弩远程射击）。
    -- 手持外观统一走玩家同款 SetHold 附件，皮肤内不再挂静态 hold 部件。
    piglin = {
        name = "Piglin",
        height = 1.9,
        hp = 14,
        speed = 0.6,           -- 基础移动速度兜底（格/秒），实际追击读各武器 speed
        damage = 3,            -- 实体注册默认近战伤害兜底；单次出手伤害写 rec.strikeDamage
        aggroRange = 16,       -- 主动索敌水平半径（格）
        attackRange = 1.2,     -- 默认近战出手距离兜底（格）
        attackCooldown = 28,   -- 默认近战冷却兜底（物理帧）
        armorChance = 0,       -- 猪灵不穿护甲遮罩
        idleLookRange = 16,    -- 待机时转头看向玩家的最大距离（格）
        loseSightFrames = 100, -- 失去视线后保留追击记忆的时间（物理帧，100 = 4 秒）
        chasePathMax = 24,     -- BFS 追击寻路最大步数（格）
        repathFrames = 8,      -- 追击路径重算间隔（物理帧）
        weapons = {
            sword = {
                item = "golden_sword",
                weight = 50,            -- 刷新武器权重（权重和不必等于 100）
                damage = 3,             -- 劈砍伤害
                attackRange = 1.2,      -- 出手距离（格，中心到中心）
                attackCooldown = 28,    -- 出手冷却（物理帧）
                speed = 0.85,           -- 追击移动速度（格/秒）
                durMinPct = 0.3,        -- 生成时武器剩余耐久下限占满耐久比例
                durMaxPct = 1.0,        -- 生成时武器剩余耐久上限占满耐久比例
                enchChance = 0.25,      -- 生成时携带随机附魔的概率
                enchPool = "sword",      -- 附魔词条池键（对应 MCFPiglinLootRules.enchPools）
            },
            spear = {
                item = "golden_spear",
                weight = 25,
                damage = 3,
                attackRange = 2.0,      -- 长矛出手距离比金剑远
                attackCooldown = 36,
                speed = 0.85,
                durMinPct = 0.3,
                durMaxPct = 1.0,
                enchChance = 0.15,
                enchPool = "spear",
            },
            crossbow = {
                item = "crossbow",
                weight = 25,
                damage = 4,             -- 弩箭伤害（写入 mobShot 射弹记录）
                arrowSpeed = 22,        -- 弩箭初速（格/秒，FireArrow 读 arrowSpeed）
                muzzleUp = 1.25,        -- 出手点离脚底的抬升高度（格）
                muzzleForward = 0.6,    -- 出手点向正前方偏移（格）
                aimUp = 1.0,            -- 瞄准目标的胸口高度（格）
                attackCooldown = 50,    -- 发射后到下一次装填完成的间隔（物理帧）
                loadFrames = 30,        -- 装填拉弦耗时（物理帧）
                loadedHoldFrames = 12,  -- 上膛后保持瞄准再发射的时间（物理帧）
                sightRange = 14,        -- 端弩射击最大水平距离（格）
                keepDist = 3.5,         -- 距离小于此值边退边射（格）
                speed = 0.7,            -- 端弩移动速度（格/秒）
                durMinPct = 0.3,
                durMaxPct = 1.0,
                enchChance = 0.2,
                enchPool = "crossbow",
            },
        },
        -- 交易查看姿态角度（headPitch 为低头前倾角，正值越大低得越狠；armAngle 为右臂托金锭前举角）
        tradeInspect = { armAngle = 38, headPitch = 36, armLAngle = 12, bodyLean = 3 },
        weaponGlint = true, -- 手持附魔武器光效开关（仅在附魔包本局已激活、光效已预加载时生效）
        loot = {}, -- 掉落由 MCFMobLootRules 专项结算，这里保留表兼容实体元数据
    },
    -- 僵尸猪灵：默认中立被动，被玩家攻击后扩散仇恨给附近同类并抬臂近战反击。
    zombified_piglin = {
        name = "Zombified Piglin",
        height = 1.9,
        hp = 16,
        speed = 0.55,
        damage = 3,            -- 挥剑伤害
        aggroRange = 16,
        attackRange = 1.2,     -- 近战出手距离（格）
        attackCooldown = 32,   -- 挥剑冷却（物理帧）
        armorChance = 0,
        weaponItem = "golden_sword", -- 手持与稀有掉落的武器物品名
        weaponGlint = true,          -- 手持附魔武器光效开关（仅在附魔包本局已激活时生效）
        idleLookRange = 16,    -- 待机转头看向玩家的最大距离（格）
        durMinPct = 0.3,
        durMaxPct = 1.0,
        weaponEnchChance = 0.25,
        enchPool = "sword",
        hateSightCells = 16,   -- 仇恨扩散水平半径（格，以被打个体为中心）
        hateSightDyCells = 8,  -- 仇恨扩散高度带（格）
        hateSpeed = 0.95,      -- 仇恨追击速度（格/秒）
        hatePathMax = 24,      -- 追击寻路最大步数（格）
        hateRepathFrames = 8,  -- 追击寻路重算间隔（物理帧）
        loot = {},
    },
}
-- 自然生成的抽取顺序（固定数组，各端遍历顺序一致 —— pairs 的顺序不可靠，
-- 用它抽签会让不同端刷出不同的怪）。
MCFMonsterKinds = { "zombie", "skeleton", "creeper", "spider", "spider_boss", "piglin", "zombified_piglin" }
-- 手动生成（Y 键）的抽取池：Boss 与猪灵不进入随机池
MCFMonsterManualKinds = { "zombie", "skeleton", "creeper", "spider" }
-- 自然刷新开关（按种类）：false = 不参与自然刷怪；这里只管主世界池，猪灵同时不在 Y 键池。
-- ★ 主世界自然池里 piglin 仍为 false（主世界不刷猪灵）；下界的猪灵自然生成走下面的
--   MCFNetherMonsterSpawn，按维度独立开关 / 上限 / 节奏，不受这张表影响。
MCFMonsterNaturalSpawn = {
    zombie = true,
    skeleton = true,
    creeper = true,
    spider = true,
    spider_boss = false,
    piglin = false,
    zombified_piglin = false,
}
-- 下界自然刷怪（用户需求 2026-12-29："下界没有猪灵生成"）：只在下界维度里自然生成猪灵。
-- 与主世界刷怪完全分开：独立状态 data.mcfMonsters.nether、独立存活上限（只统计下界里的怪）、
-- 独立冷却，主世界 CAP / nextFrame / seeded 都不受影响；抽签仍只在房主端做，落点 / 种类 /
-- 朝向通过共同事件 MCF_SpawnMonster 下发（载荷首字段 dim = 下界索引），各端生成同一只。
-- 下界没有昼夜（config/night.lua 的 DisabledDims 含 nether），所以不套主世界的"夜晚才刷 /
-- 白天只认岩石面"规则：只要下界生成完、有玩家在下界，就按 gapFrames 节奏在任意实心方块
-- 顶面补刷（仍要求头顶 2 格净空、不贴液体，并跳过天花板基岩盖顶面这种地图外表面）。
-- 两只间距 / 离玩家 6 格 X·Y 矩形带 / 落点表 TTL 沿用主世界同一口径（MON.MIN_GAP /
-- MON.MIN_PLAYER_GAP / MON.SCAN_TTL）。
MCFNetherMonsterSpawn = {
    enabled = true,        -- 总开关：false = 下界也不自然刷猪灵
    dimKey = "nether",     -- 维度注册表（_MCF_nether/config/dim.lua）里的 key
    fallbackDim = 1,       -- 取不到维度定义时的兜底索引（下界在本框架固定 fixed = 1）
    kinds = { "piglin", "zombified_piglin" }, -- 下界自然刷新种类池（固定数组顺序）
    weights = { piglin = 60, zombified_piglin = 40 }, -- 下界自然刷新生成权重（仅房主端抽取）
    cap = 6,               -- 下界存活怪物上限（只统计下界，与主世界 MON.CAP = 8 互不影响）
    initial = 3,           -- 首次在下界触发时的首撒数量
    perTick = 1,           -- 之后每个补刷间隔生成几只
    gapFrames = 400,       -- 补刷间隔（物理帧，与主世界 MON.GAP_FRAMES 同值）
    requirePlayer = true,  -- true = 只在下界里有在线存活玩家时才刷（没人不空刷）
}
-- 自然生成的地面（用户口径 2026-12-09）：**所有岩石和矿物**都算 ——
--   代码按 registry 的 category 判：rock / metal / ore（石头、深板岩、deepslate_top、各种 _ore 矿）。
--   所以挖到矿脉、贴着深板岩顶面，那一格也能刷怪，不用再把名字一个个列进来。
-- 这个表是"额外点名的名字"：给别的模组自定义的岩石（category 没标对时）留的口子。
-- 树叶 / 原木 / 木板 / 草方块 / 泥土 / 圆石墙 一律不刷（用户反馈"怎么刷到树上和木板上了"）。
-- 日志：每次重扫会打 "spawn scan: ..." / "spawn scan top: ..." / "spawn reject ..."（见 log.txt）。
MCFMonsterGroundBlocks = { stone = true, deepslate = true, deepslate_top = true }
-- 会穿护甲的种类：只限"人形 + 有对应遮罩"的两只，苦力怕 / 蜘蛛没有护甲层。
MCFMonsterArmored = { zombie = true, skeleton = true }
-- 护甲材质：与 effects/armor_<材质>_{body,leg,leggings,boots,helmetL,helmetR}.lua 对应。
-- 顺序固定，抽签用 seq 取模，各端一致。本模组没做皮革套遮罩，所以不列。
MCFMonsterArmorMats = { "chainmail", "iron", "gold", "copper", "diamond", "netherite" }
-- 护甲材质权重（用户需求：不能纯均匀抽，否则六分之一都是下界合金）。
-- 每项 { 材质, 权重 }，按权重大小累加抽签；总和不必是 100，代码会自己算总和。
-- 大致的实际概率：铜 26% / 锁链 24% / 铁 20% / 金 18% / 钻石 9% / 下界合金 3%
MCFMonsterArmorWeights = {
    { "copper", 26 },
    { "chainmail", 24 },
    { "iron", 20 },
    { "gold", 18 },
    { "diamond", 9 },
    { "netherite", 3 },
}
-- 露天灼烧（用户需求）：亡灵头顶上方 height 格内没有方块 = 直接暴晒，会被点上火。
-- 着火期间每秒掉 damagePerSecond 点血；躲到有遮蔽的地方后余焰还会烧 seconds 秒。
MCFSkyBurn = {
    ids = { zombie = true, skeleton = true },
    bloodmoonIds = { bm_zombie = true, bm_skeleton = true, bm_zombie_tnt = true, bm_sapper = true, bm_scout = true, bm_golem = true, bm_boss = true },
    height = 10,             -- 头顶往上数几格（格）
    seconds = 3.0,           -- 走进遮蔽后余焰持续多久（秒）
    damagePerSecond = 1,     -- 每秒伤害（整数，走怪物受击通道，不吃护甲减伤以外的加成）
    nightStartHour = 18,     -- 夜间开始小时（含）：此时起亡灵不受阳光灼烧
    nightEndHour = 6,        -- 夜间结束小时（不含）：此时起恢复白天阳光灼烧
    contactBurnSeconds = 3.0, -- 燃烧亡灵命中玩家时传递给玩家的燃烧秒数
}
-- 生物掉落物 / 经验球的生成高度（用户需求）：从脚底沿"上"方向抬 lift 格。
-- ★ 以前写的是 ry + 0.35*格，而本作 up = -1，等于把物品生成到地面方块里
--   （表现：卡在方块内、慢慢往上/下蹭）。现在按 up 符号抬，并再和地表对齐一次
--   （站在斜坡 / 台阶边死掉时，取地表之上更高的一侧）。
MCFMobLootDrop = { lift = 0.65 }
-- 生物着火叠加层（用户需求）：完全照玩家身上那一套画 —— 世界坐标控件 + 8 帧像素火焰
-- （见 scripts/player/buffbar.lua 的 DrawFire），这样和玩家身上的火一模一样。
-- width / height 单位 = 格（一格 = 生物自己的 unit）；lift 是"沿上方向再抬几格"。
MCFMobFire = {
    width = 0.90,            -- 和玩家 fireWidth 一致
    height = 2.20,           -- 和玩家 fireHeight 一致（从脚底往上盖住整只）
    lift = 0.0,              -- 和玩家 fireLift 一致
    swapFrames = 8,          -- 每 8 个显示帧换一帧火焰（玩家 fireSwapFrames）
    z = -190,                -- 和玩家 fireZ 同一层（方块 -210 更远，选框 -195）
    additive = false,        -- 和玩家一样不加叠加混合（像素火不发光晕）
}
-- 玩家出生位置生成测试怪：每名玩家在本局第一次出现时，在它脚下放一只。
-- enabled = false 即整机关闭；kind 决定放哪种（种类名同 MCFMonsterConfig 的键）。
MCFMonsterSpawnOnPlayer = {
    enabled = false,
    kind = "spider",
}
-- >>> GENERATED PARTS (tools/build_monster_parts.py) >>>
-- 由 AI_WORK/_MCF/tools/build_monster_parts.py 生成：每个部件的贴图像素高 / MC 像素高。
-- pxH 是特效文件里的 canvas，必须等于 PNG 实际高度，缩放才准。
MCFMonsterParts = {
    zombie = {
        arm = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        body = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        leg = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
    },
    skeleton = {
        arm = { pxW = 38, pxH = 228, mcW = 2.000, mcH = 12.000 },
        body = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        leg = { pxW = 38, pxH = 228, mcW = 2.000, mcH = 12.000 },
    },
    creeper = {
        body = { pxW = 133, pxH = 228, mcW = 7.000, mcH = 12.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        legB = { pxW = 76, pxH = 114, mcW = 4.000, mcH = 6.000 },
        legF = { pxW = 76, pxH = 114, mcW = 4.000, mcH = 6.000 },
    },
    spider = {
        body = { pxW = 152, pxH = 114, mcW = 8.000, mcH = 6.000 },
        head = { pxW = 209, pxH = 152, mcW = 11.000, mcH = 8.000 },
        leg1 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg2 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg3 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg4 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg5 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg6 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg7 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        leg8 = { pxW = 760, pxH = 418, mcW = 40.000, mcH = 22.000 },
        tail = { pxW = 228, pxH = 152, mcW = 12.000, mcH = 8.000 },
    },
    spider_boss = {
        body = { pxW = 190, pxH = 152, mcW = 10.000, mcH = 8.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        legB1 = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legB1_far = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legB2 = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legB2_far = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legF1 = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legF1_far = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legF2 = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
        legF2_far = { pxW = 380, pxH = 380, mcW = 20.000, mcH = 20.000 },
    },
    piglin = {
        arm = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        body = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        leg = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
    },
    zombified_piglin = {
        arm = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        body = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        leg = { pxW = 76, pxH = 228, mcW = 4.000, mcH = 12.000 },
    },
}
-- <<< GENERATED PARTS <<<
-- 生物掉落与抢夺加成配置（专项结算对象：猪灵、僵尸猪灵；其它怪仍走各自 loot 表）
-- 抢夺等级 L 的收益：概率类掉率 = 基础概率 × (1 + lootingRateMulPerLevel × L)；
-- 标了 lootingMaxBonus 的数量型掉落下限不变、上限每级 + lootingCommonMaxBonusPerLevel。
MCFMobLootRules = {
    playerCreditFrames = 125,          -- 玩家伤害归属窗口（物理帧，125 = 5 秒）：被玩家打后 5 秒内死亡算玩家击杀
    lootingMaxLevel = 5,               -- 参与加成的抢夺等级上限
    lootingRateMulPerLevel = 0.8,      -- 每级抢夺给概率掉率乘的加成（L3 = 3.4 倍：金锭 2.5%→8.5%，装备 8.5%→28.9%）
    lootingCommonMaxBonusPerLevel = 1, -- 常见掉落每级最大数量增量（L3 时 0~1 变 0~4）
    lootPoolDraws = 96,                -- 每只专项怪掉落前固定从共享随机池预抽的骰子数（全端消耗次数恒定）
    weaponEnchMaxLvCap = 2,            -- 怪物自带武器附魔的等级上限（按各词条 maxLv 再夹紧）
    halloweenEnabled = false,          -- 万圣节掉落总开关（默认关闭；不读本地时钟避免多端日期不同步）
    halloween = {
        pumpkinChance = 0.04,          -- 万圣节掉南瓜基础概率
        lanternChance = 0.04,          -- 万圣节掉南瓜灯基础概率
    },
    -- 怪物自带武器附魔词条池（权重抽签）
    enchPools = {
        sword = {
            { id = "sharpness", weight = 30, maxLv = 5 },
            { id = "smite", weight = 12, maxLv = 5 },
            { id = "fire_aspect", weight = 15, maxLv = 2 },
            { id = "knockback", weight = 12, maxLv = 2 },
            { id = "looting", weight = 10, maxLv = 3 },
            { id = "unbreaking", weight = 21, maxLv = 3 },
        },
        spear = {
            { id = "sharpness", weight = 40, maxLv = 5 },
            { id = "unbreaking", weight = 60, maxLv = 3 },
        },
        crossbow = {
            { id = "quick_charge", weight = 30, maxLv = 3 },
            { id = "piercing", weight = 25, maxLv = 4 },
            { id = "multishot", weight = 15, maxLv = 1 },
            { id = "unbreaking", weight = 30, maxLv = 3 },
        },
    },
    -- 每种怪的掉落行组，按固定顺序 common -> rare -> gear -> extra -> halloween 结算。
    -- 行字段：item（或 useHeldWeapon=true 取手持武器）/ chance（0~1 概率，可省）/ min、max（数量区间）/
    --   playerOnly（仅玩家击杀）/ lootingMaxBonus（上限吃抢夺加成）/ lootingRate=false（概率不吃抢夺倍率）/
    --   durMode="weapon"（用怪身上武器耐久）| "random"（随机耐久）/ enchMode="weapon"（保留怪身上武器附魔）。
    perMonster = {
        zombified_piglin = {
            common = {
                { item = "rotten_flesh", min = 0, max = 1, lootingMaxBonus = true },
                { item = "gold_nugget", min = 0, max = 1, lootingMaxBonus = true },
            },
            rare = {
                { item = "gold_ingot", chance = 0.025, min = 1, max = 1, playerOnly = true },
                { useHeldWeapon = true, chance = 0.085, min = 1, max = 1, playerOnly = true,
                  durMode = "weapon", enchMode = "weapon" },
            },
            extra = {
                -- 额外附加掉落：基础金锭附加小概率与金粒补充包，概率同样吃抢夺倍率
                { item = "gold_ingot", chance = 0.04, min = 1, max = 1, lootingRate = true },
                { item = "gold_nugget", min = 0, max = 1, lootingMaxBonus = true },
            },
            halloween = {
                { item = "pumpkin", min = 1, max = 1, playerOnly = true, useHalloweenChance = "pumpkinChance" },
                { item = "jack_o_lantern", min = 1, max = 1, playerOnly = true, useHalloweenChance = "lanternChance" },
            },
        },
        piglin = {
            common = {
                { item = "gold_nugget", min = 0, max = 1, lootingMaxBonus = true },
            },
            gear = {
                -- 主装备掉落：掉落当前手持的金剑 / 金矛 / 弩，保留其随机耐久与附魔
                { useHeldWeapon = true, chance = 0.085, min = 1, max = 1, playerOnly = true,
                  durMode = "weapon", enchMode = "weapon" },
            },
            extra = {
                -- 额外附加掉落：金锭小概率与额外金粒
                { item = "gold_ingot", chance = 0.05, min = 1, max = 1, playerOnly = true },
                { item = "gold_nugget", min = 0, max = 1, lootingMaxBonus = true },
            },
        },
    },
}
-- 猪灵以物易物与金物品拾取配置
MCFPiglinBarter = {
    enabled = true,
    pauseAttackWhileTrading = true, -- 交易易物期间停止攻击与追击，原地手持金锭低头查看
    pickupIntervalFrames = 5,    -- 每只猪灵每隔几物理帧扫描一次地面物品（错相按 rec.seq 分摊）
    pickupRangeCells = 1.6,      -- 水平拾取半径（格）
    pickupDyCells = 1.2,         -- 竖直拾取高度差（格）
    extraDelaySeconds = 0.5,     -- 在物品自身拾取延迟之外追加的等待（秒），避免刚丢出就被秒捡
    goldIngotItem = "gold_ingot",-- 用于以物易物的物品名
    maxIngotBank = 8,            -- 单只猪灵最多收纳的待易物金锭数
    barterDelayFrames = 150,     -- 易物返还间隔（物理帧，150 = 6 秒）：每消耗 1 个金锭返还 1 件战利品
    maxPickedStacks = 8,         -- 隐藏背包最多存几组不同的非金锭金物品（按物品+耐久+附魔分包）
    maxStackCount = 16,          -- 每组非金锭金物品最多存多少个
    -- 可拾取进隐藏背包的金质物品（gold_ingot 进易物金锭库，其余进隐藏背包并在死亡时掉出）
    goldItems = {
        gold_ingot = true,
        gold_nugget = true,
        golden_sword = true,
        golden_spear = true,
        golden_helmet = true,
        golden_chestplate = true,
        golden_leggings = true,
        golden_boots = true,
        golden_apple = true,
        golden_carrot = true,
        glistering_melon_slice = true,
    },
    -- 易物返还池（按 weight 权重抽取；min~max 数量）
    loot = {
        { item = "quartz", weight = 20, min = 2, max = 6 },
        { item = "glowstone_dust", weight = 20, min = 2, max = 6 },
        { item = "magma_cream", weight = 20, min = 1, max = 3 },
        { item = "ender_pearl", weight = 20, min = 2, max = 4 },
        { item = "string", weight = 20, min = 3, max = 9 },
        { item = "leather", weight = 20, min = 2, max = 4 },
        { item = "nether_brick", weight = 20, min = 2, max = 5 },
        { item = "crying_obsidian", weight = 20, min = 1, max = 3 },
        { item = "fire_charge", weight = 20, min = 1, max = 3 },
        { item = "water_bottle", weight = 20, min = 1, max = 1 },
        { item = "iron_boots", weight = 6, min = 1, max = 1, durMinPct = 0.4 },
        { item = "potion_fire_resistance", weight = 8, min = 1, max = 1 },
        { item = "splash_potion_fire_resistance", weight = 8, min = 1, max = 1 },
        { enchantBook = true, weight = 8, min = 1, max = 1 },
    },
    -- 附魔书返还候选词条（level 上限取 maxLv 与 bookLevelCap 的较小值）
    enchantBooks = {
        { id = "sharpness", maxLv = 5 },
        { id = "smite", maxLv = 5 },
        { id = "protection", maxLv = 4 },
        { id = "fire_aspect", maxLv = 2 },
        { id = "looting", maxLv = 3 },
        { id = "knockback", maxLv = 2 },
        { id = "efficiency", maxLv = 5 },
        { id = "unbreaking", maxLv = 3 },
        { id = "power", maxLv = 5 },
        { id = "flame", maxLv = 1 },
        { id = "infinity", maxLv = 1 },
        { id = "feather_falling", maxLv = 4 },
    },
    bookLevelCap = 2,            -- 普通易物书最高给几级
    bookMaxLevelChance = 0.25,   -- 直接给该词条满级版（ench_book_<id>）的概率
}
