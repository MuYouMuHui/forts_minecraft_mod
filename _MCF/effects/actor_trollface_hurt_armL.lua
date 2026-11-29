-- effects/actor_trollface_hurt_armL.lua -- trollface 手臂(后侧)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-trollface-hurt-arm-L", "trollface_arm.png", 0.5, -0.1, nil, { 225, 120, 120, 255 })
