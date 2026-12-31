-- scripts/throwables.lua —— 可投掷物品
-- 末影珍珠（ender_pearl）：右键投出，命中地形/人物后把**投掷者**传送到命中点；
-- 火焰弹（fire_charge）：右键丢出，命中位置爆炸（伤害/击退/破坏可配，见爆炸系统）；
-- TNT（tnt）：饥饿游戏右键扔出点燃的 TNT，落地停留，引信到点爆炸。
-- ★ 触发链：input.lua 右键 → MCFRegistry.EmitItem("item.use", 手持物品名)
-- → mcf_effect_bind 绑在这里的回调（ctx.cancelled = true 表示消耗了这次右键）。
-- ★ 飞行与命中：scripts/ranged 射弹系统（RegisterArrow 注册 + R.Sync.SubmitShot 共同发射事件），
-- 命中钩子（onHitTerrain / onHitPlayer / onExpire）挂在箭矢定义上。
-- ★ 手持不镜像：这几个物品都不带 tool/weapon 字段 → HoldKindOf 兜底 kind="block"，
-- 天然不走 _flip 贴图（满足"手持末影珍珠/TNT 不需要相反的手持贴图"）。
Grid = Grid or {}
Grid.Throwables = Grid.Throwables or {}
local T = Grid.Throwables
local R = MCFModules and MCFModules.ranged or nil
local PJ = R and R.Projectile or nil
-- 配置（现读 + 兜底，热改友好）
local function Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
function T.Cfg()
    local c = (type(MCFExplosion) == "table" and type(MCFExplosion.config) == "table")
        and MCFExplosion.config or {}
    local cfg = {}
    cfg.Pearl = type(c.Pearl) == "table" and c.Pearl or {}
    cfg.FireCharge = type(c.FireCharge) == "table" and c.FireCharge or {}
    cfg.TNT = type(c.TNT) == "table" and c.TNT or {}
    cfg.BMTNT = type(c.BMTNT) == "table" and c.BMTNT or {}
    cfg.BMTNTShot = type(c.BMTNTShot) == "table" and c.BMTNTShot or {}
    cfg.WindCharge = type(c.WindCharge) == "table" and c.WindCharge or {}
    -- 三叉戟：投掷 / 插住 / 拾取参数（config/explosion.lua 的 Trident 段）
    cfg.Trident = type(c.Trident) == "table" and c.Trident or {}
    return cfg
end
-- 本机身份 / 权威端（与 ranged/06_damage.lua、explosion.lua 同口径）
local function LocalPid()
    if type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        local state = MCFActors.State
        local pid = tonumber(state.localPlayerId)
        if pid ~= nil then return math.floor(pid) end
        if type(state.controlled) == "table" then
            pid = tonumber(state.controlled.playerId)
            if pid ~= nil then return math.floor(pid) end
        end
    end
    return nil
end
local function LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return tonumber(v) or 0 end
    end
    return 0
end
local function IsAuthorityFor(ownerPid)
    local n = math.floor(tonumber(ownerPid) or 0)
    if n <= 0 then return true end
    return math.floor(n / 10000) == LocalClientIndex()
end
-- 出手点 / 方向（与弓同一套几何，scripts/player/vitals/07_ranged.lua 口径）
local function UpSign()
    if R ~= nil and type(R.Physics) == "table"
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
local function MuzzleAndDir(actor)
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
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
-- 消耗 1 个（照 vitals/07_ranged.lua 的 TakeOneArrow 口径：跨端同步扣格）
local function ConsumeOne(actor, item, preferred)
    if type(actor) ~= "table" then return false end
    if type(MCFPlayers) ~= "table" then return false end
    local P = MCFPlayers
    local Set = P.SetSlotAndBroadcast
    local slot, count = nil, 0
    if preferred then
        local held = P.Slot(actor, preferred)
        if not held or held.item ~= item then return false end
        slot, count = preferred, tonumber(held.count) or 0
    elseif type(P.Slots) == "function" then
        local okS, slots = MCF_Invoke(P.Slots, actor)
        if okS and type(slots) == "table" then
            local keys = {}
            for k, e in pairs(slots) do
                if type(k) == "number" and type(e) == "table"
                    and e.item == item and (tonumber(e.count) or 0) > 0 then
                    keys[#keys + 1] = k
                end
            end
            table.sort(keys)
            if #keys > 0 then
                slot = keys[1]
                count = tonumber(slots[slot].count) or 0
            end
        end
    end
    if slot == nil or count <= 0 then return false end
    if type(Set) == "function" then
-- ★ MCF_Invoke 第一个返回值是 pcall 成功标志，SetSlotAndBroadcast 的结果在第二个
        local left = count - 1
        local okW, done
        if left > 0 then
            okW, done = MCF_Invoke(Set, actor, slot, item, left)
        else
            okW, done = MCF_Invoke(Set, actor, slot, nil, 0)
        end
        return okW == true and done == true
    end
    return false
end
-- 本机冷却（键 = pid|item；只存本机状态，不写 data）
local cooldowns = {}
local function CooldownOk(pid, item, seconds)
    seconds = tonumber(seconds) or 0
    if seconds <= 0 then return true end
    local key = tostring(pid) .. "|" .. tostring(item)
    local now = 0
    if type(data) == "table" then now = tonumber(data.mcfFrame) or 0 end
    local readyAt = cooldowns[key] or 0
    if now < readyAt then return false end
    cooldowns[key] = now + seconds * 25  -- 物理帧 25Hz（ranged/03_physics PH.FPS）
    return true
end
-- 投掷主流程
-- 成功返回 true 并把 ctx 标记为 handled；没带够 / 冷却中返回 false（右键继续往下走）
-- ★ 射弹实体由共同发射事件在所有端同时创建（见 ranged/07_sync.lua）：
--   本机只做"能不能扔"的预检与提交，不再自己建一支、再让远端建一支。
local function Throw(actor, ctx, arrowId, speed, gravity, life, cooldownSeconds)
    if PJ == nil or type(PJ.CreateProjectile) ~= "function" then return false end
    if type(R) ~= "table" or type(R.Sync) ~= "table"
        or type(R.Sync.SubmitShot) ~= "function" then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    if CooldownOk(pid, arrowId, cooldownSeconds) ~= true then
        if ctx ~= nil then ctx.handled = true end  -- 冷却中吞掉这次右键（不往下放方块）
        return true
    end
-- 上限预检：建不出箭就干脆别扣东西
    if type(PJ.CanCreate) == "function" and PJ.CanCreate() ~= true then return false end
-- 先扣再飞（弓的口径）：扣失败就当没这个动作
    if ConsumeOne(actor, ctx.item) ~= true then return false end
    local muzzleX, muzzleY, dirX, dirY, cell = MuzzleAndDir(actor)
    local vx, vy = dirX * speed * cell, dirY * speed * cell
    local team = tonumber(actor.teamId) or 0
    local frame = 0
    if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    local okShot = MCF_Invoke(R.Sync.SubmitShot, {
        arrow = arrowId,
        x = muzzleX, y = muzzleY, vx = vx, vy = vy,
        owner = pid, team = team, dim = dim, charge = 0,
    })
    if okShot ~= true then
-- 提交被拒（参数非法 / 系统关闭）：把扣掉的还回去
        if type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
            MCF_Invoke(MCFPlayers.AddItem, actor, ctx.item, 1)
        end
        return false
    end
-- 出手音效（接口预留：config/sound.lua 的 C.Throwable[物品].throw，空表 = 静默）
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.Throwable) == "function" then
        MCF_Invoke(Grid.Sound.Throwable, ctx.item, "throw", muzzleX, muzzleY)
    end
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 珍珠落点脱困
-- 为什么需要：起床战争挖不了方块，人被珍珠送进厚墙 / 厚地形以后，
-- rig/control.lua 的 ResolvePenetration 每帧只能横向蹭 0.6 格、向上抬 3 格，
-- 厚墙一辈子出不来（用户实测：只能 Ctrl+K 自杀，或者再扔一颗珍珠）。
-- 做法（照 modules/players/script/03_restore.lua 的"埋在方块里"口径）：
-- 以落点为起点向上逐行找"脚所在格 + 头所在格"都空的一行，
-- 本列找不到就左右各试一列；找到就把人挪过去，再贴一次地。
-- ★ 只在真的卡住时才动（脚格或头格是整格实心）；正常传送落点一格都不改。
-- ★ 逐行 / 逐列判定都走 Control.SolidHeightCell（半格床）→ SolidCell 兜底。
local UNBURY_ROWS = 48
local function UnburyActor(actor, up, cell)
    if type(actor) ~= "table" then return false end
    local ctl = nil
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table" then
        ctl = MCFActors.Control
    end
    if ctl == nil then return false end
    if type(ctl.SolidCell) ~= "function" then return false end
    local g = ctl.Grid
    if type(g) ~= "table" then return false end
    local cs = tonumber(g.cellSize) or cell
    local cols = tonumber(g.columns)
    local rows = tonumber(g.rows)
    local ox = tonumber(g.originX)
    local oy = tonumber(g.originY)
    local x = tonumber(actor.x)
    local y = tonumber(actor.y)
    if cs == nil or cs <= 0 then return false end
    if cols == nil or rows == nil or ox == nil or oy == nil then return false end
    if x == nil or y == nil then return false end
    local cfg = {}
    if type(MCFActors) == "table" and type(MCFActors.Config) == "table" then
        cfg = MCFActors.Config
    end
    local height = tonumber(cfg.bodyHeight) or 1.75
    if up >= 0 then up = 1 else up = -1 end
