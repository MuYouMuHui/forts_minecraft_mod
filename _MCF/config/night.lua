-- config/night.lua —— 黑夜机制参数（纯数据）
-- 24 小时昼夜循环：每秒推进 3 分钟游戏时间（25 帧/秒，60 分钟 = 1 小时 = 500 帧 = 20 秒）；
-- 一整天 24×20 秒 = 480 秒（8 分钟）。
-- 黑幕由 _MCF_world 方块模块随视野分块同帧渲染；HUD 在屏幕层不受影响。
Grid = Grid or {}
Grid.config = Grid.config or {}
Grid.config.Night = {
    Enabled = true,          -- 总开关：false = 完全关闭黑夜与黑幕 / master switch
    -- 禁用黑夜与光照系统的维度（维度 key -> true）：不画黑幕、不传播方块光、不启用矿洞加深
    DisabledDims = {
        nether = true,
    },
    -- 不盖夜晚黑幕与矿洞加深层的模式（模式 id -> true）：临时调试关闭黑幕用，恢复改成 false
    MaskDisabledModes = {
        bloodmoon = false,
    },
    HoursPerDay = 24,        -- 一天的小时数 / hours per day
    HourFrames = 500,         -- 1 小时时长（帧）：25 帧=1 秒=3 游戏分钟，500 帧=20 秒 / frames per hour
    StartHour = 8,           -- 锚点时刻显示的小时（0-23）：开局从 08:00 开始 / hour at anchor frame
    Alpha = 205,             -- 新月深夜黑幕透明度上限（0-255）/ max darkness alpha
    LayerZ = -215,           -- 黑幕世界层深度：世界层控件 z 数值越小越靠前，需小于方块(-210)与密闭遮罩(-206) / world layer z
    Sprite = "MCF_GRID_TEX", -- 黑色图层用的纯白贴图（乘黑色 = 纯黑）/ white sprite for black rects
    BloodMaskTint = { 0, 0, 0 }, -- 血月阶段的夜间黑幕色调（RGB 0-255）：0,0,0 = 纯黑遮罩 / bloodmoon mask tint
    BloodSkyTop = 0.44,      -- 血月红色夜空占视野顶部的比例：此线以上不盖黑幕，露出红天 / red sky band from view top
    LightRadiusCells = 2,    -- 调试光半径（格）：2 = 以玩家所在格为中心 5x5 格 / debug light radius in cells
    MaxLights = 8,           -- 同时参与镂空的最多调试光数量（性能上限）/ max lights rendered
    -- 血月夜晚玩家随身光：走方块光照传播，墙体和实心方块挡光
    BloodmoonPlayerLight = {
        Enabled = true,      -- 开关 / switch
        Level = 100,         -- 基础亮度（0-255，按 BlockLight.Falloff 衰减）/ base level
        PerVision = 40,      -- 夜灯每级 vision_radius 增加的亮度 / level per vision point
        MaxPlayers = 8,      -- 最多参与的玩家数 / max players
        HeadOffset = 1.65,   -- 光源取头部所在格：脚底向上偏移格数 / head offset in cells
    },
    MaxRects = 256,          -- 黑色矩形控件池上限（基础层 + 矿洞加深层共用）/ max black rects pool
    TileCells = 64,          -- 黑幕单块最大边长（格）：默认 64 格 = 8192 世界单位，越大黑幕控件越少，可按实测调整
    WorldMarginCells = 8,    -- 调试光裁剪用的世界框在网格四周外扩格数 / world bound margin cells
    ToastSeconds = 2,        -- 调试提示停留秒数 / toast duration in seconds
    -- 24 小时关键帧：hour 0-24 之间线性插值；sky 是肉眼可见天空色（0-255），darkness 0-1 控制黑幕浓度
    Keyframes = {
        { hour = 0,  sky = { 6, 10, 32 },     darkness = 1.00 },
        { hour = 4,  sky = { 6, 10, 32 },     darkness = 1.00 },
        { hour = 5,  sky = { 44, 52, 104 },   darkness = 0.86 },
        { hour = 6,  sky = { 255, 150, 90 },  darkness = 0.35 },
        { hour = 7,  sky = { 120, 167, 255 }, darkness = 0.00 },
        { hour = 17, sky = { 120, 167, 255 }, darkness = 0.00 },
        { hour = 18, sky = { 255, 122, 62 },  darkness = 0.35 },
        { hour = 19, sky = { 88, 54, 98 },    darkness = 0.80 },
        { hour = 20, sky = { 6, 10, 32 },     darkness = 1.00 },
        { hour = 24, sky = { 6, 10, 32 },     darkness = 1.00 },
    },
    -- 月亮圆缺：每天按游戏日确定性随机 0-7 相；满月更亮（黑幕更淡），新月最黑
    Moon = {
        Phases = 8,              -- 月相数（0 新月 / 4 满月）/ phase count
        MinAlphaScale = 0.60,    -- 满月时深夜黑幕透明度倍率 / full moon alpha scale
        MaxAlphaScale = 1.00,    -- 新月时深夜黑幕透明度倍率 / new moon alpha scale
    },
    -- 矿洞（主世界岩层范围内，白天也生效）：岩层顶格往下逐格变暗；岩石背景由 _MCF_world 按同一范围绘制
    Cave = {
        Enabled = true,          -- 矿洞黑暗总开关 / cave darkness switch
        Alpha = 200,             -- 岩层深处的黑幕透明度：白天与满月夜相同，也是递增比例的基准 / deep alpha by day
        NightAlpha = 240,        -- 新月深夜岩层深处的黑幕透明度 / deep alpha on new-moon night
        Step = 30,               -- 从岩层顶格往下每一档递增的透明度 / alpha added per depth step
        LightCells = 5,          -- 天光延伸进岩层的格数：这些档位逐格变暗，更深固定为深处值 / sky light reach in cells
    },
    -- 太阳 / 月亮 / 晨昏霞光（引擎特效层，跟随相机视野铺在天空弧线上；同贴图共用 1 个特效，靠 SetEffectPosition 移动）
    Celestial = {
        Enabled = true,          -- 日月特效总开关 / sun & moon switch
        LayerZ = -960,           -- 太阳特效 z：在星空(-950)前面、人物(-1000.x)后面 / sun effect z
        MoonLayerZ = -962,       -- 月亮特效 z / moon effect z
        GlowLayerZ = -912,       -- 晨昏霞光 z：在天空底色(-900)前、星星(-950)后 / glow effect z
        SunSize = 384,           -- 太阳中档世界边长（固定烘焙，无运行时缩放接口）/ medium sun world size
        MoonSize = 336,          -- 月亮中档世界边长 / medium moon world size
        SmallSunSize = 192,      -- 太阳小档世界边长 / small sun world size
        SmallMoonSize = 168,     -- 月亮小档世界边长 / small moon world size
        LargeSunSize = 576,      -- 太阳大档世界边长 / large sun world size
        LargeMoonSize = 504,     -- 月亮大档世界边长 / large moon world size
        SmallMaxSpan = 3000,     -- 相机视野宽度低于此值用小档 / small tier max view span
        LargeMinSpan = 5500,     -- 相机视野宽度高于此值用大档 / large tier min view span
        TierHysteresis = 0.10,   -- 档位切换滞回比例（防缩放边界抖动）/ tier switch hysteresis
        GlowWidth = 6144,        -- 霞光贴图世界宽度 / horizon glow world width
        ArcWidth = 0.72,         -- 弧线横向跨度占相机视野宽度比例 / arc width fraction of camera span
        ArcApex = 0.20,          -- 正午顶点距视野顶部比例 / arc apex fraction from view top
        ArcHorizon = 0.44,       -- 日出 / 日落地平线距视野顶部比例 / horizon fraction from view top
        MoveEpsilon = 0.5,       -- 特效移动最小世界距离（避免静止时每帧无意义 setter）/ min move distance
        GlowLevels = 5,          -- 霞光透明度档数 / baked glow alpha levels
        BloodSun = true,         -- 血月阶段用血月特效替换当晚月亮（ui/sun_blood.png）/ bloodmoon moon replacement switch
        BloodLayerZ = -962,      -- 红月特效 z：与月亮同层(-962)，在红天背景(-901)之前、方块之后 / blood moon fx z
        BloodGlowLayerZ = -960,  -- 红月光晕特效 z：紧贴红月后方 / blood glow fx z
        BloodGlowScale = 1.8,    -- 血月光晕直径相对血月直径的倍数 / blood moon glow scale
        BloodMoonPhase = 4,      -- 血月月相 0-7（4 = 满月；0 新月几乎全暗）/ blood moon phase 0-7
    },
    -- 方块光源（以光源格为圆心的圆形光照：亮度按欧氏直线距离衰减，实心方块挡光但自身可被照亮）
    BlockLight = {
        Enabled = true,          -- 方块光源总开关 / block light switch
        MaxLevel = 255,          -- 最高亮度（0-255，原版 15 级 ×17）/ max brightness
        Falloff = 40,            -- 每远离 1 格（欧氏直线距离）衰减的亮度（0-255 尺度，方块与背景按每格 40 变暗）/ brightness lost per cell
        MaxSources = 512,        -- 全图最多参与传播的光源格数（性能上限）/ max light source cells
        -- 手持火把动态光源：玩家手持 torch 时所在格成为光源
        HeldTorch = {
            Enabled = true,      -- 手持火把发光开关 / held torch light switch
            Level = 238,         -- 亮度（火把 14 级 ×17）/ light brightness
            MaxPlayers = 16,     -- 同屏最多参与的手持火把玩家数 / max held-torch players
            HeadOffset = 1.65,   -- 光源取玩家头部所在格：脚底向上偏移格数（人物头部中心）/ head offset in cells
        },
        -- 发光方块名 -> 亮度（原版 15 级亮度 ×17，0-255）
        Sources = {
            lava = 255, lava_flow = 255,
            lava_f1 = 255, lava_f2 = 255, lava_f3 = 255, lava_fall = 255,
            glowstone = 255, shroomlight = 255,
            end_rod = 238, furnace_lit = 221,
            torch = 238, jack_o_lantern = 255,
            nether_portal = 187, crying_obsidian = 170,
            ender_chest = 119, magma_block = 51,
            brewing_stand = 17,
        },
        -- 透光方块名（空气天然透光；这些方块不挡光但自身仍可被照亮）
        Transparent = {
            glass = true, ice = true, slime_block = true, cobweb = true,
            water = true, water_flow = true,
            water_f1 = true, water_f2 = true, water_f3 = true, water_f4 = true,
            water_f5 = true, water_f6 = true, water_f7 = true, water_fall = true,
            nether_portal = true, brewing_stand = true, end_rod = true,
            nether_sprouts = true, warped_roots = true, crimson_roots = true,
            twisting_vines = true, weeping_vines = true,
            crimson_fungus = true, warped_fungus = true,
            chorus_plant = true, chorus_flower = true,
            torch = true,
        },
    },
    -- 天空盒（引擎特效精灵铺满整张地图，纯白贴图 × 24 小时渐变 RGB）
    Sky = {
        Enabled = true,          -- 天空盒开关 / sky layer switch
        LayerZ = -900,           -- 天空底色特效 z：特效层数值越小越靠前，比人物/生物（-1000.x）靠后 / sky effect z
        SkySize = 49152,         -- 天空底色特效边长（世界单位，铺满整张地图）/ sky effect world size
        ClockSteps = 288,        -- 全天渐变采样档数（288 档，每档 5 游戏分钟 ≈ 1.667 秒）；24 小时循环动画共 24 个起点文件，整局复用
        DimSteps = 16,           -- 下界 / 末地黑幕补偿烘焙档数 / dimension palette steps
        Stars = true,            -- 夜晚星星开关 / night stars switch
        StarLayerZ = -950,       -- 星星特效 z：在天空底色（-900）前面、人物/生物（-1000.x）后面 / star effect z
        StarTile = 8192,         -- 单块星星特效覆盖的世界边长（世界单位）/ star tile world size
        StarSteps = 16,          -- 旧版星星透明度档数（已改为单文件 + 位置移入/移出复用）/ legacy
        StarAlpha = 255,         -- 星星特效固定透明度（0-255）/ fixed star alpha
        StarStart = 0.25,        -- 黑夜程度超过该值显示星星（否则移到屏幕外隐藏，不删建）/ star visibility threshold
        Day = { 120, 167, 255 },   -- 白天基准色 / day sky
        Dusk = { 255, 122, 62 },   -- 黄昏基准色 / dusk sky
        Night = { 6, 10, 32 },     -- 黑夜基准色 / night sky
        Dawn = { 255, 150, 90 },   -- 黎明基准色 / dawn sky
        Nether = { 92, 20, 16 },   -- 下界：暗红固定色 / nether fixed red
        End = { 14, 10, 28 },      -- 末地：暗紫黑固定色 / end fixed dark violet
    },
}
