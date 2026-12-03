local __MCF_SCOPE = MCFModules.player_remote -- 本机模块上下文
-- player/remote.lua —— 远端人物表现层（ghost）
MCFPlayers = MCFPlayers or {}
local R = {}
MCFPlayers.Remote = R
-- 超过这么久没收到 pose 就删掉 ghost（对方退出 / 掉线 / 换局）
R.TIMEOUT = 3.0
-- 位置插值速度：每秒收敛比例（越大越跟手，越小越平滑）
R.FOLLOW = 18.0
-- 发送节流：每 N 个物理帧发一次（25fps / 2 ≈ 12.5Hz）
R.SEND_EVERY = 2
-- 单端最多维护多少个 ghost（防御异常广播）
R.MAX_GHOSTS = 16
R.ghosts = {}  -- playerId(number) -> ghost
-- 远端玩家当前的拉弓阶段（playerId -> 0..3）
R.stageByPid = {}
-- 姿态包里的阶段连续为 0 的包数（playerId -> n）：收弓要连续两包才认，
-- 见 OnPose 的说明
R.zeroStreak = {}
-- 姿态包里的阶段连续非 0 的包数（playerId -> n）：起弓同样要连续两包 ——
-- 收弓事件之后还会飞来一包"开弓前生成的"旧姿态，单包就信会抖一下
R.liveStreak = {}
-- 远端玩家当前的瞄准方向（playerId -> { dx = 整数, dy = 整数 }）
R.aimByPid = {}
R.selfId = nil  -- 本机 playerId（自己的人物不建 ghost）
R.selfIds = {}
R.now = 0
R.unit = nil
R.upSign = nil
R.built = 0  -- 累计创建数（调试）
R.dropped = 0  -- 创建失败数（调试）
-- 护具外观刷新间隔（物理帧）：worn 存在 data 里，低频读取即可
R.ARMOR_EVERY = 10
local function RLog(msg)  -- 改名 RLog，函数体里的 Log 才指向全局日志函数。
-- ★ 只落 log.txt 不上控制台：残影对账日志高频且纯排查用，玩家看不到也没有
-- 中文映射负担。优先走日志器文件出口（toFile=true，带中文映射），没有就退回
-- 引擎原生 LogToFile（原生只写文件），最后才退回 Log（控制台 + 文件）。
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "[MCF.Remote] ", tostring(msg), true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Remote] " .. tostring(msg))
    elseif type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Remote] " .. tostring(msg))
    end
end
-- 把一段字符串里的分隔符去掉：payload 用 | 分段，
-- 皮肤 / 物品名理论上是 snake_case，但配置写错也不该串包。
local function Clean(value)
    if type(value) ~= "string" then return "" end
    return (value:gsub("|", ""))
end
local function DestroyGhost(g)
    if type(g) ~= "table" then return end
    local actor = g.actor
    if type(actor) == "table" and type(actor.Destroy) == "function" then
        MCF_Invoke(actor.Destroy, actor)
    end
end
-- 解析动画名：本机没有这个动作就退回 idle
local function ResolveAnim(name)
    if type(name) ~= "string" or name == "" then return "idle" end
    if MCFActors == nil or MCFActors.Anim == nil
        or type(MCFActors.Anim.Get) ~= "function" then
        return "idle"
    end
    if MCFActors.Anim.Get(name) == nil then return "idle" end
    return name
end
-- 对方下线（超时 / 收到 Gone）：把 data 里的玩家记录标记为离线。
local function MarkOffline(pid)
    if MCFNet ~= nil and MCFNet.shared ~= true then return end
    if MCFPlayers == nil or type(MCFPlayers.RawRecord) ~= "function" then return end
    local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
    if ok and type(rec) == "table" then
        rec.online = false
-- 下线的人不可能还在举盾：不清掉的话，停放的身体会一直白吃格挡减伤
        rec.blocking = false
    end
end
-- 对方"退出对局但人物留在世界"：记录停放点，并让 ghost 一直留着。
local function MarkParked(pid, x, y, facing, anim, held)
    if MCFNet ~= nil and MCFNet.shared ~= true then return end
    if MCFPlayers == nil or type(MCFPlayers.RawRecord) ~= "function" then return end
    local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
    if not ok or type(rec) ~= "table" then return end
    rec.online = false
    rec.parked = true
