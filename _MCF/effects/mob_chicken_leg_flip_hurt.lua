-- effects/mob_chicken_leg_flip_hurt.lua -- chicken leg flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-chicken-leg-flip-hurt", "animals/chicken_leg_flip_hurt.png", 0.3125, -0.3, 95)
