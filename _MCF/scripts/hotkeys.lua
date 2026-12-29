-- grid/hotkeys.lua —— 快捷键一览（屏幕按钮 + 面板）
-- 每一行的键位格本身就是按钮：单击进入改键等待态，双击恢复该行默认。
Grid.Hotkeys = {}
local HK = Grid.Hotkeys
local Util = Grid.Utils
local Lines = Grid.Lines
HK.FRAME_SCREEN = 0
HK.ROOT = "mcf_hotkeys_root"
HK.CLOSE_TOP = "mcf_hotkeys_close_top"
HK.PAGE = "mcf_hotkeys_page"
HK.page = 1
HK.RESET_ALL = "mcf_hotkeys_reset_all"
HK.HINT = "mcf_hotkeys_hint"
HK.KEY_PREFIX = "mcf_hotkeys_key_"
HK.TEXT_PREFIX = "mcf_hotkeys_text_"
HK.STATE_PREFIX = "mcf_hotkeys_state_"
HK.TAG_PREFIX = "mcf_hotkeys_tag_"
-- 奔跑模式的两个分段按钮（按下切换 / 按住奔跑），选中项高亮
HK.RUN_MODE_TOGGLE = "mcf_hotkeys_run_toggle"
HK.RUN_MODE_HOLD = "mcf_hotkeys_run_hold"
-- 面板居中显示：不再挂屏幕角落，Build 里按实测屏幕尺寸算原点
HK.PANEL_MIN_W = 380
HK.MAX_PANEL_W = 1180
HK.ROW_H = 20
HK.KEY_BTN_H = 16
-- 键位格左右内边距 / 最小宽度（单字符键也不会缩成一点）
HK.KEY_PAD = 10
HK.KEY_MIN_W = 56
HK.HINT_LINES = 1
HK.REFRESH_FRAMES = 20
HK.RESET_W = 104
HK.RUN_MODE_W = 92
HK.visible = false
HK.built = false
HK.frameTick = 0
-- 当前建出来的控件名（关闭时按这张表逐个删，不误删别人的控件）
local names = {}
-- 多语言取词：有词表就用词表，否则用这里给的中文默认值
local function T(key, default)
    if type(key) ~= "string" then return default end
    if MCF_Language ~= nil and type(MCF_Language.GetOr) == "function" then
        local ok, value = MCF_Invoke(MCF_Language.GetOr, key, nil)
        if ok and type(value) == "string" then return value end
    end
    return default
end
-- 行文本：词表里有就用词表，否则用这里的中文默认值
local function RowText(row)
    if type(row) ~= "table" then return "" end
    return T("hotkeys_row_" .. tostring(row.id or "x"), row.text or "")
