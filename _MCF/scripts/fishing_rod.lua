-- scripts/fishing_rod.lua —— 钓鱼竿
-- 右键抛出鱼饵（fishing_bobber 投射物）：落地停留（原版式），再次右键收回；
-- 鱼饵勾中玩家后再次右键把对方朝自己拉过来一段距离（原版口径：不掉血纯位移）。
-- ★ 勾射弹（2026-11）：鱼饵碰到点燃 TNT / 火焰弹 / 风弹 / 箭矢等射弹也会勾上
--   （onStep 每帧共享扫描，零新增同步），右键收杆把目标拉向自己 —— 走共同
--   事件 MCF_RodPull（与爆炸破坏同机制），全端同帧 PJ.SetVelocity。
-- ★ 状态全部从共享射弹记录推导，零新增同步协议：
--   抛竿 = PJ.CreateProjectile + R.Sync.SubmitShot（MCF_ArrowShot 共同发射事件）
--   勾中 = onHitPlayer 写 rec.hookedPid + rec.resting（全端确定性物理，同一帧同一结论）
--   收回 / 拉拽 = PJ.Destroy（走既有 MCF_ArrowGone 通道）
--   拉拽 = V.SendHit(pid, 0, "rod", frame, "x:y" 方向向量)——02_survival 的
--          V.OnHit 对 rod 来源单独放行 0 伤害 + 固定拉速。
-- ★ 鱼竿耐久（原版数值 64）：收竿扣 1 / 拉拽扣 3，抛竿不扣；归零销毁。冷却 5 物理帧。
-- ★ 鱼线渲染：T.Draw 每显示帧用引擎 SpawnLine 画一条 z = -200 的线（地形之上）。
--   端点跟随被勾玩家/射弹（本机实时）。同一时刻每根鱼饵只允许存在一条活线：
--   先生成新线拿到句柄，再撤掉上一帧的旧线（同帧无缝交接，不闪也不叠影）；
--   鱼饵消失后由末尾清扫统一回收。引擎没有"改已生成线段端点"的接口，
--   所以运动中的线只能按帧重生 —— 这里刻意保持"每帧恰好一条"的最小开销做法。
Grid = Grid or {}
Grid.Rod = {}
local T = Grid.Rod
local R = MCFModules and MCFModules.ranged or nil
local PJ = R and R.Projectile or nil
-- 配置（现读 + 兜底，热改友好）：config/explosion.lua 的 Rod 段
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
    return type(c.Rod) == "table" and c.Rod or {}
end
-- 本机身份（与 throwables.lua 同口径）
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
local function FrameNow()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
local function UpSign()
    if R ~= nil and type(R.Physics) == "table"
        and type(R.Physics.UpSign) == "function" then
        local ok, v = MCF_Invoke(R.Physics.UpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return 1
end
local function CellSize()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    return cell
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
-- 坐标可用性：非 nil 且非 NaN（引擎数值偶发 nan，画线 / 贴人前都要过滤）
local function IsFinite(x, y)
    return x ~= nil and y ~= nil and x == x and y == y
end
-- 音效捷径（ Throwable 名 = 道具名，action = throw / hook / reel ）
local function Sfx(action, x, y)
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.Throwable) == "function" then
        MCF_Invoke(Grid.Sound.Throwable, "fishing_rod", action,
            tonumber(x) or 0, tonumber(y) or 0)
    end
end
-- 玩家身体位置：优先本端实时 actor（与爆炸的 live 口径一致），
-- 回退共同记录；拿不到返回 nil。upShift = 在脚底 y 上加的偏移（世界单位）。
local function BodyPosOf(pid, upShift)
    pid = tonumber(pid)
    if pid == nil then return nil, nil end
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
        if okA and type(actor) == "table" then
            local ax, ay = tonumber(actor.x), tonumber(actor.y)
            if IsFinite(ax, ay) then return ax, ay + (upShift or 0) end
        end
    end
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        local r = data.mcfPlayers.byId[tostring(pid)]
        if type(r) == "table" then
            local rx, ry = tonumber(r.x), tonumber(r.y)
            if IsFinite(rx, ry) then return rx, ry + (upShift or 0) end
        end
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
-- 本机冷却（与 throwables.lua 同口径：键 = pid|item，帧计数，只存本机状态）
-- ★ 单位是**物理帧**（25 帧 = 1 秒）：Ready 只读检查，Arm 成功后才起表 ——
-- 动作失败（射弹系统不可用等）不白白吞掉一次操作机会。
local cooldowns = {}
local function CooldownReady(pid, key, frames)
    frames = math.floor(tonumber(frames) or 0)
    if frames <= 0 then return true end
    local readyAt = cooldowns[tostring(pid) .. "|" .. tostring(key)] or 0
    return FrameNow() >= readyAt
end
local function ArmCooldown(pid, key, frames)
    frames = math.floor(tonumber(frames) or 0)
    if frames <= 0 then return end
    cooldowns[tostring(pid) .. "|" .. tostring(key)] = FrameNow() + frames
