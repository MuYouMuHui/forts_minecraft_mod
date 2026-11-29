-- 飞行中的火焰弹（射弹绘制用）
-- 两倍大（0.45 -> 0.9 格；三倍 1.35 嫌大，退回两倍）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-fire-charge", "proj_fire_charge.png", 0.9, -0.45)
