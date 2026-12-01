--  ranged/06_draw.lua —— 射弹绘制（本机表现层）
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
local DR = {}
__MCF_SCOPE.Draw = DR
-- 本机绘制缓存：id -> { fxId, x, y, angle }
DR.cache = {}
-- 本机预览的绘制缓存：发射键 -> { fxId, x, y }（预览不是共同记录，单独一张表）
DR.previewCache = {}
-- 命中特效列表（一次性，播完就丢）
DR.hits = {}
--  引擎调用（统一走 MCF_Invoke，失败不抛错）
local function SpawnEffect(effectFile, x, y, dx, dy)
    if type(SpawnEffectEx) ~= "function" then return nil end
    local ok, id = MCF_Invoke(SpawnEffectEx, effectFile,
        { x = x, y = y, z = 0 }, { x = dx or 1, y = dy or 0, z = 0 })
    if not ok then return nil end
    local n = tonumber(id)
    if n == nil or n <= 0 then return nil end
    return n
end
local function MoveEffect(fxId, x, y, dx, dy)
    if fxId == nil then return false end
    if type(SetEffectPosition) == "function" then
        local ok, alive = MCF_Invoke(SetEffectPosition, fxId, { x = x, y = y, z = 0 })
        if ok and alive == false then return false end
    end
    if type(SetEffectDirection) == "function" and dx ~= nil then
        MCF_Invoke(SetEffectDirection, fxId, { x = dx, y = dy or 0, z = 0 })
    end
    return true
end
local function KillEffect(fxId)
    if fxId == nil then return end
    if type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, fxId)
    elseif type(DisableEffect) == "function" then
        MCF_Invoke(DisableEffect, fxId)
    end
end
DR.Cancel = KillEffect
--  药水射弹的贴图名：potions 模块按瓶内液体颜色给出 "<kind>_potion_<色表短 id>"。
--  本机射弹看 rec.potionBase，远端复制品看广播带来的 rec.potionColourIndex；
--  两者都取不到（非药水 / 旧载荷）时返回 nil，落回注册表里的统一贴图。
local function PotionEffectName(rec)
    if type(rec) ~= "table" then return nil end
    if type(MCFModules) ~= "table" then return nil end
    local PT = MCFModules.potions
    if type(PT) ~= "table" then return nil end
    PT = PT.Potions
    if type(PT) ~= "table" or type(PT.ProjectileEffectName) ~= "function" then return nil end
    local ok, name = MCF_Invoke(PT.ProjectileEffectName, rec)
    if ok and type(name) == "string" and name ~= "" then return name end
    return nil
end
--  箭矢特效文件路径：<模组根>/effects/proj_<名字>.lua
local function ProjectileEffectFile(rec)
    local name = "arrow"
    local cfg = PJ.RangedCfg()
    if cfg ~= nil then name = tostring(cfg.ProjectileEffect or "arrow") end
    local def = nil
    if __MCF_SCOPE.Defs ~= nil and type(__MCF_SCOPE.Defs.GetArrow) == "function" then
        def = __MCF_SCOPE.Defs.GetArrow(rec and rec.arrow)
    end
    if def ~= nil and type(def.effect) == "string" and def.effect ~= "" then
        name = def.effect
    end
--  药水优先：按色表短 id 拼出的贴图比注册表里的通用名更具体
    local potion = PotionEffectName(rec)
    if potion ~= nil then name = potion end
    local sid = SID
    if type(sid) ~= "table" or type(sid.Join) ~= "function" then
        return "effects/proj_" .. name .. ".lua"
    end
    return sid.Join("effects/proj_" .. name .. ".lua")
end
DR.ProjectileEffectFile = ProjectileEffectFile
--  命中特效（一次性）
function DR.PlayHitEffect(x, y, kind)
    if type(x) ~= "number" or type(y) ~= "number" then return end
    local cfg = PJ.RangedCfg()
    local name = nil
    if cfg ~= nil and kind == "terrain" then name = cfg.ImpactEffect end
    if name == nil then return end
    local sid = SID
    local file = (type(sid) == "table" and type(sid.Join) == "function")
        and sid.Join("effects/fx_" .. tostring(name) .. ".lua")
        or ("effects/fx_" .. tostring(name) .. ".lua")
    SpawnEffect(file, x, y, 1, 0)
