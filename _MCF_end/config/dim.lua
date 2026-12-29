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
-- ★ 末地主空岛：全图只有一座完整的空岛，岛心平台放龙窝；岛外全部是真虚空。
        islands = {
            { center = 0.500, radius = 0.360, falloff = 0.012, salt = 6141,
                surface = 0.24, depth = 0.42, plateau = 12, edgeDrop = 8,
                edgeThick = 6, taper = 2.7, spike = 0.12, base = "end_stone",
                notch = 0, priority = 3 },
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