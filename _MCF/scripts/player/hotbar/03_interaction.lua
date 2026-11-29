-- interaction：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.hotbar -- 本机模块上下文
function __MCF_SCOPE.Hotbar.ApplySettings(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    if __MCF_SCOPE.Hotbar.built then __MCF_SCOPE.Hotbar.Destroy() end
    local function Read(key, fallback)
        local value = cfg[key]
        if value == nil then return fallback end
        return value
    end
    local s = {}
    s.enabled = __MCF_SCOPE.Bool(Read("enabled", __MCF_SCOPE.DEFAULTS.enabled), __MCF_SCOPE.DEFAULTS.enabled)
    s.slots = __MCF_SCOPE.Int(Read("slots", __MCF_SCOPE.DEFAULTS.slots), __MCF_SCOPE.DEFAULTS.slots, 1, 9)
    s.scale = __MCF_SCOPE.Int(Read("scale", __MCF_SCOPE.DEFAULTS.scale), __MCF_SCOPE.DEFAULTS.scale, 1, 4)
    s.x = __MCF_SCOPE.OptionalNum(cfg.x)
    s.y = __MCF_SCOPE.OptionalNum(cfg.y)
    s.bottomMargin = __MCF_SCOPE.Num(Read("bottomMargin", __MCF_SCOPE.DEFAULTS.bottomMargin),
        __MCF_SCOPE.DEFAULTS.bottomMargin, 0, 100000)
    s.backgroundSprite = __MCF_SCOPE.Text(Read("backgroundSprite", __MCF_SCOPE.DEFAULTS.backgroundSprite),
        __MCF_SCOPE.DEFAULTS.backgroundSprite)
    s.selectionSprite = __MCF_SCOPE.Text(Read("selectionSprite", __MCF_SCOPE.DEFAULTS.selectionSprite),
        __MCF_SCOPE.DEFAULTS.selectionSprite)
    s.emptySprite = __MCF_SCOPE.Text(Read("emptySprite", __MCF_SCOPE.DEFAULTS.emptySprite), __MCF_SCOPE.DEFAULTS.emptySprite)
    s.missingSprite = __MCF_SCOPE.Text(Read("missingSprite", __MCF_SCOPE.DEFAULTS.missingSprite), __MCF_SCOPE.DEFAULTS.missingSprite)
    s.countAnchor = __MCF_SCOPE.ToAnchor(Read("countAnchor", __MCF_SCOPE.DEFAULTS.countAnchor), __MCF_SCOPE.ANCHORS.bottom_right)
    s.countOffsetX = __MCF_SCOPE.Num(Read("countOffsetX", __MCF_SCOPE.DEFAULTS.countOffsetX),
        __MCF_SCOPE.DEFAULTS.countOffsetX, -1000, 1000)
    s.countOffsetY = __MCF_SCOPE.Num(Read("countOffsetY", __MCF_SCOPE.DEFAULTS.countOffsetY),
        __MCF_SCOPE.DEFAULTS.countOffsetY, -1000, 1000)
    s.countStyle = __MCF_SCOPE.Text(Read("countStyle", __MCF_SCOPE.DEFAULTS.countStyle), __MCF_SCOPE.DEFAULTS.countStyle)
    s.countZ = __MCF_SCOPE.Num(Read("countZ", __MCF_SCOPE.DEFAULTS.countZ), __MCF_SCOPE.DEFAULTS.countZ, -100000, 100000)
    s.selectionZ = __MCF_SCOPE.Num(Read("selectionZ", __MCF_SCOPE.DEFAULTS.selectionZ),
        __MCF_SCOPE.DEFAULTS.selectionZ, -100000, 100000)
    s.iconZ = __MCF_SCOPE.Num(Read("iconZ", __MCF_SCOPE.DEFAULTS.iconZ), __MCF_SCOPE.DEFAULTS.iconZ, -100000, 100000)
    s.modeZ = __MCF_SCOPE.Num(Read("modeZ", __MCF_SCOPE.DEFAULTS.modeZ), __MCF_SCOPE.DEFAULTS.modeZ, -100000, 100000)
    local wheelMode = __MCF_SCOPE.Text(Read("wheelMode", __MCF_SCOPE.DEFAULTS.wheelMode), __MCF_SCOPE.DEFAULTS.wheelMode):lower()
    if wheelMode ~= "zoom" then wheelMode = "select" end
    s.wheelMode = wheelMode
    s.screenWidth = __MCF_SCOPE.Num(Read("screenWidth", __MCF_SCOPE.DEFAULTS.screenWidth),
        __MCF_SCOPE.DEFAULTS.screenWidth, 1, 100000)
    s.screenHeight = __MCF_SCOPE.Num(Read("screenHeight", __MCF_SCOPE.DEFAULTS.screenHeight),
        __MCF_SCOPE.DEFAULTS.screenHeight, 1, 100000)
    __MCF_SCOPE.Hotbar.settings = s
    __MCF_SCOPE.Hotbar.mode = wheelMode
    __MCF_SCOPE.SubLog(string.format(
        "hotbar: slots=%d scale=%d pos=%s wheel=%s",
        s.slots, s.scale,
        (s.x ~= nil or s.y ~= nil) and "fixed" or "bottom_center",
        wheelMode))
end
