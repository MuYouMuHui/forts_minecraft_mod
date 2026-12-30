-- revive：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
function __MCF_SCOPE.V.TrackSqueeze(actor, frame)
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    if s.enabled == false then return false end
    if (tonumber(s.suffocateDamage) or 0) <= 0 then return false end
    local f = math.floor(tonumber(frame) or 0)
    local squeezed = __MCF_SCOPE.V.CheckSqueeze(actor)
-- ★ 末影珍珠保护（需求：珍珠传送后卡进墙里不受挤压伤害）：
-- TeleportOwner 在传送成功后给本人 actor 打上 pearlSqueezeSafe = true，
-- 这里只要还处于挤压状态就一直免伤；一旦脱离挤压状态保护自动解除
-- （下次再卡进方块要重新吃珍珠）。标记只打在珍珠主人的 actor 上，
-- 而 TrackSqueeze 只对"本机受控角色"生效 —— 两边是同一个 actor。
    if actor.pearlSqueezeSafe == true then
        if not squeezed then actor.pearlSqueezeSafe = nil end
        actor.squeezeAt = nil
        return false
    end
    if not squeezed then
        actor.squeezeAt = nil
        return false
    end
    local every = math.floor(tonumber(s.suffocateFrames) or 20)
    if every < 1 then every = 1 end
    local at = tonumber(actor.squeezeAt)
    if at == nil then
-- 第一帧被挤住：只记起点，下一轮才开始掉血（给 0.8 秒的缓冲）
        actor.squeezeAt = f
        actor.squeezeLogged = false
        return false
    end
    if f - at < every then return false end
    actor.squeezeAt = f
    local dmg = math.floor(tonumber(s.suffocateDamage) or 1)
    __MCF_SCOPE.V.HurtLocal(actor, dmg, "squeeze", f)
-- 一次挤压只打一行日志（连按不掉血，但第一次挨挤要能在 log 里看到）
    if actor.squeezeLogged ~= true then
        actor.squeezeLogged = true
        __MCF_SCOPE.SubLogFile("squeeze pid=" .. tostring(actor.playerId or actor.id)
            .. " x=" .. string.format("%.0f", tonumber(actor.x) or 0)
            .. " y=" .. string.format("%.0f", tonumber(actor.y) or 0)
            .. " dmg=" .. tostring(dmg) .. "/" .. tostring(every) .. "f")
    end
    return true
end
-- 岩浆灼烧
-- 泡在岩浆格里周期性掉血。检测由 Control.DetectLiquid 每帧完成
-- （actor.inLava），这里只管节流和结算 —— TrackSqueeze 同款模板。
-- 摔落免疫不用另做：DetectLiquid 对水/岩浆都置 actor.inWater，
-- TrackFall 见到 inWater 会重建落差基准，两种液体都不结算摔伤。
-- 接触岩浆 = 着火（buffs.lua 的 "fire"）。每帧调也没关系：Apply 只会把
-- 剩余时间续到更长。泡在岩浆里就一直续，离开后靠 BUFF 自己烧完。
-- [Codex 2026-11-20] Allow liquid lava to specify its own ignition duration.
local function ApplyFireBuff(actor, s, duration)
    if MCFPlayers == nil or MCFPlayers.Buffs == nil then return false end
    if type(MCFPlayers.Buffs.Apply) ~= "function" then return false end
-- 抗火（附魔金苹果）期间不会被点燃
    if type(__MCF_SCOPE.V.IsFireImmune) == "function"
        and __MCF_SCOPE.V.IsFireImmune(actor) == true then
        return false
    end
    MCF_Invoke(MCFPlayers.Buffs.Apply, actor, "fire",
        tonumber(duration) or tonumber(s and s.fireSeconds) or 8.0, "lava")
    return true
end
-- 岩浆块灼烧（原版：站在 magma_block 上每 0.5 秒掉 1 点血，且会被点燃）。
-- ★ 为什么不能靠 DetectLiquid：它只认方块的 liquid 字段，
--   岩浆块是**固体方块**（liquid = nil），永远探测不到 ——
--   实机现象就是"站在岩浆块上却不掉血"。
-- 这里按"脚底那一格"取方块名判断，结算走和岩浆同一条 HurtLocal。
-- settings.magmaBurnDamage / magmaBurnFrames 可调（0 = 关）。
function __MCF_SCOPE.V.TrackMagma(actor, frame)
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    if s.enabled == false then return false end
    if (tonumber(s.magmaBurnDamage) or 0) <= 0 then return false end
-- 只在这一端对"被操控的人"结算（和 TrackLava 同一口径）。
-- 站位用世界坐标 -> 格子：Grid.Grid.CellFromWorld，各端算法一致。
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table"
        or type(Grid.Grid.CellFromWorld) ~= "function" then
        return false
    end
    if type(Blocks) ~= "table" or type(Blocks.At) ~= "function"
        or type(Blocks.Get) ~= "function" then
        return false
    end
-- 脚底：往"地心"方向偏半格。Up() 是 +1/-1 的世界 y 方向（+1 = y 向上）
    local u = (type(Control) == "table" and type(Control.Up) == "function")
        and Control.Up() or 1
    local col, row = Grid.Grid.CellFromWorld(actor.x, actor.y - u * 0.5)
    if col == nil or row == nil then return false end
    local id = Blocks.At(col, row)
    local def = (id ~= nil and id ~= 0) and Blocks.Get(id) or nil
    if def == nil or def.name ~= "magma_block" then
        actor.magmaAt = nil
        return false
    end
    local f = math.floor(tonumber(frame) or 0)
    ApplyFireBuff(actor, s)
    local every = math.floor(tonumber(s.magmaBurnFrames) or 10)
    if every < 1 then every = 1 end
    local at = tonumber(actor.magmaAt)
    if at == nil then
        actor.magmaAt = f
        return false
    end
    if f - at < every then return false end
    actor.magmaAt = f
    __MCF_SCOPE.V.HurtLocal(actor, math.floor(tonumber(s.magmaBurnDamage) or 1), "magma", f)
    return true
