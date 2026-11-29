-- 腿(后侧):由 actor_leg.lua 拆分,z 取 LayerZ.legL(与 characters.lua 同步)
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-leg-L", "steve_leg.png", 0.5, -0.3)
