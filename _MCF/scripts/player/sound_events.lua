-- sound_events.lua —— 人物音效事件源
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local E = {}
P.SoundEvents = E
-- 一帧最多打包多少条运动事件（正常上限 maxActors = 8，留足余量）
local MAX_EVENTS = 64
-- 最近一次 Frame 的物理帧号 / 纵轴方向：一次性事件定位时兜底用
local currentFrame = 0
local currentUp = 1
-- 只给活着、且还在本机人物表里的人物发声音
local function Alive(actor)
    if type(actor) ~= "table" then return false end
    if actor.dead == true or actor.alive == false or actor.vitalsDown == true then return false end
    local hp = tonumber(actor.health)
    if hp == nil then hp = tonumber(actor.hp) end
    if hp ~= nil and hp <= 0 then return false end
    return true
end
local function PidOf(actor)
    return tonumber(actor.playerId) or tonumber(actor.id)
end
-- 一次性事件的坐标：先找本机真实 actor（位置最新），再退回 data 里的玩家记录
-- （攻击 / 受伤 / 进食可能发生在别人身上，这时只有记录里的位置）。
local function Locate(pid)
    pid = tonumber(pid)
    if pid == nil then return nil end
    if type(P.ActorOf) == "function" then
        local ok, actor = MCF_Invoke(P.ActorOf, pid)
        if ok and type(actor) == "table" then
            local x, y = tonumber(actor.x), tonumber(actor.y)
            if x ~= nil and y ~= nil then
                local up = tonumber(actor.upSign) or currentUp
                if up ~= 1 and up ~= -1 then up = currentUp end
                return x, y, up
            end
        end
    end
    if type(P.Record) == "function" then
        local ok, rec = MCF_Invoke(P.Record, pid)
        if ok and type(rec) == "table" then
            local x, y = tonumber(rec.x), tonumber(rec.y)
            if x ~= nil and y ~= nil then return x, y, currentUp end
        end
    end
    -- 远端队友：本机只有 ghost，没有真实 actor；记录里的 x/y 只有停放身体才写，
    -- 所以这里必须再查一次 ghost 的插值目标点，否则队友受伤/进食会没声音。
    if type(P.Remote) == "table" and type(P.Remote.ghosts) == "table" then
        local g = P.Remote.ghosts[pid]
        if type(g) == "table" and type(g.actor) == "table" then
            local ga = g.actor
            local x, y = tonumber(g.tx), tonumber(g.ty)
            if x == nil or y == nil then
                x, y = tonumber(ga.x), tonumber(ga.y)
            end
            if x ~= nil and y ~= nil then
                local up = tonumber(ga.upSign) or currentUp
                if up ~= 1 and up ~= -1 then up = currentUp end
                return x, y, up
            end
        end
    end
    return nil
end
-- 走根脚本的广播总线；没有订阅方时是 0
local function Send(events, frame)
    if type(events) ~= "table" or #events == 0 then return 0 end
    if type(MCFActors) ~= "table" then return 0 end
    if type(MCFActors.BroadcastEvents) ~= "function" then return 0 end
    local ok, delivered = MCF_Invoke(MCFActors.BroadcastEvents, events, frame)
    if ok then return tonumber(delivered) or 0 end
    return 0
