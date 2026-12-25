-- settings：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
-- player/vitals.lua —— 玩家三属性：生命值 / 饱食度 / 护甲值
MCFPlayers = MCFPlayers or {}
__MCF_SCOPE.P = MCFPlayers
__MCF_SCOPE.V = {}
__MCF_SCOPE.P.Vitals = __MCF_SCOPE.V
__MCF_SCOPE.FPS = 25
-- 默认参数（config.lua 的 Settings.Vitals 可以逐项覆盖）
__MCF_SCOPE.DEFAULTS = {
    enabled = true,
-- 三条属性上限；生命 / 饱食度按原版 20 点（10 颗心 / 10 个鸡腿）
    healthMax = 20,
    hungerMax = 20,
-- 护甲值上限（20 = 全身满护甲；只用于 HUD 条显示，减伤由原版公式自带 80% 封顶）
    armorMax = 20,
-- armorScale 已退役：减伤改为原版三段管线（V.VanillaDamage），
-- 25 这个常数已内嵌在原版公式里。字段保留只为不崩老配置，不再参与计算。
    armorScale = 25,
-- 每掉 1 点饱食度要多少物理帧（25 帧 = 1 秒）；默认 24 秒掉 1 点
    hungerDrainFrames = 600,
-- 每次掉点累积的疲劳（原版 exhaustion 阈值 = 4）
    exhaustionPerDrain = 4.0,
    saturationMax = 20,
    spawnSaturation = 5.0,
-- 饱食度高于这个值才会自然回血（慢速回血线，和原版 18 一致）
    regenHungerMin = 18,
    regenFrames = 100,
    regenFastFrames = 12,
    regenAmount = 1,
    regenExhaustion = 6.0,
-- 挨打后多少帧内不触发自然回血
    regenHitPauseFrames = 50,
-- 旧字段：只为兼容老配置保留，新逻辑不再使用
    regenHungerCost = 1,
-- 饱食度为 0 时：每这么多帧扣 starveDamage 点血（原版 4 秒 1 点）
    starveFrames = 100,
    starveDamage = 1,
-- 死亡后过这么多帧自动复活（原地满血、半饱）
    respawnFrames = 125,
    respawnSeconds = 300,
    respawnHungerRatio = 0.5,
    autoRevive = true,
-- 复活快捷键（要同时按住 Ctrl）；实际按键在 script.lua 的 OnKey 里判
    reviveKey = "b",
    deathDropAll = true,
-- 死亡掉落档位（开局投票决定）："all" 全掉 / "half" 掉一半 / "none" 一件不掉
    deathDropMode = "all",
    voidMarginCells = 2.0,
-- 触底虚空带（格）：落点距地图底边不足该格数 = 掉出地图，按虚空死亡结算
-- （来源 "void"，不消耗不死图腾）。0.5 只覆盖虚拟地板触底，不会误伤
-- 站在真实方块上的人（整格方块表面距底边 ≥1 格）。
    voidTouchCells = 0.5,
    knockbackSpeed = 6.0,
    knockbackPerDamage = 0.45,
-- 击退时向上弹起的高度（格）；0 = 纯水平推
    knockbackLift = 0.35,
-- 击退水平的衰减倍率（每秒衰减多少倍）；越大停得越快
    knockbackDamping = 7.0,
-- 玩家攻击击退倍率：近战 / 横扫 / 长矛 / 箭矢命中的击退初速度整链乘它；
-- 爆炸、击退棒、环境来源不受影响。
-- 需求 2026-11-23：在原 0.5 基础上击退力度 +3%（0.5 × 1.03 = 0.515）。
    knockbackPlayerScale = 0.515,
-- 爆炸击退增强（原口径下爆炸比近战一半还弱）：
-- 爆炸来源（source = "explosion"）的击退速度 = 整条速度链一起乘这个倍率：
-- (knockbackSpeed + knockbackPerDamage × 伤害) × scale，
-- 基础速度也放大，小伤害的火焰弹同样有实质击退。
-- TNT 爆心 (6 + 0.45×30) × 4 = 78 格/秒（位移 ~11 格），近战只有 ~9。
    knockbackScaleExplosion = 4.0,
-- 爆炸额外向上抬升（格）：叠加在 knockbackLift 上，把人炸上天而非只平推
    knockbackExplosionLift = 1.5,
-- ★ 爆炸抬升随伤害的增量（格 / 点）：击退方向改成 360° 径向后，竖直分量走的是
-- 抬升通道 —— 固定 1.85 格对 TNT 太小（扔在脚底只跳 1.85 格，位移远小于
-- 水平的 ~11 格，手感"弹不起来"）。现在抬升 = knockbackLift
-- + knockbackExplosionLift + liftPerDamage × 伤害，随爆炸强度一起长：
-- TNT 爆心 1.85 + 0.25×30 ≈ 9.4 格（与水平位移同量级），火焰弹 ≈ 2.9 格。
    knockbackExplosionLiftPerDamage = 0.25,
-- 爆炸向上额外加成（约 2 倍向上的力）：击退方向朝上时抬升再乘
-- 这个倍数 —— 脚下 / 斜下方的爆炸弹得更高；爆心在头顶的往下砸不加成。
-- 注意它乘的是"弹起高度"：×2 = 弹跳高度 ×2、离地初速 ×√2 ≈ 1.41。
    knockbackExplosionUpScale = 2.0,
-- 钓鱼竿拉拽（source = "rod"，scripts/fishing_rod.lua 发出）：
-- 拉拽总位移（格）；力分配（80% 向上 / 20% 朝施法者）在拉拽包方向里编码，
-- 本端只拆通道：竖直抬升 = upShare × D，水平速度 = knockbackDamping × D。
    rodPullDistance = 2.5,
    suffocateFrames = 20,
    suffocateDamage = 1,
-- 岩浆灼烧：泡在岩浆格里每 lavaBurnFrames 帧掉 lavaBurnDamage 点血
-- （0 = 关；检测由 Control.DetectLiquid 的 actor.inLava 驱动）
-- ★ 用户反馈 m00003「着火 BUFF 扣血过快」，这里跟着一起松了：
-- 曾是 10 帧 4 点（≈10 点/秒），再叠着火 BUFF 的 2 点/秒 → 满血 20 点 1.7 秒就死。
-- [Codex 2026-11-20] 岩浆接触伤害独立于燃烧伤害。
    lavaBurnFrames = 25,
    lavaBurnDamage = 2,
-- 岩浆块灼烧：站在 magma_block 上每 magmaBurnFrames 帧掉 magmaBurnDamage 点血
-- （0 = 关；由 03_revive 的 TrackMagma 按"脚底那一格"判，不靠液体探测 ——
--  岩浆块是固体方块，DetectLiquid 认不出来，这就是"站岩浆块不掉血"的原因）。
-- 原版是每 0.5 秒 1 点；这里 10 帧（≈0.5 秒 @20fps）掉 1 点，贴近原版。
    magmaBurnFrames = 10,
    magmaBurnDamage = 1,
-- [Codex 2026-11-21] 岩浆和其他来源分别指定点燃持续时间；燃烧统一 5 秒、每秒 1 点。
    fireSeconds = 5.0,
    lavaFireSeconds = 5.0,
    fireDamagePerSecond = 1.0,
-- 水中窒息（氧气条）。
-- [Codex 2026-11-20] 10 个气泡共表示 15 秒氧气。
-- 气尽后每 drownSeconds 秒掉 drownDamage 点血；头一露出水面立刻回满。
-- 时间是"秒"，与帧率无关，由 GetRealTime 推进。
-- 氧气按帧节拍扣：头在水下每 airDrainFrames 物理帧减一次，一步扣
-- airDrainFrames/FPS 秒（25 帧 = 1 秒）。
    airSeconds = 15.0,
    airDrainFrames = 25,
    drownSeconds = 1.0,
    drownDamage = 2,
-- 摔伤：照原版按「落差格数」结算，不看落地速度
-- 伤害 = ceil((落差 - fallDamageGrace) * fallDamagePerCell * fallDamageMultiplier)
-- 落差 = 离地点高度 - 落地点脚底高度（只算比离地点更低的部分）
    fallDamageGrace = 3.0,
-- 超出免伤后每 1 格落差掉多少点血（2 点 = 1 颗心）
    fallDamagePerCell = 1.0,
-- 总倍率（原版的 fall_damage_multiplier）
    fallDamageMultiplier = 1.0,
-- 摔伤照原版吃护甲点数减免（原版盔甲确实减摔伤，抗性 / EPF 照常生效）
    fallDamageIgnoreArmor = false,
-- 近战：攻击距离（格）/ 攻击冷却（物理帧）/ 空手伤害
    attackReachCells = 3.0,
    attackCooldownFrames = 14,
-- 挥砍动作总时长（秒）：动画经 ANIM_SWING_SPEED 加速后自然时长
-- 约 0.40s，这里多留收尾定格。ActorMT:Swing 用它做动画限频：
-- 上一刀没挥完时不再触发新挥砍（防连发/连点导致动画抽搐）。
    attackSwingSeconds = 0.40,
    earlyAttackWindow = 0.80,
    critEnabled = true,
    critMultiplier = 1.5,
    critMinCharge = 0.30,
    heavyChargeThreshold = 0.90,
    debugAttack = false,
    fistDamage = 1,
    swordDamageScale = 0.55,
    toolDamageByTier = { 2, 3, 4, 2, 5, 6 },
    axeDamageByTier = { 4, 4, 5, 4, 5, 5 },
    attackSpeed = {
        base = 4.0,
        fist = 4.0,
        sword = 1.2,
        pickaxe = 1.2,
        shovel = 1.0,
-- 锄头：原版 hoe 的攻速修正 -3.0，基础 4.0 → 1.0 次/秒。
-- 它在 WeaponKind 里被算成 "sword"（任何 weapon+damage 的物品都走剑那条），
-- 所以真正生效的是 sword 那一档；这里留一份同值，将来把 hoe 单列出来时直接可用。
        hoe = 1.0,
-- 弓：不走"近战攻速/冷却"这条链，拉弓节奏完全由
-- config/ranged.lua 的 ChargeTime + Cooldown 管。
-- 这里给一个低速值只是为了让意外的 AttackCooldown 调用不会算出 6 帧
-- （缺失时回退 base = 4.0 会让"拉弓瞬间冷却结束"）。
        bow = 0.5,
        axeByTier = { 0.60, 0.60, 0.68, 0.75, 0.75, 0.75 },
    },
    chargeDamageMin = 0.2,
    chargeDamagePower = 2.0,
    toolDamageBase = 1,
    toolDamagePerTier = 1,
    friendlyFire = false,
    sweepEnabled = true,
    sweepMinPlayers = 1,
    sweepChance = 1.0,
    sweepRadiusCells = 1.5,
    sweepMinScale = 0.40,
-- 横扫纵向容差（格）：与主目标高度差超过它的目标不被扫到，避免扫穿楼层
    sweepHeightCells = 1.0,
    eatSeconds = 1.6,
    testDummyEnabled = true,
-- 击退棒（物品定义里写了 knockbackCells 的武器都走这一段）：
-- speedCells = 击退初速度（格/秒）；位移 ≈ speedCells / knockbackDamping
-- liftCells  = 命中瞬间向上抛的高度（格）；0 = 纯水平推
-- ★ 必须在这张 DEFAULTS 里有一份：ApplySettings 的合并循环只遍历 DEFAULTS
-- 的键，没有默认值就等于"读不到配置"（旧代码就是这么静默失效的）。
-- 真源仍然是 config/vitals.lua 的 VT.knockbackStick，这里只是兜底。
-- 数值 = 21 / 7 = 3 格水平位移（用户需求：「击退棒最多只能击退三格」）。
-- maxCells = 硬上限（格）：位移 ≈ speedCells / knockbackDamping，所以只要
-- 保证 speedCells ≤ maxCells × knockbackDamping，实际距离就绝不会超过它。
-- 这条上限在 02_survival 的 V.OnHit 里强制执行，改 speedCells / 阻尼都越不过去。
    knockbackStick = {
        speedCells = 21,
        liftCells = 0.4,
        knockbackDamping = 7,
        maxCells = 3,
    },
-- 食物附带的状态效果（伤害吸收 / 再生 / 抗性 / 抗火）：物品名 -> 参数表
-- 结构见 config/vitals.lua 的 VT.foodEffects
    foodEffects = {},
-- 不死图腾（致命伤害免死）：配置真源在 config/vitals.lua 的 VT.totem。
-- 合并循环只处理非表值，所以这里放一份同结构默认表，下面单独逐项合并与夹紧。
    totem = {
        enabled = true,
        hpRatio = 0,
        heal = 1,
        absorbLevel = 2,
        absorbSeconds = 5,
        regenLevel = 2,
        regenSeconds = 5,
        resistLevel = 1,
        resistSeconds = 5,
        fireResistSeconds = 5,
        durationSeconds = 5,
    },
-- 伤害吸收：每级 4 点（原版 2 颗心），最高等级夹紧
    absorbPerLevel = 4,
    absorbMaxLevel = 8,
}
__MCF_SCOPE.V.settings = __MCF_SCOPE.DEFAULTS
function __MCF_SCOPE.Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
function __MCF_SCOPE.SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Vitals] " .. tostring(msg))
    end