end
--  显示帧：为每个活跃箭矢维护特效
function DR.Frame(timeDelta)
    if not PJ.Enabled() then
        DR.CancelAll()
        return
    end
    local dt = tonumber(timeDelta) or (1 / 60)
    if dt <= 0 or dt ~= dt then dt = 1 / 60 end
    local ids = PJ.LiveIds()
    local alive = {}
    local cfg = PJ.RangedCfg()
    local rotate = (cfg == nil) or (cfg.RotateToVelocity ~= false)
--  引擎的 SetEffectDirection 给的是"贴图顶端朝哪边"，而 proj_arrow 这张
--  贴图的箭头方向与贴图自身坐标并不重合（画的时候是斜的），
--  所以按速度方向直接摆会有明显偏差。这里统一加一个固定角度偏移，
--  让箭头真正指向飞行方向。
    local angleOffset = 0
    if cfg ~= nil then
        angleOffset = tonumber(cfg.ProjectileAngleOffset) or 0
    end
    local offCos, offSin = 1, 0
    if angleOffset ~= 0 then
        local rad = math.rad(angleOffset)
        offCos, offSin = math.cos(rad), math.sin(rad)
    end
-- 把"速度单位向量"按 angleOffset 旋转（与贴图坐标系同一套 x/y 约定）
    local function AimDir(vx, vy)
        local dx, dy = 1, 0
        if rotate then
            local len = math.sqrt(vx * vx + vy * vy)
            if len > 1e-6 then dx, dy = vx / len, vy / len end
        end
        if angleOffset ~= 0 then
            dx, dy = dx * offCos - dy * offSin, dx * offSin + dy * offCos
        end
        return dx, dy
    end
--  ★ 逐箭旋转豁免（rotateToVelocity=false 的定义，如 TNT）：贴图恒正。
--    返回 nil 方向 = MoveEffect 跳过 SetEffectDirection，保持生成时的朝向；
--    生成方向取"贴图顶端朝屏幕上"= 世界 (0, up)，up 符号由 Physics.UpSign 现取
--    （up=-1 的世界传 {0,1,0} 会整张贴图倒置）。
    local upSign = 1
    if type(__MCF_SCOPE.Physics) == "table"
        and type(__MCF_SCOPE.Physics.UpSign) == "function" then
        local okU, u = MCF_Invoke(__MCF_SCOPE.Physics.UpSign)
        if okU and (tonumber(u) == 1 or tonumber(u) == -1) then upSign = tonumber(u) end
    end
    local function DefOf(rec)
        if __MCF_SCOPE.Defs ~= nil and type(__MCF_SCOPE.Defs.GetArrow) == "function" then
            return __MCF_SCOPE.Defs.GetArrow(rec and rec.arrow)
        end
        return nil
    end
    local function AimDirFor(rec, vx, vy)
        local def = DefOf(rec)
        if type(def) == "table" and def.rotateToVelocity == false then
            return nil, nil
        end
        return AimDir(vx, vy)
    end
    for i = 1, #ids do
        local id = ids[i]
        local rec = PJ.Get(id)
-- ★ 维度隔离：只画本机当前视图维度的射弹 —— 下界射出的箭不在主世界视图
-- 里生成特效，反之亦然（引擎特效只有一份实体，切维度后必须主动回收，
-- 否则同一支箭"主世界和下界各出现一份"）。切回来时走下面的常规路径重建。
        local viewDim = math.floor((Blocks ~= nil and Blocks.viewDim) or 0)
        if rec ~= nil and math.floor(tonumber(rec.dim) or 0) ~= viewDim then
            alive[id] = true
            local stale = DR.cache[id]
            if stale ~= nil then
                KillEffect(stale.fxId)
                DR.cache[id] = nil
                PJ.SetEffect(id, nil)
            end
        elseif rec ~= nil then
            alive[id] = true
            local entry = DR.cache[id]
            if entry == nil then
-- 首次见到：直接建在当前位置（朝向也要按同一套规则算，否则第一帧会歪）
                local dx, dy = AimDirFor(rec, rec.vx or 0, rec.vy or 0)
                local fxId
                if dx == nil then
                    fxId = SpawnEffect(ProjectileEffectFile(rec), rec.x, rec.y, 0, upSign)
                else
                    fxId = SpawnEffect(ProjectileEffectFile(rec), rec.x, rec.y, dx, dy)
                end
                if fxId ~= nil then
                    entry = { fxId = fxId, x = rec.x, y = rec.y, angle = 0 }
                    DR.cache[id] = entry
                    PJ.SetEffect(id, fxId)
                end
            else
