-- 主包统一回调装配；玩家/物品和世界在同一个 data 中运行。
local SID = MCF_SID -- 主包路径实例
local names = { "Load", "Update", "OnUpdate", "OnDraw", "OnRestart", "Cleanup", "OnLoad", "OnKey", "OnControlActivated" } -- 需要合并的引擎回调
local core = {} -- 原框架回调
for i = 1, #names do core[names[i]] = _G[names[i]] end
SID.Load("modules/actors_entry.lua")
SID.Load("scripts/player/lifecycle.lua")
local actors = {} -- 原玩家/物品分派回调
for i = 1, #names do actors[names[i]] = _G[names[i]] end
for i = 1, #names do _G[names[i]] = core[names[i]] end
local pending = "load" -- 仅本地的生命周期请求，等引擎恢复共同数据后兑现
local gameStartPending = false -- 进入方式参数
local orbs = Grid.ExperienceOrbs -- 经验球生命周期入口
local coreSeek = OnSeek -- 框架原有回放恢复
local function Call(callback, ...) -- 按顺序调用模块回调并保留消费结果
    if type(callback) == "function" then return callback(...) end
end
function Load(gameStart) -- Load 只登记本地请求，禁止提前访问 data
    pending = "load"
    orbs.Detach()
    gameStartPending = gameStart
    MCFNet.ready = false
-- API 铁律：Load 阶段 data **还没有被引擎赋值**，所以这里只写"本机标记"，
-- 不读不写 data。真正的全量初始化在 Update 第一次调用时由 P.BootAll 执行
-- （见 scripts/player/sync.lua 的 Update 包装）。
    MCFNet.bootReason = "rejoin"
    if MCFPlayers ~= nil and type(MCFPlayers.BootReset) == "function" then
        MCFPlayers.BootReset()
    end
end
function OnLoad() -- 引擎可能单独通知 OnLoad，初始化统一留给首个物理帧
end
function OnPreSeek() -- 回放中间阶段不读取尚未恢复的共同表
    pending = "seek"
    MCFNet.bootReason = "seek"
    if MCFPlayers ~= nil and type(MCFPlayers.BootReset) == "function" then
        MCFPlayers.BootReset()
    end
end
function OnSeekStart()
    pending = "seek"
    MCFNet.bootReason = "seek"
    if MCFPlayers ~= nil and type(MCFPlayers.BootReset) == "function" then
        MCFPlayers.BootReset()
    end
end
function OnSeek()
    pending = "seek"
    MCFNet.ready = false
    MCFNet.bootReason = "seek"
    if MCFPlayers ~= nil and type(MCFPlayers.BootReset) == "function" then
        MCFPlayers.BootReset()
    end
end
function OnRestart() -- 重开只清除旧局共同结构；初始化留给下一物理帧
    if McfScriptDisabled() then return end
    orbs.Detach()
    orbs.View.Reset()
    data.mcfExperienceOrbs = nil
    data.mcfExplosionLedger = nil
    data.mcfPlayers = nil
    data.mcfRules = nil
    data.mcfInventoryTransactions = nil
    data.mcfInvFragments = nil
    data.mcfDropFragments = nil
    data.mcfPlayerStateSync = nil
-- 回城火药：换局丢掉所有读条条目，别把上一局的倒计时带进新局
    data.mcfBWReturn = nil
    data.mcfBWReturnTokens = nil
    pending = "restart"
    MCFNet.ready = false
    MCFNet.bootReason = "restart"
    if MCFPlayers ~= nil and type(MCFPlayers.BootReset) == "function" then
        MCFPlayers.BootReset()
    end
end
function Update(frame) -- 世界先推进，人物后推进；判胜读取同帧共同记录
    if McfScriptDisabled() then return end
    if pending ~= nil then
        local action = pending -- 本次生命周期动作
        pending = nil
        if action == "restart" then
            Call(core.OnRestart)
            Call(actors.OnRestart)
        elseif action == "seek" then
            Call(coreSeek)
            Call(actors.Load, false)
        else
            -- 把首个物理帧号一起传下去：gameStart 已弃用且恒为 true，框架靠这个帧号
            -- 区分"全新一局（frame<=1）/ 退出重进或中途加入（frame>1）"。
            Call(core.Load, gameStartPending, frame)
            Call(actors.Load, gameStartPending)
        end
        orbs.View.Load()
        Grid.Explosion.Bind()
        MCFItems.BindSpawnFragments()
        orbs.Bind(frame)
        MCFNet.ready = false
    end
    Call(core.Update, frame)
    Call(actors.Update, frame)
    orbs.Update(frame)
    orbs.View.Refresh(frame)
    Call(MCFRules.Update, frame)
    if MCFLog and MCFLog.FlushCounts then MCFLog.FlushCounts(frame) end
    -- 注册器的外部内容要等世界侧（_mcf_world）就位才能提交；队列空了就是一次判断。
    if MCFRegistry ~= nil and type(MCFRegistry.FlushWorld) == "function" then
        MCF_Invoke(MCFRegistry.FlushWorld)
    end
