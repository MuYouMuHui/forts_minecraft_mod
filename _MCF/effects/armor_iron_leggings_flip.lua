-- 护具遮罩（左向，翻转用）：铁 - 护腿
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-armor-iron-leggings-flip", "armor_iron_leggings_flip.png", 0.5, -0.38, 283)
