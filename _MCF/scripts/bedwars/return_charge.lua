-- scripts/bedwars/return_charge.lua —— 回城火药：右键起 5 秒读条，到点传回本队家岛
-- ★ 计时全部挂在共同帧号上（data.mcfFrame 同帧号），不用本机时间、不做延时调用。
-- ★ 扣物 / 退还 / 读条条目都只在广播处理器里写，各端同一共同帧得到同一结果。
-- ★ 传送只由玩家自己的客户端执行：actor 位置是本机表现，跨端靠姿态流收敛。
Grid = Grid or {}
Grid.BedWarsReturn = Grid.BedWarsReturn or {}
local R = Grid.BedWarsReturn
R.ITEM = "gunpowder"        -- 触发物品
R.DATA = "mcfBWReturn"      -- 共同表：pid -> { startFrame=, token=, homeX=, homeY= }
R.TOKEN_DATA = "mcfBWReturnTokens"  -- 共同幂等表：token -> true
R.FRAMES = 125              -- 5 秒 × 25 物理帧
R.MOVE_EPS = 0.15           -- 横向速度死区（格/秒）：低于它不算"在移动"
R.MAX_FRAMES = 500          -- startFrame 早于"现在 - 它"视为脏数据，直接丢弃
R.pending = {}              -- 本机待发的取消请求（共同帧统一广播）
-- 本机日志（正文英文，避免窄接口写中文）
local function SubLog(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.BWReturn] " .. tostring(text))
    end
end
-- 物理帧率与单位
local function FrameNow()
    if type(data) == "table" then
        return math.floor(tonumber(data.mcfFrame) or 0)
    end
    return 0
end
local function CellUnit()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local unit = tonumber(Grid.Grid.cellSize)
        if unit ~= nil and unit > 0 then return unit end
    end
    return 128
end
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and (tonumber(sign) == 1 or tonumber(sign) == -1) then
            return tonumber(sign)
        end
    end
    return 1
end
-- 本机身份：与 throwables / ranged 同一口径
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
-- 只有玩家自己的客户端拿得到本端模拟的人物
local function IsAuthority(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return false end
    if type(GetLocalClientIndex) ~= "function" then return false end
    local ok, index = MCF_Invoke(GetLocalClientIndex)
    if not ok then return false end
    return math.floor(n / 10000) == math.floor(tonumber(index) or 0)
end
R.IsAuthority = IsAuthority
-- 本机表现（HUD 读条 / 屏幕提示）只能给自己看：广播处理器在**所有端**都会跑，
-- 少这一层过滤就会把别人的读条和提示刷到每个玩家屏幕上。
local function IsMine(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return false end
    if IsAuthority(n) == true then return true end
    local me = LocalPid()
    return me ~= nil and me == n
end
R.IsMine = IsMine
local function Shared()
    if type(data) ~= "table" then return nil end
    local tbl = data[R.DATA]
    if type(tbl) ~= "table" then
        tbl = {}
        data[R.DATA] = tbl
    end
    return tbl
end
local function Tokens()
    if type(data) ~= "table" then return nil end
    local tbl = data[R.TOKEN_DATA]
    if type(tbl) ~= "table" then
        tbl = {}
        data[R.TOKEN_DATA] = tbl
    end
    return tbl
end
-- 提示：床战 HUD toast（缺目标模组时静默）
local function Toast(key, fallback)
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.Toast) == "function" then
        return MCF_Invoke(Grid.BedWars.Toast, key, fallback)
    end
    return false
end
R.Toast = Toast
-- 读条提示行：控件名固定，全程只建一次，剩下只改文字
R.HUD_ID = "MCF_BW_RETURN"
-- 单次显示时长（秒）：DynamicUI_Update 不续期，必须覆盖整段读条
R.HUD_SECONDS = R.FRAMES / 25 + 1
-- 本机是否已有该行：只在本机有效，不写 data
local hudShown = false
-- 上一次刷到 HUD 上的秒数：只有秒数真的变了才下发 SetText。
-- 原来的判据是 (left % 25) == 0 —— 要求剩余帧数正好落在 25 的整数倍上，
-- 但读条起点 startFrame 是任意物理帧，left 几乎永远不会被 25 整除，
-- 结果倒计时建好第一行之后就再也不刷新（一直停在 "5 秒"）。
-- 改成"按秒变化"判断，既修了这个 bug，也不比原来多写几次。
local lastShownSec = nil
-- 剩余帧数 -> 秒（向上取整，和 HudTextOf 同一口径）
local function SecOf(leftFrames)
    return math.max(0, math.ceil((tonumber(leftFrames) or 0) / 25))
end
-- 文案：剩余帧数 -> 当前语言的读条文本
function R.HudTextOf(leftFrames)
    local seconds = math.max(0, math.ceil((tonumber(leftFrames) or 0) / 25))
-- 中文走宽字符表：读条秒数只有 0~5，按秒取整句宽串，避免运行时拼宽串
    if type(MCF_DuiTipText) == "function" then
        local text, wide = MCF_DuiTipText("mcf_bw_return_tick_" .. tostring(seconds), nil)
        if wide == true then return text end
        local generic, wide2 = MCF_DuiTipText("mcf_bw_return_tick", nil)
        if wide2 == true then return generic end
    end
    local zh = string.format("回城倒计时 %d 秒", seconds)
    local en = string.format("Returning in %ds", seconds)
    local text = zh
    if type(MCFPlayers) == "table" and type(MCFPlayers.LangPick) == "function" then
        local ok, picked = MCF_Invoke(MCFPlayers.LangPick, zh, en)
        if ok and type(picked) == "string" then text = picked end
    end
    return text
end
-- 提示行颜色：浅蓝
local function HudColour()
    if type(Colour) ~= "function" then return nil end
    local ok, value = MCF_Invoke(Colour, 180, 220, 255, 255)
    if ok then return value end
    return nil
end
-- 建行：仅在还没有行时调用
-- ★ 不看 DUI 的返回值：跨脚本拿到的 id 可能丢失，误判会变成每帧重建（屏幕闪烁）
function R.HudShow(leftFrames)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", R.HUD_ID,
        R.HudTextOf(leftFrames), R.HUD_SECONDS, HudColour())
    hudShown = true
    return true
