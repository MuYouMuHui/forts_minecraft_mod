local __MCF_SCOPE = MCFModules.mode_hunger -- 本机模块上下文
-- scripts/mode/hunger.lua —— 饥饿游戏
-- 规则（需求）：
-- · 不断缩小的范围区域，区域外围玩家持续掉血；
-- · 地图随机生成箱子，箱内生成除基岩外的多种随机物品；
-- · 玩家在地图随机分为 8 份，各分配一份且互相敌对；
-- · 死亡后不可复活；
-- · 最后存活的玩家获胜。
-- 实现要点：
-- · 地形固定用 hunger_hills 风格（Terrain.Source 里的起伏档位），
-- 丘陵 + 洞穴靠现有生成器，不需要新算法；
-- · 8 方分配按**客户端序号**编号，与引擎 teamId 解耦 —— 引擎不允许脚本改队伍，
-- 所以敌我判定统一走 Grid.Mode.Hostile → M.FactionOf；
-- · 收缩区是共同参数（data.mcfZone），半径按帧号线性插值，各端算出同一条曲线；
-- · 掉血只对**本机被操控人物**算一次（V.HurtLocal 走共同命中通道，各端结果一致）；
-- · 箱子落点分帧做：按全图方块密度算目标数，从所有可替换格中确定性抽样，
-- 目标格必须有方块、直接替换、不能是基岩；各端用同一份种子生成同一批格子，
-- 内容走 _mcf_functions 的共同容器。
Grid = Grid or {}
Grid.Hunger = Grid.Hunger or {}
local H = Grid.Hunger
local FPS = 25
-- 局部状态（只在共同帧写，重进后可重建）
H.spots = nil          -- 箱子候选格（{ {col,row,kind}, ... }，kind = surface / underground）
H.spotIndex = 0        -- 分帧游标
H.seeded = false       -- 箱子内容是否已经灌完
H.zoneDrawn = 0        -- 上一次画圈用的半径（避免每帧重建线条）
H.lastDamageFrame = nil
local function Cfg()
    if type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.Hunger) == "table" then
        return Mode.config.Hunger
    end
    return {}
end
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
local function GridGrid()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then return Grid.Grid end
    return nil
end
-- 随机数来源：优先用引擎 API 的共享确定性随机序列
-- GetRandomInteger / GetRandomFloat 是引擎 C++ 侧实现的确定性序列，
-- 同一调用顺序在各端结果一致（vote.lua 生成世界种子用的就是它，
-- 日志里 "MCF vote world seed" 那条就是它的随机流记录）。
-- 之前手写的 Lua 哈希在这台机器上退化成了常量，导致整局所有箱子内容相同，
-- 所以与玩法相关的随机一律改走引擎随机；API 缺失时（仅加载早期 / 单测）
-- 返回确定性中值 —— 项目规则不允许哈希/LCG 兜底随机。
-- 注意：这是**顺序流** —— 调一次消耗一个值。箱子落点、每箱物品数和每个
-- 物品/堆叠数量都直接调用它；同一箱生成完成后按坐标缓存，避免重开时重摇。
-- "每局只抽一次"的值（毒圈中心 / 出生抖动）怎么保证每局不同：
-- 一切随机走**共享随机池**（开局阶段从引擎 GetRandomFloat 抽满存进 data，
-- 按 data 游标取用）—— 池游标逐局前进，同样的抽取逐局拿到不同的值；
-- 抽一次后写进共同 data（按 serial 盖章），重进端直接复用，不再重取。
-- ★ world dump 实证：引擎在玩家重进时不恢复共享随机流，重进端直接抽流
-- 必然分叉并被判 desync —— 所以对局进行中一律不碰 GetRandom* 共享流。
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
-- 本局唯一的世界序号：随机流推进次数的每局熵源。
-- data.mcfWorld.serial 由 EnsureWorldSerial 维护，重开一局 OnRestart 里 +1。
-- 拿不到时退回 data.mcfWorldCount（投票轮次，同样每局 +1），再退回 0。
local function MatchSerial()
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.WorldSerial) == "function" then
        local ok, n = MCF_Invoke(Grid.Api.WorldSerial)
        if ok and tonumber(n) ~= nil then return math.floor(tonumber(n)) end
    end
    if type(data) == "table" then
        if type(data.mcfWorld) == "table" and tonumber(data.mcfWorld.serial) ~= nil then
            return math.floor(tonumber(data.mcfWorld.serial))
        end
        if tonumber(data.mcfWorldCount) ~= nil then
            return math.floor(tonumber(data.mcfWorldCount))
        end
    end
    return 0
