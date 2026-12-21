-- 稀疏分块光照：只保留有光瓦片（16×16 格），方块 / 光源变化只重算附近瓦片
MCFBlocks = MCFBlocks or {}
local Grid = MCFBlocks.Grid
local Store = MCFBlocks.Store
local LG = {}
MCFBlocks.LightGrid = LG
LG.T = 16            -- 光照瓦片边长（格）
LG.BL = nil          -- 被绑定的光照状态表
LG.changedTiles = {} -- 本次刷新中光照值发生变化的瓦片坐标
LG.resetCount = 0    -- 全量清空次数（分类瓦片缓存据此整体作废）
LG.map = {}          -- 兼容旧索引访问的虚拟全图光照表
local BL = nil
-- 数值钳制
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
-- 瓦片坐标 -> 稀疏表键
local function Key(tx, ty)
    return ty * BL.tileStride + tx
end
-- 瓦片坐标是否在网格内
local function InTileRange(tx, ty)
    return tx >= 0 and ty >= 0 and tx < BL.tileCols and ty < BL.tileRows
end
-- 取当前渲染表（隐藏空气判定用）
local function RenderNow()
    return MCFBlocks.Render
end
-- 把一个格子矩形按光圈半径标记为需要重算的瓦片
local function MarkAreaRect(c1, r1, c2, r2)
    if BL == nil or BL.ready ~= true then return end
    local cols, rows = BL.cols, BL.rows
    if c1 < 0 then c1 = 0 end
    if r1 < 0 then r1 = 0 end
    if c2 > cols - 1 then c2 = cols - 1 end
    if r2 > rows - 1 then r2 = rows - 1 end
    if c1 > c2 or r1 > r2 then return end
    local T = LG.T
    local tx1, tx2 = math.floor(c1 / T), math.floor(c2 / T)
    local ty1, ty2 = math.floor(r1 / T), math.floor(r2 / T)
    local ty
    for ty = ty1, ty2 do
        local tx
        for tx = tx1, tx2 do
            if InTileRange(tx, ty) then
                BL.dirty[Key(tx, ty)] = { tx = tx, ty = ty }
            end
        end
    end
end
-- 以某格为中心、按半径标记脏瓦片
local function MarkArea(col, row, radius)
    if radius == nil or radius < 0 then radius = 0 end
    MarkAreaRect(col - radius, row - radius, col + radius, row + radius)
end
-- 方块类型对应的光源亮度（0 = 不是光源）
local function SourceLevel(bt)
    if bt == nil or bt == 0 then return 0 end
    local names = BL.names
    if type(names) ~= "table" then return 0 end
    local nm = names[bt]
    if nm == nil then return 0 end
    local lv = tonumber(BL.sources ~= nil and BL.sources[nm] or nil)
    if lv == nil or lv <= 0 then return 0 end
    lv = math.floor(lv)
    if lv > BL.maxLevel then lv = BL.maxLevel end
    if lv < 1 then lv = 1 end
    return lv
end
-- 亮度按衰减算出的最大格距
local function ReachOf(lv)
    local fo = BL.falloff
    if fo == nil or fo <= 0 then fo = 1 end
    return math.max(1, math.ceil(lv / fo))
end
-- 生成静态光源项；不是光源返回 nil
local function MakeEntry(idx, col, row, bt)
    local lv = SourceLevel(bt)
    if lv <= 0 then return nil end
    return { idx = idx, col = col, row = row, level = lv, reach = ReachOf(lv) }
end
-- 静态光源按方块索引升序排列：二分查找
local function StaticFind(list, idx)
    local lo, hi = 1, #list
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local v = list[mid].idx
        if v == idx then return mid elseif v < idx then lo = mid + 1 else hi = mid - 1 end
    end
    return nil, lo
