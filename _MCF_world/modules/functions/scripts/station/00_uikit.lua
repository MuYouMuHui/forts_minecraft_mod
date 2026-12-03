-- 00_uikit.lua —— 自 station.lua 拆出（原 28-341 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local B = E.B
local Config = E.Config
local ST = E.ST
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 界面文案语言选择：与 _MCF_actors 的 LangPick 同一套判定 ——
-- 引擎语言含 "chin" 用中文，含 "russ" 或以 "ru" 开头用俄语，其它一律英文。
-- 必须在调用时取（引擎 Language() 加载期可能未就绪），结果按原始值缓存。
local langRawSeen = "？"  -- 上次问到的原始语言名（"？"=还没问过）
local langMode = "en"  -- 当前界面文案语言：zh / ru / en
local function UiLang()  -- 界面文案语言（引擎语言含 chin 用中文，含 russ 或以 ru 开头用俄语，其余英文）
    if type(Language) == "function" then
        local ok, raw = MCF_Invoke(Language)
        if ok and type(raw) == "string" then
            local key = string.lower(raw)
            if key ~= langRawSeen then
                langRawSeen = key
                if string.find(key, "chin", 1, true) ~= nil then
                    langMode = "zh"
                elseif string.find(key, "russ", 1, true) ~= nil
                    or string.find(key, "ru", 1, true) == 1 then
                    langMode = "ru"
                else
                    langMode = "en"
                end
            end
        end
    end
    return langMode
end
-- 俄语界面文案表：键 = 中文原文（与 LangPick 第一参数逐字一致），查不到退回英文
local TEXT_RU = {
    ["%s 不能烧"] = "%s нельзя переплавить",
    ["%s 不是燃料"] = "%s не является топливом",
    ["背包写入失败"] = "Не удалось записать в инвентарь",
    ["这一格是空的"] = "Этот слот пуст",
    ["取物失败，物品已保留在熔炉里"] = "Не удалось забрать, предметы остались в печи",
    ["背包已满，物品留在熔炉里"] = "Инвентарь полон, предметы остались в печи",
    ["背包已满，%d 个留在熔炉里"] = "Инвентарь полон, %d осталось в печи",
    ["背包已满，%d 个掉在了地上"] = "Инвентарь полон, %d выпало на землю",
    ["%s 不能烧，也不是燃料"] = "%s нельзя переплавить, и это не топливо",
    ["已合成 %s"] = "Скрафчено: %s",
    ["合成失败：%s"] = "Ошибка крафта: %s",
    ["先选一条熔炼配方"] = "Сначала выберите рецепт переплавки",
    ["熔炉状态不可用"] = "Состояние печи недоступно",
    ["原料槽里已有别的物品"] = "В слоте сырья уже лежит другой предмет",
    ["背包里没有 %s"] = "В инвентаре нет: %s",
    ["原料槽已满"] = "Слот сырья заполнен",
    ["放入 %s x%d"] = "Добавлено %s x%d",
    ["放入原料失败"] = "Не удалось положить сырьё",
    ["背包里没有可用燃料（煤 / 木炭 / 木板 / 原木）"] = "В инвентаре нет топлива (уголь / древесный уголь / доски / брёвна)",
    ["燃料槽已满或背包里没有燃料"] = "Слот топлива заполнен или в инвентаре нет топлива",
    ["放入燃料 %s x%d"] = "Добавлено топливо %s x%d",
    ["放入燃料失败"] = "Не удалось положить топливо",
    ["没有可取的产物"] = "Нет продукта для получения",
    ["取物失败，产物已保留在熔炉里"] = "Не удалось забрать, продукт остался в печи",
    ["背包已满，产物留在熔炉里"] = "Инвентарь полон, продукт остался в печи",
    ["取出 %s x%d，背包已满 %d 个留在熔炉里"] = "Получено %s x%d, инвентарь полон, %d осталось в печи",
    ["取出 %s x%d，背包已满 %d 个掉在地上"] = "Получено %s x%d, инвентарь полон, %d выпало",
    ["取出 %s x%d"] = "Получено %s x%d",
    ["取物失败，物品已保留在箱子里"] = "Не удалось забрать, предметы остались в сундуке",
    ["背包已满，物品留在箱子里"] = "Инвентарь полон, предметы остались в сундуке",
    ["背包已满，%d 个留在箱子里"] = "Инвентарь полон, %d осталось в сундуке",
    ["箱子已满"] = "Сундук полон",
    ["没有操控人物，无法操作背包"] = "Нет управляемого персонажа, инвентарь недоступен",
    ["背包已满"] = "Инвентарь полон",
    ["空"] = "пусто",
    ["没有可用配方"] = "Нет доступных рецептов",
    ["材料齐全，可以合成 "] = "Материалы готовы, можно скрафтить ",
    ["材料不足："] = "Не хватает: ",
    ["左键拿起 / 放下，右键拿一半 / 放 1 个；Shift+左键整组转移"] = "ЛКМ — взять / положить, ПКМ — половину / один; Shift+ЛКМ — всю стопку",
    ["把矿石放进上面的格子，燃料放进下面的格子"] = "Положите руду в верхний слот, топливо — в нижний",
    ["还要加点燃料"] = "Добавьте топливо",
    ["熔炼中 %d%%"] = "Плавка %d%%",
    ["点产物格取走"] = "Нажмите на слот продукта, чтобы забрать",
    ["第 %d/%d 页 · %s"] = "Стр. %d/%d · %s",
    ["工作台"] = "Верстак",
    ["熔炉"] = "Печь",
    ["箱子"] = "Сундук",
    ["背包合成 (2x2)"] = "Крафт в инвентаре (2x2)",
    ["关闭"] = "Закрыть",
    ["合成"] = "Скрафтить",
    ["上一页"] = "Назад",
    ["下一页"] = "Вперёд",
    ["上次离开时手上还有物品，已放回鼠标上"] = "При выходе у вас был предмет — он возвращён на курсор",
-- 商店（起床战争）：货币是等级 Lv
    ["数量 x%d"] = "Количество x%d",
    ["经验购买 %d 级"] = "Покупка за %d ур.",
    ["需要 %d 级（当前 %d 级）"] = "Нужен ур. %d (у вас %d)",
    ["等级不足：需要 %d 级，当前 %d 级"] = "Недостаточно уровней: нужно %d, есть %d",
    ["已购买 %s x%d（-%d 级）"] = "Куплено %s x%d (-%d ур.)",
-- 附魔台 / 铁砧（锻造台）：三处提示原先只在中英表里，俄文直接落到英文
    ["该附魔与这件装备的类型不符"] = "Это зачарование не подходит для этого предмета",
    ["消耗 %d 级（你有 %d 级）"] = "Нужно %d ур. (у вас %d)",
    ["这里放不下这件物品"] = "Здесь не поместить этот предмет",
    ["等待交易确认"] = "Ожидание подтверждения сделки",
}
local function LangPick(zh, en)  -- 界面文案按语言三选一
    local mode = UiLang()
    if mode == "zh" then return zh end
    if mode == "ru" then
        local ru = TEXT_RU[zh]
        if type(ru) == "string" then return ru end
    end
    return en
