-- scripts/mobs/monsters.lua —— 敌对怪物：僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵
-- ★ 本文件只做「皮肤 + 动画 + 行为 + 自然生成」，生成 / 物理 / 渲染 / 受击
--   全部复用 MCFMob（scripts/mobs/mobs.lua），与 animals.lua 同一个套路。
-- ★ 侧视部件由 AI_WORK/_MCF/tools/build_monster_parts.py 从 MC 实体展开图
--   切出（相机在 +X 侧，只取东面 —— 所以侧视图天生不会出现眼睛）：
--   1 MC 像素 = 1/16 格，特效 length = 部件像素高 / 16，canvas = PNG 实际高度。
--   人形三只（僵尸 / 骷髅 / 猪灵）的骨架长度逐项照抄 characters.lua 的玩家模型，
--   画出来的部件高度（0.75 / 0.75 / 0.75 / 0.5 格）也与玩家的 steve_*.png 一致，
--   于是玩家那套护甲遮罩（283 画布、0.749 格）可以直接套在它们身上。
-- ★ 依赖顺序：本文件在 bootstrap 里排在 animals.lua 之后、ranged / explosion
--   之前装载，所以射弹与爆炸模块只能「运行期懒取」（MCFModules / Grid.Explosion），
--   装载期一个都不能直接引用。
MCFMonsters = MCFMonsters or {}
local MON = MCFMonsters
local MOD_PATH = MCF_SID.ModPath
local PX = 1 / 16 -- 1 MC 模型像素 = 1/16 格
-- 层深：数值越小越靠前。与 characters.lua 的 LayerZ 同值（护甲遮罩要对齐）。
local Z = {
    armL = -0.10, head = -0.26, legL = -0.30, legR = -0.36,
    body = -0.44, armR = -0.60, hold = -0.66,
}
-- 自然生成参数：全图上限 / 开局先撒几只 / 补生成间隔（帧）/ 两只之间至少隔几格 /
-- 离玩家至少几格（不能贴脸刷怪）/ 落点表多久重扫一次（帧）
MON.CAP = 8
MON.INITIAL = 3
MON.GAP_FRAMES = 400
MON.MIN_GAP = 6
--  ★ 用户口径（2026-12-09）：玩家周围 6 格 **X 和 Y 双向** 都不许刷怪 ——
--    以前只比 |dx|（10 格），玩家在矿洞里时脚下/头顶同一列的洞段照样能刷，
--    现在改成矩形带：|dx| < 6 格 且 |dy| < 6 格 就排除。
MON.MIN_PLAYER_GAP = 6
MON.SCAN_TTL = 400
MON.MANUAL_CAP = 24 -- 手动生成（Y 键）上限，自然生成只到 CAP
MON.MANUAL_GAP = 4  -- 两次手动生成的最小间隔（共同帧）
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 前向声明：RandInt 实现在自然生成那一节，前半段也要用。
local RandInt
local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = tonumber(Grid.Grid.cellSize)
        if n ~= nil and n > 0 then return n end
    end
    return 128
end
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil and tonumber(sign) ~= 0 then return tonumber(sign) end
    end
    return 1
end
-- 只写 log.txt 的 ASCII 日志（Log 不允许中文）
local function LogLine(text)
    local msg = "[MCF.Monsters] " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, msg)
    end
end
-- 取一只怪的配置（config/monsters.lua）；取不到返回空表，后面全部走兜底值
-- 缓存一份：脚本重载若清掉全局名，已注册的怪物仍能按同一份配置落地
MON.Config = (type(MCFMonsterConfig) == "table") and MCFMonsterConfig or MON.Config
local function Cfg(key)
    local cfg = MCFMonsterConfig
    if type(cfg) == "table" and type(MON.Config) ~= "table" then MON.Config = cfg end
    if type(cfg) ~= "table" then cfg = MON.Config end
    if type(cfg) ~= "table" then return nil end
    local c = cfg and cfg[tostring(key or "")] or nil
    if type(c) ~= "table" and type(MON.Configs) == "table" then
        c = MON.Configs[tostring(key or "")]
    end
    if type(c) ~= "table" then return nil end
    return c
end
-- 特效路径。苦力怕不带 _hurt（它走白闪），其余怪走「泛红版」。
local function EffectOf(key, part, flip)
    return MOD_PATH .. "/effects/mob_" .. key .. "_" .. part
        .. (flip and "_flip" or "") .. ".lua"
end
local function HurtEffectOf(key, part, flip)
    if key == "creeper" then
        -- 苦力怕：受击 / 引信闪白共用同一套白闪贴图（原版苦力怕挨打就是白闪）
        return MOD_PATH .. "/effects/mobfx_" .. key .. "_" .. part
            .. (flip and "_flip" or "") .. "_flash.lua"
    end
    return MOD_PATH .. "/effects/mob_" .. key .. "_" .. part
        .. (flip and "_flip" or "") .. "_hurt.lua"
end
-- 一个部件（皮肤层）的完整描述：贴图 / 镜像 / 受击变体三件套一起给，
-- 少给一件时 rig 会自己回落到原图（见 03_animation.lua 的 hurtNow 分支）。
local function Part(key, part, z, extra)
--  ★ 防御：part 为空时先记一行日志再回落到 body。
--    以前这里直接报错，而它是在 MON.Update → Ensure / SpawnAt 里被调到的，
--    一个 nil 部件就会把整帧刷怪链掐断（表现：一只怪都不刷，日志里只有一条
--    "attempt to concatenate local 'part'"）。回落后至少其它部件还能显示。
    if type(part) ~= "string" or part == "" then
        LogLine("part name missing: key=" .. tostring(key) .. " z=" .. tostring(z))
        part = "body"
    end
    local p = {
        z = z,
        effect = EffectOf(key, part, false),
        mirrorEffect = EffectOf(key, part, true),
        hurtEffect = HurtEffectOf(key, part, false),
        hurtMirrorEffect = HurtEffectOf(key, part, true),
    }
    if type(extra) == "table" then
        for k, v in pairs(extra) do p[k] = v end
    end
    return p
end
-- 人形骨架：与 characters.lua 的玩家模型逐项相同。
-- 骷髅的弓挂成 armR 的子部件（ref="far" = 手心）；猪灵与僵尸猪灵的手持武器由表现层 SetHold 挂载。
local function BuildHumanoid(key, c)
    local parts = {}
    parts.body = Part(key, "body", Z.body, {
        parent = nil,
        pivot = { x = 0, y = 0.675 },  -- 胯高 = 腿长，脚底正好落在 0
        up = true, swing = -1, len = 0.775, w = 0.225,
    })
    -- 后侧腿（z 更大 = 更靠后）
    parts.legL = Part(key, "leg", Z.legL, {
        parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
        up = false, swing = 1, len = 0.675, w = 0.225,
    })
    -- 前侧腿
    parts.legR = Part(key, "leg", Z.legR, {
        parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
        up = false, swing = 1, len = 0.675, w = 0.225,
    })
    -- 后侧手臂：排在所有部件之后（z 最大 = 最靠后），挥动时被躯干盖住一半
    parts.armL = Part(key, "arm", Z.armL, {
        parent = "body", attach = { ref = "top", along = 0, lateral = 0 },
        up = false, swing = 1, len = 0.675, w = 0.148,
    })
    -- 前侧手臂：在躯干之前，砍人的那只。
    -- armR 用独立特效文件，文件内 z 固定 -0.60；armL 仍用 arm 那套。
    parts.armR = Part(key, "armR", Z.armR, {
        parent = "body", attach = { ref = "top", along = 0, lateral = 0 },
        up = false, swing = 1, len = 0.675, w = 0.148,
    })
    parts.head = Part(key, "head", Z.head, {
        parent = "body", attach = { ref = "top", along = 0, lateral = 0 },
        up = true, swing = -1, len = 0.45, w = 0.45,
    })
    local order = { "body", "legL", "legR", "armL", "armR", "head" }
    local drawOrder = { "armL", "legL", "legR", "body", "armR", "head" }
    -- 手持武器：挂在前臂远端（手心），层深压在 armR 之前，
    -- 贴图直接用现成的 tool_*.lua（长度 = 玩家手持时的同一数值）。
    -- ★ 四个特效栏位必须全给：rig 在朝左时只认 mirrorEffect，缺了那一条
    --   这一帧就不生成武器（表现是"半边身子看不到弓/剑"）。
    --   受击不做泛色版本，直接用原图（武器闪红没有意义，也省一批贴图）。
    local hold = tostring(c.hold or "")
    local holdLen = tonumber(c.holdLen) or 1.05
    if hold ~= "" then
        local holdFx = MOD_PATH .. "/effects/tool_" .. hold .. ".lua"
        local holdFlipFx = MOD_PATH .. "/effects/tool_" .. hold .. "_flip.lua"
        parts.hold = {
            parent = "armR",
            attach = { ref = "far", along = 0, lateral = 0 },
            up = true, swing = 1,
            len = holdLen,
            z = Z.hold,
            effect = holdFx,
            mirrorEffect = holdFlipFx,
            hurtEffect = holdFx,
            hurtMirrorEffect = holdFlipFx,
        }
        -- poseAs = 跟宿主的最终角：刀 / 剑是"攥死在手里"的，手臂抬多少它转多少。
        -- 弓例外（config 里 holdFollowArm = false）：弓身要一直竖着才像弓，
        -- 跟着手臂平举 78° 会变成横着躺在前面的木棍。
        -- poseAsBias = 绕手心再偏一个固定角度，让手持件与宿主错开一定朝向。
        if c.holdFollowArm ~= false then
            parts.hold.poseAs = "armR"
            parts.hold.poseAsBias = tonumber(c.holdTilt) or 0
        end
        -- ★ 分级手持贴图（拉弓三段）：config 的 holdStages = {"名1","名2","名3"}，
        --   对应 effects/tool_<名>.lua（+ _flip）。表现层按 rec.drawProgress 换图，
        --   见 mobs.Draw 的 ApplyHoldStage —— 这里只把三条路径算好挂在部件上。
        if type(c.holdStages) == "table" and #c.holdStages > 0 then
            local stageFx, stageMirror = {}, {}
            for i = 1, #c.holdStages do
                local nm = tostring(c.holdStages[i] or "")
                if nm ~= "" then
                    stageFx[i] = MOD_PATH .. "/effects/tool_" .. nm .. ".lua"
                    stageMirror[i] = MOD_PATH .. "/effects/tool_" .. nm .. "_flip.lua"
                end
            end
            parts.hold.stageEffects = stageFx
            parts.hold.stageMirror = stageMirror
            -- 收弓态（drawProgress = 0）用的原贴图：表现层每次换完都要能换回来
            parts.hold.baseEffect = holdFx
            parts.hold.baseMirror = holdFlipFx
        end
        order[#order + 1] = "hold"
        drawOrder[#drawOrder + 1] = "hold"
    end
    return {
        id = "monster_" .. key,
        name = c.name or key,
        height = tonumber(c.height) or 1.9,   -- 配置里已经是格，直接用
        canvasPx = 128,
        panelHidden = true,   -- 不进皮肤面板，也不能顶掉玩家默认外观
        parts = parts,
        order = order,
        drawOrder = drawOrder,
    }
end
-- 苦力怕：躯干取背面的 8 像素横向压到 7 像素，头保持 8 像素 ——
-- 侧视正视图上「头比躯干宽 1 像素」，躯干又不至于细成一根柱子。
-- 腿只有 6 像素（短腿），四条。两对腿都落在 ±2.5 像素 —— 腿 4 像素宽，
-- 这样两条腿中间正好留 1 像素空档；远侧再往里收就会把空档填掉、糊成一块。
local function BuildCreeper(key, c)
    local parts = {}
    parts.body = Part(key, "body", Z.body, {
        parent = nil, pivot = { x = 0, y = 0.375 }, up = true, swing = -1,
        len = 0.75, w = 0.4375,
    })
    local function Leg(tex, lateral, z)
        return Part(key, tex, z, {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = lateral },
            up = false, swing = 1, len = 0.375, w = 0.25,
        })
    end
    -- 近侧：前腿 / 后腿；远侧：同样的贴图，层深靠后（横向与近侧对齐）
    parts.legFL = Leg("legF", 0.15625, -0.36)
    parts.legBL = Leg("legB", -0.15625, -0.36)
    parts.legFR = Leg("legF", 0.15625, -0.30)
    parts.legBR = Leg("legB", -0.15625, -0.30)
    parts.head = Part(key, "head", Z.head, {
        parent = "body", attach = { ref = "top", along = 0, lateral = 0 },
        up = true, swing = -1, len = 0.5, w = 0.5,
    })
    return {
        id = "monster_" .. key,
        name = c.name or key,
        height = tonumber(c.height) or 1.625,
        canvasPx = 128,
        panelHidden = true,
        parts = parts,
        order = { "body", "legFL", "legBL", "legFR", "legBR", "head" },
        drawOrder = { "legFR", "legBR", "legFL", "legBL", "body", "head" },
    }
end
-- 普通蜘蛛。每个足端的位置都相对于胸部，朝左由渲染器统一镜像。
-- 投影近似为两种长度的直腿，多出的腿根藏在胸部遮罩下，脚底不随旋转离地。
local SPIDER_HIP = 0.55
local SPIDER_STRIDE = 8 * PX -- 每个完整循环前进半格
local SPIDER_LEGS = {
    -- 髋与落点的横坐标用模型像素表示。每对腿相差半拍，前后略错开。
    -- phase 为一个周期 32 等分中的偏移。直条素材宽高比为 1:6。
    { name="leg1L", tex="outer",     hip= 2.0, toe= 10.4, phase= 9, len=12*PX, z=-0.54 },
    { name="leg2L", tex="inner",     hip= 0.7, toe=  4.4, phase=24, len=10*PX, z=-0.50 },
    { name="leg3L", tex="inner",     hip=-0.7, toe= -4.4, phase= 7, len=10*PX, z=-0.50 },
    { name="leg4L", tex="outer",     hip=-2.0, toe=-10.4, phase=22, len=12*PX, z=-0.54 },
    { name="leg1R", tex="outer_far", hip= 1.7, toe=  8.7, phase=25, len=12*PX, z=-0.26 },
    { name="leg2R", tex="inner_far", hip= 0.5, toe=  3.1, phase= 8, len=10*PX, z=-0.24 },
    { name="leg3R", tex="inner_far", hip=-0.5, toe= -3.1, phase=23, len=10*PX, z=-0.24 },
    { name="leg4R", tex="outer_far", hip=-1.7, toe= -8.7, phase= 6, len=12*PX, z=-0.26 },
}
local function BuildSpider(key, c)
    local parts = {}
    parts.body = Part(key, "body", Z.body, {
        parent = nil, pivot = { x = 0, y = SPIDER_HIP }, up = true, swing = -1,
        len = 2 * PX, w = 0.5,
    })
    -- 尾：接在身体 pivot 后方 9px、抬高 1px；趴姿下尾巴几乎与躯干齐平
    parts.tail = Part(key, "tail", -0.30, {
        parent = "body",
        attach = { ref = "pivot", along = 1 * PX, lateral = -9 * PX },
        up = true, swing = -1, len = 2 * PX, w = 0.75,
    })
    -- 头部前伸，略低于胸部，给前腿摆动留出空间。
    parts.head = Part(key, "head", -0.47, {
        parent = "body",
        attach = { ref = "pivot", along = -0.5 * PX, lateral = 8 * PX },
        up = true, swing = -1, len = 0, w = 0.6875,
    })
    -- 近腿在头、腹前面，胸部遮罩盖住腿根。
    -- 遮罩贴图和躯干同一张，用来盖住腿根与躯干之间的接缝。
    parts.bodymask = Part(key, "bodymask", -0.55, {
        parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
        up = true, swing = -1, len = 2 * PX, w = 0.5,
    })
    parts.tailmask = Part(key, "tailmask", -0.32, {
        parent = "body",
        attach = { ref = "pivot", along = 1 * PX, lateral = -9 * PX },
        up = true, swing = -1, len = 2 * PX, w = 0.75,
    })
    local order = { "body", "tail", "head", "bodymask", "tailmask" }
    for i = 1, #SPIDER_LEGS do
        local leg = SPIDER_LEGS[i]
        parts[leg.name] = Part(key, leg.tex, leg.z, {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = leg.hip * PX },
            up = false, swing = 1, len = leg.len, w = leg.len / 6,
        })
        order[#order + 1] = leg.name
    end
    return {
        id = "monster_" .. key,
        name = c.name or key,
        height = 1.0,
        canvasPx = 128,
        panelHidden = true,
        walkStride = SPIDER_STRIDE,
        parts = parts,
        order = order,
    }
end
-- 蜘蛛 Boss：旧版折线腿形态，贴图 / 特效 / 动画都独立保存，不再改动。
local function BuildSpiderBoss(key, c)
    local parts = {}
    parts.body = Part(key, "body", Z.body, {
        parent = nil, pivot = { x = 0, y = 10 * PX }, up = true, swing = -1,
        len = 0.5, w = 0.75,
    })
    parts.head = Part(key, "head", -0.54, {
        parent = "body",
        attach = { ref = "pivot", along = 0, lateral = 0.56 },
        up = true, swing = -1, len = 0.5, w = 0.5,
    })
    local order = { "body", "head" }
    local function AddLeg(nm, tex, lat, z)
        parts[nm] = Part(key, tex, z, {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = lat },
            up = false, swing = 1, len = PX, w = 20 * PX,
        })
        order[#order + 1] = nm
    end
    AddLeg("leg1L", "legF1", 0.50, -0.52)
    AddLeg("leg2L", "legF2", 0.17, -0.52)
    AddLeg("leg3L", "legB1", -0.17, -0.52)
    AddLeg("leg4L", "legB2", -0.50, -0.52)
    AddLeg("leg1R", "legF1_far", 0.37, -0.34)
    AddLeg("leg2R", "legF2_far", 0.04, -0.34)
    AddLeg("leg3R", "legB1_far", -0.30, -0.34)
    AddLeg("leg4R", "legB2_far", -0.63, -0.34)
    return {
        id = "monster_" .. key,
        name = c.name or key,
        height = 1.0,
        canvasPx = 128,
        panelHidden = true,
        parts = parts,
        order = order,
    }
end
-- 动画：注册表在人物模块里，装载期可能还没建好 —— 幂等重试，失败不报错
local function RegAnim(name, T, lp, keys)
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterAnim) ~= "function" then return end
    MCFMob.RegisterAnim(name, { n = name, T = T, lp = lp == true, keys = keys })
end
-- 足端以矩形最低的角为准。反算直腿的角度和根部偏移，抵消胸部起伏与
-- 贴图半宽在地面的投影。只在注册时计算，播放时仍走常规的 r/x/y 插值。
local function SpiderFoot(keys, t, leg, step, lift, bob, spread)
    local dx = (leg.toe - leg.hip) * PX * spread + step
    local drop = SPIDER_HIP + bob - lift
    local half = leg.len / 12
    local edge = dx < 0 and -half or half
    local angle = math.atan((dx + edge) / drop)
    local s, c = math.sin(angle), math.cos(angle)
    keys[#keys + 1] = {
        t = t, p = leg.name, r = math.deg(angle),
        x = dx + edge * c - leg.len * s,
        y = leg.len * c + edge * s - drop,
    }
