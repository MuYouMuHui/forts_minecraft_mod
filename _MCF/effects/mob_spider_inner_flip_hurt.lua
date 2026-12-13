-- 复用 2×12 灰阶直条，按蜘蛛的远近层和受击状态着色。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-spider-inner-flip-hurt", "monsters/skeleton_leg_flip.png", 0.6250, -0.50, 228, { 102, 23, 20, 255 })
