-- rig/actor/04_shake.lua —— 低血量 / 低饱食度时的上下跳动
-- 模块上下文：与 rig/actor 组共用 MCFModules.actor_rig
local __MCF_SCOPE = MCFModules.actor_rig
local SR = {}
__MCF_SCOPE.Shake = SR
-- 对外暴露（跨模块上下文）
MCFShake = SR
-- 配置缓存（config 在更早的 SID.Load 里已经就位；这里只读取）
local function ShakeCfg()
    if type(MCFActors) ~= "table" or type(MCFActors.Settings) ~= "table" then return nil end
    return MCFActors.Settings.Shake
end
local function Num(value, fallback)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    return n
end
-- 每格稳定幅度系数（0..1）：表现层专用。引擎**本地**随机抽取一次后缓存，
-- 同一格之后每帧命中缓存 —— 保持"同一格每帧稳定"的表现语义。
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数；
-- 表现层不决定共享游戏状态，本地随机安全）
local stableCoef = {}
local function StableCoef(key)
    local v = stableCoef[key]
    if v ~= nil then return v end
    v = Num(SR.Rand01(), 0.5)
    stableCoef[key] = v
    return v
end
-- 表现层随机数
local function Rand01()
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            return v
        end
    end
    return nil
end
SR.Rand01 = Rand01
-- 区间随机：引擎本地随机（每次都不同）；API 缺失时（仅加载早期 / 单测）取下限
function SR.RandRange(lo, hi, seq)
    if hi == nil or hi <= lo then return lo end
    local r = Rand01()
    if r == nil then r = 0 end
    return lo + (hi - lo) * r
end
-- 心跳式离散跳动（pulse 模式）
function SR.BeatMode(cfg)
    if cfg == nil then return "off" end
    local m = cfg.BeatMode
    if m == "sine" or m == "off" or m == "pulse" then return m end
    return "pulse"
end
-- 取所在档：tiers 从松到紧排列，ratio 越小命中越靠后的档（取最后一条命中的）
-- 返回 tier 表, 档号；没有命中（还没到 70%）返回 nil, 0
function SR.BeatTier(cfg, ratio)
    local tiers = cfg and cfg.BeatTiers
    if type(tiers) ~= "table" then return nil, 0 end
    local r = Num(ratio, 1)
    if r > 1 then r = 1 end
    if r < 0 then r = 0 end
    local hit, hitIndex = nil, 0
    for i = 1, #tiers do
        local t = tiers[i]
        if type(t) == "table" then
            local thr = Num(t[1], 0)
            if thr > 0 and r <= thr then
                hit, hitIndex = t, i
            end
        end
    end
    return hit, hitIndex
end
-- 下一次心跳的间隔（秒）：在 tier 的 [最短, 最长] 区间里**随机**取一个值
function SR.BeatInterval(cfg, tier, seq)
    local lo = Num(tier and tier[2], 1.0)
    local hi = Num(tier and tier[3], lo)
    if lo < 0 then lo = 0 end
    if hi < lo then hi = lo end
    if hi <= lo then return lo end
    return SR.RandRange(lo, hi, seq)
end
-- 一次脉冲内部的形状：u = 0..1 的脉冲进度 → 0..1 的位移系数
-- BeatShape = {上升, 顶点保持, 回落, 静止}，前三个按总和归一化，
-- 三段走完之后剩下的时间就是"静止"（归位），这也正是"卡顿感"的来源。
function SR.BeatShapeAt(cfg, u)
    if u <= 0 then return 0 end
    if u >= 1 then return 0 end
    local shape = cfg and cfg.BeatShape
    local a, b, c = 0.30, 0.30, 0.20
    if type(shape) == "table" then
        a = Num(shape[1], a)
        b = Num(shape[2], b)
        c = Num(shape[3], c)
    end
    if a < 0 then a = 0 end
    if b < 0 then b = 0 end
    if c < 0 then c = 0 end
    local total = a + b + c
    if total <= 0 then return 0 end
    local s1 = a / total
    local s2 = s1 + b / total
    local s3 = s2 + c / total
    if u < s1 then
