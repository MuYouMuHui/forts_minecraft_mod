-- ranged/05_damage.lua —— 箭矢命中结算（伤害走护甲计算 + 击退）
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local DM = {}
__MCF_SCOPE.Damage = DM
-- 初速 -> 伤害（参考 Minecraft 的箭矢机制）
-- 原版 Minecraft 的弓（1.8 以后）：
-- · 初速 = 拉弓力度 × 3.0（拉满约 3.0 格/tick）；
-- · 伤害 = ceil(速度 × 2.0)，即"速度 × 常数"；
-- · 拉不满 → 速度低 → 伤害低，是同一条曲线。
-- 这里照同一思路：**伤害由命中瞬间的速度算**，不再另乘蓄力系数。
-- 好处：蓄力 → 初速 → 伤害是一条因果链，调一个数不会让两者脱节。
-- 公式：
-- speedCells = |vx| / cell -- 世界单位/秒 -> 格/秒
-- dmg = ArrowBaseDamage × (speedCells / RefSpeed)^DamageSpeedPower
-- RefSpeed = MaxSpeed（满蓄力初速），于是满蓄力 = ArrowBaseDamage。
local function CellSize()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    return cell
end
-- 水平速度（格/秒）：伤害与击退的驱动量
local function SpeedCells(rec)
    local vx = tonumber(rec and rec.vx) or 0
    if vx < 0 then vx = -vx end
    return vx / CellSize()
end
DM.SpeedCells = SpeedCells
-- 合速度（格/秒）：仅用于调试 / 日志
local function TotalSpeedCells(rec)
    local vx = tonumber(rec and rec.vx) or 0
    local vy = tonumber(rec and rec.vy) or 0
    return math.sqrt(vx * vx + vy * vy) / CellSize()
end
DM.TotalSpeedCells = TotalSpeedCells
function DM.DamageFor(rec, charge)
    local base = tonumber(rec and rec.damage) or 0
    local cfg = PJ.RangedCfg()
-- 参考速度：满蓄力初速（配置里的 MaxSpeed）
    local refSpeed = 26
    if cfg ~= nil then refSpeed = tonumber(cfg.MaxSpeed) or refSpeed end
    if refSpeed <= 0 then refSpeed = 26 end
-- 曲线指数：1 = 线性（照原版"速度×常数"），>1 = 低力度惩罚更重
    local power = 1.0
    if cfg ~= nil then power = tonumber(cfg.DamageSpeedPower) or power end
    if power < 0.1 then power = 0.1 end
    local speedCells = SpeedCells(rec)
    if speedCells < 0 or speedCells ~= speedCells then speedCells = 0 end
    local ratio = speedCells / refSpeed
    if ratio < 0 then ratio = 0 end
-- 上限保护：速度被外力（爆炸冲击波）加到离谱时，伤害不该无限涨
    if ratio > 1.5 then ratio = 1.5 end
    local dmg = base * (ratio ^ power)
-- 力量（power）：每级 +25%，最高 6 级 +150%。只由发射端记录携带，
-- 远端不需要参与伤害计算（命中结算走发射端权威）。
    local powerLv = math.floor(tonumber(rec and rec.power) or 0)
    if powerLv > 0 then
        if powerLv > 6 then powerLv = 6 end
        dmg = dmg * (1 + 0.25 * powerLv)
    end
-- 暴击：满蓄力（charge 仍保留在 rec 上，用于判定"是不是拉满射的"）
    local c = tonumber(charge) or 0
    if c < 0 then c = 0 end
    if c > 1 then c = 1 end
    local critCharge = 0.95
    if cfg ~= nil then critCharge = tonumber(cfg.CritCharge) or critCharge end
    local crit = c >= critCharge
    if crit then
        dmg = dmg * (tonumber(rec and rec.critScale) or 1.25)
    end
