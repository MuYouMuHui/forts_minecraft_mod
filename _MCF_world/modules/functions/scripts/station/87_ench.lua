-- 87_ench.lua —— 附魔台 / 铁砧接入本框架。
-- 交互（光标拿放 / Shift / 拖动 / 双击 / 数字键 / Q / 悬停白框 / 提示框 / 关闭归还）
-- 全部复用 70_cursor、80_clickdrop、05_shoptip 的那一份实现；
-- 本文件只回答三件事：这一格是什么、怎么读写、怎么画。
-- 坐标口径与箱子 / 熔炉 / 酿造台一致：一律写**原版容器像素**，绘制时统一 ×2。
local E = MCF_STATION_ENV
local ANCHOR_BR = E.ANCHOR_BR
local ANCHOR_TL = E.ANCHOR_TL
-- 右上锚点 E 没导出，直接取引擎全局；引擎没起来时退回 forts.lua 里的固定值 7
local ANCHOR_TR = (type(ANCHOR_TOP_RIGHT) == "number") and ANCHOR_TOP_RIGHT or 7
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
local ICON = E.ICON
local LangPick = E.LangPick
local MakeColour = E.MakeColour
-- 附魔名的两档文字色，照原版附魔台的口径：
-- 买得起 = 纯白；买不起 = 深褐（MC 的 0x685E4A，深色底上偏暗、一眼能看出"点不了"）
local COL_ENCH_ON = E.COL_WHITE
local COL_ENCH_OFF = MakeColour(104, 94, 74, 255)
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
local X = E.X
local Y = E.Y
-- 晚绑定：80_clickdrop 比本文件晚加载，接口经 E 现取
local function CursorExchange(...) return E.CursorExchange(...) end
local function MoveContainerToBag(...) return E.MoveContainerToBag(...) end
-- 附魔闪光遮罩的子控件后缀（格图标名 + 后缀）：拆面板时要一起删掉
local GLINT_SUFFIX = "_GLINT"
-- ===== 版面：原版容器图实测坐标（单位 = 原版像素，绘制时 ×2）=====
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
        -- 按钮内的文字起点（相对按钮左上角）
        -- 只画一行名称，所以 y 直接从 1 挪到居中位置（1/9 是原来两行文字的排法）
        nameX = 20, nameY = 5,
        -- 需求 2026-12-01：附魔名再整体右移 3px、下移 2px。
        -- 单位是面板的实际渲染像素（原版像素 ×2 之后再补），字不再贴着行顶和等级符文
        nameDX = 3, nameDY = 2,
    },
    anvil = {
        bg = "MCFE_UI_ANVIL",
        slots = {
            { key = "left", x = 27, y = 47 },
            { key = "right", x = 76, y = 47 },
            { key = "result", x = 134, y = 47 },
        },
        -- dy 走渲染像素：名称框在 ×2 之后再下移 5px（与 nameDX / nameDY 同一口径）
        field = { x = 59, y = 20, w = 110, h = 16, dy = 5 },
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
-- 记录上限：设备被大量放置时不能无限增长
local MAX_RECORDS = 256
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
    return X + gx * 2, Y + gy * 2, (w or 16) * 2, (h or 16) * 2
end
-- 图标在格子里居中：原版 16x16 凹槽 -> 32x32 图标，四周各留 0
local function IconRect(gx, gy)
    return CellRect(gx, gy, 16, 16)
end
-- ===== 共同记录 =====
-- data.mcfEnchStation = { table = {["c:r"]=...}, anvil = {["c:r"]=...}, seeds = {["队伍"]=种子} }
-- 只在本框架的 data 里，键用字符串避免存档把数字键变成浮点。
local function KeyOf(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return nil end
    return tostring(math.floor(c)) .. ":" .. tostring(math.floor(r))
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
function ST.EnchRecord(create)
    if ST.cell == nil then return nil end
    local key = KeyOf(ST.cell.col, ST.cell.row)
    if key == nil then return nil end
    local root = Root(create)
    if root == nil then return nil end
    local field = (ST.enchKind == "anvil") and "anvil" or "table"
    local rec = root[field][key]
    if type(rec) == "table" then return rec end
    if create ~= true then return nil end
    if CountOf(root[field]) >= MAX_RECORDS then return nil end
    rec = { col = ST.cell.col, row = ST.cell.row }
    if field == "table" then
        rec.serial = 0
        rec.lapis = 0
        rec.shelves = ST.EnchCountShelves(rec.col, rec.row)
    end
    root[field][key] = rec
    return rec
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
local function Rules()
    local cfg = _G.MCF_ENCHANT_CONFIG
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
-- 确定性哈希：同种子同结果，联机各端不需要交换随机数
local function Hash(text, salt)
    local h = 2166136261
    local i
    for i = 1, #text do
        h = (h * 16777619 + string.byte(text, i) + (salt or 0)) % 4294967296
    end
    return math.floor(h)
end
-- 玩家种子的档位散列：种子做输入、物品名做盐。
-- 只要种子有效，同一件物品（含附魔书用的空书）在任何台面上都得到同一组档位。
local function SeedHash(seed, item, extra)
    return Hash(tostring(seed) .. "|" .. tostring(extra), Hash(item, 0))
end
-- 该物品能接受哪些词条（已排除同组互斥与已有词条）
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
-- 三档可选词条：由 (物品, 已有词条, 书架数, 台面自增号, 玩家种子) 确定性推出。
-- 种子有效时自增号退出散列，同一件物品的三档从此固定（拿起来再放也不重掷）。
function ST.EnchBuildOffers(item, ench, shelves, serial, seed)
    local out = {}
    local t = Rules()
    local options = type(t.Options) == "table" and t.Options or {}
    if type(item) ~= "string" or item == "" then return out end
    local isBook = (item == BOOK_ITEM)
    -- 需求 2026-12-01：物品上只要已经挂着词条，附魔台一档都不给（原版口径：
    -- 附魔台只收"干净"的物品，想叠词条得去铁砧合并）。
    -- 以前这里的 offers 只跳过已有词条、继续掷新的，等于一件剑能在台面上从头叠到尾。
    -- 空书例外：书本身没有词条字段，走"做成附魔书"那条独立入口。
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
    -- 唯一的随机入口：有种子的玩家走种子散列，其余沿用台面自增号
    local function Draw(extra)
        if seed > 0 then return SeedHash(seed, item, extra) end
        return Hash(item .. "|" .. extra, serial)
    end
    local taken = {}
    local i
    for i = 1, MAX_OFFERS do
        local opt = options[i]
        if type(opt) == "table" then
            local base = Draw(tostring(shelves) .. "|" .. tostring(i))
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
                    -- 随机数也从确定性哈希里取：联机各端点开看到的三档必须一模一样
                    if c1 > 0 and (Draw("x" .. i .. "|1") % 1000) < c1 * 1000 then
                        want = 1
                    end
                    if want == 1 and c2 > 0
                        and (Draw("x" .. i .. "|2") % 1000) < c2 * 1000 then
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
                local short, full = EnchText({ [id] = level }, id)
                out[#out + 1] = {
                    id = id, level = level,
                    levels = math.floor(tonumber(opt.levels) or 1),
                    lapis = math.floor(tonumber(opt.lapis) or 1),
                    ench = pack,
                    text = short,
                    full = full,
                }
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
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Validate) ~= "function" then return true end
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
    -- 空词条表归一成 nil：纯修理不该带着一张空表往下走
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
    local rec = ST.EnchRecord(false)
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
-- 写一格：本机立即生效（与箱子 / 熔炉同一条口径），再广播给其它端幂等覆盖。
-- 本机先写而不是等事件回环 —— 面板读的就是本机 data，界面没有延迟。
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
    local rec = ST.EnchRecord(false)
    if type(rec) ~= "table" then return false end
    local col, row = rec.col, rec.row
    if body == "lapis" then
        ST.EnchApplyTableLapis(col, row, math.max(0, count))
        ST.EnchBroadcast("MCF_EnchTableLapis",
            string.format("%d|%d|%d", col, row, math.max(0, count)))
        return true
    end
    if body == "item" then
        -- 放东西的人决定这组档位吃哪枚种子；收端按载荷里的 team/seed 复现同一组
        local team, seed = ST.EnchTeamSeed()
        ST.EnchApplyTableSet(col, row, stack, seed, team)
        ST.EnchBroadcast("MCF_EnchTableSet", table.concat({ tostring(col), tostring(row),
            tostring(team), tostring(seed), PackStack(stack) }, "|"))
        return true
    end
    if body == "left" or body == "right" then
        ST.EnchApplyAnvilSet(col, row, body, stack)
        ST.EnchBroadcast("MCF_EnchAnvilSet",
            table.concat({ tostring(col), tostring(row), body, PackStack(stack) }, "|"))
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
            local bx, by = X + b.x * 2, Y + b.y * 2
            local bw, bh = b.w * 2, b.h * 2
            if mx >= bx and mx < bx + bw and my >= by and my < by + bh then
                return "ench:btn" .. tostring(i)
            end
        end
    end
    local slots = g.slots
    local i
    for i = 1, #slots do
        local s = slots[i]
        local sx, sy = X + s.x * 2, Y + s.y * 2
        if mx >= sx and mx < sx + ICON and my >= sy and my < sy + ICON then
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
        return X + b.x * 2, Y + b.y * 2, b.w * 2, b.h * 2
    end
    local slots = g.slots
    local i
    for i = 1, #slots do
        if slots[i].key == body then
            return X + slots[i].x * 2, Y + slots[i].y * 2, ICON, ICON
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
    return X + px * 2, Y + py * 2, ICON, ICON
end
ST.EnchInvRect = InvRect
-- ===== 应用端（本机先写 / 其它端收到事件后也走这里）=====
-- 这些函数是**幂等覆盖**：同一个 payload 跑几次结果一样，各端因此不需要序号。
-- 台面格写入：重算书架与档位（书架数会因玩家拆/放书架而变，必须现算）。
-- seed / team 传 nil = 沿用记录上的旧值（收端载荷一定带）。
function ST.EnchApplyTableSet(col, row, stack, seed, team)
    local key = KeyOf(col, row)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.table[key]
    if type(rec) ~= "table" then
        if CountOf(root.table) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)),
            serial = 0, lapis = 0 }
        root.table[key] = rec
    end
    rec.item = (type(stack) == "table" and type(stack.item) == "string") and stack or nil
    if seed ~= nil then
        rec.seed = math.max(0, math.floor(tonumber(seed) or 0))
    elseif rec.seed == nil and rec.team ~= nil then
        -- 旧记录没有种子字段：按记录上的队伍补一次
        rec.seed = ST.EnchSeedOf(rec.team)
    end
    if team ~= nil then rec.team = math.floor(tonumber(team) or 0) end
    rec.shelves = ST.EnchCountShelves(rec.col, rec.row)
    rec.serial = math.floor(tonumber(rec.serial) or 0) + 1
    rec.offers = nil
    if rec.item ~= nil then
        rec.offers = ST.EnchBuildOffers(rec.item.item, rec.item.ench, rec.shelves,
            rec.serial, rec.seed)
        if #rec.offers == 0 then rec.offers = nil end
    end
    return true
