-- scripts/terrain/source/05_siege.lua —— 血月筑城地形：全幅大地图（群系拼接）
-- 复用 Terrain.Source 的 runs 数据结构：S.runs[col] = { { startRow, len } }，行号 0 在顶部。
-- 生成策略：由种子哈希决定每列顶面行号（平原平缓、森林起伏、山地陡峭、沙漠沙丘、雪原冷谷），
-- 再按投票 world 档位（random / classic / chaos）挑 2~4 段群系横向拼接；
-- 每列最底行直通地图底部（和波形地形同一口径），保证基岩/深板岩底座一致。
Terrain.Source = Terrain.Source or {}
local S = Terrain.Source
local GridGrid = Grid.Grid

S.MODE_SIEGE = "siege"

-- Lua 5.1 无位运算：逐位求异或（位运算模拟）
local function Bxor(a, b)
    local res, bit = 0, 1
    while a > 0 or b > 0 do
        local x = a % 2
        local y = b % 2
        if x ~= y then res = res + bit end
        a = (a - x) / 2
        b = (b - y) / 2
        bit = bit * 2
    end
    return res
end
-- 确定性整数哈希（同种子所有端一致；不用 math.random）
local function Hash(n)
    n = math.floor(tonumber(n) or 0)
    n = (Bxor(n, 1103515245 + 12345)) % 2147483648
    n = (n * 1103515245 + 12345) % 2147483648
    n = math.floor(n / 65536)
    return math.abs(math.floor(n))
end
local function Hash2(a, b)
    return Hash((tonumber(a) or 0) * 73856093 + (tonumber(b) or 0) * 19349663)
end

-- 群系地表偏移（相对基准行；负 = 更高）
local function BiomeTop(biome, col, seed, amp)
    local h = Hash2(col, seed + 17)
    local slope = (col - 80) / 160.0
    if biome == "mountain" then
        local peak = math.abs(math.sin((col + (seed % 41)) * 0.16))
        return -amp - math.floor(peak * amp * 2.6 + 0.5)
    elseif biome == "desert" then
        local dune = math.sin((col + (seed % 23)) * 0.30)
        return math.floor(dune * amp * 0.55)
    elseif biome == "snow" then
        local valley = math.cos((col + (seed % 31)) * 0.22)
        return -math.floor(amp * 0.5) + math.floor(valley * amp * 0.7)
    elseif biome == "forest" then
        local wave = math.sin((col + (seed % 19)) * 0.42) + math.sin((col + seed) * 0.17)
        return math.floor(wave * amp * 0.55)
    else -- plains
        return math.floor(slope * amp * 0.8 + ((h % 3) - 1))
    end
end

local function PickBiomes(seed, worldStyle)
    local kinds = {
        classic = { "plains", "forest", "plains", "forest" },
        chaos = { "desert", "snow", "mountain", "desert", "mountain" },
    }
    local randomSets = {
        { "plains", "forest" },
        { "plains", "forest", "desert" },
        { "forest", "mountain" },
        { "plains", "snow", "mountain" },
        { "desert", "snow", "forest" },
    }
    if worldStyle == "classic" then return kinds.classic end
    if worldStyle == "chaos" then return kinds.chaos end
    return randomSets[1 + (Hash(seed + 7) % #randomSets)]
end

-- 生成整张地图的地形段
function S.GenerateSiege(seed, worldStyle)
    seed = math.floor(tonumber(seed) or 0)
    S.seed = seed
    S.mode = S.MODE_SIEGE
    S.waveStyle = tostring(worldStyle or "random")
    S.reliefRatio = 0.22
    S.runs = {}
    S.cellCount = 0
    S.generated = true
    local columns = tonumber(GridGrid.columns) or 160
    local rows = tonumber(GridGrid.rows) or 96
    local stepRow = S.stepRow or 1
    if stepRow == 0 then stepRow = 1 end
    S.stepRow = stepRow
    local top0 = math.floor(rows * 0.62)
    local amp = 2
    if worldStyle == "chaos" then amp = 4 end
    local biomes = PickBiomes(seed, S.waveStyle)
    local segCount = math.max(1, #biomes)
    local segWidth = columns / segCount
    local tops = {}
    local total = 0
    for col = 0, columns - 1 do
        local seg = math.floor(col / segWidth) + 1
        if seg > segCount then seg = segCount end
        local biome = biomes[seg] or "plains"
        local edge = 0
        -- 群系交界 6 列做线性过渡，避免垂直断崖
        local segStart = (seg - 1) * segWidth
        local segEnd = seg * segWidth
        if col - segStart < 6 and seg > 1 then
            edge = (6 - (col - segStart)) / 6
        end
        local topRow = top0 + BiomeTop(biome, col, seed, amp)
        if edge > 0 then
            local prev = biomes[seg - 1] or biome
            local prevTop = top0 + BiomeTop(prev, col, seed, amp)
            topRow = math.floor(topRow * (1 - edge) + prevTop * edge + 0.5)
        end
        if topRow < 6 then topRow = 6 end
        if topRow > rows - 12 then topRow = rows - 12 end
        tops[col] = topRow
    end
    -- 相邻列高差限速：普通 ≤ 1 格（缓坡），混乱群系 ≤ 2 格（更陡）
    local maxSlope = (worldStyle == "chaos") and 2 or 1
    for col = 1, columns - 1 do
        if tops[col] > tops[col - 1] + maxSlope then tops[col] = tops[col - 1] + maxSlope end
        if tops[col] < tops[col - 1] - maxSlope then tops[col] = tops[col - 1] - maxSlope end
    end
    for col = columns - 2, 0, -1 do
        if tops[col] > tops[col + 1] + maxSlope then tops[col] = tops[col + 1] + maxSlope end
        if tops[col] < tops[col + 1] - maxSlope then tops[col] = tops[col + 1] - maxSlope end
    end
    local bottom
    if stepRow > 0 then bottom = rows - 1 else bottom = 0 end
    S.boundTop, S.boundBottom = nil, nil
    S.topMin, S.topMax = nil, nil
    for col = 0, columns - 1 do
        local topRow = tops[col]
        local len
        if stepRow > 0 then len = bottom - topRow + 1 else len = topRow - bottom + 1 end
        if len < 1 then len = 1 end
        S.runs[col] = { { startRow = topRow, len = len } }
        total = total + len
        if S.topMin == nil or topRow < S.topMin then S.topMin = topRow end
        if S.topMax == nil or topRow > S.topMax then S.topMax = topRow end
        if S.boundTop == nil or topRow < S.boundTop then S.boundTop = topRow end
        if S.boundBottom == nil or bottom > S.boundBottom then S.boundBottom = bottom end
    end
    S.minCol = 0
    S.maxCol = columns - 1
    S.cellCount = total
    S.depthAvg = math.floor(total / math.max(1, columns))
    S.biomes = biomes
    return true
end

-- 查询：某列的地表顶行（无数据返回 nil）
function S.SiegeTop(col)
    local runs = S.runs and S.runs[col]
    if runs ~= nil and runs[1] ~= nil then return runs[1].startRow end
    return nil
end