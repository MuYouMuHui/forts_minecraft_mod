--  grid/draw.lua —— 全图网格线
--  只画当前视野内的线：几千格的地图整图铺满会有上万条线，
--  按视野裁剪后通常只有一两百条。
--  每条线都是整条拉的，不是逐格画小段，所以线数 = 列数 + 行数，
--  缩到最小也压得住，不会出现缺条或错位。
Grid.Draw = {}
local Config = Grid.config
local Util = Grid.Utils
local Lines = Grid.Lines
-- 本帧实际画了多少条（给读数面板看）
Grid.Draw.LineCount = 0
-- 本帧采用的抽稀步长（1 = 不抽稀）
Grid.Draw.Skip = 1
-- 渲染帧调用：画全图网格线
function Grid.Draw.Draw(timeDelta)
    Grid.Draw.LineCount = 0
    Grid.Draw.Skip = 1
    if not Config.DrawEnabled then return end
    if not Config.Visualize then return end
    local GridGrid = Grid.Grid
    if not GridGrid.IsReady() then return end
    local colour = Lines.MakeColour(Config.VisualizeColour)
    if colour == nil then
        Util.ErrorRate("spawnline", "SpawnLine or Colour is not available")
        return
    end
    local budget = Config.VisualizeMaxLines
    Lines.Begin(budget)
    local colFrom, colTo, rowFrom, rowTo = Lines.ViewExtents(Config.VisualizeCullPadding)
    if colTo < colFrom or rowTo < rowFrom then return end
-- 抽稀：列数 + 行数超预算就把步长加大，保证视野仍然铺满
    local skip = 1
    if Config.VisualizeAutoSkip then
        skip = Lines.PickSkip(colFrom, colTo, rowFrom, rowTo,
            budget, Config.VisualizeMaxSkip, 1)
    end
    Grid.Draw.Skip = skip
    local size = GridGrid.cellSize
    local originX, originY = GridGrid.originX, GridGrid.originY
    local duration, z = Config.VisualizeDuration, Config.VisualizeZ
-- 竖线连成一整条，从视野底边拉到顶边
    local yBottom = originY + rowFrom * size
    local yTop = originY + (rowTo + 1) * size
    for col = colFrom, colTo do
        if col == colTo or skip <= 1 or col % skip == 0 then
            local x = originX + col * size
            if not Lines.Spawn(x, yBottom, x, yTop, colour, z, duration) then break end
        end
    end
-- 横线连成一整条，从视野左边拉到右边
    local xLeft = originX + colFrom * size
    local xRight = originX + (colTo + 1) * size
    for row = rowFrom, rowTo do
        if row == rowTo or skip <= 1 or row % skip == 0 then
            local y = originY + row * size
            if not Lines.Spawn(xLeft, y, xRight, y, colour, z, duration) then break end
        end
    end
    Grid.Draw.LineCount = Lines.Count
end
