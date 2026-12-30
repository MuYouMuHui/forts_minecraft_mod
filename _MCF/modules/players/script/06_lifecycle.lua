-- lifecycle：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
-- 弓诊断日志（与 scripts/player/vitals/07_ranged.lua 的 RLog 同一前缀）
local function BowLog(evt, msg)
    if MCFActors ~= nil and type(MCFActors.Settings) == "table"
        and type(MCFActors.Settings.Ranged) == "table"
        and MCFActors.Settings.Ranged.Diag == false then
        return
    end
    local tail = ""
    if msg ~= nil and tostring(msg) ~= "" then tail = " | " .. tostring(msg) end
    local line = "[MCF.Ranged][bow] " .. tostring(evt) .. tail
-- 通道回退：MCFLog（有中文/宽串处理）→ LogToFile → Log
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok, ret = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok and ret ~= false then return end
    end
    if type(LogToFile) == "function" then
        local ok, ret = MCF_Invoke(LogToFile, line)
        if ok and ret ~= false then return end
    end
    if type(Log) == "function" then MCF_Invoke(Log, line) end
end
-- 是否有任何 MCF 功能界面开着。
-- 主判据是 MCFPlayers.UIState 的引用计数（界面打开时 Acquire，关闭时 Release，
-- 背包 "inventory" / 工作台 "workbench" / 世界侧功能方块 "station" 都登记）；
-- UIState.Apply 已经据此关掉了引擎的镜头控制，但**模组自己的滚轮缩放**
-- 绕过了引擎镜头控制（直接 SetNamedScreenByZoom 写相机），所以要在这里单独挡。
-- 后面几项是兜底：皮肤面板不登记引用计数，另外万一某个面板漏了 Acquire，
-- 直接问控件状态也能兜住。
local function AnyPanelOpen()
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.AnyOpen) == "function" then
        local ok, open = MCF_Invoke(MCFPlayers.UIState.AnyOpen)
        if ok and open == true then return true end
    end
-- 皮肤面板（和本脚本同一个模块上下文，直接读 State，不用跨模组）
    local skin = __MCF_SCOPE.State.skinPanel
    if type(skin) == "table" and skin.visible == true then return true end
    if MCFPlayers ~= nil then
        if MCFPlayers.UI ~= nil and type(MCFPlayers.UI.IsOpen) == "function" then
            local ok, open = MCF_Invoke(MCFPlayers.UI.IsOpen)
            if ok and open == true then return true end
        end
        if MCFPlayers.Workbench ~= nil
            and type(MCFPlayers.Workbench.IsVisible) == "function" then
            local ok, open = MCF_Invoke(MCFPlayers.Workbench.IsVisible)
            if ok and open == true then return true end
        end
        if MCFPlayers.UI ~= nil
            and type(MCFPlayers.UI.CallFunctions) == "function" then
-- 跨模组查询失败（世界侧没加载 / 团队未定）时返回 nil，当作没开
            local open = MCFPlayers.UI.CallFunctions(
                "mcf_functions_station_visible", {})
            if open == true then return true end
        end
    end
    return false
end
-- MSF 设置面板是否开着（bridge 每 5 物理帧轮询过的缓存值，读它零开销）
local function MSFPanelOpen()
    if MCF_MSF ~= nil and type(MCF_MSF.PanelOpen) == "function" then
        local ok, open = MCF_Invoke(MCF_MSF.PanelOpen)
        return ok and open == true
    end
    return false
end
-- 奔跑切换：左右 Shift / Ctrl 按下沿立即切换，抬起只清记录
local MOD_TAP_KEYS = {
    ["left shift"] = true, ["right shift"] = true,
    ["left control"] = true, ["right control"] = true,
}
-- 按住中的奔跑键 -> 最近一次按下所在帧（Control.Clear 会一起清）
local MOD_TAP_PENDING = {}
if type(__MCF_SCOPE.Control) == "table"
    and type(__MCF_SCOPE.Control.SprintTapPending) == "table" then
    MOD_TAP_PENDING = __MCF_SCOPE.Control.SprintTapPending
end
-- 两串 down 的最大间隔（帧）：按住连发的间隔很短；超过它说明上一次抬起丢了（失焦），当作重新按下
local SPRINT_REPEAT_GAP = 30
-- 当前是否处于"切换奔跑"模式（config/control.lua 的 sprintMode）
local function SprintToggleMode()
    local cfg = __MCF_SCOPE.Config
    return not (type(cfg) == "table" and cfg.sprintMode == "hold")
end
-- 记下这根奔跑键最近一次按下；返回 true = 新的一次按下（不是按住连发）
local function SprintKeyFresh(key)
    local frame = math.floor(tonumber(__MCF_SCOPE.State.sharedFrame) or 0)
    local last = MOD_TAP_PENDING[key]
    MOD_TAP_PENDING[key] = frame
    if type(last) ~= "number" then return true end
    return (frame - last) >= SPRINT_REPEAT_GAP
end
-- 奔跑能否切换：切换模式 / 无面板 / 操控人物存活且未倒地
local function SprintCanToggle()
    if not SprintToggleMode() then return false end
    if AnyPanelOpen() then return false end
    local me = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(me) or me.vitalsDown == true then return false end
    return true
end
-- 切换奔跑并回报：返回 true = 这一次按键真的切换了
local function SprintToggle()
    local Control = __MCF_SCOPE.Control
    if type(Control) ~= "table" or type(Control.ToggleSprint) ~= "function" then return false end
    local ok, on = MCF_Invoke(Control.ToggleSprint)
    if ok ~= true then return false end
    __MCF_SCOPE.LogFile("sprint " .. ((on == true) and "on" or "off"))
    return true
end
-- 修饰键按下沿切换奔跑；返回 true = 这次按下切换过（自定义奔跑键不再重复切）
-- 修饰键本身不吞：Shift 还要用于背包快速转移，Ctrl 还要用于组合键
local function TrackSprintTap(key, down)
    if MOD_TAP_KEYS[key] ~= true then return false end
    if down ~= true then
        MOD_TAP_PENDING[key] = nil
        return false
    end
    if not SprintKeyFresh(key) then return false end
    if not SprintCanToggle() then return false end
    return SprintToggle()
end
function MCFActors.OnKey(key, down)
-- Editor：整套脚本停摆，一个键都不吃
    if __MCF_SCOPE.ScriptDisabled() then return false end
    if type(key) ~= "string" then return false end
    -- [Codex 2026-11-20] A held number key can craft at most once until released.
    local craftDigit = tonumber(key)
    local craftFirstPress = true
    if craftDigit and craftDigit == math.floor(craftDigit) and craftDigit >= 1 and craftDigit <= 9 then
        local held = __MCF_SCOPE.State.craftNumberHeld or {}
        __MCF_SCOPE.State.craftNumberHeld = held
        craftFirstPress = held[craftDigit] ~= true
        held[craftDigit] = down == true or nil
    end
-- Shift / Ctrl 按下即切换奔跑：必须在所有派发前处理
    TrackSprintTap(key, down)
-- append 模式的"追加键"（人物一路）：攻击 / 进食 / 举盾 / 奔跑 / 快捷栏 / 缩放。
-- 做的是**键名翻译**，不改下面任何一条既有分支：
-- 把"放置方块"绑到 F，按 F 就等于按了一次右键，原逻辑原样走一遍。
-- 这样改键只是"多一个等价入口"，不会和原键产生两套并行逻辑。
    local KBExtra = Grid ~= nil and Grid.Keybinds or nil
    if KBExtra ~= nil and type(KBExtra.AltActionOf) == "function" then
        local alt = KBExtra.AltActionOf(key, "player", down)
        if alt ~= nil then
            local native = type(alt.native) == "string" and alt.native or ""
            if alt.id == "sprint" then
-- 奔跑绑在左右 Shift / Ctrl 上：切换已由上面的修饰键分支负责，这里既不能重复切也不能吞键
-- （吞掉会让 ctrlDown / shiftDown 停在按下态，组合键与背包快速转移一起失灵）
-- 绑在 Alt 等其它修饰键上的奔跑仍由这里按下沿切换
                if alt.isModifier == true
                    and MOD_TAP_KEYS[string.lower(key)] == true then
                    -- [Codex 2026-11-20] Continue to the held-key bookkeeping below.
                elseif down == true then
