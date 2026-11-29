local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
-- 01_islands：队伍岛 / 中央岛几何与出生点（床布点、虚空判死见 06_bed_lifecycle）
-- 分片装配见 scripts/mode/bedwars.lua。
Grid = Grid or {}
Grid.BedWars = Grid.BedWars or {}
local BW = Grid.BedWars
BW.bedPlaced = false
BW.voidWarned = false
local function Cfg()
    if type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table" then
        return Mode.config.BedWars
    end
    return {}
end
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
local function Source()
    if type(Terrain) == "table" and type(Terrain.Source) == "table" then return Terrain.Source end
    return nil
end
local function GridGrid()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then return Grid.Grid end
    return nil
end
-- 队伍 → 岛 / 颜色
-- 区块里 teamIndex 是"第几个队伍岛"，与引擎的 teamId 无关（引擎队伍号可能是 1/2/101…）。
-- 分配规则：把有队伍的客户端按序号排序，第 i 个落第 i%N 座岛。
-- 队伍岛数量 = 带床的家岛数量（新布局里恒为 2：最左蓝=1 队、最右红=2 队）。
-- 旧实现读的是 cfg.TeamIslands（一个早就没用的兼容字段），改成直接数家岛，
-- 这样布岛规则怎么变都不会对不上。
function BW.TeamIslandCount()
    local n = #BW.Islands()
    if n < 1 then n = 2 end
    return n
end
function BW.Islands()  -- 队伍岛列表（来自 Terrain.Source）
    local src = Source()
    if src == nil or type(src.TeamIslands) ~= "function" then return {} end
    local ok, list = MCF_Invoke(src.TeamIslands)
    if ok and type(list) == "table" then return list end
    return {}
end
function BW.CenterIsland()
    local src = Source()
    if src == nil or type(src.CenterIsland) ~= "function" then return nil end
    local ok, island = MCF_Invoke(src.CenterIsland)
    if ok then return island end
    return nil
end
function BW.ClientSlot(clientIndex)  -- 该客户端该去第几座岛（0 起）
    local islands = BW.Islands()
    if #islands == 0 then return nil end
    -- 按客户端序号在"有队伍的客户端"里的排名决定岛号
    local index = 0
    local mine = nil
    for client = 0, 15 do
        local team = type(GetClientTeamId) == "function" and GetClientTeamId(client) or 0
        if type(team) == "number" and team > 0 then
            if client == tonumber(clientIndex) then mine = index end
            index = index + 1
        end
    end
    if mine == nil then return nil end
    return mine % #islands
end
-- ★ 引擎队伍 → 家岛（0 起）：1 队（蓝）去 home=1 的岛（空岛左侧），
-- 2 队（红）去 home=2 的岛（空岛右侧）。引擎队伍号可能是 1/2/101…，
-- 统一按奇偶归到两边（与 mode.lua 的 side = teamId % sides、玩家臂章同一口径）。
-- 返回 nil = 引擎队伍拿不到（调用方回退 ClientSlot 老规则）。
function BW.TeamSlot(teamId)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    local side = (math.floor(t) % 2 == 1) and 1 or 2
    local islands = BW.Islands()
    for i = 1, #islands do
        local island = islands[i]
        if type(island) == "table"
            and math.floor(tonumber(island.home) or 0) == side then
            return i - 1
        end
    end
    return nil
end
function BW.IslandWorld(island)  -- 岛的（中心 x, 顶面 y）
    local gg = GridGrid()
    if gg == nil or type(island) ~= "table" then return nil end
    local unit = tonumber(gg.cellSize) or 128
    local originX = tonumber(gg.originX) or 0
    local originY = tonumber(gg.originY) or 0
    local mid = (island.colMin + island.colMax) * 0.5
    local x = originX + (mid + 0.5) * unit
    -- 顶面世界 y：行号小的一侧是上方时，顶面 = originY + (topRow + 1) * unit
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    local y
    if up > 0 then
        y = originY + (island.topRow + 1) * unit
    else
        y = originY + island.topRow * unit
    end
    return x, y
