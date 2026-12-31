-- scripts/mode/bloodmoon/02_state.lua —— 阶段状态机 / 波次导演 / 复活与结算
-- 阶段：prep(06:00-18:00 备战，默认 48s) → night(18:00-06:00 普通夜) / bloodmoon(18:00-06:00 血月夜)，均默认 144s
--       → dawn(日出 12s，全队复活和夜间结算) → 下一夜 … → victory / defeat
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
-- 在指定维度的权威方块表上执行函数：临时切视图维度与预测盲视，结束后恢复；出错也安全回滚
function B.InBmDim(dim, fn)
    if type(fn) ~= "function" then return nil end
    local target = math.max(0, math.floor(tonumber(dim) or 0))
    if type(Blocks) ~= "table" or type(Blocks.WithViewDim) ~= "function" then
        local ok, a, b, c = pcall(fn)
        if ok then return a, b, c end
        return nil
    end
    local ok, a, b, c = pcall(function()
        return Blocks.WithViewDim(target, function()
            local prevBlind = nil
            if type(Blocks.SetPredictBlind) == "function" then prevBlind = Blocks.SetPredictBlind(true) end
            local okF, ra, rb, rc = pcall(fn)
            if prevBlind ~= nil then Blocks.SetPredictBlind(prevBlind) end
            if not okF then return nil end
            return ra, rb, rc
        end)
    end)
    if ok then return a, b, c end
    return nil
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
    -- 群系项已整组移出投票（选什么都不影响生成）：不再落 st.world
    st.night = 1
    st.phase = "prep"
    st.phaseLeft = Frames(st.prepSeconds)
    st.phaseTotal = st.phaseLeft
    st.wave = 0
    st.batchesLeft = 0
    st.batchTimer = 0
    st.kills = 0
    st.gold = tonumber(eco.StartingGold) or 40
    st.levels = {}
    st.nav,st.cooldowns,st.wallStamp,st.bmBlockIds=nil,{},{},{}
    st.wallHp = {}
    st.bmPlaced = {}
    st.bmPlacedCount = 0
    st.bmMobBlocks = {}
    st.bmMobBy = {}
    st.blockRev = 0
    st.bmDigClaim = {}
    st.bmDigFrame = {}
    st.boss = nil
    st.bossId = nil
    st.winnerTeam = nil
    st.overtime = false
    st.bmRefillTimer = 0
    st.bmDawnUntil = nil
    st.reviveCount = 0
    st.bmDayReviveAt = {} -- 白天阵亡复活截止帧（pid -> frame）
    st.bmSpeedMul = 1 -- 调试倍速：阶段倒计时每帧推进倍率（1 = 正常，5 = 五倍速）
    st.totalFrames = 0
    st.lastSpawnSeq = 0
    st.ventsBuilt = false
    st.shopOpen = false
    st.finished = false
    st.bases = {}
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
    if type(B.PushBuffs) == "function" then B.PushBuffs() end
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
-- 统计当前存活的己方怪物（tag 以 bm_ 开头或带波次普通怪标记；直接读共享表）
function B.CountAlive()
    local box = (type(data) == "table") and data.mcfMobs or nil
    local list = (type(box) == "table") and box.list or nil
    if type(list) ~= "table" then return 0 end
    local n = 0
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.alive ~= false and rec.poof ~= true and
            (rec.bmWaveMob == true or (type(rec.tag) == "string" and string.sub(rec.tag, 1, 3) == "bm_")) then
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
    local mul = (type(B.PlayerDifficultyScale) == "function" and B.PlayerDifficultyScale()) or (B.DiffMul().count) or 1
    st.nightScale = mul
    local total = base + per * waveNo
    -- 首夜兵力系数。
    if waveNo <= 1 then total = total * (tonumber(dir.FirstNightMul) or 1) end
    if waveNo % st.bloodmoonEvery == 0 then
        total = total * (tonumber(dir.BloodmoonCountMul) or 1.75)
    end
    total = math.floor(total * mul + 0.5)
    if total < 3 then total = 3 end
    return total
