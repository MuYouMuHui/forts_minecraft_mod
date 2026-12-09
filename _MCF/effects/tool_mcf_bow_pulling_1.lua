-- effects/tool_mcf_bow_pulling_1.lua -- 怪物手持弓（拉弓 2/3）（由 build_weapon_sprites.py 生成）
--  源贴图 tool_tool_bow_pulling_1.png 是斜放的物品图标，这里预先转正并裁紧，
--  皮肤里按 length = 贴图高 / 原图高 × 玩家手持长度 还原真实大小。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-mob-tool-bow_pulling_1", "monsters/weapon_bow_pulling_1.png", 0.9500, -0.66, 158)
