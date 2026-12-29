--  ranged/04_collision.lua —— 射弹命中检测
--  两件事：
--    ① SweepAABB：线段 vs 轴对齐盒子（slab 法），返回首次相交的 t（0..1）
--       —— 高速箭矢不能只测端点，必须测"这一子步扫过的整条线"
--    ② HitPlayer：对每个玩家取命中盒，找 t 最小的那个
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local CO = {}
__MCF_SCOPE.Collision = CO
-- 身体盒默认参数（格）；实际取值优先读 Control 的物理配置
CO.BodyHalfWidth = 0.16
CO.BodyHeight = 1.75
--  线段 vs AABB（slab 法）
--    (x0,y0)->(x1,y1) 线段；(minX,minY)-(maxX,maxY) 盒子
--    返回 t（0..1）或 nil
function CO.SweepAABB(x0, y0, x1, y1, minX, minY, maxX, maxY)
    local dx = x1 - x0
    local dy = y1 - y0
    local tmin, tmax = 0, 1
-- X 轴 slab
    if math.abs(dx) < 1e-9 then
        if x0 < minX or x0 > maxX then return nil end
    else
        local t1 = (minX - x0) / dx
        local t2 = (maxX - x0) / dx
        if t1 > t2 then t1, t2 = t2, t1 end
        if t1 > tmin then tmin = t1 end
        if t2 < tmax then tmax = t2 end
        if tmin > tmax then return nil end
    end
-- Y 轴 slab
    if math.abs(dy) < 1e-9 then
        if y0 < minY or y0 > maxY then return nil end
    else
        local t1 = (minY - y0) / dy
        local t2 = (maxY - y0) / dy
        if t1 > t2 then t1, t2 = t2, t1 end
        if t1 > tmin then tmin = t1 end
        if t2 < tmax then tmax = t2 end
        if tmin > tmax then return nil end
    end
    if tmin < 0 then return nil end
    if tmin > 1 then return nil end
    return tmin
end
--  玩家命中盒（世界单位）
--    actor 的 x/y 是脚底中心；盒子从脚底往上 bodyHeight 格，左右各 halfW 格
function CO.PlayerBox(actor)
    if type(actor) ~= "table" then return nil end
    local ax = tonumber(actor.x)
    local ay = tonumber(actor.y)
    if ax == nil or ay == nil then return nil end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    local halfW = CO.BodyHalfWidth * cell
    local height = CO.BodyHeight * cell
    local up = 1
    if type(__MCF_SCOPE.Physics) == "table"
        and type(__MCF_SCOPE.Physics.UpSign) == "function" then
        up = __MCF_SCOPE.Physics.UpSign()
    end
-- 脚底 -> 头顶：up > 0 时头顶 y 更大；up < 0 时反过来
    local y0 = ay
    local y1 = ay + up * height
    local minY = math.min(y0, y1)
    local maxY = math.max(y0, y1)
    return {
        minX = ax - halfW, maxX = ax + halfW,
        minY = minY, maxY = maxY,
        x = ax, y = ay,
    }
end
--  取一名玩家的引擎队伍号（唯一入口）
--  ★ 为什么需要这一层：候选目标有两个来源 —— 本机 actor 快照（Actors.List）
--  和共同记录（data.mcfPlayers.byId）。前者历史上没带 teamId（见
--  modules/players/script/02_world.lua 的 Actors.List），于是 team 恒为 nil，
--  下面 Hostile 拿到 teamB=nil 直接 return false（"不算敌对"）—— 结论就是
--  "弓箭打不到任何人"；可 FriendlyFire 当年被写成 true，绕过了整段判定，
--  真实表现反过来变成"谁都能打，包括队友"。
--  现在：actor 上没队伍就回查共同记录，两边任一给出都算；都拿不到才放弃。
local function TeamOf(pid, team)
    local t = tonumber(team)
    if t ~= nil and t > 0 then return t end
    pid = tonumber(pid)
    if pid == nil then return nil end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table"
        or type(data.mcfPlayers.byId) ~= "table" then
        return nil
    end
    local rec = data.mcfPlayers.byId[tostring(pid)]
    if type(rec) ~= "table" then return nil end
    t = tonumber(rec.teamId)
    if t ~= nil and t > 0 then return t end
    return nil
