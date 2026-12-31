-- scripts/mode/bloodmoon/06_zombie_ai.lua —— 僵尸 AI：执行寻路计划（走 / 挖 / 垫 / 搭高） + 贴脸攻击 + 刷怪入口
-- 共同帧按目标和地形执行计划。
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
local function KindCfg(tag, scaleMul)
    local cfg,mul,scale=B.Config(),B.DiffMul(),B.MobScale() -- 模式参数、当前难度与全局怪物倍率
    local key=tostring(tag or "bm_zombie") -- 含工具的类型
    local base=key:gsub("_axe$","") -- 基础兵种
    local c=cfg[cfg.Roster[base] or "Zombie"] -- 兵种面板
    local mobMul=(scaleMul or 1)*scale.Dmg -- 人数×难度系数 × 全局怪物伤害倍率
    local dmg=c.dmg*mobMul -- 当前近战伤害
    if key~=base then dmg=dmg*cfg.AI.Tool.CritMul end
    local hpMul=(scaleMul or 1)*scale.Hp -- 人数×难度系数 × 全局怪物血量倍率
    return {hp=math.floor(c.hp*hpMul+0.5),speed=c.speed*mul.speed,dmg=dmg,range=c.attackRange,
        interval=c.attackInterval,armor=c.armor,digMul=c.digMul or 1}