end
-- 找某个玩家手里的活性鱼饵（从共享射弹记录推导，全端一致）
function T.FindBobber(pid)
    if PJ == nil or type(PJ.LiveIds) ~= "function" then return nil end
    pid = tonumber(pid)
    if pid == nil then return nil end
    local ids = PJ.LiveIds()
    for i = 1, #ids do
        local rec = PJ.Get(ids[i])
        if type(rec) == "table" and rec.arrow == "fishing_bobber"
            and tonumber(rec.owner) == pid then
            return rec
        end
    end
    return nil
end
function T.HasActiveBobber(pid)
    return T.FindBobber(pid) ~= nil
end
-- 手持贴图名：鱼饵在飞 / 已勾中 → 抛竿态贴图（rig/actor/03_animation.lua 每帧问）
function T.HoldItemFor(pid, item)
    if item ~= "fishing_rod" then return item end
    if T.HasActiveBobber(pid) == true then return "fishing_rod_cast" end
    return item
end
-- 命中钩子 ---------------------------------------------------------------
-- 落地停留（原版式）：速度清零 + resting（跳过积分与碰撞，只等寿命 / 收回）
local function BobberHitTerrain(rec, col, row)
    if rec ~= nil then
        rec.vx, rec.vy = 0, 0
        rec.resting = true
    end
    return "rest"
end
-- 勾中玩家：记下目标（全端同一帧写入同一结论），鱼饵停在被勾位置；
-- pierce = true 防止命中后销毁；resting = true 冻结共享位置（视觉端点在
-- 绘制层跟随目标，见 HookedBobberPos / T.Draw）。零伤害投射物可勾队友，
-- owner 永不自勾（与珍珠 / 火焰弹同一口径，见 ranged/04_collision.lua）。
-- ★ 死亡目标不勾（与近战 V.TargetAlive 同语义）：尸体挂线没有意义，
-- 而且拉拽包会在命中包装器被死亡门静默丢弃（actions_sync 的 tvitals.dead），
-- 表现就是"勾住了却拉不动"。
local function BobberHitPlayer(rec, hit, frame)
    if rec ~= nil and type(hit) == "table" then
        local pid = tonumber(hit.pid)
        if pid ~= nil and pid ~= tonumber(rec.owner) then
            local V = MCFPlayers and MCFPlayers.Vitals or nil
            if V ~= nil and type(V.TargetAlive) == "function"
                and V.TargetAlive(pid) ~= true then
                return false  -- 尸体：不勾，鱼饵按普通命中销毁
            end
            rec.hookedPid = pid
            rec.vx, rec.vy = 0, 0
            rec.resting = true
            rec.pierce = true
            Sfx("hook", tonumber(hit.x) or rec.x, tonumber(hit.y) or rec.y)
            return true
        end
    end
    return false  -- 未处理：走默认管线（damage = 0 无事发生，命中销毁）
end
local function BobberExpire(rec, frame)
    return true  -- 寿命到点直接消失（勾中态也一样，鱼线随之消失）
end
-- ★ 每帧共享扫描（ranged/03_physics 的 onStep 钩子，resting 态也会跑）：
-- 需求"鱼竿也可以钓起点燃 TNT / 火焰弹 / 风弹之类的射弹"。
-- 全端确定性：同一物理帧、同一份共享射弹位置 → 同一帧写出同一结论，
-- 不走任何事件。① 已勾射弹：逐帧贴到目标位置（鱼线 / 鱼饵视觉跟着飞），
-- 目标没了（爆炸 / 超时 / 被收回）就松钩，鱼饵原地停留；
-- ② 未勾：扫一遍活性射弹，距离 ≤ HookProjRadius（格）就勾上。
-- 不勾：别的鱼饵（fishing_bobber）、已勾玩家的鱼饵、**已被别的鱼饵勾走**的
-- 射弹（hookedByBobberId 有效 = 别竿先到先得；标记失效会自动愈合，见下）；
-- 自己的射弹可以勾（钓回自己扔的 TNT 是合理玩法）。勾中射弹音效与勾玩家同款。
local function BobberStep(rec, frame)
    if rec == nil or PJ == nil or type(PJ.LiveIds) ~= "function" then return end
    if rec.hookedPid ~= nil then return end   -- 已勾玩家：鱼线端点在玩家身上，不再勾射弹
    local hooked = tonumber(rec.hookedProjId)
    if hooked ~= nil then
        local target = (type(PJ.Get) == "function") and PJ.Get(hooked) or nil
        if target == nil then
            rec.hookedProjId = nil   -- 目标没了：松钩，鱼饵停在最后贴的位置
        else
            rec.x, rec.y = target.x, target.y   -- 贴着目标飞（共享位置）
        end
        return
    end
    local ids = PJ.LiveIds()
