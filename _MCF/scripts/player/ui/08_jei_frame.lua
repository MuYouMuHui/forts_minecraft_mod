-- 08_jei_frame.lua —— 自 08_jei.lua 拆出（原 1805-2248 行）
-- 共享状态经全局环境表 MCF_JEI_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_JEI_ENV
local JEI = E.JEI
local LogLine = E.LogLine
local MousePos = E.MousePos
local P = E.P
local ReadBaseX = E.ReadBaseX
local SetPos = E.SetPos
local ShowCtl = E.ShowCtl
local UI = E.UI
local __MCF_SCOPE = E.__MCF_SCOPE
-- 以下为原 08_jei.lua 原文（未改动，除标注处）
function JEI.ShouldShow()
    if JEI.settings == nil or JEI.settings.enabled == false then return false end
    if UI.visible == true then return true end
    local wb = P and P.Workbench
    if type(wb) == "table" and wb.visible == true then return true end
-- 酿造台面板（modules/potions/08_brew_ui.lua）：它自己一套开关，不走 Workbench，
-- 不在这里认一下的话，右键酿造台时 JEI 不会跟着出来。
    if type(MCFPotions) == "table" and type(MCFPotions.BrewIsOpen) == "function" then
        local okBrew, open = MCF_Invoke(MCFPotions.BrewIsOpen)
        if okBrew and open == true then return true end
    end
    return JEI.StationVisible()
end
-- 跨模组查询有开销：每 10 帧最多一次
function JEI.StationVisible()
    local frame = JEI.frames or 0
    if type(JEI.stationCache) == "boolean" and (frame % 10) ~= 0 then
        return JEI.stationCache
    end
    local value = __MCF_SCOPE.CallFunctions("mcf_functions_station_visible", {})
    JEI.stationCache = (value == true)
    return JEI.stationCache
end
-- 整块显隐 -------------------------------------------------------------------
-- 关掉 JEI 就 Destroy 再重开重建，等于把几十个控件反复拆装 —— 这是这里最大的
-- 一笔开销。现在控件只在 Load 阶段建一次（建好立刻隐藏），之后开关 JEI 只是
-- ShowControl(true/false)，不再删控件。
function JEI.ControlsAlive()
    if not JEI.built then return false end
    if type(ControlExists) ~= "function" then return true end
    local ok, alive = MCF_Invoke(ControlExists, "", JEI.MASK)
    if ok ~= true then return true end
    return alive == true
end
function JEI.SetControlsVisible(on)
    if not JEI.built then return false end
    local m = JEI.M()
    local show = (on == true)
    __MCF_SCOPE.RunScreen(function()
-- 遮罩是底板，其余控件 z 更大，一起切
        ShowCtl(JEI.MASK, show)
-- 视图内的控件（标题 / 物品格 / 配方行）交给 ShowView 按当前视图决定：
-- 隐藏时这里一律先关掉，显示时 ShowView 会重新打开该开的那一批。
        ShowCtl(JEI.TITLE, false)
        ShowCtl(JEI.BACK, false)
        ShowCtl(JEI.RTITLE, false)
        ShowCtl(JEI.SEL, false)
-- ★ HL 挂根节点（FrameImpl 用根父下发绝对坐标，ShowCtl 走 MASK 父够不着它）——
-- 对错误父节点调 ShowCtl(JEI.HL, false) 会静默失败：
-- 悬浮在物品上按 E 关面板，白框会永远留在屏幕上
-- 必须用根父的 ShowControl 才关得掉。只在关闭时隐藏：
-- 打开时 HL 的显隐完全由 FrameImpl 每帧接管，避免旧位置闪一帧。
        if show ~= true and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", JEI.HL, false)
        end
        local i, b, j
        for i = 1, m.pageSize do
            ShowCtl(JEI.ITEM .. i, false)
            ShowCtl(JEI.SLOT .. i, false)
        end
        for b = 1, m.recipeRows do
            for j = 1, 9 do
                ShowCtl(JEI.RB .. b .. "_" .. j, false)
                ShowCtl(JEI.RC .. b .. "_" .. j, false)
                ShowCtl(JEI.RSB .. b .. "_" .. j, false)
            end
            ShowCtl(JEI.RARROW .. b, false)
            ShowCtl(JEI.RFLAME .. b, false)
            ShowCtl(JEI.RO .. b, false)
            ShowCtl(JEI.ROSB .. b, false)
            ShowCtl(JEI.ROC .. b, false)
            ShowCtl(JEI.RL .. b, false)
            ShowCtl(JEI.RS .. b, false)
        end
        return true
    end)
    return true
