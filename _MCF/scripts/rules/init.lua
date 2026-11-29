-- rules 模块（原 _MCF_rules，已并入 _MCF 框架）
-- 规则模块表：合并进框架后，回调挂在 MCFRules 上，由框架根脚本派发
MCFRules = MCFRules or {}
-- 统一日志：规则模块并进框架后直接用框架已装好的 MCFLog（前缀 [MCF]）。
-- 检查间隔：需求 = 每 25 帧一次（物理帧 25 帧 = 1 秒）
local CHECK_EVERY = 25
-- 连续命中几次才判胜（防抖，见文件头）
local CONFIRM_CHECKS = 2
-- 暖机帧数：Update 开始后 125 物理帧（5 秒）内不做胜负检测
local WARMUP_FRAMES = 125
-- TeamAny() 的等价常量：MCF_CallScript 的第二个参数 -1 = 不分队广播
local TEAM_ANY = -1
local VERSION = "1.0.0"
-- 日志
-- 统一日志接口：Info 走 info 级，Err 走关键错误级（不受调试开关影响）
local function Emit(msg)
    if type(MCFLog) == "table" and type(MCFLog.Info) == "function" then
        return MCF_Invoke(MCFLog.Info, "Rules", tostring(msg))
    end
    if type(Log) == "function" then MCF_Invoke(Log, "[MCF.Rules] " .. tostring(msg)) end
end
local function EmitErr(msg)
    if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
        return MCF_Invoke(MCFLog.Err, "Rules", tostring(msg))
    end
    if type(Log) == "function" then MCF_Invoke(Log, "[MCF.Rules] " .. tostring(msg)) end
end
local function Data()
    if type(data) ~= "table" then return nil end
    if type(data.mcfRules) ~= "table" then
        data.mcfRules = { enabled = true, winner = 0, decidedFrame = 0, startFrame = 0 }
    end
    local d = data.mcfRules
    if d.enabled == nil then d.enabled = true end
    if d.winner == nil then d.winner = 0 end
    if d.decidedFrame == nil then d.decidedFrame = 0 end
    if d.settled == nil then d.settled = false end
-- 暖机结束帧：0 = 还没开始暖机；>0 = 从这一物理帧起才允许检测
    if d.startFrame == nil then d.startFrame = 0 end
    return d
end
-- 规则是否启用（没装 data 时按启用处理）
local function Enabled()
    local d = Data()
    if d == nil then return true end
    return d.enabled ~= false
end
-- 跨模组调用（玩家模组 / 框架）
-- MCF_CallScript 只能调到目标模组根 script.lua 里的全局函数，
-- 参数一律用数组包一层，返回值是 { ok = bool, data = ... }。
local function CallMod(scriptPath, fnName, args)
    if type(MCF_CallScript) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(MCF_CallScript, scriptPath, TEAM_ANY, fnName, args or {}, nil)
    if not ok then return nil end
    if type(ret) == "table" then
        if ret.ok == false then return nil end
        if ret.data ~= nil then return ret.data end
        return ret
    end
    return ret
end
-- 玩家花名册（数组；玩家模组没加载 / 调用失败返回 nil）
local function RosterPlayers()
    local list = MCFPlayers and MCFPlayers.Roster()
    if type(list) ~= "table" then return nil end
    return list
end
-- 比赛是否已经开始（框架判定；框架没加载时按"有玩家就算开始"）
local function GameStarted()
    local got = mcf_api_IsGameStarted()
    if got == true or got == 1 then return true end
    if got == false or got == 0 then return false end
    return nil  -- 未知：交给调用方用别的方式判断
end
local function TeamCounts(list)
    local teams, order = {}, {}
    for i = 1, #list do
        local p = list[i]
        if type(p) == "table" then
            local team = tonumber(p.teamId) or 0 -- 引擎队伍编号
            local t = team > 0 and team % (tonumber(MAX_SIDES) or 100) or 0 -- 同阵营队伍合并
            if t > 0 and p.isTestDummy ~= true and p.retired ~= true then
                local c = teams[t]
                if c == nil then
                    c = { teamId = t, total = 0, online = 0, alive = 0, players = {} }
                    teams[t] = c
                    order[#order + 1] = t
                end
                local online = not (p.online == 0 or p.online == false)
                local alive = online and (p.alive == 1 or p.alive == true)
                c.total = c.total + 1
                if online then c.online = c.online + 1 end
                if alive then c.alive = c.alive + 1 end
                c.players[#c.players + 1] = {
                    playerId = tonumber(p.playerId) or 0,
                    online = online,
                    alive = alive,
                    hp = tonumber(p.hp) or 0,
                }
            end
        end
    end
    table.sort(order)
    return teams, order
end
-- 判定胜方：只剩一支活着的队伍时返回它的 teamId，否则返回 0
-- 模式自带的判定优先（饥饿游戏：最后一个存活玩家所属阵营）；
-- 返回 0 表示"本模式不改胜负"，继续走下面的引擎队伍全灭判定。
local function Evaluate(list)
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Evaluate) == "function" then
        local okMode, winner = MCF_Invoke(Grid.Mode.Evaluate, list)
        if okMode and type(winner) == "number" then
            if winner > 0 then
                return winner
            end
