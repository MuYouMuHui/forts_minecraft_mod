-- dim/switch.lua —— 维度切换：共享记录落地 + 本机视图切换
-- 共享部分（rec.worldIndex）由 MCF_DimSwitch 事件在所有端同帧写入；
-- 本机部分（渲染 / 缓存 / 控件）只在物理帧里做，绝不在事件回调里删建控件。
Dim.Switch = {}
local Switch = Dim.Switch
-- 玩家 id 的上界：pid = 客户端序号 * 10000 + 角色序号
local PID_MAX = 1600000
-- 等待执行的本机视图切换：nil = 没有待处理
Switch.pendingView = nil
-- 记录日志（本文件不持有 Util 别名，必须走全局）
function Switch.Log(text)
    if Grid.Utils ~= nil and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, text, L"[MCF] ", text)
    end
end
-- 已处理到的切换序号：data.mcfDimSwitch[pid] = seq（去重用）
local function SeenOf(pid)
    if type(data) ~= "table" then return nil end
    local seen = data.mcfDimSwitch
    if type(seen) ~= "table" then
        seen = {}
        data.mcfDimSwitch = seen
    end
    return seen, tostring(pid)
end
-- 解析并校验切换载荷 "pid|seq|dim"
function Switch.Parse(params)
    if type(params) ~= "string" then return nil end
    local pidS, seqS, dimS = string.match(params, "^(%d+)|(%d+)|(%d+)$")
    if pidS == nil then return nil end
    local pid = tonumber(pidS)
    local seq = tonumber(seqS)
    local dim = tonumber(dimS)
    if pid == nil or seq == nil or dim == nil then return nil end
    if pid < 1 or pid > PID_MAX then return nil end
    if seq < 1 or seq > 16000000 then return nil end
    if dim < 0 or dim > Dim.INDEX_MAX then return nil end
    return math.floor(pid), math.floor(seq), math.floor(dim)
end
-- 目标维度必须已在 data 里注册；主世界恒可用
local function DimExists(index)
    if index == Dim.OVERWORLD then return true end
    return Dim.DefByIndex(index) ~= nil
end
-- 共享落地：所有端同帧执行，只写 data（不碰本机控件）
function Switch.Apply(pid, seq, dim)
    if type(data) ~= "table" then return false end
    local seen, key = SeenOf(pid)
    if seen == nil then return false end
    local previous = tonumber(seen[key])
    if previous ~= nil and seq <= previous then return false end
    seen[key] = seq
-- 目标维度不存在：序号已消耗（防重试），但不改玩家记录
    if not DimExists(dim) then
        Switch.Log("dim switch rejected: pid=" .. key .. " dim=" .. tostring(dim)
            .. " (not registered)")
        return false
    end
    local store = data.mcfPlayers
    local rec = nil
    if type(store) == "table" and type(store.byId) == "table" then rec = store.byId[key] end
    if type(rec) ~= "table" then
        Switch.Log("dim switch skipped: pid=" .. key .. " (no record)")
        return false
    end
    local from = math.floor(tonumber(rec.worldIndex) or 0)
    if from == dim then return true end
-- 位置按维度分开存：切回来时玩家还在原来那一维的位置上
    local byDim = rec.posByDim
    if type(byDim) ~= "table" then
        byDim = {}
        rec.posByDim = byDim
    end
    if type(rec.x) == "number" and type(rec.y) == "number" then
        byDim[tostring(from)] = { x = rec.x, y = rec.y }
    end
    local target = byDim[tostring(dim)]
    if type(target) == "table" and type(target.x) == "number" and type(target.y) == "number" then
        rec.x = target.x
        rec.y = target.y
    end
    rec.worldIndex = dim
-- 通知人物模块：本机被操控人物要重锚到新维度
    if type(MCF_CallScript) == "function" then
        MCF_CallScript(MCF_Target("_mcf_players"), -1, "mcf_players_dim_apply", { pid, dim }, nil)
    end
    return true
end
-- 本机视图需要跟着切（只在物理帧里被消费）
-- 目标维度未注册时直接丢弃：不排 pending，也不产生任何视图副作用
function Switch.RequestView(dim)
    local value = math.floor(tonumber(dim) or 0)
    if value ~= 0 and Dim.DefByIndex(value) == nil then
        Switch.Log("dim view request dropped: " .. tostring(value) .. " (not registered)")
        return nil
    end
    Switch.pendingView = value
    return Switch.pendingView
end
-- 物理帧：执行待处理的本机视图切换
-- 顺序：换方块表 -> 清框架渲染 -> 让模块清镜像并重拉 -> 清各类缓存
function Switch.Frame()
    local dim = Switch.pendingView
    if dim == nil then return false end
    Switch.pendingView = nil
-- 待切维度可能在此期间被注销：丢弃请求，不碰视图
    if dim ~= 0 and Dim.DefByIndex(dim) == nil then
        Switch.Log("dim view switch dropped: " .. tostring(dim) .. " (not registered)")
        return false
    end
    local previous = Blocks.SetViewDim(dim)
    Dim.localIndex = dim
