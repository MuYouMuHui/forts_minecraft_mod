-- bootstrap：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.core_entry -- 本机模块上下文
-- [[_MCF]] Forts Minecraft —— 框架入口（规则已并入）。
dofile("scripts/forts.lua")
-- 路径层：模组内文件路径与跨模组脚本定位的唯一入口（三个模组共用同名 sid.lua）
dofile(path .. "/sid.lua")
__MCF_SCOPE.SID = MCF_SID
-- _MSF 调用端 SDK：装载期一次载入（引擎禁止运行期 dofile）
__MCF_SCOPE.SID.Load("scripts/MSFClient.lua")
-- 多语言：配置表 + 每种语言一个文件（降级规则在 Language.lua 里）
__MCF_SCOPE.SID.Load("scripts/Language/Language.lua")
MCF_Language.Init()
-- 多语言日志文案表（本文件必须是 UTF-16LE 编码，L"中文" 才会是宽字符串）
__MCF_SCOPE.SID.Load("lang/tips.lua")
__MCF_SCOPE.SID.Load("lang/dui.lua")  -- DUI 中文宽字符词条（UTF-16LE，L"..." 才是真宽串）
-- 配置层：纯参数，不依赖任何逻辑模块
__MCF_SCOPE.SID.Load("config/grid.lua")  -- 网格几何与开关
__MCF_SCOPE.SID.Load("config/debugpanel.lua")  -- 调试面板采样与版式配置
__MCF_SCOPE.SID.Load("config/graphics.lua")  -- 画质档位配置（默认高）
__MCF_SCOPE.SID.Load("config/dim.lua")  -- 其他维度启用策略（模式禁用 / 手动禁用）
__MCF_SCOPE.SID.Load("config/vote.lua")  -- 投票公共参数（时长 / 兼容旧字段）
__MCF_SCOPE.SID.Load("config/mode.lua")  -- 玩法模式 + 详情分组 + 快速发育（纯数据，投票界面真源）
__MCF_SCOPE.SID.Load("config/bedwars_themes.lua")  -- 起床战争地图主题表（纯数据，挂在 Mode.config.BedWars）
__MCF_SCOPE.SID.Load("config/bloodmoon.lua")  -- 血月筑城数值表（纯数据，挂到 Mode.config.Bloodmoon.config）
__MCF_SCOPE.SID.Load("config/experience.lua")  -- 起床战争经验系统参数（纯数据）
__MCF_SCOPE.SID.Load("config/bedwars_shop.lua")  -- 村民商店商品表（纯数据）
__MCF_SCOPE.SID.Load("config/blocks.lua")  -- 方块系统
__MCF_SCOPE.SID.Load("config/sound.lua")  -- 音效系统：方块类型播放表 + 人物音效（纯数据）
__MCF_SCOPE.SID.Load("config/ore.lua")  -- 矿物生成
__MCF_SCOPE.SID.Load("config/terrain.lua")  -- 地形取样与绘制
__MCF_SCOPE.SID.Load("config/LoadUI.lua")  -- 开局加载界面布局
-- 弓箭远程武器：纯参数表，必须**早于** scripts/ranged.lua 装载
__MCF_SCOPE.SID.Load("config/ranged.lua")
-- 不死图腾触发动画：帧序列 / 尺寸 / 节拍（纯数据，db 与 players 都读它）
__MCF_SCOPE.SID.Load("config/totemanim.lua")
-- 爆炸系统参数
__MCF_SCOPE.SID.Load("config/explosion.lua")
-- 药水与酿造参数：瓶型 / 效果 / 酿造链条 / 喷溅投掷（纯数据）
__MCF_SCOPE.SID.Load("config/potions.lua")
-- 自然村民：职业交易表 / 补货 / 面板（纯数据）
__MCF_SCOPE.SID.Load("config/villagers.lua")
-- 村民分段部件索引（贴图 / 特效 / 长度 / 层深）：villager_skin.lua 装配皮肤的唯一数据源，
-- 漏载这张表会让村民皮肤装配失败、整批回落到默认模型
__MCF_SCOPE.SID.Load("config/villager_parts.lua")
-- 怪物数值表（僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵）：身高 / 血量 / 索敌 / 引信 / 掉落。
-- 必须在 scripts/mobs/monsters.lua 之前载入 —— 那边注册实体时按 id 现查这张表
__MCF_SCOPE.SID.Load("config/monsters.lua")
-- 黑夜机制参数（昼夜时长 / 黑幕透明度 / 调试光半径）
__MCF_SCOPE.SID.Load("config/night.lua")
-- 自然刷新权重（昼夜 / 血月筑城）
__MCF_SCOPE.SID.Load("config/mob_spawn.lua")
__MCF_SCOPE.SID.Load("config/golem.lua")
__MCF_SCOPE.SID.Load("config/melon_pumpkin.lua")
-- 逻辑层：单向依赖，越靠前越底层
__MCF_SCOPE.SID.Load("scripts/utils.lua")  -- 通用工具（无业务依赖）
__MCF_SCOPE.SID.Load("scripts/rand_pool.lua")  -- 共享随机池（重进安全的中期随机源，Load 时抽满存 data）
__MCF_SCOPE.SID.Load("scripts/dim/registry.lua")  -- 维度注册表：索引分配与 data 物化（不依赖网格）
__MCF_SCOPE.SID.Load("scripts/dim/policy.lua")  -- 维度启用策略：模式禁用 / 手动禁用（不写 data）
-- 兼容层：mode / vote / api 等 12 个文件里按"全局 Util"写日志与取数，
-- 但它们本身没有 local Util，取值恒为 nil —— 结果是这些文件的 LogBoth 全部静默：
-- "hunger prepared" / "detail vote settled" / "chests seeded"，
-- 排查饥饿游戏（缩圈不掉血、箱子内容异常）时完全没有线索。
-- 这里补一个全局别名，指向同一个表（不会产生两份数据）。
-- 用 type 判断兜底，避免覆盖其它模组已经设过的全局。
if type(Util) ~= "table" and type(Grid.Utils) == "table" then
    Util = Grid.Utils
end
-- 注册器：物品 / 方块 / 配方 / 效果回调的唯一登记口。必须早于 blocks 与 items，
-- 它们载入时会往注册器上 AddSink。重复 dofile 会清空已登记内容，故加 guard。
if MCFRegistry == nil then
    __MCF_SCOPE.SID.Load("modules/registry/script.lua")
