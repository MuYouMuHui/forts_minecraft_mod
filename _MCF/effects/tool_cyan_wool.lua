-- 手持方块：cyan_wool（配件组件）
--  贴图：ui/block/icon/cyan_wool.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-cyan-wool", "tool_cyan_wool.png", 0.55, -0.54)
