-- 手持方块：dark_oak_planks（配件组件）
--  贴图：ui/block/icon/dark_oak_planks.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-dark-oak-planks", "tool_dark_oak_planks.png", 0.55, -0.54)
