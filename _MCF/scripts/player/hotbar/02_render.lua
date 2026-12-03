-- render：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.hotbar -- 本机模块上下文
function __MCF_SCOPE.Hotbar.HitTest(mx, my, quiet)
    return __MCF_SCOPE.WithScreen(function()
        if not __MCF_SCOPE.Hotbar.IsVisible() then return nil end
-- 鼠标坐标也要在屏幕坐标系里取：外面传进来的可能是世界坐标
        if mx == nil or my == nil then mx, my = __MCF_SCOPE.MousePos() end
        if mx == nil then return nil end
-- 点到文字/右侧整块提示区就切模式（都放大命中范围，点偏一点也算）。
-- 取不到文字矩形时退回锚点矩形，保证老引擎上还能点。
        local mxx, myy, mw, mh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.MODE_TEXT, __MCF_SCOPE.MODE_ROOT)
        if mxx == nil then mxx, myy, mw, mh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.MODE_TEXT, "") end
        local mrx, mry, mrw, mrh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.MODE_ROOT)
        local rx, ry, rw, rh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ROOT)
        local hit, src = nil, nil
        if mxx ~= nil and __MCF_SCOPE.RectContains(mxx, myy, mw, mh, mx, my, 10) then
            hit, src = "mode", "text"
        elseif mrx ~= nil and __MCF_SCOPE.RectContains(mrx, mry, mrw, mrh, mx, my, 10) then
            hit, src = "mode", "modebox"
        end
-- 格子命中的优先级：
-- ① 自己按"屏幕尺寸 + 居中贴底公式"算出来的矩形（和引擎布局脚本同一套
-- 公式，探测控件拿到的屏幕尺寸是锚点定位，最可靠）；
-- ② 每格图标的绝对矩形（图标画在哪就是哪格）；
-- ③ 根控件矩形（布局脚本定位，个别情况会给出摆好之前的旧坐标）。
        local cmx, cmy, cmw, cmh, cbx, cby, cbw, cbh = __MCF_SCOPE.ComputedRects()
        local icons = nil
        if hit == nil and cmx ~= nil then
            if __MCF_SCOPE.RectContains(cmx, cmy, cmw, cmh, mx, my, 10) then
                hit, src = "mode", "comp"
            else
                hit = __MCF_SCOPE.SlotInRect(cbx, cby, cbw, cbh, mx, my, __MCF_SCOPE.HIT_PAD)
                if hit ~= nil then src = "comp" end
            end
        end
        if hit == nil then
            icons = __MCF_SCOPE.IconRects()
            if icons ~= nil then
                hit = __MCF_SCOPE.IconHit(icons, mx, my)
                if hit ~= nil then src = "icon" end
            end
        end
        if hit == nil and rx ~= nil then
            hit = __MCF_SCOPE.SlotInRect(rx, ry, rw, rh, mx, my, __MCF_SCOPE.HIT_PAD)
            if hit ~= nil then src = "bar" end
        end
        if quiet ~= true then
            local extra = "src=" .. tostring(src)
            if cbx ~= nil then
                extra = extra .. " comp=" .. __MCF_SCOPE.RectText(cbx, cby, cbw, cbh)
            end
            if icons ~= nil and icons[1] ~= nil then
                extra = extra .. " icon1=" .. __MCF_SCOPE.RectText(icons[1].x, icons[1].y, icons[1].w, icons[1].h)
            elseif rx ~= nil then
                extra = extra .. " bar=" .. __MCF_SCOPE.RectText(rx, ry, rw, rh)
            end
            if hit == nil then
                __MCF_SCOPE.HotbarLogMiss(mx, my, __MCF_SCOPE.RectText(rx, ry, rw, rh), __MCF_SCOPE.RectText(mxx, myy, mw, mh), extra)
            else
                __MCF_SCOPE.HotbarLogHit(mx, my, hit, extra)
            end
        end
        return hit
    end)
end
-- 悬停高亮：鼠标指向哪一格就把半透明遮罩移过去（visual 反馈 + 提示可点范围）。
-- 每 2 个显示帧算一次就够跟手；quiet 模式不写诊断日志，免得把 8 条配额刷满。
function __MCF_SCOPE.UpdateHover()
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.Hotbar.hoverReady then return end
    local hit = __MCF_SCOPE.Hotbar.HitTest(nil, nil, true)
    local slot = nil
    if type(hit) == "number" then slot = hit end
    if slot == __MCF_SCOPE.Hotbar.hoverSlot then return end
    __MCF_SCOPE.Hotbar.hoverSlot = slot
    __MCF_SCOPE.WithScreen(function()
        if slot == nil then
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER, false)
            end
            return true
        end
        local g = __MCF_SCOPE.Geometry()
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER,
                { x = __MCF_SCOPE.SlotX(slot, g), y = g.slotInset, z = __MCF_SCOPE.Hotbar.settings.iconZ + 0.5 })
        end
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER, true)
        end
        return true
    end)
