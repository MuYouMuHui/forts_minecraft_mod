-- MCF 提示框（hover tooltip）通用覆盖层
-- 使用方：
-- · 背包 / 工作台 / 箱子 —— scripts/player/ui/04_tooltip.lua
-- · JEI / NEI 右侧物品列表 —— scripts/player/ui/08_jei.lua
-- 两边取色、折行宽度、内缩、行高、框体尺寸现在是**同一份**：
-- 默认都读 config/inventory.lua 的 Settings.Inventory.tooltip* 那组键（历史上就是这么配的），
-- 所以开箱即一致：JEI 悬浮提示与背包提示框视觉完全统一。
-- 这个文件是"想一处改、两处同时变"时用的**覆盖层**：
-- 在这里写任意一条，就压过 inventory.lua 的同名字段，背包与 JEI 一起跟着变。
-- 什么都不写（当前默认）= 完全继承 inventory.lua，行为与改动前一致。
-- 读取优先级（scripts/player/ui/04_tooltip.lua 的 TooltipColour / 02_controls 的 Read）：
-- MCFActors.Settings.Tooltip[key] <- 本文件，最高
-- MCFActors.Settings.Inventory[key] <- config/inventory.lua
-- 脚本内 DEFAULTS <- 最后兜底
-- 颜色写法 { R, G, B, A }，A 越大越不透明。下面全部注释掉，取消注释即生效。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Tooltip = MCFActors.Settings.Tooltip or {}
do
    local T = MCFActors.Settings.Tooltip
    if type(T) ~= "table" then
        T = {}
        MCFActors.Settings.Tooltip = T
    end
    -- 底色与描边（原版"黑色信息栏"：近黑底 + 深灰 1px 边框）
    -- T.tooltipBgColour = { 8, 8, 10, 235 }
    -- T.tooltipBorderColour = { 72, 72, 84, 255 }
    -- 文字分层
    -- T.tooltipTitleColour = { 255, 255, 255, 255 } -- 标题（物品名）
    -- T.tooltipSubColour = { 150, 150, 158, 255 } -- 物品 id / 数量
    -- T.tooltipTextColour = { 205, 205, 210, 255 } -- 简介正文
    -- T.tooltipAttrColour = { 150, 200, 255, 255 } -- 工具 / 护具属性行
    -- T.tooltipWornColour = { 130, 220, 150, 255 } -- "已穿戴"
    -- T.tooltipHintColour = { 140, 140, 148, 255 } -- 底部操作提示
    -- 几何（两处共用；默认取 inventory.lua 的 300 / 128 / 16 / 16）
    -- 物品信息框"宽度增加很多"。这一层是背包 + JEI 共用的覆盖层，
    -- 改这里就两处同时变宽，不用分别去动 04_tooltip.lua / 08_jei.lua。
    -- 宽度=640：长简介（工具/护具那几行中文）基本能一行排完，不再被折成
    -- 三四行把框拉得又瘦又高；真遇到超长行仍按像素折行。
    -- 最小宽度=420：短内容（"钻石矿石 / diamond_ore / 浅层稀有矿石，青色斑点。"）
    -- 也不会缩成一条细长条 —— 这一项才是"看起来框变宽了"的主因。
    T.tooltipWidth = 640        -- 最大宽度，超宽按像素折行
    T.tooltipMinWidth = 420     -- 最小宽度，太窄标题会被挤成两行
    -- T.tooltipOffsetX = 16 -- 相对鼠标的偏移（右侧放不下时镜像到左侧）
    -- T.tooltipOffsetY = 16
end
