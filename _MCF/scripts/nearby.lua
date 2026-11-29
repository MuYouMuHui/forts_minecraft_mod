--  grid/nearby.lua —— 鼠标附近网格线（越远越淡）
Grid.Nearby = {}
local Config = Grid.config
local Util = Grid.Utils
local Lines = Grid.Lines
-- 本帧实际画了多少条 / 上一帧的数量（隔帧重画时沿用）
Grid.Nearby.LineCount = 0
Grid.Nearby.lastCount = 0
-- 隔帧重画的计数器，必须从 1 开始（否则 every = 1 时第一帧会漏画）
Grid.Nearby.frameTick = 1
-- 本帧采用的抽稀步长
Grid.Nearby.Skip = 1
-- 颜色档位缓存
Grid.Nearby.colourCache = nil
Grid.Nearby.cacheSteps = 0
Grid.Nearby.cacheBoost = -1
Grid.Nearby.cacheSpec = nil
-- 半径（世界单位）
local function Radius()
    local GridGrid = Grid.Grid
    if Config.NearbyRadiusInCells then
        local cells = Config.NearbyRadiusCells
        if not Util.IsFinite(cells) or cells <= 0 then cells = 4 end
        return cells * GridGrid.cellSize
    end
    local value = Config.NearbyRadius
    if not Util.IsFinite(value) or value <= 0 then return 1600 end
    return value
end
-- 衰减曲线：t = 距离 / 半径，返回 0（中心）~ 1（边缘）
local function Fade(t)
    if t >= 1 then return 1 end
    if t < 0 then t = 0 end
    local power = Config.NearbyFadePower
    if not Util.IsFinite(power) or power <= 0 then power = 1 end
    local value = t ^ power
    local gamma = Config.NearbyFadeGamma
    if Util.IsFinite(gamma) and gamma > 0 and gamma ~= 1 then
        value = value ^ gamma
    end
    return value
end
-- 预构造透明度档位，避免每帧构造上千个 Colour 对象
local function BuildColourCache()
    local steps = Config.NearbyAlphaSteps
    if not Util.IsFinite(steps) then steps = 16 end
    steps = Util.Clamp(math.floor(steps + 0.5), 2, 64)
    local boost = Config.NearbyCentreBoost
    if not Util.IsFinite(boost) then boost = 0 end
    boost = Util.Clamp(boost, 0, 1)
    local spec = Config.NearbyColour
    if Grid.Nearby.colourCache ~= nil
        and Grid.Nearby.cacheSteps == steps
        and Grid.Nearby.cacheBoost == boost
        and Grid.Nearby.cacheSpec == spec then
        return true
    end
    local maxAlpha = 255
    if type(spec) == "table" and Util.IsFinite(spec.a) then maxAlpha = spec.a end
    local cache = {}
    for i = 0, steps - 1 do
        local ratio = i / (steps - 1)
-- 中心加亮只作用最顶上一档，避免整体发白
        if boost > 0 and i == steps - 1 then ratio = ratio + (1 - ratio) * boost end
        local alpha = maxAlpha * ratio
        if alpha > 0 then cache[i] = Lines.MakeColour(spec, alpha) end
    end
    Grid.Nearby.colourCache = cache
    Grid.Nearby.cacheSteps = steps
    Grid.Nearby.cacheBoost = boost
    Grid.Nearby.cacheSpec = spec
    return cache[steps - 1] ~= nil
end
-- t -> 颜色；返回 nil = 这一档完全透明，不画
local function ColourFor(t)
    local cache = Grid.Nearby.colourCache
    if cache == nil then return nil end
    local steps = Grid.Nearby.cacheSteps
    if steps < 2 then return nil end
    local ratio = 1 - Util.Clamp(t, 0, 1)
    local minAlpha = Config.NearbyMinAlpha
    if Util.IsFinite(minAlpha) and minAlpha > 0 and ratio < minAlpha then
        ratio = Util.Clamp(minAlpha, 0, 1)
    end
    local step = math.floor(ratio * (steps - 1) + 0.5)
    step = Util.Clamp(step, 0, steps - 1)
    local colour = cache[step]
    if colour == nil and Config.NearbyClampFade then colour = cache[0] end
    return colour
end
-- 画一小段：按线段中点到鼠标的距离取透明度
local function DrawPiece(x1, y1, x2, y2, mx, my, radius, z, duration)
    local px = (x1 + x2) * 0.5
    local py = (y1 + y2) * 0.5
    local dx, dy = px - mx, py - my
    local dist = math.sqrt(dx * dx + dy * dy)
    local colour = ColourFor(Fade(dist / radius))
    if colour == nil then return true end
    return Lines.Spawn(x1, y1, x2, y2, colour, z, duration)
end
-- 渲染帧调用：画鼠标附近网格线 + 当前格高亮
function Grid.Nearby.Draw(timeDelta)
    Grid.Nearby.LineCount = 0
    Grid.Nearby.Skip = 1
    if not Config.DrawEnabled or not Config.NearbyEnabled then
        Grid.Nearby.lastCount = 0
        return
    end
    local GridGrid = Grid.Grid
    if not GridGrid.IsReady() then
        Grid.Nearby.lastCount = 0
        return
    end
