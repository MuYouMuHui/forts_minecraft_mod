-- [[MCF_world]] Forts Minecraft World —— 方块 / 群系 / 功能站合并后的入口。
dofile("scripts/forts.lua")
-- 路径层：模组内文件路径与跨模组脚本定位的唯一入口（三个模组共用同名 sid.lua）
dofile(path .. "/sid.lua")
local SID = MCF_SID
-- 世界组：方正块 / 群系 / 功能站三个子模块合并成一个模组（原 _MCF_blocks /
-- _MCF_biomes / _MCF_functions），对外仍然只有一个根 script.lua。
MCFWorld = MCFWorld or {}
MCFWorld.MOD_PATH = SID.ModPath
MCFWorld.MODULES = { "blocks", "biomes", "functions" }
-- 统一日志：世界组共用一份（原来三个子模组各带一份副本）。
MCF_Invoke(dofile, SID.Join("scripts/log.lua"))
if type(MCFLog) == "table" and type(MCFLog.InstallGlobals) == "function" then
    MCF_Invoke(MCFLog.InstallGlobals, "[MCF.World] ")
end
-- 按合并前的 priority 顺序载入：方块(20) -> 群系(21) -> 功能站(31)。
SID.Load("modules/blocks/script.lua")
SID.Load("modules/biomes/script.lua")
SID.Load("modules/functions/script.lua")
-- 回调派发表：键名与 MCFWorld.MODULES 对应，按合并前的 priority 顺序执行。
local modules = {
    blocks = MCFBlocks,
    biomes = MCFBiomes,
    functions = MCFunctions,
}
local reported = {}
-- 逐个模块派发同名回调；某个模块出错只记一行日志，不影响别的模块。
local function Dispatch(name, ...)
    local handled = false
    local i
    for i = 1, #MCFWorld.MODULES do
        local key = MCFWorld.MODULES[i]
        local mod = modules[key]
        if type(mod) == "table" and type(mod[name]) == "function" then
            local ok, ret = MCF_Invoke(mod[name], ...)
            if not ok then
                local tag = tostring(key) .. "." .. tostring(name)
                if reported[tag] ~= true then
                    reported[tag] = true
                    if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
                        MCF_Invoke(MCFLog.Err, "World", "module callback failed: " .. tag .. " :: " .. tostring(ret))
                    end
                end
            elseif ret == true then
                handled = true
            end
        end
    end
    return handled
end
function Load(gameStart)
    Dispatch("Load", gameStart)
end
function Update(frame)
    if type(MCFLog) == "table" and type(MCFLog.Tick) == "function" then
        MCF_Invoke(MCFLog.Tick, frame)
    end
    if type(frame) == "number" then
        MCF_TargetRewarm(frame)
    end
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugBegin) == "function" then MCFBlocks.DebugBegin("update") end
    Dispatch("Update", frame)
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugEnd) == "function" then MCFBlocks.DebugEnd("update") end
    if MCFLog and MCFLog.FlushCounts then MCFLog.FlushCounts(frame) end
end
function OnUpdate(timeDelta)
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugBegin) == "function" then MCFBlocks.DebugBegin("onupdate") end
    Dispatch("OnUpdate", timeDelta)
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugEnd) == "function" then MCFBlocks.DebugEnd("onupdate") end
end
function OnDraw(timeDelta)
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugBegin) == "function" then MCFBlocks.DebugBegin("ondraw") end
    Dispatch("OnDraw", timeDelta)
    if MCFBlocks and MCFBlocks.DebugActive == true and type(MCFBlocks.DebugEnd) == "function" then MCFBlocks.DebugEnd("ondraw") end
end
function OnRestart()
    if type(MCFLog) == "table" and type(MCFLog.CacheFlush) == "function" then
        MCF_Invoke(MCFLog.CacheFlush)
    end
    Dispatch("OnRestart")
end
function Cleanup()
    if type(MCFLog) == "table" and type(MCFLog.CacheFlush) == "function" then
        MCF_Invoke(MCFLog.CacheFlush)
    end
    Dispatch("Cleanup")
end
-- 控制台 / 聊天输入框正在收字时，所有快捷键都必须让路
function MCF_ConsoleActive()  -- 控制台 / 聊天输入框是否正在收字
    if type(IsConsoleActive) ~= "function" then return false end
    local ok, active = pcall(IsConsoleActive)
    return ok and active == true
end
-- 按键 / 控制台回调：子模块各自实现，按模块顺序派发；任一模块返回 true 即视为已消费
function OnKey(key, down)
-- 控制台 / 聊天输入中：不处理任何快捷键（需求 ）
    if MCF_ConsoleActive() then return false end
    return Dispatch("OnKey", key, down)
end
function OnControlActivated(name, code, doubleClick)
    return Dispatch("OnControlActivated", name, code, doubleClick)
end
-- 框架推语言用的入口（CallScript 只能调到根 script.lua 里的全局函数）
function mcf_log_SetLanguage(name)
    if MCFLog ~= nil and type(MCFLog.SetLanguage) == "function" then
        local ok, accepted = MCF_Invoke(MCFLog.SetLanguage, name)
        if ok and accepted == true then return true end
    end
    return false
end
-- 日志总控开关：框架（_MCF）用 MCF_LogDebug 事件广播到每个模组
-- 参数是 "1" / "0"（可能带引号）
function MCF_LogDebug(params)  -- 关键错误日志（MCFLog.Err）不受开关影响，永远写出。
    local s = tostring(params or "")
    s = string.gsub(s, "^[%s\"']+", "")
    s = string.gsub(s, "[%s\"']+$", "")
    local on = (s == "1" or s == "true" or s == "on")
    if type(MCFLog) == "table" and type(MCFLog.SetDebug) == "function" then
        MCF_Invoke(MCFLog.SetDebug, on)
    end
    return on
end
SID.Load("scripts/container_sync.lua")  -- 载入共同容器事务和本地预测隔离
-- 附魔选择在所有实例的同一事件内校验并提交。
function MCF_EnchOrder(payload)
    return MCFunctions.Stations.EnchOrder(payload)
end
-- 调试面板采样总开关：Ctrl+F 打开/关闭时由框架同步；默认 false 不采样
function mcf_blocks_debug_set_active(flag)
    local on = (flag == true or flag == 1 or flag == "1" or flag == "on")
    if MCFBlocks ~= nil and type(MCFBlocks.DebugSetActive) == "function" then
        return MCFBlocks.DebugSetActive(on)
    end
    return false
end
-- 调试面板遥测入口：返回扁平方块渲染与缓存统计（只读，仅面板开启时请求）
function mcf_blocks_debug_stats(activeFlag)
    if activeFlag ~= nil and MCFBlocks ~= nil and type(MCFBlocks.DebugSetActive) == "function" then
        local on = (activeFlag == true or activeFlag == 1 or activeFlag == "1" or activeFlag == "on")
        MCFBlocks.DebugSetActive(on)
    end
    if MCFBlocks ~= nil and type(MCFBlocks.DebugStats) == "function" then
        return MCFBlocks.DebugStats()
    end
    return { alive = false }
end
-- 画质档位同步入口：caveBg / nightMask / lod 支持位置参数或打包表
function mcf_blocks_set_quality(caveBg, nightMask, lod)
    if type(caveBg) == "table" then
        local args = caveBg
        caveBg = args.caveBg or args[1]
        nightMask = args.nightMask or args[2]
        lod = args.lod or args[3]
    end
    if MCFBlocks ~= nil and type(MCFBlocks.SetQuality) == "function" then
        return MCFBlocks.SetQuality(caveBg, nightMask, lod)
    end
    return false
end
