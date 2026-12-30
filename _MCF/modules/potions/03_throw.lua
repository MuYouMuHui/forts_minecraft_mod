-- potions/03_throw.lua —— 喷溅药水的投掷与落点结算
-- 复用 scripts/ranged 的射弹系统：注册 splash_potion_shot 箭矢。
-- 落点结算只由权威端（投掷者所在客户端）广播一次共同事件，
-- 各端在同一帧用同一份 data 重算范围，效果写入走 02_drink 的 GrantEffects。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local Cfg = __MCF_SCOPE.Config
local FPS = 25
-- MCFPlayers / MCFNet 装载期可能还没赋值，一律运行期现查
local function P()
    if type(MCFPlayers) == "table" then return MCFPlayers end
    return nil
end
local function V()
    local players = P()
    if players ~= nil and type(players.Vitals) == "table" then return players.Vitals end
    return nil
end
local function N()
    if type(MCFNet) == "table" then return MCFNet end
    return nil
end
local function Num(value, fallback, lo, hi)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
-- 射弹系统在 scripts/ranged.lua 装载，本模块更早，所以运行期现查
local function Ranged()
    if type(MCFModules) ~= "table" then return nil, nil end
    local R = MCFModules.ranged
    if type(R) ~= "table" then return nil, nil end
    return R, R.Projectile
end
local function LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return tonumber(v) or 0 end
    end
    return 0
end
-- 这个玩家归不归本机管：playerId = 客户端号 * 10000 + actor 序号
local function IsMyPlayer(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return false end
    return math.floor(n / 10000) == LocalClientIndex()
end
local function SharedFrame()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
-- 日志：框架日志有就写，没有就跳过；同一类消息 10 秒内只记一行
local logAt = {}
local function LogRate(key, text)
    local now = SharedFrame()
    local last = logAt[key]
    if last ~= nil and now - last < 250 then return end
    logAt[key] = now
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "", text, true)
    end
