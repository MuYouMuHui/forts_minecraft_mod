-- blocks/gravity.lua —— 方块自然下落（名单见 config 的 GravityBlocks）。
-- 主机权威：只有房主推进本机坠落表；每落一格用 BlockSync 的绝对写入 + 记账，
-- 全端按同一份编辑表收敛。落地时广播一次结算（伤害 / 铁砧落地音效）。
Grid.Gravity = Grid.Gravity or {}
local G = Grid.Gravity
local GridGrid = Grid.Grid
local Config = Blocks.config
-- 名单来自 config 的 GravityBlocks：只有 true 的方块才下落
local FALLING = {}
if type(Config) == "table" and type(Config.GravityBlocks) == "table" then
    local name, on
    for name, on in pairs(Config.GravityBlocks) do
        if on == true then FALLING[name] = true end
    end
end
-- 坠落表只活在本机内存：key -> { dim, col, row, name, fall, nextFrame }
local fallers = {}
local scanDim, scanCol = 1, 0
local worldSerial = nil
local stepErr = nil
-- 主机推进期间的"真实视野维度"：Update 会临时切到各维度处理，
-- 落地音效要按玩家实际看的维度判断，不能用临时视图。
G.updating = false
G.realViewDim = nil

local function Key(dim, col, row)
    return tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)
end

-- 世界"下"的行号方向：+1 / -1，由共同地形取样决定
local function DownStep()
    local sky = nil
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        sky = tonumber(Terrain.Sample.skyStep)
    end
    if sky == 1 or sky == -1 then return -sky end
    return 1
end

local function Cfg()
    local tick = math.floor(tonumber(Config.GravityTickFrames) or 4)
    if tick < 1 then tick = 1 end
    local budget = math.floor(tonumber(Config.GravityBudgetPerTick) or 80)
    if budget < 1 then budget = 1 end
    local scan = math.floor(tonumber(Config.GravityScanColumnsPerFrame) or 1)
    if scan < 0 then scan = 0 end
    return tick, budget, scan
end

local function AddFall(dim, col, row, name)
    if FALLING[name] ~= true then return false end
    dim, col, row = tonumber(dim) or 0, tonumber(col), tonumber(row)  -- 坐标归一，坠落表只存数字
    if col == nil or row == nil then return false end
    local key = Key(dim, col, row)
    if fallers[key] ~= nil then return false end
    fallers[key] = { dim = dim, col = col, row = row, name = name, fall = 0, nextFrame = 0 }
    return true
end

-- 这一格的方块是否会掉：在名单里且下方没有方块
local function Consider(col, row)
    col, row = tonumber(col), tonumber(row)  -- 写入钩子可能带字符串格号，先归一
    if col == nil or row == nil then return end
    if not GridGrid.InRange(col, row) then return end
    local name = Blocks.NameAt(col, row)
    if name == nil or FALLING[name] ~= true then return end
    local below = row + DownStep()
    if not GridGrid.InRange(col, below) or Blocks.At(col, below) == 0 then
        AddFall(Blocks.viewDim, col, row, name)
    end
end

-- 方块写入钩子：本格新放了沙 / 铁砧，或本格被挖空导致上方方块失去支撑
local function OnCellWrite(col, row)
    if G.armed ~= true or G.applying == true then return end
    local down = DownStep()
    Consider(col, row)
    Consider(col, row - down)
end
Blocks.AddCellWriteHook(OnCellWrite)

-- 把一格下移一格：绝对写入 + 记账，静默（不播挖掘 / 放置音）
local function ApplyMove(dim, col, row, targetRow, name)
    G.applying = true
    local ok, moved = pcall(Blocks.WithViewDim, dim, function()
        if Grid.BlockSync.Apply(col, row, "", nil, true) ~= true then return false end
        if Grid.BlockSync.Apply(col, targetRow, name, nil, true) ~= true then
-- 目标格放不进去：把原块放回，别让方块凭空消失
            Grid.BlockSync.Apply(col, row, name, nil, true)
            Grid.BlockSync.Remember(dim, col, row, name, false)
            return false
        end
        Grid.BlockSync.Remember(dim, col, row, "", false)
        Grid.BlockSync.Remember(dim, targetRow, name, false)
        return true
    end)
    G.applying = false
    if not ok then return false end
    return moved == true
