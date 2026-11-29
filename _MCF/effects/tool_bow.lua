-- 手持弓（第 0 阶段 / 收弓）：bow（配件组件）
--  由 AI_WORK/gen_hold_assets.py 生成（最近邻居 8 倍放大，画布 128x128）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-bow", "tool_bow.png", 0.95, -0.54)
