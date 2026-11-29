local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
-- 玩家初始点 / 物资生成点 / 村民位置的 3x3 区域不再禁止放置方块。
-- 开关在 config/mode.lua 的 BedWars.ProtectZoneEnabled，现值 false：
-- BW.ProtectEnabled() 为假 → PlaceBlocked 恒返回"允许"、BuildProtectZones
-- 只清表不建表、EnsureProtect 整段跳过（每帧零开销）。
-- 下面这套几何 / 建表 / 自愈代码整段保留，改回 true 即复活。
-- 为什么中心格要写进共同 data：
-- · 这三个点全部由生成阶段的几何算出来（岛的列区间 + 岛的 home 朝向），
-- 各端算出来必然一致；但放置判定发生在"本地预检"和"共同落地"两处，
-- 两边必须读**同一份**区域，否则会出现"本地能放、共同事件被拒"
-- （方块闪一下又消失）或者反过来。
-- · 于是 PostGenerate 在共同帧里算一次，写进：
-- data.mcfBWProtect = { radius = 1, v = <版本>, cells = { { col=, row=, kind= }, ... } }
-- cells 顺序固定（先出生点、再物资点、最后村民），任何端读到的都是同一串。
-- 旧存档里存着的仍是按老算法算出来的格子。读到 v 不等于当前版本就整张
-- 丢掉重建，否则升级了的玩家会一直沿用错位的保护区。
-- 自愈：重进 / 中途加入时这张表跟着 data 回来；旧存档没有这个字段时，
-- BW.EnsureProtect 每物理帧问一次，用 data.mcfBWSpawns / mcfBWIslands /
-- mcfBWVillagers 里已经存好的共同坐标按同一套公式重建（纯几何、无随机）。
BW.PROTECT_VERSION = 2  -- 2 = 中心格改为"往天空侧微推 1/64 格再取格"
function BW.ProtectEnabled()  -- 区域保护总开关（config/mode.lua 的 BedWars.ProtectZoneEnabled）
    local cfg = Cfg()
    return cfg.ProtectZoneEnabled ~= false
end
function BW.ProtectRadius()  -- 保护半径（格）：1 = 3x3，2 = 5x5
    local cfg = Cfg()
    local n = math.floor(tonumber(cfg.ProtectZoneRadius) or 1)
    if n < 0 then n = 0 end
-- 上限兜底：半径再大就不是"保护出生点"，而是把整座岛封死了
    if n > 8 then n = 8 end
    return n
end
-- 世界纵轴符号（+1 = y 变大是往上），与 bedwars 其它地方同一口径
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok then
            local n = tonumber(sign)
            if n ~= nil and n ~= 0 then return n end
        end
    end
    return 1
