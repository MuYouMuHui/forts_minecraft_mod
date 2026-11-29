-- config/LoadUI.lua —— 加载界面 + 投票界面布局（独立详细配置，直接改这里）
-- 单位：全部是**屏幕像素**。面板本身用引擎的布局脚本居中
-- （xScript / yScript，见 SetControlLayoutX + EvaluateLayoutScript），
-- 面板内部的控件用相对面板左上角的偏移。
-- 两块内容共用同一块面板：
-- · 上半部：加载进度骨架（标题 / 种子 / 阶段 / 状态 / 进度条 / 三条详情）
-- · 下半部：两页投票（页 1 模式卡，页 2 分组选项）
LoadUIConfig = {
-- 锚点：屏幕左上角（面板整体再靠布局脚本居中）
    anchor = "top_left",
-- 面板：九宫格部件名来自 _MCF/ui/vote/manifest.lua
    panel = {
        part = "panel",
        width = 1000,
        height = 570,
        -- 面板左上角距屏幕左上角的像素。设为数字就直接贴左上；
        -- 两个都删掉才回到"按真实屏幕居中"。
        marginX = 24,
        marginY = 16,
        xScript = "(ScreenW-W)/2",
        yScript = "(ScreenH-H)/2",
    },
-- 标题行：本局玩法 / 加载中
    title = {
        x = 28,
        y = 16,
        style = "Heading",
    },
-- 副标题：本轮轮次 + 全局种子（投票结算前显示"等待投票"）
    sub = {
        x = 28,
        y = 48,
        style = "Readout",
    },
-- 进度条：底槽 + 本体同一位置，本体按比例改宽度
    bar = {
        part = "bar",
        fgPart = "bar_fg",
        x = 28,
        y = 72,
        width = 944,
        height = 12,
        bgSprite = "MCFV_BAR_C",
        fgSprite = "MCFV_BAR_FG_C",
    },
-- 状态行：百分比 + 阶段
    status = {
        x = 28,
        y = 92,
        style = "Normal",
    },
-- 三条详细行
    detail1 = { x = 28, y = 112, style = "Readout" },
    detail2 = { x = 28, y = 130, style = "Readout" },
    detail3 = { x = 28, y = 148, style = "Readout" },
-- 页码指示：两个圆点，间距 dotGap
    pages = {
        x = 28,
        y = 166,
        dotGap = 18,
        dotSize = 10,
        onPart = "card_on",
        offPart = "card",
        onSprite = "MCFV_CARD_ON_C",
        offSprite = "MCFV_CARD_C",
    },
-- 页 1：模式卡（3 张横排）
-- 卡片内容自上而下：缩略图 / 名称 / 票数 / 3 行介绍
    modeCard = {
        part = "card",
        onPart = "card_on",
        width = 304,
        height = 260,
        gapX = 16,
        x = 28,
        y = 186,
        thumbSize = 110,
        thumbY = 14,
        titleY = 132,
        countY = 152,
        descY = 174,
        descLineGap = 15,
        titleStyle = "Normal",
        countStyle = "Readout",
        descStyle = "Readout",
        -- 未投 / 已投的整块染色（r,g,b,a）
        -- 不染色：card 切片本身是 112 灰，白字配灰底才看得清；
        -- 之前染到 235 接近白底，白字直接“消失”。
        tintNormal = { 255, 255, 255, 255 },
        tintSelected = { 255, 226, 130, 255 },
        tintDim = { 150, 150, 158, 255 },
    },
-- 页 2：详情分组（三列，每列一组卡片）
-- 每组内容：组标题 / 组说明（最多 2 行）/ 选项卡区（每行 2 格）
-- ★ 竖直预算（面板 570，组从 y = 166 起，两组之间 gapY = 8）：
--   166 + 2*184 + 8 = 542 ≤ 570 → **底部余 28**，上下留白接近对称。
--   需求是"整体上移一点"：起点 186 → 166（共上移 20），
--   底部留白从 8 提到 28，两张组卡整体抬起，不再贴着面板底边。
-- 组内自上而下：titleY 10（Normal）→ hintY 26（最多 2 行、行距 12）
--   → optY 52（3 行选项 × (36 + 4) = 116，底 168）→ 组高 184，组内余 16。
-- ★ 说明为什么只留 2 行：实际语言表里最长一条（空岛大小）英/俄刚好 2 行，
--   中文全部 1 行；留 3 行会把选项顶边推到 60，3 行选项就要 186 > 184 溢出。
-- ★ 选项卡每行 2 格、格宽 144：宽度足够任何语言的名称单行排下
--   （最长实测 82px / 可用 191px），不会折行、不会把票数顶出格子。
    group = {
        part = "card",
        width = 304,
        height = 184,
        gapX = 16,
        gapY = 8,
        x = 28,
        y = 166,
        columns = 3,
        titleStyle = "Normal",
        hintStyle = "Readout",
        titleY = 10,
        hintY = 26,
        hintLineGap = 12,
        hintMaxLines = 2,
        optPart = "card",
        optOnPart = "card_on",
        optW = 144,
        optH = 36,
        optGapX = 4,
        optGapY = 4,
        optPerRow = 2,
        optX = 6,
        optY = 52,
        -- 图标：左内缩 5，垂直居中 ((36-22)/2 = 7)
        optThumbSize = 22,
        optThumbX = 5,
        optThumbY = 7,
        -- 名称：图标右侧、垂直居中；可用宽度 = 144 - 32 - 5 = 107
        optTitleX = 32,
        optTitleY = 7,
        optTitleLineGap = 10,
        optTitleMaxLines = 1,
        -- 票数：名称右下方
        optCountX = 32,
        optCountY = 21,
        optTitleStyle = "Readout",
        optCountStyle = "Readout",
    },
-- 翻页按钮（页 1 / 页 2 切换）
    pager = {
        prevX = 28,
        nextX = 148,
        y = 508,
        width = 108,
        height = 26,
        style = "Normal",
        prevName = "mcf_vote_prev",
        nextName = "mcf_vote_next",
    },
-- 右上角“隐藏”按钮已移除（投票界面不需要，加载完成会自动收起）。
}
-- 投票面板里所有动态控件的名字前缀（供清理用；新增控件必须登记）
LoadUIConfig.prefixes = {
    panel = "mcfv_root",
    modeCard = "mcfv_mode",
    modeThumb = "mcfv_modethumb",
    modeTitle = "mcfv_modetitle",
    modeCount = "mcfv_modecount",
    modeDesc = "mcfv_modedesc",
    groupBg = "mcfv_group",
    groupTitle = "mcfv_grouptitle",
    groupHint = "mcfv_grouphint",
    optionBg = "mcfv_opt",
    optionThumb = "mcfv_optthumb",
    optionTitle = "mcfv_opttitle",
    optionCount = "mcfv_optcount",
    pageDot = "mcfv_dot",
    pagerPrev = "mcf_vote_prev",
    pagerNext = "mcf_vote_next",
}
