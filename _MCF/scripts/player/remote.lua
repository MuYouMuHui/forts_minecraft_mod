-- 远端玩家：插值 / 动画 / 渲染（分片装配）
MCFModules = MCFModules or {}
MCFModules.player_remote = MCFModules.player_remote or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/remote/01_remote.lua")
SID.Load("scripts/player/remote/02_remote.lua")
