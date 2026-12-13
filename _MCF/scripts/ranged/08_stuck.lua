-- ranged/08_stuck.lua —— "插住的箭"：命中后留在原地 / 留在玩家身上
-- ① 地形 / 物体 —— **世界坐标特效**
-- 在命中点 SpawnEffectEx 生成 effects/fx_arrow_pinned.lua，
-- 之后不再动它；该特效的 TimeToLive 就是 60 秒，引擎自己回收。
-- 本模块只做"同一格别重复插太多"和"总数上限"的记账。
-- ② 玩家 —— **人物部件（Attachment）**（默认关闭，见文件头）
-- 往 actor.attachments 里挂一个 "stuck_arrow_N" 槽，
-- 由 03_animation.PlaceAttachments 每帧跟着骨骼摆。
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
local SE = {}
__MCF_SCOPE.Stuck = SE
-- 记账（**本机表现层**；共同事实在 data.mcfRanged）
SE.pinned = {}   -- 地形箭：key = "dim:col:row" -> { count = n, lastAt = 秒 }
SE.onBody = {}   -- 玩家身上：pid -> { slot -> { untilAt = 秒 } }
SE.effects = {}  -- 地形箭特效句柄：fxId -> { dim = 插住时的维度, untilAt = 秒, x, y, key, id }
SE.total = 0     -- 共同表里"已知未过期"的地形箭总数（上限保护）
-- ★ 可回收记账（需求 2026-12-13："箭矢靠近后可以改为回收"）：
-- 共同记录在 data.mcfRanged.stuck（纯数据，重进端靠它恢复）；
-- 本机只保留 SE.arrows / SE.byId / SE.effects 这些表现镜像。
-- 回收裁决只在**箭主人那一端**做（和插住的三叉戟同一套归属判断：
-- 谁射的谁负责发物品，避免多端各发一次）；物品走 mcf_players_give
-- 自己的序号广播，跨端用一条"这支箭被捡走了"的共同事件收记录/贴图。
SE.arrows = {}
-- 本机 id -> 本地表现条目（fxId / 位置镜像）。共同记录在 data.mcfRanged.stuck，
-- 这张表只负责"本机把哪条记录画成了哪张特效"，重进时可以从共同记录重建。
SE.byId = {}
-- 直接调用 StickTerrain 但没带 projectile id 时的本机兜底 id（旧用例 / 调试）。
SE.localSeq = 0
-- 回收事件的引擎入口名（根 script.lua 里有同名全局函数转进来）
SE.TAKE_EVENT = "MCF_StuckArrowTaken"
-- 回收特效：引擎自生自灭（TimeToLive）之外的主动兜底 —— 切维度后别的维度
-- 的插箭必须当场消失，否则主世界视图里会浮着下界射来的箭（或反过来）。
local function KillEffect(fxId)
    if fxId == nil then return end
    if type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, fxId)
    elseif type(DisableEffect) == "function" then
        MCF_Invoke(DisableEffect, fxId)
    end
end
-- 本机时间（秒）。拿不到 GetRealTime 就退化成帧计数，宁可粗一点也不要报错。
local function NowSec()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" and t == t then return t end
    end
    if type(data) == "table" and type(data.mcfFrame) == "number" then
        return data.mcfFrame / 25
    end
    return 0
end
SE.NowSec = NowSec
local function Cfg()
    return PJ.RangedCfg()
end
local function Num(key, fallback)
    local cfg = Cfg()
    if type(cfg) == "table" then
        local v = tonumber(cfg[key])
        if v ~= nil then return v end
    end
    return fallback
end
-- "箭扎在玩家身上"是否启用（config/ranged.lua 的 R.StuckOnBodyMax）
function SE.OnBodyEnabled()
    return math.floor(Num("StuckOnBodyMax", 0)) >= 1
end
-- 特效文件路径
local function EffectFile(name)
    local sid = SID
    if type(sid) == "table" and type(sid.Join) == "function" then
        return sid.Join("effects/fx_" .. tostring(name) .. ".lua")
    end
    return "effects/fx_" .. tostring(name) .. ".lua"
end
-- 插住贴图的特效文件名（配置可换皮）
local function StuckEffectFile()
    local name = "arrow_pinned"
    local cfg = Cfg()
    if type(cfg) == "table" and type(cfg.StuckEffect) == "string"
        and cfg.StuckEffect ~= "" then
        name = cfg.StuckEffect
    end
    return EffectFile(name)