-- 取整并保证至少 1 点（与 vitals 的"至少 1 点"口径一致）
-- 血月箭矢强化：仅玩家射出的箭享受团队箭伤增益（怪物射出的箭不受影响）
    if rec == nil or rec.mobShot ~= true then
        local bmArState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table") and MCFPlayers.Internal.State or nil
        local bmArBuffs = (type(bmArState) == "table" and type(bmArState.bloodmoonBuffs) == "table") and bmArState.bloodmoonBuffs or nil
        local bmArrowDmg = bmArBuffs and tonumber(bmArBuffs.arrow_dmg) or 0
        if bmArrowDmg > 0 then dmg = dmg * (1 + math.min(5, bmArrowDmg)) end
    end
    local out = math.floor(dmg + 0.5)
    if out < 1 then out = 1 end
    return out, crit
end
function DM.KnockbackFor(rec, charge)
    local base = tonumber(rec and rec.knockback) or 0
    local cfg = PJ.RangedCfg()
    local refSpeed = 26
    if cfg ~= nil then refSpeed = tonumber(cfg.MaxSpeed) or refSpeed end
    if refSpeed <= 0 then refSpeed = 26 end
    local speedCells = SpeedCells(rec)
    local ratio = speedCells / refSpeed
    if ratio < 0 then ratio = 0 end
    if ratio > 1.5 then ratio = 1.5 end
    local v = base * ratio
-- 冲击（punch）：每级追加固定击退量，实际倍率在 V.OnHit 的玩家击退段放大。
    local punchLv = math.floor(tonumber(rec and rec.punch) or 0)
    if punchLv > 0 then
        if punchLv > 2 then punchLv = 2 end
        v = v + punchLv * 2
    end
    return math.floor(v + 0.5)
end
-- 命中玩家：发同步命中请求
local function LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return tonumber(v) or 0 end
    end
    return 0
end
local function OwnerClient(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return -1 end
    return math.floor(n / 10000)
end
-- 弓命中音效上报（★ 这里只报"在哪、撞到了什么"，不做任何播放决策）
-- 为什么在本地报就够、不需要广播：
-- 箭矢命中本身就是**各端各自重演**的（每个端都跑自己的 02_projectile /
-- 04_collision），所以每个端都在同一个位置得出同一个结论。这里报一次，
-- 各端的 sound.lua 各自播一次 —— 和 PlayHitEffect 火花特效完全同一个套路，
-- 不会重复、也不需要新的同步消息。
-- 播哪条事件、从多高发、冷却多长：全部由 _MCF/scripts/sound.lua +
-- config/sound.lua 的 C.Ranged（hit_entity / hit_terrain）决定。
-- hit_terrain 留空时会自动按撞到的方块类型取它自己的 break 撞击声。
-- 走 mcf_sound_bow（_mcf 家族的全局入口，见 script/02_world_api.lua 与
-- scripts/sound.lua 末尾的兜底定义）；拿不到它就退到 Grid.Sound 直调。
local function BowHitSound(kind, x, y, info)
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil then return 0 end
    local payload = { kind = kind, x = x, y = y }
    -- 世界的 +y 在屏幕上是朝上还是朝下，由 Physics.UpSign 说了算
    local ph = __MCF_SCOPE.Physics
    if type(ph) == "table" and type(ph.UpSign) == "function" then
        local okU, u = MCF_Invoke(ph.UpSign)
        if okU and tonumber(u) == -1 then payload.up = -1 else payload.up = 1 end
    end
    if type(info) == "table" then
        local k, v
        for k, v in pairs(info) do
            if k ~= "kind" and k ~= "x" and k ~= "y" and k ~= "up" then
                payload[k] = v
            end
        end
    end
    if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
        local ok, n = MCF_Invoke(MCF_CallScript,
            MCF_Target("_mcf"), -1, "mcf_sound_bow", { payload }, nil)
        if ok then return tonumber(n) or 0 end
    end
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.OnBowEvent) == "function" then
        local ok2, n2 = MCF_Invoke(Grid.Sound.OnBowEvent, payload)
        if ok2 then return tonumber(n2) or 0 end
    end
    return 0
