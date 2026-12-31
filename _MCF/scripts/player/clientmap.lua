-- player/clientmap.lua —— 客户端槽位到稳定 ClientId 的映射
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local M = {}
P.ClientMap = M
M.byOwner = {}  -- 槽位 -> ClientId 的当前绑定
M.hint = {}  -- 事件确认的槽位 -> ClientId 候选
M.slotTeam = {}  -- 上次刷新时各槽位的队伍号
M.pendingJoin = {}  -- 尚未确认槽位的加入事件
M.dirty = true  -- 是否需要重读客户端表
M.revision = 0  -- 映射版本号，每次绑定变化自增
M.maxSlot = 15  -- 引擎客户端槽位上限（0 基）
-- 容错调用引擎接口：优先使用主框架的 MCF_Invoke
local function Invoke(fn, ...)
    if type(fn) ~= "function" then return false, nil end
    if type(MCF_Invoke) == "function" then return MCF_Invoke(fn, ...) end
    return pcall(fn, ...)
end
-- 规范化非负整数，非法输入返回 nil
local function SlotNumber(value)
    local n = tonumber(value)
    if n == nil or n ~= n then return nil end
    n = math.floor(n)
    if n < 0 then return nil end
    return n
end
-- 读取 GetClientTable 快照
local function ReadClientTable()
    local ok, tbl = Invoke(GetClientTable)
    if ok and type(tbl) == "table" then return tbl end
    return nil
end
-- 读取指定槽位当前队伍号；接口不可用或出错返回 nil
local function ReadSlotTeam(owner)
    local ok, value = Invoke(GetClientTeamId, owner)
    if not ok then return nil end
    local n = tonumber(value)
    if n == nil or n ~= n then return nil end
    return math.floor(n)
end
-- 列表是否包含指定 ClientId
local function Contains(list, cid)
    if type(list) ~= "table" then return false end
    for i = 1, #list do
        if list[i] == cid then return true end
    end
    return false