-- 自定义奔跑键同样只认按下沿：引擎按住会连发 down
                    if SprintKeyFresh(key) and SprintCanToggle() then SprintToggle() end
                else
                    MOD_TAP_PENDING[key] = nil
                end
                if not (alt.isModifier == true and MOD_TAP_KEYS[string.lower(key)] == true) then
                    return true
                end
            elseif native ~= "" then
-- 有等价原生键（左键 / 右键 / Shift）：翻译后继续走下面的原分支
                key = native
            elseif alt.id == "hotbar" then
-- 快捷栏没有等价的单个原生键：按一次 = 切到下一格
                if down == true then
                    local hb = (MCFPlayers ~= nil and MCFPlayers.UI ~= nil)
                        and MCFPlayers.UI.Hotbar or nil
                    if type(hb) == "table" and type(hb.Select) == "function" then
                        local slots = 9
                        if type(hb.settings) == "table" then
                            slots = math.floor(tonumber(hb.settings.slots) or 9)
                        end
                        local cur = math.floor(tonumber(hb.selected) or 1)
                        local nextSlot = cur + 1
                        if nextSlot > slots then nextSlot = 1 end
                        MCF_Invoke(hb.Select, nextSlot)
                    end
                end
                return true
            elseif alt.id == "zoom" then
-- 缩放没有等价的单个原生键：按住拉近，松开还原
                local cam = (type(MCFActors) == "table") and MCFActors.Camera or nil
                if type(cam) == "table" and type(cam.HoldZoom) == "function" then
                    MCF_Invoke(cam.HoldZoom, down == true)
                end
                return true
            end
        end
    end
-- 记 Ctrl 状态（引擎把修饰键当独立按键送进来）
    if key == "left control" or key == "right control" then
        __MCF_SCOPE.State.ctrlDown = (down == true)
-- 按住奔跑模式也认 Ctrl，所以按状态要一并记进 Control.held
        if type(__MCF_SCOPE.Control) == "table"
            and type(__MCF_SCOPE.Control.SetKey) == "function" then
            __MCF_SCOPE.Control.SetKey(key, down)
        end
        return false
    end
-- 记 Shift 状态：背包里 Shift+点击 = 快速转移
    if key == "left shift" or key == "right shift" then
        if down == true then
            __MCF_SCOPE.State.shiftDown = true
        else
-- 左右 Shift 要都松开才算松开
            __MCF_SCOPE.State.shiftDown = false
        end
-- 不 return：下面 WASD 分支还要把 Shift 记进 Control（奔跑用）
    end
-- 绑定层：可改键的动作统一走 Grid.Keybinds（缺装时回落到下面的配置键名）
    local KB = Grid.Keybinds
    local function BindHit(id)
        return KB ~= nil and type(KB.Match) == "function" and KB.Match(id, key, down)
    end
    local function BindHitAny(id)
        return KB ~= nil and type(KB.MatchAny) == "function" and KB.MatchAny(id, key)
    end
-- 奔跑模式切换（默认 Alt+B）：在"按下切换"和"按住奔跑"之间互换
    if BindHit("run_mode") then
        if down == true and type(__MCF_SCOPE.Actors) == "table"
            and type(__MCF_SCOPE.Actors.ToggleSprintMode) == "function" then
            MCF_Invoke(__MCF_SCOPE.Actors.ToggleSprintMode)
        end
        return true
    end
-- 锁定 / 解锁"游戏操控"：Ctrl+L
    if BindHit("camlock") or (key == __MCF_SCOPE.Config.keyCameraLock
        and __MCF_SCOPE.State.ctrlDown == true) then
        if down == true then
            local UIState = (MCFPlayers ~= nil) and MCFPlayers.UIState or nil
            if type(UIState) == "table"
                and type(UIState.ToggleUserLock) == "function" then
                local okT, locked = MCF_Invoke(UIState.ToggleUserLock)
                if okT and type(LogToFile) == "function" then
-- 日志精简：这是按键流水，只写 log.txt
                    MCF_Invoke(LogToFile, "[MCF.Players] camera controls "
                        .. (locked == true and "locked" or "unlocked"))
                end
                if okT == true then
-- ★ 这条回执以前走 U.ToWide + LogW：ToWide 产出的是 UTF-16LE 普通字符串，
--   不是引擎的 lua_WChar*，LogW 直接 bad argument #1（日志里那行 [MCF.Invoke]）；
--   随后降级成 ASCII 又把中文整串变成 '?' —— 实机就是"按 Ctrl+L 满屏乱码"。
--   中文只能走**宽字面量** L"..."，交给 MCFLog.Write（内部自动分派 WriteWide）；
--   拿不到宽出口时才退回英文 ASCII，绝不再把中文塞进窄接口。
                    local U = (type(Grid) == "table") and Grid.Utils or nil
                    local written = false
                    local LOG = (type(MCFLog) == "table") and MCFLog or nil
                    if LOG ~= nil and type(LOG.Write) == "function" then
                        if locked == true then
                            written = (MCF_Invoke(LOG.Write, "",
                                L"[MCF] 游戏操控已锁定：镜头跟随人物（再按 Ctrl+L 解锁）") == true)
                        else
                            written = (MCF_Invoke(LOG.Write, "",
                                L"[MCF] 游戏操控已解锁：镜头交还给你，可自由缩放 / 平移（再按 Ctrl+L 锁定）") == true)
                        end
                    end
                    if not written then
                        local en = (locked == true)
                            and "game controls locked: camera follows your actor (Ctrl+L to unlock)"
                            or "game controls unlocked: camera handed back to you (Ctrl+L to lock)"
                        if type(U) == "table" and type(U.LogBoth) == "function" then
                            written = (MCF_Invoke(U.LogBoth, en) == true)
                        end
                        if not written and type(Log) == "function" then
                            MCF_Invoke(Log, "[MCF] " .. en)
                        end
                    end
                end            end
        end
-- 无论按下还是松开都吞掉：Ctrl+L 不该落到任何其它分支（比如丢东西）
        return true
    end
-- 自杀快捷键：Ctrl+K 连按 3 次（警告 -> 确认 -> 执行）
    if BindHit("suicide") or (key == __MCF_SCOPE.Config.keySuicide
        and __MCF_SCOPE.State.ctrlDown == true) then
        if down == true then
            MCF_Invoke(__MCF_SCOPE.Actors.HandleSuicideKey)
        end
        return true
    end
-- 死亡观战：倒地时 A / D = 切换跟踪目标（吃掉这次按键，别让它去移动尸体）
    if MCFPlayers ~= nil and MCFPlayers.Spectate ~= nil
        and type(MCFPlayers.Spectate.OnKey) == "function" then
        local okSpect, consumed = MCF_Invoke(MCFPlayers.Spectate.OnKey, key, down)
        if okSpect and consumed == true then return true end
    end
    if down == true and __MCF_SCOPE.State.ctrlDown ~= true
        and MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
        local uiOpen = MCFPlayers.UI.visible == true
        if not uiOpen and type(MCFPlayers.UI.IsOpen) == "function" then
            local okOpen, isOpen = MCF_Invoke(MCFPlayers.UI.IsOpen)
            if okOpen then uiOpen = isOpen == true end
        end
        -- 酿造台面板开着时数字键归它：和工作台一样把鼠标指着的那摞送去快捷栏
        if not uiOpen and type(MCFPotions) == "table"
            and type(MCFPotions.BrewIsOpen) == "function" then
            local okBrew, brewOpen = MCF_Invoke(MCFPotions.BrewIsOpen)
            if okBrew and brewOpen == true then
                local n = tonumber(key)
                if n ~= nil then
                    n = math.floor(n)
                    if n >= 1 and n <= 9 then
                        if type(MCFPotions.BrewQuickToHotbar) == "function" then
                            MCF_Invoke(MCFPotions.BrewQuickToHotbar, n, craftFirstPress)
                        end
                        return true
                    end
                end
            end
        end
        if uiOpen then
            local n = tonumber(key)
            if n ~= nil then
                n = math.floor(n)
                if n >= 1 and n <= 9 then
                    local okQuick, moved = MCF_Invoke(MCFPlayers.UI.QuickToHotbar, n, craftFirstPress)
                    if type(LogToFile) == "function" then
