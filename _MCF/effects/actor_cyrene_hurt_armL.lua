-- effects/actor_cyrene_hurt_armL.lua -- Cyrene 手臂(后侧)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-cyrene-hurt-arm-L", "cyrene_arm.png", 0.5, -0.1, nil, { 225, 120, 120, 255 })
