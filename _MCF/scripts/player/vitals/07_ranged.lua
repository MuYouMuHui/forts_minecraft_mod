-- player/vitals/07_ranged.lua —— 玩家侧弓箭桥（拉弓状态机 + 发射 + 阶段）
local __MCF_SCOPE = MCFModules.vitals
local V = __MCF_SCOPE.V
-- 本机拉弓状态（每个玩家 id 一条；实际上只有自己被操控时有值）
-- syncedStage：上一次**已经广播出去**的拉弓阶段（0..3），
-- 用于去重（见 V.BowStageSync）。阶段没变就不发，一次拉弓最多 4 条。
-- aimFrame / aimDx / aimDy：瞄准方向的上次广播帧号与上次广播的值（单位化后的
-- 方向向量 ×1000 的整数）。用于节流 + 去重（见 V.BowAimSync）。
V.bow = { owner = nil, startFrame = nil, charge = 0, stage = 0, ready = false,
    missFrames = 0, fullDrawPlayed = false, lastFireFrame = nil,
    syncedStage = 0, aimFrame = nil, aimDx = 0, aimDy = 0 }
-- 配置
local function RangedCfg()
    if type(MCFActors) ~= "table" or type(MCFActors.Settings) ~= "table" then return nil end
    return MCFActors.Settings.Ranged
end
local function Ranged()
    return MCFModules ~= nil and MCFModules.ranged or nil
end
-- 面板是否打开：vitals 不在 players 模块的作用域，只能问它暴露的 UIState
local function PanelOpen()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.UIState) ~= "table"
        or type(MCFPlayers.UIState.AnyOpen) ~= "function" then
        return false
    end
    local ok, open = MCF_Invoke(MCFPlayers.UIState.AnyOpen)
    return ok and open == true
end
-- 右键是否还按着：由 06_lifecycle 在 UI 吞键之前记录。
-- 查不到就按"还按着"处理：宁可多拉一秒，也不能凭空放箭
local function MouseRightHeld()
    local control = nil
    if type(MCFActors) == "table" then control = MCFActors.Control end
    if type(control) ~= "table" or type(control.IsHeld) ~= "function" then
        return true
    end
    local ok, held = MCF_Invoke(control.IsHeld, "mouse right")
    if not ok then return true end
    return held == true
end
-- atan2 兜底：Lua 5.1 标准库有 math.atan2，但个别沙盒会裁掉
-- （rig/actor/01_parts.lua:70-83 有同款实现，这里独立一份，
-- 避免在 player/vitals 上下文里跨模块取函数）
local function Atan2(y, x)
    if type(math.atan2) == "function" then return math.atan2(y, x) end
    if x > 0 then return math.atan(y / x) end
    if x < 0 then
        if y >= 0 then return math.atan(y / x) + math.pi end
        return math.atan(y / x) - math.pi
    end
    if y > 0 then return math.pi * 0.5 end
    if y < 0 then return -math.pi * 0.5 end
    return 0
end
-- 本机散布因子：引擎**本地**随机 GetRandomFloatLocal，返回 [-1, 1]
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数；
-- 本地随机不进共享确定性流，只有发射端会走这条路径，不会造成各端分叉）
local function LocalSpreadUnit()
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, -1, 1)
        if ok and type(v) == "number" and v == v then
            if v < -1 then v = -1 end
            if v > 1 then v = 1 end
            return v
        end
    end
    -- API 缺失（仅加载早期 / 单测）：不散布
    return 0
end
-- 已拉时长（秒）：共享物理帧为主，帧号停住时回落到本机真实时间
local function RealNow()
    if type(GetRealTime) ~= "function" then return nil end
    local ok, t = MCF_Invoke(GetRealTime)
    if ok and type(t) == "number" then return t end
    return nil
end
local function DrawElapsed(now, start)
    local secs = (now - start) / 25  -- 帧 -> 秒
    local realStart = tonumber(V.bow.startReal)
    if realStart ~= nil then
        local t = RealNow()
        if t ~= nil and (t - realStart) > secs then secs = t - realStart end
    end
    if secs < 0 then secs = 0 end
    return secs
end
-- 音效上报（★ 已改为"只报事件，不做播放决策"）
-- 历史：这里原本是 PlaySound(cfg.SoundDraw / cfg.SoundFire ...)，把
-- config/ranged.lua 里的路径直接当类别键丢给 MCFPlayers.SoundEvents.Fx，
-- 于是"哪个事件、从多高发、多久不重复"散落在 ranged 配置里。
-- 现在：弓音效的**播放方式全部由 _MCF/scripts/sound.lua 决定**。
-- 本文件只报"发生了什么"：
-- bow_draw 开始拉弓（带 stage）
-- bow_full 拉满
-- bow_fire 放箭
-- bow_noarrow 没箭 / 空弦
-- bow_stage 阶段推进（stage 变了才发，由 sound.lua 决定是否发声）
-- 事件经 _MCF_actors 的 SoundEvents 广播（和攻击/受伤同一条链路，多端一致），
-- sound.lua 侧按 kind 的 bow_ 前缀转进 HandleBowOneShot。
local function BowSound(kind, actor, info, frame)
    kind = tostring(kind or "")
    if kind == "" then return 0 end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.SoundEvents) ~= "table" then return 0 end
    local E = MCFPlayers.SoundEvents
    local pid, x, y, up = nil, nil, nil, nil
    if type(actor) == "table" then
        pid = tonumber(actor.playerId or actor.id)
        x, y = tonumber(actor.x), tonumber(actor.y)
        up = tonumber(actor.upSign)
    elseif actor ~= nil then
        pid = tonumber(actor)
    end
-- ① 有真实坐标：走 Point（带自己的 x/y，sound.lua 只负责选路径与抬高）
    if x ~= nil and y ~= nil and type(E.Point) == "function" then
        local merged = {}
        if type(info) == "table" then
            local k, v
            for k, v in pairs(info) do merged[k] = v end
        end
        if pid ~= nil then merged.pid = pid end
        local ok, got = MCF_Invoke(E.Point, "bow_" .. kind, x, y, up, merged, frame)
        if ok and type(got) == "number" then return got end
    end
-- ② 只有 pid：交给 E.Fx 自己 Locate
    if pid ~= nil and type(E.Fx) == "function" then
        local ok, got = MCF_Invoke(E.Fx, "bow_" .. kind, pid, info, frame)
        if ok and type(got) == "number" then return got end
    end
    return 0
end
-- 远程武器音效的跨端复刻通道：拉弓 / 装填状态机只在本机跑（按键只在操控端
-- 发生），MCFActors 的事件总线又是进程内的 —— 弓 / 弩的音效事件其他端永远
-- 收不到（攻击音效听得到是因为 combat_fx 另走 SendScriptEvent 复刻，远程
-- 武器此前没有这条通道）。发射端把音效种类与出手点随引擎同步事件广播，
-- 各端收到后按 pid 重走本地事件总线（自己的人物跳过，本机已经播过）。
local RANGED_FX_CODE = {
    bow_fire = 1, crossbow_shoot = 2,
    crossbow_load_start = 3, crossbow_load_middle = 4,
    crossbow_load_end = 5, crossbow_noarrow = 6,
}
local RANGED_FX_KIND = {
    [1] = "bow_fire", [2] = "crossbow_shoot",
    [3] = "crossbow_load_start", [4] = "crossbow_load_middle",
    [5] = "crossbow_load_end", [6] = "crossbow_noarrow",
}
local function LocalClientIdx()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return math.floor(tonumber(v) or 0) end
    end
    return 0
end
-- pid 是否属于本机客户端（playerId = 客户端号 * 10000 + 角色号，MCF 稳定键约定）
local function IsOwnPid(pid)
    return math.floor((tonumber(pid) or 0) / 10000) == LocalClientIdx()
end
-- 发射端：广播一条远程武器音效。坐标缺省用人物脚底（sound.lua 会统一抬到
-- 胸口，与本地事件同一口径）；本机人物不广播 —— 本地总线已经播过。
local function RangedFxSend(kind, actor)
    local code = RANGED_FX_CODE[kind]
    if code == nil then return false end
    if type(SendScriptEvent) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local pid, x, y, up = nil, nil, nil, nil
    if type(actor) == "table" then
        pid = tonumber(actor.playerId) or tonumber(actor.id)
        x = tonumber(actor.x)
        y = tonumber(actor.y)
        up = tonumber(actor.upSign)
    elseif actor ~= nil then
        pid = tonumber(actor)
    end
    if pid == nil or pid == 0 or not IsOwnPid(pid) then return false end
    if x == nil or y == nil then return false end
    if up ~= 1 and up ~= -1 then up = 1 end
    local packet = table.concat({
        tostring(math.floor(pid)), tostring(code),
        string.format("%.0f", x), string.format("%.0f", y), tostring(up),
    }, "|")
    return MCF_Invoke(SendScriptEvent, "MCF_PlayerRangedFx",
        string.format("%q", packet), MCF_Target("_mcf_players"), true) == true
end
-- 接收端（SendScriptEvent 全局入口）：复刻其他玩家的弓 / 弩音效
-- packet = "pid|code|x|y|up"
function MCF_PlayerRangedFx(params)
    if type(params) ~= "string" then return false end
    local ps, cs, xs, ys, us =
        params:match("^(%d+)|(%d+)|([%-]?%d+)|([%-]?%d+)|(%-?1)$")
    if ps == nil then return false end
    local pid, code = tonumber(ps), tonumber(cs)
    local x, y, up = tonumber(xs), tonumber(ys), tonumber(us)
    if pid == nil or pid == 0 or code == nil or x == nil or y == nil then return false end
-- 自己的人物：本机已经播过（发射端本地总线先响）
    if IsOwnPid(pid) then return true end
    local kind = RANGED_FX_KIND[code]
    if kind == nil then return false end
    local E = nil
    if type(MCFPlayers) == "table" then E = MCFPlayers.SoundEvents end
    if type(E) ~= "table" or type(E.Point) ~= "function" then return false end
