-- effects/potion_common.lua -- 药水特效公共层
-- 与 effects/part_common.lua 同一个套路：特效文件只写 dofile + 一行声明，
-- 形状、随机量、颜色全部在这里算出来，产出的是引擎直接能吃的 Lua 表。
-- 用法：
--   dofile(path .. "/sid.lua")
--   dofile(MCF_SID.Join("effects/potion_common.lua"))
--   MCF_PotionFx("aura", "swiftness")
-- kind = "aura" 身上的螺旋 / "swirl" 飞行环绕 / "break" 落点爆开
-- base = 09_colour.lua 的色表短 id
-- 随机量按 kind..base 播种：同一份文件每次加载结果一致，各端看到的形状也一致。
-- 不使用 GetRandomFloat —— 那是全端共用的抽签流，特效文件动它会让后续抽签错位。
local U_CELL = 128          -- 世界单位 / 格
-- 粒子贴图：全部药水共用这一张，靠 Lua 侧的 colour 与 AlphaKeys 区分颜色与淡入淡出
local TEX_POTION = "particles/potion_effect.png"
-- ---- 全局粒子参数 -----------------------------------------------------------
-- 这几项对所有三类特效统一生效，不再按类型分设。
local PARTICLE_SCALE = 1.0      -- 粒子大小固定为 1（不再随机）
local PARTICLE_SCALE_STD = 0.0  -- 尺寸随机幅度归零：大小完全一致
local GRAVITY = -1000.0         -- 重力：负 = 向上飘
local ROTATION_MEAN = 50.0      -- 初始朝向偏移（度）
local DIST_MIN = 90.0          -- 散布角度下限（度）
local DIST_MAX = -90.0            -- 散布角度上限（度）
local PARTICLE_AGE = 1.0        -- 粒子寿命（秒）
local PARTICLE_AGE_STD = 0.0    -- 寿命随机幅度（秒）：0 = 每颗粒子正好活 1 秒
local PARTICLE_DRAG = 0.0       -- 阻力：速度衰减率，0 = 完全不减速
-- 出射初速的统一增量（加到每类特效的 SpeedMean 上）。
-- 引擎的 SpeedMean 是"出膛瞬间的速度"，阻力为 0 时它全额保留：
-- 500 意味着一秒就能飞 500 世界单位（约 4 格）。
local SPEED_BOOST = 300.0
-- 寿命上界：AgeStdDev 是标准差，最坏情况 AgeMean + AgeStdDev
local AGE_MAX = PARTICLE_AGE + PARTICLE_AGE_STD
-- 色表：与 modules/potions/09_colour.lua 的 COLOURS 逐字一致。
-- 特效文件由引擎单独执行，拿不到模块上下文，所以这里留一份副本。
local COLOURS = {
    swiftness       = { 51,  235, 255 },
    slowness        = { 139, 175, 224 },
    jump_boost      = { 253, 255, 132 },
    strength        = { 255, 199, 0   },
    instant_health  = { 248, 36,  35  },
    instant_damage  = { 169, 101, 106 },
    poison          = { 135, 163, 99  },
    regeneration    = { 205, 92,  171 },
    fire_resistance = { 255, 153, 0   },
    water_breathing = { 152, 218, 192 },
    night_vision    = { 194, 255, 102 },
    invisibility    = { 246, 246, 246 },
    weakness        = { 72,  77,  72  },
    slow_falling    = { 243, 207, 185 },
    turtle_i        = { 141, 130, 230 },
    turtle_ii       = { 141, 133, 230 },
}
-- ---- 身上的螺旋 -------------------------------------------------------------
-- TimeToStop（停止喷发）与 LifeSpan（整份特效寿命）的关系：
--   Lua 侧每 (LifeSpan - overlap) 秒调一次 AddToEffectLifeSpan 给同一个句柄加寿命，
--   所以特效的年龄永远到不了 LifeSpan，喷发窗口也就永远到不了 TimeToStop。
--   => TimeToStop 必须明显大于续命间隔，否则会在两次续命之间停喷，
--      画面上就是“喷一阵、停一下、再喷”的循环感。
--   LifeSpan 4.0 / overlap 1.0 -> 续命间隔 3.0 秒，TimeToStop 取 30 秒（远大于间隔）。
local AURA_LIFE = 4.0
local AURA_STOP = 30.0
local AURA_PERIOD = 0.50
local AURA_PER = 1
local AURA_ANGLE_STEP = 120.0   -- 层间角度差：两层错开就成了螺旋臂
-- 每层的 Keyframes 条数 = 该层的粒子流数。1 条就是 1 个喷口。
local AURA_KEYFRAMES = 1
-- (离脚底格数, 起点半径)：两层，膝盖与肩膀。
-- ★ 层数直接乘出同时在飞的粒子数：3 层 = 每条 BUFF 6 颗，八条 BUFF 就是 48 颗，
--   满屏都是光点。两层 4 颗更清爽，螺旋臂靠层间角差撑出来。
local AURA_LAYERS = { { 0.35, 34.0 }, { 1.05, 34.0 } }
-- 出膛点整体偏移（世界单位，1 格 = 128 像素）。负 = 往下。
-- -100 就是往下 100 像素 ≈ 0.78 格。
local AURA_LIFT = -100.0
-- 初速：阻力为 0 时速度完全不衰减，重力 -1000 在 1 秒内就能加速到 1000，
-- 位移约 500 单位（4 格）。所以初速必须压得很低，否则粒子直接飞出屏幕。
local AURA_SPEED = 6.0
local AURA_SPEED_STD = 3.0
local AURA_DRAG = PARTICLE_DRAG
local AURA_SCATTER = 24.0
local AURA_ALPHA = 210
-- ---- 飞行环绕 ---------------------------------------------------------------
-- 1.0 + 1.0 = 2.0
local SWIRL_LIFE = 2.0
local SWIRL_STOP = 1.0
local SWIRL_PERIOD = 0.50
local SWIRL_PER = 1
local SWIRL_RADIUS = 36.0
local SWIRL_SPEED = 4.0
-- ---- 落点爆开 ---------------------------------------------------------------
-- 一次性效果：0.3 秒内发完 15 颗，不该按"频率 × 寿命"算池（会算出 50 颗）。
-- 池按总发出数给：发多少就最多同时存在多少。
local BREAK_LIFE = 1.4
local BREAK_STOP = 0.30
local BREAK_PERIOD = 0.06
local BREAK_PER = 3
local BREAK_SPEED = 40.0
local BREAK_STD = 15.0
-- 四舍五入到 3 位：表里的数由引擎读，多出来的尾数没有意义
local function R3(v)
    return math.floor((tonumber(v) or 0) * 1000 + 0.5) / 1000
