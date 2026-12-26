-- 六、动作定义（装配与编译见 scripts/anim/anim.lua）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Anim = MCFActors.Settings.Anim or {}
-- 局部别名，下面写起来短一点
local Anim = MCFActors.Settings.Anim
-- idle —— 待机呼吸：整体轻微起伏，四肢几乎不动
Anim.idle = {
    n = "idle",
    T = 80,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 20, p = "body", r = 0, x = 0, y = 0.010},
        {t = 40, p = "body", r = 0, x = 0, y = 0.016},
        {t = 60, p = "body", r = 0, x = 0, y = 0.010},
        {t = 80, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = 0}, {t = 40, p = "head", r = 1},
        {t = 80, p = "head", r = 0},
-- 待机时手臂完全垂直：哪怕 1 度，手臂中心也会横向偏 0.9 世界单位，
-- 贴图上就是身体和手臂之间出现一条缝。
        {t = 0, p = "armL", r = 0}, {t = 80, p = "armL", r = 0},
        {t = 0, p = "armR", r = 0}, {t = 80, p = "armR", r = 0},
        {t = 0, p = "legL", r = 0}, {t = 80, p = "legL", r = 0},
        {t = 0, p = "legR", r = 0}, {t = 80, p = "legR", r = 0}
    }
}
-- walk —— 行走：两条腿一前一后画弧，手臂反相
Anim.walk = {
    n = "walk",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "armL", r = -35, e = "in_out"},
        {t = 16, p = "armL", r = 35, e = "in_out"},
        {t = 32, p = "armL", r = -35},
        {t = 0, p = "armR", r = 35, e = "in_out"},
        {t = 16, p = "armR", r = -35, e = "in_out"},
        {t = 32, p = "armR", r = 35},
-- 躯干：张开时下沉（补偿腿变短），交叉时最高
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "head", r = -1.5}, {t = 32, p = "head", r = -1.5}
    },
    events = {{t = 0, n = "step"}, {t = 16, n = "step"}}
}
-- run —— 奔跑：幅度更大、周期更快、躯干前倾
Anim.run = {
    n = "run",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armL", r = -50, e = "in_out"},
        {t = 16, p = "armL", r = 50, e = "in_out"},
        {t = 32, p = "armL", r = -50},
        {t = 0, p = "armR", r = 50, e = "in_out"},
        {t = 16, p = "armR", r = -50, e = "in_out"},
        {t = 32, p = "armR", r = 50},
-- 躯干：张开时下沉（补偿腿变短），交叉时最高
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "head", r = 3}, {t = 20, p = "head", r = 3}
    },
    events = {{t = 0, n = "step"}, {t = 10, n = "step"}}
}
-- crouch —— 下蹲：身体下沉、两腿小幅内收、手臂略往外
Anim.crouch = {
    n = "crouch",
    T = 12,
    lp = false,
    hd = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legL", r = 0, x = 0.04, y = 0.1, e = "out"},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legR", r = 0, x = 0.04, y = 0.1, e = "out"},
        {t = 0, p = "armL", r = 0, x = -0.01, y = -0.09},
        {t = 5, p = "armL", r = -35, x = -0.01, y = -0.09, e = "out"},
        {t = 0, p = "armR", r = 0, x = -0.01, y = -0.09},
        {t = 5, p = "armR", r = -35, x = -0.01, y = -0.09, e = "out"},
        {t = 0, p = "body", r = 0, x = -0.3, y = -0.15},
        {t = 1, p = "body", r = 35, x = -0.3, y = -0.15, e = "out"},
        {t = 0, p = "head", r = 0},
        {t = 12, p = "head", r = 4, e = "out"}
    }
}
-- crouch_walk —— 下蹲移动：保持蹲姿，两腿小幅交替、手臂反相摆动
Anim.crouch_walk = {
    n = "crouch_walk",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
-- 手臂以 crouch 的 -35° 为基准，跟着对侧腿小幅前后摆
        {t = 0, p = "armL", r = -35, x = -0.01, y = -0.09, e = "in_out"},
        {t = 8, p = "armL", r = -49, x = -0.01, y = -0.09, e = "in_out"},
        {t = 16, p = "armL", r = -35, x = -0.01, y = -0.09, e = "in_out"},
        {t = 24, p = "armL", r = -21, x = -0.01, y = -0.09, e = "in_out"},
        {t = 32, p = "armL", r = -35, x = -0.01, y = -0.09},
        {t = 0, p = "armR", r = -35, x = -0.01, y = -0.09, e = "in_out"},
        {t = 8, p = "armR", r = -21, x = -0.01, y = -0.09, e = "in_out"},
        {t = 16, p = "armR", r = -35, x = -0.01, y = -0.09, e = "in_out"},
        {t = 24, p = "armR", r = -49, x = -0.01, y = -0.09, e = "in_out"},
        {t = 32, p = "armR", r = -35, x = -0.01, y = -0.09},
-- 躯干：腿张开时再下沉一点点（和 walk 的贴地补偿同一个道理），
-- 腿并拢时回到 crouch 的 -0.15 格
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15, e = "in_out"},
        {t = 8, p = "body", r = 36, x = -0.3, y = -0.17, e = "in_out"},
        {t = 16, p = "body", r = 35, x = -0.3, y = -0.15, e = "in_out"},
        {t = 24, p = "body", r = 36, x = -0.3, y = -0.17, e = "in_out"},
        {t = 32, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 0, p = "head", r = 4}, {t = 32, p = "head", r = 4}
    },
    events = {{t = 8, n = "step"}, {t = 24, n = "step"}}
}
-- jump —— 跳跃：蓄力 -> 伸展（手臂张开）-> 收腿 -> 落地缓冲
Anim.jump = {
    n = "jump",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armL", r = -20, e = "in_out"},
        {t = 16, p = "armL", r = 20, e = "in_out"},
        {t = 32, p = "armL", r = -20},
        {t = 0, p = "armR", r = 20, e = "in_out"},
        {t = 16, p = "armR", r = -20, e = "in_out"},
        {t = 32, p = "armR", r = 20},
-- 躯干：张开时下沉（补偿腿变短），交叉时最高
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "head", r = -1.5}, {t = 32, p = "head", r = -1.5}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
-- swim —— 游泳：躯干前倾到接近水平，四肢划水
Anim.swim = {
    n = "swim",
    T = 36,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 55, x = 0, y = 0.12},
        {t = 18, p = "body", r = 55, x = 0, y = 0.15},
        {t = 36, p = "body", r = 55, x = 0, y = 0.12},
-- 头抬起来一点，别把脸埋进水里
        {t = 0, p = "head", r = -32}, {t = 18, p = "head", r = -28},
        {t = 36, p = "head", r = -32},
        {t = 0, p = "armL", r = -75, e = "in_out"},
        {t = 18, p = "armL", r = 75, e = "in_out"},
        {t = 36, p = "armL", r = -75},
        {t = 0, p = "armR", r = 75, e = "in_out"},
        {t = 18, p = "armR", r = -75, e = "in_out"},
        {t = 36, p = "armR", r = 75},
