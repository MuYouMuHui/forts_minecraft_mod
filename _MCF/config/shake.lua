-- config/shake.lua —— 低血量 / 低饱食度时的上下跳动（纯本机表现）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Shake = MCFActors.Settings.Shake or {}
do
    local S = MCFActors.Settings.Shake
-- 总开关：false = 一帧都不算（零开销）
-- master switch; false disables all shake math
    S.Enabled = true
-- 低血量
-- 触发阈值（占血量上限的比例）：0.35 = 血量低于 35% 开始抖
-- health ratio below which the shake starts
    S.HealthThreshold = 0.35
-- 见底时的最大幅度（格）。0.22 格 ≈ 28 世界单位，约人物身高的 12.6%
-- max vertical amplitude in cells at zero health
    S.HealthMaxAmpY = 0.1
-- 水平幅度（格）。0 = 只上下跳
-- horizontal amplitude in cells; 0 = vertical only
    S.HealthMaxAmpX = 0.0
-- 一个完整来回的周期（秒）。0.35 秒 ≈ 2.9 Hz，接近原版受伤抖动的急促感
-- full up-down period in seconds
    S.HealthPeriod = 0.35
-- 低饱食度
-- 触发阈值：0.25 = 饱食度低于 25% 开始抖
-- hunger ratio below which the shake starts
    S.HungerThreshold = 0.25
-- 见底时的最大幅度（格）。比低血量小、周期更长：饿是"虚"，不是"疼"
-- max amplitude in cells (smaller and slower than the health shake)
    S.HungerMaxAmpY = 0.1
    S.HungerMaxAmpX = 0.0
-- 周期 0.60 秒 ≈ 1.7 Hz
    S.HungerPeriod = 0.60
-- 两者同时触发时
-- 合成方式：取幅度更大的那一路做主导，另一路按 CoupleScale 叠加
-- （纯相加会抖到 0.16 格，看着像卡帧；取大 + 小幅叠加更有层次）
-- when both are active, the larger one dominates and the other is added at this scale
    S.CoupleScale = 0.35
-- 两路相位差（弧度）：避免竖直方向完全同频同步，看起来机械
-- phase offset between the two channels (radians)
    S.CouplePhase = 0.8
-- 恢复收尾
-- 触发条件消失后，用这么多秒把幅度线性收到 0（平滑停止）
-- seconds to ramp the amplitude back to zero after recovering
    S.FadeSec = 0.6
-- HUD（三排状态条）
-- 是否让 HUD 跟着抖（关闭则只有人物抖）
-- also shake the HUD vitals bar
    S.HudEnabled = true
-- HUD 的竖直幅度（像素，见底时）
-- HUD vertical amplitude in screen pixels at zero health/hunger
    S.HudMaxAmpY = 12
-- HUD 周期（秒）：比人物稍慢一点，视觉上不会"人和条一起抽"
-- HUD period in seconds
    S.HudPeriod = 0.40
-- 是否让 HUD 只抖血量那一行（false = 三排整体抖）
-- true = only shake the health row, false = shake the whole vitals bar
    S.HudHealthRowOnly = false
-- HUD 抖动方式（需求：低血量时每个图标各自小幅跳动，而不是整条一起跳）
-- "perIcon" = 每个图标（心/鸡腿）自己上下跳，幅度与相位逐格不同 ☆默认
-- "whole" = 旧行为：整条状态条一起上下平移
-- "off" = HUD 完全不动
-- jitter mode: "perIcon" (each icon jitters on its own), "whole" (legacy), "off"
    S.HudJitterMode = "perIcon"
-- 相邻图标的相位错开量（弧度）：越大越像"波浪"，0 = 所有图标同步跳
-- phase step between neighbouring icons (radians)
    S.HudIconStagger = 0.9
-- 每格幅度的差异比例（0 = 全部一样高，0.9 = 最强格只有最弱格的 10%）
-- 由整数散列决定，同一格每帧稳定，不会随机乱闪
-- per-icon amplitude spread factor (0..0.9)
    S.HudIconAmpSpread = 0.55
-- 跳动模式
-- heartbeat mode: "pulse" (discrete beats) / "sine" (legacy float) / "off"
    S.BeatMode = "pulse"
