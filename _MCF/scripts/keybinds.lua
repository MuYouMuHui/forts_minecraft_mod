-- scripts/keybinds.lua —— 快捷键绑定的唯一真源（可改键 + 修饰键组合）
-- 设计要点
-- · 每个"动作"是一行绑定：key + ctrl/shift/alt 修饰，存成一条纯字符串
--   （"ctrl+shift+k"），因此可以直接写进 data 随存档保存 / 恢复。
-- · 默认值**懒读**各处既有配置（Grid.config / Ore.config / MCFActors.Config），
--   所以改配置文件仍然有效；玩家在面板里改过的才被 data 覆盖。
-- · 引擎的 OnKey 不提供 ctrlKey/shiftKey 标记，修饰键是独立按键事件，
--   所以本模块自己维护 ctrlDown / shiftDown / altDown。
-- · 本模块只负责"这个键是不是某个动作 + 边沿判定"，不碰任何游戏状态。
Grid = Grid or {}
Grid.Keybinds = Grid.Keybinds or {}
local KB = Grid.Keybinds
-- 存档键：data 按脚本隔离，这里写的是 _MCF 自己那份
KB.DATA_KEY = "mcfKeybinds"
KB.VERSION = 1
KB.ctrlDown = false
KB.shiftDown = false
KB.altDown = false
-- 绑定模式
--   "replace" = 改键直接替换这一行唯一的绑定（绝大多数动作）。
--   "append"  = 原生键永远保留，改键**追加**一个等价的键盘键。
--   鼠标左/右键、滚轮、Shift、数字键 1~9 走 append：
--   背包 / 商店 / 工作台里的鼠标点击是引擎和界面自己处理的，
--   把它们"改走"会让界面失效，所以只能追加，不能替换。
KB.MODE_REPLACE = "replace"
KB.MODE_APPEND = "append"
-- 固定顺序遍历：冲突检测和附加键扫描都必须确定性，
-- 否则"提示里说被谁占用"每次运行可能不一样。
-- MCF_SortedPairs 由 sid.lua 提供（引导时先于本文件执行）；
-- 万一拿不到就退回 pairs —— 功能仍正确，只是提示可能不稳定。
local SortedPairs = MCF_SortedPairs
if type(SortedPairs) ~= "function" then SortedPairs = pairs end
-- 改键结果码：面板据此决定"留在等待态"还是"完成绑定"
KB.SET_OK = "ok"
KB.SET_CONFLICT = "conflict"   -- 已被别的动作占用（第二个返回值是占用方 id）
KB.SET_RESERVED = "reserved"   -- 引擎保留键（Esc 被暂停菜单占用）
KB.SET_MODIFIER = "modifier"   -- 只按了修饰键，没有主键
KB.SET_SAME = "same"           -- 已经是这个键了
KB.SET_FAILED = "failed"       -- 键名解析失败
-- 不允许绑定成快捷键的键：Esc 被 Forts 的暂停菜单占用，绑上去等于没绑。
-- ★ break / pause 必须写成 ["break"] 这种方括号键名：它们是 Lua 关键字，
-- 直接写 `break = true` 是语法错误（整个文件都编译不过）。
local RESERVED_KEYS = {
    esc = true,
    escape = true,
    pause = true,
    ["break"] = true,
}
-- 动作表（有序）：id / mode / 说明用的语言 key
-- fireOn = "down"（默认，按下沿触发）或 "up"（抬起沿触发）
-- native = append 模式的原生键（引擎键名）
-- group  = append 模式的翻译分组："grid"（网格一路翻译）/ "player"（人物一路翻译）
KB.ORDER = {
    "grid_lines", "grid_nearby", "hud", "terrain", "xray", "select", "spawn_animal",
    "spawn_monster",
    "jei_cheat", "dump", "rules", "night_light", "night_debug", "hotkeys_open",
    "jump", "crouch", "move_left", "move_right",
    "bag", "drop", "skin", "camlock", "dummy", "suicide", "wheel_mode",
    "mine", "place", "attack", "eat", "shield", "zoom", "hotbar", "sprint",
    "run_mode", "bloodmoon_shop",
    "bm_debug_gold", "bm_debug_phase", "bm_debug_bloodmoon",
    "bm_debug_clear", "bm_debug_boss", "bm_debug_max",
    "bm_debug_day_dec", "bm_debug_day_inc", "bm_debug_speed",
    "dim_cycle", "dim_overworld", "dim_nether", "dim_end",
    "dim_obs_prev", "dim_obs_next", "dim_obs_panel",
    "preset_survival", "preset_hunger", "preset_bedwars", "preset_bloodmoon",
}
KB.SPEC = {}
local function Spec(id, labelKey, opts)
    local entry = {
        id = id,
        labelKey = labelKey,
        mode = opts.mode or KB.MODE_REPLACE,
        native = opts.native,
        -- append 行没有等价原生键时（快捷栏 / 缩放）用它做面板展示芯片
        nativeChip = opts.nativeChip,
        group = opts.group,
        fireOn = opts.fireOn or "down",
        default = opts.default or "",
    }
    KB.SPEC[id] = entry
    return entry
end
-- 需要读各处配置的默认键：优先配置，缺项回落到字面量
local function GridCfg(key, fallback)
    if type(Grid) == "table" and type(Grid.config) == "table" then
        local v = Grid.config[key]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
local function OreCfg(key, fallback)
    if type(Ore) == "table" and type(Ore.config) == "table" then
        local v = Ore.config[key]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
local function ActorCfg(key, fallback)
    if type(MCFActors) == "table" and type(MCFActors.Config) == "table" then
        local v = MCFActors.Config[key]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
local function DumpKey()
    if type(Grid) == "table" and type(Grid.DebugDump) == "table" then
        local v = Grid.DebugDump.Key
        if type(v) == "string" and v ~= "" then return v end
    end
    return "p"
end
-- 旁观者视图键的默认值读 config/dim.lua（该文件早于本文件装载）
local function DimCfg(key, fallback)
    if type(Grid) == "table" and type(Grid.config) == "table"
        and type(Grid.config.Dim) == "table" then
        local v = Grid.config.Dim[key]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
