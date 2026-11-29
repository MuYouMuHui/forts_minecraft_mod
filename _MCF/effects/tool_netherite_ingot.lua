-- 手持物品：netherite_ingot（配件组件）
--  由 AI_WORK/gen_hold_assets.py 生成（最近邻居 8 倍放大，画布 128x128）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-netherite-ingot", "tool_netherite_ingot.png", 0.55, -0.54)
