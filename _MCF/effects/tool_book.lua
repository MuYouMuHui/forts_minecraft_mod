-- 手持物品：book（配件组件）
--  贴图：ui/item/book.png（128x128，不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-book", "tool_book.png", 0.48, -0.54)
