-- scripts/mode/bloodmoon/06_zombie_ai.lua —— 僵尸 AI 行为 + 怪物注册 + 刷怪共同事件入口
-- 行为：朝最近玩家 → 无玩家朝基地中线 → 寻路走一步；被墙挡住就拆方块（07_block_ops）。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

-- 每种怪的属性（从 config/bloodmoon.lua 读，乘当前难度）
local function KindCfg(tag)
    local cfg = B.Config()
    local mul = B.DiffMul()
    if tag == "bm_boss" then
        local c = cfg.Boss or {}
        return {
            hp = math.floor((tonumber(c.hp) or 600) * (mul.hp or 1) + 0.5),
            speed = (tonumber(c.speed) or 2.0) * (mul.speed or 1),
            dmg = (tonumber(c.dmg) or 18) * (mul.dmg or 1),
            range = tonumber(c.attackRange) or 2.0,
            interval = tonumber(c.attackInterval) or 1.0,
        }
    elseif tag == "bm_golem" then
        local c = cfg.Golem or {}
        return {
            hp = math.floor((tonumber(c.hp) or 120) * (mul.hp or 1) + 0.5),
            speed = (tonumber(c.speed) or 1.7) * (mul.speed or 1),
            dmg = (tonumber(c.dmg) or 10) * (mul.dmg or 1),
            range = tonumber(c.attackRange) or 1.8,
            interval = tonumber(c.attackInterval) or 1.1,
        }
    end
    local c = cfg.Zombie or {}
    return {
        hp = math.floor((tonumber(c.hp) or 24) * (mul.hp or 1) + 0.5),
        speed = (tonumber(c.speed) or 2.4) * (mul.speed or 1),
        dmg = (tonumber(c.dmg) or 5) * (mul.dmg or 1),
        range = tonumber(c.attackRange) or 1.4,
        interval = tonumber(c.attackInterval) or 0.8,
    }
end
B.KindCfg = KindCfg

-- 注册三种怪的 def（懒加载：MCFMob 注册表会在重载后清空，每次进局都补一遍）
function B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterHostile) ~= "function" then return false end
    for _, tag in ipairs({ "bm_zombie", "bm_golem", "bm_boss" }) do
        if MCFMob.Def(tag) == nil then
            local kc = KindCfg(tag)
            MCFMob.RegisterHostile(tag, {
                name = tag,
                skin = "monster_zombie",
                hp = kc.hp,
                speed = kc.speed,
                aggroRange = 0,              -- 0 = 无限索敌（血月筑城模式要求全图索敌）
                attackRange = kc.range,
                attackDamage = kc.dmg,
                attackCooldown = math.max(1, math.floor(kc.interval * 25)),
                behavior = tag,
                stepDownCells = 2,
                roamRange = 999,
                anims = {
                    idle = "monster_idle_zombie",
                    walk = "monster_walk_zombie",
                    run = "monster_walk_zombie",
                    attack = "monster_swing_zombie",
                    die = "monster_die_zombie",
                },
            })
        end
        if type(MCFMob.RegisterBehavior) == "function" then
            MCFMob.RegisterBehavior(tag, function(rec, def, env)
                return B.ZombieBehavior(rec, def, env)
            end)
        end
    end
    return true
end

-- 拆挡路的方块：脚部/头部所在格实心就交给 block_ops 扣血
local function TryBreakAhead(rec, col, row, dir, unit, frame)
    if not B.IsAuthority() then return false end
    if type(B.DamageBlock) ~= "function" then return false end
    local cols = B.Cols()
    local nc = col + dir
    if nc < 1 or nc > cols - 2 then return false end
    -- 检查身体高度两格（脚 + 头）：任何一格实心 → 打它
    for dy = 0, -1, -1 do
        local r = row + dy
        if B.IsSolid(nc, r) then
            local dmg = (tonumber(rec.bmDmg) or 5) * (tonumber(rec.bmAttackMul) or 1)
            return B.DamageBlock(nc, r, dmg, rec.id)
        end
    end
    return false
end

