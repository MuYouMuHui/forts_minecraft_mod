-- scripts/load/03_progress.lua —— 阶段文案与每帧重画
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["03_progress"] = (tonumber(MCF_LOAD_TRACE["03_progress"]) or 0) + 1
local __MCF_SCOPE = MCFModules.loading_ui -- 本机模块上下文
local Panel = __MCF_SCOPE.Panel -- 自适应缩放用
Grid = Grid or {}
Grid.Load = Grid.Load or {}
local LoadUI = Grid.Load
-- ★ 作用域字段兜底：拆分重构后 __MCF_SCOPE.Util / .Config / .GridGrid 曾是 nil，
-- 而本文件每帧都要用 __MCF_SCOPE.Util.IsFinite / .WithControlFrame / .frame，
-- 一抛错就再也走不到投票页那一步。这里在装载期就把它们补齐
-- （Grid.Utils 与 world_runtime.Util 是同一个表，.frame 共享）。
if type(__MCF_SCOPE.Util) ~= "table" then __MCF_SCOPE.Util = Grid.Utils end
if type(__MCF_SCOPE.Config) ~= "table" then __MCF_SCOPE.Config = Grid.config end
if type(__MCF_SCOPE.GridGrid) ~= "table" then __MCF_SCOPE.GridGrid = Grid.Grid end
local U = __MCF_SCOPE.Util
if type(U) ~= "table" then U = Grid.Utils end
if type(U) ~= "table" then U = {} end
-- 安全版 IsFinite：U 缺失或没有该方法时退化成内联判断
local function IsFinite(v)
    if type(U.IsFinite) == "function" then return U.IsFinite(v) end
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end
-- 组装五行文案：状态行 + 三条详细行（阶段行并进状态行里）
-- 返回 statusText, detail1, detail2, detail3
function LoadUI.BuildLines(progress)
    local percent = math.floor(progress * 100 + 0.5)
    local blocks = __MCF_SCOPE.BlockTotal()
    -- 网格还没建起来（世界还没准备好）：直接说清楚，不要显示 0% 让人误解
    if __MCF_SCOPE.GridGrid ~= nil and __MCF_SCOPE.GridGrid.IsReady ~= nil
        and not __MCF_SCOPE.GridGrid.IsReady() then
        return __MCF_SCOPE.Text("load_waiting", "waiting for world..."), "", "", ""
    end
    if not Terrain.Sample.scanned and not Terrain.Sample.done
        and (Terrain.Sample.fillTotal or 0) <= 0 then
        return __MCF_SCOPE.Text("load_preparing", "preparing..."), "", "", ""
    end
    -- 缓存原版地面段阶段（还没投票，原版地形仍在）
    local source = Terrain.Source
    if source ~= nil and source.Pending ~= nil and source.Pending() then
        local p = 0
        if source.CaptureProgress ~= nil then p = source.CaptureProgress() or 0 end
        return __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_capture", ""),
                percent, math.floor(p * 100 + 0.5), blocks),
            __MCF_SCOPE.Text("phase_capture", "缓存地面"),
            __MCF_SCOPE.Text("load_preparing", "准备中..."),
            ""
    end
    -- 两段投票：进度条停在 VOTE_END 不动，这里单独报票数 / 倒计时 / 自己的选择
    local Vote = _G.Vote
    local DV = Grid.DetailVote
    if Vote ~= nil and type(Vote.IsActive) == "function" and Vote.IsActive() then
        local counts, total = Vote.Tally()
        local voted = Vote.VotedCount() or 0
        local eligible = Vote.EligibleCount() or 0
        local left = Vote.Countdown(__MCF_SCOPE.Util.frame or 0) or 0
        local choice = Vote.LocalVote()
        local yourText = __MCF_SCOPE.Text("load_vote_choice_none", "未投")
        if choice ~= nil then
            local ok, text = MCF_Invoke(Vote.OptionText, choice)
            if ok and type(text) == "string" then yourText = text end
        end
        -- 倒计时已经由副标题（SubLines）显示，状态行改成"百分比 + 阶段"，
        -- 不再重复同一句倒计时，但加载进度仍然可见。
        local statusText = __MCF_SCOPE.Format("%d%%   %s", percent,
            __MCF_SCOPE.Text("phase_vote", "玩法投票"))
        local tally = {}
        local options = Vote.Options()
        for i = 1, #options do
            local ok, text = MCF_Invoke(Vote.OptionText, options[i])
            local label = (ok and type(text) == "string") and text or options[i]
            tally[i] = label .. " " .. tostring((counts and counts[options[i]]) or 0)
        end
        return statusText,
            __MCF_SCOPE.Format("%s: %s", __MCF_SCOPE.Text("vote_your", "你的选择"), yourText),
            table.concat(tally, "    "),
            ""
    end
    if DV ~= nil and type(DV.IsActive) == "function" and DV.IsActive() then
        local voted = (type(DV.VotedClients) == "function") and DV.VotedClients() or 0
        local eligible = (type(DV.EligibleCount) == "function") and DV.EligibleCount() or 0
        local left = (type(DV.Countdown) == "function") and DV.Countdown(__MCF_SCOPE.Util.frame or 0) or 0
        local statusText = __MCF_SCOPE.Format("%d%%   %s", percent,
            __MCF_SCOPE.Text("phase_detail_vote", "细节投票"))
        -- 每组一行：组名 + 本机选择 + 已投人数
        local lines = {}
        local groups = DV.Groups()
        for i = 1, #groups do
            local group = groups[i]
            local choice = DV.LocalVote(group.id)
            local label = (choice ~= nil) and DV.OptionText(group.id, choice)
                or __MCF_SCOPE.Text("load_vote_choice_none", "未投")
            lines[#lines + 1] = DV.GroupText(group.id) .. ": " .. tostring(label)
        end
        return statusText, "", "", ""
    end
    -- 群系注入：投票结束 → 铺第一列之前的空档（最多 12 秒，必须让玩家看到还在动）
    if Terrain.Sample.deferred and not Terrain.Sample.done
        and not Terrain.Sample.fillStarted then
        local bridge = Grid.BiomeBridge
        local registered = 0
        local stageText = __MCF_SCOPE.Text("phase_probe", "探测群系模组")
        local detail = __MCF_SCOPE.Text("load_detail_biome", "")
        if bridge ~= nil then
            if bridge.BiomeCount ~= nil then
                local ok, n = MCF_Invoke(bridge.BiomeCount)
                if ok and __MCF_SCOPE.Util.IsFinite(n) then registered = n end
            end
            if bridge.modulePresent ~= nil then
                if bridge.grassReady == true then
                    stageText = __MCF_SCOPE.Text("phase_fillready", "准备铺方块")
                    detail = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_detail_biome_ok", ""), registered)
                elseif bridge.modulePresent == false then
                    stageText = __MCF_SCOPE.Text("phase_fillready", "准备铺方块")
                    detail = __MCF_SCOPE.Text("load_detail_biome_none", "")
                else
                    local wait = 0
                    if Grid.Api ~= nil and __MCF_SCOPE.Util.IsFinite(Grid.Api.grassWaitFrames) then
                        wait = Grid.Api.grassWaitFrames
                    end
                    local limit = 300
                    if Grid.Api ~= nil and __MCF_SCOPE.Util.IsFinite(Grid.Api.GRASS_WAIT_FRAMES) then
                        limit = Grid.Api.GRASS_WAIT_FRAMES
                    end
                    if limit < 1 then limit = 1 end
                    stageText = __MCF_SCOPE.Text("phase_grass", "")
                        .. " " .. tostring(math.floor(wait)) .. "/" .. tostring(limit)
                end
            end
        end
        return __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_biome", ""),
                percent, registered, stageText, blocks),
            detail, "", ""
    end
    local phase = LoadUI.Phase()
    local phaseName
    if phase == 1 then phaseName = __MCF_SCOPE.Text("phase_scan", "")
    elseif phase == 2 then phaseName = __MCF_SCOPE.Text("phase_fill", "")
    elseif phase == 3 then phaseName = __MCF_SCOPE.Text("phase_ore", "")
    elseif phase == 4 then phaseName = __MCF_SCOPE.Text("phase_render", "")
    else phaseName = __MCF_SCOPE.Text("phase_done", "") end
    local shownPhase = phase
    if shownPhase > LoadUI.PHASE_TOTAL then shownPhase = LoadUI.PHASE_TOTAL end
    -- 状态行：百分比 + 阶段名 + 方块数
    local statusText
    if phase == 1 then
        statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_scan", ""), percent, blocks)
    elseif phase == 2 then
        statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_fill", ""),
            percent, Terrain.Sample.fillDone or 0, Terrain.Sample.fillTotal or 0, blocks)
    elseif phase == 3 then
        statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_ore", ""),
            percent, Ore.Generate.seedDone or 0, Ore.Generate.seedTotal or 0, blocks)
    elseif phase == 4 then
        local made = 0
        local total = blocks
        if Blocks ~= nil and Blocks.Render ~= nil then made = Blocks.Render.createdTotal or 0 end
        if not __MCF_SCOPE.Util.IsFinite(total) or total < 1 then total = made end
        statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_render", ""),
            percent, made, total, blocks)
    else
        statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_status_done", ""), percent, blocks)
    end
    statusText = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_phase", ""),
        shownPhase, LoadUI.PHASE_TOTAL, phaseName) .. "    " .. statusText
    -- 详细行 1：地形遍历（扫描完才有数字）
    local scan = Terrain.Sample.scan or {}
    local detail1 = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_detail_terrain", ""),
        scan.blocks or 0, scan.edges or 0, scan.vertices or 0,
        Terrain.Sample.CellCount and Terrain.Sample.CellCount() or 0)
    -- 详细行 2：填铺进度 + 材质计数
    local stats = Terrain.Sample.stats or {}
    local live = Terrain.Sample.fillState or {}
    local detail2 = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_detail_fill", ""),
        Terrain.Sample.fillDone or 0, Terrain.Sample.fillTotal or 0,
        stats.grass or live.grass or 0, stats.dirt or live.dirt or 0,
        stats.stone or live.stone or 0, stats.deepslate or live.deepslate or 0,
        stats.bedrock or live.bedrock or 0)
    -- 详细行 3：矿物统计 / 群系种数 / 帧号
    local oreStats = Ore.Generate.stats or {}
    local lang = "?"
    if MCF_Language ~= nil and type(MCF_Language.current) == "string" then
        lang = MCF_Language.current
    end
    local biomeCount = 0
    if Grid.BiomeBridge ~= nil and Grid.BiomeBridge.BiomeCount ~= nil then
        local ok, n = MCF_Invoke(Grid.BiomeBridge.BiomeCount)
        if ok and __MCF_SCOPE.Util.IsFinite(n) then biomeCount = n end
    end
    local detail3 = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_detail_biome_count", ""),
        lang, biomeCount, blocks, LoadUI.shownFrames or 0)
    if phase >= 4 and oreStats.veins ~= nil then
        detail3 = __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_detail_ore", ""),
                Ore.Generate.seedDone or 0, Ore.Generate.seedTotal or 0,
                oreStats.veins or 0, oreStats.blocks or 0, oreStats.deepest or 0)
            .. "   " .. detail3
    end
    return statusText, detail1, detail2, detail3
