-- 一（后）、三属性状态图标（player/vitalsbar.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.VitalsBar = MCFActors.Settings.VitalsBar or {}
do
    local B = MCFActors.Settings.VitalsBar
-- 每行图标数：10 个 × 2 点 = 20 点（和上面的 healthMax / hungerMax 对齐）
    B.icons = 10
-- 图标水平间距（16 = 紧挨着，和原版 HUD 的紧凑感一致）
    B.iconPitch = 16
-- 行间距（16 图标 + 2 空隙）
    B.rowPitch = 18
-- 整块相对快捷栏顶边再往上抬多少
    B.gapAboveHotbar = 8 -- [Codex 2026-11-20] Raise the entire vitals group by 4 px.
-- 底排（生命 + 饱食度）往下挪多少像素（正数 = 下移），让它的下沿贴住快捷栏顶边。
-- 为什么不改 gapAboveHotbar：改它会让护甲排一起下移，
-- 在起床战争里护甲排会压到经验条上（经验条占位 = 14px）。
-- 金心排出现时整块按同一节距往上叠，底排落点不变、三排间隙一致。
    B.row1Drop = 6
-- 起床战争经验条占用高度：经验条贴在快捷栏正上方，生命 / 护甲行必须再往上让位。
-- 0 = 自动（= 经验条条高 + 条底间隙 + 2px 呼吸位，读 config/experience.lua）；
-- 想强行指定就写正整数（像素）。
-- 结果一行都没生效 —— 生命 / 饱食度整排压在经验条上。
    B.xpBarReserve = 0
-- 左/右对齐时再往里缩多少（对齐到快捷栏第一格 / 最后一格的格子边）
    B.edgeInset = 2
-- 每行水平对齐：left = 贴快捷栏左侧 / right = 贴快捷栏右侧 / center = 居中
    B.armorAlign = "left"
    B.healthAlign = "left"
    B.hungerAlign = "right"
-- 伤害吸收（金心）排的对齐：必须和其他左对齐排同一套 leftShift，
-- 否则整排会往右偏 leftShift 像素
    B.absorbAlign = "left"
-- 水中窒息条（氧气泡）：对齐方式 + 满气时是否隐藏
-- 氧气条要压在「饱食度」上面 —— 饱食度是 row1 右侧，
-- 所以氧气用 row0，并且跟它同一列右对齐。
    B.airAlign = "right"
    B.airHideWhenFull = true
-- 氧气泡从右往左破（false = 从左往右）
    B.airReverse = true
-- 倒地时整组图标的透明度（1 = 不压暗）
    B.deadAlpha = 0.4
    B.saturationBar = true
-- 条高（像素）
    B.satBarHeight = 2
-- 条与饱食度图标顶边的空隙（像素）
    B.satBarGap = 2
    B.hungerReverse = true
-- 诊断日志：false（默认）= 正常只在 log.txt 写一行、同一条只写一次，不刷控制台；
-- true = 每次建条 / 每次下发配置都完整输出（排查布局问题时才开）。
    B.verbose = false
end