end
__MCF_SCOPE.Hotbar.UpdateHover = __MCF_SCOPE.UpdateHover
-- 滚轮：select 模式循环切格；zoom 模式交还给镜头缩放。
-- 模式只由 V 键（或点右边文字）切换，不再看 Ctrl。
function __MCF_SCOPE.Hotbar.HandleWheel(wheelDown, ctrlDown)
    if not __MCF_SCOPE.Hotbar.IsVisible() then return false end
    if __MCF_SCOPE.ModeName() ~= "select" then return false end
    local slots = __MCF_SCOPE.Hotbar.settings.slots
    local step = 1
    if wheelDown ~= true then step = -1 end
    local n = __MCF_SCOPE.SelectedFor(__MCF_SCOPE.Hotbar.actor) + step
    if n < 1 then n = slots elseif n > slots then n = 1 end
    __MCF_SCOPE.Hotbar.Select(n)
    return true
end
-- 当前选中格对应的背包槽号（放置方块时扣物品用）；没有选中/越界返回 nil
function __MCF_SCOPE.Hotbar.SelectedBagSlot(actor)
    if actor == nil then actor = __MCF_SCOPE.Hotbar.actor end
    if actor == nil then return nil end
    return __MCF_SCOPE.SlotIndexFor(__MCF_SCOPE.SelectedFor(actor))
end
-- 记录当前选中格的物品名（右键放置 / HUD 用）。
function __MCF_SCOPE.Hotbar.SyncHeldBlock()
    local actor = __MCF_SCOPE.Hotbar.actor
    if actor == nil then return false end
    local index = __MCF_SCOPE.SelectedFor(actor)
    local slot = __MCF_SCOPE.SlotIndexFor(index)
    local name = ""
    if slot ~= nil and type(__MCF_SCOPE.P.Slot) == "function" then
        local ok, entry = MCF_Invoke(__MCF_SCOPE.P.Slot, actor, slot)
        if ok and type(entry) == "table" and type(entry.item) == "string" then
            name = entry.item
        end
    end
    __MCF_SCOPE.Hotbar.heldBlock = name
    return true
end
function __MCF_SCOPE.Hotbar.Destroy()
    __MCF_SCOPE.WithScreen(function()
        local slots = tonumber(__MCF_SCOPE.Hotbar.settings.slots) or 9
        for i = 1, slots do
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ICON_PREFIX .. i, __MCF_SCOPE.COUNT_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.COUNT_PREFIX .. i)
-- 耐久条（彩条 + 灰底）跟着图标删，再按根节点兜一遍底，防止引擎换父挂载留孤儿。
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ICON_PREFIX .. i, __MCF_SCOPE.BAR_PREFIX .. i)
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ICON_PREFIX .. i, __MCF_SCOPE.BAR_BG_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BAR_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BAR_BG_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ICON_PREFIX .. i)
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.BTN_PREFIX .. i)
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BTN_PREFIX .. i)
        end
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.SELECT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.SELECT)
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.MODE_TEXT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.MODE_TEXT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.MODE_ROOT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BTN_MODE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.PROBE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ROOT)
    end)
    __MCF_SCOPE.Hotbar.built = false
    __MCF_SCOPE.Hotbar.buttonsReady = false
    __MCF_SCOPE.Hotbar.actor = nil
    __MCF_SCOPE.Hotbar.actorId = nil
    __MCF_SCOPE.Hotbar.hoverReady = false
    __MCF_SCOPE.Hotbar.hoverSlot = nil
    __MCF_SCOPE.Hotbar.lastSprites = {}
    __MCF_SCOPE.Hotbar.lastTexts = {}
    __MCF_SCOPE.Hotbar.lastBars = {}
    __MCF_SCOPE.Hotbar.lastGlints = {}
    __MCF_SCOPE.Hotbar.glintClock = 0
    __MCF_SCOPE.Hotbar.glintCounter = 0
    return true
end
function __MCF_SCOPE.Hotbar.Build(actor)
    local s = __MCF_SCOPE.Hotbar.settings
-- 面板开着也允许建：工具栏与背包/工作台/熔炉/箱子同时显示。
    if s.enabled == false or not __MCF_SCOPE.IsAlive(actor) then
        __MCF_SCOPE.Hotbar.Destroy()
        return false
    end
    __MCF_SCOPE.Hotbar.Destroy()
    __MCF_SCOPE.missLogs, __MCF_SCOPE.hitLogs = 0, 0  -- 每次重建给诊断日志重新留 8 条配额
    local ok = __MCF_SCOPE.WithScreen(function()  -- 处理快捷栏中的回调逻辑 ok为调用成功标记
        if type(AddSpriteControl) ~= "function" then return false end
        local g = __MCF_SCOPE.Geometry()
-- 根控件：先用 top_left 建出来（尺寸先按算好的宽高）。
-- 位置不自己算，交给引擎的布局脚本（见下面 ApplyLayout）。
        local bgOk = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, s.backgroundSprite,
            __MCF_SCOPE.ANCHOR_TL, { x = g.width, y = g.height, z = 0 },
            { x = 0, y = 0, z = 0 }, false)
        if not bgOk or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) then
            MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, s.emptySprite,
                __MCF_SCOPE.ANCHOR_TL, { x = g.width, y = g.height, z = 0 },
                { x = 0, y = 0, z = 0 }, false)
        end
        if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) then return false end
