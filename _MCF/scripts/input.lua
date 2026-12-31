-- grid/input.lua —— 输入路由
-- Forts 只有一个输入回调 OnKey(key, down)，鼠标也走这里。
-- 本模块只做【读】：鼠标在哪一格、有没有按键，绝不改任何共享状态。
-- 真正要改战局的输入必须先发请求，由 Update 统一处理。
Grid.Input = {}
local Config = Grid.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Hud = Grid.Hud
local Marks = Grid.Marks
local DebugDump = Grid.DebugDump
-- 鼠标位置是每帧变的，缓存最近一次结果
Grid.Input.lastCell = nil
-- 调试快捷键是否可用（Skirmish / Sandbox，或多人局装了解锁模组）
-- 实现见 script.lua 的 McfDebugKeysAllowed；拿不到就当作不可用
function Grid.Input.DebugKeysAllowed()
    if type(McfDebugKeysAllowed) == "function" then
        local ok, allowed = MCF_Invoke(McfDebugKeysAllowed)
        return ok and allowed == true
    end
    return false
end
-- 本模组界面是否正开着（背包 / 工作台 / 熔炉 / 箱子）。
local function ModUIOpen()
    if type(MCF_CallScript) ~= "function" then return false end
    local team = -1
    if type(TEAM_ANY) == "number" then team = TEAM_ANY end
    local ok, state = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), team,
        "mcf_ui_state", {})
    if ok and type(state) == "table" and state.anyOpen == true then return true end
    local ok2, visible = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), team,
        "mcf_functions_station_visible", {})
    if ok2 and visible == true then return true end
    return false
end
-- _MSF 设置面板是否开着：优先读 bridge 轮询缓存（零跨脚本调用），按下沿缓存未命中再实时问一次框架兜底
local function MSFPanelOpen(down)
    if type(MCF_MSF) == "table" and type(MCF_MSF.PanelOpen) == "function" then
        local ok, open = MCF_Invoke(MCF_MSF.PanelOpen)
        if ok and open == true then return true end
    end
    if down == true and type(MSFClient) == "table" and type(MSFClient.Call) == "function" then
        local ok, res = MCF_Invoke(MSFClient.Call, "MSF_IsOpen")
        if ok and type(res) == "table" and res.ok == true and res.value == true then return true end
    end
    return false
end
-- Ctrl+W：开 / 关胜利检查
local RULES_REQUIRE_DEBUG = true -- true = Ctrl+W 需要调试权限（见上）
function Grid.Input.RulesAllowed()  -- Ctrl+W 的权限判定（供面板显示"启用/禁用"用）
    if RULES_REQUIRE_DEBUG ~= true then return true end
    return Grid.Input.DebugKeysAllowed() == true
end
function Grid.Input.ToggleRules()
    if type(mcf_rules_is_enabled) ~= "function"
        or type(mcf_rules_set_enabled) ~= "function" then
-- 规则模块在 bootstrap 里排在最后，理论上不会缺；缺了也要留痕，别静默失灵
        Util.LogBoth("rules module unavailable, Ctrl+W ignored")
        return nil
    end
    if Grid.Input.RulesAllowed() ~= true then
-- 没权限：按键照吞（调用方已经吞了），这里只给玩家一个明确回执
        Util.LogBoth("victory check: needs debug keys, Ctrl+W ignored")
        Grid.Input.RulesDeniedToast()
        return nil
    end
    local okOn, cur = MCF_Invoke(mcf_rules_is_enabled)
    if okOn ~= true or type(cur) ~= "boolean" then cur = true end
    local want = not cur
    MCF_Invoke(mcf_rules_set_enabled, want)
    if want then
        Util.LogBoth("victory check: on (winner will be decided)")
    else
        Util.LogBoth("victory check: off (no alive/existence check)")
    end
    Grid.Input.RulesToast(want)
    return want
end
-- HUD 提示文案：**只取 ASCII / 英文**。
-- ★ 这里原来走 MCF_Lang（按当前语言取词），中文客户端上屏就是一整行
--   "????????: ????" —— DynamicUI 窄接口最终是 SetControlText（ANSI），
--   UTF-8 中文会被逐字节换成 '?'；宽接口又只认 L"..." 字面量，
--   动态文案没法走。所以上屏一律取语言表的 English 词条，
--   中文原文继续由 LogBoth 走日志出口。
local function ToastText(key, zh, en)
    if type(MCF_DuiLang) == "function" then
        return MCF_DuiLang(key, en or zh)
    end
    return en or zh
