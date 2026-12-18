local SID = MCF_SID -- 共用主包路径
MCFActors = MCFActors or {}
MCFActors.MOD_PATH = SID.ModPath
MCFActors.MODULES = { "items", "players", "potions" }
-- 注册器在 script/01_bootstrap.lua 里已载入（早于 blocks）；这里只做保险：
-- 若因加载顺序异常没装上，补一次。
if MCFRegistry == nil then
    SID.Load("modules/registry/script.lua")
end
-- 按合并前的 priority 顺序载入：物品(25) -> 玩家(30)。
SID.Load("modules/items/script.lua")
SID.Load("modules/players/script.lua")
SID.Load("modules/players/events.lua")  -- 跨端事件接收端（从 players/script.lua 拆出）
SID.Load("modules/players/api.lua")     -- actors_* 对外接口（从 players/script.lua 拆出）
SID.Load("modules/players/spawn.lua")   -- 出生/复活点/出生计划/重进接管（从 players/script.lua 拆出）
-- 回调派发表：键名与 MCFActors.MODULES 对应，按合并前的 priority 顺序执行。
-- potions 的表在文件尾部才装载，所以这里只能用取值的闭包，不能直接写 MCFPotions。
local MODULE_TABLES = {
    items = function() return MCFItems end,
    players = function() return MCFActors end,
    potions = function() return MCFPotions end,
}
local reported = {}
-- 逐个模块派发同名回调；某个模块出错只记一行日志，不影响别的模块。
-- ★ 错误按次数节流重报（首次 + 每 200 次），不再"只记一次"：
-- Update 链里的每帧错误被 pcall 吞掉后，表现是人物动画永远定格在最后一帧
-- （人还能动，动画不动），而旧日志只在第一帧留一行 —— 排障时根本对不上时间。
-- 持续错误每 200 帧左右重记一行，日志才能和"卡住"的时间点对上。
local function Dispatch(name, ...)
    local handled = false
    local i
    for i = 1, #MCFActors.MODULES do
        local key = MCFActors.MODULES[i]
        local getter = MODULE_TABLES[key]
        local mod = (type(getter) == "function") and getter() or nil
        if type(mod) == "table" and type(mod[name]) == "function" then
            local ok, ret = MCF_Invoke(mod[name], ...)
            if not ok then
                local tag = tostring(key) .. "." .. tostring(name)
                reported[tag] = (reported[tag] or 0) + 1
                if reported[tag] == 1 or (reported[tag] % 200) == 0 then
                    if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
                        MCF_Invoke(MCFLog.Err, "Actors", "module callback failed (x"
                            .. tostring(reported[tag]) .. "): " .. tag .. " :: " .. tostring(ret))
                    end
                end
            elseif ret == true then
                handled = true
            end
        end
    end
    return handled
end
-- 事件广播总线：跨模组事件注册 / 回调
local eventListeners = {}
local eventOrder = {}
local eventReported = {}
local EVENT_LIMIT = 32
local function EventListenerKey(token, path)
    return tostring(token or "") .. "|" .. tostring(path or "")
end
-- 把外部传进来的注册参数规整成内部记录；不合法的返回 nil。
local function NormalizeEventListener(args)
    if type(args) ~= "table" then return nil end
    local fn = args["function"] or args.fn or args.callback
    if type(fn) ~= "string" or fn == "" then return nil end
    local path = args.path or args.script or args.callScript
    if type(path) ~= "string" or path == "" then return nil end
    local token = args.token or args.from or args.id
    return {
        token = tostring(token or path),
        path = path,
        ["function"] = fn,
    }
end
local function RemoveEventListener(key)
    if eventListeners[key] == nil then return false end
    eventListeners[key] = nil
    eventReported[key] = nil
    local n = 0
    local i
    for i = 1, #eventOrder do
        if eventOrder[i] ~= key then
            n = n + 1
            eventOrder[n] = eventOrder[i]
        end
    end
    for i = n + 1, #eventOrder do eventOrder[i] = nil end
    return true