-- 场上只有自己一颗射弹时没有可勾目标，直接跳过扫描
    local n = #ids
    if n == 1 and ids[1] == rec.id then return end
    local radius = Num(T.Cfg().HookProjRadius, 0.6, 0.1, 4) * CellSize()
    local r2 = radius * radius
    for i = 1, n do
        local id = ids[i]
        if id ~= rec.id then
            local other = PJ.Get(id)
            if type(other) == "table" and other.arrow ~= "fishing_bobber"
                and other.hookedPid == nil then
-- 先到先得：检查别的鱼饵留下的勾取标记。标记指向的鱼饵已不存在、
-- 或它已经改勾了别的东西 → 陈旧标记，当场愈合（清掉）再参与竞争；
-- 标记仍有效 → 这颗射弹归别的鱼饵，本竿跳过。所有端按同一顺序跑
-- 同一段扫描，所以"谁先勾到"全端同帧同结论。
                local claimant = tonumber(other.hookedByBobberId)
                if claimant ~= nil then
                    local cb = (type(PJ.Get) == "function") and PJ.Get(claimant) or nil
                    if cb == nil or tonumber(cb.hookedProjId) ~= id then
                        other.hookedByBobberId = nil
                        claimant = nil
                    end
                end
                if claimant == nil then
                    local dx = (tonumber(other.x) or 0) - (tonumber(rec.x) or 0)
                    local dy = (tonumber(other.y) or 0) - (tonumber(rec.y) or 0)
                    if dx * dx + dy * dy <= r2 then
                        rec.hookedProjId = id
                        other.hookedByBobberId = rec.id   -- 勾取标记（先到先得凭据）
                        rec.vx, rec.vy = 0, 0
                        rec.resting = true
                        Sfx("hook", tonumber(rec.x) or 0, tonumber(rec.y) or 0)
                        return
                    end
                end
            end
        end
    end
end
-- 射弹注册（追加在 throwables.lua 注册之后；各端装载顺序一致 → 网络序号一致）
local function RegisterAll()
    if R == nil or type(R.Defs) ~= "table"
        or type(R.Defs.RegisterArrow) ~= "function" then return end
    local cfg = T.Cfg()
    R.Defs.RegisterArrow("fishing_bobber", {
        texture = "proj_fishing_hook.png",
        effect = "fishing_bobber",
        length = 0.45,
        hitRadius = 0.3,          -- 勾中判定半径（格）：略宽于视觉，贴身能勾到
        rotateToVelocity = false, -- 贴图恒正（鱼钩朝上，与原版浮漂观感一致）
        speed = Num(cfg.ThrowSpeed, 22, 1, 200),
        gravity = Num(cfg.Gravity, 10, 0, 70),
        drag = Num(cfg.Drag, 0.5, 0, 20),
        life = Num(cfg.Life, 10, 0.5, 60),
        damage = 0, knockback = 0,
        onHitTerrain = BobberHitTerrain,
        onHitPlayer = BobberHitPlayer,
        onExpire = BobberExpire,
        onStep = BobberStep,      -- 射弹勾取扫描（每帧，resting 也跑）
    })
end
RegisterAll()
-- 勾中端点（本机表现层）：优先勾住的射弹共享位置，再本端实时身体（胸口高度
-- = 脚底 + 0.9 格），最后回退共同记录。拿不到返回 nil（回落鱼饵自身位置）。
function T.HookedBobberPos(rec)
    if rec == nil then return nil, nil end
    local hookId = tonumber(rec.hookedProjId)
    if hookId ~= nil and PJ ~= nil and type(PJ.Get) == "function" then
        local target = PJ.Get(hookId)
        if type(target) == "table" then
            local hx, hy = tonumber(target.x), tonumber(target.y)
            if IsFinite(hx, hy) then
                return hx, hy   -- BobberStep 每帧把鱼饵贴上目标，这里读实况，
            end                 -- 目标刚销毁的瞬间鱼线也不会甩到旧点
        end
    end
    local pid = tonumber(rec.hookedPid)
    if pid ~= nil then
        local bx, by = BodyPosOf(pid, CellSize() * 0.9 * UpSign())
        if bx ~= nil then return bx, by end
    end
    return nil, nil
