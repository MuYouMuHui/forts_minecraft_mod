-- 飞行中的三叉戟（射弹绘制用）
-- 侧视整戟：戟尖朝右，与 proj_arrow.png 同一套朝向约定
-- （全局 ProjectileAngleOffset = 90 直接复用）。
-- canvas 取贴图宽度：138 px 对应 1.5 格，比例不变形。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-trident", "proj_trident.png", 1.50, -0.45, 138)