-- 上升：缓出（起步快、到顶慢），像被"弹"起来，而不是线性匀速上升
        local x = u / s1
        return 1 - (1 - x) * (1 - x)
    elseif u < s2 then
-- 顶点保持：跳上去之后停一小会儿 —— 这一小段停顿是"卡顿感"的核心
        return 1
    elseif u < s3 then
-- 回落：加速下落（x²），看起来有重量
        local x = (u - s2) / (s3 - s2)
        return 1 - x * x
    end
-- 静止段：已经落回原点
    return 0
end
-- 推进一路节拍（st 由调用方持有，第一次进来会就地初始化）
-- 返回 0..1 的当前脉冲强度（已乘 tier 幅度系数）, 当前 tier 表, 档号
function SR.BeatAdvance(cfg, st, dt, ratio)
    local tier, tierIndex = SR.BeatTier(cfg, ratio)
    if tier == nil then
        st.t = 0
        st.age = -1
        st.tier = nil
        st.tierRef = nil
        st.triggerAge = -1
        st.cells = nil
        st.coherentDir = nil
        return 0, nil, 0
    end
-- 换档：立刻按新档重排下一次心跳。
    if st.tier ~= tierIndex then
        st.tier = tierIndex
        st.tierRef = tier
        st.seq = 0
        st.t = 0
        st.age = -1
        st.triggerAge = -1
        st.cells = nil
        st.coherentDir = nil
        st.interval = SR.BeatInterval(cfg, tier, 0)
        st.t = st.interval
    end
    st.tierRef = tier
    local pulse = Num(cfg.BeatPulseSec, 0.12)
    if pulse < 0.02 then pulse = 0.02 end
-- 计时推进
    st.t = Num(st.t, 0) + dt
    local age = Num(st.age, -1)
    if age >= 0 then
        age = age + dt
        if age > pulse then age = -1 end
        st.age = age
    end
    local trigAge = Num(st.triggerAge, -1)
    if trigAge >= 0 then
        trigAge = trigAge + dt
        local tail = Num(cfg.BeatHudMaxDelaySec, 0.08)
        if cfg.BeatCellOrdered ~= false then
            local step = Num(cfg.BeatCellStepSec, 0.1)
            local n = math.floor(Num(SR.hudCount, 0))
            if n < 1 then n = 10 end
            local span = step * n
            if span > tail then tail = span end
        end
        local limit = pulse + tail + 0.5
        if trigAge > limit then trigAge = -1 end
        st.triggerAge = trigAge
    end
-- 到点 → 触发一次心跳（如果上一记还没跳完就直接重来，急促档会连成一串）
    if st.t >= Num(st.interval, 1.0) then
        st.t = 0
        st.seq = Num(st.seq, 0) + 1
        st.interval = SR.BeatInterval(cfg, tier, st.seq)
        st.age = 0
        age = 0
        st.triggerAge = 0
        trigAge = 0
        st.cells = nil
        st.coherentDir = nil
    end
    if age < 0 then
        st.value = 0
        return 0, tier, tierIndex
    end
    local u = age / pulse
    local scale = Num(tier[4], 1)
    local value = SR.BeatShapeAt(cfg, u) * scale
    st.value = value
    return value, tier, tierIndex
end
-- 人物本体（rig）这一路：由 ShakeUpdate 每物理帧调用
function SR.BeatRigUpdate(mt, cfg, dt, hpRatio, hungerRatio)
    if cfg.BeatRigEnabled == false then
        mt.shakeAmpY = 0
        mt.shakeAmpX = 0
        mt.beatHp = nil
        mt.beatHg = nil
        return 0, 0
    end
    mt.beatHp = mt.beatHp
        or { t = 0, age = -1, interval = 1, seq = 0, tier = nil, value = 0, triggerAge = -1 }
    mt.beatHg = mt.beatHg
        or { t = 0, age = -1, interval = 1, seq = 0, tier = nil, value = 0, triggerAge = -1 }
    local vHp = SR.BeatAdvance(cfg, mt.beatHp, dt, hpRatio)
    local vHg = SR.BeatAdvance(cfg, mt.beatHg, dt, hungerRatio)
    mt.beatHp.value = vHp
    mt.beatHg.value = vHg
    return vHp, vHg
