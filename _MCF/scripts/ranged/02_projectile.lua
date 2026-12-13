-- ranged/02_projectile.lua —— 射弹对象：创建 / 施加力 / 销毁
local __MCF_SCOPE = MCFModules.ranged
local D = __MCF_SCOPE.Defs
local P = {}
__MCF_SCOPE.Projectile = P
-- 本机层：特效句柄与绘制缓存（不进 data）
P.Local = { fx = {}, lastPos = {} }
-- 上限保护：id 上限 1.6e7（单精度整数精确边界，照 ModPrompt §2 的建议）
local MAX_ID = 16000000
-- 共享状态初始化（Load / 中途加入 / 回放恢复共用）
local function EnsureShared()
    if type(data) ~= "table" then return nil end
    local s = data.mcfRanged
    if type(s) ~= "table" then
        s = {}
        data.mcfRanged = s
    end
    if type(s.active) ~= "table" then s.active = {} end
    if type(s.liveIds) ~= "table" then s.liveIds = {} end
    if type(s.nextId) ~= "number" then s.nextId = 1 end
    if type(s.shots) ~= "table" then s.shots = {} end
-- ★ 插住的地形箭（需求 2026-12-13：退出重进后仍要看得见、捡得回）。
-- 不放在 08_stuck 的本机表里：本机表会随客户端重载清空，重进端只拿到
-- 房主的 data 快照，必须有共同记录才能重建。值是纯数据，特效句柄另存本机。
    if type(s.stuck) ~= "table" then s.stuck = {} end
-- ★ 三叉戟的耐久 / 附魔（发射端才知道，但要随 data 快照过给重进端）。
-- key = 发射键 "pid:seq"，与 data.mcfRanged.shots 同一套键。
    if type(s.tridentMeta) ~= "table" then s.tridentMeta = {} end
    return s
end
P.EnsureShared = EnsureShared
-- 配置读取
local function RangedCfg()
    if type(MCFActors) ~= "table" or type(MCFActors.Settings) ~= "table" then return nil end
    return MCFActors.Settings.Ranged
end
P.RangedCfg = RangedCfg
function P.Enabled()
    local cfg = RangedCfg()
    return cfg ~= nil and cfg.Enabled == true
end
-- 日志（限频，避免联机时刷屏）
local function Warn(key, msg)
    if Grid ~= nil and Grid.Utils ~= nil and type(Grid.Utils.ErrorRate) == "function" then
        Grid.Utils.ErrorRate(key, "[MCF.Ranged] " .. tostring(msg))
    elseif type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Ranged] " .. tostring(msg))
    end
end
P.Warn = Warn
-- 还能不能再建一支（上限 / 系统开关）
-- 发射端在"扣物品"之前先问一次：箭的实体由共同事件在各端创建，扣了东西
-- 却建不出箭的失败必须提前拦住，否则就成了"只在一端丢东西"。
-- ★ 只读 data：本函数可能在输入回调里调用，绝不能顺手补建共享表。
function P.CanCreate()
    if not P.Enabled() then return false end
    local s = (type(data) == "table") and data.mcfRanged or nil
    local cfg = RangedCfg()
    local maxActive = 64
    if cfg ~= nil then maxActive = math.floor(tonumber(cfg.MaxActive) or 64) end
    if maxActive < 1 then maxActive = 1 end
    if type(s) ~= "table" then return true end
    if type(s.liveIds) == "table" and #s.liveIds >= maxActive then return false end
    if (tonumber(s.nextId) or 0) >= MAX_ID then return false end
    return true
