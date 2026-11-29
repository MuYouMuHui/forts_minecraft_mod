-- 人物生命与外观同步，与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
-- 复活收敛：把 actor 挪回出生点并拉回站姿
-- 返回 true = 本帧做了收敛（调用方可据此清摔伤基准等）。
function __MCF_SCOPE.V.SettleRespawn(actor, frame)
    if type(actor) ~= "table" then return false end
    local v = __MCF_SCOPE.V.Get(actor)
    if v == nil then return false end
-- 只有"记录说活着"才收敛；死了就保持原地躺平（那是正确表现）
    if v.dead == true then return false end
-- 复活收敛时再清一次 BUFF：SyncActor 在倒地期间已经清过，这里兜住
-- “人物对象被复用 / 重进恢复”这类没有经历倒地帧的路径。
    local buffs = (type(MCFPlayers) == "table") and MCFPlayers.Buffs or nil
    if type(buffs) == "table" and type(buffs.Clear) == "function" then
        MCF_Invoke(buffs.Clear, actor)
    end
    local sx, sy = nil, nil
    if type(MCFActors) == "table"
        and type(MCFActors.RespawnPoint) == "function" then
        local okR, rx, ry = MCF_Invoke(MCFActors.RespawnPoint, actor, frame)
        if okR then
            sx, sy = tonumber(rx), tonumber(ry)
        end
    end
    if sx == nil or sy == nil then
        sx = tonumber(actor.spawnX)
        sy = tonumber(actor.spawnY)
    else
        actor.spawnX, actor.spawnY = sx, sy
    end
    if sx == nil or sy == nil then return false end
    if type(actor.SetPosition) ~= "function" then return false end
    MCF_Invoke(actor.SetPosition, actor, sx, sy)
    if MCFActors ~= nil and type(MCFActors.Control) == "table"
        and type(MCFActors.Control.SettleOnGround) == "function" then
        MCF_Invoke(MCFActors.Control.SettleOnGround, actor,
            MCFActors.Config or {})
    end
-- 复活点整体向上偏移 N 格（起床战争，config/mode.lua 的
-- BedWars.RespawnLiftCells，默认 3），玩家从空中落回地面复活 ——
-- 贴地瞬移会把人塞进方块里被挤压致死。
-- ★ 必须在 SettleOnGround **之后**抬：SettleOnGround 会把人物吸到脚下地表
-- （rig/control.lua 的 SettleOnGround 直写 actor.y），先抬会被它吃掉。
-- 偏移量是固定格数（共同规则），同一次复活各端算出同一坐标，不会分叉。
-- ★ 抬升高度 = 摔伤免伤格数（vitals/01_settings.lua 的 fallDamageGrace = 3.0），
-- 所以抬高后落下本身不掉血；下面紧跟的 ResetFall 再把落差基准放到抬升点。
    local lift = 0
    if type(MCFActors) == "table"
        and type(MCFActors.RespawnLiftCells) == "function" then
        local okL, cells = MCF_Invoke(MCFActors.RespawnLiftCells)
        if okL then lift = math.floor(tonumber(cells) or 0) end
    end
    if lift > 0 then
        local Control = (type(MCFActors) == "table") and MCFActors.Control or nil
        local cs = 128
        if type(Control) == "table" and type(Control.Grid) == "table" then
            cs = tonumber(Control.Grid.cellSize) or 128
        end
        if cs <= 0 then cs = 128 end
        local up = 1
        if type(Control) == "table" then up = tonumber(Control.UpSign) or 1 end
        if up >= 0 then up = 1 else up = -1 end
        -- 用 settle 之后的真实落点做基准（不是公式返回的 sy）：
        -- 床面比公式点低半格，按 sy 抬会让落差多出那半格、白掉 1 点血。
        local ax = tonumber(actor.x) or sx
        local ay = tonumber(actor.y) or sy
        MCF_Invoke(actor.SetPosition, actor, ax, ay + up * cs * lift)
    end
-- 复活是瞬移：清掉摔伤基准，别把出生点落差算成摔伤
    if __MCF_SCOPE.V.IsOwnActor(actor) then __MCF_SCOPE.V.ResetFall() end
-- 站姿：把 die 的末帧（趴着）覆盖掉
    MCF_Invoke(actor.Play, actor, "idle")
