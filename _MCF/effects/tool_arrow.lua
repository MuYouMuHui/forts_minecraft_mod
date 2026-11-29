-- 手持箭矢：arrow（配件组件）
--  由 AI_WORK/gen_hold_assets.py 生成（最近邻居 8 倍放大，画布 128x128）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-arrow", "tool_arrow.png", 0.55, -0.54)
