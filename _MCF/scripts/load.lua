-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
-- ★ 这里的每一个 SID.Load 都必须包 pcall：
-- 原来裸调 dofile，任何一个子文件在**装载期**抛错（顶层语句出错、拼错函数名、
-- 访问了还没建好的全局）都会让整个 load.lua 中断，后面的文件一个都不装载。
-- 表现就是 Grid.Load 只被建了个空表、Reset/Update 全是 nil，然后每帧刷
-- 包了 pcall 之后：坏掉的那一个文件跳过并记日志，其余照常装载，
-- 加载界面最多是少一块，不会整条链断掉。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.loading_ui = MCFModules.loading_ui or {} -- 本模块原有文件级局部变量
-- ★ 拆分重构时漏掉的三个作用域字段（02_controls / 03_progress / 05_vote_ui
-- 里写的就是 __MCF_SCOPE.Util / .Config / .GridGrid）。少了它们，
-- __MCF_SCOPE.Util.IsFinite / .WithControlFrame / .frame 会直接抛
-- "attempt to index field 'Util' (a nil value)"；而加载界面与投票界面走的是
-- 同一条每帧 L.Update，这一步一断，两个界面就都不出来了。
if type(Grid) == "table" then
    if MCFModules.loading_ui.Util == nil then MCFModules.loading_ui.Util = Grid.Utils end
    if MCFModules.loading_ui.Config == nil then MCFModules.loading_ui.Config = Grid.config end
    if MCFModules.loading_ui.GridGrid == nil then MCFModules.loading_ui.GridGrid = Grid.Grid end
end
local SID = MCF_SID -- 当前主包路径
-- 三路日志：MCFLog 文件通道 + 引擎原始 LogToFile + 引擎原始 Log（上屏）。
-- 行首固定 ASCII 标记 [MCF.Load]，方便在任何一份 log.txt 里直接搜。
local function BootLog(text)
    text = "[MCF.Load] " .. tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        pcall(MCFLog.Write, "", text, true)
    end
    if type(LogToFile) == "function" then pcall(LogToFile, text) end
    if type(Log) == "function" then pcall(Log, text) end
    return text
end
-- 装载一个子文件；失败只记日志，绝不向上抛
local function LoadOne(rel)
    -- 引擎的 dofile 在部分错误上只返回 false / nil 而不抛错；
    -- pcall 只能抓“抛出来的错误”，所以这里连返回值一起检查。
    local ok, ret, err = pcall(SID.Load, rel)
    if ok and ret ~= false then
        BootLog("loaded " .. tostring(rel))
        return true
    end
    BootLog("module load FAILED: " .. tostring(rel)
        .. " :: ret=" .. tostring(ret) .. " err=" .. tostring(err))
    return false
end
-- 真实屏幕尺寸：右下角 1x1 透明探针，**建好后下一帧再读**。
-- 引擎在显示帧才更新锚点控件的位置；同一个 OnLoad 帧里建完立刻读只会得到 0。
local MCF_SCREEN_W, MCF_SCREEN_H = nil, nil
local MCF_SCREEN_PROBE = "mcf_screen_probe_load"
local MCF_SCREEN_PROBE_FRAME = nil
local MCF_SCREEN_FIRST_TRY = nil
local MCF_SCREEN_PROBE_LOGGED = false
local function MCF_CurrentFrame()
    local Scope = MCFModules and MCFModules.loading_ui
    if Scope ~= nil and Scope.Util ~= nil and type(Scope.Util.frame) == "number" then
        return Scope.Util.frame
    end
    return 0
end
local function MCF_ProbeRead()
    if type(GetControlAbsolutePos) ~= "function" or type(GetControlSize) ~= "function" then
        return nil
    end
    local prevFrame = nil
    if type(GetControlFrame) == "function" then
        local okF, f = MCF_Invoke(GetControlFrame)
        if okF and type(f) == "number" then prevFrame = f end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local okPos, pos = MCF_Invoke(GetControlAbsolutePos, "", MCF_SCREEN_PROBE)
    local okSize, size = MCF_Invoke(GetControlSize, "", MCF_SCREEN_PROBE)
    if prevFrame ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, prevFrame)
    end
    if not MCF_SCREEN_PROBE_LOGGED then
        MCF_SCREEN_PROBE_LOGGED = true
        BootLog("screen probe raw pos=" .. tostring(pos and pos.x) .. ","
            .. tostring(pos and pos.y) .. " size=" .. tostring(size and size.x)
            .. "," .. tostring(size and size.y))
    end
    if not okPos or not okSize or type(pos) ~= "table" or type(size) ~= "table" then
        return nil
    end
    local px = tonumber(pos.x) or tonumber(pos.X) or 0
    local py = tonumber(pos.y) or tonumber(pos.Y) or 0
    local sx = tonumber(size.x) or tonumber(size.X) or 0
    local sy = tonumber(size.y) or tonumber(size.Y) or 0
