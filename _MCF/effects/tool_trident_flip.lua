-- effects/tool_trident_flip.lua -- 手持三叉戟（反手 / 镜像）
-- ★ 2026-12-13：与 tool_trident.png 同源（用户给的 trident.png），水平镜像一份。
-- 生成脚本：AI_WORK/_MCF/tools/build_trident_from_user_png.py。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-trident-flip", "tool_trident_flip.png", 1.8000, -0.54, 124)
