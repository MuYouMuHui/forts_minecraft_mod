-- scripts/mode/bloodmoon/01_core.lua —— 血月筑城：公共核（配置 / 共享状态 / 坐标 / 地形查询）
-- 约定：
--   1) 所有写 data 的逻辑都必须确定性（不用 math.random / 不用本地时间），各端同帧算出同一结果；
--   2) 需要"只做一次"的副作用（发刷怪事件 / 改方块）必须 IsAuthority()（房主/客户端 0）；
--   3) 怪物记录统一挂在 data.mcfMobs.list，tag 以 "bm_" 开头。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local GridGrid = Grid.Grid
B.TAG_PREFIX = "bm_"
B.FPS = 25
B.ready = false
-- 配置表（config/bloodmoon.lua 加载后挂在 Mode.config.Bloodmoon.config）
function B.Config()
    local mc = (type(Mode) == "table" and type(Mode.config) == "table") and Mode.config.Bloodmoon or nil
    if mc ~= nil and type(mc.config) == "table" then return mc.config end
    if mc ~= nil and type(mc.Config) == "table" then return mc.Config end
    return {}
end
-- 当前局详情（data.mcfDetail，投票结算写入）
function B.Detail()
    if type(data) == "table" and type(data.mcfDetail) == "table" then return data.mcfDetail end
    return {}
end
-- 详情数值：缺省 → Mode.config.Bloodmoon 默认值 → 兜底
function B.DetailNumber(key, defaultKey, fallback)
    local d = B.Detail()
    local v = tonumber(d[key])
    if v ~= nil then return v end
    local mc = (type(Mode) == "table" and type(Mode.config) == "table") and Mode.config.Bloodmoon or nil
    if mc ~= nil and defaultKey ~= nil then
        v = tonumber(mc[defaultKey])
        if v ~= nil then return v end
    end
    return fallback
end
function B.DetailString(key, defaultKey, fallback)
    local d = B.Detail()
    local v = d[key]
    if type(v) == "string" and v ~= "" then return v end
    local mc = (type(Mode) == "table" and type(Mode.config) == "table") and Mode.config.Bloodmoon or nil
    if mc ~= nil and defaultKey ~= nil then
        v = mc[defaultKey]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
-- 共享状态容器（data.mcfBloodmoon）
function B.Shared(create)
    if type(data) ~= "table" then return nil end
    local st = data.mcfBloodmoon
    if type(st) ~= "table" then
        if create ~= true then return nil end
        st = {}
        data.mcfBloodmoon = st
    end
    return st
end
-- 是否结算端（房主 / 单人）
function B.IsAuthority()
    if type(Grid.Api) == "table" and type(Grid.Api.IsSyncHost) == "function" then
        local ok, v = pcall(Grid.Api.IsSyncHost)
        if ok then return v == true end
    end
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok and type(v) == "number" then return math.floor(v) == 0 end
    end
    return true
end
function B.Log(...)
    if type(LogToFile) ~= "function" then return end
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    MCF_Invoke(LogToFile, "[MCF.Bloodmoon] " .. table.concat(parts, " "))
end
-- 本脚本内的共同事件出口：所有端（含发起者）都在回调里执行同一段确定性逻辑。
-- 不提供"发送失败就本地直接结算"旁路，否则网络包丢/延迟时各端会分叉。
function B.SendCommon(eventName, payload)
    if type(Grid.Api) ~= "table" or type(Grid.Api.SendEventLater) ~= "function" then return false end
    local ok, sent = MCF_Invoke(Grid.Api.SendEventLater, eventName, payload, MCF_Target("_mcf"))
    if not ok or sent ~= true then
        B.Log("send failed event=" .. tostring(eventName))
        return false
    end
    return true
end
-- 发给人物脚本（_MCF_actors）的共同事件；载荷仍按 SendScriptEvent 的 Lua 字面量要求 %q。
function B.SendActorEvent(eventName, payload)
    if type(SendScriptEvent) ~= "function" then return false end
    local ok, sent = pcall(SendScriptEvent, eventName, string.format("%q", tostring(payload or "")),
        MCF_Target("_mcf_players"), true)
    if not ok or sent == false then
        B.Log("actor event failed event=" .. tostring(eventName))
        return false
    end
    return true
end
-- 本机客户端槽号 / 本机主人物编号（只读共同花名册）
function B.LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok and type(v) == "number" then return math.floor(v) end
    end
    return 0
end
function B.LocalPid()
    local owner = B.LocalClientIndex()
    local players = (type(data) == "table") and data.mcfPlayers or nil
    local mapped = players and type(players.primaryByOwner) == "table"
        and players.primaryByOwner[tostring(owner)] or nil
    if tonumber(mapped) ~= nil then return math.floor(tonumber(mapped)) end
    return owner * 10000 + 1
