-- effects/fx_potion_break_instant_health.lua -- 瞬间治疗药水：落点爆开
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/potion_common.lua"))
MCF_PotionFx("break", "instant_health")