end
-- 状态列配色
local STATE_COLOUR = {
    on = { r = 130, g = 225, b = 150, a = 255 },
    off = { r = 240, g = 130, b = 120, a = 255 },
    warn = { r = 235, g = 195, b = 110, a = 255 },
}
local KEY_COLOUR = { r = 255, g = 226, b = 140, a = 255 }
local KEY_ACTIVE_COLOUR = { r = 255, g = 170, b = 60, a = 255 }
-- 快捷键表
-- 行字段：
--   action = keybinds.lua 里的动作 id
--   kind   = "always" 常开 / "debug" 需调试权限 / "player" 需要操控人物
HK.SECTIONS = {
    {
        titleKey = "hotkeys_section_world",
        title = "世界 / 网格",
        rows = {
            { id = "grid_lines", action = "grid_lines", text = "网格线显示", kind = "debug" },
            { id = "grid_nearby", action = "grid_nearby", text = "鼠标附近网格渐隐", kind = "always" },
            { id = "hud", action = "hud", text = "世界读数面板（调试信息，默认 Ctrl+F）", kind = "always" },
            { id = "mine", action = "mine", text = "挖掘方块（按住）", kind = "always" },
            { id = "chain_mine", action = "chain_mine", text = "连锁破坏（按住 F 白框预览，挖碎目标后连锁）", kind = "always" },
            { id = "spawn_animal", action = "spawn_animal", text = "生成动物（鼠标 X 位置，随机一种）", kind = "always" },
            { id = "place", action = "place", text = "放置方块 / 打开工作站", kind = "always" },
            { id = "select", action = "select", text = "选区模式", kind = "always" },
            { id = "terrain", action = "terrain", text = "地形调试绘制", kind = "debug" },
            { id = "xray", action = "xray", text = "矿物透视模式循环", kind = "debug" },
            { id = "jei_cheat", action = "jei_cheat", text = "JEI 作弊模式开关（左键拿物品）", kind = "debug" },
            { id = "dump", action = "dump", text = "全图方块快照写日志", kind = "debug" },
            { id = "rules", action = "rules", text = "关闭 / 开启胜利检查", kind = "debug" },
            { id = "night_light", action = "night_light", text = "黑夜调试光开关（2 格范围）", kind = "always" },
            { id = "night_debug", action = "night_debug", text = "快速进入黑夜调试（跳到 21:00 / 12:00）", kind = "debug" },
            { id = "hotkeys_open", action = "hotkeys_open", text = "打开 / 关闭本面板", kind = "always" },
        },
    },
    {
        titleKey = "hotkeys_section_player",
        title = "角色",
        rows = {
            { id = "jump", action = "jump", text = "跳跃", kind = "player" },
            { id = "crouch", action = "crouch", text = "下蹲 / 下潜", kind = "player" },
            { id = "move_left", action = "move_left", text = "向左移动（操控中）/ 观战切人", kind = "always" },
            { id = "move_right", action = "move_right", text = "向右移动（操控中）/ 观战切人", kind = "always" },
            { id = "sprint", action = "sprint", text = "切换奔跑（按下 Shift / Ctrl）", kind = "player" },
            { id = "run_mode", action = "run_mode", text = "奔跑模式（按下切换 / 按住奔跑）", kind = "always" },
            { id = "bloodmoon_shop", action = "bloodmoon_shop", text = "血月筑城：打开 / 关闭补给站", kind = "always" },
            { id = "attack", action = "attack", text = "攻击", kind = "player" },
            { id = "eat", action = "eat", text = "进食", kind = "player" },
            { id = "shield", action = "shield", text = "举盾 / 收盾（右键切换）", kind = "player" },
            { id = "zoom", action = "zoom", text = "镜头缩放", kind = "player" },
            { id = "wheel_mode", action = "wheel_mode", text = "滚轮：缩放 / 选格", kind = "player" },
            { id = "hotbar", action = "hotbar", text = "快捷栏切换 / 工作站翻页", kind = "always" },
            { id = "bag", action = "bag", text = "背包", kind = "player" },
            { id = "drop", action = "drop", text = "丢弃物品（Ctrl = 整叠）", kind = "player" },
            { id = "skin", action = "skin", text = "皮肤面板", kind = "player" },
            { id = "camlock", action = "camlock", text = "锁定 / 解锁游戏操控（默认锁定）", kind = "player" },
            { id = "dummy", action = "dummy", text = "测试假人（生成/移除）", kind = "debug" },
            { id = "suicide", action = "suicide", text = "自杀", kind = "player" },
        },
    },
    {
        titleKey = "hotkeys_section_bm_debug",
        title = "血月筑城调试",
        rows = {
            { id = "bm_debug_gold", action = "bm_debug_gold", text = "血月调试：增加夜烬", kind = "debug" },
            { id = "bm_debug_phase", action = "bm_debug_phase", text = "血月调试：跳过当前阶段", kind = "debug" },
            { id = "bm_debug_bloodmoon", action = "bm_debug_bloodmoon", text = "血月调试：强制进入血月夜", kind = "debug" },
            { id = "bm_debug_clear", action = "bm_debug_clear", text = "血月调试：清空本夜敌人", kind = "debug" },
            { id = "bm_debug_boss", action = "bm_debug_boss", text = "血月调试：召唤血月指挥官", kind = "debug" },
            { id = "bm_debug_max", action = "bm_debug_max", text = "血月调试：补给站升满并推送增益", kind = "debug" },
            { id = "bm_debug_day_dec", action = "bm_debug_day_dec", text = "血月调试：天数 -1", kind = "debug" },
            { id = "bm_debug_day_inc", action = "bm_debug_day_inc", text = "血月调试：天数 +1", kind = "debug" },
            { id = "bm_debug_speed", action = "bm_debug_speed", text = "血月调试：时间流速 5 倍开关", kind = "debug" },
        },
    },
}
-- 正在等待玩家按键的动作 id（nil = 不在捕获态）
HK.capturing = nil
-- 上一次改键的结果提示（nil = 无）
--   { kind = "bound",    action =, text = }
--   { kind = "swapped",  action =, other =, text =, prev = }
--   { kind = "stolen",   action =, other =, text = }
--   { kind = "cancelled" } / { kind = "reset", action = }
--   { kind = "denied",   action =, code =, other =, text = }
HK.captureNote = nil
-- 动作 id -> 键位格按钮控件名（Build 时填）
-- 等待态要就地改这一格，不能重建面板 —— 重建会删掉正在回调链上的控件
HK.KeyButtonOf = {}
-- 状态列文本缓存：文本没变就不下发 SetControlText（每次下发都会重排父节点布局）
local stateCache = {}
-- 键位格的统一宽度（Build 时算一次；改键后变宽就标记延迟重建）
HK.KeyCellW = HK.KEY_MIN_W
-- 键位格显示的绑定文字：替换行 "Ctrl+G"，追加行 "左键 + K"
function HK.KeyLabelOf(row)
    if type(row) ~= "table" or row.action == nil then return "—" end
    local KB = Grid.Keybinds
    local chips = nil
    if KB ~= nil and type(KB.ChipsOf) == "function" then
        local ok, list = MCF_Invoke(KB.ChipsOf, row.action)
        if ok and type(list) == "table" then chips = list end
    end
    if chips == nil or #chips == 0 then return T("hotkeys_unbound", "未绑定") end
    local out = ""
    for i = 1, #chips do
        local piece = tostring(chips[i])
        if piece == "/" then
            out = out .. " + "
        elseif out == "" then
            out = piece
        elseif string.sub(out, -1) == " " then
            out = out .. piece
        else
            out = out .. "+" .. piece
        end
    end
    return out
end
-- 动作 id -> 行定义
function HK.RowOfAction(actionId)
    for s = 1, #HK.SECTIONS do
        local rows = HK.SECTIONS[s].rows
        for i = 1, #rows do
            if rows[i].action == actionId then return rows[i] end
        end
    end
    return nil
end
-- 这一行的动作在绑定表里存不存在
function HK.IsFixed(row)
    if type(row) ~= "table" or row.action == nil then return true end
    local KB = Grid.Keybinds
    if KB == nil or type(KB.SPEC) ~= "table" then return true end
    return KB.SPEC[row.action] == nil
end
-- 这一行当前是不是"未绑定"
-- 追加行永远不算未绑定：没有附加键是常态，原生键一直在
function HK.IsUnbound(row)
    if type(row) ~= "table" or row.action == nil then return false end
    local KB = Grid.Keybinds
    if KB == nil or type(KB.SPEC) ~= "table" then return false end
    local spec = KB.SPEC[row.action]
    if type(spec) ~= "table" or spec.mode == KB.MODE_APPEND then return false end
    if type(KB.BindingOf) ~= "function" then return false end
    local ok, text = MCF_Invoke(KB.BindingOf, row.action)
    return ok and type(text) == "string" and text == ""
end
-- 文本宽度估算
-- 引擎没有"量文字"的接口，按 UTF-8 字节数估：ASCII 7px / 2 字节 9px /
-- 3 字节（中日文）13px / 4 字节（emoji 等）14px。误差 ±5%，够用来排版。
function HK.TextWidth(text)
    if type(text) ~= "string" then return 0 end
    local w, i, n = 0, 1, #text
    while i <= n do
        local b = string.byte(text, i)
        if b == nil then break end
        if b >= 0xF0 then
            w = w + 14
            i = i + 4
        elseif b >= 0xE0 then
            w = w + 13
            i = i + 3
        elseif b >= 0xC0 then
            w = w + 9
            i = i + 2
        else
            w = w + 7
            i = i + 1
        end
    end
    return w
