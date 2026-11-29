-- 手持方块：cobblestone（配件组件）
--  贴图：ui/block/icon/cobblestone.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-cobblestone", "tool_cobblestone.png", 0.55, -0.54)
