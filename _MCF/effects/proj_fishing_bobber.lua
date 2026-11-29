-- 飞行中的鱼饵(射弹绘制用):原版 fishing_hook 8x8 放大
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-fishing-bobber", "proj_fishing_hook.png", 0.45, -0.45)
