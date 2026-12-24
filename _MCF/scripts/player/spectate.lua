-- player/spectate.lua —— 死亡观战 + 复活倒计时
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local SP = {}
P.Spectate = SP
-- 控件名统一 MCFP_ 前缀，避免和别的模组撞名
local ROOT = ""
local NAME_ROOT = "MCFP_SPECTATE_ROOT"
local NAME_TIME = "MCFP_SPECTATE_TIME"
local NAME_HINT = "MCFP_SPECTATE_HINT"
local FPS = 25  -- 和 vitals / rig 保持一致：逻辑帧率
SP.enabled = true
SP.active = false  -- 本机玩家是否处于"死亡观战"
SP.order = {}  -- 候选玩家的 playerId 列表（按 playerId 排序，稳定）
SP.index = 1  -- 当前跟踪到 order 的第几个
SP.targetId = nil  -- 当前跟踪的 playerId
SP.selfActor = nil  -- 本机被操控的 actor：没有可追目标时镜头交回它
SP.textShown = false
SP.lastTimeText = nil
SP.lastHintText = nil
-- 小工具
local function Actors()
    return MCFActors
end
local function OwnerLabel(playerId)
    local pid = tonumber(playerId)
    if pid == nil then return "?" end
    local client = math.floor(pid / 10000)
    return "P" .. tostring(client + 1)
end
local function IsAlive(actor)
    local A = Actors()
    if A == nil or type(A.IsAlive) ~= "function" then return false end
    local ok, alive = MCF_Invoke(A.IsAlive, actor)
    return ok and alive == true
end
-- 按 playerId 取共享记录（拿 vitals.dead / respawnAt 用）
local function LookupRecord(playerId)
    if playerId == nil then return nil end
    if type(data) ~= "table" then return nil end
    local shared = data.mcfPlayers
    if type(shared) ~= "table" or type(shared.byId) ~= "table" then return nil end
    return shared.byId[tostring(playerId)] or shared.byId[playerId]
end
local function LocalRecord(controlled)
    if controlled == nil then return nil end
    return LookupRecord(controlled.playerId)
end
-- 本机视图维度：跨维度的目标不参与观战，否则会出现"切了维度画面却还在追人"
local function LocalViewDim()
    if type(Dim) ~= "table" or type(Dim.LocalIndex) ~= "function" then return nil end
    local ok, value = MCF_Invoke(Dim.LocalIndex)
    if not ok then return nil end
    local index = tonumber(value)
    if index == nil then return nil end
    return math.floor(index)
end
-- 目标是否和本机同一个视图维度：记录还没到时不拦，免得候选列表一直是空的
local function OnLocalDim(playerId)
    if playerId == nil then return true end
    local want = LocalViewDim()
    if want == nil then return true end
    local rec = nil
    if type(MCFNet) == "table" and type(MCFNet.Canonical) == "function" then
        local ok, got = MCF_Invoke(MCFNet.Canonical, playerId)
        if ok then rec = got end
    end
    if type(rec) ~= "table" then rec = LookupRecord(playerId) end
    if type(rec) ~= "table" then return true end
    return math.floor(tonumber(rec.worldIndex) or 0) == want
end
local function FormatClock(seconds)
    local s = math.max(0, math.floor(tonumber(seconds) or 0))
    local m = math.floor(s / 60)
    local r = s % 60
    if r < 10 then
        return string.format("%d:0%d", m, r)
    end
    return string.format("%d:%d", m, r)
end
-- 远端玩家 ghost（MCFPlayers.Remote.ghosts：pid -> { actor, down, ... }）
local function GhostTable()  -- 取远端 ghost 表
    if MCFPlayers == nil then return nil end
    local remote = MCFPlayers.Remote
    if type(remote) ~= "table" or type(remote.ghosts) ~= "table" then return nil end
    return remote.ghosts
end
local function GhostAlive(g)  -- ghost 是否可作观战目标
    if type(g) ~= "table" or g.actor == nil then return false end
    if g.down == true or g.actor.vitalsDown == true then return false end
    return true
end
-- HUD：复活倒计时 + 观战提示
-- 控件坐标系是全局状态：建 HUD 文字必须先把坐标系切到"屏幕"，
-- 否则文字会被建在世界坐标系里（跟着地图跑 / 直接看不见）。
local FRAME_SCREEN = 0
local function WithScreenFrame(fn)
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, FRAME_SCREEN) end
    local ok, ret = MCF_Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return ok, ret
end
function SP.ShowText()
    if SP.textShown then return end
    if type(AddTextControl) ~= "function" then return end
    local anchor = ANCHOR_TOP_LEFT or 0
    local TEXT_X = 100
    WithScreenFrame(function()
        MCF_Invoke(AddTextControl, ROOT, NAME_TIME, "",
            anchor, { x = TEXT_X, y = 96, z = 0 }, false, "Normal")
        MCF_Invoke(AddTextControl, ROOT, NAME_HINT, "",
            anchor, { x = TEXT_X, y = 122, z = 0 }, false, "Readout")
    end)
    SP.textShown = true
    SP.lastTimeText = nil
    SP.lastHintText = nil
