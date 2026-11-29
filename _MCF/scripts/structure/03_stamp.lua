-- structure/03_stamp.lua —— 纯展开器：结构定义 + 落点 -> 格子列表
-- 这一层不写世界、不读世界，只做坐标换算，便于单测与复用（树木也走这里）
local Stamp = {}
Structure.Stamp = Stamp
-- 选变体：按落点做确定性抽取，同一格在任何机器上都选到同一个变体
function Stamp.PickVariant(def, col, row)
    local variants = def.variants
    if type(variants) ~= "table" or #variants == 0 then return nil, 1 end
    if #variants == 1 then return variants[1], 1 end
    local salt = (tonumber(def.salt) or 0) + 11
    local v = 0
    if type(GetRandomFloat) == "function" then
-- 用键控噪声而不是引擎随机流：重进对局时引擎不会恢复随机流
        local key = tostring(col) .. "#" .. tostring(row) .. "#" .. tostring(salt)
        local cache = Stamp.variantCache
        if cache == nil then cache = {}; Stamp.variantCache = cache end
        local cached = cache[key]
        if cached ~= nil then v = cached end
        if cached == nil then
            local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf structure variant")
            if ok and type(value) == "number" and value == value then v = value end
            cache[key] = v
        end
    end
    local idx = 1 + math.floor(v * #variants)
    if idx > #variants then idx = #variants end
    if idx < 1 then idx = 1 end
    return variants[idx], idx
end
-- 是否镜像：与变体选择用不同盐，避免两者相关
function Stamp.PickMirror(def, col, row)
    if def.mirror == false then return false end
    if type(GetRandomFloat) ~= "function" then return false end
    local salt = (tonumber(def.salt) or 0) + 17
    local key = tostring(col) .. "#" .. tostring(row) .. "#" .. tostring(salt)
    local cache = Stamp.mirrorCache
    if cache == nil then cache = {}; Stamp.mirrorCache = cache end
    local v = cache[key]
    if v == nil then
        local ok, value = MCF_Invoke(GetRandomFloat, 0, 1, "mcf structure mirror")
        v = (ok and type(value) == "number" and value == value) and value or 0.5
        cache[key] = v
    end
    return v < 0.5
end
-- 展开结构：返回 cells = { {col,row,blockId,layer}, ... }，以及是否镜像
-- dir：天空方向（+1 表示行号增大是向上，-1 相反）
function Stamp.Expand(def, baseCol, baseRow, dir, variant, mirrored)
    if type(def) ~= "table" then return nil end
    if variant == nil then variant = Stamp.PickVariant(def, baseCol, baseRow) end
    if type(variant) ~= "table" or type(variant.rows) ~= "table" then return nil end
    local rows = variant.rows
    local nRows = #rows
    if nRows == 0 then return nil end
    local width = variant.width
    if type(width) ~= "number" then
        width = 0
        local r
        for r = 1, nRows do
            local n = #tostring(rows[r])
            if n > width then width = n end
        end
    end
-- 锚点列：bottom = 最后一行水平中心；bottom-first = 最后一行首个非空格；center = 正中
    local anchor
    if def.anchor == "bottom-first" then
        local bottom = tostring(rows[nRows] or "")
        local found = nil
        local i
        for i = 1, #bottom do
            local ch = string.sub(bottom, i, i)
            if def.palette[ch] ~= nil then found = i; break end
        end
        anchor = found
    elseif def.anchor == "center" then
        anchor = math.floor(width / 2) + 1
    else
        anchor = math.floor(width / 2) + 1
    end
    if anchor == nil then return nil end
    local sign = (dir == 1) and 1 or -1
    local anchorCol = width - anchor + 1
    local cells = {}
    local r, i
    for r = 1, nRows do
        local line = tostring(rows[r])
        local y = baseRow + sign * (nRows - r)
        for i = 1, #line do
            local ch = string.sub(line, i, i)
            local entry = def.palette[ch]
            if entry ~= nil then
                local ci = i
                local ax = anchor
                if mirrored == true then
                    ci = width - i + 1
                    ax = anchorCol
                end
                cells[#cells + 1] = {
                    baseCol + (ci - ax), y, entry.block, entry.layer, ch,
                }
            end
        end
    end
    if #cells == 0 then return nil end
    return cells, mirrored == true
end
