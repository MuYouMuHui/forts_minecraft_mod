-- dim/init.lua —— 其他维度地形的按需初始化：会话状态 + 完成后传送
-- 共享部分（data.mcfDimInit）在广播处理器里由所有端同帧写入；
-- 地形推进只在本机物理帧里做，事件回调里不动方块。
Dim.Init = {}
local I = Dim.Init
-- 会话超时（物理帧）：方块注册迟迟不就绪时兜底收尾
I.TIMEOUT_FRAMES = 3000
-- 本机日志（正文英文，避免窄接口写中文）
local function Log(text)
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "[MCF.DimInit] " .. tostring(text))
    end
end
-- 共同帧号：会话超时都按它算，不用本机时间
local function FrameNow()
    if type(data) == "table" then
        return math.floor(tonumber(data.mcfFrame) or 0)
    end
    return 0
end
-- 主世界是否已经铺完：维度的方块要等注册完成，矿也要先撒完
local function WorldReady()
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table"
        or type(Grid.Grid.IsReady) ~= "function" or not Grid.Grid.IsReady() then
        return false
    end
    if type(Terrain) ~= "table" or type(Terrain.Sample) ~= "table"
        or Terrain.Sample.done ~= true then
        return false
    end
    if type(Ore) ~= "table" or type(Ore.Generate) ~= "table"
        or Ore.Generate.done ~= true then
        return false
    end
    return true
end
-- 会话根：create = true 时懒建；字段缺失按"没有会话"补齐
local function Root(create)
    if type(data) ~= "table" then return nil end
    local root = data.mcfDimInit
    if type(root) ~= "table" then
        if create ~= true then return nil end
        root = { dim = 0, startFrame = 0, pid = 0, seq = 0 }
        data.mcfDimInit = root
    end
    if tonumber(root.dim) == nil then root.dim = 0 end
    if tonumber(root.startFrame) == nil then root.startFrame = 0 end
    if tonumber(root.pid) == nil then root.pid = 0 end
    if tonumber(root.seq) == nil then root.seq = 0 end
    return root
end
-- 取当前会话（没有会话时返回 nil）
function I.Session()
    local root = Root(false)
    if root == nil then return nil end
    if math.floor(tonumber(root.dim) or 0) <= 0 then return nil end
    return root
end
-- 正在初始化的维度索引：0 = 空闲
function I.ActiveDim()
    local root = I.Session()
    if root == nil then return 0 end
    return math.floor(tonumber(root.dim) or 0)
end
-- 是否正在初始化
function I.Busy()
    return I.ActiveDim() > 0
end
-- 本机玩家 pid：优先用维度接口里的实现，缺失时不猜
local function SelfPid()
    if type(mcf_dim_self_pid) ~= "function" then return nil end
    local ok, pid = MCF_Invoke(mcf_dim_self_pid)
    if not ok then return nil end
    local value = tonumber(pid)
    if value == nil then return nil end
    return math.floor(value)
end
-- 某维度的生成进度：返回百分比 / 已铺列数 / 总列数
function I.ProgressOf(dim)
    local index = math.floor(tonumber(dim) or 0)
    local total = 0
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        total = math.floor(tonumber(Grid.Grid.columns) or 0)
    end
    local cursor = 0
    if Dim.Gen ~= nil and type(Dim.Gen.StateOf) == "function" then
        local ok, slot = MCF_Invoke(Dim.Gen.StateOf, index)
        if ok and type(slot) == "table" then
            cursor = math.floor(tonumber(slot.cursor) or 0)
        end
    end
    if total <= 0 then return 0, cursor, 0 end
    local percent = math.floor(cursor * 100 / total)
    if percent < 0 then percent = 0 end
    if percent > 100 then percent = 100 end
    return percent, cursor, total
end
-- 开始一次传送门初始化：写共同待办，地形留到物理帧再推
function I.Portal(pid, seq, dim, recordKey)
    local target = math.floor(tonumber(dim) or 0)
    if target <= 0 then return false, "bad_dim" end
    if Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(target) then
        return false, "dim_disabled"
    end
    if type(recordKey) ~= "string" or recordKey == "" then return false, "bad_key" end
    if I.Busy() then return false, "busy" end
    local root = Root(true)
    if root == nil then return false, "no_data" end
    root.dim = target
    root.startFrame = FrameNow()
    root.pid = math.floor(tonumber(pid) or 0)
    root.seq = math.floor(tonumber(seq) or 0)
    root.portal = {
        pid = root.pid, seq = root.seq, dim = target, recordKey = recordKey,
    }
    root.switch = nil
    Log("portal init start dim=" .. tostring(target) .. " pid=" .. tostring(root.pid))
    return true
