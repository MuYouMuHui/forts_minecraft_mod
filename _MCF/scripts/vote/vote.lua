-- scripts/vote/vote.lua —— 第一轮：模式投票（经典生存对抗 / 饥饿游戏 / 起床战争）
-- 两段式投票的第一段。流程：
-- 流水线 StepGeneration 停下等结果 → 房主发 MCF_ModeVoteOpen（带资格位图）
-- → 各端建同一份状态（起止帧 + 资格名单 + 全局种子）
-- → 玩家点模式卡只发 MCF_ModeVoteCast → 30 秒到点或全员投完各自确定性结算
-- → data.mcfMode 写入胜出模式，data.mcfDetailVote 清空，进入详情投票。
-- 同步铁律（与全项目一致）：
-- · 投票状态写在共同 data（data.mcfModeVote），本地一个字段都不改；
-- · 开票 / 选票 / 提前结算全部走 SendScriptEvent，处理器挂在根 script.lua 的
-- MCF_ModeVote* 全局函数上（引擎只认根脚本的全局）；
-- · 到点结算不靠事件：endFrame 到点各端按各自 data 里已收敛的票数确定性结算；
-- · 文本一律普通窄字符串（UTF-8 中文可直接用），宽字符只在日志里用。
Vote = Vote or {}
local Config = Vote.config or {}
local ModeCfg = (type(Mode) == "table" and type(Mode.config) == "table") and Mode.config or nil
-- 已发送但还没回环的轮次（防止同一轮重复开票 / 重复结算）
local pendingOpen = nil
local pendingClose = nil
-- 模式锁定探测缓存（声明必须在 Vote.Reset 之前：局部变量只对声明之后
-- 定义的函数可见，放后面 Reset 里写到的就是同名全局，缓存永远清不掉）
local lockProbed = false
local lockResult = nil  -- 命中的模式 id（string）或 nil
Vote.PHASE_IDLE = "idle"
Vote.PHASE_ACTIVE = "active"
Vote.PHASE_DONE = "done"
-- 基础工具
local function Integer(value, lower, upper)  -- 验证网络整数，拒绝无穷值 / 小数 / nil
    local number = tonumber(value)
    if number == nil or number ~= number or number < lower or number > upper
        or number ~= math.floor(number) then
        return nil
    end
    return number
end
local function LocalClient()  -- 本机客户端索引（拿不到按 0 = 房主）
    if type(GetLocalClientIndex) ~= "function" then return 0 end
    return Integer(GetLocalClientIndex(), 0, 15) or 0
end
local function Modes()  -- 模式列表（配置缺失时返回空表，调用方必须能容忍）
    if ModeCfg == nil or type(ModeCfg.Modes) ~= "table" then return {} end
    return ModeCfg.Modes
end
local function ModeDef(id)  -- 按 id 取模式定义
    local list = Modes()
    for index = 1, #list do
        if list[index].id == id then return list[index] end
    end
    return nil
end
local function Selectable(def)  -- 配置里存在且没有标记 disabled
    return type(def) == "table" and def.disabled ~= true
end
function Vote.OptionDisabled(id)  -- 卡片是否需要显示为“未完成 / 暂时禁用”
    local def = ModeDef(id)
    return type(def) == "table" and def.disabled == true
end
function Vote.DefaultOption()  -- 无人投票 / 平票时的兜底模式（跳过禁用项）
    local id = ModeCfg and ModeCfg.DefaultOption or Config.DefaultOption
    if Selectable(ModeDef(id)) then return id end
    local list = Modes()
    for index = 1, #list do
        if Selectable(list[index]) then return list[index].id end
    end
    return "survival"
end
local function OptionValid(id)  -- 选项必须来自配置白名单，且未禁用
    return Selectable(ModeDef(id))
end
local function FramesFor(seconds)  -- 秒 → 物理帧（至少 1 帧）
    local fps = tonumber(Config.FramesPerSecond) or 25
    local sec = tonumber(seconds) or 30
    return math.max(1, math.floor(sec * fps))
end
function Vote.ModeSeconds()  -- 本轮模式投票时长（秒，界面倒计时用）
    local sec = tonumber(ModeCfg and ModeCfg.VoteSeconds)
        or tonumber(Config.ModeTimeoutSeconds) or 30
    if sec < 1 then sec = 1 end
    return sec