end
-- 注册一个事件监听（重复注册只更新回调函数名，不重复入表）
function MCFActors.RegisterEventListener(args)
    local sub = NormalizeEventListener(args)
    if sub == nil then return false end
    local key = EventListenerKey(sub.token, sub.path)
    if eventListeners[key] == nil then
        if #eventOrder >= EVENT_LIMIT then return false end
        eventOrder[#eventOrder + 1] = key
    end
    eventListeners[key] = sub
    eventReported[key] = nil
    return true
end
-- 注销：可以传注册参数，也可以只传 token 字符串
function MCFActors.UnregisterEventListener(args)
    if type(args) == "table" then
        local sub = NormalizeEventListener(args)
        if sub == nil then return false end
        return RemoveEventListener(EventListenerKey(sub.token, sub.path))
    end
    local token = tostring(args or "")
    if token == "" then return false end
    local removed = false
    local i
    for i = #eventOrder, 1, -1 do
        local key = eventOrder[i]
        local sub = eventListeners[key]
        if sub == nil or sub.token == token then
            if RemoveEventListener(key) then removed = true end
        end
    end
    return removed
end
function MCFActors.EventListenerCount()
    return #eventOrder
end
-- 广播一批事件：按注册顺序逐个 MCF_CallScript 回调
-- 返回成功送达的监听方数量
function MCFActors.BroadcastEvents(events, frame)
    if type(events) ~= "table" then return 0 end
    if #eventOrder == 0 then return 0 end
    if type(MCF_CallScript) ~= "function" then return 0 end
    local payload = {
        frame = math.floor(tonumber(frame) or 0),
        events = events,
    }
    local delivered = 0
    local i
    for i = 1, #eventOrder do
        local key = eventOrder[i]
        local sub = eventListeners[key]
        if sub ~= nil then
            local ok, err = MCF_Invoke(MCF_CallScript, sub.path, -1, sub["function"], { payload }, nil)
            if ok then
                delivered = delivered + 1
            elseif eventReported[key] ~= true then
                eventReported[key] = true
                if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
                    MCF_Invoke(MCFLog.Err, "Actors", "event listener failed: "
                        .. tostring(sub.path) .. " :: " .. tostring(err))
                end
            end
        end
    end
    return delivered
end
-- 事件总线对外入口（MCF_CallScript 只能调到根 script.lua 里的全局函数）
function mcf_actors_event_register(args)
    local ok = MCFActors.RegisterEventListener(args)
    return { ok = ok == true, listeners = MCFActors.EventListenerCount() }
end
function mcf_actors_event_unregister(args)
    local ok = MCFActors.UnregisterEventListener(args)
    return { ok = ok == true, listeners = MCFActors.EventListenerCount() }
end
function Load(gameStart)
    Dispatch("Load", gameStart)
end
function Update(frame)
    if type(frame) == "number" then
        MCF_TargetRewarm(frame)
    end
    Dispatch("Update", frame)
end
function OnUpdate(timeDelta, interpolationFactor)
    Dispatch("OnUpdate", timeDelta, interpolationFactor)
end
function OnDraw(timeDelta)
    Dispatch("OnDraw", timeDelta)
end
function OnRestart()
    Dispatch("OnRestart")
end
function Cleanup()
    Dispatch("Cleanup")
end
function OnLoad()
    Dispatch("OnLoad")
end
-- 控制台 / 聊天输入框正在收字时，所有快捷键都必须让路
function MCF_ConsoleActive()  -- 控制台 / 聊天输入框是否正在收字
    if type(IsConsoleActive) ~= "function" then return false end
    local ok, active = pcall(IsConsoleActive)
    return ok and active == true
end
-- 按键 / 控制台回调：子模块各自实现，按模块顺序派发；任一模块返回 true 即视为已消费
function OnKey(key, down)
-- 控制台 / 聊天输入中：不处理任何快捷键（需求 ）
    if MCF_ConsoleActive() then return false end
    return Dispatch("OnKey", key, down)
end
function OnControlActivated(name, code, doubleClick)
    return Dispatch("OnControlActivated", name, code, doubleClick)
end
-- 框架推语言用的入口（MCF_CallScript 只能调到根 script.lua 里的全局函数）
function mcf_log_SetLanguage(name)
    if MCFLog ~= nil and type(MCFLog.SetLanguage) == "function" then
        local ok, accepted = MCF_Invoke(MCFLog.SetLanguage, name)
        if ok and accepted == true then return true end
    end
    return false
end
-- 日志总控开关：框架（_MCF）用 MCF_LogDebug 事件广播到每个模组
-- 参数是 "1" / "0"（可能带引号）
function MCF_LogDebug(params)  -- 关键错误日志（MCFLog.Err）不受开关影响，永远写出。
    local s = tostring(params or "")
    s = string.gsub(s, "^[%s\"']+", "")
    s = string.gsub(s, "[%s\"']+$", "")
    local on = (s == "1" or s == "true" or s == "on")
    if type(MCFLog) == "table" and type(MCFLog.SetDebug) == "function" then
        MCF_Invoke(MCFLog.SetDebug, on)
    end
    return on
end
SID.Load("scripts/player/wool_team.lua")  -- 羊毛归队纯逻辑（先于 sync 装载）
SID.Load("scripts/player/sync.lua")  -- 载入原子物品事务和共同状态隔离
SID.Load("scripts/player/actions_sync.lua")  -- 载入食物 命中 拾取和死亡操作门禁
-- 药水与酿造：必须在 sync / actions_sync 之后（要 MCFNet.SharedCall 与 Vitals.Normalize），
-- 在 integration 装配回调之前（Update 由它派发）。
SID.Load("modules/potions/script.lua")
