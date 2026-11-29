-- scripts/log.lua —— MCF 调试日志（中文 / 英文单行输出）
MCFLog = MCFLog or {}
local LOG = MCFLog
-- 引擎原始接口：先存下来，后面就算替换全局 Log 也不会递归
local EngineLog = LOG.EngineLog
local EngineLogW = LOG.EngineLogW
local EngineLogFile = LOG.EngineLogFile
local EngineLogFileW = LOG.EngineLogFileW
local ToWide = LOG.ToWide
-- 是不是 LuaPlus 的真宽串（wstring）。
local function IsWideValue(v)
    if type(v) == "wstring" then return true end
    if type(v) == "string" then return not MCF_Invoke(string.len, v) end
    return false
end
-- 跨模组查询语言用的目标脚本（框架是最早认出语言的环境）
local function CaptureEngine()
-- 先尝试从其它副本（同一环境第二次 dofile）缓存里取
    if EngineLog == nil then EngineLog = LOG.EngineLog end
    if EngineLogW == nil then EngineLogW = LOG.EngineLogW end
    if EngineLogFile == nil then EngineLogFile = LOG.EngineLogFile end
    if EngineLogFileW == nil then EngineLogFileW = LOG.EngineLogFileW end
    if ToWide == nil then ToWide = LOG.ToWide end
    local function tryGet(globalFn, wrapped)
        if type(globalFn) == "function" and globalFn ~= wrapped then
            return globalFn
        end
        return nil
    end
    if EngineLog == nil then EngineLog = tryGet(Log, LOG.wrapLog) end
    if EngineLogW == nil then EngineLogW = tryGet(LogW, LOG.wrapLogW) end
    if EngineLogFile == nil then EngineLogFile = tryGet(LogToFile, LOG.wrapLogToFile) end
    if EngineLogFileW == nil then EngineLogFileW = tryGet(LogToFileW, LOG.wrapLogFileW) end
-- 窄串转宽串（引擎接口，按 UTF-16LE 转；ASCII 用它转没问题）
    if ToWide == nil then ToWide = tryGet(towstring, nil) end
    LOG.EngineLog = EngineLog
    LOG.EngineLogW = EngineLogW
    LOG.EngineLogFile = EngineLogFile
    LOG.EngineLogFileW = EngineLogFileW
    LOG.ToWide = ToWide
    if EngineLog ~= nil then LOG.engineReady = true end
end
CaptureEngine()
-- 本模组自己的中文文案表（路径层加载，工坊/本地两种安装形态都指向同一份）
local savedPath = path
if type(MCFTips) ~= "table" or type(MCFTips.LogCn) ~= "table" then
    MCF_Invoke(dofile, MCF_SID.Join("lang/tips.lua"))
    if type(MCFTips) == "table" and type(MCFTips.LogCn) == "table" then
        MCF_Invoke(EngineLogFile or Log, "[MCF.tips] loaded")
    end
