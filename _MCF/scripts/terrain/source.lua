-- 地形源：原版地面缓存 / 波形地形 / 空岛（分片装配）
MCFModules = MCFModules or {}
MCFModules.terrain_source = MCFModules.terrain_source or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/terrain/source/01_source.lua")
SID.Load("scripts/terrain/source/02_source.lua")
SID.Load("scripts/terrain/source/03_source.lua")
SID.Load("scripts/terrain/source/04_source.lua")
SID.Load("scripts/terrain/source/05_siege.lua")
SID.Load("scripts/terrain/source/06_sky_themes.lua")