-- 走本地事件总线（Point 带出手点坐标），sound.lua 只负责选路径 / 抬高 / 节流
    MCF_Invoke(E.Point, kind, x, y, up, { pid = pid }, nil)
    return true
end
-- 旧 PlaySound 空壳已删除：弓音效只剩 BowSound 一条出口。
-- 如果别的地方还传 cfg.SoundXxx 进来，那是漏改，应当在那边改成 BowSound。
-- 当前手持是不是弓
function V.IsBow(actor)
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
    if okK and kind == "bow" then
-- 还必须是"已注册的弓武器"，否则只当普通物品
        local R = Ranged()
        if R ~= nil and type(R.Defs) == "table"
            and type(R.Defs.GetWeapon) == "function" then
            return R.Defs.GetWeapon("bow") ~= nil
        end
        return true
    end
    return false
end
-- 诊断日志
local DIAG_EVERY = 5
local function EmitDiag(line)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok, ret = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok and ret ~= false then return true end
    end
    if type(LogToFile) == "function" then
        local ok, ret = MCF_Invoke(LogToFile, line)
        if ok and ret ~= false then return true end
    end
    if type(Log) == "function" then MCF_Invoke(Log, line) end
    return false
end
local function DiagOn()
    local cfg = RangedCfg()
    if cfg ~= nil and cfg.Diag == false then return false end
    return true
end
local function RLog(evt, msg)
    if not DiagOn() then return end
    local tail = ""
    if msg ~= nil and tostring(msg) ~= "" then tail = " | " .. tostring(msg) end
    EmitDiag("[MCF.Ranged][bow] " .. tostring(evt) .. tail)
end
-- 帧号可能停住不动，所以节流计数用本机自增，不依赖 frame
local diagTick = 0
local function RLogEvery(evt, msg)
    diagTick = diagTick + 1
    if (diagTick % DIAG_EVERY) ~= 0 then return end
    RLog(evt, msg)
end
-- 状态快照：一行写全"判断是不是弓 / 有没有在拉 / 蓄了多少"
-- 查一次就能排除：手持变了、背包被清空、动画没进拉弓态
function V.BowSnapshot(actor)
    local held, kind = "?", "?"
    local pid = (type(actor) == "table")
        and tostring(actor.playerId or actor.id) or ("(actor=" .. type(actor) .. ")")
    if type(actor) == "table" then
        if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
            local ok, got = MCF_Invoke(MCFActors.HeldItemName, actor)
            if ok then held = tostring(got) end
        end
        if type(MCFPlayers) == "table" and type(MCFPlayers.HoldKindOf) == "function" then
            local ok, got = MCF_Invoke(MCFPlayers.HoldKindOf, held)
            if ok then kind = tostring(got) end
        end
    end
    local isBow = false
    if type(actor) == "table" then
        local ok, v = MCF_Invoke(V.IsBow, actor)
        if ok then isBow = (v == true) end
    end
    return string.format(
        "pid=%s held=%s kind=%s isBow=%s drawing=%s charge=%.3f stage=%d",
        pid, held, kind, tostring(isBow),
        tostring(V.bow.startFrame ~= nil),
        tonumber(V.bow.charge) or 0, math.floor(tonumber(V.bow.stage) or 0))
end
-- ★ 前置声明：BowStart 要在"按下右键那一刻"查背包里有没有箭，
--   而 CountArrows 定义在本文件靠后的放箭段落里。Lua 5.1 的 local function
--   只在声明点之后可见，提前调用会静默解析成"调用 nil"（报错被 MCF_Invoke 吞掉，
--   表现是拉弓直接失效而且没有任何日志），所以这里必须先占位。
local CountArrows
-- 开始拉弓
-- 返回 true = 已进入拉弓（调用方应吞掉这次左键）
function V.BowStart(actor, frame)
    local cfg = RangedCfg()
    if cfg == nil or cfg.Enabled ~= true then
        RLog("start.disabled", string.format("cfg=%s enabled=%s",
            tostring(cfg ~= nil), tostring(cfg ~= nil and cfg.Enabled)))
        return false
    end
    if type(actor) ~= "table" then
        RLog("start.no-actor", "actor=" .. type(actor))
        return false
    end
    if not V.IsBow(actor) then
-- 拿弓之外的东西按右键：正常放行（由原逻辑去放方块），留一行只为排除"以为拿了弓"
        RLog("start.no-bow", V.BowSnapshot(actor))
        return false
    end
    local pid = actor.playerId or actor.id
    local now = math.floor(tonumber(frame) or 0)
    RLog("start.in", V.BowSnapshot(actor) .. string.format(" frame=%d", now))
    if V.bow.startFrame ~= nil and V.bow.owner == pid then
-- 上一轮拉弓还挂着：这次按下只当作"继续拉"，绝不补射
-- 玩家再按一次右键的意图是继续瞄准，不是替上一发买单；只有松手才出箭。
        RLog("start.already", V.BowSnapshot(actor) .. string.format(
            " frame=%d startFrame=%s heldFrames=%s",
            now, tostring(V.bow.startFrame),
            tostring(now - (tonumber(V.bow.startFrame) or now))))
        return true
    end
-- 冷却中不允许再拉（lastFireFrame 在 BowFire 里写）
    local cooldownFrames = 0
    if cfg.Cooldown ~= nil then
        cooldownFrames = math.max(0, math.floor((tonumber(cfg.Cooldown) or 0) * 25))
    end
    if V.bow.lastFireFrame ~= nil and cooldownFrames > 0 then
        if now - V.bow.lastFireFrame < cooldownFrames then
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Ranged] bow start blocked by cooldown: %d/%d frames",
                    now - V.bow.lastFireFrame, cooldownFrames))
            end
            RLog("start.blocked", string.format("reason=cooldown held=%d/%d frame=%d",
                now - V.bow.lastFireFrame, cooldownFrames, now))
            return false
        end
    end
-- 没有箭就不许拉弓（需求）：在"开始拉弓"这一刻查一次背包。
-- 位置很有讲究：
-- · 放在冷却判定**之后** —— 上一发刚射完的那 1 帧里，玩家真正的原因是冷却；
-- · 放在写状态**之前** —— 拦下来就完全不进入拉弓：蓄力条不动、手持贴图不变、
--   姿势不抬，玩家看到的是"根本没拉起来"，而不是"拉满了却射出空气"。
-- 唯一例外是 ConsumeArrows = false 的免弹药模式：不扣箭，也就不必拦。
    if cfg.ConsumeArrows ~= false then
        local have = CountArrows(actor)
        if have == 0 then
            BowSound("noarrow", actor, { have = 0 }, now)
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Ranged] bow start blocked: no arrows pid=%s frame=%d",
                    tostring(pid), now))
            end
            RLog("start.blocked", string.format("reason=no-ammo have=%d frame=%d",
                have, now))
            return false
        end
    end
    V.bow.owner = pid
    V.bow.startFrame = now
    V.bow.startReal = RealNow()
    V.bow.charge = 0
    V.bow.stage = 0
    V.bow.ready = false
-- 拉弓容错计数归零（见 BowStep 里的 2 帧容错）
    V.bow.missFrames = 0
-- 为什么不是简单地 syncedStage = 0：
-- 上一轮如果异常结束（引擎吞掉了 key-up、面板把状态清了），
-- 最后一个**已经广播出去**的阶段可能是 3，远端屏幕上那张弓会一直
-- 停在 bow_pulling_2。这里先看旧的 syncedStage，非 0 就补发一条 0
-- 把远端纠回来，然后再归零开始本轮计数。
-- ★ 顺序不能反：BowStageSync 用 syncedStage 去重，先把 syncedStage 写 0
--   的话这条补发会被自己判成"重复包"直接吞掉（以前就是这个写法）。
    local prevSynced = tonumber(V.bow.syncedStage) or 0
-- 瞄准广播的"上次发了什么"也忘掉：新一轮拉弓必须重新发一条方向包，
-- 否则远端会一直停在"没在瞄准"上（手臂不跟随）
    V.BowAimClear(actor)
    if prevSynced ~= 0 then
        V.BowStageSync(actor, 0, "start.reset")
    end
    V.bow.syncedStage = 0
-- 开始拉弓上报（播不播/播什么由 sound.lua 的 C.Ranged.draw 决定）
    BowSound("draw", actor, { stage = 0, charge = 0 }, now)
    RLog("start.ok", string.format(
        "pid=%s startFrame=%d startReal=%s chargeTime=%.3fs minCharge=%.3f cooldownFrames=%d",
        tostring(pid), now, tostring(V.bow.startReal),
        tonumber(cfg.ChargeTime) or 1.2, tonumber(cfg.MinCharge) or 0.25,
        cooldownFrames))
    return true
end
-- 蓄力查询：返回 charge(0..1), stage(0..3)
function V.BowCharge(actor, frame)
    local cfg = RangedCfg()
    if cfg == nil or cfg.Enabled ~= true then return 0, 0 end
    if V.bow.startFrame == nil then return 0, 0 end
    if type(actor) == "table" then
        local pid = actor.playerId or actor.id
        if V.bow.owner ~= nil and pid ~= V.bow.owner then return 0, 0 end
    end
    local now = tonumber(frame) or 0
    local start = tonumber(V.bow.startFrame) or now
    local chargeTime = tonumber(cfg.ChargeTime) or 1.2
    if chargeTime <= 0 then chargeTime = 1.2 end
    local elapsed = DrawElapsed(now, start)  -- 帧 -> 秒（帧停住时回落到本机时间）
    local charge = elapsed / chargeTime
    if charge < 0 then charge = 0 end
    if charge > 1 then charge = 1 end
    local s0 = tonumber(cfg.Stage0) or 0.20
    local s1 = tonumber(cfg.Stage1) or 0.55
    local s2 = tonumber(cfg.Stage2) or 0.90
    local stage = 0
    if charge >= s2 then stage = 3
    elseif charge >= s1 then stage = 2
    elseif charge >= s0 then stage = 1
    end
    V.bow.charge = charge
    V.bow.stage = stage
    V.bow.ready = (charge >= (tonumber(cfg.MinCharge) or 0.25))
