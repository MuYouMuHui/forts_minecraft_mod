-- modules/blocks/scripts/batchconfig.lua —— 重复纹理合批数值配置
MCFBlocks = MCFBlocks or {}
local Batch = {
    Enabled = true,          -- 合批总开关
    Solid = true,            -- 实心方块重复纹理合批
    Cave = true,             -- 矿洞背景平铺合批
    CacheMax = 4096,         -- 隐藏备用控件 / 特效池上限
    SolidShapes = { "1x1", "2x1", "1x2", "2x2", "4x1", "4x2", "1x4", "2x4", "4x4", "8x1", "8x2", "1x8", "2x8", "4x8", "8x4", "8x8" },
    CaveShapes = { "1x1", "2x1", "1x2", "2x2", "4x1", "4x2", "1x4", "2x4", "4x4", "8x1", "8x2", "1x8", "2x8", "4x8", "8x4", "8x8" },
    MaxShape = 8,            -- 单块合并边长上限（格，最大 8）
    Registered = false,      -- 批量精灵是否已由 db 阶段注册
}
MCFBlocks.BatchConfig = Batch
return Batch