-- 一（前）、三属性：生命 / 饱食度 / 护甲（player/vitals.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Vitals = MCFActors.Settings.Vitals or {}
do
    local VT = MCFActors.Settings.Vitals
    VT.respawnSeconds = 60
-- 着火 / 岩浆：点燃后进入燃烧状态，进水立刻熄灭。
-- [Codex 2026-11-21] 燃烧时长统一 5 秒（岩浆点燃同样 5 秒）、燃烧期间每秒掉 1 点。
-- fireSeconds = 其他来源点燃的持续时间；lavaFireSeconds = 岩浆点燃的持续时间。
-- lavaBurnFrames 泡在岩浆里每多少帧结算一次（25 帧 ≈ 1 秒，按 25fps 算）
-- lavaBurnDamage 每次结算掉多少点血（写 0 = 只着火不掉血；接触伤害独立于燃烧扣血）
    VT.fireSeconds = 5.0
    VT.lavaFireSeconds = 5.0
    VT.fireDamagePerSecond = 1.0
    VT.lavaBurnFrames = 25
    VT.lavaBurnDamage = 2
-- [Codex 2026-11-20] 水下总氧气 15 秒，25 物理帧结算一秒氧气。
    VT.airSeconds = 15
    VT.airDrainFrames = 25
-- 受伤泛红：受击后人物全身部件换成泛色贴图并持续这么久（秒）。
-- 表现层参数，各端在命中结算后各自触发，不参与共同状态。
    VT.hurtFlashSeconds = 0.25
-- 击退棒（物品定义里写了 knockbackCells 的武器都会走这一段）：
-- speedCells = 击退初速度（格/秒）；位移 ≈ speedCells / knockbackDamping，
--   21 / 7 = 3 格，想推得更远 / 更近就调 speedCells（保持阻尼不变时正比）。
-- liftCells = 命中瞬间向上抛的高度（格）：0 = 纯水平推，越大越"弹"。
--   ★ 随水平距离等比缩过：10 格时代是 1.2，按 3/10 缩到 0.4，
--   否则水平只推 3 格却弹起 1.2 格，比例失衡会变成"打飞"而不是"推开"。
    VT.knockbackStick = {
        speedCells = 21,
        liftCells = 0.4,
        knockbackDamping = 7,
    }
-- 玩家攻击击退倍率：近战 / 横扫 / 长矛 / 箭矢命中时，击退初速度整链乘它；
-- 爆炸、击退棒、环境来源不受影响；1_settings.lua 会夹紧在 0..1。
-- 需求 2026-11-23：在原 0.5 基础上击退力度 +3%（0.5 × 1.03 = 0.515）。
    VT.knockbackPlayerScale = 0.515
-- 横扫纵向容差（格）：与主目标高度差超过它的目标不被扫到，避免扫到明显不同楼层。
    VT.sweepHeightCells = 1.0
-- 钓鱼竿拉拽（source = "rod"）：拉拽总位移（格）。力分配（80% 向上 /
-- 20% 朝施法者）在拉拽包的方向里编码，本端只按总位移拆两个通道：
-- 竖直抬升 = upShare × D，水平速度 = knockbackDamping × D（见 02_survival）。
    VT.rodPullDistance = 2.5
-- 攻击冷却兜底（帧）：只在 attackSpeed 表缺失该武器时使用。
    VT.attackCooldownFrames = 15
    VT.earlyAttackWindow = 0.55
-- 伤害吸收（金心）：每级 4 点（原版 2 颗心），受击先扣吸收、再扣血。
-- 持续时长由食物效果表按物品单独给；这里只放通用常量。
    VT.absorbPerLevel = 4
    VT.absorbMaxLevel = 8
-- 食物附带的状态效果（V.OnEat 全端同帧结算）：
-- absorbLevel / absorbSeconds    伤害吸收等级与时长
-- regenLevel / regenSeconds      生命恢复等级（II 级 = 0.8 点/秒）与时长
-- resistLevel / resistSeconds    抗性等级（每级 -20%）与时长
-- fireResistSeconds              抗火时长（期间免疫火焰 / 岩浆伤害、不会被点燃）
    VT.foodEffects = {
        golden_apple = {
            absorbLevel = 1, absorbSeconds = 120,
            regenLevel = 2, regenSeconds = 5,
        },
        enchanted_golden_apple = {
            absorbLevel = 4, absorbSeconds = 120,
            regenLevel = 2, regenSeconds = 20,
            resistLevel = 1, resistSeconds = 300,
            fireResistSeconds = 300,
        },
    }
-- 不死图腾（致命伤害免死）：触发时只消耗 1 个，同帧多次致命不再重复消耗。
-- hpRatio = 按生命上限回血的比例；heal = 固定回血量（最终至少 1 点、不超上限）。
-- absorbLevel / absorbSeconds    伤害吸收等级与时长（每级 4 点，见 absorbPerLevel）
-- regenLevel / regenSeconds      生命恢复等级与时长
-- resistLevel / resistSeconds    抗性等级（每级 -20%）与时长
-- fireResistSeconds              抗火时长（期间免疫火焰 / 岩浆伤害、不会被点燃）
-- durationSeconds                "已触发"窗口长度（只写共同记录 v.totemUntil，供表现/排查）
    VT.totem = {
        enabled = true,
        hpRatio = 0,
        heal = 1,
        -- BUFF 持续 15 秒（需求：触发后的保护窗口从 5 秒延长到 15 秒）
        absorbLevel = 2, absorbSeconds = 15,
        regenLevel = 2, regenSeconds = 15,
        resistLevel = 1, resistSeconds = 15,
        fireResistSeconds = 15,
        durationSeconds = 15,
    }
    VT.fxOffset = {
        handLift = 1.00,
        reach = 1.15,
        sweepReach = 1.05,
        targetLift = 0.85,
        hurtLift = 1.30,
    }
    VT.toolDamageByTier = { 2, 3, 4, 2, 5, 6 }
    VT.axeDamageByTier = { 4, 4, 5, 4, 5, 5 }
    VT.attackSpeed = {
        base    = 4.0,
        fist    = 1.5,
        sword   = 1.2,
        pickaxe = 1.2,
        shovel  = 1.0,
-- 锄头：原版 1.0 次/秒。当前 WeaponKind 把"任何 weapon+damage 的物品"
-- 都算成 sword，所以实际走 sword 一档；这条留着等 hoe 单列时生效。
        hoe     = 1.0,
-- 斧按材质分档，索引 = 工具 tier：1 木 / 2 石·铜 / 3 铁 / 4 金 / 5 钻 / 6 合金
        axeByTier = { 0.60, 0.60, 0.68, 0.75, 0.75, 0.75 },
    }
-- ★ 已删除：发育保护的推离参数（protectRepelCells / protectRepelSpeed /
-- protectRepelDamping）。用户需求「发育保护删除推开的逻辑代码」——
-- 对应的 ProtectRepel 已从 scripts/player/actions_sync.lua 整体移除，
-- 这三个值不再有任何读取方。发育保护现在只剩 V.OnHit 的伤害门。
end
