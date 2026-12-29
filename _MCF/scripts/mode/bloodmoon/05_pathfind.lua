-- scripts/mode/bloodmoon/05_pathfind.lua —— 血月筑城寻路：走 / 上台阶 / 下落 / 挖穿 / 垫桥 / 搭高
-- 动作口径（每个动作的 (c,r) 都是"到达后脚所在的格"）：
--   walk 平走、stepup 上一格、fall 下落、dig 挖 1x2、place 垫一格、tower 脚下垫一格把自己抬上去。
-- 约束：place / tower 都消耗随身泥土，所以搜索把"已用几块"当成状态里的一维，
-- 保证一条计划里的垫方块数不超过这只怪身上带的泥土（不然垫到一半就没料了）。
-- 代价单位是"格"：平走 10 ≈ 一格；挖一格 12 + 方块血/3；垫一格 26；搭高一格 34；下落每格 6。
-- 桶队列 + 整数代价，无 math.random，各端同帧同结果；计划和动作按共同战局绑定。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
B.plans = B.plans or {}
B.planMiss = B.planMiss or {}
B.aiState = B.aiState or {}
B.pathCache = B.pathCache or {}
B.budget = B.budget or { frame = -1, count = 0 }
-- 每次行为都重新绑定，重进或回放后不沿用旧局引用。
function B.BindNav()
    local st=B.Shared(false) -- 当前战局
    if not st then return end
    st.nav=st.nav or {plans={},miss={},states={},budget={frame=-1,count=0}}
    B.plans,B.planMiss,B.aiState,B.budget=st.nav.plans,st.nav.miss,st.nav.states,st.nav.budget