end
H.MatchSerial = MatchSerial
local function RandomInt(lo, hi, desc)
    lo = math.floor(tonumber(lo) or 0)
    hi = math.floor(tonumber(hi) or lo)
    if hi < lo then hi = lo end
    -- 共享随机池：开局阶段从引擎 GetRandomInteger 系抽满存进 data，按游标取用。
    -- ★ world dump 实证：引擎在玩家重进时不恢复共享随机流，重进端直接抽流
    -- 必然分叉并被判 desync；池随 data 恢复，重进端与各端一致。
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        return MCFRandPool.TakeInt(lo, hi)
    end
    -- 兜底：引擎接口没就绪时（加载早期 / 单测）返回确定性中值。
    -- 只在 API 缺失时走到，正常游戏里不会有；项目规则禁止哈希/LCG 兜底随机。
    return math.floor((lo + hi) / 2)
end
H.RandomInt = RandomInt
-- 0..1 的随机比例（引擎确定性随机优先，缺失时返回中值）。
-- ★ 只用于"同局内多次抽取"（箱子落点 / 物品数量）。
-- "每局只抽一次"的值（毒圈中心、出生抖动）走 H.Prepare 里的
-- "按 serial 推进随机流 + data 盖章"方案，见文件头部说明。
local function RandomUnit(desc)
    local n = RandomInt(0, 1000000, desc)
    return n / 1000000
end
-- 出生分区几何（纯函数：无随机、无哈希，全端同输入必然同输出）
-- 需求："把地图分为 8 份，一共 8 个玩家分别复活在对应的 8 份区域"。
-- 实现：沿地图 X 轴把 [originX, originX + width) 均分成 zones 份，
-- 第 i 份的左右边界由 H.ZoneBounds 给出。区内偏移比例由 H.Prepare
-- 由 H.Prepare 按引擎随机抽一次写进共同 data（按 serial 盖章），这里只做查表 + 线性插值。
-- 分区数：配置缺失时按 8 份（与 Factions 默认值一致）
function H.ZoneCount()
    local n = math.floor(tonumber(Cfg().SpawnZones) or 8)
    if n < 1 then n = 1 end
    if n > 16 then n = 16 end
    return n
end
-- 第 zoneIndex 区（0 起）在世界坐标里的左右边界：把地图宽度均分为 zones 份
-- 返回 left, right（世界 x）；参数非法时返回 nil
function H.ZoneBounds(zoneIndex, zones, originX, width)
    local n = math.floor(tonumber(zones) or 0)
    local ox = tonumber(originX)
    local w = tonumber(width)
    if n < 1 or ox == nil or w == nil or w <= 0 then return nil end
    local i = math.floor(tonumber(zoneIndex) or 0)
    if i < 0 then i = 0 end
    if i > n - 1 then i = n - 1 end
    local zoneW = w / n
    return ox + zoneW * i, ox + zoneW * (i + 1)
