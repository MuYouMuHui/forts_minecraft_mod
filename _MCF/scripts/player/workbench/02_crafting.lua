-- crafting：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.workbench -- 本机模块上下文
-- ===== 耐久条（需求 2026-11-23）=====
-- 工作台面板里的工具 / 护具同样显示耐久：3x3 合成格与 36 个背包格各挂一条。
-- 画法的唯一入口在背包 UI（MCFPlayers.UI.DurBarBuild / DurBarUpdate），
-- 这里只负责"建在哪个图标下、按条目耐久刷新"，保证和背包是同一种画法。
local WB_BAR = "MCFP_WB_BAR_"  -- 合成格耐久条（父 = 格子图标）
local WB_BARBG = "MCFP_WB_BARBG_"
local WB_SBAR = "MCFP_WB_SBAR_"  -- 背包格耐久条
local WB_SBARBG = "MCFP_WB_SBARBG_"
local function BarUI()
    local ui = __MCF_SCOPE.P and __MCF_SCOPE.P.UI or nil
    if type(ui) ~= "table" then return nil end
    if type(ui.DurBarBuild) ~= "function" or type(ui.DurBarUpdate) ~= "function" then return nil end
    return ui
end
-- 剩余耐久比例（nil = 满耐久 / 无耐久，不显示条）；与背包 UI 同一口径
local function BarFracOf(entry)
    if type(entry) ~= "table" or type(entry.item) ~= "string" then return nil end
    local maxDurFn = __MCF_SCOPE.P and __MCF_SCOPE.P.MaxDurOf or nil
    if type(maxDurFn) ~= "function" then return nil end
    local maxDur = tonumber(maxDurFn(entry.item)) or 0
    if maxDur <= 0 then return nil end
    local curDur = tonumber(entry.dur) or maxDur
    if curDur >= maxDur then return nil end
    local frac = curDur / maxDur
    if frac < 0 then frac = 0 end
    if frac > 1 then frac = 1 end
    return frac
end
-- 耐久是否启用（起床战争局禁用；与背包 UI 的判定同源）
local function DurEnabled()
    if type(__MCF_SCOPE.P and __MCF_SCOPE.P.DurabilityDisabled) == "function" then
        return __MCF_SCOPE.P.DurabilityDisabled() ~= true
    end
    return true
end
-- ★ 已装填的弩 = "crossbow_loaded" 物品（装填状态写在物品本身上）：
--   工作台里拿起 / 放下 / 交换 / 丢出搬的就是物品本身，装填状态天然跟走，
--   不需要任何标记搬运逻辑（旧版 cursorLoaded 机制已整体退役）。
function __MCF_SCOPE.WB.CraftAll(actor)
    if actor == nil then return 0 end
    -- 起床战争禁用合成（需求）：连批量合成也一起拦掉
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.CraftBlocked) == "function" then
        local okBlk, blocked = MCF_Invoke(Grid.BedWars.CraftBlocked)
        if okBlk and blocked == true then return 0 end
    end
    __MCF_SCOPE.WB.SyncCells(actor)
    local result = __MCF_SCOPE.WB.Submit()
    if result == nil or result.recipe == nil then return 0 end
    local out = result.recipe.output
    if type(out) ~= "table" or type(out.item) ~= "string" then return 0 end
    local outCount = math.max(1, math.floor(tonumber(out.count) or 1))
    local maxStack = __MCF_SCOPE.MaxStackOf(out.item)
    local slotCount = __MCF_SCOPE.P.SLOT_COUNT or 0
    local room = 0
    for i = 1, slotCount do
        local e = __MCF_SCOPE.P.Slot(actor, i)
        if type(e) ~= "table" then
            room = room + math.floor(maxStack / outCount)
        elseif e.item == out.item then
            room = room + math.floor((maxStack - (tonumber(e.count) or 0)) / outCount)
        end
    end
    if room <= 0 then return 0 end
    local cells = {}
    for i = 1, __MCF_SCOPE.CELLS do cells[i] = __MCF_SCOPE.WB.cells[i] or false end
    local consumed = __MCF_SCOPE.CallFunctions("mcf_craft_consume_grid_many",
        { cells, 3, result.recipe.id, room })
    if type(consumed) ~= "table" or type(consumed.cells) ~= "table" then
        __MCF_SCOPE.WB.signature = ""
        return 0
    end
    local made = math.floor(tonumber(consumed.made) or 0)
    if made <= 0 then
        __MCF_SCOPE.WB.signature = ""
        return 0
    end
    for i = 1, __MCF_SCOPE.CELLS do
        local cell = consumed.cells[i]
        if type(cell) == "table" and type(cell.item) == "string"
            and (tonumber(cell.count) or 0) > 0 then
