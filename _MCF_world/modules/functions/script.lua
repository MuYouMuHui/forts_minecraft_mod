-- functions 模块（原 _MCF_functions，已并入 _MCF_world）
local SID = MCF_SID
-- 按语言单行输出日志：把本环境的 LogToFile 换成中文/英文版本，
-- 后面 4 处调用点都不用改。日志实现是本模组自带的（战局阶段不能跨模组读文件）。
local savedPath = path
local logOk, logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = savedPath
local Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    Logger = MCFLog
elseif logOk and type(logMod) == "table" and type(logMod.Write) == "function" then
    Logger = logMod
end
-- Log / LogToFile 的双语安装由合并后的根 script.lua 统一做（前缀 [MCF.World]）
MCFunctions = MCFunctions or {}
local F = MCFunctions
F.version = "0.1.0"
SID.Load("modules/functions/config/config.lua")
SID.Load("modules/functions/scripts/util.lua")
SID.Load("modules/functions/scripts/bridge.lua")
SID.Load("modules/functions/scripts/craft/registry.lua")
SID.Load("modules/functions/scripts/smelt/registry.lua")
SID.Load("modules/functions/scripts/recipes.lua")
SID.Load("modules/functions/scripts/station.lua")
local U = F.Util
local Craft = F.Craft
local Smelt = F.Smelt
local ST = F.Stations
local Config = F.Config or {}
local function LogLine(msg)
    local text = tostring(msg)
    if type(Log) == "function" then
        local ok = MCF_Invoke(Log, text)
        if ok then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Functions] " .. text)
    end
-- 全局接口都没装好时（引擎 Log 还没就绪），直接找日志器本体，
-- 别让整条诊断日志随着安装失败一起消失。
    if Logger ~= nil and type(Logger.Write) == "function" then
        MCF_Invoke(Logger.Write, "[MCF.Functions] ", text)
    end
end
-- 高频流水专用：只写 log.txt。文件出口缺失时直接丢弃，
-- 绝不回落到控制台 —— 否则分级等于没做，一局几十上百行会把控制台刷满。
local function LogLineFile(msg)
    local text = "[MCF.Functions] " .. tostring(msg)
    if type(LogToFile) == "function" then
        local ok = MCF_Invoke(LogToFile, text)
        if ok then return true end
    end
    if Logger ~= nil and type(Logger.Write) == "function" then
        local ok = MCF_Invoke(Logger.Write, "[MCF.Functions] ", tostring(msg), true)
        if ok then return true end
    end
    return false
end
-- 熔炉槽位同步（跨客户端）
-- params = "col|row|inputItem|inputCount|fuelItem|fuelCount|outputItem|outputCount"
function MCF_FurnaceSet(params)  -- 纯数据快照，接收端幂等覆盖三个槽位；burn/cook 由各端物理帧推进。
    if type(params) ~= "string" then return end
    if MCFunctions ~= nil and MCFunctions.Stations ~= nil then
        MCF_Invoke(MCFunctions.Stations.ApplySnapshot, params)
    end
end
function MCF_ChestSet(params)
    if type(params) ~= "string" then return end
    if MCFunctions ~= nil and MCFunctions.Stations ~= nil then
        MCF_Invoke(MCFunctions.Stations.ApplyChestSlot, params)
    end
end
-- 附魔台 / 铁砧格子同步：与箱子的 MCF_ChestSet 同一条口径（绝对值幂等覆盖）。
-- 载荷 = "col|row|team|seed|stack"（team / seed 为 0 = 这名玩家还没有种子）；旧的三段格式仍认。
function MCF_EnchTableSet(params)
    if type(params) ~= "string" then return end
    local S = (MCFunctions ~= nil) and MCFunctions.Stations or nil
    if type(S) ~= "table" or type(S.EnchApplyTableSet) ~= "function" then return end
    local colS, rowS, rest = params:match("^([%-%d]+)|([%-%d]+)|(.*)$")
    if colS == nil then return end
    local teamS, seedS, stack = rest:match("^([%-%d]+)|([%-%d]+)|(.*)$")
    if teamS ~= nil then
        MCF_Invoke(S.EnchApplyTableSet, tonumber(colS), tonumber(rowS),
            S.EnchUnpackStack(stack), tonumber(seedS), tonumber(teamS))
        return
    end
    MCF_Invoke(S.EnchApplyTableSet, tonumber(colS), tonumber(rowS), S.EnchUnpackStack(rest))
end
-- 玩家附魔种子：载荷 = "teamId|seed"，首次成功附魔时由发起端广播；收端写进共同 data。
function MCF_EnchSeed(params)
    if type(params) ~= "string" then return end
    local S = (MCFunctions ~= nil) and MCFunctions.Stations or nil
    if type(S) ~= "table" or type(S.EnchSeedApply) ~= "function" then return end
    local teamS, seedS = params:match("^([%-%d]+)|(%d+)$")
    if teamS == nil then return end
    MCF_Invoke(S.EnchSeedApply, tonumber(teamS), tonumber(seedS))
end
function MCF_EnchTableLapis(params)
    if type(params) ~= "string" then return end
    local S = (MCFunctions ~= nil) and MCFunctions.Stations or nil
    if type(S) ~= "table" or type(S.EnchApplyTableLapis) ~= "function" then return end
    local colS, rowS, n = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return end
    MCF_Invoke(S.EnchApplyTableLapis, tonumber(colS), tonumber(rowS), tonumber(n))
