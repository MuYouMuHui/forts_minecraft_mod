-- 20_panel.lua —— 自 station.lua 拆出（原 929-1227 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local CHEST_SLOTS = E.CHEST_SLOTS
local COL_BAD = E.COL_BAD
local COL_DARK = E.COL_DARK
local COL_NO = E.COL_NO
local COL_OK = E.COL_OK
local COL_TEXT = E.COL_TEXT
local COL_WHITE = E.COL_WHITE
local CRAFT_BTN = E.CRAFT_BTN
local Config = E.Config
local Craft = E.Craft
local Exists = E.Exists
local ICON = E.ICON
local ICON_PREFIX = E.ICON_PREFIX
local LIST_BG = E.LIST_BG
local LangPick = E.LangPick
local PAGE_INFO = E.PAGE_INFO
local PANEL = E.PANEL
local ROW_PREFIX = E.ROW_PREFIX
local ResetSetterCache = E.ResetSetterCache
local RowsPerPage = E.RowsPerPage
local ST = E.ST
local STATUS = E.STATUS
local SelectedRecipe = E.SelectedRecipe
local SetColour = E.SetColour
local SetSprite = E.SetSprite
local SetText = E.SetText
local StackCount = E.StackCount
local Truncate = E.Truncate
local U = E.U
local WithScreen = E.WithScreen
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 界面刷新
-- 熔炉 / 工作台的格子坐标（单位：原版 GUI 像素，176x166）
-- 都是拿贴图实测出来的，和 MC 容器贴图里的凹槽一一对应。
-- 熔炉：原料槽 / 燃料槽 / 产物槽 + 玩家物品栏
local FURNACE_SLOTS = {
    input = { x = 56, y = 17 },
    fuel = { x = 56, y = 53 },
    output = { x = 112, y = 31 },  -- 24x24，图标居中
}
-- 工作台：3x3 + 结果槽
local BENCH_CELLS = {
    { x = 30, y = 17 }, { x = 48, y = 17 }, { x = 66, y = 17 },
    { x = 30, y = 35 }, { x = 48, y = 35 }, { x = 66, y = 35 },
    { x = 30, y = 53 }, { x = 48, y = 53 }, { x = 66, y = 53 },
}
local BENCH_RESULT = { x = 120, y = 31 }
-- 玩家物品栏（两张贴图位置一样）
local INV_COLS, INV_ROWS = 9, 3
local INV_ORIGIN = { x = 8, y = 84 }
local HOTBAR_ORIGIN = { x = 8, y = 142 }
local SLOT_STEP = 18
-- 空槽位用透明精灵，绝不能用 MCF_GRID_TEX（那是 8x8 纯白，会画成白方块）
local EMPTY_SPRITE = "MCFP_EMPTY"
local ARROW_BAR = "MCFF_SMELT_ARROW_BAR"
local FLAME_BAR = "MCFF_SMELT_FLAME_BAR"
-- 和上面切帧的 FRAMES 保持一致
local BAR_FRAMES = 16
-- MC 容器贴图里的槽位坐标（原版像素）
local ARROW_POS = { x = 79, y = 34, w = 24, h = 16 }
local FLAME_POS = { x = 56, y = 36, w = 14, h = 14 }
-- 进度 0..1 -> 帧号 0..16 -> 精灵名
local function BarSprite(prefix, frac)
    if frac == nil or frac ~= frac then frac = 0 end
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    local n = math.floor(frac * BAR_FRAMES + 0.5)
    if n < 0 then n = 0 end
    if n > BAR_FRAMES then n = BAR_FRAMES end
    return string.format("%s_%02d", prefix, n)
end
ST.BarSprite = BarSprite
local function IconName(slot)
    return ICON_PREFIX .. tostring(slot)
end
local function CountName(slot)
    return IconName(slot) .. "_N"
end
-- 配方预览：每个格子里的材料（tag 取第一个物品的图标）
local function CellIngredient(recipe, row, col)
    if recipe == nil or type(recipe.cells) ~= "table" then return nil end
    local line = recipe.cells[row]
    if type(line) ~= "table" then return nil end
    return line[col]
end
local function IngredientIcon(ing)
    if type(ing) ~= "table" then return nil end
    if ing.tag ~= nil then
        local items = U.TagItems(ing.tag)
        if items ~= nil and items[1] ~= nil then return B.ItemIcon(items[1]) end
        return nil
    end
    return B.ItemIcon(ing.item)