end
function __MCF_SCOPE.V.TrackLava(actor, frame)
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    if s.enabled == false then return false end
-- ★ 岩浆块（magma_block）也灼伤：原版站在上面每 0.5 秒掉 1 点血。
--   它和岩浆是两条独立的判定（人站在方块上 ≠ 泡在液体里），所以先单独算一格。
--   DetectLiquid 只认 liquid 字段，方块永远是 "none"，因此必须在这里补。
    if __MCF_SCOPE.V.TrackMagma(actor, frame) == true then
-- 站在岩浆块上也顺便记着"在掉血"，下面的泡岩浆逻辑照常走（两者可叠加）
    end
    if actor.inLava ~= true then
        actor.lavaAt = nil
        return false
    end
    local f = math.floor(tonumber(frame) or 0)
-- 着火 BUFF 放在掉血判定之前：就算把岩浆灼烧伤害调成 0，碰到岩浆照样着火
    -- [Codex 2026-11-20] Lava refreshes a separate 30-second burn.
    ApplyFireBuff(actor, s, tonumber(s.lavaFireSeconds) or 30.0)
    if (tonumber(s.lavaBurnDamage) or 0) <= 0 then return false end
    local every = math.floor(tonumber(s.lavaBurnFrames) or 20)
    if every < 1 then every = 1 end
    local at = tonumber(actor.lavaAt)
    if at == nil then
-- 刚进岩浆：只记起点，下一轮才开始掉血
        actor.lavaAt = f
        return false
    end
    if f - at < every then return false end
    actor.lavaAt = f
    local dmg = math.floor(tonumber(s.lavaBurnDamage) or 2)
    __MCF_SCOPE.V.HurtLocal(actor, dmg, "lava", f)
    return true
end
-- 远端玩家的岩浆灼烧（需求 m00003「其他玩家进入熔岩时触发燃烧效果」）
-- 现状：DetectLiquid / TrackLava / Buffs.Step 只在 04_movement 的
-- `if controlled ~= nil` 分支里对**被操控的那一个人**跑。别的玩家在本端只有
-- ghost（scripts/player/remote.lua 的 R.ghosts，没有本地物理、不在
-- MCFActors.State.actors 里），于是"别人走进岩浆"在本端什么都不发生：
-- 身上不冒火、没有点燃音效、HUD 里也看不到他在烧。
-- 这里由 remote.Step 每物理帧给每个 ghost 补一次：
-- · 用同一个 Control.DetectLiquid 按 ghost 的位置判液体（位置来自 pose，
-- 各端一致；方格数据也一致 → 判定结果一致），写回 actor.inWater /
-- actor.inLava，运动事件（sound_events）随后读的就是这两个字段；
-- · 命中岩浆 → ApplyFireBuff（同一帧重复调只会续时间，不会重复播点燃音）；
-- · BUFF 计时用 Buffs.Step(actor, dt, frame, true) 静默推进：到期 / 进水
-- 熄灭照常（贴图要跟着灭），但不结算持续伤害 —— 血量归对方本机按共同
-- 事务结算，这里再打一次就是双份掉血 + 只在本机生效的假伤害。
-- 返回 true = 这个 ghost 这一帧在岩浆里。
local GHOST_DETECT_EVERY = 5  -- 每 5 个物理帧探一次液体（25Hz → 0.2 秒）
function __MCF_SCOPE.V.TrackGhostLava(g, dt, frame)
    if type(g) ~= "table" then return false end
    local actor = g.actor
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    if type(s) ~= "table" or s.enabled == false then return false end
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.Buffs) ~= "table" then return false end
    local Buffs = P.Buffs
    local f = math.floor(tonumber(frame) or 0)
-- 倒地 / 停放（对方已退出，身体留在地图上）不烧：不倒地的尸体不该继续掉血，
-- 停放的身体也不该在没人看着的时候莫名其妙起火。
    if g.down == true or g.parked == true
        or actor.vitalsDown == true or actor.dead == true then
        actor.inWater, actor.inLava = false, false
        if type(Buffs.Clear) == "function" then MCF_Invoke(Buffs.Clear, actor) end
        return false
    end
    local Control = (type(MCFActors) == "table") and MCFActors.Control or nil
    local stamp = tonumber(actor.ghostLiquidAt)
    if type(Control) == "table" and type(Control.DetectLiquid) == "function"
        and (stamp == nil or f - stamp >= GHOST_DETECT_EVERY) then
        actor.ghostLiquidAt = f
        MCF_Invoke(Control.DetectLiquid, actor)
    end
-- ghost 上的点火 / 灭火音效不外播：SoundEvents.Fx 是全端广播，每台机器都
-- 自己补一次就叠成好几声；真正的点燃音由对方本机广播（见 buffs.lua）。
    actor.mcfNoBroadcastFx = true
    local burning = (actor.inLava == true)
    if burning and type(Buffs.Apply) == "function" then
        -- [Codex 2026-11-20] Match the owner's lava burn on remote visuals.
        MCF_Invoke(Buffs.Apply, actor, "fire", tonumber(s.lavaFireSeconds) or 30.0, "lava")
    end
    if type(Buffs.Step) == "function" then
        MCF_Invoke(Buffs.Step, actor, tonumber(dt) or 0, f, true)
    end
    return burning
end
-- 复活时间：从共同 data 恢复（需求 m00003）
-- 症状：投票选完（比如 30 秒）之后一切正常，但**玩家退出重进**再死一次，
-- 等待时间又变回 60 秒（config/vitals.lua 的默认值）。
-- 原因：复活时间是本机 settings 里的运行期参数，重进时 players 模块会重新
-- ApplySettings（拿配置默认值覆盖），而只有开局投票那一帧推过一次 ——
-- 重进后没人再推，于是回落到默认值。
-- 修法：投票结算把秒数写进共同 data（respawn.lua 已经写 data.mcfRespawnSeconds），
-- 这边每次上电 / 每秒对齐一次：data 里有值就以 data 为准。
function __MCF_SCOPE.V.SyncRespawnFromData()
    if type(data) ~= "table" then return false end
    local saved = tonumber(data.mcfRespawnSeconds)
    if saved == nil or saved < 0 then return false end
    local cur = __MCF_SCOPE.V.RespawnSeconds()
    if cur ~= nil and math.abs(cur - saved) < 0.001 then return false end
    __MCF_SCOPE.V.SetRespawnSeconds(saved)
    __MCF_SCOPE.SubLog("respawn seconds restored from data: " .. tostring(saved)
        .. " (was " .. tostring(cur) .. ")")
    return true