end
-- 共同记录根表。data 是房主在中途加入时写快照的那份共同表；本机表现
-- （fxId / 特效句柄）绝不能塞进去。
local function Shared()
    if type(data) ~= "table" then return nil end
    local s = nil
    if type(PJ) == "table" and type(PJ.EnsureShared) == "function" then
        local ok, sh = pcall(PJ.EnsureShared)
        if ok then s = sh end
    end
    if type(s) ~= "table" then s = data.mcfRanged end
    if type(s) ~= "table" then return nil end
    if type(s.stuck) ~= "table" then s.stuck = {} end
    return s
end
SE.Shared = Shared
local function FrameNow()
    if type(data) == "table" then
        return math.floor(tonumber(data.mcfFrame) or 0)
    end
    return 0
end
-- 本机玩家真正所在的维度。不能用 Blocks.viewDim：物理层为了读指定维度的
-- 方块，会在 WithViewDim(rec.dim) 里调 OnHitTerrain，此时 Blocks.viewDim
-- 临时等于箭的维度；拿它做表现闸会把别的维度的箭画到本机。
local function LocalViewDim()
    if type(Dim) == "table" and type(Dim.LocalIndex) == "function" then
        local ok, v = MCF_Invoke(Dim.LocalIndex)
        if ok and tonumber(v) ~= nil then
            return math.floor(tonumber(v))
        end
    end
    return math.floor((Blocks ~= nil and tonumber(Blocks.viewDim)) or 0)
end
-- 生成一个世界特效；返回 id 或 nil
local function Spawn(file, x, y, dx, dy)
    if type(SpawnEffectEx) == "function" then
        local ok, id = MCF_Invoke(SpawnEffectEx, file,
            { x = x, y = y, z = 0 }, { x = dx or 1, y = dy or 0, z = 0 })
        if ok then
            local n = tonumber(id)
            if n ~= nil and n > 0 then return n end
        end
    end
    if type(SpawnEffect) == "function" then
        local ok, id = MCF_Invoke(SpawnEffect, file, { x = x, y = y, z = 0 })
        if ok then
            local n = tonumber(id)
            if n ~= nil and n > 0 then return n end
        end
    end
    return nil
end
SE.Spawn = Spawn
-- 格尺寸
local function CellSize()
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    if not (cell > 0) then cell = 128 end
    return cell
end
SE.CellSize = CellSize
-- 撞击面 → 插箭位置 / 方向
-- 返回：x, y, dirX, dirY, axis
-- axis = "x" → 插在**竖直面**上（箭水平）；"y" → 插在**水平面**上（箭竖直）。
-- 返回 nil = 拿不到格信息（或 StuckAlignToSurface = false）→ 调用方退回旧行为。
function SE.SurfacePoint(x, y, vx, vy, col, row)
    if col == nil or row == nil then return nil end
    local cfg = Cfg()
    if type(cfg) == "table" and cfg.StuckAlignToSurface == false then return nil end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local g = Grid.Grid
    if type(g.WorldFromCell) ~= "function" then return nil end
    local okG, cx, cy = MCF_Invoke(g.WorldFromCell, col, row)
    cx, cy = tonumber(cx), tonumber(cy)
    if okG ~= true or cx == nil or cy == nil then return nil end
    local cell = CellSize()
    local px = tonumber(x) or cx
    local py = tonumber(y) or cy
    local vX = tonumber(vx) or 0
    local vY = tonumber(vy) or 0
-- ① 命中点相对格心的偏移（换算成格）：偏移大的那一轴 = 被撞的那一面
    local ox = (px - cx) / cell
    local oy = (py - cy) / cell
    local axis
    if math.abs(ox) > 0.22 or math.abs(oy) > 0.22 then
        axis = (math.abs(ox) >= math.abs(oy)) and "x" or "y"
    else
-- ② 命中点几乎正中格心（或格很小）时，退而看速度主轴
        axis = (math.abs(vX) >= math.abs(vY)) and "x" or "y"
    end
-- ③ 插入方向：取该轴上速度分量的符号；分量为 0 时用偏移符号兜底
    local sign
    if axis == "x" then
        sign = (vX > 0 and 1) or (vX < 0 and -1) or ((ox >= 0) and 1 or -1)
    else
        sign = (vY > 0 and 1) or (vY < 0 and -1) or ((oy >= 0) and 1 or -1)
    end
    local half = Num("StuckSurfaceHalf", 0.5)
    if half < 0.1 then half = 0.5 end
    local insert = Num("StuckInsertDepth", 0.18)
    if insert < 0 then insert = 0 end
    if insert > half then insert = half end
    local depth = half - insert          -- 插完后离格心的距离（格）
    if depth < 0 then depth = 0 end
    local nx, ny, dirX, dirY
    if axis == "x" then
        nx, ny = cx - sign * depth * cell, cy
        dirX, dirY = sign, 0
    else
        nx, ny = cx, cy - sign * depth * cell
        dirX, dirY = 0, sign
    end
    return nx, ny, dirX, dirY, axis