end
__MCF_SCOPE.SID.Load("scripts/dynamicui.lua")  -- DynamicUI 封装（依赖工坊模组 3806137280）
__MCF_SCOPE.SID.Load("scripts/vote/vote.lua")  -- 第一轮：模式投票（3 选 1）
__MCF_SCOPE.SID.Load("scripts/vote/detail.lua")  -- 第二轮：详情投票（多组同屏，一次结算）
__MCF_SCOPE.SID.Load("scripts/vote/protection.lua")  -- 发育保护：应用器 + HUD 倒计时
__MCF_SCOPE.SID.Load("scripts/vote/respawn.lua")  -- 复活时间：应用器 + 自愈重推
__MCF_SCOPE.SID.Load("scripts/vote/deathdrop.lua")  -- 死亡掉落：应用器 + 自愈重推
-- 空间遮罩：详情投票项（生存对抗）+ 饥饿游戏强制关闭。必须早于 blocks/mask.lua
-- 之外的所有调用点也没关系 —— 它内部对 Blocks.Mask / Grid.Mode 全部 type 兜底。
__MCF_SCOPE.SID.Load("scripts/vote/maskvote.lua")  -- 空间遮罩：应用器 + 模式硬规则
-- 连锁破坏：详情投票项（生存对抗）的应用器 + 读取口（需求 2026-11-22）。
-- 内部对 Grid.Mode / Util 全部 type 兜底，装载顺序不敏感；早于 input.lua 装载，
-- 保证本机触发端与共同结算端都能读到 Grid.ChainVote.Mode()。
__MCF_SCOPE.SID.Load("scripts/vote/chainvote.lua")  -- 连锁破坏：应用器（写 data.mcfChainMine）
__MCF_SCOPE.SID.Load("scripts/vote/preset.lua")  -- 跳过投票预设：调试用一键落地整套取值
__MCF_SCOPE.SID.Load("scripts/grid.lua")  -- 网格几何：坐标换算
__MCF_SCOPE.SID.Load("scripts/items_bridge.lua")  -- 方块 -> 物品发送队列
__MCF_SCOPE.SID.Load("scripts/block_sync.lua")  -- 玩家挖/放方块的跨端同步
__MCF_SCOPE.SID.Load("scripts/cells.lua")  -- 格子占用表
__MCF_SCOPE.SID.Load("scripts/lines.lua")  -- 画线底层（SpawnLine / 视野 / 抽稀）
__MCF_SCOPE.SID.Load("scripts/blocks/registry.lua")  -- 方块类型登记（草块 / 土块）+ 音效分组
__MCF_SCOPE.SID.Load("scripts/sound.lua")  -- 音效系统：3D SpawnEffect 播放 / 方块类型表 / 人物事件计时
__MCF_SCOPE.SID.Load("scripts/blocks/sound.lua")  -- 兼容层：旧 Blocks.Sound 接口转到音效系统
__MCF_SCOPE.SID.Load("scripts/bedwars/sound.lua")  -- 经验音效：与羊毛同一套 C.World / S.PlayAt 通路
__MCF_SCOPE.SID.Load("scripts/blocks/map.lua")  -- 格子上的方块数据
__MCF_SCOPE.SID.Load("scripts/blocks/bed.lua")  -- 双格床：一件物品铺床头 + 床尾，拆一半带走一半
__MCF_SCOPE.SID.Load("scripts/blocks/bed_spawn.lua")  -- 临时复活点：右键床登记，死亡后优先在床面复活
__MCF_SCOPE.SID.Load("scripts/blocks/render.lua")  -- 方块贴图渲染（按视野增量建控件）
__MCF_SCOPE.SID.Load("scripts/blocks/mask.lua")  -- 闭合空间遮罩：围死的空间用假方块盖住
__MCF_SCOPE.SID.Load("scripts/blocks/mask_draw.lua")  -- 遮罩绘制层（渲染被交接给模块后自己建控件画）
__MCF_SCOPE.SID.Load("scripts/blocks/mining.lua")  -- 挖掘（调试版：按住左键持续挖）
-- 连锁破坏：BFS 收集 + 共同结算（需求 2026-11-22）。只在调用时引用 Grid.Actions /
-- Grid.Sound / 人物模块，装载顺序不敏感；但必须晚于 config/blocks.lua（ChainMine 数值表）。
__MCF_SCOPE.SID.Load("scripts/blocks/chain_mine.lua")  -- 连锁破坏（Blocks.Chain）
__MCF_SCOPE.SID.Load("scripts/blocks/chest_break.lua")  -- 箱子被破坏时吐出内容物（跨模组取件 + 本地生成掉落）
__MCF_SCOPE.SID.Load("scripts/blocks/bucket.lua")  -- 桶：对水/岩浆右键收集与倾倒
__MCF_SCOPE.SID.Load("scripts/items/milk.lua")  -- 奶桶：空桶右键牛 / 饮用清空全部 BUFF
__MCF_SCOPE.SID.Load("scripts/blocks/bottle.lua")  -- 玻璃瓶：对水方块右键装水成水瓶
__MCF_SCOPE.SID.Load("scripts/blocks/fluid.lua")  -- 液体流动模拟（MC 式扩散/断源消退）
__MCF_SCOPE.SID.Load("scripts/blocks/gravity.lua")  -- 沙子 / 铁砧下落（主机权威 + 落地结算）
__MCF_SCOPE.SID.Load("scripts/selection.lua")  -- 鼠标方块选框（黑色 / 彩色切换）
-- 快捷键绑定真源：必须在所有读按键的脚本（selection / debugdump / input）之前装载。
-- 它只提供"这个键是不是某个动作"和修饰键状态，不改任何游戏数据。
__MCF_SCOPE.SID.Load("scripts/keybinds.lua")  -- 可改键的绑定表 + 修饰键状态
__MCF_SCOPE.SID.Load("scripts/blocks_bridge.lua")  -- 给模块模组 _mcf_blocks 供数据（MCF_CallScript 入口）
__MCF_SCOPE.SID.Load("scripts/biome_bridge.lua")  -- 给群系模组 _mcf_biomes 供草皮表 / 群系注册
__MCF_SCOPE.SID.Load("scripts/ore/registry.lua")  -- 矿物类型登记（16 种矿）
__MCF_SCOPE.SID.Load("scripts/ore/generate.lua")  -- 按地表草块生成矿脉（确定性哈希）
__MCF_SCOPE.SID.Load("scripts/ore/xray.lua")  -- 矿物透视（三种模式）
__MCF_SCOPE.SID.Load("scripts/msf/bridge.lua")  -- _MSF 设置框架接入（透视 / 下界岩浆剔除）
__MCF_SCOPE.SID.Load("scripts/structure/01_spec.lua")  -- 结构规格校验（字符画 + 占位符调色板）
__MCF_SCOPE.SID.Load("scripts/structure/02_registry.lua")  -- 结构注册表
__MCF_SCOPE.SID.Load("scripts/structure/03_stamp.lua")  -- 结构展开器（纯坐标换算，不读写世界）
__MCF_SCOPE.SID.Load("scripts/structure/04_place.lua")  -- 结构放置（边界裁剪 / 占位检查 / 写通道）
__MCF_SCOPE.SID.Load("scripts/structure/05_inject.lua")  -- 维度结构注入（生成收尾按确定性落点写地形）
__MCF_SCOPE.SID.Load("scripts/blueprint/01_spec.lua")  -- 蓝图规格校验（字符画 + 调色板 + 填充区）
__MCF_SCOPE.SID.Load("scripts/blueprint/02_registry.lua")  -- 蓝图定义登记与 data 物化
__MCF_SCOPE.SID.Load("scripts/blueprint/03_match.lua")  -- 图案检测 / 写格 / 编辑记账
__MCF_SCOPE.SID.Load("scripts/blueprint/04_active.lua")  -- 激活记录 / 碰撞隐藏 / 写钩子
__MCF_SCOPE.SID.Load("scripts/blueprint/05_portal.lua")  -- 配对门生成与共享传送事件
__MCF_SCOPE.SID.Load("scripts/dim/generate.lua")  -- 声明式维度地形生成器
__MCF_SCOPE.SID.Load("scripts/dim/switch.lua")  -- 维度切换：共享记录落地 + 本机视图切换
__MCF_SCOPE.SID.Load("scripts/dim/init.lua")  -- 维度地形按需初始化：会话 + 进度文本 + 完成后传送
__MCF_SCOPE.SID.Load("scripts/dim/observer.lua")  -- 旁观者本机维度视图：校验 / 切换 / 面板
__MCF_SCOPE.SID.Load("scripts/terrain/sample.lua")  -- 一次地形取样 + 按地形铺方块
__MCF_SCOPE.SID.Load("scripts/terrain/source.lua")  -- 缓存原版地面段 / 波形造地形 / 空岛（投票用）
-- 模式层：必须在 terrain/source 之后（要调 Activate + 空岛布局），
-- 在 api / rules 之前（它们都要读 Grid.Mode.Current()）。
__MCF_SCOPE.SID.Load("scripts/mode/mode.lua")  -- 模式调度：地形风格 / 快速发育 / 敌我判定 / 胜方
__MCF_SCOPE.SID.Load("scripts/mode/hunger.lua")  -- 饥饿游戏：收缩区 + 8 阵营 + 箱子 + 不可复活
-- 生物模块：村民 / 守卫等 NPC 的注册、生成、AI、渲染都走它。
-- 必须早于 scripts/bedwars/villagers.lua 与 mode/bedwars.lua（两者都要用它）。
__MCF_SCOPE.SID.Load("scripts/mobs/mobs.lua")  -- 通用生物（分段角色 + 索敌 + 攻击）
-- 村民合成皮肤：基础层 + 衣服样式层 + 职业叠加层，必须在 mobs 之后（它要读 Skin 注册表）
__MCF_SCOPE.SID.Load("scripts/mobs/villager_skin.lua")
-- 自然村民：实体注册 / 村庄生成 / 固定交易表 / 交易面板（依赖 mobs 的行为表）
__MCF_SCOPE.SID.Load("scripts/mobs/villager.lua")
__MCF_SCOPE.SID.Load("scripts/mobs/villager_trade_ui.lua")
-- 自然刷新权重规则（昼夜 / 血月筑城；动物与怪物共用）
__MCF_SCOPE.SID.Load("scripts/mobs/spawn_rules.lua")
-- 环境动物：鸡 / 猪 / 羊 / 牛的皮肤（MC 侧视部件）、动画、属性与自然生成。
-- 依赖 mobs 的注册表；皮肤注册推迟到物理帧（人物模块的皮肤表装载更晚）。
__MCF_SCOPE.SID.Load("scripts/mobs/animals.lua")
-- 敌对怪物：僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵（皮肤 + 行为 + 自然生成）。
-- 与动物同一个套路：皮肤注册推迟到物理帧（人物模块的皮肤表装载更晚），
-- 武器 / 射弹 / 爆炸模块也必须运行期懒取 —— 它们都排在更后面。
__MCF_SCOPE.SID.Load("scripts/mobs/monsters.lua")
__MCF_SCOPE.SID.Load("scripts/mobs/golem.lua")
__MCF_SCOPE.SID.Load("scripts/mobs/melon_pumpkin.lua")
-- 起床战争子系统：必须在 mode/bedwars.lua 之前装配（BW.Update 要调用它们）。
__MCF_SCOPE.SID.Load("scripts/bedwars/villagers.lua")  -- 2D 村民：世界精灵 + 右键命中
-- 商店目录编译器：必须在 shop.lua 之前装载 —— 装载期就要派生
-- Grid.BedWarsShopConfig.SKUs（04_tooltip 从第 0 帧起会读 grant / price）。
__MCF_SCOPE.SID.Load("scripts/bedwars/shop_catalog.lua")  -- 配置编译 / 物品校验 / 派生 SKUs
__MCF_SCOPE.SID.Load("scripts/bedwars/shop.lua")  -- 购买 UI（主包自建，不依赖 _MCF_world）
__MCF_SCOPE.SID.Load("scripts/bedwars/drops.lua")  -- 岛屿资源掉落发生器（帧号计时器）
__MCF_SCOPE.SID.Load("scripts/bedwars/experience.lua")  -- 经验 / 等级 / 经验条
__MCF_SCOPE.SID.Load("scripts/player/experience_orbs.lua")
__MCF_SCOPE.SID.Load("scripts/player/orb_view.lua")
__MCF_SCOPE.SID.Load("scripts/bedwars/deathexp.lua")  -- 死亡经验：保留 / 一半 / 全部（击中句柄 + 转移给击杀者）
__MCF_SCOPE.SID.Load("scripts/bedwars/return_charge.lua")  -- 回城火药：右键读条 5 秒回主岛
-- 起床战争：持有量上限的定期兜底清扫。
-- 必须在 mode/bedwars.lua 之前装载不了 —— 它反过来读 Grid.BedWars 的上限/间隔函数，
-- 但只在运行期（物理帧）调用，所以装在 mode/bedwars.lua 之后更保险。
__MCF_SCOPE.SID.Load("scripts/bedwars/limits.lua")  -- TNT 超限定期销毁
__MCF_SCOPE.SID.Load("scripts/mode/bedwars.lua")  -- 起床战争：空岛 + 床布点 + 虚空判死
__MCF_SCOPE.SID.Load("scripts/bedwars/traps.lua")  -- 起床战争：基地防御陷阱（村民商店陷阱页）
-- 血月筑城：核心 / 阶段状态机 / 经济商店 / Boss / 寻路 / 僵尸 AI / 方块操作 / 每帧总入口。
-- 必须在 mobs/monsters 之后（运行时懒取 MCFMob / MCFMonsters），在 mode.lua 之后无妨（运行期才调用）。
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/01_core.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/02_state.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/03_economy.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/04_boss.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/05_pathfind.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/06_zombie_ai.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/07_block_ops.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/09_revive_hud.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/10_starter_base.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/08_tick.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/11_shop_ui.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/12_debug.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/13_special_ai.lua")
__MCF_SCOPE.SID.Load("scripts/mode/bloodmoon/14_defense.lua")
__MCF_SCOPE.SID.Load("scripts/terrain/draw.lua")  -- 地形轮廓绘制（顶点 + 地表线）
-- 弓箭射弹系统：注册表 / 对象 / 物理 / 命中 / 绘制 / 结算 / 同步
__MCF_SCOPE.SID.Load("scripts/ranged.lua")
-- 爆炸系统：火焰弹 / TNT 的范围伤害 + 按等级破坏方块 + 连锁点燃。
-- 必须晚于 blocks（读方块抗性）与 mode（读模式开关），早于 input（右键改道要问它）。
__MCF_SCOPE.SID.Load("scripts/explosion.lua")
-- 可投掷物品：末影珍珠 / 火焰弹 / 风弹 / 扔出 TNT 的射弹注册与 item.use 绑定。
-- 必须晚于 ranged（注册箭矢）与 explosion（命中时调 Explode）。
__MCF_SCOPE.SID.Load("scripts/throwables.lua")
-- 钓鱼竿：鱼饵射弹（fishing_bobber）+ 抛竿 / 收回 / 拉拽状态机 + 鱼线绘制。
-- 必须晚于 ranged（注册箭矢，网络序号按装载顺序）与 explosion（读 Rod 配置）。
__MCF_SCOPE.SID.Load("scripts/fishing_rod.lua")
__MCF_SCOPE.SID.Load("scripts/marks.lua")  -- 玩家格子标记 + 标记绘制
__MCF_SCOPE.SID.Load("scripts/draw.lua")  -- 全图网格线
__MCF_SCOPE.SID.Load("scripts/nearby.lua")  -- 鼠标附近渐隐网格线
__MCF_SCOPE.SID.Load("scripts/debugmetrics.lua")  -- 调试指标采集
__MCF_SCOPE.SID.Load("scripts/debug_strings.lua")  -- 调试面板三语文案
__MCF_SCOPE.SID.Load("scripts/hud.lua")  -- 专业调试显示面板
__MCF_SCOPE.SID.Load("scripts/graphics.lua")  -- 画质档位应用（MSF 设置项在 msf/bridge.lua 注册）
__MCF_SCOPE.SID.Load("scripts/hotkeys.lua")  -- 快捷键一览（屏幕按钮 + 面板）
__MCF_SCOPE.SID.Load("scripts/night.lua")  -- 黑夜机制（昼夜黑幕 + 玩家调试光）
__MCF_SCOPE.SID.Load("scripts/probe.lua")  -- 模块模组探测的接收端（_MCF_blocks 用）
__MCF_SCOPE.SID.Load("scripts/load.lua")  -- 开局加载界面（方块生成进度）
__MCF_SCOPE.SID.Load("scripts/debugdump.lua")  -- Ctrl+P：全图方块 ASCII 快照（调试）
__MCF_SCOPE.SID.Load("scripts/input.lua")  -- 输入路由
__MCF_SCOPE.SID.Load("scripts/api.lua")  -- 生命周期 + 对外接口（依赖以上全部）
-- 起床战争跨端事件入口：根全局函数必须在任何 SendScriptEvent 触发前就绪。
__MCF_SCOPE.SID.Load("script/04_bedwars_api.lua")  -- MCF_BW_OpenShop / CloseShop / Buy / AddExp
__MCF_SCOPE.SID.Load("scripts/rules/init.lua")  -- 规则模块（原 _MCF_rules，已并入框架）
-- 模组信息
MCF = {}
MCF.Path = __MCF_SCOPE.SID.ModPath
MCF.Name = "Forts Minecraft Beta"
MCF.Version = "0.9.0"
-- 开局标题：每局只显示一次（依赖 3806137280 的 DynamicUI）
MCF.titleShown = false
MCF.titleTryFrame = nil
MCF.lastFrame = nil
-- 标题文本：优先用当前语言的 mod_title，缺了退回 MCF.Name
function MCF.TitleText()
-- ★ 中文标题走 DUI 宽接口（lang/dui.lua 的真宽串）：ShowTitle 里的
--   MCF_DynamicUI_Show 会自动识别宽串并转 DynamicUI_ShowW。
--   英文 / 俄文环境仍然用原来的 ASCII 标题 + 版本号。
    if type(MCF_DuiTipText) == "function" then
        local wideText, wide = MCF_DuiTipText("mod_title", nil)
        if wide == true then return wideText end
    end
    local name = nil
    if type(MCF_DuiLang) == "function" then
        name = MCF_DuiLang("mod_title", MCF.Name)
    elseif type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        name = MCF_Language.GetOr("mod_title", MCF.Name)
    end
    if type(name) ~= "string" or name == "" then name = MCF.Name end
    return name .. "  v" .. tostring(MCF.Version)
