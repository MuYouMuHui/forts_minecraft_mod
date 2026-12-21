-- 调试显示面板：帧延迟、方块统计、渲染速率、缓存明细与管线状态
Grid.Hud = {}
-- 空指标兜底：脚本只热更单个文件时仍能安全读取，不会每帧抛错
local EMPTY_LOOP = { cap = 0, count = 0, cur = nil, min = nil, max = nil, avg = nil, skipped = 0 }
local EMPTY_METRICS = {
    lastFrame = nil,
    Now = nil,
    PollModule = function() end,
    ModuleTelemetry = function() return nil, nil end,
    CoreRender = function() return nil end,
    LoopInterval = function() return EMPTY_LOOP end,
    LoopCost = function() return EMPTY_LOOP end,
    SetActive = function() end,
}
-- 动态代理：始终按当前 Grid.DebugMetrics 取值，避免加载顺序或热重载时序导致捕获 nil
local Metrics = setmetatable({}, { __index = function(_, key)
    local m = Grid.DebugMetrics
    if type(m) == "table" and m[key] ~= nil then return m[key] end
    return EMPTY_METRICS[key]
end })
-- 动态代理文案表：未装载时返回空表，由 BuildAll 统一显示等待提示
local EMPTY_STRINGS = { zh = {}, en = {}, ru = {}, For = function() return {} end }
local Strings = setmetatable({}, { __index = function(_, key)
    local s = Grid.DebugStrings
    if type(s) == "table" and s[key] ~= nil then return s[key] end
    return EMPTY_STRINGS[key]
end })
local Cfg = Grid.DebugPanelConfig or {}
local H = Grid.Hud
H.FRAME_SCREEN = tonumber(Cfg.FrameScreen) or 0
H.LastText = nil
H.LastLines = nil
H.LastColours = nil
H.LastLineCount = 0
local colourCache = {}
-- 过滤非有限数值
local function Num(v)
    v = tonumber(v)
    if v == nil or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end
-- 整数显示，缺失显示占位符
local function IntStr(v)
    v = Num(v)
    if v == nil then return "--" end
    return tostring(math.floor(v + (v >= 0 and 0.5 or -0.5)))
end
-- 固定小数位显示
local function Fixed(v, digits)
    v = Num(v)
    if v == nil then return "--" end
    return string.format("%." .. tostring(digits or 2) .. "f", v)
end
-- 对齐固定小数位数值
local function FieldNum(v, digits, width)
    v = Num(v)
    if v == nil then return string.format("%" .. tostring(width or 0) .. "s", "--") end
    return string.format("%" .. tostring(width or 0) .. "." .. tostring(digits or 2) .. "f", v)
end
-- 拼接非空文本片段
local function Join(parts, sep)
    local out = {}
    local i
    for i = 1, #parts do
        local s = parts[i]
        if s ~= nil and s ~= "" then out[#out + 1] = tostring(s) end
    end
    return table.concat(out, sep or "")
end
-- 取控件配色对象（引擎 Colour 可用时优先）
local function GetColour(key)
    local colours = Cfg.Colours or {}
    local rgb = colours[key] or (key == "backdrop" and { 10, 14, 22, 232 }) or colours.normal or { 226, 232, 240, 255 }
    local cached = colourCache[key]
    if cached ~= nil then return cached end
    local obj = nil
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, rgb[1], rgb[2], rgb[3], rgb[4])
        if ok and made ~= nil then obj = made end
    end
    if obj == nil then obj = { r = rgb[1], g = rgb[2], b = rgb[3], a = rgb[4] } end
    colourCache[key] = obj
    return obj
end
-- 按阈值选择颜色档
local function LevelColour(v, warn, bad)
    v = Num(v)
    if v == nil then return "dim" end
    if bad ~= nil and v >= bad then return "bad" end
    if warn ~= nil and v >= warn then return "warn" end
    return "good"
end
-- 当前面板语言：跟随引擎语言，未知时回落英文
local function CurrentLanguage()
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        return MCF_Language.current
    end
    if type(Language) == "function" then
        local ok, v = MCF_Invoke(Language)
        if ok and type(v) == "string" then return v end
    end
    return "English"
end
-- 读取世界遥测字段
local function MF(mod, key, default)
    if type(mod) ~= "table" then return default end
    local v = mod[key]
    if v == nil then return default end
    return v
end
-- 布尔值转当前语言的是/否
local function BoolText(T, v, yesKey, noKey)
    if v == true then return T[yesKey or "yes"] end
    return T[noKey or "no"]