-- 腿往后拖（贴着身体，小幅打水）
        {t = 0, p = "legL", r = -50, e = "in_out"},
        {t = 9, p = "legL", r = -64, e = "in_out"},
        {t = 18, p = "legL", r = -50, e = "in_out"},
        {t = 27, p = "legL", r = -64, e = "in_out"},
        {t = 36, p = "legL", r = -50},
        {t = 0, p = "legR", r = -64, e = "in_out"},
        {t = 9, p = "legR", r = -50, e = "in_out"},
        {t = 18, p = "legR", r = -64, e = "in_out"},
        {t = 27, p = "legR", r = -50, e = "in_out"},
        {t = 36, p = "legR", r = -64}
    },
    events = {{t = 0, n = "stroke"}, {t = 18, n = "stroke"}}
}
-- mine —— 挖掘：右手向下挥，循环（按住左键时播放）
-- 表现：手臂从后上方抬起到身前下方，像拿镐砸方块。
-- 只动 armR（主手），armL 略微跟随，躯干前倾一点，看起来在用力。
Anim.mine = {
    n = "mine",
    T = 18,
    lp = true,
    keys = {
-- 主手：抬起 -> 砸下 -> 回位
        {t = 0, p = "armR", r = 70, e = "in_out"},
        {t = 5, p = "armR", r = -55, e = "out"},
        {t = 9, p = "armR", r = -70, e = "in"},
        {t = 14, p = "armR", r = 20, e = "in_out"},
        {t = 18, p = "armR", r = 70},
-- 副手：小幅跟随，别抢主手的动作
        {t = 0, p = "armL", r = 15, e = "in_out"},
        {t = 5, p = "armL", r = -20, e = "out"},
        {t = 9, p = "armL", r = -25, e = "in"},
        {t = 14, p = "armL", r = 5, e = "in_out"},
        {t = 18, p = "armL", r = 15},
-- 躯干：砸下去时前倾一点，抬起来时回正
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 9, p = "body", r = 8, x = 0.01, y = -0.02, e = "out"},
        {t = 18, p = "body", r = 2, x = 0, y = 0},
-- 头：略微低一点看着方块
        {t = 0, p = "head", r = -4},
        {t = 9, p = "head", r = -9, e = "out"},
        {t = 18, p = "head", r = -4}
    },
    events = {{t = 9, n = "hit"}}
}
-- place —— 放置：右手向前送出，单次播放
-- 表现：手臂从身前快速往前推一下再收回，像把方块摆下去。
Anim.place = {
    n = "place",
    T = 14,
    lp = false,
    keys = {
        {t = 0, p = "armR", r = 10, e = "out"},
        {t = 4, p = "armR", r = -40, e = "out"},
        {t = 9, p = "armR", r = -30, e = "in_out"},
        {t = 14, p = "armR", r = 10},
        {t = 0, p = "armL", r = 5, e = "out"},
        {t = 4, p = "armL", r = -18, e = "out"},
        {t = 9, p = "armL", r = -12, e = "in_out"},
        {t = 14, p = "armL", r = 5},
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 4, p = "body", r = 4, x = 0.01, y = 0, e = "out"},
        {t = 14, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = -2},
        {t = 4, p = "head", r = -6, e = "out"},
        {t = 14, p = "head", r = -2}
    },
    events = {{t = 4, n = "put"}}
}
-- swing —— 挥剑：举起 -> 斜劈 -> 收回，单次播放
Anim.swing = {
    n = "swing",
    T = 16,
    lp = false,
    keys = {
        {t = 0, p = "armR", r = 95, e = "out"},
        {t = 4, p = "armR", r = 40, e = "in"},
        {t = 8, p = "armR", r = -80, e = "in"},
        {t = 12, p = "armR", r = -30, e = "in_out"},
        {t = 16, p = "armR", r = 0},
-- 副手：反相小幅摆动，别抢主手
        {t = 0, p = "armL", r = -25, e = "out"},
        {t = 4, p = "armL", r = -10, e = "out"},
        {t = 8, p = "armL", r = 25, e = "in_out"},
        {t = 12, p = "armL", r = 10, e = "in_out"},
        {t = 16, p = "armL", r = 0},
-- 躯干：劈下去时前倾 + 往前送一点，给长兵器让出空间
        {t = 0, p = "body", r = -4, x = -0.02, y = 0.01},
        {t = 4, p = "body", r = 2, x = 0.01, y = 0},
        {t = 8, p = "body", r = 12, x = 0.05, y = -0.02, e = "out"},
        {t = 12, p = "body", r = 6, x = 0.02, y = 0},
        {t = 16, p = "body", r = 0, x = 0, y = 0},
-- 头：劈下去时低头看着目标
        {t = 0, p = "head", r = -3},
        {t = 8, p = "head", r = -8, e = "out"},
        {t = 16, p = "head", r = 0}
    },
    events = {{t = 8, n = "swing"}}
}
-- crouch_swing —— 蹲着挥剑：保持蹲姿，只动右臂
Anim.crouch_swing = {
    n = "crouch_swing",
    T = 16,
    lp = false,
    keys = {
-- 腿：保持蹲姿不动
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1},
-- 主手：在 -35 基准上抬起 -> 斜劈
-- 蹲着空间小，幅度比站姿收一点
        {t = 0, p = "armR", r = 60, x = -0.01, y = -0.09, e = "out"},
        {t = 4, p = "armR", r = 10, x = -0.01, y = -0.09, e = "in"},
        {t = 8, p = "armR", r = -110, x = -0.01, y = -0.09, e = "in"},
        {t = 12, p = "armR", r = -60, x = -0.01, y = -0.09, e = "in_out"},
        {t = 16, p = "armR", r = -35, x = -0.01, y = -0.09},
-- 副手：小幅跟随
        {t = 0, p = "armL", r = -50, x = -0.01, y = -0.09, e = "out"},
        {t = 8, p = "armL", r = -20, x = -0.01, y = -0.09, e = "in_out"},
        {t = 16, p = "armL", r = -35, x = -0.01, y = -0.09},
-- 躯干：蹲姿 35° 基准，劈下去再多压几度
        {t = 0, p = "body", r = 33, x = -0.3, y = -0.15},
        {t = 8, p = "body", r = 40, x = -0.28, y = -0.17, e = "out"},
        {t = 16, p = "body", r = 35, x = -0.3, y = -0.15},
-- 头：蹲姿 4° 基准
        {t = 0, p = "head", r = 2},
        {t = 8, p = "head", r = -4, e = "out"},
        {t = 16, p = "head", r = 4}
    },
    events = {{t = 8, n = "swing"}}
}
-- walk_mine —— 移动/跳跃时挖掘（腿跟随移动，上半身叠动作）
Anim.walk_mine = {
    n = "walk_mine",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "armR", r = 70, e = "in_out"},
        {t = 5, p = "armR", r = -55, e = "out"},
        {t = 9, p = "armR", r = -70, e = "in"},
        {t = 14, p = "armR", r = 20, e = "in_out"},
        {t = 18, p = "armR", r = 70},
        {t = 0, p = "armL", r = 15, e = "in_out"},
        {t = 5, p = "armL", r = -20, e = "out"},
        {t = 9, p = "armL", r = -25, e = "in"},
        {t = 14, p = "armL", r = 5, e = "in_out"},
        {t = 18, p = "armL", r = 15},
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 9, p = "body", r = 8, x = 0.01, y = -0.02, e = "out"},
        {t = 18, p = "body", r = 2, x = 0, y = 0},
        {t = 0, p = "head", r = -4},
        {t = 9, p = "head", r = -9, e = "out"},
        {t = 18, p = "head", r = -4}
    },
    events = {{t = 7, n = "hit"}}
}
-- walk_place —— 移动/跳跃时放置（腿跟随移动，上半身叠动作）
Anim.walk_place = {
    n = "walk_place",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "armR", r = 10, e = "out"},
        {t = 4, p = "armR", r = -40, e = "out"},
        {t = 9, p = "armR", r = -30, e = "in_out"},
        {t = 14, p = "armR", r = 10},
        {t = 0, p = "armL", r = 5, e = "out"},
        {t = 4, p = "armL", r = -18, e = "out"},
        {t = 9, p = "armL", r = -12, e = "in_out"},
        {t = 14, p = "armL", r = 5},
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 4, p = "body", r = 4, x = 0.01, y = 0, e = "out"},
        {t = 14, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = -2},
        {t = 4, p = "head", r = -6, e = "out"},
        {t = 14, p = "head", r = -2}
    },
    events = {{t = 4, n = "put"}}
}
-- run_mine —— 移动/跳跃时挖掘（腿跟随移动，上半身叠动作）
Anim.run_mine = {
    n = "run_mine",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 0, p = "armR", r = 70, e = "in_out"},
        {t = 5, p = "armR", r = -55, e = "out"},
        {t = 9, p = "armR", r = -70, e = "in"},
        {t = 14, p = "armR", r = 20, e = "in_out"},
        {t = 18, p = "armR", r = 70},
        {t = 0, p = "armL", r = 15, e = "in_out"},
        {t = 5, p = "armL", r = -20, e = "out"},
        {t = 9, p = "armL", r = -25, e = "in"},
        {t = 14, p = "armL", r = 5, e = "in_out"},
        {t = 18, p = "armL", r = 15},
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 9, p = "body", r = 8, x = 0.01, y = -0.02, e = "out"},
        {t = 18, p = "body", r = 2, x = 0, y = 0},
        {t = 0, p = "head", r = -4},
        {t = 9, p = "head", r = -9, e = "out"},
        {t = 18, p = "head", r = -4}
    },
    events = {{t = 7, n = "hit"}}
}
-- run_place —— 移动/跳跃时放置（腿跟随移动，上半身叠动作）
Anim.run_place = {
    n = "run_place",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 0, p = "armR", r = 10, e = "out"},
        {t = 4, p = "armR", r = -40, e = "out"},
        {t = 9, p = "armR", r = -30, e = "in_out"},
        {t = 14, p = "armR", r = 10},
        {t = 0, p = "armL", r = 5, e = "out"},
        {t = 4, p = "armL", r = -18, e = "out"},
        {t = 9, p = "armL", r = -12, e = "in_out"},
        {t = 14, p = "armL", r = 5},
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 4, p = "body", r = 4, x = 0.01, y = 0, e = "out"},
        {t = 14, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = -2},
        {t = 4, p = "head", r = -6, e = "out"},
        {t = 14, p = "head", r = -2}
    },
    events = {{t = 4, n = "put"}}
}
-- jump_mine —— 移动/跳跃时挖掘（腿跟随移动，上半身叠动作）
Anim.jump_mine = {
    n = "jump_mine",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "armR", r = 70, e = "in_out"},
        {t = 5, p = "armR", r = -55, e = "out"},
        {t = 9, p = "armR", r = -70, e = "in"},
        {t = 14, p = "armR", r = 20, e = "in_out"},
        {t = 18, p = "armR", r = 70},
        {t = 0, p = "armL", r = 15, e = "in_out"},
        {t = 5, p = "armL", r = -20, e = "out"},
        {t = 9, p = "armL", r = -25, e = "in"},
        {t = 14, p = "armL", r = 5, e = "in_out"},
        {t = 18, p = "armL", r = 15},
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 9, p = "body", r = 8, x = 0.01, y = -0.02, e = "out"},
        {t = 18, p = "body", r = 2, x = 0, y = 0},
        {t = 0, p = "head", r = -4},
        {t = 9, p = "head", r = -9, e = "out"},
        {t = 18, p = "head", r = -4}
    },
    events = {{t = 7, n = "hit"}}
}
-- jump_place —— 移动/跳跃时放置（腿跟随移动，上半身叠动作）
Anim.jump_place = {
    n = "jump_place",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 8, p = "body", r = 0, x = 0, y = 0},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 24, p = "body", r = 0, x = 0, y = 0},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 0, p = "armR", r = 10, e = "out"},
        {t = 4, p = "armR", r = -40, e = "out"},
        {t = 9, p = "armR", r = -30, e = "in_out"},
        {t = 14, p = "armR", r = 10},
        {t = 0, p = "armL", r = 5, e = "out"},
        {t = 4, p = "armL", r = -18, e = "out"},
        {t = 9, p = "armL", r = -12, e = "in_out"},
        {t = 14, p = "armL", r = 5},
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 4, p = "body", r = 4, x = 0.01, y = 0, e = "out"},
        {t = 14, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = -2},
        {t = 4, p = "head", r = -6, e = "out"},
        {t = 14, p = "head", r = -2}
    },
    events = {{t = 4, n = "put"}}
}
-- crouch_mine —— 蹲着挖掘：保持蹲姿，只动右臂
Anim.crouch_mine = {
    n = "crouch_mine",
    T = 18,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 18, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 18, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "armR", r = 30, x = -0.01, y = -0.09, e = "in_out"},
        {t = 5, p = "armR", r = -70, x = -0.01, y = -0.09, e = "out"},
        {t = 9, p = "armR", r = -88, x = -0.01, y = -0.09, e = "in"},
        {t = 14, p = "armR", r = -10, x = -0.01, y = -0.09, e = "in_out"},
        {t = 18, p = "armR", r = 30, x = -0.01, y = -0.09},
        {t = 0, p = "armL", r = -35, x = -0.01, y = -0.09, e = "in_out"},
        {t = 5, p = "armL", r = -50, x = -0.01, y = -0.09, e = "out"},
        {t = 9, p = "armL", r = -55, x = -0.01, y = -0.09, e = "in"},
        {t = 14, p = "armL", r = -42, x = -0.01, y = -0.09, e = "in_out"},
        {t = 18, p = "armL", r = -35, x = -0.01, y = -0.09},
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 9, p = "body", r = 39, x = -0.29, y = -0.17, e = "out"},
        {t = 18, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 0, p = "head", r = 4},
        {t = 9, p = "head", r = -2, e = "out"},
        {t = 18, p = "head", r = 4}
    },
    events = {{t = 9, n = "hit"}}
}
-- crouch_place —— 蹲着放置：保持蹲姿，右手向前送出
Anim.crouch_place = {
    n = "crouch_place",
    T = 14,
    lp = false,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 18, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 18, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "armR", r = -35, x = -0.01, y = -0.09, e = "out"},
        {t = 4, p = "armR", r = -75, x = -0.01, y = -0.09, e = "out"},
        {t = 9, p = "armR", r = -60, x = -0.01, y = -0.09, e = "in_out"},
        {t = 14, p = "armR", r = -35, x = -0.01, y = -0.09},
        {t = 0, p = "armL", r = -35, x = -0.01, y = -0.09, e = "out"},
        {t = 4, p = "armL", r = -50, x = -0.01, y = -0.09, e = "out"},
        {t = 14, p = "armL", r = -35, x = -0.01, y = -0.09},
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 4, p = "body", r = 38, x = -0.29, y = -0.15, e = "out"},
        {t = 14, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 0, p = "head", r = 4},
        {t = 4, p = "head", r = 0, e = "out"},
        {t = 14, p = "head", r = 4}
    },
    events = {{t = 4, n = "put"}}
}
-- walk_swing —— 走路时挥剑（腿跟随移动，上半身叠挥砍）
Anim.walk_swing = {
    n = "walk_swing",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
-- 主手：半周期一刀
        {t = 0,  p = "armR", r = 95, e = "out"},
        {t = 4,  p = "armR", r = 10, e = "in"},
        {t = 7,  p = "armR", r = -80, e = "in"},
        {t = 11, p = "armR", r = -20, e = "in_out"},
        {t = 16, p = "armR", r = 95, e = "out"},
        {t = 20, p = "armR", r = 10, e = "in"},
        {t = 23, p = "armR", r = -80, e = "in"},
        {t = 27, p = "armR", r = -20, e = "in_out"},
        {t = 32, p = "armR", r = 95},
-- 副手：反相小幅摆动
        {t = 0,  p = "armL", r = -25, e = "in_out"},
        {t = 7,  p = "armL", r = 25, e = "in_out"},
        {t = 16, p = "armL", r = -25, e = "in_out"},
        {t = 23, p = "armL", r = 25, e = "in_out"},
        {t = 32, p = "armL", r = -25},
-- 躯干：出刀瞬间前倾 + 前压（打击感核心）
        {t = 0,  p = "body", r = 2, x = 0, y = -0.068},
        {t = 7,  p = "body", r = 14, x = 0.025, y = -0.068, e = "out"},
        {t = 10, p = "body", r = 2, x = 0, y = -0.068, e = "in_out"},
        {t = 16, p = "body", r = 2, x = 0, y = -0.068},
        {t = 23, p = "body", r = 14, x = 0.025, y = -0.068, e = "out"},
        {t = 26, p = "body", r = 2, x = 0, y = -0.068, e = "in_out"},
        {t = 32, p = "body", r = 2, x = 0, y = -0.068},
-- 头：出刀时低头盯目标
        {t = 0,  p = "head", r = -1.5},
        {t = 7,  p = "head", r = -9, e = "out"},
        {t = 16, p = "head", r = -1.5},
        {t = 23, p = "head", r = -9, e = "out"},
        {t = 32, p = "head", r = -1.5}
    },
    events = {{t = 7, n = "swing"}, {t = 23, n = "swing"}}
}
-- run_swing —— 跑步时挥剑（腿跟随移动，上半身叠挥砍）
Anim.run_swing = {
    n = "run_swing",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
-- 主手：半周期一刀
        {t = 0,  p = "armR", r = 95, e = "out"},
        {t = 4,  p = "armR", r = 10, e = "in"},
        {t = 7,  p = "armR", r = -80, e = "in"},
        {t = 11, p = "armR", r = -20, e = "in_out"},
        {t = 16, p = "armR", r = 95, e = "out"},
        {t = 20, p = "armR", r = 10, e = "in"},
        {t = 23, p = "armR", r = -80, e = "in"},
        {t = 27, p = "armR", r = -20, e = "in_out"},
        {t = 32, p = "armR", r = 95},
-- 副手：反相小幅摆动
        {t = 0,  p = "armL", r = -25, e = "in_out"},
        {t = 7,  p = "armL", r = 25, e = "in_out"},
        {t = 16, p = "armL", r = -25, e = "in_out"},
        {t = 23, p = "armL", r = 25, e = "in_out"},
        {t = 32, p = "armL", r = -25},
-- 躯干：出刀瞬间前倾 + 前压（打击感核心）
        {t = 0,  p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 7,  p = "body", r = 14, x = 0.025, y = -0.02, e = "out"},
        {t = 10, p = "body", r = 1.5, x = 0, y = -0.02, e = "in_out"},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.02},
        {t = 23, p = "body", r = 14, x = 0.025, y = -0.02, e = "out"},
        {t = 26, p = "body", r = 1.5, x = 0, y = -0.02, e = "in_out"},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.02},
