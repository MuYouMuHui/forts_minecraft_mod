-- 87_ench.lua —— 附魔台 / 铁砧接入本框架。
-- 交互（光标拿放 / Shift / 拖动 / 双击 / 数字键 / Q / 悬停白框 / 提示框 / 关闭归还）
-- 全部复用 70_cursor、80_clickdrop、05_shoptip 的那一份实现；
-- 本文件只回答三件事：这一格是什么、怎么读写、怎么画。
-- 坐标口径与箱子 / 熔炉 / 酿造台一致：一律写**原版容器像素**，绘制时统一 ×2。
local E = MCF_STATION_ENV
local ANCHOR_BR = E.ANCHOR_BR
local ANCHOR_TL = E.ANCHOR_TL
local B = E.B
local COL_BAD = E.COL_BAD
local COL_BAD_DARK = E.COL_BAD_DARK
local COL_DARK = E.COL_DARK
local COL_NO = E.COL_NO
local COL_OK_DARK = E.COL_OK_DARK
local COL_TEXT = E.COL_TEXT
local COL_WHITE = E.COL_WHITE
local DeleteOne = E.DeleteOne
local EMPTY_SPRITE = E.EMPTY_SPRITE
local HasControl = E.HasControl
local LangPick = E.LangPick
local MakeColour = E.MakeColour
-- 附魔名的两档文字色，照原版附魔台的口径：
-- 买得起 = 纯白；买不起 = 深褐（MC 的 0x685E4A，深色底上偏暗、一眼能看出"点不了"）
local COL_ENCH_ON = E.COL_WHITE
local COL_ENCH_OFF = MakeColour(104, 94, 74, 255)
-- 符文恒为深褐（原版附魔台的口径）：浅褐底上符文本来就是暗色刻痕，
-- 不随"买不买得起"变化 —— 能不能点由按钮底色 + 可读名那一行表达。
local COL_RUNE = COL_ENCH_OFF
local MaxStackFor = E.MaxStackFor
local ResetSetterCache = E.ResetSetterCache
local ST = E.ST
local STLog = E.STLog
local SetColour = E.SetColour
local SetSize = E.SetSize
local SetSprite = E.SetSprite
-- ★ 必须从 E 取：SetUIStateOpen 是站台框架自己的封装（00_uikit），不是引擎全局。
--   以前这里裸写了 SetUIStateOpen(...)，游戏里直接 attempt to call global 'SetUIStateOpen'
--   —— 面板建完就抛错，Refresh 永远不跑，于是三档只剩底图没有文字。
local SetUIStateOpen = E.SetUIStateOpen
local SetText = E.SetText
local Truncate = E.Truncate
local WithScreen = E.WithScreen
-- 晚绑定：80_clickdrop 比本文件晚加载，接口经 E 现取
local function CursorExchange(...) return E.CursorExchange(...) end
local function MoveContainerToBag(...) return E.MoveContainerToBag(...) end
-- 附魔闪光遮罩的子控件后缀（格图标名 + 后缀）：拆面板时要一起删掉
local GLINT_SUFFIX = "_GLINT"
-- 容器内遮罩与快捷栏同速：30 帧、每 0.1667 秒换一帧，一圈 5 秒
local GLINT_FRAMES = 30
local GLINT_HOLD = 10
-- 当前容器里正在显示的遮罩：facet -> { parent, series, sprite }
local glintState = {}
-- 容器遮罩自己的时间累计（秒），和 UI 的 60 帧口径换算，避免高刷屏越画越快
local glintClock = 0
-- 上一次墙钟读数（秒），用来算真实帧间隔
local glintReal = nil
-- 时间 -> 遮罩帧号；和 UI 的 GLINT_HOLD 同一口径（5 秒一圈）
local function GlintFrameIndex()
    local n = math.floor((glintClock * 60) / GLINT_HOLD) % GLINT_FRAMES
    return n + 1
end
-- 显示帧步长折算成秒：毫秒制分支除以 1000，异常值按 60fps 兜底
local function GlintStep(timeDelta)
    local dt = tonumber(timeDelta)  -- 显示帧步长（秒或毫秒）
    if dt == nil or dt ~= dt or dt <= 0 then return 1 / 60 end
    if dt > 1 then dt = dt / 1000 end
    if dt > 0.25 then return 1 / 60 end
    return dt
end
-- 遮罩秒时钟：墙钟差优先，拿不到或跳变过大时退回显示帧步长
local function GlintNow(timeDelta)
    local now = nil
    if type(GetRealTime) == "function" then now = tonumber(GetRealTime()) end
    local dt = nil
    if now ~= nil and now == now and glintReal ~= nil then dt = now - glintReal end
    if now ~= nil and now == now then glintReal = now end
    if dt == nil or dt ~= dt or dt <= 0 or dt > 0.25 then
        dt = GlintStep(timeDelta)
    end
    glintClock = glintClock + dt
    return glintClock
end
-- ===== 版面：原版容器图实测坐标（单位 = 原版像素，按当前缩放绘制）=====
-- 附魔台：物品格 / 青金石格在左侧，三档按钮在右侧，行首是等级符文凹槽
-- 铁砧：左格 / 右格 / 结果格一字排开，上方是名称框
local GEOM = {
    enchant_table = {
        bg = "MCFE_UI_ENCHANT_TABLE",
        -- 书本插图：原版附魔台方块上那本书，两种状态各一张（未放物品 / 放了物品）。
        -- cx = 两格物品槽的水平中心，top/bottom = 书名下方的上下边界（原版像素）
        book = { cx = 33, top = 13, bottom = 45, maxW = 58 },
        slots = {
            { key = "item", x = 15, y = 47 },
            { key = "lapis", x = 35, y = 47 },
        },
        -- 三档：整行 112 宽、19 高，浅顶边落在 y=14/33/52；行首 17x17 是等级图标
        buttons = { { x = 58, y = 14, w = 112, h = 19, lx = 60, ly = 15 },
            { x = 58, y = 33, w = 112, h = 19, lx = 60, ly = 34 },
            { x = 58, y = 52, w = 112, h = 19, lx = 60, ly = 53 } },
        -- 名称给行首等级符文留出四像素空隙。
        nameX = 22, nameY = 5,
    },
    anvil = {
        bg = "MCFE_UI_ANVIL",
        slots = {
            { key = "left", x = 27, y = 47 },
            { key = "right", x = 76, y = 47 },
            { key = "result", x = 134, y = 47 },
        },
        field = { x = 59, y = 20, w = 110, h = 16 },
    },
}
-- 面板下方的玩家物品栏：与箱子 / 熔炉 / 酿造台同一份坐标
local INV_ORIGIN = { x = 8, y = 84 }
local HOTBAR_ORIGIN = { x = 8, y = 142 }
local INV_COLS, INV_ROWS = 9, 3
local SLOT_STEP = 18
-- 控件名
local PREFIX = "MCFF_ENCH_"
local BG_CTL = PREFIX .. "BG"
local SLOT_PREFIX = PREFIX .. "ICON_"
local COUNT_SUFFIX = "_N"
local BAR_PREFIX = PREFIX .. "BAR_"
local BTN_PREFIX = PREFIX .. "BTN_"
local LV_PREFIX = PREFIX .. "LV_"
local NAME_SUFFIX = "_NAME"
local COST_SUFFIX = "_COST"
local FIELD_CTL = PREFIX .. "FIELD"
local FIELD_TXT = PREFIX .. "FIELDTXT"
local FIELD_ERR = PREFIX .. "FIELDERR"
local BOOK_IDLE_CTL = PREFIX .. "BOOKIDLE"
local BOOK_GRID_CTL = PREFIX .. "BOOKGRID"
-- 两张书本插图：未放物品 = 合着的书；放了物品 = 摊开、书页上是附魔符文格
local BOOK_SPRITES = {
    { ctl = BOOK_IDLE_CTL, sprite = "MCFE_UI_BOOK_IDLE", w = 77, h = 128 },
    { ctl = BOOK_GRID_CTL, sprite = "MCFE_UI_BOOK_GRID", w = 187, h = 128 },
}
local HINT_CTL = PREFIX .. "HINT"
local CLOSE_CTL = PREFIX .. "CLOSE"
-- 附魔台词条名：标准银河字母（SGA）逐字精灵控件名前缀。
-- 档位每行拆成上下两段：上面一行符文（深褐，原版观感），下面一行可读附魔名。
local SGA_PREFIX = PREFIX .. "SGA_"
local SGA_SPRITE = "MCFE_SGA_"
-- 字形贴图是 12x16 像素 = MC 字格 6x8 的 2 倍放大（本模组贴图统一按 2 倍画）。
-- 与等级符文同一口径：控件尺寸给**原版像素 × E.Unit**，不是贴图像素，
-- 这样换 UI 缩放时符文才跟着一起缩放。
local SGA_CELL_W, SGA_CELL_H = 6, 8
-- 字距就是 MC 的 6px：和 nameX / 按钮宽同一坐标系，摆放时统一乘 E.Unit。
local SGA_ADVANCE = SGA_CELL_W
-- 一行符文最多几个字：按钮宽 112、符文起点 nameX(22)、右留 6
local SGA_MAX_CHARS = 14
-- 上下两段的纵向排布（原版像素，相对行精灵左上角）：
-- 行高 19 要塞下 8px 的符文 + 一行小字，符文在上、可读名压在底部。
local SGA_RUNE_Y = 2
local NAME_TEXT_Y = 11
-- 可读附魔名那一行用 "Readout"（字号 8、无阴影）——比 "Normal"(12) 小一档，
-- 才能和 16px 的符文挤在同一行里而不压到外侧边框。
local NAME_TEXT_STYLE = "Readout"
-- 记录上限：按玩家分桶后每个方块可能有多份，设备被大量放置时不能无限增长
local MAX_RECORDS = 1024
local MAX_OFFERS = 3
-- 空书：附魔台可以把它做成附魔书（原版行为），和"装备分组"是两条不同的入口
local BOOK_ITEM = "book"
-- 结果提示：# 需要多少级
local function Geom()
    local g = GEOM[ST.enchKind or "enchant_table"]
    return g or GEOM.enchant_table
end
-- 屏幕矩形 -> 原版像素矩形的换算（×2 在这里统一做一次）
local function CellRect(gx, gy, w, h)
    return E.X + gx * E.Unit, E.Y + gy * E.Unit, (w or 16) * E.Unit, (h or 16) * E.Unit
end
-- 图标在格子里居中：原版 16x16 凹槽 -> 32x32 图标，四周各留 0
local function IconRect(gx, gy)
    return CellRect(gx, gy, 16, 16)
