-- effects/actor_zuri_hurt_armL.lua -- Zuri 手臂(后侧)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-zuri-hurt-arm-L", "zuri_arm.png", 0.5, -0.1, nil, { 225, 120, 120, 255 })