-- 放在这里而不是 BowStep：所有推进蓄力的路径（BowStep 正常推进、
-- 松手前的最后一次计算、快速点击后的重算）
-- 都必须经过 BowCharge，只有一个出口就不会漏阶段。
    V.BowStageSync(actor, stage, "charge")
-- 放在 BowCharge 里：蓄力推进 = 正在拉弓 = 手臂正跟着鼠标转，
-- 这三件事在时间上完全重合。节流在 BowAimSync 内部（AimSendEvery 帧
-- + 方向没变不发），所以这里每帧调用不会产生多余流量。
-- 远端拿到方向后会 SetAim(..., true)，手臂与挂在手臂上的弓一起摆过去。
    V.BowAimSync(actor, now)
-- 重点看两个字段：
-- frameStalled=true → 共享物理帧号在这一帧没有前进（State.sharedFrame
-- 没被 Actors.Tick 写入）。这时蓄力只能靠 realStart 兜底，
-- realStart=nil 就等于"永远蓄不满"，弓会一直停在初始贴图。
-- realStart=nil → GetRealTime 不可用，上面那条兜底整体失效。
    local stalled = (V.bow.lastSeenFrame ~= nil and now == V.bow.lastSeenFrame)
    V.bow.lastSeenFrame = now
    RLogEvery("charge.tick", string.format(
        "frame=%d start=%s elapsed=%.3fs charge=%.3f stage=%d ready=%s realStart=%s frameStalled=%s",
        math.floor(now), tostring(start), elapsed, charge, stage,
        tostring(V.bow.ready), tostring(V.bow.startReal), tostring(stalled)))
    return charge, stage
end
-- 给 04_movement 用的"当前阶段"（只读，不推进相位）
function V.BowStage(actor)
    if V.bow.startFrame == nil then return 0 end
    return math.floor(tonumber(V.bow.stage) or 0)
end
-- 同步：把本机的拉弓阶段广播出去
-- actor 可以传人物表，也可以直接传 playerId（BowCancel 里只有 pid）。
-- force = true 时绕过"阶段没变不发"的去重：只在"本地已经收弓、但远端可能
-- 还停在上一次丢包的拉弓姿势"这种纠错场景用，正常赶路不要开。
function V.BowStageSync(actor, stage, reason, force)
    local st = math.floor(tonumber(stage) or 0)
    if st < 0 then st = 0 end
-- 4 = 已装填（仅弩）：装填完成的瞬间就广播，观测端不用再查共同记录反推
    if st > 4 then st = 4 end
    local pid = nil
    if type(actor) == "number" then
        pid = actor
    elseif type(actor) == "table" then
        pid = tonumber(actor.playerId or actor.id)
    end
    if pid == nil then pid = tonumber(V.bow.owner) end
    if pid == nil or pid == 0 then return false end
-- 阶段没变：不发（这条判断就是全部节流逻辑；force 时跳过）
    if force ~= true and (tonumber(V.bow.syncedStage) or 0) == st then return false end
    V.bow.syncedStage = st
    if type(actor) == "table" and st > 0 and st < 4 then
        local ax, ay = tonumber(actor.x), tonumber(actor.y)
        if ax ~= nil and ay ~= nil and type(MCFPlayers) == "table"
            and type(MCFPlayers.SoundEvents) == "table"
            and type(MCFPlayers.SoundEvents.Point) == "function" then
            MCF_Invoke(MCFPlayers.SoundEvents.Point, "bow_stage", ax, ay,
                tonumber(actor.upSign), { pid = pid, stage = st }, nil)
        end
    end
    if MCFPlayers == nil or MCFPlayers.Remote == nil
        or type(MCFPlayers.Remote.SendBowStage) ~= "function" then
        return false
    end
    local ok, err = MCF_Invoke(MCFPlayers.Remote.SendBowStage, pid, st)
    RLog("stage.sync", string.format("pid=%s stage=%d reason=%s ok=%s err=%s",
        tostring(pid), st, tostring(reason or ""), tostring(ok), tostring(err)))
    return ok == true
end
-- 同步：把本机的**瞄准方向**广播出去（手臂持弓跟随鼠标 -> 别人也要看到）
function V.BowAimSync(actor, now)
    if type(actor) ~= "table" then return false end
    local cfg = RangedCfg()
    if type(cfg) == "table" and cfg.SyncAim == false then return false end
-- 目标玩家 id（本机拉弓的那个）
    local pid = tonumber(actor.playerId or actor.id) or tonumber(V.bow.owner)
    if pid == nil or pid == 0 then return false end
-- 节流：默认每 2 个物理帧一包（与本机 pose 的 SEND_EVERY 同频）
    local every = 2
    if type(cfg) == "table" then every = math.floor(tonumber(cfg.AimSendEvery) or 2) end
    if every < 1 then every = 1 end
    local f = tonumber(now) or 0
    local last = tonumber(V.bow.aimFrame)
    if last ~= nil and (f - last) < every then return false end
-- 方向（单位向量，世界坐标）；拿不到鼠标就不发，远端回退到动画摆位
    local dirX, dirY = V.BowAim(actor)
    if dirX == nil or dirY == nil then return false end
-- 放大成"瞄准点相对脚底的偏移量"（格），再 ×1000 变整数
    local dist = 3.0
    if type(cfg) == "table" then dist = tonumber(cfg.AimDistance) or 3.0 end
    if dist < 0.5 then dist = 0.5 end
    local dx = math.floor(dirX * dist * 1000 + 0.5)
    local dy = math.floor(dirY * dist * 1000 + 0.5)
-- 方向没变就不发（瞄准点几乎不动时这一步就吃掉所有流量）
    if (tonumber(V.bow.aimDx) or 0) == dx and (tonumber(V.bow.aimDy) or 0) == dy then
        return false
    end
    V.bow.aimFrame = f
    V.bow.aimDx, V.bow.aimDy = dx, dy
    if MCFPlayers == nil or MCFPlayers.Remote == nil
        or type(MCFPlayers.Remote.SendBowAim) ~= "function" then
        return false
    end
    return MCF_Invoke(MCFPlayers.Remote.SendBowAim, pid, dx, dy) == true
end
-- 本机瞄准广播状态的复位（收弓 / 发射 / 取消时调用）
function V.BowAimClear(actor)
    V.bow.aimFrame = nil
    V.bow.aimDx, V.bow.aimDy = 0, 0
    return true
end
-- 是否正在拉弓（给动画层用）
function V.IsDrawing(actor)
    if V.bow.startFrame == nil then return false end
    return V.IsBow(actor) == true
end
-- 手持是否是弓（给蓄力条用）
function V.IsBowHeld(actor)
    return V.IsBow(actor) == true
