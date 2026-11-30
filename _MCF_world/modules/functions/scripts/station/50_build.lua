-- 50_build.lua —— 自 station.lua 拆出（原 1834-2163 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local ANCHOR_BR = E.ANCHOR_BR
local ANCHOR_TL = E.ANCHOR_TL
local ARROW_BAR = E.ARROW_BAR
local ARROW_POS = E.ARROW_POS
local B = E.B
local CHEST_SLOTS = E.CHEST_SLOTS
local CLOSE = E.CLOSE
local COL_DARK = E.COL_DARK
local COL_LIST_BG = E.COL_LIST_BG
local COL_NO = E.COL_NO
local COL_OK = E.COL_OK
local COL_TEXT = E.COL_TEXT
local COL_TITLE = E.COL_TITLE
local CRAFT_BTN = E.CRAFT_BTN
local ChestCountName = E.ChestCountName
local ChestIconName = E.ChestIconName
local ChestItemCount = E.ChestItemCount
local ChestRect = E.ChestRect
local CountName = E.CountName
local Craft = E.Craft
local CraftRowText = E.CraftRowText
local DeleteOne = E.DeleteOne
local EMPTY_SPRITE = E.EMPTY_SPRITE
local Exists = E.Exists
local FB = E.FB
local FLAME_BAR = E.FLAME_BAR
local FLAME_POS = E.FLAME_POS
local FURNACE_SLOTS = E.FURNACE_SLOTS
local H = E.H
local ICON = E.ICON
local INFO1 = E.INFO1
local INFO2 = E.INFO2
local INFO3 = E.INFO3
local IconName = E.IconName
local KeyOf = E.KeyOf
local LH = E.LH
local LIST_BG = E.LIST_BG
local LOAD_FUEL = E.LOAD_FUEL
local LOAD_INPUT = E.LOAD_INPUT
local LW = E.LW
local LX = E.LX
local LY = E.LY
local LangPick = E.LangPick
local MakeColour = E.MakeColour
local NEXT = E.NEXT
local PAGE_INFO = E.PAGE_INFO
local PANEL = E.PANEL
local PREV = E.PREV
local ROW_PREFIX = E.ROW_PREFIX
local ResetSetterCache = E.ResetSetterCache
local RowsPerPage = E.RowsPerPage
local ST = E.ST
local STATUS = E.STATUS
local STLog = E.STLog
local ST_DEBUG = E.ST_DEBUG
local SetColour = E.SetColour
local SetSize = E.SetSize
local SetUIStateOpen = E.SetUIStateOpen
local SmeltRowText = E.SmeltRowText
local StatusParent = E.StatusParent
local TAKE_OUTPUT = E.TAKE_OUTPUT
local TITLE = E.TITLE
local W = E.W
local WithScreen = E.WithScreen
local X = E.X
local Y = E.Y
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 建 / 拆
function ST.Destroy()
-- 控件要整棵拆掉重建：值缓存必须一起清，否则新控件（初始为空）会被旧值挡住
    ResetSetterCache()
    WithScreen(function()
-- 图标和数量文字先单独删（数量文字是图标的子控件）
        local iconSlots = { "input", "fuel", "output", "result",
            1, 2, 3, 4, 5, 6, 7, 8, 9 }
        for i = 1, #iconSlots do
            local icon = IconName(iconSlots[i])
            if type(ST.DurBarDelete) == "function" then
                ST.DurBarDelete(icon, "furn_" .. tostring(iconSlots[i]))
            end
            DeleteOne(icon, CountName(iconSlots[i]))
            DeleteOne("", icon)
        end
        for i = 1, 7 do DeleteOne("", ROW_PREFIX .. tostring(i)) end
        for i = 1, CHEST_SLOTS do
            if type(ST.DurBarDelete) == "function" then
                ST.DurBarDelete(ChestIconName(i), "chest_" .. tostring(i))
            end
            DeleteOne(ChestIconName(i), ChestCountName(i))
            DeleteOne("", ChestIconName(i))
        end
        DeleteOne("", CRAFT_BTN)
        DeleteOne("", LOAD_INPUT)
        DeleteOne("", LOAD_FUEL)
        DeleteOne("", TAKE_OUTPUT)
        DeleteOne("", PREV)
        DeleteOne("", NEXT)
        DeleteOne("", PAGE_INFO)
        DeleteOne(StatusParent(), STATUS)
        DeleteOne(StatusParent(), TITLE)
        DeleteOne("", STATUS)
        DeleteOne("", INFO1)
        DeleteOne("", INFO2)
        DeleteOne("", INFO3)
        DeleteOne("", TITLE)
        DeleteOne("", CLOSE)
        DeleteOne("", LIST_BG)
-- 自定义的悬停提示框不在固定清单里，得单独删，否则换面板会留在屏幕上
        ST.SlotTipDelete()
        ST.SlotHoverDelete()
        ST.DestroyInventory()
        DeleteOne("", ARROW_BAR)
        DeleteOne("", FLAME_BAR)
        DeleteOne("", PANEL)
    end)
    ST.built = false
