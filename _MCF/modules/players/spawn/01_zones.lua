-- zones：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_spawn -- 本机模块上下文
-- modules/players/spawn.lua
-- （从 modules/players/script.lua 拆出；内容原样搬移，只是分文件存放）
-- 出生 / 复活点 / 出生计划 / 重进接管 这一整套：
-- Actors.TrySpawnAt / TrySpawnAtMouse / SpawnZonePoint / RespawnPoint /
-- TryAutoSpawn / SpawnPlan / PublishSpawnPlan / MCF_SpawnPlan / TryPlanSpawn /
-- RejoinReset / ReacquireControl / RejoinSelfHeal / RejoinUpdate /
-- 以及自杀键提示、测试假人出生、出生点几何 SpreadBand/SpawnLanes。
__MCF_SCOPE.I = MCFPlayers.Internal
__MCF_SCOPE.Actors, __MCF_SCOPE.Actor, __MCF_SCOPE.Control, __MCF_SCOPE.Config, __MCF_SCOPE.Settings, __MCF_SCOPE.State, __MCF_SCOPE.Emit, __MCF_SCOPE.CallFramework, __MCF_SCOPE.DummyKeysAllowed, __MCF_SCOPE.DebugKeysOn, __MCF_SCOPE.WorldSerialNumber =
    __MCF_SCOPE.I.Actors, __MCF_SCOPE.I.Actor, __MCF_SCOPE.I.Control, __MCF_SCOPE.I.Config, __MCF_SCOPE.I.Settings, __MCF_SCOPE.I.State, __MCF_SCOPE.I.Emit, __MCF_SCOPE.I.CallFramework, __MCF_SCOPE.I.DummyKeysAllowed, __MCF_SCOPE.I.DebugKeysOn, __MCF_SCOPE.I.WorldSerialNumber
function __MCF_SCOPE.Actors.TrySpawnAtMouse()
    return __MCF_SCOPE.Actors.TrySpawnAt(nil, nil)
end
-- 出生点分区（按地图 X 轴百分比）
-- 1 队落在 [Team1MinSpawnX, Team1MaxSpawnX]，2 队落在
-- [Team2MinSpawnX, Team2MaxSpawnX]（具体值见 config/control.lua）。
-- 队伍落在左半（1）还是右半（0）
function __MCF_SCOPE.TeamSide(teamId)  -- 阵营 1 = 左半 0 = 右半
    local sides = 2
    if type(MAX_SIDES) == "number" and MAX_SIDES > 0 then sides = MAX_SIDES end
    local t = tonumber(teamId)
    if t == nil then return 0 end
    local side = math.floor(t % sides)
    if side < 0 then side = -side end
    return side % 2
end
function __MCF_SCOPE.SpawnZonePercent(teamId)  -- 其它端直接用收到的坐标，所以这里用本地 random 不会造成不同步。
    local zones = __MCF_SCOPE.Config.SpawnZone
    if type(zones) ~= "table" then return nil end
    local side = __MCF_SCOPE.TeamSide(teamId)
    local minKey, maxKey = "Team2MinSpawnX", "Team2MaxSpawnX"
    if side == 1 then minKey, maxKey = "Team1MinSpawnX", "Team1MaxSpawnX" end
    local minPct = tonumber(zones[minKey])
    local maxPct = tonumber(zones[maxKey])
    if minPct == nil or maxPct == nil then return nil end
    if minPct < 0 then minPct = 0 end
    if maxPct > 100 then maxPct = 100 end
    if maxPct < minPct then minPct, maxPct = maxPct, minPct end
    return minPct, maxPct