end
function B.PlayerRecord(pid)
    local players = (type(data) == "table") and data.mcfPlayers or nil
    local byId = players and players.byId or nil
    if type(byId) ~= "table" then return nil end
    return byId[tostring(pid)] or byId[pid]
end
function B.IsNightPhase(phase)
    local st = B.Shared(false)
    local p = phase or (st ~= nil and st.phase) or ""
    return p == "night" or p == "bloodmoon"
end
-- 网格尺寸
function B.Cols()
    return tonumber(GridGrid and GridGrid.columns) or 160
end
function B.Rows()
    return tonumber(GridGrid and GridGrid.rows) or 96
end
-- 世界坐标 -> 格坐标
function B.CellOf(x, y)
    if GridGrid ~= nil and type(GridGrid.CellFromWorld) == "function" then
        local ok, col, row = pcall(GridGrid.CellFromWorld, x, y)
        if ok and type(col) == "number" and type(row) == "number" then return col, row end
    end
    return nil, nil
end
-- 格坐标 -> 格中心世界坐标
function B.WorldOf(col, row)
    if GridGrid ~= nil and type(GridGrid.WorldFromCell) == "function" then
        local ok, x, y = pcall(GridGrid.WorldFromCell, col, row)
        if ok and type(x) == "number" and type(y) == "number" then return x, y end
    end
    return nil, nil
end
-- 该格是否有方块（读世界方块表）
function B.BlockNameAt(col, row)
    if Blocks and Blocks.At and Blocks.byId then
        local def=Blocks.byId[Blocks.At(col,row)] -- 直接复用当前维度的注册表
        return def and def.name or ""
    end
    if type(Grid.Api) == "table" and type(Grid.Api.GetBlockAt) == "function" then
        local ok, res = MCF_Invoke(Grid.Api.GetBlockAt, col, row)
        if ok and type(res) == "table" and res.ok then return tostring(res.data or "") end
    end
    return ""
end
-- 按注册表识别流体，源格与流动形态共用属性。
function B.Liquid(col,row)
    local id=Blocks and Blocks.At and Blocks.At(col,row) -- 地图中的类型
    local def=id and Blocks.byId and Blocks.byId[id] -- 实际定义
    if def then return def.liquid end
    if id==0 then return nil end
    local name=B.BlockNameAt(col,row) -- 旧接口只提供名字
    return name:match('^(water)') or name:match('^(lava)')
end
-- 将实际碰撞与格子占用分开。
function B.IsSolid(col,row)
    if not col or not row then return false end
    if Blocks and Blocks.IsSolid then return Blocks.IsSolid(col,row)==true end
    local name=B.BlockNameAt(col,row) -- 无物理模块时的兼容值
    return name~="" and name~="air" and name~="torch" and name~="ladder" and not B.Liquid(col,row)
end
-- 当前格实例。
function B.CellId(c,r)
    local edits=data and data.mcfBlockEdits -- 同步地图回放的最终改动表
    local e=edits and Blocks.EditKey and edits[Blocks.EditKey(0,c,r)] -- 主世界改动记录
    return tonumber(e and e.frame) or 0
end
-- 支撑块顶面站位。
function B.StandPoint(col, row, lift)
    local unit = B.Unit()
    local up = (type(B.UpSign) == "function") and B.UpSign() or -1
    local x, cy = B.WorldOf(col, row)
    if x == nil then return nil, nil end
    local top = cy + up * unit * 0.5
    local offset = (tonumber(lift) or 0.05) * unit
    return x, top + up * offset
end
-- 地形源保存的地表顶行（血月筑城用 siege runs）
function B.SurfaceRow(col)
    local src = (type(Terrain) == "table" and type(Terrain.Source) == "table") and Terrain.Source or nil
    if src ~= nil then
        if type(src.SiegeTop) == "function" then
            local ok, row = pcall(src.SiegeTop, col)
            if ok and type(row) == "number" then return row end
        end
        if type(src.Runs) == "function" then
            local ok, runs = pcall(src.Runs, col)
            if ok and type(runs) == "table" and runs[1] ~= nil
                and type(runs[1].startRow) == "number" then
                return runs[1].startRow
            end
        end
    end
    local rows = B.Rows()
    return math.floor(rows * 0.62)
end
-- 单位：一格世界像素（物理层口径：unit = 一格宽）
function B.Unit()
    if type(GridGrid) == "table" and type(GridGrid.cellSize) == "number" then return GridGrid.cellSize end
    if type(Terrain) == "table" and type(Terrain.config) == "table" and type(Terrain.config.Cell) == "number" then
        return Terrain.config.Cell
    end
    return 1
