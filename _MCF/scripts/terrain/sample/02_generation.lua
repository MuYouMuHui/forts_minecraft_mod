-- 地形生成：洞系 / 矿石 / 分帧铺方块（分片装配）
MCFModules = MCFModules or {}
MCFModules.terrain_sampling = MCFModules.terrain_sampling or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/terrain/sample/02_generation/01_generation.lua")
SID.Load("scripts/terrain/sample/02_generation/02_generation.lua")
SID.Load("scripts/terrain/sample/02_generation/03_generation.lua")
