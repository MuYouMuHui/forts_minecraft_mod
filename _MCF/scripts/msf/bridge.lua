-- msf/bridge.lua —— 把设置项接进 _MSF 设置框架
-- 分组零（画质，等级滑条 + 手动开关）：
--   qualityPreset  画质档位：低 / 中 / 高 / 最高（默认高；作为四个手动开关的一键预设）
--   autoQuality    持续低帧降档、稳定高帧恢复。手动调节任一画质项即退出。
--   caveBg         方块背景：关 / 开（默认开）
--   nightMask      夜晚黑幕：关 / 开（默认开）
--   lod             LOD 技术：关 / 开（默认关）
--   barInterval     血条和名称更新间隔：1–25 物理帧（默认 10）
-- 分组一（矿物 / 透视，等级滑条）：
--   xrayMode  Xray 矿物透视：仅裸露 / 鼠标附近 / 全图可见
--   lavaCull  下界岩浆矿物剔除：关闭 / 随透视 / 始终遮挡
-- 分组二（功能开关）：奔跑模式 / 网格线 / HUD 读数 / JEI 作弊 / 胜利检查 /
--   操控锁定 / 流动效果（都是两档开关，等价于各自的原快捷键）+ 两个按钮
--   （导出全图方块快照 / 打开屏幕上的键位 UI，即 F8 面板）。
-- 透视是纯本机表现：这里只改本机 Ore.Xray，不写 data、不发跨端事件。
-- 下界岩浆剔除只在"有下界维度且当前模式允许其他维度"时可用，
-- 不满足时用 SDK 把该设置禁用并写明原因。
-- 快捷键改键仍然只走 F8 面板，不注册进设置框架。
-- 功能开关的跨局保存：本机偏好写 data.mcfMsfPrefs（按玩家分桶），
-- 胜利检查是共享状态，走它自己的 data.mcfRules，不进个人桶。
-- _MSF 未安装 / 未加载时静默跳过，原有快捷键不受影响。
MCF_MSF = MCF_MSF or {}
local Bridge = MCF_MSF
-- sourceId 是 _MSF 里的稳定标识；框架会把它转成回调路径 "mods/<小写 sourceId>/script.lua"。
-- 未发布工坊用文件夹名；上架后改成 PublishedFileId。
local MOD_ID = "_MCF"
local KEY_QUALITY = "qualityPreset"
local KEY_AUTO = "autoQuality" -- MSF 自动画质设置键
local autoOptions = (Grid and Grid.QualityConfig and Grid.QualityConfig.Auto) or {} -- 开关初值配置
local KEY_CAVE_BG = "caveBg"
local KEY_NIGHT_MASK = "nightMask"
local KEY_LOD = "lod"
local KEY_BAR_INTERVAL = "barInterval"
local GROUP_GRAPHICS = "graphics"
local KEY_XRAY = "xrayMode"
local KEY_LAVA = "lavaCull"
local GROUP_GAMEPLAY = "gameplay"
-- 功能开关组：7 个两档开关 + 2 个按钮（档位 1 = 关，2 = 开）
local KEY_RUN = "runMode"
local KEY_LINES = "gridLines"
local KEY_HUD = "hudReadout"
local KEY_CHEAT = "jeiCheat"
local KEY_DUMP = "dumpSnapshot"
local KEY_RULES = "victoryCheck"
local KEY_LOCK = "controlLock"
local KEY_OPEN_KB = "openKeybinds"
-- 开关键名表（Sync 落地 / 反向同步 / 偏好恢复共用同一份顺序）
local TOGGLE_KEYS = { KEY_RUN, KEY_LINES, KEY_HUD, KEY_CHEAT, KEY_RULES, KEY_LOCK }
local BUTTON_KEYS = { KEY_DUMP, KEY_OPEN_KB }
local KNOWN_KEYS = { [KEY_AUTO] = true, [KEY_QUALITY] = true, [KEY_CAVE_BG] = true, [KEY_NIGHT_MASK] = true,
    [KEY_LOD] = true, [KEY_BAR_INTERVAL] = true, [KEY_XRAY] = true, [KEY_LAVA] = true }
-- 进个人偏好桶的键（胜利检查是共享状态，走 data.mcfRules，不进桶）
local PREF_KEYS = { [KEY_RUN] = true, [KEY_LINES] = true, [KEY_HUD] = true,
    [KEY_CHEAT] = true, [KEY_LOCK] = true }
local i
for i = 1, #TOGGLE_KEYS do KNOWN_KEYS[TOGGLE_KEYS[i]] = true end
for i = 1, #BUTTON_KEYS do KNOWN_KEYS[BUTTON_KEYS[i]] = true end
-- 与 config/ore.lua 的 XrayMode / XrayLavaMode 保持一致
local DEFAULT_XRAY = 1
local DEFAULT_LAVA = 1
-- 画质默认档位：3 = 高（1 低 / 2 中 / 3 高 / 4 最高）
local DEFAULT_QUALITY = (Grid and Grid.QualityConfig and Grid.QualityConfig.DefaultPreset) or 3
-- 框架还没就绪时的重探间隔（物理帧；25 帧 = 1 秒）
local RETRY_FRAMES = 25
local state = {
    registered = false,  -- 模组 + 设置项 + 监听器都已注册
    synced = false,      -- 本局是否已把面板现值落到 Ore.Xray
    applying = false,    -- 正在执行面板下发（避免回推造成通知环）
    triedFrame = nil,
    failureLogged = false,
    bootLogged = false,
    readyLogged = false,
    probed = false,
    availBootLogged = false, -- 注册时是否已打过一次可用性诊断
    xrayAllowed = nil,   -- 透视设置当前是否可用（无调试权限时禁用）
    lavaAvailable = nil, -- 下界岩浆剔除设置当前是否可用（nil = 还没算过）
    prefsRestored = false, -- 本局是否已把偏好桶写回面板
    panelOpen = nil,     -- 设置面板当前是否开着（轮询结果，nil = 还没问过）
    linesAllowed = nil,  -- 网格线设置是否可用（无调试权限时禁用）
    cheatAllowed = nil,  -- JEI 作弊设置是否可用
    rulesAllowed = nil,  -- 胜利检查设置是否可用
    dumpAllowed = nil,   -- 快照导出按钮是否可用
}
-- 诊断日志：优先 log.txt（与其它模块一致的 [MCF.*] 前缀）
local function Diag(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, text) end
end
-- 调用端 SDK 在引导阶段已 dofile 进来（引擎禁止运行期 dofile，这里只做存在性检查）
local function EnsureClient()
    return type(MSFClient) == "table"
end
-- 引擎各版本对脚本名的匹配形态不完全一致：优先用带 mods/ 的小写注册名，
-- 探不通再退回裸目录名。探通一次后 Target 固定下来，后续都走这一条。
local TARGETS = { "mods/_msf/script.lua", "_MSF/script.lua", "mods/_MSF/script.lua" }
local function ReadyClient()
    if type(MSFClient) ~= "table" then return false end
    if MSFClient.IsReady() == true then return true end
    local i
    for i = 1, #TARGETS do
        if MSFClient.Target ~= TARGETS[i] then
            MSFClient.Target = TARGETS[i]
            if MSFClient.IsReady() == true then
                Diag("[MCF.MSF] framework target = " .. TARGETS[i])
                return true
            end
        end
    end
    return false
