-- scripts/load/01_layout.lua —— 加载界面骨架（静态部分）
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["01_layout"] = (tonumber(MCF_LOAD_TRACE["01_layout"]) or 0) + 1
-- 分工：
-- · 本文件只建**不随投票变化**的控件：面板九宫格、标题、种子行、进度条、
-- 阶段行、状态行、三条详情行；
-- · 投票卡片 / 选项卡 / 翻页按钮全部由 scripts/load/05_vote_ui.lua 建；
-- · 本文件不再持有任何"投票选项"常量 —— 选项真源是 config/mode.lua。
local __MCF_SCOPE = MCFModules.loading_ui -- 本机模块上下文
Grid = Grid or {}
Grid.Load = Grid.Load or {}
local LoadUI = Grid.Load
local Config = Grid.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Panel = __MCF_SCOPE.Panel
local FRAME_SCREEN = 0
-- ★ 本文件专用的安全日志：文件通道 + 引擎原始 LogToFile + 引擎原始 Log。
-- 行首固定 [MCF.Load] ASCII 标记，下一次实机可以直接在 log.txt 里搜。
function LoadUI.Log(text)
    text = "[MCF.Load] " .. tostring(text)
    if type(Util) == "table" and type(Util.LogFile) == "function" then
        pcall(Util.LogFile, text)
    end
    if type(LogToFile) == "function" then pcall(LogToFile, text) end
    if type(Log) == "function" then pcall(Log, text) end
    return text
end
-- ★ 控制帧包装的安全版：Util 缺失时退化成直接执行并接住错误，
-- 不让一次 nil 索引把整块加载界面带崩。
local function WithFrame(frame, fn)
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        return Util.WithControlFrame(frame, fn)
    end
    if type(fn) ~= "function" then return nil end
    local ok, err = MCF_Invoke(fn)
    return ok, err