end
-- 水中呼吸 / 窒息
-- 头（眼睛高度那一格）泡在水里时消耗氧气；氧气见底后每 drownSeconds 秒
-- 掉 drownDamage 点血；头一露出水面立刻回满。只认水 —— 岩浆走上面的灼烧。
-- 时间用 GetRealTime 的秒推进（与帧率无关），只在本机跑，不进 data。
local function RealSeconds()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" and t == t then return t end
    end
    return nil
end
-- 头是否在水面以下
function __MCF_SCOPE.V.HeadUnderWater(actor)
    if type(actor) ~= "table" then return false end
    local Control = (type(MCFActors) == "table") and MCFActors.Control or nil
    if type(Control) ~= "table" or type(Control.LiquidAt) ~= "function" then return false end
    local grid = Control.Grid
    if type(grid) ~= "table" then return false end
    local cs = tonumber(grid.cellSize)
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if cs == nil or cs <= 0 or x == nil or y == nil then return false end
    local up = (tonumber(Control.UpSign) == -1) and -1 or 1
    local cfg = (type(MCFActors) == "table" and MCFActors.Config) or {}
    local height = tonumber(cfg.bodyHeight) or 1.75
-- 眼睛高度：脚底往上 0.92 个身高（和 V.CheckSqueeze 的头顶取样同一套算法）
    local ok, liquid = MCF_Invoke(Control.LiquidAt, x, y + up * cs * height * 0.92)
    if not ok then return false end
    return liquid == "water"
end
function __MCF_SCOPE.V.AirMax()
    local s = __MCF_SCOPE.V.settings or {}
    -- [Codex 2026-11-20] Default to 15 seconds of air.
    local maxAir = tonumber(s.airSeconds) or 15.0
    if maxAir <= 0 then maxAir = 15.0 end
    return maxAir
end
function __MCF_SCOPE.V.TrackAir(actor, frame)
    if type(actor) ~= "table" then return false end
    local s = __MCF_SCOPE.V.settings
    if s.enabled == false then return false end
-- 水下呼吸药水：有它就不扣氧，气泡条保持满格
    if type(MCFPotions) == "table" and type(MCFPotions.HasWaterBreathing) == "function" then
        local okB, breathing = MCF_Invoke(MCFPotions.HasWaterBreathing, actor, frame)
        if okB and breathing == true then
            actor.airMax = __MCF_SCOPE.V.AirMax()
            actor.air = actor.airMax
            actor.drownT = nil
            return false
        end
    end
    local maxAir = __MCF_SCOPE.V.AirMax()
    local now = RealSeconds()
    local last = tonumber(actor.airAt)
    local dt = 0
    if now ~= nil and last ~= nil then dt = now - last end
    if now ~= nil then actor.airAt = now end
    if dt < 0 then dt = 0 end
    if dt > 0.5 then dt = 0.5 end
    if dt == 0 then dt = 1 / 60 end
    actor.airMax = maxAir
    local air = tonumber(actor.air)
    if air == nil then air = maxAir end
-- 帧节拍（扣氧 / 回氧共用）：每 airDrainFrames 物理帧（默认 25 帧 ≈ 1 秒）
-- 走一步，一步 airDrainFrames/FPS 秒 = 1 个气泡；帧号不可用时退回按 dt
-- 的连续增减。
    local fps = tonumber(__MCF_SCOPE.FPS) or 25
    local stepFrames = tonumber(s.airDrainFrames) or 25
    if stepFrames < 1 then stepFrames = 1 end
    local step = stepFrames / fps
    local f = tonumber(frame)
    local useFrames = (f ~= nil and f == f)
    if not __MCF_SCOPE.V.HeadUnderWater(actor) then
        -- [Codex 2026-11-20] One of ten bubbles per 0.2 seconds, 2 seconds from empty to full.
        actor.drownT = nil
        if useFrames then
            local recoveryFrames = math.max(1, math.floor(fps * 0.2 + 0.5))
            local lastF = tonumber(actor.airRecoveryAt)
            if lastF == nil then
                actor.airRecoveryAt = f
            elseif f - lastF >= recoveryFrames then
                local ticks = math.floor((f - lastF) / recoveryFrames)
                actor.airRecoveryAt = lastF + ticks * recoveryFrames
                air = math.min(maxAir, air + ticks * maxAir / 10)
            end
            actor.airStepAt = f
        else
            air = math.min(maxAir, air + dt * maxAir / 2)
        end
        actor.air = air
        return false
    end
-- 头在水下：按节拍扣氧
    actor.airRecoveryAt = nil -- [Codex 2026-11-20]
    if useFrames then
        local lastF = tonumber(actor.airStepAt)
        if lastF ~= nil and f - lastF >= stepFrames then
            air = air - step
            actor.airStepAt = f
        elseif lastF == nil then
            actor.airStepAt = f   -- 刚入水：先起表，满 stepFrames 帧后才扣第一步
        end
    else
        air = air - dt            -- 兜底：拿不到帧号就按旧方式连续扣
    end
    if air < 0 then air = 0 end
    actor.air = air
    if air > 0 then
        actor.drownT = nil
        return true
    end
-- 气耗尽：按秒结算窒息伤害（HurtLocal 会走 SendHit，和岩浆灼烧同一条路）
    local every = tonumber(s.drownSeconds) or 1.0
    if every < 0.05 then every = 0.05 end
    local dmg = math.floor(tonumber(s.drownDamage) or 2)
    local accum = (tonumber(actor.drownT) or 0) + dt
    if dmg <= 0 then
        actor.drownT = accum
        return true
    end
    while accum >= every do
        accum = accum - every
        local f = math.floor(tonumber(frame) or 0)
        __MCF_SCOPE.V.HurtLocal(actor, dmg, "drown", f)
    end
    actor.drownT = accum
    return true
