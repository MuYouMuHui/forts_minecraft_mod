-- 手持方块：coal_block（配件组件）
--  贴图：ui/block/icon/coal_block.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-coal-block", "tool_coal_block.png", 0.55, -0.54)
