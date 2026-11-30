-- _MCF_functions / bridge.lua —— 与其它模组的桥
MCFunctions = MCFunctions or {}
local F = MCFunctions
local B = {}
F.Bridge = B
local TEAM_ANY_VALUE = (type(TEAM_ANY) == "number") and TEAM_ANY or -1
-- 调另一个模组的根脚本；参数一律用数组（引擎会 fn(unpack(arg))）
local function CallScriptSafe(filename, fnName, args)
    if type(CallScript) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(CallScript, filename, TEAM_ANY_VALUE, fnName, args or {}, nil)
    if not ok then return nil end
    if type(ret) == "table" and ret.ok == false then return nil end
    if type(ret) == "table" and ret.data ~= nil then return ret.data end
    return ret
end
-- 词条跨脚本一律打包串，嵌套表在 CallScript 参数里不稳。
local function EnchArg(ench)
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        return MCF_ENCH.Pack(ench)
    end
    return ench
end
-- 当前被操控人物 id；没有返回 nil
function B.PlayerId()
    local id = CallScriptSafe(MCF_Target("_mcf_players"), "actors_controlled", {})
    return tonumber(id)
end
-- 指定人物的背包聚合表 { item = count }；查不到返回空表
-- playerId 省略 = 当前操控人物
function B.Inventory(playerId)
    local out = {}
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return out end
    local list = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory", { playerId })
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local entry = list[i]
        if type(entry) == "table" and type(entry.item) == "string" then
            local count = tonumber(entry.count) or 0
            if count > 0 then
                out[entry.item] = (out[entry.item] or 0) + count
            end
        end
    end
    return out
end
-- 背包里某种物品的数量
function B.Count(playerId, item)
    if type(item) ~= "string" or item == "" then return 0 end
    return tonumber(B.Inventory(playerId)[item]) or 0
end
-- 扣物品：数量不够时整次失败（players 那边保证原子性）
function B.Remove(playerId, item, count)
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return false end
    local ok = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_remove",
        { playerId, item, count })
    return ok == true
end
-- 读一格的原始数据：{ item=, count=, dur=?, ench=? } 或 nil
-- 需求 2026-11-22：dur 一并带出（工具/护具在容器面板里挪动不丢耐久）
-- 附魔同样必须带出：少了它，"拿起来再放下"就等于把词条洗掉。
function B.InventorySlot(slot, playerId)
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return nil end
    local entry = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_slot_get",
        { playerId, slot })
    if type(entry) ~= "table" then return nil end
    if type(entry.item) ~= "string" or entry.item == "" then return nil end
    local count = math.floor(tonumber(entry.count) or 0)
    if count <= 0 then return nil end
    return { item = entry.item, count = count, dur = tonumber(entry.dur), ench = entry.ench }
end
-- 读整片背包槽位：{ [slot] = { item=, count= } }，读不到（没人 / 调用失败）返回 nil。
-- 和 B.InventorySlot 的区别：一次调用拿全部（原来刷 36 格 = 36 次跨模组调用），
-- 而且"读不到"是 nil、"背包空"是 {}，界面据此保留上一帧，不会整片闪一下。
-- _MCF 那边回的是 { ok = true, items = {...} }：引擎的 CallScript 失败时
-- 同样给一张表（默认值），只判断"是不是表"分不出成败，所以用 ok/items 做成功标记。
function B.InventorySlotMap(playerId)
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return nil end
    local ret = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_slot_map",
        { playerId })
    if type(ret) ~= "table" then return nil end
    if ret.ok ~= true then return nil end
    local list = ret.items
    if type(list) ~= "table" then return nil end
    local out = {}
    for i = 1, #list do
        local entry = list[i]
        if type(entry) == "table"
            and type(entry.item) == "string" and entry.item ~= "" then
            local index = math.floor(tonumber(entry.slot) or 0)
            local count = math.floor(tonumber(entry.count) or 0)
            if index > 0 and count > 0 then
-- 耐久一并带出（容器面板 / 背包格画耐久条用；nil = 满耐久 / 无耐久）
-- 附魔一并带出（包串 "sharpness:1+unbreaking:2"）：面板的光标交换靠它把词条搬运过去，
-- 少了这一项"拿起来再放下"就等于把附魔洗掉了。
                out[index] = { item = entry.item, count = count, dur = tonumber(entry.dur),
                    ench = entry.ench }
            end
        end
    end
    return out
