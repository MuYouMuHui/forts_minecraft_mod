-- dim/observer.lua —— 旁观者的本机维度视图：生成态校验 / 切换 / 切换面板
-- 只动本机视图（Dim.localIndex 与 Blocks.viewDim）：不发共享事件、
-- 不需要 pid、不写 data.mcfPlayers、不改别人的视角。
Dim.Observer = {}
local Ob = Dim.Observer
local ROOT = ""
local FRAME_SCREEN = 0
local PREFIX = "MCFO_DIM_"
local NAME_TITLE = PREFIX .. "TITLE"
local NAME_FOOT = PREFIX .. "FOOT"      -- 操作提示行（宽字符词条）
local NAME_STATUS = PREFIX .. "STATUS"  -- 滚动区间 / 最近回执（ASCII）
local NAME_ROW = PREFIX .. "ROW_"       -- 行：选中标记 + 序号 + 维度名（ASCII）
local NAME_STATE = PREFIX .. "STATE_"   -- 行：状态列（宽字符词条）
local NAME_HINT = PREFIX .. "HINT"      -- 面板关着时常驻的打开提示
local PANEL_X = 120
local PANEL_Y = 240
local TITLE_H = 24   -- Heading 字高比正文大：标题与首行要留出整行，不能按行距排
local ROW_H = 16
local STATE_DX = 150 -- 状态列相对行首的水平偏移
local FOOT_GAP = 6   -- 最后一行与操作提示之间的间距
local HINT_X = 16
local HINT_Y = 30
-- 可见行数上限：超出部分靠方向键滚动窗口，数字键按全量下标选
local MAX_ROWS = 12
local REFRESH_FRAMES = 10
-- 面板状态：open = 语义上的开关（按键立即可见），控件由物理帧建 / 拆
Ob.panelOpen = false
Ob.cursor = 1
Ob.scroll = 1
Ob.rows = {}
Ob.note = ""
-- 本机视图是否是被旁观切换推着走的（离开旁观时要还回主世界）
Ob.movedView = false
local wantBuild = false
local wantDestroy = false
local refreshAt = 0
local lastNow = 0
local revSeen = nil
-- 已建出来的行控件数量：行数变化要重建控件，不能只改文本
local builtRows = 0
-- 控件建出来的帧号：刚建的控件还没被引擎登记时不做失效判定
local builtAt = -100000
local styleOf = {}
-- 每行上次刷上去的状态词条：状态没变就不重写（SetControlTextW 触发重排，比较贵）
local stateShown = {}
-- 常驻提示的控件状态与存活复查帧
local hintBuilt = false
local hintCheckAt = 0
-- 日志正文只用 ASCII：引擎窄接口会把非 ASCII 写成 ?
-- 两条出口都走一遍：LogBoth 落文件，WriteKey 强制上屏（切换有没有发生全靠它）
local function Log(text)
    local line = "[MCF.DimObs] " .. tostring(text)
    local wrote = false
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        local ok, ret = MCF_Invoke(Grid.Utils.LogBoth, line)
        wrote = ok and ret ~= false
    end
    if type(MCFLog) == "table" and type(MCFLog.WriteKey) == "function" then
        local ok, ret = MCF_Invoke(MCFLog.WriteKey, "", line)
        wrote = wrote or (ok and ret ~= false)
    end
    return wrote
end
local function ColourOf(r, g, b)
    if type(Colour) ~= "function" then return nil end
    local ok, value = pcall(Colour, r, g, b, 255)
    if ok then return value end
    return nil
end
-- 回执：中文走 lang/dui.lua 的宽字符词条，英文 / 俄文环境显示 ascii 明细
local function Toast(key, ascii, good)
    local colour = nil
    if good == true then
        colour = ColourOf(255, 236, 170)
    else
        colour = ColourOf(255, 120, 110)
    end
    if type(MCF_DuiToast) == "function" then
        local ok = MCF_Invoke(MCF_DuiToast, key, "MCF_DIM_OBS", ascii, 3, colour)
        return ok == true
    end
    if type(MCF_DynamicUI_Show) == "function" then
        local ok = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DIM_OBS", ascii, 3, colour)
        return ok == true
    end
    return false