-- 屏幕尺寸探针（1x1 透明，贴右下角）：给命中测试算"居中贴底"矩形兜底。
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.PROBE)
        MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.PROBE, s.emptySprite, __MCF_SCOPE.ANCHOR_BR,
            { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
-- 位置/宽度交给引擎布局脚本：
-- 有配置 x/y -> 用固定像素；
-- 没有 -> ScreenW/W 水平居中、ScreenH-H 贴底（减去 bottomMargin）。
-- 引擎在真实分辨率下求值，窗口变化会自动重算。
        local xScript, yScript
        if s.x ~= nil then
            xScript = string.format("%.1f", s.x)
        else
            xScript = "(ScreenW-W)/2"
        end
        if s.y ~= nil then
            yScript = string.format("%.1f", s.y)
        else
            yScript = string.format("ScreenH-H-%.1f", s.bottomMargin)
        end
        __MCF_SCOPE.ApplyLayout(__MCF_SCOPE.ROOT, xScript, yScript, nil)
-- 滚轮模式提示牌：工具栏正右方（同一套布局脚本，跟着分辨率走）
        local modeW, modeH = __MCF_SCOPE.MODE_WIDTH * g.scale, g.height
        local modeXScript
        if s.x ~= nil then
            modeXScript = string.format("%.1f", s.x + g.width + __MCF_SCOPE.MODE_GAP)
        else
            modeXScript = string.format("(ScreenW-%d)/2+%d", g.width, g.width + __MCF_SCOPE.MODE_GAP)
        end
        local modeYScript
        if s.y ~= nil then
            modeYScript = string.format("%.1f", s.y)
        else
            modeYScript = string.format("ScreenH-H-%.1f", s.bottomMargin)
        end
        MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.MODE_ROOT, s.emptySprite,
            __MCF_SCOPE.ANCHOR_TL, { x = modeW, y = modeH, z = 0 },
            { x = 0, y = 0, z = 0 }, false)
        if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.MODE_ROOT) then
            MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.MODE_ROOT, "",
                __MCF_SCOPE.ANCHOR_TL, { x = modeW, y = modeH, z = 0 },
                { x = 0, y = 0, z = 0 }, false)
        end
        if __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.MODE_ROOT) then
            __MCF_SCOPE.ApplyLayout(__MCF_SCOPE.MODE_ROOT, modeXScript, modeYScript, nil)
-- 锚点只用来挂文字和接收点击，不画背景；文字用 left_center 锚在锚点原点
-- 右移 40、下移 21 的位置（改对齐方式只需改这一行）。
            if type(AddTextControl) == "function" then
                MCF_Invoke(AddTextControl, __MCF_SCOPE.MODE_ROOT, __MCF_SCOPE.MODE_TEXT, __MCF_SCOPE.ModeLabel(),
                    __MCF_SCOPE.ANCHORS.left_center, { x = 30, y = 26, z = s.modeZ }, false, s.countStyle)
            end
        end
-- 提示牌整块做成透明按钮：点它就切换"滚轮=缩放 / 滚轮=选格"（和 V 键等价）。
-- 按钮跟提示牌用同一套布局脚本，窗口缩放/换分辨率都不会错位。
        if type(AddButtonControl) == "function" then
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.BTN_MODE)
            __MCF_SCOPE.Hotbar.buttonsReady = false
            MCF_Invoke(AddButtonControl, "", __MCF_SCOPE.BTN_MODE, s.emptySprite,
                __MCF_SCOPE.ANCHOR_TL, { x = modeW, y = modeH, z = 20 },
                { x = 0, y = 0, z = 0 }, __MCF_SCOPE.BUTTON_STYLE)
            if __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.BTN_MODE) then
                __MCF_SCOPE.ApplyLayout(__MCF_SCOPE.BTN_MODE, modeXScript, modeYScript, nil)
                if type(SetButtonCallback) == "function" then
                    MCF_Invoke(SetButtonCallback, "", __MCF_SCOPE.BTN_MODE, __MCF_SCOPE.BTN_MODE_ID)
                end
                __MCF_SCOPE.Hotbar.buttonsReady = true
            end
        end
-- 选中框（根的子控件）
        local sx, sy = __MCF_SCOPE.SelectionPos(1, g)
        MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.SELECT, s.selectionSprite,
            __MCF_SCOPE.ANCHORS.top_left, { x = g.selectionW, y = g.selectionH, z = 0 },
            { x = sx, y = sy, z = s.selectionZ }, false)