end
--  收集本局所有可命中的玩家
--  ★ 队友不进球 → 箭穿过去（不结算、不销毁），这是"同队穿透"的实现方式：
--  命中表里没有他，04 的 SweepAABB 自然扫不到，箭继续往飞。
--  ★ 只对**造成伤害**的射弹做友军过滤：末影珍珠 / 火焰弹 / 扔出的 TNT 的
--  rec.damage 都是 0，命中钩子（onHitPlayer）才是它们真正的效果（传送 / 爆炸）。
--  把它们也过滤掉会顺手改坏"把珍珠扔给队友完成救援"这类用法，
--  而且爆炸本来就是不分敌我的（见 scripts/explosion.lua），过滤了也没意义。
local function CollectTargets(rec)
    local out = {}
    local seen = {}
--  ★ 维度隔离（与近战 ghost 的 GhostOnLocalDim 同口径）：
--  只打"和本机当前视图同一维度"的目标，否则人在末地能被主世界的箭射中。
--  local 必须先声明再使用：02_remote.lua 曾因声明顺序把这类函数编译成
--  全局查找，整条索敌链路静默失效（log.txt [MCF.Invoke] 行可查）。
    local function SameDim(r)
--  ★ 以射弹自己的维度为准（rec.dim = 发射瞬间的维度盖章）：发射者射完箭
--  就穿门回主世界时，箭仍按出发维度结算，不会把别的维度的人拽进命中表。
--  老记录没有 dim 字段时退回本机维度（与旧行为一致）。
        local arrowDim = math.floor(tonumber(rec and rec.dim) or -1)
        if arrowDim < 0 then
            arrowDim = 0
            if Dim ~= nil and type(Dim.LocalIndex) == "function" then
                arrowDim = math.floor(tonumber(Dim.LocalIndex()) or 0)
            end
        end
        return math.floor(tonumber(r and r.worldIndex or 0) or 0) == arrowDim
    end
--  这一支射弹会不会真的"打到人掉血"：只有它才受友伤开关约束
    local dealsDamage = (tonumber(rec.damage) or 0) > 0
    local function Add(pid, x, y, team)
        pid = tonumber(pid)
        if pid == nil or seen[pid] then return end
-- 自己射出的箭永远不打自己（与友伤开关无关）
        if pid == tonumber(rec.owner) then return end
        local cfg = PJ.RangedCfg()
        local friendly = (cfg ~= nil) and (cfg.FriendlyFire == true) or false
        if dealsDamage and not friendly then
--  敌我判定统一走模式层：饥饿游戏按 8 阵营，其余按引擎同一边。
--  射弹记的是**发射者**的队伍，所以这里也要给发射者的 playerId。
            local myTeam = tonumber(rec.team) or 0
--  ★ 发射者队伍拿不到时（老箭记录 / 中途加入的远端箭）回查共同记录：
--  myTeam <= 0 会让 mode.Hostile 直接判"非敌对"，箭就谁也打不到了。
            if myTeam <= 0 then
                myTeam = tonumber(TeamOf(rec.owner, nil)) or 0
            end
            local theirTeam = TeamOf(pid, team)
            local a, b = myTeam, tonumber(theirTeam)
            local hostile
            if a > 0 and b ~= nil and b > 0 then
--  两队都拿得到：正常判定（这也是起床战争 / 常规对局的唯一路径）
                if type(Grid) == "table" and type(Grid.Mode) == "table"
                    and type(Grid.Mode.Hostile) == "function" then
                    local okH, got = MCF_Invoke(Grid.Mode.Hostile, rec.owner, a, pid, b)
                    if okH and type(got) == "boolean" then hostile = got end
                end
--  模式层不可用：退回"同一边 = 友好"（与 V.SameSide / mode.lua 同口径）。
--  ★ 这里必须用 % MAX_SIDES 而不是 ==：1 和 101 是同一阵营的两支队伍。
                if hostile == nil then
                    local sides = tonumber(MAX_SIDES) or 100
                    hostile = (math.floor(a) % sides) ~= (math.floor(b) % sides)
                end
            else
