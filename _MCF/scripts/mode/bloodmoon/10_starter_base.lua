-- scripts/mode/bloodmoon/10_starter_base.lua —— 血月筑城：坡顶工坊营地、石围墙、梯子与自然结构禁建区
-- 工坊外墙外留 WallGap 格院子，两侧立 stone 石墙；内壁贴梯子供玩家翻墙进出。
-- 全部在生成期确定性铺设；禁建区与 BuildOne 共用同一套列公式，供自然结构提前避让。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local GridGrid = Grid.Grid
-- 天空方向：+1 = 行号增大是向上，-1 = 行号减小是向上
local function UpSign()
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return v end
    end
    return -1
end
-- 方块名转 id（缺注册返回 0）
local function IdOf(name)
    if type(Blocks) ~= "table" or type(Blocks.IdOf) ~= "function" then return 0 end
    local ok, id = MCF_Invoke(Blocks.IdOf, name)
    if ok and tonumber(id) ~= nil then return math.floor(tonumber(id)) end
    return 0
end
-- 取有效方块 id，缺失时退回兜底材料
local function PickId(name, fallbackName)
    local id = IdOf(name)
    if id <= 0 then id = IdOf(fallbackName or "stone") end
    return id
end
-- 配置数值：缺项 / 非法值退回默认
local function CfgNum(tbl, key, fallback)
    local v = type(tbl) == "table" and tonumber(tbl[key]) or nil
    if v == nil or v ~= v then return fallback end
    return v
end
-- 配置整数：四舍五入并夹到 [lo, hi]
local function CfgInt(tbl, key, fallback, lo, hi)
    local v = math.floor(CfgNum(tbl, key, fallback) + 0.5)
    if v < lo then v = lo end
    if v > hi then v = hi end
    return v
end
-- 配置开关：没写用默认；只有明确写 false / 0 才算关
local function CfgBool(tbl, key, fallback)
    local v = type(tbl) == "table" and tbl[key] or nil
    if v == nil then return fallback end
    if v == false or v == 0 then return false end
    return true
end
-- 基地几何：BuildOne 与 KeepOutRanges 的唯一公式来源（不含随机数）
local function BaseLayout(cols)
    local sb = B.Config().StarterBase or {}
    local width = CfgInt(sb, "HouseWidth", 9, 7, 15)
    local half = math.floor(width / 2)
    local gap = CfgInt(sb, "WallGap", 6, 1, 20)
    local thick = CfgInt(sb, "WallThickness", 2, 1, 6)
    local edge = CfgInt(sb, "EdgeMargin", 3, 0, 16)
    local both = CfgBool(sb, "WallBothSides", true)
    local span = half + gap + thick
    local centers
    if B.Formation() == "versus" then
        centers = { edge + span, cols - 1 - edge - span }
    else
        centers = { math.floor(cols / 2) }
    end
    local out = {}
    for i = 1, #centers do
        local center = centers[i]
        local left, right = center - half, center + half
        local innerLeft = left - gap - 1
        local innerRight = right + gap + 1
        local wallL, wallR = innerLeft - thick + 1, innerRight + thick - 1
        local buildL = (B.Formation() ~= "versus") or both or (i == 2)
        local buildR = (B.Formation() ~= "versus") or both or (i == 1)
        local lo = buildL and wallL or left
        local hi = buildR and wallR or right
        out[#out + 1] = {
            slot = i, col = center, left = left, right = right, half = half,
            innerLeft = innerLeft, innerRight = innerRight,
            wallL = wallL, wallR = wallR, buildL = buildL, buildR = buildR,
            outerLeft = lo, outerRight = hi, span = span,
        }
    end
    return out, thick, gap