-- 停放的身体不再举盾（否则格挡减伤会一直挂在这具身体上）
    rec.blocking = false
    rec.x = x
    rec.y = y
    rec.facing = facing
    rec.anim = anim
    rec.held = held
end
-- 护具外观：从 data.mcfPlayers.byId[pid].worn 读对方穿了什么，
-- 变了才调 SetArmor（护具槽是共享数据，不需要额外广播）。
local function RefreshArmor(g)
    if type(g) ~= "table" or g.actor == nil then return end
    if MCFPlayers == nil or type(MCFPlayers.WornArmor) ~= "function" then return end
    local ok, set = MCF_Invoke(MCFPlayers.WornArmor, g.playerId)
    if not ok or type(set) ~= "table" then return end
    local key = tostring(set.head or "") .. "/" .. tostring(set.chest or "")
        .. "/" .. tostring(set.legs or "") .. "/" .. tostring(set.feet or "")
    if key == g.armorKey then return end
    g.armorKey = key
    MCF_Invoke(g.actor.SetArmor, g.actor, set)
end
-- 队伍 -> 臂章档（1=蓝 / 2=红）：引擎队伍号可能是 1/2/101…，
-- 统一按奇偶归到两边（与 mode.lua 的 side = teamId % sides 同一口径）。
local function BandTeamOf(teamId)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    return (t % 2 == 1) and 1 or 2
end
-- ghost 臂章：优先共同记录的 teamId，回落身份广播里的绝对 teamId
local function SyncGhostTeam(g, common)
    if type(g) ~= "table" or type(g.actor) ~= "table" then return end
    local tid = nil
    if type(common) == "table" then tid = common.teamId end
    if tid == nil then tid = g.absTeamId end
    MCF_Invoke(g.actor.SetTeam, g.actor, BandTeamOf(tid))
end
-- 建一个只读 ghost（不进 State.actors）
local function CreateGhost(pid, x, y, facing, anim, skinId, unit, upSign)
    if MCFActors == nil or type(MCFActors.Actor) ~= "table" then return nil end
    local New = MCFActors.Actor.New
    if type(New) ~= "function" then return nil end
    local skin = Clean(skinId)
    if skin == "" then skin = nil end
    local ok, actor = MCF_Invoke(New, {
        skin = skin, x = x, y = y, unit = unit, upSign = upSign,
    })
    if not ok or type(actor) ~= "table" then
        R.dropped = R.dropped + 1
        return nil
    end
    actor.playerId = pid
    actor.aimEnabled = true
    actor.facingManual = true
    actor.dead = false
    actor.alive = true
-- 头部仰俯上限必须和本机人物一致：SolvePose 用它们夹紧头部角度，
-- ghost 如果留空（nil -> 0）会把头永远夹成水平，看起来"不会转头"。
    local cfg = (MCFActors ~= nil) and MCFActors.Config or nil
    if type(cfg) == "table" then
        actor.lookUpMax = cfg.lookUpMax
        actor.lookDownMax = cfg.lookDownMax
        actor.headTurnSpeed = cfg.headTurnSpeed
    end
    actor.x, actor.y = x, y
    actor.facing = facing
    local name = ResolveAnim(anim)
    MCF_Invoke(actor.Play, actor, name)
    MCF_Invoke(actor.Tick, actor, 0, R.now or 0)
    return {
        playerId = pid,
        actor = actor,
        tx = x, ty = y,
        anim = name,
        held = "",
        skinId = skin or "",
        lastSeen = R.now or 0,
    }