end

local function Broadcast(event, payload, toSelf)
    if type(SendScriptEvent) ~= "function" then return false end
    local target = nil
    if type(MCF_Target) == "function" then target = MCF_Target("_mcf") end
    if type(target) ~= "string" or target == "" then return false end
-- SendScriptEvent 的参数是 Lua 表达式而不是普通字符串：必须用 %q 包成字面量，
-- 否则 "0|34|84|anvil" 会被拼成 MCF_GravityMove(0|34|84|anvil)，
-- 引擎执行时把 | 当按位或、anvil 当全局变量，报 nil 算术错误并整条丢弃。
    local ok = MCF_Invoke(SendScriptEvent, event, string.format("%q", tostring(payload)), target, toSelf == true)
    return ok
end

local function Land(f)
    fallers[Key(f.dim, f.col, f.row)] = nil
    local fall = tonumber(f.fall) or 0
    if fall <= 0 then return end
    local payload = string.format("%d|%d|%d|%d|%s", f.dim, f.col, f.row, fall, f.name)
    MCF_Invoke(Broadcast, "MCF_GravityLand", payload, true)
end

-- 推进一块：下方有方块就落地，否则下移一格
local function StepOne(f, frame, tick)
    local key = Key(f.dim, f.col, f.row)
    if Blocks.NameAt(f.col, f.row) ~= f.name then
        fallers[key] = nil
        return 0
    end
    local below = f.row + DownStep()
    if not GridGrid.InRange(f.col, below) then
        Land(f)
        return 0
    end
    if Blocks.At(f.col, below) ~= 0 then
-- 下面是另一块正在下落的沙 / 铁砧：等它先走，别把"压在上面"当成落地
        local belowFaller = fallers[Key(f.dim, f.col, below)]
        if belowFaller ~= nil and Blocks.NameAt(f.col, below) == belowFaller.name then
            f.nextFrame = frame + tick
            return 0
        end
        Land(f)
        return 0
    end
    if ApplyMove(f.dim, f.col, f.row, below, f.name) ~= true then
        f.nextFrame = frame + tick
        return 0
    end
    fallers[key] = nil
    local payload = string.format("%d|%d|%d|%s", f.dim, f.col, below, f.name)
    MCF_Invoke(Broadcast, "MCF_GravityMove", payload, false)
    local oldRow = f.row
    f.row = below
    f.fall = (tonumber(f.fall) or 0) + 1
    f.nextFrame = frame + tick
    fallers[Key(f.dim, f.col, below)] = f
-- 原来压在它上面的同类方块立刻一起进入坠落表（不用等下一轮写入钩子）
    local aboveRow = oldRow - DownStep()
    Consider(f.col, aboveRow)
    local above = fallers[Key(f.dim, f.col, aboveRow)]
    if above ~= nil then above.nextFrame = 0 end
    return 1
end

