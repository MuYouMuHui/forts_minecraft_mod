-- rig/control.lua —— WASD 操控（本地表现层）
MCFActors = MCFActors or {}
MCFActors.Control = {}
local Control = MCFActors.Control
-- 击退调试日志（MCF_KB_DEBUG 见 config/explosion.lua；落盘 users/<id>/log.txt）
local function KBLog(text)
    if MCF_KB_DEBUG ~= true then return end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF:KB] " .. tostring(text))
    end
end
-- 世界纵轴方向，由 script.lua 注入（+1 / -1）
Control.UpSign = 1
-- 本帧地形有没有被改动（挖方块/放方块）。由 Actors.SyncSolidCache 置位，
-- Step 读一次就清掉：地形刚变的这一帧不做"贴地吸附"，免得脚下被挖空时
-- 人被瞬间吸到下一格去。
Control.TerrainChanged = false
-- 按键状态
Control.held = {}
function Control.SetKey(key, down)
    if type(key) ~= "string" then return end
    local v = (down == true)
    Control.held[key] = v
-- 大小写兜底：万一某个引擎分支送 "Space" / "W"，这里顺手再存一份小写，
-- 下面 IsHeld / JumpKeyHeld 统一按小写查，不会漏键。
    local lowerKey = key:lower()
    if lowerKey ~= key then Control.held[lowerKey] = v end
end
function Control.IsHeld(key)
    return Control.held[key] == true
end
-- 跳跃键：主键（默认 w）+ 次键（默认 space）。
-- W 和空格都能跳。引擎不同分支给出的空格键名不完全一致，
-- 所以除了 Config 里的 keyJumpAlt，再把常见别名一起认掉。
function Control.JumpKeyHeld(cfg)
    if type(cfg) ~= "table" then return false end
    local main = cfg.keyJump
    if type(main) == "string" and Control.held[main] == true then return true end
    local alt = cfg.keyJumpAlt
    if type(alt) == "string" and Control.held[alt] == true then return true end
    return Control.held["space"] == true
        or Control.held["spacebar"] == true
        or Control.held[" "] == true
end
-- 液体探测：脚部 + 腰部各探一格。水/岩浆都算"泡水"（游泳动画、摔落免疫、
-- 水平减速共用 inWater），岩浆另标 inLava 供灼烧伤害用。
-- 直接写字段，不走 ActorMT:SetInWater —— 那个会置 externalDriven 让位输入。
-- 返回 true = 湿身状态发生了变化（以后接入水音效/粒子用）。
function Control.DetectLiquid(actor)
    if actor == nil then return false end
    local wasWet = (actor.inWater == true) or (actor.inLava == true)
    local probe = Control.LiquidAt
    local liquid = "none"
    if type(probe) == "function" then
        local u = Control.UnitOf(actor)
        liquid = probe(actor.x, actor.y) or "none"
        if liquid == "none" then
            liquid = probe(actor.x, actor.y + Control.Up() * u * 0.6) or "none"
        end
    end
    local wet = (liquid == "water" or liquid == "lava")
    actor.inWater = wet
    actor.inLava = (liquid == "lava")
    return wet ~= wasWet
end
-- 奔跑键"按住中"缓存：键名 -> 最近一次按下所在帧。
-- 引擎按住会连发 down，靠它只认第一下；换人 / 复位 / 观战时随 Control.Clear 一起清。
Control.SprintTapPending = {}
function Control.Clear()
    Control.held = {}
-- 奔跑切换状态一起清：换人 / 复位 / 观战都不该继承上一个操控者的奔跑
    Control.sprintOn = false
-- 按键缓存一起清：上一个操控者按住中的奔跑键不能留到下一个身上
    local pending = Control.SprintTapPending
    if type(pending) ~= "table" then
        pending = {}
        Control.SprintTapPending = pending
    end
    for key in pairs(pending) do pending[key] = nil end
end
-- 奔跑切换状态（sprintMode = "toggle" 时生效）：true = 正在奔跑
Control.sprintOn = false
-- 按住奔跑模式认的键：左右 Shift + 左右 Ctrl。
-- 引擎把修饰键当独立按键送进来，由人物模块的 OnKey 写进 Control.held。
Control.HoldRunKeys = {
    "left shift", "right shift",
    "left control", "right control",
}
-- 本帧是否应该按奔跑速度移动；按住模式（"hold"）读 HoldRunKeys
function Control.SprintActive(cfg)
    local mode = (type(cfg) == "table") and cfg.sprintMode or nil
    if mode == "hold" then
        local keys = Control.HoldRunKeys
        for i = 1, #keys do
            if Control.IsHeld(keys[i]) then return true end
        end
        return false
    end
    return Control.sprintOn == true
end
-- 切换奔跑（Shift / Ctrl 按下即切换，由人物模块判定后调到这里）
function Control.ToggleSprint()
    Control.sprintOn = (Control.sprintOn ~= true)
    return Control.sprintOn
end
-- 直接设奔跑状态（复活 / 换人 / 外部接口用）
function Control.SetSprint(on)
    Control.sprintOn = (on == true)
    return Control.sprintOn
end
-- 物理细节常量（不是手感参数，别当成 config 去调）
local TOL = 0.02
local FALL_MAX = 22
local SCAN_DOWN = 6
local STEP_MAX = 1.05
local PUSH_STEP = 0.05
Control.Grid = nil
Control.SolidCell = nil
Control.SolidHeightCell = nil  -- function(col, row) -> 0..1（players 模块注入；nil = 退回整格）
Control.LiquidAt = nil  -- function(x, y) -> "none"/"water"/"lava"（players 模块注入）
Control.Bounds = nil
function Control.HasTerrain()
    return Control.Grid ~= nil and Control.SolidCell ~= nil
end
-- 1 格 = 多少世界单位
local DEFAULT_UNIT = 128
function Control.UnitOf(actor)
    local u = actor and actor.unit
    if type(u) ~= "number" or u <= 0 then return DEFAULT_UNIT end
    return u
end
-- 纵轴符号（+1 = 世界 +y 朝上）
function Control.Up()
    local s = Control.UpSign
    if s == 1 or s == -1 then return s end
    return 1
end
-- 每个人物自己的运动状态（世界单位）
function Control.EnsureState(actor)
    if actor.moveState == nil then
        actor.moveState = {
            vy = 0,  -- 世界 y 方向的速度（世界单位/秒，符号随世界纵轴）
            vx = 0,  -- 世界 x 方向的惯性速度（世界单位/秒，转向 / 刹停按它平滑）
            grounded = true,
            crouching = false,
            hits = 0,  -- 上顶天花板次数（排错用）
        }
    end
    return actor.moveState
end
-- 击退（近战命中时由 player/vitals.lua 调用）
-- dir 两种口径：
-- · 数字 = 旧口径，±1 纯水平（近战 / 弓 / 保护推离照旧走这条）；
-- · 表 {x=, y=} = 360° 径向（爆炸系统）：x 水平、y 以"上"为正，约定长度 ≤ 1
-- （超长自动归一兜底）。抬升量按 y 分量缩放：y > 0 炸上天、y < 0 往下砸
-- （爆心在头顶时）、y = 0 纯平推。
function Control.ApplyKnockback(actor, dir, speed, lift, damping)
    if actor == nil then return false end
    local ms = Control.EnsureState(actor)
    local dx, dyUp
    if type(dir) == "table" then
        dx = tonumber(dir.x) or 0
        dyUp = tonumber(dir.y) or 0
        if dx ~= dx then dx = 0 end      -- NaN 兜底
        if dyUp ~= dyUp then dyUp = 0 end
        local len = math.sqrt(dx * dx + dyUp * dyUp)
        if len > 1 then dx = dx / len; dyUp = dyUp / len end
    else
        local d = tonumber(dir) or 0
        if d > 0 then d = 1 elseif d < 0 then d = -1 else d = 1 end
        dx, dyUp = d, nil
    end
    ms.kvx = dx * (tonumber(speed) or 0) * Control.UnitOf(actor)
    ms.kbDamping = math.max(0.5, tonumber(damping) or 7)
    local h = tonumber(lift) or 0
    if dyUp ~= nil then h = h * dyUp end  -- 径向口径：抬升随竖直分量缩放（负 = 下砸）
    if h > 0 then ms.kbLift = h elseif h < 0 then ms.kbDrop = -h end
    KBLog(string.format(
        "CTRL dirType=%s dx=%.3f dyUp=%s speed=%.1f unit=%d kvx=%.1f lift=%.2f => %s",
        type(dir), dx, tostring(dyUp), tonumber(speed) or 0, Control.UnitOf(actor),
        ms.kvx, tonumber(lift) or 0,
        (ms.kbLift ~= nil and ("kbLift=" .. string.format("%.2f", ms.kbLift)))
            or (ms.kbDrop ~= nil and ("kbDrop=" .. string.format("%.2f", ms.kbDrop)))
            or "noVertical"))
    return true
