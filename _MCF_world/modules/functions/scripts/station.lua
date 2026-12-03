-- _MCF_functions / station.lua —— 功能方块 GUI（工作台 / 熔炉 / 箱子）
MCFunctions = MCFunctions or {}
local F = MCFunctions
local ST = F.Stations or {}
F.Stations = ST
local Config = F.Config or {}
local B = F.Bridge
local Craft = F.Craft
local Smelt = F.Smelt
local U = F.Util
local ST_DEBUG = true  -- 熔炉交互调试日志开关 排查放入被拒 排查完改 false
local ST_TICK_DEBUG = false  -- 熔炉 tick 流水日志开关（ignite/cook-done 每熔炼事件一条）默认关
local function STLog(text)  -- 熔炉交互调试日志 只吃ASCII 高频tick/交互流水 改走 LogToFile 不刷控制台
    if ST_DEBUG ~= true then return end
    local safe = string.gsub(tostring(text), "[^\32-\126]", "?")
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.ST] ", safe, true)
    elseif type(LogToFile) == "function" then
        if type(MCF_Invoke) == "function" then MCF_Invoke(LogToFile, "[MCF.ST] " .. safe) else LogToFile("[MCF.ST] " .. safe) end
    elseif type(Log) == "function" then
        if type(MCF_Invoke) == "function" then MCF_Invoke(Log, "[MCF.ST] " .. safe) else Log("[MCF.ST] " .. safe) end
    end
end
local function STTickLog(text)  -- tick 流水：受 ST_TICK_DEBUG 单独门控（量最大，默认静默）
    if ST_TICK_DEBUG ~= true then return end
    return STLog(text)
end
-- 拆分加载器：station/ 子文件按序加载（00 → 90）
-- 原 station.lua 其余部分已拆入 station/ 目录；共享局部变量经 E 表注入。
local E = {}
E.F = F
E.ST = ST
E.Config = Config
E.B = B
E.Craft = Craft
E.Smelt = Smelt
E.U = U
E.ST_DEBUG = ST_DEBUG
E.STLog = STLog
E.STTickLog = STTickLog
local stationParts = {
    "00_uikit.lua",
    "05_shoptip.lua",
    "10_state.lua",
    "20_panel.lua",
    "30_inventory.lua",
    "40_furnace.lua",
    "50_build.lua",
    "60_close.lua",
    "70_cursor.lua",
    "80_clickdrop.lua",
    "85_brew.lua",
    "87_ench.lua",
    "90_frame.lua",
}
for i = 1, #stationParts do
    MCF_STATION_ENV = E  -- 全局交接：dofile 返回值不可靠，子文件从这里拿 E
    MCF_SID.Load("modules/functions/scripts/station/" .. stationParts[i])
    MCF_STATION_ENV = nil
end
