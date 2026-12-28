-- blocks/render.lua —— 方块贴图渲染（两半分开跑）
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Lines = Grid.Lines
Blocks.Render = Blocks.Render or {}
-- 视野矩形快照：{ colFrom, colTo, rowFrom, rowTo }，整表替换
Blocks.Render.viewRect = nil
-- 渲染闸门：生成阶段（遍历地形/铺方块/撒矿）先别建控件，
-- 否则 30 万方块会和生成数据抢内存，直接把 Lua 堆打爆（not enough memory）。
-- api.lua 在撒矿完成后 SetGate(true)。
Blocks.Render.gate = false
Blocks.Render.handedOver = false
function Blocks.Render.SetGate(open)
    if Blocks.Render.handedOver then open = false end
    Blocks.Render.gate = open == true
end
-- 建过多少次 / 删过多少次 / 哪些贴图建失败了（排错用）
Blocks.Render.createdTotal = 0
Blocks.Render.deletedTotal = 0
Blocks.Render.failedSprites = {}
-- 别的模块请求"清空重画"（比如矿物透视换模式），渲染帧统一处理
Blocks.Render.pendingClear = false
-- 上一帧的视野矩形 + 连续停稳帧数（见 FrameOnUpdate 的镜头停稳判定）
Blocks.Render.lastRect = nil
Blocks.Render.settle = 0
-- 待复核删除的控件名：name -> 重试次数。Clear 在物理帧发出删除指令，
-- 有概率被引擎吞掉；显示帧用 ControlExists 复核后补删，避免残留旧维度贴图。
Blocks.Render.stale = {}
Blocks.Render.staleMax = 600
-- 一半的渲染状态（并行数组，见文件头）
local function NewHalf(id, label)
    return {
        id = id,
        label = label,
        type = {},  -- idx -> 类型 id
        k = {},     -- idx -> 当前夜色乘色亮度（255 = 原色）
        over = {},  -- idx -> 矿物透视盖上去的岩石贴图
        list = {},  -- idx 数组，删除只留空洞
        set = {},  -- idx -> true
        count = 0,  -- 这半当前有多少控件（O(1)，别再 CountKeys）
        cursor = 0,  -- 建控件的视野游标
        scanCursor = 0,  -- 剔除的扫描游标
        removedSeq = 0,  -- 已处理到第几条"挖掉了"通知
        created = 0,
        deleted = 0,
    }
end
-- halfA 走 OnUpdate，halfB 走 OnDraw
Blocks.Render.halfA = NewHalf(0, "onUpdate")
Blocks.Render.halfB = NewHalf(1, "onDraw")
-- 建立渲染表时用的行数：和 Blocks.stride 不一致就说明换图了，整表作废
Blocks.Render.stride = 0
-- 这个格子归哪一半
local function HalfOf(col, row)
    return (col + row) % 2
end
-- 方块控件的名字（由格子现拼，表里不再存字符串）
function Blocks.Render.ControlName(col, row)
    return Config.ControlPrefix .. Util.FmtInt(col) .. "_" .. Util.FmtInt(row)
end
-- 当前实际画出来的方块数（两半之和，O(1)）
function Blocks.Render.LiveCount()
    return Blocks.Render.halfA.count + Blocks.Render.halfB.count
end
-- 只看一半画出来多少（HUD 排错用，O(1)）
function Blocks.Render.HalfCount(half)
    if half == nil then return 0 end
    return half.count