end
-- 直接停住（死亡 / 复活时清残留惯性，免得尸体或刚站起来的人继续滑）
function Control.StopMotion(actor)
    if actor == nil then return false end
    local ms = Control.EnsureState(actor)
    ms.kvx = 0
    ms.kbLift = nil
    ms.kbDrop = nil
    ms.vy = 0
    ms.vx = 0
    ms.grounded = true
    actor.speedX = 0
    actor.jumping = false
    return true
end
-- 格子查询
local function ColAt(x)
    local g = Control.Grid
    return math.floor((x - g.originX) / g.cellSize)
end
local function RowAt(y)
    local g = Control.Grid
    return math.floor((y - g.originY) / g.cellSize)
end
-- 网格范围外当作实心，防止人物走出地图掉进虚空
-- 这一格的碰撞体高度（格）：0 = 不挡人；0.5 = 半格方块（床）；1 = 整格
-- Control.SolidHeightCell 是 players 模块注入的新接口；没注入时退回布尔实心（整格）。
local function SolidHeight(col, row)
    local g = Control.Grid
    if col < 0 or row < 0 or col >= g.columns or row >= g.rows then return 1 end
    if Control.SolidHeightCell ~= nil then
        local h = Control.SolidHeightCell(col, row)
        if type(h) == "number" and h == h then
            if h <= 0 then return 0 end
            if h > 1 then return 1 end
            return h
        end
    end
-- 新接口没注入 / 返回值不可用时退回布尔实心判定（整格）
    if Control.SolidCell == nil then return 0 end
    return (Control.SolidCell(col, row) == true) and 1 or 0
end
-- 第 row 格"朝上"的那一面的世界 y（人物站在上面时脚底的 y）
local function CellTop(row)
    local g = Control.Grid
    if Control.Up() > 0 then
        return g.originY + (row + 1) * g.cellSize
    end
    return g.originY + row * g.cellSize
end
-- 碰撞体的上表面：半格方块贴着重力那一侧的格底，顶面要往回缩 (1 - h) 格
local function CellSurface(row, h)
    local top = CellTop(row)
    if h == nil or h >= 1 then return top end
    return top - Control.Up() * (1 - h) * Control.Grid.cellSize
end
-- 碰撞体的底面（朝重力那一侧的格底）
local function CellBase(row)
    return CellTop(row) - Control.Up() * Control.Grid.cellSize
end
-- "往地下一格"的行号增量
local function DownStep()
    return -Control.Up()
end
-- 形体碰撞盒
-- 人当成一个"宽 halfW 格、高 height 格"的盒子，脚底中心在 (x, y)
local function BoxBlocked(x, feetY, halfW, height)
    local g = Control.Grid
    if g == nil then return false end
    local cs = g.cellSize
    local sup = Control.Up()
    local hw = halfW * cs
    local colL = ColAt(x - hw)
    local colR = ColAt(x + hw)
-- 脚底往上一点点（避开正好落在格线上时把脚下那格算进来）
    local rowA = RowAt(feetY + sup * cs * 0.02)
    local rowB = RowAt(feetY + sup * height * cs * 0.98)
    local lo, hi = rowA, rowB
    if lo > hi then lo, hi = hi, lo end
    local bodyLow = feetY
    local bodyHigh = feetY + sup * height * cs
    local eps = TOL * cs
    for col = colL, colR do
        for row = lo, hi do
            local h = SolidHeight(col, row)
            if h >= 1 then return true end
-- 半格方块：只有身体盒和它的碰撞体积在竖直方向上真的重叠才挡人
-- （站在床面上时脚底正好等于床面，不算被自己脚下的床卡住）
            if h > 0 then
                local ceil = CellSurface(row, h)
                local base = CellBase(row)
                if (ceil - bodyLow) * sup > eps and (bodyHigh - base) * sup > eps then
                    return true
                end
            end
        end
    end
    return false
end
-- 取"格子 -> 方块名"的查询函数；方块系统没就绪返回 nil
-- ★ 每帧最多解析一次，不放在逐格的循环里重复查全局表
-- 首选 Blocks.NameAt（blocks/map.lua）；万一那边没装上，用 Blocks.At + Blocks.byId
-- 现场拼一个同语义的闭包（两个接口都是 blocks/map.lua 更早就有的老接口）。
local function NameFn()
    if type(Blocks) ~= "table" then return nil end
    local fn = Blocks.NameAt
    if type(fn) == "function" then return fn end
    local atFn, byId = Blocks.At, Blocks.byId
    if type(atFn) ~= "function" or type(byId) ~= "table" then return nil end
    return function(col, row)
        local id = atFn(col, row)
        if type(id) ~= "number" or id == 0 then return nil end
        local def = byId[id]
        if type(def) ~= "table" then return nil end
        local name = def.name
        if type(name) ~= "string" then return nil end
        return name
    end
end
-- 查一格的名字（fn 由 NameFn() 传入）；取不到返回 nil
-- ★ 走 Blocks.NameAt（blocks/map.lua）：它能认出 solid = false 的方块
local function CellNameOf(fn, col, row)
    local ok, name = pcall(fn, col, row)
    if not ok or type(name) ~= "string" then return nil end
    return name
end
-- 身体盒（宽 halfW 格、高 height 格，脚底中心在 (x, feetY)）是否和 blockName 这种方块重叠
-- 写法照 BoxBlocked：遍历 colL..colR × lo..hi，只是把"有没有碰撞体"换成"方块名是不是它"
-- ★ 蜘蛛网 solid = false（SolidHeight 返回 0），所以不能用 SolidHeight 判断，
--   必须直接查方块名；这也是"粘性"和"站在上面减速"两条路的分界。
local function BodyOverlapsBlock(x, feetY, halfW, height, blockName)
    if type(blockName) ~= "string" then return false end
    local g = Control.Grid
    if g == nil then return false end
    local nameFn = NameFn()
    if nameFn == nil then return false end
    local cs = g.cellSize
    local sup = Control.Up()
    local hw = halfW * cs
    local colL = ColAt(x - hw)
    local colR = ColAt(x + hw)
-- 脚底往上一点点、头顶往下一点点：正好压在格线上时别把相邻格算进来
    local rowA = RowAt(feetY + sup * cs * 0.02)
    local rowB = RowAt(feetY + sup * height * cs * 0.98)
    local lo, hi = rowA, rowB
    if lo > hi then lo, hi = hi, lo end
    for col = colL, colR do
        for row = lo, hi do
            if CellNameOf(nameFn, col, row) == blockName then return true end
        end
    end
    return false
end
-- 身体盒是否和某种方块重叠：Step / StepBody 判蛛网都用它；外部模块也可以直接用
Control.BodyOverlapsBlock = BodyOverlapsBlock
-- 脚下这一格（含身体宽度覆盖的列）是不是黏液块：feetY = 落地时的支撑面，
-- 往"地心"方向偏半格就是脚下那一格。按 halfW 扫列，人贴着黏液块边缘落地也算。
local function SlimeUnder(x, feetY, halfW)
    local g = Control.Grid
    if g == nil then return false end
    local nameFn = NameFn()
    if nameFn == nil then return false end
    local cs = g.cellSize
    local sup = Control.Up()
    local hw = (tonumber(halfW) or 0.16) * cs
    local row = RowAt(feetY - sup * cs * 0.5)
    local colL = ColAt(x - hw)
    local colR = ColAt(x + hw)
    for col = colL, colR do
        if CellNameOf(nameFn, col, row) == "slime_block" then return true end
    end
    return false
end
-- 空表兜底：方块物性配置缺失时返回它（不每帧新建表，热路径不产生垃圾）
local EMPTY_CFG = {}
-- 取方块物性配置表（config/blocks.lua 的 Blocks.config.<blockName>）；没有就返回 EMPTY_CFG
local function BlockCfg(name)
    if type(Blocks) ~= "table" or type(Blocks.config) ~= "table" then return EMPTY_CFG end
    local t = Blocks.config[name]
    if type(t) ~= "table" then return EMPTY_CFG end
    return t
end
-- 读配置表里的一个数值字段；表缺失 / 字段不是有限数字时用默认值
local function CfgNumber(tbl, key, default)
    if type(tbl) == "table" then
        local v = tonumber(tbl[key])
        if v ~= nil and v == v then return v end
    end
    return default
end
-- 黏液块反弹：用**落地前**的竖直速度算反弹速度
-- 返回 nil = 不弹（普通落地）；返回数字 = 反弹后的竖直速度（世界单位/秒，已含 u）
-- ★ 必须在 ms.vy 归零之前调用，否则拿不到落地速度
local function SlimeBounceVy(x, feetY, vy, sup, u, halfW)
    if u <= 0 then return nil end
    if not SlimeUnder(x, feetY, halfW) then return nil end
    local sc = BlockCfg("slime_block")
    local bounce = CfgNumber(sc, "bounce", 0.8)
    local minSpeed = CfgNumber(sc, "bounceMinSpeed", 10)
    local maxSpeed = CfgNumber(sc, "bounceMaxSpeed", 22)
    if bounce <= 0 then return nil end