-- 模式声明独占胜负（起床战争）：返回 0 = 明确"还没打完"，不许退回
-- 下面的通用"队伍全灭"判定（一队暂时全死但床还在会复活，不该判负）。
            if type(Grid.Mode.Authoritative) == "function" then
                local okAuth, auth = MCF_Invoke(Grid.Mode.Authoritative)
                if okAuth and auth == true then return 0 end
            end
        end
    end
    local teams, order = TeamCounts(list)
-- 至少要有两支队伍才谈得上"一方全灭"
    if #order < 2 then return 0 end
    local survivors, survivorTeam = 0, 0
    for i = 1, #order do
        local t = teams[order[i]]
        if t.alive > 0 then
            survivors = survivors + 1
            survivorTeam = t.teamId
        end
    end
    if survivors == 1 then return survivorTeam end
    return 0
end
-- 本地运行时状态（不写 data —— 只放"这一端看到的过程量"）
local Rules = {
    tick = 0,  -- Update 被调了几次
    strikeTeam = 0,  -- 正在连续命中的胜方
    strike = 0,  -- 连续命中次数
    decided = false,  -- 本端已经判过胜（防重复 ShowResult）
    shown = false,  -- 本端是否已经把结算交给引擎（失败会重试）
    lastCheckFrame = -1,
    checks = 0,
}
local function ResetRuntime()
    Rules.tick = 0
    Rules.strikeTeam = 0
    Rules.strike = 0
    Rules.decided = false
    Rules.shown = false
    Rules.lastCheckFrame = -1
    Rules.checks = 0
end
-- 本机是不是房主（clientIndex 0）。
-- 暖机起点只由房主写进共享数据，保证全端在同一物理帧开始检测。
local function IsHost()
    if type(GetLocalClientIndex) ~= "function" then return true end
    local ok, idx = MCF_Invoke(GetLocalClientIndex)
    if not ok then return true end
    idx = tonumber(idx)
    if idx == nil then return true end
    return idx == 0
end
-- 判胜落地
-- ShowResult / SetResult 只认"阵营边号"（1 / 2）。传队伍号（101 / 102）
-- 会被引擎当成非法边，表现为判给了对方。先 SetResult(side, true) 定下胜负，
-- 再 ShowResult(side) 进结束模式；两个接口都没有时退 EnterGameOverMode()。
local MAX_SIDES_FALLBACK = 100
local function SideOf(teamId)
    local win = tonumber(teamId) or 0
    if win <= 0 then return 0 end
    local sides = tonumber(MAX_SIDES) or MAX_SIDES_FALLBACK
    if sides < 1 then sides = MAX_SIDES_FALLBACK end
    local side = win
    if side > sides then side = side % sides end
    if side <= 0 then return 0 end
    return side
end
-- 返回 true 表示引擎已接受判胜（至少 ShowResult 没抛错）
local function Settle(winnerTeamId)
    local side = SideOf(winnerTeamId)
    if side <= 0 then return false end
    local settled = false
    if type(SetResult) == "function" then
        local ok, err = MCF_Invoke(SetResult, side, true)
        settled = ok
        if not ok then EmitErr("SetResult raised: " .. tostring(err)) end
    end
    if type(ShowResult) == "function" then
        local ok, err = MCF_Invoke(ShowResult, side)
        if ok then return true end
        EmitErr("ShowResult raised: " .. tostring(err))
    end
    if type(EnterGameOverMode) == "function" then
        local ok = MCF_Invoke(EnterGameOverMode)
        if ok then return true end
    end
    return settled
end
-- 核心检查
local function Check(frame)
    local d = Data()
    if d == nil then return end
    if d.enabled == false then return end
-- data 里已经有胜方：把结算补上（失败下一次检查继续试）
    local winner = tonumber(d.winner) or 0
    if winner > 0 then
        Rules.decided = true
        Rules.shown = d.settled == true
        if Rules.shown ~= true then
            Rules.shown = Settle(winner) == true
            d.settled = Rules.shown
            if Rules.shown then
                Emit("result settled: winner=" .. tostring(winner))
            end
        end
        return
    end
    if Rules.decided then return end
    local list = RosterPlayers()
    if list == nil or #list == 0 then return end
