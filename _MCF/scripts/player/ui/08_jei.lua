-- 08_jei.lua —— 右侧物品列表 + 配方查看（扁平版）
-- 形态：屏幕最右边一列。底板是一层半透明遮罩（MASK），里面每一格都垫一张
-- 格子底贴图（ui/jei/slot_2x.png），物品视图 9x8 格、配方视图 3x3 材料格 +
-- 一格产物，全部是 MASK 的子控件 —— 底板的子控件才会画在底板之上，
-- 所以文字/图标不再被遮罩蒙成灰色。
-- 交互（普通模式）：
-- · 左键点物品 -> 切到"配方"视图（这条物品怎么做 / 用来做什么）
-- · 右键或点左上「返回」-> 回到物品列表
-- · 滚轮 -> 两个视图都翻页
-- 交互（作弊模式：**Ctrl+J 开关**，每局默认关；权限见 JEI.CheatAllowed——
-- 单人和沙盒模式，或装了 cheatMod 模组）：
-- · 左键点物品 / 配方格 -> 拿 1 个；Shift+左键 -> 拿一组（按物品堆叠上限）
-- · 右键点物品 / 配方格 -> 打开该物品的配方视图；配方页右键空白处 -> 回列表
-- · 滚轮 / 「返回」 -> 同普通模式
-- 对外（只有这三个被别的文件调用）：
-- JEI.OnFrame(timeDelta) -- 05_skins 每显示帧
-- JEI.HandleMouse(key, down, shift) -- 06_lifecycle 鼠标
-- JEI.HandleWheel(up) -- 06_lifecycle 滚轮
local __MCF_SCOPE = MCFModules.inventory_ui
local UI = __MCF_SCOPE.UI
local P = __MCF_SCOPE.P
local JEI = {}
__MCF_SCOPE.JEI = JEI
UI.JEI = JEI
local PFX = "MCFP_NEI_"
JEI.MASK = PFX .. "MASK"
JEI.TITLE = PFX .. "TITLE"
-- 页脚（页码 / 翻页箭头）已整块移除：列表逐行滚动由滚轮驱动，
-- 面板底边改用 padX 做留白，不再单独占一条页脚高度
JEI.HL = PFX .. "HL"
JEI.SEL = PFX .. "SEL"
JEI.ITEM = PFX .. "ITEM_"      -- + 序号
JEI.BACK = PFX .. "BACK"
JEI.RTITLE = PFX .. "RTITLE"
JEI.RB = PFX .. "RB_"          -- 配方格图标 _块_格
JEI.RC = PFX .. "RC_"          -- 配方格数量 _块_格
JEI.RO = PFX .. "RO_"          -- 产物图标 _块
JEI.ROC = PFX .. "ROC_"        -- 产物数量 _块
JEI.RARROW = PFX .. "RAR_"     -- 产物箭头 _块
JEI.RL = PFX .. "RL_"          -- 产物名 _块
JEI.RS = PFX .. "RS_"          -- 材料一行 _块
JEI.SLOT = PFX .. "SLOT_"      -- 物品格底 _序号
JEI.RSB = PFX .. "RSB_"        -- 配方格底 _块_格
JEI.ROSB = PFX .. "ROSB_"      -- 产物格底 _块
JEI.RFLAME = PFX .. "RFLAME_"  -- 熔炼火焰 _块
JEI.TIP = PFX .. "TIP"
-- 子控件名统一由 TipRender 按 "前缀 + TITLE/ID/LINE_n/BD_n" 生成，
local STYLE_TITLE = "Normal"
-- 小字统一用 "Normal"：中文在 dnk 字体里一定有字形，"Fine"（tips 字体）对
-- 中文没有字形时整行会变成空白（面板上表现为"只有图标没有字"）。
-- 想换回小字号：把这里改成 "Fine"，并同步 config/jei.lua 的 tipBodyStyle。
local STYLE_SMALL = "Normal"
-- 几何 -----------------------------------------------------------------------
JEI.DEFAULTS = {
    enabled = true,
    tooltips = true,
    debug = false,
    showEnchBooks = false, -- 物品列表是否收录附魔书（ench_book_*）
    glint = false, -- 物品列表格子的附魔闪光遮罩开关
    -- 作弊模式三件套（config/jei.lua 可覆盖）：初始开关 / 允许的模式 / 解锁模组。
    -- 生效 = 开关打开（游戏内 Ctrl+J 切换，每局开局重置回这里的值）**且**
    -- "当前模式在 cheatModes 里，或装了 cheatMod 指定的模组"。
    -- 需求：不是默认开启 —— 这里给 false，进局后按 Ctrl+J 打开。
    cheat = false,
    cheatModes = { "Skirmish", "Sandbox" },
    cheatMod = "3776674378",
    margin = 12,      -- 面板右缘到屏幕右边缘
    top = 60,         -- 面板顶部 y（与背包面板同高）
    cols = 9,
    rows = 8,
    cell = 36,        -- 格子步长
    icon = 32,        -- 图标边长
    padX = 6,
    titleH = 26,
    recipeRows = 2,   -- 配方视图每页几条
    blockH = 130,     -- 一条配方的竖直高度
    maskColour = { 18, 20, 24, 168 },
    hoverColour = { 255, 255, 255, 42 },
    selColour = { 96, 168, 255, 96 },
    textColour = { 232, 234, 240, 255 },
    dimColour = { 168, 172, 182, 255 },
    -- 格子底：ui/jei/slot_2x.png 就是 36x36 的原版格子（面 139 灰 / 描边 55 深灰 /
    -- 底右 255 白高光），与 cell 尺寸相同，换分辨率不用缩放。染色是**乘法**：
    -- 面 = tint*0.545、高光边 = tint、阴影边 = tint*0.216。
    -- 这组值让面压到 ~96 灰、边线 ~176 灰：在 18/20/24 的暗面板上刚好"看得见格子、
    -- 又不盖住图标"；嫌亮就把三个数一起调小，嫌闷就调大（只改 config/jei.lua 即可）。
    -- 第 4 个数（alpha）留 255：面板本身是半透明的，格子底再透一层就会跟着背后的
    -- 地形忽明忽暗，整块网格看着花；给 255 才是一块稳定的格子。
    slotSprite = "MCFP_JEI_SLOT",
    slotTint = { 176, 180, 192, 255 },
    slotCountColour = { 226, 226, 232, 255 },
    -- 熔炼（熔炉）配方的火焰标记：ui/nei/icons/flame.png 是 28x28 的原版火苗。
    -- 熔炼配方不走 3x3 合成格，而是"输入格在上、火苗在中、燃料格在下"的竖排，
    -- 一眼就能和合成台配方区分开。
    flameSprite = "MCFP_JEI_FLAME",
    flamePx = 28,
    smeltTag = "熔炼",
}
function JEI.ApplySettings()
    local s = {}
    for k, v in pairs(JEI.DEFAULTS) do s[k] = v end
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.JEI
    end
    if type(cfg) == "table" then
        for k, v in pairs(cfg) do
            if v ~= nil then s[k] = v end
        end
    end
    JEI.settings = s
    JEI.m = nil
    return s