end
-- 每帧调用：把所有活着的人物的运动状态打包发出去
-- actorList = State.actors（本机人物数组），up = Actors.UpSign()
function E.Frame(actorList, dt, frame, up)
    local f = tonumber(frame)
    if f == nil then f = currentFrame end
    currentFrame = math.floor(f)
    currentUp = tonumber(up) or currentUp
    if currentUp ~= 1 and currentUp ~= -1 then currentUp = 1 end
    if type(actorList) ~= "table" then return 0 end
    local list = {}
    local seen = {}
    local count = 0
    local i
    for i = 1, #actorList do
        local a = actorList[i]
        if type(a) == "table" and Alive(a) then
            local pid = PidOf(a)
            local x, y = tonumber(a.x), tonumber(a.y)
            if pid ~= nil and x ~= nil and y ~= nil then
                local speed = tonumber(a.speedX) or 0
                local state = tostring(a.state or "")
                local moving = math.abs(speed) > 0.01
                    or state == "walk" or state == "run" or state == "crouch_walk"
                seen[pid] = true
                count = count + 1
                list[count] = {
                    kind = "motion",
                    pid = pid,
                    x = x,
                    y = y,
                    up = tonumber(a.upSign) or currentUp,
                    grounded = (a.grounded == true) and 1 or 0,
                    jumping = (a.jumping == true) and 1 or 0,
                    moving = moving and 1 or 0,
                    speed = speed,
                    state = state,
                    -- 泡水状态（rig 的 DetectLiquid 每帧维护；音效端拿它做
                    -- 进水 / 出水 / 坠落进水的边沿检测）。ghost 兜底事件不带
                    -- 这个字段 = 视为干燥。
                    inWater = (a.inWater == true) and 1 or 0,
                    -- 泡岩浆（需求 m00003）：DetectLiquid 对水/岩浆都置
                    -- inWater，只有 inLava 能区分。音效端据此把岩浆从水声里
                    -- 剥出来（进/出岩浆静音，且绝不借用水的三条音效）。
                    inLava = (a.inLava == true) and 1 or 0,
                }
                if count >= MAX_EVENTS then break end
            end
        end
    end
    -- 远端队友：本机只有 ghost（没有本地物理），按动画状态推断运动
    if count < MAX_EVENTS and type(P.Remote) == "table"
        and type(P.Remote.ghosts) == "table" then
        local gpid, g
        for gpid, g in pairs(P.Remote.ghosts) do
            if count >= MAX_EVENTS then break end
            local pid = tonumber(gpid)
            if pid ~= nil and seen[pid] ~= true and type(g) == "table"
                and g.down ~= true and g.parked ~= true then
                local ga = g.actor
                local x, y = tonumber(g.tx), tonumber(g.ty)
                if (x == nil or y == nil) and type(ga) == "table" then
                    x, y = tonumber(ga.x), tonumber(ga.y)
                end
                local anim = tostring(g.anim or (type(ga) == "table" and ga.state) or "")
                if x ~= nil and y ~= nil and anim ~= "" and anim ~= "die" then
                    -- 动画名可能是 walk_mine / run_place / walk_swing 这类变体，
                    -- 所以按前缀包含判断，不能只认 "walk"/"run" 两个全等值。
                    local moving = anim:find("walk", 1, true) ~= nil
                        or anim:find("run", 1, true) ~= nil
                    local airborne = anim:find("jump", 1, true) ~= nil
                    local up = (type(ga) == "table" and tonumber(ga.upSign)) or currentUp
                    seen[pid] = true
                    count = count + 1
                    list[count] = {
                        kind = "motion",
                        pid = pid,
                        x = x,
                        y = y,
                        up = up,
                        grounded = airborne and 0 or 1,
                        jumping = airborne and 1 or 0,
                        moving = moving and 1 or 0,
                        speed = moving and 1 or 0,
                        state = anim,
                        -- 远端 ghost 的泡液状态：remote.Step 里的
                        -- TrackGhostLava 每帧给它写 inWater / inLava，
                        -- 所以这里和水/岩浆判定是同一份数据。
                        inWater = (type(ga) == "table" and ga.inWater == true) and 1 or 0,
                        inLava = (type(ga) == "table" and ga.inLava == true) and 1 or 0,
                    }
                end
            end
        end
    end
    if count == 0 then return 0 end
    local sent = list
    -- 传一份引用就够（MCF_CallScript 会立即序列化），但保留局部变量避免被回收
    return Send(sent, currentFrame)
end
-- 一次性动作：攻击 / 受伤 / 进食
-- info 可选，会合并进事件表（例如受伤的 source / damage）
function E.Fx(kind, pid, info, frame)
    kind = tostring(kind or "")
    if kind == "" then return 0 end
    pid = tonumber(pid) or 0
    local x, y, up = Locate(pid)
    if x == nil or y == nil then return 0 end
    local e = { kind = kind, pid = pid, x = x, y = y, up = up }
    if type(info) == "table" then
        local k, v
        for k, v in pairs(info) do
            if k ~= "kind" and k ~= "pid" and k ~= "x" and k ~= "y" and k ~= "up" then
                e[k] = v
            end
        end
    end
    return Send({ e }, math.floor(tonumber(frame) or currentFrame))
end
-- 一次性动作：在**指定世界坐标**发一条事件（不走 pid 定位）
function E.Point(kind, x, y, up, info, frame)
    kind = tostring(kind or "")
    if kind == "" then return 0 end
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil then return 0 end
    local dir = tonumber(up)
    if dir ~= 1 and dir ~= -1 then dir = currentUp end
    local e = { kind = kind, x = x, y = y, up = dir }
    if type(info) == "table" then
        local k, v
        for k, v in pairs(info) do
            -- 坐标和 kind 由本函数说了算，info 不许覆盖
            if k ~= "kind" and k ~= "x" and k ~= "y" and k ~= "up" then
                e[k] = v
            end
        end
    end
    return Send({ e }, math.floor(tonumber(frame) or currentFrame))
end
-- 调试 / 自检
function E.Status()
    return {
        frame = currentFrame,
        up = currentUp,
        listeners = (type(MCFActors) == "table"
            and type(MCFActors.EventListenerCount) == "function")
            and MCFActors.EventListenerCount() or 0,
    }
end