end
path = savedPath
-- 语言识别
-- 引擎 Language() 返回 "Chinese" / "English" / "Japanese" 这类全名。
-- 实测 dofile 阶段它可能是 nil，所以运行期每次写日志都会重试，探到为止。
-- 语言名归一化表：把引擎的各种写法统一成配置里的名字
local ALIAS = {
    chinese = "Chinese",
    schinese = "Chinese",
    chinesesimplified = "Chinese",
    simplifiedchinese = "Chinese",
    tchinese = "Chinese",
    traditionalchinese = "Chinese",
    zh = "Chinese",
    zhcn = "Chinese",
    zhs = "Chinese",
    en = "English",
    english = "English",
    ru = "Russian",
    ru_ru = "Russian",
    russian = "Russian",
    russ = "Russian",
}
-- 语言状态（LOG.current / LOG.raw 天然默认 nil，这里只给两个布尔值兜底）
-- 当前语言是否中文：只有它为 true 才输出中文
if LOG.chinese == nil then LOG.chinese = false end
-- 是否已经拿到确定的语言：拿到后不再反复调用 Language()
if LOG.ready == nil then LOG.ready = false end
-- 语言名归一化：识别不出就返回 nil（由调用方决定回落）
local function NormalizeLanguage(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    local lower = string.lower(raw)
    local mapped = ALIAS[lower]
    if mapped ~= nil then return mapped end
-- 兜底模糊匹配：引擎换了写法也能认出来
    if string.find(lower, "chin", 1, true) ~= nil then return "Chinese" end
    if string.find(lower, "zh", 1, true) ~= nil then return "Chinese" end
    if string.find(lower, "russ", 1, true) ~= nil then return "Russian" end
    if string.find(lower, "ru", 1, true) == 1 then return "Russian" end
    return nil
end
-- 引擎级语言探测：当前激活的是哪个 language-* 语言包模组
local LANG_MOD_ALIAS = {
    ["language-Chinese"] = "Chinese",
    ["language-TraditionalChinese"] = "Chinese",
    ["language-English"] = "English",
    ["language-Japanese"] = "Japanese",
    ["language-Korean"] = "Korean",
    ["language-Russian"] = "Russian",
    ["language-French"] = "French",
    ["language-German"] = "German",
    ["language-Spanish"] = "Spanish",
    ["language-Italian"] = "Italian",
    ["language-Polish"] = "Polish",
    ["language-Portuguese"] = "Portuguese",
    ["language-BrazilianPortuguese"] = "Portuguese",
    ["language-Turkish"] = "Turkish",
    ["language-Ukrainian"] = "Ukrainian",
    ["language-Slovak"] = "Slovak",
    ["language-Hungarian"] = "Hungarian",
}
local LANG_MOD_ORDER = {
    "language-Chinese", "language-TraditionalChinese", "language-English",
    "language-Japanese", "language-Korean", "language-Russian",
    "language-French", "language-German", "language-Spanish",
    "language-Italian", "language-Polish", "language-Portuguese",
    "language-BrazilianPortuguese", "language-Turkish", "language-Ukrainian",
    "language-Slovak", "language-Hungarian",
}
-- 返回当前语言名；不是「恰好一个」语言包激活时返回 nil
local function ProbeActiveMods()
    if type(ModActive) ~= "function" then return nil end
    local found, count = nil, 0
    for i = 1, #LANG_MOD_ORDER do
        local name = LANG_MOD_ORDER[i]
-- 名字写错/模组不存在时引擎可能直接抛，必须 MCF_Invoke
        local ok, active = MCF_Invoke(ModActive, name)
        if ok and active == true then
            count = count + 1
            if count > 1 then return nil end
            found = LANG_MOD_ALIAS[name] or name
        end
    end
    if count == 1 then return found end
    return nil
end
-- 语言探测：多个来源依次尝试，任何一个拿到算数
-- ⓪ ModActive("language-Chinese") —— 引擎级真值，不依赖 Language() 存在
-- ① 本环境 Language()
-- ② GetScriptValue 读框架的 mcfLangName：框架是最早认出语言的环境，
-- GetScriptValue 和 MCF_CallScript 是两条不同的引擎通道，一条不行另一条还有戏
-- ③ MCF_CallScript 调框架 mcf_api_GetLanguage
function LOG.Probe()  -- 全部拿不到返回 nil —— 调用方必须保持"未就绪"继续重试，不能当成英文。
    if LOG.probing == true then return nil, nil end
    LOG.probing = true
    local raw, src = nil, nil
-- ⓪ 引擎级：哪个语言包模组在激活（不依赖 Language() 是否存在）
    if type(ModActive) == "function" then
        local value = ProbeActiveMods()
        if value ~= nil then raw, src = value, "ModActive" end
    end
-- ① 本环境 Language()
    if raw == nil and type(Language) == "function" then
        local ok, value = MCF_Invoke(Language)
        if ok and type(value) == "string" and value ~= "" then
            raw, src = value, "Language()"
        end
    end
    if raw == nil and type(GetScriptValue) == "function" then
        local ok, value = MCF_Invoke(GetScriptValue, MCF_Target("_mcf"), -1, "mcfLangName", nil)
        if ok and type(value) == "string" and value ~= "" then
            raw, src = value, "GetScriptValue"
        end
    end
    if raw == nil and type(MCF_CallScript) == "function" then
        local okCall, result = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
            "mcf_api_GetLanguage", {}, nil)
        if okCall and type(result) == "table" and result.ok == true
            and type(result.data) == "string" and result.data ~= "" then
            raw, src = result.data, "MCF_CallScript"
        end
    end
    LOG.probing = false
    return raw, src
end
-- 重新识别一次当前语言
function LOG.Refresh()
    local raw, src = LOG.Probe()
    LOG.probes = (LOG.probes or 0) + 1
    LOG.raw = raw
    LOG.source = src
    if raw == nil then return LOG.current end
    local normalized = NormalizeLanguage(raw)
-- 认不出名字的语言：按需求一律当英文处理
    if normalized == nil then normalized = "English" end
    LOG.current = normalized
    LOG.chinese = (normalized == "Chinese")
    local same = 1
    if LOG.lastRaw == raw then same = (LOG.same or 1) + 1 end
    LOG.lastRaw = raw
    LOG.same = same
    if LOG.chinese then LOG.ready = true end
-- 诊断：语言第一次确认为中文时打一行（整局只打一次）。
-- log.txt 里能直接看到"什么时候、靠哪个来源认出中文"，
-- 以后再也不需要玩家截图排查。
    if LOG.chinese and LOG.noticeDone ~= true then
        LOG.noticeDone = true
        if EngineLog ~= nil then
            MCF_Invoke(EngineLog, "MCF: language resolved Chinese (src=" .. tostring(src) .. ")")
        end
    end
-- 把结果发布出去：框架环境里这就是 mcfLangName，其它模组用 GetScriptValue 读
    mcfLangName = normalized
    MCFLogLang = normalized
    return LOG.current