end
-- 手动复活（Ctrl+B）
function __MCF_SCOPE.V.OnRevive(params, frame)
    if type(params) ~= "string" then return end
-- 禁复活模式（饥饿游戏）：任何复活请求一律丢弃。
-- 这是所有端共用的入口（共同事件 MCF_PlayerVitalsRevive -> 这里），
-- 在这里拦住就不会出现"某端把人救起来、别的端没救"的不同步。
    if __MCF_SCOPE.V.NoRespawnMode() == true then
        __MCF_SCOPE.SubLogFile("revive rejected (no-respawn mode)")
        return
    end
    local pid, seq = params:match("^([^|]*)|([^|]*)$")
    pid, seq = tonumber(pid), tonumber(seq)
    if pid == nil or seq == nil or seq < 1 then return end
    local rec = __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" then return end
-- 起床战争：自己队的床拆了就不许复活（按这个玩家的队伍判，不按本机）。
-- ★ 但"床拆之前就已经倒地、倒计时已经发出"的那次机会不收回 ——
-- 用 MayRevive 而不是 CanRespawn（见 02_survival 的注释）。
    if __MCF_SCOPE.V.MayRevive(rec) ~= true then
        __MCF_SCOPE.SubLogFile("revive rejected (no respawn chance) pid=" .. tostring(pid))
        return
    end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if seq <= (tonumber(v.reviveSeq) or 0) then return end
    v.reviveSeq = seq
    if v.dead ~= true then return end
    __MCF_SCOPE.Revive(rec, v, frame)
    __MCF_SCOPE.SubLog("revive pid=" .. tostring(pid) .. " seq=" .. tostring(seq))
end
-- 血月筑城强制复活（日出全队复活 / 战地复苏商品）：绕过 NoRespawn 与普通复活资格检查
function __MCF_SCOPE.V.OnBloodmoonRevive(params, frame)
    if type(params) ~= "string" then return false end
    local pid, seq = params:match("^([^|]*)|([^|]*)$")
    pid, seq = tonumber(pid), tonumber(seq)
    if pid == nil or seq == nil or seq < 1 then return false end
    local rec = __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" then return false end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if seq <= (tonumber(v.reviveSeq) or 0) then return false end
    v.reviveSeq = seq
    if v.dead ~= true then return false end
    __MCF_SCOPE.Revive(rec, v, frame)
    v.hp = tonumber(v.hpMax) or v.hp
    if v.hungerMax ~= nil then v.hunger = tonumber(v.hungerMax) else v.hunger = nil end
    __MCF_SCOPE.SubLog("bloodmoon revive pid=" .. tostring(pid) .. " seq=" .. tostring(seq))
    return true
end
-- 血月筑城战地口粮 / 复活后回满：只在共同事件处理里写记录
function __MCF_SCOPE.V.OnBloodmoonHeal(params, frame)
    local pid = tonumber(tostring(params or ""))
    if pid == nil or pid <= 0 then return false end
    local rec = __MCF_SCOPE.P.Record(pid)
    if type(rec) ~= "table" then return false end
    local v = __MCF_SCOPE.V.Normalize(rec)
    if v.dead == true then return false end
    v.hp = tonumber(v.hpMax) or v.hp
    __MCF_SCOPE.SubLog("bloodmoon heal pid=" .. tostring(pid))
    return true
end
-- 重进对局：把记录里的“倒地”状态就地复活
function __MCF_SCOPE.V.ReviveOnRestore(actor, frame) -- 退出重进保留共同死亡状态与复活倒计时
    return false
end
function __MCF_SCOPE.V.TryRevive(actor, frame)
    if type(actor) ~= "table" then return false end
-- 全局禁复活（饥饿游戏）或"床已拆且手上没有已发出的机会"：连广播都不发，
-- 避免白跑一趟事件回环。
    -- 这里判的是本机 actor，所以"自己队床被拆 + 手上没有机会"一起拦掉也没问题
    -- （纯本机行为；机会是否已发放看共同 data 的 respawnAt，各端一致）。
    if __MCF_SCOPE.V.MayRevive(actor) ~= true then
        __MCF_SCOPE.SubLogFile("revive request suppressed (no respawn chance)")
        return false
    end
    local v = __MCF_SCOPE.V.Get(actor)
    if v == nil or v.dead ~= true then return false end
    local pid = actor.playerId or actor.id
    if pid == nil then return false end
    __MCF_SCOPE.V.reviveSeq = __MCF_SCOPE.V.reviveSeq or {}
    local seq = (tonumber(__MCF_SCOPE.V.reviveSeq[pid]) or 0) + 1
    __MCF_SCOPE.V.reviveSeq[pid] = seq
    local payload = string.format("%s|%d", tostring(pid), seq)
    if type(SendScriptEvent) == "function" then
        MCF_Invoke(SendScriptEvent, "MCF_PlayerVitalsRevive",
            string.format("%q", payload), MCF_Target("_mcf_players"), true)
    end
-- 等待共同复活事件 不在发送端提前修改生命状态
    return true
end
-- 死亡掉落
-- 实际掉落交给 script.lua 的 Actors.DropAll（它知道怎么广播 MCF_DropSpawn）。
function __MCF_SCOPE.V.DropAllOnDeath(actor)
    if MCFActors ~= nil and type(MCFActors.DropAll) == "function" then
        local ok, n = MCF_Invoke(MCFActors.DropAll, actor, "death:")
        if ok then
            local count = tonumber(n) or 0
            __MCF_SCOPE.V.lastDeathDrop = count
            if count > 0 then
                __MCF_SCOPE.SubLogFile("death drop pid=" .. tostring(actor.playerId or actor.id)
                    .. " slots=" .. tostring(count))
            end
            return count
        end
    end
    return 0