-- 日志精简：这是按键流水（每次按 1..9 都打），
-- 降为仅写 log.txt；只有 error 分支继续走控制台。
                        if not okQuick then
                            if type(Log) == "function" then
                                MCF_Invoke(Log, "[MCF.Players] quick-to-hotbar error: "
                                    .. tostring(moved))
                            end
                        else
                            local why = MCFPlayers.UI.lastQuickResult
                            if moved == true then
                                MCF_Invoke(LogToFile, "[MCF.Players] quick-to-hotbar moved"
                                    .. " slot " .. tostring(n))
                            else
                                MCF_Invoke(LogToFile, "[MCF.Players] quick-to-hotbar skipped"
                                    .. " slot " .. tostring(n)
                                    .. " reason " .. tostring(why or "unknown"))
                            end
                        end
                    end
                    return true  -- 背包开着时数字键一律由背包消费
                end
            end
        end
    end
    if down == true and __MCF_SCOPE.State.ctrlDown ~= true
        and MCFPlayers ~= nil and MCFPlayers.Workbench ~= nil
        and MCFPlayers.Workbench.visible == true
        and type(MCFPlayers.Workbench.QuickToHotbar) == "function" then
        local n = tonumber(key)
        if n ~= nil then
            n = math.floor(n)
            if n >= 1 and n <= 9 then
                local okQuick, moved = MCF_Invoke(MCFPlayers.Workbench.QuickToHotbar, n, craftFirstPress)
                if not okQuick and type(Log) == "function" then
                    MCF_Invoke(Log, "[MCF.Players] bench QuickToHotbar failed: "
                        .. tostring(moved))
                end
                if okQuick then return true end
            end
        end
    end
-- 数字键 1..9：快捷栏选格（Ctrl+数字留给游戏编队）
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
        and type(MCFPlayers.UI.Hotbar) == "table"
        and type(MCFPlayers.UI.Hotbar.OnKey) == "function" then
        local handled = MCFPlayers.UI.Hotbar.OnKey(key, down, __MCF_SCOPE.State.ctrlDown)
        if handled then return true end
    end
-- 背包打开时，鼠标左/右键全部交给背包：拿起 / 放下 / 合并 / 交换。
    if key == "mouse left" or key == "mouse right" then
-- 先把鼠标键的真实状态记下来：面板打开时这次 up 会被 UI 吞掉，
-- 弓只能靠这张表判断"玩家是不是真的松手了"（见 07_ranged 的 MouseRightHeld）。
        if key == "mouse right" then
            __MCF_SCOPE.Control.SetKey(key, down)
        end
-- 面板开着时松手 = 取消拉弓：面板里不放箭，也避免弓卡在拉满状态。
-- 不 return：UI 还要处理它自己的拖动结算。
        if key == "mouse right" and down == false and AnyPanelOpen() then
            local vitals = (MCFPlayers ~= nil) and MCFPlayers.Vitals or nil
            if type(vitals) == "table" and type(vitals.IsDrawing) == "function"
                and type(vitals.BowCancel) == "function" then
                local okDraw, drawing = MCF_Invoke(vitals.IsDrawing, __MCF_SCOPE.State.controlled)
                if okDraw and drawing == true then
                    MCF_Invoke(vitals.BowCancel, "panel-release")
                end
            end
        end
        if __MCF_SCOPE.State.mouseDiag ~= true
            and MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and MCFPlayers.UI.visible == true then
            __MCF_SCOPE.State.mouseDiag = true
            local mx, my = nil, nil
            if type(GetMousePos) == "function" then
                local okPos, pos = MCF_Invoke(GetMousePos)
                if okPos and type(pos) == "table" then
                    mx, my = pos.x, pos.y
                end
            end
            __MCF_SCOPE.LogFile("[DIAG] ui mouse key=" .. tostring(key)
                .. " down=" .. tostring(down)
                .. " mx=" .. tostring(mx) .. " my=" .. tostring(my)
                .. " getMousePos=" .. tostring(type(GetMousePos)))
        end
