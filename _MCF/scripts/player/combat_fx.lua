-- player/combat_fx.lua —— 战斗特效与攻击音效
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local F = {}
P.CombatFx = F
local sid = MCF_SID
local EFFECT = {
    light = sid.Join("effects/fx_spark.lua"),   -- 轻击：星形火花
    heavy = sid.Join("effects/fx_heavy.lua"),   -- 重击 / 斧：X 形冲击
    crit  = sid.Join("effects/fx_spell.lua"),   -- 暴击：十字爆闪
    sweep = sid.Join("effects/fx_sweep.lua"),   -- 横扫之刃：弧形斩击
    spear_thrust = sid.Join("effects/fx_spear_thrust.lua"), -- 长矛戳刺：水平前伸
    hurt  = sid.Join("effects/fx_hurt.lua"),    -- 受伤：红色伤害块
-- 重锤下落重击命中：视觉沿用暴击爆闪，音效换成三段击中音（config/sound.lua 的 C.Mace）
    mace_ground      = sid.Join("effects/fx_spell.lua"),
    mace_ground_heavy = sid.Join("effects/fx_spell.lua"),
    mace_air         = sid.Join("effects/fx_spell.lua"),
}
-- 网络包里的种类编号（比字符串短，降低 128 字节事件上限的压力）
local KIND_CODE = { light = 1, heavy = 2, crit = 3, sweep = 4, spear_thrust = 5, crit_sweep = 6,
    mace_ground = 7, mace_ground_heavy = 8, mace_air = 9 }
local CODE_KIND = { [1] = "light", [2] = "heavy", [3] = "crit", [4] = "sweep", [5] = "spear_thrust", [6] = "crit_sweep",
    [7] = "mace_ground", [8] = "mace_ground_heavy", [9] = "mace_air" }
-- 音效事件 kind：_MCF/config/sound.lua 的 C.Player 里对应配置项
local SOUND_KIND = {
    light = "attack_light",
    heavy = "attack_heavy",
    crit  = "attack_crit",
    sweep = "attack_sweep",
-- 空中同刀暴击 + 横扫：只播一声暴击音效，粒子同时出爆闪与弧
    crit_sweep = "attack_crit",
-- 重锤三段击中：事件名直接进 HandleOneShot 的 mace_ 前缀分支（scripts/sound.lua 的 PlayMace）
    mace_ground = "mace_ground",
    mace_ground_heavy = "mace_ground_heavy",
    mace_air = "mace_air",
}
local lastSeq = {}    -- 每个攻击者最近一次特效序号（接收端去重）
local lastFrame = {}  -- 每个攻击者最近一次特效帧（回放 / 重开时重置去重）
local function Num(value)
    local n = tonumber(value)
    if n == nil or n ~= n then return nil end
    return n
end
local function LocalClient()
    if type(GetLocalClientIndex) == "function" then
        return Num(GetLocalClientIndex()) or 0
    end
    return 0
end
-- playerId = clientIndex * 10000 + actorId（MCF 的稳定键约定）
local function IsLocalPid(pid)
    return math.floor(pid / 10000) == LocalClient()
end
-- 定位：本机实体优先，其次是远端 ghost 的插值目标点，最后是共同记录
function F.Locate(pid)
    pid = Num(pid)
    if pid == nil then return nil end
    local actor = nil
    if type(P.ActorOf) == "function" then actor = P.ActorOf(pid) end
    if type(actor) == "table" and Num(actor.x) ~= nil and Num(actor.y) ~= nil then
        local face = Num(actor.facing) or 1
        return Num(actor.x), Num(actor.y), (face < 0) and -1 or 1, Num(actor.upSign) or 1, actor
    end
    local ghost = nil
    if P.Remote ~= nil and type(P.Remote.ghosts) == "table" then
        ghost = P.Remote.ghosts[pid]
    end
    local rec = nil
    if type(P.Record) == "function" then rec = P.Record(pid) end
    local x = ghost and Num(ghost.tx) or nil
    local y = ghost and Num(ghost.ty) or nil
    if x == nil and type(rec) == "table" then x = Num(rec.x) end
    if y == nil and type(rec) == "table" then y = Num(rec.y) end
    if x == nil or y == nil then return nil end
    local face, up = 1, 1
    local body = ghost and ghost.actor or nil
    if type(body) == "table" then
        face = (Num(body.facing) or 1) < 0 and -1 or 1
        up = Num(body.upSign) or 1
    end
    return x, y, face, up, body or rec