end
-- 静态保护名单，流动液体另查注册表。
local NO_DIG = {
    bedrock = true, barrier = true, void = true,
    water = true, lava = true, cobweb = true,
}
-- 寻路数值（config/bloodmoon.lua 的 BM.AI.Path；缺项走这里的兜底）
local PATH_DEFAULT = {
    LavaCost=210,WaterCost=12,WebCost=35,ClaimCost=30,JumpReach=1.9,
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
        if type(v)=="boolean" then out[k]=p[k]~=false else out[k]=(n~=nil) and n or v end
    end
    return out
end
-- 状态键：格 (c,r) + 已用泥土块数 p，一起压成整数（c < 512、r < 512、p < 16）
local function PackKey(c, r, p)
    return ((r * 512) + c) * 16 + p
end
-- 世界纵轴符号：+1 = 世界 y 向上；普通 Forts 地图 -1（越往下 y 越大）
function B.UpSign()
    local sky=Terrain and Terrain.Sample and Terrain.Sample.skyStep -- 地形生成与出生共用的天空方向
    if sky==-1 or sky==1 then return sky end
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
    if B.SolidAt(col, row) and not B.SolidAt(col, row + up) then row = row + up end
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
    local lo = math.min(math.floor(r1), math.floor(r2)) + math.min(0,B.UpSign()) -- 身体覆盖的最小行
    local hi = math.max(math.floor(r1), math.floor(r2)) + math.max(0,B.UpSign()) -- 身体覆盖的最大行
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
    local probe=type(B.blockProbe)=="function" -- 离线探针
    local name=B.BlockNameAt(c,r) -- 原始类型名
    local solid=B.SolidAt(c,r) -- 实际碰撞
    if probe then name=solid and "solid" or "" end
    s.names[k]=name
    s.solid[k]=solid
    if not probe and name~="" then
        local fluid=B.Liquid(c,r) -- 危险类型
        if fluid or name=="cobweb" then
            s.hazard[k]=(fluid=="lava" and s.cfg.LavaCost) or (fluid and s.cfg.WaterCost) or s.cfg.WebCost
        end
    end
end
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
    return not CellSolid(s, c, r + s.up)
end
local function Supported(s, c, r)
    return CellSolid(s, c, r - s.up)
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
    if cur ~= name then return false end
    if st.bmBlockIds and st.bmBlockIds[key] and st.bmBlockIds[key]~=B.CellId(col,row) then return false end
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
    if col==nil or row==nil or col<2 or col>B.Cols()-3 or row<1 or row>=B.Rows()-1 then return false end
    local name=B.BlockNameAt(col,row) -- 名称保护和物理属性必须同时满足
    if not B.SolidAt(col,row) or NO_DIG[name] or name:find("bedrock",1,true) or name:find("barrier",1,true) then return false end
    if not B.blockProbe then
        if B.Liquid(col,row) then return false end
        local ground=B.SurfaceRow(col) -- 搜索和临时破障共用挖掘深度
        if ground and (ground-row)*B.UpSign()>B.Config().AI.Path.MaxDigDepth then return false end
    end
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
    local ownerRec=MCFMob and MCFMob.Get and MCFMob.Get(owner) -- 已离场者立即让出认领
    if not ownerRec or ownerRec.alive~=true then return true end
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
    if s.mobId and not B.DigClaimFree(c,r,s.mobId,s.frame,s.claimFrames) then v=v+cfg.ClaimCost end
    if s.sapper then v=math.max(2,math.floor(v*0.65)) end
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
-- 平走能直达就先走直线：允许沿途 1 格台阶升降与安全下落，终点行与目标行差在 OpenFieldRowSlack 内视为直达
local function OpenField(sc, sr, tc, tr,cfg)
    local maxC = B.Cols() - 2
    local u = B.UpSign()
    local s = { solid = {}, names = {}, surf = {}, digCost = {},up=u,cfg=cfg,hazard={} } -- 直达检测缓存
    local dir = (tc >= sc) and 1 or -1
    local acts = {}
    local c, r = sc, sr
    local guard = 0
    local rowSlack = math.max(0, math.floor(tonumber(cfg.OpenFieldRowSlack) or 1))
    local function TryPush(nc, nr, kind)
        if not Fits(s, nc, nr) then return false end
        if s.hazard[nr*4096+nc] or s.hazard[(nr+u)*4096+nc] then return false end
        acts[#acts + 1] = { c = nc, r = nr, kind = kind }
        c, r = nc, nr
        return true
    end
    while guard < cfg.MaxPlanActions do
        if c == tc and math.abs(r - tr) <= rowSlack then break end
        guard = guard + 1
        local stepped = false
        if c ~= tc then
            local nc = c + dir
            if nc < 1 or nc > maxC then return nil end
            if (tr - r) * u > 0 then
                -- 目标更高：同层有支撑优先平走，同层走不通再上 1 格台阶
                if Supported(s, nc, r) and TryPush(nc, r, "walk") then stepped = true
                elseif not CellSolid(s,c,r+2*u) and Supported(s, nc, r+u) and TryPush(nc, r+u, "stepup") then stepped = true end
            elseif (tr - r) * u < 0 then
                -- 目标更低：同层平走优先，无支撑边缘允许安全下落 1 格到支撑面
                if Supported(s, nc, r) and TryPush(nc, r, "walk") then stepped = true
                elseif Supported(s, nc, r-u) and TryPush(nc, r-u, "fall") then stepped = true end
            else
                -- 同高度：平走或上 1 格台阶
                if Supported(s, nc, r) and TryPush(nc, r, "walk") then stepped = true
                elseif not CellSolid(s,c,r+2*u) and Supported(s, nc, r+u) and TryPush(nc, r+u, "stepup") then stepped = true end
            end
        end
        if not stepped then
            -- 横向已对齐时，向下有支撑落点可下落到目标高度容差内
            if (tr - r) * u < 0 then
                local nr = r - u
                if (Supported(s, c, nr) or math.abs(nr - tr) <= rowSlack) and TryPush(c, nr, "fall") then stepped = true end
            end
        end
        if not stepped then return nil end
    end
    if c ~= tc or math.abs(r - tr) > rowSlack or #acts == 0 then return nil end
    return acts
end
-- A* 启发式桶队列：从 (sc,sr) 到 (tc,tr)，优先朝目标方向展开避免全图漫灌；
-- budget = 这只怪身上的方块数（place / tower 各消耗 1），builder = 偏搭高（造价打折），
-- extra = { mobId, frame, claimFrames } 用于避开其他怪正在认领挖掘的方块
local function Search(sc, sr, tc, tr, cfg, placeOn, budget, builder, extra)
    local u=B.UpSign() -- 天空方向
    local avoid=extra and extra.avoid -- 暂时失败的首步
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
        local upCells = math.max(0,(tr-nr)*u) -- 上升距离
        local downCells = math.max(0,(nr-tr)*u) -- 下降距离
        return math.abs(tc - nc) * walk + upCells * climbH + downCells * fallCost
    end
    local bagCap = math.max(1, math.min(14, math.floor(tonumber(cfg.MaxPlaces) or 12)))
    local slots = math.max(1, math.min(bagCap, math.floor(tonumber(budget) or 0))) + 1
    local nodeCap = math.max(64, math.floor(tonumber(cfg[nodeKey]) or 700))
    local maxActs = math.max(8, math.floor(tonumber(cfg.MaxPlanActions) or 72))
    local s = {
        solid = {}, names = {}, surf = {}, digCost = {}, depth = cfg.MaxDigDepth, up=u,cfg=cfg,hazard={},sapper=extra and extra.sapper,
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
        if parent==startKey and avoid and avoid.c==nc and avoid.r==nr and avoid.kind==kind then return end
        if pc and (pc<2 or pc>B.Cols()-3) then return end
        local penalty=math.max(s.hazard[nr*4096+nc] or 0,s.hazard[(nr+u)*4096+nc] or 0) -- 全身着落代价
        if kind=="fall" then
            local from=math.floor(parent/8192) -- 跌落途经的起始行
            for ir=from,nr,-u do penalty=math.max(penalty,s.hazard[ir*4096+nc] or 0) end
        end
        cost = math.floor(cost + penalty + 0.5)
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
        if f<cur then cur=f end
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
                if c==tc and r==tr then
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
                        local stepUpOk = not CellSolid(s,c,r+2*u) and Fits(s,nc,r+u) and Supported(s,nc,r+u) -- 台阶和头顶都有净空
                        if stepUpOk then
                            Relax(nc, r + u, p, g0 + stepUp, key, "stepup")
                        end
                        -- 两格高的平台从墙根起跳，跨沟仅开放给速度足够的兵种。
                        if not CellSolid(s,c,r+2*u) and not CellSolid(s,c,r+3*u) then
                            if Fits(s,nc,r+2*u) and Supported(s,nc,r+2*u) and CellSolid(s,nc,r) then
                                Relax(nc,r+2*u,p,g0+stepUp*2,key,"jump")
                            end
                            local far=c+2*d -- 对岸落点
                            if extra and (extra.speed or 0)>=cfg.JumpReach and far>=1 and far<=maxC
                                and Fits(s,nc,r) and not Supported(s,nc,r) and Fits(s,nc,r+2*u)
                                and Fits(s,far,r) and Supported(s,far,r) and Fits(s,far,r+2*u) then
                                Relax(far,r,p,g0+walk*2+6,key,"jump")
                            end
                        end
                        -- 同层挖穿：能直接迈上 1 格台阶时不挖台阶侧面；只挖真正迈不上去的墙
                        local canStepUpHere = stepUpOk -- 可直接迈上台阶
                        if not canStepUpHere and (CellSolid(s, nc, r) or CellSolid(s, nc, r + u)) then
                            local digCost = DigPairCost(s, nc, r, r + u, cfg) -- 平挖代价
                            if digCost ~= nil and Supported(s, nc, r) then
                                Relax(nc, r, p, g0 + walk + digCost, key, "dig", nc, r, nc, r + u)
                            end
                        end
                        -- 往上挖一层台阶（爬墙）：挖 (nc,r-1)(nc,r-2)，脚踩 (nc,r) 这块
                        if not CellSolid(s,c,r+2*u) and CellSolid(s, nc, r) and not Fits(s, nc, r + u) then
                            local upCost = DigPairCost(s, nc, r + u, r + 2*u, cfg) -- 上挖代价
                            if upCost ~= nil then
                                Relax(nc, r + u, p, g0 + stepUp + upCost, key, "dig", nc, r + u, nc, r + 2*u)
                            end
                        end
                        -- 垫一格往上站（空场地形的搭脚）
                        if canPlace and not CellSolid(s,c,r+2*u) and Fits(s, nc, r + u) and not CellSolid(s, nc, r)
                            and CellAir(s, nc, r) then
                            Relax(nc, r + u, p + 1, g0 + stepUp + placeCost, key, "place", nil, nil, nil, nil, nc, r)
                        end
                        -- 垫桥：下一列是空沟，垫在沟底继续平走
                        if canPlace and Fits(s, nc, r) and not CellSolid(s, nc, r - u)
                            and CellAir(s, nc, r - u) then
                            Relax(nc, r, p + 1, g0 + walk + placeCost, key, "place", nil, nil, nil, nil, nc, r - u)
                        end
                        -- 走下台沿：横向迈出去再落下去
                        if Fits(s, nc, r) and not CellSolid(s, nc, r - u) then
                            for d2 = 1, maxDrop do
                                local nr = r - u*d2 -- 邻列下落行
                                if nr < 1 or nr > maxR or CellSolid(s, nc, nr) then break end
                                if CellSolid(s, nc, nr + u) then break end
                                if CellSolid(s, nc, nr - u) then
                                    Relax(nc, nr, p, g0 + walk + fallCost * d2, key, "fall")
                                    break
                                end
                            end
                        end
                    end
                end
                -- 目标在脚下时，凿开下一层支撑后重新检查落脚面。
                if (tr-r)*u<0 and Diggable(s,c,r-u) and CellSolid(s,c,r-2*u) then
                    Relax(c,r-u,p,g0+fallCost+DigCost(s,c,r-u,cfg),key,"dig",c,r-u)
                end
                -- 原地往下落（被挖开的地面 / 坑底）
                for d = 1, maxDrop do
                    local nr = r - u*d -- 本列下落行
                    if nr < 1 or nr > maxR or CellSolid(s, c, nr) then break end
                    if CellSolid(s, c, nr + u) then break end
                    if CellSolid(s, c, nr - u) then
                        Relax(c, nr, p, g0 + fallCost * d, key, "fall")
                        break
                    end
                end
                -- 搭高：往自己脚下那格垫一块，共同事件成功后抬升一格（贴墙翻越用）
                if canPlace and Fits(s,c,r+u) and CellAir(s,c,r)
                    and not s.hazard[(r+u)*4096+c] and not s.hazard[(r+2*u)*4096+c] then
                    Relax(c, r + u, p + 1, g0 + towerCost, key, "tower", nil, nil, nil, nil, c, r)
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
    while k ~= nil and k ~= startKey and guard <= nodeCap do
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
    if k~=startKey then return nil,false end
    if #out>maxActs then
        for i=#out,maxActs+1,-1 do out[i]=nil end
        found=false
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
        extra = { speed=opts.speed,sapper=opts.sapper,avoid=opts.avoid,mobId = opts.mobId, frame = opts.frame, claimFrames = opts.claimFrames,
            detour = opts.detour == true, allowMobDig = opts.allowMobDig == true }
    end
    if budget <= 0 then placeOn = false end
    local acts = not (extra and extra.avoid) and OpenField(sc, sr, tc, tr, cfg) or nil -- 安全直达路线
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
-- 取（或重算）某只怪的计划：计划保存在共同战局，按 mobId 复用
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
    local pc=B.PlaceCfg() -- 单只与本夜剩余的放置额度
    local budget = cfg.MaxPlaces -- 无限放置时不再受随身方块数限制
    if not pc.Infinite then budget=math.min(budget,math.max(0,math.floor(tonumber(rec.bmDirt) or 0))) end
    if opts and opts.noBuild then budget=0 end
    local builder = (rec.bmBuild == true) or pc.Infinite -- 无限放置的怪都按"带料"算，更愿意垫/搭高
    local state=B.Shared(false) -- 共同地图
    if pc.MaxPerMob>0 then budget=math.min(budget,math.max(0,pc.MaxPerMob-B.MobPlacedCount(state,id))) end
    if pc.MaxPerNight>0 then budget=math.min(budget,math.max(0,pc.MaxPerNight-(state.bmPlacedCount or 0))) end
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
                if (a.kind=="walk" or a.kind=="stepup" or a.kind=="fall") and not plan.lavaChecked and
                    (B.Liquid(a.c,a.r)=="lava" or B.Liquid(a.c,a.r+B.UpSign())=="lava") then stale=true end
                local dc = math.abs(a.c - col)
                local dr = math.abs(a.r - row)
                -- 挖掉方块引起的 blockRev 变化属于正常进度不作废计划；只有走类落点被新方块堵住才算失效
                if ((a.kind == "walk" or a.kind == "stepup" or a.kind == "jump") and B.SolidAt(a.c, a.r))
                    or dc > 2 or dr > cfg.MaxFallHigh
                    or ((a.kind=="walk" or a.kind=="stepup") and (B.SolidAt(a.c,a.r+B.UpSign()) or not B.SolidAt(a.c,a.r-B.UpSign()))) then stale=true end
            end
        end
        if not stale then plan.rev = curRev; return plan end
        B.plans[id]=nil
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
    local waiting=st and st.nav and st.nav.waiting -- 各怪最早的等待帧
    if st and st.nav and not waiting then waiting={};st.nav.waiting=waiting end
    if waiting then
        local mine=waiting[id] -- 连续申请才保留排队顺序
        if type(mine)~="table" or mine.last<f-1 then mine={since=f};waiting[id]=mine end
        mine.last=f
        local behind=false -- 先到先服务，同帧按编号
        for who,ticket in pairs(waiting) do
            if type(ticket)~="table" or ticket.last<f-1 or not MCFMob.Get(who) or not MCFMob.Get(who).alive then
                waiting[who]=nil
            elseif ticket.since<mine.since or (ticket.since==mine.since and who<id) then behind=true end
        end
        if behind then return nil end
    end
    if not TakeBudget(f, cost, math.max(1, math.floor(cfg.SearchesPerFrame))) then
        return nil
    end
    if waiting then waiting[id]=nil end
    local mobDim = tonumber(rec.dim) or 0
    local function DoPlan()
        return B.PlanPath(col, row, tc, tr, {
            budget = budget, builder = builder, detour = detour, allowMobDig = allowMobDig,
            mobId = id, frame = f, claimFrames = claimFrames,
            speed=opts and opts.speed, avoid=opts and opts.avoid, sapper=rec.tag=="bm_sapper",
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
            retry = f + retryFrames, detour = detour, allowMobDig = allowMobDig, noPath = true }
        return nil
    end
    -- 半截路终点就在脚边（列差<=1 且同行）算原地打转：不当可执行计划，走短退避交给脱困阶梯接管
    local lastAct = acts[#acts]
    local noGain = (not found) and acts[1].kind=="walk" and (lastAct == nil -- 未能向目标推进的短路
        or (math.abs(tonumber(lastAct.c or col) - col) <= 1 and math.abs(tonumber(lastAct.r or row) - row) <= 1
            and (tonumber(lastAct.r or row)-row)*B.UpSign()<=0))
    if noGain then
        B.plans[id] = nil
        B.planMiss[id] = { frame = f, tc = tc, tr = tr, budget = budget, rev = curRev,
            retry = f + partialRetry, detour = detour, allowMobDig = allowMobDig, noPath = true }
        return nil
    end
    plan = { id = id, frame = f, sc = col, sr = row, tc = tc, tr = tr, budget = budget, rev = curRev,
        acts = acts, idx = 1, found = found == true, detour = detour, allowMobDig = allowMobDig }
    local first=acts[1] -- 记录不得不穿越的岩浆，避免在同一格连续重算
    plan.lavaChecked=B.Liquid(first.c,first.r)=="lava" or B.Liquid(first.c,first.r+B.UpSign())=="lava"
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
    if idx > oldIdx then plan.lavaChecked=nil; plan.frame = tonumber(data and data.mcfFrame) or plan.frame end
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
-- 清理过期缓存、计划和个体状态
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
    local shared=B.Shared(false) -- 保存裁剪后的引用
    if shared and shared.nav then shared.nav.plans,shared.nav.miss,shared.nav.states=plans,misses,states end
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
    local oldUp=B.UpSign -- 自测地图固定向上为负行
    B.UpSign=function() return -1 end -- 自测方向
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
    -- 两格宽、深至边界的壕沟：掉下去爬不上来，只能垫桥过去
    solid[5 * 4096 + 6] = nil
    solid[6 * 4096 + 6] = nil
    solid[5 * 4096 + 7] = nil
    solid[6 * 4096 + 7] = nil
    solid[7 * 4096 + 6],solid[7 * 4096 + 7]=nil,nil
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
    B.UpSign=oldUp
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