-- 物品图标 + 数量文字
        local countAnchor = __MCF_SCOPE.ToAnchor(s.countAnchor, __MCF_SCOPE.ANCHORS.bottom_right)
        for i = 1, s.slots do
            local iconX = __MCF_SCOPE.IconX(i, g)
            local iconY = __MCF_SCOPE.IconY(g)
            local iconName = __MCF_SCOPE.ICON_PREFIX .. i
            local iconOk = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, iconName, s.emptySprite,
                __MCF_SCOPE.ANCHORS.top_left, { x = g.iconSize, y = g.iconSize, z = 0 },
                { x = iconX, y = iconY, z = s.iconZ }, false)
            if not iconOk or not __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, iconName) then
                MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, iconName, "",
                    __MCF_SCOPE.ANCHORS.top_left, { x = g.iconSize, y = g.iconSize, z = 0 },
                    { x = iconX, y = iconY, z = s.iconZ }, false)
            end
            if __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, iconName) and type(AddTextControl) == "function" then
                local textX = g.iconSize - s.countOffsetX
                local textY = g.iconSize - s.countOffsetY
                local textOk = MCF_Invoke(AddTextControl, iconName, __MCF_SCOPE.COUNT_PREFIX .. i, "",
                    countAnchor, { x = textX, y = textY, z = s.countZ },
                    false, s.countStyle)
                if not textOk then
                    MCF_Invoke(AddTextControl, iconName, __MCF_SCOPE.COUNT_PREFIX .. i, "",
                        countAnchor, { x = textX, y = textY, z = s.countZ },
                        false, "Fine")
                end
            end
-- 每格一对耐久条控件（彩条 + 灰底垫条，MC 风格画在图标底边内侧）：
-- 建控件统一走共享的 UI.DurBarBuild（背包格 / 护具槽同一套），默认隐藏；
-- 位置 / 尺寸 / 颜色由 Refresh 的 UI.DurBarUpdate 统一写。
-- ★ 条是图标的子控件，必须用 top_left 锚点 + "底边内侧"偏移来摆：
--   子控件坐标从父控件左上角起算，bottom_left + 零偏移会把条钉到图标左上角
--   （画到图标上方去），这就是之前"耐久条位置不对"的根因。
            if type(__MCF_SCOPE.UI.DurBarBuild) == "function" then
                __MCF_SCOPE.UI.DurBarBuild(iconName, __MCF_SCOPE.BAR_PREFIX .. i,
                    __MCF_SCOPE.BAR_BG_PREFIX .. i, g.iconSize, g.iconSize)
            end
        end
-- 每格一个透明按钮：点击走引擎的 OnControlActivated，和背包/工作台的按钮同一条路。
-- 放在 HUD 根（"")而不是 ROOT 里：根级控件的点击派发最可靠；
-- 位置用和工具栏同一套布局脚本算，窗口缩放/换分辨率都不会错位。
-- 尺寸取"整格宽 × 整栏高"，点偏一点也能中；按钮透明，不影响图标显示。
        if type(AddButtonControl) == "function" then
            for i = 1, s.slots do
                local btnName = __MCF_SCOPE.BTN_PREFIX .. i
                local off = (i - 1) * g.pitch
                local btnX, btnY
                if s.x ~= nil then
                    btnX = string.format("%.1f", s.x + off)
                else
                    btnX = string.format("(ScreenW-%d)/2+%d", g.width, off)
                end
                if s.y ~= nil then
                    btnY = string.format("%.1f", s.y)
                else
                    btnY = string.format("ScreenH-H-%.1f", s.bottomMargin)
                end
                MCF_Invoke(AddButtonControl, "", btnName, s.emptySprite,
                    __MCF_SCOPE.ANCHOR_TL, { x = g.pitch, y = g.height, z = 20 },
                    { x = 0, y = 0, z = 0 }, __MCF_SCOPE.BUTTON_STYLE)
                if __MCF_SCOPE.ExistsControl("", btnName) then
                    __MCF_SCOPE.ApplyLayout(btnName, btnX, btnY, nil)
                    if type(SetButtonCallback) == "function" then
                        MCF_Invoke(SetButtonCallback, "", btnName, i)
                    end
                    __MCF_SCOPE.Hotbar.buttonsReady = true
                end
            end
        end