-- 剩余材料回格：配方扣减不负责搬耐久，同物品沿用原格耐久
            local prev = __MCF_SCOPE.WB.cells[i]
            local cellDur = cell.dur
            if cellDur == nil and type(prev) == "table" and prev.item == cell.item then
                cellDur = prev.dur
            end
            __MCF_SCOPE.SetCell(actor, i, cell.item, cell.count, cellDur)
        else
            __MCF_SCOPE.SetCell(actor, i, nil, 0)
        end
    end
    local remaining = made * outCount
    -- [Codex 2026-11-20] Fill existing matching stacks before using empty slots.
    for pass = 1, 2 do
    for i = 1, slotCount do
        if remaining <= 0 then break end
        local e = __MCF_SCOPE.P.Slot(actor, i)
        if type(e) ~= "table" and pass == 2 then
            local put = math.min(maxStack, remaining)
            __MCF_SCOPE.P.SetSlot(actor, i, out.item, put)
            __MCF_SCOPE.WB.BroadcastSlot(actor, i)
            remaining = remaining - put
        elseif type(e) == "table" and pass == 1 and e.item == out.item and (tonumber(e.count) or 0) < maxStack then
            local put = math.min(maxStack - (tonumber(e.count) or 0), remaining)
            if put > 0 then
                __MCF_SCOPE.P.SetSlot(actor, i, out.item, (tonumber(e.count) or 0) + put)
                __MCF_SCOPE.WB.BroadcastSlot(actor, i)
                remaining = remaining - put
            end
        end
    end
    end
    __MCF_SCOPE.WB.signature = ""
-- 合成完成钩子：craft.after 可以改 amount / 追加产物
    if made > 0 and type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local cctx = {
            recipe = result.recipe, item = out.item, amount = made,
            actor = actor, station = "workbench",
        }
        MCF_Invoke(MCFRegistry.Emit, "craft.after", cctx)
    end
-- "合成 X 份 X" 的文字提示不再设置：产物直接进了背包，看得见。
-- WB.status 字段保留（恒为空），底部那行因此永远不显示文字。
    return made
end
-- 绘制
function __MCF_SCOPE.IconName(index)
    return __MCF_SCOPE.CELL_PREFIX .. tostring(index)
end
-- 工作台格 / 背包格的附魔遮罩：复用背包 UI 的共享实现，子控件挂在图标下。
-- 工作台自己维护计数器和缓存，帧号不会和背包 / 快捷栏互相带快。
local function PaintGlint(parent, entry, size)
    local ui = MCFModules and MCFModules.inventory_ui
    if type(ui) ~= "table" or type(ui.EnchGlintPaint) ~= "function" then return end
    ui.EnchGlintPaint(parent, "__glint", entry, size or 40,
        __MCF_SCOPE.WB.glintCache, __MCF_SCOPE.WB.glintCounter or 0)
end
-- 物品栏图标 + 数量：把玩家背包当前内容画到容器贴图自带的槽位上
function __MCF_SCOPE.RefreshInventory(actor)
    local total = __MCF_SCOPE.INV_COLS * (__MCF_SCOPE.INV_ROWS + 1)
    local ui = BarUI()
    local g = __MCF_SCOPE.Geometry()
    local durEnabled = DurEnabled()
    for slot = 1, total do
        local entry = nil
        if actor ~= nil and type(__MCF_SCOPE.P.Slot) == "function" then
            entry = __MCF_SCOPE.P.Slot(actor, slot)
        end
        local sprite = __MCF_SCOPE.EMPTY_SPRITE
        local text = ""
        if type(entry) == "table" and type(entry.item) == "string" then
            sprite = __MCF_SCOPE.ItemIcon(entry.item)
            local n = math.floor(tonumber(entry.count) or 0)
            if n > 1 then text = tostring(n) end
        end
        __MCF_SCOPE.SetSprite(__MCF_SCOPE.ROOT, __MCF_SCOPE.SLOT_ICON .. tostring(slot), sprite)
        __MCF_SCOPE.SetText(__MCF_SCOPE.SLOT_ICON .. tostring(slot), __MCF_SCOPE.SLOT_COUNT .. tostring(slot), text)
        PaintGlint(__MCF_SCOPE.SLOT_ICON .. tostring(slot), entry, g.iconSize)
-- 耐久条：背包格里的工具 / 护具显示耐久（与背包面板同一口径，案板记状态不每帧重写）
        if ui ~= nil then
            local barFrac = nil
            if durEnabled then barFrac = BarFracOf(entry) end
            local state = (barFrac == nil) and "hidden" or tostring(math.floor(barFrac * 1000))
            if __MCF_SCOPE.WB.slotBars[slot] ~= state then
                __MCF_SCOPE.WB.slotBars[slot] = state
                ui.DurBarUpdate(__MCF_SCOPE.SLOT_ICON .. tostring(slot),
                    WB_SBAR .. tostring(slot), WB_SBARBG .. tostring(slot),
                    barFrac, { w = g.iconSize, h = g.iconSize })
            end
        end
    end
