-- modules/blocks/scripts/cavebg.lua —— 矿洞岩石背景
-- 主世界岩层范围内的非实心格（空气 / 火把 / 玻璃等）以及液体格（水 / 岩浆，本身半透明）后面铺一层压暗的岩石贴图，矿洞里不再透出天空。
-- 世界层控件永远盖在人物 / 生物特效之上，背景只能用引擎特效精灵（z 在天空 / 日月之前、人物之后）。
-- 每格 1 个精灵；镜头移动时离开视野的精灵用 SetEffectPosition 挪给新进视野的格子，不删建；
-- 首次铺满按时间预算分帧完成，稳态（视野 / 方块数据没变）整帧零调用。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local CG = {}
MCFBlocks.CaveBg = CG
CG.FILES = { stone = "effects/mcf_cavebg_stone.lua", deep = "effects/mcf_cavebg_deep.lua",
    dirt = "effects/mcf_cavebg_dirt.lua" }
CG.FAMILIES = { "stone", "deep", "dirt" } -- 贴图族：石头层 / 深板岩层 / 泥土层
CG.SPAWN_MS = 2.0          -- 单显示帧最多花在铺背景上的毫秒数
CG.MIN_SPAWNS = 24         -- 每帧至少处理的格子数（时间接口分辨率粗时也能推进）
CG.MAX_EFFECTS = 6000      -- 背景精灵实例上限
CG.MARGIN = 2              -- 视野外扩格数：镜头小幅平移不触发挪动
CG.ROW_SCALE = 4096        -- 格子编码 = 列号 × ROW_SCALE + 行号
CG.enabled = true          -- 总开关
CG.have = {}               -- 格子键 -> 特效 id
CG.family = {}             -- 格子键 -> 贴图族
CG.want = {}               -- 当前视野内需要背景的格子键 -> 贴图族
CG.code = {}               -- 格子键 -> 格子编码（排序 / 定位用）
CG.free = { stone = {}, deep = {}, dirt = {} } -- 空闲特效 id（按贴图族分池）
CG.queue = {}              -- 待铺的格子键
CG.head = 1                -- 队列头
CG.RETRY_FRAMES = 30       -- 有格子没铺上（引擎拒绝生成 / 到达上限）时，隔多少显示帧再试
CG.retryIn = 0             -- 重试倒计时（显示帧）
CG.viewKey = nil           -- 上次对账时的视野 / 数据签名
CG.count = 0               -- 存活特效数（在用 + 空闲）
CG.warned = false          -- 超上限日志只写一次
CG.paths = nil             -- 贴图族 -> 特效文件完整路径（首次使用时解析）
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
-- 特效文件完整路径：SpawnEffectEx 只认带模组根目录的路径
local function FilePath(family)
    if CG.paths == nil then CG.paths = {} end
    local p = CG.paths[family]
    if p == nil then
        p = CG.FILES[family]
        if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then p = MCF_SID.Join(p) end
        CG.paths[family] = p
    end
    return p
end
-- 生成一格背景精灵，返回特效 id（失败返回 nil）
local function Spawn(x, y, family)
    if type(SpawnEffectEx) ~= "function" then return nil end
    local ok, id = MCF_Invoke(SpawnEffectEx, FilePath(family), { x = x, y = y, z = 0 }, { x = 0, y = 1, z = 0 })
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
        Util.Log("cave bg first spawn family=" .. tostring(family) .. " id=" .. tostring(id)
            .. " x=" .. tostring(x) .. " y=" .. tostring(y) .. " file=" .. tostring(FilePath(family)))
    end
    return id
end
-- 把某格的精灵放回空闲池（特效不销毁，挪给下一个同贴图族的格子）
function CG.Release(key)
    local id = CG.have[key]
    local family = CG.family[key]
    CG.have[key] = nil
    CG.family[key] = nil
    local list = CG.free[family]
    if id ~= nil and list ~= nil then list[#list + 1] = id end
end
-- 取消全部背景精灵并清空账本（换图 / 换维度 / 关闭渲染）。返回取消的数量
function CG.Clear()
    local ids = {} -- 需要取消的特效 id
    local i, j, key, family, list -- 索引 / 格子键 / 贴图族 / 空闲池
    for key in pairs(CG.have) do ids[#ids + 1] = CG.have[key] end
    for i = 1, #CG.FAMILIES do
        family = CG.FAMILIES[i]
        list = CG.free[family]
        for j = 1, #list do ids[#ids + 1] = list[j] end
    end
    if type(CancelEffect) == "function" then
        for i = 1, #ids do MCF_Invoke(CancelEffect, ids[i]) end
    end
    CG.have = {}
    CG.family = {}
    CG.want = {}
    CG.code = {}
    CG.free = { stone = {}, deep = {}, dirt = {} }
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
    local key, family, id, code, col, row, free -- 格子键 / 贴图族 / 特效 id / 格子编码 / 列 / 行 / 空闲池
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
            free = CG.free[family]
            id = nil
            while id == nil and #free > 0 do
                local candidate = free[#free] -- 待复用的空闲精灵
                free[#free] = nil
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
                id = Spawn(x, y, family)
            elseif id == nil and not CG.warned then
                CG.warned = true
                Util.Log("cave bg effect cap reached: " .. tostring(CG.MAX_EFFECTS))
            end
            if id ~= nil then
                CG.have[key] = id
                CG.family[key] = family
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
-- 显示帧：由 MCFBlocks.OnUpdate 在 NightMask.Frame 之后调用。返回本帧处理的格子数
function CG.Frame(colFrom, colTo, rowFrom, rowTo)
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