end
-- 当前瞄准角度（给"弓跟随鼠标转向"用）
-- 返回：方向单位向量 dx, dy（世界坐标）；拿不到鼠标返回 nil
function V.BowAim(actor)
    if type(actor) ~= "table" then return nil end
    local mx, my = nil, nil
    if type(MCFActors) == "table" and type(MCFActors.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(MCFActors.MouseWorld)
        if ok and x ~= nil and y ~= nil then mx, my = x, y end
    end
    if mx == nil and type(Grid) == "table" and type(Grid.Grid) == "table"
        and type(Grid.Grid.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(Grid.Grid.MouseWorld)
        if ok and x ~= nil and y ~= nil then mx, my = x, y end
    end
    if mx == nil or my == nil then return nil end
    local dx = mx - (tonumber(actor.x) or 0)
    local dy = my - (tonumber(actor.y) or 0)
    local len = math.sqrt(dx * dx + dy * dy)
    if len <= 1e-6 then return nil end
    return dx / len, dy / len
end
-- 放箭
-- 返回 true = 射出了一支箭
-- 日志小工具：reason = 静默出口的分类名，后面跟可变参数（字符串/数值）
local function FireLog(reason, ...)
    if type(LogToFile) ~= "function" then return end
    local n = select("#", ...)
    local parts = {}
    local i
    for i = 1, n do parts[i] = tostring((select(i, ...))) end
    local tail = ""
    if n > 0 then tail = " " .. table.concat(parts, " ") end
    MCF_Invoke(LogToFile, "[MCF.Ranged] bow fire aborted @" .. tostring(reason) .. ":" .. tail)
end
-- 从背包扣 1 支箭
local function TakeOneArrow(actor)
    if type(actor) ~= "table" then return false end
    if type(MCFPlayers) ~= "table" then return false end
    local P = MCFPlayers
    local item = "arrow"
    local Set = P.SetSlotAndBroadcast
-- 找第一个有箭的格子
    local slot, count = nil, 0
    if type(P.Slots) == "function" then
        local okS, slots = MCF_Invoke(P.Slots, actor)
        if okS and type(slots) == "table" then
-- 槽号升序，保证"总扣最靠前的那个格子"，两端表现一致、不会乱跳格
            local keys = {}
            for k, e in pairs(slots) do
                if type(k) == "number" and type(e) == "table"
                    and e.item == item and (tonumber(e.count) or 0) > 0 then
                    keys[#keys + 1] = k
                end
            end
            table.sort(keys)
            if #keys > 0 then
                slot = keys[1]
                count = tonumber(slots[slot].count) or 0
            end
        end
    end
    if slot == nil or count <= 0 then return false end
    if type(Set) == "function" then
        local left = count - 1
        if left > 0 then
            local okW = MCF_Invoke(Set, actor, slot, item, left)
            return okW == true
        end
        local okW = MCF_Invoke(Set, actor, slot, nil, 0)
        return okW == true
    end
-- 兜底：只改本机数据
    if type(P.RemoveItem) == "function" then
        local okR = MCF_Invoke(P.RemoveItem, actor, item, 1)
        return okR == true
    end
    return false
end
-- 背包里有多少支箭（"没有箭就不发射 / 不拉弓 / 不装填"的判定）
-- ★ 这里不能用 local function：BowStart 在文件上面就已经要调用它了，
--   见文件顶部的 local CountArrows 前置声明。
-- 返回值 -1 = 接口不可用 —— 一律当成"有箭"：宁可让玩家打出去，
-- 也不要把"读不到计数"变成"弓弩全废"。
CountArrows = function(actor)
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.Count) ~= "function" then
-- 拿不到计数就当成"有箭"：宁可让玩家射出去，也不要因为接口缺失变成"弓废了"
        return -1
    end
    local ok, n = MCF_Invoke(MCFPlayers.Count, actor, "arrow")
    if not ok then return -1 end
    return math.floor(tonumber(n) or 0)
end
function V.BowFire(actor, frame)
    local cfg = RangedCfg()
    if cfg == nil or cfg.Enabled ~= true then
        FireLog("config", "Ranged config missing or Enabled~=true")
        return false
    end
    if type(actor) ~= "table" then
        FireLog("actor", "actor is not a table")
        return false
    end
-- 排查顺序固定：日志里出现 fire.in 而后面没有任何 fire.* 跟随，
-- 说明本函数中途中止（看紧跟的 aborted@xxx）；连 fire.in 都没有，
-- 说明 up 事件根本没走到这里 —— 去 06_lifecycle 看 key.up.* 那一行。
    RLog("fire.in", V.BowSnapshot(actor) .. string.format(
        " frame=%s lastFireFrame=%s lastCharge=%.3f",
        tostring(frame), tostring(V.bow.lastFireFrame),
        tonumber(V.bow.lastCharge) or 0))
-- 没有活动拉弓 = 这一发不存在：面板取消、已经结算过的松手都不能再放箭
    if V.bow.startFrame == nil then
-- 手里确实还是弓：远端可能还停在上一次"收弓包丢了"留下的拉弓姿势上，
-- 这里强制补发一条 0 把远端纠回来（去重判断正是丢包后纠不回来的原因，
-- 所以必须 force）。弩要排除：弩的"已装填"是阶段 4，补 0 会把举起姿势打掉
-- （正常路径 CrossbowRelease 会先吞掉松开，这里只是兜底）。
        if V.IsBow(actor) and not V.IsCrossbow(actor) then
            V.BowStageSync(actor, 0, "fire.no-draw", true)
        end
-- 这里**不写日志**：面板取消、自动放箭后的余波、连点鼠标都会走到这条
-- "没有活动拉弓"的正常分支，以前每来一次就写一行 aborted@no-draw-active，
-- log.txt 会被刷满；真正的异常中止（config / actor / no-ammo 等）仍由
-- 下面的 FireLog 记录。
        return false
    end
-- 放在最前面（而不是成功出口）：不管这一箭最后是射出去、蓄力不够被取消、
-- 还是背包没箭，对远端来说"这张弓已经不拉了"，手上的贴图都必须回到收弓。
-- 漏掉这一步的表现就是：对方屏幕上你的弓永远停在 bow_pulling_2。
    V.BowStageSync(actor, 0, "fire")
-- 瞄准缓存一起复位：stage=0 的包到远端时会顺带清掉瞄准（见 remote.lua）
    V.BowAimClear(actor)
-- 原实现读 V.bow.charge，而那个字段只在 BowCharge() 里更新，
-- BowCharge 又是由 BowStep 在**物理帧**驱动的。于是：
-- · 按下和松开落在同一物理帧内（快速点击）→ charge 还是 0 → 被判"力度不够"取消；
-- · 手感上就是"松开了但什么都没发生"，且没有任何日志。
-- 现在直接用 startFrame 与当前帧重算一次（与 BowCharge 同一公式），
-- 保证"松手时的力度"就是"真实已经拉的时长"，与显示进度一致。
    local now = math.floor(tonumber(frame) or 0)
    local start = tonumber(V.bow.startFrame) or now
    local chargeTime = tonumber(cfg.ChargeTime) or 1.2
    if chargeTime <= 0 then chargeTime = 1.2 end
    local elapsed = DrawElapsed(now, start)          -- 帧 -> 秒（帧停住时回落到本机时间）
    local charge = elapsed / chargeTime
    if charge < 0 then charge = 0 end
    if charge > 1 then charge = 1 end
-- 缓存值只用来兜底（万一时钟异常导致重算值比缓存小）
    local cached = tonumber(V.bow.charge) or 0
    if cached > charge then charge = cached end
-- ★ 先清状态再判蓄力：以前 minCharge 分支直接 return，把"拉弓"留在了本机 ——
-- 快速连点右键时每一发都不够力度，状态却一直是"还在拉"，BowStep 下一帧
-- 又按真实时长补算蓄力，过几帧突然射出一箭（玩家手感：松手了还会自己射），
-- 而且这一路反复发 stage 包，远端的手臂就在"拉弓 / 收弓"之间来回抖。
-- 拉弓结束就是结束：不管这一箭出不出，状态一律清掉。
    V.bow.startFrame = nil
    V.bow.startReal = nil
    V.bow.owner = nil
    V.bow.charge = 0
    V.bow.stage = 0
    V.bow.ready = false
    if charge < (tonumber(cfg.MinCharge) or 0.25) then
-- 蓄力不够：不射箭。★ 记一条日志，避免"点了没反应"完全无从下手
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Ranged] bow release below minCharge: charge=%.3f min=%.3f elapsed=%.3fs",
                charge, tonumber(cfg.MinCharge) or 0.25, elapsed))
        end
        RLog("fire.aborted@minCharge", string.format(
            "charge=%.3f min=%.3f elapsed=%.3fs cached=%.3f frame=%d chargeTime=%.3fs",
            charge, tonumber(cfg.MinCharge) or 0.25, elapsed, cached, now, chargeTime))
        return false
    end
    V.bow.lastFireFrame = now
-- 弓附魔：力量 / 冲击 / 火矢 / 无限。无限只影响弹药消耗，不改变箭的伤害。
    local heldEnch = nil
    if type(V.HeldEnch) == "function" then
        local okE, gotE = MCF_Invoke(V.HeldEnch, actor)
        if okE and type(gotE) == "table" then heldEnch = gotE end
    end
    heldEnch = heldEnch or {}
    local R = Ranged()
    if R == nil or type(R.Projectile) ~= "table" then
        FireLog("no-ranged", "MCFModules.ranged / R.Projectile unavailable")
        return false
    end
    local D = R.Defs
    if D == nil or type(D.GetWeapon) ~= "function" then
        FireLog("no-defs", "R.Defs.GetWeapon unavailable")
        return false
    end
    local weapon = D.GetWeapon("bow")
    if weapon == nil then
        FireLog("no-weapon", "Defs.GetWeapon(bow) is nil")
        return false
    end
    local arrow = D.GetArrow(weapon.arrow)
    if arrow == nil then
        FireLog("no-arrow", "Defs.GetArrow nil for arrow=", tostring(weapon.arrow))
        return false
    end
-- 消耗箭矢
    if cfg.ConsumeArrows ~= false then
        local have = CountArrows(actor)
        if have == 0 then
            FireLog("aborted@no-ammo", "need 1x arrow, have 0",
                "pid=" .. tostring(actor.playerId or actor.id),
                "frame=" .. tostring(now))
            BowSound("noarrow", actor,
                { have = have, weapon = weapon.name }, now)
-- 拉弓状态已经在上面的 :500 附近清空了，这里直接返回
            return false
        end
        local infinityLv = math.floor(tonumber(heldEnch.infinity) or 0)
        if infinityLv > 0 and have ~= 0 then
-- 无限：只要背包里还有至少一支箭，就不扣箭。
            RLog("ammo.infinity", "arrow=" .. tostring(weapon.arrow)
                .. " left=" .. tostring(have))
        else
            if not TakeOneArrow(actor) then
                FireLog("aborted@ammo-write", "TakeOneArrow failed",
                    "have=" .. tostring(have),
                    "pid=" .. tostring(actor.playerId or actor.id))
                return false
            end
            RLog("ammo.consumed", string.format("arrow=%s left=%s",
                tostring(weapon.arrow), tostring(have - 1)))
        end
    end
