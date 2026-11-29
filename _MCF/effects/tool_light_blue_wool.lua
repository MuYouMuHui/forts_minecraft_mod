-- 手持方块：light_blue_wool（配件组件）
--  贴图：ui/block/icon/light_blue_wool.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-light-blue-wool", "tool_light_blue_wool.png", 0.55, -0.54)