end
-- 人物本体这一路的偏移（格）。正 = 向上跳（ApplyPose 里 oy 增大 = 更高）
function SR.BeatRigOffset(mt, cfg)
    local hp = mt.beatHp
    local hg = mt.beatHg
    local vHp = hp and Num(hp.value, 0) or 0
    local vHg = hg and Num(hg.value, 0) or 0
    if vHp <= 0 and vHg <= 0 then return 0, 0 end
    local offHp = Num(cfg.HealthMaxAmpY, 0.10) * vHp
    local offHg = Num(cfg.HungerMaxAmpY, 0.06) * vHg
-- 合成口径与正弦模式一致：大的主导 + 小的按 CoupleScale 叠加
    local couple = Num(cfg.CoupleScale, 0.35)
    if couple < 0 then couple = 0 end
    if couple > 1 then couple = 1 end
    local offY
    if offHp >= offHg then
        offY = offHp + offHg * couple
    else
        offY = offHg + offHp * couple
    end
    local ampX = math.max(Num(cfg.HealthMaxAmpX, 0) * vHp, Num(cfg.HungerMaxAmpX, 0) * vHg)
    return ampX, offY
end
-- 每条通道的幅度：把比例换成 0..1 的强度
function SR.ChannelStrength(ratio, threshold)
    if ratio == nil or threshold == nil then return 0 end
    if threshold <= 0 then return 0 end
    if ratio >= threshold then return 0 end
    local r = ratio
    if r < 0 then r = 0 end
    local k = (threshold - r) / threshold
    if k < 0 then k = 0 end
    if k > 1 then k = 1 end
    return k * k
end
-- 每物理帧：算目标幅度（不含相位）
-- hpRatio / hungerRatio：0..1，nil 表示取不到（当作 1 = 不抖）
function __MCF_SCOPE.ActorMT:ShakeUpdate(dt, hpRatio, hungerRatio)
    local cfg = ShakeCfg()
    if cfg == nil or cfg.Enabled ~= true then
        self.shakeAmpY = 0
        self.shakeAmpX = 0
        return 0, 0
    end
    dt = Num(dt, 0)
    if dt < 0 then dt = 0 end
-- 心跳模式（"跳一下、停、再跳一下"），不是正弦浮动
    if SR.BeatMode(cfg) == "pulse" then
        SR.BeatRigUpdate(self, cfg, dt, hpRatio, hungerRatio)
        return 0, 0
    end
    local hpK = SR.ChannelStrength(hpRatio, Num(cfg.HealthThreshold, 0.35))
    local hgK = SR.ChannelStrength(hungerRatio, Num(cfg.HungerThreshold, 0.25))
    local hpAmpY = Num(cfg.HealthMaxAmpY, 0.10) * hpK
    local hgAmpY = Num(cfg.HungerMaxAmpY, 0.06) * hgK
-- 合成：大的主导 + 小的按 CoupleScale 叠加（纯相加会抖得过猛）
    local couple = Num(cfg.CoupleScale, 0.35)
    if couple < 0 then couple = 0 end
    if couple > 1 then couple = 1 end
    local targetY
    if hpAmpY >= hgAmpY then
        targetY = hpAmpY + hgAmpY * couple
    else
        targetY = hgAmpY + hpAmpY * couple
    end
    local hpAmpX = Num(cfg.HealthMaxAmpX, 0) * hpK
    local hgAmpX = Num(cfg.HungerMaxAmpX, 0) * hgK
    local targetX = math.max(hpAmpX, hgAmpX)
