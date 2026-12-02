--  ranged/07_sync.lua —— 射弹的网络同步
-- ★ 本版的核心口径（同步规范 v3.2 §5.3 / §7.6）：
--   1) 射弹实体**只由共同发射事件 MCF_ArrowShot 创建**，发射端也不例外。
--      发射端本地建一份、远端各建一份的老写法会让各端 data.mcfRanged
--      出现"箭的出生帧 / 位置 / 数量"三处不同 —— 这正是世界存档校验
--      对不上的来源（发射端第 20 帧建箭、远端第 22 帧建箭，同一个 seq
--      在两端不是同一条记录）。
--   2) 载荷里的坐标 / 速度一律规范化成"毫格"整数（1 格 = 1000）再送，
--      收端用同一个格子尺寸还原 —— 浮点文本差异、区域设置差异都消失。
--   3) 去重键 = (世界号, 玩家编号, 发射序号)，写进共同表 data.mcfRanged.shots，
--      同一发箭回来两次也只建一支。
--   4) 发射端"按下即看到箭"靠本机预览表 SY.preview（纯表现、绝不进 data），
--      事件一到就按同一个 key 撤掉，换成真正的共同记录。
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local SY = {}
__MCF_SCOPE.Sync = SY
-- 载荷格式号：3 = 毫格整数 + 真实玩家编号 + 生命代数 + 世界号
SY.FORMAT = 3
-- 本机发射序号（每个发射者独立计数）
SY.seq = 0
-- 已发出的箭 id -> 发射键 "玩家编号:seq"（收到 Gone 时反查要销毁哪一支）。
-- ★ 键必须带玩家编号：每个发射端的 seq 独立计数，两个玩家的第 5 支箭都是
--   "seq=5"，裸 seq 互相撞号会找错箭、销毁别人的箭。
-- ★ 各端都登记：OnShot 建记录时把载荷里带来的键记进同一张表，各端 data
--   独立演化、销毁全靠 MCF_ArrowGone 反查 —— 不登记就永远查不到 id。
SY.shotSeq = {}
-- 待发的销毁通知（物理帧里攒，帧末统一发）
SY.pendingGone = {}
-- 本机预览（只画不判、绝不进 data）：key -> 预览记录
SY.preview = {}
-- 发射端独有的随附字段（物品耐久 / 附魔）：key -> 表。
-- ★ 只有发射端知道这些，远端记录不需要（落地成掉落、忠诚回收只由发射者生成），
--   所以**绝不进载荷**，只在本机建记录时贴到那一条记录上。
SY.localExtras = {}
-- 预览加入顺序（数组，保证遍历顺序确定）
SY.previewOrder = {}
-- 预览寿命（帧）：事件迟迟不到（掉线 / 通道没开）时自动消失
SY.PREVIEW_FRAMES = 30
-- 去重表保留帧数：16 秒足够覆盖乱序到达，又不至于让共同表无限膨胀
SY.SHOT_TTL = 400
-- 去重表条目上限：超过就按 TTL 清理一次
SY.SHOT_MAX = 512
--  发送侧工具
local function LocalClient()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return math.floor(tonumber(v) or 0) end
    end
    return 0
end
local function LocalTeam()
    if type(GetLocalTeamId) == "function" then
        local ok, v = MCF_Invoke(GetLocalTeamId)
        if ok then return math.floor(tonumber(v) or 0) end
    end
    return 0
end
SY.LocalClient = LocalClient
SY.LocalTeam = LocalTeam
-- 当前共享物理帧（只读）
local function Frame()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
SY.Frame = Frame
-- 格子尺寸：载荷里所有长度都按"毫格"整数编码，两端必须用同一个尺寸还原
local function CellSize()
    local n = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        n = tonumber(Grid.Grid.cellSize) or n
    end
    if n <= 0 or n ~= n then n = 128 end
    return n
