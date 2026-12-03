-- modules/players/events.lua
-- （从 modules/players/script.lua 拆出；内容原样搬移，只是分文件存放）
-- 跨端事件接收端（全局函数）：
-- MCF_PlayerInventorySet / MCF_PlayerArmorSet / MCF_PlayerCraftSet /
-- MCF_PlayerBenchSet / MCF_PlayerSpawn / MCF_PlayerAnnounce / MCF_PlayerDrop /
-- MCF_PlayerPose / MCF_PlayerGone / MCF_PlayerRetire / MCF_PlayerPark /
-- MCF_PlayerDropCount / MCF_PlayerPickup / mcf_players_can_place /
-- mcf_players_on_placed
local I = MCFPlayers.Internal
local Actors, State, Emit = I.Actors, I.State, I.Emit
-- 能不能放这种方块：必须真的有这个物品，且数量 > 0
function mcf_players_can_place(item)
    if type(item) ~= "string" or item == "" then return false end
    local actor = State.controlled
    if not Actors.IsAlive(actor) then return false end
    local slot = Actors.SelectedBagSlot(actor)
    if slot == nil then return false end
    local entry = MCFPlayers.Slot(actor, slot)
    if type(entry) ~= "table" then return false end
    if entry.item ~= item then return false end
    return (tonumber(entry.count) or 0) > 0
end
-- 放置成功：扣掉一个，并广播给所有端
function mcf_players_on_placed(item, col, row)
    if type(item) ~= "string" or item == "" then return false end
    local actor = State.controlled
    if not Actors.IsAlive(actor) then return false end
    local slot = Actors.SelectedBagSlot(actor)
    if slot == nil then return false end
    local entry = MCFPlayers.Slot(actor, slot)
    if type(entry) ~= "table" or entry.item ~= item then return false end
    local left = (tonumber(entry.count) or 0) - 1
    if left > 0 then
        MCFPlayers.SetSlot(actor, slot, item, left)
    else
        MCFPlayers.SetSlot(actor, slot, "", 0)
    end
    Actors.BroadcastSlot(actor.playerId or actor.id, slot)
-- 快捷栏/背包立刻刷新显示
    if MCFPlayers.UI ~= nil then
        if type(MCFPlayers.UI.Hotbar) == "table"
            and type(MCFPlayers.UI.Hotbar.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Hotbar.Refresh, actor, true)
        end
        if type(MCFPlayers.UI.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Refresh, actor)
        end
    end
    return true
end
function MCF_PlayerInventorySet(params)
    if type(params) ~= "string" then return end
    local pid, slot, item, count, durText = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if durText == nil then
-- 旧格式（4 段，无耐久段）：按不带耐久处理（SetSlot 惰性回满）
        pid, slot, item, count = params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        durText = ""
    end
    pid = tonumber(pid)
    slot = tonumber(slot)
    count = tonumber(count)
    if pid == nil or slot == nil or count == nil then return end
    if MCFPlayers == nil or MCFPlayers.SetSlot == nil then return end
-- 需求 2026-11-22：第 5 段 = 当前耐久（空串 = 不带，惰性回满；数字 = 指定耐久）
    local dur = tonumber(durText)
    if dur ~= nil then dur = math.floor(dur) end
-- ★ 广播只做兜底：本端这一格已经有物品时一律不动（原子事务结果优先）。
--   只在"格子是空的、广播说有物品"时补 —— 这正是其他端漏包后显示不全的场景。
    if type(MCFPlayers.Slot) == "function" then
        local okCur, cur = MCF_Invoke(MCFPlayers.Slot, pid, slot)
        if okCur and type(cur) == "table" and tostring(cur.item or "") ~= "" then return end
    end
    MCF_Invoke(MCFPlayers.SetSlot, pid, slot, item, count, dur)
-- 本机正开着这个玩家的背包：立刻刷格子（本地光标不同步，由本机自己维护）。
    if MCFPlayers.UI ~= nil and MCFPlayers.UI.Refresh ~= nil then
        for i = 1, #State.actors do
            local actor = State.actors[i]
            if (actor.playerId or actor.id) == pid then
                MCF_Invoke(MCFPlayers.UI.Refresh, actor)
                break
            end
        end
    end
