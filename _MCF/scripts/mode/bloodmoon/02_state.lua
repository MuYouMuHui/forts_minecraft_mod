-- scripts/mode/bloodmoon/02_state.lua —— 阶段状态机 / 波次导演 / 复活与结算
-- 阶段：prep(白天备战) → dusk(黄昏 10s) → night(普通夜 150s) 或 bloodmoon(血月夜 120s)
--       → dawn(日出 12s，全队复活 + 补给站刷新) → 下一夜 … → victory / defeat
-- 计时单位：帧（25 帧/秒），每帧减 1，只在 data.mcfBloodmoon 上写确定性状态。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

local function Frames(sec) return math.max(1, math.floor(sec * (B.FPS or 25) + 0.5)) end

-- 取当前阶段的显示文本 key
function B.PhaseKey(st)
    local cfg = B.Config()
    local map = cfg.PhaseText or {}
    local phase = (st ~= nil and st.phase) or "prep"
    return map[phase] or ("bm_phase_" .. tostring(phase))
end

-- 初始化 / 重建本局共享状态
function B.BuildState()
    local st = B.Shared(true)
    if st == nil then return nil end
    local cfg = B.Config()
    local eco = cfg.Economy or {}
    st.formation = B.Formation()
    st.wavesTarget = B.TargetWaves()
    st.bloodmoonEvery = B.BloodmoonEvery()
    st.prepSeconds = B.PrepSeconds()
    st.difficulty = B.DetailString("difficulty", "DefaultDifficulty", "normal")
    st.world = B.DetailString("world", "DefaultWorld", "random")
    st.night = 1
    st.phase = "prep"
    st.phaseLeft = Frames(st.prepSeconds)
    st.phaseTotal = st.phaseLeft
    st.wave = 0
    st.batchesLeft = 0
    st.batchTimer = 0
    st.kills = 0
    st.gold = tonumber(eco.StartingGold) or 40
    st.levels = st.levels or {}
    st.wallHp = st.wallHp or {}
    st.boss = nil
    st.bossId = nil
    st.reviveCount = st.reviveCount or 0
    st.totalFrames = 0
    st.lastSpawnSeq = 0
    st.ventsBuilt = false
    st.shopOpen = false
    st.finished = false
    if type(st.bases) ~= "table" then st.bases = {} end
    -- 刷怪口：左右边缘附近各 2 个，共 4 个（按列号；高度取地表）
    local cols = B.Cols()
    local margin = tonumber((cfg.Director or {}).SpawnEdgeMargin) or 14
    st.vents = st.vents or {}
    if #st.vents == 0 then
        st.vents = {
            { col = margin, row = B.SurfaceRow(margin) },
            { col = math.floor(margin * 0.6), row = B.SurfaceRow(math.floor(margin * 0.6)) },
            { col = cols - 1 - margin, row = B.SurfaceRow(cols - 1 - margin) },
            { col = cols - 1 - math.floor(margin * 0.6), row = B.SurfaceRow(cols - 1 - math.floor(margin * 0.6)) },
        }
    end
    return st
end

-- 模式装配：投出血月筑城时调用（地形生成前）。这里只做本地准备，不写 data。
function B.Prepare(detail)
    B.localDetail = detail
    B.ready = true
    B.Log("prepare formation=" .. tostring(B.Formation()) .. " waves=" .. tostring(B.TargetWaves()))
end

