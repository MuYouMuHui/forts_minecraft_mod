-- ranged/03_physics.lua —— 射弹物理：积分 + 子步推进 + 网格碰撞
local __MCF_SCOPE = MCFModules.ranged
local D = __MCF_SCOPE.Defs
local PJ = __MCF_SCOPE.Projectile
local PH = {}
__MCF_SCOPE.Physics = PH
-- 物理帧率（与引擎一致；不读本机时间）
PH.FPS = 25
-- 工具：读一格是否实心
local function SolidAt(col, row)
    if col == nil or row == nil then return false end
    if type(Blocks) == "table" and type(Blocks.IsSolid) == "function" then
        return Blocks.IsSolid(col, row) == true
    end
    return false
end
-- 射弹点是否撞进这一格的碰撞体积
-- 床这类半格方块只有下半格挡箭：点在上表面以上时应当直接飞过去，
-- 否则画面里“床面上方空着”却会把箭拦下来。
local function TerrainHit(col, row, y, up)
    if not SolidAt(col, row) then return false end
    if type(Blocks) ~= "table" or type(Blocks.SolidHeight) ~= "function" then
        return true
    end
    local height = Blocks.SolidHeight(col, row)
    if type(height) ~= "number" or height ~= height then return true end
    if height >= 1 then return true end
    if height <= 0 then return false end
    if type(Blocks.SolidTopY) ~= "function" then return true end
    local top = Blocks.SolidTopY(row, height, up)
    if top == nil then return true end
    return (top - y) * up >= 0
end
-- 世界点 -> 格号（用夹紧版，保证拿到的永远是合法格号）
local function CellOf(x, y)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil, nil, false end
    if type(Grid.Grid.CellFromWorldClamped) == "function" then
        return Grid.Grid.CellFromWorldClamped(x, y)
    end
    local c, r = Grid.Grid.CellFromWorld(x, y)
    return c, r, (c == nil)
end
-- 地图边界（世界单位）：先问引擎的可见世界范围，拿不到再用格数口径兜底
-- （players/script/02_world.lua 是同一套取法）。拿不到返回 nil。
local function WorldBounds()
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local gg = Grid.Grid
    local minX, maxX, minY, maxY = nil, nil, nil, nil
    if type(gg.GetWorldExtents) == "function" then
        local ok, ext = MCF_Invoke(gg.GetWorldExtents)
        if ok and type(ext) == "table" then
            minX, maxX = tonumber(ext.MinX), tonumber(ext.MaxX)
            minY, maxY = tonumber(ext.MinY), tonumber(ext.MaxY)
        end
    end
    if not (minX and maxX and minY and maxY) then
        local cell = tonumber(gg.cellSize) or 128
        local cols, rows = tonumber(gg.columns), tonumber(gg.rows)
        local ox = tonumber(gg.originX) or 0
        local oy = tonumber(gg.originY) or 0
        if cell > 0 and cols and rows and cols > 0 and rows > 0 then
            minX, maxX = ox, ox + cols * cell
            minY, maxY = oy, oy + rows * cell
        end
    end
    if not (minX and maxX and minY and maxY) then return nil end
    if maxX <= minX or maxY <= minY then return nil end
    return minX, maxX, minY, maxY
end
--  边界反弹：左/右/上边缘当墙反弹；底部边界不弹（落出地图底部直接销毁）。
--  ★ 确定性：只用共享射弹字段和世界的固定范围，各端算出同一结果。
local function BoundBounce(rec)
    if rec == nil then return false end
    local cfg = PJ.RangedCfg()
    if cfg ~= nil and cfg.BoundBounceEnabled == false then return false end
    local minX, maxX, minY, maxY = WorldBounds()
    if minX == nil then return false end
    local damp, maxBounce = 0.6, 6
    if cfg ~= nil then
        damp = tonumber(cfg.BoundBounceDamp) or damp
        maxBounce = math.floor(tonumber(cfg.BoundBounceMax) or maxBounce)
    end
    if damp ~= damp then damp = 0.6 end
    if damp < 0.05 then damp = 0.05 end
    if damp > 0.95 then damp = 0.95 end
    if maxBounce < 1 then maxBounce = 1 end
    local n = math.floor(tonumber(rec.boundBounces) or 0) + 1
    rec.boundBounces = n
    if n > maxBounce then return false end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