end
-- 统一决定 ghost 的"拉弓姿势"开关（drawActive）
-- 另外维护 raisedPose：远端端着**已上膛的弩**时同样要保持举起。
-- 弩上膛状态写在物品本身上（背包里的 "crossbow_loaded" 物品）：
-- 阶段包直接带 4（装填完成瞬间广播），姿势包里物品名翻成 crossbow_loaded
-- 也按 4 处理；共同记录现查只作为"没收到阶段包"的兜底
-- （IsCrossbowLoadedHeld 对读不到槽位的 ghost 会退化成
-- "背包里有没有已装填的弩"，见 07_ranged 的注释）。
-- 物品分类要跨模块查询，按物品名缓存一次（换手才会变）。
local holdPartCache = {}
local function GhostHoldParts(g)
    local heldItem = Clean(g.held)
    local cached = holdPartCache[heldItem]
    if cached ~= nil then return cached.tool, cached.tier, cached.kind end
    local tool, tier, kind = nil, 0, nil
    if heldItem ~= "" and MCFPlayers ~= nil then
        if type(MCFPlayers.ToolOf) == "function" then
            tool, tier = MCFPlayers.ToolOf(heldItem)
        end
        if tool == nil and type(MCFPlayers.HoldKindOf) == "function" then
            local okK, got = MCF_Invoke(MCFPlayers.HoldKindOf, heldItem)
            if okK and type(got) == "string" then kind = got end
        end
    end
    tier = tonumber(tier) or 0
-- 只缓存"分类查得到"的结果：物品系统可能比本层晚就绪，空结果留着重试
    if tool ~= nil or kind ~= nil then
        holdPartCache[heldItem] = { tool = tool, tier = tier, kind = kind }
    end
    return tool, tier, kind
end
local function ApplyGhostHold(g, stage)
    if type(g) ~= "table" or type(g.actor) ~= "table" then return false end
    local tool, tier, kind = GhostHoldParts(g)
    return MCF_Invoke(g.actor.SetHold, g.actor, Clean(g.held), tool, tier, kind,
        math.floor(tonumber(stage) or 0)) ~= false
end
local function SyncGhostDraw(g)
    if type(g) ~= "table" or type(g.actor) ~= "table" then return end
    local st = tonumber(R.stageByPid[g.playerId]) or 0
-- 只有手里真的是弓（含弩）才认"拉弓姿势"：阶段缓存可能比换手晚一帧，
-- 光看阶段会让拿着剑 / 镐的人也摆出拉弓的手臂。
-- 姿势只由阶段决定，不再"或有瞄准"：瞄准包是另一条流，收弓包漏掉时
-- 残留的瞄准会把 drawActive 永远顶住 —— 就是别人屏幕上的"卡在拉弓"。
    local _, _, kind = GhostHoldParts(g)
    local isBow = (kind == "bow")
-- 4 = 已装填：不是"拉弓中"，不压蹲速语义
    g.actor.drawActive = isBow and (st > 0 and st < 4)
    local raised = isBow and (st >= 4)
    local heldItem = Clean(g.held)
    local isCrossbow = (heldItem ~= "" and type(MCFPlayers) == "table"
        and type(MCFPlayers.WeaponKindOf) == "function"
-- 先确认他手里拿的是弩，再问"那把上膛了没"（否则拿着镐的人也会被举起来）
        and MCFPlayers.WeaponKindOf(heldItem) == "crossbow")
    if isCrossbow then
-- 阶段包没带 4 时（换到一把本来就上膛的弩）退回按共同记录现查
        if raised ~= true and g.actor.drawActive ~= true
            and type(MCFPlayers.Vitals) == "table"
            and type(MCFPlayers.Vitals.IsCrossbowLoadedHeld) == "function" then
            local okR, got = MCF_Invoke(MCFPlayers.Vitals.IsCrossbowLoadedHeld, g.actor)
            if okR and got == true then raised = true end
        end
-- 弩的贴图：已装填 -> 4，否则沿用阶段包（0..3）
        ApplyGhostHold(g, raised and 4 or st)
    end
    g.actor.raisedPose = raised
end
-- 把"远端瞄准方向"还原成一个瞄准点，写进 ghost 的瞄准目标
local function ApplyGhostAim(g)
    if type(g) ~= "table" or type(g.actor) ~= "table" then return end
    local actor = g.actor
    local aim = R.aimByPid[g.playerId]
    if type(aim) ~= "table" then
        if actor.aimActive == true then
            MCF_Invoke(actor.SetAim, actor, nil, nil, false)
        end
        SyncGhostDraw(g)
        return
    end
    local dxMilli = tonumber(aim.dx) or 0
    local dyMilli = tonumber(aim.dy) or 0
    if dxMilli == 0 and dyMilli == 0 then
        if actor.aimActive == true then
            MCF_Invoke(actor.SetAim, actor, nil, nil, false)
        end
        SyncGhostDraw(g)
        return
    end
