-- blocks/gravity.lua —— 沙子 / 铁砧自然下落（实体式连续下坠）
-- 模型（一句话：下落期间它是实体，落地才变回方块）：
--   · 开始时把方块从格子里静默摘掉，之后只维护"连续距离 dist + 速度 vy"，
--     渲染帧按世界坐标画一张跟随贴图（与掉落物同一套世界坐标控件）；
--   · 只有房主判定落点，落地时广播一次绝对值 MCF_GravitySettle（带命中 pid 名单），
--     全端按同一格静默写入 —— 下落途中没有任何格子写操作，不会出现
--     "某端方块消失 / 两端格子不一致"；
--   · 下落的下一格正好是某人的头部格 → 直接压进那一格（掩埋），
--     房主把命中名单写进落地包；各端把被埋玩家冻结在方块里（窒息伤害由
--     vitals 的 CheckSqueeze 结算），不会被碰撞解算弹出去。
Grid.Gravity = Grid.Gravity or {}
local G = Grid.Gravity
local GridGrid = Grid.Grid
local Util = Grid.Utils
local Config = Blocks.config

-- 名单来自 config 的 GravityBlocks：只有 true 的方块才下落
local FALLING = {}
if type(Config) == "table" and type(Config.GravityBlocks) == "table" then
    local name, on
    for name, on in pairs(Config.GravityBlocks) do
        if on == true then FALLING[name] = true end
    end
end

-- 坠落表：id -> { id, dim, col, startRow, row, name, dist, vy, stopRow, hitPid, born }
-- 房主那张表是权威；客户端那张表只用来画（落地以 MCF_GravitySettle 为准）。
local fallers = {}
local nextId = 0
local scanDim, scanCol = 1, 0
local worldSerial = nil
local stepErr = nil
-- 物理推进步长：与共享物理帧一致（25 Hz）
local DT = 1 / 25
-- 渲染插值：上一物理帧到现在累计的真实秒数（G.Update 清零）
G.since = 0
-- 每帧最多画多少个"正在下落的方块"（大面积塌方时保帧率）
local MAX_VIEWS = 160
-- 客户端等不到落地包时的兜底（物理帧）
local SETTLE_TIMEOUT = 250
-- 房主广播后等自己那条包回来；超时就直接本地结算（防"包丢了方块也丢了"）
local LOCAL_FALLBACK = 75
local pending = {}
-- 一次写入引发的连锁起始深度（沙柱一次塌很多块时防递归过深）
local chainDepth = 0
-- 写入钩子的延迟判定：写格与"记编辑"是同一事务里的两步，写格当帧就坠落会把刚放的
-- 方块先摘掉、随后那条编辑再把它写回来，起点格会永久留一块悬空方块。
-- 这里只登记格子，等提交落定后再判定。
local ARM_DELAY = 3
local pendingChecks = {}
-- 被"顶住"的格：铁砧砸进玩家头部格后停在那里，下面其实是空的。
-- 不登记的话自愈扫描 / 写入钩子会把它当悬空方块，下一秒又掉一遍（人还没埋住就被穿过）。
-- 键 = "dim:col:row"，值 = 当时钉住的方块名；格子被挖空 / 换成别的方块时自动失效。
local pinned = {}

local function Key(dim, col, row)
    return tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)
end

local function Pin(dim, col, row, name)
    pinned[Key(dim, col, row)] = name
end

local function Unpin(dim, col, row)
    pinned[Key(dim, col, row)] = nil
end

-- true = 这一格的方块是"被玩家顶住"的，不参与坠落判定
local function IsPinned(dim, col, row, name)
    local k = Key(dim, col, row)
    local held = pinned[k]
    if held == nil then return false end
    if held ~= name then pinned[k] = nil; return false end
    return true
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

local function CellSize()
    local cell = tonumber(GridGrid.cellSize) or 128
    if cell <= 0 then cell = 128 end
    return cell
end

-- 身体盒：和 vitals / rig 保持同一份配置（砸中判定不能另用一套数）
local function BodyMetrics()
    local halfW, bodyH = 0.16, 1.75
    if type(MCFActors) == "table" and type(MCFActors.Config) == "table" then
        local w = tonumber(MCFActors.Config.bodyHalfWidth)
        if w ~= nil and w > 0 then halfW = w end
        local h = tonumber(MCFActors.Config.bodyHeight)
        if h ~= nil and h > 0 then bodyH = h end
    end
    return halfW, bodyH