end
function MCF_EnchAnvilSet(params)
    if type(params) ~= "string" then return end
    local S = (MCFunctions ~= nil) and MCFunctions.Stations or nil
    if type(S) ~= "table" or type(S.EnchApplyAnvilSet) ~= "function" then return end
    local colS, rowS, side, stack = params:match("^([%-%d]+)|([%-%d]+)|(%a+)|(.*)$")
    if colS == nil then return end
    MCF_Invoke(S.EnchApplyAnvilSet, tonumber(colS), tonumber(rowS), side,
        S.EnchUnpackStack(stack))
end
-- 酿造台格子同步：载荷 = "col|row|slot|count|item|extra|client"
-- 由 _MCF 根脚本的 MCF_BrewSet 经 CallScript 转来（跨模组事件只能由发起方的模组代发）。
-- 收端按绝对值幂等覆盖被改的那一格，进度与 active 由各端物理帧自己推进。
function mcf_functions_brew_apply(params)
    if type(params) ~= "string" or params == "" then return false end
    if MCFunctions == nil or MCFunctions.Stations == nil then return false end
    if type(MCFunctions.Stations.BrewApplyPacket) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFunctions.Stations.BrewApplyPacket, params)
    return ok and applied == true
end
-- 同名本地入口：本模组自身发包时直接命中这里
function MCF_BrewSet(params)
    if type(params) ~= "string" then return end
    MCF_Invoke(mcf_functions_brew_apply, params)
end
-- 熔炉单格同步：载荷 = "col|row|slot|count|item|dur|client"
-- 由 _MCF 根脚本的 MCF_FurnaceSlotSet 经 CallScript 转来（与酿造台同一条链路）。
-- 收端按绝对值幂等覆盖那一格；burn / cook 不进包，各端按共同帧自己推。
function mcf_functions_furnace_apply(params)
    if type(params) ~= "string" or params == "" then return false end
    if MCFunctions == nil or MCFunctions.Stations == nil then return false end
    if type(MCFunctions.Stations.FurnaceApplyPacket) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFunctions.Stations.FurnaceApplyPacket, params)
    return ok and applied == true
end
-- 合成接口
function mcf_functions_version()
    return F.version
end
function mcf_craft_register(spec)
    local recipe, err = Craft.Register(spec)
    if recipe == nil then
        return U.Result(false, err)
    end
    return U.Result(true, nil, { id = recipe.id })