end
__MCF_SCOPE.WB.RefreshInventory = __MCF_SCOPE.RefreshInventory
function __MCF_SCOPE.WB.Refresh()
    if not __MCF_SCOPE.WB.built or not __MCF_SCOPE.Exists() then return false end
    local result = __MCF_SCOPE.WB.Submit()
    local actor = __MCF_SCOPE.WB.actor
    return __MCF_SCOPE.WithScreen(function()
        local ui = BarUI()
        local g = __MCF_SCOPE.Geometry()
        local durEnabled = DurEnabled()
        for i = 1, __MCF_SCOPE.CELLS do
            local entry = __MCF_SCOPE.WB.cells[i]
            local sprite = __MCF_SCOPE.EMPTY_SPRITE
            local text = ""
            if type(entry) == "table" then
                sprite = __MCF_SCOPE.ItemIcon(entry.item)
                if entry.count > 1 then text = tostring(entry.count) end
            end
            __MCF_SCOPE.SetSprite(__MCF_SCOPE.ROOT, __MCF_SCOPE.IconName(i), sprite)
            __MCF_SCOPE.SetText(__MCF_SCOPE.IconName(i), __MCF_SCOPE.COUNT_PREFIX .. tostring(i), text)
            PaintGlint(__MCF_SCOPE.IconName(i), entry, g.iconSize)
-- 耐久条：3x3 合成格里的工具显示耐久（放在格子里等合成时也能看到剩余量）
            if ui ~= nil then
                local barFrac = nil
                if durEnabled then barFrac = BarFracOf(entry) end
                local state = (barFrac == nil) and "hidden" or tostring(math.floor(barFrac * 1000))
                if __MCF_SCOPE.WB.cellBars[i] ~= state then
                    __MCF_SCOPE.WB.cellBars[i] = state
                    ui.DurBarUpdate(__MCF_SCOPE.IconName(i),
                        WB_BAR .. tostring(i), WB_BARBG .. tostring(i),
                        barFrac, { w = g.iconSize, h = g.iconSize })
                end
            end
        end
        local resSprite = __MCF_SCOPE.EMPTY_SPRITE
        local resText = ""
        if result ~= nil and result.recipe ~= nil then
            resSprite = __MCF_SCOPE.ItemIcon(result.recipe.output.item)
            if (tonumber(result.recipe.output.count) or 0) > 1 then
                resText = tostring(math.floor(result.recipe.output.count))
            end
        end
-- 底部不再放常驻提示（原版没有这一行，用户反馈"下面多了一行字"）：
-- 配方匹配与否看结果槽有没有出图标；这里只显示一次性反馈（已合成 X / 失败原因）。
        __MCF_SCOPE.SetColour(__MCF_SCOPE.ROOT, __MCF_SCOPE.HINT, __MCF_SCOPE.COL_NO)
        __MCF_SCOPE.SetText(__MCF_SCOPE.ROOT, __MCF_SCOPE.HINT,
            __MCF_SCOPE.WB.status ~= "" and __MCF_SCOPE.WB.status or "")
        __MCF_SCOPE.SetSprite(__MCF_SCOPE.ROOT, __MCF_SCOPE.RESULT, resSprite)
        __MCF_SCOPE.SetText(__MCF_SCOPE.RESULT, __MCF_SCOPE.COUNT_PREFIX .. "result", resText)
        __MCF_SCOPE.RefreshInventory(actor)
        return true
    end)
end
function __MCF_SCOPE.WB.Destroy()
-- 控件要拆掉重建：值缓存一起作废，否则新控件（初始为空）会被旧值挡住
    __MCF_SCOPE.ResetSetterCache()
    __MCF_SCOPE.WithScreen(function()
        for i = 1, __MCF_SCOPE.CELLS do
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.IconName(i), "__glint")
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.IconName(i), WB_BAR .. tostring(i))
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.IconName(i), WB_BARBG .. tostring(i))
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.IconName(i), __MCF_SCOPE.COUNT_PREFIX .. tostring(i))
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.IconName(i))
        end
        for slot = 1, __MCF_SCOPE.INV_COLS * (__MCF_SCOPE.INV_ROWS + 1) do
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.SLOT_ICON .. tostring(slot), "__glint")
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.SLOT_ICON .. tostring(slot), WB_SBAR .. tostring(slot))
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.SLOT_ICON .. tostring(slot), WB_SBARBG .. tostring(slot))
            __MCF_SCOPE.DeleteOne(__MCF_SCOPE.SLOT_ICON .. tostring(slot), __MCF_SCOPE.SLOT_COUNT .. tostring(slot))
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.SLOT_ICON .. tostring(slot))
        end
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.RESULT, __MCF_SCOPE.COUNT_PREFIX .. "result")
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.RESULT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CRAFT_BTN)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.HINT)
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.ROOT, __MCF_SCOPE.TITLE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HINT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.TITLE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CLOSE)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.LIST_BG)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.ROOT)
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
    end)
    __MCF_SCOPE.WB.built = false
    __MCF_SCOPE.WB.cellBars = {}
    __MCF_SCOPE.WB.slotBars = {}
    __MCF_SCOPE.WB.glintCache = {}
    __MCF_SCOPE.WB.glintClock = 0
    __MCF_SCOPE.WB.glintCounter = 0
