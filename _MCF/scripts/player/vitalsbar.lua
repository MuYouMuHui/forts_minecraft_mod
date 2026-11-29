-- 状态条：生命 / 饱食 / 氧气（分片装配）
MCFModules = MCFModules or {}
MCFModules.player_vitalsbar = MCFModules.player_vitalsbar or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/vitalsbar/01_vitalsbar.lua")
SID.Load("scripts/player/vitalsbar/02_vitalsbar.lua")