end
-- 框架通过 MCF_CallScript 推过来的语言名。
function LOG.SetLanguage(name)
    if type(name) ~= "string" or name == "" then return false end
    local normalized = NormalizeLanguage(name)
    if normalized == nil then normalized = "English" end
    if LOG.chinese == true and normalized ~= "Chinese" then return false end
    LOG.current = normalized
    LOG.raw = name
    LOG.source = "framework"
    LOG.chinese = (normalized == "Chinese")
    if LOG.chinese then LOG.ready = true end
    LOG.lastRaw = name
    LOG.same = 3
-- 框架已经确认过语言，本地的 mcfLangName 也同步一份，别的模组读得到
    mcfLangName = normalized
    MCFLogLang = normalized
    return true
end
-- 有没有拿到语言：没拿到就再探一次（探到为止）
local function EnsureLanguage()
    if LOG.ready then return end
    LOG.tries = (LOG.tries or 0) + 1
-- 诊断：试了 200 条还认不出语言时打一行（整局只打一次）。
-- 这是"整局英文"的现场证据：lang=nil 且 modFn/langFn 都是 false，
-- 就说明本环境既没有 ModActive 也没有 Language()，只能等框架推。
    if LOG.tries == 200 and LOG.unknownNotice ~= true then
        LOG.unknownNotice = true
        if EngineLog ~= nil then
            MCF_Invoke(EngineLog, "MCF: language still unknown after 200 logs (lang="
                .. tostring(LOG.current) .. " src=" .. tostring(LOG.source)
                .. " raw=" .. tostring(LOG.raw)
                .. " modFn=" .. tostring(type(ModActive) == "function")
                .. " langFn=" .. tostring(type(Language) == "function") .. ")")
        end
    end
    local step = 10
    if LOG.tries > 60 then step = 50
    elseif LOG.tries > 20 then step = 25 end
    if LOG.tries > 5 and (LOG.tries % step) ~= 0 then return end
    LOG.Refresh()
end
-- 给外部查当前语言用
function LOG.Language()
    EnsureLanguage()
    return LOG.current
end
-- 当前是不是中文
function LOG.IsChinese()
    EnsureLanguage()
    return LOG.chinese == true