end
-- 按宽度把长文本折成多行（返回字符串数组）
function HK.WrapText(text, maxWidth)
    local lines = {}
    if type(text) ~= "string" or text == "" then return lines end
    if maxWidth == nil or maxWidth < 40 then maxWidth = 40 end
    local current, currentW = "", 0
    local i, n = 1, #text
    while i <= n do
        local b = string.byte(text, i)
        local len = 1
        local charW = 7
        if b >= 0xF0 then len, charW = 4, 14
        elseif b >= 0xE0 then len, charW = 3, 13
        elseif b >= 0xC0 then len, charW = 2, 9 end
        local piece = string.sub(text, i, i + len - 1)
        if currentW + charW > maxWidth and current ~= "" then
            lines[#lines + 1] = current
            current, currentW = piece, charW
        else
            current = current .. piece
            currentW = currentW + charW
        end
        i = i + len
    end
    if current ~= "" then lines[#lines + 1] = current end
    return lines
end
-- 状态列分隔符：中文用全角冒号，其它语言用半角冒号加空格
local function OffSeparator()
    if MCF_Language ~= nil and MCF_Language.current == "Chinese" then return "：" end
    return ": "
end
-- 编辑器 / 回放里脚本本身被禁用
local function EditorOn()
    if type(McfScriptDisabled) == "function" then
        local ok, disabled = MCF_Invoke(McfScriptDisabled)
        return ok and disabled == true
    end
    return false
end
-- 调试快捷键可用性：Skirmish / Sandbox，或多人局激活了 3776674378
local function DebugKeysOk()
    if Grid.Input ~= nil and type(Grid.Input.DebugKeysAllowed) == "function" then
        local ok, allowed = MCF_Invoke(Grid.Input.DebugKeysAllowed)
        return ok and allowed == true
    end
    return false
end
-- 问角色模组：现在有没有操控人物 / 调试键开没开
local function PlayerInfo()
    if type(MCF_CallScript) ~= "function" then return nil end
    local team = -1
    if type(TEAM_ANY) == "number" then team = TEAM_ANY end
    local ok, info = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), team,
        "mcf_players_hotkey_state", {})
    if ok and type(info) == "table" then return info end
    return nil
end
-- 某一行的启用状态：true 或 false + 原因
function HK.StateOf(row, info)
    if EditorOn() then return false, T("hotkeys_off_editor", "编辑器") end
    if row.id == "rules" and Grid.Input ~= nil
        and type(Grid.Input.RulesAllowed) == "function" then
        local okAllow, allowed = MCF_Invoke(Grid.Input.RulesAllowed)
        if okAllow and allowed == true then return true end
        return false, T("hotkeys_off_debug", "需要调试权限")
    end
    local kind = row.kind or "always"
    if kind == "debug" then
        if not DebugKeysOk() then
            return false, T("hotkeys_off_debug", "需要调试权限")
        end
        return true
    elseif kind == "player" then
        if info == nil then
            return false, T("hotkeys_off_no_module", "无角色模组")
        end
        if info.controlled ~= true then
            return false, T("hotkeys_off_no_actor", "未操控人物")
        end
        return true
    end
    return true
end
-- 这一行的状态列文本 + 配色类别
local function StateTextOf(row, info)
    local enabled, reason = HK.StateOf(row, info)
    if not enabled then
        return T("hotkeys_off", "禁用") .. OffSeparator() .. tostring(reason), "off"
    end
    if HK.IsUnbound(row) then return T("hotkeys_unbound", "未绑定"), "warn" end
    return T("hotkeys_on", "启用"), "on"
end
-- 控件：建 / 删
local function TryDelete(name)
    if type(DeleteControl) ~= "function" then return end
    MCF_Invoke(DeleteControl, "", name)
end
local function Remember(name)
    names[#names + 1] = name
    return name
end
local function NewText(name, text, x, y, style, colour)
    if type(AddTextControl) ~= "function" then return nil end
-- z=1：文字压在背板（z=0）之上
    local ok = MCF_Invoke(AddTextControl, HK.ROOT, name, text,
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 1 }, false, style or "Normal")
    if ok == false then return nil end
    if colour ~= nil and type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, HK.ROOT, name, Lines.MakeColour(colour))
    end
    Remember(name)
    return name
end
local function DeletePanel()
    if type(DeleteControl) ~= "function" then return end
    Util.WithControlFrame(HK.FRAME_SCREEN, function()
        for i = #names, 1, -1 do
            TryDelete(names[i])
        end
    end)
    names = {}
    HK.KeyButtonOf = {}
    stateCache = {}
    HK.built = false
    HK.visible = false
end
-- 排版：每次打开面板算一次
function HK.Layout(screenW, screenH)
    local info = PlayerInfo()
    local KEY_X = 14       -- 列左内边距
    local KEY_GAP = 12     -- 键位格 -> 说明列
    local STATE_GAP = 12   -- 说明列 -> 状态列
    local RIGHT_PAD = 14
    local MAX_TEXT_W = 260 -- 说明列最宽（超出折行）
    local TOP_Y = 64       -- 正文第一行的 y（标题 14 / 小标题 = 行 y - 22）
    local maxKeyW, maxTextW, maxStateW = HK.KEY_MIN_W, 0, 0
    -- 逐行先算好键位文字，后面建控件直接复用（避免两遍取词不一致）
    local labelOf = {}
    for s = 1, #HK.SECTIONS do
        local rows = HK.SECTIONS[s].rows
        for i = 1, #rows do
            local row = rows[i]
            local suffix = tostring(s) .. "_" .. tostring(i)
            local label = HK.KeyLabelOf(row)
            labelOf[suffix] = label
            local kw = HK.TextWidth(label) + HK.KEY_PAD * 2
            if kw > maxKeyW then maxKeyW = kw end
            local st = StateTextOf(row, info)
            local sw = HK.TextWidth(st)
            local tw = HK.TextWidth(RowText(row))
            if tw > MAX_TEXT_W then tw = MAX_TEXT_W end
            if sw > maxStateW then maxStateW = sw end
            if tw > maxTextW then maxTextW = tw end
        end
    end
-- 说明列给一个下限：太窄的话长状态文本会把列挤成一团
    if maxTextW < 140 then maxTextW = 140 end
    local colW = KEY_X + maxKeyW + KEY_GAP + maxTextW + STATE_GAP + maxStateW + RIGHT_PAD