end
-- 状态行双语表：{ 中文格式串, 英文格式串 }（两边参数个数必须一致）
local STATUS_TEXT = {
    not_smeltable        = { "%s 不能烧", "%s cannot be smelted" },
    not_fuel             = { "%s 不是燃料", "%s is not fuel" },
    bag_write_failed     = { "背包写入失败", "inventory write failed" },
    slot_empty           = { "这一格是空的", "that slot is empty" },
    take_failed_furnace  = { "取物失败，物品已保留在熔炉里", "take failed, items kept in the furnace" },
    bag_full_furnace     = { "背包已满，物品留在熔炉里", "inventory full, items left in the furnace" },
    bag_full_left_furnace= { "背包已满，%d 个留在熔炉里", "inventory full, %d left in the furnace" },
    bag_full_dropped     = { "背包已满，%d 个掉在了地上", "inventory full, %d dropped on the ground" },
    not_smeltable_fuel   = { "%s 不能烧，也不是燃料", "%s cannot be smelted and is not fuel" },
    crafted              = { "已合成 %s", "crafted %s" },
    craft_failed         = { "合成失败：%s", "craft failed: %s" },
    pick_recipe          = { "先选一条熔炼配方", "pick a smelting recipe first" },
    furnace_unavailable  = { "熔炉状态不可用", "furnace state unavailable" },
    input_occupied       = { "原料槽里已有别的物品", "input slot already holds another item" },
    bag_missing          = { "背包里没有 %s", "no %s in your inventory" },
    input_full           = { "原料槽已满", "input slot is full" },
    input_added          = { "放入 %s x%d", "added %s x%d" },
    input_add_failed     = { "放入原料失败", "failed to add input" },
    no_fuel              = { "背包里没有可用燃料（煤 / 木炭 / 木板 / 原木）", "no usable fuel in inventory (coal / charcoal / planks / logs)" },
    fuel_full            = { "燃料槽已满或背包里没有燃料", "fuel slot full or no fuel in inventory" },
    fuel_added           = { "放入燃料 %s x%d", "added fuel %s x%d" },
    fuel_add_failed      = { "放入燃料失败", "failed to add fuel" },
    no_output            = { "没有可取的产物", "no output to take" },
    take_failed_output   = { "取物失败，产物已保留在熔炉里", "take failed, output kept in the furnace" },
    bag_full_output      = { "背包已满，产物留在熔炉里", "inventory full, output left in the furnace" },
    take_output_left     = { "取出 %s x%d，背包已满 %d 个留在熔炉里", "took %s x%d, inventory full, %d left in the furnace" },
    take_output_dropped  = { "取出 %s x%d，背包已满 %d 个掉在地上", "took %s x%d, inventory full, %d dropped" },
    take_output          = { "取出 %s x%d", "took %s x%d" },
    take_failed_chest    = { "取物失败，物品已保留在箱子里", "take failed, items kept in the chest" },
    bag_full_chest       = { "背包已满，物品留在箱子里", "inventory full, items left in the chest" },
    bag_full_left_chest  = { "背包已满，%d 个留在箱子里", "inventory full, %d left in the chest" },
    chest_full           = { "箱子已满", "chest is full" },
    no_actor             = { "没有操控人物，无法操作背包", "no character controlled, cannot use the inventory" },
    bag_full             = { "背包已满", "inventory full" },
}
-- 取一条双语文案并格式化（%s/%d 由调用方给；英文串参数个数与中文一致）
local function StT(key, ...)
    local pair = STATUS_TEXT[key]
    if pair == nil then return tostring(key) end
    local fmt = LangPick(pair[1], pair[2])
    if select("#", ...) == 0 then return fmt end
    local ok, text = pcall(string.format, fmt, ...)
    if ok then return text end
    return fmt  -- 参数对不上就退回纯格式串，绝不因为文案崩掉面板