end
function ST.EnchApplyTableLapis(col, row, count)
    local key = KeyOf(col, row)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.table[key]
    if type(rec) ~= "table" then
        if CountOf(root.table) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)),
            serial = 0, lapis = 0, shelves = ST.EnchCountShelves(col, row) }
        root.table[key] = rec
    end
    rec.lapis = math.max(0, math.floor(tonumber(count) or 0))
    return true
end
function ST.EnchApplyAnvilSet(col, row, side, stack)
    if side ~= "left" and side ~= "right" then return false end
    local key = KeyOf(col, row)
    if key == nil then return false end
    local root = Root(true)
    if root == nil then return false end
    local rec = root.anvil[key]
    if type(rec) ~= "table" then
        if CountOf(root.anvil) >= MAX_RECORDS then return false end
        rec = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)) }
        root.anvil[key] = rec
    end
    rec[side] = (type(stack) == "table" and type(stack.item) == "string") and stack or nil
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
-- 清记录（关闭 / 挖掉 / 换局）
function ST.EnchClearRecord(col, row)
    local key = KeyOf(col, row)
    if key == nil then return false end
    local root = Root(false)
    if root == nil then return false end
    root.table[key] = nil
    root.anvil[key] = nil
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
            { x = w, y = h, z = 0 }, { x = X, y = Y, z = 0 }, false)
    end
    if HasControl("", BG_CTL) then return true end
    MCF_Invoke(AddSpriteControl, "", BG_CTL, "MCF_GRID_TEX", ANCHOR_TL,
        { x = w, y = h, z = 0 }, { x = X, y = Y, z = 0 }, false)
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
            x, y = X + g.slots[i].x * 2, Y + g.slots[i].y * 2
            break
        end
    end
    if x == nil then return false end
    MCF_Invoke(AddSpriteControl, "", name, EMPTY_SPRITE, ANCHOR_TL,
        { x = ICON, y = ICON, z = 2 }, { x = x, y = y, z = 2 }, false)
    MCF_Invoke(AddTextControl, name, name .. COUNT_SUFFIX, "",
        ANCHOR_BR, { x = ICON - 3, y = ICON - 3, z = 3 }, false, "Normal")
    if type(ST.DurBarBuild) == "function" then
        ST.DurBarBuild(name, "ench_" .. body, ICON, ICON)
    end
    return true
