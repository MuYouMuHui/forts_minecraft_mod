-- 手持方块：warped_planks（下界维度物品）
-- 贴图 effects/media/tool_warped_planks.png：128×128 等距立方体，由方块图标生成
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-warped-planks", "tool_warped_planks.png", 0.55, -0.54)
