-- _MCF_functions / smelt/registry.lua —— 熔炼注册表
MCFunctions = MCFunctions or {}
local F = MCFunctions
local U = F.Util
local S = F.Smelt or {}
F.Smelt = S
S.recipes = S.recipes or {}
S.byId = {}
S.byInput = {}
S.nextId = S.nextId or 1
S.revision = S.revision or 0
local function Normalize(spec)
    if type(spec) ~= "table" then return nil, "recipe must be a table" end
    local input = U.Item(spec.input or spec[1], 1)
    if input == nil then return nil, "missing input item" end
    local output = U.Item(spec.output or spec.result or spec[2], 1)
    if output == nil then return nil, "missing output item" end
    local fuel = nil
    if spec.fuel ~= false then
        fuel = U.Item(spec.fuel or "coal", spec.fuelCount or 1)
        if fuel == nil then return nil, "bad fuel item" end
    end
    local id = U.String(spec.id)
    if id == nil then
        id = "s" .. tostring(S.nextId)
        S.nextId = S.nextId + 1
    else
        local num = tonumber(string.match(id, "^s(%d+)$"))
        if num ~= nil and num >= S.nextId then S.nextId = num + 1 end
    end
    return {
        id = id,
        input = input,
        output = output,
        fuel = fuel,
        fuelCount = fuel ~= nil and fuel.count or 0,
        time = U.Int(spec.time, 10, 0, 3600),
        category = U.String(spec.category),
        label = U.String(spec.label),
        note = U.String(spec.note),
    }, nil
end
function S.Register(spec)
    local recipe, err = Normalize(spec)
    if recipe == nil then return nil, err end
    if S.byId[recipe.id] ~= nil then S.Remove(recipe.id) end
    S.recipes[#S.recipes + 1] = recipe
    S.byId[recipe.id] = recipe
    local list = S.byInput[recipe.input.item]
    if list == nil then
        list = {}
        S.byInput[recipe.input.item] = list
    end
    list[#list + 1] = recipe.id
    S.revision = S.revision + 1
    return recipe, nil
end
function S.Remove(id)
    local recipe = S.byId[id]
    if recipe == nil then return false end
    S.byId[id] = nil
    for i = #S.recipes, 1, -1 do
        if S.recipes[i].id == id then table.remove(S.recipes, i) end
    end
    local list = S.byInput[recipe.input.item]
    if list ~= nil then
        for i = #list, 1, -1 do
            if list[i] == id then table.remove(list, i) end
        end
        if #list == 0 then S.byInput[recipe.input.item] = nil end
    end
    S.revision = S.revision + 1
    return true
end
function S.Get(id)
    return S.byId[id]
end
function S.List()
    return S.recipes
end
-- 某种原料能烧出什么（可能多条）
function S.FindByInput(item)
    local out = {}
    local ids = S.byInput[item]
    if ids == nil then return out end
    for i = 1, #ids do
        local recipe = S.byId[ids[i]]
        if recipe ~= nil then out[#out + 1] = recipe end
    end
    return out
end
function S.Revision()
    return S.revision
end
-- 执行：先查原料 + 燃料，再一起扣，最后给产物
function S.CanMake(recipeId, playerId)
    local recipe = S.byId[recipeId]
    if recipe == nil then return false, "unknown recipe" end
    if playerId == nil then playerId = F.Bridge.PlayerId() end
    if playerId == nil then return false, "no controlled player" end
    local inv = F.Bridge.Inventory(playerId)
    if (tonumber(inv[recipe.input.item]) or 0) < recipe.input.count then
        return false, "missing " .. recipe.input.item
    end
    if recipe.fuel ~= nil then
        if (tonumber(inv[recipe.fuel.item]) or 0) < recipe.fuelCount then
            return false, "missing fuel " .. recipe.fuel.item
        end
    end
    return true, nil
end
function S.Make(recipeId, playerId)
    local ok, err = S.CanMake(recipeId, playerId)
    if not ok then return false, err end
    if playerId == nil then playerId = F.Bridge.PlayerId() end
    local recipe = S.byId[recipeId]
    if not F.Bridge.Remove(playerId, recipe.input.item, recipe.input.count) then
        return false, "consume failed: " .. recipe.input.item
    end
    if recipe.fuel ~= nil then
        if not F.Bridge.Remove(playerId, recipe.fuel.item, recipe.fuelCount) then
            return false, "consume fuel failed: " .. recipe.fuel.item
        end
    end
    if not F.Bridge.Add(playerId, recipe.output.item, recipe.output.count) then
        return false, "inventory full"
    end
    return true, nil
end
