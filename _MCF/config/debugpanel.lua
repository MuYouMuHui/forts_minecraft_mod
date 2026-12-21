-- 调试面板数值配置（面板版式、采样窗口、阈值与颜色）
Grid = Grid or {}
local C = {
    Enabled = true,
    OpenOnLoad = false, -- 每次进局开启读数，局内仍能用 Ctrl+F 关闭
    ShowStageCosts = true, -- 分段耗时、排队及画质信息
    RefreshHz = 4,
    WindowUpdate = 100,
    WindowOnUpdate = 500,
    WindowOnDraw = 500,
    MaxSampleGap = 2.0,
    TelemetryTimeout = 1.5,
    MaxLines = 46,
    LineHeight = 13,
    X = 8,
    Y = 8,
    Style = "Readout",
    ControlName = "mcf_grid_hud",
    FrameScreen = 0,
    PanelWidth = 720,
    CharWidth = 7.4,
    BackdropPad = 6,
    ShowSections = true,
    ShowCallbacks = true,
    ShowCacheDetail = true,
    ShowPipeline = true,
    ShowFooter = true,
    Format = {
        MsDigits = 2,
        SecDigits = 4,
        RateDigits = 1,
        BlockMsDigits = 3,
        LargeIntWidth = 9,
    },
    Thresholds = {
        FrameWarnMs = 33.4,
        FrameBadMs = 50.0,
        CallbackWarnMs = 4.0,
        CallbackBadMs = 8.0,
        RenderWarnMs = 6.0,
        RenderBadMs = 12.0,
        BlockWarnMs = 0.35,
        BlockBadMs = 0.8,
    },
    Colours = {
        normal = { 226, 232, 240, 255 },
        dim = { 148, 163, 184, 255 },
        accent = { 103, 201, 255, 255 },
        good = { 112, 231, 149, 255 },
        warn = { 255, 205, 96, 255 },
        bad = { 255, 112, 112, 255 },
        section = { 255, 226, 120, 255 },
        backdrop = { 10, 14, 22, 232 },
    },
}
Grid.DebugPanelConfig = C
-- 兼容旧配置表字段
local old = Grid.config
if type(old) == "table" then
    if old.HudShow ~= nil then C.Enabled = true end
    if tonumber(old.HudX) ~= nil then C.X = tonumber(old.HudX) end
    if tonumber(old.HudY) ~= nil then C.Y = tonumber(old.HudY) end
    if tonumber(old.HudLineHeight) ~= nil and tonumber(old.HudLineHeight) >= 6 then C.LineHeight = tonumber(old.HudLineHeight) end
    if type(old.HudStyle) == "string" and old.HudStyle ~= "" then C.Style = old.HudStyle end
    if type(old.HudControlName) == "string" and old.HudControlName ~= "" then C.ControlName = old.HudControlName end
    if tonumber(old.HudMaxLines) ~= nil and tonumber(old.HudMaxLines) > C.MaxLines then C.MaxLines = tonumber(old.HudMaxLines) end
end
return C