-- effects/mob_spider_bodymask_flip_hurt.lua -- 蜘蛛 · 身体遮罩（镜像受伤泛红）：19 倍侧视部件，0.38 格高
-- 原镜像受击素材未泛红，沿用角色特效的颜色乘法。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-spider-bodymask-flip-hurt", "monsters/spider_body_flip_hurt.png", 0.3750, -0.55, 114, { 255, 78, 78, 255 })