end
function JEI.M()
    if type(JEI.m) == "table" then return JEI.m end
    local s = JEI.settings or JEI.ApplySettings()
    local m = {}
    for k, v in pairs(JEI.DEFAULTS) do m[k] = v end
    for k, v in pairs(s) do
        if type(v) == "number" then m[k] = v end
    end
    m.cols = math.max(3, math.min(16, math.floor(m.cols)))
    m.rows = math.max(2, math.min(12, math.floor(m.rows)))
    m.pageSize = m.cols * m.rows
    m.width = m.cols * m.cell + m.padX * 2
-- 高度 = 标题栏 + 物品格 + 底部留白（和左右留白同宽，面板底边不贴格）
    m.height = m.titleH + m.rows * m.cell + m.padX
-- 配方视图的几何全部由这里派生：建控件 / 重铺 / 命中判定三处共用同一组数，
-- 改一次就不会出现"看得见的格子"和"点得到的格子"错位。
-- 配方格与物品格同尺寸（cell / icon），观感统一；3 格材料 + 箭头 + 1 格产物。
    m.rstep = m.cell
    m.ricon = m.icon
    m.rax = m.padX + 3 * m.rstep + 4      -- 箭头 ">" 的 x
    m.rox = m.rax + 18                    -- 产物图标的 x
    m.rosx = m.rox - 2                    -- 产物格子底的 x（图标居中）