-- 悬停遮罩（在图标之上、数量文字之下）：半透明白，鼠标指到哪格就亮哪格。
-- 用 8x8 纯白贴图染色；染色失败宁可没有遮罩，也不能留一块不透明白板盖住图标。
        __MCF_SCOPE.Hotbar.hoverReady = false
        __MCF_SCOPE.Hotbar.hoverSlot = nil
        local hoverOk = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER, "MCFP_TIP_SOLID",
            __MCF_SCOPE.ANCHORS.top_left, { x = 18 * g.scale, y = 18 * g.scale, z = s.iconZ + 0.5 },
            { x = __MCF_SCOPE.SlotX(1, g), y = g.slotInset, z = s.iconZ + 0.5 }, false)
        if hoverOk and __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER) then
            local coloured = false
            if type(SetControlColour) == "function" then
                local col = nil
                if type(Colour) == "function" then
                    local okCol, c = MCF_Invoke(Colour, 255, 255, 255, __MCF_SCOPE.HOVER_ALPHA)
                    if okCol then col = c end
                end
                if col == nil then col = { r = 1, g = 1, b = 1, a = __MCF_SCOPE.HOVER_ALPHA / 255 } end
                coloured = MCF_Invoke(SetControlColour, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER, col) == true
            end
            if coloured then
                __MCF_SCOPE.Hotbar.hoverReady = true
                if type(ShowControl) == "function" then
                    MCF_Invoke(ShowControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER, false)
                end
            else
                __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.HOVER)
            end
        end
        return true
    end)
    if not ok or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) then
        __MCF_SCOPE.SubLog("hotbar: build failed (root control missing)")
        __MCF_SCOPE.Hotbar.Destroy()
        return false
    end
    __MCF_SCOPE.Hotbar.built = true
    __MCF_SCOPE.Hotbar.actor = actor
    __MCF_SCOPE.Hotbar.actorId = actor.id
    __MCF_SCOPE.Hotbar.mode = __MCF_SCOPE.Hotbar.mode or __MCF_SCOPE.Hotbar.settings.wheelMode
    __MCF_SCOPE.Hotbar.lastSprites = {}
    __MCF_SCOPE.Hotbar.lastTexts = {}
    __MCF_SCOPE.Hotbar.lastBars = {}
    __MCF_SCOPE.Hotbar.MoveSelection(actor)
    __MCF_SCOPE.Hotbar.Refresh(actor, true)
    __MCF_SCOPE.Hotbar.SyncHeldBlock()
    __MCF_SCOPE.Hotbar.RefreshModeBadge()
-- 一次性记录关键矩形：下次"点哪格都差一格"时能直接从日志算出偏移
    do
        local rx, ry, rw, rh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ROOT)
        local x1, y1, w1, h1 = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ICON_PREFIX .. "1", __MCF_SCOPE.ROOT)
        local x2, y2, w2, h2 = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ICON_PREFIX .. "2", __MCF_SCOPE.ROOT)
        local xn, yn, wn, hn = __MCF_SCOPE.ControlRect(__MCF_SCOPE.ICON_PREFIX .. tostring(__MCF_SCOPE.Hotbar.settings.slots), __MCF_SCOPE.ROOT)
        local mrx, mry, mrw, mrh = __MCF_SCOPE.ControlRect(__MCF_SCOPE.MODE_ROOT)
        local sw, sh = __MCF_SCOPE.ScreenSize()
        local cbx, cby, cbw, cbh = __MCF_SCOPE.ComputedRects()
        __MCF_SCOPE.SubLogFile(string.format(
            "hotbar: rects screen=%s bar=%s icon1=%s icon2=%s iconN=%s mode=%s comp=%s",
            string.format("%.0fx%.0f", sw or -1, sh or -1),
            __MCF_SCOPE.RectText(rx, ry, rw, rh),
            __MCF_SCOPE.RectText(x1, y1, w1, h1),
            __MCF_SCOPE.RectText(x2, y2, w2, h2),
            __MCF_SCOPE.RectText(xn, yn, wn, hn),
            __MCF_SCOPE.RectText(mrx, mry, mrw, mrh),
            __MCF_SCOPE.RectText(cbx, cby, cbw, cbh)))
    end
    __MCF_SCOPE.SubLogFile("hotbar: built (engine layout)")  -- 每次开关面板都重建：降为仅文件
    __MCF_SCOPE.SubLogFile(string.format("hotbar: buttons ready=%s mode=%s",
        tostring(__MCF_SCOPE.Hotbar.buttonsReady), tostring(__MCF_SCOPE.ModeName())))
    return true
end
-- 弩的动态 icon（原版行为：蓄力中显示 pulling_0/1/2，装填好的弩显示带箭图）。
-- 返回 sprite 名；nil = 用默认的 blockIcon（MCF_ICON_CROSSBOW）。
-- ★ 判断逻辑已经搬到 ui/02_controls.lua 的 ItemIconFor（经共享 UI 表暴露为
--   __MCF_SCOPE.UI.ItemIconFor）：背包格 / 2x2 合成格 / JEI 跟这里必须同一套规则，
--   否则同一把弩在背包里是空弦、在工具栏上是带箭（"背包与工具栏显示不一致"）。
--   这里只保留"动态图 = 非静态图"的旧契约：和静态图一样就返回 nil，
--   调用方继续走原来的 blockIcon 分支，不额外改控件。
function __MCF_SCOPE.Hotbar.CrossbowIcon(actor, slot, selected)
    if type(actor) ~= "table" then return nil end
-- ★ 解析口住在背包作用域（MCFModules.inventory_ui），快捷栏是另一个作用域
--   （MCFModules.hotbar），直接写 __MCF_SCOPE.ItemIconFor 永远是 nil —— 那就是
--   v0.8.3 之后"工具栏上弩的装填状态不显示"的根因。两边共享的只有 UI 表，
--   所以经 UI.ItemIconFor 调用；万一老版本还没挂上，就退回静态图不报错。
    local UI = __MCF_SCOPE.UI
    local resolver = (type(UI) == "table") and UI.ItemIconFor or __MCF_SCOPE.ItemIconFor
    if type(resolver) ~= "function" then return nil end
    local plain = (type(UI) == "table" and UI.itemSprites or {})["crossbow"]