-- 三档门槛表，顺序必须是"从松到紧"（阈值递减）：
-- { 比例门槛, 间隔最短秒, 间隔最长秒, 这一档的幅度系数 }
-- · 比例 <= 门槛 就进入这一档（边界值也触发）；三档都满足时取**最后一条**
-- · ★ 间隔是**每次到点后重新抽的随机数**（引擎随机数，不是固定节拍），
-- 所以同一档里每次等待时长都不一样，不会像节拍器那样机械
-- tier table: {ratio below which it applies, min interval, max interval, amplitude scale}
    S.BeatTiers = {
        { 0.90, 3.0, 5.0, 0.80 },   -- 70% 以下：约 3~5 秒跳一次
        { 0.70, 1.0, 3.0, 0.80 },
        { 0.50, 0.5, 1.0, 0.80 },   -- 50% 以下：约 1~3 秒跳一次
        { 0.30, 0.1, 0.5, 0.80 },   -- 30% 以下：约 0.3~1 秒跳一次（急促）
    }
-- 一次脉冲持续多久（秒）。0.30 秒 ≈ 7~9 个渲染帧：够看清"跳起来 → 顶点卡一下 → 落回"。
-- duration of one beat pulse in seconds
    S.BeatPulseSec = 0.30
-- 脉冲内部形状（四段占脉冲时长的比例）：
-- {上升, 顶点保持, 回落, 静止}
-- 顶点保持 = "卡顿感"的来源：跳上去之后停一下再掉下来，
-- 而不是正弦那样平滑地来回。（四段和不必等于 1，内部会归一化）
-- pulse shape: rise / hold at peak / fall / rest (normalised internally)
    S.BeatShape = { 0.25, 0.40, 0.25, 0.10 }
-- 是否让整排按**顺序依次**跳（需求：血条从左到右、饱食度从右到左）
-- true = 顺序模式 ☆默认：最左（血条）/ 最右（饱食度）那一格先跳，
-- 每 0.1 秒轮到下一格，**不等上一格播完** ⇒ 像一道波浪扫过整排
-- false = 旧的随机错开模式（改用下面的 BeatHudMaxDelaySec）
-- ordered per-icon beats (left→right for health, right→left for hunger)
    S.BeatCellOrdered = true
-- 顺序模式下相邻两格的起步间隔（秒）。用户指定 0.1 秒。
-- per-icon step delay in ordered mode (seconds)
    S.BeatCellStepSec = 0.10
-- 【仅 BeatCellOrdered = false 时生效】随机错开的延迟上限（秒）
-- 实际延迟是 0~这个值之间的随机数，并被夹到不超过"当前档间隔的 1/4"
-- max per-icon random delay in seconds (random mode only)
    S.BeatHudMaxDelaySec = 0.08
-- 每一格图标是否各自随机选"向上跳"还是"向下跳"
-- true = 每格独立随机方向（默认）
-- false = 全部向上跳
-- per-icon random up/down direction
    S.HudIconRandomDir = true
-- 整排是否强制同向（true = 整排一起向上或一起向下，方向每次心跳随机）
-- force the whole row to share one random direction
    S.HudIconCoherentDir = false
-- 每格幅度是否随机（true = 0.55~1.0 倍随机；false = 回到整数散列的固定差异）
-- random per-icon amplitude
    S.HudIconRandomAmp = true
-- 人物本体是否也跟着心跳（false = 只有 HUD 条在跳）
-- also move the character rig on each beat
    S.BeatRigEnabled = true
-- 头顶世界血条（worldbar）是否也参与心跳：只作用于**本机操控的人物**
-- also lift the overhead world health bar of the locally controlled actor
    S.WorldRowEnabled = true
-- 世界血条的上跳幅度（世界单位像素，血条本身 height=9、width=96）
-- lift amplitude of the overhead world bar (world units)
    S.WorldMaxPx = 8
-- 世界血条是否也响应饱食度（默认 false：没有饱食条，只看血量）
-- let the overhead bar follow hunger as well
    S.WorldHunger = false
-- 诊断：>0 时每 N 秒往 log.txt 写一行节拍状态（比例、命中档、间隔、三处幅度）
-- 反馈"还是没跳"时把它设成 1~2，看完再设回 0。
-- diag: log beat state every N seconds (0 = off)
    S.DiagSeconds = 0
-- 幅度上限沿用上面的 HealthMaxAmpY / HungerMaxAmpY（格）与 HudMaxAmpY（像素），
-- 再乘以所在档的幅度系数（BeatTiers 的第 4 项）。
-- amplitudes reuse HealthMaxAmpY / HungerMaxAmpY / HudMaxAmpY times the tier scale.
end