end
-- 附魔台三档：整行精灵（三态可换）+ 行首等级符文 + 两行文字
local function AddButtons(g)
    local i
    for i = 1, #g.buttons do
        local b = g.buttons[i]
        local bx, by = X + b.x * 2, Y + b.y * 2
        local bw, bh = b.w * 2, b.h * 2
        MCF_Invoke(AddSpriteControl, "", BTN_PREFIX .. tostring(i),
            "MCFE_EBTN" .. tostring(i), ANCHOR_TL,
            { x = bw, y = bh, z = 1 }, { x = bx, y = by, z = 1 }, false)
        -- 等级符文：原版是 17x17 凹槽里的 16x16 图标
        MCF_Invoke(AddSpriteControl, "", LV_PREFIX .. tostring(i),
            "MCFE_LEVEL" .. tostring(i), ANCHOR_TL,
            { x = 32, y = 32, z = 2 },
            { x = X + b.lx * 2, y = Y + b.ly * 2, z = 2 }, false)
        -- 一行文字必须挂在行精灵下面（HUD 根节点的纯文本会被面板贴图盖住），
        -- 坐标相对行精灵左上角。只画名称，不再建"花费"那行文字控件。
        MCF_Invoke(AddTextControl, BTN_PREFIX .. tostring(i),
            BTN_PREFIX .. tostring(i) .. NAME_SUFFIX, "",
            ANCHOR_TL, { x = (g.nameX or 20) * 2 + (g.nameDX or 0),
                y = (g.nameY or 5) * 2 + (g.nameDY or 0), z = 3 },
            false, "Normal")
    end
