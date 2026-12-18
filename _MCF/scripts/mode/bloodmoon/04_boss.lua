-- scripts/mode/bloodmoon/04_boss.lua —— 血月指挥官（Boss）：重击 / 召唤 / 冲锋
-- Boss 记录在 data.mcfBloodmoon.boss（由 OnSpawnEvent 创建时写入），技能冷却也在共享状态里，
-- 由血量阈值依次触发；实际伤害结算通过 07_block_ops（拆墙）与 06_zombie_ai（追人）。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

local function BossRec(st)
    if st == nil or st.bossId == nil then return nil end
    if type(MCFMob) ~= "table" or type(MCFMob.Get) ~= "function" then return nil end
    local ok, rec = pcall(MCFMob.Get, st.bossId)
    if ok and type(rec) == "table" and rec.alive ~= false then return rec end
    return nil
end

-- Boss 初始化（OnSpawnEvent 生成成功后调用）
function B.OnBossSpawned(rec)
    local st = B.Shared(false)
    if st == nil or type(rec) ~= "table" then return end
    local bc = B.Config().Boss or {}
    st.bossId = rec.id
    st.boss = {
        id = rec.id,
        hp = rec.hp, maxHp = rec.maxHp,
        slamCd = tonumber(bc.slamCooldown) or 8,
        summonCd = tonumber(bc.summonCooldown) or 12,
        chargeCd = tonumber(bc.chargeCooldown) or 18,
        phase = 1,
    }
end

-- 每帧推进 Boss 技能（只在结算端触发效果，其余端只同步表现计时）
function B.UpdateBoss(frame)
    local st = B.Shared(false)
    if st == nil or st.bossId == nil then return end
    local rec = BossRec(st)
    if rec == nil then
        st.boss = nil
        st.bossId = nil
        return
    end
    local bc = B.Config().Boss or {}
    local boss = st.boss or {}
    st.boss = boss
    boss.id = rec.id
    boss.hp = rec.hp
    boss.maxHp = rec.maxHp
    -- 血量阶段：≤ 66% 二阶段（技能更快），≤ 33% 三阶段
    local ratio = (tonumber(rec.hp) or 0) / math.max(1, tonumber(rec.maxHp) or 1)
    local phase = 1
    if ratio <= 0.33 then phase = 3 elseif ratio <= 0.66 then phase = 2 end
    boss.phase = phase
    local speedScale = (phase == 3) and 0.6 or ((phase == 2) and 0.8 or 1.0)
    boss.slamCd = (tonumber(boss.slamCd) or 0) - 1
    boss.summonCd = (tonumber(boss.summonCd) or 0) - 1
    boss.chargeCd = (tonumber(boss.chargeCd) or 0) - 1
    local col, row = B.CellOf(rec.x, rec.y)
    if col == nil then return end
    -- 重击：砸碎周围方块 + 范围伤害
    if boss.slamCd <= 0 then
        boss.slamCd = math.floor((tonumber(bc.slamCooldown) or 8) * 25 * speedScale)
        local radius = tonumber(bc.slamRadius) or 3
        local dmg = (tonumber(bc.slamDamage) or 14) * (tonumber(B.DiffMul().dmg) or 1)
        if B.IsAuthority() and type(B.SlamBlocks) == "function" then
            B.SlamBlocks(col, row, radius, dmg * 2)
        end
        boss.lastSlam = frame
    end
    -- 召唤：周围刷 3 只僵尸
    if boss.summonCd <= 0 then
        boss.summonCd = math.floor((tonumber(bc.summonCooldown) or 12) * 25 * speedScale)
        local n = tonumber(bc.summonCount) or 3
        if B.IsAuthority() then
            for i = 1, n do
                local side = (i % 2 == 0) and 1 or -1
                local v = { col = col + side * (2 + i), row = B.SurfaceRow(col + side * (2 + i)) }
                if type(B.RequestSpawn) == "function" then B.RequestSpawn("bm_zombie", v, 1, tonumber(st.night) or 1) end
            end
        end
        boss.lastSummon = frame
    end
    -- 冲锋：给物理意图一个朝向基地的推力标记（06_zombie_ai 读取）
    if boss.chargeCd <= 0 then
        boss.chargeCd = math.floor((tonumber(bc.chargeCooldown) or 18) * 25 * speedScale)
        boss.chargingUntil = frame + 25 * 2
        boss.lastCharge = frame
    end
    rec.bmCharging = (boss.chargingUntil ~= nil and frame < boss.chargingUntil) or nil
end

-- 给 HUD 用：Boss 血条百分比（没 Boss 返回 nil）
function B.BossPercent()
    local st = B.Shared(false)
    if st == nil or type(st.boss) ~= "table" then return nil end
    local hp = tonumber(st.boss.hp) or 0
    local maxHp = math.max(1, tonumber(st.boss.maxHp) or 1)
    return math.max(0, math.min(100, math.floor(hp / maxHp * 100 + 0.5)))
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_boss"] = true
return B