-- 一（续）、世界血条（头顶血条）—— Settings.WorldBar
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.WorldBar = MCFActors.Settings.WorldBar or {}
do
    local W = MCFActors.Settings.WorldBar
-- 只显示本机队伍的人物（false = 敌方 / 中立也显示）
    W.localTeamOnly = false
-- 只看得到自己操控的那个人（排错用；正常玩保持 false）
    W.ownOnly = false
-- 满血时隐藏，只在受伤后显示
    W.hideFull = false
-- 旧行为（默认关）：被"空间遮罩（密闭空间假遮罩）"盖住的人，头顶血条一起隐藏
-- 用户后来要求"血量不再被剔除"，所以 true 才会隐藏，默认 false。
    W.hideMasked = false
-- 世界尺寸（世界单位；1 格 = 128）。
-- 宽 96 ≈ 0.75 格，和人物肩宽接近；高 9 ≈ 0.07 格，一条细线。
    W.width = 96
    W.height = 9
-- 相对人物脚底向上多少世界单位：人物高约 1.9 格 = 243，留点空隙取 268
    W.offsetY = 268
-- 层深：世界层"数值越大越靠前"（方块 -210、裂纹 -205、遮罩 -206、透视 -200）。
-- -100 是引擎文档"画在地形之上"的临界值 → 血条压在所有权重纹理最上面。
    W.z = -100
-- 纯白可乘色精灵（_MCF/db/sprites.lua 注册的 8x8 纯白图）
    W.sprite = "MCF_GRID_TEX"
-- 控件名：前缀 + 稳定编号 + 后缀（参考版同款命名法）
    W.prefix = "MCFP_WB_"
    W.trackSuffix = "_T"
    W.fillSuffix = "_F"
-- 颜色：0..255，第四个是透明度
    W.trackColour = { 0, 0, 0, 180 }
    W.colours = {
        ownTeam = { 0, 255, 0, 245 },  -- 本机队伍：绿色
        allyTeam = { 0, 220, 80, 245 },  -- 同一阵营的其他队伍：也是绿色系
        enemyTeam = { 255, 55, 55, 245 },  -- 异阵营 / 中立：红色
    }
end
