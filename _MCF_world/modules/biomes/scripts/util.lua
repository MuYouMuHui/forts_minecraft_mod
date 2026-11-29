-- util.lua —— 群系模组自己的小工具
-- 模块环境是独立的：框架的 Grid.Utils 在这里根本不存在（模块脚本只 dofile
-- 到 scripts/forts.lua），所以这边需要的东西都自己写一份。
local U = {}
MCFBiomes = MCFBiomes or {}
MCFBiomes.Util = U
-- 中英双语日志：实现和文案表都在框架里（各模组共用同一份，格式才不会走样）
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
-- 这里不再重复安装，免得把根装好的前缀覆盖掉。
local diagDone = false
function U.Log(msg)
    local text = tostring(msg)
    if not diagDone then
        diagDone = true
-- 一次性诊断：log.lua 到底有没有载入成功、日志器还在不在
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
        Logger.Write("[MCF.World] ", text, true)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, "[MCF.World] " .. text) end
end
-- 高频生成期流水（种树/长成/等待提示）专用：只写 log.txt 不刷控制台
function U.LogFile(msg)
    local text = tostring(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write("[MCF.World] ", text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.World] " .. text)
    else
        U.Log(text)
    end
end
-- 中文日志：把 UTF-8 转成 UTF-16LE 字节再交给 LogW。
-- 模块源码是 UTF-8，L"中文" 里其实是 UTF-8 字节，直接给 LogW 会乱码；
-- 这里运行时转字节，效果和 UTF-16 源文件里的 L"..." 一样。
-- 用法：U.LogWide("[MCF] 群系: 草皮列 ", n)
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
    if string.find(s, "\0", 1, true) ~= nil then return true end
    if not WIDE_LITERALS then return false end
    if #s % 2 ~= 0 then return false end
    return not IsUtf8(s)
end
-- 「每个 UTF-8 字节后面都跟一个 0」= UTF-8 源文件里 L"..." 的垃圾产物
-- 例如 "中" 的 e4 b8 ad 变成 e4 00 b8 00 ad 00；抽掉那些 0 就还原成 UTF-8。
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
    if type(value) == "number" then return Utf8ToWide(tostring(value)) end
    local text = tostring(value)
    if IsWide(text) then
        local stripped = Unwiden(text)
        if stripped ~= nil and string.find(stripped, "[\128-\255]") ~= nil then
            return Utf8ToWide(stripped)
        end
        return text
    end
    return Utf8ToWide(text)
end
function U.N(value)
    return AsWide(value)
end
-- 当前语言是不是中文（统一问日志器，拿不到就当英文）
function U.IsChinese()
    if type(MCFLog) == "table" and type(MCFLog.IsChinese) == "function" then
        local ok, isCn = MCF_Invoke(MCFLog.IsChinese)
        if ok then return isCn == true end
    end
    return false
end
function U.LogWide(...)
    if type(LogW) ~= "function" then return false end
-- 需求：中文客户端打中文，其它语言打英文。中文调用点请改用 U.LogBoth(en, ...)
    if not U.IsChinese() then return false end
-- 一律逐段 AsWide 再拼；宽串和窄串直接 `..` 会抛 wstring 拼接错误，
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil then parts[#parts + 1] = AsWide(v) end
    end
    local ok = MCF_Invoke(LogW, table.concat(parts))
    return ok == true
end
-- 成对输出：中文环境打中文行，其它语言打英文行（一条日志只有一行）
-- 用法：U.LogBoth("biome registered: " .. id, L"[MCF] 群系已注册: ", id)
function U.LogBoth(english, ...)
    U.Log(tostring(english))
    return true
end
-- 高频事件的成对输出（种树/长成等生成期流水）：只写 log.txt 不刷控制台
function U.LogBothFile(english, ...)
    U.LogFile(tostring(english))
    return true
end
-- 强制日志：和 U.Log 一样走双语出口（不受任何开关影响）
function U.LogForce(msg)
    U.Log(msg)
end
function U.IsFinite(value)
    return type(value) == "number" and value == value and value ~= math.huge
        and value ~= -math.huge
end
function U.Clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end
local function FmtInt(value)
    if not U.IsFinite(value) then return "0" end
    local text = tostring(math.floor(value))
    local out = text:reverse():gsub("(%d%d%d)", "%1,")
    out = out:reverse()
    if out:sub(1, 1) == "," then out = out:sub(2) end
    return out
end
U.FmtInt = FmtInt
-- 确定性噪声（项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
-- ★ world dump 实证（desyncs/desync-139 20261114_122856）：引擎在玩家重进时
-- 【不会】恢复确定性随机流状态 —— 重进端第一笔抽取值不在房主历史里，流种子
-- 完全不同；而引擎把随机流状态纳入 desync 判定。实测：重进端用全新流重推
-- 群系分带（恰好 5 笔抽取）当场被判失步。
-- ★ 所以：开局阶段（EnsureGenSeed → PoolReset，所有在座端共享同一条流）把
-- 整池从 GetRandomFloat 抽满存进 data；键值映射（key → 值）也存 data。
-- 游戏中的一切取值只按 data 游标取池 / 查映射，不再触碰共享流 ——
-- 重进端从 data 恢复池、游标与映射，分带/修复/生长与各端逐格一致。
-- 池按游标环形复用；映射随 genSeed 换局重置（防止无限膨胀）。
U.POOL_SIZE = 512

-- 池初始化 / 换局重置映射：genSeed 没变且池已就位 → 直接复用（重进端走这条路）。
-- allowDraw 必须来自"Update frame==1 为开局、>1 为游戏已开始"的判据
-- （biomes 用 State.frames 镜像引擎帧号）：开局 setup 窗口内才允许补抽；
-- 重进端池缺失（旧存档）时**绝不补抽**——否则一次性 512 笔流抽取必被判 desync，
-- 走 Noise01/PoolTake 的确定性 0.5 降级，各端一致不分叉。
function U.PoolReset(genSeed, allowDraw)
    if type(data) ~= "table" then return false end
    local d = data.mcfBiomeNoise
    if type(d) == "table" and tonumber(d.genSeed) == (tonumber(genSeed) or 0)
        and type(d.values) == "table" and #d.values >= U.POOL_SIZE
        and type(d.map) == "table" then
        return true
    end
    if allowDraw == false then return false end
    if type(GetRandomFloat) ~= "function" then return false end
    local values = {}
    for i = 1, U.POOL_SIZE do
        local ok, v = MCF_Invoke(GetRandomFloat, 0, 1, "mcf biome rand pool")
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            values[i] = v
        else
            values[i] = 0.5
        end
    end
    data.mcfBiomeNoise = { genSeed = tonumber(genSeed) or 0,
        values = values, idx = 0, map = {} }
    return true
end

-- 按游标取池（环形复用）。全端在相同事件取相同次数 → 游标一致 → 取值一致。
function U.PoolTake()
    if type(data) ~= "table" then return 0.5 end
    local d = data.mcfBiomeNoise
    if type(d) ~= "table" or type(d.values) ~= "table" or #d.values == 0 then
        return 0.5
    end
    d.idx = (math.floor(tonumber(d.idx) or 0) + 1) % #d.values
    return d.values[d.idx + 1]
end

-- 稳定键：同一 (col,row,salt) 键永得同值；键值映射存 data（重进端直接查表）。
function U.Noise01(col, row, salt)
    if type(data) ~= "table" or type(data.mcfBiomeNoise) ~= "table"
        or type(data.mcfBiomeNoise.map) ~= "table" then return 0.5 end
    local key = tostring(col) .. "#" .. tostring(row) .. "#" .. tostring(salt)
    local v = data.mcfBiomeNoise.map[key]
    if v ~= nil then return v end
    v = U.PoolTake()
    data.mcfBiomeNoise.map[key] = v
    return v
end

-- 一次性骰（键里带帧号、永不重查）：直接取池，不进键控映射（避免映射膨胀）。
-- 这类骰在事件发生当帧全端各取一次（池游标一致 → 同值）；历史事件的值
-- 都已落进 State（data 持久化），重进端不会重推。
function U.Rand()
    return U.PoolTake()
end

-- 从 a 到 b 的整数（两端都含）—— 一次性骰版
function U.RandRange(a, b)
    if b < a then a, b = b, a end
    local value = a + math.floor(U.Rand() * (b - a + 1))
    if value > b then value = b end
    if value < a then value = a end
    return value
end
-- 从 a 到 b 的确定性整数（两端都包含）
function U.IntRange(col, row, salt, a, b)
    if b < a then a, b = b, a end
    local t = U.Noise01(col, row, salt)
    local value = a + math.floor(t * (b - a + 1))
    if value > b then value = b end
    return value
end