end
-- 护具槽同步：params = "playerId|slot|item"（item 为空 = 脱下）
-- 和背包格子一样是幂等覆盖；本机正开着这个玩家的背包时立刻刷新护具格。
function MCF_PlayerArmorSet(params)
    if type(params) ~= "string" then return end
    local pid, slot, item = params:match("^([^|]*)|([^|]*)|([^|]*)$")
    pid = tonumber(pid)
    if pid == nil or type(slot) ~= "string" or slot == "" then return end
    if MCFPlayers == nil or MCFPlayers.SetWorn == nil then return end
    if type(item) == "string" and item == "" then item = nil end
-- ★ 广播只做兜底：这一格已经有护具时不覆盖（事务结果优先），只在空槽时补。
--   穿上 / 脱下时发送端会立刻广播一次，其他端凭这条把"显示未穿戴"纠正回来。
    if type(MCFPlayers.WornSlot) == "function" then
        local okCur, cur = MCF_Invoke(MCFPlayers.WornSlot, pid, slot)
        if okCur and type(cur) == "string" and cur ~= "" then
            if cur ~= item then return end
        end
    end
    MCF_Invoke(MCFPlayers.SetWorn, pid, slot, item)
    if MCFPlayers.UI ~= nil and MCFPlayers.UI.Refresh ~= nil then
        for i = 1, #State.actors do
            local actor = State.actors[i]
            if (actor.playerId or actor.id) == pid then
                MCF_Invoke(MCFPlayers.UI.Refresh, actor)
                break
            end
        end
    end
end
-- 2x2 合成格同步：params = "playerId|index|item|count"
-- 和背包格子一样是幂等覆盖；本机正开着这个玩家的背包时立刻刷新。
function MCF_PlayerCraftSet(params)
    if type(params) ~= "string" then return end
    local pid, index, item, count = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    pid = tonumber(pid)
    index = tonumber(index)
    count = tonumber(count)
    if pid == nil or index == nil or count == nil then return end
    if MCFPlayers == nil or MCFPlayers.SetCraftSlot == nil then return end
    MCF_Invoke(MCFPlayers.SetCraftSlot, pid, index, item, count)
    if MCFPlayers.UI ~= nil and MCFPlayers.UI.Refresh ~= nil then
        for i = 1, #State.actors do
            local actor = State.actors[i]
            if (actor.playerId or actor.id) == pid then
                MCF_Invoke(MCFPlayers.UI.SyncCraftCells, actor)
                MCF_Invoke(MCFPlayers.UI.Refresh, actor)
                break
            end
        end
    end
end
-- 工作台 3x3 格同步：params = "playerId|index|item|count"
function MCF_PlayerBenchSet(params)
    if type(params) ~= "string" then return end
    local pid, index, item, count = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    pid = tonumber(pid)
    index = tonumber(index)
    count = tonumber(count)
    if pid == nil or index == nil or count == nil then return end
    if MCFPlayers == nil or MCFPlayers.SetBenchSlot == nil then return end
    MCF_Invoke(MCFPlayers.SetBenchSlot, pid, index, item, count)
-- 本机正开着这个玩家的工作台：同步缓存 + 刷新
    local wb = MCFPlayers.Workbench
    if wb ~= nil and wb.visible and wb.playerKey == pid then
        for i = 1, #State.actors do
            local actor = State.actors[i]
            if (actor.playerId or actor.id) == pid then
                MCF_Invoke(wb.SyncCells, actor)
                MCF_Invoke(wb.Refresh)
                break
            end
        end
    end
end
-- 生成广播：所有端都会收到，但**只有发起端自己创建这个人物**。
function MCF_PlayerSpawn(params)
    if type(params) ~= "string" then return end
-- 新 payload（7 段）：x|y|teamId|clientIndex|absTeamId|playerId|skin
    local xs, ys, team, client, absS, pidS, skinS =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if xs == nil then
-- 兼容旧 payload：6 段（没有皮肤）
        xs, ys, team, client, absS, pidS =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        skinS = nil
    end
    if xs == nil then
-- 兼容旧 payload：4 段 / 3 段（没有身份号）
        xs, ys, team, client =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        absS, pidS, skinS = nil, nil, nil
    end
    if xs == nil then
        xs, ys, team = params:match("^([^|]*)|([^|]*)|([^|]*)$")
        client = nil
        absS, pidS, skinS = nil, nil, nil
    end
    local x, y = tonumber(xs), tonumber(ys)
    if x == nil or y == nil then return end
    local teamId = tonumber(team)
    local spawnClient = tonumber(client)
    local myClient = Actors.LocalClientIndex()
    local myTeam = Actors.LocalTeamId()
    local absTeamId = tonumber(absS)
    local pid = tonumber(pidS)
