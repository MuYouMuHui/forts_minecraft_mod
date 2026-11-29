-- player/vitals/08_shield.lua —— 盾牌 / 持盾状态机
local __MCF_SCOPE = MCFModules.vitals
local V = __MCF_SCOPE.V
-- 本机盾牌状态（每个玩家 id 一条；实际上只有自己被操控时有值）
V.shield = {
    owner = nil,        -- 谁的盾
    holdFrame = nil,    -- 触发抬盾的那一帧（算抬盾延迟）
    blocking = false,   -- 已经展开（举盾中；切换模式下会一直保持）
    pressFrame = nil,
    pressed = false,
}
-- 配置 / 日志
local function ShieldCfg()
    if type(MCFActors) ~= "table" or type(MCFActors.Settings) ~= "table" then return nil end
    return MCFActors.Settings.Shield
end
local function Tag()
    local cfg = ShieldCfg()
    if cfg ~= nil and type(cfg.LogTag) == "string" and cfg.LogTag ~= "" then return cfg.LogTag end
    return "[MCF.Shield]"
end
local function SLog(evt, msg)
    local cfg = ShieldCfg()
    if cfg ~= nil and cfg.Diag == false then return end
    if type(LogToFile) ~= "function" then return end
    local tail = ""
    if msg ~= nil and tostring(msg) ~= "" then tail = " | " .. tostring(msg) end
    MCF_Invoke(LogToFile, Tag() .. " " .. tostring(evt) .. tail)
end
local function SecToFrames(sec)
    local n = math.floor((tonumber(sec) or 0) * 25 + 0.5)
    if n < 0 then n = 0 end
    return n
end
local function PidOf(actor)
    if type(actor) ~= "table" then return nil end
    return actor.playerId or actor.id
end
-- 手持判定
function V.IsShieldHeld(actor)
    if type(actor) ~= "table" then return false end
    local item = nil
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, got = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(got) == "string" then item = got end
    end
    if item == nil or item == "" then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.HoldKindOf) ~= "function" then
        return false
    end
    local okK, kind = MCF_Invoke(MCFPlayers.HoldKindOf, item)
    return okK and kind == "shield"
end
-- 是否正在举盾（给动画层 / 物理层用）
function V.IsBlocking(actor)
    if V.shield.blocking ~= true then return false end
    if type(actor) == "table" then
        local pid = PidOf(actor)
        if V.shield.owner ~= nil and pid ~= V.shield.owner then return false end
    end
    return true
end
-- 某个 playerId 现在是否在举盾（不要求是本机操控的人物）
function V.IsBlockingPid(pid)
    pid = tonumber(pid)
    if pid == nil then return false end
    if V.shield.owner == pid then return V.shield.blocking == true end
    if type(MCFActors) ~= "table" or type(MCFActors.List) ~= "function" then
        return false
    end
    local ok, list = MCF_Invoke(MCFActors.List)
    if ok ~= true or type(list) ~= "table" then return false end
    local i
    for i = 1, #list do
        local a = list[i]
        if type(a) == "table" then
            local apid = tonumber(a.playerId) or tonumber(a.id)
            if apid == pid then return a.blockActive == true end
        end
    end
    return false
