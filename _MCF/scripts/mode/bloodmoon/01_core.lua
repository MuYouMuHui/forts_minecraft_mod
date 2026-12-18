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
    if type(Log) == "function" then
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        MCF_Invoke(Log, "[MCF.Bloodmoon] " .. table.concat(parts, " "))
    end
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
    if type(Grid.Api) == "table" and type(Grid.Api.GetBlockAt) == "function" then
        local ok, res = MCF_Invoke(Grid.Api.GetBlockAt, col, row)
        if ok and type(res) == "table" and res.ok then return tostring(res.data or "") end
    end
    return ""
end
function B.IsSolid(col, row)
    local name = B.BlockNameAt(col, row)
    return name ~= "" and name ~= "air"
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

-- 难度倍率
function B.DiffMul()
    local cfg = B.Config()
    local diff = B.DetailString("difficulty", "DefaultDifficulty", "normal")
    local table_ = cfg.Difficulty or {}
    return table_[diff] or table_.normal or { hp = 1, dmg = 1, speed = 1, reward = 1, count = 1 }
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
-- 备战时长（秒）
function B.PrepSeconds()
    local v = B.DetailNumber("prep", "DefaultPrepSeconds", 180)
    if v < 30 then v = 30 end
    return v
end
function B.Formation()
    return B.DetailString("formation", "DefaultFormation", "coop")
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_core"] = true
return B