end
__MCF_SCOPE.DamageBowSound = BowHitSound
-- ★ 本机表现维度闸：箭的命中表现（火花 / 插住的箭 / 命中音效）只在
-- "箭的维度 = 本机视图维度"时生成。物理在**所有端**都跑（同一支箭每个端
-- 都会得出同一次命中结论），不下闸的话，下界射的箭会在主世界机器上也
-- 拆火花、插箭、响声音 —— 表现就是"主世界凭空生成箭矢"。旧记录没有
-- dim 字段时放行（与 04_collision.SameDim 的兜底口径一致）。
local function ViewDimOk(rec)
    local dim = math.floor(tonumber(rec and rec.dim) or -1)
    if dim < 0 then return true end
    return dim == math.floor((Blocks ~= nil and Blocks.viewDim) or 0)
end
function DM.IsAuthority(rec)
    if rec == nil then return false end
--  怪物射的箭（骷髅）：只由房主端结算伤害。
--  ★ owner = -1 走的是下面"无主箭，谁算都行"的口径，多人局里每个客户端
--    都会发一次 MCF_MobHit / MCF_PlayerHit，结果就是一箭扣 N 次血
--    （N = 在线端数）。怪物箭没有"射手客户端"，房主端就是唯一权威。
    if rec.mobShot == true then return LocalClientIndex() == 0 end
    local ownerClient = OwnerClient(rec.owner)
    if ownerClient < 0 then return true end  -- 无主箭（调试生成）：谁算都行
    return ownerClient == LocalClientIndex()
end
-- 穿透（piercing）层数：每命中一个目标（玩家 / 生物）消耗一层，
-- 层数用尽后让物理层在本次命中后销毁这支箭。
-- 只处理显式写了 pierceLeft 的弩箭，避免把忠诚三叉戟的 pierce 状态一起吃掉。
-- ★ 必须玩家和生物共用这一处：以前只在 OnHitPlayer 里扣，穿透 I 的弩箭
--   可以无限穿过一整排动物（层数永不归零）。
function DM.ConsumePierce(rec)
    if rec == nil or rec.pierceLeft == nil then return end
    local left = math.floor(tonumber(rec.pierceLeft) or 0) - 1
    rec.pierceLeft = left
    if left <= 0 then rec.pierce = false end
end
function DM.OnHitPlayer(rec, hit, frame)
    if rec == nil or hit == nil then return end
    DM.ConsumePierce(rec)
-- 零伤害射弹（末影珍珠等）：完全跳过伤害/击退/火花（命中钩子在 03_physics 已接手）
    if (tonumber(rec.damage) or 0) <= 0 then return end
    local charge = tonumber(rec.charge) or 0
    local dmg, crit = DM.DamageFor(rec, charge)
    local kb = DM.KnockbackFor(rec, charge)
-- 击退方向：箭矢飞行的水平方向（+1 = 向右），与近战 kbDir 约定一致
    local dir = ((rec.vx or 0) >= 0) and 1 or -1
-- 表现：命中特效（各端各自播，不需要广播）★ 只在本机视图维度上播
    local visualOk = ViewDimOk(rec)
    if visualOk and type(__MCF_SCOPE.Draw) == "table"
        and type(__MCF_SCOPE.Draw.PlayHitEffect) == "function" then
        MCF_Invoke(__MCF_SCOPE.Draw.PlayHitEffect, hit.x, hit.y, "player")
    end
    if visualOk then
        BowHitSound("hit_entity", hit.x, hit.y, {
            pid = hit.pid, crit = crit, charge = charge, target = "player",
        })
    end
