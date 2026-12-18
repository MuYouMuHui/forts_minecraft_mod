-- scripts/mode/bloodmoon/10_starter_base.lua —— 血月筑城：开局随机生成基础基地（含外围墙）与刷怪 X 范围
-- 基地在 PostGenerate 生成期确定性铺设，随地形进存档；位置绑定出生点，风格由世界种子决定。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local GridGrid = Grid.Grid
-- 墙体候选木板（按种子随机选一种）
local WALL_PLANKS = {
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks",
    "acacia_planks", "dark_oak_planks", "cherry_planks",
}
-- 屋顶候选材料（与墙体区分开）
local ROOF_MATERIALS = { "cobblestone", "spruce_planks", "dark_oak_planks", "oak_planks" }
-- 确定性整数哈希：同一世界种子所有端算出同一套基地风格与刷怪列
local function Hash(n)
    n = math.floor(tonumber(n) or 0)
    if n < 0 then n = -n end
    n = n % 2147483647
    n = (n * 1103515245 + 12345) % 2147483648
    n = (n * 1103515245 + 12345) % 2147483648
    return math.floor(n / 65536)
end
-- 天空方向：+1 = 行号增大是向上，-1 = 行号减小是向上
local function UpSign()
    local up = nil
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then up = v end
    end
    if up == nil and type(mcf_api_GetUpSign) == "function" then
        local ok, v = MCF_Invoke(mcf_api_GetUpSign)
        if ok and (v == 1 or v == -1) then up = v end
    end
    if up == nil then up = -1 end
    return up
end
-- 本局世界种子推导出基地随机种子
local function BaseSeed(index)
    local seed = 0
    if type(Terrain) == "table" and type(Terrain.Source) == "table" then
        seed = tonumber(Terrain.Source.seed) or 0
    end
    if type(Grid.Api) == "table" and type(Grid.Api.WorldSerial) == "function" then
        local ok, serial = MCF_Invoke(Grid.Api.WorldSerial)
        if ok and tonumber(serial) ~= nil then seed = seed * 31 + tonumber(serial) end
    end
    return Hash(seed + index * 7919)
end
-- 方块名转 id（缺注册返回 0）
local function IdOf(name)
    if type(Blocks) ~= "table" or type(Blocks.IdOf) ~= "function" then return 0 end
    local ok, id = MCF_Invoke(Blocks.IdOf, name)
    if ok and tonumber(id) ~= nil then return math.floor(tonumber(id)) end
    return 0
end
-- 选一个有效方块 id，缺失时退回兜底材料
local function PickId(name, fallbackName)
    local id = IdOf(name)
    if id <= 0 then id = IdOf(fallbackName or "cobblestone") end
    return id
end
-- 清除一格方块（静默，不掉落）
local function ClearCell(col, row)
    if type(Blocks) ~= "table" or type(Blocks.At) ~= "function"
        or type(Blocks.Remove) ~= "function" then return end
    if GridGrid ~= nil and type(GridGrid.InRange) == "function"
        and not GridGrid.InRange(col, row) then return end
    local at = Blocks.At(col, row)
    if at ~= nil and at ~= 0 then MCF_Invoke(Blocks.Remove, col, row, true) end
end
-- 放置一格方块，返回是否成功
local function PutCell(col, row, id)
    if id == nil or id <= 0 then return false end
    if type(Blocks) ~= "table" or type(Blocks.Place) ~= "function" then return false end
    if GridGrid ~= nil and type(GridGrid.InRange) == "function"
        and not GridGrid.InRange(col, row) then return false end
    local ok, res = MCF_Invoke(Blocks.Place, col, row, id)
    return ok and res == true
end
-- 铺一层水平屋顶/围墙顶
local function RoofRow(floorRow, up, height, colL, colR, roofId)
    local placed = 0
    for c = colL, colR do
        if PutCell(c, floorRow + up * height, roofId) then placed = placed + 1 end
    end
    return placed
