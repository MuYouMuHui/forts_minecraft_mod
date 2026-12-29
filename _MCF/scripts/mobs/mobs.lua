--  scripts/mobs/mobs.lua —— 通用生物模块（村民 / 守卫 / 以后任何 NPC）
--
--  设计目标（需求：封装生物模块，快速注册动画与部件，提供生成接口，
--  支持自动锁定并攻击玩家、设置所属队伍、穿戴护甲）：
--    · 模型层直接复用玩家的分段骨架（MCFActors.Skin + MCFActors.Actor），
--      所以"注册一个生物"= 注册一个皮肤 + 填一张属性表，不用再写渲染代码；
--    · 共享状态全部落在 data.mcfMobs（共同 data），只在本文件的 Update(frame)
--      这个共同物理帧里推进 —— 位置 / 朝向 / 血量 / 目标 / 攻击冷却各端一致；
--    · 生物是实体：重力 / 落地 / 台阶 / 半格方块 / 卡模纠正与玩家同一套规则，
--      固定 1/25 秒步长、按自己的维度读权威地形，各端结果逐位一致；
--    · Draw 只读 data，只做本机表现（建特效、摆姿态），绝不写共享状态；
--      只画"和本机视图同一个维度"的生物，切维度不会把别处的生物留在画面上；
--    · 行为表：RegisterBehavior 注册"行为方式"（idle / wander / hostile / 村民交易），
--      RegisterHostile 快速登记敌对实体，Attack 统一处理挥砍动画与出刀帧；
--    · 交易：rec.trades 在生成时固定，单项缺货由 RefillTrades 按帧补货。
--
--  和玩家的关系：
--    · 玩家有自己的 actors 表；生物是独立的一套，互不干扰。
--    · 攻击伤害只由"被攻击者那一端"结算（HurtLocal），避免多端重复扣血。
MCFMob = MCFMob or {}
local M = MCFMob
M.defs = {}      -- defId -> 属性表
M.behaviors = {} -- 行为注册表：名字 -> fn(rec, def, env)
M.views = {}     -- mobId -> { actor = , anim = , armorKey = }（本机表现）
M.skinCache = {} -- mobId -> 已装配皮肤 id（本机缓存，脚本重载后自动失效）
M.spawnSeq = 0   -- 生物编号计数器（写入共享 data，保证各端一致）
--  注册一种行为：fn(rec, def, env) 在共同物理帧推进 rec 的位置 / 朝向 / 动画
--  env = { frame = 物理帧号, unit = 一格世界单位,
--          nearest = 取最近敌对玩家的函数, nearestAny = 取最近玩家的函数（不看队伍） }
function M.RegisterBehavior(name, fn)
    if type(name) ~= "string" or name == "" or type(fn) ~= "function" then return false end
    M.behaviors[name] = fn
    return true
end
function M.Behavior(name)
    return M.behaviors[tostring(name or "")]
end
local ANCHOR = nil
--  小工具
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = tonumber(Grid.Grid.cellSize)
        if n ~= nil and n > 0 then return n end
    end
    return 128
end
local function UpSign()
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    if up == 0 then up = 1 end
    return up
end
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
--  皮肤注册：把"部件 + 特效"直接交给 MCFActors.Skin
--  def = { id, height, canvasPx, parts = { name = { ... } }, order, drawOrder }
--  返回 skinId（注册失败返回 nil）
function M.RegisterSkin(id, def)
    if type(id) ~= "string" or id == "" then return nil end
    if type(def) ~= "table" then return nil end
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table" then return nil end
    local skinDef = {}
    for k, v in pairs(def) do skinDef[k] = v end
    skinDef.id = id
    skinDef.name = def.name or id
    local out = MCFActors.Skin.Register(skinDef)
    if out == nil then
        LogBoth("mob skin register failed: " .. tostring(id),
            L"[MCF] 生物皮肤注册失败: ", tostring(id))
        return nil
    end
    return id