end
local function CellSize()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    return cell
end
local function UpSign()
    local R = Ranged()
    if type(R) == "table" and type(R.Physics) == "table"
        and type(R.Physics.UpSign) == "function" then
        local ok, v = MCF_Invoke(R.Physics.UpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return 1
end
local function MouseWorld()
    if type(MCFActors) == "table" and type(MCFActors.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(MCFActors.MouseWorld)
        if ok and x ~= nil and y ~= nil then return tonumber(x), tonumber(y) end
    end
    if type(Grid) == "table" and type(Grid.Grid) == "table"
        and type(Grid.Grid.MouseWorld) == "function" then
        local ok, x, y = MCF_Invoke(Grid.Grid.MouseWorld)
        if ok and x ~= nil and y ~= nil then return tonumber(x), tonumber(y) end
    end
    return nil, nil
end
-- 出手点 / 方向（与 throwables.lua 的 MuzzleAndDir 同一套几何）
local function MuzzleAndDir(actor)
    local cell = CellSize()
    local ox, oy = tonumber(actor.x) or 0, tonumber(actor.y) or 0
    local up = UpSign()
    local mx, my = MouseWorld()
    local fwdSign = 1
    if mx ~= nil then
        if mx < ox - 1e-6 then fwdSign = -1 end
    else
        fwdSign = (tonumber(actor.facing) == -1) and -1 or 1
    end
    local muzzleX = ox + fwdSign * cell * 0.7
    local muzzleY = oy + up * cell * 1.55
    local dirX, dirY = fwdSign, 0
    if mx ~= nil and my ~= nil then
        local dx, dy = mx - muzzleX, my - muzzleY
        local len = math.sqrt(dx * dx + dy * dy)
        if len > 0.15 * cell then
            dirX, dirY = dx / len, dy / len
        else
            local lx, ly = mx - ox, my - oy
            local ll = math.sqrt(lx * lx + ly * ly)
            if ll > 1e-6 then
                dirX, dirY = lx / ll, ly / ll
            end
        end
    end
    return muzzleX, muzzleY, dirX, dirY, cell
end
-- 背包扣 1 件（跨端同步扣格）
-- ★ 先扣手中的那一格：药水 maxStack = 1，同种药水在背包里会散在好几格，
--   按槽号扫第一格会扣到别处，表现是"手里那瓶还在、背包另一瓶没了"。
local function ConsumeOne(actor, item)
    local players = P()
    if type(actor) ~= "table" or players == nil then return false end
    local Set = players.SetSlotAndBroadcast
    if type(Set) ~= "function" or type(players.Slots) ~= "function" then return false end
    local okS, slots = MCF_Invoke(players.Slots, actor)
    if not okS or type(slots) ~= "table" then return false end
    local keys = {}
    local held = nil
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local okH, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if okH and type(got) == "number" then held = math.floor(got) end
    end
    local k, entry
    for k, entry in pairs(slots) do
        if type(k) == "number" and type(entry) == "table"
            and entry.item == item and (tonumber(entry.count) or 0) > 0 then
            keys[#keys + 1] = k
        end
    end
    if #keys == 0 then return false end
    table.sort(keys)
-- 手持格提到第一位（不在候选里就保持纯槽号顺序）
    if held ~= nil then
        local at = nil
        local i
        for i = 1, #keys do
            if keys[i] == held then at = i break end
        end
        if at ~= nil and at > 1 then
            local v = keys[at]
            for i = at, 2, -1 do keys[i] = keys[i - 1] end
            keys[1] = v
        end
    end
    local slot = keys[1]
    local count = tonumber(slots[slot].count) or 0
    if count <= 0 then return false end
    local left = count - 1
    local okW, done
    if left > 0 then
        okW, done = MCF_Invoke(Set, actor, slot, item, left)
    else
        okW, done = MCF_Invoke(Set, actor, slot, nil, 0)
    end
    return okW == true and done == true
end
-- 本机投掷冷却（只存本机状态）
local throwCooldown = {}
local function CooldownOk(pid, seconds)
    seconds = Num(seconds, 0, 0, 60)
    if seconds <= 0 then return true end
    local key = tostring(pid)
    local now = SharedFrame()
    local readyAt = throwCooldown[key] or 0
    if now < readyAt then return false end
    throwCooldown[key] = now + seconds * FPS
    return true
end
-- 换局清空
function PT.ResetThrowCooldowns()
    throwCooldown = {}
    return true
end
-- 落点结算：半径内所有活人逐个上效果
-- 只从共同记录算位置与队伍，不读本机 actor，各端结果一致。
-- dim 只用于表现层（落点特效的维度闸），不参与范围 / 时长 / 友伤判定。
function PT.ImpactShared(ownerPid, base, kind, x, y, frame, dim)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 0 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 0 end
    local vitals = V()
    if vitals == nil then return 0 end
    local throwCfg = Cfg.Throw or {}
    local radius = Num(throwCfg.SplashRadius, 2.5, 0.5, 16)
    local cell = CellSize()
    local scale = Num(Cfg.SplashDurationScale, 0.5, 0.05, 1)
    local owner = byId[tostring(ownerPid)]
    local ownerTeam = nil
    if type(owner) == "table" then ownerTeam = tonumber(owner.teamId) end
    local affectAllies = throwCfg.AffectAllies ~= false
    local keys = {}
    local key
    for key in pairs(byId) do keys[#keys + 1] = key end
    table.sort(keys)
    local hit = 0
    local i
    for i = 1, #keys do
        local rec = byId[keys[i]]
        if type(rec) == "table" and rec.online ~= false and rec.retired ~= true then
            local v = vitals.Normalize(rec)
            if v.dead ~= true then
                local rx = tonumber(rec.x)
                local ry = tonumber(rec.y)
                if rx ~= nil and ry ~= nil then
                    local dx = (rx - x) / cell
                    local dy = (ry - y) / cell
                    if dx * dx + dy * dy <= radius * radius then
-- 范围内的着火一律扑灭：原版喷溅药水落点内的火都会灭，
-- 与是否被效果命中、是否同队都无关（友伤开关只管加减益效果）。
                        if PT.Extinguish(keys[i]) > 0 then hit = hit + 1 end
                        local recTeam = tonumber(rec.teamId)
                        local sameTeam = false
                        if ownerTeam ~= nil and recTeam ~= nil then
                            if recTeam == ownerTeam then
                                sameTeam = true
                            elseif type(Grid) == "table" and type(Grid.Mode) == "table"
                                and type(Grid.Mode.SameTeam) == "function" then
                                local okSame, same = MCF_Invoke(Grid.Mode.SameTeam, ownerPid, ownerTeam, tonumber(keys[i]) or 0, recTeam)
                                if okSame and same == true then sameTeam = true end
                            end
                        end
                        if affectAllies or not sameTeam then
                            if PT.GrantEffects(rec, v, base, frame, scale, ownerPid) then hit = hit + 1 end
                        end
                    end
                end
            end
        end
    end
-- 表现：各端同帧播落点特效。维度闸与重复画面去重都由 10_fx 自己管，
-- 这里只在结算之后追加一次调用，不碰上面的范围 / 时长 / 友伤。
    if type(PT.Fx) == "table" and type(PT.Fx.Spawn) == "function" then
        MCF_Invoke(PT.Fx.Spawn, base, kind, x, y, ownerPid, frame, dim)
    end
    return hit
end
-- 命中回调工厂
-- onHitTerrain(rec, col, row, frame) / onHitPlayer(rec, hit, frame) / onExpire(rec, frame)
-- 三种签名不同，frame 统一从最后一个参数取，取不到退回共同时钟。
-- ★ 返回值恒为 true：03_physics 只把"非 false"当已处理，落回 false 就会走
--   射弹的默认表现（拆火花 + 在墙上插一支箭 + 默认伤害）。药水射弹的任何
--   分支（送达失败、结算失败、远端复制品、寿命到点）都不许落回去。
local function OnPotionHit(kind)
    return function(rec, a, b, c)
        if type(rec) ~= "table" then return true end
-- 只有本机生成的射弹带 potionBase；远端复制品的结算由发射端负责
        local base = rec.potionBase
        if type(base) ~= "string" or base == "" then return true end
        local ownerPid = tonumber(rec.owner) or 0
        local frame = tonumber(c)
        if frame == nil then frame = tonumber(b) end
        if frame == nil then frame = SharedFrame() end
        local x = tonumber(rec.x) or 0
        local y = tonumber(rec.y) or 0
        local dim = math.floor(tonumber(rec.dim) or 0)
        if IsMyPlayer(ownerPid) then
-- 第 7 段 = 射弹所在维度：收端据此决定本机要不要播落点特效
            local packet = string.format("%d|%s|%s|%d|%d|%d|%d",
                ownerPid, base, kind, math.floor(x), math.floor(y), math.floor(frame), dim)
-- SendScriptEvent 是 void：只看调用有没有抛错。
            local okS = false
            if type(SendScriptEvent) == "function" then
                okS = MCF_Invoke(SendScriptEvent, "MCF_PotionImpact",
                    string.format("%q", packet), MCF_Target("_mcf"), true) == true
            end
            if okS ~= true then
-- 送不出就不结算（各端共同数据不许分叉），但命中照样吃掉、并留日志
                LogRate("impact-send", "[MCF.Potions] impact event send failed pid="
                    .. tostring(ownerPid) .. " base=" .. tostring(base)
                    .. " kind=" .. tostring(kind))
                return true
            end
-- 权威端本机先结算一次：事件回到本机再走一遍时，表现层按落点去重挡掉
            local net = N()
            if net ~= nil and type(net.SharedCall) == "function" then
                MCF_Invoke(net.SharedCall, PT.ImpactShared,
                    ownerPid, base, kind, x, y, math.floor(frame), dim)
            end
        end
        return true
    end
end
-- 落点事件入口（根 script.lua 转发）
function PT.OnImpact(params)
    if type(params) ~= "string" then return false end
-- 新格式 7 段（末段是射弹维度）；旧格式 6 段没有维度，收端不做维度闸
    local ps, base, kind, xs, ys, fs, dimS =
        params:match("^(%d+)|([%w_]+)|(%a+)|(-?%d+)|(-?%d+)|(%d+)|(-?%d+)$")
    local dim = nil
    if ps ~= nil then
        dim = math.floor(tonumber(dimS) or 0)
    else
        ps, base, kind, xs, ys, fs =
            params:match("^(%d+)|([%w_]+)|(%a+)|(-?%d+)|(-?%d+)|(%d+)$")
    end
    if ps == nil then return false end
    local ownerPid = tonumber(ps)
    local x, y, frame = tonumber(xs), tonumber(ys), tonumber(fs)
    if ownerPid == nil or x == nil or y == nil or frame == nil then return false end
    local net = N()
    if net == nil or type(net.SharedCall) ~= "function" then return false end
    local ok = MCF_Invoke(net.SharedCall, PT.ImpactShared,
        ownerPid, base, kind, x, y, frame, dim)
    return ok == true
end
-- 药水射弹的注册 id：10_fx 靠它从射弹记录里认出药水（远端复制品没有 potionBase）
PT.PotionArrowIds = {
    splash_potion_shot = true,
}
-- 注册投掷药水射弹；effect 指向 effects/proj_<name>.lua
function PT.RegisterProjectiles()
    local R = Ranged()
    if type(R) ~= "table" or type(R.Defs) ~= "table" then return 0 end
    local D = R.Defs
    if type(D.RegisterArrow) ~= "function" then return 0 end
    local throwCfg = Cfg.Throw or {}
    local speed = Num(throwCfg.Speed, 15, 1, 200)
    local gravity = Num(throwCfg.Gravity, 9, 0, 70)
    local life = Num(throwCfg.Life, 8, 0.1, 60)
-- 空气阻力：1/秒的指数衰减（k = e^(-drag*dt)），原版箭矢参考值 0.3。
    local drag = Num(throwCfg.Drag, 0.8, 0, 20)
    local defs = {
        { id = "splash_potion_shot", effect = "splash_potion", kind = "splash" },
    }
    local n = 0
    local i
    for i = 1, #defs do
        local row = defs[i]
        if type(D.GetArrow) ~= "function" or D.GetArrow(row.id) == nil then
            local ok = D.RegisterArrow(row.id, {
                texture = "proj_potion.png",
                effect = row.effect,
                length = 0.9,
                z = -0.45,
                hitRadius = 0.25,
                rotateToVelocity = true,
                speed = speed,
                gravity = gravity,
                drag = drag,
                life = life,
                damage = 0,
                knockback = 0,
                pierce = false,
                onHitTerrain = OnPotionHit(row.kind),
                onHitPlayer = OnPotionHit(row.kind),
                onExpire = OnPotionHit(row.kind),
            })
            if ok then n = n + 1 end
        else
            n = n + 1
        end
    end
    return n
end
-- 投掷主流程（02_drink 的 UsePotion 在喷溅分支调这里）
function PT.ThrowPotion(actor, ctx, item)
    local throwCfg = Cfg.Throw or {}
    if throwCfg.Enabled == false then return false end
    local R, PJ = Ranged()
    if PJ == nil or type(PJ.CreateProjectile) ~= "function" then return false end
    if PT.RegisterProjectiles() <= 0 then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    if CooldownOk(pid, Num(throwCfg.Cooldown, 0.5, 0, 30)) ~= true then
        if ctx ~= nil then ctx.handled = true end
        return true
    end
-- 先扣再飞（弓的口径）：扣失败就当没这个动作
    if ConsumeOne(actor, item) ~= true then return false end
    local muzzleX, muzzleY, dirX, dirY, cell = MuzzleAndDir(actor)
    local speed = Num(throwCfg.Speed, 15, 1, 200)
    local vx, vy = dirX * speed * cell, dirY * speed * cell
    local team = tonumber(actor.teamId) or 0
    local frame = SharedFrame()
-- 射弹自带色表短 id：命中回调按它查效果表。
-- ★ 色键 / 瓶型 / 颜色序号全部进共同载荷：所有端写进各自记录的字段完全一致
--   （旧写法只在本机 rec 上写 potionBase，远端拿到的是另一套字段 —— data 不同形）。
    local base = PT.BaseOf(item)
    local colourIndex = 0
    if type(PT.Fx) == "table" and type(PT.Fx.Index) == "function" then
        local okI, idx = MCF_Invoke(PT.Fx.Index, base)
        if okI then colourIndex = math.floor(tonumber(idx) or 0) end
    end
-- 序号 0 = 色表认不出这个键，远端复制品就拿不到环绕特效，记一行限频日志
    if colourIndex < 1 then
        LogRate("colour-key", "[MCF.Potions] colour index missing base=" .. tostring(base))
    end
-- 上限预检：建不出箭就别把瓶子扣掉
    if type(PJ.CanCreate) == "function" and PJ.CanCreate() ~= true then
        local players = P()
        if players ~= nil and type(players.AddItem) == "function" then
            MCF_Invoke(players.AddItem, actor, item, 1)
        end
        return false
    end
    if type(R) ~= "table" or type(R.Sync) ~= "table"
        or type(R.Sync.SubmitShot) ~= "function" then
        local players = P()
        if players ~= nil and type(players.AddItem) == "function" then
            MCF_Invoke(players.AddItem, actor, item, 1)
        end
        return false
    end
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
-- ★ 药水射弹也只在共同发射事件里创建（见 ranged/07_sync.lua）
    local okShot = MCF_Invoke(R.Sync.SubmitShot, {
        arrow = "splash_potion_shot",
        x = muzzleX, y = muzzleY, vx = vx, vy = vy,
        owner = pid, team = team, dim = dim, charge = 0,
        colour = colourIndex, potionBase = base, potionKind = kind,
    })
    if okShot ~= true then
-- 提交被拒（参数非法 / 系统关闭）：把扣掉的还回去
        local players = P()
        if players ~= nil and type(players.AddItem) == "function" then
            MCF_Invoke(players.AddItem, actor, item, 1)
        end
        return false
    end
    -- 出手音效：与弓同源。本机在扣瓶成功处播，远端靠射弹广播各自补一次
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.Throwable) == "function" then
        MCF_Invoke(Grid.Sound.Throwable, "splash_potion", "throw", muzzleX, muzzleY)
    end
    if ctx ~= nil then ctx.handled = true end
    return true
end
