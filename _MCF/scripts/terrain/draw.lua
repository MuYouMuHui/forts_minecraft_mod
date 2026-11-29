--  terrain/draw.lua —— 地形轮廓绘制（顶点小叉 + 每格一段的地表线）
Terrain.Draw = {}
local Config = Terrain.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Lines = Grid.Lines
-- 本帧实际画了多少条轮廓线
Terrain.Draw.Count = 0
-- 一个十字叉，返回 false = 预算耗尽
local function DrawCross(cx, cy, half, colour, z, duration)
    if not Lines.Spawn(cx - half, cy - half, cx + half, cy + half, colour, z, duration) then
        return false
    end
    if not Lines.Spawn(cx - half, cy + half, cx + half, cy - half, colour, z, duration) then
        return false
    end
    return true
end
-- 一段线是否和视野矩形沾边（粗筛，够用）
local function InView(x1, y1, x2, y2, minX, minY, maxX, maxY)
    local lowX, highX = x1, x2
    if lowX > highX then lowX, highX = highX, lowX end
    local lowY, highY = y1, y2
    if lowY > highY then lowY, highY = highY, lowY end
    if highX < minX or lowX > maxX then return false end
    if highY < minY or lowY > maxY then return false end
    return true
end
-- 每物理帧（渲染帧）调一次
function Terrain.Draw.Frame(timeDelta)
    Terrain.Draw.Count = 0
    if not Config.DebugDraw then return end
    if not GridGrid.IsReady() then return end
    local sample = Terrain.Sample
    local vertexList = sample.vertexList
    local dashList = sample.dashList
    if #vertexList == 0 and #dashList == 0 then return end
    local z = Config.DrawZ
    if not Util.IsFinite(z) then z = -200 end
    local duration = Config.DrawDuration
    if not Util.IsFinite(duration) or duration <= 0 then duration = 0.25 end
    Lines.Begin(Config.DrawMaxLines)
-- 视野矩形（外扩 1 格）
    local colFrom, colTo, rowFrom, rowTo = Lines.ViewExtents(1)
    local size = GridGrid.cellSize
    local minX = GridGrid.originX + colFrom * size
    local maxX = GridGrid.originX + (colTo + 1) * size
    local minY = GridGrid.originY + rowFrom * size
    local maxY = GridGrid.originY + (rowTo + 1) * size
-- 1) 地表线
    local edgeColour = nil
    if Config.DebugEdges then edgeColour = Lines.MakeColour(Config.EdgeColour) end
    if edgeColour ~= nil then
        for _, piece in ipairs(dashList) do
            if InView(piece[1], piece[2], piece[3], piece[4], minX, minY, maxX, maxY) then
                if not Lines.Spawn(piece[1], piece[2], piece[3], piece[4],
                    edgeColour, z, duration) then
                    Terrain.Draw.Count = Lines.Count
                    return
                end
            end
        end
    end
-- 2) 顶点小叉（画在线的上面，所以放后面）
    local vertexColour = nil
    if Config.DebugVertices then vertexColour = Lines.MakeColour(Config.VertexColour) end
    if vertexColour ~= nil then
        local half = size * Config.VertexScale * 0.5
        if not Util.IsFinite(half) or half <= 0 then half = size * 0.14 end
        for _, point in ipairs(vertexList) do
            local cx, cy = point[1], point[2]
            if cx >= minX and cx <= maxX and cy >= minY and cy <= maxY then
                if not DrawCross(cx, cy, half, vertexColour, z, duration) then
                    Terrain.Draw.Count = Lines.Count
                    return
                end
            end
        end
    end
    Terrain.Draw.Count = Lines.Count
end