-- 世界 / 网格页
Spec("grid_lines", "hotkeys_row_grid_lines", { default = "ctrl+" .. GridCfg("ToggleLinesKey", "g"), fireOn = "up" })
Spec("grid_nearby", "hotkeys_row_grid_nearby", { default = GridCfg("ToggleNearbyKey", "j"), fireOn = "up" })
-- HUD（调试信息读数面板）默认 Ctrl+F：用按下沿判定，
-- 避免"先松修饰键再松 F"时修饰键状态已变化、抬起沿匹配不到。
-- ★ 原默认 Alt+D 与 Ctrl+D（control_framework 切对象）撞车，用户要求改到 Ctrl+F。
Spec("hud", "hotkeys_row_hud", { default = GridCfg("ToggleHudKey", "ctrl+f"), fireOn = "down" })
Spec("terrain", "hotkeys_row_terrain", { default = "ctrl+" .. GridCfg("ToggleTerrainDrawKey", "t"), fireOn = "up" })
Spec("xray", "hotkeys_row_xray", { default = OreCfg("XrayKey", "n"), fireOn = "up" })
Spec("select", "hotkeys_row_select", { default = "ctrl+" .. GridCfg("SelectionKey", "r") })
Spec("jei_cheat", "hotkeys_row_jei_cheat", { default = "ctrl+" .. GridCfg("JeiCheatKey", "j") })
Spec("dump", "hotkeys_row_dump", { default = "ctrl+" .. DumpKey() })
Spec("rules", "hotkeys_row_rules", { default = "ctrl+" .. GridCfg("RulesToggleKey", "w") })
-- 黑夜调试光：alt+v（默认，可在快捷键配置里改）
Spec("night_light", "hotkeys_row_night_light", { default = "alt+v" })
-- 黑夜调试：alt+c 广播共同事件，全端跳到 21:00 黑夜 / 12:00 白天（时间继续流逝）
Spec("night_debug", "hotkeys_row_night_debug", { default = "alt+c" })
Spec("hotkeys_open", "hotkeys_row_hotkeys_open", { default = GridCfg("HotkeysToggleKey", "f8") })
-- 角色页
Spec("jump", "hotkeys_row_jump", { default = ActorCfg("keyJump", "w") })
Spec("crouch", "hotkeys_row_crouch", { default = ActorCfg("keyCrouch", "s") })
Spec("move_left", "hotkeys_row_move_left", { default = ActorCfg("keyLeft", "a") })
Spec("move_right", "hotkeys_row_move_right", { default = ActorCfg("keyRight", "d") })
Spec("bag", "hotkeys_row_bag", { default = ActorCfg("keyInventory", "e") })
Spec("drop", "hotkeys_row_drop", { default = ActorCfg("keyDrop", "q") })
Spec("skin", "hotkeys_row_skin", { default = ActorCfg("keySkinPanel", "p") })
Spec("camlock", "hotkeys_row_camlock", { default = "ctrl+" .. ActorCfg("keyCameraLock", "l") })
Spec("dummy", "hotkeys_row_dummy", { default = "ctrl+" .. ActorCfg("keyTestDummy", "c") })
Spec("suicide", "hotkeys_row_suicide", { default = "ctrl+" .. ActorCfg("keySuicide", "k") })
-- 滚轮模式（缩放 / 选格）：玩家模块的快捷栏自己处理滚轮，这里只管这个切换键
Spec("wheel_mode", "hotkeys_row_wheel_mode", { default = GridCfg("HotbarWheelModeKey", "v") })
-- append 模式：原生键永远保留，改键只追加一个等价键盘键。
-- 网格一路（integration.OnKey）翻译 mine / place；
-- 人物一路（MCFActors.OnKey）翻译其余四个。
Spec("mine", "hotkeys_row_mine", { mode = KB.MODE_APPEND, native = "mouse left", group = "grid" })
Spec("place", "hotkeys_row_place", { mode = KB.MODE_APPEND, native = "mouse right", group = "grid" })
Spec("attack", "hotkeys_row_attack", { mode = KB.MODE_APPEND, native = "mouse left", group = "player" })
Spec("eat", "hotkeys_row_eat", { mode = KB.MODE_APPEND, native = "mouse right", group = "player" })
Spec("shield", "hotkeys_row_shield", { mode = KB.MODE_APPEND, native = "mouse right", group = "player" })
-- 奔跑的原生键是左右 Shift（两个都认，按下即切换），绑定串里存 "left shift"，
-- 判定时 ModifiersMatch 不参与 —— 见 KB.AltActionOf 的 appenAlt 特例。
Spec("sprint", "hotkeys_row_sprint", { mode = KB.MODE_APPEND, native = "left shift", group = "player" })
-- 奔跑模式切换（按下切换 / 按住奔跑）：独立动作，不走 sprint 的追加键。
-- sprint 那行在 AltActionOf 里要求"没按 ctrl / alt"，组合键绑上去永远不命中。
Spec("run_mode", "hotkeys_row_run_mode", { default = "alt+b" })
-- 血月筑城补给站：角色存活时打开 / 关闭；阵亡或对局结束后不响应
Spec("bloodmoon_shop", "hotkeys_row_bloodmoon_shop", { default = "b" })
-- 血月筑城调试快捷键：仅调试权限生效，默认 Ctrl+Alt+1..6
Spec("bm_debug_gold", "hotkeys_row_bm_debug_gold", { default = "ctrl+alt+1" })
Spec("bm_debug_phase", "hotkeys_row_bm_debug_phase", { default = "ctrl+alt+2" })
Spec("bm_debug_bloodmoon", "hotkeys_row_bm_debug_bloodmoon", { default = "ctrl+alt+3" })
Spec("bm_debug_clear", "hotkeys_row_bm_debug_clear", { default = "ctrl+alt+4" })
Spec("bm_debug_boss", "hotkeys_row_bm_debug_boss", { default = "ctrl+alt+5" })
Spec("bm_debug_max", "hotkeys_row_bm_debug_max", { default = "ctrl+alt+6" })
Spec("bm_debug_day_dec", "hotkeys_row_bm_debug_day_dec", { default = "ctrl+alt+7" })
Spec("bm_debug_day_inc", "hotkeys_row_bm_debug_day_inc", { default = "ctrl+alt+8" })
Spec("bm_debug_speed", "hotkeys_row_bm_debug_speed", { default = "ctrl+alt+j" })
-- 维度切换：只发一个共享事件，真正的视图切换由框架在下一个物理帧执行
-- 轮转默认 Ctrl+A（主世界 → 下界 → 末地 → 主世界）；Alt+0/1/2 可直达单个维度
Spec("dim_cycle", "hotkeys_row_dim_cycle", { default = "ctrl+a" })
Spec("dim_overworld", "hotkeys_row_dim_overworld", { default = "alt+0" })
Spec("dim_nether", "hotkeys_row_dim_nether", { default = "alt+1" })
Spec("dim_end", "hotkeys_row_dim_end", { default = "alt+2" })
-- 旁观者视图：只切本机画面。Alt+[ / Alt+] 在已生成的维度之间前后走，
-- Alt+O 开关切换面板（面板里的方向键 / 数字键 / 回车由 Dim.Observer 自己处理）
Spec("dim_obs_prev", "hotkeys_row_dim_obs_prev", { default = DimCfg("ObserverKeyPrev", "alt+[") })
Spec("dim_obs_next", "hotkeys_row_dim_obs_next", { default = DimCfg("ObserverKeyNext", "alt+]") })
Spec("dim_obs_panel", "hotkeys_row_dim_obs_panel", { default = DimCfg("ObserverKeyPanel", "alt+o") })
-- 跳过投票预设：调试用，直接落地一整套模式 / 地形 / 规则取值
Spec("preset_survival", "hotkeys_row_preset_survival", { default = "alt+a" })
Spec("preset_hunger", "hotkeys_row_preset_hunger", { default = "alt+s" })
-- 起床战争预设默认 Alt+D（用户要求）。
-- 读数面板已从 Alt+D 改到 Ctrl+F，这个组合现在归预设使用；
-- 投票阶段没有操控对象，按键会正常落到 DimKey（先于人物模块）。
Spec("preset_bedwars", "hotkeys_row_preset_bedwars", { default = "alt+d" })
-- 血月筑城预设默认 Alt+F（模式卡 4 号主卡同键位）。
Spec("preset_bloodmoon", "hotkeys_row_preset_bloodmoon", { default = "alt+f" })
-- 连锁破坏（需求 2026-11-23）：按住 F 显示"将被连锁破坏的方块"白色边框预览；
-- 按住 F 把指向的方块**真正挖碎**后，才连锁剩余同名方块（松开 F 预览消失、
-- 也不触发连锁）。矿石必须镐子；原木空手或斧头。
-- 裸键绑定：KB.Match 会精确比对修饰键状态，只按 F 本身才命中。
Spec("chain_mine", "hotkeys_row_chain_mine", { default = "f" })
-- 裸 T：在鼠标 X 那一列生成一只随机动物；Ctrl+T 仍是地形调试绘制，互不误触。
Spec("spawn_animal", "hotkeys_row_spawn_animal", { default = GridCfg("SpawnAnimalKey", "t") })
-- 裸 Y：在鼠标 X 那一列生成一只随机怪物（僵尸 / 骷髅 / 苦力怕 / 蜘蛛 / 猪灵）。
-- 与 T 生成动物成对，键位可各自改；Ctrl+Y 不会被这里吃掉（KB.Match 精确比修饰键）。
Spec("spawn_monster", "hotkeys_row_spawn_monster", { default = GridCfg("SpawnMonsterKey", "y") })
-- 快捷栏 / 缩放没有"等价的单个原生键"：
--   hotbar → 按一次切换到下一格；zoom → 按住拉近，松开还原。
-- native 留空（调用方翻译时就知道要自己处理），nativeChip 只用于面板展示：
-- 不填的话这两行会连一枚按键芯片都没有，看起来像坏了。
Spec("hotbar", "hotkeys_row_hotbar",
    { mode = KB.MODE_APPEND, native = "", nativeChip = "digits", group = "player" })