end
-- Ctrl+W 的屏幕反馈：借 DynamicUI 播一行，依赖缺失时静默降级
function Grid.Input.RulesToast(want)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local key = (want == true) and "toast_rules_on" or "toast_rules_off"
    local text = ToastText(key, "[MCF] 胜利检查: 开", "[MCF] Victory check: ON")
    if want ~= true then
        text = ToastText(key, "[MCF] 胜利检查: 关", "[MCF] Victory check: OFF")
    end
    local color = nil
    if type(Colour) == "function" then
        local ok, value = pcall(Colour, 255, 236, 170, 255)
        if ok and value ~= nil then color = value end
    end
    if type(MCF_DuiToast) == "function" then
        MCF_DuiToast(key, "MCF_RULES_TOGGLE", text, 3, color)
        return true
    end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_RULES_TOGGLE", text, 3, color)
    return true
end
-- 没权限时的回执（红色一行，3 秒）
function Grid.Input.RulesDeniedToast()
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local color = nil
    if type(Colour) == "function" then
        local ok, value = pcall(Colour, 255, 120, 110, 255)
        if ok and value ~= nil then color = value end
    end
    local text = ToastText("toast_rules_denied", "[MCF] 胜利检查: 需要调试权限",
        "[MCF] Victory check: debug permission required")
    if type(MCF_DuiToast) == "function" then
        MCF_DuiToast("toast_rules_denied", "MCF_RULES_DENIED", text, 3, color)
        return true
    end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_RULES_DENIED", text, 3, color)
    return true
end
-- Ctrl+J：开 / 关 JEI 作弊模式（点击取物：左键拿1 / Shift+左键拿一组 / 右键看配方）。
-- 权限与 JEI 取物同源：单人 / 沙盒，或多人局装了解锁模组 3776674378
-- （DebugKeysAllowed 同款语义）。开关状态在 JEI 侧（JEI.cheatOn），
-- 每局开局由 Update 第 1 帧重置回配置默认（需求：不是默认开启）。
function Grid.Input.ToggleCheat()
    local jei = nil
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then jei = MCFPlayers.UI.JEI end
    if type(jei) ~= "table" or type(jei.ToggleCheat) ~= "function" then
        Util.LogBoth("jei cheat toggle unavailable (JEI disabled?)",
            L"[MCF] JEI 作弊开关不可用（JEI 未启用？）")
        return nil
    end
    if Grid.Input.DebugKeysAllowed() ~= true then
        Util.LogBoth("jei cheat toggle denied (debug keys required)",
            L"[MCF] JEI 作弊开关：仅 Skirmish / Sandbox，或多人局激活模组 3776674378")
        Grid.Input.CheatToast(nil)
        return nil
    end
    local ok, on = MCF_Invoke(jei.ToggleCheat)
    if ok ~= true or on == nil then
        Grid.Input.CheatToast(nil)
        return nil
    end
    Grid.Input.CheatToast(on == true)
    return on
end
-- Ctrl+J 的屏幕反馈：借 DynamicUI 播一行，依赖缺失时静默降级
function Grid.Input.CheatToast(on)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local key = "toast_cheat_off"
    local text = ToastText(key, "[MCF] JEI 作弊模式: 关", "[MCF] JEI cheat mode: OFF")
    if on == true then
        key = "toast_cheat_on"
        text = ToastText(key,
            "[MCF] JEI 作弊模式: 开（左键拿1 · Shift+左键一组 · 右键配方）",
            "[MCF] JEI cheat mode: ON (LMB take 1 · Shift+LMB stack · RMB recipes)")
    elseif on == nil then
        key = "toast_cheat_denied"
        text = ToastText(key,
            "[MCF] JEI 作弊模式: 需要单人/沙盒，或启用模组 3776674378",
            "[MCF] JEI cheat mode: needs single-player/sandbox, or mod 3776674378")
    end
    local color = nil
    if type(Colour) == "function" then
        local ok, value = pcall(Colour, on == true and 170 or 255,
            on == true and 236 or 120, 170, 255)
        if ok and value ~= nil then color = value end
    end
    if type(MCF_DuiToast) == "function" then
        MCF_DuiToast(key, "MCF_JEI_CHEAT_TOGGLE", text, 3, color)
        return true
    end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_JEI_CHEAT_TOGGLE", text, 3, color)
    return true
end
-- 快捷键面板的键盘开关：键名容错比较
-- 引擎在个别平台/输入法下给的键名不止一种写法（"f8" / "keyf8" / "dikf8" /
-- "function8"，见 TOOLS/scripts/alpha_login.lua 里那串别名），这里一并认，
-- 省得"改了配置却不生效"。放在模块级，避免每次按键都新建闭包。
local function IsHotkeyPanelKey(k)
    if type(k) ~= "string" or k == "" then return false end
-- 绑定表优先：改过键就按改过的组合走（修饰键已由 KB.TrackModifiers 更新）
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.MatchAny) == "function" then
        if KB.MatchAny("hotkeys_open", k) then return true end
    end
