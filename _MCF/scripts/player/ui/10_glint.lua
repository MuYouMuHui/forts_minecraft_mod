-- 附魔闪光遮罩层（本机表现）：附魔物品 / 附魔书在槽位图标上叠一层循环 glint。
-- glint 帧精灵由 _MCF_enchant 的 db/sprites.lua 注册（MCF_GLINT_<系列>_F01..F30）；
-- 物品定义 def.glint = 系列前缀（附魔书统一 "MCF_GLINT_BOOK"，装备按物品类型归并）。
-- 控件是图标控件的子控件（覆盖整格、跟随移动），帧号按真实时间换算，不受刷新率影响。
local GLINT_FRAMES = 30
local GLINT_HOLD = 10  -- 30 帧 × 10 / 60 = 5 秒一圈
local glintReal = nil  -- 上一次墙钟读数（秒）
local glintSeconds = 0  -- 已累计的遮罩秒数
-- 遮罩帧精灵全部由 _MCF_enchant 的 db/sprites.lua 注册；未装拓展时不生成遮罩 UI。
local function EnchantAddonActive()
    if type(MCFItems) == "table" and type(MCFItems.EnchantAddonActive) == "function" then
        return MCFItems.EnchantAddonActive() == true
    end
    if type(ModActive) == "function" then
        local ok, active = MCF_Invoke(ModActive, "3850058325")
        if ok then return active == true end
        ok, active = MCF_Invoke(ModActive, "_MCF_enchant")
        if ok then return active == true end
    end
    return true
end
-- 本文件在背包与快捷栏两套模块上下文里都要可用：两张表互相独立，
-- 而且快捷栏模块表由 hotbar.lua 在**本文件之后**重建（整表替换），
-- 所以这里不能预先挂载 —— 提供 Install(scope) 由调用方在自己的装载末尾调。
local __MCF_SCOPE = nil
do
    if type(MCFModules) ~= "table" then MCFModules = {} end
    if type(MCFModules.inventory_ui) ~= "table" then MCFModules.inventory_ui = {} end
    __MCF_SCOPE = MCFModules.inventory_ui
end
-- 显示帧步长折算成秒：毫秒制分支除以 1000，异常值按 60fps 兜底
function __MCF_SCOPE.EnchGlintStep(timeDelta)
    local dt = tonumber(timeDelta)  -- 显示帧步长（秒或毫秒）
    if dt == nil or dt ~= dt or dt <= 0 then return 1 / 60 end
    if dt > 1 then dt = dt / 1000 end
    if dt > 0.25 then return 1 / 60 end
    return dt
end
-- 遮罩秒时钟：墙钟差优先，拿不到或跳变过大时退回显示帧步长
function __MCF_SCOPE.EnchGlintNow(timeDelta)
    local now = nil
    if type(GetRealTime) == "function" then now = tonumber(GetRealTime()) end
    local dt = nil
    if now ~= nil and now == now and glintReal ~= nil then dt = now - glintReal end
    if now ~= nil and now == now then glintReal = now end
    if dt == nil or dt ~= dt or dt <= 0 or dt > 0.25 then
        dt = __MCF_SCOPE.EnchGlintStep(timeDelta)
    end
    glintSeconds = glintSeconds + dt
    return glintSeconds
end
-- 物品 -> glint 系列前缀；nil = 该物品没有遮罩层资产
function __MCF_SCOPE.EnchGlintSeries(item)
    if not EnchantAddonActive() then return nil end
    if type(item) ~= "string" or item == "" then return nil end
-- 附魔书统一用普通书的遮罩，不按词条区分
    if string.find(item, "^ench_book_", 1) ~= nil then return "MCF_GLINT_BOOK" end
-- 物品定义在全局 MCFItems 里，背包模块表不复制这份数据
    local items = nil
    if type(MCFItems) == "table" and type(MCFItems.items) == "table" then
        items = MCFItems
    elseif type(__MCF_SCOPE.Items) == "table" then
        items = __MCF_SCOPE.Items
    end
    local def = (items ~= nil and type(items.items) == "table") and items.items[item] or nil
    if type(def) == "table" and type(def.glint) == "string" and def.glint ~= "" then
        return def.glint
    end
    return nil
end
-- 当前帧的精灵名；entry 无附魔且不是附魔书时返回 nil（隐藏）
function __MCF_SCOPE.EnchGlintSprite(entry, counter)
    local item = type(entry) == "table" and type(entry.item) == "string" and entry.item or nil
    if item == nil then return nil end
    local isBook = string.find(item, "^ench_book_", 1) ~= nil
-- 附魔数据可能是数字等级表，也可能是同步 / 存档往返后的打包字符串
    local hasEnch = (type(entry.ench) == "table" and next(entry.ench) ~= nil)
        or (type(entry.ench) == "string" and entry.ench ~= "")
    if not hasEnch and not isBook then return nil end
    if not EnchantAddonActive() then return nil end
    local series
    if isBook then
        series = "MCF_GLINT_BOOK"
    else
        series = (type(entry.glint) == "string" and entry.glint ~= "") and entry.glint
            or __MCF_SCOPE.EnchGlintSeries(item)
    end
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
-- 缓存键带 parent：同一面板几十个槽位共用同一个子控件名
    local key = parent .. "\0" .. facet
    if cache ~= nil and cache[key] == state then return end
    if cache ~= nil then cache[key] = state end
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
-- 把遮罩函数挂到另一个模块表上（快捷栏在自己的装配末尾调用）。
-- 幂等：重复调用只会覆盖成同一份引用，不会产生第二份实现。
function __MCF_SCOPE.EnchGlintInstall(scope)
    if type(scope) ~= "table" then return false end
    scope.EnchGlintSeries = __MCF_SCOPE.EnchGlintSeries
    scope.EnchGlintSprite = __MCF_SCOPE.EnchGlintSprite
    scope.EnchGlintPaint = __MCF_SCOPE.EnchGlintPaint
    scope.EnchGlintStep = __MCF_SCOPE.EnchGlintStep
    scope.EnchGlintNow = __MCF_SCOPE.EnchGlintNow
    return true
end
