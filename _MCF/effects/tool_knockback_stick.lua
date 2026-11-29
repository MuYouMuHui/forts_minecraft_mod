-- 手持方块：击退棒（烈焰棒外观）（配件组件）
--  贴图：tool_knockback_stick.png，已按最近邻居放大到 128x128
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-knockback-stick", "tool_knockback_stick.png", 0.55, -0.54)
