-- 手持方块：dirt（配件组件）
--  贴图：ui/block/icon/dirt.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-dirt", "tool_dirt.png", 0.55, -0.54)