end
-- 更新行：已有行时只改文字，不重建
function R.HudUpdate(leftFrames)
    if not hudShown then return R.HudShow(leftFrames) end
    if type(MCF_DynamicUI_Update) ~= "function" then return false end
    MCF_Invoke(MCF_DynamicUI_Update, R.HUD_ID, R.HudTextOf(leftFrames))
    return true
end
-- 撤行：读条结束 / 被打断 / 脏数据丢弃时调用，按名字直接删
function R.HudKill()
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, R.HUD_ID)
    end
    hudShown = false
    return true
end
-- 兼容入口：没有行就建，有行就更新
function R.HudText(leftFrames)
    if hudShown then return R.HudUpdate(leftFrames) end
    return R.HudShow(leftFrames)
end
-- 家岛坐标：三条来源，与复活点口径一致（出生点 -> 岛心几何 -> 老坐标兜底）
function R.HomePoint(teamId)
    local team = math.floor(tonumber(teamId) or 0)
    if team <= 0 then return nil end
    local bw = (type(Grid) == "table") and Grid.BedWars or nil
    if type(data) == "table" and type(data.mcfBWSpawns) == "table"
        and type(bw) == "table" and tonumber(data.mcfBWSpawnVer) == tonumber(bw.SPAWN_VERSION) then
        for index = 1, #data.mcfBWSpawns do
            local entry = data.mcfBWSpawns[index]
            if type(entry) == "table"
                and math.floor(tonumber(entry.team) or 0) == team then
                local x = tonumber(entry.x)
                local y = tonumber(entry.y)
                if x ~= nil and y ~= nil then return x, y end
            end
        end
    end
    if type(bw) == "table" then
        if type(bw.SpawnPointFor) == "function" then
            local ok, x, y = MCF_Invoke(bw.SpawnPointFor, nil, team, 0, 1)
            if ok and x ~= nil and y ~= nil then return x, y end
        end
        if type(bw.HomeSpawnFallback) == "function" then
            local ok, x, y = MCF_Invoke(bw.HomeSpawnFallback, team, 0, 1)
            if ok and x ~= nil and y ~= nil then return x, y end
        end
    end
    return nil
