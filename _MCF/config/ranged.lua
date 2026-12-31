-- config/ranged.lua —— 弓箭远程武器系统
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Ranged = MCFActors.Settings.Ranged or {}
do
    local R = MCFActors.Settings.Ranged
-- 总开关：false = 弓箭系统完全不参与（弓只当普通物品，不拉弓不发射）
-- master switch for the whole ranged weapon system
    R.Enabled = true
-- 诊断日志总开关：排查"松手不射"时改成 true，定位完记得改回来。
-- 默认 false —— 这条链每个按键事件都打一行，开着的话 log.txt 会被它刷满，
-- 真正要查的其它信息反而看不见了。
-- diagnostics: extra logging for the bow input → fire chain
    R.Diag = false
-- 拉弓（充电）
-- 拉满所需秒数（对齐原版弓的 1.0 秒；需求：缩短拉弓所需时间）
-- seconds to fully draw the bow
    R.ChargeTime = 1.0
-- 低于这个蓄力值松手不放箭（0.25 = 拉四分之一才有效）
    R.MinCharge = 0.12
-- 拉弓阶段阈值（0..1）：决定手持贴图切到第几段
-- charge < Stage0 -> tool_bow（收弓）
-- Stage0 <= charge < Stage1 -> tool_bow_pulling_0
-- Stage1 <= charge < Stage2 -> tool_bow_pulling_1
-- charge >= Stage2 -> tool_bow_pulling_2
-- draw stage thresholds; drives which handheld effect is used
    R.Stage0 = 0.20
    R.Stage1 = 0.55
    R.Stage2 = 0.90
-- 阶段 -> 手持特效名（不带 tool_ 前缀；对应 effects/tool_<名>.lua）
-- handheld effect per draw stage (0 = idle, 1..3 = drawing)
    R.bowStageEffect = { "bow", "bow_pulling_0", "bow_pulling_1", "bow_pulling_2" }
-- 弩：装填阶段的手持贴图（已装填用 crossbow_arrow）
    R.crossbowStageEffect = { "crossbow", "crossbow_pulling_0", "crossbow_pulling_1", "crossbow_pulling_2" }
-- 弩参数（原版口径）：装填 1.25 秒、箭伤固定 6、箭速略高于满蓄力弓
-- ★ 原版弩是"装填时装上这支箭"：所以扣箭发生在装填完成时，
--   而不是发射时（用户需求，见 R.ConsumeArrows 上面的说明）。
    R.Crossbow = {
        Enabled = true,
-- 装填耗时（秒）：原版 1.25 秒（25 帧 = 1 秒 → 31.25 帧）
        ChargeTime = 1.25,
-- 发射后多久才能重新装填（秒）：原版约 4 tick = 0.2 秒
        ReloadDelay = 0.2,
-- 装填期间移动速度倍率（乘在蹲速上，原版装填时是潜行速度）
        LoadMoveScale = 1.0,
-- 箭矢伤害（固定值，不随蓄力缩放）与初速（格/秒；弓满蓄力为 MaxSpeed）
        ArrowDamage = 6,
        ArrowSpeed = 31.5,
-- 是否播放装填 / 发射音效（具体事件见 config/sound.lua 的 C.Crossbow）
        Sounds = true,
    }
-- 放箭后的冷却（秒）：期间不能再拉弓
-- cooldown after releasing, in seconds
-- ★ 0.04 = 1 个物理帧，只用来挡住"同一次松手重复派发"这类同帧重入。
--   原来是 0.35（8 帧）—— 表现就是用户反馈的"射完快速右键有时拉不出弓"：
--   实机 log.txt 里 fire.ok frame=2870 之后 key.down.in frame=2875 被
--   "bow start blocked by cooldown: 5/8 frames" 挡掉，那一次右键白按。
--   防重复放箭本来就不靠这个冷却：BowFire 要求 V.bow.startFrame 存在，
--   开火后立刻清空，同一次按下不可能放出第二支。
    R.Cooldown = 0.04
-- 散布（弧度）：BowFire 里给方向做的确定性抖动，0 = 完全精准
-- spread in radians (deterministic random, synced across clients)
    R.Spread = 0.02
-- 瞄准方向同步（手臂持弓跟随鼠标 -> 其他客户端看到同样的角度）
-- 是否把瞄准方向同步给其他客户端
-- sync aim direction to other clients (arm + bow angle)
    R.SyncAim = true