end
-- 界面状态
LoadUI.shown = false
LoadUI.hidden = false
LoadUI.frameCounter = 0
LoadUI.shownFrames = 0
LoadUI.shownAtFrame = nil  -- 界面挂出时的物理帧号（超时计时起点）
LoadUI.doneFrames = nil
LoadUI.doneAtFrame = nil  -- 进度走满时的物理帧号（自动关闭计时起点）
LoadUI.lastProgress = 0
LoadUI.lastBarWidth = -1
LoadUI.lastStatus = nil
-- 进度权重（四段：扫描 / 铺方块 / 撒矿 / 画方块）
LoadUI.PHASE_SCAN_END = 0.08
LoadUI.PHASE_FILL_END = 0.55
LoadUI.PHASE_ORE_END = 0.75
LoadUI.PHASE_RENDER_END = 0.995
LoadUI.PHASE_TOTAL = 4
-- 新开局流程里夹在扫描和铺方块之间的两段（缓存原版地面 / 两段投票）
LoadUI.CAPTURE_END = 0.14
LoadUI.VOTE_END = 0.16
-- 控件名（全部登记在图里，删的时候一批清）
LoadUI.NAME_ROOT = "mcf_load_root"
LoadUI.NAME_BG = "mcf_load_bg"
LoadUI.NAME_TITLE = "mcf_load_title"
LoadUI.NAME_SUB = "mcf_load_sub"
LoadUI.NAME_BAR_BG = "mcf_load_bar_bg"
LoadUI.NAME_BAR_FG = "mcf_load_bar_fg"
LoadUI.NAME_STATUS = "mcf_load_status"
LoadUI.NAME_DETAIL1 = "mcf_load_detail1"
LoadUI.NAME_DETAIL2 = "mcf_load_detail2"
LoadUI.NAME_DETAIL3 = "mcf_load_detail3"
LoadUI.NAME_HIDE = "mcf_load_hide"
LoadUI.ALL_NAMES = {
    LoadUI.NAME_BG,
    LoadUI.NAME_TITLE, LoadUI.NAME_SUB, LoadUI.NAME_BAR_BG, LoadUI.NAME_BAR_FG,
    LoadUI.NAME_STATUS, LoadUI.NAME_DETAIL1, LoadUI.NAME_DETAIL2, LoadUI.NAME_DETAIL3, LoadUI.NAME_HIDE,
}
-- 内置兜底文本
-- 引擎语言识别出来是中文、但语言文件万一没读进来（dofile 时序 / 文件缺失）时，
-- 这里自带一份同样内容的文案，GetOr 拿不到就按当前语言取。
__MCF_SCOPE.FALLBACK = {
    Chinese = {
        load_title = "Minecraft Framework — 正在生成世界",
        load_sub_pending = "两段投票：先选玩法，再选细节",
        load_sub_vote = "第 %d 段投票 · 还剩 %d 秒 · 已投 %d/%d",
        load_sub_seed = "全局种子: %d   地形种子: %d   矿物种子: %d",
        phase_vote = "玩法投票",
        phase_detail_vote = "细节投票",
        phase_scan = "遍历地形",
        phase_capture = "缓存地面",
        phase_fill = "创建地形",
        phase_ore = "创建矿物",
        phase_render = "绘制方块",
        phase_done = "生成完成",
        phase_biome = "注入群系",
        phase_grass = "等待群系草皮表",
        phase_fillready = "准备铺方块",
        phase_probe = "探测群系模组",
        load_phase = "阶段 %d/%d  %s",
        load_waiting = "等待世界就绪...",
        load_preparing = "准备中...",
        load_hide = "隐藏",
        load_status_scan = "%d%%   正在遍历地形   方块: %d",
        load_status_capture = "%d%%   缓存原版地面 %d%%   方块: %d",
        load_status_fill = "%d%%   创建地形 %d/%d 列   方块: %d",
        load_status_ore = "%d%%   创建矿物 %d/%d   方块: %d",
        load_status_render = "%d%%   绘制方块 %d/%d   方块: %d",
        load_status_done = "%d%%   生成完成   方块: %d",
        load_status_biome = "%d%%   群系注入: 已注册 %d 种   %s   方块: %d",
        load_detail_terrain = "地形: %d 块   %d 边   %d 顶点   %d 格",
        load_detail_fill = "填铺: %d/%d 列   草 %d  土 %d  石 %d  深板岩 %d  基岩 %d",
        load_detail_ore = "矿物: %d/%d   矿脉 %d   矿块 %d   最深 %d",
        load_detail_biome = "群系模组还没交出草皮表，地表铺设暂停中",
        load_detail_biome_ok = "群系: %d 种",
        load_detail_biome_none = "没装群系模组，地表按土铺",
        load_detail_biome_count = "语言 %s   群系 %d 种   方块 %d   帧 %d",
        load_vote_choice_none = "未投",
        load_vote_no_right = "本机是观战 / 还没分到队伍，不能投票",
        load_vote_key_hint = "（点卡片投票，或按数字键）",
        vote_count = "%d 票",
        vote_prev = "上一页",
        vote_next = "下一页",
        mode_toast = "【玩法】本局 %s",
        detail_toast = "本局设置: %s",
        protect_hud_title = "发育保护  %02d:%02d",
        protect_hud_hint = "保护期内不会受到敌方伤害",
        protect_toast_on = "【发育保护】本局保护 %s",
        protect_toast_off = "【发育保护】本局不保护",
        respawn_toast = "【复活时间】本局 %s",
        respawn_toast_default = "【复活时间】使用默认值",
        deathdrop_toast = "【死亡掉落】本局 %s",
    },
    English = {
        load_title = "Minecraft Framework — generating world",
        load_sub_pending = "two votes: pick a mode, then the details",
        load_sub_vote = "vote %d of 2 · %ds left · %d/%d voted",
        load_sub_seed = "seed: %d   terrain: %d   ore: %d",
        phase_vote = "mode vote",
        phase_detail_vote = "detail vote",
        phase_scan = "scanning terrain",
        phase_capture = "caching ground",
        phase_fill = "creating terrain",
        phase_ore = "creating ores",
        phase_render = "drawing blocks",
        phase_done = "finished",
        phase_biome = "injecting biomes",
        phase_grass = "waiting for grass table",
        phase_fillready = "ready to fill",
        phase_probe = "probing biome module",
        load_phase = "phase %d/%d  %s",
        load_waiting = "waiting for world...",
        load_preparing = "preparing...",
        load_hide = "Hide",
        load_status_scan = "%d%%   scanning terrain   blocks: %d",
        load_status_capture = "%d%%   caching ground %d%%   blocks: %d",
        load_status_fill = "%d%%   terrain %d/%d columns   blocks: %d",
        load_status_ore = "%d%%   ores %d/%d   blocks: %d",
        load_status_render = "%d%%   drawing blocks %d/%d   blocks: %d",
        load_status_done = "%d%%   done   blocks: %d",
        load_status_biome = "%d%%   biomes: %d registered   %s   blocks: %d",
        load_detail_terrain = "terrain: %d blocks   %d edges   %d vertices   %d cells",
        load_detail_fill = "fill: %d/%d columns   grass %d  dirt %d  stone %d  deepslate %d  bedrock %d",
        load_detail_ore = "ores: %d/%d   veins %d   blocks %d   deepest %d",
        load_detail_biome = "biome module has not sent its grass table yet; fill paused",
        load_detail_biome_ok = "biomes: %d",
        load_detail_biome_none = "no biome module installed; filling with dirt",
        load_detail_biome_count = "lang %s   biomes %d   blocks %d   frame %d",
        load_vote_choice_none = "none",
        load_vote_no_right = "spectating / no team: cannot vote",
        load_vote_key_hint = "(click a card, or press the number keys)",
        vote_count = "%d votes",
        vote_prev = "previous",
        vote_next = "next",
        mode_toast = "Mode: %s this round",
        detail_toast = "settings: %s",
        protect_hud_title = "Protection  %02d:%02d",
        protect_hud_hint = "no damage from enemies during protection",
        protect_toast_on = "Protection: %s this round",
        protect_toast_off = "Protection: off this round",
        respawn_toast = "Respawn: %s this round",
        respawn_toast_default = "Respawn: default time",
        deathdrop_toast = "Death drop: %s this round",
    },
}
function __MCF_SCOPE.FallbackTable()
    local lang = "English"
    if MCF_Language ~= nil and type(MCF_Language.current) == "string" then
        lang = MCF_Language.current
    end
    return __MCF_SCOPE.FALLBACK[lang] or __MCF_SCOPE.FALLBACK.English