end
function JEI.Show()
    if JEI.settings == nil then JEI.ApplySettings() end
    if JEI.settings.enabled == false then return false end
    if not JEI.built or not JEI.ControlsAlive() then
        if not JEI.Build(true) then return false end
    end
    if JEI.visible == true then return true end
    JEI.visible = true
    JEI.SetControlsVisible(true)
-- 可见性一开，当前视图要重铺一遍（隐藏期间那批 ShowCtl 都被压成了 false）
    JEI.ShowView(JEI.view == "recipes" and "recipes" or "items")
    return true
end
function JEI.Hide()
    if not JEI.built then
        JEI.visible = false
        return true
    end
    JEI.HideTip()
    JEI.hover = nil
    JEI.SetControlsVisible(false)
    JEI.visible = false
-- 关面板时把"正在看哪条配方"一起清掉：站在工作台 / 熔炉旁边时 ShouldShow() 仍为
-- true，下次打开会直接回到上次那条配方 —— 看起来就是"上一个配方的 UI 没清干净"。
-- 重开回到物品列表更符合直觉（配方视图里点"< 返回"也是这个结果）。
    JEI.view = "items"
    JEI.selectedItem = nil
    JEI.rpage = 1
    return true
end
function JEI.Open()
    return JEI.Show()
end
function JEI.Close()
    return JEI.Hide()
end
-- Load 阶段：物品表 + 配方表一次取好，控件建好但立刻隐藏。
-- 之后一整局游戏不再重复取数据、不再重建控件。
function JEI.Load()
    if JEI.loaded == true then return true end
    if JEI.settings == nil then JEI.ApplySettings() end
    if JEI.settings.enabled == false then
        JEI.loaded = true
        return false
    end
    if type(AddSpriteControl) ~= "function" then return false end
    JEI.LoadItems()
    JEI.LoadRecipes()
    if not JEI.Build(true) then return false end
    JEI.loaded = true
    return true
end
local RETRY_GAP = 30
local function CanBuild()
    return (JEI.frames or 0) - (JEI.failFrame or -1e9) >= RETRY_GAP
end
local function FrameImpl(timeDelta)
    JEI.frames = (JEI.frames or 0) + 1
-- ★ 模式限定物品（床战兑换箱等）：注册发生在开局投票结算帧，晚于 JEI 的
-- 一次性快照（Load 阶段取一次、整局不再取）—— data.mcfMode 变化时重取
-- 物品表并刷新可见视图。纯 UI 本地读，无共享状态写入，不影响联机同步。
    local modeNow = (type(data) == "table") and data.mcfMode or nil
    if modeNow ~= JEI.modeSnapshot then
        JEI.modeSnapshot = modeNow
        if JEI.loaded == true then
            JEI.LoadItems()
            if JEI.visible == true and JEI.view == "items" then JEI.Refresh() end
        end
    end
-- ★ 维度物品（_MCF_nether / _MCF_end）：方块由拓展模组在自己的物理帧注册，
--   物品要等探测到方块后才挂进配置表，同样晚于 JEI 的一次性快照。
--   版本号变了就重取物品表，避免列表缺一整批（或残留没装拓展时的条目）。
    local dimRev = 0
    if type(MCFItems) == "table" and type(MCFItems.Config) == "table" then
        dimRev = tonumber(MCFItems.Config.dimItemRevision) or 0
    end
    if dimRev ~= JEI.dimItemRevision then
        JEI.dimItemRevision = dimRev
        if JEI.loaded == true then
            JEI.LoadItems()
            if JEI.visible == true and JEI.view == "items" then JEI.Refresh() end
        end
    end
