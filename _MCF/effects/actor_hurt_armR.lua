-- effects/actor_hurt_armR.lua -- 手臂（前侧）受伤泛红
-- 与 actor_*.lua 同贴图同 z，只把 Colour1/Colour2 换成泛红，供受击闪红临时替换
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-hurt-arm-R", "steve_arm.png", 0.5, -0.62, nil, { 225, 120, 120, 255 })
