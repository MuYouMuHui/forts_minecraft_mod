-- scripts/mode/bedwars/07_theme_decor.lua —— 地图主题装饰：床楼 / 石洞 / 楼群 / 矿点 / 石堆 / 火把，岛体坐标保护
local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
-- 世界"上"的方向：1 = 行号大的一侧在上，-1 = 行号小的一侧在上
local function UpSign()
    local up = 1 -- 方向符号
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil and tonumber(sign) ~= 0 then up = tonumber(sign) end
    end
    return up
end
-- 方块名 → 数字 id（未注册返回 0）
local function NameId(name)
    if type(name) ~= "string" or name == "" or type(Blocks) ~= "table"
        or type(Blocks.IdOf) ~= "function" then return 0 end
    return tonumber(Blocks.IdOf(name)) or 0
end
-- 候选名数组里第一个已注册的方块 id（都没有返回 0）
local function IdOf(list)
    if type(list) ~= "table" then return 0 end
    for i = 1, #list do
        local id = NameId(list[i]) -- 当前候选的 id
        if id > 0 then return id end
    end
    return 0
end
-- 区间表 { lo, hi } → 两个整数（缺省值兜底）
local function Range(spec, lo, hi)
    if type(spec) ~= "table" then return lo, hi end
    local a = math.floor(tonumber(spec[1]) or lo) -- 下限
    local b = math.floor(tonumber(spec[2]) or hi) -- 上限
    if b < a then b = a end
    return a, b
end
-- 地形源的引擎确定性随机整数 / 浮点（各端消耗顺序一致）
local function RandInt(lo, hi, desc)
    local src = Source()
    if src ~= nil and type(src.SkyRandInt) == "function" then
        local ok, v = MCF_Invoke(src.SkyRandInt, lo, hi, desc)
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    return lo
end
local function RandFloat(lo, hi, desc)
    local src = Source()
    if src ~= nil and type(src.SkyRandFloat) == "function" then
        local ok, v = MCF_Invoke(src.SkyRandFloat, lo, hi, desc)
        if ok and tonumber(v) ~= nil then return tonumber(v) end
    end
    return lo
end
-- 网格行数 / 列数
local function GridSize()
    local gg = GridGrid()
    local rows = (gg ~= nil and math.floor(tonumber(gg.rows) or 0)) or 0 -- 网格行数
    local columns = (gg ~= nil and math.floor(tonumber(gg.columns) or 0)) or 0 -- 网格列数
    return rows, columns
end
-- 全部岛（左 → 右）
local function AllIslands()
    local src = Source()
    if src ~= nil and type(src.islands) == "table" then return src.islands end
    return {}
end
-- 当前主题定义表与主题 id（Terrain.Source.SkyTheme；缺了返回空表 / classic）
function BW.Theme()
    local src = Source()
    if src ~= nil and type(src.SkyTheme) == "function" then
        local ok, theme = MCF_Invoke(src.SkyTheme)
        if ok and type(theme) == "table" and type(theme.def) == "table" then
            return theme.def, tostring(theme.id or "classic")
        end
    end
    return {}, "classic"
end
-- 床要不要包深板岩床围（主题 BedShell = false 时由床楼 / 石洞接管）
function BW.BedShellEnabled()
    local def = BW.Theme()
    return def.BedShell ~= false
end
-- 这一格是不是生成出来的岛体（地形源地面段内的格子）。
-- 床战里岛体不论材质都不许破坏；段表随重连检查点恢复，重进端同样可判。
function BW.IsMapBodyCell(col, row)
    local src = Source()
    if src == nil or type(src.runs) ~= "table" then return false end
    local c = math.floor(tonumber(col) or -1) -- 列号
    local r = math.floor(tonumber(row) or -1) -- 行号
    local runs = src.runs[c] -- 该列的地面段
    if type(runs) ~= "table" then return false end
    local up = UpSign()
    for i = 1, #runs do
        local run = runs[i]
        if type(run) == "table" and tonumber(run.startRow) ~= nil then
            local len = tonumber(run.len) or 0 -- 段长
            local depth = (tonumber(run.startRow) - r) * up -- 距段顶的深度
            if depth >= 0 and depth < len then return true end
        end
    end
    return false