-- 恢复收尾：目标幅度小于当前时按 FadeSec 线性收，大于时立刻跟上（危险升级要即时）
    local fade = Num(cfg.FadeSec, 0.6)
    if fade <= 0 then fade = 0.0001 end
    local curY = Num(self.shakeAmpY, 0)
    local curX = Num(self.shakeAmpX, 0)
    local rate = 1 / fade
    local function Approach(cur, target)
        if target >= cur then return target end
        local next_ = cur - rate * dt
        if next_ < target then next_ = target end
        if next_ < 0 then next_ = 0 end
        return next_
    end
    self.shakeAmpY = Approach(curY, targetY)
    self.shakeAmpX = Approach(curX, targetX)
-- 相位：两路各走各的周期，用 dt 累加（不依赖本机时间，暂停时不推进）
    local hpPeriod = Num(cfg.HealthPeriod, 0.35)
    local hgPeriod = Num(cfg.HungerPeriod, 0.60)
    if hpPeriod <= 0 then hpPeriod = 0.35 end
    if hgPeriod <= 0 then hgPeriod = 0.60 end
    self.shakePhaseHp = (Num(self.shakePhaseHp, 0) + dt * 2 * math.pi / hpPeriod) % (2 * math.pi)
    self.shakePhaseHg = (Num(self.shakePhaseHg, 0) + dt * 2 * math.pi / hgPeriod) % (2 * math.pi)
-- 记录两路强度，供取偏移时按比例混合相位（见 ShakeOffset）
    self.shakeKhp = hpK
    self.shakeKhg = hgK
    return self.shakeAmpY, self.shakeAmpX
end
-- 取本帧偏移（格）。由 ApplyPose 调用，返回值直接加到 ox/oy 上。
function __MCF_SCOPE.ActorMT:ShakeOffset()
-- 心跳模式：偏移由节拍脉冲直接给出（脉冲之间恒为 0，所以会"静止"下来）
    local cfgPulse = ShakeCfg()
    if cfgPulse ~= nil and SR.BeatMode(cfgPulse) == "pulse" then
        return SR.BeatRigOffset(self, cfgPulse)
    end
    local ampY = Num(self.shakeAmpY, 0)
    local ampX = Num(self.shakeAmpX, 0)
    if ampY <= 0 and ampX <= 0 then return 0, 0 end
    local cfg = ShakeCfg()
    local phaseHp = Num(self.shakePhaseHp, 0)
    local phaseHg = Num(self.shakePhaseHg, 0)
    local couplePhase = 0.8
    if cfg ~= nil then couplePhase = Num(cfg.CouplePhase, 0.8) end
-- 两路按强度加权混合相位：只有血量低时就是纯血量节奏，
-- 只有饥饿低时就是纯饥饿节奏，两者都低时处在中间（且天然错相）。
    local kHp = Num(self.shakeKhp, 0)
    local kHg = Num(self.shakeKhg, 0)
    local total = kHp + kHg
    local phase
    if total <= 0 then
        phase = phaseHp
    else
        phase = (phaseHp * kHp + (phaseHg + couplePhase) * kHg) / total
    end
    local offY = ampY * math.sin(phase)
-- 水平通道用两倍频 + 90° 相位：只在配置了 HealthMaxAmpX > 0 时才非零，
-- 默认 0 = 纯上下跳动。
    local offX = 0
    if ampX > 0 then
        offX = ampX * math.sin(phase * 2 + math.pi * 0.5)
    end
    return offX, offY
end
-- 重置（换人物 / 死亡 / 换皮肤时清残留）
function __MCF_SCOPE.ActorMT:ShakeReset()
    self.shakeAmpY = 0
    self.shakeAmpX = 0
    self.shakePhaseHp = 0
    self.shakePhaseHg = 0
    self.shakeKhp = 0
    self.shakeKhg = 0
-- 心跳模式的两路计时也一起清（换人物/死亡后不该带着上一个人的节拍）
    self.beatHp = nil
    self.beatHg = nil
end
-- HUD 侧：给 vitalsbar 用的单值查询
-- 返回 像素偏移（正 = 向下）
function SR.HudOffset(dt, hpRatio, hungerRatio)
    local cfg = ShakeCfg()
    if cfg == nil or cfg.Enabled ~= true or cfg.HudEnabled ~= true then return 0 end
    dt = Num(dt, 0)
    if dt ~= dt or dt < 0 then dt = 0 end
