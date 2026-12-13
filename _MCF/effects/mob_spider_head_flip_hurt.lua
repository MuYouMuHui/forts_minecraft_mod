-- effects/mob_spider_head_flip_hurt.lua -- 蜘蛛 · head（受伤泛红）：19 倍侧视部件，0.50 格高
-- 原镜像受击素材未泛红，沿用角色特效的颜色乘法。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-spider-head-flip-hurt", "monsters/spider_head_flip_hurt.png", 0.5000, -0.47, 152, { 255, 78, 78, 255 })