end
-- 用共同数据里已经存好的家岛坐标顶上 —— 复活点仍然落回本队基地，
-- 绝不回落到生存对抗的"按地图 X 轴百分比分区"公式。
-- · 数据来源按可靠性排序（都是共同数据，各端同结果）：
-- ① data.mcfBWSpawns —— PostGenerate 存下的家岛**岛心**出生坐标
-- { x, y, team }（带 data.mcfBWSpawnVer 版本号），拆床也不会清，首选；
-- ② data.mcfBeds —— 本队两格床反推岛心（床两格中点 + 2.5 格 +
-- 床格高度反推岛面），与 SpawnPointFor 的几何同一套口径；
-- ③ data.mcfBWSpawns（版本号对不上的老坐标 = 床位）—— 最后的兜底，
-- 总比回落到通用分区公式强。虽然是老算法，人至少还在本队基地里。
-- · 多人同岛的 lane 横向错开与 SpawnPointFor 完全一致（只往"前"错开）。
-- 返回 nil = 三条来源都拿不到（调用方回退到通用分区）。
function BW.HomeSpawnFallback(teamId, lane, lanes)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    t = (math.floor(t) % 2 == 1) and 1 or 2
    local gg = GridGrid()
    local unit = (gg ~= nil and tonumber(gg.cellSize)) or 128
    local originX = (gg ~= nil and tonumber(gg.originX)) or 0
    local originY = (gg ~= nil and tonumber(gg.originY)) or 0
    local x, y = nil, nil
    local staleX, staleY = nil, nil
    -- ① 家岛出生点（PostGenerate 写死的共同坐标）
    -- ★ 只认"当前出生点算法"写下的那一份：升级前的老存档里同一字段存的是
    -- "床位出生点"（v1），照用会让人继续复活在床上 —— 那种坐标只留作
    -- 最后兜底（下面 ② 也拿不到时用），绝不优先。
    local spawns = (type(data) == "table") and data.mcfBWSpawns or nil
    local freshSpawn = (type(data) == "table")
        and (tonumber(data.mcfBWSpawnVer) == BW.SPAWN_VERSION)
    if type(spawns) == "table" then
        for i = 1, #spawns do
            local s = spawns[i]
            if type(s) == "table" and math.floor(tonumber(s.team) or 0) == t then
                if freshSpawn then
                    x, y = tonumber(s.x), tonumber(s.y)
                    break
                end
                if staleX == nil then
                    staleX, staleY = tonumber(s.x), tonumber(s.y)
                end
            end
        end
    end
    -- ② 床格反推岛心：床拆掉之后 data.mcfBeds 里就没有这一队了，所以只当次选。
    -- ★ 与 SpawnPointFor 同一套几何：床占"岛心 ∓3 / ∓2"两格（1 队后 = 西、
    -- 2 队后 = 东），所以 岛心 = 床两格中点 + 2.5 格（朝"前"）。
    -- 出生点落在岛心，不再落在床上。
    if x == nil or y == nil then
        local beds = (type(data) == "table") and data.mcfBeds or nil
        local lo, hi, row = nil, nil, nil
        if type(beds) == "table" then
            for _, entry in pairs(beds) do
                if type(entry) == "table" and math.floor(tonumber(entry.team) or 0) == t then
                    local c = tonumber(entry.col)
                    local r = tonumber(entry.row)
                    if c ~= nil then
                        c = math.floor(c)
                        if lo == nil or c < lo then lo = c end
                        if hi == nil or c > hi then hi = c end
                    end
                    if r ~= nil and row == nil then row = math.floor(r) end
                end
            end
        end
        if lo ~= nil and hi ~= nil and row ~= nil then
            local dir = (t == 2) and -1 or 1
            local mid = math.floor((lo + hi) * 0.5 + 2.5 * dir)
            x = originX + (mid + 0.5) * unit
            -- 床坐在岛面上方一格：床格的底面就是岛面（与 BW.IslandWorld 同一口径），
            -- 再抬 0.7 格站上岛面（不再是床面）。
            local surface = (UpSign() > 0) and (originY + row * unit)
                or (originY + (row + 1) * unit)
            y = surface + unit * 0.7
        end
    end
    -- ③ 最后兜底：老存档里的床位出生点也总比"回落到通用分区公式"强
    -- （那会把人扔到生存对抗的位置，见调用点注释）。
    if x == nil or y == nil then
        x, y = staleX, staleY
    end
    if x == nil or y == nil then return nil end
    -- 多人同岛：与 SpawnPointFor 一样只往"前"错开（绝不会因为 lane 偏到床上）
    local dir = (t == 2) and -1 or 1
    local off = BW.SpawnColOffset(lane, lanes)
    if off ~= 0 then x = x + dir * off * unit end
    return x, y
end
-- 世界坐标 -> 中心格（越界返回 nil）：三个点都按"它实际站着 / 产出物品的那一格"取
-- ★ 这里必须先把探测点往天空方向推一点点，不能直接拿原始 y 去换算：
-- 物资点与村民的 y 来自 BW.ColTopY，那是**地表上表面**的坐标 —— 正好压在
-- "脚下那块实心方块"和"人站的那格空气"的格线上。CellFromWorld 是
-- floor((y - originY) / cellSize)，压在格线上的值一旦被浮点舍入到略小于
-- 整数，就会 floor 到下面那一格（实心方块里），
-- 表现为"保护区整体偏下了一格"：3x3 里有一行白白落在挖不动的实心地形里，
-- 真正该保护的那行空气反而漏在外面。
-- 位移取 1/64 格（二进制可精确表示）：比浮点误差（约 1e-14 格）大 12 个
-- 数量级，又远小于"出生点本身高出地表 0.7 格"这个余量 —— 后者推完仍停在
-- 同一格（0.7 + 0.0156 = 0.716），不会把中心格顶到上一格去。
local function CenterCell(x, y)
    local gg = GridGrid()
    if gg == nil or type(gg.CellFromWorld) ~= "function" then return nil end
    local px, py = tonumber(x), tonumber(y)
    if px == nil or py == nil then return nil end
    local unit = tonumber(gg.cellSize) or 128
    if unit <= 0 then unit = 128 end
    local up = UpSign()
    local ok, col, row = MCF_Invoke(gg.CellFromWorld, px, py + up * unit * (1 / 64))
    if not ok or col == nil or row == nil then return nil end
    col, row = math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0)