end
-- 把一格清单 { { col, row, id }, ... } 落到世界上（只填空格、越界跳过）。
-- mirrorOf 给出时按岛内相对列镜像落到伙伴岛。返回落下的格数
local function StampCells(cells, island, mirrorOf)
    if type(cells) ~= "table" or type(island) ~= "table" or type(Blocks) ~= "table"
        or type(Blocks.Place) ~= "function" or type(Blocks.At) ~= "function" then return 0 end
    local rows, columns = GridSize()
    local made = 0 -- 落下的格数
    local span = nil -- 镜像用的源岛宽
    if type(mirrorOf) == "table" then
        span = math.floor(tonumber(mirrorOf.colMax) - tonumber(mirrorOf.colMin)) + 1
    end
    for i = 1, #cells do
        local cell = cells[i]
        local col = math.floor(tonumber(cell.col) or -1) -- 目标列
        if span ~= nil and span > 0 then
            col = math.floor(tonumber(island.colMin) or 0)
                + (span - 1 - (col - math.floor(tonumber(mirrorOf.colMin) or 0)))
        end
        local row = math.floor(tonumber(cell.row) or -1) -- 目标行
        if col >= 0 and row >= 0 and (columns <= 0 or col < columns)
            and (rows <= 0 or row < rows) and (Blocks.At(col, row) or 0) == 0 then
            if Blocks.Place(col, row, cell.id) then made = made + 1 end
        end
    end
    return made
