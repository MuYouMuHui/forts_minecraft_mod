-- 飞行中的箭矢（射弹绘制用）
-- 贴图 proj_arrow.png 是 64x20 横向箭（箭头朝左），canvas=64 让 64px 宽对应
-- 0.85 格：箭世界长度 0.85 格、厚约 0.27 格，比例不变形（part_common 按
-- canvas px <-> length 格换算 InitialSize，非方形贴图必须给对 canvas）。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-arrow", "proj_arrow.png", 0.85, -0.45, 64)
