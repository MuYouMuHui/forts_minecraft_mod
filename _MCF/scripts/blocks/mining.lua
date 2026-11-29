-- 挖掘：选框 / 裂纹 / 破坏结算（分片装配）
MCFModules = MCFModules or {}
MCFModules.blocks_mining = MCFModules.blocks_mining or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/blocks/mining/01_mining.lua")
SID.Load("scripts/blocks/mining/02_mining.lua")
SID.Load("scripts/blocks/mining/03_mining.lua")
