-- 手持方块：jungle_planks（配件组件）
--  贴图：ui/block/icon/jungle_planks.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-jungle-planks", "tool_jungle_planks.png", 0.55, -0.54)