end
-- ===== 画质设置文案（三语）=====
local LABEL_QUALITY = {
    Chinese = "画质",
    English = "Graphics quality",
    Russian = "Качество графики",
}
local HINT_QUALITY = {
    Chinese = "低 / 中 / 高 / 最高：调节方块背景、夜晚黑幕、LOD 与血条名称跟踪间隔（默认高）",
    English = "Low / Medium / High / Ultra: cave background, night mask, LOD and name/bar tracking interval (default High)",
    Russian = "Низкое / Среднее / Высокое / Макс.: фон пещер, ночная маска, LOD и интервал полос (по умолчанию Высокое)",
}
local TEXTS_QUALITY = {
    low = { Chinese = "低", English = "Low", Russian = "Низкое" },
    medium = { Chinese = "中", English = "Medium", Russian = "Среднее" },
    high = { Chinese = "高", English = "High", Russian = "Высокое" },
    ultra = { Chinese = "最高", English = "Ultra", Russian = "Максимальное" },
}
-- ===== 画质手动开关文案（三语）=====
local LABEL_CAVE_BG = {
    Chinese = "方块背景",
    English = "Block background",
    Russian = "Фон блоков",
}
local HINT_CAVE_BG = {
    Chinese = "洞穴 / 暗处方块的背景层（默认开）",
    English = "Background layer for blocks in caves / darkness (default On)",
    Russian = "Фоновый слой блоков в пещерах и темноте (по умолчанию Вкл)",
}
local LABEL_NIGHT_MASK = {
    Chinese = "夜晚黑幕",
    English = "Night mask",
    Russian = "Ночная маска",
}
local HINT_NIGHT_MASK = {
    Chinese = "夜晚屏幕黑幕（默认开；关闭时删除全部黑幕控件）",
    English = "Night darkness screen mask (default On; turning off deletes all mask controls)",
    Russian = "Ночное затемнение экрана (по умолчанию Вкл; при выключении удаляет маску)",
}
local LABEL_LOD = {
    Chinese = "LOD 技术",
    English = "LOD",
    Russian = "LOD",
}
local HINT_LOD = {
    Chinese = "远景缩放的方块 LOD（默认关）",
    English = "Zoom-based block LOD (default Off)",
    Russian = "LOD блоков при отдалении (по умолчанию Выкл)",
}
local LABEL_BAR_INTERVAL = {
    Chinese = "血条和名称更新间隔",
    English = "Name/bar update interval",
    Russian = "Интервал обновления полос и имён",
}
local HINT_BAR_INTERVAL = {
    Chinese = "血条与名称位置每隔多少物理帧检查一次（1–25 帧，默认 10）",
    English = "Physics frames between name/bar position checks (1–25, default 10)",
    Russian = "Кадров физики между проверками полос и имён (1–25, по умолчанию 10)",
}
local UNIT_FRAMES = { Chinese = "帧", English = "frames", Russian = "кадр." }
local LABEL_LAVA = {
    Chinese = "下界岩浆矿物剔除",
    English = "Nether lava culling",
    Russian = "Скрытие лавы Нижнего мира",
}
local HINT_LAVA = {
    Chinese = "关闭 / 随透视 / 始终遮挡：遮挡程度逐级增大",
    English = "Off / Follow X-ray / Always: increasingly hidden",
    Russian = "Выкл / По X-ray / Всегда: скрытие лавы растёт",
}
local TEXTS_LAVA = {
    off = { Chinese = "关闭", English = "Off", Russian = "Выкл" },
    follow = { Chinese = "随透视", English = "Follow X-ray", Russian = "По X-ray" },
    always = { Chinese = "始终遮挡", English = "Always hidden", Russian = "Всегда скрыта" },
}
local LABEL_XRAY = {
    Chinese = "Xray 矿物透视",
    English = "X-ray ore vision",
    Russian = "X-ray обзор руд",
}
local HINT_XRAY = {
    Chinese = "仅裸露 / 鼠标附近 / 全图可见：透视范围逐级增大",
    English = "Exposed / Nearby / All: increasing reveal range",
    Russian = "Открытые / Рядом / Всё: диапазон обзора растёт",
}
local TEXTS_XRAY = {
    exposed = { Chinese = "仅裸露", English = "Exposed only", Russian = "Только открытые" },
    nearby = { Chinese = "鼠标附近", English = "Near cursor", Russian = "Рядом с курсором" },
    all = { Chinese = "全图可见", English = "All visible", Russian = "Вся карта" },
}
-- 岩浆剔除设置的条件禁用原因
local REASON_DIM_MODE = {
    Chinese = "当前模式禁用其他维度",
    English = "Other dimensions are disabled in this mode",
    Russian = "В этом режиме другие измерения отключены",
}
local REASON_DIM_MOD = {
    Chinese = "未安装下界维度拓展（_MCF_nether）",
    English = "Nether dimension add-on not installed (_MCF_nether)",
    Russian = "Дополнение Нижнего мира не установлено (_MCF_nether)",
}
-- 透视设置的条件禁用原因（与 N 键同口径）
local REASON_DEBUG = {
    Chinese = "需要调试权限：Skirmish / Sandbox，或多人局启用调试模组 3776674378",
    English = "Requires debug access: Skirmish / Sandbox, or debug mod 3776674378 in multiplayer",
    Russian = "Нужен доступ отладки: Skirmish / Sandbox или мод отладки 3776674378",
}
-- ===== 功能开关组文案（三语）=====
-- 两档开关通用档位文案
local LEVELS_OFFON = { { value = 1, text = "off" }, { value = 2, text = "on" } }
local TEXTS_OFFON = {
    off = { Chinese = "关", English = "Off", Russian = "Выкл" },
    on = { Chinese = "开", English = "On", Russian = "Вкл" },
}
local LABEL_RUN = {
    Chinese = "奔跑模式",
    English = "Sprint mode",
    Russian = "Режим бега",
}
local HINT_RUN = {
    Chinese = "按住奔跑：按住 Shift/Ctrl 才跑；按下切换：按一下保持奔跑（与 Alt+B 同一开关）",
    English = "Hold: run while Shift/Ctrl is held; Toggle: press once to keep running (same as Alt+B)",
    Russian = "Удержание: бег при зажатом Shift/Ctrl; Переключение: нажал — бежит (как Alt+B)",
}
local TEXTS_RUN = {
    hold = { Chinese = "按住奔跑", English = "Hold", Russian = "Удержание" },
    toggle = { Chinese = "按下切换", English = "Toggle", Russian = "Переключение" },
}
local LABEL_LINES = {
    Chinese = "网格线显示",
    English = "Grid lines",
    Russian = "Сетка блоков",
}
local HINT_LINES = {
    Chinese = "显示全图方块网格线（与 Ctrl+G 同一开关）",
    English = "Show the block grid overlay (same switch as Ctrl+G)",
    Russian = "Показать сетку блоков (как Ctrl+G)",
}
local LABEL_HUD = {
    Chinese = "网格 HUD 读数",
    English = "Grid HUD readout",
    Russian = "Показания сетки (HUD)",
}
local HINT_HUD = {
    Chinese = "屏幕上的坐标 / 维度读数面板（与 Ctrl+F 同一开关）",
    English = "On-screen coordinate / dimension readout (same switch as Ctrl+F)",
    Russian = "Панель координат и измерений (как Ctrl+F)",
}
local LABEL_CHEAT = {
    Chinese = "JEI 作弊模式",
    English = "JEI cheat mode",
    Russian = "Читы JEI",
}
local HINT_CHEAT = {
    Chinese = "开启后左键点击 JEI 物品列表直接拿取（与 Ctrl+J 同一开关）",
    English = "Left-click JEI items to grab them directly (same switch as Ctrl+J)",
    Russian = "ЛКМ по предметам JEI выдаёт их (как Ctrl+J)",
}
local LABEL_DUMP = {
    Chinese = "全图方块快照写日志",
    English = "Dump map snapshot to log",
    Russian = "Снимок карты в лог",
}
local HINT_DUMP = {
    Chinese = "把当前全图方块布局写成字符画日志（即 Ctrl+P）",
    English = "Writes the current map layout to the log as ASCII (Ctrl+P)",
    Russian = "Записать раскладку карты в лог (Ctrl+P)",
}
local BUTTON_DUMP = { Chinese = "导出快照", English = "Dump now", Russian = "Снимок" }
local LABEL_RULES = {
    Chinese = "胜利检查",
    English = "Victory check",
    Russian = "Проверка победы",
}
local HINT_RULES = {
    Chinese = "关闭后不再判定胜负，全端生效（与 Ctrl+W 同一开关）",
    English = "Disables win/lose checks for everyone (same switch as Ctrl+W)",
    Russian = "Отключает проверку победы для всех (как Ctrl+W)",
}
local TEXTS_RULES = {
    off = { Chinese = "关闭检查", English = "Check off", Russian = "Выкл" },
    on = { Chinese = "开启检查", English = "Check on", Russian = "Вкл" },
}
local LABEL_LOCK = {
    Chinese = "锁定游戏操控",
    English = "Lock game controls",
    Russian = "Блокировка управления",
}
local HINT_LOCK = {
    Chinese = "锁定时模组持有镜头、按键不动视角（与 Ctrl+L 同一开关）",
    English = "While locked the mod holds the camera and keys cannot move it (same as Ctrl+L)",
    Russian = "В блокировке камера закреплена (как Ctrl+L)",
}
local TEXTS_LOCK = {
    off = { Chinese = "已解锁", English = "Unlocked", Russian = "Свободно" },
    on = { Chinese = "已锁定", English = "Locked", Russian = "Заблокировано" },
}
local LABEL_OPEN_KB = {
    Chinese = "打开键位面板",
    English = "Open keybinds panel",
    Russian = "Открыть клавиши",
}
local HINT_OPEN_KB = {
    Chinese = "打开屏幕上的键位总览 UI（即 F8 面板）",
    English = "Opens the on-screen keybind overview UI (the F8 panel)",
    Russian = "Открывает экранную панель клавиш (F8)",
}
local BUTTON_OPEN_KB = { Chinese = "打开面板", English = "Open panel", Russian = "Открыть" }
-- 功能开关注册表：gate = 可用条件（nil = 无限制），与原快捷键同一口径
local TOGGLES = {
    { key = KEY_RUN, order = 1, label = LABEL_RUN, hint = HINT_RUN,
        levels = { { value = 1, text = "hold" }, { value = 2, text = "toggle" } },
        texts = TEXTS_RUN, default = 1 },
    { key = KEY_LINES, order = 2, label = LABEL_LINES, hint = HINT_LINES,
        levels = LEVELS_OFFON, texts = TEXTS_OFFON, default = 1, gate = "debug" },
    { key = KEY_HUD, order = 3, label = LABEL_HUD, hint = HINT_HUD,
        levels = LEVELS_OFFON, texts = TEXTS_OFFON, default = 1 },
    { key = KEY_CHEAT, order = 4, label = LABEL_CHEAT, hint = HINT_CHEAT,
        levels = LEVELS_OFFON, texts = TEXTS_OFFON, default = 1, gate = "debug" },
    { key = KEY_RULES, order = 5, label = LABEL_RULES, hint = HINT_RULES,
        levels = { { value = 1, text = "off" }, { value = 2, text = "on" } },
        texts = TEXTS_RULES, default = 2, gate = "rules" },
    { key = KEY_LOCK, order = 6, label = LABEL_LOCK, hint = HINT_LOCK,
        levels = { { value = 1, text = "off" }, { value = 2, text = "on" } },
        texts = TEXTS_LOCK, default = 2 },
}
local BUTTONS = {
    { key = KEY_DUMP, order = 7, label = LABEL_DUMP, hint = HINT_DUMP,
        button = BUTTON_DUMP, gate = "debug" },
-- 需求 2026-11-23：键位面板入口置顶（排到设置列表第一行）
    { key = KEY_OPEN_KB, order = 0, label = LABEL_OPEN_KB, hint = HINT_OPEN_KB,
        button = BUTTON_OPEN_KB },
}
-- 透视是否可用：直接复用 Ore.Xray 的判定（和 N 键完全同一份逻辑）
function Bridge.DebugAllowed()
    if type(Ore) == "table" and type(Ore.Xray) == "table"
        and type(Ore.Xray.DebugAllowed) == "function" then
        local ok, allowed = MCF_Invoke(Ore.Xray.DebugAllowed)
        return ok and allowed == true
    end
    if type(Grid) == "table" and type(Grid.Input) == "table"
        and type(Grid.Input.DebugKeysAllowed) == "function" then
        local ok, allowed = MCF_Invoke(Grid.Input.DebugKeysAllowed)
        return ok and allowed == true
    end
    return false
