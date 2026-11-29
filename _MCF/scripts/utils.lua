-- grid/utils.lua —— 网格通用工具
-- Lua 5.1：没有位运算 / goto / table.unpack / table.pack
-- 本文件只放和网格业务无关的纯函数。
Grid.Utils = {}
-- 日志（Log 只接受 ANSI 字符，中文会被拒绝，所以框架日志正文一律英文；
-- 中文由 log.lua 从 tips.lua 的宽字面量里取，两半拼成一条双语日志）
Grid.Utils.PREFIX = "[MCF.Grid] "
-- 共享的双语日志实现（各模组同一份）：[前缀] 中文短语 | 原始英文消息
local savedPath = path
-- dofile 的返回值就是日志器本体：不依赖全局表，任何环境下都拿得到
local logOk, logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = savedPath
local Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    Logger = MCFLog
elseif logOk and type(logMod) == "table" and type(logMod.Write) == "function" then
    Logger = logMod
end
-- 把本环境里的裸 Log / LogToFile / LogW / LogForce 也接到同一个日志器上：
-- 框架里还有几十处 MCF_Invoke(Log, ...)，不接进来就绕过上屏分级继续刷屏。
if type(MCFLog) == "table" and type(MCFLog.InstallGlobals) == "function" then
    MCF_Invoke(MCFLog.InstallGlobals, "[MCF] ")
end
-- 把非 ASCII 换成 ?，防止窄字符串接口乱码
function Grid.Utils.Ascii(s)
    if type(s) == "number" then s = tostring(s) end
    if type(s) ~= "string" then s = "<" .. type(s) .. ">" end
    return (s:gsub("[^\32-\126\t]", "?"))
