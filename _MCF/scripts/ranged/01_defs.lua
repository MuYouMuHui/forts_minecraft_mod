-- ranged/01_defs.lua —— 射弹与武器注册表
MCFModules = MCFModules or {}
MCFModules.ranged = MCFModules.ranged or {}
local __MCF_SCOPE = MCFModules.ranged
local D = {}
__MCF_SCOPE.Defs = D
-- 箭矢注册顺序（数组，保证 IndexOf 确定性）
D.arrowOrder = {}
D.arrows = {}
-- 武器注册顺序
D.weaponOrder = {}
D.weapons = {}
-- 默认值
local ARROW_DEFAULTS = {
    texture = "arrow.png",   -- effects/media 下的文件名
    length = 0.85,           -- 世界长度（格）
    z = -0.45,               -- 层深
    speed = 18,              -- 武器未覆写时的默认初速（格/秒）
    gravity = 10,            -- 格/秒²（0 = 不下坠）
    drag = 0.3,              -- 1/秒，指数衰减（0 = 无阻力）
    life = 8,                -- 秒
    damage = 5,              -- 基础伤害（进护甲公式前）
    knockback = 4,           -- 击退强度
    hitRadius = 0.18,        -- 命中半径（格）
    critScale = 1.25,        -- 满蓄力暴击倍率
    pierce = false,          -- 是否穿透（保留字段，默认不穿透）
    rotateToVelocity = true, -- 贴图是否随速度转向（箭要转；TNT 这类方块贴图不转 ——
                             -- 引擎把特效方向解释为"贴图顶端朝哪"，随速度转就歪/倒）
    angleOffset = 0,         -- 单支箭的贴图朝向补偿（度）：叠加在全局 ProjectileAngleOffset 上
    dropItem = nil,          -- 命中后掉落的物品名（nil = 不掉）
}
local WEAPON_DEFAULTS = {
    arrow = "arrow",         -- 用哪种箭矢
    chargeTime = 1.2,        -- 拉满秒数
    minCharge = 0.12,        -- 低于此值不放箭（与 config 的 R.MinCharge 一致）
    minSpeed = 6,
    maxSpeed = 26,
    speedCurve = 1.4,
    damageScaleMin = 0.35,
    damageScaleMax = 1.0,
    critCharge = 0.95,
    knockbackScaleMin = 0.5,
    knockbackScaleMax = 1.0,
    cooldown = 0.35,
    stages = { 0.20, 0.55, 0.90 },  -- 拉弓阶段阈值
    spread = 0.02,                  -- 满蓄力散布（弧度）
}
-- 数值清洗：注册表是"配置数据"，任何一项都可能是别人写错的类型
local function Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
local function Bool(value, fallback)
    if type(value) == "boolean" then return value end
    return fallback
end
local function Str(value, fallback)
    if type(value) == "string" and value ~= "" then return value end
    return fallback
end
-- 把用户配置合并到默认值上（浅合并 + 数值清洗）
local function MergeDefaults(source, defaults)
    local out = {}
    source = type(source) == "table" and source or {}
    for k, v in pairs(defaults) do out[k] = v end
    for k, v in pairs(source) do out[k] = v end
    return out, source
end
-- 注册箭矢
-- id : 字符串键（"arrow" / "flame_arrow" …）
-- def : 字段见 ARROW_DEFAULTS
-- 返回 true = 成功；false = 参数非法或重复注册（同 id 同内容算幂等成功）
function D.RegisterArrow(id, def)
    if type(id) ~= "string" or id == "" then return false end
    if type(def) ~= "table" then def = {} end
    local merged = MergeDefaults(def, ARROW_DEFAULTS)
    local spec = {
        id = id,
        texture = Str(def.texture, ARROW_DEFAULTS.texture),
        length = Num(def.length, ARROW_DEFAULTS.length, 0.05, 8),
        z = Num(def.z, ARROW_DEFAULTS.z, -10000, 10000),
        speed = Num(def.speed, ARROW_DEFAULTS.speed, 0.1, 2000),
        gravity = Num(def.gravity, ARROW_DEFAULTS.gravity, -2000, 2000),
        drag = Num(def.drag, ARROW_DEFAULTS.drag, 0, 100),
        life = Num(def.life, ARROW_DEFAULTS.life, 0.05, 600),
        damage = Num(def.damage, ARROW_DEFAULTS.damage, 0, 1000),
        knockback = Num(def.knockback, ARROW_DEFAULTS.knockback, 0, 1000),
        hitRadius = Num(def.hitRadius, ARROW_DEFAULTS.hitRadius, 0.01, 8),
        critScale = Num(def.critScale, ARROW_DEFAULTS.critScale, 1, 100),
        pierce = Bool(def.pierce, ARROW_DEFAULTS.pierce),
        rotateToVelocity = Bool(def.rotateToVelocity, ARROW_DEFAULTS.rotateToVelocity),
        angleOffset = Num(def.angleOffset, ARROW_DEFAULTS.angleOffset, -360, 360),
        dropItem = type(def.dropItem) == "string" and def.dropItem or nil,
-- 飞行特效名：effects/proj_<effect>.lua；nil = 用全局配置的 ProjectileEffect（箭）
        effect = Str(def.effect, nil),
-- 命中钩子（可选，函数）：返回 true = 已处理，跳过默认的火花/插住/伤害结算。
-- onHitTerrain(rec, col, row) 地形命中（03_physics 碰撞分支）
-- onHitPlayer(rec, hit, frame) 人物命中（同上；hit = { pid=, x=, y= }）
-- onHitMob(rec, hit, frame) 动物 / 怪物命中（同上；hit = { mob=, t=, x=, y= }）。
-- 返回 true = 已处理（物理层不再补默认伤害）；返回 false = 只做额外表现
-- （三叉戟反弹），默认伤害照常结算。
-- ★ 白名单漏字段的历史：onStep（钓鱼竿）与本字段（三叉戟反弹）都曾因为
--   没写进这份 spec 被静默丢弃，表现为"钩子写了但游戏里完全不生效"。
-- onExpire(rec, frame) 寿命到点销毁前（扔出 TNT 的"引信到点即爆"用）
        onHitTerrain = type(def.onHitTerrain) == "function" and def.onHitTerrain or nil,
        onHitPlayer = type(def.onHitPlayer) == "function" and def.onHitPlayer or nil,
        onHitMob = type(def.onHitMob) == "function" and def.onHitMob or nil,
        onExpire = type(def.onExpire) == "function" and def.onExpire or nil,
-- onStep(rec, frame) 每帧钩子（resting 态也跑；03_physics.StepOne 开头调用）。
-- 钓鱼竿的射弹勾取扫描用：上一版 spec 白名单漏了这个字段，BobberStep 被
-- 静默丢弃 —— 鱼饵对射弹"直接穿透"，勾取从未生效。
        onStep = type(def.onStep) == "function" and def.onStep or nil,
    }