end
-- 调用 DynamicUI 显示标题；目标模组缺失时静默返回 false（不刷日志）
function MCF.ShowTitle()
    if MCF.titleShown then return true end
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local ok, id = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_TITLE_VERSION",
        MCF.TitleText(), 10, Colour(255, 255, 255, 255))
    if ok and type(id) == "number" and id > 0 then
        MCF.titleShown = true
        MCF.ShowBreadHint()
        MCF.ShowSprintHint()
        return true
    end
    return false
end
-- 开局配方提示：随标题一起在 HUD 上显示 10 秒。
-- 文案取自 lang/tips.lua（MCFTips.Chinese / .English 的 bread_hint）。
-- 中文表取出来是宽串：DynamicUI 有专门的宽串入口 MCF_DynamicUI_ShowW，
-- 按种类分派即可，不做有损转换（转 ASCII 中文会变 ?）。
-- 这是临时配方（小麦没做好前的过渡），正式来源上线后删掉这个函数即可。
function __MCF_SCOPE.BreadTextIsWide(text)  -- 判断 tips 表里取出的文案是不是宽串
    if type(text) == "wstring" then return true end
    if type(text) ~= "string" then return false end
-- UTF-16LE 字节串（低字节 ASCII、高字节 0）也算宽：与 api.lua Say 同款判定
    local okL, len = MCF_Invoke(string.len, text)
    if not okL then return true end  -- 窄接口撑不住的就是宽
    local n = tonumber(len) or 0
    if n < 2 or (n % 2) ~= 0 then return false end
    local scan = math.min(n, 64)
    for i = 2, scan, 2 do
        if string.byte(text, i) ~= 0 then return false end
    end
    return true