-- 格 -> 像素：unit = 1 格的像素数（全端一致，由 R.Update 每帧刷新）
    local u = tonumber(R.unit) or 128
    local wx = (tonumber(actor.x) or 0) + dxMilli / 1000 * u
    local wy = (tonumber(actor.y) or 0) + dyMilli / 1000 * u
    MCF_Invoke(actor.SetAim, actor, wx, wy, true)
    SyncGhostDraw(g)
end
-- 把"当前阶段缓存"整份落到 ghost 身上：手持阶段贴图 + 拉弓 / 举起姿势。
-- 阶段事件（MCF_BowStage）和姿态包兜底都走这里，避免两条路各改一半。
-- 阶段归 0 时顺带清瞄准：收弓包晚到时残留的方向包会让手臂一直指着老方向。
local function ApplyBowState(g, pid)
    if type(g) ~= "table" or type(g.actor) ~= "table" then return end
    local st = math.floor(tonumber(R.stageByPid[pid]) or 0)
    if st <= 0 and R.aimByPid[pid] ~= nil then
        R.aimByPid[pid] = nil
        ApplyGhostAim(g)
    end
    ApplyGhostHold(g, st)
    SyncGhostDraw(g)
end
-- 这个 playerId 是不是"本机自己的人"（被操控的 / 测试假人 / 本机其它人物）
local function IsSelf(pid)
    if pid == nil then return false end
    if R.selfId ~= nil and pid == R.selfId then return true end
    if type(R.selfIds) == "table" and R.selfIds[pid] == true then return true end
-- 兜底：本机 actors 表里存在这个 playerId（防止 selfIds 还没刷新）
    if type(MCFActors) == "table" and type(MCFActors.List) == "function" then
        local ok, list = MCF_Invoke(MCFActors.List)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local a = list[i]
                if type(a) == "table" and tonumber(a.playerId) == pid then
                    return true
                end
            end
        end
    end
    return false
end
-- 由 script.lua 每帧刷新：本机全部人物的 playerId
function R.SetSelfIds(map)
    R.selfIds = type(map) == "table" and map or {}
end
-- 远端附魔叠层开关：手持 0/1 + 护具位掩码（head=1, chest=2, legs=4, feet=8）
local function ApplyGhostGlint(g, heldS, maskS)
    if type(g) ~= "table" or type(g.actor) ~= "table"
        or type(g.actor.SetGlint) ~= "function" then
        return
    end
    local mask = math.floor(tonumber(maskS) or 0)
    local armor = {
        head = (mask % 2 == 1),
        chest = (math.floor(mask / 2) % 2 == 1),
        legs = (math.floor(mask / 4) % 2 == 1),
        feet = (math.floor(mask / 8) % 2 == 1),
    }
    MCF_Invoke(g.actor.SetGlint, g.actor, heldS == "1", armor)
end
-- 接收端：pose / gone 事件
function R.OnPose(params)
    if type(params) ~= "string" then return end
-- 新格式 "pid|dim|x|y|facing|anim|skin|held|alive|head|stage|heldGlint|armorMask"
-- 末尾的阶段段是收弓兜底：只有它能让"漏掉的收弓包"在 0.1 秒内自愈。
    local pidS, dimS, xs, ys, fs, anim, skin, held, aliveS, headS, stageS, heldGlintS, armorMaskS =
        params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if pidS == nil then
-- 11 段（没有附魔开关）
        pidS, dimS, xs, ys, fs, anim, skin, held, aliveS, headS, stageS =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        heldGlintS = nil
        armorMaskS = nil
    end
    if pidS == nil then
-- 旧 10 段（没有 stage 字段）：拉弓阶段只认事件包
        pidS, dimS, xs, ys, fs, anim, skin, held, aliveS, headS =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        stageS = nil
    end
    if pidS == nil then