--  队伍信息不全（引擎没给 teamId，且共同记录里也没有）：
--  这种情况下**判不出队友**，只能二选一 ——
--  · false = 一律穿过：弓会变成"打不到任何人"，而且没有任何报错，
--    玩家只会觉得"弓箭坏了"，几乎无法定位；
--  · true  = 一律放行：退回改动前的行为，最坏是这一局的友伤没修好。
--  选 true，并写一条日志把这种局面暴露出来（只写一次）。
--  ★ 走 LogToFile 而不是 PJ.Warn：后者经 Grid.Utils.ErrorRate 会强制弹红字上屏，
--  这只是个"判定信息不全"的诊断，不该打断玩家。
                hostile = true
                if CO.teamWarned ~= true then
                    CO.teamWarned = true
                    if type(LogToFile) == "function" then
                        MCF_Invoke(LogToFile,
                            "[MCF.Ranged] arrow friendly-fire: team id unavailable (owner="
                            .. tostring(rec.owner) .. " target=" .. tostring(pid)
                            .. "); friendly pass-through disabled for this match")
                    end
                end
            end
            if not hostile then return end
        end
        seen[pid] = true
        out[#out + 1] = { pid = pid, x = x, y = y }
    end
--  ★ 候选只取**共同记录**（data.mcfPlayers.byId），不再读本机 actor 快照。
--  为什么：本机 actor 位置是本机实时值，各端不同；同一支箭在发射端和远端
--  会得到不同的命中结论，命中表 rec.hitPlayers 与销毁时点随之分叉 ——
--  这是"箭在别人屏幕上穿身而过 / 在本机却掉血"的根因（同步规范 §7.6）。
--  共同记录是被姿态包广播过、各端逐字一致的坐标，命中结论必然一致。
--  代价是判定最多滞后一次姿态广播（约 2 帧）：宁可人人都慢一点，也不能各算各的。
--  ② 只收录与本机同维度的记录：按 pid 升序走，保证"同一交点取谁"在各端一致。
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        local ids = {}
        local pid
        for pid in pairs(data.mcfPlayers.byId) do
            local n = tonumber(pid)
            if n ~= nil then ids[#ids + 1] = n end
        end
-- 显式排序而不是 pairs：pairs 的顺序两端不同，同距目标会各挑各的
        table.sort(ids)
        for i = 1, #ids do
            local r = data.mcfPlayers.byId[tostring(ids[i])]
            if type(r) == "table" and SameDim(r)
                and type(r.vitals) == "table"
                and r.vitals.dead ~= true and (tonumber(r.vitals.hp) or 0) > 0 then
                Add(ids[i], r.x, r.y, r.teamId)
            end
        end
    end
    return out
end
--  命中检测：线段 (x0,y0)->(x1,y1) 上最近的玩家
--  返回 { pid=, t=, x=, y= } 或 nil
function CO.HitPlayer(rec, x0, y0, x1, y1, frame)
    if rec == nil then return nil end
    if type(x0) ~= "number" or type(x1) ~= "number" then return nil end
    local targets = CollectTargets(rec)
    if #targets < 1 then return nil end
    local radius = (tonumber(rec.hitRadius) or 0.18)
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    local pad = radius * cell
    local best = nil
    for i = 1, #targets do
        local t = targets[i]
        local box = CO.PlayerBox(t)
        if box ~= nil then
-- 命中半径：把玩家盒向外扩 pad，等价于"箭矢有粗细"
            local tt = CO.SweepAABB(x0, y0, x1, y1,
                box.minX - pad, box.minY - pad, box.maxX + pad, box.maxY + pad)
            if tt ~= nil then
-- ★ 同一交点按 pid 定序：两端的目标顺序若有差池，也必须挑到同一个人，
--   否则 hitPlayers 会写入不同的 pid（共同状态分叉）。
                if best == nil or tt < best.t or (tt == best.t and t.pid < best.pid) then
                    best = {
                        pid = t.pid,
                        t = tt,
                        x = x0 + (x1 - x0) * tt,
                        y = y0 + (y1 - y0) * tt,
                    }
                end
            end
        end
    end
-- 已经命中过的玩家（穿透箭）不再重复结算
    if best ~= nil and type(rec.hitPlayers) == "table" and rec.hitPlayers[best.pid] then
        return nil
    end
    return best
end
-- 记账「这一箭已经命中过这名玩家」：由物理层在真正消费这次命中时调用。
-- 不能在 HitPlayer 里顺手写 —— 同一子步里动物更近时这名玩家并没有被命中，
-- 提前记账会让他在后续子步里恒返回 nil，这一箭永远打不到他。
function CO.MarkPlayerHit(rec, pid)
    if rec == nil or pid == nil then return end
    if type(rec.hitPlayers) ~= "table" then rec.hitPlayers = {} end
    rec.hitPlayers[pid] = true
end
--  生物命中盒：脚底中心 + 体高 / 半宽（格）；体高取最终皮肤身高，最低保留一格。
CO.MobHalfWidth = 0.45
CO.MobHeight = 1.0
function CO.MobBox(rec)
    if type(rec) ~= "table" then return nil end
    local ax, ay = tonumber(rec.x), tonumber(rec.y)
    if ax == nil or ay == nil then return nil end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    local halfW = CO.MobHalfWidth * cell
    local height = CO.MobHeight * cell
    if type(MCFMob) == "table" and type(MCFMob.BodyHeight) == "function" then
        local okH, h = MCF_Invoke(MCFMob.BodyHeight, rec)
        h = okH and tonumber(h) or nil
        if h ~= nil and h > CO.MobHeight then height = h * cell end
    end
    local up = 1
    if type(__MCF_SCOPE.Physics) == "table"
        and type(__MCF_SCOPE.Physics.UpSign) == "function" then
        up = __MCF_SCOPE.Physics.UpSign()
    end
    local y0 = ay
    local y1 = ay + up * height
    return {
        minX = ax - halfW, maxX = ax + halfW,
        minY = math.min(y0, y1), maxY = math.max(y0, y1),
        x = ax, y = ay,
    }
end
--  命中检测：线段 (x0,y0)->(x1,y1) 上最近的生物（动物 / 怪物）
--  返回 { mob=id, t=, x=, y= } 或 nil
--  维度口径与打人一致：按射弹自己的 dim 盖章比，缺省退回 0。
--  ★ 怪物射出的箭（rec.mobShot）不撞怪物：箭是从它自己胸口生成的，
--    不排除的话第一帧就会"命中自己"，骷髅当场把自己射死。
function CO.HitMob(rec, x0, y0, x1, y1)
    if rec == nil then return nil end
    if type(x0) ~= "number" or type(x1) ~= "number" then return nil end
    if type(MCFMob) ~= "table" or type(MCFMob.ListAlive) ~= "function" then return nil end
    local okList, list = MCF_Invoke(MCFMob.ListAlive)
    if not okList or type(list) ~= "table" or #list < 1 then return nil end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    local pad = (tonumber(rec.hitRadius) or 0.18) * cell
    local arrowDim = math.floor(tonumber(rec.dim) or 0)
    local fromMob = rec.mobShot == true
    if type(rec.hitMobs) ~= "table" then rec.hitMobs = {} end
    local best = nil
    for i = 1, #list do
        local m = list[i]
        local hittable
        if type(MCFMob.IsHittable) == "function" then
            hittable = MCFMob.IsHittable(m, fromMob) == true
        else
            hittable = (m ~= nil) and m.alive == true
                and (m.tag == "animal" or (m.tag == "monster" and not fromMob))
        end
        if fromMob and m.id == rec.mobId then
            hittable = false
        end
        if not fromMob and hittable and m.def == "iron_golem"
            and type(MCFGolem) == "table" and type(MCFGolem.IsPlayerDamageImmune) == "function" then
            local okImm, immune = MCF_Invoke(MCFGolem.IsPlayerDamageImmune)
            if okImm and immune == true then hittable = false end
        end
        if hittable then
            local mDim = math.floor(tonumber(m.dim) or 0)
            if mDim == arrowDim then
                local box = CO.MobBox(m)
                if box ~= nil then
                    local tt = CO.SweepAABB(x0, y0, x1, y1,
                        box.minX - pad, box.minY - pad, box.maxX + pad, box.maxY + pad)
                    if tt ~= nil then
                        if best == nil or tt < best.t then
                            best = {
                                mob = m.id,
                                t = tt,
                                x = x0 + (x1 - x0) * tt,
                                y = y0 + (y1 - y0) * tt,
                            }
                        end
                    end
                end
            end
        end
    end
-- 已经命中过的动物（穿透箭）不再重复结算
    if best ~= nil and type(rec.hitMobs) == "table" and rec.hitMobs[best.mob] then
        return nil
    end
    return best
end
-- 记账「这一箭已经命中过这只生物」：同 MarkPlayerHit，由物理层在消费命中时调用。
function CO.MarkMobHit(rec, mobId)
    if rec == nil or mobId == nil then return end
    if type(rec.hitMobs) ~= "table" then rec.hitMobs = {} end
    rec.hitMobs[mobId] = true
end
