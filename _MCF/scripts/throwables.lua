-- scripts/throwables.lua —— 可投掷物品
-- 末影珍珠（ender_pearl）：右键投出，命中地形/人物后把**投掷者**传送到命中点；
-- 火焰弹（fire_charge）：右键丢出，命中位置爆炸（伤害/击退/破坏可配，见爆炸系统）；
-- TNT（tnt）：饥饿游戏右键扔出点燃的 TNT，落地停留，引信到点爆炸。
-- ★ 触发链：input.lua 右键 → MCFRegistry.EmitItem("item.use", 手持物品名)
-- → mcf_effect_bind 绑在这里的回调（ctx.cancelled = true 表示消耗了这次右键）。
-- ★ 飞行与命中：scripts/ranged 射弹系统（RegisterArrow 注册 + BroadcastShot 跨端重演），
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
    cfg.WindCharge = type(c.WindCharge) == "table" and c.WindCharge or {}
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
local function ConsumeOne(actor, item)
    if type(actor) ~= "table" then return false end
    if type(MCFPlayers) ~= "table" then return false end
    local P = MCFPlayers
    local Set = P.SetSlotAndBroadcast
    local slot, count = nil, 0
    if type(P.Slots) == "function" then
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
local function Throw(actor, ctx, arrowId, speed, gravity, life, cooldownSeconds)
    if PJ == nil or type(PJ.CreateProjectile) ~= "function" then return false end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return false end
    if CooldownOk(pid, arrowId, cooldownSeconds) ~= true then
        if ctx ~= nil then ctx.handled = true end  -- 冷却中吞掉这次右键（不往下放方块）
        return true
    end
-- 先扣再飞（弓的口径）：扣失败就当没这个动作
    if ConsumeOne(actor, ctx.item) ~= true then return false end
    local muzzleX, muzzleY, dirX, dirY, cell = MuzzleAndDir(actor)
    local vx, vy = dirX * speed * cell, dirY * speed * cell
    local team = tonumber(actor.teamId) or 0
    local frame = 0
    if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
    local rec = PJ.CreateProjectile(arrowId, muzzleX, muzzleY, vx, vy, pid, team, frame)
    if rec == nil then
-- 射弹没建出来（超上限 / 系统关闭）：把扣掉的还回去
        if type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
            MCF_Invoke(MCFPlayers.AddItem, actor, ctx.item, 1)
        end
        return false
    end
    if R ~= nil and type(R.Sync) == "table"
        and type(R.Sync.BroadcastShot) == "function" then
        MCF_Invoke(R.Sync.BroadcastShot, rec, 0, frame)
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
-- 兑换箱必须逐个物品名绑定：旧代码写成 "chest_exp"，物品表里没有这个 id，
-- EmitItem 的 owner 过滤永远匹配不到，右键完全没反应。
    MCFRegistry.Bind("chest_iron", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_gold", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_diamond", "item.use", UseChestExp)
    MCFRegistry.Bind("chest_emerald", "item.use", UseChestExp)
end