-- 自然村民交易面板：模态优先（先于商店 / JEI / 背包 / 攻击）
        if type(MCFVillagers) == "table" and type(MCFVillagers.HandleMouse) == "function" then
            local okTrade, tradeHandled = MCF_Invoke(MCFVillagers.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if okTrade and tradeHandled == true then return true end
        end
-- 血月筑城商店面板：模态优先（与床战商店同一位置，背包开着时也能点击商品）
        if type(Grid) == "table" and type(Grid.BloodmoonShop) == "table"
            and type(Grid.BloodmoonShop.HandleMouse) == "function" then
            local okBmShop, bmShopHandled = MCF_Invoke(Grid.BloodmoonShop.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if okBmShop and bmShopHandled == true then return true end
        end
-- 起床战争商店面板：模态优先（先于 JEI / station / 背包 / 攻击）
-- 只在鼠标命中面板并消费了这次输入时吞键；面板外一律放行，不改原有分支顺序。
        if MCFPlayers ~= nil and MCFPlayers.Shop ~= nil
            and type(MCFPlayers.Shop.HandleMouse) == "function" then
            local okShop, shopHandled = MCF_Invoke(MCFPlayers.Shop.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if okShop and shopHandled == true then return true end
        end
-- JEI（屏幕最右侧的物品列表 / 配方书）先处理：它独占屏幕右边一块区域，
-- 和背包 / 工作台 / 箱子面板都不重叠，所以可以放心地抢在它们前面判命中。
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and type(MCFPlayers.UI.JEI) == "table"
            and type(MCFPlayers.UI.JEI.HandleMouse) == "function" then
            local okJei, jeiHandled = MCF_Invoke(MCFPlayers.UI.JEI.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if okJei and jeiHandled == true then return true end
        end
-- 熔炉/箱子界面开着时，鼠标完全交给 _MCF_functions：
-- 否则这里可能先把左键当成挥剑/挖掘吃掉，界面永远收不到点击。
        if type(MCF_CallScript) == "function" then
            local okStation, stationVisible = MCF_Invoke(MCF_CallScript,
                MCF_Target("_mcf_functions"), __MCF_SCOPE.TeamAny(),
                "mcf_functions_station_visible", {})
            if okStation and stationVisible == true then return false end
        end
-- 酿造台界面：模态优先，抢在所有其它面板之前。
-- 它自己判"鼠标是否在面板内"，面板外一律放行，不影响正常操作。
        if type(MCFPotions) == "table" and type(MCFPotions.BrewHandleMouse) == "function" then
            local okBrew, brewHandled = MCF_Invoke(MCFPotions.BrewHandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if okBrew and brewHandled == true then return true end
        end
-- 工作台界面优先（它也有格子要點）
        if MCFPlayers ~= nil and MCFPlayers.Workbench ~= nil
            and type(MCFPlayers.Workbench.HandleMouse) == "function" then
            local ok, handled = MCF_Invoke(MCFPlayers.Workbench.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if ok and handled then
                BowLog("key.swallowed", string.format(
                    "by=Workbench key=%s down=%s", tostring(key), tostring(down)))
                return true
            end
        end
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and type(MCFPlayers.UI.HandleMouse) == "function" then
            local ok, handled = MCF_Invoke(MCFPlayers.UI.HandleMouse, key, down,
                __MCF_SCOPE.State.shiftDown == true)
            if ok and handled then
                BowLog("key.swallowed", string.format(
                    "by=UI key=%s down=%s handled=%s", tostring(key),
                    tostring(down), tostring(handled)))
                return true
            end
            if not ok and MCFPlayers.UI.visible then
                BowLog("key.swallowed", string.format(
                    "by=UI(HandleMouse error) key=%s down=%s err=%s",
                    tostring(key), tostring(down), tostring(handled)))
                return true
            end
        end
    end
-- 鼠标左键：攻击 / 挖掘的分流
-- 指着有方块的格子：剑 -> 让框架挖；工具 / 空手 -> 攻击 + 挖掘同时进行
-- 指着没有方块的格子：一律攻击（剑吞掉左键，工具 / 空手放行）
    if key == "mouse right" and down == false then
-- 松开右键：放箭
        local me = __MCF_SCOPE.State.controlled
-- 长矛：松开即结束冲锋（不结算任何"松手伤害"）
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.SpearStop) == "function"
            and type(MCFPlayers.Vitals.IsSpearCharging) == "function" then
            local okC, charging = MCF_Invoke(MCFPlayers.Vitals.IsSpearCharging, me)
            if okC and charging == true then
                MCF_Invoke(MCFPlayers.Vitals.SpearStop, me)
                return true
            end
        end
-- 弩：松开时还在装填 → 取消装填（已装填的保持蓄力，不发射）
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.CrossbowRelease) == "function" then
            local okRel, handled = MCF_Invoke(MCFPlayers.Vitals.CrossbowRelease, me,
                __MCF_SCOPE.State.sharedFrame or 0)
            if okRel and handled == true then return true end
        end
-- 需求：松开右键 = 收盾（按住模式）/ 什么都不做（切换模式）
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.ShieldRelease) == "function" then
            local okS, stopped = MCF_Invoke(MCFPlayers.Vitals.ShieldRelease, me,
                __MCF_SCOPE.State.sharedFrame or 0)
            if okS and stopped == true then
                BowLog("key.up.shield", "shield.release")
                return true
            end
        end
        local alive = __MCF_SCOPE.Actors.IsAlive(me)
        local hasFire = (MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil
            and type(MCFPlayers.Vitals.BowFire) == "function")
        BowLog("key.up.in", string.format(
            "controlled=%s alive=%s hasBowFire=%s sharedFrame=%s uiVisible=%s",
            tostring(type(me) == "table" and (me.playerId or me.id) or me),
            tostring(alive), tostring(hasFire),
            tostring(__MCF_SCOPE.State.sharedFrame),
            tostring(MCFPlayers ~= nil and MCFPlayers.UI ~= nil
                and MCFPlayers.UI.visible)))
        if alive and hasFire then
            local frame = __MCF_SCOPE.State.sharedFrame or 0
            local okF, fired = MCF_Invoke(MCFPlayers.Vitals.BowFire, me, frame)
            BowLog("key.up.fire", string.format("ok=%s fired=%s frame=%s",
                tostring(okF), tostring(fired), tostring(frame)))
            if okF and fired == true then return true end
        end
-- 没在拉弓就是普通松开：不吞键
    end
    if key == "mouse right" and down == true then
-- 设置面板开着：举盾 / 拉弓 / 穿护甲都不响应；返回 false 让事件继续传给 MSF
        if MSFPanelOpen() then return false end
        local me = __MCF_SCOPE.State.controlled
        BowLog("key.down.in", string.format(
            "controlled=%s alive=%s sharedFrame=%s",
            tostring(type(me) == "table" and (me.playerId or me.id) or me),
            tostring(__MCF_SCOPE.Actors.IsAlive(me)),
            tostring(__MCF_SCOPE.State.sharedFrame)))
-- 手里拿着护甲 → 右键直接穿上
-- 放在最前面：护甲和弓/盾不会同时拿在手上（先判定谁在手里，谁处理右键）。
-- "occupied" 表示对应护具槽里已经有别的护甲 → 按需求**不穿也不换**，
-- 但仍然吞掉这次右键（不然会去放方块，观感像是穿失败了）。
-- "notarmor"/"empty" 继续往下走，交给盾牌/弓的逻辑。
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and type(MCFPlayers.WearHeldArmor) == "function" then
            local okW, wornRes = MCF_Invoke(MCFPlayers.WearHeldArmor, me)
            if okW and (wornRes == "worn" or wornRes == "occupied"
                or wornRes == "failed") then
                BowLog("key.down.armor", string.format("result=%s",
                    tostring(wornRes)))
                return true
            end
        end
-- 长矛 / 弩：右键的语义完全由武器自己决定，优先于盾 / 弓 / 放置
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and type(MCFPlayers.Vitals) == "table" then
            local VW = MCFPlayers.Vitals
            local item = ""
            if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
                local okItem, name = MCF_Invoke(MCFActors.HeldItemName, me)
                if okItem and type(name) == "string" then item = name end
            end
            local wield = nil
            if item ~= "" and type(MCFPlayers.WeaponKindOf) == "function" then
                wield = MCFPlayers.WeaponKindOf(item)
            end
            if wield == "spear" then
-- 持矛时右键归长矛：起手失败（冷却 / 目标无效）也不放方块
                if type(VW.SpearStart) == "function" then
                    local okSp, started = MCF_Invoke(VW.SpearStart, me,
                        __MCF_SCOPE.State.sharedFrame or 0)
                    if okSp and started == true then
                        me.mineActive = false
                        return true
                    end
                end
                me.mineActive = false
                return true
            elseif wield == "crossbow" then
-- 弩：未装填 -> 开始装填；装填中 -> 取消；已装填 -> 发射。右键一律吞掉不放方块。
                if type(VW.CrossbowPress) == "function" then
                    MCF_Invoke(VW.CrossbowPress, me, __MCF_SCOPE.State.sharedFrame or 0)
                end
                me.mineActive = false
                return true
            end
        end
-- 手持盾牌 → 右键按下举盾 / 收盾
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil then
            local VShield = MCFPlayers.Vitals
            if type(VShield.ShieldStart) == "function" then
                local okSt, started = MCF_Invoke(VShield.ShieldStart, me,
                    __MCF_SCOPE.State.sharedFrame or 0)
                if okSt and started == true then
                    me.mineActive = false
                    BowLog("key.down.shield", "shield.press")
                    return true
                end
                if type(VShield.IsShieldHeld) == "function" then
                    local okHeld, held = MCF_Invoke(VShield.IsShieldHeld, me)
                    if okHeld and held == true then
                        BowLog("key.down.shield", "shield.locked")
                        return true
                    end
                end
            end
        end
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil
            and MCFPlayers.Vitals ~= nil then
            local V = MCFPlayers.Vitals
-- 拿弓：右键按下即开始拉弓，并吞掉这次右键（不会放方块）
            if type(V.BowStart) == "function" then
                local okB, started = MCF_Invoke(V.BowStart, me,
                    __MCF_SCOPE.State.sharedFrame or 0)
                if okB and started == true then
-- 拉弓期间不挖方块：把残留的挖掘状态清掉
                    me.mineActive = false
                    return true
                end
-- BowStart 返回 false 的两种情况：①手持不是弓 ②冷却中。
-- ①要放行（让原逻辑处理）；②必须吞掉 —— 否则冷却期内点右键会去**放方块**，
-- 拿弓搭建筑，非常怪。
-- 这里用 IsBowHeld 区分这两种情况。
                if type(V.IsBowHeld) == "function" then
                    local okHeld, held = MCF_Invoke(V.IsBowHeld, me)
                    BowLog("key.down.held", string.format("isBowHeld=%s",
                        tostring(okHeld and held or nil)))
                    if okHeld and held == true then return true end
                end
            end
        end
    end
    if key == "mouse left" and down ~= true then
        local me = __MCF_SCOPE.State.controlled
        if me ~= nil then me.mcfLeftMouseDown = false end
    end
    if key == "mouse left" and down == true then
-- 设置面板开着：攻击 / 挖掘都不响应；返回 false 让事件继续传给 MSF
        if MSFPanelOpen() then return false end
        local me = __MCF_SCOPE.State.controlled
        if me ~= nil then me.mcfLeftMouseDown = true end
        local me = __MCF_SCOPE.State.controlled
        if __MCF_SCOPE.Actors.IsAlive(me) and MCFPlayers ~= nil and MCFPlayers.Vitals ~= nil then
            local V = MCFPlayers.Vitals
            local blockName = ""
            if type(__MCF_SCOPE.CallFramework) == "function" then
                local okM, atMouse = MCF_Invoke(__MCF_SCOPE.CallFramework, "mcf_api_BlockAtMouse")
                if okM and type(atMouse) == "string" then blockName = atMouse end
            end
            local swingWeapon = false
            if type(V.IsSwingWeapon) == "function" then
                local okS, isWeapon = MCF_Invoke(V.IsSwingWeapon, me)
                if okS then swingWeapon = (isWeapon == true) end
            end
            local hasTarget = false
            if type(V.MeleeTarget) == "function" then
                local okT, got = MCF_Invoke(V.MeleeTarget, me, blockName ~= "")
                if okT and got ~= nil then hasTarget = true end
            end
            if blockName == "" or hasTarget then
-- 没有方块（或身前有人可打）：这一下就是攻击。
-- 把手上的挖矿状态清掉，强制播挥击动画，
-- 否则残留的 mineActive 会把 swing 吞掉，表现为点了没反应。
                me.mineActive = false
                MCF_Invoke(V.Attack, me, __MCF_SCOPE.State.sharedFrame or 0, __MCF_SCOPE.State.nowSec, true)
                if swingWeapon or hasTarget then return true end
            else
                MCF_Invoke(V.Attack, me, __MCF_SCOPE.State.sharedFrame or 0, __MCF_SCOPE.State.nowSec)
            end
        end
    end
    if key == "mouse wheel" then
-- 皮肤面板开着时：滚轮翻页（向下滚 = 下一页），整条吞掉不给商店/快捷栏/镜头
        if __MCF_SCOPE.State.skinPanel ~= nil
            and __MCF_SCOPE.State.skinPanel.visible == true
            and type(__MCF_SCOPE.Actors.SkinPage) == "function" then
            __MCF_SCOPE.Actors.SkinPage(down == true and 1 or -1)
            return true
        end
        if __MCF_SCOPE.State.controlled == nil then return false end
-- 自然村民交易面板滚轮翻页：命中面板才消费，否则放行给镜头 / 快捷栏
        if type(MCFVillagers) == "table"
            and type(MCFVillagers.HandleWheel) == "function" then
            local okTradeW, tradeWheel = MCF_Invoke(MCFVillagers.HandleWheel, down == true)
            if okTradeW and tradeWheel == true then return true end
        end
-- 血月筑城商店滚轮翻页：命中面板才消费，否则放行给镜头 / 快捷栏
        if type(Grid) == "table" and type(Grid.BloodmoonShop) == "table"
            and type(Grid.BloodmoonShop.HandleWheel) == "function" then
            local okBmW, bmWheel = MCF_Invoke(Grid.BloodmoonShop.HandleWheel, down == true)
            if okBmW and bmWheel == true then return true end
        end
-- 商店面板滚轮翻页：命中面板才消费，否则放行给镜头 / 快捷栏
        if MCFPlayers ~= nil and MCFPlayers.Shop ~= nil
            and type(MCFPlayers.Shop.HandleWheel) == "function" then
            local okShopW, shopWheel = MCF_Invoke(MCFPlayers.Shop.HandleWheel, down == true)
            if okShopW and shopWheel == true then return true end
        end
-- JEI 面板上滚轮：物品列表逐行滚动（一次 2 行）/ 配方视图翻页。
-- 参数是引擎给的滚轮方向（true = 向下滚）；鼠标不在面板上时返回 false，
-- 不影响镜头缩放。
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and type(MCFPlayers.UI.JEI) == "table"
            and type(MCFPlayers.UI.JEI.HandleWheel) == "function" then
            local okJei, jeiWheel = MCF_Invoke(MCFPlayers.UI.JEI.HandleWheel, down == true)
            if okJei and jeiWheel == true then return true end
        end
-- 先问快捷栏：选格模式吞掉滚轮并循环切换；缩放模式返回 false 落到镜头。
-- 模式由 V 键切换（热键一览里有），滚轮本身不再看 Ctrl。
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and type(MCFPlayers.UI.Hotbar) == "table"
            and type(MCFPlayers.UI.Hotbar.HandleWheel) == "function" then
            local okW, handled = MCF_Invoke(MCFPlayers.UI.Hotbar.HandleWheel,
                down == true)
            if okW and handled == true then return true end
        end
-- 背包 / 工作台 / 熔炉 / 箱子等功能界面开着时，滚轮不缩放镜头。
-- 这里**吞掉**（return true）而不是放行（return false）：放行等于把滚轮交回引擎，
-- 本体自己的滚轮缩放照样会动镜头，用户看到的还是"界面开着镜头在动"。
-- JEI 翻页与工具栏选格在上面已经各自判定过，界面开着时它们照常工作。
-- MSF 设置面板开着：滚轮转发给框架翻设置页（含导航列判定），
-- 然后整条吞掉 —— 不然放行会把滚轮交回引擎，本体缩放照样动镜头。
-- 注意 CallScript 的参数是数组解包：这里直接传数字当第一个位置参数。
        if MSFPanelOpen() then
            if type(MSFClient) == "table" and type(MSFClient.Call) == "function"
                and __MCF_SCOPE.State.msfWheelDead ~= true then
                local okW, result = MCF_Invoke(MSFClient.Call, "MSF_WheelPage",
                    down == true and 1 or -1)
                if okW and type(result) == "table" and result.ok == true then
                    __MCF_SCOPE.State.msfWheelMiss = 0
                else
-- 旧版框架没有这个 API（进程没重启就没吃到新 SDK）：失败两格就停用转发，
-- 不然设置页里每格滚轮都刷两条引擎错误日志
                    local miss = (__MCF_SCOPE.State.msfWheelMiss or 0) + 1
                    __MCF_SCOPE.State.msfWheelMiss = miss
                    if miss >= 2 then
                        __MCF_SCOPE.State.msfWheelDead = true
                        __MCF_SCOPE.Emit("MSF_WheelPage missing, wheel forwarding off")
                    end
                end
            end
            return true
        end
        if AnyPanelOpen() then return true end
        if __MCF_SCOPE.Config.wheelZoom == false then return false end
        local Camera = MCFActors.Camera
        if Camera == nil then return false end
        local handled = Camera.WheelZoom(down == true)
        return handled
    end
-- P 键：皮肤面板
-- 快照键与皮肤面板默认都是 P（快照带 Ctrl），所以先判快照：
-- 命中就转发给框架的 debugdump，不在这里抢。
    if BindHit("dump") then
        local dumped = __MCF_SCOPE.CallFramework("mcf_debug_dump")
-- ★ dump 成功才吞键；失败（网格还没就绪等）要往下走，让后面的分支继续判定。
        if dumped == true then return true end
    end
-- ★ 皮肤面板只认"裸 P"：这里必须显式排除修饰键。
--   历史 bug：`key == Config.keySkinPanel` 这条后备判断不看 ctrl/shift/alt，
--   于是 Ctrl+P（快照键）先被吞进皮肤面板分支并 return true，
--   按键根本到不了 framework/core 那一路的 debugdump —— 玩家看到的就是
--   "按了 Ctrl+P 没反应，还在开皮肤面板"。
--   修饰键状态从 Grid.Keybinds 读：它在 integration.lua 的 OnKey 里每帧更新，
--   比这里自己再记一份可靠。
    local modHeld = false
    if KB ~= nil then
        modHeld = (KB.ctrlDown == true) or (KB.shiftDown == true) or (KB.altDown == true)
    end
    if modHeld ~= true
        and (BindHitAny("skin") or key == __MCF_SCOPE.Config.keySkinPanel) then
        if down ~= true then return true end
        __MCF_SCOPE.Actors.ToggleSkinPanel()
        return true
    end
-- Alt+E：调试快进 —— 一次 +100 级经验（附魔台 / 铁砧按等级结算，方便直接试）。
-- 只入队：跨脚本调用在输入回调里会被引擎丢弃，真正加级和权限校验都在物理帧做。
-- 未授权时也吞掉组合键，不落到背包分支。
    local altCombo = false
    if down == true and KB ~= nil and KB.altDown == true then
-- ★ 判定要宽松：BindHit("bag") 走严格修饰键比对（按住 Alt 时永远不成立），
--   旧代码靠 `key == Config.keyInventory` 兜底 —— 玩家一旦把背包改到别的键，
--   Alt+E 就彻底失效。这里补一条"只看键名"的宽松判定（KB.MatchLoose）。
        if type(KB.MatchLoose) == "function" and KB.MatchLoose("bag", key) then
            altCombo = true
        else
            altCombo = (BindHit("bag") or key == __MCF_SCOPE.Config.keyInventory) and true or false
        end
    end
    if altCombo then
-- pid 现取现用：重进对局时 localPlayerId 要等控制接上才有值，
-- 拿不到就先排一个 pid=0 的占位，由物理帧补全（见 05_skins 的 ApplyPendingXpGrant）。
        local pid = tonumber(__MCF_SCOPE.State.localPlayerId)
        if pid == nil then
            local controlled = __MCF_SCOPE.Actors.GetControlled()
            pid = (controlled ~= nil) and tonumber(controlled.playerId) or nil
        end
        __MCF_SCOPE.State.pendingXpWait = nil
        __MCF_SCOPE.State.pendingXpGrant = string.format("%d|100", math.floor(pid or 0))
        return true
    end
-- E 键：背包
    if BindHit("bag") or key == __MCF_SCOPE.Config.keyInventory then
        -- [Codex 2026-11-20] Close an open station without opening the inventory.
        if down == true then
            local wb = MCFPlayers and MCFPlayers.Workbench or nil
            local wbOpen = type(wb) == "table" and wb.visible == true
            if not wbOpen and type(wb) == "table" and type(wb.IsVisible) == "function" then
                local ok, value = MCF_Invoke(wb.IsVisible)
                wbOpen = ok and value == true
            end
            local stationOpen = false
            if type(MCF_CallScript) == "function" then
                local ok, value = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"),
                    __MCF_SCOPE.TeamAny(), "mcf_functions_station_visible", {})
                stationOpen = ok and value == true
            end
            local shop = MCFPlayers and MCFPlayers.Shop or nil
            local shopOpen = false
            if type(shop) == "table" and type(shop.IsVisible) == "function" then
                local ok, value = MCF_Invoke(shop.IsVisible)
                shopOpen = ok and value == true
            end
-- 酿造台面板：和工作台同一套语义 —— 开着时按 E 先关它，不打开背包
            local brew = (type(MCFPotions) == "table") and MCFPotions or nil
            local brewOpen = false
            if type(brew) == "table" and type(brew.BrewIsOpen) == "function" then
                local okBrew, open = MCF_Invoke(brew.BrewIsOpen)
                brewOpen = okBrew and open == true
            end
            if brewOpen then
                if type(brew.BrewClose) == "function" then MCF_Invoke(brew.BrewClose) end
                return true
            end
            if (wbOpen or stationOpen) and not shopOpen then
                if wbOpen and type(wb.Close) == "function" then
                    MCF_Invoke(wb.Close, __MCF_SCOPE.State.controlled)
                end
                if stationOpen then
                    MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"),
                        __MCF_SCOPE.TeamAny(), "mcf_functions_close", {}, nil)
                end
                return true
            end
        end
-- 自然村民交易面板开着：E 键 = 关闭面板（含随它打开的背包），不在这里再 Toggle
        if type(MCFVillagers) == "table"
            and type(MCFVillagers.IsVisible) == "function" then
            local okTradeVis, tradeVisible = MCF_Invoke(MCFVillagers.IsVisible)
            if okTradeVis and tradeVisible == true then
                if down == true and type(MCFVillagers.RequestClosePanel) == "function" then
                    local okPid, pid = MCF_Invoke(MCFVillagers.LocalPid)
                    if okPid and pid ~= nil then
                        MCF_Invoke(MCFVillagers.RequestClosePanel, pid)
                    end
                end
                return true
            end
        end
-- 血月筑城商店打开时同样 E = 关闭商店与随它打开的背包
        if type(Grid) == "table" and type(Grid.BloodmoonShop) == "table"
            and type(Grid.BloodmoonShop.IsVisible) == "function" then
            local okBmVis, bmVisible = MCF_Invoke(Grid.BloodmoonShop.IsVisible)
            if okBmVis and bmVisible == true then
                if down == true and type(Grid.BloodmoonShop.Close) == "function" then
                    MCF_Invoke(Grid.BloodmoonShop.Close, "key-inventory")
                end
                return true
            end
        end
-- 商店面板打开时会同时打开背包；E 键 = 关闭这一组（Shop.Close 会一并关掉
-- 随商店打开的背包），不在这里再 Toggle 背包，避免关掉又立刻重开。
        if MCFPlayers ~= nil and MCFPlayers.Shop ~= nil
            and type(MCFPlayers.Shop.IsVisible) == "function" then
            local okShopVis, shopVisible = MCF_Invoke(MCFPlayers.Shop.IsVisible)
            if okShopVis and shopVisible == true then
                if down == true then
                    if type(MCFPlayers.Shop.Close) == "function" then
                        MCF_Invoke(MCFPlayers.Shop.Close, "key-inventory")
                    end
                    if type(Grid) == "table" and type(Grid.BedWarsShop) == "table"
                        and type(Grid.BedWarsShop.RequestClose) == "function" then
                        MCF_Invoke(Grid.BedWarsShop.RequestClose)
                    end
                end
                return true
            end
        end
        if down == true and __MCF_SCOPE.State.uiKeyDiag ~= true then
            __MCF_SCOPE.State.uiKeyDiag = true
            __MCF_SCOPE.Emit("diag E ui=" .. type(MCFPlayers and MCFPlayers.UI)
                .. " wb=" .. type(MCFPlayers and MCFPlayers.Workbench)
                .. " vitals=" .. type(MCFPlayers and MCFPlayers.Vitals)
                .. " uiState=" .. type(MCFPlayers and MCFPlayers.UIState)
                .. " actor=" .. tostring(__MCF_SCOPE.State.controlled ~= nil)
                .. " alive=" .. tostring(__MCF_SCOPE.Actors.IsAlive(__MCF_SCOPE.State.controlled)))
        end
        if down == true and MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
-- 打开背包前先关掉工作台 / 熔炉面板，避免两个界面叠在一起
            if MCFPlayers.Workbench ~= nil
                and type(MCFPlayers.Workbench.Close) == "function" then
                MCF_Invoke(MCFPlayers.Workbench.Close, __MCF_SCOPE.State.controlled)
            end
            if type(MCF_CallScript) == "function" then
                MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), __MCF_SCOPE.TeamAny(),
                    "mcf_functions_close", {}, nil)
            end
