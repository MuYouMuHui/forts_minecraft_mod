-- 85_brew.lua —— 酿造台：配方表与共同状态推进（世界侧权威实现）
-- 状态属于方块，所以跟着 MCFunctions.Update 的节拍推进（与熔炉同一条路），
-- 不放在玩家模块的物理帧里 —— 那条链路会在中途加入 / 回放时漏帧。
--
-- data.mcfBrewing["col:row"] = {
--     input / fuelStack / bottle1..3 = { item, count[, fuelLeft] },
--     progress = 已推进帧数, active = 是否在酿,
-- }
local E = MCF_STATION_ENV
local ST = E.ST
local STLog = E.STLog
local Config = E.Config
local B = E.B
-- 晚绑定：定义在 70_cursor.lua，本文件比它晚加载但接口仍经 E 走
local MoveContainerToBag = function(...) return E.MoveContainerToBag(...) end

-- 酿造参数：与原版一致，每一步 20 秒
local STEP_SECONDS = 20
local FPS = 25
-- 一炉最多同时推进的瓶数
local MAX_BOTTLES = 3

-- 燃料：物品 -> 能酿几次（一颗燃料能支撑的酿造次数）
-- 一炉 = 20 秒。烈焰粉给 1 次：每酿完一炉燃料格里就少一颗，
-- 玩家一眼能看出"烧掉了多少"，而不用盯着一根从头到尾都在 99% 的火焰条。
-- 更耐用的燃料按比例给：烈焰棒 2、岩浆膏 2、熔岩桶 8。
local FUELS = {
    blaze_powder = 1,
    blaze_rod = 2,
    coal = 1,
    charcoal = 1,
    magma_cream = 2,
    lava_bucket = 8,
}

-- 全部可当"基底"的瓶子：放进瓶位的东西必须是其中之一
local BASES = {
    water_bottle = true,
}

-- 材料 -> 效果短 id。一材料一产物，否则同键会被后写的覆盖。
-- 这里只放"把基底变成 I 档药水"的材料：荧石粉与红石是档位操作，见 TIER_STEPS。
-- 迟缓不在表里（由迅捷加发酵蛛眼反转得到）。
local COLOR_MATERIALS = {
    swiftness = "sugar",
    jump_boost = "rabbit_foot",
    strength = "blaze_powder",
    instant_health = "glistering_melon_slice",
    poison = "spider_eye",
    regeneration = "ghast_tear",
    fire_resistance = "magma_cream",
    water_breathing = "pufferfish",
    night_vision = "golden_carrot",
    slow_falling = "phantom_membrane",
    turtle_i = "turtle_shell",
}

-- 逆转链：成品药水 + 发酵蛛眼 = 反向效果
local REVERSALS = {
    { base = "potion_swiftness",      out = "potion_slowness" },
    { base = "potion_instant_health", out = "potion_instant_damage" },
    { base = "potion_night_vision",   out = "potion_invisibility" },
    { base = "potion_regeneration",   out = "potion_weakness" },
    { base = "potion_poison",         out = "potion_turtle_ii" },
}

-- 档位链：荧石粉升一档、红石延长时间，产物 id 与物品表逐条对应。
-- 迟缓 II 档的产物是 potion_slowness_iv（原版叫"迟缓 IV"）；
-- 神龟 II 档早已是独立物品，荧石粉只把它从 potion_turtle_i 升上来，延长版接在 I 档上。
local TIER_STEPS = {
    glowstone_dust = {
        { "potion_swiftness",     "potion_swiftness_ii" },
        { "potion_jump_boost",    "potion_jump_boost_ii" },
        { "potion_strength",      "potion_strength_ii" },
        { "potion_poison",        "potion_poison_ii" },
        { "potion_regeneration",  "potion_regeneration_ii" },
        { "potion_slowness",      "potion_slowness_iv" },
        { "potion_turtle_i",      "potion_turtle_ii" },
        { "potion_instant_health", "potion_instant_health_ii" },
        { "potion_instant_damage", "potion_instant_damage_ii" },
    },
    redstone = {
        { "potion_swiftness",      "potion_swiftness_long" },
        { "potion_jump_boost",     "potion_jump_boost_long" },
        { "potion_strength",       "potion_strength_long" },
        { "potion_poison",         "potion_poison_long" },
        { "potion_regeneration",   "potion_regeneration_long" },
        { "potion_slowness",       "potion_slowness_long" },
        { "potion_turtle_i",       "potion_turtle_long" },
        { "potion_fire_resistance", "potion_fire_resistance_long" },
        { "potion_water_breathing", "potion_water_breathing_long" },
        { "potion_night_vision",   "potion_night_vision_long" },
        { "potion_invisibility",   "potion_invisibility_long" },
        { "potion_slow_falling",   "potion_slow_falling_long" },
    },
}