end
--  注册一段动画（"快速注册动画"的入口）
--  def 的格式与 scripts/anim/*.lua 里的一致（frames / length / loop / events…）；
--  注册完立刻编译进 MCFActors.Anim 注册表，生物的 anims 表就能直接引用这个名字。
function M.RegisterAnim(name, def)
    if type(name) ~= "string" or name == "" or type(def) ~= "table" then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.Anim) ~= "table" then return false end
    local A = MCFActors.Anim
    if type(A.Compile) ~= "function" then return false end
    MCFActors.Defs = MCFActors.Defs or {}
    MCFActors.Defs[name] = def
    local C = A.Compile(def)
    if C == nil then return false end
    C.n = name
    A.reg = A.reg or {}
    A.reg[name] = C
    return true
end
--  注册一种生物
--  def = {
--    name = 显示名, skin = 皮肤 id（分段部件）,
--    hp = 最大血量, team = 默认队伍(nil = 中立),
--    hostile = 是否主动攻击玩家, speed = 格/秒, aggroRange = 索敌半径(格),
--    attackRange = 攻击距离(格), attackDamage = 伤害, attackCooldown = 攻击间隔(帧),
--    armor = { head=, chest=, legs=, feet= } 护甲材质（可空）,
--    anims = { idle=, walk=, run=, attack=, die= },
--  }
function M.Register(id, def)
    if type(id) ~= "string" or id == "" then return nil end
    if type(def) ~= "table" then return nil end
    local anims = (type(def.anims) == "table") and def.anims or {}
    local out = {
        id = id,
        name = def.name or id,
        skin = def.skin or def.skinId,
        hp = math.max(1, Num(def.hp, 20)),
        team = tonumber(def.team),
        hostile = def.hostile == true,
        speed = math.max(0, Num(def.speed, 0)),
        aggroRange = math.max(0, Num(def.aggroRange, 0)),
        attackRange = math.max(0, Num(def.attackRange, 1.5)),
        attackDamage = math.max(0, Num(def.attackDamage, 0)),
        attackCooldown = math.max(1, math.floor(Num(def.attackCooldown, 25))),
        --  巡逻半径（格）：追击时不会离开出生点太远，避免走出岛面悬空
        roamRange = math.max(0, Num(def.roamRange, 6)),
        --  下坡上限（格）：走到边缘时前方落差超过它就不迈，等于"看到深坑绕开"
        --  0 = 只走一格台阶（旧行为），村民按 5 格配置
        stepDownCells = math.max(0, Num(def.stepDownCells, 1.05)),
        armor = (type(def.armor) == "table") and def.armor or nil,
        wander = def.wander == true,
        --  行为名：默认按 hostile / wander / idle 推断；村民等实体可注册新行为
        behavior = def.behavior or (def.hostile and "hostile" or (def.wander and "wander" or "idle")),
        --  可交互实体（右键开面板）；村民会在 opts.trades 里带固定交易表
        tradeable = def.tradeable == true,
        --  衣服样式 / 职业：村民靠这两个标记拼皮肤（见 villager_skin.lua），
        --  其它生物留空，直接用 skin 指定的现成模型
        style = def.style,
        work = def.work,
        anims = {
            idle = anims.idle or "idle",
            walk = anims.walk or "walk",
            run = anims.run or "run",
            attack = anims.attack or "swing",
            die = anims.die or "die",
-- 骷髅专用：bowdraw = 抬手到满弓并保持（拉弓期间播它），
-- bowrelease = 放箭后收臂。缺省 nil，行为层自己回落 attack。
            bowdraw = anims.bowdraw,
            bowrelease = anims.bowrelease,
        },
        --  掉落表：{ { item =, min =, max = }, ... }。
        --  只由 Update 末尾的掉落轮读；数量按 rec.seq 确定性取，
        --  绝不用 math.random（各端必须掉出一模一样的东西）。
        loot = (type(def.loot) == "table") and def.loot or nil,
        --  能爬墙（蜘蛛）：StepPhysicsIn 贴着墙时改给持续向上的速度
        climb = def.climb == true,
        --  爬墙速度（格/秒）：缺省 1.2，比走路慢，看得出在"爬"
        climbSpeed = tonumber(def.climbSpeed),
    }
    M.defs[id] = out
    return out
end
function M.Def(id)
    return M.defs[tostring(id or "")]
end
--  注册主动攻击型实体：hostile 行为 + 攻击参数（行为可用 RegisterBehavior 覆盖）
function M.RegisterHostile(id, def)
    if type(def) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(def) do out[k] = v end
    out.hostile = true
    out.behavior = def.behavior or "hostile"
    return M.Register(id, out)
end
--  共享状态：data.mcfMobs = { seq = 编号, list = { [id] = rec } }
local function Shared(create)
    if type(data) ~= "table" then return nil end
    local box = data.mcfMobs
    if type(box) ~= "table" then
        if create ~= true then return nil end
        box = { seq = 0, list = {} }
        data.mcfMobs = box
    end
    if type(box.list) ~= "table" then
        if create ~= true then return nil end
        box.list = {}
    end
    return box
end
--  生成一只生物（共同物理帧里调用；x/y 是世界坐标，脚底中心）
--  opts = { team =, armor =, hostile =, facing =, hp = }
--  返回 rec（共享记录），失败返回 nil
function M.Spawn(defId, x, y, opts)
    local def = M.Def(defId)
    if def == nil then return nil end
    local box = Shared(true)
    if box == nil then return nil end
    opts = opts or {}
    box.seq = math.floor(Num(box.seq, 0)) + 1
    local id = "mob_" .. tostring(box.seq)
    local seqNum = box.seq
    local rec = {
        id = id,
        seq = seqNum,
        def = def.id,
        --  皮肤可逐只覆盖（村民按职业换腰带颜色）
        skin = opts.skin or def.skin,
        team = tonumber(opts.team) or def.team,
        behavior = opts.behavior or def.behavior,
        x = Num(x, 0),
        y = Num(y, 0),
        homeX = Num(x, 0),
        homeY = Num(y, 0),
        facing = (tonumber(opts.facing) == -1) and -1 or 1,
        hp = math.max(1, Num(opts.hp, def.hp)),
        maxHp = math.max(1, Num(opts.hp, def.hp)),
        armor = (type(opts.armor) == "table") and opts.armor or def.armor,
        hostile = (opts.hostile ~= nil) and (opts.hostile == true) or def.hostile,
        alive = true,
        target = nil,
        cd = 0,
        anim = "idle",
        wanderT = 0,
        --  trades：生成时固定下来的交易表（只有可交互实体才有）
        trades = (type(opts.trades) == "table") and opts.trades or nil,
        profession = opts.profession,
        --  衣服样式 / 职业：村民皮肤的叠加标记，空表示不叠加那一层
        style = opts.style or def.style,
        work = opts.work or def.work,
        --  srcKey：结构生成去重键，重进 / 重复回调不会刷出第二只
        srcKey = opts.srcKey,
        --  dim：所在维度索引（默认主世界 0），决定物理读哪一维的方块表、交互与渲染的隔离
        dim = math.floor(Num(opts.dim, 0)),
        --  vy / grounded：实体物理的竖直速度与落地状态（共同 data，各端同帧推进）
        vy = 0,
        grounded = true,
        --  tag：调用方自定义标记（商店村民记"第几号商店"，守卫记"守哪座岛"）
        tag = opts.tag,
        spawnFrame = tonumber(data.mcfFrame) or 0,
    }
    box.list[id] = rec
    return rec
end
--  皮肤 id 是否仍在注册表里：脚本重载会清空注册表，旧缓存必须作废
local function SkinAlive(id)
    if type(id) ~= "string" or id == "" then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table" then return false end
    return MCFActors.Skin.Get(id) ~= nil
end
--  解析一只生物最终该用哪份皮肤。
--  村民按 (衣服样式, 职业) 现装配；装配失败逐级退到基础村民模型，最后才交默认模型。
function M.SkinFor(rec)
    if type(rec) ~= "table" then return nil end
    local key = tostring(rec.id or "")
    local cached = M.skinCache[key]
    if SkinAlive(cached) and (rec.style ~= nil or rec.work ~= nil or cached == rec.skin) then return cached end
    local def = M.Def(rec.def)
    local style = rec.style or ((def ~= nil) and def.style or nil)
    local work = rec.work or ((def ~= nil) and def.work or nil)
    local id = nil
    if style ~= nil or work ~= nil then
        if type(MCFVillagerSkin) == "table" and type(MCFVillagerSkin.Ensure) == "function" then
            local ok, got = pcall(MCFVillagerSkin.Ensure, style, work)
            if ok and type(got) == "string" then id = got end
        end
    end
-- 逐级兜底：本只装配 -> def.skin 标记 -> 基础村民模型 -> 默认模型
    if not SkinAlive(id) then id = rec.skin or ((def ~= nil) and def.skin or nil) end
    if not SkinAlive(id) and type(MCFVillagerSkin) == "table"
        and type(MCFVillagerSkin.EnsureBase) == "function" then
        local okBase, base = pcall(MCFVillagerSkin.EnsureBase)
        if okBase and type(base) == "string" then id = base end
    end
    if not SkinAlive(id) then
        M.skinCache[key] = nil
        return id
    end
    M.skinCache[key] = id
    return id
end
--  移除一只生物（只删共享记录，表现层在 Draw 里自行回收）
function M.Despawn(id)
    local box = Shared(false)
    if box == nil then return false end
    box.list[tostring(id)] = nil
    return true
end
--  按生物记录 id 排序遍历（各端顺序一致，AI 结算不会因为 pairs 顺序不同而分叉）
function M.Sorted()
    local box = Shared(false)
    local out = {}
    if box == nil then return out end
    for id in pairs(box.list) do out[#out + 1] = id end
    table.sort(out)
    return out, box
end
--  队伍判定：nil 队伍 = 中立（谁都打）；否则同队不打
local function SameTeam(a, b)
    if a == nil or b == nil then return false end
    return tonumber(a) == tonumber(b)
end
--  尸体名单：共享玩家记录（data.mcfPlayers.byId）里没有存活字段 —— 死人和活人
--  用的是同一条记录（死亡状态存在玩家的 vitals 里），所以只能问花名册。
--  MCFPlayers.Roster() 的条目才有 alive(1/0)，这是全模块唯一可靠的"谁还活着"。
--  每帧最多算一次：所有生物的索敌共用同一份名单，不按只数重复遍历。
local function CollectDead()
    local set = {}
    if type(MCFPlayers) == "table" and type(MCFPlayers.Roster) == "function" then
        local ok, list = MCF_Invoke(MCFPlayers.Roster)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local e = list[i]
--  只认"明确写着死"的：alive 为 nil 的条目（假人 / 未同步）仍按活人算，
--  否则测试用的假人会突然变成不可索敌。
                if type(e) == "table" and (e.alive == 0 or e.alive == false) then
                    local pid = tonumber(e.playerId)
                    if pid ~= nil then set[pid] = true end
                end
            end
        end
    end
    return set
end
local deadFrame, deadSet = -1, nil
local function DeadThisFrame(frame)
    if frame == nil then return CollectDead() end
    local f = math.floor(Num(frame, 0))
    if deadSet ~= nil and deadFrame == f then return deadSet end
    deadFrame, deadSet = f, CollectDead()
    return deadSet
end
-- 血月筑城模式：怪物索敌范围无限（全图追踪玩家）
function M.IsInfiniteAggro()
    if type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Is) == "function" then
        local ok, isBloodmoon = pcall(Grid.Mode.Is, "bloodmoon")
        if ok and isBloodmoon == true then return true end
    end
    return false
end
--  两点之间是否被实心方块挡住（DDA 逐格走线，终点格不算遮挡；网格未就绪时放行）
function M.HasSight(rec, px, py, unit)
    if type(rec) ~= "table" then return false end
    px, py = tonumber(px), tonumber(py)
    if px == nil or py == nil or px ~= px or py ~= py then return false end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table"
        or type(Grid.Grid.CellFromWorld) ~= "function" or type(Grid.Grid.InRange) ~= "function"
        or type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function"
        or tonumber(Grid.Grid.cellSize) == nil or tonumber(Grid.Grid.originX) == nil
        or tonumber(Grid.Grid.originY) == nil then
        return true
    end
    unit = tonumber(unit) or CellSize()
    local cell = tonumber(Grid.Grid.cellSize)
    local ox, oy = tonumber(Grid.Grid.originX), tonumber(Grid.Grid.originY)
    if cell == nil or cell <= 0 or ox == nil or oy == nil then return true end
    local up = UpSign()
    local x0 = tonumber(rec.x) or 0
    local y0 = (tonumber(rec.y) or 0) + up * 1.1 * unit
    local x1, y1 = px, py + up * 1.0 * unit
    local col0, row0 = Grid.Grid.CellFromWorld(x0, y0)
    local col1, row1 = Grid.Grid.CellFromWorld(x1, y1)
    if col0 == nil or row0 == nil or col1 == nil or row1 == nil then return true end
    if col0 == col1 and row0 == row1 then return true end
    local dx, dy = x1 - x0, y1 - y0
    local stepC = (dx > 0) and 1 or ((dx < 0) and -1 or 0)
    local stepR = (dy > 0) and 1 or ((dy < 0) and -1 or 0)
    local tMaxC, tMaxR, tDeltaC, tDeltaR
    if stepC ~= 0 then
        local edge = ox + (col0 + ((stepC > 0) and 1 or 0)) * cell
        tMaxC = (edge - x0) / dx
        tDeltaC = math.abs(cell / dx)
    else
        tMaxC, tDeltaC = math.huge, math.huge
    end
    if stepR ~= 0 then
        local edge = oy + (row0 + ((stepR > 0) and 1 or 0)) * cell
        tMaxR = (edge - y0) / dy
        tDeltaR = math.abs(cell / dy)
    else
        tMaxR, tDeltaR = math.huge, math.huge
    end
    local col, row = col0, row0
    for _ = 1, 512 do
        if tMaxC < tMaxR then
            if tMaxC > 1 then break end
            col = col + stepC
            tMaxC = tMaxC + tDeltaC
        elseif tMaxR < math.huge then
            if tMaxR > 1 then break end
            row = row + stepR
            tMaxR = tMaxR + tDeltaR
        else
            break
        end
        if col == col1 and row == row1 then break end
        if Grid.Grid.InRange(col, row) and Blocks.IsSolid(col, row) then return false end
    end
    return true
end
--  找最近的玩家（读共享玩家记录里的坐标），返回 pid, x, y
--  ignoreTeam = true 时不看队伍：村民转向只看"谁离得近"，
--  否则同队玩家（也就是来买东西的那位）永远选不中。
--  requireSight = true 时只选中间没有实心方块遮挡的玩家（怪物追击用）。
local function NearestPlayerOf(rec, def, ignoreTeam, frame, requireSight)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    local dead = DeadThisFrame(frame)
    local unit = CellSize()
    local reach = math.huge
    if def.aggroRange > 0 and not M.IsInfiniteAggro() then
        reach = def.aggroRange * unit
    end
    local bestPid, bestX, bestY, bestD = nil, nil, nil, reach * reach
    --  排序后再比：pairs 的遍历顺序在两端可能不同，遇到等距目标会选出不同的人
    local keys = {}
    for key in pairs(byId) do keys[#keys + 1] = key end
    table.sort(keys)
    for i = 1, #keys do
        local p = byId[keys[i]]
        local pid = (type(p) == "table") and (tonumber(p.id) or tonumber(keys[i])) or nil
        if type(p) == "table" and p.online == true and p.dead ~= true
            and pid ~= nil and dead[pid] ~= true
            and (tonumber(p.worldIndex) or 0) == M.DimOf(rec) then
            local px, py = tonumber(p.x), tonumber(p.y)
            if px ~= nil and py ~= nil
                and (ignoreTeam == true or not SameTeam(rec.team, p.teamId)) then
                local dx, dy = px - rec.x, py - rec.y
                local d2 = dx * dx + dy * dy
                if d2 <= bestD and (requireSight ~= true or M.HasSight(rec, px, py, unit)) then
                    bestPid, bestX, bestY, bestD = pid, px, py, d2
                end
            end
        end
    end
    return bestPid, bestX, bestY
end
local function NearestPlayer(rec, def, frame)
    return NearestPlayerOf(rec, def, false, frame)
end
M.NearestPlayer = NearestPlayer
local function ApplyGolemMeleeHits()
    local ids, box = M.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if type(rec) == "table" and rec.alive == true and rec.targetMob ~= nil and rec.attackFrame ~= nil
            and rec.lastGolemMeleeFrame ~= rec.attackFrame
            and (rec.tag == "monster" or (type(rec.tag) == "string" and string.sub(rec.tag, 1, 3) == "bm_")) then
            rec.lastGolemMeleeFrame = rec.attackFrame
            local target = M.Get(rec.targetMob)
            local def = M.Def(rec.def)
            if type(target) == "table" and target.alive == true and target.def == "iron_golem"
                and def ~= nil and tonumber(def.attackDamage) > 0 then
                local unit = CellSize()
                local dy = math.abs((tonumber(target.y) or rec.y) - rec.y)
                local reach = (tonumber(def.attackRange) or 1.15) + 0.4
                if math.abs(target.x - rec.x) <= reach * unit and dy <= unit * 2.2
                    and (rec.facing == 1 and target.x >= rec.x - unit * 0.3 or rec.facing == -1 and target.x <= rec.x + unit * 0.3) then
                    M.ApplyHit(target.id, math.max(1, math.floor(def.attackDamage)), rec.facing, false, false, -1)
                end
            end
        end
    end
end
local function NearestVisiblePlayer(rec, def, frame)
    return NearestPlayerOf(rec, def, false, frame, true)
end
M.NearestVisiblePlayer = NearestVisiblePlayer
local function NearestHostileTarget(rec, def, frame)
    local pid, px, py = NearestVisiblePlayer(rec, def, frame)
    local bestX, bestY, bestId = px, py, pid
    local bestD = (px ~= nil and py ~= nil) and ((px - rec.x) * (px - rec.x) + (py - rec.y) * (py - rec.y)) or math.huge
    local range = (def ~= nil and tonumber(def.aggroRange) or 16) * CellSize()
    if range <= 0 then range = 16 * CellSize() end
    local ids, box = M.Sorted()
    for i = 1, #ids do
        local m = box.list[ids[i]]
        if type(m) == "table" and m.alive == true and m.def == "iron_golem" and M.DimOf(m) == M.DimOf(rec) then
            local mx, my = tonumber(m.x), tonumber(m.y)
            if mx ~= nil and my ~= nil then
                local dx, dy = mx - rec.x, my - rec.y
                local d2 = dx * dx + dy * dy
                if d2 <= bestD and d2 <= range * range and M.HasSight(rec, mx, my, CellSize()) then
                    bestD, bestX, bestY, bestId = d2, mx, my, m.id
                end
            end
        end
    end
    return bestId, bestX, bestY
end
M.NearestHostile = NearestHostileTarget
--  不分队伍的最近玩家（村民转向用）
function M.NearestAnyPlayer(rec, def, frame)
    return NearestPlayerOf(rec, def, true, frame)
end
--  攻击行为：播放挥砍动画并写出刀帧（伤害由受击端 ApplyLocalHit 结算）
--  targetX = 目标世界 x（用于朝向）；返回 true = 本帧出刀
function M.Attack(rec, def, env, targetX)
    if def.attackDamage <= 0 then return false end
    if targetX ~= nil and math.abs(targetX - rec.x) > env.unit * 0.05 then
        rec.facing = (targetX > rec.x) and 1 or -1
    end
    local hold = math.min(10, math.floor(def.attackCooldown * 0.5))
    if rec.cd > def.attackCooldown - hold then
        rec.anim = def.anims.attack
    else
        rec.anim = def.anims.idle
    end
    local struck = false
    if rec.cd <= 0 then
        rec.cd = def.attackCooldown
        rec.attackFrame = env.frame
        struck = true
    end
    return struck
end
--  交易补货：单项库存为 0 时，从缺货那一帧起 5 分钟补满
function M.RefillTrades(rec, frame)
    if type(rec.trades) ~= "table" then return end
    local f = math.floor(Num(frame, 0))
    for i = 1, #rec.trades do
        local t = rec.trades[i]
        if type(t) == "table" and (tonumber(t.stock) or 0) <= 0 then
            local due = tonumber(t.refillFrame)
            if due ~= nil and f >= due then
                t.stock = math.max(1, math.floor(tonumber(t.maxStock) or 1))
                t.refillFrame = nil
            end
        end
    end
end
--  日志限流：同一个 key 只留首次 + 每 100 次一行
local logTicks = {}
local function MobLogLimited(key, text)
    local k = tostring(key or "")
    local n = (logTicks[k] or 0) + 1
    logTicks[k] = n
    if n == 1 or (n % 100) == 0 then LogBoth(text) end
end
--  物理模块缺失只提示一次；就绪 = 玩家物理已载入且有地形可读
local controlMissing = false
local function NoControl()
    if controlMissing then return end
    controlMissing = true
    LogBoth("mob physics unavailable: player control module not loaded")
end
--  碰撞体高度 / 液体探测直接问方块表：
--  players 的碰撞缓存按 col:row 存、不带维度键，跨维度会读到另一维度的格子
--  ★ 网格外必须按实心处理（与 players 的 SolidHeight 同口径）：Blocks.SolidHeight
--    对越界格返回 0，直接透传的话生物会一路走出地图边缘掉进虚空。
local function SolidHeightProbe(col, row)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return 0 end
    local gg = Grid.Grid
    if gg.InRange ~= nil and gg.InRange(col, row) ~= true then return 1 end
    return Blocks.SolidHeight(col, row)
end
local function SolidCellProbe(col, row)
    return SolidHeightProbe(col, row) > 0
end
local function LiquidProbe(x, y)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return "none" end
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil then return "none" end
    local t = Blocks.At(col, row)
    if t == 0 then return "none" end
    local bd = Blocks.byId[t]
    if bd == nil or bd.liquid == nil then return "none" end
    return bd.liquid
end
--  就绪判定：玩家物理已载入且有地形可读
--  Grid 正常由 players 模块注入；注入晚于本模块时在这里按网格几何补一份，
--  否则生物会在最初几帧不受重力（站着不动）。
local function PhysicsReady()
    local C = type(MCFActors) == "table" and MCFActors.Control or nil
    if type(C) ~= "table" or type(C.StepBody) ~= "function"
        or type(C.MoveHorizontalStepped) ~= "function" then
        NoControl()
        return false
    end
    if type(C.Grid) ~= "table" and type(Grid) == "table" and type(Grid.Grid) == "table"
        and Grid.Grid.ready == true then
        local gg = Grid.Grid
        C.Grid = {
            originX = tonumber(gg.originX) or 0,
            originY = tonumber(gg.originY) or 0,
            cellSize = tonumber(gg.cellSize) or 128,
            columns = tonumber(gg.columns) or 0,
            rows = tonumber(gg.rows) or 0,
        }
        C.SolidHeightCell = SolidHeightProbe
        C.SolidCell = SolidCellProbe
        C.LiquidAt = LiquidProbe
    end
    if type(C.HasTerrain) == "function" and C.HasTerrain() ~= true then return false end
    return type(Blocks) == "table" and type(Blocks.SetViewDim) == "function"
end
--  维度：生物记录用 dim 存所在维度，worldIndex 是同一份值的别名字段
function M.DimOf(rec)
    if type(rec) ~= "table" then return 0 end
    local d = tonumber(rec.dim)
    if d == nil then d = tonumber(rec.worldIndex) end
    if d == nil then return 0 end
    return math.floor(d)
end
--  本机视图维度：Dim 优先（与切换视图同源），拿不到退回方块表的视图维度
function M.ViewDim()
    if type(Dim) == "table" and type(Dim.LocalIndex) == "function" then
        local ok, v = pcall(Dim.LocalIndex)
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        return math.floor(tonumber(Blocks.viewDim))
    end
    return 0
end
--  物理用的碰撞规则：与玩家同一份数值（格单位），拿不到配置就用玩家默认值
--  jumpSpeed 必须与玩家同源，跃上一格用的就是玩家那一下起跳力
local PHYS_DEFAULT = { gravity = 40, bodyHalfWidth = 0.16, bodyHeight = 1.75, jumpSpeed = 5.4 }
local function PhysConfig()
    local out = { gravity = PHYS_DEFAULT.gravity,
        bodyHalfWidth = PHYS_DEFAULT.bodyHalfWidth,
        bodyHeight = PHYS_DEFAULT.bodyHeight,
        jumpSpeed = PHYS_DEFAULT.jumpSpeed }
    local S = (type(MCFActors) == "table") and MCFActors.Settings or nil
    if type(S) == "table" then
        for key in pairs(out) do
            local v = tonumber(S[key])
            if v ~= nil and v > 0 then out[key] = v end
        end
    end
    return out
end
--  物理环境：把视图维度切到目标维度、关闭放置预测、碰撞接口换成按维度读表的版本。
--  fn 执行完（含异常）必定还原，玩家的物理环境不会被留下别的维度。
--  每帧每个维度只调一次（Update 把生物按维度分组），不是每只生物一次。
local function WithPhysicsEnv(dim, fn)
    local C = MCFActors.Control
    local prevDim = Blocks.viewDim
    local prevLiquid, prevSolidCell, prevSolidHeight = C.LiquidAt, C.SolidCell, C.SolidHeightCell
    local prevBlind = nil
    if type(Blocks.SetPredictBlind) == "function" then
        prevBlind = Blocks.SetPredictBlind(true)
    end
    Blocks.SetViewDim(dim)
    C.SolidHeightCell = SolidHeightProbe
    C.SolidCell = SolidCellProbe
    C.LiquidAt = LiquidProbe
    local ok, err = pcall(fn)
    C.LiquidAt = prevLiquid
    C.SolidCell = prevSolidCell
    C.SolidHeightCell = prevSolidHeight
    Blocks.SetViewDim(prevDim or 0)
    if prevBlind ~= nil then Blocks.SetPredictBlind(prevBlind) end
    return ok, err
end
--  一只生物的一帧物理：水平推进（含抬一格） -> 贴住后补跳 -> 主动下坡 -> 重力
--  ★ 不做"提前起跳"：低速 NPC 起跳后上升那几帧水平位移不足以跨过半格边缘，
--    会落回原地甚至掉进台阶内部。一格台阶由 MoveHorizontalStepped 的抬脚处理，
--    跳跃只用于"贴住仍上不去"的少数情况。
--  Return: true, movedHoriz, hopped
--  def = 这只生物的注册属性表（读 stepDownCells / climb / climbSpeed）
local function StepPhysicsIn(rec, unit, xBefore, xAfter, def)
    local C = MCFActors.Control
    local cfg = PhysConfig()
    local stepDownCells = (type(def) == "table") and def.stepDownCells or nil
--  受击击退：水平速度按 8/秒衰减，逐帧折进本帧位移（等价的位移总量约 0.6 格）
    local kbVX = tonumber(rec.kbVX)
    if kbVX ~= nil and kbVX ~= 0 then
        local dt = 1 / 25
        xAfter = (tonumber(xAfter) or xBefore) + kbVX * dt
        kbVX = kbVX * math.exp(-dt * 8)
        if math.abs(kbVX) < unit * 0.5 then kbVX = nil end
        rec.kbVX = kbVX
    end
    local stepX = (tonumber(xAfter) or xBefore) - xBefore
    local body = {
        x = xBefore,
        y = tonumber(rec.y) or 0,
        facing = (rec.facing == -1) and -1 or 1,
        unit = unit,
        grounded = (rec.grounded ~= false),
        moveState = {
            vy = tonumber(rec.vy) or 0,
            vx = 0,
            grounded = (rec.grounded ~= false),
            crouching = false,
            hits = 0,
        },
    }
    local movedHoriz = false
--  竖直冲量：只在命中后的第一帧注入，之后交给重力（落地时物理会把 grounded 复位）
    local kbUp = tonumber(rec.kbUp)
    if kbUp ~= nil then
        rec.kbUp = nil
        body.moveState.vy = UpSign() * kbUp * unit
        body.grounded = false
        body.moveState.grounded = false
    end
    if stepX ~= 0 then
        movedHoriz = C.MoveHorizontalStepped(body, cfg, stepX,
            cfg.bodyHalfWidth, cfg.bodyHeight) == true
    end
    if movedHoriz then rec.climbFail = 0 end
--  贴住上不去（台阶上方有天花板 / 边缘卡住）才起跳，跳过之后同样要再推一次
--  ★ 会爬墙的（蜘蛛）不走起跳：改成每帧把身体抬上去（持续爬），
--    到墙顶 MoveHorizontalStepped 能过去了就自然收脚 —— 起跳是一次性冲量，
--    撞到两格以上的墙只会原地弹，爬不上去。
--  ★ 两种触发：
--    ① 想走但被挡住（stepX ≠ 0 且没走动）—— 贴墙就是墙，不需要再往前探；
--    ② 水平位移被攻击距离削成 0、但目标在高度带外 —— 只能用贴墙探针确认。
    local hopped = false
    local canClimb = (type(def) == "table") and def.climb == true   -- 这只生物是否会爬墙
    local climbDir = (stepX > 0 and 1) or ((stepX < 0 and -1) or ((body.facing == -1) and -1 or 1))
    local climbing = false
    local blockedClimbX = tonumber(rec.climbBlockedX)
    if blockedClimbX ~= nil and math.abs((tonumber(rec.x) or 0) - blockedClimbX) > unit * 0.05 then
        rec.climbBlockedX = nil
        blockedClimbX = nil
        rec.climbFail = 0
    end
--  不再需要攀爬（玩家走开 / 已在同一高度）时清空失败计数；真正翻上墙顶见 movedHoriz
    if rec.climbWanted ~= true and (tonumber(rec.climbFail) or 0) ~= 0 then rec.climbFail = 0 end
    local climbBlockedHere = blockedClimbX ~= nil
        and math.abs((tonumber(rec.x) or 0) - blockedClimbX) <= unit * 0.05
    if canClimb and not climbBlockedHere and type(C.ClimbStep) == "function" and not movedHoriz then
        local dir = climbDir
        local allowed = (stepX ~= 0)
        if not allowed and rec.climbWanted == true and type(C.WallAhead) == "function" then
--  目标在这一侧头顶：这一侧没墙就翻个方向再探一次（站在目标正下方时朝向可能背对墙面）
            allowed = C.WallAhead(body, cfg, dir) == true
            if not allowed and C.WallAhead(body, cfg, -dir) == true then
                dir = -dir
                allowed = true
            end
        end
        if allowed then
            local dt = 1 / 25
            local climbSpeed = tonumber(def.climbSpeed) or 1.5
            climbing = C.ClimbStep(body, cfg, dir, climbSpeed, dt) == true
            if climbing then
                hopped = true
--  爬升成功不重置失败计数：贴着天花板反复爬一下掉一下时，成功帧与失败帧交替，
--  只在「水平走动 / 放弃攀爬 / 离开该列」时清零，累计 3 次撞顶就锁定该列
            else
                rec.climbFail = (tonumber(rec.climbFail) or 0) + 1
                if rec.climbFail >= 3 then
                    rec.climbFail = 0
                    rec.climbBlockedX = tonumber(rec.x) or xBefore
                end
            end
        end
    end
    if not climbing and not movedHoriz and stepX ~= 0 then
        if C.Hop ~= nil then
            local dir = (stepX > 0) and 1 or -1
            if C.Hop(body, cfg, dir) then
                hopped = true
                movedHoriz = C.MoveHorizontalStepped(body, cfg, stepX,
                    cfg.bodyHalfWidth, cfg.bodyHeight) == true
            end
        end
    end
--  主动下坡：走到台阶边缘时先松开地面，让重力把人带下去。
--  不松脚的话 SupportTop 每帧仍从旧高度找到台面，人就一直"站在半空"不落。
--  stepDownCells 之外的深坑不松脚：身体仍站在边缘，下一步由 WanderBehavior 换向。
    if movedHoriz and stepX ~= 0 and body.moveState.grounded == true and C.StepDown ~= nil then
        local dir = (stepX > 0) and 1 or -1
        C.StepDown(body, cfg, dir, stepDownCells)
    end
    C.StepBody(body, 1 / 25, cfg, movedHoriz, false, climbing)
    rec.x, rec.y = body.x, body.y
    rec.vy = body.moveState.vy
    rec.grounded = body.grounded == true
    rec.facing = body.facing
    rec.inWater = body.inWater == true
    return true, movedHoriz, hopped
end
--  单只生物的物理（自带环境切换，给外部调用方用；批量请走 Update 的分组路径）
function M.StepPhysics(rec, def, unit, xBefore, xAfter)
    if not PhysicsReady() then return false end
    local ok, err = WithPhysicsEnv(M.DimOf(rec), function()
        return StepPhysicsIn(rec, unit, xBefore, xAfter, def)
    end)
    if not ok then
        MobLogLimited("phys:" .. tostring(rec.id), "mob physics failed id=" .. tostring(rec.id)
            .. " dim=" .. tostring(M.DimOf(rec)) .. " err=" .. tostring(err))
        return false
    end
    return true, err
end
--  掉出网格下方：物理救不回来就整只移除，避免无限下坠
local function OutOfWorld(rec)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    local gg = Grid.Grid
    local cellSize = tonumber(gg.cellSize) or 128
    local originY = tonumber(gg.originY) or 0
    local rows = tonumber(gg.rows) or 0
    if rows < 1 then return false end
    local up = UpSign()
    local bottom = (up > 0) and originY or (originY + rows * cellSize)
    local depth = (bottom - (tonumber(rec.y) or bottom)) * up
    return depth > cellSize * 8
end
--  活动范围：roamRange > 0 时按出生点左右拴绳，0 = 不限制。
--  只认 roamRange，不认旧存档里的 bounds 字段（那一版只有 ±1.2 格，会盖掉跟随范围）。
function M.ClampHome(rec, def, unit)
    if def.roamRange <= 0 then return end
    local lim = def.roamRange * unit
    if rec.x > rec.homeX + lim then rec.x = rec.homeX + lim end
    if rec.x < rec.homeX - lim then rec.x = rec.homeX - lim end
end
--  前方是不是走不过去的深洞（格数上限取 def.stepDownCells）
--  判定落在实体物理的同一套探针上（rig/control 的 HoleAhead）：身体前缘前方
--  没有可站的面、且落差达到上限就返回 true。物理不可用 / 没载入时返回 false，
--  宁可照旧走（物理兜底也不会掉穿地图），也不要把 NPC 锁死在原地。
--  行为总是在 UpdateOne 的 WithPhysicsEnv 里跑（维度已切好），这里不再套一层。
function M.HoleAhead(rec, def, dir, unit)
    local C = type(MCFActors) == "table" and MCFActors.Control or nil
    if type(C) ~= "table" or type(C.HoleAhead) ~= "function" then return false end
    if not PhysicsReady() then return false end
    local d = tonumber(dir) or 1
    if d < 0 then d = -1 else d = 1 end
    local cfg = PhysConfig()
--  探针只用坐标与格宽，不需要移动状态；y 取当前脚底
    local body = {
        x = tonumber(rec.x) or 0,
        y = tonumber(rec.y) or 0,
        unit = unit,
        grounded = true,
    }
    local ok, blocked = pcall(C.HoleAhead, body, cfg, d, def.stepDownCells)
    return ok == true and blocked == true
end
--  巡逻一步：走 100 帧 / 停 100 帧，按编号错开；附近有玩家时停下看他
--  只给"想走到哪"（rec.wantX），真正落位由 StepPhysics 统一做
function M.WanderBehavior(rec, def, env)
    local pid, px, py = env.nearest()
    if px ~= nil and math.abs(px - rec.x) <= env.unit * 2.5 then
        rec.target = pid
        rec.facing = (px > rec.x) and 1 or -1
        rec.anim = def.anims.idle
        return
    end
    rec.target = nil
    if def.speed <= 0 then
        rec.anim = def.anims.idle
        return
    end
-- 撞墙后短暂闲置（见 UpdateOne 的 stuck 计数），让两头夹墙时不至于原地抖动
    if rec.idleUntil ~= nil and env.frame < rec.idleUntil then
        rec.anim = def.anims.idle
        return
    end
    rec.idleUntil = nil
-- 巡逻被挡住：朝被挡的方向再试一次是没用的，这里先换向再走
    if rec.blockedDir ~= nil then
        if (tonumber(rec.dir) or 1) == rec.blockedDir then
            rec.dir = -rec.blockedDir
        end
        rec.blockedDir = nil
    end
    local phase = math.floor((env.frame + (rec.seq or 0) * 37) % 200)
    if phase >= 100 then
        rec.anim = def.anims.idle
        return
    end
    local dir = tonumber(rec.dir) or 1
    local nx = rec.x + dir * def.speed * env.unit / 25
--  到活动范围边缘就掉头：先转向再走，避免被 ClampHome 夹在原地反复磨
    if def.roamRange > 0 then
        local lim = def.roamRange * env.unit
        if nx > rec.homeX + lim then
            dir, nx = -1, rec.x - def.speed * env.unit / 25
        elseif nx < rec.homeX - lim then
            dir, nx = 1, rec.x + def.speed * env.unit / 25
        end
    end
    rec.dir = dir
    rec.wantX = nx
    if nx == rec.x or nx == nil then
        rec.anim = def.anims.idle
        return
    end
-- 深坑拦路：前方是落差 5 格以上的洞（或根本没有落点）就不迈这一步。
-- 判定复用实体物理的探针（rig/control 的 HoleAhead），和"能不能站住"同源；
-- 物理不可用时 HoleAhead 直接返回 false，不会把村民锁死在原地。
-- 换向 + 短暂闲置：不然两头都是坑时每帧都会重算同一个方向、原地抖动。
    if M.HoleAhead(rec, def, dir, env.unit) then
        rec.dir = -dir
        rec.anim = def.anims.idle
        rec.idleUntil = env.frame + 10 + (tonumber(rec.seq) or 0) % 10
        return
    end
    rec.facing = dir
    rec.anim = def.anims.walk
end
--  敌对行为：索敌 -> 追击 -> 贴身攻击（攻击帧写进共享记录，由受击端结算）
--  只追看得见的玩家（中间隔着实心方块不追），避免地下隔着地面的怪物原地抽搐。
function M.HostileBehavior(rec, def, env)
    local unit = env.unit
    rec.climbWanted = nil    -- 爬墙意图：每帧重算，够得着就清掉
    if def.attackDamage <= 0 then
        rec.anim = def.anims.idle
        return
    end
    local find = env.nearestHostile or env.nearestSight or env.nearest
    local pid, px, py = find()
    rec.targetMob = (type(pid) == "string") and pid or nil
    rec.target = (type(pid) == "number") and pid or nil
    if px == nil then
        rec.anim = def.anims.idle
        return
    end
--  直接调用行为（外部 / 单测）时也补一遍视线校验，隔着实心方块的玩家不追
    if not M.HasSight(rec, px, py, unit) then
        rec.target = nil
        rec.anim = def.anims.idle
        return
    end
    local dx = px - rec.x
    local dist = math.abs(dx)
    local attackPx = def.attackRange * unit
--  贴到攻击距离边缘收步时会留下极小的浮点残差，留 0.001 格容差让这种距离直接进入出刀分支
    local reachEps = unit * 0.001
--  高度带：只算水平差的话，人站在两层台阶上也会被"隔空挠到"
    local dy = math.abs((tonumber(py) or rec.y) - rec.y)
    local inBand = dy <= unit * 1.6
    if math.abs(dx) > unit * 0.05 then
        rec.facing = (dx > 0) and 1 or -1
    end
    if not inBand then
--  不在攻击高度带内又不会爬墙：够不着，直接停住，别再贴着墙左右磨
        if def.climb ~= true then
            rec.anim = def.anims.idle
            return
        end
        local blockedX = tonumber(rec.climbBlockedX)
        local climbBlockedHere = blockedX ~= nil
            and math.abs((tonumber(rec.x) or 0) - blockedX) <= unit * 0.05
--  正上方且水平已重合：不再用最小步长左右垫步（会每帧翻向抽搐），
--  只在同一列没被判定卡死时交给物理层贴墙攀爬
        if dist <= unit * 0.08 then
            if not climbBlockedHere then rec.climbWanted = true end
            rec.anim = def.anims.idle
            return
        end
    end
--  人在高度带之外（站在墙上 / 台上）：会爬墙的给物理层一个"想往上"的意图
    rec.climbWanted = (def.climb == true and not inBand) or nil
    if dist > attackPx + reachEps or not inBand then
        if def.speed > 0 then
            local step = def.speed * unit / 25
--  正上方时水平差≈0，朝向取当前面向，避免左右来回抖
            local dir = (dist > unit * 0.02) and ((dx > 0) and 1 or -1)
                or ((rec.facing == -1) and -1 or 1)
            if inBand then
                if step > dist - attackPx then step = dist - attackPx end
            else
                --  够不着时不按攻击距离收步：要一直顶到墙根，物理层才有墙可爬
                if step > dist then step = dist end
            end
            if step > 0 then
                rec.wantX = rec.x + dir * step
                rec.anim = def.anims.walk
            end
        else
            rec.anim = def.anims.idle
        end
    else
        --  到位：交给攻击行为统一处理动画 / 冷却 / 出刀帧
        M.Attack(rec, def, env, px)
    end
end
--  待机行为：转向最近的玩家
--  不按队伍过滤：idle 只负责"看人"，敌我判定由 hostile 行为负责。
function M.IdleBehavior(rec, def, env)
    local find = env.nearestAny or env.nearest
    local pid, px = find()
    rec.target = pid
    if px ~= nil and math.abs(px - rec.x) > env.unit * 0.05 then
        rec.facing = (px > rec.x) and 1 or -1
    end
    rec.anim = def.anims.idle
end
M.RegisterBehavior("idle", M.IdleBehavior)
-- = 露天灼烧 =================================================================
--  亡灵（僵尸 / 骷髅）头顶往上 10 格没有方块 = 直接暴晒，被点上火慢慢掉血。
--  ★ 掉血只能由客户端 0 发包：每端都发一次，同一 tick 就扣 N 次血。
local function IsHostClient()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok and type(v) == "number" then return math.floor(v) == 0 end
    end
    return true
end
--  当前共同帧是否处于夜间时段（默认 18:00 含到次日 06:00 不含）
local function NightHours(frame)
    if type(MCFNight) ~= "table" or type(MCFNight.ClockHour) ~= "function" then return false end
    local ok, h = MCF_Invoke(MCFNight.ClockHour, frame)
    if not ok then return false end
    h = tonumber(h)
    if h == nil then return false end
    local cfg = MCFSkyBurn
    local startH = tonumber(cfg and cfg.nightStartHour) or 18
    local endH = tonumber(cfg and cfg.nightEndHour) or 6
    h = math.floor(h) % 24
    startH = math.floor(startH) % 24
    endH = math.floor(endH) % 24
    if startH > endH then return h >= startH or h < endH end
    return h >= startH and h < endH
end
--  头顶往上数 height 格全空才算露天；走出地图上边界也算（上面就是天）
local function SkyOpen(col, row, up, height)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or type(Blocks) ~= "table" then
        return false
    end
    local gg = Grid.Grid
    for i = 1, height do
        local r = row + up * i
        if gg.InRange ~= nil and gg.InRange(col, r) ~= true then return true end
        if Blocks.SolidHeight(col, r) > 0 then return false end
    end
    return true
end
--  每帧一次：续火 / 熄火 + 到点掉血。状态只留本机（各端各算一份，只有 0 号端真结算）
--  火源分开记账：skyUntilF = 阳光灼烧，lavaUntilF = 触碰岩浆；untilF 取两者较晚的结束帧
local function SyncBurnUntil(st)
    local sky = tonumber(st.skyUntilF) or 0
    local lava = tonumber(st.lavaUntilF) or 0
    st.untilF = (sky > lava) and sky or lava
    return st.untilF
end
--  续某一路火源到指定帧
local function SetBurnSource(id, field, untilF)
    if M.burn == nil then M.burn = {} end
    local st = M.burn[id]
    if type(st) ~= "table" then
        st = {}
        M.burn[id] = st
    end
    if untilF > (tonumber(st[field]) or 0) then st[field] = untilF end
    SyncBurnUntil(st)
    return st
end
--  撤掉某一路火源：另一路还在烧就保留，两路都没了整条记录删掉
local function ClearBurnSource(id, field)
    if type(M.burn) ~= "table" then return end
    local st = M.burn[id]
    if type(st) ~= "table" then return end
    st[field] = nil
    if SyncBurnUntil(st) <= 0 then M.burn[id] = nil end
end
--  探测某点的液体种类：返回 "lava" / "water" / "none"
local function LiquidKindAt(x, y)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table"
        or type(Grid.Grid.CellFromWorld) ~= "function"
        or type(Blocks) ~= "table" or type(Blocks.At) ~= "function"
        or type(Blocks.byId) ~= "table" then
        return "none"
    end
    local col, row = Grid.Grid.CellFromWorld(x, y)
    if col == nil or row == nil then return "none" end
    local id = Blocks.At(col, row)
    if id == nil or id == 0 then return "none" end
    local def = Blocks.byId[id]
    if type(def) ~= "table" or type(def.liquid) ~= "string" then return "none" end
    return def.liquid
end
--  身体上两个液体探测点（脚上 0.2 / 0.7 格）是否泡在指定液体里
local function BodyHasLiquid(rec, unit, kind)
    local up = UpSign()
    return LiquidKindAt(rec.x, rec.y + up * 0.2 * unit) == kind
        or LiquidKindAt(rec.x, rec.y + up * 0.7 * unit) == kind
end
--  玩家侧同一组配置：岩浆点燃时长 / 燃烧秒伤 / 岩浆接触伤害
local function VitalsCfg()
    if type(MCFPlayers) == "table" and type(MCFPlayers.Vitals) == "table"
        and type(MCFPlayers.Vitals.settings) == "table" then
        return MCFPlayers.Vitals.settings
    end
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table"
        and type(MCFActors.Settings.Vitals) == "table" then
        return MCFActors.Settings.Vitals
    end
    return nil
end
--  当前燃烧秒伤：岩浆点燃沿用玩家火焰配置，阳光灼烧沿用 MCFSkyBurn
local function BurnDps(st, f, cfg)
    local dps = 0
    if f < (tonumber(st.lavaUntilF) or 0) then
        local VT = VitalsCfg()
        local n = tonumber(VT and VT.fireDamagePerSecond)
        if n == nil then n = 1.0 end
        if n > dps then dps = n end
    end
    if f < (tonumber(st.skyUntilF) or 0) then
        local n = tonumber(cfg and cfg.damagePerSecond) or 0
        if n > dps then dps = n end
    end
    if dps < 0 then dps = 0 end
    return dps
end
function M.StepBurn(rec, def, f, unit)
    if rec.alive ~= true then
        if type(M.burn) == "table" then M.burn[rec.id] = nil end
        return
    end
    if M.burn == nil then M.burn = {} end
    local cfg = MCFSkyBurn
    if rec.bmTag then
        -- 血月怪阳光灼烧：计时写共享 rec 保证各端同步掉血；苦力怕免疫阳光
        local immuneSun = (rec.bmTag == "bm_creeper") or type(cfg) ~= "table"
            or type(cfg.bloodmoonIds) ~= "table" or cfg.bloodmoonIds[rec.bmTag] ~= true
        local nightNow = NightHours(f)
        local wet = BodyHasLiquid(rec, unit, "water")
        local lit = false
        if not immuneSun and not nightNow and not wet
            and type(Grid) == "table" and type(Grid.Grid) == "table"
            and type(Grid.Grid.CellFromWorld) == "function" then
            local h = tonumber(def.height) or 1.9
            local up = UpSign()
            local col, row = Grid.Grid.CellFromWorld(rec.x, rec.y + up * h * unit)
            if col ~= nil and SkyOpen(col, row, up, math.floor(tonumber(cfg.height) or 10)) then lit = true end
        end
        if lit then
            local hold = math.max(25, math.floor((tonumber(cfg.seconds) or 3) * 25))
            rec.bmSkyBurnUntil = f + hold
        elseif (wet or nightNow) and rec.bmSkyBurnUntil ~= nil then
            rec.bmSkyBurnUntil, rec.bmSkyBurnAt = nil, nil
            ClearBurnSource(rec.id, "skyUntilF")
        end
        local skyUntil = tonumber(rec.bmSkyBurnUntil) or 0
        if skyUntil > f then
            SetBurnSource(rec.id, "skyUntilF", skyUntil)
            if rec.bmSkyBurnAt == nil or rec.bmSkyBurnAt <= f then
                rec.bmSkyBurnAt = f + 25
                local dps = math.max(1, math.floor((tonumber(cfg.damagePerSecond) or 1) + 0.5))
                M.ApplyHit(rec.id, dps, 1, true, true)
            end
        elseif rec.bmSkyBurnUntil ~= nil then
            rec.bmSkyBurnUntil, rec.bmSkyBurnAt = nil, nil
            ClearBurnSource(rec.id, "skyUntilF")
        end
        return
    end
--  阳光灼烧：只认白名单里的亡灵（config 写短名、实体 id 带 monster_ 前缀，两种都认）
    local key = tostring(def.id or "")
    local short = string.match(key, "^monster_(.+)$") or key
    local skyListed = (type(cfg) == "table" and type(cfg.ids) == "table")
        and (cfg.ids[key] == true or cfg.ids[short] == true)
    if skyListed then
        if NightHours(f) then
--  夜间只撤掉阳光这一路，岩浆点着的火照常烧
            ClearBurnSource(rec.id, "skyUntilF")
        elseif type(Grid) == "table" and type(Grid.Grid) == "table" then
            local h = tonumber(def.height)
--  Register 只留白名单字段，身高实际存在皮肤里（与 BarLift 同一口径）
            if h == nil and type(MCFActors) == "table" and type(MCFActors.Skin) == "table"
                and type(MCFActors.Skin.Get) == "function" then
                local sid = M.SkinFor(rec)
                if sid ~= nil then
                    local ok, sd = MCF_Invoke(MCFActors.Skin.Get, sid)
                    if ok and type(sd) == "table" then h = tonumber(sd.height) end
                end
            end
            if h == nil or h <= 0 or h > 8 then h = 1.9 end
            local up = UpSign()
            local col, row = Grid.Grid.CellFromWorld(rec.x, rec.y + up * h * unit)
            if col ~= nil and SkyOpen(col, row, up, math.floor(tonumber(cfg.height) or 10)) then
                local hold = math.floor((tonumber(cfg.seconds) or 3) * 25)
                SetBurnSource(rec.id, "skyUntilF", f + hold)
            end
        end
    end
    local st = M.burn[rec.id]
    if type(st) ~= "table" then return end
--  进水浇灭（泡在岩浆里不算进水）
    if not BodyHasLiquid(rec, unit, "lava") and BodyHasLiquid(rec, unit, "water") then
        M.burn[rec.id] = nil
        return
    end
    if f >= (tonumber(st.untilF) or 0) then
        M.burn[rec.id] = nil
        return
    end
    local dps = BurnDps(st, f, cfg)
    if dps <= 0 or f < (tonumber(st.tickAt) or 0) then return end
    st.tickAt = f + 25
    if not IsHostClient() then return end
--  quiet = true：灼烧不掉击退、不给受击僵直，只掉血 + 闪一下
    M.RequestHit(rec.id, math.max(1, math.floor(dps + 0.5)), (rec.facing == -1) and 1 or -1, true)
end
--  指定共同帧是否处于燃烧状态（供近战命中与箭矢结算查询）。
function M.IsBurning(id, frame)
    if type(M.burn) ~= "table" then return false end
    local st = M.burn[id]
    if type(st) ~= "table" then return false end
    local untilF = tonumber(st.untilF) or 0
    local ff = tonumber(frame)
    if ff == nil then return untilF > 0 end
    return ff < untilF
end
--  岩浆接触：碰到就点燃（动物 / 怪物），并按 lavaBurnFrames 周期掉血。
--  生物没有 actor.inLava，只能按身体上的两个点查液体；只让房主发共同受击事件。
local lavaTick = {}
-- 血月怪的接触与余火共用物理时钟，状态随生物一起恢复。
local function SiegeLava(rec,f,unit)
    local cfg=Grid.Bloodmoon.Config().AI.Lava -- 接触、余火参数
    local up=UpSign() -- 天空方向
    local lava,water=false,false -- 身体与流体接触
    for dx=-1,1 do
        for j=0,2 do
            local kind=LiquidKindAt(rec.x+dx*unit*0.15,rec.y+up*(0.05+j*0.82)*unit) -- 脚、胸、头采样
            if kind=="lava" then lava=true elseif kind=="water" then water=true end
        end
    end
    if lava then
        rec.bmBurnUntil=f+cfg.BurnFrames
        if f>=(rec.bmLavaAt or 0) then
            rec.bmLavaAt=f+cfg.Interval
            rec.bmBurnAt=f+cfg.BurnInterval
            M.ApplyHit(rec.id,cfg.Damage,1,true,true)
        end
    elseif water or f>(rec.bmBurnUntil or 0) then
        rec.bmBurnUntil,rec.bmBurnAt=nil,nil
    elseif rec.bmBurnAt and f>=rec.bmBurnAt then
        rec.bmBurnAt=f+cfg.BurnInterval
        M.ApplyHit(rec.id,cfg.BurnDamage,1,true,true)
    end
    if rec.bmBurnUntil and rec.alive then
        SetBurnSource(rec.id,"lavaUntilF",rec.bmBurnUntil)
    elseif M.burn and M.burn[rec.id] then M.burn[rec.id].lavaUntilF=nil; SyncBurnUntil(M.burn[rec.id]) end
end
-- 血月怪单独结算，其余生物保留既有规则。
function M.StepLava(rec, def, f, unit)
    if type(rec) ~= "table" or rec.alive ~= true then
        if type(rec) == "table" then lavaTick[rec.id] = nil end
        return
    end
    if rec.bmTag and Grid.Bloodmoon then return SiegeLava(rec,f,unit) end
    if rec.tag ~= "animal" and rec.tag ~= "monster" then return end
    local VT = VitalsCfg()
    local wet = BodyHasLiquid(rec, unit, "lava")
    if wet then
--  岩浆点燃：时长与玩家同源（Vitals.lavaFireSeconds），离开岩浆后继续烧完
        local sec = tonumber(VT and VT.lavaFireSeconds) or 5.0
        if sec > 0 then
            SetBurnSource(rec.id, "lavaUntilF", f + math.max(1, math.floor(sec * 25)))
        end
    else
        lavaTick[rec.id] = nil
    end
--  接触伤害独立于燃烧扣血：lavaBurnDamage 写 0 时只着火不掉接触伤害
    local every = math.max(1, math.floor(Num(VT and VT.lavaBurnFrames, 25)))
    local dmg = math.floor(Num(VT and VT.lavaBurnDamage, 2))
    if dmg <= 0 or not wet then return end
    local nextAt = tonumber(lavaTick[rec.id])
    if nextAt == nil then
        lavaTick[rec.id] = f + every
        return
    end
    if f < nextAt then return end
    lavaTick[rec.id] = f + every
    if not IsHostClient() then return end
    M.RequestHit(rec.id, dmg, (rec.facing == -1) and 1 or -1, true)
end
M.RegisterBehavior("wander", M.WanderBehavior)
M.RegisterBehavior("hostile", M.HostileBehavior)
--  行为错误的限频日志：同一个行为只留一条，避免每帧刷屏
local behaviorErrors = {}
--  单只生物的一帧：推进行为 -> 把"想走到哪"交给物理 -> 换动画 / 出界清理
--  调用前物理环境必须已切到这只生物自己的维度（Update 按维度分组处理）
local function UpdateOne(rec, def, f, unit, physicsOn)
    if rec.cd > 0 then rec.cd = rec.cd - 1 end
    M.RefillTrades(rec, f)
    local behaviorName = rec.behavior or def.behavior or "idle"
    local behavior = M.behaviors[behaviorName] or M.behaviors.idle
    local env = {
        frame = f,
        unit = unit,
        nearest = function() return NearestPlayer(rec, def, f) end,
        nearestHostile = function() return NearestHostileTarget(rec, def, f) end,
        --  只返回中间没有实心方块遮挡的最近敌对玩家（怪物追击用）
        nearestSight = function() return NearestVisiblePlayer(rec, def, f) end,
        --  不分队伍的最近玩家：村民转向 / 转头看人用（不受敌我判定影响）
        nearestAny = function() return NearestPlayerOf(rec, def, true, f) end,
    }
    local ok, err = pcall(behavior, rec, def, env)
    if not ok and behaviorErrors[behaviorName] ~= true then
        behaviorErrors[behaviorName] = true
        LogBoth("mob behavior failed: " .. tostring(behaviorName) .. " :: " .. tostring(err))
    end
--  行为只给"想走到哪"（wantX），真正落位交给实体物理：
--  水平推进带台阶 / 半格碰撞，竖直跑重力与落地，卡模统一纠正。
    local xBefore = rec.x
    local wantX = tonumber(rec.wantX) or xBefore
    rec.wantX = nil
    rec.x = wantX
    M.ClampHome(rec, def, unit)
    wantX = rec.x
    rec.x = xBefore
    local movedHoriz = false
    local hopped = false
    if physicsOn then
        rec.x = xBefore
        local okStep, okPhys, moved, hop = pcall(StepPhysicsIn, rec, unit, xBefore, wantX,
            def)
        if not okStep or okPhys ~= true then
--  物理不可用（模块未载入 / 无地形 / 抛错）：退回直接落位
            rec.x = wantX
            if not okStep then
                MobLogLimited("phys:" .. tostring(rec.id), "mob physics failed id=" .. tostring(rec.id)
                    .. " dim=" .. tostring(M.DimOf(rec)) .. " err=" .. tostring(okPhys))
            end
        else
            movedHoriz = moved == true
            hopped = hop == true
        end
    else
        rec.x = wantX
    end
--  跃上台阶那一帧保持走路动作，不要被判成"走不动"而掉头
    if hopped and rec.anim ~= def.anims.walk then rec.anim = def.anims.walk end
    if physicsOn and not movedHoriz and not hopped and rec.anim == def.anims.walk then
--  走不动（撞墙 / 撞到两格以上的台阶）：这一帧不算在走，巡逻的当场换向。
--  连续 3 次过不去就原地闲置一小会儿，否则窄缝两边夹墙时会一直抖。
        rec.stuck = (tonumber(rec.stuck) or 0) + 1
        rec.anim = def.anims.idle
        if behaviorName == "wander" or behaviorName == "villager" then
            if rec.stuck >= 3 then
                rec.stuck = 0
                rec.idleUntil = f + 25 + (tonumber(rec.seq) or 0) % 25
            end
--  直接写回朝向：行为下一次哪怕因 phase 提前返回，方向也已经翻了
            local blocked = (wantX >= xBefore) and 1 or -1
            if (tonumber(rec.dir) or 1) == blocked then rec.dir = -blocked end
        end
    else
        rec.stuck = 0
    end
    M.ClampHome(rec, def, unit)
    local okBurn, errBurn = pcall(M.StepBurn, rec, def, f, unit)
    if not okBurn then
        MobLogLimited("burn:" .. tostring(rec.id), "mob burn step failed id=" .. tostring(rec.id)
            .. " err=" .. tostring(errBurn))
    end
    local okLava, errLava = pcall(M.StepLava, rec, def, f, unit)
    if not okLava then
        MobLogLimited("lava:" .. tostring(rec.id), "mob lava step failed id=" .. tostring(rec.id)
            .. " err=" .. tostring(errLava))
    end
    if OutOfWorld(rec) then
        rec.alive = false
        MobLogLimited("void:" .. tostring(rec.id), "mob fell out of world: id=" .. tostring(rec.id)
            .. " dim=" .. tostring(M.DimOf(rec)))
    end
end
--  共同物理帧：状态机推进（行为表分发 / 补货 / 范围夹紧 / 实体物理）
--  按维度分组推进：物理环境每帧每维只切一次，不同维度的生物各读各的地形。
function M.Update(frame)
    local box = Shared(false)
    if box == nil then return end
    local f = math.floor(Num(frame, 0))
    local unit = CellSize()
    local up = UpSign()
    local C = type(MCFActors) == "table" and MCFActors.Control or nil
    if type(C) == "table" and C.UpSign ~= up then C.UpSign = up end
    local physicsOn = PhysicsReady()
    local ids = M.Sorted()
--  先按维度分桶：排序好的 id 依次入桶，桶内顺序确定，各端推进顺序一致
    local buckets, dims = {}, {}
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if type(rec) == "table" and rec.alive == true then
            local dim = M.DimOf(rec)
            local bucket = buckets[dim]
            if bucket == nil then
                bucket = {}
                buckets[dim] = bucket
                dims[#dims + 1] = dim
            end
            bucket[#bucket + 1] = rec
        end
    end
    table.sort(dims)
    for d = 1, #dims do
        local dim = dims[d]
        local bucket = buckets[dim]
        local function RunBucket()
            for i = 1, #bucket do
                local rec = bucket[i]
                local def = M.Def(rec.def)
                if def ~= nil and rec.alive == true then
                    UpdateOne(rec, def, f, unit, physicsOn)
                end
            end
        end
        if physicsOn then
            local ok, err = WithPhysicsEnv(dim, RunBucket)
            if not ok then
                MobLogLimited("dim:" .. tostring(dim), "mob physics failed dim=" .. tostring(dim)
                    .. " err=" .. tostring(err))
            end
        else
            RunBucket()
        end
    end
--  掉落轮放在物理之后：同一帧刚被打死的生物也来得及掉东西
    if IsHostClient() then ApplyGolemMeleeHits() end
    M.LootStep(f, unit)
end
-- = 掉落 =====================================================================
--  确定性掉落：数量 = min + hash(seq, 序号) % (max - min + 1)。
--  ★ 为什么不用 math.random：死亡在每一端都会结算（共同事件），
--    用随机数会让各端掉出不同的东西，共享表 data.mcfItems 立刻打架。
--  ★ 为什么直接调 MCFItems.Spawn 而不是 SpawnBroadcast：同一次死亡各端都会
--    跑这一轮，广播会变成"每端各发一次 = 掉 N 份"；直接写共享表只多一次
--    同 key 判重（CanSpawn 按 key 去重），数量与位置完全一致。
local LOOT_KEY_OFFSET = { 0.0, -0.18, 0.18, -0.09, 0.09 }
local function LootHash(seq, i)
    local s = math.floor(math.abs(tonumber(seq) or 0))
    local h = (s * 1103515245 + (i or 1) * 12345) % 2147483648
    return math.floor(h / 65536) % 100000
end
--  掉落物的生成点：从脚底沿"上"方向抬 lift 格，再和脚下地表对齐取更高的一侧。
--  ★ 以前是 ry + 0.35*格，可本作 up = -1（世界 +y 朝下），那一抬其实扎进地面方块里，
--    物品被方块压住，物理每帧只从缝里挪一点 —— 看起来就是"卡在方块里慢慢降"。
local function DropSpawnY(rx, ry, u, up)
    local cfg = (type(MCFMobLootDrop) == "table") and MCFMobLootDrop or nil
    local lift = tonumber(cfg and cfg.lift) or 0.65
    local y = ry + up * lift * u
    if type(mcf_api_SurfaceAtWorld) == "function" then
        local ok, surface = MCF_Invoke(mcf_api_SurfaceAtWorld, rx, ry, 3)
--  地表顶面再往上留出物品半个厚度（掉落物 32 像素高，即 0.125 格）
        if ok and tonumber(surface) ~= nil then
            local above = tonumber(surface) + up * 0.15 * u
            if (above - y) * up > 0 then y = above end
        end
    end
    return y
end
--  击杀经验球：点数按 config/experience.lua 的 KillXP 区间 + LootHash 确定性取，
--  各端对同一只得出同一个值；key 用实体 id 去重，同一只不会掉第二颗。
--  经验球本身是共同 data（Grid.ExperienceOrbs），所以这里不需要发包。
local function SpawnKillXP(rec, rx, ry, u, up)
    if type(Grid) ~= "table" or type(Grid.ExpConfig) ~= "table" then return false end
    local orbs = Grid.ExperienceOrbs
    if type(orbs) ~= "table" or type(orbs.Spawn) ~= "function" then return false end
    local table_ = Grid.ExpConfig.KillXP
    if type(table_) ~= "table" then return false end
    local range = table_[tostring(rec.def or "")]
    if type(range) ~= "table" then return false end
    local lo = math.max(0, math.floor(Num(range[1], 0)))
    local hi = math.max(lo, math.floor(Num(range[2], lo)))
    if hi <= 0 then return false end
    local amount = lo
    if hi > lo then amount = lo + (LootHash(tonumber(rec.seq) or 0, 97) % (hi - lo + 1)) end
    if amount <= 0 then return false end
    local key = "killxp:" .. tostring(rec.id)
    return MCF_Invoke(orbs.Spawn, amount, rx, DropSpawnY(rx, ry, u, up), M.DimOf(rec), key) == true
end
function M.LootStep(frame, unit)
    local box = Shared(false)
    if box == nil then return end
    local u = tonumber(unit) or CellSize()
    local up = UpSign()
    local items = (type(MCFItems) == "table") and MCFItems.Spawn or nil
    local ids = M.Sorted()
    local spawned = 0
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if type(rec) == "table" and rec.alive ~= true and rec.lootDone ~= true
            and (rec.tag == "animal" or rec.tag == "monster" or rec.tag == "golem") then
--  先落标记再掉东西：万一 Spawn 抛错，也只是这一只少掉一次，不会每帧重试刷物品
            rec.lootDone = true
            local def = M.Def(rec.def)
            local loot = (def ~= nil) and def.loot or nil
            local rx, ry = tonumber(rec.x), tonumber(rec.y)
            if rx ~= nil and ry ~= nil then
                local dropY = DropSpawnY(rx, ry, u, up)
                local isPiglinLoot = (rec.def == "monster_piglin" or rec.def == "monster_zombified_piglin")
                if isPiglinLoot and type(MCFMonsters) == "table"
                    and type(MCFMonsters.DropSpecialLoot) == "function" then
                    local okL, nDrop = MCF_Invoke(MCFMonsters.DropSpecialLoot, rec, rx, dropY, u, up,
                        M.DimOf(rec), items)
                    if okL and tonumber(nDrop) ~= nil then spawned = spawned + nDrop end
                elseif type(items) == "function" and type(loot) == "table" then
                    local seq = tonumber(rec.seq) or 0
                    for k = 1, #loot do
                        local row = loot[k]
                        local item = (type(row) == "table") and row.item or nil
--  火属性击杀（火焰 / 岩浆 / 火焰附加）的动物换成熟肉；羊毛等没有 cooked 字段的掉落不变
                        if rec.deathFire == true and type(row) == "table"
                            and type(row.cooked) == "string" and row.cooked ~= "" then
                            item = row.cooked
                        end
                        local lo = math.max(0, math.floor(Num(row and row.min, 0)))
                        local hi = math.max(lo, math.floor(Num(row and row.max, lo)))
                        if type(item) == "string" and item ~= "" and hi > 0 then
                            local count = lo
                            if hi > lo then count = lo + (LootHash(seq, k) % (hi - lo + 1)) end
                            if count > 0 then
                                local ox = LOOT_KEY_OFFSET[1 + ((k - 1) % #LOOT_KEY_OFFSET)] * u
                                local key = "loot:" .. tostring(rec.id) .. ":" .. tostring(k)
                                local ok = MCF_Invoke(items, item, count,
                                    rx + ox, dropY, key, 0, 0, 6, 0.85, M.DimOf(rec))
                                if ok then spawned = spawned + 1 end
                            end
                        end
                    end
                end
--  经验球与掉落物分开判：没有物品模块 / 没有掉落表时照样给经验
                if SpawnKillXP(rec, rx, ry, u, up) then spawned = spawned + 1 end
            end
        end
    end
    if spawned > 0 then
        MobLogLimited("loot:" .. tostring(frame), "mob loot drops=" .. tostring(spawned)
            .. " frame=" .. tostring(frame))
    end
end
--  受伤"心"：与玩家受伤特效同一份 effects/fx_hurt.lua（红色心形粒子），
--  掉几点血就冒几颗（1~10 颗封顶，别糊屏）。位置取 actor 的脚底 + 胸口高度，
--  每颗再抖一点偏移，看起来是散开的。纯本机表现，各端各自播。
local HURT_FX_FILE = nil
local function HurtFxFile()
    if HURT_FX_FILE == nil then
        local ok, joined = pcall(function()
            if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then
                return MCF_SID.Join("effects/fx_hurt.lua")
            end
            return nil
        end)
        HURT_FX_FILE = (ok and type(joined) == "string" and joined ~= "") and joined or false
    end
    return HURT_FX_FILE or nil
end
--  受伤心的散开偏移：纯本机表现，随机值只能取自引擎 Local 随机接口
local function HeartRand(lo, hi)
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, lo, hi)
        if ok and type(v) == "number" and v == v then return v end
    end
    if type(GetRandomIntegerLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomIntegerLocal, math.floor(lo * 100), math.ceil(hi * 100))
        if ok and type(v) == "number" then return v / 100 end
    end
    return lo + (hi - lo) * 0.5
end
local function SpawnHurtHearts(view, rec, amount)
    if type(SpawnEffectEx) ~= "function" then return false end
    local file = HurtFxFile()
    if file == nil then return false end
    local actor = type(view) == "table" and view.actor or nil
    if type(actor) ~= "table" then return false end
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if x == nil or y == nil then return false end
    local unit = CellSize()
    local up = (tonumber(actor.upSign) == -1) and -1 or 1
    local n = math.floor((tonumber(amount) or 1) + 0.5)
    if n < 1 then n = 1 end
    if n > 10 then n = 10 end
--  胸口高度：按身体高度的一半算（鸡 ~0.5 格，僵尸 ~0.95 格），不会飘在头顶
    local def = (type(rec) == "table") and M.Def(rec.def) or nil
    local lift = 0.9
    local h = (def ~= nil and tonumber(def.height)) or nil
    if h ~= nil and h > 0.3 then lift = h * 0.55 end
    for i = 1, n do
        local ox = HeartRand(-0.26, 0.26) * unit
        local oy = HeartRand(0.02, 0.42) * unit
        MCF_Invoke(SpawnEffectEx, file,
            { x = x + ox, y = y + up * (lift * unit + oy), z = 0 },
            { x = 0, y = up, z = 0 })
    end
    return true
end
M.SpawnHurtHeartsForTest = SpawnHurtHearts
--  着火叠加层：和玩家身上那团火**完全同一套画法**（用户需求"复用玩家的"）
--  ★ 以前这里走的是 effects/ 特效实体（SpawnEffectEx + effects/mobfx_fire.lua），
--    引擎按特效自己的尺寸 / 混合规则渲染，看着就是比玩家身上那块暗一档、边缘也不对。
--    玩家的火其实是 scripts/player/buffbar.lua 的 DrawFire：世界坐标控件 +
--    db/actors_sprites.lua 的 MCF_FX_FIRE_0..7 八帧像素火焰，每 8 个显示帧换一帧。
--    这里照抄同一套：同一批贴图、同样 0.90 x 2.20 格、同一个 z(-190)、同样的换帧节奏，
--    只是每只怪各占一块控件（名字按记录 id 走），熄灭 / 消失时删掉那块控件。
local FIRE_SPRITES = {
    "MCF_FX_FIRE_0", "MCF_FX_FIRE_1", "MCF_FX_FIRE_2", "MCF_FX_FIRE_3",
    "MCF_FX_FIRE_4", "MCF_FX_FIRE_5", "MCF_FX_FIRE_6", "MCF_FX_FIRE_7",
}
local FIRE_ANCHOR_TL = ANCHOR_TOP_LEFT or 0
--  控件坐标系是全局状态（0 = 屏幕 / 1 = 世界），进出都要还原
local function WorldFrame(fn)
    if type(fn) ~= "function" or type(SetControlFrame) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok and value ~= nil then previous = value end
    end
    MCF_Invoke(SetControlFrame, (FRAME_WORLD ~= nil) and FRAME_WORLD or 1)
    local results = { MCF_Invoke(fn) }
    if previous ~= nil then MCF_Invoke(SetControlFrame, previous) end
    if not results[1] then return nil end
--  引擎这一侧是 Lua 5.x：Lua 5.2+ 没有全局 unpack，只有 table.unpack
    local unpackFn = (type(table) == "table" and type(table.unpack) == "function")
        and table.unpack or unpack
    if unpackFn == nil then return results[2] end
    return unpackFn(results, 2)
end
--  尺寸 / 抬升 / 换帧间隔 / 层级：全部和玩家 buffbar 的 fire* 同口径（config/monsters.lua）
local function FireCfg()
    local c = (type(MCFMobFire) == "table") and MCFMobFire or {}
    local function n(v, d, lo, hi)
        local x = tonumber(v)
        if x == nil or x ~= x then x = d end
        if lo ~= nil and x < lo then x = lo end
        if hi ~= nil and x > hi then x = hi end
        return x
    end
    return n(c.width, 0.90, 0.1, 8), n(c.height, 2.20, 0.1, 16),
        n(c.lift, 0, -8, 8), math.floor(n(c.swapFrames, 8, 1, 120)),
        n(c.z, -190, -100000, 100000), (c.additive == true)
end
--  当前该用第几帧火：和玩家一样"每 swapFrames 个显示帧换一张"（M.fireFxFrame 在 Draw 里 +1）
local function FireSprite()
    local _, _, _, swap = FireCfg()
    local count = #FIRE_SPRITES
    local i = math.floor((tonumber(M.fireFxFrame) or 0) / swap) % count
    return FIRE_SPRITES[i + 1]
end
local function FireControlName(view)
    local key = tostring((type(view) == "table" and view.uid) or "view")
    key = key:gsub("[^%w]", "_")
    return "MCFM_BURN_" .. key
end
local function CtlExists(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    return ok and exists == true
end
local function KillMobFire(view)
    if type(view) ~= "table" then return false end
    local name = view.fireName
    view.fireName, view.fireOn, view.fireSprite = nil, false, nil
    view.fireW, view.fireH, view.fireX, view.fireY, view.fireZ = nil, nil, nil, nil, nil
    if name == nil then return false end
    if type(DeleteControl) ~= "function" then return false end
    WorldFrame(function() MCF_Invoke(DeleteControl, "", name) end)
    return true
end
--  on = 这一显示帧是否在烧；返回是否仍挂着火
local function BurnOverlay(view, on, unit, up, frameDt)
    if on ~= true then
        if type(view) == "table" and view.fireName ~= nil then KillMobFire(view) end
        return false
    end
    local actor = (type(view) == "table") and view.actor or nil
    if type(actor) ~= "table" then return false end
    if type(AddSpriteControl) ~= "function" then return false end
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if x == nil or y == nil then return false end
    if up ~= 1 and up ~= -1 then up = -1 end
    local u = tonumber(unit)
    if u == nil or u <= 0 then u = CellSize() end
    local fw, fh, lift, _, fz, additive = FireCfg()
    local w, h = u * fw, u * fh
    local px = x - w * 0.5
    local base = y + up * lift * u
--  和玩家一致（位置一律按"左上角"算）：
--    up = -1：火从脚底往上长 -> 左上角 y = 脚底 - 高度
--    up = +1：生物倒挂，火从脚底往世界 +y 长 -> 左上角 y = 脚底
    local py = (up == 1) and base or (base - h)
    local sprite = FireSprite()
    if view.fireName == nil then view.fireName = FireControlName(view) end
    local name = view.fireName
--  尺寸 / 位置 / 贴图变化才写引擎：每帧都 Delete+Add 会闪
    local rebuild = (view.fireOn ~= true) or view.fireW ~= w or view.fireH ~= h
    WorldFrame(function()
        if rebuild then
--  同名残留先删（只在真的存在时删，免得平白多一次引擎调用）
            if type(DeleteControl) == "function" and CtlExists("", name) then
                MCF_Invoke(DeleteControl, "", name)
            end
            MCF_Invoke(AddSpriteControl, "", name, sprite, FIRE_ANCHOR_TL,
                { x = w, y = h, z = 0 }, { x = px, y = py, z = fz }, true)
            if additive and type(SetSpriteAdditive) == "function" then
                MCF_Invoke(SetSpriteAdditive, "", name, true)
            end
            view.fireW, view.fireH, view.fireSprite = w, h, sprite
            view.fireX, view.fireY, view.fireZ = px, py, fz
        else
            if view.fireX ~= px or view.fireY ~= py or view.fireZ ~= fz then
                if type(SetControlRelativePos) == "function" then
                    local pos = (type(Vec3) == "function") and Vec3(px, py, fz) or { x = px, y = py, z = fz }
                    MCF_Invoke(SetControlRelativePos, "", name, pos)
                end
                view.fireX, view.fireY, view.fireZ = px, py, fz
            end
            if view.fireSprite ~= sprite and type(SetControlSpriteByParent) == "function" then
                local ok, res = MCF_Invoke(SetControlSpriteByParent, "", name, sprite)
                if ok and res ~= false then view.fireSprite = sprite end
            end
        end
    end)
    view.fireOn = true
    return true
end
M.BurnOverlayForTest = BurnOverlay
--  本机表现层：建 / 更 / 拆特效
local function NewView(rec)
    if type(MCFActors) ~= "table" or type(MCFActors.Actor) ~= "table" then return nil end
    local New = MCFActors.Actor.New
    if type(New) ~= "function" then return nil end
    local def = M.Def(rec.def)
    local skin = M.SkinFor(rec)
    local ok, actor = MCF_Invoke(New, {
        skin = skin, x = rec.x, y = rec.y, unit = CellSize(), upSign = UpSign(),
    })
    if not ok or type(actor) ~= "table" then return nil end
--  ★ 每只怪一份自己的 skin.parts：骷髅的弓要按拉弓进度换贴图（tool_mcf_bow_pulling_*）。
--    Actor.New 把 skin 当 **id 字符串** 走 Skin.Get()，拿回来的是全局共享模型；
--    直接改 Skin.models[id].parts 会让所有骷髅同时换同一张弓。
--    所以建完 actor 后把 skin 换成"浅拷贝 + 深一层 parts / parts.hold"。
    if type(actor.skin) == "table" and type(actor.skin.parts) == "table"
        and type(actor.skin.parts.hold) == "table"
        and type(actor.skin.parts.hold.stageEffects) == "table" then
        local partsCopy = {}
        for k, v in pairs(actor.skin.parts) do partsCopy[k] = v end
        if type(partsCopy.hold) == "table" then
            local holdCopy = {}
            for k, v in pairs(partsCopy.hold) do holdCopy[k] = v end
            partsCopy.hold = holdCopy
        end
        local skinCopy = {}
        for k, v in pairs(actor.skin) do skinCopy[k] = v end
        skinCopy.parts = partsCopy
        actor.skin = skinCopy
    end
    actor.facingManual = true
    actor.facing = (rec.facing == -1) and -1 or 1
    actor.aimEnabled = false
-- 村民 / 守卫的腿遮罩跟着朝向一起翻（护腿、靴子贴图左右不对称）
    actor.mirrorArmor = true
    if type(rec.armor) == "table" and type(actor.SetArmor) == "function" then
        MCF_Invoke(actor.SetArmor, actor, rec.armor)
    end
    MCF_Invoke(actor.Play, actor, (def ~= nil and def.anims.idle) or "idle")
    return { actor = actor, anim = def ~= nil and def.anims.idle or "idle",
        armorKey = (type(rec.armor) == "table") and "on" or "", skinId = skin }
end
--  手持贴图分级（骷髅拉弓）：rec.drawProgress 是行为层写的 0~1 进度，
--  0 = 收弓（原贴图），>0 按三段换成 pulling_0/1/2。
--  ★ 改名不会立刻建特效：03_animation 的 PlacePart 会用同一个槽位"先建新的再删旧的"，
--    所以这里只改 part 上的 effect 字段，换图发生在同帧的 ApplyPose 里。
local function ApplyHoldStage(rec, view)
--  ★ 皮肤挂在 actor 上（view = { actor, anim, armorKey }，没有 view.skin）：
--    这里原来读 view.skin 永远是 nil → 直接 return，分级贴图一次都没换过
--    （用户反馈"拉弓时弓的纹理不变"的真正原因）。
    local skin = nil
    local actor = (type(view) == "table") and view.actor or nil
    if type(actor) == "table" then skin = actor.skin end
    if type(skin) ~= "table" and type(view) == "table" then skin = view.skin end
    local part = (type(skin) == "table" and type(skin.parts) == "table")
        and skin.parts.hold or nil
    if type(part) ~= "table" or type(part.stageEffects) ~= "table"
        or #part.stageEffects < 1 then
        return
    end
    local p = tonumber(rec.drawProgress) or 0
    local idx = 0
    if p > 0 then
        if p < 0.34 then idx = 1
        elseif p < 0.67 then idx = 2
        else idx = 3 end
    end
    if idx > #part.stageEffects then idx = #part.stageEffects end
    local mainEff = part.baseEffect or part.effect
    local mirEff = part.baseMirror or part.mirrorEffect
    if idx > 0 and type(part.stageEffects[idx]) == "string" then
        mainEff = part.stageEffects[idx]
        mirEff = (type(part.stageMirror) == "table" and part.stageMirror[idx]) or mainEff
    end
    if part.effect ~= mainEff then
        part.effect = mainEff
        part.mirrorEffect = mirEff
        part.hurtEffect = mainEff
        part.hurtMirrorEffect = mirEff
    end
end
-- 给离线用例留一个入口（harness 里验"分级贴图真的换了"）
M.ApplyHoldStageForTest = ApplyHoldStage
--  攻击结算（本机）：生物每次"出手"都会在共享记录上写一个 attackFrame，
--  各端看到这个帧号变化时各自判断"挨打的是不是我"——只有受害者那一端真的扣血。
--  这样既不需要额外的网络事件，也不会出现多端重复扣血。
local function ApplyLocalHit(rec, view)
    if type(rec) ~= "table" or view == nil then return end
    local f = tonumber(rec.attackFrame)
    if f == nil or view.lastHitFrame == f then return end
    view.lastHitFrame = f
    local def = M.Def(rec.def)
    if def == nil or (def.attackDamage <= 0 and tonumber(rec.strikeDamage) == nil) then return end
    --  只有"目标就是本机人物"才结算
    if type(MCFPlayers) ~= "table" then return end
    local pid = nil
    if type(Grid) == "table" and type(Grid.BedWarsVillagers) == "table"
        and type(Grid.BedWarsVillagers.LocalPid) == "function" then
        pid = Grid.BedWarsVillagers.LocalPid()
    end
    local victim = rec.bmTag and rec.bmVictim or rec.target
    if rec.def == "iron_golem" and rec.behaviorTargetKind == "player" and rec.provokePid ~= nil then
        victim = rec.provokePid
    end
    if pid == nil and type(mcf_player_self_pid) == "function" then
        local okP, resP = MCF_Invoke(mcf_player_self_pid)
        if okP and type(resP) == "table" then pid = tonumber(resP.pid) end
    end
    if pid==nil or tonumber(victim)~=tonumber(pid) then return end
    if rec.bmTag and (data.mcfFrame or 0)-f>=def.attackCooldown then return end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok then actor = got end
    end
    if type(actor) ~= "table" then return end
    local vitals = MCFPlayers.Vitals
    if type(vitals) ~= "table" or type(vitals.HurtLocal) ~= "function" then return end
    local frameNow = tonumber(data.mcfFrame) or 0
    local source = "mob:" .. tostring(rec.def or "mob")
    local burnSec = nil
    if type(MCFSkyBurn) == "table" then
        local sec = tonumber(MCFSkyBurn.contactBurnSeconds)
        if sec ~= nil and sec > 0 and M.IsBurning(rec.id, frameNow) then burnSec = sec end
    end
    local hit = (rec.bmTag and tonumber(rec.bmStrike)) or tonumber(rec.strikeDamage) or def.attackDamage -- 出手帧伤害：支持按武器覆写
    if burnSec ~= nil then
        MCF_Invoke(vitals.HurtLocal, actor, hit, source, frameNow, 0, burnSec)
    else
        MCF_Invoke(vitals.HurtLocal, actor, hit, source, frameNow)
    end
end
--  村民死亡音效：按 mobId 记账，每只只播一次（Reset 清表）。
--  记账不能挂在 view 上：view 会随维度切换 / 播完被销毁。
local function PlayVillagerDeaths(rec, id)
    local seen = M.villagerDeaths
    if seen == nil then seen = {}; M.villagerDeaths = seen end
    if type(rec) ~= "table" or seen[id] == true then return false end
    if rec.def ~= "villager" and rec.def ~= "villager_shop" then return false end
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table"
        or type(Grid.Sound.VillagerAt) ~= "function" then return false end
    seen[id] = true
    MCF_Invoke(Grid.Sound.VillagerAt, "death", rec.x, rec.y)
    return true
end
--  每显示帧调用：把共享记录摆成特效
--  注意 dt 必须自己按 GetRealTime 求：本函数挂在 OnDraw 上，而引擎并没有
--  把 timeDelta 传进 OnDraw（文档里只有 OnUpdate）。这里若信形参，dt 恒为 0，
--  Tick 永远推不动时钟 —— 表现就是"村民腿不摆、只有手臂在动"。
--  苦力怕引信闪白（用户需求："跟 TNT 一样，一会变白一会恢复，间隔 0.5 秒"）：
--  每隔 fuseFlashSeconds 秒白一下（白 fuseFlashSecondsHold 秒就恢复），不是常亮也不是 3 帧脉冲。
--  复用受击那条通道（苦力怕的 hurtEffect 本来就是白闪贴图），渲染层一行都不用改。
--  返回：本显示帧要闪白就返回"白多久（秒）"，不闪返回 nil。抽成函数便于离线用例直接用帧号验节奏。
local function FuseFlashHold(rec, ff)
    if type(rec) ~= "table" then return nil end
    local fuseAt = tonumber(rec.fuseAt)
    if fuseAt == nil or ff >= fuseAt then return nil end
    local cc = nil
    if type(MCFMonsterConfig) == "table" then cc = MCFMonsterConfig.creeper end
    local flashSec, holdSec = 0.5, 0.08
    if type(cc) == "table" then
        local v = tonumber(cc.fuseFlashSeconds)
        if v ~= nil and v > 0.05 then flashSec = v end
        local h = tonumber(cc.fuseFlashSecondsHold)
        if h ~= nil and h > 0 then holdSec = h end
    end
--  ff 是物理帧（25Hz）：0.5 秒 ≈ 13 帧，只在每段的第一帧闪一次
    local every = math.max(1, math.floor(flashSec * 25 + 0.5))
    local fuseStart = math.floor(tonumber(rec.fuseStart) or ff)
    if (ff - fuseStart) % every ~= 0 then return nil end
    return holdSec
end
M.FuseFlashForTest = FuseFlashHold
function M.Draw(nowSec, dt)
    local box = Shared(false)
    if box == nil then
        --  战斗结束 / 换模式：把残留的表现层清掉
        if next(M.views) ~= nil then M.ClearViews(true) end
        return
    end
    local now = tonumber(nowSec) or 0
--  自己算两帧间隔：优先用引擎秒表，拿不到就退回"物理帧固定 25Hz"
    local frameDt = 0
    local last = M.lastDrawNow
    if last ~= nil and now > last then
        frameDt = now - last
    end
    if frameDt <= 0 then
        local f = tonumber(data ~= nil and data.mcfFrame) or 0
        local prevF = M.lastDrawFrame
        if prevF ~= nil and f > prevF then
            frameDt = (f - prevF) / 25
        end
    end
    M.lastDrawNow = now
    M.lastDrawFrame = tonumber(data ~= nil and data.mcfFrame) or M.lastDrawFrame
--  掉帧保护：一帧最多推进 0.1 秒，与玩家侧口径一致
    if frameDt < 0 then frameDt = 0 end
    if frameDt > 0.1 then frameDt = 0.1 end
    if frameDt <= 0 then frameDt = tonumber(dt) or 0 end
--  火焰动画时钟：整帧 +1，单位 = 显示帧（和玩家 buffbar 的 BB.frame 同口径）
    M.fireFxFrame = (tonumber(M.fireFxFrame) or 0) + 1
    local live = {}
    local myDim = M.ViewDim()
    local ids = M.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        --  死亡音效放在维度判断之外：别的维度死的村民也要响，
        --  否则切过去才补播一声（听着像"到了才死"）。
        if type(rec) == "table" and rec.alive ~= true then
            PlayVillagerDeaths(rec, ids[i])
        end
--  ★ 维度隔离：生物只画"和本机视图同一维度"的那一份。
--    别的维度的记录不建控件，已经在场的立刻收掉，切换维度不会留下残影；
--    记录本身不动，切回来立刻重新出现。
        if type(rec) == "table" and M.DimOf(rec) == myDim then
            live[ids[i]] = true
            local view = M.views[ids[i]]
            if rec.alive ~= true then
                --  自爆（苦力怕）：整只炸没了，不播倒地，当帧就收掉
                if rec.poof == true then
                    if view ~= nil then
                        KillMobFire(view)
                        MCF_Invoke(view.actor.Destroy, view.actor)
                        M.views[ids[i]] = nil
                        live[ids[i]] = nil
                    end
                --  死亡：播一次 die 就收掉
                elseif view ~= nil and view.dying ~= true then
                    view.dying = true
                    local def = M.Def(rec.def)
                    if def ~= nil then MCF_Invoke(view.actor.Play, view.actor, def.anims.die) end
                    view.anim = "die"
                end
                if view ~= nil then
                    MCF_Invoke(view.actor.Tick, view.actor, frameDt, now)
                    MCF_Invoke(view.actor.ApplyPose, view.actor, now, frameDt)
                    if view.diedAt == nil then view.diedAt = now end
                    if now - (view.diedAt or now) > 2.5 then
                        KillMobFire(view)
                        MCF_Invoke(view.actor.Destroy, view.actor)
                        M.views[ids[i]] = nil
                        live[ids[i]] = nil
                    end
                end
            else
                if view == nil or (view.skinId ~= nil and view.skinId ~= M.SkinFor(rec)) then
                    if view ~= nil and view.actor ~= nil then
                        KillMobFire(view)
                        MCF_Invoke(view.actor.Destroy, view.actor)
                    end
                    view = NewView(rec)
                    M.views[ids[i]] = view
                end
                if view ~= nil then
--  火焰控件按记录 id 命名（FireControlName），别让几只怪共用同一块
                    view.uid = ids[i]
                    local actor = view.actor
                    local prevX, prevY = actor.x, actor.y
                    actor.x, actor.y = rec.x, rec.y
                    actor.facing = (rec.facing == -1) and -1 or 1
--  水平速度（格/秒，与玩家 actor.speedX 同一单位）：供共用播放速度公式判断 idle / walk
                    if frameDt > 1e-6 then
                        local u = tonumber(actor.unit) or 0
                        if u <= 0 then u = CellSize() end
                        actor.speedX = ((actor.x or 0) - (prevX or 0)) / u / frameDt
                    else
                        actor.speedX = 0
                    end
                    local isPiglinFamily = (rec.def == "monster_piglin" or rec.def == "monster_zombified_piglin")
                    if isPiglinFamily and type(MCFMonsters) == "table"
                        and type(MCFMonsters.UpdateMobView) == "function" then
                        MCF_Invoke(MCFMonsters.UpdateMobView, rec, view, frameDt, now)
                    else
                        local want = rec.anim or "idle"
                        view.anim = want
                        local def = M.Def(rec.def)
                        local moving = (def ~= nil) and (want == def.anims.walk)
                        local stride = moving and actor.skin and actor.skin.walkStride
                        if stride and stride > 0 then
                            if actor.animName ~= want then MCF_Invoke(actor.Play, actor, want) end
                            local distance = math.abs(actor.x - prevX)
                            if distance == 0 and def.climb then
                                distance = math.max(0, (actor.y - prevY) * actor.upSign)
                            end
                            if actor.comp then
                                local cycles = (distance / (actor.unit * stride)) % 1
                                actor.speed = 1
                                MCF_Invoke(actor.Tick, actor, cycles * actor.comp.T / MCFActors.ActorSettings.ANIM_FPS, now)
                            end
                        elseif type(actor.DriveAnim) == "function" then
                            MCF_Invoke(actor.DriveAnim, actor, want, frameDt, now, moving)
                        else
                            MCF_Invoke(actor.Play, actor, want)
                            MCF_Invoke(actor.Tick, actor, frameDt, now)
                        end
                    end
                    ApplyLocalHit(rec, view)
--  骷髅拉弓分级贴图：必须在 ApplyPose 之前把 part.effect 换成当前那一段
                    ApplyHoldStage(rec, view)
--  受击泛红：hurtFrame 变了就闪一次（各端各自播，只是本机表现）
                    local hf = tonumber(rec.hurtFrame)
                    if hf ~= nil and view.hurtFrame ~= hf then
                        view.hurtFrame = hf
                        if type(actor.FlashHurt) == "function" then
                            MCF_Invoke(actor.FlashHurt, actor, now, 0.25)
                        end
--  受伤"心"粒子：与玩家受伤同一套（fx_hurt），掉几点血冒几颗
                        SpawnHurtHearts(view, rec, rec.hurtAmount)
                    end
--  露天灼烧：真·着火叠加层（和玩家身上那份火焰同贴图），跟着身体走
                    local ff = math.floor(tonumber(data.mcfFrame) or 0)
                    local burnSt = nil
                    if M.burn ~= nil then burnSt = M.burn[ids[i]] end
                    local burnOn = (burnSt ~= nil and ff < (tonumber(burnSt.untilF) or 0))
                    BurnOverlay(view, burnOn, tonumber(actor.unit) or CellSize(), UpSign(), frameDt)
--  苦力怕引信闪白（用户需求："跟 TNT 一样，一会变白一会恢复，间隔 0.5 秒"）：
--  节奏由 FuseFlashHold 算（抽出去是为了离线用例能直接拿帧号验）。
                    local flashHold = FuseFlashHold(rec, ff)
                    if flashHold ~= nil and type(actor.FlashHurt) == "function" then
                        MCF_Invoke(actor.FlashHurt, actor, now, flashHold)
                    end
                    MCF_Invoke(actor.ApplyPose, actor, now, frameDt)
                end
            end
        end
    end
    --  共享记录没了的：直接销毁
    for id, view in pairs(M.views) do
        if live[id] ~= true then
            KillMobFire(view)
            MCF_Invoke(view.actor.Destroy, view.actor)
            M.views[id] = nil
        end
    end
end
--  清空表现层
function M.ClearViews(keepShared)
    for id, view in pairs(M.views) do
        if type(view) == "table" and view.actor ~= nil then
            KillMobFire(view)
            MCF_Invoke(view.actor.Destroy, view.actor)
        end
        M.views[id] = nil
    end
    if keepShared ~= true and type(data) == "table" then
        data.mcfMobs = { seq = 0, list = {} }
        data.mcfVillagerOpen = {}
    end
end
--  新一局 / 换模式
function M.Reset()
    M.ClearViews(nil)
    M.views = {}
    M.skinCache = {}
    M.villagerDeaths = {}
    M.burn = {}
end
--  给外部（比如商店交互）用：按 id 取记录
function M.Get(id)
    local box = Shared(false)
    if box == nil then return nil end
    return box.list[tostring(id)]
end
--  命中测试：世界坐标 (x,y) 附近最近的生物；返回 rec, dist
function M.HitTest(x, y, radius)
    local box = Shared(false)
    if box == nil then return nil end
    local px, py = tonumber(x), tonumber(y)
    if px == nil or py == nil then return nil end
    local best, bestD = nil, (tonumber(radius) or math.huge)
    local myDim = M.ViewDim()
    local ids = M.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
--  只认本机视图维度里的生物：别处维度的生物不可见，也不该被点到
        if type(rec) == "table" and rec.alive == true and M.DimOf(rec) == myDim then
            local dx, dy = rec.x - px, rec.y - py
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= bestD then best, bestD = rec, d end
        end
    end
    return best, bestD
end
--  近战候选：本机视图维度内、活着、在身前 reach 内的可打击生物。
--  口径与打玩家一致：水平 reach、竖直 1.2 格（同层 / 一格台阶都够）、
--  只在 face 那一侧；视线检查由调用方补（它才知道攻击者位置）。
--  只收 tag = "animal"：村民等交互实体保持无敌，免得商店村民被顺手砍掉。
--  opts.loose = true 是"宽松兜底"：竖直放到 1.6 格、身前容差放到
--  0.35 格、距离放到 reach×1.15；仍然只认本机视图维度内的生物。
--  能不能被玩家 / 射弹打到：动物 + 怪物。
--  村民之类的交互实体保持无敌（不然商店村民会被顺手砍掉），
--  所以这里必须用白名单，不能写成 tag ~= "villager"。
-- 血月怪保留 bm_ 前缀 tag 供模式结算，靠 hostile 标记纳入玩家可击打目标；fromMob 表示怪物射出的箭
function M.IsHittable(rec, fromMob)
    if type(rec) ~= "table" or rec.alive ~= true then return false end
    local tag = rec.tag
    if tag == "animal" then return true end
    if tag == "monster" then return fromMob ~= true end
    if tag == "golem" then return true end
    if fromMob ~= true and rec.hostile == true and type(tag) == "string"
        and string.sub(tag, 1, 3) == "bm_" then
        return true
    end
    return false
end
local function IsHittable(rec)
    return M.IsHittable(rec, false)
end
function M.HitCandidates(ax, ay, reach, face, unit, opts)
    local box = Shared(false)
    if box == nil then return {} end
    local px, py = tonumber(ax), tonumber(ay)
    local r = tonumber(reach)
    if px == nil or py == nil or r == nil or r <= 0 then return {} end
    local u = tonumber(unit) or CellSize()
    if u <= 0 then u = CellSize() end
    local f = (tonumber(face) == -1) and -1 or 1
    local loose = (type(opts) == "table" and opts.loose == true)
    local vert = u * (loose and 2.4 or 1.8)
    local backSlack = -u * (loose and 0.45 or 0.15)
    local maxDist = loose and (r * 1.2) or r
    local aim = (type(opts) == "table" and type(opts.aim) == "table") and opts.aim or nil
    local aimX = aim and tonumber(aim.x) or nil
    local aimY = aim and tonumber(aim.y) or nil
    local up = -1
    if type(mcf_api_GetUpSign) == "function" then
        local okU, signU = pcall(mcf_api_GetUpSign)
        if okU and tonumber(signU) == 1 then up = 1 end
    end
    local out = {}
    local myDim = M.ViewDim()
    local ids = M.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if IsHittable(rec) and M.DimOf(rec) == myDim then
            local rx, ry = tonumber(rec.x), tonumber(rec.y)
            if rx ~= nil and ry ~= nil then
                local def = M.Def(rec.def)
                local bodyH = ((def and tonumber(def.height)) or 1.9) * u
                local bodyTopY = ry + up * bodyH
                local dx = rx - px
                local centerY = ry + up * bodyH * 0.5
                local dy = centerY - py
                local inVert = false
                if up < 0 then
                    inVert = (py >= bodyTopY - vert * 0.5 and py <= ry + vert)
                else
                    inVert = (py <= bodyTopY + vert * 0.5 and py >= ry - vert)
                end
                if dx * f >= backSlack and inVert and math.abs(dy) <= bodyH * 0.5 + vert then
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d <= maxDist then
                        local hitY = centerY
                        if aimY ~= nil then
                            if up < 0 and aimY < ry and aimY > bodyTopY then hitY = aimY
                            elseif up > 0 and aimY > ry and aimY < bodyTopY then hitY = aimY end
                        end
                        local sx, sy = rx, hitY
                        if aimX ~= nil and aimY ~= nil then
                            local ox, oy = sx - aimX, sy - aimY
                            out[#out + 1] = { id = rec.id, x = sx, y = sy, dist = math.sqrt(ox * ox + oy * oy), aimDist2 = ox * ox + oy * oy }
                        else
                            out[#out + 1] = { id = rec.id, x = sx, y = sy, dist = d }
                        end
                    end
                end
            end
        end
    end
    return out
end
--  所有活着的可命中记录（含 tag / dim / 坐标）：给射弹命中检测遍历用。
--  收 tag = "animal" 与 "monster"，村民等交互实体不参与。
function M.ListAlive()
    local box = Shared(false)
    local out = {}
    if box == nil then return out end
    local ids = M.Sorted()
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if IsHittable(rec) then
            out[#out + 1] = rec
        end
    end
    return out
end
--  离某点最近的可命中生物（不看维度 / 朝向）：只给诊断日志用，--  用来区分"这一刀附近根本没有生物"和"有生物但候选被筛掉"。
function M.NearInfo(x, y, radius)
    local box = Shared(false)
    if box == nil then return nil end
    local px, py = tonumber(x), tonumber(y)
    if px == nil or py == nil then return nil end
    local maxD = tonumber(radius) or math.huge
    local ids = M.Sorted()
    local best, bestD = nil, nil
    for i = 1, #ids do
        local rec = box.list[ids[i]]
        if IsHittable(rec) then
            local rx, ry = tonumber(rec.x), tonumber(rec.y)
            if rx ~= nil and ry ~= nil then
                local dx, dy = rx - px, ry - py
                local d = math.sqrt(dx * dx + dy * dy)
                if d <= maxD and (bestD == nil or d < bestD) then
                    best, bestD = rec, d
                end
            end
        end
    end
    if best == nil then return nil end
    return {
        id = best.id, dist = bestD,
        dx = tonumber(best.x) - px, dy = tonumber(best.y) - py,
        dim = M.DimOf(best), viewDim = M.ViewDim(),
    }
end
--  受击击退：水平初速（格/秒）会被物理帧逐帧衰减；竖直按 80% 给向上初速
local KB_SPEED_CELLS = 5.0
local KB_UP_RATIO = 0.8
--  护甲减伤（只对"打生物"生效；玩家自己的护甲在 vitals 那边单独结算）：
--  点数 = 材质基数 × 部位占比，四件相加后按 p / (p + 4) 折算 ——
--  满铁甲约 56%（原版满铁 60%），越堆越接近 100% 但永远到不了，不出无敌怪。
--  ★ 用固定顺序的数组而不是 pairs 遍历：求和顺序固定，各端算出来的减伤
--    连小数位都一样，不会出现"主机判定掉 2 血、客户端显示掉 3 血"。
local ARMOR_MAT_POINTS = {
    leather = 2.0, chainmail = 2.5, copper = 3.0,
    iron = 4.0, gold = 2.0, diamond = 5.0, netherite = 6.0,
}
local ARMOR_SLOTS = { { "head", 0.35 }, { "chest", 0.45 }, { "legs", 0.30 }, { "feet", 0.20 } }
local function ArmorReduction(armor, isBm)
    if type(armor) ~= "table" then return 0 end
    local p = 0
    for i = 1, #ARMOR_SLOTS do
        local mat = armor[ARMOR_SLOTS[i][1]]
        if type(mat) == "string" then
            local base = ARMOR_MAT_POINTS[mat]
            if base ~= nil then p = p + base * ARMOR_SLOTS[i][2] end
        end
    end
    if p <= 0 then return 0 end
    local scale = 1
    if isBm then
        local mc = (type(Mode) == "table" and type(Mode.config) == "table") and Mode.config.Bloodmoon or nil
        local bm = (type(mc) == "table" and type(mc.config) == "table") and mc.config or nil
        local ac = (type(bm) == "table" and type(bm.Armor) == "table") and bm.Armor or nil
        local v = (type(ac) == "table") and tonumber(ac.ReductionScale) or nil
        if v ~= nil and v >= 0 and v <= 1 then scale = v end
    end
    return (p / (p + 4)) * scale
end
--  血条 / 受伤表现要用的数值（表现层 & 玩家血条模块共用）
--  返回 hp, hpMax, hostile
function M.Health(rec)
    if type(rec) ~= "table" then return 0, 0, true end
    local def = M.Def(rec.def)
    local max = (rec.bmTag and tonumber(rec.maxHp)) or (def ~= nil and tonumber(def.hp)) or 1 -- 本次生成的生命上限
    if max <= 0 then max = 1 end
    local hp = tonumber(rec.hp)
    if hp == nil or hp ~= hp then hp = max end
    if hp < 0 then hp = 0 elseif hp > max then hp = max end
    local hostile = true
    if def ~= nil and def.hostile ~= true then hostile = false end
    return hp, max, hostile
end
--  生物的碰撞体高度（格）：优先取最终皮肤的模型身高，缺省回退到 1.9 格。
function M.BodyHeight(rec)
    if type(rec) ~= "table" then return nil end
    local h = nil
    if type(MCFActors) == "table" and type(MCFActors.Skin) == "table"
        and type(MCFActors.Skin.Get) == "function" then
        local sid = M.SkinFor(rec)
        if sid ~= nil then
            local ok, sd = MCF_Invoke(MCFActors.Skin.Get, sid)
            if ok and type(sd) == "table" then h = tonumber(sd.height) end
        end
    end
    if h == nil or h <= 0 then
        local def = M.Def(rec.def)
        h = (def ~= nil and tonumber(def.height)) or nil
    end
    if h == nil or h <= 0 or h > 8 then h = 1.9 end
    return h
end
--  头顶血条的抬升高度（世界单位）：按生物体高再留 40 单位空隙。
function M.BarLift(rec)
    local h = M.BodyHeight(rec) or 1.9
    local unit = CellSize()
    return h * unit + 40
end
--  受击结算：只由共同事件 MCF_MobHit 触发，各端读同一份 data 扣同一次血。
--  dmg = 正整数；dir = ±1，击退方向（指向远离攻击者的一侧）；windH/windU 为可选风爆初速（格/秒），
--  quiet = true 时只掉血（灼烧这类持续伤害），不给击退与受击僵直；
--  fireCause = true 时这一下算火属性击杀（火焰附加武器 / 死亡瞬间仍在燃烧）。
-- 读取玩家主手物品的抢夺附魔等级：直接读共享玩家记录的 hotbarIndex 与背包槽附魔，全端一致。
local function PlayerLootingLevel(pid)
    local id = tonumber(pid)
    if id == nil or id < 1 or id > 159999 or id ~= math.floor(id) then return 0 end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 0 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 0 end
    local prec = byId[tostring(id)]
    if type(prec) ~= "table" or type(prec.slots) ~= "table" then return 0 end
    local base = 27
    if type(MCFPlayers) == "table" and tonumber(MCFPlayers.MAIN_COUNT) ~= nil then
        base = math.floor(tonumber(MCFPlayers.MAIN_COUNT))
    end
    local idx = math.floor(tonumber(prec.hotbarIndex) or 1)
    if idx < 1 then idx = 1 end
    local slot = base + idx
    local entry = prec.slots[slot]
    if type(entry) ~= "table" then return 0 end
    local ench = entry.ench
    if type(ench) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        local okU, u = pcall(MCF_ENCH.Unpack, ench)
        ench = (okU and type(u) == "table") and u or nil
    end
    if type(ench) ~= "table" then return 0 end
    local lv = math.floor(tonumber(ench.looting) or 0)
    if lv < 0 then lv = 0 end
    return lv
end
function M.ApplyHit(id, damage, dir, quiet, fireCause, srcPid, windH, windU)
    local rec = M.Get(id)
    if type(rec) ~= "table" or rec.alive ~= true then return false end
    if rec.def == "iron_golem" and type(MCFGolem) == "table" and quiet ~= true and MCFGolem.IsPlayerDamageImmune() then
        if srcPid ~= nil and tonumber(srcPid) ~= -1 then return false end
    end
    local n = math.floor(Num(damage, 0))
    if n <= 0 then return false end
    local def = M.Def(rec.def)
    local f = math.floor(Num(data.mcfFrame, 0))
--  玩家主动命中（非灼烧）时记录伤害归属与主手抢夺等级；僵尸猪灵额外向同伴扩散仇恨
    if quiet ~= true and srcPid ~= nil then
        local attacker = tonumber(srcPid)
        if attacker ~= nil and attacker == math.floor(attacker)
            and attacker >= 1 and attacker <= 159999 then
            rec.lastPlayerPid = attacker
            rec.lastPlayerHitFrame = f
            rec.lastLootingLv = PlayerLootingLevel(attacker)
            if rec.def == "monster_zombified_piglin"
                and type(MCFMonsters) == "table"
                and type(MCFMonsters.OnZombifiedPiglinAttacked) == "function" then
                MCF_Invoke(MCFMonsters.OnZombifiedPiglinAttacked, rec, attacker, f)
            end
        end
    end
--  穿了护甲的怪先过一遍减伤：减完至少留 1 点，否则满甲怪等于无敌
    local reduce = ArmorReduction(rec.armor, rec.bmTag ~= nil)
    if reduce > 0 then n = math.max(1, math.floor(n * (1 - reduce) + 0.5)) end
    local hp = Num(rec.hp, nil)
    if hp == nil then hp = (def ~= nil and def.hp) or 1 end
    rec.hp = hp - n
    rec.hurtFrame = f
--  这一下实际掉了多少血：表现层按它决定"冒几颗心"（和玩家受伤一致）
    rec.hurtAmount = n
--  击退：水平给速度冲量（逐帧衰减，吃地形碰撞），竖直同一下给 80% 的向上初速；
--  一次性挪位会瞬移穿墙，也没法表现"被打得脚离地"。
    local unit = CellSize()
    local d = (tonumber(dir) == -1) and -1 or 1
    if quiet ~= true then
        rec.kbVX = d * KB_SPEED_CELLS * unit
        rec.kbUp = KB_SPEED_CELLS * KB_UP_RATIO
        local wh, wu = tonumber(windH), tonumber(windU)
        if wh ~= nil and wu ~= nil then
            rec.kbVX = d * wh * unit
            rec.kbUp = wu
        end
    end
    if rec.hp <= 0 then
        rec.hp = 0
        rec.alive = false
        rec.diedFrame = nil
--  火属性击杀写进共享记录：掉落轮据此把肉换成烤熟的（quiet 只有灼烧 / 岩浆接触，同样算火）
        rec.deathFire = (quiet == true or fireCause == true) and true or nil
        local lootRules = (type(MCFMobLootRules) == "table") and MCFMobLootRules or nil
        local creditFrames = math.max(0, math.floor(Num(lootRules and lootRules.playerCreditFrames, 125)))
        local directAttacker = tonumber(srcPid)
        local directPlayer = quiet ~= true and directAttacker ~= nil
            and directAttacker >= 1 and directAttacker <= 159999
        local lastP = tonumber(rec.lastPlayerPid)
        local lastF = tonumber(rec.lastPlayerHitFrame)
        local recentPlayer = lastP ~= nil and lastP >= 1 and lastP <= 159999
            and lastF ~= nil and (f - lastF) >= 0 and (f - lastF) <= creditFrames
        if directPlayer or recentPlayer then
            rec.killedByPlayer = true
            rec.killerPid = directPlayer and directAttacker or lastP
            local lvNow = tonumber(rec.lastLootingLv) or 0
            if lvNow <= 0 and rec.killerPid ~= nil then lvNow = PlayerLootingLevel(rec.killerPid) end
            rec.lootingLv = math.max(0, math.floor(lvNow))
        end
        MobLogLimited("kill:" .. tostring(id), "mob killed id=" .. tostring(id)
            .. " def=" .. tostring(rec.def) .. " dim=" .. tostring(M.DimOf(rec)))
        return true
    end
--  受击僵直：借动物行为里的 idleUntil 停一拍（10 帧），看得出来被打了一下。
--  灼烧（quiet）不给僵直，否则每秒被冻 10 帧，等于走不动路。
    if quiet ~= true and Num(rec.idleUntil, 0) < f then rec.idleUntil = f + 10 end
    if rec.def == "iron_golem" and quiet ~= true and srcPid ~= nil and tonumber(srcPid) ~= -1
        and type(MCFGolem) == "table" and type(MCFGolem.OnPlayerHit) == "function" then
        MCF_Invoke(MCFGolem.OnPlayerHit, rec, tonumber(srcPid))
    end
    return true
end
--  解析可选第6段风爆初速 h:u（格/秒整数）：非法或超范围（h 0..200，u -100..200）返回 nil。
local function DecodeWindTag(tag)
    local a, b = string.match(tostring(tag or ""), "^(%d+):(%-?%d+)$")
    if a == nil or b == nil then return nil end
    local h, u = tonumber(a), tonumber(b)
    if h < 0 or h > 200 or u < -100 or u > 200 then return nil end
    return h, u
end
--  共同事件入口（根 script.lua 的 MCF_MobHit 转进来）。
--  五段包：mob_id|dmg|dir|flags|src；flags 可为空、q、f，src 为玩家编号或 -1。
--  兼容旧三段包、旧四段 |q / |f 包、旧四段包尾来源包与旧五段包；可选第6段为风爆 h:u（格/秒整数）。
function M.OnHitEvent(packet)
    local packetStr = tostring(packet or "")
    local parts = {}
    for part in (packetStr .. "|"):gmatch("(.-)|") do
        parts[#parts + 1] = part
    end
    local count = #parts
    if count < 3 or count > 6 then return false end
    local id, dmg, dir = parts[1], parts[2], parts[3]
    if id == nil or dmg == nil or dir == nil then return false end
    if id:match("^mob_%d+$") == nil then return false end
    if dmg:match("^%-?%d+$") == nil or dir:match("^%-?%d+$") == nil then return false end
    local flagStr = ""
    local attackerPid = -1
    local windH, windU = nil, nil
    if count == 4 then
        flagStr = parts[4]
        if flagStr:match("^[qf]+$") == nil then
            if flagStr:match("^%-?%d+$") == nil then return false end
            attackerPid = tonumber(flagStr)
            if attackerPid == nil or attackerPid ~= math.floor(attackerPid) then return false end
            if attackerPid ~= -1 and (attackerPid < 1 or attackerPid > 159999) then return false end
            flagStr = ""
        end
    elseif count == 5 or count == 6 then
        flagStr = parts[4]
        if flagStr ~= "" and flagStr:match("^[qf]+$") == nil then return false end
        local srcStr = parts[5]
        if srcStr == "" or srcStr:match("^%-?%d+$") == nil then return false end
        attackerPid = tonumber(srcStr)
        if attackerPid == nil or attackerPid ~= math.floor(attackerPid) then return false end
        if attackerPid ~= -1 and (attackerPid < 1 or attackerPid > 159999) then return false end
        if count == 6 then
            windH, windU = DecodeWindTag(parts[6])
            if windH == nil then return false end
        end
    end
    local quiet = flagStr:find("q", 1, true) ~= nil
--  带 q 的只有灼烧 / 岩浆接触，本身也是火属性；f 由出手端按火焰附加 / 死亡时仍在燃烧写入
    local fireCause = quiet or flagStr:find("f", 1, true) ~= nil
    return M.ApplyHit(id, tonumber(dmg), tonumber(dir), quiet, fireCause, attackerPid, windH, windU)
end
--  请求结算一次受击：近战 / 远程 / 灼烧共用这一个出口。
--  发包走共同事件 MCF_MobHit；事件层不可用时退回本机 ApplyHit。
function M.RequestHit(id, damage, dir, quiet, fireCause, srcPid, windH, windU)
    if type(id) ~= "string" or id == "" then return false end
    local n = math.floor(Num(damage, 0))
    if n <= 0 then return false end
    local attackerPid = -1
    if srcPid ~= nil then
        local raw = tonumber(srcPid)
        if raw == nil or raw ~= raw or raw == math.huge or raw == -math.huge
            or raw ~= math.floor(raw) then
            return false
        end
        attackerPid = raw
        if attackerPid ~= -1 and (attackerPid < 1 or attackerPid > 159999) then
            return false
        end
    end
    local recNow = M.Get(id)
    if recNow ~= nil and recNow.def == "iron_golem" and quiet ~= true
        and type(MCFGolem) == "table" and MCFGolem.IsPlayerDamageImmune()
        and attackerPid ~= -1 then
        return false
    end
    local d = (tonumber(dir) == -1) and -1 or 1
    local fire = (fireCause == true)
    local wh, wu = nil, nil
    if windH ~= nil and windU ~= nil and tonumber(windH) ~= nil and tonumber(windU) ~= nil then
        local s1, s2 = math.floor(tonumber(windH)), math.floor(tonumber(windU))
        wh, wu = DecodeWindTag(tostring(s1) .. ":" .. tostring(s2))
    end
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function"
        and type(MCF_Target) == "function" then
--  默认五段包 mob_id|伤害|击退方向|标记|来源；可选第6段风爆 h:u（格/秒整数）。
        local flag = ""
        if quiet == true then
            flag = "q"
        elseif fire then
            flag = "f"
        end
        local sp = tostring(attackerPid)
        local payload = id .. "|" .. tostring(n) .. "|" .. tostring(d) .. "|" .. flag .. "|" .. sp
        if wh ~= nil then payload = payload .. "|" .. tostring(wh) .. ":" .. tostring(wu) end
        local ok, sent = pcall(Grid.Api.SendEventLater, "MCF_MobHit", payload, MCF_Target("_mcf"))
        if ok and sent == true then return true end
    end
    return M.ApplyHit(id, n, d, quiet, fire or (quiet == true), attackerPid, wh, wu)
end