end
-- 读取客户端表并按队伍汇总候选 ClientId，同时收集显式槽位字段
local function ReadClients()
    local tbl = ReadClientTable()
    local entries, teams, explicit = {}, {}, {}
    if tbl == nil then return entries, teams, explicit end
    for key, value in pairs(tbl) do
        local cid = tonumber(key)
        if cid ~= nil and cid == math.floor(cid) and cid > 0 and type(value) == "table" then
            cid = math.floor(cid)
            local team = tonumber(value.teamId)
            if team == nil or team ~= team then team = nil else team = math.floor(team) end
            entries[cid] = { teamId = team }
            if team ~= nil then
                local list = teams[team]
                if list == nil then list = {}; teams[team] = list end
                list[#list + 1] = cid
            end
            local slotValue = value.clientIndex
            if slotValue == nil then slotValue = value.index end
            if slotValue == nil then slotValue = value.slot end
            if slotValue == nil then slotValue = value.localIndex end
            local slot = SlotNumber(slotValue)
            if slot ~= nil and slot <= M.maxSlot then explicit[slot] = cid end
        end
    end
    return entries, teams, explicit
end
-- 读取全部槽位的当前队伍快照
local function SnapshotSlots()
    local out = {}
    for owner = 0, M.maxSlot do
        local team = ReadSlotTeam(owner)
        if team ~= nil then out[owner] = team end
    end
    return out
end
-- 比较两张槽位绑定表是否有变化
local function MapChanged(oldMap, newMap)
    for owner, cid in pairs(newMap) do
        if oldMap[owner] ~= cid then return true end
    end
    for owner in pairs(oldMap) do
        if newMap[owner] == nil then return true end
    end
    return false
end
-- 把已到期的加入事件按槽位队伍变化落到 hint
local function ApplyPendingJoins(oldSlots, newSlots, entries)
    if #M.pendingJoin == 0 then return end
    local remain = {}
    for i = 1, #M.pendingJoin do
        local item = M.pendingJoin[i]
        local team = item.teamId
        if (team == nil or team <= 0) and entries[item.clientId] ~= nil then
            team = entries[item.clientId].teamId
        end
        if team ~= nil and team > 0 then
            local hit, count = nil, 0
            for owner = 0, M.maxSlot do
                if newSlots[owner] == team and oldSlots[owner] ~= team then
                    count = count + 1
                    hit = owner
                end
            end
            if count == 1 then
                M.hint[hit] = item.clientId
            elseif count == 0 then
                remain[#remain + 1] = item
            end
        else
            remain[#remain + 1] = item
        end
    end
    M.pendingJoin = remain
end
-- 重新读取客户端表并重建 槽位 -> ClientId 映射；返回映射是否变化
function M.Refresh()
    local entries, teams, explicit = ReadClients()
    local oldSlots = M.slotTeam
    local newSlots = SnapshotSlots()
    ApplyPendingJoins(oldSlots, newSlots, entries)
    local nextMap = {}
    local claimed = {}
    for owner, cid in pairs(explicit) do
        local entry = entries[cid]
        local team = newSlots[owner]
        if entry ~= nil and (team == nil or (team > 0 and entry.teamId == team)) then
            nextMap[owner] = cid
            claimed[cid] = true
        end
    end
    for owner = 0, M.maxSlot do
        if nextMap[owner] == nil then
            local team = newSlots[owner]
            if team ~= nil and team > 0 then
                local list = teams[team]
                if type(list) == "table" and #list > 0 then
                    local chosen = nil
                    if #list == 1 then
                        chosen = list[1]
                    else
                        local prev = M.byOwner[owner]
                        if prev ~= nil and Contains(list, prev) and claimed[prev] ~= true then
                            chosen = prev
                        end
                        if chosen == nil then
                            local hint = M.hint[owner]
                            if hint ~= nil and Contains(list, hint) and claimed[hint] ~= true then
                                chosen = hint
                            end
                        end
                    end
                    if chosen ~= nil and claimed[chosen] ~= true then
                        nextMap[owner] = chosen
                        claimed[chosen] = true
                    end
                end
            end
        end
    end
    -- 兼容没有 GetClientTeamId 的旧环境：表键恰好等于槽位+1 时直接采用
    if type(GetClientTeamId) ~= "function" then
        for owner = 0, M.maxSlot do
            if nextMap[owner] == nil and entries[owner + 1] ~= nil and claimed[owner + 1] ~= true then
                nextMap[owner] = owner + 1
                claimed[owner + 1] = true
            end
        end
    end
    -- 清掉已失效的 hint：槽位当前队伍必须仍对应该 ClientId
    for owner, cid in pairs(M.hint) do
        local team = newSlots[owner]
        if team == nil or not Contains(teams[team], cid) then M.hint[owner] = nil end
    end
    local mapChanged = MapChanged(M.byOwner, nextMap)
    if mapChanged then M.revision = (M.revision or 0) + 1 end
    local changed = mapChanged or M.dirty == true
    M.byOwner = nextMap
    M.slotTeam = newSlots
    M.dirty = false
    return changed
end
-- 解析槽位对应的稳定 ClientId；force=true 时先刷新客户端表
function M.Resolve(owner, force)
    local slot = SlotNumber(owner)
    if slot == nil or slot > M.maxSlot then return nil end
    if force == true or M.dirty == true then M.Refresh() end
    return M.byOwner[slot]
end
-- 客户端加入事件：记录待确认加入，等槽位快照出现新占用后再绑定
function M.OnJoined(clientId, details)
    local cid = SlotNumber(clientId)
    if cid == nil or cid <= 0 then return end
    local team = nil
    if type(details) == "table" then
        team = tonumber(details.teamId)
        if team ~= nil and team == math.floor(team) then team = math.floor(team) else team = nil end
    end
    if team == nil then
        local tbl = ReadClientTable()
        local entry = type(tbl) == "table" and tbl[cid] or nil
        if type(entry) == "table" then
            local n = tonumber(entry.teamId)
            if n ~= nil and n == math.floor(n) then team = math.floor(n) end
        end
    end
    M.pendingJoin[#M.pendingJoin + 1] = { clientId = cid, teamId = team }
    M.dirty = true
end
-- 客户端离开事件：清掉相关绑定与待确认记录
function M.OnLeft(clientId)
    local cid = SlotNumber(clientId)
    if cid == nil or cid <= 0 then return end
    for owner, bound in pairs(M.byOwner) do
        if bound == cid then M.byOwner[owner] = nil end
    end
    for owner, hint in pairs(M.hint) do
        if hint == cid then M.hint[owner] = nil end
    end
    local remain = {}
    for i = 1, #M.pendingJoin do
        local item = M.pendingJoin[i]
        if item.clientId ~= cid then remain[#remain + 1] = item end
    end
    M.pendingJoin = remain
    M.dirty = true
end
-- 客户端换队事件：保留原槽位绑定作为下一次校验的 hint
function M.OnChangedTeam(clientId, teamIdFrom, teamIdTo)
    local cid = SlotNumber(clientId)
    if cid == nil or cid <= 0 then return end
    for owner, bound in pairs(M.byOwner) do
        if bound == cid then M.hint[owner] = cid end
    end
    local targetTeam = tonumber(teamIdTo)
    if targetTeam ~= nil and targetTeam == math.floor(targetTeam) and targetTeam > 0 then
        local current = SnapshotSlots()
        local hit, count = nil, 0
        for owner = 0, M.maxSlot do
            if current[owner] == targetTeam and M.slotTeam[owner] ~= targetTeam then
                count = count + 1
                hit = owner
            end
        end
        if count == 1 then M.hint[hit] = cid end
    end
    M.dirty = true
end
