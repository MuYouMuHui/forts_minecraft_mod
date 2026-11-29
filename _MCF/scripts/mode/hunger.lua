-- 饥饿游戏：收缩区 / 箱子 / 毒圈（分片装配）
MCFModules = MCFModules or {}
MCFModules.mode_hunger = MCFModules.mode_hunger or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/mode/hunger/01_hunger.lua")
SID.Load("scripts/mode/hunger/02_hunger.lua")
SID.Load("scripts/mode/hunger/03_hunger.lua")
