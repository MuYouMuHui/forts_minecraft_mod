-- potions/07_brew_station.lua —— 酿造台：玩家侧的查询与格子读写
--
-- 权威实现在世界侧（_MCF_world 的 modules/functions/scripts/station/85_brew.lua）。
--
-- ★ 为什么必须全部走跨模块调用：
--   _MCF 与 _MCF_world 是两个独立模组，**各自持有独立的 data**。
--   玩家面板若直接写本地 data.mcfBrewing，世界侧的推进读的是它自己的
--   data.mcfBrewing（一直是空表），于是"界面显示东西都放对了、进度永远不动"。
--   熔炉没有这个毛病，因为它整套（界面 + 推进）都在世界侧。
--   所以这里任何一格改动都必须经 mcf_functions_brew_* 落到世界侧那份 data 上。
--
-- 字段名（世界侧为准）：
--   原料 input / 瓶位 bottle1..3 = { item, count }
--   燃料 fuelStack = { item, count, fuelLeft }
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions

PT.BREW_FIELD = "mcfBrewing"
-- 格子键顺序：1 原料 / 2 燃料 / 3..5 三个瓶位
PT.BREW_SLOTS = { "input", "fuel", "bottle1", "bottle2", "bottle3" }
PT.BREW_BOTTLES = { "bottle1", "bottle2", "bottle3" }

-- ---------------------------------------------------------------- 跨模块通道
local function CallWorld(fnName, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return nil
    end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        fnName, args or {}, nil)
    if not ok then return nil end
    if type(ret) == "table" then
        if ret.ok == false then return nil end
        if ret.data ~= nil then return ret.data end
    end
    return ret
end
PT.CallWorld = CallWorld

-- 配方 / 分类查询缓存：配方表装载后不变，问一次就够。
-- 没命中也缓存，免得每帧为一个酿不出的组合反复跨模块。
local resultCache = {}
local classCache = {}
local listCache = nil

function PT.BrewWorldReady()
    return type(CallWorld("mcf_functions_brew_recipes")) == "table"
end
-- 某物品的三分类：能不能当基底 / 材料 / 燃料
function PT.BrewClassify(item)
    if type(item) ~= "string" or item == "" then
        return { bottle = false, ingredient = false, fuel = false, fuelValue = 0 }
    end
    local hit = classCache[item]
    if type(hit) == "table" then return hit end
    local info = CallWorld("mcf_functions_brew_classify", { item })
    if type(info) ~= "table" then
        -- 世界侧还没就绪：不缓存，下次再问
        return { bottle = false, ingredient = false, fuel = false, fuelValue = 0 }
    end
    classCache[item] = info
    return info
end
function PT.IsBottleItem(item)
    return PT.BrewClassify(item).bottle == true
end
function PT.IsBrewIngredient(item)
    return PT.BrewClassify(item).ingredient == true
end
function PT.FuelValue(item)
    return math.floor(tonumber(PT.BrewClassify(item).fuelValue) or 0)
end
-- 查一条配方：返回产物 id 或 nil
function PT.BrewResult(base, material)
    if type(base) ~= "string" or type(material) ~= "string" then return nil end
    local key = base .. "+" .. material
    local hit = resultCache[key]
    if hit ~= nil then
        if hit == false then return nil end
        return hit
    end
    local info = CallWorld("mcf_functions_brew_result", { base, material })
    local out = (type(info) == "table") and info.output or nil
    -- 只有世界侧明确回答了才缓存；拿不到（未就绪）就留空下次再问
    if type(info) == "table" or out == nil then resultCache[key] = out or false end
    return out
end
function PT.BrewRecipeList()
    if type(listCache) == "table" then return listCache end
    local list = CallWorld("mcf_functions_brew_recipes")
    if type(list) ~= "table" then return {} end
    listCache = list
    return listCache
end

-- ---------------------------------------------------------------- 状态查询
-- 某台酿造台的状态快照（世界侧那份 data）。返回 nil 表示这台还没有状态。
function PT.BrewStateOf(col, row)
    if col == nil or row == nil then return nil end
    return CallWorld("mcf_functions_brew_state", { col, row })
end
-- 取某一格的物品堆。返回 { item, count }；空格返回 nil。
-- 五个格子统一从这里读，不再碰本地 data。
function PT.SlotStackOf(col, row, field)
    local info = PT.BrewStateOf(col, row)
    if type(info) ~= "table" then return nil end
    local item, count
    if field == "input" then
        item, count = info.input, info.inputCount
    elseif field == "fuel" then
        item, count = info.fuel, info.fuelCount
    elseif field == "bottle1" then
        item, count = info.bottle1, info.bottle1Count
    elseif field == "bottle2" then
        item, count = info.bottle2, info.bottle2Count
    elseif field == "bottle3" then
        item, count = info.bottle3, info.bottle3Count
    else
        return nil
    end
    if type(item) ~= "string" or item == "" then return nil end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return nil end
    return { item = item, count = count }
end
-- 还能酿几次（世界侧算，燃料条与"能不能推"都以它为准）
function PT.FuelLeftOf(col, row)
    local info = PT.BrewStateOf(col, row)
    if type(info) ~= "table" then return 0 end
    return math.floor(tonumber(info.fuelLeft) or 0)
end

-- ---------------------------------------------------------------- 格子写入
-- 往某一格放东西，返回实际放进去的数量。
-- 世界侧负责"同物品叠加 / 上限 64 / 燃料换算次数"全部规则。
function PT.BrewAdd(col, row, field, item, count)
    if type(item) ~= "string" or item == "" then return 0 end
    local n = math.floor(tonumber(count) or 0)
    if n <= 0 then return 0 end
    local info = CallWorld("mcf_functions_brew_add", { col, row, field, item, n })
    if type(info) ~= "table" then return 0 end
    return math.floor(tonumber(info.put) or 0)
end
-- 从某一格取走，返回 { item, count }；取不到返回 nil
function PT.BrewTake(col, row, field, count)
    local info = CallWorld("mcf_functions_brew_take",
        { col, row, field, math.floor(tonumber(count) or 0) })
    if type(info) ~= "table" then return nil end
    if type(info.item) ~= "string" then return nil end
    local n = math.floor(tonumber(info.count) or 0)
    if n <= 0 then return nil end
    return { item = info.item, count = n }
end
-- 整格写入（绝对值）。count <= 0 = 清空。
function PT.BrewSet(col, row, field, item, count)
    local info = CallWorld("mcf_functions_brew_set",
        { col, row, field, item, math.floor(tonumber(count) or 0) })
    return type(info) == "table" and info.applied == true
end

-- ---------------------------------------------------------------- 拆分道具
-- 方块被拆：把五格里的东西吐出来（由方块系统在 break 事件里调）
function PT.DropStation(col, row, dropFn)
    if type(dropFn) ~= "function" then return 0 end
    local n = 0
    local i, field, s
    for i = 1, #PT.BREW_SLOTS do
        field = PT.BREW_SLOTS[i]
        s = PT.SlotStackOf(col, row, field)
        if s ~= nil then
            dropFn(s.item, s.count)
            PT.BrewSet(col, row, field, nil, 0)
            n = n + 1
        end
    end
    return n
end
-- 换局：清掉本机缓存（世界侧的表会随 data 重建）
function PT.ResetBrew()
    resultCache = {}
    classCache = {}
    listCache = nil
    return true
end