end
B.KindCfg = KindCfg
-- 个体进度随战局保存。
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
-- 固定次序注册各兵种，持斧变体单独设置伤害。
function B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterHostile) ~= "function" then return false end
    local ai = AICfg()
    local scale = B.MobScale() -- 全局血量 / 伤害倍率
    local scaleKey = tostring(scale.Hp) .. "/" .. tostring(scale.Dmg) -- 倍率变化签名
    local fall = (type(ai.Fall) == "table") and ai.Fall or {}
    local stepDown = math.max(1, math.floor(tonumber(fall.StepDownCells) or 3))
    local tags = { "bm_zombie", "bm_zombie_axe", "bm_sapper", "bm_scout", "bm_golem", "bm_boss" } -- 行为注册顺序
    for i = 1, #tags do
        local tag = tags[i]
        if not MCFMob.Def(tag) or B.registeredDiff~=B.DiffMul() or B.registeredScale~=scaleKey then
            local kc = KindCfg(tag)
            MCFMob.RegisterHostile(tag, {
                name = tag, armor=kc.armor,
                skin = "monster_zombie",
                hp = kc.hp,
                speed = kc.speed,
                aggroRange = 0,              -- 0 = 无限索敌（血月筑城模式要求全图索敌）
                attackRange = kc.range,
                attackDamage = kc.dmg,
                attackCooldown = math.max(1, math.floor(kc.interval * 25)),
                behavior = tag,
                stepDownCells = stepDown+0.05,    -- 允许从墙顶落下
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
            MCFMob.RegisterBehavior(tag,B.ZombieBehavior)
        end
    end
    if type(B.RegisterSpecialMobDefs) == "function" then B.RegisterSpecialMobDefs() end
    B.registeredDiff=B.DiffMul()
    B.registeredScale=scaleKey
    return true
end
-- 清理失败动作并短暂绕开同一首步，移动或换目标后立即解禁。
local function Invalidate(rec,st,act,c,r,tc,tr,f)
    B.plans[rec.id],B.planMiss[rec.id]=nil,nil
    st.actKey,st.actFrames,st.stuck=nil,0,0
    if act then
        if act.kind=="place" or act.kind=="tower" then st.noBuildUntil=f+AICfg().Squad.Retry end
        st.avoid={kind=act.kind,c=act.c,r=act.r,x=c,y=r,tc=tc,tr=tr,untilF=f+AICfg().Squad.Retry}
    end
end
-- 可同时开挖头脚两格；按怪物序号错开，优先接手空闲一格。
local function DigPair(rec,st,def,f,c,r,x,y,y2,unlock)
    local ai=AICfg() -- 攻城参数
    local reach=ai.Squad.Reach -- 横向施工距离
    local bx=B.CellCenterX(x) -- 目标中心
    if not bx or math.abs(x-c)>1 or math.abs(bx-rec.x)>reach*B.Unit() then return false end
    if rec.seq%2==0 and y2 then y,y2=y2,y end
    local blocked=false -- 两格均被占用时留在外侧
    for i=1,2 do
        local dr=(i==1 and y) or y2 -- 正在检查的行
        if dr and math.abs(dr-r)<=2 and B.CanMobDigCell(x,dr,rec.id,unlock) then
            blocked=true
            if B.DigClaimFree(x,dr,rec.id,f,ai.Dig.ClaimFrames) then
                rec.anim=def.anims.attack
                if rec.cd<=0 and rec.grounded~=false then
                    B.MarkDigClaim(x,dr,rec.id,f)
                    rec.cd=math.max(1,math.floor(ai.Dig.Interval*B.FPS+0.5))
                    if B.IsAuthority() then B.RequestBlockHit(x,dr,nil,rec.id,unlock) end
                end
                return true
            end
        end
    end
    if blocked then st.busy=true end
    return false
end
-- 保底追击：寻路排队 / 退避 / 计划走完拿不到下一步时接管动作，保证继续移动、挖掘或必要搭高
function B.RunFallbackChase(rec,st,def,f,c,r,tc,tr,tx,unit,up,dir,speed,walkFn,unlock,ai)
    local front=c+dir -- 面前一列
    local place=ai.Place or {} -- 垫方块配置
    -- 面前脚格或头格有墙：优先挖面前两格
    if B.SolidAt(front,r) or B.SolidAt(front,r+up) then
        if DigPair(rec,st,def,f,c,r,front,r,r+up,unlock) then return end
    end
    -- 目标在近列上方且头顶压着实心块：向上挖头顶
    if (tr-r)*up<0 and math.abs(tc-c)<=1 and B.SolidAt(c,r+up) then
        if DigPair(rec,st,def,f,c,r,c,r+up,r+2*up,unlock) then return end
    end
    local slowedNow=tonumber(rec.bmSlowUntil)~=nil and tonumber(rec.bmSlowUntil)>f -- 减速状态
    local canBuild=(not slowedNow) and rec.grounded~=false and place.Enabled~=false and B.PlaceAllowed()
        and ((tonumber(rec.bmDirt) or 0)>0 or place.Infinite==true)
    local frontWallBoth=B.SolidAt(front,r) and B.SolidAt(front,r+up) -- 两格高以上硬墙
    local targetAbove=(tr-r)*up<=-2 and math.abs(tc-c)<=2 -- 接近目标列且目标在上方
    local needTower=(targetAbove and (frontWallBoth or (tonumber(rec.stuck) or 0)>=2))
        or (frontWallBoth and (tonumber(rec.stuck) or 0)>=4)
    if canBuild and rec.cd<=0 and needTower then
        local cx=B.CellCenterX(c) -- 脚下格中心 x（塔高放置要求离格中心足够近）
        if cx and math.abs(rec.x-cx)>unit*0.12 then
            walkFn(cx,true)
            return
        end
        if B.BlockNameAt(c,r)=="" and not B.Liquid(c,r) and B.SolidAt(c,r-up) and not B.CellBlockedByBody(c,r,rec.id) then
            rec.cd=math.max(1,math.floor((tonumber(place.Interval) or 0.6)*B.FPS))
            rec.anim=def.anims.attack
            if B.IsAuthority() then B.RequestBlockPlace(c,r,rec.id,{tower=true,block=B.PackPeek(rec)}) end
            return
        end
    end
    -- 前方岩浆不直冲；其余情况朝玩家自由水平推进（排队期跳过同伴间距钳制，回到计划后再恢复间距）
    if B.Liquid(front,r)=="lava" or B.Liquid(front,r+up)=="lava" then
        rec.wantX=rec.x
        rec.anim=def.anims.idle
        return
    end
    if math.abs(tx-rec.x)>unit*0.15 then
        walkFn(tx,true)
        if rec.anim==def.anims.idle and math.abs((rec.wantX or rec.x)-rec.x)>unit*0.002 then rec.anim=def.anims.walk end
    else
        rec.wantX=rec.x
        rec.anim=def.anims.idle
    end
end
-- 将路线转换为物理意图，挖放动作只在共同事件内落地。
function B.ZombieBehavior(rec,def,env)
    B.BindNav()
    local f,unit=env.frame,env.unit -- 共同帧与格宽
    if type(B.LaunchControl)=="function" and B.LaunchControl(rec,f,unit) then rec.anim=def.anims.idle;return end
    local mobScale=math.max(0.5,tonumber(rec.bmScale) or 1) -- 本怪生成时的 人数×难度 倍率
    local ai,kc=AICfg(),KindCfg(rec.tag,mobScale) -- 攻城规则与兵种属性
    local st=StateOf(rec,f) -- 按怪物编号保存的进度
    if rec.bmTag=="bm_zombie_tnt" and type(B.TntZombiePrepare)=="function" then B.TntZombiePrepare(rec) end
    local pid,tx,ty=env.nearest() -- 目标及其脚底
    rec.targetMob = nil
    local fh = env.nearestHostile
    if type(fh) == "function" then
        local hpid, htx, hty = fh()
        if type(hpid) == "string" and htx ~= nil and hty ~= nil then
            local dh = (htx - rec.x) * (htx - rec.x) + (hty - rec.y) * (hty - rec.y)
            local dp = (tx ~= nil and ty ~= nil) and ((tx - rec.x) * (tx - rec.x) + (ty - rec.y) * (ty - rec.y)) or math.huge
            if dh < dp * 0.5 then pid, tx, ty = hpid, htx, hty end
        end
    end
    local up=B.UpSign() -- 天空方向
    rec.target,rec.wantX,rec.anim=nil,rec.x,def.anims.idle
    local nav=B.Shared(false).nav -- 公平队列中的占位
    if not tx or not ty then
        if nav.waiting then nav.waiting[rec.id]=nil end
        return
    end
    local dayProtected = type(B.IsBlockProtected) == "function" and B.IsBlockProtected() -- 白天保护期：只追击不拆不放
    local c,r=B.FeetCell(rec.x,rec.y) -- 当前脚格
    local tc,tr=B.FeetCell(tx,ty) -- 目标脚格
    if not c or not tc then return end
    local dx=tx-rec.x -- 与目标的水平距离
    local dir=dx>=0 and 1 or -1 -- 追击方向
    local speed=kc.speed -- 格每秒
    local slowed = tonumber(rec.bmSlowUntil) ~= nil and tonumber(rec.bmSlowUntil) > f
    if slowed then speed = speed * (tonumber(rec.bmSlowMul) or 0.2) end
    if not slowed and rec.bmSlowMul ~= nil then rec.bmSlowMul = nil end
    if rec.bmTag=="bm_zombie" and B.Shared(false).phase=="bloodmoon" then speed=speed*B.Config().Zombie.bloodmoonSpeedMul end
    local boss=B.Shared(false).boss -- 蓄力期间保持预警位置
    if rec.bmTag=="bm_boss" and boss and (boss.chargeAt or boss.slamAt) then rec.anim=def.anims.attack;return end
    if rec.bmCharging then speed=B.Config().Boss.chargeSpeed end
    if B.BlockNameAt(c,r)=="cobweb" or B.BlockNameAt(c,r+up)=="cobweb" then speed=speed*ai.WebSpeed end
    rec.facing,rec.bmDmg,rec.bmTargetPid=dir,kc.dmg,pid
    if type(B.TntDangerFlee)=="function" and B.TntDangerFlee(rec,def,f,unit) then return end
    if slowed then
        rec.wantX = rec.x
        if math.abs(dx) > unit * 0.5 then Walk(tx) end
        return
    end
    if st.pid~=pid then
        Invalidate(rec,st)
        st.avoid,st.airX,st.noBuildUntil,st.pid=nil,nil,nil,pid
    end
    if st.avoid and (st.avoid.x~=c or st.avoid.y~=r or st.avoid.tc~=tc or st.avoid.tr~=tr or f>=st.avoid.untilF) then st.avoid=nil end
    if not dayProtected and ai.Pick.Enabled and (rec.bmTag=="bm_zombie" or rec.bmTag=="bm_sapper") and rec.bmDirt<ai.Pick.MaxCarry
        and (f+rec.seq)%ai.Pick.RetryFrames==0 and B.IsAuthority() then B.RequestItemPickup(rec.id) end
    local step=speed*unit/B.FPS -- 每帧最大水平位移
    -- 怪物无碰撞箱可直接互相穿过：移动只做地形碰撞与速度限制，不计算同伴碰撞箱避让
    local function Walk(x,free)
        local diff=x-rec.x -- 目标差
        if math.abs(diff)<unit*0.015 then return end
        local side=diff>0 and 1 or -1 -- 行进侧
        local len=math.min(step,math.abs(diff)) -- 本帧步长
        if math.abs(len)>0.001 then rec.wantX=rec.x+side*len;rec.anim=def.anims.walk end
    end
    local digActiveNow = st.lastDigFrame ~= nil and (f - tonumber(st.lastDigFrame)) <= 32
    local anchorX = tonumber(st.bmStallX) or rec.x
    if digActiveNow or math.abs(rec.x - anchorX) >= unit * 1.2 then
        st.bmStallX = rec.x
        st.bmStallFrames = 0
    else
        st.bmStallFrames = (tonumber(st.bmStallFrames) or 0) + 1
    end
    if dayProtected then
        -- 白天保护期：继续追击玩家并近战攻击，不拆方块、不垫方块
        if math.abs(dx)<=kc.range*unit and math.abs(ty-rec.y)<=ai.Sight.AttackDy*unit and B.LineClear(c,r,tc,tr) then
            if type(pid) == "string" then rec.targetMob = pid else rec.target=pid end
            if MCFMob.Attack(rec,def,env,tx) then
                rec.bmVictim=(type(pid) == "number") and pid or nil
                rec.bmStrike=kc.dmg
            end
        end
        if math.abs(dx)>unit*0.39 then Walk(tx) end
        return
    end
    if math.abs(dx)<=kc.range*unit and math.abs(ty-rec.y)<=ai.Sight.AttackDy*unit and B.LineClear(c,r,tc,tr) then
        if nav.waiting then nav.waiting[rec.id]=nil end
        st.escapeStage,st.progFrame=0,f
        if type(pid) == "string" then rec.targetMob = pid else rec.target=pid end
        if MCFMob.Attack(rec,def,env,tx) then
            rec.bmVictim=(type(pid) == "number") and pid or nil
            rec.bmStrike=rec.bmCharging and B.Config().Boss.chargeDamage*mobScale*B.MobScale().Dmg or kc.dmg
        end
        if math.abs(dx)>unit*0.39 then Walk(tx) end
        return
    end
    if rec.bmTag=="bm_zombie_tnt" and type(B.TntZombieStep)=="function"
        and B.TntZombieStep(rec,def,f,unit,c,r,up,dir,slowed,tx,kc.speed) then return end
    if rec.grounded==false then
        local dest=st.airX or tx -- 空中保持当前落点
        Walk(dest,true)
        return
    end
    st.airX=nil
    local stage=UpdateEscapeStage(st,rec,r,unit,f,ai) -- 绕路和解除临建保护的阶段
    local unlock=stage>=2 -- 限时允许拆队友临建
    local front=c+dir -- 当前进攻列
    st.busy=false
    if c==tc and (tr-r)*up>=2 and (rec.bmDirt>0 or ai.Place.Infinite==true) and B.PlaceAllowed() and B.SolidAt(c,r-up) then
        if math.abs(rec.x-B.CellCenterX(c))>unit*0.06 then Walk(B.CellCenterX(c),true);return end
        if B.SolidAt(c,r+up*2) and not B.Liquid(c,r+up*3) and DigPair(rec,st,def,f,c,r,c,r+up*2,nil,unlock) then return end
        if B.BlockNameAt(c,r)=="" and not B.Liquid(c,r+up) and not B.SolidAt(c,r+up) and not B.SolidAt(c,r+up*2) and not B.Liquid(c,r+up*2)
            and not B.CellBlockedByBody(c,r,rec.id) and not B.CellBlockedByBody(c,r+up*2,rec.id)
            and (ai.Place.MaxPerMob<=0 or B.MobPlacedCount(B.Shared(false),rec.id)<ai.Place.MaxPerMob) then
            if rec.cd<=0 then
                rec.cd=math.max(1,math.floor(ai.Place.Interval*B.FPS))
                if B.IsAuthority() then B.RequestBlockPlace(c,r,rec.id,{tower=true,block=B.PackPeek(rec)}) end
            end
            rec.anim=def.anims.attack
            return
        end
    end
    if stage>=1 and math.abs(tc-c)>1 and not B.Liquid(front,r) and not B.Liquid(front,r+up) then
        if B.SolidAt(front,r) or B.SolidAt(front,r+up) then
            if B.SolidAt(front,r-up) and DigPair(rec,st,def,f,c,r,front,r,r+up,unlock) then
                B.plans[rec.id]=nil
                return
            end
        elseif B.SolidAt(front,r-up) and not B.Liquid(c,r) then
            B.plans[rec.id]=nil
            Walk(B.CellCenterX(front))
            return
        end
    end
    local plan=B.GetPlan(rec,tx,ty,f,{detour=stage>=1,allowMobDig=unlock,avoid=st.avoid,speed=speed,noBuild=(st.noBuildUntil or 0)>f}) -- 复用有效计划
    local a=plan and B.PlanStep(plan,c,r) -- 第一个待执行动作
    if not a then
        B.plans[rec.id]=nil
        B.RunFallbackChase(rec,st,def,f,c,r,tc,tr,tx,unit,up,dir,speed,Walk,unlock,ai)
        return
    end
    local key=a.kind..":"..a.c..":"..a.r -- 连续执行的动作
    if st.actKey~=key then st.actKey,st.actFrames,st.stuck=key,0,0 end
    st.actFrames=st.actFrames+1
    if math.abs(rec.x-st.lastX)<unit*0.005 then st.stuck=st.stuck+1 else st.stuck=0 end
    st.lastX=rec.x
    local x=B.CellCenterX(a.c) -- 动作落脚点
    local place=a.kind=="place" or a.kind=="tower" -- 是否需要施工
    if not x or (place and st.actFrames>ai.Squad.PlaceTimeout)
        or (a.kind=="dig" and st.actFrames>ai.Squad.DigTimeout)
        or (not place and a.kind~="dig" and st.stuck>ai.Squad.WalkTimeout) then
        Invalidate(rec,st,a,c,r,tc,tr,f)
        if not DigPair(rec,st,def,f,c,r,front,r,r+up,unlock) then Walk(tx) end
        return
    end
    if a.kind=="dig" then
        if math.abs(x-rec.x)>unit*0.90 then Walk(x);return end
        if DigPair(rec,st,def,f,c,r,a.dc1,a.dr1,a.dr2,unlock) then return end
        if B.SolidAt(a.dc1,a.dr1) or (a.dr2 and B.SolidAt(a.dc2,a.dr2)) then
            if st.busy then Walk(tx) end
            Invalidate(rec,st,a,c,r,tc,tr,f)
            return
        end
        if a.c==c or not B.SolidAt(a.c,a.r-up) then Invalidate(rec,st);return end
    elseif place then
        local tower=a.kind=="tower" -- 脚下抬升
        local bx=B.CellCenterX(a.pc) -- 放置中心
        if not bx or not B.PlaceAllowed() or not B.PackPeek(rec) or B.BlockNameAt(a.pc,a.pr)~="" then Invalidate(rec,st,a,c,r,tc,tr,f);return end
        if math.abs(rec.x-bx)>(tower and 0.04 or 1.45)*unit then Walk(bx);return end
        if B.CellBlockedByBody(a.pc,a.pr,tower and rec.id or nil) then
            if st.actFrames>=ai.Squad.BlockedWait then
                Invalidate(rec,st,a,c,r,tc,tr,f)
                if not DigPair(rec,st,def,f,c,r,front,r,r+up,unlock) and B.SolidAt(front,r-up)
                    and not B.SolidAt(front,r) and not B.SolidAt(front,r+up) and not B.Liquid(front,r) then Walk(B.CellCenterX(front)) end
            end
            return
        end
        if rec.cd<=0 then
            rec.cd=math.max(1,math.floor(ai.Place.Interval*B.FPS))
            if B.IsAuthority() then B.RequestBlockPlace(a.pc,a.pr,rec.id,{block=B.PackPeek(rec),tower=tower}) end
        end
        rec.anim=def.anims.attack
        return
    elseif a.kind=="jump" then
        local side=a.c>c and 1 or -1 -- 起跳侧
        local edge=B.CellCenterX(c)+side*unit*0.30 -- 靠近台沿再起跳
        if (edge-rec.x)*side>unit*0.04 then Walk(edge);return end
        if B.SolidAt(c,r+2*up) or B.SolidAt(c,r+3*up) or (st.lastJump and f-st.lastJump<24) then Invalidate(rec,st,a,c,r,tc,tr,f);return end
        rec.vy=up*(tonumber(MCFActors.Settings.jumpSpeed) or 15)*unit
        rec.grounded,st.lastJump,st.airX=false,f,x
    end
    if a.kind=="fall" or a.kind=="stepup" then st.airX=x end
    if B.SolidAt(a.c,a.r) or B.SolidAt(a.c,a.r+up) then Invalidate(rec,st,a,c,r,tc,tr,f);return end
    Walk(x)
end
-- 共同生成事件统一检查模式阶段、兵种与存活上限。
-- 波次内普通原版怪生成（纯波次占用与标记，AI/掉落走原版怪逻辑；全端共同事件内确定性执行）
function B.SpawnVanillaWaveMob(vspec, x, y, stage, waveNo, hpMul)
    if type(vspec) ~= "table" or type(vspec.kind) ~= "string" then return false end
    local MON = type(MCFMonsters) == "table" and MCFMonsters or nil
    if MON == nil or type(MON.SpawnAt) ~= "function" then return false end
    if type(MON.Ensure) == "function" then pcall(MON.Ensure) end
    local facing = (x > (B.Cols() * 0.5 * B.Unit() + (Grid.Grid and Grid.Grid.originX or 0))) and -1 or 1
    local rec = MON.SpawnAt(vspec.kind, x, y, {
        facing = facing,
        dim = 0,
        hpMul = hpMul,
    })
    if type(rec) ~= "table" then return false end
    rec.bmWaveMob = true -- 血月波次成员标记：计入剩余敌人数与击杀夜烬，供城防陷阱识别
    for key, spec in pairs((B.Config().VanillaMobMap or {})) do
        if spec == vspec then rec.bmWaveKind = key break end
    end
    rec.bmWave = waveNo
    return true
end
function B.OnSpawnEvent(packet)
    local kind, sx, sy, hpMilli, wave, dirtS, toolS = string.match(tostring(packet or ""),
        "^([%w_]+)|([%-%d%.]+)|([%-%d%.]+)|?(%d*)|?(%d*)|?(%d*)|?([%w_]*)$")
    if kind == nil then return false end
    local x = tonumber(sx)
    local y = tonumber(sy)
    if x == nil or y == nil then return false end
    B.RegisterMobDefs()
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return false end
    local tag=kind -- 包内兵种
    local rules=B.Config() -- 当前组局配置
    local stage=B.Shared(false) -- 共同夜次
    local vanillaSpec=(type(rules.VanillaMobMap)=="table") and rules.VanillaMobMap[tag] or nil -- 普通原版怪映射项
    if not stage or stage.finished or (not rules.Roster[tag] and vanillaSpec==nil) or (tonumber(wave) or 1)~=stage.night then return false end
    if not B.IsNightPhase() and not (tag=="bm_boss" and toolS=="debug") then return false end
    if tag=="bm_boss" and stage.bloodmoonSpawned and toolS~="debug" then return false end
    local cap=rules.Director.MaxAlive -- 为指挥官预留一席
    if stage.phase=="bloodmoon" and not stage.bloodmoonSpawned and tag~="bm_boss" then cap=cap-1 end
    if B.CountAlive()>=cap or (tag=="bm_boss" and stage.bossId and MCFMob.Get(stage.bossId) and MCFMob.Get(stage.bossId).alive) then return false end
    if not B.CellOf(x,y) then return false end
    if tag=="bm_zombie" and dirtS=="99" then dirtS,toolS=B.RollKit() end
    local tool = tostring(toolS or "")
    if tool ~= "shovel" and tool ~= "pickaxe" and tool ~= "axe" then tool = "" end
    if vanillaSpec ~= nil then
        local vHpMul = math.max(0.1, (tonumber(hpMilli) or 1000) / 1000)
        return B.SpawnVanillaWaveMob(vanillaSpec, x, y, stage, waveNo, vHpMul)
    end
    local spec=rules[rules.Roster[tag]] or {} -- 兵种固定携带物
    local placeCfg=(type(rules.AI.Place)=="table") and rules.AI.Place or {} -- 垫方块配置
    local infinite=placeCfg.Infinite==true -- 无限放置开关
    local maxCarry = math.max(1, math.floor(tonumber(rules.AI.Pick.MaxCarry) or 12)) -- 单只携带上限
    local waveNoEarly = math.max(1, math.floor(tonumber(stage and stage.night) or tonumber(wave) or 1)) -- 当前天数（夜数）
    local baseDirt = math.max(0, math.floor(tonumber(placeCfg.BaseDirt) or 2)) -- 基础携带方块数
    local perNightDirt = math.max(0, math.floor(tonumber(placeCfg.PerNightDirt) or 1)) -- 每夜携带增量
    local dirt = math.min(maxCarry, baseDirt + perNightDirt * (waveNoEarly - 1)) -- 随当前天数增长的携带方块数
    if infinite then dirt=maxCarry end
    tool=spec.tool or tool
    local defTag = tag
    if tag == "bm_zombie" and tool == "axe" then defTag = "bm_zombie_axe" end
    local scaleMul = math.max(0.5, (stage ~= nil and tonumber(stage.nightScale)) or 1)
    local kc = KindCfg(tag, scaleMul)
    local hpMul = math.max(0.1, (tonumber(hpMilli) or 1000) / 1000)
    local waveNo = math.max(1, math.floor(tonumber(wave) or 1))
    local hp = math.floor(kc.hp * hpMul + 0.5)
    -- 血月夜僵尸加血（普通夜不变）
    local cfg = B.Config()
    if stage ~= nil and stage.phase == "bloodmoon" then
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
    rec.bmScale = scaleMul
    rec.bmTag = tag
    rec.bmTool = tool
    rec.bmDirt = dirt
    local pack = {}
    for i = 1, dirt do pack[i] = "dirt" end
    rec.bmPack = pack
    rec.bmBuild = (infinite or dirt >= 2)   -- 带两块以上的才会主动搭高绕墙
    if tag=="bm_skeleton" or tag=="bm_creeper" then
        rec.bmDirt,rec.bmPack,rec.bmBuild=0,{},false
    elseif tag=="bm_zombie_tnt" then
        rec.bmTntLeft=math.max(0,math.floor(tonumber(spec.TntCount) or 1))
        if rec.bmTntLeft<=0 then rec.skin="monster_zombie" end
    end
    if tag == "bm_boss" and type(B.OnBossSpawned) == "function" then
        B.OnBossSpawned(rec)
    end
    return true
end
-- 每帧维护：注册表兜底 + 清理寻路缓存（由 mode.lua 的 Update 调）
-- 清理周期由共同物理帧确定。
function B.UpdateMobs(frame)
    local f = tonumber(frame) or 0
    B.BindNav()
    if B.registeredDiff~=B.DiffMul() then B.RegisterMobDefs() end
    if f%100==0 then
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
                    and (string.sub(rec.tag, 1, 3) == "bm_" or rec.bmWaveMob == true) and rec.alive ~= true then
                    if rec.diedFrame == nil then
                        rec.diedFrame = f
                    elseif f - rec.diedFrame > 100 then
                        dead[#dead + 1] = id
                    end
                end
            end
            table.sort(dead)
            for i = 1, #dead do MCFMob.Despawn(dead[i]) end
        end
    end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_zombie_ai"] = true
return B
