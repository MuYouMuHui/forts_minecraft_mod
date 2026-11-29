-- effects/actor_cyrene_hurt_head_flip.lua -- Cyrene 头(面朝左,水平镜像)受伤泛红(同贴图+泛色)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common_skins.lua"))
MCF_Effect("mcf-actor-cyrene-hurt-head-flip", "cyrene_head_flip.png", 0.5, -0.26, nil, { 225, 120, 120, 255 })