end
-- 本机是否旁观者：优先人物模块的判定，其次直接读引擎队伍号
function Ob.IsObserver()
    local A = (type(MCFActors) == "table") and MCFActors or nil
    if A ~= nil and type(A.IsObserver) == "function" then
        local ok, value = MCF_Invoke(A.IsObserver)
        if ok and value == true then return true end
    end
    local team = nil
    if A ~= nil and type(A.LocalTeamId) == "function" then
        local ok, value = MCF_Invoke(A.LocalTeamId)
        if ok then team = tonumber(value) end
    end
    if team == nil and type(GetLocalTeamId) == "function" then
        local ok, value = MCF_Invoke(GetLocalTeamId)
        if ok then team = tonumber(value) end
    end
    if team == nil then return false end
    return math.floor(team) == math.floor(tonumber(TEAM_OBS) or -3)
end
-- 维度名（面板 / 日志只用 ASCII；中文名留给宽接口）
local function AsciiName(index, def)
    local value = math.floor(tonumber(index) or -1)
    if value < 0 then return "?" end
    if type(def) == "table" then
        local key = def.key
        if type(key) == "string" and key ~= "" and key:match("^[%w_%-]+$") ~= nil then
            return key
        end
        local raw = def.name
        if type(raw) == "string" and raw ~= "" and raw:match("^[%w_%-%s]+$") ~= nil then
            return raw
        end
    end
    return "dim" .. tostring(math.floor(tonumber(index) or 0))
end
-- 引擎键名归一：方向键 / 回车 / Esc / 退格在不同输入后端有长名
local NAV_ALIAS = {
    up = "up", arrowup = "up", uparrow = "up", keyup = "up", dikup = "up",
    down = "down", arrowdown = "down", downarrow = "down", keydown = "down", dikdown = "down",
    left = "left", arrowleft = "left", leftarrow = "left", keyleft = "left", dikleft = "left",
    right = "right", arrowright = "right", rightarrow = "right", keyright = "right", dikright = "right",
    enter = "enter", ["return"] = "enter", keyenter = "enter", keyreturn = "enter",
    numpadenter = "enter", keypadenter = "enter", kpenter = "enter",
    dikreturn = "enter", diknumpadenter = "enter",
    escape = "esc", esc = "esc", keyescape = "esc", keyesc = "esc", dikescape = "esc",
    backspace = "back", back = "back", keyback = "back", keybackspace = "back",
    dikback = "back", dikbackspace = "back",
}
local function NavKey(key)
    local k = string.lower(tostring(key or ""))
    return NAV_ALIAS[k] or k
end
local function Blocked(index)
    if Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function" then
        local ok, value = MCF_Invoke(Dim.Policy.Blocked, index)
        return ok and value == true
    end
    return false
end
-- 目标维度是否已经生成完：主世界恒可用；无地形规格的静态维度视为已生成
function Ob.Generated(index)
    local dim = math.floor(tonumber(index) or 0)
    if dim == Dim.OVERWORLD then return true end
    local def = Dim.DefByIndex(dim)
    if def == nil then return false end
    if type(def.terrain) ~= "table" then return true end
    if Dim.Gen == nil or type(Dim.Gen.Done) ~= "function" then return false end
    local ok, done = MCF_Invoke(Dim.Gen.Done, dim)
    return ok and done == true
end
-- 切换前置校验：nil = 允许；否则是拒绝原因
function Ob.Check(index)
    local dim = math.floor(tonumber(index) or -1)
    if dim < 0 or dim > Dim.INDEX_MAX then return "bad_dim" end
    if dim ~= Dim.OVERWORLD and Dim.DefByIndex(dim) == nil then return "unknown_dim" end
    if Blocked(dim) then return "dim_disabled" end
    if not Ob.Generated(dim) then return "not_generated" end
    return nil
end
-- 拒绝回执：日志 + HUD，命中原因不同词条不同
function Ob.Refuse(index, err, source)
    local dim = math.floor(tonumber(index) or -1)
    local name = AsciiName(dim, Dim.DefByIndex(dim))
    Ob.note = "refused " .. tostring(dim) .. " " .. name .. ": " .. tostring(err)
    Log("view refused " .. tostring(source or "obs") .. " dim=" .. tostring(dim)
        .. " (" .. name .. ") err=" .. tostring(err))
    local key = "dim_obs_denied"
    if err == "dim_disabled" then
        key = "dim_disabled"
    elseif err == "not_generated" then
        key = "dim_obs_not_generated"
    end
    Toast(key, "dim " .. tostring(dim) .. " " .. name .. " - " .. tostring(err), false)
    return false
