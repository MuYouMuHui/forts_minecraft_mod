-- effects/tool_mcf_sword.lua -- 怪物手持金剑（由 build_weapon_sprites.py 生成）
--  源贴图 tool_tool_golden_sword.png 是斜放的物品图标，这里预先转正并裁紧，
--  皮肤里按 length = 贴图高 / 原图高 × 玩家手持长度 还原真实大小。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-tool-sword", "monsters/weapon_sword.png", 1.0500, -0.66, 180)
