--  biome/registry.lua —— 群系注册表
--  一个群系 = 一套方块（草皮 / 树苗 / 原木 / 树叶）+ 生成参数。
--  默认只有橡树一个，以后加群系只要再写一个 biome/xxx.lua 里调 Biome.Register。
--  注册时机：模块 Load 里先把方块注册给框架（框架分配 id），
--  拿到 id 再写回这里，之后地形铺草皮、种树都用这些 id。
MCFBiomes = MCFBiomes or {}
local B = {}
MCFBiomes.Biome = B
B.defs = {}  -- id -> def
B.order = {}  -- 注册顺序（划分群系/权重用）
B.byId = {}  -- 同 defs
-- spec 字段：
function B.Register(spec)
    if type(spec) ~= "table" then return false end
    local id = spec.id
    if type(id) ~= "string" or id == "" then return false end
    if B.defs[id] ~= nil then return true end
    local def = {
        id = id,
        name = spec.name or id,
        weight = tonumber(spec.weight) or 1,
        regionMin = tonumber(spec.regionMin) or 10,
        regionMax = tonumber(spec.regionMax) or 24,
        grassSpec = spec.grass,
        saplingSpec = spec.sapling,
        logSpec = spec.log,
        leavesSpec = spec.leaves,
        saplingMax = tonumber(spec.saplingMax) or 48,
        saplingChance = tonumber(spec.saplingChance) or 0.06,
        saplingRespawnSeconds = tonumber(spec.saplingRespawnSeconds) or 20,
        growMin = tonumber(spec.growMin) or 25,
        growMax = tonumber(spec.growMax) or 70,
        treeMinHeight = tonumber(spec.treeMinHeight) or 4,
        treeMaxHeight = tonumber(spec.treeMaxHeight) or 6,
-- 树形配置：整张表原样带过去，由 script.lua 读取（缺字段用默认值）
        trunk = spec.trunk,
        canopy = spec.canopy,
        grassId = 0,
        saplingId = 0,
        logId = 0,
        leavesId = 0,
    }
    B.defs[id] = def
    B.byId[id] = def
    B.order[#B.order + 1] = def
    return true
end
function B.Get(id)
    return B.defs[id]
end
function B.Count()
    return #B.order
end
function B.All()
    return B.order
end
-- 按名字找群系（草皮方块名 -> 群系）
function B.ByGrassId(blockType)
    for _, def in ipairs(B.order) do
        if def.grassId == blockType then return def end
    end
    return nil
end
--  方块注册：把所有群系的四种方块摊平成一张数组交给框架
--  数组顺序必须固定（grass, sapling, log, leaves 依次），
--  框架按同样顺序回一组 id，这里再按顺序写回去。
local BLOCK_SLOTS = { "grassSpec", "saplingSpec", "logSpec", "leavesSpec" }
local BLOCK_ID_KEYS = { "grassId", "saplingId", "logId", "leavesId" }
function B.BlockSpecs()
    local specs = {}
    for _, def in ipairs(B.order) do
        for i = 1, #BLOCK_SLOTS do
            local blockSpec = def[BLOCK_SLOTS[i]]
            if type(blockSpec) == "table" then
                specs[#specs + 1] = blockSpec
            end
        end
    end
    return specs
end
function B.AssignIds(ids)
    if type(ids) ~= "table" then return 0 end
    local index = 0
    local assigned = 0
    for _, def in ipairs(B.order) do
        for i = 1, #BLOCK_SLOTS do
            if type(def[BLOCK_SLOTS[i]]) == "table" then
                index = index + 1
                local id = tonumber(ids[index]) or 0
--  只写非 0 的 id：重注册时同名方块会被框架拒绝（回 0），
--  那时必须保留上一轮已经拿到的 id，否则整张注册表会被抹成 0，
--  IsReady 永远为假、草皮表永远拿不到（表现就是加载界面卡死）。
                if id ~= 0 then
                    def[BLOCK_ID_KEYS[i]] = id
                    assigned = assigned + 1
                end
            end
        end
    end
    return assigned
end
-- 群系是否已经拿到全部方块 id
function B.IsReady()
    for _, def in ipairs(B.order) do
        if def.grassId == 0 or def.logId == 0 or def.leavesId == 0 then
            return false
        end
    end
    return #B.order > 0
end