end
-- ① 地形 / 物体：原地插一支
-- 参数：
-- x, y 命中点世界坐标
-- vx, vy 命中瞬间的速度（用来算"箭插进去的角度"，即反向于飞行方向）
-- col,row 命中所在的格（用于同格去重）；可为 nil
-- owner （可选）射出这支箭的玩家 id：插住的箭"谁射的谁负责发回收"，靠它定权威端
-- arrowId （可选）射弹记录 id：共同记录的去重键；重进恢复靠它认同一支箭
-- dim （可选）箭所属维度；不传时退回本机视图维度
-- 返回 true = 插上了（共同记录写入成功；贴图由 SyncShared 按本机维度生成）
function SE.StickTerrain(x, y, vx, vy, col, row, owner, arrowId, dim)
    if type(x) ~= "number" or type(y) ~= "number" then return false end
    if x ~= x or y ~= y then return false end
    local sh = Shared()
    if sh == nil then return false end
-- 去重键：真实射弹用 rec.id（各端同一条射弹记录 id 相同）；旧调试调用没带
-- id 时用本机序号兜底，保证单机用例也能跑。
    local id = nil
    if arrowId ~= nil then
        local n = tonumber(arrowId)
        if n ~= nil then id = tostring(math.floor(n)) end
    end
    if id == nil then
        SE.localSeq = (tonumber(SE.localSeq) or 0) + 1
        id = "local:" .. tostring(SE.localSeq)
    end
    if sh.stuck[id] ~= nil then return false end
    local dimN = math.floor(tonumber(dim)
        or LocalViewDim())
    local nowFrame = FrameNow()
    local colN, rowN = tonumber(col), tonumber(row)
-- 同格上限：一格最多插 N 支，避免"对着墙连射 30 发"糊成一团。
-- 计数直接扫共同表，不读本机 SE.pinned：重进端刚拿到快照时本机计数还是空的。
    local perCell = math.floor(Num("StuckPerCell", 3))
    if perCell < 1 then perCell = 1 end
    local usedHere = 0
    if colN ~= nil and rowN ~= nil then
        for _, r in pairs(sh.stuck) do
            if type(r) == "table"
                and (tonumber(r.untilFrame) or 0) > nowFrame
                and math.floor(tonumber(r.dim) or 0) == dimN
                and tonumber(r.col) == colN
                and tonumber(r.row) == rowN then
                usedHere = usedHere + 1
            end
        end
    end
    if usedHere >= perCell then return false end
-- 总数上限：共同表里的插箭总数（不是本机特效数）
    local maxPinned = math.floor(Num("StuckMax", 128))
    if maxPinned < 1 then maxPinned = 1 end
    local total = 0
    for _, r in pairs(sh.stuck) do
        if type(r) == "table"
            and (tonumber(r.untilFrame) or 0) > nowFrame then
            total = total + 1
        end
    end
    if total >= maxPinned then return false end
-- 方向与位置都改成**按撞击面**来算：
-- · 位置 = 那一面的表面点沿插入方向往里推 StuckInsertDepth 格（半插入）；
-- · 方向 = 撞击面的法线方向（撞竖面 = 水平插，撞顶/底面 = 垂直插），
-- 再叠加与飞行箭同一套的贴图角补偿（StuckAngleOffset）。
-- 拿不到格信息 / StuckAlignToSurface = false 时退回旧行为（命中点 + 速度方向）。
    local dirX, dirY = tonumber(vx) or 0, tonumber(vy) or 0
    local aligned = false
    if type(SE.SurfacePoint) == "function" then
        local sx, sy, sdx, sdy, axis = SE.SurfacePoint(x, y, dirX, dirY, col, row)
        if sx ~= nil then
            local cell = CellSize()
            local jitter = Num("StuckSurfaceJitter", 0.16)
            if jitter < 0 then jitter = 0 end
-- 第 1 / 2 / 3 支分别偏 -j / 0 / +j（确定性，不用 math.random：联机各端一致）
            local joff = (usedHere * jitter - jitter) * cell
            if axis == "x" then
                sy = sy + joff          -- 竖直面：沿竖直方向错开
            else
                sx = sx + joff          -- 水平面：沿水平方向错开
            end
            x, y = sx, sy
            dirX, dirY = sdx, sdy
            aligned = true
        end
    end
-- 方向归一化；贴图顶端指向"箭头前进方向"，再按 proj_arrow 的贴图自带偏移校正
    local dx, dy = dirX, dirY
    local len = math.sqrt(dx * dx + dy * dy)
    if len > 1e-6 then dx, dy = dx / len, dy / len else dx, dy = 1, 0 end