end
function __MCF_SCOPE.WB.Build()
    __MCF_SCOPE.WB.Destroy()
    if type(AddSpriteControl) ~= "function" then return false end
-- 面板位置每次都重新取一次（配置改了重开面板就生效；跨模块取值一次一帧，不贵）
    if type(__MCF_SCOPE.ResetPanelOrigin) == "function" then
        MCF_Invoke(__MCF_SCOPE.ResetPanelOrigin)
    end
    local g = __MCF_SCOPE.Geometry()
    local ok = __MCF_SCOPE.WithScreen(function()  -- 处理工作台界面中的回调逻辑 ok为调用成功标记
        local addOk, addRes = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, "MCFF_UI_CRAFTING",
            __MCF_SCOPE.ANCHOR_TL, { x = g.width, y = g.height, z = 0 },
            { x = g.x, y = g.y, z = 0 }, false)
        if not addOk or addRes == false then
            MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.ROOT, "MCF_GRID_TEX", __MCF_SCOPE.ANCHOR_TL,
                { x = g.width, y = g.height, z = 0 },
                { x = g.x, y = g.y, z = 0 }, false)
            if __MCF_SCOPE.Exists() then __MCF_SCOPE.SetColour("", __MCF_SCOPE.ROOT, __MCF_SCOPE.MakeColour(60, 60, 66, 240)) end
        end
        if not __MCF_SCOPE.Exists() then return false end
-- 3x3 合成格：只放图标控件，格子底纹由容器贴图自己提供
        local barUI = BarUI()
        for i = 1, __MCF_SCOPE.CELLS do
            local x, y, w, h = __MCF_SCOPE.CellRect(i, g)
            MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.IconName(i), __MCF_SCOPE.EMPTY_SPRITE, __MCF_SCOPE.ANCHOR_TL,
                { x = w, y = h, z = 2 }, { x = x - g.x, y = y - g.y, z = 2 }, false)
            MCF_Invoke(AddTextControl, __MCF_SCOPE.IconName(i), __MCF_SCOPE.COUNT_PREFIX .. tostring(i), "",
                __MCF_SCOPE.ANCHOR_BR, { x = w - 2, y = h - 2, z = 3 }, false, "Normal")
-- 每格挂一对耐久条控件（默认隐藏，Refresh 按条目耐久统一刷新）
            if barUI ~= nil then
                barUI.DurBarBuild(__MCF_SCOPE.IconName(i),
                    WB_BAR .. tostring(i), WB_BARBG .. tostring(i), w, h)
            end
        end
-- 结果槽
        local rx, ry, rw, rh = __MCF_SCOPE.ResultRect(g)
        MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.RESULT, __MCF_SCOPE.EMPTY_SPRITE, __MCF_SCOPE.ANCHOR_TL,
            { x = rw, y = rh, z = 2 }, { x = rx - g.x, y = ry - g.y, z = 2 }, false)
        MCF_Invoke(AddTextControl, __MCF_SCOPE.RESULT, __MCF_SCOPE.COUNT_PREFIX .. "result", "",
            __MCF_SCOPE.ANCHOR_BR, { x = rw - 2, y = rh - 2, z = 3 }, false, "Normal")
-- 玩家物品栏：27 格 + 9 快捷栏
        for slot = 1, __MCF_SCOPE.INV_COLS * (__MCF_SCOPE.INV_ROWS + 1) do
            local x, y, w, h = __MCF_SCOPE.SlotRectAt(slot, g)
            local icon = __MCF_SCOPE.SLOT_ICON .. tostring(slot)
            MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, icon, __MCF_SCOPE.EMPTY_SPRITE, __MCF_SCOPE.ANCHOR_TL,
                { x = w, y = h, z = 2 }, { x = x - g.x, y = y - g.y, z = 2 }, false)
            MCF_Invoke(AddTextControl, icon, __MCF_SCOPE.SLOT_COUNT .. tostring(slot), "",
                __MCF_SCOPE.ANCHOR_BR, { x = w - 2, y = h - 2, z = 3 }, false, "Normal")
-- 背包格同样挂耐久条（工具 / 护具在工作台面板里也能看到剩余耐久）
            if barUI ~= nil then
                barUI.DurBarBuild(icon, WB_SBAR .. tostring(slot), WB_SBARBG .. tostring(slot), w, h)
            end
        end
