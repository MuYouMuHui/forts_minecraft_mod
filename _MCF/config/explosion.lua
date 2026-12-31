-- config/explosion.lua —— 爆炸系统参数
-- ★ 本文件只在装载期执行一次（script/01_bootstrap.lua 的 SID.Load），
-- 改完必须「重载模组 / 重进对局」才生效。运行期读取全部带兜底，
-- 所以热改这里再重载也能回到安全默认值。
-- ★ 破坏判定（原版《我的世界》口径的简化版）：
-- 爆炸半径内、**爆炸抗性 < power × BreakThresholdPerPower** 的实心方块被炸掉，
-- 其余（基岩 / 黑曜石 / 水 / 岩浆 …）原地不动。
-- 方块抗性数值见 scripts/blocks/registry.lua（原版数值，resistance 字段）。
-- ★★ 破坏的跨端同步模型（2026-11 起，见 scripts/explosion.lua 文件头）：
-- 权威端（爆炸主人的客户端）本机当场结算一次，同时只发**一条**共同事件
-- MCF_ExplosionDestruct（载荷 = 爆心格子）；全端在同一帧、用同一个爆心格子、
-- 对同一份权威方块表跑同一段扫描，删除结果与 data.mcfBlockEdits 完全一致。
-- 旧实现是权威端逐格广播 MCF_BlockSet —— 每条都没有 ACK / 重试 / 对账，
-- 丢一条就在那台客户端永久留一块幽灵方块，已整体移除。
-- 掉落物 / 箱子取件仍然只在权威端（单一来源）。
-- ★ TNT 三种引爆方式按模式开关（见 Ignite 表）：
-- place = 放置即点燃（起床战争）
-- flint = 打火石**右键**点燃（生存对抗；2026-11 从左键挖改右键）
-- throw = 手持右键扔出点燃 TNT（饥饿游戏）
-- ★ 放置的第二种表现：Ignite.PlaceFuse[模式] > 0 → 放下时**不**点燃，
-- 先当普通方块摆着，过 N 秒自动激活（生存对抗 = 6 秒，需求 3 → 6）。
-- ★ 饥饿游戏里 TNT 只能扔不能放：PlaceBlock.hunger = false。
-- ★★ 击退调试开关（全局，排障用）：true = 爆炸→命中→击退全链路日志落盘到
-- users/<SteamID>/log.txt（搜 "[MCF:KB]"）。排查完改回 false，日志会很吵。
-- 同一开关也输出爆炸破坏的对账行：DESTRUCT SEND（权威端发了一条）/
-- DESTRUCT LOCAL（权威端本机结算了几格）/ DESTRUCT APPLY（共同事件在各端
-- 应用了几格）/ DESTRUCT skip duplicate（重发被去重）。
MCF_KB_DEBUG = false
MCF_KB_VER = "kb4"   -- 日志里的代码版本标记：EXPL 行没有 ver=kb4 = 加载的不是这份代码
-- （kb4 = 火焰弹数值调整：伤害 +2 / 范围 x1.5 / 击退 x1.3；kb3 = 爆炸破坏共同事件）
MCFExplosion = MCFExplosion or {}
MCFExplosion.config = {
    Enabled = true,            -- 总开关：false = 爆炸系统完全不参与
    RadiusPerPower = 0.6,      -- 爆炸半径（格）= power × 这个值；TNT(4) ≈ 2.4 格（用户两次反馈太大：1.6 → 1.0 → 0.6）
    MaxRadiusCells = 9,        -- 半径上限（格），防止配置写飞
    -- 起床战争特例：TNT 伤害封顶（"不会造成很高伤害"）；
    -- 泥土 / 草方块（岛面）与床不可被爆炸破坏（见 scripts/explosion.lua）
    BedwarsMaxDamage = 12,
    BreakThresholdPerPower = 3.0,  -- 抗性阈值 = power × 这个值（TNT=4 → 12：石头/圆石/木板全炸，黑曜石/水不动）
    DropChance = 0.5,
    ChainFuseMin = 0.8,        -- 连锁/爆炸引燃 TNT 的引信下限（秒）：需求 0.8-1.5
    ChainFuseMax = 1.5,        -- 连锁/爆炸引燃 TNT 的引信上限（秒）：需求 0.8-1.5
-- 火焰弹（右键丢出）
-- ★ 2026-11 数值调整（需求：冲击力度 ×1.3 / 破坏方块范围 ×1.5 / 伤害 +2）：
-- · 伤害 4 → 6（MaxDamage）；
-- · 破坏范围 1.25 → 1.875（Radius = 1.25 × 1.5）。破坏扫描按 rInt = floor(1.875)
--   = 1 遍历 3×3 九宫格、再用 r² = 3.52 过滤：旧的 1.25（r² = 1.56）只删到十字
--   5 格（上下左右），新值额外吃到 4 个对角格 —— 炸出来是完整 3×3。
--   同一个 Radius 也是伤害判定的距离（V.OnHit 的 dist <= radius），所以伤害
--   范围同步放大：与"看着炸到了却没伤害"的原始设计意图一致。
-- · 冲击力度 1.3 倍（KnockbackScale）。击退速度是**接收端**算的
--   （scripts/player/vitals/02_survival.lua 的 V.OnHit），所以火焰弹命中带一个
--   来源变体 "explosion_fire"（scripts/explosion.lua 发出）：收端先拆出弹种、
--   把来源归一成 "explosion" 走原来的护甲 / 盾牌 / 抗性 / 保护分支，
--   只把击退速度链整体再乘这个倍率。TNT 段不写这个键 = 1.0 倍，完全不受影响。
    FireCharge = {
        Power = 1,             -- 爆炸等级（抗性阈值 = 1×3：泥土/羊毛/树叶炸掉，石头不动）
        MaxDamage = 6,         -- 爆心最大伤害（原 4，+2）
        BreaksBlocks = true,   -- 是否破坏方块（false = 只伤害+击退，纯特效）
        -- ★ 爆炸半径（格）覆盖：默认公式 power × RadiusPerPower = 0.6 格，
        -- 而火焰弹特效观感 ~2.4 格宽（半径 ~1.2）—— "看着炸到了却没伤害"
        -- 。1.25 = 对齐特效半径，并给跳跃顶点（0.56 格，重力
        -- 26 / 跳速 5.4）留足命中余量，跳扔脚底火球能稳定弹飞。
        -- 距离按玩家身体盒最近点算，贴身才算得准。删掉这行 = 回到公式半径。
        -- 2026-11：1.25 → 1.875（×1.5，见上面 FireCharge 段的说明）。
        Radius = 1.875,
        -- 击退速度倍率（爆炸来源专用）：1.3 = 冲击力度增加 1.3 倍。
        -- 作用点是"整条击退速度链"：kbSpeed = (knockbackSpeed + knockbackPerDamage
        -- × 伤害) × knockbackScaleExplosion × 本倍率（见 02_survival.V.OnHit）。
        -- 抬升量（把人炸多高）不在此列，仍按 vitals 的会不会配置走。
        -- 不写 / 写成非法值 = 1.0（与改动前完全一致）。
        KnockbackScale = 1.3,
        ThrowSpeed = 9,        -- 初速（格/秒）：发射力度慢
        Gravity = 0,           -- 零重力直线飞行（原版恶魂火球），射弹 drag 也是 0
        Life = 6,              -- 飞行寿命（秒）
    },
-- 风弹（右键丢出）：原版 1.21 口径 —— 直接命中 1 点伤害、玩家发射的风爆
-- 影响 2.4 格球体、**不破坏方块**、可以弹飞投掷者自己（风弹跳）。
-- 冲击力度 = 火焰弹 1.3 × 1.5 ≈ 2.0 倍基准（KnockbackScale，作用于整条
-- 击退速度链，见 02_survival.V.OnHit 的 ExplosionKbScale）。
    WindCharge = {
        Power = 1,
        MaxDamage = 1,         -- 原版直接命中伤害 1 点（风爆本身主要靠击退）
        BreaksBlocks = false,  -- 原版风爆不破坏方块
        Radius = 2.4,          -- 原版玩家发射风爆半径（格）
        KnockbackScale = 2.0,  -- 需求：冲击力度 = 火焰弹 ×1.5（1.3 × 1.5 ≈ 2.0）
        MobPushSpeedCells = 65, -- 风弹对怪水平初速系数（格/秒）：乘径向分量与距离衰减，近怪水平位移约5~7格（普通近战约0.7格）
        MobLiftCells = 26, -- 风弹对怪竖直初速上限（格/秒）：乘径向竖直分量与距离衰减，重力40下把怪弹离地面，向下为负
        ThrowSpeed = 15,       -- 初速（格/秒）：比火焰弹出手快（原版风弹更快）
        Gravity = 0,           -- 零重力直线飞行（原版口径）
        Life = 6,
        Cooldown = 0.5,        -- 原版使用冷却 0.5 秒
    },
-- 钓鱼竿（右键抛鱼饵）：参照 Pearl 段的投掷参数口径
    Rod = {
        ThrowSpeed = 12,       -- 鱼饵初速（格/秒）：需求"甩的力度太大"，22 → 12
        Gravity = 10,          -- 重力（格/秒²）：有抛物线手感
        Drag = 0.5,
        Life = 10,             -- 鱼饵寿命（秒）：落地停留后超时自动消失
        CooldownFrames = 5,    -- 抛竿 / 收竿 / 拉拽的最小间隔（物理帧，25 帧 = 1 秒）；
                               -- 需求"从 2 帧改成 5 帧延迟"（0.2 秒，手感更跟手又不连发）
        -- 拉拽的力分配（需求：80% 向上；水平力度两轮各 +80%：0.2 → 0.36 → 0.648）：
        -- PullDistance = 拉拽总位移（格）；竖直位移 = PullUpShare × D；
        -- 水平位移 = PullHorizontalShare × D（0.648 × 2.5 = 1.62 格）。
        PullUpShare = 0.8,
        PullHorizontalShare = 0.648,
        PullDistance = 2.5,
        -- ★ 勾取射弹（点燃 TNT / 火焰弹 / 风弹 / 箭矢…）：鱼饵与目标射弹的
        -- 勾中判定半径（格）；0.6 ≈ 鱼饵 0.3 判定 + 贴身余量。
        HookProjRadius = 0.6,
        -- 勾住射弹后右键收杆：目标被拉向施法者的速度（格/秒），按力分配拆分量：
        -- 水平 = ±PullHorizontalShare × 本值，竖直 = PullUpShare × 本值（向上）。
        PullProjSpeed = 16,
        -- 鱼线颜色（r/g/b/a 都是 0~255）：需求"浅灰色"。
        LineColour = { r = 200, g = 200, b = 200, a = 210 },
    },
-- TNT（方块引爆后）
    TNT = {
        Power = 4,             -- 爆炸等级（原版 TNT = 4）
        MaxDamage = 30,        -- 爆心最大伤害（原版 TNT 贴脸可到 ~30）
        BreaksBlocks = true,   -- TNT 同样可配置是否破坏方块
        Fuse = 2.0,            -- 引信时长（秒）：点燃到爆炸
        ThrowSpeed = 12,       -- 饥饿游戏扔出初速（格/秒）
        ThrowGravity = 10,
    },
    -- 血月骷髅射出 / 血月 TNT 僵尸放置的 TNT 爆炸档
    BMTNT = {
        Power = 4,             -- 爆炸等级（抗性阈值 = 4×3 = 12）
        MaxDamage = 16,        -- 爆心最大伤害
        BreaksBlocks = true,   -- 可破坏方块
        Radius = 2.4,          -- 伤害与破坏半径（格）
        Fuse = 2.0,            -- 点燃引信（秒）
        ThrowSpeed = 12,       -- 射弹定义兜底初速（格/秒）
        ThrowGravity = 10,     -- 射弹重力（格/秒²）
        ShotLife = 5,          -- 射出后最长寿命（秒），超时兜底爆炸
    },
    -- 血月骷髅射出的 TNT 爆炸档（破坏与伤害半径缩到 1 格，与僵尸放置 TNT 分开）
    BMTNTShot = {
        Power = 4,             -- 爆炸等级（抗性阈值 = 4×3 = 12）
        MaxDamage = 16,        -- 爆心最大伤害
        BreaksBlocks = true,   -- 可破坏方块
        Radius = 1,            -- 伤害与破坏半径（格）
        ThrowSpeed = 12,
        ThrowGravity = 10,
        ShotLife = 5,          -- 最长飞行寿命（秒）
    },
    -- 血月飞行苦力怕自爆档
    BMCreeper = {
        Power = 1.8,           -- 爆炸等级：拆软墙，石头墙保留
        MaxDamage = 12,        -- 爆心最大伤害
        BreaksBlocks = true,
        Radius = 1.8,          -- 伤害与破坏半径（格）
    },
-- 苦力怕自爆（scripts/mobs/monsters.lua 的 Detonate 调用 E.Explode{kind="creeper"}）
-- ★ 数值取位的理由（2026-12-08 两轮用户反馈"伤害太高、破坏范围太大"后下调）：
--   · Power 1.8 —— 破坏阈值 = 1.8 × 3.0 = 5.4：泥土（0.5）/ 木板（3）/ 圆石（6→炸不掉）
--     —— 所以苦力怕只拆泥土、草皮、木板、羊毛这类软方块，石头墙能挡住它；
--     这是"伤害/范围再往下收"的关键：Power 直接决定哪些方块被删；
--   · Radius 1.6 格 —— 破坏扫描按 floor(1.6) = 1 圈，实际拆 3×3 格（= 6 方块宽），
--     但伤害判定收紧到 1.6 格（原来 1.9），站两步外就基本吃不到；
--   · MaxDamage 9 —— 贴脸 9 点：裸装 20 血剩 11 点，穿甲更稳，
--     不会再出现"一发带走"（旧 14 点 + 击退补刀就是"瞬秒"）；
--     边缘按 1 − 0.7 × dist/radius 衰减（同 TNT 公式，见 explosion.lua）；
--   · BreaksBlocks = true —— 苦力怕仍要能拆软墙。
    Creeper = {
        Power = 1.8,
        MaxDamage = 9,
        Radius = 1.6,
        BreaksBlocks = true,
        -- 击退倍率：整条爆炸击退速度链（(6 + 0.45×伤害) × 4.0）再乘这个值。
        -- 1.0 = 和 TNT 同一个冲击力，22 点伤害算出来是 ~64 格/秒、位移近 9 格
        -- （用户反馈"冲击力太强"）。0.3 → 约 19 格/秒、位移 ~2.7 格，与原版
        -- 苦力怕"被炸飞两三格"的手感对齐。
        KnockbackScale = 0.3,
    },
    -- 击退说明：爆炸击退走 V.SendHit 的既定管线。方向 = 爆心 → 玩家身体中心的
    -- 强度随伤害与 vitals 的 knockbackSpeed / knockbackPerDamage 配置走，
    -- 抬升量随方向的竖直分量缩放（爆心在头顶会往下砸），不单独设参。
-- 末影珍珠（右键投掷）
    Pearl = {
        ThrowSpeed = 30,       -- 初速（格/秒）：对齐原版珍珠出手速度（30 格/秒）
        Gravity = 8,           -- 略低于原版（12 格/秒²）：弹道更平更飘
        Drag = 0.5,            -- 空气阻力（1/秒，指数衰减）：0 = 无阻力
        Life = 8,
        Cooldown = 1.0,        -- 投掷冷却（秒）；0 = 无冷却
    },
-- ★ 三叉戟（投掷 / 插住 / 拾取）：scripts/throwables.lua 的 TridentCfg() 读的就是这张表。
-- 为什么要有这一段：旧版这里没有 Trident 段，TridentCfg() 永远返回空表，
-- 于是所有数值都走代码里的硬编码兜底；而 _MCF_enchant/config/enchants.lua 里
-- 的 Trident 段是**另一个脚本状态**的配置，本模组读不到（也改不动投掷手感）。
-- 这里的数值与附魔模组那份保持一致，改手感只改这一处即可。
    Trident = {
        damage = 8,                  -- 命中伤害（再按命中速度曲线缩放，见 ranged/06_damage）
        ThrowSpeed = 18,             -- 出手初速（格/秒）
        ThrowGravity = 12,           -- 飞行重力（格/秒²）
        ThrowLife = 8,               -- 飞行寿命（秒）
        ThrowCooldown = 0.6,         -- 出手冷却（秒）
        ImpalingBonus = 2.5,         -- 穿刺（impaling）每级追加伤害
        LoyaltyReturnSpeed = 26,     -- 忠诚回飞的接近速度（格/秒）
        -- 插住（landed）之后：
        LandedPickupDelayFrames = 13,-- 落地后多少物理帧才能捡（约 0.5 秒）
        LandedPickupRadius = 1.6,    -- 拾取半径（格）
        LandedLifeFrames = 1500,     -- 插住存在时间（物理帧，约 60 秒），没人捡才变掉落物
        -- 插进方块后往外退多少格：贴图以中心为锚、整根 1.5 格长，
        -- 0.4 = 戟尖扎进去约 0.35 格、外面露着戟身（0 = 半截埋进墙里）。
        LandedStickOut = 0.4,
        -- 命中生物（玩家 / 怪物 / 动物）后反弹：不穿过去、也不停在半空。
        -- BounceDamp = 回弹保留的速度比例（0.45 ≈ 反向四成半）
        -- BounceLift = 额外上抛（按命中速度的比例，0.35 ≈ 三成半的速度往上撩）
        -- BounceMax  = 最多弹几次，弹够就地插住（照旧能捡，不会凭空空掉）
        BounceDamp = 0.45,
        BounceLift = 0.35,
        BounceMax = 2,
        -- 命中**生物**时的反弹力度倍率（需求 2026-12-13：减少 75%）。
        -- 0.25 = 生物身上的反弹只有撞方块那一套的两成半：戟只是"顿一下"往回弹，
        -- 不会像撞墙那样整根飚出去。0 = 命中生物不弹（就地插住），1 = 不衰减。
        MobBounceScale = 0.25,
    },
-- ★ 冲击波推动附近射弹（需求：爆炸对箭矢 / 火焰弹 / 其他点燃 TNT 造成冲击）：
-- Radius = 冲击半径（格）；Speed = 爆心初速（格/秒），按 1 − 0.7×dist/radius 衰减
-- （与伤害衰减同形）。被冲到的静止射弹（落地的 TNT / 鱼饵）会苏醒继续飞。
-- 全端确定性：直接写共享射弹速度，同帧同算不走事件。Speed = 0 关闭。
    ProjectileImpulse = {
        Radius = 3.5,
        Speed = 14,
    },
-- ★ TNT 引爆方式 × 玩法模式（Grid.Mode.Current()）：
-- place = 放置即点燃；flint = 打火石右键点燃；throw = 手持右键扔出。
-- 起床战争（bedwars）= 放置即燃；饥饿游戏（hunger）= 右键扔出；
-- 生存对抗（survival）= 放下不点燃，6 秒后自动激活（见 PlaceFuse），
-- 想提前引爆就拿打火石点（flint = true）。
    Ignite = {
        place = { bedwars = true, survival = false, hunger = false },
        flint = { bedwars = false, survival = true, hunger = false },
        throw = { bedwars = false, survival = false, hunger = true, bloodmoon = true },
        -- ★ 放置后延迟自动激活（秒）：0 = 不自动激活（只能打火石点）；
        -- 生存对抗：放置 6 秒后自动激活（需求：3 秒 → 6 秒）。
        PlaceFuse = { bedwars = 0, survival = 6.0, hunger = 0 },
    },
-- ★ TNT 能不能当方块放下去（按模式）。false = 手持 TNT 右键只会扔出去，
-- 放置入口（本地右键改道 + 共同放置动作兜底）一律拒绝 —— 饥饿游戏口径；
-- 没写进这张表的模式按 true（能放）。
    PlaceBlock = { bedwars = true, survival = true, hunger = false, bloodmoon = false },
}
