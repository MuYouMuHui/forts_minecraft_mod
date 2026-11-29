-- 手持火焰弹：fire_charge（配件组件）
--  贴图：ui/item/fire_charge.png 源 16x16，最近邻居 8 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-fire-charge", "tool_fire_charge.png", 0.45, -0.54)