end

local function RecDim(rec)
    local dim = tonumber(rec.dim)
    if dim == nil then dim = tonumber(rec.worldIndex) or 0 end
    return math.floor(dim)
end

-- 活着、在场、没倒地的玩家才算"会被砸到"
local function Alive(rec)
    if type(rec) ~= "table" then return false end
    if rec.online == false or rec.online == 0 or rec.retired == true then return false end
    local v = rec.vitals
    if type(v) == "table" and (v.dead == true or (tonumber(v.hp) or 1) <= 0) then return false end
    return true
end

-- 头部所在格：脚底 y + 身高*0.98，换算成行号
local function HeadRowOf(rec)
    local py = tonumber(rec.y)
    if py == nil then return nil end
    local up = -DownStep()
    local cell = CellSize()
    local _, bodyH = BodyMetrics()
    local originY = tonumber(GridGrid.originY) or 0
    local headY = py + up * bodyH * cell * 0.98
    return math.floor((headY - originY) / cell)
end

-- 这一帧所有玩家头部格 -> pid（O(玩家数)，坠落扫描只做表查）
local function BuildHeadMap()
    local map = {}
    local root = (type(data) == "table") and data.mcfPlayers or nil
    local byId = type(root) == "table" and root.byId or nil
    if type(byId) ~= "table" then return map end
    local cell = CellSize()
    local originX = tonumber(GridGrid.originX) or 0
    for key, rec in pairs(byId) do
        local pid = tonumber(key)
        if pid ~= nil and Alive(rec) then
            local px, row = tonumber(rec.x), HeadRowOf(rec)
            if px ~= nil and row ~= nil then
                local col = math.floor((px - originX) / cell)
                if GridGrid.InRange(col, row) then
                    map[Key(RecDim(rec), col, row)] = pid
                end
            end
        end
    end
    return map
end

-- 从格子里静默摘掉一块（不播挖掘音、不掉落），并记进编辑表。
-- 下落的起点 / 落点都走这一条，保证各端编辑表一致。
local function TakeCell(dim, col, row)
    Unpin(dim, col, row)
    local ok, removed = pcall(Blocks.WithViewDim, dim, function()
        local done = Grid.BlockSync.Apply(col, row, "", nil, true)
        if done == true then
            Grid.BlockSync.Remember(dim, col, row, "")
        end
        return done
    end)
    return ok and removed == true
end

-- 落点写入：同一条绝对写，各端拿到同一个 endRow 后写出来的世界完全一致
local function PutCell(dim, col, row, name)
    local ok, placed = pcall(Blocks.WithViewDim, dim, function()
        local done = Grid.BlockSync.Apply(col, row, name, nil, true)
        if done == true then
            Grid.BlockSync.Remember(dim, col, row, name)
        end
        return done
    end)
    return ok and placed == true
end

local function Broadcast(event, payload, toSelf)
    if type(SendScriptEvent) ~= "function" then return false end
    local target = nil
    if type(MCF_Target) == "function" then target = MCF_Target("_mcf") end
    if type(target) ~= "string" or target == "" then return false end
-- SendScriptEvent 的参数是 Lua 表达式而不是普通字符串：必须用 %q 包成字面量，
-- 否则 "0|34|84|anvil" 会被拼成 MCF_GravityMove(0|34|84|anvil)，
-- 引擎执行时把 | 当按位或、anvil 当全局变量，报 nil 算术错误并整条丢弃。
-- toSelf：本模组所有跨端事件都传 true（= 只在本脚本的各端实例里执行，见 Grid.Api.SendSyncPacket），
-- 传 false 会把事件撒给场上所有脚本，多模组同屏时没必要。
    local ok = MCF_Invoke(SendScriptEvent, event, string.format("%q", tostring(payload)), target, toSelf ~= false)
    return ok
end

-- ===== 视觉层：一张跟随的方块贴图 =====
-- 建不出来的贴图名（各报一次，避免每块都刷一行）
local viewFailed = {}

local function ViewName(id)
    return "mcfg_" .. tostring(id)
end

local function SpriteSize()
    local cell = CellSize()
