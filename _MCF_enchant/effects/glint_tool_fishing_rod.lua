-- 世界模型附魔叠层：tool_fishing_rod
-- 手持判定里钓鱼竿一直映射到 "fishing_rod"，但这里缺一份特效文件：
-- 附魔鱼竿挥动时 spawn 全部失败，玩家实体上永远不叠遮罩。
-- 贴图与握持长度按工具的通用口径（同镐 / 锄 0.75 格）。
dofile(path .. "/effects/part_common.lua")
MCF_GlintEffect("mcf-glint-tool-fishing-rod", "TOOL_FISHING_ROD", 0.75, -0.54, 128, 0.1667)