-- 头：出刀时低头盯目标
        {t = 0,  p = "head", r = 3},
        {t = 7,  p = "head", r = -9, e = "out"},
        {t = 16, p = "head", r = 3},
        {t = 23, p = "head", r = -9, e = "out"},
        {t = 32, p = "head", r = 3}
    },
    events = {{t = 7, n = "swing"}, {t = 23, n = "swing"}}
}
-- jump_swing —— 跳跃/空中时挥剑（腿跟随移动，上半身叠挥砍）
Anim.jump_swing = {
    n = "jump_swing",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
-- 主手：半周期一刀
        {t = 0,  p = "armR", r = 95, e = "out"},
        {t = 4,  p = "armR", r = 10, e = "in"},
        {t = 7,  p = "armR", r = -80, e = "in"},
        {t = 11, p = "armR", r = -20, e = "in_out"},
        {t = 16, p = "armR", r = 95, e = "out"},
        {t = 20, p = "armR", r = 10, e = "in"},
        {t = 23, p = "armR", r = -80, e = "in"},
        {t = 27, p = "armR", r = -20, e = "in_out"},
        {t = 32, p = "armR", r = 95},
-- 副手：反相小幅摆动
        {t = 0,  p = "armL", r = -25, e = "in_out"},
        {t = 7,  p = "armL", r = 25, e = "in_out"},
        {t = 16, p = "armL", r = -25, e = "in_out"},
        {t = 23, p = "armL", r = 25, e = "in_out"},
        {t = 32, p = "armL", r = -25},
-- 躯干：出刀瞬间前倾 + 前压（打击感核心）
        {t = 0,  p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 7,  p = "body", r = 14, x = 0.025, y = -0.068, e = "out"},
        {t = 10, p = "body", r = 1.5, x = 0, y = -0.068, e = "in_out"},
        {t = 16, p = "body", r = 1.5, x = 0, y = -0.068},
        {t = 23, p = "body", r = 14, x = 0.025, y = -0.068, e = "out"},
        {t = 26, p = "body", r = 1.5, x = 0, y = -0.068, e = "in_out"},
        {t = 32, p = "body", r = 1.5, x = 0, y = -0.068},
-- 头：出刀时低头盯目标
        {t = 0,  p = "head", r = -1.5},
        {t = 7,  p = "head", r = -9, e = "out"},
        {t = 16, p = "head", r = -1.5},
        {t = 23, p = "head", r = -9, e = "out"},
        {t = 32, p = "head", r = -1.5}
    },
    events = {{t = 7, n = "swing"}, {t = 23, n = "swing"}}
}
-- crouch_walk_swing —— 蹲走时挥剑（腿跟随移动，上半身叠挥砍）
Anim.crouch_walk_swing = {
    n = "crouch_walk_swing",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
-- 主手：半周期一刀
        {t = 0,  p = "armR", r = 95, e = "out"},
        {t = 4,  p = "armR", r = 10, e = "in"},
        {t = 7,  p = "armR", r = -80, e = "in"},
        {t = 11, p = "armR", r = -20, e = "in_out"},
        {t = 16, p = "armR", r = 95, e = "out"},
        {t = 20, p = "armR", r = 10, e = "in"},
        {t = 23, p = "armR", r = -80, e = "in"},
        {t = 27, p = "armR", r = -20, e = "in_out"},
        {t = 32, p = "armR", r = 95},
-- 副手：反相小幅摆动
        {t = 0,  p = "armL", r = -25, e = "in_out"},
        {t = 7,  p = "armL", r = 25, e = "in_out"},
        {t = 16, p = "armL", r = -25, e = "in_out"},
        {t = 23, p = "armL", r = 25, e = "in_out"},
        {t = 32, p = "armL", r = -25},
-- 躯干：出刀瞬间前倾 + 前压（打击感核心）
        {t = 0,  p = "body", r = 35, x = 0, y = -0.15},
        {t = 7,  p = "body", r = 14, x = 0.025, y = -0.15, e = "out"},
        {t = 10, p = "body", r = 35, x = 0, y = -0.15, e = "in_out"},
        {t = 16, p = "body", r = 35, x = 0, y = -0.15},
        {t = 23, p = "body", r = 14, x = 0.025, y = -0.15, e = "out"},
        {t = 26, p = "body", r = 35, x = 0, y = -0.15, e = "in_out"},
        {t = 32, p = "body", r = 35, x = 0, y = -0.15},
-- 头：出刀时低头盯目标
        {t = 0,  p = "head", r = 4},
        {t = 7,  p = "head", r = -9, e = "out"},
        {t = 16, p = "head", r = 4},
        {t = 23, p = "head", r = -9, e = "out"},
        {t = 32, p = "head", r = 4}
    },
    events = {{t = 7, n = "swing"}, {t = 23, n = "swing"}}
}
-- crouch_walk_mine —— 移动/跳跃时挖掘（腿跟随移动，上半身叠动作）
Anim.crouch_walk_mine = {
    n = "crouch_walk_mine",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 8, p = "body", r = 36, x = -0.3, y = -0.17, e = "out"},
        {t = 16, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 24, p = "body", r = 36, x = -0.3, y = -0.17, e = "out"},
        {t = 32, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 0, p = "armR", r = 70, e = "in_out"},
        {t = 5, p = "armR", r = -55, e = "out"},
        {t = 9, p = "armR", r = -70, e = "in"},
        {t = 14, p = "armR", r = 20, e = "in_out"},
        {t = 18, p = "armR", r = 70},
        {t = 0, p = "armL", r = 15, e = "in_out"},
        {t = 5, p = "armL", r = -20, e = "out"},
        {t = 9, p = "armL", r = -25, e = "in"},
        {t = 14, p = "armL", r = 5, e = "in_out"},
        {t = 18, p = "armL", r = 15},
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 9, p = "body", r = 8, x = 0.01, y = -0.02, e = "out"},
        {t = 18, p = "body", r = 2, x = 0, y = 0},
        {t = 0, p = "head", r = -4},
        {t = 9, p = "head", r = -9, e = "out"},
        {t = 18, p = "head", r = -4}
    },
    events = {{t = 8, n = "hit"}}
}
-- crouch_walk_place —— 移动/跳跃时放置（腿跟随移动，上半身叠动作）
Anim.crouch_walk_place = {
    n = "crouch_walk_place",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 8, p = "body", r = 36, x = -0.3, y = -0.17, e = "out"},
        {t = 16, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 24, p = "body", r = 36, x = -0.3, y = -0.17, e = "out"},
        {t = 32, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 0, p = "armR", r = 10, e = "out"},
        {t = 4, p = "armR", r = -40, e = "out"},
        {t = 9, p = "armR", r = -30, e = "in_out"},
        {t = 14, p = "armR", r = 10},
        {t = 0, p = "armL", r = 5, e = "out"},
        {t = 4, p = "armL", r = -18, e = "out"},
        {t = 9, p = "armL", r = -12, e = "in_out"},
        {t = 14, p = "armL", r = 5},
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 4, p = "body", r = 4, x = 0.01, y = 0, e = "out"},
        {t = 14, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = -2},
        {t = 4, p = "head", r = -6, e = "out"},
        {t = 14, p = "head", r = -2}
    },
    events = {{t = 8, n = "put"}}
}
-- die —— 死亡：向前扑倒，脸朝下趴在地上（不循环，停在末帧）
Anim.die = {
    n = "die",
    T = 28,
    lp = false,
    hd = true,
    keys = {
-- 躯干：受击一僵（轻微后仰）-> 失去支撑向前扑 -> 砸地 -> 轻微回弹 -> 趴平
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 3, p = "body", r = -7, x = 0.02, y = 0, e = "out"},
        {t = 7, p = "body", r = 20, x = -0.01, y = -0.07, e = "in"},
        {t = 13, p = "body", r = 64, x = -0.04, y = -0.38, e = "in"},
        {t = 17, p = "body", r = 88, x = -0.05, y = -0.55, e = "out"},
        {t = 20, p = "body", r = 83, x = -0.05, y = -0.525, e = "in_out"},
        {t = 28, p = "body", r = 86, x = -0.05, y = -0.55},
-- 头：先被甩得往后一顿（鞭梢效应），再跟着躯干前扑，最后脸贴地
        {t = 0, p = "head", r = 0},
        {t = 3, p = "head", r = -12, e = "out"},
        {t = 9, p = "head", r = 12, e = "in"},
        {t = 17, p = "head", r = 86, e = "out"},
        {t = 20, p = "head", r = 82, e = "in_out"},
        {t = 28, p = "head", r = 91},
-- 前臂（armR）：被打得向后一甩，然后随身体前扑，最后摊在头前
        {t = 0, p = "armR", r = 0},
        {t = 4, p = "armR", r = -28, e = "out"},
        {t = 10, p = "armR", r = 25, e = "in"},
        {t = 17, p = "armR", r = 76, e = "out"},
        {t = 22, p = "armR", r = 90, e = "in_out"},
        {t = 28, p = "armR", r = 90},
-- 后臂（armL）：比前臂慢半拍，落点也略微错开，避免两只手完全重合
        {t = 0, p = "armL", r = 0},
        {t = 6, p = "armL", r = -20, e = "out"},
        {t = 13, p = "armL", r = 18, e = "in"},
        {t = 20, p = "armL", r = 70, e = "out"},
        {t = 24, p = "armL", r = 84, e = "in_out"},
        {t = 28, p = "armL", r = 78},
-- 腿：扑倒时先向后踢一下，随后拖在身后趴平（raw 负值 = 转向后方）
        {t = 0, p = "legL", r = 0},
        {t = 5, p = "legL", r = 16, e = "out"},
        {t = 11, p = "legL", r = -38, e = "in"},
        {t = 17, p = "legL", r = -74, e = "out"},
        {t = 21, p = "legL", r = -86, e = "in_out"},
        {t = 28, p = "legL", r = -90},
        {t = 0, p = "legR", r = 0},
        {t = 7, p = "legR", r = 10, e = "out"},
        {t = 13, p = "legR", r = -30, e = "in"},
        {t = 19, p = "legR", r = -68, e = "out"},
        {t = 23, p = "legR", r = -84, e = "in_out"},
        {t = 28, p = "legR", r = -88}
    }
}
-- draw —— 拉弓
Anim.draw = {
    n = "draw",
    T = 14,
    lp = false,
    hd = true,
    keys = {
-- 右臂（armR）：抬起并前伸托住弓，之后保持不动
        {t = 0, p = "armR", r = 22, e = "out"},
        {t = 6, p = "armR", r = 56, e = "out"},
        {t = 10, p = "armR", r = 58, e = "in_out"},
        {t = 14, p = "armR", r = 58},
-- 左臂（armL）：与右臂**完全同值**
        {t = 0, p = "armL", r = 22, e = "out"},
        {t = 6, p = "armL", r = 56, e = "out"},
        {t = 10, p = "armL", r = 58, e = "in_out"},
        {t = 14, p = "armL", r = 58},
-- 躯干：略微后仰（拉弓反作用力）+ 往持弓侧送一点，之后保持
        {t = 0, p = "body", r = -2, x = 0.01, y = 0},
        {t = 6, p = "body", r = -5, x = 0.02, y = 0.01, e = "out"},
        {t = 14, p = "body", r = -6, x = 0.02, y = 0.01},
-- 头：低头瞄向目标，保持
        {t = 0, p = "head", r = -2},
        {t = 6, p = "head", r = -7, e = "out"},
        {t = 14, p = "head", r = -8}
    }
}
-- 持盾（block 系列）
Anim.block = {
    n = "block",
    T = 10,
    lp = false,
    hd = true,
    keys = {
-- 双臂抬到身前：右臂略高（主手举盾），左臂略低（扶住盾内侧）
        {t = 0, p = "armR", r = 30, e = "out"},
        {t = 6, p = "armR", r = 52, e = "out"},
        {t = 10, p = "armR", r = 54},
        {t = 0, p = "armL", r = 18, e = "out"},
        {t = 6, p = "armL", r = 38, e = "out"},
        {t = 10, p = "armL", r = 40},
-- 躯干：微微前倾 + 下沉一点（把重心压低，盾才好挡）
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 6, p = "body", r = -4, x = -0.02, y = -0.03, e = "out"},
        {t = 10, p = "body", r = -5, x = -0.02, y = -0.03},
-- 头：稍微低一点，视线越过盾沿
        {t = 0, p = "head", r = 0},
        {t = 10, p = "head", r = -3, e = "out"},
-- 腿：站姿不动（与 idle 一致，避免和 idle 之间切换时腿部抽一下）
        {t = 0, p = "legL", r = 0}, {t = 10, p = "legL", r = 0},
        {t = 0, p = "legR", r = 0}, {t = 10, p = "legR", r = 0}
    }
}
-- walk_block —— 举着盾走：腿走 walk 的幅度，上半身保持 block 姿势
Anim.walk_block = {
    n = "walk_block",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
-- 双臂：全程固定举盾角度（不随步伐摆 —— 摆起来盾就在身前乱晃）
        {t = 0, p = "armR", r = 54}, {t = 32, p = "armR", r = 54},
        {t = 0, p = "armL", r = 40}, {t = 32, p = "armL", r = 40},
-- 躯干：block 的 -5° / -0.03 格为基准，腿张开时再多沉一点（贴地补偿）
        {t = 0, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 8, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 16, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 24, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 32, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 0, p = "head", r = -3}, {t = 32, p = "head", r = -3}
    },
    events = {{t = 0, n = "step"}, {t = 16, n = "step"}}
}
-- run_block —— 举盾"跑"：理论上不可达（持盾时 control.lua 强制蹲速、禁跑），
-- 留一份兜底，避免以后有人改了 MoveLockToCrouch 之后跑起来突然回退成 walk_block
Anim.run_block = {
    n = "run_block",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armR", r = 54}, {t = 32, p = "armR", r = 54},
        {t = 0, p = "armL", r = 40}, {t = 32, p = "armL", r = 40},
        {t = 0, p = "body", r = -3, x = -0.02, y = -0.07},
        {t = 8, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 16, p = "body", r = -3, x = -0.02, y = -0.07},
        {t = 24, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 32, p = "body", r = -3, x = -0.02, y = -0.07},
        {t = 0, p = "head", r = -3}, {t = 32, p = "head", r = -3}
    },
    events = {{t = 0, n = "step"}, {t = 10, n = "step"}}
}
-- crouch_block —— 蹲着举盾：下蹲姿势 + 手往前护住（角度比站姿低）
Anim.crouch_block = {
    n = "crouch_block",
    T = 10,
    lp = false,
    hd = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legL", r = 0, x = 0.04, y = 0.1, e = "out"},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legR", r = 0, x = 0.04, y = 0.1, e = "out"},
