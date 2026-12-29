-- 末地结构声明：字符画 + 逐结构调色板，salt 全表唯一（末地固定用 8301-8399 区间）
local STRUCTURES = {
-- 黑曜石柱：末地的标志物，一根竖立的黑曜石塔，底座压一格末地石
    {
        key = "end:obsidian_pillar",
        dim = 2,
        variants = {
            { rows = {
                " O ",
                " O ",
                " O ",
                " O ",
                "%O%",
            } },
            { rows = {
                "  O  ",
                "  O  ",
                "  O  ",
                "  O  ",
                "  O  ",
                "%%O%%",
            } },
        },
        palette = { O = "obsidian", ["%"] = "end_stone" },
        anchor = "bottom",
        placement = {
            salt = 8301, chance = 0.020, minGap = 10,
            on = "surface", mirror = false, clamp = true,
        },
    },
-- 紫颂树：植株主干 + 顶端花，像树但不是树（不参与群系生长）
    {
        key = "end:chorus_grove",
        dim = 2,
        variants = {
            { rows = {
                " c ",
                "cFc",
                " C ",
                " C ",
            } },
            { rows = {
                "  c  ",
                " cc  ",
                "cFcc ",
                "  C  ",
                "  C  ",
            } },
        },
        palette = { C = "chorus_plant", c = "chorus_plant", F = "chorus_flower" },
        anchor = "bottom",
        placement = {
            salt = 8302, chance = 0.010, minGap = 8,
            on = "surface", mirror = true, clamp = true,
        },
    },
-- 末地石废墟：倒塌的末地城一角，末地石砖墙 + 紫珀柱残段
    {
        key = "end:stone_ruin",
        dim = 2,
        variants = {
            { rows = {
                "b...b",
                "bb.bb",
                "bbbbb",
                "%%%P%",
            } },
            { rows = {
                ".b.",
                "bbb",
                "P%P",
            } },
        },
        palette = { b = "end_stone_bricks", P = "purpur_pillar", ["%"] = "end_stone" },
        anchor = "bottom",
        placement = {
            salt = 8303, chance = 0.012, minGap = 12,
            on = "surface", mirror = true, clamp = true,
        },
    },
-- 龙窝：末地主空岛正中的黑曜石碗形巢穴，顶端正中放龙蛋。
-- atCenter = true 让注入器只在岛屿中轴列落一次，并保留中轴带不被随机结构占用。
    {
        key = "end:dragon_nest",
        dim = 2,
        variants = {
            { rows = {
                "..........E..........",
                ".........OcO.........",
                "...O.....OcO.....O...",
                "..OcO...OOOOO...OcO..",
                ".OOcOO.OOOcOOO.OOcOO.",
                "OOcOOOOOOOcOOOOOOOcOO",
            } },
        },
        palette = { O = "obsidian", c = "crying_obsidian", E = "dragon_egg" },
        anchor = "bottom",
        placement = {
            salt = 8304, chance = 1.0, minGap = 0, atCenter = true,
            on = "surface", mirror = false, clamp = true,
        },
    },
}
MCF_END_STRUCTURES = STRUCTURES
return STRUCTURES
