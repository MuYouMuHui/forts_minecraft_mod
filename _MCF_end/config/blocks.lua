-- 末地方块声明：进地表里的名字就是跨端唯一身份，贴图名全大写且带 MCFE_ 前缀
-- 框架已有的方块（obsidian / bedrock / stone / deepslate 等）不在这里重复注册
--
-- ★ 硬度 / 爆炸抗性全部对齐《我的世界》原版（Java 版）：
--   数值取自 Minecraft Wiki 的 Hardness / Blast resistance 两张表，
--   每个方块后面的注释就是原版读数，改动时请连着注释一起改。
--
-- ★★ tool / tier 必须显式写，不能靠框架推导：
--   框架只在 spec.tool 缺失时按 category 推导，"block" 这个默认 category 推导不出
--   工具（tool = nil）。tool = nil 时 Blocks.SpeedMultiplier 一个分支都不进、直接返回 1，
--   于是"拿镐挖末地石"和"空手挖"倍率完全相同。这里逐块写明原版工具：
--     tool = "pickaxe" / nil（nil = 原版任何工具都一样，如紫颂植株、末地烛）
--     tier = 0（空手也能采，只影响速度）/ 1（木镐起）/ 5（钻石镐起）
local BLOCKS = {
-- 末地石：整座主岛的主体。原版 3.0 / 9.0，镐（木镐起）
    { name = "end_stone", sprite = "MCFE_BLOCK_END_STONE", hardness = 3.0,
        resistance = 9.0, material = "stone", tool = "pickaxe", tier = 1,
        drop = "end_stone" },
-- 末地石砖：末地城的城墙 / 地面装饰。原版 3.0 / 9.0，镐
    { name = "end_stone_bricks", sprite = "MCFE_BLOCK_END_STONE_BRICKS", hardness = 3.0,
        resistance = 9.0, material = "stone", tool = "pickaxe", tier = 1,
        drop = "end_stone_bricks" },
-- 紫珀块：末地城的主建材。原版 1.5 / 6.0，镐
    { name = "purpur_block", sprite = "MCFE_BLOCK_PURPUR_BLOCK", hardness = 1.5,
        resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
        drop = "purpur_block" },
-- 紫珀柱：竖向装饰，取侧面贴图当方块面。原版 1.5 / 6.0，镐
    { name = "purpur_pillar", sprite = "MCFE_BLOCK_PURPUR_PILLAR", hardness = 1.5,
        resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
        drop = "purpur_pillar" },
-- 紫颂植株：可以踩过去，不挡人也不挡视线。原版 0.4 / 0.4，任意工具（锄最快）
    { name = "chorus_plant", sprite = "MCFE_BLOCK_CHORUS_PLANT", hardness = 0.4,
        resistance = 0.4, material = "dirt", tier = 0, solid = false,
        drop = "chorus_plant" },
-- 紫颂花：植株顶端的果，同样不实心。原版 0.4 / 0.4，任意工具
    { name = "chorus_flower", sprite = "MCFE_BLOCK_CHORUS_FLOWER", hardness = 0.4,
        resistance = 0.4, material = "dirt", tier = 0, solid = false,
        drop = "chorus_flower" },
-- 末地烛：细长光源，纯装饰。原版 0 / 0 且任意工具同速。
-- 框架有 MinHardness = 0.05 的下限，写 0 会被夹到 0.05，
-- 所以这里直接写 0.05，让声明值和运行期取值一致。
    { name = "end_rod", sprite = "MCFE_BLOCK_END_ROD", hardness = 0.05,
        resistance = 0.0, material = "stone", tier = 0, solid = false,
        drop = "end_rod" },
-- 哭泣的黑曜石：原版 50.0 / 1200.0，钻石镐起（tier = 5），掉落自身。
-- 主世界废弃传送门会用它做少量点缀，挖掉必须有物品可捡。
    { name = "crying_obsidian", sprite = "MCFE_BLOCK_CRYING_OBSIDIAN", hardness = 50.0,
        resistance = 1200.0, material = "stone", tool = "pickaxe", tier = 5,
        drop = "crying_obsidian" },
-- 刷怪笼 / 龙蛋 / 末地传送门框架（空 / 带眼）：改由核心 _MCF 始终注册，
-- 这样没启用末地拓展时主世界地牢与传送门也能正常显示，不在本表重复登记。
}
-- 暴露到全局：dofile 的返回值不可靠，脚本入口会退回到这个同名全局
MCF_END_BLOCKS = BLOCKS
return BLOCKS