-- 兜底：万一推完仍落在整格里（地形台阶 / 有人在这里放了方块），沿天空方向再让 1~2 格。
-- 保护区的中心必须是"人能够站的那一格"，绝不能是脚底下那块实心方块。
-- ★ 判定用 SolidHeight >= 1（整格方块），绝不能用 Blocks.IsSolid：
-- 床是 0.5 高的半格方块，IsSolid 对它为真 —— 出生点正好在床上，
-- 用 IsSolid 会把人从"床那一格"一路推到床上面那一格，反而偏高一格。
-- 半格方块（床 / 台阶）是人能站进去的，不构成"埋在地下"。
    local function Buried(c, r)
        if type(Blocks) ~= "table" then return false end
        if type(Blocks.SolidHeight) == "function" then
            local okH, h = MCF_Invoke(Blocks.SolidHeight, c, r)
            local n = okH and tonumber(h) or nil
            return n ~= nil and n >= 1
        end
        local okS, solid = MCF_Invoke(Blocks.IsSolid, c, r)
        return okS and solid == true
    end
    if type(gg.InRange) == "function" then
        for _ = 1, 2 do
            if not Buried(col, row) then break end
            local nextRow = row + up
            if not gg.InRange(col, nextRow) then break end
            row = nextRow
        end
    end
    return col, row
end
-- 追加一个中心格（去重：窄岛上村民可能和铁发生器落在同一格）
-- x / y 缺失或不是数字时整条跳过：绝不能把"没有坐标"折算成 0 ——
-- 那会在地图最左下角凭空圈出一块保护区的假象。
local function AddZone(cells, seen, x, y, kind)
    local px, py = tonumber(x), tonumber(y)
    if px == nil or py == nil then return false end
    if px ~= px or py ~= py then return false end
    local col, row = CenterCell(px, py)
    if col == nil or row == nil then return false end
    local key = tostring(col) .. ":" .. tostring(row)
    if seen[key] == true then return false end
    seen[key] = true
    cells[#cells + 1] = { col = col, row = row, kind = tostring(kind or "") }
    return true
end
-- 按当前共同数据重建保护区域表（幂等、纯几何）；返回写进去的格数
-- ProtectZoneEnabled = false 时只清表、不建表，直接返回 0。
function BW.BuildProtectZones()
    if type(data) ~= "table" then return 0 end
    if not BW.ProtectEnabled() then
        data.mcfBWProtect = nil
        return 0
    end
    local cells, seen = {}, {}
-- 1) 玩家初始点：每座家岛一个（两队各一个，正好是玩家出生时站的那一格）
-- 优先读 PostGenerate 存下的共同坐标；旧存档没有时才回退到岛表现算。
    local spawns = data.mcfBWSpawns
    if type(spawns) == "table" and #spawns > 0 then
        for i = 1, #spawns do
            local s = spawns[i]
            if type(s) == "table" then
                AddZone(cells, seen, s.x, s.y, "spawn")
            end
        end
    else
        local islands = BW.Islands()
        for i = 1, #islands do
            local island = islands[i]
            if type(island) == "table" and island.kind == "home" then
-- 复用出生点公式（lane=0 / lanes=1 = 不偏移的正中那个点）：
-- "保护哪一格"和"人实际站在哪一格"永远是同一套算法。
                local team = math.floor(tonumber(island.home) or 0)
                if team > 0 then
                    local ok, x, y = MCF_Invoke(BW.SpawnPointFor, nil, team, 0, 1)
                    if ok and x ~= nil and y ~= nil then
                        AddZone(cells, seen, x, y, "spawn")
                    end
                end
            end
        end
    end
-- 2) 物资生成点：每座岛一个（data.mcfBWIslands 里存着落矿点的世界坐标）
    local gens = data.mcfBWIslands
    if type(gens) == "table" then
        for i = 1, #gens do
            local g = gens[i]
            if type(g) == "table" then
                AddZone(cells, seen, g.x, g.y, "generator")
            end
        end
    end
