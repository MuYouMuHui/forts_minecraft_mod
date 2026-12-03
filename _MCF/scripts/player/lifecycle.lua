-- 人物共同身份、连接状态与花名册；仅由物理帧初始化和推进。
MCFPlayers = MCFPlayers or {}  -- 兜底：本文件先于 state 模块装载时也能自建
local LCM = {} -- 当前生命周期模块（本次装载新建，接口在文件末尾发布）
local P = MCFPlayers -- 玩家记录接口
local A = MCFActors -- 本机表现接口（可能晚于本文件装载，见下方条件注册）
if type(Log) == "function" then
    pcall(Log, "[MCF][DIAG] lifecycle load sid=" .. tostring(type(MCF_SID) == "table" and MCF_SID.ModPath or MCF_SID)
        .. " lifecycle=" .. tostring(type(MCFPlayers.Lifecycle)) .. " actors=" .. tostring(type(MCFActors)))
end
function LCM.Playable(team) -- 引擎可参与对战的队伍，观察者只认 TEAM_OBS
    team = tonumber(team)
    if team == nil or team == TEAM_OBS or team <= 0 then return false end
    local side = team % (tonumber(MAX_SIDES) or 100) -- 队伍所属阵营
    return side == 1 or side == 2
end
-- 一旦在装载期抛错，整份文件后面的 LCM.Step 就不会被定义，物理帧会每帧报
-- "attempt to call field 'Step' (a nil value)"。宁可少两个表现接口，也不能缺 Step。
if type(A) ~= "table" then
    if type(Log) == "function" then pcall(Log, "[MCF][WARN] lifecycle: MCFActors 未装载，跳过本机表现接口") end
else
function A.IsObserver() -- 仅决定本机表现和输入，不修改共同记录
    return A.LocalTeamId() == TEAM_OBS
end
function A.RefreshObserverState() -- 玩家转旁观时立即解绑旧身体和持续输入
    if not A.IsObserver() then return false end
    local state = A.State -- 本机控制状态
    if state then
        state.controlled = nil
        state.localPlayerId = nil
        state.pendingDrops = {}
        state.pendingWorkbench = nil
        state.pendingXpGrant = nil
        state.pendingSkin = nil
        state.ctrlDown = false
        state.shiftDown = false
    end
    if A.Control and type(A.Control.Clear) == "function" then A.Control.Clear() end
    return true
end
end -- if type(A) == "table"
function LCM.Connected(rec) -- 姿态和身份事件采用同一共同成员表，不以迟到包恢复在线
    if not rec or rec.retired == true then return false end
    if type(GetClientTeamId) ~= "function" then return rec.online ~= false end
    local owner = math.floor((tonumber(rec.id) or 0) / 10000) -- 稳定编号中的成员槽号
    return LCM.Playable(GetClientTeamId(owner))
end
function LCM.Current(rec) -- 是否属于当前世界，旧档缺少序号时兼容恢复
    local serial = P.WorldSerial and tonumber(P.WorldSerial()) or 0 -- 当前世界序号
    local saved = tonumber(rec.spawnedSerial) -- 人物出生世界
    return saved == nil or serial == nil or serial <= 0 or saved == serial
end
function LCM.Primary(owner) -- 查询已确认的客户端唯一真人编号
    local shared = data.mcfPlayers -- 已在物理帧初始化的共同集合
    return shared and shared.primaryByOwner and shared.primaryByOwner[tostring(owner)] or nil