-- 与 blocks/render.lua 同一口径：FitToCell == true 才用整格，否则按 ScaleX/ScaleY 缩
    if Config.FitToCell == true then return cell, cell end
    local sx = tonumber(Config.ScaleX) or 1
    local sy = tonumber(Config.ScaleY) or 1
    if sx <= 0 then sx = 1 end
    if sy <= 0 then sy = 1 end
    return cell * sx, cell * sy
end

-- 贴图左上角的世界坐标：当前格角 + 格内连续进度
local function ViewPos(f, dist)
    local down = DownStep()
    local cell = CellSize()
    local idx = math.floor(dist)
    local frac = dist - idx
    local left, bottom = GridGrid.WorldCellCorner(f.col, f.startRow + down * idx)
    if left == nil or bottom == nil then return nil end
    return left, bottom + down * frac * cell, (tonumber(Config.Z) or -210) + 1
end

-- 世界坐标控件只能在世界帧（SetControlFrame(1)）里碰，调用方已经在那一帧里。
-- AddSpriteControl 建不出来时返回 false，就用返回值判断成功与否；
-- 不要拿 ControlExists 去复核：复核一失败就得删了重建，贴图一建一删
-- 在玩家眼里就是"空中一闪一闪的"。
local MAX_TRIES = 20

local function EnsureView(f, dist)
    if f.view == true or f.broken == true then return end
    if type(AddSpriteControl) ~= "function" then return end
    local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
-- 建失败的重试也要限速，否则一瞬间就把次数耗光
    if frame < (tonumber(f.retryAt) or 0) then return end
    f.retryAt = frame + 5
    local sprite = Blocks.SpriteOf(Blocks.IdOf(f.name))
    if type(sprite) ~= "string" or sprite == "" then return end
    local w, h = SpriteSize()
    local left, y, z = ViewPos(f, dist or f.dist or 0)
    if left == nil then return end
    local created = false
-- 先删同名残留（重进对局 / 上一局没删干净时 Add 会因重名失败）
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, "", ViewName(f.id))
    end
    local ok, res = MCF_Invoke(AddSpriteControl, "", ViewName(f.id), sprite, ANCHOR_TOP_LEFT or 0,
        { x = w, y = h, z = 0 },
        { x = left, y = y, z = z }, true)
    if ok and res ~= false then created = true end
    if created then
        f.view = true
        f.tries = 0
        f.px, f.py = left, y
        return f
    end
    f.tries = (tonumber(f.tries) or 0) + 1
    if f.tries > MAX_TRIES then
-- 同一张贴图反复建不出来：报一次，这个坠落物不再画（方块本体照常下落）
        f.broken = true
        if viewFailed[sprite] ~= true and type(Util.LogBoth) == "function" then
            viewFailed[sprite] = true
            MCF_Invoke(Util.LogBoth, "gravity sprite creation failed: " .. tostring(sprite))
        end
    end
end

-- 删控件也要在渲染帧里做：物理帧里删不掉的话，落地后会在半空留一张静止贴图
local pendingDeletes = {}

local function DeleteView(f)
    if f.view ~= true then return end
    f.view = false
    f.px, f.py = nil, nil
    pendingDeletes[f.id] = true
end

local function FlushDeletes()
    for id in pairs(pendingDeletes) do
        if type(DeleteControl) == "function" then
            Util.WithControlFrame(1, function()
                MCF_Invoke(DeleteControl, "", ViewName(id))
            end)
        end
    end
    pendingDeletes = {}
end

-- 画的位置：当前格角 + 格内进度（连续），z 比方块层靠前一点
-- 调用方已经在世界帧（SetControlFrame(1)）里；坐标没变就不碰引擎
local function PlaceView(f, dist)
    if f.view ~= true then return end
    local left, y, z = ViewPos(f, dist)
    if left == nil then return end
    if f.px == left and f.py == y then return end
    f.px, f.py = left, y
    MCF_Invoke(SetControlAbsolutePos, "", ViewName(f.id), { x = left, y = y, z = z })
end

local function ClearAllViews()
    for _, f in pairs(fallers) do DeleteView(f) end
    fallers = {}
    pending = {}
    G.since = 0
    chainDepth = 0
end