end
function MCF.ShowBreadHint()  -- HUD 显示面包提示（失败静默，不抢标题的戏）
    local text = nil  -- 文案
    local lang = "English"  -- 当前语言名
    if type(MCF_Language) == "table" then
        lang = tostring(MCF_Language.current or "English")
    end
    if type(MCFTips) == "table" then
        local langTable = MCFTips[lang] or MCFTips.English  -- 当前语言表
        if type(langTable) == "table" then text = langTable.bread_hint end
    end
    if type(text) ~= "string" and type(text) ~= "wstring" then return false end
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local ok, id
    if __MCF_SCOPE.BreadTextIsWide(text) and type(MCF_DynamicUI_ShowW) == "function" then
        ok, id = MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", "MCF_BREAD_HINT",
            text, 10, Colour(255, 230, 150, 255))
    else
        ok, id = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_BREAD_HINT",
            text, 10, Colour(255, 230, 150, 255))
    end
    return ok and type(id) == "number" and id > 0
end
-- 开局快捷键提示：告诉玩家 Alt+B 可以切换奔跑模式（每局一次）
function MCF.ShowSprintHint()
    if MCF.sprintHintShown == true then return true end
    if type(MCF_DuiToast) ~= "function" then return false end
-- 中文 / 俄文环境取 lang/dui.lua 的宽字符词条；英文或缺失词条用英文兜底
    local ok, id = MCF_DuiToast("hint_run_mode_alt_b", "MCF_SPRINT_HINT",
        "Alt+B toggles sprint mode (toggle / hold), F8 opens the hotkey panel",
        10, Colour(180, 220, 255, 255))
    if ok and type(id) == "number" and id > 0 then
        MCF.sprintHintShown = true
        return true
    end
    return false
end
-- 世界是否已能站人（标题只在地形就绪后显示）
function __MCF_SCOPE.McfTitleWorldReady()
    if type(mcf_api_IsWorldReady) ~= "function" then return false end
    local ok, ret = MCF_Invoke(mcf_api_IsWorldReady)
    if not ok or type(ret) ~= "table" then return false end
    return ret.ready == 1 or ret.ready == true
end
-- 对外接口：跨模组只能用 MCF_CallScript 调这里
function mcf_api_CellFromWorld(x, y)
    return Grid.Api.CellFromWorld(x, y)
end
-- 网格坐标 -> 格子中心世界坐标
function mcf_api_WorldFromCell(col, row)
    return Grid.Api.WorldFromCell(col, row)
end
-- 格子是否被占用
function mcf_api_HasCell(col, row)
    return Grid.Api.HasCell(col, row)
end
-- 取格子记录
function mcf_api_GetCell(col, row)
    return Grid.Api.GetCell(col, row)
end
-- 占格
function mcf_api_PutCell(col, row, payload)
    return Grid.Api.PutCell(col, row, payload)
end
-- 释放格
function mcf_api_ReleaseCell(col, row)
    return Grid.Api.ReleaseCell(col, row)
end
-- 网格整体信息（未就绪时返回 ok=false）
function mcf_api_GetGridInfo()
    return Grid.Api.GetInfo()