end
-- 高频战斗流水（落空/挤压/掉落物判定）专用：只写 log.txt 不刷控制台
function __MCF_SCOPE.SubLogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Vitals] " .. tostring(msg))
    else
        __MCF_SCOPE.SubLog(msg)
    end
end
-- 进食蓄力帧数：eatSeconds（秒）× FPS
function __MCF_SCOPE.V.EatHoldFrames(settings)
    local s = settings or __MCF_SCOPE.V.settings or __MCF_SCOPE.DEFAULTS
    local seconds = tonumber(s.eatSeconds) or 1.6
    if seconds < 0.05 then seconds = 0.05 end
    if seconds > 10 then seconds = 10 end
    local frames = math.floor(seconds * __MCF_SCOPE.FPS + 0.5)
    if frames < 1 then frames = 1 end
    return frames
end
-- 把 config.lua 的 Settings.Vitals 合并进设置表。
function __MCF_SCOPE.V.ApplySettings(cfg)
    local s = {}
    for k, v in pairs(__MCF_SCOPE.DEFAULTS) do s[k] = v end
    if type(cfg) == "table" then
        for k, v in pairs(__MCF_SCOPE.DEFAULTS) do
            local raw = cfg[k]
            if type(v) == "boolean" then
                if type(raw) == "boolean" then s[k] = raw end
            elseif type(v) ~= "table" then
                s[k] = __MCF_SCOPE.Num(raw, v, 0, 1000000)
            end
        end
    end
