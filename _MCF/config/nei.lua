--  NEI 界面几何（单位：屏幕像素，已含 2 倍缩放）
--  这是"唯一真源"：界面拼装与效果图都以这组数字为准。
--  只允许 KEY = 整数 / 字符串 / 一维表 这三种写法，方便 Python 用受限语法解析。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.NEI = {
--  总布局
    scale = 2,             -- 贴图预放大倍数（manifest.scale 与此一致）
    margin = 12,           -- 面板右缘到屏幕右边缘
    top = 50,              -- 面板顶部 y
    gap = 8,               -- 左右两栏间距
--  左栏：配方书
    bookW = 352,
    bookH = 424,
    tabBarH = 56,          -- 标签栏总高（含压进面板的 tabDown）
    tabW = 56,
    tabGap = 2,
    tabDown = 4,           -- tab 底部压进面板的像素
    tabIcon = 32,
    titleBarH = 40,
    titleLeft = 12,
    titleGap = 6,
--  左栏：配方卡片
    cardX = 8,
    cardY = 48,            -- 第一张卡相对面板顶
    cardW = 336,
    cardH = 152,
    cardGap = 8,
    cardRows = 2,          -- 每页卡片数
    cardHeadH = 26,        -- 卡片顶部产物名一行
--  卡片内：合成 3x3 / 熔炼 输入+燃料
    ingX = 12,
    ingY = 36,
    ingStep = 36,
    ingCells = 3,
    arrowX = 128,
    arrowY = 72,
    arrowW = 44,
    arrowH = 32,
    outX = 188,
    outY = 62,
    outPx = 52,
    flameX = 132,
    flameY = 36,
    flamePx = 28,
--  右栏：物品列表
    listW = 376,
    listH = 424,
    listTitleH = 40,
    listPadX = 8,
    listPadY = 8,
    listCols = 9,
    listRows = 8,
    slotPx = 36,
    iconSize = 32,
    scrollW = 28,
    scrollX = 340,
    scrollY = 46,
    scrollH = 292,
--  右栏：底部搜索条
    searchX = 8,
    searchH = 44,
    searchBottom = 8,
--  翻页
    pageBtnW = 40,
    pageBtnH = 40,
    maxCardsPerPage = 96,
--  z 层（都为正数：负 z 会掉到世界层被地形挡住）
    zShade = 1,
    zPanel = 10,
    zCard = 12,
    zTab = 11,
    zSlot = 13,
    zIcon = 14,
    zText = 15,
    zHover = 16,
    zScroll = 16,
    zTip = 90,
}