end
-- 铁砧：名称框 + 错误斜纹 + 结果说明
local function AddField(g)
    local f = g.field
    if type(f) ~= "table" then return end
    local fx, fy = X + f.x * 2, Y + f.y * 2 + (tonumber(f.dy) or 0)
    local fw, fh = f.w * 2, f.h * 2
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
    if type(AddSpriteControl) ~= "function" then return false end
    local g = Geom()
    local w, h = E.W, E.H
    local ok = WithScreen(function()
        AddBackdrop(g, w, h)
        if not HasControl("", BG_CTL) then return false end
        -- 左上角装饰：书本插图（两种状态各一个控件，按格子里有没有物品切）
        if type(g.book) == "table" then
            local bk = g.book
            local maxW = bk.maxW * 2
            local maxH = (bk.bottom - bk.top) * 2
            local i
            for i = 1, #BOOK_SPRITES do
                local b = BOOK_SPRITES[i]
                local s = math.min(maxW / b.w, maxH / b.h)
                local bw = math.floor(b.w * s + 0.5)
                local bh = math.floor(b.h * s + 0.5)
                MCF_Invoke(AddSpriteControl, "", b.ctl, b.sprite, ANCHOR_TL,
                    { x = bw, y = bh, z = 1 },
                    { x = X + bk.cx * 2 - math.floor(bw / 2), y = Y + bk.bottom * 2 - bh, z = 1 },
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
        -- 状态行：只有铁砧要，挂在三格合成行下方（原版 y=66，行底 63），不压物品栏
        if ST.enchKind == "anvil" then
            MCF_Invoke(AddTextControl, BG_CTL, HINT_CTL, "", ANCHOR_TL,
                { x = 54, y = 132, z = 3 }, false, "Normal")
            SetColour(BG_CTL, HINT_CTL, COL_DARK)
        end
        -- 挂面板右上角：x 是从右边缘往内缩的量（与 DUI 的 StartPos 口径一致）
        MCF_Invoke(AddTextButtonControl, BG_CTL, CLOSE_CTL, LangPick("关闭", "Close"),
            ANCHOR_TR, { x = 8, y = 4, z = 4 }, false, "Normal")
        SetSize(BG_CTL, CLOSE_CTL, 60, 22)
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
-- 一帧静态遮罩就够表达"这件东西带词条"（面板不是逐帧刷新的）。
local glintState = {}
local function GlintSeriesOf(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" or stack.item == "" then
        return nil
    end
    if UnpackEnch(stack.ench) ~= nil then
-- 与物品定义 def.glint 同一口径："MCF_GLINT_" .. 大写物品名
        return "MCF_GLINT_" .. string.upper(stack.item)
    end
-- 附魔书本身没有词条字段，但一律闪光（含 ench_book_<词条>_<等级>）
    if string.find(stack.item, "^ench_book_", 1) ~= nil then return "MCF_GLINT_BOOK" end
    return nil
end
function ST.EnchGlintUpdate(parent, stack)
    if type(parent) ~= "string" or parent == "" then return end
    local facet = parent .. GLINT_SUFFIX
    local series = GlintSeriesOf(stack)
    if series == nil then
        if HasControl(parent, facet) and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, parent, facet, false)
        end
        return
    end
-- 静态取第 1 帧（45 帧是一圈流光，单帧就是一层紫膜，够认出"附魔了"）
    local sprite = series .. "_F01"
    if not HasControl(parent, facet) then
        if type(AddSpriteControl) ~= "function" then return end
        local ok = MCF_Invoke(AddSpriteControl, parent, facet, sprite, ANCHOR_TL,
            { x = ICON, y = ICON, z = 1 }, { x = 0, y = 0, z = 1 }, true)
        if not ok and not HasControl(parent, facet) then return end
        glintState[facet] = sprite
    elseif glintState[facet] ~= sprite then
        SetSprite(parent, facet, sprite)
        glintState[facet] = sprite
    end
    if type(ShowControl) == "function" then
        MCF_Invoke(ShowControl, parent, facet, true)
    end
end
local function PaintSlot(key)
    local body = ST.EnchKeyOf(key) or key
    local name = SLOT_PREFIX .. body
    local stack = nil
    if body == "result" then
        stack = ST.EnchAnvilResult(ST.EnchRecord(false))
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
        ST.DurBarUpdate(name, "ench_" .. body, ST.BarFracOf(stack), ICON, ICON)
    end
    ST.EnchGlintUpdate(name, stack)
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
        -- 需求 2026-12-01：悬停行不再把文字染黑（淡紫底上照样用白字 / 深褐字），
        -- 仍按原版口径分两档：买得起 = 白、买不起 = 深褐
        local colour = ok and COL_ENCH_ON or COL_ENCH_OFF
        if type(pick) == "table" then
            -- 只写词条名（高档可能并列两条）；"花费 N 青金石 + N 级"那一行已删，
            -- 买不买得起靠按钮底色深浅 + 文字色分辨，不再占一行字
            SetText(rowCtl, name, Truncate(pick.text or MCF_ENCH.Line(pick.id, pick.level) or pick.id, 78))
            SetColour(rowCtl, name, colour)
        else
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
function ST.EnchRefresh()
    if ST.visible ~= true or ST.built ~= true then return false end
    local g = Geom()
    local rec = ST.EnchRecord(false)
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
-- 扣经验：走 _MCF 的共同事件入口（各端同时扣，token 保证只扣一次）。
-- 只在物理帧调用 —— 按键回调里跨模组调用会被引擎丢弃。
local function XpSpend(pid, levels, token)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1, "MCF_XP_Spend",
        { string.format("%d|%d|%s", math.floor(tonumber(pid) or 0),
            math.floor(tonumber(levels) or 0), tostring(token)) }, nil)
    return ok and ret == true
end
-- 发一件带附魔/耐久的物品给玩家（写入空槽并广播）
local function GiveEnchanted(pid, item, count, dur, ench)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local pack = ench
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        pack = MCF_ENCH.Pack(ench)
    end
    -- 参数表是按连续数组 unpack 过去的：中间留一个 nil 洞，它后面的附魔包
    -- 会被整段截掉 —— 表现就是"取出来的东西没有词条"。没带耐久按满耐久补齐。
    local d = tonumber(dur)
    if d == nil then d = math.floor(tonumber(B.MaxDurOf(item)) or 0) end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "actors_inventory_give_enchanted",
        { math.floor(tonumber(pid) or 0), item, math.floor(tonumber(count) or 1), d, pack }, nil)
    return ok and ret == true
end
-- 世界坐标：附魔写入失败时把物品散落回方块位置
local function CellWorld(rec)
    if type(rec) ~= "table" then return nil, nil end
    return B.WorldFromCell(rec.col, rec.row)
end
-- 自增序号：写在共同 data 里，各端算出来一致（token 唯一性靠它）
local function NextSeq()
    local root = Root(true)
    if root == nil then return 0 end
    root.seq = math.floor(tonumber(root.seq) or 0) + 1
    return root.seq
