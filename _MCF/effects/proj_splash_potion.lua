-- 飞行中的喷溅药水（射弹绘制用）
-- 贴图 proj_splash_potion.png：喷溅药水瓶的裁切版，硬边像素
-- 长度口径与 proj_ender_pearl 对齐：0.9 格
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-splash-potion", "proj_splash_potion.png", 0.9, -0.45)