end
-- 引擎确定性整数随机（GetRandomInteger 缺失时退回下界），只在共同生成事件内调用
local function RandInt(lo, hi)
    lo = math.floor(tonumber(lo) or 0)
    hi = math.floor(tonumber(hi) or lo)
    if hi < lo then hi = lo end
    if type(GetRandomInteger) == "function" then
        local ok, v = pcall(GetRandomInteger, lo, hi, "MCF bloodmoon kit") -- 同步装备抽取结果
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    return lo
end
-- 抽一件随身工具：按 BM.AI.Tool 的权重，返回 "" / shovel / pickaxe / axe
local function RandTool(cfg)
    local ai = (type(cfg) == "table") and cfg.AI or nil
    local tc = (type(ai) == "table" and type(ai.Tool) == "table") and ai.Tool or {}
    local empty = math.max(0, tonumber(tc.Empty) or 40)
    local shovel = math.max(0, tonumber(tc.Shovel) or 20)
    local pick = math.max(0, tonumber(tc.Pickaxe) or 20)
    local axe = math.max(0, tonumber(tc.Axe) or 20)
    local total = empty + shovel + pick + axe
    if total <= 0 then return "" end
    local r = RandInt(1, math.floor(total))
    if r <= empty then return "" end
    r = r - empty
    if r <= shovel then return "shovel" end
    r = r - shovel
    if r <= pick then return "pickaxe" end
    return "axe"
end
-- 所有实例在同一生成事件按同样顺序抽取背包和工具。
function B.RollKit()
    local cfg=B.Config() -- 当前装备池
    local inv=cfg.AI.Inventory -- 随身泥土范围
    local dirt=RandInt(inv.DirtMin,inv.DirtMax) -- 先抽方块
    return dirt,RandTool(cfg)
end
-- 沿地表寻找两格净空，刷怪口不得位于液体中。
local function RequestSpawn(kind,vent,hpMul,waveNo,debugBoss)
    if not B.IsAuthority() or not vent then return false end
    -- 在关闭放置预测的主世界中查询地形。
    local function Position()
        local up=B.UpSign() -- 天空方向
        local limit=B.Config().Director.SpawnScan -- 纵向扫描半径
        local c=math.max(2,math.min(B.Cols()-3,vent.col)) -- 出生列
        for i=0,limit*2 do
            local r=vent.row+up*math.ceil(i/2)*(i%2==0 and -1 or 1) -- 上下交替检查
            if r>=2 and r<B.Rows()-2 and B.SolidAt(c,r) and not B.Liquid(c,r+up) and not B.Liquid(c,r+2*up)
                and not B.SolidAt(c,r+up) and not B.SolidAt(c,r+2*up) then return B.StandPoint(c,r,0.04) end
        end
    end
    local x,y=B.InBmDim(0,Position) -- 确认后发送绝对位置
    if not x then return false end
    local kit=kind=="bm_zombie" and 99 or 0 -- 99 表示到达共同事件时抽取装备
    return B.SendCommon("MCF_BmSpawn",string.format("%s|%.2f|%.2f|%d|%d|%d|%s",kind,x,y,math.floor((hpMul or 1)*1000),waveNo,kit,debugBoss and "debug" or ""))
end
B.RequestSpawn = RequestSpawn
-- 开始一夜：决定是否血月；forceBloodmoon=true 时把当前夜对齐到血月倍数后启动
local function StartNight(st, cfg, forceBloodmoon)
    if forceBloodmoon == true then
        local every = math.max(1, math.floor(tonumber(st.bloodmoonEvery) or 1))
        st.night = math.max(every, math.ceil((tonumber(st.night) or 1) / every) * every)
    end
    local phase = cfg.Phases or {}
    st.nightPhase = (st.night % st.bloodmoonEvery == 0) and "bloodmoon" or "night"
    st.phase = st.nightPhase
    local sec = (type(B.NightSeconds) == "function") and B.NightSeconds()
        or ((st.nightPhase == "bloodmoon") and (tonumber(phase.Bloodmoon) or 144)
            or (tonumber(phase.Night) or 144))
    st.phaseTotal = Frames(sec)
    st.phaseLeft = st.phaseTotal
    st.wave = 0
    st.nightTotal = NightCount(st, st.night)
    st.spawnedThisNight = 0
    st.batchesLeft = st.nightTotal
    local dir = cfg.Director or {}
    st.batchTimer = Frames(tonumber(dir.BatchInterval) or 2.4)
    st.nav,st.bmDigClaim,st.bmDigFrame=nil,{},{}
    st.boss,st.bossId,st.nextBossTry=nil,nil,nil
    st.raidAt=math.max(2,math.floor(st.nightTotal*dir.RaidAt))
    st.raidWarned,st.raidLeft=false,0
    st.bloodmoonSpawned = false
    st.overtime = false
    st.bmRefillTimer = 0
    st.bmDawnUntil = nil
    st.nightKills, st.milestoneDone, st.wallBreached = 0, {}, false
    if st.phase == "bloodmoon" and st.bmSubsidyNight ~= st.night then
        st.bmSubsidyNight = st.night
        local eco = cfg.Economy or {}
        local subMul = (type(B.EconomyGoldMul) == "function") and B.EconomyGoldMul() or (tonumber(B.DiffMul().reward) or 1)
        local subGold = math.floor(((tonumber(eco.BloodmoonEnterBonus) or 24)
            + (tonumber(eco.BloodmoonEnterPerNight) or 4) * (tonumber(st.night) or 1)) * subMul + 0.5)
        B.AddGold(subGold)
        local subFmt = (type(B.Text) == "function") and B.Text("bm_bloodmoon_subsidy_toast", "Blood moon subsidy: +%d Embers") or "Blood moon subsidy: +%d Embers"
        B.NotifyRaw(string.format(subFmt, subGold), "bm_bloodmoon_subsidy_toast")
    end
    B.Log("night " .. tostring(st.night) .. " start phase=" .. tostring(st.phase)
        .. " total=" .. tostring(st.nightTotal))
