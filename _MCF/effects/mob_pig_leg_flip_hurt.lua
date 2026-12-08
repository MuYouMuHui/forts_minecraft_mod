-- effects/mob_pig_leg_flip_hurt.lua -- pig leg flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-pig-leg-flip-hurt", "animals/pig_leg_flip_hurt.png", 0.3125, -0.3, 95)
