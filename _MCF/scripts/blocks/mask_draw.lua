-- 密闭空间遮罩的绘制层（框架侧）
-- 背景：方块渲染在开局后会被交接给 _mcf_world 的方块模块（Blocks.Render.handedOver），
-- 框架自己的方块渲染管线随之关闸 —— 也就是说，挂在 render.lua 里的遮罩再也不会被画出来。
-- 这一层不依赖那条管线：它自己读 Blocks.Mask 的区域快照，在视口内的格子上直接建
-- sprite 控件（前缀 mcfmsk_，z 比方块高的那层再靠前一点，盖住模块画的方块）。
-- 只画"该遮的格子"：Blocks.Mask 已经把封闭房间连同房间内的实心方块一起算进来了
-- （见 mask.lua 的 MaskCoverBox），矿石 / 原木 / 草块按 MaskExemptCategories 豁免，
-- 玩家所在空间按 MaskLetInsideSee 每帧豁免。
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
Blocks.MaskDraw = Blocks.MaskDraw or {}
local D = Blocks.MaskDraw
D.prefix = Config.MaskControlPrefix or "mcfmsk_"
-- z 比方块层（Config.Z = -210）大一点 = 更靠近镜头，才能盖住模块画的方块
D.z = Config.MaskZ or ((Config.Z or -210) + 4)
D.controlFrame = 1  -- 世界层
D.cells = {}        -- idx -> { col, row, name, sprite }
D.count = 0         -- 当前在屏的遮罩控件数
D.created = 0
D.deleted = 0
D.failed = 0
D.layoutKey = nil   -- 跨距变了（换图）就要整片重建
D.lastRect = { 0, 0, 0, 0 }
D.snap = nil        -- 上次处理时的快照（换了才重算在屏格子）
D.snapExempt = nil  -- 上次处理时的豁免空间编号
D.dirty = true      -- true = 这帧必须扫一遍（首帧 / 预算没用完 / 被强制清空）
D.nextCol, D.nextRow = nil, nil -- 稳定视口下次继续补建的位置
D.reveal = false    -- 上次处理时的"矿透揭示"状态（只做边沿处理）
-- 待复核删除的遮罩控件名：删除指令可能被引擎吞掉，显示帧用 ControlExists 补删
D.stale = {}
D.staleMax = 600
local function NameOf(col, row)
    return D.prefix .. tostring(col) .. "_" .. tostring(row)
end
-- 建一个遮罩控件：同名残影还在时先删再建（和模块 render 的 AddControl 一个套路）
local function AddCell(col, row, sprite)
    local x, y = GridGrid.WorldCellCorner(col, row)
    if x == nil then return false end
    local size = GridGrid.cellSize
    local name = NameOf(col, row)
    local created = false
    Util.WithControlFrame(D.controlFrame, function()
        if type(AddSpriteControl) ~= "function" then return end
-- 先删同名残留再建：同名控件还在的话 Add 会失败（和 render.lua 的 CreateOne 一个套路）
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite,
            ANCHOR_TOP_LEFT or 0, { x = size, y = size, z = 0 },
            { x = x, y = y, z = D.z }, true)
        if ok and res ~= false then created = true end
    end)
    if not created then
        D.failed = D.failed + 1
        if D.failedName ~= sprite then
            D.failedName = sprite
            Util.LogBoth("mask sprite create failed: " .. tostring(sprite))
        end
    else
-- 同名控件刚重建：从待复核删除里摘掉
        if type(D.stale) == "table" then D.stale[name] = nil end
    end
    return created, name
end
local function DropCell(idx)
    local rec = D.cells[idx]
    if rec == nil then return false end
    D.cells[idx] = nil
    D.count = D.count - 1
    D.deleted = D.deleted + 1
    Util.WithControlFrame(D.controlFrame, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", rec.name)
        end
    end)
-- 删除可能在物理帧被吞：挂进复核表，由显示帧补删
    if type(D.stale) == "table" then D.stale[rec.name] = 0 end
    return true
