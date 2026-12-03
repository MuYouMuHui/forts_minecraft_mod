-- grid/config.lua —— 网格配置
-- 网格是全框架唯一的定位坐标系基座：物体生成 / 建造 / 摧毁 /
-- Pawn 高度 / Pawn 物理 全部基于网格。
-- 每个配置值配中文 + 英文注释，块之间空行。
Grid = Grid or {}
Grid.config = Grid.config or {}
-- 单格边长（世界单位 = Forts 像素）/ cell edge in world units
Grid.config.CellSize = 128
-- 网格边长上限（格数）。0 = 不封顶，铺满整张地图。
-- 上限过大时网格会被截断在地图左下角，缩小视角后鼠标落到未铺区域 → 附近网格一条都不画。
-- grid side cap in cells; 0 = no cap, cover the whole map
Grid.config.Side = 0
-- 原点模式：world = 以地图左下角为原点，center = 以地图中心为原点
-- origin mode: world uses the map corner, center uses the map centre
Grid.config.OriginMode = "world"
-- Load 时地图范围可能还没就绪，按这个间隔重试建网格（物理帧）
-- retry interval for the lazy grid build
Grid.config.BuildRetryInterval = 25
-- 重试次数上限，0 = 一直重试不放弃（推荐）
-- build retry limit; 0 = retry forever (recommended)
Grid.config.BuildRetryLimit = 0
-- 日志开关（false = 只打印 Error: 开头的错误，正常信息全部静音）
-- logging on; when false only Error: messages are printed
Grid.config.LogEnabled = true
-- 详细日志开关（每帧刷屏，默认关）/ verbose logging
Grid.config.LogVerbose = false
-- 日志上屏分级（log.lua 的 SCREEN_PREFIX 白名单）
-- "key" = 只有关键信息上屏，其余写 Log.txt（默认）
-- "all" = 全部上屏，排查同步 / 生成问题时用
-- "file" = 全部只写 Log.txt，控制台一行都不输出
-- where log lines go: "key" = whitelist to console, "all" = everything, "file" = file only
Grid.config.LogScreenMode = "key"
-- 日志缓存容量（条）：多人游戏下日志先进缓存表，满这个数或到周期帧数整批输出
-- log cache capacity (lines) in multiplayer
Grid.config.LogCacheSize = 50
-- 日志缓存周期（物理帧）：25 帧 = 1 秒，200 帧 = 8 秒
-- log cache flush interval in physics frames
Grid.config.LogCacheFrames = 200
-- 多人游戏日志缓存开关（false = 每条日志立即写出）
-- enable buffered logging in multiplayer
Grid.config.LogCacheMultiplayer = true
-- 绘制总开关
Grid.config.DrawEnabled = true
-- 全图网格线（铺满整个可视区域）
-- 是否画全图网格线 / draw grid lines across the whole view
Grid.config.Visualize = false
-- 每帧线条硬上限（保命上限）。超了按抽稀降级，不会只画一半
-- hard cap of lines per frame
Grid.config.VisualizeMaxLines = 4000
-- 视野裁剪时向外多留几格，避免镜头边缘看起来少画一块
-- extra cells kept outside the view before culling
Grid.config.VisualizeCullPadding = 1
-- 是否自动抽稀：线数超预算时自动加大步长，保证整个视野都画满
-- auto-thin the lines when over budget (draw all, just sparser)
Grid.config.VisualizeAutoSkip = true
-- 抽稀步长上限（1 = 不抽稀）/ maximum thinning step
Grid.config.VisualizeMaxSkip = 8
-- 每条线的存活时长（秒）。必须明显大于一帧，否则画完就被回收
-- line lifetime in seconds; must be well above one frame
Grid.config.VisualizeDuration = 0.25
-- 网格线的世界 Z。官方文档：z <= -100 才画在地形之上
-- world Z; the API doc says z <= -100 draws over terrain
Grid.config.VisualizeZ = -200
-- 网格线颜色（0~255 字节值）/ line colour in bytes
Grid.config.VisualizeColour = { r = 0, g = 200, b = 255, a = 170 }
-- 鼠标附近网格线（以鼠标为中心、越远越淡）
-- 是否画鼠标附近网格线 / draw grid lines around the mouse
Grid.config.NearbyEnabled = true
-- 半径是否按"格数"算（true = 用 NearbyRadiusCells）
-- radius measured in cells
Grid.config.NearbyRadiusInCells = true
-- 半径（格）。4 = 鼠标周围 9x9 格先方形粗筛，再按真实距离裁成圆形
-- radius in cells
Grid.config.NearbyRadiusCells = 2
-- 半径（世界单位）。仅 NearbyRadiusInCells = false 时生效
-- radius in world units
Grid.config.NearbyRadius = 1600
-- 衰减指数：越大远处掉得越快（1 = 线性，2 = 光晕感）
-- fade curve exponent
Grid.config.NearbyFadePower = 2
-- 衰减曲线调节：1 = 不调节，>1 边缘更早透明
-- fade curve gamma adjust
Grid.config.NearbyFadeGamma = 1
-- 鼠标正下方那条线的额外加亮（0~1，0 = 不加亮）
-- extra alpha for the line right under the mouse
Grid.config.NearbyCentreBoost = 1
-- 最低可见度（0~1），避免外圈线突然消失
-- minimum alpha ratio kept at the edge
Grid.config.NearbyMinAlpha = 0
-- 到达最低可见度后停止继续变淡（true = 外圈维持统一淡色）
-- clamp the fade at the minimum instead of fading to zero
Grid.config.NearbyClampFade = false
-- 附近网格线颜色（0~255）/ nearby line colour in bytes
Grid.config.NearbyColour = { r = 120, g = 255, b = 160, a = 220 }
-- 透明度量化档数（配颜色缓存，避免每帧构造上千个 Colour）
-- quantised alpha steps (colour cache size)
Grid.config.NearbyAlphaSteps = 16
-- 附近网格线每帧线条上限 / hard cap of nearby lines per frame
Grid.config.NearbyMaxLines = 4000
-- 是否自动抽稀 / auto-thin the nearby lines when over budget
Grid.config.NearbyAutoSkip = true
-- 抽稀步长上限 / maximum thinning step
Grid.config.NearbyMaxSkip = 8
-- 附近网格线的世界 Z / world Z of nearby lines
Grid.config.NearbyZ = -200
-- 每条线的存活时长（秒）/ line lifetime in seconds
Grid.config.NearbyDuration = 0.25
-- 每条线切成几段来算渐隐（越多越平滑，也越费线）
-- how many pieces each line is split into for the fade
Grid.config.NearbySegments = 6
-- 隔几帧重画一次（1 = 每帧）。鼠标不动时画面不变，隔帧能省一半开销
-- redraw every N frames
Grid.config.NearbyUpdateEvery = 1
-- 鼠标所在格的高亮框（4 条线描边）/ highlight the cell under the mouse
Grid.config.NearbyHighlightCell = true
-- 高亮框颜色（0~255）/ highlight colour in bytes
Grid.config.NearbyHighlightColour = { r = 255, g = 255, b = 0, a = 255 }
-- 方块选中框（鼠标指向可挖方块时的描边）
-- 和上面的 NearbyHighlightCell 不是一回事：
-- · NearbyHighlightCell：鼠标格高亮，不管有没有方块、不管距离；
-- · 这里：只有鼠标下面真的有一块可挖的方块、并且在挖掘距离内才画，
-- 默认彩色（选区模式默认开启），Ctrl+R 在彩色 / 黑色之间切；
-- 玩家切过的值会记进 data.mcfSelection.mode，随存档保存 / 恢复
-- （见 scripts/selection.lua 的 ModeFromData / S.SaveMode）。
-- 总开关 / master switch
Grid.config.SelectionEnabled = true
-- 切换键（配合 Ctrl）/ toggle key, used with Ctrl
Grid.config.SelectionKey = "r"
-- 开局默认模式：1 = 黑色，2 = 彩色（选区模式默认开启）
Grid.config.SelectionMode = 2
-- 选框的世界 Z：要盖在方块(-210)/裂纹(-205)/网格线(-200) 上面
Grid.config.SelectionZ = -195
-- 彩色模式色相流动速度（越大转得越快）
Grid.config.SelectionCycleSpeed = 0.18
-- 格子标记（玩家点选）
-- 左键在鼠标所在格打标记，再点一次取消；右键取消。
-- 地形取样和方块已经拆到 terrain/ 与 blocks/ 两个模块，这里只管玩家标记。
-- 是否画标记 / draw cell marks
Grid.config.MarkEnabled = true
-- 每帧标记线硬上限（一个方框 4 条线）/ hard cap of mark lines per frame
Grid.config.MarkMaxLines = 6000
-- 标记线存活时长（秒）/ mark line lifetime in seconds
Grid.config.MarkDuration = 0.25
-- 标记线世界 Z（z <= -100 才画在地形之上）/ world Z of mark lines
Grid.config.MarkZ = -200
-- 玩家标记颜色（左键点选）/ player mark colour
Grid.config.MarkUserColour = { r = 255, g = 60, b = 60, a = 240 }
-- 玩家标记方框占格子的比例（1 = 铺满整格）/ player box size ratio
Grid.config.MarkUserScale = 0.92
-- 按键（引擎 OnKey 给出的字符串，纯 ASCII）
-- 左键 / left mouse button
Grid.config.SpritePlaceKey = "mouse left"
-- 右键 / right mouse button
Grid.config.SpriteRemoveKey = "mouse right"
-- 显示 / 隐藏全图网格线 / toggle whole-map grid lines
Grid.config.ToggleLinesKey = "g"
-- 显示 / 隐藏鼠标附近网格线 / toggle mouse-nearby grid lines
-- 原来在 n，n 让给矿物透视三模式循环了
Grid.config.ToggleNearbyKey = "j"
-- 显示 / 隐藏读数面板（调试信息面板，默认隐藏；可被面板改键覆盖）
-- ★ 默认键 Ctrl+F：原来的 Alt+D 在"按住 Ctrl 调调试"时与 Ctrl+D
--   （control_framework 的"切换到后一个操控对象"）撞车，用户要求改到 Ctrl+F。
--   旧存档里如果恰好存的是 alt+d / ctrl+d，keybinds 载入时会把那条清掉用新默认。
Grid.config.ToggleHudKey = "ctrl+f"
-- 调试快捷键（Alt+E 加经验 / Ctrl+W 胜利检查 / Alt+O 旁观面板 等）的放行口径。
--   "auto"   = 按引擎玩法模式判定（默认，保持现状）：
--              Skirmish / Sandbox 放行；Multiplayer 需要加载 #Debug 解锁模组
--              （工坊 3776674378）才放行；其余模式一律不放行。
--   "always" = 一律放行（自己调试用：没装 #Debug 也可以按 Alt+E）。
--   "never"  = 一律不放行（发布前收紧用）。
-- 判定实现在 script/02_world_api.lua 的 McfDebugKeysAllowed()。
Grid.config.DebugKeys = "auto"
-- 显示 / 隐藏地形轮廓线 / toggle terrain outline
Grid.config.ToggleTerrainDrawKey = "o"
-- 读数面板
-- 是否显示读数面板（默认隐藏，Alt+D 开关）/ panel hidden by default, Alt+D toggles
Grid.config.HudShow = false
-- 读数面板左上角（屏幕像素）/ panel top-left in screen pixels
Grid.config.HudX = 8
-- 读数面板纵向位置（屏幕像素）/ panel vertical position
Grid.config.HudY = 8
-- 读数面板控件名（控件名全局唯一）/ control name
Grid.config.HudControlName = "mcf_grid_hud"
-- 读数面板样式（取 styles.lua 的样式名）/ control style
Grid.config.HudStyle = "Readout"
-- 读数面板行高 / 最多行数（每行一个文本控件）/ multi-line readout layout
Grid.config.HudLineHeight = 13
Grid.config.HudMaxLines = 14
-- 维度方块统计最多占几行（超出时合并成 "... 还有 N 个维度"）
-- max rows used by the per-dimension block counts
Grid.config.HudDimRows = 4
-- 读数面板是否显示全套诊断项（deep / terrain / ore / split / @cell 格宽）
-- false = 精简（只留 地图尺寸 / 鼠标格 / 方块数 / 描线数 + 有意义的开关状态）
-- true = 排查问题时的完整诊断行
-- show every diagnostic field in the read-out panel
Grid.config.HudVerbose = false
-- 热键按钮 / hotkey button
-- 快捷键一览面板的键盘开关（F8 = 开 / 关，省得去点屏幕按钮）
-- keyboard toggle for the hotkey panel
Grid.config.HotkeysToggleKey = "f8"
-- 热键按钮相对读数面板底部的额外下移量（屏幕像素）
-- 按钮现在自动贴在多行读数面板下面，这个值通常保持 0
-- extra downward offset (screen pixels); the button already follows the panel
Grid.config.HotkeysButtonOffsetY = 0
-- 开局加载界面 + 分帧生成
-- 是否显示开局加载界面 / show the loading screen
Grid.config.LoadScreen = true
-- 界面布局（位置 / 字号 / 进度条尺寸）全部在 scripts/LoadUIConfig.lua
-- layout lives in scripts/LoadUIConfig.lua
-- 加载界面由引擎 OnUpdate（显示帧）驱动，每个显示帧重画一次进度。
-- 生成完成后自动关闭加载界面的帧数（50 ≈ 2 秒）
-- auto hide the loading screen this many frames after finishing
Grid.config.LoadAutoHideFrames = 50
-- 加载界面最长存活帧数（6000 物理帧 ≈ 4 分钟）
-- 大地图 + 开局投票 + 分帧铺方块，30 秒不够，容易被兜底关掉
-- hard timeout of the loading screen in physics frames
Grid.config.LoadTimeoutFrames = 6000
-- 分帧生成预算：每个物理帧铺几列方块 / 生成几个矿物种子
-- 6 列/帧：1000 列的地图约 170 帧（7 秒）铺完，加载条 10 帧刷新一屏能看到数字在动；
-- 调大=更快但每帧更重，调小=更平滑但开局长。
-- per-frame budgets of the chunked generation
Grid.config.FillColumnsPerFrame = 6
Grid.config.OreSeedsPerFrame = 8
-- 分帧铺方块总开关：Forts 的 Lua 没有 coroutine，
-- 关掉就会退回"一帧铺完"，加载条只会在 0% 和 100% 之间跳。
-- stepped terrain fill (no coroutine in Forts' Lua sandbox)
Grid.config.StepGeneration = true