end
-- 共享格挡状态（rec.blocking）—— 让"格挡减伤"在各端算出同样的数
local function CanonicalRecord(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    return byId[tostring(tonumber(pid) or pid)]
end
-- 某个 playerId 现在是否"在举盾"（共同口径；记录还没有时退回本机状态）
function V.IsBlockingShared(pid)
    local rec = CanonicalRecord(pid)
    if type(rec) == "table" then return rec.blocking == true end
    return V.IsBlockingPid(pid)
end
-- 写共同记录；值真的变了才广播。返回 true = 这次发了事件
local pushedPid, pushedValue = nil, nil
local function PushBlocking(pid, on, frame)
    pid = tonumber(pid)
    if pid == nil then return false end
    local want = (on == true)
    local rec = CanonicalRecord(pid)
-- 记录里已经是这个值（事件已经回来过）：同步一下缓存，不再发包
    if type(rec) == "table" and (rec.blocking == true) == want then
        pushedPid, pushedValue = pid, want
        return false
    end
-- 刚发过同一个值、回执还没回来：不重复刷包
    if pushedPid == pid and pushedValue == want then return false end
    pushedPid, pushedValue = pid, want
    if type(SendScriptEvent) ~= "function" then return false end
    local now = math.floor(tonumber(frame) or 0)
    local body = string.format("%d|%d|%d", pid, now, want and 1 or 0)
    SLog("state.send", body)
    MCF_Invoke(SendScriptEvent, "MCF_PlayerShieldState", string.format("%q", body),
        MCF_Target("_mcf_players"), true)
    return true
end
-- 只清本端记录、不广播：破盾事件本身是全网广播的，
-- 每个端在处理它的那一刻把 blocking 抹掉即可（见 V.OnShieldBreak）。
local function ClearBlockingLocal(pid)
    local key = tonumber(pid) or pid
    local rec = CanonicalRecord(key)
    if type(rec) == "table" then rec.blocking = false end
-- 发送缓存一起复位：破盾后再举盾要能重新发包，不能被"刚发过 true"挡住
    if pushedPid == key then pushedValue = false end
end-- 同步事件接收端：所有端把"某人现在举不举盾"落到自己的共同记录里
function MCF_PlayerShieldState(params)
    if type(params) ~= "string" then return false end
    local ps, fs, ss = params:match("^(%d+)|(%d+)|(%d+)$")
    local pid, on = tonumber(ps), tonumber(ss)
    if pid == nil or on == nil then return false end
    local rec = CanonicalRecord(pid)
    if type(rec) ~= "table" then return false end
    rec.blocking = (on == 1)
    rec.blockingFrame = math.floor(tonumber(fs) or 0)
    return true
end
-- 格挡减伤：给 02_survival 的 V.OnHit 调用（护甲之前）
-- 返回 缩放后的伤害, 是否被完全挡下
function V.BlockDamage(pid, dmg, source)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then return dmg, false end
    local scale = tonumber(cfg.DamageScale)
    if scale == nil then return dmg, false end
    if scale >= 1 then return dmg, false end
    if scale < 0 then scale = 0 end
-- 来源白名单：表不存在 = 全部可格挡；表存在 = 只认表里为 true 的
    local list = cfg.BlockSources
    if type(list) == "table" then
        local key = tostring(source or "")
        if list[key] ~= true then return dmg, false end
    end
    if not V.IsBlockingShared(pid) then return dmg, false end
    local raw = tonumber(dmg) or 0
    local scaled = math.floor(raw * scale + 0.5)
    if scaled < 0 then scaled = 0 end
    if scaled == raw then return scaled, false end
    return scaled, (scaled <= 0)
end
-- 右键按下：举盾 / 收盾
-- 返回 true = 这次右键属于盾牌（调用方必须吞键：不挖、不放方块、不近战）
-- 返回 false = 手里不是盾（交给下游逻辑）
local REPEAT_GAP_FRAMES = 8 -- 两次 down 间隔超过它 = 新的一次按下（0.32 秒）
-- 这一串重复 down 是不是"同一次按下"：只有真正的新按下返回 true
local function PressIsFresh(now)
    local last = tonumber(V.shield.pressFrame)
    local same = (V.shield.pressed == true) and last ~= nil
        and (now - last) < REPEAT_GAP_FRAMES
    V.shield.pressFrame = now
    V.shield.pressed = true
    return not same
end
function V.ShieldStart(actor, frame)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then return false end
    if type(actor) ~= "table" then return false end
    if not V.IsShieldHeld(actor) then return false end
    local pid = PidOf(actor)
    local now = math.floor(tonumber(frame) or 0)
-- 换人了（上一个 owner 的盾还没收）：先清干净，别把状态串到别人身上
    if V.shield.owner ~= nil and V.shield.owner ~= pid then
        V.shield.holdFrame = nil
        V.shield.blocking = false
        V.shield.pressed = false
        V.shield.pressFrame = nil
    end
    V.shield.owner = pid
    local toggle = (cfg.ToggleMode ~= false)
    if toggle and not PressIsFresh(now) then
        return true
    end
-- 已经在等延迟或已经举起来
    if V.shield.blocking == true or V.shield.holdFrame ~= nil then
        if toggle then
-- 切换模式：这一次按下 = 收盾 / 取消抬盾
            V.shield.blocking = false
            V.shield.holdFrame = nil
            SLog("toggle.lower", string.format("pid=%s frame=%d", tostring(pid), now))
        end
        return true
    end
    V.shield.holdFrame = now
    SLog("start.in", string.format("pid=%s frame=%d delayFrames=%d toggle=%s",
        tostring(pid), now, SecToFrames(cfg.RaiseDelaySec), tostring(toggle)))
-- 延迟为 0：立刻展开（配置允许）
    if SecToFrames(cfg.RaiseDelaySec) <= 0 then
        V.shield.blocking = true
        V.shield.holdFrame = nil
        SLog("raise.immediate", string.format("pid=%s", tostring(pid)))
    end
    return true
end
-- 右键松开（输入层唯一入口）
-- 返回 true = 这次松开属于盾牌（调用方吞键）
function V.ShieldRelease(actor, frame)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then return false end
    if cfg.ToggleMode == false then return V.ShieldStop(actor, frame) end
-- 松开一律结束这一串 down：哪怕这一次按下被锁定 / 被忽略，边沿也要复位
    V.shield.pressed = false
    V.shield.pressFrame = nil
    if type(actor) ~= "table" then
-- 人物没了（下线/死亡）：状态必须清，否则下次复活还挂着"举盾"
        if V.shield.blocking == true or V.shield.holdFrame ~= nil then
            V.shield.blocking = false
            V.shield.holdFrame = nil
            V.shield.owner = nil
            return true
        end
        return false
    end
-- 手里已经不是盾了：让这次松开自由通过（可能是弓的放箭 / 别的右键逻辑）
    if not V.IsShieldHeld(actor) then return false end
-- 不是本人的盾（换了操控对象）：同样放行
    if V.shield.owner ~= nil and V.shield.owner ~= PidOf(actor) then return false end
    return true
end
-- 右键松开（按住模式的旧语义：收盾）
-- 返回 true = 这次松开属于盾牌（调用方吞键，避免松手那一刻去挖方块）
function V.ShieldStop(actor, frame)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then return false end
    V.shield.pressed = false
    V.shield.pressFrame = nil
    if type(actor) ~= "table" then
-- 人物没了（下线/死亡）：无论如何都要清状态，否则下次复活还挂着"举盾"
        if V.shield.blocking == true or V.shield.holdFrame ~= nil then
            V.shield.blocking = false
            V.shield.holdFrame = nil
            V.shield.owner = nil
            return true
        end
        return false
    end
    local pid = PidOf(actor)
    local wasShieldTouch = (V.shield.owner == pid)
        and (V.shield.blocking == true or V.shield.holdFrame ~= nil)
    if not wasShieldTouch then return false end
    V.shield.blocking = false
    V.shield.holdFrame = nil
    SLog("stop", string.format("pid=%s frame=%s", tostring(pid),
        tostring(frame)))
    return true
end
-- 每帧维护（04_movement 的人循环里调用，传入共享物理帧）
-- 做三件事：
-- 1) 抬盾延迟到点 → 真正展开
-- 2) 手里换掉了 → 自动收盾（举着别的武器还蹲着走会很怪）
-- 3) 人物死了 → 清状态
function V.ShieldStep(actor, frame)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then
        if V.shield.blocking == true or V.shield.holdFrame ~= nil then
            V.shield.blocking = false
            V.shield.holdFrame = nil
            V.shield.owner = nil
        end