end
local function UnitOf(pid, actor)
    if type(actor) == "table" and Num(actor.unit) ~= nil then return Num(actor.unit) end
    local body = nil
    if type(P.ActorOf) == "function" then body = P.ActorOf(pid) end
    if type(body) == "table" and Num(body.unit) ~= nil then return Num(body.unit) end
    return 128
end
-- 组合特效：一个 kind 同时生成多份粒子（crit_sweep = 暴击爆闪 + 横扫弧）
local COMPOSITE = {
    crit_sweep = { "crit", "sweep" },
}
-- 生成特效（带方向；不支持 SpawnEffectEx 时退回无方向版本）
local Spawn
Spawn = function(kind, x, y, dirX, dirY)
    local parts = COMPOSITE[kind]
    if parts ~= nil then
        local lastId = 0
        for i = 1, #parts do
            local id = Spawn(parts[i], x, y, dirX, dirY)
            if id ~= 0 then lastId = id end
        end
        return lastId
    end
    local file = EFFECT[kind]
    if file == nil then return 0 end
    if type(SpawnEffectEx) == "function" then
        local ok, id = MCF_Invoke(SpawnEffectEx, file,
            { x = x, y = y, z = 0 },
            { x = dirX or 0, y = dirY or 1, z = 0 })
        if ok and id ~= nil and id ~= 0 then return id end
    end
    if type(SpawnEffect) == "function" then
        local ok, id = MCF_Invoke(SpawnEffect, file, { x = x, y = y, z = 0 })
        if ok and id ~= nil and id ~= 0 then return id end
    end
    return 0
end
-- 音效从脚底坐标发，_MCF 音效模块会自己抬到胸口（ChestHeight），不会叠两层
-- 长矛戳刺的音效由 09_spear 发 spear_hit / spear_attack（按材质选音色），这里不再叠通用攻击音
local function PlaySound(kind, pid, footX, footY, frame)
    if kind == "spear_thrust" then return false end
    local sk = SOUND_KIND[kind] or "attack"
    if P.SoundEvents ~= nil and type(P.SoundEvents.Fx) == "function" then
        MCF_Invoke(P.SoundEvents.Fx, sk, pid, { x = footX, y = footY }, frame)
    end
end
-- 为什么需要偏移：人物的 x/y 是「脚底中心」，直接把粒子放在脚底会贴着
-- 地面 / 贴着身体（看起来像粘在手上）。这里先抬到手臂高度，再沿鼠标方向
-- 前伸一段，粒子才会落在"挥出去的位置"。
-- 想微调只改这几个数即可：
-- handLift 脚底 -> 手臂/胸口的高度
-- reach 沿鼠标方向前伸的距离（近战距离 3 格，1.15 大概在身前半步）
-- sweepReach 横扫弧的前伸距离（比普通攻击略近，弧是横着扫的）
-- thrustReach 长矛戳刺的前伸距离（比普通攻击远，枪尖刺出去的位置）
-- targetLift 命中目标时，目标脚底 -> 胸口的高度（命中特效落在这里）
-- hurtLift 受伤粒子相对受伤者脚底的高度
local OFFSET = {
    handLift = 1.00,
    reach = 1.15,
    sweepReach = 1.05,
    thrustReach = 1.55,
    targetLift = 0.85,
    hurtLift = 1.30,
}
-- 允许外部模组 / 调试时覆盖偏移，不用改源码
F.Offset = OFFSET
-- 配置覆盖：config/vitals.lua 里可以写
-- VT.fxOffset = { handLift = 1.0, reach = 1.4, sweepReach = 1.2,
-- targetLift = 0.85, hurtLift = 1.30 }
-- 只覆盖写了的项，其余保持上面的默认值。
do
    local settings = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        settings = MCFActors.Settings.Vitals
    end
    local override = type(settings) == "table" and settings.fxOffset or nil
    if type(override) == "table" then
        local key, value
        for key, value in pairs(override) do
            local n = tonumber(value)
            if OFFSET[key] ~= nil and n ~= nil and n == n then
                OFFSET[key] = n
            end
        end
    end