end
-- ---- 确定性随机 -------------------------------------------------------------
-- Lua 5.1 的数字是 double，h * 16777619 会超过 2^53 丢精度，
-- 所以 32 位乘法拆成高低 16 位分步算。
local function Mul32(a, b)
    local hi = math.floor(a / 65536)
    local lo = a % 65536
    return ((hi * b % 65536) * 65536 + lo * b) % 4294967296
end
local function SeedOf(text)
    local h = 2166136261
    local i
    for i = 1, #text do
        h = Mul32(h, 16777619)
        h = (h + string.byte(text, i)) % 4294967296
    end
    return h
end
-- 线性同余：同一种子给出同一串数
local function Rng(seed)
    local state = seed % 2147483647
    if state == 0 then state = 1 end
    return function(lo, hi)
        state = (Mul32(state, 1103515245) + 12345) % 2147483648
        return lo + (hi - lo) * (state / 2147483647)
    end
end
-- 提亮：向白色插值，并给一个下限，免得暗色药水的粒子看不见
local function Brighten(c, t, floor)
    t = tonumber(t) or 0.40
    floor = tonumber(floor) or 140
    local out = {}
    local i
    for i = 1, 3 do
        local v = c[i] + (255 - c[i]) * t
        if v < floor then v = floor end
        if v > 255 then v = 255 end
        out[i] = math.floor(v + 0.5)
    end
    return out
end
local function Tint(rgb, alpha)
    return { rgb[1], rgb[2], rgb[3], alpha }
end
-- ---- sparks 拼装 ------------------------------------------------------------
-- SparkCount 是**同时存活的粒子池大小**，不是窗口内发出的总数。
-- 官方 missile_trail：SparkCount 120、TimeToStop 12、BurstPeriod 0.03 —— 一秒 33 批，
-- 12 秒会发出 400 颗，但池只有 120，说明池是复用的。
-- 池比"窗口内发出的总数"小：新粒子一进来就顶掉最老的，池满时旧粒子直接消失。
--
-- 两种口径：
--   持续喷发（螺旋 / 环绕）：池按"同时在飞"算 = 喷发频率 × 寿命上界。
--   一次性（爆开）：0.3 秒内就发完了，寿命再长也没有第二批，此时池 = 总发出数。
-- ★ streams = 这块 sparks 里有多少条 Keyframe：每条各自喷自己的粒子，
--   池要覆盖的是所有流的总和，不然后面的流会被前面的挤掉。
local function PoolSize(stop, period, per, once, streams)
    local n = math.max(1, math.floor(tonumber(streams) or 1))
    local total = math.ceil(stop / period) * per * n
    if once == true then return math.max(1, total) end
    local rate = per / period
    local alive = rate * AGE_MAX * n
    return math.max(1, math.ceil(alive * 1.2))
