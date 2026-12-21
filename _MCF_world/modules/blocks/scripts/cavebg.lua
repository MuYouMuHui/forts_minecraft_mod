-- modules/blocks/scripts/cavebg.lua —— 矿洞岩石背景 + 受光亮度分档
-- 主世界岩层范围内的非实心格（空气 / 火把 / 玻璃等）以及液体格（水 / 岩浆，本身半透明）后面铺一层压暗的岩石贴图，矿洞里不再透出天空。
-- 世界层控件永远盖在人物 / 生物特效之上，背景只能用引擎特效精灵（z 在天空 / 日月之前、人物之后）。
-- 每格 1 个精灵；镜头移动时离开视野的精灵用 SetEffectPosition 挪给新进视野的格子，不删建；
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
CG.MAX_EFFECTS = 6000      -- 背景精灵实例上限
CG.MARGIN = 2              -- 视野外扩格数：镜头小幅平移不触发挪动
CG.ROW_SCALE = 4096        -- 格子编码 = 列号 × ROW_SCALE + 行号
CG.enabled = true          -- 总开关
CG.CELLS = {}              -- 格子键 -> 当前亮度档位（0..MAX_BIN）
CG.have = {}               -- 格子键 -> 特效 id
CG.family = {}             -- 格子键 -> 贴图族
CG.want = {}               -- 当前视野内需要背景的格子键 -> 贴图族
CG.code = {}               -- 格子键 -> 格子编码（排序 / 定位用）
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
CG.viewKey = nil           -- 上次对账时的视野 / 数据签名
CG.count = 0               -- 存活特效数（在用 + 空闲）
CG.warned = false          -- 超上限日志只写一次
CG.paths = nil             -- 贴图族 -> 档位 -> 特效文件完整路径（首次使用时解析）
CG.DIAG = true              -- 诊断日志开关
CG.diagFrames = 0           -- 已过的显示帧数
CG.diagFirst = false        -- 引擎接口自检是否已写日志
CG.diagOff = false          -- 关闭原因是否已写日志
CG.diagReplan = false       -- 首次对账是否已写日志
CG.diagSpawn = false        -- 首次生成是否已写日志
CG.stat = { replan = 0, spawned = 0, moved = 0, failed = 0, cleared = 0 } -- 诊断计数
-- 表里的键数量（诊断用）
local function Count(t)
    local n = 0 -- 键数量
    if type(t) ~= "table" then return 0 end
    for _ in pairs(t) do n = n + 1 end
    return n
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
    if CG.DIAG and not CG.diagSpawn then
        CG.diagSpawn = true
        Util.Log("cave bg first spawn family=" .. tostring(family) .. " bin=" .. tostring(b) .. " id=" .. tostring(id)
            .. " x=" .. tostring(x) .. " y=" .. tostring(y) .. " file=" .. tostring(FilePath(family, b)))
    end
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
        else
            id = candidate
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
    CG.code = {}
    CG.lightBin = {}
    CG.free = NewPools()
    CG.freeCount = 0
    CG.queue = {}
    CG.head = 1
    CG.retryIn = 0
    CG.viewKey = nil
    CG.count = 0
    CG.stat.cleared = CG.stat.cleared + #ids
    return #ids
