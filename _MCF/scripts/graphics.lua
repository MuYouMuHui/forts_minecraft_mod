-- 本地画质预设、手动选项与自适应帧率控制
Grid = Grid or {}
Grid.Graphics = Grid.Graphics or {}
local G = Grid.Graphics
local Cfg = Grid.QualityConfig or {}
-- 兜底档位表（配置缺失时使用，与 config/graphics.lua 保持一致）
local FALLBACK_PRESETS = {
    [1] = { key = "Low", caveBg = false, nightMask = false, lod = false, barInterval = 15 },
    [2] = { key = "Medium", caveBg = true, nightMask = false, lod = false, barInterval = 12 },
    [3] = { key = "High", caveBg = true, nightMask = true, lod = false, barInterval = 10 },
    [4] = { key = "Ultra", caveBg = true, nightMask = false, lod = false, barInterval = 5 },
}
-- 档位英文名（仅用于英文 ASCII 日志）
local PRESET_NAMES = { [1] = "Low", [2] = "Medium", [3] = "High", [4] = "Ultra" }
-- 数值读取与范围裁剪
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 档位裁剪到 1..4（1 低 / 2 中 / 3 高 / 4 最高）
local function ClampPreset(v)
    return math.floor(Num(v, 3, 1, 4) + 0.5)
end
-- 取档位配置（配置缺失时回落兜底表）
local function PresetOf(index)
    local list = (type(Cfg.Presets) == "table") and Cfg.Presets or FALLBACK_PRESETS
    return list[index] or FALLBACK_PRESETS[index] or FALLBACK_PRESETS[3]
end
-- 血条 / 名称更新间隔范围（物理帧）
local function BarBounds()
    local lo = math.floor(Num(Cfg.BarIntervalMin, 1, 1, 100))
    local hi = math.floor(Num(Cfg.BarIntervalMax, 25, lo, 250))
    return lo, hi
end
-- 血条 / 名称更新间隔裁剪到配置范围
local function ClampBar(v)
    local lo, hi = BarBounds()
    return math.floor(Num(v, 10, lo, hi) + 0.5)
end
-- 普通 Log 输出（仅英文 ASCII）
local function QLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Quality] " .. tostring(msg))
    end
end
-- 同步画质开关到世界模块；返回是否成功送达
local function SendWorld(flags)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return false end
    local okTarget, target = pcall(MCF_Target, "_mcf_world")
    if not okTarget or type(target) ~= "string" or target == "" then return false end
    local args = {
        flags.caveBg == true and 1 or 0,
        flags.nightMask == true and 1 or 0,
        flags.lod == true and 1 or 0,
    }
    local ok, res = pcall(MCF_CallScript, target, -1, "mcf_blocks_set_quality", args, nil)
    return ok and res ~= nil and res ~= false
end
-- 给血条 / 名称模块设置物理帧跟踪间隔
local function SetBarInterval(interval)
    local WB = (type(MCFPlayers) == "table") and MCFPlayers.WorldBar or nil
    if type(WB) == "table" and type(WB.SetSampleInterval) == "function" then
        local ok, res = MCF_Invoke(WB.SetSampleInterval, interval)
        return ok == true and res ~= nil
    end
    return false
end
-- 当前选择档位（1 低 / 2 中 / 3 高 / 4 最高；默认高）
G.selected = ClampPreset(Cfg.DefaultPreset)
-- 当前生效的四个独立开关（手动项可覆盖档位默认值；初始值取默认档位）
local defaultFlags = PresetOf(G.selected)
G.manual = {
    caveBg = defaultFlags.caveBg == true,
    nightMask = defaultFlags.nightMask == true,
    lod = defaultFlags.lod == true,
    barInterval = ClampBar(defaultFlags.barInterval),
}
G.applied = nil         -- 当前实际应用的档位 1..4
G.worldSynced = false   -- 世界模块画质开关是否已同步
G.barSynced = false     -- 血条物理帧跟踪间隔是否已同步
G.lastSyncFrame = nil   -- 上次尝试同步世界模块的物理帧
local autoCfg = Cfg.Auto or {} -- 自动画质参数
G.auto = autoCfg.DefaultOn == true -- 自动调节开关
G.level = G.selected -- 本机目标档位
G.effective = nil -- 已下发的独立选项
-- 清除不连续样本和待应用档位。
local function ResetSample()
    G.lastTime, G.meanDelta, G.fps, G.pending = nil, nil, nil, nil
    G.slow, G.fast = 0, 0
end
-- 手动操作恢复所选上限，不将临时降档写入选项。
local function ManualMode()
    G.auto, G.level = false, G.selected
    ResetSample()
end
-- 读取玩家选择的独立选项。
function G.GetOverrides()
    return {
        caveBg = G.manual.caveBg == true,
        nightMask = G.manual.nightMask == true,
        lod = G.manual.lod == true,
        barInterval = G.manual.barInterval,
    }
end
-- 仅向发生变化的目标发送设置。自动档不得开启手动关闭的功能。
local function ApplyFlags(source, frame)
    if G.restoring then return true end
    local flags = G.GetOverrides() -- 以用户选项为上限的有效值
    if G.auto and G.level < G.selected then
        local preset = PresetOf(G.level) -- 当前降档限制
        flags.caveBg = flags.caveBg and preset.caveBg == true
        flags.nightMask = flags.nightMask and preset.nightMask == true
        flags.barInterval = math.max(flags.barInterval, ClampBar(preset.barInterval))
    end
    local prev = G.effective -- 上次发出的画质值
    G.applied, G.effective = G.level, flags
    if not prev or prev.barInterval ~= flags.barInterval then G.barSynced = SetBarInterval(flags.barInterval) end
    if not prev or prev.caveBg ~= flags.caveBg or prev.nightMask ~= flags.nightMask or prev.lod ~= flags.lod then
        G.worldSynced = SendWorld(flags)
        G.lastSyncFrame = tonumber(frame)
    elseif prev.barInterval == flags.barInterval then
        return true
    end
    QLog(string.format("apply preset=%s caveBg=%d nightMask=%d lod=%d barInterval=%d world=%s source=%s frame=%s",
        PRESET_NAMES[G.level] or tostring(G.level),
        flags.caveBg == true and 1 or 0,
        flags.nightMask == true and 1 or 0,
        flags.lod == true and 1 or 0,
        tonumber(flags.barInterval) or 10,
        G.worldSynced and "ok" or "pending",
        tostring(source or "msf"),
        tostring(frame)))
    return true
