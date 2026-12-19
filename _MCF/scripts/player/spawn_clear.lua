-- 玩家出生落点清理：只有出生点附近存在岩浆时，才把这一小片方块直接清掉，
-- 避免人物直接生成在岩浆池内；没有岩浆时不动任何方块（不会拆到基地建筑）。
Grid.SpawnClear = {}
local S = Grid.SpawnClear
S.HALF_WIDTH = 3  -- 水平半径（格），连同中心共 7 列：覆盖主世界岩浆 3 格水平蔓延
S.HEIGHT = 4  -- 从脚所在格往天空方向清几格：覆盖 1.75 格身高再留一格余量
local function CellDef(col, row)
    if type(Blocks) ~= "table" or type(Blocks.byId) ~= "table" then return nil end
    local id = Blocks.At(col, row)
    if id == nil or id == 0 then return nil end
    return Blocks.byId[id]
end
function S.Apply(x, y, dim)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or type(Blocks) ~= "table" then return 0 end
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil or x ~= x or y ~= y then return 0 end
    dim = math.floor(tonumber(dim) or 0)
    local skyStep = -1
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then skyStep = v end
    end
    local wasBlind = nil
    if type(Blocks.SetPredictBlind) == "function" then wasBlind = Blocks.SetPredictBlind(true) end
    if type(Grid.Actions) ~= "table" then Grid.Actions = {} end
    local wasShared = Grid.Actions.shared
    Grid.Actions.shared = true
    local ok, removed = pcall(function()
        if type(Blocks.WithViewDim) ~= "function" then return 0 end
        return Blocks.WithViewDim(dim, function()
            local col, row = Grid.Grid.CellFromWorld(x, y)
            if col == nil or row == nil then return 0 end
            local rows = {}
            local hasLava = false
            for k = 0, S.HEIGHT - 1 do
                local r = row + skyStep * k
                rows[#rows + 1] = r
                for dc = -S.HALF_WIDTH, S.HALF_WIDTH do
                    local c = col + dc
                    if Grid.Grid.InRange(c, r) then
                        local def = CellDef(c, r)
                        if def ~= nil and def.liquid == "lava" then hasLava = true end
                    end
                end
            end
            if not hasLava then return 0 end
            local count = 0
            -- 固定先逐行、再列递增的顺序，保证各端 Blocks.Remove 写入共同改动表的次序一致。
            for k = 1, #rows do
                local r = rows[k]
                for dc = -S.HALF_WIDTH, S.HALF_WIDTH do
                    local c = col + dc
                    if Grid.Grid.InRange(c, r) then
                        local def = CellDef(c, r)
                        if def ~= nil and def.name ~= "bedrock" then
                            if Blocks.Remove(c, r, true, "spawn_clear") then count = count + 1 end
                        end
                    end
                end
            end
            return count
        end)
    end)
    if type(Grid.Actions) == "table" then Grid.Actions.shared = wasShared end
    if type(Blocks.SetPredictBlind) == "function" then Blocks.SetPredictBlind(wasBlind == true) end
    if not ok then
        if type(Grid.Utils) == "table" and type(Grid.Utils.ErrorRate) == "function" then
            Grid.Utils.ErrorRate("spawnclear", "spawn clear failed: " .. tostring(removed))
        end
        return 0
    end
    return tonumber(removed) or 0
end
function S.OnSpawn(x, y, dim)
    return S.Apply(x, y, dim or 0)
end
