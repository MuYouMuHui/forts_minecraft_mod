--  _MCF_functions / util.lua —— 通用工具
--  只做三件事：数值校验、物品引用归一化、结果表。
--  所有跨模组进来的配方数据都先过这里，绝不直接相信调用方。
MCFunctions = MCFunctions or {}
local U = {}
MCFunctions.Util = U
-- 有限数字：NaN / inf 一律不算
function U.IsFinite(v)
    return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end
-- 整数夹取；非法值用 fallback（fallback 也为 nil 时返回 nil）
function U.Int(v, fallback, minValue, maxValue)
    local n = tonumber(v)
    if not U.IsFinite(n) then n = fallback end
    if n == nil then return nil end
    n = math.floor(n)
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
-- 非空字符串
function U.String(v)
    if type(v) == "string" and v ~= "" then return v end
    return nil
end
--  物品引用归一化
function U.Item(spec, defaultCount)
    local item, count
    if type(spec) == "string" then
        item = spec
        count = defaultCount
    elseif type(spec) == "table" then
        item = spec.item or spec.name or spec[1]
        count = spec.count or spec[2] or defaultCount
    end
    if type(item) ~= "string" or item == "" then return nil end
    count = U.Int(count, 1, 1, 999)
    return { item = item, count = count }
end
-- 只要物品名
function U.ItemName(spec)
    local ref = U.Item(spec, 1)
    if ref == nil then return nil end
    return ref.item
end
-- 合成材料归一化：除普通物品外还接受“标签”（任意一种）：
--      { tag = "planks", count = 4 }
--  返回 { item = "..." } 或 { tag = "...", count = N }；非法返回 nil。
function U.Ingredient(spec, defaultCount)
    if type(spec) == "table" then
        local tag = spec.tag or spec.tagName
        if type(tag) == "string" and tag ~= "" then
            local count = U.Int(spec.count or spec[2], defaultCount or 1, 1, 999)
            return { tag = tag, count = count }
        end
    end
    return U.Item(spec, defaultCount)
end
-- 标签 -> 物品名数组（配置在 Config.Tags[tag].items）
function U.TagItems(tag)
    local tags = MCFunctions.Config and MCFunctions.Config.Tags
    if type(tags) ~= "table" then return nil end
    local def = tags[tag]
    if type(def) ~= "table" then return nil end
    local items = def.items
    if type(items) ~= "table" or #items == 0 then return nil end
    return items
end
-- 标签文案语言：zh / ru / en
--  （引擎语言含 "chin" 用中文，含 "russ" 或以 "ru" 开头用俄语，其它英文；
--    调用时取，按原始值缓存 —— 加载期 Language() 可能还没就绪）
local tagLangRaw = "？"  -- 上次问到的原始语言名
local tagLangMode = "en"  -- 当前标签文案语言
local function TagLang()
    if type(Language) == "function" and type(MCF_Invoke) == "function" then
        local ok, raw = MCF_Invoke(Language)
        if ok and type(raw) == "string" then
            local key = string.lower(raw)
            if key ~= tagLangRaw then
                tagLangRaw = key
                if string.find(key, "chin", 1, true) ~= nil then
                    tagLangMode = "zh"
                elseif string.find(key, "russ", 1, true) ~= nil
                    or string.find(key, "ru", 1, true) == 1 then
                    tagLangMode = "ru"
                else
                    tagLangMode = "en"
                end
            end
        end
    end
    return tagLangMode
end
-- 标签显示名：按当前语言取 label_ru / label_en / label，缺了退回中文 label
function U.TagLabel(tag)
    local tags = MCFunctions.Config and MCFunctions.Config.Tags
    if type(tags) == "table" and type(tags[tag]) == "table" then
        local def = tags[tag]
        local mode = TagLang()
        local text = nil
        if mode == "ru" then
            text = def.label_ru
        elseif mode == "en" then
            text = def.label_en
        else
            text = def.label
        end
        if type(text) ~= "string" or text == "" then text = def.label end
        if type(text) == "string" and text ~= "" then return text end
    end
    return tostring(tag)
end
-- 排过序的键：需要确定性遍历时用（pairs 顺序各端可能不同）
function U.SortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end
-- 统一结果表：跨模组调用返回这个，调用方读 ok / err_msg
function U.Result(ok, errMsg, data)
    return { ok = ok == true, err_msg = errMsg or "", data = data }
end