end
local function FxPoint(x, y, aimX, aimY, up, unit, kind, target)
    -- 起点抬到手臂高度；up 是"世界 +y 在屏幕上的方向"，所以乘 up
    local handX, handY = x, y + up * unit * (tonumber(OFFSET.handLift) or 1.00)
    if type(target) == "table" and Num(target.x) ~= nil and Num(target.y) ~= nil then
        -- 命中点：目标胸口（朝向仍按鼠标方向转）
        return Num(target.x), Num(target.y) + up * unit * (tonumber(OFFSET.targetLift) or 0.85),
            aimX, aimY
    end
    local reach = tonumber(OFFSET.reach) or 1.15
    if kind == "sweep" or kind == "crit_sweep" then
        reach = tonumber(OFFSET.sweepReach) or 1.05
    elseif kind == "spear_thrust" then
        reach = tonumber(OFFSET.thrustReach) or 1.55
    end
    -- 沿鼠标方向前伸：水平分量进 x，竖直分量进 y（所以斜上挥会斜着出去）
    return handX + aimX * unit * reach,
        handY + aimY * unit * reach,
        aimX, aimY
end
-- 人物的 facing 只有 ±1，只能表达左右；鼠标可以斜上/斜下挥，粒子必须
-- 跟着鼠标走。这里算出「脚底 -> 鼠标世界坐标」的单位向量。
-- 拿不到鼠标（远端人物 / 无鼠标环境）时退回 facing 的水平方向。
local function FallbackAim(face)
    return (face < 0) and -1 or 1, 0
end
function F.Aim(actor)
    if type(actor) ~= "table" then return nil end
    local ax, ay = Num(actor.x), Num(actor.y)
    if ax == nil or ay == nil then return nil end
    local face = (Num(actor.facing) or 1) < 0 and -1 or 1
    local mx, my = nil, nil
    if type(MCFActors) == "table" and type(MCFActors.MouseWorldRaw) == "function" then
        local ok, wx, wy = pcall(MCFActors.MouseWorldRaw)
        if ok then mx, my = Num(wx), Num(wy) end
    end
    if mx == nil or my == nil then
        local fx, fy = FallbackAim(face)
        return fx, fy, face
    end
    local dx, dy = mx - ax, my - ay
    local len = math.sqrt(dx * dx + dy * dy)
    -- 鼠标正好压在脚底（或坐标异常）：退回朝向，避免零向量
    if len < 1e-3 then
        local fx, fy = FallbackAim(face)
        return fx, fy, face
    end
    return dx / len, dy / len, face
end
-- 出刀端：播本地特效 + 本地音效 + 广播给其它客户端
-- soundKind（可选）：音效种类覆盖 —— 视觉仍按 kind 出粒子，声音改用这个 kind。
-- 用于重锤：命中特效保持轻击/重击/暴击的原样粒子，声音换成三段击中音
-- （mace_ground / mace_ground_heavy / mace_air，config/sound.lua 的 C.Mace）。
function F.Attack(actor, kind, frame, target, soundKind)
    if type(actor) ~= "table" then return false end
    local x, y = Num(actor.x), Num(actor.y)
    if x == nil or y == nil then return false end
    local unit = UnitOf(nil, actor)
    local up = Num(actor.upSign) or 1
    local pid = Num(actor.playerId) or Num(actor.id)
-- 方向：本机出刀时用鼠标方向；F.Aim 内部已经处理了拿不到鼠标的情况
    local aimX, aimY, face = F.Aim(actor)
    if aimX == nil then
        aimX, aimY = FallbackAim((Num(actor.facing) or 1) < 0 and -1 or 1)
    end
-- 长矛戳刺只走水平前方，不跟鼠标斜着抬/压
    if kind == "spear_thrust" then
        aimX = ((face or 1) < 0) and -1 or 1
        aimY = 0
    end
    local fx, fy, dirX, dirY = FxPoint(x, y, aimX, aimY, up, unit, kind, target)
    Spawn(kind, fx, fy, dirX, dirY)
    if pid ~= nil then PlaySound(soundKind or kind, pid, x, y, frame) end
    F.Send(actor, kind, frame, target, dirX, dirY, face, soundKind)
    return true
end
-- 广播：出刀端发，其它客户端按序号去重复刻
local function DirToInt(v)
    local n = Num(v) or 0
    local i = math.floor(n * 1000 + (n >= 0 and 0.5 or -0.5))
    if i > 1000 then i = 1000 elseif i < -1000 then i = -1000 end
    return i
end
function F.Send(actor, kind, frame, target, dirX, dirY, face, soundKind)
    if type(SendScriptEvent) ~= "function" then return false end
    local pid = Num(actor and actor.playerId) or Num(actor and actor.id)
    if pid == nil or not IsLocalPid(pid) then return false end
    local code = KIND_CODE[kind]
    if code == nil then return false end
-- 音效覆盖种类编号：0 = 无覆盖（按 kind 的默认音效），与 KIND_CODE 同一张码表
    local soundCode = 0
    if type(soundKind) == "string" then
        soundCode = KIND_CODE[soundKind] or 0
    end
    if face == nil then
        face = (Num(actor and actor.facing) or 1) < 0 and -1 or 1
    end
    if dirX == nil or dirY == nil then
        dirX, dirY = FallbackAim(face)
    end