end
-- 摔伤
__MCF_SCOPE.FALL_TELEPORT_CELLS = 4
-- 摔伤伤害：原版公式 damage = ceil((落差 - 免伤格数) * 每格伤害 * 倍率)。
-- **只有从超过三格高度坠落**才开始掉血。
-- 落差不超过免伤格数（默认 3.0）时一律 0；多 0.001 格都算"超过"，
-- 但要挡掉浮点误差（3.0000001 这种），否则贴着 3 格落地会莫名其妙掉 1 点。
__MCF_SCOPE.FALL_MIN_OVER = 0.001
function __MCF_SCOPE.V.FallDamageFor(dropCells)
    local s = __MCF_SCOPE.V.settings
    local grace = tonumber(s.fallDamageGrace) or 3.0
    local perCell = tonumber(s.fallDamagePerCell) or 1.0
    local mult = tonumber(s.fallDamageMultiplier) or 1.0
    local over = (tonumber(dropCells) or 0) - grace
    if over <= __MCF_SCOPE.FALL_MIN_OVER then return 0 end
    local damage = math.ceil(over * perCell * mult)
    if damage < 1 then damage = 1 end
    if damage > 1000 then damage = 1000 end
    return damage
end
function __MCF_SCOPE.V.TrackFall(actor, frame)
    if type(actor) ~= "table" then return false end
    local Control = MCFActors and MCFActors.Control or nil
    if type(Control) ~= "table" or type(Control.EnsureState) ~= "function" then
        return false
    end
    local ok, ms = MCF_Invoke(Control.EnsureState, actor)
    if not ok or type(ms) ~= "table" then return false end
    local unit = tonumber(actor.unit) or 128
    if unit <= 0 then unit = 128 end
    local y = tonumber(actor.y)
    if y == nil then return false end
    local pid = actor.playerId or actor.id
    if __MCF_SCOPE.V.CheckVoid(actor) then
        local f = tonumber(frame) or 0
        if __MCF_SCOPE.Local.voidSentFrame == nil or math.abs(f - __MCF_SCOPE.Local.voidSentFrame) > 250 then
            __MCF_SCOPE.Local.voidSentFrame = f
            __MCF_SCOPE.V.HurtLocal(actor, 1000, "void", frame)
            __MCF_SCOPE.V.ResetFall()
            __MCF_SCOPE.SubLogFile("void death pid=" .. tostring(pid))
        end
        return false
    end
-- 黏液块反弹（rig/control.lua 置 ms.bounced）：算作一次"落地但不结算摔伤"。
-- 放这里是因为虚空死亡优先级最高：从地图底部弹起来的那一下仍然要先判触发死亡。
-- ★ 不认这一次落地的话，弹跳期间 grounded 恒为 false，起跳基准一直停在最初那一点，
--   几次弹跳之后落在普通方块上，摔伤会按最初的下落高度一次性结算。
    if ms.bounced == true then
        ms.bounced = false
        __MCF_SCOPE.Local.fallActor = pid
        __MCF_SCOPE.Local.fallActive = false
        __MCF_SCOPE.Local.fallTakeoffY = y
        __MCF_SCOPE.Local.fallLastY = y
        return false
    end
    local grounded = ms.grounded == true
-- 换人 / 入水：只重建基准，不结算。
    if __MCF_SCOPE.Local.fallActor ~= pid or actor.inWater == true then
        __MCF_SCOPE.Local.fallActor = pid
        __MCF_SCOPE.Local.fallActive = false
        __MCF_SCOPE.Local.fallTakeoffY = y
        __MCF_SCOPE.Local.fallLastY = y
        return false
    end
-- 瞬移保护：一帧内脚底移动超过 FALL_TELEPORT_CELLS 格，一定是被
-- SetPosition（复活 / 传送）搬走了，不是自由落体，直接重建基准。
    if __MCF_SCOPE.Local.fallLastY ~= nil
        and math.abs(y - __MCF_SCOPE.Local.fallLastY) / unit > __MCF_SCOPE.FALL_TELEPORT_CELLS then
        __MCF_SCOPE.Local.fallActive = false
        __MCF_SCOPE.Local.fallTakeoffY = y
        __MCF_SCOPE.Local.fallLastY = y
        return false
    end
    __MCF_SCOPE.Local.fallLastY = y
    if grounded then
-- 落地：用「起跳点 - 落地点」算落差，真正比离地点低才结算一次
        local takeoffY = __MCF_SCOPE.Local.fallTakeoffY
        local wasAirborne = __MCF_SCOPE.Local.fallActive
        __MCF_SCOPE.Local.fallActive = false
        __MCF_SCOPE.Local.fallTakeoffY = y
        if wasAirborne and takeoffY ~= nil then
            local up = tonumber(Control.UpSign) or 1
            if up >= 0 then up = 1 else up = -1 end
-- ★ 虚空触底重分类：网格外是实心碰撞（rig/control.lua SolidHeight），掉出地图
--   底部的人只会停在底边"虚拟地板"上，永远到不了 CheckVoid 的「底边以下
--   margin 格」——所以触底虚空死亡在这里结算：来源 "void" → ApplyDamage
--   skipTotem=true，不消耗不死图腾（与床战触底检查 06_bed_lifecycle 同源同值）。
--   落点在底边 voidTouchCells 格带内即视为掉出地图；先前行为是把这次落地按
--   巨大落差结算成 "fall" 伤害先烧掉图腾，随后 void 一击必杀。
            local sF = __MCF_SCOPE.V.settings
            local touch = tonumber(sF.voidTouchCells)
            if touch == nil then touch = 0.5 end
            local grid = Control.Grid
            if type(grid) == "table" and touch > 0
                and (tonumber(sF.voidMarginCells) or 0) > 0 then
                local cell = tonumber(grid.cellSize)
                local rows = tonumber(grid.rows)
                local originY = tonumber(grid.originY)
                if cell ~= nil and rows ~= nil and originY ~= nil and cell > 0 then
                    local bottom = (up >= 0) and originY or (originY + rows * cell)
                    if (y - bottom) * up <= cell * touch then
                        local f = tonumber(frame) or 0
                        if __MCF_SCOPE.Local.voidSentFrame == nil
                            or math.abs(f - __MCF_SCOPE.Local.voidSentFrame) > 250 then
                            __MCF_SCOPE.Local.voidSentFrame = f
                            __MCF_SCOPE.V.HurtLocal(actor, 1000, "void", frame)
                            __MCF_SCOPE.V.ResetFall()
                            __MCF_SCOPE.SubLogFile("void landing death pid=" .. tostring(pid))
                        end
                        return true
                    end
                end
            end
            local drop = (takeoffY - y) * up / unit
            local damage = __MCF_SCOPE.V.FallDamageFor(drop)
