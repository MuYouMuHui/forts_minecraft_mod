-- 调试面板指标采集：帧间隔、回调耗时、方块渲染段与模块遥测
Grid = Grid or {}
Grid.DebugMetrics = Grid.DebugMetrics or {}
local M = Grid.DebugMetrics
local C = Grid.DebugPanelConfig or {}
local LOOP_NAMES = { "update", "onupdate", "ondraw" }
M.active = false
M.module = nil
M.moduleAt = nil
M.lastFrame = nil
-- 取本机高精度秒；引擎接口不可用时退回 os.clock
local function Now()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        t = tonumber(ok and t or nil)
        if t ~= nil then return t end
    end
    if type(os) == "table" and type(os.clock) == "function" then return os.clock() end
    return nil
end
M.Now = Now
-- 新建环形窗口
local function NewWindow(cap)
    local n = math.floor(tonumber(cap) or 0)
    if n < 1 then n = 1 end
    return { cap = n, count = 0, head = 0, sum = 0, cur = nil, minv = nil, maxv = nil, skipped = 0, values = {} }
end
-- 清空一个窗口但保留容量
local function ResetWindow(w)
    w.count = 0
    w.head = 0
    w.sum = 0
    w.cur = nil
    w.minv = nil
    w.maxv = nil
    w.skipped = 0
    w.values = {}
end
-- 写入一个样本并增量维护最小 / 最大 / 平均
local function PushWindow(w, v)
    v = tonumber(v)
    if v == nil or v ~= v or v == math.huge or v == -math.huge then return end
    if v < 0 then v = 0 end
    w.cur = v
    if w.count < w.cap then
        w.count = w.count + 1
        w.head = w.head % w.cap + 1
        w.values[w.head] = v
        w.sum = w.sum + v
        if w.minv == nil or v < w.minv then w.minv = v end
        if w.maxv == nil or v > w.maxv then w.maxv = v end
        return
    end
    local pos = w.head % w.cap + 1
    local old = w.values[pos]
    w.values[pos] = v
    w.head = pos
    w.sum = w.sum + v - (tonumber(old) or 0)
    if old == w.minv or old == w.maxv then
        local lo, hi = nil, nil
        local i
        for i = 1, w.count do
            local x = w.values[i]
            if x ~= nil then
                if lo == nil or x < lo then lo = x end
                if hi == nil or x > hi then hi = x end
            end
        end
        w.minv, w.maxv = lo, hi
    else
        if w.minv == nil or v < w.minv then w.minv = v end
        if w.maxv == nil or v > w.maxv then w.maxv = v end
    end
end
-- 导出窗口统计快照
local function WinStats(w)
    if w == nil then return { cur = nil, min = nil, max = nil, avg = nil, count = 0, cap = 0, skipped = 0 } end
    local avg = nil
    if w.count > 0 then avg = w.sum / w.count end
    return { cur = w.cur, min = w.minv, max = w.maxv, avg = avg, count = w.count, cap = w.cap, skipped = w.skipped }
end
M.WinStats = WinStats
-- 按配置创建全部窗口
local function InitWindows()
    local c = Grid.DebugPanelConfig or C
    M.loops = {}
    M.coreRender = {}
    local i, name
    for i = 1, #LOOP_NAMES do
        name = LOOP_NAMES[i]
        local cap = tonumber(c.WindowOnUpdate) or 500
        if name == "update" then cap = tonumber(c.WindowUpdate) or 100 end
        if name == "ondraw" then cap = tonumber(c.WindowOnDraw) or 500 end
        M.loops[name] = {
            interval = NewWindow(cap),
            cost = NewWindow(cap),
            last = nil,
            start = nil,
            skipped = 0,
        }
        M.coreRender[name] = {
            dur = NewWindow(tonumber(c.WindowOnUpdate) or 500),
            lat = NewWindow(tonumber(c.WindowOnUpdate) or 500),
            work = 0,
            totalWork = 0,
        }
    end
end
-- 清空窗口、模块遥测与当前帧
function M.Reset()
    if M.loops == nil then InitWindows() end
    local i, name
    for i = 1, #LOOP_NAMES do
        name = LOOP_NAMES[i]
        local rec = M.loops[name]
        ResetWindow(rec.interval)
        ResetWindow(rec.cost)
        rec.last, rec.start, rec.skipped = nil, nil, 0
        local R = M.coreRender[name]
        ResetWindow(R.dur)
        ResetWindow(R.lat)
        R.work, R.totalWork = 0, 0
    end
    M.module = nil
    M.moduleAt = nil
    M.lastFrame = nil