-- ===== 落点判定 =====
-- 返回：落点行（方块最终占的格）、被压住的 pid（nil = 只是落地）、是否掉出地图
local function ScanStop(f, headMap)
    local down = DownStep()
    local limit = math.floor(tonumber(Config.GravityScanCellsPerTick) or 24)
    if limit < 1 then limit = 1 end
    local row = f.row or f.startRow
    for _ = 1, limit do
        local nextRow = row + down
        if not GridGrid.InRange(f.col, nextRow) then
            return nil, nil, true
        end
        if Blocks.IsSolid(f.col, nextRow) then
            return row, nil, false
        end
        local pid = headMap[Key(f.dim, f.col, nextRow)]
        if pid ~= nil then
-- 压进玩家头部格 = 掩埋（砸中后把人封在方块里）
            return nextRow, pid, false
        end
        row = nextRow
    end
    return nil, nil, false
end

-- 落地伤害：只打命中名单里的人（房主判定，名单随落地包下发，各端算同一批）
local function DamageAt(pids, fall, name)
    local allowed = Config.GravityDamageBlocks
    if type(allowed) == "table" and allowed[name] == false then return end
    local per = tonumber(Config.GravityDamagePerCell) or 2
    local amount = math.floor(fall * per + 0.5)
    if amount < 1 then return end
    if type(pids) ~= "table" or #pids == 0 then return end
    local V = (type(MCFPlayers) == "table") and MCFPlayers.Vitals or nil
    if type(V) ~= "table" or type(V.ApplyDamage) ~= "function" then return end
    local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
    local source = (name == "anvil") and "anvil_fall" or "sand_fall"
    table.sort(pids)
    for i = 1, #pids do
        MCF_Invoke(V.ApplyDamage, pids[i], amount, frame, nil, source)
    end
end

-- 把被砸中的人冻结在方块里（只冻结本机操控的那个角色）。
-- 解冻在 modules/players/script/04_movement.lua 的 buried 分支里做：
-- 一旦 CheckSqueeze 不再成立（方块被挖掉 / 被替换）就自动恢复。
local function BuryLocal(pid)
    if pid == nil then return end
    local actors = MCFActors
    if type(actors) ~= "table" or type(actors.GetControlled) ~= "function" then return end
    local ok, actor = MCF_Invoke(actors.GetControlled)
    if not ok or type(actor) ~= "table" then return end
    if tonumber(actor.playerId) ~= tonumber(pid) then return end
    actor.buried = true
    actor.buriedFrame = math.floor(tonumber(data and data.mcfFrame) or 0)
end

-- 开始一块下落：摘格 + 广播开始包（只有房主走这里）
local function AddFall(dim, col, row, name)
    if FALLING[name] ~= true then return false end
    dim, col, row = tonumber(dim) or 0, tonumber(col), tonumber(row)
    if col == nil or row == nil or not GridGrid.InRange(col, row) then return false end
    for _, item in pairs(fallers) do
        if item.dim == dim and item.col == col and item.startRow == row then return false end
    end
    local saved = G.applying
    G.applying = true
    local removed = TakeCell(dim, col, row)
    G.applying = saved
    if removed ~= true then return false end
    nextId = nextId + 1
    local f = {
        id = nextId, dim = dim, col = col, startRow = row, row = row, name = name,
        dist = 0, vy = 0, stopRow = nil, hitPid = nil,
        born = math.floor(tonumber(data and data.mcfFrame) or 0),
    }
    fallers[f.id] = f
-- 广播给本脚本的所有端实例（toSelf=true：房主自己也会收到同一条，保证同源）
    local payload = string.format("%d|%d|%d|%d|%s", f.id, dim, col, row, name)
    Broadcast("MCF_GravityBegin", payload, true)
-- 原格被摘掉后，压在上面的同类方块要立刻跟着进入坠落表（沙柱一次塌）
    if chainDepth < 64 then
        chainDepth = chainDepth + 1
        local ok, err = pcall(function()
-- 连锁读的是"这个方块所在维度"的格子，必须切到 dim（调用方可能停在别的维度视图）
            Blocks.WithViewDim(dim, function()
                local aboveRow = row - DownStep()
                if GridGrid.InRange(col, aboveRow) then
                    local aboveName = Blocks.NameAt(col, aboveRow)
                    if aboveName ~= nil and FALLING[aboveName] == true then
                        local belowName = Blocks.NameAt(col, aboveRow + DownStep())
                        if belowName == nil or belowName == "" then
                            AddFall(dim, col, aboveRow, aboveName)
                        end
                    end
                end
            end)
        end)
        chainDepth = chainDepth - 1
        if not ok then stepErr = err end
    end
    return true