-- 重复注册：同内容幂等成功，不同内容拒绝（防加载顺序决定胜负）
    local existing = D.arrows[id]
    if existing ~= nil then
        local same = true
        for k, v in pairs(spec) do
            if existing[k] ~= v then same = false; break end
        end
        return same
    end
    D.arrows[id] = spec
    D.arrowOrder[#D.arrowOrder + 1] = id
    return true
end
-- 注册武器
function D.RegisterWeapon(id, def)
    if type(id) ~= "string" or id == "" then return false end
    if type(def) ~= "table" then def = {} end
    local stages = def.stages
    if type(stages) ~= "table" or #stages < 3 then stages = WEAPON_DEFAULTS.stages end
    local spec = {
        id = id,
        arrow = Str(def.arrow, WEAPON_DEFAULTS.arrow),
        chargeTime = Num(def.chargeTime, WEAPON_DEFAULTS.chargeTime, 0.05, 60),
        minCharge = Num(def.minCharge, WEAPON_DEFAULTS.minCharge, 0, 1),
        minSpeed = Num(def.minSpeed, WEAPON_DEFAULTS.minSpeed, 0.1, 2000),
        maxSpeed = Num(def.maxSpeed, WEAPON_DEFAULTS.maxSpeed, 0.1, 2000),
        speedCurve = Num(def.speedCurve, WEAPON_DEFAULTS.speedCurve, 0.1, 8),
        damageScaleMin = Num(def.damageScaleMin, WEAPON_DEFAULTS.damageScaleMin, 0, 10),
        damageScaleMax = Num(def.damageScaleMax, WEAPON_DEFAULTS.damageScaleMax, 0, 10),
        critCharge = Num(def.critCharge, WEAPON_DEFAULTS.critCharge, 0, 1),
        knockbackScaleMin = Num(def.knockbackScaleMin, WEAPON_DEFAULTS.knockbackScaleMin, 0, 10),
        knockbackScaleMax = Num(def.knockbackScaleMax, WEAPON_DEFAULTS.knockbackScaleMax, 0, 10),
        cooldown = Num(def.cooldown, WEAPON_DEFAULTS.cooldown, 0, 60),
        stages = {
            Num(stages[1], WEAPON_DEFAULTS.stages[1], 0, 1),
            Num(stages[2], WEAPON_DEFAULTS.stages[2], 0, 1),
            Num(stages[3], WEAPON_DEFAULTS.stages[3], 0, 1),
        },
        spread = Num(def.spread, WEAPON_DEFAULTS.spread, 0, 1.5),
    }
-- 阈值必须递增，否则阶段永远跳不到后面
    local s1, s2, s3 = spec.stages[1], spec.stages[2], spec.stages[3]
    if s2 < s1 then s2 = s1 end
    if s3 < s2 then s3 = s2 end
    spec.stages = { s1, s2, s3 }
    if spec.maxSpeed < spec.minSpeed then spec.maxSpeed = spec.minSpeed end
    if spec.damageScaleMax < spec.damageScaleMin then
        spec.damageScaleMax = spec.damageScaleMin
    end
    local existing = D.weapons[id]
    if existing ~= nil then
        return existing.chargeTime == spec.chargeTime
            and existing.arrow == spec.arrow
    end
    D.weapons[id] = spec
    D.weaponOrder[#D.weaponOrder + 1] = id
    return true
end
-- 查询
function D.GetArrow(id)
    if type(id) ~= "string" then return nil end
    return D.arrows[id]
end
function D.GetWeapon(id)
    if type(id) ~= "string" then return nil end
    return D.weapons[id]
end
-- 注册顺序 -> 序号（网络消息用）；未知返回 0
function D.ArrowIndex(id)
    for i = 1, #D.arrowOrder do
        if D.arrowOrder[i] == id then return i end
    end
    return 0
end
function D.WeaponIndex(id)
    for i = 1, #D.weaponOrder do
        if D.weaponOrder[i] == id then return i end
    end
    return 0
end
-- 序号 -> 注册键（收到网络消息时用）；未知返回 nil
function D.ArrowIdAt(index)
    local i = math.floor(tonumber(index) or 0)
    if i < 1 or i > #D.arrowOrder then return nil end
    return D.arrowOrder[i]
end
function D.WeaponIdAt(index)
    local i = math.floor(tonumber(index) or 0)
    if i < 1 or i > #D.weaponOrder then return nil end
    return D.weaponOrder[i]
end
-- 内置条目（模组默认的弓与箭；第三方可以通过 mcf_api 注册更多）
function D.RegisterDefaults()
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.Ranged
    end
    local R = type(cfg) == "table" and cfg or {}
    D.RegisterArrow("arrow", {
        texture = "arrow.png",
        length = Num(R.ProjectileLength, 0.85, 0.05, 8),
        damage = 5,
        knockback = Num(R.Knockback, 4, 0, 1000),
        gravity = Num(R.Gravity, 10, -70, 70),
        drag = Num(R.Drag, 0.3, 0, 20),
        life = Num(R.Life, 8, 0.05, 600),
        hitRadius = Num(R.HitRadius, 0.18, 0.01, 8),
        critScale = Num(R.CritScale, 1.25, 1, 100),
    })
    D.RegisterWeapon("bow", {
        arrow = "arrow",
        chargeTime = Num(R.ChargeTime, 1.2, 0.05, 60),
        minCharge = Num(R.MinCharge, 0.12, 0, 1),
        minSpeed = Num(R.MinSpeed, 1, 0.1, 2000),
        maxSpeed = Num(R.MaxSpeed, 40, 0.1, 2000),
        speedCurve = Num(R.SpeedCurve, 1.4, 0.1, 8),
        damageScaleMin = Num(R.DamageScaleMin, 0.35, 0, 10),
        damageScaleMax = Num(R.DamageScaleMax, 1.0, 0, 10),
        critCharge = Num(R.CritCharge, 0.95, 0, 1),
        knockbackScaleMin = Num(R.KnockbackScaleMin, 0.5, 0, 10),
        knockbackScaleMax = Num(R.KnockbackScaleMax, 1.0, 0, 10),
        cooldown = Num(R.Cooldown, 0.35, 0, 60),
        stages = {
            Num(R.Stage0, 0.20, 0, 1),
            Num(R.Stage1, 0.55, 0, 1),
            Num(R.Stage2, 0.90, 0, 1),
        },
        spread = Num(R.Spread, 0.02, 0, 1.5),
    })
-- 弩：固定伤害箭矢（不随蓄力缩放，原版弩箭 6 点）+ 弩武器条目
    local cb = (type(R) == "table" and type(R.Crossbow) == "table") and R.Crossbow or {}
    D.RegisterArrow("crossbow_arrow", {
        texture = "arrow.png",
        length = Num(R.ProjectileLength, 0.85, 0.05, 8),
        damage = Num(cb.ArrowDamage, 6, 1, 1000),
        knockback = Num(R.Knockback, 4, 0, 1000),
        gravity = Num(R.Gravity, 10, -70, 70),
        drag = Num(R.Drag, 0.3, 0, 20),
        life = Num(R.Life, 8, 0.05, 600),
        hitRadius = Num(R.HitRadius, 0.18, 0.01, 8),
-- 弩箭不暴击：critScale 固定 1
        critScale = 1,
    })
    D.RegisterWeapon("crossbow", {
        arrow = "crossbow_arrow",
        chargeTime = Num(cb.ChargeTime, 1.25, 0.05, 60),
        minCharge = 1,
        minSpeed = Num(cb.ArrowSpeed, 31.5, 0.1, 2000),
        maxSpeed = Num(cb.ArrowSpeed, 31.5, 0.1, 2000),
        speedCurve = 1,
        damageScaleMin = 1,
        damageScaleMax = 1,
        critCharge = 2,
        knockbackScaleMin = Num(R.KnockbackScaleMin, 0.5, 0, 10),
        knockbackScaleMax = Num(R.KnockbackScaleMax, 1.0, 0, 10),
        cooldown = Num(cb.ReloadDelay, 0.2, 0, 60),
        stages = { 0.2, 0.55, 0.9 },
        spread = 0,
    })
end
D.RegisterDefaults()