end
-- 出生 / 复活点分道（需求：队伍复活位置要分散，不要挤在一个点）
-- 旧实现只有一个"区间内随机百分比"：
-- x = originX + 地图宽 * random(minPct..maxPct)
-- 小地图上 10%~30% 的带宽只有 3~5 格，再叠加"夹进地图内一格"的边界夹取，
-- 整支队伍的复活点会全部落进同一两个格子 —— 表现就是"全队在一个点复活"。
-- 现在改成"分道"，并且**完全没有随机、没有哈希**：
-- · 出生带固定切成 SPAWN_LANES 条道，道号只由 playerId 决定（pid % 道数）；
-- · 出生带不够宽时，在"自己那半张地图"里把带子撑宽到每道至少 2.5 格；
-- · 每条道取道中心 —— 纯几何坐标，全端同输入必然同输出。
-- 需要"看起来有点抖动"的模式（饥饿游戏）由模式层自己从共同 data 提供
-- 偏移比例（data.mcfHungerSpawn），本文件不再摇任何随机数。
__MCF_SCOPE.MIN_SPAWN_LANE_CELLS = 2.5  -- 每名队友至少占几格宽
-- 复活点默认分 6 条道（确定性，不依赖本端角色列表）；
-- 饥饿游戏会把道数与它的出生分区数对齐，见 SPAWN_LANES_LANES 调用点。
__MCF_SCOPE.SPAWN_LANES = 6  -- 复活点默认道数
-- 当前模式实际使用的道数：饥饿游戏取它的分区数，其它模式取默认值
function __MCF_SCOPE.SpawnLanes()
    local lanes = __MCF_SCOPE.SPAWN_LANES
    local modeHost = _G and _G.Grid or nil
    if type(modeHost) == "table" and type(modeHost.Hunger) == "table"
        and type(modeHost.Hunger.ZoneCount) == "function" then
        local okCount, n = MCF_Invoke(modeHost.Hunger.ZoneCount)
        if okCount and tonumber(n) ~= nil and tonumber(n) >= 1 then
            return math.floor(tonumber(n))
        end
    end
    return lanes
end
-- 把出生带撑宽：只在"自己那半张地图"里扩，绝不越过中线
function __MCF_SCOPE.SpreadBand(teamId, bandStart, bandEnd, lanes, cellSize, width, originX)
    local need = __MCF_SCOPE.MIN_SPAWN_LANE_CELLS * cellSize * lanes
    if need <= 0 then return bandStart, bandEnd end
    local lo, hi
    if __MCF_SCOPE.TeamSide(teamId) == 1 then
        lo = originX + cellSize
        hi = originX + width * 0.5 - cellSize
    else
        lo = originX + width * 0.5 + cellSize
        hi = originX + width - cellSize
    end
    if hi <= lo then return bandStart, bandEnd end
    if need > (hi - lo) then need = hi - lo end
    if (bandEnd - bandStart) >= need then return bandStart, bandEnd end
    local startX = (bandStart + bandEnd) * 0.5 - need * 0.5
    if startX < lo then startX = lo end
    if startX + need > hi then startX = hi - need end
    return startX, startX + need