end
-- 调试：立刻切换到血月夜（先清掉当前怪物，再把夜数对齐到下一个血月倍数后重开本夜）
function B.DebugStartBloodmoon()
    local st = B.Shared(false)
    if st == nil or st.finished == true then return false end
    B.CleanupMobs()
    StartNight(st, B.Config(), true)
    return true
end
-- 清掉场上全部血月怪物（终局收尾；全端确定性执行，不触发击杀奖励）
function B.CleanupMobs()
    if type(data) ~= "table" then return 0 end
    local box = data.mcfMobs
    local list = type(box) == "table" and box.list or nil
    if type(list) ~= "table" then return 0 end
    local ids = {}
    for id, rec in pairs(list) do
        if type(rec) == "table" and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_" then
            ids[#ids + 1] = { id = id, num = tonumber(id) or 0 }
        end
    end
    table.sort(ids, function(a, b)
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.id) < tostring(b.id)
    end)
    local n = 0
    for i = 1, #ids do
        local rec = list[ids[i].id]
        if type(rec) == "table" then
            rec.alive = false
            rec.poof = true
            rec.bmScored = true
            n = n + 1
        end
    end
    return n
end
-- 终局落地：停止计时 / 关闭商店 / 清场，并记录胜方
-- winnerTeam 缺省时随机挑一支在线参战队伍（合作模式多队同胜/失败时的引擎结算方）
function B.FinishMatch(st, phase, winnerTeam)
    if st == nil or st.finished == true then return false end
    local cfg = B.Config()
    local phases = cfg.Phases or {}
    st.finished = true
    st.phase = phase
    st.winnerTeam = tonumber(winnerTeam)
    if st.winnerTeam == nil or st.winnerTeam <= 0 then
        st.winnerTeam = B.PickFinishTeam()
    end
    local sec = (phase == "victory") and (tonumber(phases.Victory) or 25)
        or (tonumber(phases.Defeat) or 20)
    st.phaseTotal = Frames(sec)
    st.phaseLeft = st.phaseTotal
    st.batchesLeft = 0
    st.boss = nil
    st.bossId = nil
    B.CleanupMobs()
    B.ClearScaffold()
    if type(Grid.BloodmoonShop) == "table" and type(Grid.BloodmoonShop.Close) == "function" then
        pcall(Grid.BloodmoonShop.Close, true)
    end
    B.Log("finish phase=" .. tostring(phase) .. " winner=" .. tostring(st.winnerTeam))
    return true
end
local function PlayableTeam(team)
    team = tonumber(team)
    if team == nil or team <= 0 then return false end
    if type(TEAM_OBS) == "number" and team == TEAM_OBS then return false end
    local sides = tonumber(MAX_SIDES) or 100
    if sides <= 0 then sides = 100 end
    local side = team % sides
    return side == 1 or side == 2