end
-- 显示名 / 介绍 / 缩略图：一律走语言表，拿不到再退回内置中文
function Vote.OptionText(id)
    local def = ModeDef(id)
    local fallback = tostring(id)
    local key = def and def.label_key or ("mode_" .. tostring(id))
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local text = MCF_Language.GetOr(key, nil)
        if type(text) == "string" then return text end
    end
    return fallback
end
function Vote.OptionDesc(id)  -- 卡片上的多行介绍
    local def = ModeDef(id)
    if def == nil then return "" end
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local text = MCF_Language.GetOr(def.desc_key, nil)
        if type(text) == "string" then return text end
    end
    return ""
end
function Vote.OptionThumb(id)  -- 卡片上的缩略图精灵名
    local def = ModeDef(id)
    if def ~= nil and type(def.thumb) == "string" then return def.thumb end
    return nil
end
function Vote.Options()  -- 模式 id 数组（顺序 = 界面从左到右）
    local ids = {}
    local list = Modes()
    for index = 1, #list do ids[#ids + 1] = list[index].id end
    return ids
end
-- 状态
function Vote.State()  -- 只读取得已经保存的投票状态
    if type(data) ~= "table" then return nil end
    return data.mcfModeVote
end
local function Ensure()  -- 补齐可序列化的投票状态（只在共同帧 / 共同事件里调用）
    data = data or {}
    if type(data.mcfModeVote) ~= "table" then
        data.mcfModeVote = {
            phase = Vote.PHASE_IDLE, round = 0, votes = {}, eligible = {},
            startFrame = 0, endFrame = 0, result = nil,
            globalSeed = 0, terrainSeed = 0, oreSeed = 0,
        }
    end
    local state = data.mcfModeVote
    state.votes = state.votes or {}
    state.eligible = state.eligible or {}
    return state
end
function Vote.Reset()  -- 新一局：清掉投票状态与本机发送标记
    data = data or {}
    data.mcfModeVote = nil
    data.mcfMode = nil
    pendingOpen = nil
    pendingClose = nil
    -- 锁定探测缓存一并清空：新局重新问一遍 ModActive
    lockProbed = false
    lockResult = nil
end
function Vote.IsHost()  -- 房主只负责发起共同输入，绝不提前改结果
    return LocalClient() == 0
end
function Vote.DeriveSeeds(seed)  -- 小整数哈希推导地形 / 矿物种子
    local base = math.floor(tonumber(seed) or 1) % 65521
    return 1 + (base * 251 + 17) % 16777213, 1 + (base * 241 + 113) % 16777213
end
-- 资格判定：开票时存下的位图 + 现在的队伍状态（中途分队的人也能投）
function Vote.IsEligible(state, client)
    if type(state) ~= "table" or type(client) ~= "number" then return false end
    if type(state.eligible) == "table" and state.eligible[client] == true then return true end
    if type(GetClientTeamId) ~= "function" then return false end
    local ok, team = MCF_Invoke(GetClientTeamId, client)
    return ok and type(team) == "number" and team > 0
end
-- 模式锁定模组（ModActive 探测）：命中后本局直接锁定模式，跳过整段模式投票。
-- · 候选表在 config/mode.lua 的 Mode.config.LockMods（key = 模式 id）；
-- · 探测结果整局缓存一次，Vote.Reset 清空（每局至多问一遍，候选很少）；
-- · ModActive 对不存在的名字可能抛错，必须走 MCF_Invoke（同 scripts/log.lua）；
-- · 锁定模组必须在所有端的激活列表里（联机时模组列表由房主同步），
-- 各端在同一个共同事件里各自探测，结论必然一致。
-- （缓存变量 lockProbed / lockResult 声明在文件顶部，Vote.Reset 会清空它）
local function LockCandidates(id)  -- 从配置取某模式的候选名列表
    if ModeCfg == nil or type(ModeCfg.LockMods) ~= "table" then return nil end
    local list = ModeCfg.LockMods[id]
    if type(list) ~= "table" then return nil end
    return list
end
function Vote.LockedMode()  -- 命中的模式 id；没装 / 没激活 / ModActive 不可用时返回 nil
    if lockProbed then return lockResult end
    lockProbed = true
    lockResult = nil
    if type(ModActive) ~= "function" then return nil end
    local list = Modes()  -- 遍历顺序 = Modes 配置顺序 = 多锁定同时激活时的优先级
    for index = 1, #list do
        local id = list[index].id
        local candidates = LockCandidates(id)
        if candidates ~= nil then
            for c = 1, #candidates do
                local name = candidates[c]
                if type(name) == "string" and name ~= "" then
                    local ok, active = MCF_Invoke(ModActive, name)
                    if ok and active == true then
                        lockResult = id
                        return id
                    end
                end
            end
        end
    end
    return nil