end
local PANEL = "MCFF_STATION_BG"
local LIST_BG = "MCFF_STATION_LIST"
local TITLE = "MCFF_STATION_TITLE"
local CLOSE = "MCFF_STATION_CLOSE"
local ROW_PREFIX = "MCFF_STATION_ROW_"
local PREV = "MCFF_STATION_PREV"
local NEXT = "MCFF_STATION_NEXT"
local PAGE_INFO = "MCFF_STATION_PAGE"
local CRAFT_BTN = "MCFF_STATION_CRAFT"
local STATUS = "MCFF_STATION_STATUS"
local INFO1 = "MCFF_STATION_INFO1"
local INFO2 = "MCFF_STATION_INFO2"
local INFO3 = "MCFF_STATION_INFO3"
local ICON_PREFIX = "MCFF_STATION_ICON_"
local LOAD_INPUT = "MCFF_STATION_LOAD_INPUT"
local LOAD_FUEL = "MCFF_STATION_LOAD_FUEL"
local TAKE_OUTPUT = "MCFF_STATION_TAKE_OUTPUT"
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local ANCHOR_BR = (type(ANCHOR_BOTTOM_RIGHT) == "number") and ANCHOR_BOTTOM_RIGHT or 6
-- 每次打开时采集一次逻辑屏尺寸，子控件和命中始终读取这组数值。
function E.FitLayout(list)
    local screen = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_container_ui_metrics", {}, nil)
    if type(screen) ~= "table" then screen = {} end
    local fit = MCF_FitContainer(176, 166, tonumber(screen.unit) or 2,
        tonumber(Config.StationX) or 140, tonumber(Config.StationY) or 70,
        tonumber(screen.w) or 1600, tonumber(screen.h) or 900,
        list and (tonumber(Config.StationListWidth) or 330) or nil)
    for key, value in pairs(fit) do E[key] = value end