end
-- 生成单座基地：内层木屋（门/窗/随机屋顶）+ 外层一圈石质围墙和小院
local function BuildOne(index, centerCol, slot)
    local cols = B.Cols()
    local up = UpSign()
    local seed = BaseSeed(index)
    local cfg = B.Config() or {}
    local sb = cfg.StarterBase or {}
    local yard = math.max(2, math.floor(tonumber(sb.YardOffset) or 3))
    local overhang = math.max(0, math.floor(tonumber(sb.RoofOverhang) or 1))
    local outBonus = math.max(0, math.floor(tonumber(sb.OuterWallHeightBonus) or 1))
    local hPick = Hash(seed + 101)
    local width = ((hPick % 2) == 0) and 9 or 11
    local half = math.floor((width - 1) / 2)
    local outerHalf = half + yard
    if centerCol - outerHalf - overhang < 0 then centerCol = outerHalf + overhang end
    if centerCol + outerHalf + overhang > cols - 1 then centerCol = cols - 1 - outerHalf - overhang end
    if centerCol < outerHalf + overhang then return nil end
    local left = centerCol - half
    local right = centerCol + half
    local floorRow = B.SurfaceRow(centerCol)
    if floorRow == nil then return nil end
    local rows = B.Rows()
    if floorRow < 2 or floorRow > rows - 3 then return nil end
    local wallH = 4 + (Hash(seed + 211) % 2)
    local wallId = PickId(WALL_PLANKS[(Hash(seed + 307) % #WALL_PLANKS) + 1], "cobblestone")
    local roofId = PickId(ROOF_MATERIALS[(Hash(seed + 401) % #ROOF_MATERIALS) + 1], "cobblestone")
    local foundationId = PickId("cobblestone", "dirt")
    local floorId = wallId
    local glassId = IdOf("glass")
    local roofKind = (Hash(seed + 503) % 3) + 1
    local roofTop = wallH + 1
    if roofKind == 2 then roofTop = wallH + 3 elseif roofKind == 3 then roofTop = wallH + 2 end
    local outerLeft = left - yard
    local outerRight = right + yard
    local outerTopH = roofTop + outBonus
    local doorSide = 1
    if slot == 1 and B.Formation() == "versus" then
        doorSide = 1
    elseif slot == 2 and B.Formation() == "versus" then
        doorSide = -1
    else
        doorSide = ((Hash(seed + 601) % 2) == 0) and -1 or 1
    end
    local fpL = math.max(0, outerLeft - overhang)
    local fpR = math.min(cols - 1, outerRight + overhang)
    local clearTop = outerTopH + 2
    for c = fpL, fpR do
        local top = B.SurfaceRow(c)
        if top ~= nil then
            local dh = math.floor((top - floorRow) / up)
            if dh > clearTop then clearTop = dh end
        end
    end
    local placed, cleared = 0, 0
    for c = fpL, fpR do
        local top = B.SurfaceRow(c)
        local dh = 0
        if top ~= nil then dh = math.floor((top - floorRow) / up) end
        for hh = 1, clearTop do
            local r = floorRow + up * hh
            if type(Blocks) == "table" and type(Blocks.At) == "function" then
                local at = Blocks.At(c, r)
                if at ~= nil and at ~= 0 then
                    ClearCell(c, r)
                    cleared = cleared + 1
                end
            end
        end
        if dh < 0 then
            for hh = dh + 1, -1 do
                if PutCell(c, floorRow + up * hh, foundationId) then placed = placed + 1 end
            end
        end
        local floorChoice = foundationId
        if c >= left - 1 and c <= right + 1 then floorChoice = floorId end
        if PutCell(c, floorRow, floorChoice) then placed = placed + 1 end
    end
    for hh = 1, wallH do
        local r = floorRow + up * hh
        local leaveLeft = (doorSide == -1 and hh <= 2)
        local leaveRight = (doorSide == 1 and hh <= 2)
        if not leaveLeft then
            if PutCell(left, r, wallId) then placed = placed + 1 end
        end
        if not leaveRight then
            if PutCell(right, r, wallId) then placed = placed + 1 end
        end
    end
    if glassId > 0 then
        local winCol = (doorSide == 1) and left or right
        for hh = 2, math.min(3, wallH) do
            if PutCell(winCol, floorRow + up * hh, glassId) then placed = placed + 1 end
        end
    end
    if roofKind == 1 then
        placed = placed + RoofRow(floorRow, up, wallH + 1, left - 1, right + 1, roofId)
    elseif roofKind == 2 then
        placed = placed + RoofRow(floorRow, up, wallH + 1, left - 1, right + 1, roofId)
        placed = placed + RoofRow(floorRow, up, wallH + 2, left + 1, right - 1, roofId)
        placed = placed + RoofRow(floorRow, up, wallH + 3, centerCol - 1, centerCol + 1, roofId)
    else
        placed = placed + RoofRow(floorRow, up, wallH + 1, left - 1, right + 1, roofId)
        for c = left - 1, right + 1, 2 do
            if PutCell(c, floorRow + up * (wallH + 2), roofId) then placed = placed + 1 end
        end
    end
    -- 外围墙：左右墙柱 + 顶部封盖，门洞与房屋门同侧（对抗模式朝向地图中央）
    for hh = 1, outerTopH do
        local r = floorRow + up * hh
        if not (doorSide == -1 and hh <= 2) then
            if PutCell(outerLeft, r, foundationId) then placed = placed + 1 end
        end
        if not (doorSide == 1 and hh <= 2) then
            if PutCell(outerRight, r, foundationId) then placed = placed + 1 end
        end
    end
    for c = fpL, fpR do
        if PutCell(c, floorRow + up * outerTopH, foundationId) then placed = placed + 1 end
    end
    return {
        slot = slot, col = centerCol, floorRow = floorRow, left = left, right = right,
        outerLeft = outerLeft, outerRight = outerRight, outerTop = outerTopH, roofTop = roofTop,
        width = width, wallHeight = wallH, roof = roofKind, doorSide = doorSide, yard = yard,
        seed = seed, placed = placed, cleared = cleared,
    }
end
-- 开局生成基地列表（合作 1 座居中，对抗左右各 1 座）
function B.BuildStarterBases(st)
    if st == nil then return 0 end
    local cols = B.Cols()
    local centers = {}
    if B.Formation() == "versus" then
        centers = { math.floor(cols * 0.25), math.floor(cols * 0.75) }
    else
        centers = { math.floor(cols * 0.5) }
    end
    local bases = {}
    for i = 1, #centers do
        local base = BuildOne(i, centers[i], i)
        if base ~= nil then bases[#bases + 1] = base end
    end
    st.bases = bases
    B.Log("starter bases=" .. tostring(#bases))
    return #bases
end
-- 按当前基地布局与编成划定怪物刷新的 X 范围（合作左右两侧，对抗中间）
function B.BuildSpawnRanges(st)
    if st == nil then return 0 end
    local cols = B.Cols()
    local cfg = B.Config() or {}
    local dir = cfg.Director or {}
    local sb = cfg.StarterBase or {}
    local edge = math.max(2, math.floor(tonumber(dir.SpawnEdgeMargin) or 14))
    local gap = math.max(1, math.floor(tonumber(sb.SpawnRangeGap) or 8))
    local bases = type(st.bases) == "table" and st.bases or {}
    local ranges = {}
    local function AddRange(a, b)
        a = math.max(1, math.floor(tonumber(a) or 0))
        b = math.min(cols - 2, math.floor(tonumber(b) or 0))
        if b >= a then ranges[#ranges + 1] = { minCol = a, maxCol = b } end
    end
    if B.Formation() == "versus" and #bases >= 2 then
        local leftBase, rightBase = nil, nil
        for i = 1, #bases do
            local b = bases[i]
            if type(b) == "table" then
                local bc = tonumber(b.col) or 0
                if leftBase == nil or bc < (tonumber(leftBase.col) or 0) then
                    rightBase = leftBase
                    leftBase = b
                elseif rightBase == nil or bc < (tonumber(rightBase.col) or 0) then
                    rightBase = b
                end
            end
        end
        if leftBase ~= nil and rightBase ~= nil then
            local lr = tonumber(leftBase.outerRight) or tonumber(leftBase.right) or 0
            local rl = tonumber(rightBase.outerLeft) or tonumber(rightBase.left) or 0
            AddRange(lr + gap, rl - gap)
        end
    elseif #bases >= 1 then
        local b = bases[1]
        local ol = tonumber(b.outerLeft) or tonumber(b.left) or 0
        local orr = tonumber(b.outerRight) or tonumber(b.right) or 0
        AddRange(edge, ol - gap)
        AddRange(orr + gap, cols - 1 - edge)
    end
    if #ranges == 0 then
        if B.Formation() == "versus" then
            AddRange(math.floor(cols * 0.35), math.ceil(cols * 0.65))
        else
            AddRange(edge, math.floor(cols * 0.35))
            AddRange(math.ceil(cols * 0.65), cols - 1 - edge)
        end
    end
    st.spawnRanges = ranges
    local vents = {}
    for i = 1, #ranges do
        local a = tonumber(ranges[i].minCol) or 1
        local b = tonumber(ranges[i].maxCol) or a
        local mid = math.floor((a + b) / 2)
        vents[#vents + 1] = { col = mid, row = B.SurfaceRow(mid) }
    end
    st.vents = vents
    B.Log("spawn ranges=" .. tostring(#ranges))
    return #ranges
end
-- 为第 seq 只怪在刷怪 X 范围内取一个确定性的刷新点
function B.SpawnVentFor(seq)
    local st = B.Shared(false)
    seq = math.floor(tonumber(seq) or 1)
    if seq < 1 then seq = 1 end
    if st ~= nil and type(st.spawnRanges) == "table" and #st.spawnRanges > 0 then
        local ranges = st.spawnRanges
        local zone = ranges[((seq - 1) % #ranges) + 1]
        if type(zone) == "table" then
            local minCol = tonumber(zone.minCol) or 1
            local maxCol = tonumber(zone.maxCol) or minCol
            if maxCol < minCol then maxCol = minCol end
            local span = maxCol - minCol + 1
            local col = minCol + (Hash(seq * 97 + 13) % span)
            local cols = B.Cols()
            if col < 1 then col = 1 end
            if col > cols - 2 then col = cols - 2 end
            return { col = col, row = B.SurfaceRow(col) }
        end
    end
    local vents = (st ~= nil and type(st.vents) == "table") and st.vents or {}
    if #vents > 0 then return vents[1 + ((seq - 1) % #vents)] end
    return { col = 5, row = B.SurfaceRow(5) }
end
-- 按队伍/编成查对应基地
function B.BaseFor(teamId)
    local st = B.Shared(false)
    if st == nil or type(st.bases) ~= "table" then return nil end
    local slot = 1
    if B.Formation() == "versus" then
        slot = ((tonumber(teamId) or 0) % 2 == 0) and 1 or 2
    end
    for i = 1, #st.bases do
        local base = st.bases[i]
        if type(base) == "table" and tonumber(base.slot) == slot then return base end
    end
    return nil
end
-- 基地内的出生点坐标：站在基地统一地板面上方 0.7 格
function B.StarterSpawnPoint(base, col)
    if type(base) ~= "table" then return nil end
    local floorRow = tonumber(base.floorRow)
    if floorRow == nil then return nil end
    col = math.floor(tonumber(col) or tonumber(base.col) or 0)
    local left = tonumber(base.left) or col
    local right = tonumber(base.right) or col
    if col < left + 1 then col = left + 1 end
    if col > right - 1 then col = right - 1 end
    local up = UpSign()
    local x = nil
    if type(B.WorldOf) == "function" then
        local wx = B.WorldOf(col, floorRow)
        x = wx
    end
    if x == nil then return nil end
    local unit = 32
    local originY = 0
    if GridGrid ~= nil then
        unit = tonumber(GridGrid.cellSize) or 32
        originY = tonumber(GridGrid.originY) or 0
    end
    local topY = (up > 0) and (originY + (floorRow + 1) * unit) or (originY + floorRow * unit)
    return x, topY + up * unit * 0.7
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_starter_base"] = true
return B