-- 边距 = 命中半径（贴着墙面弹，不是弹到图外再回来）；小图里不能让边距吃掉整张图
    local padX = math.min((tonumber(rec.hitRadius) or 0.18) * cell, (maxX - minX) * 0.4)
    local padY = math.min((tonumber(rec.hitRadius) or 0.18) * cell, (maxY - minY) * 0.4)
    local x, y = tonumber(rec.x), tonumber(rec.y)
    if x == nil or y == nil then return false end
    -- 底部边界不反弹：按世界朝向判断下方（+y 朝上时底部是 minY，-y 朝上时底部是 maxY）
    local bottomEnabled = true
    if cfg ~= nil and cfg.BoundBounceBottom == false then bottomEnabled = false end
    if not bottomEnabled then
        local up = PH.UpSign()
        local pastBottom = (up >= 0 and y <= minY + padY) or (up < 0 and y >= maxY - padY)
        if pastBottom then return false end
    end
    local vx, vy = tonumber(rec.vx) or 0, tonumber(rec.vy) or 0
    local hit = false
    if x < minX + padX then
        x = minX + padX
        if vx < 0 then vx = -vx * damp end
        hit = true
    elseif x > maxX - padX then
        x = maxX - padX
        if vx > 0 then vx = -vx * damp end
        hit = true
    end
    if y < minY + padY then
        y = minY + padY
        if vy < 0 then vy = -vy * damp end
        hit = true
    elseif y > maxY - padY then
        y = maxY - padY
        if vy > 0 then vy = -vy * damp end
        hit = true
    end
    if not hit then return false end
    rec.x, rec.y = x, y
    rec.vx, rec.vy = vx, vy
    return true
end
-- 纵轴符号：+1 = 世界 +y 朝上
local function UpSign()
    local up = 1
    if type(Control) == "table" and type(Control.Up) == "function" then
        local ok, v = MCF_Invoke(Control.Up)
        if ok and (v == 1 or v == -1) then up = v end
    elseif type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local ok, v = MCF_Invoke(MCFActors.UpSign)
        if ok and (v == 1 or v == -1) then up = v end
    end
    return up
end
PH.UpSign = UpSign
-- 单步积分（无碰撞）—— 供外部（追踪弹、风场调试）复用
-- 两边的单位本来就不一致：
-- · 创建射弹（player/vitals/07_ranged.lua:230）给的是**世界单位/秒**：
-- vx = dirX * speed * cell （speed 是"格/秒"，乘 cell 换成世界单位）
-- · gravity 是**格/秒²**（config/ranged.lua 的 R.Gravity，单位注释写着 cells/s^2）
-- 旧实现直接 `vy = vy - gravity * UpSign()`，把"格/秒²"当成"世界单位/秒²"用，
-- 于是重力弱了 cell 倍（128 倍）：8 格/秒² 实际只有 0.0625 格/秒²，
-- 一帧只掉 2.5 世界单位 —— 表现就是"箭沿直线飞，完全看不出下坠"。
-- 现在统一在世界单位下积分：重力先乘 cell 换成世界单位/秒²。
function PH.Integrate(rec, dt)
    if rec == nil or dt == nil or dt <= 0 then return end
-- 世界单位 / 格：模型的物理都在世界单位下跑，重力必须换算过来
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
-- 力累加器 -> 加速度（力由外部按"世界单位/秒²"给）；积分后清零（力是"本帧一次"的）
    local ax = rec.fx or 0
    local ay = (rec.fy or 0) - (rec.gravity or 0) * cell * UpSign()
    rec.fx, rec.fy = 0, 0
    rec.vx = (rec.vx or 0) + ax * dt
    rec.vy = (rec.vy or 0) + ay * dt
-- 空气阻力：各向同性**指数衰减** k = e^(-drag*dt)
    local drag = rec.drag or 0
    if drag ~= drag then drag = 0 end          -- NaN
    if drag < 0 then drag = 0 end              -- 负阻力 = 加速，没有物理意义
    if drag > 20 then drag = 20 end            -- 与 config 的 clamp 上限一致
    if drag > 0 then
        local k = math.exp(-drag * dt)
        rec.vx = rec.vx * k
        rec.vy = rec.vy * k
    end
-- 终端速度护栏：外力（爆炸冲击波、风场）叠加到离谱时不产生天文数字速度
-- 200 格/秒 = 5 倍满蓄力初速，正常玩法永远碰不到；
-- 真碰到了说明有 bug，宁可让箭收敛也不要让碰撞检测崩掉。
    local cap = 200 * cell
    if rec.vx > cap then rec.vx = cap
    elseif rec.vx < -cap then rec.vx = -cap end
    if rec.vy > cap then rec.vy = cap
    elseif rec.vy < -cap then rec.vy = -cap end