-- ★ 运行期注册的物品（附魔拓展的 79 本附魔书 / 三叉戟）：同样晚于一次性快照。
--   物品系统每加一件新物品就把 itemRevision +1，这里比对到变化就重取。
--   ★ 必须**延后到列表稳定后再记**：注册是一个逐帧推进的过程（02_register 每帧
--   试一遍），每帧都会 +1。若当帧就记下版本号，下一帧又变，就会每帧重排一遍 JEI。
--   这里只在版本号连续 stableFrames 帧不变时才真正重取。
    local itemRev = 0
    if type(mcf_items_revision) == "function" then
        local okRev, value = MCF_Invoke(mcf_items_revision)
        itemRev = (okRev and tonumber(value)) or 0
    end
    if itemRev ~= JEI.itemRevSeen then
        JEI.itemRevSeen = itemRev
        JEI.itemRevStable = 0
    else
        JEI.itemRevStable = (tonumber(JEI.itemRevStable) or 0) + 1
    end
    if JEI.itemRevStable == 24 and itemRev ~= (tonumber(JEI.itemRevApplied) or -1) then
        JEI.itemRevApplied = itemRev
        if JEI.loaded == true then
            JEI.LoadItems()
-- ★ 图标 / 名称 / 简介表也要一起重灌：JEI.Refresh 只按 JEI.items 画格子，
--   实际贴图名来自 UI.itemSprites（SyncItemSprites 灌入）。只重取列表不重灌这两张表，
--   新出现的附魔书在格子里就是空图 + 显示原始 id。
            if type(__MCF_SCOPE.SyncItemSprites) == "function" then
                MCF_Invoke(__MCF_SCOPE.SyncItemSprites)
            end
            if JEI.visible == true and JEI.view == "items" then JEI.Refresh() end
        end
    end
-- 第一步：进显示帧后先把 JEI 列表初始化好（控件建出来但保持隐藏）。
-- 之后每一帧都只是可见性切换，不再取数据、不再建控件。
    if JEI.loaded ~= true then
        if not CanBuild() then return end
        if not JEI.Load() then
            JEI.failFrame = JEI.frames
            return
        end
        JEI.failFrame = nil
    end
    local want = JEI.ShouldShow()
    if want and not JEI.visible then
        if not JEI.ControlsAlive() then
-- 控件被引擎清掉了（换分辨率 / 界面重载 / 切场景）：重建一次，仍然先隐藏
            if not CanBuild() then return end
            if not JEI.Build(true) then
                JEI.failFrame = JEI.frames
                return
            end
            JEI.failFrame = nil
        end
        JEI.Show()
        if JEI.visible ~= true then
            JEI.failFrame = JEI.frames
            return
        end
    elseif not want and JEI.visible then
        JEI.Hide()
        return
    end
    if not JEI.visible then return end
    if type(JEI.RefreshGlint) == "function" then
        JEI.RefreshGlint(timeDelta)
    end
    local m = JEI.M()
    local sw = JEI.ScreenW()
    if sw ~= JEI.sw then
        JEI.sw = sw
        JEI.baseX = sw - m.margin - m.width
    end
-- 每 10 帧用遮罩的真实坐标校正一次（缩放窗口 / 工作台界面下探针缺失都能兜住）
    if (JEI.frames % 10) == 0 then
        local bx = ReadBaseX()
        if bx ~= nil and bx ~= JEI.baseX then JEI.baseX = bx end
    end
    local mx, my = MousePos()
    if mx == nil then return end
    local kind, item = JEI.HitAt(mx, my)
-- 悬停高亮（物品视图 + 配方视图）：白框挂根节点（JEI.HL_Z=8，盖过面板子树、
-- 压在提示框 z=10 之下），每帧用 PanelRect 换算**绝对屏幕坐标**自愈对齐 ——
-- 与背包 ShowHoverRect 同款结构。配方视图的命中矩形与 JEI.HitAt 的 recipes
-- 分支用同一组派生值（rstep / blockH / rosx / rosy），改一处两边都要对上。
    local hlX, hlY = nil, nil
    if JEI.view == "items" then
-- 按"位置"命中，不看格子里有没有物品：末页不满的空白格子也要亮
-- （与背包 / 站台的悬浮口径一致）。col/row 越界自然过滤标题条。
        local x, y = JEI.PanelRect()
        local col = math.floor((mx - x - m.padX) / m.cell)
        local row = math.floor((my - y - m.titleH) / m.cell)
        if col >= 0 and col < m.cols and row >= 0 and row < m.rows then
            local idx = row * m.cols + col + 1
            hlX = m.padX + ((idx - 1) % m.cols) * m.cell
            hlY = m.titleH + math.floor((idx - 1) / m.cols) * m.cell
        end
    else