local function StepDim(dim, frame, tick, budget)
    local list = {}
    for _, item in pairs(fallers) do
        if item.dim == dim then list[#list + 1] = item end
    end
    local used = 0
    for i = 1, #list do
        if used >= budget then break end
        local item = list[i]
        if frame >= (tonumber(item.nextFrame) or 0) then
            used = used + StepOne(item, frame, tick)
        end
    end
    return used
end

-- 自愈扫描：每帧扫一列，把漏登记的悬空沙 / 铁砧补进坠落表
local function ScanStep()
    local dims = Blocks.DimList()
    if #dims == 0 then return end
    if scanDim < 1 or scanDim > #dims then scanDim, scanCol = 1, 0 end
    local dim = dims[scanDim]
    if Blocks.TotalOf(dim) <= 0 then
        scanDim, scanCol = scanDim + 1, 0
        return
    end
    local columns = math.floor(tonumber(GridGrid.columns) or 0)
    local rows = math.floor(tonumber(GridGrid.rows) or 0)
    if columns < 1 or rows < 1 then return end
    if scanCol < 0 or scanCol >= columns then scanCol = 0 end
    local previous = Blocks.SetViewDim(dim)
    local down = DownStep()
    for row = 0, rows - 1 do
        local name = Blocks.NameAt(scanCol, row)
        if name ~= nil and FALLING[name] == true then
            local below = row + down
            if not GridGrid.InRange(scanCol, below) or Blocks.At(scanCol, below) == 0 then
                AddFall(dim, scanCol, row, name)
            end
        end
    end
    Blocks.SetViewDim(previous)
    scanCol = scanCol + 1
    if scanCol >= columns then
        scanCol = 0
        scanDim = scanDim + 1
        if scanDim > #dims then scanDim = 1 end
    end
end

function G.Update(frame)
    if Config.GravityEnabled == false then
        G.armed = false
        return
    end
    if not GridGrid.IsReady() then
        G.armed = false
        return
    end
    if type(Terrain) ~= "table" or type(Terrain.Sample) ~= "table"
        or Terrain.Sample.done ~= true then
        G.armed = false
        return
    end
    if type(Ore) ~= "table" or type(Ore.Generate) ~= "table"
        or Ore.Generate.done ~= true then
        G.armed = false
        return
    end
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 then return end
-- 换局：清空上一局的坠落队列与扫描游标
    local serial = 0
    if type(Grid.Api) == "table" and type(Grid.Api.WorldSerial) == "function" then
        local okS, value = MCF_Invoke(Grid.Api.WorldSerial)
        if okS then serial = tonumber(value) or 0 end
    end
    if worldSerial ~= serial then
        worldSerial = serial
        fallers = {}
        scanDim, scanCol = 1, 0
    end
-- 主机权威：只有房主推进；每 300 帧复查一次
    if f - (tonumber(G.hostCheckAt) or -1e9) >= 300 then
        G.hostCheckAt = f
        local client = 0
        if type(GetLocalClientIndex) == "function" then
            local okC, value = MCF_Invoke(GetLocalClientIndex)
            if okC and tonumber(value) ~= nil then client = math.floor(tonumber(value)) end
        end
        G.isHost = (client == 0)
    end
    G.armed = (G.isHost == true)
    if G.armed ~= true then return end
    local tick, budget, scan = Cfg()
    local previousBlind = Blocks.SetPredictBlind(true)
    local previousDim = Blocks.SetViewDim(0)
    G.realViewDim = previousDim
    G.updating = true
    local dims = Blocks.DimList()
    stepErr = nil
    for i = 1, #dims do
        if budget <= 0 then break end
        local dim = dims[i]
        if Blocks.TotalOf(dim) > 0 then
            Blocks.SetViewDim(dim)
            local ok, used = pcall(StepDim, dim, f, tick, budget)
            if not ok then
                stepErr = used
            elseif type(used) == "number" then
                budget = budget - used
            end
        end
    end
    if scan > 0 then
        for _ = 1, scan do
            local ok, err = pcall(ScanStep)
            if not ok then stepErr = err end
        end
    end
    G.updating = false
    G.realViewDim = nil
    Blocks.SetViewDim(previousDim)
    Blocks.SetPredictBlind(previousBlind)
    if stepErr ~= nil then error(stepErr) end
end

-- 共同事件：某块下移一格（由房主广播，各端静默落地）
function G.OnMove(params)
    local ds, cs, rs, name = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)|([%w_]+)$")
    if ds == nil or name == nil or name == "" then return false end
    if FALLING[name] ~= true then return false end
    local dim, col, row = tonumber(ds), tonumber(cs), tonumber(rs)
    if dim == nil or col == nil or row == nil then return false end
    if not GridGrid.IsReady() or not GridGrid.InRange(col, row) then return false end
    local below = row + DownStep()
    if not GridGrid.InRange(col, below) then return false end
-- 旧格已经不是这块方块（重复包 / 已被玩家改掉）：整条移动作废，别误删新方块
    local previousBlind = Blocks.SetPredictBlind(true)
    local previousDim = Blocks.SetViewDim(dim)
    local current = Blocks.NameAt(col, row)
    Blocks.SetViewDim(previousDim)
    Blocks.SetPredictBlind(previousBlind)
    if current ~= name then return false end
    return ApplyMove(dim, col, row, below, name) == true
end