-- 上限至少 1，否则满血判定会一直成立
    if s.healthMax < 1 then s.healthMax = 1 end
    if s.hungerMax < 1 then s.hungerMax = 1 end
    if s.armorMax < 1 then s.armorMax = 1 end
    if s.armorScale < 1 then s.armorScale = 1 end
-- 复活键是字符串，不能过 Num：单独取，并统一转小写
    if type(cfg) == "table" and type(cfg.reviveKey) == "string"
        and #cfg.reviveKey > 0 then
        s.reviveKey = string.lower(cfg.reviveKey)
    end
-- 死亡掉落档位是字符串（"all"/"half"/"none"），不能过 Num：单独取
    if type(s.deathDropMode) ~= "string" then s.deathDropMode = "all" end
    if type(cfg) == "table" and type(cfg.deathDropMode) == "string" then
        s.deathDropMode = string.lower(cfg.deathDropMode)
    end
    s.voidMarginCells = math.max(0, tonumber(s.voidMarginCells) or 0)
    s.knockbackSpeed = math.max(0, tonumber(s.knockbackSpeed) or 0)
    s.knockbackPerDamage = math.max(0, tonumber(s.knockbackPerDamage) or 0)
    s.knockbackLift = math.max(0, tonumber(s.knockbackLift) or 0)
    s.knockbackDamping = math.max(0.5, tonumber(s.knockbackDamping) or 7)
-- 玩家攻击击退倍率夹在 0..1：只允许削弱，不允许放大到超过原版
    s.knockbackPlayerScale = math.max(0, math.min(1, tonumber(s.knockbackPlayerScale) or 0.6))
    s.knockbackScaleExplosion = math.max(0, tonumber(s.knockbackScaleExplosion) or 0)
    s.knockbackExplosionLift = math.max(0, tonumber(s.knockbackExplosionLift) or 0)
    s.knockbackExplosionLiftPerDamage = math.max(0, tonumber(s.knockbackExplosionLiftPerDamage) or 0)
    s.knockbackExplosionUpScale = math.max(1, tonumber(s.knockbackExplosionUpScale) or 2)
    s.rodPullDistance = math.max(0, tonumber(s.rodPullDistance) or 2.5)
-- 击退棒（推人类武器）：速度至少 1 格/秒、抬升不能为负
-- ★ 必须显式从 cfg 逐项取 —— 上面那个合并循环只遍历 DEFAULTS 的键，
-- 而 knockbackStick 是嵌套表（内外层都要合并），只能单独处理。
-- 旧代码直接信 s.knockbackStick：DEFAULTS 里没有这个键、cfg 也不会被读，
-- 到这一行永远是 nil → 每次都新建空表 → 只剩 or 兜底，
-- config/vitals.lua 里写的那一份 knockbackStick 完全无效。
    local rawStick = (type(cfg) == "table" and type(cfg.knockbackStick) == "table")
        and cfg.knockbackStick or nil
    local defStick = __MCF_SCOPE.DEFAULTS.knockbackStick or {}
    s.knockbackStick = {
        speedCells = __MCF_SCOPE.Num(rawStick and rawStick.speedCells,
            __MCF_SCOPE.Num(defStick.speedCells, 21, 1, 100000), 1, 100000),
        liftCells = __MCF_SCOPE.Num(rawStick and rawStick.liftCells,
            __MCF_SCOPE.Num(defStick.liftCells, 0.4, 0, 1000), 0, 1000),
        knockbackDamping = __MCF_SCOPE.Num(rawStick and rawStick.knockbackDamping,
            __MCF_SCOPE.Num(defStick.knockbackDamping, 7, 0.5, 1000), 0.5, 1000),
-- 位移硬上限（格）：0 = 不限制。默认 3（用户需求），见 DEFAULTS 里的说明。
        maxCells = __MCF_SCOPE.Num(rawStick and rawStick.maxCells,
            __MCF_SCOPE.Num(defStick.maxCells, 3, 0, 1000), 0, 1000),
    }