-- 玩家身上"插箭"（部件显示）—— **默认已关闭**
    if visualOk and type(__MCF_SCOPE.Stuck) == "table"
        and type(__MCF_SCOPE.Stuck.OnBodyEnabled) == "function"
        and __MCF_SCOPE.Stuck.OnBodyEnabled() == true
        and type(__MCF_SCOPE.Stuck.StickPlayer) == "function" then
-- 这里按速度分量算一个**仰角**（度，正 = 往上飞 / 负 = 往下扎）：
-- elev = atan(vy / |vx|) * upSign
        local tilt = 0
        local vx = tonumber(rec.vx) or 0
        local vy = tonumber(rec.vy) or 0
        local hv = math.abs(vx)
        local upSign = 1
        local ph = __MCF_SCOPE.Physics
        if type(ph) == "table" and type(ph.UpSign) == "function" then
            local okU, u = MCF_Invoke(ph.UpSign)
            if okU and tonumber(u) == -1 then upSign = -1 end
        end
        if hv > 1e-6 then
            tilt = math.deg(math.atan(vy / hv)) * upSign
        elseif math.abs(vy) > 1e-6 then
-- 近乎垂直入射：没有水平分量，直接按"整支竖直"处理
            tilt = (vy * upSign > 0) and 35 or -35
        end
        MCF_Invoke(__MCF_SCOPE.Stuck.StickPlayer, hit.pid, hit.x, hit.y, dir, nil, tilt)
    end
    if not DM.IsAuthority(rec) then return end
-- 发命中：走模组既有协议（护甲/抗性/击退全部由接收端权威结算）
    local V = nil
    if type(MCFPlayers) == "table" then V = MCFPlayers.Vitals end
    local sender = nil
    if type(V) == "table" and type(V.SendHit) == "function" then
        sender = V.SendHit
    elseif type(__MCF_SCOPE.V) == "table" and type(__MCF_SCOPE.V.SendHit) == "function" then
        sender = __MCF_SCOPE.V.SendHit
    end
    if sender == nil then
        PJ.Warn("nohit", "V.SendHit unavailable, arrow damage dropped")
        return
    end
-- 冲击（punch）：来源带等级，接收端拆成 arrow + 击退等级。
    local punchLv = math.floor(tonumber(rec.punch) or 0)
    if punchLv > 2 then punchLv = 2 end
    local hitSource = (punchLv > 0) and ("arrow_punch" .. tostring(punchLv)) or "arrow"
    if rec.arrow == "crossbow_arrow" then
        hitSource = "crossbow_arrow"
    end
    local igniteSec = nil
    local mobDef = nil  -- 生物箭的发射者图鉴 id，随命中协议透传给死亡播报
    if rec.mobShot == true then
        local rawDef = rec.mobDef
        if type(rawDef) ~= "string" or rawDef == "" then
            if type(MCFMob) == "table" and type(MCFMob.Get) == "function" then
                local okM, mobRec = MCF_Invoke(MCFMob.Get, rec.mobId)
                if okM and type(mobRec) == "table" and type(mobRec.def) == "string" then
                    rawDef = mobRec.def
                end
            end
        end
        if type(rawDef) == "string" and #rawDef <= 40
            and rawDef:match("^[%w_]+$") ~= nil then
            mobDef = rawDef
        end
        local burning = (rec.mobBurn == true)
        if not burning and type(MCFMob) == "table" and type(MCFMob.IsBurning) == "function" then
            local okB, b = MCF_Invoke(MCFMob.IsBurning, rec.mobId, frame)
            burning = (okB and b == true)
        end
        if burning then
            local sec = (type(MCFSkyBurn) == "table") and tonumber(MCFSkyBurn.contactBurnSeconds) or nil
            if sec == nil or sec <= 0 then sec = 3.0 end
            igniteSec = sec
        end
    end
    local ok, err
    if mobDef ~= nil then
        ok, err = MCF_Invoke(sender, hit.pid, dmg, hitSource, frame or 0, dir, igniteSec or 0, mobDef)
    elseif igniteSec ~= nil then
        ok, err = MCF_Invoke(sender, hit.pid, dmg, hitSource, frame or 0, dir, igniteSec)
    else
        ok, err = MCF_Invoke(sender, hit.pid, dmg, hitSource, frame or 0, dir)
    end
    if not ok then
        PJ.Warn("hitfail", "SendHit failed: " .. tostring(err))
    end