-- 产物格的 y（相对 by）：压在第 2 行上 —— 合成台 3x3 的产物在"中行右侧"、
-- 熔炉的产物在"火焰那一行右侧"，两种布局对得上同一行，所以共用一个值。
    m.rosy = m.rstep
-- 熔炼配方是竖排的熔炉布局：输入格在 3x3 的中上（第 2 格）、火苗在正中心（第 5 格）、
-- 燃料格在中下（第 8 格）。和合成台的"左上角起铺"完全不同，肉眼就能分辨。
    m.flamePx = math.max(16, math.min(m.rstep - 6, math.floor(tonumber(m.flamePx) or 28)))
    m.rcx = m.padX + m.rstep              -- 熔炼列（中列）的 x
    m.rfcol = math.floor((m.rstep - m.flamePx) / 2)
    m.rflx = m.rcx + m.rfcol              -- 火苗 x（中列居中）
    m.rfly = m.rstep + m.rfcol            -- 火苗 y（相对 by，第二行居中）
    JEI.m = m
    return m
end
-- 基础工具 -------------------------------------------------------------------
local function AnchorTL()
    local a = __MCF_SCOPE.ANCHORS
    return (type(a) == "table" and a.top_left) or 0
end
-- 父控件分配 ---------------------------------------------------------------
-- 面板里的所有东西（格子底 / 图标 / 文字 / 高亮）都挂在底板 JEI.MASK 下面：
-- 引擎里根节点上的文本和半透明底板同层时会被底板整块盖住，表现就是"字蒙了
-- 一层灰、看不清"；挂成底板的子控件才会画在底板之上。
-- 底板自己、以及提示框底板始终在根节点上，所以这两个名字例外。
local function Par()
    if JEI.__panel == true then return JEI.MASK end
    return ""
end
local function ParentFor(name)
    if name == JEI.MASK or name == JEI.TIP then return "" end
    return Par()
end
local function Exists(name)
    if type(ControlExists) ~= "function" then return false end
    return ControlExists(ParentFor(name), name) == true
end
local function Del(name)
    local p = ParentFor(name)
    __MCF_SCOPE.DeleteOne(p, name)
-- 孤儿，下一次 Add 静默失败（表现为"控件再也不出现"）。
    if p ~= "" then __MCF_SCOPE.DeleteOne("", name) end
end
local function ShowCtl(name, on)
    if type(ShowControl) ~= "function" then return end
    MCF_Invoke(ShowControl, ParentFor(name), name, on == true)
end
local function SetText(name, text)
    if type(SetControlText) ~= "function" then return end
    MCF_Invoke(SetControlText, ParentFor(name), name, tostring(text or ""))
end
local function SetSprite(name, sprite)
    if sprite == nil then return end
    if type(SetControlSpriteByParent) == "function" then
        local ok, ret = MCF_Invoke(SetControlSpriteByParent, ParentFor(name), name, sprite)
        if ok == true and ret ~= false then return true end
    end
    if type(SetControlSprite) == "function" then
        local ok, ret = MCF_Invoke(SetControlSprite, name, sprite)
        return ok == true and ret ~= false
    end
    return false