end
-- 记住一个 idx 参与扫描
local function TrackIdx(half, idx)
    if half.set[idx] ~= nil then return end
    half.set[idx] = true
    half.list[#half.list + 1] = idx
end
-- idx 不再存在：只清集合，数组里的空洞扫描时跳过
local function UntrackIdx(half, idx)
    half.set[idx] = nil
end
-- list 数组空洞太多就压一次
local function CompactList(half)
    if #half.list <= half.count * 2 + 64 then return end
    local compact = {}
    for i = 1, #half.list do
        local idx = half.list[i]
        if half.set[idx] ~= nil then compact[#compact + 1] = idx end
    end
    half.list = compact
    half.scanCursor = 0
end
-- idx -> 这一格该用的默认贴图
local function DefaultSprite(blockType)
    return Blocks.SpriteOf(blockType)
end
-- 这块方块该用哪张贴图：矿物透视可能要求把埋着的矿盖成它所在的岩层
-- 返回 sprite, isCover（isCover = 这张贴图是透视盖上去的岩石，不是方块本身）
local function SpriteFor(col, row, blockType, layer)
    if Ore ~= nil and Ore.Xray ~= nil and Ore.Xray.CoverSprite ~= nil then
        local cover = Ore.Xray.CoverSprite(col, row, blockType, layer)
        if cover ~= nil then return cover, true end
    end
    return DefaultSprite(blockType), false
end
-- 这一格该画成什么：先问闭合空间遮罩（被围死的空间整片画假方块），
-- 再走方块自己的贴图 / 矿物透视覆盖。
-- 返回 wantType, wantSprite, forceCover
-- wantType = 控件里该记的类型（空气格被遮的时候记假方块类型）
-- wantSprite= 该用的贴图；nil + wantType nil = 这一格不该有控件
-- forceCover= true 表示这张贴图不是方块本身的（假遮罩），必须记进 over
local function CellWant(col, row, blockType, layer)
    if Blocks.Mask ~= nil and type(Blocks.Mask.Resolve) == "function" then
        local maskType, maskSprite = Blocks.Mask.Resolve(col, row)
        if maskSprite ~= nil then return maskType, maskSprite, true end
    end
    if blockType == nil then return nil, nil, false end
    return blockType, SpriteFor(col, row, blockType, layer), false
end
-- idx -> col,row（按给定的行数反算；渲染自己记的 stride 和方块表可能短暂不一致）
local function CellOf(idx, stride)
    if stride == nil or stride < 1 then return 0, 0 end
    local zero = idx - 1
    local col = math.floor(zero / stride)
    return col, zero - col * stride
end
-- 当前地面夜色的乘色亮度（255 = 白天原色）：纯本机显示换算，不写共享数据
local function NightKNow()
    local alpha = 0
    local night = (type(Grid) == "table" and type(Grid.Night) == "table") and Grid.Night or nil
    if night ~= nil and type(night.LandAlphaFor) == "function" then
        local frame = (type(MCF) == "table" and tonumber(MCF.lastFrame)) or (type(data) == "table" and tonumber(data.mcfFrame)) or 0
        local ok, a = MCF_Invoke(night.LandAlphaFor, frame)
        if ok and tonumber(a) ~= nil then alpha = tonumber(a) end
    end
    alpha = math.max(0, math.min(255, math.floor(alpha + 0.5)))
    return 255 - alpha
end
-- 给方块控件上底色乘色（静态 Tint × 夜色亮度，alpha 保持静态 Tint 原值）
local function ApplyNightTint(half, idx, k)
    half.k[idx] = k
    if type(Colour) ~= "function" or type(SetControlColour) ~= "function" then return end
    local col, row = CellOf(idx, Blocks.stride)
    local tint = (type(Config.Tint) == "table") and Config.Tint or {}
    local r = math.floor((tonumber(tint.r) or 255) * k / 255 + 0.5)
    local g = math.floor((tonumber(tint.g) or 255) * k / 255 + 0.5)
    local b = math.floor((tonumber(tint.b) or 255) * k / 255 + 0.5)
    local a = tonumber(tint.a) or 255
    MCF_Invoke(SetControlColour, "", Blocks.Render.ControlName(col, row), Colour(r, g, b, a))
end
local nightCursor = { 1, 1 }
-- 按预算滚动刷新已建控件的夜色乘色，镜头停稳等待期间也不影响变色
local function SweepNightTintHalf(half, slot, budget)
    local total = #half.list
    if total == 0 then nightCursor[slot] = 1; return end
    local kNow = NightKNow()
    local cursor = nightCursor[slot] or 1
    if cursor < 1 or cursor > total then cursor = 1 end
    local scanned = 0
    while scanned < budget and scanned < total do
        local idx = half.list[cursor]
        cursor = cursor + 1
        if cursor > total then cursor = 1 end
        scanned = scanned + 1
        if idx ~= nil and half.set[idx] ~= nil and half.type[idx] ~= nil and half.k[idx] ~= kNow then
            ApplyNightTint(half, idx, kNow)
        end
    end
    nightCursor[slot] = cursor
end
-- OnUpdate 半边由 FrameOnUpdate 扫；halfB 在未分线程时也由 FrameOnUpdate 扫
local function SweepNightTintFrame()
    local budget = math.floor(math.max(200, (tonumber(Config.ScanBudget) or 800) * 0.75))
    SweepNightTintHalf(Blocks.Render.halfA, 1, budget)
    if not Blocks.Render.SplitActive() then SweepNightTintHalf(Blocks.Render.halfB, 2, budget) end
end
-- 删掉一个方块控件（本半自己的）
local function DeleteIdx(half, idx)
    local col, row = CellOf(idx, Blocks.stride)
    local name = Blocks.Render.ControlName(col, row)
    Util.WithControlFrame(1, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
    end)
    half.type[idx] = nil
    half.k[idx] = nil
    half.over[idx] = nil
    UntrackIdx(half, idx)
    half.count = half.count - 1
    half.deleted = half.deleted + 1
    Blocks.Render.deletedTotal = Blocks.Render.deletedTotal + 1
end
-- 建一个方块控件（本半自己的）
-- spriteOverride 非空 = 用这张贴图代替方块本身的贴图（闭合空间遮罩用）
local function CreateOne(half, col, row, blockType, layer, spriteOverride)
    local size = GridGrid.cellSize
    if not Util.IsFinite(size) or size <= 0 then return false end
    if Config.FitToCell ~= true then
        local sx = Config.ScaleX
        local sy = Config.ScaleY
        if not Util.IsFinite(sx) then sx = 1 end
        if not Util.IsFinite(sy) then sy = 1 end
        size = size * math.min(sx, sy)
    end
    local left, bottom = GridGrid.WorldCellCorner(col, row)
    if left == nil then return false end
    local sprite, isCover
    if spriteOverride ~= nil then
        sprite, isCover = spriteOverride, true
    else
        sprite, isCover = SpriteFor(col, row, blockType, layer)
    end
    if sprite == nil then return false end
    local name = Blocks.Render.ControlName(col, row)
    local z = Config.Z
    if not Util.IsFinite(z) then z = -210 end
    local created = false
    Util.WithControlFrame(1, function()
        if type(AddSpriteControl) ~= "function" then return end
-- 先删同名残留，避免 Add 因重名失败
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite,
            ANCHOR_TOP_LEFT or 0,
            { x = size, y = size, z = 0 },
            { x = left, y = bottom, z = z }, true)
        if ok and res ~= false then created = true end
        if created then
            ApplyNightTint(half, Blocks.Index(col, row), NightKNow())
        end
    end)
    if not created then
-- 记下哪个贴图建不出来，一个贴图只报一次
        if Blocks.Render.failedSprites[sprite] == nil then
            Blocks.Render.failedSprites[sprite] = 0
            Util.LogBoth("block sprite creation failed: " .. tostring(sprite) .. " (block id " .. tostring(blockType) .. ")", L"[MCF] 方块贴图创建失败: ", tostring(sprite),
                L" (方块 id ", tostring(blockType), L")")
        end
        Blocks.Render.failedSprites[sprite] = (Blocks.Render.failedSprites[sprite] or 0) + 1
        return false
    end
    local idx = Blocks.Index(col, row)
    half.type[idx] = blockType
    if isCover then
        half.over[idx] = sprite
    else
        half.over[idx] = nil
    end
-- 同名控件刚重建出来：从待复核删除里摘掉，别让 sweep 删掉新控件
    if type(Blocks.Render.stale) == "table" then
        Blocks.Render.stale[Blocks.Render.ControlName(col, row)] = nil
    end
    half.count = half.count + 1
    half.created = half.created + 1
    Blocks.Render.createdTotal = Blocks.Render.createdTotal + 1
    TrackIdx(half, idx)
    return true
end
-- 视野矩形是否包含这一格（留一格余量，边缘不反复删建）
local function InView(rect, col, row)
    if rect == nil then return true end
    return col >= rect.colFrom - 1 and col <= rect.colTo + 1
        and row >= rect.rowFrom - 1 and row <= rect.rowTo + 1
end
-- 剔除：每帧扫一段本半的 list，把视野外的控件删掉
-- 两半各扫各的，不会互相写数据
local function CullHalf(half, rect)
    if Config.RenderWholeMap == true then return 0 end  -- 整图模式：一个控件都不删
    if rect == nil then return 0 end
    local budget = Config.RenderDeletePerFrame
    if not Util.IsFinite(budget) or budget <= 0 then budget = 300 end
    local total = #half.list
    if total < 1 then return 0 end
    local deleted = 0
    local scanned = 0
    while scanned < budget do
        if half.scanCursor >= total then
            half.scanCursor = 0
            break
        end
        local idx = half.list[half.scanCursor + 1]
        half.scanCursor = half.scanCursor + 1
        scanned = scanned + 1
        if idx ~= nil and half.set[idx] ~= nil then
            local col, row = CellOf(idx, Blocks.stride)
            if not InView(rect, col, row) then
                DeleteIdx(half, idx)
                deleted = deleted + 1
            end
        end
    end
    CompactList(half)
    return deleted
end
-- 建：沿视野游标走，只处理属于本半的格子
local function BuildHalf(half, rect)
    if rect == nil then return end
    local width = rect.colTo - rect.colFrom + 1
    local height = rect.rowTo - rect.rowFrom + 1
    if width < 1 or height < 1 then return end
    local total = width * height
    local scanned = 0
    local created = 0
    local createBudget = Config.RenderBudgetPerFrame
    if not Util.IsFinite(createBudget) or createBudget <= 0 then createBudget = 120 end
    local scanBudget = Config.ScanBudget
    if not Util.IsFinite(scanBudget) or scanBudget <= 0 then scanBudget = 800 end
-- 循环外提成局部变量：热循环里每次查全局表都要过哈希
    local types = Blocks.type
    local layers = Blocks.layer
    local stride = Blocks.stride
    while scanned < scanBudget and created < createBudget do
        if half.cursor >= total then
            half.cursor = 0
            break
        end
        local index = half.cursor
        half.cursor = half.cursor + 1
        scanned = scanned + 1
        local col = rect.colFrom + (index % width)
        local row = rect.rowFrom + math.floor(index / width)
-- 棋盘格分工：不是本半的格子直接跳过
        if HalfOf(col, row) == half.id then
            local idx = col * stride + row + 1
            local liveType = half.type[idx]
-- 放置预测优先：本机刚放还没确认的方块权威表里还没有，读叠加表才能立刻显示
-- （Blocks.Predicted 会被整体换表，必须每次经 Blocks 取最新引用）
            local displayType = Blocks.PredictTable(Blocks.viewDim)[idx] or types[idx]
            local wantType, wantSprite, wantCover = CellWant(col, row, displayType, layers[idx])
            if wantType == nil then
-- 现在这一格不该有控件了：空气，或者遮罩刚打开（闭合空间被挖通）
                if liveType ~= nil then
                    DeleteIdx(half, idx)
                end
            elseif liveType == nil then
                local override = nil
                if wantCover then override = wantSprite end
                if CreateOne(half, col, row, wantType, layers[idx], override) then
                    created = created + 1
                end
            else
                local have = half.over[idx]
                if have == nil then have = DefaultSprite(liveType) end
                if liveType ~= wantType or have ~= wantSprite then
-- 类型变了，或者贴图变了（矿物透视换模式、旁边挖空后矿露出来、
-- 闭合空间被挖开 / 被方块围死）
                    DeleteIdx(half, idx)
                end
            end
        end
    end
    CompactList(half)
end
-- 最近被挖掉的格子，最多记 8 个。
-- 和 viewRect 一样用"整表替换"的方式发布：挖矿发生在 OnUpdate 线程，
-- OnDraw 那一半是另一个线程，直接改同一个表会读到改了一半的数据。
-- 两半各自在本帧开头读一次引用，只删自己 type 数组里的控件，互不写对方的数据。
Blocks.Render.removed = {}
Blocks.Render.removedSeq = 0
-- 挖掉一块时调（blocks/map.lua 的 Blocks.Remove）
function Blocks.Render.OnBlockRemoved(col, row)
    local old = Blocks.Render.removed
    local seq = (Blocks.Render.removedSeq or 0) + 1
    Blocks.Render.removedSeq = seq
    local snapshot = {}
-- 保留最近几条，避免同一帧连挖多块时漏掉（每条带序号，两半各只处理一次）。
    local first = #old - 6
    if first < 1 then first = 1 end
    for i = first, #old do
        snapshot[#snapshot + 1] = old[i]
    end
    snapshot[#snapshot + 1] = { col = col, row = row, seq = seq }
    Blocks.Render.removed = snapshot
end
-- 把"刚被挖掉"的格子从本半的数组里立刻删掉（控件必须跟着消失）
-- 每半记一个已处理到的序号：同一个格子以后又放回方块时，不会被旧队列反复删
local function FlushRemoved(half)
    local removed = Blocks.Render.removed
    if removed == nil then return end
    local stride = Blocks.stride
    if stride < 1 then return end
    local applied = half.removedSeq or 0
    for i = 1, #removed do
        local cell = removed[i]
        if cell.seq > applied then
            applied = cell.seq
            local idx = cell.col * stride + cell.row + 1
            if half.type[idx] ~= nil then
                DeleteIdx(half, idx)
            end
        end
    end
    half.removedSeq = applied
end
-- 数视野内"真的有方块"的格子数（数到 limit 就提前返回，避免大范围全扫）
-- 小场景要拿它跳过镜头停稳等待：视野里就几百块时，每帧重绘一点也不卡，
-- 等 6 帧反而让画面慢半拍、看着像掉帧。
local function CountVisibleBlocks(colFrom, colTo, rowFrom, rowTo, limit)
    local types = Blocks.type
    local stride = Blocks.stride
    if stride < 1 or types == nil then return 0 end
    local count = 0
    for row = rowFrom, rowTo do
        local base = row + 1
        for col = colFrom, colTo do
            local idx = col * stride + base
-- 放置预测也算"看得见"：刚放的方块（权威表还没有）同样应跳过镜头停稳等待
            if types[idx] ~= nil or Blocks.PredictTable(Blocks.viewDim)[idx] ~= nil then
                count = count + 1
                if count >= limit then return count end
            end
        end
    end
    return count
end
-- 跑一半：先剔后建
local function RunHalf(half, rect)
    if not Config.Enabled or not Config.RenderEnabled then return end
    if not GridGrid.IsReady() then return end
-- 刚被挖掉的块优先处理：不等游标扫到、也不必把镜头移开
    FlushRemoved(half)
    CullHalf(half, rect)
    BuildHalf(half, rect)
end
-- 两个入口：渲染帧一半，渲染线程一半
-- 自动探测：OnDraw 是未公开回调，有的引擎版本可能不调用。先由 OnUpdate
-- 把两半都画上，一旦真的收到 OnDraw 调用，就把 halfB 交给它，
-- 这样"有没有 OnDraw"两种情况都不会缺块。
-- 收到过多少次 OnDraw 调用
Blocks.Render.onDrawCalls = 0
-- OnDraw 调了但一个控件也建不出来（跨线程建控件没生效）时置真，自动退回单线程
Blocks.Render.onDrawBroken = false
-- 分半是否生效：配置开着 + OnDraw 确实被调用过 + 没被判定为坏掉
function Blocks.Render.SplitActive()
    if Config.SplitRender ~= true then return false end
    if Blocks.Render.onDrawBroken then return false end
    return Blocks.Render.onDrawCalls > 0
end
-- 请求清空所有方块控件：只是置个标记，真正删控件在渲染帧做，
-- 避免在别的回调里直接跨线程删控件
function Blocks.Render.RequestClear()
    Blocks.Render.pendingClear = true
end
-- OnUpdate（渲染帧）：算视野快照 + 画 halfA
function Blocks.Render.FrameOnUpdate(timeDelta)
    if not GridGrid.IsReady() then return end
    if Blocks.Render.pendingClear then
        Blocks.Render.pendingClear = false
        Blocks.Render.Clear()
    end
-- 换维度 / 换图后补删残留控件（显示帧执行；交接给模块后也照常跑）
    if type(Blocks.Render.SweepStale) == "function" then
        MCF_Invoke(Blocks.Render.SweepStale)
    end
-- 布局换过（换图/世界尺寸变了）：旧 idx 全部失效，控件和数组一起作废
    if Blocks.SyncLayout() and Blocks.Render.stride ~= Blocks.stride then
        Blocks.Render.Clear()
        Blocks.Render.stride = Blocks.stride
    end
-- 生成阶段不建控件：省下的内存留给地形/矿物数据
    if Blocks.Render.gate ~= true then return end
    SweepNightTintFrame()
-- 闭合空间遮罩：方块表变了就重算一次（内部按帧节流）。必须在建控件之前算好，
-- 否则这一帧还会按旧遮罩建控件，开挖开的那一格要等下一次重建才更新。
    if Blocks.Mask ~= nil and type(Blocks.Mask.Update) == "function" then
        local okMask, errMask = MCF_Invoke(Blocks.Mask.Update)
        if not okMask then
            Util.ErrorRate("mask", "sealed mask failed: " .. tostring(errMask))
        end
    end
    local colFrom, colTo, rowFrom, rowTo
    if Config.RenderWholeMap == true then
-- 取消剔除模式：整张地图都算"视野内"，所有方块控件一次性建出来
-- （仍然按 RenderBudgetPerFrame 分帧建，不会卡一帧）
        colFrom, colTo = 0, GridGrid.columns - 1
        rowFrom, rowTo = 0, GridGrid.rows - 1
    else
        colFrom, colTo, rowFrom, rowTo = Lines.ViewExtents(Config.RenderPadding)
    end
    local width = colTo - colFrom + 1
    local height = rowTo - rowFrom + 1
    if width < 1 or height < 1 then return end
-- 镜头停稳判定
-- 拖动/缩放镜头时视野矩形每帧都在变。要是每帧都跟着剔除+补建，一秒能
-- 删建几千个控件（还有 Thousands of AddSpriteControl/DeleteControl 调用），
-- 表现就是拖镜头时掉帧、方块忽隐忽现。所以这里只做"记账"：
-- 视野矩形连续 CameraSettleFrames 帧没变（= 玩家停手了）才真的重绘。
-- 注意：只是押后重绘，不是不画 —— 已经画出来的方块控件原地留着，
-- 视野外多出来的那部分等镜头停稳后再补/删，画面不会出现空洞。
    local last = Blocks.Render.lastRect
    local settle = Blocks.Render.settle or 0
    if last ~= nil and last.colFrom == colFrom and last.colTo == colTo
        and last.rowFrom == rowFrom and last.rowTo == rowTo then
        settle = settle + 1
    else
        settle = 0
        Blocks.Render.lastRect = {
            colFrom = colFrom,
            colTo = colTo,
            rowFrom = rowFrom,
            rowTo = rowTo,
        }
    end
    Blocks.Render.settle = settle
    local needSettle = Config.CameraSettleFrames
    if not Util.IsFinite(needSettle) then needSettle = 0 end
-- 小场景不等停稳：视野里的方块少于 SettleMinBlocks 时，每帧直接重绘。
-- （整图渲染模式下视野就是全图，不做这个统计，否则等于每帧扫全表）
    local settleMin = Config.SettleMinBlocks
    if not Util.IsFinite(settleMin) or settleMin < 1 then settleMin = 1000 end
    if needSettle > 0 and Config.RenderWholeMap ~= true then
        local visibleBlocks = CountVisibleBlocks(colFrom, colTo, rowFrom, rowTo, settleMin)
        if visibleBlocks < settleMin then needSettle = 0 end
    end
    if needSettle > 0 and settle < needSettle then
-- 镜头还在动：只处理"刚被挖掉"的格子（挖矿反馈不能等一帧），
-- 剔除和补建全部押后。halfB 只在单线程模式下处理，避免跨线程写数组。
        FlushRemoved(Blocks.Render.halfA)
        if not Blocks.Render.SplitActive() then
            FlushRemoved(Blocks.Render.halfB)
        end
        return
    end
-- 一次性换表，另一边只会看到完整的旧矩形或完整的新矩形
    Blocks.Render.viewRect = {
        colFrom = colFrom,
        colTo = colTo,
        rowFrom = rowFrom,
        rowTo = rowTo,
    }
    local rect = Blocks.Render.viewRect
    RunHalf(Blocks.Render.halfA, rect)
-- 还没收到过 OnDraw（或者那一半坏掉了）：两半都在这里画，保证不缺块
    if not Blocks.Render.SplitActive() then
        RunHalf(Blocks.Render.halfB, rect)
    end
end
-- OnDraw（渲染线程）：只读视野快照，画 halfB
function Blocks.Render.FrameOnDraw(timeDelta)
    Blocks.Render.onDrawCalls = Blocks.Render.onDrawCalls + 1
    if Blocks.Render.gate ~= true then return end
    if Config.SplitRender ~= true then return end
    RunHalf(Blocks.Render.halfB, Blocks.Render.viewRect)
    local budget = math.floor(math.max(200, (tonumber(Config.ScanBudget) or 800) * 0.75))
    SweepNightTintHalf(Blocks.Render.halfB, 2, budget)
-- 调了几十次还是一个控件都没有：这个引擎版本的 OnDraw 不在渲染链路上，
-- 或者跨线程建控件根本没生效 —— 退回单线程，别让半个屏幕一直是空的
    if not Blocks.Render.onDrawBroken
        and Blocks.Render.onDrawCalls >= 60
        and Blocks.Render.HalfCount(Blocks.Render.halfB) == 0 then
        Blocks.Render.onDrawBroken = true
        Util.LogBoth("OnDraw half drew no controls, splitting disabled", L"[MCF] OnDraw 那一半没画出任何控件，关闭分半渲染")
    end
end
-- 清空所有方块控件（换局/重置时调用）
function Blocks.Render.Clear()
-- 用渲染自己记的 stride 反算格子：布局刚变过时 Blocks.stride 已经是新值，
-- 拿它算旧 idx 会算错格子，控件就删不掉了
    local delStride = Blocks.Render.stride
    if delStride == nil or delStride < 1 then delStride = Blocks.stride end
    for _, half in ipairs({ Blocks.Render.halfA, Blocks.Render.halfB }) do
-- 以 set 里的 idx 为准（list 可能有空洞 / 失步），再并上 list 的残影
        local idxs, seen = {}, {}
        for idx in pairs(half.set) do
            if seen[idx] ~= true then
                seen[idx] = true
                idxs[#idxs + 1] = idx
            end
        end
        for i = 1, #half.list do
            local idx = half.list[i]
            if idx ~= nil and seen[idx] ~= true then
                seen[idx] = true
                idxs[#idxs + 1] = idx
            end
        end
        if type(Blocks.Render.stale) ~= "table" then Blocks.Render.stale = {} end
        for i = 1, #idxs do
            local idx = idxs[i]
            local col, row = CellOf(idx, delStride)
            local name = Blocks.Render.ControlName(col, row)
            Util.WithControlFrame(1, function()
                if type(DeleteControl) == "function" then
                    MCF_Invoke(DeleteControl, "", name)
                end
            end)
-- 删除指令可能被吞：挂进复核表，显示帧里用 ControlExists 补删
            Blocks.Render.stale[name] = 0
        end
        half.type = {}
        half.k = {}
        half.over = {}
        half.list = {}
        half.set = {}
        half.count = 0
        half.cursor = 0
        half.scanCursor = 0
        half.removedSeq = 0
        half.created = 0
        half.deleted = 0
    end
    nightCursor[1], nightCursor[2] = 1, 1
    Blocks.Render.viewRect = nil
    Blocks.Render.lastRect = nil
    Blocks.Render.settle = 0
    Blocks.Render.removed = {}
    Blocks.Render.removedSeq = 0
    Blocks.Render.onDrawCalls = 0
    Blocks.Render.onDrawBroken = false
    Blocks.Render.pendingClear = false
    Blocks.Render.createdTotal = 0
    Blocks.Render.deletedTotal = 0
    Blocks.Render.failedSprites = {}
-- 注意：这里不重置 handedOver。
-- Clear 也会被"换透视模式"这类热路径调到（ore/xray.lua 的 RequestClear），
-- 一重置框架就会重新开闸、和模块各画一套方块控件（叠在一起闪烁 + 双倍内存）。
-- 只有真的开新一局（Grid.Api.OnLoad）才通过 ResetHandover 解除交接。
end
-- 显示帧兜底：复核并补删"清表时删除指令被吞掉"的控件（换维度 / 换图残影）。
-- 每帧小预算；建出同名控件时 CreateOne 会把它从 stale 摘掉，不会误删新控件。
function Blocks.Render.SweepStale()
    local stale = Blocks.Render.stale
    if type(stale) ~= "table" then return 0 end
    local budget = 24
    local retried = 0
    for name, tries in pairs(stale) do
        if budget <= 0 then break end
        budget = budget - 1
        if type(name) ~= "string" then
            stale[name] = nil
        else
            local exists = false
            if type(ControlExists) == "function" then
                local okE, resE = MCF_Invoke(ControlExists, "", name)
                exists = (okE and resE == true)
            end
            if not exists or (tonumber(tries) or 0) >= Blocks.Render.staleMax then
                stale[name] = nil
            else
                stale[name] = (tonumber(tries) or 0) + 1
                Util.WithControlFrame(1, function()
                    if type(DeleteControl) == "function" then
                        MCF_Invoke(DeleteControl, "", name)
                    end
                end)
                retried = retried + 1
            end
        end
    end
    return retried
end
-- 开新一局时解除交接标记，让 Takeover 能重新走一次
function Blocks.Render.ResetHandover()
    Blocks.Render.handedOver = false
    Blocks.Render.moduleLive = nil
    Blocks.Render.moduleLiveFrame = nil
end