end

-- 这一格的方块是否会掉：在名单里且下方没有方块
-- 只在 G.Update 里调用（全程开着盲视），读到的都是权威方块表
local function Consider(col, row, dim)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return end
    if not GridGrid.InRange(col, row) then return end
    dim = tonumber(dim) or Blocks.viewDim or 0
    local name = Blocks.NameAt(col, row)
    local below = row + DownStep()
    local supported = GridGrid.InRange(col, below) and Blocks.IsSolid(col, below)
-- 格子空了：把这条格子上的钉住记录一起清掉，避免日后往同一格放方块时被误判成"顶住"
    if name == nil or name == "" then
        Unpin(dim, col, row)
        return
    end
    if FALLING[name] ~= true then return end
    if IsPinned(dim, col, row, name) then return end
-- 用 IsSolid 而不是 "有方块"：沙子 / 铁砧要穿过水、树苗这些非实心方块
    if not supported then
        if G.armed == true then AddFall(dim, col, row, name) end
    end
end

-- 方块写入钩子：本格新放了沙 / 铁砧，或本格被挖空导致上方方块失去支撑
-- 只登记格子，判定放到之后的物理帧（见 ARM_DELAY）
local function OnCellWrite(col, row)
    if G.armed ~= true or G.applying == true then return end
-- 同步层自己的回放 / 结算写入不算"玩家改动"：不然落地那一格会被当成新放的方块再判一次坠落
    if type(Grid.BlockSync) == "table" and Grid.BlockSync.applying == true then return end
    local dim = Blocks.viewDim or 0
    local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
    local key = Key(dim, col, row)
    local item = pendingChecks[key]
    if item == nil then
        item = { dim = dim, col = col, row = row }
        pendingChecks[key] = item
    end
    item.at = frame + ARM_DELAY
end
Blocks.AddCellWriteHook(OnCellWrite)

-- 到期后按最终落定的世界判定这一格与它上方那一格
local function FlushPending(frame)
    local due = nil
    local key, item
    for key, item in pairs(pendingChecks) do
        if frame >= (tonumber(item.at) or 0) then
            due = due or {}
            due[#due + 1] = key
        end
    end
    if due == nil then return end
    table.sort(due)
    for i = 1, #due do
        item = pendingChecks[due[i]]
        pendingChecks[due[i]] = nil
        if item ~= nil then
            Blocks.WithViewDim(item.dim, function()
                local down = DownStep()
                Consider(item.col, item.row, item.dim)
                Consider(item.col, item.row - down, item.dim)
            end)
        end
    end
end

-- ===== 落地结算（共同事件，各端都跑）=====
-- params = "id|dim|col|startRow|endRow|name|fall|hitPid"
--   endRow < 0 = 掉出地图（不写回）；hitPid = -1 表示没人被砸
function G.OnSettle(params)
    local idS, ds, cs, ss, rs, name, hs, ps =
        tostring(params or ""):match("^(%d+)|(%d+)|(%d+)|(%-?%d+)|(%-?%d+)|([%w_]+)|(%d+)|(%-?%d+)$")
    if idS == nil or name == nil or name == "" then return false end
    if FALLING[name] ~= true then return false end
    local id, dim, col = tonumber(idS), tonumber(ds), tonumber(cs)
    local startRow, endRow, fall = tonumber(ss), tonumber(rs), tonumber(hs)
    local hitPid = tonumber(ps)
    if id == nil or dim == nil or col == nil or startRow == nil or endRow == nil
        or fall == nil or fall < 0 or fall > 8192 then return false end
    if not GridGrid.IsReady() then return false end
    pending[id] = nil
    local f = fallers[id]
    if f ~= nil then
        DeleteView(f)
        fallers[id] = nil
    end
-- 起点残留：客户端漏了开头包时，原格可能还留着这块方块
    if startRow ~= endRow then
        local still = nil
        pcall(Blocks.WithViewDim, dim, function()
            still = Blocks.NameAt(col, startRow)
        end)
        if still == name then TakeCell(dim, col, startRow) end
    end
    if endRow >= 0 then
        if not GridGrid.InRange(col, endRow) then return false end
        local placed = PutCell(dim, col, endRow, name)
-- 压进玩家身体那一格：下面本来就是空的，登记"顶住"，
-- 否则自愈扫描下一秒就把这一块当成悬空沙 / 铁砧再掉一遍，玩家等于没被埋住
        if placed == true and hitPid ~= nil and hitPid > 0 then
            Pin(dim, col, endRow, name)
        end
        if placed ~= true and type(Util.LogBoth) == "function" then
            MCF_Invoke(Util.LogBoth, string.format(
                "[MCF.Gravity] settle write failed dim=%d col=%d row=%d name=%s",
                dim, col, endRow, name))
        end
    end
-- 铁砧落地音效：只在玩家实际看的那个维度播
    if name == "anvil" and tonumber(G.realViewDim or Blocks.viewDim) == dim and endRow >= 0 then
        local wx, wy = GridGrid.WorldFromCell(col, endRow)
        if wx ~= nil and wy ~= nil and type(Grid.Sound) == "table"
            and type(Grid.Sound.World) == "function" then
            MCF_Invoke(Grid.Sound.World, "anvilLand", wx, wy)
        end
    end
-- 掩埋 + 伤害：命中名单来自房主，各端对同一个 pid 做同一件事
    if hitPid ~= nil and hitPid > 0 then
        BuryLocal(hitPid)
        if type(MCFNet) == "table" and type(MCFNet.SharedCall) == "function" then
            MCF_Invoke(MCFNet.SharedCall, DamageAt, { hitPid }, fall, name)
        else
            DamageAt({ hitPid }, fall, name)
        end
    end
    return true
end

-- 共同事件：某块开始下落（各端建一张跟随贴图；起点格各端自己摘）
function G.OnBegin(params)
    local idS, ds, cs, rs, name = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)|(%d+)|([%w_]+)$")
    if idS == nil or name == nil or name == "" then return false end
    if FALLING[name] ~= true then return false end
    local id, dim, col, row = tonumber(idS), tonumber(ds), tonumber(cs), tonumber(rs)
    if id == nil or dim == nil or col == nil or row == nil then return false end
    if not GridGrid.IsReady() or not GridGrid.InRange(col, row) then return false end
    if fallers[id] ~= nil then return true end