end
-- 坐标：面板内的控件一律用**底板局部坐标**（底板自己钉在右缘，子控件跟着走，
-- 改分辨率不漂）；底板本身仍用屏幕绝对坐标，它的 x 由 ScreenX 的布局脚本算。
local function SetPos(name, x, y, z)
    if type(SetControlRelativePos) ~= "function" then return end
    MCF_Invoke(SetControlRelativePos, ParentFor(name), name, { x = x, y = y, z = z })
end
local function SetSize(name, w, h, z)
    if type(SetControlSize) ~= "function" then return end
    MCF_Invoke(SetControlSize, ParentFor(name), name, { x = w, y = h, z = z or 0 })
end
local function SetColour(name, colour)
    if type(colour) ~= "table" then return end
    __MCF_SCOPE.SetColour(ParentFor(name), name, colour)
end
local function AddSprite(name, sprite, x, y, w, h, z)
    if type(AddSpriteControl) ~= "function" then return false end
    local ok, ret = MCF_Invoke(AddSpriteControl, Par(), name, sprite, AnchorTL(),
        { x = w, y = h, z = z }, { x = x, y = y, z = z }, false)
    return ok == true and ret ~= false
end
-- 格子底：贴图 + 染色。z 统一压在图标下面（图标 4 / 文字 5 / 高亮 3 / 格子 2），
-- 所以底、图标、数量三者叠在同一个格子上也不会互相盖住。
local function AddSlot(name, sprite, x, y, w, h, z, colour)
    if sprite == nil or sprite == "" then return false end
    if not AddSprite(name, sprite, x, y, w, h, z or 2) then return false end
    SetColour(name, colour)
    return true
end
local function AddText(name, text, x, y, z, style)
    if type(AddTextControl) ~= "function" then return false end
    local ok, ret = MCF_Invoke(AddTextControl, Par(), name, tostring(text or ""),
        AnchorTL(), { x = x, y = y, z = z }, false, style or STYLE_SMALL)
    return ok == true and ret ~= false
end
-- 贴右：控件的 x 由布局脚本 "ScreenW-<d>" 交给引擎算，改分辨率不漂
local function ScreenX(name, m, rx)
    if type(SetControlLayoutX) ~= "function" then return end
    local d = (m.margin + m.width) - (tonumber(rx) or 0)
    MCF_Invoke(SetControlLayoutX, "", name, string.format("ScreenW-%.1f", d))
    if type(EvaluateLayoutScript) == "function" then
        MCF_Invoke(EvaluateLayoutScript, "", name, true)
    end
end
-- 纯色底：优先用背包那张 1x1 白贴图，缺了退回万能格纹
-- pinRight=false 时不挂 "ScreenW-…" 布局脚本（提示框要跟着鼠标走，不能被钉在右边缘）
-- 面板内的控件（JEI.__panel == true）坐标是底板局部坐标，也就不用再钉右 ——
-- 底板自己钉在右缘，子控件跟着它走。
local FLAT_SPRITES = { "MCFP_TIP_SOLID", "MCF_GRID_TEX" }
local function AddFlat(name, m, rx, ry, w, h, z, colour, pinRight)
    local px, py = (JEI.baseX or 0) + rx, m.top + ry
    if JEI.__panel == true then
        px, py, pinRight = rx, ry, false
    end
    for i = 1, #FLAT_SPRITES do
        if AddSprite(name, FLAT_SPRITES[i], px, py, w, h, z) then
            SetColour(name, colour)
            if pinRight ~= false then ScreenX(name, m, rx) end
            return true
        end
    end
    return false