end
-- 竿手位置（本机表现层）：鱼线起点 = 手持鱼竿的**竿尖**。
-- ★ rig 每帧写下手持件贴图中心的最终世界位置与"贴图顶端朝哪"的向量，
-- 有两条等价通道（03_animation.lua 同一帧双写）：
--   ① actor 对象字段 holdWorldX/Y/UX/UY（已含朝向 / 镜像修正）
--   ② 模块级注册表 MCFModules.actor_rig.HoldAnchorById[actor.id]
-- 竿尖在贴图空间相对中心的偏移实测为 (+55px 右, +56px 上)（128 画布，
-- 收竿 / 抛竿两张同形），换算到世界：偏移 × (贴图长度格 × cell / 128)。
-- ★ 竿尖 x 偏移按朝向**取反**（dxTex = −TIP_PX_X × facing，2026-11 两轮实测标定）：
--   朝左 +55 ✓（用户确认正确）；朝右 +55 ✗ 悬在手上偏上、−55 ✓。
--   镜像对称性推导：左 = +55×R+56×U（R=(uy,−ux)）；把整幅画面镜像后
--   右的正确解恰好落在 dxTex = −55 —— 与两轮观测完全吻合。
--   （初版 +55×facing 是左右互换的：左 −55 错、右 +55 错。）
local TIP_PX_X, TIP_PX_Y = 55, 56    -- 竿尖像素偏移（右, 上），量自 128px 贴图
local HOLD_LENGTH_CELLS = 0.75       -- 与 effects/tool_fishing_rod.lua 的 length 一致
-- 锚点解析：返回 { x=, y=, ux=, uy=, item=, source= } 或 nil
local function ResolveAnchor(actor)
    if type(actor) ~= "table" then return nil end
-- ① actor 对象字段（rig 内部 self 与 ActorOf 返回同一张表时走这条）
    local ax0 = tonumber(actor.holdWorldX)
    local ay0 = tonumber(actor.holdWorldY)
    if IsFinite(ax0, ay0) then
        return {
            x = ax0, y = ay0,
            ux = tonumber(actor.holdWorldUX),
            uy = tonumber(actor.holdWorldUY),
            item = type(actor.holdItem) == "string" and actor.holdItem or nil,
            source = "actor",
        }
    end
-- ② 模块级注册表（键 = rig 人物 id；ghost 没有 id，回落 playerId ——
-- 与 03_animation.lua 的写入侧同口径，nil 键会把 ApplyPose 打断）
    local rigMod = MCFModules and MCFModules.actor_rig or nil
    local reg = rigMod and rigMod.HoldAnchorById or nil
    local aid = tonumber(actor.id) or tonumber(actor.playerId)
    if type(reg) == "table" and aid ~= nil then
        local entry = reg[aid]
        if type(entry) == "table" then
            local ex, ey = tonumber(entry.x), tonumber(entry.y)
            if IsFinite(ex, ey) then
                return {
                    x = ex, y = ey,
                    ux = tonumber(entry.ux),
                    uy = tonumber(entry.uy),
                    item = type(entry.item) == "string" and entry.item or nil,
                    source = "registry",
                }
            end
        end
    end
    return nil
end
-- 竿尖世界坐标（纯几何，标定值集中在上面两个常量）：
-- 贴图"右"方向 = 顶端向量顺时针转 90°：R = (uy, -ux)
-- dxTex = −TIP_PX_X × facing（标定依据见上方注释块）
local function TipFromAnchor(anchor, facing, cell)
    local ux = tonumber(anchor.ux) or 0
    local uy = tonumber(anchor.uy) or 1
    if ux ~= ux then ux = 0 end
    if uy ~= uy then uy = 1 end
    local dxTex = -TIP_PX_X * facing
    local perPx = HOLD_LENGTH_CELLS * cell / 128
    return anchor.x + (uy * dxTex + ux * TIP_PX_Y) * perPx,
           anchor.y + (-ux * dxTex + uy * TIP_PX_Y) * perPx
end
local lastAnchorLogFrame = 0
local lastTipLogFrame = 0
local function RodTipOf(pid, towardX)
    local cell = CellSize()
    local up = UpSign()
    local x, y, face = nil, nil, nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
        if okA and type(actor) == "table" then
            local anchor = ResolveAnchor(actor)
            if anchor ~= nil then
-- 手里还是鱼竿才沿贴图对角线找竿尖；切了别的物品就用贴图中心
                local held = anchor.item or ""
                if held == "" and type(MCFActors) == "table"
                    and type(MCFActors.HeldItemName) == "function" then
                    local okN, nm = MCF_Invoke(MCFActors.HeldItemName, actor)
                    if okN and type(nm) == "string" then held = nm end
                end
                if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
                    local now0 = FrameNow()
                    if now0 - lastAnchorLogFrame >= 25 then
                        lastAnchorLogFrame = now0
                        MCF_Invoke(LogToFile, string.format(
                            "[MCF:KB] ROD line anchor=%s item=%s",
                            tostring(anchor.source), tostring(held)))
                    end
                end
                if held == "fishing_rod" or held == "fishing_rod_cast" then
                    local facing = (tonumber(actor.facing) == -1) and -1 or 1
                    local tipX, tipY = TipFromAnchor(anchor, facing, cell)
                    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
                        local now1 = FrameNow()
                        if now1 - lastTipLogFrame >= 25 then
                            lastTipLogFrame = now1
                            MCF_Invoke(LogToFile, string.format(
                                "[MCF:KB] ROD tip anchor=(%.2f,%.2f) u=(%.3f,%.3f) tip=(%.2f,%.2f)",
                                anchor.x, anchor.y,
                                tonumber(anchor.ux) or 0, tonumber(anchor.uy) or 1,
                                tipX, tipY))
                        end
                    end
                    return tipX, tipY
                end
                return anchor.x, anchor.y
            end
            x, y = tonumber(actor.x), tonumber(actor.y)
            face = tonumber(actor.facing)
        end
    end
    if x == nil then
        x, y = BodyPosOf(pid, 0)
    end
    if x == nil or y == nil then return nil, nil end
    if face ~= 1 and face ~= -1 then