end
-- 整片清掉（换图 / 关掉遮罩 / 重开一局）
function Blocks.MaskDraw.Clear()
    local n = 0
    for idx in pairs(D.cells) do
        if DropCell(idx) then n = n + 1 end
    end
    D.cells = {}
    D.count = 0
    D.layoutKey = nil
    D.snap, D.snapExempt = nil, nil
    D.dirty = true
    D.nextCol, D.nextRow = nil, nil
    return n
end
-- 显示帧兜底：复核并补删"清掉时删除指令被吞掉"的遮罩控件。
-- 换维度 / 换图后若残留，会表现为下界里浮着主世界的石头色块。
function Blocks.MaskDraw.SweepStale()
    local stale = D.stale
    if type(stale) ~= "table" then return 0 end
    local budget = 16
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
            if not exists or (tonumber(tries) or 0) >= D.staleMax then
                stale[name] = nil
            else
                stale[name] = (tonumber(tries) or 0) + 1
                Util.WithControlFrame(D.controlFrame, function()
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
-- 仅在视口、遮罩快照或豁免变化以及上帧未完成时复核。
function Blocks.MaskDraw.Frame()
    if Blocks.Mask == nil or type(Blocks.Mask.Update) ~= "function" then return 0 end
-- 先补删上一轮可能没删掉的遮罩控件（慢路径只在有残留时运行）
    Blocks.MaskDraw.SweepStale()
-- 运行期开关（详情投票 / 饥饿强制关闭）：关闭时必须**先把已建的控件清掉**再早退。
-- 旧写法直接 return 0，关掉的那一刻屏幕上几百个 mcfmsk_* 会一直留着 ——
-- 表现就是"投票选了关闭，遮罩还在"。所以这里先 Clear 再返回。
    if type(Blocks.Mask.Enabled) == "function" and Blocks.Mask.Enabled() ~= true then
        if D.count > 0 then Blocks.MaskDraw.Clear() end
        D.snap, D.snapExempt, D.dirty = nil, nil, true
        D.reveal = false
        return 0
    end
    if Config.MaskEnabled ~= true then
        if D.count > 0 then Blocks.MaskDraw.Clear() end
        return 0
    end
    if Blocks.Render ~= nil and Blocks.Render.handedOver ~= true then
-- 框架自己还在画方块时，遮罩由 render.lua 的 CellWant 顺带画，这里不要重复建
        if D.count > 0 then Blocks.MaskDraw.Clear() end
        return 0
    end
    MCF_Invoke(Blocks.Mask.Update)
-- 矿透全透：遮罩整体让位。状态只做边沿处理，否则每帧 Clear 会抖
    local reveal = (Blocks.Mask.reveal == true)
    if reveal ~= D.reveal then
        D.reveal = reveal
        D.snap = nil   -- 清身份缓存：揭示结束时 snapChanged 才成立，能重新建
        D.dirty = true
        if reveal and D.count > 0 then Blocks.MaskDraw.Clear() end
    end
    if reveal then return 0 end
-- 矿透切换（Ore.Xray.SetMode）走 RequestRefresh：快照没变也要重算一遍
    if Blocks.Mask.drawDirty == true then
        Blocks.Mask.drawDirty = false
        D.snap = nil
        D.dirty = true
    end
    if D.layoutKey ~= tostring(Blocks.stride or 0) then
-- 跨距变了：旧索引全错位，整片重建
        Blocks.MaskDraw.Clear()
        D.layoutKey = tostring(Blocks.stride or 0)
        D.dirty = true
    end
    local snap = Blocks.Mask.snapshot
    if snap == nil then
-- 没有快照 = 什么都不该遮（换图 / 关掉遮罩 / 还没算出来）
        if D.count > 0 then Blocks.MaskDraw.Clear() end
        D.snap, D.snapExempt, D.dirty = nil, nil, true
        return 0
    end
-- 统一走 Mask.Resolve：它内部会把"本机人物所在空间"的豁免（MaskLetInsideSee）
-- 和 typeId <= 0 的脏数据一起过滤掉，这一层不要自己再查一遍 tiles。
    local resolve = Blocks.Mask.Resolve
    local canResolve = (type(resolve) == "function")
-- 视口：自己取一份。渲染层那份矩形在交接渲染后就不更新了，不能拿来用。
    local colFrom, colTo, rowFrom, rowTo = Grid.Lines.ViewExtents(Config.RenderPadding or 2)
    if colTo < colFrom or rowTo < rowFrom then return 0 end
    local rect = D.lastRect
    local rectMoved = (rect[1] ~= colFrom) or (rect[2] ~= colTo)
        or (rect[3] ~= rowFrom) or (rect[4] ~= rowTo)
    if rectMoved then
        rect[1], rect[2], rect[3], rect[4] = colFrom, colTo, rowFrom, rowTo
    end
-- 快照身份 + 豁免空间：这两样没变，那么在屏格子该不该留就没变
    local snapChanged = (snap ~= D.snap) or (snap.exempt ~= D.snapExempt)
    if not snapChanged and not rectMoved and D.dirty ~= true then
        return 0
    end
    D.snap, D.snapExempt = snap, snap.exempt
    if snapChanged or rectMoved then D.nextCol, D.nextRow = nil, nil end
    local delBudget = Config.MaskDrawDelete or 300
    local made, killed = 0, 0
    D.dirty = false
-- 1) 该消失的：出了视口（每帧都要查，便宜）/ 快照里没有了 / 贴图变了
    for idx, rec in pairs(D.cells) do
        local outside = rec.col < colFrom or rec.col > colTo
            or rec.row < rowFrom or rec.row > rowTo
        local drop = outside
        if not drop and snapChanged and canResolve then
            local _, sprite = resolve(rec.col, rec.row)
            if sprite == nil or rec.sprite ~= sprite then drop = true end
        end
        if drop then
            if DropCell(idx) then killed = killed + 1 end
            if killed >= delBudget then