end
function mcf_craft_register_many(list)
    if type(list) ~= "table" then
        return U.Result(false, "list must be a table")
    end
    local ids = {}
    local okCount, failCount = 0, 0
    for i = 1, #list do
        local recipe, err = Craft.Register(list[i])
        if recipe ~= nil then
            ids[#ids + 1] = recipe.id
            okCount = okCount + 1
        else
            failCount = failCount + 1
            LogLine("craft #" .. tostring(i) .. " failed: " .. tostring(err))
        end
    end
    return U.Result(failCount == 0,
        string.format("%d ok, %d failed", okCount, failCount),
        { ids = ids, ok = okCount, failed = failCount })
end
function mcf_craft_list()
    return Craft.List()
end
function mcf_craft_get(id)
    local recipe = Craft.Get(id)
    if recipe == nil then return U.Result(false, "unknown recipe") end
    return U.Result(true, nil, recipe)
end
function mcf_craft_find(item)
    if type(item) ~= "string" or item == "" then
        return U.Result(false, "item must be a string")
    end
    return U.Result(true, nil, Craft.FindByOutput(item))
end
function mcf_craft_remove(id)
    if not Craft.Remove(id) then
        return U.Result(false, "unknown recipe")
    end
    return U.Result(true)
end
function mcf_craft_revision()
    return Craft.Revision()
end
function mcf_craft_can(recipeId, playerId)
    local ok, err = Craft.CanMake(recipeId, playerId)
    return U.Result(ok, err)
end
function mcf_craft_make(recipeId, playerId)
    local ok, err = Craft.Make(recipeId, playerId)
    return U.Result(ok, err)
end
-- 按格子匹配配方（背包 2x2 / 工作台 3x3 用）
-- craft_grid = { { item=, count= } 或 nil, ... }，长度 = size*size，行优先
-- size = 2 或 3
-- 返回 { ok, data = { matched, recipe = { id, output, ingredients, grid } } }
-- 只核对，不改任何数据；扣材料由玩家模块在自己的格子里做。
function mcf_craft_match(grid, size)
    local recipe, err = Craft.MatchGrid(grid, tonumber(size) or 2)
    if recipe == nil then
        return U.Result(false, err, { matched = false })
    end
    return U.Result(true, nil, {
        matched = true,
        recipe = {
            id = recipe.id,
            output = { item = recipe.output.item, count = recipe.output.count },
            grid = recipe.grid,
            ingredients = recipe.ingredients,
        },
    })
end
-- 扣掉一次合成所需的材料后，格子应该变成什么样
-- grid / size 同上；recipeId = mcf_craft_match 返回的 id
-- 返回 { ok, data = { cells = { ... } } }（cells 里 nil = 空格）
function mcf_craft_consume_grid(grid, size, recipeId)
    local recipe = Craft.Get(recipeId)
    if recipe == nil then return U.Result(false, "unknown recipe") end
    local cells = Craft.ConsumeGrid(grid, tonumber(size) or 2, recipe)
    if cells == nil then return U.Result(false, "grid does not contain the recipe") end
    return U.Result(true, nil, { cells = cells })
end
-- 一次性批量合成：格子 + 份数 -> 扣完的格子 + 产物总数
function mcf_craft_consume_grid_many(grid, size, recipeId, times)
    local recipe = Craft.Get(recipeId)
    if recipe == nil then return U.Result(false, "unknown recipe") end
    times = math.floor(tonumber(times) or 1)
    if times < 1 then times = 1 end
    size = tonumber(size) or 2
    local current = grid
    local made = 0
-- 上限兜底：配方写错（材料不减）时不会死循环
    local guard = 0
    while made < times and guard < 1000 do
        guard = guard + 1
        local nextCells = Craft.ConsumeGrid(current, size, recipe)
        if nextCells == nil then break end
        current = nextCells
        made = made + 1
    end
    if made <= 0 then
        return U.Result(false, "grid does not contain the recipe")
    end
    local outCount = math.max(1, math.floor(tonumber(recipe.output.count) or 1))
    return U.Result(true, nil, {
        cells = current,
        made = made,
        item = recipe.output.item,
        count = outCount * made,
    })
end
-- 熔炼接口
function mcf_smelt_register(spec)
    local recipe, err = Smelt.Register(spec)
    if recipe == nil then
        return U.Result(false, err)
    end
    return U.Result(true, nil, { id = recipe.id })
end
function mcf_smelt_register_many(list)
    if type(list) ~= "table" then
        return U.Result(false, "list must be a table")
    end
    local ids = {}
    local okCount, failCount = 0, 0
    for i = 1, #list do
        local recipe, err = Smelt.Register(list[i])
        if recipe ~= nil then
            ids[#ids + 1] = recipe.id
            okCount = okCount + 1
        else
            failCount = failCount + 1
            LogLine("smelt #" .. tostring(i) .. " failed: " .. tostring(err))
        end
    end
    return U.Result(failCount == 0,
        string.format("%d ok, %d failed", okCount, failCount),
        { ids = ids, ok = okCount, failed = failCount })
end
function mcf_smelt_list()
    return Smelt.List()
end
function mcf_smelt_get(id)
    local recipe = Smelt.Get(id)
    if recipe == nil then return U.Result(false, "unknown recipe") end
    return U.Result(true, nil, recipe)
end
-- 某种原料能烧的所有配方（可能多条）
function mcf_smelt_find(item)
    if type(item) ~= "string" or item == "" then
        return U.Result(false, "item must be a string")
    end
    return U.Result(true, nil, Smelt.FindByInput(item))
end
function mcf_smelt_remove(id)
    if not Smelt.Remove(id) then
        return U.Result(false, "unknown recipe")
    end
    return U.Result(true)
end
function mcf_smelt_revision()
    return Smelt.Revision()
end
-- 扁平快照（跨模组专用通道）
-- 跨模组 CallScript 的返回值要过引擎的 LuaObject 转换，合成配方的 cells 是三层
-- 嵌套表（数组 -> 行数组 -> 格子表），实测会被截断，客户端拿到的配方表就成了空表，
-- 表现就是「物品列表有、点进去一条配方都没有」。这里把每条配方压成一个字符串，
-- 只往对面传「一层字符串数组」——这是最保守的形态，一定能完整过桥；
-- 还原由 _MCF/scripts/player/ui/08_jei.lua 的 JEI.ParseFlatCraft / ParseFlatSmelt 做。
-- craft 行： craft|id|产物|数量|宽|高|格子|材料
-- 格子：宽*高 段，";" 分隔，每段 "item:count" 或空
-- 材料："," 分隔，每段 "item:count"，tag 材料写成 "~tag:count"
-- smelt 行： smelt|id|产物|数量|原料:数量|燃料:数量
local FLAT_SEP = "|"
local FLAT_CELL = ";"
local FLAT_ITEM = ","
local FLAT_KV = ":"
local FLAT_TAG = "~"
local function FlatCount(value)
    local n = math.floor(tonumber(value) or 1)
    if n < 1 then n = 1 end
    return tostring(n)
end
-- 一个材料 -> "item:count" / "~tag:count"；材料表非法时返回 nil
local function FlatIngredient(ing)
    if type(ing) ~= "table" then return nil end
    local count = FlatCount(ing.count)
    if type(ing.item) == "string" and ing.item ~= "" then
        return ing.item .. FLAT_KV .. count
    end
    if type(ing.tag) == "string" and ing.tag ~= "" then
        return FLAT_TAG .. ing.tag .. FLAT_KV .. count
    end
    return nil
end
-- 物品名/标签 -> 这条配方里一共要几个（格子上的角标用它，而不是恒显示 1）
local function FlatCountMap(recipe)
    local byItem, byTag = {}, {}
    local list = recipe.ingredients
    if type(list) ~= "table" then return byItem, byTag end
    for i = 1, #list do
        local ing = list[i]
        if type(ing) == "table" then
            local count = math.floor(tonumber(ing.count) or 1)
            if count < 1 then count = 1 end
            if type(ing.item) == "string" and ing.item ~= "" then
                byItem[ing.item] = (byItem[ing.item] or 0) + count
            elseif type(ing.tag) == "string" and ing.tag ~= "" then
                byTag[ing.tag] = (byTag[ing.tag] or 0) + count
            end
        end
    end
    return byItem, byTag
end
local function FlatCellOf(cell, byItem, byTag)
    if type(cell) ~= "table" then return "" end
    local count = 1
    if type(cell.item) == "string" and cell.item ~= "" then
        count = byItem[cell.item] or 1
        return cell.item .. FLAT_KV .. FlatCount(count)
    end
    if type(cell.tag) == "string" and cell.tag ~= "" then
        count = byTag[cell.tag] or 1
        return FLAT_TAG .. cell.tag .. FLAT_KV .. FlatCount(count)
    end
    return ""
end
local function FlatCells(recipe)
    local width = math.floor(tonumber(recipe.width) or 3)
    local height = math.floor(tonumber(recipe.height) or 3)
    if width < 1 then width = 1 end
    if width > 3 then width = 3 end
    if height < 1 then height = 1 end
    if height > 3 then height = 3 end
    local byItem, byTag = FlatCountMap(recipe)
    local cells = recipe.cells
    local parts = {}
    local r, c, row, cell
    for r = 1, height do
        row = type(cells) == "table" and cells[r] or nil
        for c = 1, width do
            cell = type(row) == "table" and row[c] or nil
            parts[#parts + 1] = FlatCellOf(cell, byItem, byTag)
        end
    end
    return table.concat(parts, FLAT_CELL)
end
-- 全部合成配方（一层字符串数组，跨模组安全）
function mcf_craft_flat()
    local out = {}
    local list = Craft.List()
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local recipe = list[i]
        if type(recipe) == "table" and type(recipe.output) == "table"
            and type(recipe.output.item) == "string" and recipe.output.item ~= "" then
            local ingredients = recipe.ingredients
            local parts = {}
            if type(ingredients) == "table" then
                for k = 1, #ingredients do
                    local text = FlatIngredient(ingredients[k])
                    if text ~= nil then parts[#parts + 1] = text end
                end
            end
            local width = math.floor(tonumber(recipe.width) or 3)
            local height = math.floor(tonumber(recipe.height) or 3)
            if width < 1 then width = 1 end
            if width > 3 then width = 3 end
            if height < 1 then height = 1 end
            if height > 3 then height = 3 end
            -- 第 9 字段：s = 有序（写了 pattern），u = 无序（只有 ingredients）。
            -- JEI 的配方书靠它显示"有序配方 / 无序配方"，老客户端读到空值按有序处理。
            local shaped = (recipe.pattern ~= nil) and "s" or "u"
            out[#out + 1] = table.concat({
                "craft",
                tostring(recipe.id or ""),
                recipe.output.item,
                FlatCount(recipe.output.count),
                tostring(width),
                tostring(height),
                FlatCells(recipe),
                table.concat(parts, FLAT_ITEM),
                shaped,
            }, FLAT_SEP)
        end
    end
    return out
end
-- 全部熔炼配方（同上）
function mcf_smelt_flat()
    local out = {}
    local list = Smelt.List()
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local recipe = list[i]
        if type(recipe) == "table" and type(recipe.output) == "table"
            and type(recipe.output.item) == "string" and recipe.output.item ~= "" then
            out[#out + 1] = table.concat({
                "smelt",
                tostring(recipe.id or ""),
                recipe.output.item,
                FlatCount(recipe.output.count),
                FlatIngredient(recipe.input) or "",
                FlatIngredient(recipe.fuel) or "",
            }, FLAT_SEP)
        end
    end
    return out
end
-- 分块通道：跨模组单次返回体过大时引擎会截断（表现为「拿到了表但没有元素」）。
-- 客户端在整表解析失败时按 offset/limit 逐块拉，绕开单次体积限制。
local function FlatChunk(rows, offset, limit)
    local out = {}
    if type(rows) ~= "table" then return out end
    local start = math.floor(tonumber(offset) or 0) + 1
    local count = math.floor(tonumber(limit) or 16)
    if start < 1 then start = 1 end
    if count < 1 then count = 1 end
    if count > 256 then count = 256 end
    local last = start + count - 1
    if last > #rows then last = #rows end
    local i
    for i = start, last do
        out[#out + 1] = rows[i]
    end
    return out
end
function mcf_craft_flat_chunk(offset, limit)
    return FlatChunk(mcf_craft_flat(), offset, limit)
end
function mcf_smelt_flat_chunk(offset, limit)
    return FlatChunk(mcf_smelt_flat(), offset, limit)
end
-- 单字符串通道：跨模组返回"表"有被引擎转成 userdata / 截断的风险，返回"字符串"
-- 最稳（LuaObject 一定按原样过桥）。整张配方表压成一行一行拼起来的文本。
local FLAT_LINE = "\n"
function mcf_craft_flat_text()
    local rows = mcf_craft_flat()
    if type(rows) ~= "table" then return "" end
    local out = {}
    local i
    for i = 1, #rows do
        if type(rows[i]) == "string" then out[#out + 1] = rows[i] end
    end
    return table.concat(out, FLAT_LINE)
end
function mcf_smelt_flat_text()
    local rows = mcf_smelt_flat()
    if type(rows) ~= "table" then return "" end
    local out = {}
    local i
    for i = 1, #rows do
        if type(rows[i]) == "string" then out[#out + 1] = rows[i] end
    end
    return table.concat(out, FLAT_LINE)
end
-- 通道自检：返回一个短字符串（单值最能过桥），JEI 面板在配方为空时直接显示它，
-- 不用翻游戏日志就能看出到底卡在哪一段。
function mcf_jei_probe()
    local craft = 0
    local smelt = 0
    local okCraft, craftList = MCF_Invoke(Craft.List)
    if okCraft and type(craftList) == "table" then craft = #craftList end
    local okSmelt, smeltList = MCF_Invoke(Smelt.List)
    if okSmelt and type(smeltList) == "table" then smelt = #smeltList end
    local out = "craft=" .. tostring(craft) .. " smelt=" .. tostring(smelt)
    local okFlat, flatCraft = MCF_Invoke(mcf_craft_flat)
    if okFlat and type(flatCraft) == "table" then
        out = out .. " flat=" .. tostring(#flatCraft)
    else
        out = out .. " flat=err"
    end
    return out
end
function mcf_smelt_can(recipeId, playerId)
    local ok, err = Smelt.CanMake(recipeId, playerId)
    return U.Result(ok, err)
end
function mcf_smelt_make(recipeId, playerId)
    local ok, err = Smelt.Make(recipeId, playerId)
    return U.Result(ok, err)
end
-- 功能方块 / 场景 GUI（工作台、熔炉）
-- 框架的右键处理会把“鼠标格 + 方块名”送进来；返回 true = 已打开 GUI，
-- 框架就吞掉这次右键，不再走放置方块。
function mcf_functions_open_at(col, row, block)
    local ok, requested = MCF_Invoke(ST.RequestOpenAt, tonumber(col), tonumber(row), block)
    if not ok then
        LogLine("open_at failed: " .. tostring(requested))
        return false
    end
    return requested == true
end
-- 判断某个方块名是不是功能方块；返回 GUI 类型（"crafting" / "furnace"）或 nil
-- 框架右键时先问这个：工作台交给玩家模块的格子界面，
-- 熔炉直接用本模块的熔炉面板。这样避免"框架 -> 功能模块 -> 玩家模块"
-- 三层嵌套 CallScript。
function mcf_functions_station_kind(block)
    if type(block) ~= "string" or block == "" then return nil end
    local def = F.FuncBlocks.Get(block)
    if def == nil then return nil end
    if def.kind == "furnace" then return "furnace" end
    if def.kind == "chest" then return "chest" end
    if def.kind == "enderchest" then return "enderchest" end
    if def.kind == "enchant_table" then return "enchant_table" end
    if def.kind == "anvil" then return "anvil" end
    return "crafting"
end
-- 功能方块面板（工作台 / 熔炉 / 箱子）的位置：给框架的玩家模块用。
-- 这三套界面共用同一套坐标（StationX / StationY），工作台面板尺寸和熔炉/箱子
-- 一样是 352x332，所以框架侧直接问这里，别再自己写一份默认值。
-- 返回 { x, y, listWidth }（屏幕像素）。
function mcf_functions_station_pos()
    local C = (MCFunctions ~= nil and MCFunctions.Config) or {}
    return {
        x = tonumber(C.StationX) or 170,
        y = tonumber(C.StationY) or 70,
        listWidth = tonumber(C.StationListWidth) or 330,
    }
end
-- 起床战争村民商店：直接复用箱子面板（ST.kind = "shop"，虚拟内容，点击 = 购买）
-- pid = 买家玩家编号
-- items = { { id = "wool_white", item = "white_wool", count = 8,
-- price = 1, label = "白羊毛" }, ... }
-- level = 买家当前等级（data 表按脚本隔离，面板模块读不到 _MCF 的等级，
-- 所以由 _MCF 在打开时和等级变化时推进来）
function mcf_functions_open_shop(pid, items, title, level)
    local ok, opened = MCF_Invoke(ST.OpenShop, tonumber(pid), items, title, tonumber(level))
    if not ok then
        LogLine("open_shop failed: " .. tostring(opened))
        return false
    end
    return opened == true
end
-- 商店面板等级同步（_MCF 的 shop.lua 在等级变化时调用）
function mcf_functions_shop_wallet(level)
    if type(ST.SetShopLevel) ~= "function" then return false end
    local ok, res = MCF_Invoke(ST.SetShopLevel, tonumber(level))
    if not ok then
        LogLine("shop wallet failed: " .. tostring(res))
        return false
    end
    return res == true
end
-- 熔炉面板（由框架在靠近 + 右键时调用）
function mcf_functions_open_furnace(col, row)
    local ok, requested = MCF_Invoke(ST.RequestOpenAt, tonumber(col), tonumber(row), "furnace")
    if not ok then
        LogLine("open_furnace failed: " .. tostring(requested))
        return false
    end
    return requested == true
end
-- 箱子面板（普通箱子，单格 27 格）
function mcf_functions_open_chest(col, row)
-- 打开前把“开局没灌进去”的箱子补上：种子表存在就已经确定内容，
-- 即使当初的 seed 调用失败或被数据恢复覆盖，也不至于开出一个空箱。
    if type(ST.EnsureChestSeeded) == "function" then
        MCF_Invoke(ST.EnsureChestSeeded, col, row)
    end
    local ok, requested = MCF_Invoke(ST.RequestOpenAt, tonumber(col), tonumber(row), "chest")
    if not ok then
        LogLine("open_chest failed: " .. tostring(requested))
        return false
    end
    return requested == true
end
-- 末影箱面板（每人一份个人仓库，与格子坐标无关）
function mcf_functions_open_ender_chest(col, row)
    local ok, requested = MCF_Invoke(ST.RequestOpenAt, tonumber(col), tonumber(row), "ender_chest")
    if not ok then
        LogLine("open_ender_chest failed: " .. tostring(requested))
        return false
    end
    return requested == true
end
-- 灌箱子（饥饿游戏用）：把一批物品直接写进某个格子的箱子。
-- 与"打开界面再放东西"不同，这里**不依赖 ST.cell**（面板可能根本没打开），
-- 所以走 ST.SeedChestAt 直接写共同容器表。
-- slots = { { slot = 1..27, item = "...", count = n }, ... }
-- 也接受 "slot|item|count;..." 字符串（跨模组通道更稳）。
-- 注意：MCF_CallScript 会把外层数组 unpack 成位置参数，所以这里必须收
-- (col, row, slots) 三个参数，而不是一张 args 表；旧的表写法一并兼容。
-- 返回实际写入的格子数（number）；失败返回 0。
local function ParseChestSlots(payload)  -- 解析压缩槽位串
    local out = {}
    if type(payload) ~= "string" or payload == "" then return out end
    for chunk in string.gmatch(payload, "[^;]+") do
        local slotS, item, countS = string.match(chunk, "^([^|]*)|([^|]*)|([^|]*)$")
        local slot = tonumber(slotS)
        local count = tonumber(countS)
        if slot ~= nil and slot >= 1 and slot <= 27
            and type(item) == "string" and item ~= ""
            and count ~= nil and count > 0 then
            out[#out + 1] = { slot = math.floor(slot), item = item, count = math.floor(count) }
        end
    end
    return out
end
function mcf_functions_seed_chest(col, row, slots)
    if type(col) == "table" then
        local args = col
        col = args[1] or args.col
        row = args[2] or args.row
        slots = args[3] or args.slots
    end
    col = tonumber(col)
    row = tonumber(row)
    if type(slots) == "string" then slots = ParseChestSlots(slots) end
    if col == nil or row == nil or type(slots) ~= "table" then
        LogLine("seed_chest failed: bad args col=" .. tostring(col)
            .. " row=" .. tostring(row) .. " slots=" .. type(slots))
        return 0
    end
    if type(ST.SeedChestAt) ~= "function" then
        LogLine("seed_chest failed: ST.SeedChestAt missing")
        return 0
    end
    -- MCF_Invoke 会保留多返回值：第 2 个是本函数的“成功”标志，
    -- 第 3 个才是写入格数（写成两个变量会把成功标志当成 filled）。
    local ok, callOk, filled = MCF_Invoke(ST.SeedChestAt, math.floor(col), math.floor(row), slots)
    if not ok or callOk ~= true then
        LogLine("seed_chest failed: " .. tostring(callOk))
        return 0
    end
    local n = tonumber(filled) or 0
-- 逐箱成功流水只写 log.txt：一局几十上百箱，上屏会把控制台刷满。
    LogLineFile("seed_chest col=" .. tostring(col) .. " row=" .. tostring(row)
        .. " entries=" .. tostring(#slots) .. " filled=" .. tostring(n))
    return n
end
-- 方块被拆掉时的钩子：箱子里有东西就吐出来
function mcf_functions_on_block_broken(name, col, row, seed, dim)
    if name == "furnace" or name == "furnace_lit" then
        if type(ST.StampFurnaceBroken) == "function" then
            MCF_Invoke(ST.StampFurnaceBroken, col, row, seed)
        end
        return 0
    end
    if name == "enchanting_table" or name == "anvil" then
-- 附魔台 / 铁砧：格内物品散落回方块位置，记录一并清掉（与箱子被拆同一条路径）
        if type(ST.EnchOnBroken) == "function" then
            local okE, droppedE = MCF_Invoke(ST.EnchOnBroken, name, col, row, seed, dim)
            if okE then return tonumber(droppedE) or 0 end
            LogLine("ench break failed: " .. tostring(droppedE))
        end
        return 0
    end
    if name ~= "chest" then return 0 end
    local ok, dropped = MCF_Invoke(ST.OnChestBroken, col, row, seed)
    if not ok then
        LogLine("chest break failed: " .. tostring(dropped))
        return 0
    end
    return tonumber(dropped) or 0
end
-- 取出箱子内容物交给调用方（不生成掉落物）：返回 "槽位:物品:数量|..."。
-- ★ 掉落物由 _MCF（Grid.ChestBreak.Drop）在自己的脚本上下文里生成：
-- 这里再回调 _MCF 去拿世界坐标 / 生成掉落物是二层嵌套 CallScript，
function mcf_functions_take_chest(col, row)
    if type(ST.TakeChestContents) ~= "function" then return nil end
    local ok, text = MCF_Invoke(ST.TakeChestContents, col, row)
    if not ok then
        LogLine("take chest failed: " .. tostring(text))
        return nil
    end
    if type(text) ~= "string" or text == "" then return nil end
    return text
end
function mcf_functions_close()
    return ST.Close() == true
end
function mcf_functions_station_visible()
    return ST.IsVisible()
end
-- ---------------------------------------------------------------- 酿造台（只读查询）
-- 配方与推进都在世界侧（station/85_brew.lua），玩家侧的界面只负责画和读：
-- 两侧共用同一份表，界面上的"能不能酿"和真实推进绝不会不一致。
-- 返回 { ok, data = { output = 产物 id } }；没配方时 ok = false
function mcf_functions_brew_result(base, material)
    if type(ST.BrewResult) ~= "function" then
        return U.Result(false, "brew not loaded")
    end
    local out = ST.BrewResult(base, material)
    if out == nil then return U.Result(false, "no recipe") end
    return U.Result(true, nil, { output = out })
end
-- 某物品能不能当基底 / 材料 / 燃料
function mcf_functions_brew_classify(item)
    if type(ST.BrewIsBottle) ~= "function" then
        return U.Result(false, "brew not loaded")
    end
    return U.Result(true, nil, {
        bottle = ST.BrewIsBottle(item) == true,
        ingredient = ST.BrewIsIngredient(item) == true,
        fuel = (ST.BrewFuelValue(item) or 0) > 0,
        fuelValue = ST.BrewFuelValue(item) or 0,
    })
end
-- 某台酿造台的状态快照（面板每显示帧读一次）
-- 返回 { ok, data = { input, inputCount, fuel, fuelCount, fuelLeft,
--                    bottle1..3, bottle1Count.., progress, active,
--                    frac, fuelFrac } }
local function BrewStack(s)
    if type(s) ~= "table" or type(s.item) ~= "string" then return nil, 0 end
    return s.item, tonumber(s.count) or 0
end
function mcf_functions_brew_state(col, row)
    if type(ST.BrewState) ~= "function" then
        return U.Result(false, "brew not loaded")
    end
    -- create = true：面板一打开就把这台的状态表建出来，
    -- 否则第一次读会拿到 nil，界面误判成"这台不存在"。
    local st = ST.BrewState(col, row, true)
    if type(st) ~= "table" then return U.Result(false, "no such stand") end
    local ii, ic = BrewStack(st.input)
    -- 燃料的实物堆在 fuelStack，不在 fuel（fuel 这个字段早先被当作"还能酿几次"用过）
    local fi, fc = BrewStack(st.fuelStack)
    local b1, b1c = BrewStack(st.bottle1)
    local b2, b2c = BrewStack(st.bottle2)
    local b3, b3c = BrewStack(st.bottle3)
    return U.Result(true, nil, {
        col = st.col, row = st.row,
        input = ii, inputCount = ic,
        fuel = fi, fuelCount = fc,
        fuelLeft = ST.BrewFuelLeft(st),
        bottle1 = b1, bottle1Count = b1c,
        bottle2 = b2, bottle2Count = b2c,
        bottle3 = b3, bottle3Count = b3c,
        progress = st.progress or 0,
        active = st.active == true,
        frac = ST.BrewFrac(st),
        fuelFrac = ST.BrewFuelFrac(st),
        recipeCount = ST.BrewRecipeCount(),
    })
end
-- 全部酿造配方（JEI 图鉴用）：{ ok, data = { { base, material, output }, ... } }
function mcf_functions_brew_recipes()
    if type(ST.BrewRecipeCount) ~= "function" then
        return U.Result(false, "brew not loaded")
    end
    local all = ST.BrewAllRecipes and ST.BrewAllRecipes() or nil
    return U.Result(true, nil, all or {})
end
-- 往酿造台某一格放东西（玩家面板每点一下就调一次，走同环境直取，零跨进程开销）
-- field: "input" / "fuel" / "bottle1".."bottle3"
-- 返回 { ok, data = { put = 实际放入数量 } }
local BREW_FIELD_OK = { input = true, fuel = true,
    bottle1 = true, bottle2 = true, bottle3 = true }
function mcf_functions_brew_add(col, row, field, item, count)
    if type(ST.BrewAdd) ~= "function" then return U.Result(false, "brew not loaded") end
    if BREW_FIELD_OK[field] ~= true then return U.Result(false, "bad field") end
    if type(item) ~= "string" or item == "" then return U.Result(false, "bad item") end
    local put = ST.BrewAdd(col, row, field, item, count)
    return U.Result(true, nil, { put = tonumber(put) or 0 })
end
-- 从某一格取走（返回取得的物品与数量，面板拿它当"手上那一摞"）
function mcf_functions_brew_take(col, row, field, count)
    if type(ST.BrewTake) ~= "function" then return U.Result(false, "brew not loaded") end
    if BREW_FIELD_OK[field] ~= true then return U.Result(false, "bad field") end
    local item, got = ST.BrewTake(col, row, field, count)
    if item == nil or (tonumber(got) or 0) <= 0 then
        return U.Result(false, "empty")
    end
    return U.Result(true, nil, { item = item, count = tonumber(got) or 0 })
end
-- 整格写入（绝对值）。count <= 0 表示清空该格。
function mcf_functions_brew_set(col, row, field, item, count)
    if type(ST.BrewSet) ~= "function" then return U.Result(false, "brew not loaded") end
    if BREW_FIELD_OK[field] ~= true then return U.Result(false, "bad field") end
    local ok = ST.BrewSet(col, row, field, item, count)
    return U.Result(ok == true, "rejected", { applied = ok == true })
end
-- Q 键：只丢鼠标悬浮的那一格（面板打开时不允许丢快捷栏选中格）
-- whole = true 整摞，false 只丢 1 个（Ctrl+Q）
function mcf_functions_drop_hovered(whole)
    local ok, dropped = MCF_Invoke(ST.DropHovered, whole == true)
    if not ok then
        LogLine("drop-hovered failed: " .. tostring(dropped))
        return false
    end
    return dropped == true
end
-- 熔炉状态查询（只读，不改任何共享数据）
-- 返回 { ok, data = { col, row, input, inputCount, fuel, fuelCount,
-- output, outputCount, burn, burnMax, cook, lit } }
-- input / fuel / output 都是物品名（空槽为 nil）；
-- 没有打开中的熔炉时返回 ok = false。
local function StackOf(s)
    if type(s) ~= "table" then return nil, 0 end
    return s.item, tonumber(s.count) or 0
end
function mcf_functions_furnace_state()
    local st = ST.FurnaceState(false)
    if type(st) ~= "table" then
        return U.Result(false, "no active furnace")
    end
    local ii, ic = StackOf(st.input)
    local fi, fc = StackOf(st.fuel)
    local oi, oc = StackOf(st.output)
    return U.Result(true, nil, {
        col = st.col, row = st.row,
        input = ii, inputCount = ic,
        fuel = fi, fuelCount = fc,
        output = oi, outputCount = oc,
        burn = st.burn or 0, burnMax = st.burnMax or 0,
        cook = st.cook or 0,
        lit = st.lit == true,
    })
end
-- 当前打开的熔炉坐标：返回 { ok, data = { col, row } }；没打开时 ok = false
function mcf_functions_station_at()
    local cell = ST.cell
    if type(cell) ~= "table" then
        return U.Result(false, "no station open")
    end
    return U.Result(true, nil, { col = cell.col, row = cell.row })
end
-- 注册表自检：一次问清合成 / 熔炼 / 功能方块三张表的规模
-- 返回 { ok, data = { craft, smelt, funcBlocks, version } }
function mcf_functions_stat()
    return U.Result(true, nil, {
        craft = #Craft.List(),
        smelt = #Smelt.List(),
        funcBlocks = #F.FuncBlocks.List(),
        version = F.version,
    })
end
-- 功能方块注册
function mcf_funcblock_register(spec)
    local def, err = F.FuncBlocks.Register(spec)
    if def == nil then return U.Result(false, err) end
    return U.Result(true, nil, { block = def.block, kind = def.kind, grid = def.grid })
end
function mcf_funcblock_list()
    local out = {}
    for i = 1, #F.FuncBlocks.order do
        local def = F.FuncBlocks.order[i]
        out[#out + 1] = {
            block = def.block,
            kind = def.kind,
            grid = def.grid,
            label = def.label,
        }
    end
    return out
end
function mcf_funcblock_get(block)
    local def = F.FuncBlocks.Get(block)
    if def == nil then return U.Result(false, "unknown functional block") end
    return U.Result(true, nil, {
        block = def.block,
        kind = def.kind,
        grid = def.grid,
        label = def.label,
    })
end
function mcf_funcblock_remove(block)
    if not F.FuncBlocks.Remove(block) then
        return U.Result(false, "unknown functional block")
    end
    return U.Result(true)
end
-- 引擎回调
local ctrlDown = false
-- 游戏模式闸门：Editor 里整套脚本停摆（不初始化 / 不更新 / 不渲染 / 不吃键）
-- Skirmish / Sandbox、或多人局装了调试解锁模组时，调试快捷键才可用。
local MCF_MODE_DISABLED = nil
local function MCFCurrentMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
local function MCFScriptDisabled()
    if MCF_MODE_DISABLED == nil then
        MCF_MODE_DISABLED = (MCFCurrentMode() == "Editor")
    end
    return MCF_MODE_DISABLED == true
end
function MCFunctions.Load(gameStart)
    MCF_MODE_DISABLED = nil
    if MCFScriptDisabled() then return end
-- 配方是静态数据，跨端一致：加载期就注册好（RegisterDefaults 幂等）
    F.Recipes.RegisterDefaults()
    ST.Reset()
    LogLine("loaded v" .. F.version
        .. " craft=" .. tostring(#Craft.List())
        .. " smelt=" .. tostring(#Smelt.List())
        .. " funcblocks=" .. tostring(#F.FuncBlocks.order))
end
function MCFunctions.Update(frame)
    if MCFScriptDisabled() then return end
-- 日志器自愈：dofile 那一刻 Log 可能还不存在，装好之后立即 no-op
    if MCFLog ~= nil and MCFLog.patched ~= true and type(MCFLog.Ensure) == "function" then
        MCF_Invoke(MCFLog.Ensure)
    end
-- 熔炉状态按物理帧推进（面板没开也要烧）
    local ok, err = MCF_Invoke(ST.Update, frame)
    if not ok then LogLineFile("station update failed: " .. tostring(err)) end
end
function MCFunctions.OnUpdate(timeDelta)
    if MCFScriptDisabled() then return end
-- 功能方块 GUI 的刷新（背包数量、熔炉进度）
    local ok, err = MCF_Invoke(ST.OnFrame, timeDelta)
    if not ok then LogLineFile("station frame failed: " .. tostring(err)) end
end
function MCFunctions.OnRestart()
    if MCFScriptDisabled() then return end
    ST.Close()
end
-- 离开战局：引擎清控件，本地状态跟着复位
function MCFunctions.Cleanup()
    if MCFScriptDisabled() then return end
    ST.Reset()
end
function MCFunctions.OnKey(key, down)
    if MCFScriptDisabled() then return false end
    if type(key) ~= "string" then return false end
    if key == "left control" or key == "right control" then
        ctrlDown = (down == true)
        return false
    end
-- Shift 状态：快速转移用（引擎把修饰键当独立按键送进来）
-- 左右 Shift 都要松开才算松开。
    if key == "left shift" or key == "right shift" then
        if down == true then
            ST.shiftDown = true
        else
            ST.shiftDown = false
        end
-- 不 return：Shift 还要传下去给别的逻辑
    end
-- 数字键 1..9：熔炉界面开着时，把鼠标指着的物品送去快捷栏第 n 格
    if down == true and ctrlDown ~= true and ST.IsVisible() then
        local n = tonumber(key)
        if n ~= nil then
            n = math.floor(n)
            if n >= 1 and n <= 9 then
                local okd, moved = MCF_Invoke(ST.OnDigitKey, n)
                if okd and moved == true then return true end
            end
        end
    end
-- 鼠标左/右键交给熔炉 / 工作台界面（格子点击）
    if key == "mouse left" or key == "mouse right" then
        if ST.IsVisible() then
            local okm, handled = MCF_Invoke(ST.OnMouse, key, down == true)
            if okm and handled then return true end
        end
        return false
    end
-- C 键的配方面板（快速合成 / 快速熔炼）已整体删除，这里不再吃任何按键
    return false
end
function MCFunctions.OnControlActivated(name, code, doubleClick)  -- MCFunctions响应控件Activated 用于模组入口
    if MCFScriptDisabled() then return false end
-- 功能方块 GUI（关闭 / 翻页 / 配方行 / 放料按钮）
    local ok, handled = MCF_Invoke(ST.OnControlActivated, name)
    if ok and handled == true then return true end
    return false
end
