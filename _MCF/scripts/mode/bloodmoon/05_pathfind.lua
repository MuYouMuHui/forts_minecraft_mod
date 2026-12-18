-- scripts/mode/bloodmoon/05_pathfind.lua —— 方块网格寻路（BFS，4 向 + 1 格跳跃）
-- 网格行号 0 在顶部，地表在 mid 行；可站格 = 本格非实心且下方有支撑（或可跳起）。
-- 结果按 (mobId, 目标格列, 帧桶) 缓存 15 帧，避免每帧全量 BFS。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
B.pathCache = B.pathCache or {}

-- 实心判定（可注入测试覆盖：B.blockProbe = function(col,row) return bool end）
function B.SolidAt(col, row)
    if type(B.blockProbe) == "function" then return B.blockProbe(col, row) == true end
    return B.IsSolid(col, row)
end

-- 可站：本格不是实心，且下方一格是实心（没有地面就当作可走但会下落的通道，仅限起点）
local function Standable(col, row)
    local rows = B.Rows()
    local cols = B.Cols()
    if col < 1 or col > cols - 2 or row < 1 or row > rows - 2 then return false end
    if B.SolidAt(col, row) then return false end
    if B.SolidAt(col, row + 1) then return true end
    -- 允许向上跳一格：脚下 2 格是实心也算可站（跳跃节点）
    return B.SolidAt(col, row + 2)
end

-- 找从 (sc,sr) 到 (tc,tr) 的下一步格；返回 nextCol, nextRow, found(bool)
-- maxNodes 限制展开数，避免大图卡帧
function B.FindNextStep(sc, sr, tc, tr, maxNodes)
    local cols = B.Cols()
    local rows = B.Rows()
    sc = math.floor(tonumber(sc) or 0)
    sr = math.floor(tonumber(sr) or 0)
    tc = math.floor(tonumber(tc) or sc)
    tr = math.floor(tonumber(tr) or sr)
    if sc < 1 then sc = 1 end
    if sc > cols - 2 then sc = cols - 2 end
    if sr < 1 then sr = 1 end
    if sr > rows - 2 then sr = rows - 2 end
    -- 目标列夹紧
    if tc < 1 then tc = 1 end
    if tc > cols - 2 then tc = cols - 2 end
    local key = string.format("%d,%d>%d,%d", sc, sr, tc, tr)
    local budget = (tonumber(maxNodes) or 260)
    local head, tail = 1, 1
    local qc, qr, qp = { sc }, { sr }, { 0 }
    local seen = { [sr * 4096 + sc] = true }
    local bestCol, bestRow, bestDist = sc, sr, math.abs(tc - sc)
    local goalIdx = nil
    while head <= tail and head <= budget do
        local c = qc[head]
        local r = qr[head]
        local parent = qp[head]
        if c == tc and math.abs(r - tr) <= 1 then
            goalIdx = head
            break
        end
        local dist = math.abs(tc - c)
        if dist < bestDist or (dist == bestDist and math.abs(r - tr) < math.abs(bestRow - tr)) then
            bestDist = dist
            bestCol, bestRow = c, r
            -- 记录首次到达该"最靠近列"的节点，用它回溯第一步
            if dist < math.abs(tc - sc) or (dist == math.abs(tc - sc) and c ~= sc) then
                B._bestParent = { c = c, r = r, p = parent }
            end
        end
        -- 邻居：左右同层 / 上 1 跳 / 下 1 落
        local neighbors = {
            { c + 1, r }, { c - 1, r },
            { c + 1, r - 1 }, { c - 1, r - 1 },
            { c, r - 1 },
            { c + 1, r + 1 }, { c - 1, r + 1 },
        }
        for i = 1, #neighbors do
            local nc, nr = neighbors[i][1], neighbors[i][2]
            local id = nr * 4096 + nc
            if not seen[id] and Standable(nc, nr) then
                seen[id] = true
                tail = tail + 1
                qc[tail], qr[tail], qp[tail] = nc, nr, head
            end
        end
        head = head + 1
    end
    if goalIdx == nil then
        -- 没找到目标就朝最靠近目标的已探索节点走
        local node = B._bestParent
        if node == nil then
            -- 直线朝目标列：要求相邻格可站
            local dir = (tc > sc) and 1 or ((tc < sc) and -1 or 0)
            if dir ~= 0 and Standable(sc + dir, sr) then return sc + dir, sr, false end
            if dir ~= 0 and Standable(sc + dir, sr - 1) then return sc + dir, sr - 1, false end
            return sc, sr, false
        end
        -- 回溯到第一步
        local cur = node
        local guard = 0
        while cur.p ~= nil and cur.p ~= 0 and guard < 600 do
            local pc, pr = qc[cur.p], qr[cur.p]
            if pc == sc and pr == sr then break end
            cur = { c = pc, r = pr, p = qp[cur.p] }
            guard = guard + 1
        end
        return cur.c, cur.r, false
    end
    -- 回溯到第一步
    local cur = goalIdx
    local guard = 0
    while guard < 600 do
        local p = qp[cur]
        if p == 0 then break end
        if qc[p] == sc and qr[p] == sr then break end
        cur = p
        guard = guard + 1
    end
    return qc[cur], qr[cur], true