end
-- 多语言取词：先查语言文件，再查内置表，最后用调用方给的默认值
function __MCF_SCOPE.Text(key, default)
    if MCF_Language ~= nil and MCF_Language.GetOr ~= nil then
        local text = MCF_Language.GetOr(key, nil)
        if type(text) == "string" then return text end
    end
    local fallback = __MCF_SCOPE.FallbackTable()
    local text = fallback[key]
    if type(text) == "string" then return text end
    return default
end
-- 动态标题：加载时显示"正在生成方块"，投票时显示"正在进行<模式>模式投票"。
-- ★ 不走 tips.lua 的 load_title：那份文案是 UTF-16LE 的宽字符串，改起来容易
-- 把编码弄坏；这里按当前语言直接给中文 / 英文两句。
function LoadUI.TitleText()
    local lang = "Chinese"
    if MCF_Language ~= nil and type(MCF_Language.current) == "string" then
        lang = MCF_Language.current
    end
    local zh = (lang == "Chinese")
-- ★ 用户反馈：投票界面标题没有俄文（旧实现只分"中文 / 其它"，
--   俄文被当成英文显示）。改成走语言表三语取词，取不到再退回内置中文 / 英文。
    local function T(key, zhText, enText)
        if MCF_Language ~= nil and type(MCF_Language.GetOr) == "function" then
            local ok, text = MCF_Invoke(MCF_Language.GetOr, key, nil)
            if ok and type(text) == "string" and text ~= "" then return text end
        end
        return zh and zhText or enText
    end
    local Vote = _G.Vote
    if Vote ~= nil and type(Vote.IsActive) == "function" and Vote.IsActive() then
        return T("load_title_vote_mode",
            "我的世界模组 - 正在进行玩法模式投票",
            "Minecraft Mod - mode vote in progress")
    end
    local DV = Grid ~= nil and Grid.DetailVote or nil
    if DV ~= nil and type(DV.IsActive) == "function" and DV.IsActive() then
        local name = nil
        if Vote ~= nil and type(Vote.Result) == "function" then
            local mode = Vote.Result()
            if mode ~= nil and type(Vote.OptionText) == "function" then
                local ok, text = MCF_Invoke(Vote.OptionText, mode)
                if ok and type(text) == "string" then name = text end
            end
        end
        if name ~= nil and name ~= "" then
            local fmt = T("load_title_vote_detail", "我的世界模组 - 正在进行%s模式投票",
                "Minecraft Mod - %s mode vote")
            local okFmt, line = pcall(string.format, fmt, name)
            if okFmt and type(line) == "string" then return line end
            return fmt
        end
        return T("load_title_vote_detail_generic",
            "我的世界模组 - 正在进行细节投票",
            "Minecraft Mod - detail vote in progress")
    end
    return T("load_title_generating", "我的世界模组 - 正在生成方块",
        "Minecraft Mod - generating blocks")