-- 老配置的别名容错：KB 没装上 / 绑定表里没有这一项时兜底
    local want = Config.HotkeysToggleKey
    if type(want) ~= "string" or want == "" then return false end
    want = string.lower(want)
    local got = string.lower(k)
    if got == want then return true end
    if got == "key" .. want or got == "dik" .. want then return true end
    if string.sub(want, 1, 1) == "f" then
        local n = string.sub(want, 2)
        if n ~= "" and got == "function" .. n then return true end
    end
    return false
end
-- 引擎入口：OnKey。返回 true = 吃掉这个键
-- 连锁破坏（需求 2026-11-23）：F = 按住显示白框预览 + 连锁开关。
-- 实际连锁在"按住 F 把指向方块真正挖碎"时由 03_mining 跟进发送（kind "C"）；
-- 工具规则（矿石要镐子 / 原木空手或斧头）由 Blocks.Chain.RequestReady 判定。
function Grid.Input.OnKey(key, down)
    if type(key) ~= "string" then return false end
-- 绑定层：先更新修饰键状态
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.TrackModifiers) == "function" then
        KB.TrackModifiers(key, down)
    end
    if key == "left control" or key == "right control" then
        Grid.Input.ctrlDown = (down == true)
    end
-- ★ 改键等待态的闸门**不在这里**，已上移到 modules/integration.lua 的 OnKey。
-- 原因：这条链只是 core 那一路，派发顺序是 actors 先、core 后 ——
-- 闸门留在这里时，"等待按新键"期间按 W 会先让角色跳、按 E 会先开背包，
-- 按左键会先挥砍。只有放在整条链的最上游（integration.OnKey）才真正拦得住。
-- 这里**不能**再判一次：两处都消费会让同一次按键被绑定两次 / 被吞两次。
-- 只判"键名 + 修饰键是否命中"的小工具（KB 缺失时整体回落到旧配置）
    local function Hit(id)
        return KB ~= nil and type(KB.Match) == "function" and KB.Match(id, key, down)
    end
    local function HitLoose(id)
        return KB ~= nil and type(KB.MatchLoose) == "function" and KB.MatchLoose(id, key)
    end
-- Ctrl+W：开 / 关胜利检查
    if Hit("rules") then
        Grid.Input.ToggleRules()
        return true
    end
-- Alt+V：切换本机玩家 2 格调试光（默认键，见 keybinds.lua 的 night_light）。
-- 按住去抖沿用 F8 面板写法：只认按下沿，抬起清标记；
-- 这里只读状态 + 发事件，真正的写入在各端的 MCF_NightLight 回调里。
    if Hit("night_light") then
        if Grid.Input.nightHeld ~= true then
            Grid.Input.nightHeld = true
            if Grid.Night ~= nil and type(Grid.Night.ToggleLocalLight) == "function" then
                MCF_Invoke(Grid.Night.ToggleLocalLight)
            end
        end
        return true
    end
    if Grid.Input.nightHeld == true and down ~= true and HitLoose("night_light") then
        Grid.Input.nightHeld = false
        return true
    end
-- Ctrl+J：开 / 关 JEI 作弊模式。必须放在"鼠标附近网格线"（裸 J）那条分支
-- **之前**：那条不认 Ctrl、且靠 J 的**抬起**触发。Ctrl+J 的抬起要在这里
-- 吞掉（哪怕用户先松了 Ctrl），否则裸 J 分支会误触发一次附近网格线。
    if Hit("jei_cheat") then
        Grid.Input.cheatCombo = true
        Grid.Input.ToggleCheat()
        return true
    end
    if down ~= true and Grid.Input.cheatCombo == true and HitLoose("jei_cheat") then
        Grid.Input.cheatCombo = false -- 抬起一并吞掉
        return true
    end
-- 投票阶段的键盘投票：两页共用数字键（页 1 选模式，页 2 投给焦点组）。
-- Tab 在页 2 切焦点组；具体路由全在 Grid.VoteUI.OnKey，这里只做转发。
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.OnKey) == "function"
        and Grid.VoteUI.IsVisible ~= nil and Grid.VoteUI.IsVisible() == true then
        -- Tab：切焦点组（页 2 用）
        if key == "tab" and down == true and type(Grid.VoteUI.CycleFocus) == "function" then
            local okCycle, cycled = MCF_Invoke(Grid.VoteUI.CycleFocus)
            if okCycle and cycled == true then return true end
        end
        local okKey, handled = MCF_Invoke(Grid.VoteUI.OnKey, key, down)
        if okKey and handled == true then
            Util.LogBoth("vote by keyboard: " .. tostring(key),
                L"[MCF] 键盘投票: 按键 ", tostring(key))
            return true
        end
    end