-- 起点格还留着这块（本机没走过房主那次摘除）就自己摘掉，避免"半空一个静止块"
    local still = nil
    pcall(Blocks.WithViewDim, dim, function()
        still = Blocks.NameAt(col, row)
    end)
    if still == name then
        local saved = G.applying
        G.applying = true
        TakeCell(dim, col, row)
        G.applying = saved
    end
    if id > nextId then nextId = id end
    local f = {
        id = id, dim = dim, col = col, startRow = row, row = row, name = name,
        dist = 0, vy = 0, stopRow = nil, hitPid = nil,
        born = math.floor(tonumber(data and data.mcfFrame) or 0),
    }
    fallers[id] = f
-- 贴图交给渲染帧（G.Frame）去建：事件回调里不在世界帧，建出来会落进别的控件帧
    return true
end

-- 旧包的兼容入口：老版本逐格移动 / 落地广播。逐格移动不再执行（新模型不准逐格搬），
-- 落地只保留音效，方块位置以 MCF_GravitySettle 为准。
function G.OnMove(params)
    return false
end

function G.OnLand(params)
    local ds, cs, rs, hs, name = tostring(params or ""):match("^(%d+)|(%d+)|(%d+)|(%d+)|([%w_]+)$")
    if ds == nil or hs == nil or name == nil or name == "" then return false end
    if FALLING[name] ~= true then return false end
    local dim, col, row, fall = tonumber(ds), tonumber(cs), tonumber(rs), tonumber(hs)
    if dim == nil or col == nil or row == nil or fall == nil or fall < 0 then return false end
    if not GridGrid.InRange(col, row) then return false end
    if name == "anvil" and tonumber(G.realViewDim or Blocks.viewDim) == dim then
        local wx, wy = GridGrid.WorldFromCell(col, row)
        if wx ~= nil and wy ~= nil and type(Grid.Sound) == "table"
            and type(Grid.Sound.World) == "function" then
            MCF_Invoke(Grid.Sound.World, "anvilLand", wx, wy)
        end
    end
    return true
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
        if name ~= nil and FALLING[name] == true and not IsPinned(dim, scanCol, row, name) then
            local below = row + down
            if not GridGrid.InRange(scanCol, below) or not Blocks.IsSolid(scanCol, below) then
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