-- 兼容旧 9 段广播（没有 dim 字段）：按主世界处理
        pidS, xs, ys, fs, anim, skin, held, aliveS, headS =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        dimS = nil
        stageS = nil
    end
    if pidS == nil then
-- 兼容更旧的 8 段广播（没有 head 字段）
        pidS, xs, ys, fs, anim, skin, held, aliveS =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        headS = nil
        dimS = nil
        stageS = nil
    end
    if pidS == nil then return end
    local pid = tonumber(pidS)
    if pid == nil or pid == 0 then return end
-- 维度隔离：别的维度的玩家在本机完全不建 / 不留 ghost
    local senderDim = math.floor(tonumber(dimS) or 0)
    local viewDim = (Blocks ~= nil and Blocks.viewDim) or 0
    if senderDim ~= viewDim then
        local stale = R.ghosts[pid]
        if stale ~= nil then
            DestroyGhost(stale)
            R.ghosts[pid] = nil
        end
        return
    end
-- 自己的人物不建 ghost：本机所有人物（被操控的 / 测试假人）都走实体渲染
    if IsSelf(pid) then
-- 万一之前误建过（例如假人还没登记时收到自己的回环包），立刻删掉
        local old = R.ghosts[pid]
        if old ~= nil then
            DestroyGhost(old)
            R.ghosts[pid] = nil
            RLog("ghost removed (self): pid=" .. tostring(pid))
        end
        return
    end
    local x, y = tonumber(xs), tonumber(ys)
    if x == nil or y == nil or x ~= x or y ~= y then return end
-- 值域夹紧：网络消息是不可信输入，异常坐标直接丢弃
    if x < -1e7 or x > 1e7 or y < -1e7 or y > 1e7 then return end
    local facing = tonumber(fs) or 1
    if facing < 0 then facing = -1 else facing = 1 end
    local alive = (aliveS ~= "0")
    local g = R.ghosts[pid]
    if not alive then
        if g == nil then
-- 本端刚进对局，只收到一包"已经死了"的 pose：按这包位置补一具尸体
            if R.Count() >= R.MAX_GHOSTS then return end
            g = CreateGhost(pid, x, y, facing, "die", skin, R.unit, R.upSign)
            if g == nil then return end
            R.ghosts[pid] = g
            R.built = R.built + 1
            RLog("ghost created (dead): pid=" .. tostring(pid))
        end
        g.tx, g.ty = x, y
        g.down = true
        g.parked = false
        g.lastSeen = R.now or g.lastSeen or 0
        if g.actor ~= nil then
            g.actor.upSign = (R.upSign == -1) and -1 or 1
            g.actor.facing = facing
            g.actor.vitalsDown = true
-- 倒地动作：变了才播（pose 每 2 帧一包，重复 Play 会一直从头播）
            if g.anim ~= "die" then
                g.anim = "die"
                MCF_Invoke(g.actor.Play, g.actor, "die")
            end
        end
        return
    end
-- 复活：把倒地标记清回去，动画交给下面按这一包 pose 重新设
    if g ~= nil and g.down == true then
        g.down = false
        if g.actor ~= nil then
            g.actor.vitalsDown = false
        end
        g.anim = nil
-- 复活后强制重挂手持/护具外观：倒地期间这两样可能已经变了，
-- 不清掉缓存的话 ghost 会一直用死亡那一刻的模型，看着就是"人回来了但样子不对"。
        g.held = nil
        g.armorKey = nil
-- 死亡期间不可能在拉弓：阶段与瞄准缓存一起清掉
-- （否则复活后会挂着死前的贴图和死前瞄准的手臂角度）
        R.stageByPid[pid] = 0
        R.aimByPid[pid] = nil
        R.zeroStreak[pid] = 0
        R.liveStreak[pid] = 0
        if g.actor ~= nil then
            g.actor.drawActive = false
            ApplyGhostAim(g)
        end
        RLog("ghost revived: pid=" .. tostring(pid))
    end
    if g == nil then
        if R.Count() >= R.MAX_GHOSTS then return end
        g = CreateGhost(pid, x, y, facing, anim, skin, R.unit, R.upSign)
        if g == nil then return end
        R.ghosts[pid] = g
        R.built = R.built + 1
        RefreshArmor(g)
        RLog("ghost created: pid=" .. tostring(pid) .. " skin=" .. tostring(g.skinId))
    else