end
-- 一条 Keyframe：出射角 + 起点半径 + 速度 / 寿命 / 尺寸 / 自旋的随机幅度
-- 大小固定为 PARTICLE_SCALE，初始朝向固定偏 ROTATION_MEAN 度
local function Keyframe(spec)
    return {
        Angle = R3(spec.angle),
        RadialOffsetMin = 0,
        RadialOffsetMax = R3(spec.radius),
        ScaleMean = R3(PARTICLE_SCALE),
        ScaleStdDev = R3(PARTICLE_SCALE_STD),
        SpeedStretch = 0,
        SpeedMean = R3(spec.speed + SPEED_BOOST),
        SpeedStdDev = R3(spec.speedStd),
        Drag = R3(spec.drag),
        RotationMean = R3(ROTATION_MEAN),
        RotationStdDev = R3(spec.rotStd),
        RotationalSpeedMean = 0,
        RotationalSpeedStdDev = R3(spec.spinStd),
        AgeMean = R3(PARTICLE_AGE),
        AgeStdDev = R3(PARTICLE_AGE_STD),
        AlphaKeys = { 0.12, 0.55 },
        ScaleKeys = { 0.15, 0.65 },
        colour = Tint(spec.rgb, spec.alpha),
    }
end
-- 一块 sparks：粒子图字段是 Texture（图片路径），不是 Sprites 表名。
-- EvenDistribution 必须带 Scatter = true，否则 StdDev 不生效、粒子均匀铺满一圈。
local function SparksBlock(spec)
    return {
        Type = "sparks",
        TimeToTrigger = 0,
        SparkCount = PoolSize(spec.stop, spec.period, spec.per, spec.once,
            spec.keyframes and #spec.keyframes or 1),
        SparksPerBurst = spec.per,
        BurstPeriod = R3(spec.period),
        TimeToStop = R3(spec.stop),
        LocalPosition = { x = 0, y = R3(spec.y), z = R3(spec.z or 0) },
        Texture = path .. "/effects/media/" .. spec.tex,
        Additive = spec.additive == true,
        Gravity = GRAVITY,
        EvenDistribution = {
            Min = R3(DIST_MIN), Max = R3(DIST_MAX),
            Scatter = true, StdDev = R3(spec.scatter),
        },
        Keyframes = spec.keyframes,
    }
end
-- ---- 三类形状 ---------------------------------------------------------------
local Builders = {}
-- 身上的螺旋：两层，高度从膝到肩
-- 高度乘 upSign：普通地图世界 +y 朝下，正值会把出膛点推到脚底以下。
-- 出射角：层间错开 120°，每层只留 1 条 Keyframe。
-- ★ Keyframes 的条数 = 同时在喷的粒子流数：引擎里每条 Keyframe 各自喷自己的粒子，
--   2 层 × 4 条 = 8 个喷口，一出生就是 8 颗。每层 1 条就只剩 2 颗。
--   角度分散靠 EvenDistribution 的 Scatter（StdDev），不需要多条 Keyframe。
function Builders.aura(base, rgb, up)
    local rnd = Rng(SeedOf("aura|" .. base))
    local bright = Brighten(rgb)
    local parts = {}
    local li
    for li = 1, #AURA_LAYERS do
        local height = AURA_LAYERS[li][1]
        local radius = AURA_LAYERS[li][2]
        local kfs = {}
        local k
        for k = 1, AURA_KEYFRAMES do
            local brightSide = (k % 2 == 1)
            kfs[#kfs + 1] = Keyframe({
                angle = ((li - 1) * AURA_ANGLE_STEP + (k - 1) * 90.0
                    + rnd(-14.0, 14.0)) % 360.0,
                radius = radius * rnd(0.85, 1.15),
                speed = AURA_SPEED * rnd(0.75, 1.30),
                speedStd = AURA_SPEED_STD,
                drag = AURA_DRAG,
                rotStd = 180.0,
                spinStd = 110.0,
                rgb = brightSide and bright or rgb,
                alpha = brightSide and AURA_ALPHA or 150,
            })
        end
        parts[#parts + 1] = SparksBlock({
            tex = TEX_POTION,
            y = (height * U_CELL + AURA_LIFT) * up,
            z = 0,
            stop = AURA_STOP, period = AURA_PERIOD, per = AURA_PER,
            scatter = AURA_SCATTER,
            additive = true, keyframes = kfs,
        })
    end
    return parts, AURA_LIFE