end
-- 传送：只在本端模拟的人物上落地（actor 位置不进共同表）
function R.TeleportLocal(pid, x, y)
    if IsAuthority(pid) ~= true then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.ActorOf) ~= "function" then
        return false
    end
    local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    if not okA or type(actor) ~= "table" then return false end
    if actor.dead == true or actor.vitalsDown == true then return false end
    if type(actor.SetPosition) ~= "function" then return false end
    local cell = CellUnit()
    local up = UpSign()
    MCF_Invoke(actor.SetPosition, actor, x, y + up * cell * 0.3)
    local control = (type(MCFActors) == "table") and MCFActors.Control or nil
    if type(control) == "table" and type(control.SettleOnGround) == "function" then
        MCF_Invoke(control.SettleOnGround, actor, MCFActors.Config or {})
    end
    if type(MCFPlayers.Vitals) == "table"
        and type(MCFPlayers.Vitals.ResetFall) == "function" then
        MCF_Invoke(MCFPlayers.Vitals.ResetFall)
    end
    actor.pearlSqueezeSafe = true
-- 传送落地立即广播一次位置，让基地陷阱与远端即时拿到新坐标
    if type(MCFPlayers) == "table" and type(MCFPlayers.Remote) == "table"
        and type(MCFPlayers.Remote.SendPose) == "function" then
        MCF_Invoke(MCFPlayers.Remote.SendPose, actor, true)
    end
    return true
end
-- 右键入口（本机）：只发共同事件，不碰共同记录
function R.OnUse(ctx)
    if type(ctx) ~= "table" then return false end
    if type(data) ~= "table" or tostring(data.mcfMode) ~= "bedwars" then return false end
    local pid = LocalPid()
    if pid == nil then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.ActorOf) ~= "function" then return false end
    local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    if not okA or type(actor) ~= "table" then return false end
-- 本机预检：手上真有一份才发事件，免得白刷一条广播（副手也算持有）
    local found = false
    if type(MCFPlayers.Slots) == "function" then
        local okS, slots = MCF_Invoke(MCFPlayers.Slots, actor)
        if okS and type(slots) == "table" then
            for _, entry in pairs(slots) do
                if type(entry) == "table" and entry.item == R.ITEM
                    and (tonumber(entry.count) or 0) > 0 then
                    found = true
                    break
                end
            end
        end
    end
    if not found and type(MCFPlayers.Offhand) == "function" then
        local okO, oh = MCF_Invoke(MCFPlayers.Offhand, pid)
        if okO and type(oh) == "table" and oh.item == R.ITEM then found = true end
    end
    if not found then return false end
-- 已经在读条：吞掉这次右键并提示，不再发事件
    local existing = (type(data) == "table") and data[R.DATA] or nil
    if type(existing) == "table" and existing[pid] ~= nil then
        Toast("mcf_bw_return_busy", "已经有一份回城火药在计时")
        if ctx ~= nil then ctx.handled = true end
        return true
    end
    if type(MCF_BW_Send) ~= "function" then return false end
    local frame = FrameNow()
    local token = string.format("ret_%d_%d", pid, frame)
    local okSend, sent = MCF_Invoke(MCF_BW_Send, "MCF_BW_ReturnStart",
        string.format("%d|%d|%s", pid, frame, token))
    if not (okSend and sent == true) then return false end
    if ctx ~= nil then ctx.handled = true end
    return true
end
-- 共同帧落地：幂等 -> 忙门 -> 扣物 -> 记条目
function R.Begin(params)
    if type(data) ~= "table" then return false end
    local pidS, frameS, token = tostring(params or ""):match("^(%d+)|(%d+)|([%w_]+)$")
    local pid = tonumber(pidS)
    local startFrame = tonumber(frameS)
    if pid == nil or pid <= 0 or startFrame == nil or type(token) ~= "string" then
        return false
    end
    local tokens = Tokens()
    local shared = Shared()
    if tokens == nil or shared == nil then return false end
    if tokens[token] == true then return false end
-- 忙门：同一个人已经有一条在读条，不重复扣物
    if shared[pid] ~= nil then
        tokens[token] = true
        return false
    end
    local rec = nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local okR, got = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if okR and type(got) == "table" then rec = got end
    end
    if rec == nil then return false end
    local team = tonumber(rec.teamId) or 0
    local x, y = R.HomePoint(team)
    if x == nil or y == nil then
        tokens[token] = true
        if IsMine(pid) then Toast("mcf_bw_return_no_home", "找不到本队家岛，回城取消") end
        SubLog("no home team=" .. tostring(team) .. " pid=" .. tostring(pid))
        return false
    end