-- 快捷栏的销毁/重建由 UI.Show 统一处理，这里只管开关背包。
            if __MCF_SCOPE.Actors.IsAlive(__MCF_SCOPE.State.controlled) then
                local okT, shown = MCF_Invoke(MCFPlayers.UI.Toggle, __MCF_SCOPE.State.controlled)
                __MCF_SCOPE.Emit("diag E toggle ok=" .. tostring(okT)
                    .. " shown=" .. tostring(shown)
                    .. " visible=" .. tostring(MCFPlayers.UI.visible)
                    .. " isOpen=" .. tostring(type(MCFPlayers.UI.IsOpen) == "function"
                        and MCFPlayers.UI.IsOpen()))
            else
                MCF_Invoke(MCFPlayers.UI.Close)
            end
        end
        return true
    end
-- Q 键：丢弃鼠标指着的那一格
-- · Config.uiDropWholeStack = true 时整格一起扔，Ctrl+Q 恒只扔 1 个。
    if (BindHit("drop") or key == __MCF_SCOPE.Config.keyDrop) and down == true then
        local whole = __MCF_SCOPE.Config.uiDropWholeStack ~= false
        if __MCF_SCOPE.State.ctrlDown == true then whole = false end
        local function ReportPanel(kind, dropped)
            __MCF_SCOPE.Emit("drop: " .. kind .. " hovered whole=" .. tostring(whole)
                .. " dropped=" .. tostring(dropped))
        end
