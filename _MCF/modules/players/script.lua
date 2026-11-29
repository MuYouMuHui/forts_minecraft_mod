-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.player_runtime = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("modules/players/script/01_settings.lua")
SID.Load("modules/players/script/02_world.lua")
SID.Load("modules/players/script/03_restore.lua")
SID.Load("modules/players/script/04_movement.lua")
SID.Load("modules/players/script/05_skins.lua")
SID.Load("modules/players/script/06_lifecycle.lua")
SID.Load("modules/players/script/07_input.lua")
SID.Load("modules/players/script/08_inventory.lua")