end
-- 出生点计算。clientIndex 是**目标玩家**的客户端号，不是本机：
-- SpawnPlanEntries 会替全部 16 个客户端各算一份，若这里内部去读
-- GetLocalClientIndex()（在房主上恒为 0），全队就会算出同一个点。
function __MCF_SCOPE.Actors.SpawnZonePoint(teamId, lane, lanes, clientIndex)
    local info = __MCF_SCOPE.CallFramework("mcf_api_GetGridInfo")
    if type(info) ~= "table" then return nil end
    -- 目标客户端号：调用方没给时才回退本机（兼容旧调用 / 单机路径）
    local targetClient = tonumber(clientIndex)
    if targetClient == nil then
        if type(GetLocalClientIndex) == "function" then
            local okIdx, idx = MCF_Invoke(GetLocalClientIndex)
            if okIdx and tonumber(idx) ~= nil then targetClient = math.floor(tonumber(idx)) end
        end
    else
        targetClient = math.floor(targetClient)
    end
    if targetClient == nil then targetClient = 0 end
    -- 模式层优先：床战 = 本队岛中心；饥饿 = 地图 8 分区里的自己那一区。
    -- 返回 nil 表示"这个模式不改出生点"，继续走下面的分区逻辑。
    -- 必须传**目标客户端号**：岛号 / 分区号都是按"有队伍客户端的排名"算的。
    do
        -- LuaPlus 没有 rawget/rawset（fengari 有，所以 harness 测不出来），
        -- 这里必须用普通索引；Grid 不存在时 _G.Grid 自然是 nil。
        local modeHost = _G and _G.Grid or nil
        if type(modeHost) == "table" and type(modeHost.Mode) == "table"
            and type(modeHost.Mode.SpawnPointFor) == "function" then
            local okMode, mx, my = MCF_Invoke(modeHost.Mode.SpawnPointFor,
                targetClient, teamId, lane, lanes)
            if okMode and mx ~= nil and my ~= nil then
                local columnsM = tonumber(info.columns) or 1
                local widthM = columnsM * (tonumber(info.cell_size) or tonumber(info.cellSize) or 128)
                local originXM = tonumber(info.origin_x) or tonumber(info.originX) or 0
                local pct = widthM > 0 and ((mx - originXM) / widthM * 100) or 50
                return mx, my, pct
            end
        end
    end
    local columns = tonumber(info.columns)
    local rows = tonumber(info.rows)
    local cellSize = tonumber(info.cell_size) or tonumber(info.cellSize)
    local originX = tonumber(info.origin_x) or tonumber(info.originX)
    local originY = tonumber(info.origin_y) or tonumber(info.originY)
    if columns == nil or rows == nil or cellSize == nil
        or originX == nil or originY == nil then
        return nil
    end
    local width = columns * cellSize
    if width <= 0 then return nil end
    local minPct, maxPct = __MCF_SCOPE.SpawnZonePercent(teamId)
    if minPct == nil then return nil end
    local bandStart = originX + width * (minPct / 100)
    local bandEnd = originX + width * (maxPct / 100)
-- 纯几何取值：分道时取道中心；不分道时取带中心。
-- 这里**不用任何随机/哈希**（项目强制规则：不允许用哈希获取随机数）。
-- 需要"每局不一样"的模式由模式层从共同 data 提供偏移比例。
    local x
    if lane ~= nil and lanes ~= nil and lanes >= 1 then
        bandStart, bandEnd = __MCF_SCOPE.SpreadBand(teamId, bandStart, bandEnd, lanes, cellSize, width, originX)
        local laneW = (bandEnd - bandStart) / lanes
        local laneIndex = math.floor(lane)
        if laneIndex < 0 then laneIndex = 0 end
        if laneIndex > lanes - 1 then laneIndex = lanes - 1 end
        x = bandStart + laneW * (laneIndex + 0.5)
    else
        x = (bandStart + bandEnd) * 0.5
    end
    if x < originX + cellSize then x = originX + cellSize end
    if x > originX + width - cellSize then x = originX + width - cellSize end
    local pct = (x - originX) / width * 100
-- 从地图最上方往下找地表（需求：出生 / 复活点不能落在高空平台上）
-- GroundSurfaceAtWorld 会跳过悬空的浮空平台 / 树冠（表面往下不连续实心
-- 的段），只在真正的地形表面落点；接口不可用时退回旧的"第一个实心顶面"。
    local upSign = tonumber(__MCF_SCOPE.CallFramework("mcf_api_GetUpSign")) or 1
    local mapTopY = originY + rows * cellSize
    if upSign < 0 then mapTopY = originY end
    local y = tonumber(__MCF_SCOPE.CallFramework("mcf_api_GroundSurfaceAtWorld", x, mapTopY, rows, 3))
    if y == nil then
        y = tonumber(__MCF_SCOPE.CallFramework("mcf_api_SurfaceAtWorld", x, mapTopY, rows))
    end
    if y == nil then