end
-- 箭矢定义（命中钩子从这里取）：拿不到返回 nil
local function DefOf(rec)
    if rec == nil or D == nil or type(D.GetArrow) ~= "function" then return nil end
    return D.GetArrow(rec.arrow)
end
-- ★ 静止支撑复检（需求：点燃 TNT 落地静止后，下方方块被炸掉要跟着掉下去，
-- 原版口径"悬空必掉"）：resting 状态完全跳过物理，支撑消失无从得知 ——
-- 每帧查一次支撑格（当前格沿纵轴退一格），不再实心就解除 resting，
-- 恢复积分自然下落（落回实心面会再次 rest，不会抖）。覆盖所有 resting 射弹
-- （tnt / tnt_primed / 鱼饵）；贴墙停住的也一并放下（原版：撞墙的 TNT 会落地）。
local function RestSupport(rec)
-- 勾住目标（玩家 / 射弹）的鱼饵不参与支撑复检：它"挂在鱼线上"，
-- 每帧被勾取方贴到目标位置（scripts/fishing_rod.lua 的 BobberStep），
-- 下方没方块是常态，解除 resting 反而会让鱼饵掉下去
    if rec.hookedPid ~= nil or rec.hookedProjId ~= nil then return end
-- 插住的三叉戟也是"钉在方块里"：插在竖直墙上时下方本来就没方块，
-- 走支撑复检会把它当成悬空放下去，所以整段跳过。
    if rec.landed == true then return end
    local col, row = CellOf(rec.x, rec.y)
    if col == nil then return end
    local up = UpSign()
    if not SolidAt(col, row - up) then
        rec.resting = false
    end
end
-- 积分 + 子步 + 碰撞的主体（不含寿命结算）。
-- 返回 "player" / "terrain" / "out"（终局，调用方直接返回）或 nil（继续）。
-- ★ 方块表按射弹自己的维度读：调用方负责先 WithViewDim(rec.dim) 再进来。
local function MoveAndCollide(rec, dt, frame)
    if rec.resting ~= true then
-- 先做一次整体积分（速度），再按子步推进位置
        PH.Integrate(rec, dt)
        local speed = math.sqrt((rec.vx or 0) ^ 2 + (rec.vy or 0) ^ 2)
        local cfg = PJ.RangedCfg()
        local maxSub = 8
        if cfg ~= nil then maxSub = math.floor(tonumber(cfg.MaxSubSteps) or 8) end
        if maxSub < 1 then maxSub = 1 end
        if maxSub > 32 then maxSub = 32 end
-- 子步数：速度 × dt 决定这一帧要走多远；每步目标 <= 1/8 格
        local cell = 128
        if type(Grid) == "table" and type(Grid.Grid) == "table" then
            cell = tonumber(Grid.Grid.cellSize) or 128
        end
        local stepLen = speed * dt
        local subLen = cell * 0.125
        local subSteps = 1
        if subLen > 0 then
            subSteps = math.ceil(stepLen / subLen)
            if subSteps < 1 then subSteps = 1 end
            if subSteps > maxSub then subSteps = maxSub end
        end
        local sdt = dt / subSteps
-- 世界纵轴符号整帧取一次：半格方块的上表面换算要用它，别在子步里反复探测
        local up = PH.UpSign()
        local prevX, prevY = rec.x, rec.y
        for i = 1, subSteps do
            prevX, prevY = rec.x, rec.y
            rec.x = rec.x + (rec.vx or 0) * sdt
            rec.y = rec.y + (rec.vy or 0) * sdt
-- ① 玩家命中（优先于地形：贴着墙站着的人也应该被射到）
            local hit = nil
            if type(__MCF_SCOPE.Collision) == "table"
                and type(__MCF_SCOPE.Collision.HitPlayer) == "function" then
                hit = __MCF_SCOPE.Collision.HitPlayer(rec, prevX, prevY, rec.x, rec.y, frame)
            end
-- ①b 动物命中：同一段线路上和玩家一起比，线段先撞到谁就算谁。
-- 只对有伤害的射弹生效：珍珠 / 火焰弹 / 扔出的 TNT 命中动物时保持原行为
-- （穿过去，交给各自的钩子），否则它们会被动物挡住还什么都不发生。
            local mobHit = nil
            if (tonumber(rec.damage) or 0) > 0
                and type(__MCF_SCOPE.Collision) == "table"
                and type(__MCF_SCOPE.Collision.HitMob) == "function" then
                local okM, gotM = MCF_Invoke(__MCF_SCOPE.Collision.HitMob,
                    rec, prevX, prevY, rec.x, rec.y)
                if okM and type(gotM) == "table" then mobHit = gotM end
            end
            if mobHit ~= nil and (hit == nil or mobHit.t < hit.t) then