end
-- 飞行环绕：三个方向的亮点点缀在投掷物上
function Builders.swirl(base, rgb, up)
    local rnd = Rng(SeedOf("swirl|" .. base))
    local bright = Brighten(rgb)
    local kfs = {}
    local k
    for k = 1, 1 do
        kfs[#kfs + 1] = Keyframe({
            angle = ((k - 1) * 120.0 + rnd(-20.0, 20.0)) % 360.0,
            radius = SWIRL_RADIUS * rnd(0.8, 1.2),
            speed = SWIRL_SPEED * rnd(0.8, 1.3),
            speedStd = 8.0,
            drag = PARTICLE_DRAG,
            rotStd = 180.0, spinStd = 140.0,
            rgb = (k == 1) and bright or rgb,
            alpha = (k == 1) and 200 or 140,
        })
    end
    local parts = { SparksBlock({
        tex = TEX_POTION, y = 0, z = 0,
        stop = SWIRL_STOP, period = SWIRL_PERIOD, per = SWIRL_PER,
        scatter = AURA_SCATTER,
        additive = true, keyframes = kfs,
    }) }
    return parts, SWIRL_LIFE
end
-- 落点爆开：液滴正重力外溅回落 + 一颗瞬间放大的亮心
-- 用下标赋值而不是 Builders.break：break 是 Lua 关键字，不能当字段名
Builders["break"] = function(base, rgb, up)
    local rnd = Rng(SeedOf("break|" .. base))
    local bright = Brighten(rgb, 0.48, 150)
    local kfs = {}
    local k
    for k = 1, 1 do
        kfs[#kfs + 1] = Keyframe({
            angle = ((k - 1) * 90.0 + rnd(-25.0, 25.0)) % 360.0,
            radius = 10.0,
            speed = BREAK_SPEED * rnd(0.7, 1.35),
            speedStd = BREAK_STD,
            drag = PARTICLE_DRAG,
            rotStd = 180.0, spinStd = 300.0,
            rgb = bright, alpha = 235,
        })
    end
    local parts = {
        SparksBlock({
            tex = TEX_POTION, y = 0, z = 0,
            stop = BREAK_STOP, period = BREAK_PERIOD, per = BREAK_PER,
            scatter = AURA_SCATTER, once = true,
            additive = true, keyframes = kfs,
        }),
        -- 亮心：只生成一颗，喷发窗口极短，放大后立刻消失
        SparksBlock({
            tex = TEX_POTION, y = 6.0 * up, z = 0,
            stop = 0.02, period = 1.0, per = 1,
            scatter = 180.0, once = true,
            additive = true,
            keyframes = {
                Keyframe({
                    angle = 0, radius = 2.0,
                    speed = 2.0, speedStd = 1.0, drag = PARTICLE_DRAG,
                    rotStd = 0.0, spinStd = 0.0,
                    rgb = bright, alpha = 255,
                }),
            },
        }),
    }
    return parts, BREAK_LIFE
end
-- ---- 对外入口 ---------------------------------------------------------------
-- 特效文件里只调这一个函数，其余全部由本层拼好。
-- upSign：世界纵轴符号（+1 = +y 朝上，-1 = +y 朝下）。
-- 出膛点的高度一律乘它，否则普通地图上粒子会从脚底以下冒出来。
-- 特效文件由引擎单独执行、拿不到模块上下文，所以符号在这里自己取：
-- 框架的 mcf_api_GetUpSign 是全局函数，直接调。
local function CurrentUpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, v = pcall(mcf_api_GetUpSign)
        if ok then
            local n = tonumber(v)
            if n == 1 or n == -1 then return n end
        end
    end
    return -1   -- 普通地图：世界 +y 朝下
end
function MCF_PotionFx(kind, base)
    local builder = Builders[kind]
    local rgb = COLOURS[base]
    if builder == nil or rgb == nil then
        LifeSpan = 0.1
        Effects = {}
        return false
    end
    local up = CurrentUpSign()
    local parts, life = builder(base, rgb, up)
    LifeSpan = life
    Sprites = {}
    Effects = parts
    return true
end