-- 落地速度（格/秒，正值 = 真的在往下砸）：vy 的符号随世界纵轴，先换算成正的"下坠量"
    local fallSpeed = -vy * sup / u
    if fallSpeed < minSpeed then return nil end
    local outSpeed = fallSpeed * bounce
    if maxSpeed > 0 and outSpeed > maxSpeed then outSpeed = maxSpeed end
    return sup * outSpeed * u
end
-- 脚下（含脚底这一点）往下找第一个实体格子，返回它"朝上"的那一面的世界 y
-- cells = 最多往下找几格
local function SurfaceUnder(x, fromY, cells)
    if Control.Grid == nil then return nil end
    local col = ColAt(x)
    local row = RowAt(fromY)
    local step = DownStep()
    local last = math.max(0, math.floor(cells or 1))
    for _ = 0, last do
        local h = SolidHeight(col, row)
        if h > 0 then return CellSurface(row, h) end
        row = row + step
    end
    return nil
end
-- 支撑面（带身体宽度）
local function SupportTop(x, fromY, halfW, cells)
    if Control.Grid == nil then return nil end
    local g = Control.Grid
    local cs = g.cellSize
    local sup = Control.Up()
    local hw = halfW * cs
    local colL = ColAt(x - hw)
    local colR = ColAt(x + hw)
    local row0 = RowAt(fromY)
    local step = DownStep()
    local last = math.max(0, math.floor(cells or 1))
    local best = nil
    for col = colL, colR do
        local row = row0
        for _ = 0, last do
            local h = SolidHeight(col, row)
            if h > 0 then
-- 半格方块取真实的上表面；整格仍然是原来的格顶
                local top = CellSurface(row, h)
-- 顶面在脚上方多少（正数 = 在脚上方）：侧墙/陷进去，不算支撑
-- 0.02 格是"踩在顶面上"的容差，不是可调手感，别改
                if (top - fromY) * sup <= TOL * cs then
                    if best == nil or (top - best) * sup > 0 then
                        best = top
                    end
                end
                break
            end
            row = row + step
        end
    end
    return best
end
local function FeetInsideGround(x, feetY, tol)
    if Control.Grid == nil then return false, nil end
    local col = ColAt(x)
    local row = RowAt(feetY)
    local h = SolidHeight(col, row)
    if h <= 0 then return false, nil end
-- 半格方块用真实的上表面：站在床面上时脚底等于床面，不算陷进去
    local top = CellSurface(row, h)
-- top 在脚的"上方"多少（按世界纵轴换算成正值 = 陷进去的深度）
    local depth = (top - feetY) * Control.Up()
    if depth > (tol or TOL * Control.Grid.cellSize) then
        return true, top
    end
    return false, top
end
-- 身体卡进方块时，水平往两边一点点蹭出来
local function PushOutX(actor, halfW, height, preferDir)
    local u = Control.UnitOf(actor)
    local dir = (preferDir == 1 or preferDir == -1) and preferDir or -1
    local orders = { dir, -dir }
    for oi = 1, 2 do
        local d = orders[oi]
        for i = 1, 12 do
            local nx = actor.x + d * (PUSH_STEP * u) * i
            if not BoxBlocked(nx, actor.y, halfW, height) then
                actor.x = nx
                return true
            end
        end
    end
    return false
end
-- 穿透纠正
-- 所有移动（水平 / 下落 / 上台阶）结束后统一跑一次，保证这一帧的
-- 最终位置不会停在方块里面。顺序：
-- 1) 脚陷进地里 -> 直接抬到该格顶面
-- 2) 身体还和方块重叠 -> 先水平推出，推不动再向上抬
-- 3) 抬/推完再确认一次脚下，把很小的悬空贴回去
local function ResolvePenetration(actor, halfW, height)
    if not Control.HasTerrain() then return end
    local ms = Control.EnsureState(actor)
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
-- 1) 脚在方块内部
    local inside, top = FeetInsideGround(actor.x, actor.y, TOL * u)
    if inside and top ~= nil then
        actor.y = top
        if not BoxBlocked(actor.x, actor.y, halfW, height) then
            ms.grounded = true
            ms.vy = 0
            actor.jumping = false
        end
    end
-- 2) 身体仍然和方块重叠：水平推出优先（下坡卡台阶侧面通常是这种情况）
    if BoxBlocked(actor.x, actor.y, halfW, height) then
-- 往朝向的反方向推：往右撞进台阶就往左退
        local dir = (actor.facing == -1) and 1 or -1
        if not PushOutX(actor, halfW, height, dir) then
-- 实在推不出去：最多向上抬 3 格（防止永远卡死）
            for i = 1, 3 do
                local ny = actor.y + sup * u * i
                if not BoxBlocked(actor.x, ny, halfW, height) then
                    actor.y = ny
                    ms.grounded = false
                    ms.vy = 0
                    break
                end
            end
        end
    end
-- 3) 推出/抬起后再贴一次地：只处理 5% 格以内的小缝
    local inside2, top2 = FeetInsideGround(actor.x, actor.y, TOL * u)
    if inside2 and top2 ~= nil then
        actor.y = top2
        ms.grounded = true
        ms.vy = 0
    else
        local t = SupportTop(actor.x, actor.y, halfW, 1)
        if t ~= nil then
            local d = (actor.y - t) * sup  -- 正数 = 地面在脚下方
            if d >= -TOL * u and d <= PUSH_STEP * u then
                actor.y = t
                ms.grounded = true
                ms.vy = 0
            end
        end
    end
    actor.grounded = ms.grounded
end
-- 落地吸附
-- 把人物放到脚下最近的方块顶上
-- 往下找不到就往上抬（生成点可能正好在方块内部）；
-- 都没有就让重力接管 —— 绝不"假装站着"，那样人物会悬空。
function Control.SettleOnGround(actor, cfg, maxDownCells, maxUpCells)
    if actor == nil then return false end
    local ms = Control.EnsureState(actor)
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    ms.vy = 0
-- 贴地即落地：传送后不该把上一段滑行的横向惯性带过去
    ms.vx = 0
    if not Control.HasTerrain() then
        ms.grounded = true
        actor.grounded = true
        return true
    end
    maxDownCells = maxDownCells or 40
    maxUpCells = maxUpCells or 3
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
    ms.grounded = false
-- 1) 脚下往下找地
    local top = SupportTop(actor.x, actor.y, halfW, maxDownCells)
    if top ~= nil then
        actor.y = top
        ms.grounded = true
    else
-- 2) 人物可能生成在方块内部：一格一格往上抬，找到脚下有地的位置
        local found = false
        for i = 1, math.max(1, maxUpCells) do
            local upY = actor.y + sup * (u * i)
            if not BoxBlocked(actor.x, upY, halfW, height) then
                local t2 = SupportTop(actor.x, upY, halfW, maxDownCells)
                actor.y = (t2 ~= nil) and t2 or upY
                ms.grounded = (t2 ~= nil)
                found = true
                break
            end
        end
        if not found then
            ms.grounded = false
            actor.grounded = false
            return false
        end
    end
-- 3) 生成点可能刚好在墙里：推出/抬出
    ResolvePenetration(actor, halfW, height)
-- 4) 最终再贴一次地（只处理小缝，别把人从高处硬吸下来）
    local finalTop = SupportTop(actor.x, actor.y, halfW, 2)
    if finalTop ~= nil then
        local drop = (actor.y - finalTop) * sup
        if drop >= -TOL * u and drop <= PUSH_STEP * u then
            actor.y = finalTop
            ms.grounded = true
            ms.vy = 0
        end
    end
    actor.grounded = ms.grounded
    return ms.grounded
end
-- 每帧推进
-- 直接驱动人物的按键（A / D / W / S）。
-- 镜头交还判断用它：这些键还按着就说明玩家在操控人物，不能把镜头交给引擎，
-- 否则引擎会把同一个 S 同时当成"镜头向下平移"。
function Control.AnyActionKeyHeld(cfg)
    return Control.IsHeld(cfg.keyLeft) or Control.IsHeld(cfg.keyRight)
        or Control.JumpKeyHeld(cfg) or Control.IsHeld(cfg.keyCrouch)
end
function Control.AnyKeyHeld(cfg)
-- Ctrl 也是按住奔跑键之一，同 Shift 一样算"玩家在操控人物"
    return Control.AnyActionKeyHeld(cfg)
        or Control.IsHeld("left shift") or Control.IsHeld("right shift")
        or Control.IsHeld("left control") or Control.IsHeld("right control")
