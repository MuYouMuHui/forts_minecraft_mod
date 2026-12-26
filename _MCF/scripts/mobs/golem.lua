-- scripts/mobs/golem.lua —— 铁傀儡：侧视部件皮肤、守护 AI、十字生成与村庄护卫
MCFGolem = MCFGolem or {}
-- MCFGolem 模块导出表
local G = MCFGolem
-- 当前 _MCF 模组目录路径
local MOD_PATH = MCF_SID.ModPath
-- 单个 MC 模型像素对应的格数（1/16）
local PX = 1 / 16
-- 铁傀儡在 MCFMob 注册的实体 id
local DEF_ID = "iron_golem"
-- 铁傀儡在皮肤表注册的模型 id
local SKIN_ID = "golem_iron"
-- 铁傀儡行为函数在行为表注册的名字
local BEHAVIOR_ID = "golem_guard"
-- 配置表缺失时使用的铁傀儡默认数值
local DEFAULTS = {
    name = "Iron Golem",
    hp = 60,
    speed = 0.85,
    damageMob = 8,
    damagePlayer = 6,
    aggroRange = 16,
    aggroDyCells = 6,
    attackRange = 1.45,
    attackDyCells = 2.2,
    attackCooldown = 32,
    provokeFrames = 400,
    provokeLeashCells = 28,
    roamRange = 12,
    stepDownCells = 3,
    heightPx = 43,
}
-- 躯干层深（数值越小越靠前）
local Z_BODY = -0.44
-- 头部层深
local Z_HEAD = -0.54
-- 远侧腿层深
local Z_LEG_BACK = -0.30
-- 近侧腿层深
local Z_LEG_FRONT = -0.36
-- 远侧手臂层深
local Z_ARM_BACK = -0.10
-- 近侧手臂层深
local Z_ARM_FRONT = -0.60
-- 拼搭配方中铁块的方块名
local patternIr = "iron_block"
-- 拼搭配方中南瓜的方块名
local patternPumpkin = "pumpkin"
-- 皮肤与实体是否已在本环境注册完成
local built = false
-- 读取铁傀儡数值配置表，缺省回落默认表
local function Cfg()
    if type(MCFGolemConfig) == "table" then return MCFGolemConfig end
    return DEFAULTS
end
-- 把数值安全转成有限数，非法返回默认值
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 取方块格的世界像素尺寸
local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = tonumber(Grid.Grid.cellSize)
        if n ~= nil and n > 0 then return n end
    end
    return 128
end
-- 读取共同天空方向的 y 轴符号
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = pcall(mcf_api_GetUpSign)
        if ok and tonumber(sign) == 1 then return 1 end
        if ok and tonumber(sign) == -1 then return -1 end
    end
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" and tonumber(Terrain.Sample.skyStep) == 1 then
        return 1
    end
    return -1
end
-- 写一行 ASCII 日志到日志文件
local function LogLine(text)
    local msg = "[MCF.Golem] " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, msg)
    end
end
-- 拼出铁傀儡部件特效文件路径
local function EffectOf(part, flip, hurt)
    local name = MOD_PATH .. "/effects/mob_golem_" .. part
    if flip then name = name .. "_flip" end
    if hurt then name = name .. "_hurt" end
    return name .. ".lua"
end
-- 构造一个皮肤部件的贴图与层深描述
local function PartDesc(part, z, extra)
    local p = {
        z = z,
        effect = EffectOf(part, false, false),
        mirrorEffect = EffectOf(part, true, false),
        hurtEffect = EffectOf(part, false, true),
        hurtMirrorEffect = EffectOf(part, true, true),
    }
    if type(extra) == "table" then
        for k, v in pairs(extra) do p[k] = v end
    end
    return p
