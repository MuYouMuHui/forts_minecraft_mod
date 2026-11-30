-- 05_shoptip.lua —— 自 station.lua 拆出（原 342-541 行）
-- 共享状态经全局环境表 MCF_STATION_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_STATION_ENV
local ANCHOR_TL = E.ANCHOR_TL
local B = E.B
local DeleteOne = E.DeleteOne
local MakeColour = E.MakeColour
local ResetSetterCache = E.ResetSetterCache
local ST = E.ST
local SetColour = E.SetColour
local SetText = E.SetText
local WithScreen = E.WithScreen
-- 本文件加载早于 10_state（那里才导出 StackCount），这里放一份只读的小实现，
-- 免得 upvalue 捕获到 nil。
local function StackCount(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return 0 end
    return math.max(0, math.floor(tonumber(stack.count) or 0))
end
-- 以下为原 station.lua 原文（未改动，除标注处）
-- 面板悬停提示框（箱子 / 熔炉 / 商店 / 面板下方的玩家物品栏）：
-- · 面板是 _MCF_world 自己的控件，_MCF 那边每帧驱动的背包 tooltip 走不到这里，
-- 所以只能在这儿自己画一个；
-- · 结构照抄 _MCF 的 TipRender 三条铁律：只用左上锚点、子控件挂在底板下面、
-- 控件重建后立刻作废值缓存（ResetSetterCache）。
-- 【内容从哪来】★ 不再自己拼文案。
-- 以前这里按"标题 / 数量 / 价钱 / 简介"手搓一份，看起来像背包的提示框，
-- 但实际上缺了工具 / 护具属性行、底部操作提示，简介只给 3 行，配色也是另抄的
-- 一份常量 —— 用户看到的就是"箱子里悬停和背包里悬停显示的信息不一样"。
-- 现在整份内容（含行序 / 折行 / 配色）都由 _MCF 的 TooltipLines 生成，
-- 本文件只负责"在 _MCF_world 的控件树里把它画出来"。
-- 【作用域】整块包进 do…end：这些常量和函数只在本块内用，块结束就从主块的
-- 活动局部变量表里弹出 —— 否则主块 202 个局部变量超出 Lua 200 的编译上限，
-- 整个文件加载直接失败（"main function has more than 200 local variables"），
-- F.Stations 装不上，下游 mcf_functions_* 全部报 ST 为 nil。
do
local SHOP_TIP = "MCFF_SHOP_TIP"
local SHOP_TIP_BD = "MCFF_SHOP_TIP_BD_"
local SHOP_TIP_LINE = "MCFF_SHOP_TIP_LINE_"
-- 行数上限：与 _MCF 的 TooltipLines 默认预算一致（那里最多 16 行）。
-- 控件按需创建 / 删除，所以这里放大不会每帧多建控件。
local SHOP_TIP_MAX_LINES = 16
-- 几何 / 配色的缺省值：对端（_MCF）没就绪时的兜底，数值与
-- _MCF/scripts/player/ui/01_layout.lua 的 DEFAULTS 保持一致。
local SHOP_TIP_PAD_X = 9
local SHOP_TIP_PAD_Y = 7
local SHOP_TIP_LINE_H = 16
local SHOP_TIP_MIN_W = 128
local SHOP_TIP_MAX_W = 300
-- 屏幕尺寸缺省：引擎没有取屏幕尺寸的接口，对端探针取不到时按 1920 估
local SHOP_TIP_SCREEN_W = 1920
local SHOP_TIP_SCREEN_H = 1080
local SHOP_TIP_OFFSET_X = 16
local SHOP_TIP_OFFSET_Y = 16
-- 宽度补偿：和 _MCF 的 TIP_WIDTH_SLACK 同值。估算字宽偏小时不留这点余量，
-- "判定说放得下、实际右半边被裁掉"。
local SHOP_TIP_SLACK = 14
local SHOP_TIP_STYLE = "Normal"  -- "Fine" 对中文可能没有字形，别换
-- 底板用 MCF_GRID_TEX（8x8 纯白）拉伸出灰底再上色；配色和 _MCF 的 tooltip 保持一致
local COL_TIP_BG = MakeColour(8, 8, 10, 235)
local COL_TIP_BD = MakeColour(72, 72, 84, 255)
local COL_TIP_TEXT = MakeColour(205, 205, 210, 255)
-- 每根提示行当前用的颜色（只在变化时 SetColour）
local tipLineColour = {}
-- 内容缓存：key -> 对端返回的整份数据（false = 上次取失败，本次不再重试）。
-- 一次跨模组调用 + 一次实测探针很贵，悬停期间每帧都做不行。
local tipDataCache = {}
local function ClearTipDataCache()
    for k in pairs(tipDataCache) do tipDataCache[k] = nil end
end
ST.ClearTipDataCache = ClearTipDataCache
-- 一行的宽度：优先用 _MCF 给的 px（估算 × 实测校正比例，和背包定底板宽度同源）；
-- 没有就按字符估一个。
local function TipCharW(ch)
    local b = string.byte(ch) or 0
    if ch == " " then return 12 * 0.34 end
    if b < 128 then return 12 * 0.55 end
    return 12  -- 中文 / 俄文按一个全角宽算
end
local function TipTextW(text)
    local w = 0
    for ch in tostring(text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        w = w + TipCharW(ch)
    end
    return w
end
local function TipRowW(row)
    local px = tonumber(row.px)
    if px ~= nil and px > 0 then return px end
    return TipTextW(row.text)
end
local function TipRowColour(row)
    if row.col == nil then
        row.col = MakeColour(row.r or 255, row.g or 255, row.b or 255, row.a or 255)
    end
    return row.col
end
local function ShopTipDelete()
    if ST.tipShown ~= true then
-- 控件没建过，但内容缓存仍要作废（否则换局 / 换语言后会一直用旧文案）
        ClearTipDataCache()
        return
    end
    WithScreen(function()
        for i = 1, SHOP_TIP_MAX_LINES do
            DeleteOne(SHOP_TIP, SHOP_TIP_LINE .. tostring(i))
        end
        for i = 1, 4 do DeleteOne(SHOP_TIP, SHOP_TIP_BD .. tostring(i)) end
        DeleteOne("", SHOP_TIP)
    end)
    ST.tipShown = nil
    ST.tipKey = nil
    for k in pairs(tipLineColour) do tipLineColour[k] = nil end
    ClearTipDataCache()
    ResetSetterCache()
end
local function ShopTipCreate(rows, w, h, tx, ty, padX, padY, lineH)
    WithScreen(function()
        MCF_Invoke(AddSpriteControl, "", SHOP_TIP, "MCF_GRID_TEX", ANCHOR_TL,
            { x = w, y = h, z = 70 }, { x = tx, y = ty, z = 70 }, false)
-- 1px 描边：上 / 下 / 左 / 右（挂底板下面，坐标相对底板左上角）
        local edges = {
            { x = -1, y = -1, w = w + 2, h = 1 },
            { x = -1, y = h, w = w + 2, h = 1 },
            { x = -1, y = 0, w = 1, h = h },
            { x = w, y = 0, w = 1, h = h },
        }
        for i = 1, 4 do
            local e = edges[i]
            MCF_Invoke(AddSpriteControl, SHOP_TIP, SHOP_TIP_BD .. tostring(i), "MCF_GRID_TEX",
                ANCHOR_TL, { x = e.w, y = e.h, z = 71 }, { x = e.x, y = e.y, z = 71 }, false)
        end
-- ★ 内缩 / 行高必须用调用方算出来的那一份（和定宽高的算式同源），
-- 否则底板按一套参数算尺寸、文字按另一套摆位置，行会被挤出框底。
        local lineY = padY
        for i = 1, #rows do
            lineY = lineY + (tonumber(rows[i].gap) or 0)
            MCF_Invoke(AddTextControl, SHOP_TIP, SHOP_TIP_LINE .. tostring(i),
                tostring(rows[i].text), ANCHOR_TL,
                { x = padX + 1, y = lineY, z = 72 }, false,
                tostring(rows[i].style or SHOP_TIP_STYLE))
            lineY = lineY + lineH
        end
    end)
    if type(ControlExists) ~= "function" then return false end
    local okC, has = MCF_Invoke(ControlExists, "", SHOP_TIP)
    if okC and has == true then return true end
-- 底板没建起来：描边 / 文字行可能已经建了一半，标记成"已建"好让 ShopTipDelete 收拾干净
    ST.tipShown = true
    return false
end
local function ShopTipApply(rows, bg, border)
-- 新建过控件：值缓存全部作废后重新写一遍（否则会被旧值挡住）
    ResetSetterCache()
    SetColour("", SHOP_TIP, bg or COL_TIP_BG)
    for i = 1, 4 do SetColour(SHOP_TIP, SHOP_TIP_BD .. tostring(i), border or COL_TIP_BD) end
    for i = 1, #rows do
        local name = SHOP_TIP_LINE .. tostring(i)
        SetText(SHOP_TIP, name, tostring(rows[i].text))
        SetColour(SHOP_TIP, name, TipRowColour(rows[i]))
        tipLineColour[name] = rows[i].col
    end
    ST.tipShown = true
end
-- 鼠标指着面板上的哪一格？返回 { key, item, count, label, price, level } 或 nil。
-- 与旧实现唯一的区别：不再自己算文案，只把"这一格是什么"报出去。
-- 命中优先级：商店/箱子格 → 熔炉三格 → 玩家物品栏（背包 27 + 快捷栏 9）。
-- 词条：容器格 / 背包格里的 entry.ench 可能是等级表也可能是包串，
-- 跨模组只送包串（嵌套表过 CallScript 不稳），空 = 这件东西没有词条。
local function TipEnchPack(ench)
    if type(ench) == "string" then
        if ench ~= "" then return ench end
        return nil
    end
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        local pack = MCF_ENCH.Pack(ench)
        if type(pack) == "string" and pack ~= "" then return pack end
    end
    return nil
end
local function SlotTargetAt(mx, my)
    local kind = ST.kind
-- 附魔台 / 铁砧：容器格与按钮由 87_ench 回答；没命中就继续走下面的物品栏段
    if kind == "ench" and type(ST.EnchSlotTarget) == "function" then
        local enchTarget = ST.EnchSlotTarget(mx, my)
        if enchTarget ~= nil then return enchTarget end
    end
-- 商店 / 箱子：上排 27 格
    if kind == "shop" or kind == "chest" then
        local index = ST.ChestSlotAt(mx, my)
        if index ~= nil then
            if kind == "shop" then
                local sku = (type(ST.shopItems) == "table") and ST.shopItems[index] or nil
                if type(sku) == "table" and type(sku.item) == "string" and sku.item ~= "" then
                    return {
                        key = "shop" .. tostring(index),
                        item = sku.item,
                        count = math.max(1, math.floor(tonumber(sku.count) or 1)),
                        price = math.max(1, math.floor(tonumber(sku.price) or 1)),
                        label = tostring(sku.label or ""),
                        showHint = false,  -- 商店格不能拿起来，不显示"左键拿起"那行
                    }
                end
                return nil
            end
            local chest = ST.ChestState(false)
            local entry = (type(chest) == "table" and type(chest.slots) == "table")
                and chest.slots[index] or nil
            if type(entry) == "table" and type(entry.item) == "string"
                and StackCount(entry) > 0 then
                return { key = "chest" .. tostring(index), item = entry.item,
                    count = StackCount(entry), dur = tonumber(entry.dur),
                    ench = TipEnchPack(entry.ench) }
            end
            return nil
        end
    end
-- 熔炉：原料 / 燃料 / 产物三格
    if kind == "furnace" then
        local field = ST.FurnaceSlotAt(mx, my)
        if field ~= nil then
            local state = ST.FurnaceState(false)
            local stack = (type(state) == "table") and state[field] or nil
            if type(stack) == "table" and type(stack.item) == "string"
                and StackCount(stack) > 0 then
                return { key = "furnace-" .. tostring(field), item = stack.item,
                    count = StackCount(stack), dur = tonumber(stack.dur),
                    ench = TipEnchPack(stack.ench) }
            end
            return nil
        end
    end
-- 面板下方的玩家物品栏（箱子 / 熔炉 / 商店三张贴图都带）
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then
        local entry = B.InventorySlot(slot)
        if type(entry) == "table" and type(entry.item) == "string"
            and StackCount(entry) > 0 then
            return { key = "bag" .. tostring(slot), item = entry.item,
                count = StackCount(entry), dur = tonumber(entry.dur),
                ench = TipEnchPack(entry.ench) }
        end
        return nil
    end
    return nil
end
-- 取提示内容：唯一真源在 _MCF（背包 / JEI / 商店同一份）。
-- 对端还没就绪（加载窗口 / 没装 _MCF）时返回 nil，调用方直接不画提示框，
-- 而不是退回自己拼一份 —— 两份文案并存正是"信息不一样"的来源。
-- ★ 结果按 (kind|格|物品|数量|价钱|等级) 缓存：这是一次跨模组调用 + 一次
-- 实测探针，悬停期间每帧都做太贵。同一格同一状态只算一次。
local function SlotTipData(target, cheapKey)
    local hit = tipDataCache[cheapKey]
    if hit ~= nil then
        if hit == false then
-- 上次取失败：只在很短的时间内认这个结论。对端可能只是"这一帧还没就绪"
-- （加载窗口 / 面板刚开），永久缓存 false 会让提示框一直不出现。
            if (ST.frame or 0) < (ST.tipFailUntil or 0) then return nil end
            tipDataCache[cheapKey] = nil
        else
            return hit
        end
    end
    if type(B.TooltipRows) ~= "function" then return nil end
    local level = ST.shopLevel
    if level == nil then level = 1 end
    level = math.max(0, math.floor(tonumber(level) or 1))
    local rows = B.TooltipRows({
        item = target.item,
        count = target.count,
        label = target.label,
        showHint = target.showHint,
        needPrice = target.price,
        level = level,
-- 耐久随条目带出：容器里的工具显示真实耐久（不是满耐久）
        dur = target.dur,
-- 词条随条目带出：不传这一段，铁砧打上词条 / 附魔台附过魔的东西在提示框里
-- 就是一件"干净物品"（词条只存在数据里，界面上一个字的痕迹都没有）。
        ench = target.ench,
    })
    if type(rows) ~= "table" or type(rows.rows) ~= "table" or #rows.rows == 0 then
-- 记 false 并设一个短的重试窗口：对端真没装时不会每帧刷跨模组调用，
-- 而对端只是晚一步就绪时，25 帧（约 1 秒）后会自动重试。
        tipDataCache[cheapKey] = false
        ST.tipFailUntil = (ST.frame or 0) + 25
        return nil
    end
    tipDataCache[cheapKey] = rows
    return rows
end
-- 画 / 更新 / 收起提示框；每帧调（只在鼠标换格 / 内容变化时才真正重建）
local function SlotTipFrame()
    if ST.visible ~= true
        or (ST.kind ~= "shop" and ST.kind ~= "chest" and ST.kind ~= "furnace"
            and ST.kind ~= "ench") then
        ShopTipDelete()
        return
    end
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local okPos, pos = MCF_Invoke(GetMousePos)
        if okPos and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    local target = nil
    if mx ~= nil then target = SlotTargetAt(mx, my) end
    if target == nil then
        ShopTipDelete()
        return
    end
-- 内容缓存键：只要这几项不变，提示框内容就一定不变（其余都是静态配置）
    local cheapKey = tostring(ST.kind or "") .. "|" .. target.key
        .. "|" .. tostring(target.item) .. "|" .. tostring(math.floor(tonumber(target.count) or 0))
        .. "|" .. tostring(target.price or 0) .. "|" .. tostring(ST.shopLevel or 0)
        .. "|" .. tostring(math.floor(tonumber(target.dur) or 0))
        .. "|" .. tostring(target.ench or "")
    local data = SlotTipData(target, cheapKey)
    if data == nil then
        ShopTipDelete()
        return
    end
    local rows = data.rows
-- 几何 / 配色全部取对端那一份（与背包逐像素一致）
    local padX = tonumber(data.padX) or SHOP_TIP_PAD_X
    local padY = tonumber(data.padY) or SHOP_TIP_PAD_Y
    local lineH = tonumber(data.lineHeight) or SHOP_TIP_LINE_H
    local minW = tonumber(data.minWidth) or SHOP_TIP_MIN_W
    local maxW = tonumber(data.maxWidth) or SHOP_TIP_MAX_W
    local offX = tonumber(data.offsetX) or SHOP_TIP_OFFSET_X
    local offY = tonumber(data.offsetY) or SHOP_TIP_OFFSET_Y
    local screenW = tonumber(data.screenW) or SHOP_TIP_SCREEN_W
    local screenH = tonumber(data.screenH) or SHOP_TIP_SCREEN_H
-- 先算尺寸：位置（含右边界翻转）每帧都要重算，不能只在换格时算一次
    local contentW, gapTotal = 0, 0
    for i = 1, #rows do
        local px = TipRowW(rows[i])
        if px > contentW then contentW = px end
        gapTotal = gapTotal + (tonumber(rows[i].gap) or 0)
    end
    -- 与 _MCF 的 TipPanelSize 同一个算式（+2 是给 1px 描边留的内空）
    local w = math.floor(contentW + 2 * padX + 2)
    if w < minW then w = minW end
    if maxW > screenW - 2 then maxW = screenW - 2 end
    if maxW < 1 then maxW = 1 end
    if minW > maxW then minW = maxW end
    if w > maxW then w = maxW end
    local contentH = #rows * lineH + gapTotal
    local h = math.floor(contentH + 2 * padY + 2)
-- 定位：和 _MCF 的 PlaceTipRect 同一套判定 —— 右下默认，右边放不下翻左边，
-- 上下都做屏幕钳制。方向只改坐标，锚点恒为左上角。
    local tx = mx + offX
    if data.rightAnchor ~= false then
        local rightNeed = mx + offX + w + SHOP_TIP_SLACK
        if rightNeed > screenW and (mx - offX - w) >= 0 then
            tx = mx - offX - w
        end
    end
    if tx < 0 then tx = 0 end
    if tx + w > screenW then tx = math.max(0, screenW - w) end
    local ty = my + offY
    if ty + h > screenH then ty = my - offY - h end
    if ty < 0 then ty = 0 end
    if ty + h > screenH then ty = math.max(0, screenH - h) end
    tx, ty = math.floor(tx + 0.5), math.floor(ty + 0.5)
-- 重建判定直接复用内容缓存键（内容相同 -> 控件可以只挪位置）
    local key = cheapKey
    if ST.tipShown == true and ST.tipKey == key then
-- 同一格同一状态：只挪位置，不重建控件（每帧搬一个控件，不是十几个）
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, "", SHOP_TIP, { x = tx, y = ty, z = 70 })
        end
        return
    end
-- 上次没建起来（面板正在换 / 引擎清过控件）：隔 60 帧再试，别每帧建了又删
    if ST.tipRetry ~= nil and (ST.frame or 0) < ST.tipRetry then return end
    ShopTipDelete()
    if not ShopTipCreate(rows, w, h, tx, ty, padX, padY, lineH) then
-- 失败时把可能建了一半的描边 / 文字行清掉，否则会留在屏幕上；隔 60 帧再试
        ShopTipDelete()
        ST.tipRetry = (ST.frame or 0) + 60
        return
    end
    local bg, border = nil, nil
    if type(data.bg) == "table" then
        bg = MakeColour(data.bg[1], data.bg[2], data.bg[3], data.bg[4])
    end
    if type(data.border) == "table" then
        border = MakeColour(data.border[1], data.border[2], data.border[3], data.border[4])
    end
    ShopTipApply(rows, bg, border)
    ST.tipKey = key
    ST.tipRetry = nil
end
ST.SlotTipFrame = SlotTipFrame  -- 供块外每帧驱动（ST.OnFrame 里）
ST.SlotTipDelete = ShopTipDelete  -- 供块外拆面板时清提示框（ST.DestroyAll 里）
-- 旧名字保留：商店提示就是这个提示框的子集，外部老调用点不用改
ST.ShopTipFrame = SlotTipFrame
ST.ShopTipDelete = ShopTipDelete
end  -- ShopTip 作用域结束：常量 / 函数不再占用主块局部变量
-- 面板悬停白框（箱子 / 熔炉 / 商店 / 面板下方的玩家物品栏）：
-- 观感与 _MCF 背包的 ShowHoverRect 完全同款 —— MCFP_HOVER_<scale> 白框、
-- 根级单控件、缺失才重建、命中时每帧 SetControlSize + SetControlRelativePos
-- 自愈对齐；未命中（鼠标在面板外 / 空白处）就删掉，不留残框。
-- ★ 按"位置"命中而不是按"格里有物品"：空槽也要亮（和背包一致），所以不能
-- 直接复用 SlotTargetAt（那边空格返回 nil），这里按同样的优先级用矩形函数
-- 重新命中：站台格（商店/箱子 27 格 → 熔炉三格）→ 物品栏 36 格。
do
local ST_HOVER = "MCFF_STATION_HOVER"
local ST_HOVER_Z = 4  -- 站台图标 z=2 / 数量 z=3 之上；提示框(70)之下
local ST_HOVER_SPRITES = { "MCFP_HOVER_2", "MCFP_HOVER_BORDER", "MCF_GRID_TEX" }
-- ★ 必须延迟取：FURNACE_SLOTS 由 20_panel.lua 导出，而本文件（05）先加载，
-- 加载期读到的是 nil，熔炉悬停框会每次索引 nil 直接抛错。
local function HoverFurnaceSlots()
    return E.FURNACE_SLOTS or {}
end
local HOVER_ICON = E.ICON
local HOVER_X = E.X
local HOVER_Y = E.Y
local function SlotHoverDelete()
    WithScreen(function()
        DeleteOne("", ST_HOVER)
    end)
end
-- 鼠标指着哪一格？返回 (x, y, w, h) 屏幕像素矩形，或 nil。
local function SlotHoverRectAt(mx, my)
    local kind = ST.kind
-- 附魔台 / 铁砧：容器格 + 物品栏都由 87_ench 一次算完（空格也要亮）
    if kind == "ench" and type(ST.EnchHoverRect) == "function" then
        return ST.EnchHoverRect(mx, my)
    end
    if kind == "shop" or kind == "chest" then
        local index = ST.ChestSlotAt(mx, my)
        if index ~= nil then return ST.ChestSlotRect(index) end
    elseif kind == "furnace" then
        local field = ST.FurnaceSlotAt(mx, my)
        if field ~= nil then
            local fpos = HoverFurnaceSlots()[field]
            if fpos == nil then return nil end
            local x = HOVER_X + fpos.x * 2
            local y = HOVER_Y + fpos.y * 2
-- 产物格的命中矩形带 +8/+8 偏移（30_inventory.FurnaceSlotAt 同款），框必须对齐它
            if field == "output" then
                x = x + 8
                y = y + 8
            end
            return x, y, HOVER_ICON, HOVER_ICON
        end
    end
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then
        return ST.InvSlotRect(slot)
    end
    return nil
end
local function SlotHoverFrame()
    if ST.visible ~= true
        or (ST.kind ~= "shop" and ST.kind ~= "chest" and ST.kind ~= "furnace"
            and ST.kind ~= "ench") then
        SlotHoverDelete()
        return
    end
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local okPos, pos = MCF_Invoke(GetMousePos)
        if okPos and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    local hx, hy, hw, hh = nil, nil, nil, nil
    if mx ~= nil then
        hx, hy, hw, hh = SlotHoverRectAt(mx, my)
    end
    if hx == nil then
        SlotHoverDelete()
        return
    end
    WithScreen(function()
        if type(ControlExists) == "function" then
            local okHas, has = MCF_Invoke(ControlExists, "", ST_HOVER)
            if not okHas or has ~= true then
-- 三级兜底建框（贴图没注册就换下一个；半成品删干净再试）
                for i = 1, #ST_HOVER_SPRITES do
                    MCF_Invoke(AddSpriteControl, "", ST_HOVER, ST_HOVER_SPRITES[i],
                        ANCHOR_TL, { x = hw, y = hh, z = 0 },
                        { x = hx, y = hy, z = ST_HOVER_Z }, false)
                    local okC, created = MCF_Invoke(ControlExists, "", ST_HOVER)
                    if okC and created == true then break end
                    DeleteOne("", ST_HOVER)
                end
            end
            local okF, alive = MCF_Invoke(ControlExists, "", ST_HOVER)
            if not okF or alive ~= true then return end
        end
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, "", ST_HOVER, { x = hw, y = hh, z = 0 })
        end
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, "", ST_HOVER, { x = hx, y = hy, z = ST_HOVER_Z })
        end
    end)
end
ST.SlotHoverFrame = SlotHoverFrame  -- 供块外每帧驱动（ST.OnFrame 里）
ST.SlotHoverDelete = SlotHoverDelete  -- 供块外拆面板时清框（ST.Destroy 里）
end  -- 悬停白框作用域结束
