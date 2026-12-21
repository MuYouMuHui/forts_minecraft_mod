-- 画质档位配置（scripts/graphics.lua 与 msf/bridge.lua 读取）
Grid = Grid or {}
Grid.QualityConfig = {
    Enabled = true,                 -- 总开关：false 时不应用画质档位
    DefaultPreset = 3,              -- 默认档位：1 低 / 2 中 / 3 高 / 4 最高（默认高）
    Auto = {                        -- 只调本机显示项，保留手动上限
        DefaultOn = false,          -- 自动画质初始开关
        LowFPS = 40, HighFPS = 55,  -- 连续低于或高于阈值才计时
        DownSeconds = 3, UpSeconds = 10, -- 每次只改变一档
        SmoothSeconds = 1,          -- 帧间隔指数平滑的时间常数
        MaxGap = 0.5,               -- 超过此间隔视为显示中断
    },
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