-- 两列放得下就两列，放不下就一列
    local columns = 1
    local available = math.min(HK.MAX_PANEL_W, (screenW or 1600) - 16)
    if #HK.SECTIONS > 1 and colW * 2 <= available then columns = 2 end
    local panelW = colW * columns
    if panelW < HK.PANEL_MIN_W then panelW = HK.PANEL_MIN_W end
    local layout = {
        panelW = panelW,
        columns = {},
        keyW = maxKeyW,
        textW = maxTextW,
        stateW = maxStateW,
        colW = colW,
        labels = labelOf,
    }
    local pages = {}
    local function column(page, c)
        if not pages[page] then pages[page] = {} end
        if not pages[page][c] then pages[page][c] = { rows = {}, tags = {}, y = TOP_Y } end
        return pages[page][c]
    end
    local bottom = (screenH or 900) - 16 - (10 + HK.HINT_LINES * 15 + 8 + 28 + 26 + 10)
    local lastPage = {}
    local colIndex = 1
    for s = 1, #HK.SECTIONS do
        local sec = HK.SECTIONS[s]
        local page = lastPage[colIndex] or 1
        local col = column(page, colIndex)
        local x0 = (colIndex - 1) * (panelW / columns)
        local title = T(sec.titleKey, sec.title)
        if #col.rows > 0 then col.y = col.y + 22 end
        for i = 1, #sec.rows do
            local row = sec.rows[i]
            local suffix = tostring(s) .. "_" .. tostring(i)
            local lines = HK.WrapText(RowText(row), maxTextW)
            if #lines == 0 then lines = { "" } end
            local rowHeight = math.max(1, #lines) * HK.ROW_H
            local heading = i == 1
            if #col.rows > 0 and col.y + rowHeight > bottom then
                page = page + 1
                col = column(page, colIndex)
                heading = true
            end
            if heading then col.tags[#col.tags + 1] = { text = title, x = x0 + KEY_X, y = col.y - 22 } end
            local stateText, stateKind = StateTextOf(row, info)
            local textX = x0 + KEY_X + maxKeyW + KEY_GAP
            local stateX = textX + maxTextW + STATE_GAP
            col.rows[#col.rows + 1] = {
                suffix = suffix,
                action = row.action,
                x = x0 + KEY_X,
                y = col.y,
                label = labelOf[suffix],
                lines = lines,
                textX = textX,
                stateX = stateX,
                stateText = stateText,
                stateKind = stateKind,
            }
            col.y = col.y + rowHeight
        end
        lastPage[colIndex] = page
        colIndex = colIndex % columns + 1
    end
    layout.pages = #pages
    HK.page = math.max(1, math.min(HK.page, layout.pages))
    for c = 1, columns do layout.columns[c] = column(HK.page, c) end
    local contentH = TOP_Y
    for c = 1, columns do
        if layout.columns[c].y > contentH then contentH = layout.columns[c].y end
    end
-- 底部只有一条提示行 + 一行按钮
    layout.hintX = KEY_X
    layout.hintY = contentH + 10
    layout.hintW = panelW - KEY_X * 2
    layout.buttonsY = layout.hintY + HK.HINT_LINES * 15 + 8
-- 分段按钮占一行，位置在"恢复默认 / 关闭"那行之上
    layout.runModeY = layout.buttonsY + 28
    layout.panelH = layout.runModeY + 26 + 10
    HK.KeyCellW = maxKeyW
    HK.currentLayout = layout
    return layout
end
function HK.Build()
    if HK.built then return end
    if type(AddSpriteControl) ~= "function" or type(AddTextControl) ~= "function" then return end
-- 面板居中：按实测屏幕尺寸算原点（探针没就绪时 MCF_ScreenSize 退回估算值）
    local screenW, screenH = 1600, 900
    if type(MCF_ScreenSize) == "function" then
        local okScreen, sw, sh = pcall(MCF_ScreenSize)
        if okScreen and tonumber(sw) ~= nil and tonumber(sh) ~= nil then
            screenW, screenH = math.floor(sw), math.floor(sh)
        end
    end
    local layout = HK.Layout(screenW, screenH)
    local panelW = layout.panelW
    local panelX = math.floor((screenW - panelW) / 2)
    local panelY = math.floor((screenH - layout.panelH) / 2)
    if panelX < 8 then panelX = 8 end
    if panelY < 8 then panelY = 8 end
    Util.WithControlFrame(HK.FRAME_SCREEN, function()
-- 背板（白色贴图 + 深色着色）
        MCF_Invoke(AddSpriteControl, "", HK.ROOT, "MCF_GRID_TEX",
            ANCHOR_TOP_LEFT or 0, { x = panelW, y = layout.panelH, z = 0 },
            { x = panelX, y = panelY, z = 0 }, false)
        if type(SetControlColour) == "function" then
            MCF_Invoke(SetControlColour, "", HK.ROOT, Lines.MakeColour({ r = 18, g = 20, b = 26, a = 235 }))
        end
        Remember(HK.ROOT)
        NewText(HK.ROOT .. "_title", T("hotkeys_title", "快捷键一览"),
            16, 14, "Normal", Lines.MakeColour({ r = 255, g = 232, b = 150, a = 255 }))
        MCF_AddPanelClose(HK.ROOT, HK.CLOSE_TOP, 0, 6, panelW - 8, 2, 4)
        Remember(HK.CLOSE_TOP)
        for c = 1, #layout.columns do
            local col = layout.columns[c]
            for t = 1, #col.tags do
                local tag = col.tags[t]
                NewText(HK.TAG_PREFIX .. tostring(c) .. "_" .. tostring(t), tag.text, tag.x, tag.y, "Fine",
                    Lines.MakeColour({ r = 150, g = 205, b = 255, a = 255 }))
            end
            for r = 1, #col.rows do
                local row = col.rows[r]
-- 键位格：本身是可点击按钮，点它就开始改这一行的键
                if row.action ~= nil and type(AddTextButtonControl) == "function" then
                    local btn = HK.KEY_PREFIX .. row.suffix
                    MCF_Invoke(AddTextButtonControl, HK.ROOT, btn, row.label,
                        ANCHOR_TOP_LEFT or 0, { x = row.x, y = row.y - 2, z = 2 }, false, "Fine")
                    if type(SetControlSize) == "function" then
                        MCF_Invoke(SetControlSize, HK.ROOT, btn,
                            { x = layout.keyW, y = HK.KEY_BTN_H, z = 0 })
                    end
                    MCF_Invoke(SetControlColour, HK.ROOT, btn, Lines.MakeColour(KEY_COLOUR))
                    Remember(btn)
                    HK.KeyButtonOf[row.action] = btn
                end
                for i = 1, #row.lines do
                    NewText(HK.TEXT_PREFIX .. row.suffix .. "_" .. tostring(i), row.lines[i],
                        row.textX, row.y + (i - 1) * HK.ROW_H, "Readout",
                        Lines.MakeColour({ r = 232, g = 232, b = 238, a = 255 }))
                end
                NewText(HK.STATE_PREFIX .. row.suffix, row.stateText, row.stateX, row.y, "Fine",
                    Lines.MakeColour(STATE_COLOUR[row.stateKind] or STATE_COLOUR.on))
                stateCache[row.suffix] = row.stateText
            end
        end
-- 底部提示行（固定一行高，文本变化不牵动面板尺寸）
        local hintLines = HK.WrapText(HK.HintText(), layout.hintW)
        for i = 1, HK.HINT_LINES do
            NewText(HK.HINT .. "_" .. tostring(i), hintLines[i] or "",
                layout.hintX, layout.hintY + (i - 1) * 15, "Fine",
                Lines.MakeColour({ r = 190, g = 195, b = 205, a = 255 }))
        end
-- 底部按钮：恢复默认（左）；关闭在面板顶部
        MCF_Invoke(AddTextButtonControl, HK.ROOT, HK.RESET_ALL,
            T("hotkeys_reset_all", "恢复默认"),
            ANCHOR_TOP_LEFT or 0, { x = layout.hintX, y = layout.buttonsY, z = 2 }, false, "Normal")
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, HK.ROOT, HK.RESET_ALL,
                { x = HK.RESET_W, y = 22, z = 0 })
        end
        Remember(HK.RESET_ALL)
        if layout.pages > 1 then
            MCF_Invoke(AddTextButtonControl, HK.ROOT, HK.PAGE,
                tostring(HK.page) .. " / " .. tostring(layout.pages) .. "  ›",
                ANCHOR_TOP_LEFT or 0, { x = panelW - 86, y = layout.buttonsY, z = 2 }, false, "Normal")
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, HK.ROOT, HK.PAGE, { x = 72, y = 22, z = 0 })
            end
            Remember(HK.PAGE)
        end
-- 奔跑模式分段按钮：两枚并排在提示行下方，当前模式高亮
        MCF_Invoke(AddTextButtonControl, HK.ROOT, HK.RUN_MODE_TOGGLE,
            T("run_mode_toggle", "按下切换"),
            ANCHOR_TOP_LEFT or 0, { x = layout.hintX, y = layout.runModeY, z = 2 }, false, "Normal")
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, HK.ROOT, HK.RUN_MODE_TOGGLE,
                { x = HK.RUN_MODE_W, y = 22, z = 0 })
        end
        Remember(HK.RUN_MODE_TOGGLE)
        MCF_Invoke(AddTextButtonControl, HK.ROOT, HK.RUN_MODE_HOLD,
            T("run_mode_hold", "按住奔跑"),
            ANCHOR_TOP_LEFT or 0,
            { x = layout.hintX + HK.RUN_MODE_W + 8, y = layout.runModeY, z = 2 }, false, "Normal")
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, HK.ROOT, HK.RUN_MODE_HOLD,
                { x = HK.RUN_MODE_W, y = 22, z = 0 })
        end
        Remember(HK.RUN_MODE_HOLD)
    end)
    HK.built = true
    HK.visible = true