end
-- 把采样总开关同步给世界模块：关闭时模块侧回调计时 / 渲染段采样全部停止
function M.SyncModuleActive()
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return false end
    local target = MCF_Target("_mcf_world")
    if type(target) ~= "string" or target == "" then return false end
    local ok, res = pcall(MCF_CallScript, target, -1, "mcf_blocks_debug_set_active", { M.active == true and 1 or 0 }, nil)
    return ok and (res == true or res == 1 or res == "1")
end
-- 读取唯一采样开关：false = 所有采样逻辑停止
function M.IsActive()
    return M.active == true
end
-- 开关面板时决定是否采样；打开时从空窗口开始，并同步世界模块
function M.SetActive(on)
    on = on == true
    if on == M.active and on == false then return end
    M.active = on
    M.Reset()
    M.SyncModuleActive()
end
-- 回调进入：记录与上一次进入的帧间隔，并记下本次开始时间
function M.BeginLoop(name, frame)
    local rec = M.loops and M.loops[name]
    if rec == nil or not M.active then return end
    local t = Now()
    if t == nil then return end
    if name == "update" and frame ~= nil then M.lastFrame = frame end
    local last = rec.last
    rec.last = t
    rec.start = t
    if last == nil then return end
    local ms = (t - last) * 1000
    local gap = tonumber((Grid.DebugPanelConfig or C).MaxSampleGap) or 2.0
    if ms < 0 then
        rec.skipped = rec.skipped + 1
        return
    end
    if ms > gap * 1000 then
        rec.skipped = rec.skipped + 1
        rec.interval.skipped = rec.interval.skipped + 1
        return
    end
    PushWindow(rec.interval, ms)
end
-- 回调退出：记录本次回调自身耗时
function M.EndLoop(name)
    local rec = M.loops and M.loops[name]
    if rec == nil or not M.active then return end
    local t0 = rec.start
    rec.start = nil
    if t0 == nil then return end
    local t = Now()
    if t == nil then return end
    local ms = (t - t0) * 1000
    local gap = tonumber((Grid.DebugPanelConfig or C).MaxSampleGap) or 2.0
    if ms < 0 then return end
    if ms > gap * 1000 then return end
    PushWindow(rec.cost, ms)
end
-- 记录框架方块渲染段（秒数、单方块毫秒延迟与处理数）
function M.RecordCoreRender(name, t0, t1, work)
    local R = M.coreRender and M.coreRender[name]
    if R == nil or not M.active then return end
    if t0 == nil or t1 == nil then return end
    local ms = (t1 - t0) * 1000
    if ms < 0 then ms = 0 end
    local w = math.floor(tonumber(work) or 0)
    if w < 0 then w = 0 end
    R.work = w
    R.totalWork = R.totalWork + w
    PushWindow(R.dur, ms / 1000)
    if w > 0 then PushWindow(R.lat, ms / w) end
end
-- 读取窗口统计
function M.LoopInterval(name)
    local rec = M.loops and M.loops[name]
    return WinStats(rec and rec.interval)
end
function M.LoopCost(name)
    local rec = M.loops and M.loops[name]
    return WinStats(rec and rec.cost)
end
function M.CoreRender(name)
    local R = M.coreRender and M.coreRender[name]
    if R == nil then return nil end
    return { dur = WinStats(R.dur), lat = WinStats(R.lat), work = R.work, totalWork = R.totalWork }
end
-- 向世界模块拉取一次扁平遥测表
function M.PollModule()
    if not M.active then return nil end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return M.module end
    local target = MCF_Target("_mcf_world")
    if type(target) ~= "string" or target == "" then return M.module end
    local ok, res = pcall(MCF_CallScript, target, -1, "mcf_blocks_debug_stats", { M.active == true and 1 or 0 }, nil)
    if ok and type(res) == "table" and (res.alive == true or res.alive == 1) then
        M.module = res
        M.moduleAt = Now()
        return res
    end
    return M.module
end
-- 返回模块遥测及帧龄（秒）
function M.ModuleTelemetry()
    if type(M.module) ~= "table" then return nil, nil end
    local now = Now()
    local age = nil
    if now ~= nil and M.moduleAt ~= nil then
        age = now - M.moduleAt
        if age < 0 then age = 0 end
    end
    return M.module, age
end
InitWindows()
return M