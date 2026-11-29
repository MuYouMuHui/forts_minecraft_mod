-- MCF Blocks module: small self contained helpers.
-- A mod script has its own Lua environment, so it cannot read the framework
-- files. Everything the module needs has to live inside this mod folder.
MCFBlocks = MCFBlocks or {}
local U = {}
MCFBlocks.Util = U
U.PREFIX = "[MCF.World] "
-- Log only accepts ASCII, so anything else is replaced by '?'
function U.Ascii(s)
    if type(s) == "number" then s = tostring(s) end
    if type(s) ~= "string" then s = "<" .. type(s) .. ">" end
    return (s:gsub("[^\32-\126\t]", "?"))
end
-- 中英双语日志：实现和文案表都在框架里（各模组共用，格式统一）
local savedPath = path
local logOk, logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = savedPath
local logErr = nil
if logOk ~= true then logErr = logMod end
local Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    Logger = MCFLog
elseif logOk and type(logMod) == "table" and type(logMod.Write) == "function" then
    Logger = logMod
end
-- 全局 Log / LogToFile 的双语安装由合并后的根 script.lua 统一做（前缀 [MCF.World]），
--  这里不再重复安装，免得把根装好的前缀覆盖掉。
local diagDone = false
function U.Log(msg)
    local text = U.Ascii(msg)
    if not diagDone then
        diagDone = true
--  一次性诊断：log.lua 到底有没有载入成功、日志器还在不在
        if type(Log) == "function" then
            MCF_Invoke(Log, "diag load=" .. tostring(logOk)
                .. " err=" .. tostring(logErr)
                .. " logger=" .. tostring(Logger ~= nil)
                .. " write=" .. tostring(Logger ~= nil and type(Logger.Write) or "nil")
                .. " tips=" .. tostring(type(MCFTips))
                .. " lang=" .. tostring(type(Language))
                .. " current=" .. tostring(MCFLog ~= nil and MCFLog.current or "?")
                .. " chinese=" .. tostring(MCFLog ~= nil and MCFLog.chinese or false))
        end
    end
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write(U.PREFIX, text, true)
        return
    end
    if type(LogForce) == "function" then
        MCF_Invoke(LogForce, U.PREFIX .. text)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, U.PREFIX .. text)
    end
end
-- 周期性/每次跨脚本调用的失败分支专用：一坏就按帧刷屏，只写 log.txt 不刷控制台
function U.LogFile(msg)
    local text = U.Ascii(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write(U.PREFIX, text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, U.PREFIX .. text)
    else
        U.Log(text)
    end
end
-- 中文日志：把 UTF-8 转成 UTF-16LE 字节再交给 LogW。
--  模块源码是 UTF-8，L"中文" 里其实是 UTF-8 字节，直接给 LogW 会乱码；
--  这里运行时转字节，效果和 UTF-16 源文件里的 L"..." 一样。
--  用法：U.LogWide("[MCF] 方块模块: 数据 ", n, " 块")
local function Utf8ToWide(text)
    local out = {}
    local i, n = 1, #text
    while i <= n do
        local b = string.byte(text, i)
        local cp, size
        if b < 0x80 then
            cp, size = b, 1
        elseif b < 0xC0 then
            cp, size = nil, 1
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
            out[#out + 1] = string.char(0x3F, 0x00)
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
U.ToWide = Utf8ToWide
-- 引擎对 L"..." 的处理有两种可能：① 直接返回 UTF-16LE 字节；② 纯 Lua，原样返回 UTF-8。
-- 探一次，两种都能处理；全程不用 towstring（按 ANSI 转，中文会乱）。
local function ProbeWideLiteral()
    local ok, probe = MCF_Invoke(function() return L"中" end)  -- 处理util中的回调逻辑 ok为调用成功标记 probe为probe
    if ok and type(probe) == "string" then return probe end
    return nil
end
local probeText = ProbeWideLiteral()
if probeText == nil then
    L = function(text) return text end
    probeText = ProbeWideLiteral()
end
local WIDE_LITERALS = (probeText ~= nil and #probeText == 2)
U.WideLiterals = WIDE_LITERALS
local function IsWide(s)
    if string.find(s, "\0", 1, true) ~= nil then return true end
    if not WIDE_LITERALS then return false end
    if #s % 2 ~= 0 then return false end
    local i, n = 1, #s
    while i <= n do
        local b = string.byte(s, i)
        if b < 0x80 then
            i = i + 1
        elseif b >= 0xC2 and b <= 0xDF and i + 1 <= n then
            i = i + 2
        elseif b >= 0xE0 and b <= 0xEF and i + 2 <= n then
            i = i + 3
        elseif b >= 0xF0 and b <= 0xF4 and i + 3 <= n then
            i = i + 4
        else
            return true
        end
    end
    return false
end
local function AsWide(value)
    if type(value) == "number" then return Utf8ToWide(tostring(value)) end
    local text = tostring(value)
    if WIDE_LITERALS and IsWide(text) then return text end
    return Utf8ToWide(text)
end
function U.N(value)
    return AsWide(value)
end
function U.LogWide(...)
    if type(LogW) ~= "function" then return end
--  一律逐段 AsWide 再拼；宽串和窄串直接 `..` 会抛 wstring 拼接错误，
--  把调用者整个打断。
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil then parts[#parts + 1] = AsWide(v) end
    end
    MCF_Invoke(LogW, table.concat(parts))
end
function U.IsFinite(v)
    return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end
function U.Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
function U.FmtInt(v)
    if not U.IsFinite(v) then return "n/a" end
    if v >= 0 then return tostring(math.floor(v)) end
    return tostring(math.ceil(v))
end
-- number of keys in a table (Lua has no built-in for this)
function U.CountKeys(t)
    if type(t) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end
-- Control frame is global state (screen / world). Always restore it.
function U.WithControlFrame(frame, fn, ...)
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