end
-- 写一格（会广播）：item 传空字符串 = 清空
-- dur（可选）：显式指定耐久（需求 2026-11-22）。不传时由 players 侧
-- actors_inventory_slot_set 的"同物品保留旧耐久"规则兜底（残量回写不丢耐久）；
-- 工具搬到**另一个槽位**（拿起放下 / 对调）必须显式带上原槽的 dur。
function B.SetInventorySlot(slot, item, count, dur, playerId, ench)
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return false end
    if type(item) ~= "string" then item = "" end
    count = math.floor(tonumber(count) or 0)
    ench = EnchArg(ench)
    local args = { playerId, slot, item, count }
    if tonumber(dur) ~= nil then args[5] = math.floor(tonumber(dur)) end
    local ok = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_slot_set", args)
    if ok ~= true then return false end
-- 附魔单独补一下：slot_set 的第 6 参在跨脚本表里要跳过空的耐久段（稀疏表会被引擎吞掉），
-- 所以拆成一次"整格写入 + 一次词条写入"。同物品残量回写时 SetSlot 本来就会沿用旧词条，
-- 这里补的是"带词条的物品搬到另一个格子"那种，不补就会洗成干净物品。
    if ench ~= nil then
        CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_slot_ench_set",
            { playerId, slot, ench })
    end
    return true
end
-- 加物品
function B.Add(playerId, item, count)
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    if playerId == nil then playerId = B.PlayerId() end
    if playerId == nil then return false end
    local ok = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_add",
        { playerId, item, count })
    return ok == true
end
-- 从一组候选物品里一共扣 count 个（标签材料用：任意木板 x4）
-- 按 items 顺序扣，直到够数；任何一步失败返回 false。
function B.RemoveAny(playerId, items, count)
    if type(items) ~= "table" or #items == 0 then return false end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    local inv = B.Inventory(playerId)
    local remaining = count
    for i = 1, #items do
        local item = items[i]
        local have = tonumber(inv[item]) or 0
        if have > 0 then
            local take = math.min(have, remaining)
            if not B.Remove(playerId, item, take) then return false end
            remaining = remaining - take
        end
        if remaining <= 0 then return true end
    end
    return remaining <= 0
end
-- 物品图标精灵名（优先 blockIcon，其次世界贴图）
B.iconCache = {}
function B.ItemIcon(item)
    if type(item) ~= "string" or item == "" then return "MCF_GRID_TEX" end
    local cached = B.iconCache[item]
    if cached ~= nil then return cached end
    local icon = nil
    local def = CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_define", { item })
    if type(def) == "table" then
        if type(def.blockIcon) == "string" and def.blockIcon ~= "" then
            icon = def.blockIcon
        elseif type(def.sprite) == "string" and def.sprite ~= "" then
            icon = def.sprite
        end
    end
    if icon == nil then
        return "MCF_GRID_TEX"
    end
    B.iconCache[item] = icon
    return icon
end
-- 物品显示名（查物品系统；查不到就显示物品 id）
B.labelCache = {}
function B.ItemLabel(item)
    if type(item) ~= "string" or item == "" then return tostring(item) end
    local cached = B.labelCache[item]
    if cached ~= nil then return cached end
    local label = CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_label", { item })
    if type(label) ~= "string" or label == "" then
        return item
    end
    B.labelCache[item] = label
    return label
end
-- 清掉显示名缓存（模式化物品名用）
-- 起因：knockback_stick 在起床战争里叫"击退棒"、其它模式叫"烈焰棒"
-- （改名规则在 _MCF/modules/items/script/01_definitions.lua 的 MODE_NAMES）。
-- 这张缓存表是**跨局常驻**的，不主动清的话，同一个客户端先打一局床战再打
-- 生存对抗，配方书 / 站点界面里的原料名还会停在"击退棒"。
-- 由 _MCF/scripts/mode/mode.lua 的 Grid.Mode.SyncItemNames 在模式变化时调用
-- （MCF_CallScript -> mcf_functions_label_cache_clear）。
function B.ClearLabelCache(item)
    if type(item) == "string" and item ~= "" then
        B.labelCache[item] = nil
        return true
    end
    B.labelCache = {}
    return true
end
function mcf_functions_label_cache_clear(item)
    return B.ClearLabelCache(item)