-- 多久发一包（物理帧，1 秒 = 25 帧）：1 = 每帧，2 = 12.5Hz
-- aim packet interval in physics frames
    R.AimSendEvery = 2
-- 瞄准点距离（格）：只影响还原出的瞄准点远近，不影响手臂角度
-- distance of the reconstructed aim point, in cells
    R.AimDistance = 3.0
-- 拉弓时移动速度倍率（**已停用**，保留只为不破坏读旧字段的脚本）
-- movement speed multiplier while drawing (DEPRECATED)
    R.DrawMoveScale = 0.55
-- 拉弓移动的额外系数：乘在"下蹲速度"上（1.0 = 就是正常蹲速）
-- extra multiplier applied on top of crouch speed while drawing
    R.DrawCrouchScale = 1.0
-- 弹药消耗
-- 是否消耗箭矢（背包里没有箭时：拉不开弓、也装填不了弩）
-- consume arrows at all (no arrows = cannot draw the bow or load the crossbow)
-- ★ 两种武器的扣箭**时机不同**（这是需求，别改成一样）：
--   弓  —— 松手放箭的那一刻扣 1 支（没射出去就不扣）；
--   弩  —— 装填完成、箭"上膛"的那一刻扣 1 支，之后发射不再扣。
--   所以弩的"已装填"标记 = "背包里已经付出过一支箭"，两者必须原子地一起发生
--   （见 scripts/player/vitals/07_ranged.lua 的 CrossbowStep）。
--   false = 免弹药模式：两边都不扣、也不拦拉弓 / 装填。
    R.ConsumeArrows = true
-- 没有箭时的提示音效 → 已废弃，改到 config/sound.lua 的 C.Ranged.noarrow
-- sound key played when out of arrows -> deprecated, see C.Ranged.noarrow
    R.SoundNoArrow = nil
-- 箭矢物理（每支箭的属性归"箭矢类型"管，见 RegisterArrow）
-- 初速区间（格/秒）。实际初速 = MinSpeed + (MaxSpeed-MinSpeed) * ease(charge)
-- muzzle speed range in cells/second
    R.MinSpeed = 1
    R.MaxSpeed = 30
-- 蓄力 -> 速度的曲线指数（1 = 线性；1.4 = 前段慢后段快，更像原版）
-- charge -> speed curve exponent
    R.SpeedCurve = 1.4
-- 重力（格/秒²）。0 = 直线飞行
-- gravity in cells/s^2; 0 = flat trajectory
    R.Gravity = 10
-- 空气阻力（1/秒，指数衰减率）。0 = 无阻力
-- per-second velocity damping (exponential, 0 = none)
    R.Drag = 0.25
-- 单支箭最长寿命（秒）：超时静默销毁（防止漏网箭永久占位）
-- max lifetime in seconds
    R.Life = 15
-- 同时存在的箭矢上限：超过就拒绝创建并记一次日志（联机防刷屏）
-- hard cap of live projectiles
    R.MaxActive = 64
-- 每个物理帧最多推进的物理子步（防高速穿模）
-- physics sub-steps per frame (anti-tunnelling); 24 covers MaxSpeed up to ~70 cells/s
    R.MaxSubSteps = 15
-- 命中半径（格）：箭矢与玩家盒子的碰撞容差
-- 0.18 ≈ 23 世界单位，接近一支箭的视觉粗细
-- hit radius in cells
    R.HitRadius = 0.18
-- 地图边界反弹：左、右、上边缘像撞到墙一样弹回来；地图底部边界不反弹，落出底部直接消失。
-- bound bounce: reflect at left/right/top edges; bottom boundary never bounces
    R.BoundBounceEnabled = true
-- 底部边界反弹开关：false = 落到地图底部不弹回，直接落出销毁
    R.BoundBounceBottom = false
-- 每次撞边界保留的速度比例（0.6 = 每次剩六成，逐次变慢）
    R.BoundBounceDamp = 0.6
-- 最多连弹几次，超过就按"卡在边上"收掉：防止贴着边一直小幅抖动
    R.BoundBounceMax = 6
-- 伤害与击退
-- 基础伤害随速度的缩放（参考 Minecraft：伤害 = 速度 × 常数）
-- damage is derived from the arrow's impact speed (Minecraft-like)
    R.DamageSpeedPower = 1.0
-- 下面两个旧参数已不再参与伤害计算（保留字段避免老配置报错）：
-- legacy: kept so old configs do not error; no longer used for damage
    R.DamageScaleMin = 0.35
    R.DamageScaleMax = 1.0