end
SY.CellSize = CellSize
-- 世界号：换局必须换号，否则上一局的迟到包会建到新局里
local function WorldSerial()
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.WorldSerial) == "function" then
        local ok, w = MCF_Invoke(Grid.Api.WorldSerial)
        if ok and tonumber(w) ~= nil then return math.floor(tonumber(w)) end
    end
    return 0
end
SY.WorldSerial = WorldSerial
-- 事件目标：射弹记录住在玩家模块的脚本里，框架自己也认（双保险）
local function Target()
    if type(MCF_Target) == "function" then
        local ok, t = MCF_Invoke(MCF_Target, "_mcf_players")
        if ok and type(t) == "string" and t ~= "" then return t end
    end
    return ""
end
local function Finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end
-- 数值 -> 毫格整数（四舍五入）。两端用同一条公式，结果必然一致。
local function Q(v, cell)
    local n = tonumber(v) or 0
    local q = n / cell * 1000
    if q >= 0 then return math.floor(q + 0.5) end
    return -math.floor(-q + 0.5)
end
local function UnQ(q, cell)
    return (tonumber(q) or 0) / 1000 * cell
end
SY.Q, SY.UnQ = Q, UnQ
-- 发射者的生命代数：死亡 / 复活会让它 +1。载荷带上它，收端就能丢掉
-- "上个生命射出去的箭"（人已经复活了，箭却在本帧凭空出现）。
function SY.OwnerGeneration(pid)
    pid = tonumber(pid)
    if pid == nil then return 0 end
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        local rec = data.mcfPlayers.byId[tostring(math.floor(pid))]
        if type(rec) == "table" then
            return math.floor(tonumber(rec.actionGeneration) or 0)
        end
    end
    return 0
end
-- 共同去重表：建过就记一笔，同一发箭再来一次直接丢
local function ShotSeen(key, frame)
    if key == nil then return false end
    local s = PJ.EnsureShared()
    if s == nil then return false end
    if type(s.shots) ~= "table" then s.shots = {} end
    if s.shots[key] ~= nil then return true end
    s.shots[key] = frame
-- 条目过多时按 TTL 清一次：不做逐条淘汰，避免每次发射都扫全表
    local n = 0
    for _ in pairs(s.shots) do n = n + 1 end
    if n > SY.SHOT_MAX then
        local cut = frame - SY.SHOT_TTL
        local k, f
        for k, f in pairs(s.shots) do
            if (tonumber(f) or 0) < cut then s.shots[k] = nil end
        end
    end
    return false
