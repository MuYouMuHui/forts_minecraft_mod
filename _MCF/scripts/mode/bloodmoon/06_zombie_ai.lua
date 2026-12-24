-- scripts/mode/bloodmoon/06_zombie_ai.lua —— 僵尸 AI：执行寻路计划（走 / 挖 / 垫 / 搭高） + 贴脸攻击 + 刷怪入口
-- 行为链：
--   ① 目标：最近玩家（无限索敌）；没有玩家时走基地中线。
--   ② 贴脸 + 视线通畅 + 同一高度带 → 交 MCFMob.Attack 结算（手持斧头的暴击在 KindCfg 里乘好）。
--   ③ 否则按 05_pathfind 的计划动作执行：
--      walk / stepup / fall → 朝目标格中心走（台阶与落差分给物理）；
--      dig → 站定拍方块（伤害按"玩家空手挖这块要多久"反推，工具对口更快）；
--      place → 站定垫方块；tower → 往自己脚下垫一块，被地面纠正顶上去（贴墙翻越）。
--   ④ 脱困三级阶梯（按连续无进展帧数升级，仅本地状态）：
--      第 0 级正常不挖队友块；第 1 级卡住扩大预算绕远路；第 2 级仍困死解锁挖其他僵尸放置的块。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
-- 血月 AI 参数（config/bloodmoon.lua 的 BM.AI）
local function AICfg()
    local cfg = B.Config()
    local ai = (type(cfg) == "table") and cfg.AI or nil
    return type(ai) == "table" and ai or {}
end
B.AICfg = AICfg
-- 每种怪的属性（从 config/bloodmoon.lua 读，乘当前难度）
-- 带 _axe 后缀的是"手持斧头"的僵尸变体：面板同普通僵尸，只是近战伤害乘暴击倍率
local function KindCfg(tag)
    local cfg = B.Config()
    local mul = B.DiffMul()
    local key = tostring(tag or "bm_zombie")
    local base = string.gsub(key, "_axe$", "")
    if base == "bm_boss" then
        local c = cfg.Boss or {}
        return {
            hp = math.floor((tonumber(c.hp) or 520) * (mul.hp or 1) + 0.5),
            speed = (tonumber(c.speed) or 1.5) * (mul.speed or 1),
            dmg = (tonumber(c.dmg) or 13) * (mul.dmg or 1),
            range = tonumber(c.attackRange) or 2.0,
            interval = tonumber(c.attackInterval) or 1.0,
        }
    elseif base == "bm_golem" then
        local c = cfg.Golem or {}
        return {
            hp = math.floor((tonumber(c.hp) or 100) * (mul.hp or 1) + 0.5),
            speed = (tonumber(c.speed) or 1.2) * (mul.speed or 1),
            dmg = (tonumber(c.dmg) or 7) * (mul.dmg or 1),
            range = tonumber(c.attackRange) or 1.8,
            interval = tonumber(c.attackInterval) or 1.2,
        }
    end
    local c = cfg.Zombie or {}
    local dmg = (tonumber(c.dmg) or 4) * (mul.dmg or 1)
    if key ~= base then
        local ai = AICfg()
        local tc = (type(ai.Tool) == "table") and ai.Tool or {}
        dmg = dmg * (tonumber(tc.CritMul) or 1.5)
    end
    return {
        hp = math.floor((tonumber(c.hp) or 20) * (mul.hp or 1) + 0.5),
        speed = (tonumber(c.speed) or 1.5) * (mul.speed or 1),
        dmg = dmg,
        range = tonumber(c.attackRange) or 1.3,
        interval = tonumber(c.attackInterval) or 1.0,
    }
end
B.KindCfg = KindCfg
-- 每只怪的本地运行状态（不进 data，不占同步体积）
local function StateOf(rec, frame)
    local id = tostring(rec.id or "?")
    local st = B.aiState[id]
    if type(st) ~= "table" then
        st = { lastX = tonumber(rec.x) or 0, stuck = 0, frame = tonumber(frame) or 0,
            progFrame = tonumber(frame) or 0, progX = tonumber(rec.x) or 0,
            progY = tonumber(rec.y) or 0, progRow = nil, escapeStage = 0 }
        B.aiState[id] = st
    end
    st.frame = tonumber(frame) or st.frame or 0
    if st.progFrame == nil then st.progFrame = st.frame end
    if st.escapeStage == nil then st.escapeStage = 0 end
    return st