end
-- 旁观切换：只排本机视图，物理帧消费
function Ob.Switch(index, source)
    local dim = math.floor(tonumber(index) or -1)
    local err = Ob.Check(dim)
    if err ~= nil then
        Ob.Refuse(dim, err, source)
        return { ok = false, err = err, dim = dim }
    end
    if Ob.IsObserver() ~= true then
        Ob.Refuse(dim, "not_observer", source)
        return { ok = false, err = "not_observer", dim = dim }
    end
    if Dim.Switch == nil or type(Dim.Switch.RequestView) ~= "function" then
        return { ok = false, err = "no_switch", dim = dim }
    end
    local from = Dim.LocalIndex()
    if dim == from then
-- 当前维度不重复切：省掉一次 pendingView 与一条 HUD 回执
        Ob.note = "view already " .. tostring(dim)
        return { ok = true, dim = dim, from = from, unchanged = true }
    end
    MCF_Invoke(Dim.Switch.RequestView, dim)
    local name = AsciiName(dim, Dim.DefByIndex(dim))
    Ob.movedView = true
    Ob.note = "view " .. tostring(from) .. " -> " .. tostring(dim) .. " " .. name
    Log("view request " .. tostring(source or "obs") .. ": " .. tostring(from)
        .. " -> " .. tostring(dim) .. " (" .. name .. ")")
    Toast("dim_obs_switched", "dim view -> " .. tostring(dim) .. " " .. name, true)
    refreshAt = 0
    return { ok = true, dim = dim, from = from }
end
-- 全部维度（主世界 + 已注册）及其状态；面板与循环共用
function Ob.List()
    local out = {}
    local current = Dim.LocalIndex()
    out[1] = { index = Dim.OVERWORLD, name = AsciiName(Dim.OVERWORLD, Dim.OverworldDef()) }
    local root = Dim.Root()
    if root ~= nil then
        local order = root.order or {}
        local i
        for i = 1, #order do
            local def = root.defs[order[i]]
            if type(def) == "table" then
                local index = math.floor(tonumber(def.index) or 0)
                if index > Dim.OVERWORLD then
                    out[#out + 1] = { index = index, name = AsciiName(index, def) }
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.index < b.index end)
    local i
    for i = 1, #out do
        local entry = out[i]
        entry.generated = Ob.Generated(entry.index)
        entry.blocked = Blocked(entry.index)
        entry.current = (entry.index == current)
        entry.usable = (entry.blocked ~= true) and (entry.generated == true)
    end
    return out
end
-- 在可用维度之间前后走：step = -1 上一个 / 1 下一个
function Ob.Cycle(step)
    if Ob.IsObserver() ~= true then return { ok = false, err = "not_observer" } end
    local list = Ob.List()
    local usable = {}
    local i
    for i = 1, #list do
        if list[i].usable == true then usable[#usable + 1] = list[i].index end
    end
    if #usable == 0 then
        Ob.Refuse(Dim.LocalIndex(), "not_generated", "cycle")
        return { ok = false, err = "no_dim" }
    end
    local current = Dim.LocalIndex()
    local pos = nil
    for i = 1, #usable do
        if usable[i] == current then pos = i break end
    end
    local dir = -1
    if tonumber(step) ~= -1 then dir = 1 end
    local nextPos
    if pos == nil then
        nextPos = 1
        if dir < 0 then nextPos = #usable end
    else
        nextPos = pos + dir
        if nextPos < 1 then nextPos = #usable end
        if nextPos > #usable then nextPos = 1 end
    end
    return Ob.Switch(usable[nextPos], "obs_cycle")
end
-- 控件坐标系是全局状态：建在屏幕上必须先切到屏幕坐标系
local function WithScreenFrame(fn)
    if type(fn) ~= "function" then return false end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, FRAME_SCREEN) end
    local ok = MCF_Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return ok == true