-- 扣物：共同上下文消耗（扣减 + 版本号 + 聚合重建），扣不到就不开始
    if type(MCFPlayers.ConsumeItem) ~= "function" then return false end
    local okC, used = MCF_Invoke(MCFPlayers.ConsumeItem, pid, R.ITEM, 1)
    if not okC or (tonumber(used) or 0) <= 0 then
        tokens[token] = true
        return false
    end
    tokens[token] = true
    shared[pid] = {
        startFrame = math.floor(startFrame),
        token = token,
        homeX = x,
        homeY = y,
        hurtAt = tonumber(rec.vitals and rec.vitals.regenPauseUntil) or 0,
    }
    if IsMine(pid) then Toast("mcf_bw_return_start", "回城火药：5 秒后回到主岛") end
-- 读条起手清掉横向惯性，否则松键后的滑行会立刻判成"移动打断"
    if IsAuthority(pid) then
        local control = (type(MCFActors) == "table") and MCFActors.Control or nil
        if type(control) == "table" and type(control.SetSprint) == "function" then
            MCF_Invoke(control.SetSprint, false)
        end
        if type(MCFPlayers.ActorOf) == "function" then
            local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
            if okA and type(actor) == "table" and type(actor.moveState) == "table" then
                actor.moveState.vx = 0
            end
        end
    end
    return true
end
-- 打断：清条目 + 退还 1 份
-- ★ 退款必须检查 AddItem 的返回值：背包满时 AddItem 会失败，
--   旧代码不看返回值就当退成功了，那一份火药直接蒸发 —— 这就是
--   "部分情况下会卡掉返回物品" 的第一条路径。
--   退不掉就当场丢到人物脚下（走 mcf_items_drop_from_player），不静默吞物。
function R.Cancel(params)
    if type(data) ~= "table" then return false end
    local pidS, token = tostring(params or ""):match("^(%d+)|([%w_]+)$")
    local pid = tonumber(pidS)
    if pid == nil or pid <= 0 or type(token) ~= "string" then return false end
    local shared = Shared()
    if shared == nil then return false end
    local entry = shared[pid]
    if type(entry) ~= "table" or entry.token ~= token then return false end
    shared[pid] = nil
    R.Refund(pid, entry)
    if IsMine(pid) then
        R.HudKill()
        lastShownSec = nil
        Toast("mcf_bw_return_interrupted", "回城已中断，火药已退还")
    end
    return true
end
-- 退还一份回城火药：先塞背包，塞不下就丢在地上，绝不静默吞物
function R.Refund(pid, entry)
    local n = 1
    local okAdd, added = false, 0
    if type(MCFPlayers) == "table" and type(MCFPlayers.AddItem) == "function" then
        okAdd, added = MCF_Invoke(MCFPlayers.AddItem, pid, R.ITEM, n)
    end
    local left = n
    if okAdd and type(added) == "number" then
        left = n - math.floor(added)
    end
    if left <= 0 then return true end
-- 背包满了：落到人物脚下。没有落点信息时按家岛坐标兜底。
    local x, y = nil, nil
    if type(entry) == "table" then
        x, y = tonumber(entry.homeX), tonumber(entry.homeY)
    end
    if type(MCFPlayers) == "table" and type(MCFPlayers.ActorOf) == "function" then
        local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
        if okA and type(actor) == "table" then
            x, y = tonumber(actor.x) or x, tonumber(actor.y) or y
        end
    end
    if type(mcf_items_drop_from_player) == "function" then
        local okDrop, dropped = MCF_Invoke(mcf_items_drop_from_player, R.ITEM, left, x, y)
        if okDrop and dropped ~= false then return true end
    end
    SubLog("refund drop failed pid=" .. tostring(pid) .. " left=" .. tostring(left))
    return false
end
-- 打断判定 1：真的在往某个方向移动（按键 + 有横向速度，两者都要）
-- 只看按键会误判：惯性滑行 / 起手清零的那一帧都可能还留着一个方向键
local function PlayerMoved(pid)
    local control = (type(MCFActors) == "table") and MCFActors.Control or nil
    local cfg = (type(MCFActors) == "table") and MCFActors.Config or nil
    if type(control) ~= "table" or type(cfg) ~= "table" then return false end
    if type(control.AnyActionKeyHeld) ~= "function" then return false end
    local ok, held = MCF_Invoke(control.AnyActionKeyHeld, cfg)
    if not ok or held ~= true then return false end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.ActorOf) ~= "function" then
        return true
    end
    local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
    if not okA or type(actor) ~= "table" then return true end
