-- scripts/01_bridge.lua —— 本模组访问核心模组的唯一通道。
-- 跨模组只能调根 script.lua 里的全局函数，所以这里把用到的入口包一层：
-- 解析目标路径 -> 调 -> 失败回退到明确的默认值（绝不返回半张表）。
-- 只保留注册链与三叉戟回收真正用到的接口；界面相关的查询已随界面一起
-- 迁到 _MCF_world 的功能站框架，本模组不再需要它们。
MCFE = MCFE or {}
local B = {}
MCFE.Bridge = B
-- 统一日志：写 log.txt；离线 / 编辑器环境静默
local function Log(text)
    local line = "[MCFE] " .. tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok then return end
    end
    if type(LogToFile) == "function" then MCF_Invoke(LogToFile, line) end
end
B.Log = Log
-- 跨模组调用：token 走 MCF_Target 粘性解析，参数恒为数组（对端按 unpack 展开）。
-- 核心模组的查询接口统一返回 { ok=, data= } 信封，这里就地拆开：
-- 失败返回 nil，成功但有 data 就返回 data，其余（注册回执这类）原样返回。
local function Call(token, name, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return nil
    end
    local target = MCF_Target(token)
    if type(target) ~= "string" or target == "" then return nil end
    local ok, value = MCF_Invoke(MCF_CallScript, target, -1, name, args or {}, nil)
    if not ok then return nil end
    if type(value) == "table" then
        if value.ok == false then return nil end
        if value.ok == true and value.data ~= nil then return value.data end
    end
    return value
end
B.Call = Call
-- 未拆信封的调用：注册接口的失败回执里带 err，拆了就看不到原因
function B.CallRaw(token, name, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return nil
    end
    local target = MCF_Target(token)
    if type(target) ~= "string" or target == "" then return nil end
    local ok, value = MCF_Invoke(MCF_CallScript, target, -1, name, args or {}, nil)
    if not ok then return nil end
    return value
end
-- 共同事件发件箱：{ name = ..., payload = ... } 的有界队列。
-- 统一攒到本脚本自己的物理帧再发：点击发生在面板回调里，直接 SendScriptEvent
-- 会被引擎丢弃。载荷按 %q 包裹后受 112 字节上限约束。
local outbox = {}
local OUTBOX_MAX = 64
local PAYLOAD_MAX = 112
local EVENT_SCRIPT = nil
-- 本脚本文本名（事件收件人必须是发起方自己的脚本，否则整条被丢弃）
local function SelfScript()
    if type(EVENT_SCRIPT) == "string" and EVENT_SCRIPT ~= "" then return EVENT_SCRIPT end
    if type(MCF_Target) == "function" then
        local ok, v = MCF_Invoke(MCF_Target, "_mcf_enchant")
        if ok and type(v) == "string" and v ~= "" then EVENT_SCRIPT = v end
    end
    return EVENT_SCRIPT
end
function B.QueueEvent(name, payload)
    if type(name) ~= "string" or name == "" then return false end
    if type(payload) ~= "string" or payload == "" then return false end
    if #string.format("%q", payload) > PAYLOAD_MAX then
        Log("event payload too long, dropped: " .. tostring(#payload) .. " " .. name)
        return false
    end
    if #outbox >= OUTBOX_MAX then
        Log("event backlog full, dropped: " .. name)
        return false
    end
    outbox[#outbox + 1] = { name = name, payload = payload }
    return true
end
-- 物理帧调用：按入队顺序发送，发送失败保留队头等下一帧
function B.FlushEvents()
    if #outbox == 0 then return 0 end
    if type(SendScriptEvent) ~= "function" then return 0 end
    local script = SelfScript()
    if script == nil then return 0 end
    local sent = 0
    while #outbox > 0 and sent < 8 do
        local e = outbox[1]
        local ok = MCF_Invoke(SendScriptEvent, e.name, string.format("%q", e.payload),
            script, true)
        if ok ~= true then break end
        table.remove(outbox, 1)
        sent = sent + 1
    end
    return sent
end
function B.ResetEvents()
    outbox = {}
end
-- 带附魔的发放：写入第一个能盛的格子并广播；返回是否落地
function B.GiveEnchanted(pid, item, count, dur, ench)
    if type(item) ~= "string" or item == "" then return false end
    local pack = ench
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(ench)
    end
    local ok = Call("_mcf_players", "actors_inventory_give_enchanted",
        { pid, item, math.floor(tonumber(count) or 1), dur, pack })
    return ok == true
end
-- 共同帧号：本模组自己的 data 里没有核心模组的帧号，由 Update(frame) 存进来。
-- 只在物理帧可信；显示帧读到的仍是上一个物理帧的值（表现层够用）。
local frameCache = 0
function B.SetFrame(frame)
    local n = tonumber(frame)
    if n ~= nil then frameCache = math.floor(n) end
end
function B.Frame()
    return frameCache
end
