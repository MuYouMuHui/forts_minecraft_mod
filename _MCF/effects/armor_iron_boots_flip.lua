-- 护具遮罩（左向，翻转用）：铁 - 靴子
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-armor-iron-boots-flip", "armor_iron_boots_flip.png", 0.5, -0.4, 283)