-- 贴图偏移（度）：与 05_draw.ProjectileAngleOffset 同一套语义
    local off = tonumber(Num("StuckAngleOffset", -38)) or 0
    if off ~= 0 then
        local r = math.rad(off)
        local c, s = math.cos(r), math.sin(r)
        dx, dy = dx * c - dy * s, dx * s + dy * c
    end
-- ★ 共同记录：只放纯数据，特效句柄由 SyncShared 另存本机。
--   时间统一用共同物理帧，禁止 GetRealTime：重进端/各客户端的本地时钟不同。
    local life = Num("StuckLife", 60)
    local pickupDelay = math.floor(Num("ArrowPickupDelayFrames", 13))
    local rec = {
        id = id,
        x = x, y = y, dim = dimN,
        owner = math.floor(tonumber(owner) or 0),
        col = colN, row = rowN,
        dirX = dx, dirY = dy,
        atFrame = nowFrame,
        untilFrame = nowFrame + math.floor((life + 5) * 25),
        pickupFrame = nowFrame + pickupDelay,
        key = (colN ~= nil and rowN ~= nil)
            and string.format("%d:%d:%d", dimN, colN, rowN) or nil,
    }
    sh.stuck[id] = rec
    SE.SyncShared()
    return true
end
-- 共同记录 -> 本机索引（同格计数 / 总数）。每次都从 data 重算，避免
-- "重进端拿着快照但 SE.pinned 还是空的"导致同格上限算错。
function SE.RebuildIndex()
    local sh = Shared()
    SE.pinned = {}
    SE.total = 0
    if sh == nil then return end
    for _, r in pairs(sh.stuck) do
        if type(r) == "table" then
            SE.total = SE.total + 1
            local col, row = tonumber(r.col), tonumber(r.row)
            if col ~= nil and row ~= nil then
                local key = string.format("%d:%d:%d",
                    math.floor(tonumber(r.dim) or 0), col, row)
                local slot = SE.pinned[key]
                if slot == nil then
                    slot = { count = 0, lastAt = 0 }
                    SE.pinned[key] = slot
                end
                slot.count = (tonumber(slot.count) or 0) + 1
                local at = (tonumber(r.atFrame) or 0) / 25
                if at > (tonumber(slot.lastAt) or 0) then slot.lastAt = at end
            end
        end
    end
end
-- 把共同记录同步成本机表现：
-- · 只给"本机当前视图维度"的箭生成贴图；切维度时旧贴图收掉、新维度补出来；
-- · 重进端第一次跑这里就会把 data 快照里的旧箭全部重建；
-- · fxId / SE.effects 永远只在本机，不进 data。
function SE.SyncShared()
    local sh = Shared()
    if sh == nil then return end
    local viewDim = LocalViewDim()
    local now = NowSec()
    local life = Num("StuckLife", 60)
    local seen = {}
    local list = {}
    for id, r in pairs(sh.stuck) do
        if type(r) == "table" then
            seen[id] = true
            local entry = SE.byId[id]
            if type(entry) ~= "table" then
                entry = { id = id }
                SE.byId[id] = entry
            end
            entry.x = tonumber(r.x) or 0
            entry.y = tonumber(r.y) or 0
            entry.dim = math.floor(tonumber(r.dim) or 0)
            entry.owner = math.floor(tonumber(r.owner) or 0)
            entry.col, entry.row = tonumber(r.col), tonumber(r.row)
            entry.at = (tonumber(r.atFrame) or 0) / 25
            entry.untilAt = (tonumber(r.untilFrame) or 0) / 25
            entry.key = r.key
            entry.dirX = tonumber(r.dirX) or 1
            entry.dirY = tonumber(r.dirY) or 0
