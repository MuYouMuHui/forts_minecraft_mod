-- effects/mob_sheep_leg_flip_hurt.lua -- sheep leg flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-sheep-leg-flip-hurt", "animals/sheep_leg_flip_hurt.png", 0.5625, -0.3, 171)