-- 食物附带效果（金苹果 / 附魔金苹果）：只认表里的物品名，逐项夹紧
    s.absorbPerLevel = math.max(1, __MCF_SCOPE.Num(s.absorbPerLevel, 4, 1, 100))
    s.absorbMaxLevel = math.max(1, math.floor(__MCF_SCOPE.Num(s.absorbMaxLevel, 8, 1, 32)))
    local rawFood = (type(cfg) == "table" and type(cfg.foodEffects) == "table")
        and cfg.foodEffects or nil
    local outFood = {}
    if rawFood ~= nil then
        for itemName, spec in pairs(rawFood) do
            if type(itemName) == "string" and itemName ~= "" and type(spec) == "table" then
                outFood[itemName] = {
                    absorbLevel = math.floor(__MCF_SCOPE.Num(spec.absorbLevel, 0, 0, s.absorbMaxLevel)),
                    absorbSeconds = __MCF_SCOPE.Num(spec.absorbSeconds, 0, 0, 3600),
                    regenLevel = math.floor(__MCF_SCOPE.Num(spec.regenLevel, 0, 0, 4)),
                    regenSeconds = __MCF_SCOPE.Num(spec.regenSeconds, 0, 0, 3600),
                    resistLevel = math.floor(__MCF_SCOPE.Num(spec.resistLevel, 0, 0, 4)),
                    resistSeconds = __MCF_SCOPE.Num(spec.resistSeconds, 0, 0, 3600),
                    fireResistSeconds = __MCF_SCOPE.Num(spec.fireResistSeconds, 0, 0, 3600),
                }
            end
        end
    end
    s.foodEffects = outFood
-- 不死图腾：嵌套表，合并循环读不到，显式逐项合并并夹紧
-- enabled 缺省 true；只有配置里显式写 false（或默认表写 false）才会关闭
    local rawTotem = (type(cfg) == "table" and type(cfg.totem) == "table")
        and cfg.totem or nil
    local defTotem = __MCF_SCOPE.DEFAULTS.totem or {}
    local outTotem = { enabled = true }
    if type(rawTotem) == "table" and type(rawTotem.enabled) == "boolean" then
        outTotem.enabled = rawTotem.enabled
    end
    if defTotem.enabled == false then outTotem.enabled = false end
    outTotem.hpRatio = math.max(0, math.min(1,
        __MCF_SCOPE.Num(rawTotem and rawTotem.hpRatio, defTotem.hpRatio or 0, 0, 1)))
    outTotem.heal = math.floor(__MCF_SCOPE.Num(rawTotem and rawTotem.heal,
        defTotem.heal or 1, 0, 1000))
    outTotem.absorbLevel = math.floor(__MCF_SCOPE.Num(rawTotem and rawTotem.absorbLevel,
        defTotem.absorbLevel or 0, 0, s.absorbMaxLevel))
    outTotem.absorbSeconds = __MCF_SCOPE.Num(rawTotem and rawTotem.absorbSeconds,
        defTotem.absorbSeconds or 0, 0, 3600)
    outTotem.regenLevel = math.floor(__MCF_SCOPE.Num(rawTotem and rawTotem.regenLevel,
        defTotem.regenLevel or 0, 0, 4))
    outTotem.regenSeconds = __MCF_SCOPE.Num(rawTotem and rawTotem.regenSeconds,
        defTotem.regenSeconds or 0, 0, 3600)
    outTotem.resistLevel = math.floor(__MCF_SCOPE.Num(rawTotem and rawTotem.resistLevel,
        defTotem.resistLevel or 0, 0, 4))
    outTotem.resistSeconds = __MCF_SCOPE.Num(rawTotem and rawTotem.resistSeconds,
        defTotem.resistSeconds or 0, 0, 3600)
    outTotem.fireResistSeconds = __MCF_SCOPE.Num(rawTotem and rawTotem.fireResistSeconds,
        defTotem.fireResistSeconds or 0, 0, 3600)
    outTotem.durationSeconds = __MCF_SCOPE.Num(rawTotem and rawTotem.durationSeconds,
        defTotem.durationSeconds or 0, 0, 3600)
    s.totem = outTotem
    if s.hungerDrainFrames < 1 then s.hungerDrainFrames = 1 end
    if s.regenFrames < 1 then s.regenFrames = 1 end
    if s.regenFastFrames < 1 then s.regenFastFrames = 1 end
    if s.starveFrames < 1 then s.starveFrames = 1 end
-- 饱和度 / 疲劳：都不能为负；饱和度上限至少 1，初始值夹在 0..上限
    s.exhaustionPerDrain = math.max(0.01, tonumber(s.exhaustionPerDrain) or 4)
    s.saturationMax = math.max(1, tonumber(s.saturationMax) or 20)
    s.spawnSaturation = math.max(0, math.min(s.saturationMax, tonumber(s.spawnSaturation) or 5))
    s.regenExhaustion = math.max(0, tonumber(s.regenExhaustion) or 6)
    s.regenHitPauseFrames = math.max(0, tonumber(s.regenHitPauseFrames) or 50)
