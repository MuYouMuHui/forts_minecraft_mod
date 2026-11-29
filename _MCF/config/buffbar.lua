--  六、左侧 BUFF 列表 + 身上火焰（scripts/player/buffbar.lua 读）
--  列表固定在屏幕左上往下一段（不跟人物走），每行 = 图标 + 文字：
--    文字格式「名称  剩余倒计时」，例如「着火  6s」/「迅捷  3min」（showTotal = true 时才带总时长）
--  全部字段都可以不写，缺项用 buffbar.lua 里的 DEFAULTS。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.BuffBar = MCFActors.Settings.BuffBar or {}
do
    local B = MCFActors.Settings.BuffBar
-- 总开关
    B.enabled = true
-- 列表左上角：距屏幕左边 / 上边多少像素
    B.x = 10
    B.y = 104
-- 最多同时显示几条（超出的不画，避免长条盖住画面）
    B.maxRows = 8
-- 行高：图标 + 上下留白
    B.rowH = 28
-- 图标边长（贴图统一 64x64，这里只决定画多大）
    B.iconSize = 24
-- 图标右侧留白，然后是文字
    B.textGap = 6
-- 文字控件宽度（太长会超出屏幕，正常 20 个字符够用）
    B.textW = 168
-- 控件层级：比状态条（-500 附近）更靠前
    B.z = -600
-- 文字里要不要带总时长（false = 只显示剩余倒计时）
    B.showTotal = false
-- 倒计时文本：不足 timeMinThreshold 秒显示 "45s"，达到后显示 "3min"
-- 数值一律向下取整（一秒变一次），两个后缀可以换成别的写法
    B.timeMinThreshold = 60
    B.timeMinSuffix = "min"
    B.timeSecSuffix = "s"
-- 身上火焰叠加层：关掉就只留列表，不画火
    B.fireOverlay = true
-- 火焰贴图主题：
--   "vanilla"  = 原版 MC「生物着火」贴图（block/fire_0.png，8 帧）——默认，火焰薄、能透出人物
--   "campfire" = 桌面的 campfire_fire1..8.png（8 帧）——火焰更粗更实，整个人像一坨火
    B.fireTheme = "vanilla"
-- 火焰换图间隔（显示帧）：越小烧得越急（8 帧，8 帧换一张 ≈ 1.07 秒一轮，接近原版 MC 的 1.6 秒）
    B.fireSwapFrames = 8
-- 火焰尺寸（格，1 格 = 128 像素）：
--   宽 0.9 = 比一格略窄（不会糊到隔壁方块）；高 2.2 = 从脚底往上，火苗舔到肩头/头顶
    B.fireWidth = 0.90
    B.fireHeight = 2.20
-- 沿"上"方向再抬几格：想让火苗离脚底远一点就调大（0 = 正好从脚底烧起）
    B.fireLift = 0.0
-- 叠加混合（发光感）：像素火默认关，开了整体偏亮、白天会有点糊
    B.fireAdditive = false
-- 火焰世界层级：贴在地形（方块 -210）之上、HUD 之下
    B.fireZ = -190
end