end
local function Exists(name)
-- 没有探测接口时按"存在"处理：删除调用本身容错，不能因为探不到就把面板判成丢了
    if type(ControlExists) ~= "function" then return true end
    local ok, value = MCF_Invoke(ControlExists, ROOT, name)
    return ok and value == true
end
local function SetText(name, text)
    if type(SetControlText) ~= "function" then return false end
    local ok = MCF_Invoke(SetControlText, ROOT, name, tostring(text or ""))
    return ok == true
end
local function SetStyle(name, style)
    if type(SetControlStyle) ~= "function" then return false end
    if styleOf[name] == style then return true end
    local ok = MCF_Invoke(SetControlStyle, ROOT, name, style)
    if ok == true then styleOf[name] = style end
    return ok == true
end
-- 面板静态文案：中文 / 俄文取 lang/dui.lua 的真宽串词条走 SetControlTextW，
-- 英文 / 拿不到宽接口时退回窄接口 ASCII（窄接口写非 ASCII 会整串变 '?'）
local TITLE_ASCII = "DIMENSION VIEW (observer)"
local FOOT_ASCII = "arrows select, 1-9 pick, enter switch, alt+o close"
local HINT_ASCII = "press alt+o for dimension view"
local function ApplyTip(name, key, ascii)
    local wide = nil
    if type(MCF_DuiTipText) == "function" then
        local text, isWide = MCF_DuiTipText(key, nil)
        if isWide == true and text ~= nil then wide = text end
    end
    if wide ~= nil and type(SetControlTextW) == "function" then
        local ok = MCF_Invoke(SetControlTextW, ROOT, name, wide)
        if ok == true then return true end
    end
    return SetText(name, ascii)
end
-- 面板与常驻提示共用的开关判定（config/dim.lua 的 ObserverPanel）
local function PanelEnabled()
    if type(Grid) == "table" and type(Grid.config) == "table"
        and type(Grid.config.Dim) == "table" and Grid.config.Dim.ObserverPanel == false then
        return false
    end
    return true
end
function Ob.Destroy()
    if type(DeleteControl) ~= "function" then
        Ob.rows = {}
        builtRows = 0
        styleOf = {}
        stateShown = {}
        hintBuilt = false
        return false
    end
    WithScreenFrame(function()
        local i
        for i = 1, MAX_ROWS do
            local name = NAME_ROW .. tostring(i)
            if Exists(name) then MCF_Invoke(DeleteControl, ROOT, name) end
            name = NAME_STATE .. tostring(i)
            if Exists(name) then MCF_Invoke(DeleteControl, ROOT, name) end
        end
        if Exists(NAME_TITLE) then MCF_Invoke(DeleteControl, ROOT, NAME_TITLE) end
        if Exists(NAME_FOOT) then MCF_Invoke(DeleteControl, ROOT, NAME_FOOT) end
        if Exists(NAME_STATUS) then MCF_Invoke(DeleteControl, ROOT, NAME_STATUS) end
        if Exists(NAME_HINT) then MCF_Invoke(DeleteControl, ROOT, NAME_HINT) end
    end)
    Ob.rows = {}
    Ob.scroll = 1
    builtRows = 0
    builtAt = -100000
    styleOf = {}
    stateShown = {}
    hintBuilt = false
    revSeen = nil
    return true
end
-- 行名（ASCII）：选中标记 + 序号 + 维度注册名，窄接口直接写
local function RowName(entry, selected)
    local mark = selected and ">" or " "
    return string.format("%s [%d] %s", mark, entry.index, tostring(entry.name or "?"))
end
-- 状态列词条：当前 > 已禁用 > 未生成 > 可切换（宽词条 key + ASCII 兜底）
local function StateOf(entry)
    if entry.current == true then return "dim_obs_state_current", "current" end
    if entry.blocked == true then return "dim_obs_state_off", "disabled" end
    if entry.generated ~= true then return "dim_obs_state_nogen", "not generated" end
    return "dim_obs_state_ready", "ready"