-- 记账只在这里做（真正消费了这次命中）：碰撞查询本身不写已命中表，
-- 否则同一子步里被判给更近目标的另一方会被永久排除。
                if type(__MCF_SCOPE.Collision) == "table"
                    and type(__MCF_SCOPE.Collision.MarkMobHit) == "function" then
                    __MCF_SCOPE.Collision.MarkMobHit(rec, mobHit.mob)
                end
                local mobHandled = false
                local mobDef = DefOf(rec)
                if mobDef ~= nil and type(mobDef.onHitMob) == "function" then
                    local okMh, mh = MCF_Invoke(mobDef.onHitMob, rec, mobHit, frame)
                    mobHandled = (okMh and mh == true)
                end
                if mobHandled ~= true and type(__MCF_SCOPE.Damage) == "table"
                    and type(__MCF_SCOPE.Damage.OnHitMob) == "function" then
                    MCF_Invoke(__MCF_SCOPE.Damage.OnHitMob, rec, mobHit, frame)
                end
                if rec.pierce ~= true then
                    PJ.Destroy(rec.id, 2)
                    return "mob"
                end
                hit = nil
            end
            if hit ~= nil then
-- 命中钩子优先（末影珍珠 / 火焰弹 / 扔出 TNT 用）：返回 true = 已处理
                local handled = false
                local def = DefOf(rec)
                if def ~= nil and type(def.onHitPlayer) == "function" then
                    local okH, h = MCF_Invoke(def.onHitPlayer, rec, hit, frame)
                    handled = (okH and h == true)
                end
                if handled ~= true and type(__MCF_SCOPE.Damage) == "table"
                    and type(__MCF_SCOPE.Damage.OnHitPlayer) == "function" then
                    __MCF_SCOPE.Damage.OnHitPlayer(rec, hit, frame)
                end
                if type(__MCF_SCOPE.Collision) == "table"
                    and type(__MCF_SCOPE.Collision.MarkPlayerHit) == "function" then
                    __MCF_SCOPE.Collision.MarkPlayerHit(rec, hit.pid)
                end
                if rec.pierce ~= true then
                    PJ.Destroy(rec.id, 2)
                    return "player"
                end
            end
-- ② 地形
            local col, row, clamped = CellOf(rec.x, rec.y)
            if col == nil then
                PJ.Destroy(rec.id, 3)
                return "out"
            end
            if clamped then
-- 越界：撞到地图边界。需求 2026-12-13：边界当墙 —— 弹回来而不是销毁。
-- 注意这里不做地形判定：位置已被夹回图内，格号是夹紧后的旧值，
-- 这一子步就当"撞了一下面"，下一子步再从新位置继续。
                if BoundBounce(rec) then return nil end
-- 底部不反弹 / 超次数 / 开关关闭：直接销毁，返回 "out"
                PJ.Destroy(rec.id, 3)
                return "out"
            end
            if TerrainHit(col, row, rec.y, up) then
-- 命中钩子优先：true = 已处理（销毁）；"rest" = 落地停留（不销毁）
                local handled = false
                local def = DefOf(rec)
                if def ~= nil and type(def.onHitTerrain) == "function" then
                    local okH, h = MCF_Invoke(def.onHitTerrain, rec, col, row, frame)
                    handled = (okH and h ~= nil and h ~= false)
                end
                if handled ~= true then
                    if type(__MCF_SCOPE.Damage) == "table"
                        and type(__MCF_SCOPE.Damage.OnHitTerrain) == "function" then
                        __MCF_SCOPE.Damage.OnHitTerrain(rec, col, row, frame)
                    end
                end
                if rec.resting == true then
                    return "resting"  -- 已处理且要停留：速度已清零，等寿命
                end
                PJ.Destroy(rec.id, 1)
                return "terrain"
            end
        end
    else
-- ★ resting：支撑复检（下方方块被炸掉 → 解除停留，跟着掉下去）
        RestSupport(rec)
    end
    return nil