-- 这一格挡不挡人：0 = 空（含半格床的上半格），1 = 整格实心，nil = 判定不了
    local function CellSolid(col, row)
        if col < 0 or row < 0 or col >= cols or row >= rows then return 1 end
        if type(ctl.SolidHeightCell) == "function" then
            local okH, h = MCF_Invoke(ctl.SolidHeightCell, col, row)
            if okH then
                if (tonumber(h) or 0) >= 1 then return 1 end
                return 0
            end
        end
        local ok, solid = MCF_Invoke(ctl.SolidCell, col, row)
        if not ok then return nil end
        if solid == true then return 1 end
        return 0
    end
    local function HeadRowOf(feetY)
        return math.floor((feetY + up * height * cs * 0.98 - oy) / cs)
    end
-- 脚底往上 2% 格，避开"正好站在格线上"时把脚下那格算进来（同 BoxBlocked）
    local row = math.floor((y + up * cs * 0.02 - oy) / cs)
    local col = math.floor((x - ox) / cs)
    local footSolid = CellSolid(col, row)
    local headSolid = CellSolid(col, HeadRowOf(y))
    if footSolid == nil or headSolid == nil then return false end
    if footSolid < 1 and headSolid < 1 then return false end
-- 没卡住：一个字节都不动
    local orders = { 0, -1, 1 }
    for k = 1, UNBURY_ROWS do
        local r = row + up * k
        if r < 0 or r >= rows then break end
        local yNew = oy + r * cs
        local hr = HeadRowOf(yNew)
        for oi = 1, 3 do
            local c = col + orders[oi]
            if c >= 0 and c < cols then
                if CellSolid(c, r) == 0 and CellSolid(c, hr) == 0 then
-- 换列就把人挪到那一列的中心，同列保持原 x（落点尽量不失真）
                    local xNew = x
                    if c ~= col then xNew = ox + (c + 0.5) * cs end
                    if MCF_Invoke(actor.SetPosition, actor, xNew, yNew) then
                        return true
                    end
                    return false
                end
            end
        end
    end
    return false
end
-- 末影珍珠：命中传送
-- 瞬移三件套（照 vitals/05_actor_sync.lua 的复活瞬移口径）：
-- actor:SetPosition + Control.SettleOnGround + V.ResetFall（清摔伤基准）
local function TeleportOwner(ownerPid, x, y)
    if IsAuthorityFor(ownerPid) ~= true then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.ActorOf) ~= "function" then
        return false
    end
    local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, ownerPid)
    if not okA or type(actor) ~= "table" then return false end
    if type(actor.SetPosition) ~= "function" then return false end
    local up = UpSign()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    MCF_Invoke(actor.SetPosition, actor, x, y + up * cell * 0.3)  -- 略抬 0.3 格，防卡进地表
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table"
        and type(MCFActors.Control.SettleOnGround) == "function" then
        MCF_Invoke(MCFActors.Control.SettleOnGround, actor, MCFActors.Config or {})
    end
-- 落点卡在方块里（尤其是起床战争的石块 / 山体）就地脱困，
-- 否则玩家挖不动方块、只能自杀。贴完地再判定，判定用的是同一套格判定。
    if UnburyActor(actor, up, cell) == true then
        if type(MCFActors) == "table" and type(MCFActors.Control) == "table"
            and type(MCFActors.Control.SettleOnGround) == "function" then
            MCF_Invoke(MCFActors.Control.SettleOnGround, actor, MCFActors.Config or {})
        end
    end
    local V = MCFPlayers.Vitals
    if type(V) == "table" and type(V.ResetFall) == "function" then
        MCF_Invoke(V.ResetFall)
    end
-- 挤压免伤：珍珠把人送进墙里时不许掉"挤压 / 窒息"血。
-- ★ 标记打在 actor 上而不是共同 data 里：本函数只在珍珠主人的客户端跑
-- （IsAuthorityFor(ownerPid) = 自己就是威权端），而挤压结算
-- （vitals/03_revive.lua 的 TrackSqueeze）也只对"本机受控角色"生效，
-- 两边操作的是同一个 actor —— 不进共同表就不会有跨端分叉。
-- ★ 保护在人物脱离挤压状态时自动解除，见 vitals/03_revive.lua。
    actor.pearlSqueezeSafe = true
-- 瞬移落地立即广播一次位置：共享 rec.x/y 由同步 pose 事件同帧写入，基地陷阱能立刻判到落点
    if type(MCFPlayers) == "table" and type(MCFPlayers.Remote) == "table"
        and type(MCFPlayers.Remote.SendPose) == "function" then
        MCF_Invoke(MCFPlayers.Remote.SendPose, actor, true)
    end
    return true
end
local function PearlHitTerrain(rec, col, row)
    if rec ~= nil then
-- 命中音效（config/sound.lua 的 C.Throwable.ender_pearl.hit，空表 = 静默）
        if type(Grid) == "table" and type(Grid.Sound) == "table"
            and type(Grid.Sound.Throwable) == "function" then
            MCF_Invoke(Grid.Sound.Throwable, "ender_pearl", "hit",
                tonumber(rec.x) or 0, tonumber(rec.y) or 0)
        end
        TeleportOwner(rec.owner, tonumber(rec.x) or 0, tonumber(rec.y) or 0)
    end
    return true  -- 已处理：不插箭、不冒火花、按普通命中销毁
end
local function PearlHitPlayer(rec, hit, frame)
    if rec ~= nil and type(hit) == "table" then
-- 命中音效（同上，C.Throwable.ender_pearl.hit）
        if type(Grid) == "table" and type(Grid.Sound) == "table"
            and type(Grid.Sound.Throwable) == "function" then
            MCF_Invoke(Grid.Sound.Throwable, "ender_pearl", "hit",
                tonumber(hit.x) or rec.x, tonumber(hit.y) or rec.y)
        end
        TeleportOwner(rec.owner, tonumber(hit.x) or rec.x, tonumber(hit.y) or rec.y)
    end
    return true
end
-- 命中爆炸（火焰弹直击 / 火焰弹落地 / 扔出 TNT 引信到点 / 风弹风爆共用）
local function ExplodeAt(rec)
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:KB] PROJ arrow=%s x=%.2f y=%.2f owner=%s resting=%s",
            tostring(rec and rec.arrow), tonumber(rec and rec.x) or 0,
            tonumber(rec and rec.y) or 0, tostring(rec and rec.owner),
            tostring(rec and rec.resting)))
    end
    if rec == nil or type(Grid) ~= "table"
        or type(Grid.Explosion) ~= "table"
        or type(Grid.Explosion.Explode) ~= "function" then
        return false
    end
    local kind = "fire_charge"
    if rec.arrow == "tnt" then kind = "tnt"
    elseif rec.arrow == "wind_charge" then kind = "wind_charge" end
    MCF_Invoke(Grid.Explosion.Explode, {
        x = tonumber(rec.x) or 0, y = tonumber(rec.y) or 0,
        kind = kind,
        ownerPid = rec.owner,
        projId = rec.id,  -- 冲击波排除引爆的射弹本体(爆炸推动射弹用)
    })
    return true