-- 鼠标世界坐标（与近战同一套世界坐标换算）
    local mx, my = nil, nil
    if type(MCFActors) == "table" and type(MCFActors.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(MCFActors.MouseWorld)
        if ok and x ~= nil and y ~= nil then mx, my = x, y end
    end
    if mx == nil and type(Grid) == "table" and type(Grid.Grid) == "table"
        and type(Grid.Grid.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(Grid.Grid.MouseWorld)
        if ok and x ~= nil and y ~= nil then mx, my = x, y end
    end
-- 速度：蓄力 -> 初速（曲线可配）
    local speedCurve = tonumber(cfg.SpeedCurve) or 1.4
    local t = charge ^ speedCurve
    local speed = (tonumber(cfg.MinSpeed) or 6)
        + ((tonumber(cfg.MaxSpeed) or 26) - (tonumber(cfg.MinSpeed) or 6)) * t
-- 发射点：手的位置（从 rig 姿态取，拿不到就用脚底 + 一格）
    local ox, oy = tonumber(actor.x) or 0, tonumber(actor.y) or 0
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    local up = 1
    if R.Physics ~= nil and type(R.Physics.UpSign) == "function" then
        up = R.Physics.UpSign()
    end
    local muzzleFwd = tonumber(cfg.MuzzleForward)
    if muzzleFwd == nil then muzzleFwd = 0.7 end
    local muzzleUp = math.abs(tonumber(cfg.MuzzleUp) or 1.55)
-- 旧实现：
-- muzzleX = ox + dirX * cell * muzzleFwd
-- muzzleY = oy + up * cell * muzzleUp + dirY * cell * muzzleFwd ← 问题在这
-- 它把"前移量 muzzleFwd"沿**瞄准方向**加了两次（x 一次、y 一次），
-- 于是发射点的高度会跟着鼠标上下漂移：
-- 鼠标水平 -> 1.55 格
-- 上抬 30° -> 1.90 格
-- 上抬 45° -> 2.05 格（人物身高才 1.75，箭从头顶后面冒出去）
-- 斜下 -15° -> 1.37 格（箭从腰里往外钻）
-- 截图里"箭从头顶飞出"就是这个。
-- 现在：**前移只沿水平方向**（乘水平差的符号，不参与高度），
-- 高度恒为 muzzleUp —— 箭永远从同一个"举弓高度"离开人物。
    local fwdSign = 1
    local rawDx = nil
    if mx ~= nil then rawDx = mx - ox end
    if rawDx ~= nil and rawDx < -1e-6 then
        fwdSign = -1
    elseif rawDx ~= nil and rawDx > 1e-6 then
        fwdSign = 1
    else
-- 鼠标几乎在正上/正下方（或拿不到鼠标）：按人物朝向出手，避免发射点悬在身体正中穿模
        fwdSign = (tonumber(actor.facing) == -1) and -1 or 1
    end
    local muzzleX = ox + fwdSign * cell * muzzleFwd
    local muzzleY = oy + up * cell * muzzleUp
-- 方向：从**出手点**指向鼠标（不是从脚底）
    local dirX, dirY = 1, 0
    if mx ~= nil and my ~= nil then
        local dx, dy = mx - muzzleX, my - muzzleY
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 0.15 * cell then
            dirX, dirY = dx / len, dy / len
        else
-- 鼠标压在出手点上（贴脸瞄准）：退回"脚底 -> 鼠标"的粗方向
            local lx, ly = mx - ox, my - oy
            local ll = math.sqrt(lx * lx + ly * ly)
            if ll > 1e-6 then
                dirX, dirY = lx / ll, ly / ll
            else
                dirX = (tonumber(actor.facing) == -1) and -1 or 1
                dirY = 0
            end
        end
    else
-- 兜底：用人物朝向
        dirX = (tonumber(actor.facing) == -1) and -1 or 1
        dirY = 0
    end
-- 散布：本机随机（★ 绝不能碰共享确定性随机流 GetRandomFloat/GetRandomInteger）
-- 那两个 API 是**引擎的共享确定性随机流**：带 desc 标签、被写进 world dump
-- 的随机流记录、参与 desync 比对。这条路径**只有发射端**会走：其他端收到
-- MCF_ArrowShot 之后直接用广播里带来的 (vx, vy) 重演，不会自己再算一次散布。
-- 发射端要是抽了共享流，就比别的端多消耗一次 → 两端随机流位置错开 →
-- 之后所有共享随机值全部对不上 → 实机 dump 曾因此报不同步
-- （"id 2, mcf arrow spread ← 只有发射端有"那条记录就是它）。
-- 所以这里用引擎**本地**随机 GetRandomFloatLocal（API 文档标注的非确定性
-- 随机，专用于本机表现层）：项目规则同样禁止用哈希函数获取随机数，
-- 哈希散布已删除 —— 本机路径的随机一律走 *Local 系列。
    local spread = tonumber(cfg.Spread) or 0.02
    if spread > 0 then
-- 本机这一箭独有，不参与任何共享状态
        local bias = LocalSpreadUnit() * spread
        if bias ~= 0 then
            local ang = Atan2(dirY, dirX) + bias
            dirX, dirY = math.cos(ang), math.sin(ang)
        end
    end
    local vx, vy = dirX * speed * cell, dirY * speed * cell
-- 箭矢速度单位是"世界单位/秒"，而 speed 是"格/秒"，所以乘 cell
    local pid = actor.playerId or actor.id
    local team = tonumber(actor.teamId) or 0
-- ★ 箭的实体**只由共同发射事件创建**（发射端也不例外，见 ranged/07_sync.lua）：
--   本地先建一份再广播，会让"出生帧 / 位置 / 数量"在各端各不相同 —— 同一个
--   seq 在发射端是第 now 帧的记录、在远端是第 now+2 帧的记录，data 必然对不上。
--   这里只负责校验 + 提交，建记录由 MCF_ArrowShot 在所有端同时完成。
    if R.Sync == nil or type(R.Sync.SubmitShot) ~= "function" then
        FireLog("no-sync", "R.Sync.SubmitShot unavailable")
        return false
    end
-- 上限预检：建不出箭就别把箭扣掉（扣减发生在调用方之前，这里只拦"必然失败"）
    if type(R.Projectile.CanCreate) == "function" and R.Projectile.CanCreate() ~= true then
        local live, maxActive = "?", "?"
        if type(R.Projectile.Count) == "function" then
            local okC, n = MCF_Invoke(R.Projectile.Count)
            if okC then live = tostring(n) end
        end
        if type(R.Projectile.RangedCfg) == "function" then
            local okG, c = MCF_Invoke(R.Projectile.RangedCfg)
            if okG and type(c) == "table" and c.MaxActive ~= nil then
                maxActive = tostring(c.MaxActive)
            end
        end
        FireLog("create-failed", "arrow=" .. tostring(weapon.arrow),
            "charge=" .. string.format("%.3f", charge),
            "pid=" .. tostring(pid),
            "live=" .. live .. "/" .. maxActive,
            string.format("muzzle=(%.2f,%.2f)", muzzleX, muzzleY),
            string.format("v=(%.2f,%.2f)", vx, vy),
            "enabled=" .. tostring(R.Projectile.Enabled and R.Projectile.Enabled()))
        return false
    end
    local shotDim = 0
-- 维度取发射者当前视图维度（本模块的既有口径，见 vitals/02_survival.lua 复活点注释）：
-- 人在下界射箭而观战视角停在主世界时，箭也必须落在下界，不能跟着视角跑。
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        shotDim = math.floor(tonumber(Blocks.viewDim))
    end
    local okShot = MCF_Invoke(R.Sync.SubmitShot, {
        arrow = weapon.arrow,
        x = muzzleX, y = muzzleY, vx = vx, vy = vy,
        owner = pid, team = team, dim = shotDim, charge = charge,
-- 只贴在本机发射记录上的弓词条：命中结算由发射端权威执行。
        extra = {
            power = math.floor(tonumber(heldEnch.power) or 0),
            punch = math.floor(tonumber(heldEnch.punch) or 0),
            flame = math.floor(tonumber(heldEnch.flame) or 0),
        },
    })
    if okShot ~= true then
        RLog("fire.submit-failed", "arrow=" .. tostring(weapon.arrow)
            .. " pid=" .. tostring(pid))
        return false
    end
    RLog("fire.submitted", "arrow=" .. tostring(weapon.arrow)
        .. " pid=" .. tostring(pid) .. " dim=" .. tostring(shotDim))
    BowSound("fire", actor, {
        charge = charge,
        stage = tonumber(V.bow.stage) or 0,
        crit = (charge >= (tonumber(cfg.CritCharge) or 0.95)) and true or false,
        speed = speed,
        arrow = weapon.arrow,
    }, now)
-- 其他端复刻放箭音效：拉弓状态机只在发射端跑，进程内事件总线传不过去
    RangedFxSend("bow_fire", actor)
-- 弓的耐久：每射一箭扣 1（原版口径）。写本机预测、随物品事务同步各端；
-- 手持格与弩的 SelectedSlot 同口径（MCFActors.SelectedBagSlot），
-- 无耐久定义的物品自动跳过。
    local bowSlot = nil  -- 手持格对应的背包槽号
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local okS, s = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if okS and type(s) == "number" then bowSlot = math.floor(s) end
    end
    if bowSlot ~= nil and type(MCFPlayers.DamageSlotDur) == "function" then
        MCF_Invoke(MCFPlayers.DamageSlotDur, actor, bowSlot, 1)
    end
    RLog("fire.ok", string.format(
        "arrow=%s charge=%.3f speed=%.2f dir=(%.3f,%.3f) muzzle=(%.2f,%.2f) frame=%d pid=%s",
        tostring(weapon.arrow), charge, speed,
        dirX, dirY, muzzleX, muzzleY, now, tostring(pid)))
    return true
end
-- 取消（换物品 / 死亡 / 面板打开）
function V.BowCancel(reason)
    local had = (V.bow.startFrame ~= nil)
    local heldCharge = tonumber(V.bow.charge) or 0
    local heldStage = math.floor(tonumber(V.bow.stage) or 0)
    local startFrame = V.bow.startFrame
-- 取消要把阶段同步回去，而下面会把 owner 清空 —— 先留一份 playerId
    local ownerPid = V.bow.owner
    V.bow.lastCharge = heldCharge
    V.bow.lastChargeAt = RealNow()
    V.bow.owner = nil
    V.bow.startFrame = nil
    V.bow.startReal = nil
    V.bow.charge = 0
    V.bow.stage = 0
    V.bow.ready = false
    V.bow.fullDrawPlayed = false
    V.bow.missFrames = 0
    if had then
        RLog("cancel", string.format(
            "reason=%s startFrame=%s charge=%.3f stage=%d observedAt=%s",
            tostring(reason or "unspecified"), tostring(startFrame),
            heldCharge, heldStage, tostring(V.bow.lastChargeAt)))
    end
-- 取消的来源很多：换手持物品、死亡、面板打开、BowStep 的 2 帧容错超时。
-- （拉满时取消 = 永远 bow_pulling_2）。这里补一条 stage=0 收尾。
    V.BowStageSync(ownerPid, 0, reason or "cancel")
-- 取消同样要复位瞄准缓存（远端由 stage=0 那条包顺带清）
    V.BowAimClear(ownerPid)
end
-- 物理帧：推进蓄力（由 04_combat / 玩家主循环调用）
function V.BowStep(actor, frame)
    local cfg = RangedCfg()
    if cfg == nil or cfg.Enabled ~= true then return end
    if V.bow.startFrame == nil then return end
-- 换手 / 死亡 / 不再是弓：取消拉弓
    if type(actor) ~= "table" then
        RLog("step.cancel", "actor=" .. type(actor) .. " (actor table lost)")
        V.BowCancel("step.actor-missing")
        return
    end
    if not V.IsBow(actor) then
        V.bow.missFrames = (tonumber(V.bow.missFrames) or 0) + 1
        RLog("step.miss-bow", "missFrames=" .. tostring(V.bow.missFrames)
            .. " frame=" .. tostring(frame) .. " " .. V.BowSnapshot(actor))
        if V.bow.missFrames >= 2 then
            V.BowCancel("step.not-bow-2frames")
        end
        return
    end
    V.bow.missFrames = 0
    local charge, stage = V.BowCharge(actor, frame)
-- 拉满的一次性音效
    if charge >= 1 then
        if V.bow.fullDrawPlayed ~= true then
            V.bow.fullDrawPlayed = true
            BowSound("full", actor,
                { charge = charge, stage = stage }, frame)
        end
    else
        V.bow.fullDrawPlayed = false
    end
-- 松手兜底：按键已经抬起但 up 事件没到脚本层时，按真实键态补射
-- 和"按住多久就自动射"无关：只要右键还按着就永远不射，只有真的松手才出箭。
    if PanelOpen() then
-- 面板打开时拉的弓一律作废：面板里松手不放箭，也避免弓卡在拉满状态
        RLog("step.panel-cancel", V.BowSnapshot(actor))
        V.BowCancel("panel-open")
        return
    end
    if not MouseRightHeld() then
        local okFire, fired = MCF_Invoke(V.BowFire, actor, frame)
        RLog("step.release-recover", string.format("ok=%s fired=%s frame=%s",
            tostring(okFire), tostring(fired), tostring(frame)))
        if okFire and fired == true then return 1, 3 end
        return
    end
    return charge, stage
end

-- ===== 弩（crossbow）：装填后保持蓄力，再按右键发射 =====
-- ★ "已装填"状态写在物品本身上：装填完成把格子里的 "crossbow" 换成
--   "crossbow_loaded"（注册见 modules/items/config/config.lua），发射换回来。
--   状态跟物品走 —— 背包挪动 / 丢出再捡回 / 进箱子 / 死亡掉落全部自动保留，
--   各端由物品事务保证一致（不再有 rec.crossbow[slot] 标记表和广播）。
-- 发射状态：lastFireFrame 供发射后的装填锁（ReloadDelay）用。
-- "已装填"状态唯一权威是格子的 crossbow_loaded 物品本身（随物品事务原子翻转），
-- 不做本机代次记账——代次戳会在事务回滚 / 同格换入外来已装填弩时
-- 把真上膛的弩错判成"已射过"，按右键被静默拒绝。
V.cross = V.cross or { owner = nil, startFrame = nil, stage = 0, midAt = 0,
    lastFireFrame = nil }
local CB = V.cross
-- 装填中途音效的节拍（秒）
local CB_MIDDLE_SECONDS = 0.30
-- 本机正在装填的槽位（只用于本机表现；权威状态在共同记录里）
local CB_SLOT = nil
local function HeldItemName(actor)
    if type(MCFActors) == "table" and type(MCFActors.HeldItemName) == "function" then
        local ok, name = MCF_Invoke(MCFActors.HeldItemName, actor)
        if ok and type(name) == "string" then return name end
    end
    return ""
end
-- 手持是不是弩
function V.IsCrossbow(actor)
    local item = HeldItemName(actor)
    if item == "" then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.WeaponKindOf) ~= "function" then
        return false
    end
    return MCFPlayers.WeaponKindOf(item) == "crossbow"
end
-- 当前选中格（共同背包槽号）
local function SelectedSlot(actor)
    local A = (type(MCFActors) == "table") and MCFActors or nil
    if type(A) == "table" and type(A.SelectedBagSlot) == "function" then
        local ok, slot = MCF_Invoke(A.SelectedBagSlot, actor)
        if ok and type(slot) == "number" then return math.floor(slot) end
    end
    return nil
end
-- 读记录：本机上下文优先读**预测副本**，共同事件上下文里就是共同记录。
-- ★ 为什么优先预测：装填完成那一下把格子换成 "crossbow_loaded" 写在本机
--   预测上，共同记录要等物品事务落账（1~2 帧）。读预测能让"装填刚完成
--   立刻再按右键发射"没有竞态窗口；远端人物的预测槽位由 N.Refresh / Rebase
--   跟随共同记录刷新（±1 帧），同样新鲜。N.shared 时 LocalRoot() 就是
--   共同 data，共享事件（如 ApplyPickup）里的行为与旧版完全一致。
local function SharedRecord(pid)
    if type(MCFNet) == "table" and type(MCFNet.LocalRoot) == "function" then
        local root = MCFNet.LocalRoot()
        if type(root) == "table" and type(root.mcfPlayers) == "table"
            and type(root.mcfPlayers.byId) == "table" then
            local rec = root.mcfPlayers.byId[tostring(pid)]
            if type(rec) == "table" then return rec end
        end
    end
    if type(MCFNet) == "table" and type(MCFNet.Canonical) == "function" then
        local rec = MCFNet.Canonical(pid)
        if type(rec) == "table" then return rec end
    end
    if type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(rec) == "table" then return rec end
    end
    return nil
end
-- 某格是不是已装填的弩
-- ★ 已装填状态直接写在物品本身上：格子里放的是 "crossbow_loaded" 物品
--   （注册见 modules/items/config/config.lua）。装填完成时把格子里的
--   "crossbow" 换成 "crossbow_loaded"，发射时换回来 —— 状态跟物品走，
--   背包挪动 / 丢出捡回 / 进箱子 / 死亡掉落全部自动保留。
-- 整条读链包进 MCF_Invoke：共同记录结构残缺时降级为"未装填"，
-- 而不是把异常抛回 CrossbowStage（它被 04_movement 的 MCF_Invoke 包着调，
-- 一旦抛错装填阶段就永远停在 0 —— 手持贴图与 icon 全都不换）。
function V.CrossbowIsLoaded(pid, slot)
    local ok, loaded = MCF_Invoke(function()
        local rec = SharedRecord(pid)
        if type(rec) ~= "table" or slot == nil then return false end
        local slots = rec.slots
        local entry = (type(slots) == "table") and slots[slot] or nil
        return type(entry) == "table" and entry.item == "crossbow_loaded"
    end)
    if ok and loaded == true then return true end
    return false
end
-- 背包里是否存在一把"已装填"的弩（按共同记录扫一遍，槽位里必须还是弩）
-- 用途：**只在读不到选中格时**兜底 —— 远端 ghost 没有快捷栏数据
-- （SelectedSlot 返回 nil），要么就永远算不出"手里的弩上膛了没"，
-- 表现是别人端着上膛的弩在你屏幕上看还是空弦、手臂也没抬起来。
-- 手里既然拿着弩，背包里上膛的那把就只可能是它，这个近似足够安全。
function V.AnyCrossbowLoaded(pid)
    local ok, loaded = MCF_Invoke(function()
        local rec = SharedRecord(pid)
        if type(rec) ~= "table" or type(rec.slots) ~= "table" then return false end
        local total = math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 36)
        for slot = 1, total do
            local entry = rec.slots[slot]
            if type(entry) == "table" and entry.item == "crossbow_loaded" then
                return true
            end
        end
        return false
    end)
    return ok and loaded == true
