-- scripts/mode/bloodmoon/05_pathfind.lua —— 血月筑城寻路：走 / 上台阶 / 下落 / 挖穿 / 垫桥 / 搭高
-- 动作口径（每个动作的 (c,r) 都是"到达后脚所在的格"）：
--   walk 平走、stepup 上一格、fall 下落、dig 挖 1x2、place 垫一格、tower 脚下垫一格把自己抬上去。
-- 约束：place / tower 都消耗随身泥土，所以搜索把"已用几块"当成状态里的一维，
-- 保证一条计划里的垫方块数不超过这只怪身上带的泥土（不然垫到一半就没料了）。
-- 代价单位是"格"：平走 10 ≈ 一格；挖一格 12 + 方块血/3；垫一格 26；搭高一格 34；下落每格 6。
-- 桶队列 + 整数代价，无 math.random，各端同帧同结果；计划只存本地表，不进 data。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
B.plans = B.plans or {}
B.planMiss = B.planMiss or {}
B.aiState = B.aiState or {}
B.pathCache = B.pathCache or {}
B.budget = B.budget or { frame = -1, count = 0 }
-- 不可挖的方块（地形底壳 / 屏障 / 液体 / 蛛网）：挖不穿也不当作可穿行
local NO_DIG = {
    bedrock = true, barrier = true, void = true,
    water = true, lava = true, cobweb = true,
}
-- 寻路数值（config/bloodmoon.lua 的 BM.AI.Path；缺项走这里的兜底）
local PATH_DEFAULT = {
    WalkCost = 10, StepUpCost = 16, FallCost = 6,
    DigBaseCost = 12, DigHpDiv = 3, PlaceCost = 26, TowerCost = 34,
    BuilderDiscount = 0.5,
    MaxFall = 3, MaxFallHigh = 10,
    MaxCost = 900, MaxNodes = 200, MaxPlanActions = 72,
    ClimbHeuristicCost = 6, DetourMaxCost = 2000, DetourMaxNodes = 1000,
    EscapeSearchesPerFrame = 1, PartialRetryFrames = 25,
    PlanFrames = 150, MaxDigDepth = 8, SearchesPerFrame = 2, MaxPlaces = 6,
    RetryFrames = 40, TargetSlackCells = 2, ProtectPlaced = true,
}
local function PathCfg()
    local cfg = B.Config()
    local ai = type(cfg) == "table" and cfg.AI or nil
    local p = (type(ai) == "table" and type(ai.Path) == "table") and ai.Path or {}
    local out = {}
    for k, v in pairs(PATH_DEFAULT) do
        local n = tonumber(p[k])
        out[k] = (n ~= nil) and n or v
    end
    return out
end
-- 状态键：格 (c,r) + 已用泥土块数 p，一起压成整数（c < 512、r < 512、p <= 8）
local function PackKey(c, r, p)
    return ((r * 512) + c) * 16 + p
