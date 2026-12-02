-- rig/rig.lua —— 特效后端（生成 / 移动 / 转向 / 续命）
MCFActors = MCFActors or {}
MCFActors.Rig = {}
local Rig = MCFActors.Rig
-- 特效寿命（秒）：部件是长驻的，靠 KeepAlive 定期续命，否则会中途消失
local DEFAULT = {
    LIFESPAN = 3600.0,  -- 默认寿命（目前由各特效文件的 lifeSpan 决定）
    RENEW_EVERY = 60.0,  -- 每隔多少秒续一次命
    RENEW_ADD = 300.0,  -- 每次续多少秒
}
function Rig.ApplySettings(t)
    t = t or {}
    local function num(k)
        local v = tonumber(t[k])
        if v == nil or v <= 0 then return DEFAULT[k] end
        return v
    end
    Rig.RENEW_EVERY = num("RENEW_EVERY")
    Rig.RENEW_ADD = num("RENEW_ADD")
    Rig.LIFESPAN = num("LIFESPAN")
    return Rig
end
Rig.RENEW_EVERY = DEFAULT.RENEW_EVERY
Rig.RENEW_ADD = DEFAULT.RENEW_ADD
Rig.LIFESPAN = DEFAULT.LIFESPAN
-- 方向数学
-- 角度（度，逆时针为正）-> 旋转后的"贴图上方向"单位向量（局部坐标，y 向上）
-- 0 度 = (0,1) 朝上（贴图不旋转）
function Rig.UpVector(deg)
    local a = math.rad(deg or 0)
    return -math.sin(a), math.cos(a)
end
-- 旧接口：0 度朝下、顺时针为正的角度 -> 方向向量。保留给外部脚本。
function Rig.DirFromAngle(deg)
    local rad = math.rad(deg or 0)
    return -math.sin(rad), -math.cos(rad)
end
-- 贴图上方向（世界坐标）-> 传给引擎的 dir
-- 引擎的语义就是"贴图顶端朝 dir"，所以原样传。
function Rig.Orient(ux, uy)
    return ux, uy
end
-- 两个方向是否几乎一致（省掉每帧多余的 SetEffectDirection 调用）
local function SameDir(ax, ay, bx, by)
    return math.abs(ax - bx) < 1e-4 and math.abs(ay - by) < 1e-4
end
-- 单个特效的控制
function Rig.Spawn(effectFile, x, y, ux, uy, z)
    if type(SpawnEffectEx) ~= "function" then return nil end
    if effectFile == nil then return nil end
    local dx, dy = Rig.Orient(ux, uy)
    local ok, id = MCF_Invoke(SpawnEffectEx, effectFile,
        { x = x, y = y, z = z or 0 },
        { x = dx, y = dy, z = 0 })
-- 叠层特效留痕：只在显式打开 MCF_RIG_DEBUG 时记录 glint 的 spawn 返回值和 id。
-- 每次重建特效都会打一行，正常游玩会刷满日志，默认关闭。
    if MCF_RIG_DEBUG == true and type(Log) == "function" and type(effectFile) == "string"
        and string.find(effectFile, "glint", 1, true) ~= nil then
        Log("[MCF.Rig] spawn " .. effectFile .. " ok=" .. tostring(ok)
            .. " id=" .. tostring(id))
    end
    if not ok then return nil end
-- 引擎返回 0 表示没生成成功
    if type(id) ~= "number" or id == 0 then return nil end
    return id
end
-- 移动 + 转向 + 层深；返回 false = 特效已失效，调用方应该重建
function Rig.Follow(id, x, y, ux, uy, z)
    if type(SetEffectPosition) ~= "function" then return false end
    local ok, alive = MCF_Invoke(SetEffectPosition, id, { x = x, y = y, z = z or 0 })
    if not ok or alive == false then
        if type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, id) end
        return false
    end
    if type(SetEffectDirection) == "function" then
        local dx, dy = Rig.Orient(ux, uy)
-- 每帧重设方向：引擎内部可能重建粒子并把方向还原成初始值
        MCF_Invoke(SetEffectDirection, id, { x = dx, y = dy, z = 0 })
    end
    return true
end
-- 取消一个特效
function Rig.Cancel(id)
    if id == nil then return end
    if type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, id) end
end
-- 续命：bornSec 是上次续命时刻
function Rig.KeepAlive(id, bornSec, nowSec)
    if id == nil or bornSec == nil or nowSec == nil then return bornSec end
    local every = tonumber(Rig.RENEW_EVERY) or DEFAULT.RENEW_EVERY
    if every <= 0 then every = DEFAULT.RENEW_EVERY end
    if nowSec - bornSec < every then return bornSec end
    if type(AddToEffectLifeSpan) == "function" then
        MCF_Invoke(AddToEffectLifeSpan, id, tonumber(Rig.RENEW_ADD) or DEFAULT.RENEW_ADD)
    end
    return nowSec
end