end
-- 水平速度平滑：目标速度按时间常数指数逼近，起步 / 刹停 / 反向都带惯性。
-- τ 分三档取（加速 / 反向 / 松手滑行）；α 用 exp 与帧率无关（同入水竖直速度）。
-- 全部 τ 为 0 或缺失 = 退回瞬时变速（改动前的行为）。
function Control.SmoothVx(ms, target, maxAbs, cfg, dt)
    local limit = math.abs(tonumber(maxAbs) or 0)
    local cur = tonumber(ms.vx) or 0
    if limit <= 0 then
        ms.vx = 0
        return 0
    end
    local accelTau = tonumber(cfg.sprintAccelTau) or 0
    local turnTau = tonumber(cfg.sprintTurnTau) or 0
    local coastTau = tonumber(cfg.sprintCoastTau) or 0
    if accelTau <= 0 and turnTau <= 0 and coastTau <= 0 then
        ms.vx = target
        return target
    end
    local tau = accelTau
    if target == 0 then
        tau = coastTau
    elseif cur * target < 0 then
        tau = turnTau
    end
    if tau <= 0 then
        ms.vx = target
        return target
    end
    local alpha = 1 - math.exp(-dt / tau)
    if alpha > 1 then alpha = 1 end
    local nextVx = cur + (target - cur) * alpha
-- 峰值不越过本次的速度上限：水平位移没有子步扫掠，靠这条守住不穿墙
    if nextVx > limit then nextVx = limit elseif nextVx < -limit then nextVx = -limit end
-- 死区：极慢滑行直接归零，否则会永久停在"慢慢走路"状态。
-- 用固定的 0.02 格/秒（跟 TOL 同口径），不随上限缩放 —— 蹲下时的上限很小，
-- 按比例算会让减速尾巴拖得极长。
    if math.abs(nextVx) < 0.02 then nextVx = 0 end
    ms.vx = nextVx
    return nextVx
end
-- 撞到更高的台阶时，试着抬一格跨上去
-- 只有"抬一格后确实踩在新的支撑面上"才算数；
-- 抬起来下面还是旧地面（说明只是旁边有墙）就放弃，避免爬墙/钻进上方方块。
-- 落差上限用 STEP_MAX（和走路贴地同一个口径）：整格台阶的支撑面正好等于
-- 抬升点（落差 0），半格床的床面比抬升点低半格，也能自然抬脚踩上去。
local function TryStepUp(actor, cfg, targetX, halfW, height)
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local upY = actor.y + sup * u
    if BoxBlocked(targetX, upY, halfW, height) then return false end
    local top = SupportTop(targetX, upY, halfW, 1)
    if top == nil then return false end
    local drop = (upY - top) * sup  -- 正数 = 支撑面比抬起来的位置低
    if drop > u * STEP_MAX then return false end
    actor.x = targetX
    actor.y = top
    return true
end
-- 水平移动：能走就走；撞到一格高的台阶就尝试跨上去
local function MoveHorizontal(actor, cfg, stepX, halfW, height)
    if stepX == 0 then return false end
    local targetX = actor.x + stepX
    if not BoxBlocked(targetX, actor.y, halfW, height) then
        actor.x = targetX
        return true
    end
    if actor.grounded and TryStepUp(actor, cfg, targetX, halfW, height) then
        return true
    end
    return false
end
-- 水平位移：按半格切段推进。单步 MoveHorizontal 只看终点是否被挡，
-- 一帧位移逼近一格时会直接穿过薄墙；分段后高速只表现为"贴着墙停住"。
function Control.MoveHorizontalStepped(actor, cfg, stepX, halfW, height)
    if stepX == 0 then return false end
    local u = Control.UnitOf(actor)
    local maxStep = u * 0.5
    local count = math.ceil(math.abs(stepX) / maxStep)
    if count < 1 then count = 1 end
    local each = stepX / count
    for _ = 1, count do
        if not MoveHorizontal(actor, cfg, each, halfW, height) then return false end
    end
    return true
end
-- actor 被操控的人物（nil = 跳过）
-- dt 秒
-- cfg Config（全部是"格"单位）
-- ignoreInput true = 忽略本机按键（梯子半空保持悬挂不滑落），其余只跑重力 / 落地 / 碰撞
function Control.Step(actor, dt, cfg, ignoreInput)
    if actor == nil or dt <= 0 then return end
-- 外部接口显式接管过、且玩家没按键时让位
    if not ignoreInput and not Control.AnyKeyHeld(cfg) and actor.externalDriven == true then
        local ms = actor.moveState
        if ms ~= nil and ((tonumber(ms.kvx) or 0) ~= 0
            or (tonumber(ms.kbLift) or 0) > 0 or (tonumber(ms.kbDrop) or 0) > 0) then
            KBLog(string.format(
                "STEP SKIP externalDriven=true kvx=%.1f kbLift=%s kbDrop=%s",
                tonumber(ms.kvx) or 0, tostring(ms.kbLift), tostring(ms.kbDrop)))
        end
        return
    end
    local ms = Control.EnsureState(actor)
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
-- 反弹标记是**帧内标志**：每帧开头清掉，只有本帧真弹了才由下面 6b 重新置位。
-- 摔伤统计（scripts/player/vitals/03_revive.lua 的 TrackFall）在本帧 Step 之后读它。
    ms.bounced = nil
-- 地形这一帧动过没有（读一次就清掉）
    local terrainChanged = Control.TerrainChanged == true
    Control.TerrainChanged = false
    if not ignoreInput and Control.AnyKeyHeld(cfg) then actor.externalDriven = false end
-- 1) 水平：A / D（速度是"格/秒"，乘 u 得到世界单位/秒）
    local wantX = 0
    if not ignoreInput then
        if Control.IsHeld(cfg.keyLeft) then wantX = wantX - 1 end
        if Control.IsHeld(cfg.keyRight) then wantX = wantX + 1 end
    end
-- 顺序：基准速（走/跑）→ 蹲乘算 → 拉弓/举盾的姿态覆盖
-- ① 拉弓时速度**就是下蹲速度**（walkSpeed × crouchSpeedScale），
-- （0.55 × 0.55），慢到几乎走不动；现在按姿态直接取蹲速，干净且可预期。
-- ② 举盾时禁止奔跑 —— 奔跑直接降级成蹲（动作与速度都由这里统一），
-- 所以下面那行"shift → runSpeed"必须先看 blocking，晚一步都不会生效。
    local shieldCfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        shieldCfg = MCFActors.Settings.Shield
    end
    local blocking = (actor.blockActive == true)
-- 举盾把移动**速度**锁到蹲速
    local forceCrouchSpeed = blocking
    if type(shieldCfg) == "table" and shieldCfg.MoveLockToCrouch == false then
        forceCrouchSpeed = false
    end
    -- [Codex 2026-11-20] Eating uses the same movement penalty as blocking.
    local eating = not ignoreInput and type(MCFActors) == "table"
        and type(MCFActors.IsEating) == "function" and MCFActors.IsEating(actor) == true
-- 喝药读条与进食同一套口径：读条期间减速到蹲速、禁止奔跑
    local drinking = not ignoreInput and type(MCFActors) == "table"
        and type(MCFActors.IsDrinking) == "function" and MCFActors.IsDrinking(actor) == true
    if eating or drinking then forceCrouchSpeed = true end
-- 持盾不弯腰：crouch_block 的躯干前倾 37°、
-- 腿也弯着，看起来像在搬箱子。所以姿势默认**不**强制蹲 ——
-- 站立/走路时走 block / walk_block，只有玩家自己按 S 才进 crouch_block。
-- 速度不受影响（还是 forceCrouchSpeed 那条线）。
-- 想要旧观感就在 config/shield.lua 把 ForceCrouchPose 改回 true。
    local forceCrouchPose = blocking
        and type(shieldCfg) == "table" and shieldCfg.ForceCrouchPose == true
    local crouchScale = tonumber(cfg.crouchSpeedScale) or 0.55
-- 奔跑：切换模式读 Control.sprintOn，按住模式仍读左右 Shift
    local wantRun = (not ignoreInput) and Control.SprintActive(cfg)
    -- [Codex 2026-11-20] Three drumsticks or less cannot sprint.
    if wantRun and type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local rec = MCFPlayers.RawRecord(actor)
        local hunger = rec and rec.vitals and tonumber(rec.vitals.hunger)
        if hunger ~= nil and hunger <= 6 then wantRun = false end
    end
-- 举盾时按 shift 不再加速（奔跑被降级成蹲行）
    if blocking or eating or drinking then wantRun = false end
    local moveSpeed = cfg.walkSpeed
    if wantRun then moveSpeed = cfg.runSpeed end
    if ms.crouching or forceCrouchSpeed then moveSpeed = moveSpeed * crouchScale end
-- 泡在液体里：水阻力让水平移动变慢
    if actor.inWater == true then
        moveSpeed = moveSpeed * (tonumber(cfg.liquidMoveScale) or 0.5)
    end
-- 蜘蛛网：身体盒和蛛网格重叠时（蛛网 solid = false，人是穿过去的）——
-- ① 水平目标速度大幅衰减（Blocks.config.cobweb.moveScale）；
-- ② 竖直速度被压成很小的下沉速度（见下面重力段的 sinkSpeed）；
-- ③ 禁止起跳（blockJump）。
-- ★ 判定按"身体盒 × 格子"查方块名，不能用 SolidHeight（蛛网碰撞高度是 0）
    local inCobweb = BodyOverlapsBlock(actor.x, actor.y, cfg.bodyHalfWidth or 0.16,
        cfg.bodyHeight or 1.75, "cobweb")
    local webCfg = BlockCfg("cobweb")
    local webBlockJump = (webCfg.blockJump ~= false)
    ms.inCobweb = inCobweb