end
-- ★ 点燃中的 TNT（方块引爆路径，scripts/explosion.lua 的 E.Prime 生成）：
-- 引信到点在**真实位置**爆炸（小跳 / 下落后的停留点，MC 口径）。
-- kind 固定 "tnt"——rec.arrow 是 "tnt_primed"，直接复用 ExplodeAt 会误判成火焰弹。
local function PrimedTntExpire(rec, frame)
    if rec == nil or type(Grid) ~= "table"
        or type(Grid.Explosion) ~= "table"
        or type(Grid.Explosion.Explode) ~= "function" then
        return false
    end
    MCF_Invoke(Grid.Explosion.Explode, {
        x = tonumber(rec.x) or 0, y = tonumber(rec.y) or 0,
        kind = "tnt", ownerPid = rec.owner,
        projId = rec.id,  -- 冲击波排除引爆的射弹本体
    })
    return true
end
-- 已引燃的 TNT 不跟人物碰撞（MC 口径）：穿透，等引信，不提前爆。
local function PrimedTntHitPlayer(rec, hit, frame)
    return true
end
local function FireChargeHit(rec, col, row)
    return ExplodeAt(rec)
end
-- 风弹:命中即风爆(伤害/击退/半径走爆炸系统 wind_charge 档,不破坏方块)
local function WindChargeHit(rec, col, row)
    return ExplodeAt(rec)
end
-- 扔出的 TNT：落地停留，引信（寿命）到点爆炸
local function TntHitTerrain(rec, col, row)
    if rec ~= nil then
        local up = UpSign()
        local vy = tonumber(rec.vy) or 0
        rec.vx, rec.vy = 0, 0
        rec.resting = true
-- 停在“面上”不是“面里”（否则点燃后会掉进方块里面）：
-- 碰撞是点级判定 —— 中心扎进命中格 ~1/8 格才停，特效又以中心为锚，
-- 整块 TNT 就半截埋进地里。竖直下落撞进来的（vy 与 up 反向且下落占主导），
-- 把中心抬回命中格"上表面"外半格 = 正好贴在地面上的等效格中心；
-- 斜着撞墙的水平分量占主导时不调整（保持贴墙原位，罕见场景）。
        if vy * up < 0 and math.abs(vy) > math.abs(tonumber(rec.vx) or 0) * 2
            and type(Grid) == "table" and type(Grid.Grid) == "table"
            and type(Grid.Grid.WorldFromCell) == "function" then
            local okC, cx, cy = MCF_Invoke(Grid.Grid.WorldFromCell, col, row)
            if okC and cy ~= nil then
                local cell = tonumber(Grid.Grid.cellSize) or 128
                rec.y = cy + up * cell  -- 命中格中心沿 up 再退一格 = 上表面外半格
            end
        end
    end
    return "rest"
end
local function TntHitPlayer(rec, hit, frame)
    -- 砸到人 = 当场爆（爆炸伤害/击退由爆炸系统按距离结算）
    FireChargeHit(rec, nil, nil)
    return true
end
local function TntExpire(rec, frame)
    -- 引信到点（空中 / 落地停留期满）：在最后位置爆炸
    FireChargeHit(rec, nil, nil)
    return true
end
-- 血月爆炸统一出口：ownerPid 传 0 使破坏/伤害只在房主端结算一次，dim 锁定射弹所在维度
local function BmExplode(rec, kind)
    if rec == nil or type(Grid) ~= "table" or type(Grid.Explosion) ~= "table"
        or type(Grid.Explosion.Explode) ~= "function" then return false end
    MCF_Invoke(Grid.Explosion.Explode, {
        x = tonumber(rec.x) or 0, y = tonumber(rec.y) or 0,
        kind = kind, ownerPid = 0, dim = math.floor(tonumber(rec.dim) or 0),
        projId = rec.id,
    })
    return true
end
local function BmTntHitTerrain(rec, col, row)
    return BmExplode(rec, "bm_tnt")
end
local function BmTntHitPlayer(rec, hit, frame)
    return BmExplode(rec, "bm_tnt")
end
local function BmTntExpire(rec, frame)
    return BmExplode(rec, "bm_tnt")
end
local function BmTntPrimedExpire(rec, frame)
    return BmExplode(rec, "bm_tnt")
end
local function BmTntShotHitTerrain(rec, col, row)
    return BmExplode(rec, "bm_tnt_shot")
end
local function BmTntShotHitPlayer(rec, hit, frame)
    return BmExplode(rec, "bm_tnt_shot")
end
local function BmTntShotExpire(rec, frame)
    return BmExplode(rec, "bm_tnt_shot")
end
-- 三叉戟投掷：出手时把背包条目的附魔与耐久一起挂在射弹记录上。
-- ★ 附魔不随广播走（载荷只有 128 字节，且远端记录不需要它）：落地成掉落、
--   忠诚回收这两件事都只由发射者那一端生成，远端只跑表现，所以不必同步。
local function TridentCfg()
    local cfg = T.Cfg()
    return type(cfg.Trident) == "table" and cfg.Trident or {}
end
-- 三叉戟调试日志（开关见 config/explosion.lua 的 MCF_KB_DEBUG，落盘 users/<id>/log.txt，
-- 搜 "[MCF.TR]"）。只在落地 / 拾取 / 命中这几个决策点各打一条，不刷屏。
local function TridentLog(text)
    if MCF_KB_DEBUG ~= true then return end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.TR] " .. tostring(text))
    elseif type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.TR] " .. tostring(text))
    end
end
-- 落地：把三叉戟**留在世界里**当实体（而不是立刻变成漂浮的掉落物）。
-- 插住的这段时间射弹记录继续存在（resting），05_draw 照常画那张侧视贴图，
-- 玩家走过去由 Pickup.Tick 走拾取把物品收进背包，然后 ClearLanded 收掉实体。
-- 忠诚 > 0 不走这里：它直接进入回飞状态。
local function Cell()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if not (cell > 0) then cell = 128 end
    return cell
end
-- 直给玩家：优先走 mcf_players_give（它在本机加货并广播，带耐久/附魔包），
-- 这样箭主人端捡起三叉戟时别的端也能看到同一笔背包变化；接口没挂上
-- （旧加载时序 / 离线用例）才退回直接 AddItem。
-- key 用 pid，MCFPlayers.AddItem 认 pid 也认 actor；返回 == 1 才算真的进了背包。
local function TridentGiveLocal(pid, dur, ench)
    if type(mcf_players_give) == "function" then
        local okGive, ret = MCF_Invoke(mcf_players_give, "trident", 1, pid, dur, ench)
        if okGive and type(ret) == "table" and tonumber(ret.added) == 1 then
            return true
        end
    end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.AddItem) ~= "function" then
        return false
    end
    local okAdd, added = MCF_Invoke(MCFPlayers.AddItem, pid, "trident", 1, dur, ench)
    return okAdd == true and tonumber(added) == 1
end
-- 读三叉戟的耐久/附魔：优先记录字段，缺失时回查共同表（重进端的活动
-- 记录可能只带了 shotKey，真正的 dur/ench 在 data.mcfRanged.tridentMeta）。
local function TridentMeta(rec)
    if type(rec) ~= "table" then return nil, nil end
    if type(R) == "table" and type(R.Sync) == "table"
        and type(R.Sync.TridentMetaFor) == "function" then
        local ok, m = MCF_Invoke(R.Sync.TridentMetaFor, rec)
        if ok and type(m) == "table" then return m.dur, m.ench end
    end
    return rec.itemDur, rec.ench
