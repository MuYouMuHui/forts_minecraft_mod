-- 画质档位配置（scripts/graphics.lua 读取；数值可按需要调整）
Grid = Grid or {}
Grid.QualityConfig = {
    Enabled = true,                 -- 总开关：false 关闭画质按钮与自动调档
    DefaultPreset = 0,              -- 默认档位：0 自动 / 1 低 / 2 中 / 3 高 / 4 最高
    AutoIntervalFrames = 25,        -- 自动档检查间隔（物理帧，25Hz 下 1 秒）
    SampleWindow = 120,             -- OnUpdate / OnDraw 帧间隔滚动样本数
    MaxSampleMs = 1000,             -- 超过该毫秒数的样本视为暂停/切后台，丢弃
-- 自动档阈值：取 OnUpdate 与 OnDraw 平均帧间隔的均值（毫秒）
-- 默认范围：<=8.5ms 最高（约 118fps+）；<=17ms 高（约 59fps+）；
-- <=34ms 中（约 30fps+）；>34ms 低
    Thresholds = {
        UltraMaxMs = 8.5,
        HighMaxMs = 17.0,
        MediumMaxMs = 34.0,
    },
-- 四个档位的具体开关与血条物理帧跟踪间隔
    Presets = {
        [1] = { key = "Low", caveBg = false, nightMask = false, lod = false, barInterval = 15 },
        [2] = { key = "Medium", caveBg = true, nightMask = false, lod = false, barInterval = 12 },
        [3] = { key = "High", caveBg = true, nightMask = true, lod = false, barInterval = 10 },
        [4] = { key = "Ultra", caveBg = true, nightMask = false, lod = false, barInterval = 5 },
    },
-- 界面尺寸与兜底按钮位置（模组设置按钮右侧）
    UI = {
        ButtonWidth = 104,
        ButtonHeight = 28,
        ButtonGap = 8,
        FallbackToggleX = 328,
        FallbackToggleY = 10,
        FallbackToggleW = 104,
        CardWidth = 820,
        CardHeight = 360,
        TrackHeight = 18,
        KnobSize = 26,
    },
}