-- 长矛戳刺的方向固定为水平朝向，各端复刻时沿用同一口径
    if kind == "spear_thrust" then
        dirX = (face < 0) and -1 or 1
        dirY = 0
    end
    local seq = (lastSeq[pid] or 0) + 1
    lastSeq[pid] = seq
    local targetPid = 0
    if type(target) == "table" then targetPid = Num(target.pid) or 0 end
    local packet = table.concat({
        tostring(pid), tostring(seq), tostring(code),
        tostring(DirToInt(dirX)), tostring(DirToInt(dirY)),
        tostring(face), tostring(targetPid),
        tostring(math.floor(Num(frame) or 0)),
        tostring(soundCode),
    }, "|")
    if #packet > 120 then return false end
    lastFrame[pid] = math.floor(Num(frame) or 0)
    SendScriptEvent("MCF_PlayerCombatFx", string.format("%q", packet), MCF_Target("_mcf_players"), true)
    return true
end
-- 接收端（SendScriptEvent 的全局入口，所有客户端都会执行）
-- 包格式三段兼容：9 段（带音效覆盖码）/ 8 段 / 旧 6 段（没有方向）。
function MCF_PlayerCombatFx(params)
    if type(params) ~= "string" then return false end
    local ps, ss, cs, dxs, dys, fs, ts, frs, sks =
        params:match("^(%d+)|(%d+)|(%d+)|([%-]?%d+)|([%-]?%d+)|([%-]?%d+)|(%d+)|(%d+)|(%d+)$")
    if ps == nil then
        local ops, oss, ocs, dxs2, dys2, ofs, ots, ofrs =
            params:match("^(%d+)|(%d+)|(%d+)|([%-]?%d+)|([%-]?%d+)|([%-]?%d+)|(%d+)|(%d+)$")
        if ops == nil then
            -- 兼容旧 6 段包（没有方向）：按人物朝向复刻
            local o6s, o6s2, o6c, o6f, o6t, o6fr =
                params:match("^(%d+)|(%d+)|(%d+)|([%-]?%d+)|(%d+)|(%d+)$")
            if o6s == nil then return false end
            ops, oss, ocs, dxs2, dys2, ofs, ots, ofrs =
                o6s, o6s2, o6c, nil, nil, o6f, o6t, o6fr
        end
        ps, ss, cs, dxs, dys, fs, ts, frs = ops, oss, ocs, dxs2, dys2, ofs, ots, ofrs
    end
    local pid, seq, code = Num(ps), Num(ss), Num(cs)
    if pid == nil or seq == nil or code == nil then return false end
    local kind = CODE_KIND[code]
    if kind == nil then return false end
-- 音效覆盖码（第 9 段；旧包没有 = 0）：> 0 时声音改用该种类（视觉仍按 kind）
    local soundKind = nil
    local soundCode = Num(sks) or 0
    if soundCode > 0 then soundKind = CODE_KIND[soundCode] end
    -- 出刀端本地已经播过，不再重播
    if IsLocalPid(pid) then return true end
    local frame = Num(frs) or 0
    -- 回放 / 新一局帧号倒退：清掉旧序号，避免新特效被旧序号挡住
    if lastFrame[pid] ~= nil and frame < lastFrame[pid] then lastSeq[pid] = 0 end
    if lastSeq[pid] ~= nil and seq <= lastSeq[pid] then return true end
    lastSeq[pid] = seq
    lastFrame[pid] = frame
    local x, y, face, up = F.Locate(pid)
    if x == nil then return false end
    local packetFace = Num(fs)
    if packetFace ~= nil and packetFace ~= 0 then face = packetFace < 0 and -1 or 1 end
-- 方向优先用包里的（出刀端的鼠标方向），缺失时退回人物朝向
    local aimX, aimY = nil, nil
    local dx, dy = Num(dxs), Num(dys)
    if dx ~= nil and dy ~= nil then
        dx, dy = dx / 1000, dy / 1000
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 1e-3 then aimX, aimY = dx / len, dy / len end
    end
    if aimX == nil then aimX, aimY = FallbackAim(face) end
