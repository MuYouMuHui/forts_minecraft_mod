-- effects/tool_trident.lua -- 手持三叉戟（正手）
-- ★ 2026-12-13 需求：手持贴图直接取用户给的 trident.png（竖版 7x31），
-- 4 倍放大成 124x28 的竖版，戟尖朝上（= 贴图顶端）。
-- 生成脚本：AI_WORK/_MCF/tools/build_trident_from_user_png.py。
-- canvas 取贴图高度（124）：drawn = texH * length / canvas = 1.35 格。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-trident", "tool_trident.png", 1.3500, -0.54, 124)