-- 火矢（flame）：每级追加 1 点火焰伤害，走既有 fire 免护甲来源。
    local flameLv = math.floor(tonumber(rec.flame) or 0)
    if flameLv > 0 then
        if flameLv > 1 then flameLv = 1 end
        MCF_Invoke(sender, hit.pid, flameLv, "fire", frame or 0, dir)
    end
-- 记录最近一次箭伤明细（调试/核对数值用，不参与判定）
    DM.lastArrowHit = {
        pid = hit.pid, damage = dmg, crit = crit,
        charge = charge, knockback = kb, dir = dir,
        frame = frame,
    }
end
-- 命中动物：伤害 / 击退口径与打人同源（速度 -> 伤害曲线），
-- 但结算不走 vitals 的玩家协议，而是交给 MCFMob.RequestHit 的共同事件，
-- 各端读同一份 data 扣同一次血。动物没有护甲 / 抗性，不必分端权威判定。
function DM.OnHitMob(rec, hit, frame)
    if rec == nil or type(hit) ~= "table" or hit.mob == nil then return end
    DM.ConsumePierce(rec)
    if (tonumber(rec.damage) or 0) <= 0 then return end
    local charge = tonumber(rec.charge) or 0
    local dmg = select(1, DM.DamageFor(rec, charge))
    if rec.mobShot == true then
        dmg = math.max(1, math.floor(tonumber(rec.damage) or 3))
    end
    if dmg == nil or dmg < 1 then dmg = 1 end
    local dir = ((rec.vx or 0) >= 0) and 1 or -1
    local visualOk = ViewDimOk(rec)
    if visualOk and type(__MCF_SCOPE.Draw) == "table"
        and type(__MCF_SCOPE.Draw.PlayHitEffect) == "function" then
        MCF_Invoke(__MCF_SCOPE.Draw.PlayHitEffect, hit.x, hit.y, "mob")
    end
    if visualOk then
        BowHitSound("hit_entity", hit.x, hit.y, {
            mob = hit.mob, charge = charge, target = "mob",
        })
    end
    if type(MCFMob) ~= "table" or type(MCFMob.RequestHit) ~= "function" then return end
-- 只有发射端权威结算：物理在每个端都跑，各端都发一次事件就会扣 N 次血
    if not DM.IsAuthority(rec) then return end
-- 火矢（flame）：与命中玩家同一口径追加 1 点火焰伤害；命中时目标在燃烧 / 带火矢都算火属性击杀
    local flameLv = math.floor(tonumber(rec.flame) or 0)
    if flameLv < 0 then flameLv = 0 elseif flameLv > 1 then flameLv = 1 end
    local burning = false
    if type(MCFMob.IsBurning) == "function" then
        local okB, b = MCF_Invoke(MCFMob.IsBurning, hit.mob, frame)
        burning = (okB and b == true)
    end
    local srcPid = (rec.mobShot == true) and -1 or tonumber(rec.owner)
    if srcPid ~= -1 and type(hit.mob) == "table" and hit.mob.def == "iron_golem"
        and type(MCFGolem) == "table" and type(MCFGolem.IsPlayerDamageImmune) == "function" then
        local okImm, immune = MCF_Invoke(MCFGolem.IsPlayerDamageImmune)
        if okImm and immune == true then return end
    end
    local ok, done = MCF_Invoke(MCFMob.RequestHit, hit.mob, dmg, dir, false, burning or flameLv > 0, srcPid)
    if not ok or done ~= true then
        PJ.Warn("mobhitfail", "RequestHit failed: " .. tostring(done))
        return
    end
    if flameLv > 0 then
        MCF_Invoke(MCFMob.RequestHit, hit.mob, flameLv, dir, false, true, srcPid)
    end
    DM.lastArrowMobHit = {
        mob = hit.mob, damage = dmg, charge = charge,
        knockback = DM.KnockbackFor(rec, charge), dir = dir, frame = frame,
    }