-- 地形生成完成后：补刷怪口并初始化状态（各端一致）
function B.PostGenerate()
    local st = B.BuildState()
    if st == nil then return false end
    local cfg = B.Config()
    local dir = cfg.Director or {}
    for i = 1, #st.vents do
        local col = math.floor(tonumber(st.vents[i].col) or 0)
        if col < 0 then col = 0 end
        if col > B.Cols() - 1 then col = B.Cols() - 1 end
        st.vents[i].col = col
        st.vents[i].row = B.SurfaceRow(col)
    end
    if type(B.BuildStarterBases) == "function" then
        local okBase = MCF_Invoke(B.BuildStarterBases, st)
        if not okBase then B.Log("starter base build failed") end
    end
    if type(B.BuildSpawnRanges) == "function" then
        local okRange = MCF_Invoke(B.BuildSpawnRanges, st)
        if not okRange then B.Log("spawn ranges build failed") end
    end
    B.Log("state ready vents=" .. tostring(#st.vents) .. " bases=" .. tostring(#(st.bases or {})))
    return true
end

-- 出生点：合作模式统一在基础基地内；对抗模式按队伍左右分边
function B.SpawnPointFor(clientIndex, teamId)
    local cols = B.Cols()
    local base = nil
    if type(B.BaseFor) == "function" then base = B.BaseFor(teamId) end
    local col
    if base ~= nil then
        col = tonumber(base.col) or math.floor(cols * 0.5)
        if B.Formation() ~= "versus" then
            col = col + ((tonumber(clientIndex) or 0) % 3 - 1) * 3
        end
        if type(B.StarterSpawnPoint) == "function" then
            local x, y = B.StarterSpawnPoint(base, col)
            if x ~= nil and y ~= nil then return x, y end
        end
    elseif B.Formation() == "versus" then
        if (tonumber(teamId) or 0) % 2 == 0 then col = math.floor(cols * 0.25) else col = math.floor(cols * 0.75) end
    else
        col = math.floor(cols * 0.5) + ((tonumber(clientIndex) or 0) % 3 - 1) * 3
    end
    if col < 1 then col = 1 end
    if col > cols - 2 then col = cols - 2 end
    local row = B.SurfaceRow(col)
    local x, y = B.WorldOf(col, row)
    return x, y
end

-- 统计当前存活的己方怪物（tag 以 bm_ 开头）
function B.CountAlive()
    if type(MCFMob) ~= "table" or type(MCFMob.ListAlive) ~= "function" then return 0 end
    local ok, list = pcall(MCFMob.ListAlive)
    if not ok or type(list) ~= "table" then return 0 end
    local n = 0
    for i = 1, #list do
        local rec = list[i]
        if type(rec) == "table" and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_" and rec.alive ~= false then
            n = n + 1
        end
    end
    return n
end

-- 本夜总怪数
local function NightCount(st, waveNo)
    local cfg = B.Config()
    local dir = cfg.Director or {}
    local base = tonumber(dir.BaseCount) or 4
    local per = tonumber(dir.PerWaveCount) or 2.2
    local mul = (B.DiffMul().count) or 1
    local total = base + per * waveNo
    if waveNo % st.bloodmoonEvery == 0 then
        total = total * (tonumber(dir.BloodmoonCountMul) or 1.75)
    end
    total = math.floor(total * mul + 0.5)
    if total < 3 then total = 3 end
    return total
end

-- 通知结算端发一批怪（只发事件，不直接生成；各端 OnSpawnEvent 统一落地）
local function RequestSpawn(kind, vent, hpMul, waveNo)
    if not B.IsAuthority() then return false end
    local x, y = B.WorldOf(vent.col, vent.row)
    if x == nil then return false end
    local packet = string.format("%s|%.2f|%.2f|%d|%d", kind, x, y, math.floor((hpMul or 1) * 1000), waveNo or 1)
    if type(Grid.Api) == "table" and type(Grid.Api.SendEventLater) == "function" then
        local sent = Grid.Api.SendEventLater("MCF_BmSpawn", packet, MCF_Target("_mcf"))
        if sent ~= true then
            MCF_Invoke(Grid.Api.SendEventLater, "MCF_BmSpawn", packet, "")
        end
        return true
    end
    if type(MCF_BmSpawn) == "function" then MCF_BmSpawn(packet) end
    return true
end
B.RequestSpawn = RequestSpawn

-- 开始一夜：决定是否血月
local function StartNight(st, cfg)
    local phase = cfg.Phases or {}
    st.nightPhase = (st.night % st.bloodmoonEvery == 0) and "bloodmoon" or "night"
    st.phase = st.nightPhase
    local sec = (st.nightPhase == "bloodmoon") and (tonumber(phase.Bloodmoon) or 120)
        or (tonumber(phase.Night) or 150)
    st.phaseTotal = Frames(sec)
    st.phaseLeft = st.phaseTotal
    st.wave = 0
    st.nightTotal = NightCount(st, st.night)
    st.spawnedThisNight = 0
    st.batchesLeft = st.nightTotal
    local dir = cfg.Director or {}
    st.batchTimer = Frames(tonumber(dir.BatchInterval) or 2.4)
    st.bloodmoonSpawned = false
    B.Log("night " .. tostring(st.night) .. " start phase=" .. tostring(st.phase)
        .. " total=" .. tostring(st.nightTotal))
end

-- 每帧推进阶段（由 mode.lua 的 Update 调；所有端确定性一致）
function B.Update(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true then return end
    local cfg = B.Config()
    local phases = cfg.Phases or {}
    local dir = cfg.Director or {}
    st.totalFrames = (tonumber(st.totalFrames) or 0) + 1
    local phase = st.phase
    -- 夜晚：导演分批刷怪
    if phase == "night" or phase == "bloodmoon" then
        local left = tonumber(st.batchesLeft) or 0
        if left > 0 then
            st.batchTimer = (tonumber(st.batchTimer) or 0) - 1
            if st.batchTimer <= 0 then
                local waveNo = tonumber(st.night) or 1
                local batch = (tonumber(dir.BatchBase) or 2)
                    + math.floor((waveNo - 1) / math.max(1, tonumber(dir.BatchStepWave) or 3))
                local maxB = tonumber(dir.BatchMax) or 6
                if batch > maxB then batch = maxB end
                if batch > left then batch = left end
                local alive = B.CountAlive()
                local maxAlive = tonumber(dir.MaxAlive) or 48
                if alive + batch > maxAlive then batch = math.max(0, maxAlive - alive) end
                local vents = st.vents or {}
                local seq = tonumber(st.lastSpawnSeq) or 0
                for i = 1, batch do
                    seq = seq + 1
                    local vent = nil
                    if type(B.SpawnVentFor) == "function" then vent = B.SpawnVentFor(seq) end
                    if vent == nil then
                        vent = vents[1 + ((seq - 1) % math.max(1, #vents))] or { col = 5, row = B.SurfaceRow(5) }
                    end
                    local kind = "bm_zombie"
                    if phase == "bloodmoon" and waveNo >= st.bloodmoonEvery then
                        local golemEvery = tonumber((cfg.Director or {}).BloodmoonGolemCount) or 1
                        if golemEvery > 0 and (seq % 7 == 0) then kind = "bm_golem" end
                    end
                    RequestSpawn(kind, vent, 1, waveNo)
                end
                st.lastSpawnSeq = seq
                st.batchesLeft = left - batch
                st.spawnedThisNight = (tonumber(st.spawnedThisNight) or 0) + batch
                st.wave = (tonumber(st.wave) or 0) + batch
                local interval = tonumber(dir.BatchInterval) or 2.4
                local minI = tonumber(dir.BatchIntervalMin) or 0.9
                local ratio = 1 - (tonumber(st.phaseLeft) or 0) / math.max(1, tonumber(st.phaseTotal) or 1)
                local cur = interval + (minI - interval) * ratio
                st.batchTimer = Frames(cur)
            end
        end
        -- 血月夜 Boss：进入血月后第一次批量倒计时到一半时由结算端请求
        if phase == "bloodmoon" and st.bloodmoonSpawned ~= true and B.IsAuthority() then
            if (tonumber(st.batchesLeft) or 0) <= math.floor((tonumber(st.nightTotal) or 0) * 0.5) then
                st.bloodmoonSpawned = true
                local vent = nil
                if type(B.SpawnVentFor) == "function" then
                    vent = B.SpawnVentFor((tonumber(st.night) or 1) * 131 + 17)
                end
                if vent == nil then
                    vent = (st.vents or {})[1] or { col = B.Cols() - 6, row = B.SurfaceRow(B.Cols() - 6) }
                end
                RequestSpawn("bm_boss", vent, 1, tonumber(st.night) or 1)
                B.Log("bloodmoon boss requested")
            end
        end
    end
    -- 阶段倒计时
    st.phaseLeft = (tonumber(st.phaseLeft) or 0) - 1
    if st.phaseLeft > 0 then return end
    -- 阶段切换
    if phase == "prep" then
        st.phase = "dusk"
        st.phaseTotal = Frames(tonumber(phases.Dusk) or 10)
        st.phaseLeft = st.phaseTotal
        B.Log("phase -> dusk")
    elseif phase == "dusk" then
        StartNight(st, cfg)
    elseif phase == "night" or phase == "bloodmoon" then
        local alive = B.CountAlive()
        if alive > 0 then
            -- 时间到但还有怪：给 15 秒清场加时（只加一次，不无限续）
            if st.overtime ~= true then
                st.overtime = true
                st.phaseLeft = Frames(15)
                B.Log("overtime: alive=" .. tostring(alive))
                return
            end
        end
        st.overtime = false
        -- 结算奖励
        local eco = cfg.Economy or {}
        local bonus = (tonumber(eco.WaveClearBonus) or 10)
            + (tonumber(eco.WaveClearBonusPerWave) or 3) * (tonumber(st.night) or 1)
        if phase == "bloodmoon" then bonus = bonus + (tonumber(eco.BloodmoonClearBonus) or 35) end
        if B.IsAuthority() then
            st.gold = math.min(tonumber(eco.MaxGold) or 9999, (tonumber(st.gold) or 0) + bonus)
        end
        local target = tonumber(st.wavesTarget) or 0
        if target > 0 and (tonumber(st.night) or 1) >= target then
            st.phase = "victory"
            st.finished = true
            st.phaseTotal = Frames(tonumber(phases.Victory) or 25)
            st.phaseLeft = st.phaseTotal
            B.Log("victory night=" .. tostring(st.night))
            return
        end
        st.phase = "dawn"
        st.phaseTotal = Frames(tonumber(phases.Dawn) or 12)
        st.phaseLeft = st.phaseTotal
        st.lastDawnRevive = tonumber(st.reviveCount) or 0
        st.reviveCount = (tonumber(st.reviveCount) or 0) + 1
        st.overtime = false
        B.Log("phase -> dawn (revive wave " .. tostring(st.reviveCount) .. ")")
    elseif phase == "dawn" then
        st.night = (tonumber(st.night) or 1) + 1
        st.phase = "prep"
        st.phaseTotal = Frames(tonumber(st.prepSeconds) or 180)
        st.phaseLeft = st.phaseTotal
        B.Log("phase -> prep night=" .. tostring(st.night))
    else
        -- victory / defeat 演出结束：停在终态
        st.phaseLeft = 1
    end
end

-- 某个玩家阵亡时：合作模式全灭 → 当晚失守（在夜晚阶段才判定，白天阵亡不算）
function B.OnPlayerDeath(pid)
    local st = B.Shared(false)
    if st == nil or st.finished then return end
    local formation = st.formation or "coop"
    if formation ~= "coop" then return end
    -- 查存活玩家（Grid.Player / MCFActors 皆可；读不到就不判负，避免误杀）
    local alive = 0
    if type(MCFPlayers) == "table" and type(MCFPlayers.AliveCount) == "function" then
        local ok, n = pcall(MCFPlayers.AliveCount)
        if ok then alive = tonumber(n) or 0 end
    end
    if alive <= 0 and (st.phase == "night" or st.phase == "bloodmoon") then
        st.phase = "defeat"
        st.finished = true
        st.phaseTotal = Frames(20)
        st.phaseLeft = st.phaseTotal
        B.Log("defeat: all players down at night " .. tostring(st.night))
    end
end

-- HUD 文案数据（表现层每帧读取）
function B.HudInfo()
    local st = B.Shared(false)
    if st == nil then return nil end
    local sec = math.max(0, math.ceil((tonumber(st.phaseLeft) or 0) / (B.FPS or 25)))
    return {
        phase = st.phase,
        night = st.night,
        phaseSec = sec,
        gold = st.gold,
        wave = st.wave,
        nightTotal = st.nightTotal,
        enemiesLeft = B.CountAlive(),
        boss = st.boss,
        finished = st.finished,
    }
end

-- 模式重置：收起本地表现与临时缓存
function B.Reset()
    B.ready = false
    B.localDetail = nil
    B.pathCache = {}
    B.zoneInfo = nil
    if type(B.ResetHud) == "function" then B.ResetHud() end
end

-- 存档恢复：状态都在 data.mcfBloodmoon 共用快照里，无需额外重建
function B.Restore()
    B.ready = true
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_state"] = true
return B