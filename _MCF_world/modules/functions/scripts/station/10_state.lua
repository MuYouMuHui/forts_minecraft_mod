-- 10_state.lua —— 自 station.lua 拆出（原 542-928 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local Config = E.Config
local Craft = E.Craft
local F = E.F
local LangPick = E.LangPick
local ST = E.ST
local STLog = E.STLog
local STTickLog = E.STTickLog
local Smelt = E.Smelt
local U = E.U
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 功能方块注册表
F.FuncBlocks = F.FuncBlocks or {}
local FB = F.FuncBlocks
FB.byName = FB.byName or {}
FB.order = FB.order or {}
function FB.Register(spec)
    if type(spec) ~= "table" then return nil, "spec must be a table" end
    local block = U.String(spec.block or spec.name)
    if block == nil then return nil, "missing block name" end
    local kind = U.String(spec.kind) or "crafting_table"
    if kind ~= "crafting_table" and kind ~= "furnace" and kind ~= "chest"
        and kind ~= "enderchest" and kind ~= "enchant_table" and kind ~= "anvil" then
        return nil, "unknown functional block kind: " .. tostring(kind)
    end
    if FB.byName[block] ~= nil then FB.Remove(block) end
    local def = {
        block = block,
        kind = kind,
        label = U.String(spec.label) or block,
        grid = U.Int(spec.grid, kind == "crafting_table" and 3 or 1, 1, 3),
    }
    FB.byName[block] = def
    FB.order[#FB.order + 1] = def
    return def
end
function FB.Remove(block)
    if FB.byName[block] == nil then return false end
    FB.byName[block] = nil
    for i = #FB.order, 1, -1 do
        if FB.order[i].block == block then table.remove(FB.order, i) end
    end
    return true
end
function FB.Get(block)
    return FB.byName[block]
end
function FB.List()
    return FB.order
end
-- 默认功能方块：工作台、熔炉
FB.Register({ block = "crafting_table", kind = "crafting_table", grid = 3, label = "工作台" })
FB.Register({ block = "furnace", kind = "furnace", label = "熔炉" })
FB.Register({ block = "furnace_lit", kind = "furnace", label = "熔炉" })
-- 普通箱子：单格 27 格存储，不做相邻大箱子合并
FB.Register({ block = "chest", kind = "chest", label = "箱子" })
-- 末影箱：界面外观与箱子一致（27 格），但内容是**每个玩家各一份**的个人仓库。
-- ST.ender = true 时面板走 chest 的全部点击/拖拽逻辑，只有取数据的入口换成
-- ST.EnderState（见 container_sync.lua），因此 27 格界面的代码零改动。
FB.Register({ block = "ender_chest", kind = "enderchest", label = "末影箱" })
-- 附魔拓展的两台设备：界面由 87_ench.lua 提供，交互与箱子 / 熔炉共用同一份。
-- 这两行只是"方块名 -> 界面"的映射，方块与物品本身仍由 _MCF_enchant 注册。
FB.Register({ block = "enchanting_table", kind = "enchant_table", label = "附魔台" })
FB.Register({ block = "anvil", kind = "anvil", label = "铁砧" })
-- 列表 / 当前配方
function ST.List()
    if ST.kind == "furnace" then
        return (Smelt ~= nil) and Smelt.recipes or {}
    end
    return (Craft ~= nil) and Craft.ListFitting(ST.gridSize or 3) or {}
end
local function SelectedRecipe()
    local list = ST.List()
    local recipe = list[ST.selected]
    if recipe == nil then recipe = list[1] end
    return recipe
end
ST.SelectedRecipe = SelectedRecipe
local function RowsPerPage()
    return (ST.kind == "furnace") and 5 or 7
end
-- 熔炉状态
local function KeyOf(col, row)
    return tostring(col) .. ":" .. tostring(row)
end
function ST.FurnaceState(create)
    if ST.cell == nil then return nil end
    if type(data) ~= "table" then return nil end
    data.mcfFurnace = data.mcfFurnace or {}
    local key = KeyOf(ST.cell.col, ST.cell.row)
    local state = data.mcfFurnace[key]
    if type(state) ~= "table" then
        if create ~= true then return nil end
        state = {
            col = ST.cell.col,
            row = ST.cell.row,
            burn = 0,
            burnMax = 0,
            cook = 0,
            lit = false,
        }
        data.mcfFurnace[key] = state
    end
    return state
end
local function StackCount(stack)
    if type(stack) ~= "table" then return 0 end
    if type(stack.item) ~= "string" then return 0 end
    return math.max(0, math.floor(tonumber(stack.count) or 0))
end
local function StackText(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" or StackCount(stack) <= 0 then
        return LangPick("空", "empty")
    end
    return string.format("%s x%d", B.ItemLabel(stack.item), StackCount(stack))
end
local function AddStack(state, field, item, count, maxStack)
    if type(state) ~= "table" or type(item) ~= "string" then return false end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    local stack = state[field]
    if type(stack) == "table" and stack.item == item then
        local room = maxStack - StackCount(stack)
        local add = math.min(room, count)
        if add <= 0 then return false end
        stack.count = StackCount(stack) + add
        return true
    end
    if stack ~= nil then return false end
    state[field] = { item = item, count = math.min(count, maxStack) }
    return true
end
-- 点燃 / 熄灭时换方块外观
local function ApplyLit(state, lit)
    if type(state) ~= "table" or state.col == nil then return end
    if (state.lit == true) == lit then return end
    local current = B.RawBlockAt(state.col, state.row)
    if current ~= "furnace" and current ~= "furnace_lit" then return end
    local want = lit and "furnace_lit" or "furnace"
    if current == want or B.SetBlockSync(state.col, state.row, want) then state.lit = lit end
end
-- 把炉子里的东西吐到世界里（方块被挖掉时）
local function DropFurnaceContents(key, state)
    local x, y = B.WorldFromCell(state.col, state.row)
    if x == nil then return end
    local stamp = nil
    if type(state.brokenSeed) == "string" and state.brokenSeed ~= "" then
        stamp = "act_" .. state.brokenSeed
    else
-- 没有共同批次戳时按"格子 + 校验周期"拼一个各端一致的键：
-- 本机自增序号会让各端生成不同的掉落键，谁先认领谁拿走，其余端各吐一份。
        local frame = math.floor(tonumber(ST.frame) or 0)
        stamp = string.format("cell_%d_%d_%d", math.floor(tonumber(state.col) or 0),
            math.floor(tonumber(state.row) or 0), frame - frame % 50)
    end
    local fields = { "input", "fuel", "output" }
    for i = 1, #fields do
        local stack = state[fields[i]]
        if type(stack) == "table" and type(stack.item) == "string" and StackCount(stack) > 0 then
            local dropKey = "furnace:" .. tostring(key) .. ":" .. stamp .. ":" .. fields[i]
            B.DropItem(stack.item, StackCount(stack), x, y, dropKey, stack.dur)
        end
    end
end
-- 熔炉被共同挖掘事件确认拆掉：给炉子状态盖一个各端一致的批次戳。
-- ValidateFurnaces 是各端自己轮询的（最晚 50 帧后才发现方块没了），
-- 那时已经没有报文上下文；靠这里在 MCF_BlockAction 事件里先盖好章，
-- 轮询吐物时 DropFurnaceContents 取用的是同一个 brokenSeed。
function ST.StampFurnaceBroken(col, row, seed)  -- 熔炉被共同挖掘事件确认拆掉：给炉子状态盖一个各端一致的批次戳。
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil or type(data) ~= "table" then return false end
    if type(seed) ~= "string" or seed == "" then return false end
    data.mcfFurnace = data.mcfFurnace or {}
    local key = KeyOf(col, row)
    local state = data.mcfFurnace[key]
    if type(state) ~= "table" or state.col == nil then return false end
    state.brokenSeed = seed
    return true
end
-- 方块被拆：清掉状态并吐东西
local function ValidateFurnaces()
    if type(data) ~= "table" or type(data.mcfFurnace) ~= "table" then return end
    for key, state in MCF_SortedPairs(data.mcfFurnace) do
        if type(state) == "table" and state.col ~= nil then
            local current = B.RawBlockAt(state.col, state.row)  -- 框架未就绪时保留共同容器内容
            if current ~= nil and current ~= "furnace" and current ~= "furnace_lit" then
                DropFurnaceContents(key, state)
                data.mcfFurnace[key] = nil
                if ST.cell ~= nil and KeyOf(ST.cell.col, ST.cell.row) == key then
                    ST.Close()
                end
            end
        end
    end
end
-- 箱子容量常量：必须定义在 SeedChestAt / EnsureChestSeeded 之前。
-- 这两个函数在文件靠前的位置就用到 CHEST_SLOTS，而 Lua 的 local 是"声明点之后
-- 才可见"，原来写在下面（Refresh 之前）时这里是 nil —— 表现就是
-- · ST.SeedChestAt：比较 index <= CHEST_SLOTS 报 attempt to compare number with nil
-- （饥饿游戏的箱子一个都灌不进去 → 开出来全是空箱）；
-- · ST.EnsureChestSeeded -> ChestItemCount：'for' limit must be a number，
-- 而它被 ST.Update 每帧调用，于是控制台一直刷 "station update failed"。
local CHEST_COLS = 9
local CHEST_ROWS = 3
local CHEST_SLOTS = CHEST_COLS * CHEST_ROWS
-- 灌箱子（饥饿游戏）：直接给任意格子的箱子写内容，不依赖面板是否打开。
-- slots = { { slot = 1..CHEST_SLOTS, item = "...", count = n }, ... }
-- 返回写进去的格子数。
-- 与 ST.ChestSetSlot 的区别：那个用的是 ST.cell（当前打开的箱子），
-- 开局阶段根本没有打开的箱子，所以必须能显式指定 col/row。
function ST.SeedChestAt(col, row, slots)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil or type(slots) ~= "table" then return false, 0 end
    if type(data) ~= "table" then return false, 0 end
    col, row = math.floor(col), math.floor(row)
    data.mcfChests = data.mcfChests or {}
    local key = KeyOf(col, row)
    local chest = data.mcfChests[key]
    if type(chest) ~= "table" then
        chest = { col = col, row = row }
        data.mcfChests[key] = chest
    end
    chest.col, chest.row, chest.writeFrame = col, row, tonumber(ST.frame) or 0
    -- 灌箱是整箱替换而非追加：每次使用全新的槽位表，旧箱/上次生成结果不得残留。
    chest.slots = {}
    -- 同时把“这一箱本来该有什么”存一份：开箱时如果主表被数据恢复 / 重连
    -- 覆盖成空箱，可以据此原地补回来（ST.EnsureChestSeeded）。
    data.mcfChestSeeds = data.mcfChestSeeds or {}
    local seeds = {}
    local filled = 0
    for i = 1, #slots do
        local entry = slots[i]
        if type(entry) == "table" then
            local index = math.floor(tonumber(entry.slot or entry[1]) or 0)
            local item = entry.item or entry[2]
            local count = math.floor(tonumber(entry.count or entry[3]) or 0)
-- 堆叠上限收敛：超出单格上限的数量一旦落进共同表，
-- 玩家取物时容器事务校验会整笔拒绝（界面表现为"本次操作已回滚"）。
            if type(item) == "string" and item ~= "" and count > 0 then
                local cap = tonumber(B.MaxStackOf(item))
                if cap ~= nil and cap >= 1 then
                    cap = math.floor(cap)
                    if count > cap then count = cap end
                end
            end
            if index >= 1 and index <= CHEST_SLOTS
                and type(item) == "string" and item ~= "" and count > 0 then
                chest.slots[index] = { item = item, count = count }
                seeds[#seeds + 1] = { slot = index, item = item, count = count }
                filled = filled + 1
                -- 面板如果恰好开在这个箱子上，顺手刷新一次
                if ST.cell ~= nil and ST.kind == "chest"
                    and ST.cell.col == col and ST.cell.row == row
                    and type(ST.Refresh) == "function" then
                    MCF_Invoke(ST.Refresh)
                end
            end
        end
    end
    -- 即使本次是空箱也覆盖旧种子，避免以后开箱自愈时把旧物品补回来。
    -- 逐箱流水日志统一由上层 mcf_functions_seed_chest 落盘，这里不再重复打。
    data.mcfChestSeeds[key] = seeds
    -- 诊断：同一批内容被灌进多个不同坐标，说明上游生成的索引撞车了
    -- （饥饿游戏曾经整局所有箱子一模一样）。只告警，不改任何数据。
    local parts = {}
    for s = 1, #seeds do
        parts[#parts + 1] = tostring(seeds[s].slot) .. ":" .. tostring(seeds[s].item)
            .. ":" .. tostring(seeds[s].count)
    end
    local sig = tostring(filled) .. "|" .. table.concat(parts, ",")
    ST.seenSeedsBySig = ST.seenSeedsBySig or {}
    local firstKey = ST.seenSeedsBySig[sig]
    if firstKey ~= nil and firstKey ~= key then
        STLog("WARN duplicate chest payload: " .. tostring(firstKey)
            .. " and " .. tostring(key) .. " are identical (" .. tostring(filled) .. " slots)")
    elseif firstKey == nil then
        ST.seenSeedsBySig[sig] = key
    end
    return true, filled
end
-- 开箱前自愈：主表没有内容时，从种子表恢复。
-- 返回 true = 本次真的补写了内容。
local function ChestItemCount(chest)  -- 非空格子数
    if type(chest) ~= "table" or type(chest.slots) ~= "table" then return 0 end
    local n = 0
    for index = 1, CHEST_SLOTS do
        local stack = chest.slots[index]
        if type(stack) == "table" and type(stack.item) == "string"
            and StackCount(stack) > 0 then
            n = n + 1
        end
    end
    return n
end
function ST.EnsureChestSeeded(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil or type(data) ~= "table" then return false end
    col, row = math.floor(col), math.floor(row)
    local key = KeyOf(col, row)
-- 种子只保“第一次打开”：打开过就不再保留，否则玩家把箱子拿空后
-- 第二次打开会被重新填满（无限刷物品）。
    local seeds = type(data.mcfChestSeeds) == "table" and data.mcfChestSeeds[key] or nil
    if type(data.mcfChestSeeds) == "table" and seeds ~= nil then
        data.mcfChestSeeds[key] = nil
    end
    data.mcfChests = data.mcfChests or {}
    local chest = data.mcfChests[key]
    if ChestItemCount(chest) > 0 then return false end
    if type(seeds) ~= "table" or #seeds == 0 then return false end
    local target = chest
    if type(target) ~= "table" then
        target = { col = col, row = row, slots = {} }
        data.mcfChests[key] = target
    end
    target.col, target.row, target.writeFrame = col, row, tonumber(ST.frame) or 0
    target.slots = {}  -- 自愈同样整箱恢复，不继承恢复前的任何槽位
    for i = 1, #seeds do
        local entry = seeds[i]
        if type(entry) == "table" and type(entry.item) == "string" then
            target.slots[entry.slot] = { item = entry.item, count = entry.count }
        end
    end
    STLog("lazy-seed col=" .. tostring(col) .. " row=" .. tostring(row)
        .. " filled=" .. tostring(#seeds))
    return true
end
-- 箱子数据自愈：方块没了（跨局残留 / 被其他途径移除）就丢掉数据。
local function ValidateChests()
    if type(data) ~= "table" or type(data.mcfChests) ~= "table" then return end
    for key, chest in MCF_SortedPairs(data.mcfChests) do
        if type(chest) == "table" and chest.col ~= nil then
            local name = nil
            if type(B.RawBlockAt) == "function" then
                name = B.RawBlockAt(chest.col, chest.row)
            else
                name = B.BlockAt(chest.col, chest.row)
            end
            if name ~= nil and name ~= "chest" then
                data.mcfChests[key] = nil
                if type(data.mcfChestSeeds) == "table" then data.mcfChestSeeds[key] = nil end
                if ST.kind == "chest" and ST.cell ~= nil
                    and KeyOf(ST.cell.col, ST.cell.row) == key then
                    ST.Close()
                end
            end
        end
    end
end
-- 物理帧：推进所有炉子
function ST.TickFurnaces(frame)
    if type(data) ~= "table" or type(data.mcfFurnace) ~= "table" then return end
    local cookFrames = math.max(1, math.floor((tonumber(Config.SmeltSeconds) or 8) * 25))
    local fuels = Config.Fuels or {}
    local maxOutput = tonumber(Config.FurnaceMaxOutput) or 64
-- 需求 2026-12-04：烧炼（点火 / 结算）也要走广播。只由"本机正开着这只炉子"的
-- 客户端发：烧炼本身各端按共同帧确定性地推，谁都没开面板时不需要广播；
-- 有面板开着时由操作方把三格绝对值发出去，其他人无脑幂等覆盖。
-- 口径：可以多发（收端同值覆盖无副作用），绝不能少发。
    local openCol, openRow = nil, nil
    if ST.cell ~= nil then
        openCol = math.floor(tonumber(ST.cell.col) or 0)
        openRow = math.floor(tonumber(ST.cell.row) or 0)
    end
    local function PanelOpen(state)
        return openCol ~= nil
            and openCol == math.floor(tonumber(state.col) or 0)
            and openRow == math.floor(tonumber(state.row) or 0)
    end
    local function Broadcast(state)
        if type(ST.BroadcastState) == "function" then MCF_Invoke(ST.BroadcastState, state) end
    end
    for _, state in MCF_SortedPairs(data.mcfFurnace) do
        if type(state) == "table" then
            if not U.IsFinite(state.burn) then state.burn = 0 end
            if state.burn > 0 then state.burn = state.burn - 1 end
-- 当前原料能烧出什么
            local recipe = nil
            if type(state.input) == "table" and StackCount(state.input) > 0 then
                local list = Smelt.FindByInput(state.input.item)
                recipe = list[1]
            end
-- 没火 + 有原料 + 有燃料 -> 点一次火
            if state.burn <= 0 and recipe ~= nil and type(state.fuel) == "table"
                and StackCount(state.fuel) > 0 then
                local seconds = tonumber(fuels[state.fuel.item]) or 0
                if seconds > 0 then
                    state.writeFrame = frame
                    state.fuel.count = StackCount(state.fuel) - 1
                    if StackCount(state.fuel) <= 0 then
-- 岩浆桶烧完返还空桶（原版行为）：留在燃料槽，别塞产物槽免得堵住
                        if state.fuel.item == "lava_bucket" then
                            state.fuel = { item = "bucket", count = 1 }
                        else
                            state.fuel = nil
                        end
                    end
                    state.burnMax = math.max(1, math.floor(seconds * 25))
                    state.burn = state.burnMax
                    STTickLog("tick ignite cell=" .. tostring(state.col) .. ":" .. tostring(state.row) .. " fuelLeft=" .. tostring(state.fuel and (state.fuel.item .. "x" .. StackCount(state.fuel)) or "0") .. " burnMax=" .. tostring(state.burnMax))
                    if PanelOpen(state) then Broadcast(state) end  -- 点火吃了一份燃料：面板开着就广播
                end
            end
-- 烧炼进度
            if state.burn > 0 and recipe ~= nil
                and StackCount(state.input) >= recipe.input.count then
                state.cook = (state.cook or 0) + 1
                if state.cook >= cookFrames then
                    local outItem = recipe.output.item
                    local outCount = recipe.output.count
                    local output = state.output
                    local room = maxOutput
                    if type(output) == "table" and output.item == outItem then
                        room = maxOutput - StackCount(output)
                    elseif output ~= nil then
                        room = 0
                    end
                    if room >= outCount then
                        state.writeFrame = frame
                        AddStack(state, "output", outItem, outCount, maxOutput)
                        state.input.count = StackCount(state.input) - recipe.input.count
                        if StackCount(state.input) <= 0 then state.input = nil end
                        state.cook = 0
                        STTickLog("tick cook-done cell=" .. tostring(state.col) .. ":" .. tostring(state.row) .. " out=" .. outItem .. "x" .. tostring(outCount) .. " inputLeft=" .. tostring(state.input and (state.input.item .. "x" .. StackCount(state.input)) or "0"))
                        if PanelOpen(state) then Broadcast(state) end  -- 结算出产物：面板开着就广播
                    end
                end
            else
                state.cook = 0
            end
            ApplyLit(state, state.burn > 0)
        end
    end
    if frame % 50 == 0 then
        ValidateFurnaces()
    end
end
-- 导出本文件定义（后续文件经 E 解包）
E.AddStack = AddStack
E.CHEST_COLS = CHEST_COLS
E.CHEST_SLOTS = CHEST_SLOTS
E.ChestItemCount = ChestItemCount
E.FB = FB
E.KeyOf = KeyOf
E.RowsPerPage = RowsPerPage
E.SelectedRecipe = SelectedRecipe
E.StackCount = StackCount
E.ValidateChests = ValidateChests