end
ST.visible = false
ST.built = false
ST.kind = nil  -- "crafting" / "furnace" / "chest" / "shop"
-- 商店（起床战争村民）：复用箱子面板，但内容是**虚拟**的（不写 data.mcfChests）：
-- ST.shopItems = { { id=, item=, count=, price=, label= }, ... } 1..N
-- 点击某一格 = 买那一件（发事件回 _MCF 的 MCF_BW_Buy，扣等级 / 发货都在那边）
ST.shopItems = nil
ST.shopLevel = nil
ST.shopPid = nil
ST.shopTitle = nil
-- 箱子 Shift+左键拖动：每帧按鼠标位置补搬经过的格子
ST.leftHeld = false
ST.dragMode = nil  -- "take" = 箱子->背包, "store" = 背包->箱子
ST.dragDone = nil
ST.downRegion = nil  -- 按下时鼠标所在区域，用于 Shift 后补开拖动
-- 上一帧补搬处理到哪个鼠标点（轨迹插值的起点）。★ **只在一次拖动内有意义**：
-- 松手 / 开关面板都必须一起归零，否则下一次拖动会从旧位置拉出一条直线，
-- 把线上从未悬停过的格子全部搬走（见 90_frame.lua 的补搬分支）。
ST.dragMx = nil
ST.dragMy = nil
ST.gridSize = 3
ST.cell = nil  -- 熔炉：{ col, row }
ST.selected = 1
ST.page = 1
ST.status = ""
ST.frame = 0
-- 待打开的 GUI：右键/背包按钮发生在引擎回调里，延迟到下一个物理帧再建控件，
-- 避免 CallScript 嵌套（框架 -> 功能模块 -> 玩家模块）。
ST.pending = nil
-- 界面打开时的镜头状态
local function SetUIStateOpen(key, open)
    if type(CallScript) ~= "function" then return false end
    local fn = open and "mcf_ui_acquire" or "mcf_ui_release"
    local ok, ret = MCF_Invoke(CallScript, MCF_Target("_mcf_players"), -1, fn, { key }, nil)
    if not ok then return false end
-- 跨脚本返回值不可靠，只关心"调用有没有抛错"
    return ret ~= nil or true
end
ST.SetUIStateOpen = SetUIStateOpen
-- 小工具
local function MakeColour(r, g, b, a)
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
    end
    return { r = r, g = g, b = b, a = a }
end
local COL_LIST_BG = MakeColour(14, 14, 20, 235)
local COL_TITLE = MakeColour(255, 226, 120, 255)
local COL_TEXT = MakeColour(215, 215, 220, 255)
local COL_OK = MakeColour(120, 225, 140, 255)
local COL_NO = MakeColour(145, 145, 152, 255)
local COL_BAD = MakeColour(235, 120, 120, 255)
local COL_WHITE = MakeColour(255, 255, 255, 255)
-- 容器面板（箱子 / 熔炉 / 商店）底板是浅灰，文字用深色才看得清
local COL_DARK = MakeColour(0, 0, 0, 255)
local COL_OK_DARK = MakeColour(24, 105, 45, 255)
local COL_BAD_DARK = MakeColour(168, 34, 34, 255)
local function WithScreen(fn)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Functions] station ui error: " .. tostring(results[2]))
        end
        return nil
    end
    return unpack(results, 2)
end
local function Exists()
    if type(ControlExists) ~= "function" then return false end
    local ok, value = MCF_Invoke(ControlExists, "", PANEL)
    if ok and value == true then return true end
    -- 附魔台 / 铁砧用自己的底图，主面板控件不存在
    if ST.kind == "ench" and type(ST.EnchPanelExists) == "function" then
        return ST.EnchPanelExists() == true
    end
    return false
end
local function DeleteOne(parent, name)
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, parent, name)
    end
end
-- 控件写入的值缓存 ------------------------------------------------------------
-- SetControlText 会重算父节点下的动态布局（API 文档：控件多时很贵），而 ST.Refresh
-- 每 15 个显示帧 + 每次交互都会全量刷 27/36 个格子。这里在低层 setter 做"值没变就
-- 不下发"：省掉的不只是引擎调用，还有 MCF_Invoke 每次分配的闭包 + 两张表。
-- 规则：只有下发成功才记缓存（控件不存在时记了 = 该刷的永远不刷）；控件重建的地方
-- 必须调 ResetSetterCache()，否则新控件（初始为空）会被旧缓存挡住。
local setterCache = {}
local function ResetSetterCache()
    for k in pairs(setterCache) do setterCache[k] = nil end
-- 耐久条账本一并作废：控件随面板重建，旧状态不能挡住首刷
    ST.durBarState = {}
end
local function CacheKey(kind, parent, name)
    return kind .. "\1" .. tostring(parent) .. "\1" .. tostring(name)