end
-- 安全格式化：格式串里 %d 和参数对不上时退回纯文本，不崩
function __MCF_SCOPE.Format(fmt, ...)
    local count = select("#", ...)
    local args = {}
    for index = 1, count do
        local value = select(index, ...)
        if value == nil then value = "-" end
        args[index] = value
    end
    local ok, text = pcall(string.format, fmt, unpack(args, 1, count))
    if ok then return text end
    return table.concat(args, " ")
end
-- 布局取值（配置删了也不会崩）
function __MCF_SCOPE.Layout()
    local cfg = LoadUIConfig or {}
    local panel = cfg.panel or {}
    local width = tonumber(panel.width) or 1120
    local height = tonumber(panel.height) or 640
    return cfg, panel, width, height
end
-- 屏幕原点：加载期布局脚本还没求值过，所有控件都用"原点 + 面板内偏移"的
-- 绝对坐标建出来（见 04_panel.PlaceCentered 的注释）。
function __MCF_SCOPE.Origin()
    if Panel ~= nil and type(Panel.ScreenOrigin) == "function" then
        return Panel.ScreenOrigin()
    end
    return 0, 0
end
-- 建控件并记日志：失败时能一眼看出是哪个没建出来
function __MCF_SCOPE.CreateSafe(fn, ...)
    local ok, err = MCF_Invoke(fn, ...)
    if not ok then
        Util.LogBoth("loading screen control creation failed", L"[MCF] 加载界面控件创建失败: ", tostring(err))
    end
    return ok
end
-- 删掉所有加载界面控件
-- 顺序：先删文本/条类控件，再删九宫格（面板底），最后让投票界面收自己的卡片。
function LoadUI.DeleteControls()
    if type(DeleteControl) == "function" then
        WithFrame(FRAME_SCREEN, function()
            for i = 1, #LoadUI.ALL_NAMES do
                MCF_Invoke(DeleteControl, "", LoadUI.ALL_NAMES[i])
            end
            MCF_Invoke(DeleteControl, "", LoadUI.NAME_ROOT)
        end)
    end
    if Panel ~= nil then Panel.DestroyPrefix(LoadUI.NAME_ROOT) end
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.Hide) == "function" then
        MCF_Invoke(Grid.VoteUI.Hide)
    end
    LoadUI.shown = false
    LoadUI.lastStatus = nil
    LoadUI.lastBarWidth = -1
end
-- ★ 自愈入口：每帧被 03_progress 的 LoadUI.Update 调用。加载界面该显示却没显示时
-- 再试一次 Show()（拆分重构后出现过 Show 静默提前返回、界面一直不出的情况）。
function LoadUI.EnsureShown()
    if LoadUI.shown then return end
    -- 用户主动收起 / 超时自动隐藏过：不要自愈把它弹回来
    if LoadUI.userHidden or LoadUI.timeoutHidden then return end
    if Grid == nil or type(Grid.config) ~= "table" then return end
    if Grid.config.LoadScreen == false then return end
    if Grid.Api ~= nil and Grid.Api.terrainFromData == true then return end
    LoadUI.Log("EnsureShown: shown=false -> re-running Show")
    LoadUI.Show()
