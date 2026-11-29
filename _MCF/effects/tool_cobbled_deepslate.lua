-- 手持方块：cobbled_deepslate（配件组件）
--  贴图：ui/block/icon/cobbled_deepslate.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-cobbled-deepslate", "tool_cobbled_deepslate.png", 0.55, -0.54)