end
-- 按官方模型尺寸组装铁傀儡分段皮肤
local function BuildSkin(c)
    local legRotY = 13 * PX
    local bodyLen = 23 * PX
    local parts = {}
    parts.body = PartDesc("body", Z_BODY, {
        parent = nil,
        pivot = { x = 0, y = legRotY },
        up = true,
        swing = -1,
        len = bodyLen,
        w = 11 * PX,
    })
    parts.legL = PartDesc("legL", Z_LEG_BACK, {
        parent = "body",
        attach = { ref = "pivot", along = 0, lateral = 0 },
        up = false,
        swing = 1,
        len = 10 * PX,
        w = 5 * PX,
    })
    parts.legR = PartDesc("leg", Z_LEG_FRONT, {
        parent = "body",
        attach = { ref = "pivot", along = 0, lateral = 0 },
        up = false,
        swing = 1,
        len = 10 * PX,
        w = 5 * PX,
    })
    parts.armL = PartDesc("arm", -0.40, {
        parent = "body",
        attach = { ref = "pivot", along = 18 * PX, lateral = 0 },
        up = false,
        swing = 1,
        len = 25 * PX,
        w = 6 * PX,
    })
    parts.armR = PartDesc("armR", Z_ARM_FRONT, {
        parent = "body",
        attach = { ref = "pivot", along = 18 * PX, lateral = 0 },
        up = false,
        swing = 1,
        len = 25 * PX,
        w = 6 * PX,
    })
    parts.head = PartDesc("head", Z_HEAD, {
        parent = "body",
        attach = { ref = "pivot", along = 18 * PX, lateral = 4 * PX },
        up = true,
        swing = -1,
        len = 13 * PX,
        w = 8 * PX,
    })
    return {
        id = SKIN_ID,
        name = c.name or DEFAULTS.name,
        height = (Num(c.heightPx, 43)) * PX,
        canvasPx = 128,
        panelHidden = true,
        walkStride = 0.95,
        parts = parts,
        order = { "body", "legL", "legR", "armL", "armR", "head" },
        drawOrder = { "armL", "legL", "legR", "body", "armR", "head" },
    }
end
local function RegAnim(name, T, lp, keys)
    if type(MCFMob) == "table" and type(MCFMob.RegisterAnim) == "function" then
        MCFMob.RegisterAnim(name, { n = name, T = T, lp = lp == true, keys = keys })
    end