-- 快捷键面板的键盘开关（默认 F8，见 config/grid.lua 的 HotkeysToggleKey）
-- 放在"界面开着时鼠标放行"之前：面板本身也是界面，但键盘开关不受界面影响。
    if IsHotkeyPanelKey(key) then
        if down == true then
-- 引擎按住会连发 down（见 _MCF_actors 的 08_shield.lua 注释），
-- 这里只认按下沿，否则按住 F8 会疯狂开关面板。
            if Grid.Input.hotkeyPanelHeld ~= true then
                Grid.Input.hotkeyPanelHeld = true
                if Grid.Hotkeys ~= nil and type(Grid.Hotkeys.Toggle) == "function" then
                    MCF_Invoke(Grid.Hotkeys.Toggle)
                end
            end
        else
            Grid.Input.hotkeyPanelHeld = false
        end
        return true
    end
-- 界面开着时，鼠标左右键必须交给界面；否则下面挖掘分支会把事件吞掉。
    if (key == Config.SpritePlaceKey or key == Config.SpriteRemoveKey)
        and (ModUIOpen() or MSFPanelOpen(down)) then
-- 界面打开：连锁预览的按住态一并清掉（F 的抬起可能被界面 / 面板吞掉，
-- 留着会让白框在面板关掉后一直挂着）
        Grid.Input.chainHeld = false
-- 顺手松开挖掘状态，避免"开着背包时按过左键，关背包后还在挖"。
        if Blocks.Mining ~= nil and type(Blocks.Mining.SetHolding) == "function" then
            Blocks.Mining.SetHolding(false)
        end
-- 每次界面打开只记一行，方便从日志确认放行生效（不是每帧刷屏）。
        if down == true and Grid.Input.uiOpenLogged ~= true then
            Grid.Input.uiOpenLogged = true
            if type(Util.LogBoth) == "function" then
                MCF_Invoke(Util.LogBoth, "[MCF] UI open: mouse passthrough")
            end
        end
        return false
    end
    Grid.Input.uiOpenLogged = false
-- 读鼠标格（按下和松开都读，松开时是最终位置）
    local col, row = GridGrid.MouseCell()
    if col ~= nil then
        Grid.Input.lastCell = { col = col, row = row }
    end
-- 连锁破坏（需求 2026-11-23）：F = 按住显示白框预览（渲染在 Blocks.Chain.Draw），
-- 同时作为连锁开关：按住 F 把指向的方块真正挖碎后，03_mining 会跟进发送连锁请求。
-- 这里只维护按住状态；松开沿也必须在这里收 ——
-- 若被后面的 UI 分支提前 return 掉，chainHeld 会永远卡在 true。
    if Hit("chain_mine") then
        if Grid.Input.chainHeld ~= true then
-- 界面开着时不亮预览（和共同侧口径一致）；引擎按住会连发 down，
-- 只有第一次真正按下才查一次界面状态
            Grid.Input.chainHeld = (ModUIOpen() ~= true)
        end
        return true
    end
    if down ~= true and Grid.Input.chainHeld == true and HitLoose("chain_mine") then
        Grid.Input.chainHeld = false
-- 这一次 F 的抬起可能同时是 Ctrl+F（读数面板）那段组合键的抬起：
-- 面板按住锁还没解时不要吞，留给下面的 HUD 解锁分支处理。
        if Grid.Input.hudHeld ~= true then return true end
    end
-- T：在鼠标 X 那一列生成一只随机动物。这里只读鼠标、发事件，
-- 真正写共同 data 的是 MCF_SpawnAnimal（scripts/mobs/animals.lua 的 A.OnSpawnEvent）。
-- 界面开着时不生成：背包 / 工作台里按 T 是在找物品。
    if Hit("spawn_animal") then
        if ModUIOpen() ~= true then
            if type(MCFAnimals) ~= "table"
                or type(MCFAnimals.ManualSpawnFromMouse) ~= "function" then
                Util.LogBoth("spawn animal unavailable (animals module missing)",
                    L"[MCF] 生成动物不可用（动物模块没装载）")
            else
                local okSpawn, done = MCF_Invoke(MCFAnimals.ManualSpawnFromMouse)
                if okSpawn ~= true or done ~= true then
                    Util.LogBoth("spawn animal ignored (no ground under cursor)",
                        L"[MCF] 生成动物已忽略（鼠标这一列没有地面）")
                end
            end
        end
        return true
    end