-- 长矛戳刺只取水平方向，接收端与出刀端口径一致
    if kind == "spear_thrust" then
        aimX = (face < 0) and -1 or 1
        aimY = 0
    end
    local targetPid = Num(ts) or 0
    local target = nil
    if targetPid > 0 then
        local tx, ty = F.Locate(targetPid)
        if tx ~= nil then target = { pid = targetPid, x = tx, y = ty } end
    end
    local unit = UnitOf(pid)
    local fx, fy, dirX, dirY = FxPoint(x, y, aimX, aimY, up, unit, kind, target)
    Spawn(kind, fx, fy, dirX, dirY)
    PlaySound(soundKind or kind, pid, x, y, frame)
    return true
end
-- 受伤粒子：命中结算在每台客户端都执行（共同事件），所以这里不广播。
-- ★ 在共同事件里读引擎**本地**随机是合规的：结果只落本机粒子位置，
--   不写 data、不广播、不进任何共享判定（同步规则 §5 表现层口径）。
-- 兜底：两个 Local API 都缺失时（仅加载早期 / 单测）返回确定性中值 ——
-- 项目规则不允许手写伪随机序列/哈希获取随机数，随机值必须来自 API 文档内的随机函数。
local function Rand(lo, hi)
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = pcall(GetRandomFloatLocal, lo, hi)
        if ok and type(v) == "number" and v == v then return v end
    end
    if type(GetRandomIntegerLocal) == "function" then
        local ok, v = pcall(GetRandomIntegerLocal,
            math.floor(lo * 1000), math.ceil(hi * 1000))
        if ok and type(v) == "number" then return v / 1000 end
    end
    return lo + (hi - lo) * 0.5
end
-- 受伤泛红时长（秒）：config/vitals.lua 的 hurtFlashSeconds，缺省 0.25
local function HurtFlashSeconds()
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.Vitals
    end
    local n = tonumber(cfg and cfg.hurtFlashSeconds)
    if n == nil or n ~= n or n <= 0 then return 0.25 end
    return n
end
-- 当前时间（秒）：与 ApplyPose 收到的 nowSec 同源，取不到时按物理帧换算
local function NowSeconds()
    if type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        local now = tonumber(MCFActors.State.nowSec)
        if now ~= nil and now == now then return now end
    end
    local frame = tonumber(data and data.mcfFrame) or 0
    return frame / 25
end
-- 受伤泛红：把受伤者身上（或远端 ghost 上）的人物实体切到泛色贴图
function F.Flash(pid, amount)
    pid = Num(pid)
    if pid == nil then return false end
    local seconds = HurtFlashSeconds()
    local now = NowSeconds()
    local hit = 0
    local actor = nil
    if type(P.ActorOf) == "function" then actor = P.ActorOf(pid) end
-- ★ MCF_Invoke 的第一个返回值是 pcall 成功标志，函数返回值在第二个
    if type(actor) == "table" and type(actor.FlashHurt) == "function" then
        local okA, flashedA = MCF_Invoke(actor.FlashHurt, actor, now, seconds)
        if okA and flashedA == true then hit = hit + 1 end
    end
    local ghost = (P.Remote ~= nil and type(P.Remote.ghosts) == "table")
        and P.Remote.ghosts[pid] or nil
    local body = ghost and ghost.actor or nil
    if type(body) == "table" and body ~= actor and type(body.FlashHurt) == "function" then
        local okB, flashedB = MCF_Invoke(body.FlashHurt, body, now, seconds)
        if okB and flashedB == true then hit = hit + 1 end
    end
    return hit > 0
end
-- 受伤表现：红色伤害粒子 + 全身泛红
function F.Hurt(pid, frame, amount)
    local x, y, _, up = F.Locate(pid)
    if x == nil then return false end
    -- 泛红先设：粒子生成失败也照样闪红
    F.Flash(pid, amount)
    local unit = UnitOf(pid)
    -- 受伤粒子（心形）放在胸口偏上，别压在腿上
    local lift = (tonumber(OFFSET.hurtLift) or 1.30)
    local n = math.floor((Num(amount) or 1) + 0.5)
    if n < 1 then n = 1 end
    if n > 20 then n = 20 end
    for i = 1, n do
        -- 每颗心在胸口附近随机散开：水平 ±0.32 格、垂直 0.05~0.55 格
        local ox = Rand(-0.32, 0.32) * unit
        local oy = Rand(0.05, 0.55) * unit
        Spawn("hurt", x + ox, y + up * (lift * unit + oy), 0, 1)
    end
    return true
end
-- 调试 / 状态查询（根脚本 MCF_CallScript 可选）
function F.Status()
    local n = 0
    for _ in pairs(lastSeq) do n = n + 1 end
	return { effects = 9, tracked = n, localClient = LocalClient() }
end