-- 皮肤变了：模型 / 贴图集合整套不同，只能销毁重建
-- （换皮肤是低频操作，重建一次的成本可以接受）
        local skinNew = Clean(skin)
        if skinNew ~= "" and skinNew ~= (g.skinId or "") then
            DestroyGhost(g)
            R.ghosts[pid] = nil
            local ng = CreateGhost(pid, x, y, facing, anim, skinNew, R.unit, R.upSign)
            if ng ~= nil then
                R.ghosts[pid] = ng
                R.built = R.built + 1
                RefreshArmor(ng)
                ApplyGhostGlint(ng, heldGlintS, armorMaskS)
                RLog("ghost rebuilt (skin change): pid=" .. tostring(pid)
                    .. " skin=" .. skinNew)
            end
            return
        end
    end
    g.tx, g.ty = x, y
    g.lastSeen = R.now or g.lastSeen or 0
-- 对方重新在线：解除停放，恢复正常的超时清理
    g.parked = false
    g.actor.upSign = (R.upSign == -1) and -1 or 1
-- "生成广播时的落点"。对方退出重进时，重建逻辑读的正是 rec.x/y，
-- 于是人被放回出生点 —— 这就是"保存的位置不正确"。
    if MCFPlayers ~= nil and type(MCFPlayers.RawRecord) == "function" then
        local okRec, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if okRec and type(rec) == "table" then
            rec.x, rec.y = x, y
            rec.facing = facing
            rec.anim = tostring(anim or rec.anim or "idle")
            rec.held = Clean(held)
-- 皮肤一并写回本地记录：R.Heal / EnsureFromRecord 重建 ghost 时才不会
-- 拿旧皮肤建一具"闪一下就换"的人。空串不覆盖（旧格式广播没有皮肤段）。
            local skinName = Clean(skin)
            if skinName ~= "" then rec.skin = skinName end
            rec.online = true
            rec.parked = false
        end
    end
-- 朝向
    if facing ~= g.actor.facing then g.actor.facing = facing end
-- 头部朝向：headS 是对方的 headWorld（世界角）；空串 = 没在瞄准
-- ghost 通过 headOverride 直接摆头，不走本地瞄准计算（见 rig/actor.lua）
    local headAngle = tonumber(headS)
    if headAngle ~= nil and headAngle == headAngle
        and headAngle > -500 and headAngle < 500 then
        g.actor.headOverride = headAngle
    else
        g.actor.headOverride = nil
    end
-- 动画：变化时才 Play（同名 Play 本身也是空操作，这里省一次调用）
    local animName = ResolveAnim(anim)
-- 从 anim 名推导"远端在举盾"
    if type(g.actor) == "table" then
        g.actor.blockActive = (type(animName) == "string"
            and animName:find("block", 1, true) ~= nil)
    end
    if animName ~= g.anim then
        g.anim = animName
        MCF_Invoke(g.actor.Play, g.actor, animName)
    else
-- ghost 没有状态机，只有"动画名字符串变化"才会重播。一次性动作
-- （挥砍 swing / 放置 place / 突刺 spear_thrust）播完会定格在末帧
-- （Tick 的 finished=true），发送端连续攻击时 animName 一直是 "swing"，
-- 对端看到的就是卡在挥砍末帧 —— 切换物品（只变 held 不变 anim）也不会解冻。
-- 这里按姿态包节拍（8 包 ≈ 0.6 秒）对"已播完的瞬间动作"强制重播。
-- 拉弓 draw / 举盾 block / 死亡 die 保持末帧才是正确姿势，不在重播白名单；
-- 循环动作（mine/walk/run 等 lp=true）永远不会 finished，天然不受影响。
        local C = nil
        if MCFActors ~= nil and MCFActors.Anim ~= nil
            and type(MCFActors.Anim.Get) == "function" then
            C = MCFActors.Anim.Get(animName)
        end
        if C ~= nil and C.lp ~= true and g.actor ~= nil
            and g.actor.finished == true
            and (animName:find("swing", 1, true) ~= nil
                or animName:find("place", 1, true) ~= nil
                or animName:find("spear_thrust", 1, true) ~= nil) then
            g.replayCount = (g.replayCount or 0) + 1
            if g.replayCount % 8 == 0 then
                MCF_Invoke(g.actor.Play, g.actor, animName, { restart = true })
            end
        end
    end
