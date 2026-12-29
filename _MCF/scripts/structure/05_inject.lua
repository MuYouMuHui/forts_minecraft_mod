-- structure/05_inject.lua —— 维度生成收尾：把该维度声明的结构按确定性落点写进地形
-- 生成期只写本机方块表（broadcast = false），结构随整张地形一起进存档；
-- 落点由 (col, 盐) 噪声决定，同一维度各端铺出同一份结构。
local Util = Grid.Utils
local function Log(text)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then Util.LogBoth(text) end
end
-- 进度槽与 dim/generate.lua 共用 data.mcfGen.dims[k]，幂等标记 structDone 写在这里
local function SlotOf(dim)
    if type(data) ~= "table" then return nil end
    local root = data.mcfGen
    if type(root) ~= "table" then
        root = { dims = {} }
        data.mcfGen = root
    end
    if type(root.dims) ~= "table" then root.dims = {} end
    local key = tostring(dim)
    local slot = root.dims[key]
    if type(slot) ~= "table" then
        slot = {}
        root.dims[key] = slot
    end
    return slot
end
-- 天空在哪一头：与 dim/generate.lua 的 SkyStep 同一约定
local function SkySign()
    local v = 0
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        v = tonumber(Terrain.Sample.skyStep) or 0
    end
    return (v == 1) and 1 or -1
end
-- 该列天空侧方向的第一个实心格；整列空则返回 nil
-- skyStep > 0 = 行号大的那头是天空，故 skyStep > 0 必须从 rows-1 往 0 扫
local function SkyFirstSolid(col, rows, sign)
    local row
    if sign > 0 then
        for row = rows - 1, 0, -1 do
            if Blocks.IsSolid(col, row) then return row end
        end
    else
        for row = 0, rows - 1 do
            if Blocks.IsSolid(col, row) then return row end
        end
    end
    return nil
end
-- 落点行：surface / air 贴实心格朝天空的那一侧，ceiling 贴天花板朝地心的那一侧
local function BaseRowOf(def, col, rows, sign, index)
    if def.atCenter == true and index ~= nil and type(Dim) == "table"
        and type(Dim.Gen) == "table" and type(Dim.Gen.SurfaceRows) == "table" then
        local cache = Dim.Gen.SurfaceRows[tostring(index)]
        local terrainRow = type(cache) == "table" and tonumber(cache[col]) or nil
        if terrainRow ~= nil then
            if def.on == "ceiling" then return terrainRow - sign end
            return terrainRow + sign
        end
    end
    local anchor = SkyFirstSolid(col, rows, sign)
    if anchor == nil then return nil end
-- 需求3：天花板那一行是"硬顶"（下界是基岩盖），结构必须落在它内侧一格，
-- 不能压在硬顶上，更不能穿出去 —— 基岩盖被萤石顶掉就是这里算错的后果。
    if def.on == "ceiling" then return anchor - sign end
    return anchor + sign
end
-- 结构生长方向：地表结构朝天空长；贴顶结构要朝地心长（垂下来），否则
-- Stamp.Expand 会让第一行顶穿硬顶。dir 的约定是"天空方向"，所以取反即可。
local function DirOf(def, sign)
    if def.on == "ceiling" then return -sign end
    return sign
end
-- 结构群系白名单：def.biomes 写了就只在这些群系里落点。
-- 没写 / 维度没有群系表时照旧全维度生效。
local function BiomeAllowed(def, terrain, col, cols)
    local list = def.biomes
    if type(list) ~= "table" or #list == 0 then return true end
    if type(terrain) ~= "table" or type(Dim) ~= "table"
        or type(Dim.Gen) ~= "table" or type(Dim.Gen.BiomeAt) ~= "function" then
        return true
    end
    local biome = Dim.Gen.BiomeAt(terrain, col, cols)
    local key = (type(biome) == "table") and biome.key or nil
    if type(key) ~= "string" then return false end
    local i
    for i = 1, #list do
        if list[i] == key then return true end
    end
    return false