-- 蹲着时身体已经前倾 35°，手臂再抬 54° 会穿到身后，所以降到 40/28
        {t = 0, p = "armR", r = 20, x = -0.01, y = -0.09},
        {t = 5, p = "armR", r = 40, x = -0.01, y = -0.09, e = "out"},
        {t = 0, p = "armL", r = 12, x = -0.01, y = -0.09},
        {t = 5, p = "armL", r = 28, x = -0.01, y = -0.09, e = "out"},
-- 躯干：crouch 的 35° / -0.15 格为准，再前压 2° 表示"把盾架起来"
        {t = 0, p = "body", r = 0, x = -0.3, y = -0.15},
        {t = 1, p = "body", r = 37, x = -0.32, y = -0.16, e = "out"},
        {t = 10, p = "body", r = 37, x = -0.32, y = -0.16},
        {t = 0, p = "head", r = 0},
        {t = 10, p = "head", r = 2, e = "out"}
    }
}
-- crouch_walk_block —— 蹲着举盾移动（持盾"跑"的实际表现）
Anim.crouch_walk_block = {
    n = "crouch_walk_block",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
-- 双臂固定护在身前（与 crouch_block 同值）
        {t = 0, p = "armR", r = 40, x = -0.01, y = -0.09},
        {t = 32, p = "armR", r = 40, x = -0.01, y = -0.09},
        {t = 0, p = "armL", r = 28, x = -0.01, y = -0.09},
        {t = 32, p = "armL", r = 28, x = -0.01, y = -0.09},
        {t = 0, p = "body", r = 37, x = -0.32, y = -0.16, e = "in_out"},
        {t = 8, p = "body", r = 38, x = -0.32, y = -0.18, e = "in_out"},
        {t = 16, p = "body", r = 37, x = -0.32, y = -0.16, e = "in_out"},
        {t = 24, p = "body", r = 38, x = -0.32, y = -0.18, e = "in_out"},
        {t = 32, p = "body", r = 37, x = -0.32, y = -0.16},
        {t = 0, p = "head", r = 2}, {t = 32, p = "head", r = 2}
    },
    events = {{t = 8, n = "step"}, {t = 24, n = "step"}}
}
-- jump_block —— 举盾起跳：腿腾空摆，双臂保持举盾
Anim.jump_block = {
    n = "jump_block",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armR", r = 54}, {t = 32, p = "armR", r = 54},
        {t = 0, p = "armL", r = 40}, {t = 32, p = "armL", r = 40},
        {t = 0, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 8, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 16, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 24, p = "body", r = -5, x = -0.02, y = -0.03},
        {t = 32, p = "body", r = -4, x = -0.02, y = -0.05},
        {t = 0, p = "head", r = -3}, {t = 32, p = "head", r = -3}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
-- 拉弓时的移动动画（draw 的移动变体）
Anim.walk_draw = {
    n = "walk_draw",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
-- 双臂保持 draw 的托弓角度（58），不随步伐摆动
        {t = 0, p = "armR", r = 58}, {t = 32, p = "armR", r = 58},
        {t = 0, p = "armL", r = 58}, {t = 32, p = "armL", r = 58},
-- 躯干：draw 的 -6° 后仰为准，腿张开帧再多沉一点
        {t = 0, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 8, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 16, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 24, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 32, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 0, p = "head", r = -8}, {t = 32, p = "head", r = -8}
    },
    events = {{t = 0, n = "step"}, {t = 16, n = "step"}}
}
Anim.run_draw = {
    n = "run_draw",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armR", r = 58}, {t = 32, p = "armR", r = 58},
        {t = 0, p = "armL", r = 58}, {t = 32, p = "armL", r = 58},
        {t = 0, p = "body", r = -4, x = 0.02, y = -0.04},
        {t = 8, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 16, p = "body", r = -4, x = 0.02, y = -0.04},
        {t = 24, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 32, p = "body", r = -4, x = 0.02, y = -0.04},
        {t = 0, p = "head", r = -8}, {t = 32, p = "head", r = -8}
    },
    events = {{t = 0, n = "step"}, {t = 10, n = "step"}}
}
Anim.crouch_draw = {
    n = "crouch_draw",
    T = 14,
    lp = false,
    hd = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legL", r = 0, x = 0.04, y = 0.1, e = "out"},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 5, p = "legR", r = 0, x = 0.04, y = 0.1, e = "out"},
-- 蹲姿前倾 35°，托弓角从 58 降到 30（否则手臂穿到身体后面）
        {t = 0, p = "armR", r = 22, x = -0.01, y = -0.09},
        {t = 6, p = "armR", r = 30, x = -0.01, y = -0.09, e = "out"},
        {t = 14, p = "armR", r = 30, x = -0.01, y = -0.09},
        {t = 0, p = "armL", r = 22, x = -0.01, y = -0.09},
        {t = 6, p = "armL", r = 30, x = -0.01, y = -0.09, e = "out"},
        {t = 14, p = "armL", r = 30, x = -0.01, y = -0.09},
        {t = 0, p = "body", r = 35, x = -0.3, y = -0.15},
        {t = 6, p = "body", r = 34, x = -0.29, y = -0.14, e = "out"},
        {t = 14, p = "body", r = 34, x = -0.29, y = -0.14},
        {t = 0, p = "head", r = 0},
        {t = 14, p = "head", r = -6, e = "out"}
    }
}
Anim.crouch_walk_draw = {
    n = "crouch_walk_draw",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legL", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legL", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legL", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legL", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 8, p = "legR", r = -22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 16, p = "legR", r = 0, x = 0.04, y = 0.1, e = "in_out"},
        {t = 24, p = "legR", r = 22, x = 0.04, y = 0.1, e = "in_out"},
        {t = 32, p = "legR", r = 0, x = 0.04, y = 0.1},
        {t = 0, p = "armR", r = 30, x = -0.01, y = -0.09},
        {t = 32, p = "armR", r = 30, x = -0.01, y = -0.09},
        {t = 0, p = "armL", r = 30, x = -0.01, y = -0.09},
        {t = 32, p = "armL", r = 30, x = -0.01, y = -0.09},
        {t = 0, p = "body", r = 34, x = -0.29, y = -0.14, e = "in_out"},
        {t = 8, p = "body", r = 35, x = -0.29, y = -0.16, e = "in_out"},
        {t = 16, p = "body", r = 34, x = -0.29, y = -0.14, e = "in_out"},
        {t = 24, p = "body", r = 35, x = -0.29, y = -0.16, e = "in_out"},
        {t = 32, p = "body", r = 34, x = -0.29, y = -0.14},
        {t = 0, p = "head", r = -6}, {t = 32, p = "head", r = -6}
    },
    events = {{t = 8, n = "step"}, {t = 24, n = "step"}}
}
Anim.jump_draw = {
    n = "jump_draw",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armR", r = 58}, {t = 32, p = "armR", r = 58},
        {t = 0, p = "armL", r = 58}, {t = 32, p = "armL", r = 58},
        {t = 0, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 8, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 16, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 24, p = "body", r = -6, x = 0.02, y = 0.01},
        {t = 32, p = "body", r = -5, x = 0.02, y = -0.02},
        {t = 0, p = "head", r = -8}, {t = 32, p = "head", r = -8}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
-- spear_idle —— 长矛待机：枪尖斜朝前，身体随呼吸轻微起伏
Anim.spear_idle = {
    n = "spear_idle",
    T = 80,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 2, x = 0, y = 0},
        {t = 40, p = "body", r = 2, x = 0, y = 0.014},
        {t = 80, p = "body", r = 2, x = 0, y = 0},
        {t = 0, p = "head", r = -1}, {t = 40, p = "head", r = 0},
        {t = 80, p = "head", r = -1},
        {t = 0, p = "armR", r = 8}, {t = 40, p = "armR", r = 10},
        {t = 80, p = "armR", r = 8},
        {t = 0, p = "armL", r = -4}, {t = 40, p = "armL", r = -6},
        {t = 80, p = "armL", r = -4},
        {t = 0, p = "legL", r = 0}, {t = 80, p = "legL", r = 0},
        {t = 0, p = "legR", r = 0}, {t = 80, p = "legR", r = 0}
    }
}
-- spear_charge_1 —— 冲锋压制段：身体直立微前倾（需求：冲锋不蹲下），枪尖由姿态层锁在近水平
Anim.spear_charge_1 = {
    n = "spear_charge_1",
    T = 20,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 6, x = -0.05, y = -0.02},
        {t = 10, p = "body", r = 7, x = -0.05, y = -0.025},
        {t = 20, p = "body", r = 6, x = -0.05, y = -0.02},
        {t = 0, p = "legL", r = 4, x = 0.02, y = 0.02},
        {t = 20, p = "legL", r = 4, x = 0.02, y = 0.02},
        {t = 0, p = "legR", r = -4, x = 0.02, y = 0.02},
        {t = 20, p = "legR", r = -4, x = 0.02, y = 0.02},
        {t = 0, p = "armR", r = 12}, {t = 10, p = "armR", r = 14},
        {t = 20, p = "armR", r = 12},
        {t = 0, p = "armL", r = -20}, {t = 20, p = "armL", r = -20},
        {t = 0, p = "head", r = -2}, {t = 20, p = "head", r = -2}
    }
}
-- spear_charge_2 —— 冲锋疲劳段：身体直立，疲劳感由手臂张力体现
Anim.spear_charge_2 = {
    n = "spear_charge_2",
    T = 20,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 4, x = -0.03, y = -0.015},
        {t = 10, p = "body", r = 5, x = -0.03, y = -0.02},
        {t = 20, p = "body", r = 4, x = -0.03, y = -0.015},
        {t = 0, p = "legL", r = 3, x = 0.015, y = 0.015},
        {t = 20, p = "legL", r = 3, x = 0.015, y = 0.015},
        {t = 0, p = "legR", r = -3, x = 0.015, y = 0.015},
        {t = 20, p = "legR", r = -3, x = 0.015, y = 0.015},
        {t = 0, p = "armR", r = 8}, {t = 10, p = "armR", r = 10},
        {t = 20, p = "armR", r = 8},
        {t = 0, p = "armL", r = -16}, {t = 20, p = "armL", r = -16},
        {t = 0, p = "head", r = -1}, {t = 20, p = "head", r = -1}
    }
}
-- spear_charge_3 —— 冲锋脱力段：身体直立，脱力感由手臂张力体现
Anim.spear_charge_3 = {
    n = "spear_charge_3",
    T = 20,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 3, x = -0.02, y = -0.01},
        {t = 10, p = "body", r = 4, x = -0.02, y = -0.012},
        {t = 20, p = "body", r = 3, x = -0.02, y = -0.01},
        {t = 0, p = "legL", r = 2, x = 0.01, y = 0.01},
        {t = 20, p = "legL", r = 2, x = 0.01, y = 0.01},
        {t = 0, p = "legR", r = -2, x = 0.01, y = 0.01},
        {t = 20, p = "legR", r = -2, x = 0.01, y = 0.01},
        {t = 0, p = "armR", r = 4}, {t = 10, p = "armR", r = 6},
        {t = 20, p = "armR", r = 4},
        {t = 0, p = "armL", r = -12}, {t = 20, p = "armL", r = -12},
        {t = 0, p = "head", r = -1}, {t = 20, p = "head", r = -1}
    }
}
-- spear_charge_walk_1 —— 冲锋移动（压制段）：腿走 walk 的幅度，上半身直立微前倾
Anim.spear_charge_walk_1 = {
    n = "spear_charge_walk_1",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "body", r = 5, x = -0.04, y = -0.015, e = "in_out"},
        {t = 8, p = "body", r = 5, x = -0.04, y = -0.005, e = "in_out"},
        {t = 16, p = "body", r = 5, x = -0.04, y = -0.015, e = "in_out"},
        {t = 24, p = "body", r = 5, x = -0.04, y = -0.005, e = "in_out"},
        {t = 32, p = "body", r = 5, x = -0.04, y = -0.015},
        {t = 0, p = "armR", r = 12}, {t = 32, p = "armR", r = 12},
        {t = 0, p = "armL", r = -18}, {t = 32, p = "armL", r = -18},
        {t = 0, p = "head", r = -2}, {t = 32, p = "head", r = -2}
    }
}
-- spear_charge_walk_2 —— 冲锋移动（疲劳段）
Anim.spear_charge_walk_2 = {
    n = "spear_charge_walk_2",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "body", r = 4, x = -0.03, y = -0.012, e = "in_out"},
        {t = 8, p = "body", r = 4, x = -0.03, y = -0.004, e = "in_out"},
        {t = 16, p = "body", r = 4, x = -0.03, y = -0.012, e = "in_out"},
        {t = 24, p = "body", r = 4, x = -0.03, y = -0.004, e = "in_out"},
        {t = 32, p = "body", r = 4, x = -0.03, y = -0.012},
        {t = 0, p = "armR", r = 8}, {t = 32, p = "armR", r = 8},
        {t = 0, p = "armL", r = -14}, {t = 32, p = "armL", r = -14},
        {t = 0, p = "head", r = -1}, {t = 32, p = "head", r = -1}
    }
}
-- spear_charge_walk_3 —— 冲锋移动（脱力段）
Anim.spear_charge_walk_3 = {
    n = "spear_charge_walk_3",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 35, e = "in_out"},
        {t = 16, p = "legL", r = -35, e = "in_out"},
        {t = 32, p = "legL", r = 35},
        {t = 0, p = "legR", r = -35, e = "in_out"},
        {t = 16, p = "legR", r = 35, e = "in_out"},
        {t = 32, p = "legR", r = -35},
        {t = 0, p = "body", r = 3, x = -0.02, y = -0.01, e = "in_out"},
        {t = 8, p = "body", r = 3, x = -0.02, y = -0.003, e = "in_out"},
        {t = 16, p = "body", r = 3, x = -0.02, y = -0.01, e = "in_out"},
        {t = 24, p = "body", r = 3, x = -0.02, y = -0.003, e = "in_out"},
        {t = 32, p = "body", r = 3, x = -0.02, y = -0.01},
        {t = 0, p = "armR", r = 4}, {t = 32, p = "armR", r = 4},
        {t = 0, p = "armL", r = -10}, {t = 32, p = "armL", r = -10},
        {t = 0, p = "head", r = -1}, {t = 32, p = "head", r = -1}
    }
}
-- spear_charge_run_1/2/3 —— 冲锋**奔跑**（压制 / 疲劳 / 脱力）
-- 需求：冲锋状态要能区分奔跑。以前 run 借用 walk 变体（腿只有 35°，而 run 是
-- 60°），跑起来像原地快走。这里腿用 run 的幅度与周期，上半身保持冲锋姿态
-- （手臂锁定、躯干前倾），枪尖由姿态层按 anim 名统一锁水平。
Anim.spear_charge_run_1 = {
    n = "spear_charge_run_1",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armR", r = 12}, {t = 32, p = "armR", r = 12},
        {t = 0, p = "armL", r = -20}, {t = 32, p = "armL", r = -20},
        {t = 0, p = "body", r = 6, x = -0.05, y = -0.068, e = "in_out"},
        {t = 8, p = "body", r = 6, x = -0.05, y = 0, e = "in_out"},
        {t = 16, p = "body", r = 6, x = -0.05, y = -0.068, e = "in_out"},
        {t = 24, p = "body", r = 6, x = -0.05, y = 0, e = "in_out"},
        {t = 32, p = "body", r = 6, x = -0.05, y = -0.068},
        {t = 0, p = "head", r = -2}, {t = 32, p = "head", r = -2}
    }
}
Anim.spear_charge_run_2 = {
    n = "spear_charge_run_2",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armR", r = 8}, {t = 32, p = "armR", r = 8},
        {t = 0, p = "armL", r = -16}, {t = 32, p = "armL", r = -16},
        {t = 0, p = "body", r = 4, x = -0.03, y = -0.068, e = "in_out"},
        {t = 8, p = "body", r = 4, x = -0.03, y = 0, e = "in_out"},
        {t = 16, p = "body", r = 4, x = -0.03, y = -0.068, e = "in_out"},
        {t = 24, p = "body", r = 4, x = -0.03, y = 0, e = "in_out"},
        {t = 32, p = "body", r = 4, x = -0.03, y = -0.068},
        {t = 0, p = "head", r = -1}, {t = 32, p = "head", r = -1}
    }
}
Anim.spear_charge_run_3 = {
    n = "spear_charge_run_3",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 60, e = "in_out"},
        {t = 16, p = "legL", r = -60, e = "in_out"},
        {t = 32, p = "legL", r = 60},
        {t = 0, p = "legR", r = -60, e = "in_out"},
        {t = 16, p = "legR", r = 60, e = "in_out"},
        {t = 32, p = "legR", r = -60},
        {t = 0, p = "armR", r = 4}, {t = 32, p = "armR", r = 4},
        {t = 0, p = "armL", r = -12}, {t = 32, p = "armL", r = -12},
        {t = 0, p = "body", r = 3, x = -0.02, y = -0.068, e = "in_out"},
        {t = 8, p = "body", r = 3, x = -0.02, y = 0, e = "in_out"},
        {t = 16, p = "body", r = 3, x = -0.02, y = -0.068, e = "in_out"},
        {t = 24, p = "body", r = 3, x = -0.02, y = 0, e = "in_out"},
        {t = 32, p = "body", r = 3, x = -0.02, y = -0.068},
        {t = 0, p = "head", r = -1}, {t = 32, p = "head", r = -1}
    }
}
-- spear_charge_jump_1/2/3 —— 冲锋**起跳**（压制 / 疲劳 / 脱力）
-- 需求：跳跃冲锋要有独立姿势。以前 jump 落到"站姿冲锋"（两脚像踩在地上），
-- 空中看着很怪。腿用 jump 的腾空摆动（±20°），上半身保持冲锋姿态，
-- 躯干比站姿略后仰一点（腾空时重心在身后）。
Anim.spear_charge_jump_1 = {
    n = "spear_charge_jump_1",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armR", r = 12}, {t = 32, p = "armR", r = 12},
        {t = 0, p = "armL", r = -20}, {t = 32, p = "armL", r = -20},
        {t = 0, p = "body", r = 4, x = -0.04, y = -0.05},
        {t = 8, p = "body", r = 3, x = -0.04, y = -0.03},
        {t = 16, p = "body", r = 4, x = -0.04, y = -0.05},
        {t = 24, p = "body", r = 3, x = -0.04, y = -0.03},
        {t = 32, p = "body", r = 4, x = -0.04, y = -0.05},
        {t = 0, p = "head", r = -3}, {t = 32, p = "head", r = -3}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
Anim.spear_charge_jump_2 = {
    n = "spear_charge_jump_2",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armR", r = 8}, {t = 32, p = "armR", r = 8},
        {t = 0, p = "armL", r = -16}, {t = 32, p = "armL", r = -16},
        {t = 0, p = "body", r = 3, x = -0.03, y = -0.05},
        {t = 8, p = "body", r = 2, x = -0.03, y = -0.03},
        {t = 16, p = "body", r = 3, x = -0.03, y = -0.05},
        {t = 24, p = "body", r = 2, x = -0.03, y = -0.03},
        {t = 32, p = "body", r = 3, x = -0.03, y = -0.05},
        {t = 0, p = "head", r = -2}, {t = 32, p = "head", r = -2}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
Anim.spear_charge_jump_3 = {
    n = "spear_charge_jump_3",
    T = 32,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 20, e = "in_out"},
        {t = 16, p = "legL", r = -20, e = "in_out"},
        {t = 32, p = "legL", r = 20},
        {t = 0, p = "legR", r = -20, e = "in_out"},
        {t = 16, p = "legR", r = 20, e = "in_out"},
        {t = 32, p = "legR", r = -20},
        {t = 0, p = "armR", r = 4}, {t = 32, p = "armR", r = 4},
        {t = 0, p = "armL", r = -12}, {t = 32, p = "armL", r = -12},
        {t = 0, p = "body", r = 2, x = -0.02, y = -0.05},
        {t = 8, p = "body", r = 1, x = -0.02, y = -0.03},
        {t = 16, p = "body", r = 2, x = -0.02, y = -0.05},
        {t = 24, p = "body", r = 1, x = -0.02, y = -0.03},
        {t = 32, p = "body", r = 2, x = -0.02, y = -0.05},
        {t = 0, p = "head", r = -1}, {t = 32, p = "head", r = -1}
    },
    events = {{t = 16, n = "takeoff"}, {t = 32, n = "land"}}
}
-- spear_thrust —— 水平前刺：收枪 -> 前送 -> 回位（单次，枪尖由姿态层锁水平）
Anim.spear_thrust = {
    n = "spear_thrust",
    T = 16,
    lp = false,
    keys = {
        {t = 0, p = "armR", r = 0, e = "out"},
        {t = 2, p = "armR", r = -12, e = "out"},
        {t = 6, p = "armR", r = 62, e = "out"},
        {t = 10, p = "armR", r = 34, e = "in_out"},
        {t = 16, p = "armR", r = 0},
        {t = 0, p = "armL", r = 0},
        {t = 6, p = "armL", r = -26, e = "out"},
        {t = 16, p = "armL", r = 0},
        {t = 0, p = "body", r = 3},
        {t = 2, p = "body", r = 0},
        {t = 6, p = "body", r = 12, x = 0.07, y = -0.02, e = "out"},
        {t = 16, p = "body", r = 3},
        {t = 0, p = "legL", r = 0},
        {t = 6, p = "legL", r = 14, e = "out"},
        {t = 16, p = "legL", r = 0},
        {t = 0, p = "legR", r = 0},
        {t = 6, p = "legR", r = -14, e = "out"},
        {t = 16, p = "legR", r = 0},
        {t = 0, p = "head", r = -2},
        {t = 6, p = "head", r = -6, e = "out"},
        {t = 16, p = "head", r = -2}
    }
}
-- villager_idle —— 村民待机：手臂抬在身侧（38~42°），随呼吸轻微起伏。
-- 手臂挂点已沿躯干外缘让开（villager_skin.lua 的 ARM_LATERAL），
-- 抬到这个角度肩部仍与躯干贴合，不会露出缝。
Anim.villager_idle = {
    n = "villager_idle",
    T = 80,
    lp = true,
    keys = {
        {t = 0, p = "body", r = 0, x = 0, y = 0},
        {t = 20, p = "body", r = 0, x = 0, y = 0.008},
        {t = 40, p = "body", r = 0, x = 0, y = 0.013},
        {t = 60, p = "body", r = 0, x = 0, y = 0.008},
        {t = 80, p = "body", r = 0, x = 0, y = 0},
        {t = 0, p = "head", r = 0}, {t = 40, p = "head", r = 1},
        {t = 80, p = "head", r = 0},
        {t = 0, p = "armL", r = 38, e = "in_out"},
        {t = 40, p = "armL", r = 42, e = "in_out"},
        {t = 80, p = "armL", r = 38},
        {t = 0, p = "armR", r = 42, e = "in_out"},
        {t = 40, p = "armR", r = 38, e = "in_out"},
        {t = 80, p = "armR", r = 42},
        {t = 0, p = "legL", r = 0}, {t = 80, p = "legL", r = 0},
        {t = 0, p = "legR", r = 0}, {t = 80, p = "legR", r = 0}
    }
}
-- villager_walk —— 村民走路：与玩家 walk 同一套节拍（T=40 + in_out），
-- 步幅刻意压小（村民移动慢，大步幅像在跨栏），手臂在身侧小幅摆动，
-- 躯干下沉量仍按腿张角补偿，脚不浮不陷。
Anim.villager_walk = {
    n = "villager_walk",
    T = 40,
    lp = true,
    keys = {
        {t = 0, p = "legL", r = 14, e = "in_out"},
        {t = 20, p = "legL", r = -14, e = "in_out"},
        {t = 40, p = "legL", r = 14},
        {t = 0, p = "legR", r = -14, e = "in_out"},
        {t = 20, p = "legR", r = 14, e = "in_out"},
        {t = 40, p = "legR", r = -14},
        -- 手臂与腿反相摆动：基线与待机一致（38°），摆幅 5°
        {t = 0, p = "armL", r = 38, e = "in_out"},
        {t = 20, p = "armL", r = 43, e = "in_out"},
        {t = 40, p = "armL", r = 38},
        {t = 0, p = "armR", r = 43, e = "in_out"},
        {t = 20, p = "armR", r = 38, e = "in_out"},
        {t = 40, p = "armR", r = 43},
        -- 腿张开时躯干下沉（补偿腿变短），交叉时最高 —— 与玩家 walk 同一口径
        {t = 0, p = "body", r = 0.5, x = 0, y = -0.012},
        {t = 10, p = "body", r = 0, x = 0, y = 0},
        {t = 20, p = "body", r = 0.5, x = 0, y = -0.012},
        {t = 30, p = "body", r = 0, x = 0, y = 0},
        {t = 40, p = "body", r = 0.5, x = 0, y = -0.012},
        {t = 0, p = "head", r = -0.5}, {t = 40, p = "head", r = -0.5}
    },
    events = {{t = 0, n = "step"}, {t = 20, n = "step"}}
}

