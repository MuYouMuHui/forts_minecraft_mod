-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.player_spawn = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("modules/players/spawn/01_zones.lua")
SID.Load("modules/players/spawn/02_plan.lua")
SID.Load("modules/players/spawn/03_rejoin.lua")
