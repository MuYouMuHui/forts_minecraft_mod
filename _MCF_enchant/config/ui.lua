-- config/ui.lua —— 附魔台 / 铁砧面板的全部版面数值。
-- 坐标口径：面板外框左上角为原点，单位是 2 倍原版像素（原版 176x166 -> 352x332）。
-- 数值全部由原版容器图实测得出：改版面只改这张表，逻辑里不再出现字面量。
MCF_ENCHANT_UI = {
    Panel = {
        X = 140, Y = 70,      -- 面板左上角（屏幕像素）
        W = 352, H = 332,     -- 面板尺寸（原版 176x166 的 2 倍，与功能站同口径）
        Z = 100,              -- 面板覆盖战斗 HUD
    },
    Cell = 36,                -- 背包格距（原版 18 的 2 倍）
    Icon = 32,                -- 图标边长（原版 16 的 2 倍）
    BagCols = 9,
    BagRows = 4,              -- 前三行主栏 + 末行快捷栏
    Bag = { X = 16, Y = 168, HotbarY = 284 },  -- 原版 (8,84) / (8,142)
    Close = { DX = -70, DY = 6, W = 60, H = 24 },  -- 相对面板右上角
    Status = { X = 16, Y = 316, W = 320 },         -- 底部一行反馈文字
    Table = {
        ItemSlot = { x = 30, y = 94 },      -- 原版 (15,47)
        LapisSlot = { x = 70, y = 94 },     -- 原版 (35,47)
        -- 三档按钮：原版整行 x 58..170（宽 112）/ 浅顶边 y 14,33,52，行高 19
        Btn = { x = 116, w = 224, h = 38, y = { 28, 66, 104 }, IconX = 4, IconY = 3 },
        NameX = 44,        -- 按钮内附魔名起点（按钮左上角相对）
        NameY = 3,
        CostX = 44,
        CostY = 20,        -- 按钮内费用行（相对）
        Hint = { X = 16, Y = 316 },  -- "书架 N 个"（与状态行同位，二者择一显示）
    },
    Anvil = {
        LeftSlot = { x = 54, y = 94 },      -- 原版 (27,47)
        RightSlot = { x = 152, y = 94 },    -- 原版 (76,47)
        ResultSlot = { x = 268, y = 94 },   -- 原版 (134,47)
        Field = { x = 118, y = 40, w = 220, h = 32 },  -- 原版 (59,20) 110x16
        Cost = { x = 268, y = 130 },        -- 结果槽下方"消耗 N 级"
        Error = { x = 118, y = 40 },        -- 过于昂贵时盖在名称框上
        ResultNameX = 268, ResultNameY = 148,
    },
    -- 交互与反馈
    Cursor = { Icon = 32, OffX = 8, OffY = 8, Z = 160 },
    Hover = { Z = 4, Sprites = { "MCFP_HOVER_2", "MCFP_HOVER_BORDER", "MCF_GRID_TEX" } },
    Tip = { Z = 170, Pad = 2 },
    DurBar = { Inset = 3, Height = 4 },
    -- 三态配色（文字）
    Colour = {
        Text = { 64, 64, 64, 255 },        -- 面板灰底上的深色正文
        Disabled = { 120, 120, 120, 255 }, -- 不可用
        Cost = { 80, 60, 20, 255 },        -- 可支付的费用行
        Bad = { 168, 34, 34, 255 },        -- 不足 / 过于昂贵
        Ok = { 24, 105, 45, 255 },         -- 成功反馈
        Field = { 224, 224, 224, 255 },    -- 名称框内文字（深底浅字）
    },
    Glint = { Frames = 30, Hold = 10 },   -- 附魔闪光帧数与每帧停留（5 秒一圈）
    -- 交互节奏（显示帧 60fps / 物理帧 25fps）
    Timing = {
        RefreshEvery = 15,      -- 兜底整面板刷新间隔（显示帧）
        DoubleClick = 0.3,      -- 双击判定窗口（秒）
        SweepStep = 6,          -- Shift 拖动轨迹采样步长（像素）
        SweepBudget = 6,        -- 每帧最多搬几格
        ReturnWait = 50,        -- 关面板归还：等人物坐标恢复的帧数
        ReturnRetry = 150,      -- 关面板归还：总重试上限（帧）
        TipRetry = 25,          -- 提示内容取失败后的重试窗口（物理帧）
    },
}
return MCF_ENCHANT_UI