end
-- 顶部副标题：投票阶段显示轮次与倒计时，投票完成后显示三个种子
function LoadUI.SubLines(frame)
    local Vote = _G.Vote
    local DV = Grid.DetailVote
    if Vote ~= nil and type(Vote.IsActive) == "function" and Vote.IsActive() then
        local voted = (type(Vote.VotedCount) == "function") and Vote.VotedCount() or 0
        local eligible = (type(Vote.EligibleCount) == "function") and Vote.EligibleCount() or 0
        local left = (type(Vote.Countdown) == "function") and Vote.Countdown(frame) or 0
        return __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_sub_vote", ""), 1, left, voted, eligible)
    end
    if DV ~= nil and type(DV.IsActive) == "function" and DV.IsActive() then
        local voted = (type(DV.VotedClients) == "function") and DV.VotedClients() or 0
        local eligible = (type(DV.EligibleCount) == "function") and DV.EligibleCount() or 0
        local left = (type(DV.Countdown) == "function") and DV.Countdown(frame) or 0
        return __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_sub_vote", ""), 2, left, voted, eligible)
    end
    local info = nil
    if Vote ~= nil and type(Vote.SeedInfo) == "function" then
        local ok, value = MCF_Invoke(Vote.SeedInfo)
        if ok and type(value) == "table" then info = value end
    end
    if info == nil then
        return __MCF_SCOPE.Text("load_sub_pending", "两段投票：先选玩法，再选细节")
    end
    return __MCF_SCOPE.Format(__MCF_SCOPE.Text("load_sub_seed", ""),
        math.floor(tonumber(info.global) or 0),
        math.floor(tonumber(info.terrain) or 0),
        math.floor(tonumber(info.ore) or 0))
end
-- 建加载界面骨架
-- 坐标系：所有控件都按"面板内偏移"摆，再由 Panel.PlaceCentered 换成
-- 布局脚本（(ScreenW-panelW)/2 + x）。引擎没有跨控件的父子坐标系，
-- 所以每片都得自己挂一份脚本，换分辨率才不会漂。
function LoadUI.Show()
    LoadUI.Log("Show enter cfg=" .. type(Config)
        .. " LoadScreen=" .. tostring(type(Config) == "table" and Config.LoadScreen)
        .. " hidden=" .. tostring(LoadUI.hidden) .. " shown=" .. tostring(LoadUI.shown)
        .. " panel=" .. type(Panel) .. " addText=" .. type(AddTextControl)
        .. " addSprite=" .. type(AddSpriteControl) .. " addBtn=" .. type(AddTextButtonControl))
    if type(Config) ~= "table" then Config = Grid ~= nil and Grid.config or nil end
    -- 只有显式 false 才跳过：nil / 缺字段一律当成"开着"。
    if type(Config) == "table" and Config.LoadScreen == false then
        LoadUI.Log("Show: LoadScreen=false -> skip")
        return
    end
    if type(Config) ~= "table" then
        LoadUI.Log("Show: Grid.config missing -> continue with defaults")
    elseif Config.LoadScreen == nil then
        LoadUI.Log("Show: LoadScreen=nil -> treat as enabled")
    end
    -- 自愈：上一次 Hide 留下的 hidden 不该永久挡住界面
    if LoadUI.hidden then
        LoadUI.Log("Show: hidden was true -> self-heal to false")
        LoadUI.hidden = false
    end
    -- 文本控件 API 缺失时退化成文本按钮（签名相同），而不是整块界面都不建
    if type(AddTextControl) ~= "function" then
        if type(AddTextButtonControl) == "function" then
            LoadUI.Log("Show: AddTextControl missing -> use AddTextButtonControl")
            AddTextControl = AddTextButtonControl
        else
            LoadUI.Log("Show: no text control API -> abort")
            return
        end
    end
    if Panel ~= nil and type(Panel.MeasureScreen) == "function" then
        Panel.MeasureScreen(false)
    end
