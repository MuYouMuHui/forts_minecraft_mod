-- 手持方块：deepslate_diamond_ore（配件组件）
--  贴图：ui/block/icon/deepslate_diamond_ore.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-deepslate-diamond-ore", "tool_deepslate_diamond_ore.png", 0.55, -0.54)