end
-- ===== 玩家附魔种子 =====
-- 存在 seeds 里，不随台面记录删除；开局帧 1 统一初始化，之后每次附魔成功换一枚。
local SEED_DEFAULT_MAX = 2147483647
-- 配置里的种子参数（缺配置时按默认）
local function SeedRules()
    local t = Rules()
    local cfg = type(t) == "table" and type(t.Seed) == "table" and t.Seed or nil
    return cfg or { Enabled = true, Max = SEED_DEFAULT_MAX }
end
local function SeedLimit()
    local cfg = SeedRules()
    local maxSeed = math.floor(tonumber(cfg.Max) or SEED_DEFAULT_MAX)
    if maxSeed < 2 or maxSeed > SEED_DEFAULT_MAX then maxSeed = SEED_DEFAULT_MAX end
    return maxSeed
end
-- 本机队伍号；观战 / 回放 / 界面未就绪时返回 0
function ST.EnchLocalTeam()
    local team = 0
    if type(GetLocalTeamId) == "function" then
        local ok, value = MCF_Invoke(GetLocalTeamId)
        if ok then team = math.floor(tonumber(value) or 0) end
    end
    if team < 0 then team = 0 end
    return team
end
-- 某队的种子；没有返回 0
function ST.EnchSeedOf(teamId)
    local team = math.floor(tonumber(teamId) or 0)
    if team <= 0 then return 0 end
    local root = Root(false)
    if type(root) ~= "table" or type(root.seeds) ~= "table" then return 0 end
    local seed = math.floor(tonumber(root.seeds[tostring(team)]) or 0)
    if seed < 0 or seed > SEED_DEFAULT_MAX then return 0 end
    return seed
end
-- 本机队伍与它的种子（没有就当场掷一枚；关掉开关就一律按 0 走旧逻辑）
function ST.EnchTeamSeed()
    local team = ST.EnchLocalTeam()
    if SeedRules().Enabled == false then return team, 0 end
    return team, ST.EnchSeedEnsure(team)
end
-- 幂等写入：本机先写与广播收端走同一入口
function ST.EnchSeedApply(teamId, seed)
    local team = math.floor(tonumber(teamId) or 0)
    local value = math.floor(tonumber(seed) or 0)
    if team <= 0 or value <= 0 or value > SEED_DEFAULT_MAX then return false end
    local root = Root(true)
    if type(root) ~= "table" then return false end
    if type(root.seeds) ~= "table" then root.seeds = {} end
    root.seeds[tostring(team)] = value
    return true
end
-- 掷种子：本地随机不进共享确定性流，结果靠广播统一（与爆炸掉落同一口径）
local function RollSeed()
    local maxSeed = SeedLimit()
    if type(GetRandomIntegerLocal) == "function" then
        local ok, value = MCF_Invoke(GetRandomIntegerLocal, 1, maxSeed)
        if ok and type(value) == "number" and value == value then
            local n = math.floor(value)
            if n >= 1 and n <= maxSeed then return n end
        end
    end
    if type(GetRandomFloatLocal) == "function" then
        local ok, value = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if ok and type(value) == "number" and value == value then
            if value < 0 then value = 0 end
            if value >= 1 then value = 0.999999 end
            return math.floor(value * maxSeed) + 1
        end
    end
    -- 两条本地随机接口都没有时按共享帧派生，至少能拿到一个非零值
    return (Hash(tostring(ST.frame or 0), 7919) % maxSeed) + 1
end
-- 确保本队有种子：没有就掷一枚、本机先写、再广播。新开局由帧 1 统一初始化，这里是兜底
function ST.EnchSeedEnsure(teamId)
    local team = math.floor(tonumber(teamId) or 0)
    if team <= 0 then return 0 end
    if SeedRules().Enabled == false then return 0 end
    local seed = ST.EnchSeedOf(team)
    if seed > 0 then return seed end
    seed = RollSeed()
    if seed <= 0 then return 0 end
    ST.EnchSeedApply(team, seed)
    ST.EnchBroadcast("MCF_EnchSeed", tostring(team) .. "|" .. tostring(seed))
    STLog("ench seed team=" .. tostring(team) .. " seed=" .. tostring(seed))
    return seed
end
-- 换一枚新种子（每次附魔成功）：本机掷 + 广播，收端覆盖写
function ST.EnchSeedReroll(teamId)
    local team = math.floor(tonumber(teamId) or 0)
    if team <= 0 then return 0 end
    if SeedRules().Enabled == false then return 0 end
    local seed = RollSeed()
    if seed <= 0 then return 0 end
    ST.EnchSeedApply(team, seed)
    ST.EnchBroadcast("MCF_EnchSeed", tostring(team) .. "|" .. tostring(seed))
    STLog("ench seed reroll team=" .. tostring(team) .. " seed=" .. tostring(seed))
    return seed
end
-- 新开局第一帧：给所有队伍各掷一枚种子。
-- 各端同帧、同顺序、同次数取同步随机，结果天然一致，所以这里不广播。
function ST.EnchSeedInitAll()
    local root = Root(true)
    if root == nil then return false end
    if type(root.seeds) ~= "table" then root.seeds = {} end
    if SeedRules().Enabled == false then return false end
    if type(GetTeamCount) ~= "function" or type(GetTeamId) ~= "function"
        or type(GetRandomInteger) ~= "function" then
        return false
    end
    local maxSeed = SeedLimit()
    local okCount, count = MCF_Invoke(GetTeamCount)
    count = okCount and math.floor(tonumber(count) or 0) or 0
    local i
    for i = 0, count - 1 do
        local okId, value = MCF_Invoke(GetTeamId, i)
        local team = okId and math.floor(tonumber(value) or 0) or 0