end
-- 单个射弹推进一帧（带子步与碰撞）
-- 返回 "alive" / "terrain" / "out" / "resting" / "expired"（字符串给调用方记日志用）
-- ★ resting：落地停留（扔出的点燃 TNT）。命中钩子把速度清零并标记 resting，
-- 之后每帧跳过积分与碰撞，只等寿命到点（onExpire 接手爆炸）。
function PH.StepOne(rec, dt, frame)
    if rec == nil then return "gone" end
    if dt == nil or dt <= 0 then return "alive" end
-- ⓪ 每帧钩子（钓鱼竿的射弹勾取扫描等）：resting 与否都跑。
-- 全端确定性：同一物理帧、同一份共享位置，各端自己扫出同一结论，
-- 钩子只写共享射弹字段、不走事件。
    local defStep = DefOf(rec)
    if defStep ~= nil and type(defStep.onStep) == "function" then
        MCF_Invoke(defStep.onStep, rec, frame)
    end
-- ① ★ 维度隔离：方块碰撞 / 支撑复检一律读射弹**自己的维度**的方块表，
-- 不读本机视图维度 —— 下界射出的箭要撞下界的墙；两台机器视图停在不同维度
-- 时，也必须在同一张表上算出同一份碰撞结果（确定性不能分叉）。
    local dim = math.floor(tonumber(rec.dim) or 0)
    local outcome = nil
    if type(Blocks) == "table" and type(Blocks.WithViewDim) == "function" then
        outcome = Blocks.WithViewDim(dim, function()
            return MoveAndCollide(rec, dt, frame)
        end)
    else
        outcome = MoveAndCollide(rec, dt, frame)
    end
    if outcome ~= nil then return outcome end
-- ② 寿命（帧数）
    local age = (tonumber(frame) or 0) - (tonumber(rec.born) or 0)
    if rec.lifeFrames ~= nil and age >= rec.lifeFrames then
-- 寿命钩子（扔出 TNT 的引信到点）：在销毁前给一次最后位置结算的机会
        local def = DefOf(rec)
        if def ~= nil and type(def.onExpire) == "function" then
            MCF_Invoke(def.onExpire, rec, frame)
        end
        PJ.Destroy(rec.id, 0)
        return "expired"
    end
    if rec.resting == true then return "resting" end
    return "alive"
end
-- 全量步进：在共享物理帧里调用一次
-- 返回 { alive=, terrain=, player=, out=, expired= } 统计（调试/日志用）
function PH.Step(frame)
    local stats = { alive = 0, terrain = 0, player = 0, out = 0, expired = 0 }
    if not PJ.Enabled() then return stats end
-- ★ 重进端的 SY.shotSeq 是空的，必须在处理任何活动射弹**之前**从 data 重建；
--   否则第一帧捡起三叉戟时 onStep 把 lifeFrames 归零，StepOne 当场销毁，
--   PJ.Destroy 找不到发射键，各端收不到 MCF_ArrowGone，画面上会留一把假戟。
    local SY = __MCF_SCOPE.Sync
    if type(SY) == "table" and type(SY.RebuildShotIndex) == "function" then
        MCF_Invoke(SY.RebuildShotIndex)
    end
    local dt = 1 / PH.FPS
    local ids = PJ.LiveIds()
    for i = 1, #ids do
        local rec = PJ.Get(ids[i])
        if rec ~= nil then
            local r = PH.StepOne(rec, dt, frame)
            if r == "alive" then stats.alive = stats.alive + 1
            elseif r == "terrain" then stats.terrain = stats.terrain + 1
            elseif r == "player" then stats.player = stats.player + 1
            elseif r == "out" then stats.out = stats.out + 1
            elseif r == "expired" then stats.expired = stats.expired + 1
            end
        end
    end
-- ★ 发射端随附字段的兜底回收（长时间没建成记录时清掉本机残留）。
    if type(SY) == "table" and type(SY.Step) == "function" then
        MCF_Invoke(SY.Step, frame)
    end
-- ★ 插住的箭"走近回收"扫描（ranged/08_stuck.SE.StepStuck）：
-- 放在物理帧里是因为它要**发东西进背包**（共享状态变更），显示帧不能改共同状态；
-- 各端每帧都跑，但只有箭主人那一端会真的发物品，别的端只看别人发的回收事件。
-- 08_stuck 比本文件晚装载，所以这里按名字现取，不能缓存。
    local SE = __MCF_SCOPE.Stuck
    if type(SE) == "table" and type(SE.StepStuck) == "function" then
        MCF_Invoke(SE.StepStuck, frame)
    end
    return stats
end