-- HUD 的相位推进用模块级状态（HUD 只有一个，不需要按人物区分）
    SR.hudPhase = (Num(SR.hudPhase, 0) + dt * 2 * math.pi / math.max(0.01, Num(cfg.HudPeriod, 0.40)))
        % (2 * math.pi)
    local hpK = SR.ChannelStrength(hpRatio, Num(cfg.HealthThreshold, 0.35))
    local hgK = SR.ChannelStrength(hungerRatio, Num(cfg.HungerThreshold, 0.25))
    local k = math.max(hpK, hgK)
    if k <= 0 then
-- 恢复时也走同一段正弦收尾，避免突然归零（用当前相位继续，幅度线性衰减）
        local cur = Num(SR.hudAmp, 0)
        local fade = math.max(0.0001, Num(cfg.FadeSec, 0.6))
        cur = cur - (1 / fade) * dt
        if cur < 0 then cur = 0 end
        SR.hudAmp = cur
        if cur <= 0 then return 0 end
        return cur * math.sin(SR.hudPhase)
    end
    local target = Num(cfg.HudMaxAmpY, 6) * k
    local cur = Num(SR.hudAmp, 0)
    SR.hudAmp = math.max(cur, target)  -- 升级立刻跟上；降级由上面的分支慢慢收
    return SR.hudAmp * math.sin(SR.hudPhase)
end
-- HUD 逐图标抖动
-- 需求："低血量时饱食度和血量条应由多个图标分别进行小幅跳动而非整体跳动"。
-- 原来的 SR.HudOffset 是整条平移（ROOT 一个控件上下走），血条和饱食度条
-- 会一起跳。这里换成"每个图标自己跳、幅度各不同、相位逐格错开"：
-- SR.HudStep(dt, hpRatio, hungerRatio) 推进一步，算两行各自的幅度
-- SR.HudIconOffset(rowKey, index, count) 取某个图标的像素偏移
-- 由 vitalsbar.Bar.ShakeApply 在 perIcon 模式下调用。
-- 随机感来自"引擎本地随机抽取一次后缓存"的每格稳定系数（文件前部 StableCoef），
-- 不用 math.random，不受全局随机种子影响，
-- 同一格每帧结果稳定（否则图标会随机乱闪）。
-- 推进一步：返回是否还在抖（false 表示调用方要把所有偏移清零复原）
-- count = 这一排有几格图标（可选；HudIconOffset 取偏移时也用得到）
function SR.HudStep(dt, hpRatio, hungerRatio, count)
    local cfg = ShakeCfg()
    if cfg == nil or cfg.Enabled ~= true or cfg.HudEnabled ~= true then
        SR.hudAmpHp = 0
        SR.hudAmpHg = 0
        SR.DiagTick(dt, hpRatio, hungerRatio)
        return false
    end
    dt = Num(dt, 0)
    if dt ~= dt or dt < 0 then dt = 0 end
    SR.hudCount = math.floor(Num(count, Num(SR.hudCount, 0)))
    if SR.hudCount < 1 then SR.hudCount = 0 end
-- 心跳模式
    if SR.BeatMode(cfg) == "pulse" then
        SR.beatHudHp = SR.beatHudHp
            or { t = 0, age = -1, interval = 1, seq = 0, tier = nil, value = 0, triggerAge = -1 }
        SR.beatHudHg = SR.beatHudHg
            or { t = 0, age = -1, interval = 1, seq = 0, tier = nil, value = 0, triggerAge = -1 }
        SR.BeatAdvance(cfg, SR.beatHudHp, dt, hpRatio)
        SR.BeatAdvance(cfg, SR.beatHudHg, dt, hungerRatio)