end
-- 本机手持的弩是否已装填
-- 本机人物：按"选中格"精确判定（同一把弩换格子 / 换别的弩都不会串）。
-- 其它人物（远端 ghost 没有快捷栏数据）：退化成"背包里有没有上膛的弩"，
-- 调用方必须自己先确认他手里拿的是弩（04_movement / 01_remote 都这么做了）。
function V.IsCrossbowLoadedHeld(actor)
    if type(actor) ~= "table" then return false end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil then return false end
    local localPid = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local okC, me = MCF_Invoke(MCFActors.GetControlled)
        if okC and type(me) == "table" then
            localPid = tonumber(me.playerId) or tonumber(me.id)
        end
    end
    if localPid == nil or pid == localPid then
        local slot = SelectedSlot(actor)
        if slot ~= nil then return V.CrossbowIsLoaded(pid, slot) end
    end
    return V.AnyCrossbowLoaded(pid)
end
-- 本机是否正在装填
function V.IsCrossbowLoading(actor)
    if CB.owner == nil or CB.startFrame == nil then return false end
    if type(actor) ~= "table" then return true end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    return pid == nil or pid == CB.owner
end
-- 当前弩的持握阶段：0 = 空弦，1..3 = 装填进度，4 = 已装填
-- ★ 这里原来写的是 V.CrossbowIsLoadedHeld，而函数定义名是 IsCrossbowLoadedHeld
-- （Is 前缀在前），字段名对不上 = 每次调用都在抛
-- "attempt to call field 'CrossbowIsLoadedHeld' (a nil value)"：
-- · 04_movement 用它算 heldStage，异常被 MCF_Invoke 吞掉 => heldStage 恒为 0
--   => 装填全程手上一直是空弦贴图、快捷栏 icon 也不换（用户反馈的第一条）；
-- · 实机 log.txt 里那一行 [MCF.Invoke] ... :956: attempt to call field ... 就是它。
function V.CrossbowStage(actor)
    if type(actor) == "table" and V.IsCrossbowLoadedHeld(actor) then return 4 end
    if CB.owner == nil or CB.startFrame == nil then return 0 end
    return math.floor(tonumber(CB.stage) or 0)
end
-- 装填进度 0..1（给鼠标跟随的蓄力条用；已装填 = 1）
-- 旧实现没有这一支：弩经 HoldKindOf 也报 kind = "bow"，蓄力条于是走
-- V.BowCharge —— 那条计时只在"拉弓"时动，弩装填期间恒为 0，
-- 表现就是"弩蓄力时蓄力条一格都不会涨"。
function V.CrossbowCharge(actor, frame)
    if type(actor) ~= "table" then return 0 end
    if not V.IsCrossbow(actor) then return 0 end
