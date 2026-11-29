-- 手持方块：biomes_acacia_sapling（配件组件）
--  贴图：ui/block/icon/biomes_acacia_sapling.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-biomes-acacia-sapling", "tool_biomes_acacia_sapling.png", 0.55, -0.54)