-- 本帧黏液块反弹算出来的竖直速度（落地那一下记下，贴地纠正跑完再起跳）
    local pendingBounce = nil
-- 站在"减速方块"上（灵魂沙 = 原版 0.4 倍速，行走明显变慢）。
-- ★ 原版灵魂沙会让站在上面的实体减速；这里按"脚底那一格"取方块名判断，
--   乘一个方块自己声明的 speedScale（见 config/blocks.lua 的 Blocks.config 表）。
--   没有声明就乘 1，等于完全不影响旧行为。
    if type(Blocks) == "table" then
        local scaleFn = Blocks.GroundSpeedScaleAt
        if type(scaleFn) == "function" then
            local okScale, scale = pcall(scaleFn, actor.x, actor.y)
            if okScale and type(scale) == "number" and scale > 0 and scale ~= 1 then
                moveSpeed = moveSpeed * scale
            end
        end
    end
-- actor.drawActive 由 modules/players/script/04_movement.lua 每帧写：
-- 只有"本机操控 + 手持是弓 + 正在拉弓"时为 true，ghost / 旁观恒 false。
    if actor.drawActive == true then
        local ranged = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            ranged = MCFActors.Settings.Ranged
        end
-- 蹲速 = 走速 × 蹲乘算；这是"拉弓时应该有多慢"的唯一基准
        local drawSpeed = cfg.walkSpeed * crouchScale
        local extra = 1
        if type(ranged) == "table" and tonumber(ranged.DrawCrouchScale) ~= nil then
-- 新字段：乘在蹲速上的额外系数（1.0 = 就是正常蹲速）
            extra = tonumber(ranged.DrawCrouchScale)
        end
        if extra < 0 then extra = 0 end
        if extra > 1 then extra = 1 end
        moveSpeed = drawSpeed * extra
    end
-- 举盾时再乘一个"举盾移速"（默认 1：就是蹲速，达到需求"速度改成下蹲"）
    if blocking then
        local blockScale = 1
        if type(shieldCfg) == "table" and tonumber(shieldCfg.BlockMoveScale) ~= nil then
            blockScale = tonumber(shieldCfg.BlockMoveScale)
        end
        if blockScale < 0 then blockScale = 0 end
        if blockScale > 1 then blockScale = 1 end
        moveSpeed = moveSpeed * blockScale
    end
-- BUFF 的移速乘子（迅捷 / 缓慢 / 将来别家的效果）。
-- buffs.lua 比本文件晚载入，所以每帧现查 MCFActors.Buffs，不缓存引用。
    if type(MCFActors) == "table" and type(MCFActors.Buffs) == "table"
        and type(MCFActors.Buffs.Scale) == "function" then
        local buffScale = MCFActors.Buffs.Scale(actor, "speed")
        if type(buffScale) == "number" and buffScale > 0 and buffScale ~= 1 then
            moveSpeed = moveSpeed * buffScale
        end
    end
-- 血月筑城「疾行靴」：人物脚本侧接收的移速倍率
    local bmState = (type(MCFPlayers) == "table" and type(MCFPlayers.Internal) == "table")
        and MCFPlayers.Internal.State or nil
    local bmBuffs = (type(bmState) == "table") and bmState.bloodmoonBuffs or nil
    local bmSpeed = (type(bmBuffs) == "table" and tonumber(bmBuffs.move_speed)) or 0
    if bmSpeed > 0 then moveSpeed = moveSpeed * (1 + bmSpeed) end
-- 蜘蛛网的水平衰减必须放在最后：上面 drawActive（拉弓）/ 举盾 / BUFF 都会**覆盖**
-- 或再乘 moveSpeed，早乘会被冲掉。这里是 moveSpeed 的最后一个读者。
    if inCobweb then
        moveSpeed = moveSpeed * CfgNumber(webCfg, "moveScale", 0.25)
    end
    local vx = wantX * moveSpeed
-- 刹住 / 反跑 / 起步都带惯性：目标速度按 τ 平滑逼近。
-- 峰值上限取"本次 moveSpeed"而不是 runSpeed：蹲 / 举盾 / 拉弓时不该被惯性拉回跑速。
    if ignoreInput == true then
        ms.vx = 0
    else
        local cap = moveSpeed
        local runSpeed = tonumber(cfg.runSpeed)
-- ★ 网里不把上限抬回跑速：否则"跑着冲进蛛网"会带着 4 格/秒的惯性滑好几帧，
--   蜘蛛网"一进去就被按住"的手感就没了
        if not inCobweb and ms.vx ~= nil and runSpeed ~= nil and runSpeed > cap
            and math.abs(tonumber(ms.vx) or 0) > cap * u then
-- 正在高速滑行时（刚从跑动转蹲下）：上限仍按跑速，让它自然衰减，不瞬间截断
            cap = runSpeed
        end
        vx = Control.SmoothVx(ms, vx * u, cap * u, cfg, dt) / u
    end
    actor.speedX = vx
    if wantX ~= 0 then
-- 玩家重新按方向键：解除外部 SetFacing 的锁定，朝向交回自动规则
        actor.facingManual = false
    end
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
-- 梯子：身体盒是否压在 ladder 格上（方块 solid = false，不能用 SolidHeight 判断）
    local inLadder = BodyOverlapsBlock(actor.x, actor.y, halfW, height, "ladder")
-- 这一帧水平方向到底有没有真的挪动（撞墙 / 被卡住都不算"在走"）
    local movedHoriz = false
    -- [Codex 2026-11-20] Count only player-driven sprint displacement, not knockback.
    local sprintStartX = actor.x
    if vx ~= 0 then
        local stepX = vx * u * dt
        if not Control.HasTerrain() then
            actor.x = actor.x + stepX
            movedHoriz = true
        else
            movedHoriz = Control.MoveHorizontalStepped(actor, cfg, stepX, halfW, height)
-- 撞墙就泄掉横向速度，否则松手后会在墙边"蓄力"，墙一消失就弹射
            if not movedHoriz then ms.vx = 0 end
        end
    end
    if wantRun and wantX ~= 0 and not ms.crouching and not forceCrouchSpeed
        and actor.drawActive ~= true and movedHoriz and u > 0 then
        actor.mcfSprintDistance = (tonumber(actor.mcfSprintDistance) or 0)
            + math.abs(actor.x - sprintStartX) / u
        local blocks = math.floor(actor.mcfSprintDistance)
        if blocks > 0 and actor.playerId ~= nil and type(SendScriptEvent) == "function" then
            local payload = tostring(actor.playerId) .. "|" .. tostring(blocks * 10)
            local ok = MCF_Invoke(SendScriptEvent, "MCF_HungerSprint", string.format("%q", payload),
                MCF_Target("_mcf_players"), true)
            if ok then actor.mcfSprintDistance = actor.mcfSprintDistance - blocks end
        end
    end
-- 1b) 击退位移：被打飞的那一下，保留一点惯性并随时间衰减
    local kvx = tonumber(ms.kvx) or 0
    if kvx ~= 0 then
        local stepX = kvx * dt
        if not Control.HasTerrain() then
            actor.x = actor.x + stepX
            movedHoriz = true
        elseif MoveHorizontal(actor, cfg, stepX, halfW, height) then
            movedHoriz = true
        end
        local damp = tonumber(ms.kbDamping) or 7
        kvx = kvx - kvx * damp * dt
        if math.abs(kvx) < u * 0.35 then kvx = 0 end
        ms.kvx = kvx
    end
-- 2) 蹲下：S
    local wantCrouch = (not ignoreInput) and Control.IsHeld(cfg.keyCrouch)
-- 原来这里无条件 `if forceCrouch then wantCrouch = true end`，
-- 于是只要举着盾，人物永远保持蹲姿（crouch_block，躯干 37° 前倾）。
-- 现在只有 config/shield.lua 的 ForceCrouchPose = true 才会这么做；
-- 默认 false ⇒ 姿势由玩家的 S 键决定，举盾走路是 walk_block（上身直立）。
-- 速度仍然按蹲速走（见上面的 forceCrouchSpeed）。
    if forceCrouchPose then wantCrouch = true end
    if wantCrouch ~= ms.crouching then
        ms.crouching = wantCrouch
        actor.crouching = wantCrouch
    end
-- 3) 跳跃：W 或空格（按住即跳；踩在地上就起跳，落地自动再跳）
-- W 与空格都是跳跃键（cfg.keyJump + cfg.keyJumpAlt）
-- 液体里不"起跳"，按住就是持续上浮（cfg.liquidRiseSpeed）
    local jumpHeld = (not ignoreInput) and Control.JumpKeyHeld(cfg)
-- S（下潜）按住与否：水底蹬离和垂直目标速度都要看它（S 优先于上浮）
    local sinkHeld = (not ignoreInput) and Control.IsHeld(cfg.keyCrouch)
    if jumpHeld and actor.inWater == true then