end
function ST.Build()
    ST.Destroy()
    if type(AddSpriteControl) ~= "function" or type(AddTextButtonControl) ~= "function" then
        return false
    end
    local list = ST.List()
    local rows = RowsPerPage()
    local pages = math.max(1, math.ceil(#list / rows))
    if ST.page > pages then ST.page = pages end
    if ST.page < 1 then ST.page = 1 end
    local startIndex = (ST.page - 1) * rows
    if #list > 0 then
        if ST.selected < 1 then ST.selected = 1 end
        if ST.selected > #list then ST.selected = #list end
    else
        ST.selected = 1
    end
    local ok = WithScreen(function()  -- 处理箱子与熔炉中的回调逻辑 ok为调用成功标记
        local bgSprite = "MCFF_UI_CRAFTING"
        if ST.kind == "furnace" then
            bgSprite = "MCFF_UI_FURNACE"
        elseif ST.kind == "chest" or ST.kind == "shop" then
            bgSprite = "MCFF_UI_CHEST"
        end
        local addOk, addRes = MCF_Invoke(AddSpriteControl, "", PANEL, bgSprite, ANCHOR_TL,
            { x = W, y = H, z = 0 }, { x = X, y = Y, z = 0 }, false)
        if not addOk or addRes == false then
            MCF_Invoke(AddSpriteControl, "", PANEL, "MCF_GRID_TEX", ANCHOR_TL,
                { x = W, y = H, z = 0 }, { x = X, y = Y, z = 0 }, false)
            if Exists() then SetColour("", PANEL, MakeColour(40, 40, 46, 240)) end
        end
        if not Exists() then return false end
-- 右侧配方列表底板：只有工作台的旧列表界面才需要；
-- 熔炉/箱子已经是纯格子界面，再画这块黑板会盖住进度条。
        if ST.kind ~= "furnace" and ST.kind ~= "chest" and ST.kind ~= "shop" then
            MCF_Invoke(AddSpriteControl, "", LIST_BG, "MCF_GRID_TEX", ANCHOR_TL,
                { x = LW, y = LH, z = 0 }, { x = LX, y = LY, z = 0 }, false)
            SetColour("", LIST_BG, COL_LIST_BG)
        end
        local title = LangPick("工作台", "Crafting")
        if ST.kind == "furnace" then
            title = LangPick("熔炉", "Furnace")
        elseif ST.kind == "chest" then
            title = LangPick("箱子", "Chest")
        elseif ST.kind == "shop" then
            title = (type(ST.shopTitle) == "string" and ST.shopTitle ~= "")
                and ST.shopTitle or LangPick("村民商店", "Villager Shop")
        elseif (ST.gridSize or 3) <= 2 then
            title = LangPick("背包合成 (2x2)", "Inventory Crafting (2x2)")
        end
-- 熔炉 / 箱子没有右侧配方列表，标题和关闭按钮直接放在主面板顶部；
-- 否则会飘在面板右侧的空白处。
-- ★ 标题的 parent 必须写面板（StatusParent）：挂 HUD 根节点的纯文本会被面板盖住。
        local titleParent = StatusParent()
        local titleX, titleY = 10, 8
        local closeX = LX + LW - 68
        if ST.kind == "furnace" or ST.kind == "chest" or ST.kind == "shop" then
            titleX, titleY = 8, 2
            closeX = X + W - 68
        end
-- 面板标题文字全部移除：箱子 / 熔炉 / 商店都不画。
-- 玩家模块的 3x3 界面）保留金色标题。Destroy 按名字删 TITLE 是安全空操作；
-- 商店和箱子的区分靠悬停提示框里的绿色"经验购买 N 级"一行。
        if ST.kind == "crafting" then
            MCF_Invoke(AddTextControl, titleParent, TITLE, title, ANCHOR_TL,
                { x = titleX, y = titleY, z = 1 }, false, "Heading")
            SetColour(titleParent, TITLE, COL_TITLE)
        end
        MCF_Invoke(AddTextButtonControl, "", CLOSE, LangPick("关闭", "Close"), ANCHOR_TL,
            { x = closeX, y = LY + 8, z = 1 }, false, "Normal")
        SetSize("", CLOSE, 60, 24)
-- 配方行（熔炉/箱子没有列表，不建这些按钮）
        for i = 1, ((ST.kind == "furnace" or ST.kind == "chest" or ST.kind == "shop") and 0 or rows) do
            local name = ROW_PREFIX .. tostring(i)
            local recipe = list[startIndex + i]
            local text = " "
            if recipe ~= nil then
                if ST.kind == "furnace" then
                    text = SmeltRowText(recipe)
                else
                    text = CraftRowText(recipe)
                end
            end
            local y = LY + 38 + (i - 1) * 28
            MCF_Invoke(AddTextButtonControl, "", name, text, ANCHOR_TL,
                { x = LX + 8, y = y, z = 1 }, false, "Fine")
            SetSize("", name, LW - 16, 26)
        end
        if ST.kind == "furnace" then
-- 三个格子：原料 / 燃料 / 产物（坐标来自 furnace.png 实测）
            local slots = { "input", "fuel", "output" }
            for i = 1, #slots do
                local name = slots[i]
                local pos = FURNACE_SLOTS[name]
                local ix, iy = X + pos.x * 2, Y + pos.y * 2
-- 产物槽是 24x24，图标 16x16 居中放
                if name == "output" then
                    ix = ix + 8
                    iy = iy + 8
                end
                MCF_Invoke(AddSpriteControl, "", IconName(name), EMPTY_SPRITE,
                    ANCHOR_TL, { x = ICON, y = ICON, z = 2 },
                    { x = ix, y = iy, z = 2 }, false)
                MCF_Invoke(AddTextControl, IconName(name), CountName(name), "",
                    ANCHOR_BR, { x = ICON - 3, y = ICON - 3, z = 3 }, false, "Normal")
-- 耐久条：原料 / 燃料 / 产物格里的工具同样显示耐久（需求 2026-11-23）
                if type(ST.DurBarBuild) == "function" then
                    ST.DurBarBuild(IconName(name), "furn_" .. name, ICON, ICON)
                end
            end
-- 熔炼进度：MC 原版遮罩帧，一张图按进度换精灵
            local aw, ah = ARROW_POS.w * 2, ARROW_POS.h * 2
            MCF_Invoke(AddSpriteControl, "", ARROW_BAR, "MCFF_ARROW_00", ANCHOR_TL,
                { x = aw, y = ah, z = 3 },
                { x = X + ARROW_POS.x * 2, y = Y + ARROW_POS.y * 2, z = 3 }, false)
            local fw, fh = FLAME_POS.w * 2, FLAME_POS.h * 2
            MCF_Invoke(AddSpriteControl, "", FLAME_BAR, "MCFF_FLAME_00", ANCHOR_TL,
                { x = fw, y = fh, z = 3 },
                { x = X + FLAME_POS.x * 2, y = Y + FLAME_POS.y * 2, z = 3 }, false)
-- 状态一行，放在物品栏下面那条留白里
            MCF_Invoke(AddTextControl, StatusParent(), STATUS, "", ANCHOR_TL,
                { x = 16, y = 316, z = 3 }, false, "Fine")
            SetColour(StatusParent(), STATUS, COL_DARK)
-- 玩家物品栏
            ST.BuildInventory()
        elseif ST.kind == "chest" or ST.kind == "shop" then
-- 3x9 箱子格 + 玩家物品栏（贴图自带下面的 27+9 格）
-- 商店复用同一套格子：内容来自 ST.shopItems（虚拟），点击 = 购买
            for index = 1, CHEST_SLOTS do
                local ix, iy = ChestRect(index)
                MCF_Invoke(AddSpriteControl, "", ChestIconName(index), EMPTY_SPRITE,
                    ANCHOR_TL, { x = ICON, y = ICON, z = 2 },
                    { x = ix, y = iy, z = 2 }, false)
                MCF_Invoke(AddTextControl, ChestIconName(index), ChestCountName(index), "",
                    ANCHOR_BR, { x = ICON - 3, y = ICON - 3, z = 3 }, false, "Normal")
-- 耐久条：箱子 / 末影箱格里的工具显示耐久（商店格是虚拟商品，不需要）
                if ST.kind == "chest" and type(ST.DurBarBuild) == "function" then
                    ST.DurBarBuild(ChestIconName(index), "chest_" .. tostring(index), ICON, ICON)
                end
            end
            MCF_Invoke(AddTextControl, StatusParent(), STATUS, "", ANCHOR_TL,
                { x = 16, y = 316, z = 3 }, false, "Fine")
            SetColour(StatusParent(), STATUS, COL_DARK)
            ST.BuildInventory()
        else
-- 3x3 / 2x2 预览槽 + 产物槽
            for row = 1, 3 do
                for col = 1, 3 do
                    local slot = (row - 1) * 3 + col
                    local sx = X + 62 + (col - 1) * 36
                    local sy = Y + 36 + (row - 1) * 36
                    MCF_Invoke(AddSpriteControl, "", IconName(slot), "MCF_GRID_TEX",
                        ANCHOR_TL, { x = ICON, y = ICON, z = 2 },
                        { x = sx, y = sy, z = 2 }, false)
                    MCF_Invoke(AddTextControl, IconName(slot), CountName(slot), "",
                        ANCHOR_BR, { x = ICON - 3, y = ICON - 3, z = 3 }, false, "Normal")
                end
            end
            MCF_Invoke(AddSpriteControl, "", IconName("result"), "MCF_GRID_TEX",
                ANCHOR_TL, { x = ICON, y = ICON, z = 2 },
                { x = X + 250, y = Y + 72, z = 2 }, false)
            MCF_Invoke(AddTextControl, IconName("result"), CountName("result"), "",
                ANCHOR_BR, { x = ICON - 3, y = ICON - 3, z = 3 }, false, "Normal")
            MCF_Invoke(AddTextButtonControl, "", CRAFT_BTN, LangPick("合成", "Craft"), ANCHOR_TL,
                { x = LX + 8, y = LY + 240, z = 1 }, false, "Normal")
            SetSize("", CRAFT_BTN, 120, 28)
            SetColour("", CRAFT_BTN, COL_OK)
            MCF_Invoke(AddTextControl, StatusParent(), STATUS, "", ANCHOR_TL,
                { x = 8, y = 274, z = 2 }, false, "Fine")
            SetColour(StatusParent(), STATUS, COL_TEXT)
            MCF_Invoke(AddTextButtonControl, "", PREV, LangPick("上一页", "Prev"), ANCHOR_TL,
                { x = LX + 8, y = LY + 302, z = 1 }, false, "Normal")
            SetSize("", PREV, 82, 24)
            MCF_Invoke(AddTextButtonControl, "", NEXT, LangPick("下一页", "Next"), ANCHOR_TL,
                { x = LX + 96, y = LY + 302, z = 1 }, false, "Normal")
            SetSize("", NEXT, 82, 24)
            MCF_Invoke(AddTextControl, "", PAGE_INFO, "", ANCHOR_TL,
                { x = LX + 188, y = LY + 307, z = 1 }, false, "Fine")
            SetColour("", PAGE_INFO, COL_NO)
        end
        return true
    end)
    if not ok or not Exists() then
        ST.Destroy()
        return false
    end
    ST.built = true
    ST.visible = true
-- 一次性诊断：确认面板和图标控件都真的建成了（排查"图标空白"，每次开面板一条）
    if ST_DEBUG == true and ST.kind == "furnace" then
        local okIcon, hasIcon = MCF_Invoke(ControlExists, "", IconName("input"))
        STLog("build kind=furnace panel=" .. tostring(Exists())
            .. " icon-input=" .. tostring(okIcon and hasIcon == true))
    end
    ST.Refresh()
    return true
end
-- 打开 / 关闭
function ST.OpenCrafting(gridSize)
    ST.kind = "crafting"
    ST.gridSize = math.max(1, math.min(3, math.floor(tonumber(gridSize) or 3)))
    ST.cell = nil
    ST.selected = 1
    ST.page = 1
    ST.status = ""
    local built = ST.Build()
    if built then SetUIStateOpen("station", true) end
    return built
end
function ST.OpenFurnace(col, row)
    if col == nil or row == nil then return false end
    ST.kind = "furnace"
    ST.gridSize = 3
    ST.cell = { col = col, row = row }
    ST.selected = 1
    ST.page = 1
    ST.status = ""
    local built = ST.Build()
-- 熔炉开着：关掉玩家镜头控制（滚轮 / 拖动会和格子操作抢输入）
    if built then
        SetUIStateOpen("station", true)
        MCFStationCursorOpen()  -- 容器光标：登记归属 + 恢复残留手持
    end
    return built
end
-- 起床战争村民商店：打开**同一个箱子面板**，内容是传入的虚拟物品表。
-- items = { { id = "wool_white", item = "white_wool", count = 8, price = 5,
-- label = "白羊毛" }, ... }
-- pid = 买家（本机玩家编号，买东西时回传给 _MCF）
function ST.OpenShop(pid, items, title, level)
    if type(items) ~= "table" or #items == 0 then return false end
    ST.kind = "shop"
    ST.gridSize = 3
    ST.cell = nil
    ST.selected = 1
    ST.page = 1
    ST.status = ""
    ST.statusColour = nil
    ST.statusUntil = nil
    ST.leftHeld = false
    ST.rightHeld = false
    ST.dragMode = nil
    ST.dragDone = nil
    ST.downRegion = nil
    ST.dragMx, ST.dragMy = nil, nil
    ST.shopItems = items
    ST.shopPid = tonumber(pid)
    ST.shopTitle = tostring(title or "")
-- 等级由 _MCF 随打开参数带过来（data 按脚本隔离，本模块读不到那张表）
    ST.shopLevel = math.max(0, math.floor(tonumber(level) or 1))
-- 打开商店的这次右键往往还按着（引擎会连发 down）：等它松开才能买第一件
    ST.shopPressKey = "mouse right"
    local built = ST.Build()
    if built then
        SetUIStateOpen("station", true)
-- 商店不参与容器拿放：光标代理 / 残留手持都放到物理帧里处理
-- （OpenShop 是在跨模组回调里被调到的，不能再嵌套 CallScript）。
        ST.shopInit = true
        ST.Refresh()
    end
    return built
end
function ST.OpenChest(col, row)
    if col == nil or row == nil then return false end
    ST.kind = "chest"
    ST.ender = nil
    ST.gridSize = 3
    ST.cell = { col = col, row = row }
    ST.selected = 1
    ST.page = 1
    ST.status = ""
-- 诊断：这一箱打开时到底有几格内容（排查空箱时看这一行）
    if type(data) == "table" and type(data.mcfChests) == "table" then
        local chest = data.mcfChests[KeyOf(col, row)]
        STLog("open-chest col=" .. tostring(col) .. " row=" .. tostring(row)
            .. " slots=" .. tostring(ChestItemCount(chest)))
    end
    local built = ST.Build()
    if built then
        SetUIStateOpen("station", true)
        MCFStationCursorOpen()  -- 容器光标：登记归属 + 恢复残留手持
    end
    return built
end
-- 末影箱：外观复用箱子面板（27 格），内容换成"当前玩家自己的仓库"。
-- ST.ender = true 会让 ST.ChestState 改走 ST.EnderState（每人一份），
-- 格子点击、拖拽、关闭等全部沿用箱子的实现。
function ST.OpenEnderChest(col, row)
    if col == nil or row == nil then return false end
    ST.kind = "chest"
    ST.ender = true
    ST.gridSize = 3
    ST.cell = { col = col, row = row }
    ST.selected = 1
    ST.page = 1
    ST.status = ""
-- 诊断：这次打开的是谁的仓库、里面有几格（排查"开了空箱"时看这一行）
    if type(ST.EnderState) == "function" then
        local state = ST.EnderState(true)
        local n = 0
        if type(state) == "table" and type(state.slots) == "table" then
            for _ in pairs(state.slots) do n = n + 1 end
        end
        STLog("open-ender-chest col=" .. tostring(col) .. " row=" .. tostring(row)
            .. " owner=" .. tostring(ST.pid) .. " slots=" .. tostring(n))
    end
    local built = ST.Build()
    if built then
        SetUIStateOpen("station", true)
        MCFStationCursorOpen()
    end
    return built
end
-- 右键功能方块：blockName 由框架直接传进来（避免嵌套 CallScript 回查）
function ST.OpenAt(col, row, blockName)
    if col == nil or row == nil then return false end
    local block = blockName
    if type(block) ~= "string" or block == "" then
        block = B.BlockAt(col, row)
    end
    if block == nil then return false end
    local def = FB.Get(block)
    if def == nil then return false end
    if def.kind == "furnace" then
        return ST.OpenFurnace(col, row)
    elseif def.kind == "chest" then
        return ST.OpenChest(col, row)
    elseif def.kind == "enderchest" then
        return ST.OpenEnderChest(col, row)
    elseif def.kind == "enchant_table" or def.kind == "anvil" then
        -- 附魔台 / 铁砧：面板与交互都走本框架那一份（见 87_ench.lua）
        if type(ST.EnchOpen) == "function" then return ST.EnchOpen(def.kind, col, row) end
        return false
    end
    return ST.OpenCrafting(def.grid or 3)
end
