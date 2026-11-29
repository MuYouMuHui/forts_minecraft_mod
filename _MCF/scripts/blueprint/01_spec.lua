-- blueprint/01_spec.lua —— 蓝图规格校验与归一化
-- 蓝图 = 字符画 + 调色板 + 填充区。调色板格必须是同名方块；填充格与其它
-- 可见字符都要求空气；成形后填充格变成 fill.block。
Blueprint = {}
-- 逐格记录相对字符画左上角的偏移与角色（palette / fill / air）
function Blueprint.Normalize(spec)
    if type(spec) ~= "table" then return nil, "not_table" end
    local key = spec.key
    if type(key) ~= "string" or key == "" or #key > 64 then return nil, "bad_key" end
    local dim = tonumber(spec.dim)
    if dim == nil then dim = -1 end
    dim = math.floor(dim)
    if dim < -1 or dim > 255 then return nil, "bad_dim" end
    local rows = spec.rows
    if type(rows) ~= "table" or #rows == 0 or #rows > 32 then return nil, "bad_rows" end
    local palette = {}
    local ch, value
    for ch, value in pairs(spec.palette or {}) do
        if type(ch) ~= "string" or #ch ~= 1 then return nil, "bad_glyph" end
        local name = value
        if type(value) == "table" then name = value.block end
        if type(name) ~= "string" or name == "" then return nil, "bad_palette:" .. ch end
        palette[ch] = name
    end
    local fill = spec.fill
    if type(fill) ~= "table" then return nil, "bad_fill" end
    local fillGlyph, fillBlock = fill.glyph, fill.block
    if type(fillGlyph) ~= "string" or #fillGlyph ~= 1 then return nil, "bad_fill_glyph" end
    if type(fillBlock) ~= "string" or fillBlock == "" then return nil, "bad_fill_block" end
    if palette[fillGlyph] ~= nil then return nil, "fill_in_palette" end
    local def = {
        key = key,
        dim = dim,
        rows = rows,
        width = 0,
        height = #rows,
        palette = palette,
        fillGlyph = fillGlyph,
        fillBlock = fillBlock,
        noCollide = spec.noCollide == true,
        linkKey = (type(spec.linkKey) == "string" and spec.linkKey ~= "")
            and spec.linkKey or nil,
        cells = {},
    }
-- 宽度取最长一行；短行右侧自然视为空气，不额外生成格
    local r
    for r = 1, #rows do
        local line = rows[r]
        if type(line) ~= "string" or #line > 32 then return nil, "bad_row" end
        if #line > def.width then def.width = #line end
    end
    if def.width == 0 then return nil, "empty" end
    local usedFill, usedPalette = false, false
    local c
    for r = 1, def.height do
        local line = rows[r]
        for c = 1, #line do
            local glyph = string.sub(line, c, c)
            if glyph ~= " " and glyph ~= "." then
                local kind = "air"
                if palette[glyph] ~= nil then kind = "palette"; usedPalette = true end
                if glyph == fillGlyph then kind = "fill"; usedFill = true end
                def.cells[#def.cells + 1] = {
                    dc = c - 1, dr = r - 1, ch = glyph, kind = kind,
                }
            end
        end
    end
    if not usedFill then return nil, "no_fill" end
    if not usedPalette then return nil, "no_palette" end
    return def
end