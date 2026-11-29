--  scripts/Language/Language.lua —— 多语言配置表 + 降级规则
LanguageConfig = {
    available = { "English", "Chinese", "Russian" },
}
-- 降级目标语言（不要改，需求规定就是英语）
MCF_Language = MCF_Language or {}
MCF_Language.FALLBACK = "English"
MCF_Language.strings = {}
MCF_Language.current = nil
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
-- 语言文件通过这个函数登记自己的字符串表
function MCF_Language.Add(name, table_)
    if type(name) ~= "string" or type(table_) ~= "table" then return false end
    MCF_Language.strings[name] = table_
    return true
end
-- 引擎当前语言 -> 归一化成配置里的名字；识别不了就落到英语
--  引擎可能返回 "schinese" / "zh" / "Chinese" 之类，这里统一映射一遍
local ALIASES = {
    schinese = "Chinese",
    chinesesimplified = "Chinese",
    chinese = "Chinese",
    tchinese = "Chinese",  -- 繁体也先落到简体（总比英文强）
    traditionalchinese = "Chinese",
    zh = "Chinese",
    zhcn = "Chinese",
    zhs = "Chinese",
    en = "English",
    english = "English",
    ru = "Russian",  -- 俄语：引擎 / Steam 可能给 ru、ru-RU、ru_ru 这几种写法
    ru_ru = "Russian",
    ru_ru_ru = "Russian",
    russian = "Russian",
    rus = "Russian",
    ["русский"] = "Russian",
}
local function NormalizeLanguage(name)
    if type(name) ~= "string" or name == "" then return nil end
    local lower = string.lower(name)
    local mapped = ALIASES[lower]
    if mapped ~= nil then return mapped end
-- 配置里的名字可能是大小写混写
    local list = LanguageConfig.available or {}
    for i = 1, #list do
        if string.lower(list[i]) == lower then return list[i] end
    end
    return nil
end
-- 语言名归一化 + 模糊匹配：引擎返回什么奇怪写法都能落到配置里的名字
--  例：schinese / zh-CN / Chinese / TraditionalChinese / 简体中文
local function SourceLanguage(name)
    local normalized = NormalizeLanguage(name)
    if normalized ~= nil then return normalized end
    if type(name) ~= "string" then return nil end
    local lower = string.lower(name)
    if string.find(lower, "chin", 1, true) ~= nil or string.find(lower, "zh", 1, true) ~= nil then
-- 本模组只带简体表，繁体也先落到简体，总比显示英文强
        if MCF_Language.strings["Chinese"] ~= nil then return "Chinese" end
    end
    if string.find(lower, "english", 1, true) ~= nil then
        if MCF_Language.strings["English"] ~= nil then return "English" end
    end
-- 俄语：引擎给全名 "Russian" 由 ALIASES 接住，这里兜住 ru-RU / russkiy 一类写法
    if string.find(lower, "russ", 1, true) ~= nil
        or string.find(lower, "ru", 1, true) == 1 then
        if MCF_Language.strings["Russian"] ~= nil then return "Russian" end
    end
    return nil
end
local function DetectLanguage()
    local detected = MCF_Language.Force
    if detected == nil and type(Language) == "function" then
        local ok, result = MCF_Invoke(Language)
        if ok and type(result) == "string" then detected = result end
    end
    MCF_Language.rawLanguage = detected
    local normalized = SourceLanguage(detected)
    if normalized ~= nil then return normalized end
    return MCF_Language.FALLBACK
end
-- 读一遍所有语言文件（dofile 阶段失败过一次的话，这里可以重来）
local function LoadFiles()
    MCF_Language.strings = {}
    local list = LanguageConfig.available
    if type(list) ~= "table" then list = { MCF_Language.FALLBACK } end
    local okCount = 0
    for i = 1, #list do
        local name = list[i]
        local ok, err = MCF_Invoke(dofile, SID.Join("scripts/Language/" .. name .. ".lua"))
        if ok and MCF_Language.strings[name] ~= nil then
            okCount = okCount + 1
        elseif not ok then
-- 本文件比 scripts/utils.lua 先加载，双语出口还不一定在，先探再走
            local tip = "MCF: language load failed: " .. tostring(name)
                .. " (" .. tostring(err) .. ")"
            if type(Grid) == "table" and type(Grid.Utils) == "table"
                and type(Grid.Utils.LogRaw) == "function" then
                Grid.Utils.LogRaw(tip)
            elseif type(Log) == "function" then
                MCF_Invoke(Log, tip)
            end
        end
    end
    MCF_Language.loadedCount = okCount
    return okCount > 0
end
-- 重新识别一次当前语言；表没读进来（或缺关键 key）就重新读文件
--  dofile 阶段引擎可能还没准备好（Language() 返回 nil 会一直落到英文），
--  所以进战局时要再调一次
function MCF_Language.Refresh()
    local current = DetectLanguage()
    local table_ = MCF_Language.strings[current]
    if table_ == nil or table_.load_title == nil then
        if LoadFiles() then
            current = DetectLanguage()
            table_ = MCF_Language.strings[current]
        end
    end
    MCF_Language.current = current
    MCF_Language.ready = table_ ~= nil
    return MCF_Language.current
end
-- 加载所有语言文件并确定当前语言
function MCF_Language.Init()
    MCF_Language.current = nil
    MCF_Language.Force = MCF_Language.Force or LanguageConfig.force
    LoadFiles()
    MCF_Language.current = DetectLanguage()
    MCF_Language.ready = MCF_Language.strings[MCF_Language.current] ~= nil
    return MCF_Language.current
end
-- 取当前语言的文本；没有就降级英语，再没有返回 nil
function MCF_Language.Get(key)
    if type(key) ~= "string" then return nil end
    local current = MCF_Language.strings[MCF_Language.current]
    if current ~= nil and current[key] ~= nil then return current[key] end
    local fallback = MCF_Language.strings[MCF_Language.FALLBACK]
    if fallback ~= nil and fallback[key] ~= nil then return fallback[key] end
    return nil
end
-- 取文本，实在没有就用调用方给的默认值
function MCF_Language.GetOr(key, default)
    local text = MCF_Language.Get(key)
    if text == nil then return default end
    return text
end
-- 界面统一取词：当前语言表 → 英语表 → 调用方兜底（zh / en）
--  用法：MCF_Lang("protect_hud_title", "发育保护  %02d:%02d", "Protection  %02d:%02d")
--  返回的是"格式串"，调用方自己 string.format；两边的参数个数必须一致。
function MCF_Lang(key, zh, en)  -- 界面文案：优先语言表，其次按语言二选一
    if type(key) == "string" then
        local text = MCF_Language.Get(key)
        if type(text) == "string" then return text end
    end
    if MCF_Language.current == "Chinese" then return zh end
    return en or zh
end