-- 面板可能在等待态里被重建：重建后要把"按键…"重新刷回去
    HK.ApplyCaptureVisuals()
    HK.RefreshRunMode()
end
-- 提示行文本：等待态优先，其次上一次的改键结果
function HK.HintText()
    local note = HK.captureNote
-- 等待中被拒绝：先说明为什么没绑上，再提示换键。顺序不能反 ——
-- 无条件先返回"正在改键…"的话，按到不可用的键时界面毫无变化。
    if HK.capturing ~= nil and type(note) == "table" and note.kind == "denied" then
        local reason = HK.DeniedText(note)
        if reason ~= nil then
            return string.format(
                T("hotkeys_rebind_denied_retry", "%s —— 请换一个键（退格取消）"), reason)
        end
    end
-- 已经按了一下修饰键：提示再按一下（这是修饰键绑定唯一的门槛）
    if HK.capturing ~= nil and type(note) == "table" and note.kind == "modonce" then
        return string.format(
            T("hotkeys_mod_twice", "再按一次 %s 即可绑定"), HK.ModName(note.token))
    end
    if HK.capturing ~= nil then
        return string.format(
            T("hotkeys_rebind_waiting",
                "「%s」请按下新键（退格取消 · Delete 恢复默认）"),
            HK.RowLabelOf(HK.capturing))
    end
    if type(note) == "table" then
        if note.kind == "bound" then
            return string.format(T("hotkeys_rebind_bound", "已绑定：%s = %s"),
                HK.RowLabelOf(note.action), HK.KeyTextOf(note.text))
        end
        if note.kind == "denied" then
            local reason = HK.DeniedText(note)
            if reason ~= nil then return reason end
            return T("hotkeys_rebind_failed", "这个键不能绑定，请换一个")
        end
        if note.kind == "cancelled" then
            return T("hotkeys_rebind_cancelled", "已取消改键")
        end
        if note.kind == "reset" then
            if type(note.action) == "string" then
                return string.format(T("hotkeys_reset_one", "已恢复默认：%s"),
                    HK.RowLabelOf(note.action))
            end
            return T("hotkeys_reset_done", "已恢复默认按键")
        end
    end
    return T("hotkeys_hint_tip", "点键位格改键 · 双击恢复默认")
end
-- "被拒绝"的具体原因文案（nil = 没有可说的）
function HK.DeniedText(note)
    if type(note) ~= "table" then return nil end
    if note.code == "native" then
        return string.format(T("hotkeys_native_denied", "「%s」是「%s」的原生键，改不掉"),
            HK.KeyTextOf(note.text), HK.RowLabelOf(note.other))
    end
    if note.code == "conflict" and type(note.other) == "string" then
        return string.format(T("hotkeys_conflict_denied", "「%s」已被「%s」占用"),
            HK.KeyTextOf(note.text), HK.RowLabelOf(note.other))
    end
    if note.code == "modifier" then
        return T("hotkeys_modifier_only", "只按了修饰键：请再按一个字母 / 数字 / 功能键")
    end
    if note.code == "reserved" then
        return T("hotkeys_reserved_key", "Esc 被游戏的暂停菜单占用，不能用来绑定")
    end
    if note.code == "same" then
        return T("hotkeys_same_key", "已经是这个键了")
    end
    return nil