-- 找不到地面（全空气列）：退回地图中线，落地吸附会再纠正一次
        y = originY + rows * 0.5 * cellSize
    end
    return x, y, pct
end
-- 复活点向上偏移格数（需求：复活点被方块占住时不要贴地瞬移 → 抬高后从空中落回复活）。
-- 读模式层（Grid.Mode.RespawnLiftCells）；模式层没实现 / 不是起床战争 → 0。
-- ★ 偏移不并进上面的出生点公式：那张表还被出生点登记表和保护区 3x3 几何复用，
-- 只有"真正复活"那一步（vitals/05_actor_sync.lua 的 SettleRespawn）才抬。
function __MCF_SCOPE.Actors.RespawnLiftCells()
    local modeHost = _G and _G.Grid or nil
    if type(modeHost) ~= "table" or type(modeHost.Mode) ~= "table" then return 0 end
    if type(modeHost.Mode.RespawnLiftCells) ~= "function" then return 0 end
    local ok, cells = MCF_Invoke(modeHost.Mode.RespawnLiftCells)
    if not ok then return 0 end
    local n = math.floor(tonumber(cells) or 0)
    if n < 0 then n = 0 end
    return n
end
-- 复活点：同一玩家的同一次复活，全端算出同一个坐标（固定分道 + 道内抖动）。
function __MCF_SCOPE.Actors.RespawnPoint(actor, frame)  -- 否则复活瞬间各端位置就不一样（会被引擎判不同步）。
    if type(actor) ~= "table" then return nil end
-- 临时复活点优先：玩家右键登记过、且那张床还在 -> 直接在床面复活。
-- 床被拆 / 跨局残留 / 机制关闭时 PointFor 返回 nil，下面继续走统一出生点公式。
    if type(Blocks) == "table" and type(Blocks.BedSpawn) == "table"
        and type(Blocks.BedSpawn.PointFor) == "function" then
        local okBed, bx, by = MCF_Invoke(Blocks.BedSpawn.PointFor, actor)
        if okBed and bx ~= nil and by ~= nil then return bx, by end
    end
    local pid = math.floor(tonumber(actor.playerId) or tonumber(actor.id) or 0)
    -- 道数与模式对齐：饥饿游戏 = 它的出生分区数，其它模式 = 默认道数
    local lanes = __MCF_SCOPE.SpawnLanes()
    local lane = pid % lanes
    if lane < 0 then lane = -lane end
    -- 目标客户端号：playerId 的高位段就是客户端号（约定见 items/script/02_simulation.lua）
    -- 取不到（单机 / 测试假人 pid 很小）时回退本机客户端号
    local ownerClient = math.floor(pid / 10000)
    if ownerClient <= 0 then
        ownerClient = nil
        if type(GetLocalClientIndex) == "function" then
            local okIdx, idx = MCF_Invoke(GetLocalClientIndex)
            if okIdx and tonumber(idx) ~= nil then ownerClient = math.floor(tonumber(idx)) end
        end
    end
    local x, y = __MCF_SCOPE.Actors.SpawnZonePoint(actor.teamId, lane, lanes, ownerClient)
    return x, y
end
-- 开局自动出生：投票结束、地形铺好后，把本机玩家放到自己队伍的出生区
-- 框架的"世界就绪"接口返回的是 { ok = true, ready = 1 } 表，不是布尔值，
-- 这里统一判一次，避免把"表 ~= true"当成还没就绪（永远不出生）。
function __MCF_SCOPE.FrameworkWorldReady()
    local r = __MCF_SCOPE.CallFramework("mcf_api_IsWorldReady")
    if r == true or r == 1 then return true end
    if type(r) == "table" then
        return r.ready == 1 or r.ready == true
    end
    return false
