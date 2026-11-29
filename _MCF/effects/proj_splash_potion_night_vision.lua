-- 喷溅药水：瓶内液体按色表 COLOURS.night_vision 上色，玻璃与软木塞保持模板原样
-- 贴图 proj_splash_potion_night_vision.png；长度 0.9 格，与 proj_splash_potion.png 同口径
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-ranged-proj-splash-potion-night_vision", "proj_splash_potion_night_vision.png", 0.9, -0.45)
