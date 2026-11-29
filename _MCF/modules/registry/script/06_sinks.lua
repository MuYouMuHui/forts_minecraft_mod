-- 06_sinks.lua —— 注册器到"世界侧"的接线（合成 / 熔炼）
-- 物品和方块在 _mcf 主包里有自己的表，但合成表、熔炼表、站点表长在 _mcf_world
-- 那个模组里。两边是靠 MCF_CallScript 通信的，而外部模组登记配方时，_mcf_world
-- 未必已经载入。所以这里不直接转发，而是先排队，等世界侧就位了再统一提交
-- （flush 由 integration.Update 每帧调一次，队列空了就是一次空判断）。
local __MCF_SCOPE = MCFModules.registry
local R = __MCF_SCOPE.Registry
R.WORLD_QUEUE = { recipe = {}, smelt = {} }
R.WORLD_TRIES = {}      -- 每条记录的重试次数，超过上限就丢弃
R.WORLD_MAX_TRIES = 3
R.WORLD_FLUSHED = 0
local function WorldCall(fnName, args)
    if type(MCF_CallScript) ~= "function" then return false, "MCF_CallScript 不可用" end
    local ok, ret = MCF_Invoke(MCF_CallScript, "_mcf_functions", -1, fnName, args or {}, nil)
    if not ok then return false, tostring(ret) end
    if type(ret) ~= "table" then return false, "世界侧返回值不是表" end
    if ret.ok == false then return false, tostring(ret.err) end
    return true, ret.data
end
-- 二维 cells ——> pattern 字符串 + key 表
-- 世界侧的配方表只认 pattern/key（有序）和 ingredients（无序），不认 cells。
-- 每格最多 1 个物品（原版工作台就是这样），多出来的数量记在 note 里提醒作者。
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
local function CellsToPattern(cells)
    local rows, key, mapping = {}, {}, {}
    local nextCode = 0
    local clamped = 0
    local r, c
    for r = 1, #cells do
        local line = {}
        local row = cells[r]
        if type(row) == "table" then
            for c = 1, #row do
                local cell = row[c]
                local itemName = nil
                if type(cell) == "table" then
                    itemName = cell.item or cell.tag
                    if (tonumber(cell.count) or 1) > 1 then clamped = clamped + 1 end
                elseif type(cell) == "string" then
                    itemName = cell
                end
                if itemName == nil then
                    line[c] = " "
                else
                    local code = mapping[itemName]
                    if code == nil then
                        nextCode = nextCode + 1
                        code = string.sub(LETTERS, nextCode, nextCode) or "?"
                        mapping[itemName] = code
                        key[code] = itemName
                    end
                    line[c] = code
                end
            end
        end
        rows[r] = table.concat(line)
    end
    -- 裁掉右侧全是空的行尾空格：世界侧要求每行 1-3 字符
    for r = 1, #rows do
        rows[r] = (string.gsub(rows[r], "%s+$", ""))
        if rows[r] == "" then rows[r] = " " end
    end
    return rows, key, clamped
end
local function ToWorldRecipe(rec)
    if type(rec) ~= "table" then return nil, "记录不是表" end
    local spec = {
        output = rec.output,
        id = rec.id,
        category = rec.category,
        label = rec.label,
        note = rec.note,
    }
    if type(rec.pattern) == "table" and #rec.pattern > 0 then
        spec.pattern = rec.pattern
        spec.key = rec.key
        return spec
    end
    if type(rec.cells) == "table" and #rec.cells > 0 then
        local rows, key, clamped = CellsToPattern(rec.cells)
        spec.pattern = rows
        spec.key = key
        if clamped > 0 then
            spec.note = string.format("%s（%d 格数量>1，工作台每格只放 1 个）",
                tostring(spec.note or ""), clamped)
        end
        return spec
    end
    if type(rec.ingredients) == "table" and #rec.ingredients > 0 then
        spec.ingredients = rec.ingredients
        return spec
    end
    return nil, "配方既没有 pattern 也没有 cells/ingredients"