end
-- 下界岩浆剔除的可用条件：有下界维度 + 当前模式允许其他维度
function Bridge.LavaAvailability()
    if type(Dim) ~= "table" then return false, REASON_DIM_MOD end
    if type(Dim.Policy) == "table" and type(Dim.Policy.Disabled) == "function" then
        local ok, disabled = MCF_Invoke(Dim.Policy.Disabled)
        if ok and disabled == true then return false, REASON_DIM_MODE end
    end
    local ok, def = MCF_Invoke(Dim.Def, "nether")
    if not ok or type(def) ~= "table" then return false, REASON_DIM_MOD end
    return true
end
-- 功能开关的可用条件（与原快捷键同口径；nil = 无限制）
local function GateAllowed(gate)
    if gate == nil then return true end
    if gate == "debug" then return Bridge.DebugAllowed() end
    if gate == "rules" then
        if type(Grid) == "table" and type(Grid.Input) == "table"
            and type(Grid.Input.RulesAllowed) == "function" then
            local ok, allowed = MCF_Invoke(Grid.Input.RulesAllowed)
            return ok and allowed == true
        end
        return false
    end
    return true
end
-- 本机玩家 id（稳定 id，无人操控返回 nil）；偏好桶用它当 key
local function LocalPid()
    if type(actors_controlled) ~= "function" then return nil end
    local ok, pid = MCF_Invoke(actors_controlled)
    if not ok or pid == false or pid == nil then return nil end
    return tostring(pid)
