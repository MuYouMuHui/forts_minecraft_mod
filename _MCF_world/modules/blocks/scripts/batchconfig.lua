-- modules/blocks/scripts/batchconfig.lua —— 重复纹理合批数值配置
MCFBlocks = MCFBlocks or {}
local Batch = {
    Enabled = true,          -- 合批总开关
    Solid = true,            -- 实心方块重复纹理合批
    Cave = true,             -- 矿洞背景平铺合批
    CacheMax = 4096,         -- 隐藏备用控件 / 特效池上限
    SolidShapes = { ["2x2"] = true, ["3x3"] = true, ["4x4"] = true }, -- 同纹理方形合并尺寸（直接复用原贴图拉伸）
    CaveShapes = { ["2x2"] = true, ["3x3"] = true, ["4x4"] = true }, -- 矿洞背景方形平铺尺寸
    MaxShape = 4,            -- 单块合并边长上限（格）
    Registered = true,       -- 不再依赖生成的图集精灵，原贴图可直接合批
}
MCFBlocks.BatchConfig = Batch
return Batch