end
-- 创建射弹
-- 参数：
-- arrowId 箭矢注册 id（"arrow"）
-- x, y 世界坐标（世界单位）
-- vx, vy 初速（世界单位/秒）
-- owner 发射者的 playerId（用于伤害归属与友伤判定）
-- teamId 发射者队伍
-- frame 创建时的共享物理帧
-- weaponId 武器注册 id（可为 nil；只用于表现/统计）
-- shotDim 归属维度（可为 nil）：远端建箭必须传广播里带来的维度，
--         不传才退回"本机视图维度"（单机 / 旧载荷）
-- 返回：射弹记录（共享表里的那条），失败返回 nil
function P.CreateProjectile(arrowId, x, y, vx, vy, owner, teamId, frame, weaponId, shotDim)
    if not P.Enabled() then
        Warn("disabled", "CreateProjectile: ranged system disabled")
        return nil
    end
    local def = D.GetArrow(arrowId)
    if def == nil then
        Warn("noarrow", "unknown arrow id " .. tostring(arrowId))
        return nil
    end
    if type(x) ~= "number" or x ~= x then
        Warn("badx", "CreateProjectile: bad x=" .. tostring(x))
        return nil
    end
    if type(y) ~= "number" or y ~= y then
        Warn("bady", "CreateProjectile: bad y=" .. tostring(y))
        return nil
    end
    if type(vx) ~= "number" or vx ~= vx then vx = 0 end
    if type(vy) ~= "number" or vy ~= vy then vy = 0 end
    local s = EnsureShared()
    if s == nil then
        Warn("noshared", "CreateProjectile: shared state unavailable (data missing)")
        return nil
    end
    local cfg = RangedCfg()
    local maxActive = 64
    if cfg ~= nil then maxActive = math.floor(tonumber(cfg.MaxActive) or 64) end
    if maxActive < 1 then maxActive = 1 end
    if #s.liveIds >= maxActive then
        Warn("cap", "projectile cap reached (" .. tostring(maxActive) .. ")")
        return nil
    end
    local id = s.nextId
    if id >= MAX_ID then
        Warn("idcap", "projectile id space exhausted")
        return nil
    end
    s.nextId = id + 1
-- ★ 重力 / 阻力只认箭矢定义本身，禁止用弓的全局 cfg 覆盖：
-- 旧实现拿 MCFActors.Settings.Ranged.Gravity / .Drag 盖掉 def 值，本意是兜底
-- "定义先于 config/ranged.lua 装载"的顺序问题；但 bootstrap 已保证 config
-- 先装载，而且这个覆盖是全局的 —— 末影珍珠（drag=0）、火焰弹（gravity=0 /
-- drag=0）注册的专用物理全被弓的 10 / 0.25 污染，表现就是"珍珠沉得快、
-- 火球往下坠还有阻力"。每种射弹的物理以 RegisterArrow 的 def 为准；
-- 弓箭的数值由 RegisterDefaults 读 config 时写进自己的 def，同样不被覆盖。
    local gravity = def.gravity
    local drag = def.drag
-- ★ 维度归属：射弹只属于发射瞬间所在的维度。绘制（05_draw 只画本机视图
-- 维度的箭）、方块碰撞（03_physics 按它切表）、玩家命中（04_collision 按
-- 它过滤目标）都以这个字段为准 —— 不盖章的话，下界射出的箭在主世界视图
-- 里也会生成一份特效、还能撞上主世界的地形。
    local spawnDim = 0
    if shotDim ~= nil then