end
-- 世界模块 / 血条模块未同步成功时每 10 物理帧重试一次
local function SyncPending(frame)
    local f = tonumber(frame) or 0
    if G.applied == nil then return end
    local flags = G.effective
    if G.barSynced ~= true then
        G.barSynced = SetBarInterval(flags.barInterval)
    end
    if G.worldSynced ~= true then
        if G.lastSyncFrame == nil or f < G.lastSyncFrame or (f - G.lastSyncFrame) >= 10 then
            G.worldSynced = SendWorld(flags)
            G.lastSyncFrame = f
        end
    end
end
-- 选择画质档位：用档位默认值重写四个独立开关，然后立即应用
function G.SetPreset(index, source)
    local preset = ClampPreset(index)
    G.selected = preset
    ManualMode()
    local p = PresetOf(preset)
    G.manual.caveBg = p.caveBg == true
    G.manual.nightMask = p.nightMask == true
    G.manual.lod = p.lod == true
    G.manual.barInterval = ClampBar(p.barInterval)
    if Cfg.Enabled == false then return preset end
    ApplyFlags(source or "msf", MCF ~= nil and MCF.lastFrame or nil)
    return preset
end
-- 单独修改一个手动开关：caveBg / nightMask / lod 为 1 关 2 开，barInterval 为物理帧间隔
function G.SetOption(key, value, source)
    if key == "caveBg" or key == "nightMask" or key == "lod" then
        local on = math.floor(tonumber(value) or 1) >= 2
        if key == "caveBg" then G.manual.caveBg = on
        elseif key == "nightMask" then G.manual.nightMask = on
        else G.manual.lod = on end
    elseif key == "barInterval" then
        G.manual.barInterval = ClampBar(value)
    else
        return G.GetOverrides()
    end
    ManualMode()
    if Cfg.Enabled == false then return G.GetOverrides() end
    ApplyFlags(source or "msf", MCF ~= nil and MCF.lastFrame or nil)
    return G.GetOverrides()
end
-- 切换自动策略时回到手动值，面板保留玩家设置的恢复上限。
function G.SetAuto(on)
    G.auto, G.level = on == true and Cfg.Enabled ~= false, G.selected
    ResetSample()
    if Cfg.Enabled ~= false then ApplyFlags("auto-toggle", MCF and MCF.lastFrame) end
    return G.auto
end
-- 显示帧仅测本机真实帧间隔，物理时间和面板采样均不参与判定。
function G.SampleDisplay()
    if not G.auto or Cfg.Enabled == false then return end
    if not G.applied or type(GetRealTime) ~= "function" or (type(IsPaused) == "function" and IsPaused())
        or (Grid.Load and Grid.Load.shown and not Grid.Load.userHidden and not Grid.Load.timeoutHidden)
        or (Grid.Grid and Grid.Grid.IsReady and not Grid.Grid.IsReady()) then
        ResetSample()
        return
    end
    local now = GetRealTime() -- 会话秒数
    if type(now) ~= "number" or now ~= now or now < 0 or now == math.huge then ResetSample(); return end
    local dt = G.lastTime and now - G.lastTime -- 相邻显示回调间隔
    if not dt or dt <= 0 or dt > (autoCfg.MaxGap or 0.5) then
        ResetSample()
        G.lastTime = now
        return
    end
    G.lastTime = now
    if G.pending then return end
    local weight = 1 - math.exp(-dt / math.max(0.01, autoCfg.SmoothSeconds or 1)) -- 按实时时长平滑
    G.meanDelta = G.meanDelta and (G.meanDelta + weight * (dt - G.meanDelta)) or dt
    G.fps = 1 / G.meanDelta
    G.slow = (G.level > 1 and G.fps < (autoCfg.LowFPS or 40)) and (G.slow + dt) or 0
    G.fast = (G.level < G.selected and G.fps > (autoCfg.HighFPS or 55)) and (G.fast + dt) or 0
    if G.slow >= (autoCfg.DownSeconds or 3) then
        G.pending = G.level - 1
    elseif G.fast >= (autoCfg.UpSeconds or 10) then
        G.pending = G.level + 1
    end
end
-- 沿用物理帧的本机设置入口，逐档提交，不推进任何战斗状态。
function G.Update(frame)
    if Cfg.Enabled == false then return end
    if MCF == nil or MCF.lastFrame == nil then return end
    local f = tonumber(frame) or 0
    if G.auto and G.pending then
        G.level = math.max(1, math.min(G.selected, G.pending))
        G.pending, G.slow, G.fast = nil, 0, 0
        ApplyFlags("auto", f)
    end
    if G.applied == nil then
        ApplyFlags("init", f)
        return
    end
    SyncPending(f)
end
-- 换局 / 离开战局：清掉本局实际应用标记，下一帧按当前档位与手动开关重新应用
function G.Reset(reason)
    ResetSample()
    G.level, G.effective = G.selected, nil
    G.applied = nil
    G.worldSynced = false
    G.barSynced = false
    G.lastSyncFrame = nil
end