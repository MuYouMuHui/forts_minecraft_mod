-- scripts/load/02_controls.lua —— 加载界面的刷新与阶段判断
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["02_controls"] = (tonumber(MCF_LOAD_TRACE["02_controls"]) or 0) + 1
local __MCF_SCOPE = MCFModules.loading_ui -- 本机模块上下文
Grid = Grid or {}
Grid.Load = Grid.Load or {}
local LoadUI = Grid.Load
-- ★ 作用域字段兜底（同 03_progress.lua）：02_controls 每帧被调用，
-- __MCF_SCOPE.Util 为 nil 时会直接抛 nil 索引，界面刷新就断了。
if type(__MCF_SCOPE.Util) ~= "table" then __MCF_SCOPE.Util = Grid.Utils end
if type(__MCF_SCOPE.Config) ~= "table" then __MCF_SCOPE.Config = Grid.config end
if type(__MCF_SCOPE.GridGrid) ~= "table" then __MCF_SCOPE.GridGrid = Grid.Grid end
-- 当前阶段 1..5（5 = 全部完成）
function LoadUI.Phase()
    if Terrain.Sample.done and Ore.Generate.done then
        if LoadUI.RenderProgress() >= 1 then return 5 end
        return 4
    end
    if Terrain.Sample.done then return 3 end
    if Terrain.Sample.scanned then return 2 end
    return 1
end
-- 绘制方块进度 0~1
-- 整图渲染：按"已建控件 / 方块总数"算；
-- 视野剔除模式只画视野内，分母没法算，直接当作已完成。
function LoadUI.RenderProgress()
    if Blocks == nil or Blocks.Render == nil then return 1 end
    if Blocks.config == nil or Blocks.config.RenderWholeMap ~= true then return 1 end
    local total = 0
    if Blocks.Total ~= nil then total = Blocks.Total() end
    if not __MCF_SCOPE.Util.IsFinite(total) or total <= 0 then return 1 end
    local made = Blocks.Render.createdTotal or 0
    local p = made / total
    if p > 1 then p = 1 end
    if p < 0 then p = 0 end
    return p
end
-- 当前进度 0~1，四段：
-- 1. 遍历地形（扫描轮廓） 0.00 ~ 0.08
-- 2. 缓存地面 + 两段投票 0.08 ~ 0.16（投票期间进度条停住）
-- 3. 逐列铺方块 0.16 ~ 0.55
-- 4. 撒矿 + 画方块 0.55 ~ 1.00
-- 投票期间：进度条跟着倒计时走；全员投完再往前跳一点。
-- base/span 是该轮投票在总进度里占的区间。
function LoadUI.VoteProgress(base, span, left, total, voted, eligible)
    total = tonumber(total) or 30
    if total < 1 then total = 30 end
    left = tonumber(left) or total
    local ratio = 1 - left / total
    if ratio < 0 then ratio = 0 end
    if ratio > 1 then ratio = 1 end
    local p = base + ratio * span
    if type(eligible) == "number" and eligible > 0
        and type(voted) == "number" and voted >= eligible then
        p = p + 0.03
    end
    local cap = base + span + 0.03
    if p > cap then p = cap end
    return p