-- 缓降药水：落地不结算摔伤（原版口径：完全免摔伤）
            if damage > 0 and type(MCFPotions) == "table"
                and type(MCFPotions.HasSlowFalling) == "function" then
                local okS, slowing = MCF_Invoke(MCFPotions.HasSlowFalling, actor, frame)
                if okS and slowing == true then damage = 0 end
            end
            if damage > 0 then
                __MCF_SCOPE.V.HurtLocal(actor, damage, "fall", frame)
                __MCF_SCOPE.V.lastFallDamage = damage
                return true
            end
        end
        return false
    end
-- 空中：第一次离地时只打开标记；起跳点早就在 last grounded 那一帧存好了
    if not __MCF_SCOPE.Local.fallActive then
        __MCF_SCOPE.Local.fallActive = true
        if __MCF_SCOPE.Local.fallTakeoffY == nil then __MCF_SCOPE.Local.fallTakeoffY = y end
    end
    return false
end
-- 近战
-- 返回：face(±1), 鼠标世界 x, 鼠标世界 y（后两个拿不到时为 nil）
function __MCF_SCOPE.V.AimFace(actor)
    local fallback = tonumber(actor.facing) or 1
    if fallback < 0 then fallback = -1 else fallback = 1 end
    local sticky = __MCF_SCOPE.Local.aimSide
    local mx, my = nil, nil
    if type(MCFActors) == "table" and type(MCFActors.MouseWorldRaw) == "function" then
-- MouseWorldRaw 返回 (x, y) 两个值，pcall 的第 2、3 个返回值才是它们
        local ok, wx, wy = pcall(MCFActors.MouseWorldRaw)
        if ok and type(wx) == "number" then
            mx = wx
            if type(wy) == "number" then my = wy end
        end
    end
    if mx == nil then
        return (sticky or fallback), nil, nil
    end
    local unit = tonumber(actor.unit) or 128
    local dx = mx - (tonumber(actor.x) or 0)
    if math.abs(dx) < unit * 0.05 then
        return (sticky or fallback), mx, my
    end
    local side = (dx >= 0) and 1 or -1
    __MCF_SCOPE.Local.aimSide = side
    return side, mx, my
end
function __MCF_SCOPE.V.InFront(dx, face, unit)
    local eps = (tonumber(unit) or 128) * 0.05
    return (dx * face) >= -eps
end
-- 鼠标左键分流用的目标预判。
-- aimOnly=true 时只认鼠标实际点在身体框附近的目标（头顶/身旁生物不抢挖掘）。
function __MCF_SCOPE.V.MeleeTarget(actor, aimOnly)  -- 身前最近的可打击目标（无则 nil）
    if type(actor) ~= "table" then return nil end
    local s = __MCF_SCOPE.V.settings
    if type(s) ~= "table" then return nil end
    local unit = tonumber(actor.unit) or 128
-- 距离和 V.Attack 用同一套：物品（锄头）写了 reach 就用它的，否则全局值。
-- 两边不一致会出现"预判能打、结算打空"或反过来，所以必须共用 HeldReach。
    local reachCells = (type(__MCF_SCOPE.V.HeldReach) == "function")
        and __MCF_SCOPE.V.HeldReach(actor) or nil
    if reachCells == nil then reachCells = tonumber(s.attackReachCells) or 3 end
    local reach = reachCells * unit
-- face 取鼠标那一侧；mx/my 是鼠标世界坐标（拿不到为 nil），用来"打鼠标指着的人"
    local face, mx, my = __MCF_SCOPE.V.AimFace(actor)
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return nil end
    local list = {}
    if MCFActors ~= nil and type(MCFActors.List) == "function" then
        local ok, got = MCF_Invoke(MCFActors.List)
        if ok and type(got) == "table" then list = got end
    end
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.Targets) == "function" then
        local okR, remotes = MCF_Invoke(MCFPlayers.Remote.Targets)
        if okR and type(remotes) == "table" then
            for i = 1, #remotes do list[#list + 1] = remotes[i] end
        end
    end
    local myTeam = tonumber(actor.teamId)
    if myTeam == nil and type(GetLocalTeamId) == "function" then
        myTeam = tonumber(GetLocalTeamId())
    end
    local selfPid = tonumber(actor.playerId)
    local aimFlag = (aimOnly == true)
    local aimUp = 1
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table" then
        aimUp = (tonumber(MCFActors.Control.UpSign) == -1) and -1 or 1
    end
    local bodyCfg = (type(MCFActors) == "table" and type(MCFActors.Config) == "table") and MCFActors.Config or {}
    local aimHalfW = (tonumber(bodyCfg.bodyHalfWidth) or 0.2) * unit
    local aimBodyH = (tonumber(bodyCfg.bodyHeight) or 1.75) * unit
    local aimTol = unit * 0.35
    local mobAimTol = unit * 0.65
    local function PlayerAimed(ox, oy)
        if not aimFlag or mx == nil or my == nil then return true end
        local d = (my - oy) * aimUp
        if d < -aimTol or d > aimBodyH + aimTol then return false end
        return math.abs(mx - ox) <= aimHalfW + aimTol
    end
    local function MobAimed(c)
        if not aimFlag or mx == nil or my == nil then return true end
        if type(c) ~= "table" or c.aimDist2 == nil then return false end
        return c.aimDist2 <= mobAimTol * mobAimTol
    end
    local best, bestScore = nil, nil
    for i = 1, #list do
        local other = list[i]
        if type(other) == "table" then
            local pid = tonumber(other.playerId)
            if pid == nil and other.id ~= nil and MCFActors ~= nil
                and type(MCFActors.Get) == "function" then
                local target = MCFActors.Get(other.id)
                if type(target) == "table" then pid = tonumber(target.playerId) end
            end
            local ox, oy = tonumber(other.x), tonumber(other.y)
            if pid ~= nil and ox ~= nil and oy ~= nil
                and other.id ~= actor.id
                and (selfPid == nil or pid ~= selfPid)
                and __MCF_SCOPE.V.TargetAlive(pid)