end
-- 英文前缀表：下标与 lang/tips.lua 的 MCFTips.LogCn 一一对应
-- 本文件是 UTF-8，这里的键必然是窄串；中文文案按下标从宽表里取。
local KEYS = {
    "[MCF.Grid] terrain snapshot",
    "[MCF.Grid] biome wait",
    "[MCF.Grid] biome grass table gave up after",
    "[MCF.Grid] biome grass table ok",
    "[MCF.Grid] cleanup snapshot failed",
    "[MCF.Grid] ore: block map empty",
    "[MCF.Grid] ore: no rock layer found",
    "[MCF.Grid] ore layers:",
    "[MCF.Grid] ore: veins=",
    "[MCF.Grid] ore generate failed",
    "[MCF.Grid] ore salt:",
    "[MCF.Grid] mcf seed diag:",
    "[MCF.Grid] seed:",
    "[MCF.Grid] Error:",
    "[MCF.Grid] debugdump: Ctrl+P pressed",
    "[MCF.Grid] debugdump: grid not ready",
    "[MCF.Grid] debugdump:",
    "[MCF.Biomes] biome data loaded:",
    "[MCF.Biomes] sapling index:",
    "[MCF.Biomes] register: framework returned",
    "[MCF.Biomes] register: specs=",
    "[MCF.Biomes] biome seed:",
    "[MCF.Biomes] sapling queued src=",
    "[MCF.Biomes] tree grown src=",
    "[MCF.Biomes] grassmap: blocks_layout returned nil",
    "[MCF.Biomes] grassmap: no layout yet",
    "[MCF.Biomes] grassmap: blocks not ready",
    "[MCF.Biomes] grassmap: build bands failed",
    "[MCF.Biomes] grassmap ok:",
    "[MCF.Biomes] block placed but not runtime yet:",
    "[MCF.Biomes] module load build=",
    "[MCF.Items] config: restart to apply changes",
    "[MCF.Items] control frame call failed:",
    "[MCF.Items] view create rejected id=",
    "[MCF.Items] drop count hit soft cap",
    "[MCF.Items] spawn",
    "[MCF.Items] sync-remove id=",
    "[MCF.Items] sync-remove key=",
    "[MCF.Items] peek ",
    "[MCF.Items] take rejected id=",
    "[MCF.Items] take MISSING id=",
    "[MCF.Items] take id=",
    "[MCF.Items] remove id=",
    "[MCF.Items] drop lifted to top",
    "[MCF.Items] drop pulled back inside map",
    "[MCF.Items] physics gravity=",
    "[MCF.Items] loaded v",
    "[MCF.Items] step failed:",
    "[MCF.Items] state frame=",
    "[MCF.Actors] config: Settings.",
    "[MCF.Actors] config: config.lua did not provide",
    "[MCF.Actors] config.lua:",
    "[MCF.Actors] config: Settings.Anim.",
    "[MCF.Actors] player identity:",
    "[MCF.Actors] identity broadcast:",
    "[MCF.Actors] spawn request broadcast:",
    "[MCF.Actors] spawned actor id=",
    "[MCF.Actors] spawned from event:",
    "[MCF.Actors] upSign probe:",
    "[MCF.Actors] world start:",
    "[MCF.Actors] loaded v",
    "[MCF.Actors] head mirror effect unavailable",
    "[MCF.Actors] skin config: Models.",
    "[MCF.Actors] skin build FAILED:",
    "[MCF.Actors] skin register FAILED:",
    "[MCF.Actors] skin registered:",
    "[MCF.Actors] skin config: no model registered",
    "[MCF.Players] hotbar failed:",
    "[MCF.Players] hotbar: build failed",
    "[MCF.Players] hotbar: built",
    "[MCF.Players] hotbar: slots=",
    "[MCF.Players] inventory UI failed:",
    "[MCF.Players] inventory: background control failed",
    "[MCF.Players] inventory:",
    "[MCF.Players] craft return lost:",
    "[MCF.Players] craft return partial",
    "[MCF.Players] quick-to-hotbar error:",
    "[MCF.Players] quick-to-hotbar",
    "[MCF.Players] bench QuickToHotbar failed:",
    "[MCF.Players] workbench:",
    "[MCF.Pickup] pickup.lua loaded",
    "[MCF.Pickup] skip dup pid=",
    "[MCF.Pickup] full pid=",
    "[MCF.Pickup] gone pid=",
    "[MCF.Pickup] take pid=",
    "[MCF.Pickup] MISMATCH pid=",
    "[MCF.Pickup] tick#",
    "[MCF.Pickup] scan pid=",
    "[MCF.Pickup] error drop#",
    "[MCF.Remote] ghost removed (self): pid=",
    "[MCF.Remote] ghost removed (self, update)",
    "[MCF.Remote] ghost removed: pid=",
    "[MCF.Remote] ghost created: pid=",
    "[MCF.Remote] ghost rebuilt (skin change)",
    "[MCF.Remote] ghost from record: pid=",
    "[MCF.Remote] ghost timeout: pid=",
    "[MCF.UIState] HUD hidden for this match",
    "[MCF.UIState] ui state module loaded",
    "[MCF.Vitals] squeeze pid=",
    "[MCF.Vitals] revive pid=",
    "[MCF.Vitals] death drop pid=",
    "[MCF.Vitals] void death pid=",
    "[MCF.Vitals] vitals module loaded",
    "[MCF.VitalsBar] frame failed:",
    "[MCF.VitalsBar] V.Get failed:",
    "[MCF.VitalsBar] V.Armor failed:",
    "[MCF.VitalsBar] build failed",
    "[MCF.VitalsBar] built: armor over",
    "[MCF.VitalsBar] all three vitals read 0",
    "[MCF.VitalsBar] settings:",
    "[MCF.WorldBar] world frame call failed:",
    "[MCF.WorldBar] Colour() failed",
    "[MCF.WorldBar] Colour is not a function",
    "[MCF.WorldBar] world bar module loaded",
    "[MCF.Functions] default recipes:",
    "[MCF.Functions] station ui error:",
    "[MCF.Functions] ui error:",
    "[MCF.Functions] loaded v",
    "MCF: language load failed:",
    "MCF: sprite registration failed:",
    "MCF: gear icons ",
    "MCF: item icons ",
    "MCF Biomes: sprite missing:",
    "MCF Biomes: sprite registration failed:",
    "MCF Biomes: sprites ",
    "MCF.Players: sprite missing:",
    "MCF.Players: sprite failed:",
    "MCF.Functions: sprite missing:",
    "[MCF.Blocks] framework call failed",
    "[MCF.Blocks] layout:",
    "[MCF.Blocks] block defs synced:",
    "[MCF.Blocks] pull batch",
    "[MCF.Blocks] block data ready:",
    "[MCF.Blocks] render handover ok",
    "[MCF.Blocks] framework refused handover",
    "[MCF.Blocks] module loaded",
    "[MCF.Blocks] warmup no controls yet",
    "[MCF.Blocks] phase=",
    "[MCF.Blocks] pass ",
    "[MCF.Blocks] drawing but no controls",
    "[MCF.Blocks] sprite create failed",
    "[MCF.Actors] drop: slot=",
    "[MCF.Players] quick-to-hotbar moved",
    "[MCF.Blocks] diag load=",
    "[MCF.Biomes] diag load=",
    "[MCF.Grid] ore: generation disabled",
    "[MCF.Grid] language=",
    "[MCF.Grid] loading screen shown",
    "[MCF.Grid] grid module loaded:",
    "[MCF.Grid] grid built:",
    "[MCF.Grid] terrain filling deferred:",
    "[MCF.Grid] terrain data cached:",
    "[MCF.Grid] vote started:",
    "[MCF.Grid] vote panel shown",
    "[MCF.Grid] block sprites: on",
    "[MCF.Grid] block sprites: off",
    "[MCF.Biomes] cross-mod call failed:",
    "[MCF.Biomes] biome blocks registered:",
    "[MCF.Biomes] tree grown: col",
    "[MCF.Biomes] sapling blocked, giving up: col",
    "[MCF.Biomes] tree gone, leaves start decaying: cells=",
    "[MCF.Biomes] biome bands: spans",
    "[MCF.Biomes] biome added:",
    "[MCF.Biomes] biome module",
    "[MCF.Biomes] biome blocks could not be registered, giving up",
    "[MCF.Biomes] grid layout: cols",
    "[MCF.Biomes] framework terrain generation done, biomes start running",
    "[MCF.Grid] vote result: ",
-- 下面两条是必须上屏的关键信息（见 SCREEN_PREFIX），中文文案在 lang/tips.lua 同序追加
    "[MCF.Grid] terrain scan done",
    "[MCF.Grid] ore xray mode "
}
-- 英文前缀 -> 中文宽字符串（键是窄串，值是真宽串）
local MAP = {}
-- 英文前缀 -> 它在 KEYS 里的下标（ORDER 已按长度重排，靠它反查原始下标）
local KEY_INDEX = {}
-- 按长度从长到短排好的前缀表：最长前缀优先匹配
local ORDER = {}
if type(MCFTips) == "table" and type(MCFTips.LogCn) == "table" then
    local cn = MCFTips.LogCn
    local count = #KEYS
    if #cn < count then count = #cn end
    for i = 1, count do
        local key = KEYS[i]
        local value = cn[i]
        if type(key) == "string" and value ~= nil then
            MAP[key] = value
            ORDER[#ORDER + 1] = key
            KEY_INDEX[key] = i
        end
    end
end
-- 插入排序（表只有一百多项，启动时排一次，之后每次匹配都是最长优先）
local function SortByLengthDesc()
    for i = 1, #ORDER do
        local current = ORDER[i]
        local size = #current
        local j = i - 1
        while j >= 1 and #ORDER[j] < size do
            ORDER[j + 1] = ORDER[j]
            j = j - 1
        end
        ORDER[j + 1] = current
    end
end
SortByLengthDesc()
LOG.map = MAP
LOG.count = #ORDER
-- 中文文案里没有自带 "[MCF.xxx] " 标签的下标（生成期算好，见 AI_WORK/analyze_cn_tag.py）。
local CN_NO_TAG = { [142] = true, [143] = true, [144] = true, [145] = true }
-- 最长前缀匹配：返回中文宽串、它覆盖的字节数、以及该前缀在 KEYS 里的下标
local function MatchWide(text)
    for i = 1, #ORDER do
        local prefix = ORDER[i]
        local size = #prefix
        if string.sub(text, 1, size) == prefix then
            return MAP[prefix], size, KEY_INDEX[prefix]
        end
    end
    return nil, 0, nil
end
-- 对外保留旧的查询接口（别的脚本可能还在用）
function LOG.PhraseOf(text)
    if type(text) ~= "string" then return nil end
    local wide = MatchWide(text)
    return wide
end
-- ASCII 窄串 -> UTF-16LE 宽字节串。
local function AsciiToWide(text)
    if type(text) ~= "string" or text == "" then return "" end
    local out = {}
    for i = 1, #text do
        local b = string.byte(text, i)
        if b < 32 or b > 126 then b = 0x3F end
        out[#out + 1] = string.char(b, 0)
    end
    return table.concat(out)
end
-- 把 ASCII 细节拼到中文宽串后面。
local function AppendDetail(wide, detail)
    if detail == nil or detail == "" then return wide end
    if ToWide == nil then return wide end
    local okConvert, converted = MCF_Invoke(ToWide, detail)
    if not okConvert or converted == nil then return wide end
    local okJoin, joined = MCF_Invoke(function() return wide .. converted end)  -- 处理日志中的回调逻辑 okJoin为okJoin joined为joined
    if not okJoin or joined == nil then return wide end
    return joined
end
-- 不补的话整条日志就丢了模块名，排查时对不上是哪个模组打的。
local function PrependTag(full, wide)
    if wide == nil then return wide end
    if ToWide == nil then return wide end
    local tag = string.match(full, "^(%[[^%]]+%]%s)")
    if tag == nil then return wide end
    local okConvert, tagWide = MCF_Invoke(ToWide, tag)
    if not okConvert or tagWide == nil then return wide end
    local okJoin, joined = MCF_Invoke(function() return tagWide .. wide end)  -- 处理日志中的回调逻辑 okJoin为okJoin joined为joined
    if okJoin and joined ~= nil then return joined end
    return wide
end
-- 宽串 -> 纯 ASCII（宽接口整条失败时的最后兜底，宁可中文变 ? 也不能丢日志）
local function WideToAscii(wide)
    if type(wide) ~= "string" then return "" end
    if IsWideValue(wide) then return "" end
    local okDecode, decoded = MCF_Invoke(function()  -- 转不出来就返回 ""（调用方会放弃这一行），绝不抛错。 okDecode为ok解析 decoded为decoded
        local out = {}
        local i, n = 1, #wide
        while i <= n do
            local lo = string.byte(wide, i) or 0
            local hi = string.byte(wide, i + 1) or 0
            if hi == 0 and lo >= 32 and lo <= 126 then
                out[#out + 1] = string.char(lo)
            else
                out[#out + 1] = "?"
            end
            i = i + 2
        end
        return table.concat(out)
    end)
    if not okDecode or decoded == nil then return "" end
    return decoded
end
-- 上屏白名单：只有这些前缀允许进控制台，其余日志一律改投 Log.txt。
-- 用完整前缀而不是 KEYS 下标：KEYS 会继续增长，下标一插就全错位。
local SCREEN_PREFIX = {
    "[MCF.Grid] terrain scan done",
    "[MCF.Grid] ore xray mode ",
}
-- 上屏模式："key" = 只白名单（默认）；"all" = 全部上屏（排障用）；"file" = 全部只落盘
LOG.screenMode = "key"
local screenModeCached = nil
-- 读一次上屏模式：配置可能晚于 log.lua 载入，等真正写日志时再取
local function ScreenMode()
    if screenModeCached ~= nil then return screenModeCached end
    local mode = LOG.screenMode
    if type(Grid) == "table" and type(Grid.config) == "table"
        and type(Grid.config.LogScreenMode) == "string" then
        mode = Grid.config.LogScreenMode
    end
    if mode ~= "all" and mode ~= "file" and mode ~= "key" then mode = "key" end
    screenModeCached = mode
    return mode
end
-- 这一行该不该上屏
local function ScreenWanted(full)
    local mode = ScreenMode()
    if mode == "all" then return true end
    if mode == "file" then return false end
    for i = 1, #SCREEN_PREFIX do
        local prefix = SCREEN_PREFIX[i]
        if string.sub(full, 1, #prefix) == prefix then return true end
    end
    return false
end
-- 明确要求上屏的写入口（错误 / 玩家可见的关键提示）
function LOG.WriteKey(prefix, text)
    local prev = LOG.forceScreen
    LOG.forceScreen = true
    local ok = LOG.Write(prefix, text, false)
    LOG.forceScreen = prev
    return ok
end
-- 写一条日志
-- prefix 模块前缀（"[MCF.Grid] " 这种纯 ASCII，可为空）
-- text 原始英文消息（纯 ASCII；非 ASCII 会被替换成 ?）
-- toFile true = 写文件（LogToFile / LogToFileW），否则写控制台
function LOG.Write(prefix, text, toFile)
-- 补丁没装上（首次 dofile 时引擎 Log 还没就绪）就在这里补一次
    if LOG.patched ~= true and LOG.wantPatch == true then LOG.ApplyPatch() end
    EnsureLanguage()
    if IsWideValue(text) then return LOG.WriteWide(prefix, text) end
    local head = prefix or ""
    if type(text) ~= "string" then text = tostring(text) end
-- 非 ASCII 一律替换成 ?，避免窄接口把日志写花
    if string.find(text, "[^\32-\126\t]") ~= nil then
        text = string.gsub(text, "[^\32-\126\t]", "?")
    end
    if string.match(text, "^%[[^%]]+%]%s") ~= nil then
        head = ""
    end
    local full = head .. text
-- 分级：默认只有白名单进控制台，其余转 LogToFile；没有文件出口时静默丢弃，
-- 绝不回落到控制台，否则分级等于没做。
    if toFile ~= true and LOG.forceScreen ~= true and not ScreenWanted(full) then
        if EngineLogFile == nil and EngineLogFileW == nil then return true end
        toFile = true
    end
-- 错误行必须上屏：保留行首 ASCII "Error:"（引擎只按行首标红），并另存一份到文件。
-- 走中文映射会把 "Error:" 洗成中文，红字随之消失，所以这里直接绕过映射。
    if string.sub(text, 1, 6) == "Error:" then
        local shown = false
        if EngineLog ~= nil then
            local okErr, retErr = MCF_Invoke(EngineLog, text)
            shown = (okErr and retErr ~= false)
        end
        if EngineLogFile ~= nil then MCF_Invoke(EngineLogFile, text) end
        return shown
    end
-- 中文：优先走宽串，匹配不到中文文案时落回英文，保证这条日志不会丢
-- 只有宽文件出口缺失时跳过宽分支，交给下面的窄文件出口，否则会漏回控制台
    if LOG.chinese and EngineLogW ~= nil
        and not (toFile == true and EngineLogFileW == nil) then
        local wide = nil
        local matched = 0
        local matchedIndex = nil
        wide, matched, matchedIndex = MatchWide(full)
        if wide ~= nil then
            local detail = string.sub(full, matched + 1)
            if detail ~= "" and string.sub(detail, 1, 1) ~= " " then
                detail = " " .. detail
            end
            if CN_NO_TAG[matchedIndex] == true then wide = PrependTag(full, wide) end
            wide = AppendDetail(wide, detail)
            local sink = EngineLogW
            if toFile == true and EngineLogFileW ~= nil then sink = EngineLogFileW end
            local okWide, retWide = MCF_Invoke(sink, wide)
            if okWide and retWide ~= false then return true end
        end
    end
-- 英文（以及中文匹配失败时的兜底）
    local sink = EngineLog
    if toFile == true then
        sink = EngineLogFile
-- ★ 只有"宽文件出口"、没有"窄文件出口"的环境（部分版本/部分机器）：
--   ASCII 正文逐字节补 0 就是合法宽串，转过去写文件即可，
--   总比让整段输出（例如 Ctrl+P 的整份地图快照）静默消失强。
        if sink == nil and EngineLogFileW ~= nil then
            local okFileW, retFileW = MCF_Invoke(EngineLogFileW, AsciiToWide(full))
            if okFileW and retFileW ~= false then return true end
            return false
        end
        if sink == nil then return false end
    end
    if sink == nil then return false end
    local okNarrow, retNarrow = MCF_Invoke(sink, full)
    return okNarrow and retNarrow ~= false
end
-- 强制输出英文（不受语言影响，给极少数必须保持英文的诊断用）
function LOG.WriteEn(prefix, text)
    if EngineLog == nil then return false end
    MCF_Invoke(EngineLog, (prefix or "") .. tostring(text))
    return true
end
-- 把本脚本环境里的 Log / LogToFile / LogForce 换成双语单行日志
-- prefix: 本模块的日志前缀（"[MCF.Actors] " 这种纯 ASCII，可为空）
-- 调用后本环境里所有裸 Log("...") 都会按玩家语言输出中文或英文，
-- 并自动补上 prefix —— 调用点一行都不用改。
function LOG.InstallGlobals(prefix)  -- 重复调用安全；引擎原始接口在第一次载入时就存好了，不会递归。
    LOG.globalPrefix = prefix or ""
    LOG.wantPatch = true
    return LOG.ApplyPatch()
end
-- 真正把全局接口换掉；拿不到引擎接口时留一个"待补丁"标记，
-- 下次 LOG.Ensure()/InstallGlobals 再试（拿不到就永远只能英文，不能装作成功）
function LOG.ApplyPatch()
    if LOG.wantPatch ~= true then return false end
    CaptureEngine()
    if EngineLog == nil then return false end
    local head = LOG.globalPrefix or ""
    LOG.patched = true
    LOG.globalsPatched = true
    local wrapLog = function(text) LOG.Write(head, text) end  -- 包装函数"，避免把包装函数当引擎接口抓走导致无限递归。 wrapLog为wrap日志
    Log = wrapLog
    LOG.wrapLog = wrapLog
    if EngineLogFile ~= nil then
        local wrapLogToFile = function(text) LOG.Write(head, text, true) end
        LogToFile = wrapLogToFile
        LOG.wrapLogToFile = wrapLogToFile
    end
    if EngineLogW ~= nil then
        local wrapLogW = function(wide) return LOG.WriteWide(head, wide) end
        LogW = wrapLogW
        LOG.wrapLogW = wrapLogW
    end
    if type(LogForce) == "function" then
        local wrapLogForce = function(text) LOG.Write(head, text) end
        LogForce = wrapLogForce
        LOG.wrapLogForce = wrapLogForce
    end
-- 如果载入期拿不到引擎接口（当时没打自检行），补丁补上时补打一次，
-- 日志里仍然能看到这个环境的语言探测结果。
    if type(LOG.Selftest) == "function" then MCF_Invoke(LOG.Selftest) end
    return true
end
-- 给模组用：安装没成功时（脚本环境刚建好、Log 还不在）随时再来一次
function LOG.Ensure()
    CaptureEngine()
    if LOG.patched ~= true then LOG.ApplyPatch() end
    return LOG.patched == true
end
-- 直接写一条「已经是宽串」的日志（给 LogW 包装用），prefix 只用于补前缀
function LOG.WriteWide(prefix, wide)
    if type(wide) ~= "string" and type(wide) ~= "wstring" then return false end
    CaptureEngine()
    local head = prefix or ""
    if head ~= "" and ToWide ~= nil then
        local okConvert, headWide = MCF_Invoke(ToWide, head)
        if okConvert and headWide ~= nil then
            local okJoin, joined = MCF_Invoke(function() return headWide .. wide end)  -- 处理日志中的回调逻辑 okJoin为okJoin joined为joined
            if okJoin and joined ~= nil then wide = joined end
        end
    end
    if EngineLogW ~= nil and IsWideValue(wide) then
        local ok, ret = MCF_Invoke(EngineLogW, wide)
        if ok and ret ~= false then return true end
    end
    if EngineLog == nil then return false end
    local ascii = WideToAscii(wide)
-- 宽串转不出 ASCII 时宁可不打，也不要在日志里刷一串只有前缀的空行
    if ascii == "" then return false end
    local ok, ret = MCF_Invoke(EngineLog, (head or "") .. ascii)
    return ok and ret ~= false
end
-- 自检：启动时打一行，日志里搜 "log selftest" 就能确认语言识别和文案表状态
-- 正常中文环境应为：lang=Chinese chinese=true map=141 logW=true
function LOG.Selftest()  -- 只打一次：本文件会被同一环境 dofile 多次，否则每次都要刷一行。
    if LOG.selftestDone == true then return false end
    CaptureEngine()
    if EngineLog == nil then return false end
    LOG.selftestDone = true
    LOG.Refresh()
    local mapCount = 0
    for _ = 1, #ORDER do mapCount = mapCount + 1 end
    local cnCount = -1
    if type(MCFTips) == "table" and type(MCFTips.LogCn) == "table" then
        cnCount = #MCFTips.LogCn
    end
-- 这一行是排查"某些模组整局英文"的唯一现场：
-- lang 有值 = 认出来了；src 说明从哪条通道拿到的
-- langFn / gsv / call 说明本环境里三条探测通道分别有没有
-- 只落盘：它是每个环境一行的诊断，不该占玩家的控制台。
    local selftestSink = EngineLogFile or EngineLog
    if selftestSink == nil then return false end
    MCF_Invoke(selftestSink, "MCF: log selftest lang=" .. tostring(LOG.current)
        .. " src=" .. tostring(LOG.source)
        .. " raw=" .. tostring(LOG.raw)
        .. " chinese=" .. tostring(LOG.chinese)
        .. " keys=" .. #KEYS .. " cn=" .. cnCount .. " map=" .. mapCount
        .. " logW=" .. tostring(EngineLogW ~= nil)
        .. " towstring=" .. tostring(ToWide ~= nil)
        .. " langFn=" .. tostring(type(Language) == "function")
        .. " modFn=" .. tostring(type(ModActive) == "function")
        .. " modLang=" .. tostring(ProbeActiveMods())
        .. " gsv=" .. tostring(type(GetScriptValue) == "function")
        .. " call=" .. tostring(type(MCF_CallScript) == "function"))
    return true
end
LOG.Selftest()
-- 把日志器本体交回调用方（同时也有全局 MCFLog 可用，双保险）
LOG.debug = false
-- 设置调试开关（由 MCF_LogDebug 事件 / 框架接口调用）
function LOG.SetDebug(on)
    LOG.debug = (on == true or on == 1 or on == "1" or on == "on" or on == "true")
    return LOG.debug
end
function LOG.IsDebug()
    return LOG.debug == true
end
-- 统一前缀：[MCF:tag][L]
local function LevelHead(tag, level)
    local name = ""
    if tag ~= nil and tag ~= "" then name = ":" .. tostring(tag) end
    return "[MCF" .. name .. "][" .. level .. "] "
end
-- 写一行：含中文走宽接口，纯 ASCII 走窄接口；宽接口不可用时降级，绝不丢行
local function LevelWrite(head, text)
    if type(text) ~= "string" then text = tostring(text) end
    if string.find(text, "[^\32-\126\t]") ~= nil then
        CaptureEngine()
        local tw = ToWide
        if tw == nil then tw = LOG.ToWide end
        if tw ~= nil and EngineLogW ~= nil then
            local okT, wide = MCF_Invoke(tw, text)
            if okT and wide ~= nil then
                if LOG.WriteWide(head, wide) == true then return true end
            end
        end
-- 宽接口不可用：把中文降级成 ?，保证这条日志不蒸发
        text = string.gsub(text, "[^\32-\126\t]", "?")
    end
    return LOG.Write(head, text)
end
-- 调试：受总开关控制
function LOG.Debug(tag, text)
    if LOG.debug ~= true then return false end
    return LevelWrite(LevelHead(tag, "D"), text)
end
-- 信息：正常诊断
function LOG.Info(tag, text)
    return LevelWrite(LevelHead(tag, "I"), text)
end
-- 警告：可疑但不失败
function LOG.Warn(tag, text)
    return LevelWrite(LevelHead(tag, "W"), text)
end
-- 错误：关键问题（MCF_Invoke 失败等），★ 不受总开关影响，永远写出
function LOG.Err(tag, text)
-- 错误必须上屏：LevelWrite 走普通 Write，会被上屏白名单挡掉
    local prev = LOG.forceScreen
    LOG.forceScreen = true
    local ok = LevelWrite(LevelHead(tag, "E"), text)
    LOG.forceScreen = prev
    return ok
end
-- 给上层用：把 MCF_Invoke 的三返回值直接打成一条错误日志
function LOG.ErrPcall(tag, what, ok, err)
    if ok == true then return false end
    return LOG.Err(tag, tostring(what) .. " failed: " .. tostring(err))
end
LOG.LevelWrite = LevelWrite
LOG.LevelHead = LevelHead
return MCFLog
