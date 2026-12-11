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
MCFMonsterConfig = {
    -- 僵尸：只会走过来挠人（复用 mobs 的 hostile 行为，零新增代码）。
    -- 数值口径（2026-12-08 用户反馈"攻击 TTK 太短 / 怪血太厚"）：
    --   伤害 3→2、间隔 25→32 帧（1 秒 → 1.28 秒），玩家 20 点血从"挨 7 下约 7 秒"
    --   拉长到"挨 10 下约 12.8 秒"，单只僵尸不再能瞬秒人；
    --   血量 20→14 —— 玩家空手一下 1 点、铁剑 4 点，14 点 ≈ 4 剑，不再要砍二十下。
    zombie = {
        name = "Zombie",
        height = 1.9,          -- 碰撞体高度（格）：腿 0.675 + 躯干 0.775 + 头 0.45
        hp = 14,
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
        hp = 14,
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
        hp = 14,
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
        hp = 10,
        speed = 0.8,           -- 蜘蛛比玩家快，逃跑要付出代价
        damage = 2,
        aggroRange = 16,
        attackRange = 1.1,
        attackCooldown = 26,
        climb = true,          -- 允许爬方块（mobs.StepPhysicsIn 的爬墙分支）
        climbSpeed = 1.2,      -- 爬墙速度（格/秒）：比走路慢，看得出在"爬"
        loot = {
            { item = "string", min = 0, max = 2 },
            { item = "spider_eye", min = 0, max = 1 },
        },
    },
    -- 蜘蛛 Boss：旧版折线腿形态（贴图 / 特效 / 动画独立）。默认不参与自然刷新，
    -- 只在手动生成时出现；数值先与普通蜘蛛一致，方便单独对比两套骨架。
    spider_boss = {
        name = "Spider Boss",
        height = 1.2,
        hp = 10,
        speed = 0.8,
        damage = 2,
        aggroRange = 16,
        attackRange = 1.1,
        attackCooldown = 26,
        climb = true,
        climbSpeed = 1.2,
        loot = {
            { item = "string", min = 0, max = 2 },
            { item = "spider_eye", min = 0, max = 1 },
        },
    },
    -- 猪灵：拿金剑砍人，走得比僵尸快（下界怪的口径）。
    -- 伤害 5→3、间隔 22→28 帧：5 点伤害 4 下就砍死人，是"瞬秒"的主犯之一。
    piglin = {
        name = "Piglin",
        height = 1.9,
        hp = 16,
        speed = 0.6,
        damage = 3,
        aggroRange = 16,
        attackRange = 1.2,
        attackCooldown = 28,
        -- 手持金剑：effects/tool_mcf_sword.lua（剑柄在下，剑身竖直）
        -- 剑柄要落在手心 → holdLen = 贴图整个高度（1.05 = 特效文件里的 length）
        -- holdTilt = 绕手心再偏的角度：剑尖翘向斜前上方，不顺着小臂成一条直线
        hold = "mcf_sword",
        holdLen = 1.05,
        holdTilt = -45,
        loot = {
            { item = "gold_ingot", min = 0, max = 1 },
            { item = "golden_sword", min = 0, max = 1 },  -- 手上那把剑有概率掉下来
        },
    },
}
-- 自然生成的抽取顺序（固定数组，各端遍历顺序一致 —— pairs 的顺序不可靠，
-- 用它抽签会让不同端刷出不同的怪）。
MCFMonsterKinds = { "zombie", "skeleton", "creeper", "spider", "spider_boss", "piglin" }
-- 手动生成（Y 键）的抽取池：Boss 只保留注册和配置，不进入随机池
MCFMonsterManualKinds = { "zombie", "skeleton", "creeper", "spider", "piglin" }
-- 自然刷新开关（按种类）：false = 不参与自然刷怪，手动生成（Y 键）不受影响
MCFMonsterNaturalSpawn = {
    zombie = true,
    skeleton = true,
    creeper = true,
    spider = true,
    spider_boss = false,
    piglin = false,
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
    height = 10,             -- 头顶往上数几格（格）
    seconds = 3.0,           -- 走进遮蔽后余焰持续多久（秒）
    damagePerSecond = 1,     -- 每秒伤害（整数，走怪物受击通道，不吃护甲减伤以外的加成）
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
        body = { pxW = 228, pxH = 152, mcW = 12.000, mcH = 8.000 },
        head = { pxW = 152, pxH = 152, mcW = 8.000, mcH = 8.000 },
        leg1 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg2 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg3 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg4 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg5 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg6 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg7 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        leg8 = { pxW = 304, pxH = 380, mcW = 16.000, mcH = 20.000 },
        tail = { pxW = 304, pxH = 190, mcW = 16.000, mcH = 10.000 },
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
}
-- <<< GENERATED PARTS <<<