-- Y：在鼠标 X 那一列生成一只随机怪物（僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵）。
-- 与 T 生成动物同一个套路：这里只读鼠标、发共同事件，
-- 真正写共享 data 的是 MCF_SpawnMonster（scripts/mobs/monsters.lua 的 M.OnSpawnEvent）。
-- 界面开着时不生成：背包 / 工作台里按 Y 是在找物品。
    if Hit("spawn_monster") then
        if ModUIOpen() ~= true then
            if type(MCFMonsters) ~= "table"
                or type(MCFMonsters.ManualSpawnFromMouse) ~= "function" then
                Util.LogBoth("spawn monster unavailable (monsters module missing)",
                    L"[MCF] 生成怪物不可用（怪物模块没装载）")
            else
                local okSpawn, done = MCF_Invoke(MCFMonsters.ManualSpawnFromMouse)
                if okSpawn ~= true or done ~= true then
                    Util.LogBoth("spawn monster ignored (no ground under cursor)",
                        L"[MCF] 生成怪物已忽略（鼠标这一列没有地面）")
                end
            end
        end
        return true
    end
-- Ctrl+P：把整张图按 ASCII 网格写进日志（调试用）
-- 放在最前面：它会顺手记录 Ctrl 的按下/松开状态
    local debugKeys = Grid.Input.DebugKeysAllowed()
    if debugKeys and DebugDump ~= nil and DebugDump.OnKey ~= nil then
        if DebugDump.OnKey(key, down) then return true end
    end
-- Alt+C：广播调试跳时事件，全端同帧跳到黑夜 21:00 / 白天 12:00（之后时间继续流逝）。
-- 需要调试权限（debugKeys）；按住去抖同 F8 / Alt+V，抬起清标记。
    if Hit("night_debug") then
        if Grid.Input.nightDebugHeld ~= true then
            Grid.Input.nightDebugHeld = true
            if Grid.Night ~= nil and type(Grid.Night.ToggleForceNight) == "function" then
                MCF_Invoke(Grid.Night.ToggleForceNight, debugKeys == true)
            end
        end
        return true
    end
    if Grid.Input.nightDebugHeld == true and down ~= true and HitLoose("night_debug") then
        Grid.Input.nightDebugHeld = false
        return true
    end
-- Ctrl+Alt+1..8 + J：血月筑城调试（加夜烬 / 跳阶段 / 进血月 / 清怪 / 召 Boss / 升满商店 / 天数 -1 / 天数 +1 / 5 倍时间流速）
-- 仅调试权限生效；写共享状态全部走共同事件，按住去抖同 F8。
    local bmDebugKeys = {
        { id = "bm_debug_gold", cmd = "gold" },
        { id = "bm_debug_phase", cmd = "phase" },
        { id = "bm_debug_bloodmoon", cmd = "bloodmoon" },
        { id = "bm_debug_clear", cmd = "clear" },
        { id = "bm_debug_boss", cmd = "boss" },
        { id = "bm_debug_max", cmd = "max" },
        { id = "bm_debug_day_dec", cmd = "daydec" },
        { id = "bm_debug_day_inc", cmd = "dayinc" },
        { id = "bm_debug_speed", cmd = "speed" },
    }
    local bmHeld = Grid.Input.bmDebugHeld
    for i = 1, #bmDebugKeys do
        local d = bmDebugKeys[i]
        if Hit(d.id) then
            if bmHeld == nil then
                bmHeld = {}
                Grid.Input.bmDebugHeld = bmHeld
            end
            if bmHeld[d.id] ~= true then
                bmHeld[d.id] = true
                if Grid.Bloodmoon ~= nil and type(Grid.Bloodmoon.DebugRequest) == "function" then
                    MCF_Invoke(Grid.Bloodmoon.DebugRequest, d.cmd, debugKeys == true)
                end
            end
            return true
        end
        if bmHeld ~= nil and bmHeld[d.id] == true and down ~= true and HitLoose(d.id) then
            bmHeld[d.id] = false
            return true
        end
    end
-- 方块选框模式：Ctrl+R 在黑 / 彩之间切换（grid/selection.lua）
    if Grid.Selection ~= nil
        and type(Grid.Selection.OnKey) == "function" then
        if Grid.Selection.OnKey(key, down) then return true end
    end
-- 全图网格线
    if Hit("grid_lines") then
        if not debugKeys then
-- 一次性日志，避免按住时刷屏
            if Grid.Input.debugToggleDeniedLogged ~= true then
                Grid.Input.debugToggleDeniedLogged = true
                Util.LogBoth(
                    "debug toggle key ignored (debug keys required)",
                    L"[MCF] 调试按键已忽略（需要调试权限）")
            end
            return false
        end
        Grid.Input.debugToggleDeniedLogged = false
        Config.Visualize = not Config.Visualize
        if Config.Visualize then
            Util.LogBoth("grid lines: on", L"[MCF] 网格线: 开")
        else
            Util.LogBoth("grid lines: off", L"[MCF] 网格线: 关")
        end
        return true
    end