local RECIPES = {}
local function Key(base, material)
    return tostring(base) .. "+" .. tostring(material)
end
local function Add(base, material, out)
    if type(base) ~= "string" or type(material) ~= "string" then return end
    if type(out) ~= "string" or out == "" then return end
    local k = Key(base, material)
    -- 同键只留第一条：撞键说明表写错了，留后写的会让前面的药水永远酿不出
    if RECIPES[k] == nil then RECIPES[k] = out end
end

local function Build()
    RECIPES = {}
    -- 玻璃瓶 + 冰 = 水瓶（本模组没有水源方块，冰就是水）
    Add("glass_bottle", "ice", "water_bottle")
    -- 主链：水瓶 + 材料 = 效果药水
    local slug, material
    for slug, material in pairs(COLOR_MATERIALS) do
        Add("water_bottle", material, "potion_" .. slug)
    end
    -- 逆转链
    local i
    for i = 1, #REVERSALS do
        Add(REVERSALS[i].base, "fermented_spider_eye", REVERSALS[i].out)
    end
    -- 档位链：荧石粉升一档 / 红石延长，只对表里列出的药水成立
    local material2, steps, j
    for material2, steps in pairs(TIER_STEPS) do
        for j = 1, #steps do
            Add(steps[j][1], material2, steps[j][2])
        end
    end
    -- 喷溅：覆盖全部成品药水（含反转链与升级 / 延长版的产物）。
    local potions = {}
    for slug in pairs(COLOR_MATERIALS) do
        potions["potion_" .. slug] = true
    end
    for i = 1, #REVERSALS do
        potions[REVERSALS[i].out] = true
    end
    for material2, steps in pairs(TIER_STEPS) do
        for j = 1, #steps do potions[steps[j][2]] = true end
    end
    local plain
    for plain in pairs(potions) do
        local short = string.sub(plain, #"potion_" + 1)
        Add(plain, "gunpowder", "splash_potion_" .. short)
    end
end
Build()

-- 装载期打一行：配方总数。有了这行，"没配方"和"没推进"在日志里能直接分开。
do
    local n = 0
    local k
    for k in pairs(RECIPES) do n = n + 1 end
    if type(STLog) == "function" then
        STLog("brew loaded recipes=" .. tostring(n))
    end
end
-- 酿造台方块自己的合成配方：方块与物品同名，而酿造台没有任何其它产出路径，
-- 少了这条只能靠指令拿到手。摆法照原版（上排中间烈焰棒，下排三块圆石），
-- 本模组的"烈焰棒"就是 knockback_stick 这件物品（见 config.lua 与 recipes.lua 的烈焰粉配方）。
do
    local Craft = E.Craft
    if type(Craft) == "table" and type(Craft.Register) == "function" then
        local ok, recipe = MCF_Invoke(Craft.Register, {
            id = "craft_brewing_stand",
            output = { item = "brewing_stand", count = 1 },
            pattern = { " B ", "CCC" },
            key = { B = { item = "knockback_stick" }, C = { tag = "cobble" } },
            category = "functional",
        })
        if not ok or recipe == nil then
            if type(STLog) == "function" then
                STLog("brew: brewing_stand craft recipe not registered")
            end
        end
    end
end

-- 对外查询（玩家模块的 UI 与 JEI 也走这里，保证两侧同一份配方）
function ST.BrewResult(base, material)
    if type(base) ~= "string" or type(material) ~= "string" then return nil end
    return RECIPES[Key(base, material)]
end
function ST.BrewIsBottle(item)
    if type(item) ~= "string" or item == "" then return false end
    if BASES[item] == true then return true end
    -- 已经在配方表里当过基底的东西也算（喷溅药水当基底再加工）
    local k
    for k in pairs(RECIPES) do
        if string.sub(k, 1, #item + 1) == item .. "+" then return true end
    end
    return false
end
function ST.BrewIsIngredient(item)
    if type(item) ~= "string" or item == "" then return false end
    local k
    for k in pairs(RECIPES) do
        if string.sub(k, -#item - 1) == "+" .. item then return true end
    end
    return false
end
function ST.BrewFuelValue(item)
    if type(item) ~= "string" then return 0 end
    return math.max(0, math.floor(tonumber(FUELS[item]) or 0))
end
-- 配方总数与撞键检查（装载后查一次）
function ST.BrewRecipeCount()
    local n = 0
    local k
    for k in pairs(RECIPES) do n = n + 1 end
    return n
end
-- 全部配方（给 JEI 图鉴用），按 基底+材料 排序保证各端一致
function ST.BrewAllRecipes()
    local out = {}
    local k
    for k in pairs(RECIPES) do
        local base, material = string.match(k, "^(.+)%+(.+)$")
        if base ~= nil and material ~= nil then
            out[#out + 1] = { base = base, material = material, output = RECIPES[k] }
        end
    end
    table.sort(out, function(a, b)
        local ka = a.base .. "+" .. a.material
        local kb = b.base .. "+" .. b.material
        return ka < kb
    end)
    return out
end

-- ---------------------------------------------------------------- 跨端同步
-- 每个调用点只改一格，所以按格发绝对值，不发整台快照（整台在长物品名下会顶破 128 字节）。
-- 载荷 = "col|row|slot|count|item|extra|client"
--   slot   格位代号 i/f/b1/b2/b3
--   item   空槽为空串
--   extra  燃料剩余次数，其它格为 0
--   client 发起方客户端号，收端据此跳过自己那份回环
-- 进度与 active 不入包：各端按同一份共同帧各自推进。
-- FuelStack 定义在本文件更下面，先声明：local function 只在其后可见，
-- 提前引用会解析成全局 nil，调用当场报错，广播整条断掉。
local FuelStack
-- 格位代号 <-> 字段名，收发两侧共用同一张表
local SLOT_CODE = {
    input = "i",
    fuel = "f",
    bottle1 = "b1",
    bottle2 = "b2",
    bottle3 = "b3",
}
-- 本机客户端号（引擎没有该接口时返回 -1 = 未知，收端按"不跳过"处理）
local function LocalClientIndex()
    if type(GetLocalClientIndex) ~= "function" then return -1 end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok or tonumber(value) == nil then return -1 end
    return math.floor(tonumber(value))
end
-- 广播某一格的绝对值。事件交给 _MCF 的代发入口：调用点都在玩家面板的
-- MCF_CallScript 嵌套调用里，此时直接 SendScriptEvent 会被引擎丢弃。
function ST.BrewBroadcast(st, field)
    if type(st) ~= "table" or st.col == nil or st.row == nil then return false end
    local code = SLOT_CODE[field]
    if code == nil then return false end
    local stack
    if field == "fuel" then stack = FuelStack(st) else stack = st[field] end
    local item, count, extra = "", 0, 0
    if type(stack) == "table" and type(stack.item) == "string" then
        count = math.floor(tonumber(stack.count) or 0)
        if count > 0 then
            item = stack.item
            if field == "fuel" then
                extra = math.floor(tonumber(stack.fuelLeft) or 0)
            end
        else
            count = 0
        end
    end
    local payload = table.concat({
        tostring(math.floor(st.col)), tostring(math.floor(st.row)),
        code, tostring(count), item, tostring(extra), tostring(LocalClientIndex()),
    }, "|")
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
        "mcf_brew_broadcast", { payload }, nil)
    if ok ~= true then
        if type(STLog) == "function" then
            STLog("brew broadcast relay failed " .. tostring(ret))
        end
        return false
    end
    return ret == true
end
-- 代号反查字段名
local SLOT_FIELD = {}
do
    local field, code
    for field, code in pairs(SLOT_CODE) do SLOT_FIELD[code] = field end
end
-- 接收端：按绝对值幂等覆盖一格。进度与 active 不覆盖，那两个由各端物理帧推进。
function ST.BrewApplyField(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, code, countS, item, extraS, clientS = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local col, row = tonumber(colS), tonumber(rowS)
    if col == nil or row == nil then return false end
    local field = SLOT_FIELD[code]
    if field == nil then return false end
    -- 自己发出去的那条会回环到本机：跳过，否则超过一帧的旧数量会把
    -- 期间刚结算掉的原料 / 燃料倒回去。
    local mine = LocalClientIndex()
    local from = tonumber(clientS)
    if from ~= nil and mine >= 0 and from == mine then return true end
    local count = math.floor(tonumber(countS) or 0)
    if type(item) ~= "string" then item = "" end
    local st = ST.BrewState(col, row, true)
    if type(st) ~= "table" then return false end
    if count <= 0 or item == "" then
        if field == "fuel" then st.fuelStack = nil else st[field] = nil end
        return true
    end
    if field == "fuel" then
        st.fuelStack = { item = item, count = count,
            fuelLeft = math.floor(tonumber(extraS) or 0) }
    elseif field == "input" then
        st.input = { item = item, count = count }
    else
        -- 瓶位一格一瓶：上限 1，收到多少都按 1 收
        st[field] = { item = item, count = 1 }
    end
    return true
end
-- 兼容旧格式的整台快照（"col|row|input|fuel|b1|b2|b3"）。新发包端不再用，
-- 保留是为了旧客机 / 回放里的历史事件不至于被当成坏包。
local function UnpackField(text)
    if type(text) ~= "string" or text == "" or text == "-" then return nil, 0, 0 end
-- "数量*物品名" 或 "数量*物品名*次数"（燃料才有第三段；物品名里不含 '*'）
    local count, item, extra = text:match("^(%d+)%*(.-)%*(%d+)$")
    if count == nil then
        count, item = text:match("^(%d+)%*(.+)$")
        extra = 0
    end
    if count == nil then return nil, 0, 0 end
    return item, math.floor(tonumber(count) or 0), math.floor(tonumber(extra) or 0)
end
function ST.BrewApplySnapshot(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, inS, fuS, b1S, b2S, b3S = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local col, row = tonumber(colS), tonumber(rowS)
    if col == nil or row == nil then return false end
    local st = ST.BrewState(col, row, true)
    if type(st) ~= "table" then return false end
    local function Apply(field, text)
        local item, count, extra = UnpackField(text)
        if type(item) ~= "string" or item == "" or count <= 0 then
            if field == "fuel" then st.fuelStack = nil else st[field] = nil end
        elseif field == "fuel" then
            st.fuelStack = { item = item, count = count, fuelLeft = extra }
        else
            st[field] = { item = item, count = count }
        end
    end
    -- 瓶位：数量恒为 1（MaxStackFor 固定），旧格式只给了物品名
    local function ApplyBottle(field, text)
        if type(text) ~= "string" or text == "" or text == "-" then
            st[field] = nil
        else
            st[field] = { item = text, count = 1 }
        end
    end
    Apply("input", inS)
    Apply("fuel", fuS)
    ApplyBottle("bottle1", b1S)
    ApplyBottle("bottle2", b2S)
    ApplyBottle("bottle3", b3S)
    return true
end
-- 收包总入口：新旧两种格式段数相同，靠第 3 段是不是格位代号区分。
function ST.BrewApplyPacket(params)
    if type(params) ~= "string" then return false end
    local third = params:match("^[^|]*|[^|]*|([^|]*)")
    if type(third) == "string" and SLOT_FIELD[third] ~= nil then
        return ST.BrewApplyField(params)
    end
    return ST.BrewApplySnapshot(params)
end

-- ---------------------------------------------------------------- 状态读写
local FIELD = "mcfBrewing"

local function StateTable(create)
    if type(data) ~= "table" then return nil end
    if type(data[FIELD]) ~= "table" then
        if create ~= true then return nil end
        data[FIELD] = {}
    end
    return data[FIELD]
end
function ST.BrewState(col, row, create)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return nil end
    local all = StateTable(create)
    if all == nil then return nil end
    local k = math.floor(col) .. ":" .. math.floor(row)
    local st = all[k]
    if type(st) ~= "table" then
        if create ~= true then return nil end
        st = { col = math.floor(col), row = math.floor(row), progress = 0, active = false }
        all[k] = st
    end
    return st
end
-- 燃料槽的实物堆。字段名 fuelStack 不能和"还能酿几次"共用：
-- 一个要放物品堆 { item, count }，另一个是数字。
-- ★ fuelLeft 一律按当前燃料定义截断：燃烧值改小过（烈焰粉从 20 次改成 1 次），
--   旧存档里留着 fuelLeft=20，不截断的话前 20 炉都从这 20 次里扣，实物数量一动不动，
--   表现就是"第一次炼药烈焰粉不消耗"。
local function FuelStackImpl(st)
    if type(st) ~= "table" then return nil end
    local s = st.fuelStack
    if type(s) ~= "table" or type(s.item) ~= "string" then return nil end
    if (tonumber(s.count) or 0) <= 0 then return nil end
    local value = ST.BrewFuelValue(s.item)
    local left = tonumber(s.fuelLeft)
    if left == nil or left > value then
        s.fuelLeft = value
    elseif left < 0 then
        s.fuelLeft = 0
    end
    return s
end
-- 回填前面那个前置声明：跨端同步一节（BrewBroadcast）要用它
FuelStack = FuelStackImpl
ST.BrewFuelStack = FuelStack

-- ---------------------------------------------------------------- 格子写入
-- 玩家面板每点一次就调这里一次。规则全部在世界侧，界面不再自己算：
-- 某个物品在这台酿造台某一格里最多能放几个。
-- 瓶位固定 1：药水的物品定义就是 maxStack = 1，一瓶一槽，和三瓶位版面一致；
-- 按 64 收会让一个格子堆起好几瓶，酿完只有一格变产物、其它凭空消失。
-- 原料 / 燃料走物品自己的堆叠上限（药水以外的材料通常是 64）。
local function MaxStackFor(field, item)
    if field == "bottle1" or field == "bottle2" or field == "bottle3" then
        return 1
    end
    local n = 64
    if type(B) == "table" and type(B.MaxStackOf) == "function" then
        local ok, value = MCF_Invoke(B.MaxStackOf, item)
        if ok then n = tonumber(value) or 64 end
    end
    n = math.floor(n)
    if n < 1 then n = 1 end
    if n > 64 then n = 64 end
    return n
end
ST.BrewMaxStackFor = MaxStackFor

-- 同物品叠加、瓶位限 1、燃料按件换算燃烧值。
-- 返回实际放入的数量。
function ST.BrewAdd(col, row, field, item, count)
    if type(item) ~= "string" or item == "" then return 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    local st = ST.BrewState(col, row, true)
    if type(st) ~= "table" then return 0 end
    if field == "fuel" then
        local value = ST.BrewFuelValue(item)
        if value <= 0 then return 0 end
        local cur = FuelStack(st)
        local limit = MaxStackFor(field, item)
        local room = limit
        if cur ~= nil then
            -- 不同种燃料不混装：混了就没法算"这一件还剩几次"
            if cur.item ~= item then return 0 end
            room = limit - (tonumber(cur.count) or 0)
        end
        local put = math.min(room, count)
        if put <= 0 then return 0 end
        if cur == nil then
            -- 新放进去的第一件按满燃烧值算
            st.fuelStack = { item = item, count = put, fuelLeft = value }
        else
            cur.count = (tonumber(cur.count) or 0) + put
        end
        -- 手动放燃料：只广播这一格（进度不进包，各端按共同帧自己推）
        ST.BrewBroadcast(st, "fuel")
        return put
    end
    -- 原料 / 瓶位：只收该收的
    if field == "input" then
        if not ST.BrewIsIngredient(item) then return 0 end
    elseif field == "bottle1" or field == "bottle2" or field == "bottle3" then
        if not ST.BrewIsBottle(item) then return 0 end
    else
        return 0
    end
    local limit = MaxStackFor(field, item)
    local cur = st[field]
    if type(cur) == "table" and type(cur.item) == "string" then
        if cur.item ~= item then return 0 end
        local put = math.min(limit - (tonumber(cur.count) or 0), count)
        if put <= 0 then return 0 end
        cur.count = (tonumber(cur.count) or 0) + put
        ST.BrewBroadcast(st, field)
        return put
    end
    local put = math.min(limit, count)
    st[field] = { item = item, count = put }
    ST.BrewBroadcast(st, field)
    return put
end

-- 从某一格取走 count 个，返回 (物品, 实际取出数量)；空格返回 (nil, 0)
function ST.BrewTake(col, row, field, count)
    local st = ST.BrewState(col, row, false)
    if type(st) ~= "table" then return nil, 0 end
    local stack
    if field == "fuel" then
        stack = FuelStack(st)
    elseif field == "input" or field == "bottle1" or field == "bottle2"
        or field == "bottle3" then
        stack = st[field]
    else
        return nil, 0
    end
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return nil, 0 end
    local have = math.floor(tonumber(stack.count) or 0)
    if have <= 0 then return nil, 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then count = have end
    local got = math.min(count, have)
    local item = stack.item
    stack.count = have - got
    if stack.count <= 0 then
        if field == "fuel" then st.fuelStack = nil else st[field] = nil end
    end
    -- 手动取料：只广播这一格
    ST.BrewBroadcast(st, field)
    return item, got
end

-- 整格写入（绝对值）。count <= 0 表示清空该格。
-- 主要给"交换格子"用：先取到手上、再写回另一格。
function ST.BrewSet(col, row, field, item, count)
    if field ~= "fuel" and field ~= "input" and field ~= "bottle1"
        and field ~= "bottle2" and field ~= "bottle3" then
        return false
    end
    count = math.floor(tonumber(count) or 0)
    local st = ST.BrewState(col, row, true)
    if type(st) ~= "table" then return false end
    if type(item) ~= "string" or item == "" or count <= 0 then
        if field == "fuel" then st.fuelStack = nil else st[field] = nil end
        ST.BrewBroadcast(st, field)
        return true
    end
    if field == "fuel" then
        if ST.BrewFuelValue(item) <= 0 then return false end
        local cur = FuelStack(st)
        -- 已有别的燃料时不覆盖，避免把烧了一半的余量算丢
        if cur ~= nil and cur.item ~= item then return false end
        local left = tonumber(cur and cur.fuelLeft) or ST.BrewFuelValue(item)
        local limit = MaxStackFor(field, item)
        st.fuelStack = { item = item, count = math.min(limit, count), fuelLeft = left }
        ST.BrewBroadcast(st, field)
        return true
    end
    if field == "input" then
        if not ST.BrewIsIngredient(item) then return false end
    else
        if not ST.BrewIsBottle(item) then return false end
    end
    local cur = st[field]
    if type(cur) == "table" and cur.item ~= item then return false end
    -- 瓶位上限 1：手里拿着 3 瓶同种药水往瓶位写，只写进去 1 瓶
    st[field] = { item = item, count = math.min(MaxStackFor(field, item), count) }
    ST.BrewBroadcast(st, field)
    return true
end

-- 还能酿几次 = 当前这件剩下的 + 后面整件的燃烧值
local function FuelLeft(st)
    local s = FuelStack(st)
    if s == nil then return 0 end
    local value = ST.BrewFuelValue(s.item)
    local left = tonumber(s.fuelLeft)
    if left == nil then left = value end
    left = math.floor(left)
    if left < 0 then left = 0 end
    local rest = (math.floor(tonumber(s.count) or 0) - 1) * value
    if rest < 0 then rest = 0 end
    return left + rest
end
ST.BrewFuelLeft = FuelLeft

-- 这一炉能推的瓶位（瓶里是基底、原料格有能配上的材料）
local function ReadyBottles(st)
    local input = st.input
    if type(input) ~= "table" or type(input.item) ~= "string" then return nil end
    local list = {}
    local i, field, bottle, out
    for i = 1, MAX_BOTTLES do
        field = "bottle" .. tostring(i)
        bottle = st[field]
        if type(bottle) == "table" and type(bottle.item) == "string" then
            out = ST.BrewResult(bottle.item, input.item)
            if out ~= nil then
                list[#list + 1] = { field = field, out = out }
            end
        end
    end
    if #list == 0 then return nil end
    return list
end
ST.BrewReadyBottles = ReadyBottles

-- 扣一次燃料
local function ConsumeFuel(st)
    local s = FuelStack(st)
    if s == nil then return false end
    local value = ST.BrewFuelValue(s.item)
    local left = tonumber(s.fuelLeft)
    if left == nil then left = value end
    left = math.floor(left) - 1
    if left > 0 then
        s.fuelLeft = left
        return true
    end
    s.count = math.floor(tonumber(s.count) or 0) - 1
    if s.count <= 0 then
        st.fuelStack = nil
        return true
    end
    s.fuelLeft = value
    return true
end

-- 酿完一炉的音效：走 _MCF 的 mcf_sound_play（跨模组只此一条通路，
-- 世界侧没有自己的音效系统）。坐标用台子方块的格子中心；
-- 拿不到坐标就不播，不报错。全端各播一次：TickBrew 在每端对同一份
-- data.mcfBrewing 推进，结算帧一致，所以听感同步。
local function PlayBrewDone(st)
    if type(st) ~= "table" then return false end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return false end
    if type(B) ~= "table" or type(B.WorldFromCell) ~= "function" then return false end
    local x, y = B.WorldFromCell(st.col, st.row)
    if x == nil or y == nil then return false end
    local ok = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1, "mcf_sound_play",
        { { path = "Minecraft/Sounds/brewing_stand", x = x, y = y } }, nil)
    return ok == true
end

-- 结算一炉：三个瓶位一起转换，原料扣 1
-- 产物固定 1 瓶：瓶位一格一瓶，写回 count>1 的话界面会显示"药水 数量3"，
-- 而且下次酿造只消耗其中一瓶、剩下的既酿不出也不算原料。
local function FinishStep(st)
    local ready = ReadyBottles(st)
    if ready == nil then return 0 end
    local made = 0
    local i
    for i = 1, #ready do
        local row = ready[i]
        local bottle = st[row.field]
        if type(bottle) == "table" then
            st[row.field] = { item = row.out, count = 1 }
            made = made + 1
        end
    end
    if made > 0 then
        local input = st.input
        input.count = (tonumber(input.count) or 0) - 1
        if input.count <= 0 then st.input = nil end
    end
    return made
end

-- 瓶位归一化：把旧数据里"一格里堆了多瓶"的多余部分收回来。
-- 早期版本按 64 上限收瓶子，存档里可能留下 count>1 的瓶位；
-- 多余的部分先塞回背包，塞不下再掉在台子旁边 —— 绝不直接截断。
local function NormalizeBottles(st)
    local moved = 0
    local i, field, bottle, extra
    for i = 1, MAX_BOTTLES do
        field = "bottle" .. tostring(i)
        bottle = st[field]
        if type(bottle) == "table" and type(bottle.item) == "string" then
            local n = math.floor(tonumber(bottle.count) or 0)
            if n > 1 then
                extra = n - 1
                bottle.count = 1
                local left = extra
                -- 返回 moved, added, dropped, unplaced
                local okMove, _, _, _, unplaced = MCF_Invoke(MoveContainerToBag,
                    bottle.item, extra, "brew-overflow", tonumber(bottle.dur))
                if okMove then
                    left = math.max(0, tonumber(unplaced) or 0)
                end
                if left > 0 and type(B) == "table"
                    and type(B.DropItem) == "function" then
                    local wx, wy = B.WorldFromCell(st.col, st.row)
                    if wx ~= nil then
                        MCF_Invoke(B.DropItem, bottle.item, left, wx, wy,
                            "brew-overflow:" .. tostring(st.col) .. ":"
                            .. tostring(st.row) .. ":" .. tostring(i))
                        left = 0
                    end
                end
                moved = moved + extra
                if type(STLog) == "function" then
                    STLog("brew overflow b" .. tostring(i) .. " item="
                        .. tostring(bottle.item) .. " extra=" .. tostring(extra)
                        .. " unplaced=" .. tostring(left))
                end
            elseif n <= 0 then
                st[field] = nil
            end
        end
    end
    return moved
end

-- ---------------------------------------------------------------- 诊断
-- 只在格子内容变化时写一行，避免每帧刷屏
local diagSig = {}
local function Diag(key, st, perStep, fuel, ready)
    if type(STLog) ~= "function" then return end
    local function Describe(stack)
        if type(stack) ~= "table" or type(stack.item) ~= "string" then return "-" end
        return stack.item .. "x" .. tostring(math.floor(tonumber(stack.count) or 0))
    end
    local sig = table.concat({
        Describe(st.input), Describe(FuelStack(st)),
        Describe(st.bottle1), Describe(st.bottle2), Describe(st.bottle3),
        tostring(ready ~= nil and #ready or 0), tostring(fuel > 0),
    }, "|")
    if diagSig[key] == sig then return end
    diagSig[key] = sig
    STLog("brew " .. tostring(key)
        .. " in=" .. Describe(st.input)
        .. " fuel=" .. Describe(FuelStack(st)) .. " left=" .. tostring(fuel)
        .. " b1=" .. Describe(st.bottle1)
        .. " b2=" .. Describe(st.bottle2)
        .. " b3=" .. Describe(st.bottle3)
        .. " ready=" .. tostring(ready ~= nil and #ready or 0)
        .. " prog=" .. tostring(math.floor(tonumber(st.progress) or 0)) .. "/" .. tostring(perStep))
end

-- ---------------------------------------------------------------- 物理帧
-- 由 MCFunctions.Update 每物理帧调用一次（和熔炉同一条路）。
function ST.TickBrew(frame)
    local all = StateTable(false)
    if all == nil then return 0 end
    local perStep = math.max(1, math.floor(STEP_SECONDS * FPS))
    local done = 0
    local key, st
    -- 键排序：各端遍历顺序一致，结算顺序不会分叉
    local keys = {}
    for key in pairs(all) do keys[#keys + 1] = key end
    table.sort(keys)
    local i
    for i = 1, #keys do
        key = keys[i]
        st = all[key]
        if type(st) == "table" then
            -- 旧存档里瓶位可能堆了多瓶，先收拾掉再判能不能酿
            NormalizeBottles(st)
            local ready = ReadyBottles(st)
            local fuel = FuelLeft(st)
            Diag(key, st, perStep, fuel, ready)
            if ready ~= nil and fuel > 0 then
                st.active = true
                st.progress = (tonumber(st.progress) or 0) + 1
                if st.progress >= perStep then
                    local made = FinishStep(st)
                    if made > 0 then
                        st.progress = 0
                        ConsumeFuel(st)
                        done = done + 1
                        PlayBrewDone(st)
                        STLog("brew done " .. key .. " made=" .. made)
                    end
                end
            else
                -- 条件不满足时进度冻结（不倒退，和原版一致）
                st.active = false
            end
        end
    end
    return done
end

-- 进度比例 0..1（UI 挑帧用）
function ST.BrewFrac(st)
    if type(st) ~= "table" then return 0 end
    local perStep = math.max(1, math.floor(STEP_SECONDS * FPS))
    local frac = math.max(0, tonumber(st.progress) or 0) / perStep
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    return frac
end
-- 燃料比例 0..1（给火焰条挑帧）
-- 口径与熔炉的 burn/burnMax 一致：表示**当前这一颗**燃料烧掉了多少，
-- 一炉走完火焰条正好从满到空，换下一颗再回满。
-- 不能拿"整槽总量"当分母 —— 那样烧掉一颗之前火焰条一直是满的，看着像坏了。
function ST.BrewFuelFrac(st)
    if type(st) ~= "table" then return 0 end
    local s = FuelStack(st)
    if s == nil then return 0 end
    local value = ST.BrewFuelValue(s.item)
    if value <= 0 then return 0 end
    -- 一炉烧掉 1 次；把当前炉的推进量也算进去，条子才会连续下降
    local perStep = math.max(1, math.floor(STEP_SECONDS * FPS))
    local part = (tonumber(st.progress) or 0) / perStep
    if part < 0 then part = 0 end
    if part > 1 then part = 1 end
    local left = tonumber(s.fuelLeft)
    if left == nil then left = value end
    local remain = math.floor(left) - part
    local frac = remain / value
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    return frac
end