-- 1) 背包
        local uiOpen = MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and MCFPlayers.UI.visible == true
        if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
            and not uiOpen and type(MCFPlayers.UI.IsOpen) == "function" then
            local okOpen, isOpen = MCF_Invoke(MCFPlayers.UI.IsOpen)
            if okOpen then uiOpen = isOpen == true end
        end
        if uiOpen then
            local dropped = false
            if __MCF_SCOPE.State.controlled ~= nil
                and type(MCFPlayers.UI.DropHovered) == "function" then
                local okDrop, got = MCF_Invoke(MCFPlayers.UI.DropHovered,
                    __MCF_SCOPE.State.controlled, whole)
                if okDrop and got == true then dropped = true end
            end
            ReportPanel("ui", dropped)
            return true
        end
-- 2) 工作台（它有自己的一套格子 + 光标）
        local wb = MCFPlayers ~= nil and MCFPlayers.Workbench or nil
        if type(wb) == "table" and wb.visible == true then
            local dropped = false
            if __MCF_SCOPE.State.controlled ~= nil and type(wb.DropHovered) == "function" then
                local okDrop, got = MCF_Invoke(wb.DropHovered, __MCF_SCOPE.State.controlled, whole)
                if okDrop and got == true then dropped = true end
            end
            ReportPanel("workbench", dropped)
            return true
        end
