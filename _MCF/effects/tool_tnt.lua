-- 手持 TNT：tnt（配件组件）
-- 贴图：tool_tnt.png —— 等距立方体（side = ui/block/tnt.png，top = ui/block/tnt_top.png），
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-tnt", "tool_tnt.png", 0.55, -0.54)
