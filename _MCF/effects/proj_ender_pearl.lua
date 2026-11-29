-- 飞行中的末影珍珠（射弹绘制用）
-- 两倍大（0.4 -> 0.8 格；三倍 1.2 嫌大，退回两倍）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-ender-pearl", "proj_ender_pearl.png", 0.8, -0.45)