end
-- 本机预览 -------------------------------------------------------------
-- 预览只回答"这一箭现在该画在哪"，不参与物理 / 碰撞 / 命中 / 伤害。
function SY.AddPreview(key, spec, dim, cell)
    local p = {
        key = key,
        arrow = spec.arrow,
        x = tonumber(spec.x) or 0,
        y = tonumber(spec.y) or 0,
        vx = tonumber(spec.vx) or 0,
        vy = tonumber(spec.vy) or 0,
        dim = dim or 0,
        charge = tonumber(spec.charge) or 0,
        born = Frame(),
        ttl = SY.PREVIEW_FRAMES,
        potionBase = spec.potionBase,
    }
    SY.preview[key] = p
    SY.previewOrder[#SY.previewOrder + 1] = key
    return p
end
function SY.DropPreview(key)
    if key ~= nil then SY.preview[key] = nil end
end
function SY.ClearPreviews()
    SY.preview = {}
    SY.previewOrder = {}
end
-- 物理帧推进：预览直线飞行（只有几帧，重力可以忽略）
function SY.Step(frame)
    local n = #SY.previewOrder
    if n == 0 then return end
    local dt = 1 / 25
    local keep = {}
    for i = 1, n do
        local key = SY.previewOrder[i]
        local p = SY.preview[key]
        if type(p) == "table" then
            p.ttl = (p.ttl or 0) - 1
            p.x = p.x + p.vx * dt
            p.y = p.y + p.vy * dt
            if p.ttl > 0 then
                keep[#keep + 1] = key
            else
                SY.preview[key] = nil
            end
        end
    end
    SY.previewOrder = keep
-- 随附字段的兜底回收：只挂在发射端、正常情况会被 SY.Build 取走；
-- 若这一箭最终没建成记录（预检失败 / 事件被关），别让它一直留着
    local extras, stale = SY.localExtras, nil
    for k, v in pairs(extras) do
        local born = tonumber(type(v) == "table" and v.born or nil) or 0
        if born > 0 and frame - born > 60 then
            stale = stale or {}
            stale[#stale + 1] = k
        end
    end    if stale then
        for i = 1, #stale do extras[stale[i]] = nil end
    end
end
-- 绘制层遍历用（返回顺序表 + 记录表，调用方按 key 取）
function SY.PreviewList()
    return SY.previewOrder, SY.preview
end
--  发射：共同事件（发射端也走这里） -----------------------------------
-- spec = {
--   arrow     箭矢注册 id（必填）
--   x, y      出手点世界坐标
--   vx, vy    初速（世界单位/秒）
--   owner     发射者 playerId（真实编号，不再拼 c*10000+1）
--   team      队伍
--   dim       发射瞬间所在维度（必填：远端按它建箭）
--   charge    蓄力 0~1
--   colour    药水颜色序号（可选）
--   potionBase / potionKind 药水色键与瓶型（可选，写进共同记录）
--   loyalty / impaling      三叉戟附魔等级（可选）
-- }
-- 返回：true = 已受理（事件发出或本机兜底建好）；false = 参数非法
function SY.SubmitShot(spec)
    if type(spec) ~= "table" then return false end
    local D = __MCF_SCOPE.Defs
    if D == nil or type(D.ArrowIndex) ~= "function" then return false end
    local arrowIdx = math.floor(tonumber(D.ArrowIndex(spec.arrow)) or 0)
    if arrowIdx <= 0 then return false end
    local pid = math.floor(tonumber(spec.owner) or 0)
    if pid < 1 or pid > 159999 then return false end
    local x, y = tonumber(spec.x), tonumber(spec.y)
    local vx, vy = tonumber(spec.vx), tonumber(spec.vy)
    if not Finite(x) or not Finite(y) or not Finite(vx) or not Finite(vy) then return false end
    local cell = CellSize()
    local dim = math.floor(tonumber(spec.dim) or 0)
    local team = math.floor(tonumber(spec.team) or 0)
    local charge = tonumber(spec.charge) or 0
    if charge < 0 then charge = 0 elseif charge > 1 then charge = 1 end
    local gen = SY.OwnerGeneration(pid)
-- ★ 序号必须跳过共同表里已占用的键：脚本重载会把本机计数归零（重进对局 / 换图），
--   而 data.mcfRanged.shots 是整局共用的去重表 —— 重号会让收端把这一发当成重复包丢掉。
--   只读 data：本函数可能在按键回调里跑，不能顺手补建共享表。
    local seen = nil
    if type(data) == "table" and type(data.mcfRanged) == "table" then
        seen = data.mcfRanged.shots
    end
    local seq, key
    for _ = 1, 4096 do
        SY.seq = (tonumber(SY.seq) or 0) + 1
        if SY.seq > 16000000 then SY.seq = 1 end
        seq = SY.seq
        key = tostring(pid) .. ":" .. tostring(seq)
        if type(seen) ~= "table" or seen[key] == nil then break end
    end
-- 载荷（前 13 段定长，之后是可选尾段）：
--   格式号|世界号|玩家编号|队伍|生命代数|序号|箭矢下标|qx|qy|qvx|qvy|蓄力‰|维度
    local payload = string.format("%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d",
        SY.FORMAT, WorldSerial(), pid, team, gen, seq, arrowIdx,
        Q(x, cell), Q(y, cell), Q(vx, cell), Q(vy, cell),
        math.floor(charge * 1000 + 0.5), dim)
    local colour = math.floor(tonumber(spec.colour) or 0)
    if colour >= 1 and colour <= 999 then payload = payload .. "|c" .. tostring(colour) end
    if type(spec.potionBase) == "string" and spec.potionBase:match("^[%w_]+$") then
        payload = payload .. "|b" .. spec.potionBase
    end
    if type(spec.potionKind) == "string" and spec.potionKind:match("^[%w_]+$") then
        payload = payload .. "|k" .. spec.potionKind
    end
    local loyalty = math.floor(tonumber(spec.loyalty) or 0)
    local impaling = math.floor(tonumber(spec.impaling) or 0)
    if loyalty > 0 or impaling > 0 then
        payload = payload .. string.format("|t%d:%d", loyalty, impaling)
    end
-- 穿透（piercing）必须进共同载荷：否则只有发射端的记录会穿透，
-- 其他端的物理层在第一目标处就销毁弩箭，表现和结算全部对不上。
    local piercing = math.floor(tonumber(spec.piercing) or 0)
    if piercing > 0 then
        if piercing > 4 then piercing = 4 end
        payload = payload .. "|p" .. tostring(piercing)
    end
    if #payload > 160 then
        PJ.Warn("shotlen", "shot payload too long: " .. #payload)
        return false
    end
-- 本地即时显示：发射端在事件回环前先看到自己这一箭（纯表现）
    SY.AddPreview(key, spec, dim, cell)
-- 发射端独有的随附字段（三叉戟的耐久 / 附魔）：只留在本机，等下建记录时贴上去
-- ★ 字段名不能用 local（Lua 关键字），统一叫 extra；带出生帧用于兜底回收
    if type(spec.extra) == "table" then
        SY.localExtras[key] = { data = spec.extra, born = Frame() }
    end
    if type(SendScriptEvent) ~= "function" then
-- 没有事件通道（离线调试 / 引擎未就绪）：本机建一份，靠 key 保证不会建第二份
        SY.Build({
            key = key, arrowIdx = arrowIdx, owner = pid, team = team,
            x = x, y = y, vx = vx, vy = vy, charge = charge, dim = dim,
            colour = (colour >= 1 and colour <= 999) and colour or nil,
            potionBase = spec.potionBase, potionKind = spec.potionKind,
            loyalty = loyalty, impaling = impaling, piercing = piercing,
        })
        return true
    end
    local ok = MCF_Invoke(SendScriptEvent, "MCF_ArrowShot",
        string.format("%q", payload), Target(), true)
    if ok ~= true then
-- 发不出去（通道被关 / 目标脚本不在）：同样退回本机建一份，绝不两端各建一份
        SY.Build({
            key = key, arrowIdx = arrowIdx, owner = pid, team = team,
            x = x, y = y, vx = vx, vy = vy, charge = charge, dim = dim,
            colour = (colour >= 1 and colour <= 999) and colour or nil,
            potionBase = spec.potionBase, potionKind = spec.potionKind,
            loyalty = loyalty, impaling = impaling, piercing = piercing,
        })
    end
    return true
end
--  建记录：共同事件与单机兜底共用同一个入口 ---------------------------
function SY.Build(o)
    if type(o) ~= "table" then return nil end
    local D = __MCF_SCOPE.Defs
    if D == nil then return nil end
    local arrowId = nil
    if type(D.ArrowIdAt) == "function" then arrowId = D.ArrowIdAt(o.arrowIdx) end
    if arrowId == nil then return nil end
    if not PJ.CanCreate() then
        PJ.Warn("cap", "CreateProjectile skipped: cap reached")
        SY.DropPreview(o.key)
        return nil
    end
    local frame = Frame()
    local rec = PJ.CreateProjectile(arrowId, o.x, o.y, o.vx, o.vy,
        o.owner, o.team, frame, nil, o.dim)
    if rec == nil then
        SY.DropPreview(o.key)
        return nil
    end
    rec.charge = tonumber(o.charge) or 0
-- 以下是"共同的记录字段"：所有端都由同一份载荷写入，形状必然一致
    if o.colour ~= nil then rec.potionColourIndex = o.colour end
    if o.potionBase ~= nil then rec.potionBase = o.potionBase end
    if o.potionKind ~= nil then rec.potionKind = o.potionKind end
    if o.loyalty ~= nil and (o.loyalty > 0 or (o.impaling or 0) > 0) then
        rec.returnOwner, rec.loyalty, rec.impaling = o.owner, o.loyalty, o.impaling
    end
-- 穿透层数：所有端由同一份载荷写入，物理层用 pierceLeft 决定何时销毁。
    if (tonumber(o.piercing) or 0) > 0 then
        rec.pierce = true
-- piercing N 命中 N+1 个目标：层数记 N+1，DM.OnHitPlayer 每次命中先减 1。
        rec.pierceLeft = math.floor(tonumber(o.piercing)) + 1
    end
-- 发射端独有字段（耐久 / 附魔）只在发射端这一份记录上生效，远端记录不带
    local extras = SY.localExtras[o.key]
    if type(extras) == "table" and type(extras.data) == "table" then
        local k, v
        for k, v in pairs(extras.data) do rec[k] = v end
        SY.localExtras[o.key] = nil
    end
-- 登记发射键：MCF_ArrowGone 靠它反查要销毁的记录
    if o.key ~= nil then SY.shotSeq[rec.id] = o.key end
    SY.DropPreview(o.key)
    return rec
end
--  接收：发射
function SY.OnShot(params)
    if type(params) ~= "string" then return false end
    local seg = {}
    for part in (params .. "|"):gmatch("(.-)|") do seg[#seg + 1] = part end
    if tonumber(seg[1]) == SY.FORMAT then return SY.OnShotCurrent(seg, params) end
    return SY.OnShotLegacy(seg, params)
end
-- 当前格式：13 段定长 + 可选尾段（c 颜色 / b 色键 / k 瓶型 / t 附魔）
function SY.OnShotCurrent(seg, params)
    local world = tonumber(seg[2])
    local pid = tonumber(seg[3])
    local teamS = tonumber(seg[4])
    local gen = tonumber(seg[5])
    local seq = tonumber(seg[6])
    local idx = tonumber(seg[7])
    local qx, qy = tonumber(seg[8]), tonumber(seg[9])
    local qvx, qvy = tonumber(seg[10]), tonumber(seg[11])
    local charge = tonumber(seg[12])
    local dim = tonumber(seg[13])
    if world == nil or pid == nil or seq == nil or idx == nil then return false end
    if qx == nil or qy == nil or qvx == nil or qvy == nil then return false end
-- 世界号必须对上：换局后上一局的迟到包一律作废
    if world ~= WorldSerial() then return false end
    if pid < 1 or pid > 159999 or seq < 1 or seq > 16000000 then return false end
    if idx < 1 or idx > 4095 then return false end
    if math.abs(qx) > 16000000 or math.abs(qy) > 16000000 then return false end
    if math.abs(qvx) > 16000000 or math.abs(qvy) > 16000000 then return false end
    if charge == nil or charge ~= charge or charge < 0 or charge > 1000 then charge = 0 end
    if dim == nil or dim < 0 or dim > 255 then dim = 0 end
-- 队伍按"玩家编号反查到的客户端"取，防伪造：不能自称别队
    local client = math.floor(pid / 10000)
    local team = teamS or 0
    if type(GetClientTeamId) == "function" then
        local okC, t = MCF_Invoke(GetClientTeamId, client)
        if okC then team = math.floor(tonumber(t) or 0) end
    end
-- 生命代数：发射者已经死过一次（复活了）→ 这一箭属于上一条命，丢掉
    if gen ~= nil and gen > 0 then
        local nowGen = SY.OwnerGeneration(pid)
        if nowGen > 0 and nowGen ~= gen then return false end
    end
    local key = tostring(pid) .. ":" .. tostring(seq)
    local frame = Frame()
    if ShotSeen(key, frame) then
-- 重复包：本机若还挂着同键预览，一并撤掉 —— 真实记录已经在，预览不该继续画
        SY.DropPreview(key)
        return false
    end
    local cell = CellSize()
    local colour, base, kind, loyalty, impaling, piercing = nil, nil, nil, 0, 0, 0
    for i = 14, #seg do
        local s = seg[i]
        if type(s) == "string" and #s > 1 then
            local tag, rest = string.sub(s, 1, 1), string.sub(s, 2)
            if tag == "c" then
                local ci = math.floor(tonumber(rest) or 0)
                if ci >= 1 and ci <= 999 then colour = ci end
            elseif tag == "b" then
                if rest:match("^[%w_]+$") then base = rest end
            elseif tag == "k" then
                if rest:match("^[%w_]+$") then kind = rest end
            elseif tag == "t" then
                local lo, im = rest:match("^(%d+):(%d+)$")
                loyalty = math.floor(tonumber(lo) or 0)
                impaling = math.floor(tonumber(im) or 0)
                if loyalty > 3 or impaling > 5 then loyalty, impaling = 0, 0 end
            elseif tag == "p" then
                piercing = math.floor(tonumber(rest) or 0)
                if piercing < 0 or piercing > 4 then piercing = 0 end
            end
        end
    end
    local rec = SY.Build({
        key = key, arrowIdx = idx, owner = pid, team = team,
        x = UnQ(qx, cell), y = UnQ(qy, cell),
        vx = UnQ(qvx, cell), vy = UnQ(qvy, cell),
        charge = charge / 1000, dim = dim,
        colour = colour, potionBase = base, potionKind = kind,
        loyalty = loyalty, impaling = impaling, piercing = piercing,
    })
    if rec == nil then
-- 建不出来（上限 / 定义没注册）：把去重键撤掉，别让"重发一次就能成功"的包被当重复丢掉
        local s = PJ.EnsureShared()
        if type(s) == "table" and type(s.shots) == "table" then s.shots[key] = nil end
        return false
    end
-- 远端听不到的出手音效在这里补：药水射弹的 throw 与弓同源
    if rec.arrow == "splash_potion_shot" then
        if type(Grid) == "table" and type(Grid.Sound) == "table"
            and type(Grid.Sound.Throwable) == "function" then
            MCF_Invoke(Grid.Sound.Throwable, "splash_potion", "throw", rec.x, rec.y)
        end
    end
    return true
end
-- 旧格式（9 / 10 / 11 段浮点文本）：只在恢复旧存档、连通旧客户端时出现。
-- 语义照旧：owner 用 c*10000+1 合成、维度取载荷第 10 段、颜色取第 11 段。
function SY.OnShotLegacy(seg, params)
    local client, gen, seq, arrowIdx, x, y, vx, vy, charge, dimS, colourS =
        params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|(%d+)|(%d+)$")
    if client == nil then
        client, gen, seq, arrowIdx, x, y, vx, vy, charge, dimS =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|(%d+)$")
    end
    if client == nil then
        client, gen, seq, arrowIdx, x, y, vx, vy, charge =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)$")
    end
    if client == nil then return false end
    local c = tonumber(client)
    local sq = tonumber(seq)
    local idx = tonumber(arrowIdx)
    local px, py = tonumber(x), tonumber(y)
    local pvx, pvy = tonumber(vx), tonumber(vy)
    local ch = tonumber(charge)
    if c == nil or sq == nil or idx == nil then return false end
    if not Finite(px) or not Finite(py) or not Finite(pvx) or not Finite(pvy) then return false end
    if ch == nil or ch ~= ch then ch = 0 end
    if math.abs(px) > 1e7 or math.abs(py) > 1e7 then return false end
    if math.abs(pvx) > 1e5 or math.abs(pvy) > 1e5 then return false end
    local key = tostring(c) .. ":" .. tostring(sq)
    local frame = Frame()
    if ShotSeen(key, frame) then return false end
    local team = 0
    if type(GetClientTeamId) == "function" then
        local okT, t = MCF_Invoke(GetClientTeamId, c)
        if okT then team = math.floor(tonumber(t) or 0) end
    end
    local shotDim = 0
    if dimS ~= nil then shotDim = math.floor(tonumber(dimS) or 0) end
    local colour = nil
    if colourS ~= nil then
        local ci = math.floor(tonumber(colourS) or 0)
        if ci >= 1 and ci <= 999 then colour = ci end
    end
    return SY.Build({
        key = key, arrowIdx = idx, owner = c * 10000 + 1, team = team,
        x = px, y = py, vx = pvx, vy = pvy, charge = ch, dim = shotDim,
        colour = colour,
    }) ~= nil
end
-- 排队一条销毁通知（由 Projectile.Destroy 调用）
function SY.QueueGone(id, reason)
    local key = SY.shotSeq[tonumber(id) or -1]
    if key == nil then return end
    SY.shotSeq[tonumber(id) or -1] = nil
    SY.pendingGone[#SY.pendingGone + 1] = { key = key, reason = math.floor(reason or 0) }
end
-- 帧末：把攒下的销毁通知发出去（payload = "玩家编号:seq|reason"）
function SY.FlushGone()
    if #SY.pendingGone == 0 then return end
    if type(SendScriptEvent) ~= "function" then
        SY.pendingGone = {}
        return
    end
    local target = Target()
    for i = 1, #SY.pendingGone do
        local g = SY.pendingGone[i]
        local payload = tostring(g.key) .. "|" .. tostring(g.reason)
        MCF_Invoke(SendScriptEvent, "MCF_ArrowGone",
            string.format("%q", payload), target, true)
    end
    SY.pendingGone = {}
end
--  接收：销毁
local function FindByKey(key)
    for id, s in pairs(SY.shotSeq) do
        if s == key then return id end
    end
    return nil
end
-- 旧格式包（裸 seq，没有玩家编号）：按键的后缀尽力匹配。旧包本身不带
-- 发射端身份，多发射端同号时无法分辨 —— 尽力而为，新包不受影响。
local function FindByLegacySeq(seq)
    local suffix = ":" .. tostring(seq)
    for id, s in pairs(SY.shotSeq) do
        if type(s) == "string" and string.sub(s, -#suffix) == suffix then
            return id
        end
    end
    return nil
end
function SY.OnGone(params)
    if type(params) ~= "string" then return false end
    local id, reason = nil, nil
-- 新格式："玩家编号:seq|reason"
    local cS, seqS, reasonS = params:match("^([^|:]+):([^|]+)|([%-]?%d+)$")
    if cS ~= nil then
        reason = tonumber(reasonS) or 0
        id = FindByKey(tostring(cS) .. ":" .. tostring(seqS))
    else
-- 旧格式："seq|reason"（老版本客户端发的，没有发射端身份）
        local seqOnly, reason2 = params:match("^([^|]+)|([%-]?%d+)$")
        if seqOnly == nil then return false end
        reason = tonumber(reason2) or 0
        id = FindByLegacySeq(seqOnly)
    end
    if id ~= nil then
        SY.shotSeq[id] = nil
        PJ.Destroy(id, reason)
        return true
    end
    return false
end
--  重置（换局 / 回放）
function SY.Reset()
    SY.seq = 0
    SY.shotSeq = {}
    SY.pendingGone = {}
    SY.localExtras = {}
    SY.ClearPreviews()
end