-- 特效句柄被引擎清掉（切图 / 清控件）时，下面按需重建
            if entry.fxId ~= nil and SE.effects[entry.fxId] == nil then
                entry.fxId = nil
            end
            local expired = FrameNow() >= (tonumber(r.untilFrame) or 0)
            if entry.dim == viewDim and not expired then
                if entry.fxId == nil then
                    local fxId = Spawn(StuckEffectFile(), entry.x, entry.y,
                        entry.dirX, entry.dirY)
                    if fxId ~= nil then
                        entry.fxId = fxId
                        SE.effects[fxId] = {
                            dim = entry.dim,
                            x = entry.x, y = entry.y,
                            untilAt = now + life + 5,
                            id = id,
                            key = entry.key,
                        }
                    end
                end
            elseif entry.fxId ~= nil then
                KillEffect(entry.fxId)
                SE.effects[entry.fxId] = nil
                entry.fxId = nil
            end
            list[#list + 1] = entry
        end
    end
-- 共同记录已经没了（被捡 / 到期）：本机表现一起收掉
    for id, entry in pairs(SE.byId) do
        if seen[id] ~= true then
            if entry.fxId ~= nil then
                KillEffect(entry.fxId)
                SE.effects[entry.fxId] = nil
            end
            SE.byId[id] = nil
        end
    end
    table.sort(list, function(a, b)
        return tostring(a.id) < tostring(b.id)
    end)
    SE.arrows = list
    SE.RebuildIndex()
end
-- ③ 插住的箭：走近就回收（需求 2026-12-13："箭矢靠近后可以改为回收"）
-- 分工与插住的三叉戟一致：
-- · 只有**箭主人那一端**做裁决 —— 找最近的、同维度、活着的玩家，发 1 支箭进他背包；
--   发成功才收掉这支箭的记账，并发一条共同事件让各端把同一张插箭贴图取消。
-- · 别的端什么都不发，否则一支箭会被重复发进好几个人背包。
-- 为什么不让"捡箭的人那一端"发：插箭位置和谁在附近都读共同 data，但本机只对
-- 自己操控的人物有权威坐标，别端坐标总带一点延迟 —— 交给箭主人端统一裁决，
-- 不会出现"A 端认为 B 走近了、B 端认为没走近"这种分叉。
local function LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return tonumber(v) or 0 end
    end
    return 0
end
-- pid 的万位号段 = 客户端序号（与 throwables / ranged/06_damage 同一口径）
-- ★ 无主箭（怪物箭 owner=-1 / 旧调试箭）只由房主端（client 0）裁决回收：
--   以前这里返回 true，所有客户端都会各自去找"最近的玩家"并发物品，
--   最近的人不同就会把同一支箭发进两个背包。伤害侧 DM.IsAuthority 对
--   mobShot 也是"只认房主"，回收必须用同一口径。
local function IsAuthorityFor(ownerPid)
    local n = math.floor(tonumber(ownerPid) or 0)
    if n <= 0 then return LocalClientIndex() == 0 end
    return math.floor(n / 10000) == LocalClientIndex()
end
-- 回收总开关（现读配置：false = 退回"插住 60 秒自己消失"的旧行为）
local function PickupEnabled()
    local cfg = Cfg()
    if type(cfg) == "table" and cfg.ArrowPickupEnabled == false then return false end
    return true
end
-- 找离 (x,y) 最近的可拾取玩家（同维度 / 在线 / 没死 / 在半径内）；没有就 nil。
-- 只读共同 data：各端算出来一样，但只有箭主人端会真的用这个结果。
function SE.NearPlayer(x, y, dim, radius)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table"
        or type(data.mcfPlayers.byId) ~= "table" then return nil end
    local rx, ry = tonumber(x) or 0, tonumber(y) or 0
    local best, bestD = nil, math.max(0, tonumber(radius) or 0)
    for key, p in pairs(data.mcfPlayers.byId) do
        if type(p) == "table" and p.online ~= false then
            local pid = tonumber(p.id or key)
            local v = p.vitals
            local dead = type(v) == "table" and v.dead == true
            local pdim = math.floor(tonumber(p.worldIndex) or 0)
            if pid ~= nil and pid > 0 and not dead and pdim == math.floor(tonumber(dim) or 0)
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
-- 通知各端：这支箭被捡走了，把共同记录和这边的插箭贴图一起收掉。
-- 新载荷 "id|x|y|dim"：id 是射弹记录 id，各端相同，重进端也能精确对上；
-- 旧的 "x|y|dim" 仍兼容（按位置找最近的一条），避免旧端/旧存档事件直接失效。
-- 发送口径照 scripts/blocks/bottle.lua：优先 Grid.Api.SendEventLater（发件箱，
-- 原始载荷不经 %q 转义），拿不到才退回 SendScriptEvent + %q。
local function BroadcastTaken(arrow)
    if type(MCF_Target) ~= "function" then return false end
    local payload = string.format("%s|%d|%d|%d", tostring(arrow.id),
        math.floor(tonumber(arrow.x) or 0),
        math.floor(tonumber(arrow.y) or 0),
        math.floor(tonumber(arrow.dim) or 0))
    local name = tostring(SE.TAKE_EVENT)
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function" then
        local ok, sent = MCF_Invoke(Grid.Api.SendEventLater, name, payload, MCF_Target("_mcf"))
        return ok and sent == true
    end
    if type(SendScriptEvent) ~= "function" then return false end
    local ok, sent = MCF_Invoke(SendScriptEvent, name, string.format("%q", payload),
        MCF_Target("_mcf"), true)
    return ok and sent == true
end
-- 把一支插住的箭交给 pid：加 1 个 ArrowPickupItem（默认 arrow）进背包。
-- 加不进去（背包满）就返回 false，这支箭留在原地等下次 —— 宁可留着也不凭空消失。
-- 发放走 mcf_players_give：它在本机加货并广播（序号幂等），
-- 别的端靠那条广播补上同一笔加法，不需要我们再造一套同步。
local function TakeArrow(arrow, pid)
    local item = "arrow"
    local cfg = Cfg()
    if type(cfg) == "table" and type(cfg.ArrowPickupItem) == "string"
        and cfg.ArrowPickupItem ~= "" then
        item = cfg.ArrowPickupItem
    end
    local added = 0
    if type(mcf_players_give) == "function" then
        local ok, ret = MCF_Invoke(mcf_players_give, item, 1, pid)
        if ok and type(ret) == "table" then added = tonumber(ret.added) or 0 end
    elseif type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
-- 兜底：发放接口还没挂上（加载时序）时至少别让这支箭白捡
        local ok, n = MCF_Invoke(MCFPlayers.AddItem, pid, item, 1)
        if ok then added = tonumber(n) or 0 end
    end
    if not (added > 0) then return false end
-- 收共同记录；本机贴图由 SyncShared 统一收，不再手动减 SE.pinned（那份索引
-- 现在每次从共同表重算，手动减会和重进恢复互相打架）。
    local sh = Shared()
    if sh ~= nil and sh.stuck[arrow.id] ~= nil then
        sh.stuck[arrow.id] = nil
    end
    SE.SyncShared()
-- 通知各端收掉这张插箭贴图（只收表现；物品已经由上面那一笔发放广播带过去了）
    BroadcastTaken(arrow)
    return true
end
-- 物理帧扫描：由 ranged/03_physics.PH.Step 每帧调一次（各端都跑，只有箭主人端会发物品）。
-- 返回本次真正回收的支数（调试/日志用）。
function SE.StepStuck(frame)
    local sh = Shared()
    if sh == nil then return 0 end
    frame = math.floor(tonumber(frame) or FrameNow())
-- ① 到期清理：共同记录是唯一事实源；到期后先删记录，再由 SyncShared 收贴图。
    local ids = {}
    for id in pairs(sh.stuck) do ids[#ids + 1] = id end
    local removed = 0
    for i = 1, #ids do
        local r = sh.stuck[ids[i]]
        if type(r) == "table"
            and frame >= (tonumber(r.untilFrame) or 0) then
            sh.stuck[ids[i]] = nil
            removed = removed + 1
        end
    end
    if removed > 0 then SE.SyncShared() end
    if not PickupEnabled() then
        SE.SyncShared()
        return 0
    end
    local delay = math.floor(Num("ArrowPickupDelayFrames", 13))
    local radius = Num("ArrowPickupRadius", 1.4) * CellSize()
    local taken = 0
-- ② 回收：只由箭主人端裁决；别的端只负责重演物理和贴图。
    ids = {}
    for id in pairs(sh.stuck) do ids[#ids + 1] = id end
    for i = 1, #ids do
        local r = sh.stuck[ids[i]]
        if type(r) == "table" and IsAuthorityFor(r.owner) then
            local ready = tonumber(r.pickupFrame)
                or ((tonumber(r.atFrame) or 0) + delay)
            if frame >= ready then
                local who = SE.NearPlayer(r.x, r.y, r.dim, radius)
                if who ~= nil and TakeArrow(r, who) then
                    taken = taken + 1
                end
            end
        end
    end
    SE.SyncShared()
    return taken
end
-- 共同事件入口：根 script.lua 的 MCF_StuckArrowTaken 转进来。
-- 新格式 "id|x|y|dim" 精确删共同记录；旧格式 "x|y|dim" 按位置找最近的记录。
-- 只删表现/记录，不发物品（物品由箭主人那一端 mcf_players_give 广播）。
function SE.OnTaken(params)
    if type(params) ~= "string" then return false end
    local sh = Shared()
    local found = false
-- 按 id 精确删；旧载荷没有 id 时按位置找最近的一条（容差 0.35 格）。
    local function DropId(rid)
        rid = tostring(rid)
        if sh ~= nil and sh.stuck[rid] ~= nil then
            sh.stuck[rid] = nil
            found = true
        end
        local entry = SE.byId[rid]
        if entry ~= nil then
            if entry.fxId ~= nil then
                KillEffect(entry.fxId)
                SE.effects[entry.fxId] = nil
            end
            SE.byId[rid] = nil
            found = true
        end
    end
    local function NearestId(x, y, dim)
        if sh == nil or x == nil or y == nil then return nil end
        local bestId, bestD = nil, CellSize() * 0.35
        for rid, r in pairs(sh.stuck) do
            if type(r) == "table"
                and math.floor(tonumber(r.dim) or 0) == dim then
                local dx = (tonumber(r.x) or 0) - x
                local dy = (tonumber(r.y) or 0) - y
                local d = math.sqrt(dx * dx + dy * dy)
                if d <= bestD then bestId, bestD = rid, d end
            end
        end
        return bestId
    end
    local id, xs, ys, ds = params:match("^([^|]+)|(%-?%d+)|(%-?%d+)|(%-?%d+)$")
    if id ~= nil then
        DropId(id)
-- 兼容旧事件 / 旧用例：id 对不上时再按位置兜底一次
        if not found then
            DropId(NearestId(tonumber(xs), tonumber(ys),
                math.floor(tonumber(ds) or 0)))
        end
    else
        local xs2, ys2, ds2 = params:match("^(%-?%d+)|(%-?%d+)|(%-?%d+)$")
        if xs2 ~= nil then
            DropId(NearestId(tonumber(xs2), tonumber(ys2),
                math.floor(tonumber(ds2) or 0)))
        end
    end
    SE.SyncShared()
    return found
end
-- ② 玩家：给 actor 挂一个"插着的箭"部件
-- 参数：
-- pid 受击玩家 id
-- x, y 命中点世界坐标（用来判断插在身体哪一段）
-- dir 箭的水平方向（+1 向右 / -1 向左），与击退方向同一套约定
-- actor （可选）已知的 actor；不给就自己按 pid 找
-- 返回 true = 挂上了
local function FindActor(pid)
    if type(MCFActors) ~= "table" then return nil end
-- ① 本机 actor 列表（含被操控的 + 假人 + 部分 ghost）
    if type(MCFActors.List) == "function" then
        local ok, list = MCF_Invoke(MCFActors.List)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local a = list[i]
                if type(a) == "table" and tonumber(a.playerId or a.id) == pid then
                    return a
                end
            end
        end
    end
-- ② 远端 ghost 表（scripts/player/remote.lua 的 R.ghosts）
    local R = nil
    if type(MCFPlayers) == "table" then R = MCFPlayers.Remote end
    if type(R) == "table" and type(R.ghosts) == "table" then
        local g = R.ghosts[pid]
        if type(g) == "table" and type(g.actor) == "table" then return g.actor end
    end
    return nil
end
SE.FindActor = FindActor
function SE.StickPlayer(pid, x, y, dir, actor, tiltDeg)
    pid = tonumber(pid)
    if pid == nil then return false end
    actor = actor or FindActor(pid)
    if type(actor) ~= "table" or type(actor.SetAttachment) ~= "function" then return false end
    local now = NowSec()
    local life = Num("StuckLife", 60)
    local maxOnBody = math.floor(Num("StuckOnBodyMax", 3))
    if maxOnBody < 0 then maxOnBody = 0 end
    if maxOnBody < 1 then return false end
-- 先清理已经到期的（不然槽位会被"过期但没摘"的占满）
    local slots = SE.onBody[pid]
    if type(slots) ~= "table" then
        slots = {}
        SE.onBody[pid] = slots
    end
    for slot, rec in pairs(slots) do
        if now >= (tonumber(rec.untilAt) or 0) then
            MCF_Invoke(actor.SetAttachment, actor, slot, nil)
            slots[slot] = nil
        end
    end
-- 数一下当前有几支，超了就拒绝（不覆盖旧的，避免"插一支换一支"的抖动）
    local used = 0
    for _ in pairs(slots) do used = used + 1 end
    if used >= maxOnBody then return false end
-- 找第一个空槽
    local slot = nil
    for i = 1, maxOnBody do
        local name = "stuck" .. tostring(i)
        if slots[name] == nil then slot = name break end
    end
    if slot == nil then return false end
-- 挂在哪个骨骼 + 什么角度
    local cfg = Cfg()
-- 命中点高度（格，向上为正）：世界 y 的方向由 upSign 决定
    local function HitHeight()
        local u = tonumber(actor.unit) or 128
        if u <= 0 then u = 128 end
        local ay = tonumber(actor.y) or 0
        local hity = tonumber(y) or ay
        local up = 1
        if tonumber(actor.upSign) == -1 then up = -1 end
        return ((ay - hity) * up) / u
    end
    local bone = "head"
    local boneCfg = "auto"
    if type(cfg) == "table" and type(cfg.StuckBone) == "string" and cfg.StuckBone ~= "" then
        boneCfg = cfg.StuckBone
    end
    if boneCfg ~= "auto" then
-- 显式配置：照旧用配置的骨骼（想固定扎某一段时用）
        bone = boneCfg
    else
-- 自动分三段：胯高 0.68 / 脖子高 1.42（与 characters.lua 的部件尺寸对应）
        local legTop = Num("StuckLegTop", 0.68) or 0.68
        local bodyTop = Num("StuckBodyTop", 1.42) or 1.42
        local hy = HitHeight()
        if hy < legTop then
            bone = "legR"
        elseif hy < bodyTop then
            bone = "body"
        else
            bone = "head"
        end
    end
-- 用"第几支"做确定性抖动（不调 math.random：联机各端要一样）
    local idx = used + 1
    local lateralSteps = { 0.06, -0.07, 0.02 }
    local alongSteps = { 0.0, 0.05, -0.04 }
    local lat = lateralSteps[idx] or 0
    local alo = alongSteps[idx] or 0
-- 箭的朝向：
-- baseAngle ±90 = 水平（+1 向右飞 / -1 向左飞）
-- texOffset 贴图自身的斜角补偿（默认取 Ranged.ProjectileAngleOffset）
-- tilt 射入仰角（由 06_damage 算，正 = 往上飞，负 = 往下扎）
    local dirSign = (tonumber(dir) == -1) and -1 or 1
    local angle = 90 * dirSign
    local texOffset = Num("StuckAngleOffsetTexture", nil)
    if texOffset == nil then
        if type(cfg) == "table" then
            texOffset = tonumber(cfg.ProjectileAngleOffset) or 0
        else
            texOffset = 0
        end
    end
    angle = angle + texOffset
    local tilt = tonumber(tiltDeg) or 0
    if tilt < -35 then tilt = -35 end
    if tilt > 35 then tilt = 35 end
    angle = angle + tilt * dirSign
-- StuckAngleOffsetOnBody 允许整体再微调（度）
    angle = angle + (tonumber(Num("StuckAngleOffsetOnBody", 0)) or 0)
    local spec = {
        bone = bone,
        anchor = "center",
        along = alo,
        lateral = lat,
        angle = angle,
        effect = EffectFile("arrow_pinned"),
    }
-- 面朝左时的镜像贴图：这里没有做 arrow_pinned 的 _flip（对称图不需要），
-- 所以 mirrorEffect 留 nil —— 03_animation 会继续用原图，不会消失。
    spec.mirrorEffect = nil
    local okSet, ret = MCF_Invoke(actor.SetAttachment, actor, slot, spec)
-- SetAttachment 返回 true = 真正挂上了；false = spec 非法或引擎拒绝。
    if okSet ~= true or ret == false then
        return false
    end
    slots[slot] = { untilAt = now + life, bone = bone }
    return true
end
-- 每显示帧：把共同记录同步成本机表现，并清理到期的贴图。
-- ★ 切维度不再是单向的：别的维度的贴图收掉，切回来时 SyncShared 会从共同
-- 记录重新生成；重进端第一次跑这里也会把旧箭补画出来。
function SE.Frame()
    local now = NowSec()
    SE.SyncShared()
    local viewDim = LocalViewDim()
    for fxId, fxRec in pairs(SE.effects) do
        if math.floor(tonumber(fxRec.dim) or 0) ~= viewDim
            or now >= (tonumber(fxRec.untilAt) or 0) then
            KillEffect(fxId)
            SE.effects[fxId] = nil
        end
    end
-- ① 玩家身上的箭到期摘除
    for pid, slots in pairs(SE.onBody) do
        local actor = FindActor(pid)
        for slot, rec in pairs(slots) do
            if now >= (tonumber(rec.untilAt) or 0) then
                if actor ~= nil then
                    MCF_Invoke(actor.SetAttachment, actor, slot, nil)
                end
                slots[slot] = nil
            end
        end
-- 槽全空了就把这个 pid 的条目删掉，避免 onBody 表随对局无限增长
        local any = false
        for _ in pairs(slots) do any = true break end
        if not any then SE.onBody[pid] = nil end
    end
end
-- 全清（换局 / 回放定位）
function SE.ClearAll()
    for pid, slots in pairs(SE.onBody) do
        local actor = FindActor(pid)
        if actor ~= nil then
            for slot in pairs(slots) do
                MCF_Invoke(actor.SetAttachment, actor, slot, nil)
            end
        end
    end
    for fxId in pairs(SE.effects) do
        KillEffect(fxId)
    end
    SE.pinned = {}
    SE.onBody = {}
    SE.effects = {}
    SE.arrows = {}
    SE.byId = {}
    SE.localSeq = 0
    SE.total = 0
end
