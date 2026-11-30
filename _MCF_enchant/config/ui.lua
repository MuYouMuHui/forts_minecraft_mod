-- config/ui.lua —— 附魔台 / 铁砧面板布局。
-- 坐标全部是**底图像素**（1 倍 MC 版面 176x166 的 2 倍放大，底图 352x332）；
-- 渲染时统一乘 scale 得到屏幕像素。改底图必须同步改这里。
-- 同时给全局与 return 值：dofile 的返回值在某些装载阶段拿不到，两边都认。
MCF_ENCHANT_UI = {
    Cell = 36,        -- 格子边长（底图上每格 36px）
    Icon = 32,        -- 格子图标边长（比格子小 4px，留出描边）
    BagCols = 9,
    BagRows = 4,      -- 前三行背包 + 最后一行快捷栏，顺序 = 背包槽号 1..36
    PanelX = 320,     -- 面板左上角默认屏幕坐标（scale=1 时）
    PanelY = 60,
    -- 背包网格：与底图预画的 9x4 格逐格对齐
    Bag = {
        X = 14, Y = 166,
        HotbarY = 282,
    },
    -- 附魔台（底图 MCFE_UI_ENCHANT_TABLE）
    Table = {
        Width = 352,
        Height = 332,
        ItemSlot = { x = 28, y = 92 },    -- 待附魔物品格
        LapisSlot = { x = 68, y = 92 },   -- 青金石格
        -- 三档按钮：底图右侧三个棕色横条，逐条对应"低 / 中 / 高"档
        OptionX = 158,
        OptionW = 176,
        OptionY = { 30, 68, 106 },
        OptionH = 34,
    },
    -- 铁砧（底图 MCFE_UI_ANVIL，同一套 352x332 容器底图）
    Anvil = {
        Width = 352,
        Height = 332,
        LeftSlot = { x = 52, y = 92 },    -- 左：目标物品
        RightSlot = { x = 150, y = 92 },  -- 右：材料（同物品 = 合并，附魔书 = 应用词条）
        ResultSlot = { x = 266, y = 92 }, -- 结果预览格（点击即取走）
        Title = { x = 118, y = 40, w = 220, h = 32 },
    },
}
return MCF_ENCHANT_UI