-- 皮肤：只认登记过的模型 id；旧格式（没有皮肤段）保持 nil，不覆盖已有记录
    local skin = nil
    if type(skinS) == "string" and skinS ~= ""
        and Actors.Skin ~= nil and type(Actors.Skin.Get) == "function"
        and Actors.Skin.Get(skinS) ~= nil then
        skin = skinS
    end
-- 旧格式 / 单机回环没有身份号：退回本机 Ctrl+B 时规划好的那一套
    if pid == nil and spawnClient ~= nil and myClient ~= nil
        and spawnClient == myClient and type(State.pendingIdentity) == "table" then
        pid = tonumber(State.pendingIdentity.playerId)
        absTeamId = absTeamId or tonumber(State.pendingIdentity.absTeamId)
    end
    local shouldCreate
    if spawnClient ~= nil and myClient ~= nil then
-- 精确：只由发起端创建（同队多客户端也不会重复）
        shouldCreate = (myClient == spawnClient)
    elseif myTeam ~= nil and teamId ~= nil then
-- 旧 payload / 拿不到客户端号：退回队伍匹配
        shouldCreate = (myTeam == teamId)
    else
        shouldCreate = false
    end
    if not shouldCreate then
        if pid ~= nil and MCFPlayers ~= nil
            and type(MCFPlayers.EnsureRemoteRecord) == "function" then
            local okR, rec = MCF_Invoke(MCFPlayers.EnsureRemoteRecord,
                pid, absTeamId, x, y, teamId, skin)
            if okR and type(rec) == "table" and MCFPlayers.Remote ~= nil
                and type(MCFPlayers.Remote.EnsureFromRecord) == "function" then
                MCF_Invoke(MCFPlayers.Remote.EnsureFromRecord, rec)
            end
            Emit(string.format(
                "spawn event: remote record pid=%s abs=%s team=%s skin=%s (local client=%s)",
                tostring(pid), tostring(absTeamId), tostring(teamId),
                tostring(skin), tostring(myClient)))
        else
            Emit(string.format(
                "spawn event skipped: owner is client=%s team=%s (local client=%s team=%s)",
                tostring(spawnClient), tostring(teamId),
                tostring(myClient), tostring(myTeam)))
        end
        return
    end
-- 本机已经持有自己的控制对象：不重复创建（重复广播 / 重发兜底）
    if #State.actors > 0 then
        Emit("spawn event skipped: local controlled actor already exists")
        return
    end
-- data 里本客户端本局已有在线记录（重连 / 中途加入）：不再重复注册
    if pid == nil and MCFPlayers ~= nil
        and type(MCFPlayers.HasSpawnedThisMatch) == "function" then
        local okS, spawned = MCF_Invoke(MCFPlayers.HasSpawnedThisMatch)
        if okS and spawned == true then
            Emit("spawn event skipped: already spawned this match (shared data)")
            return
        end
    end
-- 身份拆包：playerId = clientIndex*10000 + actorId -> 复用同一个 actor 编号
    local actorId = nil
    if pid ~= nil and myClient ~= nil then
        local localId = pid - myClient * 10000
        if localId >= 1 and localId <= 9999 then actorId = localId end
    end
    State.spawnedOnce = true
    State.boundTeamId = teamId
    local spawnOpts = { id = actorId, absTeamId = absTeamId }
-- 只有拆出了本机 actor id 才敢显式指定 playerId：
-- 否则会破坏 playerId = clientIndex*10000 + actorId 这条不变量。
    if actorId ~= nil and pid ~= nil then spawnOpts.playerId = pid end
    local actor = Actors.SpawnAt(x, y, teamId, spawnOpts)
-- 身份已经落进记录，本机待用身份可以清掉了
    State.pendingIdentity = nil
    if actor ~= nil then
        Emit(string.format(
            "spawned from event: id=%s team=%s client=%s abs=%s pid=%s",
            tostring(actor.id), tostring(teamId), tostring(myClient),
            tostring(actor.absTeamId), tostring(actor.playerId)))
    end
