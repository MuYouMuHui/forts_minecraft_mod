-- config/blocks.lua —— 下界方块声明（纯数据：只描述让框架注册什么，不碰存储 / 渲染 / 同步）
-- sprite 必须和 db/sprites.lua 里的精灵名逐字一致；name 是跨端、跨模组的唯一身份。
-- 这里不写 id：框架 AutoRegister 按名字幂等分配，重复加载不会换号。
--
-- ★ 硬度 / 爆炸抗性全部对齐《我的世界》原版（Java 版 1.16+）：
--   数值取自 Minecraft Wiki 的 Hardness / Blast resistance 两张表，
--   每个方块后面的注释就是原版读数，改动时请连着注释一起改。
--
-- ★★ tool / tier 必须显式写，不能靠框架推导：
--   框架只在 spec.tool 缺失时按 category 推导，"block" 这个默认 category 推导不出
--   工具（tool = nil）。tool = nil 时 Blocks.SpeedMultiplier 一个分支都不进、直接返回 1，
--   于是"拿镐挖"和"空手挖"倍率完全相同 —— 下界岩 0.4 硬度用钻石镐也是徒手速度。
--   这里每个方块都写明原版要求的工具与等级：
--     tool = "pickaxe" / "shovel" / nil（nil = 原版任何工具都一样，如萤石 / 下界苗）
--     tier = 0（空手也能采，只影响速度）/ 1（木镐起）/ 5（钻石镐起）
--   原版口径：下界岩、矿石、菌岩、砖、玄武岩、黑石 → 镐；灵魂沙/土、菌柄、疣块、
--   菌光体 → 锹；萤石、下界苗 → 不限工具（tier = 0，速度不吃 TierSpeed 加成）。
MCF_NETHER_BLOCKS = {
-- 下界岩：下界的填充主体。原版 0.4 / 0.4，木镐起（徒手也能挖，但慢）
    { name = "netherrack", sprite = "MCFN_BLOCK_NETHERRACK", hardness = 0.4,
      resistance = 0.4, material = "stone", tool = "pickaxe", tier = 1,
      drop = "netherrack" },
-- 灵魂沙 / 灵魂土：软方块，走泥土音效组。原版 0.5 / 0.5，锹最快、徒手也能挖
    { name = "soul_sand", sprite = "MCFN_BLOCK_SOUL_SAND", hardness = 0.5,
      resistance = 0.5, material = "dirt", tool = "shovel", tier = 0,
      drop = "soul_sand" },
    { name = "soul_soil", sprite = "MCFN_BLOCK_SOUL_SOIL", hardness = 0.5,
      resistance = 0.5, material = "dirt", tool = "shovel", tier = 0,
      drop = "soul_soil" },
-- 萤石：发光方块。原版 0.3 / 0.3。原版"任意工具"都能采（镐最快，但不是必需），
-- 所以 tool 留空：不吃 TierSpeed 加成，任何工具/徒手同速 —— 与原文一致
    { name = "glowstone", sprite = "MCFN_BLOCK_GLOWSTONE", hardness = 0.3,
      resistance = 0.3, material = "stone", tier = 0, drop = "glowstone" },
-- 岩浆块：原版 0.5 / 0.5，镐
    { name = "magma_block", sprite = "MCFN_BLOCK_MAGMA_BLOCK", hardness = 0.5,
      resistance = 0.5, material = "stone", tool = "pickaxe", tier = 1,
      drop = "magma_block" },
-- 下界砖：建材。原版 2.0 / 6.0，镐
    { name = "nether_bricks", sprite = "MCFN_BLOCK_NETHER_BRICKS", hardness = 2.0,
      resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "nether_bricks" },
-- 下界石英矿 / 下界金矿：原版都是 3.0 / 3.0，镐。
-- ★ 原版这两种矿"不要求任何镐等级"（木镐即可，徒手也能挖但不掉），
--   所以 tier = 1（吃到木镐的 x2）。
-- ★ 掉落下沉到产物：石英矿掉 1 个下界石英（items 里的 quartz），
--   金矿掉 3~8 个金粒（原版 2~6，用户要求 3~8）；区间掉落由
--   Blocks.RollDropCount 在共同路径上取共享随机池，各端结果一致。
    { name = "nether_quartz_ore", sprite = "MCFN_BLOCK_NETHER_QUARTZ_ORE", hardness = 3.0,
      resistance = 3.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "quartz" },
    { name = "nether_gold_ore", sprite = "MCFN_BLOCK_NETHER_GOLD_ORE", hardness = 3.0,
      resistance = 3.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = { item = "gold_nugget", count = { 3, 8 } } },
-- 玄武岩 / 黑石：原版玄武岩 1.25 / 4.2，黑石 1.5 / 6.0，都是镐
    { name = "basalt", sprite = "MCFN_BLOCK_BASALT", hardness = 1.25,
      resistance = 4.2, material = "stone", tool = "pickaxe", tier = 1,
      drop = "basalt" },
    { name = "blackstone", sprite = "MCFN_BLOCK_BLACKSTONE", hardness = 1.5,
      resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "blackstone" },
-- 菌岩：下界的"草皮"。原版 0.4 / 0.4，镐
    { name = "crimson_nylium", sprite = "MCFN_BLOCK_CRIMSON_NYLIUM", hardness = 0.4,
      resistance = 0.4, material = "dirt", tool = "pickaxe", tier = 1,
      drop = "crimson_nylium" },
    { name = "warped_nylium", sprite = "MCFN_BLOCK_WARPED_NYLIUM", hardness = 0.4,
      resistance = 0.4, material = "dirt", tool = "pickaxe", tier = 1,
      drop = "warped_nylium" },
-- 菌柄 / 菌核木板：原版都是 2.0 / 3.0。菌柄原版是斧最快（木制），
-- 这里按"木质"归到斧，徒手也能采（tier = 0）
    { name = "crimson_stem", sprite = "MCFN_BLOCK_CRIMSON_STEM", hardness = 2.0,
      resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "crimson_stem" },
    { name = "crimson_planks", sprite = "MCFN_BLOCK_CRIMSON_PLANKS", hardness = 2.0,
      resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "crimson_planks" },
-- 下界疣块 / 菌光体：原版都是 1.0 / 1.0，锄最快但徒手也能采 ——
-- 框架没有"锄"这个挖掘类别（锄是武器），所以按不限工具处理（tool 留空、tier = 0）
    { name = "nether_wart_block", sprite = "MCFN_BLOCK_NETHER_WART_BLOCK", hardness = 1.0,
      resistance = 1.0, material = "dirt", tier = 0, drop = "nether_wart_block" },
    { name = "shroomlight", sprite = "MCFN_BLOCK_SHROOMLIGHT", hardness = 1.0,
      resistance = 1.0, material = "dirt", tier = 0, drop = "shroomlight" },
-- 远古残骸：原版 30.0 / 1200.0，钻石镐起（tier = 5）。
-- ★ 需求 2026-11-22：主世界不再生成下界合金链，_MCF/scripts/ore/registry.lua 的
--   debris 条目已删除 —— 本文件成为 ancient_debris 的唯一注册源（AutoRegister 同名幂等）。
--   数值保持与旧 ore/registry.lua 那份一致（30 / 1200 / 镐 / tier 5），改的时候两边对照。
--   category = "ore"：名字不带 _ore 后缀推不出矿类别，显式声明让连锁破坏
--   （Blocks.Chain 的 CategoryCaps）和 xray 矿类判定都把它当矿处理。
    { name = "ancient_debris", sprite = "MCFN_BLOCK_ANCIENT_DEBRIS", hardness = 30.0,
      resistance = 1200.0, material = "stone", tool = "pickaxe", tier = 5,
      category = "ore", drop = "ancient_debris" },
-- 哭泣的黑曜石：原版 50.0 / 1200.0，钻石镐起（tier = 5），掉落自身。
-- 主世界废弃传送门会用它做少量点缀，挖掉必须有物品可捡。
    { name = "crying_obsidian", sprite = "MCFN_BLOCK_CRYING_OBSIDIAN", hardness = 50.0,
      resistance = 1200.0, material = "stone", tool = "pickaxe", tier = 5,
      drop = "crying_obsidian" },
-- 下界苗：装饰植物，原版 0 / 0（一碰就掉，任何工具同速）。
-- 框架有 MinHardness = 0.05 的下限，写 0 会被夹到 0.05，所以这里直接写 0.05，
-- 让声明值和运行期取值一致。solid = false 时不挡人也不挡掉落物。
    { name = "nether_sprouts", sprite = "MCFN_BLOCK_NETHER_SPROUTS", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "nether_sprouts",
      support = { "netherrack", "crimson_nylium", "warped_nylium", "soul_soil" } },

-- ===========================================================================
--  群系补充方块（V0.8：下界五个群系各补齐标志性材料）
--  数值同样对齐原版，工具/等级见各自注释
-- ===========================================================================
-- 诡异森林：诡异菌柄 / 木板 / 疣块 / 菌岩侧沿用的根须
    { name = "warped_stem", sprite = "MCFN_BLOCK_WARPED_STEM", hardness = 2.0,
      resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "warped_stem" },
    { name = "warped_planks", sprite = "MCFN_BLOCK_WARPED_PLANKS", hardness = 2.0,
      resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "warped_planks" },
-- 诡异疣块：原版 1.0 / 1.0
    { name = "warped_wart_block", sprite = "MCFN_BLOCK_WARPED_WART_BLOCK", hardness = 1.0,
      resistance = 1.0, material = "dirt", tier = 0, drop = "warped_wart_block" },
-- 诡异菌索 / 绯红菌索 / 缠怨藤 / 垂泪藤：原版 0 / 0 的植物，一碰就掉
-- ★ 两种藤（weeping_vines / twisting_vines）已停止生成（用户需求：不要垂吊在天花板）。
--   定义保留只为兼容老存档里已经长出来的藤：还能正常挖掉 / 掉落，新图不会再出现。
    { name = "warped_roots", sprite = "MCFN_BLOCK_WARPED_ROOTS", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "warped_roots", support = { "warped_nylium", "soul_soil" } },
    { name = "crimson_roots", sprite = "MCFN_BLOCK_CRIMSON_ROOTS", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "crimson_roots", support = { "crimson_nylium", "soul_soil" } },
    { name = "twisting_vines", sprite = "MCFN_BLOCK_TWISTING_VINES", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "twisting_vines", hangs = true,
      support = { "netherrack", "nether_wart_block", "warped_wart_block",
        "shroomlight", "crimson_stem", "warped_stem",
        "stripped_crimson_stem", "stripped_warped_stem",
        "crimson_hyphae", "warped_hyphae",
        "stripped_crimson_hyphae", "stripped_warped_hyphae",
-- 藤可以一节挂一节：下面一节的白名单里必须有上面那节自己
        "weeping_vines", "twisting_vines" } },
    { name = "weeping_vines", sprite = "MCFN_BLOCK_WEEPING_VINES", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "weeping_vines", hangs = true,
      support = { "netherrack", "nether_wart_block", "warped_wart_block",
        "shroomlight", "crimson_stem", "warped_stem",
        "stripped_crimson_stem", "stripped_warped_stem",
        "crimson_hyphae", "warped_hyphae",
        "stripped_crimson_hyphae", "stripped_warped_hyphae",
        "weeping_vines", "twisting_vines" } },
-- 绯红 / 诡异菌：原版 0 / 0 的植物。只能站在两种菌岩或灵魂土上。
    { name = "crimson_fungus", sprite = "MCFN_BLOCK_CRIMSON_FUNGUS", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "crimson_fungus",
      support = { "crimson_nylium", "warped_nylium", "soul_soil" } },
    { name = "warped_fungus", sprite = "MCFN_BLOCK_WARPED_FUNGUS", hardness = 0.05,
      resistance = 0.0, material = "dirt", tier = 0, solid = false,
      drop = "warped_fungus",
      support = { "crimson_nylium", "warped_nylium", "soul_soil" } },
-- 玄武岩三角洲：磨制玄武岩 1.25 / 4.2，平滑玄武岩 1.25 / 4.2（都是镐）
    { name = "polished_basalt", sprite = "MCFN_BLOCK_POLISHED_BASALT", hardness = 1.25,
      resistance = 4.2, material = "stone", tool = "pickaxe", tier = 1,
      drop = "polished_basalt" },
    { name = "smooth_basalt", sprite = "MCFN_BLOCK_SMOOTH_BASALT", hardness = 1.25,
      resistance = 4.2, material = "stone", tool = "pickaxe", tier = 1,
      drop = "smooth_basalt" },
-- 灵魂沙峡谷：骨块是标志性结构材料。原版 2.0 / 2.0，镐
    { name = "bone_block", sprite = "MCFN_BLOCK_BONE_BLOCK", hardness = 2.0,
      resistance = 2.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "bone_block" },
-- 堡垒遗迹一带：镶金黑石 3.0 / 6.0（镐），裂纹 / 红色下界砖 2.0 / 6.0（镐）
    { name = "gilded_blackstone", sprite = "MCFN_BLOCK_GILDED_BLACKSTONE", hardness = 3.0,
      resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "gilded_blackstone" },
    { name = "cracked_nether_bricks", sprite = "MCFN_BLOCK_CRACKED_NETHER_BRICKS",
      hardness = 2.0, resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "cracked_nether_bricks" },
    { name = "red_nether_bricks", sprite = "MCFN_BLOCK_RED_NETHER_BRICKS", hardness = 2.0,
      resistance = 6.0, material = "stone", tool = "pickaxe", tier = 1,
      drop = "red_nether_bricks" },
-- 下界传送门：由蓝图生成，不参与放置 / 掉落 / 挖掘；爆炸免疫、液体不可冲掉。
-- anim 帧数对应桌面 nether_portal.png 的 16x512（32 帧），渲染层按帧号换贴图。
    { name = "nether_portal", sprite = "MCFN_BLOCK_NETHER_PORTAL",
      hardness = 360000.0, resistance = 3600000.0, explosionProof = true,
      material = "stone", category = "portal", tool = "pickaxe", tier = 99,
      solid = false, drop = false, anim = { frames = 32, frametime = 1 } },
-- ===========================================================================
--  绯红 / 诡异木材补全（V0.10）：去皮菌柄 / 菌丝 / 去皮菌丝
--  ★ 必须追加在传送门之后：方块 id 按本表顺序分配，插在中间会让旧存档里的
--    传送门 id 指到别的方块上（存档里的地形是按 id 存的）。
--  菌丝与原版一致“六面都是树皮”，复用菌柄侧面贴图；去皮菌丝复用去皮侧面。
-- ===========================================================================
    { name = "stripped_crimson_stem", sprite = "MCFN_BLOCK_STRIPPED_CRIMSON_STEM",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "stripped_crimson_stem" },
    { name = "stripped_warped_stem", sprite = "MCFN_BLOCK_STRIPPED_WARPED_STEM",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "stripped_warped_stem" },
    { name = "crimson_hyphae", sprite = "MCFN_BLOCK_CRIMSON_HYPHAE",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "crimson_hyphae" },
    { name = "warped_hyphae", sprite = "MCFN_BLOCK_WARPED_HYPHAE",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "warped_hyphae" },
    { name = "stripped_crimson_hyphae", sprite = "MCFN_BLOCK_STRIPPED_CRIMSON_HYPHAE",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "stripped_crimson_hyphae" },
    { name = "stripped_warped_hyphae", sprite = "MCFN_BLOCK_STRIPPED_WARPED_HYPHAE",
      hardness = 2.0, resistance = 3.0, material = "dirt", tool = "axe", tier = 0,
      drop = "stripped_warped_hyphae" },
}
return MCF_NETHER_BLOCKS