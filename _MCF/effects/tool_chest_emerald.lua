-- 手持物品：兑换箱（chest_emerald，配件组件）
--  贴图：ui/block/icon/chest_emerald.png，最近邻居 2 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-chest_emerald", "tool_chest_emerald.png", 0.55, -0.54)