end

-- 带缓存的下一步（世界坐标输入；返回 nextX, found）
function B.StepToward(mobId, x, y, tx, ty, frame, maxNodes)
    local sc, sr = B.CellOf(x, y)
    local tc, tr = B.CellOf(tx, ty)
    if sc == nil or tc == nil then return nil, false end
    local bucket = math.floor((tonumber(frame) or 0) / 15)
    local key = tostring(mobId) .. ":" .. tostring(tc) .. ":" .. tostring(bucket)
    local cached = B.pathCache[key]
    local nc, nr, found
    if cached ~= nil and cached.sc == sc and cached.sr == sr then
        nc, nr, found = cached.nc, cached.nr, cached.found
    else
        nc, nr, found = B.FindNextStep(sc, sr, tc, tr, maxNodes)
        B.pathCache[key] = { sc = sc, sr = sr, nc = nc, nr = nr, found = found, frame = frame }
    end
    local nx = B.WorldOf(nc, nr)
    if nx == nil then return nil, false end
    return nx, found
end

-- 清理过期缓存（每 2 秒由 Update 调一次即可）
function B.PrunePathCache(frame)
    local f = tonumber(frame) or 0
    local keep = {}
    for k, v in pairs(B.pathCache) do
        if type(v) == "table" and f - (tonumber(v.frame) or 0) < 90 then keep[k] = v end
    end
    B.pathCache = keep
end

-- 离线自测：构造 10x8 平台 + 中间一堵 3 格高墙的假网格，验证会绕墙 / 朝目标走
function B.SelfTestPathfind()
    local cols, rows = 12, 8
    local savedCols, savedRows = B.Cols, B.Rows
    B.Cols = function() return cols end
    B.Rows = function() return rows end
    local solid = {}
    for c = 0, cols - 1 do
        for r = 0, rows - 1 do
            if r >= 5 then solid[r * 4096 + c] = true end
        end
    end
    -- 墙：col=5，r=2..4
    for r = 2, 4 do solid[r * 4096 + 5] = true end
    local oldProbe = B.blockProbe
    B.blockProbe = function(c, r) return solid[r * 4096 + c] == true end
    local nc, nr, found = B.FindNextStep(2, 4, 9, 4, 300)
    B.blockProbe = oldProbe
    B.Cols = savedCols
    B.Rows = savedRows
    local ok = (nc ~= 2 or nr ~= 4) and nc ~= nil
    B.Log("selftest pathfind next=" .. tostring(nc) .. "," .. tostring(nr) .. " found=" .. tostring(found))
    return ok, nc, nr, found
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_pathfind"] = true
return B