-- 3) 酿造台（同样自带格子 + 光标）
        if type(MCFPotions) == "table" and type(MCFPotions.BrewIsOpen) == "function" then
            local okBrew, brewOpen = MCF_Invoke(MCFPotions.BrewIsOpen)
            if okBrew and brewOpen == true then
                local dropped = false
                if type(MCFPotions.BrewDropHovered) == "function" then
                    local okDrop, got = MCF_Invoke(MCFPotions.BrewDropHovered,
                        __MCF_SCOPE.State.controlled, whole)
                    if okDrop and got == true then dropped = true end
                end
                ReportPanel("brew", dropped)
                return true
            end
        end
-- 4) 箱子 / 熔炉 / 附魔台 / 铁砧（面板都在 _MCF_world 的 functions 模块里）
        local stationOpen = false
        local stState = MCFPlayers ~= nil and MCFPlayers.UIState or nil
        if type(stState) == "table" and type(stState.holders) == "table"
            and stState.holders["station"] == true then
            stationOpen = true
        end
        if type(MCF_CallScript) == "function" then
            local okStation, stationVisible = MCF_Invoke(MCF_CallScript,
                MCF_Target("_mcf_functions"), __MCF_SCOPE.TeamAny(),
                "mcf_functions_station_visible", {})
            if okStation and stationVisible == true then
                stationOpen = true
            elseif okStation and stationOpen then
-- 查询成功且明确返回“没开”：本地缓存是关面板通知丢了的残留，顺手清掉
-- （否则 Q 会一直被吞，镜头锁也会一直不放）
                stationOpen = false
                if type(stState) == "table" and type(stState.Release) == "function" then
                    MCF_Invoke(stState.Release, "station")
                end
            end
        end
        if stationOpen then
            local dropped = false
            if type(MCF_CallScript) == "function" then
                local okDrop, got = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"),
                    __MCF_SCOPE.TeamAny(), "mcf_functions_drop_hovered", { whole }, nil)
                if okDrop and got == true then dropped = true end
            end
            ReportPanel("station", dropped)
            return true
        end
-- 5) 没有任何面板：才允许默认的“丢快捷栏选中格”
        if __MCF_SCOPE.State.controlled == nil then
            __MCF_SCOPE.Emit("drop: no controlled actor (key ignored)")
            return false
        end
        __MCF_SCOPE.Actors.DropSelected(__MCF_SCOPE.State.ctrlDown == true)
        return true
    end
-- 右键食物：转交给统一的"长按蓄力"入口
    if key == __MCF_SCOPE.Config.keyEat and down == true then
        if __MCF_SCOPE.State.controlled == nil then return false end
        if type(MCF_PlayerEatHold) == "function" then
            local ok, holding = MCF_Invoke(MCF_PlayerEatHold, __MCF_SCOPE.State.sharedFrame or 0)
            if ok and holding == true then return true end
        end
        return false
    end
-- Ctrl+C：生成 / 清理测试假人
    if BindHit("dummy") or (key == __MCF_SCOPE.Config.keyTestDummy and down == true
        and __MCF_SCOPE.State.ctrlDown == true) then
        if down ~= true then return true end
        if __MCF_SCOPE.DummyKeysAllowed() ~= true then return false end
        local near = __MCF_SCOPE.Actors.NearestDummy(__MCF_SCOPE.Actors.Unit() * 4)
        if near ~= nil then
            __MCF_SCOPE.Actors.RemoveDummy(near)
            return true
        end
        __MCF_SCOPE.Actors.SpawnTestDummy()
        return true
    end
-- WASD 操控：只记按下状态，真正的移动在 Update 里按 dt 推进。
-- 这几个键即使没人在场上也照样记（不然"先按着 D 再生成"会丢输入），
-- 但不返回 true，避免抢掉游戏本身的快捷键。
-- ★ 绑定层把玩家的实际键名翻译成 Control 认的标准键名（w/a/s/d），
-- 所以 rig/control.lua 与配置里的 keyJump / keyCrouch 等一行都不用改。
    if key == "left shift" or key == "right shift" then
        __MCF_SCOPE.Control.SetKey(key, down)
        return false
    end
    local MOVE_IDS = {
        { "jump", "w" }, { "crouch", "s" },
        { "move_left", "a" }, { "move_right", "d" },
    }
    for i = 1, #MOVE_IDS do
        local id, canonical = MOVE_IDS[i][1], MOVE_IDS[i][2]
        if BindHitAny(id) then
            -- [Codex 2026-11-20] Ctrl is sprint while controlling a character.
            if __MCF_SCOPE.State.ctrlDown == true then
                __MCF_SCOPE.Control.SetKey(canonical, down)
                return __MCF_SCOPE.State.controlled ~= nil
            end
            __MCF_SCOPE.Control.SetKey(canonical, down)
            return __MCF_SCOPE.State.controlled ~= nil
        end
    end
-- 空格和 W 一样是跳跃键（Config.keyJumpAlt，默认 "space"）。
-- 引擎不同分支的空格键名不完全一致，别名一起认掉。
    local jumpAlt = __MCF_SCOPE.Config.keyJumpAlt
    local isJumpKey = (key == __MCF_SCOPE.Config.keyJump)
        or (type(jumpAlt) == "string" and key == jumpAlt)
        or key == "space" or key == "spacebar" or key == " "
    if key == __MCF_SCOPE.Config.keyLeft or key == __MCF_SCOPE.Config.keyRight
        or isJumpKey or key == __MCF_SCOPE.Config.keyCrouch then
        -- Ctrl held: this keystroke belongs to the framework (Ctrl+A switches
        -- dimension). The binding layer requires an exact modifier match, so with
        -- Ctrl down "a" no longer hits move_left and falls through to this
        -- config-key branch -- which used to swallow it (only the jump key had a
        -- Ctrl exception), so the framework never saw the key.
        local ctrlHeld = (__MCF_SCOPE.State.ctrlDown == true)
        if ctrlHeld ~= true and type(Grid) == "table"
            and type(Grid.Keybinds) == "table"
            and Grid.Keybinds.ctrlDown == true then
            ctrlHeld = true
        end
        if ctrlHeld == true then
            -- [Codex 2026-11-20] Prevent conflicting Ctrl shortcuts during movement.
            __MCF_SCOPE.Control.SetKey(key, down)
            return __MCF_SCOPE.State.controlled ~= nil
        end
        __MCF_SCOPE.Control.SetKey(key, down)
-- 有被操控的人物时才吃掉按键，没人时不拦
        return __MCF_SCOPE.State.controlled ~= nil
    end
    return false
end
-- 框架右键工作台时调到这里：打开 3x3 合成界面。
-- 返回 true = 已打开（框架会吞掉这次右键，不再走放置方块）。
function mcf_players_open_workbench(col, row)
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) then
        __MCF_SCOPE.Emit("workbench: no living actor actor=" .. tostring(actor))
        return false
    end
    -- 起床战争禁用合成（需求）：工作台界面也不给开，弹一条提示说明原因。
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.CraftBlocked) == "function" then
        local okBlk, blocked = MCF_Invoke(Grid.BedWars.CraftBlocked)
        if okBlk and blocked == true then
            if type(Grid.BedWars.Toast) == "function" then
                MCF_Invoke(Grid.BedWars.Toast, "mcf_bw_craft_off",
                    "Crafting is disabled in Bed Wars")
            end
            return false
        end
    end
    if MCFPlayers == nil or MCFPlayers.Workbench == nil then
        __MCF_SCOPE.Emit("workbench: MCFPlayers.Workbench missing type="
            .. type(MCFPlayers and MCFPlayers.Workbench))
        return false
    end
    __MCF_SCOPE.State.pendingWorkbench = { col = tonumber(col), row = tonumber(row) }
    return true
end
-- 对外：界面打开 / 关闭时锁镜头
function mcf_ui_acquire(key)  -- 引用计数在 MCFPlayers.UIState 里：多个界面同时开也不会互相把镜头打开。
    if MCFPlayers == nil or type(MCFPlayers.UIState) ~= "table" then return false end
    local ok, changed = MCF_Invoke(MCFPlayers.UIState.Acquire, tostring(key or "ui"))
    if not ok then return false end
    return changed == true