end
function LoadUI.Progress()
    -- 两段投票优先：进度条从 base 走到 base+span，倒计时归零正好走满；
    -- 全部玩家投完时再加 3%（投票会提前结算，这一下就是"直接加一点"）。
    local Vote = _G.Vote
    local voteFrame = (__MCF_SCOPE.Util and __MCF_SCOPE.Util.frame) or 0
    if Vote ~= nil and type(Vote.IsActive) == "function" and Vote.IsActive() then
        local left = (type(Vote.Countdown) == "function") and Vote.Countdown(voteFrame) or 0
        -- 起点 0.16 = VOTE_END：缓存地面阶段最高到 0.14，这里不会被
        -- lastProgress 钳制：起点过低会让进度条前 22 秒一直显示 16%。
        return LoadUI.VoteProgress(0.16, 0.08, left, Vote.ModeSeconds(),
            Vote.VotedCount(), Vote.EligibleCount())
    end
    local DV = Grid ~= nil and Grid.DetailVote or nil
    if DV ~= nil and type(DV.IsActive) == "function" and DV.IsActive() then
        local left = (type(DV.Countdown) == "function") and DV.Countdown(voteFrame) or 0
        return LoadUI.VoteProgress(0.24, 0.08, left, DV.VoteSeconds(),
            DV.VotedClients(), DV.EligibleCount())
    end
    -- 阶段 1：轮廓还没扫完
    if not Terrain.Sample.scanned and not Terrain.Sample.done then
        return 0
    end
    -- 新开局流程：先按列缓存原版地面段（0.08 ~ 0.14）
    if not Terrain.Sample.done then
        local source = Terrain.Source
        if source ~= nil and source.Pending ~= nil and source.Pending() then
            local p = 0
            if source.CaptureProgress ~= nil then p = source.CaptureProgress() end
            return LoadUI.PHASE_SCAN_END + p * (LoadUI.CAPTURE_END - LoadUI.PHASE_SCAN_END)
        end
        if Terrain.Sample.deferred and not Terrain.Sample.fillStarted then
            -- 群系注入空档：最多挪 2%，让玩家看得出还在动
            local wait = 0
            if Grid.Api ~= nil and __MCF_SCOPE.Util.IsFinite(Grid.Api.grassWaitFrames) then
                wait = Grid.Api.grassWaitFrames
            end
            local limit = 300
            if Grid.Api ~= nil and __MCF_SCOPE.Util.IsFinite(Grid.Api.GRASS_WAIT_FRAMES) then
                limit = Grid.Api.GRASS_WAIT_FRAMES
            end
            if limit < 1 then limit = 1 end
            local p = wait / limit
            if p > 1 then p = 1 end
            if p < 0 then p = 0 end
            return LoadUI.VOTE_END + p * 0.02
        end
    end
    -- 阶段 3：逐列铺方块
    if not Terrain.Sample.done then
        local fill = 0
        if Terrain.Sample.FillProgress ~= nil then
            fill = Terrain.Sample.FillProgress()
        end
        return LoadUI.VOTE_END + fill * (LoadUI.PHASE_FILL_END - LoadUI.VOTE_END)
    end
    -- 阶段 4：撒矿完成之后开始画方块
    if Ore.Generate.done then
        local render = LoadUI.RenderProgress()
        if render >= 1 then return 1 end
        return LoadUI.PHASE_ORE_END + render * (LoadUI.PHASE_RENDER_END - LoadUI.PHASE_ORE_END)
    end
    -- 阶段 4：撒矿
    if not Ore.Generate.done then
        local ore = 0
        if Ore.Generate.Progress ~= nil then
            ore = Ore.Generate.Progress()
        end
        return LoadUI.PHASE_FILL_END + ore * (LoadUI.PHASE_ORE_END - LoadUI.PHASE_FILL_END)
    end
    return 1
end
-- 玩家 / 阵营统计
-- Forts 没有"在线人数"接口，只能问"某一边有没有真人"（IsHumanOnSide）；
-- 阵营数用 GetTeamCount/GetTeamId 推（单人局也是两边：人 vs AI）
function LoadUI.PlayerStats()
    local sideSet = {}
    local sideCount = 0
    if type(GetTeamCount) == "function" and type(GetTeamId) == "function" then
        local ok, teamCount = MCF_Invoke(GetTeamCount)
        if ok and __MCF_SCOPE.Util.IsFinite(teamCount) then
            for i = 0, math.floor(teamCount) - 1 do
                local okId, teamId = MCF_Invoke(GetTeamId, i)
                if okId and __MCF_SCOPE.Util.IsFinite(teamId) then
                    local side = teamId % (MAX_SIDES or 100)
                    if side > 0 and sideSet[side] == nil then
                        sideSet[side] = true
                        sideCount = sideCount + 1
                    end
                end
            end
        end
    end
    local humans = 0
    if type(IsHumanOnSide) == "function" then
        if sideCount == 0 then
            sideSet[1] = true
            sideSet[2] = true
            sideCount = 2
        end
        for side = 1, 2 do
            if sideSet[side] then
                local ok, isHuman = MCF_Invoke(IsHumanOnSide, side)
                if ok and isHuman == true then humans = humans + 1 end
            end
        end
    end
    if sideCount < 1 then sideCount = 2 end
    return humans, sideCount
end
-- 方块总数（模块没加载就 0）
function __MCF_SCOPE.BlockTotal()
    if Blocks ~= nil and Blocks.Total ~= nil then
        local ok, total = MCF_Invoke(Blocks.Total)
        if ok and __MCF_SCOPE.Util.IsFinite(total) then return total end
    end
    return 0
end
-- 缓存模组可用数（没探测到就 0）
function __MCF_SCOPE.CacheCount()
    if Cache ~= nil and __MCF_SCOPE.Util.IsFinite(Cache.availableCount) then
        return Cache.availableCount
    end
    return 0
end
-- 刷新投票页（把当前该显示哪一页交给 Grid.VoteUI 决定）
-- 界面层的失败只记一条限频错误，绝不影响加载流水线本身。
function LoadUI.RefreshVote()
    if Grid.VoteUI == nil or type(Grid.VoteUI.Step) ~= "function" then return end
    local f = 0
    if type(__MCF_SCOPE.Util) == "table" and type(__MCF_SCOPE.Util.frame) == "number" then
        f = __MCF_SCOPE.Util.frame
    end
    local ok, err = MCF_Invoke(Grid.VoteUI.Step, f)
    if not ok then
        __MCF_SCOPE.Util.ErrorRate("voteui", "vote ui step failed: " .. tostring(err))
    end
end
MCF_LOAD_TRACE["02_controls_done"] = true