-- 没有朝向就按鱼饵方位：线从身体一侧伸出去
        if towardX ~= nil then face = (towardX >= x) and 1 or -1
        else face = 1 end
    end
    return x + face * cell * 0.4, y + up * cell * 1.3
end
-- 鱼线绘制（每显示帧调用，见 scripts/api/03_restore.lua OnDrawFrame）
-- 机制：每根鱼饵同时只留**一条**活线 —— 每帧先 SpawnLine 新线拿到句柄，
-- 再 Cancel 上一帧的旧线（同帧无缝交接：先建后撤，任何时刻屏上都恰好一条，
-- 不会闪帧也不会叠影）。鱼饵消失后由末尾清扫统一回收句柄。
-- 引擎侧没有"改已生成线段端点"的接口（SetEffectPosition/Direction 对线
-- 无效），所以运动中的线只能按帧重生；句柄表 = 射弹 id -> 本机线特效句柄。
local lineHandles = {}   -- 射弹 id -> 本机线特效句柄
local function DiscardLine(fxId)
    if fxId == nil then return end
    if type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, fxId)
    elseif type(DisableEffect) == "function" then
        MCF_Invoke(DisableEffect, fxId)
    end
end
local function LineColour()
    local Lines = Grid.Lines
    if type(Lines) ~= "table" or type(Lines.MakeColour) ~= "function" then
        return nil
    end
    local c = T.Cfg().LineColour
    if type(c) ~= "table" then
        c = { r = 245, g = 245, b = 245, a = 210 }
    end
    return Lines.MakeColour(c)
end
function T.Draw(timeDelta)
    if PJ == nil or type(PJ.LiveIds) ~= "function" then return end
    if type(SpawnLine) ~= "function" then return end
    local colour = LineColour()
    if colour == nil then return end
    local ids = PJ.LiveIds()
    local alive = {}
    for i = 1, #ids do
        local id = ids[i]
        local rec = PJ.Get(id)
        if type(rec) == "table" and rec.arrow == "fishing_bobber" then
            alive[id] = true
            local ex, ey = nil, nil
            if rec.hookedPid ~= nil or rec.hookedProjId ~= nil then
                ex, ey = T.HookedBobberPos(rec)
            end
            if ex == nil then
                ex, ey = tonumber(rec.x), tonumber(rec.y)
            end
            local hx, hy = RodTipOf(tonumber(rec.owner), ex)
            if IsFinite(hx, hy) and IsFinite(ex, ey) then
-- 先建新线再撤旧线：同一帧内无缝交接，不闪也不叠
                local okS, newId = MCF_Invoke(SpawnLine,
                    { x = hx, y = hy, z = -200 },
                    { x = ex, y = ey, z = -200 },
                    colour, 0.5)
                local oldId = lineHandles[id]
                if okS and newId ~= nil and newId > 0 then
                    lineHandles[id] = newId
                    if oldId ~= nil and oldId ~= newId then
                        DiscardLine(oldId)
                    end
                end
            end
        end
    end
-- 兜底回收：鱼饵没了（收回 / 超时 / 换局），线也跟着撤
    for id, fxId in pairs(lineHandles) do
        if alive[id] ~= true then
            DiscardLine(fxId)
            lineHandles[id] = nil
        end
    end
end
-- 右键状态机 -------------------------------------------------------------
-- 抛竿：不消耗物品（鱼竿是工具），**由共同发射事件在所有端建鱼饵**
-- （见 ranged/07_sync.lua：本地先建再广播会让各端的鱼饵出生帧/位置各不相同）。
local function CastRod(actor, pid, ctx, cfg)
    if PJ == nil or type(PJ.CreateProjectile) ~= "function" then return false end
    if R == nil or type(R.Sync) ~= "table" or type(R.Sync.SubmitShot) ~= "function" then
        return false
    end