end
-- 修饰键词（ctrl/shift/alt）-> 给人看的名字
function HK.ModName(token)
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.ChipText) == "function" then
        local ok, text = MCF_Invoke(KB.ChipText, token)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return string.upper(tostring(token or ""))
end
-- 绑定串 -> 给人看的按键文字（"ctrl+shift+k" -> "CTRL+SHIFT+K"）
function HK.KeyTextOf(text)
    if type(text) ~= "string" or text == "" then return "" end
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.DisplayChips) == "function" then
        local ok, chips = MCF_Invoke(KB.DisplayChips, text)
        if ok and type(chips) == "table" and #chips > 0 then
            return table.concat(chips, "+")
        end
    end
    return string.upper(text)
end
-- 动作 id -> 可读行名（提示里用）
function HK.RowLabelOf(actionId)
    local row = HK.RowOfAction(actionId)
    if row ~= nil then return RowText(row) end
    return tostring(actionId or "")
end
-- 只刷新某一行的键位格（改键成功后就地更新，不重建整块面板）
function HK.RefreshKeyCell(actionId)
    if not HK.built or type(SetControlText) ~= "function" then return false end
    local btn = HK.KeyButtonOf[actionId]
    if btn == nil then return false end
    local row = HK.RowOfAction(actionId)
    if row == nil then return false end
    local label = HK.KeyLabelOf(row)
    MCF_Invoke(SetControlText, HK.ROOT, btn, label)
-- 新键名比当前格宽：交给下一显示帧重建，避免在回调链里删控件
    if HK.TextWidth(label) + HK.KEY_PAD * 2 > HK.KeyCellW then
        HK.panelStale = true
    end
    return true
end
-- 面板开着时刷新状态列：文本没变就不下发
function HK.RefreshStates()
    if not HK.built then return end
    local info = PlayerInfo()
    Util.WithControlFrame(HK.FRAME_SCREEN, function()
        for s = 1, #HK.SECTIONS do
            local rows = HK.SECTIONS[s].rows
            for i = 1, #rows do
                local row = rows[i]
                local suffix = tostring(s) .. "_" .. tostring(i)
                local text, kind = StateTextOf(row, info)
                if stateCache[suffix] and stateCache[suffix] ~= text then
                    stateCache[suffix] = text
                    MCF_Invoke(SetControlText, HK.ROOT, HK.STATE_PREFIX .. suffix, text)
                    if type(SetControlColour) == "function" then
                        MCF_Invoke(SetControlColour, HK.ROOT, HK.STATE_PREFIX .. suffix,
                            Lines.MakeColour(STATE_COLOUR[kind] or STATE_COLOUR.on))
                    end
                end
            end
        end
    end)
-- 奔跑模式可能在面板外被 Alt+B 改掉，高亮跟着一起刷
    HK.RefreshRunMode()
end
function HK.Toggle()
    if HK.visible then
-- 面板一关，等待态必须一起收掉，否则下次开面板时按任何键都会被吃掉
        HK.capturing = nil
        HK.captureNote = nil
        HK.ClearModTap()
        DeletePanel()
        return false
    end
    HK.page = 1
    HK.Build()
    return true
end
function HK.Close()
    if not HK.visible then return end
    HK.capturing = nil
    HK.captureNote = nil
    HK.ClearModTap()
    DeletePanel()
end
-- 生命周期
function HK.Load()
    if EditorOn() then return end
-- 绑定表随存档恢复：Load 是本机进入对局后的第一个可靠时机
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.EnsureLoaded) == "function" then
        MCF_Invoke(KB.EnsureLoaded)
    end
-- 预热屏幕尺寸探针：面板居中要用量出的分辨率（下一次调用才读到实测值）
    if type(MCF_ScreenSize) == "function" then
        MCF_Invoke(MCF_ScreenSize)
    end
end
function HK.Unload()
    HK.capturing = nil
    HK.captureNote = nil
    HK.KeyButtonOf = {}
    DeletePanel()
end
function HK.OnUpdate(frame)
    if EditorOn() then return end
-- 双击判定的兜底计时：每显示帧 +1，和下面的节流计数器分开
    -- （frameTick 每 20 帧清零一次，拿它当时间轴会因为回绕出现"永远算双击"）
    HK.tick = (HK.tick or 0) + 1
-- 延迟重建必须放在节流门之前：它可能来自控件回调，下一个显示帧重建才安全
    if HK.panelStale == true and HK.built then
        HK.panelStale = false
        DeletePanel()
        HK.Build()
    end
    HK.frameTick = (HK.frameTick or 0) + 1
    if HK.frameTick < HK.REFRESH_FRAMES then return end
    HK.frameTick = 0
-- 语言可能比脚本加载晚就绪：每秒重新识别一次
    if MCF_Language ~= nil and type(MCF_Language.Refresh) == "function" then
        MCF_Invoke(MCF_Language.Refresh)
    end
-- 屏幕尺寸探针保温：分辨率量过一次就缓存，没量到就再探（面板居中要用）
    if type(MCF_ScreenSize) == "function" then
        MCF_Invoke(MCF_ScreenSize)
    end
-- 语言变了：重建一次面板，让标题 / 行文案也换成当前语言
-- （常驻按钮已删，改看面板标题词有没有变）
    local titleNow = T("hotkeys_title", "快捷键一览")
    if titleNow ~= HK.lastTitleLang then
        HK.lastTitleLang = titleNow
        if HK.visible then
            DeletePanel()
            HK.Build()
        end
    end
    if not HK.built then return end
    HK.RefreshStates()
end
-- 控件点击：返回 true = 这个控件是我们的
function HK.OnControlActivated(name, code, doubleClick)
    if type(name) ~= "string" then return false end
    if not HK.built then return false end
    local actionId = HK.ActionOfKeyButton(name)
    if actionId ~= nil then
-- 双击键位格 = 恢复该行默认；单击 = 进入 / 取消改键
        if doubleClick == true then
            local KB = Grid.Keybinds
            if KB ~= nil and type(KB.Reset) == "function" then
                MCF_Invoke(KB.Reset, actionId)
            end
            HK.capturing = nil
            HK.captureNote = { kind = "reset", action = actionId }
            HK.RefreshKeyCell(actionId)
            HK.ApplyCaptureVisuals()
            HK.RefreshHint()
            HK.RefreshStates()
            return true
        end
        HK.BeginCapture(actionId)
        return true
    end