-- 物品还没同步完（itemSprites 里没有 crossbow）时无从比较，保持旧行为走默认图
    if type(plain) ~= "string" then return nil end
    local sprite = resolver(actor, "crossbow", slot, selected)
    if type(sprite) == "string" and sprite ~= plain then return sprite end
    return nil
end
-- 耐久条更新（MC 风格红黄绿渐变 + 灰底垫条）：frac = nil 隐藏；宽度按剩余
-- 比例、颜色随之变化（1 = 绿、0.5 = 黄、0 = 红）。
-- 绘制逻辑在共享的 UI.DurBarUpdate（背包格 / 护具槽 / 快捷栏同一份实现），
-- 这里只做作用域适配：控件挂在图标控件下、几何按图标尺寸传过去。
function __MCF_SCOPE.Hotbar.UpdateDurBar(iconName, barName, bgName, frac, g)
    if type(__MCF_SCOPE.UI.DurBarUpdate) ~= "function" then return false end
    return __MCF_SCOPE.UI.DurBarUpdate(iconName, barName, bgName, frac,
        { w = g.iconSize, h = g.iconSize })
end
function __MCF_SCOPE.Hotbar.Refresh(actor, force)
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) then return false end
-- 背包 / 工作台 / 熔炉 / 箱子开着时工具栏照样保留：
-- 以前这里带 `or __MCF_SCOPE.UI.visible`，一开面板就把整条工具栏拆掉，
-- 面板一关再重建，开合一次要建/删上百个控件。现在只有人物不在了才拆。
    if not __MCF_SCOPE.IsAlive(actor) then
        __MCF_SCOPE.Hotbar.Destroy()
        return false
    end
    __MCF_SCOPE.Hotbar.actor = actor
    __MCF_SCOPE.Hotbar.actorId = actor.id
    __MCF_SCOPE.SyncItemSprites()
    local s = __MCF_SCOPE.Hotbar.settings
    local g = __MCF_SCOPE.Geometry()  -- 耐久条要按图标尺寸定宽
-- 起床战争局禁用耐久系统：本帧所有格子一律按"不显示"走（每次刷新只查一次模式，
-- 换局前残留的旧条也会被账本收掉）
    local durEnabled = true
    if type(__MCF_SCOPE.P.DurabilityDisabled) == "function" then
        durEnabled = __MCF_SCOPE.P.DurabilityDisabled() ~= true
    end
    __MCF_SCOPE.WithScreen(function()
        for i = 1, s.slots do
            local slot = __MCF_SCOPE.SlotIndexFor(i)
            local entry = nil
            if slot ~= nil and type(__MCF_SCOPE.P.Slot) == "function" then
                local ok, value = MCF_Invoke(__MCF_SCOPE.P.Slot, actor, slot)
                if ok then entry = value end
            end
            local sprite = s.emptySprite
            local text = ""
            if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
                sprite = __MCF_SCOPE.UI.itemSprites[entry.item] or s.missingSprite
-- 弩：蓄力中 / 已装填时按阶段换 icon（sprite 注册见 db/sprites.lua 的
-- EXTRA_CROSSBOW_STAGES；lastSprites 去重天然驱动换图）
                if entry.item == "crossbow" then
                    local cbSprite = __MCF_SCOPE.Hotbar.CrossbowIcon(
                        actor, slot, i == __MCF_SCOPE.SelectedFor(actor))
                    if cbSprite ~= nil then sprite = cbSprite end
                end
                local count = tonumber(entry.count) or 0
                if count > 1 then text = tostring(math.floor(count)) end
            end
            local iconName = __MCF_SCOPE.ICON_PREFIX .. i
            if force or __MCF_SCOPE.Hotbar.lastSprites[i] ~= sprite then
                if __MCF_SCOPE.SetSprite(__MCF_SCOPE.ROOT, iconName, sprite) then
                    __MCF_SCOPE.Hotbar.lastSprites[i] = sprite
                end
            end
            if force or __MCF_SCOPE.Hotbar.lastTexts[i] ~= text then
                local ok = MCF_Invoke(SetControlText, iconName, __MCF_SCOPE.COUNT_PREFIX .. i, text)
                if not ok then
                    ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.COUNT_PREFIX .. i, text)
                end
                if ok then __MCF_SCOPE.Hotbar.lastTexts[i] = text end
            end
-- 附魔闪光遮罩层：附魔物品 / 附魔书在图标上叠循环 glint（图标子控件，跟随移动）
            __MCF_SCOPE.EnchGlintPaint(iconName, "__glint", entry, g.iconSize,
                __MCF_SCOPE.Hotbar.lastGlints, __MCF_SCOPE.Hotbar.glintCounter)