-- 液体：W / 空格 一直往上推，不要求踩在地上；
-- S 按住时不蹬离水底，否则推起→落下→再蹬离，来回弹跳
        if ms.grounded and not sinkHeld then
            ms.grounded = false
            ms.vy = sup * (tonumber(cfg.liquidRiseSpeed) or 2.4) * u
        end
        actor.jumping = false
    elseif jumpHeld and ms.grounded and not inLadder and not (inCobweb and webBlockJump) then
-- BUFF 的跳跃乘子（迅捷 + / 缓慢 −）：改的是起跳初速度
        local jumpScale = 1
        if type(MCFActors) == "table" and type(MCFActors.Buffs) == "table"
            and type(MCFActors.Buffs.Scale) == "function" then
            local s = MCFActors.Buffs.Scale(actor, "jump")
            if type(s) == "number" and s > 0 then jumpScale = s end
        end
        ms.vy = sup * cfg.jumpSpeed * jumpScale * u
        ms.grounded = false
        actor.jumping = true
        -- [Codex 2026-11-20] Jump exhaustion uses the same synchronized event.
        if actor.playerId ~= nil and type(SendScriptEvent) == "function" then
            local cost = (wantRun and wantX ~= 0) and 20 or 5
            local payload = tostring(actor.playerId) .. "|" .. tostring(cost)
            MCF_Invoke(SendScriptEvent, "MCF_HungerSprint", string.format("%q", payload),
                MCF_Target("_mcf_players"), true)
        end
    end
-- 3c) 梯子：身体盒压在 ladder 格上时按攀爬速度走竖向，不再交给重力
-- 按住跳跃键上爬 / 按住蹲键下滑 / 都不按就停在原处；打开界面忽略按键时也挂在梯子上停住
local climbingNow = false
if inLadder then
    if not ignoreInput then
        local climbUp = tonumber(cfg.ladderClimbUpSpeed) or 2.4
        local climbDown = tonumber(cfg.ladderClimbDownSpeed) or 3.2
        if jumpHeld then
            ms.vy = sup * climbUp * u
            ms.grounded = false
            actor.jumping = false
            climbingNow = true
        elseif sinkHeld then
            ms.vy = -sup * climbDown * u
            ms.grounded = false
            actor.jumping = false
            climbingNow = true
        elseif not ms.grounded then
            ms.vy = 0
            climbingNow = true
        end
    elseif not ms.grounded then
        ms.vy = 0
        climbingNow = true
    end
end
-- 3b) 击退的上抛 / 下砸：按目标高度反推初速度（v = sqrt(2*g*h)）
-- kbLift > 0 = 炸/打上天；kbDrop > 0 = 爆心在头顶、被往下砸（360° 径向口径）
    local drop = tonumber(ms.kbDrop) or 0
    if (tonumber(ms.kbLift) or 0) > 0 then
        local h = ms.kbLift
        ms.kbLift = nil
        local g = tonumber(cfg.gravity) or 40
        ms.vy = sup * math.sqrt(2 * g * h) * u
        ms.grounded = false
        actor.jumping = true
-- 击退优先：这一帧不再按梯子的匀速走，交给下面的重力管线
        climbingNow = false
        KBLog(string.format("STEP consume lift=%.2f vy=%.1f grounded=%s",
            h, ms.vy / u, tostring(ms.grounded)))
    elseif drop > 0 then
        ms.kbDrop = nil
        local g = tonumber(cfg.gravity) or 40
        ms.vy = -sup * math.sqrt(2 * g * drop) * u
        ms.grounded = false
        actor.jumping = false
        climbingNow = false
        KBLog(string.format("STEP consume drop=%.2f vy=%.1f", drop, ms.vy / u))
    end
-- 4) 垂直 + 下坡吸附
    if climbingNow then
-- 梯子：按攀爬速度匀速上下，不加重力；上升撞到方块就停，下降踩到地面就落地
        local nextY = actor.y + ms.vy * dt
        if not Control.HasTerrain() then
            actor.y = nextY
        elseif (ms.vy * sup) > 0 then
            if BoxBlocked(actor.x, nextY, halfW, height) then
                ms.vy = 0
            else
                actor.y = nextY
            end
        else
            local top = SupportTop(actor.x, actor.y, halfW, 1)
            if top ~= nil and (top - nextY) * sup >= 0 then
                actor.y = top
                ms.vy = 0
                ms.grounded = true
            else
                actor.y = nextY
            end
        end
    elseif not ms.grounded then
        if actor.inWater == true then
-- 液体里：重力被浮力抵消大半，速度向目标值靠拢（指数混合，帧率无关）。
-- 按住 W / 空格 主动上浮（liquidRiseSpeed）；
-- 按住 S（蹲）加速下潜；什么都不按时缓慢下沉（liquidSinkSpeed）。
            local rise = tonumber(cfg.liquidRiseSpeed) or 2.4
            local sink = tonumber(cfg.liquidSinkSpeed) or 1.2
            if sinkHeld then
                sink = tonumber(cfg.liquidSinkFast) or 3.5
            end
            local targetVy = -sup * sink * u
            if jumpHeld then
                targetVy = sup * rise * u
            end
            if sinkHeld then
-- S 优先：上浮途中按住 S 也立刻转为下潜
                targetVy = -sup * sink * u
            end
-- 已经比目标上浮速度更快（刚从水面窜出去的那一下）只做轻微阻尼，
-- 别把这一跳吸回水里
            if targetVy * sup > 0 and ms.vy * sup > 0 and (ms.vy - targetVy) * sup > 0 then
                ms.vy = ms.vy * math.exp(-dt * 4)
            else
                ms.vy = ms.vy + (targetVy - ms.vy) * (1 - math.exp(-dt * 8))
            end
        else
            ms.vy = ms.vy - sup * cfg.gravity * u * dt
-- 下落速度封顶：一帧最多掉 SCAN_DOWN 格以内，保证扫描面够用。
-- 缓降药水把封顶按倍率压低（FallSpeedScale 缓降时 0.35，查询失败按 1）
            local fallScale = 1
            if type(MCFPotions) == "table"
                and type(MCFPotions.FallSpeedScale) == "function" then
                local okP, got = MCF_Invoke(MCFPotions.FallSpeedScale, actor)
                if okP and type(got) == "number" and got > 0 then fallScale = got end
            end
            local fallSpeed = -ms.vy * sup
            local maxFall = FALL_MAX * u * fallScale
            if fallSpeed > maxFall then ms.vy = -sup * maxFall end
-- 蜘蛛网：竖直速度向"很小的下沉速度"靠拢。
-- ★ 向下必须先**硬夹**到 sinkSpeed，再做指数混合：纯指数混合要好几帧才收住，
--   而 22 格/秒的下落是 0.88 格/帧，单层蛛网两帧就被穿过去了 ——
--   玩家看到的是"穿过蛛网完全没减速"。硬夹保证进网那一帧就被按住。
            if inCobweb then
                local sink = CfgNumber(webCfg, "sinkSpeed", 0.25)
                local targetVy = -sup * sink * u
                local cap = sink * u
                local mag = ms.vy * sup
                if mag > cap then ms.vy = sup * cap elseif mag < -cap then ms.vy = -sup * cap end
                local damp = CfgNumber(webCfg, "sinkDamp", 8)
                if damp < 0 then damp = 0 end
                ms.vy = ms.vy + (targetVy - ms.vy) * (1 - math.exp(-dt * damp))
            end
        end
        local nextY = actor.y + ms.vy * dt
        local falling = (ms.vy * sup) < 0
        if not Control.HasTerrain() then
            actor.y = nextY
        elseif falling then
-- 水里不做 6 格吸附（原实现按 SCAN_DOWN 找地面）：浅水一松手就被瞬间拉到水底，
-- 看起来"有时根本不缓慢下浮"，只有深水才正常。水里只做 1 格探测 +
-- "这一帧会穿过水底"的落地判定，下沉速度完全交给上面的 vy 混合，深浅一致。
            local landCells = SCAN_DOWN
            if actor.inWater == true then landCells = 1 end
            local top = SupportTop(actor.x, actor.y, halfW, landCells)
            if top ~= nil and (top - nextY) * sup >= 0 then
                actor.y = top
-- 落地瞬间：先按**落地前的**竖直速度算黏液块反弹（水里不弹，泡水弹跳很假）
                if actor.inWater ~= true then
                    pendingBounce = SlimeBounceVy(actor.x, top, ms.vy, sup, u, halfW)
                end
                ms.vy = 0
                ms.grounded = true
                actor.jumping = false
            elseif BoxBlocked(actor.x, nextY, halfW, height) then
-- 下落路径被侧面方块挡住：能落到它顶上就落；不能就先把 y 推过去，
-- 由下面的 ResolvePenetration 统一处理（推出/抬到顶面），
-- 绝不能停在这里"悬空等下一帧"，否则人物会贴着坡面来回抖。
                local top2 = SurfaceUnder(actor.x, nextY, 2)
                if top2 ~= nil and (top2 - actor.y) * sup >= -TOL * u then
                    actor.y = top2
