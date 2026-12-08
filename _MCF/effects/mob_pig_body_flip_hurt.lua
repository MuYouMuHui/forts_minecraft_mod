-- effects/mob_pig_body_flip_hurt.lua -- pig body flip：受伤泛红版（同贴图 + 泛色，受击 0.25 秒内替换）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-pig-body-flip-hurt", "animals/pig_body_flip_hurt.png", 0.5, -0.44, 152)
