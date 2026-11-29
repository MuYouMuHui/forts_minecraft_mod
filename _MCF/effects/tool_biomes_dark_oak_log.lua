-- 手持方块：biomes_dark_oak_log（配件组件）
--  贴图：ui/block/icon/biomes_dark_oak_log.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-biomes-dark-oak-log", "tool_biomes_dark_oak_log.png", 0.55, -0.54)
