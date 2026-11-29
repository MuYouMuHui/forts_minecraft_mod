-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.world_runtime = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/api/01_state.lua")
SID.Load("scripts/api/02_generation.lua")
SID.Load("scripts/api/03_restore.lua")
