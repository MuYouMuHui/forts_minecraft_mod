-- config/growth.lua —— 下界菌类自然生成 + 巨型菌蓝图（纯数据）
--
-- 生长规则参考原版《我的世界》：
--   · 绯红菌 / 诡异菌像树苗一样，在对应菌岩上随时间自然出现；
--   · 成熟后随机长成巨型绯红菌 / 巨型诡异菌（树一样的结构）；
--   · 巨型菌 = 菌柄（stem）+ 疣块伞盖（wart）+ 菌光体（shroomlight）；
--     原版巨型绯红菌的伞盖下还会挂垂泪藤，巨型诡异菌不挂藤。
--
-- 蓝图字符：
--   '#' = 菌柄（stem）
--   'W' = 疣块伞盖（nether_wart_block / warped_wart_block）
--   'V' = 藤（只有绯红用；从伞盖下沿往下挂）
--   空格 = 空
-- ★ 菌光体不再用字符表示：长成时从伞盖的 W 格子里随机挑 lightMin~lightMax 格
--   替换成菌光体。随机值取自本模组的共享随机池，联机各端同帧同值。
--   这样不同树的菌光体位置 / 数量都不一样，又不会在伞盖里留洞。
--
-- 蓝图锚点：最后一行第一个 '#' 是菌柄根部，长成时替换掉原地的小菌。
-- 模板全部左右对称、固定不镜像：同一株菌抽到哪张表就原样照抄，
-- 不会像上一版那样再随机镜像，避免长歪 / 茎和伞盖错开一格。
-- 每张表的菌柄行必须紧贴伞盖最后一行（中间不能留空行）。
MCF_NETHER_GROWTH = {
    dim = 1,
-- 每波间隔（秒）、每波随机探几列、探中的菌岩列真正长菌的概率
    waveSeconds = 2,
    -- [Codex 2026-11-20] Denser crimson and warped forests.
    probes = 16,
    spawnChance = 0.55,
-- 自然生长节奏（秒）：与主世界树苗同一量级（25~70 秒）
    growMinSeconds = 25,
    growMaxSeconds = 70,
-- 每种菌同时存在的数量上限（含正在等待长大的小菌）。
-- 巨型菌菌伞最宽 9 格，太密会互相挤占导致大量“被挡住”的失败重试。
    cap = 48,
-- 两株待长大的菌最小列距：小于这个值不再入队（两侧菌伞会在半空相撞）。
-- 9 = 最宽模板的伞盖宽度，保证两棵树边缘刚好不重叠。
    spacing = 4,
-- 蓝图为空 / 全部被挡时最多重试几次，超过就放弃这一株（和树苗逻辑一致）
    maxFails = 8,
    kinds = {
        {
            key = "crimson",
            ground = "crimson_nylium",
            fungus = "crimson_fungus",
            stem = "crimson_stem",
            wart = "nether_wart_block",
            light = "shroomlight",
-- ★ 巨型菌不再挂垂泪藤（用户需求：两种藤都不要，不垂吊在天花板/伞下）
            vine = nil,
-- 伞盖里随机替换几格疣块为菌光体：数量在此区间内随机（每个 W 都是候选）
            lightMin = 1,
            lightMax = 3,
            variants = {
                -- 高大型：伞盖 9 格宽，伞下不再挂藤
                { rows = {
                    "  WWWWW  ",
                    " WWWWWWW ",
                    "WWWW#WWWW",
                    "    #    ",
                    "    #    ",
                    "    #    ",
                } },
                -- 矮胖型：伞盖 7 格宽，伞下不再挂藤
                { rows = {
                    "  WWW  ",
                    " WWWWW ",
                    "WWW#WWW",
                    "   #   ",
                    "   #   ",
                    "   #   ",
                    "   #   ",
                } },
            },
        },
        {
            key = "warped",
            ground = "warped_nylium",
            fungus = "warped_fungus",
            stem = "warped_stem",
            wart = "warped_wart_block",
            light = "shroomlight",
-- 原版巨型诡异菌不挂藤（诡异藤是从地面 / 天花板单独长的地物）
            vine = nil,
-- 伞盖里随机替换几格疣块为菌光体：数量在此区间内随机（每个 W 都是候选）
            lightMin = 1,
            lightMax = 3,
            variants = {
                -- 高大型：伞盖 9 格宽，两格菌光体在正中（左右对称）
                { rows = {
                    "  WWWWW  ",
                    " WWWWWWW ",
                    "WWWW#WWWW",
                    "    #    ",
                    "    #    ",
                    "    #    ",
                } },
                -- 矮胖型：伞盖 7 格宽，菌光体在正中（左右对称）
                { rows = {
                    "  WWW  ",
                    " WWWWW ",
                    "WWW#WWW",
                    "   #   ",
                    "   #   ",
                    "   #   ",
                } },
            },
        },
    },
}
return MCF_NETHER_GROWTH