local function ResetAll()
    ClearAllViews()
    pinned = {}
    pendingChecks = {}
    scanDim, scanCol = 1, 0
    nextId = 0
    stepErr = nil
end

function G.Update(frame)
    if Config.GravityEnabled == false then
        G.armed = false
        if next(fallers) ~= nil then ResetAll() end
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
        ResetAll()
    end
-- 主机权威：只有房主判定落点；每 300 帧复查一次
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
    G.since = 0
    local previousBlind = Blocks.SetPredictBlind(true)
    local previousDim = Blocks.SetViewDim(0)
    G.realViewDim = previousDim
    G.updating = true
    stepErr = nil
-- 到期的写入登记：同一事务里的编辑记录已经写好，此时判定才不会被后续写入推翻
    local okPending, pendingErr = pcall(FlushPending, f)
    if not okPending then stepErr = pendingErr end
    local budget = math.floor(tonumber(Config.GravityBudgetPerTick) or 80)
    if budget < 1 then budget = 1 end
    local used = 0
    local dims = Blocks.DimList()
    local headMap = BuildHeadMap()
-- 每帧重建一遍按维度分组的坠落表：落地会改表，遍历时不能边改边删
    local byDim = {}
    for _, item in pairs(fallers) do
        local list = byDim[item.dim]
        if list == nil then list = {}; byDim[item.dim] = list end
        list[#list + 1] = item
    end
    local accel = tonumber(Config.GravityAccel) or 40
    local vmax = tonumber(Config.GravityMaxSpeed) or 18
    if accel <= 0 then accel = 40 end
    if vmax <= 0 then vmax = 18 end
    local down = DownStep()
    for i = 1, #dims do
        local dim = dims[i]
        local list = byDim[dim]
        if list ~= nil and #list > 0 then
            Blocks.SetViewDim(dim)
            for k = 1, #list do
                local item = list[k]
                if fallers[item.id] ~= nil then
                    local ok, err = pcall(function()
-- 1) 当前所在格（连续距离换算）
                        item.row = item.startRow + down * math.floor(item.dist)
-- 2) 匀加速（终端速度封顶）
                        item.vy = math.min(item.vy + accel * DT, vmax)
                        item.dist = item.dist + item.vy * DT
                        item.row = item.startRow + down * math.floor(item.dist)
-- 3) 本帧落点：下一格是实心 / 玩家头部 / 地图外
                        local stopRow, hitPid, void = ScanStop(item, headMap)
                        if void then
-- 掉出地图：这块直接消失，不写回
                            if G.armed == true and used < budget then
                                used = used + 1
                                DeleteView(item)
                                fallers[item.id] = nil
                                local payload = string.format("%d|%d|%d|%d|-1|%s|%d|-1",
                                    item.id, item.dim, item.col, item.startRow,
                                    item.name, math.floor(item.dist))
                                Broadcast("MCF_GravitySettle", payload, true)
                                pending[item.id] = f
                            end
                        elseif stopRow ~= nil then
                            item.stopRow = stopRow
                            item.hitPid = hitPid
                            local maxDist = math.abs(stopRow - item.startRow)
                            if item.dist >= maxDist then
                                item.dist = maxDist
-- 落地包只发一次：重复发会把 pending 的计时一直往后推，丢包兜底永远等不到
                                if G.armed == true and used < budget
                                    and pending[item.id] == nil then
                                    used = used + 1
                                    local payload = string.format("%d|%d|%d|%d|%d|%s|%d|%d",
                                        item.id, item.dim, item.col, item.startRow, stopRow,
                                        item.name, math.floor(maxDist), hitPid or -1)
                                    Broadcast("MCF_GravitySettle", payload, true)
                                    pending[item.id] = f
                                end
                            end
                        else
                            item.stopRow = nil
                            item.hitPid = nil
                        end
                    end)
                    if not ok then stepErr = err end
                end
            end
        end
    end
