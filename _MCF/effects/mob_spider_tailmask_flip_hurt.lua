-- effects/mob_spider_tailmask_flip_hurt.lua -- 蜘蛛 · 尾遮罩（镜像受伤泛红）：19 倍侧视部件，0.50 格高
-- 原镜像受击素材未泛红，沿用角色特效的颜色乘法。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-spider-tailmask-flip-hurt", "monsters/spider_tail_flip_hurt.png", 0.5000, -0.32, 152, { 255, 78, 78, 255 })