end
-- 写本机偏好桶：data.mcfMsfPrefs[pid]（值变了才写，避免每帧动 data）
local function SavePref(key, value)
    if not PREF_KEYS[key] then return end
    if type(data) ~= "table" then return end
    local pid = LocalPid()
    if pid == nil then return end
    data.mcfMsfPrefs = data.mcfMsfPrefs or {}
    local bucket = data.mcfMsfPrefs[pid]
    if type(bucket) ~= "table" then
        bucket = {}
        data.mcfMsfPrefs[pid] = bucket
    end
    if bucket[key] == value then return end
    bucket[key] = value
end
-- 读本机偏好桶（没有记录返回 nil）
local function ReadPref(key)
    if type(data) ~= "table" or type(data.mcfMsfPrefs) ~= "table" then return nil end
    local pid = LocalPid()
    if pid == nil then return nil end
    local bucket = data.mcfMsfPrefs[pid]
    if type(bucket) ~= "table" then return nil end
    return bucket[key]
end
-- 无权限 / 恢复偏好时直接写面板值（行处于禁用态也要能写，所以带 force）
local function ForcePanel(key, value)
    if type(MSFClient) ~= "table" or type(MSFClient.Call) ~= "function" then return end
    MSFClient.Call("MSF_SetValue", {
        modId = MOD_ID,
        key = key,
        value = value,
        event = "commit",
        source = "api",
        force = true,
    })
end
-- 切换画质档位后把四个手动开关的生效值回写面板（source=api 不会触发再次落地）
local function PushQualityOverrides()
    if type(Grid) ~= "table" or type(Grid.Graphics) ~= "table" then return end
    if type(Grid.Graphics.GetOverrides) ~= "function" then return end
    local ok, ov = MCF_Invoke(Grid.Graphics.GetOverrides)
    if not ok or type(ov) ~= "table" then return end
    ForcePanel(KEY_CAVE_BG, ov.caveBg == true and 2 or 1)
    ForcePanel(KEY_NIGHT_MASK, ov.nightMask == true and 2 or 1)
    ForcePanel(KEY_LOD, ov.lod == true and 2 or 1)
    ForcePanel(KEY_BAR_INTERVAL, tonumber(ov.barInterval) or 10)
end
-- 按钮类设置：只在 action 事件里执行，不落任何值
local function RunAction(key)
    if key == KEY_DUMP then
        if Bridge.DebugAllowed() ~= true then return false end
        if type(Grid) == "table" and type(Grid.DebugDump) == "table"
            and type(Grid.DebugDump.Dump) == "function" then
            local ok = MCF_Invoke(Grid.DebugDump.Dump)
            Diag("[MCF.MSF] snapshot dump requested ok=" .. tostring(ok))
            return ok == true
        end
        return false
    end
    if key == KEY_OPEN_KB then
-- 打开屏幕上的键位 UI（F8 面板）；设置界面保持打开，两层并存
        if type(Grid) == "table" and type(Grid.Hotkeys) == "table"
            and Grid.Hotkeys.visible ~= true
            and type(Grid.Hotkeys.Toggle) == "function" then
            MCF_Invoke(Grid.Hotkeys.Toggle)
        end
        return true
    end
    return false
end
-- 各开关的本机实时状态（档位值；nil = 该功能模块当前不可用）
local function LiveLevel(key)
    if key == KEY_AUTO then return Grid and Grid.Graphics and Grid.Graphics.auto and 2 or 1 end
    if key == KEY_QUALITY then
        if type(Grid) == "table" and type(Grid.Graphics) == "table" then
            return tonumber(Grid.Graphics.selected)
        end
        return nil
    end
    if key == KEY_CAVE_BG or key == KEY_NIGHT_MASK or key == KEY_LOD or key == KEY_BAR_INTERVAL then
        if type(Grid) ~= "table" or type(Grid.Graphics) ~= "table"
            or type(Grid.Graphics.manual) ~= "table" then
            return nil
        end
        local manual = Grid.Graphics.manual
        if key == KEY_CAVE_BG then return manual.caveBg == true and 2 or 1 end
        if key == KEY_NIGHT_MASK then return manual.nightMask == true and 2 or 1 end
        if key == KEY_LOD then return manual.lod == true and 2 or 1 end
        return tonumber(manual.barInterval)
    end
    if key == KEY_RUN then
        local actors = (type(MCFActors) == "table") and MCFActors or nil
        if type(actors) == "table" and type(actors.SprintModeIsHold) == "function" then
            local ok, hold = MCF_Invoke(actors.SprintModeIsHold)
            if ok then
                if hold == true then return 1 end
                return 2
            end
        end
        return nil
    end
    if key == KEY_LINES or key == KEY_HUD then
        local field = (key == KEY_LINES) and "Visualize" or "HudShow"
        if type(Grid) == "table" and type(Grid.config) == "table" then
            return (Grid.config[field] == true) and 2 or 1
        end
        return nil
    end
    if key == KEY_CHEAT then
        local jei = nil
        if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table" then
            jei = MCFPlayers.UI.JEI
        end
        if type(jei) == "table" and type(jei.CheatActive) == "function" then
            local ok, active = MCF_Invoke(jei.CheatActive)
            if ok then
                if active == true then return 2 end
                return 1
            end
        end
        return nil
    end
    if key == KEY_RULES then
        if type(mcf_rules_is_enabled) == "function" then
            local ok, enabled = MCF_Invoke(mcf_rules_is_enabled)
            if ok then
                if enabled == true then return 2 end
                return 1
            end
        end
        return nil
    end
    if key == KEY_LOCK then
        local ui = (type(MCFPlayers) == "table") and MCFPlayers.UIState or nil
        if type(ui) == "table" and type(ui.IsUserLocked) == "function" then
            local ok, locked = MCF_Invoke(ui.IsUserLocked)
            if ok then
                if locked == true then return 2 end
                return 1
            end
        end
        return nil
    end
    return nil
end
-- 各开关的注册默认档（reset 事件 / 值缺失时的回落口径）
local TOGGLE_DEFAULTS = {
    [KEY_QUALITY] = DEFAULT_QUALITY,
    [KEY_AUTO] = autoOptions.DefaultOn and 2 or 1,
    [KEY_CAVE_BG] = 2, [KEY_NIGHT_MASK] = 2, [KEY_LOD] = 1, [KEY_BAR_INTERVAL] = 10,
    [KEY_RUN] = 1, [KEY_LINES] = 1, [KEY_HUD] = 1,
    [KEY_CHEAT] = 1, [KEY_RULES] = 2, [KEY_LOCK] = 2,
}
-- 把一个设置值落到本机功能模块（面板下发 / 恢复 / 同步共用这一条路）
local function ApplyValue(key, value)
    local number = tonumber(value)
    if number == nil then number = TOGGLE_DEFAULTS[key] or 1 end
    state.applying = true
    if key == KEY_AUTO then
        if Grid and Grid.Graphics and Grid.Graphics.SetAuto then
            MCF_Invoke(Grid.Graphics.SetAuto, number >= 2)
        end
    elseif key == KEY_QUALITY then