-- 保持旧的幅度字段，方便外部（调试面板/其它脚本）读到一个"当前强度"
        SR.hudAmpHp = Num(SR.beatHudHp.value, 0)
        SR.hudAmpHg = Num(SR.beatHudHg.value, 0)
        SR.DiagTick(dt, hpRatio, hungerRatio)
        return (SR.beatHudHp.tier ~= nil) or (SR.beatHudHg.tier ~= nil)
    end
    SR.hudPhase = (Num(SR.hudPhase, 0) + dt * 2 * math.pi / math.max(0.01, Num(cfg.HudPeriod, 0.40)))
        % (2 * math.pi)
    local maxAmp = Num(cfg.HudMaxAmpY, 6)
    local hpTarget = maxAmp * SR.ChannelStrength(hpRatio, Num(cfg.HealthThreshold, 0.35))
    local hgTarget = maxAmp * SR.ChannelStrength(hungerRatio, Num(cfg.HungerThreshold, 0.25))
    local fade = math.max(0.0001, Num(cfg.FadeSec, 0.6))
-- 升级立刻跟上（取大）；降级按 FadeSec 慢慢收，和 SR.HudOffset 的口径一致
    local function approach(cur, target)
        cur = Num(cur, 0)
        if target >= cur then return target end
        cur = cur - (maxAmp / fade) * dt
        if cur < target then cur = target end
        if cur < 0 then cur = 0 end
        return cur
    end
    SR.hudAmpHp = approach(SR.hudAmpHp, hpTarget)
    SR.hudAmpHg = approach(SR.hudAmpHg, hgTarget)
    return (Num(SR.hudAmpHp, 0) > 0.05) or (Num(SR.hudAmpHg, 0) > 0.05)
end
-- 某个图标的像素偏移（正 = 向下）
-- rowKey = "health" / "hunger"；其它行（护甲）恒 0，不参与抖动
-- index = 1..count，1 是这一行**最左**那格（与屏幕位置无关）
function SR.HudIconOffset(rowKey, index, count)
-- 心跳模式下逐图标取偏移
    local cfg = ShakeCfg()
    if cfg ~= nil and SR.BeatMode(cfg) == "pulse" then
        local st = nil
        local salt = 0
        if rowKey == "health" then
            st, salt = SR.beatHudHp, 1
        elseif rowKey == "hunger" then
            st, salt = SR.beatHudHg, 2
        else
            return 0
        end
        if st == nil or st.tier == nil then return 0 end
        if Num(st.triggerAge, -1) < 0 then return 0 end
        index = math.floor(Num(index, 1))
        if index < 1 then index = 1 end
        local pulse = Num(cfg.BeatPulseSec, 0.12)
        if pulse < 0.02 then pulse = 0.02 end
-- 这一格的三样随机值：整记心跳只在第一次取偏移时抽一次，之后一直用同一份
        st.cells = st.cells or {}
        local cell = st.cells[index]
        if cell == nil then
            local spread = Num(cfg.HudIconAmpSpread, 0.55)
            if spread < 0 then spread = 0 end
            if spread > 0.9 then spread = 0.9 end
-- 方向：默认每格各自随机；HudIconCoherentDir=true 时整排共用一个随机方向
            local dir = -1
            if cfg.HudIconCoherentDir == true then
                if st.coherentDir == nil then
                    st.coherentDir = (Num(SR.Rand01(), 0.5) < 0.5) and -1 or 1
                end
                dir = st.coherentDir
            elseif cfg.HudIconRandomDir == false then
                dir = -1
            elseif Num(SR.Rand01(), 0.5) >= 0.5 then
                dir = 1
            end
-- 幅度：默认随机 0.55~1.0；关掉随机就用抽取一次后缓存的固定差异（同一格每帧稳定）
            local amp
            if cfg.HudIconRandomAmp == false then
                amp = 1 - spread * StableCoef(salt .. ":" .. index)
            else
                amp = 0.55 + 0.45 * Num(SR.Rand01(), 0.5)
            end
