-- 手持打火石：flint_and_steel（配件组件）
--  贴图：ui/item/flint_and_steel.png 源 16x16，最近邻居 8 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-flint-and-steel", "tool_flint_and_steel.png", 0.45, -0.54)