-- 探针 = 右下角 1x1 的 sprite + 布局脚本 X="ScreenW-1" / Y="ScreenH-1"，
-- 所以 pos 本身就是"屏幕右下角再往回 1 像素"，屏幕尺寸 = pos + 1。
-- ★ 不能再加 size：size 也是 1，加了就变成 pos + 1 + 1；而这个控件还被
-- 布局脚本改过宽度，实测 size.x 会变成 ScreenW（日志里 pos=1066 size=1067），
-- 于是 pos + size = 2133，屏幕尺寸整整翻了一倍。拿翻倍的值算"屏幕中心"，
-- 得出的点正好落在真实屏幕的右下角外，图腾动画就跑到右下角去了。
    local sw = px + 1
    local sh = py + 1
-- 实测量到的 size 比 pos 还大时，说明这次拿到的是"被布局脚本撑开的整屏尺寸"，
-- 退回用 size 本身（这种情况 pos 通常是 0）。
    if sx > sw and sx <= 10000 then sw = sx end
    if sy > sh and sy <= 10000 then sh = sy end
    if sw >= 320 and sh >= 240 and sw <= 10000 and sh <= 10000 then
        return sw, sh
    end
    return nil
end
function MCF_ScreenSize(force)
    if MCF_SCREEN_FIRST_TRY == nil then MCF_SCREEN_FIRST_TRY = MCF_CurrentFrame() end
    if force ~= true and MCF_SCREEN_W ~= nil and MCF_SCREEN_H ~= nil then
        return MCF_SCREEN_W, MCF_SCREEN_H
    end
    local now = MCF_CurrentFrame()
    if type(ControlExists) == "function" then
        local okExist, exists = MCF_Invoke(ControlExists, "", MCF_SCREEN_PROBE)
        if okExist and exists == true then
            if MCF_SCREEN_PROBE_FRAME == nil or now > MCF_SCREEN_PROBE_FRAME then
                local sw, sh = MCF_ProbeRead()
                if sw ~= nil then
                    MCF_SCREEN_W, MCF_SCREEN_H = sw, sh
                    if type(DeleteControl) == "function" then
                        MCF_Invoke(DeleteControl, "", MCF_SCREEN_PROBE)
                    end
                    MCF_SCREEN_PROBE_FRAME = nil
                    BootLog("screen size measured " .. tostring(sw) .. "x" .. tostring(sh))
                    return sw, sh
                end
            end
            return MCF_SCREEN_W or 1600, MCF_SCREEN_H or 900
        end
    end
    if type(AddSpriteControl) == "function" then
        local prevFrame = nil
        if type(GetControlFrame) == "function" then
            local okF, f = MCF_Invoke(GetControlFrame)
            if okF and type(f) == "number" then prevFrame = f end
        end
        if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
        if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", MCF_SCREEN_PROBE) end
        local made = MCF_Invoke(AddSpriteControl, "", MCF_SCREEN_PROBE, "MCFP_EMPTY",
            ANCHOR_BOTTOM_RIGHT or 6, { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
        if made ~= true then
            made = MCF_Invoke(AddSpriteControl, "", MCF_SCREEN_PROBE, "MCF_GRID_TEX",
                ANCHOR_BOTTOM_RIGHT or 6, { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
        end
        -- 布局脚本是引擎真正计算屏幕尺寸的通道：ScreenW/ScreenH 由引擎求值。
        if type(SetControlLayoutW) == "function" then
            MCF_Invoke(SetControlLayoutW, "", MCF_SCREEN_PROBE, "ScreenW")
        end
        if type(SetControlLayoutH) == "function" then
            MCF_Invoke(SetControlLayoutH, "", MCF_SCREEN_PROBE, "ScreenH")
        end
        if type(SetControlLayoutX) == "function" then
            MCF_Invoke(SetControlLayoutX, "", MCF_SCREEN_PROBE, "ScreenW-1")
        end
        if type(SetControlLayoutY) == "function" then
            MCF_Invoke(SetControlLayoutY, "", MCF_SCREEN_PROBE, "ScreenH-1")
        end
        if type(EvaluateLayoutScript) == "function" then
            MCF_Invoke(EvaluateLayoutScript, "", MCF_SCREEN_PROBE, false)
        end
        if made == true then
            MCF_SCREEN_PROBE_FRAME = now
            BootLog("screen probe created at frame " .. tostring(now))
        else
            BootLog("screen probe creation FAILED")
        end
        if prevFrame ~= nil and type(SetControlFrame) == "function" then
            MCF_Invoke(SetControlFrame, prevFrame)
        end
    end
    return MCF_SCREEN_W or 1600, MCF_SCREEN_H or 900
end
-- 是否已经拿到真实屏幕尺寸：首帧探针还没算好时返回 false，界面先不建，避免闪一帧兜底大面板。
-- 探针异常时最多等 30 帧（约 1.2 秒）后退回兜底尺寸，避免界面永远不出现。
function MCF_ScreenMeasured()
    if MCF_SCREEN_W ~= nil and MCF_SCREEN_H ~= nil then return true end
    if MCF_SCREEN_FIRST_TRY == nil then return false end
    return (MCF_CurrentFrame() - MCF_SCREEN_FIRST_TRY) >= 30
end
-- 九宫格清单必须在初始化期读进本脚本环境：运行期 dofile 会被引擎拒绝
if type(MCF_UI_MANIFEST) ~= "table" then
    local okManifest, manifestRet = pcall(SID.Load, "ui/vote/manifest.lua")
    if type(MCF_UI_MANIFEST) ~= "table" and type(manifestRet) == "table" then
        MCF_UI_MANIFEST = manifestRet
    end
    if type(MCF_UI_MANIFEST) ~= "table" then
        BootLog("vote manifest load FAILED: " .. tostring(manifestRet))
    else
        BootLog("vote manifest loaded")
    end
end
-- 面板库必须先装载：01_layout / 05_vote_ui 都要用它建九宫格
LoadOne("scripts/load/04_panel.lua")
LoadOne("scripts/load/01_layout.lua")
LoadOne("scripts/load/02_controls.lua")
LoadOne("scripts/load/03_progress.lua")
-- 投票界面最后装载：它依赖 01_layout（文本取词）与 04_panel（九宫格）
LoadOne("scripts/load/05_vote_ui.lua")
-- 第二页四套专属详情布局（注册到 Grid.DetailLayouts，必须在 05 之后）
LoadOne("scripts/load/06_detail_survival_warroom.lua")
LoadOne("scripts/load/07_detail_hunger_arena.lua")
LoadOne("scripts/load/08_detail_bedwars_loadout.lua")
LoadOne("scripts/load/09_detail_bloodmoon_command.lua")
-- 兜底实现：任何一个子文件没装载成功时，下面这套实现保证
-- Grid.Load / Grid.VoteUI 仍然有完整可用的 Show / Update / Paint / Step。
-- 子文件正常装载（末尾写了 *_done 标记）时，真实实现不会被覆盖。
-- ★ 这里刻意不用 tbl[key] 的下标写法：LuaPlus 把 L"..." 当宽字符串前缀，
-- 变量名恰好叫 L 时 `L[key]` 会被解析器当成宽串开头并报
-- "')' expected near ']'"（实测 LuaPlusC.exe 必现）。统一改成点号 + 显式赋值。
do
    Grid = Grid or {}
    Grid.Load = Grid.Load or {}
    local Load = Grid.Load
    local Scope = MCFModules.loading_ui
    if type(Scope) ~= "table" then Scope = {}; MCFModules.loading_ui = Scope end
    local Panel = Scope.Panel
    -- 探针量到真实尺寸后，如果和建界面时用的原点不同，重建一次。
    -- （引擎在显示帧才更新锚点控件的位置，OnLoad 里只能先按兜底原点建。）
    function MCF_CheckRebuild()
        if Panel == nil or type(Panel.ScreenOrigin) ~= "function" then return false end
        if type(Grid) ~= "table" or type(Grid.Load) ~= "table" then return false end
        local loadShown = (Grid.Load.shown == true and Grid.Load.userHidden ~= true
            and Grid.Load.timeoutHidden ~= true)
        local V = Grid.VoteUI
        local voteVisible = (type(V) == "table" and type(V.IsVisible) == "function"
            and V.IsVisible() == true)
        if not loadShown and not voteVisible then return false end
        if loadShown and type(Grid.Load.Show) ~= "function" then return false end
        local ox, oy = Panel.ScreenOrigin()
        local k = 1
        if type(Panel.FitScale) == "function" then k = Panel.FitScale() end
        if Panel.BUILT_OX == nil or Panel.BUILT_OY == nil or Panel.BUILT_K == nil then
            Panel.BUILT_OX, Panel.BUILT_OY, Panel.BUILT_K = ox, oy, k
            return false
        end
        local changed = math.abs(Panel.BUILT_OX - ox) > 1
            or math.abs(Panel.BUILT_OY - oy) > 1
            or math.abs(Panel.BUILT_K - k) > 0.002
        if not changed then return false end
        Panel.BUILT_OX, Panel.BUILT_OY, Panel.BUILT_K = ox, oy, k
        if loadShown then MCF_Invoke(Grid.Load.Show) end
        if voteVisible and type(V.ForceRebuild) == "function" then
            MCF_Invoke(V.ForceRebuild)
        end
        return true
    end
    local function RealDone(key)
        if type(MCF_LOAD_TRACE) ~= "table" then return false end
        return MCF_LOAD_TRACE[key .. "_done"] == true
    end
    local function Origin()
        if Panel ~= nil and type(Panel.ScreenOrigin) == "function" then
            local ok, x, y = pcall(Panel.ScreenOrigin)
            if ok and type(x) == "number" and type(y) == "number" then return x, y end
        end
        local pw, ph = 1120, 640
        local cfg = type(LoadUIConfig) == "table" and LoadUIConfig or {}
        local pc = cfg.panel or {}
        pw = tonumber(pc.w) or tonumber(pc.width) or 1120
        ph = tonumber(pc.h) or tonumber(pc.height) or 640
        return math.floor((1600 - pw) / 2 + 0.5), math.floor((900 - ph) / 2 + 0.5)
    end
    local function WithScreen(fn)
        if type(Scope.Util) == "table" and type(Scope.Util.WithControlFrame) == "function" then
            return Scope.Util.WithControlFrame(0, fn)
        end
        local ok, err = pcall(fn)
        if not ok then BootLog("fallback control frame error: " .. tostring(err)) end
        return ok
    end
    -- 公共字段：真实模块已设置的不覆盖；03_progress / 05_vote_ui 运行期要用。
    Load.NAME_ROOT = Load.NAME_ROOT or "mcf_load_root"
    Load.NAME_BG = Load.NAME_BG or "mcf_load_bg"
    Load.NAME_TITLE = Load.NAME_TITLE or "mcf_load_title"
    Load.NAME_SUB = Load.NAME_SUB or "mcf_load_sub"
    Load.NAME_BAR_BG = Load.NAME_BAR_BG or "mcf_load_bar_bg"
    Load.NAME_BAR_FG = Load.NAME_BAR_FG or "mcf_load_bar_fg"
    Load.NAME_STATUS = Load.NAME_STATUS or "mcf_load_status"
    Load.NAME_DETAIL1 = Load.NAME_DETAIL1 or "mcf_load_detail1"
    Load.NAME_DETAIL2 = Load.NAME_DETAIL2 or "mcf_load_detail2"
    Load.NAME_DETAIL3 = Load.NAME_DETAIL3 or "mcf_load_detail3"
    Load.NAME_HIDE = Load.NAME_HIDE or "mcf_load_hide"
    Load.shown = Load.shown or false
    Load.hidden = Load.hidden or false
    Load.userHidden = Load.userHidden or false
    Load.timeoutHidden = Load.timeoutHidden or false
    Load.frameCounter = Load.frameCounter or 0
    Load.shownFrames = Load.shownFrames or 0
    Load.lastProgress = Load.lastProgress or 0
    local FB = {}
    function FB.DeleteControls()
        if Panel ~= nil and type(Panel.DestroyPrefix) == "function" then
            MCF_Invoke(Panel.DestroyPrefix, Load.NAME_ROOT)
        end
        if type(DeleteControl) == "function" then
            local names = {
                Load.NAME_BG,
                Load.NAME_TITLE, Load.NAME_SUB, Load.NAME_BAR_BG, Load.NAME_BAR_FG,
                Load.NAME_STATUS, Load.NAME_DETAIL1, Load.NAME_DETAIL2, Load.NAME_DETAIL3,
                Load.NAME_HIDE,
            }
            WithScreen(function()
                local i
                for i = 1, #names do MCF_Invoke(DeleteControl, "", names[i]) end
            end)
        end
        Load.shown = false
    end
    function FB.Show()
        if type(AddTextControl) ~= "function" and type(AddTextButtonControl) ~= "function" then
            BootLog("fallback Show: no text control API yet")
            return nil
        end
        if Panel ~= nil and type(Panel.MeasureScreen) == "function" then
            Panel.MeasureScreen(false)
        end
        FB.DeleteControls()
        Load.hidden = false
        local ox, oy = Origin()
        local W, H = 1120, 640
        if Panel ~= nil and type(Panel.PanelSize) == "function" then
            local ok, w, h = pcall(Panel.PanelSize)
            if ok and type(w) == "number" and type(h) == "number" then W, H = w, h end
        end
        WithScreen(function()
            if Panel ~= nil and type(AddSpriteControl) == "function" then
                local handle = Panel.Build(Load.NAME_ROOT, "panel", 0, 0, W, H, 0, nil)
                if handle ~= nil then
                    Panel.PlaceCenteredHandle(handle)
                else
                    MCF_Invoke(AddSpriteControl, "", Load.NAME_ROOT .. "_BG", "MCFV_PANEL_C",
                        ANCHOR_TOP_LEFT or 0, { x = W, y = H, z = 0 }, { x = ox, y = oy, z = 0 }, false)
                end
            elseif type(AddSpriteControl) == "function" then
                MCF_Invoke(AddSpriteControl, "", Load.NAME_ROOT .. "_BG", "MCFV_PANEL_C",
                    ANCHOR_TOP_LEFT or 0, { x = W, y = H, z = 0 }, { x = ox, y = oy, z = 0 }, false)
            end
            local addText = AddTextControl
            if type(addText) ~= "function" then addText = AddTextButtonControl end
            if type(addText) == "function" then
                MCF_Invoke(addText, "", Load.NAME_TITLE, "Minecraft Framework",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 16, z = 2 }, false, "Heading")
                MCF_Invoke(addText, "", Load.NAME_SUB, "",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 46, z = 2 }, false, "Readout")
                MCF_Invoke(addText, "", Load.NAME_STATUS, "0%",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 90, z = 2 }, false, "Normal")
                MCF_Invoke(addText, "", Load.NAME_DETAIL1, "",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 110, z = 2 }, false, "Readout")
                MCF_Invoke(addText, "", Load.NAME_DETAIL2, "",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 126, z = 2 }, false, "Readout")
                MCF_Invoke(addText, "", Load.NAME_DETAIL3, "",
                    ANCHOR_TOP_LEFT or 0, { x = ox + 28, y = oy + 142, z = 2 }, false, "Readout")
            end
            local fbCfg = type(LoadUIConfig) == "table" and LoadUIConfig or {}
            local fbBar = fbCfg.bar or {}
            local fbBarW = tonumber(fbBar.width) or 1064
            local fbBarH = tonumber(fbBar.height) or 12
            if type(AddSpriteControl) == "function" then
                MCF_Invoke(AddSpriteControl, "", Load.NAME_BAR_BG, "MCFV_BAR_C", ANCHOR_TOP_LEFT or 0,
                    { x = fbBarW, y = fbBarH, z = 1 }, { x = ox + 28, y = oy + 72, z = 1 }, false)
                MCF_Invoke(AddSpriteControl, "", Load.NAME_BAR_FG, "MCFV_BAR_FG_C", ANCHOR_TOP_LEFT or 0,
                    { x = 1, y = fbBarH, z = 2 }, { x = ox + 28, y = oy + 72, z = 2 }, false)
            end
            -- 右上角“隐藏”按钮已移除（投票界面不需要）。
        end)
        Load.shown = true
        if Panel ~= nil then
            Panel.BUILT_OX, Panel.BUILT_OY = Panel.ScreenOrigin()
        end
        Load.shownFrames = 0
        Load.frameCounter = 0
        Load.lastProgress = -1
        FB.Paint()
        BootLog("fallback loading screen shown")
    end
    function FB.Hide()
        Load.hidden = true
        Load.userHidden = true
        FB.DeleteControls()
    end
    function FB.Reset()
        FB.DeleteControls()
        Load.hidden = false
        Load.userHidden = false
        Load.timeoutHidden = false
        Load.shownFrames = 0
        Load.frameCounter = 0
        Load.lastProgress = -1
    end
    function FB.Paint()
        if not Load.shown then return 0 end
        local progress = 0
        if type(Load.Progress) == "function" then
            local ok, p = pcall(Load.Progress)
            if ok then progress = tonumber(p) or 0 end
        end
        if progress < 0 then progress = 0 end
        if progress > 1 then progress = 1 end
        local percent = math.floor(progress * 100 + 0.5)
        local statusText = string.format("%d%%", percent)
        local d1, d2, d3 = "", "", ""
        if type(Load.BuildLines) == "function" then
            local ok, s1, s2, s3, s4 = pcall(Load.BuildLines, progress)
            if ok then
                statusText = s1 or statusText
                d1, d2, d3 = s2 or "", s3 or "", s4 or ""
            end
        end
        if type(SetControlText) == "function" then
            WithScreen(function()
                MCF_Invoke(SetControlText, "", Load.NAME_STATUS, statusText)
                MCF_Invoke(SetControlText, "", Load.NAME_DETAIL1, d1)
                MCF_Invoke(SetControlText, "", Load.NAME_DETAIL2, d2)
                MCF_Invoke(SetControlText, "", Load.NAME_DETAIL3, d3)
                MCF_Invoke(SetControlText, "", Load.NAME_TITLE, "Minecraft Framework")
            end)
        end
        if type(SetControlSize) == "function" then
            local fbCfg2 = type(LoadUIConfig) == "table" and LoadUIConfig or {}
            local fbBarCfg = fbCfg2.bar or {}
            local w = math.floor((tonumber(fbBarCfg.width) or 1064) * progress)
            if w < 1 then w = 1 end
            MCF_Invoke(SetControlSize, "", Load.NAME_BAR_FG, { x = w, y = tonumber(fbBarCfg.height) or 12, z = 0 })
        end
        Load.lastProgress = progress
        return progress
    end
    function FB.RefreshVote()
        if Grid.VoteUI ~= nil and type(Grid.VoteUI.Step) == "function" then
            local f = 0
            if type(Scope.Util) == "table" and type(Scope.Util.frame) == "number" then
                f = Scope.Util.frame
            end
            MCF_Invoke(Grid.VoteUI.Step, f)
        end
    end
    function FB.Update(frame)
        MCF_CheckRebuild()
        if type(Load.RefreshVote) == "function" then MCF_Invoke(Load.RefreshVote) end
        local cfg = Grid.config
        if type(cfg) == "table" and cfg.LoadScreen == false then return end
        if not Load.shown then
            if Load.userHidden ~= true and Load.timeoutHidden ~= true then FB.Show() end
            if not Load.shown then return end
        end
        Load.shownFrames = (Load.shownFrames or 0) + 1
        Load.frameCounter = (Load.frameCounter or 0) + 1
        local every = 10
        if type(cfg) == "table" then every = tonumber(cfg.LoadUpdateFrames) or 10 end
        if Load.frameCounter >= every then
            Load.frameCounter = 0
            FB.Paint()
        end
        local timeout = 6000
        if type(cfg) == "table" then timeout = tonumber(cfg.LoadTimeoutFrames) or 6000 end
        if Load.shownFrames >= timeout then
            Load.timeoutHidden = true
            FB.Hide()
        end
    end
    function FB.OnControlActivated(name)
        if name == Load.NAME_HIDE then
            if Grid.VoteUI ~= nil and type(Grid.VoteUI.IsVisible) == "function"
                and Grid.VoteUI.IsVisible() == true then
                return true
            end
            FB.Hide()
            return true
        end
        return false
    end
    -- 投票界面兜底：模式页 / 详情页都用文本按钮，保证至少有东西可点。
    local FV = {}
    FV.page = 0
    FV.buttons = {}
    FV.lastRefresh = -1
    function FV.IsVisible() return FV.page ~= 0 end
    function FV.WantedPage()
        if type(Vote) == "table" and type(Vote.IsActive) == "function" and Vote.IsActive() == true then return 1 end
        if Grid.DetailVote ~= nil and type(Grid.DetailVote.IsActive) == "function"
            and Grid.DetailVote.IsActive() == true then return 2 end
        return 0
    end
    function FV.DeleteButtons()
        if type(DeleteControl) == "function" then
            WithScreen(function()
                local i
                for i = 1, #FV.buttons do MCF_Invoke(DeleteControl, "", FV.buttons[i]) end
            end)
        end
        FV.buttons = {}
    end
    function FV.AddButton(name, label, x, y, w, h)
        if type(AddTextButtonControl) ~= "function" then return end
        local ox, oy = Origin()
        WithScreen(function()
            MCF_Invoke(AddTextButtonControl, "", name, tostring(label), ANCHOR_TOP_LEFT or 0,
                { x = ox + x, y = oy + y, z = 5 }, false, "Normal")
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", name, { x = w, y = h, z = 0 })
            end
        end)
        FV.buttons[#FV.buttons + 1] = name
    end
    function FV.ForceRebuild()
        FV.DeleteButtons()
        FV.page = 0
        FV.lastRefresh = -1
    end
    function FV.Rebuild()
        FV.DeleteButtons()
        if FV.page == 1 and type(Vote) == "table" then
            local okOpts, opts = MCF_Invoke(Vote.Options)
            if not okOpts or type(opts) ~= "table" then return end
            local okTally, counts = MCF_Invoke(Vote.Tally)
            if not okTally or type(counts) ~= "table" then counts = {} end
            local i
            for i = 1, #opts do
                local id = opts[i]
                local okText, text = MCF_Invoke(Vote.OptionText, id)
                if not okText then text = tostring(id) end
                FV.AddButton("mcf_fbv_mode_" .. i,
                    string.format("%s   [%d 票]", tostring(text), tonumber(counts[id]) or 0),
                    28, 200 + (i - 1) * 40, 520, 34)
            end
        elseif FV.page == 2 and Grid.DetailVote ~= nil then
            local okGroups, groups = MCF_Invoke(Grid.DetailVote.Groups)
            if not okGroups or type(groups) ~= "table" then return end
            local gi, oi
            local y = 188
            for gi = 1, #groups do
                local group = groups[gi]
                local opts = group.options or {}
                local okText, gtext = MCF_Invoke(Grid.DetailVote.GroupText, group.id)
                if not okText then gtext = tostring(group.id) end
                FV.AddButton("mcf_fbv_gt_" .. gi, tostring(gtext), 28, y, 250, 26)
                for oi = 1, #opts do
                    local okO, otext = MCF_Invoke(Grid.DetailVote.OptionText, group.id, opts[oi].id)
                    if not okO then otext = tostring(opts[oi].id) end
                    FV.AddButton("mcf_fbv_opt_" .. gi .. "_" .. oi, tostring(otext),
                        286 + (oi - 1) * 122, y, 114, 26)
                end
                y = y + 40
            end
        end
        local f = 0
        if type(Scope.Util) == "table" and type(Scope.Util.frame) == "number" then f = Scope.Util.frame end
        FV.lastRefresh = f
    end
    function FV.Step(frame)
        local want = FV.WantedPage()
        if want == 0 then
            if FV.page ~= 0 then FV.page = 0; FV.DeleteButtons() end
            return
        end
        if want ~= FV.page then
            FV.page = want
            FV.Rebuild()
            return
        end
        local f = tonumber(frame) or 0
        if f - (tonumber(FV.lastRefresh) or -1) >= 10 then FV.Rebuild() end
    end
    function FV.ShowPage(page) FV.page = page; FV.Rebuild() end
    function FV.Hide() FV.page = 0; FV.DeleteButtons() end
    function FV.Refresh() FV.Rebuild() end
    function FV.CycleFocus() return false end
    function FV.OnControlActivated(name)
        local i = tonumber(string.match(name, "^mcf_fbv_mode_(%d+)$"))
        if i ~= nil and type(Vote) == "table" then
            local ok, opts = MCF_Invoke(Vote.Options)
            if ok and opts[i] ~= nil then MCF_Invoke(Vote.Request, opts[i]); return true end
        end
        local gs, os = string.match(name, "^mcf_fbv_opt_(%d+)_(%d+)$")
        if gs ~= nil and Grid.DetailVote ~= nil then
            local ok, groups = MCF_Invoke(Grid.DetailVote.Groups)
            local group = nil
            if ok and type(groups) == "table" then group = groups[tonumber(gs)] end
            local opt = nil
            if group ~= nil then opt = (group.options or {})[tonumber(os)] end
            if opt ~= nil then MCF_Invoke(Grid.DetailVote.Request, group.id, opt.id); return true end
        end
        return false
    end
    function FV.OnKey(key, down)
        if down ~= true then return false end
        local i = tonumber(key)
        if i == nil then return false end
        i = math.floor(i)
        if FV.page == 1 and type(Vote) == "table" then
            local ok, opts = MCF_Invoke(Vote.Options)
            if ok and opts[i] ~= nil then MCF_Invoke(Vote.Request, opts[i]); return true end
        elseif FV.page == 2 and Grid.DetailVote ~= nil then
            local ok, groups = MCF_Invoke(Grid.DetailVote.Groups)
            if ok and groups[1] ~= nil then
                local opt = (groups[1].options or {})[i]
                if opt ~= nil then MCF_Invoke(Grid.DetailVote.Request, groups[1].id, opt.id); return true end
            end
        end
        return false
    end
    -- 只在真实模块没完成装载时安装兜底；真实实现保留。
    if type(Load.Show) ~= "function" or not RealDone("01_layout") then Load.Show = FB.Show end
    if type(Load.Hide) ~= "function" or not RealDone("01_layout") then Load.Hide = FB.Hide end
    if type(Load.Reset) ~= "function" or not RealDone("01_layout") then Load.Reset = FB.Reset end
    if type(Load.DeleteControls) ~= "function" or not RealDone("01_layout") then Load.DeleteControls = FB.DeleteControls end
    if type(Load.Paint) ~= "function" or not RealDone("03_progress") then Load.Paint = FB.Paint end
    if type(Load.Update) ~= "function" or not RealDone("03_progress") then Load.Update = FB.Update end
    -- 真实 03_progress.Update 外面再包一层：每帧先检查"探针量到的屏幕原点"
    -- 和建界面时用的原点是否一致，不一致就重建一次（改窗口 / OnLoad 首帧兜底）。
    if RealDone("03_progress") and type(Load.Update) == "function" then
        local realUpdate = Load.Update
        Load.Update = function(frame)
            MCF_CheckRebuild()
            return realUpdate(frame)
        end
    end
    if type(Load.RefreshVote) ~= "function" or not RealDone("02_controls") then Load.RefreshVote = FB.RefreshVote end
    if type(Load.OnControlActivated) ~= "function" or not RealDone("01_layout") then Load.OnControlActivated = FB.OnControlActivated end
    if type(Load.EnsureShown) ~= "function" or not RealDone("01_layout") then Load.EnsureShown = FB.Show end
    if type(Load.HideVote) ~= "function" then
        Load.HideVote = function()
            if Grid.VoteUI ~= nil and type(Grid.VoteUI.Hide) == "function" then MCF_Invoke(Grid.VoteUI.Hide) end
        end
    end
    if type(Load.Phase) ~= "function" then Load.Phase = function() return 1 end end
    if type(Load.Progress) ~= "function" then Load.Progress = function() return 0 end end
    if type(Load.BuildLines) ~= "function" then Load.BuildLines = function() return "", "", "", "" end end
    if type(Load.SubLines) ~= "function" then Load.SubLines = function() return "" end end
    if type(Load.PlayerStats) ~= "function" then Load.PlayerStats = function() return 0, 0 end end
    if type(Load.RenderProgress) ~= "function" then Load.RenderProgress = function() return 1 end end
    Grid.VoteUI = Grid.VoteUI or {}
    local VUI = Grid.VoteUI
    local voteDone = RealDone("05_vote_ui")
    if type(VUI.Step) ~= "function" or not voteDone then VUI.Step = FV.Step end
    if type(VUI.ShowPage) ~= "function" or not voteDone then VUI.ShowPage = FV.ShowPage end
    if type(VUI.Hide) ~= "function" or not voteDone then VUI.Hide = FV.Hide end
    if type(VUI.Refresh) ~= "function" or not voteDone then VUI.Refresh = FV.Refresh end
    if type(VUI.WantedPage) ~= "function" or not voteDone then VUI.WantedPage = FV.WantedPage end
    if type(VUI.OnControlActivated) ~= "function" or not voteDone then VUI.OnControlActivated = FV.OnControlActivated end
    if type(VUI.OnKey) ~= "function" or not voteDone then VUI.OnKey = FV.OnKey end
    if type(VUI.CycleFocus) ~= "function" or not voteDone then VUI.CycleFocus = FV.CycleFocus end
    if type(VUI.IsVisible) ~= "function" or not voteDone then VUI.IsVisible = FV.IsVisible end
    if type(VUI.ForceRebuild) ~= "function" or not voteDone then VUI.ForceRebuild = FV.ForceRebuild end
    if VUI.page == nil then VUI.page = 0 end
    -- 装载结果自检 ---------------------------------------------------------
    BootLog("scope util=" .. type(Scope.Util) .. " config=" .. type(Scope.Config)
        .. " grid=" .. type(Scope.GridGrid) .. " panel=" .. type(Scope.Panel))
    BootLog("api Show=" .. type(Load.Show) .. " Update=" .. type(Load.Update)
        .. " Paint=" .. type(Load.Paint) .. " Reset=" .. type(Load.Reset)
        .. " VoteStep=" .. type(VUI.Step) .. " NAME_ROOT=" .. tostring(Load.NAME_ROOT))
    local loadScreen = "nil"
    if type(Grid.config) == "table" then loadScreen = tostring(Grid.config.LoadScreen) end
    BootLog("config LoadScreen=" .. loadScreen
        .. " AddTextControl=" .. type(AddTextControl)
        .. " AddSpriteControl=" .. type(AddSpriteControl)
        .. " AddTextButtonControl=" .. type(AddTextButtonControl)
        .. " SetControlText=" .. type(SetControlText)
        .. " DeleteControl=" .. type(DeleteControl)
        .. " LogToFile=" .. type(LogToFile))
    if type(MCF_LOAD_TRACE) == "table" then
        BootLog("trace 01=" .. tostring(MCF_LOAD_TRACE["01_layout"])
            .. "/" .. tostring(MCF_LOAD_TRACE["01_layout_done"])
            .. " 02=" .. tostring(MCF_LOAD_TRACE["02_controls"])
            .. "/" .. tostring(MCF_LOAD_TRACE["02_controls_done"])
            .. " 03=" .. tostring(MCF_LOAD_TRACE["03_progress"])
            .. "/" .. tostring(MCF_LOAD_TRACE["03_progress_done"])
            .. " 04=" .. tostring(MCF_LOAD_TRACE["04_panel"])
            .. "/" .. tostring(MCF_LOAD_TRACE["04_panel_done"])
            .. " 05=" .. tostring(MCF_LOAD_TRACE["05_vote_ui"])
            .. "/" .. tostring(MCF_LOAD_TRACE["05_vote_ui_done"]))
    end
    -- 自愈：界面实现没就位时再装一次（保留旧行为，便于看 trace 是否变化）
    if not RealDone("01_layout") then
        BootLog("layout module not effective, reloading scripts/load/*.lua")
        LoadOne("scripts/load/04_panel.lua")
        LoadOne("scripts/load/01_layout.lua")
        LoadOne("scripts/load/02_controls.lua")
        LoadOne("scripts/load/03_progress.lua")
        LoadOne("scripts/load/05_vote_ui.lua")
        LoadOne("scripts/load/06_detail_survival_warroom.lua")
        LoadOne("scripts/load/07_detail_hunger_arena.lua")
        LoadOne("scripts/load/08_detail_bedwars_loadout.lua")
        LoadOne("scripts/load/09_detail_bloodmoon_command.lua")
        BootLog("after reload: trace 01=" .. tostring(MCF_LOAD_TRACE and MCF_LOAD_TRACE["01_layout_done"])
            .. " NAME_ROOT=" .. tostring(Load.NAME_ROOT))
    end
end

-- 各脚本在打开容器时读取同一个 HUD 尺寸和背包缩放。
function mcf_container_ui_metrics()
    local w, h = MCF_ScreenSize()
    local inv = MCFActors and MCFActors.Settings and MCFActors.Settings.Inventory
    return { w = w, h = h, unit = math.max(1, math.min(4, tonumber(inv and inv.scale) or 2)) }
end