end
local function RecipeSink(rec)
    R.WORLD_QUEUE.recipe[#R.WORLD_QUEUE.recipe + 1] = rec
    return true
end
local function SmeltSink(rec)
    R.WORLD_QUEUE.smelt[#R.WORLD_QUEUE.smelt + 1] = rec
    return true
end
-- 内置配方也要能被外部模组看见（mcf_registry_list("recipe") 才有内容）。
-- mcf_craft_list 是一次跨端调用，只做一次；世界侧还没就绪就重试几次后放弃，
-- 不为了"登记已有配方"每帧去打扰世界侧。
R.RECIPE_IMPORT_DONE = false
R.RECIPE_IMPORT_TRIES = 0
local function ImportBuiltinRecipes()
    if R.RECIPE_IMPORT_DONE then return end
    if R.RECIPE_IMPORT_TRIES >= 4 then return end
    R.RECIPE_IMPORT_TRIES = R.RECIPE_IMPORT_TRIES + 1
    local ok, data = WorldCall("mcf_craft_list", {})
    if not ok or type(data) ~= "table" or #data == 0 then return end
    local added = 0
    local i
    for i = 1, #data do
        local rec = data[i]
        if type(rec) == "table" and rec.output ~= nil then
            local ret = R.Import("recipe", rec, "builtin")
            if type(ret) == "table" and ret.ok == true then added = added + 1 end
        end
    end
    R.RECIPE_IMPORT_DONE = true
    R.BUILTIN_RECIPES = added
end
-- 把队列里的配方交给世界侧。成功/永久失败都会出队，临时失败留到下帧重试。
function R.FlushWorld()
    local queue = R.WORLD_QUEUE
    local submitted, failed = 0, 0
    local i = #queue.recipe
    while i >= 1 do
        local rec = queue.recipe[i]
        local spec, err = ToWorldRecipe(rec)
        if spec == nil then
            table.remove(queue.recipe, i)
            failed = failed + 1
            R.Fail("recipe", rec and rec.id, "转成世界侧格式失败: " .. tostring(err))
        else
            local ok, callErr = WorldCall("mcf_craft_register", spec)
            if ok then
                table.remove(queue.recipe, i)
                submitted = submitted + 1
            else
                local tries = (R.WORLD_TRIES[rec] or 0) + 1
                R.WORLD_TRIES[rec] = tries
                if tries >= R.WORLD_MAX_TRIES then
                    table.remove(queue.recipe, i)
                    R.WORLD_TRIES[rec] = nil
                    failed = failed + 1
                    R.Fail("recipe", rec and rec.id, "世界侧拒收: " .. tostring(callErr))
                end
            end
        end
        i = i - 1
    end
    local j = #queue.smelt
    while j >= 1 do
        local rec = queue.smelt[j]
        local spec = {
            input = rec.input,
            output = rec.output,
            fuel = rec.fuel,
            time = rec.time,
            id = rec.id,
        }
        local ok, callErr = WorldCall("mcf_smelt_register", spec)
        if ok then
            table.remove(queue.smelt, j)
            submitted = submitted + 1
        else
            local tries = (R.WORLD_TRIES[rec] or 0) + 1
            R.WORLD_TRIES[rec] = tries
            if tries >= R.WORLD_MAX_TRIES then
                table.remove(queue.smelt, j)
                R.WORLD_TRIES[rec] = nil
                failed = failed + 1
                R.Fail("smelt", rec and rec.id, "世界侧拒收: " .. tostring(callErr))
            end
        end
        j = j - 1
    end
    if submitted > 0 then R.WORLD_FLUSHED = R.WORLD_FLUSHED + submitted end
    ImportBuiltinRecipes()
    return { submitted = submitted, failed = failed,
        pending = #queue.recipe + #queue.smelt }
end
R.AddSink("recipe", RecipeSink)
R.AddSink("smelt", SmeltSink)
MCFRegistry.FlushWorld = R.FlushWorld
MCFRegistry.WorldPending = function()
    return #R.WORLD_QUEUE.recipe + #R.WORLD_QUEUE.smelt
end
-- 把内部函数挂到全局 MCFRegistry 上，供别的模块直接调（不比走全局字符串名）。
-- 必须在最后做：前面 01~05 定义的东西这时才齐。
local EXPORTS = {
    "VERSION", "KINDS", "Version", "Revision",
    "AddSink", "Commit", "Put", "Get", "List", "Count", "Each", "Remove", "Clear",
    "FindByName", "FindByTag", "Export", "Summary", "Errors", "Fail", "Store",
    "Normalize", "Register", "RegisterMany", "Import", "ImportMany",
    "Bind", "Unbind", "BindEffects", "BindEffectRefs", "HasBindings", "Emit",
    "EmitItem", "Hooks", "BindingCount", "OnChange", "Notify", "Rev",
}
local i
for i = 1, #EXPORTS do
    local key = EXPORTS[i]
    local value = R[key]
    if value ~= nil then MCFRegistry[key] = value end
end
local SCOPED = { "Drain", "GuessKind" }
for i = 1, #SCOPED do
    local key = SCOPED[i]
    if __MCF_SCOPE[key] ~= nil then MCFRegistry[key] = __MCF_SCOPE[key] end
end