end
-- 兼容旧调用：只取状态行
function LoadUI.BuildText(progress)
    return LoadUI.BuildLines(progress)
end
-- 立刻重画一次：状态行 / 三条详细行 / 进度条宽度 / 副标题
function LoadUI.Paint()
    local progress = LoadUI.Progress()
    if progress < LoadUI.lastProgress then progress = LoadUI.lastProgress end
    LoadUI.lastProgress = progress
    local statusText, detail1, detail2, detail3 = LoadUI.BuildLines(progress)
    local cfg = LoadUIConfig or {}
    local bar = cfg.bar or {}
    local k = (Panel ~= nil and type(Panel.FitScale) == "function") and Panel.FitScale() or 1
    local barWidth = math.floor((tonumber(bar.width) or 1064) * progress * k + 0.5)
    if barWidth < 1 then barWidth = 1 end
    local barH = (tonumber(bar.height) or 12) * k
    __MCF_SCOPE.Util.WithControlFrame(0, function()
        local barBg = LoadUI.NAME_BAR_BG
        if barWidth ~= LoadUI.lastBarWidth then
            LoadUI.lastBarWidth = barWidth
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, LoadUI.NAME_ROOT, LoadUI.NAME_BAR_FG,
                    { x = barWidth, y = barH, z = 0 })
            end
        end
        if type(SetControlText) ~= "function" then return end
        -- 每次刷新都写：状态和详细数字都可能变
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_STATUS, statusText)
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_DETAIL1, detail1)
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_DETAIL2, detail2)
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_DETAIL3, detail3)
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_TITLE,
            LoadUI.TitleText())
        MCF_Invoke(SetControlText, LoadUI.NAME_ROOT, LoadUI.NAME_SUB,
            LoadUI.SubLines((type(U) == "table" and U.frame) or 0))
    end)
    LoadUI.lastStatus = statusText
    return progress