end
-- 按连续无进展帧数推进入脱困等级（0 正常 / 1 绕远路 / 2 解锁拆队友块）；位置一推进就回落第 0 级
-- 连续挥镐挖掘中（busyDig）冻结当前档位：既不在挖普通方块时误升解锁，也不在拆队友块途中掉回保护
local function UpdateEscapeStage(st, rec, row, unit, frame, ai)
    local p = (type(ai.Path) == "table") and ai.Path or {}
    local stuckLimit = math.max(15, math.floor(tonumber(p.StuckFrames) or 35))
    local unlockLimit = math.max(stuckLimit + 10, math.floor(tonumber(p.UnlockAfterFrames) or 90))
    local px = tonumber(st.progX) or (tonumber(rec.x) or 0)
    local py = tonumber(st.progY) or (tonumber(rec.y) or 0)
    local movedAnchor = math.abs((tonumber(rec.x) or 0) - px) + math.abs((tonumber(rec.y) or 0) - py)
    local rowChanged = (st.progRow ~= nil and row ~= nil and row ~= st.progRow)
    if movedAnchor >= unit * 1.5 or rowChanged then
        st.progFrame = frame
        st.progX = rec.x
        st.progY = rec.y
        st.progRow = row
    end
    local digActive = math.max(30, math.floor(tonumber(p.DigActiveFrames) or 90))
    if st.lastDigFrame ~= nil and (frame - tonumber(st.lastDigFrame)) <= digActive then
        return st.escapeStage
    end
    local trapped = math.max(0, frame - (tonumber(st.progFrame) or frame))
    local stage = 0
    if trapped >= unlockLimit then
        stage = 2
    elseif trapped >= stuckLimit then
        stage = 1
    end
    if stage ~= (tonumber(st.escapeStage) or 0) then
        st.escapeStage = stage
        B.plans[tostring(rec.id or "?")] = nil
    end
    return st.escapeStage
end
-- 注册怪 def（懒加载：MCFMob 注册表会在重载后清空，每次进局都补一遍）
-- bm_zombie_axe 单独一份 def，是因为近战伤害取自 def.attackDamage（受击端结算），
-- 没办法按单只怪覆盖，只能把"斧头暴击"固化成一条 def。
function B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterHostile) ~= "function" then return false end
    local ai = AICfg()
    local fall = (type(ai.Fall) == "table") and ai.Fall or {}
    local stepDown = math.max(1, math.floor(tonumber(fall.StepDownCells) or 3))
    local tags = { "bm_zombie", "bm_zombie_axe", "bm_golem", "bm_boss" }
    for i = 1, #tags do
        local tag = tags[i]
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
                stepDownCells = stepDown,    -- 允许直接从墙顶跳下来（旧值 3 会站在边缘不敢动）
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
-- 计划里某一步作废（方块已没 / 已经垫上 / 额度用完）：直接跳到下一步
local function SkipAction(rec, plan, def)
    plan.idx = (tonumber(plan.idx) or 1) + 1
    rec.wantX = rec.x
    rec.anim = def.anims.idle
    return true