-- 鼠标附近网格线
    if Hit("grid_nearby") then
        Config.NearbyEnabled = not Config.NearbyEnabled
        if Config.NearbyEnabled then
            Util.LogBoth("nearby grid lines: on", L"[MCF] 附近网格线: 开")
        else
            Util.LogBoth("nearby grid lines: off", L"[MCF] 附近网格线: 关")
        end
        return true
    end
-- 矿物透视三种模式循环（N）
    if Hit("xray") then
        if not debugKeys then
-- 每次"被拒绝"只记一行日志，避免按住 N 时刷屏
            if Grid.Input.xrayDeniedLogged ~= true then
                Grid.Input.xrayDeniedLogged = true
                Util.LogBoth(
                    "xray key ignored (Skirmish/Sandbox only, or mod 3776674378 active)",
                    L"[MCF] 矿透按键已忽略（仅 Skirmish / Sandbox，或多人局激活模组 3776674378）")
            end
            return false
        end
        Grid.Input.xrayDeniedLogged = false
        Ore.Xray.Cycle()
        return true
    end
-- 读数面板（默认隐藏，Ctrl+F 开关；纯本机表现，不需要调试权限）
-- 绑定改成按下沿后，引擎按住会连发 down：用 hudHeld 只认真正的一次按下，
-- 主键抬起时解锁，否则按住不放会疯狂开关面板。
    if Hit("hud") then
        if Grid.Input.hudHeld ~= true then
            Grid.Input.hudHeld = true
            Grid.Input.hudHeldKey = key
            Config.HudShow = not Config.HudShow
            if Config.HudShow then
                Hud.Load()
                Hud.Update()
            else
                Hud.Unload()
            end
            if Config.HudShow then
                Util.LogBoth("readout panel: on", L"[MCF] 读数面板: 开")
            else
                Util.LogBoth("readout panel: off", L"[MCF] 读数面板: 关")
            end
        end
        return true
    end
-- 主键抬起：解开按住锁（必须先于鼠标 / 移动分支，否则 D 的抬起会被别人吃掉）
    if down ~= true and Grid.Input.hudHeld == true
        and type(Grid.Input.hudHeldKey) == "string"
        and string.lower(key) == string.lower(Grid.Input.hudHeldKey) then
        Grid.Input.hudHeld = false
        Grid.Input.hudHeldKey = nil
        return true
    end
-- 地形调试描线（顶点叉 + 地表线）—— 调试快捷键
    if debugKeys and Hit("terrain") then
        Terrain.config.DebugDraw = not Terrain.config.DebugDraw
        if Terrain.config.DebugDraw then
            Util.LogBoth("terrain debug lines: on", L"[MCF] 地形调试描线: 开")
        else
            Util.LogBoth("terrain debug lines: off", L"[MCF] 地形调试描线: 关")
        end
        return true
    end
-- 左键：记按下状态。只有鼠标真的指着方块时才吃掉这次点击；
-- 指着空气 / 网格外必须放行 —— 那一下是攻击，不是挖掘。
-- 引擎在按住鼠标时会连发一整串 down（同一串里重复的 down，
-- 见 _MCF_actors 的玩家模块 vitals/08_shield.lua 的注释），所以这里额外
-- 记一份"按下沿"：
-- · leftPress = 这一条 down 是真正的第一次按下（后续都是按住连发）；
-- · leftCapture = 这一次按键有没有被"挖掘"这条热键吞掉。
-- 长按左键想连续攻击时，一串连发里只有第一下会去碰标记逻辑，
-- 后面的连发拿不到方块就原样放行，不会再被捕获。
    if key == Config.SpritePlaceKey then
        local wasHeld = Grid.Input.leftHeldDown == true
        Grid.Input.leftHeldDown = (down == true)
        Grid.Input.leftPress = (down == true and not wasHeld)
        Grid.Input.leftCapture = false
        if Blocks.Mining.enabled then
            Blocks.Mining.SetHolding(down)
            local hasBlock = false
            if col ~= nil and type(Blocks.TypeAt) == "function" then
                local blockType = Blocks.TypeAt(col, row)
                hasBlock = (blockType ~= nil and blockType ~= 0)
            end
            if hasBlock then
                Grid.Input.leftCapture = true
                return true
            end
            return false
        end
        Blocks.Mining.SetHolding(false)
    end
    if key == Config.SpriteRemoveKey then
        local rightWasHeld = Grid.Input.rightHeldDown == true
        Grid.Input.rightHeldDown = (down == true)
        Grid.Input.rightPress = (down == true and not rightWasHeld)
