-- 开放营地：平整地基、内嵌工坊、双坡棚顶和路灯。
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
    if id <= 0 then id = IdOf(fallbackName or "cobblestone") end
    return id
end
-- 配置数值：缺项 / 非法值退回默认
local function CfgNum(tbl, key, fallback)
    local v = tonumber(tbl[key])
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
    local v = tbl[key]
    if v == nil then return fallback end
    if v == false or v == 0 then return false end
    return true
end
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
            -- h < 0：原地面在基准面下方，从原地面补到基准面上一格
            local h = math.floor((top - floorRow) * up)
            for hu = h, -1 do
                if PutCell(c, floorRow + up * hu, dirtId) then filled = filled + 1 end
            end
        end
    end
    return cleared, filled
end
-- 双坡顶和两侧攀梯，地面预留通道。
local function BuildOne(slot,center)
    local sb=B.Config().StarterBase -- 营地规格
    local up=UpSign() -- 天空方向
    local half=math.floor(CfgInt(sb,"HouseWidth",9,7,15)/2) -- 棚宽的一半
    local gap=CfgInt(sb,"Gap",2,1,6) -- 两边施工带
    local extent=half+gap -- 营地半宽
    local lo,hi=center-extent,center+extent -- 平整边界
    if lo<1 or hi>=B.Cols()-1 then return nil end
    local floorRow=MedianFloor(lo,hi) -- 公共地坪
    local eave=CfgInt(sb,"HouseWallHeight",3,3,6) -- 通行净高
    local ridge=eave+1+math.floor(half/2) -- 屋脊高度
    if not floorRow or floorRow+up*(ridge+1)<0 or floorRow+up*(ridge+1)>=B.Rows() then return nil end
    local cleared,filled=Flatten(lo,hi,floorRow,up) -- 削坡及填方
    local placed=0 -- 铺设计数
    local ladder=half+1 -- 屋檐外的登顶梯
    local side=(slot==2 and -1 or 1) -- 对抗模式镜像
    -- 按营地相对坐标铺设，所有功能块使用真实注册名。
    local function Put(x,h,material)
        local id=IdOf(material) -- 已登记的建材
        if id>0 and PutCell(center+x*side,floorRow+up*h,id) then placed=placed+1 end
    end
    for x=-extent,extent do
        Put(x,0,math.abs(x)<=half and sb.Floor or sb.Footing)
        if math.abs(x)<=half then
            local h=eave+1+math.floor((half-math.abs(x))/2) -- 双坡屋顶
            Put(x,h,math.abs(x)==half and sb.Trim or sb.Roof)
            if (half-math.abs(x))%2==0 then Put(x,h-1,sb.Trim) end
        end
    end
    for i=1,#sb.Stations do Put((i-2)*2,0,sb.Stations[i]) end
    for h=1,eave+2 do Put(ladder,h,"ladder");Put(-ladder,h,"ladder") end
    if sb.WallTorch then
        Put(-extent,1,"torch")
        Put(extent,1,"torch")
        Put(0,ridge+1,"torch")
    end
    return {slot=slot,col=center,floorRow=floorRow,left=center-half,right=center+half,outerLeft=lo,outerRight=hi,
        width=half*2+1,roofTop=ridge,placed=placed,cleared=cleared,filled=filled,wallThickness=0,wallHeight=0}
end
-- 天然结构避开营地及外沿。
function B.KeepOutRanges(margin)
    local cols = B.Cols()
    if cols == nil or cols < 8 then return {} end
    local cfg = B.Config() or {}
    local sb = cfg.StarterBase or {}
    local width = CfgInt(sb, "HouseWidth", 9, 7, 15) -- 棚顶宽度
    local gap = CfgInt(sb, "Gap", 2, 1, 6) -- 两侧预留空间
    local thick = 0 -- 开放边缘
    local edge = CfgInt(sb, "EdgeMargin", 2, 0, 16)
    local half = math.floor((width - 1) / 2)
    margin = math.max(0, math.floor(tonumber(margin) or 0))
    local centers
    if B.Formation() == "versus" then
        centers = { edge + half + gap, cols - 1 - edge - half - gap }
    else
        centers = { math.floor(cols / 2) }
    end
    local out = {}
    for i = 1, #centers do
        local left = centers[i] - half
        local right = left + width - 1
        local lo = left - gap - thick - margin
        local hi = right + gap + thick + margin
        if lo < 0 then lo = 0 end
        if hi > cols - 1 then hi = cols - 1 end
        -- ★ 用命名键 {lo=, hi=} 而不是数组：跨脚本返回时数组的数字键可能被序列化成字符串键，
--   对面 #ranges 直接是 0，禁建区就静默失效（f=65 计划、f=92 村庄照样压基地就是这么来的）。
        if hi > lo then out[#out + 1] = { lo = lo, hi = hi } end
    end
    local parts = {}
    for i = 1, #out do parts[#parts + 1] = tostring(out[i].lo) .. "-" .. tostring(out[i].hi) end
    B.Log("natural keep-out " .. table.concat(parts, ","))
    return out
end
-- 开局生成基地列表（合作 1 座居中，对抗左右各 1 座贴边）
function B.BuildStarterBases(st)
    if st == nil then return 0 end
    local cols = B.Cols()
    local cfg = B.Config() or {}
    local sb = cfg.StarterBase or {}
    local margin = CfgInt(sb, "EdgeMargin", 2, 0, 16)
    local width = CfgInt(sb, "HouseWidth", 9, 7, 15) -- 棚顶宽度
    local half = math.floor((width - 1) / 2)
    local centers = {}
    if B.Formation() == "versus" then
        local span=half+CfgInt(sb,"Gap",2,1,6) -- 含施工带的半宽
        centers = { margin+span, cols-1-margin-span }
    else
        centers = { math.floor(cols / 2) }
    end
    local bases = {}
    for i = 1, #centers do
        local base = BuildOne(i, centers[i])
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
            -- 刷新点按序号均匀铺开，不取随机数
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