end
-- 建面板：标题 / 行（名 + 状态两列）/ 操作提示 / 状态行，之后只改文本与样式
function Ob.Build()
    if type(AddTextControl) ~= "function" then return false end
    Ob.Destroy()
    local list = Ob.List()
    local shown = #list
    if shown > MAX_ROWS then shown = MAX_ROWS end
    if shown < 1 then return false end
    local ok = WithScreenFrame(function()
        local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
        MCF_Invoke(AddTextControl, ROOT, NAME_TITLE, TITLE_ASCII, anchor,
            { x = PANEL_X, y = PANEL_Y, z = 0 }, false, "Heading")
        local i
        for i = 1, shown do
            local y = PANEL_Y + TITLE_H + (i - 1) * ROW_H
            MCF_Invoke(AddTextControl, ROOT, NAME_ROW .. tostring(i), "", anchor,
                { x = PANEL_X, y = y, z = 0 }, false, "Normal")
            MCF_Invoke(AddTextControl, ROOT, NAME_STATE .. tostring(i), "", anchor,
                { x = PANEL_X + STATE_DX, y = y, z = 0 }, false, "Normal")
        end
        local footY = PANEL_Y + TITLE_H + shown * ROW_H + FOOT_GAP
        MCF_Invoke(AddTextControl, ROOT, NAME_FOOT, FOOT_ASCII, anchor,
            { x = PANEL_X, y = footY, z = 0 }, false, "Readout")
        MCF_Invoke(AddTextControl, ROOT, NAME_STATUS, "", anchor,
            { x = PANEL_X, y = footY + ROW_H, z = 0 }, false, "Readout")
    end)
    if ok ~= true and Exists(NAME_TITLE) ~= true then return false end
    Ob.rows = list
    builtRows = shown
    builtAt = lastNow
    revSeen = Dim.Revision()
    styleOf = {}
    stateShown = {}
    -- 标题 / 操作提示是静态文案：建好取一次词条即可
    ApplyTip(NAME_TITLE, "dim_obs_title", TITLE_ASCII)
    ApplyTip(NAME_FOOT, "dim_obs_foot", FOOT_ASCII)
    return Ob.Paint()
end
-- 刷文本：行名 / 状态列 / 状态行；选中项高亮、不可用的项弱化；窗口跟着光标滚动
function Ob.Paint()
    if Ob.panelOpen ~= true then return false end
    local list = Ob.List()
    local total = #list
    local current = Dim.LocalIndex()
    local shown = total
    if shown > MAX_ROWS then shown = MAX_ROWS end
    if shown < 1 then return false end
    if builtRows ~= shown then return Ob.Build() end
    if Ob.cursor < 1 then Ob.cursor = 1 end
    if Ob.cursor > total then Ob.cursor = total end
    local scroll = math.floor(tonumber(Ob.scroll) or 1)
    local maxScroll = total - shown + 1
    if maxScroll < 1 then maxScroll = 1 end
    if scroll > maxScroll then scroll = maxScroll end
    if scroll < 1 then scroll = 1 end
    if Ob.cursor < scroll then scroll = Ob.cursor end
    if Ob.cursor > scroll + shown - 1 then scroll = Ob.cursor - shown + 1 end
    Ob.scroll = scroll
    local i
    for i = 1, shown do
        local at = scroll + i - 1
        local entry = list[at]
        if entry ~= nil then
            entry.current = (entry.index == current)
            local name = NAME_ROW .. tostring(i)
            local stateName = NAME_STATE .. tostring(i)
            SetText(name, RowName(entry, at == Ob.cursor))
            local key, ascii = StateOf(entry)
            if stateShown[i] ~= key then
                ApplyTip(stateName, key, ascii)
                stateShown[i] = key
            end
            local style = "Normal"
            if at == Ob.cursor then
                style = "Highlight"
            elseif entry.usable ~= true then
                style = "Fine"
            end
            SetStyle(name, style)
            SetStyle(stateName, style)
        end
    end
    local status = ""
    if total > shown then
        status = tostring(scroll) .. "-" .. tostring(scroll + shown - 1)
            .. "/" .. tostring(total)
    end
    if Ob.note ~= nil and Ob.note ~= "" then
        status = (status ~= "" and (status .. "  |  ") or "") .. Ob.note
    end
    SetText(NAME_STATUS, status)
    Ob.rows = list
    revSeen = Dim.Revision()
    return true