end
local function SetText(parent, name, text)
    if type(SetControlText) ~= "function" then return end
    text = tostring(text or "")
    local key = CacheKey("T", parent, name)
    if setterCache[key] == text then return end
    if MCF_Invoke(SetControlText, parent, name, text) then setterCache[key] = text end
end
local function SetColour(parent, name, colour)
    if type(SetControlColour) ~= "function" then return end
-- 颜色都是模块级常量表（COL_OK / COL_NO …），引用相等即可，不做深比较
    local key = CacheKey("C", parent, name)
    if setterCache[key] == colour then return end
    if MCF_Invoke(SetControlColour, parent, name, colour) then setterCache[key] = colour end
end
local function SetSize(parent, name, w, h)
    if type(SetControlSize) ~= "function" then return end
    local key = CacheKey("Z", parent, name)
    local value = tostring(w) .. "x" .. tostring(h)
    if setterCache[key] == value then return end
    if MCF_Invoke(SetControlSize, parent, name, { x = w, y = h, z = 0 }) then
        setterCache[key] = value
    end
end
local function SetSprite(parent, name, sprite)
    local key = CacheKey("I", parent, name)
    if setterCache[key] == sprite then return true end
    if type(SetControlSprite) == "function" then
        local ok = MCF_Invoke(SetControlSprite, name, sprite)
        if ok then
            setterCache[key] = sprite
            return true
        end
    end
    if type(SetControlSpriteByParent) == "function" then
        local ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok then setterCache[key] = sprite end
        return ok
    end
    return false
end
local function Truncate(text, limit)
    text = tostring(text or "")
    limit = limit or 78
    if #text > limit then
        local cut = limit - 1
        while cut > 0 and text:byte(cut + 1) >= 128 and text:byte(cut + 1) < 192 do cut = cut - 1 end
        return text:sub(1, cut) .. "…"
    end
    return text
end
-- ===== 耐久条（需求 2026-11-23）=====
-- 容器面板（箱子 / 末影箱 / 熔炉 / 面板下方的背包格）里的工具 / 护具显示耐久。
-- 画法与 _MCF 背包完全一致：纯色彩条 + 深灰底垫贴在图标底边内侧，
-- 红→黄→绿渐变同一套口径；条是图标控件的子控件（父 = 图标名）。
local DUR_BAR_BG_RGB = { 70, 70, 70 }
local DUR_BAR = "MCFF_DUR_BAR_"
local DUR_BARBG = "MCFF_DUR_BARBG_"
ST.durBarState = {}
local function HasControl(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, v = MCF_Invoke(ControlExists, parent, name)
    return ok and v == true
end
-- 剩余耐久比例：entry = { item=, dur=? }；nil = 满耐久 / 无耐久（不显示条）
function ST.BarFracOf(entry)
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return nil end
    if type(B.MaxDurOf) ~= "function" then return nil end
    local maxDur = tonumber(B.MaxDurOf(entry.item)) or 0
    if maxDur <= 0 then return nil end
    local curDur = tonumber(entry.dur) or maxDur
    if curDur >= maxDur then return nil end
    local frac = curDur / maxDur
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    return frac
end
-- 建一对耐久条控件（灰底先建、彩条后建 → 彩条盖在灰底上），默认隐藏。
function ST.DurBarBuild(parent, key, w, h)
    if type(AddSpriteControl) ~= "function" then return false end
    w = math.max(4, math.floor(tonumber(w) or E.ICON or 32))
    h = math.max(4, math.floor(tonumber(h) or E.ICON or 32))
    local insetX = math.max(1, math.floor(w / 16))
    local insetY = math.max(1, math.floor(h / 16))
    local barH = math.max(1, math.floor(h / 8) - 1)
    local fillName, bgName = DUR_BAR .. tostring(key), DUR_BARBG .. tostring(key)
    MCF_Invoke(AddSpriteControl, parent, bgName, "MCFP_TIP_SOLID", ANCHOR_TL,
        { x = 1, y = barH, z = 0 }, { x = insetX, y = h - barH - insetY, z = 0 }, false)
    MCF_Invoke(AddSpriteControl, parent, fillName, "MCFP_TIP_SOLID", ANCHOR_TL,
        { x = 1, y = barH, z = 0 }, { x = insetX, y = h - barH - insetY, z = 0.1 }, false)
    return HasControl(parent, fillName)
end
function ST.DurBarDelete(parent, key)
    DeleteOne(parent, DUR_BAR .. tostring(key))
    DeleteOne(parent, DUR_BARBG .. tostring(key))
end
-- 刷新一条耐久条：frac = nil 隐藏；否则写位置 / 宽度 / 渐变色并显示。
-- 账本按 key 记"上次画的状态"，同一状态不重复下发（面板 15 帧刷一次也不贵）。
function ST.DurBarUpdate(parent, key, frac, w, h)
    if type(ShowControl) ~= "function" then return false end
    local state = (frac == nil) and "hidden" or tostring(math.floor((tonumber(frac) or 0) * 1000 + 0.5))
    if ST.durBarState[key] == state then return true end
    w = math.max(4, math.floor(tonumber(w) or E.ICON or 32))
    h = math.max(4, math.floor(tonumber(h) or E.ICON or 32))
    local insetX = math.max(1, math.floor(w / 16))
    local insetY = math.max(1, math.floor(h / 16))
    local barH = math.max(1, math.floor(h / 8) - 1)
    local fullW = w - insetX * 2
    local barY = h - barH - insetY
    local fillName, bgName = DUR_BAR .. tostring(key), DUR_BARBG .. tostring(key)
    if frac == nil then
        if HasControl(parent, fillName) then MCF_Invoke(ShowControl, parent, fillName, false) end
        if HasControl(parent, bgName) then MCF_Invoke(ShowControl, parent, bgName, false) end
        ST.durBarState[key] = state
        return true
    end
    if not HasControl(parent, fillName) then return false end
    frac = tonumber(frac) or 0
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    if HasControl(parent, bgName) then
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, parent, bgName, { x = insetX, y = barY, z = 0 })
        end
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, parent, bgName, { x = fullW, y = barH, z = 0 })
        end
        if type(SetControlColour) == "function" then
            MCF_Invoke(SetControlColour, parent, bgName,
                MakeColour(DUR_BAR_BG_RGB[1], DUR_BAR_BG_RGB[2], DUR_BAR_BG_RGB[3], 255))
        end
        MCF_Invoke(ShowControl, parent, bgName, true)
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, parent, fillName, { x = insetX, y = barY, z = 0.1 })
    end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, parent, fillName,
            { x = math.max(1, math.floor(fullW * frac)), y = barH, z = 0 })
    end
    if type(SetControlColour) == "function" then
        local rr, gg
        if frac >= 0.5 then
            rr = math.floor(255 * (2 - 2 * frac) + 0.5)
            gg = 255
        else
            rr = 255
            gg = math.floor(255 * 2 * frac + 0.5)
        end
        MCF_Invoke(SetControlColour, parent, fillName, MakeColour(rr, gg, 0, 255))
    end
    MCF_Invoke(ShowControl, parent, fillName, true)
    ST.durBarState[key] = state
    return true