-- 起步延迟：★ 需求 = "按顺序依次跳动"，不是同时、也不是随机错开
-- · 血条从左到右依次跳（最左边那一格先跳）；
-- 饱食度条从右到左依次跳（最右边那一格先跳）。
-- · 两排的朝向**相反**，所以起步顺序也相反：
-- 血条正向填充（IconState 里 slot = index），索引 1 = 视觉最左格 ⇒ 索引升序；
-- 饱食度反向填充（slot = count - index + 1），索引 1 = 视觉最右格
-- ⇒ 必须索引倒序起步，屏幕上才会是"右 → 左"。
-- 判定见下面的 rev（读 vitalsbar 的 hungerReverse，玩家改开关这里跟着变）。
-- · 不等上一格播完：step(0.1s) < pulse(0.3s)，所以同一时刻有 3 格在动，
-- 连起来就是一道从左（或从右）扫过去的波浪。
-- · 夹紧：若 count*step 超过当前档的间隔，就把 step 压到 interval/count。
-- 否则排在后面的格子永远追不上下一记心跳（每记会把 triggerAge 清零，
-- 后几格会表现为"整排只跳到一半就重来"）。
-- · BeatCellOrdered = false 时回退旧的随机错开（BeatHudMaxDelaySec）。
            local interval = Num(st.interval, 0)
            local delay
            if cfg.BeatCellOrdered == false then
                local delayMax = Num(cfg.BeatHudMaxDelaySec, 0.08)
                if interval > 0 and delayMax > interval * 0.25 then delayMax = interval * 0.25 end
                if delayMax < 0 then delayMax = 0 end
                delay = SR.RandRange(0, delayMax, index)
            else
                local step = Num(cfg.BeatCellStepSec, 0.1)
                if step < 0 then step = 0 end
                local n = math.floor(Num(count, 0))
                if n < 1 then n = math.floor(Num(SR.hudCount, 0)) end
                if n < 1 then n = 10 end
                if interval > 0 and step * n > interval then step = interval / n end
                local rev = false
                if rowKey == "hunger" then
                    local vb = MCFActors.Settings and MCFActors.Settings.VitalsBar
                    rev = (vb == nil) or (vb.hungerReverse ~= false)
                end
                if rev then
                    delay = (n - index) * step
                else
                    delay = (index - 1) * step
                end
            end
            cell = { dir = dir, amp = amp, delay = delay }
            st.cells[index] = cell
        end
-- 这一格从"整排触发那一帧"起过了多久：减去它自己的起步延迟
        local age = Num(st.triggerAge, -1) - Num(cell.delay, 0)
        if age < 0 or age > pulse then return 0 end
        local u = age / pulse
        local shape = SR.BeatShapeAt(cfg, u)
        if shape <= 0 then return 0 end
-- st.tier 里存的是**档号整数**（BeatAdvance 里的 `st.tier = tierIndex`），
-- Lua 索引数字会直接抛 "attempt to index a number value"。
-- 这一行又在 Bar.ShakeApply 的 WithScreen 匿名函数里被调用，错误一路抛到
-- Bar.OnFrame，再被 05_skins.lua 的 `MCF_Invoke(vitalsBar.OnFrame, ...)` 吞掉
-- —— 结果是：HUD 一格都不动，而日志里一个字都没有（排查时完全看不出）。
-- 档表要用 st.tierRef（BeatAdvance 每次都会写 `st.tierRef = tier`）。
        local tierRef = st.tierRef
        local scale = Num(tierRef and tierRef[4] or nil, 1)
        local px = Num(cfg.HudMaxAmpY, 6) * scale * shape * Num(cell.amp, 1)
        local pxAbs = math.floor(px + 0.5)
-- 非零下限：只要有形状（shape>0）就至少跳 1 像素，别被取整吃掉
        if pxAbs < 1 then pxAbs = 1 end
        if Num(cell.dir, -1) < 0 then return -pxAbs end
        return pxAbs
    end
    local amp = 0
    local salt = 0
    if rowKey == "health" then
        amp = Num(SR.hudAmpHp, 0)
        salt = 1
    elseif rowKey == "hunger" then
        amp = Num(SR.hudAmpHg, 0)
        salt = 2
    else
        return 0
    end
    if amp <= 0 then return 0 end
    local cfg = ShakeCfg()
    if cfg == nil then return 0 end
    index = math.floor(Num(index, 1))
    if index < 1 then index = 1 end
    count = math.floor(Num(count, 1))
    if count < 1 then count = 1 end
