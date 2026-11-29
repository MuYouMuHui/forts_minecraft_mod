-- 闭合空间遮罩：判定 / 选材 / 绘制（分片装配）
MCFModules = MCFModules or {}
MCFModules.blocks_mask = MCFModules.blocks_mask or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/blocks/mask/01_mask.lua")
SID.Load("scripts/blocks/mask/02_mask.lua")