end
-- 开票
function Vote.Begin(frame)  -- 房主发起：把所有有队伍的客户端打进资格位图
    local state = Ensure()
    if state.phase ~= Vote.PHASE_IDLE then return false end
    local round = math.floor(tonumber(data.mcfWorldCount) or 0) + 1
    if not Vote.IsHost() or pendingOpen == round or type(SendScriptEvent) ~= "function" then
        return false
    end
    local mask = 0
    for client = 0, 15 do
        local team = type(GetClientTeamId) == "function" and GetClientTeamId(client) or 0
        if type(team) == "number" and team > 0 then mask = mask + 2 ^ client end
    end
    pendingOpen = round
    local payload = tostring(round) .. "|" .. tostring(math.floor(tonumber(frame) or 0))
        .. "|" .. tostring(math.floor(mask))
    MCF_Invoke(SendScriptEvent, "MCF_ModeVoteOpen", string.format("%q", payload),
        MCF_Target("_mcf"), true)
    return true
end
function Vote.OnOpen(params)  -- 全端共同建立资格名单 / 起止帧 / 随机种子
    if type(params) ~= "string" then return false end
    local roundText, frameText, maskText = params:match("^(%d+)|(%d+)|(%d+)$")
    local round = Integer(roundText, 1, 16000000)
    local frame = Integer(frameText, 0, 16000000)
    local mask = Integer(maskText, 0, 65535)
    if round == nil or frame == nil or mask == nil then return false end
    local state = Ensure()
    if state.phase ~= Vote.PHASE_IDLE then return false end
    if round ~= math.floor(tonumber(data.mcfWorldCount) or 0) + 1 then return false end
    state.round = round
    data.mcfWorldCount = round
    state.votes = {}
    state.eligible = {}
    for client = 0, 15 do
        if math.floor(mask / 2 ^ client) % 2 == 1 then state.eligible[client] = true end
    end
    state.startFrame = frame
    state.endFrame = frame + FramesFor(Vote.ModeSeconds())
    state.phase = Vote.PHASE_ACTIVE
    state.result = nil
    -- ★ 模式锁定模组：命中且未被禁用时，本局固定为锁定模式，整段模式投票被跳过。
    -- 放在共同事件里 = 各端同一帧同一段代码：ModActive 结论一致，
    -- GetRandomInteger 消费次序与原流程完全相同（不会引入随机分叉）。
    local forced = Vote.LockedMode()
    if forced ~= nil then
        if OptionValid(forced) then
            state.forced = forced
        elseif type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("mode lock ignored: option disabled: " .. tostring(forced),
                L"[MCF] 锁定模组指定的模式已被禁用，忽略锁定，照常开票: ", tostring(forced))
        end
    end
    -- 全局种子：房主与客户端都必须用**共同**随机源，拿不到就退回确定性公式
    local seed
    if type(GetRandomInteger) == "function" then
        local ok, value = MCF_Invoke(GetRandomInteger, 1, 65520, "MCF mode vote world seed")
        if ok and tonumber(value) ~= nil then seed = math.floor(tonumber(value)) end
    end
    if seed == nil then seed = (round * 251 + frame) % 65520 + 1 end
    state.globalSeed = seed
    state.terrainSeed, state.oreSeed = Vote.DeriveSeeds(seed)
    -- 锁定局 / 没有可投票的人（单人 / 观战）：直接结算，绝不卡住流水线
    if state.forced ~= nil or Config.Enabled == false or mask == 0 then
        Vote.OnSeed(tostring(round))
    end
    if state.forced ~= nil then
        -- 锁定来源说明（OnSeed 已先行打出 settled 结果日志与结算横幅）
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("mode locked by companion mod: " .. tostring(state.forced),
                L"[MCF] 模式锁定模组已激活: 本局固定为 ",
                tostring(Vote.OptionText(state.forced)), L"（跳过模式投票）")
        end
    elseif type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("mode vote opened: round=" .. tostring(round)
            .. " eligible=" .. tostring(mask ~= 0) .. " / "
            .. tostring(Vote.ModeSeconds()) .. "s",
            L"[MCF] 模式投票已开启: 第 ", tostring(round), L" 轮（",
            tostring(Vote.ModeSeconds()), L" 秒）")
    end
    return true
