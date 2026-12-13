-- 飞行中的三叉戟（射弹绘制用）
-- ★ 2026-12-13 需求：贴图直接用用户给的 trident.png（竖版 7x31 像素画）。
-- 这里用的是它顺时针转 90° 的横版：戟尖朝右，与 proj_arrow.png 同一套朝向约定
-- （全局 ProjectileAngleOffset = 90 直接复用，不需要给 trident 单独加偏移）。
-- 生成脚本：AI_WORK/_MCF/tools/build_trident_from_user_png.py（4 倍放大 -> 124x28）。
-- canvas 取贴图宽度：124 px 对应 1.5 格，比例不变形
-- （part_common 按 canvas 换算 InitialSize，非方形贴图给错 canvas 会拉长）。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-trident", "proj_trident.png", 1.50, -0.45, 124)