-- 复活等待时间：respawnSeconds 是真源（外部模组改的就是它），
-- 帧号由秒数现算，保证"改秒数"和"改帧数"不会互相打架。
    __MCF_SCOPE.V.respawnSeconds = math.max(0, tonumber(s.respawnSeconds) or 300)
    s.respawnSeconds = __MCF_SCOPE.V.respawnSeconds
    s.respawnFrames = math.max(1, math.floor(__MCF_SCOPE.V.respawnSeconds * __MCF_SCOPE.FPS))
    if s.respawnFrames < 1 then s.respawnFrames = 1 end
-- 挤压：节拍至少 1 帧，伤害至少 0（0 = 只掉血不掉，等于关掉）
    if s.suffocateFrames < 1 then s.suffocateFrames = 1 end
    if s.suffocateDamage < 0 then s.suffocateDamage = 0 end
-- 氧气条参数下限（秒 / 帧 / 秒 / 点）
    -- [Codex 2026-11-20] Keep the fallback consistent with the default.
    s.airSeconds = math.max(0.5, math.min(600, tonumber(s.airSeconds) or 15.0))
    s.airDrainFrames = math.max(1, math.floor(tonumber(s.airDrainFrames) or 25))
    s.drownSeconds = math.max(0.05, math.min(60, tonumber(s.drownSeconds) or 1.0))
    s.drownDamage = math.max(0, tonumber(s.drownDamage) or 2)
-- 着火 BUFF：至少 0.5 秒、最多 120 秒
    s.fireSeconds = math.max(0.5, math.min(120, tonumber(s.fireSeconds) or 5.0))
    -- [Codex 2026-11-20] Keep lava ignition duration configurable.
    s.lavaFireSeconds = math.max(0.5, math.min(120, tonumber(s.lavaFireSeconds) or 5.0))
-- 着火 BUFF 秒伤：0 = 只着火不掉血（纯视觉），上限 20 点/秒（2 秒烧光满血）
    s.fireDamagePerSecond = math.max(0, math.min(20, tonumber(s.fireDamagePerSecond) or 1.0))
-- 岩浆灼烧：节拍至少 1 帧、伤害不能为负
    if s.lavaBurnFrames < 1 then s.lavaBurnFrames = 1 end
    if s.lavaBurnDamage < 0 then s.lavaBurnDamage = 0 end
-- 摔伤参数不能是负数：负免伤会让平地走路都扣血
    if s.fallDamageGrace < 0 then s.fallDamageGrace = 0 end
    if s.fallDamagePerCell < 0 then s.fallDamagePerCell = 0 end
    if s.fallDamageMultiplier < 0 then s.fallDamageMultiplier = 0 end
    if s.attackCooldownFrames < 1 then s.attackCooldownFrames = 1 end
-- 进食蓄力：至少 0.05 秒（1 帧），最多 10 秒
    s.eatSeconds = math.max(0.05, math.min(10, tonumber(s.eatSeconds) or 1.6))
    s.eatCooldownFrames = __MCF_SCOPE.V.EatHoldFrames(s)
-- 工具近战：两个系数都不能为负（0 = 工具不参与攻击）
    s.toolDamageBase = math.max(0, tonumber(s.toolDamageBase) or 0)
    s.toolDamagePerTier = math.max(0, tonumber(s.toolDamagePerTier) or 0)
    local function CopyTierTable(raw, fallback)
        local out = {}
        for i = 1, #fallback do out[i] = fallback[i] end
        if type(raw) == "table" then
            for i = 1, #fallback do
                local n = __MCF_SCOPE.Num(raw[i], out[i], 0, 1000)
                out[i] = math.floor(n + 0.5)
            end
        end
        return out
    end
    s.toolDamageByTier = CopyTierTable(cfg and cfg.toolDamageByTier, __MCF_SCOPE.DEFAULTS.toolDamageByTier)
    s.axeDamageByTier = CopyTierTable(cfg and cfg.axeDamageByTier, __MCF_SCOPE.DEFAULTS.axeDamageByTier)
    do
        local rawAs = (type(cfg) == "table") and cfg.attackSpeed or nil
        local defAs = __MCF_SCOPE.DEFAULTS.attackSpeed
        local outAs = {}
        outAs.base = __MCF_SCOPE.Num(rawAs and rawAs.base, defAs.base, 0.1, 10)
        local plain = { "fist", "sword", "pickaxe", "shovel", "hoe" }
        for i = 1, #plain do
            local key = plain[i]
            outAs[key] = __MCF_SCOPE.Num(rawAs and rawAs[key], defAs[key], 0.1, 10)
        end
        outAs.axeByTier = {}
        for i = 1, #defAs.axeByTier do
            local rawTier = (type(rawAs) == "table" and type(rawAs.axeByTier) == "table")
                and rawAs.axeByTier[i] or nil
            outAs.axeByTier[i] = __MCF_SCOPE.Num(rawTier, defAs.axeByTier[i], 0.1, 10)
        end
        s.attackSpeed = outAs
    end
-- 蓄力伤害曲线：最低倍率 0..1，指数 1..4
    s.chargeDamageMin = math.max(0, math.min(1, tonumber(s.chargeDamageMin) or 0.2))
    s.chargeDamagePower = math.max(1, math.min(4, tonumber(s.chargeDamagePower) or 2))
-- 近战手感 / 暴击 / 斧头：全部夹到安全范围
    s.swordDamageScale = math.max(0.1, tonumber(s.swordDamageScale) or 0.55)
    s.critMultiplier = math.max(1.0, tonumber(s.critMultiplier) or 1.5)
    s.critMinCharge = math.max(0, math.min(1, tonumber(s.critMinCharge) or 0.30))
    s.earlyAttackWindow = math.max(0.1, math.min(1, tonumber(s.earlyAttackWindow) or 0.80))
    s.heavyChargeThreshold = math.max(0, math.min(1, tonumber(s.heavyChargeThreshold) or 0.90))