-- 盾牌系统被关掉：把共同记录里的"举盾"一并撤掉，别让减伤继续生效
        if type(actor) == "table" then PushBlocking(PidOf(actor), false, frame) end
        return false
    end
    if type(actor) ~= "table" then return false end
    local pid = PidOf(actor)
-- 不是本人的盾：本机只管自己被操控这一份
    if V.shield.owner ~= nil and pid ~= V.shield.owner then return false end
    if V.shield.owner == nil then
-- 本机没有盾状态 = 不举盾。把共同记录一起清掉：
-- 复活 / 换操控对象 / 重进后残留的 blocking=true 会一直白送减伤。
        PushBlocking(pid, false, frame)
        return false
    end
    local now = math.floor(tonumber(frame) or 0)
-- ①抬盾延迟
    if V.shield.holdFrame ~= nil then
        if not V.IsShieldHeld(actor) then
    -- 按着延迟期间把盾换掉了：直接放弃，不要凭空举起一个不存在的盾
            V.shield.holdFrame = nil
            return false
        end
        if (now - V.shield.holdFrame) >= SecToFrames(cfg.RaiseDelaySec) then
            V.shield.blocking = true
            V.shield.holdFrame = nil
            SLog("raise", string.format("pid=%s frame=%d", tostring(pid), now))
        end
    end
-- ②举着盾却换了手持：自动收
    if V.shield.blocking == true and not V.IsShieldHeld(actor) then
        V.shield.blocking = false
        SLog("auto-close", string.format("pid=%s reason=not-held", tostring(pid)))
    end
-- ③人物死了
    if type(MCFPlayers) == "table" and type(MCFPlayers.Vitals) == "table"
        and MCFPlayers.Vitals.IsDown ~= nil then
        local okDown, down = MCF_Invoke(MCFPlayers.Vitals.IsDown, actor)
        if okDown and down == true then
            V.shield.blocking = false
            V.shield.holdFrame = nil
-- 切换模式的按下标记一起清：倒地时收不到松手事件，留着会让复活后第一下右键被吞
            V.shield.pressed = false
            V.shield.pressFrame = nil
        end
    end
-- ④把本帧的格挡状态写进共同记录（值没变不会发事件）
    PushBlocking(pid, V.shield.blocking == true, now)
    return V.shield.blocking == true
