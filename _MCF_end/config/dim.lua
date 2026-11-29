-- 末地维度声明：fixed = 2 是末地在本框架里的固定索引（下界占 1）
-- key 只允许小写字母 / 数字 / 下划线；地形规格是纯数据，跨 CallScript 只能传这个
-- ★ 空岛形态参考起床战争的空岛生成（_MCF/scripts/terrain/source/04_source.lua）：
--   每座岛 = 岛心绝对平坦的平台（放床 / 出生点 / 结构）
--   + 只降不升的台阶边缘（上窄下宽，岛缘有厚度）
--   + 不对称收锥底 + 中段钟乳尖刺（岛底挂空，看起来是"浮"的）
--   岛与岛之间是真虚空。形状计算见 _MCF/scripts/dim/generate.lua 的 IslandColumnShape。
local DIM = {
    key = "end",
    fixed = 2,
    name = "末地",
    solid = true,
    terrain = {
-- 本维度专用随机盐：与下界(5101)不共用，否则两张图会抽出同一份噪声
        salt = 6101,
-- 岛体默认材质；open 省略 = 上空留空（末地是虚空）
        base = "end_stone",
-- 未命中任何岛屿的列走这个高度（只有噪声起伏，不留任何实体）
        surface = 0.42,
-- 起伏：振幅按 7 列一桶插值，岛面因此有轻微高低差而不是一条水平线
        noise = { amp = 0.10, scale = 7, salt = 6101 },
-- 浮空岛群。字段含义：
--   center   岛心列比例（0 = 最左，1 = 最右）
--   radius   半宽比例（实际列宽 ≈ 2*radius*83）
--   falloff  左右岛缘的抖动幅度（越小越规整）
--   surface  岛面基准高度比例（0 = 天空侧，1 = 地心侧）
--   depth    岛体厚度比例（决定这岛有多"胖"）
--   plateau  岛心绝对平坦区的半宽（格）：床 / 出生点必须落在这一段
--   edgeDrop 台阶边缘的最大下沉格数（0 = 切平的砖块，别这么写）
--   edgeThick 岛缘最薄处厚度（≥2，太薄会看起来像纸片）
--   taper    底部收锥指数（越大越"瘦脚"，2.4~2.8 接近起床战争的观感）
--   spike    中段钟乳尖刺概率（0 = 不挂尖刺）
-- priority 大者优先占位：家岛 / 中央岛盖住的列不会被小岛挖穿掏空。
-- notch = 岛缘缺口强度（0 = 规则边缘，>= 0.5 明显参差）：
--   框架在 IslandContains 里按逐列噪声把岛缘啃出缺口 / 海湾，
--   岛心（t < 0.55）不受影响，平台始终是平的。
-- ★ 两座家岛严格同尺寸同高度（公平），缺口也按同一套参数（同样的观感）；
--   中央岛恒为全图最大、缺口最猛（它是"天然遗迹"）。
        islands = {
-- 1 队家岛（左）
            { center = 0.120, radius = 0.105, falloff = 0.012, salt = 6111,
                surface = 0.26, depth = 0.34, plateau = 4, edgeDrop = 3,
                edgeThick = 5, taper = 2.6, spike = 0.10, base = "end_stone",
                notch = 0.55, priority = 2 },
-- 左副岛：高度错开，做资源 / 中转
            { center = 0.305, radius = 0.055, falloff = 0.014, salt = 6121,
                surface = 0.40, depth = 0.24, plateau = 2, edgeDrop = 3,
                edgeThick = 3, taper = 2.4, spike = 0.16, base = "end_stone",
                notch = 0.75 },
-- 中央主岛：全图最大、最厚，末地城地标
            { center = 0.500, radius = 0.115, falloff = 0.014, salt = 6141,
                surface = 0.22, depth = 0.42, plateau = 5, edgeDrop = 4,
                edgeThick = 7, taper = 2.8, spike = 0.12, base = "end_stone",
                notch = 0.62, priority = 3 },
-- 右副岛（与左副岛镜像同尺寸）
            { center = 0.695, radius = 0.055, falloff = 0.014, salt = 6161,
                surface = 0.40, depth = 0.24, plateau = 2, edgeDrop = 3,
                edgeThick = 3, taper = 2.4, spike = 0.16, base = "end_stone",
                notch = 0.75 },
-- 2 队家岛（右，与 1 队严格同尺寸同高度）
            { center = 0.880, radius = 0.105, falloff = 0.012, salt = 6171,
                surface = 0.26, depth = 0.34, plateau = 4, edgeDrop = 3,
                edgeThick = 5, taper = 2.6, spike = 0.10, base = "end_stone",
                notch = 0.55, priority = 2 },
-- 散落碎片岛：不承重、只做跳岛踏板，尺寸/高度全随机（salt 各自独立）。
-- 原版末地外岛就是这种"一撮一撮的小岛"，加进来才有末地的空旷感。
            { center = 0.200, radius = 0.026, falloff = 0.020, salt = 6181,
                surface = 0.55, depth = 0.13, plateau = 1, edgeDrop = 2,
                edgeThick = 2, taper = 2.2, spike = 0.22, base = "end_stone",
                notch = 0.85 },
            { center = 0.410, radius = 0.022, falloff = 0.022, salt = 6191,
                surface = 0.60, depth = 0.11, plateau = 1, edgeDrop = 2,
                edgeThick = 2, taper = 2.2, spike = 0.24, base = "end_stone",
                notch = 0.85 },
            { center = 0.585, radius = 0.020, falloff = 0.024, salt = 6201,
                surface = 0.58, depth = 0.10, plateau = 1, edgeDrop = 2,
                edgeThick = 2, taper = 2.2, spike = 0.26, base = "end_stone",
                notch = 0.85 },
            { center = 0.790, radius = 0.024, falloff = 0.022, salt = 6211,
                surface = 0.62, depth = 0.12, plateau = 1, edgeDrop = 2,
                edgeThick = 2, taper = 2.2, spike = 0.22, base = "end_stone",
                notch = 0.85 },
        },
-- 岛面装饰：末地石砖（末地城残留地面）与紫珀柱
        patches = {
            { block = "end_stone_bricks", salt = 6201, chance = 0.055, on = "surface" },
            { block = "purpur_pillar", salt = 6202, chance = 0.022, on = "surface" },
            { block = "chorus_plant", salt = 6203, chance = 0.030, on = "surface" },
        },
-- 岛体内部零星紫珀块与哭泣黑曜石：只在实心格上落，所以贴在岛体里
        blobs = {
            { block = "purpur_block", salt = 6301, chance = 0.014, size = { 1, 3 }, row = { 0.45, 0.95 } },
            { block = "crying_obsidian", salt = 6302, chance = 0.003, size = { 1, 2 }, row = { 0.65, 0.95 } },
        },
    },
}
MCF_END_DIM = DIM
return DIM