-- 手持方块：stripped_crimson_stem（下界维度物品）
-- 贴图 effects/media/tool_stripped_crimson_stem.png：128×128 等距立方体，由方块图标生成
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-stripped-crimson-stem", "tool_stripped_crimson_stem.png", 0.55, -0.54)