end
-- 汇总当前在线、可参战玩家的存活情况（只读共同 data；各端结果一致）
function B.PlayerStatus()
    local total, alive = 0, 0
    local byTeam = {}
    local players = (type(data) == "table") and data.mcfPlayers or nil
    local src = players and players.byId or nil
    if type(src) ~= "table" then return byTeam, 0, 0 end
    local rows = {}
    for key, rec in pairs(src) do
        if type(rec) == "table" then
            local id = tonumber(rec.id) or tonumber(key) or 0
            rows[#rows + 1] = { id = id, rec = rec }
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    for i = 1, #rows do
        local rec = rows[i].rec
        local team = tonumber(rec.teamId) or 0
        if rec.isTestDummy ~= true and rec.retired ~= true and rec.online ~= false
            and PlayableTeam(team) then
            local slot = byTeam[team] or { total = 0, alive = 0 }
            byTeam[team] = slot
            slot.total = slot.total + 1
            total = total + 1
            local v = type(rec.vitals) == "table" and rec.vitals or nil
            local dead = false
            if v ~= nil then
                if v.dead == true then dead = true
                else
                    local hp = tonumber(v.hp)
                    if hp ~= nil and hp <= 0 then dead = true end
                end
            end
            if not dead then
                slot.alive = slot.alive + 1
                alive = alive + 1
            end
        end
    end
    return byTeam, total, alive
end
-- 终局随机胜方：从当前在线参战队伍里随机挑一支（按队伍号排序后确定性抽取）
function B.PickFinishTeam()
    local byTeam = B.PlayerStatus()
    local teams = {}
    for team, slot in pairs(byTeam) do
        if type(slot) == "table" and (tonumber(slot.total) or 0) > 0 and PlayableTeam(team) then
            teams[#teams + 1] = tonumber(team)
        end
    end
    table.sort(teams)
    if #teams == 0 then teams = { 1, 2 } end
    local idx = 1
    if #teams > 1 then
        if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
            idx = MCFRandPool.TakeInt(1, #teams)
        elseif type(GetRandomInteger) == "function" then
            local ok, v = pcall(GetRandomInteger, 1, #teams, "MCF bloodmoon finish team")
            if ok and tonumber(v) ~= nil then idx = math.floor(tonumber(v)) end
        end
    end
    if idx < 1 then idx = 1 end
    if idx > #teams then idx = #teams end
    return teams[idx]
end
-- 规则模块胜方查询：终局已定则返回 st.winnerTeam（0 = 尚未结束）
function B.Evaluate(roster)
    local st = B.Shared(false)
    if st == nil or st.finished ~= true then return 0 end
    local w = tonumber(st.winnerTeam) or 0
    if w > 0 then return w end
    return 0
end
-- 胜负判定：白天等待 10 秒复活不参与结算；合作看夜晚全灭；对抗仅剩一队存活才分胜负
function B.EvaluateOutcome()
    local st = B.Shared(false)
    if st == nil or st.finished == true then return end
    if st.phase ~= "night" and st.phase ~= "bloodmoon" then return end
    if type(st.bmDayReviveAt) == "table" and next(st.bmDayReviveAt) ~= nil then return end -- 等待白天复活期间不判负
    local byTeam, total, alive = B.PlayerStatus()
    if total <= 0 then return end
    if st.formation == "versus" then
        local teams, aliveTeams = {}, {}
        for team, slot in pairs(byTeam) do
            if slot.total > 0 then
                teams[#teams + 1] = team
                if slot.alive > 0 then aliveTeams[#aliveTeams + 1] = team end
            end
        end
        table.sort(teams)
        table.sort(aliveTeams)
        if #teams >= 2 then
            if #aliveTeams == 0 then
                B.FinishMatch(st, "defeat")
            elseif #aliveTeams == 1 then
                B.FinishMatch(st, "victory", aliveTeams[1])
            end
        end
    elseif alive <= 0 then
        B.FinishMatch(st, "defeat")
        B.Log("defeat: all players down at night " .. tostring(st.night))
    end
end
-- 白天阵亡复活：06:00-18:00 内死亡后等待 10 秒自动复活；夜晚死亡不排队，等 06:00 全队复活
function B.UpdateDayRevive(st, frame)
    if type(st) ~= "table" or st.finished == true then return end
    if type(st.bmDayReviveAt) ~= "table" then st.bmDayReviveAt = {} end
    local map = st.bmDayReviveAt
    local sec = (type(B.DayRespawnSeconds) == "function") and B.DayRespawnSeconds() or 10
    local wait = Frames(sec)
    local byId = (type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table") and data.mcfPlayers.byId or nil
    if byId == nil then return end
    local ids = {}
    for key, rec in pairs(byId) do
        local pid = tonumber(key) or (type(rec) == "table" and tonumber(rec.id)) or nil
        if pid ~= nil and pid > 0 then ids[#ids + 1] = pid end
    end
    table.sort(ids)
    for i = 1, #ids do
        local pid = ids[i]
        local rec = byId[tostring(pid)] or byId[pid] or nil
        local eligible = type(rec) == "table" and type(rec.vitals) == "table"
            and rec.retired ~= true and rec.online ~= false and rec.isTestDummy ~= true
        local dead = eligible and rec.vitals.dead == true
        if not dead then
            map[pid] = nil
        else
            local due = tonumber(map[pid])
            if due == nil then
                if st.phase == "prep" then map[pid] = frame + wait end -- 初次阵亡：10 秒后复活
            elseif frame >= due then
                if B.IsAuthority() and type(B.RevivePlayer) == "function" then
                    B.RevivePlayer(pid)
                end
                map[pid] = frame + 5 -- 复活事件未落地前保留标记，避免同帧误判团灭
            end
        end
    end
end
-- 常规刷怪权重抽取：固定 SpawnOrder 遍历，全端在同一 batch 循环内消费共享随机池游标
local function PickWeightedKind()
    local cfg = B.Config()
    local weights = (type(cfg) == "table" and type(cfg.SpawnWeights) == "table") and cfg.SpawnWeights or nil
    local order = (type(cfg) == "table" and type(cfg.SpawnOrder) == "table") and cfg.SpawnOrder or nil
    if weights == nil or order == nil or #order == 0 then return "bm_zombie" end
    local total = 0
    for i = 1, #order do
        local w = math.floor(tonumber(weights[order[i]]) or 0)
        if w > 0 then total = total + w end
    end
    if total <= 0 then return "bm_zombie" end
    local roll = 1
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        roll = MCFRandPool.TakeInt(1, total)
    elseif type(GetRandomInteger) == "function" then
        local ok, v = pcall(GetRandomInteger, 1, total, "mcf bm spawn weight")
        if ok and tonumber(v) ~= nil then roll = math.floor(tonumber(v)) end
    end
    for i = 1, #order do
        local key = order[i]
        local w = math.floor(tonumber(weights[key]) or 0)
        if w > 0 then
            roll = roll - w
            if roll <= 0 then
                if cfg.Roster[key] ~= nil or (type(cfg.VanillaMobMap) == "table" and cfg.VanillaMobMap[key] ~= nil) then return key end
                return "bm_zombie"
            end
        end
    end
    return "bm_zombie"
end
B.PickWeightedKind = PickWeightedKind
-- 每帧推进阶段（由 mode.lua 的 Update 调；所有端确定性一致）
-- 夜间结束结算：发夜烬与清脚手架，保留场上存活怪物（不清怪）
local function SettleNightKeepMobs(st, cfg, endedPhase, frame)
    B.ScanKills(frame)
    st.boss, st.nav, st.bmDigClaim, st.bmDigFrame = nil, nil, {}, {}
    local pc = (cfg.AI and cfg.AI.Place) or {}
    if pc.CleanupOnDawn ~= false and type(B.ClearScaffold) == "function" then B.ClearScaffold() end
    local eco = cfg.Economy or {} -- 经济参数
    local bonus = (tonumber(eco.WaveClearBonus) or 10)
        + (tonumber(eco.WaveClearBonusPerWave) or 3) * (tonumber(st.night) or 1) -- 本夜结算夜烬
    if endedPhase == "bloodmoon" then bonus = bonus + (tonumber(eco.BloodmoonClearBonus) or 35) end
    local goldMul = (type(B.EconomyGoldMul) == "function") and B.EconomyGoldMul() or (tonumber(B.DiffMul().reward) or 1)
    bonus = math.floor(bonus * goldMul + 0.5)
    B.AddGold(bonus)
    if st.wallBreached ~= true then
        local perfectGold = math.floor(((tonumber(eco.PerfectNightBonus) or 20)
            + (tonumber(eco.PerfectNightBonusPerNight) or 3) * (tonumber(st.night) or 1)) * goldMul + 0.5)
        if perfectGold > 0 then
            B.AddGold(perfectGold)
            local pFmt = (type(B.Text) == "function") and B.Text("bm_perfect_toast", "Flawless night! Bonus Embers +%d") or "Flawless night! Bonus Embers +%d"
            B.NotifyRaw(string.format(pFmt, perfectGold), "bm_perfect_toast")
        end
        B.Log("perfect night settled night=" .. tostring(st.night) .. " bonus=" .. tostring(perfectGold))
    end
    local target = tonumber(st.wavesTarget) or 0
    if target > 0 and (tonumber(st.night) or 1) >= target and st.formation ~= "versus" then
        B.FinishMatch(st, "victory")
        B.Log("victory night=" .. tostring(st.night))
        return true
    end
    return false
end
function B.Update(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true then return end
    local cfg = B.Config()
    local phases = cfg.Phases or {}
    local dir = cfg.Director or {}
    st.totalFrames = (tonumber(st.totalFrames) or 0) + 1
    -- 白天阵亡 10 秒复活计时（跨入黑夜仍继续，夜晚新死亡等 06:00 全队复活）
    B.UpdateDayRevive(st, frame)
    local phase = st.phase
    -- 夜晚：导演分批刷怪
    if phase == "night" or phase == "bloodmoon" then
        local left = tonumber(st.batchesLeft) or 0
        if left>0 and not st.raidWarned and st.spawnedThisNight>=(st.raidAt or math.floor(st.nightTotal/2)) then
            st.raidWarned,st.raidLeft=true,math.min(dir.RaidSize,left)
            st.batchTimer=Frames(dir.RaidWarning)
            B.NotifyText("bm_raid","Sappers and scouts incoming!","bm_raid")
        end
        if left > 0 then
            st.batchTimer = (tonumber(st.batchTimer) or 0) - 1
            if st.batchTimer <= 0 then
                local waveNo = tonumber(st.night) or 1
                local batch = (tonumber(dir.BatchBase) or 2)
                    + math.floor((waveNo - 1) / math.max(1, tonumber(dir.BatchStepWave) or 3))
                local maxB = tonumber(dir.BatchMax) or 6
                if (st.raidLeft or 0)>0 then batch=st.raidLeft end
                if not st.raidWarned and st.raidAt then batch=math.min(batch,st.raidAt-st.spawnedThisNight) end
                if batch > maxB then batch = maxB end
                if batch > left then batch = left end
                local alive = B.CountAlive()
                local maxAlive = tonumber(dir.MaxAlive) or 48
                if phase=="bloodmoon" and not st.bloodmoonSpawned then maxAlive=math.max(0,maxAlive-1) end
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
                    local kind=PickWeightedKind() -- 常规刷怪位统一按权重抽取（含突袭批次）
                    if (st.raidLeft or 0)>0 then st.raidLeft=st.raidLeft-1 end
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
        -- 波次过半或仅剩预留位置时派出指挥官，按共同帧重试。
        if phase=="bloodmoon" and (tonumber(st.phaseLeft) or 0) > 0 and not st.bloodmoonSpawned and (st.nextBossTry or 0)<=frame
            and ((st.batchesLeft or 0)<=math.floor((st.nightTotal or 0)*0.5)
                or B.CountAlive()>=dir.MaxAlive-1 or st.phaseLeft<=st.phaseTotal*0.5) then
            st.nextBossTry=frame+Frames(2)
            if B.IsAuthority() then
                local vent=B.SpawnVentFor((st.night or 1)*131+17) -- 本夜指挥官入口
                RequestSpawn("bm_boss",vent,1,st.night)
            end
        end
        -- 血月倒计时未结束时，存活怪低于阈值即持续补刷血月怪；全部清空时按空窗短延迟优先补一批
        if phase == "bloodmoon" and (tonumber(st.phaseLeft) or 0) > 0 then
            st.bmRefillTimer = math.max(0, (tonumber(st.bmRefillTimer) or 0) - 1)
            local aliveNow = B.CountAlive() -- 当前存活血月怪数
            local capAlive = math.max(1, math.floor(tonumber(dir.BloodmoonRefillAlive) or 8))
            local maxAlive = math.max(1, tonumber(dir.MaxAlive) or 18) -- 同屏存活上限
            local emptyDelay = Frames(tonumber(dir.BloodmoonEmptyDelay) or 1.5)
            if aliveNow == 0 and st.bmRefillTimer > emptyDelay then st.bmRefillTimer = emptyDelay end
            if aliveNow < capAlive and aliveNow < maxAlive and st.bmRefillTimer <= 0 then
                local batchCap = math.max(1, tonumber(dir.BatchMax) or 4) -- 单批补刷上限
                local addCount = math.min(capAlive - aliveNow, maxAlive - aliveNow, batchCap) -- 本次补刷只数
                local seq = tonumber(st.lastSpawnSeq) or 0
                local vents = st.vents or {}
                for i = 1, addCount do
                    seq = seq + 1
                    local vent = (type(B.SpawnVentFor) == "function") and B.SpawnVentFor(seq) or nil
                    if vent == nil then
                        vent = vents[1 + ((seq - 1) % math.max(1, #vents))] or { col = 5, row = B.SurfaceRow(5) }
                    end
                    RequestSpawn(PickWeightedKind(), vent, 1, tonumber(st.night) or 1)
                end
                st.lastSpawnSeq = seq
                st.bmRefillTimer = Frames(tonumber(dir.BloodmoonRefillInterval) or 3)
            end
        end
    end
    -- 阶段倒计时（调试倍速开启时每帧推进 SpeedMul 帧，时钟按 phaseLeft/phaseTotal 同步加速）
    local speedMul = math.floor(tonumber(st.bmSpeedMul) or 1)
    if speedMul < 1 then speedMul = 1 end
    st.phaseLeft = (tonumber(st.phaseLeft) or 0) - speedMul
    if st.phaseLeft > 0 then return end
    -- 阶段切换：严格按 18:00 / 06:00 边界直接切换，不设黄昏/日出加时
    if phase == "prep" then
        StartNight(st, cfg)
    elseif phase == "night" or phase == "bloodmoon" then
        -- 合作胜利条件：完成投票轮次且至少一人存活；若 06:00 全员阵亡则判负
        if st.formation ~= "versus" then
            local _, _, aliveNow = B.PlayerStatus()
            if aliveNow <= 0 then
                B.FinishMatch(st, "defeat")
                B.Log("defeat: all players down at dawn " .. tostring(st.night))
                return
            end
        end
        if SettleNightKeepMobs(st, cfg, phase, frame) then return end
        st.overtime = false
        st.bmDawnUntil = nil
        st.night = (tonumber(st.night) or 1) + 1
        st.phase = "prep"
        st.phaseTotal = Frames((type(B.PrepSeconds) == "function") and B.PrepSeconds()
            or (tonumber(st.prepSeconds) or 48))
        st.phaseLeft = st.phaseTotal
        st.lastDawnRevive = tonumber(st.reviveCount) or 0
        st.reviveCount = (tonumber(st.reviveCount) or 0) + 1
        st.bmDayReviveAt = {}
        B.BroadcastReviveAll()
        B.Log((phase == "bloodmoon" and "bloodmoon" or "night") .. " -> prep night=" .. tostring(st.night))
    else
        -- victory / defeat 演出结束：停在终态
        st.phaseLeft = 1
    end
end
-- 兼容旧调用：玩家死亡由每帧 EvaluateOutcome 依据共同花名册统一判定，不再依赖不存在的 AliveCount。
function B.OnPlayerDeath(pid)
    B.EvaluateOutcome()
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
        winnerTeam = st.winnerTeam,
    }
end
-- 模式重置：收起本地表现与临时缓存
function B.Reset()
    B.ready = false
    B.localDetail = nil
    B.pathCache = {}
    B.plans = {}
    B.aiState = {}
    -- 裂纹是本端控件，换局必须自己擦掉（data 里的 wallHp 会随新局重建）
    if type(B.ClearCracks) == "function" then B.ClearCracks() end
    B.zoneInfo = nil
    if type(Grid.BloodmoonShop) == "table" and type(Grid.BloodmoonShop.Close) == "function" then
        pcall(Grid.BloodmoonShop.Close, true)
    end
    if type(B.ResetHud) == "function" then B.ResetHud() end
    if type(B.PushBuffs) == "function" then B.PushBuffs(true) end
end
-- 存档恢复时重绑共同寻路表，补注册行为、强化与复活限制。
function B.Restore()
    B.ready = true
    B.BindNav()
    B.RegisterMobDefs()
    local st = B.Shared(false)
    if type(Mode) == "table" and type(Mode.PushNoRespawn) == "function" then
        Mode.PushNoRespawn(not (st ~= nil and st.finished == true))
    end
    if type(B.PushBuffs) == "function" then B.PushBuffs() end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_state"] = true
return B