end
-- 通用 AI：计划执行 + 贴脸攻击
function B.ZombieBehavior(rec, def, env)
    if type(rec) ~= "table" or type(def) ~= "table" or type(def.anims) ~= "table" then return end
    local unit = math.max(1, (env ~= nil and tonumber(env.unit)) or B.Unit())
    local frame = (env ~= nil and tonumber(env.frame)) or (tonumber(data and data.mcfFrame) or 0)
    local tag = tostring(rec.tag or def.id or "bm_zombie")
    local kc = KindCfg(tag)
    local ai = AICfg()
    local pcfg = (type(ai.Place) == "table") and ai.Place or {}
    rec.bmDmg = kc.dmg
    rec.target = nil -- 只有本帧贴脸攻击时才写入受击目标
    local st = StateOf(rec, frame)
    local moved = math.abs((tonumber(rec.x) or 0) - (tonumber(st.lastX) or 0))
    st.lastX = tonumber(rec.x) or 0
    -- 目标：最近玩家；没有玩家 → 基地中线（地图中央地表）
    local pid, px, py = nil, nil, nil
    if env ~= nil and type(env.nearest) == "function" then
        local ok, a, b, c = pcall(env.nearest)
        if ok then pid, px, py = a, b, c end
    end
    local tx, ty = px, py
    if tx == nil or ty == nil then
        local cols = B.Cols()
        local midCol = math.floor(cols / 2)
        tx, ty = B.WorldOf(midCol, B.SurfaceRow(midCol))
        pid = nil
    end
    if tx == nil or ty == nil then
        rec.anim = def.anims.idle
        return
    end
    local col, row = B.FeetCell(rec.x, rec.y)
    local tc, tr = B.FeetCell(tx, ty)
    if col == nil or tc == nil then
        rec.anim = def.anims.idle
        return
    end
    local dx = tx - rec.x
    if math.abs(dx) > unit * 0.05 then
        rec.facing = (dx > 0) and 1 or -1
    end
    local dist = math.abs(dx)
    local dyCells = math.abs((tonumber(ty) or rec.y) - rec.y) / unit
    local attackPx = kc.range * unit
    local sight = ai.Sight or {}
    local reachDy = tonumber(sight.AttackDy) or 2.2
    -- 贴脸：范围够 + 高度带够 + 中间没有方块挡着，才出刀（隔墙不出刀，交给挖）
    local clearLine = false
    if pid ~= nil and dist <= attackPx and dyCells <= reachDy then
        clearLine = B.LineClear(col, row, tc, tr)
    end
    -- 定期发起拾取请求（只有结算端发共同事件，实际拾取在共同事件里全端同步结算）
    local pickCfg = (type(ai.Pick) == "table") and ai.Pick or {}
    if pickCfg.Enabled ~= false and (tag == "bm_zombie" or tag == "bm_zombie_axe" or rec.bmTag == "bm_zombie")
        and B.IsAuthority() and type(B.RequestItemPickup) == "function" then
        local interval = math.max(4, math.floor(tonumber(pickCfg.RetryFrames) or 12))
        local slot = tonumber(string.match(tostring(rec.id), "(%d+)$")) or 0
        if (math.floor(frame) + slot) % interval == 0 then
            B.RequestItemPickup(rec.id)
        end
    end
    if clearLine then
        st.escapeStage = 0
        st.progFrame = frame
        rec.target = pid
        if type(MCFMob) == "table" and type(MCFMob.Attack) == "function" then
            MCFMob.Attack(rec, def, env, tx)
        end
        rec.bmTargetPid = pid
        return
    end
    -- 取计划（按本地脱困档位带 detour / allowMobDig；同一帧搜索条数受预算上限保护）
    local escapeStage = UpdateEscapeStage(st, rec, row, unit, frame, ai)
    local allowMobDig = (escapeStage >= 2)
    local detour = (escapeStage >= 1)
    local plan = B.GetPlan(rec, tx, ty, frame, { detour = detour, allowMobDig = allowMobDig })
    local act = nil
    if plan ~= nil then act = B.PlanStep(plan, col, row) end
    if act == nil then
        B.plans[tostring(rec.id or "?")] = nil
        rec.wantX = rec.x
        rec.anim = def.anims.idle
        rec.bmTargetPid = pid
        return
    end
    -- 冲锋中的 Boss：速度再放开
    local speed = kc.speed
    if rec.bmCharging == true then
        local bc = B.Config().Boss or {}
        speed = (tonumber(bc.chargeSpeed) or speed * 2) * 1.2
    end
    local stepLen = speed * unit / 25
    -- 非挖掘动作卡在同一步超过约 2 秒没做完（如放置点被队友身体挡住）：弃计划让脱困阶梯接管
    local actKey = tostring(act.kind) .. ":" .. tostring(plan.idx) .. ":" .. tostring(act.c) .. ":" .. tostring(act.r)
    if st.actKey ~= actKey then
        st.actKey = actKey
        st.actFrames = 1
    else
        st.actFrames = (tonumber(st.actFrames) or 0) + 1
    end
    if (act.kind == "place" or act.kind == "tower") and st.actFrames > 50
        or (act.kind == "dig" and st.actFrames > 160) or (act.kind == "jump" and st.actFrames > 45) then
        B.plans[tostring(rec.id or "?")] = nil
        rec.wantX = rec.x
        rec.anim = def.anims.idle
        return
    end
    local function WalkTo(targetX)
        local delta = targetX - rec.x
        if math.abs(delta) < unit * 0.06 then
            rec.wantX = rec.x
            return
        end
        local len = stepLen
        if len > math.abs(delta) then len = math.abs(delta) end
        rec.wantX = rec.x + ((delta > 0) and 1 or -1) * len
        rec.facing = (delta > 0) and 1 or -1
    end
    -- 站到某格中心附近：先对齐横向，再原地干活
    local function FaceCell(bx)
        local toCell = bx - rec.x
        if math.abs(toCell) > unit * 1.5 then
            WalkTo(bx)
            return false
        end
        rec.wantX = rec.x
        if math.abs(toCell) > unit * 0.05 then
            rec.facing = (toCell > 0) and 1 or -1
        end
        return true
    end
    if act.kind == "dig" then
        local function UsableDigCell(c, r)
            c, r = tonumber(c), tonumber(r)
            if c == nil or r == nil then return false end
            if not B.SolidAt(c, r) then return false end
            if type(B.CanMobDigCell) == "function" then
                return B.CanMobDigCell(c, r, rec.id, allowMobDig) == true
            end
            if type(B.IsMobPlacedBlock) == "function" and B.IsMobPlacedBlock(c, r) then return false end
            return true
        end
        local dc, dr = tonumber(act.dc1), tonumber(act.dr1)
        if not UsableDigCell(dc, dr) then
            dc, dr = tonumber(act.dc2), tonumber(act.dr2)
        end
        if not UsableDigCell(dc, dr) then
            local anySolid = B.SolidAt(tonumber(act.dc1) or -1, tonumber(act.dr1) or -1)
                or B.SolidAt(tonumber(act.dc2) or -1, tonumber(act.dr2) or -1)
            -- 挡路块已挖穿但人还没站在落点：落点高 1 格且垫块还在则走进靠物理上台阶；
            -- 偏离过远 / 无法踏上则丢弃整条计划从当前位置重算（不盲目跳步越落越后）
            if not anySolid and B.SolidAt(act.c, act.r) ~= true then
                if col == act.c and row == act.r then
                    return SkipAction(rec, plan, def)
                end
                local landX = B.CellCenterX(act.c)
                local canStepInto = (act.r == row - 1) and B.SolidAt(act.c, act.r + 1)
                local canDropIn = (act.r >= row) and (act.r - row <= 10) and B.SolidAt(act.c, act.r + 1)
                if landX ~= nil and math.abs(act.c - col) <= 2 and (canStepInto or canDropIn) then
                    WalkTo(landX)
                    rec.anim = def.anims.walk
                    rec.bmTargetPid = pid
                    return
                end
                B.plans[tostring(rec.id or "?")] = nil
                rec.wantX = rec.x
                rec.anim = def.anims.idle
                return
            end
            if anySolid and type(B.CanMobDigCell) == "function" then
                if not B.CanMobDigCell(act.dc1, act.dr1, rec.id, allowMobDig)
                    or not B.CanMobDigCell(act.dc2, act.dr2, rec.id, allowMobDig) then
                    B.plans[tostring(rec.id or "?")] = nil
                end
            end
            return SkipAction(rec, plan, def)
        end
        local bx = B.CellCenterX(dc)
        if bx == nil then
            rec.anim = def.anims.idle
            return
        end
        local toBlock = bx - rec.x
        if math.abs(toBlock) > unit * 1.2 then
            WalkTo(bx)
        else
            rec.wantX = rec.x
            rec.facing = (toBlock > 0) and 1 or -1
        end
        -- 单格认领：别的队友正在挖这格时先让位等它挖开，不抢同一格
        local digCfg = ai.Dig or {}
        local claimFrames = math.max(5, math.floor(tonumber(digCfg.ClaimFrames) or 25))
        if type(B.DigClaimFree) == "function"
            and not B.DigClaimFree(dc, dr, rec.id, frame, claimFrames) then
            st.stuck = 0
            rec.anim = def.anims.idle
            rec.bmTargetPid = pid
            return
        end
        -- 挖掘中保留当前脱困档位；只在真正挥镐出手时记 lastDigFrame
        if rec.cd <= 0 and math.abs(toBlock) <= unit * 1.45 then
            st.lastDigFrame = frame
            rec.cd = math.max(1, math.floor((tonumber(digCfg.Interval) or 0.85) * 25))
            -- 单下伤害按"玩家空手挖这块要多久"反推；工具对口再乘挖掘速度倍率
            local dmg = nil
            if type(B.DigDamage) == "function" then
                dmg = B.DigDamage(dc, dr, rec.bmTool)
            end
            if dmg == nil then
                dmg = (tonumber(rec.bmDmg) or 5) * (tonumber(digCfg.DamageMul) or 1.2)
            end
            if B.IsAuthority() and type(B.RequestBlockHit) == "function" then
                B.RequestBlockHit(dc, dr, dmg, rec.id, allowMobDig)
            end
        end
        st.stuck = 0
        rec.anim = def.anims.attack or def.anims.walk
        rec.bmTargetPid = pid
        return
    end
    local function NextCarryBlock()
        if type(B.PackPeek) == "function" then return B.PackPeek(rec) end
        return nil
    end
    if act.kind == "place" then
        local pc, pr = tonumber(act.pc), tonumber(act.pr)
        if pc == nil then return SkipAction(rec, plan, def) end
        if not B.PlaceAllowed() then return SkipAction(rec, plan, def) end
        if (tonumber(rec.bmDirt) or 0) <= 0 then return SkipAction(rec, plan, def) end
        local name = B.BlockNameAt(pc, pr)
        if name ~= "" and name ~= "air" then return SkipAction(rec, plan, def) end
        local bx = B.CellCenterX(pc)
        if bx == nil then
            rec.anim = def.anims.idle
            return
        end
        if not FaceCell(bx) then
            st.stuck = 0
            rec.anim = def.anims.walk
            rec.bmTargetPid = pid
            return
        end
        if rec.cd <= 0 then
            rec.cd = math.max(1, math.floor((tonumber(pcfg.Interval) or 0.6) * 25))
            if B.IsAuthority() and type(B.RequestBlockPlace) == "function" then
                B.RequestBlockPlace(pc, pr, rec.id, { block = NextCarryBlock() })
            end
        end
        st.stuck = 0
        rec.anim = def.anims.attack or def.anims.walk
        rec.bmTargetPid = pid
        return
    end
    if act.kind == "tower" then
        -- 搭高：往自己脚下那格垫一块，物理纠正会把身体顶到上一格
        local pc, pr = tonumber(act.pc), tonumber(act.pr)
        if pc == nil or pr == nil then return SkipAction(rec, plan, def) end
        if not B.PlaceAllowed() then return SkipAction(rec, plan, def) end
        if (tonumber(rec.bmDirt) or 0) <= 0 then return SkipAction(rec, plan, def) end
        local name = B.BlockNameAt(pc, pr)
        if name ~= "" and name ~= "air" then return SkipAction(rec, plan, def) end
        local bx = B.CellCenterX(pc)
        if bx == nil then
            rec.anim = def.anims.idle
            return
        end
        -- 必须站得够正：垫的格就是自己脚下这一格，偏太多会垫到隔壁
        if math.abs(bx - rec.x) > unit * 0.4 then
            WalkTo(bx)
            st.stuck = 0
            rec.anim = def.anims.walk
            rec.bmTargetPid = pid
            return
        end
        rec.wantX = rec.x
        if rec.cd <= 0 then
            rec.cd = math.max(1, math.floor((tonumber(pcfg.Interval) or 0.6) * 25))
            if B.IsAuthority() and type(B.RequestBlockPlace) == "function" then
                B.RequestBlockPlace(pc, pr, rec.id, { tower = true, block = NextCarryBlock() })
            end
        end
        st.stuck = 0
        rec.anim = def.anims.attack or def.anims.walk
        rec.bmTargetPid = pid
        return
    end
    if act.kind == "jump" then
        -- 跳跃：向落点横向推进，在地面且未起跳时注入与玩家同源的起跳速度（mobs StepPhysicsIn 读取 rec.vy/grounded）
        local landX = B.CellCenterX(act.c)
        if landX == nil then return SkipAction(rec, plan, def) end
        local dir = (act.c >= col) and 1 or -1
        WalkTo(landX + dir * unit * 0.35)
        rec.anim = def.anims.walk
        if rec.grounded ~= false and (tonumber(rec.vy) or 0) == 0 then
            local lastJ = tonumber(st.lastJumpFrame) or -999
            if frame - lastJ >= 12 then
                local stg = (type(MCFActors) == "table" and type(MCFActors.Settings) == "table")
                    and tonumber(MCFActors.Settings.jumpSpeed) or 15
                local up = -1
                if type(MCFActors) == "table" and type(MCFActors.Control) == "table"
                    and type(MCFActors.Control.Up) == "function" then
                    up = tonumber(MCFActors.Control.Up()) or -1
                end
                rec.vy = up * stg * unit
                rec.grounded = false
                st.lastJumpFrame = frame
            end
        end
        rec.bmTargetPid = pid
        return
    end
    -- walk / stepup / fall：朝目标格中心走，台阶与落差分给物理
    -- 已跌落到走类目标下方（如脚下被挖空掉下去）：直接弃计划重算，不顶着墙空走 18 帧
    if (act.kind == "stepup" and act.r < row - 1) or (act.kind == "walk" and math.abs(act.r - row) > 1) then
        B.plans[tostring(rec.id or "?")] = nil
        rec.wantX = rec.x
        rec.anim = def.anims.idle
        return
    end
    local bx = B.CellCenterX(act.c)
    if bx == nil then
        rec.anim = def.anims.idle
        return
    end
    WalkTo(bx)
    rec.anim = def.anims.walk
    rec.bmTargetPid = pid
    -- 防卡死：走类动作连续 18 帧几乎没位移就丢掉计划（下一帧重算时可能换路）
    if moved < unit * 0.01 then
        st.stuck = (tonumber(st.stuck) or 0) + 1
    else
        st.stuck = 0
    end
    if (tonumber(st.stuck) or 0) >= 18 then
        st.stuck = 0
        B.plans[tostring(rec.id or "?")] = nil
    end
