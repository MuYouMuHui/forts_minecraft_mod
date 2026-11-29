-- 09_bw_shop_input.lua —— 起床战争商店面板的**命中测试与输入**
-- 职责（C-SHOP-PANEL@1 行为约定第 9–12 条）：
-- · HandleMouse —— 只有鼠标命中面板矩形内才返回 true（面板外一律 false，
-- 不干扰游戏内点击）；左键按下沿：商品 -> Buy、31/36 -> 翻页、
-- 标题条右上 24x24 关闭区 -> RequestClose、右键 -> RequestClose；
-- · HandleWheel —— 命中面板内才翻页并吞掉滚轮，否则放行给镜头 / 快捷栏；
-- · HitPanel / HitPos —— 命中矩形统一由 Grid.BedWarsShopCatalog.SlotRect 给出，
-- 与建控件时的位置**同源**（不会出现"看得见点不到"）。
-- ★ 按下沿：按住鼠标时引擎会连发一整串 down（见 08_jei_frame.lua 的注释），
-- 一次性动作（购买 / 翻页）只认 press 沿，否则长按左键会连续扣级购买。
local E = MCF_BWSHOP_ENV
local S = E.S
-- 面板矩形（绝对屏幕坐标，Panel.x / Panel.y 起算）
function S.HitPanel(mx, my)
    local m = S.PanelM()
    return mx >= m.x and mx < m.x + m.width and my >= m.y and my < m.y + m.height
end
-- 命中的槽位号 1..36；不在格区则返回 nil。
-- 做法：先按 6x6 网格反算候选格（纯算术），再用 SlotRect 的**真源矩形**校验。
-- 这样每帧只有 1 次 SlotRect 调用，而命中边界仍与建控件时的矩形逐像素同源；
-- 半开区间 [x, x+cell) 保证相邻两格不会同时命中（不串格）。
function S.HitPos(mx, my, m)
    m = m or S.PanelM()
    local col = math.floor((mx - m.x - m.padX) / m.cell) + 1
    local row = math.floor((my - m.y - m.padY - m.titleH) / m.cell) + 1
    if col < 1 or col > 6 or row < 1 or row > 6 then return nil end
    local pos = (row - 1) * 6 + col
    local sx, sy, w, h = S.SlotRect(pos, m)
    if sx == nil then return nil end
    if mx < sx or mx >= sx + w or my < sy or my >= sy + h then return nil end
    return pos
end
-- 滚轮：命中面板内才消费。总页数 = 1 时也吞掉（面板是模态的，滚轮不该漏到镜头）。
-- ★ 方向：引擎把滚轮方向放在 down 里 —— true = 向下滚，false = 向上滚。
-- 用户口径：向下滚 = 下一页，向上滚 = 上一页。原来的映射是反的：第 1 页向下滚
-- 被当成"上一页"，再往前就环绕到最后一页，看起来像"1 直接跳到 3"。
function S.HandleWheel(downward)
    if S.visible ~= true then return false end
    local mx, my = S.MousePos()
    if mx == nil or S.HitPanel(mx, my) ~= true then return false end
    if S.PageCount() > 1 then
        S.SetPage((S.page or 1) + ((downward == true) and 1 or -1))
    end
    return true
end
-- 鼠标：key 可能是 "left mouse" / "mouse left"（两种写法历史都存在）。
function S.HandleMouse(key, down, shiftDown)
    if S.visible ~= true then return false end
    local mx, my = S.MousePos()
    if mx == nil or S.HitPanel(mx, my) ~= true then return false end
    local isLeft = (key == "left mouse" or key == "mouse left")
    local isRight = (key == "right mouse" or key == "mouse right")
    -- 松开：清按下沿标记，仍然吞掉（面板是模态的）
    if down ~= true then
        if isLeft then S.leftHeld = false end
        if isRight then S.rightHeld = false end
        return true
    end
    -- 按下沿判定：同一串重复 down 只有第一下是 press
    local isPress = true
    if isLeft then
        isPress = (S.leftHeld ~= true)
        S.leftHeld = true
    elseif isRight then
        isPress = (S.rightHeld ~= true)
        S.rightHeld = true
    end
    if isPress ~= true then return true end
    local m = S.PanelM()
    local lx, ly = mx - m.x, my - m.y
    -- 右键：面板内任意位置 = 关闭（约定 9 / §2.3.1 关闭路径①）
    if isRight then
        S.RequestClose()
        return true
    end
    -- 左键与其它键：只处理左键，其余吞掉不做动作
    if isLeft ~= true then return true end
    -- 关闭区：标题条右上 24x24（约定 9；无独立控件，命中靠坐标）
    if lx >= m.width - 24 and lx < m.width and ly >= 0 and ly < 24 then
        S.RequestClose()
        return true
    end
    local pos = S.HitPos(mx, my, m)
    if pos == S.PrevPos() or pos == S.NextPos() then
        -- 翻页槽（总页数 = 1 时点击不改变页码、不产生购买，R2.5）
        if S.PageCount() > 1 then
            S.SetPage((S.page or 1) + ((pos == S.PrevPos()) and -1 or 1))
        end
        return true
    end
    if type(pos) == "number" then
        local sku = S.PageSku(pos)
        if type(sku) == "table" and S.TeamVisible(sku, S.LocalTeam()) then
            -- 禁用商品（invalid / 售完 / 等级不足）也照样点：Buy 会先写拒绝提示，
            -- 权威判定仍在会话层与共同帧结算（约定 5 / 13）。
            S.Buy(sku.id)
        end
    end
    return true
end
-- dofile 返回值不可靠：装载结束就撤掉交接表，避免全局泄漏（同 08_jei 的 for 循环）
MCF_BWSHOP_ENV = nil