end
function LCM.Step(frame) -- 按同一客户端成员表维护共同在线状态和唯一身份
    local shared = data.mcfPlayers -- 共同玩家记录
    if not shared then return end
    shared.primaryByOwner = shared.primaryByOwner or {}
    local records = {} -- 确定性遍历的真人记录
    for key, rec in pairs(shared.byId) do
        if type(rec) == "table" and rec.isTestDummy ~= true then
            rec.id = tonumber(rec.id) or tonumber(key)
            if rec.id then records[#records + 1] = rec end
        end
    end
    table.sort(records, function(a, b) -- 老档选择最近活动记录，同帧保留最早的稳定号
        local au, bu = tonumber(a.updated) or 0, tonumber(b.updated) or 0 -- 活动帧
        if au ~= bu then return au > bu end
        return a.id < b.id
    end)
    for i = 1, #records do
        local rec = records[i] -- 当前真人记录
        local owner = math.floor(rec.id / 10000) -- 编号中不可变的原客户端槽号
        rec.owner = owner
        -- 旧存档未写队伍时，先用共同成员表补全，不能永久退休尚可恢复的人物。
        if (rec.teamId == nil or rec.teamId == 0) and type(GetClientTeamId) == "function" then
            local team = tonumber(GetClientTeamId(owner)) -- 可验证的当前队伍
            if LCM.Playable(team) then rec.teamId = team end
        end
        local key = tostring(owner) -- 主记录索引
        local selected = shared.primaryByOwner[key] -- 已确认的原人物
        local primary = selected and shared.byId[tostring(selected)] -- 原人物记录
        if primary and (primary.retired == true or not LCM.Current(primary) or not LCM.Playable(primary.teamId)) then
            shared.primaryByOwner[key] = nil
            selected = nil
        end
        if selected == nil and rec.retired ~= true and LCM.Current(rec) and LCM.Playable(rec.teamId) then
            shared.primaryByOwner[key] = rec.id
            selected = rec.id
        end
        local missingTeam = rec.teamId == nil or rec.teamId == 0 -- 离线旧档暂时无法核实身份
        if rec.retired == true or (selected ~= nil and selected ~= rec.id) or not LCM.Current(rec)
            or (not missingTeam and not LCM.Playable(rec.teamId)) then
            rec.retired = true
            rec.online = false
            rec.parked = false
        elseif missingTeam then
            -- 等共同成员表补齐队伍；没有证据时不能永久退休原人物。
            rec.online = false
            rec.parked = true
        elseif type(GetClientTeamId) == "function" then
            local team = tonumber(GetClientTeamId(owner)) -- 同帧客户端成员状态，非视觉秒数
            local online = LCM.Playable(team) -- 成员重分队时保持同一个人物身份
            if online then rec.teamId = team end
            if rec.online ~= online then rec.online = online end
            rec.parked = not online
        end
    end
end
-- 花名册只读 canonical；预测副本、假人和历史记录不能决定胜负。
local OriginalRoster = P.__mcfRosterBase or P.Roster -- 原有公开花名册格式
P.__mcfRosterBase = OriginalRoster
function P.Roster()
    local list = OriginalRoster() -- 共同记录的只读投影
    local out = {} -- 本局有效真人花名册
    local shared = type(data) == "table" and data.mcfPlayers -- 共同身份集合
    for i = 1, #list do
        local entry = list[i] -- 已规整的花名册项
        local rec = shared and shared.byId[tostring(entry.playerId)] -- 原始共同记录
        if rec and rec.retired ~= true and rec.isTestDummy ~= true and LCM.Current(rec) and LCM.Playable(rec.teamId)
            and (LCM.Primary(math.floor(entry.playerId / 10000)) == nil or LCM.Primary(math.floor(entry.playerId / 10000)) == entry.playerId) then
            out[#out + 1] = entry
        end
    end
    return out
end
local EnsureRemoteRecord = P.__mcfEnsureRemoteBase or P.EnsureRemoteRecord -- 原共同登记入口
P.__mcfEnsureRemoteBase = EnsureRemoteRecord
function P.EnsureRemoteRecord(id, absTeamId, x, y, teamId, skin) -- 拒绝观察者和已退役身份的迟到广播
    if not LCM.Playable(teamId) then return nil end
    local pid = tonumber(id) -- 广播声明的稳定人物编号
    if not pid then return nil end
    local selected = LCM.Primary(math.floor(pid / 10000)) -- 已存在的本局真人
    local rec = data.mcfPlayers and data.mcfPlayers.byId[tostring(pid)] -- 已有共同记录
    if (selected and selected ~= pid) or (rec and rec.retired == true) then return nil end
    local result = EnsureRemoteRecord(id, absTeamId, x, y, teamId, skin) -- 原身份登记结果（skin 原样下传）
    if result then
        result.online = LCM.Connected(result)
        result.parked = not result.online
    end
    return result
end
-- 主记录的退休由共同 Step 决定，旧恢复端的退休广播不得撤销当前身份。
function MCF_PlayerRetire(params)
    return false
end
-- 统一发布：只有走到这里才算装载成功
MCFPlayers.Lifecycle = LCM
MCFLifecycle = LCM
LCM.ready = true
if type(Log) == "function" then
    pcall(Log, "[MCF][DIAG] lifecycle ready playable=" .. tostring(type(LCM.Playable))
        .. " connected=" .. tostring(type(LCM.Connected)) .. " current=" .. tostring(type(LCM.Current))
        .. " primary=" .. tostring(type(LCM.Primary)) .. " step=" .. tostring(type(LCM.Step)))
end