-- 不论是否写表，每个队伍都要取一次，保证各端随机序列的消费次数一致
        local okSeed, rolled = MCF_Invoke(GetRandomInteger, 1, maxSeed, "mcf enchant seed")
        local seed = okSeed and math.floor(tonumber(rolled) or 0) or 0
        if team > 0 and seed > 0 and root.seeds[tostring(team)] == nil then
            root.seeds[tostring(team)] = seed
        end
    end
    STLog("ench seed init teams=" .. tostring(count))
    return true
end
-- 确认附魔（物理帧）：扣经验 -> 写词条 -> 扣青金石 -> 重算档位 -> 广播
function ST.EnchApply(option)
    local rec = ST.EnchRecord(false)
    if type(rec) ~= "table" or type(rec.item) ~= "table" then return false end
    -- 需求 2026-12-01：已有词条的物品不允许再进附魔台结算。
    -- EnchBuildOffers 已经不给档位了，这里再挡一道 —— 老存档里遗留的 offers、
    -- 或者面板打开期间词条被别的端改掉，都不能靠旧档位白拿一条词条。
    if rec.item.item ~= BOOK_ITEM then
        local have = UnpackEnch(rec.item.ench)
        if have ~= nil then
            ST.status = LangPick("这件物品已经带附魔了，附魔台不能重复附魔",
                "This item is already enchanted")
            ST.statusColour = nil
            ST.statusUntil = (ST.frame or 0) + 90
            STLog("ench denied already-enchanted item=" .. tostring(rec.item.item))
            return false
        end
    end
    local offers = rec.offers
    if type(offers) ~= "table" then return false end
    local pick = offers[math.floor(tonumber(option) or 0)]
    if type(pick) ~= "table" then return false end
    local lapis = math.floor(tonumber(rec.lapis) or 0)
    local needLapis = math.floor(tonumber(pick.lapis) or 0)
    if lapis < needLapis then
        ST.status = string.format(LangPick("青金石不足（需要 %d，你有 %d）", "Not enough lapis (need %d, have %d)"),
            needLapis, lapis)
        ST.statusColour = nil
        ST.statusUntil = (ST.frame or 0) + 90
        STLog("ench denied lapis need=" .. tostring(needLapis) .. " have=" .. tostring(lapis))
        return false
    end
    local pid = B.PlayerId()
    if pid == nil then return false end
    local token = string.format("encl_%d_%d", math.floor(pid), NextSeq())
    if XpSpend(pid, pick.levels, token) ~= true then
        local need = math.floor(tonumber(pick.levels) or 0)
        local have = math.floor(tonumber(ST.enchLevel) or 0)
        ST.status = string.format(LangPick("经验等级不足（需要 %d 级，你有 %d 级）", "Not enough levels (need %d, have %d)"),
            need, have)
        ST.statusColour = nil
        ST.statusUntil = (ST.frame or 0) + 90
        STLog("ench denied xp need=" .. tostring(need) .. " have=" .. tostring(have))
        return false
    end
    local isBook = (rec.item.item == BOOK_ITEM)
    -- 一档可能带多条词条（第 2/3 档有概率多给），把它们全部并进去
    local add = {}
    local id, level
    local pickEnch = type(pick.ench) == "table" and pick.ench or nil
    if pickEnch ~= nil then
        for id, level in pairs(pickEnch) do add[id] = math.floor(tonumber(level) or 1) end
    end
    if add[pick.id] == nil then add[pick.id] = math.floor(tonumber(pick.level) or 1) end
    -- 主词条已在同级：往上升一级（原版"同名同级的第二条可以叠上去"）
    local cap = MCF_ENCH.MaxLevel(pick.id) or 1
    local curEnch = type(rec.item.ench) == "table" and rec.item.ench or {}
    local cur = tonumber(curEnch[pick.id]) or 0
    local target = math.min(cap, math.max(cur, add[pick.id]))
    if target <= cur then target = math.min(cap, cur + 1) end
    add[pick.id] = target
    local stack = nil
    local applied = nil
    if isBook then
        -- 书 -> 附魔书：整个物品换掉，词条写在物品 id 里（与 02_register 的注册规则一致，
        -- 悬停提示本来就会从 id 反解词条，不需要再挂 ench 字段）
        local bookItem = BookItemOf(pick.id, target)
        if bookItem == nil then return false end
        stack = { item = bookItem, count = 1 }
        applied = { [pick.id] = target }
        -- 万一格子里是一整摞（老存档 / Shift 搬进来的），多出来的书退回背包，不能吞物品
        local extra = math.floor(tonumber(rec.item.count) or 1) - 1
        if extra > 0 then GiveEnchanted(pid, BOOK_ITEM, extra, nil, nil) end
    else
        local ench = MergeEnch(rec.item.ench, add)
        if MCF_ENCH.Validate(rec.item.item, ench) ~= true then