-- 测试假人不看队伍（它可能被刷在同队侧），其余一律按敌我过滤
-- 敌我判定统一走 V.IsHostile（饥饿游戏按 8 阵营，其余按引擎同一边）
                and (other.isTestDummy == true or s.friendlyFire == true
                    or __MCF_SCOPE.V.IsHostile(pid, __MCF_SCOPE.V.TargetTeam(pid, other), myTeam))
                and PlayerAimed(ox, oy) then
                local dx, dy = ox - ax, oy - ay
                local dist = math.sqrt(dx * dx + dy * dy)
-- 和 V.Attack 完全一致的规则：只认鼠标那一侧的目标，身后的一律不算。
                if dist <= reach and __MCF_SCOPE.V.InFront(dx, face, unit) then
-- 谁离鼠标近就打谁：鼠标指着的人优先；没有鼠标信息时退回离人物最近
                    local score = dist
                    if mx ~= nil and my ~= nil then
                        local tx, ty = ox - mx, oy - my
                        score = tx * tx + ty * ty
                    end
                    local blocked = nil
                    if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                        blocked = MCFPlayers.AttackBlocked(ax, ay, ox, oy)
                    end
                    if blocked == nil and (bestScore == nil or score < bestScore) then
                        best, bestScore = pid, score
                    end
                end
            end
        end
    end
-- 动物也算"这一下是攻击"：点在动物身上时不能被当成挖脚下那块方块。
-- 判定与打人同一套（身前 / reach / 视线），鼠标离谁近就算谁。
    if type(MCFMob) == "table" and type(MCFMob.HitCandidates) == "function" then
        local function PickMob(loose)
            local opts = loose and { loose = true, aim = mx and my and { x = mx, y = my } or nil }
                or { aim = mx and my and { x = mx, y = my } or nil }
            local okMob, mobList = MCF_Invoke(MCFMob.HitCandidates, ax, ay, reach, face, unit, opts)
            if not okMob or type(mobList) ~= "table" then return false end
            for i = 1, #mobList do
                local c = mobList[i]
                local blocked = nil
                if MCFPlayers ~= nil and type(MCFPlayers.AttackBlocked) == "function" then
                    blocked = MCFPlayers.AttackBlocked(ax, ay, c.x, c.y)
                end
                if blocked == nil and MobAimed(c) then
                    local score = c.aimDist2 or (c.dist * c.dist)
                    if score == nil or (mx == nil and c.aimDist2 == nil) then
                        local tx, ty = c.x - mx, c.y - my
                        score = (mx ~= nil and my ~= nil) and (tx * tx + ty * ty) or c.dist
                    end
                    if bestScore == nil or score < bestScore then
                        best, bestScore = c.id, score
                    end
                end
            end
            return true
        end
        PickMob(false)
        if best == nil then PickMob(true) end
    end
    return best
end
-- 战斗特效 / 攻击音效分发
-- combat_fx.lua 负责按攻击朝向生成 sweep/spell/spark 动图 + 四类攻击音效；
-- 万一它没加载（老存档/裁剪包），回退到旧的通用 attack 音效，至少不静音。
function __MCF_SCOPE.V.PlayCombatFx(actor, kind, frame, target, soundKind)
    local fx = __MCF_SCOPE.P.CombatFx
    if fx ~= nil and type(fx.Attack) == "function" then
        MCF_Invoke(fx.Attack, actor, kind, frame, target, soundKind)
        return true
    end
    if __MCF_SCOPE.P.SoundEvents ~= nil and type(__MCF_SCOPE.P.SoundEvents.Fx) == "function" then
        MCF_Invoke(__MCF_SCOPE.P.SoundEvents.Fx, "attack", actor.playerId or actor.id, nil, frame)
    end
    return false
end
-- 受伤粒子：命中结算每个端都会走到 V.OnHit，各自在本地生成，无需广播
function __MCF_SCOPE.V.PlayHurtFx(pid, frame, amount)
    local fx = __MCF_SCOPE.P.CombatFx
    if fx ~= nil and type(fx.Hurt) == "function" then
        MCF_Invoke(fx.Hurt, pid, frame, amount)
        return true
    end
    return false
end
-- 当前手里拿的物品名（"" = 空手）。统一从这里取，避免各处解析不一致。
function __MCF_SCOPE.V.HeldItemOf(actor)
    if type(actor) ~= "table" then return "" end
    local item = nil
    if MCFActors ~= nil and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then item = name end
    end
    if item == nil then item = actor.heldItem end
    if type(item) ~= "string" then return "" end
    return item
end
-- 切换手持物品 → 蓄力清零（"掏出武器时蓄力条是空的"）
-- · 只在本机记录上一帧手里的物品名；换到别的物品 / 空手都算切换。
-- · 切换后把蓄力基准帧设为当前帧：条从 0 开始长，
-- 这一下如果立刻砍出去，按当前（很小）的蓄力结算，伤害自然很低。
-- · ★ 交换物品不会锁住攻击：早刀门只看「上一刀」的时间，
-- 换手后仍能立刻出刀，只是刀软。
-- 返回 true = 这一帧发生了切换
function __MCF_SCOPE.V.SyncHeld(actor, frame)
    if type(actor) ~= "table" then return false end
    local item = __MCF_SCOPE.V.HeldItemOf(actor)
    local now = tonumber(frame)
    if now ~= nil and now ~= now then now = nil end
    if __MCF_SCOPE.Local.lastHeldItem == nil then
        __MCF_SCOPE.Local.lastHeldItem = item
        __MCF_SCOPE.Local.chargeBaseFrame = now
        return false
    end
    if item ~= __MCF_SCOPE.Local.lastHeldItem then
        __MCF_SCOPE.Local.lastHeldItem = item
        __MCF_SCOPE.Local.chargeBaseFrame = now
        __MCF_SCOPE.Local.lastAttackFrame = nil
        __MCF_SCOPE.Local.attackCharge = 0
        return true
    end
    return false
