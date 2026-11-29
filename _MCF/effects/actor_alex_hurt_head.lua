-- effects/actor_alex_hurt_head.lua -- Alex 头(面朝右)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-alex-hurt-head", "alex_head.png", 0.5, -0.26, nil, { 225, 120, 120, 255 })