-- 插值：显示帧比物理帧快，按 dt 向权威位置靠拢
                local tx, ty = rec.x, rec.y
-- 勾在玩家 / 射弹身上的鱼饵：贴到目标（本机实时，scripts/fishing_rod.lua）。
-- 勾玩家：共享 rec 停留在勾中点（resting），目标位置只在表现层跟随；
-- 勾射弹：共享 rec 已被 BobberStep 逐帧贴到目标，这里读实况保证
-- 目标刚消失的瞬间也不甩到旧点。
                if (rec.hookedPid ~= nil or rec.hookedProjId ~= nil)
                    and type(__MCF_SCOPE.Fishing) == "table"
                    and type(__MCF_SCOPE.Fishing.HookedBobberPos) == "function" then
                    local okG, gx, gy = MCF_Invoke(__MCF_SCOPE.Fishing.HookedBobberPos, rec)
                    if okG and gx ~= nil and gy ~= nil then tx, ty = gx, gy end
                end
                entry.x = entry.x + (tx - entry.x) * 0.35
                entry.y = entry.y + (ty - entry.y) * 0.35
                local dx, dy = AimDirFor(rec, rec.vx or 0, rec.vy or 0)
                local still = MoveEffect(entry.fxId, entry.x, entry.y, dx, dy)
                if not still then
-- 引擎把特效回收了（寿命到 / 被别的模组清掉）：重建一次
                    local fxId
                    if dx == nil then
                        fxId = SpawnEffect(ProjectileEffectFile(rec), entry.x, entry.y, 0, upSign)
                    else
                        fxId = SpawnEffect(ProjectileEffectFile(rec), entry.x, entry.y, dx, dy)
                    end
                    entry.fxId = fxId
                    if fxId ~= nil then PJ.SetEffect(id, fxId) end
                end
            end
        end
    end
-- 清理：箭没了但特效还在的（正常销毁路径会 Cancel，这里是兜底）
    for id, entry in pairs(DR.cache) do
        if not alive[id] then
            KillEffect(entry.fxId)
            DR.cache[id] = nil
        end
    end
--  本机预览：发射端在共同事件回环前先看到自己这一箭。
--  ★ 这是**纯表现**：不进 data、不参与碰撞与命中；事件一到 SY 就把这条预览
--    删掉，下面这张缓存跟着回收，换成真正的共同记录的绘制实体。
    local SY = __MCF_SCOPE.Sync
    if type(SY) == "table" and type(SY.PreviewList) == "function" then
        local order, map = SY.PreviewList()
        local aliveP = {}
        local pViewDim = math.floor((Blocks ~= nil and Blocks.viewDim) or 0)
        if type(order) == "table" then
            for i = 1, #order do
                local key = order[i]
                local p = (type(map) == "table") and map[key] or nil
                if type(p) == "table" and math.floor(tonumber(p.dim) or 0) == pViewDim then
                    aliveP[key] = true
                    local entry = DR.previewCache[key]
                    if entry == nil then
                        local dx, dy = AimDir(p.vx or 0, p.vy or 0)
                        local fxId = SpawnEffect(ProjectileEffectFile(p), p.x, p.y, dx, dy)
                        if fxId ~= nil then
                            DR.previewCache[key] = { fxId = fxId, x = p.x, y = p.y }
                        end
                    else
                        entry.x = entry.x + ((p.x or entry.x) - entry.x) * 0.5
                        entry.y = entry.y + ((p.y or entry.y) - entry.y) * 0.5
                        local dx, dy = AimDir(p.vx or 0, p.vy or 0)
                        if not MoveEffect(entry.fxId, entry.x, entry.y, dx, dy) then
                            entry.fxId = SpawnEffect(ProjectileEffectFile(p), entry.x, entry.y, dx, dy)
                        end
                    end
                end
            end
        end
        for key, entry in pairs(DR.previewCache) do
            if not aliveP[key] then
                KillEffect(entry.fxId)
                DR.previewCache[key] = nil
            end
        end
    end
--  顺带推进"插住的箭"的到期清理（08_stuck）
    if type(__MCF_SCOPE.Stuck) == "table"
        and type(__MCF_SCOPE.Stuck.Frame) == "function" then
        MCF_Invoke(__MCF_SCOPE.Stuck.Frame)
    end
end
--  全清
function DR.CancelAll()
    for _, entry in pairs(DR.cache) do
        if type(entry) == "table" then KillEffect(entry.fxId) end
    end
    DR.cache = {}
end
