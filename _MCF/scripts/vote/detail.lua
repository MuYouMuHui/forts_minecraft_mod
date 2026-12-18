-- scripts/vote/detail.lua —— 第二轮：详情投票（多组同屏，一次界面内全部投完）
-- 起床战争已启用这一轮：只投「岛屿数量」一组，且档位会按地图 X 轴
-- 最大 / 最小范围换算出的列数逐个过滤（DV.IslandCountOptions）。
-- 可行档位不足 2 个时整组不显示，回退 Mode.config.BedWars.DefaultIslandCount。
-- 需求：
-- · 后续所有投票轮次整合在同一个界面内（地形 / 保护 / 复活 / 掉落 / 空间遮罩）；
-- · 玩家可以一次性投多个项目，投完即可结算；
-- · 15 秒内完成（模式结算后再给 15 秒）。
-- 因此本模块与旧的"一轮一个投票文件"不同：
-- · 一份 data.mcfDetailVote 同时装下所有组的票（votes[client][group] = optionId）；
-- · 每组一个网络包（MCF_DetailVoteCast 载荷 "round|client|group|option"），
-- 不把多组塞进一个包 —— SendScriptEvent 载荷有 ~128 字节硬上限；
-- · 结算时**每组独立**取票数最多者（平票取配置顺序在前者），
-- 某组一张票都没有时取该组第一个选项，绝不因为"有一组没人投"卡住开局。
-- 同步约定与 vote.lua 完全一致：状态只在共同 data / 共同事件里改，
-- 本地按钮只发包。
Grid = Grid or {}
Grid.DetailVote = Grid.DetailVote or {}
local DV = Grid.DetailVote
DV.PHASE_IDLE = "idle"
DV.PHASE_ACTIVE = "active"
DV.PHASE_DONE = "done"
local pendingOpen = nil
local pendingClose = nil
-- 基础工具
local function Integer(value, lower, upper)  -- 验证网络整数
    local number = tonumber(value)
    if number == nil or number ~= number or number < lower or number > upper
        or number ~= math.floor(number) then
        return nil
    end
    return number
end
local function LocalClient()  -- 本机客户端索引
    if type(GetLocalClientIndex) ~= "function" then return 0 end
    return Integer(GetLocalClientIndex(), 0, 15) or 0
end
local function ModeCfg()
    if type(Mode) == "table" and type(Mode.config) == "table" then return Mode.config end
    return nil
end
local function CurrentMode()  -- 本局模式（第一轮的结果）
    if type(data) == "table" and type(data.mcfMode) == "string" then return data.mcfMode end
    local cfg = ModeCfg()
    if cfg ~= nil and type(cfg.DefaultOption) == "string" then return cfg.DefaultOption end
    return "survival"
end
-- 生存对抗地形组是否保留「地图地形」（原图）这一档：
-- Mode.config.Survival.TerrainMapOption，只在明确写 false 时剔除，缺配置按保留处理。
local function TerrainMapOptionEnabled()
    local cfg = ModeCfg()
    local survival = (cfg ~= nil and type(cfg.Survival) == "table") and cfg.Survival or nil
    if survival == nil then return true end
    return survival.TerrainMapOption ~= false
