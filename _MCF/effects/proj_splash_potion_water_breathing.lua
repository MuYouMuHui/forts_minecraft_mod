-- 喷溅药水：瓶内液体按色表 COLOURS.water_breathing 上色，玻璃与软木塞保持模板原样
-- 贴图 proj_splash_potion_water_breathing.png；长度 0.9 格，与 proj_splash_potion.png 同口径
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-splash-potion-water_breathing", "proj_splash_potion_water_breathing.png", 0.9, -0.45)