-- 隔帧重画：上一帧的线还没到寿命，画面不会闪
    local every = Config.NearbyUpdateEvery
    if not Util.IsFinite(every) or every < 1 then every = 1 end
    every = math.floor(every + 0.5)
    Grid.Nearby.frameTick = (Grid.Nearby.frameTick % every) + 1
    if Grid.Nearby.frameTick ~= 1 then
        Grid.Nearby.LineCount = Grid.Nearby.lastCount
        return
    end
    local mx, my = GridGrid.MouseWorld()
    if mx == nil then
        Grid.Nearby.lastCount = 0
        return
    end
    local size = GridGrid.cellSize
    local originX, originY = GridGrid.originX, GridGrid.originY
    local worldMinX = originX
    local worldMaxX = originX + GridGrid.columns * size
    local worldMinY = originY
    local worldMaxY = originY + GridGrid.rows * size
    local radius = Radius()
-- 鼠标离网格太远就不画了
    if mx + radius < worldMinX or mx - radius > worldMaxX then
        Grid.Nearby.lastCount = 0
        return
    end
    if my + radius < worldMinY or my - radius > worldMaxY then
        Grid.Nearby.lastCount = 0
        return
    end
    if not BuildColourCache() then
        Util.ErrorRate("nearby_colour", "Colour is not available")
        Grid.Nearby.lastCount = 0
        return
    end
    local budget = Config.NearbyMaxLines
    Lines.Begin(budget)
-- 每条线切成几段做渐隐（段数越多越平滑，也越费）
    local segments = Config.NearbySegments
    if not Util.IsFinite(segments) or segments < 1 then segments = 6 end
    segments = math.floor(segments + 0.5)
-- 圆的包围盒换算成线索引（线索引 0..columns）
    local firstCol = Util.Clamp(math.floor((mx - radius - originX) / size), 0, GridGrid.columns)
    local lastCol = Util.Clamp(math.floor((mx + radius - originX) / size) + 1, 0, GridGrid.columns)
    local firstRow = Util.Clamp(math.floor((my - radius - originY) / size), 0, GridGrid.rows)
    local lastRow = Util.Clamp(math.floor((my + radius - originY) / size) + 1, 0, GridGrid.rows)
-- 抽稀：线数 x 段数超预算就加大步长
    local skip = 1
    if Config.NearbyAutoSkip then
        skip = Lines.PickSkip(firstCol, lastCol, firstRow, lastRow,
            budget, Config.NearbyMaxSkip, segments)
    end
    Grid.Nearby.Skip = skip
    local z = Config.NearbyZ
    local duration = Config.NearbyDuration
    local exhausted = false
-- 竖线：按圆裁短，再切段渐隐
    for col = firstCol, lastCol do
        if skip <= 1 or col % skip == 0 then
            local x = originX + col * size
            local dx = x - mx
            if math.abs(dx) < radius then
                local half = math.sqrt(radius * radius - dx * dx)
                local y1 = math.max(my - half, worldMinY)
                local y2 = math.min(my + half, worldMaxY)
                if y2 > y1 then
                    local step = (y2 - y1) / segments
                    for s = 0, segments - 1 do
                        local a = y1 + s * step
                        local b = a + step
                        if not DrawPiece(x, a, x, b, mx, my, radius, z, duration) then
                            exhausted = true
                            break
                        end
                    end
                end
            end
        end
        if exhausted then break end
    end
-- 横线：同上
    if not exhausted then
        for row = firstRow, lastRow do
            if skip <= 1 or row % skip == 0 then
                local y = originY + row * size
                local dy = y - my
                if math.abs(dy) < radius then
                    local half = math.sqrt(radius * radius - dy * dy)
                    local x1 = math.max(mx - half, worldMinX)
                    local x2 = math.min(mx + half, worldMaxX)
                    if x2 > x1 then
                        local step = (x2 - x1) / segments
                        for s = 0, segments - 1 do
                            local a = x1 + s * step
                            local b = a + step
                            if not DrawPiece(a, y, b, y, mx, my, radius, z, duration) then
                                exhausted = true
                                break
                            end
                        end
                    end
                end
            end
        end
    end
-- 鼠标所在格高亮：不受预算约束，必须画出来。
--  方块选框（grid/selection.lua）已经在可挖方块上画了黑/彩边框时让位，
--  避免黄色框和选框叠在一起看不清。
    local selectionActive = Grid.Selection ~= nil and Grid.Selection.active == true
    if Config.NearbyHighlightCell and not selectionActive then
        local mcol, mrow = GridGrid.CellFromWorld(mx, my)
        if mcol ~= nil then
            local highlight = Lines.MakeColour(Config.NearbyHighlightColour)
            if highlight ~= nil then
                local cx, cy = GridGrid.WorldCellCorner(mcol, mrow)
                local hx, hy = cx + size, cy + size
                local saved = Lines.Budget
                Lines.Budget = math.huge
                Lines.Spawn(cx, cy, hx, cy, highlight, z, duration)
                Lines.Spawn(hx, cy, hx, hy, highlight, z, duration)
                Lines.Spawn(hx, hy, cx, hy, highlight, z, duration)
                Lines.Spawn(cx, hy, cx, cy, highlight, z, duration)
                Lines.Budget = saved
            end
        end
    end
    Grid.Nearby.LineCount = Lines.Count
    Grid.Nearby.lastCount = Lines.Count
end