end
-- 一栋矩形楼：两端墙高 h、顶盖 1 行、内部留空；墙隔行开窗，doorSide 那堵墙底部留 2 格门洞。
-- 写入 cells（绝对坐标）
local function AddBuilding(cells, x0, x1, bedRow, up, h, wallId, roofId, windowId, doorSide)
    for c = x0, x1 do
        cells[#cells + 1] = { col = c, row = bedRow + up * h, id = roofId }
    end
    for k = 0, h - 1 do
        local r = bedRow + up * k -- 本层行号
        local wallHere = (k >= 2 and k % 2 == 0 and windowId > 0) and windowId or wallId -- 本层墙材
        local leftId = (doorSide < 0 and k <= 1) and 0 or wallHere -- 左墙材质（0 = 门洞）
        local rightId = (doorSide > 0 and k <= 1) and 0 or wallHere -- 右墙材质（0 = 门洞）
        if leftId > 0 then cells[#cells + 1] = { col = x0, row = r, id = leftId } end
        if rightId > 0 then cells[#cells + 1] = { col = x1, row = r, id = rightId } end
    end
end
-- 床楼：床两格外侧各一堵墙 + 顶盖，朝地图中央那堵墙底部留 2 格门洞，后墙中层开 1 格窗。
-- 紧跟布床执行，发生器 / 村民 / 末影箱的"必须是空格"选址会自动避开墙体
function BW.BuildBedRoom(island, cfg)
    if type(island) ~= "table" or type(cfg) ~= "table" then return false end
    local colHead, colFoot = BW.BedCells(island)
    if colHead == nil or colFoot == nil then return false end
    local team = math.floor(tonumber(island.home) or 1) -- 所在队伍（1 蓝 / 2 红）
    local dir = (team == 2) and -1 or 1 -- 朝地图中央的方向
    local up = UpSign()
    local row = math.floor(tonumber(island.bedRow) or 0) -- 床所在行
    local height = math.max(2, math.floor(tonumber(cfg.Height) or 3)) -- 室内净高
    local wallId = NameId((type(cfg.Accent) == "table") and cfg.Accent[team] or nil) -- 队伍色墙材
    if wallId == 0 then wallId = IdOf(cfg.Wall) end
    if wallId == 0 then return false end
    local windowId = IdOf(cfg.Window) -- 窗材
    local lo, hi = math.min(colHead, colFoot), math.max(colHead, colFoot) -- 床的两列
    local frontCol = (dir > 0) and (hi + 1) or (lo - 1) -- 朝中央那堵墙
    local backCol = (dir > 0) and (lo - 1) or (hi + 1) -- 背向中央那堵墙
    local cells = {} -- 待落格清单
    for k = 0, height - 1 do
        local r = row + up * k -- 本层行号
        local backId = (k == 1 and windowId > 0) and windowId or wallId -- 后墙本层材质
        cells[#cells + 1] = { col = backCol, row = r, id = backId }
        if k >= 2 then cells[#cells + 1] = { col = frontCol, row = r, id = wallId } end
    end
    for c = math.min(frontCol, backCol), math.max(frontCol, backCol) do
        cells[#cells + 1] = { col = c, row = row + up * height, id = wallId }
    end
    -- 墙脚顺着地表补齐：墙列若是台阶列，从地表往上填到床那一格的下一格
    for _, c in ipairs({ frontCol, backCol }) do
        local surf = tonumber(island.top[c]) -- 该列地表行
        if surf ~= nil and (row - surf) * up > 1 then
            for r = surf + up, row - up, up do
                cells[#cells + 1] = { col = c, row = r, id = wallId }
            end
        end
    end
    return StampCells(cells, island, nil) > 0
end
-- 半圆石洞外壳的相对格清单（圆心 = 岛心列 / 岛面行，x 朝地图中央为正）：
-- { dx, dy, id }，dy ≥ 1；矿石点缀在这里掷骰，两座家岛共用同一份清单（2 队按列镜像）
local function DomePattern(radius, thick, door, blockId, oreIds, oreChance)
    local cells = {} -- 外壳格清单
    local ri = radius - thick -- 内圈半径
    for dx = -radius, radius do
        for dy = 1, radius do
            local r2 = dx * dx + dy * dy -- 离圆心距离的平方
            if r2 <= radius * radius and r2 > ri * ri then
                local isDoor = (dx >= radius - door + 1) and (dy <= 2) -- 洞口格
                if not isDoor then
                    local id = blockId -- 本格材质
                    if #oreIds > 0 and oreChance > 0
                        and RandFloat(0, 1, "mcf bw dome ore") < oreChance then
                        id = oreIds[RandInt(1, #oreIds, "mcf bw dome ore kind")]
                    end
                    cells[#cells + 1] = { dx = dx, dy = dy, id = id }
                end
            end
        end
    end
    return cells
end
-- 把石洞外壳清单盖到一座家岛上：只落在平坦区内（外壳坐在平地上），x 轴按队伍方向翻转
local function StampDome(island, pattern)
    if type(island) ~= "table" or type(island.top) ~= "table" then return 0 end
    local team = math.floor(tonumber(island.home) or 1) -- 所在队伍
    local dir = (team == 2) and -1 or 1 -- 朝地图中央的方向
    local up = UpSign()
    local cc = BW.CenterCol(island) -- 岛心列
    local flatL, flatR = BW.FlatRange(island) -- 平坦区列区间
    if cc == nil or flatL == nil then return 0 end
    local topRow = math.floor(tonumber(island.topRow) or 0) -- 岛面行
    local rows, columns = GridSize()
    local made = 0 -- 落下的格数
    for i = 1, #pattern do
        local cell = pattern[i]
        local col = cc + cell.dx * dir -- 目标列
        local row = topRow + up * cell.dy -- 目标行
        if col >= flatL and col <= flatR and col >= 0 and (columns <= 0 or col < columns)
            and row >= 0 and (rows <= 0 or row < rows) and (Blocks.At(col, row) or 0) == 0 then
            if Blocks.Place(col, row, cell.id) then made = made + 1 end
        end
    end
    return made
end
-- 半圆石洞：两座家岛各盖一座，朝地图中央一侧留门洞。返回落下的格数
function BW.BuildDomes(islands, cfg)
    if type(cfg) ~= "table" or type(Blocks) ~= "table" or type(Blocks.Place) ~= "function"
        or type(Blocks.At) ~= "function" then return 0 end
    local blockId = IdOf(cfg.Block) -- 洞壳材质
    if blockId == 0 then return 0 end
    local radius = math.max(3, math.floor(tonumber(cfg.Radius) or 6)) -- 外圈半径
    local thick = math.max(1, math.floor(tonumber(cfg.Thickness) or 1)) -- 壳厚
    local door = math.max(1, math.floor(tonumber(cfg.Door) or 2)) -- 洞口宽（格）
    local oreIds = {} -- 矿石候选 id
    local list = (type(cfg.Ores) == "table") and cfg.Ores or {} -- 矿石名清单
    for i = 1, #list do
        local id = NameId(list[i]) -- 本种矿石 id
        if id > 0 then oreIds[#oreIds + 1] = id end
    end
    local pattern = DomePattern(radius, thick, door, blockId, oreIds, tonumber(cfg.OreChance) or 0)
    local made = 0 -- 落下的格数
    for i = 1, math.min(#islands, 2) do
        made = made + StampDome(islands[i], pattern)
    end
    return made
end
-- 床的掩体：按主题给两张床盖床楼（BedRoom）或半圆石洞（Dome），在布床之后、派生布点之前执行
function BW.BuildBedCovers(islands)
    if type(islands) ~= "table" then return 0 end
    local def = BW.Theme()
    local made = 0 -- 建成的掩体数
    if type(def.BedRoom) == "table" then
        for i = 1, math.min(#islands, 2) do
            if BW.BuildBedRoom(islands[i], def.BedRoom) then made = made + 1 end
        end
    end
    if type(def.Dome) == "table" then
        if BW.BuildDomes(islands, def.Dome) > 0 then made = made + 1 end
    end
    if made > 0 then
        LogBoth("bedwars: theme bed covers " .. tostring(made),
            L"[MCF] 起床战争: 主题床体掩体 ", made)
    end
    return made
end
-- 一座岛里"不能被装饰占用的列"：床两格外扩 1 格、岛心往前 3 格（出生点）、岛心（发生器）
local function ReservedCols(island)
    local set = {} -- 列 → true
    local cc = BW.CenterCol(island)
    if island.kind == "home" then
        local lo, hi = BW.BedCells(island) -- 床的两列
        local dir = (math.floor(tonumber(island.home) or 1) == 2) and -1 or 1 -- 朝地图中央的方向
        if lo ~= nil and cc ~= nil then
            for c = math.min(lo, hi) - 1, math.max(lo, hi) + 1 do set[c] = true end
            for k = 0, BW.SPAWN_MAX_STEP + 1 do set[cc + dir * k] = true end
        end
    elseif cc ~= nil then
        set[cc] = true
    end
    return set
end
-- 楼群：1 队家岛在床楼后方建 1 栋 + 床楼顶小屋与天线；资源岛 / 中央岛在发生器两侧各建 1 栋。
-- 只为左半（含中央岛 / 1 队家岛）掷骰，右侧伙伴按岛内相对列镜像复用。
-- bedRoom = 主题的床楼表（取净高算顶盖行）。返回建成的楼数
function BW.PlaceBuildings(cfg, bedRoom)
    if type(cfg) ~= "table" then return 0 end
    local wallId = IdOf(cfg.Wall) -- 墙材
    local roofId = IdOf(cfg.Roof) -- 顶材
    if wallId == 0 then return 0 end
    if roofId == 0 then roofId = wallId end
    local windowId = IdOf(cfg.Window) -- 窗材
    local lampId = IdOf(cfg.Lamp) -- 天线顶灯（可为 0）
    local up = UpSign()
    local islands = AllIslands()
    local n = #islands
    if n < 1 then return 0 end
    local mid = math.floor(n * 0.5) + 1 -- 中央岛序号
    local built = 0 -- 建成的楼数
    for i = 1, math.min(n, mid) do
        local island = islands[i]
        local partner = (i == mid) and island or islands[n + 1 - i] -- 镜像伙伴
        if type(island) == "table" and type(island.top) == "table" and partner ~= nil then
            local cells = {} -- 本岛待落格清单
            local cc = BW.CenterCol(island) -- 岛心列
            local colMin, colMax = island.colMin, island.colMax -- 岛的列区间
            local row = math.floor(tonumber(island.bedRow) or 0) -- 岛面上一格（床 / 发生器所在行）
            local topRow = math.floor(tonumber(island.topRow) or 0) -- 岛面行
            local spec = (island.kind == "home") and cfg.Home
                or ((island.kind == "center") and cfg.Center or cfg.Wild) -- 本岛的楼型参数
            if type(spec) == "table" then
                local wLo, wHi = Range(spec.W, 4, 5) -- 楼宽区间
                local hLo, hHi = Range(spec.H, 3, 6) -- 楼高区间
                local chance = tonumber(spec.Chance) or 1 -- 成楼概率
                if island.kind == "home" then
                    local lo, hi = BW.BedCells(island) -- 床的两列
                    local dir = (math.floor(tonumber(island.home) or 1) == 2) and -1 or 1 -- 朝地图中央的方向
                    if lo ~= nil then
                        -- 床楼后方：隔 1 格过道再建楼，放得下才建
                        local backEdge = (dir > 0) and (math.min(lo, hi) - 3)
                            or (math.max(lo, hi) + 3) -- 离床楼最远可用的墙列
                        local spanLo, spanHi -- 床楼后方的可用列区间
                        if dir > 0 then
                            spanLo, spanHi = colMin, backEdge
                        else
                            spanLo, spanHi = backEdge, colMax
                        end
                        local bw = RandInt(wLo, wHi, "mcf bw building w") -- 本栋楼宽
                        local bh = RandInt(hLo, hHi, "mcf bw building h") -- 本栋楼高
                        if bw > spanHi - spanLo + 1 then bw = spanHi - spanLo + 1 end
                        local x1 = (dir > 0) and spanHi or spanLo -- 贴床楼一侧的墙列
                        if bw >= 3 and tonumber(island.top[x1]) ~= nil
                            and math.floor(tonumber(island.top[x1])) == topRow then
                            AddBuilding(cells, x1 - bw + 1, x1, row, up, bh,
                                wallId, roofId, windowId, dir)
                            built = built + 1
                        end
                        -- 床楼顶小屋 + 天线（床楼顶盖在 row + up*净高）
                        local roomH = (type(bedRoom) == "table")
                            and math.max(2, math.floor(tonumber(bedRoom.Height) or 3)) or 3 -- 床楼净高
                        local roofRow = row + up * roomH -- 床楼顶盖行
                        local rLo, rHi = math.min(lo, hi) - 1, math.max(lo, hi) + 1 -- 床楼列区间
                        local boxW = RandInt(2, 3, "mcf bw roof box w") -- 小屋宽
                        local boxX0 = math.min(rHi - boxW + 1, rLo + 1) -- 小屋左列
                        for bx = boxX0, boxX0 + boxW - 1 do
                            for bk = 1, 2 do
                                cells[#cells + 1] = { col = bx, row = roofRow + up * bk, id = roofId }
                            end
                        end
                        if RandFloat(0, 1, "mcf bw antenna") < (tonumber(cfg.AntennaChance) or 0.7) then
                            local antH = RandInt(3, 5, "mcf bw antenna h") -- 天线高
                            local antX = (dir > 0) and rHi or rLo -- 天线所在墙列
                            for ak = 1, antH do
                                local id = (ak == antH and lampId > 0) and lampId or wallId -- 本层材质
                                cells[#cells + 1] = { col = antX, row = roofRow + up * ak, id = id }
                            end
                        end
                    end
                elseif cc ~= nil and chance > 0
                    and RandFloat(0, 1, "mcf bw building chance") < chance then
                    -- 发生器两侧：左段的门朝右、右段的门朝左（都朝向岛心）
                    local sides = { { colMin, cc - 2, 1 }, { cc + 2, colMax, -1 } } -- 两侧区间与门朝向
                    for s = 1, #sides do
                        local sLo, sHi, doorSide = sides[s][1], sides[s][2], sides[s][3] -- 本侧区间
                        local bw = RandInt(wLo, wHi, "mcf bw building w") -- 本栋楼宽
                        local bh = RandInt(hLo, hHi, "mcf bw building h") -- 本栋楼高
                        if bw > sHi - sLo + 1 then bw = sHi - sLo + 1 end
                        if bw >= 3 then
                            local x0, x1 -- 楼的左右墙列
                            if doorSide > 0 then
                                x1 = sHi
                                x0 = x1 - bw + 1
                            else
                                x0 = sLo
                                x1 = x0 + bw - 1
                            end
                            if tonumber(island.top[x0]) ~= nil and tonumber(island.top[x1]) ~= nil
                                and math.floor(tonumber(island.top[x0])) == topRow
                                and math.floor(tonumber(island.top[x1])) == topRow then
                                AddBuilding(cells, x0, x1, row, up, bh, wallId, roofId, windowId, doorSide)
                                built = built + 1
                            end
                        end
                    end
                end
            end
            StampCells(cells, island, nil)
            if partner ~= island then StampCells(cells, partner, island) end
        end
    end
    if built > 0 then
        LogBoth("bedwars: theme buildings " .. tostring(built), L"[MCF] 起床战争: 主题楼群 ", built)
    end
    return built
end
-- 岛体矿点：按概率表把岛体内部（地表 2 格以下）的岩层换成矿石。
-- 只为左半（含中央岛 / 1 队家岛）掷骰，右侧伙伴镜像。返回换上的矿点数
function BW.PlaceOreSpeckles(cfg)
    if type(cfg) ~= "table" or type(Blocks) ~= "table" or type(Blocks.At) ~= "function"
        or type(Blocks.Place) ~= "function" then return 0 end
    local rockId = NameId("stone") -- 主题岩层 id（只替换这种方块）
    local src = Source()
    if src ~= nil and type(src.SkyPalette) == "function" then
        local okP, pal = MCF_Invoke(src.SkyPalette)
        if okP and type(pal) == "table" and (tonumber(pal.Rock) or 0) > 0 then
            rockId = tonumber(pal.Rock)
        end
    end
    local oreIds = {} -- 矿石候选 id
    for i = 1, #cfg do
        local entry = (type(cfg[i]) == "table") and cfg[i] or {} -- 本种矿石配置
        local id = NameId(entry.name) -- 本种矿石 id
        if id > 0 and (tonumber(entry.chance) or 0) > 0 then oreIds[#oreIds + 1] = id end
    end
    if #oreIds == 0 or rockId == 0 then return 0 end
    local up = UpSign()
    local islands = AllIslands()
    local n = #islands
    local mid = math.floor(n * 0.5) + 1 -- 中央岛序号
    local made = 0 -- 换上的矿点数
    for i = 1, math.min(n, mid) do
        local island = islands[i]
        local partner = (i == mid) and island or islands[n + 1 - i] -- 镜像伙伴
        if type(island) == "table" and type(island.top) == "table" and partner ~= nil then
            local w = island.colMax - island.colMin + 1 -- 岛宽
            local maxDepth = math.floor(tonumber(island.depth) or 5) + 2 -- 可选深度上限
            local cells = {} -- 本岛矿点清单
            for k = 1, RandInt(2, 4, "mcf bw ore count") do
                local j = RandInt(0, w - 1, "mcf bw ore x") -- 岛内相对列
                local depth = RandInt(2, maxDepth, "mcf bw ore depth") -- 距地表深度
                local col = island.colMin + j -- 目标列
                local surf = tonumber(island.top[col]) -- 该列地表行
                if surf ~= nil then
                    cells[#cells + 1] = {
                        col = col, row = surf - up * depth,
                        id = oreIds[RandInt(1, #oreIds, "mcf bw ore kind")],
                    }
                end
            end
            local targets = { { island, island } } -- 落点：本岛 + 镜像伙伴
            if partner ~= island then targets[#targets + 1] = { partner, island } end
            for t = 1, #targets do
                for k = 1, #cells do
                    local col = cells[k].col -- 目标列
                    if targets[t][1] ~= island then
                        col = math.floor(tonumber(partner.colMin) or 0)
                            + (w - 1 - (col - island.colMin)) -- 伙伴岛上的镜像列
                    end
                    if (Blocks.At(col, cells[k].row) or 0) == rockId then
                        if Blocks.Place(col, cells[k].row, cells[k].id) then made = made + 1 end
                    end
                end
            end
        end
    end
    if made > 0 then
        LogBoth("bedwars: theme ore speckles " .. tostring(made), L"[MCF] 起床战争: 主题矿点 ", made)
    end
    return made
end
-- 地表石堆：平台外的台阶列上堆一小摞方块。只为左半掷骰，右侧伙伴镜像
function BW.PlaceRocks(cfg)
    if type(cfg) ~= "table" or cfg.Enabled == false then return 0 end
    local blockId = IdOf(cfg.Block) -- 石堆材质
    if blockId == 0 then return 0 end
    local chance = tonumber(cfg.Chance) or 0.5 -- 成堆概率
    local wLo = math.max(1, math.floor(tonumber(cfg.MinW) or 1)) -- 堆宽下限
    local wHi = math.max(wLo, math.floor(tonumber(cfg.MaxW) or wLo)) -- 堆宽上限
    local hLo = math.max(1, math.floor(tonumber(cfg.MinH) or 1)) -- 堆高下限
    local hHi = math.max(hLo, math.floor(tonumber(cfg.MaxH) or hLo)) -- 堆高上限
    local up = UpSign()
    local islands = AllIslands()
    local n = #islands
    local mid = math.floor(n * 0.5) + 1 -- 中央岛序号
    local made = 0 -- 堆数
    for i = 1, math.min(n, mid) do
        local island = islands[i]
        local partner = (i == mid) and island or islands[n + 1 - i] -- 镜像伙伴
        if type(island) == "table" and type(island.top) == "table" and partner ~= nil
            and RandFloat(0, 1, "mcf bw rocks") < chance then
            local w = island.colMax - island.colMin + 1 -- 岛宽
            local platL = math.floor(tonumber(island.plateauL) or island.colMin) - island.colMin -- 平台左缘相对列
            local platR = math.floor(tonumber(island.plateauR) or island.colMax) - island.colMin -- 平台右缘相对列
            local sides = { { 0, platL - 1 }, { platR + 1, w - 1 } } -- 平台外两侧区间
            local s = RandInt(1, 2, "mcf bw rocks side") -- 选中的一侧
            local sLo, sHi = sides[s][1], sides[s][2] -- 该侧区间
            if sHi >= sLo then
                local rw = RandInt(wLo, wHi, "mcf bw rocks w") -- 堆宽
                local rh = RandInt(hLo, hHi, "mcf bw rocks h") -- 堆高
                local j0 = RandInt(sLo, math.max(sLo, sHi - rw + 1), "mcf bw rocks x") -- 堆的起始相对列
                local cells = {} -- 本堆格清单
                for k = 0, rw - 1 do
                    local col = island.colMin + j0 + k -- 目标列
                    local surf = tonumber(island.top[col]) -- 该列地表行
                    if surf ~= nil then
                        for m = 1, rh do
                            cells[#cells + 1] = { col = col, row = surf + up * m, id = blockId }
                        end
                    end
                end
                if StampCells(cells, island, nil) > 0 then made = made + 1 end
                if partner ~= island and StampCells(cells, partner, island) > 0 then made = made + 1 end
            end
        end
    end
    return made
end
-- 地表火把：岛两端边缘列 + 平台外的台阶列，按概率放一支（下方须实心、本格须为空，不占保留列）。
-- 只为左半掷骰，右侧伙伴镜像
function BW.PlaceLamps(cfg)
    if type(cfg) ~= "table" then return 0 end
    local blockId = IdOf(cfg.Block) -- 灯的方块
    if blockId == 0 then return 0 end
    local chance = tonumber(cfg.Chance) or 0.5 -- 成灯概率
    local up = UpSign()
    local islands = AllIslands()
    local n = #islands
    local mid = math.floor(n * 0.5) + 1 -- 中央岛序号
    local made = 0 -- 火把数
    for i = 1, math.min(n, mid) do
        local island = islands[i]
        local partner = (i == mid) and island or islands[n + 1 - i] -- 镜像伙伴
        if type(island) == "table" and type(island.top) == "table" and partner ~= nil then
            local reserved = ReservedCols(island) -- 本岛保留列
            local topRow = math.floor(tonumber(island.topRow) or 0) -- 岛面行
            local cells = {} -- 本岛火把清单
            for col = island.colMin, island.colMax do
                local surf = tonumber(island.top[col]) -- 该列地表行
                local edge = (col == island.colMin) or (col == island.colMax) -- 是否边缘列
                if surf ~= nil and not reserved[col] and (edge or math.floor(surf) ~= topRow)
                    and RandFloat(0, 1, "mcf bw lamp") < chance then
                    cells[#cells + 1] = { col = col, row = surf + up, id = blockId }
                end
            end
            made = made + StampCells(cells, island, nil)
            if partner ~= island then made = made + StampCells(cells, partner, island) end
        end
    end
    return made
end
-- 主题装饰总入口：地形与床都落好之后调用（楼群 / 矿点 / 石堆 / 火把，按主题表有啥做啥）
function BW.DecorateTheme()
    local def = BW.Theme()
    if type(def.Buildings) == "table" then BW.PlaceBuildings(def.Buildings, def.BedRoom) end
    if type(def.Ores) == "table" then BW.PlaceOreSpeckles(def.Ores) end
    if type(def.Rocks) == "table" then BW.PlaceRocks(def.Rocks) end
    if type(def.Lamps) == "table" then BW.PlaceLamps(def.Lamps) end
    return true
end