end
-- 背包总格数（默认 36）。快捷栏是最后 9 格。
function B.SlotCount()
    local n = tonumber(CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_slot_count", {}))
    if n == nil or n < 9 then n = 36 end
    return math.floor(n)
end
-- 物品最大堆叠数（快捷转移时判断"还能合并多少"用）
-- 物品系统查不到时退回 64
B.stackCache = {}
function B.MaxStackOf(item)
    if type(item) ~= "string" or item == "" then return 64 end
    local cached = B.stackCache[item]
    if cached ~= nil then return cached end
    local n = tonumber(CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_max_stack", { item }))
    if n == nil or n < 1 then return 64 end
    n = math.floor(n)
    B.stackCache[item] = n
    return n
end
-- 物品耐久上限（0 = 无耐久定义）；容器面板画耐久条用
B.maxDurCache = {}
function B.MaxDurOf(item)
    if type(item) ~= "string" or item == "" then return 0 end
    local cached = B.maxDurCache[item]
    if cached ~= nil then return cached end
    local n = tonumber(CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_max_durability", { item }))
    if n == nil or n < 0 then n = 0 end
    n = math.floor(n)
    B.maxDurCache[item] = n
    return n
end
-- 悬停提示内容：唯一真源在 _MCF 的 MCFModules.inventory_ui.TooltipLines
-- （背包 / JEI / 村民商店用的就是那一份）。容器面板是 _MCF_world 自己的控件，
-- 那边每帧驱动的背包 tooltip 走不到这里，所以只能跨模组把"已排好版的一份"取过来，
-- 而不是自己再拼一份文案 —— 自己拼就会出现"箱子里没有工具/护具行、没有简介、
-- 没有底部提示，颜色也不是同一套"的分叉。
-- 返回 { ok=true, rows=..., padX=..., padY=..., lineHeight=..., ... } 或 nil（对端未就绪）。
function B.TooltipRows(args)
    if type(args) ~= "table" then return nil end
    local ret = CallScriptSafe(MCF_Target("_mcf"), "mcf_api_TooltipRows", { args })
    if type(ret) ~= "table" or ret.ok ~= true then return nil end
    if type(ret.rows) ~= "table" or #ret.rows == 0 then return nil end
    return ret
end
-- 方块 / 世界桥（功能方块、工作台、熔炉用）
-- 某一格的方块名；空气 / 查询失败返回 nil
function B.BlockAt(col, row)
    if col == nil or row == nil then return nil end
    local name = CallScriptSafe(MCF_Target("_mcf"), "mcf_api_GetBlockAt", { col, row })
    if type(name) == "string" and name ~= "" then return name end
    return nil
end
-- 共同容器查询：空格返回空串，未就绪返回 nil。
function B.RawBlockAt(col, row)
    if col == nil or row == nil then return nil end
    return CallScriptSafe(MCF_Target("_mcf"), "mcf_api_ContainerBlockAt", { col, row })
end
-- 格子中心世界坐标
function B.WorldFromCell(col, row)
    local pos = CallScriptSafe(MCF_Target("_mcf"), "mcf_api_WorldFromCell", { col, row })
    if type(pos) == "table" then
        return tonumber(pos.x), tonumber(pos.y)
    end
    return nil, nil
end
-- 改一格方块并广播（熔炉点燃/熄灭时换外观用）
function B.SetBlockSync(col, row, name)
    if col == nil or row == nil or type(name) ~= "string" or name == "" then
        return false
    end
    local ret = CallScriptSafe(MCF_Target("_mcf"), "mcf_api_SetBlockShared", { col, row, name })
    return ret ~= nil and ret ~= false
end
-- 玩家背包面板是否开着（功能 GUI 要让位）
function B.InventoryVisible()
    local value = CallScriptSafe(MCF_Target("_mcf_players"), "actors_inventory_visible", {})
    return value == true
end
-- 共同炉子结算保留物品耐久。
function B.DropItem(item, count, x, y, key, dur, ench)
    if type(item) ~= "string" or item == "" then return false end
    return CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_spawn_shared",
        { item, count, x, y, key, 0, 0, 0.5, 0.8, 0, dur, EnchArg(ench) }) == true
end
-- 本机归还失败时，交由共同生成事件处理。
function B.DropItemLocal(item, count, x, y, key, dim, dur, ench)
    return CallScriptSafe(MCF_Target("_mcf_items"), "mcf_items_spawn_later",
        { item, count, x, y, key, tonumber(dim) or 0, dur, EnchArg(ench) }) == true
end