end
-- 反弹：速度反向 + 衰减 + 一点上抛，让三叉戟从命中点弹开再落地。
-- 借 pierce 让物理层这一帧别销毁它，下一帧开头由 TridentStep 还回去。
-- scale：整体力度倍率（命中生物时用 Trident.MobBounceScale，默认只保留两成半）。
-- 水平与竖直两项都按 scale 缩，合速度就正好是 scale 倍。
-- scale = 0 = 不弹：交给调用方就地插住（否则会留下一个零速度的"半空中停着"）。
local function TridentBounce(rec, scale)
    local cfg = TridentCfg()
    local damp = Num(cfg.BounceDamp, 0.45, 0, 1) * Num(scale, 1, 0, 4)
    local lift = Num(cfg.BounceLift, 0.35, 0, 3) * Num(scale, 1, 0, 4)
    if damp <= 0 and lift <= 0 then return 0 end
    local vx, vy = tonumber(rec.vx) or 0, tonumber(rec.vy) or 0
    local sp = math.sqrt(vx * vx + vy * vy)
    if sp < 1 then sp = 1 end
    rec.vx = -vx * damp
    rec.vy = UpSign() * (math.abs(vy) * damp + sp * lift)
    rec.gravity = Num(cfg.ThrowGravity, 12, 0, 70)
    rec.drag = 0
    rec.resting = false
    rec.bounces = (tonumber(rec.bounces) or 0) + 1
    rec.pierce = true
    rec.bounceClear = true
    return rec.bounces
end
local function TridentLand(rec, col, row)
    if rec == nil or type(rec.x) ~= "number" then return false end
    -- 先记下落地瞬间的朝向：插住的这段表现要靠它，清零速度以后就没有了
    local vx, vy = tonumber(rec.vx) or 0, tonumber(rec.vy) or 0
    local len = math.sqrt(vx * vx + vy * vy)
    local dx, dy = 1, 0
    if len > 1e-6 then dx, dy = vx / len, vy / len end
    if dx ~= dx or dy ~= dy then dx, dy = 1, 0 end
    -- ① 和箭矢走同一条"贴到撞击面"的路（ranged/08_stuck.SurfacePoint）：
    --    位置取那一面的表面点、方向取该面的法线（= 往方块里面扎的方向）。
    --    需求 2026-12-13：三叉戟要"和箭矢一样插在方块上"，不能停在碰撞点
    --    （点是扎进格心 ~1/8 格才停的，那时整根戟已经半截埋进墙里）。
    local aligned = false
    if col ~= nil and row ~= nil and type(R) == "table"
        and type(R.Stuck) == "table"
        and type(R.Stuck.SurfacePoint) == "function" then
        local okS, sx, sy, sdx, sdy = MCF_Invoke(R.Stuck.SurfacePoint,
            rec.x, rec.y, vx, vy, col, row)
        sx = tonumber(sx)
        sy = tonumber(sy)
        if okS == true and sx ~= nil and sy ~= nil then
            -- 只吃"法线那一轴"的表面坐标：SurfacePoint 会把另一轴也吸到格心
            -- （箭矢口径 —— 一支 0.85 格的箭吸 0.5 格看不出来），
            -- 三叉戟 1.5 格长，吸过去会明显"跳半格"，所以另一轴保持原值。
            local sdxN, sdyN = tonumber(sdx) or dx, tonumber(sdy) or dy
            if math.abs(sdxN) >= math.abs(sdyN) then
                rec.x = sx
            else
                rec.y = sy
            end
            dx, dy = sdxN, sdyN
            aligned = true
        end
    end
    -- ② 沿插入方向的反向把中心拉出来 LandedStickOut 格：
    --    贴图以**中心**为锚、整根 1.5 格长；正好停在表面点时是"半截在外半截在内"，
    --    拉出 0.4 格 = 戟尖扎进方块约 0.35 格（(1.5 / 2) − 0.4），露在外面的是戟身。
    local outCells = Num(TridentCfg().LandedStickOut, 0.4, 0, 1.5)
    if aligned and outCells > 0 then
        local cell = Cell()
        rec.x = rec.x - dx * outCells * cell
        rec.y = rec.y - dy * outCells * cell
    end
    rec.landDirX, rec.landDirY = dx, dy
    rec.resting = true
    rec.vx, rec.vy = 0, 0
    rec.gravity = 0
    rec.drag = 0
    rec.landed = true
    rec.landCol, rec.landRow = col, row
    -- 插住期间不再吃"飞行寿命"：重新起算一个停留窗口，窗口走完才消失
    local now = 0
    if type(data) == "table" then now = math.floor(tonumber(data.mcfFrame) or 0) end
    rec.born = now
    rec.lifeFrames = math.floor(Num(TridentCfg().LandedLifeFrames, 25 * 60, 25, 25 * 600))
    rec.pickupAtFrame = now
        + math.floor(Num(TridentCfg().LandedPickupDelayFrames, 25 * 0.5, 0, 25 * 30))
    TridentLog(string.format("land id=%s owner=%s x=%.1f y=%.1f pickupAt=%d",
        tostring(rec.id), tostring(rec.owner), tonumber(rec.x) or 0,
        tonumber(rec.y) or 0, rec.pickupAtFrame))
    return true
end
local function TridentHitTerrain(rec, col, row, frame)
    if rec == nil then return true end
    -- 忠诚 > 0：不落地，进入回飞状态（速度由 onStep 每帧修正）
    if (tonumber(rec.loyalty) or 0) > 0 then
        rec.returning = true
        rec.resting = true
        rec.vx, rec.vy = 0, 0
        return "rest"
    end
    TridentLand(rec, col, row)
    return "rest"
end
-- 命中生物（怪物 / 动物）：自己结算伤害，再让射弹**弹开**。
-- 弹够 BounceMax 次就地插住（照旧能捡），保证三叉戟不会凭空空掉。
-- ★ 为什么不用默认结算：06_damage 的"速度 → 伤害"曲线是给弓箭写的 ——
--   基础 8 点按 18 格/秒折算（refSpeed 26）只乘 0.69，再按 charge=0 吃到
--   蓄力下限倍率，落地只剩 2 点，动物几乎不掉血（用户反馈"命中生物不造成伤害"）。
--   这里按 config/explosion.lua 的 Trident.damage 直给，并同样在权威端
--   发 MCFMob.RequestHit（各端都发会扣 N 次血）。
--   返回 true：物理层不要再走那条曲线，否则同一次命中会扣两遍。
local function TridentHitMob(rec, hit, frame)
    if rec == nil then return true end
    -- 忠诚回飞途中：不结算也不停留，让它自己飞回主人（pierce 挡住物理层的销毁）
    if rec.returning == true then
        rec.pierce = true
        return true
    end
    local cfg = TridentCfg()
    local mob = hit and hit.mob
    if mob ~= nil then
        -- 同一只生物只扣一次：反弹后会从它身上掠过，不能反复结算
        if type(rec.tridentHits) ~= "table" then rec.tridentHits = {} end
        if rec.tridentHits[mob] ~= true then
            rec.tridentHits[mob] = true
            if IsAuthorityFor(rec.owner) and type(MCFMob) == "table"
                and type(MCFMob.RequestHit) == "function" then
                local cfg = TridentCfg()
                local dmg = math.max(1, math.floor(Num(cfg.damage, 8, 1, 1000)))
                -- 穿刺：每级追加固定伤害（和命中玩家同一套口径）
                local lv = math.floor(tonumber(rec.impaling) or 0)
                if lv > 0 then
                    dmg = dmg + lv * math.floor(Num(cfg.ImpalingBonus, 2.5, 0, 100))
                end
