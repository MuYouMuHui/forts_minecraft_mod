-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.player_records = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/state/01_items.lua")
SID.Load("scripts/player/state/02_records.lua")
SID.Load("scripts/player/state/03_inventory.lua")
--  ④首帧全量初始化（P.BootAll / P.BootReset）
SID.Load("scripts/player/state/04_boot.lua")