end
-- 模块阶段名转当前语言
local function PhaseText(T, ph)
    if ph == "live" then return T.live end
    if ph == "warm" then return T.warm end
    if ph == "layout" then return T.layout end
    if ph == "idle" then return T.idle end
    if type(ph) == "string" and ph ~= "" then return ph end
    return T.unknown
end
-- 黑幕模式名转当前语言
local function MaskModeText(T, m)
    if m == "full" then return T.full end
    if m == "coarse" then return T.coarse end
    if m == "off" then return T.none end
    if type(m) == "string" and m ~= "" then return m end
    return T.unknown
end
-- 维度显示名
local function DimLabel(T, index)
    local value = math.floor(Num(index) or 0)
    local overworld = (Dim ~= nil and tonumber(Dim.OVERWORLD)) or 0
    if value == overworld then
        if T == Strings.zh then return "主世界" end
        if T == Strings.ru then return "Обычный мир" end
        return "overworld"
    end
    if Dim ~= nil and type(Dim.DefByIndex) == "function" then
        local def = Dim.DefByIndex(value)
        if type(def) == "table" then
            if def.key == "nether" then
                if T == Strings.zh then return "下界" end
                if T == Strings.ru then return "Нижний мир" end
                return "nether"
            end
            if def.key == "end" then
                if T == Strings.zh then return "末地" end
                if T == Strings.ru then return "Край" end
                return "the end"
            end
            if type(def.name) == "string" and def.name ~= "" then return def.name end
        end
    end
    return "dim" .. IntStr(value)
end
-- 模式显示名
local function ModeLabel(T)
    local mode = nil
    if type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local ok, value = MCF_Invoke(Grid.Mode.Current)
        if ok and type(value) == "string" then mode = value end
    end
    if mode == nil or mode == "" then return "-" end
    if T == Strings.zh then
        if mode == "hunger" then return "饥饿游戏" end
        if mode == "bedwars" then return "起床战争" end
        if mode == "survival" then return "生存对抗" end
    end
    return mode