-- 命中时目标仍在燃烧也算火属性击杀（掉落轮据此给动物换熟肉）
                local burning = false
                if type(MCFMob.IsBurning) == "function" then
                    local okB, b = MCF_Invoke(MCFMob.IsBurning, mob, frame)
                    burning = (okB and b == true)
                end
                MCF_Invoke(MCFMob.RequestHit, mob, dmg,
                    ((tonumber(rec.vx) or 0) >= 0) and 1 or -1, false, burning,
                    (rec.mobShot == true) and -1 or tonumber(rec.owner))
                TridentLog(string.format("hitmob id=%s mob=%s dmg=%d bounces=%d",
                    tostring(rec.id), tostring(mob), dmg,
                    math.floor(tonumber(rec.bounces) or 0)))
            end
            -- 命中火花：默认结算被接管了，不补这一下就没有任何反馈
            local recDim = math.floor(tonumber(rec.dim) or 0)
            local viewDim = 0
            if type(Blocks) == "table" then
                viewDim = math.floor(tonumber(Blocks.viewDim) or 0)
            end
            if recDim == viewDim and type(R) == "table"
                and type(R.Draw) == "table"
                and type(R.Draw.PlayHitEffect) == "function"
                and tonumber(hit.x) ~= nil and tonumber(hit.y) ~= nil then
                MCF_Invoke(R.Draw.PlayHitEffect, hit.x, hit.y, "mob")
            end
        end
    end
    local cfg = TridentCfg()
    local maxN = Num(cfg.BounceMax, 2, 0, 10)
    local bounced = false
    if (tonumber(rec.bounces) or 0) < maxN then
        -- 命中生物只保留两成半的反弹力度（Trident.MobBounceScale，需求 2026-12-13）
        bounced = (TridentBounce(rec, Num(cfg.MobBounceScale, 0.25, 0, 4)) or 0) > 0
    end
    if not bounced then
        rec.pierce = true
        TridentLand(rec, nil, nil)
    end
    return true
end
local function TridentHitPlayer(rec, hit, frame)
    if rec == nil then return true end
    -- 穿刺：对被打中的玩家追加每级固定伤害（本局没有水生生物，按玩家口径生效）。
    -- 加在 rec.damage 上再交给默认结算，护甲减免仍然生效；只加一次，
    -- 否则穿透 / 回收态下同一只射弹会把加成反复叠上去。
    local lv = tonumber(rec.impaling) or 0
    if lv > 0 and hit ~= nil and rec.impalingApplied ~= true then
        rec.impalingApplied = true
        local bonus = lv * (tonumber(TridentCfg().ImpalingBonus) or 2.5)
        rec.damage = (tonumber(rec.damage) or 0) + bonus
    end
-- 引雷（channeling）：命中时追加雷击伤害。MCF 没有天气系统，
-- 因此不要求雷雨，直接按词条等级结算；用一次性标记避免多端重复加伤。
    local ench = rec.ench
-- 重进端从 data 快照恢复的 rec.ench 是 MCF_ENCH.Pack 的字符串；
-- 这里先解回表，否则引雷 / 激流在重进后的三叉戟上会静默失效。
    if type(ench) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        local okUnpack, unpacked = MCF_Invoke(MCF_ENCH.Unpack, ench)
        if okUnpack and type(unpacked) == "table" then
            ench = unpacked
            rec.ench = unpacked
        end
    end
    if type(ench) ~= "table" then ench = nil end
    local channelingLv = ench and math.floor(tonumber(ench.channeling) or 0) or 0
    if channelingLv > 0 and hit ~= nil and rec.channelingApplied ~= true then
        rec.channelingApplied = true
        rec.damage = (tonumber(rec.damage) or 0) + 5 * math.min(1, channelingLv)
    end
-- 激流（riptide）：水下投掷的顺势突进，追加固定伤害并标记。
    local riptideLv = ench and math.floor(tonumber(ench.riptide) or 0) or 0
    if riptideLv > 0 and hit ~= nil and rec.riptideApplied ~= true then
        rec.riptideApplied = true
        rec.damage = (tonumber(rec.damage) or 0) + 1.5 * math.min(3, riptideLv)
    end
    if (tonumber(rec.loyalty) or 0) > 0 then
        -- 忠诚：命中后不回飞就地消失，改为进入回收态继续存在
        -- （pierce = true 让物理层别在这一帧销毁这只射弹）
        rec.returning = true
        rec.pierce = true
        rec.resting = true
        rec.vx, rec.vy = 0, 0
    else
-- 没忠诚：命中后弹开（打在生物身上不穿过去、也不停在半空），弹够了再插住。
        local maxN = Num(TridentCfg().BounceMax, 2, 0, 10)
        if (tonumber(rec.bounces) or 0) < maxN then
            TridentBounce(rec)
        else
            TridentLand(rec, nil, nil)
            rec.pierce = true          -- 让物理层这一帧别销毁它
        end
    end
    return false
end
-- 插住的三叉戟到点消失：只有发射端在权威侧把它"交还"给世界（变成一颗掉落物），
-- 其它端什么都不做，随射弹销毁一起消失。
local function TridentExpire(rec, frame)
    if rec == nil then return end
    -- 回收态（忠诚回飞 / 已交还）不落地：它已经回到主人背包，再掉一颗就是复制
    if rec.returning == true then return end
    -- 插住窗口走完：还没有人捡，就交还给物品系统（而不是凭它凭空消失）
    if rec.landed == true and rec.claimed ~= true then
        if IsAuthorityFor(rec.owner) then
            if type(mcf_items_drop_from_player) == "function" then
                local key = "trident_" .. tostring(rec.owner) .. "_"
                    .. tostring(rec.id)
                local dur, ench = TridentMeta(rec)
                MCF_Invoke(mcf_items_drop_from_player, "trident", 1, rec.x, rec.y,
                    key, 0, 0, 0.4, 0.94, math.floor(tonumber(rec.dim) or 0),
                    dur, ench)
            end
        end
    end
end
-- 插住的三叉戟：找最近的、能捡的玩家（同维度、活着、在半径内）。
-- 只在权威端调用：判定结果写进共享 rec.claimed，其它端跟着收实体。
function T.TridentNearby(rec, frame)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table"
        or type(data.mcfPlayers.byId) ~= "table" then return nil end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if not (cell > 0) then cell = 128 end
    local radius = Num(TridentCfg().LandedPickupRadius, 1.6, 0.1, 20) * cell
    local dim = math.floor(tonumber(rec.dim) or 0)
    local rx, ry = tonumber(rec.x) or 0, tonumber(rec.y) or 0
    local best, bestD = nil, radius
    for key, p in pairs(data.mcfPlayers.byId) do
        if type(p) == "table" and p.online ~= false then
            local pid = tonumber(p.id or key)
            local v = p.vitals
            local dead = type(v) == "table" and v.dead == true
            local pdim = math.floor(tonumber(p.worldIndex) or 0)
            if pid ~= nil and pid > 0 and not dead and pdim == dim
                and tonumber(p.x) ~= nil then
                local dx = (tonumber(p.x) or 0) - rx
                local dy = (tonumber(p.y) or 0) - ry
                local d = math.sqrt(dx * dx + dy * dy)
                if d <= bestD then best, bestD = pid, d end
            end
        end
    end
    return best
end
-- 兜底：共享玩家记录里没坐标 / 那一格还没同步时，用**本机角色自己的位置**再判一次。
-- 只在权威端、只认本机玩家、只在本机视图维度：不会出现多端各发一份。
-- （单机局里共享记录是唯一的坐标来源，它要是缺字段就会变成"插着的戟谁都捡不起来"）
local function TridentLocalNear(rec)
    if rec == nil or IsAuthorityFor(rec.owner) ~= true then return nil end
    local pid = LocalPid()
    if pid == nil then return nil end
    local recDim = math.floor(tonumber(rec.dim) or 0)
    local viewDim = 0
    if type(Blocks) == "table" then
        viewDim = math.floor(tonumber(Blocks.viewDim) or 0)
    end
    if recDim ~= viewDim then return nil end
    local okA, actor = false, nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    end
    if not okA or type(actor) ~= "table" then return nil end
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return nil end
    local radius = Num(TridentCfg().LandedPickupRadius, 1.6, 0.1, 20) * Cell()
    local dx = ax - (tonumber(rec.x) or 0)
    local dy = ay - (tonumber(rec.y) or 0)
    if dx * dx + dy * dy > radius * radius then return nil end
    return pid
end
-- 把这只三叉戟交还给捡到的人（带耐久 / 附魔）。
-- 复用忠诚回收那条通路：它已经把"耐久缺省 = 满耐久"和跨脚本参数不能留空
-- 这两件事处理好了。
local function TridentHandOver(rec, pid)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local pack = ""
    local dur, ench = TridentMeta(rec)
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(ench) or ""
    end
    local payload = string.format("%d|%s|%s", math.floor(tonumber(pid) or 0),
        tostring(math.floor(tonumber(dur) or 0)), pack)
    local ok, res = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_enchant"), -1,
        "MCF_EnchantTridentReturn", { payload }, nil)
    return ok and res == true
