-- scripts/01_bridge.lua —— 本模组访问核心模组的唯一通道。
-- 跨模组只能调根 script.lua 里的全局函数，所以这里把每个用到的主包入口
-- 包一层：解析目标路径 → 调 → 失败回退到明确的默认值（绝不返回半张表）。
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
-- 点击发生在面板回调里，此时直接 SendScriptEvent 会被引擎丢弃；
-- 统一攒到本脚本自己的物理帧再发。载荷按 %q 包裹后受 112 字节上限约束。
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
-- 本机操控人物的稳定编号（引擎 id 会复用，只有它跨重建稳定）
function B.LocalPid()
    local v = Call("_mcf_players", "mcf_player_local_id", {})
    local pid = tonumber(v)
    if pid == nil or pid <= 0 then return nil end
    return math.floor(pid)
end
-- 整片背包快照：{ ok=true, items={ {slot,item,count,dur,ench}, ... } }；读不到返回 nil
function B.SlotMap(pid)
    local ret = Call("_mcf_players", "actors_inventory_slot_map", { pid })
    if type(ret) ~= "table" or ret.ok ~= true then return nil end
    if type(ret.items) ~= "table" then ret.items = {} end
    return ret
end
-- 单格读取：{ item=,count=,dur=,ench= } 或 nil
function B.SlotGet(pid, slot)
    local ret = Call("_mcf_players", "actors_inventory_slot_get", { pid, slot })
    if type(ret) ~= "table" or type(ret.item) ~= "string" then return nil end
    return ret
end
-- 写一格（本机预测 + 事务广播）：item 为空 = 清格
function B.SetSlot(pid, slot, item, count, dur, ench)
    local pack = ench
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(ench)
    end
    local ok = Call("_mcf_players", "actors_inventory_slot_set",
        { pid, slot, item or "", tonumber(count) or 0, dur, pack })
    return ok == true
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
-- 扣经验等级：核心模组在同一共同帧内完成"先验后扣"，返回 true 才算扣成功
function B.XpSpend(pid, levels, token)
    if type(token) ~= "string" or token == "" then return false end
    local payload = string.format("%d|%d|%s", math.floor(tonumber(pid) or 0),
        math.max(1, math.floor(tonumber(levels) or 1)), token)
    local ok = Call("_mcf", "MCF_XP_Spend", { payload })
    return ok == true
end
-- 经验快照："level|frac|pool"；拿不到返回 0|0|0
function B.XpSnapshot(pid)
    local text = Call("_mcf", "mcf_xp_snapshot", { tostring(math.floor(tonumber(pid) or 0)) })
    if type(text) ~= "string" then return 0, 0, 0 end
    local l, f, p = text:match("^(%-?%d+)|([%-%d%.]+)|(%-?%d+)$")
    return math.floor(tonumber(l) or 0), tonumber(f) or 0, math.floor(tonumber(p) or 0)
end
-- 某一格的方块名；空气 / 查询失败返回 nil
function B.BlockAt(col, row)
    if col == nil or row == nil then return nil end
    local name = Call("_mcf", "mcf_api_GetBlockAt", { col, row })
    if type(name) == "string" and name ~= "" then return name end
    return nil
end
-- 格子中心的世界坐标
function B.WorldFromCell(col, row)
    local pos = Call("_mcf", "mcf_api_WorldFromCell", { col, row })
    if type(pos) ~= "table" then return nil, nil end
    return tonumber(pos.x), tonumber(pos.y)
end
-- 共同帧掉落生成（各端同帧生成同一颗）；key 必须全局唯一
function B.SpawnShared(item, count, x, y, key, vx, vy, delay, drag, dim, dur, ench)
    local pack = ench
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(ench)
    end
    local ok = Call("_mcf_items", "mcf_items_spawn_shared", { item, count, x, y, key,
        vx or 0, vy or 0, delay or 0, drag or 0.94, math.floor(tonumber(dim) or 0),
        dur, pack })
    return ok == true
end
-- 物品定义查询：返回 def 表（label / sprite / blockIcon / maxStack / durability）
function B.ItemDef(item)
    if type(item) ~= "string" or item == "" then return nil end
    local ret = Call("_mcf_items", "mcf_items_define", { item })
    if type(ret) ~= "table" then return nil end
    local def = (type(ret.data) == "table") and ret.data or ret
    if type(def) ~= "table" then return nil end
    return def
end
-- 物品最大堆叠
function B.MaxStack(item)
    local n = tonumber(Call("_mcf_items", "mcf_items_max_stack", { item }))
    if n == nil or n < 1 then return 64 end
    return math.floor(n)
end
-- 面板互斥：占用核心模组的镜头锁，打开界面期间玩家不能拖镜头
function B.UiAcquire(key)
    local ok = Call("_mcf_players", "mcf_ui_acquire", { tostring(key or "enchant") })
    return ok == true
end
function B.UiRelease(key)
    local ok = Call("_mcf_players", "mcf_ui_release", { tostring(key or "enchant") })
    return ok == true
end
-- 全家族是否已有界面开着（背包 / 工作台 / 酿造台 / 商店）
function B.AnyPanelOpen()
    local ret = Call("_mcf_players", "mcf_ui_state", {})
    if type(ret) == "table" and ret.anyOpen == true then return true end
    return false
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
-- 当前维度：方块表上的视图维度优先。
-- 共同事件里各端的本机维度可能不同，只有 Blocks.viewDim 被事件上下文压成
-- 目标维度（方块破坏链就是这么做的），所以它才是一致的那一份。
function B.Dim()
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        return math.floor(tonumber(Blocks.viewDim))
    end
    if Dim ~= nil and type(Dim.LocalIndex) == "function" then
        local ok, v = MCF_Invoke(Dim.LocalIndex)
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    return 0
end
