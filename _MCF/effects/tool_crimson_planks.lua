-- 手持方块：crimson_planks（维度物品）
-- 贴图 effects/media/tool_crimson_planks.png：128×128 等距立方体，由方块平铺图生成
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-crimson-planks", "tool_crimson_planks.png", 0.55, -0.54)
