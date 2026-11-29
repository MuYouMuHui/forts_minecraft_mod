--  biome/biomes.lua —— 除橡木之外的六个群系（纯数据）
MCFBiomes = MCFBiomes or {}
MCFBiomes.ExtraBiomes = MCFBiomes.ExtraBiomes or {}
local EXTRA = MCFBiomes.ExtraBiomes
local function Make(id, name, upper, cfg)
    local sprite = "MCF_BIOME_" .. upper
    local prefix = "biomes_" .. id
    local spec = {
        id = id,
        name = name,
        weight = cfg.weight or 1,
        regionMin = cfg.regionMin or 10,
        regionMax = cfg.regionMax or 24,
        grass = {
            name = prefix .. "_grass",
            sprite = sprite .. "_GRASS",
            hardness = cfg.grassHardness or 0.6,
            material = "dirt",
            grass = true,
        },
        sapling = {
            name = prefix .. "_sapling",
            sprite = sprite .. "_SAPLING",
-- 原版树苗硬度 0（即碎）；0.05 是模组的硬度下限
            hardness = 0.05,
            material = "dirt",
            sapling = true,
        },
        log = {
            name = prefix .. "_log",
            sprite = sprite .. "_LOG",
            hardness = cfg.logHardness or 2.0,
            material = "stone",
        },
        leaves = {
            name = prefix .. "_leaves",
            sprite = sprite .. "_LEAVES",
            hardness = 0.2,
            material = "dirt",
-- 树叶用斧头砍更快（不写就是 nil = 拿什么工具都不加速）
            tool = "axe",
        },
        saplingMax = cfg.saplingMax or 48,
        saplingChance = cfg.saplingChance or 0.32,
        saplingRespawnSeconds = 20,
        growMin = cfg.growMin or 25,
        growMax = cfg.growMax or 70,
    }
    EXTRA[#EXTRA + 1] = spec
    return spec
end
-- 金合欢：树干斜着长，树冠是偏到一侧的平顶伞（蓝图见 blueprints.lua）
Make("acacia", "Acacia", "ACACIA", {
    weight = 1, regionMin = 10, regionMax = 22,
    saplingMax = 40, saplingChance = 0.26,
})
-- 白桦：细高笔直，树冠窄而高
Make("birch", "Birch", "BIRCH", {
    weight = 1, regionMin = 10, regionMax = 26,
    saplingMax = 48, saplingChance = 0.32,
})
-- 樱花：矮胖圆冠，冠幅最大，粉色花叶
Make("cherry", "Cherry", "CHERRY", {
    weight = 1, regionMin = 8, regionMax = 20,
    saplingMax = 44, saplingChance = 0.34,
})
-- 深色橡木：树干两格粗、矮，冠层压得低，叶团最厚
Make("dark_oak", "Dark Oak", "DARK_OAK", {
    weight = 1, regionMin = 9, regionMax = 20,
    saplingMax = 40, saplingChance = 0.28,
})
-- 丛林：最高最粗，冠大，蓝图里还有垂下来的叶须
Make("jungle", "Jungle", "JUNGLE", {
    weight = 1, regionMin = 9, regionMax = 22,
    saplingMax = 52, saplingChance = 0.38,
})
-- 云杉：底宽顶尖的锥形
Make("spruce", "Spruce", "SPRUCE", {
    weight = 1, regionMin = 10, regionMax = 24,
    saplingMax = 44, saplingChance = 0.3,
})