end
-- ===== 共同记录 =====
-- data.mcfEnchStation = { table = {["dim:pid:c:r"]=...}, anvil = {["dim:pid:c:r"]=...}, seeds = {["队伍"]=种子} }
-- 台面按玩家分桶：同一方块上每名玩家各有一份，互不覆盖；键用字符串避免存档把数字键变成浮点。
local function KeyOf(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return nil end
    return tostring(math.floor(c)) .. ":" .. tostring(math.floor(r))
end
local function stationKey(c, row, dim, pid)
    local key = KeyOf(c, row)
    if not key then return nil end
    local owner = tonumber(pid)
    if owner ~= nil then key = tostring(math.floor(owner)) .. ":" .. key end
    return dim and dim > 0 and (dim .. ":" .. key) or key
end
ST.KeyOf = ST.KeyOf or KeyOf
local function Root(create)
    if type(data) ~= "table" then return nil end
    local root = data.mcfEnchStation
    if type(root) ~= "table" then
        if create ~= true then return nil end
        root = { table = {}, anvil = {}, seq = 0, seeds = {} }
        data.mcfEnchStation = root
    end
    if type(root.table) ~= "table" then root.table = {} end
    if type(root.anvil) ~= "table" then root.anvil = {} end
    if type(root.seq) ~= "number" then root.seq = 0 end
    -- 玩家种子不随台面记录一起删：关面板 / 挖方块只清 table / anvil
    if type(root.seeds) ~= "table" then root.seeds = {} end
    return root
end
local function CountOf(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end
-- 取记录（create 时新建）；附魔台带 lapis / shelves / offers / serial，铁砧带 left / right
function ST.EnchRecord(create, pid)
    if ST.cell == nil then return nil end
    local owner = tonumber(pid or ST.pid)
    if owner == nil or owner <= 0 then return nil end
    local key = stationKey(ST.cell.col, ST.cell.row, ST.enchDim, owner)
    if key == nil then return nil end
    local root = Root(create)
    if root == nil then return nil end
    local field = (ST.enchKind == "anvil") and "anvil" or "table"
    local rec = root[field][key]
    if type(rec) == "table" then return rec end
-- 旧存档只有按方块共享的记录：先只读借给当前玩家看，第一条事务由房主收编到其名下
    local legacyKey = KeyOf(ST.cell.col, ST.cell.row)
    local legacy = legacyKey and root[field][legacyKey] or nil
    if type(legacy) == "table" and legacy.owner == nil then return legacy end
    if create ~= true then return nil end
    if CountOf(root[field]) >= MAX_RECORDS then return nil end
    rec = { col = ST.cell.col, row = ST.cell.row, owner = owner, dim = ST.enchDim or 0 }
    if field == "table" then
        rec.serial = 0
        rec.lapis = 0
        rec.shelves = ST.EnchCountShelves(rec.col, rec.row)
    end
    root[field][key] = rec
    return rec
end
-- 界面读写走本机容器预测；共同记录只用于结算与对账。
function ST.EnchView(create)
    local C = MCFContainerSync
    if type(C) == "table" and type(C.Local) == "function" and ST.cell ~= nil then
        local kind = (ST.enchKind == "anvil") and "V" or "T"
        local ok, state = pcall(C.Local, kind, ST.cell.col, ST.cell.row, create)
        if ok and type(state) == "table" then return state end
    end
    return ST.EnchRecord(create)
end
-- ===== 词条与堆叠 =====
local function PackEnch(ench)
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Pack) ~= "function" then return "" end
    return MCF_ENCH.Pack(ench) or ""
end
local function UnpackEnch(text)
    if type(MCF_ENCH) ~= "table" then return nil end
    if type(text) == "table" then
        if next(text) == nil then return nil end
        return MCF_ENCH.Clone(text)
    end
    if type(MCF_ENCH.Unpack) ~= "function" then return nil end
    if type(text) ~= "string" or text == "" then return nil end
    return MCF_ENCH.Unpack(text)
end
ST.EnchUnpackEnch = UnpackEnch
-- 条目序列化：item|count|dur|ench（空格返回空串），与其它容器同一格式
local function PackStack(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" or stack.item == "" then
        return ""
    end
    return table.concat({ stack.item, tostring(math.floor(tonumber(stack.count) or 1)),
        tostring(math.floor(tonumber(stack.dur) or 0)), PackEnch(stack.ench) }, "|")
end
ST.EnchPackStack = PackStack
local function UnpackStack(text)
    if type(text) ~= "string" or text == "" then return nil end
    local item, count, dur, ench = text:match("^([%w_]+)|(%d+)|(%d+)|(.*)$")
    if item == nil then return nil end
    local stack = { item = item, count = math.max(1, math.floor(tonumber(count) or 1)) }
    local d = tonumber(dur)
    if d ~= nil and d > 0 then stack.dur = math.floor(d) end
    local e = UnpackEnch(ench)
    if e ~= nil then stack.ench = e end
    return stack
end
ST.EnchUnpackStack = UnpackStack
local function StackCount(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return 0 end
    return math.max(0, math.floor(tonumber(stack.count) or 0))
end
-- ===== 设备参数 =====
-- 与 config 分开：这些是"原版规则"，不该被界面配置覆盖
local TABLE_RULES = {
    BookshelfRadius = 2,
    BookshelfCap = 15,
    -- 个人附魔种子：开局第一帧定，之后每次附魔成功换一枚
    Seed = { Enabled = true, Max = 2147483647 },
-- 三档从低到高：等级本身也随档位抬高（以前三档共用同一个等级公式，
-- 没书架时三行全是一级，"越高档越强"完全看不出来）。
-- 第 2 档 40% 再挂一条词条；第 3 档 80% 挂第二条、其中 35% 再挂第三条。
    Options = {
        { levels = 1, lapis = 1, scale = 0.30 },
        { levels = 2, lapis = 2, scale = 0.60, extraChance = 0.40 },
        { levels = 3, lapis = 3, scale = 1.00, extraChance = 0.80, extraChance2 = 0.35 },
    },
}
local ANVIL_RULES = {
    LevelsPerEnchantLevel = 1,
    LevelsPerBook = 1,
    LevelsPerRepair = 2,
    RepairPerMaterial = 0.25,
    MaxLevels = 39,
}
-- 附魔拓展的 config/enchants.lua 若已装载，用它的值（保持单一真源）
local enchantRules, nextRulesFrame
local function Rules()
    local cfg = enchantRules or _G.MCF_ENCHANT_CONFIG
    if type(cfg) ~= "table" then return TABLE_RULES, ANVIL_RULES end
    local t = (type(cfg.Table) == "table") and cfg.Table or TABLE_RULES
    local a = (type(cfg.Anvil) == "table") and cfg.Anvil or ANVIL_RULES
    return t, a
end
-- 书架计数：切比雪夫半径内的 bookshelf 数（不含台子自身格）
function ST.EnchCountShelves(col, row)
    local t = Rules()
    local radius = math.floor(tonumber(t.BookshelfRadius) or 2)
    local cap = math.floor(tonumber(t.BookshelfCap) or 15)
    local n = 0
    local dc, dr
    for dc = -radius, radius do
        for dr = -radius, radius do
            if not (dc == 0 and dr == 0) then
                if B.BlockAt(col + dc, row + dr) == "bookshelf" then
                    n = n + 1
                    if n >= cap then return cap end
                end
            end
        end
    end
    return n
end
local function Candidates(item, ench)
    local out = {}
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Defs) ~= "table" then return out end
    local id
-- 空书不套装备分组：任何词条都能做成附魔书（原版附魔台就是这么用的）
    if item == BOOK_ITEM then
        for id in MCF_SortedPairs(MCF_ENCH.Defs) do
            if type(ench) ~= "table" or ench[id] == nil then out[#out + 1] = id end
        end
        return out
    end
    for id in MCF_SortedPairs(MCF_ENCH.Defs) do
        if type(ench) ~= "table" or ench[id] == nil then
            local probe = {}
            probe[id] = 1
            if MCF_ENCH.Validate(item, probe) == true then out[#out + 1] = id end
        end
    end
    return out
end
-- 一条词条与已选集合是否互斥（锋利 / 亡灵杀手 / 节肢杀手同属 edged 之类）
local function ExclConflict(chosen, id)
    local defs = type(MCF_ENCH) == "table" and MCF_ENCH.Defs or nil
    if type(defs) ~= "table" then return false end
    local def = defs[id]
    local excl = type(def) == "table" and def.excl or nil
    if excl == nil then return false end
    local other
    for other in pairs(chosen) do
        local od = defs[other]
        if type(od) == "table" and od.excl == excl then return true end
    end
    return false
end
-- 一档的展示名：多个词条用 " + " 连起来（三档只显示名称，不放花费）
-- 按钮行只有 112 宽、文字从 x=20 起，全名放不下就收成 " … +N"，悬停提示仍给全名
local NAME_UNITS = 22
-- 估算显示宽度：CJK 记 2、ASCII 记 1（按引擎那套全角 8px / 半角 4px 折算）
local function TextUnits(text)
    local n = 0
    local i = 1
    while i <= #text do
        local b = string.byte(text, i)
        if b == nil then break end
        if b >= 240 then n = n + 2; i = i + 4
        elseif b >= 224 then n = n + 2; i = i + 3
        elseif b >= 192 then n = n + 2; i = i + 2
        else n = n + 1; i = i + 1 end
    end
    return n
end
-- 返回 短名, 全名
local function EnchText(tbl, mainId)
    local order = {}
    if mainId ~= nil and tbl[mainId] ~= nil then order[#order + 1] = mainId end
    for id in MCF_SortedPairs(tbl) do
        if id ~= mainId then order[#order + 1] = id end
    end
    local parts = {}
    local k
    for k = 1, #order do
        local line = MCF_ENCH.Line(order[k], tbl[order[k]])
        if type(line) == "string" and line ~= "" then parts[#parts + 1] = line end
    end
    if #parts == 0 then return nil, nil end
    local full = table.concat(parts, " + ")
    local shown = {}
    local used = 0
    for k = 1, #parts do
        local add = TextUnits(parts[k]) + ((k > 1) and 3 or 0)
        if k > 1 and used + add > NAME_UNITS then break end
        shown[#shown + 1] = parts[k]
        used = used + add
    end
    local short = table.concat(shown, " + ")
    local rest = #parts - #shown
    if rest > 0 then short = short .. " +" .. tostring(rest) end
    return short, full
end
-- 旧五参数调用使用调用者提供的种子复现历史档位。
local function legacyOfferRolls(item, shelves, serial, seed)
    local function hash(text, salt)
        local h = 2166136261
        for i = 1, #text do h = (h * 16777619 + string.byte(text, i) + salt) % 4294967296 end
        return math.floor(h)
    end
    local itemHash = hash(item, 0)
    local function draw(extra)
        if seed > 0 then return hash(seed .. "|" .. extra, itemHash) end
        return hash(item .. "|" .. extra, serial)
    end
    local values = {}
    for i = 1, MAX_OFFERS do
        values[#values + 1] = draw(shelves .. "|" .. i)
        values[#values + 1] = draw("x" .. i .. "|1")
        values[#values + 1] = draw("x" .. i .. "|2")
    end
    return values
end
-- 三档按已确认的物品、书架数和共同随机池样本生成。
function ST.EnchBuildOffers(item, ench, shelves, serial, seed, rolls)
    local out = {}
    local t = Rules()
    local options = type(t.Options) == "table" and t.Options or {}
    if type(item) ~= "string" or item == "" then return out end
    local isBook = (item == BOOK_ITEM)
    -- 已有词条的装备只能通过铁砧继续叠加。
    if not isBook then
        local have = UnpackEnch(ench)
        if have ~= nil then return out end
    end
    -- 没有任何装备分组的物品（木棍 / 泥土…）不该有候选：
    -- 它们本来也放不进物品格，这里再挡一道，避免被其它调用点直接问出结果。
    -- 空书是例外：它靠"做成附魔书"进场，本身没有分组。
    if not isBook and type(MCF_ENCH) == "table" and type(MCF_ENCH.GroupOf) == "function"
        and MCF_ENCH.GroupOf(item) == nil then
        return out
    end
    local list = Candidates(item, ench)
    if #list == 0 then return out end
    shelves = math.floor(tonumber(shelves) or 0)
    serial = math.floor(tonumber(serial) or 0)
    seed = math.floor(tonumber(seed) or 0)
    local legacy = rolls == nil
    if legacy then rolls = legacyOfferRolls(item, shelves, serial, seed) end
    if type(rolls) ~= "table" or #rolls < 9 then return out end
    local taken = {}
    local i
    for i = 1, MAX_OFFERS do
        local opt = options[i]
        if type(opt) == "table" then
            local base = rolls[(i - 1) * 3 + 1]
            local idx = (base % #list) + 1
            local guard = 0
            while taken[idx] == true and guard < #list do
                idx = (idx % #list) + 1
                guard = guard + 1
            end
            taken[idx] = true
            local id = list[idx]
            if id ~= nil then
                local maxLevel = MCF_ENCH.MaxLevel(id) or 1
                local scale = tonumber(opt.scale) or 0.3
                -- 书架越多出得越好；档位本身也加一级（第 3 档最高）
                -- 以前三档共用同一个公式，0 书架时三行全是一级，完全体现不出"越高档越强"
                local level = i + math.floor(shelves * scale * maxLevel / 15)
                if level > maxLevel then level = maxLevel end
                if level < 1 then level = 1 end
                local pack = { [id] = level }
                local chosen = { [id] = true }
                -- 第 2/3 档按概率多挂词条；书不做（一份附魔书只承载一条词条）
                if not isBook and #list > 1 then
                    local want = 0
                    local c1 = tonumber(opt.extraChance) or 0
                    local c2 = tonumber(opt.extraChance2) or 0
                    -- 每档占用固定的抽样位置。
                    if c1 > 0 and (rolls[(i - 1) * 3 + 2] % 1000) < c1 * 1000 then
                        want = 1
                    end
                    if want == 1 and c2 > 0
                        and (rolls[(i - 1) * 3 + 3] % 1000) < c2 * 1000 then
                        want = 2
                    end
                    local k
                    for k = 1, want do
                        local j = (base + k * 7) % #list + 1
                        local g2 = 0
                        while (chosen[list[j]] == true or ExclConflict(chosen, list[j])
                            or taken[j] == true) and g2 < #list do
                            j = j % #list + 1
                            g2 = g2 + 1
                        end
                        local xid = list[j]
                        if xid ~= nil and chosen[xid] ~= true and not ExclConflict(chosen, xid) then
                            local xmax = MCF_ENCH.MaxLevel(xid) or 1
                            local xlv = level - k
                            if xlv < 1 then xlv = 1 end
                            if xlv > xmax then xlv = xmax end
                            pack[xid] = xlv
                            chosen[xid] = true
                            taken[j] = true
                        end
                    end
                end
                -- 按钮与悬停只看主词条：追加词条要等附魔成功后才揭晓
                out[#out + 1] = {
                    id = id, level = level,
                    levels = math.floor(tonumber(opt.levels) or 1),
                    lapis = math.floor(tonumber(opt.lapis) or 1),
                    ench = pack,
                }
                if legacy then
                    local pick = out[#out]
                    pick.text, pick.full = EnchText({[id] = level}, id)
                end
            end
        end
    end
    return out
end
-- 词条合并：同 id 取高者；互斥组只留最强一条，平级按 id 升序（定序必须确定）
local function MergeEnch(base, add)
    base = UnpackEnch(base)
    add = UnpackEnch(add)
    local merged = {}
    local id, level
    for id, level in pairs(base or {}) do merged[id] = level end
    for id, level in pairs(add or {}) do
        local cur = merged[id]
        if cur == nil or level > cur then merged[id] = level end
    end
    local defs = (type(MCF_ENCH) == "table" and type(MCF_ENCH.Defs) == "table")
        and MCF_ENCH.Defs or {}
    local best = {}
    for id in pairs(merged) do
        local def = defs[id]
        if type(def) == "table" and def.excl ~= nil then
            local group = best[def.excl]
            if group == nil then
                best[def.excl] = id
            else
                local keep = merged[id] > merged[group]
                if merged[id] == merged[group] and id < group then keep = true end
                if keep then best[def.excl] = id end
            end
        end
    end
    local out = {}
    for id, level in pairs(merged) do
        local def = defs[id]
        local drop = false
        if type(def) == "table" and def.excl ~= nil and best[def.excl] ~= id then
            drop = true
        end
        if not drop then
            local maxLevel = tonumber(def and def.max) or level
            if level > maxLevel then level = maxLevel end
            out[id] = level
        end
    end
    -- 词条数上限 8：超出按等级降序截断，保证各端截断结果一致
    local list = {}
    for id, level in pairs(out) do list[#list + 1] = { id = id, level = level } end
    if #list > 8 then
        table.sort(list, function(a, b)
            if a.level ~= b.level then return a.level > b.level end
            return a.id < b.id
        end)
        local trimmed = {}
        local i
        for i = 1, 8 do trimmed[list[i].id] = list[i].level end
        out = trimmed
    end
    return out
end
-- 附魔书 id 拆解：ench_book_<词条>[_<等级>]
local function BookOf(item)
    if type(item) ~= "string" then return nil, nil end
    local id, lv = string.match(item, "^ench_book_(.+)_(%d+)$")
    if id ~= nil then return id, math.floor(tonumber(lv) or 1) end
    id = string.match(item, "^ench_book_(.+)$")
    if id ~= nil then return id, nil end
    return nil, nil
end
-- 反向：词条 + 等级 -> 附魔书物品 id。
-- 注册规则（_MCF_enchant/scripts/02_register.lua）是"满级那本不带等级后缀"，
-- 这里必须跟着同一条规则走，否则拼出 ench_book_sharpness_5 这种不存在的 id，
-- 放上去只会变成一个空图标。
local function BookItemOf(id, level)
    if type(id) ~= "string" or id == "" then return nil end
    local maxLevel = 1
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.MaxLevel) == "function" then
        maxLevel = MCF_ENCH.MaxLevel(id) or 1
    end
    local prefix = "ench_book_"
    local cfg = _G.MCF_ENCHANT_CONFIG
    if type(cfg) == "table" and type(cfg.BookItemPrefix) == "string" then
        prefix = cfg.BookItemPrefix
    end
    local lv = math.floor(tonumber(level) or 1)
    if lv < 1 then lv = 1 end
    if lv >= maxLevel then return prefix .. id end
    return prefix .. id .. "_" .. tostring(lv)
end
-- 词条隔离：书上的词条必须适配这件装备（护甲 / 工具 / 武器 等大类互不通融）。
-- 书类物品是通用载体，不参与分组校验 —— 附魔书之间仍按原样合并。
local function EnchFits(item, ench)
    if type(ench) ~= "table" or next(ench) == nil then return true end
    if item == BOOK_ITEM or BookOf(item) ~= nil then return true end
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Validate) ~= "function" then return false end
    return MCF_ENCH.Validate(item, ench) == true
end
-- 铁砧结果：{ item, count, dur, ench, levels } 或 nil（两格必须都有东西）
function ST.EnchAnvilResult(rec)
    if type(rec) ~= "table" then return nil end
    local left, right = rec.left, rec.right
    if type(left) ~= "table" or type(left.item) ~= "string" then return nil end
    if type(right) ~= "table" or type(right.item) ~= "string" then return nil end
    local leftEnch = UnpackEnch(left.ench)
    local rightEnch = UnpackEnch(right.ench)
    local _, a = Rules()
    local lvPerEnch = math.floor(tonumber(a.LevelsPerEnchantLevel) or 1)
    local lvPerBook = math.floor(tonumber(a.LevelsPerBook) or 1)
    local lvPerRepair = math.floor(tonumber(a.LevelsPerRepair) or 2)
    local maxLevels = math.floor(tonumber(a.MaxLevels) or 39)
    local result = { item = left.item, count = left.count or 1, dur = left.dur }
    local levels = 0
    local bookId, bookLv = BookOf(right.item)
    if bookId ~= nil then
        -- 右格是附魔书：把词条并到左格（按原版铁砧口径）
        local cap = MCF_ENCH.MaxLevel(bookId) or 1
        -- 满级书不带 _<n> 后缀，BookOf 给不出等级，必须用词条上限兜底
        local bookLevel = bookLv or cap
        local bookEnch = rightEnch
        if type(bookEnch) == "table" and tonumber(bookEnch[bookId]) ~= nil then
            bookLevel = math.max(bookLevel, math.floor(tonumber(bookEnch[bookId])))
        end
        local cur = (type(leftEnch) == "table" and tonumber(leftEnch[bookId])) or 0
        local target
        if cur <= 0 then target = bookLevel
        elseif bookLevel > cur then target = bookLevel
        elseif bookLevel == cur then target = cur + 1
        else target = cur end
        target = math.max(1, math.min(cap, target))
        local apply = {}
        apply[bookId] = target
        -- 隔离判定放在合并前：只有"这一本书的词条"适配这件装备才出货
        if not EnchFits(left.item, apply) then
            return { blocked = true, levels = 0 }
        end
        result.ench = MergeEnch(leftEnch, apply)
        levels = lvPerBook + target * lvPerEnch
    elseif right.item == left.item then
        -- 同物品：词条并集 + 耐久相加（超出上限按上限），再给一次修复加成
        result.ench = MergeEnch(leftEnch, rightEnch)
        local def = B.ItemDef and B.ItemDef(left.item) or nil
        local maxDur = type(def) == "table" and math.floor(tonumber(def.durability) or 0) or 0
        if maxDur <= 0 then maxDur = math.floor(tonumber(B.MaxDurOf(left.item)) or 0) end
        if maxDur > 0 then
            local dl = math.floor(tonumber(left.dur) or maxDur)
            local dr = math.floor(tonumber(right.dur) or maxDur)
            local per = tonumber(a.RepairPerMaterial) or 0.25
            result.dur = math.min(maxDur, dl + math.floor(maxDur * per) + math.floor(dr * 0.12))
        end
        levels = lvPerRepair
        local id
        for id in pairs(result.ench or {}) do levels = levels + lvPerEnch end
    else
        return nil
    end
    if not EnchFits(result.item, result.ench) then return { blocked = true, levels = 0 } end
    -- 纯修理保留无词条状态。
    if type(result.ench) == "table" and next(result.ench) == nil then result.ench = nil end
    if levels > maxLevels then levels = maxLevels end
    if levels < 1 then levels = 1 end
    result.levels = levels
    return result
end
-- ===== 格子读写 =====
-- 外来容器的格子键与箱子 / 熔炉同一个命名空间（bag<n> / chest<n> / furnace:<f>），
-- 附魔台 / 铁砧用自己的格名；SplitTargetByKey 认得这些键。
local ENCH_SLOT_PREFIX = "ench:"
function ST.EnchKeyOf(key)
    if type(key) ~= "string" then return nil end
    local body = string.match(key, "^ench:(.+)$")
    return body
end
-- 读一格：返回 { item, count, dur, ench } 或 nil
function ST.EnchSlotGet(key)
    local body = ST.EnchKeyOf(key) or key
    if type(body) ~= "string" then return nil end
    local rec = ST.EnchView(false)
    if type(rec) ~= "table" then return nil end
    if body == "item" then return rec.item end
    if body == "lapis" then
        local n = math.floor(tonumber(rec.lapis) or 0)
        if n <= 0 then return nil end
        return { item = "lapis_lazuli", count = n }
    end
    if body == "left" then return rec.left end
    if body == "right" then return rec.right end
    if body == "result" then return ST.EnchAnvilResult(rec) end
    return nil
end
-- 写一格：先写本机容器预测，物理帧随背包事务一起提交；共同记录在事务确认后更新。
function ST.EnchSlotSet(key, item, count, dur, ench)
    local body = ST.EnchKeyOf(key) or key
    if type(body) ~= "string" then return false end
    if body == "result" then return false end
-- 词条统一成"等级表"再放进记录：光标 / 背包 / 箱子带过来的可能是包串（"sharpness:1"），
-- 记录里混着两种形态会让 PackStack 打不回去（附魔物品一进台面就丢词条）。
    ench = UnpackEnch(ench)
    local stack = nil
    count = math.floor(tonumber(count) or 0)
    if type(item) == "string" and item ~= "" and count > 0 then
        stack = { item = item, count = count, dur = dur, ench = ench }
    end
    local rec = ST.EnchView(true)
    if type(rec) ~= "table" then return false end
    if body == "lapis" then rec.lapis = math.max(0, count); return true end
    if body == "item" or body == "left" or body == "right" then
        if body == "item" and (type(rec.item) ~= "table" or rec.item.item ~= (stack and stack.item))
            then rec.offers = nil end
        rec[body] = stack
        return true
    end
    return false
end
-- 能否放进这一格：附魔台物品格只收可附魔物品，青金石格只收青金石
function ST.EnchSlotAccepts(key, item)
    local body = ST.EnchKeyOf(key) or key
    if type(item) ~= "string" or item == "" then return false end
    if body == "lapis" then return item == "lapis_lazuli" end
    if body == "item" then
        -- 空书也收：附魔台本来就是"把书做成附魔书"的地方（原版行为）
        if item == BOOK_ITEM then return true end
        -- 其余只收"有装备分组的物品"：附魔书是产物，不该放进这里
        if type(MCF_ENCH) == "table" and type(MCF_ENCH.GroupOf) == "function" then
            return MCF_ENCH.GroupOf(item) ~= nil
        end
        return false
    end
    -- 铁砧两格收任意物品：同类合成修复不要求有词条
    return body == "left" or body == "right"
end
-- 只出不进（结果格）
function ST.EnchSlotPickOnly(key)
    local body = ST.EnchKeyOf(key) or key
    return body == "result"
end
-- ===== 命中与矩形 =====
-- 命中：返回 "ench:<body>" 或 nil。优先级：三档按钮 -> 面板格 -> 物品栏
function ST.EnchSlotAt(mx, my)
    if mx == nil or my == nil then return nil end
    local g = Geom()
    -- 三档按钮只有附魔台有；整行都算命中（原版点哪都行）
    if type(g.buttons) == "table" then
        local i
        for i = 1, #g.buttons do
            local b = g.buttons[i]
            local bx, by = E.X + b.x * E.Unit, E.Y + b.y * E.Unit
            local bw, bh = b.w * E.Unit, b.h * E.Unit
            if mx >= bx and mx < bx + bw and my >= by and my < by + bh then
                return "ench:btn" .. tostring(i)
            end
        end
    end
    local slots = g.slots
    local i
    for i = 1, #slots do
        local s = slots[i]
        local sx, sy = E.X + s.x * E.Unit, E.Y + s.y * E.Unit
        if mx >= sx and mx < sx + E.ICON and my >= sy and my < sy + E.ICON then
            return "ench:" .. s.key
        end
    end
    return nil
end
-- 矩形：返回屏幕像素 (x, y, w, h)；按钮返回整行
function ST.EnchSlotRect(key)
    local body = ST.EnchKeyOf(key) or key
    local g = Geom()
    local btn = type(body) == "string" and tonumber(body:match("^btn(%d+)$")) or nil
    if btn ~= nil and type(g.buttons) == "table" and g.buttons[btn] ~= nil then
        local b = g.buttons[btn]
        return E.X + b.x * E.Unit, E.Y + b.y * E.Unit, b.w * E.Unit, b.h * E.Unit
    end
    local slots = g.slots
    local i
    for i = 1, #slots do
        if slots[i].key == body then
            return E.X + slots[i].x * E.Unit, E.Y + slots[i].y * E.Unit, E.ICON, E.ICON
        end
    end
    return nil
end
-- 物品栏矩形（与箱子 / 熔炉同一份算式；本模块单独用，不改 30_inventory）
local function InvRect(slot)
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 or slot > INV_COLS * (INV_ROWS + 1) then return nil end
    local px, py
    if slot <= INV_COLS * INV_ROWS then
        local idx = slot - 1
        px = INV_ORIGIN.x + (idx % INV_COLS) * SLOT_STEP
        py = INV_ORIGIN.y + math.floor(idx / INV_COLS) * SLOT_STEP
    else
        px = HOTBAR_ORIGIN.x + (slot - INV_COLS * INV_ROWS - 1) * SLOT_STEP
        py = HOTBAR_ORIGIN.y
    end
    return E.X + px * E.Unit, E.Y + py * E.Unit, E.ICON, E.ICON
end
ST.EnchInvRect = InvRect
-- ===== 应用端（旧广播入口，保留外部兼容）=====
-- 新界面走容器事务；这里仍按玩家分桶落表，避免旧调用把别人的台面覆盖掉。
-- 台面格写入：重算书架与档位（书架数会因玩家拆/放书架而变，必须现算）。
-- seed / team 传 nil = 沿用记录上的旧值（收端载荷一定带）。
function ST.EnchApplyTableSet(col, row, stack, seed, team, pid)
    local owner = tonumber(pid or ST.pid)
    local key = owner and stationKey(col, row, ST.enchDim, owner)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.table[key]
    if type(rec) ~= "table" then
        if CountOf(root.table) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)),
            owner = owner, dim = ST.enchDim or 0, serial = 0, lapis = 0 }
        root.table[key] = rec
    end
    if PackStack(rec.item) == PackStack(stack) and (team == nil or rec.team == team)
        and (seed == nil or rec.seed == seed) then return true end
    rec.item, rec.team, rec.seed = stack, team or rec.team, seed or rec.seed
    rec.serial = (rec.serial or 0) + 1
    ST.EnchBump(rec)
    ST.EnchDirty(rec)
    return true
end
function ST.EnchApplyTableLapis(col, row, count, pid)
    local owner = tonumber(pid or ST.pid)
    local key = owner and stationKey(col, row, ST.enchDim, owner)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.table[key]
    if type(rec) ~= "table" then
        if CountOf(root.table) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)),
            owner = owner, dim = ST.enchDim or 0, serial = 0, lapis = 0,
            shelves = ST.EnchCountShelves(col, row) }
        root.table[key] = rec
    end
    local n = math.max(0, math.floor(tonumber(count) or 0))
    if rec.lapis ~= n then rec.lapis = n; ST.EnchBump(rec) end
    return true
end
function ST.EnchApplyAnvilSet(col, row, side, stack, pid)
    if side ~= "left" and side ~= "right" then return false end
    local owner = tonumber(pid or ST.pid)
    local key = owner and stationKey(col, row, ST.enchDim, owner)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.anvil[key]
    if type(rec) ~= "table" then
        if CountOf(root.anvil) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)),
            owner = owner, dim = ST.enchDim or 0 }
        root.anvil[key] = rec
    end
    if PackStack(rec[side]) ~= PackStack(stack) then rec[side] = stack; ST.EnchBump(rec) end
    return true
end
-- 广播：收件人写自己（与 MCF_ChestSet 同一写法）
function ST.EnchBroadcast(name, payload)
    if type(SendScriptEvent) ~= "function" then return false end
    if type(MCF_Target) ~= "function" then return false end
    if type(payload) ~= "string" or payload == "" then return false end
    return MCF_Invoke(SendScriptEvent, name, string.format("%q", payload),
        MCF_Target("_mcf_functions"), true) == true
end
-- 清记录（关闭 / 挖掉 / 换局）：按坐标清掉所有玩家的那一份
function ST.EnchClearRecord(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return false end
    local root = Root(false)
    if root == nil then return false end
    local fields = { "table", "anvil" }
    for i = 1, #fields do
        local all = root[fields[i]] or {}
        for key, rec in pairs(all) do
            if type(rec) == "table" and tonumber(rec.col) == math.floor(c)
                and tonumber(rec.row) == math.floor(r) then
                all[key] = nil
                if type(root.dirty) == "table" then root.dirty[key] = nil end
            end
        end
    end
    return true
end
-- 把本文件定义交接给后续分片（90_frame 要用命中 / 容器适配）
E.EnchSlotAt = ST.EnchSlotAt
E.EnchSlotRect = ST.EnchSlotRect
E.EnchSlotGet = ST.EnchSlotGet
E.EnchSlotSet = ST.EnchSlotSet
E.EnchSlotAccepts = ST.EnchSlotAccepts
E.EnchSlotPickOnly = ST.EnchSlotPickOnly
E.EnchInvRect = InvRect
E.EnchGeom = Geom
-- ===== 面板构建 =====
-- 底图缺失时降级成灰块：没有附魔拓展（没注册那两张图）也不至于开出一个空面板
local function AddBackdrop(g, w, h)
    if type(g.bg) == "string" then
        MCF_Invoke(AddSpriteControl, "", BG_CTL, g.bg, ANCHOR_TL,
            { x = w, y = h, z = 0 }, { x = E.X, y = E.Y, z = 0 }, false)
    end
    if HasControl("", BG_CTL) then return true end
    MCF_Invoke(AddSpriteControl, "", BG_CTL, "MCF_GRID_TEX", ANCHOR_TL,
        { x = w, y = h, z = 0 }, { x = E.X, y = E.Y, z = 0 }, false)
    SetColour("", BG_CTL, MakeColour(198, 198, 198, 255))
    return HasControl("", BG_CTL)
end
-- 一个格位：图标 + 数量角标 + 耐久条（与箱子 / 熔炉的格子同一个做法）
local function AddSlot(key)
    local body = ST.EnchKeyOf(key) or key
    local name = SLOT_PREFIX .. body
    local x, y = nil, nil
    local g = Geom()
    local i
    for i = 1, #g.slots do
        if g.slots[i].key == body then
            x, y = E.X + g.slots[i].x * E.Unit, E.Y + g.slots[i].y * E.Unit
            break
        end
    end
    if x == nil then return false end
    MCF_Invoke(AddSpriteControl, "", name, EMPTY_SPRITE, ANCHOR_TL,
        { x = E.ICON, y = E.ICON, z = 2 }, { x = x, y = y, z = 2 }, false)
    MCF_Invoke(AddTextControl, name, name .. COUNT_SUFFIX, "",
        ANCHOR_BR, { x = E.ICON - 3, y = E.ICON - 3, z = 3 }, false, "Normal")
    if type(ST.DurBarBuild) == "function" then
        ST.DurBarBuild(name, "ench_" .. body, E.ICON, E.ICON)
    end
    return true
end
-- 附魔台三档：整行精灵（三态可换）+ 行首等级符文 + 两行文字
local function AddButtons(g)
    local i
    for i = 1, #g.buttons do
        local b = g.buttons[i]
        local bx, by = E.X + b.x * E.Unit, E.Y + b.y * E.Unit
        local bw, bh = b.w * E.Unit, b.h * E.Unit
        MCF_Invoke(AddSpriteControl, "", BTN_PREFIX .. tostring(i),
            "MCFE_EBTN" .. tostring(i), ANCHOR_TL,
            { x = bw, y = bh, z = 1 }, { x = bx, y = by, z = 1 }, false)
        -- 等级符文：原版是 17x17 凹槽里的 16x16 图标
        MCF_Invoke(AddSpriteControl, "", LV_PREFIX .. tostring(i),
            "MCFE_LEVEL" .. tostring(i), ANCHOR_TL,
            { x = E.ICON, y = E.ICON, z = 2 },
            { x = E.X + b.lx * E.Unit, y = E.Y + b.ly * E.Unit, z = 2 }, false)
        -- 两行都挂在行精灵下面（HUD 根节点的纯文本会被面板贴图盖住），
        -- 坐标相对行精灵左上角。
        -- 下行：可读附魔名（"耐久 III"）。字形贴图缺失时这里就是唯一的信息。
        MCF_Invoke(AddTextControl, BTN_PREFIX .. tostring(i),
            BTN_PREFIX .. tostring(i) .. NAME_SUFFIX, "",
            ANCHOR_TL, { x = (g.nameX or 22) * E.Unit,
                y = NAME_TEXT_Y * E.Unit, z = 4 },
            false, NAME_TEXT_STYLE)
        -- 上行：银河字母符文，每个字一个精灵，先全部建好，绘制时只改贴图 / 显隐
        local c
        for c = 1, SGA_MAX_CHARS do
            MCF_Invoke(AddSpriteControl, BTN_PREFIX .. tostring(i),
                SGA_PREFIX .. tostring(i) .. "_" .. tostring(c),
                SGA_SPRITE .. "A", ANCHOR_TL,
                { x = SGA_CELL_W * E.Unit, y = SGA_CELL_H * E.Unit, z = 3 },
                { x = ((g.nameX or 22) + (c - 1) * SGA_ADVANCE) * E.Unit,
                    y = SGA_RUNE_Y * E.Unit, z = 3 }, false)
        end
    end
end
-- 铁砧：名称框 + 错误斜纹 + 结果说明
local function AddField(g)
    local f = g.field
    if type(f) ~= "table" then return end
    local fx, fy = E.X + f.x * E.Unit, E.Y + f.y * E.Unit
    local fw, fh = f.w * E.Unit, f.h * E.Unit
    MCF_Invoke(AddSpriteControl, "", FIELD_CTL, "MCFE_FIELD", ANCHOR_TL,
        { x = fw, y = fh, z = 1 }, { x = fx, y = fy, z = 1 }, false)
    MCF_Invoke(AddSpriteControl, "", FIELD_ERR, "MCFE_FIELD_ERR", ANCHOR_TL,
        { x = fw, y = fh, z = 2 }, { x = fx, y = fy, z = 2 }, false)
    -- 框高 32、字高约 12：y=9 正好竖向居中
    MCF_Invoke(AddTextControl, FIELD_CTL, FIELD_TXT, "", ANCHOR_TL,
        { x = 8, y = 9, z = 3 }, false, "Normal")
    SetColour(FIELD_CTL, FIELD_TXT, COL_WHITE)
end
-- 建整块面板：底图 + 格子 + （档位 | 名称框）+ 状态行 + 关闭按钮 + 物品栏
function ST.EnchBuild()
    ST.EnchDestroy()
    E.FitLayout(false)
    if type(AddSpriteControl) ~= "function" then return false end
    local g = Geom()
    local w, h = E.W, E.H
    local ok = WithScreen(function()
        AddBackdrop(g, w, h)
        if not HasControl("", BG_CTL) then return false end
        -- 左上角装饰：书本插图（两种状态各一个控件，按格子里有没有物品切）
        if type(g.book) == "table" then
            local bk = g.book
            local maxW = bk.maxW * E.Unit
            local maxH = (bk.bottom - bk.top) * E.Unit
            local i
            for i = 1, #BOOK_SPRITES do
                local b = BOOK_SPRITES[i]
                local s = math.min(maxW / b.w, maxH / b.h)
                local bw = math.floor(b.w * s + 0.5)
                local bh = math.floor(b.h * s + 0.5)
                MCF_Invoke(AddSpriteControl, "", b.ctl, b.sprite, ANCHOR_TL,
                    { x = bw, y = bh, z = 1 },
                    { x = E.X + bk.cx * E.Unit - math.floor(bw / 2), y = E.Y + bk.bottom * E.Unit - bh, z = 1 },
                    false)
                if type(ShowControl) == "function" then
                    MCF_Invoke(ShowControl, "", b.ctl, i == 1)
                end
            end
        end
        local i
        for i = 1, #g.slots do
            if not AddSlot("ench:" .. g.slots[i].key) then return false end
        end
        if type(g.buttons) == "table" then AddButtons(g) end
        if type(g.field) == "table" then AddField(g) end
        -- 状态行：只有铁砧要，挂在三格合成行下方（行底 63，物品栏始于 84），不压物品栏
        if ST.enchKind == "anvil" then
            MCF_Invoke(AddTextControl, BG_CTL, HINT_CTL, "", ANCHOR_TL,
                { x = 8 * E.Unit, y = 68 * E.Unit, z = 3 }, false, "Fine")
            SetColour(BG_CTL, HINT_CTL, COL_DARK)
        end
        MCF_AddPanelClose(BG_CTL, CLOSE_CTL, 0, 0, w, E.Unit, 4)
        if type(ST.BuildInventory) == "function" then ST.BuildInventory() end
        return true
    end)
    if not ok then
        ST.EnchDestroy()
        return false
    end
    ST.built = true
    return true
end
function ST.EnchDestroy()
    -- 控件已删，setter 缓存必须一起清；否则重建后的空文本会被旧值挡住
    ResetSetterCache()
    ST.enchPaintPending = false
    glintState = {}
    glintClock = 0
    glintReal = nil
    WithScreen(function()
        -- 两种面板的格名取并集：kind 刚切换时当前 Geom 只覆盖一半
        local keys = {}
        local gk, g
        for gk, g in pairs(GEOM) do
            local i
            for i = 1, #g.slots do keys[g.slots[i].key] = true end
        end
        local body
        for body in pairs(keys) do
            local name = SLOT_PREFIX .. body
            if type(ST.DurBarDelete) == "function" then
                ST.DurBarDelete(name, "ench_" .. body)
            end
            DeleteOne(name, name .. COUNT_SUFFIX)
            DeleteOne(name, name .. GLINT_SUFFIX)
            DeleteOne("", name)
        end
        local i
        for i = 1, 3 do
            DeleteOne(BTN_PREFIX .. tostring(i), BTN_PREFIX .. tostring(i) .. NAME_SUFFIX)
            DeleteOne(BTN_PREFIX .. tostring(i), BTN_PREFIX .. tostring(i) .. COST_SUFFIX)
            DeleteOne("", LV_PREFIX .. tostring(i))
            DeleteOne("", BTN_PREFIX .. tostring(i))
        end
        DeleteOne(FIELD_CTL, FIELD_TXT)
        DeleteOne("", FIELD_ERR)
        DeleteOne("", FIELD_CTL)
        DeleteOne("", BOOK_IDLE_CTL)
        DeleteOne("", BOOK_GRID_CTL)
        DeleteOne(BG_CTL, HINT_CTL)
        DeleteOne(BG_CTL, CLOSE_CTL)
        if type(ST.DestroyInventory) == "function" then ST.DestroyInventory() end
        DeleteOne("", BG_CTL)
    end)
    ST.built = false
end
-- 底图是否在位：附魔台 / 铁砧的控件名不统一，框架的 Exists 认不到
function ST.EnchPanelExists()
    return HasControl("", BG_CTL)
end
function ST.EnchIsCloseControl(name)
    return name == CLOSE_CTL
end
-- ===== 刷新（只画共同记录，不写）=====
-- 附魔闪光：格内物品带词条时，在图标上叠一层遮罩（和背包 / 快捷栏同一套帧名）。
-- 不叠这一层，玩家点完附魔看不出任何变化 —— 台面上的剑和点之前长得一模一样。
-- 容器面板也要真的显示：worldRelative 必须为 false（true 会按世界坐标摆到屏幕外），
-- 帧号走 GlintFrameIndex，由 ST.EnchGlintTick 按真实时间推进。
local function GearGlintSeries(item)
    if type(item) ~= "string" or item == "" then return nil end
    if string.find(item, "^ench_book_", 1) ~= nil then return "MCF_GLINT_BOOK" end
    if item == "bow" or string.sub(item, -4) == "_bow" then return "MCF_GLINT_BOW" end
    if item == "crossbow" or item == "crossbow_loaded"
        or string.find(item, "crossbow", 1, true) ~= nil then
        return "MCF_GLINT_CROSSBOW"
    end
    if item == "trident" then return "MCF_GLINT_TRIDENT" end
    if item == "shield" then return "MCF_GLINT_SHIELD" end
    if item == "mace" then return "MCF_GLINT_MACE" end
    if item == "shears" then return "MCF_GLINT_SHEARS" end
    local suffixes = {
        { "_pickaxe", "PICKAXE" }, { "_axe", "AXE" }, { "_shovel", "SHOVEL" },
        { "_hoe", "HOE" }, { "_sword", "SWORD" }, { "_spear", "SPEAR" },
        { "_helmet", "HELMET" }, { "_chestplate", "CHESTPLATE" },
        { "_leggings", "LEGGINGS" }, { "_boots", "BOOTS" },
    }
    for i = 1, #suffixes do
        local suffix = suffixes[i][1]
        if #item >= #suffix and string.sub(item, -#suffix) == suffix then
            return "MCF_GLINT_" .. suffixes[i][2]
        end
    end
    return nil
end
local function GlintSeriesOf(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" or stack.item == "" then
        return nil
    end
    local series = GearGlintSeries(stack.item)
    if series == nil then return nil end
    if UnpackEnch(stack.ench) ~= nil then return series end
-- 附魔书本身没有词条字段，但一律闪光（含 ench_book_<词条>_<等级>）
    if string.find(stack.item, "^ench_book_", 1) ~= nil then return "MCF_GLINT_BOOK" end
    return nil
end
local function GlintSpriteOf(series)
    return series .. "_F" .. string.format("%02d", GlintFrameIndex())
end
function ST.EnchGlintUpdate(parent, stack)
    if type(parent) ~= "string" or parent == "" then return end
    local facet = parent .. GLINT_SUFFIX
    local series = GlintSeriesOf(stack)
    if series == nil then
        glintState[facet] = nil
        if HasControl(parent, facet) and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, parent, facet, false)
        end
        return
    end
    local sprite = GlintSpriteOf(series)
    local state = glintState[facet]
    if not HasControl(parent, facet) then
        if type(AddSpriteControl) ~= "function" then return end
-- 注意第 7 个参数是 worldRelative：容器图标是屏幕 UI，必须传 false。
        local ok = MCF_Invoke(AddSpriteControl, parent, facet, sprite, ANCHOR_TL,
            { x = E.ICON, y = E.ICON, z = 1 }, { x = 0, y = 0, z = 1 }, false)
        if not ok and not HasControl(parent, facet) then return end
        glintState[facet] = { parent = parent, series = series, sprite = sprite }
    elseif state == nil or state.series ~= series or state.sprite ~= sprite then
        SetSprite(parent, facet, sprite)
        glintState[facet] = { parent = parent, series = series, sprite = sprite }
    end
    if type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, parent, facet, true)
    end
end
-- 容器面板的遮罩时钟：只在换帧时改精灵，不建删控件。
-- 由 90_frame 的 ST.OnFrame 每显示帧调用；面板关掉后 glintState 为空，开销为 0。
function ST.EnchGlintTick(timeDelta)
    if not ST.visible or next(glintState) == nil then return end
    GlintNow(timeDelta)
    local sprite
    local facet, state
    for facet, state in pairs(glintState) do
        if type(state) == "table" and type(state.parent) == "string"
            and type(state.series) == "string" then
            sprite = GlintSpriteOf(state.series)
            if state.sprite ~= sprite then
                if HasControl(state.parent, facet) then
                    SetSprite(state.parent, facet, sprite)
                    state.sprite = sprite
                else
                    glintState[facet] = nil
                end
            end
        end
    end
end
local function PaintSlot(key)
    local body = ST.EnchKeyOf(key) or key
    local name = SLOT_PREFIX .. body
    local stack = nil
    if body == "result" then
        stack = ST.EnchAnvilResult(ST.EnchView(false))
    else
        stack = ST.EnchSlotGet("ench:" .. body)
    end
    local sprite = EMPTY_SPRITE
    local count = 0
    if type(stack) == "table" and type(stack.item) == "string" then
        sprite = B.ItemIcon(stack.item)
        count = math.floor(tonumber(stack.count) or 0)
    end
    SetSprite("", name, sprite)
    SetText(name, name .. COUNT_SUFFIX, (count > 1) and tostring(count) or "")
    if type(ST.DurBarUpdate) == "function" then
        ST.DurBarUpdate(name, "ench_" .. body, ST.BarFracOf(stack), E.ICON, E.ICON)
    end
    ST.EnchGlintUpdate(name, stack)
end
-- 把词条名画成标准银河字母：逐字取 MCFE_SGA_<字母> 精灵，空格留白，
-- 非字母（数字 / 标点）按空格处理 —— 原版附魔台本来就不显示可读文字。
-- 贴图缺失（没装附魔拓展资源）时回退成可读文字，不至于三档全空。
local function RuneChars(text)
    local out = {}
    if type(text) ~= "string" then return out end
    local i
    for i = 1, #text do
        local ch = string.upper(string.sub(text, i, i))
        if ch >= "A" and ch <= "Z" then
            out[#out + 1] = ch
        elseif ch == " " or ch == "-" or ch == "_" then
            out[#out + 1] = " "
        end
        if #out >= SGA_MAX_CHARS then break end
    end
    return out
end
local function PaintRunes(rowCtl, index, text, colour)
    local chars = RuneChars(text)
    local hasRunes = #chars > 0 and HasControl(rowCtl, SGA_PREFIX .. tostring(index) .. "_1")
    local c
    for c = 1, SGA_MAX_CHARS do
        local ctl = SGA_PREFIX .. tostring(index) .. "_" .. tostring(c)
        if not HasControl(rowCtl, ctl) then
            hasRunes = false
            break
        end
        local ch = chars[c]
        if hasRunes and ch ~= nil and ch ~= " " then
            SetSprite(rowCtl, ctl, SGA_SPRITE .. ch)
            SetColour(rowCtl, ctl, colour)
            if type(ShowControl) == "function" then MCF_Invoke(ShowControl, rowCtl, ctl, true) end
        elseif type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, rowCtl, ctl, false)
        end
    end
    return hasRunes
end
-- 三档：悬停优先（淡紫 _HL，买不买得起都要亮）；不可支付 -> _OFF；否则常态
local function PaintButtons(g, rec, level, lapis)
    local hover = ST.enchHoverBtn
    -- 需求 2026-12-01：物品已有词条时三档一律按"没有档位"画。
    -- 老存档里带过来的 offers 也不能再显示成可点，否则玩家点下去只会被拒。
    local blocked = (type(rec) == "table" and type(rec.item) == "table"
        and rec.item.item ~= BOOK_ITEM and UnpackEnch(rec.item.ench) ~= nil)
    local i
    for i = 1, 3 do
        local pick = (not blocked) and type(rec) == "table" and type(rec.offers) == "table"
            and rec.offers[i] or nil
        local ok = type(pick) == "table"
            and level >= math.floor(tonumber(pick.levels) or 0)
            and lapis >= math.floor(tonumber(pick.lapis) or 0)
        local suffix = ""
        if hover == i then suffix = "_HL"
        elseif not ok then suffix = "_OFF" end
        SetSprite("", BTN_PREFIX .. tostring(i), "MCFE_EBTN" .. tostring(i) .. suffix)
        -- 空台面：三档按钮只剩底纹，经验球和一排占位字都不画
        -- （原先每档都写"放入可附魔物品"，一格三行重复提示，纯噪声）
        local has = type(pick) == "table"
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", LV_PREFIX .. tostring(i), has)
        end
        if has then
            SetSprite("", LV_PREFIX .. tostring(i),
                "MCFE_LEVEL" .. tostring(i) .. (ok and "" or "_OFF"))
        end
        local name = BTN_PREFIX .. tostring(i) .. NAME_SUFFIX
        local rowCtl = BTN_PREFIX .. tostring(i)
        -- 两行分工：
        --   上行 = 银河字母符文，恒深褐（原版刻痕，不随买不买得起变色）
        --   下行 = 可读附魔名，买得起白 / 买不起深褐
        local textColour = ok and COL_ENCH_ON or COL_ENCH_OFF
        if type(pick) == "table" then
            -- 符文一律取英文名：原版附魔台不翻译词条，中文名里没有 A-Z 可切。
            local label = MCF_ENCH.Label(pick.id, "en") or pick.id
            local roman = MCF_ENCH.ToRoman(pick.level) or ""
            PaintRunes(rowCtl, i, label .. " " .. roman, COL_RUNE)
            SetText(rowCtl, name, Truncate(
                MCF_ENCH.Line(pick.id, pick.level) or pick.id,
                math.floor(13 * E.Unit)))
            SetColour(rowCtl, name, textColour)
        else
            PaintRunes(rowCtl, i, nil, COL_RUNE)
            SetText(rowCtl, name, "")
        end
    end
end
-- 铁砧：名称框显示结果名（原版改名框的位置）。
-- 红叉（MCFE_FIELD_ERR）是原版"过于昂贵"标记；本作的消耗被 MaxLevels 钳住，
-- 正常情况下永远触发不到，所以它基本不会出现（留着只为配置放大上限时兜底）。
-- 名字恒定白色，够不够等级由下方状态行表达。
local function PaintField(result)
    local g = Geom()
    if type(g.field) ~= "table" then return end
    local tooCostly = false
    local text = ""
    if type(result) == "table" and type(result.item) == "string" then
        text = B.ItemLabel(result.item) or result.item
        local need = math.floor(tonumber(result.levels) or 0)
        local _, anvilRules = Rules()
        local cap = math.floor(tonumber(anvilRules.MaxLevels) or 39)
        if need > cap then tooCostly = true end
    end
    SetText(FIELD_CTL, FIELD_TXT, Truncate(text, 34))
    SetColour(FIELD_CTL, FIELD_TXT, COL_WHITE)
    if HasControl("", FIELD_ERR) and type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, "", FIELD_ERR, tooCostly)
    end
end
function ST.EnchRefresh() -- 合并同一显示帧内的刷新请求
    ST.enchPaintPending = true
    return true
end
function ST.EnchPaint() -- 只绘制被操作或更新标记过的面板
    if not ST.enchPaintPending then return end
    ST.enchPaintPending = false
    if ST.visible ~= true or ST.built ~= true then return false end
    local g = Geom()
    local rec = ST.EnchView(false)
    local level = ST.enchLevel or 0
    local lapis = type(rec) == "table" and math.floor(tonumber(rec.lapis) or 0) or 0
    return WithScreen(function()
        if not HasControl("", BG_CTL) then return false end
        local i
        for i = 1, #g.slots do PaintSlot("ench:" .. g.slots[i].key) end
        if type(g.buttons) == "table" then PaintButtons(g, rec, level, lapis) end
        if type(g.field) == "table" then
            PaintField(ST.EnchAnvilResult(rec))
        end
        -- 书本插图：格子里有物品就摊开（原版放上物品后书本会翻开、书页上是符文格）
        if type(g.book) == "table" and type(ShowControl) == "function" then
            local hasItem = type(rec) == "table" and type(rec.item) == "table"
            MCF_Invoke(ShowControl, "", BOOK_IDLE_CTL, not hasItem)
            MCF_Invoke(ShowControl, "", BOOK_GRID_CTL, hasItem)
        end
        if ST.enchKind == "anvil" then
            local result = ST.EnchAnvilResult(rec)
            if type(result) == "table" and result.blocked == true then
                -- 词条与装备大类不符：不出产物，在合成行下方说明原因
                SetText(BG_CTL, HINT_CTL, LangPick("该附魔与这件装备的类型不符",
                    "Enchantment doesn't fit this item"))
                SetColour(BG_CTL, HINT_CTL, COL_BAD_DARK)
            elseif type(result) == "table" then
                local need = math.floor(tonumber(result.levels) or 0)
                SetText(BG_CTL, HINT_CTL, string.format(
                    LangPick("消耗 %d 级（你有 %d 级）", "Cost %d levels (you have %d)"),
                    need, level))
                SetColour(BG_CTL, HINT_CTL, (level < need) and COL_BAD_DARK or COL_OK_DARK)
            else
                SetText(BG_CTL, HINT_CTL, "")
                SetColour(BG_CTL, HINT_CTL, COL_DARK)
            end
-- 结算失败的提示借用这一行，到期后回到上面的常规提示
-- 成功提示（附魔成功：锋刃 I）用同样的机制，只是染绿而不是红
            if type(ST.status) == "string" and ST.status ~= "" then
                local untilFrame = tonumber(ST.statusUntil)
                if untilFrame ~= nil and (ST.frame or 0) <= untilFrame then
                    SetText(BG_CTL, HINT_CTL, ST.status)
                    SetColour(BG_CTL, HINT_CTL, ST.statusColour or COL_BAD_DARK)
                else
                    ST.status = ""
                    ST.statusUntil = nil
                    ST.statusColour = nil
                end
            end
        elseif type(ST.status) == "string" and ST.status ~= "" then
-- 附魔台不画底部提示行，状态文案只为内部逻辑留档，到期就地清掉。
            if (ST.frame or 0) > (tonumber(ST.statusUntil) or 0) then
                ST.status = ""
                ST.statusUntil = nil
                ST.statusColour = nil
            end
        end
        if type(ST.RefreshInventory) == "function" then ST.RefreshInventory() end
        return true
    end)
end
-- ===== 跨模组结算 =====
-- 台面版本来自共同账本，打开界面的客户端只提交选择。
local function bump(rec)
    local r = Root(true)
    r.seq = r.seq + 1
    rec.revision = r.seq
end
ST.EnchBump = bump
local function prepareTable(rec) -- 已确认的干净输入按共同随机池生成档位
    local r = Root(true)
    if not rec.item or PackEnch(rec.item.ench) ~= "" then rec.offers = nil; return true end
    local team = math.floor(tonumber(rec.team) or 0)
    local key = tostring(team)
    local banks = r.offerRolls
    if not banks then banks = {}; r.offerRolls = banks end
    local bank = banks[key]
    if not bank then bank = {}; banks[key] = bank end
    local rules = Rules()
    local shelves = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_shelves",
        { rec.dim or 0, rec.col, rec.row, rules.BookshelfRadius or 2, rules.BookshelfCap or 15 }, nil)
    if type(shelves) ~= "number" then return false end
    rec.shelves = shelves
    local useSeed = Rules().Seed == nil or Rules().Seed.Enabled ~= false
    local itemKey = rec.item.item .. "|" .. rec.shelves
    local rolls = useSeed and bank[itemKey] or nil
    if not rolls then
        rolls = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_draws", {}, nil)
        if type(rolls) ~= "table" or #rolls ~= 10 then return false end
        if useSeed then
            bank[itemKey] = rolls
            if not r.seeds[key] then r.seeds[key] = rolls[10] end
        end
    end
    rec.seed = r.seeds[key] or 0
    rec.offers = ST.EnchBuildOffers(rec.item.item, rec.item.ench, rec.shelves, rec.serial, rec.seed, rolls)
    return true
end
function ST.EnchDirty(rec) -- 将一次台面输入变化交给世界物理帧
    if type(rec) ~= "table" then return end
    local owner = tonumber(rec.owner)
    if owner == nil then return end
    local r = Root(true)
    r.dirty = r.dirty or {}
    r.dirty[stationKey(rec.col, rec.row, rec.dim, owner)] = true
    rec.offers = nil
end
-- 开局回收旧版卡在台里的附魔成品（函数体在 sendOrder 之后定义）
local sweepStaleContents
function ST.EnchPrepare() -- 回放和重进沿用已有档位，仅刷新脏记录
    sweepStaleContents()
    local r = Root(true)
    local frame = tonumber(ST.frame) or 0
    if not enchantRules and (next(r.table) or next(r.anvil)) and (not nextRulesFrame or frame >= nextRulesFrame or frame < nextRulesFrame - 25) then
        nextRulesFrame = frame + 25
        enchantRules = MCF_CallScript(MCF_Target("_mcf_enchant"), -1, "mcf_enchant_rules", {}, nil)
    end
    if not r.dirty or not next(r.dirty) then return end
    for key in MCF_SortedPairs(r.dirty) do
        local rec = r.table[key]
        if not rec or prepareTable(rec) then r.dirty[key] = nil end
    end
end
function ST.EnchLocalTeam() -- 仅为本机 UI 查询队伍
    return type(GetLocalTeamId) == "function" and GetLocalTeamId() or 0
end
function ST.EnchSeedOf(team) -- 已确认的队伍种子
    local r = Root(false)
    return r and r.seeds[tostring(team)] or 0
end
function ST.EnchSeedApply(team, seed) -- 兼容旧种子事件
    local r = Root(true)
    if not team or team < 1 or not seed or seed < 1 then return false end
    local key = tostring(team)
    if r.seeds[key] ~= seed and r.offerRolls then r.offerRolls[key] = nil end
    r.seeds[key] = seed
    return true
end
function ST.EnchTeamSeed()
    local team = ST.EnchLocalTeam()
    return team, ST.EnchSeedOf(team)
end
function ST.EnchSeedEnsure(team)
    return ST.EnchSeedOf(team)
end
function ST.EnchSeedInitAll()
    return Root(true) ~= nil
end
local function reroll(rec, team) -- 成功结算后废弃上一轮的档位
    local r = Root(true)
    local key = tostring(team or rec.team or 0)
    r.seeds[key] = nil
    if r.offerRolls then r.offerRolls[key] = nil end
end
function ST.EnchSeedReroll(teamId) -- 兼容外部主动刷新请求；共同接收器废弃已缓存的档位随机量。
    local team = math.floor(tonumber(teamId) or 0)
    if team < 1 then return 0 end
    local seed = ST.EnchSeedOf(team) % 1000000 + 1
    if ST.EnchBroadcast("MCF_EnchSeed", team .. "|" .. seed) then return seed end
    return 0
end
-- 台面记录按玩家分桶：结算由该玩家所在端发起，其余端按绝对值回执照抄。
local function LocalSide()
    if type(GetLocalClientIndex) ~= "function" then return nil end
    local n = tonumber(GetLocalClientIndex())
    if n == nil then return nil end
    return math.floor(n)
end
local function IsMine(pid)
    local side = LocalSide()
-- 拿不到本机客户端号：退回各端都结算的旧行为，宁可分叉也不要让台面整个不结算
    if side == nil then return true end
    local p = tonumber(pid)
    if p == nil then return false end
    return math.floor(p / 10000) == side
end
-- ===== 事件发送队列 =====
-- 事件回调里直接 SendScriptEvent 可能被引擎丢弃，统一挪到物理帧再发。
local DELIVER_TTL = 600
local DELIVER_TRIES = 3
local DELIVER_GAP = 10
local OUTBOX_MAX = 128
local function Outbox()
    local q = ST.enchOutbox
    if type(q) ~= "table" then q = {}; ST.enchOutbox = q end
    return q
end
local function QueuePacket(payload)
    if type(payload) ~= "string" or payload == "" then return false end
    local q = Outbox()
    if #q >= OUTBOX_MAX then return false end
    q[#q + 1] = { payload = payload, expires = (ST.frame or 0) + DELIVER_TTL, tries = 0 }
    return true
end
-- 清空结果按绝对值广播，其他端只照抄：T 带剩余物与青金石余量，V 带两格是否清空
local function SendConsume(rec, kind, clearLeft, clearRight)
    if type(rec) ~= "table" then return false end
    local seg = { "A", math.floor(tonumber(rec.owner) or 0), math.floor(tonumber(rec.dim) or 0),
        math.floor(tonumber(rec.col) or 0), math.floor(tonumber(rec.row) or 0), kind,
        math.floor(tonumber(rec.revision) or 0) }
    if kind == "T" then
        local item, count = "", 0
        if type(rec.item) == "table" and type(rec.item.item) == "string" and rec.item.item ~= "" then
            item, count = rec.item.item, math.floor(tonumber(rec.item.count) or 0)
        end
        seg[#seg + 1] = item
        seg[#seg + 1] = count
        seg[#seg + 1] = math.floor(tonumber(rec.lapis) or 0)
    else
        seg[#seg + 1] = clearLeft == 1 and 1 or 0
        seg[#seg + 1] = clearRight == 1 and 1 or 0
    end
    return QueuePacket(table.concat(seg, "|"))
end
-- 收到清空回执：只写台面，不结算。版本号不大于本机的包直接丢（幂等）
local function ApplyConsume(seg)
    local pid = math.floor(tonumber(seg[2]) or 0)
    local dim = math.floor(tonumber(seg[3]) or 0)
    local col = math.floor(tonumber(seg[4]) or 0)
    local row = math.floor(tonumber(seg[5]) or 0)
    local kind = seg[6]
    local rev = math.floor(tonumber(seg[7]) or 0)
    if pid <= 0 or rev <= 0 or (kind ~= "T" and kind ~= "V") then return false end
    local r = Root(false)
    if r == nil then return false end
    local field = (kind == "T") and "table" or "anvil"
    local key = stationKey(col, row, dim, pid)
    local rec = key and r[field][key] or nil
    if type(rec) ~= "table" then
        local legacy = r[field][KeyOf(col, row)]
        if type(legacy) == "table" and legacy.owner == nil then rec = legacy end
    end
    if type(rec) ~= "table" then return false end
    if (tonumber(rec.revision) or 0) >= rev then return true end
    if kind == "T" then
        local item, count = seg[8] or "", math.floor(tonumber(seg[9]) or 0)
        rec.item = (item ~= "" and count > 0) and { item = item, count = count } or nil
        rec.lapis = math.floor(tonumber(seg[10]) or 0)
    else
        if tonumber(seg[8]) == 1 then rec.left = nil end
        if tonumber(seg[9]) == 1 then rec.right = nil end
    end
    rec.offers = nil
    rec.revision = rev
    if (tonumber(r.seq) or 0) < rev then r.seq = rev end
    return true
end
-- ===== 交付结果广播 =====
-- 交付按绝对值写给所有端：单条事件参数按 112 字节封顶，物品串按 40 字节切段。
local DELIVER_BYTES = 40
local MAX_PARTS = 64
function ST.EnchQueueDeliver(spec)
    if type(spec) ~= "table" or type(spec.output) ~= "table" then return false end
    local token = tostring(spec.token or "")
    if token == "" or type(spec.output.item) ~= "string" or spec.output.item == "" then return false end
    local sent = ST.enchDelivered
    if type(sent) ~= "table" then sent = {}; ST.enchDelivered = sent end
    if sent[token] then return true end
    local stack = spec.output
    local body = table.concat({ stack.item, math.floor(tonumber(stack.count) or 0),
        math.floor(tonumber(stack.dur) or 0), PackEnch(stack.ench) or "" }, "|")
    local total = math.max(1, math.ceil(#body / DELIVER_BYTES))
    if total > MAX_PARTS then return false end
    local head = table.concat({ "D", token, math.floor(tonumber(spec.pid) or 0),
        math.floor(tonumber(spec.dim) or 0), math.floor(tonumber(spec.col) or 0),
        math.floor(tonumber(spec.row) or 0), math.floor(tonumber(spec.cost) or 0),
        math.floor(tonumber(spec.op) or 0), (spec.block == "anvil") and "V" or "T" }, "|")
    local packets, i = {}, 1
    while i <= total do
        local chunk = string.sub(body, (i - 1) * DELIVER_BYTES + 1, i * DELIVER_BYTES)
        local packet = head .. "|" .. i .. "|" .. total .. "|" .. chunk
        if #string.format("%q", packet) > 112 then
            STLog("ench deliver too long: " .. token)
            return false
        end
        packets[#packets + 1] = packet
        i = i + 1
    end
    local q = Outbox()
    if #q + #packets > OUTBOX_MAX then return false end
    for i = 1, #packets do
        q[#q + 1] = { payload = packets[i], expires = (ST.frame or 0) + DELIVER_TTL, tries = 0 }
    end
    sent[token] = true
    sent.n = (tonumber(sent.n) or 0) + 1
    if sent.n > 512 then ST.enchDelivered = { [token] = true, n = 1 } end
    return true
end
-- 收端按 token 重组分片；到齐后交给核心包写入共同 data
local function ApplyDeliver(seg)
    local token = seg[2]
    local pid = math.floor(tonumber(seg[3]) or 0)
    local dim = math.floor(tonumber(seg[4]) or 0)
    local col = math.floor(tonumber(seg[5]) or 0)
    local row = math.floor(tonumber(seg[6]) or 0)
    local cost = math.floor(tonumber(seg[7]) or -1)
    local op = math.floor(tonumber(seg[8]) or -1)
    local kind = seg[9]
    local part = math.floor(tonumber(seg[10]) or 0)
    local total = math.floor(tonumber(seg[11]) or 0)
    if type(token) ~= "string" or token == "" or #token > 64 or not token:match("^[%w_]+$")
        or pid <= 0 or pid > 159999 or col < 0 or row < 0 or cost < 0 or op < 0 or op > 6
        or (kind ~= "T" and kind ~= "V") or part < 1 or total < 1 or part > total or total > MAX_PARTS then
        return false
    end
    local now = ST.frame or 0
    local rx = ST.enchDeliverRx
    if type(rx) ~= "table" then rx = {}; ST.enchDeliverRx = rx end
    local k, v
    for k, v in pairs(rx) do
        if now > (tonumber(v.expires) or 0) then rx[k] = nil end
    end
    local buf = rx[token]
    if type(buf) ~= "table" or buf.total ~= total then
        buf = { total = total, got = 0, parts = {}, expires = now + DELIVER_TTL,
            pid = pid, dim = dim, col = col, row = row, cost = cost, op = op, kind = kind }
        rx[token] = buf
    end
    if buf.parts[part] ~= nil then return true end
    buf.parts[part] = seg[12] or ""
    buf.got = buf.got + 1
    if buf.got < buf.total then return true end
    rx[token] = nil
    local body = table.concat(buf.parts)
    local item, countS, durS, ench = body:match("^([^|]+)|(%d+)|(%d+)|(.*)$")
    local count, dur = tonumber(countS), tonumber(durS)
    if item == nil or count == nil or count < 1 or dur == nil then return false end
    local spec = { token = token, pid = buf.pid, dim = buf.dim, col = buf.col, row = buf.row,
        cost = buf.cost, op = buf.op, block = (buf.kind == "V") and "anvil" or "enchanting_table",
        output = { item = item, count = count, dur = (dur > 0) and dur or nil,
            ench = (ench ~= "") and ench or nil } }
    return MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_deliver", { spec }, nil) == true
end
-- 物理帧：每包先发一次，10 帧后再补发一次（收端按 token / 分片幂等）
function ST.EnchFlushDeliver()
    local q = ST.enchOutbox
    if type(q) ~= "table" or #q == 0 then return end
    local now = ST.frame or 0
    local keep = {}
    for i = 1, #q do
        local job = q[i]
        if now <= (job.expires or 0) then
            if job.first == nil then
                if ST.EnchBroadcast("MCF_EnchOrder", job.payload) then
                    job.first = now
                    keep[#keep + 1] = job
                else
                    job.tries = (tonumber(job.tries) or 0) + 1
                    if job.tries < DELIVER_TRIES then keep[#keep + 1] = job end
                end
-- 补发一次就够：收端按 token / 分片幂等，多余的重复包只会白白占带宽
            elseif now - job.first < DELIVER_GAP then
                keep[#keep + 1] = job
            else
                ST.EnchBroadcast("MCF_EnchOrder", job.payload)
            end
        end
    end
    ST.enchOutbox = (#keep > 0) and keep or nil
end
local function payAndDeliver(pid, rec, anvil, cost, output, op) -- 核心包一次确认费用与出货
    local token = string.format("e%d_%d_%d%s", pid, rec.revision or 0, op, anvil and "v" or "t")
    local spec = { pid = pid, dim = rec.dim or 0, col = rec.col, row = rec.row, cost = cost, token = token,
        block = anvil and "anvil" or "enchanting_table", output = output, op = op }
    local ok = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_checkout", { spec }, nil) == true
    if ok then ST.EnchQueueDeliver(spec) end
    return ok
end
local function orderTable(pid, rec, option) -- 余额、词条和青金石均通过后提交档位
    local pick = rec.offers and rec.offers[option]
    if not pick or not rec.item or PackEnch(rec.item.ench) ~= "" or (rec.lapis or 0) < pick.lapis then return false end
    local stack, extra
    if rec.item.item == BOOK_ITEM then
        local item = BookItemOf(pick.id, pick.level)
        if not item then return false end
        stack = { item = item, count = 1 }
        if rec.item.count > 1 then extra = { item = BOOK_ITEM, count = rec.item.count - 1 } end
    else
        local ench = MergeEnch(rec.item.ench, pick.ench or { [pick.id] = pick.level })
        if not MCF_ENCH.Validate(rec.item.item, ench) then return false end
        stack = { item = rec.item.item, count = rec.item.count, dur = rec.item.dur, ench = ench }
    end
-- 成品直接进背包（背包满就落在台子旁），台面只留没消耗完的书：
-- 结果留在台里等玩家取，关界面 / 退局一旦丢掉归还队列，重进就会卡在台里。
    if not payAndDeliver(pid, rec, false, pick.levels, stack, option) then return false end
    rec.item, rec.lapis, rec.offers = extra, rec.lapis - pick.lapis, nil
    reroll(rec)
    bump(rec)
    SendConsume(rec, "T")
-- 书没消耗完：剩下的那摞还在台面上，按新台面重出一轮档位
    if extra ~= nil then ST.EnchDirty(rec) end
    return true
end
local function orderAnvil(pid, rec) -- 共同铁砧产物先验后交付
    local result = ST.EnchAnvilResult(rec)
    if not result or result.blocked or not EnchFits(result.item, result.ench) then return false end
    if not payAndDeliver(pid, rec, true, result.levels, result, 0) then return false end
    if PackEnch(rec.left and rec.left.ench) ~= PackEnch(result.ench) then reroll(rec) end
    rec.left, rec.right = nil, nil
    bump(rec)
    SendConsume(rec, "V", 1, 1)
    return true
end
local function returnInputs(pid, rec, anvil) -- 每个退还槽成功后才清空，失败物品留在台面
    local slots = anvil and { "left", "right" } or { "item", "lapis" }
    for i = 1, #slots do
        local field, stack = slots[i], rec[slots[i]]
        if field == "lapis" then stack = (tonumber(stack) or 0) > 0 and { item = "lapis_lazuli", count = stack } or nil end
        if stack then
            if not payAndDeliver(pid, rec, anvil, 0, stack, 4 + i) then return false end
            if field == "lapis" then rec.lapis = 0 else rec[field] = nil end
            if field == "item" then rec.offers = nil end
            bump(rec)
            SendConsume(rec, anvil and "V" or "T", field == "left" and 1 or 0, field == "right" and 1 or 0)
        end
    end
    return true
end
local orderApplying = false
function ST.EnchOrder(payload) -- 共同事件只接收位置、玩家、版本和选择
    if type(payload) ~= "string" then return false end
    if string.sub(payload, 1, 2) == "A|" then
        local seg = {}
        for part in (payload .. "|"):gmatch("(.-)|") do seg[#seg + 1] = part end
        return ApplyConsume(seg)
    end
-- 交付包的分片正文里带 "|"，只能按头部定长段解析，剩下的整段当分片
    if string.sub(payload, 1, 2) == "D|" then
        local token, pidS, dimS, colS, rowS, costS, opS, kind, partS, totalS, chunk =
            payload:match("^D|([^|]+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([TV])|(%d+)|(%d+)|(.*)$")
        if token == nil then return false end
        return ApplyDeliver({ "D", token, pidS, dimS, colS, rowS, costS, opS, kind, partS, totalS, chunk })
    end
    local ps, dim, c, row, kind, rev, op = payload:match("^(%d+)|(%d+)|(%d+)|(%d+)|([TV])|(%d+)|(%d)$")
    local pid = tonumber(ps)
    if not pid or pid <= 0 or pid > 159999 then return false end
    local r = Root(false)
    local anvil = kind == "V"
    local opNum = tonumber(op)
-- op5：旧存档共享台面的第一次认领；广播到各端后按同一顺序收编，先到先得
    if opNum == 5 then
        local legacyKey = KeyOf(c, row)
        local legacy = r and legacyKey and r[anvil and "anvil" or "table"][legacyKey]
        if type(legacy) == "table" and legacy.owner == nil then
            local field = anvil and "anvil" or "table"
            local ownerKey = stationKey(c, row, tonumber(dim), pid)
            if ownerKey and r[field][ownerKey] == nil then
                r[field][legacyKey] = nil
                legacy.owner, legacy.dim = pid, tonumber(dim) or 0
                r[field][ownerKey] = legacy
            end
        end
        return true
    end
-- 非本人端不结算：等本人的清空回执到了照抄台面值
    if not IsMine(pid) then return true end
    local rec = r and r[anvil and "anvil" or "table"][stationKey(c, row, tonumber(dim), pid)]
    if not rec and r then
        local legacy = r[anvil and "anvil" or "table"][KeyOf(c, row)]
        if type(legacy) == "table" and legacy.owner == nil then rec = legacy end
    end
    if not rec or (rec.revision or 0) ~= tonumber(rev) then
-- 台面事务可能比关闭 / 购买事件晚到：短时间挂起重试，避免收端漏结算
        if not orderApplying then
            local q = ST.enchOrderRetry
            if type(q) ~= "table" then q = {}; ST.enchOrderRetry = q end
            if #q < 32 then
                q[#q + 1] = { payload = payload, expires = (ST.frame or 0) + 180 }
            end
        end
        return false
    end
    op = opNum
    if op == 4 then return returnInputs(pid, rec, anvil) end
    if anvil and op == 0 then return orderAnvil(pid, rec) end
    if not anvil and op >= 1 and op <= MAX_OFFERS then return orderTable(pid, rec, op) end
    return false
end
function ST.EnchFlushOrders()
    local q = ST.enchOrderRetry
    if type(q) ~= "table" or #q == 0 then return end
    local now = ST.frame or 0
    for i = #q, 1, -1 do
        local job = q[i]
        if now > (job.expires or 0) then
            table.remove(q, i)
        else
            orderApplying = true
            local ok, result = pcall(ST.EnchOrder, job.payload)
            orderApplying = false
            if ok and result == true then table.remove(q, i) end
        end
    end
    if #q == 0 then ST.enchOrderRetry = nil end
end
local function sendOrder(pid, col, row, kind, op, dim) -- 待槽位差量确认后再引用共同版本
    local r = Root(false)
    local rec = r and r[kind == "V" and "anvil" or "table"][stationKey(col, row, dim or ST.enchDim, pid)]
    if not rec and r then
        local legacy = r[kind == "V" and "anvil" or "table"][KeyOf(col, row)]
        if type(legacy) == "table" and legacy.owner == nil then rec = legacy end
    end
    if not rec or not pid then return false end
    return ST.EnchBroadcast("MCF_EnchOrder", table.concat({pid, dim or ST.enchDim or 0, col, row, kind, rec.revision or 0, op}, "|"))
end
-- 旧版把附魔成品留在台面、关界面才归还，退局时归还队列会被清掉，重进就卡在台里。
-- 进局后 10 秒内把本机玩家名下台面里遗留的成品还回背包（一次性补账）。
-- 只认"已带词条"的台面物品：正常流程里它是产物，玩家不会主动往里放。
sweepStaleContents = function()
    local frame = tonumber(ST.frame) or 0
    if ST.enchBootFrame == nil then ST.enchBootFrame = frame end
    if frame - ST.enchBootFrame > 250 then return end
    local r = Root(false)
    if not r or type(r.table) ~= "table" then return end
    local client = type(GetLocalClientIndex) == "function" and GetLocalClientIndex() or 0
    local sent = ST.enchSwept
    if type(sent) ~= "table" then sent = {}; ST.enchSwept = sent end
    for key, rec in MCF_SortedPairs(r.table) do
        local owner = tonumber(type(rec) == "table" and rec.owner)
        local stale = owner ~= nil and math.floor(owner / 10000) == client
            and type(rec.item) == "table" and UnpackEnch(rec.item.ench) ~= nil
        if stale and sent[key] ~= (rec.revision or 0) then
            -- 结算时成品已经进过背包，这条台面记录是重复物：只清台面，不再交付
            rec.item, rec.offers, rec.lapis = nil, nil, 0
            bump(rec)
            if SendConsume(rec, "T") then sent[key] = rec.revision or 0 end
        end
    end
end
function ST.EnchApply(option) -- 旧 UI 签名转入共同事件
    return ST.cell and sendOrder(ST.pid, ST.cell.col, ST.cell.row, "T", option)
end
function ST.EnchTake() -- 结果格取货：铁砧取成品，附魔台取回台面物品
    if not ST.cell then return false end
    local anvil = ST.enchKind == "anvil"
    return sendOrder(ST.pid, ST.cell.col, ST.cell.row, anvil and "V" or "T", anvil and 0 or 4)
end
function ST.EnchFlushQueue() -- 等待同一界面的槽位事务确认再购买
    local q = ST.enchQueue
    if not q or #q == 0 then return end
    if #mcf_container_pending(ST.pid) > 0 then return end
    ST.enchQueue = nil
    local job = q[1]
    local rec = ST.EnchRecord(false)
    -- 本机槽位事务确认后版本只会前进；小于点击时版本才说明记录被换掉
    if not rec or (rec.revision or 0) < (job.revision or 0) then ST.EnchRefresh(); return end
    if job.kind == "apply" then ST.EnchApply(job.option) else ST.EnchTake() end
end

-- 本机拖放只需唯一请求键，既有 API 负责同步掉落。
local dropSeq = 0
local function NextSeq()
    dropSeq = dropSeq + 1
    return dropSeq
end
local function CellWorld(rec)
    return B.WorldFromCell(rec.col, rec.row)
end
-- ===== 点击 / 丢弃 / 数字键 / 悬停 =====
-- 点击一个附魔格：档位按钮与结果格排队结算，其余走框架那一份光标交换
function ST.EnchClick(key, right)
    local body = ST.EnchKeyOf(key) or key
    if type(body) ~= "string" then return false end
    local btn = tonumber(body:match("^btn(%d+)$"))
    if btn ~= nil then
        -- 档位对应点击时的已确认台面版本。
        local rec = ST.EnchView(false)
        if type(rec) == "table" and type(rec.item) == "table"
            and rec.item.item ~= BOOK_ITEM and UnpackEnch(rec.item.ench) ~= nil then
            return false
        end
        ST.enchQueue = ST.enchQueue or {}
        if not rec then return false end
        ST.enchQueue[#ST.enchQueue + 1] = { kind = "apply", option = btn, revision = rec.revision or 0 }
        return true
    end
    if body == "result" then
        ST.enchQueue = ST.enchQueue or {}
        local rec = ST.EnchView(false)
        if not rec then return false end
        ST.enchQueue[#ST.enchQueue + 1] = { kind = "take", revision = rec.revision or 0 }
        return true
    end
    local slotKey = "ench:" .. body
    local changed = CursorExchange(right,
        function() return ST.EnchSlotGet(slotKey) end,
        function(item, count, dur, ench)
            -- 同一件物品回写：没带耐久 / 词条时沿用格里的旧值
            local prev = ST.EnchSlotGet(slotKey)
            if type(item) == "string" and item ~= "" and type(prev) == "table"
                and prev.item == item then
                if dur == nil then dur = prev.dur end
                if ench == nil then ench = prev.ench end
            end
            return ST.EnchSlotSet(slotKey, item, count, dur, ench)
        end,
        {
            maxStack = function(item)
                -- 附魔台物品格里的书一次只放一本：附完这一本要整个换成附魔书，
                -- 一整摞留在格里没法表示"半摞是普通书"
                if body == "item" and item == BOOK_ITEM then return 1 end
                return MaxStackFor(item)
            end,
            canPlace = function(item) return ST.EnchSlotAccepts(slotKey, item) end,
        })
    if changed then ST.EnchRefresh() end
    return changed
end
-- Shift + 点击：容器格 <-> 背包整组转移（复用 MoveContainerToBag 那一份）
function ST.EnchShiftClick(key, right)
    local body = ST.EnchKeyOf(key) or key
    if type(body) ~= "string" or body == "result" then return false end
    if body ~= "item" and body ~= "lapis" and body ~= "left" and body ~= "right" then
        return false
    end
    local stack = ST.EnchSlotGet("ench:" .. body)
    if type(stack) ~= "table" then return false end
    if not ST.EnchSlotAccepts("ench:" .. body, stack.item) then return false end
    local n = math.floor(tonumber(stack.count) or 0)
    if right then n = math.max(1, math.ceil(n / 2)) end
    if n <= 0 then return false end
    -- Shift 整组进包：词条必须一起走（否则"Shift 收走附魔剑"就洗白了）
    local moved = MoveContainerToBag(stack.item, n, nil, stack.dur, stack.ench)
    moved = math.floor(tonumber(moved) or 0)
    if moved <= 0 then return false end
    local left = math.floor(tonumber(stack.count) or 0) - moved
    if left > 0 then
        ST.EnchSlotSet("ench:" .. body, stack.item, left, stack.dur, stack.ench)
    else
        ST.EnchSlotSet("ench:" .. body, nil, 0)
    end
    ST.EnchRefresh()
    return true
end
-- Shift + 点击玩家物品栏：把这一格（右键 = 一半）快速塞进当前设备的格子。
-- 需求 2026-12-01：附魔台 / 铁砧面板里，Shift+点击背包格原来落到 BagQuickMove
-- （主栏 <-> 快捷栏 的搬法），在台面面板里等于什么都没发生。这里按原版口径补上
-- "装备优先、青金石进青金石格；铁砧左格优先、再右格"。
-- 返回实际搬动的数量（0 = 没搬，调用方据此决定是否重画）。
function ST.EnchStoreFromBag(slot, right)
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 then return 0 end
    if B.PlayerId() == nil then return 0 end
    local entry = B.InventorySlot(slot)
    if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then return 0 end
    local have = StackCount(entry)
    if have <= 0 then return 0 end
    local want = have
    if right then want = math.max(1, math.ceil(have / 2)) end
    -- 目标格顺序：附魔台 = 物品格 -> 青金石格；铁砧 = 左格 -> 右格
    local order = (ST.enchKind == "anvil") and { "left", "right" } or { "item", "lapis" }
    local moved = 0
    for i = 1, #order do
        if want <= 0 then break end
        local body = order[i]
        local key = "ench:" .. body
        if ST.EnchSlotAccepts(key, entry.item) then
            -- 与 EnchClick 同一口径：附魔台物品格里的空书一次只放一本
            local maxStack = MaxStackFor(entry.item)
            if body == "item" and entry.item == BOOK_ITEM then maxStack = 1 end
            maxStack = math.max(1, math.floor(tonumber(maxStack) or 1))
            local cur = ST.EnchSlotGet(key)
            local curCount = StackCount(cur)
            if curCount <= 0 then
                local n = math.min(want, maxStack)
                -- 空格：耐久 / 词条随物品一起进格（写接口会统一成记录里的等级表）
                if n > 0 and ST.EnchSlotSet(key, entry.item, n, entry.dur, entry.ench) then
                    moved = moved + n
                    want = want - n
                end
            elseif type(cur) == "table" and cur.item == entry.item and curCount < maxStack then
                -- 同类合并：格里的耐久 / 词条显式传回，不靠"同物品沿用"撞运气
                local n = math.min(want, maxStack - curCount)
                if n > 0 and ST.EnchSlotSet(key, cur.item, curCount + n, cur.dur, cur.ench) then
                    moved = moved + n
                    want = want - n
                end
            end
        end
    end
    if moved <= 0 then
        ST.status = LangPick("这里放不下这件物品", "This item doesn't fit here")
        return 0
    end
    ST.status = ""
    local left = have - moved
    if left > 0 then
        B.SetInventorySlot(slot, entry.item, left, entry.dur, nil, entry.ench)
    else
        B.SetInventorySlot(slot, "", 0)
    end
    ST.EnchRefresh()
    return moved
end
-- Q：丢掉鼠标指着的那一格（整摞 / 单个）。由 FlushDropHovered 在物理帧调用。
function ST.EnchDropAt(mx, my, whole)
    if mx == nil then return false end
    local key = ST.EnchSlotAt(mx, my)
    if key == nil then return false end
    local body = ST.EnchKeyOf(key)
    if body == "result" or type(body) ~= "string" then return false end
    if body:match("^btn%d+$") then return false end
    local stack = ST.EnchSlotGet("ench:" .. body)
    if type(stack) ~= "table" then return false end
    local rec = ST.EnchView(false)
    local wx, wy = CellWorld(rec)
    if wx == nil then return false end
    local have = math.floor(tonumber(stack.count) or 0)
    local n = whole and have or 1
    if n <= 0 then return false end
    if B.DropItem(stack.item, n, wx, wy,
        string.format("enchdrop_%d_%d_%s_%d", rec.col, rec.row, body, NextSeq()),
        stack.dur, stack.ench) ~= true then
        return false
    end
    local left = have - n
    if left > 0 then
        ST.EnchSlotSet("ench:" .. body, stack.item, left, stack.dur, stack.ench)
    else
        ST.EnchSlotSet("ench:" .. body, nil, 0)
    end
    ST.EnchRefresh()
    return true
end
-- 数字键 1..9：鼠标指着的容器格与快捷栏第 n 格整组对调
function ST.EnchQuickToHotbar(n)
    n = math.floor(tonumber(n) or 0)
    if n < 1 or n > 9 then return false end
    local pid = B.PlayerId()
    if pid == nil then return false end
    local target = INV_COLS * (INV_ROWS + 1) - 9 + n
    -- 手持中：把手持放进快捷栏（与背包 / 箱子同一语义）
    if type(ST.cursor) == "table" then
        local dst = B.InventorySlot(target)
        -- 第六参 = 词条：数字键对调不能把附魔洗掉
        if B.SetInventorySlot(target, ST.cursor.item, ST.cursor.count, ST.cursor.dur, nil,
            ST.cursor.ench) == false then
            return false
        end
        if type(dst) == "table" and type(dst.item) == "string" then
            E.CursorSet(dst.item, math.floor(tonumber(dst.count) or 0), dst.dur, dst.ench)
        else
            E.CursorClear()
        end
        ST.EnchRefresh()
        return true
    end
    local mx, my = E.MousePos()
    if mx == nil then return false end
    local key = ST.EnchSlotAt(mx, my)
    if key == nil then return false end
    local body = ST.EnchKeyOf(key)
    if type(body) ~= "string" or body:match("^btn%d+$") or body == "result" then return false end
    local stack = ST.EnchSlotGet("ench:" .. body)
    local dst = B.InventorySlot(target)
    if type(stack) ~= "table" and type(dst) ~= "table" then return false end
    -- 对调：容器格 <-> 快捷栏（各自带原耐久）
    local srcItem = type(stack) == "table" and stack.item or ""
    local srcCount = type(stack) == "table" and math.floor(tonumber(stack.count) or 0) or 0
    local dstItem = type(dst) == "table" and dst.item or ""
    local dstCount = type(dst) == "table" and math.floor(tonumber(dst.count) or 0) or 0
    if B.SetInventorySlot(target, srcItem, srcCount,
        type(stack) == "table" and stack.dur or nil, nil,
        type(stack) == "table" and stack.ench or nil) == false then
        return false
    end
    if dstCount > 0 then
        if not ST.EnchSlotAccepts("ench:" .. body, dstItem) then
            -- 放不回去就退回背包，别把物品卡在空中
            B.SetInventorySlot(target, "", 0)
            return false
        end
        ST.EnchSlotSet("ench:" .. body, dstItem, dstCount,
            type(dst) == "table" and dst.dur or nil,
            type(dst) == "table" and dst.ench or nil)
    else
        ST.EnchSlotSet("ench:" .. body, nil, 0)
    end
    ST.EnchRefresh()
    return true
end
-- ===== 提示框目标 =====
-- 与箱子 / 熔炉的 SlotTargetAt 同一个返回结构；文案仍由 _MCF 的 TooltipRows 生成。
function ST.EnchSlotTarget(mx, my)
    local key = ST.EnchSlotAt(mx, my)
    if key == nil then return nil end
    local body = ST.EnchKeyOf(key)
    if type(body) ~= "string" then return nil end
    local btn = tonumber(body:match("^btn(%d+)$"))
    if btn ~= nil then
        local rec = ST.EnchView(false)
        local pick = type(rec) == "table" and type(rec.offers) == "table"
            and rec.offers[btn] or nil
        if type(pick) ~= "table" then return nil end
        local item = type(rec.item) == "table" and rec.item.item or nil
        if item == nil then return nil end
        return {
            key = key, item = item, count = rec.item.count,
            label = MCF_ENCH.Line(pick.id, pick.level),
            needPrice = math.floor(tonumber(pick.levels) or 0),
            level = math.floor(tonumber(ST.enchLevel) or 0),
            showHint = false,
        }
    end
    local stack = ST.EnchSlotGet(key)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return nil end
    local pack = nil
    if type(stack.ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(stack.ench)
    end
    return { key = key, item = stack.item, count = stack.count,
        dur = tonumber(stack.dur), ench = pack }
end
-- 悬停白框：按**位置**命中（空格也要亮），所以单独一份矩形查询。
-- ★ 三档按钮不画白框：整行自己的淡紫 _HL 就是悬停指示，再叠一层白框会把
--   行两端盖成白色渐变（HUD 白框是 9 宫格拉伸的，边角本来就带柔边）。
function ST.EnchHoverRect(mx, my)
    local key = ST.EnchSlotAt(mx, my)
    if key ~= nil then
        if tostring(key):match("^ench:btn%d+$") ~= nil then return nil end
        return ST.EnchSlotRect(key)
    end
    local slot = ST.InvSlotAt(mx, my)
    if slot ~= nil then return ST.InvSlotRect(slot) end
    return nil
end
-- ===== 开关面板 =====
-- 打开：登记 kind / 格坐标 -> 建控件 -> 建记录 -> 占镜头锁
function ST.EnchOpen(kind, col, row)
    if kind ~= "enchant_table" and kind ~= "anvil" then return false end
    if tonumber(col) == nil or tonumber(row) == nil then return false end
    local c, r = math.floor(tonumber(col)), math.floor(tonumber(row))
    -- 同一方块重复触发打开时不重建面板，避免旧控件和新控件叠在一起
    if ST.visible and ST.built == true and ST.kind == "ench" and ST.enchKind == kind and type(ST.cell) == "table"
        and ST.cell.col == c and ST.cell.row == r then
        ST.EnchRefresh()
        return true
    end
    if ST.visible then ST.Close() end
    ST.enchKind = kind
    ST.kind = "ench"
    ST.cell = { col = c, row = r }
    ST.pid = B.PlayerId()
    if ST.pid == nil then
        ST.enchKind, ST.kind, ST.cell = nil, nil, nil
        return false
    end
    ST.enchDim = tonumber(MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_player_dim", {ST.pid}, 0)) or 0
    ST.status = ""
    ST.enchQueue = nil
    ST.enchHoverBtn = nil
    -- 先取一次等级：Build 之后立刻 Refresh，晚一拍会先闪一帧 "0 级"
    if type(ST.EnchPullLevel) == "function" then MCF_Invoke(ST.EnchPullLevel) end
    -- 共同记录与本机预测都要先就位：Build 之后第一帧 Refresh 就要读它
    local rec = ST.EnchRecord(true)
    if rec == nil or ST.EnchView(true) == nil then
        ST.enchKind, ST.kind, ST.cell = nil, nil, nil
        return false
    end
    -- 旧存档的共享台面先广播认领，收到 op5 后各端按同一顺序归到当前玩家
    if rec.owner == nil then
        ST.EnchBroadcast("MCF_EnchOrder", table.concat(
            { ST.pid, ST.enchDim, ST.cell.col, ST.cell.row, kind == "anvil" and "V" or "T", 0, 5 }, "|"))
    end
    if not ST.EnchBuild() then
        ST.enchKind, ST.kind, ST.cell = nil, nil, nil
        return false
    end
    ST.visible = true
    SetUIStateOpen("station", true)
    ST.EnchRefresh()
    STLog("ench-open kind=" .. tostring(kind) .. " col=" .. tostring(ST.cell.col)
        .. " row=" .. tostring(ST.cell.row))
    return true
end
-- 关闭：台面格里的东西交回主人（物理帧补做，按键回调里跨模组不可靠）
function ST.EnchClose()
    if type(ST.cell) == "table" and ST.pid ~= nil then
        local queue = ST.enchCloseQueue
        if type(queue) ~= "table" then queue = {}; ST.enchCloseQueue = queue end
        local duplicate = false
        for i = 1, #queue do
            local job = queue[i]
            if job.pid == ST.pid and job.col == ST.cell.col and job.row == ST.cell.row
                and job.kind == ST.enchKind and (job.dim or 0) == (ST.enchDim or 0) then
                duplicate = true
                break
            end
        end
        if not duplicate then
            queue[#queue + 1] = { col = ST.cell.col, row = ST.cell.row,
                kind = ST.enchKind, pid = ST.pid, dim = ST.enchDim or 0 }
        end
    end
    ST.EnchDestroy()
    ST.enchKind = nil
    ST.enchQueue = nil
    ST.enchHoverBtn = nil
    return true
end
-- 物理帧：把关闭时没交出去的台面物品交给主人；背包满了就散落回方块旁
function ST.EnchFlushClose()
    local queue = ST.enchCloseQueue
    if type(queue) ~= "table" or #queue == 0 then return end
    local job = queue[1]
    if not job.pid or #mcf_container_pending(job.pid) > 0 then return end
    if sendOrder(job.pid, job.col, job.row, job.kind == "anvil" and "V" or "T", 4, job.dim) then
        table.remove(queue, 1)
    else
        job.tries = (job.tries or 0) + 1
        if job.tries >= 180 then table.remove(queue, 1) end
    end
end
-- 显示帧：三档悬停换图（变化才重画，避免每帧刷十几个控件）
function ST.EnchHoverSync()
    if ST.visible ~= true or ST.built ~= true then return end
    if type(Geom().buttons) ~= "table" then return end
    local mx, my = E.MousePos()
    if mx == nil then return end
    local key = ST.EnchSlotAt(mx, my)
    local body = type(key) == "string" and ST.EnchKeyOf(key) or nil
    local hover = type(body) == "string" and tonumber(body:match("^btn(%d+)$")) or nil
    if hover == ST.enchHoverBtn then return end
    ST.enchHoverBtn = hover
    ST.EnchRefresh()
end
-- 物理帧：读本机经验等级（档位是否可支付要用它）
function ST.EnchPullLevel()
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return end
    local pid = B.PlayerId()
    if pid == nil then return end
    local ok, text = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1,
        "mcf_xp_snapshot", { tostring(math.floor(pid)) }, nil)
    if not ok or type(text) ~= "string" then return end
    local level = string.match(text, "^(%-?%d+)|")
    if level ~= nil then ST.enchLevel = math.floor(tonumber(level) or 0) end
end
-- ===== 方块被拆 =====
-- 方块删除时冻结该方块上所有玩家的台面内容，交给世界物理帧逐堆确认归还。
function ST.EnchOnBroken(name, col, row, seed, dim)
    local r = Root(false)
    local c, rw = tonumber(col), tonumber(row)
    if not r or c == nil or rw == nil then return 0 end
    local kind = name == "anvil" and "anvil" or "table"
    local queue, n = r.breakDrops or {}, 0
    r.breakDrops = queue
    local all = r[kind] or {}
    local function sameBlock(rec)
        return type(rec) == "table" and tonumber(rec.col) == math.floor(c)
            and tonumber(rec.row) == math.floor(rw)
            and (dim == nil or (tonumber(rec.dim) or 0) == (tonumber(dim) or 0))
    end
    local hasOwner = false
    for _, rec in pairs(all) do
        if sameBlock(rec) and rec.owner ~= nil then hasOwner = true; break end
    end
    for key, rec in pairs(all) do
        if sameBlock(rec) and not (hasOwner and rec.owner == nil) then
            local function add(stack, slot)
                local count = type(stack) == "table" and math.floor(tonumber(stack.count) or 0) or 0
                if count <= 0 then return end
                local token = "enchbrk_" .. tostring(key) .. "_"
                    .. tostring(seed or rec.revision or 0) .. "_" .. slot
                queue[#queue + 1] = { dim = dim or rec.dim or 0, col = c, row = rw,
                    stack = stack, token = token }
                n = n + count
            end
            if kind == "anvil" then
                add(rec.left, "L"); add(rec.right, "R")
            else
                add(rec.item, "I")
                add({ item = "lapis_lazuli", count = rec.lapis or 0 }, "P")
            end
            all[key] = nil
            if type(r.dirty) == "table" then r.dirty[key] = nil end
        elseif sameBlock(rec) and rec.owner == nil then
-- 同一方块已有归名记录：旧共享记录只做清理，不再二次掉落
            all[key] = nil
            if type(r.dirty) == "table" then r.dirty[key] = nil end
        end
    end
    return n
end
function ST.EnchFlushBroken() -- 跨脚本失败的散落条目保留到下一物理帧
    local r = Root(false)
    local q = r and r.breakDrops
    if not q then return end
    for i = math.min(#q, 8), 1, -1 do
        if MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_enchant_drop_contents", {q[i]}, false) then
            table.remove(q, i)
        end
    end
    if #q == 0 then r.breakDrops = nil end
end
-- ===== 与框架的接缝 =====-- ST.Refresh 是全框架共用的刷新入口（15 帧节拍、点击后刷新都走它）。
-- 附魔面板有自己的绘制实现，这里包一层分派，其它四种 kind 仍走原实现。
do
    local baseRefresh = ST.Refresh
    function ST.Refresh()
        if ST.kind == "ench" then return ST.EnchRefresh() end
        if type(baseRefresh) == "function" then return baseRefresh() end
    end
end
