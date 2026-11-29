-- biome/oak.lua —— 橡木群系（默认群系，也是其它群系的参照）
MCFBiomes = MCFBiomes or {}
MCFBiomes.Oak = {
    id = "oak",
    name = "Oak",
    weight = 1,
-- 沿 X 轴一个群系块有多宽（列）；真正的段宽由 config.lua 的
-- bandWidthMin / bandWidthMax 统一决定，这里只是"这个群系自己觉得多宽合适"
    regionMin = 10,
    regionMax = 26,
-- 草皮：带 grass = true，框架靠这个标记认"草方块"
-- 贴图用框架注册的 "MCF_BLOCK_GRASS"（精灵名跨模组全局可见）
    grass = {
        name = "biomes_oak_grass",
        sprite = "MCF_BLOCK_GRASS",
        hardness = 0.6,
        material = "dirt",
        grass = true,
    },
-- 树苗：可以挖掉、会随机重新长出来
    sapling = {
        name = "biomes_oak_sapling",
        sprite = "MCF_BIOME_OAK_SAPLING",
-- 原版树苗硬度 0（即碎）；0.05 是模组的硬度下限
        hardness = 0.05,
        material = "dirt",
        sapling = true,
    },
-- 原木 / 树叶
    log = {
        name = "biomes_oak_log",
        sprite = "MCF_BIOME_OAK_LOG",
        hardness = 2.0,
        material = "stone",
    },
    leaves = {
        name = "biomes_oak_leaves",
        sprite = "MCF_BIOME_OAK_LEAVES",
        hardness = 0.2,
        material = "dirt",
-- 树叶用斧头砍更快（不写就是 nil = 拿什么工具都不加速）
        tool = "axe",
    },
-- 树苗最多同时这么多棵（防止木头被挖光后没有新树）
    saplingMax = 48,
-- 下面两个是旧参数，现在由 script.lua 顶部的探测常量控制（每 2 秒随机探 6 格），
-- 保留字段只是为了以后给别的群系单独调参时不改接口。
    saplingChance = 0.35,
-- 每隔多少秒尝试补种一批
    saplingRespawnSeconds = 20,
-- 树苗长成树要等多久（秒）
    growMin = 25,
    growMax = 70,
}
