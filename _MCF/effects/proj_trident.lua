-- 飞行中的三叉戟（射弹绘制用）
-- 贴图与物品图标同一张（32x32 原图），canvas=32 让整张图对应 0.95 格，
-- 与箭（0.85 格 / canvas 64）同口径换算，不拉伸。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-trident", "trident.png", 0.95, -0.45, 32)