-- 这帧预算用完：剩下的下帧接着删（置脏，别让"没变化就跳过"把尾巴留下）
                D.dirty = true
                if snapChanged then D.snap = nil end
                break
            end
        end
    end
-- 2) 该出现的：视口内、该遮、还没建过
    if canResolve then
        local budget = Config.MaskDrawBudget or 300
        local startCol, startRow = D.nextCol or colFrom, D.nextRow or rowFrom -- 待补的首格
        D.nextCol, D.nextRow = nil, nil
        for col = startCol, colTo do
            local stop = false
            for row = (col == startCol and startRow or rowFrom), rowTo do
                local idx = Blocks.IndexSafe(col, row)
                if idx ~= nil and D.cells[idx] == nil then
                    local _, sprite = resolve(col, row)
                    if sprite ~= nil then
                        local created, name = AddCell(col, row, sprite) -- 创建结果及控件名
                        if created then
                            D.cells[idx] = { col = col, row = row, name = name, sprite = sprite }
                            D.count = D.count + 1
                            D.created = D.created + 1
                            made = made + 1
                        end
                        if made >= budget then
                            stop = true
                            D.nextCol, D.nextRow = col, row + 1
                            if D.nextRow > rowTo then D.nextCol, D.nextRow = col + 1, rowFrom end
                            D.dirty = true
                            break
                        end
                    end
                end
            end
            if stop then break end
        end
    end
    return made
end
-- 读数面板用：{ count = 在屏控件数, cells = 快照格数, spaces = 封闭空间数 }
function Blocks.MaskDraw.Stats()
    local snap = Blocks.Mask.snapshot
    local cells, spaces = 0, 0
    if type(snap) == "table" then
        cells = snap.cells or 0
        spaces = snap.spaces or 0
    end
    return { count = D.count, cells = cells, spaces = spaces, failed = D.failed }
end
