-- config/structures.lua —— 下界结构声明（字符画 + 调色板；纯数据，不带任何世界访问）
-- 每份结构自带调色板：除空格和 '.' 外，字符画里出现的每个字符都必须在 palette 里有项。
-- salt 全表唯一且由框架键控（下界段 7301-7399），落点 / 变体 / 镜像全部由它派生。
-- dim 必须等于下界的索引 1；尺寸控制在 6x6 以内，clamp = true 允许贴边裁剪。
MCF_NETHER_STRUCTURES = {
    -- 玄武岩柱：细高的立柱，黑石当底座；不变体镜像（左右本就对称）
-- ★ 玄武岩柱只落在玄武岩三角洲（placement.biomes 白名单），并加密：
--   三角洲的"突起"地貌就靠这些柱子，原版是成片的玄武岩柱而不是零星一根。
    {
        key = "nether:basalt_pillar",
        dim = 1,
        variants = {
            {rows = {" B ", " B ", "BBB", "bbb"}},
            {rows = {"BB", "bb"}},
            {rows = {" B ", " B ", " B ", "BBB", "bbb"}},
            {rows = {" B ", "bbb"}},
        },
        palette = {B = "basalt", b = "blackstone"},
        anchor = "bottom",
        placement = {
            salt = 7301,
            chance = 0.055,
            minGap = 6,
            on = "surface",
            mirror = false,
            clamp = true,
            biomes = { "basalt_deltas" }
        }
    }, -- 萤石簇：贴天花板垂下来的发光块
-- ★ 只放萤石：菌光体是巨型菌伞盖的一部分，不该混进萤石簇里
--   （上一版调色板写了 S = "shroomlight"，实机看就是"萤石堆里长出一格菌光体"）。
-- ★ 单团调大：原版萤石簇常见 8~12 格，上一版最大只有 5 格，用户反馈"单团太少"。
    {
        key = "nether:glowstone_cluster",
        dim = 1,
        variants = {
            {rows = {"G.G.G", "GGGGG", ".GGG."}},
            {rows = {"GG.G", "GGGG", ".GG."}},
        },
        palette = {G = "glowstone"},
        anchor = "bottom",
        placement = {
            salt = 7302,
            chance = 0.014,
            minGap = 9,
            on = "ceiling",
            mirror = true,
            clamp = true
        }
    },
    -- 下界砖废墟：塌了一半的砖墙，黑石当碎基座；两个尺寸档
    {
        key = "nether:nether_brick_ruin",
        dim = 1,
        variants = {
            {rows = {"N...N", "NN.NN", "NNNNN", "BBBBB"}},
            {rows = {".N.", "NNN", "BBB"}}
        },
        palette = {N = "nether_bricks", B = "blackstone"},
        anchor = "bottom",
        placement = {
            salt = 7303,
            chance = 0.008,
            minGap = 14,
            on = "surface",
            mirror = true,
            clamp = true
        }
    }, -- 灵魂沙堆：贴地的软沙丘，灵魂沙 + 灵魂土混铺
    {
        key = "nether:soul_sand_pile",
        dim = 1,
        variants = {
            {rows = {"..s..", ".sss.", "sssss"}}, {rows = {".sS.", "SSSS"}}
        },
        palette = {s = "soul_sand", S = "soul_soil"},
        anchor = "bottom",
        placement = {
            salt = 7304,
            chance = 0.020,
            minGap = 6,
            on = "surface",
            mirror = true,
            clamp = true
        }
    }
}
return MCF_NETHER_STRUCTURES