end
local function IngredientLabel(ing, count)
    if type(ing) ~= "table" then return "?" end
    if ing.tag ~= nil then
        return string.format("%s x%d", U.TagLabel(ing.tag), count or ing.count or 1)
    end
    return string.format("%s x%d", B.ItemLabel(ing.item), count or ing.count or 1)
end
local function CraftRowText(recipe)
    local parts = {}
    for i = 1, #recipe.ingredients do
        local ing = recipe.ingredients[i]
        parts[#parts + 1] = IngredientLabel(ing, ing.count)
    end
    local text = string.format("%s x%d  <-  %s",
        B.ItemLabel(recipe.output.item), recipe.output.count,
        table.concat(parts, " + "))
    return Truncate(text, 78)
end
local function SmeltRowText(recipe)
    local text = string.format("%s x%d  <-  %s x%d",
        B.ItemLabel(recipe.output.item), recipe.output.count,
        B.ItemLabel(recipe.input.item), recipe.input.count)
    return Truncate(text, 78)
end
local function CraftCan(recipe)
    if recipe == nil or Craft == nil then return false end
    return Craft.CanMake(recipe.id) == true
end
local function CraftStatusText()
    local recipe = SelectedRecipe()
    if recipe == nil then
        return LangPick("没有可用配方", "No recipe available"), COL_NO
    end
    if CraftCan(recipe) then
        return (LangPick("材料齐全，可以合成 ", "Materials ready, can craft ")
            .. B.ItemLabel(recipe.output.item)), COL_OK
    end
    return (LangPick("材料不足：", "Missing: ")
        .. IngredientLabel(recipe.ingredients[1])), COL_BAD
end
local function SetCount(iconName, slot, count)
    local text = ""
    count = math.floor(tonumber(count) or 0)
    if count > 1 then text = tostring(count) end
    SetText(iconName, CountName(slot), text)
end
-- 箱子（普通箱子：单格 27 格，不做相邻大箱子合并）
-- CHEST_COLS / CHEST_ROWS / CHEST_SLOTS 在文件前段（SeedChestAt 之前）已声明，
-- 这里不能再 local 一次，否则会遮蔽成新的 nil。
local CHEST_ORIGIN = { x = 8, y = 18 }
local CHEST_ICON = "MCFF_CHEST_SLOT_"
local CHEST_COUNT = "MCFF_CHEST_CNT_"
local function ChestIconName(index) return CHEST_ICON .. tostring(index) end
local function ChestCountName(index) return CHEST_COUNT .. tostring(index) end
-- 文字 / 底板父节点选择：熔炉 / 箱子 / 商店的标题和状态行必须挂在面板贴图
-- 下面，工作台（旧合成列表）挂在右侧列表底板上；挂在 HUD 根节点的纯文本
-- 会被底板整块盖住（"提示看不见"的根因）。
local function StatusParent()
    if ST.kind == "crafting" then return LIST_BG end
    return PANEL
end
-- 商店货币是等级（Lv）。data 表按脚本隔离，本模块读不到 _MCF 的等级，
-- 等级由 _MCF 的 shop.lua 在打开 / 变化时经 mcf_functions_shop_wallet 推进来。
local function ShopWallet(pid)
    local level = ST.shopLevel
    if level == nil then level = 1 end
    return math.max(0, math.floor(tonumber(level) or 1))
end
-- 接收 _MCF 推来的最新等级（变了才刷新面板）
function ST.SetShopLevel(level)
    level = math.max(0, math.floor(tonumber(level) or 1))
    if ST.shopLevel == level then return true end
    ST.shopLevel = level
    if ST.visible == true and ST.kind == "shop" then ST.Refresh() end
    return true
end
function ST.Refresh()
    if not ST.built then return false end
    if not Exists() then
-- 控件被引擎单方面清掉了（换局 / 切场景，没走我们的 Destroy）：缓存一律作废
        ResetSetterCache()
        return false
    end
    local list = ST.List()
    local rows = RowsPerPage()
    local pages = math.max(1, math.ceil(#list / rows))
    if ST.page > pages then ST.page = pages end
    if ST.page < 1 then ST.page = 1 end
    local startIndex = (ST.page - 1) * rows
    local recipe = SelectedRecipe()
    WithScreen(function()
        if ST.kind == "shop" then
-- 商店：和箱子完全同款的格子，内容来自 ST.shopItems（虚拟，不碰 data.mcfChests）。
-- 每格只画图标 + 右下角数量，和普通物品一样；价钱 / 等级要求由
-- ShopTipFrame 的悬停提示框和物品简介里的绿色一行负责，这里不再写文字。
            local items = ST.shopItems or {}
            for index = 1, CHEST_SLOTS do
                local sku = items[index]
                local count = 0
                local sprite = EMPTY_SPRITE
                if type(sku) == "table" then
                    count = math.max(0, math.floor(tonumber(sku.count) or 1))
                    local item = tostring(sku.item or "")
                    if item ~= "" then sprite = B.ItemIcon(item) end
                end
                SetSprite("", ChestIconName(index), sprite)
                SetColour("", ChestIconName(index), COL_WHITE)
                local text = ""
                if count > 1 then text = tostring(count) end
                SetText(ChestIconName(index), ChestCountName(index), text)
            end
-- 状态行只留"购买反馈"：物品的价钱 / 等级要求已经挪到物品简介和悬停提示框里了，
-- 那句「等级 %d · 点击箱子里的物品购买」按需求去掉，不再占一行。
            if ST.status ~= "" and ST.statusUntil ~= nil
                and (ST.frame or 0) > ST.statusUntil then
                ST.status = ""
            end
            if ST.status ~= "" then
                SetText(StatusParent(), STATUS, ST.status)
                SetColour(StatusParent(), STATUS, ST.statusColour or COL_DARK)
            else
                SetText(StatusParent(), STATUS, "")
            end
            ST.RefreshInventory()
        elseif ST.kind == "chest" then
            local chest = ST.ChestState(false)
            for index = 1, CHEST_SLOTS do
                local stack = chest and chest.slots and chest.slots[index] or nil
                local count = StackCount(stack)
                local sprite = EMPTY_SPRITE
                if count > 0 then sprite = B.ItemIcon(stack.item) end
                SetSprite("", ChestIconName(index), sprite)
                local text = ""
                if count > 1 then text = tostring(count) end
                SetText(ChestIconName(index), ChestCountName(index), text)
-- 耐久条：箱子 / 末影箱格里的工具显示耐久（需求 2026-11-23）
                if type(ST.DurBarUpdate) == "function" then
                    ST.DurBarUpdate(ChestIconName(index), "chest_" .. tostring(index),
                        ST.BarFracOf(stack), ICON, ICON)
                end
-- 箱子格里的附魔物品：叠一层和背包同一套 UI 遮罩
                if type(ST.EnchGlintUpdate) == "function" then
                    ST.EnchGlintUpdate(ChestIconName(index), stack)
                end
            end
-- 底部不再放常驻操作提示（原版没有这一行，用户反馈"下面多了一行字"）：
-- 只显示一次性反馈（取出 xN / 背包已满 / 箱子已满 之类），没有消息就留空。
            SetText(StatusParent(), STATUS, ST.status ~= "" and ST.status or "")
            SetColour(StatusParent(), STATUS, COL_DARK)
            ST.RefreshInventory()
        elseif ST.kind == "furnace" then
            local state = ST.FurnaceState(false)
            local input = state and state.input or nil
            local fuel = state and state.fuel or nil
            local output = state and state.output or nil
            SetSprite("", IconName("input"), input and B.ItemIcon(input.item) or EMPTY_SPRITE)
            SetCount(IconName("input"), "input", StackCount(input))
            SetSprite("", IconName("fuel"), fuel and B.ItemIcon(fuel.item) or EMPTY_SPRITE)
            SetCount(IconName("fuel"), "fuel", StackCount(fuel))
            SetSprite("", IconName("output"), output and B.ItemIcon(output.item) or EMPTY_SPRITE)
            SetCount(IconName("output"), "output", StackCount(output))
-- 耐久条：熔炉三格里的工具显示耐久（需求 2026-11-23）
            if type(ST.DurBarUpdate) == "function" then
                ST.DurBarUpdate(IconName("input"), "furn_input", ST.BarFracOf(input), ICON, ICON)
                ST.DurBarUpdate(IconName("fuel"), "furn_fuel", ST.BarFracOf(fuel), ICON, ICON)
                ST.DurBarUpdate(IconName("output"), "furn_output", ST.BarFracOf(output), ICON, ICON)
            end
-- 熔炉三格里的附魔物品：和背包 / 附魔台同一套遮罩
            if type(ST.EnchGlintUpdate) == "function" then
                ST.EnchGlintUpdate(IconName("input"), input)
                ST.EnchGlintUpdate(IconName("fuel"), fuel)
                ST.EnchGlintUpdate(IconName("output"), output)
            end
-- 进度条（箭头 = 熔炼进度，火焰 = 燃料剩余）
            local cookFrames0 = math.max(1, math.floor((tonumber(Config.SmeltSeconds) or 8) * 25))
            local cookFrac = 0
            if state ~= nil then
                cookFrac = (tonumber(state.cook) or 0) / cookFrames0
            end
            if cookFrac < 0 then cookFrac = 0 end
            if cookFrac > 1 then cookFrac = 1 end
            local burnFrac = 0
            if state ~= nil and (tonumber(state.burnMax) or 0) > 0 then
                burnFrac = (tonumber(state.burn) or 0) / state.burnMax
            end
            if burnFrac < 0 then burnFrac = 0 end
            if burnFrac > 1 then burnFrac = 1 end
            SetSprite("", ARROW_BAR, ST.BarSprite("MCFF_ARROW", cookFrac))
            SetSprite("", FLAME_BAR, ST.BarSprite("MCFF_FLAME", burnFrac))
-- 底部不再放常驻提示（原版没有这一行；熔炼进度看上面的箭头进度条）：
-- 只显示一次性反馈（取出 xN / 背包已满 / 放入燃料 xN 之类），没有消息就留空。
            SetText(StatusParent(), STATUS, ST.status ~= "" and ST.status or "")
            SetColour(StatusParent(), STATUS, COL_DARK)
-- 玩家物品栏
            ST.RefreshInventory()
        else
-- 3x3（或 2x2）预览
            for row = 1, 3 do
                for col = 1, 3 do
                    local slot = (row - 1) * 3 + col
                    local ing = nil
                    if recipe ~= nil and (ST.gridSize >= 3 or (row <= 2 and col <= 2)) then
                        ing = CellIngredient(recipe, row, col)
                    end
                    SetSprite("", IconName(slot),
                        ing and IngredientIcon(ing) or EMPTY_SPRITE)
                    SetCount(IconName(slot), slot, 0)
                end
            end
            SetSprite("", IconName("result"),
                recipe and B.ItemIcon(recipe.output.item) or EMPTY_SPRITE)
            SetCount(IconName("result"), "result", recipe and recipe.output.count or 0)
            local text, colour = CraftStatusText()
            SetText(StatusParent(), STATUS, text)
            SetColour(StatusParent(), STATUS, colour)
            SetColour("", CRAFT_BTN, CraftCan(recipe) and COL_OK or COL_NO)
            if recipe ~= nil then
                local pageFmt = LangPick("第 %d/%d 页 · %s", "page %d/%d · %s")
                SetText("", PAGE_INFO, string.format(pageFmt, ST.page, pages,
                    recipe.grid <= 2 and "2x2" or "3x3"))
            end
        end
-- 行高亮：选中项绿色
        for i = 1, rows do
            local name = ROW_PREFIX .. tostring(i)
            local index = startIndex + i
            if index == ST.selected then
                SetColour("", name, COL_OK)
            else
                SetColour("", name, COL_TEXT)
            end
        end
    end)
    return true
end
-- 玩家物品栏（熔炉容器贴图自带 27+9 格）
-- 格子数据归 _MCF_players（和背包共用同一份），这里只负责：
-- 导出本文件定义（后续文件经 E 解包）
E.ARROW_BAR = ARROW_BAR
E.ARROW_POS = ARROW_POS
E.CHEST_ORIGIN = CHEST_ORIGIN
E.ChestCountName = ChestCountName
E.ChestIconName = ChestIconName
E.CountName = CountName
E.CraftRowText = CraftRowText
E.EMPTY_SPRITE = EMPTY_SPRITE
E.FLAME_BAR = FLAME_BAR
E.FLAME_POS = FLAME_POS
E.FURNACE_SLOTS = FURNACE_SLOTS
E.HOTBAR_ORIGIN = HOTBAR_ORIGIN
E.INV_COLS = INV_COLS
E.INV_ORIGIN = INV_ORIGIN
E.INV_ROWS = INV_ROWS
E.IconName = IconName
E.SLOT_STEP = SLOT_STEP
E.ShopWallet = ShopWallet
E.SmeltRowText = SmeltRowText
E.StatusParent = StatusParent
