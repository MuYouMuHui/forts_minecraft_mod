-- 护具遮罩（左向，翻转用）：钻石 - 靴子
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-armor-diamond-boots-flip", "armor_diamond_boots_flip.png", 0.5, -0.4, 283)