end
-- 维度列表：主世界 + 已建表 + 已注册维度
local function DimList()
    local list, seen = {}, {}
    local function push(value)
        local dim = math.floor(Num(value) or 0)
        if dim < 0 then dim = 0 end
        if seen[dim] == nil then
            seen[dim] = true
            list[#list + 1] = dim
        end
    end
    push((Dim ~= nil and Dim.OVERWORLD) or 0)
    if Blocks ~= nil and type(Blocks.DimList) == "function" then
        local ok, dims = MCF_Invoke(Blocks.DimList)
        if ok and type(dims) == "table" then
            local i
            for i = 1, #dims do push(dims[i]) end
        end
    end
    if Dim ~= nil and type(Dim.Root) == "function" then
        local root = Dim.Root()
        if type(root) == "table" and type(root.order) == "table" and type(root.defs) == "table" then
            local i
            for i = 1, #root.order do
                local def = root.defs[root.order[i]]
                if type(def) == "table" then push(def.index) end
            end
        end
    end
    table.sort(list)
    return list
end
-- 统计核心框架方块数
local function CountWorldBlocks()
    local dims = DimList()
    local total, viewCount, allCount = 0, 0, 0
    local viewDim = (Blocks ~= nil and tonumber(Blocks.viewDim)) or nil
    if viewDim == nil and Dim ~= nil and type(Dim.LocalIndex) == "function" then
        local ok, v = MCF_Invoke(Dim.LocalIndex)
        if ok then viewDim = tonumber(v) end
    end
    viewDim = viewDim or 0
    if Blocks ~= nil then
        if type(Blocks.TotalOf) == "function" then
            local i
            for i = 1, #dims do
                local c = tonumber(Blocks.TotalOf(dims[i])) or 0
                total = total + c
                if dims[i] == viewDim then viewCount = c end
            end
            allCount = total
        end
        if type(Blocks.Total) == "function" then
            local c = tonumber(Blocks.Total()) or 0
            if viewCount == 0 then viewCount = c end
            if total <= 0 then total = c end
            if allCount <= 0 then allCount = c end
        end
    end
    return viewCount, allCount, viewDim, dims
end
-- 读取框架方块渲染状态
local function CoreRenderState()
    local S = { live = 0, cell = 0, batch = 0, handed = false, halfA = 0, halfB = 0, created = 0, deleted = 0 }
    if Blocks == nil or type(Blocks.Render) ~= "table" then return S end
    local R = Blocks.Render
    S.handed = R.handedOver == true
    if type(R.LiveCount) == "function" then
        local ok, v = MCF_Invoke(R.LiveCount)
        if ok then S.live = tonumber(v) or 0 end
    end
    if type(R.HalfCount) == "function" then
        local okA, a = MCF_Invoke(R.HalfCount, R.halfA)
        local okB, b = MCF_Invoke(R.HalfCount, R.halfB)
        if okA then S.halfA = tonumber(a) or 0 end
        if okB then S.halfB = tonumber(b) or 0 end
        if S.live == 0 then S.live = S.halfA + S.halfB end
    end
    S.cell = S.live
    S.created = tonumber(R.createdTotal) or 0
    S.deleted = tonumber(R.deletedTotal) or 0
    return S
end
-- 读取框架渲染段统计
local function CoreRenderLine(name)
    local r = Metrics.CoreRender(name)
    if r == nil then return nil end
    local dur, lat = r.dur, r.lat
    local rate = nil
    if dur.cur ~= nil and dur.cur > 0 and r.work ~= nil then rate = r.work / dur.cur end
    return { dur = dur, lat = lat, work = r.work, rate = rate }
end
-- 从模块扁平遥测读取渲染段统计
local function ModuleRenderLine(mod, prefix)
    if type(mod) ~= "table" then return nil end
    local function get(k) return Num(mod[prefix .. k]) end
    return {
        dur = { cur = get("_dur_cur"), min = get("_dur_min"), max = get("_dur_max"), avg = get("_dur_avg"), count = get("_dur_n") or 0, cap = get("_dur_cap") or 0 },
        lat = { cur = get("_lat_cur"), min = get("_lat_min"), max = get("_lat_max"), avg = get("_lat_avg"), count = get("_lat_n") or 0, cap = get("_lat_cap") or 0 },
        work = get("_work_cur") or 0,
        rate = get("_rate_cur"),
    }
end
-- 取模块缓存的全部池数量
local function ModulePools(mod)
    local solidPool = tonumber(MF(mod, "pool_solid", 0)) or 0
    local cavePool = tonumber(MF(mod, "pool_cave", 0)) or 0
    local caveBgPool = tonumber(MF(mod, "cave_bg_pool", 0)) or 0
    local nightPool = tonumber(MF(mod, "pool_night", 0)) or 0
    return solidPool, cavePool, caveBgPool, nightPool, solidPool + cavePool + caveBgPool + nightPool
end
-- 把回调统计格式化为 当前/平均 ms
local function CostPair(cur, avg, digits)
    if Num(cur) == nil and Num(avg) == nil then return "--" end
    return Fixed(cur, digits or 2) .. "/" .. Fixed(avg, digits or 2)
end
-- 组装完整面板：返回文本行与每行颜色档
local function BuildAll()
    local T = Strings.For(CurrentLanguage())
    if type(T) ~= "table" or type(T.title) ~= "string" then
        return { "MCF DEBUG PANEL: debug scripts not loaded, please restart the game" }, { "warn" }
    end
    local lines, colours = {}, {}
    local function push(text, colour)
        if type(text) ~= "string" or text == "" then return end
        lines[#lines + 1] = text
        colours[#lines + 1] = colour or "normal"
    end
    local function section(key)
        if Cfg.ShowSections == false then return end
        push(T[key], "section")
    end
    local GridGrid = Grid.Grid
    push(T.title, "accent")
    if GridGrid == nil or type(GridGrid.IsReady) ~= "function" or not GridGrid.IsReady() then
        push("  " .. T.waiting, "dim")
        return lines, colours
    end
    local core = CoreRenderState()
    if Metrics ~= nil and type(Metrics.PollModule) == "function" then Metrics.PollModule() end
    local mod, telAge = Metrics.ModuleTelemetry()
    if telAge and telAge > (Cfg.TelemetryTimeout or 1.5) then mod = nil end
    local moduleActive = core.handed and mod ~= nil
    local viewBlocks, allBlocks, viewDim, dims = CountWorldBlocks()
    local gridCols = tonumber(GridGrid.columns) or 0
    local gridRows = tonumber(GridGrid.rows) or 0
    local cellSize = tonumber(GridGrid.cellSize) or 0
    local frame = Metrics.lastFrame
    if frame == nil and type(MCF) == "table" then frame = MCF.lastFrame end
    local fps = nil
    local oi = Metrics.LoopInterval("onupdate")
    if oi.avg ~= nil and oi.avg > 0 then fps = 1000 / oi.avg end
    local rendererText = moduleActive and T.renderer_mod or T.renderer_fw
    if core.handed and mod == nil then rendererText = T.unknown end
    local statusParts = {
        T.dim .. ": " .. DimLabel(T, viewDim),
        T.mode .. ": " .. ModeLabel(T),
        T.renderer .. ": " .. rendererText,
        T.frame .. ": " .. IntStr(frame),
        T.fps .. Fixed(fps, 1),
    }
    if mod ~= nil then statusParts[#statusParts + 1] = T.phase .. ": " .. PhaseText(T, MF(mod, "phase", nil)) end
    push("  " .. Join(statusParts, "  "), "normal")
    section("sec_frame")
    push(string.format("  %-9s %s", T.col_loop, T.col_frame), "dim")
    local th = Cfg.Thresholds or {}
    local loopNames = { "update", "onupdate", "ondraw" }
    local rowKeys = { "row_update", "row_onupdate", "row_ondraw" }
    local i
    for i = 1, #loopNames do
        local name = loopNames[i]
        local st = Metrics.LoopInterval(name)
        local cst = Metrics.LoopCost(name)
        local hasData = st.count > 0 or st.cur ~= nil
        local vals
        if hasData then
            vals = string.format("%8s %8s %8s %8s  %5s/%s",
                Fixed(st.cur, 2), Fixed(st.min, 2), Fixed(st.max, 2), Fixed(st.avg, 2),
                IntStr(st.count), IntStr(st.cap))
        else
            vals = string.format("%8s %8s %8s %8s  %5s/%s", "--", "--", "--", "--", "0", IntStr(st.cap))
        end
        push(string.format("  %-9s %s", T[rowKeys[i]], vals), LevelColour(st.avg, th.FrameWarnMs, th.FrameBadMs))
        if Cfg.ShowCallbacks ~= false then
            local costText = string.format("  %-9s %s  (%s)", "", T.col_cost,
                CostPair(cst.cur, cst.avg, 2) .. " / " .. Fixed(cst.min, 2) .. " / " .. Fixed(cst.max, 2))
            push(costText, LevelColour(cst.avg, th.CallbackWarnMs, th.CallbackBadMs))
        end
    end
    section("sec_blocks")
    push(string.format("  %-14s %s", T.world_blocks .. ":", string.format(T.world_blocks_v, IntStr(viewBlocks), IntStr(allBlocks))), "normal")
    local loadedCount, batchCur, batchAll, segs = viewBlocks, nil, nil, nil
    if moduleActive then
        loadedCount = Num(MF(mod, "store_total", nil))
        batchCur = Num(MF(mod, "batch", nil))
        batchAll = Num(MF(mod, "batches", nil))
        segs = Num(MF(mod, "store_segments", nil))
    end
    push(string.format("  %-14s %s", T.loaded_blocks .. ":", string.format(T.loaded_v, IntStr(loadedCount), IntStr(batchCur), IntStr(batchAll), IntStr(segs))), "normal")
    local renderedCount, ctrlCount, cellCtrls, batchCtrls
    if moduleActive then
        renderedCount = Num(MF(mod, "rendered_cells", nil))
        ctrlCount = Num(MF(mod, "render_controls", nil))
        cellCtrls = Num(MF(mod, "cell_controls", nil))
        batchCtrls = Num(MF(mod, "solid_controls", nil))
    else
        renderedCount = core.live
        ctrlCount = core.live
        cellCtrls = core.cell
        batchCtrls = 0
    end
    push(string.format("  %-14s %s", T.rendered_blocks .. ":", string.format(T.rendered_v, IntStr(renderedCount), IntStr(ctrlCount), IntStr(cellCtrls), IntStr(batchCtrls))), "normal")
    local solidPool, cavePool, caveBgPool, nightPool, poolTotal = ModulePools(mod)
    push(string.format("  %-14s %s", T.cached_blocks .. ":", string.format(T.cached_v, IntStr(poolTotal), IntStr(solidPool), IntStr(cavePool), IntStr(caveBgPool), IntStr(nightPool))), "normal")
    local viewText = "--"
    if type(Blocks.Render) == "table" and type(Blocks.Render.viewRect) == "table" then
        local vr = Blocks.Render.viewRect
        viewText = IntStr(vr.colFrom) .. "," .. IntStr(vr.rowFrom) .. ".." .. IntStr(vr.colTo) .. "," .. IntStr(vr.rowTo)
    elseif moduleActive then
        viewText = IntStr(MF(mod, "view_c1", nil)) .. "," .. IntStr(MF(mod, "view_r1", nil)) .. ".." .. IntStr(MF(mod, "view_c2", nil)) .. "," .. IntStr(MF(mod, "view_r2", nil))
    end
    push(string.format("  %-14s %s   %s", T.grid .. ":", string.format(T.grid_v, IntStr(gridCols), IntStr(gridRows), IntStr(cellSize), viewText),
        T.progress .. ": " .. IntStr(MF(mod, "progress_pct", nil)) .. "%"), "dim")
    section("sec_render")
    local function PushRenderRow(labelKey, stats)
        if stats == nil then
            push(string.format("  %-9s %s", T[labelKey], T.na), "dim")
            return
        end
        local d, l = stats.dur or {}, stats.lat or {}
        local text = string.format(T.render_line,
            Fixed(d.cur, 4), Fixed(d.min, 4), Fixed(d.max, 4), Fixed(d.avg, 4),
            Fixed(stats.rate, 1), Fixed(l.cur, 3), Fixed(l.min, 3), Fixed(l.max, 3), Fixed(l.avg, 3),
            IntStr(stats.work))
        push("  " .. string.format("%-9s", T[labelKey]) .. " " .. text, LevelColour(d.avg and d.avg * 1000, th.RenderWarnMs, th.RenderBadMs))
    end
    local upStats, drawStats
    if moduleActive then
        upStats = ModuleRenderLine(mod, "upd")
        drawStats = ModuleRenderLine(mod, "draw")
    else
        upStats = CoreRenderLine("onupdate")
        drawStats = CoreRenderLine("ondraw")
    end
    PushRenderRow("render_update", upStats)
    PushRenderRow("render_ondraw", drawStats)
    if Cfg.ShowStageCosts ~= false then
        if moduleActive then
            local blockMs = mod.upd_dur_avg and mod.upd_dur_avg * 1000 -- 方块计时原单位为秒
            push("  " .. string.format(T.stages, Fixed(mod.light_ms, 2), Fixed(blockMs, 2), Fixed(mod.mask_ms, 2),
                Fixed(mod.animation_ms, 2), Fixed(mod.background_ms, 2), Fixed(mod.total_ms, 2)),
                LevelColour(mod.total_ms, th.RenderWarnMs, th.RenderBadMs))
            push("  " .. string.format(T.queue, Fixed(mod.total_peak, 2), IntStr(mod.bg_pending),
                IntStr(mod.bg_retry), IntStr(mod.bg_replans), IntStr(mod.mask_rebuilds), IntStr(mod.light_resets)), "dim")
        end
        local graphics = Grid.Graphics -- 本机画质状态
        if graphics and graphics.manual then
            local flags = graphics.effective or graphics.manual -- 当前应用的画质项
            push("  " .. string.format(T.quality, BoolText(T, graphics.auto), IntStr(graphics.applied),
                IntStr(graphics.selected), Fixed(graphics.fps, 1), BoolText(T, flags.caveBg),
                BoolText(T, flags.nightMask), IntStr(flags.barInterval)), "accent")
        end
    end
    if Cfg.ShowCacheDetail ~= false then
        section("sec_cache")
        local solidCap = Num(MF(mod, "pool_solid_cap", nil))
        local solidLine = string.format(T.cache_solid_v,
            IntStr(MF(mod, "pool_solid", nil)), IntStr(solidCap),
            IntStr(MF(mod, "solid_controls", nil)), IntStr(MF(mod, "solid_cells", nil)),
            IntStr(MF(mod, "cache_reuse_solid", nil)), IntStr(MF(mod, "cache_created_solid", nil)),
            IntStr(MF(mod, "cache_return_solid", nil)), IntStr(MF(mod, "cache_drop_solid", nil)))
        push(string.format("  %-14s %s", T.cache_solid .. ":", solidLine), "normal")
        local caveLine = string.format(T.cache_cave_v,
            IntStr(MF(mod, "pool_cave", nil)), IntStr(MF(mod, "cave_buckets", nil)),
            IntStr(MF(mod, "cave_controls", nil)), IntStr(MF(mod, "cave_spawned", nil)), IntStr(MF(mod, "cave_moved", nil)))
        push(string.format("  %-14s %s", T.cache_cave .. ":", caveLine), "normal")
        local caveBgLine = string.format(T.cache_cavebg_v,
            IntStr(MF(mod, "cave_bg_pool", nil)), IntStr(MF(mod, "cave_bg_live", nil)), IntStr(MF(mod, "cave_bg_max", nil)),
            IntStr(MF(mod, "cave_bg_spawned", nil)), IntStr(MF(mod, "cave_bg_moved", nil)), IntStr(MF(mod, "cave_bg_failed", nil)))
        push(string.format("  %-14s %s", T.cache_cavebg .. ":", caveBgLine), "normal")
        local nightLine = string.format(T.cache_night_v,
            IntStr(MF(mod, "pool_night", nil)), IntStr(MF(mod, "night_active", nil)), MaskModeText(T, MF(mod, "mask_mode", nil)))
        push(string.format("  %-14s %s", T.cache_night .. ":", nightLine), "normal")
        local defsLine = string.format(T.cache_defs_v,
            IntStr(MF(mod, "def_count", nil)), IntStr(MF(mod, "sprite_map", nil)),
            IntStr(MF(mod, "atlas_count", nil)), IntStr(MF(mod, "colour_cache", nil)), IntStr(MF(mod, "failed_sprites", nil)))
        push(string.format("  %-14s %s", T.cache_defs .. ":", defsLine), "normal")
        local staleCore = 0
        if type(Blocks.Render) == "table" and type(Blocks.Render.stale) == "table" then
            local k
            for k in pairs(Blocks.Render.stale) do if k ~= nil then staleCore = staleCore + 1 end end
        end
        local miscLine = string.format(T.cache_misc_v,
            IntStr(staleCore), IntStr(MF(mod, "side_cache", nil)), IntStr(MF(mod, "tie_cache", nil)),
            IntStr(MF(mod, "module_stale", nil)), IntStr(core.live), IntStr(poolTotal))
        push(string.format("  %-14s %s", T.cache_misc .. ":", miscLine), "dim")
    end
    if Cfg.ShowPipeline ~= false then
        section("sec_pipeline")
        local onDrawCalls, onDrawBroken, split = 0, false, false
        if type(Blocks.Render) == "table" then
            onDrawCalls = tonumber(Blocks.Render.onDrawCalls) or 0
            onDrawBroken = Blocks.Render.onDrawBroken == true
            if type(Blocks.Render.SplitActive) == "function" then
                local ok, v = MCF_Invoke(Blocks.Render.SplitActive)
                split = ok and v == true
            end
        end
        push("  " .. string.format("  %-14s %s", T.pipe_ondraw .. ":",
            string.format(T.pipe_ondraw_v, IntStr(onDrawCalls), BoolText(T, not onDrawBroken), BoolText(T, onDrawBroken), BoolText(T, split))), "dim")
        local scanLeft, cullLeft, retry, dirty
        if moduleActive then
            scanLeft = MF(mod, "scan_left", nil)
            cullLeft = MF(mod, "cull_left", nil)
            retry = MF(mod, "retry_in", nil)
            dirty = BoolText(T, MF(mod, "scan_dirty", false))
        elseif type(Blocks.Render) == "table" then
            local R = Blocks.Render
            scanLeft = nil -- 框架兜底路径没有剩余扫描格计数
            cullLeft = MF(R.halfA, "scanCursor", nil)
            retry = R.settle
            dirty = BoolText(T, R.scanDirty)
        end
        push("  " .. string.format("  %-14s %s", T.pipe_scan .. ":",
            string.format(T.pipe_scan_v, IntStr(scanLeft), IntStr(cullLeft), IntStr(retry), tostring(dirty or T.na))), "dim")
        local solidActive = MF(mod, "solid_active", nil)
        push("  " .. string.format("  %-14s %s", T.pipe_batch .. ":",
            string.format(T.pipe_batch_v, BoolText(T, MF(mod, "batch_active", nil)), BoolText(T, solidActive),
                IntStr(MF(mod, "lod_level", nil)), IntStr(MF(mod, "lod_stride", nil)), BoolText(T, MF(mod, "block_lod_on", false)))), "dim")
        push("  " .. string.format("  %-14s %s", T.pipe_night .. ":",
            string.format(T.pipe_night_v, MaskModeText(T, MF(mod, "mask_mode", nil)), IntStr(MF(mod, "night_active", nil)),
                BoolText(T, MF(mod, "cave_batch_active", false)), BoolText(T, MF(mod, "light_on", nil)))), "dim")
        local cUp = Metrics.LoopCost("update")
        local cOi = Metrics.LoopCost("onupdate")
        local cOd = Metrics.LoopCost("ondraw")
        push("  " .. string.format("  %-14s %s", T.pipe_cb .. ":",
            string.format(T.pipe_cb_v, CostPair(cUp.cur, cUp.avg, 2), CostPair(cOi.cur, cOi.avg, 2), CostPair(cOd.cur, cOd.avg, 2))), "dim")
        if mod ~= nil then
            push("  " .. string.format("  %-14s %s", T.pipe_modcb_label .. ":",
                string.format(T.pipe_modcb,
                    CostPair(MF(mod, "cb_update_cur", nil), MF(mod, "cb_update_avg", nil), 2),
                    CostPair(MF(mod, "cb_onupdate_cur", nil), MF(mod, "cb_onupdate_avg", nil), 2),
                    CostPair(MF(mod, "cb_ondraw_cur", nil), MF(mod, "cb_ondraw_avg", nil), 2))), "dim")
        end
        local telState = mod ~= nil and T.active or (core.handed and T.not_ready or T.inactive)
        local storeRev = moduleActive and MF(mod, "store_rev", nil) or nil
        push("  " .. string.format("  %-14s %s", T.pipe_tel .. ":",
            string.format(T.pipe_tel_v, Fixed(telAge, 2), telState, IntStr(storeRev))), "dim")
    end
    if Cfg.ShowFooter ~= false then
        local ui = Metrics.LoopInterval("update")
        local oo = Metrics.LoopInterval("onupdate")
        local od = Metrics.LoopInterval("ondraw")
        push("  " .. string.format(T.footer, IntStr(ui.count), IntStr(oo.count), IntStr(od.count)), "dim")
    end
    return lines, colours
end
-- 控件名：<ControlName>_l<i>
local function LineName(index)
    return (Cfg.ControlName or "mcf_grid_hud") .. "_l" .. tostring(index)
end
-- 面板最大行数
local function MaxLines()
    local n = math.floor(tonumber(Cfg.MaxLines) or 0)
    if n < 4 then n = 42 end
    return n
end
-- 面板行高
local function LineHeight()
    local h = tonumber(Cfg.LineHeight) or 0
    if h < 6 then h = 13 end
    return h
end
-- 面板背景控件名
local function BackdropName()
    return (Cfg.ControlName or "mcf_grid_hud") .. "_bg"
end
-- 文字控件挂在背板控件下（与 hotkeys 面板一致：子控件必然画在父背板精灵之上）
local function TextParent()
    if type(AddSpriteControl) == "function" then return BackdropName() end
    return ""
end
-- 面板背景最小宽度（像素）
local function PanelWidth()
    local w = tonumber(Cfg.PanelWidth) or 720
    if w < 320 then w = 720 end
    return w
end
-- 面板背景固定尺寸（与 hotkeys 面板同一层级写法：只创建一次，不移动 / 不改尺寸）
local function BackdropSize()
    local pad = tonumber(Cfg.BackdropPad) or 6
    return PanelWidth(), MaxLines() * LineHeight() + pad * 2
end
-- 建读数控件（仅 Ctrl+F 面板打开时执行；未打开一律停止采样）
function H.Load()
    if Cfg.Enabled == false then return end
    if type(Grid.config) ~= "table" or Grid.config.HudShow ~= true then
        H.Unload()
        return
    end
    if type(AddTextControl) ~= "function" then return end
    H.Unload()
    if Metrics ~= nil and type(Metrics.SetActive) == "function" then Metrics.SetActive(true) end
    local x = tonumber(Cfg.X) or 8
    local y = tonumber(Cfg.Y) or 8
    local step = LineHeight()
    local pad = tonumber(Cfg.BackdropPad) or 6
    local Util = Grid.Utils
    local function create()
        if type(AddSpriteControl) == "function" then
            local bgW, bgH = BackdropSize()
            local bgPos = { x = x - pad, y = y - pad, z = 0 }
            local bgSize = { x = bgW, y = bgH, z = 0 }
            MCF_Invoke(AddSpriteControl, "", BackdropName(), "MCF_GRID_TEX", ANCHOR_TOP_LEFT or 0, bgSize, bgPos, false)
            if type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", BackdropName(), GetColour("backdrop"))
            end
        end
        local parent = TextParent()
        local i
        for i = 1, MaxLines() do
-- 子控件坐标相对背板左上角（背板在 x-pad, y-pad）
            local pos = { x = pad, y = pad + (i - 1) * step, z = 1 }
            MCF_Invoke(AddTextControl, parent, LineName(i), "", ANCHOR_TOP_LEFT or 0, pos, false, Cfg.Style or "Readout")
        end
    end
    if Util ~= nil and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(H.FRAME_SCREEN, create)
    else
        create()
    end
    H.LastLines = nil
    H.LastColours = nil
    H.LastText = nil
    H.LastLineCount = 0
    H.lastRefresh = nil
end
-- 删读数控件并停止采样
function H.Unload()
    if type(DeleteControl) == "function" then
        local Util = Grid.Utils
        local function remove()
            local i
            local parent = TextParent()
            for i = 1, MaxLines() do MCF_Invoke(DeleteControl, parent, LineName(i)) end
            MCF_Invoke(DeleteControl, "", BackdropName())
        end
        if Util ~= nil and type(Util.WithControlFrame) == "function" then
            Util.WithControlFrame(H.FRAME_SCREEN, remove)
        else
            remove()
        end
    end
    if Metrics ~= nil and type(Metrics.SetActive) == "function" then Metrics.SetActive(false) end
    H.LastLines = nil
    H.LastColours = nil
    H.LastText = nil
    H.LastLineCount = 0
    H.lastRefresh = nil
end
-- 面板底部屏幕像素，供热键按钮贴靠
function H.BottomY()
    local count = H.LastLineCount
    if count < 1 then count = math.min(MaxLines(), 36) end
    return (tonumber(Cfg.Y) or 8) + count * LineHeight()
end
-- 兼容旧接口：返回纯文本行
function H.BuildLines()
    local lines = BuildAll()
    return lines
end
-- 兼容旧接口：拼成单行文本
function H.BuildText()
    return table.concat(H.BuildLines(), "  ")
end
-- 刷新面板：按刷新间隔节流，只下发改变的文本与颜色
function H.Update(force)
    if Cfg.Enabled == false then return end
-- 未用 Ctrl+F 打开（或采样开关为 false）时不刷新、不拉取模块遥测、不采样
    if type(Grid.config) == "table" and Grid.config.HudShow ~= true then return end
    if Metrics.active ~= true then return end
    if type(SetControlText) ~= "function" then return end
    local now = Metrics.Now and Metrics.Now() or nil
    local hz = tonumber(Cfg.RefreshHz) or 4
    if hz < 1 then hz = 4 end
    if force ~= true and now ~= nil and H.lastRefresh ~= nil and (now - H.lastRefresh) < (1 / hz) then return end
    H.lastRefresh = now
    local lines, colours = BuildAll()
    local maxN = MaxLines()
    if #lines > maxN then
        local trimmed = {}
        local i
        for i = 1, maxN - 1 do trimmed[i] = lines[i] end
        trimmed[maxN] = "..."
        lines = trimmed
    end
    local prevLines = H.LastLines
    local prevCols = H.LastColours
    local count = #lines
    local prevCount = H.LastLineCount or 0 -- 上次显示的行数
    if prevCount > count then count = prevCount end
    local changedText, changedColour = {}, {}
    local i
    for i = 1, count do
        local text = lines[i] or ""
        if prevLines == nil or prevLines[i] ~= text then changedText[#changedText + 1] = i end
        local col = colours[i] or "normal"
        if prevCols == nil or prevCols[i] ~= col then changedColour[#changedColour + 1] = i end
    end
    H.LastLines = lines
    H.LastColours = colours
    H.LastLineCount = #lines
    local texts = lines
    local colourObjs = {}
    local hasColour = type(SetControlColour) == "function"
    local function apply()
        local parent = TextParent()
        local k, idx
        for k = 1, #changedText do
            idx = changedText[k]
            MCF_Invoke(SetControlText, parent, LineName(idx), texts[idx] or "")
        end
        if hasColour then
            for k = 1, #changedColour do
                idx = changedColour[k]
                local key = colours[idx] or "normal"
                local obj = colourObjs[key]
                if obj == nil then obj = GetColour(key); colourObjs[key] = obj end
                MCF_Invoke(SetControlColour, parent, LineName(idx), obj)
            end
        end
    end
    if #changedText == 0 and #changedColour == 0 then return end
    local Util = Grid.Utils
    if Util ~= nil and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(H.FRAME_SCREEN, apply)
    else
        apply()
    end
    H.LastText = table.concat(texts, "\n")
end
return H