-- 落地伤害：按落地格判定身体盒是否相交，交点才算被砸中
local function InBody(rec, dim, col, row, up, cell, halfW, bodyH)
    if type(rec) ~= "table" then return false end
    if rec.online == false or rec.online == 0 or rec.retired == true then return false end
    local recDim = tonumber(rec.dim)
    if recDim == nil then recDim = tonumber(rec.worldIndex) or 0 end
    if math.floor(recDim) ~= dim then return false end
    local px, py = tonumber(rec.x), tonumber(rec.y)
    if px == nil or py == nil then return false end
    local wx, wy = GridGrid.WorldFromCell(col, row)
    if wx == nil or wy == nil then return false end
    local dx = (px - wx) / cell
    local feetUp = ((py - wy) * up) / cell
    local headUp = feetUp + bodyH
    if math.abs(dx) > 0.5 + halfW then return false end
    return feetUp < 0.45 and headUp > -0.45
end

local function DamageAt(dim, col, row, fall, name)
    local allowed = Config.GravityDamageBlocks
    if type(allowed) == "table" and allowed[name] == false then return end
    local per = tonumber(Config.GravityDamagePerCell) or 3
    local amount = math.floor(fall * per + 0.5)
    if amount < 1 then return end
    local root = (type(data) == "table") and data.mcfPlayers or nil
    local byId = type(root) == "table" and root.byId or nil
    if type(byId) ~= "table" then return end
    local V = (type(MCFPlayers) == "table") and MCFPlayers.Vitals or nil
    if type(V) ~= "table" or type(V.ApplyDamage) ~= "function" then return end
    local up = -DownStep()
    local cell = tonumber(GridGrid.cellSize) or 128
    if cell <= 0 then cell = 128 end
    local halfW, bodyH = 0.16, 1.75
    if type(MCFActors) == "table" and type(MCFActors.Config) == "table" then
        local w = tonumber(MCFActors.Config.bodyHalfWidth)
        if w ~= nil and w > 0 then halfW = w end
        local h = tonumber(MCFActors.Config.bodyHeight)
        if h ~= nil and h > 0 then bodyH = h end
    end
    local pids = {}
    for key, rec in pairs(byId) do
        local pid = tonumber(key)
        if pid ~= nil and InBody(rec, dim, col, row, up, cell, halfW, bodyH) then
            local v = nil
            if type(V.Normalize) == "function" then
                local okN, normalized = MCF_Invoke(V.Normalize, rec)
                if okN then v = normalized end
            end
            if type(v) ~= "table" then v = rec.vitals end
            local dead = type(v) == "table" and (v.dead == true or (tonumber(v.hp) or 1) <= 0)
            if not dead then pids[#pids + 1] = pid end
        end
    end
    table.sort(pids)
    local frame = math.floor(tonumber(data.mcfFrame) or 0)
-- 死亡来源按方块区分：铁砧 / 沙子各有文案。
    local source = (name == "anvil") and "anvil_fall" or "sand_fall"
    for i = 1, #pids do
        MCF_Invoke(V.ApplyDamage, pids[i], amount, frame, nil, source)
    end
end

-- 共同事件：落地结算（伤害 + 铁砧落地音效）
function G.OnLand(params)
    local ds, cs, rs, hs, name = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)|(%d+)|([%w_]+)$")
    if ds == nil or hs == nil or name == nil or name == "" then return false end
    if FALLING[name] ~= true then return false end
    local dim, col, row, fall = tonumber(ds), tonumber(cs), tonumber(rs), tonumber(hs)
    if dim == nil or col == nil or row == nil or fall == nil or fall < 1 or fall > 4096 then
        return false
    end
    if not GridGrid.IsReady() or not GridGrid.InRange(col, row) then return false end
    local viewDim = G.updating and G.realViewDim or Blocks.viewDim
    if name == "anvil" and tonumber(viewDim) == dim then
        local wx, wy = GridGrid.WorldFromCell(col, row)
        if wx ~= nil and wy ~= nil and type(Grid.Sound) == "table"
            and type(Grid.Sound.World) == "function" then
            MCF_Invoke(Grid.Sound.World, "anvilLand", wx, wy)
        end
    end
-- 伤害走共同数据上下文：各端按同一份名册算同一批命中，写进共享 vitals
    if type(MCFNet) == "table" and type(MCFNet.SharedCall) == "function" then
        MCF_Invoke(MCFNet.SharedCall, DamageAt, dim, col, row, fall, name)
    else
        DamageAt(dim, col, row, fall, name)
    end
    return true
end
