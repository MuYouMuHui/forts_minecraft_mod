-- modules/blocks/scripts/cavebg.lua —— 矿洞岩石背景 + 受光亮度分档
-- 主世界岩层范围内的非实心格（空气 / 火把 / 玻璃等）以及液体格（水 / 岩浆，本身半透明）后面铺一层压暗的岩石贴图，矿洞里不再透出天空。
-- 世界层控件永远盖在人物 / 生物特效之上，背景只能用引擎特效精灵（z 在天空 / 日月之前、人物之后）。
-- 每格 1 个精灵；镜头移动时离开视野的精灵用 SetEffectPosition 挪给新进视野的格子，不删建；
-- 背景不参与缩放 LOD / 平铺合批：任何缩放档位都按逐格形式渲染（合批拉伸会让背景方块错位穿帮）；
-- 受光格按 Render.NightCellKeep 的保留亮度换用对应压暗档位的贴图（0 档 = 原贴图，1..15 档逐级压暗），离开光照回到 0 档；
-- 受光格按 Render.NightCellKeep 的保留亮度换用对应压暗档位的贴图（0 档 = 原贴图，1..15 档逐级压暗），离开光照回到 0 档；
-- 首次铺满按时间预算分帧完成，稳态（视野 / 方块数据没变且亮度档位没变）整帧零调用。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local CG = {}
MCFBlocks.CaveBg = CG
CG.FILES = { stone = "effects/mcf_cavebg_stone.lua", deep = "effects/mcf_cavebg_deep.lua",
    dirt = "effects/mcf_cavebg_dirt.lua" }
CG.TIER_FMT = "effects/mcf_cavebg_%s_d%d.lua" -- 压暗档位特效文件（d1..d15）
CG.FAMILIES = { "stone", "deep", "dirt" } -- 贴图族：石头层 / 深板岩层 / 泥土层
CG.MAX_BIN = 15            -- 背景亮度档位上限：0 = 原贴图，1..15 依次压暗
CG.BIN_STEP = 16           -- 每档亮度差（0-255 尺度），共 16 档
CG.MAX_FREE = 1200         -- 空闲特效池总上限（超出直接取消，避免分档池膨胀）
CG.SPAWN_MS = 2.0          -- 单显示帧最多花在铺背景上的毫秒数
CG.MIN_SPAWNS = 24         -- 每帧至少处理的格子数（时间接口分辨率粗时也能推进）
CG.MAX_EFFECTS = 12000     -- 背景精灵实例上限（可用 SetBudget 调整）
CG.MAX_SKIP_PER_FRAME = 128 -- 单帧最多延后处理的失败候选数
CG.MARGIN = 2              -- 视野外扩格数：镜头小幅平移不触发挪动
CG.ROW_SCALE = 4096        -- 行编码基数，按实际地图高度扩展
CG.enabled = true          -- 总开关（画质档位）
CG.allowed = true          -- 模式开关：框架布局下发，起床战争禁用背景方块生成
CG.CELLS = {}              -- 格子键 -> 当前亮度档位（0..MAX_BIN）
CG.have = {}               -- 格子键 -> 特效 id
CG.family = {}             -- 格子键 -> 贴图族
CG.want = {}               -- 当前视野内需要背景的格子键 -> 贴图族
CG.lightBin = {}           -- 本帧受光格的亮度档位（含队列里还没铺的格子）
CG.freeCount = 0           -- 空闲池中的特效总数
local function NewPools()
    local pools = {} -- 贴图族 -> 档位 -> 空闲特效 id 列表
    local f, b -- 贴图族索引 / 档位
    for f = 1, #CG.FAMILIES do
        local fam = CG.FAMILIES[f]
        local byBin = {}
        for b = 0, CG.MAX_BIN do byBin[b] = {} end
        pools[fam] = byBin
    end
    return pools