-- 3) 村民位置：只有家岛有（data.mcfBWVillagers 里存着村民站的世界坐标）
    local shops = data.mcfBWVillagers
    if type(shops) == "table" then
        for i = 1, #shops do
            local v = shops[i]
            if type(v) == "table" then
                AddZone(cells, seen, v.x, v.y, "villager")
            end
        end
    end
    data.mcfBWProtect = { radius = BW.ProtectRadius(), cells = cells, v = BW.PROTECT_VERSION }
    BW.protectKey = nil  -- 建成之后清掉重试标记：下一局的输入与上一局可能完全一样
    LogBoth("bedwars: protect zones " .. tostring(#cells),
        L"[MCF] 起床战争: 保护区域 ", #cells, L" 处")
    return #cells
end
-- 自愈：缺表就重建（每物理帧调用一次，代价只是几个 table 判断）
-- lastKey 是"上次拿什么输入建的"：万一某局一个有效中心格都算不出来
-- （坐标异常 / 岛表还没填），不要每帧都重建一遍 —— 输入没变就跳过，
-- 等布点把新数据写进来（key 变了）再试一次。
function BW.EnsureProtect()
    if type(data) ~= "table" then return false end
    if not BW.ProtectEnabled() then
        if data.mcfBWProtect ~= nil then data.mcfBWProtect = nil end
        BW.protectKey = nil
        return false
    end
    local zones = data.mcfBWProtect
    if type(zones) == "table" and type(zones.cells) == "table" and #zones.cells > 0 then
-- 只丢表不重建也够用（后面本来就走重建路径），这里直接置空让它继续往下走。
        if tonumber(zones.v) == BW.PROTECT_VERSION then return false end
        data.mcfBWProtect = nil
        BW.protectKey = nil
        zones = nil
    end
-- 生成还没跑完（连岛表都没有）：先不建。空表会被当成"这里随便放"，
-- 不如让 PlaceBlocked 明确返回"没有保护数据"（= 不拦），等布点那一帧再补。
    if type(data.mcfBWIslands) ~= "table" or #data.mcfBWIslands == 0 then return false end
    local key = tostring(type(data.mcfBWSpawns) == "table" and #data.mcfBWSpawns or -1)
        .. "/" .. tostring(#data.mcfBWIslands)
        .. "/" .. tostring(type(data.mcfBWVillagers) == "table" and #data.mcfBWVillagers or -1)
    if BW.protectKey == key then return false end
    BW.protectKey = key
    return BW.BuildProtectZones() > 0
end
-- 这一格在不在任一保护区域里（半径内）；命中时第二个返回值是那个区域记录
-- radiusOverride：显式半径（默认用共同 data 里生成时定下的那个，保证各端同判）
function BW.IsProtectedCell(col, row, radiusOverride)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return false end
    local zones = (type(data) == "table") and data.mcfBWProtect or nil
    if type(zones) ~= "table" or type(zones.cells) ~= "table" then return false end
-- （EnsureProtect 每帧都会把它丢掉重建，下一帧就是新表）。
    if tonumber(zones.v) ~= BW.PROTECT_VERSION then return false end
    local radius = math.floor(tonumber(radiusOverride) or tonumber(zones.radius) or 1)
    if radius < 0 then radius = 0 end
    c, r = math.floor(c), math.floor(r)
    local list = zones.cells
    for i = 1, #list do
        local zone = list[i]
        if type(zone) == "table" then
            local zc = tonumber(zone.col)
            local zr = tonumber(zone.row)
            if zc ~= nil and zr ~= nil
                and math.abs(c - math.floor(zc)) <= radius
                and math.abs(r - math.floor(zr)) <= radius then
                return true, zone
            end
        end
    end
    return false
end
-- 放置规则（起床战争）：返回 nil = 允许；返回字符串 = 拒绝原因。
-- 第一行就直接
-- 返回 nil，判定还在、表还能建，但永远不拦人。
-- 调用点四处，全部问同一份 data.mcfBWProtect：
-- · blocks/mining.lua 的 CanPlaceAt —— 本地预检（鼠标选框也走它）
-- · blocks/bed.lua 的 CanPlaceAt —— 床占两格，两格都得过关
-- · actions_sync.lua 的共同落地 —— 最终裁决
-- · blocks/bucket.lua 的倾倒 —— 倒液体也算放方块
function BW.PlaceBlocked(col, row, name)
    if not BW.ProtectEnabled() then return nil end
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return nil end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return nil end
-- name 只是留个口子（以后要按方块类型区别对待时用），当前一律拦
    if BW.IsProtectedCell(col, row) then return "bedwars_protected_zone" end
    return nil
end
-- 死亡掉落档位：本局是否强制"清空背包 + 零掉落"（config/mode.lua 的 DeathClearNoDrop）
function BW.DeathClearEnabled()
    local cfg = Cfg()
    return cfg.DeathClearNoDrop ~= false
end
-- 把"清空背包 + 零掉落"落成本局的死亡掉落档位（幂等；PrepareMode 与每帧自愈都用它）
function BW.ApplyDeathClear()
    if not BW.DeathClearEnabled() then return false end
    if type(Grid.DeathDropVote) == "table"
        and type(Grid.DeathDropVote.Apply) == "function" then
        MCF_Invoke(Grid.DeathDropVote.Apply, "clear")
        return true
    end
    if type(data) == "table" then
        data.mcfDeathDropMode = "clear"
        return true
    end
    return false
end