end
-- 忠诚回飞：每帧把速度改成"朝主人方向"，靠近后交还背包并销毁这只射弹。
-- 位置与速度是共享射弹字段，各端按同一份物理帧算出同一结果（确定性）。
local function TridentStep(rec, frame)
    if rec == nil then return end
-- 反弹那一帧借用的 pierce 在这里还回去：不还的话它会变成"永远不销毁"的射弹
    if rec.bounceClear == true then
        rec.bounceClear = nil
        rec.pierce = false
    end
    if rec.landed == true and rec.returning ~= true then
        -- 插住的三叉戟：等过冷却后扫一遍附近的玩家，谁先走到就算谁的。
        -- 交还只在权威端做（和忠诚回飞同一套归属判断），
        -- 其它端只看共享字段 rec.claimed 收掉实体。
        if rec.claimed ~= true then
            local now = math.floor(tonumber(frame) or 0)
            local due = tonumber(rec.pickupAtFrame) or 0
            -- 交还失败后的重试间隔：不要每帧都刷一遍跨脚本调用
            if now < (tonumber(rec.pickupRetryFrame) or 0) then return end
            if now >= due then
                local who = nil
                if IsAuthorityFor(rec.owner) then who = T.TridentNearby(rec, now) end
                -- 共享记录里找不到人时，用本机角色自己再判一次（单机局的兜底）
                if who == nil then who = TridentLocalNear(rec) end
                if rec.pickLog ~= true then
                    rec.pickLog = true
                    TridentLog(string.format("pickup id=%s now=%d due=%d auth=%s who=%s local=%s",
                        tostring(rec.id), now, due,
                        tostring(IsAuthorityFor(rec.owner)), tostring(who),
                        tostring(LocalPid())))
                end
                if who ~= nil then
                    -- ★ 先交还、成功了才算"领走"：旧写法先写 rec.claimed 再调用，
                    -- 一旦跨脚本调用失败（拓展模组没装 / 嵌套调用被丢弃）就会
                    -- 把三叉戟当场销毁，谁都拿不到。现在失败就留着下次再试。
                    -- 捡的是本机玩家：直接进背包，不走跨脚本（那条在拓展模组
                    -- 没装 / 没探通时会一直失败，表现为"插着的三叉戟永远捡不起来"）
                    local given = false
                    local d, e = TridentMeta(rec)
-- 本机玩家：直接进背包，不走跨脚本（拓展模组没装 / 没探通时那条会一直失败）。
-- 远端玩家：优先用 mcf_players_give 的广播通道，让所有端同时看到这笔入包；
-- 只有该接口不可用时才退回拓展模组的跨脚本交还。
                    if who == LocalPid() or type(mcf_players_give) == "function" then
                        given = TridentGiveLocal(who, d, e)
                    end
                    if not given then given = TridentHandOver(rec, who) end
                    if given then
                        rec.claimed = true
                        rec.claimedBy = who
                        rec.lifeFrames = 0   -- 下一帧到期即销毁（Expire 见到 claimed 不再掉物品）
                    else
                        rec.pickupRetryFrame = now + 25   -- 1 秒后再试
                    end
                    TridentLog(string.format("give id=%s who=%s ok=%s",
                        tostring(rec.id), tostring(who), tostring(given)))
                end
            end
        end
        return
    end
    if rec.returning ~= true then return end
    local ownerPid = tonumber(rec.returnOwner or rec.owner) or 0
    local rec2 = nil
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        rec2 = data.mcfPlayers.byId[tostring(ownerPid)]
    end
    if type(rec2) ~= "table" or tonumber(rec2.x) == nil then return end
    local speed = tonumber(TridentCfg().LoyaltyReturnSpeed) or 26
-- 忠诚等级越高回程越快：每级 +15%，3 级约 1.45 倍。
    local loyaltyLv = math.floor(tonumber(rec.loyalty) or 0)
    if loyaltyLv > 0 then speed = speed * (1 + 0.15 * math.min(3, loyaltyLv)) end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    local dx = tonumber(rec2.x) - (tonumber(rec.x) or 0)
    local dy = tonumber(rec2.y) - (tonumber(rec.y) or 0)
    local len = math.sqrt(dx * dx + dy * dy)
    -- 主人已消失 / 不在同一维度：放弃回收，按普通落地处理
    local ownerDim = math.floor(tonumber(rec2.worldIndex) or 0)
    if ownerDim ~= math.floor(tonumber(rec.dim) or 0) then rec.returning = false; return end
    -- 贴近主人：交还背包（只有发射端做这件事，其它端只销毁射弹）
    if len <= cell * 0.9 then
        if rec.returned ~= true then
            rec.returned = true
            if IsAuthorityFor(ownerPid) then
                local pack = ""
                local d, e = TridentMeta(rec)
                if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
                    pack = MCF_ENCH.Pack(e) or ""
                end
                local payload = string.format("%d|%d|%s", ownerPid,
                    math.floor(tonumber(d) or 0), pack)
-- 直调拓展模组的根入口：SendScriptEvent 的 toSelf 只对调用方自己的脚本生效，
-- 而这里调用方是 _MCF —— 跨脚本交还必须走 CallScript 的本地直调。
                if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
                    MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_enchant"), -1,
                        "MCF_EnchantTridentReturn", { payload }, nil)
                end
            end
        end
        rec.lifeFrames = 0   -- 下一帧到期即销毁
        rec.vx, rec.vy = 0, 0
        return
    end
    rec.resting = false
    rec.vx, rec.vy = dx / len * speed * cell, dy / len * speed * cell
    rec.gravity = 0
    rec.drag = 0
end
-- 三叉戟出手：先读出这一格的附魔与耐久，再扣物品、建射弹、挂字段。
-- 只有发射端会走到这里（右键来自本机输入），落地 / 回飞的生成也只在发射端做。
local function TridentThrow(actor, ctx)
    if PJ == nil or type(PJ.CreateProjectile) ~= "function" then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    local cfg = TridentCfg()
    if CooldownOk(pid, "trident", Num(cfg.ThrowCooldown, 0.6, 0, 30)) ~= true then
        if ctx ~= nil then ctx.handled = true end
        return true
    end
    local slot = MCFActors.SelectedBagSlot(actor)
    local entry = slot and MCFPlayers.Slot(actor, slot)
    if not entry or entry.item ~= "trident" then return false end
    local dur, ench = tonumber(entry.dur), MCF_ENCH.Clone(entry.ench)
    if type(R) ~= "table" or type(R.Sync) ~= "table"
        or type(R.Sync.SubmitShot) ~= "function" then return false end
    if type(PJ.CanCreate) == "function" and PJ.CanCreate() ~= true then return false end
    if ConsumeOne(actor, "trident", slot) ~= true then return false end
    local muzzleX, muzzleY, dirX, dirY, cell = MuzzleAndDir(actor)
    local speed = Num(cfg.ThrowSpeed, 18, 1, 200)
    local frame = 0
    if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    local loyalty = ench and (ench.loyalty or 0) or 0
    local impaling = ench and (ench.impaling or 0) or 0
-- 激流：投掷速度随等级提高，命中端再追加一次突进伤害。
    local riptide = ench and (ench.riptide or 0) or 0
    if riptide > 0 then speed = speed * (1 + 0.10 * math.min(3, riptide)) end
-- ★ 实体由共同发射事件创建（所有端同一帧、同一轨迹）。
--   耐久 / 附魔只有发射端知道：走 spec.extra 只贴在本机那一条记录上（不进载荷）。
    local okShot = MCF_Invoke(R.Sync.SubmitShot, {
        arrow = "trident",
        x = muzzleX, y = muzzleY,
        vx = dirX * speed * cell, vy = dirY * speed * cell,
        owner = pid, team = tonumber(actor.teamId) or 0, dim = dim, charge = 0,
        loyalty = loyalty, impaling = impaling,
        extra = { itemDur = dur, ench = ench },
    })
    if okShot ~= true then
        if type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
            MCF_Invoke(MCFPlayers.AddItem, actor, "trident", 1, dur, ench)
        end
        return false
    end