Spec("zoom", "hotkeys_row_zoom",
    { mode = KB.MODE_APPEND, native = "", nativeChip = "wheel", group = "player" })
-- 键名归一化
-- 鼠标：引擎在不同平台/分支里给 "left mouse" 或 "mouse left"，统一成一个写法
local MOUSE_ALIAS = {
    ["left mouse"] = "mouse left",
    ["right mouse"] = "mouse right",
    ["middle mouse"] = "mouse middle",
    ["mouse wheel"] = "mouse wheel",
    ["wheel"] = "mouse wheel",
}
-- 标点键别名（历史遗留：连锁破坏的"·"键时代用过，保留以兼容旧存档键名）
-- 个别输入后端会把物理标点键报成长名（参考 TOOLS/scripts/alpha_console.lua 的
-- 实测记录），统一归一到单字符；连锁破坏现在默认 F（需求 2026-11-23）。
local PUNCT_ALIAS = {
    ["grave"] = "`", ["tilde"] = "`", ["oem_3"] = "`", ["backquote"] = "`", ["oem 3"] = "`",
    -- 方括号：引擎按后端不同会送 "[" / leftbracket / lbracket / oem_4 这几种写法
    ["left bracket"] = "[", ["bracketleft"] = "[", ["leftbracket"] = "[",
    ["lbracket"] = "[", ["open bracket"] = "[", ["oem_4"] = "[", ["oem 4"] = "[",
    ["right bracket"] = "]", ["bracketright"] = "]", ["rightbracket"] = "]",
    ["rbracket"] = "]", ["close bracket"] = "]", ["oem_6"] = "]", ["oem 6"] = "]",
}
-- 修饰键名（左右小键盘都归一）
-- 修饰键名在个别平台/分支上是短名（ctrl / lctrl），别名一并认下：
-- 只认 "left control" 时 ctrlDown 永远不置位，所有组合键都会静默失效。
local CTRL_KEYS = {
    ["left control"] = true, ["right control"] = true,
    ["left ctrl"] = true, ["right ctrl"] = true,
    ["lctrl"] = true, ["rctrl"] = true,
}
local SHIFT_KEYS = {
    ["left shift"] = true, ["right shift"] = true,
    ["lshift"] = true, ["rshift"] = true,
}
local ALT_KEYS = {
    ["left alt"] = true, ["right alt"] = true,
    ["lalt"] = true, ["ralt"] = true,
}
-- 单独按下一个修饰键就能触发动作时，绑定串里存一个占位键名。
-- 不能只写裸 "ctrl"：那会被 Parse 当成"只有修饰键"判非法。
-- 占位名必须和 KB.NormalizeKey 归一后的引擎键名一致（"left control"），
-- 否则 ModKeyMatch 里 bind.key ~= NormalizeKey(key) 永远不成立，绑了也按不到。
local MOD_PLACEHOLDER = {
    ctrl = "left control",
    shift = "left shift",
    alt = "left alt",
}
-- 占位键名 -> 修饰词（ModKeyMatch 反查用）
local MOD_FROM_PLACEHOLDER = {
    ["left control"] = "ctrl",
    ["left shift"] = "shift",
    ["left alt"] = "alt",
}
-- 引擎键名 -> 绑定串里用的修饰键名（左右合并：绑一次左右 Ctrl 都认）
local MOD_TOKEN = {
    ["left control"] = "ctrl", ["right control"] = "ctrl",
    ["left ctrl"] = "ctrl", ["right ctrl"] = "ctrl",
    ["lctrl"] = "ctrl", ["rctrl"] = "ctrl",
    ["left shift"] = "shift", ["right shift"] = "shift",
    ["lshift"] = "shift", ["rshift"] = "shift",
    ["left alt"] = "alt", ["right alt"] = "alt",
    ["lalt"] = "alt", ["ralt"] = "alt",
}
function KB.NormalizeKey(key)
    if type(key) ~= "string" or key == "" then return nil end
    local k = string.lower(key)
    local alias = MOUSE_ALIAS[k]
    if alias ~= nil then return alias end
    local punct = PUNCT_ALIAS[k]
    if punct ~= nil then return punct end
    return k