-- 上限预检：建不出鱼饵就当这次右键没发生（不吞输入）
    if type(PJ.CanCreate) == "function" and PJ.CanCreate() ~= true then return false end
    local speed = Num(cfg.ThrowSpeed, 22, 1, 200)
    local muzzleX, muzzleY, dirX, dirY, cell = MuzzleAndDir(actor)
    local vx, vy = dirX * speed * cell, dirY * speed * cell
    local team = tonumber(actor.teamId) or 0
    local frame = FrameNow()
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    local okShot = MCF_Invoke(R.Sync.SubmitShot, {
        arrow = "fishing_bobber",
        x = muzzleX, y = muzzleY, vx = vx, vy = vy,
        owner = pid, team = team, dim = dim, charge = 0,
    })
    if okShot ~= true then return false end
    Sfx("throw", muzzleX, muzzleY)
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 收回：鱼饵消失（勾中态也会先走到这里——拉拽先结算再销毁）
local function ReelIn(ctx, bobber, playSound)
    if PJ == nil or type(PJ.Destroy) ~= "function" then return false end
    if bobber == nil then return false end
    PJ.Destroy(bobber.id, 2)
    if playSound == true then
        Sfx("reel", tonumber(bobber.x) or 0, tonumber(bobber.y) or 0)
    end
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 拉拽力度分配（拉玩家 / 拉射弹共用）：竖直份额 PullUpShare（向上），
-- 水平份额 PullHorizontalShare（朝施法者；两轮 +80% 后 = 0.648）。
-- 两个份额独立配置，向量长度 ≤ 1 时接收端不会被归一化破坏比例。
local function PullShares(cfg)
    return Num(cfg.PullUpShare, 0.8, 0, 1),
           Num(cfg.PullHorizontalShare, 0.648, 0, 1)
end
-- 拉玩家：方向按"力分配"编码 —— kbText = (±hShare):(upShare)，
-- 水平分量只留朝施法者的符号与份额，竖直分量固定向上。
-- 接收端（02_survival 的 rod 分支）按 PullDistance 把总位移换算成两个通道
-- （速度 / 抬升）。
local function PullHooked(actor, pid, ctx, bobber, cfg)
    local targetPid = tonumber(bobber.hookedPid)
    if targetPid == nil then return ReelIn(ctx, bobber, true) end
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if not IsFinite(ax, ay) then return ReelIn(ctx, bobber, true) end
-- 目标已死（勾中后被打死 / 勾到尸体）：拉拽包会被命中包装器的死亡门
-- 静默丢弃（actions_sync 的 tvitals.dead 检查），直接收回，不发空包。
    local V = MCFPlayers and MCFPlayers.Vitals or nil
    if V ~= nil and type(V.TargetAlive) == "function"
        and V.TargetAlive(targetPid) ~= true then
        if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF:KB] ROD pull skip: target %d not alive", targetPid))
        end
        return ReelIn(ctx, bobber, true)
    end
    local tx, ty = T.HookedBobberPos(bobber)
    if tx == nil then
-- 目标没了（下线 / 记录被清）：只收回
        return ReelIn(ctx, bobber, true)
    end
    if V == nil or type(V.SendHit) ~= "function" then
        return ReelIn(ctx, bobber, true)
    end
    local upShare, hShare = PullShares(cfg)
    local sx = ((ax - tx) >= 0) and 1 or -1
    local kbText = string.format("%.3f:%.3f", hShare * sx, upShare)
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:KB] ROD pull target=%d dir=%s", targetPid, kbText))
    end
    MCF_Invoke(V.SendHit, targetPid, 0, "rod", FrameNow(), kbText)
    Sfx("reel", tonumber(bobber.x) or 0, tonumber(bobber.y) or 0)
    return ReelIn(ctx, bobber, false)  -- 声音已在上面播过，不重复
end
-- ★ 拉射弹（勾住点燃 TNT / 火焰弹 / 风弹 / 箭矢后右键）：与拉玩家同一套
-- "力分配"，但射弹没有 vitals / SendHit 管线 —— 直接改共享射弹速度。
-- 跨端通道 = 共同事件 MCF_RodPull（与爆炸破坏 MCF_ExplosionDestruct 同机制）：
-- 发起端把最终速度（格/秒）编进 payload，经 Grid.Api 发件箱在框架物理帧发出，
-- 全端（含发起端自身的回环）在事件帧用同一组数执行 PJ.SetVelocity。
-- 发起端**不**本地预执行 —— 回环必然送达，预执行会双份。
-- payload = "serial|pid|targetId|vx|vy"（vx 带符号朝施法者，vy 恒向上）。
local pullSerial = 0
local function PullHookedProj(actor, pid, ctx, bobber, cfg)
    local targetId = tonumber(bobber.hookedProjId)
    if targetId == nil then return ReelIn(ctx, bobber, true) end
    local target = (PJ ~= nil and type(PJ.Get) == "function") and PJ.Get(targetId) or nil
    if target == nil then return ReelIn(ctx, bobber, true) end
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    local tx, ty = tonumber(target.x), tonumber(target.y)
    if not IsFinite(ax, ay) or not IsFinite(tx, ty) then
        return ReelIn(ctx, bobber, true)
    end
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table"
        or type(Grid.Api.SendEventLater) ~= "function" then
        return ReelIn(ctx, bobber, true)   -- 发件箱不可用：只收回不拉
    end
    local upShare, hShare = PullShares(cfg)
    local speed = Num(cfg.PullProjSpeed, 16, 1, 100)
    local sx = ((ax - tx) >= 0) and 1 or -1
    local vx = sx * hShare * speed
    local vy = upShare * speed
    pullSerial = pullSerial + 1
    local payload = tostring(pullSerial) .. "|" .. tostring(math.floor(pid)) .. "|"
        .. tostring(Blocks.viewDim or 0) .. "|"
        .. tostring(targetId) .. "|" .. string.format("%.3f", vx) .. "|"
        .. string.format("%.3f", vy)
    Grid.Api.SendEventLater("MCF_RodPull", payload, MCF_Target("_mcf"))
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:KB] ROD pull proj target=%d v=(%.2f,%.2f) serial=%d",
            targetId, vx, vy, pullSerial))
    end
    Sfx("reel", tonumber(bobber.x) or 0, tonumber(bobber.y) or 0)
    return ReelIn(ctx, bobber, false)  -- 声音已在上面播过，不重复