-- 画质档位：交给 Grid.Graphics 用档位默认值重写四个手动开关并同步世界 / 血条
        local preset = math.floor(number)
        if preset < 1 or preset > 4 then preset = DEFAULT_QUALITY end
        if type(Grid) == "table" and type(Grid.Graphics) == "table"
            and type(Grid.Graphics.SetPreset) == "function" then
            MCF_Invoke(Grid.Graphics.SetPreset, preset, "msf")
        end
    elseif key == KEY_CAVE_BG or key == KEY_NIGHT_MASK or key == KEY_LOD then
-- 手动开关：单独覆盖方块背景 / 夜晚黑幕 / LOD（1 关 / 2 开）
        if type(Grid) == "table" and type(Grid.Graphics) == "table"
            and type(Grid.Graphics.SetOption) == "function" then
            MCF_Invoke(Grid.Graphics.SetOption, key, math.floor(number), "msf")
        end
    elseif key == KEY_BAR_INTERVAL then
-- 血条和名称更新间隔：手动覆盖物理帧采样间隔（1–25 帧）
        local lo, hi = 1, 25
        local qc = (type(Grid) == "table") and Grid.QualityConfig or nil
        if type(qc) == "table" then
            lo = math.floor(tonumber(qc.BarIntervalMin) or lo)
            hi = math.floor(tonumber(qc.BarIntervalMax) or hi)
        end
        local frames = math.floor(number)
        if frames < lo then frames = lo elseif frames > hi then frames = hi end
        if type(Grid) == "table" and type(Grid.Graphics) == "table"
            and type(Grid.Graphics.SetOption) == "function" then
            MCF_Invoke(Grid.Graphics.SetOption, "barInterval", frames, "msf")
        end
    elseif key == KEY_XRAY then
        if type(Ore) ~= "table" or type(Ore.Xray) ~= "table" then
            state.applying = false
            return false
        end
-- 无调试权限：面板存量值（上一局 / 调试局设过 2、3）不许带进多人战局。
-- 同时把面板显示也拉回实际生效值（该行此时是禁用态，写值要 force）。
        if not Bridge.DebugAllowed() then
            if math.floor(number) ~= DEFAULT_XRAY then
                ForcePanel(KEY_XRAY, DEFAULT_XRAY)
            end
            number = DEFAULT_XRAY
        end
        if type(Ore.Xray.SetMode) == "function" then
            MCF_Invoke(Ore.Xray.SetMode, math.floor(number))
        end
    elseif key == KEY_LAVA then
        if type(Ore) ~= "table" or type(Ore.Xray) ~= "table"
            or type(Ore.Xray.SetLavaMode) ~= "function" then
            state.applying = false
            return false
        end
        MCF_Invoke(Ore.Xray.SetLavaMode, math.floor(number))
    elseif key == KEY_RUN then
        local actors = (type(MCFActors) == "table") and MCFActors or nil
        if type(actors) == "table" and type(actors.SetSprintMode) == "function" then
            local mode = "hold"
            if math.floor(number) >= 2 then mode = "toggle" end
            MCF_Invoke(actors.SetSprintMode, mode)
        end
    elseif key == KEY_LINES then
        local want = math.floor(number) >= 2
-- 无调试权限：开关不许带进受限战局，面板显示一并拉回关（同 xray 口径）
        if want and Bridge.DebugAllowed() ~= true then
            want = false
            ForcePanel(KEY_LINES, 1)
        end
        if type(Grid) == "table" and type(Grid.config) == "table" then
            Grid.config.Visualize = want
        end
    elseif key == KEY_HUD then
        local want = math.floor(number) >= 2
        if type(Grid) == "table" and type(Grid.config) == "table"
            and type(Grid.Hud) == "table" then
            if Grid.config.HudShow ~= want then
                Grid.config.HudShow = want
                if want then
                    if type(Grid.Hud.Load) == "function" then MCF_Invoke(Grid.Hud.Load) end
                    if type(Grid.Hud.Update) == "function" then MCF_Invoke(Grid.Hud.Update) end
                elseif type(Grid.Hud.Unload) == "function" then
                    MCF_Invoke(Grid.Hud.Unload)
                end
            end
        end
    elseif key == KEY_CHEAT then
        local want = math.floor(number) >= 2
-- 每局 ResetCheat 会把 cheatOn 清空再按 Settings.JEI.cheat 懒加载，
-- 所以两处都要写：本局立即生效 + 重开局后的懒加载口径一致。
        if want and Bridge.DebugAllowed() ~= true then
            want = false
            ForcePanel(KEY_CHEAT, 1)
        end
        local settings = (type(MCFActors) == "table") and MCFActors.Settings or nil
        if type(settings) == "table" and type(settings.JEI) == "table" then
            settings.JEI.cheat = want
        end
        local jei = nil
        if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table" then
            jei = MCFPlayers.UI.JEI
        end
        if type(jei) == "table" then jei.cheatOn = want end
    elseif key == KEY_RULES then
-- 胜利检查是共享状态：set_enabled 自带全端广播，这里只发意图
        if type(mcf_rules_set_enabled) == "function" then
            MCF_Invoke(mcf_rules_set_enabled, math.floor(number) >= 2)
        end
    elseif key == KEY_LOCK then
        local ui = (type(MCFPlayers) == "table") and MCFPlayers.UIState or nil
        if type(ui) == "table" and type(ui.SetUserLock) == "function" then
            MCF_Invoke(ui.SetUserLock, math.floor(number) >= 2, true)
        end
    end
    state.applying = false
    return true
end
Bridge.ApplyValue = ApplyValue
-- 从框架读回当前值并落地（进局 / 重注册后各一次）
function Bridge.Sync()
    if not state.registered then return false end
    if type(MSFClient) ~= "table" or type(MSFClient.Call) ~= "function" then return false end
    local result = MSFClient.Call("MSF_GetValues", { modId = MOD_ID })
    if type(result) ~= "table" or result.ok ~= true or type(result.value) ~= "table" then
        return false
    end
    local values = result.value
    local graphics = Grid and Grid.Graphics -- 临时合并画质预设与手动覆盖的下发
    if graphics then graphics.restoring = true end
    if values[KEY_QUALITY] ~= nil then ApplyValue(KEY_QUALITY, values[KEY_QUALITY]) end