-- 配方视图：每页 recipeRows 条配方，各带 3x3 格 + 产物格
        local x, y = JEI.PanelRect()
        local lx, ly = mx - x, my - y
        for b = 1, m.recipeRows do
            local by = m.titleH + (b - 1) * m.blockH + 6
            for j = 1, 9 do
                local cx = m.padX + ((j - 1) % 3) * m.rstep
                local cy = by + math.floor((j - 1) / 3) * m.rstep
                if lx >= cx and lx < cx + m.rstep and ly >= cy and ly < cy + m.rstep then
                    hlX, hlY = cx, cy
                end
            end
            if lx >= m.rosx and lx < m.rosx + m.cell
                and ly >= by + m.rosy and ly < by + m.rosy + m.cell then
                hlX, hlY = m.rosx, by + m.rosy
            end
        end
    end
    if hlX ~= nil then
-- HL 挂根节点：直接用根父下发绝对坐标（SetPos/ShowCtl 助手走 MASK 父，用不得）
        local px, py = JEI.PanelRect()
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, "", JEI.HL,
                { x = px + hlX, y = py + hlY, z = (JEI.HL_Z or 8) })
        end
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", JEI.HL, true)
        end
    elseif JEI.hover ~= nil then
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", JEI.HL, false)
        end
    end
    JEI.hover = hlX
-- 提示：换目标时整块重建文字，之后每帧只挪底板。
-- hint 按**格子列**算（第 5 列起贴到鼠标左边展开）：方向只影响坐标，
-- 所以换列、同列内移动都是同一个动作 —— 挪底板。只有框不存在时才重建。
    local hint = nil
    if JEI.settings.tooltips ~= false and type(item) == "string" then
        hint = JEI.TipHint()
        if JEI.tipFor ~= item then
            JEI.ShowTip(item, JEI.ItemLabel(item), JEI.ItemDesc(item), mx, my, nil, hint)
        elseif JEI.TipFollow(mx, my, hint) == false then
            JEI.ShowTip(item, JEI.ItemLabel(item), JEI.ItemDesc(item), mx, my, nil, hint)
        end
    elseif JEI.tipFor ~= nil then
        JEI.HideTip()
    end
end
function JEI.OnFrame(timeDelta)
    if type(JEI.settings) ~= "table" or JEI.settings.enabled == false then return false end
    MCF_Invoke(__MCF_SCOPE.RunScreen, function()
        FrameImpl(timeDelta)
        return true
    end)
    return true
end
-- 作弊模式 -------------------------------------------------------------------
-- 权限门槛（需求原文"单人和沙盒模式下或启用模组3776674378"）：当前模式命中
-- cheatModes 名单（单人 Skirmish / 沙盒 Sandbox），或装了 cheatMod 指定的
-- 工坊模组（多人局靠它解锁）。与 script/02_world_api.lua 的
-- McfDebugKeysAllowed() 同一套语义，但不共用那份实现——那边管调试按键、
-- 这边管 JEI 取物，条件以后各自演化互不牵连。
-- 注意：这里只判"权限"，**不含开关状态**——开关在 JEI.cheatOn（见 CheatActive），
-- 别把 settings.cheat 的判断加回来，否则 Ctrl+J 永远开不起来。
function JEI.CheatAllowed()
    local s = JEI.settings or JEI.ApplySettings()
    local mode = nil
    if type(GetGameMode) == "function" then
        local ok, value = MCF_Invoke(GetGameMode)
        if ok then mode = value end
    end
    if mode ~= nil then
        local modes = type(s.cheatModes) == "table" and s.cheatModes or {}
        for i = 1, #modes do
            if modes[i] == mode then return true end
        end
    end
    local modId = (type(s.cheatMod) == "string" and s.cheatMod ~= "")
        and s.cheatMod or "3776674378"
    if type(ModActive) == "function" then
        local ok, active = MCF_Invoke(ModActive, modId)
        if ok and active == true then return true end
    end
    return false
end
-- 开关状态（JEI.cheatOn）：nil = 还没初始化，首次使用时从 settings.cheat 取
-- 配置默认。生效 = 开关打开 **且** 权限（JEI.CheatAllowed）满足，缺一不可——
-- 所以联机没装解锁模组时，就算开关开着也拿不了东西。
function JEI.CheatActive()
    if JEI.cheatOn == nil then
        local s = JEI.settings or JEI.ApplySettings()
        JEI.cheatOn = (s.cheat == true)
    end
    return JEI.cheatOn == true and JEI.CheatAllowed()