-- 暴击（满蓄力）：伤害再乘这个倍率（1.25 = 原版级别）
-- full-charge critical multiplier
    R.CritScale = 1.25
-- 暴击阈值：charge >= 这个值算满蓄力暴击
-- 0.95 而不是 1.0：最后一两帧的输入抖动不该吃掉暴击
    R.CritCharge = 0.95
-- 击退基础强度（进 V.ApplyKnockback 的 damage 参数，那里会再算成速度：
-- speed = knockbackSpeed + knockbackPerDamage * damage）
-- knockback strength; feeds V.ApplyKnockback's damage parameter
    R.Knockback = 4
-- 击退随蓄力的缩放
-- knockback scale vs charge
    R.KnockbackScaleMin = 0.5
    R.KnockbackScaleMax = 1.0
-- 弓箭友伤开关（false = 同队伍的箭**直接穿透队友**，需求）
-- true  = 队友也会被命中并吃伤害（旧行为，现已关闭）
-- ★ 穿透是"根本没进命中表"实现的：队友不会进候选目标 → 不结算伤害 / 不揍退 /
-- 不冒火花 / 不消耗这支箭，箭继续飞，后面的敌人照样能打到。
-- ★ 自己射出的箭永远排除在命中表之外（own-pid 过滤，与这个开关无关）。
-- ★ 敌我判定与近战同源：Grid.Mode.Hostile（起床战争按 teamId%MAX_SIDES，
-- 饥饿游戏按 8 阵营），见 scripts/ranged/04_collision.lua 的 TeamOf。
-- friendly fire for arrows (false = friendly arrows pass through teammates)
    R.FriendlyFire = false
-- 箭矢命中后是否掉落可拾取的物品（默认 false = 直接消失）
-- drop a pickable arrow item on hit
    R.DropAfterHit = false
-- 表现
-- 箭矢飞行贴图（不带 tool_ 前缀；对应 effects/proj_<名>.lua）
    R.ProjectileEffect = "arrow"
-- 箭矢贴图的世界长度（格）
    R.ProjectileLength = 0.85
-- 箭尾拖尾特效（nil = 不画）
-- trail effect file (nil = off)
    R.TrailEffect = nil
-- 飞行时是否按速度方向旋转贴图（原版箭矢会转向）
-- rotate the sprite to match the velocity
    R.RotateToVelocity = true
-- 箭矢贴图的角度偏移（度，正值 = 逆时针）
-- 标定：渲染朝向 = dir 角 + 90 − 贴图内箭头角（长矛俯仰锁/弓对齐/盾都按这套自洽）。
-- 旧 128 斜箭箭头在 45°（右上）：-45 起步，作者目测微调成 -38（带 7° 偏差）。
-- 新 proj_arrow.png 是 64x20 横向箭、箭头朝左（180°）=> 偏移 = 180 − 90 = +90。
    R.ProjectileAngleOffset = 90
-- 发射点
-- 数值单位是"格"，从人物**脚底**算起。
-- MuzzleUp 垂直高度（格，脚底往上多少格**的绝对值**）
-- MuzzleForward 水平前移（格）：太小从身体里穿出来，太大像悬空
    R.MuzzleUp = 1.25
    R.MuzzleForward = 0.7
-- 命中地形的粒子（复用既有效果；nil = 不画）
-- impact effect on terrain hit
    R.ImpactEffect = "spark"
-- 音效（★ 已废弃：弓音效的播放方式全部搬到 _MCF/scripts/sound.lua）
-- MCFPlayers.SoundEvents.Fx，导致同一件事有两套配置（这套 + config/sound.lua），
-- 而且 SoundHit 从来没被任何脚本引用过。
-- 现在：本文件**不再参与任何音效决策**。弓相关的六个时机全部在
-- _MCF/config/sound.lua 的 C.Ranged
-- draw / full / fire / noarrow / hit_entity / hit_terrain
-- 播放规则（冷却、抬高、阶段挑路径、命中按方块类型兜底）在
-- _MCF/scripts/sound.lua 的 ResolveBow / PlayBow / BowStage。
    R.SoundDraw = nil        -- 废弃 -> C.Ranged.draw / C.Ranged.drawStages
    R.SoundFullDraw = nil    -- 废弃 -> C.Ranged.full
    R.SoundFire = nil        -- 废弃 -> C.Ranged.fire
    R.SoundHit = nil         -- 废弃 -> C.Ranged.hit_entity