-- 耐久条：有耐久定义且已消耗（剩余 < 上限）才显示，宽度和颜色按剩余比例。
-- P.SlotDur 是惰性读（没写 dur 的按满耐久补），每帧 9 格开销可忽略。
            local barFrac = nil  -- 剩余耐久比例（nil = 不显示）
            if durEnabled and slot ~= nil and type(__MCF_SCOPE.P.SlotDur) == "function" then
                local okDur, curDur, maxDur = MCF_Invoke(__MCF_SCOPE.P.SlotDur, actor, slot)
                if okDur and (maxDur or 0) > 0 and (curDur or 0) < (maxDur or 0) then
                    barFrac = (curDur or 0) / maxDur
                    if barFrac < 0 then barFrac = 0 end
                    if barFrac > 1 then barFrac = 1 end
                end
            end
            local barState = (barFrac == nil) and "hidden"
                or tostring(math.floor(barFrac * 1000))
            if force or __MCF_SCOPE.Hotbar.lastBars[i] ~= barState then
                __MCF_SCOPE.Hotbar.lastBars[i] = barState
                __MCF_SCOPE.Hotbar.UpdateDurBar(iconName, __MCF_SCOPE.BAR_PREFIX .. i,
                    __MCF_SCOPE.BAR_BG_PREFIX .. i, barFrac, g)
            end
        end
    end)
    __MCF_SCOPE.Hotbar.MoveSelection(actor)
    __MCF_SCOPE.Hotbar.SyncHeldBlock()
    return true
end
-- 每显示帧推进快捷栏遮罩帧：Refresh 只 0.4 秒对一次账，不能拿它当动画时钟。
function __MCF_SCOPE.Hotbar.RefreshGlint(actor, timeDelta)
    if not __MCF_SCOPE.Hotbar.built
        or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) then return end
    if not __MCF_SCOPE.IsAlive(actor) then return end
    if type(__MCF_SCOPE.EnchGlintPaint) ~= "function" then return end
    __MCF_SCOPE.Hotbar.glintClock = __MCF_SCOPE.EnchGlintNow(timeDelta)
    local counter = __MCF_SCOPE.Hotbar.glintClock * 60
    __MCF_SCOPE.Hotbar.glintCounter = counter
    local s = __MCF_SCOPE.Hotbar.settings
    local g = __MCF_SCOPE.Geometry()
    local cache = __MCF_SCOPE.Hotbar.lastGlints
    local i
    for i = 1, s.slots do
        local slot = __MCF_SCOPE.SlotIndexFor(i)
        local entry = nil
        if slot ~= nil and type(__MCF_SCOPE.P.Slot) == "function" then
            local ok, value = MCF_Invoke(__MCF_SCOPE.P.Slot, actor, slot)
            if ok then entry = value end
        end
        __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.ICON_PREFIX .. i, "__glint", entry,
            g.iconSize, cache, counter)
    end
end
-- 注意：这里问的是"能不能用快捷键操作工具栏"，不是"画不画出来"。
-- 面板开着时工具栏仍然显示，但数字键 1..9 归背包用，所以这里保持屏蔽。
function __MCF_SCOPE.Hotbar.IsVisible()
    return __MCF_SCOPE.Hotbar.built and __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) and not __MCF_SCOPE.UI.visible
end
function __MCF_SCOPE.Hotbar.OnKey(key, down, ctrlDown)
-- 面板（背包 / 工作台 / 熔炉 / 箱子）开着时工具栏只负责显示，不接任何输入：
-- 否则鼠标划到工具栏上会被这里当成"点中格子"吞掉，背包里的点击就丢了。
    if __MCF_SCOPE.UI.visible then return false end
-- 滚轮：select 模式切格（返回 true 吞键），zoom 模式交还镜头
    if key == "mouse wheel" then
        return __MCF_SCOPE.Hotbar.HandleWheel(down == true, ctrlDown == true)
    end
-- 左键点模式文字 = 切换模式；点格子 = 选中那一格。
    if key == "mouse left" then
        if down ~= true then return false end
-- 已经装好隐形按钮时，选中/切换都由按钮回调做：
-- 这里只负责"点在工具栏区域就吞掉这次点击"，避免顺手挖地/挥剑。
-- 用 quiet 命中测试，不占诊断日志配额（按钮自己会记日志）。
        if __MCF_SCOPE.Hotbar.buttonsReady == true then
            if __MCF_SCOPE.Hotbar.HitTest(nil, nil, true) ~= nil then return true end
            return false
        end
-- HitTest 自己会在屏幕坐标系里取鼠标位置并换算矩形
        local hit = __MCF_SCOPE.Hotbar.HitTest()
        if hit == "mode" then
-- 切换动作交给提示牌按钮（OnControlActivated）：两条路都切会切两次等于没切
            return true
        end
        if type(hit) == "number" then
            local okSel = __MCF_SCOPE.Hotbar.Select(hit)
            __MCF_SCOPE.SubLogFile(string.format("hotbar: click select %d -> %s (selected=%s)",
                hit, tostring(okSel), tostring(__MCF_SCOPE.Hotbar.selected)))
            return okSel
        end
        return false
    end
