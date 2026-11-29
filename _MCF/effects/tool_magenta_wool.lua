-- 手持方块：magenta_wool（配件组件）
--  贴图：ui/block/icon/magenta_wool.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-magenta-wool", "tool_magenta_wool.png", 0.55, -0.54)