end
-- 开始一次快捷键切维度的初始化
function I.Switch(pid, seq, dim)
    local target = math.floor(tonumber(dim) or 0)
    if target <= 0 then return false, "bad_dim" end
    if Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(target) then
        return false, "dim_disabled"
    end
    if I.Busy() then return false, "busy" end
    local root = Root(true)
    if root == nil then return false, "no_data" end
    root.dim = target
    root.startFrame = FrameNow()
    root.pid = math.floor(tonumber(pid) or 0)
    root.seq = math.floor(tonumber(seq) or 0)
    root.switch = { pid = root.pid, seq = root.seq, dim = target }
    root.portal = nil
    Log("switch init start dim=" .. tostring(target) .. " pid=" .. tostring(root.pid))
    return true
end
-- 初始化完成：先清会话再执行待办传送，顺序不能反
function I.Finish(dim)
    local root = Root(false)
    if root == nil then return false end
    local portal = root.portal
    local swap = root.switch
    local target = math.floor(tonumber(dim) or tonumber(root.dim) or 0)
    root.dim = 0
    root.startFrame = 0
    root.pid = 0
    root.seq = 0
    root.portal = nil
    root.switch = nil
    local selfPid = SelfPid()
    if type(portal) == "table" then
        if Blueprint ~= nil and type(Blueprint.PortalFinish) == "function" then
            local okP, applied = MCF_Invoke(Blueprint.PortalFinish, target, portal)
            if okP and applied == true and selfPid ~= nil
                and selfPid == math.floor(tonumber(portal.pid) or 0)
                and Dim.Switch ~= nil and type(Dim.Switch.RequestView) == "function" then
                Dim.Switch.RequestView(target)
            end
        end
    elseif type(swap) == "table" then
        local pid = math.floor(tonumber(swap.pid) or 0)
        local seq = math.floor(tonumber(swap.seq) or 0)
        if pid > 0 and Dim.Switch ~= nil and type(Dim.Switch.Apply) == "function" then
            local okA, applied = MCF_Invoke(Dim.Switch.Apply, pid, seq, target)
            if okA and applied == true and selfPid ~= nil and selfPid == pid
                and type(Dim.Switch.RequestView) == "function" then
                Dim.Switch.RequestView(target)
            end
        end
    end
    Log("init done dim=" .. tostring(target))
    return true
end
-- 中途收尾：清会话与待办
function I.Abort(reason)
    local root = Root(false)
    if root ~= nil then
        root.dim = 0
        root.startFrame = 0
        root.pid = 0
        root.seq = 0
        root.portal = nil
        root.switch = nil
    end
    Log("init aborted: " .. tostring(reason))
    return true
end
-- 物理帧：推进当前会话的维度地形，完成后执行传送
function I.Frame(frame)
    local f = math.floor(tonumber(frame) or 0)
    local root = I.Session()
    if root == nil then return false end
    local dim = math.floor(tonumber(root.dim) or 0)
    if dim <= 0 then return false end
-- 会话期间规则变化（切到饥饿 / 起床战争）：立刻收尾，不生成任何地形
    if Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(dim) then
        return I.Abort("dim_disabled")
    end
    local start = math.floor(tonumber(root.startFrame) or f)
    if start > 0 and f - start > I.TIMEOUT_FRAMES then
        return I.Abort("timeout")
    end
-- 主世界地形与矿没铺完时先不推地形
    if not WorldReady() then return false end
-- 地形推进的唯一入口：只推本次会话的维度
    local ready = true
    if Dim.Gen ~= nil and type(Dim.Gen.Ready) == "function" then
        local okReady, value = MCF_Invoke(Dim.Gen.Ready, dim)
        ready = okReady and value == true
    end
    if ready and Dim.Gen ~= nil and type(Dim.Gen.Step) == "function" then
        MCF_Invoke(Dim.Gen.Step, dim)
    end
    local done = false
    if Dim.Gen ~= nil and type(Dim.Gen.Done) == "function" then
        local okDone, value = MCF_Invoke(Dim.Gen.Done, dim)
        done = okDone and value == true
    end
    if done then return I.Finish(dim) end
    return false
end
-- 换局：清掉会话（共同 data 正常由引擎按局清理，这里再兜一次）
function I.Reset()
    if type(data) == "table" then data.mcfDimInit = nil end
    return true
end
return I