end
-- 世界纵轴符号：+1 = 世界 y 向上；普通 Forts 地图 -1（越往下 y 越大）
function B.UpSign()
    local C = (type(MCFActors) == "table") and MCFActors.Control or nil
    if type(C) == "table" then
        local s = tonumber(C.UpSign)
        if s == 1 or s == -1 then return s end
        if type(C.Up) == "function" then
            local ok, v = pcall(C.Up)
            if ok and (v == 1 or v == -1) then return v end
        end
    end
    if type(mcf_api_GetUpSign) == "function" then
        local ok, v = pcall(mcf_api_GetUpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return -1
end
-- 实心判定（可注入测试覆盖：B.blockProbe = function(col,row) return bool end）
function B.SolidAt(col, row)
    if type(B.blockProbe) == "function" then return B.blockProbe(col, row) == true end
    return B.IsSolid(col, row)
end
-- 脚所在格：脚底坐标先沿"上"缩 2% 格（和 rig/control 的 BodyOverlapsBlock 同一口径），
-- 若仍落在实心格里、而上一格是空的，就再上移一格，兜住"脚正好压格线"的浮点边界
function B.FeetCell(x, y)
    local unit = B.Unit()
    local up = B.UpSign()
    local col, row = B.CellOf(x, (tonumber(y) or 0) + up * unit * 0.02)
    if col == nil then return nil, nil end
    if B.SolidAt(col, row) and not B.SolidAt(col, row - 1) then row = row - 1 end
    return col, row
end
-- 某格中心的世界 x（动作里只需要横向落点）
function B.CellCenterX(col)
    local x = B.WorldOf(col, 0)
    return x
end
-- 视线：两格之间（含头、脚两行）没有任何实心方块挡着才算通
function B.LineClear(c1, r1, c2, r2)
    if c1 == nil or c2 == nil or r1 == nil or r2 == nil then return false end
    local a, b = math.floor(c1), math.floor(c2)
    if a > b then a, b = b, a end
    local lo = math.min(math.floor(r1), math.floor(r2)) - 1
    local hi = math.max(math.floor(r1), math.floor(r2))
    for c = a, b do
        for r = lo, hi do
            if B.SolidAt(c, r) then return false end
        end
    end
    return true
end
-- 单次填充格子的名字与实心缓存：避免实心/名字各查一次引擎接口
local function FillCell(s, c, r)
    local k = r * 4096 + c
    local name = ""
    if type(B.blockProbe) == "function" then
        name = (B.blockProbe(c, r) == true) and "solid" or ""
    elseif type(Grid.Api) == "table" and type(Grid.Api.GetBlockAt) == "function" then
        local ok, res = pcall(Grid.Api.GetBlockAt, c, r)
        if ok and type(res) == "table" and res.ok then name = tostring(res.data or "") end
    else
        name = tostring(B.BlockNameAt(c, r) or "")
    end
    if name == "" or name == "air" then
        s.names[k] = ""
        s.solid[k] = false
    else
        s.names[k] = name
        s.solid[k] = true
    end
end
-- 搜索用的格子快照：同一次搜索里每格只查一次引擎，名字与实心状态共用结果
local function CellSolid(s, c, r)
    local k = r * 4096 + c
    local v = s.solid[k]
    if v == nil then
        FillCell(s, c, r)
        v = s.solid[k]
    end
    return v == true
end
local function CellName(s, c, r)
    local k = r * 4096 + c
    local v = s.names[k]
    if v == nil then
        FillCell(s, c, r)
        v = s.names[k] or ""
    end
    return v
end
local function CellAir(s, c, r)
    local name = CellName(s, c, r)
    return name == "" or name == "air"
end
-- 身体两格高：脚格 + 头格都要空
local function Fits(s, c, r)
    if CellSolid(s, c, r) then return false end
    return not CellSolid(s, c, r - 1)
end
local function Supported(s, c, r)
    return CellSolid(s, c, r + 1)
end
-- 某格是否是怪物放置的方块（查共享登记表并与当前方块名核对；被玩家替换或清掉的不算）
function B.IsMobPlacedBlock(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return false end
    local st = (type(B.Shared) == "function") and B.Shared(false) or nil
    local map = (type(st) == "table") and st.bmMobBlocks or nil
    if type(map) ~= "table" then return false end
    local key = tostring(math.floor(col)) .. "," .. tostring(math.floor(row))
    local name = map[key]
    if type(name) ~= "string" or name == "" then return false end
    local cur = B.BlockNameAt(col, row)
    if cur ~= nil and cur ~= "" and cur ~= name then return false end
    return true
end
-- 某块怪物放置方块是谁放的（按放置共同事件写入的共享登记读取，读不到返回 nil）
function B.MobPlacedOwner(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return nil end
    local st = (type(B.Shared) == "function") and B.Shared(false) or nil
    local map = (type(st) == "table") and st.bmMobBy or nil
    if type(map) ~= "table" then return nil end
    local v = map[tostring(math.floor(col)) .. "," .. tostring(math.floor(row))]
    return type(v) == "string" and v ~= "" and v or nil
end
-- 能否拆某格上的怪物放置块：普通模式一律不拆；解锁模式只拆别的僵尸放的，绝不拆自己垫的
function B.CanMobDigCell(col, row, mobId, allowMobDig)
    if not B.IsMobPlacedBlock(col, row) then return true end
    if allowMobDig ~= true then return false end
    local owner = B.MobPlacedOwner(col, row)
    if owner ~= nil and mobId ~= nil and tostring(owner) == tostring(mobId) then return false end
    return true
end
-- 某格当前能否由指定怪物开挖（未被其他怪在 TTL 内认领）；只读共享表不写状态
function B.DigClaimFree(col, row, mobId, frame, ttl)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return true end
    local st = (type(B.Shared) == "function") and B.Shared(false) or nil
    if type(st) ~= "table" then return true end
    local key = tostring(math.floor(col)) .. "," .. tostring(math.floor(row))
    local owner = (type(st.bmDigClaim) == "table") and st.bmDigClaim[key] or nil
    if owner == nil then return true end
    if tostring(owner) == tostring(mobId or "") then return true end
    local stamp = (type(st.bmDigFrame) == "table") and tonumber(st.bmDigFrame[key]) or nil
    if stamp == nil then return true end
    local f = tonumber(frame) or tonumber(data and data.mcfFrame) or 0
    local limit = math.max(5, math.floor(tonumber(ttl) or 25))
    return (f - stamp) > limit
end
-- 在共同事件里登记单格挖掘认领（所有端同帧执行，写同一份共享表）
function B.MarkDigClaim(col, row, mobId, frame)
    local st = (type(B.Shared) == "function") and B.Shared(false) or nil
    if type(st) ~= "table" then return false end
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return false end
    st.bmDigClaim = st.bmDigClaim or {}
    st.bmDigFrame = st.bmDigFrame or {}
    local key = tostring(math.floor(col)) .. "," .. tostring(math.floor(row))
    st.bmDigClaim[key] = tostring(mobId or "bm")
    st.bmDigFrame[key] = math.floor(tonumber(frame) or tonumber(data and data.mcfFrame) or 0)
    return true
end
local function Diggable(s, c, r)
    if not CellSolid(s, c, r) then return false end
    local name = CellName(s, c, r)
    if name == "" then return true end
    if NO_DIG[name] == true then return false end
    if string.find(name, "bedrock", 1, true) or string.find(name, "barrier", 1, true) then
        return false
    end
    local mobAllow = (s.allowMobDig == true or s.protectPlaced == false)
    if not B.CanMobDigCell(c, r, s.mobId, mobAllow) then return false end
    if s.mobId ~= nil and B.DigClaimFree(c, r, s.mobId, s.frame, s.claimFrames) == false then
        return false
    end
    local surf = s.surf[c]
    if surf == nil then
        surf = B.SurfaceRow(c)
        s.surf[c] = surf
    end
    local depth = tonumber(s.depth) or 8
    if surf ~= nil and r > surf + depth then return false end
    return true
end
local function DigCost(s, c, r, cfg)
    local k = r * 4096 + c
    local v = s.digCost[k]
    if v ~= nil then return v end
    local hp = 18
    if type(B.BlockMaxHp) == "function" then
        local ok, base = pcall(B.BlockMaxHp, c, r)
        if ok and type(base) == "number" and base > 0 then hp = base end
    end
    local div = math.max(1, math.floor(tonumber(cfg.DigHpDiv) or 3))
    v = math.max(1, math.floor(tonumber(cfg.DigBaseCost) or 12)) + math.floor(hp / div)
    s.digCost[k] = v
    return v
end
-- 一格"挖穿"的代价：脚 / 头两格里所有实心且可挖的格子；有挖不动的就返回 nil
local function DigPairCost(s, c, r1, r2, cfg)
    local cost, blocks = 0, 0
    if CellSolid(s, c, r1) then
        if not Diggable(s, c, r1) then return nil end
        cost = cost + DigCost(s, c, r1, cfg)
        blocks = 1
    end
    if CellSolid(s, c, r2) then
        if not Diggable(s, c, r2) then return nil end
        cost = cost + DigCost(s, c, r2, cfg)
        blocks = blocks + 1
    end
    if blocks == 0 then return nil end
    return cost, blocks
end
-- 平走能直达就先走直线：地面连续、头脚净空、每步最多上 1 格台阶，且终点行必须等于目标行 tr
local function OpenField(sc, sr, tc, tr)
    local maxC = B.Cols() - 2
    local s = { solid = {}, names = {}, surf = {}, digCost = {} }
    local dir = (tc >= sc) and 1 or -1
    local acts = {}
    local c, r = sc, sr
    local guard = 0
    while c ~= tc and guard < 96 do
        guard = guard + 1
        local nc = c + dir
        if nc < 1 or nc > maxC then return nil end
        if Fits(s, nc, r) and Supported(s, nc, r) then
            acts[#acts + 1] = { c = nc, r = r, kind = "walk" }
        elseif Fits(s, nc, r - 1) and Supported(s, nc, r - 1) then
            r = r - 1
            acts[#acts + 1] = { c = nc, r = r, kind = "stepup" }
        else
            return nil
        end
        c = nc
    end
    if c ~= tc or r ~= tr or #acts == 0 then return nil end
    return acts
end
-- A* 启发式桶队列：从 (sc,sr) 到 (tc,tr)，优先朝目标方向展开避免全图漫灌；
-- budget = 这只怪身上的方块数（place / tower 各消耗 1），builder = 偏搭高（造价打折），
-- extra = { mobId, frame, claimFrames } 用于避开其他怪正在认领挖掘的方块
local function Search(sc, sr, tc, tr, cfg, placeOn, budget, builder, extra)
    local maxC, maxR = B.Cols() - 2, B.Rows() - 2
    if sc < 1 then sc = 1 elseif sc > maxC then sc = maxC end
    if sr < 1 then sr = 1 elseif sr > maxR then sr = maxR end
    if tc < 1 then tc = 1 elseif tc > maxC then tc = maxC end
    if tr < 1 then tr = 1 elseif tr > maxR then tr = maxR end
    local walk = math.max(1, math.floor(tonumber(cfg.WalkCost) or 10))
    local stepUp = math.max(walk, math.floor(tonumber(cfg.StepUpCost) or 16))
    local fallCost = math.max(1, math.floor(tonumber(cfg.FallCost) or 6))
    local placeCost = math.max(1, math.floor(tonumber(cfg.PlaceCost) or 26))
    local towerCost = math.max(1, math.floor(tonumber(cfg.TowerCost) or 34))
    local discount = tonumber(cfg.BuilderDiscount) or 1
    if builder == true and discount > 0 and discount < 1 then
        placeCost = math.max(1, math.floor(placeCost * discount + 0.5))
        towerCost = math.max(1, math.floor(towerCost * discount + 0.5))
    end
    local maxFall = math.max(1, math.floor(tonumber(cfg.MaxFall) or 3))
    local maxDrop = math.floor(tonumber(cfg.MaxFallHigh) or maxFall)
    if maxDrop < maxFall then maxDrop = maxFall end
    local detour = (type(extra) == "table" and extra.detour == true)
    local allowMobDig = (type(extra) == "table" and extra.allowMobDig == true)
    local costKey = detour and "DetourMaxCost" or "MaxCost"
    local nodeKey = detour and "DetourMaxNodes" or "MaxNodes"
    local maxCost = math.max(120, math.floor(tonumber(cfg[costKey]) or 900))
    local climbH = math.max(1, math.floor(tonumber(cfg.ClimbHeuristicCost) or 12))
    local maxF = maxCost + maxC * walk + maxR * math.max(stepUp, climbH)
    -- 目标在上方时向上爬一格的启发价独立算（低于垫块/搭高造价，不会亏本直堆柱子）
    local function Heur(nc, nr)
        local upCells = (nr > tr) and (nr - tr) or 0
        local downCells = (nr < tr) and (tr - nr) or 0
        return math.abs(tc - nc) * walk + upCells * climbH + downCells * fallCost
    end
    local bagCap = math.max(1, math.min(14, math.floor(tonumber(cfg.MaxPlaces) or 12)))
    local slots = math.max(1, math.min(bagCap, math.floor(tonumber(budget) or 0))) + 1
    local nodeCap = math.max(64, math.floor(tonumber(cfg[nodeKey]) or 700))
    local maxActs = math.max(8, math.floor(tonumber(cfg.MaxPlanActions) or 72))
    local s = {
        solid = {}, names = {}, surf = {}, digCost = {}, depth = cfg.MaxDigDepth,
        protectPlaced = (cfg.ProtectPlaced ~= false),
        mobId = (type(extra) == "table") and extra.mobId or nil,
        frame = (type(extra) == "table") and tonumber(extra.frame) or nil,
        claimFrames = (type(extra) == "table") and tonumber(extra.claimFrames) or 25,
        allowMobDig = allowMobDig,
    }
    local dist, fDist, prev, acts = {}, {}, {}, {}
    local bHead, bTail, qNext, qKey = {}, {}, {}, {}
    local qSeq = 0
    local startKey = PackKey(sc, sr, 0)
    local startF = Heur(sc, sr)
    dist[startKey] = 0
    fDist[startKey] = startF
    qSeq = qSeq + 1
    bHead[startF] = qSeq
    bTail[startF] = qSeq
    qKey[qSeq] = startKey
    qNext[qSeq] = false
    local cur = startF
    local maxBucketF = startF
    local expanded = 0
    local goalKey = nil
    local bestKey = nil
    local bestScore = math.huge
    -- 压入一个状态：nc/nr = 落点格，np = 已用泥土块数，parent = 上一状态键；桶下标用 f = g + h
    local function Relax(nc, nr, np, cost, parent, kind, dc1, dr1, dc2, dr2, pc, pr)
        if nc < 1 or nc > maxC or nr < 1 or nr > maxR then return end
        if np < 0 or np >= slots then return end
        cost = math.floor(cost + 0.5)
        if cost > maxCost then return end
        local f = cost + Heur(nc, nr)
        if f > maxF then return end
        local k = PackKey(nc, nr, np)
        local old = dist[k]
        if old ~= nil and old <= cost then return end
        dist[k] = cost
        fDist[k] = f
        prev[k] = parent
        acts[k] = { nc, nr, kind, dc1, dr1, dc2, dr2, pc, pr }
        qSeq = qSeq + 1
        local qid = qSeq
        qKey[qid] = k
        qNext[qid] = false
        if bHead[f] == nil then
            bHead[f] = qid
        else
            qNext[bTail[f]] = qid
        end
        bTail[f] = qid
        if f > maxBucketF then maxBucketF = f end
    end
    while cur <= maxBucketF and expanded < nodeCap do
        local qid = bHead[cur]
        if qid == nil then
            cur = cur + 1
        else
            local nxt = qNext[qid]
            if nxt == false then
                bHead[cur] = nil
                bTail[cur] = nil
            else
                bHead[cur] = nxt
            end
            local key = qKey[qid]
            if fDist[key] == cur then
                expanded = expanded + 1
                local g0 = dist[key] or 0
                local p = key % 16
                local cell = math.floor((key - p) / 16)
                local c = cell % 512
                local r = math.floor((cell - c) / 512)
                if key ~= startKey then
                    local score = Heur(c, r) * 16 + p
                    if score < bestScore then
                        bestScore = score
                        bestKey = key
                    end
                end
                if math.abs(c - tc) <= 1 and math.abs(r - tr) <= 1 then
                    goalKey = key
                    break
                end
                local canPlace = placeOn == true and p < slots - 1
                for dir = 1, 2 do
                    local d = (dir == 1) and 1 or -1
                    local nc = c + d
                    if nc >= 1 and nc <= maxC then
                        -- 平走
                        if Fits(s, nc, r) and Supported(s, nc, r) then
                            Relax(nc, r, p, g0 + walk, key, "walk")
                        end
                        -- 上 1 格台阶
                        local stepUpOk = Fits(s, nc, r - 1) and Supported(s, nc, r - 1)
                        if stepUpOk then
                            Relax(nc, r - 1, p, g0 + stepUp, key, "stepup")
                        end
                        -- 跳跃：jumpSpeed=15, gravity=40 峰值约 2.8 格；跨 1 格沟或上 2 格台，代价均高于平走保证启发一致
                        if not CellSolid(s, c, r - 2) then
                            if Fits(s, nc, r - 2) and Supported(s, nc, r - 2) then
                                Relax(nc, r - 2, p, g0 + stepUp * 2, key, "jump")
                            end
                            local jn2 = c + 2 * d
                            if jn2 >= 1 and jn2 <= maxC and not CellSolid(s, nc, r - 1) then
                                if Fits(s, jn2, r - 2) and Supported(s, jn2, r - 2) then
                                    Relax(jn2, r - 2, p, g0 + walk * 2 + stepUp * 2, key, "jump")
                                elseif Fits(s, jn2, r - 1) and Supported(s, jn2, r - 1) then
                                    Relax(jn2, r - 1, p, g0 + walk * 2 + stepUp, key, "jump")
                                elseif not CellSolid(s, nc, r) and not CellSolid(s, nc, r + 1)
                                    and Fits(s, jn2, r) and Supported(s, jn2, r) then
                                    Relax(jn2, r, p, g0 + walk * 2 + 4, key, "jump")
                                end
                            end
                        end
                        -- 同层挖穿：能直接迈上 1 格台阶时不挖台阶侧面；只挖真正迈不上去的墙
                        local canStepUpHere = Fits(s, nc, r - 1) and Supported(s, nc, r - 1)
                        if not canStepUpHere and (CellSolid(s, nc, r) or CellSolid(s, nc, r - 1)) then
                            local digCost = DigPairCost(s, nc, r, r - 1, cfg)
                            if digCost ~= nil and Supported(s, nc, r) then
                                Relax(nc, r, p, g0 + walk + digCost, key, "dig", nc, r, nc, r - 1)
                            end
                        end
                        -- 往上挖一层台阶（爬墙）：挖 (nc,r-1)(nc,r-2)，脚踩 (nc,r) 这块
                        if CellSolid(s, nc, r) and not Fits(s, nc, r - 1) then
                            local upCost = DigPairCost(s, nc, r - 1, r - 2, cfg)
                            if upCost ~= nil then
                                Relax(nc, r - 1, p, g0 + stepUp + upCost, key, "dig", nc, r - 1, nc, r - 2)
                            end
                        end
                        -- 垫一格往上站（空场地形的搭脚）
                        if canPlace and Fits(s, nc, r - 1) and not CellSolid(s, nc, r)
                            and CellAir(s, nc, r) then
                            Relax(nc, r - 1, p + 1, g0 + stepUp + placeCost, key, "place", nil, nil, nil, nil, nc, r)
                        end
                        -- 垫桥：下一列是空沟，垫在沟底继续平走
                        if canPlace and Fits(s, nc, r) and not CellSolid(s, nc, r + 1)
                            and CellAir(s, nc, r + 1) then
                            Relax(nc, r, p + 1, g0 + walk + placeCost, key, "place", nil, nil, nil, nil, nc, r + 1)
                        end
                        -- 走下台沿：横向迈出去再落下去
                        if Fits(s, nc, r) and not CellSolid(s, nc, r + 1) then
                            for d2 = 1, maxDrop do
                                local nr = r + d2
                                if nr > maxR or CellSolid(s, nc, nr) then break end
                                if CellSolid(s, nc, nr - 1) then break end
                                if CellSolid(s, nc, nr + 1) then
                                    Relax(nc, nr, p, g0 + walk + fallCost * d2, key, "fall")
                                    break
                                end
                            end
                        end
                    end
                end
                -- 原地往下落（被挖开的地面 / 坑底）
                for d = 1, maxDrop do
                    local nr = r + d
                    if nr > maxR or CellSolid(s, c, nr) then break end
                    if CellSolid(s, c, nr - 1) then break end
                    if CellSolid(s, c, nr + 1) then
                        Relax(c, nr, p, g0 + fallCost * d, key, "fall")
                        break
                    end
                end
                -- 搭高：往自己脚下那格垫一块，被地面纠正顶上去一格（贴墙翻越用）
                if canPlace and Fits(s, c, r - 1) and CellAir(s, c, r) then
                    Relax(c, r - 1, p + 1, g0 + towerCost, key, "tower", nil, nil, nil, nil, c, r)
                end
            end
        end
    end
    local pick = goalKey or bestKey
    local found = goalKey ~= nil
    if pick == nil or pick == startKey then return nil, false end
    local out = {}
    local k = pick
    local guard = 0
    while k ~= nil and k ~= startKey and guard < maxActs do
        guard = guard + 1
        local a = acts[k]
        if a == nil then break end
        out[#out + 1] = { c = a[1], r = a[2], kind = a[3],
            dc1 = a[4], dr1 = a[5], dc2 = a[6], dr2 = a[7], pc = a[8], pr = a[9] }
        k = prev[k]
    end
    if #out == 0 then return nil, false end
    for i = 1, math.floor(#out / 2) do
        out[i], out[#out - i + 1] = out[#out - i + 1], out[i]
    end
    return out, found
end
-- 是否还允许垫方块（受夜晚保护开关与全队上限控制；MaxPerNight <= 0 表示不限额）
function B.PlaceAllowed()
    if type(B.IsBlockProtected) == "function" and B.IsBlockProtected() then return false end
    local st = B.Shared(false)
    if st == nil then return false end
    local cfg = B.Config()
    local pc = (type(cfg) == "table" and type(cfg.AI) == "table") and cfg.AI.Place or {}
    if type(pc) ~= "table" or pc.Enabled == false then return false end
    local cap = math.max(0, math.floor(tonumber(pc.MaxPerNight) or 0))
    if cap <= 0 then return true end
    return (tonumber(st.bmPlacedCount) or 0) < cap
end
-- 纯寻路（不缓存）：返回动作链表, found
-- opts.place = false 禁用垫方块；opts.budget = 随身方块数；opts.builder = 偏搭高；
-- opts.mobId / opts.frame / opts.claimFrames 用于避开其他怪认领挖掘的方块
function B.PlanPath(sc, sr, tc, tr, opts)
    local cfg = PathCfg()
    local placeOn = B.PlaceAllowed()
    local budget = cfg.MaxPlaces
    local builder = false
    local extra = nil
    if type(opts) == "table" then
        if opts.place == false then placeOn = false end
        if opts.budget ~= nil then
            budget = math.max(0, math.floor(tonumber(opts.budget) or 0))
        end
        builder = (opts.builder == true)
        extra = { mobId = opts.mobId, frame = opts.frame, claimFrames = opts.claimFrames,
            detour = opts.detour == true, allowMobDig = opts.allowMobDig == true }
    end
    if budget <= 0 then placeOn = false end
    local acts = OpenField(sc, sr, tc, tr, cfg)
    if acts ~= nil then return acts, true end
    return Search(sc, sr, tc, tr, cfg, placeOn, budget, builder, extra)
end
-- 每帧搜索预算：同帧最多算 N 份，脱困重搜索按权重占多份，避免同帧扎堆重搜索卡帧
local function TakeBudget(frame, cost, limit)
    local f = tonumber(frame) or 0
    if B.budget.frame ~= f then
        B.budget.frame = f
        B.budget.count = 0
    end
    cost = math.max(1, math.floor(tonumber(cost) or 1))
    if B.budget.count + cost > limit then return false end
    B.budget.count = B.budget.count + cost
    return true
end
-- 取（或重算）某只怪的计划：计划只存本地表，按 mobId 复用
-- 失效条件：目标偏离超容差 / 随身方块变了 / 地形版本号变了 / 过期 / 偏离当前步太远 / 计划已走完；
-- 找不到路或只找到半截路时按 RetryFrames 退避，地形一旦变化立即解除退避重搜。
function B.GetPlan(rec, tx, ty, frame, opts)
    if type(rec) ~= "table" then return nil end
    local id = tostring(rec.id or "?")
    local cfg = PathCfg()
    local detour = (type(opts) == "table" and opts.detour == true)
    local allowMobDig = (type(opts) == "table" and opts.allowMobDig == true)
    local col, row = B.FeetCell(rec.x, rec.y)
    local tc, tr = B.FeetCell(tx, ty)
    if col == nil or tc == nil then return nil end
    local f = tonumber(frame) or 0
    local budget = math.min(cfg.MaxPlaces, math.max(0, math.floor(tonumber(rec.bmDirt) or 0)))
    local builder = (rec.bmBuild == true)
    local slack = math.max(1, math.floor(tonumber(cfg.TargetSlackCells) or 2))
    local vSlack = math.max(slack, 4)
    local retryFrames = math.max(10, math.floor(tonumber(cfg.RetryFrames) or 40))
    local partialRetry = math.max(5, math.floor(tonumber(cfg.PartialRetryFrames) or 14))
    local st = (type(B.Shared) == "function") and B.Shared(false) or nil
    local curRev = (type(st) == "table" and tonumber(st.blockRev)) or 0
    local cfgAll = (type(B.Config) == "function") and B.Config() or {}
    local aiC = (type(cfgAll) == "table" and type(cfgAll.AI) == "table") and cfgAll.AI or {}
    local digC = (type(aiC.Dig) == "table") and aiC.Dig or {}
    local claimFrames = math.max(5, math.floor(tonumber(digC.ClaimFrames) or 25))
    local plan = B.plans[id]
    if plan ~= nil then
        local stale = (math.abs(plan.tc - tc) > slack) or (math.abs(plan.tr - tr) > vSlack)
            or (tonumber(plan.budget) ~= budget)
            or (f - (tonumber(plan.frame) or 0) > cfg.PlanFrames)
            or (plan.idx > #plan.acts)
            or ((plan.detour == true) ~= detour)
            or ((plan.allowMobDig == true) ~= allowMobDig)
        if not stale then
            local a = plan.acts[plan.idx]
            if a ~= nil then
                local dc = math.abs(a.c - col)
                local dr = math.abs(a.r - row)
                -- 挖掉方块引起的 blockRev 变化属于正常进度不作废计划；只有走类落点被新方块堵住才算失效
                if ((a.kind == "walk" or a.kind == "stepup" or a.kind == "jump") and B.SolidAt(a.c, a.r))
                    or dc > 2 or dr > 4 then stale = true end
            end
        end
        if not stale then plan.rev = curRev; return plan end
    end
    local miss = B.planMiss[id]
    if miss ~= nil and f < (tonumber(miss.retry) or 0)
        and tonumber(miss.budget) == budget
        and tonumber(miss.rev) == curRev
        and (miss.detour == true) == detour
        and (miss.allowMobDig == true) == allowMobDig
        and math.abs(tc - (tonumber(miss.tc) or tc)) <= 3
        and math.abs(tr - (tonumber(miss.tr) or tr)) <= 3 then
        return nil
    end
    local cost = 1
    if detour or allowMobDig then
        local escCap = math.max(1, math.floor(tonumber(cfg.EscapeSearchesPerFrame) or 1))
        cost = math.max(1, math.ceil(cfg.SearchesPerFrame / escCap))
    end
    if not TakeBudget(f, cost, math.max(1, math.floor(cfg.SearchesPerFrame))) then
        return plan
    end
    local mobDim = tonumber(rec.dim) or 0
    local function DoPlan()
        return B.PlanPath(col, row, tc, tr, {
            budget = budget, builder = builder, detour = detour, allowMobDig = allowMobDig,
            mobId = id, frame = f, claimFrames = claimFrames,
        })
    end
    local acts, found = nil, false
    if type(B.InBmDim) == "function" then
        acts, found = B.InBmDim(mobDim, DoPlan)
    else
        acts, found = DoPlan()
    end
    if acts == nil then
        B.plans[id] = nil
        B.planMiss[id] = { frame = f, tc = tc, tr = tr, budget = budget, rev = curRev,
            retry = f + retryFrames, detour = detour, allowMobDig = allowMobDig }
        return nil
    end
    -- 半截路终点就在脚边（列差<=1 且同行）算原地打转：不当可执行计划，走短退避交给脱困阶梯接管
    local lastAct = acts[#acts]
    local noGain = (not found) and (lastAct == nil
        or (math.abs(tonumber(lastAct.c or col) - col) <= 1 and math.abs(tonumber(lastAct.r or row) - row) <= 1
            and tonumber(lastAct.r or row) >= row))
    if noGain then
        B.plans[id] = nil
        B.planMiss[id] = { frame = f, tc = tc, tr = tr, budget = budget, rev = curRev,
            retry = f + partialRetry, detour = detour, allowMobDig = allowMobDig }
        return nil
    end
    plan = { id = id, frame = f, sc = col, sr = row, tc = tc, tr = tr, budget = budget, rev = curRev,
        acts = acts, idx = 1, found = found == true, detour = detour, allowMobDig = allowMobDig }
    B.plans[id] = plan
    if plan.found then
        B.planMiss[id] = nil
    else
        B.planMiss[id] = { frame = f, tc = tc, tr = tr, budget = budget, rev = curRev,
            retry = f + partialRetry, detour = detour, allowMobDig = allowMobDig }
    end
    return plan
end
-- 推进计划：当前脚格已经踩到某步动作格，就顺延到下一个动作
function B.PlanStep(plan, col, row)
    if type(plan) ~= "table" or type(plan.acts) ~= "table" then return nil end
    local acts = plan.acts
    local idx = math.max(1, math.floor(tonumber(plan.idx) or 1))
    local guard = 0
    local oldIdx = idx
    while idx <= #acts and guard < 16 do
        local a = acts[idx]
        if a ~= nil and a.c == col and a.r == row then
            idx = idx + 1
            guard = guard + 1
        else
            break
        end
    end
    plan.idx = idx
    if idx > oldIdx then plan.frame = tonumber(data and data.mcfFrame) or plan.frame end
    return acts[idx]
end
-- 兼容旧接口：下一步格（内部按计划取首步）
function B.FindNextStep(sc, sr, tc, tr, maxNodes)
    local cfg = PathCfg()
    if maxNodes ~= nil then
        cfg.MaxNodes = math.max(64, math.floor(tonumber(maxNodes) or cfg.MaxNodes))
    end
    local acts, found = Search(sc, sr, tc, tr, cfg, B.PlaceAllowed(), cfg.MaxPlaces, false)
    if acts == nil or #acts == 0 then return sc, sr, false end
    local a = acts[1]
    return a.c, a.r, found == true
end
-- 兼容旧接口：世界坐标进，下一格中心 x 出
function B.StepToward(mobId, x, y, tx, ty, frame, maxNodes)
    local sc, sr = B.FeetCell(x, y)
    local tc, tr = B.FeetCell(tx, ty)
    if sc == nil or tc == nil then return nil, false end
    local f = tonumber(frame) or 0
    local bucket = math.floor(f / 15)
    local key = string.format("%s:%d,%d>%d,%d@%d", tostring(mobId), sc, sr, tc, tr, bucket)
    local cached = B.pathCache[key]
    local nc, nr, found
    if cached ~= nil and cached.sc == sc and cached.sr == sr then
        nc, nr, found = cached.nc, cached.nr, cached.found
    else
        nc, nr, found = B.FindNextStep(sc, sr, tc, tr, maxNodes)
        B.pathCache[key] = { sc = sc, sr = sr, nc = nc, nr = nr, found = found, frame = f }
    end
    if nc == nil or nr == nil then return nil, false end
    return B.CellCenterX(nc), found
end
-- 清理过期缓存 / 计划 / 每只怪的本地状态
function B.PrunePathCache(frame)
    local f = tonumber(frame) or 0
    local keep = {}
    for k, v in pairs(B.pathCache) do
        if type(v) == "table" and f - (tonumber(v.frame) or 0) < 90 then keep[k] = v end
    end
    B.pathCache = keep
    local plans = {}
    for id, plan in pairs(B.plans) do
        if type(plan) == "table" and f - (tonumber(plan.frame) or 0) < 300 then
            plans[id] = plan
        end
    end
    B.plans = plans
    local misses = {}
    for id, m in pairs(B.planMiss) do
        if type(m) == "table" and f - (tonumber(m.frame) or 0) < 300 then misses[id] = m end
    end
    B.planMiss = misses
    local states = {}
    for id, st in pairs(B.aiState) do
        if type(st) == "table" and f - (tonumber(st.frame) or 0) < 300 then
            states[id] = st
        end
    end
    B.aiState = states
end
-- 离线自测：平地直达 / 三格高墙挖穿 / 空沟垫桥 / 基岩墙搭高，四种地形都要给出动作
function B.SelfTestPathfind()
    local cols, rows = 12, 8
    local savedCols, savedRows = B.Cols, B.Rows
    local savedPlace = B.PlaceAllowed
    B.Cols = function() return cols end
    B.Rows = function() return rows end
    B.PlaceAllowed = function() return true end
    local solid = {}
    for c = 0, cols - 1 do
        for r = 0, rows - 1 do
            if r >= 5 then solid[r * 4096 + c] = true end
        end
    end
    for r = 2, 4 do solid[r * 4096 + 5] = true end
    local oldProbe = B.blockProbe
    B.blockProbe = function(c, r) return solid[r * 4096 + c] == true end
    -- 场景一：空手（没泥土）时只能挖穿墙
    local actsWall = B.PlanPath(2, 4, 9, 4, { budget = 0 })
    local wallDig = false
    if type(actsWall) == "table" then
        for i = 1, #actsWall do
            if actsWall[i].kind == "dig" then wallDig = true end
        end
    end
    solid = {}
    for c = 0, cols - 1 do
        for r = 0, rows - 1 do
            if r >= 5 then solid[r * 4096 + c] = true end
        end
    end
    -- 两格宽、两格深的壕沟：掉下去爬不上来，只能垫桥过去
    solid[5 * 4096 + 6] = nil
    solid[6 * 4096 + 6] = nil
    solid[5 * 4096 + 7] = nil
    solid[6 * 4096 + 7] = nil
    -- 壕沟两侧当成挖不动的基岩：只能垫桥，顺便验证"垫"这条动作真的会被选出来
    local oldName = B.BlockNameAt
    B.BlockNameAt = function(c, r)
        if solid[r * 4096 + c] then return "bedrock" end
        return ""
    end
    local actsGap = B.PlanPath(2, 4, 9, 4, { budget = 2 })
    local gapPlace = false
    if type(actsGap) == "table" then
        for i = 1, #actsGap do
            if actsGap[i].kind == "place" then gapPlace = true end
        end
    end
    -- 场景三：三格高、两格厚的基岩墙，只能靠脚下垫方块搭上去再跳下来
    solid = {}
    for c = 0, cols - 1 do
        for r = 0, rows - 1 do
            if r >= 5 then solid[r * 4096 + c] = true end
        end
    end
    for r = 2, 4 do
        solid[r * 4096 + 3] = true
        solid[r * 4096 + 4] = true
    end
    local actsTower = B.PlanPath(2, 4, 9, 4, { budget = 4, builder = true })
    local towerCount, towerFall = 0, false
    if type(actsTower) == "table" then
        for i = 1, #actsTower do
            if actsTower[i].kind == "tower" then towerCount = towerCount + 1 end
            if actsTower[i].kind == "fall" then towerFall = true end
        end
    end
    B.BlockNameAt = oldName
    B.blockProbe = oldProbe
    B.Cols = savedCols
    B.Rows = savedRows
    B.PlaceAllowed = savedPlace
    local nc, nr = nil, nil
    if type(actsWall) == "table" and actsWall[1] ~= nil then
        nc, nr = actsWall[1].c, actsWall[1].r
    end
    local ok = (nc ~= nil) and (nc ~= 2 or nr ~= 4) and wallDig and gapPlace
        and towerCount >= 1 and towerFall
    B.Log("selftest pathfind next=" .. tostring(nc) .. "," .. tostring(nr)
        .. " dig=" .. tostring(wallDig) .. " place=" .. tostring(gapPlace)
        .. " tower=" .. tostring(towerCount) .. " drop=" .. tostring(towerFall))
    return ok, nc, nr, type(actsWall) == "table", towerCount
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_pathfind"] = true
return B