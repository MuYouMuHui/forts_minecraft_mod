--  ranged/07_sync.lua —— 射弹的网络同步
local __MCF_SCOPE = MCFModules.ranged
local PJ = __MCF_SCOPE.Projectile
local SY = {}
__MCF_SCOPE.Sync = SY
-- 本机发送计数（每个发射者独立）
SY.seq = 0
-- 已发出的箭 id -> 发射键 "客户端号:seq"（收到 Gone 时反查要销毁哪一支）。
-- ★ 键必须带客户端号：每个发射端的 seq 独立计数，两个客户端的第 5 支箭都是
--   "seq=5"，裸 seq 互相撞号会找错箭、销毁别人的箭。
-- ★ 远端也必须登记：OnShot 建记录时把广播里带来的 (client, seq) 记进同一张表。
--   data 各端独立演化、销毁全靠 MCF_ArrowGone 反查 —— 远端不登记就永远查不到
--   id，销毁静默失败。表现：钓鱼竿收杆后其他客户端残留鱼线（记录没人清，
--   T.Draw 每帧继续给死鱼饵画线，直到鱼饵寿命到期才消失）。
SY.shotSeq = {}
-- 待发的销毁通知（物理帧里攒，帧末统一发）
SY.pendingGone = {}
--  发送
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
-- 广播一条发射消息
-- colour 可选：药水颜色序号（1~3 位数字，序号表在 potions/10_fx.lua）。
-- 只有药水射弹会传它，其余射弹照旧 10 段 —— 老客户端不需要认识这一段。
function SY.BroadcastShot(rec, charge, frame, colour)
    if rec == nil then return false end
    if type(SendScriptEvent) ~= "function" then return false end
    local D = __MCF_SCOPE.Defs
    local arrowIdx = 0
    if D ~= nil and type(D.ArrowIndex) == "function" then
        arrowIdx = D.ArrowIndex(rec.arrow)
    end
    if arrowIdx <= 0 then return false end
    local myClient = LocalClient()
    SY.seq = (tonumber(SY.seq) or 0) + 1
    if SY.seq > 16000000 then SY.seq = 1 end
    SY.shotSeq[rec.id] = tostring(myClient) .. ":" .. tostring(SY.seq)
    local gen = 0
    if type(data) == "table" then
        gen = math.floor(tonumber(data.mcfFrame) or 0)
    end
-- 第 10 段 = 发射者所在的维度：远端按它建箭（收端本机视图维度不一定是
-- 箭的维度，人在下界射箭、观战视角停在主世界时也要画在下界）。
    local payload = string.format("%d|%d|%d|%d|%.2f|%.2f|%.2f|%.2f|%.3f|%d",
        myClient, gen, SY.seq, arrowIdx,
        rec.x or 0, rec.y or 0, rec.vx or 0, rec.vy or 0,
        tonumber(charge) or 0, math.floor(tonumber(rec.dim) or 0))