end
-- 第 zoneIndex 区内的可用区间：在 ZoneBounds 基础上按 insetRatio 内缩
-- insetRatio 是"占区宽的比例"，0 = 整区可用，0.5 = 只剩区中心一条线
-- 保证返回区间至少 1 格宽（极端小图不至于退化成零宽）
function H.ZoneInnerBounds(zoneIndex, zones, originX, width, insetRatio, cell)
    local left, right = H.ZoneBounds(zoneIndex, zones, originX, width)
    if left == nil then return nil end
    local ratio = tonumber(insetRatio) or 0
    if ratio < 0 then ratio = 0 end
    if ratio > 0.5 then ratio = 0.5 end
    local zoneW = right - left
    local inset = zoneW * ratio
    local lo, hi = left + inset, right - inset
    -- 至少留 1 格宽，避免极端配置下 hi <= lo 导致出生点退化
    local minW = tonumber(cell) or 0
    if minW < 0 then minW = 0 end
    if hi - lo < minW then
        local mid = (left + right) * 0.5
        lo = mid - minW * 0.5
        hi = mid + minW * 0.5
    end
    if hi < lo then hi = lo end
    return lo, hi
end
-- 每个分区里有哪些参战客户端（用于 >分区数 的人数时在区内再细分）
-- 读共同 data.mcfFactions（H.Prepare 写入的权威参战表），排序保证全端一致。
-- 返回 members[zoneIndex] = { client1, client2, ... }（客户端号升序）
function H.ZoneMembers(zones)
    local n = math.floor(tonumber(zones) or H.ZoneCount())
    if n < 1 then n = 1 end
    local members = {}
    local factions = type(data) == "table" and data.mcfFactions or nil
    if type(factions) ~= "table" then return members end
    local clients = {}
    for key, faction in pairs(factions) do
        local client = tonumber(key)
        local f = tonumber(faction)
        if client ~= nil and f ~= nil and f > 0 then
            clients[#clients + 1] = { client = math.floor(client), faction = math.floor(f) }
        end
    end
    table.sort(clients, function(a, b) return a.client < b.client end)
    for i = 1, #clients do
        local c = clients[i]
        local zone = (c.faction - 1) % n
        members[zone] = members[zone] or {}
        table.insert(members[zone], c.client)
    end
    return members
end
-- 同一分区内的序位：返回 (subIndex, subCount)，0 起
-- 单人独占一区时返回 (0, 1)，此时区内整段归他一个人用
function H.ZoneSubIndex(zone, clientIndex, zones)
    local members = H.ZoneMembers(zones)
    local list = members[math.floor(tonumber(zone) or 0)]
    if type(list) ~= "table" or #list == 0 then return 0, 1 end
    local want = math.floor(tonumber(clientIndex) or 0)
    for i = 1, #list do
        if list[i] == want then return i - 1, #list end
    end
    return 0, #list
end
-- 参战者排名：按客户端序号升序，只数"有队伍"的客户端
-- 返回 rank（0 起）；该客户端不参战返回 nil
-- 这套排名与 H.Prepare 里分配阵营号（data.mcfFactions）的规则完全一致
function H.ParticipantRank(clientIndex)
    local want = tonumber(clientIndex)
    if want == nil then return nil end
    if type(GetClientTeamId) ~= "function" then return nil end
    local rank = 0
    for client = 0, 15 do
        local ok, team = MCF_Invoke(GetClientTeamId, client)
        local teamId = nil
        if ok then teamId = tonumber(team) end
        if teamId ~= nil and teamId > 0 then
            if client == want then return rank end
            rank = rank + 1
        end
    end
    return nil
end
-- 参战者 -> 分区号（0 起）；不参战时返回 nil
-- rank 对 zones 取模：人数少于分区数时空区留空，多于分区数时按顺序复用早期分区
function H.ParticipantSlot(clientIndex, zones)
    local n = math.floor(tonumber(zones) or H.ZoneCount())
    if n < 1 then n = 1 end
    local rank = H.ParticipantRank(clientIndex)
    if rank == nil then return nil end
    return rank % n
end
-- 死亡禁复活：跨脚本推给 _MCF_actors（那边才是复活计时与复活入口）
-- 引擎给每个脚本各存一份 data，本文件的 data.mcfNoRespawn 对方读不到，
-- 必须用 MCF_CallScript 显式调用对方的 mcf_players_set_no_respawn。
-- 具体实现收在模式层的 Grid.Mode.PushNoRespawn（所有模式共用一条链路）。
-- 返回 true = 推送成功（对方返回值只认表，布尔可能被编组成 nil）。
function H.PushNoRespawn(flag)
    local modeHost = _G and _G.Grid or nil
    if type(modeHost) == "table" and type(modeHost.Mode) == "table"
        and type(modeHost.Mode.PushNoRespawn) == "function" then
        local ok, pushed = MCF_Invoke(modeHost.Mode.PushNoRespawn, flag ~= false)
        return ok and pushed ~= false
    end
    if type(MCF_CallScript) ~= "function" then return false end
    local payload = 1
    if flag == false then payload = 0 end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_no_respawn", { payload }, nil)
    if not ok then return false end
    if type(ret) == "table" then
        if ret.ok == false then return false end
        return true
    end
    return ret ~= false
end
-- 自愈重推：投票链路没结算时也要把"禁复活"推过去
-- AutoPrepare 只在 data.mcfZone 为空时跑；这条独立于它，
-- 每帧调用一次由 H.Update 负责节流（失败才重试）。
function H.SyncNoRespawn()
    if H.noRespawnPushed == true then return true end
    if H.PushNoRespawn(true) then
        H.noRespawnPushed = true
        LogBoth("hunger: no-respawn pushed to actors",
            L"[MCF] 饥饿游戏: 已下发禁止复活")
        return true
    end
    return false
end
-- 准备：阵营分配 + 收缩区参数 + 禁止复活
function H.Prepare(detail)  -- 详情投票结算后调用（共同帧）
    data = data or {}
    local cfg = Cfg()
    local factions = math.max(2, math.floor(tonumber(cfg.Factions) or 8))
    -- 8 方分配：按客户端序号升序编号，只给"有队伍"的客户端发号
    local map = {}
    local index = 0
    for client = 0, 15 do
        local team = type(GetClientTeamId) == "function" and GetClientTeamId(client) or 0
        if type(team) == "number" and team > 0 then
            map[client] = (index % factions) + 1
            index = index + 1
        end
    end
    data.mcfFactions = map
    -- 死亡不可复活：写共同字段，并**跨脚本**推给 _MCF_actors。
    -- 只写共同字段是不够的：引擎给每个脚本各存一份 data，复活计时与复活入口
    -- 都在 _MCF_actors 里读它自己那份，读不到这里的字段（这就是原来
    -- "饥饿游戏死亡后还能复活"的根因）。真正的生效点在 H.PushNoRespawn。
    data.mcfNoRespawn = true
    H.PushNoRespawn(true)
-- 箱子数量不读取投票：BuildSpots 在地形完成后按实际方块密度计算。
    data.mcfChestDensity = nil
-- 箱子内物品数量档位：同样写共同字段，LootFor 按它取每箱物品数区间。
-- 随机内容本身走引擎随机（每箱 1 个种子），与档位无关，所以各端一致。
    local itemTier = nil
    if type(detail) == "table" then itemTier = detail.chestitemcount end
    if type(itemTier) ~= "string" or itemTier == "" then
        itemTier = tostring(cfg.ChestItemTierDefault or "high")
    end
    local itemTierOk = type(cfg.ChestItemTier) == "table"
        and type(cfg.ChestItemTier[itemTier]) == "table"
    if not itemTierOk then itemTier = "high" end
    data.mcfChestItemTier = itemTier
    -- 收缩区：结束帧 = 进入对局后 startDelay 秒 + 收缩总时长（分钟）
    local minutes = tonumber(detail and detail.zone) or 5
    if minutes <= 0 then minutes = 5 end
    local gg = GridGrid()
    local columns = (gg ~= nil and tonumber(gg.columns)) or 0
    local rows = (gg ~= nil and tonumber(gg.rows)) or 0
    local cell = (gg ~= nil and tonumber(gg.cellSize)) or 128
    local originX = (gg ~= nil and tonumber(gg.originX)) or 0
    local originY = (gg ~= nil and tonumber(gg.originY)) or 0
    local width = columns * cell
    local height = rows * cell
    local cx = originX + width * 0.5
    local cy = originY + height * 0.5
    local startRatio = tonumber(cfg.StartRadiusRatio) or 0.48
    local endRatio = tonumber(cfg.EndRadiusRatio) or 0.08
    local delay = math.floor((tonumber(cfg.StartDelaySeconds) or 20) * FPS)
    local now = tonumber(type(data) == "table" and data.mcfFrame or 0) or 0
-- 收缩中心 X：安全区中心在允许范围内左右漂移，**每局都不一样**。
-- 抖动量 = 地图宽度 * ZoneCenterJitter，实际偏移取 [-1,1] 的比例。
-- ★ 每局不同靠"按 serial 推进随机流"：Prepare 先按本局 serial 推进共享流
-- （全端同次数、同次序），再抽 → 抽取落点逐局不同，中心逐局不同；
-- 各端同帧同序调用 → 仍然同步。抽一次后写进共同 data 盖章（serial），
-- 重进端复用缓存值，不再重抽。
    local jitter = tonumber(cfg.ZoneCenterJitter) or 0.28
    if jitter < 0 then jitter = 0 end
    if jitter > 0.9 then jitter = 0.9 end
    local serial = MatchSerial()
    -- 抽取走共享随机池（开局阶段从引擎随机流抽满存 data，按游标取用）：
    -- 池游标逐局前进 → 毒圈中心逐局不同；抽取不再触碰共享流。
    -- ★ world dump 实证：引擎在玩家重进时不恢复共享随机流，重进端直接抽流
    -- 必然分叉并被判 desync；池与游标随 data 恢复，重进端与各端一致。
    -- serial 盖章保留：防止重进端重跑 Prepare 时重复取池（游标错位）。
    if type(data) == "table" and data.mcfHungerRandStamp ~= serial then
        data.mcfHungerRandStamp = serial
    end
    local jitterRatio
    if type(data) == "table" and type(data.mcfHungerZoneJitter) == "table"
        and tonumber(data.mcfHungerZoneJitter.serial) == serial
        and tonumber(data.mcfHungerZoneJitter.value) ~= nil then
        jitterRatio = tonumber(data.mcfHungerZoneJitter.value)
    else
        jitterRatio = 0
        if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
            jitterRatio = MCFRandPool.Take() * 2 - 1   -- [-1, 1]
        end
        if type(data) == "table" then
            data.mcfHungerZoneJitter = { serial = serial, value = jitterRatio }
        end
    end
    local centerX = cx + width * jitter * jitterRatio
-- 最小安全范围：最终半径不低于地图宽度的 ZoneMinRadiusRatio，
-- 这样随机中心 + 收缩也不会把安全区挤成一条缝。
    local minRatio = tonumber(cfg.ZoneMinRadiusRatio) or 0.06
    if minRatio < 0.02 then minRatio = 0.02 end
    if endRatio < minRatio then endRatio = minRatio end
-- 中心 X 还要夹回地图内，保证最终安全区整段落在地图里
    local endHalf = width * endRatio
    local leftLimit = originX + endHalf
    local rightLimit = originX + width - endHalf
    if leftLimit > rightLimit then
        centerX = originX + width * 0.5
    elseif centerX < leftLimit then
        centerX = leftLimit
    elseif centerX > rightLimit then
        centerX = rightLimit
    end
-- 条纹墙模式：左右两墙从地图边缘向中间收拢，结束时留下中间一条走廊。
-- left0 / right0 = 起始位置（地图边缘），left1 / right1 = 结束位置（绕新的随机中心）。
    local style = tostring(cfg.ZoneStyle or "stripes")
    local endBand = tonumber(cfg.ZoneEndBandRatio) or 0.10
    if endBand < 0.02 then endBand = 0.02 end
    if endBand > 0.80 then endBand = 0.80 end
    -- 最终走廊宽度：取“配置比例”和“最小半径”里更大的那个
    local bandHalf = width * endBand * 0.5
    if bandHalf < endHalf then bandHalf = endHalf end
    local halfBand = bandHalf
-- 阶段性缩圈：阶段数与静止窗口都按时长自适应。
-- 关键约束：每阶段必须同时容得下"提示静止"和"缓慢移动"两个窗口。
-- 旧实现固定静止 10 秒再均分总时长：总时长只有 1 分钟时每段仅 12 秒，
-- 静止就吃掉 10 秒，剩 2 秒要收完整段距离 —— 表现就是"一进阶段圈猛地缩一下"。
-- 现在：阶段数受 (静止 + 最小移动) 约束，静止窗口再受段长比例上限双重夹取。
    local phases = math.floor(tonumber(cfg.ZonePhases) or 5)
    if phases < 1 then phases = 1 end
    if phases > 12 then phases = 12 end
-- 速度倍率：总行程固定（地图边缘收到中心），"更慢"只能拉长移动窗口。
-- 先按基准时长定下阶段结构（阶段数 / 静止占比），再只放慢移动段。
    local speedScale = tonumber(cfg.ZoneSpeedScale) or 1
    if speedScale <= 0 then speedScale = 1 end
    if speedScale > 4 then speedScale = 4 end
    local baseSeconds = minutes * 60
    local pauseSeconds = tonumber(cfg.ZonePhasePauseSeconds) or 10
    if pauseSeconds < 0 then pauseSeconds = 0 end
    local moveMinSeconds = tonumber(cfg.ZonePhaseMoveMinSeconds) or 12
    if moveMinSeconds < 1 then moveMinSeconds = 1 end
-- 阶段数上限：基准时长要够放下这么多段"静止 + 移动"
    local maxByTime = math.floor(baseSeconds / (pauseSeconds + moveMinSeconds))
    if maxByTime < 1 then maxByTime = 1 end
    if phases > maxByTime then phases = maxByTime end
-- 连一个完整「静止 + 移动」周期都放不下：退化为连续缩圈（1 阶段），
-- 这样边界匀速收，比"跳两下"更平滑
    if baseSeconds < pauseSeconds + moveMinSeconds then phases = 1 end
    local baseSegSeconds = baseSeconds / phases
-- 静止窗口最多占段长的 ZonePhasePauseMaxRatio（默认 0.4），保证移动窗口占大头
    local pauseMax = baseSegSeconds * (tonumber(cfg.ZonePhasePauseMaxRatio) or 0.4)
    if pauseSeconds > pauseMax then pauseSeconds = pauseMax end
    if pauseSeconds > baseSegSeconds - 1 / FPS then
        pauseSeconds = math.max(0, baseSegSeconds - 1 / FPS)
    end
-- 倍率只作用于移动窗口：提示停顿保持原秒数（玩家不必干等翻倍的时间），
-- 移动时长按倍率拉长 → 边界速度严格按倍率缩放（0.5 = 精确减半）。
    local baseMoveSeconds = baseSegSeconds - pauseSeconds
    if baseMoveSeconds < 1 / FPS then baseMoveSeconds = 1 / FPS end
    local moveSeconds = baseMoveSeconds / speedScale
    local segSeconds = pauseSeconds + moveSeconds
    local totalSeconds = segSeconds * phases
    local totalFrames = math.floor(totalSeconds * FPS)
    local segFrames = math.floor(totalFrames / phases)
    local pauseFrames = math.floor(pauseSeconds * FPS)
    if pauseFrames > segFrames - 1 then pauseFrames = math.max(0, segFrames - 1) end
    if pauseFrames < 0 then pauseFrames = 0 end
    data.mcfZone = {
        -- 收缩从"详情结算之后 delay 帧"开始；因为结算发生在开局阶段，
        -- 这里用 endFrame/startFrame 的相对关系表达，Update 里按共同帧推进。
        startFrame = now + delay,
        endFrame = now + delay + totalFrames,
-- 阶段数 / 每阶段静止帧：RadiusAt 与 WallsAt 按它做「静止 → 移动」的阶梯收缩
        phases = phases,
        phasePauseFrames = pauseFrames,
        cx = math.floor(centerX + 0.5),
        cy = math.floor(cy + 0.5),
        r0 = math.floor(width * startRatio + 0.5),
        r1 = math.floor(width * endRatio + 0.5),
        damage = math.max(0, math.floor(tonumber(cfg.Damage) or 1)),
        damageFrames = math.max(1, math.floor(tonumber(cfg.DamageFrames) or FPS * 2)),
-- 外观 / 几何：stripes 用左右墙，circle 仍用半径
        style = style,
        left0 = originX + cell * 0.5,
        right0 = originX + width - cell * 0.5,
        left1 = centerX - halfBand,
        right1 = centerX + halfBand,
        top = originY + cell * 0.5,
        bottom = originY + height - cell * 0.5,
        cell = cell,
        stripeRows = math.max(1, math.floor(tonumber(cfg.ZoneStripeStepCells) or 1)),
    }
    H.seeded = false
    H.spots = nil
    H.spotIndex = 0
    H.zoneDrawn = 0
-- 出生分区表：需求"把地图分为 8 份，8 个玩家分别复活在对应的 8 份区域"。
-- 区内偏移由引擎**确定性**随机 GetRandomFloat 按 client 顺序抽取，结果写进共同
-- data.mcfHungerSpawn（按 serial 盖章）；之后所有端、所有消费者只查表，不再各自摇随机。
-- 确定性论证：
-- · H.Prepare 由 DV.ApplyAll -> Grid.Mode.PrepareMode 在共同帧触发，
--   全端按同一 client 顺序消费同一条共享流 → 各端同值；
-- · Prepare 开头已按 serial 推进过随机流 → 抽取落点逐局不同，每局分区不同；
-- · 结果落盘到 data（引擎同步），重进端直接复用，不再重抽。
    do
        local zones = H.ZoneCount()
        local slots = {}
        local jitterScale = tonumber(cfg.SpawnJitterRatio) or 0.6
        if jitterScale < 0 then jitterScale = 0 end
        if jitterScale > 1 then jitterScale = 1 end
        -- 每局只摇一次：结果写进共同 data 并按 serial 盖章，
        -- 重进端直接复用现有表，不再重抽（引擎随机流的推进次数也就不变）。
        -- 每局不同：Prepare 开头已按 serial 推进过随机流，本局的抽取逐局不同。
        if not (type(data.mcfHungerSpawn) == "table"
            and tonumber(data.mcfHungerSpawn.serial) == serial) then
        for client = 0, 15 do
            local faction = map[client]
            if faction ~= nil then
                -- 分区号 = 阵营号 - 1：与 data.mcfFactions 共用同一套参战排名
                local zone = (math.floor(faction) - 1) % zones
                -- 区内偏移比例 roll ∈ [0, 1]，0.5 为区内中心（引擎确定性随机，
                -- 全端在同一共同帧按同一 client 顺序抽取 → 同值）
                local roll = 0.5
                if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
                    roll = MCFRandPool.Take()
                end
                -- 把 [0,1] 的 roll 压进 [0.5-j/2, 0.5+j/2]：j=0 恒为区内中心
                roll = 0.5 + (roll - 0.5) * jitterScale
                if roll < 0 then roll = 0 end
                if roll > 1 then roll = 1 end
                slots[tostring(client)] = { zone = zone, roll = roll }
            end
        end
        data.mcfHungerSpawn = {
            serial = serial,
            zones = zones,
            insetRatio = tonumber(cfg.SpawnZoneInsetRatio) or 0.12,
            slots = slots,
        }
        end
    end
-- 正常投票链路走到这里：自愈标记与时点日志一起复位，避免重复建区
    H.autoPrepared = nil
    H.noZoneLogged = nil
    -- 新一局：上一局按坐标缓存的箱子内容作废，每箱重新独立随机
    H.lootCache = nil
    H.ClearZoneFx()
-- 新一局重新建池：物品注册表可能比上一局更完整，黑名单也可能改过
    H.poolCache = nil
    H.surfaceSpots = 0
    H.undergroundSpots = 0
    H.placedSurface = 0
    H.placedUnderground = 0
    H.seedCalls = 0
    H.seedFilled = 0
    if data.mcfZone.r1 < 1 then data.mcfZone.r1 = 1 end
    if data.mcfZone.r0 <= data.mcfZone.r1 then
        data.mcfZone.r0 = data.mcfZone.r1 + 1
    end
    LogBoth("hunger prepared: factions=" .. tostring(factions)
        .. " clients=" .. tostring(index)
        .. " zone r0=" .. tostring(data.mcfZone.r0)
        .. " r1=" .. tostring(data.mcfZone.r1)
        .. " shrink=" .. string.format("%.1f", totalSeconds / 60) .. "min"
        .. " scale=" .. tostring(speedScale)
        .. " phases=" .. tostring(phases)
        .. " pause=" .. string.format("%.1f", pauseFrames / FPS) .. "s"
        .. " move=" .. string.format("%.1f", (segFrames - pauseFrames) / FPS) .. "s",
        L"[MCF] 饥饿游戏准备: 阵营 ", tostring(factions),
        L" 参战端 ", tostring(index),
        L" 收缩半径 ", tostring(data.mcfZone.r0), L"→", tostring(data.mcfZone.r1),
        L" 收缩时长 ", string.format("%.1f", totalSeconds / 60), L" 分钟（基准 ",
        tostring(minutes), L" 分钟 × ", tostring(speedScale), L"）",
        L" 阶段 ", tostring(phases),
        L"（静止 ", string.format("%.1f", pauseFrames / FPS), L" 秒 + 移动 ",
        string.format("%.1f", (segFrames - pauseFrames) / FPS), L" 秒）",
        L" 外观 ", tostring(style))
-- 出生分区诊断：把每名参战者的分区号打出来，实机核对"8 人 8 区不重叠"用
    do
        local pieces = {}
        local spawnTable = data.mcfHungerSpawn
        if type(spawnTable) == "table" and type(spawnTable.slots) == "table" then
            for client = 0, 15 do
                local slot = spawnTable.slots[tostring(client)]
                if type(slot) == "table" then
                    pieces[#pieces + 1] = string.format("%d:z%d", client,
                        math.floor(tonumber(slot.zone) or -1))
                end
            end
        end
        LogBoth("hunger spawn zones: zones=" .. tostring(spawnTable and spawnTable.zones)
            .. " slots=" .. tostring(#pieces)
            .. " [" .. table.concat(pieces, " ") .. "]",
            L"[MCF] 饥饿游戏出生分区: ", tostring(#pieces), L" 人 / ",
            tostring(spawnTable and spawnTable.zones), L" 区")
    end
    return true
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.H = H
__MCF_SCOPE.FPS = FPS
__MCF_SCOPE.Cfg = Cfg
__MCF_SCOPE.LogBoth = LogBoth
__MCF_SCOPE.GridGrid = GridGrid
__MCF_SCOPE.RandomInt = RandomInt