-- 点到别处：先退出等待态，再按原逻辑继续处理这次点击
    if HK.capturing ~= nil then HK.CancelCapture() end
    if name == HK.CLOSE_TOP then
        HK.Close()
        return true
    end
    if name == HK.PAGE and HK.currentLayout.pages > 1 then
        HK.page = HK.page % HK.currentLayout.pages + 1
        HK.panelStale = true
        return true
    end
    if name == HK.RESET_ALL then
        local KB = Grid.Keybinds
        if KB ~= nil and type(KB.ResetAll) == "function" then
            MCF_Invoke(KB.ResetAll)
        end
        HK.captureNote = { kind = "reset" }
-- 全部键位文字都变了：交给下一显示帧重建，不在回调里删控件
        HK.panelStale = true
        return true
    end
    if name == HK.RUN_MODE_TOGGLE then
        HK.SetRunMode("toggle")
        return true
    end
    if name == HK.RUN_MODE_HOLD then
        HK.SetRunMode("hold")
        return true
    end
    if name == HK.ROOT then return true end
    if string.sub(name, 1, #HK.HINT) == HK.HINT then return true end
    return false
end
-- 奔跑模式：改运行期配置 + 刷新两枚按钮的高亮
function HK.SetRunMode(mode)
    local actors = (type(MCFActors) == "table") and MCFActors or nil
    if type(actors) ~= "table" or type(actors.SetSprintMode) ~= "function" then return false end
    MCF_Invoke(actors.SetSprintMode, mode)
    HK.RefreshRunMode()
    return true
end
function HK.RefreshRunMode()
    if HK.built ~= true or type(SetControlColour) ~= "function" then return false end
    local actors = (type(MCFActors) == "table") and MCFActors or nil
    local hold = false
    if type(actors) == "table" and type(actors.SprintModeIsHold) == "function" then
        local ok, value = MCF_Invoke(actors.SprintModeIsHold)
        hold = (ok and value == true)
    end
    MCF_Invoke(SetControlColour, HK.ROOT, HK.RUN_MODE_TOGGLE,
        Lines.MakeColour(not hold and KEY_ACTIVE_COLOUR or KEY_COLOUR))
    MCF_Invoke(SetControlColour, HK.ROOT, HK.RUN_MODE_HOLD,
        Lines.MakeColour(hold and KEY_ACTIVE_COLOUR or KEY_COLOUR))
    return true
end
-- 控件名 mcf_hotkeys_key_<s>_<i> -> 动作 id
function HK.ActionOfKeyButton(name)
    if string.sub(name, 1, #HK.KEY_PREFIX) ~= HK.KEY_PREFIX then return nil end
    local suffix = string.sub(name, #HK.KEY_PREFIX + 1)
    local s, i = string.match(suffix, "^(%d+)_(%d+)$")
    if s == nil or i == nil then return nil end
    local sec = HK.SECTIONS[tonumber(s)]
    if sec == nil then return nil end
    local row = sec.rows[tonumber(i)]
    if type(row) ~= "table" then return nil end
    return row.action
end
-- 进入改键等待态：只改状态与视觉，不重建面板
function HK.BeginCapture(actionId)
    if actionId == nil then return false end
    if HK.IsFixed({ action = actionId }) then return false end
-- 再点一次同一行 = 取消
    if HK.capturing == actionId then return HK.CancelCapture() end
    HK.capturing = actionId
    HK.captureNote = nil
    HK.ClearModTap()
    local kb = Grid.Keybinds
    if kb ~= nil and type(kb.ResetModifiers) == "function" then
        MCF_Invoke(kb.ResetModifiers)
    end
-- 改键期间要抢走整条键盘，界面开着只会让人以为"键没生效"
    HK.CloseGamePanels()
    HK.ApplyCaptureVisuals()
    HK.RefreshHint()
    return true
end
-- 关掉 MCF 自己的功能界面（背包 / 工作台 / 箱子熔炉）
-- 判定一律用"关之前 visible 是不是 true"：MCF_Invoke 的第一个返回值是 pcall 标志
function HK.CloseGamePanels()
    if MCFPlayers == nil then return false end
    local closed = false
    local UI = MCFPlayers.UI
    if type(Grid) == "table" and type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.IsVisible) == "function"
        and Grid.BloodmoonShop.IsVisible() == true
        and type(Grid.BloodmoonShop.Close) == "function" then
        MCF_Invoke(Grid.BloodmoonShop.Close, "game-panels")
        closed = true
    end
    if type(UI) == "table" and UI.visible == true then
        MCF_Invoke(UI.Close)
        closed = true
    end
    local WB = MCFPlayers.Workbench
    if type(WB) == "table" and WB.visible == true
        and type(WB.Close) == "function" then
        MCF_Invoke(WB.Close)
        closed = true
    end
    if type(MCF_CallScript) == "function" then
        local team = -1
        if type(TEAM_ANY) == "number" then team = TEAM_ANY end
        MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), team,
            "mcf_functions_close", {}, nil)
    end
    return closed
end
function HK.CancelCapture()
    if HK.capturing == nil then return false end
    HK.capturing = nil
    HK.captureNote = { kind = "cancelled" }
    HK.ClearModTap()
    HK.ApplyCaptureVisuals()
    HK.RefreshHint()
    return true
end
-- 清掉"修饰键连按两下"的记账（离开等待态、取消、关面板都要走）
function HK.ClearModTap()
    HK.modHeldToken = nil
    HK.modLastToken = nil
    HK.modLastAt = nil
    HK.modLastFrame = nil
end
-- 面板是否正在等玩家按键（integration.OnKey 用它把整条按键链让给面板）
function HK.Capturing()
    return HK.built == true and HK.capturing ~= nil
end
-- 等待态视觉：被选中的那一格变成"按键…"+ 琥珀色，其余恢复常规配色
function HK.ApplyCaptureVisuals()
    if not HK.built then return end
    if type(SetControlText) ~= "function" then return end
    local active = HK.capturing
    local waiting = T("hotkeys_rebind_waiting_button", "按键…")
    Util.WithControlFrame(HK.FRAME_SCREEN, function()
        for action, btn in pairs(HK.KeyButtonOf or {}) do
            local isActive = (action == active)
            local text = waiting
            if not isActive then
                local row = HK.RowOfAction(action)
                text = (row ~= nil) and HK.KeyLabelOf(row) or ""
            end
            MCF_Invoke(SetControlText, HK.ROOT, btn, text)
            if type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, HK.ROOT, btn,
                    Lines.MakeColour(isActive and KEY_ACTIVE_COLOUR or KEY_COLOUR))
            end
        end
    end)
