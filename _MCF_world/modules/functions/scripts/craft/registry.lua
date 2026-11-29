--  _MCF_functions / craft/registry.lua —— 合成注册表
MCFunctions = MCFunctions or {}
local F = MCFunctions
local U = F.Util
local C = F.Craft or {}
F.Craft = C
C.recipes = C.recipes or {}
C.byId = {}
C.byOutput = {}
C.nextId = C.nextId or 1
C.revision = C.revision or 0
-- 材料在注册表里的唯一键（物品名 / tag:标签名）
local function IngredientKey(ing)
    if ing.tag ~= nil then return "tag:" .. ing.tag end
    return ing.item
end
-- 这个材料可能对应的物品名数组（tag 展开成多个）
local function IngredientItems(ing)
    if ing.tag ~= nil then
        local items = U.TagItems(ing.tag)
        if items ~= nil then return items end
        return {}
    end
    return { ing.item }
end
C.IngredientItems = IngredientItems
-- 材料显示名（tag 用配置里的中文名）
function C.IngredientLabel(ing)
    if ing.tag ~= nil then return U.TagLabel(ing.tag) end
    return F.Bridge.ItemLabel(ing.item)
end
-- 同名材料合并成一条（无序配方里可能重复写同一种东西）
local function MergeIngredients(list)
    local out, index = {}, {}
    for i = 1, #list do
        local ing = list[i]
        local key = IngredientKey(ing)
        local slot = index[key]
        if slot == nil then
            index[key] = #out + 1
            out[#out + 1] = { item = ing.item, tag = ing.tag, count = ing.count }
        else
            out[slot].count = out[slot].count + ing.count
        end
    end
    return out
end
-- 有序配方：pattern + key -> 行数组 + 材料表 + 2D 预览布局
local function NormalizePattern(pattern, key)
    if type(pattern) ~= "table" then return nil, nil, nil, "pattern must be a table" end
    local rows = #pattern
    if rows < 1 or rows > 3 then return nil, nil, nil, "pattern must have 1-3 rows" end
    if type(key) ~= "table" then return nil, nil, nil, "shaped recipe needs key" end
    local outRows = {}
    local counts, order = {}, {}
    local cells = {}
    local width = 1
    for r = 1, rows do
        local row = pattern[r]
        if type(row) ~= "string" then
            return nil, nil, nil, "pattern row must be a string"
        end
        if #row < 1 or #row > 3 then
            return nil, nil, nil, "pattern row must have 1-3 chars"
        end
        outRows[r] = row
        if #row > width then width = #row end
        cells[r] = {}
        for c = 1, #row do
            local ch = row:sub(c, c)
            if ch ~= " " and ch ~= "." then
                -- key 的字母按大小写严格匹配，但不许因此把整条配方丢掉：
                -- 配错大小写是很常见的笔误，小写 / 大写各回退一次。
                local slot = key[ch]
                if slot == nil then
                    local lower = string.lower(ch)
                    local upper = string.upper(ch)
                    if lower ~= ch then slot = key[lower] end
                    if slot == nil and upper ~= ch then slot = key[upper] end
                end
                local ing = U.Ingredient(slot, 1)
                if ing == nil then
                    return nil, nil, nil, "pattern char has no key: " .. ch
                end
                cells[r][c] = { item = ing.item, tag = ing.tag }
                local itemKey = IngredientKey(ing)
                if counts[itemKey] == nil then
                    counts[itemKey] = 1
                    order[#order + 1] = { ing = ing, key = itemKey }
                else
                    counts[itemKey] = counts[itemKey] + 1
                end
            end
        end
    end
    local ingredients = {}
    for i = 1, #order do
        local entry = order[i]
        ingredients[#ingredients + 1] = {
            item = entry.ing.item,
            tag = entry.ing.tag,
            count = counts[entry.key],
        }
    end
    return outRows, ingredients, {
        width = width,
        height = rows,
        cells = cells,
    }, nil
end
local function ComputeGrid(rows, ingredients)
    if rows ~= nil then
        local w = 0
        for i = 1, #rows do
            if #rows[i] > w then w = #rows[i] end
        end
        local h = #rows
        if w > h then return w end
        return h
    end
    local total = 0
    for i = 1, #ingredients do total = total + ingredients[i].count end
    if total <= 1 then return 1 end
    local grid = math.ceil(math.sqrt(total))
    if grid > 3 then grid = 3 end
    return grid
end
-- 无序配方也铺成 2D 预览（按行优先填满 grid x grid）
local function FlatLayout(ingredients, grid)
    local cells = {}
    for r = 1, grid do cells[r] = {} end
    local index = 0
    for i = 1, #ingredients do
        local ing = ingredients[i]
        for _ = 1, ing.count do
            index = index + 1
            if index > grid * grid then break end
            local r = math.floor((index - 1) / grid) + 1
            local c = (index - 1) % grid + 1
            cells[r][c] = { item = ing.item, tag = ing.tag }
        end
    end
    return { width = grid, height = grid, cells = cells }
end
-- 一条配方 -> 规范化记录；非法返回 nil, err
local function Normalize(spec)
    if type(spec) ~= "table" then return nil, "recipe must be a table" end
    local output = U.Item(spec.output or spec.result or spec[1], 1)
    if output == nil then return nil, "missing output item" end
    local ingredients = nil
    local patternRows = nil
    local layout = nil
    if type(spec.pattern) == "table" and #spec.pattern > 0 then
        local err
        patternRows, ingredients, layout, err = NormalizePattern(spec.pattern,
            spec.key or spec.keys)
        if patternRows == nil then return nil, err end
    else
        local list = spec.ingredients or spec.inputs
        if list == nil and spec.ingredient ~= nil then list = { spec.ingredient } end
        if type(list) ~= "table" or #list == 0 then
            return nil, "missing ingredients"
        end
        ingredients = {}
        for i = 1, #list do
            local ing = U.Ingredient(list[i], 1)
            if ing == nil then
                return nil, "bad ingredient #" .. tostring(i)
            end
            ingredients[#ingredients + 1] = ing
        end
        ingredients = MergeIngredients(ingredients)
    end
    if #ingredients == 0 then return nil, "recipe has no ingredients" end
    local grid = ComputeGrid(patternRows, ingredients)
    if layout == nil then
        layout = FlatLayout(ingredients, grid)
    end
    local id = U.String(spec.id)
    if id == nil then
        id = "c" .. tostring(C.nextId)
        C.nextId = C.nextId + 1
    else
-- 外部模组用 "c12" 这种名字显式登记时，把自动编号推到它后面，
-- 避免以后自动分配的 id 和它撞车。
        local num = tonumber(string.match(id, "^c(%d+)$"))
        if num ~= nil and num >= C.nextId then C.nextId = num + 1 end
    end
    return {
        id = id,
        output = output,
        ingredients = ingredients,
        pattern = patternRows,
-- 有序匹配用它：cells[r][c] = { item=, tag= } 或 nil（该格必须为空）
        patternCells = (patternRows ~= nil) and layout.cells or nil,
        patternWidth = (patternRows ~= nil) and layout.width or nil,
        patternHeight = (patternRows ~= nil) and layout.height or nil,
        grid = grid,
        width = layout.width,
        height = layout.height,
        cells = layout.cells,
        category = U.String(spec.category),
        label = U.String(spec.label),
        note = U.String(spec.note),
    }, nil
end
-- 注册/覆盖一条合成；返回 (recipe, nil) 或 (nil, err)
function C.Register(spec)
    local recipe, err = Normalize(spec)
    if recipe == nil then return nil, err end
    if C.byId[recipe.id] ~= nil then
        C.Remove(recipe.id)
    end
    C.recipes[#C.recipes + 1] = recipe
    C.byId[recipe.id] = recipe
    local out = C.byOutput[recipe.output.item]
    if out == nil then
        out = {}
        C.byOutput[recipe.output.item] = out
    end
    out[#out + 1] = recipe.id
    C.revision = C.revision + 1
    return recipe, nil
end
-- 删一条合成（按 id）
function C.Remove(id)
    local recipe = C.byId[id]
    if recipe == nil then return false end
    C.byId[id] = nil
    for i = #C.recipes, 1, -1 do
        if C.recipes[i].id == id then table.remove(C.recipes, i) end
    end
    local out = C.byOutput[recipe.output.item]
    if out ~= nil then
        for i = #out, 1, -1 do
            if out[i] == id then table.remove(out, i) end
        end
        if #out == 0 then C.byOutput[recipe.output.item] = nil end
    end
    C.revision = C.revision + 1
    return true
end
function C.Get(id)
    return C.byId[id]
end
function C.List()
    return C.recipes
end
-- 只返回能放进 maxGrid x maxGrid 的配方（背包 2x2 / 工作台 3x3）
function C.ListFitting(maxGrid)
    local out = {}
    if not U.IsFinite(maxGrid) then maxGrid = 3 end
    for i = 1, #C.recipes do
        local recipe = C.recipes[i]
        if recipe.grid <= maxGrid then out[#out + 1] = recipe end
    end
    return out
end
-- 产物是 item 的所有配方（一个物品可能有多条配方）
function C.FindByOutput(item)
    local out = {}
    local ids = C.byOutput[item]
    if ids == nil then return out end
    for i = 1, #ids do
        local recipe = C.byId[ids[i]]
        if recipe ~= nil then out[#out + 1] = recipe end
    end
    return out
end
function C.Revision()
    return C.revision
end
--  执行（读玩家背包 -> 扣材料 -> 给产物）
local function CountAvailable(inv, ing)  -- 接口；背包满时请先腾格子再用。
    local names = IngredientItems(ing)
    local total = 0
    for i = 1, #names do
        total = total + (tonumber(inv[names[i]]) or 0)
    end
    return total
end
function C.CanMake(recipeId, playerId)
    local recipe = C.byId[recipeId]
    if recipe == nil then return false, "unknown recipe" end
    if playerId == nil then playerId = F.Bridge.PlayerId() end
    if playerId == nil then return false, "no controlled player" end
    local inv = F.Bridge.Inventory(playerId)
    for i = 1, #recipe.ingredients do
        local ing = recipe.ingredients[i]
        if CountAvailable(inv, ing) < ing.count then
            if ing.tag ~= nil then
                return false, "missing " .. tostring(ing.tag)
            end
            return false, "missing " .. ing.item
        end
    end
    return true, nil
end
-- 合成一次；返回 ok, err
function C.Make(recipeId, playerId)
    local ok, err = C.CanMake(recipeId, playerId)
    if not ok then return false, err end
    if playerId == nil then playerId = F.Bridge.PlayerId() end
    local recipe = C.byId[recipeId]
    for i = 1, #recipe.ingredients do
        local ing = recipe.ingredients[i]
        local names = IngredientItems(ing)
        if not F.Bridge.RemoveAny(playerId, names, ing.count) then
            return false, "consume failed: " .. IngredientKey(ing)
        end
    end
    if not F.Bridge.Add(playerId, recipe.output.item, recipe.output.count) then
        return false, "inventory full"
    end
    return true, nil
end
--  按"合成格"匹配配方（背包 2x2 / 工作台 3x3 的格子界面用）
local function GridCounts(grid, size)
    local items, total = {}, 0
    local cells = 0
    for i = 1, size * size do
        local entry = grid[i]
        if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
            local count = math.floor(tonumber(entry.count) or 0)
            if count > 0 then
                items[entry.item] = (items[entry.item] or 0) + count
                total = total + count
                cells = cells + 1
            end
        end
    end
    return items, total, cells
end
local function ItemFitsIngredient(item, want)
    if want == nil then return false end
    if type(want.item) == "string" and want.item ~= "" then
        return item == want.item
    end
    if type(want.tag) == "string" and want.tag ~= "" then
        local names = U.TagItems and U.TagItems(want.tag) or nil
        if type(names) ~= "table" then return false end
        for i = 1, #names do
            if names[i] == item then return true end
        end
        return false
    end
    return false
end
-- [Codex 2026-11-20] Each shapeless ingredient occupies exactly one grid cell.
local function MatchShapeless(recipe, grid, size)
    local ingredients, occupied = {}, {}
    for _, ing in ipairs(recipe.ingredients or {}) do
        for _ = 1, math.floor(tonumber(ing.count) or 0) do
            ingredients[#ingredients + 1] = ing
            if #ingredients > size * size then return nil end
        end
    end
    for i = 1, size * size do
        local cell = grid[i]
        if type(cell) == "table" and type(cell.item) == "string" and cell.item ~= ""
            and (tonumber(cell.count) or 0) > 0 then occupied[#occupied + 1] = i end
    end
    if #ingredients == 0 or #occupied ~= #ingredients then return nil end
    local used, failed = {}, {}
    local function assign(n, mask)
        if n > #occupied then return true end
        if failed[mask] then return false end
        local item = grid[occupied[n]].item
        for i = 1, #ingredients do
            if not used[i] and ItemFitsIngredient(item, ingredients[i]) then
                used[i] = true
                if assign(n + 1, mask + 2 ^ (i - 1)) then return true end
                used[i] = nil
            end
        end
        failed[mask] = true
        return false
    end
    if assign(1, 0) then return occupied end
    return nil
end
-- 有序配方：按 pattern 的位置逐格扣 1 个（和原版一致，每格只扣 1 份）
--   返回扣完的新 grid，或 nil（材料不够）
local function ConsumePattern(grid, size, recipe)
    local cells = recipe.patternCells
    if type(cells) ~= "table" then return nil end
    local out = {}
    for i = 1, size * size do
        local entry = grid[i]
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
            out[i] = { item = entry.item, count = math.floor(tonumber(entry.count) or 0) }
        end
    end
-- 找到匹配的平移位置（和 MatchGrid 用同一套规则）
    local height = recipe.patternHeight or #cells
    local width = recipe.patternWidth or #cells[1]
    local chosen = nil
    for offRow = 1, size - height + 1 do
        for offCol = 1, size - width + 1 do
            local ok = true
            for r = 1, height do
                for c = 1, width do
                    local want = cells[r] and cells[r][c] or nil
                    local idx = (offRow + r - 2) * size + (offCol + c - 1)
                    local cell = out[idx]
                    if want == nil then
                        if cell ~= nil then ok = false break end
                    else
                        if cell == nil then ok = false break end
                        if not ItemFitsIngredient(cell.item, want) then ok = false break end
                    end
                end
                if not ok then break end
            end
            if ok then chosen = { offCol = offCol, offRow = offRow } break end
        end
        if chosen ~= nil then break end
    end
    if chosen == nil then return nil end
-- 按位置扣：每格扣 1 个
    for r = 1, height do
        for c = 1, width do
            local want = cells[r] and cells[r][c] or nil
            if want ~= nil then
                local idx = (chosen.offRow + r - 2) * size + (chosen.offCol + c - 1)
                local cell = out[idx]
                if cell ~= nil then
                    cell.count = cell.count - 1
                    if cell.count <= 0 then out[idx] = nil end
                end
            end
        end
    end
    return out
end
-- 用掉一份材料后，格子里该扣成什么样：每种材料按数量从前往后扣
--   返回新的 grid（不修改传入的表）
function C.ConsumeGrid(grid, size, recipe)
    if type(grid) ~= "table" or recipe == nil then return nil end
-- 有序配方按格子位置扣，无序配方按材料数量扣
    if recipe.patternCells ~= nil then
        return ConsumePattern(grid, size, recipe)
    end
    local out = {}
    for i = 1, size * size do
        local entry = grid[i]
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
            out[i] = { item = entry.item, count = math.floor(tonumber(entry.count) or 0) }
        end
    end
    local matched = MatchShapeless(recipe, grid, size) -- [Codex 2026-11-20]
    if matched == nil then return nil end
    for _, i in ipairs(matched) do
        out[i].count = out[i].count - 1
        if out[i].count <= 0 then out[i] = nil end
    end
    return out
end
--  有序匹配（pattern 配方）
local function CellItem(grid, size, col, row)
    if col < 1 or col > size or row < 1 or row > size then return nil end
    local entry = grid[(row - 1) * size + col]
    if type(entry) ~= "table" then return nil end
    if type(entry.item) ~= "string" or entry.item == "" then return nil end
    local count = math.floor(tonumber(entry.count) or 0)
    if count <= 0 then return nil end
    return entry.item, count
end
-- 把 pattern 的左上角放在 (offCol, offRow)，核对整个 size x size 格子
local function PatternFitsAt(recipe, grid, size, offCol, offRow)
    local cells = recipe.patternCells
    local height = recipe.patternHeight or #cells
    local width = recipe.patternWidth or #cells[1]
    for r = 1, height do
        for c = 1, width do
            local want = cells[r] and cells[r][c] or nil
            local item, count = CellItem(grid, size, offCol + c - 1, offRow + r - 1)
            if want == nil then
-- pattern 这里是空的 -> 格子里也必须是空的
                if item ~= nil then return false end
            else
                if item == nil then return false end
                if not ItemFitsIngredient(item, want) then return false end
                if count < 1 then return false end
            end
        end
    end
-- pattern 之外必须全空
    for rr = 1, size do
        for cc = 1, size do
            local inside = (cc >= offCol and cc < offCol + width
                and rr >= offRow and rr < offRow + height)
            if not inside and CellItem(grid, size, cc, rr) ~= nil then
                return false
            end
        end
    end
    return true
end
local function MatchPattern(recipe, grid, size)
    local cells = recipe.patternCells
    if type(cells) ~= "table" or #cells == 0 then return false end
    local height = recipe.patternHeight or #cells
    local width = recipe.patternWidth or #cells[1]
    if width > size or height > size then return false end
    for offRow = 1, size - height + 1 do
        for offCol = 1, size - width + 1 do
            if PatternFitsAt(recipe, grid, size, offCol, offRow) then return true end
        end
    end
    return false
end
C.MatchPattern = MatchPattern
function C.MatchGrid(grid, size)
    size = math.floor(tonumber(size) or 2)
    if size < 1 then size = 1 end
    if size > 3 then size = 3 end
    if type(grid) ~= "table" then return nil, "grid must be a table" end
    local provided, total = GridCounts(grid, size)
    if total <= 0 then return nil, "grid is empty" end
-- 格子里的每一种物品都必须被配方用到，否则"4 木板 + 1 泥土"也会匹配
    local function AllProvidedUsed(recipe)
        local used = {}
        for k = 1, #recipe.ingredients do
            local names = IngredientItems(recipe.ingredients[k])
            for n = 1, #names do used[names[n]] = true end
        end
        for item, count in pairs(provided) do
            if used[item] ~= true or count <= 0 then return false end
        end
        return true
    end
    local function HaveOf(ing)
        local names = IngredientItems(ing)
        local have = 0
        for n = 1, #names do have = have + (provided[names[n]] or 0) end
        return have
    end
    local function NeedOf(recipe)
        local need = 0
        for k = 1, #recipe.ingredients do
            need = need + recipe.ingredients[k].count
        end
        return need
    end
    local candidates = C.ListFitting(size)
-- **有序配方**（有 pattern 的）按排列精确匹配。
    for i = 1, #candidates do
        local recipe = candidates[i]
        if recipe.patternCells ~= nil then
            if MatchPattern(recipe, grid, size) then return recipe end
        end
    end
    -- [Codex 2026-11-20] Reject extra occupied slots, even of the same item.
    for i = 1, #candidates do
        local recipe = candidates[i]
        if recipe.patternCells == nil and MatchShapeless(recipe, grid, size) then return recipe end
    end
    return nil, "no matching recipe"
end
