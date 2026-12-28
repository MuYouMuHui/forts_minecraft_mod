-- config/bedwars_themes.lua —— 起床战争地图主题（纯数据，挂在 Mode.config.BedWars）
-- 每局开局由空岛生成端从 ThemePool 里抽一套，结果写 data.mcfBWTheme。
-- 主题 = 调色板 + 自然化参数覆盖 + 布局 + 装饰 + 天空色；没写的字段一律回落经典草原。
-- 候选数组按顺序取第一个已注册的方块（子模组缺失自动降级）。
-- 调色板至少要有一个角色拿得到方块，整套主题才进随机池；缺的角色按默认材质铺。
Mode = Mode or {}
Mode.config = Mode.config or {}
Mode.config.BedWars = Mode.config.BedWars or {}
local BW = Mode.config.BedWars -- 起床战争配置表
-- 随机池：顺序即抽取下标；池里只剩一套时不再抽随机数
BW.ThemePool = { "classic", "cherry", "spruce", "city", "mine" }
-- 池为空 / 非床战空岛地形时的兜底主题
BW.ThemeDefault = "classic"
-- 抽取下标按共同局号旋转：相邻两局不会停在同一套主题上；false = 只按引擎随机
BW.ThemeRotate = true
-- Layout.Heights：flat = 等高 / arch = 中央高 / valley = 中央低 / stagger = 按离两端距离奇偶交错
-- Layout.Amplitude：高度模式的幅度（格），仍受床行上下限夹取
-- Layout.Bottom：cone = 锥形底 / slab = 矩形平底 / spike = 中央加长尖底
-- Layout.Surface：terrace = 两侧随机台阶 / flat = 全宽平顶
-- Layout.Deck：双层岛——平台上方 Gap 格再悬一条 Thick 厚的平台，HalfWidth = 相对岛心的半宽（目前没有主题启用）
-- Palette：Surface 地表 / Soil 土层 / Rock 岩层 / RockDeep 深层
-- Nature：覆盖 Mode.config.BedWars.Nature 的同名字段
-- Trees：Shape = round 圆冠 / conical 锥形；Log / Leaves 为方块候选；其余同 Nature.Trees
-- Rocks：地表石堆（放在平台外的台阶列）
-- Ores：岛体内部（地表 2 格以下）按概率把岩层换成矿石
-- Lamps：地表火把（放在平台外的台阶列，下方须实心）
-- BedShell = false：床不包深板岩床围（由 BedRoom / Dome 接管）
-- BedRoom：床楼——床两格外侧各一堵墙 + 顶盖，朝地图中央一侧留 2 格门洞；
--          Accent = { 1 队墙色, 2 队墙色 }，Window = 后墙窗
-- Dome：半圆石洞——以床列中点为圆心、半径 Radius、壳厚 Thickness，朝地图中央一侧开 Door 格洞口
-- Buildings：楼群——两端墙 + 顶 + 空心 + 隔行窗 + 朝岛心一侧门洞；
--            Home 建在床楼后方，Wild / Center 建在发生器两侧（Center 每侧 1 栋）
-- Sky：{ r, g, b } 天空盒固定色，不写 = 默认正午蓝
BW.Themes = {
    classic = {
        Layout = { Heights = "flat", Bottom = "cone", Surface = "terrace" },
        Trees = {
            Enabled = true, Shape = "round",
            Log = { "biomes_oak_log" }, Leaves = { "biomes_oak_leaves" },
        },
    },
    cherry = {
        Palette = { Surface = { "biomes_cherry_grass" } },
        Layout = { Heights = "flat", Bottom = "cone", Surface = "terrace" },
        Trees = {
            Enabled = true, Shape = "round",
            Log = { "biomes_cherry_log" }, Leaves = { "biomes_cherry_leaves" },
            HomeCount = 1, WildMin = 1, WildMax = 2, TrunkMin = 3, TrunkMax = 4,
        },
        Sky = { 200, 216, 255 },
    },
    spruce = {
        Palette = { Surface = { "biomes_spruce_grass" } },
        Layout = { Heights = "valley", Amplitude = 4, Bottom = "cone", Surface = "terrace" },
        Trees = {
            Enabled = true, Shape = "conical",
            Log = { "biomes_spruce_log" }, Leaves = { "biomes_spruce_leaves" },
            HomeCount = 1, WildMin = 1, WildMax = 2, TrunkMin = 5, TrunkMax = 6,
        },
        Rocks = {
            Enabled = true, Block = { "mossy_cobblestone", "cobblestone" },
            Chance = 0.5, MinW = 1, MaxW = 2, MinH = 1, MaxH = 2,
        },
        Sky = { 170, 198, 238 },
    },
    city = {
        Palette = {
            Surface = { "gray_concrete" }, Soil = { "light_gray_concrete" },
            Rock = { "stone" }, RockDeep = { "deepslate" },
        },
        Layout = { Heights = "stagger", Amplitude = 3, Bottom = "slab", Surface = "flat" },
        Nature = {
            EdgeDropMax = 0, BottomJitter = 0, SpikeChance = 0, DebrisMax = 0, MiniIsleChance = 0.2,
        },
        Trees = { Enabled = false },
        BedShell = false,
        BedRoom = {
            Wall = { "white_concrete" }, Accent = { "blue_concrete", "red_concrete" },
            Window = { "glass" }, Height = 3,
        },
        Buildings = {
            Wall = { "white_concrete", "light_gray_concrete" },
            Roof = { "gray_concrete" }, Window = { "glass" },
            Lamp = { "torch" }, AntennaChance = 0.7,
            Home = { Count = 1, W = { 4, 5 }, H = { 4, 6 } },
            Wild = { Chance = 0.6, W = { 4, 5 }, H = { 3, 6 } },
            Center = { Chance = 1.0, W = { 5, 6 }, H = { 5, 8 } },
        },
        Lamps = { Block = { "torch" }, Chance = 0.5 },
        Sky = { 176, 196, 232 },
    },
    mine = {
        Palette = {
            Surface = { "stone" }, Soil = { "stone" },
            Rock = { "stone" }, RockDeep = { "deepslate" },
        },
        Layout = { Heights = "arch", Amplitude = 4, Bottom = "spike", Surface = "terrace" },
        Nature = { EdgeDropMax = 1, AsymPowMin = 1.2, AsymPowMax = 2.6 },
        Trees = { Enabled = false },
        BedShell = false,
        Dome = {
            Radius = 6, Thickness = 1, Block = { "stone" },
            OreChance = 0.12, Ores = { "coal_ore", "iron_ore", "copper_ore", "gold_ore" }, Door = 2,
        },
        Ores = {
            { name = "coal_ore", chance = 0.08 },
            { name = "iron_ore", chance = 0.05 },
            { name = "copper_ore", chance = 0.04 },
            { name = "gold_ore", chance = 0.02 },
        },
        Lamps = { Block = { "torch" }, Chance = 0.35 },
        Sky = { 104, 118, 146 },
    },
}
