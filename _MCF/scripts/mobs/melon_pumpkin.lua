-- scripts/mobs/melon_pumpkin.lua —— 南瓜与西瓜：草地自然生成、蔓延生长与共享方块同步
MCFMelonPumpkin = MCFMelonPumpkin or {}
-- MCFMelonPumpkin 模块导出表
local MP = MCFMelonPumpkin
-- 配置缺失时使用的南瓜/西瓜自然刷新默认参数
local DEFAULT_CFG = {
    kinds = { { block = "pumpkin", weight = 1.0 }, { block = "melon", weight = 1.0 } },
    initial = 6,
    cap = 24,
    minGapCells = 6,
    edgeMargin = 8,
    spread = { waveFrames = 250, probesPerWave = 24, chance = 0.28 },
    grow = { waveFrames = 600, maxFruitsChecked = 32, chance = 0.3, neighbourOffsets = { -1, 1 } },
}
-- 读取铁傀儡数值配置表，缺省回落默认表
local function Cfg()
    if type(MCFMelonPumpkinConfig) == "table" then return MCFMelonPumpkinConfig end
    return DEFAULT_CFG
end
-- 把数值安全转成有限数，非法返回默认值
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 写一行 ASCII 日志到日志文件
local function LogLine(text)
    local msg = "[MCF.MelonPatch] " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, msg)
    end
end
-- 判断方块 id 是否为可自然生长的草方块
local function GrassAt(id)
    if type(Blocks) ~= "table" then return false end
    if type(Blocks.IsGrassType) == "function" then
        local ok, yes = pcall(Blocks.IsGrassType, id)
        if ok and yes ~= nil then return yes == true end
    end
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    return type(def) == "table" and (def.grass == true or def.name == "grass")
end
-- 判断方块 id 是否为南瓜或西瓜，并返回对应名字
local function IsWildBlock(id)
    local name = nil
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    if type(def) == "table" then name = def.name end
    return name == "pumpkin" or name == "melon", name
end
-- 读取共同天空方向的行步进符号
local function SkyUp()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = pcall(mcf_api_GetUpSign)
        if ok and tonumber(sign) == 1 then return 1 end
        if ok and tonumber(sign) == -1 then return -1 end
    end
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" and tonumber(Terrain.Sample.skyStep) == 1 then
        return 1
    end
    return -1
end
-- 沿天空方向扫描指定列最上方实心方块的位置与类型
local function SurfaceColumn(col, rows)
    local sky = SkyUp()
    if sky < 0 then
        for r = 0, rows - 1 do
            if Blocks.IsSolid(col, r) then
                return r, Blocks.At(col, r)
            end
        end
    else
        for r = rows - 1, 0, -1 do
            if Blocks.IsSolid(col, r) then
                return r, Blocks.At(col, r)
            end
        end
    end
    return nil, 0
end
-- 判断目标位置附近是否已有其它瓜方块，避免挤在一起
local function NearOtherWild(col, row, wildCells, minGap)
    for key, pos in pairs(wildCells) do
        if math.abs(pos[1] - col) <= minGap and math.abs(pos[2] - row) <= minGap + 2 then
            return true
        end
    end
    return false
end
-- 扫描全图地表已有的南瓜和西瓜
local function CollectWildInRange(cols, rows)
    local out, list = {}, {}
    for col = 0, cols - 1 do
        local sRow, id = SurfaceColumn(col, rows)
        if sRow ~= nil then
            local wild, name = IsWildBlock(id)
            if wild then
                out[tostring(col) .. "," .. tostring(sRow)] = { col, sRow, name }
                list[#list + 1] = { col = col, row = sRow, name = name }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.col ~= b.col then return a.col < b.col end
        return a.row < b.row
    end)
    return out, list
