-- structure/01_spec.lua —— 结构规格校验与归一化
-- 结构 = 一张字符画 + 一份"占位符 -> 方块名"调色板。
-- 调色板逐结构独立，所以不同拓展模组可以用同一批字符表达完全不同的方块。
Structure = {}
-- 每个结构必须声明 salt，且全表唯一：它是确定性落点 / 变体 / 镜像的唯一来源
Structure.salts = {}
-- 占位符白名单：字符画里除了空格以外的字符都必须是可打印 ASCII
local function ValidGlyph(ch)
    if ch == " " or ch == "." then return false end
    local byte = string.byte(ch)
    if byte == nil then return false end
    return byte > 32 and byte < 127
end
-- 校验并归一化一份结构声明；失败返回 nil + 原因
function Structure.Normalize(spec)
    if type(spec) ~= "table" then return nil, "not_table" end
    local key = spec.key
    if type(key) ~= "string" or key == "" or #key > 64 then return nil, "bad_key" end
    local dim = tonumber(spec.dim)
    if dim == nil or dim ~= dim or dim < 0 or dim > 255 or dim ~= math.floor(dim) then
        return nil, "bad_dim"
    end
    local salt = tonumber(spec.placement and spec.placement.salt or spec.salt)
    if salt == nil or salt ~= salt then return nil, "bad_salt" end
    salt = math.floor(salt)
    if salt < 0 or salt > 2147483000 then return nil, "bad_salt" end
    if Structure.salts[salt] ~= nil and Structure.salts[salt] ~= key then
        return nil, "salt_taken"
    end
    local palette = spec.palette
    if type(palette) ~= "table" then return nil, "bad_palette" end
-- 变体列表：单变体写法 { rows = {...} } 与多变体写法 { variants = { {rows=...}, ... } } 都认
    local variants = {}
    if type(spec.variants) == "table" then
        local i
        for i = 1, #spec.variants do
            local v = spec.variants[i]
            if type(v) == "table" and type(v.rows) == "table" then
                variants[#variants + 1] = { rows = v.rows }
            end
        end
    elseif type(spec.rows) == "table" then
        variants[1] = { rows = spec.rows }
    end
    if #variants == 0 then return nil, "no_variants" end
-- 逐变体检查：宽度 / 高度 / 字符是否都在调色板里
    local i, r
    for i = 1, #variants do
        local rows = variants[i].rows
        local nRows = #rows
        if nRows == 0 or nRows > 64 then return nil, "bad_rows" end
        local width = 0
        for r = 1, nRows do
            local line = rows[r]
            if type(line) ~= "string" then return nil, "bad_row" end
            if #line > 64 then return nil, "too_wide" end
            if #line > width then width = #line end
            local c
            for c = 1, #line do
                local ch = string.sub(line, c, c)
                if ValidGlyph(ch) and palette[ch] == nil then
                    return nil, "glyph_not_in_palette:" .. ch
                end
            end
        end
        if width == 0 then return nil, "empty_variant" end
        variants[i].width = width
    end
-- 调色板归一化：值是方块名字符串，统一成 { block = name }
    local normalized = {}
    local ch, value
    for ch, value in pairs(palette) do
        if type(ch) == "string" and #ch == 1 then
            if type(value) == "string" and value ~= "" then
                normalized[ch] = { block = value }
            elseif type(value) == "table" and type(value.block) == "string" and value.block ~= "" then
                normalized[ch] = { block = value.block, layer = value.layer }
            else
                return nil, "bad_palette_entry:" .. ch
            end
        end
    end
    local placement = spec.placement or {}
    local anchor = placement.anchor or spec.anchor or "bottom"
    if anchor ~= "bottom" and anchor ~= "bottom-first" and anchor ~= "center" then
        return nil, "bad_anchor"
    end
    local on = placement.on or "surface"
    if on ~= "surface" and on ~= "air" and on ~= "ceiling" then return nil, "bad_on" end
    local def = {
        key = key,
        dim = dim,
        variants = variants,
        palette = normalized,
        anchor = anchor,
        on = on,
        chance = tonumber(placement.chance) or 0,
        salt = salt,
        minGap = math.max(0, math.floor(tonumber(placement.minGap) or 0)),
        mirror = placement.mirror ~= false,
        clamp = placement.clamp == true,
        atCenter = placement.atCenter == true,
        rowBand = placement.rowBand,
-- 群系白名单（写群系 key）：只在这些群系里落点；不写 = 全维度
        biomes = (type(placement.biomes) == "table" and #placement.biomes > 0)
            and placement.biomes or nil,
    }
    return def
end
