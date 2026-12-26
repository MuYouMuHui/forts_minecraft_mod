-- 02_spec.lua —— 各类 spec 的规范化（校验 + 补默认 + 拆 stats）
-- 外部模组传进来的表一律**不修改**：这里复制一份再动。
-- 规范化失败返回 nil，由 04_api 转成 {ok=false, err=...}。
local __MCF_SCOPE = MCFModules.registry
local R = __MCF_SCOPE.Registry
local function Num(value, fallback, min, max)
    local n = tonumber(value)
    if n == nil then return fallback end
    if min ~= nil and n < min then n = min end
    if max ~= nil and n > max then n = max end
    return n
end
local function Str(value)
    if type(value) == "string" and value ~= "" then return value end
    return nil
end
local function Copy(source)
    local out = {}
    if type(source) ~= "table" then return out end
    local k, v
    for k, v in pairs(source) do out[k] = v end
    return out
end
-- tags 允许 {"a","b"} 或 "a,b" 两种写法
local function Tags(value)
    if type(value) == "table" then
        local out = {}
        local i
        for i = 1, #value do
            if type(value[i]) == "string" and value[i] ~= "" then
                out[#out + 1] = value[i]
            end
        end
        return out
    end
    if type(value) == "string" and value ~= "" then
        local out = {}
        local i
        for i in string.gmatch(value, "[^,]+") do
            local trimmed = i:gsub("^%s+", ""):gsub("%s+$", "")
            if trimmed ~= "" then out[#out + 1] = trimmed end
        end
        return out
    end
    return {}
end
-- 图标：spec.icon 是文件路径时顺手注册成精灵；spec.sprite 是已注册的精灵名
local function ResolveSprite(spec, id)
    if Str(spec.sprite) ~= nil then return spec.sprite end
    local path = Str(spec.icon) or Str(spec.iconPath)
    if path == nil then return nil end
    local name = Str(spec.spriteName)
    if name == nil then
        name = "MCF_REG_" .. string.upper((id or "icon"):gsub("[^%w]", "_"))
    end
    if type(Sprite) == "function" then
        MCF_Invoke(Sprite, name, path)
    end
    return name
end
-- 物品 --------------------------------------------------------------------
local function NormalizeItem(input)
    local spec = Copy(input)
    local id = R.NormalizeId("item", spec.id or spec.item or spec.name)
    if id == nil then return nil, "item 需要 id（非空字符串，<=96 字符）" end
    spec.id = id
    spec.item = id -- 旧代码到处用 .item，保持一致
    spec.name = id
    spec.label = Str(spec.label) or Str(spec.displayName) or id
    spec.category = Str(spec.category) or "item"
    -- 武器 / 护甲 / 食物 / 工具：靠字段推断类别
    if Str(spec.weapon) ~= nil then spec.category = Str(spec.category) or "weapon" end
    if Str(spec.armor) ~= nil then spec.category = Str(spec.category) or "armor" end
    if spec.food ~= nil then spec.category = Str(spec.category) or "food" end
    if Str(spec.tool) ~= nil then spec.category = Str(spec.category) or "tool" end
    local stackDefault = 64
    if Str(spec.weapon) ~= nil or Str(spec.armor) ~= nil
        or Str(spec.tool) ~= nil then
        stackDefault = 1
    end
    spec.maxStack = Num(spec.maxStack, stackDefault, 1, 9999)
    spec.sprite = ResolveSprite(spec, id)
    spec.description = Str(spec.description)
    spec.tags = Tags(spec.tags)
    -- 统一数值面：效果系统和其他模组只读 stats，不用记字段名
    spec.stats = Copy(spec.stats)
    spec.stats.damage = Num(spec.stats.damage, Num(spec.damage, 0, 0, 100000), 0, 100000)
    spec.stats.defense = Num(spec.stats.defense, Num(spec.defense, 0, 0, 100000), 0, 100000)
    spec.stats.toughness = Num(spec.stats.toughness, Num(spec.toughness, 0, 0, 100), 0, 100)
    spec.stats.food = Num(spec.stats.food, Num(spec.food, 0, 0, 1000), 0, 1000)
    spec.stats.heal = Num(spec.stats.heal, Num(spec.heal, 0, 0, 1000), 0, 1000)
    spec.stats.sat = Num(spec.stats.sat, Num(spec.sat, 0, 0, 1000), 0, 1000)
    spec.stats.tier = Num(spec.stats.tier, Num(spec.tier, 0, 0, 99), 0, 99)
    spec.stats.range = Num(spec.stats.range, Num(spec.range, 0, 0, 1000), 0, 1000)
    spec.stats.cooldown = Num(spec.stats.cooldown, Num(spec.cooldown, 0, 0, 600), 0, 600)
    return spec
end
-- 方块 --------------------------------------------------------------------
local function NormalizeBlock(input)
    local spec = Copy(input)
    local id = R.NormalizeId("block", spec.id or spec.name or spec.block)
    if id == nil then return nil, "block 需要 id" end
    spec.id = id
    spec.name = id
    spec.label = Str(spec.label) or id
    spec.category = Str(spec.category) or "block"
    spec.sprite = ResolveSprite(spec, id)
    spec.hardness = Num(spec.hardness, 1.0, 0.01, 100000)
    -- 爆炸抗性：原版口径，没写就等于硬度（大多数方块抗性 == 硬度）
    spec.resistance = Num(spec.resistance, spec.hardness, 0, 100000000)
    spec.material = Str(spec.material) or "stone"
    spec.tool = Str(spec.tool) or "pickaxe"
    spec.tier = Num(spec.tier, 1, 0, 99)
    spec.solid = (spec.solid ~= false)
    spec.tags = Tags(spec.tags)
    -- drop = false 表示不掉落；drop = "item" 表示掉自身；
    -- drop = {item=, count=} / {item=, min=, max=} 精确指定
    if type(spec.drop) == "string" then spec.drop = { item = spec.drop, count = 1 } end
    if type(spec.drop) == "table" then
        local raw = spec.drop
        spec.drop = {}
        for k, v in pairs(raw) do spec.drop[k] = v end
        spec.drop.item = Str(spec.drop.item) or id
        local rawCount = raw.count
        if type(rawCount) == "table" then
            local lo = math.floor(Num(rawCount[1], 1, 0, 9999))
            local hi = math.floor(Num(rawCount[2], lo, lo, 9999))
            spec.drop.count = lo
            spec.drop.min = lo
            spec.drop.max = hi
        else
            spec.drop.count = Num(rawCount, 1, 0, 9999)
            spec.drop.min = Num(spec.drop.min, spec.drop.count, 0, 9999)
            spec.drop.max = Num(spec.drop.max, spec.drop.count, 0, 9999)
        end
    end
    spec.stats = Copy(spec.stats)
    spec.stats.light = Num(spec.stats.light, Num(spec.light, 0, 0, 15), 0, 15)
    return spec
end
-- 合成配方 ----------------------------------------------------------------
-- 三种写法都收：
-- ingredients = {"planks x4", "stick x1"} 字符串
-- ingredients = {{item="planks",count=4}} 表
-- pattern = {"PPP"," S "," S "} + key = {P="planks",S="stick"}
local function ParseIngredient(entry)
    if type(entry) == "table" then
        local item = Str(entry.item) or Str(entry.name) or Str(entry.tag)
        if item == nil then return nil end
        return {
            item = Str(entry.item) or Str(entry.name),
            tag = Str(entry.tag),
            count = Num(entry.count, 1, 1, 9999),
        }
    end
    if type(entry) ~= "string" then return nil end
    local text = entry:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end
    local name, count = text:match("^(.-)%s*[xX*]%s*(%d+)$")
    if name == nil then
        name, count = text:match("^(.-)%s+(%d+)$")
    end
    if name == nil then return { item = text, count = 1 } end
    name = name:gsub("%s+$", "")
    return { item = name, count = Num(count, 1, 1, 9999) }
end
local function NormalizeRecipe(input)
    local spec = Copy(input)
    local out = spec.output
    local outputItem, outputCount = nil, 1
    if type(out) == "string" then
        outputItem, outputCount = out, 1
    elseif type(out) == "table" then
        outputItem = Str(out.item) or Str(out.name) or Str(out.id)
        outputCount = Num(out.count, 1, 1, 9999)
    end
    if outputItem == nil then return nil, "recipe 需要 output（物品 id 或 {item=,count=}）" end
    spec.output = { item = outputItem, count = outputCount }
    -- 单元格：优先 cells（二维数组），其次 pattern + key，最后 ingredients 竖排
    if type(spec.cells) ~= "table" then
        local key = spec.key
        if type(spec.pattern) == "table" and type(key) == "table" then
            local cells = {}
            local height = #spec.pattern
            local width = 0
            local r
            for r = 1, height do
                local row = spec.pattern[r]
                if type(row) == "string" and #row > width then width = #row end
            end
            local rr
            for rr = 1, height do
                local row = spec.pattern[rr]
                local line = {}
                local c
                for c = 1, width do
                    local ch = string.sub(row, c, c)
                    local mapped = key[ch]
                    if ch == " " or ch == "" or mapped == nil then
                        line[c] = false
                    else
                        local ing = ParseIngredient(mapped)
                        line[c] = ing or false
                    end
                end
                cells[rr] = line
            end
            spec.cells = cells
            spec.width = width
            spec.height = height
        elseif type(spec.ingredients) == "table" or type(spec.inputs) == "table" then
            local list = spec.ingredients or spec.inputs
            local cells = {}
            local height = 0
            local i
            for i = 1, #list do
                local ing = ParseIngredient(list[i])
                if ing ~= nil then
                    height = height + 1
                    cells[height] = { ing }
                end
            end
            spec.cells = cells
            spec.width = 1
            spec.height = height
            spec.shapeless = true
        end
    end
    if type(spec.cells) ~= "table" then
        return nil, "recipe 需要 cells / pattern+key / ingredients 三者之一"
    end
    local height = tonumber(spec.height) or #spec.cells
    local width = tonumber(spec.width)
    if width == nil then
        width = 1
        local r
        for r = 1, height do
            local row = spec.cells[r]
            if type(row) == "table" and #row > width then width = #row end
        end
    end
    spec.width = Num(width, 1, 1, 3)
    spec.height = Num(height, 1, 1, 3)
    spec.category = Str(spec.category) or "misc"
    spec.label = Str(spec.label)
    spec.note = Str(spec.note)
    spec.id = R.NormalizeId("recipe", spec.id)
    return spec
end
local function NormalizeSmelt(input)
    local spec = Copy(input)
    local inputItem = spec.input
    if type(inputItem) == "table" then
        inputItem = Str(inputItem.item) or Str(inputItem.name)
    end
    if Str(inputItem) == nil then return nil, "smelt 需要 input（物品 id）" end
    spec.input = { item = Str(inputItem), count = 1 }
    local out = spec.output
    local outputItem, outputCount = nil, 1
    if type(out) == "string" then
        outputItem, outputCount = out, 1
    elseif type(out) == "table" then
        outputItem = Str(out.item) or Str(out.name)
        outputCount = Num(out.count, 1, 1, 9999)
    end
    if outputItem == nil then return nil, "smelt 需要 output" end
    spec.output = { item = outputItem, count = outputCount }
    local fuel = spec.fuel
    if type(fuel) == "string" then
        spec.fuel = { item = fuel, count = 1 }
    elseif type(fuel) == "table" then
        local fuelItem = Str(fuel.item) or Str(fuel.name)
        spec.fuel = fuelItem and { item = fuelItem, count = Num(fuel.count, 1, 1, 99) } or nil
    elseif fuel == nil then
        spec.fuel = nil -- 允许"任意燃料"
    end
    spec.time = Num(spec.time, 200, 1, 100000)
    spec.label = Str(spec.label)
    spec.id = R.NormalizeId("smelt", spec.id)
    return spec
end
-- 武器种类 / 护甲槽位：让外部模组定义"长矛""披风"这种新类别 ------------
local function NormalizeWeapon(input)
    local spec = Copy(input)
    local id = R.NormalizeId("weapon", spec.id or spec.name)
    if id == nil then return nil, "weapon 需要 id" end
    spec.id = id
    spec.name = id
    spec.label = Str(spec.label) or id
    spec.damage = Num(spec.damage, 4, 0, 100000)
    spec.range = Num(spec.range, 1, 0, 64)
    spec.cooldown = Num(spec.cooldown, 0, 0, 600)
    spec.hitbox = Num(spec.hitbox, 0, 0, 32)
    spec.twoHanded = (spec.twoHanded == true)
    spec.sprite = ResolveSprite(spec, id)
    return spec
end
local function NormalizeArmor(input)
    local spec = Copy(input)
    local id = R.NormalizeId("armor", spec.id or spec.name)
    if id == nil then return nil, "armor 需要 id" end
    spec.id = id
    spec.name = id
    spec.label = Str(spec.label) or id
    spec.slot = Str(spec.slot) or Str(spec.armor) or "chest"
    spec.defense = Num(spec.defense, 1, 0, 100000)
    spec.toughness = Num(spec.toughness, 0, 0, 100)
    spec.sprite = ResolveSprite(spec, id)
    return spec
end
-- 效果定义（可复用的效果块，物品引用的就是它）-----------------------
local function NormalizeEffect(input)
    local spec = Copy(input)
    local id = R.NormalizeId("effect", spec.id or spec.name)
    if id == nil then return nil, "effect 需要 id" end
    spec.id = id
    spec.name = id
    spec.label = Str(spec.label) or id
    spec.description = Str(spec.description)
    spec.duration = Num(spec.duration, 0, 0, 100000)
    spec.handlers = spec.handlers or spec.hooks
    if type(spec.handlers) ~= "table" then
        return nil, "effect 需要 handlers（hook -> 函数名/函数）"
    end
    return spec
end
R.NORMALIZERS = {
    item = NormalizeItem,
    block = NormalizeBlock,
    recipe = NormalizeRecipe,
    smelt = NormalizeSmelt,
    weapon = NormalizeWeapon,
    armor = NormalizeArmor,
    effect = NormalizeEffect,
}
function R.Normalize(kind, input)
    local fn = R.NORMALIZERS[kind]
    if fn == nil then return nil, "未知类型: " .. tostring(kind) end
    if type(input) ~= "table" then return nil, "spec 必须是表" end
    local ok, spec, err = MCF_Invoke(fn, input)
    if not ok then return nil, "规范化异常: " .. tostring(spec) end
    if spec == nil then return nil, tostring(err or "规范化失败") end
    return spec
end
__MCF_SCOPE.Num = Num
__MCF_SCOPE.Str = Str
__MCF_SCOPE.Tags = Tags
__MCF_SCOPE.ParseIngredient = ParseIngredient