end
local function SpiderWalk()
    local keys = {}
    -- 18/32 周期支撑，足端与躯干等速反向移动。其余 14/32 抬脚向前送。
    -- 每对近远腿相差 16/32，至少一侧着地。摆动两端速度与支撑段相接。
    for t = 0, 32 do
        local bob = 0.006 * (1 - math.cos(t * math.pi / 8))
        keys[#keys + 1] = { t = t, p = "body", y = bob }
        for i = 1, #SPIDER_LEGS do
            local leg = SPIDER_LEGS[i]
            local p = (t + leg.phase) % 32
            local step = (9 - p) * SPIDER_STRIDE / 32
            local lift = 0
            if p > 18 then
                local u = (p - 18) / 14
                step = step + SPIDER_STRIDE * u * u * (3 - 2 * u)
                lift = 0.18 * leg.len * math.sin(math.pi * u)^2
            end
            SpiderFoot(keys, t, leg, step, lift, bob, 1)
        end
    end
    RegAnim("monster_walk8", 32, true, keys)
end
-- 停步、扑咬和倒地共用同一组落脚点。下沉时把足端向外摊开。
local function SpiderPose(keys, t, bob, spread)
    keys[#keys + 1] = { t = t, p = "body", y = bob }
    for i = 1, #SPIDER_LEGS do
        SpiderFoot(keys, t, SPIDER_LEGS[i], 0, 0, bob, spread or 1)
    end
end
local function BuildSpiderAnims()
    SpiderWalk()
    local idle = {}
    SpiderPose(idle, 0, 0)
    SpiderPose(idle, 55, 0.006)
    SpiderPose(idle, 110, 0)
    RegAnim("monster_idle_spider", 110, true, idle)
    local bite = {
        { t = 0, p = "head", r = 0 },
        { t = 4, p = "head", r = -4, x = -0.035 },
        { t = 10, p = "head", r = 6, x = 0.075 },
        { t = 25, p = "head", r = 0 },
    }
    SpiderPose(bite, 0, 0)
    SpiderPose(bite, 4, 0.018)
    SpiderPose(bite, 10, -0.045)
    SpiderPose(bite, 25, 0)
    RegAnim("monster_swing_spider", 25, false, bite)
    local die = {
        { t = 0, p = "head", r = 0 },
        { t = 14, p = "head", r = 12 },
        { t = 30, p = "head", r = 14 },
    }
    SpiderPose(die, 0, 0)
    SpiderPose(die, 4, 0.012)
    SpiderPose(die, 9, -0.104, 1.125)
    SpiderPose(die, 14, -0.22, 1.25)
    SpiderPose(die, 30, -0.22, 1.3)
    RegAnim("monster_die_spider", 30, false, die)
end
local function BuildAnims()
    -- 待机：躯干轻微起伏 + 头小幅度摆（与动物同一个呼吸节奏，1.8 秒一轮）
    local idleFrames = {
        { t = 0, p = "body", y = 0 },
        { t = 28, p = "body", y = 0.007, e = "in_out" },
        { t = 60, p = "body", y = 0.011, e = "in_out" },
        { t = 88, p = "body", y = 0.005, e = "in_out" },
        { t = 110, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 40, p = "head", r = 1.4, e = "in_out" },
        { t = 78, p = "head", r = -1.0, e = "in_out" },
        { t = 110, p = "head", r = 0, e = "in_out" },
    }
    RegAnim("monster_idle", 110, true, idleFrames)
    -- 人形走路：腿前后摆 28°，手臂反相摆 22°（左手与左腿同相，看起来才不僵）
    local walkFrames = {
        { t = 0, p = "legL", r = 0 },
        { t = 6.5, p = "legL", r = 28, e = "in_out" },
        { t = 13, p = "legL", r = 0, e = "in_out" },
        { t = 19.5, p = "legL", r = -28, e = "in_out" },
        { t = 26, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 6.5, p = "legR", r = -28, e = "in_out" },
        { t = 13, p = "legR", r = 0, e = "in_out" },
        { t = 19.5, p = "legR", r = 28, e = "in_out" },
        { t = 26, p = "legR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 6.5, p = "armL", r = 18, e = "in_out" },
        { t = 13, p = "armL", r = 0, e = "in_out" },
        { t = 19.5, p = "armL", r = -18, e = "in_out" },
        { t = 26, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "armR", r = 0 },
        { t = 6.5, p = "armR", r = -18, e = "in_out" },
        { t = 13, p = "armR", r = 0, e = "in_out" },
        { t = 19.5, p = "armR", r = 18, e = "in_out" },
        { t = 26, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "body", y = 0 },
        { t = 6.5, p = "body", y = -0.008, e = "in_out" },
        { t = 13, p = "body", y = 0, e = "in_out" },
        { t = 19.5, p = "body", y = -0.008, e = "in_out" },
        { t = 26, p = "body", y = 0, e = "in_out" },
    }
    RegAnim("monster_walk", 26, true, walkFrames)
    -- 骷髅专用的静 / 动：弓斜垂在手心前下方（-40°，弓梢朝下），
    -- 共用 monster_idle / walk 会连猪灵的金剑一起转，所以单独抄一份。
    local function HoldDown(base, total)
        local out = {}
        for i = 1, #base do out[i] = base[i] end
        out[#out + 1] = { t = 0, p = "hold", y = -0.10, r = -40 }
        out[#out + 1] = { t = total, p = "hold", y = -0.10, r = -40, e = "in_out" }
        return out
    end
    RegAnim("monster_idle_skel", 110, true, HoldDown(idleFrames, 110))
    RegAnim("monster_walk_skel", 26, true, HoldDown(walkFrames, 26))
    -- 苦力怕走路：四条短腿前后摆，远侧两条与近侧反相（对角步）
    RegAnim("monster_walk4", 24, true, {
        { t = 0, p = "legFL", r = 0 },
        { t = 6, p = "legFL", r = 30, e = "in_out" },
        { t = 12, p = "legFL", r = 0, e = "in_out" },
        { t = 18, p = "legFL", r = -30, e = "in_out" },
        { t = 24, p = "legFL", r = 0, e = "in_out" },
        { t = 0, p = "legBL", r = 0 },
        { t = 6, p = "legBL", r = -30, e = "in_out" },
        { t = 12, p = "legBL", r = 0, e = "in_out" },
        { t = 18, p = "legBL", r = 30, e = "in_out" },
        { t = 24, p = "legBL", r = 0, e = "in_out" },
        { t = 0, p = "legFR", r = 0 },
        { t = 6, p = "legFR", r = -30, e = "in_out" },
        { t = 12, p = "legFR", r = 0, e = "in_out" },
        { t = 18, p = "legFR", r = 30, e = "in_out" },
        { t = 24, p = "legFR", r = 0, e = "in_out" },
        { t = 0, p = "legBR", r = 0 },
        { t = 6, p = "legBR", r = 30, e = "in_out" },
        { t = 12, p = "legBR", r = 0, e = "in_out" },
        { t = 18, p = "legBR", r = -30, e = "in_out" },
        { t = 24, p = "legBR", r = 0, e = "in_out" },
        { t = 0, p = "body", y = 0 },
        { t = 6, p = "body", y = -0.006, e = "in_out" },
        { t = 12, p = "body", y = 0, e = "in_out" },
        { t = 18, p = "body", y = -0.006, e = "in_out" },
        { t = 24, p = "body", y = 0, e = "in_out" },
    })
    BuildSpiderAnims()
    -- Boss：旧版折线腿骨架，单独一份步态（摆幅小、周期短），
    -- 与普通蜘蛛的轨道分开注册，改其中一套不会带着另一套一起变。
    local bossWalk = {
        { t = 0, p = "body", y = 0 },
        { t = 5, p = "body", y = -0.006, e = "in_out" },
        { t = 10, p = "body", y = 0, e = "in_out" },
        { t = 15, p = "body", y = -0.006, e = "in_out" },
        { t = 20, p = "body", y = 0, e = "in_out" },
    }
    local bossGroups = {
        { 0, { "leg1L", "leg3L", "leg2R", "leg4R" } },
        { 10, { "leg2L", "leg4L", "leg1R", "leg3R" } },
    }
    for i = 1, #bossGroups do
        local t0, names = bossGroups[i][1], bossGroups[i][2]
        for j = 1, #names do
            local name = names[j]
            bossWalk[#bossWalk + 1] = { t = t0, p = name, r = -10 }
            bossWalk[#bossWalk + 1] = { t = t0 + 4, p = name, r = 10, e = "in_out" }
            bossWalk[#bossWalk + 1] = { t = t0 + 10, p = name, r = -10, e = "in_out" }
            if t0 + 10 < 20 then
                bossWalk[#bossWalk + 1] = { t = 20, p = name, r = -10 }
            end
        end
    end
    RegAnim("monster_walk8_boss", 20, true, bossWalk)
    -- ★ 僵尸专用三套 + 专用倒地：原版僵尸的手臂是常态前平举（≈90°）的，
    --   共用 monster_idle / walk / swing 会把骷髅和猪灵也一起举起来。
    --   手臂 swing=1（正角度朝 facing），所以 90° 正好水平前伸；
    --   armL 87 / armR 92 差 5°，两条手臂前后才分得开。
    RegAnim("monster_idle_zombie", 110, true, {
        { t = 0, p = "body", y = 0 },
        { t = 28, p = "body", y = 0.007, e = "in_out" },
        { t = 60, p = "body", y = 0.011, e = "in_out" },
        { t = 88, p = "body", y = 0.005, e = "in_out" },
        { t = 110, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 40, p = "head", r = 1.4, e = "in_out" },
        { t = 78, p = "head", r = -1.0, e = "in_out" },
        { t = 110, p = "head", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 87 },
        { t = 55, p = "armL", r = 88.5, e = "in_out" },
        { t = 110, p = "armL", r = 87, e = "in_out" },
        { t = 0, p = "armR", r = 92 },
        { t = 55, p = "armR", r = 93.5, e = "in_out" },
        { t = 110, p = "armR", r = 92, e = "in_out" },
    })
    -- 走路：腿照常迈，手臂不离前举位（只在 ±3° 内轻轻晃）
    RegAnim("monster_walk_zombie", 26, true, {
        { t = 0, p = "legL", r = 0 },
        { t = 6.5, p = "legL", r = 28, e = "in_out" },
        { t = 13, p = "legL", r = 0, e = "in_out" },
        { t = 19.5, p = "legL", r = -28, e = "in_out" },
        { t = 26, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 6.5, p = "legR", r = -28, e = "in_out" },
        { t = 13, p = "legR", r = 0, e = "in_out" },
        { t = 19.5, p = "legR", r = 28, e = "in_out" },
        { t = 26, p = "legR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 87 },
        { t = 6.5, p = "armL", r = 90, e = "in_out" },
        { t = 13, p = "armL", r = 87, e = "in_out" },
        { t = 19.5, p = "armL", r = 84, e = "in_out" },
        { t = 26, p = "armL", r = 87, e = "in_out" },
        { t = 0, p = "armR", r = 92 },
        { t = 6.5, p = "armR", r = 89, e = "in_out" },
        { t = 13, p = "armR", r = 92, e = "in_out" },
        { t = 19.5, p = "armR", r = 95, e = "in_out" },
        { t = 26, p = "armR", r = 92, e = "in_out" },
        { t = 0, p = "body", y = 0 },
        { t = 6.5, p = "body", y = -0.008, e = "in_out" },
        { t = 13, p = "body", y = 0, e = "in_out" },
        { t = 19.5, p = "body", y = -0.008, e = "in_out" },
        { t = 26, p = "body", y = 0, e = "in_out" },
    })
    -- 挥击：手臂不许落下来 —— 先往上抬 12°、再往下压 18°、回到前举位
    RegAnim("monster_swing_zombie", 25, false, {
        { t = 0, p = "armR", r = 92 },
        { t = 4, p = "armR", r = 104, e = "out" },
        { t = 9, p = "armR", r = 74, e = "in" },
        { t = 16, p = "armR", r = 96, e = "in_out" },
        { t = 25, p = "armR", r = 92, e = "in_out" },
        { t = 0, p = "armL", r = 87 },
        { t = 4, p = "armL", r = 90, e = "out" },
        { t = 9, p = "armL", r = 82, e = "in" },
        { t = 25, p = "armL", r = 87, e = "in_out" },
        { t = 0, p = "body", r = 0 },
        { t = 4, p = "body", r = -3, e = "out" },
        { t = 9, p = "body", r = 5, e = "in" },
        { t = 25, p = "body", r = 0, e = "in_out" },
    })
    -- 挥砍：前臂抬起 70° 再落下，躯干前倾（骷髅 / 猪灵共用）
    RegAnim("monster_swing", 25, false, {
        { t = 0, p = "armR", r = 0 },
        { t = 4, p = "armR", r = -65, e = "out" },
        { t = 10, p = "armR", r = 55, e = "in" },
        { t = 18, p = "armR", r = 20, e = "in_out" },
        { t = 25, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "body", r = 0 },
        { t = 4, p = "body", r = -4, e = "out" },
        { t = 10, p = "body", r = 6, e = "in" },
        { t = 25, p = "body", r = 0, e = "in_out" },
    })
    -- 拉弓：双臂前平举（armL / armR 都抬起来），头跟着抬一点
    RegAnim("monster_shoot", 25, false, {
        { t = 0, p = "armR", r = 0 },
        { t = 6, p = "armR", r = 78, e = "out" },
        { t = 12, p = "armR", r = 82, e = "in_out" },
        { t = 18, p = "armR", r = 40, e = "in" },
        { t = 25, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 6, p = "armL", r = 70, e = "out" },
        { t = 12, p = "armL", r = 74, e = "in_out" },
        { t = 18, p = "armL", r = 30, e = "in" },
        { t = 25, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "body", r = 0 },
        { t = 6, p = "body", r = -2, e = "out" },
        { t = 18, p = "body", r = 3, e = "in" },
        { t = 25, p = "body", r = 0, e = "in_out" },
    })
    -- ★ 拉弓（持弓保持段）：monster_shoot 是"挥一下"的曲线（12 帧到顶、18 帧就往下放），
    --   拉弓要 12 个物理帧 ≈ 0.5 秒，用它会变成"抬起来又放下、箭还没出"——用户反馈的现象。
    --   这里单独做一段：0~6 帧抬到满弓，然后**一直保持**到末帧（30 帧 = 0.5 秒），
    --   到点放箭后切 monster_bowrelease 收臂。loop = false 播完停在末帧，正好当"保持"用。
    RegAnim("monster_bowdraw", 30, false, {
        { t = 0, p = "armR", r = 0 },
        { t = 6, p = "armR", r = 82, e = "out" },
        { t = 30, p = "armR", r = 84, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 6, p = "armL", r = 74, e = "out" },
        { t = 30, p = "armL", r = 76, e = "in_out" },
--  弓身：竖直握持，满弓时略微前倾（不是横躺），配合分级贴图读作"拉开"
        { t = 0, p = "hold", r = -40, y = -0.10 },
        { t = 6, p = "hold", r = -6, y = 0, e = "out" },
        { t = 30, p = "hold", r = -7 },
        { t = 0, p = "body", r = 0 },
        { t = 6, p = "body", r = -2, e = "out" },
        { t = 30, p = "body", r = -2 },
    })
    -- 松弦：从满弓位（82/74）收臂到 0，12 帧。不能直接接 monster_shoot ——
    -- 它从 0 起，会把已经拉满的手臂瞬间弹回原位（看起来像"抖了一下"）。
    RegAnim("monster_bowrelease", 12, false, {
        { t = 0, p = "armR", r = 84 },
        { t = 4, p = "armR", r = 46, e = "in" },
        { t = 12, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 76 },
        { t = 4, p = "armL", r = 40, e = "in" },
        { t = 12, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "hold", r = -7 },
        { t = 12, p = "hold", r = -40, y = -0.10, e = "in_out" },
        { t = 0, p = "body", r = -2 },
        { t = 4, p = "body", r = 2, e = "in" },
        { t = 12, p = "body", r = 0, e = "in_out" },
    })
    -- 引信膨胀：苦力怕站住后躯干上下抖 + 头往下压（配合白闪读作「要炸了」）
    RegAnim("monster_swell", 10, true, {
        { t = 0, p = "body", y = 0 },
        { t = 3, p = "body", y = 0.012, e = "in_out" },
        { t = 6, p = "body", y = -0.004, e = "in_out" },
        { t = 10, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 5, p = "head", r = -3, e = "in_out" },
        { t = 10, p = "head", r = 0, e = "in_out" },
    })
    -- 死亡：**向前扑倒、脸朝下趴在地上**，与玩家的 Anim.die 完全同一套关键帧
    -- （config/anim.lua 的 Anim.die，T=28）。怪物人形骨骼的 len / pivot / swing
    -- 与玩家逐项相同（见 BuildHumanoid 的注释），所以同一串数字落出来就是
    -- 一模一样的动作：僵住 -> 后仰一下 -> 向前栽 -> 砸地 -> 轻微回弹 -> 趴平。
    -- 躯干转到位后 y 还要下沉 0.55：body 的 pivot 在胯（0.675），不沉下去
    -- 整具身体会横在胯高悬空，沉 0.55 之后躯干 / 头正好贴住地面。
    -- 选择"向前扑"而不是"向后倒"：向后倒头会钻进地面以下，而且玩家从正面
    -- 打过来时受力方向也对不上；向前扑末帧趴平最稳，还和玩家同一套观感。
    RegAnim("monster_die_humanoid", 28, false, {
--  躯干：受击一僵（轻微后仰）-> 失去支撑向前扑 -> 砸地 -> 轻微回弹 -> 趴平
        { t = 0, p = "body", r = 0, x = 0, y = 0 },
        { t = 3, p = "body", r = -7, x = 0.02, y = 0, e = "out" },
        { t = 7, p = "body", r = 20, x = -0.01, y = -0.07, e = "in" },
        { t = 13, p = "body", r = 64, x = -0.04, y = -0.38, e = "in" },
        { t = 17, p = "body", r = 88, x = -0.05, y = -0.55, e = "out" },
        { t = 20, p = "body", r = 83, x = -0.05, y = -0.525, e = "in_out" },
        { t = 28, p = "body", r = 86, x = -0.05, y = -0.55 },
--  头：先被甩得往后一顿（鞭梢效应），再跟着躯干前扑，最后脸贴地
        { t = 0, p = "head", r = 0 },
        { t = 3, p = "head", r = -12, e = "out" },
        { t = 9, p = "head", r = 12, e = "in" },
        { t = 17, p = "head", r = 86, e = "out" },
        { t = 20, p = "head", r = 82, e = "in_out" },
        { t = 28, p = "head", r = 91 },
--  前臂（armR）：被打得向后一甩，随后随身体前扑，最后摊在头前
        { t = 0, p = "armR", r = 0 },
        { t = 4, p = "armR", r = -28, e = "out" },
        { t = 10, p = "armR", r = 25, e = "in" },
        { t = 17, p = "armR", r = 76, e = "out" },
        { t = 22, p = "armR", r = 90, e = "in_out" },
        { t = 28, p = "armR", r = 90 },
--  后臂（armL）：比前臂慢半拍，落点也略微错开，避免两只手完全重合
        { t = 0, p = "armL", r = 0 },
        { t = 6, p = "armL", r = -20, e = "out" },
        { t = 13, p = "armL", r = 18, e = "in" },
        { t = 20, p = "armL", r = 70, e = "out" },
        { t = 24, p = "armL", r = 84, e = "in_out" },
        { t = 28, p = "armL", r = 78 },
--  腿：扑倒时先向后踢一下，随后拖在身后趴平（raw 负值 = 转向后方）
        { t = 0, p = "legL", r = 0 },
        { t = 5, p = "legL", r = 16, e = "out" },
        { t = 11, p = "legL", r = -38, e = "in" },
        { t = 17, p = "legL", r = -74, e = "out" },
        { t = 21, p = "legL", r = -86, e = "in_out" },
        { t = 28, p = "legL", r = -90 },
        { t = 0, p = "legR", r = 0 },
        { t = 7, p = "legR", r = 10, e = "out" },
        { t = 13, p = "legR", r = -30, e = "in" },
        { t = 19, p = "legR", r = -68, e = "out" },
        { t = 23, p = "legR", r = -84, e = "in_out" },
        { t = 28, p = "legR", r = -88 },
--  手里的武器（目前只有骷髅的弓）：跟着一起扑倒放平，末帧沿地面指向前方。
--  hold 是独立部件，补一段随倒地放平的关键帧，避免弓竖在尸体旁边。
        { t = 0, p = "hold", r = 0 },
        { t = 10, p = "hold", r = -18, e = "out" },
        { t = 17, p = "hold", r = -62, e = "in" },
        { t = 23, p = "hold", r = -86, e = "in_out" },
        { t = 28, p = "hold", r = -90 },
    })
    -- 僵尸倒地：同样是向前扑倒，但手臂要从常态前举位（87/92）接上，
    -- 不然第一帧会从 92° 瞬间蹦到 0°（玩家是垂臂，可以直接从 0 起）。
    -- 扑的过程中手臂被惯性再甩高一点（96/104），砸地后摊在头两侧。
    RegAnim("monster_die_zombie", 28, false, {
        { t = 0, p = "body", r = 0, x = 0, y = 0 },
        { t = 3, p = "body", r = -7, x = 0.02, y = 0, e = "out" },
        { t = 7, p = "body", r = 20, x = -0.01, y = -0.07, e = "in" },
        { t = 13, p = "body", r = 64, x = -0.04, y = -0.38, e = "in" },
        { t = 17, p = "body", r = 88, x = -0.05, y = -0.55, e = "out" },
        { t = 20, p = "body", r = 83, x = -0.05, y = -0.525, e = "in_out" },
        { t = 28, p = "body", r = 86, x = -0.05, y = -0.55 },
        { t = 0, p = "head", r = 0 },
        { t = 3, p = "head", r = -12, e = "out" },
        { t = 9, p = "head", r = 12, e = "in" },
        { t = 17, p = "head", r = 86, e = "out" },
        { t = 20, p = "head", r = 82, e = "in_out" },
        { t = 28, p = "head", r = 91 },
--  手臂：前举 87/92 -> 栽倒瞬间甩到 96/104（最高的那一帧）-> 摊平 84/92
        { t = 0, p = "armL", r = 87 },
        { t = 4, p = "armL", r = 96, e = "out" },
        { t = 11, p = "armL", r = 80, e = "in" },
        { t = 18, p = "armL", r = 86, e = "out" },
        { t = 28, p = "armL", r = 84 },
        { t = 0, p = "armR", r = 92 },
        { t = 4, p = "armR", r = 104, e = "out" },
        { t = 11, p = "armR", r = 86, e = "in" },
        { t = 18, p = "armR", r = 94, e = "out" },
        { t = 28, p = "armR", r = 92 },
        { t = 0, p = "legL", r = 0 },
        { t = 5, p = "legL", r = 16, e = "out" },
        { t = 11, p = "legL", r = -38, e = "in" },
        { t = 17, p = "legL", r = -74, e = "out" },
        { t = 21, p = "legL", r = -86, e = "in_out" },
        { t = 28, p = "legL", r = -90 },
        { t = 0, p = "legR", r = 0 },
        { t = 7, p = "legR", r = 10, e = "out" },
        { t = 13, p = "legR", r = -30, e = "in" },
        { t = 19, p = "legR", r = -68, e = "out" },
        { t = 23, p = "legR", r = -84, e = "in_out" },
        { t = 28, p = "legR", r = -88 },
    })
    -- 死亡：苦力怕 / 蜘蛛（没有手臂，四条 / 八条腿折平贴地）
    local function DieLegs(name, T, legs, drop)
        local keys = {
            { t = 0, p = "body", y = 0 },
            { t = 4, p = "body", y = 0.012, e = "out" },
            { t = 14, p = "body", y = drop, e = "in" },
            { t = 30, p = "body", y = drop },
        }
        for i = 1, #legs do
            local leg, dir = legs[i][1], legs[i][2]
            keys[#keys + 1] = { t = 0, p = leg, r = 0 }
            keys[#keys + 1] = { t = 14, p = leg, r = 86 * dir, e = "out" }
            keys[#keys + 1] = { t = 30, p = leg, r = 90 * dir }
        end
        RegAnim(name, T, false, keys)
    end
    DieLegs("monster_die_creeper", 30, {
        { "legFL", 1 }, { "legBL", -1 }, { "legFR", 1 }, { "legBR", -1 },
    }, -0.19)
    -- Boss 保留旧折线腿的倒地轨道。
    local spiderDie = {
        { t = 0, p = "body", y = 0 },
        { t = 4, p = "body", y = 0.012, e = "out" },
        { t = 14, p = "body", y = -0.22, e = "in" },
        { t = 30, p = "body", y = -0.22 },
        { t = 0, p = "head", r = 0 },
        { t = 14, p = "head", r = 12, e = "out" },
        { t = 30, p = "head", r = 14 },
    }
    local spiderDieLegs = {
        { "leg1L", 1 }, { "leg2L", -1 }, { "leg3L", -1 }, { "leg4L", 1 },
        { "leg1R", -1 }, { "leg2R", 1 }, { "leg3R", 1 }, { "leg4R", -1 },
    }
    for i = 1, #spiderDieLegs do
        local name, dir = spiderDieLegs[i][1], spiderDieLegs[i][2]
        spiderDie[#spiderDie + 1] = { t = 0, p = name, r = 0 }
        spiderDie[#spiderDie + 1] = { t = 14, p = name, r = 16 * dir, e = "out" }
        spiderDie[#spiderDie + 1] = { t = 30, p = name, r = 20 * dir }
    end
    RegAnim("monster_die_spider_boss", 30, false, spiderDie)
    -- 苦力怕爆炸：不播倒地，直接整只消失（见 mobs.Draw 的 poof 分支），
    -- 但 die 动画名仍然要存在 —— 缺少会回落成 "die"，注册表里没有会静默不播。
    RegAnim("monster_die_poof", 12, false, {
        { t = 0, p = "body", y = 0 },
        { t = 12, p = "body", y = -0.05, e = "in" },
    })
    -- 复制人形走路腿部与躯干起伏轨道，供持武器时手臂保持抬起使用。
    local function LegsOnlyKeys()
        local out = {} -- 输出关键帧数组
        for i = 1, #walkFrames do
            local k = walkFrames[i] -- 当前读取的走路关键帧
            if k.p == "legL" or k.p == "legR" or k.p == "body" then
                out[#out + 1] = { t = k.t, p = k.p, r = k.r, y = k.y, e = k.e }
            end
        end
        return out
    end
    -- 猪灵金剑：无目标默认手持（剑平指前方）；有目标时手臂抬起、走路腿部迈动而手不放下。
    RegAnim("piglin_idle_sword", 80, true, {
        { t = 0, p = "body", y = 0 }, { t = 40, p = "body", y = 0.008, e = "in_out" }, { t = 80, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 }, { t = 40, p = "head", r = 1.2, e = "in_out" }, { t = 80, p = "head", r = 0, e = "in_out" },
        { t = 0, p = "armR", r = 0 }, { t = 40, p = "armR", r = 3, e = "in_out" }, { t = 80, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 }, { t = 40, p = "armL", r = 1.5, e = "in_out" }, { t = 80, p = "armL", r = 0, e = "in_out" },
    })
    local pigWalkSword = LegsOnlyKeys() -- 金剑行走关键帧表
    local swordArmKeys = { { 0, 48 }, { 6.5, 50 }, { 13, 48 }, { 19.5, 46 }, { 26, 48 } } -- 右臂前举微摆节点
    local swordArmLKeys = { { 0, 0 }, { 6.5, 14 }, { 13, 0 }, { 19.5, -14 }, { 26, 0 } } -- 左臂自然摆动节点
    for i = 1, #swordArmKeys do
        local sk = swordArmKeys[i] -- 当前右臂节点 {时间, 角度}
        pigWalkSword[#pigWalkSword + 1] = { t = sk[1], p = "armR", r = sk[2], e = "in_out" }
    end
    for i = 1, #swordArmLKeys do
        local sk = swordArmLKeys[i] -- 当前左臂节点 {时间, 角度}
        pigWalkSword[#pigWalkSword + 1] = { t = sk[1], p = "armL", r = sk[2], e = "in_out" }
    end
    RegAnim("piglin_walk_sword", 26, true, pigWalkSword)
    RegAnim("piglin_ready_sword", 60, true, {
        { t = 0, p = "armR", r = 48 }, { t = 30, p = "armR", r = 51, e = "in_out" }, { t = 60, p = "armR", r = 48, e = "in_out" },
        { t = 0, p = "armL", r = 8 }, { t = 30, p = "armL", r = 12, e = "in_out" }, { t = 60, p = "armL", r = 8, e = "in_out" },
        { t = 0, p = "body", r = 0 }, { t = 30, p = "body", r = 2, e = "in_out" }, { t = 60, p = "body", r = 0, e = "in_out" },
    })
    RegAnim("piglin_swing_sword", 36, false, {
        { t = 0, p = "armR", r = 50, e = "out" }, { t = 9, p = "armR", r = 100, e = "out" },
        { t = 18, p = "armR", r = 10, e = "in" }, { t = 26, p = "armR", r = -12, e = "in_out" },
        { t = 36, p = "armR", r = 50, e = "in_out" },
        { t = 0, p = "armL", r = -8 }, { t = 9, p = "armL", r = -24, e = "out" },
        { t = 18, p = "armL", r = 22, e = "in_out" }, { t = 36, p = "armL", r = 8, e = "in_out" },
        { t = 0, p = "body", r = 0, x = 0, y = 0 }, { t = 9, p = "body", r = -3, x = -0.01, y = 0, e = "out" },
        { t = 18, p = "body", r = 8, x = 0.05, y = -0.02, e = "in" }, { t = 36, p = "body", r = 0, x = 0, y = 0, e = "in_out" },
    })
    -- 猪灵金矛：不锁俯仰的段落枪尖仰角 = armR + 36，由表现层按动画名给 spearPitchOverride 锁角。
    RegAnim("piglin_idle_spear", 80, true, {
        { t = 0, p = "armR", r = 4 }, { t = 40, p = "armR", r = 8, e = "in_out" }, { t = 80, p = "armR", r = 4, e = "in_out" },
        { t = 0, p = "armL", r = -2 }, { t = 40, p = "armL", r = -5, e = "in_out" }, { t = 80, p = "armL", r = -2, e = "in_out" },
        { t = 0, p = "body", y = 0 }, { t = 40, p = "body", y = 0.008, e = "in_out" }, { t = 80, p = "body", y = 0, e = "in_out" },
    })
    local pigWalkSpear = LegsOnlyKeys() -- 金矛行走关键帧表
    local spearArmKeys = { { 0, 32 }, { 6.5, 34 }, { 13, 32 }, { 19.5, 30 }, { 26, 32 } } -- 持矛臂前举微摆节点
    for i = 1, #spearArmKeys do
        local sk = spearArmKeys[i] -- 当前持矛臂节点 {时间, 角度}
        pigWalkSpear[#pigWalkSpear + 1] = { t = sk[1], p = "armR", r = sk[2], e = "in_out" }
    end
    RegAnim("piglin_walk_spear", 26, true, pigWalkSpear)
    RegAnim("piglin_ready_spear", 60, true, {
        { t = 0, p = "armR", r = 32 }, { t = 30, p = "armR", r = 35, e = "in_out" }, { t = 60, p = "armR", r = 32, e = "in_out" },
        { t = 0, p = "armL", r = -10 }, { t = 30, p = "armL", r = -14, e = "in_out" }, { t = 60, p = "armL", r = -10, e = "in_out" },
    })
    RegAnim("piglin_thrust_spear", 36, false, {
        { t = 0, p = "armR", r = 32, e = "out" }, { t = 7, p = "armR", r = 14, e = "out" },
        { t = 14, p = "armR", r = 68, e = "out" }, { t = 24, p = "armR", r = 46, e = "in_out" },
        { t = 36, p = "armR", r = 32, e = "in_out" },
        { t = 0, p = "armL", r = -8 }, { t = 14, p = "armL", r = -26, e = "out" }, { t = 36, p = "armL", r = -8, e = "in_out" },
        { t = 0, p = "body", r = 2, x = 0, y = 0 }, { t = 14, p = "body", r = 9, x = 0.06, y = -0.02, e = "out" },
        { t = 36, p = "body", r = 2, x = 0, y = 0, e = "in_out" },
    })
    -- 猪灵弩：默认手持垂手平放；发现目标双臂抬起来端弩，瞄准角由 bowAimLocalDeg 对齐目标。
    RegAnim("piglin_idle_xbow", 80, true, {
        { t = 0, p = "body", y = 0 }, { t = 40, p = "body", y = 0.008, e = "in_out" }, { t = 80, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "armR", r = 0 }, { t = 40, p = "armR", r = 2.5, e = "in_out" }, { t = 80, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 }, { t = 40, p = "armL", r = 1.5, e = "in_out" }, { t = 80, p = "armL", r = 0, e = "in_out" },
    })
    RegAnim("piglin_aim_xbow", 60, true, {
        { t = 0, p = "armR", r = 72 }, { t = 30, p = "armR", r = 75, e = "in_out" }, { t = 60, p = "armR", r = 72, e = "in_out" },
        { t = 0, p = "armL", r = 66 }, { t = 30, p = "armL", r = 69, e = "in_out" }, { t = 60, p = "armL", r = 66, e = "in_out" },
        { t = 0, p = "body", r = -3 }, { t = 30, p = "body", r = -4, e = "in_out" }, { t = 60, p = "body", r = -3, e = "in_out" },
    })
    local pigWalkXbow = LegsOnlyKeys()
    pigWalkXbow[#pigWalkXbow + 1] = { t = 0, p = "armR", r = 72 }
    pigWalkXbow[#pigWalkXbow + 1] = { t = 26, p = "armR", r = 72 }
    pigWalkXbow[#pigWalkXbow + 1] = { t = 0, p = "armL", r = 66 }
    pigWalkXbow[#pigWalkXbow + 1] = { t = 26, p = "armL", r = 66 }
    RegAnim("piglin_walk_xbow", 26, true, pigWalkXbow)
    -- 僵尸猪灵：中立待机手持金剑；仇恨追击参考僵尸走路（双臂前举保持，仅微幅摆动）。
    RegAnim("zombified_idle", 110, true, {
        { t = 0, p = "body", y = 0 }, { t = 28, p = "body", y = 0.007, e = "in_out" }, { t = 60, p = "body", y = 0.011, e = "in_out" },
        { t = 88, p = "body", y = 0.005, e = "in_out" }, { t = 110, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "armR", r = 8 }, { t = 55, p = "armR", r = 11, e = "in_out" }, { t = 110, p = "armR", r = 8, e = "in_out" },
        { t = 0, p = "armL", r = 4 }, { t = 55, p = "armL", r = 6, e = "in_out" }, { t = 110, p = "armL", r = 4, e = "in_out" },
    })
    local zWalk = LegsOnlyKeys() -- 僵尸猪灵仇恨行走关键帧表
    local zArmLKeys = { { 0, 64 }, { 6.5, 67 }, { 13, 64 }, { 19.5, 61 }, { 26, 64 } } -- 左臂前举节点
    local zArmRKeys = { { 0, 70 }, { 6.5, 68 }, { 13, 70 }, { 19.5, 72 }, { 26, 70 } } -- 右臂持剑前举节点
    for i = 1, #zArmLKeys do
        local zk = zArmLKeys[i] -- 当前左臂节点 {时间, 角度}
        zWalk[#zWalk + 1] = { t = zk[1], p = "armL", r = zk[2], e = "in_out" }
    end
    for i = 1, #zArmRKeys do
        local zk = zArmRKeys[i] -- 当前右臂节点 {时间, 角度}
        zWalk[#zWalk + 1] = { t = zk[1], p = "armR", r = zk[2], e = "in_out" }
    end
    RegAnim("zombified_walk", 26, true, zWalk)
    RegAnim("zombified_ready", 60, true, {
        { t = 0, p = "armL", r = 64 }, { t = 30, p = "armL", r = 66, e = "in_out" }, { t = 60, p = "armL", r = 64, e = "in_out" },
        { t = 0, p = "armR", r = 70 }, { t = 30, p = "armR", r = 73, e = "in_out" }, { t = 60, p = "armR", r = 70, e = "in_out" },
    })
    RegAnim("zombified_swing", 36, false, {
        { t = 0, p = "armR", r = 70, e = "out" }, { t = 9, p = "armR", r = 104, e = "out" },
        { t = 18, p = "armR", r = 28, e = "in" }, { t = 36, p = "armR", r = 70, e = "in_out" },
        { t = 0, p = "armL", r = 64 }, { t = 9, p = "armL", r = 84, e = "out" },
        { t = 18, p = "armL", r = 56, e = "in" }, { t = 36, p = "armL", r = 64, e = "in_out" },
        { t = 0, p = "body", r = 0 }, { t = 9, p = "body", r = -3, e = "out" },
        { t = 18, p = "body", r = 7, e = "in" }, { t = 36, p = "body", r = 0, e = "in_out" },
    })
    -- 交易易物查看动画：右臂托金锭举在胸前，头前低看向金锭，缓慢轻点做查看状，双腿站定
    local tiCfg = (type(MCFMonsterConfig) == "table" and type(MCFMonsterConfig.piglin) == "table"
        and type(MCFMonsterConfig.piglin.tradeInspect) == "table") and MCFMonsterConfig.piglin.tradeInspect or nil
    local tiArm = tonumber(tiCfg and tiCfg.armAngle) or 38 -- 托金锭右臂前举角
    local tiHead = tonumber(tiCfg and tiCfg.headPitch) or 36 -- 低头前倾角（正值为低头）
    local tiArmL = tonumber(tiCfg and tiCfg.armLAngle) or 12 -- 左臂自然微前摆角
    local tiBody = tonumber(tiCfg and tiCfg.bodyLean) or 3 -- 身体轻微前倾角
    RegAnim("piglin_barter_inspect", 80, true, {
        { t = 0, p = "armR", r = tiArm }, { t = 40, p = "armR", r = tiArm + 1.5, e = "in_out" }, { t = 80, p = "armR", r = tiArm, e = "in_out" },
        { t = 0, p = "armL", r = tiArmL }, { t = 40, p = "armL", r = tiArmL + 1.5, e = "in_out" }, { t = 80, p = "armL", r = tiArmL, e = "in_out" },
        { t = 0, p = "head", r = tiHead }, { t = 40, p = "head", r = tiHead + 5, e = "in_out" }, { t = 80, p = "head", r = tiHead, e = "in_out" },
        { t = 0, p = "body", r = tiBody }, { t = 40, p = "body", r = tiBody + 1, e = "in_out" }, { t = 80, p = "body", r = tiBody, e = "in_out" },
        { t = 0, p = "legL", r = 0 }, { t = 80, p = "legL", r = 0 },
        { t = 0, p = "legR", r = 0 }, { t = 80, p = "legR", r = 0 },
    })
end
-- 实体注册：把 config 里的数值翻译成 MCFMob.Register 认识的字段。
-- ★ 自定义字段（ranged / fuse / climb）不从这里过 —— 行为函数按 rec.def 回查 config。
-- 每种怪的行为名：写在代码里而不是 config —— 这两个行为与"近战/远程"定位绑死，
-- 忘了填 config 就会静默回落到 hostile（骷髅 attackDamage=0 → 站着不动）。
local BEHAVIOR_OF = {
    skeleton = "monster_archer",
    creeper = "monster_creeper",
    piglin = "monster_piglin",
    zombified_piglin = "monster_zombified_piglin",
}
local function RegisterMob(key, c)
    if type(MCFMob) ~= "table" or type(MCFMob.Register) ~= "function" then return nil end
    local walkAnim = "monster_walk"
    if key == "creeper" then walkAnim = "monster_walk4"
    elseif key == "spider" then walkAnim = "monster_walk8"
    elseif key == "spider_boss" then walkAnim = "monster_walk8_boss" end
    local dieAnim = "monster_die_humanoid"
    if key == "creeper" then dieAnim = "monster_die_creeper"
    elseif key == "spider" then dieAnim = "monster_die_spider"
    elseif key == "spider_boss" then dieAnim = "monster_die_spider_boss"
    elseif key == "zombie" then dieAnim = "monster_die_zombie" end
    -- 僵尸的手臂常态前举，走路 / 挥击都得用自己那套，不能跟骷髅猪灵共用
    local idleAnim = "monster_idle"
    if key == "spider" then idleAnim = "monster_idle_spider" end
    local attackAnim = (key == "creeper") and "monster_swell"
        or (key == "skeleton") and "monster_shoot"
        or (key == "spider") and "monster_swing_spider" or "monster_swing"
    if key == "zombie" then
        idleAnim, walkAnim, attackAnim = "monster_idle_zombie", "monster_walk_zombie",
            "monster_swing_zombie"
    end
    -- 骷髅的待机 / 走路用自己那套：弓垂在手心下方（见 BuildAnims 的 HoldDown）
    if key == "skeleton" then
        idleAnim, walkAnim = "monster_idle_skel", "monster_walk_skel"
    end
    if key == "piglin" then
        idleAnim, walkAnim, attackAnim, dieAnim = "piglin_idle_sword", "piglin_walk_sword",
            "piglin_swing_sword", "monster_die_humanoid"
    elseif key == "zombified_piglin" then
        idleAnim, walkAnim, attackAnim, dieAnim = "zombified_idle", "zombified_walk",
            "zombified_swing", "monster_die_zombie"
    end
    -- 骷髅的"拉弓 / 松弦"是两段独立动画（见 BuildAnims）：
    --   bowdraw    = 抬手到满弓并**保持**，拉弓期间一直播它；
    --   bowrelease = 放箭后的 12 帧收臂。
    -- attack 仍保留 monster_shoot，给别的路径兜底。
    local bowDrawAnim, bowReleaseAnim = nil, nil
    if key == "skeleton" then
        bowDrawAnim, bowReleaseAnim = "monster_bowdraw", "monster_bowrelease"
    end
    local armorChance = Num(c.armorChance, 0)
    return MCFMob.Register("monster_" .. key, {
        name = c.name or key,
        skin = "monster_" .. key,
        hp = Num(c.hp, 20),
        team = nil,
        hostile = true,
        behavior = c.behavior or BEHAVIOR_OF[key] or "hostile",
        wander = false,
        speed = Num(c.speed, 0.5),
        -- 骷髅的伤害走箭矢（damage 字段只在 FireArrow 里用），近战必须是 0，
        -- 否则 hostile 行为会让它贴脸开始砍。
        attackDamage = (key == "skeleton" or key == "creeper") and 0 or Num(c.damage, 0),
        aggroRange = Num(c.aggroRange, 16),
        attackRange = Num(c.attackRange, 1.15),
        attackCooldown = Num(c.attackCooldown, 25),
        -- roamRange = 0 表示不用出生点拴绳夹紧（猪灵与僵尸猪灵各自行为内管理追击范围）
        roamRange = (key == "piglin" or key == "zombified_piglin") and 0 or (Num(c.aggroRange, 16) + 2),
        stepDownCells = 3,
        loot = c.loot,   -- 掉落表：由 mobs.Update 的掉落轮统一结算（确定性）
        climb = c.climb == true,
        climbSpeed = Num(c.climbSpeed, 1.5),
        anims = {
            idle = idleAnim,
            walk = walkAnim,
            attack = attackAnim,
            die = dieAnim,
            bowdraw = bowDrawAnim,
            bowrelease = bowReleaseAnim,
        },
    }) ~= nil
end
local built = false
-- 皮肤 + 动画 + 实体注册。皮肤注册表由人物模块在更晚的装载阶段建好，
-- 所以只能幂等重试（由物理帧调用），装载期不硬依赖。
function MON.Ensure()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterSkin) ~= "function" then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table"
        or type(MCFActors.Anim) ~= "table" then
        return false
    end
    if built and MCFActors.Skin.Get("monster_zombie") ~= nil then return true end
--  ★ built 只在整轮注册跑完之后才置 true：中途抛错时下一帧还会重试，
--    不会像以前那样"半成品也当成功"，导致剩下的怪永远补不上。
    BuildAnims()
    if type(MCFMob.RegisterBehavior) == "function" then
        MCFMob.RegisterBehavior("monster_archer", MON.ArcherBehavior)
        MCFMob.RegisterBehavior("monster_creeper", MON.CreeperBehavior)
        MCFMob.RegisterBehavior("monster_piglin", MON.PiglinBehavior)
        MCFMob.RegisterBehavior("monster_zombified_piglin", MON.ZombifiedPiglinBehavior)
    end
    local n = 0
    for i = 1, #MCFMonsterKinds do
        local key = MCFMonsterKinds[i]
        local c = Cfg(key)
        if c ~= nil then
            MON.Configs = MON.Configs or {}
            MON.Configs[key] = c
            local skinDef = nil
            local okBuild, err = pcall(function()
                if key == "creeper" then
                    skinDef = BuildCreeper(key, c)
                elseif key == "spider" then
                    skinDef = BuildSpider(key, c)
                elseif key == "spider_boss" then
                    skinDef = BuildSpiderBoss(key, c)
                else
                    skinDef = BuildHumanoid(key, c)
                end
            end)
--  ★ 单个种类建骨架失败不能连累后面的种类：以前这里是裸调用，
--    一个 kind 抛错就会让 Ensure 整体中断、built 已经置 true，
--    剩下的怪（包括僵尸）永远注册不上 —— 表现就是"一只怪都不刷"。
            if not okBuild then
                LogLine("skin build failed key=" .. tostring(key) .. " err=" .. tostring(err))
                skinDef = nil
            end
            if skinDef ~= nil then
                if MCFMob.RegisterSkin("monster_" .. key, skinDef) == nil then
                    LogLine("skin register failed key=" .. key)
                else
                    n = n + 1
                end
--  实体注册也包一层：某些装载阶段 MCFMob.Register 会拒收，裸调用会把整轮打断。
                local okReg, errReg = pcall(RegisterMob, key, c)
                if not okReg then
                    LogLine("mob register failed key=" .. tostring(key) .. " err=" .. tostring(errReg))
                end
            end
        end
    end
    built = true
    LogLine("registered monsters=" .. tostring(n))
    return true
end
-- = 生成 =====================================================================
-- 确定性抽护甲：种子只来自落点（各端算出来一样），不用 math.random。
-- 不再混帧号：自然生成改为共同事件后，收端执行事件时可能比房主晚一帧，
-- 帧号一进种子就会让同一只怪在两端穿不同的护甲。
-- 返回 nil = 这只不穿；否则返回 { head/chest/legs/feet = 材质名 }。
-- ★ 材质按权重抽（MCFMonsterArmorWeights），不是均匀取模 —— 均匀取模时六分之一都是
--   下界合金，一场下来满地下界合金僵尸。各部位也各用一路哈希，避免"穿胸甲就必戴头盔"。
--   哈希：Lehmer 迭代（乘 48271 模 2^31-1）里每一轮再乘一次盐。
--   为什么不直接把盐当加数？那样 h = A·seed + B(盐) 是仿射的，两路哈希只差一个
--   固定偏移 —— 一边用"是否穿甲"卡掉 70% 的种子，另一边抽材质就跟着偏成一片铜
--   （实测铜 48%、下界合金 0%）。乘盐让两路真正分开。
--   所有中间量都 < 2^31·98 ≈ 2.1e11 < 2^53，双精度下完全精确，各端算出同一个值。
local ARMOR_MOD = 2147483647
local function RollHash(seed, salt)
    local h = (math.floor(math.abs(Num(seed, 0))) % 1000003) + 7
    local s = ((math.floor(tonumber(salt) or 1)) % 97) + 2
    for _ = 1, 5 do
        h = (h * 48271) % ARMOR_MOD
        h = (h * s) % ARMOR_MOD
    end
    return math.floor(h / 4096) % 1000
end
local function PickArmorMat(roll)
    local weights = MCFMonsterArmorWeights
    if type(weights) == "table" and #weights > 0 then
        local total = 0
        for i = 1, #weights do
            local w = math.max(0, math.floor(Num(type(weights[i]) == "table" and weights[i][2], 0)))
            total = total + w
        end
        if total > 0 then
            local hit = roll % total
            local acc = 0
            for i = 1, #weights do
                local row = weights[i]
                local name = type(row) == "table" and row[1] or nil
                local w = math.max(0, math.floor(Num(type(row) == "table" and row[2], 0)))
                if type(name) == "string" and w > 0 then
                    acc = acc + w
                    if hit < acc then return name end
                end
            end
        end
    end
    local mats = MCFMonsterArmorMats
    if type(mats) ~= "table" or #mats < 1 then return nil end
    return mats[1 + (roll % #mats)]
end
function MON.RollArmor(key, seed)
    if type(MCFMonsterArmored) ~= "table" or MCFMonsterArmored[key] ~= true then return nil end
    local c = Cfg(key)
    local chance = Num(c and c.armorChance, 0)
    if chance <= 0 then return nil end
    if RollHash(seed, 1) % 100 >= chance then return nil end
    local mat = PickArmorMat(RollHash(seed, 2))
    if mat == nil then return nil end
    local set = { chest = mat }              -- 至少一件胸甲，否则看不出来穿了
    if RollHash(seed, 3) % 100 < 55 then set.head = mat end
    if RollHash(seed, 4) % 100 < 45 then set.legs = mat end
    if RollHash(seed, 5) % 100 < 30 then set.feet = mat end
    return set
end
-- 生成一只怪：kind 认 "zombie" / "monster_zombie" 等，x / y 是世界坐标（脚底中心）。
-- opts 原样转给 MCFMob.Spawn，另外补 tag="monster" 与护甲。
function MON.SpawnAt(kind, x, y, opts)
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return nil end
    local name = tostring(kind or "")
    local key = string.gsub(name, "^monster_", "")
    if Cfg(key) == nil then return nil end
    -- 注册表重载时 Ensure 可能抛错；已经注册好的 def 仍可继续生成
    local okEnsure, errEnsure = pcall(MON.Ensure)
    if not okEnsure then
        LogLine("ensure failed key=" .. tostring(key) .. " err=" .. tostring(errEnsure))
    end
    local call = {}
    if type(opts) == "table" then
        for k, v in pairs(opts) do call[k] = v end
    end
    if call.tag == nil then call.tag = "monster" end
    if call.dim == nil then call.dim = 0 end
    local inBloodmoon = type(data) == "table" and data.mcfMode == "bloodmoon"
    if call.armor == nil and not inBloodmoon then
        call.armor = MON.RollArmor(key, math.floor(x) + math.floor(y) * 31)
    end
    local ok, rec = MCF_Invoke(MCFMob.Spawn, "monster_" .. key, x, y, call)
    if not ok or type(rec) ~= "table" then return nil end
    MON.InitMobWeapon(key, rec, call)
    return rec
end
-- 自然生成的共同事件：载荷 "dim|x|y|kind|facing|n[|t]"。
-- 落点、种类、朝向都由房主算好，收端不再抽签/扫地形；护甲由落点确定性抽，两端一致。
-- 末尾 |t 只给"玩家出生测试怪"用，收端在记录上补 testSpawn 标记。
local function SendNaturalSpawn(kind, x, y, dir, dim, test)
    local d = math.floor(tonumber(dim) or 0)
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table"
        or type(Grid.Api.SendEventLater) ~= "function" then
        -- 单机 / 同步层未就绪：退回本地直接生成
        local rec = MON.SpawnAt(kind, x, y, { facing = dir, dim = d })
        if rec == nil then return false end
        rec.dir = dir
        if test == true then rec.testSpawn = true end
        LogLine("spawn local fallback kind=" .. tostring(kind)
            .. " id=" .. tostring(rec.id))
        return true
    end
    local box = data.mcfMonsters
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfMonsters = box
    end
    box.natSeq = math.floor(tonumber(box.natSeq) or 0) + 1
    local token = string.format("%d-%d-%s",
        math.floor(tonumber(data.mcfFrame) or 0), box.natSeq, tostring(kind))
    local packet = string.format("%d|%.2f|%.2f|%s|%d|n|%s",
        d, x, y, tostring(kind), dir, token)
    if test == true then packet = packet .. "|t" end
    -- 双通道：目标路径 + 空 filename 广播；任一路径死信时另一路仍能到，收端 token 去重。
    local target = MCF_Target("_mcf")
    local sent = Grid.Api.SendEventLater("MCF_SpawnMonster", packet, target) == true
    if Grid.Api.SendEventLater("MCF_SpawnMonster", packet, "") == true then sent = true end
    -- 与动物同口径：队列满 / 目标解析失败时直接同步发送一次，避免整局无怪。
    if not sent and type(Grid.Api.SendSyncPacket) == "function" then
        local okDirect, direct = pcall(Grid.Api.SendSyncPacket,
            "MCF_SpawnMonster", packet, "")
        sent = okDirect and direct == true
    end
    if not sent then
        LogLine("spawn request refused kind=" .. tostring(kind)
            .. " target=" .. tostring(target)
            .. " frame=" .. tostring(data and data.mcfFrame))
        return false
    end
    -- 占位：事件落地前 FarFromMonsters 也要能看到这只，否则开局几只怪会叠在一格
    box.pending = box.pending or {}
    box.pending[#box.pending + 1] = {
        x = x,
        f = math.floor(tonumber(data.mcfFrame) or 0),
        dim = d,
    }
    -- 房主本机也立即落一只，并用 token 去重；事件以后回环也不会生成第二只。
    local okApply, applied = pcall(MON.OnSpawnEvent, packet)
    if not okApply then
        LogLine("spawn apply error kind=" .. tostring(kind)
            .. " err=" .. tostring(applied))
        return false
    end
    if applied ~= true then
        LogLine("spawn apply failed kind=" .. tostring(kind)
            .. " packet=" .. tostring(packet))
        return false
    end
    return true
end
-- 存活的怪物数量：不传 dim = 含各维度（手动生成上限用）；
-- 传 dim（数字）= 只统计该维度（主世界 / 下界自然刷怪各自按维度算上限）。
function MON.Count(dim)
    local want = tonumber(dim)
    if want ~= nil then want = math.floor(want) end
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return 0 end
    local n = 0
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.tag == "monster" and rec.alive == true then
            if want == nil then
                n = n + 1
            else
                local d = tonumber(rec.dim)
                if d == nil then d = tonumber(rec.worldIndex) end
                if math.floor(d or 0) == want then n = n + 1 end
            end
        end
    end
    return n
end
-- 玩家出生后在同一位置放一只测试怪（默认蜘蛛）。
-- ★ 只在房主端抽签；生成走共同事件，各端用同一个 seq 写同一只，不会撞号。
-- ★ 每名玩家只放一次：box.testSpawned[pid] 记已处理的玩家编号（写进共享 data，
--   中途加入的端读同一份，不会补放第二只）。
function MON.SpawnTestOnPlayers(frame)
    local cfg = MCFMonsterSpawnOnPlayer -- 测试生成配置
    if type(cfg) ~= "table" or cfg.enabled ~= true then return 0 end
    if type(data) ~= "table" then return 0 end
    local box = data.mcfMonsters -- 怪物共享状态
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfMonsters = box
    end
    if type(box.testSpawned) ~= "table" then box.testSpawned = {} end
    local players = type(data.mcfPlayers) == "table" and data.mcfPlayers.byId or nil
    if type(players) ~= "table" then return 0 end
    local serial = 0 -- 当前世界序号
    if type(MCFPlayers) == "table" and type(MCFPlayers.WorldSerial) == "function" then
        local ok, s = MCF_Invoke(MCFPlayers.WorldSerial)
        if ok then serial = math.floor(Num(s, 0)) end
    end
    local f = math.floor(Num(frame, 0))
    local kind = tostring(cfg.kind or "spider") -- 测试怪种类
    local n = 0 -- 本次放下的只数
    local ids = {} -- 排序后的玩家编号（保证各端处理顺序一致）
    for key, rec in pairs(players) do
        if type(rec) == "table" and rec.retired ~= true and rec.isTestDummy ~= true then
            ids[#ids + 1] = tostring(rec.id or key)
        end
    end
    table.sort(ids)
    for i = 1, #ids do
        local rec = players[ids[i]]
        local pid = tostring(rec and rec.id or ids[i]) -- 玩家稳定编号
        local spawned = rec and tonumber(rec.spawnedSerial) or nil -- 人物出生的世界序号
        if spawned ~= nil and (serial <= 0 or spawned == serial) and box.testSpawned[pid] == nil then
            local x, y = tonumber(rec.x), tonumber(rec.y)
            if x ~= nil and y ~= nil then
                local dim = math.floor(Num(rec.worldIndex, 0)) -- 玩家所在维度
                -- 朝向按玩家编号确定性取，不用随机源：各端算出来必须一致
                local dir = (RollHash(math.floor(Num(rec.id, 0)), 7) % 2 == 0) and 1 or -1
                if SendNaturalSpawn(kind, x, y, dir, dim, true) then
                    box.testSpawned[pid] = f
                    n = n + 1
                    LogLine("test spawn request " .. kind
                        .. " for pid=" .. pid .. " dim=" .. tostring(dim)
                        .. " x=" .. string.format("%.0f", x) .. " y=" .. string.format("%.0f", y))
                end
            end
        end
    end
    return n
end
-- 某一格的地表（世界 y）：复用世界层现成的地表查询（行号从顶部数，
-- 手写扫描很容易扫反，扫反了怪会被埋进地里）。
local function SurfaceYAtWorld(x)
    local rows, top = 0, 0
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        rows = math.floor(tonumber(Grid.Grid.rows) or 0)
        top = (tonumber(Grid.Grid.originY) or 0) + 1
    end
    local span = rows + 2
    if type(mcf_api_SurfaceAtWorld) == "function" then
        local ok, y = MCF_Invoke(mcf_api_SurfaceAtWorld, x, top, span)
        if ok and tonumber(y) ~= nil then return tonumber(y) end
    end
    if type(mcf_api_GroundSurfaceAtWorld) == "function" then
        local ok, y = MCF_Invoke(mcf_api_GroundSurfaceAtWorld, x, top, span, 3)
        if ok and tonumber(y) ~= nil then return tonumber(y) end
    end
    return nil
end
-- Y 键：X 取鼠标所在列，Y 取这一列的地表；只发落点，收端不重算地形
function MON.ManualSpawnFromMouse()
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    local gg = Grid.Grid
    if type(gg.MouseWorld) ~= "function" or type(gg.CellFromWorld) ~= "function" then
        return false
    end
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    local wx, wy = gg.MouseWorld()
    if wx == nil then return false end
    local col, row = gg.CellFromWorld(wx, wy or 0)
    if col == nil then return false end
    if type(gg.InRange) == "function" and gg.InRange(col, tonumber(row) or 0) ~= true
        and type(gg.ClampCol) == "function" then
        col = gg.ClampCol(col)
    end
    local unit = CellSize()
    local originX = tonumber(gg.originX) or 0
    local x = originX + (col + 0.5) * unit
    local topY = nil
    if dim ~= 0 and type(Blocks) == "table" and type(Blocks.WithViewDim) == "function" then
        local ok, out = pcall(Blocks.WithViewDim, dim, function() return SurfaceYAtWorld(x) end)
        if ok then topY = out end
    else
        topY = SurfaceYAtWorld(x)
    end
    if topY == nil then
        LogLine("manual spawn refused: no solid block in column " .. tostring(col))
        return false
    end
    local packet = tostring(dim) .. "|" .. tostring(math.floor(x))
        .. "|" .. tostring(math.floor(topY))
    if type(Grid.Api) ~= "table" or type(Grid.Api.SendEventLater) ~= "function" then
        LogLine("manual spawn refused: sync layer missing")
        return false
    end
    if Grid.Api.SendEventLater("MCF_SpawnMonster", packet, MCF_Target("_mcf")) ~= true then
        LogLine("manual spawn refused: event queue full")
        return false
    end
    return true
end
-- 共同事件入口（根 script.lua 的 MCF_SpawnMonster 转进来）。
-- 手动 Y 键：params = "dim|x|y"，抽签交给共享随机池，各端同帧取值相同。
-- 自然生成：params = "dim|x|y|kind|facing|n[|t]"，参数已由房主算好，收端不再抽签。
function MON.OnSpawnEvent(packet)
    if type(data) ~= "table" then return false end
    local fields = {}
    -- 拆分必须用 + 而不是 *：Lua 5.1 的 gmatch 会在每个分隔符处再吐一个空串，
    -- 用 * 会让字段整体后移一位，x 读成空串后直接 return false（无任何日志）
    for part in string.gmatch(tostring(packet or ""), "([^|]+)") do
        fields[#fields + 1] = part
    end
    if #fields < 3 then return false end
    local dim = math.floor(tonumber(fields[1]) or 0)
    local x = tonumber(fields[2])
    local y = tonumber(fields[3])
    if x == nil or y == nil or x ~= x or y ~= y then return false end
    local box = data.mcfMonsters
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfMonsters = box
    end
-- 自然生成：房主已经把种类 / 朝向 / 落点定死，收端只负责写同一份记录。
    if #fields >= 6 and fields[6] == "n" then
        local kind = tostring(fields[4] or "")
        local key = string.gsub(kind, "^monster_", "")
        if Cfg(key) == nil then
            LogLine("event spawn unknown kind=" .. tostring(kind))
            return false
        end
        local dir = (tonumber(fields[5]) == -1) and -1 or 1
        local token = tostring(fields[7] or "")
        if token ~= "" then
            box.tokens = box.tokens or {}
            if box.tokens[token] == true then return true end
        end
-- 只有主世界的自然生成才把 box.seeded 置真；下界猪灵走独立状态 box.nether，
-- 不能因为下界先刷了一只就把主世界开局首撒（INITIAL）跳过。
        if dim == 0 then box.seeded = true end
        local rec = MON.SpawnAt(kind, x, y, {
            facing = dir,
            dim = dim,
            srcKey = (token ~= "") and token or nil,
        })
        if rec == nil then
            LogLine("event spawn failed kind=" .. tostring(kind)
                .. " dim=" .. tostring(dim)
                .. " x=" .. string.format("%.0f", x)
                .. " y=" .. string.format("%.0f", y))
            return false
        end
        if token ~= "" then box.tokens[token] = true end
        rec.dir = dir
        if fields[8] == "t" then rec.testSpawn = true end
        LogLine("spawn " .. tostring(kind) .. " id=" .. tostring(rec.id)
            .. " dim=" .. tostring(dim)
            .. " x=" .. string.format("%.0f", x) .. " y=" .. string.format("%.0f", y))
        return true
    end
-- 手动生成：落点取整，抽签走共享随机池，写同一份 data。
    x, y = math.floor(x), math.floor(y)
    local f = math.floor(tonumber(data.mcfFrame) or 0)
    if box.manualFrame ~= nil
        and (f - math.floor(tonumber(box.manualFrame) or 0)) < MON.MANUAL_GAP then
        return false
    end
    if MON.Count() >= MON.MANUAL_CAP then
        LogLine("manual spawn refused: cap " .. tostring(MON.MANUAL_CAP))
        return false
    end
    box.manualFrame = f
    -- 手动池：Boss 不参与 Y 键随机，只在文件里保留独立配置
    local pool = MCFMonsterManualKinds -- 手动生成候选种类
    if type(pool) ~= "table" or #pool == 0 then
        pool = MCFMonsterKinds -- 配置缺失时回落完整列表
    end
    local kind = pool[RandInt(1, #pool)] or "zombie"
    local dir = (RandInt(1, 2) == 1) and 1 or -1
    local rec = MON.SpawnAt(kind, x, y, { facing = dir, dim = dim })
    if rec == nil then return false end
    rec.dir = dir
    LogLine("manual spawn " .. tostring(kind) .. " id=" .. tostring(rec.id)
        .. " dim=" .. tostring(dim)
        .. " x=" .. string.format("%.0f", x) .. " y=" .. string.format("%.0f", y))
    return true
end
-- = 行为 =====================================================================
-- 视线：从 (x0,y0) 到 (x1,y1) 之间有没有实心方块挡着。
-- ★ 旧实现只看水平距离（mobs.NearestPlayerOf 不带视线），玩家躲在山洞另一侧，
--   骷髅照样原地开弓 —— 用户反馈"看不见也会一直瞄射"。
-- 采样步长 0.22 格：比玩家身体半宽（0.16 格）细，一格厚的墙不会被漏掉；
-- 出手点自身 0.6 格内不判（骷髅常贴墙根站，胸口可能正好压在墙的边沿上）。
function MON.HasLineOfSight(x0, y0, x1, y1, dim)
    if type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function" then return true end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return true end
    local cell = CellSize()
    local dx, dy = (x1 - x0), (y1 - y0)
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-6 then return true end
    local steps = math.max(1, math.ceil(len / (cell * 0.22)))
    local function Scan()
        for i = 1, steps do
            local t = i / steps
            if len * t > cell * 0.6 then
                local col, row = nil, nil
                if type(Grid.Grid.CellFromWorldClamped) == "function" then
                    col, row = Grid.Grid.CellFromWorldClamped(x0 + dx * t, y0 + dy * t)
                elseif type(Grid.Grid.CellFromWorld) == "function" then
                    col, row = Grid.Grid.CellFromWorld(x0 + dx * t, y0 + dy * t)
                end
                if col ~= nil and Blocks.IsSolid(col, row) == true then return false end
            end
        end
        return true
    end
    local d = math.floor(tonumber(dim) or 0)
    if type(Blocks.WithViewDim) == "function" then
        local ok, got = MCF_Invoke(Blocks.WithViewDim, d, Scan)
        if ok and got ~= nil then return got ~= false end
    end
    return Scan() ~= false
end
-- 寻路（2026-12-08 用户需求）：在格子网格上做 BFS，返回
--   steps  = 从骷髅脚下到玩家脚下最少要走几格（走不通 / 超过 maxSteps 返回 nil）
--   nextX  = 第一步落点的世界 x（骷髅只会横向走，竖直靠物理引擎的台阶跳跃 / 下落）
-- 口径（行号从地图顶端往下数，+1 = 往下）：
--   · 身体占两格（height 1.9）：站立格 (c,r) 与头顶那格 (c,r-1) 都空；
--   · 允许平移、上 1 格（跳台阶）、下最多 3 格（与 def.stepDownCells 一致）；
--   · 4 邻接 = 曼哈顿步数，和玩家"走多少格"的直觉一致。
-- 只在每 repathFrames 帧调一次（见 ArcherBehavior），单次最多扫 13 格见方，开销可控。
function MON.PathSteps(x0, y0, x1, y1, dim, maxSteps)
    if type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function" then return nil end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local cellFn = Grid.Grid.CellFromWorldClamped or Grid.Grid.CellFromWorld
    if type(cellFn) ~= "function" then return nil end
    maxSteps = math.max(1, math.floor(tonumber(maxSteps) or 13))
    local originX = tonumber(Grid.Grid.originX) or 0
    local function Walk()
        local c0, r0 = cellFn(x0, y0)
        local c1, r1 = cellFn(x1, y1)
        if c0 == nil or r0 == nil or c1 == nil or r1 == nil then return nil end
        c0, r0, c1, r1 = math.floor(c0), math.floor(r0), math.floor(c1), math.floor(r1)
--  脚底正好压在方块顶面时 floor 会落进地面那一格：往上挪一格才是落脚格
        local function StandCell(c, r)
            local guard = 0
            while Blocks.IsSolid(c, r) == true and guard < 3 do
                r, guard = r - 1, guard + 1
            end
            return c, r
        end
        c0, r0 = StandCell(c0, r0)
        c1, r1 = StandCell(c1, r1)
        local freeCache = {}
        local function Free(c, r)
            local k = c .. ":" .. r
            local v = freeCache[k]
            if v == nil then
-- 身体占两格：脚下那格与头顶那格（r-1）都得空（IsSolid 是 C 侧调用，同一格只查一次）
                v = (Blocks.IsSolid(c, r) ~= true and Blocks.IsSolid(c, r - 1) ~= true)
                freeCache[k] = v
            end
            return v
        end
        if not Free(c1, r1) then
-- 玩家头顶被压住（蹲在单格洞里）：往上找一个能站两格的空腔
            local found = nil
            for d = 1, 3 do
                if Free(c1, r1 - d) then found = r1 - d; break end
            end
            if found == nil then return nil end
            r1 = found
        end
        local key0 = c0 .. ":" .. r0
        if c0 == c1 and r0 == r1 then return 0, nil end
        local queue, depth, first, head = { key0 }, { [key0] = 0 }, { [key0] = nil }, 1
        local seen = { [key0] = true }
        local cellOf = { [key0] = { c0, r0 } }
        while head <= #queue do
            local key = queue[head]; head = head + 1
            local cc, rr = cellOf[key][1], cellOf[key][2]
            local d = depth[key]
            if d >= maxSteps then
                seen[key] = true
            else
                for _, mv in ipairs({ { 1, 0 }, { -1, 0 }, { 1, 1 }, { -1, 1 },
                                      { 1, -1 }, { -1, -1 }, { 1, -2 }, { -1, -2 },
                                      { 1, -3 }, { -1, -3 } }) do
                    local nc, nr = cc + mv[1], rr + mv[2]
                    local nk = nc .. ":" .. nr
                    if not seen[nk] and Free(nc, nr) then
                        seen[nk] = true
                        depth[nk] = d + 1
                        first[nk] = (d == 0) and nc or first[key]
                        cellOf[nk] = { nc, nr }
                        if nc == c1 and nr == r1 then
                            --  格子中心是「地图原点 + 列号」，少了原点这张图会往右跑几十格
                            return d + 1, originX + (first[nk] + 0.5) * CellSize()
                        end
                        queue[#queue + 1] = nk
                    end
                end
            end
        end
        return nil
    end
    local d = math.floor(tonumber(dim) or 0)
    if type(Blocks.WithViewDim) == "function" then
        local ok, steps, nx = MCF_Invoke(Blocks.WithViewDim, d, Walk)
        if ok then return steps, nx end
    end
    return Walk()
end
-- 这一点是不是埋在实心方块里（出手点预检用）
local function SolidAtPoint(x, y)
    if type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function" then return false end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    local col, row = nil, nil
    if type(Grid.Grid.CellFromWorldClamped) == "function" then
        col, row = Grid.Grid.CellFromWorldClamped(x, y)
    elseif type(Grid.Grid.CellFromWorld) == "function" then
        col, row = Grid.Grid.CellFromWorld(x, y)
    end
    if col == nil then return false end
    return Blocks.IsSolid(col, row) == true
end
-- 射箭音效的房主判定：只让 0 号端广播，客机靠事件去重播放
local function ShotSoundHost()
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.IsSyncHost) == "function" then
        local ok, value = MCF_Invoke(Grid.Api.IsSyncHost)
        if ok then return value == true end
    end
    return true
end
-- 骷髅放箭：声音挂在放弦那一帧，token 用实体 id + 帧号去重
local function PlaySkeletonShot(rec, frame)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table"
        or type(Grid.Sound.BroadcastEntity) ~= "function" then return end
    if not ShotSoundHost() then return end
    local token = "skeleton-shot:" .. tostring(rec.id) .. ":" .. tostring(frame)
    Grid.Sound.BroadcastEntity("skeleton", "shoot", rec.x, rec.y, token)
end
-- 骷髅：站定拉弓。太近就后退，够远就停下射箭（箭矢走 ranged 模块）。
-- 目标坐标来自 env.nearest()（共享玩家记录），各端读同一份 → 各端同帧生成同一支箭。
-- ★ 出手点 / 瞄点口径（2026-12-08 用户反馈"箭没有力度、悬在半空、贴到人不掉血"）：
--   旧瞄点是 py + 0.6 格（膝盖），从胸口 1.25 格射出去要一路往下压，
--   到 2~3 格处就已经贴着地面飞 —— 洞里任何一级台阶 / 半格方块都会把箭拦下来，
--   表现就是"箭刚离弦就挂在半空、永远打不到人"。
--   现在瞄胸口 1.0 格（原版骷髅也是瞄躯干），并且出手点埋在方块里时先往上抬，
--   抬不出去就不放这一箭（宁可少射一发，也不生成一支一出生就"插住"的箭）。
function MON.FireArrow(rec, def, c, px, py, frame, unit)
    local dx = px - rec.x
    local dir = (dx >= 0) and 1 or -1
-- 出手点在身前 0.55 格（手 / 弓的位置）：贴着胸口生成会像"从身体里飞出来"
    local x = rec.x + dir * Num(c.muzzleForward, 0.55) * unit
    local up = UpSign()
    --  纵向：up = -1 的地图上「往上」是 y 变小，胸口高度必须乘 up 才是屏幕上方
    local baseY = rec.y + up * Num(c.muzzleUp, 1.25) * unit   -- 出手高度：胸口
    local y = baseY
-- 出手点预检：埋进方块里就先往上抬（一次 0.25 格，最多抬 1 格）；
-- 抬不出去说明整只手都在墙里，这一箭不放，免得生成一支立刻"插住"的箭。
    if SolidAtPoint(x, y) then
        local lifted = false
        for i = 1, 4 do
            local cand = baseY + up * i * 0.25 * unit
            if not SolidAtPoint(x, cand) then
                y = cand
                lifted = true
                break
            end
        end
        if not lifted then return false end
    end
    local targetY = py + up * Num(c.aimUp, 1.0) * unit   -- 瞄玩家胸口（同样按 up 换算）
    local dyUp = (targetY - y) * up   -- 换成「上为正」的竖直差
    local speed = Num(c.arrowSpeed, 22) * unit
    local g = 10 * unit               -- 与 config/ranged.lua 的箭矢重力一致
    local vx, vyUp
    if math.abs(dx) < unit * 0.1 then
        -- 几乎叠在一起：直接往天上射，免得除零炸掉
        vx, vyUp = 0, speed
    else
        local d = math.abs(dx)
-- 低伸弹道解：tanθ = (v² − √(v⁴ − g(g·d² + 2·dy·v²))) / (g·d)
-- 判别式 < 0 = 射程不够，退回 45° 抛射（看得见它在射，只是可能打空）。
        local v2 = speed * speed
        local disc = v2 * v2 - g * (g * d * d + 2 * dyUp * v2)
        local tanA
        if disc < 0 then
            tanA = 1.0
        else
            tanA = (v2 - math.sqrt(disc)) / (g * d)
        end
        local cosA = 1 / math.sqrt(1 + tanA * tanA)
        vx = dir * speed * cosA
        vyUp = speed * tanA * cosA
    end
    local R = (type(MCFModules) == "table") and MCFModules.ranged or nil
    local PJ = (type(R) == "table") and R.Projectile or nil
    if type(PJ) ~= "table" or type(PJ.CreateProjectile) ~= "function" then
        return false    -- ranged 模块没就绪：这一箭就当拉空（不会误伤自己）
    end
    local ok, arrow = MCF_Invoke(PJ.CreateProjectile, "arrow", x, y, vx, up * vyUp,
        -1, 99, frame, "bow", rec.dim)
    if not ok or type(arrow) ~= "table" then return false end
-- ★ mobShot 标记：① 04_collision 看到它就不再撞怪（否则箭刚出生就命中自己）；
--   ② 06_damage 只在房主端结算伤害（owner<0 的箭在旧逻辑里"谁算都行"，
--   多人局会各端各发一次事件 = 一箭扣 N 次血）。
    arrow.mobShot = true
    arrow.damage = Num(c.damage, 3)
    arrow.mobId = rec.id
    arrow.mobDef = tostring(rec.def or "mob")  -- 发射者图鉴 id，死亡播报据此显示骷髅
    arrow.mobBurn = (type(MCFMob) == "table" and type(MCFMob.IsBurning) == "function"
        and MCFMob.IsBurning(rec.id, frame) == true)
    PlaySkeletonShot(rec, frame)
    return true
end
-- 把寻路落点（下一格的格中心）换算成"这一帧能走的落点"。
-- 直接把格中心写进 wantX，物理会把整只怪一次性平移过去 —— 表现就是骷髅瞬移。
-- 这里按 speed（格/秒）限速，并记住这一步的朝向：走到格中心后继续用同一朝向，
-- 下次重算路径（repathFrames）再改向，中间不会来回抖。
function MON.WalkStep(rec, nx, speed, unit, fallback)
    local step = math.max(0, tonumber(speed) or 0) * unit / 25
    if step <= 0 then return nil end
    if type(nx) == "number" then
        local dx = nx - rec.x
        if math.abs(dx) > step * 0.5 then
            rec.pathDir = (dx > 0) and 1 or -1
        end
    end
--  落点就在脚下（正好站在格中心）时沿用上一步朝向；再没有就朝玩家（fallback）
    local d = tonumber(rec.pathDir) or tonumber(fallback) or 0
    if d == 0 then return nil end
    return rec.x + d * step
end
-- 按玩家编号在共享玩家表中查找记录
local function FindPlayerRecord(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    local want = tonumber(pid)
    if want == nil then return nil end
    for k, p in pairs(byId) do
        if type(p) == "table" then
            local id = tonumber(p.id) or tonumber(k)
            if id ~= nil and id == want then return p end
        end
    end
    return nil
end
-- 玩家记录是否在线且存活
local function PlayerRecordAlive(p)
    if type(p) ~= "table" or p.online == false or p.dead == true then return false end
    if type(MCFPlayers) == "table" and type(MCFPlayers.Roster) == "function" then
        local ok, list = MCF_Invoke(MCFPlayers.Roster)
        if ok and type(list) == "table" then
            local myPid = tonumber(p.id) -- 当前校验的玩家编号
            for i = 1, #list do
                local e = list[i]
                if type(e) == "table" and tonumber(e.playerId) == myPid
                    and (e.alive == 0 or e.alive == false) then
                    return false
                end
            end
        end
    end
    return true
end
-- 把附魔表序列化为规范串，用于隐藏背包同词条分堆判等。
local function PackEnchSafe(ench)
    if type(ench) ~= "table" or next(ench) == nil then return "" end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
        local ok, packed = pcall(MCF_ENCH.Pack, ench)
        if ok and type(packed) == "string" then return packed end
    end
    local keys = {}
    for k in pairs(ench) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for i = 1, #keys do
        local k = keys[i]
        parts[#parts + 1] = k .. "=" .. tostring(ench[k])
    end
    return table.concat(parts, ",")
end
-- 浅拷贝附魔表，避免隐藏背包与掉落记录共用同一张表引用。
local function CopyEnchTable(ench)
    if type(ench) ~= "table" or next(ench) == nil then return nil end
    local out = {}
    for k, v in pairs(ench) do out[k] = v end
    return out
end
-- 只读检查物品是否已注册，绝不触发物品模块的自动补登记。
local function ItemAvailable(item)
    if type(item) ~= "string" or item == "" then return false end
    local cfgItems = (type(MCFItems) == "table" and type(MCFItems.Config) == "table")
        and MCFItems.Config.Items or nil
    if type(cfgItems) == "table" and type(cfgItems[item]) == "table" then return true end
    if type(mcf_registry_get) == "function" then
        local ok, ret = pcall(mcf_registry_get, "item", item)
        if ok and type(ret) == "table" and ret.ok == true then return true end
    end
    return false
end
-- 读取物品最大耐久（仅在物品已注册时查询），没有耐久定义返回 0。
local function ItemMaxDur(item)
    if not ItemAvailable(item) then return 0 end
    local cfgItems = (type(MCFItems) == "table" and type(MCFItems.Config) == "table")
        and MCFItems.Config.Items or nil
    local fromCfg = type(cfgItems) == "table" and type(cfgItems[item]) == "table"
        and tonumber(cfgItems[item].durability) or nil
    if fromCfg ~= nil and fromCfg > 0 then return math.floor(fromCfg) end
    if type(mcf_items_max_durability) == "function" then
        local ok, d = pcall(mcf_items_max_durability, item)
        if ok and tonumber(d) ~= nil and tonumber(d) > 0 then return math.floor(tonumber(d)) end
    end
    return 0
end
-- 按 weight 权重从固定顺序数组中抽一项；frac 为 [0,1) 确定性小数。
local function WeightedPick(list, frac)
    if type(list) ~= "table" or #list == 0 then return nil end
    local total = 0
    for i = 1, #list do
        local w = tonumber(list[i] and list[i].weight) or 1
        if w > 0 then total = total + w end
    end
    if total <= 0 then return list[1] end
    local f = math.max(0, math.min(0.999999999, tonumber(frac) or 0))
    local target = f * total
    local acc = 0
    for i = 1, #list do
        local row = list[i]
        local w = tonumber(row and row.weight) or 1
        if w > 0 then
            acc = acc + w
            if target < acc then return row end
        end
    end
    return list[#list]
end
-- 取怪当前手持武器的物品名（用于掉落与隐藏栏装备判断）。
local function WeaponItemFor(rec)
    local key = tostring(rec.def or "") == "monster_zombified_piglin" and "zombified_piglin" or "piglin"
    local c = Cfg(key) or {}
    if key == "zombified_piglin" then return tostring(c.weaponItem or "golden_sword") end
    local holdKind = tostring(rec.holdKind or "sword")
    local w = type(c.weapons) == "table" and c.weapons[holdKind] or nil
    if type(w) == "table" and type(w.item) == "string" and w.item ~= "" then return w.item end
    if holdKind == "spear" then return "golden_spear" end
    if holdKind == "crossbow" then return "crossbow" end
    return "golden_sword"
end
-- 从共享随机池抽取固定次数的整数，按 API 随机池生成可复现数值。
local function PoolInt(lo, hi)
    return RandInt(lo, hi)
end
-- 生成时初始化猪灵 / 僵尸猪灵的手持武器种类、随机耐久与附魔，写入共享 rec。
function MON.InitMobWeapon(key, rec, opts)
    if type(rec) ~= "table" then return end
    if key ~= "piglin" and key ~= "zombified_piglin" then return end
    local c = Cfg(key) or {}
    local rKind = PoolInt(1, 1000000)
    local rDur = PoolInt(1, 1000000)
    local rEnch = PoolInt(1, 1000000)
    local rPick = PoolInt(1, 1000000)
    local rLv = PoolInt(1, 1000000)
    local holdKind = "sword"
    local item = tostring(c.weaponItem or "golden_sword")
    local enchChance, enchPoolKey, durMinPct, durMaxPct = 0, "sword", 0.3, 1.0
    if key == "piglin" then
        local forced = type(opts) == "table" and opts.holdKind or nil
        local wCfg = type(c.weapons) == "table" and c.weapons or nil
        local forcedOk = forced == "sword" or forced == "spear" or forced == "crossbow"
        if forcedOk then
            holdKind = forced
        else
            local order = { "sword", "spear", "crossbow" }
            local wList = {}
            for i = 1, #order do
                local wk = order[i]
                local row = type(wCfg) == "table" and wCfg[wk] or nil
                wList[#wList + 1] = { kind = wk, weight = (type(row) == "table" and tonumber(row.weight)) or 0 }
            end
            local picked = WeightedPick(wList, (rKind - 1) / 1000000)
            holdKind = (type(picked) == "table" and picked.kind) or "sword"
        end
        rec.holdKind = holdKind
        local w = type(wCfg) == "table" and wCfg[holdKind] or nil
        if type(w) == "table" then
            if type(w.item) == "string" and w.item ~= "" then item = w.item end
            enchChance = tonumber(w.enchChance) or 0
            enchPoolKey = tostring(w.enchPool or "sword")
            durMinPct = tonumber(w.durMinPct) or durMinPct
            durMaxPct = tonumber(w.durMaxPct) or durMaxPct
        end
    else
        rec.holdKind = "sword"
        enchChance = tonumber(c.weaponEnchChance) or 0
        enchPoolKey = tostring(c.enchPool or "sword")
        durMinPct = tonumber(c.durMinPct) or durMinPct
        durMaxPct = tonumber(c.durMaxPct) or durMaxPct
    end
    local maxDur = ItemMaxDur(item)
    if maxDur > 0 then
        local fracD = (rDur - 1) / 1000000
        local dur = math.floor(maxDur * (durMinPct + (durMaxPct - durMinPct) * fracD) + 0.5)
        if dur < 1 then dur = 1 end
        if dur > maxDur then dur = maxDur end
        rec.weaponDur = dur
    end
    if enchChance > 0 and rEnch <= math.floor(enchChance * 1000000) then
        local rules = type(MCFMobLootRules) == "table" and MCFMobLootRules or {}
        local pools = type(rules.enchPools) == "table" and rules.enchPools or nil
        local pool = type(pools) == "table" and pools[enchPoolKey] or nil
        local row = WeightedPick(pool, (rPick - 1) / 1000000)
        if type(row) == "table" and type(row.id) == "string" then
            local lvCap = tonumber(rules.weaponEnchMaxLvCap) or 2
            local maxLv = math.max(1, math.floor(tonumber(row.maxLv) or 1))
            if maxLv > lvCap then maxLv = math.max(1, math.floor(lvCap)) end
            local lv = 1 + math.floor(((rLv - 1) / 1000000) * maxLv)
            if lv > maxLv then lv = maxLv end
            rec.weaponEnch = { [row.id] = lv }
        end
    end
end
-- 计算某组（物品+耐久+附魔串）在猪灵隐藏背包里还能容纳多少个。
local function RoomForPicked(list, item, dur, packStr, maxStacks, maxCount)
    local eFound = nil
    for i = 1, #list do
        local e = list[i]
        if type(e) == "table" and e.item == item and e.pack == packStr
            and tonumber(e.dur) == tonumber(dur) then
            eFound = e
            break
        end
    end
    if eFound ~= nil then return math.max(0, maxCount - math.floor(tonumber(eFound.count) or 0)) end
    if #list >= maxStacks then return 0 end
    return maxCount
end
-- 把猪灵认领到的非金锭金物品并入隐藏背包（调用前已按剩余容量认领，必定放得下）。
local function AddPickedItem(list, item, granted, dur, ench, packStr, maxCount)
    for i = 1, #list do
        local e = list[i]
        if type(e) == "table" and e.item == item and e.pack == packStr
            and tonumber(e.dur) == tonumber(dur) then
            e.count = math.min(maxCount, math.floor(tonumber(e.count) or 0) + granted)
            return
        end
    end
    local entry = { item = item, count = math.min(maxCount, granted), dur = dur, ench = CopyEnchTable(ench), pack = packStr }
    list[#list + 1] = entry
end
-- 生成一份易物返还物到地面（带唯一键，全端在同一帧执行并判重）。
local function SpawnBarterItem(rec, item, count, dur, unit)
    local items = (type(MCFItems) == "table") and MCFItems.Spawn or nil
    if type(items) ~= "function" or not ItemAvailable(item) or count <= 0 then return false end
    local seq = math.floor(tonumber(rec.barterSeq) or 0) + 1
    rec.barterSeq = seq
    local dir = (tonumber(rec.facing) == -1) and -1 or 1
    local up = UpSign()
    local x = tonumber(rec.x) + dir * 0.35 * unit
    local y = tonumber(rec.y) + up * 1.2 * unit
    local key = "mbarter:" .. tostring(rec.id) .. ":" .. tostring(seq)
    local vx = dir * 45
    local vy = up * 95
    local dim = MCFMob.DimOf(rec)
    local ok, spawned = MCF_Invoke(items, item, count, x, y, key, vx, vy, 1, 0.85, dim, dur, nil)
    return ok and spawned == true
end
-- 计算本次易物返还的物品与数量（预抽固定 8 个随机池浮点，分支不增减池消耗）。
local function RollBarterReward(cfg)
    local rv = {}
    for i = 1, 8 do
        local v = 0.5
        if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
            local ok, val = pcall(MCFRandPool.Take)
            if ok and type(val) == "number" and val == val then v = val end
        end
        rv[i] = math.max(0, math.min(0.999999999, v))
    end
    local loot = type(cfg.loot) == "table" and cfg.loot or {}
    local cands = {}
    for i = 1, #loot do
        local row = loot[i]
        if type(row) == "table" then
            if row.enchantBook == true then
                cands[#cands + 1] = row
            elseif ItemAvailable(row.item) then
                cands[#cands + 1] = row
            end
        end
    end
    local chosen = WeightedPick(cands, rv[1])
    if type(chosen) ~= "table" then return "string", 1, nil end
    if chosen.enchantBook == true then
        local bRow = WeightedPick(cfg.enchantBooks, rv[2])
        local bid = (type(bRow) == "table" and bRow.id) or "sharpness"
        local maxLv = math.max(1, tonumber(type(bRow) == "table" and bRow.maxLv) or 1)
        local itemId = nil
        if rv[4] < (tonumber(cfg.bookMaxLevelChance) or 0.25) then
            local fullId = "ench_book_" .. tostring(bid)
            if ItemAvailable(fullId) then itemId = fullId end
        end
        if itemId == nil then
            local cap = math.max(1, math.min(maxLv, math.floor(tonumber(cfg.bookLevelCap) or 2)))
            local lv = 1 + math.floor(rv[3] * cap)
            if lv > cap then lv = cap end
            local lvId = "ench_book_" .. tostring(bid) .. "_" .. tostring(lv)
            if ItemAvailable(lvId) then
                itemId = lvId
            else
                local fullId = "ench_book_" .. tostring(bid)
                if ItemAvailable(fullId) then itemId = fullId end
            end
        end
        if itemId == nil or not ItemAvailable(itemId) then itemId = "book" end
        return itemId, 1, nil
    end
    local lo = math.max(1, math.floor(tonumber(chosen.min) or 1))
    local hi = math.max(lo, math.floor(tonumber(chosen.max) or lo))
    local count = lo + math.floor(rv[3] * (hi - lo + 1))
    if count > hi then count = hi end
    if count < lo then count = lo end
    local dur = nil
    if tonumber(chosen.durMinPct) ~= nil then
        local maxDur = ItemMaxDur(chosen.item)
        if maxDur > 0 then
            local loDur = math.max(1, math.floor(maxDur * tonumber(chosen.durMinPct)))
            dur = loDur + math.floor(rv[5] * (maxDur - loDur + 1))
            if dur > maxDur then dur = maxDur end
        end
    end
    return chosen.item, count, dur
end
-- 猪灵地面金物品拾取与金锭以物易物推进（仅在物理帧 Update 中调用，全端确定性执行）。
function MON.StepPiglinBarter(rec, def, env)
    local cfg = type(MCFPiglinBarter) == "table" and MCFPiglinBarter or nil
    if cfg == nil or cfg.enabled ~= true then return end
    if type(data) ~= "table" then return end
    local f = math.floor(tonumber(env and env.frame) or tonumber(data.mcfFrame) or 0)
    local unit = tonumber(env and env.unit) or CellSize()
    local ingotItem = tostring(cfg.goldIngotItem or "gold_ingot")
    local maxIngotBank = math.max(0, math.floor(tonumber(cfg.maxIngotBank) or 8))
    local barterDelay = math.max(1, math.floor(tonumber(cfg.barterDelayFrames) or 150))
    local maxStacks = math.max(1, math.floor(tonumber(cfg.maxPickedStacks) or 8))
    local maxStackCount = math.max(1, math.floor(tonumber(cfg.maxStackCount) or 16))
    -- 1) 易物计时推进：到点消耗 1 个金锭并返还随机物品
    local ingots = math.max(0, math.floor(tonumber(rec.barterIngots) or 0))
    if rec.barterNextFrame ~= nil and f >= tonumber(rec.barterNextFrame) then
        if ingots > 0 then
            local itemId, count, dur = RollBarterReward(cfg)
            SpawnBarterItem(rec, itemId, count, dur, unit)
            ingots = ingots - 1
            rec.barterIngots = ingots
            if ingots > 0 then rec.barterNextFrame = f + barterDelay else rec.barterNextFrame = nil end
        else
            rec.barterIngots = 0
            rec.barterNextFrame = nil
        end
    elseif ingots == 0 and rec.barterNextFrame ~= nil then
        rec.barterNextFrame = nil
    end
    -- 2) 地面金质物品扫描拾取：按固定间隔与序号错相，候选按 id 升序处理保证各端顺序一致
    local interval = math.max(1, math.floor(tonumber(cfg.pickupIntervalFrames) or 5))
    local seqNum = math.floor(tonumber(rec.seq) or 0)
    if (f + seqNum) % interval ~= 0 then return end
    local st = type(data.mcfItems) == "table" and data.mcfItems or nil
    if type(st) ~= "table" or type(st.items) ~= "table" then return end
    local goldSet = type(cfg.goldItems) == "table" and cfg.goldItems or nil
    if type(goldSet) ~= "table" then return end
    local dim = MCFMob.DimOf(rec)
    local rx, ry = tonumber(rec.x), tonumber(rec.y)
    if rx == nil or ry == nil then return end
    local rangeX = math.max(0, tonumber(cfg.pickupRangeCells) or 1.6) * unit
    local rangeY = math.max(0, tonumber(cfg.pickupDyCells) or 1.2) * unit
    local extraDelay = math.max(0, tonumber(cfg.extraDelaySeconds) or 0.5)
    local cands = {}
    for i = 1, #st.items do
        local it = st.items[i]
        if type(it) == "table" and type(it.item) == "string" and goldSet[it.item] == true
            and math.floor(tonumber(it.dim) or 0) == dim then
            local ix, iy = tonumber(it.x), tonumber(it.y)
            local idNum = tonumber(it.id)
            if idNum ~= nil and ix ~= nil and iy ~= nil
                and math.abs(ix - rx) <= rangeX and math.abs(iy - ry) <= rangeY then
                local gate = tonumber(it.pickupDelay) or 0
                if type(mcf_items_pickup_delay) == "function" then
                    local okD, dVal = pcall(mcf_items_pickup_delay, it, nil)
                    if okD and tonumber(dVal) ~= nil and tonumber(dVal) > gate then gate = tonumber(dVal) end
                end
                if gate < extraDelay then gate = extraDelay end
                if (tonumber(it.age) or 0) >= gate then
                    cands[#cands + 1] = it
                end
            end
        end
    end
    table.sort(cands, function(a, b) return (tonumber(a.id) or 0) < (tonumber(b.id) or 0) end)
    if type(mcf_items_claim) ~= "function" then return end
    if type(rec.pickedItems) ~= "table" then rec.pickedItems = {} end
    local list = rec.pickedItems
    for i = 1, #cands do
        local it = cands[i]
        local item = it.item
        local have = math.max(0, math.floor(tonumber(it.count) or 0))
        local want = 0
        if item == ingotItem then
            local curBank = math.max(0, math.floor(tonumber(rec.barterIngots) or 0))
            local roomBank = math.max(0, maxIngotBank - curBank)
            want = math.min(have, roomBank)
        else
            local packStr = PackEnchSafe(it.ench)
            local roomInv = RoomForPicked(list, item, it.dur, packStr, maxStacks, maxStackCount)
            want = math.min(have, roomInv)
        end
        if want > 0 then
            local durSnap, enchSnap = it.dur, it.ench
            local packSnap = PackEnchSafe(enchSnap)
            local okC, res = pcall(mcf_items_claim, tonumber(it.id), want, -1, f, seqNum)
            if okC and type(res) == "table" and res.ok == true then
                local granted = math.max(0, math.floor(tonumber(res.granted) or 0))
                if granted > 0 then
                    if item == ingotItem then
                        rec.barterIngots = math.max(0, math.floor(tonumber(rec.barterIngots) or 0)) + granted
                        if rec.barterNextFrame == nil then rec.barterNextFrame = f + barterDelay end
                    else
                        AddPickedItem(list, item, granted, durSnap, enchSnap, packSnap, maxStackCount)
                    end
                end
            end
        end
    end
end
-- 清空僵尸猪灵的仇恨记录与追击寻路缓存。
local function ClearZPigHate(rec)
    if type(rec) ~= "table" then return end
    rec.hatePid = nil
    rec.hateFrame = nil
    rec.hatePathFrame = nil
    rec.hatePathSteps = nil
    rec.hatePathNextX = nil
    rec.hatePathDir = nil
end
-- 玩家主动攻击僵尸猪灵：记录攻击者，并让仇恨视野内的同维度僵尸猪灵一起进入仇恨。
function MON.OnZombifiedPiglinAttacked(rec, pid, frame)
    if type(rec) ~= "table" or rec.def ~= "monster_zombified_piglin" then return false end
    local attacker = tonumber(pid)
    if attacker == nil or attacker ~= math.floor(attacker) or attacker < 1 then return false end
    local p = FindPlayerRecord(attacker)
    if not PlayerRecordAlive(p) then return false end
    local dim = MCFMob.DimOf(rec)
    if math.floor(tonumber(p.worldIndex) or 0) ~= dim then return false end
    local c = Cfg("zombified_piglin") or {}
    local unit = CellSize()
    local range = Num(c.hateSightCells, 16) * unit
    local dyLim = Num(c.hateSightDyCells, 8) * unit
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return false end
    local f = tonumber(frame) or Num(data and data.mcfFrame, 0)
    local rx, ry = tonumber(rec.x), tonumber(rec.y)
    if rx == nil or ry == nil then return false end
    local n = 0
    for _, m in pairs(list) do
        if type(m) == "table" and m.alive == true and m.def == "monster_zombified_piglin"
            and MCFMob.DimOf(m) == dim then
            local mx, my = tonumber(m.x), tonumber(m.y)
            if mx ~= nil and my ~= nil
                and math.abs(mx - rx) <= range and math.abs(my - ry) <= dyLim then
                m.hatePid = attacker
                m.hateFrame = f
                m.hatePathFrame = nil
                m.hatePathSteps = nil
                m.hatePathNextX = nil
                m.hatePathDir = nil
                n = n + 1
            end
        end
    end
    if n > 0 then
        LogLine("zombified piglin hate pid=" .. tostring(attacker) .. " count=" .. tostring(n)
            .. " frame=" .. tostring(f))
    end
    return n > 0
end
-- 僵尸猪灵：未仇恨时被动待机；被打后沿路径追击仇恨玩家并挥金剑，玩家离开维度即丢失仇恨。
function MON.ZombifiedPiglinBehavior(rec, def, env)
    if rec.alive ~= true then return end
    local unit = tonumber(env.unit) or CellSize()
    local f = tonumber(env.frame) or 0
    local c = Cfg("zombified_piglin") or {}
    rec.swingAnim = "zombified_swing"
    local pid = tonumber(rec.hatePid)
    local px, py = nil, nil
    if pid ~= nil then
        local p = FindPlayerRecord(pid)
        if PlayerRecordAlive(p) then
            local tx, ty = tonumber(p.x), tonumber(p.y)
            local wIdx = math.floor(tonumber(p.worldIndex) or 0)
            if tx ~= nil and ty ~= nil and wIdx == MCFMob.DimOf(rec) then
                px, py = tx, ty
            end
        end
    end
    if px == nil then
        if rec.hatePid ~= nil then ClearZPigHate(rec) end
        rec.target = nil
        rec.targetMob = nil
        rec.climbWanted = nil
        rec.anim = def.anims.idle
        local find = env.nearestAny or env.nearest
        local _, nx = find()
        local lookRange = Num(c.idleLookRange, 16) * unit
        if nx ~= nil and math.abs(nx - rec.x) <= lookRange
            and math.abs(nx - rec.x) > unit * 0.05 then
            rec.facing = (nx > rec.x) and 1 or -1
        end
        return
    end
    rec.target = pid
    rec.targetMob = nil
    rec.climbWanted = nil
    local dx = px - rec.x
    local dist = math.abs(dx)
    local dy = math.abs(py - rec.y)
    if dist > unit * 0.05 then rec.facing = (dx > 0) and 1 or -1 end
    local attackPx = def.attackRange * unit
    local reachEps = unit * 0.001
    local inBand = dy <= unit * 1.6
    if inBand and dist <= attackPx + reachEps and MCFMob.HasSight(rec, px, py, unit) then
        rec.hatePathFrame = nil
        rec.hatePathSteps = nil
        rec.hatePathNextX = nil
        if (tonumber(rec.cd) or 0) <= 0 then
            rec.cd = math.max(1, math.floor(tonumber(def.attackCooldown) or 32))
            rec.attackFrame = f
            rec.strikeDamage = math.max(1, math.floor(Num(c.damage, def.attackDamage)))
        end
        rec.anim = "zombified_ready"
        return
    end
    local speed = Num(c.hateSpeed, 0.95)
    local repath = math.max(1, math.floor(Num(c.hateRepathFrames, 8)))
    if rec.hatePathFrame == nil or f - rec.hatePathFrame >= repath or rec.hatePathFrame > f then
        rec.hatePathFrame = f
        local maxSteps = math.max(1, math.floor(Num(c.hatePathMax, 24)))
        local steps, nx = MON.PathSteps(rec.x, rec.y, px, py, MCFMob.DimOf(rec), maxSteps)
        rec.hatePathSteps = steps
        rec.hatePathNextX = nx
        if type(nx) ~= "number" then rec.hatePathDir = nil end
    end
    local step = speed * unit / 25
    local dirToPlayer = (dx >= 0) and 1 or -1
    local nx = rec.hatePathNextX
    local moveDir = dirToPlayer
    if type(nx) == "number" then
        local ndx = nx - rec.x
        if math.abs(ndx) > step * 0.5 then
            rec.hatePathDir = (ndx > 0) and 1 or -1
        end
        if rec.hatePathDir ~= nil then moveDir = rec.hatePathDir end
    end
    if moveDir == dirToPlayer and dist > attackPx then
        local remain = dist - attackPx
        if step > remain then step = remain end
    end
    if step > 0 then
        rec.wantX = rec.x + moveDir * step
        rec.anim = def.anims.walk
    else
        rec.anim = "zombified_ready"
    end
end
-- 计算弩端平瞄准时相对手臂的局部角度（与 PlaceAttachments 的弓对齐公式对应）。
local function CrossbowAimAngle(rec, tx, ty, unit, w)
    local dir = (tonumber(rec.facing) == -1) and -1 or 1
    local up = UpSign()
    local bx = rec.x + dir * Num(w.muzzleForward, 0.6) * unit
    local by = rec.y + up * Num(w.muzzleUp, 1.25) * unit
    local fwdLocal = (tonumber(tx) - bx) * dir
    local upLocal = (tonumber(ty) - by) * up
    if math.abs(fwdLocal) < 1e-6 and math.abs(upLocal) < 1e-6 then fwdLocal = 1 end
    local elev = math.deg(math.atan2(upLocal, fwdLocal))
    local angle = 100 - elev
    if angle < -60 then angle = -60 elseif angle > 220 then angle = 220 end
    return angle
end
-- 近战型猪灵（金剑 / 金矛）的主动追击与出手。
local function PiglinMeleeCombat(rec, def, env, c, holdKind, px, py, visibleNow)
    local unit = env.unit
    local f = env.frame
    local w = type(c.weapons) == "table" and c.weapons[holdKind] or nil
    local attackRange = Num(w and w.attackRange, def.attackRange)
    local cooldown = math.max(1, math.floor(Num(w and w.attackCooldown, def.attackCooldown)))
    local speed = Num(w and w.speed, def.speed)
    local damage = math.max(1, math.floor(Num(w and w.damage, c.damage)))
    local dx = px - rec.x
    local dist = math.abs(dx)
    local dy = math.abs(py - rec.y)
    if dist > unit * 0.06 then rec.facing = (dx > 0) and 1 or -1 end
    local attackPx = attackRange * unit
    local reachEps = unit * 0.002
    if visibleNow and dy <= unit * 1.6 and dist <= attackPx + reachEps and MCFMob.HasSight(rec, px, py, unit) then
        rec.pathFrame, rec.pathNextX, rec.pathDir = nil, nil, nil
        if (tonumber(rec.cd) or 0) <= 0 then
            rec.cd = cooldown
            rec.attackFrame = f
            rec.strikeDamage = damage
            rec.swingAnim = (holdKind == "spear") and "piglin_thrust_spear" or "piglin_swing_sword"
        end
        rec.anim = (holdKind == "spear") and "piglin_ready_spear" or "piglin_ready_sword"
        return
    end
    local stopDist = attackPx * 0.88
    local repath = math.max(1, math.floor(Num(c.repathFrames, 8)))
    if rec.pathFrame == nil or f - rec.pathFrame >= repath or rec.pathFrame > f then
        rec.pathFrame = f
        local maxSteps = math.max(1, math.floor(Num(c.chasePathMax, 24)))
        local steps, nx = MON.PathSteps(rec.x, rec.y, px, py, MCFMob.DimOf(rec), maxSteps)
        rec.pathSteps = steps
        rec.pathNextX = nx
        if type(nx) ~= "number" then rec.pathDir = nil end
    end
    local dirToTarget = (dx >= 0) and 1 or -1
    local moveDir = dirToTarget
    local nx = rec.pathNextX
    local step = speed * unit / 25
    if type(nx) == "number" then
        local ndx = nx - rec.x
        if math.abs(ndx) > step * 0.5 then rec.pathDir = (ndx > 0) and 1 or -1 end
        if rec.pathDir ~= nil then moveDir = rec.pathDir end
    end
    if moveDir == dirToTarget and dist > stopDist then
        local remain = dist - stopDist
        if step > remain then step = remain end
    elseif dy <= unit * 1.6 and dist <= stopDist then
        step = 0
    end
    if step < 0 then step = 0 end
    local walkAnim = (holdKind == "spear") and "piglin_walk_spear" or "piglin_walk_sword"
    local readyAnim = (holdKind == "spear") and "piglin_ready_spear" or "piglin_ready_sword"
    if step > 0.5 and speed > 0 then
        rec.wantX = rec.x + moveDir * step
        rec.anim = walkAnim
    else
        rec.anim = readyAnim
    end
end
-- 弩型猪灵的视线内端弩、装填、上膛保持与发射状态机。
local function PiglinCrossbowCombat(rec, def, env, c, w, px, py, visibleNow)
    local unit = env.unit
    local f = env.frame
    local dir = (px >= rec.x) and 1 or -1
    local dx = px - rec.x
    local dist = math.abs(dx)
    local sightRange = Num(w.sightRange, 14) * unit
    local engage = visibleNow and dist <= sightRange
    local loadFrames = math.max(1, math.floor(Num(w.loadFrames, 30)))
    local loadedHold = math.max(1, math.floor(Num(w.loadedHoldFrames, 12)))
    local cooldown = math.max(1, math.floor(Num(w.attackCooldown, 50)))
    if engage and dist > unit * 0.06 then rec.facing = (dx > 0) and 1 or -1 end
    if not engage then
        rec.aiming = false
        rec.drawStart = nil
        if rec.bowPhase == "load" then rec.bowPhase = nil end
        rec.holdStage = (rec.bowPhase == "loaded") and 4 or 0
        if px ~= nil and dist <= Num(c.aggroRange, 16) * unit then
            local step = Num(w.speed, 0.7) * unit / 25
            rec.wantX = rec.x + dir * step
            rec.anim = "monster_walk"
        else
            rec.anim = "piglin_idle_xbow"
        end
        return
    end
    rec.aiming = true
    rec.bowAimLocalDeg = CrossbowAimAngle(rec, px, py, unit, w)
    if rec.bowPhase == nil then
        if (tonumber(rec.cd) or 0) > 0 then
            rec.bowPhase = "cooldown"
        else
            rec.bowPhase = "load"
            rec.phaseStart = f
        end
    end
    if rec.bowPhase == "load" then
        local startF = tonumber(rec.phaseStart) or f
        local n = math.max(0, f - startF)
        local prog = n / loadFrames
        rec.holdStage = (prog < 0.34) and 1 or ((prog < 0.67) and 2 or 3)
        rec.anim = "piglin_aim_xbow"
        if n >= loadFrames then
            rec.bowPhase = "loaded"
            rec.phaseStart = f
            rec.holdStage = 4
        end
    elseif rec.bowPhase == "loaded" then
        rec.holdStage = 4
        rec.anim = "piglin_aim_xbow"
        if f - (tonumber(rec.phaseStart) or f) >= loadedHold then
            MON.FireArrow(rec, def, w, px, py, f, unit)
            rec.bowPhase = "cooldown"
            rec.phaseStart = f
            rec.cd = cooldown
            rec.arrowFrame = f
            rec.holdStage = 0
        end
    else
        rec.holdStage = 0
        rec.anim = "piglin_aim_xbow"
        if (tonumber(rec.cd) or 0) <= 0 then
            rec.bowPhase = "load"
            rec.phaseStart = f
            rec.holdStage = 1
        end
    end
    -- 目标贴得过近时边退边装填（保持端弩姿态，不打断当前上膛流程）
    local keepPx = Num(w.keepDist, 3.5) * unit
    if rec.bowPhase == "load" and dist < keepPx then
        local step = Num(w.speed, 0.7) * unit / 25
        rec.wantX = rec.x - dir * step
        rec.anim = "piglin_walk_xbow"
    end
end
-- 猪灵：主动索敌按手持武器作战（金剑近战 / 金矛突刺 / 弩远程），待机保持默认手持；空闲时进行拾取与易物。
function MON.PiglinBehavior(rec, def, env)
    if rec.alive ~= true then return end
    MON.StepPiglinBarter(rec, def, env)
    -- 交易状态：有待易物金锭且开启易物暂停攻击时，原地停手查看金锭；易完最后一锭即恢复
    local barterCfg = (type(MCFPiglinBarter) == "table") and MCFPiglinBarter or nil
    local ingotsNow = math.max(0, math.floor(tonumber(rec.barterIngots) or 0))
    local trading = (barterCfg ~= nil and barterCfg.enabled == true
        and barterCfg.pauseAttackWhileTrading ~= false and ingotsNow > 0)
    if trading then
        rec.trading = true
        rec.target = nil
        rec.targetMob = nil
        rec.climbWanted = nil
        rec.aiming = false
        rec.attackFrame = nil
        rec.holdStage = 0
        rec.drawStart = nil
        rec.bowPhase = nil
        rec.pathFrame, rec.pathNextX, rec.pathDir = nil, nil, nil
        rec.hatePathFrame, rec.hatePathNextX, rec.hatePathDir = nil, nil, nil
        rec.wantX = nil
        rec.anim = "piglin_barter_inspect"
        return
    end
    if rec.trading == true then rec.trading = nil end
    local unit = tonumber(env.unit) or CellSize()
    local c = Cfg("piglin") or {}
    local f = tonumber(env.frame) or 0
    rec.swingAnim = rec.swingAnim or "piglin_swing_sword"
    local holdKind = tostring(rec.holdKind or "sword")
    local idleAnim = (holdKind == "spear") and "piglin_idle_spear"
        or (holdKind == "crossbow" and "piglin_idle_xbow" or "piglin_idle_sword")
    local find = env.nearest or env.nearestHostile
    local pid, tx, ty = find()
    local aggroPx = Num(c.aggroRange, 16) * unit
    if type(MCFMob) == "table" and type(MCFMob.IsInfiniteAggro) == "function" and MCFMob.IsInfiniteAggro() then
        aggroPx = math.huge
    end
    local px, py = nil, nil
    local visibleNow = false
    if pid ~= nil and tonumber(tx) ~= nil and tonumber(ty) ~= nil then
        local dxT, dyT = tx - rec.x, ty - rec.y
        if math.abs(dxT) <= aggroPx and math.abs(dyT) <= aggroPx * 0.75
            and MCFMob.HasSight(rec, tx, ty, unit) then
            px, py = tx, ty
            visibleNow = true
            rec.lastSeenFrame = f
            rec.lastSeenX, rec.lastSeenY = tx, ty
            rec.target = tonumber(pid) or pid
        end
    end
    if px == nil and rec.target ~= nil and rec.lastSeenFrame ~= nil
        and (f - rec.lastSeenFrame) <= Num(c.loseSightFrames, 100) and (f - rec.lastSeenFrame) >= 0 then
        local memP = FindPlayerRecord(tonumber(rec.target))
        if PlayerRecordAlive(memP) and math.floor(tonumber(memP.worldIndex) or 0) == MCFMob.DimOf(rec) then
            px, py = tonumber(rec.lastSeenX), tonumber(rec.lastSeenY)
        end
    end
    if px == nil or rec.target == nil then
        rec.target = nil
        rec.targetMob = nil
        rec.climbWanted = nil
        rec.aiming = false
        rec.holdStage = 0
        rec.drawStart = nil
        rec.pathFrame, rec.pathNextX, rec.pathDir = nil, nil, nil
        rec.anim = idleAnim
        local lookFn = env.nearestAny or env.nearest
        local _, nx = lookFn()
        local lookRange = Num(c.idleLookRange, 16) * unit
        if nx ~= nil and math.abs(nx - rec.x) <= lookRange and math.abs(nx - rec.x) > unit * 0.05 then
            rec.facing = (nx > rec.x) and 1 or -1
        end
        return
    end
    rec.targetMob = nil
    rec.climbWanted = nil
    if holdKind == "spear" then
        rec.aiming = false
        rec.holdStage = 0
    elseif holdKind == "crossbow" then
        local w = type(c.weapons) == "table" and c.weapons.crossbow or {}
        PiglinCrossbowCombat(rec, def, env, c, w, px, py, visibleNow)
        return
    else
        rec.aiming = false
        rec.holdStage = 0
        holdKind = "sword"
    end
    PiglinMeleeCombat(rec, def, env, c, holdKind, px, py, visibleNow)
end
function MON.ArcherBehavior(rec, def, env)
    if rec.alive ~= true then return end
    local c = Cfg("skeleton") or {}
    local unit = tonumber(env.unit) or CellSize()
    local f = tonumber(env.frame) or 0
    local find = env.nearestHostile or env.nearest
    local pid, px, py = find()
    rec.targetMob = (type(pid) == "string") and pid or nil
    rec.target = (type(pid) == "number") and pid or nil
    if px == nil then
        rec.drawStart, rec.drawProgress = nil, 0
        rec.anim = def.anims.idle
        return
    end
    local dx = px - rec.x
    local dist = math.abs(dx)
    if dist > unit * 0.05 then rec.facing = (dx > 0) and 1 or -1 end
    local aggro = math.huge
    if not (type(MCFMob) == "table" and type(MCFMob.IsInfiniteAggro) == "function" and MCFMob.IsInfiniteAggro()) then
        aggro = Num(c.aggroRange, 20) * unit
    end
    if dist > aggro then
        rec.drawStart, rec.drawProgress = nil, 0
        rec.pathSteps, rec.pathNextX, rec.pathFrame = nil, nil, nil
        rec.anim = def.anims.idle
        return
    end
-- ★ 寻路（2026-12-08 用户需求）：每 repathFrames 帧（默认 10）重算一次
--   "从脚下走到玩家脚下最少几格"（MON.PathSteps 的 BFS）。
--     ≤ sightPath（9 格）      → 视野内：停止移动、拉弓射箭
--     ≤ chasePath（13 格）     → 看得见但太远：沿最短路径那一步靠近
--     走不通 / 超过 13 格      → 待机（不再隔着山体空射）
    local repath = math.max(1, math.floor(Num(c.repathFrames, 10)))
    if rec.pathFrame == nil or f - rec.pathFrame >= repath or rec.pathFrame > f then
        rec.pathFrame = f
        local steps, nx = MON.PathSteps(rec.x, rec.y, px, py, rec.dim,
            math.floor(Num(c.chasePath, 13)))
        rec.pathSteps, rec.pathNextX = steps, nx
    end
    local steps = rec.pathSteps
    local inSight = (steps ~= nil and steps <= math.floor(Num(c.sightPath, 9)))
-- 直线遮挡检测（每 3 帧一次）：路径可达但中间隔着墙时箭会插在墙上，
-- 所以"看得见"还要再叠一条直线通不通；不通就沿路径走过去找射界。
    local dir = (dx >= 0) and 1 or -1
    local up = UpSign()
    local mux = rec.x + dir * Num(c.muzzleForward, 0.55) * unit
    local muy = rec.y + up * Num(c.muzzleUp, 1.25) * unit
    if rec.losFrame == nil or f - rec.losFrame >= 3 or rec.losFrame > f then
        rec.losFrame = f
        rec.los = MON.HasLineOfSight(mux, muy, px,
            py + up * Num(c.aimUp, 1.0) * unit, rec.dim) == true
    end
    local los = rec.los == true
-- 正在拉弓：拉到 drawFrames 帧才放箭。进度写进 rec.drawProgress，
-- 表现层按它把弓换成 pulling_0/1/2 三张分级贴图（config 的 holdStages）。
-- ★ 拉弓期间动作固定用 bowdraw（抬手到满弓并保持），不能用 monster_shoot ——
--   后者 12 帧到顶、18 帧就往下放，看起来就是"抬起来又放下、箭还没出去"。
    if rec.drawStart ~= nil then
        local n = f - rec.drawStart
        if n < 0 then n = 0 end
        local drawFrames = math.max(1, math.floor(Num(c.drawFrames, 12)))
        rec.drawProgress = math.min(1, n / drawFrames)
        rec.anim = def.anims.bowdraw or def.anims.attack
        if n >= drawFrames then
            rec.drawStart, rec.drawProgress = nil, 0
            rec.arrowFrame = f
            rec.cd = math.max(1, math.floor(Num(c.attackCooldown, 48)))
            MON.FireArrow(rec, def, c, px, py, f, unit)
        end
        return
    end
    -- 放箭后 12 帧保持松弦动作（bowrelease 从满弓位收回，不会瞬间弹回）
    if rec.arrowFrame ~= nil and (f - rec.arrowFrame) < 12 then
        rec.anim = def.anims.bowrelease or def.anims.attack
        return
    end
    -- 不在视野 / 视线被挡：收弓，沿最短路径走一步（走不通就朝玩家平推，最后再待机）
    if not inSight or not los then
        rec.drawStart, rec.drawProgress = nil, 0
        local speed = tonumber(def.speed) or 0.42
        local nx = rec.pathNextX
        if type(nx) ~= "number" then
-- 没有可行路径（墙把整列封死 / 网格不可用）：追击半径内退化成朝玩家平推，
-- 走到有射界的位置自然会重新算路（不至于站在洞里发呆）。
            if dist > math.floor(Num(c.chasePath, 13)) * unit then
                rec.pathDir = nil
                rec.anim = def.anims.idle
                return
            end
            nx = rec.x + dir * unit
        end
        local wx = MON.WalkStep(rec, nx, speed, unit, dir)
        if wx ~= nil then
            rec.wantX = wx
            rec.anim = def.anims.walk
        else
            rec.anim = def.anims.idle
        end
        return
    end
    -- 视野内且有射界：站定。贴太近先退开（但不打断射击），然后拉弓。
    local keep = Num(c.keepDist, 3.6) * unit
    if dist < keep then
        local step = (tonumber(def.speed) or 0.4) * unit / 25
        rec.wantX = rec.x - dir * step
        rec.anim = def.anims.walk
    else
        rec.anim = def.anims.idle
    end
    if rec.cd <= 0 then
        rec.drawStart = f
        rec.drawProgress = 0
        rec.anim = def.anims.bowdraw or def.anims.attack
    end
end
-- 苦力怕自爆：爆心抬到身体中段，然后立刻判死（不掉落）。
-- E.Explode 各端都会调：表现（特效 / 音效）各端本地播，
-- 破坏方块与玩家伤害只在房主端结算（IsAuthorityFor(nil) = 客户端 0）。
function MON.Detonate(rec, def, c, unit)
    local lift = Num(c.centerLift, 0.5)
    local x, y = rec.x, rec.y + lift * unit
    local E = (type(Grid) == "table") and Grid.Explosion or nil
    if type(E) == "table" and type(E.Explode) == "function" then
        -- srcMob：爆心就是它自己，爆炸结算要把它排除掉（别让它被自己炸一次）
        MCF_Invoke(E.Explode, { x = x, y = y, kind = "creeper", dim = rec.dim, srcMob = rec.id })
    end
    rec.hp = 0
    rec.alive = false
    rec.poof = true        -- 表现层：直接消失，不播倒地
    rec.lootDone = true    -- 自爆不掉落（原版口径）
    rec.fuseStart = nil
    rec.fuseAt = nil
    LogLine("creeper detonated id=" .. tostring(rec.id)
        .. " x=" .. string.format("%.0f", x) .. " y=" .. string.format("%.0f", y))
end
--  苦力怕：贴到玩家身边点火，站住闪白，引信走完自爆。
--  ★ 距离只用「水平差」判：这是 2D 侧视图，竖直差只代表台阶高低。
--    旧写法用 sqrt(dx²+dy²)，玩家站在两格高的墙/台上就被算成"很远"——
--    表现正是"苦力怕不追、也不炸"，只在平地上才偶尔炸一次。
--    竖直方向改用单独的高度带（fuseReachUp）：同一层就点火；玩家在高处够不着时，
--    先走到正下方，被墙卡住 CREEPER_BLOCK_FRAMES 帧就连墙一起炸。
local CREEPER_BLOCK_FRAMES = 30   -- 贴住墙还够不着玩家时，多久放弃等待直接点火（物理帧）
--  引爆中途熄灭引信（用户需求"距离玩家过远就终止引爆"）：
--  玩家跑了（超出索敌 / 死亡 / 换维度，env.nearest() 给空）或水平距离 > defuseRange 就取消。
--  ★ 只在 fuseStart 还在时调用一次，取消后回到普通追击，玩家再贴上来会重新点火。
local function CreeperDefuse(rec, f, reason)
    rec.fuseStart = nil
    rec.fuseAt = nil
    rec.defusedFrame = f
    LogLine("creeper defuse id=" .. tostring(rec.id) .. " reason=" .. tostring(reason))
end
function MON.CreeperBehavior(rec, def, env)
    --  已经炸掉的（alive=false）不再点火：正常路径由 UpdateOne 的存活过滤挡住，
    --  这里再兜一层，免得任何越界调用把引信重新点着
    if rec.alive ~= true then return end
    local c = Cfg("creeper") or {}
    local unit = tonumber(env.unit) or CellSize()
    local f = tonumber(env.frame) or 0
    -- 引信已点：站住、膨胀、到点就炸。
    -- ★ 玩家跑远 / 死了 / 换维度就熄灭引信（用户需求）：原版同样会在玩家逃开时取消。
    --   判"远"用水平差，竖直差在这里只代表台阶高低，不参与（同点火口径）。
    if rec.fuseStart ~= nil then
        local find2 = env.nearestHostile or env.nearest
        local pid2, px2 = find2()
        local defuse = Num(c.defuseRange, 6) * unit
        if pid2 == nil or px2 == nil then
            CreeperDefuse(rec, f, "no target")
            rec.anim = def.anims.idle
            return
        end
        if math.abs(px2 - rec.x) > defuse then
            CreeperDefuse(rec, f, string.format("too far %.1f", math.abs(px2 - rec.x) / unit))
            rec.anim = def.anims.idle
            return
        end
        rec.wantX = rec.x
        rec.anim = def.anims.attack
        if rec.fuseAt ~= nil and f >= rec.fuseAt then
            MON.Detonate(rec, def, c, unit)
        end
        return
    end
    local find = env.nearestHostile or env.nearest
    local pid, px, py = find()
    rec.targetMob = (type(pid) == "string") and pid or nil
    rec.target = (type(pid) == "number") and pid or nil
    if px == nil then
        rec.anim = def.anims.idle
        return
    end
    local dx = px - rec.x
    --  竖直差换成格数：只看"隔了几格高"，不参与水平距离
    local dyCells = math.abs((py - rec.y) / unit)
    local dist = math.abs(dx)
    if dist > unit * 0.05 then rec.facing = (dx > 0) and 1 or -1 end
    local trigger = Num(c.fuseRange, 2.2) * unit
    local reachUp = Num(c.fuseReachUp, 2.2)      -- 高度带（格）：同一层就点火
    if dist <= trigger and dyCells <= reachUp then
        -- 点火：记下共同帧（各端同一帧点火、同一帧爆）
        rec.fuseStart = f
        rec.fuseAt = f + math.max(1, math.floor(Num(c.fuseFrames, 30)))
        rec.wantX = rec.x
        rec.anim = def.anims.attack
        LogLine("creeper fuse id=" .. tostring(rec.id) .. " at=" .. tostring(rec.fuseAt)
            .. " dy=" .. string.format("%.1f", dyCells))
        return
    end
    -- 没进引信距离就追
    local aggro = math.huge
    if not (type(MCFMob) == "table" and type(MCFMob.IsInfiniteAggro) == "function" and MCFMob.IsInfiniteAggro()) then
        aggro = Num(c.aggroRange, 6) * unit
    end
    if dist > aggro then
        rec.anim = def.anims.idle
        return
    end
    local step = (tonumber(def.speed) or 0.6) * unit / 25
    --  已经贴到水平距离以内、只是高度够不着（玩家在墙上）：继续挤过去，
    --  挤满 CREEPER_BLOCK_FRAMES 帧还上不去就直接点火 —— 否则它会永远站在墙根干等，
    --  表现就是"苦力怕追过来了但永远不炸"。
    if dist <= trigger then
        if (tonumber(rec.stuck) or 0) >= CREEPER_BLOCK_FRAMES then
            rec.fuseStart = f
            rec.fuseAt = f + math.max(1, math.floor(Num(c.fuseFrames, 30)))
            rec.wantX = rec.x
            rec.anim = def.anims.attack
            LogLine("creeper fuse (blocked) id=" .. tostring(rec.id)
                .. " dy=" .. string.format("%.1f", dyCells))
            return
        end
        rec.wantX = rec.x + ((dx >= 0) and 1 or -1) * math.max(0.5, step)
        rec.anim = def.anims.walk
        return
    end
    if step > dist - trigger then step = math.max(0, dist - trigger) end
    if step > 0 then
        rec.wantX = rec.x + ((dx > 0) and step or -step)
        rec.anim = def.anims.walk
    else
        rec.anim = def.anims.idle
    end
end
-- = 自然生成 =================================================================
function RandInt(lo, hi)
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        local ok, got = pcall(MCFRandPool.TakeInt, lo, hi)
        if ok and tonumber(got) ~= nil then return math.floor(tonumber(got)) end
    end
    return math.floor((lo + hi) * 0.5)
end
-- 房主独占的自然生成选点：绝不能碰 MCFRandPool。
-- 共享池游标在 data 里、要求所有端抽取次数一致；自然生成只有房主跑，
-- 用 RandInt 会让房主多走游标、客户端停在原位，后面所有共享随机全部错位。
-- 这里只用"共同帧 + 本地递增计数"做一个确定性的轮转，不产生共享随机流。
local function HostPick(box, lo, hi, salt)
    lo = math.floor(tonumber(lo) or 0)
    hi = math.floor(tonumber(hi) or lo)
    if hi <= lo then return lo end
    local n = math.floor(tonumber(box and box.pick) or 0) + 1
    if type(box) == "table" then box.pick = n end
    local f = math.floor(tonumber(data and data.mcfFrame) or 0)
    local seed = (f * 37 + n * 17 + (salt or 0) * 7) % 104729
    return lo + (seed % (hi - lo + 1))
end
-- 地形探针按目标维度跑：客户端可能正看着别的维度，房主扫下界时也不能被本地视角影响
local function WithDim(dim, fn)
    if type(Blocks) ~= "table" or type(Blocks.SetViewDim) ~= "function" then return fn() end
    local want = math.floor(tonumber(dim) or 0)
    if math.floor(tonumber(Blocks.viewDim) or 0) == want then return fn() end
    if type(Blocks.WithViewDim) ~= "function" then return nil end
    local ok, out = pcall(Blocks.WithViewDim, want, fn)
    if not ok then return nil end
    return out
end
-- 主世界探针的旧入口（保持既有调用口径）
local function WithDim0(fn)
    return WithDim(0, fn)
end
-- 落点表：白天只认岩石 / 矿物面，夜晚（anywhere）认任意实心方块顶面；
-- 缓存按「维度 + 昼夜 / 任意」分开，主世界和下界的落点互不覆盖。
local pointCaches = {}
local function PointCache(dim, anywhere)
    local key = tostring(math.floor(tonumber(dim) or 0)) .. ":"
        .. (anywhere and "night" or "day")
    local c = pointCaches[key]
    if c == nil then
        c = { frame = -1e12, list = {}, warned = false, sawSolid = false }
        pointCaches[key] = c
    end
    return c
end
--  允许刷怪的地面方块名（config/monsters.lua 的 MCFMonsterGroundBlocks）。
--  按"名字"匹配而不是按材质：材质 stone 连基岩、圆石都算进来了，
--  按名字才能精确到"石头 / 深板岩"这三种（深板岩有两张：整块与顶面）。
local function GroundWanted()
--  ★ 不要用 rawget(_G, ...)：引擎的 Lua 沙箱里没有 rawget，
--    实测报 "attempt to call global 'rawget' (a nil value)"，
--    这一行曾经让整个 ScanPoints 抛错、被 pcall 吞成空表 ——
--    于是"岩石面"永远是空的，旧版才一路退到"任意地表"（刷到树冠 / 木桥上）。
--    直接按全局名取，每次调用都重新取一次（装载顺序不确定）。
    local want = MCFMonsterGroundBlocks
    if type(want) ~= "table" then
        return { stone = true, deepslate = true, deepslate_top = true }
    end
    return want
end
--  这一格方块的字符串名（"stone" / "deepslate" …）；空格子返回 nil
local function BlockNameAt(col, row)
    if type(Blocks) ~= "table" or type(Blocks.At) ~= "function" then return nil end
    if type(Blocks.NameAt) == "function" then
        local ok, name = pcall(Blocks.NameAt, col, row)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    local id = Blocks.At(col, row)
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    return (type(def) == "table") and def.name or nil
end
--  这一格是不是液体（水 / 岩浆）：液体上不刷，站上去会直接沉底
local function IsLiquidCell(col, row)
    local id = Blocks.At(col, row)
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    --  只认 liquid == true：很多方块带 liquid = false 字段，
    --  写成 ~= nil 会把它们全判成液体，水面上反而刷满怪
    return type(def) == "table" and def.liquid == true
end
--  站立净空：人形 1.9 格高，上方两格都必须没有碰撞体、也不能是液体，
--  否则怪会刷在一格高的夹缝里，卡住后原地抽动。
local MONSTER_HEADROOM = 2
local function HasHeadroom(col, row)
    for k = 1, MONSTER_HEADROOM do
        local r = row - k            --  行号从顶部往下数：上面一格 = row - 1
        --  r < 0 = 出了地图顶端，那里是天空，算净空
        if r >= 0 then
            if Blocks.IsSolid(col, r) then return false end
            if IsLiquidCell(col, r) then return false end
        end
    end
    return true
end
--  允许刷怪的地面（用户口径 2026-12-09）：
--  ① 岩石 / 矿物 —— 按 registry 的 category 判（rock / metal / ore），
--     所以"石头 / 深板岩 / deepslate_top / 各种 _ore 矿"全都算，不用再把名字一个个列白名单
--     （以前只列了 stone/deepslate/deepslate_top，挖到矿脉、深板岩顶面那一格就整列都不刷）；
--  ② 配置 MCFMonsterGroundBlocks 里额外点名的名字（给别的模组的自定义岩石留口子）。
--  树叶 / 原木 / 木板 / 草 / 泥土 / 圆石墙 一律不算：用户反馈"反而刷在树上和木板上了"。
local function MineralSurface(id, name)
    local def = nil
    if type(Blocks) == "table" and type(Blocks.byId) == "table" then def = Blocks.byId[id] end
    local cat = (type(def) == "table") and def.category or nil
    if cat == "ore" or cat == "rock" or cat == "metal" then
        return true, "category:" .. tostring(cat)
    end
    if type(name) == "string" then
        if name:match("_ore$") ~= nil then return true, "name:_ore" end
        if name == "stone" or name:match("^deepslate") ~= nil then return true, "name:" .. name end
        if GroundWanted()[name] == true then return true, "config:" .. name end
    end
    return false
end
MON.MineralSurfaceForTest = MineralSurface
--  扫描 + 诊断日志（用户要求："log 重点输出是什么原因不能生成在石头上的"）
--  每次重扫（TTL 400 帧）打三组日志：
--    spawn scan: cols=.. mineralFaces=.. points=.. reject:spacing=.. headroom=.. liquid=.. capped=..
--    spawn scan top: grass=.. dirt=.. leaves=.. planks=.. stone=..   ← 每列"最上面那块实心"的直方图
--    spawn reject col=.. row=.. name=.. why=headroom|spacing|liquid
--  读法：top 里 stone 少 / grass·dirt·leaves·planks 多 = 石头被这些东西盖住了（净空/白名单都不是问题）；
--        reject=headroom 多 = 岩石面正上方有方块或水，站不进 1.9 格高的怪；
--        reject=spacing 多 = 距上一个可刷面不到 3 行（层太薄）。
local SCAN_SAMPLE_LOG = 10
--  上一次扫描到底有没有看到实心块（= 世界有没有铺好）。
--  开局第 1 帧就扫过一次，那时地形还没铺（一个实心块都没有），
--  如果把这个空结果缓存 400 帧，整局头十几秒都不会刷怪。
local scanSawSolid = false
-- minSurfaceRow：允许的最小落点行号（行号从顶部往下数）。0 = 不限制（主世界口径）；
-- 下界传 MONSTER_HEADROOM：天花板顶面（第 0 行，上方是地图外）不是可站地面，
-- 否则 anywhere 扫描会把每列第一个点落在下界基岩盖顶 / 地图外面，占满"每列两点"名额。
-- dim 只用于日志标签（dim = 0 保持原有日志文字不变）。
local function ScanPoints(anywhere, minSurfaceRow, dim)
    if type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function"
        or type(Blocks.At) ~= "function" or type(Blocks.SolidTopY) ~= "function" then
        return {}
    end
    local gg = Grid.Grid
    local cols = tonumber(gg.columns) or 0
    local rows = tonumber(gg.rows) or 0
    local unit = CellSize()
    local up = UpSign()
    local originX = tonumber(gg.originX) or 0
    local minRow = math.floor(tonumber(minSurfaceRow) or 0)
    local list = {}
    local stat = { faces = 0, spacing = 0, headroom = 0, liquid = 0, capped = 0,
        topCount = 0, tops = {}, samples = {} }
    local function Reject(key, col, row, name, detail)
        stat[key] = (stat[key] or 0) + 1
        if #stat.samples < SCAN_SAMPLE_LOG then
            stat.samples[#stat.samples + 1] = string.format("col=%d row=%d name=%s why=%s",
                col, row, tostring(name), tostring(detail))
        end
    end
    --  净空不够时到底是哪一格挡着（日志里直接写出来，省得再去数格子）
    local function HeadroomBlocker(col, row)
        for k = 1, MONSTER_HEADROOM do
            local r = row - k
            if r >= 0 then
                if Blocks.IsSolid(col, r) then
                    return string.format("row-%d:%s", k, tostring(BlockNameAt(col, r)))
                end
                if IsLiquidCell(col, r) then return string.format("row-%d:liquid", k) end
            end
        end
        return "?"
    end
    for col = 0, cols - 1 do
        --  每列最多两个点：从顶往下的第一、第二处可刷面（浅的先算，
        --  这样"挖开的坑 / 洞口 / 矿脉"优先于深处的封闭洞穴，且列表不会被地底塞满）。
        local found, lastRow = 0, -100
        local topSeen = false
        for row = 0, rows - 1 do
            if Blocks.IsSolid(col, row) then
                local id = Blocks.At(col, row)
                local name = BlockNameAt(col, row)
                if not topSeen then
                    topSeen = true
                    local key = tostring(name)
                    stat.tops[key] = (stat.tops[key] or 0) + 1
                    stat.topCount = stat.topCount + 1
                end
                if (anywhere or MineralSurface(id, name)) and row >= minRow then
                    stat.faces = stat.faces + 1
                    if found >= 2 then
                        stat.capped = stat.capped + 1
                    elseif (row - lastRow) < 3 then
                        Reject("spacing", col, row, name,
                            string.format("spacing(%d 行 < 3，上一处 row=%d)", row - lastRow, lastRow))
                    elseif not HasHeadroom(col, row) then
                        Reject("headroom", col, row, name, "headroom(" .. HeadroomBlocker(col, row) .. ")")
                    elseif IsLiquidCell(col, row) then
                        Reject("liquid", col, row, name, "liquid")
                    else
                        local y = Blocks.SolidTopY(row, Blocks.SolidHeight(col, row), up)
                        if y ~= nil then
                            list[#list + 1] = { x = originX + (col + 0.5) * unit, y = y }
                            found = found + 1
                            lastRow = row
                        else
                            Reject("noTopY", col, row, name, "noTopY")
                        end
                    end
                end
            end
        end
    end
    --  汇总日志：为什么刷不出来
    local topParts = {}
    for name, n in pairs(stat.tops) do topParts[#topParts + 1] = { name = name, n = n } end
    table.sort(topParts, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return tostring(a.name) < tostring(b.name)
    end)
    local topStr = {}
    for i = 1, math.min(#topParts, 12) do
        topStr[#topStr + 1] = tostring(topParts[i].name) .. "=" .. tostring(topParts[i].n)
    end
    local dimNo = math.floor(tonumber(dim) or 0)
    local dimTag = (dimNo ~= 0) and (" dim=" .. tostring(dimNo)) or ""
    local scanTag = (anywhere and "spawn scan anywhere" or "spawn scan") .. dimTag
    LogLine(string.format(
        scanTag .. ": cols=%d faces=%d points=%d reject:spacing=%d headroom=%d liquid=%d capped=%d",
        cols, stat.faces, #list, stat.spacing, stat.headroom, stat.liquid, stat.capped))
    LogLine(scanTag .. " top: " .. ((#topStr > 0) and table.concat(topStr, " ") or "(none)"))
    for i = 1, #stat.samples do LogLine("spawn reject " .. stat.samples[i]) end
    scanSawSolid = (stat.topCount > 0)
    return list
end
local function SpawnPoints(frame, anywhere, dim)
    local f = math.floor(Num(frame, 0))
    local d = math.floor(tonumber(dim) or 0)
    local cache = PointCache(d, anywhere == true)
    if f - cache.frame >= MON.SCAN_TTL then
        cache.frame = f
-- 下界（d ~= 0）的 anywhere 扫描跳过地图最顶端：那是天花板基岩盖的顶面，不是可站地面
        local minRow = (d ~= 0) and MONSTER_HEADROOM or 0
        local ok, list = pcall(function()
            return WithDim(d, function() return ScanPoints(anywhere == true, minRow, d) end)
        end)
        if not ok then
            LogLine("spawn scan failed: " .. tostring(list))
            list = {}
        end
        list = (type(list) == "table") and list or {}
        cache.sawSolid = scanSawSolid
        if #list == 0 and cache.sawSolid and not cache.warned then
            cache.warned = true
            if d == 0 then
                LogLine((anywhere and "spawn scan anywhere: no solid surface available -> natural spawn paused")
                    or "spawn scan: no mineral surface available -> natural spawn paused")
            else
                LogLine("spawn scan dim=" .. tostring(d)
                    .. ": no solid surface available -> natural spawn paused")
            end
        end
        if #list > 0 then cache.warned = false end
-- 世界还没铺好（一个实心块都没看到）时别缓存 400 帧，世界铺好后尽快重扫
        if #list == 0 and not cache.sawSolid then
            cache.frame = f - MON.SCAN_TTL + 25
            cache.list = {}
        else
            cache.list = list
        end
    end
    return cache.list
end
--  调试 / 离线测试入口：直接取这张图的刷怪落点表（不走 TTL 缓存）；anywhere=true 为任意顶面
--  dim 省略 = 主世界 0；下界传 1
function MON.ScanPoints(anywhere, dim)
    local d = math.floor(tonumber(dim) or 0)
    local minRow = (d ~= 0) and MONSTER_HEADROOM or 0
    local ok, list = pcall(function()
        return WithDim(d, function() return ScanPoints(anywhere == true, minRow, d) end)
    end)
    return (ok and type(list) == "table") and list or {}
end
--  带 TTL 缓存的落点表；anywhere=true 为任意顶面；dim 省略 = 主世界 0
function MON.SpawnPointsAt(frame, anywhere, dim)
    return SpawnPoints(frame, anywhere, dim)
end
--  夜晚任意顶面落点（离线测试 / 诊断用）
function MON.ScanPointsAnywhere()
    return MON.ScanPoints(true)
end
-- 同一次刷怪别把两只怪叠在一格里。
-- 还要看"已经发出、还没落地"的自然生成请求：房主只发事件不本地生成，
-- 同一帧连发 INITIAL 只时，data.mcfMobs 里还看不到它们，不占位就会全叠在一格。
local function FarFromMonsters(x, unit, dim)
    local want = math.floor(tonumber(dim) or 0)
    local box = (type(data) == "table" and type(data.mcfMonsters) == "table")
        and data.mcfMonsters or nil
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    local minGap = MON.MIN_GAP * unit
    if type(list) == "table" then
        for _, rec in pairs(list) do
--  只统计同一维度的存活怪物，动物和村民不参与刷怪间距排斥
            local recDim = nil
            if type(rec) == "table" then
                recDim = tonumber(rec.dim)
                if recDim == nil then recDim = tonumber(rec.worldIndex) end
            end
            if type(rec) == "table" and rec.alive == true and rec.tag == "monster"
                and math.floor(recDim or 0) == want then
                local rx = tonumber(rec.x)
                if rx ~= nil and math.abs(rx - x) < minGap then return false end
            end
        end
    end
    local pending = type(box) == "table" and box.pending or nil
    if type(pending) == "table" then
        local nowF = math.floor(tonumber(data.mcfFrame) or 0)
        for i = #pending, 1, -1 do
            local p = pending[i]
            local pf = type(p) == "table" and tonumber(p.f) or nil
            if type(p) ~= "table" or pf == nil or nowF < pf or (nowF - pf) > 60 then
                table.remove(pending, i)
            else
                local pDim = math.floor(tonumber(p.dim) or 0)
                local px = tonumber(p.x)
                if pDim == want and px ~= nil and math.abs(px - x) < minGap then return false end
            end
        end
    end
    return true
end
-- 也不许贴着玩家刷：否则一转身就有一只苦力怕贴脸炸
--  ★ 用户口径：X / Y 各 6 格内都不刷（矩形带，不是只看水平）。
--    只比水平时，玩家在矿洞里，正上方 / 正下方的洞段照样能刷出怪。
local function FarFromPlayers(x, y, unit, dim)
    local want = math.floor(tonumber(dim) or 0)
    local byId = (type(data) == "table" and type(data.mcfPlayers) == "table")
        and data.mcfPlayers.byId or nil
    if type(byId) ~= "table" then return true end
    local gap = MON.MIN_PLAYER_GAP * unit
    for _, p in pairs(byId) do
        if type(p) == "table" and p.online == true and p.dead ~= true
            and math.floor(tonumber(p.worldIndex) or 0) == want then
            local px, py = tonumber(p.x), tonumber(p.y)
            if px ~= nil and math.abs(px - x) < gap then
                --  竖直没有数据时按"同一层"处理（宁可少刷，也别贴脸刷）
                if py == nil or y == nil or math.abs(py - y) < gap then
                    return false
                end
            end
        end
    end
    return true
end
MON.FarFromPlayersForTest = FarFromPlayers
-- 抽签只在房主端做：data 不是实时同步的，各端各抽会各生一只、编号还会错开。
-- 房主把抽好的完整参数发共同事件，所有端（含房主自己）在事件里生成同一只。
local function IsHost()
    if type(GetLocalClientIndex) ~= "function" then return true end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok or tonumber(value) == nil then return true end
    return math.floor(tonumber(value)) == 0
end
-- 自然刷怪种类池：按 MCFMonsterNaturalSpawn 过滤，保持 MCFMonsterKinds 的固定顺序
local naturalKinds = nil -- 过滤结果缓存，首次使用时构建
local function NaturalKinds()
    if type(naturalKinds) == "table" then return naturalKinds end
    local out = {} -- 过滤后的种类列表
    local flags = MCFMonsterNaturalSpawn -- 种类开关表
    for i = 1, #MCFMonsterKinds do
        local key = MCFMonsterKinds[i] -- 当前种类名
        if type(flags) ~= "table" or flags[key] ~= false then
            out[#out + 1] = key
        end
    end
    naturalKinds = out
    return out
end
local function SpawnOnSurface(frame, anywhere, dim, pool, weights)
    local d = math.floor(tonumber(dim) or 0)
    local cells = SpawnPoints(frame, anywhere == true, d)
    local n = #cells
    if n == 0 then return nil end
    if type(pool) ~= "table" or #pool == 0 then
        pool = NaturalKinds() -- 未指定种类池时回落到主世界自然池
    end
    local nKind = #pool -- 种类池长度
    if nKind == 0 then return nil end
    local unit = CellSize()
    local why = "none"
    local box = data.mcfMonsters
    local fallbackKind = (d == 0) and "zombie" or tostring(pool[1])
    for _ = 1, 10 do
        local cell = cells[HostPick(box, 1, n, 1)]
        if cell == nil then
            why = "nil-cell"
        elseif not FarFromMonsters(cell.x, unit, d) then
            why = "near-monster"
        elseif not FarFromPlayers(cell.x, cell.y, unit, d) then
            why = "near-player"
        else
            local kind = pool[HostPick(box, 1, nKind, 2)] or fallbackKind
            if type(weights) == "table" then
                local totalW = 0 -- 当前种类池权重总和（仅房主端计算）
                for i = 1, nKind do
                    local w = tonumber(weights[tostring(pool[i])]) or 0
                    if w > 0 then totalW = totalW + w end
                end
                if totalW > 0 then
                    local hitW = HostPick(box, 1, math.floor(totalW), 2)
                    local accW = 0 -- 累加权重游标
                    for i = 1, nKind do
                        local w = tonumber(weights[tostring(pool[i])]) or 0
                        if w > 0 then accW = accW + w end
                        if hitW <= accW then
                            kind = pool[i]
                            break
                        end
                    end
                end
            end
            local dir = (HostPick(box, 1, 2, 3) == 1) and 1 or -1
            if SendNaturalSpawn(kind, cell.x, cell.y, dir, d) then
                LogLine("spawn request " .. tostring(kind)
                    .. " dim=" .. tostring(d)
                    .. " x=" .. string.format("%.0f", cell.x)
                    .. " y=" .. string.format("%.0f", cell.y))
                return true
            end
            why = "spawn-request-failed(kind=" .. tostring(kind) .. ")"
        end
    end
--  抽了 10 次都没落下：把原因写出来（落点表空 / 玩家 6 格内 / 贴着别的怪 / SpawnAt 失败）
    LogLine("spawn pick failed dim=" .. tostring(d)
        .. " n=" .. tostring(n) .. " reason=" .. tostring(why))
    return nil
end
-- = 下界自然刷怪（猪灵） =====================================================
-- 配置在 config/monsters.lua 的 MCFNetherMonsterSpawn；主世界池（MCFMonsterNaturalSpawn）
-- 保持不变（piglin 仍为 false，主世界不刷猪灵）。
-- 下界索引：优先取维度注册表 Dim.Def(key).index（_MCF_nether 物化后为 1），
-- 取不到时回落到配置 fallbackDim；维度未生成完成前不扫地形、不抽签。
local function NetherDimIndex(cfg)
    local key = "nether"
    if type(cfg) == "table" and type(cfg.dimKey) == "string" and cfg.dimKey ~= "" then
        key = cfg.dimKey
    end
    if type(Dim) == "table" and type(Dim.Def) == "function" then
        local ok, def = pcall(Dim.Def, key)
        if ok and type(def) == "table" then
            local idx = math.floor(Num(def.index, 0))
            if idx > 0 then return idx end
        end
    end
    if type(cfg) == "table" and tonumber(cfg.fallbackDim) ~= nil then
        local idx = math.floor(tonumber(cfg.fallbackDim))
        if idx > 0 then return idx end
    end
    return nil
end
MON.NetherDimIndex = NetherDimIndex
-- 下界地形是否已经生成完成（Dim.Gen.Done 读 data.mcfGen.dims[dim].done；重进存档同样读这份）
-- 调用前先查 data.mcfGen 存在，避免在没开过维度的对局里每帧无谓地建空表。
local function NetherGenerated(dim)
    if type(Dim) ~= "table" or type(Dim.Gen) ~= "table"
        or type(Dim.Gen.Done) ~= "function" then
        return false
    end
    if type(data) ~= "table" or type(data.mcfGen) ~= "table"
        or type(data.mcfGen.dims) ~= "table" then
        return false
    end
    local ok, done = pcall(Dim.Gen.Done, dim)
    return ok and done == true
end
MON.NetherGenerated = NetherGenerated
-- 某维度里是否有在线且存活的玩家（玩家记录里维度字段是 worldIndex，主世界为 0、下界为 1）
local function PlayerInDim(dim)
    local want = math.floor(tonumber(dim) or 0)
    local byId = (type(data) == "table" and type(data.mcfPlayers) == "table")
        and data.mcfPlayers.byId or nil
    if type(byId) ~= "table" then return false end
    for _, p in pairs(byId) do
        if type(p) == "table" and p.online == true and p.dead ~= true
            and math.floor(tonumber(p.worldIndex) or 0) == want then
            return true
        end
    end
    return false
end
-- 下界自然刷新种类池：只保留配置里已注册的怪物键（顺序按配置数组固定）
local function NetherKinds(cfg)
    local out = {}
    local list = (type(cfg) == "table") and cfg.kinds or nil
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local key = string.gsub(tostring(list[i] or ""), "^monster_", "")
        if key ~= "" and Cfg(key) ~= nil then out[#out + 1] = key end
    end
    return out
end
-- 物理帧：下界自然补刷猪灵。只由房主端调用（MON.Update 已做 host / 网格就绪检查）。
-- 状态放 data.mcfMonsters.nether（与主世界 box.nextFrame / seeded / credit 完全独立）：
--   nextFrame = 下一次允许补刷的物理帧；seeded = 首撒是否已做过。
-- 落点 / 种类 / 朝向抽好后仍走 SendNaturalSpawn(kind, x, y, dir, dim) → 共同事件，
-- 各端按同一份参数生成同一只；抽签只动房主本地 box.pick，不碰共享随机池。
function MON.UpdateNetherSpawn(frame, modeId)
    local cfg = MCFNetherMonsterSpawn
    if type(cfg) ~= "table" or cfg.enabled ~= true then return end
    if modeId == "bedwars" then return end
-- 血月筑城默认走自己的刷怪链；只有显式打开主世界自然刷怪的生存开关时才连带下界
    if modeId == "bloodmoon" and (type(MCFMobSpawnConfig) ~= "table"
        or MCFMobSpawnConfig.BloodmoonSurvivalSpawn ~= true) then
        return
    end
    local dim = NetherDimIndex(cfg)
    if dim == nil or not NetherGenerated(dim) then return end
    if cfg.requirePlayer ~= false and not PlayerInDim(dim) then return end
    local box = data.mcfMonsters
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfMonsters = box
    end
    local state = box.nether
    if type(state) ~= "table" then
        state = { nextFrame = 0, seeded = false }
        box.nether = state
    end
    local f = math.floor(Num(frame, 0))
    local gap = math.floor(Num(cfg.gapFrames, MON.GAP_FRAMES))
    if gap < 1 then gap = 1 end
    local nextF = Num(state.nextFrame, 0)
    if nextF < 0 or nextF > f + gap * 8 then
        state.nextFrame = 0
        nextF = 0
    end
    if f < nextF then return end
    state.nextFrame = f + gap
    local cap = math.floor(Num(cfg.cap, 6))
    if cap < 0 then cap = 0 end
    local alive = MON.Count(dim)
    if alive >= cap then return end
    local want
    if state.seeded ~= true then
        state.seeded = true
        want = math.floor(Num(cfg.initial, 3))
    else
        want = math.floor(Num(cfg.perTick, 1))
    end
    local room = cap - alive
    if want > room then want = room end
    if want <= 0 then return end
    local pool = NetherKinds(cfg)
    if #pool == 0 then return end
    local spawned = 0
    for _ = 1, want do
        if SpawnOnSurface(f, true, dim, pool, cfg.weights) == nil then break end
        spawned = spawned + 1
    end
    if spawned > 0 then
        LogLine("nether spawn dim=" .. tostring(dim)
            .. " kind=" .. tostring(pool[1])
            .. " count=" .. tostring(spawned)
            .. " alive=" .. tostring(MON.Count(dim)))
    end
end
-- 物理帧：全图任意地表补生成，数量到上限就停。
-- 只跑生存 / 饥饿游戏（起床战争不刷怪，免得把商店村民拆了）。
function MON.Update(frame)
    if not MON.Ensure() then return end
    if type(data) ~= "table" then return end
    local box = data.mcfMonsters
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfMonsters = box
    end
    local f = math.floor(Num(frame, 0))
    local host = IsHost()
    if box.diagFirst ~= true then
        box.diagFirst = true
        LogLine(string.format("first update f=%d host=%s grid=%s next=%s",
            f, tostring(host),
            tostring(type(Grid) == "table" and type(Grid.Grid) == "table"
                and Grid.Grid.ready == true),
            tostring(box.nextFrame)))
    end
    -- 死亡记录清理必须在所有端跑：各端都在同一共同帧收到 alive=false，
    -- diedFrame 也按同一个物理帧记，谁都不清会越积越多。
    if f % 100 == 0 then MON.Sweep(f) end
    -- 玩家出生位置放测试怪：房主抽签后走共同事件，各端生成同一只
    if host then MON.SpawnTestOnPlayers(f) end
-- 下界自然刷怪（猪灵）：独立状态 / 节奏 / 上限，不受主世界 nextFrame 冷却影响。
-- 条件与主世界刷怪入口保持一致（房主 + 网格就绪），必须在下面的 early return 之前调用。
    if host and type(Grid) == "table" and type(Grid.Grid) == "table"
        and Grid.Grid.ready == true then
        local netherMode = (Grid.Mode ~= nil and type(Grid.Mode.Current) == "function")
            and Grid.Mode.Current() or "survival"
        MON.UpdateNetherSpawn(f, netherMode)
    end
    local nextF = Num(box.nextFrame, 0)
    if nextF < 0 or nextF > f + MON.GAP_FRAMES * 8 then
        LogLine(string.format("reset stale nextFrame old=%s f=%d", tostring(box.nextFrame), f))
        box.nextFrame = 0
        nextF = 0
    end
    if f < nextF then return end
    if not host then return end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or Grid.Grid.ready ~= true then return end
    box.nextFrame = f + MON.GAP_FRAMES
    local modeId = (Grid.Mode ~= nil and type(Grid.Mode.Current) == "function")
        and Grid.Mode.Current() or "survival"
-- 日夜 / 血月筑城刷新权重（房主端计算；生成请求仍由共同事件下发，各端结果一致）
    local rules = MCFMobSpawnRules
    local weight, night, anywhere = 1, false, false
    local ruleTag = "day"
    if type(rules) == "table" and type(rules.MonsterWeight) == "function" then
        local info
        weight, night, modeId, ruleTag, info = rules.MonsterWeight(f)
        anywhere = (type(rules.SpawnAnywhere) == "function") and rules.SpawnAnywhere(f) == true or false
    end
    weight = tonumber(weight) or 0
    local ruleKey = string.format("%s|%s|%.3f|%s", night and "night" or "day",
        tostring(ruleTag), weight, tostring(anywhere))
    if box.ruleKey ~= ruleKey then
        box.ruleKey = ruleKey
        LogLine(string.format("spawn rule phase=%s tag=%s mode=%s weight=%.3f anywhere=%s",
            night and "night" or "day", tostring(ruleTag), tostring(modeId), weight, tostring(anywhere)))
    end
    if f % 250 == 0 then
        local list = (type(MON.SpawnPointsAt) == "function")
            and MON.SpawnPointsAt(f) or nil
        LogLine(string.format(
            "tick f=%d host=%s mode=%s next=%s seeded=%s alive=%d points=%s pending=%d",
            f, tostring(host), tostring(modeId), tostring(box.nextFrame),
            tostring(box.seeded), MON.Count(0),
            tostring(type(list) == "table" and #list or "?"),
            (type(box.pending) == "table") and #box.pending or 0))
    end
    if modeId == "bedwars" then return end
    if modeId == "bloodmoon" and (type(MCFMobSpawnConfig) ~= "table"
        or MCFMobSpawnConfig.BloodmoonSurvivalSpawn ~= true) then return end
-- 主世界自然上限只算主世界（dim 0）：下界猪灵不占主世界的 CAP
    local alive = MON.Count(0)
    if alive >= MON.CAP then
        box.credit = 0
        return
    end
    local want = 0
    if box.seeded ~= true then
        if weight <= 0 then return end
        box.seeded = true
        box.credit = 0
        want = MON.INITIAL
    else
        if weight <= 0 then
            box.credit = 0
            return
        end
        local maxCredit = (type(rules) == "table" and type(rules.MaxCredit) == "function")
            and rules.MaxCredit() or 8
        local maxBatch = (type(rules) == "table" and type(rules.MaxBatch) == "function")
            and rules.MaxBatch() or 8
        local credit = (tonumber(box.credit) or 0) + weight
        if credit > maxCredit then credit = maxCredit end
        want = math.floor(credit + 1e-6)
        credit = credit - want
        if want > maxBatch then
            credit = credit + (want - maxBatch)
            if credit > maxCredit then credit = maxCredit end
            want = maxBatch
        end
        box.credit = credit
    end
    if want > MON.CAP - alive then
        want = MON.CAP - alive
        box.credit = 0
    end
    if want <= 0 then return end
    for _ = 1, want do
        if SpawnOnSurface(f, anywhere) == nil then break end
    end
end
-- 死亡记录回收：表现层播完倒地后删掉，避免共享表里越积越多。
-- 所有端都跑：alive=false 是共同受击事件写下的，diedFrame 也按同一物理帧记。
function MON.Sweep(frame)
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return end
    local f = math.floor(Num(frame, 0))
    local drop = nil
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.tag == "monster" and rec.alive ~= true then
            if rec.diedFrame == nil then
                rec.diedFrame = f
            elseif f - rec.diedFrame > 200 then
                drop = drop or {}
                drop[#drop + 1] = id
            end
        end
    end
    if drop == nil then return end
    for i = 1, #drop do
        if type(MCFMob) == "table" and type(MCFMob.Despawn) == "function" then
            MCF_Invoke(MCFMob.Despawn, drop[i])
        end
    end
end
LogLine("module loaded kinds=" .. tostring(#MCFMonsterKinds) .. " cap=" .. tostring(MON.CAP)
    .. " nether=" .. tostring(type(MCFNetherMonsterSpawn) == "table"
        and MCFNetherMonsterSpawn.enabled == true and "on" or "off")
    .. " piglinAggro=passive"
    .. " sync=event-v2")
-- 专项掉落结算（猪灵 / 僵尸猪灵）：常见掉落、玩家击杀稀有掉落、手持装备、额外附加掉落、
-- 万圣节开关掉落与猪灵捡到的非金锭物品。所有随机只从共享随机池预抽固定数量骰子，全端结果一致。
function MON.DropSpecialLoot(rec, rx, dropY, u, up, dim, spawnFn)
    if type(rec) ~= "table" or type(spawnFn) ~= "function" then return 0 end
    local rules = type(MCFMobLootRules) == "table" and MCFMobLootRules or nil
    if type(rules) ~= "table" or type(rules.perMonster) ~= "table" then return 0 end
    local keyName = (tostring(rec.def) == "monster_zombified_piglin") and "zombified_piglin" or "piglin"
    local per = rules.perMonster[keyName]
    if type(per) ~= "table" then return 0 end
    local drawN = math.max(16, math.min(256, math.floor(tonumber(rules.lootPoolDraws) or 96)))
    local rv = {} -- 预抽的随机池骰子缓存，数量固定与分支无关
    for i = 1, drawN do
        local v = 0.5
        if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
            local ok, val = pcall(MCFRandPool.Take)
            if ok and type(val) == "number" and val == val then v = val end
        end
        rv[i] = math.max(0, math.min(0.999999999, v))
    end
    local ri = 0 -- 当前取骰游标（仅本函数内部使用）
    -- 取下一个预抽随机数（超出缓存时重复末位，保证不越界）。
    local function NextRand()
        ri = ri + 1
        if ri > #rv then return rv[#rv] or 0.5 end
        return rv[ri]
    end
    local lootingLv = math.max(0, math.floor(tonumber(rec.lootingLv) or 0))
    local lvCap = math.max(0, math.floor(tonumber(rules.lootingMaxLevel) or 5))
    if lootingLv > lvCap then lootingLv = lvCap end
    local rateMulPerLv = tonumber(rules.lootingRateMulPerLevel) or 0.8
    local lootingMul = 1 + rateMulPerLv * lootingLv
    local maxBonusPerLv = tonumber(rules.lootingCommonMaxBonusPerLevel) or 1
    local killedByPlayer = (rec.killedByPlayer == true)
    local baseX = tonumber(rx) or 0
    local baseY = tonumber(dropY) or 0
    local unit = tonumber(u) or CellSize()
    local spawned = 0 -- 本只怪成功生成的掉落堆数
    local slotIdx = 0 -- 掉落槽序号，用于生成唯一去重键与摊开位置
    local hallowCfg = type(rules.halloween) == "table" and rules.halloween or {}
    -- 结算单行掉落配置：按概率与数量区间抽数，带耐久与附魔后写入掉落表。
    local function RollRow(row, overrideChance, groupTag)
        if type(row) ~= "table" then return end
        if row.playerOnly == true and not killedByPlayer then return end
        local item = row.item
        if row.useHeldWeapon == true then item = WeaponItemFor(rec) end
        if not ItemAvailable(item) then return end
        local chance = tonumber(overrideChance) or tonumber(row.chance)
        if chance ~= nil then
            local p = chance
            if row.lootingRate ~= false then p = p * lootingMul end
            if p < 0 then p = 0 elseif p > 1 then p = 1 end
            if NextRand() >= p then return end
        end
        local lo = math.max(0, math.floor(tonumber(row.min) or (chance ~= nil and 1 or 0)))
        local hi = math.max(lo, math.floor(tonumber(row.max) or lo))
        if row.lootingMaxBonus == true then hi = hi + math.floor(maxBonusPerLv * lootingLv) end
        if hi < lo then hi = lo end
        local count = lo
        if hi > lo then
            count = lo + math.floor(NextRand() * (hi - lo + 1))
            if count > hi then count = hi end
        end
        if count <= 0 then return end
        local dur = nil
        if row.durMode == "weapon" then
            dur = tonumber(rec.weaponDur)
            if dur ~= nil then dur = math.max(1, math.floor(dur)) end
        elseif row.durMode == "random" then
            local maxDur = ItemMaxDur(item)
            if maxDur > 0 then
                dur = math.floor(maxDur * (0.3 + 0.7 * NextRand()) + 0.5)
                if dur < 1 then dur = 1 elseif dur > maxDur then dur = maxDur end
            end
        end
        local ench = nil
        if row.enchMode == "weapon" then ench = rec.weaponEnch end
        slotIdx = slotIdx + 1
        local ox = ((slotIdx - 1) % 5 - 2) * 0.14 * unit
        local key = "loot:" .. tostring(rec.id) .. ":" .. tostring(groupTag or "g") .. ":" .. tostring(slotIdx)
        local okI = MCF_Invoke(spawnFn, item, count, baseX + ox, baseY, key, 0, 0, 6, 0.85, dim, dur, ench)
        if okI then spawned = spawned + 1 end
    end
    local groupOrder = { "common", "rare", "gear", "extra", "halloween" } -- 固定组顺序保证各端遍历一致
    for g = 1, #groupOrder do
        local gName = groupOrder[g]
        local runGroup = true
        if gName == "halloween" and rules.halloweenEnabled ~= true then runGroup = false end
        local rows = per[gName]
        if runGroup and type(rows) == "table" then
            for i = 1, #rows do
                local row = rows[i]
                local ovChance = nil
                if type(row) == "table" and row.useHalloweenChance ~= nil then
                    ovChance = tonumber(hallowCfg[tostring(row.useHalloweenChance)]) or tonumber(row.chance)
                end
                RollRow(row, ovChance, gName)
            end
        end
    end
    -- 猪灵隐藏背包里的非金锭金物品 100% 原样掉出（含金物品本身的耐久与附魔）
    if keyName == "piglin" and type(rec.pickedItems) == "table" then
        local list = rec.pickedItems
        for i = 1, #list do
            local p = list[i]
            if type(p) == "table" and type(p.item) == "string" and ItemAvailable(p.item) then
                local count = math.max(1, math.floor(tonumber(p.count) or 1))
                slotIdx = slotIdx + 1
                local ox = ((slotIdx - 1) % 5 - 2) * 0.14 * unit
                local key = "loot:" .. tostring(rec.id) .. ":pk" .. tostring(i)
                local okI = MCF_Invoke(spawnFn, p.item, count, baseX + ox, baseY, key, 0, 0, 6, 0.85, dim, p.dur, p.ench)
                if okI then spawned = spawned + 1 end
            end
        end
        rec.pickedItems = nil
    end
    return spawned
end
-- 取动画时长（秒）：读编译后动画的 T（60fps 帧数），取不到时按 0.6 秒兜底。
local function AnimDurationSec(animName)
    if type(MCFActors) == "table" and type(MCFActors.Anim) == "table"
        and type(MCFActors.Anim.Get) == "function" then
        local ok, comp = pcall(MCFActors.Anim.Get, animName)
        if ok and type(comp) == "table" and tonumber(comp.T) ~= nil and tonumber(comp.T) > 0 then
            return tonumber(comp.T) / 60
        end
    end
    return 0.6
end
-- 判断附魔包在本局是否真正激活：只有激活时 _MCF_enchant 的 glint 光效才在装载期预加载过，未激活时不能运行时生成。
local piglinGlintAddonCache = { f = -1, ok = false } -- 按物理帧缓存判定结果（纯本机变量，不入共享 data）
local function PiglinEnchantAddonActive()
    local f = tonumber(data and data.mcfFrame) or -1
    if piglinGlintAddonCache.f == f then return piglinGlintAddonCache.ok end
    local okAddon = false
    if type(MCFItems) == "table" and type(MCFItems.EnchantAddonActive) == "function" then
        local ok, res = MCF_Invoke(MCFItems.EnchantAddonActive)
        okAddon = (ok and res == true)
    end
    if okAddon and type(ModActive) == "function" then
        local ok1, r1 = MCF_Invoke(ModActive, "_MCF_enchant")
        local ok2, r2 = MCF_Invoke(ModActive, "3850058325")
        local ok3, r3 = MCF_Invoke(ModActive, "_mcf_enchant")
        okAddon = (ok1 and r1 == true) or (ok2 and r2 == true) or (ok3 and r3 == true)
    end
    piglinGlintAddonCache.f = f
    piglinGlintAddonCache.ok = okAddon
    return okAddon
end
-- 猪灵 / 僵尸猪灵的表现层每帧驱动：SetHold 持武器（与玩家同款附件）、出刀/突刺动作、矛俯仰锁与弩瞄准。
-- 只修改本机显示用的 actor 字段，不写共享 data，因此不参与同步。
function MON.UpdateMobView(rec, view, frameDt, now)
    if type(rec) ~= "table" or type(view) ~= "table" then return end
    local actor = view.actor
    if type(actor) ~= "table" then return end
    local dt = tonumber(frameDt) or 0
    if dt < 0 then dt = 0 elseif dt > 0.1 then dt = 0.1 end
    local isZombiePig = (rec.def == "monster_zombified_piglin")
    local holdKind = isZombiePig and "sword" or tostring(rec.holdKind or "sword")
    local isTrading = (rec.trading == true) -- 是否处于易物查看状态（显示金锭低头查看姿态）
    -- 1) 选动画并推进本地动画时钟；攻击动画按共享 rec.attackFrame 触发、播放一次再回待机/备战
    local atkF = tonumber(rec.attackFrame)
    if atkF ~= nil and atkF ~= view.lastSwingFrame then
        view.lastSwingFrame = atkF
        view.activeSwingAnim = tostring(rec.swingAnim or (isZombiePig and "zombified_swing"
            or (holdKind == "spear" and "piglin_thrust_spear" or "piglin_swing_sword")))
        view.swingElapsed = 0
    end
    view.swingElapsed = (tonumber(view.swingElapsed) or 0) + dt
    local want = tostring(rec.anim or "idle")
    local isSwing = false
    if isTrading then
        view.activeSwingAnim = nil
        want = "piglin_barter_inspect"
    end
    if not isTrading and view.activeSwingAnim ~= nil then
        if view.swingElapsed <= AnimDurationSec(view.activeSwingAnim) then
            want = view.activeSwingAnim
            isSwing = true
        else
            view.activeSwingAnim = nil
        end
    end
    if want == "idle" then
        want = isZombiePig and "zombified_idle"
            or (holdKind == "spear" and "piglin_idle_spear"
                or (holdKind == "crossbow" and "piglin_idle_xbow" or "piglin_idle_sword"))
    elseif want == "walk" then
        want = isZombiePig and "zombified_walk"
            or (holdKind == "spear" and "piglin_walk_spear"
                or (holdKind == "crossbow" and "monster_walk" or "piglin_walk_sword"))
    end
    view.anim = want
    if isSwing then
        if type(actor.Play) == "function" and actor.animName ~= want then
            MCF_Invoke(actor.Play, actor, want)
        end
        actor.speed = 1
        if type(actor.Tick) == "function" then MCF_Invoke(actor.Tick, actor, dt, now) end
    else
        local isWalk = (want == "piglin_walk_sword" or want == "piglin_walk_spear"
            or want == "piglin_walk_xbow" or want == "zombified_walk" or want == "monster_walk")
        if type(actor.DriveAnim) == "function" then
            MCF_Invoke(actor.DriveAnim, actor, want, dt, now, isWalk)
        else
            if type(actor.Play) == "function" and actor.animName ~= want then
                MCF_Invoke(actor.Play, actor, want)
            end
            actor.speed = 1
            if type(actor.Tick) == "function" then MCF_Invoke(actor.Tick, actor, dt, now) end
        end
    end
    -- 2) 瞄准与矛俯仰锁（必须在 ApplyPose 前写好）
    actor.aimActive = false
    actor.drawActive = (rec.aiming == true and not isTrading)
    actor.raisedPose = false
    if not isTrading and rec.aiming == true and tonumber(rec.bowAimLocalDeg) ~= nil then
        actor.bowAimLocalDeg = rec.bowAimLocalDeg
    end
    local spearPitch = nil
    if want == "piglin_idle_spear" then
        spearPitch = 35
    elseif want == "piglin_walk_spear" or want == "piglin_ready_spear" then
        spearPitch = 12
    elseif want == "piglin_thrust_spear" then
        spearPitch = -2
    end
    actor.spearPitchOverride = spearPitch
    -- 3) SetHold 同步手持物品 / 类别 / 阶段贴图 / 附魔光效；签名变化才重建附件
    local item, kind, stage = "golden_sword", "sword", 0
    if not isZombiePig then
        local c = Cfg("piglin") or {}
        local w = type(c.weapons) == "table" and c.weapons[holdKind] or nil
        if holdKind == "spear" then
            item = (type(w) == "table" and w.item) or "golden_spear"
            kind = "tool"
        elseif holdKind == "crossbow" then
            item = (type(w) == "table" and w.item) or "crossbow"
            kind = "bow"
            stage = math.floor(tonumber(rec.holdStage) or 0)
            if stage < 0 then stage = 0 elseif stage > 4 then stage = 4 end
        else
            item = (type(w) == "table" and w.item) or "golden_sword"
            kind = "sword"
        end
    else
        local zc = Cfg("zombified_piglin") or {}
        item = tostring(zc.weaponItem or "golden_sword")
        kind = "sword"
    end
    -- 附魔光效文件位于 _MCF_enchant：必须确认附魔包本局已激活（光效已预加载）才挂光效层，否则引擎报未预加载错误
    local glint = false
    if type(rec.weaponEnch) == "table" and next(rec.weaponEnch) ~= nil then
        local wgKey = isZombiePig and "zombified_piglin" or "piglin"
        local wgCfg = Cfg(wgKey) or {}
        if wgCfg.weaponGlint ~= false and PiglinEnchantAddonActive() then glint = true end
    end
    if isTrading then
        item = "gold_ingot"
        kind = "block"
        stage = 0
        glint = false
    end
    local sig = tostring(item) .. "|" .. tostring(kind) .. "|" .. tostring(stage) .. "|" .. tostring(glint)
    if view.holdSig ~= sig and type(actor.SetHold) == "function" then
        actor.holdGlint = glint
        actor.holdItem = nil
        MCF_Invoke(actor.SetHold, actor, item, nil, 0, kind, stage)
        view.holdSig = sig
    end
end