-- climb —— 爬梯（上下移动中）：双手上举交替抓梯、双腿交替蹬梯，躯干略微前倾
Anim.climb = {
    n = "climb",
    T = 28,
    lp = true,
    keys = {
        {t = 0, p = "armL", r = 148, e = "in_out"},
        {t = 14, p = "armL", r = 118, e = "in_out"},
        {t = 28, p = "armL", r = 148, e = "in_out"},
        {t = 0, p = "armR", r = 118, e = "in_out"},
        {t = 14, p = "armR", r = 148, e = "in_out"},
        {t = 28, p = "armR", r = 118, e = "in_out"},
        {t = 0, p = "legL", r = 38, e = "in_out"},
        {t = 14, p = "legL", r = 12, e = "in_out"},
        {t = 28, p = "legL", r = 38, e = "in_out"},
        {t = 0, p = "legR", r = 12, e = "in_out"},
        {t = 14, p = "legR", r = 38, e = "in_out"},
        {t = 28, p = "legR", r = 12, e = "in_out"},
        {t = 0, p = "body", r = 4, x = 0, y = 0},
        {t = 14, p = "body", r = 4, x = 0, y = 0.015},
        {t = 28, p = "body", r = 4, x = 0, y = 0},
        {t = 0, p = "head", r = -8},
        {t = 28, p = "head", r = -8}
    }
}
-- climb_idle —— 停在梯子上：双手抓稳梯子、一脚踩在横档上定住（不播走步）
Anim.climb_idle = {
    n = "climb_idle",
    T = 40,
    lp = true,
    keys = {
        {t = 0, p = "armL", r = 135}, {t = 40, p = "armL", r = 135},
        {t = 0, p = "armR", r = 135}, {t = 40, p = "armR", r = 135},
        {t = 0, p = "legL", r = 26}, {t = 40, p = "legL", r = 26},
        {t = 0, p = "legR", r = 8}, {t = 40, p = "legR", r = 8},
        {t = 0, p = "body", r = 3, x = 0, y = 0}, {t = 40, p = "body", r = 3, x = 0, y = 0},
        {t = 0, p = "head", r = -6}, {t = 40, p = "head", r = -6}
    }
}