end
-- 天空方向：+1 = 行号增大是向上，-1 = 行号减小是向上。
-- 下界生长逻辑用它判断“菌长在菌岩上面”和“藤挂在方块下面”。
function mcf_api_GetSkyStep()
    local step = -1
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then step = v end
    end
    return { ok = true, skyStep = step }
end
-- 自然生成倍率（结构 / 水囊 / 岩浆 / 树苗密度）：饥饿游戏按模式配置砍半，其它模式 1
-- 跨模组入口：_MCF_world 的群系结构生成读不到本模组 data，只能问。
function mcf_api_NatureScale()
    local scale = 1
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.NatureScale) == "function" then
        local ok, got = MCF_Invoke(Grid.Mode.NatureScale)
        if ok and tonumber(got) ~= nil then scale = tonumber(got) end
    end
    if scale < 0 then scale = 0 end
    if scale > 1 then scale = 1 end
    return { ok = true, scale = scale }
end
-- 自然结构禁建区：血月筑城把两座（合作 1 座）基地占用的列区间交出去，
-- 群系模组建"自然结构计划"时先把这些段当成已占用，村庄 / 遗迹 / 矿井就不会
-- 压在房子和围墙上（实测 village_house 在 f=49 把 f=40 建好的基地整段顶掉）。
-- 只返回几何（数组 {lo, hi}），不带基地状态：计划阶段基地还没铺。
-- disable = true 时群系模组整局不刷自然结构（BM.StarterBase.NaturalStructures = false 的默认行为），
-- 这是最硬的保险：不管计划 / 落地哪个环节出岔子，基地都不会被压。
function mcf_api_NaturalKeepOut()
    local mode = "survival"
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, got = MCF_Invoke(Grid.Mode.Current)
        if ok and got ~= nil then mode = tostring(got) end
    end
    local ranges = {}
    local disable = false
    if mode == "bloodmoon" and type(Grid) == "table"
        and type(Grid.Bloodmoon) == "table"
        and type(Grid.Bloodmoon.KeepOutRanges) == "function" then
        local margin = 4
        local allowNatural = false
        if type(Grid.Bloodmoon.Config) == "function" then
            local cfgOk, cfg = MCF_Invoke(Grid.Bloodmoon.Config)
            if cfgOk and type(cfg) == "table" and type(cfg.StarterBase) == "table" then
                if cfg.StarterBase.NaturalStructures == true then allowNatural = true end
                local v = tonumber(cfg.StarterBase.NaturalKeepOutMargin)
                if v ~= nil and v >= 0 then margin = math.floor(v) end
            end
        end
        disable = not allowNatural
        local ok, got = MCF_Invoke(Grid.Bloodmoon.KeepOutRanges, margin)
        if ok and type(got) == "table" then ranges = got end
    end
    return { ok = true, mode = mode, disable = disable, count = #ranges, ranges = ranges }
end
-- 地图方块总数上限（0 = 不封顶）：饥饿游戏固定 9000
function mcf_api_MapBlockLimit()
    local limit = 0
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.MapBlockLimit) == "function" then
        local ok, got = MCF_Invoke(Grid.Mode.MapBlockLimit)
        if ok and tonumber(got) ~= nil then limit = math.floor(tonumber(got)) end
    end
    return { ok = true, limit = limit }
end
-- 战局是否已真正开始（开局投票结束、地形铺完）
-- 外部模组做"等开局再动手"的判断用它，别自己数帧。
function mcf_api_IsGameStarted()
    return Grid.Api.IsGameStarted()
end
-- 世界是否已"能站人"：网格已建立 + 地形方块已还原/已生成
function mcf_api_IsWorldReady()
    if type(Grid.Api.IsWorldReady) ~= "function" then
        return { ok = false, ready = 0 }
    end
    local ok, ready = MCF_Invoke(Grid.Api.IsWorldReady)
    if not ok then return { ok = false, ready = 0 } end
    return { ok = true, ready = ready and 1 or 0 }
end
-- 自然结构（村庄 / 房屋 / 矿井 / 遗迹）是否已经铺完。
-- 玩家模块在"检查出生点"之前问它：结构没铺完时地表还在变，
-- 那时算出来的出生点可能落在还没建好的地面上。
function mcf_api_NaturalStructuresDone()
    if type(Grid) ~= "table" or type(Grid.BiomeBridge) ~= "table"
        or type(Grid.BiomeBridge.NaturalDone) ~= "function" then
        return { ok = true, done = 1 }
    end
    local ok, done = MCF_Invoke(Grid.BiomeBridge.NaturalDone)
    if not ok then return { ok = true, done = 1 } end
    return { ok = true, done = (done == false) and 0 or 1 }
end
-- 世界就绪诊断（重进无法操控排查用）：把 IsWorldReady 的三个
-- 内部条件拆开返回，玩家模块在等待环里打日志就能看出卡在哪一环。
-- grid = 网格布局是否建立 / trusted = 方块表是否可信 / blocks = MCF 方块数
function mcf_api_WorldReadyDiag()  -- 返回 { ok=, grid=, trusted=, blocks=, serial= }
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table"
        or type(Grid.Api.IsWorldReady) ~= "function" then
        return { ok = false }
    end
    local okGrid, readyGrid = false, false
    if type(Grid.Grid) == "table" and type(Grid.Grid.IsReady) == "function" then
        okGrid, readyGrid = MCF_Invoke(Grid.Grid.IsReady)
    end
    local blocks = 0
    if type(Blocks) == "table" and type(Blocks.Total) == "function" then
        local okB, n = MCF_Invoke(Blocks.Total)
        if okB then blocks = tonumber(n) or 0 end
    end
    return {
        ok = true,
        grid = (okGrid and readyGrid == true) and 1 or 0,
        trusted = (Grid.Api.worldTrusted == true) and 1 or 0,
        blocks = math.floor(blocks),
        serial = Grid.Api.WorldSerial(),
    }
end
-- 世界序列号：每重开一局 +1。外部缓存在它变化时清空即可。
function mcf_api_GetWorldSerial()
    return Grid.Api.WorldSerial()
end
-- 重进同步闸门（F5，玩家放人用）：open=1 表示"首次重放已收敛 或 握手
-- 已了结（完成 / 放弃）"，玩家模块在这之前不启用人物物理，防止世界
-- 还没补齐时 SolidHeight=0 走出穿透。pending 是还在重试队列里等补的
-- 失败格数（诊断用）。
function mcf_api_WorldSyncGate()
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table" then
        return { ok = false }
    end
    local sync = Grid.BlockSync  -- 方块同步模块（重放 / 重试队列都在这里）
    local settled = (type(sync) == "table" and sync.replaySettled == true)  -- 首次重放已收敛
    local done = (Grid.Api.resyncDone == true)  -- 握手已了结（完成或放弃都算）
    local pending = 0  -- 还在重试队列里等补的格数
    if type(sync) == "table" and type(sync.retryQueue) == "table" then
        pending = #sync.retryQueue
    end
    return {
        ok = true,
        open = (settled or done) and 1 or 0,
        settled = settled and 1 or 0,
        resyncDone = done and 1 or 0,
        pending = pending,
    }
end
-- 当前玩家语言（跨模组查询用）
-- 有的脚本环境里 Language() 在加载期返回 nil，模块自己探不到中文，
-- 它们可以通过 MCF_CallScript 问框架要一个已经确认过的语言名。
-- 返回 { ok = true, data = "Chinese" } 或 { ok = false }
function mcf_api_GetLanguage()
    if MCFLog ~= nil and type(MCFLog.IsChinese) == "function" then
        local ok, isChinese = MCF_Invoke(MCFLog.IsChinese)
        if ok and isChinese == true then return { ok = true, data = "Chinese" } end
    end
