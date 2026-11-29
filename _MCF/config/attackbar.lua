-- 一（续）、攻击蓄力条 —— Settings.AttackBar
-- 用户需求：给近战加一条「白色」蓄力条，跟着鼠标走，鼠标指着方块时隐藏，
-- 这样玩家一眼就能看出这一刀蓄了多少、是不是已经到早刀窗口 / 满蓄力。
-- 实现说明（为什么是这种画法）：
-- · Forts 没有立即模式的画线接口，脚本画图只能建 UI 控件；
-- · 世界坐标控件（SetControlFrame(FRAME_WORLD) + AddSpriteControl 传世界坐标）
-- 能跟着鼠标在世界里移动，头顶血条（config/worldbar.lua）用的就是这套；
-- · 轨道 + 填充两块纯白精灵（_MCF/db/sprites.lua 的 MCF_GRID_TEX 8x8 纯白图），
-- 靠 SetControlColour 上色，不需要额外贴图资源。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.AttackBar = MCFActors.Settings.AttackBar or {}
do
    local A = MCFActors.Settings.AttackBar
-- 世界尺寸（世界单位；1 格 = 128）。
-- 宽 86 ≈ 0.67 格，比人物肩宽窄一点，不抢视线；高 8 ≈ 0.06 格，一条细线。
    A.width = 86
    A.height = 8
-- 相对鼠标往上偏移多少世界单位：22 ≈ 0.17 格，正好压在鼠标上方不挡视线。
-- 世界 +y 的方向跟随地图（upSign = ±1），脚本里会自动乘上去。
    A.offsetY = 22
-- 层深：比世界血条（-400）更靠前，保证永远看得见（数值越小越靠前）。
    A.z = -520
-- 纯白可乘色精灵（_MCF/db/sprites.lua 注册的 8x8 纯白图）
-- 轨道和填充都靠 SetControlColour 上色，不需要额外贴图。
    A.sprite = "MCF_GRID_TEX"
-- 控件名：前缀 + 固定编号 + 后缀（和头顶血条同一套命名法）
    A.prefix = "MCFP_AB_"
    A.trackSuffix = "_T"
    A.fillSuffix = "_F"
-- 颜色：0..255，第四个是透明度
-- 轨道：半透明黑；填充：白色
    A.trackColour = { 0, 0, 0, 150 }
    A.fillColour = { 255, 255, 255, 235 }
-- 蓄满（charge >= 1）时填充换成这个颜色；想保持纯白就把 fullColour 写成 nil
    A.fullColour = { 255, 255, 255, 255 }
-- 鼠标指着方块时隐藏（挖掘 / 放置优先，蓄力条不挡方块）
    A.hideOnBlock = true
-- 打开背包 / 工作台 / 箱子等界面时隐藏（鼠标这时候在 UI 上，跟着画会串位）
    A.hideWhenUIOpen = true
-- 刚出完刀、蓄力还是 0 时也显示空条（false = 空条期间直接收起控件）
    A.showEmpty = true
end