-- 无箭（空弦）已经整个由 C.Ranged.noarrow 接管，这个字段不再被读取
    R.SoundNoArrow = nil     -- 废弃 -> C.Ranged.noarrow
-- "插住的箭"（需求：命中地形留特效 60 秒 / 命中玩家身上加部件）
-- 实现见 scripts/ranged/08_stuck.lua
-- 命中地形 / 物体后，原地留下的箭的最长存活秒数
    R.StuckLife = 60
-- 命中点留的箭用哪个特效（不带 fx_ 前缀与 .lua；对应 effects/fx_<名>.lua）
    R.StuckEffect = "arrow_pinned"
-- 同一格最多插几支（防止对着墙连射糊成一团）
    R.StuckPerCell = 3
-- 本机最多记多少支地形箭（超过就不再生成，纯表现层保护）
    R.StuckMax = 128
-- 插住的箭的贴图角度偏移（度，正值 = 逆时针）
-- 与 ProjectileAngleOffset 同一套标定，保持旧版"比飞行偏 2 度"的相对差：90 − 2 = 88。
    R.StuckAngleOffset = 88
-- 旧实现的两个毛病（这次一起修掉）：
-- ① 位置直接用**格心**（WorldFromCell）⇒ 箭整支埋在方块里，
-- 看着像"贴在方块内部"而不是插在面上；
-- ② 方向直接用**速度向量** ⇒ 斜抛下坠时箭是斜的、与撞击面不垂直，
-- 再叠上贴图自带斜角（旧 StuckAngleOffset = 0）就更歪。
-- 现在：位置取"撞击那一面的表面点，再沿插入方向往里推 StuckInsertDepth 格"
-- （箭头进墙、箭尾在外 = 半插入），方向按撞击面**正交化**。
-- 是否按撞击面对齐（false = 退回旧行为：格心位置 + 速度方向）
    R.StuckAlignToSurface = true
-- 从方块表面往里的插入深度（格）：
-- 0 = 正好贴在表面上（整支箭都在墙外）
-- 0.18 = 箭头进墙、箭尾在外（默认，看起来"扎进去一点"）
    R.StuckInsertDepth = 0
-- 计算表面点时用的"半格"（1 格 = 2 × 0.5）。一般不用改。
    R.StuckSurfaceHalf = 0.5
-- 同一面连射时的错开量（格）：第 1/2/3 支分别偏 -j / 0 / +j，
-- 避免 StuckPerCell 范围内的几支完全重叠成一支。
    R.StuckSurfaceJitter = 0.16
-- 命中玩家时，箭插在哪个骨骼上：
-- "auto" = 按命中点相对脚底的高度自动挑（推荐，默认）
-- 也可以写死一段：head / body / legR / legL / armR / armL
    R.StuckBone = "auto"
-- auto 模式的两条高度分界线（格，从脚底往上量）：
-- < StuckLegTop -> legR（腿）
-- StuckLegTop .. StuckBodyTop -> body（躯干）
-- >= StuckBodyTop -> head（头）
-- 人物总高 1.9 格，胯约 0.675、脖子约 1.45，所以取 0.68 / 1.42。
    R.StuckLegTop = 0.68
    R.StuckBodyTop = 1.42
-- 一个玩家身上最多同时插几支。
    R.StuckOnBodyMax = 0
-- 插在玩家身上的箭的角度微调（度）。默认 ±90（横插），正负由命中方向决定。
    R.StuckAngleOffsetOnBody = 0
-- 贴图本身的斜角补偿（度）。nil = 自动沿用 Ranged.ProjectileAngleOffset（90），
-- 也就是让扎在身上的箭与飞行时的朝向一致；填 0 = 不补偿（箭会歪着插）。
    R.StuckAngleOffsetTexture = nil
-- ★ 插住的箭"走近就能回收"（需求 2026-12-13：箭矢靠近后可以改为回收）
-- 实现见 scripts/ranged/08_stuck.lua 的 SE.StepStuck / SE.OnTaken。
-- 总开关：false = 插住的箭只当表现，60 秒后自己消失（旧行为）
    R.ArrowPickupEnabled = true
-- 回收半径（格）：玩家身体中心离那支箭多近就自动收进背包
    R.ArrowPickupRadius = 1.4
-- 插住后多久才能捡（物理帧，25 帧 = 1 秒）：留一点时间，别刚射出去就贴脸收回
    R.ArrowPickupDelayFrames = 13
-- 回收进背包的物品名（弓 / 弩的弹药）
    R.ArrowPickupItem = "arrow"
end