-- 日志器还没认出语言时，再看 MCF_Language 的原始探测结果（同样只认中文）
    if MCF_Language ~= nil and type(MCF_Language.rawLanguage) == "string" then
        local raw = string.lower(MCF_Language.rawLanguage)
        if raw ~= "" and (string.find(raw, "chin", 1, true) ~= nil
            or string.find(raw, "zh", 1, true) ~= nil) then
            return { ok = true, data = "Chinese" }
        end
    end
    return { ok = false }
end
-- 语言名（给别的模组用 GetScriptValue 直接读，比函数调用省事）
mcfLangName = mcfLangName
-- 框架把已确认的语言名推给每个模块模组。
__MCF_SCOPE.MCF_LANG_TARGETS = {
    MCF_Target("_mcf_world"),
    MCF_Target("_mcf_actors"),
}
-- 每个目标是否已经推成功过（成功就不再重复推，省掉跨模组序列化开销）
__MCF_SCOPE.MCF_LANG_PUSHED = {}
-- 已经推成功的目标数量
__MCF_SCOPE.mcfLangPushedCount = 0
-- 上一次推的语言名：语言变了（先认错、后来才认出中文）要重新推一遍
__MCF_SCOPE.mcfLangPushedValue = nil
-- 推一次语言给还没收到的模块；返回本次成功推送的数量
function mcf_api_PushLanguage()
    if type(MCF_CallScript) ~= "function" then return 0 end
    local result = mcf_api_GetLanguage()
    if result.ok ~= true then return 0 end
    if __MCF_SCOPE.mcfLangPushedValue ~= result.data then
        __MCF_SCOPE.MCF_LANG_PUSHED = {}
        __MCF_SCOPE.mcfLangPushedCount = 0
        __MCF_SCOPE.mcfLangPushedValue = result.data
    end
    if __MCF_SCOPE.mcfLangPushedCount >= #__MCF_SCOPE.MCF_LANG_TARGETS then return 0 end
    local pushed = 0
    for i = 1, #__MCF_SCOPE.MCF_LANG_TARGETS do
        local target = __MCF_SCOPE.MCF_LANG_TARGETS[i]
        if __MCF_SCOPE.MCF_LANG_PUSHED[target] ~= true then
            local ok, accepted = MCF_Invoke(MCF_CallScript, target, -1,
                "mcf_log_SetLanguage", { result.data }, nil)
            if ok and accepted == true then
                __MCF_SCOPE.MCF_LANG_PUSHED[target] = true
                __MCF_SCOPE.mcfLangPushedCount = __MCF_SCOPE.mcfLangPushedCount + 1
                pushed = pushed + 1
            end
        end
    end
    return pushed
end
-- 认一次语言并更新 mcfLangName；认不出就保持原值
function mcf_api_UpdateLanguageVar()
    if MCFLog ~= nil and MCFLog.ready ~= true
        and type(MCFLog.Refresh) == "function" then
        MCF_Invoke(MCFLog.Refresh)
    end
    local result = mcf_api_GetLanguage()
    if result.ok then mcfLangName = result.data end
-- 顺手把语言推给各模块（它们的环境里往往没有 Language()）
    MCF_Invoke(mcf_api_PushLanguage)
    return mcfLangName
end
-- 当前语言是不是中文（跨模组查询用，省得模块自己写归一化）
-- 返回 { ok = true, data = true | false }
function mcf_api_IsChinese()
    local chinese = false
    if MCFLog ~= nil and type(MCFLog.IsChinese) == "function" then
        local ok, value = MCF_Invoke(MCFLog.IsChinese)
        if ok then chinese = (value == true) end
    end
    return { ok = true, data = chinese }
end
-- 方块系统是否进入“运行期”（地形铺完、改动开始广播）。
-- 外部生长逻辑必须等它：生成期写入不广播，提前长会各端分叉。
function mcf_api_IsBlockRuntime()
    local runtime = (type(Blocks) == "table" and Blocks.logPlacements == true)
    return { ok = true, runtime = runtime }
end
-- 某个维度的地形是否生成完毕（共享状态，各端同帧一致）。
-- 外部生长逻辑用它判断“可以开始读写这个维度的地形了”。
function mcf_api_DimGenDone(dim)
    local d = math.floor(tonumber(dim) or 0)
    local done = false
    if d > 0 and type(Dim) == "table" and type(Dim.Gen) == "table"
        and type(Dim.Gen.Done) == "function" then
        local ok, value = MCF_Invoke(Dim.Gen.Done, d)
        done = ok and value == true
    end
    return { ok = true, done = done }
end
-- 方块名 -> 运行时 id（外部模组生长逻辑用；未注册返回 0）
function mcf_api_GetBlockId(name)
    if type(name) ~= "string" or name == "" then return { ok = false, id = 0 } end
    if type(Blocks) ~= "table" or type(Blocks.IdOf) ~= "function" then
        return { ok = false, id = 0 }
    end
    return { ok = true, id = tonumber(Blocks.IdOf(name)) or 0 }
end
-- 是否已有地形快照（离开战局会存进 data，重进可恢复）
function mcf_api_HasSnapshot()
    return Grid.Api.HasSnapshot()
end
-- 一格上的方块类型名（没有方块返回空串）
function mcf_api_GetBlockAt(col, row)
    return Grid.Api.GetBlockAt(col, row)
end
-- 方块数据版本号：增删方块都会变。外部物理/碰撞缓存用它判断是否要清空。
function mcf_api_GetBlockRevision()
-- 和 Grid.Api 的其它接口一样返回 {ok, data}；MCF_CallScript 两端都能解。
    return { ok = true, data = Blocks.revision or 0 }
end
-- 方块系统的掉落物注册表：掉落物模块启动后用它同步 item -> sprite
function mcf_api_GetBlockDrops()
    local out = {}
    for _, def in ipairs(Blocks.registry) do
        if def.drop ~= nil then
-- 掉落物可能不是方块本身（草方块 -> 泥土）：
-- 贴图和名字必须跟着 item 走，否则掉落物 / 背包会显示草皮。
            local itemDef = Blocks.byName[def.drop.item]
            local itemName = def.drop.item
            out[#out + 1] = {
                item = itemName,
                count = def.drop.count,
-- 只有掉落物本身是方块时才有“对应方块”；煤/铁锭这种物品
-- 不能拿去放置，block 留空（物品系统会退回 item 名）。
                block = (itemDef ~= nil) and itemName or nil,
-- 掉落物不是方块（煤/铁锭/钻石…）时，世界里用物品图标那张图；
-- 还用方块贴图的话，地上会显示成矿石而不是物品。
                sprite = (itemDef ~= nil and itemDef.sprite)
                    or ("MCF_ICON_" .. string.upper(itemName)),
                label = (itemDef ~= nil and itemDef.name) or itemName,
-- 物品栏图标：等距小方块预览（db/sprites.lua 注册）
                blockIcon = "MCF_ICON_" .. string.upper(itemName),
-- 物品对应的方块类型：树苗/草方块/矿石…（放置规则用）
                category = (itemDef ~= nil and itemDef.category) or def.category,
            }
        end
    end
    return { ok = true, data = out }
end
-- 某个方块 / 物品的类型（category）；查不到返回 "block"
function mcf_api_GetBlockCategory(name)
    local def = nil
    if type(name) == "string" and name ~= "" then
        def = Blocks.Find(name)
    end
    if def == nil then return "block" end
    return def.category or "block"
end
function mcf_api_GetDropRevision()
    return { ok = true, data = Blocks.dropRevision or 0 }