end
function Ob.Open()
    if Ob.IsObserver() ~= true then
        Log("panel refused: local player is not an observer")
        return false
    end
    if PanelEnabled() ~= true then
        Log("panel refused: disabled by config")
        return false
    end
    Ob.panelOpen = true
    wantBuild = true
    wantDestroy = false
    Ob.cursor = 1
    Ob.scroll = 1
    Ob.note = ""
    local list = Ob.List()
    local i
    for i = 1, #list do
        if list[i].current == true then Ob.cursor = i break end
    end
    Log("panel open")
    return true
end
function Ob.Close(reason)
    if Ob.panelOpen ~= true and wantBuild ~= true then return false end
    Ob.panelOpen = false
    wantBuild = false
    wantDestroy = true
    Log("panel close" .. (reason ~= nil and (": " .. tostring(reason)) or ""))
    return true
end
function Ob.Toggle()
    if Ob.panelOpen == true then return Ob.Close("toggle") end
    return Ob.Open()
end
-- 面板自己的行表（未裁剪）：确认 / 数字键都按它取索引
local function Rows()
    if #Ob.rows == 0 then Ob.rows = Ob.List() end
    return Ob.rows
end
-- 面板里的确认：目标不可用时只回执，不排队
function Ob.Confirm()
    local list = Rows()
    local entry = list[Ob.cursor]
    if type(entry) ~= "table" then return false end
    Ob.Switch(entry.index, "panel")
    return true
end
-- 面板按键：开关热键 + 面板打开时的模态选择
function Ob.OnKey(key, down)
    if type(key) ~= "string" then return false end
    if down ~= true then return false end
    local KB = (type(Grid) == "table") and Grid.Keybinds or nil
    if type(KB) ~= "table" or type(KB.Match) ~= "function" then return false end
    if KB.Match("dim_obs_panel", key, down) then
        return Ob.Toggle() == true
    end
    if KB.Match("dim_obs_next", key, down) then
        if Ob.IsObserver() ~= true then return false end
        Ob.Cycle(1)
        return true
    end
    if KB.Match("dim_obs_prev", key, down) then
        if Ob.IsObserver() ~= true then return false end
        Ob.Cycle(-1)
        return true
    end
    if Ob.panelOpen ~= true then return false end
-- 修饰键的按下 / 抬起必须继续往下走：人物模块与输入模块要靠它记状态
    if type(KB.ModifierToken) == "function" and KB.ModifierToken(key) ~= nil then
        return false
    end
    local k = NavKey(key)
    if k == "up" or k == "down" or k == "left" or k == "right" then
        local list = Rows()
        local total = #list
        local delta = 1
        if k == "up" or k == "left" then delta = -1 end
-- 光标走全量下标，窗口由 Paint 跟着光标滚
        Ob.cursor = Ob.cursor + delta
        if Ob.cursor < 1 then Ob.cursor = total end
        if Ob.cursor > total then Ob.cursor = 1 end
        if Ob.cursor < 1 then Ob.cursor = 1 end
        Ob.Paint()
        return true
    end
    if k == "enter" then
        Ob.Confirm()
        return true
    end
    if k == "back" then
        Ob.Close("key")
        return true
    end
    if k == "esc" then
-- Esc 同时归引擎的暂停菜单：面板关掉，但这个键不吞
        Ob.Close("key")
        return false
    end
    local digit = string.match(k, "^%d$") or string.match(k, "^key(%d)$")
        or string.match(k, "^dik(%d)$")
    if digit ~= nil then
        local index = tonumber(digit)
        if index == 0 then index = 10 end
        local list = Rows()
        if index <= #list then
            Ob.cursor = index
            Ob.Confirm()
        end
        return true
    end
-- 面板开着时是模态：主键一律吃掉，避免顺带移动 / 挖方块。鼠标键不拦。
    if string.sub(k, 1, 5) == "mouse" then return false end
    return true
end
-- 组合键补判路径（修饰键比主键晚到）用动作 id 触发
function Ob.Action(id)
    if id == "dim_obs_panel" then return Ob.Toggle() == true end
    if Ob.IsObserver() ~= true then return false end
    if id == "dim_obs_next" then
        Ob.Cycle(1)
        return true
    end
    if id == "dim_obs_prev" then
        Ob.Cycle(-1)
        return true
    end
    return false