end
-- 导出本文件定义（后续文件经 E 解包）
E.ANCHOR_BR = ANCHOR_BR
E.ANCHOR_TL = ANCHOR_TL
E.CLOSE = CLOSE
E.COL_BAD = COL_BAD
E.COL_BAD_DARK = COL_BAD_DARK
E.COL_DARK = COL_DARK
E.COL_LIST_BG = COL_LIST_BG
E.COL_NO = COL_NO
E.COL_OK = COL_OK
E.COL_OK_DARK = COL_OK_DARK
E.COL_TEXT = COL_TEXT
E.COL_TITLE = COL_TITLE
E.COL_WHITE = COL_WHITE
E.CRAFT_BTN = CRAFT_BTN
E.DeleteOne = DeleteOne
E.Exists = Exists
E.HasControl = HasControl
E.ICON_PREFIX = ICON_PREFIX
E.INFO1 = INFO1
E.INFO2 = INFO2
E.INFO3 = INFO3
E.LIST_BG = LIST_BG
E.LOAD_FUEL = LOAD_FUEL
E.LOAD_INPUT = LOAD_INPUT
E.LangPick = LangPick
E.MakeColour = MakeColour
E.NEXT = NEXT
E.PAGE_INFO = PAGE_INFO
E.PANEL = PANEL
E.PREV = PREV
E.ROW_PREFIX = ROW_PREFIX
E.ResetSetterCache = ResetSetterCache
E.STATUS = STATUS
E.SetColour = SetColour
E.SetSize = SetSize
E.SetSprite = SetSprite
E.SetText = SetText
E.SetUIStateOpen = SetUIStateOpen
E.StT = StT
E.TAKE_OUTPUT = TAKE_OUTPUT
E.TITLE = TITLE
E.Truncate = Truncate
E.WithScreen = WithScreen
