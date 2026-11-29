-- 不死图腾：致命伤害的免死拦截、消耗与复活效果。
local __MCF_SCOPE = MCFModules.vitals -- 本机模块上下文
local SID = MCF_SID -- 装载期捕获的路径层，避免运行时被其它模组改写
local TOTEM_ITEM = "totem_of_undying" -- 触发免死的物品名
local TOTEM_FX_FILE = SID.Join("effects/fx_totem.lua") -- 复活粒子文件
local FRAME_LIMIT = 16000000 -- 共同帧号上限（与其它 vitals 字段一致）
local function Num(value, fallback) -- 数字兜底，非法值返回 fallback
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    return n
end
local function UntilFrame(frame, seconds) -- 秒 -> 到期共同帧号（0 = 不生效）
    local span = math.max(0, Num(seconds, 0))
    if span <= 0 then return 0 end
    return frame + math.floor(span * __MCF_SCOPE.FPS + 0.5)
end
local function TotemConfig() -- 图腾配置（settings.totem，已被 ApplySettings 夹紧）
    local s = __MCF_SCOPE.V.settings
    local cfg = type(s) == "table" and s.totem or nil
    if type(cfg) ~= "table" then return nil end
    return cfg
end
local function LocateBody(pid) -- 人物位置：先本机实体，再共同记录
    local P = __MCF_SCOPE.P
    if type(P) == "table" and type(P.CombatFx) == "table"
        and type(P.CombatFx.Locate) == "function" then
        local ok, x, y, face, up = MCF_Invoke(P.CombatFx.Locate, pid)
        if ok and x ~= nil and y ~= nil then return x, y, face, up end
    end
    local rec = nil
    if type(P) == "table" and type(P.RawRecord) == "function" then
        local okRec, got = MCF_Invoke(P.RawRecord, pid)
        if okRec then rec = got end
    end
    if type(rec) == "table" then
        local x, y = tonumber(rec.x), tonumber(rec.y)
        if x ~= nil and y ~= nil then return x, y, 1, 1 end
    end
    return nil
end
local function SpawnTotemFx(pid) -- 胸口生成一次复活粒子（各端各生成一份）
    local x, y, _, up = LocateBody(pid)
    if x == nil or y == nil then return false end
    up = (tonumber(up) == -1) and -1 or 1
    local px, py = x, y + up * 128 * 1.1
    if type(SpawnEffectEx) == "function" then
        local ok, id = MCF_Invoke(SpawnEffectEx, TOTEM_FX_FILE,
            { x = px, y = py, z = 0 }, { x = 0, y = up, z = 0 })
        if ok and id ~= nil then return true end
    end
    if type(SpawnEffect) == "function" then
        local ok2 = MCF_Invoke(SpawnEffect, TOTEM_FX_FILE, { x = px, y = py, z = 0 })
        if ok2 then return true end
    end
    return false
end
local function PlayTotemSound(pid, frame) -- 复活音效（配置为 "NULL" 时各端静默）
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.SoundEvents) ~= "table"
        or type(P.SoundEvents.Fx) ~= "function" then return false end
    local ok = MCF_Invoke(P.SoundEvents.Fx, "totem", pid, nil, frame)
    return ok == true
end
local function IsLocalClient(pid) -- 这个人物是不是本机客户端操控的
    local target = math.floor(Num(pid, 0))
    if target <= 0 then return false end
    local client = __MCF_SCOPE.LocalClientIndex
    if type(client) == "function" then
        return math.floor(target / 10000) == client()
    end
    if type(GetLocalClientIndex) == "function" then
        local ok, idx = MCF_Invoke(GetLocalClientIndex)
        if ok and tonumber(idx) ~= nil then
            return math.floor(target / 10000) == math.floor(tonumber(idx))
        end
    end
    return false
end
-- 触发动画：世界动画各端各播一份，屏幕动画只给触发者本人
-- ★ 坐标必须取自**共同记录**（rec.x / rec.y），不能用本机实体位置：
--   世界动画的记录写进 data，各端写进去的坐标必须逐字相同，否则数据分叉。
--   本机实体位置随插值/物理有亚帧差异，只能用于纯本机表现（粒子 / 音效）。
local function SharedBodyPos(pid) -- 只读共同记录的位置
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.RawRecord) ~= "function" then return nil end
    local okRec, rec = MCF_Invoke(P.RawRecord, pid)
    if not okRec or type(rec) ~= "table" then return nil end
    local x, y = tonumber(rec.x), tonumber(rec.y)
    if x == nil or y == nil then return nil end
    return x, y
end
local function PlayTotemAnim(pid) -- 触发动画
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.TotemAnim) ~= "table" then return false end
    local A = P.TotemAnim
    if type(A.PlayWorld) ~= "function" then return false end
    local x, y = SharedBodyPos(pid)
    if x == nil or y == nil then return false end
    MCF_Invoke(A.PlayWorld, pid, x, y)
    if IsLocalClient(pid) and type(A.PlayScreen) == "function" then
        MCF_Invoke(A.PlayScreen, pid, x, y)
    end
    return true
