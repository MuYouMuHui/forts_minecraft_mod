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
--  自然树木生成（每波探几个格子 / 命中几率 / 波次间隔秒 / 树苗上限倍率 /
--   同列再种冷却秒数）。想更密就调大 probes/chance/capScale，或调小间隔。
--  波次间隔 2 → 4.44 → 8.88 秒：生成节奏两次放缓，当前速率为最初的
--   50/222 ≈ 22.5%（8.88×25帧=222帧）。探测数与命中率不变，每波的空间
--   分布手感不变：平均约每 5 秒冒 1 株。
    saplingWaveSeconds = 8.88,
    saplingProbes = 8,
    saplingProbeChance = 0.22,
    saplingCapScale = 1.2,
    saplingCooldownMinSeconds = 20,
    saplingCooldownMaxSeconds = 60,
}