-- 标题 / 关闭按钮：放在贴图顶部那条留白里，别压住 3x3 格子
-- ★ 文字的 parent 必须是底板控件：挂在 HUD 根节点的纯文本会被底板整块盖住
-- （表现为"标题 / 底部提示看不见"），和背包 UI 的 TITLE 挂 ROOT 是同一套规则。
-- 标题文字（“工作台”）不再画（面板上不放文本字体）；
-- Destroy 里按名字删 TITLE 是安全空操作。
-- 顶部两行操作提示横幅已按需求移除（含 TIPS_BG 底板）；快捷键总览另见 F8 面板。
        MCF_Invoke(AddTextButtonControl, "", __MCF_SCOPE.CLOSE,
            MCFPlayers.LangPick("关闭", "Close"), __MCF_SCOPE.ANCHOR_TL,
            { x = g.x + 118 * g.unitX, y = g.y + 3 * g.unitY, z = 3 }, false, "Normal")
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, "", __MCF_SCOPE.CLOSE, { x = 46 * g.unitX, y = 15 * g.unitY, z = 0 })
        end
-- 提示文字放在物品栏下面剩的那点位置（贴图 166 高，快捷栏到 158）
        MCF_Invoke(AddTextControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.HINT, "", __MCF_SCOPE.ANCHOR_TL,
            { x = 8 * g.unitX, y = 158 * g.unitY, z = 3 }, false, "Fine")
        __MCF_SCOPE.SetColour(__MCF_SCOPE.ROOT, __MCF_SCOPE.HINT, __MCF_SCOPE.COL_NO)
        return true
    end)
    if not ok or not __MCF_SCOPE.Exists() then
        __MCF_SCOPE.WB.Destroy()
        return false
    end
    __MCF_SCOPE.WB.built = true
    __MCF_SCOPE.WB.visible = true
    __MCF_SCOPE.WB.Refresh()
    return true
end
-- 打开 / 关闭
function __MCF_SCOPE.WB.Open(actor, col, row)
    if actor == nil then return false end
-- 背包开着就先关掉，两个界面不叠
    if type(__MCF_SCOPE.P.UI) == "table" and type(__MCF_SCOPE.P.UI.Close) == "function" and __MCF_SCOPE.P.UI.visible then
        MCF_Invoke(__MCF_SCOPE.P.UI.Close)
    end
    __MCF_SCOPE.WB.actor = actor
    __MCF_SCOPE.WB.actorId = actor.id
    __MCF_SCOPE.WB.playerKey = actor.playerId or actor.id
    __MCF_SCOPE.WB.cell = (col ~= nil and row ~= nil) and { col = col, row = row } or nil
    __MCF_SCOPE.WB.status = ""
    __MCF_SCOPE.WB.cursor = nil
    __MCF_SCOPE.WB.SyncCells(actor)
    local built = __MCF_SCOPE.WB.Build()
-- 工作台开着的时候关掉玩家镜头控制（滚轮 / 拖动会和格子操作抢输入）
    if built and type(__MCF_SCOPE.P.UIState) == "table"
        and type(__MCF_SCOPE.P.UIState.Acquire) == "function" then
        MCF_Invoke(__MCF_SCOPE.P.UIState.Acquire, "workbench")
    end
    return built
end
function __MCF_SCOPE.WB.Close(actor)  -- 关闭工作台并清理整次按键周期
    -- [Codex 2026-11-20] Do not retain a drag session after closing the workbench.
    local inv = MCFModules and MCFModules.inventory_ui
    if type(inv) == "table" and type(inv.SplitCancel) == "function" then inv.SplitCancel() end
    __MCF_SCOPE.WB.splitPressPending = false
    __MCF_SCOPE.WB.splitStart = nil
    -- [Codex 2026-11-20] A later reopening starts a new double-click sequence.
    __MCF_SCOPE.WB.mcfLastClick = nil
    __MCF_SCOPE.WB.leftHeld = false
    __MCF_SCOPE.WB.rightHeld = false
    __MCF_SCOPE.WB.paintDone = nil
-- 悬停提示框先收（提示框控件是全局的，不随 ROOT 一起删）
    if type(__MCF_SCOPE.WB.HideTooltip) == "function" then
        MCF_Invoke(__MCF_SCOPE.WB.HideTooltip)
    end
-- 关界面：手上拿着的 + 9 格里剩下的材料全部退回背包，背包满了就丢地上
    if actor == nil then actor = __MCF_SCOPE.WB.actor end
-- 1) 抢救手上的东西
    local held = __MCF_SCOPE.WB.cursor
    __MCF_SCOPE.WB.cursor = nil