end
-- 当前手里的武器类型："fist" / "sword" / "bow" / "crossbow" / "spear" / "pickaxe" / "shovel" / "axe"
-- 第二个返回值是工具 tier（斧头按它查 attackSpeed.axeByTier）。
function __MCF_SCOPE.V.WeaponKind(actor)
    if type(actor) ~= "table" then return "fist" end
    local item = __MCF_SCOPE.V.HeldItemOf(actor)
    if item == "" then return "fist" end
-- 弓 / 弩：单独两类。不返回 sword，否则会被近战攻速/横扫逻辑吃掉。
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
        local wk0 = __MCF_SCOPE.P.WeaponKindOf(item)
        if wk0 == "bow" then return "bow", 0 end
        if wk0 == "crossbow" then return "crossbow", 0 end
        if wk0 == "spear" then return "spear", 0 end
    end
-- 剑：WEAPONS 表里的（P.WeaponOf 直接返回伤害，nil = 不是剑）
-- 锄头：单独一类，走 attackSpeed.hoe（原版锄头攻速修正 -3 → 1.0 次/秒）。
-- 不单列的话会被下面这条"任何 weapon+damage 物品都算剑"吃掉，变成 1.2 次/秒。
    if type(__MCF_SCOPE.P.WeaponKindOf) == "function" then
        local wk = __MCF_SCOPE.P.WeaponKindOf(item)
        if wk == "hoe" then return "hoe", 0 end
    end
    if type(__MCF_SCOPE.P.WeaponOf) == "function" and __MCF_SCOPE.P.WeaponOf(item) ~= nil then
        return "sword", 0
    end
    if type(__MCF_SCOPE.P.ToolOf) == "function" then
        local tool, tier = __MCF_SCOPE.P.ToolOf(item)
        if tool == "pickaxe" or tool == "shovel" or tool == "axe" then
            return tool, math.floor(tonumber(tier) or 1)
        end
    end
    return "fist", 0
end
-- 斧按材质分档：木·石·铜 0.8 / 铁 0.9 / 金·钻·合金 1.0
function __MCF_SCOPE.V.AttackSpeed(actor)
    local s = __MCF_SCOPE.V.settings
    local cfg = s.attackSpeed
    if type(cfg) ~= "table" then return 4.0 end
-- 物品级攻速优先（长矛 7 材质各自的原版攻速写在物品定义里）
    local held = __MCF_SCOPE.V.HeldItemOf(actor)
    if type(__MCF_SCOPE.P.WeaponAttackSpeed) == "function" then
        local itemSpeed = __MCF_SCOPE.P.WeaponAttackSpeed(held)
        if itemSpeed ~= nil and itemSpeed > 0 then return itemSpeed end
    end
    local kind, tier = __MCF_SCOPE.V.WeaponKind(actor)
    if kind == "axe" then
        local byTier = cfg.axeByTier
        local lv = math.floor(tonumber(tier) or 1)
        if lv < 1 then lv = 1 end
        if lv > 6 then lv = 6 end
        local sp = (type(byTier) == "table") and tonumber(byTier[lv]) or nil
        if sp == nil then sp = tonumber(cfg.sword) or 1.0 end
        return sp
    end
    local sp = tonumber(cfg[kind])
    if sp == nil then sp = tonumber(cfg.base) or 4.0 end
    return sp
end
-- 当前武器满蓄力要多少物理帧 = 25 / 攻速
function __MCF_SCOPE.V.AttackCooldown(actor)
    local s = __MCF_SCOPE.V.settings
    local speed = __MCF_SCOPE.V.AttackSpeed(actor)
    if speed ~= speed or speed <= 0 then speed = 1.0 end
    if speed > 20 then speed = 20 end
    local frames = math.floor(__MCF_SCOPE.FPS / speed + 0.5)
    local swingFrames = math.floor((tonumber(s.attackSwingSeconds) or 0.40) * __MCF_SCOPE.FPS + 0.5)
    if swingFrames < 1 then swingFrames = 1 end
    if frames < swingFrames then frames = swingFrames end
    if frames < 1 then frames = 1 end
    if frames > 240 then frames = 240 end
    return frames
end
-- 当前蓄力进度（0..1）—— 给鼠标跟随的蓄力条 HUD 用
-- · p = 自上一刀以来走了多少个冷却帧；p >= 1 表示冷却走满、这一刀是满伤害。
-- · 和 V.Attack 里的伤害倍率严格对应：
-- damage 倍率 = chargeDamageMin + (1 - chargeDamageMin) × p^chargeDamagePower
-- 默认 0.2 + 0.8 × p²，所以玩家看条就是在看伤害
-- （条到 earlyAttackWindow 就能早刀，到顶是重击）。
-- · 冷却帧 = 25 / 该武器攻速（剑 16 / 斧 25~31 / 镐 21 / 锹 25），
-- 和 V.Attack 用同一个 V.AttackCooldown，保证条与手感一致。
-- 返回值：charge（0..1），ready（是否已走满）
function __MCF_SCOPE.V.AttackCharge(actor, frame)
    local s = __MCF_SCOPE.V.settings
    local frameNow = tonumber(frame) or 0
    if frameNow ~= frameNow then frameNow = 0 end
-- 换手检测放在这里：HUD 每帧都会问一次，掏出武器的那一帧条就会被清空
    __MCF_SCOPE.V.SyncHeld(actor, frameNow)
    local cooldownFrames = __MCF_SCOPE.V.AttackCooldown(actor)
    local origin = __MCF_SCOPE.Local.lastAttackFrame or __MCF_SCOPE.Local.chargeBaseFrame
    if origin == nil then return 0, false end
    local since = frameNow - origin
    if since < 0 then return 1, true end  -- 帧号倒退（重开 / 回放定位）
    local charge = since / cooldownFrames
    if charge > 1 then charge = 1 end
    if charge < 0 then charge = 0 end
    return charge, (since >= cooldownFrames)
end
-- 从被操控人物朝鼠标方向挥击：命中范围内最近的一个「别人的人物」。