end
B.BaseLayout = BaseLayout
-- 清除一格方块（静默，不掉落）
local function ClearCell(col, row)
    if type(Blocks) ~= "table" or type(Blocks.At) ~= "function"
        or type(Blocks.Remove) ~= "function" then return false end
    if GridGrid ~= nil and type(GridGrid.InRange) == "function"
        and not GridGrid.InRange(col, row) then return false end
    local at = Blocks.At(col, row)
    if at == nil or at == 0 then return false end
    local ok, res = MCF_Invoke(Blocks.Remove, col, row, true)
    return ok and res == true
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
-- 一片列的地表中位行：整片基地共用同一个地面高度，单侧陡坡不会把基准拉偏
local function MedianFloor(colL, colR)
    local tops = {}
    for c = colL, colR do
        local row = B.SurfaceRow(c)
        if row ~= nil then tops[#tops + 1] = math.floor(row) end
    end
    if #tops == 0 then return nil end
    table.sort(tops)
    return tops[math.floor((#tops + 1) / 2)]
end
-- 平整基地地面：floorRow 以上（含树）全部清空，floorRow 以下按列补土到基准面
-- 返回清除格数、填充格数
local function Flatten(fpL, fpR, floorRow, up)
    local dirtId = PickId("dirt", "stone")
    local rows = B.Rows()
    local maxUp = (up < 0) and floorRow or (rows - 1 - floorRow)
    local cleared, filled = 0, 0
    for c = fpL, fpR do
        local top = B.SurfaceRow(c)
        for hu = 1, maxUp do
            if ClearCell(c, floorRow + up * hu) then cleared = cleared + 1 end
        end
        if top ~= nil then
            local h = math.floor((top - floorRow) * up)
            for hu = h, -1 do
                if PutCell(c, floorRow + up * hu, dirtId) then filled = filled + 1 end
            end
        end
    end
    return cleared, filled
end
-- 建一侧石围墙：innerCol 起沿 dir 铺 thick 列、wallH 格高 stone，外侧墙顶插火把，内侧贴梯子到墙顶上方一格
local function BuildWallSide(innerCol, dir, floorRow, up, thick, wallH, stoneId, torchId, ladderId)
    local placed = 0
    for k = 0, thick - 1 do
        local c = innerCol + dir * k
        for hh = 1, wallH do
            if PutCell(c, floorRow + up * hh, stoneId) then placed = placed + 1 end
        end
    end
    if torchId > 0 then
        local outerCol = innerCol + dir * (thick - 1)
        if PutCell(outerCol, floorRow + up * (wallH + 1), torchId) then placed = placed + 1 end
    end
    if ladderId > 0 then
        local ladderCol = innerCol - dir
        for hh = 1, wallH + 1 do
            if PutCell(ladderCol, floorRow + up * hh, ladderId) then placed = placed + 1 end
        end
    end
    return placed
end
-- 生成单座基地：坡顶工坊 + 两侧石围墙 + 内壁梯子
local function BuildOne(slot, layout, wallGap, thick)
    local sb = B.Config().StarterBase or {}
    local rows = B.Rows()
    local up = UpSign()
    local center, half = layout.col, layout.half
    local left, right = layout.left, layout.right
    local lo, hi = layout.outerLeft, layout.outerRight
    if lo < 0 or hi > B.Cols() - 1 then return nil end
    local eave = CfgInt(sb, "HouseWallHeight", 3, 3, 6)
    local ridge = eave + 1 + math.floor(half / 2)
    local wallH = CfgInt(sb, "WallHeight", 8, 3, 24)
    local torchId = 0
    if CfgBool(sb, "WallTorch", true) then torchId = IdOf("torch") end
    local ladderId = CfgBool(sb, "WallLadder", true) and IdOf("ladder") or 0
    local stoneId = PickId(sb.WallBlock or "stone", "cobblestone")
    local floorRow = MedianFloor(lo, hi)
    if floorRow == nil then return nil end
    local reach = math.max(ridge, wallH + 1) + 2
    if floorRow + up * reach < 0 or floorRow + up * reach >= rows
        or floorRow - up * 12 < 0 or floorRow - up * 12 >= rows then return nil end
    local cleared, filled = Flatten(lo, hi, floorRow, up)
    local placed = 0
    local function Put(rel, h, material)
        local id = IdOf(material)
        if id > 0 and PutCell(center + rel, floorRow + up * h, id) then placed = placed + 1 end
    end
    for x = -half, half do
        Put(x, 0, sb.Floor or "oak_planks")
        local h = eave + 1 + math.floor((half - math.abs(x)) / 2)
        Put(x, h, math.abs(x) == half and (sb.Trim or "birch_planks") or (sb.Roof or "spruce_planks"))
        if (half - math.abs(x)) % 2 == 0 then Put(x, h - 1, sb.Trim or "birch_planks") end
    end
    local stations = type(sb.Stations) == "table" and sb.Stations or {}
    for i = 1, #stations do Put((i - 2) * 2, 0, stations[i]) end
    local eaveLadder = half + 1
    for h = 1, eave + 2 do
        Put(-eaveLadder, h, "ladder")
        Put(eaveLadder, h, "ladder")
    end
    for c = lo, hi do
        if c < left or c > right then Put(c - center, 0, "dirt") end
    end
    if layout.buildL then
        placed = placed + BuildWallSide(layout.innerLeft, -1, floorRow, up, thick, wallH, stoneId, torchId, ladderId)
    end
    if layout.buildR then
        placed = placed + BuildWallSide(layout.innerRight, 1, floorRow, up, thick, wallH, stoneId, torchId, ladderId)
    end
    if torchId > 0 then
        Put(-half, 1, "torch")
        Put(half, 1, "torch")
        Put(0, ridge + 1, "torch")
    end
    return {
        slot = slot, col = center, floorRow = floorRow,
        left = left, right = right, outerLeft = lo, outerRight = hi,
        width = half * 2 + 1, roofTop = ridge, placed = placed,
        cleared = cleared, filled = filled,
        wallThickness = (layout.buildL or layout.buildR) and thick or 0,
        wallHeight = wallH, gap = wallGap,
        buildL = layout.buildL, buildR = layout.buildR,
        wallSide = (layout.buildL and layout.buildR) and 0 or (layout.buildR and 1 or -1),
    }
end
-- 天然结构避开营地（含围墙、内壁梯子与两侧外扩 margin）
function B.KeepOutRanges(margin)
    local cols = B.Cols()
    if cols == nil or cols < 8 then return {} end
    local layouts = BaseLayout(cols)
    margin = math.max(0, math.floor(tonumber(margin) or 0))
    local out = {}
    for i = 1, #layouts do
        local it = layouts[i]
        local lo = math.max(0, it.outerLeft - margin)
        local hi = math.min(cols - 1, it.outerRight + margin)
        if hi >= lo then out[#out + 1] = { lo, hi } end
    end
    local parts = {}
    for i = 1, #out do parts[#parts + 1] = tostring(out[i].lo) .. "-" .. tostring(out[i].hi) end
    B.Log("natural keep-out " .. table.concat(parts, ","))
    return out
end
-- 开局生成基地列表（合作 1 座居中，对抗左右各 1 座）
function B.BuildStarterBases(st)
    if st == nil then return 0 end
    local cols = B.Cols()
    local layouts, thick, gap = BaseLayout(cols)
    local bases = {}
    for i = 1, #layouts do
        local base = BuildOne(layouts[i].slot, layouts[i], gap, thick)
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
            local col = minCol + ((seq - 1) * 7) % span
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
-- 基地内的出生点坐标：站在基地统一地板面上方 0.04 格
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
        x = B.WorldOf(col, floorRow)
    end
    if x == nil then return nil end
    local unit = 32
    local originY = 0
    if GridGrid ~= nil then
        unit = tonumber(GridGrid.cellSize) or 32
        originY = tonumber(GridGrid.originY) or 0
    end
    local topY = (up > 0) and (originY + (floorRow + 1) * unit) or (originY + floorRow * unit)
    return x, topY + up * unit * 0.04
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_starter_base"] = true
return B