-- 开场前 / 投票期不判；但已经有两名以上玩家时，即使框架的
-- "已开始"判定异常也继续检测，避免整局不结算。
    local started = GameStarted()
    if started == false and #list < 2 then return end
    local win = Evaluate(list)
    if win <= 0 then
        Rules.strikeTeam, Rules.strike = 0, 0
        return
    end
    if Rules.strikeTeam == win then
        Rules.strike = Rules.strike + 1
    else
        Rules.strikeTeam, Rules.strike = win, 1
    end
    if Rules.strike < CONFIRM_CHECKS then return end
-- 判定成立：写共享数据 + 结束比赛
    Rules.decided = true
    d.winner = win
    d.decidedFrame = tonumber(frame) or 0
    Emit(string.format("team wiped: winner=%d frame=%s", win, tostring(frame)))
    Rules.shown = Settle(win) == true
    d.settled = Rules.shown
    if Rules.shown then
        Emit("result settled: winner=" .. tostring(win))
    else
        EmitErr("settle failed: winner=" .. tostring(win))
    end
end
-- 引擎回调
-- 游戏模式闸门：Editor 里整套脚本停摆（不初始化 / 不更新 / 不渲染 / 不吃键）
-- Skirmish / Sandbox、或多人局装了调试解锁模组时，调试快捷键才可用。
local MCF_MODE_DISABLED = nil
local function MCFCurrentMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
local function MCFScriptDisabled()
    if MCF_MODE_DISABLED == nil then
        MCF_MODE_DISABLED = (MCFCurrentMode() == "Editor")
    end
    return MCF_MODE_DISABLED == true
end
function MCFRules.Load(gameStart)
    MCF_MODE_DISABLED = nil
    if MCFScriptDisabled() then return end
    ResetRuntime()
    local d = Data()
-- 每次载入（新开一局 / 读档 / 重开）都重新计时：
-- 数据里可能存着上一局的 startFrame，若不清理，读档进入旧局时
-- 帧号早已越过它，规则会在 Update 第一帧就立刻开始判定，暖机形同虚设。
-- 重连保留共同暖机结束帧 不从本机 Load 重置
    if d ~= nil and (tonumber(d.winner) or 0) > 0 then
-- 中途加入 / 读档：这局已经判过了
        Rules.decided = true
        Rules.shown = d.settled == true
    end
    Emit("rules loaded v" .. VERSION)
end
function MCFRules.Update(frame)
    if MCFScriptDisabled() then return end
    Rules.tick = Rules.tick + 1
    local f = tonumber(frame)
    local d = Data()
    if f == nil or f < 1 or d == nil then return end
    if (tonumber(d.startFrame) or 0) <= 0 then d.startFrame = f + WARMUP_FRAMES end
    if f < d.startFrame or d.lastCheckFrame == f then return end
    Rules.strike = tonumber(d.strike) or 0
    Rules.strikeTeam = tonumber(d.strikeTeam) or 0
    if f ~= nil then
        if f % CHECK_EVERY ~= 0 then return end
        if f == Rules.lastCheckFrame then return end
        Rules.lastCheckFrame = f
    else
-- 拿不到共享帧号时退回本地节拍（不影响判定结果，只影响判定时刻）
        if Rules.tick % CHECK_EVERY ~= 0 then return end
    end
    Rules.checks = Rules.checks + 1
    Check(f)
    d.lastCheckFrame = f
    d.strike = Rules.strike
    d.strikeTeam = Rules.strikeTeam
end
function MCFRules.OnRestart()
    if MCFScriptDisabled() then return end
    ResetRuntime()
    local d = Data()
    if d ~= nil then
        d.winner = 0
        d.decidedFrame = 0
        d.settled = false
        d.lastCheckFrame = nil
        d.strike = 0
        d.strikeTeam = 0
-- 新一局重新暖机：从最早的 Update 帧再等 125 帧
        d.startFrame = 0
    end
end
function MCFRules.Cleanup()
    if MCFScriptDisabled() then return end
    ResetRuntime()
end
-- 对外接口（全部是根 script.lua 的全局函数）
-- 版本号
function mcf_rules_version()  -- 对外接口（全部是根 script.lua 的全局函数）
    return VERSION
end
-- 开 / 关本规则（写共享 data，一次调用全端生效）
-- flag: true / false / 1 / 0 / "on" / "off"
-- 返回改完之后的开关值
local function ApplyEnabled(flag)  -- 只在共同规则事件中应用开关
    local d = Data()
    if d == nil then return true end
    local on
    if flag == nil then
        on = true
    elseif type(flag) == "boolean" then
        on = flag
    elseif type(flag) == "number" then
        on = (flag ~= 0)
    elseif type(flag) == "string" then
        local s = flag:lower()
        on = not (s == "0" or s == "false" or s == "off" or s == "no")
    else
        on = true
    end
    d.enabled = on
    if not on then
