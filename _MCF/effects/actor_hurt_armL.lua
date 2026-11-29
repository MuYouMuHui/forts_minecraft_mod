-- effects/actor_hurt_armL.lua -- 手臂（后侧）受伤泛红
-- 与 actor_*.lua 同贴图同 z，只把 Colour1/Colour2 换成泛红，供受击闪红临时替换
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-hurt-arm-L", "steve_arm.png", 0.5, -0.1, nil, { 225, 120, 120, 255 })