-- ★ 耐久 / 附魔另走一条短事件写进共同表：发射载荷只有 ~105 字符安全线，
--   而附魔包最长可到几十字符；单独发既不会挤爆载荷，又能让重进端从
--   data 快照恢复同一把三叉戟。
    local shotKey = R.Sync.lastKey
    if shotKey ~= nil and type(R.Sync.SetTridentMeta) == "function" then
        MCF_Invoke(R.Sync.SetTridentMeta, shotKey, dur, ench)
    end
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.Throwable) == "function" then
        MCF_Invoke(Grid.Sound.Throwable, "trident", "throw", muzzleX, muzzleY)
    end
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 射弹注册（arrowOrder 追加在 "arrow" 之后；各端装载顺序一致 → 网络序号一致）
local function RegisterAll()
    if R == nil or type(R.Defs) ~= "table"
        or type(R.Defs.RegisterArrow) ~= "function" then return end
    local cfg = T.Cfg()
    R.Defs.RegisterArrow("ender_pearl", {
        texture = "proj_ender_pearl.png",
        effect = "ender_pearl",   -- 飞行贴图：effects/proj_ender_pearl.lua（不设会回落成箭）
        length = 0.8,
        speed = Num(cfg.Pearl.ThrowSpeed, 30, 1, 200),
        gravity = Num(cfg.Pearl.Gravity, 8, 0, 70),
        drag = Num(cfg.Pearl.Drag, 0.5, 0, 20),  -- 适度衰减，珍珠更压手
        life = Num(cfg.Pearl.Life, 8, 0.05, 60),
        damage = 0, knockback = 0,
        onHitTerrain = PearlHitTerrain,
        onHitPlayer = PearlHitPlayer,
    })
    R.Defs.RegisterArrow("fire_charge", {
        texture = "proj_fire_charge.png",
        effect = "fire_charge",
        length = 0.9,
        hitRadius = 0.45,         -- ★ 命中半径（格）= 视觉宽 0.9 的一半；默认 0.18 太细，
                                  -- 避免“看着砸脸上了却不炸”：判定要跟视觉走
        speed = Num(cfg.FireCharge.ThrowSpeed, 9, 1, 200),
        gravity = Num(cfg.FireCharge.Gravity, 0, 0, 70),   -- 零重力直线飞行（恶魂火球）
        drag = 0,
        life = Num(cfg.FireCharge.Life, 6, 0.05, 60),
        damage = 0, knockback = 0,
        onHitTerrain = FireChargeHit,
        onHitPlayer = FireChargeHit,
    })
    R.Defs.RegisterArrow("wind_charge", {
        texture = "wind_charge/frame_001.png",  -- 动画首帧(飞行贴图走 effect = "wind_charge")
        effect = "wind_charge",
        length = 0.8,
        hitRadius = 0.45,         -- 命中半径 = 视觉宽的一半(火焰弹同口径)
        speed = Num(cfg.WindCharge.ThrowSpeed, 15, 1, 200),
        gravity = Num(cfg.WindCharge.Gravity, 0, 0, 70),  -- 零重力直线飞行(原版口径)
        drag = 0,
        life = Num(cfg.WindCharge.Life, 6, 0.05, 60),
        damage = 0, knockback = 0,
        onHitTerrain = WindChargeHit,
        onHitPlayer = WindChargeHit,
    })
    R.Defs.RegisterArrow("tnt", {
        texture = "proj_tnt.png",
-- ★ 需求：饥饿游戏扔出去的就是"已激活的 TNT" —— 用 tnt_primed 特效
-- （本体 / 白闪交替帧动画），和方块点燃后跳出去的那颗外观一致。
        effect = "tnt_primed",
        length = 0.7,
        hitRadius = 0.35,         -- ★ 命中半径 = 视觉宽 0.7 的一半（默认 0.18 太细）
        rotateToVelocity = false, -- ★ TNT 不随速度转向（贴图顶端恒朝屏幕上；扔出 / 点燃同口径）
        speed = Num(cfg.TNT.ThrowSpeed, 12, 1, 200),
        gravity = Num(cfg.TNT.ThrowGravity, 10, 0, 70),
        drag = 0,
        life = Num(cfg.TNT.Fuse, 2.0, 0.2, 60),  -- 寿命 = 引信：到点即爆（onExpire）
        damage = 0, knockback = 0,
        onHitTerrain = TntHitTerrain,
        onHitPlayer = TntHitPlayer,
        onExpire = TntExpire,
    })
-- ★ 点燃中的 TNT（方块引爆，scripts/explosion.lua 的 E.Prime 生成）：
-- 真实物理 —— 生成时给一个小跳初速（MC 口径"点燃后跳一下"），带重力下落，
-- 落地停留，引信到点在真实位置爆炸（下方方块被炸掉会跟着掉下去）。
-- 各端在 Prime 里各自本地创建同一初态（确定性链），不广播。
    R.Defs.RegisterArrow("tnt_primed", {
        texture = "proj_tnt.png",
        effect = "tnt_primed",    -- 本体/白闪交替帧动画，跟随物理位置
        length = 0.7,
        hitRadius = 0.35,
        rotateToVelocity = false, -- 贴图顶端恒朝屏幕上
        speed = 0.1,              -- 无发射初速（Prime 给小跳）
        gravity = Num(cfg.TNT.ThrowGravity, 10, 0, 70),
        drag = 0,
        life = 30,                -- 上限兜底；真实引信由 Prime 改 rec.lifeFrames
        damage = 0, knockback = 0,
        pierce = true,            -- 碰到人不销毁（配合 onHitPlayer 穿过）
        onHitTerrain = TntHitTerrain,   -- 落地停留，等引信
        onHitPlayer = PrimedTntHitPlayer,
        onExpire = PrimedTntExpire,
    })
    local bmTnt = cfg.BMTNT or {}
    R.Defs.RegisterArrow("bm_tnt", {
        texture = "proj_tnt.png",
        effect = "tnt_primed",
        length = 0.7,
        hitRadius = 0.35,
        rotateToVelocity = false,
        speed = Num(bmTnt.ThrowSpeed, 12, 1, 200),
        gravity = Num(bmTnt.ThrowGravity, 10, 0, 70),
        drag = 0,
        life = Num(bmTnt.ShotLife, 5, 0.2, 60),
        damage = 0, knockback = 0,
        onHitTerrain = BmTntHitTerrain,
        onHitPlayer = BmTntHitPlayer,
        onExpire = BmTntExpire,
    })
    local bmTntShot = cfg.BMTNTShot or {}
    R.Defs.RegisterArrow("bm_tnt_shot", {
        texture = "proj_tnt.png",
        effect = "tnt_primed",
        length = 0.7,
        hitRadius = 0.35,
        rotateToVelocity = false,
        speed = Num(bmTntShot.ThrowSpeed, 12, 1, 200),
        gravity = Num(bmTntShot.ThrowGravity, 10, 0, 70),
        drag = 0,
        life = Num(bmTntShot.ShotLife, 5, 0.2, 60),
        damage = 0, knockback = 0,
        onHitTerrain = BmTntShotHitTerrain,
        onHitPlayer = BmTntShotHitPlayer,
        onExpire = BmTntShotExpire,
    })
    R.Defs.RegisterArrow("bm_tnt_primed", {
        texture = "proj_tnt.png",
        effect = "tnt_primed",
        length = 0.7,
        hitRadius = 0.35,
        rotateToVelocity = false,
        speed = 0.1,
        gravity = Num(bmTnt.ThrowGravity, 10, 0, 70),
        drag = 0,
        life = 30,
        damage = 0, knockback = 0,
        pierce = true,
        onHitTerrain = TntHitTerrain,
        onHitPlayer = PrimedTntHitPlayer,
        onExpire = BmTntPrimedExpire,
    })
    local tri = TridentCfg()
    R.Defs.RegisterArrow("trident", {
        texture = "proj_trident.png",
        effect = "trident",       -- 飞行贴图：effects/proj_trident.lua（侧视整戟，贴图里戟尖朝右）
--  贴图里戟尖朝右（贴图角 0 度），全局偏移是按"箭头朝左（180 度）"标定的，
--  两者差半圈；不补这一项整支戟会反着飞、落地也是戟尾扎进方块。
        angleOffset = 180,
        length = 1.5,             -- 与 proj_trident.lua 的 length 同口径，视觉与判定一致
        hitRadius = 0.30,         -- 命中半径取视觉宽度的一半（侧视戟身不宽）
        speed = Num(tri.ThrowSpeed, 18, 1, 200),
        gravity = Num(tri.ThrowGravity, 12, 0, 70),
        drag = 0,
        life = Num(tri.ThrowLife, 8, 0.05, 60),
        damage = Num(tri.damage, 8, 1, 1000),
        knockback = 3,
        onHitTerrain = TridentHitTerrain,
        onHitPlayer = TridentHitPlayer,
        onHitMob = TridentHitMob,
        onExpire = TridentExpire,
        onStep = TridentStep,
    })