end
-- 选票
function Vote.Cast(client, option, round)  -- 同一玩家改选不增加票数
    local state = Ensure()
    client = Integer(client, 0, 15)
    if state.phase ~= Vote.PHASE_ACTIVE or client == nil then return false end
    if not Vote.IsEligible(state, client) or not OptionValid(option) then return false end
    if round ~= nil and round ~= state.round then return false end
    state.votes[client] = option
    return true
end
function Vote.Tally()  -- 按配置顺序统计票数
    local state = Vote.State()
    local counts, total = {}, 0
    local list = Modes()
    for index = 1, #list do counts[list[index].id] = 0 end
    if state ~= nil then
        for client = 0, 15 do
            local option = state.votes[client]
            -- 禁用项（起床战争）不参与计票，即使旧存档/伪造事件写入了选票也忽略
            if Vote.IsEligible(state, client) and counts[option] ~= nil
                and OptionValid(option) then
                counts[option] = counts[option] + 1
                total = total + 1
            end
        end
    end
    return counts, total
end
function Vote.EligibleCount()  -- 有资格的投票人数
    local state = Vote.State()
    local count = 0
    if state ~= nil then
        for client = 0, 15 do
            if Vote.IsEligible(state, client) then count = count + 1 end
        end
    end
    return count
end
function Vote.VotedCount()  -- 已投人数（只算资格名单里的有效票）
    local state = Vote.State()
    local count = 0
    if state ~= nil then
        for client = 0, 15 do
            if Vote.IsEligible(state, client) and OptionValid(state.votes[client]) then
                count = count + 1
            end
        end
    end
    return count
end
function Vote.LocalVote()  -- 本机已被同步确认的选择
    local state = Vote.State()
    if state == nil then return nil end
    return state.votes[LocalClient()]
end
function Vote.CanLocalVote()  -- 本机现在有没有投票资格
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_ACTIVE then return false end
    return Vote.IsEligible(state, LocalClient())
end
function Vote.Countdown(frame)  -- 剩余秒数（共同截止帧换算）
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_ACTIVE then return 0 end
    local fps = tonumber(Config.FramesPerSecond) or 25
    local left = (tonumber(state.endFrame) or 0) - (tonumber(frame) or 0)
    return math.max(0, math.ceil(left / fps))
end
-- 结算
function Vote.OnSeed(params)  -- 共同结算入口：房主和客户端执行完全相同的逻辑
    if type(params) ~= "string" then return false end
    local round = Integer(params, 1, 16000000)
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_ACTIVE or round ~= state.round then
        return false
    end
    local counts, total = Vote.Tally()
    -- 锁定模式（state.forced）优先于计票结果与默认值 —— 锁定局票表恒为空，
    -- 这行同时保证万一混进选票也盖不掉锁定。
    local winner = state.forced or Vote.DefaultOption()
    local best = counts[winner] or 0
    if total > 0 then
        local list = Modes()
        for index = 1, #list do
            local option = list[index].id
            if OptionValid(option) and (counts[option] or 0) > best then
                winner = option
                best = counts[option]
            end
        end
    end
    state.result = winner
    state.phase = Vote.PHASE_DONE
    -- 写共享生效值：本局模式 + 清掉下一段投票状态（让详情投票从 idle 开始）
    data.mcfMode = winner
    data.mcfDetailVote = nil
    local mode = ModeDef(winner)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("mode vote settled: " .. tostring(winner) .. " (" .. tostring(best) .. "/" .. tostring(total) .. ")",
            L"[MCF] 模式投票结算: ", tostring(winner), L"（", tostring(best), L"/", tostring(total), L" 票）")
    end
    -- 结算横幅：模式名 + 一句说明（DUI 依赖缺失时静默跳过）
    if type(MCF_DynamicUI_Show) == "function" and mode ~= nil then
        local color = nil
        if type(Colour) == "function" then
            local okC, c = pcall(Colour, 255, 199, 74, 255)
            if okC then color = c end
        end
-- 上屏：中文 / 俄文取整句宽字符（toast_mode_<winner>），英文环境保留 "Mode: xxx"
        local labelKey = (mode ~= nil and type(mode.label_key) == "string" and mode.label_key ~= "")
            and mode.label_key or ("mode_" .. tostring(winner))
        local titleEn = tostring(winner)
        if type(MCF_DuiLang) == "function" then
            titleEn = MCF_DuiLang(labelKey, tostring(winner))
        end
        local toast = "Mode: " .. titleEn