end
CG.free = NewPools()
CG.queue = {}              -- 待铺的格子键
CG.head = 1                -- 队列头
CG.RETRY_FRAMES = 30       -- 有格子没铺上（引擎拒绝生成 / 到达上限）时，隔多少显示帧再试
CG.retryIn = 0             -- 重试倒计时（显示帧）
CG.viewKey = nil           -- 当前视口与地形版本
CG.count = 0               -- 存活特效数（在用 + 空闲）
CG.warned = false          -- 超上限日志只写一次
CG.paths = nil             -- 贴图族 -> 档位 -> 特效文件完整路径（首次使用时解析）
CG.stat = { replan = 0, spawned = 0, moved = 0, failed = 0, cleared = 0 } -- 诊断计数

-- 设置背景精灵实例上限与空闲池上限（只作用于本机显示）
function CG.SetBudget(maxEffects, maxFree)
    local m = tonumber(maxEffects)
    if m ~= nil and m >= 64 and m <= 100000 then
        m = math.floor(m)
        if CG.MAX_EFFECTS ~= m then
            CG.MAX_EFFECTS = m
            CG.warned = false
        end
    end
    local f = tonumber(maxFree)
    if f ~= nil and f >= 0 and f <= CG.MAX_EFFECTS then CG.MAX_FREE = math.floor(f) end
    return CG.MAX_EFFECTS
end
-- 读当前时间（秒）；引擎接口不可用时返回 nil
local function Now()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" then return t end
    end
    return nil
end
-- 保留亮度（0-255）换算成背景压暗档位：255 -> 0 档，逐档差 16
function CG.BinFor(keep)
    local v = tonumber(keep) or 255
    if v >= 255 then return 0 end
    if v <= 0 then return CG.MAX_BIN end
    local b = math.floor((255 - v) / CG.BIN_STEP + 0.5)
    if b < 0 then b = 0 elseif b > CG.MAX_BIN then b = CG.MAX_BIN end
    return b
end
-- 特效文件完整路径：SpawnEffectEx 只认带模组根目录的路径
local function FilePath(family, bin)
    if CG.paths == nil then CG.paths = {} end
    local per = CG.paths[family]
    if per == nil then per = {}; CG.paths[family] = per end
    local b = bin or 0
    local p = per[b]
    if p == nil then
        if b <= 0 then
            p = CG.FILES[family]
        else
            p = string.format(CG.TIER_FMT, family, b)
        end
        if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then p = MCF_SID.Join(p) end
        per[b] = p
    end
    return p
end
-- 生成一格背景精灵，返回特效 id（失败返回 nil）
local function Spawn(x, y, family, bin)
    if type(SpawnEffectEx) ~= "function" then return nil end
    local b = bin or 0
    local ok, id = MCF_Invoke(SpawnEffectEx, FilePath(family, b), { x = x, y = y, z = 0 }, { x = 0, y = 1, z = 0 })
    if not ok or id == nil or id == 0 then
        CG.stat.failed = CG.stat.failed + 1
        if not CG.warnedSpawn then
            CG.warnedSpawn = true
            Util.Log("cave bg spawn failed family=" .. tostring(family))
        end
        return nil
    end
    CG.count = CG.count + 1
    CG.stat.spawned = CG.stat.spawned + 1
    return id
end
-- 把特效 id 放回对应贴图族 / 档位的空闲池；池总量超限则直接取消
local function PoolPut(family, bin, id)
    local byBin = CG.free[family]
    local list = (byBin ~= nil) and byBin[bin or 0] or nil
    if list ~= nil and CG.freeCount < CG.MAX_FREE then
        list[#list + 1] = id
        CG.freeCount = CG.freeCount + 1
    elseif type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, id)
        CG.count = CG.count - 1
    end
