-- 手持弓（第 3 阶段）：bow_pulling_2（配件组件）
--  由 AI_WORK/gen_hold_assets.py 生成（最近邻居 8 倍放大，画布 128x128）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-flip-bow-pulling-2", "tool_bow_pulling_2_flip.png", 0.95, -0.54)