end
-- 游戏内开关（Ctrl+J，scripts/input.lua 调）：返回新的开关状态；权限不满足
-- 返回 nil（调用方据此弹拒绝提示，状态不动）。
function JEI.ToggleCheat()
    if JEI.cheatOn == nil then JEI.CheatActive() end
    if JEI.CheatAllowed() ~= true then return nil end
    JEI.cheatOn = not (JEI.cheatOn == true)
    if JEI.settings and JEI.settings.debug then
        LogLine("cheat toggled -> " .. tostring(JEI.cheatOn))
    end
    return JEI.cheatOn == true
end
-- 每局开局重置（script/02_world_api.lua 的 Update 第 1 帧调）：回到配置默认。
-- 需求"不是默认开启"按局生效——上一局开过，这一局也是关的。
function JEI.ResetCheat()
    JEI.cheatOn = nil
end
-- 作弊取物：shift = 拿一组（按该物品的堆叠上限；工具 / 护具上限 1 就只拿 1 个）。
-- 发放走 mcf_players_give（同环境全局，modules/players/script/07_input.lua）：
-- 解析当前操控人物、优先快捷栏入包、广播变化格子并刷新背包 UI，联机时其它端
-- 靠格子广播幂等对账。背包满时实际加入数量会少于请求数量。
-- 返回实际加入的数量（0 = 一件都没塞进去，多半是背包满了）。
function JEI.CheatGive(item, shift)
    if type(item) ~= "string" or item == "" then return 0 end
    local count = 1
    if shift == true then
        local max = 64
        if type(P.MaxStackOf) == "function" then max = tonumber(P.MaxStackOf(item)) or 64 end
        count = math.max(1, math.floor(max))
    end
    local added = 0
    if type(mcf_players_give) == "function" then
        local ok, ret = MCF_Invoke(mcf_players_give, item, count)
        if ok and type(ret) == "table" then added = tonumber(ret.added) or 0 end
    elseif type(MCF_CallScript) == "function" then
-- 兜底：全局接口还没挂上（加载时序）就走跨脚本通道，别让点击静默无效
        local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), nil,
            "mcf_players_give", { item, count })
        if ok and type(ret) == "table" then added = tonumber(ret.added) or 0 end
    end
    if JEI.settings and JEI.settings.debug then
        LogLine(string.format("cheat give %s x%d (want %d, shift=%s)",
            tostring(item), added, count, tostring(shift == true)))
    end
    return added