end
-- 重新计算视野内需要背景的格子并与现有精灵对账：离开视野的进空闲池，新进视野的排队。返回排队数
function CG.Replan(c1, c2, r1, r2)
    local RK = MCFBlocks.Rock
    local opaque = R.opaque
    local liquid = R.liquid -- 液体方块表：水 / 岩浆（含流动变体）本身半透明，也要铺背景
    local want, code = {}, {}
    local col, row, t, family, key -- 当前列 / 行 / 方块类型 / 贴图族 / 格子键
    for col = c1, c2 do
        for row = r1, r2 do
            t = Store.At(col, row)
            if t == 0 or (opaque ~= nil and opaque[t] == false)
                or (liquid ~= nil and liquid[t] ~= nil) then
                family = RK.Family(col, row)
                if family ~= nil then
                    key = col .. ":" .. row
                    want[key] = family
                    code[key] = col * CG.ROW_SCALE + row
                end
            end
        end
    end
    for key in pairs(CG.have) do
        if want[key] ~= CG.family[key] then CG.Release(key) end
    end
    CG.want = want
    CG.code = code
    CG.stat.replan = CG.stat.replan + 1
    if CG.DIAG and not CG.diagReplan then
        CG.diagReplan = true
        Util.Log("cave bg diag replan view=" .. tostring(c1) .. ".." .. tostring(c2)
            .. "," .. tostring(r1) .. ".." .. tostring(r2) .. " want=" .. tostring(Count(want))
            .. " rockCols=" .. tostring(Count(RK.top)) .. " dirtCols=" .. tostring(Count(RK.dirt)))
    end
    local queue = {} -- 待铺的格子键
    for key in pairs(want) do
        if CG.have[key] == nil then queue[#queue + 1] = key end
    end
    table.sort(queue, function(a, b) return code[a] < code[b] end)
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
    local queue = CG.queue
    if CG.head > #queue then return 0 end
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    local ox, oy = Grid.originX, Grid.originY -- 网格原点
    local t0 = Now() -- 本帧开始时间（秒）
    local done = 0 -- 本帧处理的格子数
    local failed = false -- 本帧是否有格子没铺上
    local key, family, bin, id, code, col, row -- 格子键 / 贴图族 / 亮度档位 / 特效 id / 格子编码 / 列 / 行
    while CG.head <= #queue and not failed do
        key = queue[CG.head]
        CG.head = CG.head + 1
        family = CG.want[key]
        if family ~= nil and CG.have[key] == nil and cell > 0 then
            code = CG.code[key]
            col = math.floor(code / CG.ROW_SCALE)
            row = code - col * CG.ROW_SCALE
            local x = ox + (col + 0.5) * cell -- 格中心世界 x
            local y = oy + (row + 0.5) * cell -- 格中心世界 y
            bin = CG.lightBin[key] or 0
            if bin < 0 then bin = 0 elseif bin > CG.MAX_BIN then bin = CG.MAX_BIN end
            id = AcquireAt(x, y, family, bin)
            if id ~= nil then
                CG.have[key] = id
                CG.family[key] = family
                CG.CELLS[key] = bin
            else
                failed = true
            end
        end
        done = done + 1
        if not failed and done >= CG.MIN_SPAWNS then
            local t1 = Now()
            if t1 == nil or t0 == nil or (t1 - t0) * 1000 >= CG.SPAWN_MS then break end
        end
    end
    if failed then
-- 没铺上的格子和队列里剩下的格子一起留到之后重试，本帧不再继续（避免对同一格反复生成）
        local rest = { key } -- 待重试的格子键
        local i -- 剩余队列索引
        for i = CG.head, #queue do rest[#rest + 1] = queue[i] end
        CG.queue = rest
        CG.head = 1
        CG.retryIn = CG.RETRY_FRAMES
    elseif CG.head > #queue then
        CG.queue = {}
        CG.head = 1
    end
    return done
end
-- 逐帧同步受光格的背景亮度档位：统计本帧受光格（方块光镂空 + 调试光）的目标档位，
-- 已铺精灵的格子换档，离开光照的格子回到 0 档；结果留给 Pump 给新铺格子选档
local function SyncLightBins(c1, c2, r1, r2)
    local bins = {} -- 本帧受光格 -> 档位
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
                            key = col .. ":" .. row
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
        local BL = NM.BlockLight
        if type(BL) == "table" then visitList(BL.holeRects) end
        local S = NM.state
        if type(S) == "table" then visitList(S.lights) end
    end
    local key -- 格子键
    for key in pairs(CG.have) do
        local cur = CG.CELLS[key] or 0
        local want = bins[key] or 0
        if want ~= cur then
            local cs, rs = string.match(key, "^(%-?%d+):(%-?%d+)$")
            if cs ~= nil then
                SetVariant(key, tonumber(cs), tonumber(rs), CG.family[key], want)
            end
        end
    end
    CG.lightBin = bins
end
-- 显示帧：由 MCFBlocks.OnUpdate 在 NightMask.Frame 之后调用。返回本帧处理的格子数
function CG.Frame(colFrom, colTo, rowFrom, rowTo)
    local batching = MCFBlocks.Batching
    local ZL = MCFBlocks.ZoomLod
    local minLevel = 1
    if type(ZL) == "table" and type(ZL.Config) == "table" then
        minLevel = tonumber(ZL.Config.CaveBatchMinLevel) or 1
    end
    local useBatch = (batching ~= nil and type(batching.FrameCave) == "function"
        and type(batching.CaveEnabled) == "function" and batching.CaveEnabled() == true
        and ((type(ZL) ~= "table") or (tonumber(ZL.level) or 0) >= minLevel))
    if useBatch then
        CG.batchActive = true
        return batching.FrameCave(colFrom, colTo, rowFrom, rowTo)
    end
    if CG.batchActive == true then
        if batching ~= nil and type(batching.ClearCave) == "function" then batching.ClearCave() end
    end
    CG.batchActive = false
    if type(ZL) == "table" and ZL.caveBgOff == true then
        if CG.lodOff ~= true then
            CG.lodOff = true
            if CG.count > 0 then CG.Clear() end
            CG.want = {}
            CG.code = {}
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
        if CG.DIAG and not CG.diagOff then
            CG.diagOff = true
            Util.Log("cave bg diag off enabled=" .. tostring(CG.enabled) .. " rockOn=" .. tostring(RK ~= nil and RK.on)
                .. " renderOn=" .. tostring(R.enabled) .. " grid=" .. tostring(Grid.IsReady()))
        end
        if CG.count > 0 then CG.Clear() end
        return 0
    end
    RK.Sync()
    CG.diagOff = false
    if CG.DIAG then
        CG.diagFrames = CG.diagFrames + 1
        if not CG.diagFirst then
            CG.diagFirst = true
            Util.Log("cave bg diag api spawn=" .. tostring(type(SpawnEffectEx) == "function")
                .. " move=" .. tostring(type(SetEffectPosition) == "function")
                .. " cancel=" .. tostring(type(CancelEffect) == "function")
                .. " sid=" .. tostring(type(MCF_SID) == "table")
                .. " cell=" .. tostring(Grid.cellSize) .. " cols=" .. tostring(Grid.columns)
                .. " rows=" .. tostring(Grid.rows))
        end
        if CG.diagFrames % 300 == 1 then
            Util.Log("cave bg diag f=" .. tostring(CG.diagFrames) .. " want=" .. tostring(Count(CG.want))
                .. " have=" .. tostring(Count(CG.have)) .. " queue=" .. tostring(#CG.queue)
                .. " head=" .. tostring(CG.head) .. " count=" .. tostring(CG.count)
                .. " spawned=" .. tostring(CG.stat.spawned) .. " moved=" .. tostring(CG.stat.moved)
                .. " failed=" .. tostring(CG.stat.failed) .. " cleared=" .. tostring(CG.stat.cleared)
                .. " retry=" .. tostring(CG.retryIn))
        end
    end
    local margin = CG.MARGIN -- 视野外扩格数
    local c1, c2 = colFrom - margin, colTo + margin -- 外扩后的列范围
    local r1, r2 = rowFrom - margin, rowTo + margin -- 外扩后的行范围
    local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0 -- 网格列数 / 行数
    if c1 < 0 then c1 = 0 end
    if r1 < 0 then r1 = 0 end
    if c2 > cols - 1 then c2 = cols - 1 end
    if r2 > rows - 1 then r2 = rows - 1 end
    local key = c1 .. ":" .. c2 .. ":" .. r1 .. ":" .. r2 .. ":" .. tostring(Store.rev) .. ":" .. tostring(RK.version)
    if key ~= CG.viewKey then
        CG.viewKey = key
        CG.Replan(c1, c2, r1, r2)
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