end
-- 增删改一个静态光源项；返回活动光源列表是否需要重建
local function StaticUpdate(idx, col, row, bt)
    local list = BL.staticList
    local pos, at = StaticFind(list, idx)
    local entry = MakeEntry(idx, col, row, bt)
    local changed = false -- 活动光源列表是否需要重建
    if entry == nil then
        if pos ~= nil then
            table.remove(list, pos)
            BL.staticByIdx[idx] = nil
            changed = true
        end
    else
        local old = pos ~= nil and list[pos] or nil
        if old ~= nil then
            if old.level ~= entry.level then changed = true end
            list[pos] = entry
        else
            table.insert(list, at, entry)
            changed = true
        end
        BL.staticByIdx[idx] = entry
    end
    return changed
end
-- 把动态光源列表规范化为格坐标 + 亮度
local function NormalizeDynamic(cols, rows)
    local out = {}
    local raw = BL.dynamic
    if type(raw) ~= "table" then return out end
    local i
    for i = 1, #raw do
        local e = raw[i]
        if type(e) == "table" then
            local dc, dr, dl = tonumber(e.col), tonumber(e.row), tonumber(e.level)
            if dc ~= nil and dr ~= nil and dl ~= nil and dl > 0 then
                local col, row = math.floor(dc), math.floor(dr)
                if col >= 0 and row >= 0 and col < cols and row < rows then
                    local lv = math.floor(dl)
                    if lv < 1 then lv = 1 elseif lv > BL.maxLevel then lv = BL.maxLevel end
                    out[#out + 1] = { col = col, row = row, level = lv }
                end
            end
        end
    end
    return out
end
-- 两份动态光源列表是否完全一致
local function SameDyn(a, b)
    if a == nil or b == nil then return false end
    if #a ~= #b then return false end
    local i
    for i = 1, #a do
        local x, y = a[i], b[i]
        if x.col ~= y.col or x.row ~= y.row or x.level ~= y.level then return false end
    end
    return true
end
-- 重建活动光源与空间桶：静态优先、同格取最高等级、最多 MaxSources 格
local function BuildBuckets()
    local active = {}
    local byCell = {}
    local count = 0
    local limit = BL.maxSources or 512
    local list = BL.staticList
    local i
    for i = 1, #list do
        if count >= limit then break end
        local s = list[i]
        count = count + 1
        active[count] = { idx = s.idx, col = s.col, row = s.row, level = s.level, reach = s.reach }
        byCell[s.col * BL.rows + s.row] = count
    end
    local dyn = BL.dynNorm
    if type(dyn) == "table" then
        for i = 1, #dyn do
            if count >= limit then break end
            local d = dyn[i]
            local ck = d.col * BL.rows + d.row
            local pi = byCell[ck]
            if pi ~= nil then
                local prev = active[pi]
                if d.level > prev.level then
                    active[pi] = { idx = prev.idx, col = prev.col, row = prev.row, level = d.level, reach = ReachOf(d.level) }
                end
            else
                count = count + 1
                active[count] = { col = d.col, row = d.row, level = d.level, reach = ReachOf(d.level) }
                byCell[ck] = count
            end
        end
    end
-- 比较新旧活动光源：只标记真正增删或亮度变化的区域
    local old = BL.active or {}
    local oldMap = {}
    for i = 1, #old do
        local s = old[i]
        oldMap[s.col * BL.rows + s.row] = s
    end
    local maxReach = 1
    for i = 1, count do
        local s = active[i]
        local prev = oldMap[s.col * BL.rows + s.row]
        if prev == nil or prev.level ~= s.level then
            MarkArea(s.col, s.row, s.reach)
        end
        if s.reach > maxReach then maxReach = s.reach end
        oldMap[s.col * BL.rows + s.row] = nil
    end
    local s
    for _, s in pairs(oldMap) do
        MarkArea(s.col, s.row, s.reach)
    end
    BL.active = active
    BL.maxReach = maxReach
    local buckets = {}
    local T = LG.T
    for i = 1, count do
        local src = active[i]
        local k = Key(math.floor(src.col / T), math.floor(src.row / T))
        local b = buckets[k]
        if b == nil then
            b = {}
            buckets[k] = b
        end
        b[#b + 1] = src
    end
    BL.buckets = buckets
end
-- 单个光源在指定瓦片内按欧氏距离衰减投射，路径遮挡读取当前镜像
local function StampTile(tile, s)
    local T = LG.T
    local cols, rows = BL.cols, BL.rows
    local names, transparent = BL.names, BL.transparent
    if type(names) ~= "table" then names = {} end
    if type(transparent) ~= "table" then transparent = {} end
    local hidden = BL.hidden
    local cells = tile.cells
    local c0, r0, level, reach = s.col, s.row, s.level, s.reach
    local falloff, maxL = BL.falloff, BL.maxLevel
    local tx0, ty0 = tile.tx * T, tile.ty * T
    local c1, c2 = math.max(c0 - reach, tx0), math.min(c0 + reach, tx0 + T - 1, cols - 1)
    local r1, r2 = math.max(r0 - reach, ty0), math.min(r0 + reach, ty0 + T - 1, rows - 1)
    local c
    for c = c1, c2 do
        local dc = c - c0
        local dc2 = dc * dc
        local r
        for r = r1, r2 do
            local lv = 0
            if c == c0 and r == r0 then
                lv = level
            else
                local dr = r - r0
                lv = math.ceil(level - math.sqrt(dc2 + dr * dr) * falloff - 1e-6)
                if lv < 1 then lv = 0 elseif lv > maxL then lv = maxL end
            end
            if lv > 0 then
                local li = (r - ty0) * T + (c - tx0) + 1
                if lv > (cells[li] or 0) then
                    if c == c0 and r == r0 then
                        cells[li] = lv
                    else
                        local dc0, dr0 = c - c0, r - r0
                        local adc, adr = math.abs(dc0), math.abs(dr0)
                        local sc, sr = dc0 >= 0 and 1 or -1, dr0 >= 0 and 1 or -1
                        local err, cc, rr = adc - adr, c0, r0
                        local clear = true
                        while true do
                            local e2 = err * 2
                            if e2 > -adr then err = err - adr; cc = cc + sc end
                            if e2 < adc then err = err + adc; rr = rr + sr end
                            if cc == c and rr == r then break end
                            local bt = Store.At(cc, rr)
                            local pass = false
                            if bt == 0 then
                                local hc = hidden ~= nil and hidden[cc] or nil
                                pass = not (type(hc) == "table" and hc[rr] == true)
                            else
                                local nm = names[bt]
                                pass = nm ~= nil and transparent[nm] == true
                            end
                            if not pass then clear = false; break end
                        end
                        if clear then cells[li] = lv end
                    end
                end
            end
        end
    end
end
-- 重算一个瓦片的光照值；返回是否有变化
local function RecomputeTile(tx, ty)
    local T = LG.T
    local key = Key(tx, ty)
    local oldTile = BL.tiles[key]
    local old = oldTile ~= nil and oldTile.cells or nil
    local fresh = {}
    local buckets = BL.buckets
    local radiusTiles = math.ceil((BL.maxReach or 1) / T)
    local tx0, ty0 = tx * T, ty * T
    local dy, dx
    for dy = -radiusTiles, radiusTiles do
        local nty = ty + dy
        if nty >= 0 and nty < BL.tileRows then
            for dx = -radiusTiles, radiusTiles do
                local ntx = tx + dx
                if ntx >= 0 and ntx < BL.tileCols then
                    local list = buckets[Key(ntx, nty)]
                    if list ~= nil then
                        local i
                        for i = 1, #list do
                            local s = list[i]
                            if s.col + s.reach >= tx0 and s.col - s.reach <= tx0 + T - 1
                                and s.row + s.reach >= ty0 and s.row - s.reach <= ty0 + T - 1 then
                                StampTile({ tx = tx, ty = ty, cells = fresh }, s)
                            end
                        end
                    end
                end
            end
        end
    end
    local changed = false
    local nonzero = false
    local i
    for i = 1, T * T do
        local nv = fresh[i] or 0
        if nv ~= 0 then nonzero = true end
        if old ~= nil then
            if (old[i] or 0) ~= nv then changed = true end
        elseif nv ~= 0 then
            changed = true
        end
    end
    if changed then
        if oldTile == nil then oldTile = { tx = tx, ty = ty, cells = fresh } end
        oldTile.cells = fresh
        if nonzero then BL.tiles[key] = oldTile else BL.tiles[key] = nil end
    end
    return changed, nonzero
end
-- 校验配置 / 处理增量变化，返回当前是否可刷新
local function EnsureReady()
    if BL == nil then return false end
    if BL.enabled ~= true then
        if BL.watcher ~= nil then Store.Drain(BL.watcher) end
        if BL.ready == true then
            BL.ready = false
            BL.tiles = {}
            BL.dirty = {}
            BL.active = {}
            BL.buckets = {}
            BL.staticList = {}
            BL.staticByIdx = {}
            BL.dynPrev = {}
            LG.changedTiles = {}
            LG.resetCount = LG.resetCount + 1
            BL.version = (BL.version or 0) + 1
        end
        if #BL.dynNorm > 0 then BL.dynNorm = {} end
        return false
    end
    local cols = tonumber(Grid ~= nil and Grid.columns or 0) or 0
    local rows = tonumber(Grid ~= nil and Grid.rows or 0) or 0
    if cols < 1 or rows < 1 then return false end
    local Render = RenderNow()
    local names = BL.names -- 方块名索引
    local hidden = nil
    local hiddenRev = nil
    if type(Render) == "table" then
        if type(Render.name) == "table" then names = Render.name end
        if type(Render.hidden) == "table" then hidden = Render.hidden end
        hiddenRev = Render.hiddenRev
    end
    local T = LG.T
    local tileCols, tileRows = math.ceil(cols / T), math.ceil(rows / T)
    local configChanged = false
    if BL.forceReset == true or BL.ready ~= true then configChanged = true end
    if BL.cols ~= cols or BL.rows ~= rows then configChanged = true end
    if BL.tileCols ~= tileCols or BL.tileRows ~= tileRows then configChanged = true end
    if BL.maxLevel ~= BL.prevMax or BL.falloff ~= BL.prevFalloff or BL.maxSources ~= BL.prevMaxSources then configChanged = true end
    if BL.namesRef ~= names or BL.sourcesRef ~= BL.sources or BL.transparentRef ~= BL.transparent then configChanged = true end
    if BL.hiddenRev ~= hiddenRev then configChanged = true end
    BL.cols = cols
    BL.rows = rows
    BL.tileCols = tileCols
    BL.tileRows = tileRows
    BL.tileStride = tileCols + 2
    BL.prevMax = BL.maxLevel
    BL.prevFalloff = BL.falloff
    BL.prevMaxSources = BL.maxSources
    BL.namesRef = names
    BL.sourcesRef = BL.sources
    BL.transparentRef = BL.transparent
    BL.names = names
    BL.hidden = hidden
    BL.hiddenRev = hiddenRev
    local events = nil
    if BL.watcher ~= nil and type(Store) == "table" and type(Store.Drain) == "function" then
        events = Store.Drain(BL.watcher)
    else
        local rev = type(Store) == "table" and tonumber(Store.rev) or 0
        if BL.lastRev == nil or BL.lastRev ~= rev then events = nil else events = {} end
        BL.lastRev = rev
    end
    local dyn = BL.dynamic == BL.dynNorm and not configChanged and BL.dynNorm or NormalizeDynamic(cols, rows) -- 仅规范化新输入
    local dynChanged = not SameDyn(BL.dynPrev, dyn)
    if configChanged or events == nil or BL.ready ~= true then
        BL.forceReset = false
        BL.tiles = {}
        BL.dirty = {}
        BL.active = {}
        BL.buckets = {}
        BL.staticList = {}
        BL.staticByIdx = {}
        LG.changedTiles = {}
        LG.resetCount = LG.resetCount + 1
        BL.version = (BL.version or 0) + 1
        BL.dynPrev = dyn
        BL.dynNorm = dyn
        BL.dynamic = dyn
        local list = {}
        if type(Store) == "table" and type(Store.type) == "table" then
            local stride = tonumber(Store.stride) or rows
            if stride < 1 then stride = rows end
            local idx, bt
            for idx, bt in pairs(Store.type) do
                local lv = SourceLevel(bt)
                if lv > 0 then
                    local col = math.floor((idx - 1) / stride)
                    local row = (idx - 1) - col * stride
                    if col >= 0 and row >= 0 and col < cols and row < rows then
                        list[#list + 1] = { idx = idx, col = col, row = row, level = lv, reach = ReachOf(lv) }
                    end
                end
            end
            table.sort(list, function(a, b) return a.idx < b.idx end)
        end
        BL.staticList = list
        BL.staticByIdx = {}
        local i
        for i = 1, #list do BL.staticByIdx[list[i].idx] = list[i] end
        BL.ready = true
        BuildBuckets()
        return true
    end
    if dynChanged then
        local oldDyn = BL.dynPrev or {}
        local i
        for i = 1, #oldDyn do
            local d = oldDyn[i]
            MarkArea(d.col, d.row, ReachOf(d.level))
        end
        for i = 1, #dyn do
            local d = dyn[i]
            MarkArea(d.col, d.row, ReachOf(d.level))
        end
        BL.dynPrev = dyn
    end
    BL.dynNorm = dyn
    BL.dynamic = dyn
    local staticChanged = dynChanged
    local maxReach = math.max(1, math.ceil((BL.maxLevel or 1) / ((BL.falloff or 1))))
    if type(events) == "table" then
        local stride = tonumber(Store ~= nil and Store.stride or rows) or rows
        if stride < 1 then stride = rows end
        local i
        for i = 1, #events do
            local ev = events[i]
            local col, row = tonumber(ev.col), tonumber(ev.row)
            if col ~= nil and row ~= nil then
                local count = tonumber(ev.count) or 1
                local newT = tonumber(ev.new) or 0
                if ev.count ~= nil then
                    local r
                    for r = row, row + count - 1 do
                        local idx = col * stride + r + 1
                        if StaticUpdate(idx, col, r, newT) then staticChanged = true end
                    end
                    MarkAreaRect(col - maxReach, row - maxReach, col + maxReach, row + count - 1 + maxReach)
                else
                    local oldT = tonumber(ev.old) or 0
                    if oldT ~= newT then
                        local idx = col * stride + row + 1
                        if StaticUpdate(idx, col, row, newT) then staticChanged = true end
                        MarkAreaRect(col - maxReach, row - maxReach, col + maxReach, row + maxReach)
                    end
                end
            end
        end
    end
    if staticChanged then BuildBuckets() end
    return true
end
-- 消化全部脏瓦片；返回光照版本是否发生变化
function LG.Refresh()
    if #LG.changedTiles > 0 then LG.changedTiles = {} end
    if not EnsureReady() then return false end
    local dirty = BL.dirty
    if dirty == nil or next(dirty) == nil then return false end
    BL.dirty = {}
    local keys = {}
    local k
    for k in pairs(dirty) do keys[#keys + 1] = k end
    table.sort(keys)
    local anyChanged = false
    local i
    for i = 1, #keys do
        local d = dirty[keys[i]]
        local changed = RecomputeTile(d.tx, d.ty)
        if changed then
            anyChanged = true
            LG.changedTiles[#LG.changedTiles + 1] = { tx = d.tx, ty = d.ty }
        end
    end
    if anyChanged then BL.version = (BL.version or 0) + 1 end
    return anyChanged
end
-- 取某格光照等级（0 = 无光）
function LG.LevelAt(col, row)
    if BL == nil or BL.ready ~= true then return 0 end
    if col < 0 or row < 0 or col >= BL.cols or row >= BL.rows then return 0 end
    local T = LG.T
    local tx, ty = math.floor(col / T), math.floor(row / T)
    local tile = BL.tiles[ty * BL.tileStride + tx]
    if tile == nil then return 0 end
    return tile.cells[(row - ty * T) * T + (col - tx * T) + 1] or 0
end
-- 把受光格按连续行游程纵向合并成世界坐标矩形，可裁剪到任意视野
function LG.HoleRects(vx1, vy1, vx2, vy2)
    local out = {}
    if BL == nil or BL.enabled ~= true or BL.cols < 1 or BL.rows < 1 then return out end
    local T = LG.T
    local cols, rows = BL.cols, BL.rows
    local c1, c2, r1, r2 = 0, cols - 1, 0, rows - 1
    if vx1 ~= nil then
        local cell = tonumber(Grid.cellSize) or 0
        if cell <= 0 then return out end
        local ox, oy = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0
        c1 = math.max(0, math.floor((vx1 - ox) / cell + 0.01))
        c2 = math.min(cols - 1, math.ceil((vx2 - ox) / cell - 0.01) - 1)
        r1 = math.max(0, math.floor((vy1 - oy) / cell + 0.01))
        r2 = math.min(rows - 1, math.ceil((vy2 - oy) / cell - 0.01) - 1)
    end
    if c2 < c1 or r2 < r1 then return out end
    local active = {}
    local boxes = {}
    local r, c, tx, ty, tile, cellV
    for r = r1, r2 do
        local nextActive = {}
        c = c1
        ty = math.floor(r / T)
        local rowOff = (r - ty * T) * T
        while c <= c2 do
            tx = math.floor(c / T)
            tile = BL.tiles[ty * BL.tileStride + tx]
            if tile == nil then
                c = (tx + 1) * T
            else
                cellV = tile.cells[rowOff + (c - tx * T) + 1] or 0
                if cellV <= 0 then
                    c = c + 1
                else
                    local start = c
                    c = c + 1
                    while c <= c2 do
                        local tx2 = math.floor(c / T)
                        local t2 = tile
                        if tx2 ~= tx then t2 = BL.tiles[ty * BL.tileStride + tx2] end
                        if t2 == nil then break end
                        if (t2.cells[rowOff + (c - tx2 * T) + 1] or 0) <= 0 then break end
                        c = c + 1
                    end
                    local endc = c - 1
                    local key = start * 1048576 + endc
                    local box = active[key]
                    if box ~= nil then
                        box.r2 = r
                    else
                        box = { c1 = start, c2 = endc, r1 = r, r2 = r }
                        boxes[#boxes + 1] = box
                    end
                    nextActive[key] = box
                end
            end
        end
        active = nextActive
    end
    local ox, oy, cell = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0, tonumber(Grid.cellSize) or 0
    if cell <= 0 then return out end
    local i
    for i = 1, #boxes do
        local b = boxes[i]
        out[#out + 1] = { x1 = ox + b.c1 * cell, y1 = oy + b.r1 * cell,
            x2 = ox + (b.c2 + 1) * cell, y2 = oy + (b.r2 + 1) * cell }
    end
    return out
end
-- 绑定外部光照状态表并返回同一个 BL 对象
function LG.Attach(b)
    BL = b
    LG.BL = b
    b.tiles = {}
    b.dirty = {}
    b.staticList = {}
    b.staticByIdx = {}
    b.dynPrev = {}
    b.dynNorm = {}
    b.active = {}
    b.buckets = {}
    b.tileCols = 0
    b.tileRows = 0
    b.tileStride = 0
    b.maxReach = 1
    b.prevMax = nil
    b.prevFalloff = nil
    b.prevMaxSources = nil
    b.namesRef = nil
    b.sourcesRef = nil
    b.transparentRef = nil
    b.hiddenRev = nil
    b.version = b.version or 0
    if type(Store) == "table" and type(Store.Watch) == "function" then
        if MCFBlocks.lightStoreWatch == nil then MCFBlocks.lightStoreWatch = Store.Watch() end
        b.watcher = MCFBlocks.lightStoreWatch
    else
        b.watcher = nil
    end
    b.forceReset = true
    b.ready = false
    LG.map = setmetatable({}, { __index = function(_, idx)
        if BL == nil or BL.ready ~= true or BL.rows < 1 then return 0 end
        local col = math.floor(idx / BL.rows)
        local row = idx - col * BL.rows
        return LG.LevelAt(col, row)
    end })
    b.map = LG.map
    return b
end
-- 当前活动光源数量
function LG.ActiveCount()
    return BL ~= nil and #(BL.active or {}) or 0
end
-- 当前有光瓦片数量
function LG.TileCount()
    local n = 0
    if BL == nil or BL.tiles == nil then return 0 end
    local _
    for _ in pairs(BL.tiles) do n = n + 1 end
    return n
end
return LG