end
-- 扣一件手持鱼竿的耐久（本机预测写，随物品事务同步各端）；
-- 无耐久定义的物品自动跳过。amount 按动作给：收竿 1 / 拉拽 3（原版口径）。
local function DamageHeldRod(actor, amount)
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.DamageSlotDur) ~= "function" then
        return false
    end
    local slot = nil  -- 手持格对应的背包槽号
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local ok, s = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if ok and type(s) == "number" then slot = math.floor(s) end
    end
    if slot == nil then return false end
    return MCF_Invoke(MCFPlayers.DamageSlotDur, actor, slot, amount) == true
end
-- item.use 入口（MCFRegistry.Bind("fishing_rod", "item.use", UseRod)）
-- ctx：{ item=, col=, row=, handled=, cancelled= }；handled = true 表示右键已消费。
-- 冷却覆盖抛竿 / 收竿 / 拉拽（需求 5 物理帧 = 0.2 秒）：冷却中吞掉这次右键；
-- 动作**成功**后才重新起表，失败（射弹系统不可用等）不消耗操作机会。
local function UseRod(ctx)
    if type(ctx) ~= "table" or ctx.item ~= "fishing_rod" then return false end
    local pid = LocalPid()
    if pid == nil then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.ActorOf) ~= "function" then
        return false
    end
    local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    if not okA or type(actor) ~= "table" then return false end
    local cfg = T.Cfg()
    local cooldown = Num(cfg.CooldownFrames, 5, 0, 600)
    if CooldownReady(pid, "fishing_rod", cooldown) ~= true then
        ctx.handled = true
        return true
    end
    local bobber = T.FindBobber(pid)
    local done = false
    if bobber == nil then
        done = CastRod(actor, pid, ctx, cfg)
    elseif bobber.hookedPid ~= nil then
        done = PullHooked(actor, pid, ctx, bobber, cfg)
    elseif bobber.hookedProjId ~= nil then
        done = PullHookedProj(actor, pid, ctx, bobber, cfg)
    else
-- 静置够久才结算渔获；没到咬钩窗口仍然只是普通收线。
        if T.TryCatch(actor, pid, bobber, cfg) == true then
            done = ReelIn(ctx, bobber, false)
        else
            done = ReelIn(ctx, bobber, true)
        end
    end
    if done == true then
        ArmCooldown(pid, "fishing_rod", cooldown)
-- 鱼竿耐久（原版口径）：收竿扣 1、拉拽扣 3，抛竿不扣
        if bobber ~= nil then
            local rodCost = (bobber.hookedPid ~= nil or bobber.hookedProjId ~= nil) and 3 or 1
            DamageHeldRod(actor, rodCost)
        end
    end
    return done
end
-- MCF_RodPull 共同事件入口（script/02_world_api.lua 转进来）：
-- params = "serial|pid|dim|targetId|vx|vy"（格/秒）。全端同帧执行：
-- 目标射弹速度置位 + 苏醒（resting 解除）。发起端的回环靠 (pid, serial)
-- 250 帧窗口去重；vy 按世界纵轴符号换算（倒置地图也能朝"上"拉）。
local pullSeen = {}   -- "pid:serial" -> 应用时的 frame
local PULL_DEDUP_WINDOW = 250
-- 钓鱼收获：lure 缩短等待，luck_of_the_sea 提高宝藏概率。
-- MCF 没有独立的水体判定/鱼群实体，这里用"浮标静置时间"作为咬钩窗口：
-- 静置达到 (50 - 10*lure) 帧后收竿，才可能获得渔获；否则只是普通收线。
local CATCH_FISH = { "cod", "salmon", "tropical_fish", "pufferfish" }
local CATCH_TREASURE = { "emerald", "bow", "book", "fishing_rod" }
local function RodEnch(actor)
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.Slot) ~= "function" then return nil end
    local slot = nil
    if type(MCFActors) == "table" and type(MCFActors.SelectedBagSlot) == "function" then
        local okS, v = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
        if okS then slot = v end
    end
    if slot == nil then return nil end
    local entry = MCFPlayers.Slot(actor, slot)
    if type(entry) ~= "table" then return nil end
    local e = entry.ench
    if type(e) == "string" and type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function" then
        e = MCF_ENCH.Unpack(e)
    end
    return type(e) == "table" and e or nil