-- V：切换滚轮模式（缩放 / 选格）。热键一览里有这一条。
-- 面板打开、快捷栏暂时不可见时也允许切，下次建出来直接是新模式。
    local KB = (type(Grid) == "table") and Grid.Keybinds or nil
    if KB ~= nil and type(KB.Match) == "function" then
        if down == true and KB.Match("wheel_mode", key, down) then
            __MCF_SCOPE.Hotbar.ToggleMode()
            return true
        end
    elseif key == "v" then
        if down ~= true or ctrlDown == true then return false end
        __MCF_SCOPE.Hotbar.ToggleMode()
        return true
    end
    if down ~= true or ctrlDown == true then return false end
    if not __MCF_SCOPE.Hotbar.IsVisible() then return false end
-- 箱子 / 熔炉 / 商店面板开着时，数字键 1..9 归面板用（把鼠标指着的物品
-- 送去快捷栏第 n 格）。这里必须让路，否则快捷栏选格会把按键吃掉。
-- 双通道判定（和 06_lifecycle 的 Q 键处理同款）：先看 UIState 的登记表
-- （快），再跨模组查一次"面板真的开着吗"（权威；登记是残留就顺手清掉）。
    do
        local stationOpen = false
        local st = __MCF_SCOPE.P ~= nil and __MCF_SCOPE.P.UIState or nil
        if type(st) == "table" and type(st.holders) == "table"
            and st.holders["station"] == true then
            stationOpen = true
        end
        local invUI = MCFModules ~= nil and MCFModules.inventory_ui or nil
        if type(invUI) == "table" and type(invUI.CallFunctions) == "function" then
            local open = invUI.CallFunctions("mcf_functions_station_visible", {})
            if open == true then
                stationOpen = true
            elseif open == false and stationOpen then
                if type(st) == "table" and type(st.Release) == "function" then
                    MCF_Invoke(st.Release, "station")
                end
                stationOpen = false
            end
        end
        if stationOpen then return false end
    end
    local n = tonumber(key)
    if n == nil then return false end
    n = math.floor(n)
    if n < 1 or n > __MCF_SCOPE.Hotbar.settings.slots then return false end
    return __MCF_SCOPE.Hotbar.Select(n)
end
-- 引擎按钮回调（MCFActors.OnControlActivated 转发进来）：
-- 点第几格 = 选中那一格；点"滚轮·…"提示牌 = 切换缩放/选格模式。
function __MCF_SCOPE.Hotbar.OnControlActivated(name)
    if type(name) ~= "string" then return false end
    if name == __MCF_SCOPE.BTN_MODE then
        __MCF_SCOPE.Hotbar.ToggleMode()
        __MCF_SCOPE.SubLogFile("hotbar: button switched mode -> " .. __MCF_SCOPE.ModeName())
        return true
    end
    if string.sub(name, 1, #__MCF_SCOPE.BTN_PREFIX) ~= __MCF_SCOPE.BTN_PREFIX then return false end
    local n = tonumber(string.sub(name, #__MCF_SCOPE.BTN_PREFIX + 1))
    if n == nil then return false end
    n = math.floor(n)
    if n < 1 or n > __MCF_SCOPE.Hotbar.settings.slots then return false end
    local ok = __MCF_SCOPE.Hotbar.Select(n)
    __MCF_SCOPE.SubLogFile(string.format("hotbar: button select %d -> %s (selected=%s)",
        n, tostring(ok), tostring(__MCF_SCOPE.Hotbar.selected)))
    return true
end
-- 显示帧调用：只在被配置关掉 / 人物死亡时销毁，否则确保存在并定期刷新。
-- 面板（背包 / 工作台 / 熔炉 / 箱子）开着时工具栏**保持显示**，不再跟着销毁重建。
function __MCF_SCOPE.Hotbar.OnFrame(actor, timeDelta)
    __MCF_SCOPE.Hotbar.frame = (__MCF_SCOPE.Hotbar.frame or 0) + 1
    local s = __MCF_SCOPE.Hotbar.settings
    if s.enabled == false or not __MCF_SCOPE.IsAlive(actor) then
        if __MCF_SCOPE.Hotbar.built then __MCF_SCOPE.Hotbar.Destroy() end
        return
    end
    if not __MCF_SCOPE.Hotbar.built or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.ROOT) or __MCF_SCOPE.Hotbar.actorId ~= actor.id then
        __MCF_SCOPE.Hotbar.Build(actor)
        return
    end
    if type(__MCF_SCOPE.Hotbar.RefreshGlint) == "function" then
        __MCF_SCOPE.Hotbar.RefreshGlint(actor, timeDelta)
    end
    if __MCF_SCOPE.Hotbar.frame % 10 == 0 then
        __MCF_SCOPE.Hotbar.Refresh(actor)
        MCF_Invoke(__MCF_SCOPE.Hotbar.RefreshModeSize)
    end
-- 悬停遮罩：每 2 帧跟一次鼠标，够跟手又不用每帧查控件矩形
    if __MCF_SCOPE.Hotbar.frame % 2 == 0 then
        MCF_Invoke(__MCF_SCOPE.UpdateHover)
    end
end
-- 兼容物理帧调用（老路径）；显示帧也会再调一次，两边都安全。
function __MCF_SCOPE.Hotbar.Update(actor, tick)
    __MCF_SCOPE.Hotbar.OnFrame(actor)
end