end
-- 文字挂到指定父控件下。提示框的标题 / 说明行**必须**挂在底板下面：
-- 引擎里根节点的文本和底板同层时会被底板整块盖住，表现就是"空白黑方块"。
local function AddTextIn(parent, name, text, x, y, z, style)
    if type(AddTextControl) ~= "function" then return false end
    local ok, ret = MCF_Invoke(AddTextControl, parent, name, tostring(text or ""),
        AnchorTL(), { x = x, y = y, z = z }, false, style or STYLE_SMALL)
    return ok == true and ret ~= false
end
local function MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if ok and type(pos) == "table" then return tonumber(pos.x), tonumber(pos.y) end
    return nil, nil
end
-- ★ 只落盘（SubLogFile，见 ui/01_layout.lua）：NEI 面板每帧重建，
-- 这些几何诊断走裸 Log 会刷控制台。
local function LogLine(msg)
    local text = "NEI: " .. tostring(msg)
    if type(__MCF_SCOPE.SubLogFile) == "function" then
        __MCF_SCOPE.SubLogFile(text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.Players] ", text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] " .. text)
    end
end
function JEI.ScreenW()
    local fn = __MCF_SCOPE.ScreenSize
    if type(fn) == "function" then
        local ok, w = MCF_Invoke(fn)
        if ok and type(w) == "number" and w > 200 then return w end
    end
    local s = UI.settings or {}
    return tonumber(s.screenWidth) or 1920
end
-- 面板真实左沿：遮罩是贴右的，回读它的绝对坐标比推算屏幕宽可靠得多
-- （工作台 / 箱子打开时背包的屏幕探针可能不在，ScreenW 会退回配置值）
local function ReadBaseX()
    if type(GetControlAbsolutePos) ~= "function" then return nil end
    local ok, pos = MCF_Invoke(GetControlAbsolutePos, "", JEI.MASK)
    if ok and type(pos) == "table" and type(pos.x) == "number" and pos.x > 0 then
        return pos.x
    end
    return nil
end
function JEI.Lang(zh, en)
    if MCFPlayers ~= nil and type(MCFPlayers.LangPick) == "function" then
        return MCFPlayers.LangPick(zh, en)
    end
    return zh
end
-- 排序 -----------------------------------------------------------------------
-- 列表按用途分组，顺序固定（用户指定）：
-- 方块(岩石/泥土 -> 木材 -> 矿石 -> 金属块) -> 功能方块(工作台/箱子/熔炉)
-- -> 护甲 -> 剑 -> 工具(镐 -> 斧 -> 锹 -> 锄) -> 弓 -> 其它武器 -> 弹药
-- -> 食物 -> 材料(锭/粒/宝石)
-- 分组只看物品定义里的字段（物品系统里都有），不看名字，避免翻译/命名差异。
-- 拆分加载器：08_jei_*.lua 子文件按序加载（data → frame）
-- 原 08_jei.lua 其余部分已拆入同目录 08_jei_*.lua；共享局部变量经 E 表注入。
local E = {}
E.__MCF_SCOPE = __MCF_SCOPE
E.UI = UI
E.P = P
E.JEI = JEI
E.PFX = PFX
E.STYLE_TITLE = STYLE_TITLE
E.STYLE_SMALL = STYLE_SMALL
E.Exists = Exists
E.Del = Del
E.ShowCtl = ShowCtl
E.SetText = SetText
E.SetSprite = SetSprite
E.SetPos = SetPos
E.SetColour = SetColour
E.AddSprite = AddSprite
E.AddSlot = AddSlot
E.AddText = AddText
E.AddFlat = AddFlat
E.MousePos = MousePos
E.LogLine = LogLine
E.ReadBaseX = ReadBaseX
local stationParts = {
    "08_jei_data.lua",
    "08_jei_view.lua",
    "08_jei_tip.lua",
    "08_jei_frame.lua",
}
for i = 1, #stationParts do
    MCF_JEI_ENV = E  -- 全局交接：dofile 返回值不可靠，子文件从这里拿 E
    MCF_SID.Load("scripts/player/ui/" .. stationParts[i])
    MCF_JEI_ENV = nil
end