end
-- 世界纵轴：+1 = 世界 y 向上。和 _MCF_players 的检测口径一致：
-- 用 WorldToScreen 探一下世界 y 变大会让屏幕 y 变上还是变下。
__MCF_SCOPE.mcf_CachedUpSign = nil
function mcf_api_GetUpSign()
    if __MCF_SCOPE.mcf_CachedUpSign == 1 or __MCF_SCOPE.mcf_CachedUpSign == -1 then
        return __MCF_SCOPE.mcf_CachedUpSign
    end
    if type(WorldToScreen) ~= "function" then return -1 end
    local cell = (Grid.Grid.cellSize and Grid.Grid.cellSize > 0)
        and Grid.Grid.cellSize or 128
    local bx = (Grid.Grid.originX or 0) + cell * 10
    local by = (Grid.Grid.originY or 0) + cell * 10
    local okA, a = MCF_Invoke(WorldToScreen, { x = bx, y = by, z = 0 })
    local okB, b = MCF_Invoke(WorldToScreen, { x = bx, y = by + cell, z = 0 })
    if okA and okB and type(a) == "table" and type(b) == "table" then
        local ay, byy = tonumber(a.y), tonumber(b.y)
        if ay ~= nil and byy ~= nil and math.abs(byy - ay) > 1e-6 then
            __MCF_SCOPE.mcf_CachedUpSign = (byy < ay) and 1 or -1
            return __MCF_SCOPE.mcf_CachedUpSign
        end
    end
    return -1
end
-- 世界某点是否落在方块的碰撞体积里（树苗等 solid=false 不算）
-- 半格方块（床）只看下半格：点在上表面以上就是空的，箭矢 / 掉落物能正常穿过。
function mcf_api_IsSolidWorld(x, y)
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil or row == nil then return false end
    if not Blocks.IsSolid(col, row) then return false end
    local height = Blocks.SolidHeight(col, row)
    if height >= 1 then return true end
    local top = Blocks.SolidTopY(row, height, mcf_api_GetUpSign())
    if top == nil then return true end
    return (top - y) * mcf_api_GetUpSign() >= 0
end
-- 掉落物共同碰撞以实体维度查询地形，预测格和摄像机不参与。
function mcf_api_ItemTerrain(dim, kind, x, y)
    local fn = kind == "solid" and mcf_api_IsSolidWorld or kind == "surface" and mcf_api_SurfaceAtWorld
        or kind == "liquid" and mcf_api_LiquidAtWorld
    if not fn then return nil end
    local previous = Blocks.SetPredictBlind(true)
    local ok, value
    if Blocks.viewDim == dim then ok, value = pcall(fn, x, y, 1)
    else ok, value = pcall(Blocks.WithViewDim, dim, fn, x, y, 1) end
    Blocks.SetPredictBlind(previous)
    if not ok then error(value, 0) end
    return value
end
-- 某个网格格是否参与碰撞（人物物理用；床这类半格方块仍然算实心）
function mcf_api_IsSolidCell(col, row)
    return Blocks.IsSolid(col, row)
end
-- 某个网格格的碰撞体高度（格）：1 = 整格；0.5 = 半格（床）；0 = 不挡人
-- _MCF_players 的碰撞缓存用它，人物物理按高度算支撑面与阻挡体积。
function mcf_api_GetSolidHeightCell(col, row)
    return Blocks.SolidHeight(col, row)
end
-- 世界某点所在格的液体类型："none" / "water" / "lava"（玩家液体物理用）。
-- 液体方块 solid=false 不参与碰撞，但物理/伤害需要知道人泡没泡在里面。
function mcf_api_LiquidAtWorld(x, y)
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil or row == nil then return "none" end
    local t = Blocks.At(col, row)
    if t == 0 then return "none" end
    local def = Blocks.byId[t]
    if def == nil or def.liquid == nil then return "none" end
    return def.liquid
end
-- 攻击视线检查：两端给世界坐标（人物脚底中心），
-- 返回挡路的格子 { col=, row= }；视线通畅返回 nil。
-- 玩家模块挥击时逐个候选目标调用，规则和挖 / 放的视线检查是同一套。
function mcf_api_AttackPathBlocked(fromX, fromY, toX, toY)
    if Blocks.Mining == nil or type(Blocks.Mining.AttackBlocked) ~= "function" then
        return nil
    end
    local c, r = Blocks.Mining.AttackBlocked(fromX, fromY, toX, toY)
    if c == nil or r == nil then return nil end
    return { col = c, row = r }
end
-- 从世界点往下找最近的实心方块顶面（世界 y）；找不到返回 nil
-- maxCells：最多往下找几格
function mcf_api_SurfaceAtWorld(x, y, maxCells)
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil or row == nil then return nil end
    local up = mcf_api_GetUpSign()
    local down = -up
    local limit = math.max(0, math.floor(tonumber(maxCells) or 4))
    for _ = 0, limit do
        if Blocks.IsSolid(col, row) then
-- 半格方块（床）返回真实的床面高度，掉落物落在床上而不是整格顶面
            local top = Blocks.SolidTopY(row, Blocks.SolidHeight(col, row), up)
            if top ~= nil then return top end
        end
        row = row + down
    end
    return nil
end
-- 从世界点往下找"主地形"表面（世界 y）；高空浮空平台不算地面，地下矿洞底板也不算地表。
-- 需求：出生 / 复活点不能落在高空平台上，也不能落进地表下的矿洞里。旧接口
-- mcf_api_SurfaceAtWorld 从地图顶端向下扫，返回**第一个**实心顶面 —— 地图上方有
-- 玩家搭的浮空平台（或树冠）时会先撞上它，人就被复活到高空平台上。
-- 规则：逐格向下扫；遇到实心方块先记下顶面：
--   · 植被（树叶 / 原木 / 树苗）不算地面，整段跳过；
--   · 表面块往下连续 minDepth 格都是实心 → 是地形 / 厚实心结构，返回顶面；
--   · 天然材质（草 / 土 / 岩石 / 矿物 / 沙等）的薄层（1~minDepth-1 格），
--     如果下方紧邻的空腔不超过 maxCaveGap 格、且空腔下面还有实心块（矿洞底板 /
--     更深的岩层）→ 这就是被矿洞削薄的地表皮，返回它的顶面，不再往下钻进洞里；
--   · 其它薄层（高空浮空平台、树冠、木板 / 圆石屋顶等人造方块）整段跳过，继续向下找。
-- 整列都找不到合格地面时退回第一个实心顶面（旧行为），保证总有落点。
-- maxCells：最多往下找几格；minDepth：判定"是地面"所需的最小连续厚度。
function mcf_api_GroundSurfaceAtWorld(x, y, maxCells, minDepth)
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil or row == nil then return nil end
    local up = mcf_api_GetUpSign()
    local down = -up
    local limit = math.max(0, math.floor(tonumber(maxCells) or 4))
    local need = math.max(1, math.floor(tonumber(minDepth) or 3))
    local cell = Grid.Grid.cellSize
    local scanned = 0
    local firstTop = nil
-- 薄地表壳下方紧邻的洞穴竖向空腔上限（格）：普通矿道 / 洞室约 3~8 格高，
-- 超过这个距离的悬空薄层（高空浮空平台、树冠）仍按悬空处理。
    local maxCaveGap = 8
    while scanned <= limit do
        if Blocks.IsSolid(col, row) then