end
-- 刷怪共同事件载荷："kind|x|y|hpMulx1000|wave|dirt|tool"
-- dirt = 随身泥土块数；tool = 空字符串 / shovel / pickaxe / axe（斧头走 bm_zombie_axe 那份 def）
function B.OnSpawnEvent(packet)
    local kind, sx, sy, hpMilli, wave, dirtS, toolS = string.match(tostring(packet or ""),
        "^([%w_]+)|([%-%d%.]+)|([%-%d%.]+)|?(%d*)|?(%d*)|?(%d*)|?([%w_]*)$")
    if kind == nil then return false end
    local x = tonumber(sx)
    local y = tonumber(sy)
    if x == nil or y == nil then return false end
    B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return false end
    local tag = (kind == "bm_zombie" or kind == "bm_golem" or kind == "bm_boss") and kind or "bm_zombie"
    local tool = tostring(toolS or "")
    if tool ~= "shovel" and tool ~= "pickaxe" and tool ~= "axe" then tool = "" end
    local dirt = math.max(0, math.floor(tonumber(dirtS) or 0))
    local defTag = tag
    if tag == "bm_zombie" and tool == "axe" then defTag = "bm_zombie_axe" end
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
    local ok, rec = pcall(MCFMob.Spawn, defTag, x, y, {
        behavior = defTag, tag = defTag, hostile = true, dim = 0,
        facing = (x > (B.Cols() * 0.5 * B.Unit() + (Grid.Grid and Grid.Grid.originX or 0))) and -1 or 1,
        hp = hp,
    })
    if not ok or type(rec) ~= "table" then
        B.Log("spawn failed kind=" .. tostring(defTag) .. " err=" .. tostring(rec))
        return false
    end
    rec.bmWave = waveNo
    rec.bmTag = tag
    rec.bmTool = tool
    rec.bmDirt = dirt
    local pack = {}
    for i = 1, dirt do pack[i] = "dirt" end
    rec.bmPack = pack
    rec.bmBuild = (dirt >= 2)   -- 带两块以上的才会主动搭高绕墙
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
        -- 死亡血月怪记录延迟回收，避免共享表越积越多（全端按同一共同帧推进，顺序无关）
        local box = (type(data) == "table") and data.mcfMobs or nil
        local list = (type(box) == "table") and box.list or nil
        if type(list) == "table" and type(MCFMob) == "table"
            and type(MCFMob.Despawn) == "function" then
            local dead = {}
            for id, rec in pairs(list) do
                if type(rec) == "table" and type(rec.tag) == "string"
                    and string.sub(rec.tag, 1, 3) == "bm_" and rec.alive ~= true then
                    if rec.diedFrame == nil then
                        rec.diedFrame = f
                    elseif f - rec.diedFrame > 100 then
                        dead[#dead + 1] = id
                    end
                end
            end
            for i = 1, #dead do MCFMob.Despawn(dead[i]) end
        end
    end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_zombie_ai"] = true
return B