end
-- 取一个格子坐标上的指定档位精灵：优先挪空闲池，不够再生成新的
local function AcquireAt(x, y, family, bin)
    local byBin = CG.free[family]
    local free = (byBin ~= nil) and byBin[bin] or nil
    local id = nil
    while id == nil and free ~= nil and #free > 0 do
        local candidate = free[#free] -- 待复用的空闲精灵
        free[#free] = nil
        CG.freeCount = CG.freeCount - 1
        if type(SetEffectPosition) == "function" then
            local ok, found = MCF_Invoke(SetEffectPosition, candidate, { x = x, y = y, z = 0 })
            if ok and found == true then
                CG.stat.moved = CG.stat.moved + 1
                id = candidate
            else
                CG.count = CG.count - 1 -- 这个精灵已经不在了，丢掉该 id
            end
        elseif type(CancelEffect) == "function" then
            MCF_Invoke(CancelEffect, candidate)
            CG.count = CG.count - 1
        end
    end
    if id == nil and CG.count < CG.MAX_EFFECTS then
        id = Spawn(x, y, family, bin)
    elseif id == nil and not CG.warned then
        CG.warned = true
        Util.Log("cave bg effect cap reached: " .. tostring(CG.MAX_EFFECTS))
    end
    return id
end
-- 把某格的精灵放回空闲池（特效不销毁，挪给下一个同贴图族 / 档位的格子）
function CG.Release(key)
    local id = CG.have[key]
    local family = CG.family[key]
    local bin = CG.CELLS[key] or 0
    CG.have[key] = nil
    CG.family[key] = nil
    CG.CELLS[key] = nil
    if id ~= nil and family ~= nil then PoolPut(family, bin, id) end
end
-- 换某格的背景亮度档位：取新档精灵挪到位，再把旧档精灵放回空闲池
local function SetVariant(key, col, row, family, newBin)
    local oldBin = CG.CELLS[key] or 0
    if oldBin == newBin or family == nil then return false end
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    if cell <= 0 then return false end
    local x = Grid.originX + (col + 0.5) * cell -- 格中心世界 x
    local y = Grid.originY + (row + 0.5) * cell -- 格中心世界 y
    local newId = AcquireAt(x, y, family, newBin)
    if newId == nil then return false end
    local oldId = CG.have[key]
    CG.have[key] = newId
    CG.family[key] = family
    CG.CELLS[key] = newBin
    if oldId ~= nil then PoolPut(family, oldBin, oldId) end
    return true
end
-- 取消全部背景精灵并清空账本（换图 / 换维度 / 关闭渲染）。返回取消的数量
function CG.Clear()
    local ids = {} -- 需要取消的特效 id
    local i, j, b, key, family, byBin, list -- 索引 / 格子键 / 贴图族 / 档位 / 空闲池
    for key in pairs(CG.have) do ids[#ids + 1] = CG.have[key] end
    for i = 1, #CG.FAMILIES do
        family = CG.FAMILIES[i]
        byBin = CG.free[family]
        if byBin ~= nil then
            for b = 0, CG.MAX_BIN do
                list = byBin[b]
                if list ~= nil then
                    for j = 1, #list do ids[#ids + 1] = list[j] end
                end
            end
        end
    end
    if type(CancelEffect) == "function" then
        for i = 1, #ids do MCF_Invoke(CancelEffect, ids[i]) end
    end
    CG.have = {}
    CG.family = {}
    CG.CELLS = {}
    CG.want = {}
    CG.lightBin = {}
    CG.free = NewPools()
    CG.freeCount = 0
    CG.queue = {}
    CG.head = 1
    CG.retryIn = 0
    CG.viewKey = nil
    CG.binState = nil
    CG.count = 0
    CG.stat.cleared = CG.stat.cleared + #ids
    return #ids
end
-- 模式开关：false 时立刻取消已生成的背景精灵并停止后续生成；nil / true 表示允许
function CG.SetAllowed(flag)
    local want = (flag ~= false)
    if CG.allowed == want then return false end
    CG.allowed = want
    if not want then
        if CG.count > 0 or CG.viewKey ~= nil then CG.Clear() end
        CG.want = {}
        CG.lightBin = {}
        CG.queue = {}
        CG.head = 1
        CG.viewKey = nil
    end
    return true
end
local function CameraCentreCells(c1, r1, c2, r2)
    local cell = tonumber(Grid.cellSize) or 128
    local ox, oy = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0
    local cx, cy = ((c1 or 0) + (c2 or 0) + 1) * 0.5, ((r1 or 0) + (r2 or 0) + 1) * 0.5
    if type(GetCamera) == "function" then
        local ok, cam = MCF_Invoke(GetCamera)
        if ok and type(cam) == "table" and tonumber(cam.MinX) and tonumber(cam.MaxX)
            and tonumber(cam.MinY) and tonumber(cam.MaxY) then
            cx = ((cam.MinX + cam.MaxX) * 0.5 - ox) / cell
            cy = ((cam.MinY + cam.MaxY) * 0.5 - oy) / cell
        end
    end
    return cx, cy
end

local function KeyDist2(key, cx, cy)
    local scale = CG.scale or 4096
    local col = math.floor(key / scale)
    local row = key - col * scale
    local dx, dy = col + 0.5 - cx, row + 0.5 - cy
    return dx * dx + dy * dy
end

-- 按距镜头中心距离分环（每 4 格一环）排成由近到远顺序：O(N) 分桶，避免大队列比较排序开销
local function SortPending(queue, c1, r1, c2, r2)
    local n = #queue
    if n < 2 then return end
    local cx, cy = CameraCentreCells(c1, r1, c2, r2)
    local maxRing = 64
    local buckets = {}
    local b
    for b = 1, maxRing + 2 do buckets[b] = {} end
    local scale = CG.scale or 4096
    local i
    for i = 1, n do
        local k = queue[i]
        local col = math.floor(k / scale)
        local row = k - col * scale
        local dx, dy = math.abs(col + 0.5 - cx), math.abs(row + 0.5 - cy)
        local cheb = dx > dy and dx or dy
        local ring = math.floor(cheb / 4) + 1
        if ring > maxRing + 2 then ring = maxRing + 2 end
        local bucket = buckets[ring]
        bucket[#bucket + 1] = k
    end
    local out = 1
    for b = 1, maxRing + 2 do
        local bucket = buckets[b]
        local m = #bucket
        if m == 1 then
            queue[out] = bucket[1]
            out = out + 1
        elseif m > 1 then
            local j
            for j = 2, m do
                local v = bucket[j]
                local t = j - 1
                while t >= 1 and bucket[t] > v do
                    bucket[t + 1] = bucket[t]
                    t = t - 1
                end
                bucket[t + 1] = v
            end
            for j = 1, m do
                queue[out] = bucket[j]
                out = out + 1
            end
        end
    end
end

local function CancelId(id)
    if id == nil then return end
    if type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, id) end
    CG.count = math.max(0, CG.count - 1)
end

-- 容量满时先销毁不匹配的空闲池精灵再取消远处已铺精灵，真正释放 CG.count 名额
local function EvictFarther(maxEvict, referenceDist2, cx, cy, wantFamily, wantBin)
    local freed = 0
    local fam
    for fam, byBin in pairs(CG.free) do
        local b, list
        for b, list in pairs(byBin) do
            if (fam ~= wantFamily or b ~= (wantBin or 0)) and #list > 0 then
                while #list > 0 and freed < maxEvict do
                    local id = list[#list]
                    list[#list] = nil
                    CG.freeCount = math.max(0, CG.freeCount - 1)
                    CancelId(id)
                    freed = freed + 1
                end
            end
        end
    end
    if freed >= maxEvict then return freed end

    local candidates = {}
    local scanned = 0
    local key
    for key in pairs(CG.have) do
        local d2 = KeyDist2(key, cx, cy)
        if d2 > referenceDist2 * 1.15 then
            candidates[#candidates + 1] = { key = key, d2 = d2 }
        end
        scanned = scanned + 1
        if scanned >= 256 then break end
    end
    table.sort(candidates, function(a, b) return a.d2 > b.d2 end)
    local n = math.min(#candidates, maxEvict - freed)
    for i = 1, n do
        local k = candidates[i].key
        local id = CG.have[k]
        CG.have[k] = nil
        CG.family[k] = nil
        CG.CELLS[k] = nil
        CancelId(id)
    end
    return freed + n
end

-- 重新计算视野内需要背景的格子并与现有精灵对账：离开视野的进空闲池，新进视野的排队。返回排队数
function CG.Replan(c1, c2, r1, r2)
    local RK = MCFBlocks.Rock
    local opaque = R.opaque
    local liquid = R.liquid -- 液体方块表：水 / 岩浆（含流动变体）本身半透明，也要铺背景
    local want, queue = {}, {} -- 目标贴图与按列行排列的待铺队列
    local scale = math.max(CG.ROW_SCALE, Grid.rows) -- 每列的编码跨度
    if CG.scale and CG.scale ~= scale then CG.Clear() end
    CG.scale = scale
    local oldView = CG.viewKey -- 上次视口边界
    local reuse = oldView and oldView.rev == Store.rev and oldView.rock == RK.version
        and oldView.defs == opaque and oldView.rows == Grid.rows -- 同一地形下只查新露出的格子
    local col, row, t, family, key -- 当前列 / 行 / 方块类型 / 贴图族 / 格子键
    for col = c1, c2 do
        for row = r1, r2 do
            key = col * scale + row
            family = nil
            if reuse and col >= oldView[1] and col <= oldView[2] and row >= oldView[3] and row <= oldView[4] then
                family = CG.want[key]
            else
                t = Store.At(col, row)
                if t == 0 or (opaque and opaque[t] == false) or (liquid and liquid[t] ~= nil) then
                    family = RK.Family(col, row)
                end
            end
            if family ~= nil then
                want[key] = family
                if CG.have[key] == nil or CG.family[key] ~= family then queue[#queue + 1] = key end
            end
        end
    end
    for key in pairs(CG.have) do
        if want[key] ~= CG.family[key] then CG.Release(key) end
    end
    CG.want = want
    CG.binState = nil
    CG.stat.replan = CG.stat.replan + 1
    SortPending(queue)
    CG.queue = queue
    CG.head = 1
    CG.retryIn = 0
    return #queue
end
-- 按预算消化队列：优先挪空闲精灵，不够再生成新的。返回本帧处理的格子数
function CG.Pump()
    if CG.retryIn > 0 then
        CG.retryIn = CG.retryIn - 1
        return 0
    end
    local qLen = #CG.queue
    if CG.head > qLen then return 0 end
    local queue = {}
    local i
    for i = CG.head, qLen do
        local k = CG.queue[i]
        if k ~= nil and CG.want[k] ~= nil and CG.have[k] == nil then queue[#queue + 1] = k end
    end
    local n = #queue
    if n == 0 then
        CG.queue = {}
        CG.head = 1
        CG.retryIn = 0
        return 0
    end
    local cx, cy = CameraCentreCells(nil, nil, nil, nil)
    local cell = tonumber(Grid.cellSize) or 0
    local ox, oy = Grid.originX, Grid.originY
    local t0 = Now()
    local done, failedCount, evictedTotal = 0, 0, 0
    local remaining = {}
    local maxDefer = math.max(CG.MAX_SKIP_PER_FRAME, CG.MIN_SPAWNS * 2)

    local idx
    for idx = 1, n do
        local key = queue[idx]
        local family = CG.want[key]
        if family ~= nil and CG.have[key] == nil then
            if cell <= 0 then
                remaining[#remaining + 1] = key
            else
                local col = math.floor(key / CG.scale)
                local row = key - col * CG.scale
                local x = ox + (col + 0.5) * cell
                local y = oy + (row + 0.5) * cell
                local bin = CG.lightBin[key] or 0
                if bin < 0 then bin = 0 elseif bin > CG.MAX_BIN then bin = CG.MAX_BIN end
                local id = AcquireAt(x, y, family, bin)
                if id == nil and CG.count >= CG.MAX_EFFECTS and evictedTotal < 64 then
                    local ev = EvictFarther(8, KeyDist2(key, cx, cy), cx, cy, family, bin)
                    evictedTotal = evictedTotal + ev
                    if ev > 0 then id = AcquireAt(x, y, family, bin) end
                end
                if id ~= nil then
                    CG.have[key] = id
                    CG.family[key] = family
                    CG.CELLS[key] = bin
                    done = done + 1
                else
                    failedCount = failedCount + 1
                    remaining[#remaining + 1] = key
                end
            end
        end
        if done >= CG.MIN_SPAWNS then
            local t1 = Now()
            if t1 == nil or t0 == nil or (t1 - t0) * 1000 >= CG.SPAWN_MS then
                for j = idx + 1, n do remaining[#remaining + 1] = queue[j] end
                break
            end
        end
        if failedCount >= maxDefer then
            for j = idx + 1, n do remaining[#remaining + 1] = queue[j] end
            break
        end
    end

    if #remaining > 0 then
        if done == 0 and failedCount > 0 then
            CG.retryIn = CG.RETRY_FRAMES
        elseif failedCount >= maxDefer and done * 4 < failedCount then
            CG.retryIn = 2
        end
        SortPending(remaining)
    else
        CG.retryIn = 0
    end
    CG.queue = remaining
    CG.head = 1
    return done
end

-- 视口、目标格或光照变化时才对账。沿用上一轮的受光键，确保移走光源后能复原。
local function SyncLightBins(c1, c2, r1, r2)
    local n = R.night -- 方块层实际采用的光照
    local prevState = CG.binState -- 上一轮已成功提交的亮度输入
    if prevState and prevState.alpha == n.alpha and prevState.cave == n.caveAlpha
        and prevState.key == n.sourceKey and prevState.holes == n.holes and prevState.lights == n.lights
        and prevState.alphaAt == n.alphaAt and prevState.max == n.maxLevel then return end
    local previous = CG.lightBin -- 上轮受光格
    local bins = {} -- 本轮受光格
    local NM = MCFBlocks.NightMask
    local keepFn = R.NightCellKeep
    if type(NM) == "table" and type(keepFn) == "function" then
        local cell = tonumber(Grid.cellSize) or 0 -- 格边长
        local ox, oy = Grid.originX, Grid.originY -- 网格原点
        local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0 -- 网格列数 / 行数
        local function visitList(rects)
            if type(rects) ~= "table" or cell <= 0 then return end
            local i
            for i = 1, #rects do
                local q = rects[i]
                if type(q) == "table" then
                    local cc1 = math.floor(((tonumber(q.x1) or ox) - ox) / cell + 0.01)
                    local cc2 = math.ceil(((tonumber(q.x2) or ox) - ox) / cell - 0.01) - 1
                    local rr1 = math.floor(((tonumber(q.y1) or oy) - oy) / cell + 0.01)
                    local rr2 = math.ceil(((tonumber(q.y2) or oy) - oy) / cell - 0.01) - 1
                    if cc1 < c1 then cc1 = c1 end
                    if rr1 < r1 then rr1 = r1 end
                    if cc2 > c2 then cc2 = c2 end
                    if rr2 > r2 then rr2 = r2 end
                    if cc1 < 0 then cc1 = 0 end
                    if rr1 < 0 then rr1 = 0 end
                    if cc2 > cols - 1 then cc2 = cols - 1 end
                    if rr2 > rows - 1 then rr2 = rows - 1 end
                    local col, row, key, bin, prev -- 列 / 行 / 格子键 / 档位 / 已有档位
                    for col = cc1, cc2 do
                        for row = rr1, rr2 do
                            key = col * CG.scale + row
                            if CG.have[key] ~= nil or CG.want[key] ~= nil then
                                bin = CG.BinFor(keepFn(col, row))
                                prev = bins[key]
                                if prev == nil or bin < prev then bins[key] = bin end
                            end
                        end
                    end
                end
            end
        end
        visitList(n.holes)
        visitList(n.lights)
    end
    local complete = true -- 换档失败时保留旧键并在下一帧重试
    local key, bin -- 格子编码和目标亮度
    for key in pairs(previous) do
        if bins[key] == nil and CG.have[key] and CG.CELLS[key] ~= 0 then bins[key] = 0 end
    end
    for key, bin in pairs(bins) do
        if CG.have[key] and CG.CELLS[key] ~= bin then
            local col = math.floor(key / CG.scale) -- 列号
            if not SetVariant(key, col, key - col * CG.scale, CG.family[key], bin) then complete = false end
        end
    end
    CG.lightBin = bins
    CG.binState = complete and { alpha = n.alpha, cave = n.caveAlpha, key = n.sourceKey,
        holes = n.holes, lights = n.lights, alphaAt = n.alphaAt, max = n.maxLevel } or nil
end
-- 显示帧：由 MCFBlocks.OnUpdate 在 NightMask.Frame 之后调用。返回本帧处理的格子数
function CG.Frame(colFrom, colTo, rowFrom, rowTo)
    local ZL = MCFBlocks.ZoomLod
-- 背景不走缩放 LOD：始终逐格；旧的平铺合批状态只清一次
    if CG.batchActive == true then
        local batching = MCFBlocks.Batching
        if batching ~= nil and type(batching.ClearCave) == "function" then batching.ClearCave() end
    end
    CG.batchActive = false
-- 模式禁用（起床战争）：不生成任何背景方块精灵，已有精灵立即清掉
    if CG.allowed ~= true then
        if CG.count > 0 or CG.viewKey ~= nil then CG.Clear() end
        CG.want = {}
        CG.lightBin = {}
        CG.queue = {}
        CG.head = 1
        CG.viewKey = nil
        return 0
    end
    if type(ZL) == "table" and ZL.caveBgOff == true then
        if CG.lodOff ~= true then
            CG.lodOff = true
            if CG.count > 0 then CG.Clear() end
            CG.want = {}
            CG.lightBin = {}
            CG.queue = {}
            CG.head = 1
            CG.viewKey = nil
        end
        return 0
    end
    CG.lodOff = false
    local RK = MCFBlocks.Rock
    if CG.enabled ~= true or RK == nil or RK.on ~= true or R.enabled ~= true or not Grid.IsReady() then
        if CG.count > 0 or CG.viewKey ~= nil then CG.Clear() end
        return 0
    end
    RK.Sync()
    local margin = CG.MARGIN -- 视野外扩格数
    local c1, c2 = colFrom - margin, colTo + margin -- 外扩后的列范围
    local r1, r2 = rowFrom - margin, rowTo + margin -- 外扩后的行范围
    local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0 -- 网格列数 / 行数
    if c1 < 0 then c1 = 0 end
    if r1 < 0 then r1 = 0 end
    if c2 > cols - 1 then c2 = cols - 1 end
    if r2 > rows - 1 then r2 = rows - 1 end
    local view = CG.viewKey -- 上一轮对账边界及输入
    if not view or view[1] ~= c1 or view[2] ~= c2 or view[3] ~= r1 or view[4] ~= r2
        or view.rev ~= Store.rev or view.rock ~= RK.version or view.defs ~= R.opaque or view.rows ~= rows then
        CG.Replan(c1, c2, r1, r2)
        CG.viewKey = { c1, c2, r1, r2, rev = Store.rev, rock = RK.version, defs = R.opaque, rows = rows }
    end
    SyncLightBins(c1, c2, r1, r2)
    return CG.Pump()
end
-- Render.Clear 时一并清掉背景精灵（换图 / 换维度 / 关闭渲染 / 离开战局）
if type(R) == "table" and type(R.Clear) == "function" then
    local baseClear = R.Clear
    function R.Clear()
        baseClear()
        CG.Clear()
    end
end