end
-- 刷新提示行：只改已有文字控件的文本
function HK.RefreshHint()
    if not HK.built or type(SetControlText) ~= "function" then return end
    local layout = HK.currentLayout
    if layout == nil then return end
    local lines = HK.WrapText(HK.HintText(), layout.hintW)
    Util.WithControlFrame(HK.FRAME_SCREEN, function()
        for i = 1, HK.HINT_LINES do
            MCF_Invoke(SetControlText, HK.ROOT, HK.HINT .. "_" .. tostring(i),
                lines[i] or "")
        end
    end)
end
-- 让面板在"没绑定过"的那一侧再触发一次，把结果写进提示行
function HK.FinishCapture(actionId, text)
    local KB = Grid.Keybinds
    local okSet, code, other = false, "failed", nil
    if KB ~= nil and type(KB.SwapInto) == "function" then
        local okCall
-- ★ MCF_Invoke 的第一个返回值是 pcall 标志，被调函数的返回值从第二个开始：
-- KB.SwapInto 返回 (ok, code, other)，必须解包成四个
        okCall, okSet, code, other = MCF_Invoke(KB.SwapInto, actionId, text)
        if not okCall then okSet, code = false, "failed" end
    end
    if okSet == true then
        HK.capturing = nil
        HK.captureNote = { kind = "bound", action = actionId, text = text }
        HK.ClearModTap()
        HK.ApplyCaptureVisuals()
        HK.RefreshKeyCell(actionId)
        HK.RefreshHint()
        HK.RefreshStates()
        return true
    end
-- 失败：**留在等待态**，只把原因写到提示行，玩家直接按另一个键就行
    HK.captureNote = { kind = "denied", code = code, other = other, text = text }
    HK.RefreshHint()
    return false
end
-- 现时刻（秒）：双击判定用 GetRealTime；拿不到就退回固定间隔
function HK.Now()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" then return t end
    end
    return nil
end
-- 双击窗口（秒）：同一个修饰键在这么短时间内按第二次就算一次双击。
-- 引擎没有双击事件可用，只能自己在捕获态里数。
HK.MOD_DOUBLE_SECONDS = 0.45
-- 计时不可用时的兜底窗口（显示帧数）
HK.MOD_DOUBLE_FRAMES = 18
-- 等待态下的按键处理：返回 true = 已消费
function HK.OnKeyCapture(key, down)
    if HK.capturing == nil then return false end
    local KB = Grid.Keybinds
    local normalized = nil
    if KB ~= nil and type(KB.NormalizeKey) == "function" then
        local ok, n = MCF_Invoke(KB.NormalizeKey, key)
        if ok then normalized = n end
    end
    if normalized == nil then return true end
-- 修饰键：单独按下不能当主键，但"同一个修饰键连按两下"就是绑定它自己。
-- 按下和抬起都要走这里：判定放在抬起沿（见下面），按下沿只记账。
    local token = nil
    if KB ~= nil and type(KB.ModifierToken) == "function" then
        local ok, value = MCF_Invoke(KB.ModifierToken, normalized)
        if ok then token = value end
    end
    if token ~= nil then
        if down ~= true then
-- 抬起：这一次是按了又松，才算"按了一下"
            if HK.modHeldToken == token then
                HK.modHeldToken = nil
                HK.ModifierTap(token)
            end
            return true
        end
-- 按下：记下这一根键正被按着（引擎按住会连发 down，只认第一下）
        if HK.modHeldToken == nil then HK.modHeldToken = token end
        return true
    end
-- 其余按键一律把"按着修饰键"的记账清掉，免得串到下一次
    HK.modHeldToken = nil
    HK.modLastToken = nil
    HK.modLastAt = nil
    HK.modLastFrame = nil
-- 退格 = 取消（Esc 被游戏暂停菜单占用，收不到，这里当作防御性兜底）
    if normalized == "backspace" or normalized == "back"
        or normalized == "esc" or normalized == "escape" then
        HK.CancelCapture()
        return true
    end
    local actionId = HK.capturing
-- Delete = 恢复这一行的默认绑定
    if normalized == "delete" then
        if KB ~= nil and type(KB.Reset) == "function" then
            MCF_Invoke(KB.Reset, actionId)
        end
        HK.capturing = nil
        HK.captureNote = { kind = "reset", action = actionId }
        HK.RefreshKeyCell(actionId)
        HK.ApplyCaptureVisuals()
        HK.RefreshHint()
        HK.RefreshStates()
        return true
    end
    local text = nil
    if KB ~= nil and type(KB.ComposeFromEvent) == "function" then
        local ok, composed = MCF_Invoke(KB.ComposeFromEvent, key)
        if ok then text = composed end
    end
    if text == nil then return true end
    return HK.FinishCapture(actionId, text) or true
end
-- 一次"按了又松开"的修饰键：第一次只提示，第二次才真正绑定
-- 这样做是因为单独按一下 Ctrl / Shift / Alt 太容易是误触（尤其 Shift 还在跑动时用），
-- 连按两下才是明确意图。
function HK.ModifierTap(token)
    if HK.capturing == nil then return false end
    local now = HK.Now()
    local frame = HK.tick or 0
    local same = (HK.modLastToken == token)
    local inWindow = false
    if same then
        if now ~= nil and HK.modLastAt ~= nil then
            inWindow = (now - HK.modLastAt) <= HK.MOD_DOUBLE_SECONDS
        elseif HK.modLastFrame ~= nil then
            inWindow = (frame - HK.modLastFrame) <= HK.MOD_DOUBLE_FRAMES
        end
    end
    if same and inWindow then
        local actionId = HK.capturing
        HK.modLastToken = nil
        HK.modLastAt = nil
        HK.modLastFrame = nil
        local text = nil
        if Grid.Keybinds ~= nil and type(Grid.Keybinds.ModBinding) == "function" then
            local ok, composed = MCF_Invoke(Grid.Keybinds.ModBinding, token)
            if ok then text = composed end
        end
        if text == nil then return false end
        HK.FinishCapture(actionId, text)
        return true
    end
-- 第一下：告诉玩家还要再按一次
    HK.modLastToken = token
    HK.modLastAt = now
    HK.modLastFrame = frame
    HK.captureNote = { kind = "modonce", token = token }
    HK.RefreshHint()
    return true
end
