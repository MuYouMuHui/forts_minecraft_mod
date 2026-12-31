-- scripts/mode/bloodmoon/13_special_ai.lua —— 血月特殊兵种：高抛骷髅 / 高抛飞行苦力怕 / 手持点燃 TNT 僵尸
-- 行为全部在全端共同物理帧按共享字段推进；改方块只由权威端发共同事件，各端在同一事件里落地。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local SKIN_TNT_ZOMBIE = "monster_bm_zombie_tnt"
local SKIN_ZOMBIE = "monster_zombie"
local MOD_PATH = (type(MCF_SID) == "table" and MCF_SID.ModPath) or ""
local tntReqAt = {}
local tntSkinBuilt = false
local tntSkinKey = nil
-- 深一层拷贝列表（皮肤部件顺序表，避免改动原皮肤表）
local function CopyList(src)
    local out = {}
    if type(src) == "table" then
        for i = 1, #src do out[i] = src[i] end
    end
    return out
end
-- 列表是否已含指定部件名
local function HasName(list, name)
    for i = 1, #list do
        if list[i] == name then return true end
    end
    return false
end
-- 注册“手持 TNT 僵尸”皮肤：在普通僵尸模型上给 armR 挂一块不随手臂翻转的 TNT
local function EnsureTntZombieSkin()
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table"
        or type(MCFActors.Skin.Get) ~= "function" or type(MCFMob) ~= "table"
        or type(MCFMob.RegisterSkin) ~= "function" then return false end
    local tz = B.Config().TntZombie or {}
    local len = tonumber(tz.TntHoldLen) or 0.6
    local z = tonumber(tz.HoldZ) or -0.66
    local key = tostring(len) .. "|" .. tostring(z)
    if MCFActors.Skin.Get(SKIN_TNT_ZOMBIE) ~= nil and tntSkinBuilt and tntSkinKey == key then return true end
    local base = MCFActors.Skin.Get(SKIN_ZOMBIE)
    if type(base) ~= "table" or type(base.parts) ~= "table" then return false end
    local skinDef = {}
    for k, v in pairs(base) do skinDef[k] = v end
    local parts = {}
    for k, v in pairs(base.parts) do parts[k] = v end
    local holdFx = MOD_PATH .. "/effects/tool_tnt.lua"
    parts.hold = {
        parent = "armR",
        attach = { ref = "far", along = 0, lateral = 0 },
        up = true, swing = 1,
        len = len,
        z = z,
        effect = holdFx,
        mirrorEffect = holdFx,
        hurtEffect = holdFx,
        hurtMirrorEffect = holdFx,
    }
    local order = CopyList(base.order)
    local drawOrder = CopyList(base.drawOrder or base.order)
    if not HasName(order, "hold") then order[#order + 1] = "hold" end
    if not HasName(drawOrder, "hold") then drawOrder[#drawOrder + 1] = "hold" end
    skinDef.id = SKIN_TNT_ZOMBIE
    skinDef.name = SKIN_TNT_ZOMBIE
    skinDef.parts = parts
    skinDef.order = order
    skinDef.drawOrder = drawOrder
    skinDef.partNames = nil
    skinDef.panelHidden = true
    local got = MCFMob.RegisterSkin(SKIN_TNT_ZOMBIE, skinDef)
    tntSkinBuilt = (got ~= nil)
    tntSkinKey = key
    return tntSkinBuilt
end
-- 注册三种血月兵种的实体定义与行为绑定（数值与皮肤按当前难度倍率）
function B.RegisterSpecialMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterHostile) ~= "function" then return false end
    if type(MCFMonsters) == "table" and type(MCFMonsters.Ensure) == "function" then pcall(MCFMonsters.Ensure) end
    EnsureTntZombieSkin()
    local cfg = B.Config()
    local ai = (type(cfg.AI) == "table") and cfg.AI or {}
    local fall = (type(ai.Fall) == "table") and ai.Fall or {}
    local stepDown = math.max(1, math.floor(tonumber(fall.StepDownCells) or 3)) + 0.05
    local scale = B.MobScale()
    local scaleKey = tostring(scale.Hp) .. "/" .. tostring(scale.Dmg)
    local dirty = B.registeredDiff ~= B.DiffMul() or B.registeredScale ~= scaleKey
    local skc, cc, tzc = cfg.Skeleton or {}, cfg.Creeper or {}, cfg.TntZombie or {}
    local defs = {
        bm_skeleton = {
            skin = "monster_skeleton", armor = skc.armor, attackDamage = 0,
            anims = { idle = "monster_idle_skel", walk = "monster_walk_skel", run = "monster_walk_skel",
                attack = "monster_shoot", die = "monster_die_humanoid",
                bowdraw = "monster_bowdraw", bowrelease = "monster_bowrelease" },
        },
        bm_creeper = {
            skin = "monster_creeper", armor = cc.armor, attackDamage = 0,
            anims = { idle = "monster_idle", walk = "monster_walk4", run = "monster_walk4",
                attack = "monster_swell", die = "monster_die_creeper" },
        },
        bm_zombie_tnt = {
            skin = SKIN_TNT_ZOMBIE, armor = tzc.armor, attackDamage = nil,
            anims = { idle = "monster_idle_zombie", walk = "monster_walk_zombie", run = "monster_walk_zombie",
                attack = "monster_swing_zombie", die = "monster_die_zombie" },
        },
    }
    local tags = { "bm_skeleton", "bm_creeper", "bm_zombie_tnt" }
    for i = 1, #tags do
        local tag = tags[i]
        local d = defs[tag]
        if not MCFMob.Def(tag) or dirty then
            local kc = B.KindCfg(tag)
            MCFMob.RegisterHostile(tag, {
                name = tag, armor = d.armor, skin = d.skin,
                hp = kc.hp, speed = kc.speed, aggroRange = 0, roamRange = 999,
                attackRange = kc.range,
                attackDamage = (d.attackDamage ~= nil) and d.attackDamage or kc.dmg,
                attackCooldown = math.max(1, math.floor(kc.interval * 25)),
                behavior = tag, stepDownCells = stepDown,
                anims = d.anims, loot = nil,
            })
        end
    end
    if type(MCFMob.RegisterBehavior) == "function" then
        MCFMob.RegisterBehavior("bm_skeleton", B.SkeletonBehavior)
        MCFMob.RegisterBehavior("bm_creeper", B.CreeperBehavior)
        MCFMob.RegisterBehavior("bm_zombie_tnt", B.ZombieBehavior)
    end
    return true
end
-- 射箭音效：只让房主端广播，token 去重
local function ShotSoundHost()
    if type(Grid) == "table" and type(Grid.Api) == "table" and type(Grid.Api.IsSyncHost) == "function" then
        local ok, value = MCF_Invoke(Grid.Api.IsSyncHost)
        if ok then return value == true end
    end
    return true
end
local function PlaySkeletonShot(rec, frame)
    if not ShotSoundHost() then return end
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" or type(Grid.Sound.BroadcastEntity) ~= "function" then return end
    local token = "skeleton-shot:" .. tostring(rec.id) .. ":" .. tostring(frame)
    MCF_Invoke(Grid.Sound.BroadcastEntity, "skeleton", "shoot", rec.x, rec.y, token)
end
-- 高抛弹道解算（单位：格与秒）：返回水平速度 vx（正数幅值）、竖直向上初速 vyUp（格/秒）与发射角（度）。
-- 与射弹物理一致：每物理帧先加一次重力再位移（半隐式欧拉，步长 dt，无空气阻力）。
-- 按整数帧 N 精确解算：第 N 帧积分结束恰好落在 (d, dyUp)，返回 vx（幅值，格/秒）、vyUp（格/秒）、角度（度）、帧数 N
function B.SolveHighArcCells(d, dyUp, scfg, dt, opts)
    scfg = type(scfg) == "table" and scfg or {}
    dt = tonumber(dt) or (1 / (B.FPS or 25))
    if dt <= 0 then dt = 0.04 end
    d = math.max(0.25, math.abs(tonumber(d) or 1))
    dyUp = tonumber(dyUp) or 0
    local g = math.max(0.1, tonumber(scfg.Gravity) or 10)
    local minDeg = tonumber(opts and opts.minDeg) or tonumber(scfg.AngleDeg) or 60
    local maxDeg = math.max(minDeg, tonumber(opts and opts.maxDeg) or tonumber(scfg.MaxAngleDeg) or 82)
    local minSpeed = tonumber(opts and opts.minSpeed) or tonumber(scfg.MinSpeed) or 12
    local maxSpeed = math.max(minSpeed, tonumber(opts and opts.maxSpeed) or tonumber(scfg.MaxSpeed) or 38)
    local maxFrames = math.max(10, math.ceil((tonumber(scfg.MaxFlightSeconds) or 6) * 25))
    local function AtN(n)
        local t = n * dt
        local vx = d / t
        local vyUp = (dyUp + 0.5 * g * dt * dt * n * (n + 1)) / t
        local deg = math.deg(math.atan2(vyUp, vx))
        local v = math.sqrt(vx * vx + vyUp * vyUp)
        return vx, vyUp, deg, v
    end
    for deg = math.ceil(minDeg), math.floor(maxDeg) do
        local a = math.rad(deg)
        local ca = math.cos(a)
        if ca > 0.001 then
            local denom = d * (math.sin(a) / ca) - dyUp
            if denom > 0.05 then
                local tEst = math.sqrt(2 * denom / g)
                local n0 = math.max(2, math.floor(tEst / dt + 0.5))
                local cands = { n0 - 2, n0 - 1, n0, n0 + 1, n0 + 2 }
                for i = 1, #cands do
                    local n = cands[i]
                    if n >= 2 and n <= maxFrames then
                        local vx, vyUp, ad, v = AtN(n)
                        if ad >= minDeg - 1e-6 and ad <= maxDeg + 1e-6 and v >= minSpeed and v <= maxSpeed then
                            return vx, vyUp, ad, n
                        end
                    end
                end
            end
        end
    end
    local bestN, bestScore = nil, math.huge
    local bestAnyN, bestAnyDegDiff = nil, math.huge
    for n = 2, maxFrames do
        local vx, vyUp, ad, v = AtN(n)
        local degDiff = 0
        if ad < minDeg then degDiff = minDeg - ad elseif ad > maxDeg then degDiff = ad - maxDeg end
        if degDiff < bestAnyDegDiff - 1e-9 or (math.abs(degDiff - bestAnyDegDiff) <= 1e-9 and (bestAnyN == nil or n < bestAnyN)) then
            bestAnyDegDiff, bestAnyN = degDiff, n
        end
        if degDiff <= 1e-6 then
            local score = 0
            if v < minSpeed then score = minSpeed - v elseif v > maxSpeed then score = v - maxSpeed end
            if score < bestScore - 1e-6 then
                bestScore, bestN = score, n
            end
        end
    end
    local nUse = bestN or bestAnyN or 2
    local vx, vyUp, ad = AtN(nUse)
    return vx, vyUp, ad, nUse
end
-- 轨迹净空预检：按与射弹物理一致的逐帧积分模拟弹道到目标水平位置，中途撞实心块返回 false
local function ArcPathClear(mx, my, vxWorld, vyUpWorld, gCells, unit, up, distToTargetX)
    local dt = 1 / (B.FPS or 25)
    local scfg = B.Config().Skeleton or {}
    local maxSteps = math.max(10, math.floor(tonumber(scfg.TraceFrames) or 100))
    local x, y = mx, my
    local vxC = vxWorld / unit
    local vyC = vyUpWorld / unit
    local dirSign = (vxC >= 0) and 1 or -1
    for i = 1, maxSteps do
        vyC = vyC - gCells * dt
        local stepX = vxC * unit * dt
        local stepY = up * vyC * unit * dt
        local sub = math.max(1, math.ceil(math.max(math.abs(stepX), math.abs(stepY)) / (unit * 0.4)))
        local sdtX, sdtY = stepX / sub, stepY / sub
        for k = 1, sub do
            x = x + sdtX
            y = y + sdtY
            if i > 1 or k == sub then
                local c, r = B.CellOf(x, y)
                if c == nil then return false end
                if B.SolidAt(c, r) then return false end
            end
        end
        if distToTargetX <= unit * 0.25 or (x - mx) * dirSign >= distToTargetX then return true end
    end
    return false
end
-- 出手点（含实心抬升预检）：抬不出去返回 nil
local function MuzzlePos(rec, px, unit, up, scfg)
    local dir = (px >= rec.x) and 1 or -1
    local mx = rec.x + dir * (tonumber(scfg.MuzzleForward) or 0.55) * unit
    local my = rec.y + up * (tonumber(scfg.MuzzleUp) or 1.25) * unit
    local mc, mr = B.CellOf(mx, my)
    if mc == nil then return nil end
    if not B.SolidAt(mc, mr) then return mx, my end
    for i = 1, 4 do
        local candY = my + up * i * 0.25 * unit
        local cc, rr = B.CellOf(mx, candY)
        if cc ~= nil and not B.SolidAt(cc, rr) then return mx, candY end
    end
    return nil
end
-- 从指定出手点找一条不穿实心墙且能落到目标高度的可行轨迹（默认高抛优先，其次候选中低角度）；找不到返回 nil
local function FindClearArc(mx, my, px, py, unit, up, scfg)
    local targetY = py + up * (tonumber(scfg.AimUp) or 1.0) * unit
    local dCells = math.max(0.25, math.abs(px - mx) / unit)
    local dyUpCells = (targetY - my) * up / unit
    local gCells = tonumber(scfg.Gravity) or 10
    local dt = 1 / (B.FPS or 25)
    local distX = math.abs(px - mx)
    local vxC, vyUpC = B.SolveHighArcCells(dCells, dyUpCells, scfg, dt)
    local shotDir = (px - mx >= 0) and 1 or -1
    if ArcPathClear(mx, my, shotDir * vxC * unit, vyUpC * unit, gCells, unit, up, distX) then
        return vxC, vyUpC
    end
    local angles = scfg.FallbackAngles or {}
    local opts = { minSpeed = tonumber(scfg.FlatMinSpeed) or 8, maxSpeed = tonumber(scfg.FlatMaxSpeed) or 55 }
    for i = 1, #angles do
        local deg = tonumber(angles[i])
        if deg ~= nil then
            opts.minDeg, opts.maxDeg = deg, deg
            local avx, avy = B.SolveHighArcCells(dCells, dyUpCells, scfg, dt, opts)
            if ArcPathClear(mx, my, shotDir * avx * unit, avy * unit, gCells, unit, up, distX) then
                return avx, avy
            end
        end
    end
    return nil
end
-- 当前站位能否瞄准玩家（出手点与可行弹道均存在）
local function CanAimAt(rec, px, py, unit, scfg)
    local up = B.UpSign()
    local mx, my = MuzzlePos(rec, px, unit, up, scfg)
    if mx == nil then return false end
    local vxC = FindClearArc(mx, my, px, py, unit, up, scfg)
    return vxC ~= nil
end
-- 高抛发射：useTnt=true 生成骷髅专用 bm_tnt_shot（半径 1 爆炸档），否则生成怪物箭
local function FireHighArc(rec, scfg, px, py, frame, unit, useTnt, dmg)
    local R = (type(MCFModules) == "table") and MCFModules.ranged or nil
    local PJ = (type(R) == "table") and R.Projectile or nil
    if type(PJ) ~= "table" or type(PJ.CreateProjectile) ~= "function" then return false end
    local up = B.UpSign()
    local mx, my = MuzzlePos(rec, px, unit, up, scfg)
    if mx == nil then return false, "muzzle" end
    local vxC, vyUpC = FindClearArc(mx, my, px, py, unit, up, scfg)
    if vxC == nil then return false, "clearance" end
    local shotDir = (px - mx >= 0) and 1 or -1
    local arrowId = useTnt and "bm_tnt_shot" or "arrow"
    local ok, arrow = MCF_Invoke(PJ.CreateProjectile, arrowId, mx, my,
        shotDir * vxC * unit, up * vyUpC * unit, -1, 99, frame, useTnt and nil or "bow", tonumber(rec.dim) or 0)
    if not ok or type(arrow) ~= "table" then return false end
    arrow.drag = 0
    arrow.gravity = tonumber(scfg.Gravity) or 10
    if useTnt then
        arrow.damage = 0
    else
        arrow.mobShot = true
        arrow.damage = dmg
        arrow.mobId = rec.id
        arrow.mobDef = "monster_skeleton"
        arrow.mobBurn = (type(MCFMob) == "table" and type(MCFMob.IsBurning) == "function"
            and MCFMob.IsBurning(rec.id, frame) == true)
    end
    PlaySkeletonShot(rec, frame)
    return true
end
-- 无法瞄准玩家时向玩家靠近：优先沿寻路移动步推进，拿不到计划时直线推进并在矮坎/贴墙时小跳
function B.SkeletonApproach(rec, def, px, py, f, unit, kc, scfg)
    rec.drawStart, rec.drawProgress = nil, 0
    rec.targetMob = nil
    local dx = px - rec.x
    local dir = (dx >= 0) and 1 or -1
    if math.abs(dx) > unit * 0.05 then rec.facing = dir end
    local step = math.max(0.2, tonumber(kc.speed) or 1) * unit / (B.FPS or 25)
    local up = B.UpSign()
    rec.anim = def.anims.walk
    local steppedByPlan = false
    local c, r = B.FeetCell(rec.x, rec.y)
    if type(B.GetPlan) == "function" and c ~= nil and r ~= nil then
        local plan = B.GetPlan(rec, px, py, f, { speed = kc.speed })
        local a = plan and B.PlanStep(plan, c, r)
        if a ~= nil and (a.kind == "walk" or a.kind == "stepup" or a.kind == "fall" or a.kind == "jump") then
            local ax = B.CellCenterX(a.c)
            if ax ~= nil and math.abs(ax - rec.x) > unit * 0.04 then
                local sDir = (ax >= rec.x) and 1 or -1
                rec.wantX = rec.x + sDir * math.min(step, math.abs(ax - rec.x))
                steppedByPlan = true
            end
        end
    end
    if not steppedByPlan then
        if math.abs(dx) > unit * 0.2 then
            rec.wantX = rec.x + dir * math.min(step, math.abs(dx))
        else
            rec.wantX = rec.x
            rec.anim = def.anims.idle
        end
    end
    -- 矮台阶或贴墙走不动时给一次小跳（按共享帧号冷却，全端同步）
    if c ~= nil and r ~= nil and rec.grounded ~= false then
        local front = c + dir
        local stepAhead = B.SolidAt(front, r) and not B.SolidAt(front, r + up) and not B.SolidAt(c, r + 2 * up)
        local stuckJump = (tonumber(rec.stuck) or 0) >= 6
        local cdJ = math.max(5, math.floor(tonumber(scfg.ApproachJumpCooldown) or 20))
        if (stepAhead or stuckJump) and f >= (tonumber(rec.bmSkJumpAt) or 0) then
            rec.bmSkJumpAt = f + cdJ
            local jv = tonumber(scfg.ApproachJumpSpeed) or 13
            rec.vy = B.UpSign() * jv * unit
            rec.grounded = false
        end
    end
end
-- 血月骷髅：能瞄准玩家才站定拉弓（高抛优先）；无法瞄准时主动向玩家靠近，按概率射出半径 1 的 TNT
function B.SkeletonBehavior(rec, def, env)
    if rec.alive ~= true then return end
    local unit = tonumber(env.unit) or B.Unit()
    local f = tonumber(env.frame) or 0
    if type(B.LaunchControl) == "function" and B.LaunchControl(rec, f, unit) then rec.anim = def.anims.idle; return end
    local scfg = B.Config().Skeleton or {}
    rec.targetMob = nil
    rec.wantX = rec.x
    local nightNow = B.IsNightPhase() -- 是否夜晚阶段
    if nightNow and type(B.SpecialTntFlee) == "function" and B.SpecialTntFlee(rec, def, f, unit) then return end
    local pid, px, py = env.nearest()
    if px == nil or py == nil then
        rec.drawStart, rec.drawProgress = nil, 0
        rec.anim = def.anims.idle
        return
    end
    rec.target = (type(pid) == "number") and pid or nil
    local dx = px - rec.x
    local dist = math.abs(dx)
    local dir = (dx >= 0) and 1 or -1
    if dist > unit * 0.05 then rec.facing = dir end
    local mobScale = math.max(0.5, tonumber(rec.bmScale) or 1)
    local kc = B.KindCfg(rec.tag, mobScale)
    if not nightNow then
        -- 白天不射箭，持续向玩家靠近追击
        B.SkeletonApproach(rec, def, px, py, f, unit, kc, scfg)
        return
    end
    if rec.drawStart ~= nil then
        local drawFrames = math.max(1, math.floor(tonumber(scfg.DrawFrames) or 12))
        local n = math.max(0, f - (tonumber(rec.drawStart) or f))
        rec.drawProgress = math.min(1, n / drawFrames)
        rec.anim = def.anims.bowdraw or def.anims.attack
        if n >= drawFrames then
            rec.drawStart, rec.drawProgress = nil, 0
            local cd = tonumber(scfg.CooldownFrames) or (kc.interval * 25)
            rec.cd = math.max(1, math.floor(cd))
            rec.arrowFrame = f
            local roll = 100
            if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
                roll = MCFRandPool.TakeInt(1, 100)
            end
            local useTnt = roll <= math.max(0, tonumber(scfg.TntChance) or 0)
            local fired, failWhy = FireHighArc(rec, scfg, px, py, f, unit, useTnt, kc.dmg)
            if not fired then
                rec.arrowFrame = nil
                rec.cd = 0
                if failWhy == "clearance" or failWhy == "muzzle" then
                    B.SkeletonApproach(rec, def, px, py, f, unit, kc, scfg)
                end
            end
        end
        return
    end
    if rec.arrowFrame ~= nil and (f - rec.arrowFrame) < 12 then
        rec.anim = def.anims.bowrelease or def.anims.attack
        return
    end
    local maxRange = math.max(1, tonumber(scfg.MaxRange) or 50) * unit
    if dist > maxRange then
        B.SkeletonApproach(rec, def, px, py, f, unit, kc, scfg)
        return
    end
    -- 射程内：按间隔重算瞄准可行性（结果写共享字段供非检查帧沿用，全端一致）
    local interval = math.max(1, math.floor(tonumber(scfg.AimCheckInterval) or 5))
    local lastCheck = tonumber(rec.bmAimCheckF)
    if lastCheck == nil or f - lastCheck >= interval or f < lastCheck then
        rec.bmAimCheckF = f
        rec.bmAimOk = CanAimAt(rec, px, py, unit, scfg)
    end
    if rec.bmAimOk ~= true then
        B.SkeletonApproach(rec, def, px, py, f, unit, kc, scfg)
        return
    end
    rec.anim = def.anims.idle
    if (tonumber(rec.cd) or 0) <= 0 then
        rec.drawStart = f
        rec.drawProgress = 0
        rec.anim = def.anims.bowdraw or def.anims.attack
    end
end
-- 苦力怕自爆：爆心抬到身体中段，各端本地播表现，房主端结算破坏与伤害；自爆不发金币/击杀
function B.CreeperDetonate(rec, cc, unit)
    if type(rec) ~= "table" then return false end
    cc = type(cc) == "table" and cc or (B.Config().Creeper or {})
    unit = tonumber(unit) or B.Unit()
    local up = B.UpSign()
    local lift = tonumber(cc.CenterLift) or 0.5
    local x, y = tonumber(rec.x) or 0, (tonumber(rec.y) or 0) + up * lift * unit
    local E = (type(Grid) == "table") and Grid.Explosion or nil
    if type(E) == "table" and type(E.Explode) == "function" then
        MCF_Invoke(E.Explode, {
            x = x, y = y, kind = "bm_creeper", dim = math.floor(tonumber(rec.dim) or 0),
            srcMob = rec.id, ownerPid = 0,
        })
    end
    rec.hp = 0
    rec.alive = false
    rec.poof = true
    rec.lootDone = true
    rec.bmScored = true
    rec.bmFlying = false
    rec.fuseStart = nil
    return true
end
-- 苦力怕：地面追击，距离合适且头顶净空时高抛飞向玩家；落地、撞墙、撞顶立即爆，被挡超时原地自爆
function B.CreeperBehavior(rec, def, env)
    if rec.alive ~= true then return end
    local unit = tonumber(env.unit) or B.Unit()
    local f = tonumber(env.frame) or 0
    if type(B.LaunchControl) == "function" and B.LaunchControl(rec, f, unit) then rec.anim = def.anims.idle; return end
    local up = B.UpSign()
    local cc = B.Config().Creeper or {}
    local dt = 1 / (B.FPS or 25)
    local gCells = 40
    local S = (type(MCFActors) == "table") and MCFActors.Settings or nil
    if type(S) == "table" and tonumber(S.gravity) ~= nil and tonumber(S.gravity) > 0 then
        gCells = tonumber(S.gravity)
    end
    local maxFall = math.max(1, tonumber(cc.MaxFallSpeed) or 22) * unit
    rec.targetMob = nil
    local nightNow = B.IsNightPhase() -- 是否夜晚阶段
    if nightNow and rec.bmFlying ~= true and type(B.SpecialTntFlee) == "function" and B.SpecialTntFlee(rec, def, f, unit) then return end
    if rec.bmFlying == true then
        if not nightNow then
            rec.bmFlying = false
            rec.bmFlyExpVy = nil
            rec.wantX = rec.x
            rec.anim = def.anims.idle
            return
        end
        local airFrames = (tonumber(rec.bmFlyFrame) or 0) + 1
        local prevX = tonumber(rec.bmFlyPrevX) or rec.x
        local stepX = tonumber(rec.bmFlyStepX) or 0
        local expVy = tonumber(rec.bmFlyExpVy)
        local hitWall = math.abs((rec.x - prevX) - stepX) > math.max(unit * 0.06, math.abs(stepX) * 0.35)
        local hitVert = expVy ~= nil and math.abs((tonumber(rec.vy) or 0) - expVy) > unit * 0.05
        local maxFrames = math.max(25, math.floor(tonumber(cc.MaxFlightFrames) or 250))
        if rec.grounded == true or hitWall or hitVert or airFrames > maxFrames then
            B.CreeperDetonate(rec, cc, unit)
            return
        end
        rec.bmFlyFrame = airFrames
        rec.bmFlyPrevX = rec.x
        local nextVy = (expVy or rec.vy or 0) - up * gCells * unit * dt
        if -nextVy * up > maxFall then nextVy = -up * maxFall end
        rec.bmFlyExpVy = nextVy
        rec.wantX = rec.x + stepX
        rec.grounded = false
        rec.anim = def.anims.walk
        return
    end
    local pid, tx, ty = env.nearest()
    rec.target = (type(pid) == "number") and pid or nil
    if tx == nil or ty == nil then
        rec.wantX = rec.x
        rec.anim = def.anims.idle
        rec.fuseStart = nil
        return
    end
    local mobScale = math.max(0.5, tonumber(rec.bmScale) or 1)
    local kc = B.KindCfg(rec.tag, mobScale)
    local dx = tx - rec.x
    local distCells = math.abs(dx) / unit
    local dir = (dx >= 0) and 1 or -1
    rec.facing = dir
    local fuseRange = math.max(0.5, tonumber(cc.FuseRange) or 2.4)
    if rec.fuseStart ~= nil then
        rec.wantX = rec.x
        rec.anim = def.anims.attack
        if distCells > fuseRange * 2 then
            rec.fuseStart = nil
            return
        end
        if f - (tonumber(rec.fuseStart) or f) >= math.max(1, math.floor(tonumber(cc.FuseFrames) or 30)) then
            B.CreeperDetonate(rec, cc, unit)
        end
        return
    end
    if nightNow and distCells <= fuseRange and math.abs(ty - rec.y) <= math.max(1, tonumber(cc.FuseReachY) or 2.5) * unit then
        rec.fuseStart = f
        rec.bmBlockFrames = 0
        rec.wantX = rec.x
        rec.anim = def.anims.attack
        return
    end
    local minRange = tonumber(cc.MinRange) or 5
    local maxRange = math.max(minRange, tonumber(cc.MaxRange) or 45)
    local slowed = tonumber(rec.bmSlowUntil) ~= nil and tonumber(rec.bmSlowUntil) > f
    local wantLaunch = distCells >= minRange and distCells <= maxRange
    local clear = false
    local c, r = B.FeetCell(rec.x, rec.y)
    if wantLaunch and c ~= nil then
        clear = true
        local bodyCells = math.max(1, math.floor(tonumber(cc.BodyClearCells) or 2))
        for i = 1, bodyCells do
            if B.SolidAt(c, r + i * up) then clear = false; break end
        end
    end
    if nightNow and wantLaunch and clear and rec.grounded ~= false and not slowed then
        local minFrames = math.max(1, math.ceil((tonumber(cc.MinFlightSeconds) or 1.2) * 25))
        local maxHoriz = math.max(1, tonumber(cc.MaxHorizSpeed) or 22)
        local distW = tx - rec.x
        local nFrames = math.max(minFrames, math.ceil(math.abs(distW) / unit / maxHoriz * 25))
        local targetY = ty + up * (tonumber(cc.AimLiftCells) or 0.3) * unit
        local t = nFrames * dt
        local dyUpCells = (targetY - rec.y) * up / unit
        local vy0UpCells = (dyUpCells + 0.5 * gCells * (t * t + t * dt)) / t
        while vy0UpCells < 2 and nFrames < 250 do
            nFrames = nFrames + 5
            t = nFrames * dt
            vy0UpCells = (dyUpCells + 0.5 * gCells * (t * t + t * dt)) / t
        end
        local vy0 = up * vy0UpCells * unit
        local stepX = distW / nFrames
        local expVy1 = vy0 - up * gCells * unit * dt
        if -expVy1 * up > maxFall then expVy1 = -up * maxFall end
        rec.bmFlying = true
        rec.bmFlyStepX = stepX
        rec.bmFlyFrame = 0
        rec.bmFlyPrevX = rec.x
        rec.bmFlyExpVy = expVy1
        rec.vy = vy0
        rec.grounded = false
        rec.bmBlockFrames = 0
        rec.fuseStart = nil
        rec.bmProgX = rec.x
        rec.wantX = rec.x + stepX
        rec.anim = def.anims.walk
        return
    end
    local speed = kc.speed * (slowed and (tonumber(rec.bmSlowMul) or 0.2) or 1)
    local step = math.max(0, speed) * unit / (B.FPS or 25)
    local stopGap = math.max(0, math.abs(dx) - fuseRange * 0.7 * unit)
    rec.wantX = rec.x + dir * math.min(step, stopGap)
    rec.anim = def.anims.walk
    local lastX = tonumber(rec.bmProgX) or rec.x
    rec.bmProgX = rec.x
    local moved = math.abs(rec.x - lastX)
    local stuckNow = ((tonumber(rec.stuck) or 0) >= 2)
        or (wantLaunch and not clear)
        or (distCells > fuseRange and moved < unit * 0.01 and rec.grounded ~= false and not slowed)
    if stuckNow then
        rec.bmBlockFrames = (tonumber(rec.bmBlockFrames) or 0) + 1
    else
        rec.bmBlockFrames = 0
    end
    local limit = math.max(1, math.floor((tonumber(cc.StuckExplodeSeconds) or 3) * 25))
    if (tonumber(rec.bmBlockFrames) or 0) >= limit then
        B.CreeperDetonate(rec, cc, unit)
    end
end
-- 手持 TNT 僵尸：按共同随机池/初始配置补齐 TNT 携带数；用完后皮肤换回普通僵尸
function B.TntZombiePrepare(rec)
    if type(rec) ~= "table" or rec.bmTag ~= "bm_zombie_tnt" then return end
    if rec.bmTntLeft == nil then
        local tz = B.Config().TntZombie or {}
        rec.bmTntLeft = math.max(0, math.floor(tonumber(tz.TntCount) or 1))
    end
    if (tonumber(rec.bmTntLeft) or 0) <= 0 and rec.skin ~= SKIN_ZOMBIE then
        rec.skin = SKIN_ZOMBIE
    end
end
-- 目标格能否放点燃 TNT（权威表空气、非液体、不压任何人物或同伴身体）
local function TntCellFree(col, row, mobId)
    if col == nil or row == nil then return false end
    if col < 2 or col > B.Cols() - 3 or row < 1 or row >= B.Rows() - 1 then return false end
    if B.BlockNameAt(col, row) ~= "" or B.SolidAt(col, row) or B.Liquid(col, row) then return false end
    if type(B.CellBlockedByBody) == "function" and B.CellBlockedByBody(col, row, mobId) then return false end
    return true
end
-- 手持 TNT 僵尸遇阻分支：前方有墙且有可放的空格时优先放置点燃 TNT，返回 true 表示本帧接管动作
-- 查询目标格附近是否已有有效危险区，避免重复叠放 TNT
local function DangerNearCell(col, row)
    local st = B.Shared(false)
    if st == nil or type(st.bmTntDangers) ~= "table" then return false end
    local unit = B.Unit()
    local wx, wy = B.WorldOf(col, row)
    if wx == nil then return false end
    local f = math.floor(tonumber(data and data.mcfFrame) or 0)
    for i = 1, #st.bmTntDangers do
        local d = st.bmTntDangers[i]
        if type(d) == "table" and (tonumber(d.untilF) or 0) > f then
            local dx, dy = (tonumber(d.x) or 0) - wx, (tonumber(d.y) or 0) - wy
            local r = math.max(1, tonumber(d.r) or 4) * unit * 0.6
            if dx * dx + dy * dy <= r * r then return true end
        end
    end
    return false
end
-- 读取当前仍有效的 TNT 危险区（引信到期自动失效，各端读同一共享表）
local function ActiveTntDangers()
    local st = B.Shared(false)
    if st == nil or type(st.bmTntDangers) ~= "table" then return nil end
    local f = math.floor(tonumber(data and data.mcfFrame) or 0)
    local list = st.bmTntDangers
    for i = #list, 1, -1 do
        local d = list[i]
        if type(d) ~= "table" or (tonumber(d.untilF) or 0) <= f then
            table.remove(list, i)
        end
    end
    if #list == 0 then return nil end
    return list
end
-- 取怪物当前位置所处危险半径内的危险区（超出半径返回 nil）
local function DangerAtPoint(x, y, unit)
    local list = ActiveTntDangers()
    if list == nil then return nil end
    local best, bestD2 = nil, math.huge
    for i = 1, #list do
        local d = list[i]
        local dx, dy = (tonumber(d.x) or 0) - x, (tonumber(d.y) or 0) - y
        local d2 = dx * dx + dy * dy
        local radius = math.max(1, tonumber(d.r) or 4) * unit
        if d2 <= radius * radius and d2 < bestD2 then
            bestD2, best = d2, d
        end
    end
    return best
end
-- 让处于 TNT 危险半径内的怪物立即远离爆心到安全半径之外；返回 true 表示本帧移动已被避险接管
function B.TntDangerFlee(rec, def, f, unit)
    if type(rec) ~= "table" or rec.alive ~= true then return false end
    if tonumber(rec.dim or 0) ~= 0 then return false end
    local d = DangerAtPoint(tonumber(rec.x) or 0, tonumber(rec.y) or 0, unit)
    if d == nil then
        rec.bmTntFlee = nil
        return false
    end
    local dx = (tonumber(rec.x) or 0) - (tonumber(d.x) or 0) -- 与爆心的有向水平差
    local away = (dx >= 0) and 1 or -1 -- 撤离方向
    local radiusCells = math.max(1, tonumber(d.r) or 4) -- 安全半径（格）
    local margin = tonumber((B.Config().TntZombie or {}).TntEscapeMargin) or 0.75
    local safeDist = (radiusCells + math.max(0, margin)) * unit -- 撤离目标距离
    local curDist = math.abs(dx) -- 当前距爆心距离
    local kc = B.KindCfg(rec.tag)
    local fleeSpeed = math.max(3.2, (tonumber(kc and kc.speed) or 1.5) * 1.5) -- 撤离速度（格/秒）
    local step = fleeSpeed * unit / (B.FPS or 25) -- 每帧步长
    rec.bmTntFlee = tonumber(d.x) or 0
    rec.bmTntFleeUntil = tonumber(d.untilF)
    local fleeX = (tonumber(d.x) or 0) + away * safeDist -- 撤离目标 x
    rec.facing = -away
    rec.target = nil
    rec.targetMob = nil
    rec.fuseStart = nil
    rec.drawStart = nil
    rec.drawProgress = 0
    rec.anim = def.anims.walk or def.anims.idle
    local moveLen = math.min(step, math.max(unit * 0.05, safeDist - curDist))
    rec.wantX = rec.x + away * moveLen
    return true
end
-- 非僵尸特殊兵种共用的地面避险入口
function B.SpecialTntFlee(rec, def, f, unit)
    if rec.grounded == false or rec.bmFlying == true then return false end
    return B.TntDangerFlee(rec, def, f, unit)
end
-- 判断是否满足无法突破条件：持续无推进超时，或寻路明确无解持续超过缓冲帧数
local function TntBreakNeeded(rec, f)
    local tz = B.Config().TntZombie or {}
    local stuckLimit = math.max(20, math.floor(tonumber(tz.TntStuckFrames) or 40))
    local noPathHold = math.max(5, math.floor(tonumber(tz.TntNoPathHoldFrames) or 25))
    local st = B.aiState and B.aiState[tostring(rec.id)] or nil
    local stall = (type(st) == "table") and (tonumber(st.bmStallFrames) or 0) or 0
    if stall >= stuckLimit or (tonumber(rec.stuck) or 0) >= stuckLimit then return true end
    local miss = B.planMiss and B.planMiss[tostring(rec.id)] or nil
    local shared = B.Shared(false)
    local curRev = tonumber(shared and shared.blockRev) or 0
    if type(miss) == "table" and miss.noPath == true and tonumber(miss.rev) == curRev then
        local held = f - (tonumber(miss.frame) or f)
        if held >= noPathHold then return true end
    end
    return false
end
-- 手持 TNT 僵尸：仅在寻路无解或持续卡住无法推进时放置 TNT，其余情况交回普通僵尸行为
function B.TntZombieStep(rec, def, f, unit, c, r, up, dir, slowed, tx, speed)
    if type(rec) ~= "table" or rec.bmTag ~= "bm_zombie_tnt" then return false end
    B.TntZombiePrepare(rec)
    if (tonumber(rec.bmTntLeft) or 0) <= 0 or c == nil or r == nil then return false end
    if slowed then return false end
    if DangerAtPoint(rec.x, rec.y, unit) ~= nil then return false end
    if not TntBreakNeeded(rec, f) then return false end
    local tz = B.Config().TntZombie or {} -- TNT 僵尸配置
    local front = c + dir
    local front2 = c + dir * 2
    local cands = {
        { front, r }, { front, r + up }, { front2, r }, { front2, r + up },
        { c, r + up }, { c, r }, { c - dir, r }, { c - dir, r + up },
    }
    local tc, tr = nil, nil
    for i = 1, #cands do
        local cc, rr = cands[i][1], cands[i][2]
        if TntCellFree(cc, rr, rec.id) and not DangerNearCell(cc, rr) then
            tc, tr = cc, rr
            break
        end
    end
    if tc == nil then return false end
    rec.wantX = rec.x
    rec.anim = def.anims.attack
    rec.facing = dir
    if B.IsAuthority() then
        local nextAt = tonumber(tntReqAt[rec.id]) or 0
        if f >= nextAt then
            local interval = math.max(1, math.floor(tonumber(tz.TntReqInterval) or 10))
            tntReqAt[rec.id] = f + interval
            local stamp = (type(B.CellId) == "function") and B.CellId(tc, tr) or 0
            local curFrame = math.floor(tonumber(data and data.mcfFrame) or f)
            B.SendCommon("MCF_BmTntPlace", string.format("%d|%d|%s|%d|%d", tc, tr, tostring(rec.id), curFrame, stamp))
        end
    end
    return true
end
-- 放点燃 TNT 共同事件：params = "col|row|mobId|frame|stamp"，各端同一帧扣弹药、放块并点燃
function B.OnTntPlaceEvent(packet)
    local sCol, sRow, sMob, sWhen, sStamp = tostring(packet or ""):match("^(%d+)|(%d+)|(mob_%d+)|(%d+)|(%d+)$")
    if sCol == nil then return false end
    local col, row, when, stamp = tonumber(sCol), tonumber(sRow), tonumber(sWhen), tonumber(sStamp)
    local function Run()
        if B.IsBlockProtected() or not B.IsNightPhase() then return false end
        local st = B.Shared(false)
        if st == nil or st.finished == true then return false end
        local box = (type(data) == "table") and data.mcfMobs or nil
        local rec = (type(box) == "table" and type(box.list) == "table") and box.list[sMob] or nil
        if type(rec) ~= "table" or rec.alive ~= true or rec.bmTag ~= "bm_zombie_tnt"
            or (tonumber(rec.dim) or 0) ~= 0 or (tonumber(rec.bmTntLeft) or 0) <= 0 then return false end
        local nowF = math.floor(tonumber(data and data.mcfFrame) or 0)
        local ai = B.Config().AI or {}
        local squad = (type(ai.Squad) == "table") and ai.Squad or {}
        local ttl = math.max(5, math.floor(tonumber(squad.WorkTTL) or 50))
        if when > nowF or nowF - when > ttl then return false end
        if type(B.CellId) == "function" and stamp ~= B.CellId(col, row) then return false end
        local c, r = B.FeetCell(rec.x, rec.y)
        if c == nil or math.abs(c - col) > 2 or math.abs(r - row) > 3 then return false end
        if not TntCellFree(col, row, rec.id) then return false end
        local tntId = B.PlaceableItemId("tnt")
        if tntId <= 0 or type(Blocks.Place) ~= "function" then return false end
        if Blocks.Place(col, row, tntId) ~= true then return false end
        local E = (type(Grid) == "table" and type(Grid.Explosion) == "table") and Grid.Explosion or nil
        local tz = B.Config().TntZombie or {}
        local fuse = tonumber(tz.TntFuseSeconds) or 2.0
        local primed, spawned = false, false
        if type(E) == "table" and type(E.Prime) == "function" then
            primed, spawned = E.Prime(col, row, 0, fuse, "ignite", 0, "bm_tnt_primed")
        end
        local finalName = "tnt"
        if primed == true and spawned == true then finalName = "" end
        if type(Grid.BlockSync) == "table" and type(Grid.BlockSync.Remember) == "function" then
            pcall(Grid.BlockSync.Remember, 0, col, row, finalName)
        end
        rec.bmTntLeft = math.max(0, math.floor(tonumber(rec.bmTntLeft) or 1) - 1)
        if rec.bmTntLeft <= 0 then rec.skin = SKIN_ZOMBIE end
        local unit = B.Unit()
        local wx, wy = B.WorldOf(col, row)
        st.bmTntDangers = st.bmTntDangers or {}
        st.bmTntDangers[#st.bmTntDangers + 1] = {
            x = wx or (col * unit), y = wy or (row * unit),
            r = math.max(1, tonumber(tz.TntEscapeRadius) or 4),
            untilF = nowF + math.max(1, math.floor(fuse * (B.FPS or 25) + 0.5)),
        }
        st.blockRev = (tonumber(st.blockRev) or 0) + 1
        B.Log("tnt placed " .. tostring(col) .. "," .. tostring(row) .. " by " .. tostring(rec.id))
        return true
    end
    if type(B.InBmDim) == "function" then return B.InBmDim(0, Run) == true end
    return Run() == true
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_special_ai"] = true
return B