end
-- ★ 本队床的两格（床头 / 床尾列）：床在基地后方 —— "后" = 背朝地图中央，
-- 1 队（左岛）后 = 西、2 队（右岛）后 = 东，床头在更靠后的那格。
-- 只有布床（PostGenerate）与"床下两格换基岩"读这张表；
-- ★ 出生点已经**不再**跟着床走（见 SpawnCol：改到岛心），两套几何从此各管一段。
-- 窄岛兜底：两格必须整体落在岛内（家岛恒比 8 格宽，正常走不到这里）。
function BW.BedCells(island)
    if type(island) ~= "table" then return nil, nil end
    local colMin = math.floor(tonumber(island.colMin) or 0)
    local colMax = math.floor(tonumber(island.colMax) or colMin + 8)
    local mid = math.floor((colMin + colMax) * 0.5)
    local dir = (math.floor(tonumber(island.home) or 1) == 2) and -1 or 1
    local colHead, colFoot = mid - 3 * dir, mid - 2 * dir
    if colHead > colMax or colFoot > colMax then
        colHead, colFoot = colMax - 1, colMax
    end
    if colHead < colMin or colFoot < colMin then
        colHead, colFoot = colMin, colMin + 1
    end
    return colHead, colFoot
end
-- 某列的世界 x（该列正中）：布点一律"先定列、再反推坐标"，
-- 避免偶数宽度岛的"岛心落在格边界"造成半格偏移 / 抖动跨格。
function BW.ColCenterX(col)
    local gg = GridGrid()
    local unit = (gg ~= nil and tonumber(gg.cellSize)) or 128
    local originX = (gg ~= nil and tonumber(gg.originX)) or 0
    return originX + (math.floor(tonumber(col) or 0) + 0.5) * unit
end
-- 某列地表顶面的世界 y（脚下所站的地面）：家岛的村民 / 铁发生器会落到
-- 平台外的台阶列上（只降不升、最多低 2 格），必须按列取地表高度，
-- 否则生物模块没有重力，村民会悬空。取不到该列时返回 nil（调用方回退岛面）。
function BW.ColTopY(island, col)
    if type(island) ~= "table" or type(island.top) ~= "table" then return nil end
    local top = tonumber(island.top[math.floor(tonumber(col) or 0)])
    if top == nil then return nil end
    local gg = GridGrid()
    local unit = (gg ~= nil and tonumber(gg.cellSize)) or 128
    local originY = (gg ~= nil and tonumber(gg.originY)) or 0
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    if up == 0 then up = 1 end
    if up > 0 then return originY + (top + 1) * unit end
    return originY + top * unit
end
-- 出生点算法版本号：写进共同 data（data.mcfBWSpawnVer）给旧存档的
-- data.mcfBWSpawns 打标。1（含）之前 = 出生点压在床上，2 = 出生点改到岛心。
-- 读到版本号对不上时那份坐标一律不认（避免升级后仍按老坐标复活在床上）。
BW.SPAWN_VERSION = 2
-- ★ 出生点向前（朝地图中央，与床相反的方向）最多错开几格：
-- 家岛平坦区是"岛心 ±3"（terrain/source.lua 的 pad，家岛 2→3），
-- 床占岛心后方 2~3 格，所以往前 2 格仍在平地上，还留 1 格余量给
-- 偶数宽度岛"岛心落在格边界"的取整偏移。
BW.SPAWN_MAX_STEP = 2
-- 岛心那一列（0 起）：家岛的一切几何（床 / 村民 / 铁发生器 / 出生点）都从它派生。
-- 偶数宽度岛的岛心落在格边界上，统一取 floor 那一列 —— 与布床 / 村民同一口径，
-- 纯几何、无随机，各端必然算出同一列。
function BW.CenterCol(island)
    if type(island) ~= "table" then return nil end
    local colMin = math.floor(tonumber(island.colMin) or 0)
    local colMax = math.floor(tonumber(island.colMax) or colMin)
    if colMax < colMin then return nil end
    local mid = math.floor((colMin + colMax) * 0.5)
    if mid < colMin then mid = colMin end
    if mid > colMax then mid = colMax end
    return mid
