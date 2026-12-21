-- 画质档位配置（scripts/graphics.lua 与 msf/bridge.lua 读取）
Grid = Grid or {}
Grid.QualityConfig = {
    Enabled = true,                 -- 总开关：false 时不应用画质档位
    DefaultPreset = 3,              -- 默认档位：1 低 / 2 中 / 3 高 / 4 最高（默认高）
    BarIntervalMin = 1,             -- 血条 / 名称更新间隔下限（物理帧）
    BarIntervalMax = 25,            -- 血条 / 名称更新间隔上限（物理帧）
-- 四个档位的具体开关与血条物理帧跟踪间隔
    Presets = {
        [1] = { key = "Low", caveBg = false, nightMask = false, lod = false, barInterval = 15 },
        [2] = { key = "Medium", caveBg = true, nightMask = false, lod = false, barInterval = 12 },
        [3] = { key = "High", caveBg = true, nightMask = true, lod = false, barInterval = 10 },
        [4] = { key = "Ultra", caveBg = true, nightMask = false, lod = false, barInterval = 5 },
    },
}