end
-- 自然结构（村庄 / 房屋 / 矿井 / 遗迹）是否已经铺完。
-- 出生点必须等它铺完再算：结构还在铺时地表会继续变，
-- 算出来的坐标可能落在还没建好的地面上。
function __MCF_SCOPE.NaturalStructuresDone()
    local r = __MCF_SCOPE.CallFramework("mcf_api_NaturalStructuresDone")
    if r == true or r == 1 then return true end
    if type(r) == "table" then
        return r.done == 1 or r.done == true
    end
    return true
end
function __MCF_SCOPE.Actors.TryAutoSpawn()
    if __MCF_SCOPE.Actors.IsObserver() then return false end
    if __MCF_SCOPE.State.autoSpawnDone then return false end
    if #__MCF_SCOPE.State.actors > 0 then
        __MCF_SCOPE.State.autoSpawnDone = true
        return false
    end
    if not __MCF_SCOPE.FrameworkWorldReady() then return false end
    if not __MCF_SCOPE.NaturalStructuresDone() then return false end
    local teamId = __MCF_SCOPE.Actors.LocalTeamId()
    if teamId == nil then return false end
    -- 本机客户端号（这是"我自己"的出生点，用本机号是正确的）
    local myClient = nil
    if type(GetLocalClientIndex) == "function" then
        local okIdx, idx = MCF_Invoke(GetLocalClientIndex)
        if okIdx and tonumber(idx) ~= nil then myClient = math.floor(tonumber(idx)) end
    end
    -- 走分道：道号由本机客户端号决定，饥饿游戏下即"自己那一区"
    local lanes = __MCF_SCOPE.SpawnLanes()
    local lane = 0
    if myClient ~= nil then
        lane = myClient % lanes
        if lane < 0 then lane = -lane end
    end
    local x, y, pct = __MCF_SCOPE.Actors.SpawnZonePoint(teamId, lane, lanes, myClient)
    if x == nil or y == nil then return false end
    __MCF_SCOPE.State.autoSpawnDone = true
    __MCF_SCOPE.Emit(string.format("auto spawn: team=%s zone=%.1f%% x=%.1f y=%.1f",
        tostring(teamId), tonumber(pct) or -1, x, y))
    __MCF_SCOPE.Actors.TrySpawnAt(x, y)
    return true
end
-- 统一下发出生计划（房间共享 data）
__MCF_SCOPE.SPAWN_PLAN_LEAD = 50  -- 计划生效延迟（2 秒，给 data 广播留时间）
__MCF_SCOPE.SPAWN_PLAN_WAIT = 600  -- 等计划最多 24 秒，超时就退回旧逻辑
__MCF_SCOPE.SPAWN_PLAN_LOCAL_WAIT = 150  -- 计划 6 秒还没出现：本地自算一份，至少自己能出生
__MCF_SCOPE.SPAWN_PLAN_MAX_CLIENT = 15
-- 给每个"已有玩家"的客户端算一个出生点
function __MCF_SCOPE.SpawnPlanEntries(serial)
    local entries = {}
    local maxClient = __MCF_SCOPE.SPAWN_PLAN_MAX_CLIENT
    if type(MAX_CLIENT_INDEX) == "number" and MAX_CLIENT_INDEX > 0 then
        maxClient = math.floor(MAX_CLIENT_INDEX)
    end
    if type(GetClientTeamId) ~= "function" then return entries end
-- 本机客户端号 / 本机队伍：沙盒和单人里引擎可能不给 GetClientTeamId 报队伍
-- （返回 0），但本机明明有队伍；这时用房主自己的队伍补上这一条，
-- 否则计划 entries 为空，PublishSpawnPlan 永远不写，全端都等不到统一下发。
    local myIndex = nil
    if type(GetLocalClientIndex) == "function" then
        local ok, idx = MCF_Invoke(GetLocalClientIndex)
        if ok and tonumber(idx) ~= nil then myIndex = math.floor(tonumber(idx)) end
    end
    local myTeam = nil
    if type(GetLocalTeamId) == "function" then
        local ok, team = MCF_Invoke(GetLocalTeamId)
        if ok and tonumber(team) ~= nil and tonumber(team) > 0 then
            myTeam = math.floor(tonumber(team))
        end
    end