-- 4) 房主广播丢包兜底：等不到自己那条包就直接本地结算
    if G.armed == true and next(pending) ~= nil then
        local expired = nil
        for id, at in pairs(pending) do
            if f - at > LOCAL_FALLBACK then
                expired = expired or {}
                expired[#expired + 1] = id
            end
        end
        if expired ~= nil then
            for i = 1, #expired do
                local item = fallers[expired[i]]
                pending[expired[i]] = nil
                if item ~= nil and item.stopRow ~= nil then
                    DeleteView(item)
                    fallers[item.id] = nil
                    PutCell(item.dim, item.col, item.stopRow, item.name)
                    if item.hitPid ~= nil and item.hitPid > 0 then
                        Pin(item.dim, item.col, item.stopRow, item.name)
                        BuryLocal(item.hitPid)
                    end
                    if type(Util.LogBoth) == "function" then
                        MCF_Invoke(Util.LogBoth, string.format(
                            "[MCF.Gravity] settle packet lost, applied locally id=%d", item.id))
                    end
                end
            end
        end
    end
-- 5) 客户端兜底：长时间等不到落地包，删掉贴图并按估算落点补回方块
    if G.armed ~= true and next(fallers) ~= nil then
        local stale = nil
        for id, item in pairs(fallers) do
            if f - (tonumber(item.born) or 0) > SETTLE_TIMEOUT then
                stale = stale or {}
                stale[#stale + 1] = id
            end
        end
        if stale ~= nil then
            for i = 1, #stale do
                local item = fallers[stale[i]]
                fallers[stale[i]] = nil
                if item ~= nil then
                    DeleteView(item)
                    local row = item.stopRow or (item.startRow + DownStep() * math.floor(item.dist))
                    if GridGrid.InRange(item.col, row) then
                        PutCell(item.dim, item.col, row, item.name)
                    end
                end
            end
        end
    end
    if G.armed == true then
        local scan = math.floor(tonumber(Config.GravityScanColumnsPerFrame) or 1)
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

-- 渲染帧：只更新贴图位置（连续插值），不写任何方块数据
function G.Frame(timeDelta)
-- 显示帧步长：引擎可能不给 timeDelta（nil / 0），兜底 1/60，否则插值不动，
-- 下坠就只剩物理帧那几次跳变
    local dt = tonumber(timeDelta)
    if dt == nil or dt ~= dt or dt <= 0 then dt = 1 / 60 end
    if dt > 0.1 then dt = 0.1 end
    G.since = (tonumber(G.since) or 0) + dt
    if G.since > 0.1 then G.since = 0.1 end
    FlushDeletes()
-- 按维度分组画，避免 pairs 随机顺序导致每帧反复切视图
    local byDim = {}
    local dimOrder = {}
    for _, f in pairs(fallers) do
        local list = byDim[f.dim]
        if list == nil then
            list = {}
            byDim[f.dim] = list
            dimOrder[#dimOrder + 1] = f.dim
        end
        list[#list + 1] = f
    end
    if #dimOrder == 0 then return end
    local previousDim = math.floor(tonumber(Blocks.viewDim) or 0)
    local views = 0
    for i = 1, #dimOrder do
        local dim = dimOrder[i]
        local list = byDim[dim]
        if dim ~= previousDim then
-- 不在本机正在看的那个维度：一张都不画（否则主世界掉的东西会飘在下界视口里），
-- 贴图删掉，切回该维度时下一帧 EnsureView 会重建
            for k = 1, #list do
                local f = list[k]
                if f.view == true then DeleteView(f) end
            end
        else
            Blocks.SetViewDim(dim)
-- 世界坐标控件的建 / 挪都必须在世界帧里做，整批一起切，省得每个坠落物各切一次
            Util.WithControlFrame(1, function()
                for k = 1, #list do
                    local f = list[k]
                    if views >= MAX_VIEWS then
                        if f.nodraw ~= true then f.nodraw = true; DeleteView(f) end
                    else
                        views = views + 1
                        if f.nodraw == true then f.nodraw = nil end
                        local dist = f.dist + (tonumber(f.vy) or 0) * (tonumber(G.since) or 0)
                        if f.stopRow ~= nil then
                            local maxDist = math.abs(f.stopRow - f.startRow)
                            if dist > maxDist then dist = maxDist end
                        end
                        EnsureView(f, dist)
                        PlaceView(f, dist)
                    end
                end
            end)
        end
    end
    Blocks.SetViewDim(previousDim)
end

-- 换局 / 重载时由框架调用（可选）
function G.Clear()
    ResetAll()
end