-- 真实屏幕尺寸还没量完：本帧不建任何控件，避免用兜底 1600x900 先闪出一帧过大偏位的面板
    if type(MCF_ScreenMeasured) == "function" and MCF_ScreenMeasured() ~= true then
        LoadUI.shown = false
        return
    end
    LoadUI.DeleteControls()
    local cfg, panelCfg, width, height = __MCF_SCOPE.Layout()
    -- 自适应缩放：面板按实测屏幕等比缩小后居中，所有子控件坐标同步换算
    local k = (Panel ~= nil and type(Panel.FitScale) == "function") and Panel.FitScale() or 1
    local function S(v) return (tonumber(v) or 0) * k end
    local dw, dh = S(width), S(height)
    if Panel ~= nil and type(Panel.DisplaySize) == "function" then
        dw, dh = Panel.DisplaySize()
    end
    local title = cfg.title or {}
    local sub = cfg.sub or {}
    local bar = cfg.bar or {}
    local status = cfg.status or {}
    local d1 = cfg.detail1 or {}
    local d2 = cfg.detail2 or {}
    local d3 = cfg.detail3 or {}
    local anchor = ANCHOR_TOP_LEFT or 0
    local ox, oy = __MCF_SCOPE.Origin()
    -- 面板九宫格：整块居中
    if Panel ~= nil and type(AddSpriteControl) == "function" then
        WithFrame(FRAME_SCREEN, function()
            -- ★ 全屏泥土底：盖住游戏原本的画面（用户要的是"界面后面的背景"，
            -- 不是面板内部的填充）。1920x1080 足够覆盖常见分辨率，多出的部分在屏幕外。
            MCF_Invoke(AddSpriteControl, "", LoadUI.NAME_BG, "MCFV_DIRT_BG", anchor,
                { x = 1920, y = 1080, z = -100 },
                { x = 0, y = 0, z = -100 }, false)
            local handle = Panel.Build(LoadUI.NAME_ROOT, panelCfg.part or "panel",
                0, 0, dw, dh, 0, nil)
            if handle ~= nil then Panel.PlaceCenteredHandle(handle) end
            -- 透明根控件：文字 / 按钮挂在它下面，保证画在九宫格底图之上。
            -- Forts 的父子控件是唯一稳定的“文字压在图之上”手段（同 hotkeys 面板）。
            MCF_Invoke(AddSpriteControl, "", LoadUI.NAME_ROOT, "MCFP_EMPTY", anchor,
                { x = dw, y = dh, z = 0 },
                { x = ox, y = oy, z = 0 }, false)
        end)
    end
    -- 内部控件：建的时候已经带上屏幕原点，这里只在引擎支持绝对定位时再钉一次
    -- （某些引擎版本 AddTextControl 的 pos 会被锚点覆盖，补一次更稳）。
    local function Place(name, x, y, z)
        if type(SetControlRelativePos) == "function" then
            MCF_Invoke(SetControlRelativePos, LoadUI.NAME_ROOT, name,
                { x = x, y = y, z = z or 0 })
        end
    end
    WithFrame(FRAME_SCREEN, function()
        local tx, ty = S(title.x or 28), S(title.y or 16)
        __MCF_SCOPE.CreateSafe(AddTextControl, LoadUI.NAME_ROOT, LoadUI.NAME_TITLE,
            LoadUI.TitleText(),
            anchor, { x = tx, y = ty, z = 2 }, false, title.style or "Heading")
        Place(LoadUI.NAME_TITLE, tx, ty, 2)
        local sx, sy = S(sub.x or 28), S(sub.y or 46)
        __MCF_SCOPE.CreateSafe(AddTextControl, LoadUI.NAME_ROOT, LoadUI.NAME_SUB, "",
            anchor, { x = sx, y = sy, z = 2 }, false, sub.style or "Readout")
        Place(LoadUI.NAME_SUB, sx, sy, 2)
        local stx, sty = S(status.x or 28), S(status.y or 90)
        __MCF_SCOPE.CreateSafe(AddTextControl, LoadUI.NAME_ROOT, LoadUI.NAME_STATUS, "0%",
            anchor, { x = stx, y = sty, z = 2 }, false, status.style or "Normal")
        Place(LoadUI.NAME_STATUS, stx, sty, 2)
        local details = {
            { name = LoadUI.NAME_DETAIL1, cfg = d1, dx = 28, dy = 110 },
            { name = LoadUI.NAME_DETAIL2, cfg = d2, dx = 28, dy = 126 },
            { name = LoadUI.NAME_DETAIL3, cfg = d3, dx = 28, dy = 142 },
        }
        for i = 1, #details do
            local item = details[i]
            local x, y = S(item.cfg.x or item.dx), S(item.cfg.y or item.dy)
            __MCF_SCOPE.CreateSafe(AddTextControl, LoadUI.NAME_ROOT, item.name, "",
                anchor, { x = x, y = y, z = 2 }, false, item.cfg.style or "Readout")
            Place(item.name, x, y, 2)
        end
        -- 进度条：底槽 + 本体（单图拉伸，border 全 0）
        if type(AddSpriteControl) == "function" then
            local barW = S(tonumber(bar.width) or 1064)
            local barH = S(tonumber(bar.height) or 12)
            local barX = S(tonumber(bar.x) or 28)
            local barY = S(tonumber(bar.y) or 72)
            __MCF_SCOPE.CreateSafe(AddSpriteControl, LoadUI.NAME_ROOT, LoadUI.NAME_BAR_BG,
                bar.bgSprite or "MCFV_BAR_C", anchor,
                { x = barW, y = barH, z = 0 },
                { x = barX, y = barY, z = 0 }, false)
            Place(LoadUI.NAME_BAR_BG, barX, barY)
            __MCF_SCOPE.CreateSafe(AddSpriteControl, LoadUI.NAME_ROOT, LoadUI.NAME_BAR_FG,
                bar.fgSprite or "MCFV_BAR_FG_C", anchor,
                { x = 1, y = barH, z = 0 },
                { x = barX, y = barY, z = 0 }, false)
            Place(LoadUI.NAME_BAR_FG, barX, barY)
        end
-- 右上角的“隐藏”按钮已按需求移除：投票期间它本来也不可用（点击会被
-- OnControlActivated 吞掉），留着只会干扰投票界面。加载完成后界面自动收起。
    end)
    LoadUI.shown = true
    if Panel ~= nil then
        Panel.BUILT_OX, Panel.BUILT_OY = Panel.ScreenOrigin()
        Panel.BUILT_K = (type(Panel.FitScale) == "function") and Panel.FitScale() or 1
    end
    LoadUI.frameCounter = 0
    LoadUI.shownFrames = 0
    LoadUI.shownAtFrame = nil
    LoadUI.doneFrames = nil
    LoadUI.doneAtFrame = nil
    LoadUI.lastProgress = 0
    LoadUI.lastBarWidth = -1
    Util.LogBoth("loading screen shown", L"[MCF] 加载界面已显示")
    -- 诊断：确认控件真的建出来了、并且落在屏幕里。
    -- LogBoth 的英文正文走控制台不进 log.txt，所以要单独往文件写一行，
    -- 这样"界面没显示"时能直接从 log.txt 判断是没建还是建到屏幕外。
    do
        local panelOk = false
        if Panel ~= nil and Panel.HANDLES ~= nil and Panel.HANDLES[LoadUI.NAME_ROOT] ~= nil then
            panelOk = true
        end
        local ox, oy = __MCF_SCOPE.Origin()
        local pw, ph = 1120, 640
        if Panel ~= nil and type(Panel.PanelSize) == "function" then
            pw, ph = Panel.PanelSize()
        end
        local parts = 0
        if Panel ~= nil and Panel.PARTS ~= nil then
            for _ in pairs(Panel.PARTS) do parts = parts + 1 end
        end
        if type(Util) == "table" and type(Util.LogFile) == "function" then
            Util.LogFile(string.format(
                "loading screen shown: panel=%s slices=%d origin=(%d,%d) panelSize=%dx%d",
                tostring(panelOk), parts, ox, oy, pw, ph))
        end
    end
    -- 先画一帧：否则前 10 个物理帧里阶段/详细行都是空的
    if LoadUI.Paint ~= nil then MCF_Invoke(LoadUI.Paint) end