-- 手动开关在档位之后落地，保留玩家单独调过的方块背景 / 夜晚黑幕 / LOD / 血条间隔
    if values[KEY_CAVE_BG] ~= nil then ApplyValue(KEY_CAVE_BG, values[KEY_CAVE_BG]) end
    if values[KEY_NIGHT_MASK] ~= nil then ApplyValue(KEY_NIGHT_MASK, values[KEY_NIGHT_MASK]) end
    if values[KEY_LOD] ~= nil then ApplyValue(KEY_LOD, values[KEY_LOD]) end
    if values[KEY_BAR_INTERVAL] ~= nil then ApplyValue(KEY_BAR_INTERVAL, values[KEY_BAR_INTERVAL]) end
    if graphics then
        graphics.restoring = false
        ApplyValue(KEY_AUTO, values[KEY_AUTO])
    end
    if values[KEY_LAVA] ~= nil then ApplyValue(KEY_LAVA, values[KEY_LAVA]) end
    if values[KEY_XRAY] ~= nil then ApplyValue(KEY_XRAY, values[KEY_XRAY]) end
    local i
    for i = 1, #TOGGLE_KEYS do
        local key = TOGGLE_KEYS[i]
-- 胜利检查是共享状态：面板值只是本机显示，不能当权威往全端广播，
-- 落地一律走反向同步（面板跟共享状态），只有玩家点击才发 set_enabled
        if key == KEY_HUD and Grid.DebugPanelConfig and Grid.DebugPanelConfig.OpenOnLoad then
            ForcePanel(KEY_HUD, Grid.config.HudShow and 2 or 1)
        elseif key ~= KEY_RULES and values[key] ~= nil then
            ApplyValue(key, values[key])
        end
    end
    state.synced = true
    return true
end
-- 按当前模式 / 维度拓展刷新岩浆剔除设置的禁用状态（只在下发值变化时调 SDK）
local function ApplySettingAvailability()
    if type(MSFClient) ~= "table" or type(MSFClient.Disable) ~= "function" then return end
-- 透视：无调试权限（多人局未启用调试模组 / 非 Skirmish）时禁用并回落模式 1
    local xrayEnabled = Bridge.DebugAllowed()
    if state.xrayAllowed ~= xrayEnabled then
        state.xrayAllowed = xrayEnabled
        if xrayEnabled then
            MSFClient.Enable(MOD_ID, KEY_XRAY)
            Diag("[MCF.MSF] setting enabled: xrayMode")
        else
            MSFClient.Disable(MOD_ID, KEY_XRAY, REASON_DEBUG)
            Diag("[MCF.MSF] setting disabled: xrayMode")
            if type(Ore) == "table" and type(Ore.Xray) == "table"
                and type(Ore.Xray.SetMode) == "function" then
-- 读当前面板值再走 ApplyValue：会把模式与面板显示一起拉回 1
                local current = MSFClient.Call("MSF_GetValue", { modId = MOD_ID, key = KEY_XRAY })
                local value = DEFAULT_XRAY
                if type(current) == "table" and current.ok == true then
                    value = tonumber(current.value) or DEFAULT_XRAY
                end
                ApplyValue(KEY_XRAY, value)
            end
        end
    end
    local enabled, reason = Bridge.LavaAvailability()
    if state.lavaAvailable ~= enabled then
        state.lavaAvailable = enabled
        if enabled then
            MSFClient.Enable(MOD_ID, KEY_LAVA)
            Diag("[MCF.MSF] setting enabled: lavaCull")
        else
            MSFClient.Disable(MOD_ID, KEY_LAVA, reason)
            Diag("[MCF.MSF] setting disabled: lavaCull")
        end
    end
-- 功能开关组里受权限门控制的条目：权限变化才调 SDK（其余开关无门，不在此列）
    local gated = {
        { key = KEY_LINES, field = "linesAllowed", gate = "debug" },
        { key = KEY_CHEAT, field = "cheatAllowed", gate = "debug" },
        { key = KEY_DUMP, field = "dumpAllowed", gate = "debug" },
        { key = KEY_RULES, field = "rulesAllowed", gate = "rules" },
    }
    local i
    for i = 1, #gated do
        local def = gated[i]
        local allowed = GateAllowed(def.gate)
        if state[def.field] ~= allowed then
            state[def.field] = allowed
            if allowed then
                MSFClient.Enable(MOD_ID, def.key)
                Diag("[MCF.MSF] setting enabled: " .. def.key)
            else
                MSFClient.Disable(MOD_ID, def.key, REASON_DEBUG)
                Diag("[MCF.MSF] setting disabled: " .. def.key)
            end
        end
    end
end
-- 跨游戏重启的偏好恢复：把桶里的本机选择写回面板，再交 Sync 统一落地。
-- 同一游戏进程内 MSF 面板值本来就在，这一步是幂等空操作；重启后由桶恢复。
-- 胜利检查不进桶：真实状态在共享 data.mcfRules，面板由反向同步跟上。
function Bridge.RestorePrefs()
    if state.prefsRestored then return end
    local pid = LocalPid()
    if pid == nil then return end
    state.prefsRestored = true
    local i
    for i = 1, #TOGGLE_KEYS do
        local key = TOGGLE_KEYS[i]
        if PREF_KEYS[key] then
            local value = ReadPref(key)
            if value ~= nil then ForcePanel(key, value) end
        end
    end
-- 面板值被改过：标记未同步，让下一帧的 Sync 把新值落到各功能模块
    state.synced = false
end
-- 反向同步：快捷键 / F8 面板改了状态时，把面板显示与偏好桶一起跟上。
-- 与 PushXrayMode 同一套防回环：推面板时 state.applying 置真。
local function PushToggle(key)
    if not state.registered or state.applying then return end
    if type(MSFClient) ~= "table" or type(MSFClient.Call) ~= "function" then return end
    local live = LiveLevel(key)
    if live == nil then return end
    local result = MSFClient.Call("MSF_GetValue", { modId = MOD_ID, key = key })
    if type(result) ~= "table" or result.ok ~= true then return end
    if tonumber(result.value) == live then return end
    state.applying = true
    ForcePanel(key, live)
    state.applying = false
    SavePref(key, live)