-- 以前这里是静默 return：界面上什么都不发生，玩家只会以为"点了没用"
            ST.status = LangPick("这件物品不能再附魔了", "Cannot enchant this item")
            ST.statusColour = nil
            ST.statusUntil = (ST.frame or 0) + 90
            STLog("ench invalid item=" .. tostring(rec.item.item) .. " id=" .. tostring(pick.id))
            return false
        end
        stack = { item = rec.item.item, count = rec.item.count,
            dur = rec.item.dur, ench = ench }
        applied = ench
    end
    -- 成功就换新种子：本次重算与广播都带上它，收端不依赖两个包的先后
    local team = ST.EnchLocalTeam()
    local seed = ST.EnchSeedReroll(team)
    ST.EnchApplyTableSet(rec.col, rec.row, stack, seed, team)
    ST.EnchApplyTableLapis(rec.col, rec.row, math.max(0, lapis - math.floor(pick.lapis or 0)))
    ST.EnchBroadcast("MCF_EnchTableSet", table.concat({ tostring(rec.col),
        tostring(rec.row), tostring(team), tostring(seed), PackStack(stack) }, "|"))
    ST.EnchBroadcast("MCF_EnchTableLapis", string.format("%d|%d|%d", rec.col, rec.row,
        math.max(0, lapis - math.floor(pick.lapis or 0))))
-- 成功回执：以前点完附魔界面上什么都不变（格子图标一模一样），玩家只能靠猜。
-- 现在提示行闪一条"附魔成功：锋刃 I"，格子里那件东西也会叠一层闪光。
    local _, line = EnchText(applied, pick.id)
    ST.status = line ~= nil
        and string.format(LangPick("附魔成功：%s", "Enchanted: %s"), line)
        or LangPick("附魔成功", "Enchanted")
    ST.statusColour = COL_OK_DARK
    ST.statusUntil = (ST.frame or 0) + 120
    STLog("ench applied id=" .. tostring(pick.id) .. " lv=" .. tostring(target)
        .. " on=" .. tostring(rec.item.item))
    ST.EnchRefresh()
    return true
end
-- 取走铁砧结果（物理帧）：扣经验 -> 发物品 -> 清两格 -> 广播
function ST.EnchTake()
    local rec = ST.EnchRecord(false)
    if type(rec) ~= "table" then return false end
    local result = ST.EnchAnvilResult(rec)
    if type(result) ~= "table" then return false end
    -- 隔离判定在结果里已经成立，这里再挡一道：绝不把混了别的装备大类的词条发出去
    if result.blocked == true then
        ST.status = LangPick("该附魔与这件装备的类型不符", "Enchantment doesn't fit this item")
        ST.statusColour = nil
        ST.statusUntil = (ST.frame or 0) + 90
        STLog("anvil denied type-mismatch")
        return false
    end
    local pid = B.PlayerId()
    if pid == nil then return false end
    local token = string.format("avlt_%d_%d", math.floor(pid), NextSeq())
    if XpSpend(pid, result.levels, token) ~= true then
        local need = math.floor(tonumber(result.levels) or 0)
        local have = math.floor(tonumber(ST.enchLevel) or 0)
        ST.status = string.format(LangPick("经验等级不足（需要 %d 级，你有 %d 级）", "Not enough levels (need %d, have %d)"),
            need, have)
        ST.statusColour = nil
        ST.statusUntil = (ST.frame or 0) + 90
        STLog("anvil denied xp need=" .. tostring(need) .. " have=" .. tostring(have))
        return false
    end
    if GiveEnchanted(pid, result.item, result.count, result.dur, result.ench) ~= true then
        -- 背包满了：散落回铁砧旁边，绝不吞掉
        local wx, wy = CellWorld(rec)
        if wx ~= nil then
            B.DropItem(result.item, result.count, wx, wy,
                string.format("enchout_%d_%d_%d", rec.col, rec.row, NextSeq()),
                result.dur, result.ench)
        end
    end
    -- 这次出货真的多出/升级了词条，才算一次附魔成功：换新种子（附魔台在 EnchApply 里换）
    local leftEnch = type(rec.left) == "table" and rec.left.ench or nil
    if PackEnch(result.ench) ~= PackEnch(leftEnch) then
        ST.EnchSeedReroll(ST.EnchLocalTeam())
    end
    ST.EnchApplyAnvilSet(rec.col, rec.row, "left", nil)
    ST.EnchApplyAnvilSet(rec.col, rec.row, "right", nil)
    ST.EnchBroadcast("MCF_EnchAnvilSet", table.concat({ tostring(rec.col),
        tostring(rec.row), "left", "" }, "|"))
    ST.EnchBroadcast("MCF_EnchAnvilSet", table.concat({ tostring(rec.col),
        tostring(rec.row), "right", "" }, "|"))
    ST.EnchRefresh()
    return true
end
-- 物理帧：消费排队中的结算请求（按键回调只登记，不做跨模组调用）
function ST.EnchFlushQueue()
    local q = ST.enchQueue
    if type(q) ~= "table" or #q == 0 then return end
    ST.enchQueue = nil
    local i
    for i = 1, #q do
        local job = q[i]
        local ok, err
        if job.kind == "apply" then
            ok, err = pcall(ST.EnchApply, job.option)
        elseif job.kind == "take" then
            ok, err = pcall(ST.EnchTake)
        end
        if not ok then STLog("ench-job failed: " .. tostring(err)) end
    end
