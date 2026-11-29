--  blueprints.lua —— 树形蓝图（纯数据，只有表，没有逻辑）
MCFBiomes = MCFBiomes or {}
MCFBiomes.Blueprints = MCFBiomes.Blueprints or {}
local P = MCFBiomes.Blueprints
--  橡木：3 格粗杆 + 圆冠，最普通的那种
P.oak = {
    variants = {
        { rows = {
            "   o   ",
            "  ooo  ",
            " ooooo ",
            "  o#o  ",
            "   #    ",
            "   #    ",
            "   #    ",
        } },
        { rows = {
            "   ooo  ",
            "  ooooo ",
            "ooooooooo ",
            " ooo#ooo ",
            "   o#o    ",
            "    #    ",
            "    #    ",
            "    #    ",
        } },
    },
}
--  白桦：细高、笔直，冠窄
P.birch = {
    variants = {
        { rows = {
            "  ooo  ",
            " ooooo ",
            " ooooo ",
            " oo#oo ",
            "  o#o  ",
            "   #   ",
            "   #   ",
            "   #   ",
        } },
        { rows = {
            "   o   ",
            "  ooo  ",
            " ooooo ",
            " ooooo ",
            "  o#o  ",
            "  o#o  ",
            "   #   ",
            "   #   ",
            "   #   ",
        } },
    },
}
--  云杉：底宽顶尖的锥形
P.spruce = {
    variants = {
        { rows = {
            "   o   ",
            "  ooo  ",
            " ooooo ",
            " ooooo ",
            "ooo#ooo",
            "   #   ",
            "   #   ",
            "   #   ",
        } },
        { rows = {
            "   o   ",
            "  ooo  ",
            " ooooo ",
            "ooooooo",
            "ooo#ooo",
            "   #   ",
            "   #   ",
            "   #   ",
            "   #   ",
        } },
    },
}
--  樱花：矮胖圆冠，冠幅最大（粉叶），冠顶再往上两层
P.cherry = {
    variants = {
        { rows = {
            "   ooo   ",
            " ooooooo ",
            "ooooooooo",
            " ooo#ooo ",
            "   o#o   ",
            "    #    ",
            "    #    ",
            "    #    ",
        } },
        { rows = {
            "  ooooo  ",
            " ooooooo ",
            "ooooooooo",
            " ooo#ooo ",
            "  oo#oo  ",
            "    #    ",
            "    #    ",
            "    #    ",
        } },
    },
}
--  金合欢：树干斜着长，树冠是偏到一侧的平顶伞
P.acacia = {
    variants = {
        { rows = {
            "   oooo  ",
            "  oooooo ",
            " oooooooo",
            "  oo##oo ",
            "   #     ",
            "  #      ",
            " #       ",
        } },
        { rows = {
            "    ooo  ",
            "   ooooo ",
            " oooooooo",
            "  oo #oo ",
            "     #   ",
            "    #    ",
            "   #     ",
        } },
    },
}
--  深色橡木：树干两格粗、矮，冠层压得很低
P.dark_oak = {
    variants = {
        { rows = {
            "   oooo   ",
            "  oooooo  ",
            "oooooooooo",
            " oooooooo ",
            " oo##ooo  ",
            " oo##oo   ",
            "   ##     ",
            "   ##     ",
            "   ##     ",
        } },
        { rows = {
            "  oooooo  ",
            "oooooooooo",
            "oooooooooo",
            " oo##oooo ",
            "  o##ooo  ",
            "   ##     ",
            "   ##     ",
            "   ##     ",
        } },
    },
}
--  丛林：最高最粗，冠大，② 号还有垂下来的叶须
P.jungle = {
    variants = {
        { rows = {
            "    ooo    ",
            "   ooooo   ",
            " ooooooooo ",
            "  ooo#ooo  ",
            "   oo#oo   ",
            "     #     ",
            "     #     ",
            "     #     ",
            "     #     ",
        } },
        { rows = {
            "   ooooo   ",
            "  ooooooo  ",
            " ooooooooo ",
            " oooo#oooo ",
            "  o o#o o  ",
            "     #     ",
            "     #     ",
            "     #     ",
            "     #     ",
            "     #     ",
        } },
    },
}
