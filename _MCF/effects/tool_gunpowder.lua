-- 手持物品：火药（配件组件）
--  贴图：tool_gunpowder.png，16x16 原图最近邻居 8 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-gunpowder", "tool_gunpowder.png", 0.55, -0.54)