-- 手持物品：远端只发物品名，工具/武器/食物分类在本机查
    local heldItem = Clean(held)
-- 姿态包里的阶段（0..4）是周期快照，比 MCF_BowStage 事件晚一帧，只当兜底：
-- · 非 0：连续两包都是非 0、且缓存还是 0 才补抬（阶段事件漏包时弓能挂上图）。
--   收弓事件之后还会飞来一包"开弓前生成的"旧姿态，单包就信会把收弓打回去；
-- · 0：连续两包都 0 才认定收弓。事件刚把阶段抬到 1 的那一帧，姿态包里
--   还带着上一帧的 0，单包就信会把刚开始的拉弓打回去（手一抖一抖）。
    local poseStage = tonumber(stageS)
    if poseStage ~= nil then
        poseStage = math.floor(poseStage)
        if poseStage < 0 then poseStage = 0 end
        if poseStage > 4 then poseStage = 4 end
    end
    local stageChanged = false
    if poseStage == nil then
-- 旧格式没有阶段段：保持事件口径
    elseif poseStage == 0 then
        R.liveStreak[pid] = 0
        local streak = (tonumber(R.zeroStreak[pid]) or 0) + 1
        R.zeroStreak[pid] = streak
        if streak >= 2 and (tonumber(R.stageByPid[pid]) or 0) ~= 0 then
            R.stageByPid[pid] = 0
            stageChanged = true
        end
    else
        R.zeroStreak[pid] = 0
        local live = (tonumber(R.liveStreak[pid]) or 0) + 1
        R.liveStreak[pid] = live
        if live >= 2 and (tonumber(R.stageByPid[pid]) or 0) == 0 then
            R.stageByPid[pid] = poseStage
            stageChanged = true
        end
    end
    if heldItem ~= g.held then
-- 换手 = 必然已经收弓：把残留的拉弓阶段清掉，否则新物品会带着旧的阶段去挂图
-- （只在"原来确实拿着一件东西"时清：新建 ghost 的 g.held 是空串，
-- 此时 stageByPid 里可能是"阶段包比 pose 先到"留下的值，要保留）
-- ★ 例外：crossbow -> crossbow_loaded 不是换手，是同一把弩装填完成的物品
--   翻转 —— 直接置成阶段 4，贴图立刻跟上；其余变化一律清零。
        if type(g.held) == "string" and g.held ~= "" then
            if heldItem == "crossbow_loaded" then
                R.stageByPid[pid] = 4
            else
                R.stageByPid[pid] = 0
            end
        end
        g.held = heldItem
        stageChanged = true
    end
-- 阶段 / 手持任一变了就把贴图和姿势整份重挂（SetHold 内部同值会自己跳过）
    if stageChanged then ApplyBowState(g, pid) end
-- 每包全量快照：换装 / 换手持 / 附魔变化都会在下一包纠正
    ApplyGhostGlint(g, heldGlintS, armorMaskS)
end
-- 接收端：对方拉弓阶段
-- params = "pid|stage"（两段，越小越好；由 MCFPlayers.Remote.SendBowStage 发）
function R.OnBowStage(params)
    if type(params) ~= "string" then return end
    local pidS, stS = params:match("^(%d+)|(%d+)$")
    if pidS == nil then return end
    local pid = tonumber(pidS)
    local st = tonumber(stS)
    if pid == nil or pid == 0 or st == nil then return end
    if st < 0 then st = 0 end
    if st > 4 then st = 4 end
-- 自己的人物不建 ghost，也没有"自己的手持"要在这里摆
    if IsSelf(pid) then return end