end
-- 在线参战玩家数（至少 1）：与胜负判定同一口径（排除观察者 / 测试假人 / 已退出）
function B.PlayerCount()
    local byTeam, total = B.PlayerStatus()
    total = math.floor(tonumber(total) or 0)
    if total < 1 then return 1 end
    return total
end
-- 人数 × 难度系数综合倍率：人数 N × DifficultyFactors[难度]，夹到 [MinScale, MaxScale]
function B.PlayerDifficultyScale()
    local cfg = B.Config()
    local pc = type(cfg) == "table" and cfg.PlayerScale or nil
    local minS = type(pc) == "table" and tonumber(pc.MinScale) or 0.5
    local maxS = type(pc) == "table" and tonumber(pc.MaxScale) or 25
    local factors = type(pc) == "table" and pc.DifficultyFactors or nil
    local diff = B.DetailString("difficulty", "DefaultDifficulty", "normal")
    local factor = (type(factors) == "table" and tonumber(factors[diff])) or 1
    local scale = B.PlayerCount() * factor
    if minS ~= nil and scale < minS then scale = minS end
    if maxS ~= nil and scale > maxS then scale = maxS end
    return scale
end
-- 难度倍率
function B.DiffMul()
    local cfg = B.Config()
    local diff = B.DetailString("difficulty", "DefaultDifficulty", "normal")
    local table_ = cfg.Difficulty or {}
    return table_[diff] or table_.normal or { hp = 1, dmg = 1, speed = 1, reward = 1, count = 1 }
end
-- 全局怪物倍率（config 的 BM.MobScale；缺项按 1 = 不缩放）
function B.MobScale()
    local cfg = B.Config()
    local s = (type(cfg) == "table" and type(cfg.MobScale) == "table") and cfg.MobScale or nil -- 模式配置里的倍率表
    if s == nil then return { Hp = 1, Dmg = 1 } end
    return { Hp = tonumber(s.Hp) or 1, Dmg = tonumber(s.Dmg) or 1 }
end
-- 目标波次（0 = 无尽）
function B.TargetWaves()
    local w = B.DetailNumber("waves", "DefaultWaves", 10)
    return math.max(0, math.floor(w))
end
-- 血月周期
function B.BloodmoonEvery()
    local v = B.DetailNumber("bloodmoon", "DefaultBloodmoonEvery", 5)
    v = math.floor(v)
    if v < 1 then v = 5 end
    return v
end
-- 血月时钟配置：06:00-18:00 白天备战，18:00-06:00 黑夜；两侧时长由整点跨度与推进速度推导
function B.ClockConfig()
    local cfg = B.Config()
    local c = (type(cfg) == "table" and type(cfg.Clock) == "table") and cfg.Clock or {} -- 时钟参数
    local dayStart = tonumber(c.DayStartHour) or 6
    local dayEnd = tonumber(c.DayEndHour) or 18
    local dayRate = tonumber(c.DayMinutesPerSecond) or 15
    local nightRate = tonumber(c.NightMinutesPerSecond) or 5
    if dayStart < 0 then dayStart = dayStart % 24 end
    if dayEnd < 0 then dayEnd = dayEnd % 24 end
    dayStart = dayStart % 24
    dayEnd = dayEnd % 24
    if dayRate <= 0 then dayRate = 15 end
    if nightRate <= 0 then nightRate = 5 end
    local daySpan = (dayEnd - dayStart) % 24
    if daySpan <= 0 then daySpan = 12 end
    local nightSpan = 24 - daySpan
    return {
        dayStart = dayStart, dayEnd = dayEnd,
        dayMinutesPerSecond = dayRate, nightMinutesPerSecond = nightRate,
        daySeconds = daySpan * 60 / dayRate,
        nightSeconds = nightSpan * 60 / nightRate,
    }
end
-- 备战时长（秒）：严格等于 06:00-18:00 按白天速度走完的时间（默认 48 秒）
function B.PrepSeconds()
    return B.ClockConfig().daySeconds
end
-- 黑夜时长（秒）：严格等于 18:00-06:00 按夜晚速度走完的时间（默认 144 秒）
function B.NightSeconds()
    return B.ClockConfig().nightSeconds
end
-- 白天阵亡等待复活秒数（06:00-18:00 备战阶段，默认 10 秒）
function B.DayRespawnSeconds()
    local cfg = B.Config()
    local r = (type(cfg) == "table" and type(cfg.Respawn) == "table") and cfg.Respawn or {} -- 复活配置
    local sec = tonumber(r.DaySeconds) or 10
    if sec < 1 then sec = 1 end
    return sec
end
function B.Formation()
    return B.DetailString("formation", "DefaultFormation", "coop")
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_core"] = true
return B