-- 松开右键 = 放弃喝药读条（长按才生效）
        if down ~= true and type(MCFPotions) == "table"
            and type(MCFPotions.DrinkHoldCancel) == "function" then
            MCF_Invoke(MCFPotions.DrinkHoldCancel)
        end
        if down then
            if Grid.Input.__rmbDiag ~= true then
                Grid.Input.__rmbDiag = true
                if type(LogToFile) == "function" then
                    MCF_Invoke(LogToFile, "[MCF][DIAG] rmb key col=" .. tostring(col)
                        .. " row=" .. tostring(row)
                        .. " enabled=" .. tostring(Blocks.Mining.enabled))
                end
            end
-- 起床战争 2D 村民：**右键点到村民身上**就打开购买 UI（优先于工作台 / 放置）。
-- 只认按下沿；本机只发跨端事件，面板显隐由 OnDraw 读 data 决定。
-- ★ 命中判定只用"鼠标世界坐标"（用户反馈：没点村民也开商店）。
-- 前缘后，玩家在旁边垫方块 / 捡铁的每次右键全都会开商店，已删除。
-- HitTestMouse 内部自带"鼠标世界坐标拿不到就退回鼠标所在格"的兜底，
-- 玩家仍必须在村民 3 格内（HitTestWorld 的距离门），不需要按位置猜。
            if Grid.Input.rightPress == true
                and type(Grid.BedWarsVillagers) == "table" then
                local villager = nil
                if type(Grid.BedWarsVillagers.HitTestMouse) == "function" then
                    villager = Grid.BedWarsVillagers.HitTestMouse()
                end
                if villager ~= nil then
                    local pid = Grid.BedWarsVillagers.LocalPid()
                    if pid ~= nil and type(MCF_BW_Send) == "function" then
                        local island = math.floor(tonumber(villager.island) or 1)
                        MCF_BW_Send("MCF_BW_OpenShop",
                            string.format("%d|%d", pid, island))
                        if type(LogToFile) == "function"
                            and Grid.Input.bwHitLogged ~= true then
                            Grid.Input.bwHitLogged = true
                            MCF_Invoke(LogToFile, "[MCF.BWShop] rmb hit island=" .. tostring(island)
                                .. " pid=" .. tostring(pid))
                        end
                        return true
                    end
                end
            end
-- 自然村民：右键点中开交易面板（同样只认按下沿 + 鼠标世界坐标命中）
            if Grid.Input.rightPress == true
                and type(MCFVillagers) == "table"
                and type(MCFVillagers.HitTestMouse) == "function" then
                local hit = MCFVillagers.HitTestMouse()
                if hit ~= nil and type(hit.mob) == "table" then
                    local pid = MCFVillagers.LocalPid()
                    if pid ~= nil then
                        MCFVillagers.RequestOpen(pid, hit.mob.id)
                        return true
                    end
                end
            end
-- 目标格是工作台 / 熔炉：先开 GUI（优先于放置方块）
-- 只认按下沿：按住右键时这串连发不该反复去开界面。
            -- [Codex 2026-11-20] Retry during a held press so a newly placed station opens.
            if Blocks.Mining.UseAtMouse() then
                    -- [Codex 2026-11-20] The newly opened UI may consume mouse-up.
                    Grid.Input.rightHeldDown = false
                    return true
            end
-- 床：右键把这张床登记成本人的临时复活点
-- 位置在"开工作台 / 熔炉"之后、"桶 / 放置 / 物品"之前：
-- 床上不可能有液体，也不会被放置逻辑占用（格子上已经有床了），放在这里不会抢别的右键。
-- 按下沿和"按住拖动"都放行：引擎按住右键会连发 down，只认按下沿的话
-- 从床头拖到床尾那一串事件全被丢掉，表现就是"床尾点了没反应"。
-- 真的没换床时 BedSpawn 自己返回 false，右键照常往下走。
            if Blocks.BedSpawn ~= nil
                and type(Blocks.BedSpawn.RegisterAtMouse) == "function" then
                local okBed, consumed = MCF_Invoke(Blocks.BedSpawn.RegisterAtMouse)
                if okBed and consumed == true then return true end
            end
-- 奶桶交互：手持空桶右键牛 -> 奶桶。必须在桶逻辑之前：
-- 牛所在格没有液体，交给桶逻辑只会返回 false，但先判定能明确吃掉这次右键。
            if type(MCFMilk) == "table" and type(MCFMilk.RightClick) == "function" then
                local okMilk, consumed = MCF_Invoke(MCFMilk.RightClick)
                if okMilk and consumed == true then return true end
            end