end
function SP.HideText()
    if not SP.textShown then return end
    if type(DeleteControl) == "function" then
        WithScreenFrame(function()
            MCF_Invoke(DeleteControl, ROOT, NAME_TIME)
            MCF_Invoke(DeleteControl, ROOT, NAME_HINT)
        end)
    end
    SP.textShown = false
    SP.lastTimeText = nil
    SP.lastHintText = nil
end
local function SetText(name, text)
    if type(SetControlText) ~= "function" then return end
    MCF_Invoke(SetControlText, ROOT, name, text)
end
-- 候选列表 / 切换目标
-- 重新扫一遍"能观战谁"：活着的玩家，按 playerId 升序（顺序稳定，A/D 不会乱跳）
function SP.RefreshList(controlled)
    local A = Actors()
    local myId = SP.selfId or (controlled and controlled.playerId or nil)
    local list = {}
    local seen = {}
    if A ~= nil and type(A.List) == "function" then
        local ok, all = MCF_Invoke(A.List)
        if ok and type(all) == "table" then
            for i = 1, #all do
                local info = all[i]
                if type(info) == "table" and info.playerId ~= nil
                    and info.playerId ~= myId then
                    local actor = nil
                    if type(A.Get) == "function" then
                        local okGet, got = MCF_Invoke(A.Get, info.id)
                        if okGet then actor = got end
                    end
                    local pid = tonumber(info.playerId)
                    if actor ~= nil and IsAlive(actor) and seen[pid] ~= true
                        and OnLocalDim(pid) then
                        list[#list + 1] = pid
                        seen[pid] = true
                    end
                end
            end
        end
    end
-- 远端玩家 ghost：同样只收活着的（down / vitalsDown = 倒地）
    local ghosts = GhostTable()
    if ghosts ~= nil then
        for pid, g in pairs(ghosts) do
            pid = tonumber(pid)
            if pid ~= nil and pid ~= tonumber(myId) and seen[pid] ~= true
                and GhostAlive(g) and OnLocalDim(pid) then
                list[#list + 1] = pid
                seen[pid] = true
            end
        end
    end
    table.sort(list)
    SP.order = list
-- 当前目标不在了：落到列表里最近的位置
    local keep = nil
    for i = 1, #list do
        if list[i] == SP.targetId then keep = i break end
    end
    if keep == nil then
        if #list == 0 then
            SP.targetId = nil
            SP.index = 1
        else
            if SP.index > #list then SP.index = #list end
            if SP.index < 1 then SP.index = 1 end
            SP.targetId = list[SP.index]
        end
    else
        SP.index = keep
    end
end
-- A/D：在候选列表里前后切换（dir = -1 上一个 / +1 下一个）
-- 目标跑别的维度就不选它；一个可选的都没有时清空目标，把镜头交回自己
function SP.Cycle(dir)
    local n = #SP.order
    if n == 0 then return false end
    local step = (dir == -1) and -1 or 1
    local idx = tonumber(SP.index) or 1
    local kept = nil
    local i
    for i = 1, n do
        idx = idx + step
        if idx < 1 then idx = n end
        if idx > n then idx = 1 end
        local pid = SP.order[idx]
        if OnLocalDim(pid) == true then
            if pid ~= SP.targetId then
                SP.index = idx
                SP.targetId = pid
                return true
            end
            kept = pid
        end
    end
    if kept ~= nil then return false end
    SP.index = 1
    SP.targetId = nil
    return false
end
-- 当前应该被镜头跟踪的 actor（没有可追的人时交回自己的操控人物）
function SP.FocusActor()
    if not SP.active then return nil end
    if SP.targetId == nil then return SP.selfActor end
-- 目标跑到别的维度了：这一帧不追，候选列表会在下一次 Update 里重选
    if not OnLocalDim(SP.targetId) then return SP.selfActor end
    local ghosts = GhostTable()
    if ghosts ~= nil then
        local g = ghosts[tonumber(SP.targetId)] or ghosts[SP.targetId]
        if g ~= nil then
            if GhostAlive(g) then return g.actor end
            return SP.selfActor
        end
    end
    local A = Actors()
    if A == nil or type(A.List) ~= "function" or type(A.Get) ~= "function" then
        return SP.selfActor
    end
    local ok, all = MCF_Invoke(A.List)
    if not ok or type(all) ~= "table" then return SP.selfActor end
    for i = 1, #all do
        local info = all[i]
        if type(info) == "table" and tonumber(info.playerId) == tonumber(SP.targetId) then
            local okGet, actor = MCF_Invoke(A.Get, info.id)
            if okGet and actor ~= nil and IsAlive(actor) then return actor end
            return SP.selfActor
        end
    end
    return SP.selfActor
end
-- 每物理帧
function SP.Update(controlled, frame, localPid)
    if SP.enabled ~= true then
        if SP.active or SP.textShown then SP.Stop() end
        return
    end
-- 本地玩家的 playerId：
    local pid = nil
    if controlled ~= nil and controlled.playerId ~= nil then
        pid = controlled.playerId
    elseif localPid ~= nil then
        pid = localPid
    end
    SP.selfId = pid
    SP.selfActor = controlled
    local rec = LookupRecord(pid)
    local v = (type(rec) == "table") and rec.vitals or nil
    local dead = false
    if type(v) == "table" then
        dead = (v.dead == true) or (tonumber(v.hp) ~= nil and tonumber(v.hp) <= 0)
    elseif controlled ~= nil then
-- 记录还没同步到：退回看 actor 自己的存活状态
        dead = not IsAlive(controlled)
    end
-- 只有死亡才进观战；观察者（TEAM_OBS）保持引擎原生镜头
    if not dead then
        if SP.active or SP.textShown then SP.Stop() end
        return
    end
-- 倒地：进入观战
    if SP.active ~= true then
        SP.active = true
        SP.index = 1
        SP.targetId = nil
        SP.order = {}
-- 进日志：排查"倒计时没出来"时搜 "spectate start" 就能确认这条链路走到了；
-- hp 带上进入观战时的共享血量（死亡判定应恒为 0，非 0 说明判定源分叉）
        if type(MCFLog) == "table" and type(MCFLog.Info) == "function" then
            MCF_Invoke(MCFLog.Info, "Spectate", "spectate start pid=" .. tostring(pid)
                .. " hp=" .. tostring(type(v) == "table" and v.hp or "?")
                .. " deathFrame=" .. tostring(type(v) == "table" and v.deathFrame or "?"))
        end
    end
    SP.ShowText()
    SP.RefreshList(controlled)
-- 倒计时：respawnAt 是共享帧号，所有端一致
    local left = 0
    local nowFrame = tonumber(frame) or 0
    if type(v) == "table" and tonumber(v.respawnAt) ~= nil and v.respawnAt > 0 then
        left = (v.respawnAt - nowFrame) / FPS
        if left < 0 then left = 0 end
    end
    local function Txt(zh, en)
        if type(MCFPlayers.LangPick) == "function" then return MCFPlayers.LangPick(zh, en) end
        return zh
    end
-- 起床战争：拆床之后"手上还有一次已发出的复活机会"的玩家
-- respawnAt > 0，照常显示倒计时；真正死亡（respawnAt = 0，例如床已拆
-- 且这次死亡没发倒计时）不再显示"复活倒计时 00:00"，直接给终局文案。
    local timeText
    if left > 0 then
        timeText = string.format(Txt("复活倒计时 %s", "respawn in %s"), FormatClock(left))
    elseif type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table"
        and type(MCFPlayers.Internal.State) == "table"
        and MCFPlayers.Internal.State.bloodmoonHold == true then
        timeText = Txt("等待黎明复活", "waiting for dawn revive")
    else
        timeText = Txt("已阵亡 · 不会复活", "eliminated - no respawn")
    end
    if timeText ~= SP.lastTimeText then
        SP.lastTimeText = timeText
        SetText(NAME_TIME, timeText)
    end
    local hintText
    if SP.targetId ~= nil then
        hintText = string.format(Txt("观战 %s   [A/D 切换]", "spectating %s   [A/D switch]"), OwnerLabel(SP.targetId))
    elseif #SP.order == 0 then
        hintText = Txt("观战：当前维度暂无候选", "spectating: no candidate in this dimension")
    else
        hintText = Txt("观战：暂无其他存活玩家", "spectating: no other players alive")
    end
    if hintText ~= SP.lastHintText then
        SP.lastHintText = hintText
        SetText(NAME_HINT, hintText)
    end
end
-- 退出观战
function SP.Stop()
    SP.active = false
    SP.targetId = nil
    SP.index = 1
    SP.order = {}
    SP.selfActor = nil
    SP.HideText()
end
-- 按键：A / D 切换跟踪目标
-- 返回 true = 这一下被观战吃掉，不要再交给移动逻辑
function SP.OnKey(key, down)
    if SP.enabled ~= true or SP.active ~= true then return false end
    if down ~= true then return false end
    if type(key) ~= "string" then return false end
    local k = string.lower(key)
    if k == "a" or k == "left" then
        return SP.Cycle(-1)
    end
    if k == "d" or k == "right" then
        return SP.Cycle(1)
    end
    return false
end
-- 换局 / 离开对局：清干净
function SP.Reset()
    SP.active = false
    SP.order = {}
    SP.index = 1
    SP.targetId = nil
    SP.selfActor = nil
    SP.HideText()
    SP.enabled = true
end