end
-- 真正写日志的唯一出口：按当前语言打一行（中文 / 英文）
function Grid.Utils.LogRaw(msg)
    local text = Grid.Utils.Ascii(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write(Grid.Utils.PREFIX, text)
        return
    end
    if type(Log) ~= "function" then return end
    Log(Grid.Utils.PREFIX .. text)
end
function Grid.Utils.Log(msg)
    if not Grid.config.LogEnabled then return end
    Grid.Utils.LogRaw(msg)
end
function Grid.Utils.LogVerbose(msg)
    if not Grid.config.LogVerbose then return end
    Grid.Utils.LogRaw(msg)
end
-- 强制输出：不受 LogEnabled 影响，用于用户明确要求看到的阶段报告
function Grid.Utils.LogForce(msg)
    Grid.Utils.LogRaw(msg)
end
-- 只写文件、不刷控制台：大段输出（地图快照）用这个
-- ★ 为什么返回布尔：Ctrl+P 的地图快照有几百行，一旦这里悄悄失败（Logger 存在
--   但内部的引擎出口拿不到），调用方必须知道并换一条路重试，否则日志里
--   一行痕迹都没有、玩家只能看到"按了没反应"。
function Grid.Utils.LogFile(msg)
    local text = Grid.Utils.Ascii(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        local ok, ret = MCF_Invoke(Logger.Write, Grid.Utils.PREFIX, text, true)
-- Logger.Write 正常返回 true；返回 false 表示连引擎文件出口都没有
        if ok and ret ~= false then return true end
    end
    if type(LogToFile) == "function" then
        local ok, ret = MCF_Invoke(LogToFile, Grid.Utils.PREFIX .. text)
        return ok and ret ~= false
    end
    if type(Log) == "function" then
        local ok, ret = MCF_Invoke(Log, Grid.Utils.PREFIX .. text)
        return ok and ret ~= false
    end
    return false
end
-- 中文日志（宽字符串）
local function Utf8ToWide(text)
    local out = {}
    local i, n = 1, #text
    while i <= n do
        local b = string.byte(text, i)
        local cp, size
        if b < 0x80 then
            cp, size = b, 1
        elseif b < 0xC0 then
            cp, size = nil, 1  -- 孤立的延续字节
        elseif b < 0xE0 then
            cp, size = b - 0xC0, 2
        elseif b < 0xF0 then
            cp, size = b - 0xE0, 3
        else
            cp, size = b - 0xF0, 4
        end
        if cp ~= nil then
            if i + size - 1 > n then
                cp = nil
            else
                for k = 1, size - 1 do
                    local c = string.byte(text, i + k)
                    if c == nil or c < 0x80 or c > 0xBF then
                        cp = nil
                        break
                    end
                    cp = cp * 64 + (c - 0x80)
                end
            end
        end
        if cp == nil then
            out[#out + 1] = string.char(0x3F, 0x00)  -- '?'
            i = i + 1
        elseif cp < 0x10000 then
            out[#out + 1] = string.char(cp % 256, math.floor(cp / 256))
            i = i + size
        else
            cp = cp - 0x10000
            local hi = 0xD800 + math.floor(cp / 1024)
            local lo = 0xDC00 + (cp % 1024)
            out[#out + 1] = string.char(hi % 256, math.floor(hi / 256),
                lo % 256, math.floor(lo / 256))
            i = i + size
        end
    end
    return table.concat(out)
end
Grid.Utils.ToWide = Utf8ToWide
-- 引擎对 L"..." 的处理（LuaPlusC 实测结论）：
local function ProbeWideLiteral()
    local ok, probe = MCF_Invoke(function() return L"中" end)  -- 处理utils中的回调逻辑 ok为调用成功标记 probe为probe
    if ok and type(probe) == "string" then return probe end
    return nil
end
local probeText = ProbeWideLiteral()
if probeText == nil then
-- 引擎没有定义 L：补一个“原样返回”的兜底，让 L"..." 至少能跑通
    L = function(text) return text end
    probeText = ProbeWideLiteral()
end
-- 探针只有 2 字节时，L"中" 才是真宽字面量（UTF-16 源文件的产物）
local WIDE_LITERALS = (probeText ~= nil and #probeText == 2)
Grid.Utils.WideLiterals = WIDE_LITERALS
-- 已经是 UTF-16LE 字节？
local function IsUtf8(s)
    local i, n = 1, #s
    while i <= n do
        local b = string.byte(s, i)
        local need = 0
        if b < 0x80 then
            need = 0
        elseif b >= 0xC2 and b <= 0xDF then
            need = 1
        elseif b >= 0xE0 and b <= 0xEF then
            need = 2
        elseif b >= 0xF0 and b <= 0xF4 then
            need = 3
        else
            return false
        end
        if i + need > n then return false end
        for k = 1, need do
            local c = string.byte(s, i + k)
            if c < 0x80 or c > 0xBF then return false end
        end
        i = i + need + 1
    end
    return true
end
local function IsWide(s)
    if type(s) ~= "string" then return true end
    if string.find(s, "\0", 1, true) ~= nil then return true end
    if not WIDE_LITERALS then return false end
    if #s % 2 ~= 0 then return false end
-- 合法 UTF-8 就是普通字面量；不合法则只可能是宽串字节
    return not IsUtf8(s)
end
-- 「每个 UTF-8 字节后面都跟一个 0」= UTF-8 源文件里 L"..." 的垃圾产物
-- 例如 "中" 的 e4 b8 ad 变成 e4 00 b8 00 ad 00；把那些 0 抽掉就还原成 UTF-8。
-- 纯 ASCII 的宽串也能被这条救回来（结果同样是原文），所以可以放心先试。
local function Unwiden(s)
    local n = #s
    if n < 2 or n % 2 ~= 0 then return nil end
    local out = {}
    local i = 1
    while i <= n do
        if string.byte(s, i + 1) ~= 0 then return nil end
        out[#out + 1] = string.char(string.byte(s, i))
        i = i + 2
    end
    return table.concat(out)
end
local function AsWide(value)
    if type(value) == "wstring" then return value end
    if type(value) == "number" then return Utf8ToWide(tostring(value)) end
    local text = tostring(value)
-- ① 已经是对的 UTF-16LE（来自 utf-16 的 tips.lua）：原样透传，不能再转
    if IsWide(text) then
-- ② 但要先排除「UTF-8 源文件里 L"..." 的垃圾」：抽掉夹着的 0 还原成 UTF-8
        local stripped = Unwiden(text)
        if stripped ~= nil and string.find(stripped, "[\128-\255]") ~= nil then
            return Utf8ToWide(stripped)
        end
        return text
    end
-- ③ 普通 UTF-8（本模组 UTF-8 源文件里的所有字面量）：转一次
    return Utf8ToWide(text)
end
-- 数字/普通值 -> 宽字符串
function Grid.Utils.N(value)
    return AsWide(value)
end
-- 把若干段（宽字面量 / 普通 UTF-8 字符串 / 数字）拼成一条 UTF-16LE 宽字符串
-- 逐段统一成宽字节再拼：UTF-16LE 与 UTF-8 直接 `..` 混拼会错位。
function Grid.Utils.Wide(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil then
            parts[#parts + 1] = AsWide(v)
        end
    end
    return table.concat(parts)
end
-- 取当前语言的文案表（lang/tips.lua）
function Grid.Utils.Tips()
    if type(MCFTips) ~= "table" then return nil end
    local lang = "English"
    if MCF_Language ~= nil and type(MCF_Language.current) == "string" then
        lang = MCF_Language.current
    end
    return MCFTips[lang] or MCFTips.English
end
-- 按 key 取文案： LogW(Grid.Utils.Tip("模块载入"))
-- tips 表缺失时退回 key 本身，至少不会崩
function Grid.Utils.Tip(key, fallback)
    local tips = Grid.Utils.Tips()
    local value = nil
    if tips ~= nil then value = tips[key] end
    if value == nil then value = fallback end
    if value == nil then value = tostring(key) end
    return value
end
-- 当前语言是不是中文（统一从 MCFLog 取，拿不到就当英文）
function Grid.Utils.IsChinese()
    if MCFLog ~= nil and type(MCFLog.IsChinese) == "function" then
        local ok, isCn = MCF_Invoke(MCFLog.IsChinese)
        if ok then return isCn == true end
    end
    return false
end
-- 输出中文日志：只在玩家语言是中文时才打。
function Grid.Utils.LogWide(...)
    if type(LogW) ~= "function" then return false end
    if not Grid.Utils.IsChinese() then return false end
    return false
end
-- 详细日志（受 LogVerbose 开关控制）的中文版
function Grid.Utils.LogVerboseWide(...)
    if not Grid.config.LogVerbose then return end
    Grid.Utils.LogWide(...)
end
-- 阶段性日志：正文是英文，中文由 log.lua 按 tips.lua 的文案表替换。
-- 落点（控制台 / 文件）由 log.lua 的上屏白名单决定，调用点不用关心。
function Grid.Utils.LogBoth(english, ...)
    if type(english) ~= "string" then english = tostring(english) end
    Grid.Utils.LogRaw(english)
    return true
end
-- Error: 开头整行标红：必须绕过中文映射，否则行首不再是 Error，红字会丢
function Grid.Utils.Error(msg)
    local text = Grid.Utils.Ascii("Error: " .. tostring(msg))
    if Logger ~= nil and type(Logger.WriteKey) == "function" then
        Logger.WriteKey("", text)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, text) end
end
-- 同一错误按物理帧限频，避免每帧刷屏
function Grid.Utils.ErrorRate(key, msg)
    if key == nil then key = tostring(msg) end
    if Grid.Utils.rateLast == nil then Grid.Utils.rateLast = {} end
    local limit = 25
    local now = Grid.Utils.frame or 0
    local last = Grid.Utils.rateLast[key]
    if last ~= nil and (now - last) < limit then return end
    Grid.Utils.rateLast[key] = now
    Grid.Utils.Error(msg)
end
function Grid.Utils.ClearRate()
    Grid.Utils.rateLast = {}
end
-- 数值
function Grid.Utils.IsFinite(v)
    return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end
function Grid.Utils.Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
function Grid.Utils.CountKeys(t)
    local n = 0
    if type(t) ~= "table" then return n end
    for _ in pairs(t) do n = n + 1 end
    return n
end
-- 固定小数位，-0 归一为 0
function Grid.Utils.Fmt(v, digits)
    if not Grid.Utils.IsFinite(v) then return "n/a" end
    local s = string.format("%." .. (digits or 2) .. "f", v)
    if s:sub(1, 1) == "-" then
        local stripped = s:gsub("^%-", "")
        if tonumber(stripped) == 0 then s = stripped end
    end
    return s
end
-- 带符号整数，-1 不要变成 --1
function Grid.Utils.FmtInt(v)
    if not Grid.Utils.IsFinite(v) then return "n/a" end
    if v >= 0 then return tostring(math.floor(v)) end
    return tostring(math.ceil(v))
end
-- 向量
-- 把引擎返回的向量拆成 x, y，非有限值一律挡掉
function Grid.Utils.XY(pos)
    if pos == nil then return nil, nil end
    local x, y = pos.x, pos.y
    if not Grid.Utils.IsFinite(x) or not Grid.Utils.IsFinite(y) then return nil, nil end
    return x, y
end
-- 引擎安全调用：函数不存在或抛错都返回 nil + 说明，不打断调用方
function Grid.Utils.SafeCall(name, ...)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil, "no such function: " .. Grid.Utils.Ascii(name)
    end
    local results = { MCF_Invoke(fn, ...) }
    if not results[1] then
        return nil, "call failed: " .. Grid.Utils.Ascii(name) .. ": " .. Grid.Utils.Ascii(results[2])
    end
    return unpack(results, 2)
end
-- 控件坐标系是全局状态（FRAME_SCREEN=0 / FRAME_WORLD=1），进出都要还原
function Grid.Utils.WithControlFrame(frame, fn, ...)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, frame)
    end
    local results = { MCF_Invoke(fn, ...) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then return nil end
    return unpack(results, 2)
end