end
-- 按配置权重从共享随机值中选出要生成的瓜种类
local function PickKind(roll)
    local kinds = Cfg().kinds
    local total = 0
    for i = 1, #kinds do total = total + math.max(0, Num(kinds[i].weight, 1)) end
    if total <= 0 then return "pumpkin" end
    local r = Num(roll, 0.5) * total
    for i = 1, #kinds do
        r = r - math.max(0, Num(kinds[i].weight, 1))
        if r <= 0 then return kinds[i].block end
    end
    return kinds[#kinds].block
end
-- 通过框架确定性批量接口放置瓜方块并同步记录
local function PlaceBatch(cells)
    if #cells == 0 then return 0 end
    if type(mcf_blocks_set_dim) == "function" then
        local res = mcf_blocks_set_dim(0, cells)
        if type(res) == "table" then return tonumber(res[1] or res.placed) or 0 end
    end
    return 0
end
-- 检查当前帧是否满足瓜方块自然刷新的环境与依赖条件
local function CheckDimension()
    local modeId = (type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function") and Grid.Mode.Current() or "survival"
    if modeId == "bedwars" then return false end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or Grid.Grid.ready ~= true then return false end
    if type(Blocks) ~= "table" or type(Blocks.WithViewDim) ~= "function" then return false end
    if type(MCFRandPool) ~= "table" or type(MCFRandPool.Take) ~= "function" then return false end
    return true
end
-- 物理帧入口：按共享随机池在全端同步推进瓜方块的生成与蔓延
function MP.Update(frame)
    if not CheckDimension() then return end
    local f = math.floor(Num(frame, 0))
    if type(data) ~= "table" then return end
    local st = data.mcfMelonPatch
    if type(st) ~= "table" then
        st = { seeded = false, nextWave = 0, nextGrow = 600 }
        data.mcfMelonPatch = st
    end
    local c = Cfg()
    local sp = (type(c.spread) == "table") and c.spread or DEFAULT_CFG.spread
    local gr = (type(c.grow) == "table") and c.grow or DEFAULT_CFG.grow
    local bmMul = 1
    local modeNow = (type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function") and Grid.Mode.Current() or "survival"
    if tostring(modeNow) == "bloodmoon" then bmMul = 2 end
    local waveFrames = math.max(25, math.floor(Num(sp.waveFrames, 250))) * bmMul
    local growFrames = math.max(50, math.floor(Num(gr.waveFrames, 600))) * bmMul
    if f >= (tonumber(st.nextWave) or 0) then
        st.nextWave = f + waveFrames
        local cols = math.floor(tonumber(Grid.Grid.columns) or 0)
        local rows = math.floor(tonumber(Grid.Grid.rows) or 0)
        local margin = math.floor(Num(c.edgeMargin, 8))
        local probes = math.max(1, math.floor(Num(sp.probesPerWave, 24)))
        local chance = Num(sp.chance, 0.28)
        local minGap = math.floor(Num(c.minGapCells, 6))
        local initial = math.floor(Num(c.initial, 6))
        local cap = math.floor(Num(c.cap, 24))
        local isSeed = st.seeded ~= true
        local probeCols, probeRolls, kindRolls = {}, {}, {}
        local drawCount = isSeed and (initial * 4) or probes
        for i = 1, drawCount do
            probeCols[i] = MCFRandPool.TakeInt(margin, math.max(margin, cols - 1 - margin))
            probeRolls[i] = MCFRandPool.Take()
            kindRolls[i] = MCFRandPool.Take()
        end
-- 执行一轮扫描并按条件筛选落点
        local function RunSpawn()
            local wildMap, wildList = CollectWildInRange(cols, rows)
            local want = isSeed and initial or math.min(probes, cap - #wildList)
            local cells = {}
            for i = 1, drawCount do
                if want <= 0 or #wildList + #cells >= cap then break end
                local col = probeCols[i]
                if col >= margin and col < cols - margin then
                    local sRow, sId = SurfaceColumn(col, rows)
                    if sRow ~= nil and GrassAt(sId) then
                        local airRow = sRow + SkyUp()
                        local aboveOk = Grid.Grid.InRange(col, airRow) and Blocks.At(col, airRow) == 0
                        if aboveOk and not NearOtherWild(col, sRow, wildMap, minGap) then
                            if isSeed or probeRolls[i] < chance then
                                local blockName = PickKind(kindRolls[i])
                                local id = Blocks.IdOf(blockName)
                                if id > 0 then
                                    cells[#cells + 1] = { col, airRow, id }
                                    wildMap[tostring(col) .. "," .. tostring(airRow)] = { col, airRow, blockName }
                                    want = want - 1
                                end
                            end
                        end
                    end
                end
            end
            local placed = PlaceBatch(cells)
            st.seeded = true
            LogLine(string.format("patch wave f=%d found=%d placed=%d", f, #wildList, placed))
        end
        local ok, err = pcall(Blocks.WithViewDim, 0, RunSpawn)
        if not ok then LogLine("spawn wave err=" .. tostring(err)) end
    end
    if f >= (tonumber(st.nextGrow) or 0) then
        st.nextGrow = f + growFrames
        local cols = math.floor(tonumber(Grid.Grid.columns) or 0)
        local rows = math.floor(tonumber(Grid.Grid.rows) or 0)
        local maxCheck = math.max(1, math.floor(Num(gr.maxFruitsChecked, 32)))
        local chance = Num(gr.chance, 0.3)
        local offsets = (type(gr.neighbourOffsets) == "table") and gr.neighbourOffsets or { -1, 1 }
        local startIdx = MCFRandPool.TakeInt(0, math.max(0, cols * 3 - 1))
        local offRolls, growRolls = {}, {}
        for i = 1, maxCheck do
            offRolls[i] = MCFRandPool.TakeInt(1, math.max(1, #offsets))
            growRolls[i] = MCFRandPool.Take()
        end
-- 执行一轮扫描并按条件筛选落点
        local function RunGrow()
            local wildMap, wildList = CollectWildInRange(cols, rows)
            if #wildList == 0 then return end
            local cells = {}
            for i = 1, maxCheck do
                local entry = wildList[((startIdx + i - 1) % #wildList) + 1]
                if entry ~= nil and #cells < 4 then
                    local off = offsets[offRolls[i]]
                    local ncol = entry.col + off
                    if ncol >= 0 and ncol < cols and growRolls[i] < chance then
                        local sRow, sId = SurfaceColumn(ncol, rows)
                        if sRow ~= nil and GrassAt(sId) then
                            local airRow = sRow + SkyUp()
                            if Grid.Grid.InRange(ncol, airRow) and Blocks.At(ncol, airRow) == 0 then
                                local key = tostring(ncol) .. "," .. tostring(airRow)
                                if wildMap[key] == nil then
                                    local id = Blocks.IdOf(entry.name)
                                    if id > 0 then
                                        cells[#cells + 1] = { ncol, airRow, id }
                                        wildMap[key] = { ncol, airRow, entry.name }
                                    end
                                end
                            end
                        end
                    end
                end
            end
            local placed = PlaceBatch(cells)
            if placed > 0 then LogLine("fruit spread placed=" .. tostring(placed)) end
        end
        local ok, err = pcall(Blocks.WithViewDim, 0, RunGrow)
        if not ok then LogLine("grow wave err=" .. tostring(err)) end
    end
end