-- 先按客户端把"谁在哪队"收集起来，再按队伍分道：
-- 同队客户端按客户端号排序，第 i 个占第 i 条道，车道数 = 该队人数。
    local members = {}
    for index = 0, maxClient do
        local ok, rawTeam = MCF_Invoke(GetClientTeamId, index)
        local teamId = nil
        if ok then teamId = tonumber(rawTeam) end
        if (teamId == nil or teamId <= 0) and index == myIndex and myTeam ~= nil then
            teamId = myTeam
        end
        if teamId ~= nil and teamId > 0 then
            members[#members + 1] = { index = index, team = math.floor(teamId) }
        end
    end
    local groups = {}
    for i = 1, #members do
        local m = members[i]
        groups[m.team] = groups[m.team] or {}
        table.insert(groups[m.team], m)
    end
    for teamId, group in pairs(groups) do
        table.sort(group, function(a, b) return a.index < b.index end)
        local lanes = #group
        for lane = 0, lanes - 1 do
            local m = group[lane + 1]
            -- m.index 是**目标客户端号**：只有传对它，每个客户端才会拿到自己的分区
            local x, y = __MCF_SCOPE.Actors.SpawnZonePoint(teamId, lane, lanes, m.index)
            if x ~= nil and y ~= nil then
                entries[tostring(m.index)] = {
                    x = math.floor(x * 10 + 0.5) / 10,
                    y = math.floor(y * 10 + 0.5) / 10,
                    team = teamId,
                }
            end
        end
    end
    return entries
end
-- 计划里的帧号是否还属于"当前这一局"：
function __MCF_SCOPE.PlanFrameUsable(plan)
    local frame = tonumber(__MCF_SCOPE.State.engineFrame) or 0
    local planFrame = tonumber(plan and plan.frame) or 0
    if planFrame <= 0 then return false end
    return frame >= planFrame - __MCF_SCOPE.SPAWN_PLAN_WAIT
        and frame <= planFrame + __MCF_SCOPE.SPAWN_PLAN_WAIT
end
-- 读本世界的出生计划（serial 不匹配 = 上一局的计划，直接忽略）
function __MCF_SCOPE.Actors.SpawnPlan()
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local plan = data.mcfPlayers.spawnPlan
    if type(plan) ~= "table" then return nil end
    local serial = nil
    if MCFPlayers ~= nil and type(MCFPlayers.WorldSerial) == "function" then
        local ok, s = MCF_Invoke(MCFPlayers.WorldSerial)
        if ok then serial = tonumber(s) end
    end
    if serial ~= nil and tonumber(plan.serial) ~= serial then return nil end
    if type(plan.entries) ~= "table" then return nil end
    if not __MCF_SCOPE.PlanFrameUsable(plan) then return nil end
    return plan
end
-- 房主写计划（只写一次；serial 变了说明换局了，重写）
function __MCF_SCOPE.Actors.PublishSpawnPlan()  -- 房主只发送出生计划 共同事件到达后才写入存档
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local serial = __MCF_SCOPE.WorldSerialNumber()  -- 本局共同世界号
    local plan = data.mcfPlayers.spawnPlan  -- 已确认的共同出生计划
    if type(plan) == "table" and tonumber(plan.serial) == serial and __MCF_SCOPE.PlanFrameUsable(plan) then return true end
    local frame = math.floor(tonumber(__MCF_SCOPE.State.engineFrame) or 0)  -- 本机发送节流所用物理帧
    if __MCF_SCOPE.State.planSentSerial == serial and frame < (__MCF_SCOPE.State.planSentFrame or 0) + __MCF_SCOPE.SPAWN_PLAN_WAIT then return true end
-- 自然结构（村庄 / 房屋 / 矿井 / 遗迹）铺完之前不发计划：
-- 房主算出的坐标会广播给所有端，结构没铺完时地表还会变，
-- 提前广播等于把过时的出生点发给全场。
    if not __MCF_SCOPE.NaturalStructuresDone() then return false end
    local entries = __MCF_SCOPE.SpawnPlanEntries(serial)  -- 房主生成后作为共同输入发送的出生位置
    if next(entries) == nil or type(SendScriptEvent) ~= "function" then return false end
    local startFrame = frame + __MCF_SCOPE.SPAWN_PLAN_LEAD  -- 所有接收端共用的出生生效帧
    for client = 0, 15 do  -- 固定客户端顺序发送计划
        local entry = entries[tostring(client)]  -- 当前客户端的出生位置
        if entry then
            local packet = string.format("%d|%d|%d|%d|%.1f|%.1f", serial, startFrame, client, entry.team, entry.x, entry.y)  -- 共同计划参数
            SendScriptEvent("MCF_SpawnPlan", string.format("%q", packet), MCF_Target("_mcf_players"), true)
        end
    end
    __MCF_SCOPE.State.planSentSerial = serial
    __MCF_SCOPE.State.planSentFrame = frame
    return true
end
function MCF_SpawnPlan(params)  -- 共同恢复出生计划 禁止房主提前写 data
    if type(params) ~= "string" then return false end
    local ws, fs, cs, ts, xs, ys = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%d%.%-]+)|([%d%.%-]+)$")  -- 协议中的世界 帧 客户端 队伍和位置
    local serial, frame, client, team = tonumber(ws), tonumber(fs), tonumber(cs), tonumber(ts)  -- 共同整数参数
    local x, y = tonumber(xs), tonumber(ys)  -- 共同出生坐标
    if not serial or serial ~= __MCF_SCOPE.WorldSerialNumber() or not frame or not client or client > 15 or not team or team <= 0 then return false end
    if not x or not y or x ~= x or y ~= y or math.abs(x) > 10000000 or math.abs(y) > 10000000 then return false end
    local shared = data.mcfPlayers  -- 已在 Load 建立的共同人物根表
    if type(shared) ~= "table" then return false end
    local plan = shared.spawnPlan  -- 本局已确认计划
    if plan and plan.serial == serial and plan.frame > frame then return false end
    if not plan or plan.serial ~= serial or plan.frame ~= frame then
        plan = { serial = serial, frame = frame, entries = {} }
        shared.spawnPlan = plan
    end
    plan.entries[tostring(client)] = { x = x, y = y, team = team }
    return true