end
-- ===== 点击 / 丢弃 / 数字键 / 悬停 =====
-- 点击一个附魔格：档位按钮与结果格排队结算，其余走框架那一份光标交换
function ST.EnchClick(key, right)
    local body = ST.EnchKeyOf(key) or key
    if type(body) ~= "string" then return false end
    local btn = tonumber(body:match("^btn(%d+)$"))
    if btn ~= nil then
        -- 需求 2026-12-01：物品已带词条时连排队都不排（面板上的档位已按空档位画）
        local rec = ST.EnchRecord(false)
        if type(rec) == "table" and type(rec.item) == "table"
            and rec.item.item ~= BOOK_ITEM and UnpackEnch(rec.item.ench) ~= nil then
            return false
        end
        ST.enchQueue = ST.enchQueue or {}
        ST.enchQueue[#ST.enchQueue + 1] = { kind = "apply", option = btn }
        return true
    end
    if body == "result" then
        ST.enchQueue = ST.enchQueue or {}
        ST.enchQueue[#ST.enchQueue + 1] = { kind = "take" }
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
    local rec = ST.EnchRecord(false)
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
        local rec = ST.EnchRecord(false)
        local pick = type(rec) == "table" and type(rec.offers) == "table"
            and rec.offers[btn] or nil
        if type(pick) ~= "table" then return nil end
        local item = type(rec.item) == "table" and rec.item.item or nil
        if item == nil then return nil end
        return {
            key = key, item = item, count = rec.item.count,
            label = pick.full or pick.text or MCF_ENCH.Line(pick.id, pick.level),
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
    if ST.visible then ST.Close() end
    ST.enchKind = kind
    ST.kind = "ench"
    ST.cell = { col = math.floor(tonumber(col)), row = math.floor(tonumber(row)) }
    ST.pid = B.PlayerId()
    ST.status = ""
    ST.enchQueue = nil
    ST.enchHoverBtn = nil
    -- 先取一次等级：Build 之后立刻 Refresh，晚一拍会先闪一帧 "0 级"
    if type(ST.EnchPullLevel) == "function" then MCF_Invoke(ST.EnchPullLevel) end
    -- 记录必须先就位：Build 之后第一帧 Refresh 就要读它
    if ST.EnchRecord(true) == nil then
        ST.enchKind, ST.kind, ST.cell = nil, nil, nil
        return false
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
    if type(ST.cell) == "table" then
        ST.enchClosePending = { col = ST.cell.col, row = ST.cell.row,
            kind = ST.enchKind, tries = 0 }
    end
    ST.EnchDestroy()
    ST.enchKind = nil
    ST.enchQueue = nil
    ST.enchHoverBtn = nil
    return true
end
-- 物理帧：把关闭时没交出去的台面物品交给主人；背包满了就散落回方块旁
function ST.EnchFlushClose()
    local job = ST.enchClosePending
    if type(job) ~= "table" then return end
    ST.enchClosePending = nil
    local key = KeyOf(job.col, job.row)
    if key == nil then return end
    local root = Root(false)
    if root == nil then return end
    local rec = nil
    if job.kind == "anvil" then
        rec = root.anvil[key]
    else
        rec = root.table[key]
    end
    if type(rec) ~= "table" then return end
    local pid = math.floor(tonumber(ST.pid) or 0)
    local wx, wy = B.WorldFromCell(rec.col, rec.row)
    local function ReturnStack(stack, tag)
        if type(stack) ~= "table" or type(stack.item) ~= "string" then return end
        if pid > 0 and GiveEnchanted(pid, stack.item, stack.count or 1, stack.dur, stack.ench) then
            return
        end
        if wx == nil then return end
        B.DropItem(stack.item, stack.count or 1, wx, wy,
            string.format("enchreturn_%d_%d_%s", rec.col, rec.row, tag), stack.dur, stack.ench)
    end
    if job.kind == "anvil" then
        ReturnStack(rec.left, "L")
        ReturnStack(rec.right, "R")
    else
        ReturnStack(rec.item, "I")
        local lapis = math.floor(tonumber(rec.lapis) or 0)
        if lapis > 0 then ReturnStack({ item = "lapis_lazuli", count = lapis }, "P") end
    end
    root.table[key] = nil
    root.anvil[key] = nil
    STLog("ench-close-return col=" .. tostring(job.col) .. " row=" .. tostring(job.row))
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
-- 与箱子同一条路径：格内物品散落回方块位置，记录无条件清掉（各端都必须清，
-- 否则记录会分叉出"看不见但还在"的台面）。掉落 key 由引擎给的 seed 派生，
-- 各端算出同一个 key，生成天然幂等。返回散落件数。
function ST.EnchOnBroken(name, col, row, seed)
    local key = KeyOf(col, row)
    if key == nil then return 0 end
    local root = Root(false)
    if root == nil then return 0 end
    local isAnvil = (name == "anvil")
    local rec = isAnvil and root.anvil[key] or root.table[key]
    if type(rec) ~= "table" then
        -- 记录可能已经不在了（面板关过 / 别的端先处理）：清干净即可
        root.table[key] = nil
        root.anvil[key] = nil
        return 0
    end
    local wx, wy = B.WorldFromCell(rec.col, rec.row)
    local stamp = tostring(seed or "0")
    local count = 0
    local function Scatter(stack, tag)
        if type(stack) ~= "table" or type(stack.item) ~= "string" then return end
        if wx == nil then return end
        local n = math.max(1, math.floor(tonumber(stack.count) or 1))
        B.DropItem(stack.item, n, wx, wy,
            string.format("enchbrk_%d_%d_%s_%s", rec.col, rec.row, stamp, tag), stack.dur, stack.ench)
        count = count + n
    end
    if isAnvil then
        Scatter(rec.left, "L")
        Scatter(rec.right, "R")
    else
        Scatter(rec.item, "I")
        local lapis = math.floor(tonumber(rec.lapis) or 0)
        if lapis > 0 then Scatter({ item = "lapis_lazuli", count = lapis }, "P") end
    end
    root.table[key] = nil
    root.anvil[key] = nil
    STLog("ench-broken name=" .. tostring(name) .. " col=" .. tostring(col)
        .. " row=" .. tostring(row) .. " dropped=" .. tostring(count))
    return count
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
