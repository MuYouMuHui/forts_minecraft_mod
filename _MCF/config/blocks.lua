-- blocks/config.lua —— 方块系统配置
Blocks = Blocks or {}
Blocks.config = {}
-- 方块系统总开关 / master switch of the block system
Blocks.config.Enabled = true
-- 是否画方块贴图 / draw block sprites
Blocks.config.RenderEnabled = true
-- 每渲染帧最多新建多少个方块控件（数量放大了，因为渲染帧比物理帧频繁）
-- max block controls created per render frame
Blocks.config.RenderBudgetPerFrame = 120
-- 每渲染帧最多删除多少个方块控件 / max block controls deleted per render frame
Blocks.config.RenderDeletePerFrame = 300
-- 每渲染帧最多检查多少格（只是查表，不建控件）
-- how many cells to inspect per render frame
Blocks.config.ScanBudget = 800
-- 视野外额外铺几格，避免镜头边缘出现空白 / extra cells beyond the view
Blocks.config.RenderPadding = 2
-- 方块贴图的世界 Z（比网格线 -200 更靠后，线才盖在方块上面）
-- world Z of block sprites; keep it behind the grid lines
Blocks.config.Z = -210
-- 方块控件名前缀（后面接 col_row）/ control name prefix
Blocks.config.ControlPrefix = "mcf_blk_"
-- 贴图是否撑满整格（false = 按下面两个比例缩小）/ fill the whole cell
Blocks.config.FitToCell = true
-- 不撑满时贴图占格子的比例 / sprite size ratio when FitToCell = false
Blocks.config.ScaleX = 1
Blocks.config.ScaleY = 1
-- 是否给所有方块贴图叠一层统一颜色（不做调色就保持 255）
-- tint applied to every block sprite; 255 = no tint
Blocks.config.Tint = { r = 255, g = 255, b = 255, a = 255 }
-- 分半渲染：一半格子交给 OnUpdate（渲染帧），一半交给 OnDraw（渲染线程）
-- 关掉就退回单线程，两半都由 OnUpdate 画（老引擎不调 OnDraw 时用）
-- split the visible cells between OnUpdate and OnDraw
Blocks.config.SplitRender = true
-- 挖掘（调试用，先不做掉落物）
-- 开局是否直接打开挖掘（玩家挖方块功能）
-- start a match with mining already enabled
Blocks.config.MiningEnabled = true
-- 空手挖掘速度：每秒挖掉多少"硬度单位"
-- 挖掘秒数 = 硬度 / MiningSpeed
-- bare-hand mining speed in hardness units per second
Blocks.config.MiningSpeed = 0.6
-- 硬度下限，防止某个方块硬度写成 0 导致一帧就碎
-- lower bound of hardness so nothing breaks in a single frame
Blocks.config.MinHardness = 0.05
Blocks.config.MaxReachCells = 4
Blocks.config.MaxPlaceCells = 4
-- 放置距离的**按模式额外加成**（格）：基础距离仍是上面的 MaxPlaceCells。
-- 起床战争当前取 0（= 与基础距离一致）：改这个数就是整体加减，写 2 即再多 2 格。
-- ★ 读取口只有一个：Blocks.Mining.PlaceReachCells()（blocks/mining 里）。
-- 本地预检（blocks/mining 的 CanPlaceAt）与共同落地裁决
-- （scripts/actions_sync.lua 的 SharedReach）都调它 —— 只改一处、两边同时生效；
-- 两边不一致会出现"手上明明放了，方块却没出现"（本地放行、共同裁决判超距）。
-- ★ 联机时各端必须拿着同一份文件：模式（Grid.Mode.Current，读共同 data.mcfMode）
-- 与配置都是共同值，所以各端算出来的距离恒等，不会分叉。
-- 表里没写的模式 = 不加成；写 0 = 与基础距离一致。
Blocks.config.PlaceReachBonus = { bedwars = 0 }
-- 破坏 / 放置的"够不够得到"检查（视线判定）：
-- 从眼睛到目标格中心的视线如果穿过别的实心方块，这次动作作废
-- （不能隔墙挖、不能隔墙放）。距离仍然由上面的 MaxReachCells / MaxPlaceCells 管。
-- line-of-sight check: refuse the action when another solid block is between the eyes and the target
-- 挖掘视线检查：默认开启（挡住隔墙挖）。判定已重写，不再是逐点采样：
--   · 射线改成"线段 × 方块实心体积"的精确求交，贴着方块表面擦过去不算穿进去；
--   · 累计穿过的实体厚度 <= SIGHT_GRAZE_CELLS（0.2 格）视为擦边，放行；
--   · 目标格与身体格切比雪夫距离 <= 1（贴地 / 身侧 / 脚下）直接豁免，
--     不做视线判定 —— 旧版"贴地挖不动"的误判就是这两条造成的。
-- line-of-sight check for mining (exact segment/AABB test; adjacent cells exempt)
Blocks.config.MiningPathCheck = true
-- 放置视线检查：和挖掘同一套判定，两个瞄准点（最近点 / 格心）任一通畅即可。
-- false = 只看距离，会隔墙放。
-- line-of-sight check for placing (same rule as mining)
Blocks.config.PlacePathCheck = true
-- 桶视线检查：桶的收集 / 倾倒和挖 / 放同一条"眼睛到目标格"的视线判定 ——
-- 视线被别的实心方块挡住就舀不到、倒不了（不能隔墙舀 / 隔墙倒液体）。
-- false = 只看距离，回到老行为。
-- line-of-sight check for bucket collect/dump (default on, same rule as mining/placing)
Blocks.config.BucketPathCheck = true
-- 攻击视线检查：近战挥击和挖/放走同一套"眼睛到目标"的判定 ——
-- 攻击者眼睛到目标胸口连一条线，中间夹着别的实心方块就打不到
-- （不能隔墙砍人、不能隔着地板打下一层的人）。
-- 两端人物自己的身体（脚底格往上 3 格）不算挡路。
-- false = 只判距离，可以隔墙打。
-- line-of-sight check for melee attack (default on, same rule as mining/placing)
Blocks.config.AttackPathCheck = true
-- 被挡住时的日志限频（秒）；0 = 每次都打
-- log interval in seconds when an action is blocked (0 = always)
Blocks.config.BlockLogInterval = 2
-- 右键打开工作台 / 熔炉的距离上限（格）：必须走近才能打开界面。
-- 比挖掘距离短一点：合成台要凑到跟前才像"在用"。
-- 0 = 不限制。
-- max distance in cells for opening a crafting table / furnace GUI
Blocks.config.InteractReachCells = 4.5
-- 右键打开商店村民的距离上限（格）：玩家本人（不是鼠标）必须在村民身边。
-- 命中是按"鼠标指到的村民"判的，没有距离门就会隔几格也能开商店；
-- 这里按原版村民交互距离 3 格收口。0 = 不限制。
-- max distance in cells for opening the shop villager GUI
Blocks.config.ShopReachCells = 3
-- 连锁破坏数值表（需求 2026-11-22 / 2026-11-23）：详情投票"连锁破坏"开启后，
-- 按住 F 对指向的方块显示白框预览，并把指向的方块**挖碎**后连锁剩余同名方块。
-- 工具规则：矿石必须镐子，原木空手或斧头（Blocks.Chain.ToolAllowed）。
-- 读取口只有 Blocks.Chain（blocks/chain_mine.lua），本机请求端（blocks/mining/03_mining.lua）
-- 与共同结算（scripts/actions_sync.lua 的 kind "C"）都查这张表 —— 只改一处、两边同时生效。
-- vein-mining tuning table (vote-gated; consumed only by Blocks.Chain)
Blocks.config.ChainMine = {
-- 单次连锁最多破坏的方块数（含起始那格）：需求指定上限 64
    MaxBlocks = 64,
-- 可连锁的方块类别 -> 该类别的连锁上限；表里没写的类别一律不可连锁。
-- 类别来自方块注册（Blocks.registry 的 category）：所有 *_log 推断为 "log"，
-- 所有 *_ore 推断为 "ore"，ancient_debris 在 _MCF_nether/config/blocks.lua
-- 里显式声明了 category = "ore"。
-- 工具规则见 Blocks.Chain.ToolAllowed：矿石必须镐子，原木空手或斧头。
    CategoryCaps = { ore = 64, log = 64 },
-- 每破坏一格的饥饿耗竭（百分之一单位，5 = 0.05）：与"跳一格 = 0.05"同尺度。
-- 现有 exhaustionPerDrain = 4.0 -> 64 格连锁约 0.8 点饥饿（先扣饱和度再扣饥饿）。
    ExhaustionPerBlock = 5,
-- 每破坏一格的工具耐久消耗（与普通挖掘同口径：原版挖方块扣 1）
    DurabilityPerBlock = 1,
-- 剑 / 重锤挖方块的耐久消耗（与普通破坏分支的口径一致：挖一格扣 2）
    SwordDurabilityPerBlock = 2,
-- 预览白框的世界 Z：-194 = 盖在方块选框（-195）上面、网格线（-200）下面
    PreviewZ = -194,
-- 预览白框的颜色（白色；alpha = 255 不透明）
    PreviewColour = { r = 255, g = 255, b = 255, a = 255 },
}
-- 裂纹贴图：前缀 + 阶段号，阶段数必须和 db/sprites.lua 注册的一致
-- destroy overlay sprites: prefix + stage index
Blocks.config.DestroySpritePrefix = "MCF_DESTROY_"
Blocks.config.DestroyStages = 10
-- 裂纹控件名前缀 / control name prefix of the destroy overlay
Blocks.config.DestroyPrefix = "mcf_dmg_"
-- 裂纹的世界 Z：要盖在方块（-210）上面、网格线（-200）下面
-- world Z of the destroy overlay, above blocks and below grid lines
Blocks.config.DestroyZ = -205
-- 方块音效（挖掘 / 破坏）
Blocks.config.DefaultMaterial = "dirt"
-- 音效循环间隔的随机范围（秒）：每次播完在 [Min, Max] 里重新抽一次
-- random interval range between two mining sound plays, in seconds
Blocks.config.MiningSoundMinInterval = 0.18
Blocks.config.MiningSoundMaxInterval = 0.42
-- 视野剔除：false = 正常剔除（只画镜头附近，推荐）
-- true = 取消剔除，整张地图的方块全部建控件（吃显存/CPU）
-- 缓存搬运用镜头视野判断，和这个开关无关：
-- 生成完成后整张地图照样写进缓存池，剔除模式下只把视野内的块读回来。
-- 改完要重启 Forts（脚本只在启动时读一次），重开战局不重读配置。
-- view culling; false = cull off-screen blocks (default)
Blocks.config.RenderWholeMap = false
-- 镜头停稳判定（物理帧）：视野矩形连续这么多帧没变，才开始剔除/补建方块。
-- 拖动/缩放镜头时视野每帧都在变，若每帧都跟着删建，一秒能删建几千个控件，
-- 既掉帧又让画面一直闪；等镜头停稳再一次性补齐，观感稳得多。
-- 0 = 关闭这个等待（回到"镜头一动就每帧重绘"的老行为）
-- frames the camera must stay still before blocks are culled/rebuilt
Blocks.config.CameraSettleFrames = 6
-- 视野内有方块的格子数低于这个值：不等镜头停稳，每帧直接重绘。
-- 小场景（视野里不到 1000 块）删建成本很低，等 6 帧反而显得画面迟滞；
-- 大场景才需要"停稳再补"，避免拖镜头时一秒删建几千个控件。
-- blocks visible in view below which camera settle is skipped
Blocks.config.SettleMinBlocks = 1000
-- 挖掘类型 / 工具等级
Blocks.config.MaxTier = 6
-- 每级工具的挖掘速度倍率：tier 1..6 -> 倍率
Blocks.config.TierSpeed = { 2, 4, 6, 12, 34, 35 }
-- 剑的挖掘速度倍率（剑不是正确工具，只做"能挖、比空手略快"）
Blocks.config.SwordSpeed = 1.5
-- 工具类型不匹配（比如拿镐砍树）时的速度倍率
Blocks.config.WrongToolSpeed = 1
-- 剪刀：唯一的"快速破坏羊毛"工具。倍率直接复用 TierSpeed 的最高档，
-- 由 scripts/blocks/registry.lua 的 Blocks.SpeedMultiplier 特判羊毛后读取。
-- 34 -> 17 -> 13.6 -> 9.52 -> 4.76（每次都在上一次的取值上再乘）。
Blocks.config.Shears = {
    WoolMultiplier = 4.76,
}
-- 羊毛破坏速度总倍率：所有工具口径（空手 / 剑 / 剪刀）的最终乘数，
-- 由 scripts/blocks/registry.lua 的 Blocks.SpeedMultiplier 对羊毛方块统一乘。
-- 1.1 × 0.94 × 1.03 = 1.06502；<= 0 或缺失 = 不加速。
Blocks.config.WoolSpeedBonus = 1.06502
-- 站在方块上时的水平速度倍率（原版口径）。
-- ★ 只有列在这里的方块会减速；没列出的方块一律 1，不影响旧行为。
-- 读取口是 Blocks.GroundSpeedScaleAt(x,y)（blocks/map.lua），
-- 由 rig/control.lua 算移动速度时按"脚底那一格"乘上去。
--   灵魂沙   0.4（原版：站在上面会被明显拖慢）
--   蜂蜜块   0.4（原版同为 0.4，暂未注册方块，留着占位）
Blocks.config.GroundSpeed = {
    soul_sand = 0.4,
}
-- 黏液块 / 蜘蛛网的物性（读取口在 scripts/rig/control.lua：BlockCfg / SlimeBounceVy /
-- BodyOverlapsBlock）。这里只放**数值**，判定逻辑全在 rig/control.lua 里；
-- 表缺失或字段缺失时那边用内置默认值，不会报错，也不影响任何旧行为。
-- 黏液块：从上方落到顶面时反弹（原版口径：落地竖直速度取反 × 0.8）。
--   bounce         反弹系数（0.8 = 原版；弹起高度 = 下落高度 × 0.64）
--   bounceMinSpeed 最小弹速（格/秒）：落地速度低于它就不弹。
--                  10 格/秒 ≈ 1.25 格自由落体的落地速度，所以 1 格以内的轻落、
--                  以及"站着被贴地吸附"都不会抖成弹簧。
--   bounceMaxSpeed 反弹速度上限（格/秒），与 FALL_MAX = 22 同口径
-- bouncy slime block tuning (bounce = vanilla 0.8 vertical velocity multiplier)
Blocks.config.slime_block = {
    bounce = 0.8,
    bounceMinSpeed = 10,
    bounceMaxSpeed = 22,
}
-- 蜘蛛网：身体盒和蛛网格**重叠**时生效（蛛网 solid = false，人是穿过去的，
-- 所以不能用"站在上面"来判定）。
--   moveScale 水平目标速度倍率（0.25 = 原版四分之一，几乎走不动）
--   sinkSpeed 下坠速度（格/秒）：竖直速度按指数混合向它靠拢 = 缓慢下沉
--   sinkDamp  混合速率（越大越快贴到 sinkSpeed）
--   blockJump true = 网里不能起跳（原版几乎跳不起来）
-- cobweb drag tuning (volume-overlap based, not "standing on")
Blocks.config.cobweb = {
    moveScale = 0.25,
    sinkSpeed = 0.25,
    sinkDamp = 8,
    blockJump = true,
}
-- false = 挖掘一律掉落（工具只影响速度）；方块永远可破坏
Blocks.config.DropRequiresTier = false
-- 闭合空间自动遮罩（scripts/blocks/mask.lua）：空间被方块围死之后，
-- 外面看不见里面 —— 整片空间（空气 + 空间里孤立的方块）都画成假方块，
-- 看起来还是一整块岩层；挖开闭合方块的任意一格，空间和外面的空气连通，
-- 遮罩自然消失。也就是"只有破坏闭合方块后才展现该空间"。
-- ★ 闭合墙材料：石头 / 深板岩 / 圆石 / 深板岩圆石 / 基岩（岩石里的矿也算），
-- 以及**泥土和草方块** —— 矿洞顶部经常被土层封住，不认土层这类洞穴永远遮不上。
-- 但**假方块贴图只有两种：stone / deepslate**：圆石、基岩按所在岩层折算，
-- 泥土 / 草方块统一折算成石头，遮罩上永远不出现泥土、草、圆石等第三种材质。
-- 另外要求墙里至少有一块岩石：纯土层的小空腔不遮，免得草皮下面冒出灰斑。
-- 木板、原木、树叶等材料围出来的空间仍不做遮罩 —— 玩家自己搭的木屋、
-- 地表土坑（没有封口、连通天空）保持原样可见。
-- （见 mask.lua 的 RockOnlyTypes / WallPickableTypes / SkinType / nonRockWall）
-- 总开关 / master switch of the sealed-space mask
-- ★ 这是**编译期**总开关：false = 整个模组永远不做空间遮罩（连投票都不生效）。
-- 玩局里的开关是运行期的 Blocks.Mask.SetEnabled()（由详情投票 / 模式强制规则驱动），
-- 实际生效值 = MaskEnabled and Mask.enabled，见 mask.lua 的 Mask.Enabled()。
Blocks.config.MaskEnabled = true
-- 运行期开关的默认值（本局还没结算出投票结果时用哪个）。
-- true = 保持遮罩开启（旧观感，需求默认）；
-- false = 默认关闭，等投票结果再决定（改这里会让"投票没结算"的对局看不到遮罩）。
-- Mask 组（详情投票）的第一个选项就是"开启"，所以投票正常结算时两者一致。
Blocks.config.MaskDefaultEnabled = true
-- 一个空间最多多少格（0 = 不限制：只要是被围死的就是密闭空间，一律遮）
-- new rule: every sealed pocket gets masked, so the cap defaults to off
Blocks.config.MaskMaxCells = 0
-- 一次重建最多遮多少格（保护帧率 / 控件数量；0 = 不限制）
-- max masked cells per rebuild (0 = unlimited)
Blocks.config.MaskMaxTiles = 0
-- 豁免的方块类别：这些方块即使被围在密闭空间里也保持原样可见（不盖假遮罩）。
-- 保留 原木 log / 草块 grass / 树叶 leaves / 树苗 sapling ——
-- 找树、看草地、树冠保持原版外观，不用挖开。
-- category 来自 blocks/registry.lua 的自动推导（_log / grass / _leaves / sapling）。
-- 矿石 ore 已从豁免里去掉：被闭合空间盖住的矿必须是"未揭示"状态，
-- 也就是和周围的岩层一样看不出是矿，等玩家进去 / 砸开墙才亮出来。
-- block categories that stay visible inside a sealed space
Blocks.config.MaskExemptCategories = {
    log = true,
    grass = true,
-- 树叶 / 树苗：和原木一样属于“树木外观”，必须保持原版渲染。
-- 闭合空间的外接矩形 / 外扩环会盖住矩形内的所有实心格；树叶是实心格，
-- 不豁免就会被换成石头贴图（表现为树冠变成灰色石块，树干还在）。
-- 树叶 / 树苗本来就不是岩石墙：它们参与围合时会让 mask.lua 的
-- nonRockWall 成立，整片空间直接不遮。所以豁免它们不会让任何岩石空间漏出来。
    leaves = true,
    sapling = true,
-- 功能性方块（工作台 / 熔炉 / 箱子）：玩家自己摆的、要右键交互的方块，
-- 被糊成泥土就等于"人没了" —— 认不出、也不知道该去哪儿点。
-- 代价：密闭房间里摆的箱子/熔炉会从假岩层里露出（能看到、能点）。
-- 想要"连箱子也一起藏"就把这行改成 false。
    functional = true,
}
-- 矿在未揭示状态下的替换规则：true = 用该格所在岩层的岩石贴图
-- （deepslate 矿 → deepslate，其余 → stone），false = 用空间统一的假方块贴图。
-- false = draw the space's mask block instead of the ore's host rock
Blocks.config.MaskOreHiddenByRock = true
-- 整表扫描的格子上限（cols*rows 超过就不做遮罩，避免超大世界卡帧）
-- skip masking entirely on maps larger than this many cells
Blocks.config.MaskMaxScanCells = 90000
-- 方块表变化后隔几帧重建一次遮罩（0/1 = 每帧都重建）。
-- 重建 = 整张图灌一遍水，是最贵的一步（挖矿 / 水流会连着改方块表），
-- 所以现在还要"方块表停下来一帧"才真的重建 —— 连续抖动只记一次。
-- rebuild throttle in render frames; 1 = every frame
Blocks.config.MaskRebuildFrames = 4
-- 硬上限：方块表一直在变（液体一直流）时，最多隔这么多帧也强制重建一次，
-- 免得遮罩永久停在旧状态。0 = 不限制（不推荐）。
-- hard cap: force a rebuild at least this often even while blocks keep changing
Blocks.config.MaskForceRebuildFrames = 30
-- 强制用某种方块做假遮罩；"" = 自动（用围住空间最多的那种**岩石**）
-- 注意：这里填非岩石（比如 "oak_planks"）会绕过上面的岩石过滤逻辑，
-- 正常情况下请留空，让遮罩自动只用石头 / 深板岩。
-- force the mask block; "" = auto (dominant rock wall block)
Blocks.config.MaskForceBlock = ""
-- 自动选不出贴图时的兜底方块 / fallback block when the dominant one has no sprite
Blocks.config.MaskFallbackBlock = "stone"
-- 假遮罩盖整块外接矩形（true）还是只盖空间里的空气（false）
-- true = 房间里摆的箱子/火把这些方块也一起被盖住，外面看是一整片岩层；
-- false = 只盖空气，室内的方块会露出来（更省控件）
-- cover the whole bounding box of the room (hides blocks placed inside it)
Blocks.config.MaskCoverBox = true
-- 外接矩形之外再往外糊几圈"岩壁"（默认 1）。
-- 为什么要有：房间内壁后面那一层往往嵌着矿，只盖到矩形边界时，玩家从外面
-- 正好能看见贴着墙的那圈矿点 —— 等于把"这里有矿"写在了假岩层上。
-- 往外多盖一圈，整间房看起来就是一整块实心岩石。挖掉任意一格照样破封。
-- extra ring of wall cells covered around the bounding box (0 = off)
Blocks.config.MaskCoverMargin = 1
-- true = 液体既不"能被灌进去"，也不算"闭合墙"：边界碰到液体的空间一律当作
-- 透气（不遮），液体格本身也永远不被盖 —— 地图上的水/岩浆始终看得见。
-- false = 旧行为：液体当墙，可以把一块空间封死（水色会从假岩层里透出来）。
-- liquids are never masked and never seal a space
Blocks.config.MaskLiquidOpen = true
-- 本机人物就站在这个空间里时，对它不遮（自己家里总能看见）
-- false = 连自己在里面也遮（只有挖开闭合方块才看得见）
-- let the local player see the room he is standing in
Blocks.config.MaskLetInsideSee = true
-- 矿透模式 >= 这个值时整体揭示遮罩（3 = 全图透视；0 = 永不揭示）。
-- 全透模式下本来就要看穿地形找矿，遮罩继续盖着就失去意义。
-- reveal the sealed-space mask when the ore xray mode reaches this value
Blocks.config.MaskRevealXrayMode = 3
-- 遮罩绘制层（scripts/blocks/mask_draw.lua）：方块渲染被交接给 _mcf_world 之后，
-- 框架自己的渲染管线是关着的，遮罩只能自己建控件画，用这几个键控制。
-- 控件名前缀（别和模块的 mcfb_ / mcfbm_ 撞）
-- control name prefix for the mask overlay
Blocks.config.MaskControlPrefix = "mcfmsk_"
-- overlay 的 z：比方块层（Config.Z = -210）大一点才盖得住
-- z of the mask overlay, must sit in front of the block layer
Blocks.config.MaskZ = -206
-- 每帧最多建多少个遮罩控件 / 最多删多少个
-- per-frame budget for creating / deleting mask controls
Blocks.config.MaskDrawBudget = 300
Blocks.config.MaskDrawDelete = 300
-- 液体流动模拟（scripts/blocks/fluid.lua）：主机权威，编辑走 BlockSync 广播。
-- fluid.lua 每次读都带兜底默认值，这里只是集中可调项。
-- 液体模拟总开关：true = 液体扩散 / 断源消退照常跑；false = 液体静止不动
-- 只影响共同逻辑，画面始终用静态贴图。
Blocks.config.FluidEnabled = true
-- 液体厚度：平淌每多 1 格降一档（档 0 = 满格）。
-- 档位上限 = 水平射程上限（水 8 + 1、岩浆 3 + 1），够覆盖整片铺开的水面。
Blocks.config.FluidThicknessPerCell = true
-- 各档在贴图里留空的比例（顶部留空 = 液体更薄），下标从 1 起，逐格递增。
-- 按液体分别给梯度：水铺得远，8 格缓降到 16%；岩浆只铺 3 格，陡降到 16%。
Blocks.config.FluidThicknessInsets = {
    water = { 0.105, 0.21, 0.315, 0.42, 0.525, 0.63, 0.735, 0.84 },
    lava = { 0.30, 0.60, 0.84, 0.84, 0.84, 0.84, 0.84, 0.84 },
}
-- 水：每 12 物理帧（25fps → 约 0.5 秒）更新一次位置，一次只前进一格
-- （每 tick 检查源头下方那格 → 下一 tick 再检查下面那格，不会一帧灌满一列；
-- 节拍比原版 MC（水 5 / 岩浆 10）整体放慢）
-- 水平射程从源头那一列算起：横铺/下斜每走一格消耗 1 格，垂直下落不消耗也不重置
-- → 水最多铺 8 格（连通水面总宽 ≤ 17 格），岩浆 3 格（总宽 ≤ 7 格）
Blocks.config.WaterTickFrames = 12
Blocks.config.WaterSpread = 8
-- 岩浆：更稠更慢，每 18 物理帧（约 0.7 秒）更新一次；水平最多铺 3 格
Blocks.config.LavaTickFrames = 18
Blocks.config.LavaSpread = 3
-- 按维度覆盖液体节拍 / 射程（dim -> { 参数键 = 值 }，缺的维度沿用全局值）。
-- 1 = 下界（config/dim.lua 的固定槽位）：原版 MC 下界岩浆每 10 游戏刻流 1 格
-- （0.5 秒 ≈ 12 物理帧@25fps）、水平延伸 7 格 —— 与主世界的稠慢手感刻意区分。
Blocks.config.FluidDimOverride = {
    [1] = { LavaTickFrames = 12, LavaSpread = 7 },
}
-- 每次 tick 最多处理多少个活跃液体格（防大洪水卡帧，剩下的下一 tick 继续）
-- 每次 tick 都要从全部源头重算一遍可达集，节拍越快、源头越多越吃 CPU，
-- 所以这里同时把 tick 间隔调慢 + 单 tick 预算压低，卡顿会明显缓解。
Blocks.config.FluidBudgetPerTick = 200
-- 正数 = 一格一格慢慢消退（2 ≈ 水 0.4 秒退一格、岩浆 0.6 秒退一格）
Blocks.config.FluidDrainPerTick = 2
-- 消退顺序："source" = 从源头那一格开始消失，一路往外退干净；
-- "reverse" = 反过来，最远端先消失、最后收回到源头附近
Blocks.config.FluidDrainMode = "source"
-- 是否允许顺坡淌（下左 / 下右两个斜角）：8 邻域判定的默认行为。
-- false = 只认上下左右四方向（纯原版手感，斜角缝隙不会漏水）
Blocks.config.FluidDiagonalDown = true
-- 液体"下"的方向（行号 +1/-1）：0 = 自动（从草块/土石分布探测,推荐）,
-- 探测异常时可手动强制 ±1（液体整体反重力流时就改这个）
Blocks.config.FluidDownStep = 0
-- 水火相遇：水贴到岩浆时把它浇灭 —— 流动岩浆变圆石、岩浆源变黑曜石。
-- false = 关掉这套转换（液体互不干扰，可以挨着共存）
Blocks.config.FluidQuench = true
-- 转换产物：流动岩浆 -> 圆石（原版就是圆石，想换成"石头"就改这两行）
Blocks.config.FluidQuenchFlowBlock = "cobblestone"
-- 岩浆源 -> 黑曜石
Blocks.config.FluidQuenchSourceBlock = "obsidian"
-- 事件驱动（性能）：液体不再每帧轮询全图。方块被放置 / 破坏时（map.lua 的
-- Place / Remove 尾部钩子）才把该格通知给液体模拟，下一 tick 重算可达集；
-- 源头集也只在"脏了"时整份重扫（地形生成结束、换局各一次）。
-- 保底重扫间隔（物理帧）：0 = 关闭（推荐）。只有怀疑外部模组绕开 Place/Remove
-- 直接改方块表时才填个正数（比如 600 = 每 24 秒扫一遍全图）。
-- event-driven fluid: blocks are pushed in on place/break instead of polling per frame
Blocks.config.FluidSourceRescanFrames = 0
-- 沙子 / 铁砧坠落（scripts/blocks/gravity.lua，2026-12-04 改为实体式连续下坠）：
-- 主机权威判定落点，客户端只画跟随贴图；下落途中不写格子，落地才广播一次绝对值。
-- 下方无方块就继续下落，落地时按累计格数扣血；铁砧额外播落地音效。
-- 铁砧 / 沙子自然下落总开关：false = 悬空也停住。
Blocks.config.GravityEnabled = true
-- 会自然下落的方块名单；总开关关闭时此表不生效。
Blocks.config.GravityBlocks = { sand = true, anvil = true }
-- 下落速度：加速度（格/秒²）与终端速度（格/秒）。
-- 30 / 12 = 起步是慢的、越掉越快：第 1 格约 0.26 秒，0.4 秒后到达 12 格/秒（每格 0.083 秒）。
-- 短距离（1~3 格）看得清一整段飞行，长距离又不会慢得离谱。
-- 要匀速就把 GravityAccel 调很大（如 500），终端速度 = 1 / 每格秒数。
Blocks.config.GravityAccel = 30
Blocks.config.GravityMaxSpeed = 12
-- 每个物理帧向下预扫多少格找落点（越大越早知道地面，24 足够跨过常见落差）
Blocks.config.GravityScanCellsPerTick = 24
-- 旧版的“每下落一格的间隔（物理帧）”：新模型不再逐格移动，留作旧配置兼容
Blocks.config.GravityTickFrames = 4
-- 每下落一格的伤害（点血量，玩家满血 20）：
-- 2 = 原版铁砧口径（2 点/格，10 格即 20 点必死）；掩埋后另有窒息伤害
Blocks.config.GravityDamagePerCell = 2
-- 落地时会造成伤害的方块；不想要某种方块压人就把它改成 false
Blocks.config.GravityDamageBlocks = { sand = true, anvil = true }
-- 每物理帧最多结算多少块（落地写格 + 广播），防止大面积塌方时卡帧
Blocks.config.GravityBudgetPerTick = 80
-- 每帧补扫的列数（自愈用：漏掉的悬空块最多一列一列补起来）
Blocks.config.GravityScanColumnsPerFrame = 1
-- 临时复活点（scripts/blocks/bed_spawn.lua）：
-- 玩家右键自己够得着的床即把该床登记成本人的临时复活点，死亡复活时优先在
-- 床面复活；床被破坏 / 移除后登记自动失效，回退到统一出生点。
-- false = 关闭整套机制（右键床不再登记，复活一律走统一出生点）
-- temporary respawn point on beds (right-click to bind, breaks -> fall back)
Blocks.config.BedSpawnEnabled = true
-- HUD 提示"复活点已绑定" / "已失效"的显示秒数（默认 3 秒后自动消失）
-- seconds the respawn-point toast stays on the HUD
Blocks.config.BedSpawnToastSeconds = 3
-- 树叶掉苹果（scripts/blocks/map.lua 的 Blocks.QueueLeafApple 读）：
-- 任意 <group>_leaves 方块被破坏时按这个概率额外掉 1 个苹果，0 = 关闭。
-- 0.10 = 每破坏 10 块树叶平均掉 1 个苹果。
-- 判定用"块名 + 格子 + 局号"的确定性哈希，各端结论一致（不消耗共享随机序列）。
-- 手持剪刀破坏时不掉（与剪刀采树叶的原版行为一致）。
Blocks.config.LeafAppleChance = 0.10