end
-- 地形档位过滤：剔掉 value == "map" 的那一档，其余原样保留
-- （顺序仍是"没人投时取第一个"的默认值顺序，因此默认档变成丘陵·小）。
local function TerrainOptions(group)
    local options = (type(group) == "table" and type(group.options) == "table")
        and group.options or {}
    if TerrainMapOptionEnabled() then return options end
    local out = {}
    for i = 1, #options do
        if options[i].value ~= "map" then out[#out + 1] = options[i] end
    end
    return out
end
-- 这一局要不要开详情投票。
-- 起床战争暂时关闭：模式投票照常跑（要先选出玩法），但保护 / 复活这轮不再弹，
-- 直接采用各组第一个选项。以后恢复只要把 BedWars.DetailVoteEnabled 改回 true。
function DV.VotingEnabled()
    local cfg = ModeCfg()
    if cfg == nil then return true end
    local mode = CurrentMode()
    if type(cfg.DetailVoteDisabledModes) == "table"
        and cfg.DetailVoteDisabledModes[mode] == true then
        return false
    end
    if mode == "bedwars" and type(cfg.BedWars) == "table"
        and cfg.BedWars.DetailVoteEnabled == false then
        return false
    end
    return true
end
-- 地图 X 轴范围 -> 列数：优先引擎 GetWorldExtents 的 MinX / MaxX，
-- 网格还没建好时退回 Grid.Grid.columns。地图对所有端一致，不会造成分叉。
function DV.MapColumns()
    local gg = (type(Grid) == "table") and Grid.Grid or nil
    if gg == nil then return 0 end
    if type(gg.GetWorldExtents) == "function" then
        local ok, ext = MCF_Invoke(gg.GetWorldExtents)
        if ok and type(ext) == "table" then
            local minX, maxX = tonumber(ext.MinX), tonumber(ext.MaxX)
            local cell = tonumber(gg.cellSize) or 128
            if minX ~= nil and maxX ~= nil and cell > 0 and maxX > minX then
                return math.ceil((maxX - minX) / cell)
            end
        end
    end
    return math.floor(tonumber(gg.columns) or 0)
end
-- 岛屿数量档位过滤：value = 本局岛屿总数 N。
-- ★ 判据只有一份：Terrain.Source.IslandFits —— 生成端（terrain/source.lua）
-- 铺岛时用的是同一个函数，所以不会出现"投票里能选 15 岛、开局只铺出 11 座"。
-- ★ 本文件比 source.lua 先装载，但本函数是投票阶段才调用的，那时 Terrain.Source
-- 一定已经就绪；拿不到就退回一条保守判据（宁可少显示一个档位）。
-- ★ 纯查询函数，绝不写 data（写共享状态只允许在 ApplyAll / Skip 里做）。
function DV.IslandCountOptions(group)
    local options = (type(group) == "table" and type(group.options) == "table")
        and group.options or {}
    local columns = DV.MapColumns()
    if columns < 16 then return options end  -- 拿不到有效宽度：不隐藏，避免界面抖动
    local cfg = (type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table") and Mode.config.BedWars or {}
    local src = (type(Terrain) == "table") and Terrain.Source or nil
    local out = {}
    for i = 1, #options do
        local option = options[i]
        local n = math.floor(tonumber(option.value) or 0)
        local okFit = false
        if src ~= nil and type(src.IslandFits) == "function" then
            local okCall, fits = MCF_Invoke(src.IslandFits, columns, n, cfg)
            okFit = okCall and (fits == true)
        else
            -- 兜底判据：只要塞得下最小岛宽就放行
            local islandW = math.max(3, math.floor(tonumber(cfg.IslandWidthMin) or 6))
            local minGap = math.max(1, math.floor(tonumber(cfg.IslandGapMin) or 2))
            okFit = n >= 3 and (n * islandW + (n - 1) * minGap) <= columns
        end
        if okFit then out[#out + 1] = option end
    end
    return out
end
-- 过滤后的分组：投票界面 / 结算 / 跳过全走这一份，保证三处看到同一批档位。
function DV.ResolvedGroups()
    local cfg = ModeCfg()
    if cfg == nil or type(cfg.Detail) ~= "table" then return {} end
    local groups = cfg.Detail[CurrentMode()]
    if type(groups) ~= "table" then return {} end
    local out = {}
    for i = 1, #groups do
        local group = groups[i]
        if group.id == "islandcount" then
            local options = DV.IslandCountOptions(group)
            -- 可行档位不足 2 个 => 整组不显示，回退默认岛屿数量
            if #options >= 2 then
                out[#out + 1] = { id = group.id, label_key = group.label_key,
                    hint_key = group.hint_key, thumb = group.thumb, options = options }
            end
        elseif group.id == "terrain" and CurrentMode() == "survival"
            and not TerrainMapOptionEnabled() then
            -- 不再提供「地图地形」：只留丘陵三档，提示改成"按种子重新生成"
            local options = TerrainOptions(group)
            if #options >= 1 then
                out[#out + 1] = { id = group.id, label_key = group.label_key,
                    hint_key = "detail_group_terrain_hint_regen", thumb = group.thumb,
                    options = options }
            end
        else
            out[#out + 1] = group
        end
    end
    return out
end
function DV.Groups()  -- 当前模式的详情分组（顺序 = 界面排布顺序）
    return DV.ResolvedGroups()
end
local function GroupDef(id)  -- 按 id 取分组定义
    local groups = DV.Groups()
    for index = 1, #groups do
        if groups[index].id == id then return groups[index] end
    end
    return nil
end
local function OptionDef(groupId, optionId)  -- 按 (组, 选项) 取选项定义
    local group = GroupDef(groupId)
    if group == nil or type(group.options) ~= "table" then return nil end
    for index = 1, #group.options do
        if group.options[index].id == optionId then return group.options[index] end
    end
    return nil
end
local function GroupIds()  -- 组 id 数组
    local ids = {}
    local groups = DV.Groups()
    for index = 1, #groups do ids[#ids + 1] = groups[index].id end
    return ids
end
-- 取第 index 组（1 起始，按 ResolvedGroups 顺序）：第二页一次只显示一组。
function DV.Find(index)
    local groups = DV.Groups()
    local idx = math.floor(tonumber(index) or 1)
    if idx < 1 then idx = 1 end
    if idx > #groups then idx = #groups end
    if idx < 1 then return nil, 0, 0 end
    return groups[idx], idx, #groups
end
-- 按组 id 反查全局序号（1 起始；找不到返回 nil）。
function DV.FindIndex(groupId)
    local groups = DV.Groups()
    for index = 1, #groups do
        if groups[index].id == groupId then return index end
    end
    return nil
end
-- 当前模式的第二页专属布局名（config/mode.lua 的 layout 字段；缺省 generic）。
function DV.CurrentLayout()
    local cfg = ModeCfg()
    local modeId = CurrentMode()
    if cfg ~= nil and type(cfg.Modes) == "table" then
        for index = 1, #cfg.Modes do
            local def = cfg.Modes[index]
            if def.id == modeId and type(def.layout) == "string" then
                return def.layout
            end
        end
    end
    return "generic"
end
-- 按组 id 取分组定义（公开给 UI / 专属布局用，直接返回原始表）。
function DV.GroupDef(id)
    return GroupDef(id)
end
-- 按 (组 id, 选项 id) 取选项定义（公开版）。
function DV.OptionDef(groupId, optionId)
    return OptionDef(groupId, optionId)
end
-- 显示名（一律语言表 → 内置兜底）
local function Lang(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local text = MCF_Language.GetOr(key, nil)
        if type(text) == "string" then return text end
    end
    return fallback or ""
end
function DV.GroupText(id)  -- 分组标题
    local def = GroupDef(id)
    if def == nil then return tostring(id) end
    return Lang(def.label_key, tostring(id))
end
function DV.GroupHint(id)  -- 分组说明（一行）
    local def = GroupDef(id)
    if def == nil then return "" end
    return Lang(def.hint_key, "")
end
function DV.GroupThumb(id)  -- 分组缩略图
    local def = GroupDef(id)
    if def ~= nil and type(def.thumb) == "string" then return def.thumb end
    return nil
end
function DV.Options(groupId)  -- 该组的选项 id 数组（顺序 = 界面从左到右）
    local ids = {}
    local group = GroupDef(groupId)
    if group ~= nil and type(group.options) == "table" then
        for index = 1, #group.options do ids[#ids + 1] = group.options[index].id end
    end
    return ids
end
function DV.OptionText(groupId, optionId)  -- 选项名
    local def = OptionDef(groupId, optionId)
    if def == nil then return tostring(optionId) end
    return Lang(def.label_key, tostring(optionId))
end
function DV.OptionDesc(groupId, optionId)  -- 选项详细介绍
    local def = OptionDef(groupId, optionId)
    if def == nil then return "" end
    return Lang(def.desc_key, "")
end
function DV.OptionThumb(groupId, optionId)  -- 选项缩略图
    local def = OptionDef(groupId, optionId)
    if def ~= nil and type(def.thumb) == "string" then return def.thumb end
    return nil
end
function DV.OptionValue(groupId, optionId)  -- 结算后写进 data.mcfDetail 的值
    local def = OptionDef(groupId, optionId)
    if def == nil then return nil end
    return def.value
end
function DV.VoteSeconds()  -- 本轮详情投票时长（秒）
    local cfg = ModeCfg()
    local sec = tonumber(cfg and cfg.DetailVoteSeconds)
    local voteCfg = (type(Vote) == "table") and Vote.config or nil
    if sec == nil then sec = tonumber(voteCfg and voteCfg.DetailTimeoutSeconds) or 15 end
    if sec < 1 then sec = 1 end
    return sec
end
local function Frames()  -- 秒 → 帧
    local voteCfg = (type(Vote) == "table") and Vote.config or nil
    local fps = tonumber(voteCfg and voteCfg.FramesPerSecond) or 25
    return math.max(1, math.floor(DV.VoteSeconds() * fps))
end
-- 状态
function DV.State()  -- 只读取得共同投票状态
    if type(data) ~= "table" then return nil end
    return data.mcfDetailVote
end
local function Ensure()  -- 补齐可序列化的投票状态（只在共同帧 / 共同事件里调用）
    data = data or {}
    if type(data.mcfDetailVote) ~= "table" then
        data.mcfDetailVote = {
            phase = DV.PHASE_IDLE, round = 0, votes = {}, eligible = {},
            startFrame = 0, endFrame = 0, results = {}, counts = {},
        }
    end
    local state = data.mcfDetailVote
    state.votes = state.votes or {}
    state.eligible = state.eligible or {}
    state.results = state.results or {}
    state.counts = state.counts or {}
    return state
end
function DV.Reset()
    data = data or {}
    data.mcfDetailVote = nil
    data.mcfDetail = nil
    pendingOpen = nil
    pendingClose = nil
end
function DV.IsHost()
    return LocalClient() == 0
end
function DV.IsEligible(state, client)  -- 该槽位现在有没有投票资格
    if type(state) ~= "table" or type(client) ~= "number" then return false end
    if type(state.eligible) == "table" and state.eligible[client] == true then return true end
    if type(GetClientTeamId) ~= "function" then return false end
    local ok, team = MCF_Invoke(GetClientTeamId, client)
    return ok and type(team) == "number" and team > 0
end
local function Round()  -- 共同轮次（与模式投票共用世界计数）
    return math.floor(tonumber(type(data) == "table" and data.mcfWorldCount or 0) or 0)
end
-- 跳过详情投票：直接采用每组第一个选项（默认值），并走与正常结算相同的应用链。
-- 各端都会执行（不依赖房主广播）：选项 / 默认值都是配置里的纯数据，结果必然一致。
function DV.Skip(frame)
    frame = math.floor(tonumber(frame) or 0)
    local state = Ensure()
    if state.phase == DV.PHASE_DONE then return true end
    local groups = DV.Groups()
    local results, counts, detail = {}, {}, {}
    for index = 1, #groups do
        local group = groups[index]
        local option = nil
        if type(group.options) == "table" then option = group.options[1] end
        if option ~= nil then
            results[group.id] = option.id
            counts[group.id] = {}
            detail[group.id] = option.value
        end
    end
    state.round = Round()
    state.results = results
    state.counts = counts
    state.startFrame = frame
    state.endFrame = frame
    state.phase = DV.PHASE_DONE
    -- 岛屿数量组被地图宽度整组过滤掉时，也要给生成逻辑一个确定的默认值
    if detail.islandcount == nil and CurrentMode() == "bedwars" then
        local cfg = ModeCfg()
        local bw = (cfg ~= nil and type(cfg.BedWars) == "table") and cfg.BedWars or {}
        detail.islandcount = math.floor(tonumber(bw.DefaultIslandCount) or 5)
    end
    -- 写共享生效值：与正常结算保持同一份字段
    data.mcfDetail = detail
    local okApply, err = MCF_Invoke(DV.ApplyAll, detail, frame)
    if not okApply and type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("detail vote skipped, apply failed: " .. tostring(err),
            L"[MCF] 详情投票已跳过，但应用默认值失败: ", tostring(err))
    end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("detail vote skipped by config: mode=" .. tostring(CurrentMode()),
            L"[MCF] 详情投票已按配置跳过: 模式 ", tostring(CurrentMode()))
    end
    return true
end
-- 开票
function DV.Begin(frame)  -- 房主发起开票
-- 投票被配置关闭：不建 ACTIVE 状态，直接按默认值结算，流水线下一帧就能继续。
    if not DV.VotingEnabled() then
        return DV.Skip(frame)
    end
    local state = Ensure()
    if state.phase ~= DV.PHASE_IDLE then return false end
    -- 岛屿数量组被地图宽度整组过滤掉时，直接按默认值结算。
    -- 不能返回 false：那样本轮永远停在 IDLE，加载流水线会一直等 IsDone。
    if #DV.Groups() == 0 then return DV.Skip(frame) end
    local round = Round()
    if not DV.IsHost() or pendingOpen == round or type(SendScriptEvent) ~= "function" then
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
    MCF_Invoke(SendScriptEvent, "MCF_DetailVoteOpen", string.format("%q", payload),
        MCF_Target("_mcf"), true)
    return true
end
function DV.OnOpen(params)  -- 全端共同建立状态
    if type(params) ~= "string" then return false end
    local roundText, frameText, maskText = params:match("^(%d+)|(%d+)|(%d+)$")
    local round = Integer(roundText, 0, 16000000)
    local frame = Integer(frameText, 0, 16000000)
    local mask = Integer(maskText, 0, 65535)
    if round == nil or frame == nil or mask == nil then return false end
    local state = Ensure()
    if state.phase ~= DV.PHASE_IDLE then return false end
    state.round = round
    state.votes = {}
    state.eligible = {}
    state.results = {}
    state.counts = {}
    for client = 0, 15 do
        if math.floor(mask / 2 ^ client) % 2 == 1 then state.eligible[client] = true end
    end
    state.startFrame = frame
    state.endFrame = frame + Frames()
    state.phase = DV.PHASE_ACTIVE
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("detail vote opened: round=" .. tostring(round)
            .. " groups=" .. tostring(#DV.Groups()) .. " / " .. tostring(DV.VoteSeconds()) .. "s",
            L"[MCF] 详情投票已开启: 第 ", tostring(round), L" 轮（",
            tostring(DV.VoteSeconds()), L" 秒）")
    end
    if mask == 0 then DV.Settle(frame) end
    return true
end
-- 选票
function DV.Cast(client, groupId, optionId, round)  -- 同一玩家在同一组改选不增加票数
    local state = Ensure()
    client = Integer(client, 0, 15)
    if state.phase ~= DV.PHASE_ACTIVE or client == nil then return false end
    if round ~= nil and round ~= state.round then return false end
    if not DV.IsEligible(state, client) then return false end
    if GroupDef(groupId) == nil or OptionDef(groupId, optionId) == nil then return false end
    local mine = state.votes[client]
    if type(mine) ~= "table" then mine = {}; state.votes[client] = mine end
    mine[groupId] = optionId
    return true
end
function DV.OnCast(params)  -- 共同事件入口：每包只投一个组
    if type(params) ~= "string" then return false end
    local roundText, clientText, groupId, optionId = params:match("^(%d+)|(%d+)|([%w_]+)|([%w_]+)$")
    local round = Integer(roundText, 0, 16000000)
    if round == nil then return false end
    return DV.Cast(Integer(clientText, 0, 15), groupId, optionId, round)
end
-- 统计
function DV.Tally(groupId)  -- 该组各选项票数
    local state = DV.State()
    local counts = {}
    local ids = DV.Options(groupId)
    for index = 1, #ids do counts[ids[index]] = 0 end
    if state ~= nil then
        for client = 0, 15 do
            local mine = state.votes[client]
            if type(mine) == "table" and DV.IsEligible(state, client) then
                local option = mine[groupId]
                if counts[option] ~= nil then counts[option] = counts[option] + 1 end
            end
        end
    end
    return counts
end
function DV.LocalVote(groupId)  -- 本机在该组的选择
    local state = DV.State()
    if state == nil then return nil end
    local mine = state.votes[LocalClient()]
    if type(mine) ~= "table" then return nil end
    return mine[groupId]
end
function DV.CanLocalVote()  -- 本机现在有没有投票资格
    local state = DV.State()
    if state == nil or state.phase ~= DV.PHASE_ACTIVE then return false end
    return DV.IsEligible(state, LocalClient())
end
function DV.EligibleCount()  -- 有资格的人数
    local state = DV.State()
    local count = 0
    if state ~= nil then
        for client = 0, 15 do
            if DV.IsEligible(state, client) then count = count + 1 end
        end
    end
    return count
end
function DV.VotedClients()  -- 已经把**所有组**都投了的客户端数
    local state = DV.State()
    local groups = GroupIds()
    local count = 0
    if state == nil or #groups == 0 then return 0 end
    for client = 0, 15 do
        local mine = state.votes[client]
        if type(mine) == "table" and DV.IsEligible(state, client) then
            local done = true
            for index = 1, #groups do
                if OptionDef(groups[index], mine[groups[index]]) == nil then
                    done = false
                    break
                end
            end
            if done then count = count + 1 end
        end
    end
    return count
end
function DV.VotedCount(groupId)  -- 某一组的已投人数（界面上每组单独显示）
    local state = DV.State()
    local count = 0
    if state ~= nil then
        for client = 0, 15 do
            local mine = state.votes[client]
            if type(mine) == "table" and DV.IsEligible(state, client)
                and OptionDef(groupId, mine[groupId]) ~= nil then
                count = count + 1
            end
        end
    end
    return count
end
function DV.FullyVoted()  -- 全员是否已经把所有组都投完
    local eligible = DV.EligibleCount()
    return eligible > 0 and DV.VotedClients() >= eligible
end
function DV.Countdown(frame)  -- 剩余秒数
    local state = DV.State()
    if state == nil or state.phase ~= DV.PHASE_ACTIVE then return 0 end
    local voteCfg = (type(Vote) == "table") and Vote.config or nil
    local fps = tonumber(voteCfg and voteCfg.FramesPerSecond) or 25
    local left = (tonumber(state.endFrame) or 0) - (tonumber(frame) or 0)
    return math.max(0, math.ceil(left / fps))
end
-- 结算
function DV.Settle(frame)  -- 每组独立取票数最多者，平票取配置顺序在前者
    frame = math.floor(tonumber(frame) or 0)
    local state = Ensure()
    if state.phase ~= DV.PHASE_ACTIVE then return false end
    local groups = DV.Groups()
    local results, counts = {}, {}
    for index = 1, #groups do
        local group = groups[index]
        local tally = DV.Tally(group.id)
        local winner = nil
        local best = -1
        for k = 1, #group.options do
            local option = group.options[k]
            local n = tally[option.id] or 0
            if n > best then winner = option; best = n end
        end
        if winner == nil then winner = group.options[1] end
        results[group.id] = winner.id
        counts[group.id] = tally
    end
    state.results = results
    state.counts = counts
    state.phase = DV.PHASE_DONE
    -- 写共享生效值：所有模块只读 data.mcfDetail，不再各自解析选项
    local detail = {}
    for groupId, optionId in pairs(results) do
        detail[groupId] = DV.OptionValue(groupId, optionId)
    end
    data.mcfDetail = detail
    -- 逐个应用（全部确定性、纯函数，不依赖本机状态）
    local okApply, err = MCF_Invoke(DV.ApplyAll, detail, frame)
    if not okApply and type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("detail apply failed: " .. tostring(err),
            L"[MCF] 详情投票应用失败: ", tostring(err))
    end
    -- 结算横幅：把每组结果拼一行
    if type(MCF_DynamicUI_Show) == "function" then
        local parts = {}
        local rows = {}
        for index = 1, #groups do
            local group = groups[index]
            local optionId = results[group.id]
            if optionId ~= nil then
-- 详细显示（2026-11 需求"信息显示详细一下"）：每组带上分组标题，
-- "掉落一半" → "Death drop: Half"，不用猜每个值是什么。
-- ★ 上屏只取英文词条：DUI 窄接口是 ANSI，中文组名/选项名会整串变 '?'
--   （实机就是 "????????: ????????"）。中文原文走下面的日志出口。
                local gDef = GroupDef(group.id)
                local oDef = OptionDef(group.id, optionId)
                local gText = (gDef ~= nil and type(gDef.label_key) == "string"
                    and type(MCF_DuiLang) == "function")
                    and MCF_DuiLang(gDef.label_key, tostring(group.id)) or tostring(group.id)
                local oText = (oDef ~= nil and type(oDef.label_key) == "string"
                    and type(MCF_DuiLang) == "function")
                    and MCF_DuiLang(oDef.label_key, tostring(optionId)) or tostring(optionId)
                parts[#parts + 1] = string.format("%s: %s", gText, oText)
                rows[#rows + 1] = {
                    group = tostring(group.id), option = tostring(optionId),
                    g = gText, o = oText,
                }
            end
        end
        local color = nil
        if type(Colour) == "function" then
            local okC, c = pcall(Colour, 210, 235, 255, 255)
            if okC then color = c end
        end
-- 俄文：DUI 宽接口只认 L"..." 字面量，动态拼串没法走宽接口。这里逐组
-- 用 lang/dui.lua 的固定宽词条 detail_<组>_<选项>（一行一组），既保留具体
-- 档位、又不会退回英文。英文 / 中文继续走下面的单行路径。
        local handledRu = false
        if type(MCF_Language) == "table" and MCF_Language.current == "Russian"
            and type(MCF_DuiToast) == "function" and #rows > 0 then
            local sent = 0
            for index = 1, #rows do
                local row = rows[index]
                local key = "detail_" .. row.group .. "_" .. row.option
                local fallback = string.format("%s: %s", row.g, row.o)
                local okToast = MCF_DuiToast(key, "MCF_DETAIL_" .. row.group,
                    fallback, 10, color)
                if okToast == true then sent = sent + 1 end
            end
            if sent > 0 then handledRu = true end
        end
        if not handledRu then
        local text = table.concat(parts, "  ")  -- 带了组标题，分隔压成 2 空格防溢出
-- 中文环境显示整句宽字符"本局设置已更新"；俄文逐组显示宽词条；
-- 英文环境保留逐项明细
        local wideReady = false
        if type(MCF_DuiTipText) == "function" then
            local _, wide = MCF_DuiTipText("toast_detail_updated", nil)
            wideReady = (wide == true)
        end
        if text ~= "" and wideReady and type(MCF_DuiToast) == "function" then
            MCF_DuiToast("toast_detail_updated", "MCF_DETAIL_RESULT", text, 10, color)
        elseif text ~= "" then
            local okFmt, formatted = pcall(string.format, "Settings: %s", text)
            if okFmt then text = formatted end
-- 2026-11 需求："延迟10秒消失" = 显示时长 6 → 10 秒（开局多停留一会儿，
-- 玩家来得及看清本局设置；参数是 MCF_DynamicUI_Show 的第 4 个 = 秒）。
            MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DETAIL_RESULT", text, 10, color)
        end
        end
    end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        local pieces = {}
        for index = 1, #groups do
            local group = groups[index]
            pieces[#pieces + 1] = tostring(group.id) .. "=" .. tostring(results[group.id])
        end
        Util.LogBoth("detail vote settled: " .. table.concat(pieces, " "),
            L"[MCF] 详情投票结算: ", table.concat(pieces, " "))
    end
    return true
end
function DV.ApplyAll(detail, frame)  -- 把每组结果写到真正生效的地方
    if type(detail) ~= "table" then return false end
    -- 0) 岛屿数量（起床战争）：写专用共享字段，空岛生成直接读它。
    -- 组被过滤 / 没人投票时回退配置默认值，保证生成永远拿到确定值。
    -- bedwars 的 terrain 固定 "skyisland"，不走 data.mcfDetail.terrain，
    -- 所以这里不碰 Grid.Mode.ApplyTerrain，避免影响其它模式的地形选择。
    if CurrentMode() == "bedwars" then
        local cfg = ModeCfg()
        local bw = (cfg ~= nil and type(cfg.BedWars) == "table") and cfg.BedWars or {}
        local n = math.floor(tonumber(detail.islandcount) or tonumber(bw.DefaultIslandCount) or 5)
        if n < 2 then n = 2 end
        data = data or {}
        data.mcfBWIslandCount = n
        -- 空岛大小：投票值是档位键（SizeTiers），生成端读这个字段查表；
        -- 组被过滤 / 没人投票时回退配置默认档。
        data.mcfBWIslandSize = tostring(detail.islandsize or bw.SizeTierDefault or "medium")
        -- 波动高度投票已整组移除（起伏仍太大）：固定写配置默认档。
        -- ★ 不读 detail.heightvar —— 防止旧一局的投票残留值在这里复活。
        data.mcfBWHeightVar = tostring(bw.HeightTierDefault or "medium")
    end
    -- 1) 地形风格 / 种子：只记录，真正 Activate 在 commit 阶段（流水线里）
    if type(Grid.Mode) == "table" and type(Grid.Mode.ApplyTerrain) == "function" then
        MCF_Invoke(Grid.Mode.ApplyTerrain, detail.terrain, nil)
    end
    -- 2) 发育保护（沿用旧 applier）
    if type(Grid.ProtectVote) == "table" and type(Grid.ProtectVote.Apply) == "function" then
        MCF_Invoke(Grid.ProtectVote.Apply, tonumber(detail.protect) or 0, frame)
    end
    -- 3) 复活时间
    if type(Grid.RespawnVote) == "table" and type(Grid.RespawnVote.Apply) == "function" then
        MCF_Invoke(Grid.RespawnVote.Apply, tonumber(detail.respawn) or 0)
    end
    -- 4) 死亡掉落
    -- 只有"有掉落组"的模式才按票走；饥饿游戏没有这一组（死亡必定全掉），
    -- detail.drop 是 nil，这里传 nil 会被 applier 归一到 "all"，
    -- 随后 PrepareMode 还会再强制一次，两道保险。
    if type(Grid.DeathDropVote) == "table" and type(Grid.DeathDropVote.Apply) == "function" then
        MCF_Invoke(Grid.DeathDropVote.Apply, detail.drop)
    end
    -- 4.5) 死亡经验处理（起床战争）：保留 / 一半 / 全部
    -- 只有床战有这一组；其它模式 detail.deathexp 是 nil，applier 会归一到默认档。
    if type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.Apply) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.Apply, detail.deathexp)
    end
    -- 5) 空间遮罩（生存对抗的 mask 组）
    -- 只有生存对抗有这一组；饥饿游戏 detail.mask 是 nil，Apply 会取配置默认值，
    -- 紧接着第 6 步的 PrepareMode 又会强制关闭它 —— 两道保险，顺序不能反。
    if type(Grid.MaskVote) == "table" and type(Grid.MaskVote.Apply) == "function" then
        MCF_Invoke(Grid.MaskVote.Apply, detail.mask)
    end
    -- 5.5) 连锁破坏（生存对抗的 chain 组，需求 2026-11-22）
    -- 只有生存对抗有这一组；其它模式 detail.chain 是 nil，Apply 会按"非生存对抗
    -- 一律关"的规则强制写 false，上一局的投票残留不会复活。
    if type(Grid.ChainVote) == "table" and type(Grid.ChainVote.Apply) == "function" then
        MCF_Invoke(Grid.ChainVote.Apply, detail.chain)
    end
    -- 6) 模式专属准备（饥饿：全掉 + 阵营 + 收缩区 + 强制关闭空间遮罩；
    -- 床战：床布点表）。放在最后 = 模式硬规则永远盖过投票结果。
    if type(Grid.Mode) == "table" and type(Grid.Mode.PrepareMode) == "function" then
        MCF_Invoke(Grid.Mode.PrepareMode, detail)
    end
    return true