end
function OnUpdate(delta, interpolationFactor) -- 表现入口在首个物理帧完成恢复后才开放；第二参是引擎物理帧插值因子
    if pending then return end
    Call(core.OnUpdate, delta, interpolationFactor)
    Call(actors.OnUpdate, delta, interpolationFactor)
    orbs.View.Draw(delta)
end
function OnDraw(delta)
    if pending then return end
    Call(core.OnDraw, delta)
    Call(actors.OnDraw, delta)
end
-- Ctrl+W：开 / 关胜利检查（共同规则）
local ruleCtrl = false -- 本机 Ctrl 是否按着（引擎把修饰键当独立按键送进来）
local function CtrlRuleKey(key, down)
    if key == "left control" or key == "right control" then
        ruleCtrl = (down == true)
        return false -- 修饰键不吞：人物模块还要拿它记 State.ctrlDown
    end
-- 绑定表优先："关闭 / 开启胜利检查"的键可以在快捷键面板里改
    local grid = Grid
    local KB = (type(grid) == "table") and grid.Keybinds or nil
    if type(KB) == "table" and type(KB.Match) == "function" then
        -- 修饰键状态由 TrackModifiers 维护，这里不重复记
        return false
    end
    if key ~= "w" or ruleCtrl ~= true then return false end
    if down ~= true then return false end
    if type(grid) == "table" and type(grid.Input) == "table"
        and type(grid.Input.ToggleRules) == "function" then
        MCF_Invoke(grid.Input.ToggleRules)
    end
    return true -- 吞掉这次按下，别顺带让人物跳一下
end
-- MSF 设置面板是否开着（bridge.Pump 轮询 MSF_IsOpen 的缓存值）
local function MsfSettingsOpen()
    if type(MCF_MSF) ~= "table" or type(MCF_MSF.PanelOpen) ~= "function" then
        return false
    end
    local ok, open = MCF_Invoke(MCF_MSF.PanelOpen)
    return ok and open == true
end
-- 诊断计数器：只记前 12 条按键，用来证明"引擎到底有没有把按键送到模组"
local keyTrace = 0
function OnKey(key, down)
    if pending then return false end
    if MCF_ConsoleActive() then return false end
    local KB = (type(Grid) == "table") and Grid.Keybinds or nil
    if type(key) == "string" and type(KB) == "table"
        and type(KB.TrackModifiers) == "function" then
-- 修饰键状态必须在这里（整条链的最上游）更新：
-- 人物模块（actors）跑在网格模块（core）之前，而它读的就是 KB.ctrlDown /
-- KB.shiftDown。以前只有 core 那一路调用 TrackModifiers，人物模块读到的是
-- 上一次事件留下的旧值 —— 靠"修饰键和主键是两个独立事件"侥幸对上，
-- 改键支持更复杂的组合之后就会错位。
        MCF_Invoke(KB.TrackModifiers, key, down)
    end
-- 画质档位已移入 MSF 模组设置注册，不再有内置画质面板 / 按钮
    -- Key trace: keyboard keys only. Mouse clicks used to consume the whole
    -- budget (12 mouse-left lines), so we could not tell whether the engine
    -- delivers keyboard keys to the mod at all.
    local isMouseKey = string.sub(tostring(key), 1, 5) == "mouse"
    if keyTrace < 24 and isMouseKey ~= true then
        keyTrace = keyTrace + 1
        local kb = (type(Grid) == "table") and Grid.Keybinds or nil
        if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
            MCF_Invoke(MCFLog.Write, "[MCF.Key] ", tostring(key) .. " down=" .. tostring(down == true)
                .. " ctrl=" .. tostring(kb ~= nil and kb.ctrlDown == true)
                .. " shift=" .. tostring(kb ~= nil and kb.shiftDown == true)
                .. " alt=" .. tostring(kb ~= nil and kb.altDown == true))
        end
    end
-- ★ 快照键（Ctrl+P）单独记一条，不吃 keyTrace 的 24 条预算。
--   历史现象：Ctrl+P 按下去日志里一个字都没有，因为前 24 个按键（移动/攻击）
--   早把 trace 额度烧光了，排查时完全看不出"按键到底有没有送到模组"。
--   这条只在命中 dump 绑定时打，频率极低，不会刷屏。
    if isMouseKey ~= true and type(key) == "string"
        and type(Grid) == "table" and type(Grid.Keybinds) == "table"
        and type(Grid.Keybinds.Match) == "function" then
        local okDump, isDump = MCF_Invoke(Grid.Keybinds.Match, "dump", key, down)
        if okDump and isDump == true then
            if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
                MCF_Invoke(MCFLog.Write, "[MCF.Key] ",
                    "dump key reached integration: " .. tostring(key) .. " down=" .. tostring(down == true))
            end
        end
    end