-- 横扫：概率 / 最低伤害比例夹在 0..1；人数阈值至少 1
    s.sweepChance = math.max(0, math.min(1, tonumber(s.sweepChance) or 1.0))
    s.sweepMinScale = math.max(0, math.min(1, tonumber(s.sweepMinScale) or 0))
    s.sweepMinPlayers = math.max(1, math.floor(tonumber(s.sweepMinPlayers) or 1))
    s.sweepRadiusCells = math.max(0, tonumber(s.sweepRadiusCells) or 1.5)
-- 横扫纵向容差（格）：不能为负
    s.sweepHeightCells = math.max(0, tonumber(s.sweepHeightCells) or 1.0)
    __MCF_SCOPE.V.settings = s
    __MCF_SCOPE.V.settingsDirty = true
-- 把 fireDamagePerSecond / fireSeconds 灌进 BUFF 注册表。
-- 装载顺序是 vitals(31) -> buffs(33) -> 本函数(第 229 行由 players/script/01_settings 调)，
-- 所以这里调的时候 MCFPlayers.Buffs 一般已经有了；没有就等 buffs 自己注册时读默认值。
    local P = __MCF_SCOPE.P
    if type(P) == "table" and type(P.Buffs) == "table"
        and type(P.Buffs.SyncFromSettings) == "function" then
        MCF_Invoke(P.Buffs.SyncFromSettings)
    end
end
-- 取某件食物的附带效果参数（没有返回 nil）；V.OnEat 用它结算金苹果
function __MCF_SCOPE.V.FoodEffect(item)
    if type(item) ~= "string" then return nil end
    local effects = __MCF_SCOPE.V.settings.foodEffects
    if type(effects) ~= "table" then return nil end
    return effects[item]
end
-- 复活等待时间（对外接口）
function __MCF_SCOPE.V.SetRespawnSeconds(seconds)  -- 改时间从下一次死亡开始生效（避免把正在等的人一下子拉起来）。
    local sec = tonumber(seconds)
    if sec == nil or sec ~= sec then return nil end
    if sec < 0 then sec = 0 end
    if sec > 86400 then sec = 86400 end
    __MCF_SCOPE.V.respawnSeconds = sec
    local s = __MCF_SCOPE.V.settings
    if type(s) == "table" then
        s.respawnSeconds = sec
        s.respawnFrames = math.max(1, math.floor(sec * __MCF_SCOPE.FPS))
        __MCF_SCOPE.V.settingsDirty = true
    end
    return sec
end
-- 读当前复活等待时间（秒）
function __MCF_SCOPE.V.RespawnSeconds()
    local s = __MCF_SCOPE.V.settings
    if type(s) == "table" and tonumber(s.respawnSeconds) ~= nil then
        return tonumber(s.respawnSeconds)
    end
    return tonumber(__MCF_SCOPE.V.respawnSeconds) or 300
end
-- 死亡掉落档位（对外接口）：开局投票结算后由 _MCF 的死亡掉落投票推过来。
-- "all" = 全部掉落（旧行为）/ "half" = 每格掉落一半（向下取整，单件不掉）/
-- "none" = 一件都不掉（背包原样保留）/
-- "clear" = **清空背包且不产生任何掉落物**（起床战争的模式硬规则，不投票）。
function __MCF_SCOPE.V.SetDeathDropMode(mode)  -- 改档位立即生效（下一次死亡按新档位处理）
    local text = tostring(mode or ""):lower()
    if text ~= "all" and text ~= "half" and text ~= "none" and text ~= "clear" then
        return nil
    end
    local s = __MCF_SCOPE.V.settings
    if type(s) == "table" then
        s.deathDropMode = text
        -- 老字段跟着走：还有别的代码在用 deathDropAll 判断"死亡时要不要清手持缓存"
        s.deathDropAll = (text ~= "none")
        __MCF_SCOPE.V.settingsDirty = true
    end
    return text
end
-- 读当前死亡掉落档位（"all"/"half"/"none"/"clear"）
-- 共同 data 里的投票结果是权威值（各端一致），设置表只是本端缓存。
function __MCF_SCOPE.V.DeathDropMode()
    local shared = type(data) == "table" and data.mcfDeathDropMode or nil
    if type(shared) == "string" then
        local text = string.lower(shared)
        if text == "all" or text == "half" or text == "none" or text == "clear" then
            return text
        end
    end
    local s = __MCF_SCOPE.V.settings
    if type(s) == "table" and type(s.deathDropMode) == "string" then
        local text = string.lower(s.deathDropMode)
        if text == "all" or text == "half" or text == "none" or text == "clear" then
            return text
        end
    end
    return "all"
end
-- 记录 / 初始化
function __MCF_SCOPE.Clampf(n, maxValue)
    n = math.floor(tonumber(n) or 0)
    if n < 0 then n = 0 end
    if n > maxValue then n = maxValue end
    return n
end
-- 疲劳 / 饱和度（原版机制：先耗饱和度，再耗饱食度）
-- 累积 amount 点疲劳；每满 exhaustionPerDrain 点消耗 1 点饱和度，
-- 饱和度为 0 时才消耗 1 点饱食度。
function __MCF_SCOPE.AddExhaustion(v, amount, s)
    local add = tonumber(amount) or 0
    if add <= 0 then return end
    local limit = tonumber(s and s.exhaustionPerDrain) or 4
    if limit < 0.01 then limit = 0.01 end
    local exh = (tonumber(v.exhaustion) or 0) + add
    local guard = 0
    while exh >= limit and guard < 64 do
        exh = exh - limit
        if (tonumber(v.saturation) or 0) > 0 then
            v.saturation = math.max(0, (tonumber(v.saturation) or 0) - 1)
        elseif (tonumber(v.hunger) or 0) > 0 then
            v.hunger = v.hunger - 1
        end
        guard = guard + 1
    end
    v.exhaustion = exh
