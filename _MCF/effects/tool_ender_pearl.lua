-- 手持末影珍珠：ender_pearl（配件组件）
--  贴图：ui/item/ender_pearl.png 源 16x16，最近邻居 8 倍放大到 128x128（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-ender-pearl", "tool_ender_pearl.png", 0.45, -0.54)