-- 2) 格子里的剩余材料：借一个临时 cursor 走同一条退还逻辑（耐久 / 附魔跟物走）
    local function ReturnVia(item, count, dur, ench)
        if type(item) ~= "string" or item == "" then return end
        local n = math.floor(tonumber(count) or 0)
        if n <= 0 then return end
        __MCF_SCOPE.WB.cursor = { item = item, count = n, dur = dur, ench = ench }
        local left = __MCF_SCOPE.ReturnCursorToInventory(actor, n)
        if left > 0 then
            __MCF_SCOPE.WB.cursor = { item = item, count = left, dur = dur, ench = ench }
            __MCF_SCOPE.WB.DropCursor(actor, left)
        end
        __MCF_SCOPE.WB.cursor = nil
    end
    if actor ~= nil then
        for i = 1, __MCF_SCOPE.CELLS do
            local entry = __MCF_SCOPE.WB.cells[i]
            if type(entry) == "table" and type(entry.item) == "string" then
                local item, count, dur = entry.item, entry.count, entry.dur
                local ench = entry.ench
                __MCF_SCOPE.SetCell(actor, i, nil, 0)
                ReturnVia(item, count, dur, ench)
            end
        end
    end
-- 3) 最后退还手上那一摞（成品）
    if held ~= nil and type(held.item) == "string" and (tonumber(held.count) or 0) > 0 then
        ReturnVia(held.item, held.count, held.dur, held.ench)
    end
    __MCF_SCOPE.WB.cursor = nil
    __MCF_SCOPE.WB.Destroy()
    __MCF_SCOPE.WB.visible = false
    __MCF_SCOPE.WB.actor = nil
    __MCF_SCOPE.WB.cell = nil
    __MCF_SCOPE.WB.matched = nil
    __MCF_SCOPE.WB.signature = ""
    __MCF_SCOPE.WB.status = ""
    __MCF_SCOPE.WB.paintDone = nil
    __MCF_SCOPE.WB.rightHeld = false
-- 工作台关了：把镜头控制权还回去（背包/熔炉还开着的话 uistate 会自己保留）
    if type(__MCF_SCOPE.P.UIState) == "table"
        and type(__MCF_SCOPE.P.UIState.Release) == "function" then
        MCF_Invoke(__MCF_SCOPE.P.UIState.Release, "workbench")
    end
    return true
end
function __MCF_SCOPE.WB.IsVisible()
    return __MCF_SCOPE.WB.visible == true
end
-- 鼠标 / 控件
-- 物品栏槽位点击（和工作台格子共用同一套“拿进光标/放下才广播”规则）
-- 耐久跟摞走：拿起带上 entry.dur，放下 / 交换原样写回（工具在工作台面板里挪动不回满）
function __MCF_SCOPE.ClickSlot(actor, slot, button)
    if button == "mouse right" then
        __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
        __MCF_SCOPE.WB.paintDone["s" .. tostring(slot)] = true
    end
    if actor == nil or type(__MCF_SCOPE.P.Slot) ~= "function" then return false end
    local entry = __MCF_SCOPE.P.Slot(actor, slot)
    local cursor = __MCF_SCOPE.WB.cursor
-- 耐久 / 附魔跟摞走：工作台物品栏这一侧的拿放 / 交换同样原样搬（不回满、不掉词条）
    if button == "mouse left" then
        if cursor == nil then
            if entry == nil then return false end
            __MCF_SCOPE.WB.cursor = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
-- 拿起：只改本机，不广播（关面板时统一补发）
            if type(__MCF_SCOPE.P.SetSlot) == "function" then __MCF_SCOPE.P.SetSlot(actor, slot, nil, 0) end
            return true
        end
        if entry == nil then
            if type(__MCF_SCOPE.P.SetSlot) ~= "function" then return false end
            __MCF_SCOPE.P.SetSlot(actor, slot, cursor.item, cursor.count, cursor.dur, cursor.ench)
            __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
            __MCF_SCOPE.WB.cursor = nil
        elseif entry.item == cursor.item then
            local space = __MCF_SCOPE.MaxStackOf(entry.item) - entry.count
            local move = math.min(space, cursor.count)
            if move <= 0 then return false end
            __MCF_SCOPE.P.SetSlot(actor, slot, entry.item, entry.count + move)
            __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
            cursor.count = cursor.count - move
            if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
        else
            local old = { item = entry.item, count = entry.count, dur = entry.dur, ench = entry.ench }
            __MCF_SCOPE.P.SetSlot(actor, slot, cursor.item, cursor.count, cursor.dur, cursor.ench)
            __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
            __MCF_SCOPE.WB.cursor = old
        end
        return true
    end
