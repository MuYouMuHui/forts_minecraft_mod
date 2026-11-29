-- 手持方块：末影箱方块（配件组件）
--  贴图：tool_ender_chest.png，已按最近邻居放大到 128x128
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-ender-chest", "tool_ender_chest.png", 0.55, -0.54)