-- 2026-11 需求：玩法提示与本局设置横幅同口径，显示时长 6 → 10 秒。
        if type(MCF_DuiToast) == "function" then
            MCF_DuiToast("toast_mode_" .. tostring(winner), "MCF_MODE_RESULT", toast, 10, color)
        else
            MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_MODE_RESULT", toast, 10, color)
        end
    end
    return true
end
function Vote.Update(frame)  -- 物理帧：到点兜底结算 + 房主全员投完提前结算
    local state = Vote.State()
    if state == nil then return nil end
    if state.phase ~= Vote.PHASE_ACTIVE then return state.result end
    if (tonumber(frame) or 0) >= (tonumber(state.endFrame) or 0) then
        Vote.OnSeed(tostring(state.round))
        return state.result
    end
    if Vote.IsHost() and pendingClose ~= state.round and type(SendScriptEvent) == "function" then
        local eligible = Vote.EligibleCount()
        if eligible > 0 and Vote.VotedCount() >= eligible then
            pendingClose = state.round
            MCF_Invoke(SendScriptEvent, "MCF_ModeVoteSettle",
                string.format("%q", tostring(state.round)), MCF_Target("_mcf"), true)
        end
    end
    return nil
end
function Vote.OnSettle(params)  -- 提前结算事件（全员投完，房主广播）
    if type(params) ~= "string" then return false end
    local round = Integer(params, 1, 16000000)
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_ACTIVE or round ~= state.round then
        return false
    end
    return Vote.OnSeed(tostring(round)) == true
end
-- 对外查询
function Vote.IsActive()  -- 模式投票是否进行中（界面挂页 1 的条件）
    local state = Vote.State()
    return state ~= nil and state.phase == Vote.PHASE_ACTIVE
end
function Vote.IsDone()  -- 模式是否已经结算完（详情投票的放行条件）
    local state = Vote.State()
    return state ~= nil and state.phase == Vote.PHASE_DONE
end
function Vote.Result()  -- 只在同步结算完成后返回模式 id
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_DONE then return nil end
    return state.result
end
function Vote.SeedInfo()  -- 本局种子副本（加载界面顶部显示）
    local state = Vote.State()
    if state == nil or state.phase ~= Vote.PHASE_DONE then return nil end
    return {
        global = state.globalSeed,
        terrain = state.terrainSeed,
        ore = state.oreSeed,
        mode = state.result,
    }
end
function Vote.Request(option)  -- 本地卡片只发选票事件，绝不回退到本机计票
    local state = Vote.State()
    local client = LocalClient()
    if not Vote.IsActive() then return false end
    if Vote.OptionDisabled(option) then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("mode vote: disabled option rejected: " .. tostring(option),
                L"[MCF] 该玩法暂时禁用，选票未提交: ", tostring(option))
        end
        return false
    end
    if not OptionValid(option) then return false end
    if not Vote.IsEligible(state, client) then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("mode vote: client " .. tostring(client) .. " not eligible, request ignored",
                L"[MCF] 本机槽位 ", tostring(client), L" 没有投票资格（观战 / 未分到队伍），选票未提交")
        end
        return false
    end
    if type(SendScriptEvent) ~= "function" then return false end
    local payload = tostring(state.round) .. "|" .. tostring(client) .. "|" .. tostring(option)
    MCF_Invoke(SendScriptEvent, "MCF_ModeVoteCast", string.format("%q", payload),
        MCF_Target("_mcf"), true)
    return true
end
function Vote.OnEvent(params)  -- 拒绝上一轮迟到选票与非法客户端索引
    if type(params) ~= "string" then return false end
    local roundText, clientText, option = params:match("^(%d+)|(%d+)|([%w_]+)$")
    local round = Integer(roundText, 1, 16000000)
    if round == nil then return false end
    return Vote.Cast(Integer(clientText, 0, 15), option, round)
end
-- 引擎事件入口（必须是根 script.lua 的全局函数）
function MCF_ModeVoteOpen(params)
    return Vote.OnOpen(params)
end
function MCF_ModeVoteCast(params)
    return Vote.OnEvent(params)
end
function MCF_ModeVoteSettle(params)
    return Vote.OnSettle(params)
end