end
local function RodPick(list, lo, hi)
    if type(GetRandomIntegerLocal) ~= "function" then return list[lo] end
    local ok, v = MCF_Invoke(GetRandomIntegerLocal, lo, hi)
    if ok and type(v) == "number" and v == v then
        return list[math.max(lo, math.min(hi, math.floor(v)))]
    end
    return list[lo]
end
function T.TryCatch(actor, pid, bobber, cfg)
    if bobber == nil or bobber.resting ~= true then return false end
    if bobber.hookedPid ~= nil or bobber.hookedProjId ~= nil then return false end
    local born = tonumber(bobber.born) or 0
    local waited = FrameNow() - born
    local ench = RodEnch(actor) or {}
    local lureLv = math.floor(tonumber(ench.lure) or 0)
    if lureLv < 0 then lureLv = 0 elseif lureLv > 3 then lureLv = 3 end
    local luckLv = math.floor(tonumber(ench.luck_of_the_sea) or 0)
    if luckLv < 0 then luckLv = 0 elseif luckLv > 3 then luckLv = 3 end
    local waitFrames = math.max(10, 50 - 10 * lureLv)
    if waited < waitFrames then return false end
-- 宝藏概率：基础 6%，每级 +3%，封顶 18%；其余为鱼。
    local treasureChance = math.min(0.18, 0.06 + 0.03 * luckLv)
    local roll = 0.5
    if type(GetRandomFloatLocal) == "function" then
        local okR, rv = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if okR and type(rv) == "number" and rv == rv then roll = rv end
    end
    local item
    if roll < treasureChance then
        item = RodPick(CATCH_TREASURE, 1, #CATCH_TREASURE)
    else
        item = RodPick(CATCH_FISH, 1, #CATCH_FISH)
    end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.AddItem) ~= "function" then return false end
    local okAdd, added = MCF_Invoke(MCFPlayers.AddItem, actor, item, 1, nil, nil, true)
    if not okAdd or (tonumber(added) or 0) <= 0 then return false end
    if type(Grid) == "table" and type(Grid.Sound) == "table"
        and type(Grid.Sound.World) == "function" then
        MCF_Invoke(Grid.Sound.World, "xpCollect", bobber.x, bobber.y, 0)
    end
    return true
end
function T.OnPullShared(params)
    if type(params) ~= "string" then return false end
    local sS, pS, dS, tS, vxS, vyS = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if sS == nil then
-- 旧格式 "serial|pid|targetId|vx|vy"：没有维度，按主世界处理
        sS, pS, tS, vxS, vyS = params:match(
            "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        dS = "0"
    end
    local serial = tonumber(sS)
    local pid = tonumber(pS)
    local dim = math.floor(tonumber(dS) or 0)
    local targetId = tonumber(tS)
    local vx = tonumber(vxS)
    local vy = tonumber(vyS)
    if serial == nil or pid == nil or targetId == nil
        or vx == nil or vy == nil or vx ~= vx or vy ~= vy then return false end
    if PJ == nil or type(PJ.SetVelocity) ~= "function" then return false end
    local frame = FrameNow()
    local key = tostring(math.floor(pid)) .. ":" .. tostring(math.floor(serial))
    if pullSeen[key] ~= nil and frame - pullSeen[key] < PULL_DEDUP_WINDOW then
        return true   -- 回环 / 引擎重发：只应用一次
    end
    pullSeen[key] = frame
-- 去重表定期清陈账（窗口之外的键都没用了）
    if frame % PULL_DEDUP_WINDOW == 0 then
        for k, f in pairs(pullSeen) do
            if frame - f >= PULL_DEDUP_WINDOW then pullSeen[k] = nil end
        end
    end
    local cell = CellSize()
    local ok = PJ.SetVelocity(targetId, vx * cell, vy * cell * UpSign())
    if ok == true and type(PJ.Get) == "function" then
        local target = PJ.Get(targetId)
        if type(target) == "table" then target.resting = false end
    end
    if MCF_KB_DEBUG == true and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF:KB] ROD pull apply target=%d v=(%.2f,%.2f) ok=%s",
            targetId, vx, vy, tostring(ok)))
    end
    return ok == true
end
-- 绑定 + 给 ranged 绘制层挂勾中端点回调（05_draw.lua 每帧现查，不硬依赖）
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function" then
    MCFRegistry.Bind("fishing_rod", "item.use", UseRod)
end
if R ~= nil then
    R.Fishing = {
        HookedBobberPos = T.HookedBobberPos,
        HasActiveBobber = T.HasActiveBobber,
        HoldItemFor = T.HoldItemFor,
    }
end