end
function __MCF_SCOPE.V.Normalize(rec)
    if type(rec) ~= "table" then return nil end
    local s = __MCF_SCOPE.V.settings
    local v = rec.vitals
    if type(v) ~= "table" then
        v = {}
        rec.vitals = v
    end
    if tonumber(v.hpMax) ~= s.healthMax then v.hpMax = s.healthMax end
    if tonumber(v.hungerMax) ~= s.hungerMax then v.hungerMax = s.hungerMax end
    if tonumber(v.armorMax) ~= s.armorMax then v.armorMax = s.armorMax end
    if v.hp == nil then v.hp = v.hpMax end
    if v.hunger == nil then v.hunger = v.hungerMax end
    v.hp = __MCF_SCOPE.Clampf(v.hp, v.hpMax)
    v.hunger = __MCF_SCOPE.Clampf(v.hunger, v.hungerMax)
-- 饱和度（隐藏缓冲层）/ 疲劳：老记录没有这两个字段，按出生值补齐
    if v.saturation == nil then v.saturation = s.spawnSaturation end
    if v.exhaustion == nil then v.exhaustion = 0 end
    v.saturation = math.max(0, math.min(s.saturationMax, tonumber(v.saturation) or 0))
    v.exhaustion = math.max(0, math.min(s.exhaustionPerDrain, tonumber(v.exhaustion) or 0))
-- 护甲快照：真实值由 worn 四格现算（Step 每帧刷新），这里只做值域夹紧
    v.armor = __MCF_SCOPE.Clampf(v.armor, v.armorMax)
    if type(v.dead) ~= "boolean" then
        v.dead = v.hp <= 0
    elseif v.dead == true and v.hp > 0 then
-- 反向僵尸态收敛：hp 已经被拉回 >0（图腾 / 外部模组直写 hp / 存档残留），
-- 但 dead 还挂着。dead=true 会同时关掉四道闸门 —— OnHit 的受击校验、
-- N.Alive 的操作资格、ApplyPacket 的药水结算、IsAlive 的背包与快捷栏 ——
-- 表现就是"人就站在那儿、血条还有一格，可右键用不了任何东西"。
-- 正常死亡路径 MarkDead 会先把 hp 置 0 再置 dead，所以这里不会误救真死的人。
        v.dead = false
    end
    v.respawnAt = __MCF_SCOPE.Clampf(v.respawnAt, 16000000)
-- 倒地帧（起床战争：判"床先拆还是先倒地"，见 02_survival 的 RespawnChanceRevoked）
    v.deathFrame = __MCF_SCOPE.Clampf(v.deathFrame, 16000000)
-- 离线死亡暂停起点：0 = 没暂停；>0 = 从这一帧起冻结倒计时
    v.respawnPausedAt = __MCF_SCOPE.Clampf(v.respawnPausedAt, 16000000)
    v.hitSeq = __MCF_SCOPE.Clampf(v.hitSeq, 16000000)
    v.eatSeq = __MCF_SCOPE.Clampf(v.eatSeq, 16000000)
    v.drainAt = __MCF_SCOPE.Clampf(v.drainAt, 16000000)
    v.regenAt = __MCF_SCOPE.Clampf(v.regenAt, 16000000)
    v.regenPauseUntil = __MCF_SCOPE.Clampf(v.regenPauseUntil, 16000000)
    v.starveAt = __MCF_SCOPE.Clampf(v.starveAt, 16000000)
-- 伤害吸收（金心）：当前值 / 上限 / 到期帧；受击先扣它再扣 hp
    local absorbCap = math.max(0, (tonumber(s.absorbPerLevel) or 4)
        * (tonumber(s.absorbMaxLevel) or 8))
    v.absorbMax = __MCF_SCOPE.Clampf(v.absorbMax, absorbCap)
    v.absorbHp = __MCF_SCOPE.Clampf(v.absorbHp, v.absorbMax)
    v.absorbUntil = __MCF_SCOPE.Clampf(v.absorbUntil, 16000000)
-- 食物附带效果：再生 / 抗性 / 抗火（全端同帧计时，见 02_survival 的 V.StepEffects）
    v.regenLevel = __MCF_SCOPE.Clampf(v.regenLevel, 4)
    v.regenUntil = __MCF_SCOPE.Clampf(v.regenUntil, 16000000)
    v.regenCarry = math.max(0, math.min(1, tonumber(v.regenCarry) or 0))
    v.resistLevel = __MCF_SCOPE.Clampf(v.resistLevel, 4)
    v.resistUntil = __MCF_SCOPE.Clampf(v.resistUntil, 16000000)
    v.fireResistUntil = __MCF_SCOPE.Clampf(v.fireResistUntil, 16000000)
-- 不死图腾：触发帧 / 累计触发次数 / "已触发"窗口（同帧门与重进一致性）
    v.totemFrame = __MCF_SCOPE.Clampf(v.totemFrame, 16000000)
    v.totemSeq = __MCF_SCOPE.Clampf(v.totemSeq, 16000000)
    v.totemUntil = __MCF_SCOPE.Clampf(v.totemUntil, 16000000)
    return v
end
-- 取某玩家 / 某人物的 vitals；找不到记录返回 nil
function __MCF_SCOPE.V.Get(actorOrId)
    if actorOrId == nil then return nil end
-- P.RawRecord：不跑 NormalizeRecord 的整表重建（热路径，见 state.lua）
    local rec = __MCF_SCOPE.P.RawRecord and __MCF_SCOPE.P.RawRecord(actorOrId) or __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) ~= "table" then return nil end
    return __MCF_SCOPE.V.Normalize(rec)
end
-- 护甲值：把 worn 四格里的护具 defense 加起来，夹到 armorMax
function __MCF_SCOPE.V.Armor(actorOrId)
    local s = __MCF_SCOPE.V.settings
    local total = 0
    local rec = __MCF_SCOPE.P.RawRecord and __MCF_SCOPE.P.RawRecord(actorOrId) or __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) == "table" and type(rec.worn) == "table" then
        if type(__MCF_SCOPE.P.ArmorOf) == "function" then
            for _, slot in ipairs(__MCF_SCOPE.P.ARMOR_SLOT_ORDER or { "head", "chest", "legs", "feet" }) do
                local item = rec.worn[slot]
                if type(item) == "string" and item ~= "" then
                    local info = __MCF_SCOPE.P.ArmorOf(item)
                    if type(info) == "table" then
                        total = total + (tonumber(info.defense) or 0)
                    end
                end
            end
        end
    end
    local bmState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
    local bmBuffs = (type(bmState) == "table" and type(bmState.bloodmoonBuffs) == "table") and bmState.bloodmoonBuffs or nil
    if bmBuffs ~= nil then total = total + (tonumber(bmBuffs.armor) or 0) end
    if total < 0 then total = 0 end