-- 防御：阶段包可能比 pose 先到，会留下"还没有 ghost"的 pid 条目。
-- 正常对局最多十几个玩家，超过上限说明收到了异常广播 —— 整表清掉重来，
-- 下一次 pose / 阶段包会自然补齐（这是纯本机表现缓存，清空无副作用）。
    local stageCount = 0
    for _ in pairs(R.stageByPid) do stageCount = stageCount + 1 end
    if stageCount > R.MAX_GHOSTS * 2 and R.ghosts[pid] == nil then
        R.stageByPid = {}
        R.zeroStreak = {}
        R.liveStreak = {}
    end
    R.stageByPid[pid] = st
-- 阶段事件是"当前真值"，姿态包的两个计数从这里重新起算
    R.zeroStreak[pid] = 0
    R.liveStreak[pid] = 0
    local g = R.ghosts[pid]
    if g == nil or type(g.actor) ~= "table" then return end
-- 手里已经不是弓（pose 比阶段包先到 / 对方刚换手）：按收弓处理
    local _, _, kind = GhostHoldParts(g)
    if kind ~= "bow" then R.stageByPid[pid] = 0 end
-- 统一入口：重挂手持阶段贴图 + 重算拉弓 / 举起姿势；阶段归 0 时顺带清瞄准
    ApplyBowState(g, pid)
end
-- 接收端：对方瞄准方向（手臂持弓跟随鼠标的同步）
-- params = "pid|dx|dy"
-- dx/dy = 单位化方向 × AimDistance × 1000 的整数（相对脚底，格）
-- 约定 "pid|0|0" = 本端取消瞄准（收弓/发射/取消），手臂回动画
function R.OnBowAim(params)
    if type(params) ~= "string" then return end
    local pidS, dxS, dyS = params:match("^(%d+)|(%-?%d+)|(%-?%d+)$")
    if pidS == nil then return end
    local pid = tonumber(pidS)
    if pid == nil or pid == 0 then return end
-- 自己的人物不建 ghost：自己的手臂本来就跟着自己的鼠标
    if IsSelf(pid) then return end
    local dx = tonumber(dxS)
    local dy = tonumber(dyS)
    if dx == nil or dy == nil then return end
    if dx < -20000 or dx > 20000 or dy < -20000 or dy > 20000 then return end
    if dx == 0 and dy == 0 then
        R.aimByPid[pid] = nil
    else
-- 防御：与 stageByPid 同一套上限保护（纯表现缓存，清空无副作用）
        local n = 0
        for _ in pairs(R.aimByPid) do n = n + 1 end
        if n > R.MAX_GHOSTS * 2 and R.ghosts[pid] == nil then
            R.aimByPid = {}
        end
        R.aimByPid[pid] = { dx = dx, dy = dy }
    end
    local g = R.ghosts[pid]
    if g ~= nil then ApplyGhostAim(g) end
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.R = R
__MCF_SCOPE.RLog = RLog
__MCF_SCOPE.Clean = Clean
__MCF_SCOPE.DestroyGhost = DestroyGhost
__MCF_SCOPE.ResolveAnim = ResolveAnim
__MCF_SCOPE.MarkOffline = MarkOffline
__MCF_SCOPE.MarkParked = MarkParked
__MCF_SCOPE.RefreshArmor = RefreshArmor
__MCF_SCOPE.SyncGhostTeam = SyncGhostTeam
__MCF_SCOPE.CreateGhost = CreateGhost
__MCF_SCOPE.SyncGhostDraw = SyncGhostDraw
__MCF_SCOPE.ApplyGhostHold = ApplyGhostHold
-- 清物品分类缓存（换局时物品定义可能被重算，见 P.ClearItemCache）
function __MCF_SCOPE.ClearHoldPartCache()
    holdPartCache = {}
    return true
end
__MCF_SCOPE.ApplyGhostAim = ApplyGhostAim
-- 供 OnPark 用：停放的人已经离线，不能让他带着"正在拉弓"的阶段定格
__MCF_SCOPE.ApplyBowState = ApplyBowState
__MCF_SCOPE.IsSelf = IsSelf