-- 通用 AI：寻路 → 贴脸攻击 → 拆墙
function B.ZombieBehavior(rec, def, env)
    local unit = (env ~= nil and tonumber(env.unit)) or B.Unit()
    local frame = (env ~= nil and tonumber(env.f)) or (tonumber(data and data.mcfFrame) or 0)
    local tag = tostring(rec and rec.tag or def.id or "bm_zombie")
    local kc = KindCfg(tag)
    rec.bmDmg = kc.dmg
    -- 目标：最近玩家；没有玩家 → 基地中线（地图中央地表）
    local tx, ty = nil, nil
    local pid, px, py = nil, nil, nil
    if env ~= nil and type(env.nearest) == "function" then
        local ok, pid0, px0, py0 = pcall(env.nearest)
        if ok then pid, px, py = pid0, px0, py0 end
    end
    if px ~= nil and py ~= nil then
        tx, ty = px, py
    else
        local cols = B.Cols()
        local midCol = math.floor(cols / 2)
        tx, ty = B.WorldOf(midCol, B.SurfaceRow(midCol))
    end
    if tx == nil or ty == nil then
        rec.anim = def.anims.idle
        return
    end
    local dx = tx - rec.x
    if math.abs(dx) > unit * 0.05 then
        rec.facing = (dx > 0) and 1 or -1
    end
    local dist = math.abs(dx)
    local dy = math.abs((tonumber(ty) or rec.y) - rec.y)
    local attackPx = kc.range * unit
    -- 已经贴脸且同高度带：走标准攻击（写攻击帧，受击端按记录结算）
    if dist <= attackPx and dy <= unit * 1.8 then
        if type(MCFMob) == "table" and type(MCFMob.Attack) == "function" then
            MCFMob.Attack(rec, def, env, tx)
        end
        rec.bmTargetPid = pid
        return
    end
    -- 寻路一步
    local nx, found = B.StepToward(rec.id, rec.x, rec.y, tx, ty, frame + (rec.seq or 0) % 7, 240)
    if nx == nil then
        rec.anim = def.anims.idle
        return
    end
    local col, row = B.CellOf(rec.x, rec.y)
    -- 冲锋中的 Boss：速度翻倍
    local speed = kc.speed
    if rec.bmCharging == true then
        local bc = B.Config().Boss or {}
        speed = tonumber(bc.chargeSpeed) or speed * 2
    end
    local step = speed * unit / 25
    if rec.bmCharging == true then step = step * 1.2 end
    -- 前方方块挡路：先打墙，停在墙边
    local dir = (dx >= 0) and 1 or -1
    if col ~= nil then
        local wallCol = col + ((nx > rec.x) and 1 or ((nx < rec.x) and -1 or 0))
        if wallCol ~= col and B.IsSolid(wallCol, row) then
            TryBreakAhead(rec, col, row, (nx > rec.x) and 1 or -1, unit, frame)
            rec.wantX = rec.x
            rec.anim = def.anims.attack or def.anims.walk
            return
        end
        if wallCol ~= col and B.IsSolid(wallCol, row - 1) and not B.IsSolid(wallCol, row) then
            -- 头被挡但脚能走：当作可走
        end
    end
    local want = rec.x + dir * math.min(step, math.max(0, dist - attackPx * 0.5))
    -- 若寻路给出的下一步方向与直线不同，以寻路为准
    if nx ~= nil and math.abs(nx - rec.x) > unit * 0.05 then
        want = rec.x + ((nx > rec.x) and 1 or -1) * step
    end
    rec.wantX = want
    rec.anim = def.anims.walk
    rec.bmTargetPid = pid
end

-- 刷怪共同事件载荷："kind|x|y|hpMulx1000|wave"
function B.OnSpawnEvent(packet)
    local kind, sx, sy, hpMilli, wave = string.match(tostring(packet or ""),
        "^([%w_]+)|([%-%d%.]+)|([%-%d%.]+)|?(%d*)|?(%d*)$")
    if kind == nil then return false end
    local x = tonumber(sx)
    local y = tonumber(sy)
    if x == nil or y == nil then return false end
    B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return false end
    local tag = (kind == "bm_zombie" or kind == "bm_golem" or kind == "bm_boss") and kind or "bm_zombie"
    local kc = KindCfg(tag)
    local hpMul = math.max(0.1, (tonumber(hpMilli) or 1000) / 1000)
    local st = B.Shared(false)
    local waveNo = math.max(1, math.floor(tonumber(wave) or 1))
    local hp = math.floor(kc.hp * hpMul + 0.5)
    -- 血月夜僵尸加血（普通夜不变）
    local cfg = B.Config()
    if st ~= nil and st.phase == "bloodmoon" then
        local zc = cfg.Zombie or {}
        local bmMul = (tonumber(zc.bloodmoonHpMul) or 1.6)
        if tag == "bm_zombie" then hp = math.floor(hp * bmMul + 0.5) end
    end
    local ok, rec = pcall(MCFMob.Spawn, tag, x, y, {
        behavior = tag, tag = tag, hostile = true, dim = 0,
        facing = (x > (B.Cols() * 0.5 * B.Unit() + (Grid.Grid and Grid.Grid.originX or 0))) and -1 or 1,
        hp = hp,
    })
    if not ok or type(rec) ~= "table" then
        B.Log("spawn failed kind=" .. tostring(tag) .. " err=" .. tostring(rec))
        return false
    end
    rec.bmWave = waveNo
    rec.bmTag = tag
    if tag == "bm_boss" and type(B.OnBossSpawned) == "function" then
        B.OnBossSpawned(rec)
    end
    return true
end

-- 每帧维护：注册表兜底 + 清理寻路缓存（由 mode.lua 的 Update 调）
local lastEnsureFrame = -9999
function B.UpdateMobs(frame)
    local f = tonumber(frame) or 0
    if f - lastEnsureFrame >= 100 then
        lastEnsureFrame = f
        B.RegisterMobDefs()
        if type(B.PrunePathCache) == "function" then B.PrunePathCache(f) end
    end
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_zombie_ai"] = true
return B