end
-- 岛的"平坦顶面"实际列区间（lo, hi；都没找到返回 nil）：
-- 取所有"地表行 == 岛心平台行（topRow）"的列 —— 也就是人真能平着走的那些格。
-- ★ 不依赖 pad / 镜像取整：偶数宽度岛、窄岛夹取、左右镜像都仍然正确，
-- 而且天然排除了最外那圈崖边列（terrain/source.lua 强制外列下沉 ≥1）。
function BW.FlatRange(island)
    if type(island) ~= "table" or type(island.top) ~= "table" then return nil end
    local topRow = tonumber(island.topRow)
    if topRow == nil then return nil end
    local colMin = math.floor(tonumber(island.colMin) or 0)
    local colMax = math.floor(tonumber(island.colMax) or colMin)
    local lo, hi = nil, nil
    for col = colMin, colMax do
        local top = tonumber(island.top[col])
        if top ~= nil and math.floor(top) == math.floor(topRow) then
            if lo == nil then lo = col end
            hi = col
        end
    end
    if lo == nil or hi == nil then return nil end
    return lo, hi
end
-- 出生列相对岛心的横向偏移（格，0 = 正好岛心）：lane 0 恒为 0，
-- 同岛同伴沿"前方"依次铺开，最多 SPAWN_MAX_STEP 格。
-- 复活点从"床上"改到"岛心" —— 床占岛心后方 2~3 格、
-- 床下两格换成了基岩（见 PostGenerate），贴地复活会被床（半格碰撞体）
-- 和基岩夹住（用户实机反馈"复活卡进床和基岩中间"）。
-- ★ 只往"前"错开、绝不往"后"（床那一侧）偏：整队出生点都落在平地岛心上。
function BW.SpawnColOffset(lane, lanes)
    local n = math.floor(tonumber(lanes) or 1)
    if n < 1 then n = 1 end
    local idx = math.floor(tonumber(lane) or 0)
    if idx < 0 then idx = 0 end
    if idx > n - 1 then idx = n - 1 end
    if n <= 1 then return 0 end
    return (idx / (n - 1)) * BW.SPAWN_MAX_STEP
end
-- 出生点（世界坐标）：本队家岛的岛心（基地正中），不再落在床 / 基岩上。
-- · x 从岛心列反推（ColCenterX），y 按"该列的地表"取（偶数宽度岛 / 台阶列
-- 都要逐列取，不能按岛面统一高度）；
-- · 多人同岛时按 lane 向前错开（每人最多 2 格），永不叠在同一个像素，
-- 也永不落到床那两格上。
function BW.SpawnPointFor(clientIndex, teamId, lane, lanes)  -- 出生点：本队家岛岛心（基地正中）
    -- ★ 分岛按引擎队伍：1 队（蓝）出生在空岛左侧家岛、2 队（红）在右侧；
    -- 队伍号拿不到时才退回"按客户端排名"的老规则。
    local slot = BW.TeamSlot(teamId)
    if slot == nil then slot = BW.ClientSlot(clientIndex) end
    local islands = BW.Islands()
    local island = (slot ~= nil) and islands[slot + 1] or nil
    if type(island) ~= "table" then
        -- 已经存好的家岛坐标兜底，复活点仍然落回本队基地 —— 绝不能回落到
        -- 生存对抗的"按地图 X 轴百分比分区"公式
        -- （用户实机反馈：退出重进后再死亡复活在生存对抗的位置）。
        local fx, fy = BW.HomeSpawnFallback(teamId, lane, lanes)
        if fx ~= nil and fy ~= nil then return fx, fy end
        return nil
    end
    local gx, gy = BW.IslandWorld(island)
    if gx == nil or gy == nil then return nil end
    local gg = GridGrid()
    local unit = (gg ~= nil and tonumber(gg.cellSize)) or 128
    local col = BW.CenterCol(island)
    if col == nil then return nil end
    local x = BW.ColCenterX(col)
    local off = BW.SpawnColOffset(lane, lanes)
    if off ~= 0 then
        local dir = (math.floor(tonumber(island.home) or 1) == 2) and -1 or 1
        x = x + dir * off * unit
    end
    -- ★ 出生高度抬到 0.7 格：脚下这格是实心地形（不再是半格床），按格线
    -- 出生会正好压在"实心格 / 空气格"的交界上，抬 0.7 格后从空中落下 ——
    -- 与复活时的整体抬升（RespawnLiftCells）同一口径。
    local surface = BW.ColTopY(island, col) or gy
    return x, surface + unit * 0.7
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.Cfg = Cfg
__MCF_SCOPE.LogBoth = LogBoth
__MCF_SCOPE.Source = Source
__MCF_SCOPE.GridGrid = GridGrid