end
-- 注册模组 / 分组 / 设置项 / 监听器（全部幂等，可每局重调）
local function RegisterAll()
    if not EnsureClient() then return false end
    if ReadyClient() ~= true then
        if not state.readyLogged then
            state.readyLogged = true
            Diag("[MCF.MSF] framework not ready: target=" .. tostring(MSFClient.Target))
        end
        return false
    end
    MSFClient.RegisterMod({
        sourceId = MOD_ID,
        name = "Forts Minecraft (MCF)",
        display = {
            Chinese = "Forts 我的世界",
            English = "Forts Minecraft",
            Russian = "Forts Майнкрафт",
        },
        order = 10,
    })
    MSFClient.AddGroup({
        modId = MOD_ID,
        key = GROUP_GRAPHICS,
        label = { Chinese = "画质", English = "Graphics", Russian = "Графика" },
        order = 0,
    })
    local qualityDef = {
        modId = MOD_ID,
        key = KEY_QUALITY,
        type = "level",
        label = LABEL_QUALITY,
        hint = HINT_QUALITY,
        order = 1,
        levels = {
            { value = 1, text = "low" },
            { value = 2, text = "medium" },
            { value = 3, text = "high" },
            { value = 4, text = "ultra" },
        },
        texts = TEXTS_QUALITY,
        default = DEFAULT_QUALITY,
    }
    local quality = MSFClient.AddSetting(qualityDef)
    local autoSetting = MSFClient.AddSetting({ -- 本机自动调节项
        modId = MOD_ID, key = KEY_AUTO, type = "level", order = 6,
        label = { Chinese = "自动画质", English = "Auto quality", Russian = "Автокачество" },
        hint = {
            Chinese = "持续低帧时降档，帧率稳定后恢复至所选档。手动调整即退出，LOD 保持不变。Ctrl+F 查看实际档位。",
            English = "Adapts up to your preset. Manual edits exit auto. LOD stays fixed. Ctrl+F shows the active level.",
            Russian = "Предел — выбранный уровень. Ручное изменение отключает авторежим. LOD не меняется. Уровень виден по Ctrl+F.",
        },
        levels = LEVELS_OFFON, texts = TEXTS_OFFON, default = autoOptions.DefaultOn and 2 or 1,
    })
    local qCave = MSFClient.AddSetting({
        modId = MOD_ID,
        key = KEY_CAVE_BG,
        type = "level",
        label = LABEL_CAVE_BG,
        hint = HINT_CAVE_BG,
        order = 2,
        levels = LEVELS_OFFON,
        texts = TEXTS_OFFON,
        default = 2,
    })
    local qNight = MSFClient.AddSetting({
        modId = MOD_ID,
        key = KEY_NIGHT_MASK,
        type = "level",
        label = LABEL_NIGHT_MASK,
        hint = HINT_NIGHT_MASK,
        order = 3,
        levels = LEVELS_OFFON,
        texts = TEXTS_OFFON,
        default = 2,
    })
    local qLod = MSFClient.AddSetting({
        modId = MOD_ID,
        key = KEY_LOD,
        type = "level",
        label = LABEL_LOD,
        hint = HINT_LOD,
        order = 4,
        levels = LEVELS_OFFON,
        texts = TEXTS_OFFON,
        default = 1,
    })
    local qBar = MSFClient.AddSetting({
        modId = MOD_ID,
        key = KEY_BAR_INTERVAL,
        type = "int",
        label = LABEL_BAR_INTERVAL,
        hint = HINT_BAR_INTERVAL,
        order = 5,
        min = 1,
        max = 25,
        step = 1,
        default = 10,
        unit = UNIT_FRAMES,
    })
    local manualOk = true
    if type(autoSetting) ~= "table" or autoSetting.ok ~= true then manualOk = false end
    if type(qCave) ~= "table" or qCave.ok ~= true then manualOk = false end
    if type(qNight) ~= "table" or qNight.ok ~= true then manualOk = false end
    if type(qLod) ~= "table" or qLod.ok ~= true then manualOk = false end
    if type(qBar) ~= "table" or qBar.ok ~= true then manualOk = false end
    MSFClient.AddGroup({
        modId = MOD_ID,
        key = "ore_vision",
        label = { Chinese = "矿物 / 透视", English = "Ores / X-ray", Russian = "Руды / X-ray" },
        order = 1,
    })
    local lavaEnabled, lavaReason = Bridge.LavaAvailability()
    local lavaDef = {
        modId = MOD_ID,
        key = KEY_LAVA,
        type = "level",
        label = LABEL_LAVA,
        hint = HINT_LAVA,
        order = 1,
        levels = {
            { value = 0, text = "off" },
            { value = 1, text = "follow" },
            { value = 2, text = "always" },
        },
        texts = TEXTS_LAVA,
        default = DEFAULT_LAVA,
        disabled = (not lavaEnabled),
    }
    if not lavaEnabled then lavaDef.reason = lavaReason end
    local lava = MSFClient.AddSetting(lavaDef)
    local xrayEnabled = Bridge.DebugAllowed()
    local xrayDef = {
        modId = MOD_ID,
        key = KEY_XRAY,
        type = "level",
        label = LABEL_XRAY,
        hint = HINT_XRAY,
        order = 2,
        levels = {
            { value = 1, text = "exposed" },
            { value = 2, text = "nearby" },
            { value = 3, text = "all" },
        },
        texts = TEXTS_XRAY,
        default = DEFAULT_XRAY,
        disabled = (not xrayEnabled),
    }
    if not xrayEnabled then xrayDef.reason = REASON_DEBUG end
    local xray = MSFClient.AddSetting(xrayDef)
-- 功能开关组：6 个两档开关 + 2 个按钮（注册幂等，权限不足的行带禁用原因）
    MSFClient.AddGroup({
        modId = MOD_ID,
        key = GROUP_GAMEPLAY,
        label = {
            Chinese = "功能开关",
            English = "Feature toggles",
            Russian = "Переключатели",
        },
        order = 2,
    })
    local addFail = nil
    local i
    for i = 1, #TOGGLES do
        local def = TOGGLES[i]
        local entry = {
            modId = MOD_ID,
            key = def.key,
            type = "level",
            label = def.label,
            hint = def.hint,
            order = def.order,
            levels = def.levels,
            texts = def.texts,
            default = def.default,
        }
        if not GateAllowed(def.gate) then
            entry.disabled = true
            entry.reason = REASON_DEBUG
        end
        local result = MSFClient.AddSetting(entry)
        if type(result) ~= "table" or result.ok ~= true then addFail = def.key end
    end
    for i = 1, #BUTTONS do
        local def = BUTTONS[i]
        local entry = {
            modId = MOD_ID,
            key = def.key,
            type = "button",
            label = def.label,
            hint = def.hint,
            order = def.order,
            texts = { button = def.button },
        }
        if not GateAllowed(def.gate) then
            entry.disabled = true
            entry.reason = REASON_DEBUG
        end
        local result = MSFClient.AddSetting(entry)
        if type(result) ~= "table" or result.ok ~= true then addFail = def.key end
    end
    if not state.availBootLogged then
        state.availBootLogged = true
        Diag("[MCF.MSF] availability: xrayMode=" .. (xrayEnabled and "enabled" or "disabled")
            .. " lavaCull=" .. (lavaEnabled and "enabled" or "disabled"))
    end
    if addFail ~= nil
        or manualOk ~= true
        or type(quality) ~= "table" or quality.ok ~= true
        or type(lava) ~= "table" or lava.ok ~= true
        or type(xray) ~= "table" or xray.ok ~= true then
        if not state.failureLogged and type(Log) == "function" then
            state.failureLogged = true
            MCF_Invoke(Log, "[MCF.MSF] AddSetting failed: quality="
                .. tostring(type(quality) == "table" and quality.code or "?")
                .. " manual=" .. tostring(manualOk)
                .. " lava="
                .. tostring(type(lava) == "table" and lava.code or "?")
                .. " xray=" .. tostring(type(xray) == "table" and xray.code or "?")
                .. " gameplay=" .. tostring(addFail or "ok"))
        end
        return false
    end
    MSFClient.RegisterListener({
        modId = MOD_ID,
        key = "*",
        event = "commit",
        callback = "MCF_MSFOnSetting",
    })
    MSFClient.RegisterListener({
        modId = MOD_ID,
        key = "*",
        event = "reset",
        callback = "MCF_MSFOnSetting",
    })