-- ★ 装载自检：这份 spec 是逐字段白名单拼出来的，钩子漏写会静默失效
-- （"代码看着对、游戏里就是不生效"）。装载时打一行，日志里没有这行
-- 就说明跑的还是旧脚本（没重开对局）。
    if type(R.Defs.GetArrow) == "function" then
        local okG, spec = MCF_Invoke(R.Defs.GetArrow, "trident")
        if okG and spec ~= nil then
            TridentLog(string.format(
                "reg ver=tr3 onHitMob=%s onHitTerrain=%s onHitPlayer=%s onStep=%s damage=%s",
                type(spec.onHitMob), type(spec.onHitTerrain), type(spec.onHitPlayer),
                type(spec.onStep), tostring(spec.damage)))
        end
    end
end
RegisterAll()
-- item.use 绑定
-- ctx：{ item=, col=, row=, handled=, cancelled= }；handled = true 表示右键已消费。
-- 手上没货 / 不在该模式投掷 → 返回 false，右键继续走放置/其它逻辑。
local function UseThrow(ctx)
    if type(ctx) ~= "table" or type(ctx.item) ~= "string" then return false end
    local pid = LocalPid()
    if pid == nil then return false end
    local okA, actor = nil, nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    end
    if not okA or type(actor) ~= "table" then return false end
    local cfg = T.Cfg()
    if ctx.item == "ender_pearl" then
        return Throw(actor, ctx, "ender_pearl",
            Num(cfg.Pearl.ThrowSpeed, 30, 1, 200),
            Num(cfg.Pearl.Gravity, 8, 0, 70),
            Num(cfg.Pearl.Life, 8, 0.05, 60),
            Num(cfg.Pearl.Cooldown, 1.0, 0, 30))
    elseif ctx.item == "fire_charge" then
        return Throw(actor, ctx, "fire_charge",
            Num(cfg.FireCharge.ThrowSpeed, 15, 1, 200),
            Num(cfg.FireCharge.Gravity, 2.5, 0, 70),
            Num(cfg.FireCharge.Life, 6, 0.05, 60), 0)
    elseif ctx.item == "wind_charge" then
        return Throw(actor, ctx, "wind_charge",
            Num(cfg.WindCharge.ThrowSpeed, 15, 1, 200),
            Num(cfg.WindCharge.Gravity, 0, 0, 70),
            Num(cfg.WindCharge.Life, 6, 0.05, 60),
            Num(cfg.WindCharge.Cooldown, 0.5, 0, 30))  -- 原版使用冷却 0.5 秒
    elseif ctx.item == "tnt" then
        -- 饥饿游戏：右键扔出点燃的 TNT（模式开关在 config/explosion.lua Ignite.throw）
        -- ★ MCF_Invoke 返回值：第一个是 pcall 成功标志，IgniteAllowed 的结果在第二个
        if type(Grid) ~= "table" or type(Grid.Explosion) ~= "table"
            or type(Grid.Explosion.IgniteAllowed) ~= "function" then
            return false
        end
        local okIgnite, throwAllowed =
            MCF_Invoke(Grid.Explosion.IgniteAllowed, "throw")
        if not okIgnite or throwAllowed ~= true then
            return false
        end
        return Throw(actor, ctx, "tnt",
            Num(cfg.TNT.ThrowSpeed, 12, 1, 200),
            Num(cfg.TNT.ThrowGravity, 10, 0, 70),
            Num(cfg.TNT.Fuse, 2.0, 0.2, 60), 0)
    elseif ctx.item == "trident" then
        return TridentThrow(actor, ctx)
    end
    return false
end
-- 兑换箱：手持右键 = **立刻**兑换成自己的对应经验。
-- ★ 只对 config/experience.lua 的 ChestExchange 里登记的物品生效
-- （chest_iron / chest_gold / chest_diamond / chest_emerald）；
-- 普通储物箱 chest 不在此列 —— 它右键仍然是放置方块 / 打开 27 格容器。
-- ★ 每次右键消耗 1 个，exp 记入 mcfXP / mcfTotalXP，level 直加 data.mcfLevel。
-- 结算走 MCF_BW_AddExp 的共同帧广播：token 全局唯一，多端只结算一次。
-- ★ 先扣再发；广播不可用就把扣掉的还回去，物品不会凭空消失。
local function UseChestExp(ctx)
    if type(ctx) ~= "table" then return false end
    local item = tostring(ctx.item or "")
    if item == "" then return false end
    local ec = (type(Grid) == "table") and Grid.ExpConfig or nil
    if type(ec) ~= "table" or ec.Enabled == false then return false end
    local val = (type(ec.ChestExchange) == "table") and ec.ChestExchange[item] or nil
    if type(val) ~= "table" then return false end
-- 兑换的是床战等级货币：只在床战生效（与 pickup.lua 的拾取分支同口径）
    if type(data) ~= "table" or tostring(data.mcfMode) ~= "bedwars" then return false end
    local exp = math.max(0, math.floor(tonumber(val.exp) or 0))
-- MCF_BW_AddExp 要求 amount > 0：exp 为 0 的配置视为无效，不兑换
    if exp <= 0 then return false end
    local lv = 0
    if ec.LevelGain ~= false then
        lv = math.max(0, math.floor(tonumber(val.level) or 0))
    end
    local pid = LocalPid()
    if pid == nil then return false end
    local okA, actor = nil, nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    end
    if not okA or type(actor) ~= "table" then return false end
    if type(MCF_BW_Send) ~= "function" then return false end
-- 先扣再发（弓 / 火焰弹同口径）：扣失败就当没这个动作，绝不加白经验
    if ConsumeOne(actor, item) ~= true then return false end
-- token 全局单调：重进对局后不会与上一局的 token 撞车（MCF_BW_AddExp 按 token 幂等）
    local seq = math.floor(tonumber(data.mcfBWExpSeq) or 0) + 1
    data.mcfBWExpSeq = seq
    local token = string.format("chx_%d_%d", pid, seq)
    local payload = string.format("%d|%d|%d|%d|%d|%s",
        pid, exp, lv,
        math.floor(tonumber(actor.x) or 0),
        math.floor(tonumber(actor.y) or 0), token)
    local okSend, sent = MCF_Invoke(MCF_BW_Send, "MCF_BW_AddExp", payload)
    if not (okSend and sent == true) then
-- 广播失败：把扣掉的还回去，物品不会丢没
        if type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
            MCF_Invoke(MCFPlayers.AddItem, actor, item, 1)
        end
        return false
    end
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 绑定到统一注册器（owner = 物品名；EmitItem 的 ctx.owner 就是物品名）
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function" then
    MCFRegistry.Bind("ender_pearl", "item.use", UseThrow)
    MCFRegistry.Bind("fire_charge", "item.use", UseThrow)
    MCFRegistry.Bind("wind_charge", "item.use", UseThrow)
    MCFRegistry.Bind("tnt", "item.use", UseThrow)
    MCFRegistry.Bind("trident", "item.use", UseThrow)
-- 兑换箱必须逐个物品名绑定：旧代码写成 "chest_exp"，物品表里没有这个 id，
-- EmitItem 的 owner 过滤永远匹配不到，右键完全没反应。
    MCFRegistry.Bind("chest_iron", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_gold", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_diamond", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_emerald", "item.use", UseChestExp)
end
