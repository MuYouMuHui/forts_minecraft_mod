-- 手持物品：shears 镜像版（人物面朝左时由 03_animation 切换到这里）
-- 贴图：tool_shears_flip.png，最近邻居 2 倍放大到 128x128。
-- 精灵名必须与 tool_shears.lua 不同（mcf-actor-tool-flip-shears，与其它
-- *_flip 文件同一套命名）：之前两个文件共用 "mcf-actor-tool-shears"，
-- 全局精灵池里互相覆盖，导致面朝左时永远显示原图、翻不了面。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-flip-shears", "tool_shears_flip.png", 0.55, -0.54)
