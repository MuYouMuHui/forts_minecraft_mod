-- effects/actor_ari_hurt_armL.lua -- Ari 手臂(后侧)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-ari-hurt-arm-L", "ari_arm.png", 0.5, -0.1, nil, { 225, 120, 120, 255 })