-- 不再钳到 armorMax：原版公式自带 min(20, ...) 的 80% 减免
-- 封顶，护甲点数可以超过 20（未来 buff 加点）；armorMax 只管 HUD 条显示。
    return total
end
-- 三段公式与原版 Java 完全一致（LivingEntity.getDamageAfterArmorAbsorb /
-- getDamageAfterMagicAbsorb）：
-- 1) 护甲段：减免系数 = min(20, max(护甲/5, 护甲 - 伤害/(2 + 韧性/4))) / 25
-- —— 小伤害时按 1 点护甲 = 4% 线性（armor/5/25）；大伤害穿透时
-- 韧性把 "armor - damage/(2+t/4)" 这条腿抬高：20 甲 + 12 韧性
-- （下界合金套）对任何伤害都保住 80% 封顶减免。
-- 2) 抗性段：每级 -20%，封顶 4 级（= 80%），乘法叠加在护甲段之后。
-- 3) 保护段：EPF 每点 -4%，封顶 20 点（= 80%）。EPF 语义照原版：
-- 保护 1/级；火/爆炸/弹射保护对应来源 2/级；摔落保护对摔伤 3/级；
-- 多件附魔的 EPF 相加后统一过 20 封顶。
-- 跳过护甲段的伤害来源（原版仅窒息 / 溺水 / 饥饿 / 虚空不吃护甲；
-- 摔落已改为吃护甲，见 fallDamageIgnoreArmor；抗性与 EPF 仍生效）
-- "zone" = 饥饿游戏收缩区外的持续伤害（圈外惩罚不吃护甲，和原版一样）
__MCF_SCOPE.V.ARMOR_BYPASS_SOURCES = {
    squeeze = true, drown = true, fire = true, lava = true,
    zone = true, void = true,
-- 重锤破甲：只跳过护甲段，抗性 / 保护 EPF 仍按原公式结算。
    breach = true,
-- suicide = Ctrl+K 自杀。这一下是"求死"，不是挨打：
-- 吃了护甲减免就会变成"穿齐一套护甲要按十几次才死"，
-- 所以自杀伤害跳过护甲段（抗性 / EPF 仍生效，和别的 bypass 来源一致）。
    suicide = true,
}
-- 抗性等级查询：食物效果（附魔金苹果）写入 resistLevel / resistUntil，
-- 到期后归 0；0..4 封顶在公式里做。
function __MCF_SCOPE.V.GetResistanceLevel(pid, source)  -- 抗性等级查询（默认 0；0..4 封顶在公式里做）
    local rec = __MCF_SCOPE.P.RawRecord and __MCF_SCOPE.P.RawRecord(pid) or __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" or type(rec.vitals) ~= "table" then return 0 end
    local v = rec.vitals
    local frame = (type(data) == "table" and tonumber(data.mcfFrame)) or 0
    if frame >= (tonumber(v.resistUntil) or 0) then return 0 end
    return math.max(0, math.floor(tonumber(v.resistLevel) or 0))
end
-- 抗火判定（火源伤害 / 点燃）：附魔金苹果的抗火期内免疫
function __MCF_SCOPE.V.IsFireImmune(pidOrRec)
    local rec = nil
    if type(pidOrRec) == "table" then
        rec = pidOrRec
    elseif pidOrRec ~= nil then
        rec = __MCF_SCOPE.P.RawRecord and __MCF_SCOPE.P.RawRecord(pidOrRec)
            or __MCF_SCOPE.P.Record(pidOrRec)
    end
    if type(rec) ~= "table" or type(rec.vitals) ~= "table" then return false end
    local frame = (type(data) == "table" and tonumber(data.mcfFrame)) or 0
    return frame < (tonumber(rec.vitals.fireResistUntil) or 0)
end
-- 保护 EPF 查询：按身上四件护具的附魔现算（穿脱 / 换装立即生效）。
-- 原版口径：保护 1/级（全伤害）；火焰保护 2/级（火 / 岩浆）；
-- 爆炸保护 2/级（爆炸）；弹射物保护 2/级（箭）；摔落缓冲 3/级（摔伤）。
-- 总和封顶 20，与 VanillaDamage 的 4%/点一致。
function __MCF_SCOPE.V.GetProtectionEPF(pid, source)
    local total = 0
    local src = tostring(source or "")
    local slots = __MCF_SCOPE.P.ARMOR_SLOT_ORDER or { "head", "chest", "legs", "feet" }
    local i
    for i = 1, #slots do
        local ench = __MCF_SCOPE.P.WornEnch(pid, slots[i])
        if type(ench) == "string" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Unpack) == "function" then
            ench = MCF_ENCH.Unpack(ench)
        end
        if type(ench) == "table" then
            total = total + math.max(0, math.floor(tonumber(ench.protection) or 0))
            if src == "fire" or src == "lava" or src == "magma" then
                total = total + 2 * math.max(0, math.floor(tonumber(ench.fire_protection) or 0))
            elseif src == "explosion" then
                total = total + 2 * math.max(0, math.floor(tonumber(ench.blast_protection) or 0))
            elseif src == "arrow" then
                total = total + 2 * math.max(0, math.floor(tonumber(ench.projectile_protection) or 0))
            elseif src == "fall" then
                total = total + 3 * math.max(0, math.floor(tonumber(ench.feather_falling) or 0))
            end
        end
    end
    if total < 0 then total = 0 elseif total > 20 then total = 20 end
    return total
end
-- 纯函数：原版三段管线。返回 最终伤害, 明细（各段减免系数，调试/预览用）
