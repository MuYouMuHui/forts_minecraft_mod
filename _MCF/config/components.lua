-- 四（续）、组件：手持工具 / 护具遮罩（rig/actor.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Components = MCFActors.Settings.Components or {}
do
    local C = MCFActors.Settings.Components
-- 手持工具
    C.HoldAngle = -50
-- 斧头单独的角度（不填 = 用上面的 HoldAngle）
-- 斧头贴图：木柄在左上、斧刃在右下，刃头自带方向约 -45 度
-- 正值 = 刃头往上抬
-- +20 => 刃头 -25 度（斜向右下）
-- +35 => 刃头 -10 度（接近水平，当前值）
-- +45 => 刃头 0 度（水平朝右）
    C.HoldAngleAxe = 35
-- 长矛：待机时枪尖世界仰角锁在 45 度（SpearIdlePitch，仅 spear_idle 动画生效；
-- 走路 / 跑步时矛跟手臂摆动）。HoldAngleSpear 只剩握点补偿的作用，
-- 取 45 − 45 − 手臂角(≈9) ≈ -9 让手握在杆上的位置不漂。
    C.SpearIdlePitch = 45
    C.HoldAngleSpear = -9
-- 三叉戟：竖版整戟贴图（28x124，戟尖朝上），握点单独一套
-- HoldGripTridentY = 贴图中心到握点的位移（格，负 = 往戟尾）。
--   |值| 就是从手到贴图中心的距离：取 0.50 = 手握在离戟尾 0.40 格处
--   （1.80/2 − 0.50），和长矛握在柄中下段同一口径。
-- HoldAngleTrident = 与剑同一个斜持角（贴图竖直，转 -45 度 = 戟尖朝斜前上）
    C.HoldAngleTrident = -45
    C.HoldLengthTrident = 1.80
    C.HoldGripTridentX = 0
    C.HoldGripTridentY = -0.50
-- 握持点微调（在自动计算之后再加减）
-- along : 正 = 往下（远离肩膀），负 = 往上
-- lateral: 正 = 往身前
    C.HoldAlongFine = 0.08
-- 手持类别开关
    C.HoldBlocks = true
    C.HoldArmor = true
-- 剑类 / 工具类手持贴图开关
    C.HoldSword = true
    C.HoldTools = true
-- 工具（镐/斧/铲）专用的握点 / 角度覆盖
    C.HoldGripToolX = nil
    C.HoldGripToolY = nil
    C.HoldAngleTool = nil
-- 各分类的朝向（度）与握点
-- 弓：贴图是横着的弓身，握点在弓背中段
    C.HoldAngleBow = 135
-- 朝左时的弓角度**手动覆盖**（度）
    C.HoldAngleBowMirror = nil
-- 拉弓时的角度偏置：只有"跟随鼠标"模式下才有意义，现已停用，保留为 0
    C.HoldAngleBowBias = 0
-- 弓的"对齐模式"
    C.HoldAngleBowMode = "align"
-- align 模式下弓身相对弹道方向的垂直偏置（度）
    C.HoldAngleBowPerp = 90
-- 弓身贴图自身的倾角（度）—— 用于把"贴图 x 轴垂直弹道"换成"**弓身**垂直弹道"
    C.HoldAngleBowTilt = -45
-- 拉弓时持弓臂跟随鼠标（需求：拉弓状态下手臂跟着鼠标）
    C.DrawArmFollow = true
-- 左臂（空手那条）是否也跟随鼠标
    C.DrawLeftArmFollow = true
-- 跟随鼠标时的额外角度（度）：0 = 手臂轴线严格指向鼠标；
-- 正值让手臂再往上抬，负值往下压，纯微调用。
    C.DrawArmAngleOffset = 0
    C.DrawArmDrop = 0
-- 左手挂件（**只对弓生效**）
-- 生效位置：scripts/rig/actor/02_pose.lua 的 RefreshAttachments。
-- 左右手共用同一套握点（HoldGrip* / HoldAngle*），左手取镜像 ——
-- 所以不需要再配一套 HoldGripXL / HoldAngleLeft。
-- LeftHandHold = false 回到"只有右手有东西"的老行为
-- HoldBoneLeft 左手挂点骨骼名（默认 armL）
-- BowCardFollowStage = false 让左手弓不再跟随拉弦阶段换图（正常别关）
    C.LeftHandHold = true
    C.HoldBoneLeft = "armL"
    C.BowCardFollowStage = true
-- 现在 02_pose.lua 里那段分支已整段删除，armL 与 armR 共用"指向鼠标"
-- 的计算，两臂朝向完全一致。
    C.DrawPullArmHold = false
    C.DrawPullArmAngle = -42
    C.HoldGripBowX = 0
    C.HoldGripBowY = 0
-- 左手挂件：**已删除**
-- 02_pose.lua 的 RefreshAttachments 现在固定 `SetAttachment("toolL", nil)`，
-- 左手不再挂任何贴图；只有右手（HoldBone）挂手持物。
-- armL 仍然跟着鼠标摆（SolvePose 的 armFollow 分支），只是手上空的。
-- 历程留档，避免又被加回来：
-- ① 只有右手有东西（最初）
-- ② 完整弓镜像挂到 armL → 截图里两只手各一把弓
-- ③ 左手改拿握把 tool_bow_hand → 配"一手托弓一手拉弦"
-- ④ 左手改回完整弓 → "左臂跟右臂一样"
-- ⑤ 现在：左手什么都不挂
-- 下面三个键保留但**不再被读取**（02_pose 里已经没有对应分支），
-- 只是为了老配置不报错；改它们没有任何效果。
    C.HoldEffectLeftHand = ""
    C.LeftHandAlong = 0
    C.LeftHandLateral = 0
    C.LeftHandAngle = 0
-- 方块类
    C.HoldAngleBlock = -20
    C.HoldGripBlockX = 0
    C.HoldGripBlockY = 0
    C.HoldAngleArmor = 0
    C.HoldGripArmorX = 0
    C.HoldGripArmorY = 0
-- 盾牌：竖着正立在身前
    C.HoldAngleShieldMode = "world"
-- "world" 模式下的微调角（度，正 = 顺时针偏一点；0 = 完全竖直）
    C.HoldAngleShieldBias = 0
-- "arm" 模式（或把 Mode 改成 "arm" 后）用的相对角
    C.HoldAngleShield = 20
-- 手持盾牌的字号：挂件世界长度（格）
    C.HoldLengthShield = 1.15
    C.HoldGripShieldX = 0
    C.HoldGripShieldY = 0
-- 缺图回退
    C.HoldFallbackEffect = "block_generic"
-- 手持贴图清单（由 AI_WORK/gen_hold_assets.py 生成，表在 config/hold_assets.lua）
    C.HoldAssetsAuto = true
-- 护具遮罩
end