-- 每格幅度不同（每格抽取一次后缓存的稳定系数），相位再逐格错开
    local spread = Num(cfg.HudIconAmpSpread, 0.55)
    if spread < 0 then spread = 0 end
    if spread > 0.9 then spread = 0.9 end
    local stagger = Num(cfg.HudIconStagger, 0.9)
    local f = 1 - spread * StableCoef(salt .. ":" .. index)
    local phase = Num(SR.hudPhase, 0) + index * stagger
    return amp * f * math.sin(phase)
end
-- 头顶世界血条（worldbar）这一路
function SR.WorldBeatStep(dt, hpRatio)
    local cfg = ShakeCfg()
    if cfg == nil or cfg.Enabled ~= true then return 0 end
    if cfg.WorldRowEnabled == false then return 0 end
    dt = Num(dt, 0)
    if dt ~= dt or dt < 0 then dt = 0 end
    local maxPx = Num(cfg.WorldMaxPx, 8)
    local mode = SR.BeatMode(cfg)
    if mode == "off" then return 0 end
    if mode == "sine" then
-- 旧正弦模式：世界血条跟着血量的正弦浮动（幅度按 ChannelStrength 衰减）
        SR.worldPhase = (Num(SR.worldPhase, 0)
            + dt * 2 * math.pi / math.max(0.01, Num(cfg.HudPeriod, 0.40))) % (2 * math.pi)
        local k = SR.ChannelStrength(hpRatio, Num(cfg.HealthThreshold, 0.35))
        if k <= 0 then
            SR.worldLast = 0
            return 0
        end
        local v = maxPx * k * (0.5 + 0.5 * math.sin(SR.worldPhase))
        SR.worldLast = v
        return v
    end
    SR.beatWorld = SR.beatWorld
        or { t = 0, age = -1, interval = 1, seq = 0, tier = nil, value = 0, triggerAge = -1 }
    local v = SR.BeatAdvance(cfg, SR.beatWorld, dt, hpRatio)
    if v <= 0 then
        SR.worldLast = 0
        return 0
    end
    local lift = maxPx * v
    SR.worldLast = lift
    return lift
end
function SR.WorldReset()
    SR.beatWorld = nil
    SR.worldPhase = 0
    SR.worldLast = 0
end
-- 诊断（config 里的 DiagSeconds > 0 时生效）
function SR.DiagTick(dt, hpRatio, hungerRatio)
    local cfg = ShakeCfg()
    if cfg == nil then return end
    local every = Num(cfg.DiagSeconds, 0)
    if every <= 0 then
        SR.diagT = 0
        return
    end
    SR.diagT = Num(SR.diagT, 0) + Num(dt, 0)
    if SR.diagT < every then return end
    SR.diagT = 0
    if type(LogToFile) ~= "function" then return end
    local hp = SR.beatHudHp or {}
    local hg = SR.beatHudHg or {}
    MCF_Invoke(LogToFile, string.format(
        "[MCF.Shake] diag hp=%.3f hunger=%.3f tierHp=%s tierHg=%s intervalHp=%.2f intervalHg=%.2f"
            .. " hudHp=%.2f hudHg=%.2f world=%.2f pulse=%.2f mode=%s",
        Num(hpRatio, -1), Num(hungerRatio, -1),
        tostring(hp.tier), tostring(hg.tier),
        Num(hp.interval, 0), Num(hg.interval, 0),
        Num(SR.hudAmpHp, 0), Num(SR.hudAmpHg, 0), Num(SR.worldLast, 0),
        Num(cfg.BeatPulseSec, 0), tostring(SR.BeatMode(cfg))))
end
-- HUD 重置（控件重建 / 换人物时调用）
function SR.HudReset()
    SR.hudPhase = 0
    SR.hudAmp = 0
    SR.hudAmpHp = 0
    SR.hudAmpHg = 0
-- 心跳模式的两路计时
    SR.beatHudHp = nil
    SR.beatHudHg = nil
    SR.hudCount = 0
-- 世界血条那一路与诊断计时
    SR.WorldReset()
    SR.diagT = 0
end