-- 桶：空桶对着液体收集、装满的桶对着空格倾倒（校验失败不吞键）
            if Blocks.Bucket ~= nil and type(Blocks.Bucket.RightClick) == "function" then
                local okBucket, consumed = MCF_Invoke(Blocks.Bucket.RightClick)
                if okBucket and consumed == true then return true end
            end
-- 玻璃瓶：对着水方块右键装水（水方块保留，只换手里的物品）。
-- 放在桶之后：两者手持物品不同，谁都不会抢对方的右键。
            if Blocks.Bottle ~= nil and type(Blocks.Bottle.RightClick) == "function" then
                local okBottle, consumed = MCF_Invoke(Blocks.Bottle.RightClick)
                if okBottle and consumed == true then return true end
            end
-- 饥饿游戏：手持 TNT 右键 = 扔出点燃的 TNT（不放置）。拦在放置之前：
-- TNT 本身是方块，不拦会被下面的 PlaceAtMouse 直接放到地上。
-- 扔出的判定 / 消耗 / 模式开关都在 throwables.lua 的 item.use 绑定里；
-- 这里只负责"该模式下把 TNT 的右键从放置改成 item.use"。
            if Grid.Input.rightPress == true then
                local heldName0 = nil
                if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
                    local hb0 = MCFPlayers.UI.Hotbar
                    if type(hb0) == "table" and type(hb0.heldBlock) == "string"
                        and hb0.heldBlock ~= "" then
                        heldName0 = hb0.heldBlock
                    end
                end
-- ★ MCF_Invoke 的第一个返回值是 pcall 成功标志，函数返回值在第二个 ——
-- 必须解包两个再判（写成 `MCF_Invoke(...) == true` 恒为真，TNT 会在
-- 所有模式都被改道投掷，永远放不下来）。
                if heldName0 == "tnt"
                    and type(Grid.Explosion) == "table"
                    and type(Grid.Explosion.IgniteAllowed) == "function" then
                    local okIgnite, throwAllowed =
                        MCF_Invoke(Grid.Explosion.IgniteAllowed, "throw")
                    if okIgnite and throwAllowed == true
                        and type(MCFRegistry) == "table"
                        and type(MCFRegistry.EmitItem) == "function" then
                        local uctx0 = { item = "tnt", col = col, row = row, handled = false }
                        MCF_Invoke(MCFRegistry.EmitItem, "item.use", "tnt", nil, uctx0)
                        if uctx0.cancelled == true or uctx0.handled == true then return true end
                    end
                end
            end
            local held = Blocks.Mining.heldBlock
            if type(held) == "string" and held ~= "" then
                local ok = Blocks.Mining.PlaceAtMouse(held)
                if ok then return true end
            end
-- 手上的东西既不是方块也没地方放：留给外部模组的 item.use（火把、药水、卷轴之类）
-- item.use 是一次性动作（喝药 / 点火把），按住绝不连发：
-- 只认按下沿，否则长按右键会把手上的消耗品一口气全用光。
            if Grid.Input.rightPress == true then
                local heldName = nil
                if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
                    local hb = MCFPlayers.UI.Hotbar
                    if type(hb) == "table" and type(hb.heldBlock) == "string"
                        and hb.heldBlock ~= "" then
                        heldName = hb.heldBlock
                    end
                end
                if heldName ~= nil and type(MCFRegistry) == "table"
                    and type(MCFRegistry.EmitItem) == "function" then
                    local uctx = { item = heldName, col = col, row = row, handled = false }
                    MCF_Invoke(MCFRegistry.EmitItem, "item.use", heldName, nil, uctx)
                    if uctx.cancelled == true or uctx.handled == true then return true end
                end
            end
        end
    end
-- 左键：给鼠标所在格打标记（同一格再点一次取消）
-- 只认"按下沿"：按住左键时引擎会连发 down，不去重的话标记会被疯狂开关。
    if key == Config.SpritePlaceKey and down then
        if Grid.Input.leftCapture ~= true and Grid.Input.leftPress == true then
            if col ~= nil then
                local marked = Marks.ToggleUser(col, row)
                Util.LogVerboseWide(L"[MCF] 标记 ", GridGrid.CellKey(col, row),
                    marked and L" 已加上" or L" 已取消")
            end
        end
        return false
    end
-- 右键：取消鼠标所在格的标记（同样只认按下沿）
    if key == Config.SpriteRemoveKey and down then
        if Grid.Input.rightPress == true then
            if col ~= nil then
                local removed = Marks.RemoveUser(col, row)
                Util.LogVerboseWide(L"[MCF] 取消标记 ", GridGrid.CellKey(col, row),
                    removed and L" 已移除" or L" 原本就没有标记")
            end
        end
        return false
    end
    return false
end
-- 取得本机最近一次鼠标格
function Grid.Input.GetLastCell()
    return Grid.Input.lastCell
end
