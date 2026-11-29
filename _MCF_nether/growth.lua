-- growth.lua —— 下界菌类自然生长 + 巨型菌长成
--
-- 流程（与主世界群系模组的“树苗”系统同构）：
--   1) 每 2 秒随机探几列，命中的菌岩地表若为空，就放一株小菌；
--   2) 小菌入队，25~70 秒后到期；和已有小菌列距太近的不入队；
--   3) 到期时挑一张固定模板，整棵树的所有格子必须全空（根部允许还是自己），
--      任何一格被地形 / 别的树占住就整株重试，绝不“缺一块”地长出来。
--
-- 联机一致性：
--   · 所有随机都取自 data.mcfNetherGrowth.pool（开局一次性抽满，按游标取用）；
--   · 队列 / 冷却 / 游标全部写 data，重进时随本模组存档一起恢复；
--   · 读写都走 mcf_blocks_*_dim，临时切到 1 号维度，不依赖本机当前视角，
--     因此各端同帧执行结果一致。
local Growth = {}
MCFNetherGrowth = Growth

local FPS = 25
local POOL_SIZE = 1024
local ADOPT_BATCH = 48
-- 蓝图字符 -> 角色（W 疣块伞盖、# 菌柄、V 藤；菌光体在长成时从 W 里随机替换）
local CHAR_ROLE = { ["#"] = "stem", W = "cap", V = "vine" }
-- 缺失方块提示去重（kind.key:role -> true）
local missingWarned = {}
-- 前向声明：WorldReady 里的模板自检要用（实际定义在下方）
local StampVariant = nil
local SPEC = nil
local KIND_BY_KEY = {}
local idCache = {}
-- 本模组注册结果回写的 id（name -> id），由 script.lua 在注册完成后推过来。
-- 优先用它：比跨脚本按名字查询少一次调用，也不会因为查询失败把某种方块漏掉。
local ownIds = {}
local upStep = nil
local gridCols, gridRows = 0, 0
local readyCheck, readyOk = -1000, false
local loggedReady, spawnLogs, grownLogs = false, 0, 0

local function Log(text)
    local line = "[MCF.Nether] growth: " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, line)
        return
    end
    if type(Log) == "function" then pcall(Log, line) end
end