end
function DV.OnSettle(params)  -- 提前结算事件
    if type(params) ~= "string" then return false end
    local round = Integer(params, 0, 16000000)
    if round == nil then return false end
    local state = DV.State()
    if type(state) ~= "table" or state.phase ~= DV.PHASE_ACTIVE or state.round ~= round then
        return false
    end
    return DV.Settle(data.mcfFrame or 0) == true
end
-- 物理帧
function DV.Update(frame)  -- 到点兜底结算 + 房主全员投完提前结算
    frame = math.floor(tonumber(frame) or 0)
-- 配置关闭：保证状态一定落到 DONE（重进 / 中途加入也走这里），不再等 30 秒
    if not DV.VotingEnabled() then
        local s = DV.State()
        if s == nil or s.phase ~= DV.PHASE_DONE then DV.Skip(frame) end
        return
    end
    local state = DV.State()
    if state == nil or state.phase ~= DV.PHASE_ACTIVE then
        -- 窄地图把岛屿数量组整组过滤掉时 Begin 会直接 Skip；这里再兜一层，
        -- 保证任何路径下状态都能落到 DONE，加载流水线不会停在等结算。
        if #DV.Groups() == 0 and (state == nil or state.phase ~= DV.PHASE_DONE) then
            DV.Skip(frame)
        end
        return
    end
    if frame >= (tonumber(state.endFrame) or 0) then
        DV.Settle(frame)
        return
    end
    if DV.IsHost() and pendingClose ~= state.round and type(SendScriptEvent) == "function"
        and DV.FullyVoted() then
        pendingClose = state.round
        MCF_Invoke(SendScriptEvent, "MCF_DetailVoteSettle",
            string.format("%q", tostring(state.round)), MCF_Target("_mcf"), true)
    end