-- ★ 广播里带来的维度优先：这是"发射瞬间所在维度"的权威来源
        spawnDim = math.floor(tonumber(shotDim) or 0)
    elseif Dim ~= nil and type(Dim.LocalIndex) == "function" then
        spawnDim = math.floor(tonumber(Dim.LocalIndex()) or 0)
    end
    local rec = {
        id = id,
        arrow = arrowId,
        weapon = weaponId,
        owner = tonumber(owner) or 0,
        team = tonumber(teamId) or 0,
        dim = spawnDim,
        x = x, y = y,
        vx = vx, vy = vy,
-- 力累加器：ApplyForce 往这里写，积分后清零（见 physics）
        fx = 0, fy = 0,
        born = tonumber(frame) or 0,
-- 寿命用帧数存，避免依赖本机时间；25 帧 = 1 秒
        lifeFrames = math.max(1, math.floor(def.life * 25 + 0.5)),
        damage = def.damage,
        knockback = def.knockback,
        critScale = def.critScale,
        hitRadius = def.hitRadius,
        gravity = gravity,
        drag = drag,
-- 已命中的玩家（穿透箭用；默认不穿透，命中即销毁）
        hitPlayers = {},
        pierce = def.pierce == true,
    }
    s.active[id] = rec
    s.liveIds[#s.liveIds + 1] = id
    return rec
end
-- 施加力（需求：施加力）
function P.ApplyForce(id, fx, fy)
    local s = EnsureShared()
    if s == nil then return false end
    local rec = s.active[tonumber(id) or -1]
    if rec == nil then return false end
    if type(fx) == "number" and fx == fx then rec.fx = (rec.fx or 0) + fx end
    if type(fy) == "number" and fy == fy then rec.fy = (rec.fy or 0) + fy end
    return true
end
-- 施加冲量：直接改速度（爆炸冲击波、击退反射用）
function P.ApplyImpulse(id, ix, iy)
    local s = EnsureShared()
    if s == nil then return false end
    local rec = s.active[tonumber(id) or -1]
    if rec == nil then return false end
    if type(ix) == "number" and ix == ix then rec.vx = (rec.vx or 0) + ix end
    if type(iy) == "number" and iy == iy then rec.vy = (rec.vy or 0) + iy end
    return true
end
-- 直接设置速度（保留给"追踪弹"这类需求）
function P.SetVelocity(id, vx, vy)
    local s = EnsureShared()
    if s == nil then return false end
    local rec = s.active[tonumber(id) or -1]
    if rec == nil then return false end
    if type(vx) == "number" and vx == vx then rec.vx = vx end
    if type(vy) == "number" and vy == vy then rec.vy = vy end
    return true
end
-- 销毁
function P.Destroy(id, reason)
    local s = EnsureShared()
    if s == nil then return false end
    id = tonumber(id) or -1
    local rec = s.active[id]
    if rec == nil then return false end
    P.CancelEffect(id)
    s.active[id] = nil
    for i = 1, #s.liveIds do
        if s.liveIds[i] == id then
            table.remove(s.liveIds, i)
            break
        end
    end
    P.Local.lastPos[id] = nil
-- 销毁通知（06_sync 会把它变成一次广播，见那里）
    if __MCF_SCOPE.Sync ~= nil and type(__MCF_SCOPE.Sync.QueueGone) == "function" then
        __MCF_SCOPE.Sync.QueueGone(id, reason or 0)
    end
    return true
end
-- 遍历（确定性：走 liveIds 数组，不用 pairs(active)）
function P.LiveIds()
    local s = EnsureShared()
    if s == nil then return {} end
    local out = {}
    for i = 1, #s.liveIds do out[i] = s.liveIds[i] end
    return out
end
function P.Get(id)
    local s = EnsureShared()
    if s == nil then return nil end
    return s.active[tonumber(id) or -1]
end
function P.Count()
    local s = EnsureShared()
    if s == nil then return 0 end
    return #s.liveIds
end
-- 本机特效句柄（不让共享表碰函数/句柄）
function P.SetEffect(id, fxId)
    P.Local.fx[tonumber(id) or -1] = fxId
end
function P.GetEffect(id)
    return P.Local.fx[tonumber(id) or -1]
end
function P.CancelEffect(id)
    id = tonumber(id) or -1
    local fxId = P.Local.fx[id]
    P.Local.fx[id] = nil
    if fxId == nil then return end
    if type(__MCF_SCOPE.Draw) == "table" and type(__MCF_SCOPE.Draw.Cancel) == "function" then
        __MCF_SCOPE.Draw.Cancel(fxId)
    end
end
-- 全清（换局 / 回放定位 / 重开）
function P.ClearAll()
    local s = EnsureShared()
    if s == nil then return end
    local ids = {}
    for i = 1, #s.liveIds do ids[i] = s.liveIds[i] end
    for i = 1, #ids do P.CancelEffect(ids[i]) end
    s.active = {}
    s.liveIds = {}
    s.shots = {}
    s.stuck = {}
    s.tridentMeta = {}
    P.Local.fx = {}
    P.Local.lastPos = {}
    if type(__MCF_SCOPE.Draw) == "table" and type(__MCF_SCOPE.Draw.CancelAll) == "function" then
        __MCF_SCOPE.Draw.CancelAll()
    end
end