end
-- 身份广播消息：params = "playerId|absTeamId|teamId|x|y"
function MCF_PlayerAnnounce(params)
    if type(params) ~= "string" then return end
    local pidS, absS, tidS, xs, ys = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local pid = tonumber(pidS)
    local absTeamId = tonumber(absS)
    local teamId = tonumber(tidS)
    local x = tonumber(xs)
    local y = tonumber(ys)
    Emit(string.format(
        "identity broadcast: absTeamId=%s teamId=%s playerId=%s at %s,%s",
        tostring(absTeamId), tostring(teamId), tostring(pid),
        tostring(x), tostring(y)))
    if pid == nil then return end
    if MCFPlayers ~= nil and type(MCFPlayers.EnsureRemoteRecord) == "function" then
        MCF_Invoke(MCFPlayers.EnsureRemoteRecord, pid, absTeamId, x, y, teamId)
    end
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
        and type(MCFPlayers.Remote.SetIdentity) == "function" then
        MCF_Invoke(MCFPlayers.Remote.SetIdentity, pid, absTeamId)
    end
end
-- 远端人物姿态同步：params = "playerId|x|y|facing|anim|skin|heldItem|alive|head"
-- 掉落物广播的接收端（本模组自己转发）。
-- _MCF_items 的生成/删除广播是发给它自己根脚本的，跨模组投递不到；
-- 所以玩家模块这边用本模组的通道收，再 MCF_CallScript 交给物品模块在本端生成。
-- 旧转发入口：玩家丢弃已改走原子事务，N.Install 会把它注册成 no-op。
-- 兼容载荷：item|count|x|y|key|vx|vy|dim|pickupDelay|drag|dur|ench
function MCF_PlayerDrop(params)
    if type(params) ~= "string" then return end
    local ok, ret = MCF_Invoke(mcf_items_receive_spawn, params)
    if not ok then
        Emit("drop relay failed: " .. tostring(ret))
    end
end
function MCF_PlayerPose(params)
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.OnPose, params)
    end
end
-- 远端人物拉弓阶段：params = "playerId|stage"（stage 0..3）
function MCF_BowStage(params)
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.OnBowStage, params)
    end
end
-- 远端人物瞄准方向：params = "playerId|dx|dy"
function MCF_BowAim(params)
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.OnBowAim, params)
    end
end
-- 远端人物删除：params = "playerId"（立刻移除 ghost）
function MCF_PlayerGone(params)
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.OnGone, params)
    end
end
-- 残留记录退役：params = "pid,pid,..."（重建时被压制的历史/事故记录）。
function MCF_PlayerRetire(params)  -- 残留记录退役（清标记 + 移除 ghost）
    if type(params) ~= "string" then return false end
    for pidText in params:gmatch("(%d+)") do
        local pid = tonumber(pidText)
        if pid ~= nil and pid > 0 then
            if MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
                local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
                if ok and type(rec) == "table" then
                    rec.online = false
                    rec.parked = false
                end
            end
            if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil
                and type(MCFPlayers.Remote.OnGone) == "function" then
                MCF_Invoke(MCFPlayers.Remote.OnGone, tostring(pid))
            end
        end
    end
    return true
end
-- 远端人物"停放"：params = "playerId|x|y|facing|anim|held"
function MCF_PlayerPark(params)
    if MCFPlayers ~= nil and MCFPlayers.Remote ~= nil then
        MCF_Invoke(MCFPlayers.Remote.OnPark, params)
    end
end
-- 部分拾取的数量同步：params = "dropToken|left"（地上这颗还剩几个）
function MCF_PlayerDropCount(params)
    if type(params) ~= "string" then return end
    MCF_Invoke(mcf_items_receive_count, params)
end
-- 拾取广播：玩家模块所有端都收到，保证 data.mcfPlayers 背包一致
function MCF_PlayerPickup(params)
    if type(params) ~= "string" then return end
    local pickToken = tostring(params):match("^[^|]*|[^|]*|[^|]*|(.*)$")
    if pickToken ~= nil and pickToken ~= "" then
        MCF_Invoke(mcf_items_receive_pickup, pickToken)
    end
    local pid, item, count, dropId =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    pid = tonumber(pid)
    count = tonumber(count)
    if pid == nil or type(item) ~= "string" or item == "" then return end
    if dropId ~= nil and dropId ~= "" and MCFPlayers.RecentPickup(dropId) then
        return
    end
    MCFPlayers.AddItem(pid, item, count or 1)
    if dropId ~= nil and dropId ~= "" then MCFPlayers.MarkPickup(dropId) end
    local actor = State.controlled
    if actor ~= nil and (actor.playerId or actor.id) == pid then
        if MCFPlayers.UI ~= nil then MCFPlayers.UI.Refresh(actor) end
    end
end