-- 右键：拿一半 / 放 1 个
    if cursor == nil then
        if entry == nil then return false end
        local take = math.ceil(entry.count / 2)
        __MCF_SCOPE.WB.cursor = { item = entry.item, count = take, dur = entry.dur, ench = entry.ench }
        local left = entry.count - take
        if left > 0 then
            __MCF_SCOPE.P.SetSlot(actor, slot, entry.item, left, entry.dur)
        else
            __MCF_SCOPE.P.SetSlot(actor, slot, nil, 0)
        end
        __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
        __MCF_SCOPE.WB.paintDone["s" .. tostring(slot)] = true
        return true
    end
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.MaxStackOf(entry.item) then return false end
    if entry == nil then
        __MCF_SCOPE.P.SetSlot(actor, slot, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.P.SetSlot(actor, slot, entry.item, entry.count + 1)
    end
    __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return true
end
__MCF_SCOPE.WB.ClickSlot = __MCF_SCOPE.ClickSlot
-- 右键拖动（不按 Shift）：往物品栏槽里每格放 1 个
function __MCF_SCOPE.PaintSlotInto(actor, slot)
    local cursor = __MCF_SCOPE.WB.cursor
    if cursor == nil or actor == nil then return false end
    __MCF_SCOPE.WB.paintDone = __MCF_SCOPE.WB.paintDone or {}
    if __MCF_SCOPE.WB.paintDone["s" .. tostring(slot)] then return false end
    local entry = __MCF_SCOPE.P.Slot(actor, slot)
    if entry ~= nil and entry.item ~= cursor.item then return false end
    if entry ~= nil and entry.count >= __MCF_SCOPE.MaxStackOf(entry.item) then return false end
    __MCF_SCOPE.WB.paintDone["s" .. tostring(slot)] = true
    if entry == nil then
        __MCF_SCOPE.P.SetSlot(actor, slot, cursor.item, 1, cursor.dur, cursor.ench)
    else
        __MCF_SCOPE.P.SetSlot(actor, slot, entry.item, entry.count + 1)
    end
    __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
    cursor.count = cursor.count - 1
    if cursor.count <= 0 then __MCF_SCOPE.WB.cursor = nil end
    return true
end
-- 悬停框：按当前鼠标位置把白框盖到格子/槽位上
function __MCF_SCOPE.WB.UpdateHover()
    local g = __MCF_SCOPE.Geometry()
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local ok, pos = MCF_Invoke(GetMousePos)
        if ok and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    if mx == nil or not __MCF_SCOPE.Exists() then
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
        return
    end
    local x, y, w, h
    local slot = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
    if slot ~= nil then
        x, y, w, h = __MCF_SCOPE.SlotRectAt(slot, g)
    else
        local cell = __MCF_SCOPE.WB.CellAtPoint(mx, my)
        if cell ~= nil then
            x, y, w, h = __MCF_SCOPE.CellRect(cell, g)
        elseif __MCF_SCOPE.WB.ResultAtPoint(mx, my) then
            x, y, w, h = __MCF_SCOPE.ResultRect(g)
        else
            __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
            return
        end
    end
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
        local sprite = "MCFP_HOVER_" .. tostring(g.scale)
        local ok = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.HOVER, sprite, __MCF_SCOPE.ANCHOR_TL,
            { x = w, y = h, z = 0 }, { x = x, y = y, z = 4 }, false)
        if not ok or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
            MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.HOVER, "MCFP_HOVER_BORDER", __MCF_SCOPE.ANCHOR_TL,
                { x = w, y = h, z = 0 }, { x = x, y = y, z = 4 }, false)
        end
    end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", __MCF_SCOPE.HOVER, { x = w, y = h, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", __MCF_SCOPE.HOVER, { x = x, y = y, z = 4 })
    end
end
-- 鼠标上拿着的那一摞：图标 + 数量，跟着鼠标走。
function __MCF_SCOPE.WB.UpdateCursor()
    if not __MCF_SCOPE.Exists() then
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
        return
    end
    local cursor = __MCF_SCOPE.WB.cursor
    if cursor == nil then
        __MCF_SCOPE.DeleteOne(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR_COUNT)
        __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.CURSOR)
        return
    end
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local ok, pos = MCF_Invoke(GetMousePos)
        if ok and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    if mx == nil then return end
    local g = __MCF_SCOPE.Geometry()
    local off = 8
    local cx, cy = mx + off, my + off
    local z = 100
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.CURSOR) then
        MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.CURSOR, __MCF_SCOPE.EMPTY_SPRITE, __MCF_SCOPE.ANCHOR_TL,
            { x = g.iconSize, y = g.iconSize, z = 0 }, { x = cx, y = cy, z = z }, false)
        MCF_Invoke(AddTextControl, __MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT, "", __MCF_SCOPE.ANCHOR_BR,
            { x = g.iconSize - 2, y = g.iconSize - 2, z = z + 1 }, false, "Normal")