-- 换的是另一张方块表：revision 必须立刻变一次。
-- 人物碰撞缓存按 col:row 存、不带维度键，只认 revision；不在这里变，
-- 落地吸附会拿旧维度的地面高度，人被吸到门外的山坡/岩层里。
    Blocks.BumpRevision()
-- ★ 本机玩家的共同记录必须和视图同时切：动作闸门（actions_sync 的 dim_mismatch）
-- 比对的是 rec.worldIndex，而请求包的维度段取的是 Dim.LocalIndex()。
-- 正常情况下 Switch.Apply 已经在所有端写过 rec.worldIndex，这里再补一次，
-- 保证"视图维度和记录维度永远同源"，不会出现视图切了、记录没切
-- （表现就是切到下界后挖不动 / 放不下，日志 dim_mismatch）。
    do
        local selfPid = nil
        if type(mcf_dim_self_pid) == "function" then selfPid = mcf_dim_self_pid() end
        local landing = nil
        local root = (type(data) == "table") and data.mcfPlayers or nil
        if selfPid ~= nil and type(root) == "table" and type(root.byId) == "table" then
            local rec = root.byId[tostring(selfPid)]
            if type(rec) == "table" then
                rec.worldIndex = dim
-- 落地位置以该维度的存档点为准：事件阶段的重锚跑在旧视图上，
-- 人物落盘可能把那次瞬时吸附的结果写回记录，覆盖掉传送落点。
                local byDim = rec.posByDim
                local slot = (type(byDim) == "table") and byDim[tostring(dim)] or nil
                if type(slot) == "table"
                    and type(slot.x) == "number" and type(slot.y) == "number" then
                    rec.x, rec.y = slot.x, slot.y
                    landing = slot
                end
            end
        end
-- 视图切到新维度后再重锚一次：事件里的 dim_apply 跑在旧视图上，
-- 目标维度坐标会被旧维度的地形判定带偏（传送门落点尤其明显）。
-- 有该维度存档点时把坐标显式传过去：人物模块的预测记录可能还是旧维度坐标。
        if selfPid ~= nil and type(MCF_CallScript) == "function" then
            local args = { selfPid, dim }
            if landing ~= nil then
                args[3] = landing.x
                args[4] = landing.y
            end
            MCF_CallScript(MCF_Target("_mcf_players"), -1,
                "mcf_players_dim_apply", args, nil)
        end
    end
-- 同维度重复请求：只 bump 版本触发一次重画，不做清理
    Blocks.BumpRevision()
    if previous == dim then return false end
-- ★ 增量日志随视图一起作废（真正的跨维度切换才走到这里）：渲染模块会把
-- 镜像清掉按新维度重拉，旧日志的增量对新镜像是"陈旧回放"，会把已拆除的
-- 传送门填充块、放后又挖的方块重放成幽灵方块（有贴图无碰撞、过一会才被
-- 自愈清掉）。清空 + 纪元推进后，渲染模块旧游标失效、重放拿到空集。
    if type(Blocks.ResetIncrementalLogs) == "function" then
        MCF_Invoke(Blocks.ResetIncrementalLogs)
    end
-- 清控件排到框架自己的渲染帧做：这个函数跑在物理帧里，直接删控件有一定
-- 概率让删除指令丢失（画面上残留上一维度的方块贴图）。
    if Blocks.Render ~= nil and type(Blocks.Render.Clear) == "function" then
        if type(Blocks.Render.RequestClear) == "function" then
            MCF_Invoke(Blocks.Render.RequestClear)
        else
            MCF_Invoke(Blocks.Render.Clear)
        end
    end
    if Blocks.Mask ~= nil and type(Blocks.Mask.Reset) == "function" then
        MCF_Invoke(Blocks.Mask.Reset)
    end
    if Blocks.Mining ~= nil and type(Blocks.Mining.Reset) == "function" then
        MCF_Invoke(Blocks.Mining.Reset)
    end
-- ★ 只清**离开的那个维度**的预测：其它维度的在途预测不该被别的维度切换殃及
    if type(Blocks.ClearPredicted) == "function" then
        local leave = Blocks.PredictTable(previous)
        for k in pairs(leave) do leave[k] = nil end
    else
        Blocks.Predicted = {}
    end
-- 模块侧镜像：让它清空并按新维度重拉
    if type(MCF_CallScript) == "function" then
        MCF_CallScript(MCF_Target("_mcf_world"), -1, "mcf_blocks_dim_switch", { dim }, nil)
    end
-- 生物：视图切换不需要额外补算 —— 所有端的物理帧本来就按记录自己的维度推进，
-- 切回来时坐标已经是那一维的正确值（见 scripts/mobs/mobs.lua 的 StepPhysics）
    Switch.Log("dimension view switched: " .. tostring(previous) .. " -> " .. tostring(dim))
    return true
end
