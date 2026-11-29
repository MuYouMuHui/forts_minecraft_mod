-- 玩家同步：状态收发与校验（分片装配）
MCFModules = MCFModules or {}
MCFModules.player_sync = MCFModules.player_sync or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/sync/01_sync.lua")
SID.Load("scripts/player/sync/02_sync.lua")
