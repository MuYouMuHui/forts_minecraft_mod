-- effects/mob_cow_leg_flip_hurt.lua -- cow leg flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-cow-leg-flip-hurt", "animals/cow_leg_flip_hurt.png", 0.65625, -0.3, 200)