-- 第 11 段（可选）= 颜色序号：远端复制品按它挑同一色的表现特效。
-- 缺这一段就是旧格式，收端按 10 段解析，不报错。
    local colourIndex = math.floor(tonumber(colour) or 0)
    if colourIndex >= 1 and colourIndex <= 999 then
        payload = payload .. "|" .. tostring(colourIndex)
    end
    if rec.arrow == "trident" and ((rec.loyalty or 0) > 0 or (rec.impaling or 0) > 0) then
        payload = payload .. string.format("|t%d:%d:%d", rec.owner, rec.loyalty or 0, rec.impaling or 0)
    end
    if #payload > 120 then
        PJ.Warn("shotlen", "shot payload too long: " .. #payload)
        return false
    end
    local target = ""
    if type(MCF_Target) == "function" then
        local ok, t = MCF_Invoke(MCF_Target, "_mcf_players")
        if ok and type(t) == "string" then target = t end
    end
    local ok = MCF_Invoke(SendScriptEvent, "MCF_ArrowShot",
        string.format("%q", payload), target, true)
    return ok == true
end
-- 排队一条销毁通知（由 Projectile.Destroy 调用）
function SY.QueueGone(id, reason)
    local key = SY.shotSeq[tonumber(id) or -1]
    if key == nil then return end
    SY.shotSeq[tonumber(id) or -1] = nil
    SY.pendingGone[#SY.pendingGone + 1] = { key = key, reason = math.floor(reason or 0) }
end
-- 帧末：把攒下的销毁通知发出去（payload = "client:seq|reason"）
function SY.FlushGone()
    if #SY.pendingGone == 0 then return end
    if type(SendScriptEvent) ~= "function" then
        SY.pendingGone = {}
        return
    end
    local target = ""
    if type(MCF_Target) == "function" then
        local ok, t = MCF_Invoke(MCF_Target, "_mcf_players")
        if ok and type(t) == "string" then target = t end
    end
    for i = 1, #SY.pendingGone do
        local g = SY.pendingGone[i]
        local payload = tostring(g.key) .. "|" .. tostring(g.reason)
        MCF_Invoke(SendScriptEvent, "MCF_ArrowGone",
            string.format("%q", payload), target, true)
    end
    SY.pendingGone = {}
end
--  接收：发射
function SY.OnShot(params)
    if type(params) ~= "string" then return false end
    local body, returnOwner, loyalty, impaling = params:match("^(.-)|t(%d+):(%d+):(%d+)$")
    if body then
        returnOwner, loyalty, impaling = tonumber(returnOwner), tonumber(loyalty), tonumber(impaling)
        if returnOwner < 1 or returnOwner > 159999 or loyalty > 3 or impaling > 5 then return false end
        params = body
    end
-- 新格式 11 段（末段是药水颜色序号，可选）；10 段（带发射端维度）；
-- 旧格式 9 段（没有维度段，按主世界兜底）。缺哪段就按对应的旧格式解析。
    local client, gen, seq, arrowIdx, x, y, vx, vy, charge, dimS, colourS =
        params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|(%d+)|(%d+)$")
    if client == nil then
        client, gen, seq, arrowIdx, x, y, vx, vy, charge, dimS, colourS =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|([%-%d%.]+)|(%d+)$")
    end
    local shotDim = nil
    if dimS ~= nil then shotDim = math.floor(tonumber(dimS) or 0) end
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
    if px == nil or py == nil or pvx == nil or pvy == nil then return false end
    if px ~= px or py ~= py or pvx ~= pvx or pvy ~= pvy then return false end
    if ch == nil or ch ~= ch then ch = 0 end
    if math.abs(px) > 1e7 or math.abs(py) > 1e7 then return false end
    if math.abs(pvx) > 1e5 or math.abs(pvy) > 1e5 then return false end
-- 自己发的包：本机已经建过这支箭，跳过（否则会出现两支重叠的箭）
    if c == LocalClient() then return false end
    local D = __MCF_SCOPE.Defs
    local arrowId = nil
    if D ~= nil and type(D.ArrowIdAt) == "function" then arrowId = D.ArrowIdAt(idx) end
    if arrowId == nil then return false end
-- 队伍按"发送者客户端"反查（防伪造：不能自称别队）
    local team = 0
    if type(GetClientTeamId) == "function" then
        local ok, t = MCF_Invoke(GetClientTeamId, c)
        if ok then team = math.floor(tonumber(t) or 0) end
    end
    local frame = 0
    if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
-- 远端 owner 用 "客户端号 * 10000 + 1" 合成（只用于绘制与友伤判定，
--   不会成为权威伤害的发起端 —— 伤害只由发射端发）
    local owner = c * 10000 + 1
    local rec = PJ.CreateProjectile(arrowId, px, py, pvx, pvy, owner, team, frame, nil)
    if rec == nil then return false end
    rec.charge = ch
    rec.remote = true
    if arrowId == "trident" and body then
        rec.returnOwner, rec.loyalty, rec.impaling = returnOwner, loyalty, impaling
    end
-- ★ 箭的维度归属以发射端声明为准：CreateProjectile 盖的是收端本机视图维度，
--   收端视角停在别的维度时（观战 / 切维度途中）会把箭盖错维度。
    if shotDim ~= nil then rec.dim = shotDim end
-- 颜色序号（可选第 11 段）：只给本机表现层挑同色特效，不参与物理与结算。
-- 超出 1~3 位数字的脏载荷直接丢掉，按"没带颜色"处理。
    if colourS ~= nil then
        local ci = math.floor(tonumber(colourS) or 0)
        if ci >= 1 and ci <= 999 then rec.potionColourIndex = ci end
    end
-- ★ 登记发射键（本地 rec.id -> 原发射端的 "client:seq"）：MCF_ArrowGone 靠它
--   反查要销毁的记录。各端 data 独立演化，收杆这类"只有发射端会做的销毁"
--   全靠这条通道传到远端 —— 不登记远端就永远销毁不掉（钓鱼竿残线的根因）。
    SY.shotSeq[rec.id] = tostring(c) .. ":" .. tostring(sq)
-- 远端听不到的出手音效在这里补：药水射弹的 throw 与弓同源
    if arrowId == "splash_potion_shot" then
        if type(Grid) == "table" and type(Grid.Sound) == "table"
            and type(Grid.Sound.Throwable) == "function" then
            MCF_Invoke(Grid.Sound.Throwable, "splash_potion", "throw", px, py)
        end
    end
-- 远端箭不参与伤害（Damage.IsAuthority 会因 ownerClient ~= 本机而返回 false）
    return true
end
--  接收：销毁
local function FindByKey(key)
    for id, s in pairs(SY.shotSeq) do
        if s == key then return id end
    end
    return nil
end
-- 旧格式包（裸 seq，没有客户端号）：按键的后缀尽力匹配。旧包本身不带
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
-- 新格式："client:seq|reason"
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
end