end
-- 破盾核心：只写状态，不管"谁通知的"
local function BreakCore(pid, frame, attackerPid, kbDir, actor)
    local cfg = ShieldCfg()
    if cfg == nil or cfg.Enabled ~= true then return false end
    local now = math.floor(tonumber(frame) or 0)
-- 只认"本机操控的这个人"的盾：
-- owner 已经有值 → 必须就是他；owner 还是空 → 只有被破的正是本机操控者才接手。
-- （老代码是 `owner = pid or owner`：对着一个 ghost 的破盾事件一拳打下来，
--   本机的盾状态会被"过户"给 ghost，之后 ShieldStep 一直 owner 不匹配 = 罢工。）
    if V.shield.owner ~= nil then
        if pid ~= nil and V.shield.owner ~= pid then return false end
    elseif pid ~= nil then
        local mePid = nil
        if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
            local okMe, me = MCF_Invoke(MCFActors.GetControlled)
            if okMe and type(me) == "table" then mePid = PidOf(me) end
        end
        if mePid == nil or mePid ~= pid then return false end
        V.shield.owner = pid
    end
    V.shield.blocking = false
    V.shield.holdFrame = nil
    SLog("broken", string.format("pid=%s by=%s frame=%d kbDir=%s",
        tostring(pid), tostring(attackerPid), now, tostring(kbDir)))
-- 破盾表现：让 rig 抖一下
    if cfg.ShakeOnBreak == true and type(actor) == "table" then
        actor.shakeBoss = 0.45
        actor.shakeBossFrame = now
    end
    return true
end
-- 被斧头破盾
function V.ShieldBroken(actor, attacker, frame, kbDir)
    if type(actor) ~= "table" then return false end
-- 只有"真的举着"才谈得上被破 —— 手里拿着盾但没举起来，斧头不该有额外效果
    if V.shield.blocking ~= true then return false end
    local attackerPid = (type(attacker) == "table") and PidOf(attacker) or attacker
    return BreakCore(PidOf(actor), frame, attackerPid, kbDir, actor)
end
-- 攻击方：把"我破了他的盾"发出去
function V.SendShieldBreak(targetPid, frame, kbDir)
    local pid = tonumber(targetPid)
    if pid == nil then return false end
    if type(SendScriptEvent) ~= "function" then return false end
    local attackerPid = 0
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, a = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(a) == "table" then attackerPid = PidOf(a) or 0 end
    end
    local now = math.floor(tonumber(frame) or 0)
    local dir = tonumber(kbDir) or 0
    if dir > 0 then dir = 1 elseif dir < 0 then dir = -1 else dir = 0 end
    local payload = string.format("%d|%d|%d|%d", attackerPid, pid, now, dir)
    SLog("break.send", payload)
    SendScriptEvent("MCF_PlayerShieldBreak", string.format("%q", payload),
        MCF_Target("_mcf_players"), true)
    return true
end
-- 目标端：收到破盾事件
function V.OnShieldBreak(params, frame)
    if type(params) ~= "string" then return false end
    local as, ps, fs, ks = params:match("^(%d+)|(%d+)|(%d+)|([%-]?%d+)$")
    local attackerPid = tonumber(as)
    local pid = tonumber(ps)
    local brkFrame = tonumber(fs)
    local kbDir = tonumber(ks)
    if pid == nil or brkFrame == nil then return false end
-- 先抹共同记录（各端一致），再走本机状态机
    ClearBlockingLocal(pid)
    if V.shield.owner == nil or V.shield.owner ~= pid then
-- 被破的不是本机操控的这个人（ghost / 队友）：共同记录已抹掉，本机无需再动
        return false
    end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
        local ok, list = MCF_Invoke(MCFActors.List)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local a = list[i]
                if type(a) == "table" and PidOf(a) == pid then actor = a break end
            end
        end
    end
    if V.shield.blocking ~= true then
-- 已经收起来了（或者本地早就判定过）：顺手把等待中的抬盾取消
        V.shield.holdFrame = nil
        return false
    end
    return BreakCore(pid, brkFrame, attackerPid, kbDir, actor)
end
-- 清状态（人物销毁 / 换角色 / 复活）
function V.ShieldReset(actor)
    local pid = PidOf(actor)
    if pid ~= nil and V.shield.owner ~= nil and V.shield.owner ~= pid then return false end
    V.shield.owner = nil
    V.shield.holdFrame = nil
    V.shield.blocking = false
    V.shield.pressed = false
    V.shield.pressFrame = nil
    if pid ~= nil then
        local rec = CanonicalRecord(pid)
        if type(rec) == "table" then rec.blocking = false end
    end
    return true
end