local function CallFramework(name, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return nil end
    local target = MCF_Target("_mcf")
    if type(target) ~= "string" or target == "" then return nil end
    local ok, result = MCF_Invoke(MCF_CallScript, target, -1, name, args or {}, nil)
    if not ok then return nil end
    return result
end

-- 方块名 -> id；注册失败时返回 0 且不缓存（等下一波再问）
local function IdOf(name)
    if type(name) ~= "string" or name == "" then return 0 end
    local own = ownIds[name]
    if own ~= nil and own > 0 then return own end
    local cached = idCache[name]
    if cached ~= nil and cached > 0 then return cached end
    local ret = CallFramework("mcf_api_GetBlockId", { name })
    local id = 0
    if type(ret) == "table" and ret.ok == true then id = tonumber(ret.id) or 0 end
    if id > 0 then idCache[name] = id end
    return id
end

local function State(create)
    if type(data) ~= "table" then return nil end
    local st = data.mcfNetherGrowth
    if type(st) ~= "table" then
        if create ~= true then return nil end
        st = {
            pool = { values = {}, idx = 0 },
            queue = {}, cool = {}, done = {},
            scan = 0, lastWave = -1, lastGrow = -1,
        }
        data.mcfNetherGrowth = st
    end
    if type(st.queue) ~= "table" then st.queue = {} end
    if type(st.cool) ~= "table" then st.cool = {} end
    if type(st.done) ~= "table" then st.done = {} end
    return st
end

-- 随机池：开局前 30 秒（与主世界群系池同一窗口）一次性抽满；重进时帧号很大，
-- data 理应已恢复，若缺失就按 0.5 确定性降级 —— 绝不补抽，补抽会让重进端
-- 多出上千笔共享流抽取，直接导致 desync。
local function PoolSeed(st, frame)
    local pool = st.pool
    if type(pool) == "table" and type(pool.values) == "table"
        and #pool.values >= POOL_SIZE then return end
    if frame > FPS * 10 or type(GetRandomFloat) ~= "function" then return end
    local values = {}
    local i
    for i = 1, POOL_SIZE do
        local ok, v = MCF_Invoke(GetRandomFloat, 0, 1, "mcf nether growth pool")
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 elseif v > 1 then v = 1 end
            values[i] = v
        else
            values[i] = 0.5
        end
    end
    st.pool = { values = values, idx = 0 }
end

local function Take(st)
    local pool = st.pool
    if type(pool) ~= "table" or type(pool.values) ~= "table" or #pool.values == 0 then
        return 0.5
    end
    pool.idx = (math.floor(tonumber(pool.idx) or 0) + 1) % #pool.values
    return pool.values[pool.idx + 1]
end

local function RefreshGrid()
    local ret = CallFramework("mcf_api_GetGridInfo", {})
    if type(ret) == "table" and ret.ok == true and type(ret.data) == "table" then
        gridCols = tonumber(ret.data.columns) or 0
        gridRows = tonumber(ret.data.rows) or 0
    end
end

local function RefreshSky()
    local ret = CallFramework("mcf_api_GetSkyStep", {})
    if type(ret) == "table" and ret.ok == true then
        local v = tonumber(ret.skyStep)
        if v == 1 or v == -1 then upStep = v end
    end
end

-- 用“地形生成完成”而不是本机世界就绪做闸门：前者是共享 data 状态，各端同帧一致；
-- 后者取决于本机方块同步进度，晚到的端点会用不同的随机游标，直接导致 desync。
local function WorldReady(frame)
    if frame - readyCheck < 25 then return readyOk end
    readyCheck = frame
    local gen = CallFramework("mcf_api_DimGenDone", { SPEC.dim })
    local run = CallFramework("mcf_api_IsBlockRuntime", {})
    readyOk = type(gen) == "table" and gen.ok == true and gen.done == true
        and type(run) == "table" and run.ok == true and run.runtime == true
    if readyOk and gridCols == 0 then RefreshGrid() end
    if readyOk and upStep == nil then RefreshSky() end
    if readyOk and not loggedReady then
        loggedReady = true
        Log("ready dim=" .. tostring(SPEC.dim) .. " cols=" .. tostring(gridCols)
            .. " rows=" .. tostring(gridRows) .. " up=" .. tostring(upStep))
-- 一次性把每种菌用到的方块 id 打出来：哪个名字查不到（id=0）一眼可见，
-- 不用再靠"伞盖上有没有洞"反推。
        local parts = {}
        local k
        for k = 1, #(SPEC.kinds or {}) do
            local kind = SPEC.kinds[k]
            parts[#parts + 1] = string.format(
                "%s ground=%d fungus=%d stem=%d wart=%d light=%d vine=%d",
                tostring(kind.key), IdOf(kind.ground), IdOf(kind.fungus),
                IdOf(kind.stem), IdOf(kind.wart),
                (type(kind.light) == "string") and IdOf(kind.light) or 0,
                (type(kind.vine) == "string") and IdOf(kind.vine) or 0)
        end
        Log("ids " .. table.concat(parts, " | "))
-- 模板自检：每张表实际能盖出的格数 / 菌光体数。
-- 之后日志里的 "grown ... cells=" 和这里的 cells 对不上，就说明有字符没被识别
-- （下面会把未识别的字符列在 unknown= 里）。
        local a, b
        for a = 1, #(SPEC.kinds or {}) do
            local kind = SPEC.kinds[a]
            for b = 1, #(kind.variants or {}) do
                local variant = kind.variants[b]
                local cells = StampVariant(kind, variant, 0, 0)
                local caps, count = 0, 0
                local unknown, seen = {}, {}
                local rows = (type(variant) == "table") and variant.rows or {}
                local r, i
                for r = 1, #rows do
                    local line = tostring(rows[r])
                    for i = 1, #line do
                        local ch = string.sub(line, i, i)
                        if ch ~= " " and CHAR_ROLE[ch] == nil and not seen[ch] then
                            seen[ch] = true
                            unknown[#unknown + 1] = ch
                        end
                    end
                end
                if type(cells) == "table" then
                    count = #cells
                    for i = 1, #cells do
                        if cells[i][4] == "cap" then caps = caps + 1 end
                    end
                else
                    count = -1
                end
                local lmin = math.max(1, math.floor(tonumber(kind.lightMin) or 1))
                local lmax = math.max(lmin, math.floor(tonumber(kind.lightMax) or lmin))
                Log(string.format("template %s#%d cells=%d caps=%d light=%d-%d%s",
                    tostring(kind.key), b, count, caps, lmin, lmax,
                    (#unknown > 0) and (" unknown=" .. table.concat(unknown, ",")) or ""))
            end
        end
    end
    return readyOk
end

-- 站人地面（下界有基岩天花板，不能用“最靠天空的方块”）
local function GroundRows(from, count)
    local ret = CallFramework("mcf_ground_rows_dim", { SPEC.dim, from, count, 3 })
    if type(ret) ~= "table" then return {} end
    return ret
end

local function CellsAt(list)
    local ret = CallFramework("mcf_blocks_cells_dim", { SPEC.dim, list })
    if type(ret) ~= "table" then return nil end
    return ret
end

local function GrowCells(cells)
    local ret = CallFramework("mcf_blocks_grow_dim", { SPEC.dim, cells })
    if type(ret) ~= "table" then return 0 end
    return tonumber(ret[1] or ret.placed) or 0
end

local function QueuedCount(st, key)
    local n = 0
    local i
    for i = 1, #st.queue do
        if st.queue[i].key == key then n = n + 1 end
    end
    return n
end

local function IsQueued(st, col, row)
    local i
    for i = 1, #st.queue do
        local q = st.queue[i]
        if q.col == col and q.row == row then return true end
    end
    return false
end

-- 和队列里已有的小菌列距太近就不再入队：两株挨着长会把伞盖嵌到一起，
-- 植株看起来歪七扭八（"有时候会乱生成"的主因）。
local function TooCloseToQueue(st, col)
    local gap = math.max(2, math.floor(tonumber(SPEC.spacing) or 9))
    local i
    for i = 1, #st.queue do
        local q = st.queue[i]
        if q ~= nil and math.abs((tonumber(q.col) or 0) - col) < gap then
            return true
        end
    end
    return false
end

local function Enqueue(st, col, row, key, frame)
    if IsQueued(st, col, row) then return false end
    if TooCloseToQueue(st, col) then return false end
-- 被地形 / 建筑长期挡住的菌已经放弃长成：别每 45 秒重新收养再失败一轮
    if st.done[col .. ":" .. row] == true then return false end
    local lo = math.floor((tonumber(SPEC.growMinSeconds) or 25) * FPS)
    local hi = math.floor((tonumber(SPEC.growMaxSeconds) or 70) * FPS)
    if hi < lo then hi = lo end
    local due = frame + lo + math.floor(Take(st) * (hi - lo + 1))
    st.queue[#st.queue + 1] = { col = col, row = row, key = key, due = due, fails = 0 }
    return true
end

local function RemoveAt(st, index)
    if index >= 1 and index <= #st.queue then table.remove(st.queue, index) end
end

-- 收养世界生成时已经刷出的菌：分批扫列，地表最上层就是小菌的列才处理。
local function Adopt(st, frame)
    if gridCols < 1 then return end
    local from = math.floor(tonumber(st.scan) or 0)
-- 一轮扫完后再等 45 秒重新扫：玩家自己种下的菌也要能进生长队列，
-- 已入队的格会被 IsQueued 去重，长成后的茎也不会被当成菌再次收养。
    if from >= gridCols then
        if frame - (tonumber(st.lastAdopt) or -99999) < 45 * FPS then return end
        from = 0
        st.lastAdopt = frame
    end
    local batch = GroundRows(from, ADOPT_BATCH)
    local probes, metas = {}, {}
    local i, k
    for i = 1, #batch do
        local e = batch[i]
        local groundRow = tonumber(e.row) or -1
        local typeId = tonumber(e.type) or 0
        if groundRow >= 0 and typeId > 0 then
            for k = 1, #(SPEC.kinds or {}) do
                local kind = SPEC.kinds[k]
                if IdOf(kind.ground) == typeId then
                    local fungusRow = groundRow + upStep
                    probes[#probes + 1] = { tonumber(e.col) or 0, fungusRow }
                    metas[#metas + 1] = {
                        col = tonumber(e.col) or 0, row = fungusRow,
                        key = kind.key, fungusId = IdOf(kind.fungus),
                    }
                end
            end
        end
    end
    if #probes > 0 then
        local live = CellsAt(probes)
        if type(live) == "table" then
            for i = 1, #metas do
                if tonumber(live[i]) == metas[i].fungusId then
                    Enqueue(st, metas[i].col, metas[i].row, metas[i].key, frame)
                end
            end
        end
    end
    st.scan = from + ADOPT_BATCH
    if st.scan > gridCols then st.scan = gridCols end
end

-- 自然冒菌：每波随机探列，命中菌岩且上方为空就放一株。
local function Wave(st, frame)
    local waveFrames = math.max(1, math.floor((tonumber(SPEC.waveSeconds) or 2) * FPS))
    if frame - (tonumber(st.lastWave) or -1) < waveFrames then return end
    st.lastWave = frame
    if gridCols < 1 then
        RefreshGrid()
        if gridCols < 1 then return end
    end
    local probes = math.max(1, math.floor(tonumber(SPEC.probes) or 8))
    local chance = tonumber(SPEC.spawnChance) or 0
    local cap = math.max(1, math.floor(tonumber(SPEC.cap) or 40))
    local k, n
    for k = 1, #(SPEC.kinds or {}) do
        local kind = SPEC.kinds[k]
        if QueuedCount(st, kind.key) < cap then
            local groundId = IdOf(kind.ground)
            local fungusId = IdOf(kind.fungus)
            if groundId > 0 and fungusId > 0 then
                for n = 1, probes do
                    if QueuedCount(st, kind.key) >= cap then break end
                    local col = math.floor(Take(st) * gridCols)
                    if col < 0 then col = 0 elseif col >= gridCols then col = gridCols - 1 end
                    local cool = tonumber(st.cool[col]) or 0
                    if frame >= cool then
                        local rows = GroundRows(col, 1)
                        local e = rows[1]
                        if e ~= nil and tonumber(e.type) == groundId
                            and (tonumber(e.row) or -1) >= 0 then
                            local target = (tonumber(e.row) or 0) + upStep
                            if target >= 0 and target < gridRows and Take(st) < chance then
                                local live = CellsAt({ { col, target } })
                                if type(live) == "table" and (tonumber(live[1]) or 0) == 0 then
-- 附近已经有一株等着长大的菌：这一列先不种，免得长成一排挤在一起的小菌
                                    if TooCloseToQueue(st, col) then
                                        st.cool[col] = frame + 6 * FPS
                                    else
                                        local placed = GrowCells({ { col, target, fungusId } })
                                        if placed > 0 then
-- 这一格换了新的小菌：之前"放弃生长"的记账要清掉，新菌照样能长
                                            st.done[col .. ":" .. target] = nil
                                            Enqueue(st, col, target, kind.key, frame)
                                            st.cool[col] = frame + 6 * FPS
                                            if spawnLogs < 8 then
                                                spawnLogs = spawnLogs + 1
                                                Log("spawn " .. tostring(kind.key) .. " col="
                                                    .. tostring(col) .. " row=" .. tostring(target))
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

-- 按固定模板盖章：返回 { {col,row,id,role}, ... }
-- 模板左右对称、不再随机镜像：抽到哪张表就原样照抄，
-- 菌柄和伞盖的相对位置每棵树都一样（"跟主世界的树一样"）。
local lightWarned = false
function StampVariant(kind, variant, baseCol, baseRow, rng)
    if type(variant) ~= "table" or type(variant.rows) ~= "table" then return nil end
    local rows = variant.rows
    local count = #rows
    if count == 0 then return nil end
    local anchor = string.find(tostring(rows[count] or ""), "#", 1, true)
    if anchor == nil then return nil end
    local stemId = IdOf(kind.stem)
    local wartId = IdOf(kind.wart)
    if stemId <= 0 or wartId <= 0 then
        local why = tostring(kind.key) .. ((stemId <= 0) and ":stem" or ":wart")
        if not missingWarned[why] then
            missingWarned[why] = true
            Log("missing block id: " .. why)
        end
        return nil
    end
    local lightId = (type(kind.light) == "string") and IdOf(kind.light) or 0
-- 菌光体查不到时退回疣块：伞面中间宁可多一格疣块，也不能留个透天的洞。
    if lightId <= 0 then
        lightId = wartId
        if not lightWarned then
            lightWarned = true
            Log("light block missing (" .. tostring(kind.light) .. "), fallback to wart")
        end
    end
    local cells = {}
    local r
    for r = 1, count do
        local line = tostring(rows[r])
        local y = baseRow + upStep * (count - r)
        local i
        for i = 1, #line do
            local ch = string.sub(line, i, i)
            local role = CHAR_ROLE[ch]
            if role ~= nil then
                local id = 0
                if role == "stem" then
                    id = stemId
                elseif role == "cap" then
                    id = wartId
                elseif role == "vine" then
                    id = (kind.vine ~= nil) and IdOf(kind.vine) or 0
                end
                if id > 0 then
                    cells[#cells + 1] = { baseCol + (i - anchor), y, id, role }
                end
            end
        end
    end
-- 随机把伞盖上的几格 W 换成菌光体：候选 = 所有 cap 格，部分洗牌后取前 want 个。
-- rng == nil 时（启动自检）不抽：自检绝不能消耗共享随机池，否则和生长端分叉。
    if type(rng) == "function" and lightId > 0 then
        local caps = {}
        local i
        for i = 1, #cells do
            if cells[i][4] == "cap" then caps[#caps + 1] = cells[i] end
        end
        if #caps > 0 then
            local lo = math.max(1, math.floor(tonumber(kind.lightMin) or 1))
            local hi = math.max(lo, math.floor(tonumber(kind.lightMax) or lo))
            local want = lo + math.floor(rng() * (hi - lo + 1))
            if want > hi then want = hi end
            if want > #caps then want = #caps end
            for pick = 1, want do
                local j = pick + math.floor(rng() * (#caps - pick + 1))
                if j > #caps then j = #caps end
                caps[pick], caps[j] = caps[j], caps[pick]
                local cell = caps[pick]
                cell[3] = lightId
                cell[4] = "light"
            end
        end
    end
    if #cells == 0 then return nil end
    return cells
end

-- 校验：整棵树的所有格子必须全空（根部允许还是自己的小菌）。
-- 任何一格被地形 / 别的树占住就整株返回 nil —— 上一版只补空气格，
-- 伞盖会被"啃掉"一块、两棵树挨着还会长成一团，实机看就是"乱生成"。
-- 现在宁可让这株再等一轮，长出来的一定是完整模板。
local function TrimForPlace(cells, baseCol, baseRow, fungusId)
    local probes = {}
    local i
    for i = 1, #cells do probes[i] = { cells[i][1], cells[i][2] } end
    local live = CellsAt(probes)
    if type(live) ~= "table" or #live < #cells then return nil end
    -- [Codex 2026-11-20] Adjacent fungi may share existing canopy blocks.
    local crimsonCap = IdOf("nether_wart_block")
    local warpedCap = IdOf("warped_wart_block")
    local lightCap = IdOf("shroomlight")
    local final = {}
    for i = 1, #cells do
        local cell = cells[i]
        local cur = tonumber(live[i]) or 0
        local isBase = (cell[1] == baseCol and cell[2] == baseRow)
        if cur == 0 or (isBase and cur == fungusId) then
            final[#final + 1] = { cell[1], cell[2], cell[3] }
        elseif cell[4] == "cap" and (cur == crimsonCap or cur == warpedCap or cur == lightCap) then
            -- Keep the previously grown canopy intact.
        else
            return nil
        end
    end
    if #final == 0 then return nil end
    return final
end

local function GrowDue(st, frame)
    if frame - (tonumber(st.lastGrow) or -1) < 5 then return end
    st.lastGrow = frame
    local index = nil
    local i
    for i = 1, #st.queue do
        local q = st.queue[i]
        local due = tonumber(q.due)
        if due ~= nil and frame >= due then
            index = i
            break
        end
    end
    if index == nil then return end
    local q = st.queue[index]
    local kind = KIND_BY_KEY[q.key]
    if type(kind) ~= "table" then
        RemoveAt(st, index)
        return
    end
    local fungusId = IdOf(kind.fungus)
    local live = CellsAt({ { q.col, q.row } })
    local cur = (type(live) == "table") and (tonumber(live[1]) or 0) or 0
    if fungusId <= 0 or cur ~= fungusId then
        RemoveAt(st, index)
        return
    end
    local variants = kind.variants
    local final = nil
    local stamped = nil
    if type(variants) == "table" and #variants > 0 then
        local vi = 1 + math.floor(Take(st) * #variants)
        if vi > #variants then vi = #variants end
        stamped = StampVariant(kind, variants[vi], q.col, q.row,
            function() return Take(st) end)
        if stamped ~= nil then final = TrimForPlace(stamped, q.col, q.row, fungusId) end
    end
    if final ~= nil and #final > 0 then
        if GrowCells(final) > 0 then
            RemoveAt(st, index)
            if grownLogs < 8 then
                grownLogs = grownLogs + 1
                local lights = 0
                local k
                for k = 1, #stamped do
                    if stamped[k][4] == "light" then lights = lights + 1 end
                end
                Log("grown " .. tostring(kind.key) .. " col=" .. tostring(q.col)
                    .. " row=" .. tostring(q.row) .. " cells=" .. tostring(#final)
                    .. " light=" .. tostring(lights))
            end
            return
        end
    end
    q.fails = (tonumber(q.fails) or 0) + 1
    if q.fails >= (tonumber(SPEC.maxFails) or 8) then
        RemoveAt(st, index)
        st.done[q.col .. ":" .. q.row] = true
        Log("give up col=" .. tostring(q.col) .. " row=" .. tostring(q.row)
            .. " kind=" .. tostring(q.key))
    end
end

-- 注册完成后由 script.lua 推入本模组方块名 -> id（只收 >0 的项）
function Growth.SetBlockIds(map)
    if type(map) ~= "table" then return end
    local name, id
    for name, id in pairs(map) do
        local n = tonumber(id) or 0
        if type(name) == "string" and n > 0 then
            ownIds[name] = n
            idCache[name] = n
        end
    end
end

function Growth.Init(spec)
    if type(spec) ~= "table" then return false end
    SPEC = spec
    KIND_BY_KEY = {}
    local i
    for i = 1, #(spec.kinds or {}) do
        local kind = spec.kinds[i]
        if type(kind) == "table" and type(kind.key) == "string" then
            KIND_BY_KEY[kind.key] = kind
        end
    end
    return true
end

function Growth.Update(frame)
    if type(data) ~= "table" or SPEC == nil then return end
    frame = math.floor(tonumber(frame) or 0)
    local st = State(true)
    if st == nil then return end
    PoolSeed(st, frame)
    if not WorldReady(frame) then return end
    if upStep == nil then RefreshSky() end
    if upStep == nil then return end
    Adopt(st, frame)
    Wave(st, frame)
    GrowDue(st, frame)
end

function Growth.Reset()
    if type(data) == "table" then data.mcfNetherGrowth = nil end
    idCache = {}
    upStep = nil
    gridCols, gridRows = 0, 0
    readyCheck, readyOk = -1000, false
end