end
-- 由引擎 OnUpdate（显示帧）驱动：方块生成进度每个显示帧重画一次。
-- frame = 最后物理帧号（MCF.lastFrame），只用于超时 / 自动隐藏的时长计数；
-- 显示帧率随机器浮动，不能拿显示帧数当钟表。
function LoadUI.Update(frame)
    local cfg = Grid ~= nil and Grid.config or nil
    -- 只有显式关掉加载界面（LoadScreen == false）才整体跳过；
    -- nil / 缺字段一律当成"开着"。
    if type(cfg) == "table" and cfg.LoadScreen == false then return end
    -- 屏幕尺寸未就绪时 Show 会跳过；先确保加载界面（以及根控件）按实测尺寸建好，再驱动投票页
    if not LoadUI.shown then
        if type(LoadUI.EnsureShown) == "function" then LoadUI.EnsureShown() end
    end
    LoadUI.RefreshVote()
    if not LoadUI.shown then return end
    local now = tonumber(frame) or 0
    if LoadUI.shownAtFrame == nil then LoadUI.shownAtFrame = now end
    -- 诊断行里的帧号沿用物理帧口径（字段含义与旧实现一致）
    LoadUI.shownFrames = now - LoadUI.shownAtFrame
    -- 投票阶段：挂出投票页并刷新；投票结束就收起来
    local voting = false
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.IsVisible) == "function" then
        voting = Grid.VoteUI.IsVisible() == true
    end
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.WantedPage) == "function" then
        voting = (Grid.VoteUI.WantedPage() ~= 0)
    end
    -- 兜底：界面挂太久（默认 750 物理帧 ≈ 30 秒）无论进度如何都关掉；
    -- 投票期间不计时，等票期间关掉就没法投了
    local timeout = type(cfg) == "table" and cfg.LoadTimeoutFrames or nil
    if not IsFinite(timeout) or timeout < 1 then timeout = 750 end
    if not voting and LoadUI.shownFrames >= timeout then
        if type(U.LogBoth) == "function" then
            U.LogBoth("loading screen timed out, hidden automatically",
                L"[MCF] 加载界面超时，已自动隐藏")
        end
        LoadUI.timeoutHidden = true
        LoadUI.Hide()
        return
    end
    local progress = LoadUI.Paint()
    -- 投票页：交给界面层决定显示哪一页
    LoadUI.RefreshVote()
    -- 生成完成后按物理帧撑一段时间再自动关掉（默认 50 帧 ≈ 2 秒）
    if progress >= 0.999 then
        if LoadUI.doneAtFrame == nil then LoadUI.doneAtFrame = now end
        local autoHide = type(cfg) == "table" and cfg.LoadAutoHideFrames or nil
        if not IsFinite(autoHide) or autoHide < 1 then autoHide = 50 end
        if now - LoadUI.doneAtFrame >= autoHide then
            LoadUI.timeoutHidden = true
            LoadUI.Hide()
        end
    else
        LoadUI.doneAtFrame = nil
    end
end
MCF_LOAD_TRACE["03_progress_done"] = true