end
-- 面板数据源（界面按这两页取数）
function DV.IsActive()  -- 详情投票是否进行中（界面切到页 2 的条件）
    local state = DV.State()
    return state ~= nil and state.phase == DV.PHASE_ACTIVE
end
function DV.IsDone()
    local state = DV.State()
    return state ~= nil and state.phase == DV.PHASE_DONE
end
function DV.Request(groupId, optionId)  -- 卡片点击：只发包
    local state = DV.State()
    if not DV.IsActive() then return false end
    if GroupDef(groupId) == nil or OptionDef(groupId, optionId) == nil then return false end
    local client = LocalClient()
    if not DV.IsEligible(state, client) then
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("detail vote: client " .. tostring(client) .. " not eligible, ignored",
                L"[MCF] 本机槽位 ", tostring(client), L" 没有投票资格，选票未提交")
        end
        return false
    end
    if type(SendScriptEvent) ~= "function" then return false end
    local payload = tostring(state.round) .. "|" .. tostring(client) .. "|"
        .. tostring(groupId) .. "|" .. tostring(optionId)
    MCF_Invoke(SendScriptEvent, "MCF_DetailVoteCast", string.format("%q", payload),
        MCF_Target("_mcf"), true)
    return true
end
-- 引擎事件入口（必须是根 script.lua 的全局函数）
function MCF_DetailVoteOpen(params)
    return DV.OnOpen(params)
end
function MCF_DetailVoteCast(params)
    return DV.OnCast(params)
end
function MCF_DetailVoteSettle(params)
    return DV.OnSettle(params)
end