-- 重新接管（只对自己的角色做，别抢队友的操控权）
    if __MCF_SCOPE.V.IsOwnActor(actor) and MCFActors ~= nil
        and type(MCFActors.SetControlled) == "function" then
        MCF_Invoke(MCFActors.SetControlled, actor)
    end
    actor.vitalsDown = false
    return true
end
function __MCF_SCOPE.V.SyncActor(actor, frame)
    if type(actor) ~= "table" then return false end
    local v = __MCF_SCOPE.V.Get(actor)
    if v == nil then return false end
    local changed = false
    if actor.health ~= v.hp then
        actor.health = v.hp
        changed = true
    end
    actor.hp = v.hp
    local wantDown = v.dead == true
-- 死亡 / 倒地 / 复活：BUFF 必须清场。
-- 04_movement 在 vitalsDown 时不会调用 Buffs.Step，所以不能指望 Step 里
-- 那段“死亡清空”分支；这里在状态切换（以及倒地期间）显式清一次。
-- 否则复活后 actor.buffs 里还留着火焰 / 速度等计时，表现就是“继承 BUFF”。
    if wantDown or actor.vitalsDown == true then
        local buffs = (type(MCFPlayers) == "table") and MCFPlayers.Buffs or nil
        if type(buffs) == "table" and type(buffs.Clear) == "function" then
            MCF_Invoke(buffs.Clear, actor)
        end
    end
    if not wantDown and actor.vitalsDown == true then
        if __MCF_SCOPE.V.SettleRespawn(actor, frame) then
            changed = true
        end
    end
    if wantDown ~= (actor.vitalsDown == true) then
        actor.vitalsDown = wantDown
        changed = true
        local mine = __MCF_SCOPE.V.IsOwnActor(actor)
        if wantDown then
-- 死亡动画：每个人都播（不只自己那份）
            MCF_Invoke(actor.Play, actor, "die")
-- 死因播报（药水 / 中毒这类没有攻击者的来源）：
-- 玩家的死因由 V.OnHit 自己弹，这里只接 deathCause 这一路，两边互不重复。
            if mine and MCFPlayers ~= nil
                and type(MCFPlayers.Vitals) == "table"
                and type(MCFPlayers.Vitals.DeathToastForCause) == "function" then
                MCF_Invoke(MCFPlayers.Vitals.DeathToastForCause, actor.playerId or actor.id)
            end
            if mine then
-- 倒地（自己）：清掉按下的键，别让尸体一直朝一个方向漂
                __MCF_SCOPE.V.ResetFall()
                if MCFActors ~= nil and type(MCFActors.Control) == "table"
                    and type(MCFActors.Control.Clear) == "function" then
                    MCF_Invoke(MCFActors.Control.Clear)
                end
-- 清掉击退 / 下落残留惯性，避免尸体继续滑
                if MCFActors ~= nil and type(MCFActors.Control) == "table"
                    and type(MCFActors.Control.StopMotion) == "function" then
                    MCF_Invoke(MCFActors.Control.StopMotion, actor)
                end
                if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
                    MCF_Invoke(MCFPlayers.UI.Close)
                end
                local mode = "all"  -- 本局死亡掉落档位（全掉 / 掉一半 / 不掉落）
                if type(__MCF_SCOPE.V.DeathDropMode) == "function" then
                    mode = __MCF_SCOPE.V.DeathDropMode() or "all"
                elseif __MCF_SCOPE.V.settings.deathDropAll == false then
                    mode = "none"
                end
-- 一件不掉时背包原样保留，手持 / 合成台缓存也继续有效，不能清。
                if mode ~= "none" then
                    if __MCF_SCOPE.P.UI then __MCF_SCOPE.P.UI.cursor = nil end
                    if __MCF_SCOPE.P.Workbench then __MCF_SCOPE.P.Workbench.cursor = nil; __MCF_SCOPE.P.Workbench.Close(actor) end
                end
            end
        else
-- 复活：挪回出生点 + 拉回站姿
            if __MCF_SCOPE.V.SettleRespawn(actor, frame) then
                changed = true
            end
        end
    end
    return changed
end
-- 初始化 / 清理
function __MCF_SCOPE.V.Reset()
    __MCF_SCOPE.V.LocalReset()
    __MCF_SCOPE.V.revivedSerial = nil
-- 重开战局：共享帧号会从头开始，幂等门必须跟着清
    __MCF_SCOPE.V.lastStepFrame = nil
end
__MCF_SCOPE.SubLog("vitals module loaded")
