-- config/LoadUI.lua —— 加载界面 + 投票界面布局（1120x640 新面板，单位：屏幕像素）
-- 坐标全部相对面板左上角（Panel.PlaceCentered 用屏幕原点换算绝对坐标）。
-- 上半部：加载骨架（标题 / 种子 / 阶段 / 进度条 / 三条详情）
-- 下半部：两页投票（页 1 模式卡 4 张；页 2 按模式 layout 选专属详情布局）
LoadUIConfig = {
    anchor = "top_left",
-- 面板：九宫格部件名来自 _MCF/ui/vote/manifest.lua
    -- 设计尺寸：运行时按实测屏幕等比缩小到至少留出 fitMargin，再居中显示
    panel = {
        part = "panel",
        width = 1120,
        height = 640,
        fitMarginX = 12,
        fitMarginY = 12,
    },
-- 页头公共标题（ShowHeader 负责写）
    title = { x = 28, y = 16, style = "Heading" },
    sub = { x = 28, y = 46, style = "Readout" },
-- 进度条：底槽 + 本体同位置，本体按比例改宽
    bar = {
        part = "bar",
        fgPart = "bar_fg",
        x = 28,
        y = 72,
        width = 1064,
        height = 12,
        bgSprite = "MCFV_BAR_C",
        fgSprite = "MCFV_BAR_FG_C",
    },
    status = { x = 28, y = 92, style = "Normal" },
    detail1 = { x = 28, y = 112, style = "Readout" },
    detail2 = { x = 28, y = 130, style = "Readout" },
    detail3 = { x = 28, y = 148, style = "Readout" },
-- 右上角两枚胶囊：轮次胶囊 / 倒计时胶囊（高度 36，避免 Normal 字号被九宫格边框裁切）
    header = {
        modePillX = 766, modePillY = 14, modePillW = 170, modePillH = 36,
        modePillPart = "pill", modePillOnPart = "pill_on",
        timerPillX = 944, timerPillY = 14, timerPillW = 148, timerPillH = 36,
        timerPillPart = "pill_on",
        modeTextStyle = "Readout",
        timerTextStyle = "Normal",
        modeTextX = 14, modeTextY = 5,
        timerTextX = 16, timerTextY = 5,
    },
-- 第 1 页：模式投票（4 张横排大卡）
    modePage = {
        cardX = 29, cardY = 150, cardW = 255, cardH = 322, gapX = 14,
        cardPart = "card", cardOnPart = "card_on",
        -- 4 号卡（血月筑城）用 lead 高亮底
        leadIndex = 4, leadPart = "card_lead",
        coverX = 10, coverY = 10, coverW = 235, coverH = 132,
        -- 小胶囊高度 26：pill 边框 6px*2，20 高时中心片只剩 ~6px 会把文字上下裁掉
        indexPillX = 18, indexPillY = 15, indexPillW = 40, indexPillH = 26,
        indexPillPart = "pill",
        indexTextX = 10, indexTextY = 5,
        countPillX = 193, countPillY = 15, countPillW = 44, countPillH = 26,
        countPillPart = "pill_on",
        countTextX = 10, countTextY = 5,
        titleX = 18, titleY = 158, titleStyle = "Normal",
        descX = 18, descY = 184, descLineGap = 16, descMaxLines = 3,
        descStyle = "Readout",
        barX = 18, barY = 238, barW = 219, barH = 8,
        barBgPart = "bar", barFgPart = "bar_fg",
        rateX = 18, rateY = 250, rateW = 219, rateH = 6,
        rateBgPart = "bar", rateFgPart = "bar_fg",
        rateTextX = 18, rateTextY = 262, rateTextStyle = "Readout",
        keyX = 18, keyY = 296, keyStyle = "Readout",
        hintLineY = 286, hintLineX = 18, hintLineW = 219, hintLineH = 1,
        hintLinePart = "bar",
        -- 整卡染色（未选 / 选中 / 暗化 / 4 号主卡）
        tintNormal = { 255, 255, 255, 255 },
        tintSelected = { 255, 226, 130, 255 },
        tintDim = { 150, 150, 158, 255 },
    },
-- 第 1 页信息带（4 张卡下方，1064x108）
    infoBand = {
        x = 28, y = 486, w = 1064, h = 108, part = "panel",
        textX = 22, textY = 10, lineGap = 22, maxLines = 4,
        -- 右侧热键小卡
        keyW = 300, keyH = 76, keyX = 748, keyY = 16,
        keyPart = "slot",
        keyLine1X = 16, keyLine1Y = 6,
        keyLine2X = 16, keyLine2Y = 24,
        keyLine2Part = "slot",
        keyLine2W = 268, keyLine2H = 30,
        keyTextX = 12, keyTextY = 6,
        keyLine3X = 16, keyLine3Y = 56,
    },
    pageHint = {
        x = 28, y = 602, w = 1064, style = "Readout",
        text = "page_hint_mode",
    },
-- 第 2 页公共几何（专属布局 06-09 各自消费）
    detailPage = {
        -- 顶部组信息带（横向卡片，1064x78）：序号胶囊 + 组图 + 标题 + 提示
        groupBandX = 28, groupBandY = 120, groupBandW = 1064, groupBandH = 78,
        groupBandPart = "slot",
        groupIdxX = 44, groupIdxY = 146, groupIdxW = 64, groupIdxH = 24,
        groupThumbX = 118, groupThumbY = 135, groupThumbSize = 48,
        groupTitleX = 178, groupTitleY = 126, groupTitleW = 424,
        groupTitleStyle = "Heading",
        groupHintX = 178, groupHintY = 158, groupHintW = 424,
        hintStyle = "Readout", hintMaxLines = 2, hintLineGap = 16,
        -- 分页圆点 / 页脚提示 / 底部 10 段进度块
        dotX = 700, dotY = 580, dotSize = 10, dotGap = 14,
        dotOnPart = "pill_on", dotOffPart = "pill",
        footHintX = 44, footHintY = 578, footHintW = 640, footHintStyle = "Readout",
        blocksX = 28, blocksY = 610, blocksW = 1064, blocksH = 8,
        -- 2 项组：左右并排 380x300 大卡（x=110 / 630, y=216）
        duoX = 110, duoGapX = 140, duoY = 216, duoW = 380, duoH = 300,
        -- 3 项组：3 列 264x310 居中（x=128/428/728, y=216）
        triX = 128, triGapX = 36, triY = 216, triW = 264, triH = 310,
        -- 4 项组：4 列 232x244（y=216）
        quadX = 27, quadGapX = 46, quadY = 216, quadW = 232, quadH = 244,
        -- 5 项组：第一排 3 张 280x164（x=130），第二排 2 张同尺寸居中（x=270, y=392）
        fiveX = 130, fiveGapX = 20, fiveY = 216, fiveW = 280, fiveH = 164,
        fiveRow2X = 270, fiveRow2Y = 392,
        fiveWideW = 564, fiveWideH = 164,
        -- 工具栏 y=572：回车/重置 112x34（右侧与内容区右缘对齐）
        confirmX = 858, confirmY = 572, confirmW = 112, confirmH = 34,
        resetX = 978, resetY = 572, resetW = 112, resetH = 34,
        btnPart = "card", btnOnPart = "card_on",
        -- 选项卡通用
        cardPart = "card", cardOnPart = "card_on", leadPart = "card_lead",
        pillPart = "pill", pillOnPart = "pill_on",
        pillW = 180, pillH = 28,
        optThumbSize = 64, optTitleStyle = "Normal", optDescStyle = "Readout",
    },
-- 第 2 页四套专属布局的参数（由 06-09 读取，缺省回落 detailPage 通用值）
    layouts = {
        survival_warroom = { key = "layout_warroom", confirm = true, reset = true },
        hunger_arena     = { key = "layout_arena",   confirm = true, reset = true },
        bedwars_loadout  = { key = "layout_loadout", confirm = true, reset = true },
        bloodmoon_command = { key = "layout_command", confirm = true, reset = true },
        generic          = { key = "layout_generic", confirm = true, reset = true },
    },
    -- 页 1 底部提示
    pageHints = {
        mode = "page_hint_mode",
        detail = "page_hint_detail",
    },
    -- 热键说明行（信息带左半区，4 行）
    infoLines = {
        { key = "info_line1", style = "Normal" },
        { key = "info_line3", style = "Readout" },
        { key = "info_line4", style = "Readout" },
    },
}
-- 投票面板里所有动态控件的名字前缀（供清理用；新增控件必须登记）
LoadUIConfig.prefixes = {
    panel = "mcfv_root",
    header = "mcfv_head",
    modeCard = "mcfv_mode",
    modeCover = "mcfv_modecover",
    modeIndex = "mcfv_modeidx",
    modeThumb = "mcfv_modethumb",
    modeTitle = "mcfv_modetitle",
    modeCount = "mcfv_modecount",
    modeDesc = "mcfv_modedesc",
    modeBar = "mcfv_modebar",
    modeRate = "mcfv_moderate",
    modeKey = "mcfv_modekey",
    modeLine = "mcfv_modeline",
    infoBand = "mcfv_info",
    infoText = "mcfv_infotext",
    infoKey = "mcfv_infokey",
    pageHint = "mcfv_pagehint",
    groupBg = "mcfv_group",
    groupTitle = "mcfv_grouptitle",
    groupThumb = "mcfv_groupthumb",
    groupHint = "mcfv_grouphint",
    optionBg = "mcfv_opt",
    optionThumb = "mcfv_optthumb",
    optionTitle = "mcfv_opttitle",
    optionDesc = "mcfv_optdesc",
    optionCount = "mcfv_optcount",
    optionPill = "mcfv_optpill",
    optionMark = "mcfv_optmark",
    detailWidget = "mcfv_dtl",
    detailFooter = "mcfv_dtlf",
    pageDot = "mcfv_dot",
    pagerPrev = "mcf_vote_prev",
    pagerNext = "mcf_vote_next",
}