end
-- 命中地形：播一次火花 + 在命中点**插住**一支箭
-- 旧实现把位置写成了**格心**（WorldFromCell）⇒ 箭整支埋在方块里面。
-- 现在位置与方向都交给 08_stuck.SurfacePoint 统一算：
-- · 位置 = 撞击那一面的表面点，再沿插入方向往里推 StuckInsertDepth 格（半插入）；
-- · 方向 = 撞击面的法线方向（撞竖面 = 水平插，撞顶/底面 = 垂直插）。
-- 火花（PlayHitEffect）与插住的箭用**同一个点**，不然会看到"火花在面上、箭在方块里"。
-- 生成仍然走 SpawnEffectEx（见 08_stuck 的 Spawn：SpawnEffectEx 是第一优先）。
function DM.OnHitTerrain(rec, col, row, frame)
    local x, y = rec.x, rec.y
    local dirX, dirY = rec.vx or 0, rec.vy or 0
    local S = __MCF_SCOPE.Stuck
    local aligned = false
    if type(S) == "table" and type(S.SurfacePoint) == "function" then
        local ok2, sx, sy, sdx, sdy = MCF_Invoke(S.SurfacePoint, x, y, dirX, dirY, col, row)
        sx = tonumber(sx)
        if ok2 == true and sx ~= nil then
            x, y = sx, tonumber(sy) or y
            dirX, dirY = sdx or dirX, sdy or dirY
            aligned = true
        end
    end
    if not aligned then
-- 退路（旧行为）：命中格的格心；连格心也拿不到就用箭自己的坐标
        if type(Grid) == "table" and type(Grid.Grid) == "table"
            and type(Grid.Grid.WorldFromCell) == "function" then
            local ok, wx, wy = MCF_Invoke(Grid.Grid.WorldFromCell, col, row)
            if ok and wx ~= nil and wy ~= nil then
                x, y = wx, wy
            end
        end
    end
-- ★ 表现只在箭自己的维度上生成（ViewDimOk）：物理全端重演，不下闸的话
--   别的维度的箭在本机也拆火花、插箭 —— "主世界凭空生成下界的箭"。
    local visualOk = ViewDimOk(rec)
    if visualOk and type(__MCF_SCOPE.Draw) == "table"
        and type(__MCF_SCOPE.Draw.PlayHitEffect) == "function" then
        MCF_Invoke(__MCF_SCOPE.Draw.PlayHitEffect, x, y, "terrain")
    end
    if visualOk then
        BowHitSound("hit_terrain", x, y, {
            col = col, row = row, target = "terrain",
        })
    end
-- 插住的箭（60 秒）
-- ★ owner 一并传下去：插住的箭要"走近回收"（2026-12-13 需求），
--   回收裁决放在箭主人那一端（和插住的三叉戟同一套归属判断）。
-- ★ 共同记录不受本机视图维度限制：别的维度也要记进 data.mcfRanged.stuck，
--   否则房主在另一维度时不会写这条记录，重进端拿到的快照就会缺箭。
--   贴图仍由 08_stuck.SyncShared 只在本机视图维度生成。
    if type(S) == "table" and type(S.StickTerrain) == "function" then
        MCF_Invoke(S.StickTerrain,
            x, y, dirX, dirY, col, row, tonumber(rec.owner) or 0,
            rec.id, rec.dim)
    end
end
