-- structure/04_place.lua —— 结构放置：边界裁剪、占用检查、写通道选择
-- 生成期走确定性写（不广播，随整张地形一起进存档）；
-- 运行期走 mcf_blocks_grow 广播（与树木同一套"先到先得"语义）。
local Place = {}
Structure.Place = Place
-- 岩层白名单：cell[4] 只允许这两种值，别把"角色"当成岩层写进方块表
local LAYER_OK = { stone = true, deepslate = true, dirt = true }
function Place.CleanLayer(layer)
    if type(layer) == "string" and LAYER_OK[layer] == true then return layer end
    return nil
end
-- 展开 + 边界裁剪：返回 cells（已按 clamp 规则处理）、是否整体放弃
function Place.BuildCells(def, baseCol, baseRow, dir)
    local variant, variantIdx = Structure.Stamp.PickVariant(def, baseCol, baseRow)
    local mirrored = Structure.Stamp.PickMirror(def, baseCol, baseRow)
    local cells = Structure.Stamp.Expand(def, baseCol, baseRow, dir, variant, mirrored)
    if cells == nil then return nil, false, variantIdx, mirrored end
    local GridGrid = Grid.Grid
    local kept = {}
    local dropped = 0
    local i
    for i = 1, #cells do
        local cell = cells[i]
        if GridGrid.InRange(cell[1], cell[2]) then
            kept[#kept + 1] = cell
        else
            dropped = dropped + 1
        end
    end
    if dropped > 0 and def.clamp ~= true then
-- 不裁剪就必须整棵放弃：半个结构比没有结构更糟
        return nil, true, variantIdx, mirrored
    end
    if #kept == 0 then return nil, false, variantIdx, mirrored end
    return kept, false, variantIdx, mirrored
end
-- 把方块名解析成 id；未注册的名字返回 0（调用方跳过该格）
local function ResolveIds(cells)
    local out = {}
    local i
    for i = 1, #cells do
        local cell = cells[i]
        local def = Blocks.byName and Blocks.byName[cell[3]]
        local id = def and tonumber(def.id) or 0
        if id > 0 then
            out[#out + 1] = { cell[1], cell[2], id, Place.CleanLayer(cell[4]) }
        end
    end
    return out
end
-- 放置一个结构：返回 { placed, cells, dropped, variant, mirrored }
-- 写入通道由参数决定：broadcast = true 走广播（运行期），否则直接写（生成期）
function Place.Stamp(def, baseCol, baseRow, dir, broadcast)
    if type(def) ~= "table" then return { placed = 0 } end
    local cells, abandoned, variantIdx, mirrored = Place.BuildCells(def, baseCol, baseRow, dir)
    if cells == nil then
        return { placed = 0, abandoned = abandoned == true, variant = variantIdx, mirrored = mirrored }
    end
    local resolved = ResolveIds(cells)
    if #resolved == 0 then return { placed = 0, variant = variantIdx, mirrored = mirrored } end
    local placed = 0
    if broadcast == true and Grid.Actions ~= nil
        and type(Grid.Actions.Grow) == "function" then
-- 运行期：交给广播通道，全端同帧落地
        local ok, n = MCF_Invoke(Grid.Actions.Grow, resolved)
        if ok then placed = tonumber(n) or 0 end
    else
        local i
        for i = 1, #resolved do
            local cell = resolved[i]
            if Blocks.Place(cell[1], cell[2], cell[3], cell[4]) then
                placed = placed + 1
            end
        end
    end
    return {
        placed = placed, cells = resolved, total = #resolved,
        variant = variantIdx, mirrored = mirrored,
    }
end
-- 该结构在指定列上是否允许落点（间距 + 纵向行带）
function Place.AllowedAt(def, col, row, lastCol)
    if def.chance ~= nil and def.chance <= 0 then return false end
    if def.minGap ~= nil and def.minGap > 0 and lastCol ~= nil then
        if col - lastCol < def.minGap then return false end
    end
    local band = def.rowBand
    if type(band) == "table" and type(band[1]) == "number" and type(band[2]) == "number" then
        local rows = Grid.Grid.rows
        if type(rows) == "number" and rows > 1 then
-- 与 generate.lua 的 RatioOf 同构：比例 0 = 天空侧
            local sign = (type(Terrain) == "table" and type(Terrain.Sample) == "table"
                and tonumber(Terrain.Sample.skyStep) == 1) and 1 or -1
            local zero = (sign > 0) and ((rows - 1) - row) or row
            local ratio = zero / (rows - 1)
            if ratio < band[1] or ratio > band[2] then return false end
        end
    end
    return true
end