end
-- 常驻打开提示：本机是旁观者且面板关着时挂在屏幕左上角，告诉玩家 Alt+O 能开面板；
-- 面板一开就撤（面板标题就在同一区域），不是旁观者也不占屏幕。控件由物理帧维护。
local function HintFrame(observer, now)
    local want = observer == true and Ob.panelOpen ~= true
        and PanelEnabled() == true and type(AddTextControl) == "function"
    if want ~= true then
        if hintBuilt == true and type(DeleteControl) == "function" then
            WithScreenFrame(function()
                if Exists(NAME_HINT) then MCF_Invoke(DeleteControl, ROOT, NAME_HINT) end
            end)
        end
        hintBuilt = false
        return false
    end
    if hintBuilt == true and now - hintCheckAt < 25 then return true end
    hintCheckAt = now
-- 控件被引擎清掉（换局 / 切场景）就重建；每秒只探一次存在性，不逐帧打扰引擎
    if hintBuilt == true and Exists(NAME_HINT) == true then return true end
    WithScreenFrame(function()
        if Exists(NAME_HINT) then MCF_Invoke(DeleteControl, ROOT, NAME_HINT) end
        local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
        MCF_Invoke(AddTextControl, ROOT, NAME_HINT, HINT_ASCII, anchor,
            { x = HINT_X, y = HINT_Y, z = 0 }, false, "Readout")
    end)
    ApplyTip(NAME_HINT, "dim_obs_hint_open", HINT_ASCII)
    hintBuilt = true
    return true
end
-- 物理帧：控件的建 / 拆都在这里做（事件回调里不动控件）
function Ob.Frame(frame)
    local now = math.floor(tonumber(frame) or 0)
-- 换局后帧号从 0 重新计数：上一次算出的刷新时刻要作废，否则面板会停更一阵
    if now + 1 < lastNow then refreshAt = 0 end
    lastNow = now
    if wantDestroy == true and Ob.panelOpen ~= true then
        wantDestroy = false
        Ob.Destroy()
    end
    local built = false
    if Ob.panelOpen == true and wantBuild == true then
        wantBuild = false
        if Ob.Build() ~= true then
            Ob.panelOpen = false
            Log("panel build failed")
        else
            built = true
        end
    end
-- 引擎换局会自己清控件：只在没建控件的帧里判，否则刚建好的面板会被判成丢了
    if built ~= true and Ob.panelOpen == true and (now - builtAt) >= 2
        and Exists(NAME_TITLE) ~= true then
        Ob.panelOpen = false
        wantBuild = false
        builtRows = 0
        builtAt = -100000
        Log("panel controls are gone, state cleared")
    end
    local observer = Ob.IsObserver()
    HintFrame(observer, now)
    if observer ~= true then
        if Ob.panelOpen == true then Ob.Close("not_observer") end
        if Ob.movedView == true and Dim.LocalIndex() ~= Dim.OVERWORLD then
            if Dim.Switch ~= nil and type(Dim.Switch.RequestView) == "function" then
                MCF_Invoke(Dim.Switch.RequestView, Dim.OVERWORLD)
                Log("view restored to overworld after leaving observer")
            end
        end
        Ob.movedView = false
        Ob.note = ""
        return false
    end
    if Ob.panelOpen ~= true then return false end
    if now < refreshAt and Dim.Revision() == revSeen then return true end
    refreshAt = now + REFRESH_FRAMES
    local list = Ob.List()
    local shown = #list
    if shown > MAX_ROWS then shown = MAX_ROWS end
    if shown ~= builtRows or Dim.Revision() ~= revSeen then
        return Ob.Build()
    end
    return Ob.Paint()
end
-- 换局 / 离开对局：状态与控件一起丢掉（控件已由引擎清理时只清状态）
function Ob.Reset()
    Ob.panelOpen = false
    wantBuild = false
    wantDestroy = false
    Ob.rows = {}
    Ob.cursor = 1
    Ob.scroll = 1
    Ob.note = ""
    Ob.movedView = false
    builtRows = 0
    builtAt = -100000
    styleOf = {}
    stateShown = {}
    hintBuilt = false
    hintCheckAt = 0
    revSeen = nil
    refreshAt = 0
    lastNow = 0
    return Ob.Destroy()
end
return Ob