-- 侧面 / 斜着落到黏液块边缘也算弹（同样要在 vy 归零之前取速度）
                    if actor.inWater ~= true then
                        pendingBounce = SlimeBounceVy(actor.x, top2, ms.vy, sup, u, halfW)
                    end
                    ms.vy = 0
                    ms.grounded = true
                    actor.jumping = false
                else
                    actor.y = nextY
                end
            else
                actor.y = nextY
            end
        else
-- 上升：撞到天花板就停
            if BoxBlocked(actor.x, nextY, halfW, height) then
                ms.vy = 0
                ms.hits = (ms.hits or 0) + 1
            else
                actor.y = nextY
            end
        end
    else
-- 站着：先看脚下。走路时下坡 STEP_MAX 格以内直接贴下去，
-- 不走"离地-下落"路径；站着不动时只贴小缝，脚下方块被挖掉就正常坠落。
        if Control.HasTerrain() then
            local top = SupportTop(actor.x, actor.y, halfW, 2)
            if top == nil then
                ms.grounded = false
                ms.vy = 0
            else
                local drop = (actor.y - top) * sup  -- 正数 = 地面在脚下方
                local snapMax = TOL
                if not terrainChanged and movedHoriz then snapMax = STEP_MAX end
                if drop > u * snapMax then
-- 悬空太高：交给重力
                    ms.grounded = false
                    ms.vy = 0
                else
-- 小台阶直接贴地（包括脚陷进地里时往上贴）
                    actor.y = top
                end
            end
        end
    end
-- 5) 边界（先夹一次，穿透纠正再往里推；推完再夹一次）
-- ★ 需求 2026-12-13："接触地图边界时的额外空气墙"：旧口径把**中心**夹在
--   Control.Bounds 上，而 Bounds 本身又往里让了一整格，两者叠起来 = 停在地图边
--   一格外加一格，看起来就是墙前多出一堵看不见的墙。现在 Bounds 给的是地图真实
--   范围，这里只让**身体盒**贴到边上（往里缩 halfW），中心就能走到最后一格的中间。
    local function ClampToBounds(a)
        local b = Control.Bounds
        if a == nil or b == nil then return end
        local hw = (tonumber(halfW) or 0) * u
        local lo, hi = b.minX + hw, b.maxX - hw
        if hi < lo then lo, hi = (b.minX + b.maxX) * 0.5, (b.minX + b.maxX) * 0.5 end
        if a.x < lo then a.x = lo end
        if a.x > hi then a.x = hi end
    end
    ClampToBounds(actor)
-- 6) 穿透纠正：这一帧无论怎么移动，最终都不能停在方块里
    if Control.HasTerrain() then
        ResolvePenetration(actor, halfW, height)
    end
-- 6b) 黏液块反弹：必须在穿透纠正之后才赋速度 —— 纠正里的"贴地吸附"会把
--     贴在顶面上的竖直速度清零（d = 0 落在吸附区间里），先赋值等于白弹
    if pendingBounce ~= nil then
        ms.vy = pendingBounce
        ms.grounded = false
        actor.jumping = false
-- bounced = 本帧"落地但被弹回"：摔伤统计（V.TrackFall）靠它认这一次落地。
-- 没有这个标记的话，弹跳期间 grounded 一直是 false，起跳基准停在最初那一点，
-- 弹几次之后一旦落在普通方块上，摔伤会按最初的下落高度一次性结算。
        ms.bounced = true
    end
    ClampToBounds(actor)
-- 7) 交给状态机
    actor.grounded = ms.grounded
    actor.crouching = ms.crouching
    actor.inLadder = (inLadder and pendingBounce == nil) or nil
    if actor.inLadder then
        actor.ladderClimbVy = (climbingNow and ms.vy or 0)
    else
        actor.ladderClimbVy = nil
    end
end
-- 实体（生物 / NPC）竖直物理：水平位移由调用方先做完，这里只跑重力、落地与穿透纠正。
-- 与 Step 共用同一套常量与解析函数（TOL / FALL_MAX / SCAN_DOWN / SupportTop /
-- ResolvePenetration），所以生物和玩家踩的是同一块地面、卡模也是同一套纠正。
-- movedHoriz = 本帧水平位置真的动过（用于下坡贴地，站着不动只贴小缝）
-- terrainChanged = 本帧地形是否被改动；nil = 读 Control.TerrainChanged 的快照
-- skipVertical = true 时本帧的竖直位移已经由 ClimbStep 算好，这里不再叠重力
function Control.StepBody(actor, dt, cfg, movedHoriz, terrainChanged, skipVertical)
    if actor == nil or type(dt) ~= "number" or dt <= 0 then return end
    local ms = Control.EnsureState(actor)
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
-- 反弹标记是帧内标志（同 Step：每帧开头清掉，本帧真弹了才重新置位）
    ms.bounced = nil
-- 蜘蛛网：生物 / NPC 也照样被拖住（判定和 Step 共用 BodyOverlapsBlock）
    local inCobweb = BodyOverlapsBlock(actor.x, actor.y, halfW, height, "cobweb")
    local webCfg = BlockCfg("cobweb")
    ms.inCobweb = inCobweb
-- 本帧黏液块反弹算出来的竖直速度（落地时记下，穿透纠正之后再起飞）
    local pendingBounce = nil
    if skipVertical == true then
--  攀爬帧：竖直位移已由 ClimbStep 写好，不叠重力也不再吸地
    elseif not ms.grounded then
-- 重力，下落封顶（一帧最多掉 SCAN_DOWN 格，扫描面才够用）
        ms.vy = ms.vy - sup * cfg.gravity * u * dt
        local fallSpeed = -ms.vy * sup
        local maxFall = FALL_MAX * u
        if fallSpeed > maxFall then ms.vy = -sup * maxFall end
-- 蜘蛛网：竖直速度向很小的下沉速度靠拢（口径同 Step：先硬夹再混合）
        if inCobweb then
            local sink = CfgNumber(webCfg, "sinkSpeed", 0.25)
            local targetVy = -sup * sink * u
            local cap = sink * u
            local mag = ms.vy * sup
            if mag > cap then ms.vy = sup * cap elseif mag < -cap then ms.vy = -sup * cap end
            local damp = CfgNumber(webCfg, "sinkDamp", 8)
            if damp < 0 then damp = 0 end
            ms.vy = ms.vy + (targetVy - ms.vy) * (1 - math.exp(-dt * damp))
        end
        local nextY = actor.y + ms.vy * dt
        local falling = (ms.vy * sup) < 0
        if not Control.HasTerrain() then
            actor.y = nextY
        elseif falling then
            local top = SupportTop(actor.x, actor.y, halfW, SCAN_DOWN)
            if top ~= nil and (top - nextY) * sup >= 0 then
                actor.y = top
-- 落地瞬间：先按落地前的竖直速度算黏液块反弹，再把速度归零
                pendingBounce = SlimeBounceVy(actor.x, top, ms.vy, sup, u, halfW)
                ms.vy = 0
                ms.grounded = true
            elseif BoxBlocked(actor.x, nextY, halfW, height) then
-- 下落路径被侧面挡到：能落到它顶上就落，否则交给穿透纠正
                local top2 = SurfaceUnder(actor.x, nextY, 2)
                if top2 ~= nil and (top2 - actor.y) * sup >= -TOL * u then
                    actor.y = top2
                    pendingBounce = SlimeBounceVy(actor.x, top2, ms.vy, sup, u, halfW)
                    ms.vy = 0
                    ms.grounded = true
                else
                    actor.y = nextY
                end
            else
                actor.y = nextY
            end
        elseif BoxBlocked(actor.x, nextY, halfW, height) then
            ms.vy = 0
            ms.hits = (ms.hits or 0) + 1
        else
            actor.y = nextY
        end
    elseif Control.HasTerrain() then
-- 站着：脚下没地就交给重力（脚底方块被挖掉时自然坠落，不吸附）
        local top = SupportTop(actor.x, actor.y, halfW, 2)
        if top == nil then
            ms.grounded = false
            ms.vy = 0
        else
            local drop = (actor.y - top) * sup
            local snapMax = TOL
            if movedHoriz == true and terrainChanged ~= true then snapMax = STEP_MAX end
            if drop > u * snapMax then
                ms.grounded = false
                ms.vy = 0
            else
                actor.y = top
            end
        end
    end
    if Control.HasTerrain() then
        ResolvePenetration(actor, halfW, height)
    end
-- 黏液块反弹：同 Step —— 穿透纠正跑完再赋速度，否则会被贴地吸附清零
    if pendingBounce ~= nil then
        ms.vy = pendingBounce
        ms.grounded = false
        ms.bounced = true
    end
    actor.grounded = ms.grounded
