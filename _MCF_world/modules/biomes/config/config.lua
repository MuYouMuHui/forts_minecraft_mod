--  config.lua —— 群系分带（X 轴划分）的可调参数
MCFBiomes = MCFBiomes or {}
MCFBiomes.Config = {
--  群系区的左右边界。两种写法：
--    < 1  ：按地图宽度的比例（0.1 = 从 10% 处开始）
--    >= 1 ：绝对列号（0 表示地图最左一列）
    bandMinX = 0.02,
    bandMaxX = 0.98,
--  一段群系有多宽（列）。161 列的地图大约会分出 5~9 段。
    bandWidthMin = 8,
    bandWidthMax = 34,
    bandAllowSameNeighbour = false,
    bandAllowDefault = true,
--  自然树木生成（每波总探测次数 / 命中几率 / 波次间隔秒 / 树苗上限倍率 /
--  同列再种冷却秒数）。每波总探测数会按地图列数相对参考列数动态缩放，
--  小图降频、大图保持密度；想更密就调大 probes/chance/capScale，或调小间隔。
--  saplingProbes 现在是"每波全图总探测数"（之前被每个群系各跑一遍，实际约 7 倍）。
    saplingWaveSeconds = 8.88,
    saplingProbes = 8,
    saplingReferenceColumns = 161,
    saplingMinMapScale = 0.40,
    saplingMaxMapScale = 1.75,
    saplingProbeChance = 0.22,
    saplingCapScale = 1.2,
    saplingCooldownMinSeconds = 20,
    saplingCooldownMaxSeconds = 60,
}
