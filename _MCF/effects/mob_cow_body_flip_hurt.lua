-- effects/mob_cow_body_flip_hurt.lua -- cow body flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-cow-body-flip-hurt", "animals/cow_body_flip_hurt.png", 0.625, -0.44, 190)