end
-- 交互 -----------------------------------------------------------------------
-- 配方视图仍然是"整页翻"：一页 2 条配方、每条占一大块，逐行滚没有意义。
-- 物品列表改成逐行滚动（见下面的 JEI.ScrollRows）。
local function SetPage(delta)
    local m = JEI.M()
    if JEI.view ~= "recipes" then return false end
    local pages = math.max(1, math.ceil(#(JEI.recipes or {}) / m.recipeRows))
    local p = (JEI.rpage or 1) + delta
    if p < 1 then p = pages end
    if p > pages then p = 1 end
    if p == JEI.rpage then return false end
    JEI.rpage = p
    JEI.RefreshRecipes()
    return true
end
-- 物品列表逐行滚动：rows > 0 = 往后看（列表往下走），rows < 0 = 往前看。
-- 一步滚 rows * cols 件；到顶 / 到底夹住、不环绕 —— 滚到头就停，不会突然跳回另一头。
function JEI.ScrollRows(pages)
    local m = JEI.M()
-- pages 传的是**页数**（WHEEL_PAGES = 1），一页 = pageSize 个格子。
-- 旧实现是 rows * cols（一次 2 行），滚动位置会停在半页上，
-- 页号和画面内容对不上。这里直接按整页步进。
    local step = math.floor(tonumber(pages) or 0) * m.pageSize
    if step == 0 then return false end
    local before = JEI.ClampTop()
    JEI.top = before + step
    local after = JEI.ClampTop()
    if after == before then return false end
    JEI.hover = nil
-- 高亮框挂根节点（FrameImpl 用根父下发绝对坐标），这里也必须用根父才关得掉
    if type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, "", JEI.HL, false)
    end
    JEI.Refresh()
    return true
end
-- 滚轮 -----------------------------------------------------------------------
-- ★ 方向：引擎把滚轮方向放在 down 里 —— true = 向下滚，false = 向上滚。
-- 向下滚 = 下一页，向上滚 = 上一页，不环绕。
-- ★ 用户要求：整页翻，不再逐行滚。一次滚轮直接换一整页（pageSize 个格子），
--   这样滚动条位置和"第 N 页 / 共 M 页"的页号严格一一对应，不会出现"滚了半页"。
-- ScrollRows 保留原签名（行数），传进来的是页数，内部乘 cols 转成"行"。
local WHEEL_PAGES = 1
function JEI.HandleWheel(downward)
    if not JEI.visible then return false end
    local mx, my = MousePos()
    if mx == nil or not JEI.HitPanel(mx, my) then return false end
    local forward = (downward == true)
    if JEI.view == "recipes" then
        SetPage(forward and 1 or -1)
    else
        JEI.ScrollRows(forward and WHEEL_PAGES or -WHEEL_PAGES)
    end
    return true
end
function JEI.HandleMouse(key, down, shift)
    if not JEI.visible then return false end
    local mx, my = MousePos()
    if mx == nil or not JEI.HitPanel(mx, my) then return false end
-- 按住鼠标时引擎会连发一整串 down（同一串重复 down，见 _MCF_actors 的
-- vitals/08_shield.lua 注释）。取物（作弊模式左键）/ 切页这些
-- 一次性动作只认"按下沿"：不认的话长按左键会把物品一口气刷满，
-- 长按右键会把页签疯狂翻。
    local isPress = true
    local isLeft = (key == "left mouse" or key == "mouse left")
    local isRight = (key == "right mouse" or key == "mouse right")
    if down ~= true then
        if isLeft then JEI.leftHeld = false end
        if isRight then JEI.rightHeld = false end
        return true
    end
    if isLeft then
        isPress = (JEI.leftHeld ~= true)
        JEI.leftHeld = true
    elseif isRight then
        isPress = (JEI.rightHeld ~= true)
        JEI.rightHeld = true
    end
    if isPress ~= true then return true end
    local cheat = JEI.CheatActive()
    if key == "right mouse" or key == "mouse right" then
        if JEI.view == "recipes" then
            if cheat then
-- 作弊模式：右键配方格 = 钻进那个物品的配方（和物品页右键同语义）；
-- 右键空白处 / 标题栏仍 = 回物品列表（保持原行为）
                local kind, cell = JEI.HitAt(mx, my)
                if kind == "cell" and type(cell) == "string" then
                    JEI.SelectItem(cell)
                else
                    JEI.ShowView("items")
                end
            else
                JEI.ShowView("items")
            end
            return true
        end
        if cheat then
-- 物品页右键：打开该物品的配方表。普通模式列表页右键无动作（保持原样）
            local kind, item = JEI.HitAt(mx, my)
            if kind == "item" and type(item) == "string" then
                JEI.SelectItem(item)
            end
        end
        return true
    end
-- Forts 传下来的键名是 "mouse left" / "mouse right"，历史上这里只认 "left mouse"，
-- 于是左键在 JEI 面板内被判定成"不是左键"直接 return —— 点物品永远没反应、
-- 配方页永远打不开。两种写法都认。
    if key ~= "left mouse" and key ~= "mouse left" then return true end
    local kind, item = JEI.HitAt(mx, my)
    if kind == "back" then
        JEI.ShowView("items")
    elseif kind == "item" then
-- 作弊模式左键 = 取物（拿 1 个 / Shift 拿一组）；普通模式 = 看配方
        if cheat then JEI.CheatGive(item, shift) else JEI.SelectItem(item) end
    elseif kind == "cell" and type(item) == "string" then
        if cheat then JEI.CheatGive(item, shift) else JEI.SelectItem(item) end
    end
    return true
end
JEI.ApplySettings()
JEI.visible = false
JEI.built = false
JEI.loaded = false
JEI.view = "items"
JEI.top = 1
JEI.rpage = 1
JEI.items = {}
-- 模式物品快照标记：记录上次取物品表时的 data.mcfMode，变化时重取（见 FrameImpl）
JEI.modeSnapshot = nil
JEI.recipes = {}
JEI.craftList = {}
JEI.smeltList = {}
JEI.flatCraft = false
JEI.flatSmelt = false
JEI.tipLines = {}
JEI.tipAnchor = nil
JEI.selectedItem = nil
JEI.frames = 0
JEI.failFrame = nil
-- 作弊模式开关状态：nil = 未初始化（首次 CheatActive 时从 settings.cheat 取默认）
JEI.cheatOn = nil