end
-- 本机客户端号（拿不到按 0 = 房主）
function __MCF_SCOPE.RejoinMyClient()  -- 本机客户端号（重进接管用）
    if MCFPlayers ~= nil and type(MCFPlayers.LocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(MCFPlayers.LocalClientIndex)
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    return 0
end
-- 共同 data 里是否已有"本机名下"的玩家记录（重进特征判定）
function __MCF_SCOPE.OwnRecordInSharedData()  -- 共同表里是否已有本机记录
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table"
        or type(data.mcfPlayers.byId) ~= "table" then return false end
    local myClient = __MCF_SCOPE.RejoinMyClient()
    local serial
    for _, rec in pairs(data.mcfPlayers.byId) do
        if type(rec) == "table" then
            local owner = tonumber(rec.owner)
            if owner == nil then
                local id = tonumber(rec.id)
                owner = (id ~= nil) and math.floor(id / 10000) or -1
            end
            if owner == myClient then
                if serial == nil then serial = __MCF_SCOPE.WorldSerialNumber() end
                local recSerial = tonumber(rec.spawnedSerial)
                if serial <= 0 or recSerial == nil or recSerial == serial then
                    return true
                end
            end
        end
    end
    return false
end
-- 每帧调用：写计划 / 等计划 / 到点后生成自己