-- 已装填：条画满（告诉玩家"可以射了"）
    if V.IsCrossbowLoadedHeld(actor) then return 1 end
    if CB.owner == nil or CB.startFrame == nil then return 0 end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil or pid ~= CB.owner then return 0 end
    local cfg = RangedCfg()
    local cb = (cfg ~= nil and type(cfg.Crossbow) == "table") and cfg.Crossbow or nil
    local chargeTime = 1.25
    if type(cb) == "table" then chargeTime = tonumber(cb.ChargeTime) or 1.25 end
    if chargeTime <= 0 then chargeTime = 1.25 end
-- 快速装填：每级缩短 20% 装填时间，1..3 级 -> 83% / 71% / 63%。
    local quickLv = 0
    if type(V.HeldEnch) == "function" then
        local okQ, q = MCF_Invoke(V.HeldEnch, actor)
        if okQ and type(q) == "table" then
            quickLv = math.floor(tonumber(q.quick_charge) or 0)
        end
    end
    if quickLv > 0 then
        if quickLv > 3 then quickLv = 3 end
        chargeTime = chargeTime / (1 + 0.20 * quickLv)
    end
    local now = tonumber(frame)
    local start = tonumber(CB.startFrame)
    if now == nil or start == nil then return 0 end
-- 与 CrossbowStep 同一口径：(帧差 / 25) / 装填秒数
    local charge = (now - start) / (chargeTime * __MCF_SCOPE.FPS)
    if charge < 0 then charge = 0 end
    if charge > 1 then charge = 1 end
    return charge
end
-- 弩音效：本地总线播一声 + RangedFxSend 复刻到其他端，事件名带 crossbow_ 前缀
local function CrossbowSound(kind, actor, frame)
    local cfg = RangedCfg()
    local cb = (cfg ~= nil and type(cfg.Crossbow) == "table") and cfg.Crossbow or nil
    if type(cb) == "table" and cb.Sounds == false then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.SoundEvents) ~= "table"
        or type(MCFPlayers.SoundEvents.Fx) ~= "function" then
        return false
    end
    if type(actor) ~= "table" then return false end
    local pid = actor.playerId or actor.id
-- 装填 / 空弦事件只在发射端状态机里发生：随引擎同步事件广播给其他端复刻
-- （shoot 不在这里发：它随 MCF_PlayerRangedFx 的发射通道与箭矢一起走）
    if kind ~= "shoot" then
        RangedFxSend("crossbow_" .. tostring(kind), actor)
    end
    local ok = MCF_Invoke(MCFPlayers.SoundEvents.Fx, "crossbow_" .. tostring(kind),
        pid, nil, frame)
    return ok == true
end
-- ★ 装填状态的"落笔"现在是**换格子里的物品**：
--   装填完成 -> SetSlot("crossbow_loaded")，发射 -> SetSlot("crossbow")。
--   状态就是物品本身，随槽位内容一起走物品事务（预测先写、事务落共同记录），
--   各端由同一事务保证一致 —— 不再需要旧的 rec.crossbow[slot] 标记表、
--   PruneCrossbowMarks 体检、MCF_PlayerCrossbow 广播和"待落笔队列"。
-- 上膛时仍要确认的那格校验（这格必须真的还放着一把**空弦**弩）
local function SlotHoldsCrossbow(pid, slot)
    pid = tonumber(pid)
    slot = tonumber(slot)
    if pid == nil or slot == nil then return false end
    local rec = SharedRecord(pid)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return false end
    local entry = rec.slots[slot]
    return type(entry) == "table" and entry.item == "crossbow"
end
-- 取消装填
function V.CrossbowCancel(reason)
    if CB.owner == nil and CB.startFrame == nil then return false end
    local ownerPid = CB.owner
    CB.owner = nil
    CB.startFrame = nil
    CB.stage = 0
    CB.midAt = 0
    CB_SLOT = nil
    if type(ownerPid) == "number" then
        V.BowStageSync(ownerPid, 0, reason or "crossbow-cancel")
    end
    return true
end
-- 右键按下：装填 / 发射 / 再按取消装填
function V.CrossbowPress(actor, frame)
    local cfg = RangedCfg()
    if cfg == nil or cfg.Enabled ~= true then return false end
    local cb = (type(cfg.Crossbow) == "table") and cfg.Crossbow or nil
    if type(cb) ~= "table" or cb.Enabled == false then return false end
    if type(actor) ~= "table" or not V.IsCrossbow(actor) then return false end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil then return false end
    local f = math.floor(tonumber(frame) or 0)
    local slot = SelectedSlot(actor)
-- 已装填：发射。优先于"取消装填"——切到已装填的弩按右键就是要射；
-- 别的格子在装填也不受影响，装填按 CB_SLOT 继续推进
    if V.CrossbowIsLoaded(pid, slot) then
        V.CrossbowFire(actor, f)
        return true
    end
-- 正在装填：再按一次 = 取消
    if CB.owner == pid and CB.startFrame ~= nil then
        V.CrossbowCancel("press-again")
        return true
    end
-- 发射后的装填锁
    local reload = tonumber(cb.ReloadDelay) or 0.2
    if CB.lastFireFrame ~= nil and f - CB.lastFireFrame < reload * __MCF_SCOPE.FPS then
        return true
    end
-- 没有箭就不许装填（需求）：弩的箭是在"装填完成"那一刻扣的（见 CrossbowStep），
-- 但一开始装填就得拦住 —— 否则背包空着也能把弩举起来空拉 1.25 秒，
-- 最后 1 帧才失败，手感上等于"白举一次"。
-- 和弓一样：ConsumeArrows = false 的免弹药模式不拦。
    if cfg.ConsumeArrows ~= false and CountArrows(actor) == 0 then
        CrossbowSound("noarrow", actor, f)
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Crossbow] load blocked: no arrows pid=%d frame=%d", pid, f))
        end
        return true
    end
    CB.owner = pid
    CB.startFrame = f
    CB.stage = 1
    CB.midAt = f
    CB_SLOT = slot
    V.BowStageSync(actor, 1, "crossbow-load")
    CrossbowSound("load_start", actor, f)
    return true
end
-- 右键松开：装填未完成 = 取消；已装填 = 保持蓄力（什么都不做）
function V.CrossbowRelease(actor, frame)
    if type(actor) ~= "table" then return false end
    if CB.owner ~= nil and CB.startFrame ~= nil then
        V.CrossbowCancel("release")
        return true
    end
-- 手里还是弩（含已装填）：吞掉这次松开，别落到弓 / 盾牌分支刷日志
    if V.IsCrossbow(actor) then return true end
    return false
end
-- 物理帧：推进装填
function V.CrossbowStep(actor, frame)
-- ★ 旧版在这里每帧体检 rec.crossbow 标记表（PruneCrossbowMarks）并处理
--   "待落笔队列"（TickCrossbowMarks）—— 装填状态改成写在物品上之后，
--   这两套机制都不需要了：状态跟槽位内容走物品事务，永不失配。
    if CB.owner == nil or CB.startFrame == nil then return end
    if type(actor) ~= "table" then
        V.CrossbowCancel("actor-missing")
        return
    end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil or pid ~= CB.owner then return end
    local cfg = RangedCfg()
    local cb = (cfg ~= nil and type(cfg.Crossbow) == "table") and cfg.Crossbow or nil
    if type(cb) ~= "table" or cb.Enabled == false then
        V.CrossbowCancel("config-off")
        return
    end
-- 换手 / 死亡 / 面板打开：装填作废
    if not V.IsCrossbow(actor) or actor.vitalsDown == true then
        V.CrossbowCancel("not-crossbow")
        return
    end
    if PanelOpen() then
        V.CrossbowCancel("panel-open")
        return
    end
    local f = math.floor(tonumber(frame) or 0)
    local chargeTime = tonumber(cb.ChargeTime) or 1.25
    if chargeTime <= 0 then chargeTime = 1.25 end
-- 快速装填：与 CrossbowCharge 的读数同一口径，避免进度条和实际完成帧脱节。
    local quickLv = 0
    if type(V.HeldEnch) == "function" then
        local okQ, q = MCF_Invoke(V.HeldEnch, actor)
        if okQ and type(q) == "table" then
            quickLv = math.floor(tonumber(q.quick_charge) or 0)
        end
    end
    if quickLv > 0 then
        if quickLv > 3 then quickLv = 3 end
        chargeTime = chargeTime / (1 + 0.20 * quickLv)
    end
    local elapsed = (f - CB.startFrame) / __MCF_SCOPE.FPS
-- 装填中的中段音效（按节拍补）
    if f - (tonumber(CB.midAt) or 0) >= CB_MIDDLE_SECONDS * __MCF_SCOPE.FPS then
        CB.midAt = f
        CrossbowSound("load_middle", actor, f)
    end
-- 进度映射到三段手持贴图
    local stage = 1
    if elapsed >= chargeTime * 0.4 then stage = 2 end
    if elapsed >= chargeTime * 0.8 then stage = 3 end
    if stage ~= CB.stage then
        CB.stage = stage
        V.BowStageSync(actor, stage, "crossbow-stage")
    end
    if elapsed >= chargeTime then
        local slot = CB_SLOT or SelectedSlot(actor)