-- 按钮类设置只发 action 事件，单独挂一条监听（同一回调）
    MSFClient.RegisterListener({
        modId = MOD_ID,
        key = "*",
        event = "action",
        callback = "MCF_MSFOnSetting",
    })
    state.registered = true
    state.triedFrame = nil
    if not state.failureLogged and type(Log) == "function" then
        state.failureLogged = true
        MCF_Invoke(Log, "[MCF.MSF] settings registered: qualityPreset/autoQuality/caveBg/nightMask/lod/barInterval/xrayMode/lavaCull/gameplay")
    end
    -- 注册时 disabled 字段已随定义生效；这里再跑一次保证 reason 与
    -- 运行时判定完全一致（并在需要时把面板存量值拉回默认档）
    ApplySettingAvailability()
    Bridge.Sync()
    return true
end
-- 进局调用：重置后先把面板现值重新落地；框架没就绪则等待重试
function Bridge.Init()
    if type(Ore) ~= "table" or type(Ore.Xray) ~= "table" then return end
    state.synced = false
    state.prefsRestored = false
    if state.registered then
        Bridge.Sync()
        return
    end
    RegisterAll()
end
-- 物理帧：驱动 SDK 重试队列；未注册时每 25 帧探一次框架
function Bridge.Pump(frame)
    if not state.bootLogged then
        state.bootLogged = true
        Diag("[MCF.MSF] bridge active client=" .. tostring(type(MSFClient))
            .. " target=" .. tostring(type(MSFClient) == "table" and MSFClient.Target or "nil"))
    end
-- 回调路径一次性自检：_MSF 通知用的是 "mods/<sourceId>/script.lua"，
-- 这里用 mcf_ping 探一下，确认引擎能解析到本模组根脚本
    if not state.probed and type(CallScript) == "function" then
        state.probed = true
        local okA, retA = pcall(CallScript, "mods/_mcf/script.lua", TEAM_ANY, "mcf_ping", {}, false)
        local okB, retB = pcall(CallScript, "_MCF/script.lua", TEAM_ANY, "mcf_ping", {}, false)
        Diag("[MCF.MSF] callback probe: mods=" .. tostring(okA and retA == true)
            .. " bare=" .. tostring(okB and retB == true))
    end
    if type(MSFClient) == "table" and type(MSFClient.Pump) == "function" then
        MSFClient.Pump(frame)
    end
-- 设置面板开合轮询：每 5 物理帧问一次框架（开着时本模组收起常驻 HUD）
    local frameNow = math.floor(tonumber(frame) or 0)
    if frameNow % 5 == 0 and type(MSFClient) == "table"
        and type(MSFClient.Call) == "function" then
        local result = MSFClient.Call("MSF_IsOpen")
        state.panelOpen = (type(result) == "table" and result.ok == true
            and result.value == true)
    end
-- 面板开着 = 按本模组"界面打开"登记：镜头锁 / 停走 / 挖掘放置让路
-- 全部走现有 UIState 管线（与背包 / 箱子面板同一套）。幂等：重复调不重复写引擎。
    if frameNow % 5 == 0 and type(MCFPlayers) == "table"
        and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.Acquire) == "function"
        and type(MCFPlayers.UIState.Release) == "function" then
        if state.panelOpen == true then
            MCF_Invoke(MCFPlayers.UIState.Acquire, "msfsettings")
        else
            MCF_Invoke(MCFPlayers.UIState.Release, "msfsettings")
        end
    end
    if state.registered then
        if not state.prefsRestored then Bridge.RestorePrefs() end
        if not state.synced then Bridge.Sync() end
        local current = math.floor(tonumber(frame) or 0)
        if current % RETRY_FRAMES == 0 then
            ApplySettingAvailability()
-- 反向同步：本机状态被快捷键 / 别的入口改动时，面板与偏好桶跟上
            local i
            for i = 1, #TOGGLE_KEYS do PushToggle(TOGGLE_KEYS[i]) end
        end
        return
    end
    local current = math.floor(tonumber(frame) or 0)
    if state.triedFrame == current then return end
    state.triedFrame = current
    if current <= 1 or current % RETRY_FRAMES == 0 then RegisterAll() end
end
-- 供本模组 HUD 查询：设置面板是否开着（开着时收起工具栏 / 状态条等常驻 HUD）
function Bridge.PanelOpen()
    return state.panelOpen == true
end
-- 框架回调入口（由根 script.lua 的 MCF_MSFOnSetting 转发）
-- 事件语义：level 开关吃 commit / reset；按钮只吃 action（reset 对按钮无意义）
function Bridge.OnSetting(payload)
    if type(payload) ~= "table" then return { ok = false } end
    if type(payload.modId) == "string" and payload.modId ~= ""
        and payload.modId ~= MOD_ID then
        return { ok = false }
    end
    local key = payload.key
    if KNOWN_KEYS[key] ~= true then return { ok = true } end
-- API 回推（反向同步 / 恢复偏好）的回声不重复落地：胜利检查会因此多打一次
-- 全端广播，其余键是幂等空转。真正的落地走 Sync 或玩家点击（source=click）
    if payload.source == "api" then return { ok = true } end
    local event = tostring(payload.event or "")
    if key == KEY_DUMP or key == KEY_OPEN_KB then
        if event == "action" then RunAction(key) end
        return { ok = true }
    end
    if event ~= "commit" and event ~= "reset" and event ~= "change" then
        return { ok = true }
    end
    local wasAuto = Grid and Grid.Graphics and Grid.Graphics.auto -- 手动操作前的开关值
    ApplyValue(key, payload.value)
-- 玩家切换画质档位后，把四个手动开关的生效值回写到面板（保持界面与引擎一致）
    if key == KEY_QUALITY then PushQualityOverrides() end
    if wasAuto and key ~= KEY_AUTO and not Grid.Graphics.auto then ForcePanel(KEY_AUTO, 1) end
-- 应用后按实时状态写偏好桶（权限钳制 / 部分生效都能拿到真实落点）
    local live = LiveLevel(key)
    if live ~= nil then SavePref(key, live) end
    return { ok = true }
end
-- N 键改模式时把新值写回面板（面板下发时 state.applying 为真，不会回环）
function Bridge.PushXrayMode(mode)
    if not state.registered or state.applying then return end
    if type(MSFClient) ~= "table" or type(MSFClient.Call) ~= "function" then return end
    local number = tonumber(mode)
    if number == nil then return end
    local result = MSFClient.Call("MSF_GetValue", { modId = MOD_ID, key = KEY_XRAY })
    if type(result) ~= "table" or result.ok ~= true then return end
    if tonumber(result.value) == number then return end
    MSFClient.SetValue(MOD_ID, KEY_XRAY, number, "commit")
end