end
-- 一格台阶：前方能不能直接跃上去
-- 三个条件全满足才算：前方平走被挡（真有台阶）、抬一格后身体不卡、抬起来脚下有支撑面。
-- 平地 / 两格墙 / 悬空都返回 false，避免"对着墙一直起跳"或"平地上乱跳"。
function Control.CanHopUp(actor, cfg, dir)
    if actor == nil then return false end
    if dir ~= 1 and dir ~= -1 then return false end
    if not Control.HasTerrain() then return false end
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
-- 平走被挡才是台阶：否则抬手就跳会变成一路蹦着走
    if not BoxBlocked(actor.x + dir * 0.5 * u, actor.y, halfW, height) then return false end
    local probeX = actor.x + dir * 0.5 * u
    local upY = actor.y + sup * u
    if BoxBlocked(probeX, upY, halfW, height) then return false end
    if SupportTop(probeX, upY, halfW, 1) == nil then return false end
-- 台阶顶面必须真有高差（半格床也算），否则算平地
    local hereTop = SupportTop(actor.x, actor.y, halfW, 1)
    local thereTop = SupportTop(probeX, upY, halfW, 1)
    if hereTop == nil or thereTop == nil then return false end
    return (thereTop - hereTop) * sup > 0.05 * u
end
-- 贴墙探针：身体前缘前方 0.34 格内、身体高度上是否被实心方块挡住（爬墙用）
-- 只看"挡得住整具身体"的方块：半格床这类不挡人的小碰撞体不算墙。
function Control.WallAhead(actor, cfg, dir)
    if actor == nil then return false end
    if dir ~= 1 and dir ~= -1 then return false end
    if not Control.HasTerrain() then return false end
    local u = Control.UnitOf(actor)
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
    return BoxBlocked(actor.x + dir * 0.34 * u, actor.y, halfW, height)
end
-- 攀爬一步：把身体沿竖直方向抬上去，返回 true = 这一帧真的升高了。
-- 为什么不交给 StepBody 的竖直积分：贴墙时身体盒和墙面那一列必然重叠（ColAt 会把
-- 边缘那一格算进来），StepBody 的 BoxBlocked 竖直检测会把上升速度清成 0，
-- 结果就是"每帧给一次向上速度、身体一格也不动"。
-- 天花板只按**自己那一列**判（halfW 减半）：正贴着的那面墙不算天花板。
function Control.ClimbStep(actor, cfg, dir, speedCells, dt)
    if actor == nil or not Control.HasTerrain() then return false end
    if type(dt) ~= "number" or dt <= 0 then return false end
    if type(speedCells) ~= "number" or speedCells <= 0 then return false end
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local halfW = (cfg.bodyHalfWidth or 0.16) * 0.5
    local height = cfg.bodyHeight or 1.75
    local nextY = actor.y + sup * speedCells * u * dt
    if BoxBlocked(actor.x, nextY, halfW, height) then return false end
    actor.y = nextY
    local ms = Control.EnsureState(actor)
    ms.vy = 0
    ms.grounded = false
    actor.grounded = false
-- 贴一下墙：不挤只会在原地垂直升，到墙顶那一帧没有水平推进，迈不上去
-- 挤不动（正贴着墙）是常态，返回值不用管 —— 挤得动就说明已经够到墙顶了
    if dir == 1 or dir == -1 then
        Control.MoveHorizontalStepped(actor, cfg, dir * 0.25 * u,
            cfg.bodyHalfWidth or 0.16, height)
    end
    return true
end
-- 前方边界：走到哪里开始没有支撑面
-- 探测点取"身体前缘再往前一点"，不是整格：拿整格探会在离台阶边缘还有半格时
-- 就判定为悬崖，人就提前松脚掉下去（表现为在台阶中间突然坠落、再被台面接住）。
-- 返回 true = 前沿前方没有支撑面，再往前就是下坡。
function Control.EdgeAhead(actor, cfg, dir)
    if actor == nil then return false end
    if dir ~= 1 and dir ~= -1 then return false end
    if not Control.HasTerrain() then return false end
    local u = Control.UnitOf(actor)
    local halfW = cfg.bodyHalfWidth or 0.16
-- 身体前缘 + 一个很小的余量：刚好踏出台面时才判成悬空
    local probeX = actor.x + dir * (halfW * u + u * 0.05)
    return SupportTop(probeX, actor.y, halfW, 1) == nil
end
-- 前方落差深度（格）：脚下到前方支撑面的距离；没有支撑面返回 nil
-- cells 可选：往下探几格，默认 3 —— 够判"一格台阶"和"浅坑"，再深就按悬崖处理
function Control.DropAhead(actor, cfg, dir, cells)
    if actor == nil then return false end
    if dir ~= 1 and dir ~= -1 then return false end
    if not Control.HasTerrain() then return false end
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local halfW = cfg.bodyHalfWidth or 0.16
    local probeX = actor.x + dir * (halfW * u + u * 0.05)
    local limit = math.max(1, math.floor(tonumber(cells) or 3))
    local top = SupportTop(probeX, actor.y, halfW, limit)
    if top == nil then return nil end
    return (actor.y - top) * sup / u
end
-- 前方是不是深洞：站在边缘、前方没有台面可迈、且落差达到 cells 格
-- 沿用 EdgeAhead / DropAhead 的探针位置（身体前缘），不会在离边缘还有半格时就误判
-- cells 由调用方给（村民游荡 = 5 格）；探不到支撑面一律按"更深"处理
function Control.HoleAhead(actor, cfg, dir, cells)
    if actor == nil then return false end
    if dir ~= 1 and dir ~= -1 then return false end
    if not Control.HasTerrain() then return false end
    local limit = math.max(1, math.floor(tonumber(cells) or 5))
    local u = Control.UnitOf(actor)
    local sup = Control.Up()
    local halfW = cfg.bodyHalfWidth or 0.16
    local probeX = actor.x + dir * (halfW * u + u * 0.05)
-- 能直接迈上去的是台阶，不是洞
    if Control.CanHopUp(actor, cfg, dir) then return false end
    local top = SupportTop(probeX, actor.y, halfW, limit)
    if top == nil then return true end
    local depth = (actor.y - top) * sup / u
-- 边界按"5 格及以上"算洞：不加容差，4.9 格仍然算可以迈下去的浅坑
    return depth >= limit
end
-- 走下台阶：把身体从"站在上一级"松成下落，交给重力接管
-- 只在落差 0~maxDrop 格、且前方不是"要爬上去的台阶"时生效
-- maxDrop 可选，默认 1.05 格（一格台阶）；村民游荡按配置给 5 格
function Control.StepDown(actor, cfg, dir, maxDrop)
    if actor == nil then return false end
    if not Control.HasTerrain() then return false end
    local ms = Control.EnsureState(actor)
    if ms.grounded ~= true then return false end
    local u = Control.UnitOf(actor)
    local halfW = cfg.bodyHalfWidth or 0.16
    local height = cfg.bodyHeight or 1.75
-- 前方是能爬上去的台阶：那是上坡，绝不能在这里松脚（否则会掉进台阶内部）
    if Control.CanHopUp(actor, cfg, dir) then return false end
-- 身体前缘已经踏出现有台面才算下坡；还在台面上就不该松脚
    if not Control.EdgeAhead(actor, cfg, dir) then return false end
    local limit = tonumber(maxDrop) or 1.05
    if limit < 1.05 then limit = 1.05 end
    local drop = Control.DropAhead(actor, cfg, dir, math.ceil(limit))
--  探不到支撑面（洞比 limit 还深）= 深坑，永不迈；正好 limit 格也算"以上"
    if drop == nil or drop <= 0 or drop >= limit then return false end
    ms.grounded = false
    ms.vy = 0
    return true
end
-- 跃上一格：只给竖直初速度，水平位移仍交给调用方的碰撞推进
-- 起跳力与玩家同源（cfg.jumpSpeed），所以跳跃高度也一致。
-- ★ vy 的符号必须乘 Up()：世界纵轴向下时"向上"是 y 减小，写成正号会直接往地里钻。
function Control.Hop(actor, cfg, dir)
    if actor == nil then return false end
    local ms = Control.EnsureState(actor)
    if ms.grounded ~= true then return false end
-- 蜘蛛网里不能抬腿起跳（生物 / NPC 走这条，玩家走 Step 的跳跃段）
    if BodyOverlapsBlock(actor.x, actor.y, cfg.bodyHalfWidth or 0.16,
        cfg.bodyHeight or 1.75, "cobweb") then
        local webCfg = BlockCfg("cobweb")
        if webCfg.blockJump ~= false then return false end
    end
    if not Control.CanHopUp(actor, cfg, dir) then return false end
    ms.vy = Control.Up() * (tonumber(cfg.jumpSpeed) or 5.4) * Control.UnitOf(actor)
    ms.grounded = false
    return true
end
-- 排错用
function Control.Report(actor)
    if actor == nil then return "no actor" end
    local ms = actor.moveState
    local u = Control.UnitOf(actor)
    return string.format(
        "pos=(%.1f,%.1f) cell=(%.2f,%.2f) vx=%.2f vy=%.1f grounded=%s up=%+d",
        actor.x, actor.y, actor.x / u, actor.y / u, actor.speedX or 0,
        (ms and ms.vy) or 0, tostring(actor.grounded), Control.Up())
end