end
-- 这个引擎键名是不是修饰键；是的话返回它对应的绑定串修饰词
function KB.ModifierToken(key)
    if type(key) ~= "string" then return nil end
    return MOD_TOKEN[string.lower(key)]
end
function KB.IsCtrlKey(key)
    return key ~= nil and CTRL_KEYS[string.lower(key)] == true
end
function KB.IsShiftKey(key)
    return key ~= nil and SHIFT_KEYS[string.lower(key)] == true
end
function KB.IsAltKey(key)
    return key ~= nil and ALT_KEYS[string.lower(key)] == true
end
-- 任意修饰键（面板捕获时要区分"还在按修饰键"和"按下了真正的键"）
function KB.IsModifier(key)
    return KB.IsCtrlKey(key) or KB.IsShiftKey(key) or KB.IsAltKey(key)
end
-- 绑定串 <-> 结构
-- 串格式：修饰键按 ctrl -> shift -> alt 顺序，用 "+" 连接，最后是键名
function KB.Parse(text)
    local out = { ctrl = false, shift = false, alt = false, key = nil }
    if type(text) ~= "string" or text == "" then return nil end
    local parts = {}
    for piece in string.gmatch(text, "[^+]+") do parts[#parts + 1] = piece end
    if #parts == 0 then return nil end
    for i = 1, #parts do
        local p = string.lower(parts[i])
        if i < #parts then
            if p == "ctrl" or p == "control" then out.ctrl = true
            elseif p == "shift" then out.shift = true
            elseif p == "alt" then out.alt = true
            else return nil end
        else
            out.key = KB.NormalizeKey(p)
        end
    end
    if out.key == nil then return nil end
    return out
end
function KB.Format(ctrl, shift, alt, key)
    local normalized = KB.NormalizeKey(key)
    if normalized == nil then return nil end
    local parts = {}
    if ctrl then parts[#parts + 1] = "ctrl" end
    if shift then parts[#parts + 1] = "shift" end
    if alt then parts[#parts + 1] = "alt" end
    parts[#parts + 1] = normalized
    return table.concat(parts, "+")
end
-- 规范化：解析一次再按固定顺序拼回去。
-- 一切绑定比较都必须走这里 —— 直接比较原始字符串时，
-- "shift+ctrl+k" 和 "ctrl+shift+k" 会被当成两个不同的绑定，冲突检测直接漏掉。
function KB.Canonical(text)
    local bind = KB.Parse(text)
    if bind == nil then return nil end
    return KB.Format(bind.ctrl, bind.shift, bind.alt, bind.key)
end
-- 修饰键是否完全匹配：绑定要求 ctrl 时，多按的 shift/alt 不算命中
-- （反过来：绑定不要求修饰键时，按着修饰键也不算命中 —— 否则 Ctrl+G 会顺带触发裸 G）
local function ModifiersMatch(bind)
    if bind.ctrl ~= (KB.ctrlDown == true) then return false end
    if bind.shift ~= (KB.shiftDown == true) then return false end
    if bind.alt ~= (KB.altDown == true) then return false end
    return true
end
-- 绑定串是不是"单独按一个修饰键"（占位键名见 MOD_PLACEHOLDER）
local function IsModKey(bind)
    return MOD_FROM_PLACEHOLDER[bind.key] ~= nil
end
-- 这一行的绑定串是不是"单击修饰键"型
function KB.IsModifierBinding(id)
    local bind = KB.Parse(KB.BindingOf(id))
    return bind ~= nil and IsModKey(bind)
end
-- 修饰键绑定怎么判命中
-- 修饰键的 down/up 是引擎直接送进来的独立事件，同一根键同时扮演"主键"和"修饰键"：
--   · 松开时：KB.TrackModifiers 已经把它设成 false，用 ModifiersMatch 永远不成立；
--   · 按下时：它要么是干净的（没按着别的修饰键），要么是组合键的一部分
--     （Ctrl+Shift 里的 Shift）。
-- 所以按下沿只要求"该键自己按下时别的修饰键都是干净的"，
-- 松开沿也只要求"键名对上 + 这一下没被组合键用掉"。
local function ModKeyMatch(bind, key, down)
    local token = MOD_FROM_PLACEHOLDER[bind.key]
    if token == nil then return false end
-- 左右合并：绑一次左 Ctrl，按右 Ctrl 也算命中（占位键名只是存哪一侧用）
    if KB.ModifierToken(key) ~= token then return false end
    if down ~= true then
-- 松开沿：这一下修饰键已经被组合键用掉了（Ctrl+G 里的 Ctrl），不再触发单击绑定
        return (KB.modUsed == nil) or (KB.modUsed[token] ~= true)
    end
-- 按下沿：还按着别的修饰键说明这串是组合键，等最后那个键来决定是谁触发
    if token ~= "ctrl" and KB.ctrlDown == true then return false end
    if token ~= "shift" and KB.shiftDown == true then return false end
    if token ~= "alt" and KB.altDown == true then return false end
    return true
end
-- 玩家在这一行上改过的绑定串（没改过 = nil）
function KB.RawBindingOf(id)
    local saved = KB.bindings and KB.bindings[id]
    if type(saved) == "string" then return saved end
    return nil
end
-- 当前生效的绑定串（玩家改过就用改过的，否则用默认）
-- append 模式返回的是"附加键"，没有附加键时是空串。
function KB.BindingOf(id)
    local spec = KB.SPEC[id]
    if spec == nil then return "" end
    local saved = KB.RawBindingOf(id)
    if type(saved) == "string" then return saved end
    return spec.default or ""
end
function KB.SettingOf(id)
    if KB.SPEC[id] == nil then return nil end
    return KB.Parse(KB.BindingOf(id))
end
-- 这一行当前生效的**全部**绑定串（append 模式 = 原生 + 附加键）
function KB.Bindings(id)
    local spec = KB.SPEC[id]
    if spec == nil then return {} end
    local out = {}
    if spec.mode == KB.MODE_APPEND then
        if type(spec.native) == "string" and spec.native ~= "" then
            out[#out + 1] = spec.native
        end
        local extra = KB.RawBindingOf(id)
        if type(extra) == "string" and extra ~= "" then out[#out + 1] = extra end
        return out
    end
    local text = KB.BindingOf(id)
    if type(text) == "string" and text ~= "" then out[1] = text end
    return out
end
-- append 模式的行：有没有额外绑定的键盘键
function KB.HasExtra(id)
    if KB.SPEC[id] == nil or KB.SPEC[id].mode ~= KB.MODE_APPEND then return false end
    local extra = KB.RawBindingOf(id)
    return type(extra) == "string" and extra ~= ""
end
-- 存档
function KB.EnsureLoaded()
    if KB.loaded == true then return true end
-- data 还没就绪时不能置 loaded：置了就永远不会再读存档
-- （以前这个函数根本没有调用点，玩家改过的键每局都被默认值盖回去）。
    if type(data) ~= "table" then return false end
    KB.loaded = true
    KB.bindings = {}
    local saved = data[KB.DATA_KEY]
    if type(saved) ~= "table" then return false end
    if math.floor(tonumber(saved.version) or 0) ~= KB.VERSION then
        -- 版本不认识：整表忽略（用默认绑定），但别删掉玩家的数据，等下次写入时覆盖
        return false
    end
    if type(saved.bindings) ~= "table" then return false end
    for id, text in pairs(saved.bindings) do
        if KB.SPEC[id] ~= nil and type(text) == "string" then
            if KB.Parse(text) ~= nil then KB.bindings[id] = text end
        end
    end
-- 一次性迁移：读数面板（调试信息）从 Alt+D 改到 Ctrl+F。
-- 只清"恰好等于旧默认"的那一条（alt+d 是历史默认，ctrl+d 是撞车写法），
-- 玩家自己改成的其它组合一律不动。
    local migrated = false
    if KB.bindings.hud == "alt+d" or KB.bindings.hud == "ctrl+d" then
        KB.bindings.hud = nil
        migrated = true
    end
-- 一次性迁移：起床战争预设从 alt+w 改到 alt+d（用户要求）。
-- 清掉旧默认 alt+w，以及上一版临时用过的 ctrl+d；玩家自己绑的其它组合不动。
    if KB.bindings.preset_bedwars == "alt+w" or KB.bindings.preset_bedwars == "ctrl+d" then
        KB.bindings.preset_bedwars = nil
        migrated = true
    end
-- 一次性迁移：连锁破坏从"·"改到 F（需求 2026-11-23）。
-- 只清旧默认反引号，玩家自己绑的其它组合不动。
    if KB.bindings.chain_mine == "`" then
        KB.bindings.chain_mine = nil
        migrated = true
    end
-- 迁移结果写回存档：只在本进程第一次装载时跑，不落盘的话下一局又要重跑，
-- 而玩家中途改过的绑定也会被存档里的旧值盖回来。
    if migrated then KB.Save() end
-- 从存档恢复出来的绑定同样要作废附加键缓存，
-- 否则进局后的第一次 AltActionOf 拿到的还是空表（附加键全部失灵）。
    KB.InvalidateExtras()
    return true
end
function KB.Save()
    if type(data) ~= "table" then return false end
    local out = {}
    for id, text in pairs(KB.bindings or {}) do
        if KB.SPEC[id] ~= nil and KB.Parse(text) ~= nil then out[id] = text end
    end
    data[KB.DATA_KEY] = { version = KB.VERSION, bindings = out }
    return true
end
-- 改键 / 复位
-- 返回 ok[, 结果码, 占用方 id]
-- 成功的判定严格是"第一个返回值 == true"；其余情况第一个返回值恒为 false，
-- 调用方必须看第二个返回值决定是留在等待态还是退出。
-- 真正的实现在下面的 KB.SwapInto：Lua 里函数调用发生在运行期，
-- 写在定义之前也能取到（本模块加载完才会有调用）。
function KB.Set(id, text)
    return KB.SwapInto(id, text)
end
-- 恢复该行默认：清掉玩家改过的绑定（append 模式 = 只剩原生键）
function KB.Reset(id)
    local spec = KB.SPEC[id]
    if spec == nil then return false end
    KB.bindings = KB.bindings or {}
    KB.bindings[id] = nil
    KB.InvalidateExtras()
    KB.Save()
    return true
end
-- 一步改键：把这一行改成 text。
-- 与旧版 KB.Set 的差别只在"怎么判同一个键"：这里逐行先判对方的**默认键**、
-- 再判对方**当前绑定**。只查当前绑定时，默认键被覆盖的行会看起来"空着"，
-- 于是两个功能绑到同一个键上，只有先判的那个生效。
-- 撞车一律拒绝、不动对方（沿用既定策略：冲突不给玩家留下隐性损失）。
-- 返回 (ok, code, otherId)
function KB.SwapInto(id, text)
    local spec = KB.SPEC[id]
    if spec == nil then return false, KB.SET_FAILED, nil end
    local bind = KB.Parse(text)
    if bind == nil then return false, KB.SET_MODIFIER, nil end
    local canonical = KB.Format(bind.ctrl, bind.shift, bind.alt, bind.key)
    if canonical == nil then return false, KB.SET_FAILED, nil end
    if RESERVED_KEYS[bind.key] == true then
        return false, KB.SET_RESERVED, bind.key
    end
-- 追加行同样可以绑修饰键：翻译侧按"按下 / 松开"两侧各翻译一次
-- （见 KB.AltActionOf 返回的 isModifier），按住型动作不会卡住。
    local own = KB.Bindings(id)
    for i = 1, #own do
        if KB.Canonical(own[i]) == canonical then return false, KB.SET_SAME, nil end
    end
-- 冲突扫描：默认键与当前绑定都要判，遍历顺序固定，提示里的占用方才不会变
    local occupied = nil
    for other in SortedPairs(KB.SPEC) do
        if other ~= id then
            local otherSpec = KB.SPEC[other]
            if otherSpec.mode ~= KB.MODE_APPEND
                and KB.Canonical(otherSpec.default or "") == canonical then
                occupied = other
                break
            end
            local list = KB.Bindings(other)
            for i = 1, #list do
                if KB.Canonical(list[i]) == canonical then
                    occupied = other
                    break
                end
            end
        end
        if occupied ~= nil then break end
    end
    if occupied ~= nil then
-- 撞到追加行的原生键（左键 / 右键 / Shift）时单独给一个原因
        local otherSpec = KB.SPEC[occupied]
        if otherSpec.mode == KB.MODE_APPEND and type(otherSpec.native) == "string"
            and otherSpec.native ~= "" and KB.Canonical(otherSpec.native) == canonical then
            return false, "native", occupied
        end
        return false, KB.SET_CONFLICT, occupied
    end
    KB.bindings = KB.bindings or {}
    KB.bindings[id] = canonical
-- 绑定值等于默认值时不留覆盖记录：否则"这行用默认键"会被当成一条玩家改动
    if canonical == KB.Canonical(spec.default or "") then
        KB.bindings[id] = nil
    end
    KB.InvalidateExtras()
    KB.Save()
    return true, KB.SET_OK, occupied
end
function KB.ResetAll()
    KB.bindings = {}
    KB.InvalidateExtras()
    KB.Save()
    return true
end
-- 展示文本：修饰键用语言表，键名用语言表里的鼠标名或原样大写
local CHIP_TEXT_KEY = {
    ctrl = "hotkeys_chip_ctrl",
    shift = "hotkeys_chip_shift",
    alt = "hotkeys_chip_alt",
    ["mouse left"] = "hotkeys_key_lmb",
    ["mouse right"] = "hotkeys_key_rmb",
    ["mouse middle"] = "hotkeys_key_mmb",
    ["mouse wheel"] = "hotkeys_key_wheel",
}
-- 特殊键的显示名：直接大写（BACKSPACE）在中文界面里很难认，
-- 而且 "space" / " " / "spacebar" 这类键名本身也不适合原样显示。
local KEY_TEXT_KEY = {
    backspace = "hotkeys_key_backspace",
    space = "hotkeys_key_space",
    spacebar = "hotkeys_key_space",
    [" "] = "hotkeys_key_space",
    tab = "hotkeys_key_tab",
    enter = "hotkeys_key_enter",
    ["return"] = "hotkeys_key_enter",
    delete = "hotkeys_key_delete",
    insert = "hotkeys_key_insert",
    up = "hotkeys_key_up",
    down = "hotkeys_key_down",
    left = "hotkeys_key_left",
    right = "hotkeys_key_right",
    ["end"] = "hotkeys_key_end",
    home = "hotkeys_key_home",
    pageup = "hotkeys_key_pageup",
    pagedown = "hotkeys_key_pagedown",
    capslock = "hotkeys_key_capslock",
}
local function LangGet(key)
    if type(MCF_Language) ~= "table" then return nil end
    if type(MCF_Language.Get) ~= "function" then return nil end
    local ok, text = MCF_Invoke(MCF_Language.Get, key)
    if ok and type(text) == "string" and text ~= "" then return text end
    return nil
end
-- append 行没有等价原生键时的展示芯片（快捷栏用 "1 ~ 9"，缩放用 "滚轮"）
local CHIP_SHORT_TEXT_KEY = {
    digits = "hotkeys_key_digits",
    wheel = "hotkeys_key_wheel",
    lmb = "hotkeys_key_lmb",
    rmb = "hotkeys_key_rmb",
    shift = "hotkeys_chip_shift",
}
function KB.ChipText(token)
    if type(token) ~= "string" or token == "" then return "" end
    local lower = string.lower(token)
    local key = CHIP_TEXT_KEY[lower]
    if key == nil then key = KEY_TEXT_KEY[lower] end
    if key ~= nil then
        local text = LangGet(key)
        if text ~= nil then return text end
    end
    return string.upper(token)
end
-- 绑定串 -> 芯片数组（修饰键各一枚，最后是按键）
-- append 模式：原生芯片 + （有附加键时）"/" + 附加键芯片
function KB.ChipsOf(id)
    local spec = KB.SPEC[id]
    if spec == nil then return {} end
    local out = {}
    local function PushBinding(text)
        local list = KB.DisplayChips(text)
        for i = 1, #list do out[#out + 1] = list[i] end
    end
    if spec.mode == KB.MODE_APPEND then
        if type(spec.native) == "string" and spec.native ~= "" then
            out[#out + 1] = KB.ChipText(spec.native)
        elseif type(spec.nativeChip) == "string" then
            local chipKey = CHIP_SHORT_TEXT_KEY[spec.nativeChip]
            out[#out + 1] = (chipKey ~= nil) and (LangGet(chipKey) or string.upper(spec.nativeChip))
                or string.upper(spec.nativeChip)
        end
        local extra = KB.RawBindingOf(id)
        if type(extra) == "string" and extra ~= "" then
            out[#out + 1] = "/"
            PushBinding(extra)
        end
        return out
    end
    local text = KB.BindingOf(id)
    if type(text) == "string" and text ~= "" then PushBinding(text) end
    return out
end
-- 按键匹配
-- 更新修饰键状态；返回 true = 这次事件是修饰键本身（调用方一般不吞）
-- 同时给"这一下修饰键被组合键用掉了"记账：Ctrl 按下后紧跟着按了 G，
-- 那这一下 Ctrl 就属于 Ctrl+G，松开时不能再触发"绑了 Ctrl 自己"的那一行。
-- 必须按修饰词分别记（Ctrl+Shift+K 里两根都被用掉），
-- 并且在**按下**修饰键时才清自己的那一格 —— 在松开时清会把刚记下的信息抹掉。
function KB.TrackModifiers(key, down)
    local isMod = false
    local token = KB.ModifierToken(key)
    if token ~= nil then
        isMod = true
        if token == "ctrl" then KB.ctrlDown = (down == true) end
        if token == "shift" then KB.shiftDown = (down == true) end
        if token == "alt" then KB.altDown = (down == true) end
    end
    if isMod then
        if down == true then
-- 这一根键重新按下了：上一次"被组合键用掉"的记账作废。
-- ★ modHeldExtra 按修饰词分别记，只清自己那一格 ——
-- 一把清掉的话，Ctrl 按住期间按下 Shift 会把 Ctrl 的记账冲掉，
-- 之后松开 Ctrl 就收不回它翻译出去的原生键（挖掘会一直卡着）。
            KB.modUsed = KB.modUsed or {}
            KB.modUsed[token] = nil
            KB.modHeldExtra = KB.modHeldExtra or {}
            KB.modHeldExtra[token] = nil
        end
        return true
    end
-- 按了主键：此刻正按着的修饰键都被它用掉了
-- 记下"刚刚按下的主键"：引擎可能把修饰键的 down 事件排在功能键后面，
-- 那一次功能键会因为修饰键还没置位而匹配失败；修饰键到位后要补判一次。
-- 记下每个功能键的按下状态：补判时要知道"那根主键现在还按着没有"。
-- （引擎不提供按键查询接口，只能自己记 —— 跟 State.ctrlDown 同一个路子。）
    local wasDown = false
    local lkey = nil
    if type(key) == "string" and string.sub(key, 1, 5) ~= "mouse" then
        lkey = string.lower(key)
        KB.keyDown = KB.keyDown or {}
        wasDown = (KB.keyDown[lkey] == true)
        KB.keyDown[lkey] = (down == true)
    end
    if down == true then
-- 只有"裸按"（按下时没有任何修饰键按着）才记成待补判的主键：
-- 已经按着修饰键的时候，组合键在主键事件里就能直接命中（正常顺序），
-- 不需要补判；记下来反而会让后面无关的修饰键按下再触发一次。
-- ★ 只认"抬起 → 按下"这一次真正的起按：按住不放时引擎可能重复送 down，
--   重复事件会把待补判窗口一直刷新，于是"按住 A 走路、一会儿按 Ctrl"也会被误判成 Ctrl+A。
        local bare = (KB.ctrlDown ~= true) and (KB.shiftDown ~= true) and (KB.altDown ~= true)
        if bare == true and wasDown ~= true and lkey ~= nil then
            KB.pendingKey = key
            KB.pendingFrame = KB.NowFrame()
            KB.pendingClock = KB.NowClock()
        end
    elseif KB.pendingKey == key then
        KB.ClearPending()
    end
    KB.modUsed = KB.modUsed or {}
    if KB.ctrlDown == true then KB.modUsed.ctrl = true end
    if KB.shiftDown == true then KB.modUsed.shift = true end
    if KB.altDown == true then KB.modUsed.alt = true end
    return false
end
-- 当前物理帧号：Grid.Utils.frame 由 Grid.Api.OnUpdate 每帧更新。
function KB.NowFrame()
    if type(Grid) == "table" and type(Grid.Utils) == "table" then
        return tonumber(Grid.Utils.frame)
    end
    return nil
end
-- 墙钟秒数：引擎可能屏蔽标准库（os 可能整个不存在），所以全程带保护。
function KB.NowClock()
    if type(os) == "table" and type(os.clock) == "function" then
        return os.clock()
    end
    return nil
end
-- 组合键补判用的临时记录：刚刚按下的主键 + 它所在的帧。
-- 引擎不保证修饰键的 down 事件先于功能键到达
-- （data/mods/GridSystem/grid/input.lua 的实测注释：功能键先到时第一次会被漏掉）。
-- 功能键先到时先记下来，等修饰键到位后补判一次。
function KB.ClearPending()
    KB.pendingKey = nil
    KB.pendingFrame = nil
    KB.pendingClock = nil
    return true
end
-- 补判：拿"刚刚按下的主键"再判一次绑定。命中返回那个键名，并清掉记录。
function KB.PendingMatch(id)
    local pending = KB.pendingKey
    if type(pending) ~= "string" or pending == "" then return nil end
-- 过期判断：优先用物理帧（Grid.Utils.frame，25 帧/秒），
-- 帧号还拿不到时回落 os.clock()（秒）。
-- 窗口必须很短：只有"几乎同时到达"的修饰键才算同一次组合，
-- 否则"按住 A 移动"之后再按 Ctrl 会被误判成 Ctrl+A。
    local frame = KB.NowFrame()
    if frame ~= nil and KB.pendingFrame ~= nil then
        if (frame - KB.pendingFrame) > 2 then
            KB.ClearPending()
            return nil
        end
    elseif type(KB.pendingClock) == "number" then
        local clock = KB.NowClock()
        if clock ~= nil and (clock - KB.pendingClock) > 0.2 then
            KB.ClearPending()
            return nil
        end
    end
-- 那根主键必须还按着：否则这是"先按了 A、之后才按 Ctrl"，
-- 不是同一次 Ctrl+A（用户裸按 A 之后随手按 Ctrl 不应该切维度）。
    if type(KB.keyDown) == "table" then
        local held = KB.keyDown[string.lower(pending)]
        if held ~= true then
            KB.ClearPending()
            return nil
        end
    end
    if not KB.Match(id, pending, true) then return nil end
    KB.ClearPending()
    return pending
end
function KB.ResetModifiers()
    KB.ctrlDown = false
    KB.shiftDown = false
    KB.altDown = false
    KB.modUsed = {}
    KB.modHeldExtra = {}
    KB.pendingKey = nil
    KB.pendingFrame = nil
    KB.pendingClock = nil
    KB.keyDown = {}
end
-- 这次按键是否命中某个动作（只看键名 + 修饰键，不看按下还是松开）
function KB.Match(id, key, down)
    local spec = KB.SPEC[id]
    if spec == nil then return false end
    local bind = KB.Parse(KB.BindingOf(id))
    if bind == nil then return false end
    -- fireOn 决定只认哪一侧；不匹配的那一侧交给 Swallow 处理
    if (down == true) ~= (spec.fireOn == "down") then return false end
    if IsModKey(bind) then return ModKeyMatch(bind, key, down) end
    if bind.key ~= KB.NormalizeKey(key) then return false end
    return ModifiersMatch(bind)
end
-- 按下沿 / 抬起沿（忽略 fireOn，供需要两侧都处理的调用方用）
function KB.EdgeDown(id, key, down)
    if down ~= true then return false end
    return KB.MatchAny(id, key)
end
function KB.EdgeUp(id, key, down)
    if down == true then return false end
    return KB.MatchAny(id, key)
end
-- 只判"这个键是不是该动作的键 + 修饰键齐不齐"，不判按下/松开
function KB.MatchAny(id, key)
    local bind = KB.Parse(KB.BindingOf(id))
    if bind == nil then return false end
    if IsModKey(bind) then
-- 修饰键要按两侧分别判，这里给"当前事件确实能触发"的那一侧
        return ModKeyMatch(bind, key, true) or ModKeyMatch(bind, key, false)
    end
    if bind.key ~= KB.NormalizeKey(key) then return false end
    return ModifiersMatch(bind)
end
-- 只给"按键已经被判定为该动作"的场景用的宽松版本：
-- 有些动作用户会先松修饰键再松开主键（Ctrl+J 的抬手），此时修饰键已经变 false，
-- 严格比对会漏掉抬起事件，导致裸 J 被别的分支吃掉。
function KB.MatchLoose(id, key)
    local bind = KB.Parse(KB.BindingOf(id))
    if bind == nil then return false end
    return bind.key == KB.NormalizeKey(key)
end
-- append 模式的附加键判定
-- group = "grid"（integration 那一路翻译）/ "player"（MCFActors 那一路翻译）
-- 返回 { id = 动作 id, native = 原生键名 } 或 nil；native 为空串表示
-- 这个动作没有等价的单个原生键（快捷栏 / 缩放），调用方自己处理。
function KB.AltActionOf(key, group, down)
    local normalized = KB.NormalizeKey(key)
    if normalized == nil or normalized == "" then return nil end
    local list = KB.ExtrasOf(group)
    if #list == 0 then return nil end
-- 修饰键的按下 / 松开是两个独立事件，同一根键在整个按住期间会被问两次。
-- 绑在追加行上的修饰键必须"按下 = 原生键按下，松开 = 原生键松开"，
-- 否则挖掘 / 举盾 / 奔跑这类按住型追加键会卡在按下状态。
-- 按下侧成立时把这一下记进 KB.modHeldExtra，松开侧直接认这笔账。
    local mod = KB.ModifierToken(normalized)
    for i = 1, #list do
        local item = list[i]
        local bind = KB.Parse(item.text)
        if bind ~= nil then
-- 修饰键按"修饰词"比对（左右 Ctrl 都算同一根），其余按键按键名比对
            local bindMod = MOD_FROM_PLACEHOLDER[bind.key]
            local hit
            if mod ~= nil then
                hit = (bindMod ~= nil and bindMod == mod)
            else
                hit = (bind.key == normalized)
            end
            if hit then
                local okMods
                if mod ~= nil then
                    if down ~= true then
-- 松开侧：只有这一下确实是它按住的才翻译，翻完就销账
                        okMods = (KB.modHeldExtra ~= nil and KB.modHeldExtra[bindMod] == true)
                        if okMods then KB.modHeldExtra[bindMod] = nil end
                    else
                        okMods = ModKeyMatch(bind, key, true)
                        if okMods then
                            KB.modHeldExtra = KB.modHeldExtra or {}
                            KB.modHeldExtra[bindMod] = true
                        end
                    end
                elseif item.id == "sprint" then
-- 奔跑的原生键就是 Shift：附加键只需"没按 ctrl / alt"，
-- 允许按住 Shift 期间触发（否则边跑边按永远打不开）
                    okMods = (KB.ctrlDown ~= true and KB.altDown ~= true)
                else
                    okMods = ModifiersMatch(bind)
                end
                if okMods then
                    return { id = item.id, native = item.native or "", isModifier = (mod ~= nil) }
                end
            end
        end
    end
    return nil
end
-- 附加键缓存：每个按键事件都要问一次"这键是不是某行的追加键"，
-- 每次都遍历 SPEC + 解析字符串太浪费。绑定一变就作废重建。
-- 键 = group 名，值 = { { id =, native =, text = }, ... }（顺序固定）
function KB.ExtrasOf(group)
    KB.extraCache = KB.extraCache or {}
    local cached = KB.extraCache[group]
    if cached ~= nil then return cached end
    local list = {}
    for action, spec in SortedPairs(KB.SPEC) do
        if type(spec) == "table" and spec.mode == KB.MODE_APPEND
            and spec.group == group then
            local extra = KB.RawBindingOf(action)
            if type(extra) == "string" and extra ~= "" then
                list[#list + 1] = { id = action, native = spec.native, text = extra }
            end
        end
    end
    KB.extraCache[group] = list
    return list
end
function KB.InvalidateExtras()
    KB.extraCache = {}
    return true
end
-- 面板用：把一次"按键 + 当前修饰键"组合成待提交的绑定串
-- 按下的正好是修饰键本身时，组合成"只按这一个修饰键"的绑定（占位键名见 MOD_PLACEHOLDER）
function KB.ComposeFromEvent(key)
    local normalized = KB.NormalizeKey(key)
    if normalized == nil then return nil end
    local token = KB.ModifierToken(normalized)
    if token ~= nil then
        return KB.Format(token == "ctrl", token == "shift", token == "alt",
            MOD_PLACEHOLDER[token])
    end
    return KB.Format(KB.ctrlDown, KB.shiftDown, KB.altDown, normalized)
end
-- 修饰词(crtl/shift/alt) -> 用来绑"它自己"的绑定串
function KB.ModBinding(token)
    local placeholder = MOD_PLACEHOLDER[token]
    if placeholder == nil then return nil end
    return KB.Format(token == "ctrl", token == "shift", token == "alt", placeholder)
end
-- 绑定串 -> 给人看的按键文字（面板芯片与提示统一走这里）
-- "ctrl+left control" -> "CTRL"，"ctrl+shift+left shift" -> "CTRL+SHIFT"
function KB.DisplayChips(text)
    local bind = KB.Parse(text)
    if bind == nil then return {} end
    local out = {}
    if IsModKey(bind) then
        local token = MOD_FROM_PLACEHOLDER[bind.key]
        out[#out + 1] = KB.ChipText(token)
        return out
    end
    if bind.ctrl then out[#out + 1] = KB.ChipText("ctrl") end
    if bind.shift then out[#out + 1] = KB.ChipText("shift") end
    if bind.alt then out[#out + 1] = KB.ChipText("alt") end
    out[#out + 1] = KB.ChipText(bind.key)
    return out
end
-- 诊断
function KB.Status()
    local bound, unbound = 0, 0
    for i = 1, #KB.ORDER do
        local id = KB.ORDER[i]
        local spec = KB.SPEC[id]
        if spec ~= nil then
            if KB.BindingOf(id) == "" and not KB.HasExtra(id) then
                unbound = unbound + 1
            else
                bound = bound + 1
            end
        end
    end
    return { bound = bound, unbound = unbound, actions = #KB.ORDER,
        ctrl = KB.ctrlDown, shift = KB.shiftDown, alt = KB.altDown }
end
return KB