-- 半格方块按真实碰撞面上表面算（床不会被当成整格高的地面）
            local top = Blocks.SolidTopY(row, Blocks.SolidHeight(col, row), up)
            if top == nil then
                top = (up > 0)
                    and (Grid.Grid.originY + (row + 1) * cell)
                    or (Grid.Grid.originY + row * cell)
            end
            if firstTop == nil then firstTop = top end
-- 取顶部方块的定义：区分天然地形 / 植被 / 人造方块
            local topType = Blocks.At(col, row)
            local def = (type(Blocks) == "table" and type(Blocks.byId) == "table")
                and Blocks.byId[topType] or nil
            local cat = (type(def) == "table") and tostring(def.category or "") or ""
            local name = (type(def) == "table") and tostring(def.name or "") or ""
            local veg = (cat == "leaves" or cat == "log" or cat == "sapling")
            local natural = (cat == "grass" or cat == "soil" or cat == "ore"
                or name == "stone" or name == "deepslate" or name == "bedrock"
                or name == "sand" or name == "red_sand" or name == "sandstone"
                or name == "gravel" or name == "clay" or name == "mud"
                or name == "snow" or name == "snow_block" or name == "ice"
                or name == "packed_ice" or name == "end_stone"
                or name == "netherrack" or name == "basalt" or name == "blackstone"
                or name == "obsidian" or name == "magma_block"
                or name:match("_sand$") ~= nil or name:match("_gravel$") ~= nil
                or name:match("_nylium$") ~= nil)
-- 表面块往下连续 need 格都实心且不是植被才算"地面"；树冠 / 树干整段跳过
            local deep = true
            for d = 1, need do
                if not Blocks.IsSolid(col, row + down * d) then
                    deep = false
                    break
                end
            end
            if deep and not veg then return top end
-- 跳过当前整段实心块，再量一下到下一段实心（矿洞底板 / 更深处岩层）之间隔了几格空气
            while scanned <= limit and Blocks.IsSolid(col, row) do
                row = row + down
                scanned = scanned + 1
            end
            local gap = 0
            local probe = row
            while scanned + gap <= limit and not Blocks.IsSolid(col, probe) do
                gap = gap + 1
                probe = probe + down
            end
-- 薄地形壳（例如 1 格草皮 / 泥土下方就是矿洞）：材质天然且下方空腔不深时，
-- 这里就是地表顶面，直接返回，避免继续往下找到矿洞底板把人复活进洞里。
            if natural and gap >= 1 and gap <= maxCaveGap
                and scanned + gap <= limit and Blocks.IsSolid(col, probe) then
                return top
            end
        else
            row = row + down
            scanned = scanned + 1
        end
    end
    return firstTop
end
-- 本局群系种子（生成期由 StepGeneration 持久化进 data.mcfWorld.biomeSeed）。
-- 群系模块在重进 / 中途加入时用它恢复种子 —— 没有它模块会按 0 重摇，
-- 确定性平行模拟（种树 / 凋落 / 草皮蔓延）从此和别的端分叉。
-- 返回普通表 { seed = 数值或 nil }（本模组 mcf_blocks_* 家族同款风格）。
function mcf_api_BiomeSeed()  -- 返回 { seed = 数值或 nil }
    local w = type(data) == "table" and data.mcfWorld or nil
    local n = (type(w) == "table") and tonumber(w.biomeSeed) or nil
    return { seed = n }
end
-- 在格子上放方块（按名字，如 "grass" / "dirt"）
function mcf_api_SetBlock(col, row, blockName)
    return Grid.Api.SetBlock(col, row, blockName)
end
-- 改一格方块并广播（功能方块换外观：熔炉点燃/熄灭）
function mcf_api_SetBlockSync(col, row, blockName)
    return Grid.Api.SetBlockSync(col, row, blockName)
end
-- 已注册的方块类型列表
function mcf_api_GetBlockList()
    return Grid.Api.GetBlockList()
end
-- 开关地形调试描线（顶点叉 / 地表线可分别关）
function mcf_api_SetTerrainDebug(on, vertices, edges)
    return Grid.Api.SetTerrainDebug(on, vertices, edges)
end
-- 读地形调试描线开关状态
function mcf_api_GetTerrainDebug()
    return Grid.Api.GetTerrainDebug()
end
-- 外部模组请求一次 Ctrl+P 地形快照（输入事件被别的模组先接住时兜底）
function mcf_debug_dump()
    if Grid.DebugDump ~= nil and type(Grid.DebugDump.Dump) == "function" then
        return Grid.DebugDump.Dump()
    end
    return false
end
-- 玩家模块每帧把被操控人物的世界坐标送进来：挖掘/放置的距离限制要用
function mcf_api_SetMiningActor(x, y)
    if Blocks.Mining ~= nil and type(Blocks.Mining.SetActorPos) == "function" then
        Blocks.Mining.SetActorPos(x, y)
        return true
    end
    return false
end
function mcf_api_SetHeldBlock(name, tool, tier, ench)
    if Blocks.Mining == nil then return false end
    if type(name) ~= "string" then name = "" end
    Blocks.Mining.heldBlock = name
    local t = nil
    if tool == "pickaxe" or tool == "axe" or tool == "shovel" or tool == "sword"
        or tool == "shears" or tool == "hoe" then
        t = tool
    end
    Blocks.Mining.heldTool = t
    local lv = math.floor(tonumber(tier) or 0)
    if lv < 0 then lv = 0 end
    local maxTier = 6
    if type(Blocks.config) == "table" then
        maxTier = math.floor(tonumber(Blocks.config.MaxTier) or 6)
    end
    if lv > maxTier then lv = maxTier end
    Blocks.Mining.heldTier = lv
-- 手持词条：效率 / 精准采集 / 时运 都从这里取；打包字符串当场解成表。
    local e = ench
    if type(e) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        e = MCF_ENCH.Unpack(e)
    end
    Blocks.Mining.heldEnch = (type(e) == "table") and e or nil
    return true
end
-- 鼠标指着的这一格现在能不能挖：
-- 供玩家模块判断"左键是挖方块还是挥剑"（剑也能挖）。
function mcf_api_CanMineAtMouse()
    if Blocks.Mining == nil or Blocks.Mining.enabled ~= true then return false end
    if type(Blocks.Mining.CanBreakAt) ~= "function" then return false end
    local col, row = GridGrid.MouseCell()
    if col == nil or row == nil then return false end
    local ok = Blocks.Mining.CanBreakAt(col, row)
    return ok == true
end
-- 鼠标指着的那一格是什么方块（"" = 空气 / 不在可挖掘范围 / 挖掘系统未启用）：
-- 玩家模块用它区分“左键点方块 = 挖”与“左键点空气 = 攻击”。
-- 和 mcf_api_CanMineAtMouse 的区别：这里只判断“有没有方块”，
-- 不判断距离 / 视线 / 能否掉落；点不到的超远方块也返回名字，
-- 这样剑不会因为“方块太远”而误判成攻击。
function mcf_api_BlockAtMouse()
    if Blocks.Mining == nil or Blocks.Mining.enabled ~= true then return "" end
    if type(GridGrid) ~= "table" or type(GridGrid.MouseCell) ~= "function" then return "" end
    local okCell, col, row = MCF_Invoke(GridGrid.MouseCell)
    if not okCell or col == nil or row == nil then return "" end
    if type(Blocks.TypeAt) ~= "function" or type(Blocks.Get) ~= "function" then return "" end
    local blockType = Blocks.TypeAt(col, row)
    if blockType == nil or blockType == 0 then return "" end
    local def = Blocks.Get(blockType)
    if type(def) ~= "table" then return "" end
    return def.name or ""
end