-- 上膛 = 扣箭（需求）：弩的"一支箭"在装填完成的那一瞬间从背包里消失，
-- 之后发射**不再**消耗任何箭矢 —— 箭已经上在弩上了。
-- ★ 顺序不能反：先确认格子、再扣箭、扣成功了才写"已装填"标记。
--   否则会出现"标记为已装填、其实背包一支箭都没有"的假状态，
--   而发射路径已经不再扣箭，这个假状态就会变成无限箭
--   （用户反馈的"没有箭矢还能发射"）。
-- ★ 先确认格子：装填途中把弩换掉 / 丢掉时不能扣箭，否则箭白扣、
--   标记又挂不上（ApplyCrossbowLoaded 会拒绝一个已经放着别的东西的格）。
        if slot == nil or not SlotHoldsCrossbow(pid, slot) then
            V.BowStageSync(actor, 0, "crossbow-slot-changed")
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Crossbow] load cancelled: slot %s no longer holds a crossbow"
                    .. " pid=%d frame=%d", tostring(slot), pid, f))
            end
            CB.owner = nil
            CB.startFrame = nil
            CB.stage = 0
            CB.midAt = 0
            CB_SLOT = nil
            return
        end
        local consumed = true
        local arrowsLeft = -1
        if cfg.ConsumeArrows ~= false then
            consumed = (CountArrows(actor) ~= 0) and (TakeOneArrow(actor) == true)
            if consumed then arrowsLeft = CountArrows(actor) end
        end
        if not consumed then
            V.BowStageSync(actor, 0, "crossbow-no-ammo")
            CrossbowSound("noarrow", actor, f)
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Crossbow] load aborted: no arrows pid=%d slot=%s frame=%d",
                    pid, tostring(slot), f))
            end
            CB.owner = nil
            CB.startFrame = nil
            CB.stage = 0
            CB.midAt = 0
            CB_SLOT = nil
            return
        end
-- ★ 上膛 = 把这格的弩换成"已装填"物品。SetSlot 与上面的扣箭同走一条
--   物品事务：扣了箭却换不上物品（格子又被换掉的极端情况）时事务里
--   两笔一起被旧值校验拦下，绝不会出现"扣了箭还是空弦"或"没扣箭白上膛"。
--   耐久跟着弩走：读当前耐久原样搬进已装填态（上膛本身不损耗，发射才扣）。
--   附魔同样原样搬运（SetSlot 换物品会清附魔，必须显式带上）。
        local heldEntry = (type(MCFPlayers.Slot) == "function")
            and MCF_Invoke(MCFPlayers.Slot, actor, slot) or nil
        local heldDur = (type(heldEntry) == "table") and heldEntry.dur or nil
        local heldEnch = (type(heldEntry) == "table") and heldEntry.ench or nil
        local swapped = MCF_Invoke(MCFPlayers.SetSlot, actor, slot, "crossbow_loaded", 1, heldDur, heldEnch)
        if swapped ~= true and cfg.ConsumeArrows ~= false then
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Crossbow] load failed to swap item slot=%s pid=%d frame=%d (arrow consumed)",
                    tostring(slot), pid, f))
            end
        end
-- 阶段 4 = 已装填，直接广播给观测端（此前只广播 0，观测端靠共同记录反推，
-- 反推链在远端不可靠 -> 别人端着上膛的弩看起来一直是空弦）
        V.BowStageSync(actor, 4, "crossbow-loaded")
        CrossbowSound("load_end", actor, f)
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Crossbow] loaded pid=%d slot=%s frame=%d arrowsLeft=%s",
                pid, tostring(slot), f, tostring(arrowsLeft)))
        end
        CB.owner = nil
        CB.startFrame = nil
        CB.stage = 0
        CB.midAt = 0
        CB_SLOT = nil
    end
end
-- 发射：生成弩箭（固定 6 伤害）+ 清装填标记
-- ★ 这里**不再**扣箭：那一支箭在装填完成时就已经扣掉并"上膛"了
--   （见 CrossbowStep 的 elapsed >= chargeTime 分支）。
--   所以"装填一次扣一支、发射不扣"是唯一的扣箭路径，重复开火不会凭空多出箭。
function V.CrossbowFire(actor, frame)
    local cfg = RangedCfg()
    local cb = (cfg ~= nil and type(cfg.Crossbow) == "table") and cfg.Crossbow or nil
    if type(cb) ~= "table" or cb.Enabled == false then return false end
    if type(actor) ~= "table" then return false end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil then return false end
    local slot = SelectedSlot(actor)
    if not V.CrossbowIsLoaded(pid, slot) then return false end
-- 弩附魔：穿透 / 多重射击。穿透进共同载荷；多重射击只在本机连续提交三发。
    local heldEnch = nil
    if type(V.HeldEnch) == "function" then
        local okE, gotE = MCF_Invoke(V.HeldEnch, actor)
        if okE and type(gotE) == "table" then heldEnch = gotE end
    end
    heldEnch = heldEnch or {}
    local piercingLv = math.floor(tonumber(heldEnch.piercing) or 0)
    if piercingLv < 0 then piercingLv = 0 elseif piercingLv > 4 then piercingLv = 4 end
    local multishotLv = math.floor(tonumber(heldEnch.multishot) or 0)
    local shotCount = (multishotLv > 0) and 3 or 1
-- ★ 同一发箭只能射一次由物品状态保证：发射成功的那一刻格子被事务原子换成
--   空弦弩，下一次按右键走装填而不是发射。事务被拒回滚时格子恢复已装填、
--   那笔耐久也没落账，按"这一发没射出去"放行重射，绝不凭空拦下真上膛的弩。
    local R = Ranged()
    if R == nil or type(R.Projectile) ~= "table" or type(R.Defs) ~= "table" then
        return false
    end
    local weapon = R.Defs.GetWeapon("crossbow")
    if weapon == nil then return false end
    local f = math.floor(tonumber(frame) or 0)
-- 出手点 / 方向：与弓同一套几何（脚底 + MuzzleUp / MuzzleForward）
    local mx, my = nil, nil
    if type(MCFActors) == "table" and type(MCFActors.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(MCFActors.MouseWorld)
        if ok and x ~= nil and y ~= nil then mx, my = x, y end
    end
    local ox, oy = tonumber(actor.x) or 0, tonumber(actor.y) or 0
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    local up = 1
    if R.Physics ~= nil and type(R.Physics.UpSign) == "function" then
        up = R.Physics.UpSign()
    end
    local fwd = tonumber(cfg.MuzzleForward) or 0.7
    local mup = math.abs(tonumber(cfg.MuzzleUp) or 1.25)
    local fwdSign = (tonumber(actor.facing) == -1) and -1 or 1
    if mx ~= nil and (mx - ox) > 1e-6 then fwdSign = 1 end
    if mx ~= nil and (mx - ox) < -1e-6 then fwdSign = -1 end
    local muzzleX = ox + fwdSign * cell * fwd
    local muzzleY = oy + up * cell * mup
    local dirX, dirY = fwdSign, 0
    if mx ~= nil and my ~= nil then
        local dx, dy = mx - muzzleX, my - muzzleY
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 0.15 * cell then
            dirX, dirY = dx / len, dy / len
        else
            local lx, ly = mx - ox, my - oy
            local ll = math.sqrt(lx * lx + ly * ly)
            if ll > 1e-6 then dirX, dirY = lx / ll, ly / ll end
        end
    end
    local speed = tonumber(cb.ArrowSpeed) or 31.5
    local vx, vy = dirX * speed * cell, dirY * speed * cell
    local team = tonumber(actor.teamId) or 0
-- ★ 与弓同一条链路：弩箭也只在共同发射事件里创建（见 ranged/07_sync.lua）。
--   charge 传 0：弩箭不暴击（critCharge 在 def 里设成 2）。
    if R.Sync == nil or type(R.Sync.SubmitShot) ~= "function" then
        return false
    end
    if type(R.Projectile.CanCreate) == "function" and R.Projectile.CanCreate() ~= true then
        return false
    end
    local shotDim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        shotDim = math.floor(tonumber(Blocks.viewDim))
    end
-- 多重射击：以原方向为中心，向左右各偏约 9 度提交三发。
-- 只扣一次装填（箭在 CrossbowStep 装填完成时已经扣过），发射本身不再扣箭。
    local sent = 0
    for shot = 1, shotCount do
        local angle = 0
        if shotCount > 1 then angle = (shot - 2) * 0.16 end
        local sx, sy = dirX, dirY
        if angle ~= 0 then
            local ca, sa = math.cos(angle), math.sin(angle)
            sx, sy = dirX * ca - dirY * sa, dirX * sa + dirY * ca
        end
        local okShot = MCF_Invoke(R.Sync.SubmitShot, {
            arrow = weapon.arrow,
            x = muzzleX, y = muzzleY,
            vx = sx * speed * cell, vy = sy * speed * cell,
            owner = pid, team = team, dim = shotDim, charge = 0,
            piercing = piercingLv,
            extra = { piercing = piercingLv },
        })
        if okShot == true then sent = sent + 1 end
    end
    if sent <= 0 then return false end
-- ★ 发射后把这格换回空弦弩（物品即状态，换回 "crossbow" = 卸膛）。
--   SetSlot 先落本机预测、随物品事务落到共同记录 —— "箭已经飞出去、
--   格子里还是已装填"的那一小段不存在：同一事务里状态原子翻转。
--   耐久原样搬运并扣 1（原版口径：弩每射一次扣 1 耐久）；附魔同样原样搬运。
    local firedEntry = (type(MCFPlayers.Slot) == "function")
        and MCF_Invoke(MCFPlayers.Slot, actor, slot) or nil
    local firedDur = (type(firedEntry) == "table") and firedEntry.dur or nil
    local firedEnch = (type(firedEntry) == "table") and firedEntry.ench or nil
    MCF_Invoke(MCFPlayers.SetSlot, actor, slot, "crossbow", 1, firedDur, firedEnch)
    if type(MCFPlayers.DamageSlotDur) == "function" then
        MCF_Invoke(MCFPlayers.DamageSlotDur, actor, slot, 1)
    end
    CB.lastFireFrame = f
-- 发射即卸膛：阶段归零广播，观测端立刻摘掉已装填贴图（别等下一条姿态包）
    V.BowStageSync(actor, 0, "crossbow-fire")
    CrossbowSound("shoot", actor, f)
-- 其他端复刻弩的发射音效（坐标走人物脚底，sound.lua 统一抬到胸口）
    RangedFxSend("crossbow_shoot", actor)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF.Crossbow] fire pid=%d slot=%s speed=%.1f frame=%d arrowsLeft=%s",
            pid, tostring(slot), speed, f, tostring(CountArrows(actor))))
    end
    return true
end