end
-- 把该维度声明的结构注入地形；返回 { placed = 写入格数, structures = 注入结构数 }
function Structure.InjectDim(dim)
    local index = math.floor(tonumber(dim) or 0)
    if index <= 0 then return { placed = 0, structures = 0 } end
    local slot = SlotOf(index)
    if slot == nil then return { placed = 0, structures = 0 } end
    if slot.structDone == true then return { placed = 0, structures = 0, skipped = true } end
    local GridGrid = Grid.Grid
    local rows = math.floor(tonumber(GridGrid.rows) or 0)
    local cols = math.floor(tonumber(GridGrid.columns) or 0)
    local keys = Structure.ForDim(index)
-- 群系白名单要用到地形声明里的 biomes 表（与地表铺方块同一份数据）
    local dimDef = nil
    if type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
        dimDef = Dim.DefByIndex(index)
    end
    local terrain = (type(dimDef) == "table") and dimDef.terrain or nil
-- 该维度确实没有结构：直接置位，避免每局空转
    if #keys == 0 then
        slot.structDone = true
        return { placed = 0, structures = 0 }
    end
-- 依赖缺失（网格未就绪）不置位，留待下一次调用重试
    if rows < 1 or cols < 1 then return { placed = 0, structures = 0 } end
    local noise = Dim.Gen.Noise01
    if type(noise) ~= "function" then return { placed = 0, structures = 0 } end
    local sign = SkySign()
    local placed, structures = 0, 0
-- 中轴结构（atCenter）只在正中间列落一次，并保留中轴带避免被随机结构压掉
    local centerCol = math.floor((cols - 1) / 2)
    local reserved = {}
    local i
    for i = 1, #keys do
        local def = Structure.Def(keys[i])
        if type(def) == "table" and def.atCenter == true then
            local maxW = 1
            local vi
            for vi = 1, #def.variants do
                local w = tonumber(def.variants[vi].width) or 1
                if w > maxW then maxW = w end
            end
            local half = math.floor(maxW / 2) + 2
            reserved[#reserved + 1] = { centerCol - half, centerCol + half }
        end
    end
    local function InReserved(col)
        local ri
        for ri = 1, #reserved do
            if col >= reserved[ri][1] and col <= reserved[ri][2] then return true end
        end
        return false
    end
    Blocks.EnsureDim(index)
-- 视图切换由本函数自理，结束后 Blocks.viewDim 回到调用前的维度
    Blocks.WithViewDim(index, function()
        local lastCol = {}
        local i
        for i = 1, #keys do
            local key = keys[i]
            local def = Structure.Def(key)
            if type(def) == "table" then
                local centerOnly = def.atCenter == true
                local chance = tonumber(def.chance) or 0
                local salt = tonumber(def.salt)
                local col
                for col = 0, cols - 1 do
                    local allowedCol = (centerOnly and col == centerCol)
                        or ((not centerOnly) and not InReserved(col))
                    if allowedCol and BiomeAllowed(def, terrain, col, cols)
                        and (centerOnly or noise(col, 9001, salt) < chance) then
                        local baseRow = BaseRowOf(def, col, rows, sign, index)
                        if baseRow ~= nil and GridGrid.InRange(col, baseRow)
                            and Structure.Place.AllowedAt(def, col, baseRow, lastCol[key]) then
                            lastCol[key] = col
-- dir 传 DirOf：贴顶结构朝地心垂下来，否则第一行会顶穿硬顶（下界基岩盖）
                            local res = Structure.Place.Stamp(def, col, baseRow, DirOf(def, sign), false)
                            local n = type(res) == "table" and tonumber(res.placed) or 0
                            if n > 0 then
                                placed = placed + n
                                structures = structures + 1
                            end
                        end
                    end
                end
            end
        end
    end)
    slot.structDone = true
    Log("[MCF.Struct] dim=" .. index .. " injected=" .. structures .. " cells=" .. placed)
    return { placed = placed, structures = structures }
end