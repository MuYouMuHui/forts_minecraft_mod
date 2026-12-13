-- 复用 2×12 灰阶直条，按蜘蛛的远近层和受击状态着色。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-spider-outer-hurt", "monsters/skeleton_leg.png", 0.7500, -0.54, 228, { 255, 29, 24, 255 })
