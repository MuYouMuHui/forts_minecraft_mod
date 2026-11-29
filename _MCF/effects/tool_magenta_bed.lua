-- 手持床：magenta_bed（配件组件，gen_bed_textures.py 生成）
--  贴图：ui/item/magenta_bed.png（等距整床图标，128x128），直接当手持图用（不镜像）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-magenta-bed", "tool_magenta_bed.png", 0.55, -0.54)
