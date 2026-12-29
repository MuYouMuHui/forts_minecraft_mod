-- 血月指挥官的召唤、冲锋和破城重击均按共同物理帧推进。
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
    st.bloodmoonSpawned=true
    st.bossId = rec.id
    st.boss = {
        id = rec.id,
        hp = rec.hp, maxHp = rec.maxHp,
        summonCd = math.floor((tonumber(bc.summonCooldown) or 12) * 25),
        chargeCd = math.floor((tonumber(bc.chargeCooldown) or 18) * 25),
        slamCd=math.floor(bc.slamCooldown*B.FPS),
        phase = 1,
    }
end
-- 每帧推进 Boss 技能（只在结算端触发效果，其余端只同步表现计时）
function B.UpdateBoss(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true or st.bossId == nil or not B.IsNightPhase() then return end
    if B.IsBlockProtected() then return end -- 白天保护期不召唤增援也不重击拆墙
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
    if ratio <= bc.PhaseThree then phase = 3 elseif ratio <= bc.PhaseTwo then phase = 2 end
    boss.phase = phase
    local speedScale = (phase == 3) and bc.PhaseThreeDelay or ((phase == 2) and bc.PhaseTwoDelay or 1.0) -- 阶段冷却倍率
    boss.summonCd = (tonumber(boss.summonCd) or 0) - 1
    boss.chargeCd = (tonumber(boss.chargeCd) or 0) - 1
    -- 按主世界地面确定蓄力中心。
    local function Position() return B.FeetCell(rec.x,rec.y) end
    local col,row=B.InBmDim(0,Position) -- 指挥官脚格
    if col == nil then return end
    -- Boss 拆方块统一走 06_zombie_ai 的单格挖掘，不做范围破坏方块
    -- 召唤：周围刷 3 只僵尸
    if boss.summonCd <= 0 then
        boss.summonCd = math.floor((tonumber(bc.summonCooldown) or 12) * 25 * speedScale)
        local n=math.min(bc.summonCount,B.Config().Director.MaxAlive-B.CountAlive()) -- 剩余兵力名额
        if B.IsAuthority() then
            for i=1,n do
                local side=rec.x<(B.WorldOf(math.floor(B.Cols()/2),0)) and 1 or 2 -- 从战场边缘增援
                local vent=B.SpawnVentFor((st.lastSpawnSeq or 0)+i+side) -- 复用合法出生区域
                local kind=i==1 and "bm_sapper" or (phase==3 and "bm_scout" or "bm_zombie") -- 残血加快增援
                B.RequestSpawn(kind,vent,1,st.night)
            end
        end
        boss.lastSummon = frame
    end
    -- 冲锋：按锁定目标判定距离，移动由个体行为执行。
    local target=B.PlayerRecord(rec.bmTargetPid) -- 当前锁定目标
    local near=target and target.x and math.abs(target.x-rec.x)<=B.Unit()*bc.chargeRange -- 进入攻城范围
    local up=B.UpSign() -- 天空方向
    local front=col+rec.facing -- 正前方
    boss.slamCd=(boss.slamCd or 0)-1
    if boss.slamAt and frame>=boss.slamAt then
        -- 落锤锁定预警时的墙面，不伤脚下地基。
        local function Breach()
            for x=-bc.slamRadius,bc.slamRadius do
                for h=0,bc.slamRadius-math.abs(x) do
                    local c,r=boss.slamC+x,boss.slamR+h*up -- 命中的格
                    if B.CanMobDigCell(c,r,rec.id,false) then B.ApplyBlockDamage(c,r,bc.slamDamage,rec.id,true) end
                end
            end
        end
        if math.abs(col-boss.slamC)<=bc.slamRadius and math.abs(row-boss.slamR)<=1 then B.InBmDim(0,Breach) end
        boss.slamAt=nil
        boss.slamCd=math.floor(bc.slamCooldown*B.FPS*speedScale)
    end
    if boss.chargeAt and frame>=boss.chargeAt then
        boss.chargeAt=nil
        boss.chargingUntil=frame+math.floor(B.FPS*bc.chargeSeconds)
        boss.chargeCd=math.floor(bc.chargeCooldown*B.FPS*speedScale)
    end
    rec.bmCharging=(boss.chargingUntil or 0)>frame
    if not boss.slamAt and not boss.chargeAt and not rec.bmCharging then
        -- 检查主世界墙面，避开客户端预放置的方块。
        local function Wall() return B.SolidAt(front,row) or B.SolidAt(front,row+up) end
        if boss.slamCd<=0 and B.InBmDim(0,Wall) then
            boss.slamC,boss.slamR=front,row
            boss.slamAt=frame+math.floor(bc.slamWarning*B.FPS)
            B.NotifyText("bm_slam","Commander: breach!","bm_slam")
        elseif near and boss.chargeCd<=0 then
            boss.chargeAt=frame+math.floor(bc.chargeWarning*B.FPS)
            B.NotifyText("bm_charge","Commander: charge!","bm_charge")
        end
    end
end
-- HUD 生命百分比。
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
