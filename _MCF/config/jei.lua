-- NEI（右侧物品列表 + 配方书）界面配置
-- 读取方：_MCF/scripts/player/ui/08_jei.lua 的 JEI.ApplySettings()，
-- 它会用 MCFActors.Settings.JEI 覆盖自身 DEFAULTS；这里只列常用的几项。
-- 几何相关的键必须是**数字**（M() 只接受数字），颜色 / 样式键走 ApplySettings。
-- 坐标单位都是屏幕像素；面板位置由 "ScreenW-…" 布局脚本钉住，改窗口不漂。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.JEI = {
    enabled = true, -- 总开关：false = 完全不出现
    tooltips = true, -- 悬停显示物品名 + 说明
    debug = false, -- 诊断日志：物品 / 配方数量、点击结果、提示框构建失败
    showEnchBooks = false, -- 物品列表是否收录附魔书（ench_book_*）
    glint = false, -- 物品列表格子的附魔闪光遮罩开关
-- 作弊模式：开着的时候 JEI 变成"点击取物"——左键拿 1 个、Shift+左键拿一组、
-- 右键物品看配方表。游戏内按 **Ctrl+J** 切换开/关，每局开局重置回这里的值；
-- 权限条件 = 当前模式在 cheatModes 名单里（单人/沙盒），**或**装了 cheatMod
-- 指定的模组（任何模式，含多人）。权限不满足时按键只弹拒绝提示。
    cheat = false, -- 每局初始状态（需求：不是默认开启；想开局即开改成 true）
    cheatModes = { "Skirmish", "Sandbox" }, -- 允许作弊的游戏模式（GetGameMode 的返回值）
    cheatMod = "3776674378", -- 装了这个工坊模组也允许作弊（和开局 Bonus 包同一个模组）
-- 位置与尺寸
    margin = 12, -- 面板右缘到屏幕右边缘
    top = 50, -- 面板顶部 y（与背包面板同高）
    cols = 9, -- 每行物品格数
    rows = 14, -- 每页行数（9x14 = 126 个/页）
    cell = 36, -- 格子步长
    icon = 32, -- 图标边长
    padX = 6, -- 面板内左右留白（底边留白与之同宽）
    titleH = 26, -- 标题栏高度
-- 底部页码栏 / 翻页箭头已移除：面板高度不再加页脚高度，翻页只用滚轮
    recipeRows = 3, -- 配方视图每页显示几条
    blockH = 130, -- 一条配方的竖直高度
-- 配色（RGBA，A 越大越不透明）
    maskColour = { 18, 20, 24, 168 }, -- 面板底色（半透明遮罩）
    hoverColour = { 255, 255, 255, 42 }, -- 悬停高亮
    selColour = { 96, 168, 255, 96 }, -- 选中格高亮
    textColour = { 232, 234, 240, 255 }, -- 标题 / 数量
    dimColour = { 168, 172, 182, 255 }, -- 配方箭头 / 材料文字
-- 格子底（面板里每一格垫的那张底图）
-- slotSprite：db/sprites.lua 里注册的贴图名，实际文件是 ui/jei/slot_2x.png
-- （36x36，与 cell 同尺寸；面 139 灰、阴影边 55、高光边 255）。
-- slotTint：**乘法**染色 —— 面 = tint*0.545、高光边 = tint、阴影边 = tint*0.216。
-- 想让格子在暗面板上更清楚就整体调大，想更含蓄就调小（四元组最后一位是不透明度）。
-- 不透明度给满 255：面板本身是半透明的，格子底再透一层会跟着背后的地形忽明忽暗。
    slotSprite = "MCFP_JEI_SLOT",
    slotTint = { 176, 180, 192, 255 }, -- 面≈96 灰 / 边线≈176 灰
    slotCountColour = { 226, 226, 232, 255 }, -- 格子右下角数量文字
-- 提示框
-- tipTitleStyle / tipBodyStyle：可选 "Normal" / "Heading" / "Fine"。
-- 默认 "Normal"：中文在 dnk 字体里一定有字形；"Fine"（tips 字体）对中文
-- 没有字形时会退化成"有黑框、没文字"，别随便换回去。
    tipTitleStyle = "Normal",
    tipBodyStyle = "Normal",
    tipBgColour = { 8, 9, 12, 235 },
-- zBase / screenWidth / screenHeight / pageKey）已经不用了，留着也不会报错。
    }