-- 死区：惯性滑行到几乎停下时不算"在移动"
    local speed = math.abs(tonumber(actor.speedX) or 0)
    return speed > R.MOVE_EPS
end
-- 打断判定 2：挨过打（受害者记录里的 regenPauseUntil 只在 ApplyDamage 里被推后）
-- 它存的是绝对帧号，所以判"比读条起手时更大"就是起手之后又挨了一下。
local function PlayerHurt(pid, baseline)
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.RawRecord) ~= "function" then
        return false
    end
    local okR, rec = MCF_Invoke(MCFPlayers.RawRecord, pid)
    if not okR or type(rec) ~= "table" or type(rec.vitals) ~= "table" then return false end
    local now = tonumber(rec.vitals.regenPauseUntil) or 0
    local base = tonumber(baseline) or 0
    return now > base
end
R.PlayerMoved = PlayerMoved
R.PlayerHurt = PlayerHurt
-- 共同物理帧：到点传送 / 排入打断请求 / 每秒刷读条
function R.Update(frame)
    if type(data) ~= "table" then return end
    local shared = data[R.DATA]
    if type(shared) ~= "table" then return end
    local f = math.floor(tonumber(frame) or 0)
    local moving = nil
    for pid, entry in MCF_SortedPairs(shared) do
        local start = math.floor(tonumber(entry.startFrame) or f)
        local left = (start + R.FRAMES) - f
-- 脏数据判定必须排在"到点"之前：startFrame 落在未来说明是上一局残留，
-- 它的 left 一定 > 0 不会走到这里；而落后太多的陈年条目 left <= 0 会先命中，
-- 于是新局开局被一条旧读条直接传送。两种都先丢掉。
        if start > f or (f - start) > R.MAX_FRAMES then
            shared[pid] = nil
            if IsMine(pid) then R.HudKill() end
            SubLog("drop stale pid=" .. tostring(pid)
                .. " start=" .. tostring(start) .. " frame=" .. tostring(f))
        elseif left <= 0 then
            shared[pid] = nil
-- 本机读条走到 0：先把文字刷成 0 秒，再撤掉整行
-- ★ lastShownSec 必须一起清掉：它是"上一次刷到屏幕上的秒数"，
--   不清的话下一轮读条第一秒和新值相同，就会跳过刷新，看起来像倒计时卡住。
            if IsMine(pid) then
                R.HudUpdate(0)
                R.HudKill()
                lastShownSec = nil
            end
            R.TeleportLocal(pid, tonumber(entry.homeX), tonumber(entry.homeY))
        else
-- 读条只给当事人自己看：这一帧所有端都在遍历同一张共同表，
-- 少了 IsMine 这一层，整局所有人的倒计时会同时刷到每台机器上。
-- 第一帧建行，之后每秒只改文字（同名 Show 会先删再建，屏幕上会抖一下）
            if IsMine(pid) then
                if hudShown ~= true then
                    lastShownSec = SecOf(left)
                    R.HudShow(left)
                else
-- 按"秒数变化"刷新，不再要求 left 恰好是 25 的整数倍
                    local sec = SecOf(left)
                    if sec ~= lastShownSec then
                        lastShownSec = sec
                        R.HudUpdate(left)
                    end
                end
            end
            if IsAuthority(pid) then
                if moving == nil then moving = PlayerMoved(pid) end
                local reason = nil
                if moving == true then
                    reason = "moved"
                elseif PlayerHurt(pid, entry.hurtAt) then
                    reason = "hurt"
                end
                if reason ~= nil then
                    R.pending[#R.pending + 1] = {
                        payload = string.format("%d|%s", pid, tostring(entry.token)),
                        reason = reason,
                    }
                end
            end
        end
    end
    R.FlushPending()
end
-- 取消请求攒到帧末统一广播：同帧多条也只在共同帧发一次
function R.FlushPending()
    local list = R.pending
    if type(list) ~= "table" or #list == 0 then return 0 end
    R.pending = {}
    if type(MCF_BW_Send) ~= "function" then return 0 end
    local sent = 0
    for index = 1, #list do
        local item = list[index]
        local okSend, okDone = MCF_Invoke(MCF_BW_Send, "MCF_BW_ReturnCancel", item.payload)
        if okSend and okDone == true then sent = sent + 1 end
    end
    return sent
end
-- item.use 绑定：右键使用回城火药
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function" then
    MCFRegistry.Bind(R.ITEM, "item.use", R.OnUse)
end