end
-- 清空该玩家的全部 BUFF：本机实体 + 远端 ghost 各清一次
-- （ghost 的着火 / 迅捷是它自己那台机器挂的，不在本机实体上）
local function ClearAllBuffs(pid)
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.Buffs) ~= "table" then return 0 end
    local ClearFn = P.Buffs.Clear
    if type(ClearFn) ~= "function" then return 0 end
    local n = 0
    local targets = {}
    if type(P.ActorOf) == "function" then
        local okA, actor = MCF_Invoke(P.ActorOf, pid)
        if okA and type(actor) == "table" then targets[#targets + 1] = actor end
    end
    if type(P.Remote) == "table" and type(P.Remote.ghosts) == "table" then
        local g = P.Remote.ghosts[tonumber(pid)]
        if type(g) == "table" and type(g.actor) == "table" then
            targets[#targets + 1] = g.actor
        end
    end
    for i = 1, #targets do
        local okC, cleared = MCF_Invoke(ClearFn, targets[i])
        if okC then n = n + math.floor(tonumber(cleared) or 0) end
    end
    return n
end
local function ApplyTotemEffects(v, cfg, frame) -- 写短时吸收 / 再生 / 抗性 / 抗火
    local s = __MCF_SCOPE.V.settings
    local absorbLevel = math.floor(Num(cfg.absorbLevel, 0))
    if absorbLevel < 0 then absorbLevel = 0 end
    if absorbLevel > Num(s.absorbMaxLevel, 8) then absorbLevel = math.floor(Num(s.absorbMaxLevel, 8)) end
    local perLevel = math.max(1, math.floor(Num(s.absorbPerLevel, 4)))
    v.absorbMax = math.floor(absorbLevel * perLevel)
    v.absorbHp = v.absorbMax
    v.absorbUntil = UntilFrame(frame, cfg.absorbSeconds)
    v.regenLevel = math.max(0, math.min(4, math.floor(Num(cfg.regenLevel, 0))))
    v.regenUntil = UntilFrame(frame, cfg.regenSeconds)
    v.regenCarry = 0
    v.resistLevel = math.max(0, math.min(4, math.floor(Num(cfg.resistLevel, 0))))
    v.resistUntil = UntilFrame(frame, cfg.resistSeconds)
    v.fireResistUntil = UntilFrame(frame, cfg.fireResistSeconds)
    v.totemUntil = UntilFrame(frame, cfg.durationSeconds)
end
-- 致命伤害拦截：每次致命命中独立结算——消耗 1 个图腾 = 免死，没有图腾 = 继续死亡。
-- 返回 "granted" = 已触发并免死；"empty" = 条件不满足，调用方继续原死亡流程。
-- 只在共同上下文执行：死亡入口全部在 N.SharedCall 内，各端同帧同结果。
function __MCF_SCOPE.V.TryTotem(rec, v, frame)
    if type(rec) ~= "table" or type(v) ~= "table" then return "empty" end
    if type(MCFNet) ~= "table" or MCFNet.shared ~= true then return "empty" end
    local cfg = TotemConfig()
    if cfg == nil or cfg.enabled == false then return "empty" end
    local frameNum = math.floor(Num(frame, 0))
    if frameNum <= 0 then return "empty" end
    local pid = tonumber(rec.id)
    if pid == nil or pid <= 0 then return "empty" end
    local P = __MCF_SCOPE.P
    if type(P) ~= "table" or type(P.ConsumeItem) ~= "function" then return "empty" end
-- 消耗顺序由 ConsumeItem 固定：副手 -> 快捷栏 -> 背包主体
    local okC, consumed = MCF_Invoke(P.ConsumeItem, pid, TOTEM_ITEM, 1)
    if not okC or math.floor(Num(consumed, 0)) < 1 then return "empty" end
-- 回血：生命上限 × hpRatio + heal，至少 1 点、不超过上限
    local s = __MCF_SCOPE.V.settings
    local hpMax = math.max(1, math.floor(Num(v.hpMax, Num(s.healthMax, 20))))
    local ratio = math.max(0, math.min(1, Num(cfg.hpRatio, 0)))
    local heal = math.max(0, math.floor(Num(cfg.heal, 1)))
    local hp = math.floor(hpMax * ratio + 0.5) + heal
    if hp < 1 then hp = 1 end
    if hp > hpMax then hp = hpMax end
    v.hp = hp
    v.dead = false
-- 先清空全部 BUFF（金苹果体系 + 本地注册表），再按配置上新的短时效果
    v.absorbHp = 0
    v.absorbMax = 0
    v.absorbUntil = 0
    v.regenLevel = 0
    v.regenUntil = 0
    v.regenCarry = 0
    v.resistLevel = 0
    v.resistUntil = 0
    v.fireResistUntil = 0
    ClearAllBuffs(pid)
    ApplyTotemEffects(v, cfg, frameNum)
-- 同帧第二次及以后触发只去重世界动画（它的记录写进 data，各端只该有一条）；
-- 音效 / 粒子照常各播一份，免死与消耗本身每次独立结算
    local animDup = (tonumber(v.totemFrame) or -1) == frameNum
    v.totemFrame = frameNum
    v.totemSeq = math.floor(Num(v.totemSeq, 0)) + 1
    if v.totemUntil > FRAME_LIMIT then v.totemUntil = FRAME_LIMIT end
    rec.vitals = v
-- 先做表现再置死：音效定位依赖人物仍有坐标
    PlayTotemSound(pid, frameNum)
    if animDup ~= true then PlayTotemAnim(pid) end
    SpawnTotemFx(pid)
    return "granted"
end
