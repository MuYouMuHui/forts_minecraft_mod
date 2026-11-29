-- 手持物品：兑换箱（chest_iron，配件组件）
--  贴图：ui/block/icon/chest_iron.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-chest_iron", "tool_chest_iron.png", 0.55, -0.54)