end
local function BuildAnims()
    RegAnim("golem_idle", 110, true, {
        { t = 0, p = "body", y = 0, r = 0 },
        { t = 28, p = "body", y = 0.006, e = "in_out" },
        { t = 60, p = "body", y = 0.01, e = "in_out" },
        { t = 88, p = "body", y = 0.005, e = "in_out" },
        { t = 110, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 40, p = "head", r = 1.6, e = "in_out" },
        { t = 78, p = "head", r = -1.2, e = "in_out" },
        { t = 110, p = "head", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 55, p = "armL", r = 5, e = "in_out" },
        { t = 110, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "armR", r = 0 },
        { t = 55, p = "armR", r = 5, e = "in_out" },
        { t = 110, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "legL", r = 0 },
        { t = 0, p = "legR", r = 0 },
    })
    RegAnim("golem_walk", 32, true, {
        { t = 0, p = "legL", r = 0 },
        { t = 8, p = "legL", r = 28, e = "in_out" },
        { t = 16, p = "legL", r = 0, e = "in_out" },
        { t = 24, p = "legL", r = -28, e = "in_out" },
        { t = 32, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 8, p = "legR", r = -28, e = "in_out" },
        { t = 16, p = "legR", r = 0, e = "in_out" },
        { t = 24, p = "legR", r = 28, e = "in_out" },
        { t = 32, p = "legR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 8, p = "armL", r = -14, e = "in_out" },
        { t = 16, p = "armL", r = 0, e = "in_out" },
        { t = 24, p = "armL", r = 14, e = "in_out" },
        { t = 32, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "armR", r = 0 },
        { t = 8, p = "armR", r = -14, e = "in_out" },
        { t = 16, p = "armR", r = 0, e = "in_out" },
        { t = 24, p = "armR", r = 14, e = "in_out" },
        { t = 32, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "body", y = 0 },
        { t = 8, p = "body", y = -0.012, e = "in_out" },
        { t = 16, p = "body", y = 0, e = "in_out" },
        { t = 24, p = "body", y = -0.012, e = "in_out" },
        { t = 32, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 8, p = "head", r = 3, e = "in_out" },
        { t = 16, p = "head", r = 0, e = "in_out" },
        { t = 24, p = "head", r = 3, e = "in_out" },
        { t = 32, p = "head", r = 0, e = "in_out" },
    })
    RegAnim("golem_attack", 22, false, {
        { t = 0, p = "armR", r = 0 },
        { t = 6, p = "armR", r = -115, e = "out" },
        { t = 10, p = "armR", r = 105, e = "in" },
        { t = 16, p = "armR", r = 85, e = "out" },
        { t = 22, p = "armR", r = 0, e = "in_out" },
        { t = 0, p = "armL", r = 0 },
        { t = 6, p = "armL", r = -125, e = "out" },
        { t = 10, p = "armL", r = 112, e = "in" },
        { t = 16, p = "armL", r = 92, e = "out" },
        { t = 22, p = "armL", r = 0, e = "in_out" },
        { t = 0, p = "body", r = 0 },
        { t = 6, p = "body", r = -8, e = "out" },
        { t = 10, p = "body", r = 12, e = "in" },
        { t = 22, p = "body", r = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 6, p = "head", r = 4, e = "out" },
        { t = 10, p = "head", r = -5, e = "in" },
        { t = 22, p = "head", r = 0, e = "in_out" },
        { t = 0, p = "legL", r = 0 },
        { t = 10, p = "legL", r = 8, e = "out" },
        { t = 22, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 10, p = "legR", r = -10, e = "out" },
        { t = 22, p = "legR", r = 0, e = "in_out" },
    })
    RegAnim("golem_die", 30, false, {
        { t = 0, p = "body", y = 0 },
        { t = 10, p = "body", y = 0.02, e = "out" },
        { t = 24, p = "body", y = -0.48, e = "in" },
        { t = 30, p = "body", y = -0.48 },
        { t = 0, p = "body", r = 0 },
        { t = 24, p = "body", r = 78, e = "in" },
        { t = 30, p = "body", r = 82 },
        { t = 0, p = "head", r = 0 },
        { t = 24, p = "head", r = 10, e = "in" },
        { t = 30, p = "head", r = 10 },
        { t = 0, p = "armL", r = 0 },
        { t = 20, p = "armL", r = 25, e = "out" },
        { t = 30, p = "armL", r = 25 },
        { t = 0, p = "armR", r = 0 },
        { t = 20, p = "armR", r = 25, e = "out" },
        { t = 30, p = "armR", r = 25 },
        { t = 0, p = "legL", r = 0 },
        { t = 24, p = "legL", r = -12, e = "in" },
        { t = 30, p = "legL", r = -12 },
        { t = 0, p = "legR", r = 0 },
        { t = 24, p = "legR", r = -12, e = "in" },
        { t = 30, p = "legR", r = -12 },
    })
end
function G.IsGolem(rec)
    return type(rec) == "table" and rec.def == DEF_ID and rec.alive == true
end
-- 读取共同模式判断是否处于血月筑城
function G.IsBloodmoon()
    if type(data) == "table" and data.mcfMode ~= nil then
        return tostring(data.mcfMode) == "bloodmoon"
    end
    if type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local ok, m = MCF_Invoke(Grid.Mode.Current)
        return ok and tostring(m) == "bloodmoon"
    end
    return false
end
-- 判断血月模式下玩家是否无法伤害铁傀儡
function G.IsPlayerDamageImmune()
    local bm = Cfg().bloodmoon
    if not G.IsBloodmoon() then return false end
    return bm == nil or bm.playerDamageImmune ~= false
end
-- 记录玩家对铁傀儡的挑衅，进入限时反击状态
function G.OnPlayerHit(rec, pid)
    if not G.IsGolem(rec) then return false end
    if G.IsPlayerDamageImmune() then return false end
    pid = tonumber(pid)
    if pid == nil then return false end
    local c = Cfg()
    rec.provokePid = pid
    rec.provokeUntil = (tonumber(data and data.mcfFrame) or 0) + math.floor(Num(c.provokeFrames, 400))
    return true
end
-- 判断目标生物是否为铁傀儡应主动攻击的敌对怪
function G.IsHostileTarget(m, rec)
    if type(m) ~= "table" or m.alive ~= true then return false end
    if type(rec) == "table" and m.id == rec.id then return false end
    if type(MCFMob) ~= "table" or type(MCFMob.DimOf) ~= "function" then return false end
    if MCFMob.DimOf(m) ~= MCFMob.DimOf(rec) then return false end
    local tag = m.tag
    if tag == "monster" then return true end
    if type(tag) == "string" and string.sub(tag, 1, 3) == "bm_" then return true end
    return false
end
-- 按稳定玩家编号从共同玩家表查找玩家记录
local function FindPlayer(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    for k, p in pairs(byId) do
        if type(p) == "table" then
            local id = tonumber(p.id) or tonumber(k)
            if id ~= nil and id == tonumber(pid) then return p end
        end
    end
    return nil
end
-- 判断玩家是否在线且存活
local function PlayerAlive(p)
    if type(p) ~= "table" or p.online == false or p.dead == true then return false end
    if type(MCFPlayers) == "table" and type(MCFPlayers.Roster) == "function" then
        local ok, list = MCF_Invoke(MCFPlayers.Roster)
        if ok and type(list) == "table" then
            local myPid = tonumber(p.id)
            for i = 1, #list do
                local e = list[i]
                if type(e) == "table" and tonumber(e.playerId) == myPid and (e.alive == 0 or e.alive == false) then
                    return false
                end
            end
        end
    end
    return true
end
-- 在索敌范围内按 id 稳定排序找最近的可见怪物
local function FindNearestMonster(rec, unit)
    local c = Cfg()
    local range = Num(c.aggroRange, 16) * unit
    local dyLim = Num(c.aggroDyCells, 6) * unit
    local best, bestD2 = nil, range * range
    if type(MCFMob) ~= "table" or type(MCFMob.Sorted) ~= "function" then return nil end
    local ids, box = MCFMob.Sorted()
    for i = 1, #ids do
        local m = box.list[ids[i]]
        if G.IsHostileTarget(m, rec) and type(MCFMob.HasSight) == "function" then
            local mx, my = tonumber(m.x), tonumber(m.y)
            if mx ~= nil and my ~= nil and math.abs(my - rec.y) <= dyLim then
                local dx, dy = mx - rec.x, my - rec.y
                local d2 = dx * dx + dy * dy
                if d2 <= bestD2 and MCFMob.HasSight(rec, mx, my - (my - rec.y) * 0.3, unit) then
                    best, bestD2 = m, d2
                end
            end
        end
    end
    return best
end
-- 向指定世界 x 推进一段步伐并切到走路动作
local function AttackAnimHold(rec, def, frame)
    local a = def.anims.attack or "golem_attack"
    if rec.golemAttackStart ~= nil then
        local dur = tonumber(rec.golemAttackDur) or 22
        if frame - rec.golemAttackStart < dur then
            rec.anim = a
            return true
        end
        rec.golemAttackStart = nil
    end
    if frame - (tonumber(rec.golemLastStrikeFrame) or -1000) < 12 then
        rec.anim = a
        return true
    end
    return false
end
local function WalkToward(rec, def, tx, unit, frame)
    local dx = tx - rec.x
    if math.abs(dx) > unit * 0.04 then rec.facing = (dx > 0) and 1 or -1 end
    local dir = (dx >= 0) and 1 or -1
    rec.dir = dir
    local step = def.speed * unit / 25
    if step > math.abs(dx) then step = math.abs(dx) end
    if not AttackAnimHold(rec, def, frame) then
        rec.anim = (math.abs(dx) > unit * 0.06) and def.anims.walk or def.anims.idle
    end
    if step > 0 then
        rec.wantX = rec.x + dir * step
        return true
    end
    return false
end
local function StrikeMobNow(rec, def, m, unit)
    local c = Cfg()
    local dir = ((tonumber(m.x) or rec.x) >= rec.x) and 1 or -1
    local dmg = math.max(1, math.floor(Num(c.damageMob, 8)))
    MCF_Invoke(MCFMob.ApplyHit, m.id, dmg, dir, false, false, -1)
end
local function BeginGolemSwing(rec, frame, dur)
    rec.golemAttackStart = frame
    rec.golemAttackDur = dur
    rec.anim = "golem_attack"
end
function G.Behavior(rec, def, env)
    local unit = env.unit
    local frame = env.frame
    local c = Cfg()
    local dur = math.floor(Num(c.attackDuration, 22))
    rec.golemAttackDur = dur
    rec.golemMobTarget = nil
    local cdMax = math.max(dur + 2, math.floor(def.attackCooldown))
    local strikeAt = math.floor(dur * 0.45)
    local attackPx = def.attackRange * unit
    local attackDy = Num(c.attackDyCells, 2.2) * unit
    if rec.golemPendingMob ~= nil then
        local pm = MCFMob.Get(rec.golemPendingMob)
        if pm ~= nil and pm.alive == true and frame - (tonumber(rec.golemPendingStart) or 0) >= strikeAt then
            if math.abs((pm.x or rec.x) - rec.x) <= (attackPx + unit * 0.6) and MCFMob.HasSight(rec, pm.x, pm.y, unit) then
                StrikeMobNow(rec, def, pm, unit)
            end
            rec.golemPendingMob = nil
        elseif pm == nil or pm.alive ~= true then
            rec.golemPendingMob = nil
        end
    end
    local pRec = nil
    if rec.provokePid ~= nil and frame < (tonumber(rec.provokeUntil) or 0) and not G.IsPlayerDamageImmune() then
        local p = FindPlayer(rec.provokePid)
        if p ~= nil and PlayerAlive(p) then
            local px, py = tonumber(p.x), tonumber(p.y)
            local wIdx = tonumber(p.worldIndex) or 0
            if px ~= nil and py ~= nil and wIdx == MCFMob.DimOf(rec)
                and math.abs(px - rec.x) <= Num(c.provokeLeashCells, 28) * unit then
                pRec = { x = px, y = py, pid = tonumber(rec.provokePid) }
            end
        end
    end
    if pRec == nil then
        rec.provokePid = nil
        rec.provokeUntil = nil
    end
    local mobTarget = nil
    if pRec == nil then mobTarget = FindNearestMonster(rec, unit) end
    if pRec ~= nil then
        rec.target = pRec.pid
        rec.behaviorTargetKind = "player"
        local dx = pRec.x - rec.x
        local dy = math.abs(pRec.y - rec.y)
        if math.abs(dx) > unit * 0.05 then rec.facing = (dx > 0) and 1 or -1 end
        if rec.cd <= 0 and math.abs(dx) <= attackPx and dy <= attackDy and MCFMob.HasSight(rec, pRec.x, pRec.y, unit) then
            rec.cd = cdMax
            rec.attackFrame = frame
            BeginGolemSwing(rec, frame, dur)
            return
        end
        if AttackAnimHold(rec, def, frame) then
            return
        end
        if def.speed > 0 and WalkToward(rec, def, pRec.x, unit, frame) then return end
        rec.anim = def.anims.idle
        return
    end
    if mobTarget ~= nil then
        rec.target = nil
        rec.behaviorTargetKind = "mob"
        rec.golemMobTarget = mobTarget.id
        local mx, my = tonumber(mobTarget.x) or rec.x, tonumber(mobTarget.y) or rec.y
        local dx, dy = mx - rec.x, math.abs(my - rec.y)
        if math.abs(dx) > unit * 0.05 then rec.facing = (dx > 0) and 1 or -1 end
        if AttackAnimHold(rec, def, frame) then
            if math.abs(dx) > unit * 0.4 then
                rec.wantX = rec.x + (dx > 0 and 1 or -1) * def.speed * 0.35 * unit / 25
            end
            return
        end
        if rec.cd <= 0 and math.abs(dx) <= attackPx and dy <= attackDy and MCFMob.HasSight(rec, mx, my, unit) then
            rec.cd = cdMax
            rec.golemLastStrikeFrame = frame
            rec.golemPendingMob = mobTarget.id
            rec.golemPendingStart = frame
            BeginGolemSwing(rec, frame, dur)
            return
        end
        if math.abs(dx) > unit * 0.2 then
            WalkToward(rec, def, mx, unit, frame)
            return
        end
    else
        rec.target = nil
        rec.behaviorTargetKind = nil
    end
    if AttackAnimHold(rec, def, frame) then return end
    if rec.idleUntil ~= nil and frame < rec.idleUntil then
        rec.anim = def.anims.idle
        return
    end
    local phase = math.floor((frame + (tonumber(rec.seq) or 0) * 37) % 220)
    local dir = tonumber(rec.dir) or 1
    if phase < 110 then
        local nx = rec.x + dir * def.speed * 0.7 * unit / 25
        local lim = def.roamRange * unit
        if def.roamRange > 0 and (nx > rec.homeX + lim or nx < rec.homeX - lim) then
            dir = -dir
            rec.dir = dir
            rec.facing = dir
            nx = rec.x + dir * def.speed * 0.7 * unit / 25
        end
        if MCFMob.HoleAhead(rec, def, dir, unit) then
            rec.dir = -dir
            rec.facing = -dir
            rec.anim = def.anims.idle
            rec.idleUntil = frame + 20
            return
        end
        rec.wantX = nx
        if math.abs(nx - rec.x) > unit * 0.005 then rec.facing = dir end
        rec.anim = def.anims.walk
    else
        rec.anim = def.anims.idle
    end
end
function G.Ensure()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterSkin) ~= "function" then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table" or type(MCFActors.Anim) ~= "table" then return false end
    if built and MCFActors.Skin.Get(SKIN_ID) ~= nil and MCFMob.Def(DEF_ID) ~= nil then return true end
-- 皮肤与实体是否已在本环境注册完成
    built = true
    BuildAnims()
    MCFMob.RegisterBehavior(BEHAVIOR_ID, G.Behavior)
    local c = Cfg()
    local skin = BuildSkin(c)
    MCFMob.RegisterSkin(SKIN_ID, skin)
    local pattern = (type(c.pattern) == "table") and c.pattern or {}
    if type(pattern.ironBlock) == "string" then patternIr = pattern.ironBlock end
    if type(pattern.pumpkinBlock) == "string" then patternPumpkin = pattern.pumpkinBlock end
    local ok = MCFMob.Register(DEF_ID, {
        name = c.name or DEFAULTS.name,
        skin = SKIN_ID,
        hp = Num(c.hp, 60),
        team = nil,
        hostile = false,
        behavior = BEHAVIOR_ID,
        wander = false,
        speed = Num(c.speed, 0.85),
        attackDamage = Num(c.damagePlayer, 6),
        aggroRange = Num(c.aggroRange, 16),
        attackRange = Num(c.attackRange, 1.45),
        attackCooldown = math.max(32, Num(c.attackCooldown, 38)),
        roamRange = Num(c.roamRange, 12),
        stepDownCells = Num(c.stepDownCells, 3),
        loot = c.loot or DEFAULTS.loot,
        anims = {
            idle = "golem_idle",
            walk = "golem_walk",
            run = "golem_walk",
            attack = "golem_attack",
            die = "golem_die",
        },
    })
    LogLine("registered iron golem skin=" .. tostring(skin ~= nil) .. " def=" .. tostring(ok ~= nil))
    return ok ~= nil
end
-- 在世界指定坐标生成一只铁傀儡
function G.SpawnAt(x, y, opts)
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return nil end
    G.Ensure()
    local call = {}
    if type(opts) == "table" then
        for k, v in pairs(opts) do call[k] = v end
    end
    call.tag = call.tag or "golem"
    call.dim = call.dim or 0
    call.behavior = call.behavior or BEHAVIOR_ID
    call.hostile = false
    local ok, rec = MCF_Invoke(MCFMob.Spawn, DEF_ID, x, y, call)
    if ok and type(rec) == "table" then return rec end
    return nil
end
-- 判断指定格在当前视图维度是否为空气且在地图范围内
local function IsAirCell(col, row)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    if type(Grid.Grid.InRange) ~= "function" or not Grid.Grid.InRange(col, row) then return false end
    return Blocks.At(col, row) == 0
end
-- 匹配铁傀儡十字拼法并返回南瓜中心格
local function MatchPattern(col, row)
    local sky = UpSign()
-- 执行十字结构匹配与生成结算
    local function N(c, r) return Blocks.NameAt(c, r) end
    local anchors = {
        { col, row },
        { col, row - sky },
        { col - 1, row - sky },
        { col + 1, row - sky },
        { col, row - 2 * sky },
    }
    for i = 1, #anchors do
        local c, r = anchors[i][1], anchors[i][2]
        if N(c, r) == patternPumpkin then
            if N(c, r - sky) == patternIr and N(c - 1, r - sky) == patternIr
                and N(c + 1, r - sky) == patternIr and N(c, r - 2 * sky) == patternIr then
                return c, r
            end
        end
    end
    return nil
end
-- 检查并消耗十字结构，生成一只铁傀儡（共同事件内调用）
function G.TryBuildAt(col, row, dim)
    col, row = tonumber(col), tonumber(row)
    dim = math.floor(tonumber(dim) or 0)
    if col == nil or row == nil then return false end
    if type(Blocks) ~= "table" or type(Blocks.WithViewDim) ~= "function" then return false end
    local name = Blocks.NameAt(col, row)
    if name ~= patternIr and name ~= patternPumpkin then return false end
-- 执行十字结构匹配与生成结算
    local function Run()
        local pc, pr = MatchPattern(col, row)
        if pc == nil then return false end
        local sky = UpSign()
        local footBlockRow = pr - 2 * sky
        local midRow = pr - sky
        local h = Blocks.SolidHeight(pc, footBlockRow)
        local wy = Blocks.SolidTopY(footBlockRow, h, sky)
        local unit = CellSize()
        local wx = (tonumber(Grid.Grid.originX) or 0) + (pc + 0.5) * unit
        if wy == nil then return false end
        local cells = {
            { pc, pr },
            { pc - 1, midRow },
            { pc, midRow },
            { pc + 1, midRow },
            { pc, footBlockRow },
        }
        local prevShared = Grid.Actions and Grid.Actions.shared
        if Grid.Actions then Grid.Actions.shared = true end
        for i = 1, #cells do
            local cc, cr = cells[i][1], cells[i][2]
            Blocks.Remove(cc, cr, true, "golem_build")
            if type(Grid.BlockSync) == "table" and type(Grid.BlockSync.Remember) == "function" then
                Grid.BlockSync.Remember(dim, cc, cr, "")
            end
        end
        if Grid.Actions then Grid.Actions.shared = prevShared end
        if type(Grid.Sound) == "table" and type(Grid.Sound.Block) == "function" then
            MCF_Invoke(Grid.Sound.Block, "place", Blocks.IdOf(patternIr), pc, midRow)
        end
        local rec = G.SpawnAt(wx, wy, { dim = dim, facing = 1 })
        LogLine("pattern built at " .. tostring(pc) .. "," .. tostring(pr) .. " mob=" .. tostring(rec and rec.id))
        return rec ~= nil
    end
    local ok, done = pcall(Blocks.WithViewDim, dim, Run)
    return ok and done == true
end
-- 判断方块 id 是否为可自然生长的草方块
local function GrassAt(id)
    if type(Blocks) ~= "table" then return false end
    if type(Blocks.IsGrassType) == "function" then
        local ok, yes = pcall(Blocks.IsGrassType, id)
        if ok and yes ~= nil then return yes == true end
    end
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    return type(def) == "table" and (def.grass == true or def.name == "grass")
end
-- 沿天空方向扫描指定列最上方实心方块的位置与类型
local function SurfaceColumn(col, rows)
    local sky = UpSign()
    if sky < 0 then
        for r = 0, rows - 1 do
            if Blocks.IsSolid(col, r) then
                return r, Blocks.At(col, r)
            end
        end
    else
        for r = rows - 1, 0, -1 do
            if Blocks.IsSolid(col, r) then
                return r, Blocks.At(col, r)
            end
        end
    end
    return nil, 0
end
-- 收集主世界存活的自然村民列表（按 id 排序）
local function VillageCandidates()
    local out = {}
    if type(MCFMob) ~= "table" or type(MCFMob.Sorted) ~= "function" then return out end
    local ids, box = MCFMob.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if type(rec) == "table" and rec.alive == true and rec.tag == "villager" and MCFMob.DimOf(rec) == 0 then
            out[#out + 1] = rec
        end
    end
    return out
end
-- 周期性检查村民附近是否有僵尸，满足概率则在附近生成守护铁傀儡
local function StepVillageGuard(frame)
    local vc = Cfg().village
    if type(vc) ~= "table" then return end
    local checkFrames = math.max(25, math.floor(Num(vc.checkFrames, 50)))
    if frame % checkFrames ~= 0 then return end
    if type(data) ~= "table" then return end
    local st = data.mcfGolemState
    if type(st) ~= "table" then
        st = { cooldowns = {} }
        data.mcfGolemState = st
    end
    st.cooldowns = st.cooldowns or {}
    local villagers = VillageCandidates()
    if #villagers == 0 then return end
    local unit = CellSize()
    local scanR = Num(vc.scanRadius, 16) * unit
    local guardR = Num(vc.guardRadius, 26) * unit
    local maxNearby = math.floor(Num(vc.maxNearbyGolems, 2))
    local rows = tonumber(Grid and Grid.Grid and Grid.Grid.rows) or 0
    local originX = tonumber(Grid and Grid.Grid and Grid.Grid.originX) or 0
    local up = UpSign()
-- 执行十字结构匹配与生成结算
    local function Run()
        for i = 1, #villagers do
            local v = villagers[i]
            local vx, vy = tonumber(v.x), tonumber(v.y)
            if vx ~= nil and vy ~= nil then
                local vKey = tostring(math.floor(vx / unit)) .. "," .. tostring(math.floor(vy / unit))
                local coolUntil = tonumber(st.cooldowns[vKey]) or 0
                if frame >= coolUntil then
                    local hasThreat = false
                    local ids, box = MCFMob.Sorted()
                    for j = 1, #ids do
                        local m = box.list[ids[j]]
                        if type(m) == "table" and m.alive == true and m.tag == "monster" and MCFMob.DimOf(m) == 0 then
                            local mx, my = tonumber(m.x), tonumber(m.y)
                            if mx ~= nil and my ~= nil then
                                local dx, dy = mx - vx, my - vy
                                if dx * dx + dy * dy <= scanR * scanR then
                                    hasThreat = true
                                    break
                                end
                            end
                        end
                    end
                    if hasThreat then
                        local nearby = 0
                        local allIds, allBox = MCFMob.Sorted()
                        for j = 1, #allIds do
                            local g = allBox.list[allIds[j]]
                            if G.IsGolem(g) and MCFMob.DimOf(g) == 0 then
                                local gx, gy = tonumber(g.x) or vx, tonumber(g.y) or vy
                                local dx, dy = gx - vx, gy - vy
                                if dx * dx + dy * dy <= guardR * guardR then nearby = nearby + 1 end
                            end
                        end
                        if nearby < maxNearby and type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
                            local roll = MCFRandPool.Take()
                            local chance = tonumber(vc.chance) or 0.3
                            if roll < chance then
                                local loDist = math.floor(Num(vc.minSpawnDist, 4))
                                local hiDist = math.max(loDist + 1, math.floor(Num(vc.maxSpawnDist, 8)))
                                local offsets = {}
                                local nOff = 2 * hiDist + 1
                                local used = {}
                                for _ = 1, nOff do
                                    offsets[#offsets + 1] = MCFRandPool.TakeInt(-hiDist, hiDist)
                                end
                                local vCol = Grid.Grid.CellFromWorld(vx, vy)
                                for k = 1, #offsets do
                                    local oc = offsets[k]
                                    if math.abs(oc) >= loDist and math.abs(oc) <= hiDist and not used[oc] then
                                        used[oc] = true
                                        local col = vCol + oc
                                        if col >= 2 and col < (tonumber(Grid.Grid.columns) or 0) - 2 then
                                            local sRow = SurfaceColumn(col, rows)
                                            if sRow ~= nil and GrassAt(Blocks.At(col, sRow)) then
                                                local cellY = sRow + up
                                                if IsAirCell(col, sRow + up) and IsAirCell(col, sRow + 2 * up) then
                                                    local wy = Blocks.SolidTopY(sRow, Blocks.SolidHeight(col, sRow), up)
                                                    local wx = originX + (col + 0.5) * unit
                                                    if wy ~= nil and cellY ~= nil then
                                                        G.SpawnAt(wx, wy, { dim = 0, facing = (oc < 0) and 1 or -1 })
                                                        st.cooldowns[vKey] = frame + math.floor(Num(vc.cooldownFrames, 400))
                                                        LogLine("village guardian spawned col=" .. tostring(col) .. " frame=" .. tostring(frame))
                                                        break
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            else
                                st.cooldowns[vKey] = frame + math.floor(checkFrames * 4)
                            end
                        end
                    end
                end
            end
        end
    end
    if type(Blocks) == "table" and type(Blocks.WithViewDim) == "function" and rows > 0 then
        pcall(Blocks.WithViewDim, 0, Run)
    end
end
-- 物理帧入口：驱动村庄护卫检测与尸体回收
function G.Update(frame)
    if not G.Ensure() then return end
    if type(data) ~= "table" or type(data.mcfFrame) ~= "number" then return end
    local f = math.floor(Num(frame, 0))
    local modeId = (type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function") and Grid.Mode.Current() or "survival"
    if modeId == "bedwars" then return end
    StepVillageGuard(f)
    if f % 100 == 0 then G.Sweep(f) end
end
-- 回收已死亡超过展示时长的铁傀儡共享记录
function G.Sweep(frame)
    local list = (type(data) == "table" and type(data.mcfMobs) == "table") and data.mcfMobs.list or nil
    if type(list) ~= "table" then return end
    local f = math.floor(tonumber(frame) or 0)
    local drop = nil
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.def == DEF_ID and rec.alive ~= true then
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
        MCF_Invoke(MCFMob.Despawn, drop[i])
    end
end