-- 光标控件是新建的（初始空图标）：值缓存作废，否则下面的 SetSprite 会被旧值挡住
        __MCF_SCOPE.ResetSetterCache()
    end
    __MCF_SCOPE.SetSprite("", __MCF_SCOPE.CURSOR, __MCF_SCOPE.ItemIcon(cursor.item))
    local text = ""
    local n = math.floor(tonumber(cursor.count) or 0)
    if n > 1 then text = tostring(n) end
    __MCF_SCOPE.SetText(__MCF_SCOPE.CURSOR, __MCF_SCOPE.CURSOR_COUNT, text)
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, "", __MCF_SCOPE.CURSOR, { x = g.iconSize, y = g.iconSize, z = 0 })
    end
    if type(SetControlRelativePos) == "function" then
        MCF_Invoke(SetControlRelativePos, "", __MCF_SCOPE.CURSOR, { x = cx, y = cy, z = z })
    end
end
-- 最近一次鼠标事件里 Shift 是否按着（由 _MCF_players/script.lua 传进来）
__MCF_SCOPE.WB.shiftDown = false
function __MCF_SCOPE.WB.ShiftHeld()
    return __MCF_SCOPE.WB.shiftDown == true
end
-- Shift 快速转移（补齐）
-- 数字键 1..9：把鼠标指着的背包格整摞送去快捷栏第 n 格
function __MCF_SCOPE.WB.QuickToHotbar(n, craftFirstPress)
    if not __MCF_SCOPE.WB.visible then return false end
    local actor = __MCF_SCOPE.WB.actor
    if actor == nil then return false end
    n = math.floor(tonumber(n) or 0)
    if n < 1 or n > 9 then return false end
    local hFirst, hLast = __MCF_SCOPE.P.HotbarRange()
    local target = hFirst + n - 1
    if target > hLast then return false end
    -- [Codex 2026-11-20] Number keys over the result craft directly into the chosen slot.
    local resultPos = nil
    if type(GetMousePos) == "function" then
        local ok, pos = MCF_Invoke(GetMousePos)
        if ok and type(pos) == "table" then resultPos = pos end
    end
    if resultPos and tonumber(resultPos.x) and tonumber(resultPos.y)
        and __MCF_SCOPE.WB.ResultAtPoint(tonumber(resultPos.x), tonumber(resultPos.y)) then
        if craftFirstPress == false then return true end -- [Codex 2026-11-20]
        if __MCF_SCOPE.WB.TakeResult(actor, target) then __MCF_SCOPE.WB.Refresh() end
        return true
    end
    -- [Codex 2026-11-20] A carried stack swaps with the numbered hotbar slot.
    local cursor = __MCF_SCOPE.WB.cursor
    if type(cursor) == "table" then
        local dst = __MCF_SCOPE.P.Slot(actor, target)
        local item, count, dur = dst and dst.item, dst and dst.count, dst and dst.dur
        local ench = dst and dst.ench
-- 对调双方各自带原耐久与原附魔（工具在光标 ↔ 快捷栏之间交换不回满、不掉词条）
        if not __MCF_SCOPE.P.SetSlot(actor, target, cursor.item, cursor.count, cursor.dur, cursor.ench) then return false end
        __MCF_SCOPE.WB.BroadcastSlot(actor, target)
        __MCF_SCOPE.WB.cursor = item and { item = item, count = count, dur = dur, ench = ench } or nil
        __MCF_SCOPE.WB.Refresh()
        __MCF_SCOPE.WB.UpdateCursor()
        return true
    end
    local mx, my = nil, nil
    if type(GetMousePos) == "function" then
        local ok, pos = MCF_Invoke(GetMousePos)
        if ok and type(pos) == "table" then
            mx, my = tonumber(pos.x), tonumber(pos.y)
        end
    end
    if mx == nil then return false end
    local slot = __MCF_SCOPE.WB.SlotAtPoint(mx, my)
    if slot == nil then return false end
    if slot == target then return true end  -- 已在目标格
    local src = __MCF_SCOPE.P.Slot(actor, slot)
    local dst = __MCF_SCOPE.P.Slot(actor, target)
    -- [Codex 2026-11-20] Number keys swap whole stacks, even matching items.
    if type(src) ~= "table" and type(dst) ~= "table" then return false end
    local srcItem, srcCount, srcDur = src and src.item or nil, src and src.count or 0, src and src.dur
    local dstItem, dstCount, dstDur = dst and dst.item or nil, dst and dst.count or 0, dst and dst.dur
    local srcEnch, dstEnch = src and src.ench, dst and dst.ench
-- 数字键整组对调：双方各自带原耐久与原附魔（工具交换不回满、不掉词条）
    if not __MCF_SCOPE.P.SetSlot(actor, target, srcItem, srcCount, srcDur, srcEnch) then return false end
    __MCF_SCOPE.WB.BroadcastSlot(actor, target)
    if not __MCF_SCOPE.P.SetSlot(actor, slot, dstItem, dstCount, dstDur, dstEnch) then return false end
    __MCF_SCOPE.WB.BroadcastSlot(actor, slot)
    __MCF_SCOPE.WB.Refresh()
    return true
end