end
function mcf_ui_release(key)
    if MCFPlayers == nil or type(MCFPlayers.UIState) ~= "table" then return false end
    local ok, changed = MCF_Invoke(MCFPlayers.UIState.Release, tostring(key or "ui"))
    if not ok then return false end
    return changed == true
end
-- 状态查询（调试 / HUD 用）：返回 { anyOpen, cameraLocked }
function mcf_ui_state()
    if MCFPlayers == nil or type(MCFPlayers.UIState) ~= "table" then return nil end
    local U = MCFPlayers.UIState
    return {
        anyOpen = (type(U.AnyOpen) == "function") and (U.AnyOpen() == true),
        cameraLocked = U.cameraLocked,
    }
end
-- Shift 实时状态：_MCF_functions 的熔炉/箱子界面走 MCF_CallScript 查询。
function mcf_players_shift_down()
    return __MCF_SCOPE.State.shiftDown == true
end
-- 设置面板打开的瞬间关掉本模组全部面板（05_skins 的 HUD 收起边沿调用）：
-- 背包 / 工作台 / 商店 / 站点（箱子 熔炉）/ 键位面板 / 皮肤面板，
-- 不然面板会和设置界面叠在一起。按住的移动键与改键等待态一并清掉：
-- 面板开着时松键事件收不到，不清的话关掉设置后角色会自己走。
function mcf_players_close_all_panels()
-- 背包 / 工作台 / 站点：键位面板改键时用的同一套关闭入口
    if type(Grid) == "table" and type(Grid.Hotkeys) == "table"
        and type(Grid.Hotkeys.CloseGamePanels) == "function" then
        MCF_Invoke(Grid.Hotkeys.CloseGamePanels)
    end
    if MCFPlayers ~= nil then
        if type(MCFPlayers.UI) == "table"
            and type(MCFPlayers.UI.Close) == "function" then
            MCF_Invoke(MCFPlayers.UI.Close) -- 背包：没开时是幂等空操作
        end
        local shop = MCFPlayers.Shop
        if type(shop) == "table" and type(shop.IsVisible) == "function"
            and type(shop.Close) == "function" then
            local okShop, shopOpen = MCF_Invoke(shop.IsVisible)
            if okShop and shopOpen == true then
                MCF_Invoke(shop.Close, "msf-settings")
            end
        end
        if type(MCFPlayers.UI) == "table" and type(MCFPlayers.UI.JEI) == "table"
            and type(MCFPlayers.UI.JEI.Close) == "function" then
            MCF_Invoke(MCFPlayers.UI.JEI.Close) -- JEI 列表兜底（关背包本会带掉）
        end
    end
-- 酿造台面板：与工作台同级，一并收起（没开时 Close 是幂等空操作）
    if type(MCFPotions) == "table" and type(MCFPotions.BrewClose) == "function" then
        MCF_Invoke(MCFPotions.BrewClose)
    end
    if type(Grid) == "table" and type(Grid.BedWarsShop) == "table"
        and type(Grid.BedWarsShop.RequestClose) == "function" then
        MCF_Invoke(Grid.BedWarsShop.RequestClose)
    end
-- 自然村民交易面板：只发跨端关闭请求，面板本身随 data 清位收起
    if type(MCFVillagers) == "table"
        and type(MCFVillagers.RequestClosePanel) == "function"
        and type(MCFVillagers.IsVisible) == "function" then
        local okVis, visible = MCF_Invoke(MCFVillagers.IsVisible)
        if okVis and visible == true then
            local okPid, pid = MCF_Invoke(MCFVillagers.LocalPid)
            if okPid and pid ~= nil then
                MCF_Invoke(MCFVillagers.RequestClosePanel, pid)
            end
        end
    end
-- 键位面板（F8）：HK.Close 自带 visible 判断，没开就是空操作
    if type(Grid) == "table" and type(Grid.Hotkeys) == "table"
        and type(Grid.Hotkeys.Close) == "function" then
        MCF_Invoke(Grid.Hotkeys.Close)
    end
-- 皮肤面板：建过控件才调关闭（与换局收起同款判断）
    if __MCF_SCOPE.State.skinPanel ~= nil
        and __MCF_SCOPE.State.skinPanel.built == true
        and type(__MCF_SCOPE.Actors) == "table"
        and type(__MCF_SCOPE.Actors.SkinPanel) == "function" then
        MCF_Invoke(__MCF_SCOPE.Actors.SkinPanel, false)
    end
-- 按住的移动键 / 奔跑切换态清掉
    if type(__MCF_SCOPE.Control) == "table"
        and type(__MCF_SCOPE.Control.Clear) == "function" then
        MCF_Invoke(__MCF_SCOPE.Control.Clear)
    end
    local kb = (type(Grid) == "table") and Grid.Keybinds or nil
    if type(kb) == "table" and type(kb.ClearPending) == "function" then
        MCF_Invoke(kb.ClearPending)
    end
    return true
end
-- 容器光标代理：箱子/熔炉面板（_MCF_world 的 station）的
-- 鼠标手持缓存。光标本体由 station 经下面的跨模组接口写入这张代理表，
-- MCFNet.CaptureCursors 每个事务帧把它折进玩家记录的 cursors.ch，
-- 与容器格子变更同一笔原子事务（拒绝即整体回滚，见 sync.lua 的 "ch"）。
MCFPlayers.StationCursor = {
    visible = false,  -- 容器面板是否开着
    playerKey = nil,  -- 面板对应的稳定人物编号
    cursor = nil,  -- { item = "...", count = n } 或 nil
}
-- station 打开面板时调用：登记归属，并把共同记录里残留的光标恢复到面板上
-- （对应 P.UI.Show / P.Workbench.Open 的"重连恢复手持"同款逻辑）
function mcf_players_station_cursor_open(pid)
    local proxy = MCFPlayers.StationCursor
    if proxy == nil then return false end
    proxy.visible = true
    proxy.playerKey = tonumber(pid) or pid
    proxy.cursor = nil
    if type(MCFNet) == "table" then
        local key = tostring(proxy.playerKey)
        local rec = type(MCFNet.LocalRoot) == "function"
            and MCFNet.LocalRoot().mcfPlayers.byId[key] or nil
        if type(rec) == "table" and type(rec.cursors) == "table"
            and type(rec.cursors.ch) == "table" then
            proxy.cursor = MCFNet.Copy and MCFNet.Copy(rec.cursors.ch) or rec.cursors.ch
        end
    end
    if proxy.cursor ~= nil then
        return { item = proxy.cursor.item, count = proxy.cursor.count, dur = proxy.cursor.dur,
            ench = proxy.cursor.ench }
    end
    return true
end
-- station 关闭面板时调用：光标退款已在 station 侧做完，这里收掉代理
function mcf_players_station_cursor_close()
    local proxy = MCFPlayers.StationCursor
    if proxy == nil then return false end
    local pid = proxy.playerKey
    proxy.visible = false
    proxy.playerKey = nil
    proxy.cursor = nil
    if type(MCFNet) == "table" and type(MCFNet.ClearCursor) == "function" then
        MCF_Invoke(MCFNet.ClearCursor, "ch", pid)
    end
    return true
end
-- station 每次点击后调用：镜像当前光标（item 为空串 = 清空）
-- dur（可选）：光标上这摞物品的耐久（需求 2026-11-22：工具在容器面板光标上
-- 保存耐久，事务回滚/重开面板恢复时不丢）
function mcf_players_station_cursor_set(item, count, dur, ench)
    local proxy = MCFPlayers.StationCursor
    if proxy == nil then return false end
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        proxy.cursor = nil
        return true
    end
    proxy.cursor = { item = item, count = count, dur = tonumber(dur), ench = ench }
    return true
end
-- 读当前容器光标（station 点击逻辑用）
function mcf_players_station_cursor_get()
    local proxy = MCFPlayers.StationCursor
    if proxy == nil or type(proxy.cursor) ~= "table" then return nil end
    return { item = proxy.cursor.item, count = proxy.cursor.count, dur = proxy.cursor.dur,
        ench = proxy.cursor.ench }
end
-- 快捷键面板（_MCF 框架的"快捷键一览"）用：当前操控状态 / 调试键开关 / 界面是否已开。
