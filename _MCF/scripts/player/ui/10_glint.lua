-- 附魔闪光遮罩层（本机表现）：附魔物品 / 附魔书在槽位图标上叠一层循环 glint。
-- glint 帧精灵由 _MCF_enchant 的 db/sprites.lua 注册（MCF_GLINT_<系列>_F01..F45）；
-- 物品定义 def.glint = 系列前缀（附魔书统一 "MCF_GLINT_BOOK"，装备按物品名自动解析）。
-- 控件是图标控件的子控件（覆盖整格、跟随移动），帧推进由各 UI 面板的刷新计数驱动。
local GLINT_FRAMES = 45
local GLINT_HOLD = 4
-- 本文件在背包与快捷栏两套模块上下文里都要可用：两张表互相独立，
-- 而且快捷栏模块表由 hotbar.lua 在**本文件之后**重建（整表替换），
-- 所以这里不能预先挂载 —— 提供 Install(scope) 由调用方在自己的装载末尾调。
local __MCF_SCOPE = nil
do
    if type(MCFModules) ~= "table" then MCFModules = {} end
    if type(MCFModules.inventory_ui) ~= "table" then MCFModules.inventory_ui = {} end
    __MCF_SCOPE = MCFModules.inventory_ui
end
-- 物品 -> glint 系列前缀；nil = 该物品没有遮罩层资产
function __MCF_SCOPE.EnchGlintSeries(item)
    if type(item) ~= "string" or item == "" then return nil end
    local items = __MCF_SCOPE.Items
    local def = (type(items) == "table" and type(items.items) == "table") and items.items[item] or nil
    if type(def) == "table" and type(def.glint) == "string" and def.glint ~= "" then
        return def.glint
    end
    return nil
end
-- 当前帧的精灵名；entry 无附魔且不是附魔书时返回 nil（隐藏）
function __MCF_SCOPE.EnchGlintSprite(entry, counter)
    local item = type(entry) == "table" and type(entry.item) == "string" and entry.item or nil
    if item == nil then return nil end
    local hasEnch = type(entry.ench) == "table" and next(entry.ench) ~= nil
    if not hasEnch then
-- 附魔书一律有闪光：含等级版 ench_book_<词条>_<等级>
        if string.find(item, "^ench_book_", 1) == nil then return nil end
    end
    local series = __MCF_SCOPE.EnchGlintSeries(item)
    if series == nil then return nil end
    local frameIdx = (math.floor((tonumber(counter) or 0) / GLINT_HOLD) % GLINT_FRAMES) + 1
    return series .. "_F" .. string.format("%02d", frameIdx)
end
-- 画一层遮罩（parent = 图标控件名，facet = 子控件名）：缺控件懒建、换帧才下发。
-- cache：调用方的状态缓存表（facet -> 上次精灵名或 "hidden"）。
function __MCF_SCOPE.EnchGlintPaint(parent, facet, entry, size, cache, counter)
    if type(parent) ~= "string" or parent == "" then return end
    local sprite = __MCF_SCOPE.EnchGlintSprite(entry, counter)
    local state = sprite or "hidden"
    if cache ~= nil and cache[facet] == state then return end
    if cache ~= nil then cache[facet] = state end
    if sprite == nil then
        if __MCF_SCOPE.ExistsControl(parent, facet) and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, parent, facet, false)
        end
        return
    end
    if not __MCF_SCOPE.ExistsControl(parent, facet) and type(AddSpriteControl) == "function" then
        MCF_Invoke(AddSpriteControl, parent, facet, sprite, __MCF_SCOPE.ANCHORS.top_left,
            { x = size, y = size, z = 0 }, { x = 0, y = 0, z = 0 }, false)
    end
    if not __MCF_SCOPE.ExistsControl(parent, facet) then return end
    __MCF_SCOPE.SetSprite(parent, facet, sprite)
    if type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, parent, facet, true)
    end
end
-- 把三个函数挂到另一个模块表上（快捷栏在自己的装配末尾调用）。
-- 幂等：重复调用只会覆盖成同一份引用，不会产生第二份实现。
function __MCF_SCOPE.EnchGlintInstall(scope)
    if type(scope) ~= "table" then return false end
    scope.EnchGlintSeries = __MCF_SCOPE.EnchGlintSeries
    scope.EnchGlintSprite = __MCF_SCOPE.EnchGlintSprite
    scope.EnchGlintPaint = __MCF_SCOPE.EnchGlintPaint
    return true
end