-- 关掉规则时把过程量一起清掉，重开时不会带着旧命中次数
        Rules.strikeTeam, Rules.strike = 0, 0
    end
    Emit("rule " .. (on and "enabled" or "disabled"))
    return on
end
-- 规则当前是否启用
function mcf_rules_is_enabled()
    return Enabled()
end
-- 所有玩家的存活状态 + 属性
-- 返回 { { playerId, teamId, side, online, alive, hp, hpMax, hunger, hungerMax,
-- armor, armorMax, respawnAt, deathFrame, x, y }, ... }
function mcf_rules_players()  -- 花名册的公开格式（带 online）
    local list = RosterPlayers()
    if type(list) ~= "table" then return {} end
    local out = {}
    for i = 1, #list do
        local p = list[i]
        if type(p) == "table" then
            local alive = (p.alive == 1 or p.alive == true)
            out[#out + 1] = {
                playerId = tonumber(p.playerId) or 0,
                teamId = tonumber(p.teamId) or 0,
                side = tonumber(p.side) or 0,
                online = (p.online == 0 or p.online == false) and 0 or 1,
                alive = alive and 1 or 0,
                hp = tonumber(p.hp) or 0,
                hpMax = tonumber(p.hpMax) or 0,
                hunger = tonumber(p.hunger) or 0,
                hungerMax = tonumber(p.hungerMax) or 0,
                armor = tonumber(p.armor) or 0,
                armorMax = tonumber(p.armorMax) or 0,
                respawnAt = tonumber(p.respawnAt) or 0,
-- 倒地帧（起床战争判"床先拆、后倒地"用；见 mode/bedwars.lua 的 ChanceRevoked）
                deathFrame = tonumber(p.deathFrame) or 0,
                x = tonumber(p.x) or 0,
                y = tonumber(p.y) or 0,
            }
        end
    end
    return out
end
function mcf_rules_teams()
    local list = RosterPlayers()
    local result = { teams = {}, order = {} }
    if type(list) ~= "table" then return result end
    local teams, order = TeamCounts(list)
    for i = 1, #order do
        local t = teams[order[i]]
        local ids = {}
        for j = 1, #t.players do
            if t.players[j].alive then ids[#ids + 1] = t.players[j].playerId end
        end
        result.teams[#result.teams + 1] = {
            teamId = t.teamId,
            total = t.total,
            online = t.online or 0,
            alive = t.alive,
            aliveIds = ids,
        }
    end
    result.order = order
    return result
end
-- 已经判出的胜方队伍号（0 = 还没判）
function mcf_rules_winner()
    local d = Data()
    if d == nil then return 0 end
    return tonumber(d.winner) or 0
end
-- 手动跑一次检查（调试 / 外部模组想立刻判定时用）
function MCF_RulesRequest(params)  -- 共同规则管理入口 本地 API 只排队
    if params == "on" or params == "off" then
        local enabled = ApplyEnabled(params == "on")  -- 共同开关结果
        local state = Data()  -- 共同规则过程量
        if state and not enabled then state.strike = 0; state.strikeTeam = 0 end
        return true
    end
    if params == "check" then
        local state = Data()  -- 当前共同胜负状态
        if not state then return false end
        Rules.strike = math.max(tonumber(state.strike) or 0, CONFIRM_CHECKS - 1)
        Rules.strikeTeam = tonumber(state.strikeTeam) or 0
        Check(tonumber(Grid.Utils.frame) or 0)
        state.strike, state.strikeTeam = Rules.strike, Rules.strikeTeam
        return true
    end
    return false
end
function mcf_rules_set_enabled(flag)  -- 兼容外部规则开关调用 返回请求值 实际修改等待共同事件
    local value = tostring(flag):lower()  -- 将外部开关规范化成固定协议
    local enabled = flag == nil or not (flag == false or flag == 0 or value == "0" or value == "false" or value == "off" or value == "no")
    if type(SendScriptEvent) ~= "function" then return nil end
    Grid.Api.SendEventLater("MCF_RulesRequest", enabled and "on" or "off", MCF_Target("_mcf"))
    return enabled
end
function mcf_rules_check_now()  -- 请求一次共同检查 返回的是当前已经确认的胜方
    if type(SendScriptEvent) ~= "function" then return nil end
    Grid.Api.SendEventLater("MCF_RulesRequest", "check", MCF_Target("_mcf"))
    return mcf_rules_winner()
end