end
-- 用户点了隐藏（或自动隐藏）
function LoadUI.Hide()
    LoadUI.hidden = true
    LoadUI.DeleteControls()
    Util.LogBoth("loading screen closed", L"[MCF] 加载界面已关闭")
end
-- 换局重置：重新可见
function LoadUI.Reset()
    LoadUI.DeleteControls()
    LoadUI.hidden = false
    LoadUI.userHidden = false
    LoadUI.timeoutHidden = false
    LoadUI.frameCounter = 0
    LoadUI.shownFrames = 0
    LoadUI.shownAtFrame = nil
    LoadUI.doneFrames = nil
    LoadUI.doneAtFrame = nil
    LoadUI.lastProgress = 0
    LoadUI.lastBarWidth = -1
end
-- 控件点击：隐藏按钮（投票期间不允许收起）
function LoadUI.OnControlActivated(name)
    if name == LoadUI.NAME_HIDE then
        if Grid.VoteUI ~= nil and type(Grid.VoteUI.IsVisible) == "function"
            and Grid.VoteUI.IsVisible() then
            return true  -- 投票中：收起就没法投票了，直接吞掉
        end
        LoadUI.userHidden = true  -- 用户主动收起：不要再被 EnsureShown 弹回来
        LoadUI.Hide()
        return true
    end
    return false
end
-- 兼容旧调用点（流水线里还会叫 HideVote）
function LoadUI.HideVote()
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.Hide) == "function" then
        MCF_Invoke(Grid.VoteUI.Hide)
    end
end
MCF_LOAD_TRACE["01_layout_done"] = true