-- ★ 改键捕获态闸门：必须放在所有派发**之前**。
-- 以前这个判断只写在 scripts/input.lua（core 那一路）里，而这里先派发
-- actors —— 于是"等待按新键"的时候，按 W 角色照样跳、按 E 照样开背包、
-- 按左键照样挥砍、按 1~9 照样换格。捕获期间任何键都只归面板。
    if type(key) == "string" and type(Grid) == "table"
        and type(Grid.Hotkeys) == "table"
        and type(Grid.Hotkeys.Capturing) == "function" then
-- ★ MCF_Invoke 的第一个返回值是 pcall 成功标志，函数返回值在第二个 ——
-- 这里必须解包两个再判，写成 MCF_Invoke(...) == true 恒为真。
        local okCapture, capturing = MCF_Invoke(Grid.Hotkeys.Capturing)
        if okCapture and capturing == true then
            local okCap, consumed = MCF_Invoke(Grid.Hotkeys.OnKeyCapture, key, down)
            return okCap and consumed == true
        end
    end
-- ★ 设置面板开着时我的世界所有热键让路：键盘事件不再派发给人物 / 网格
-- 两路（E 背包 / P 皮肤 / 各组合键全部失效）。只拦键盘 —— 设置界面的
-- 点击 / 滚轮还要走 06_lifecycle 的鼠标分支。返回 false 不吞键：
-- _MSF 自己的关面板键和文本输入照常收到。
    if isMouseKey ~= true and MsfSettingsOpen() then return false end
    if type(key) == "string" and CtrlRuleKey(key, down) then return true end
    -- Dimension hotkeys (Ctrl+A) must be claimed here, before the actors module:
    -- the player module swallows a/d/w/s as movement keys, so by the time the key
    -- would reach core (Grid.Api.OnKey -> Grid.Api.DimKey) it is already gone.
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.DimKey) == "function" then
        local okDim, hit = MCF_Invoke(Grid.Api.DimKey, key, down)
        if okDim and hit == true then return true end
    end
-- 血月筑城商店：打开时 B / E / Esc 先由商店面板认领，避免背包开关与商店状态错位
    if type(Grid) == "table" and type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.OnKey) == "function" then
        local okShopKey, claimedShopKey = MCF_Invoke(Grid.BloodmoonShop.OnKey, key, down)
        if okShopKey and claimedShopKey == true then return true end
    end
-- 观察者不再把按键转给死亡观战（观战只在死亡后激活，见 player/spectate.lua），
-- 观察者走和普通玩家一样的按键路径，镜头交给引擎原生观察者模式。
    local handled = Call(actors.OnKey, key, down) -- 玩家先处理背包和操控
    if handled == true then return true end
-- grid 组的"追加键"在这里翻译成原生鼠标键（挖掘 = 左键 / 放置 = 右键）。
-- 只翻译给 core 这一路：放在派发 actors 之前的话，把"放置方块"绑到 F，
-- 按 F 会连拉弓 / 举盾 / 进食一起走一遍 —— 玩家要的只是"放方块"。
    local gridKey = key
    if type(key) == "string" and type(KB) == "table"
        and type(KB.AltActionOf) == "function" then
        local alt = KB.AltActionOf(key, "grid", down)
        if alt ~= nil and type(alt.native) == "string" and alt.native ~= "" then
            gridKey = alt.native
        end
    end
    return Call(core.OnKey, gridKey, down) == true
end
function OnControlActivated(name, code, doubleClick)
    if pending then return false end
    if Call(actors.OnControlActivated, name, code, doubleClick) == true then return true end
    return Call(core.OnControlActivated, name, code, doubleClick) == true
end
function Cleanup() -- 清理本机对象，原世界检查点由框架处理
    orbs.View.Cleanup()
    orbs.Detach()
    if pending then return end
    Call(actors.Cleanup)
    Call(core.Cleanup)
    MCFNet.ready = false
    pending = "load"
end
-- 客户端加入：把事件交给本地名称映射，只影响本机 UI
function OnClientJoined(clientId, details)
    local P = rawget(_G, "MCFPlayers")
    if type(P) == "table" and type(P.ClientMap) == "table"
        and type(P.ClientMap.OnJoined) == "function" then
        MCF_Invoke(P.ClientMap.OnJoined, clientId, details)
    end
end
-- 客户端离开：清理本地名称映射中的旧绑定
function OnClientLeft(clientId, teamId)
    local P = rawget(_G, "MCFPlayers")
    if type(P) == "table" and type(P.ClientMap) == "table"
        and type(P.ClientMap.OnLeft) == "function" then
        MCF_Invoke(P.ClientMap.OnLeft, clientId, teamId)
    end
end
-- 客户端换队：更新本地名称映射的候选槽位
function OnClientChangedTeam(clientId, teamIdFrom, teamIdTo)
    local P = rawget(_G, "MCFPlayers")
    if type(P) == "table" and type(P.ClientMap) == "table"
        and type(P.ClientMap.OnChangedTeam) == "function" then
        MCF_Invoke(P.ClientMap.OnChangedTeam, clientId, teamIdFrom, teamIdTo)
    end
end
