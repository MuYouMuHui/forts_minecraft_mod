-- scripts/bedwars/shop_catalog.lua —— 起床战争商店目录编译器（C-SHOP-CATALOG@1）
-- 职责（只做这些，不建控件、不读 data、不发事件）：
-- 1) 读 config/bedwars_shop.lua 的 Pages（schema v2）→ 归一化 / 校验 / 诊断
-- 2) 按 34 个商品槽（1..30 + 32..35）摊平，单页超过 34 件自动续页
-- 3) 派生 Grid.BedWarsShopConfig.SKUs（旧结构，供 04_tooltip / MCF_BW_Buy 使用）
-- 4) 物品校验（只读注册表，禁止调用会自动登记未知物品的接口）
-- 5) SelfTest：纯合成配置自检，跑完恢复现场
-- ★ 两条派生路径（硬约束）：
-- 装载期 CompileStructure() —— 只做结构 + 槽位归一化，**不校验物品**
-- （此时物品注册表还没就绪）；派生 SKUs 保证
-- 既有 04_tooltip 从第 0 帧起就能读到 grant/price。
-- 首个床战物理帧 Validate() —— 物品校验 + 剔除 invalid + 重建 SKUs + 写日志。
-- ★ 热重载：引擎禁止运行期 dofile（见 08_ui_parts.lua 注释），改配置文件必须
-- 重载模组 / 重进对局。Rebuild() 只对「内存里已装载的配置表」重编译。
-- ★ 任何配置错误都不得崩溃：CompileStructure / Validate 内部都用 pcall 兜底，
-- 最差降级为「1 个空页」。
-- Lua 5.1：无 goto / 位运算 / table.unpack（用 unpack）。
Grid = Grid or {}
Grid.BedWarsShopCatalog = Grid.BedWarsShopCatalog or {}
local C = Grid.BedWarsShopCatalog
-- 1. 常量（T2 只读引用，禁止各自硬编码）
local COLS = 6
local ROWS = 6
local SLOTS = 36
local ITEM_SLOTS = 34
local PREV_POS = 31
local NEXT_POS = 36
C.COLS = COLS
C.ROWS = ROWS
C.SLOTS = SLOTS
C.ITEM_SLOTS = ITEM_SLOTS
C.PREV_POS = PREV_POS
C.NEXT_POS = NEXT_POS
-- 单个来源页最多续成多少段（防御性上限：配置写飞时不至于生成无限页）
C.MAX_SEGMENTS = 64
-- 面板几何默认值（与 config/bedwars_shop.lua 的 Panel 默认值逐字一致）
local DEFAULT_PANEL = {
    x = 350, y = 75,
    scale = 2,
    cell = 48, icon = 44,
    cols = 6, rows = 6,
    padX = 14, padY = 14,
    titleH = 34, footerH = 30,
    titleStyle = "Normal", textStyle = "Normal",
    zBase = 20,
}
-- 2. 内部状态（SelfTest 会整体保存 / 恢复这几个表引用）
local pageList = {}    -- array<ShopPage>，1..N，N >= 1
local pageOrder = {}   -- [pageNo] = array<SkuRef>（页内声明顺序）
local pageMeta = {}    -- [pageNo] = { source_id, label, label_key }
local skuList = {}     -- array<SkuRef>（含 invalid，供 Validate 遍历）
local skuMeta = {}     -- [skuId] = { label, label_key, desc, desc_key }
local skuIndex = {}    -- [skuId] = SkuRef（只含 invalid ~= true）
local diagnostics = {}
local compiledFlag = false
local validatedFlag = false
local revisionNo = 0
-- 推迟校验的日志只打一次（Ensure 每帧重试时不刷屏）
local deferredLogged = false
C.diagnostics = diagnostics
C.revision = revisionNo
-- 3. 纯工具函数
local function ToInt(value)
    local n = tonumber(value)
    if n == nil then return nil end
    if n ~= n then return nil end   -- NaN
    return math.floor(n)
end
local function IsWholeNumber(value)
    local n = tonumber(value)
    if n == nil or n ~= n then return false end
    return n == math.floor(n)
end
local function IsNonEmptyString(value)
    return type(value) == "string" and value ~= ""
end
-- 合法 id：非空、只含字母 / 数字 / 下划线（与契约 ^[%w_]+$ 一致）
local function IsValidId(value)
    if type(value) ~= "string" or value == "" then return false end
    return string.match(value, "^[%w_]+$") ~= nil
end
-- 取语言文案：MCF_Language.GetOr(key, nil)；缺 key / 缺语言模块返回空串
local function LangText(key)
    if type(key) ~= "string" or key == "" then return "" end
    if type(MCF_Language) ~= "table" or type(MCF_Language.GetOr) ~= "function" then
        return ""
    end
    local ok, text = MCF_Invoke(MCF_Language.GetOr, key, nil)
    if ok and type(text) == "string" and text ~= "" then return text end
    return ""
end
-- 当前物品文案语言：zh / en / ru（识别不了按英文兜底，与物品系统一致）
local function CurrentLangMode()
    local name = ""
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        name = string.lower(MCF_Language.current)
    end
    if name == "chinese" then return "zh" end
    if name == "russian" then return "ru" end
    -- MCF_Language 还没认出语言时，用日志器已确认的结果兜底一次
    if name == "" and type(MCFLog) == "table" and type(MCFLog.IsChinese) == "function" then
        local ok, isCn = MCF_Invoke(MCFLog.IsChinese)
        if ok and isCn == true then return "zh" end
    end
    return "en"
end
-- 物品显示名（只读查表，绝不调用 mcf_items_define / mcf_items_max_stack）：
-- 当前语言的物品文案表 -> 已登记定义 -> 配置主表 -> 方块名 -> ""
local function ItemName(item)
    if type(item) ~= "string" or item == "" then return "" end
    local cfg = (type(MCFItems) == "table") and MCFItems.Config or nil
    local mode = CurrentLangMode()
    local langTable = nil
    if type(cfg) == "table" then
        if mode == "ru" then
            langTable = cfg.ItemsRu
        elseif mode == "en" then
            langTable = cfg.ItemsEn
        end
    end
    local def = (type(langTable) == "table") and langTable[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.label) then return def.label end
    local items = (type(MCFItems) == "table") and MCFItems.items or nil
    def = (type(items) == "table") and items[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.label) then return def.label end
    def = (type(cfg) == "table" and type(cfg.Items) == "table") and cfg.Items[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.label) then return def.label end
    local blocks = (type(Blocks) == "table") and Blocks.byName or nil
    def = (type(blocks) == "table") and blocks[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.name) then return def.name end
    return ""
end
-- 物品描述（只读查表，绝不调用 mcf_items_define / mcf_items_max_stack）：
-- 当前语言的物品文案表 -> 已登记定义 -> 配置主表。
-- 与背包 JEI 提示（04_tooltip.lua TooltipLines 的 DescriptionOf 兜底）同一真源，
-- 只是这里按契约改成字典访问 —— LangDef 的 en/ru 覆盖不落盘到登记表，
-- 所以多语言要按当前语言先查 ItemsEn / ItemsRu 覆盖表。
local function ItemDescription(item)
    if type(item) ~= "string" or item == "" then return "" end
    local cfg = (type(MCFItems) == "table") and MCFItems.Config or nil
    local mode = CurrentLangMode()
    local langTable = nil
    if type(cfg) == "table" then
        if mode == "ru" then
            langTable = cfg.ItemsRu
        elseif mode == "en" then
            langTable = cfg.ItemsEn
        end
    end
    local def = (type(langTable) == "table") and langTable[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.description) then return def.description end
    local items = (type(MCFItems) == "table") and MCFItems.items or nil
    def = (type(items) == "table") and items[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.description) then return def.description end
    def = (type(cfg) == "table" and type(cfg.Items) == "table") and cfg.Items[item] or nil
    if type(def) == "table" and IsNonEmptyString(def.description) then return def.description end
    return ""
end
-- 方块描述：Blocks.byName[item] 的 description / description_key 经语言表取
-- （与 04_tooltip.lua TooltipLines 第 5 步的方块兜底同一条链）
local function BlockDescription(item)
    if type(item) ~= "string" or item == "" then return "" end
    local blocks = (type(Blocks) == "table") and Blocks.byName or nil
    local def = (type(blocks) == "table") and blocks[item] or nil
    if type(def) ~= "table" then return "" end
    if IsNonEmptyString(def.description) then return def.description end
    return LangText(def.description_key)
end
-- 物品是否存在（只读四级判定链，见 plan §2.2.3）：
-- 1 MCFItems.items[item]
-- 2 Blocks.byName[item]
-- 3 MCFItems.Config.Items[item]（声明了但尚未登记的内置物品）
-- 4 皆否 -> false
-- ★ 已知陷阱：mcf_items_max_stack / mcf_items_define 会对未知物品自动登记
-- 一条默认定义（02_simulation.lua:521 / 01_definitions.lua:226），
-- 用它们判存在会把非法 ID 变成合法商品。这里一律只用字典查询。
local function ItemExists(item)
    if type(item) ~= "string" or item == "" then return false end
    local items = (type(MCFItems) == "table") and MCFItems.items or nil
    if type(items) == "table" and items[item] ~= nil then return true end
    local blocks = (type(Blocks) == "table") and Blocks.byName or nil
    if type(blocks) == "table" and blocks[item] ~= nil then return true end
    local cfg = (type(MCFItems) == "table") and MCFItems.Config or nil
    local list = (type(cfg) == "table") and cfg.Items or nil
    if type(list) == "table" and list[item] ~= nil then return true end
    return false
end
-- 附魔拓展（_MCF_enchant）是否装载：团队附魔增效商品依赖它的词条与界面。
-- 判据优先问物品模块的 EnchantAddonActive（编号 / 名字两种写法都试过），
-- 拿不到引擎结论时按"已装载"处理 —— 宁可放行也不要误禁。
local function EnchantAddonActive()
    if type(MCFItems) == "table" and type(MCFItems.EnchantAddonActive) == "function" then
        local ok, active = MCF_Invoke(MCFItems.EnchantAddonActive)
        if ok and active ~= nil then return active == true end
    end
    if type(ModActive) ~= "function" then return true end
    local numbered, named
    local ok, active = MCF_Invoke(ModActive, "3850058325")
    if ok then numbered = active == true end
    ok, active = MCF_Invoke(ModActive, "_MCF_enchant")
    if ok then named = active == true end
    if numbered == true or named == true then return true end
    if numbered == false or named == false then return false end
    return true
end
-- 取配置表（缺失时补一个空表，保证后续一定拿到 table）
local function Cfg()
    if type(Grid) ~= "table" then return nil end
    local cfg = Grid.BedWarsShopConfig
    if type(cfg) ~= "table" then
        cfg = {}
        Grid.BedWarsShopConfig = cfg
    end
    return cfg
end
-- 商店标题（空页 / 越界页名的非空兜底）
local function ShopTitle()
    local text = LangText("mcf_shop_title")
    if text ~= "" then return text end
    return "Shop"
end
-- 4. 日志与诊断
local function LogLine(text, toFile)
    local message = tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok, wrote = MCF_Invoke(MCFLog.Write, "[MCF.BWShopCatalog] ", message, toFile == true)
        if ok and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.BWShopCatalog] " .. message)
        return
    end
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.BWShopCatalog] " .. message)
    end
end
-- 追加一条诊断（code 见 plan §2.2.3 / §2.3.3；message 用 ASCII，避免窄日志接口乱码）
local function Diag(code, level, pageId, itemId, message)
    diagnostics[#diagnostics + 1] = {
        code = tostring(code),
        level = (level == "error") and "error" or "warn",
        page = pageId,
        item = itemId,
        message = tostring(message),
    }
end
local function LogDiags(fromIndex)
    local start = ToInt(fromIndex) or 1
    for i = start, #diagnostics do
        local d = diagnostics[i]
        LogLine(string.format("%s %s page=%s item=%s :: %s",
            string.upper(d.level), d.code,
            tostring(d.page or "-"), tostring(d.item or "-"), d.message))
    end
end
local function HasDiag(code)
    for i = 1, #diagnostics do
        if diagnostics[i].code == code then return true end
    end
    return false
end
-- 5. 位置工具（槽位映射唯一真源，T1/T2 共用）
-- pos ∈ 1..36（行优先）-> row, col（1 起）；非法返回 nil。
-- 契约公式 row = ceil(pos / COLS)，这里用 floor((pos-1)/COLS)+1 实现（整数等价，
-- 避免浮点 ceil 在极端值上的误差）。
function C.RowColOf(pos)
    local p = ToInt(pos)
    if p == nil or p < 1 or p > SLOTS then return nil end
    local row = math.floor((p - 1) / COLS) + 1
    local col = ((p - 1) % COLS) + 1
    return row, col
end
-- row, col（1 起）-> pos；越界返回 nil
function C.PosOf(row, col)
    local r = ToInt(row)
    local c = ToInt(col)
    if r == nil or c == nil then return nil end
    if r < 1 or r > ROWS or c < 1 or c > COLS then return nil end
    return (r - 1) * COLS + c
end
-- 是否商品槽：{1..30, 32..35}；31（上一页）/ 36（下一页）返回 false
function C.IsItemPos(pos)
    local p = ToInt(pos)
    if p == nil then return false end
    if p >= 1 and p <= 30 then return true end
    if p >= 32 and p <= 35 then return true end
    return false
end
local function PanelNumber(panel, key, fallback)
    if type(panel) == "table" then
        local value = tonumber(panel[key])
        if value ~= nil and value == value then return value end
    end
    return fallback
end
-- 屏幕矩形：sx = x + padX + (col-1)*cell
-- sy = y + padY + titleH + (row-1)*cell
-- 返回 (sx, sy, w, h)；pos 非法返回 nil。
function C.SlotRect(pos, panel)
    local row, col = C.RowColOf(pos)
    if row == nil then return nil end
    local p = panel
    if type(p) ~= "table" then
        local cfg = Cfg()
        p = (type(cfg) == "table" and type(cfg.Panel) == "table") and cfg.Panel or nil
    end
    local x = PanelNumber(p, "x", DEFAULT_PANEL.x)
    local y = PanelNumber(p, "y", DEFAULT_PANEL.y)
    local cell = PanelNumber(p, "cell", DEFAULT_PANEL.cell)
    local padX = PanelNumber(p, "padX", DEFAULT_PANEL.padX)
    local padY = PanelNumber(p, "padY", DEFAULT_PANEL.padY)
    local titleH = PanelNumber(p, "titleH", DEFAULT_PANEL.titleH)
    local sx = x + padX + (col - 1) * cell
    local sy = y + padY + titleH + (row - 1) * cell
    return sx, sy, cell, cell
end
-- 翻页环绕：index 夹到 1..count（末页下一页回 1，第 1 页上一页回末页）。
-- T2 直接复用它，不要各写一份取模。
function C.WrapPage(index, count)
    local n = ToInt(count)
    if n == nil or n < 1 then n = 1 end
    local i = ToInt(index) or 1
    i = i % n
    if i <= 0 then i = i + n end   -- Lua 5.1 的负数取模可能为负
    if i < 1 then i = 1 end
    return i
end
-- 6. 名字解析（label / desc 兜底链）
-- SkuRef.label 兜底链（契约 C-SHOP-CONFIG@1）：label -> label_key -> 物品名 -> id
local function ApplySkuLabels(sku)
    local meta = skuMeta[sku.id]
    local label = ""
    if type(meta) == "table" then
        if IsNonEmptyString(meta.label) then
            label = meta.label
        elseif IsNonEmptyString(meta.label_key) then
            label = LangText(meta.label_key)
        end
    end
    if label == "" then label = ItemName(sku.item) end
    if label == "" then label = tostring(sku.id or "") end
    sku.label = label
    local desc = ""
    if type(meta) == "table" then
        if IsNonEmptyString(meta.desc) then
            desc = meta.desc
        elseif IsNonEmptyString(meta.desc_key) then
            desc = LangText(meta.desc_key)
        end
    end
-- 与背包 JEI 提示同源兜底：配置没写简介时直接用物品系统的 description，
-- 再退方块的 description_key（04_tooltip.lua TooltipLines 同一条链）。
-- 装载期物品注册表未就绪时拿不到 -> 空串；首个床战帧 Validate 会重新走这里。
    if desc == "" then desc = ItemDescription(sku.item) end
    if desc == "" then desc = BlockDescription(sku.item) end
    sku.desc = desc
end
-- 页名：label_key 优先（多语言），缺翻译用 label，最后用 id / 商店标题
local function ApplyPageLabels(page)
    local meta = pageMeta[page.page_no]
    local label = ""
    if type(meta) == "table" then
        if IsNonEmptyString(meta.label_key) then
            label = LangText(meta.label_key)
        end
        if label == "" and IsNonEmptyString(meta.label) then
            label = meta.label
        end
    end
    if label == "" then label = tostring(page.source_id or "") end
    if label == "" then label = ShopTitle() end
    page.label = label
end
-- 7. 派生旧结构的 SKUs（必须逐字保持旧字段，否则 04_tooltip / MCF_BW_Buy 会坏）
local function BuildSkus()
    local skus = {}
    for pi = 1, #pageList do
        local ordered = pageOrder[pi] or {}
        for k = 1, #ordered do
            local sku = ordered[k]
            -- invalid 的商品不写入 SKUs：MCF_BW_Buy 按 id 查不到 -> 天然拒绝（R4.6）
            if sku.invalid ~= true then
                local meta = skuMeta[sku.id]
                local labelKey = nil
                if type(meta) == "table" and IsNonEmptyString(meta.label_key) then
                    labelKey = meta.label_key
                end
                skus[#skus + 1] = {
                    id = sku.id,
                    label_key = labelKey,
                    label = sku.label,
                    price = sku.price,
                    team = sku.team,
                    stock = sku.stock,
                    maxHold = sku.maxHold,
                    armorSet = sku.armorSet,
                    teamEnchant = sku.teamEnchant,
                    teamTrap = sku.teamTrap,
                    grant = { item = sku.grant.item, count = sku.grant.count },
                    pos = sku.pos,
                    page = sku.source_page,
                }
            end
        end
    end
    local cfg = Cfg()
    if type(cfg) == "table" then cfg.SKUs = skus end
    return skus
end
local function UpdateSkuIndex()
    local index = {}
    for i = 1, #skuList do
        local sku = skuList[i]
        if sku.invalid ~= true then index[sku.id] = sku end
    end
    skuIndex = index
end
-- 8. 结构编译（装载期 + Rebuild）
local function ResetState()
    pageList = {}
    pageOrder = {}
    pageMeta = {}
    skuList = {}
    skuMeta = {}
    skuIndex = {}
    diagnostics = {}
    C.diagnostics = diagnostics
    compiledFlag = false
    validatedFlag = false
    deferredLogged = false
end
-- 单件商品归一化。返回值：
-- sku, meta -> 合法（尚未入段）
-- nil, nil, true -> id 重复（已有一条同 id 商品成功上架）
local function BuildSku(raw, pageId, seenSkuIds)
    -- id：必填、^[%w_]+$、全配置唯一
    local id = raw.id
    if not IsValidId(id) then
        Diag("SKU_ID_INVALID", "error", pageId, IsNonEmptyString(id) and id or nil,
            "sku id missing or not ^[%w_]+$; sku dropped")
        return nil, nil, false
    end
    if seenSkuIds[id] == true then
        Diag("SKU_ID_DUP", "error", pageId, id,
            "duplicate sku id; later declaration dropped")
        return nil, nil, true
    end
    -- item：兼容旧结构 grant = { item=, count= }；给了 grant 以它为准
    local item = raw.item
    local grantCount = nil
    if type(raw.grant) == "table" then
        if IsNonEmptyString(raw.grant.item) then item = raw.grant.item end
        grantCount = raw.grant.count
    end
    if not IsNonEmptyString(item) then
        Diag("SKU_ITEM_MISSING", "error", pageId, id,
            "item is missing or not a string; sku dropped")
        return nil, nil, false
    end
    -- count：正整数，clamp [1, 999]；缺省 1（不报诊断）
    local rawCount = raw.count
    if grantCount ~= nil then rawCount = grantCount end
    local count = 1
    if rawCount ~= nil then
        if not IsWholeNumber(rawCount) or (tonumber(rawCount) or 0) < 1 then
            Diag("SKU_COUNT_CLAMP", "warn", pageId, id,
                "count is not a positive integer; using 1")
        else
            count = math.floor(tonumber(rawCount))
            if count > 999 then
                Diag("SKU_COUNT_CLAMP", "warn", pageId, id,
                    "count > 999; clamped to 999")
                count = 999
            end
        end
    end
    -- price：必填，正整数，clamp [1, +inf)
    local price = 1
    local rawPrice = raw.price
    if rawPrice == nil or not IsWholeNumber(rawPrice) or (tonumber(rawPrice) or 0) < 1 then
        Diag("SKU_PRICE_CLAMP", "warn", pageId, id,
            "price is missing or not a positive integer; using 1")
    else
        price = math.floor(tonumber(rawPrice))
    end
    -- team：1 / 2，其它值视为 nil（不限队伍）
    local team = nil
    if raw.team ~= nil then
        local n = tonumber(raw.team)
        if n ~= nil and n == n and n == math.floor(n) and (n == 1 or n == 2) then
            team = n
        else
            Diag("TEAM_INVALID", "warn", pageId, id,
                "team must be 1 or 2; treated as no team restriction")
        end
    end
    -- stock：正整数，其它值视为 nil（不限购）
    local stock = nil
    if raw.stock ~= nil then
        local n = tonumber(raw.stock)
        if n ~= nil and n == n and n == math.floor(n) and n >= 1 then
            stock = n
        else
            Diag("STOCK_INVALID", "warn", pageId, id,
                "stock must be a positive integer; treated as unlimited")
        end
    end
    -- maxHold：正整数，其它值视为 nil（不限持有）。购买前数买家背包里该物品
    -- 的持有量（含快捷栏），已达上限 -> 拒绝（上限 3 个）。
    local maxHold = nil
    if raw.maxHold ~= nil then
        local n = tonumber(raw.maxHold)
        if n ~= nil and n == n and n == math.floor(n) and n >= 1 then
            maxHold = math.floor(n)
        else
            Diag("MAX_HOLD_INVALID", "warn", pageId, id,
                "maxHold must be a positive integer; treated as unlimited")
        end
    end
    -- armor_set：可选材质名（^[%w_]+$，如 "copper"）。购买这类商品不生成掉落物，
    -- 由 MCF_BW_Buy 直接穿戴 <材质>_helmet/_chestplate/_leggings/_boots 全套；
    -- 展示用 item 指向该材质胸甲。四件套是否都注册在 Validate 里校验。
    local armorSet = nil
    if raw.armor_set ~= nil then
        if IsValidId(raw.armor_set) then
            armorSet = raw.armor_set
        else
            Diag("ARMOR_SET_INVALID", "warn", pageId, id,
                "armor_set must be a ^[%w_]+$ material name; ignored")
        end
    end
-- team_enchant：团队附魔增效（起床战争村民商店，2026-12-04 需求）
--   { kind = "protection" | "sharpness", level = 1..3 }
-- 这类商品不发货、不占"本店库存"：购买后写共同 data 的按边状态，
-- 一键给全边玩家补词条，并把该档永久锁住（结算见 script/04_bedwars_api.lua）。
    local teamEnchant = nil
    if raw.team_enchant ~= nil then
        local t = raw.team_enchant
        local kind, lv = nil, nil
        if type(t) == "table" then
            kind, lv = t.kind, tonumber(t.level)
        elseif type(t) == "string" then
            local k, v = t:match("^([%a_]+):(%d+)$")
            kind, lv = k, tonumber(v)
        end
        if (kind == "protection" or kind == "sharpness")
            and lv ~= nil and lv == math.floor(lv) and lv >= 1 and lv <= 3 then
            teamEnchant = { kind = kind, level = math.floor(lv) }
        else
            Diag("TEAM_ENCHANT_INVALID", "warn", pageId, id,
                "team_enchant must be protection/sharpness level 1..3; ignored")
        end
    end
    local teamTrap = nil -- 团队防御陷阱配置（不入背包，写在 data.mcfBWTraps）
    if raw.team_trap ~= nil then
        local t = raw.team_trap
        local kind = type(t) == "table" and t.kind or nil
        if kind == "fatigue" or kind == "storm" or kind == "weakness" or kind == "slowness" then
            teamTrap = {
                kind = kind,
                seconds = tonumber(t.seconds) or 12,
                cooldown = tonumber(t.cooldown) or nil,
                radiusCells = tonumber(t.radiusCells) or 18,
                speedMul = tonumber(t.speedMul) or 0.20,
                speedCells = tonumber(t.speedCells) or 16,
                liftCells = tonumber(t.liftCells) or 6,
            }
        else
            Diag("TEAM_TRAP_INVALID", "warn", pageId, id, "team_trap kind must be fatigue/storm/weakness/slowness")
        end
    end
    local sku = {
        id = id,
        item = item,
        count = count,
        price = price,
        label = "",
        desc = "",
        icon = IsNonEmptyString(raw.icon) and raw.icon or nil,
        team = team,
        stock = stock,
        maxHold = maxHold,
        armorSet = armorSet,
        teamEnchant = teamEnchant,
        teamTrap = teamTrap,
        pos = nil,
        source_page = pageId,
        segment = 1,
        invalid = false,
        grant = { item = item, count = count },
    }
    local meta = {
        label = IsNonEmptyString(raw.label) and raw.label or "",
        label_key = IsNonEmptyString(raw.label_key) and raw.label_key or "",
        desc = IsNonEmptyString(raw.desc) and raw.desc or "",
        desc_key = IsNonEmptyString(raw.desc_key) and raw.desc_key or "",
    }
    return sku, meta, false
end
-- 找一个段内的最小空闲商品槽（先 1..30，再 32..35）
local function FreeSlot(seg)
    local p
    for p = 1, 30 do
        if seg.used[p] == nil then return p end
    end
    for p = 32, 35 do
        if seg.used[p] == nil then return p end
    end
    return nil
end
local function CompileStructureImpl()
    ResetState()
    local cfg = Cfg()
    -- 几何校验（规则 14）：cols/rows 非 6 -> 报错并按 6×6 处理
    local panel = (type(cfg) == "table" and type(cfg.Panel) == "table") and cfg.Panel or nil
    if panel ~= nil then
        local cols = tonumber(panel.cols)
        local rows = tonumber(panel.rows)
        if (cols ~= nil and cols ~= COLS) or (rows ~= nil and rows ~= ROWS) then
            Diag("PANEL_GRID_INVALID", "error", nil, nil,
                string.format("Panel.cols/rows = %s/%s; using 6x6",
                    tostring(panel.cols), tostring(panel.rows)))
        end
    end
    -- 规则 1：Pages 必须是数组且非空；否则生成 1 个空页
    local rawPages = (type(cfg) == "table") and cfg.Pages or nil
    if type(rawPages) ~= "table" then
        Diag("NO_PAGES", "error", nil, nil,
            "Pages missing or not a table; using one empty page")
        rawPages = {}
    elseif #rawPages == 0 then
        Diag("NO_PAGES", "error", nil, nil,
            "Pages is empty; using one empty page")
    end
    local seenPageIds = {}
    local seenSkuIds = {}
    -- 规则 12：单页 > 34 件自动续页（info 日志，编译摘要之后统一输出）
    local segNotes = {}
    for pi = 1, #rawPages do
        local rawPage = rawPages[pi]
        if type(rawPage) ~= "table" then
            Diag("PAGE_ID_INVALID", "error", nil, nil,
                "page entry #" .. tostring(pi) .. " is not a table; dropped")
        else
            -- 规则 2：页 id 非空、^[%w_]+$、全局唯一
            local pageId = rawPage.id
            if not IsValidId(pageId) then
                Diag("PAGE_ID_INVALID", "error", IsNonEmptyString(pageId) and pageId or nil, nil,
                    "page id missing or not ^[%w_]+$; page dropped")
            elseif seenPageIds[pageId] == true then
                Diag("PAGE_ID_DUP", "error", pageId, nil,
                    "duplicate page id; later page dropped")
            else
                seenPageIds[pageId] = true
                -- 规则 3：页名至少一个 label_key / label；都缺用 id 兜底
                local pageLabelKey = IsNonEmptyString(rawPage.label_key) and rawPage.label_key or ""
                local pageLabelText = IsNonEmptyString(rawPage.label) and rawPage.label or ""
                if pageLabelKey == "" and pageLabelText == "" then
                    Diag("PAGE_LABEL_MISSING", "warn", pageId, nil,
                        "page has neither label_key nor label; using id")
                end
                local pageLabel = pageLabelKey ~= "" and LangText(pageLabelKey) or ""
                if pageLabel == "" then pageLabel = pageLabelText end
                if pageLabel == "" then pageLabel = pageId end
                -- 规则 12：单页商品超过 34 件自动续页（segment 递增）
                local segs = { { used = {}, list = {} } }
                local segIndex = 1
                local function NextSeg()
                    if segIndex >= C.MAX_SEGMENTS then return false end
                    segIndex = segIndex + 1
                    if segs[segIndex] == nil then
                        segs[segIndex] = { used = {}, list = {} }
                    end
                    return true
                end
                local rawItems = (type(rawPage.items) == "table") and rawPage.items or {}
                for k = 1, #rawItems do
                    local rawItem = rawItems[k]
                    if type(rawItem) == "table" then
                        local sku, meta = BuildSku(rawItem, pageId, seenSkuIds)
                        if sku ~= nil then
                            -- 当前段满了 -> 续页
                            local seg = segs[segIndex]
                            while #seg.list >= ITEM_SLOTS do
                                if not NextSeg() then
                                    Diag("SLOT_FULL", "error", pageId, sku.id,
                                        "page reached MAX_SEGMENTS; sku dropped")
                                    sku = nil
                                    break
                                end
                                seg = segs[segIndex]
                            end
                        end
                        if sku ~= nil then
                            -- 规则 8/9：显式 pos 合法且空闲 -> 用它；
                            -- 同段同 pos 冲突 -> 丢弃后声明者；
                            -- 越界 / 31 / 36 -> 自动分配 + 警告
                            local declaredPos = (rawItem.pos ~= nil)
                            local explicit = false
                            if declaredPos and IsWholeNumber(rawItem.pos) then
                                explicit = math.floor(tonumber(rawItem.pos))
                            end
                            local pos = nil
                            local seg = segs[segIndex]
                            if declaredPos and explicit ~= false and C.IsItemPos(explicit) then
                                if seg.used[explicit] == nil then
                                    pos = explicit
                                else
                                    Diag("SLOT_CONFLICT", "warn", pageId, sku.id,
                                        "slot " .. tostring(explicit)
                                        .. " already used by an earlier sku; sku dropped")
                                end
                            else
                                if declaredPos then
                                    Diag("SLOT_RANGE", "warn", pageId, sku.id,
                                        "pos must be in 1..30 / 32..35; auto-assigned")
                                end
                                pos = FreeSlot(seg)
                                if pos == nil then
                                    if NextSeg() then
                                        seg = segs[segIndex]
                                        pos = FreeSlot(seg)
                                    end
                                end
                                if pos == nil then
                                    Diag("SLOT_FULL", "error", pageId, sku.id,
                                        "no free item slot; sku dropped")
                                end
                            end
                            if pos ~= nil then
                                sku.pos = pos
                                sku.segment = segIndex
                                seg.used[pos] = sku
                                seg.list[#seg.list + 1] = sku
                                skuList[#skuList + 1] = sku
                                skuMeta[sku.id] = meta
                                seenSkuIds[sku.id] = true
                                ApplySkuLabels(sku)
                            end
                        end
                    end
                end
                -- 摊平成界面页（每段一个 ShopPage）
                for si = 1, #segs do
                    local seg = segs[si]
                    local page = {
                        page_no = #pageList + 1,
                        page_count = 0,
                        source_id = pageId,
                        segment = si,
                        label = pageLabel,
                        slots = {},
                    }
                    for k = 1, #seg.list do
                        local sku = seg.list[k]
                        page.slots[sku.pos] = sku
                    end
                    pageList[#pageList + 1] = page
                    pageOrder[#pageOrder + 1] = seg.list
                    pageMeta[page.page_no] = {
                        source_id = pageId,
                        label = pageLabelText,
                        label_key = pageLabelKey,
                    }
                    ApplyPageLabels(page)
                end
                if #segs > 1 then
                    segNotes[#segNotes + 1] = string.format(
                        "page=%s auto-paginated segments=%d", pageId, #segs)
                end
            end
        end
    end
    -- 一页都没有（Pages 缺失 / 全部页无效）-> 生成 1 个空页（R5.3，不得崩溃）
    if #pageList == 0 then
        if not HasDiag("NO_PAGES") then
            Diag("NO_PAGES", "error", nil, nil,
                "no valid page; using one empty page")
        end
        pageList[1] = {
            page_no = 1,
            page_count = 1,
            source_id = "",
            segment = 1,
            label = ShopTitle(),
            slots = {},
        }
        pageOrder[1] = {}
        pageMeta[1] = { source_id = "", label = "", label_key = "" }
    end
    for i = 1, #pageList do
        pageList[i].page_count = #pageList
    end
    -- 装载期派生 SKUs（不校验物品，此时注册表可能未就绪）
    BuildSkus()
    UpdateSkuIndex()
    compiledFlag = true
    validatedFlag = false
    revisionNo = revisionNo + 1
    C.revision = revisionNo
    LogLine(string.format("compiled pages=%d skus=%d diagnostics=%d",
        #pageList, #skuList, #diagnostics))
    for i = 1, #segNotes do LogLine(segNotes[i]) end
    LogDiags(1)
    return true
end
-- 装载期入口：内部 pcall，任何配置错误都降级为空页，绝不打断模组装载
function C.CompileStructure()
    local ok, err = pcall(CompileStructureImpl)
    if not ok then
        ResetState()
        pageList[1] = {
            page_no = 1,
            page_count = 1,
            source_id = "",
            segment = 1,
            label = ShopTitle(),
            slots = {},
        }
        pageOrder[1] = {}
        pageMeta[1] = { source_id = "", label = "", label_key = "" }
        skuList = {}
        skuMeta = {}
        UpdateSkuIndex()
        Diag("NO_PAGES", "error", nil, nil,
            "structure compile failed; using one empty page: " .. tostring(err))
        compiledFlag = true
        validatedFlag = false
        revisionNo = revisionNo + 1
        C.revision = revisionNo
        C.diagnostics = diagnostics
        LogLine("compiled FAILED -> one empty page :: " .. tostring(err))
        LogDiags(1)
    end
    return true
end
-- 9. 物品校验（首个床战物理帧；各端输入相同，结论一致）
-- 物品注册表是否已就绪：物品系统的 config.lua（MCFItems.Config.Items）装载后即成立。
-- ★ 未就绪时必须**推迟**校验：否则所有商品都会被误判成未注册（面板全灰），
-- 且 validated 一旦置 true 就不会再重试。Ensure()/T3 会在下一帧重试。
local function ItemRegistryReady()
    return type(MCFItems) == "table"
        and type(MCFItems.Config) == "table"
        and type(MCFItems.Config.Items) == "table"
end
local function ValidateImpl()
    if compiledFlag ~= true then
        C.CompileStructure()
    end
    if not ItemRegistryReady() then
        if deferredLogged ~= true then
            deferredLogged = true
            LogLine("validate deferred: item registry not ready")
        end
        return false
    end
-- ★ 床战限定物品（兑换箱 chest_iron / gold / diamond / emerald）平时挂在
--   MCFItems.Config.BedwarsItems 下，要等 MCFItems.Update 发现 data.mcfMode 变化
--   才挂进 Config.Items；而本校验往往比那次轮询早一帧，于是 4 个 SKU 被判成
--   "item is not registered" 从商店里摘掉（日志里的 SKU_ITEM_UNKNOWN 就是它），
--   对应的商品格变成空/白块。这里在判定前主动挂一次（ApplyModeItems 幂等）。
    if type(data) == "table" and tostring(data.mcfMode) == "bedwars"
        and type(MCFItems) == "table"
        and type(MCFItems.ApplyModeItems) == "function" then
        MCF_Invoke(MCFItems.ApplyModeItems, "bedwars")
    end
    local startDiag = #diagnostics + 1
    -- 附魔拓展结论整轮只问一次（各端同一帧读同一个引擎状态，结果一致）
    local addonActive = EnchantAddonActive()
    -- 此时物品 / 方块注册表已就绪，重新解析名字（装载期可能只拿到 id）
    for i = 1, #pageList do
        ApplyPageLabels(pageList[i])
    end
    for i = 1, #skuList do
        local sku = skuList[i]
        sku.invalidReason = nil
        ApplySkuLabels(sku)
        if ItemExists(sku.item) then
            sku.invalid = false
-- 团队附魔增效不发货：item 只借名字兜底，图标由 sku.icon 指定，
-- 物品没注册也要能上架（否则整页按"物品未注册"被摘掉）
        elseif (type(sku.teamEnchant) == "table" or type(sku.teamTrap) == "table") and IsNonEmptyString(sku.icon) then
            sku.invalid = false
        else
            sku.invalid = true
            Diag("SKU_ITEM_UNKNOWN", "warn", sku.source_page, sku.id,
                "item '" .. tostring(sku.item)
                .. "' is not registered; slot greyed and sku dropped from SKUs")
        end
-- armor_set 商品：四件套必须全部注册，缺一件整条下架（购买结算按材质拼 id）
        if sku.invalid ~= true and IsNonEmptyString(sku.armorSet) then
            local pieces = { "_helmet", "_chestplate", "_leggings", "_boots" }
            for k = 1, #pieces do
                if not ItemExists(sku.armorSet .. pieces[k]) then
                    sku.invalid = true
                    Diag("SKU_ARMOR_SET_INCOMPLETE", "warn", sku.source_page, sku.id,
                        "armor piece '" .. sku.armorSet .. pieces[k]
                        .. "' is not registered; sku dropped from SKUs")
                    break
                end
            end
        end
-- 团队附魔增效：没装附魔拓展（_MCF_enchant）就整条下架。
-- 词条写入 / 护具补丁 / 附魔书图标全由那个拓展提供，缺它再买只会拿到空档位。
        if sku.invalid ~= true and type(sku.teamEnchant) == "table" and not addonActive then
            sku.invalid = true
            sku.invalidReason = "enchant"
            Diag("SKU_ENCHANT_ADDON_MISSING", "info", sku.source_page, sku.id,
                "enchant addon not active; team enchant sku disabled")
        end
    end
    UpdateSkuIndex()
    BuildSkus()
    validatedFlag = true
    revisionNo = revisionNo + 1
    C.revision = revisionNo
    local invalidCount = 0
    for i = 1, #skuList do
        if skuList[i].invalid == true then invalidCount = invalidCount + 1 end
    end
    LogLine(string.format("validated pages=%d skus=%d invalid=%d diagnostics=%d",
        #pageList, #skuList, invalidCount, #diagnostics))
    LogDiags(startDiag)
    return true
end
function C.Validate()
    local ok, done = pcall(ValidateImpl)
    if not ok then
        -- 校验崩溃也不得影响商店打开：保留结构派生结果，标记已校验避免每帧重试
        validatedFlag = true
        LogLine("validate FAILED (kept structural skus) :: " .. tostring(done))
        return true
    end
    return done == true
end
-- 10. 生命周期
function C.Ensure()
    if compiledFlag ~= true then C.CompileStructure() end
    if validatedFlag ~= true then C.Validate() end
    return C.Ready()
end
function C.Rebuild()
    C.CompileStructure()
    C.Validate()
    return true
end
function C.Ready()
    return compiledFlag == true and validatedFlag == true
end
function C.Revision()
    return revisionNo
end
-- 11. 查询（纯读；未就绪时返回空值，不报错）
function C.Pages()
    if #pageList == 0 then
        -- 理论不可达（CompileStructure 必生成 1 页），兜底仍保证 N >= 1
        return { {
            page_no = 1, page_count = 1, source_id = "", segment = 1,
            label = ShopTitle(), slots = {},
        } }
    end
    return pageList
end
function C.PageCount()
    local n = #pageList
    if n < 1 then return 1 end
    return n
end
function C.PageAt(index)
    local i = ToInt(index)
    if i == nil or i < 1 or i > #pageList then return nil end
    return pageList[i]
end
-- invalid 的商品返回 nil（面板据此置灰 + 禁止购买；结算侧也查不到）
function C.Sku(id)
    if type(id) ~= "string" or id == "" then return nil end
    local sku = skuIndex[id]
    if type(sku) ~= "table" or sku.invalid == true then return nil end
    return sku
end
-- 只对 34 个商品槽返回；31 / 36 / 越界一律 nil
function C.SlotAt(pageIndex, pos)
    local pi = ToInt(pageIndex)
    local p = ToInt(pos)
    if pi == nil or p == nil then return nil end
    if not C.IsItemPos(p) then return nil end
    local page = pageList[pi]
    if page == nil then return nil end
    return page.slots[p]
end
function C.PageLabel(pageIndex)
    local pi = ToInt(pageIndex)
    local page = (pi ~= nil) and pageList[pi] or nil
    if page == nil then return ShopTitle() end
    local label = page.label
    if type(label) ~= "string" or label == "" then label = ShopTitle() end
    return label
end
-- 队伍可见性：
-- sku == nil -> false
-- sku.team == nil -> true（不限队伍）
-- team == nil -> true（读不到队伍号时不过滤，与旧 S.Items() 一致）
-- 否则 sku.team == team
function C.TeamVisible(sku, team)
    if type(sku) ~= "table" then return false end
    if sku.team == nil then return true end
    local t = ToInt(team)
    if t == nil then return true end
    return sku.team == t
end
function C.Diagnostics()
    return diagnostics
end
-- 12. SelfTest（覆盖 plan §2.2.4 语义约束第 5 条）
local function CaptureState()
    return {
        cfg = Grid.BedWarsShopConfig,
        pages = pageList,
        order = pageOrder,
        pageMeta = pageMeta,
        skus = skuList,
        skuMeta = skuMeta,
        index = skuIndex,
        diagnostics = diagnostics,
        compiled = compiledFlag,
        validated = validatedFlag,
        revision = revisionNo,
        maxSegments = C.MAX_SEGMENTS,
    }
end
local function RestoreState(saved)
    Grid.BedWarsShopConfig = saved.cfg
    pageList = saved.pages
    pageOrder = saved.order
    pageMeta = saved.pageMeta
    skuList = saved.skus
    skuMeta = saved.skuMeta
    skuIndex = saved.index
    diagnostics = saved.diagnostics
    C.diagnostics = diagnostics
    compiledFlag = saved.compiled
    validatedFlag = saved.validated
    -- 重建过一次就得让面板缓存失效；恢复时也不倒退 revision
    revisionNo = (saved.revision or 0) + 1
    C.revision = revisionNo
    C.MAX_SEGMENTS = saved.maxSegments
end
local function CountSlots(pageIndex)
    local page = C.PageAt(pageIndex)
    if page == nil then return 0 end
    local n = 0
    local p
    for p = 1, 30 do
        if page.slots[p] ~= nil then n = n + 1 end
    end
    for p = 32, 35 do
        if page.slots[p] ~= nil then n = n + 1 end
    end
    return n
end
local function SkuIdExistsInPages(id)
    for pi = 1, #pageList do
        local page = pageList[pi]
        local p
        for p = 1, 30 do
            local sku = page.slots[p]
            if sku ~= nil and sku.id == id then return true end
        end
        for p = 32, 35 do
            local sku = page.slots[p]
            if sku ~= nil and sku.id == id then return true end
        end
    end
    return false
end
local function SandboxCompile(cfg)
    Grid.BedWarsShopConfig = cfg
    C.CompileStructure()
    C.Validate()
end
local function NewCfg(pages, panel)
    return {
        Version = 2,
        Pages = pages or {},
        SKUs = {},
        Panel = panel or { cols = 6, rows = 6 },
        ControlPrefix = "MCFBW_SHP_T_",
    }
end
local function MakeItems(count, prefix, item)
    local list = {}
    local i
    for i = 1, count do
        list[i] = { id = prefix .. tostring(i), item = item or "dirt", count = 1, price = 1 }
    end
    return list
end
local function RunSelfTestCases(lines, Add)
    -- 1) 位置工具：RowColOf / PosOf 互逆 + 越界
    local roundtripOk = true
    local p
    for p = 1, SLOTS do
        local row, col = C.RowColOf(p)
        if row == nil or col == nil or C.PosOf(row, col) ~= p then
            roundtripOk = false
            break
        end
    end
    Add(roundtripOk, "rowcol-roundtrip", "PosOf(RowColOf(pos)) ~= pos")
    Add(C.RowColOf(0) == nil and C.RowColOf(37) == nil and C.PosOf(0, 1) == nil
        and C.PosOf(7, 1) == nil, "rowcol-range", "out-of-range pos should be nil")
    Add(C.RowColOf(31) == 6 and select(2, C.RowColOf(31)) == 1, "rowcol-prev-corner",
        "pos 31 should be row 6 col 1")
    Add(C.RowColOf(36) == 6 and select(2, C.RowColOf(36)) == 6, "rowcol-next-corner",
        "pos 36 should be row 6 col 6")
    -- 2) 34 个商品槽集合完整；31 / 36 不在集合内
    local slotCount = 0
    for p = 1, 30 do if C.IsItemPos(p) then slotCount = slotCount + 1 end end
    for p = 32, 35 do if C.IsItemPos(p) then slotCount = slotCount + 1 end end
    Add(slotCount == C.ITEM_SLOTS, "item-slot-set",
        "item slot count=" .. tostring(slotCount))
    Add(C.IsItemPos(C.PREV_POS) == false and C.IsItemPos(C.NEXT_POS) == false,
        "prev-next-not-item-slot", "31 / 36 must never accept a sku")
    -- 3) SlotRect 公式逐像素一致
    local panel = { x = 100, y = 50, cell = 20, padX = 4, padY = 6, titleH = 10 }
    local sx1, sy1, sw1, sh1 = C.SlotRect(1, panel)
    Add(sx1 == 104 and sy1 == 66 and sw1 == 20 and sh1 == 20,
        "slotrect-pos1", string.format("got %s,%s,%s,%s", tostring(sx1),
            tostring(sy1), tostring(sw1), tostring(sh1)))
    local sx36, sy36 = C.SlotRect(36, panel)
    Add(sx36 == 204 and sy36 == 166, "slotrect-pos36",
        string.format("got %s,%s", tostring(sx36), tostring(sy36)))
    local sx31, sy31 = C.SlotRect(31, panel)
    Add(sx31 == 104 and sy31 == 166, "slotrect-prev",
        string.format("got %s,%s", tostring(sx31), tostring(sy31)))
    Add(C.SlotRect(0, panel) == nil and C.SlotRect(37, panel) == nil,
        "slotrect-range", "invalid pos should return nil")
    -- 4) 空配置：Pages() 返回 1 个空页，且 NO_PAGES 诊断存在
    SandboxCompile(NewCfg({}, nil))
    local pages = C.Pages()
    Add(type(pages) == "table" and #pages == 1, "empty-one-page",
        "page count=" .. tostring(#(pages or {})))
    Add(C.PageCount() == 1, "empty-page-count", "PageCount=" .. tostring(C.PageCount()))
    local emptyPage = C.PageAt(1)
    Add(type(emptyPage) == "table" and next(emptyPage.slots) == nil,
        "empty-page-no-slots", "empty page must have no slot")
    Add(type(C.PageLabel(1)) == "string" and C.PageLabel(1) ~= "",
        "empty-page-label", "page label must be non-empty")
    Add(HasDiag("NO_PAGES"), "empty-no-pages-diag", "NO_PAGES diagnostic missing")
    -- 5) 超过 34 件自动续页；每段 <= 34；31/36 永不被占用
    SandboxCompile(NewCfg({ { id = "big", label = "Big", items = MakeItems(40, "auto_") } }, nil))
    Add(C.PageCount() == 2, "auto-pagination-pages",
        "page count=" .. tostring(C.PageCount()))
    Add(CountSlots(1) == 34 and CountSlots(2) == 6, "auto-pagination-split",
        string.format("seg1=%d seg2=%d", CountSlots(1), CountSlots(2)))
    local leakedSlot = nil
    local pi
    for pi = 1, C.PageCount() do
        local page = C.PageAt(pi)
        if page.slots[C.PREV_POS] ~= nil then leakedSlot = "31" end
        if page.slots[C.NEXT_POS] ~= nil then leakedSlot = "36" end
    end
    Add(leakedSlot == nil, "prev-next-never-used",
        "slot " .. tostring(leakedSlot) .. " was occupied")
    local allItemPos = true
    for pi = 1, C.PageCount() do
        local page = C.PageAt(pi)
        local pos
        for pos = 1, SLOTS do
            if page.slots[pos] ~= nil and not C.IsItemPos(pos) then allItemPos = false end
        end
    end
    Add(allItemPos, "slots-only-item-pos", "a sku landed on a reserved slot")
    local firstSku = C.SlotAt(1, 1)
    Add(type(firstSku) == "table" and type(firstSku.label) == "string"
        and firstSku.label ~= "", "label-fallback",
        "derived label must be non-empty")
    -- 6) 同段同 pos 冲突：保留先声明者，丢弃后声明者
    SandboxCompile(NewCfg({
        { id = "p", label = "P", items = {
            { id = "conf_a", item = "dirt", price = 1, pos = 5 },
            { id = "conf_b", item = "stone", price = 1, pos = 5 },
            { id = "conf_c", item = "dirt", price = 1, pos = 31 },
        } },
    }, nil))
    local conflictSku = C.SlotAt(1, 5)
    Add(type(conflictSku) == "table" and conflictSku.id == "conf_a",
        "slot-conflict-first-kept",
        "slot 5 holds " .. tostring(conflictSku and conflictSku.id))
    Add(SkuIdExistsInPages("conf_b") == false, "slot-conflict-second-dropped",
        "conf_b should be dropped")
    Add(HasDiag("SLOT_CONFLICT"), "slot-conflict-diag", "SLOT_CONFLICT diagnostic missing")
    local relocated = C.Sku("conf_c")
    Add(type(relocated) == "table" and relocated.pos ~= C.PREV_POS
        and C.IsItemPos(relocated.pos), "slot-range-relocated",
        "pos 31 sku should be auto-assigned")
    Add(HasDiag("SLOT_RANGE"), "slot-range-diag", "SLOT_RANGE diagnostic missing")
    -- 7) 全配置重复 id：只保留先声明者
    SandboxCompile(NewCfg({
        { id = "p1", label = "P1", items = {
            { id = "dup", item = "dirt", price = 1 },
        } },
        { id = "p2", label = "P2", items = {
            { id = "dup", item = "stone", price = 1 },
        } },
    }, nil))
    local dupSku = C.Sku("dup")
    Add(type(dupSku) == "table" and dupSku.item == "dirt", "dup-id-first-kept",
        "Sku('dup').item=" .. tostring(dupSku and dupSku.item))
    Add(HasDiag("SKU_ID_DUP"), "dup-id-diag", "SKU_ID_DUP diagnostic missing")
    -- 7.1) 页 / 商品 id 合法性 + 页名缺失（规则 2 / 3 / 4 / 5）
    SandboxCompile(NewCfg({
        { id = "bad page id", label = "Bad", items = {
            { id = "unreachable", item = "dirt", price = 1 },
        } },
        { id = "dup_page", label = "D1", items = {} },
        { id = "dup_page", label = "D2", items = {} },
        { id = "nolabel", items = {
            { id = "bad_sku_id!", item = "dirt", price = 1 },
            { id = "no_item", price = 1 },
            { id = "good_sku", item = "dirt", price = 1 },
        } },
    }, nil))
    Add(HasDiag("PAGE_ID_INVALID"), "page-id-invalid-diag",
        "PAGE_ID_INVALID diagnostic missing")
    Add(HasDiag("PAGE_ID_DUP"), "page-id-dup-diag",
        "PAGE_ID_DUP diagnostic missing")
    Add(HasDiag("PAGE_LABEL_MISSING"), "page-label-missing-diag",
        "PAGE_LABEL_MISSING diagnostic missing")
    Add(HasDiag("SKU_ID_INVALID"), "sku-id-invalid-diag",
        "SKU_ID_INVALID diagnostic missing")
    Add(HasDiag("SKU_ITEM_MISSING"), "sku-item-missing-diag",
        "SKU_ITEM_MISSING diagnostic missing")
    Add(C.Sku("unreachable") == nil, "page-id-invalid-dropped",
        "skus of an invalid page must not be reachable")
    Add(C.Sku("good_sku") ~= nil, "valid-sku-kept",
        "valid sku on a page without label must be kept")
    -- 8) 未注册物品：invalid + 剔除出 SKUs + 槽位仍保留（供置灰）
    SandboxCompile(NewCfg({
        { id = "p", label = "P", items = {
            { id = "bad_item", item = "__mcf_no_such_item__", price = 1 },
        } },
    }, nil))
    Add(C.Sku("bad_item") == nil, "invalid-not-indexed",
        "invalid sku must not be queryable")
    local greySlot = C.SlotAt(1, 1)
    Add(type(greySlot) == "table" and greySlot.invalid == true,
        "invalid-slot-kept", "slot must keep the invalid sku for grey-out")
    Add(HasDiag("SKU_ITEM_UNKNOWN"), "invalid-item-diag",
        "SKU_ITEM_UNKNOWN diagnostic missing")
    local cfgNow = Grid.BedWarsShopConfig
    Add(type(cfgNow.SKUs) == "table" and #cfgNow.SKUs == 0,
        "invalid-not-in-skus", "SKUs must not contain invalid sku")
    -- 9) count / price 归一化
    SandboxCompile(NewCfg({
        { id = "p", label = "P", items = {
            { id = "clamp_min", item = "dirt", count = 0, price = -2 },
            { id = "clamp_max", item = "dirt", count = 5000, price = 1 },
        } },
    }, nil))
    local minSku = C.Sku("clamp_min")
    local maxSku = C.Sku("clamp_max")
    Add(type(minSku) == "table" and minSku.price == 1 and minSku.grant.count == 1,
        "clamp-min", "count/price should clamp to 1")
    Add(type(maxSku) == "table" and maxSku.grant.count == 999,
        "clamp-max-count", "count should clamp to 999")
    Add(HasDiag("SKU_COUNT_CLAMP") and HasDiag("SKU_PRICE_CLAMP"),
        "clamp-diags", "clamp diagnostics missing")
    -- 10) team / stock 归一化
    SandboxCompile(NewCfg({
        { id = "p", label = "P", items = {
            { id = "norm", item = "dirt", price = 1, team = 3, stock = 0 },
        } },
    }, nil))
    local normSku = C.Sku("norm")
    Add(type(normSku) == "table" and normSku.team == nil and normSku.stock == nil,
        "team-stock-nil", "invalid team/stock should become nil")
    Add(HasDiag("TEAM_INVALID") and HasDiag("STOCK_INVALID"),
        "team-stock-diags", "team/stock diagnostics missing")
    -- 11) Panel 几何非 6×6：报 PANEL_GRID_INVALID，位置工具仍按 6×6
    SandboxCompile(NewCfg({ { id = "p", label = "P", items = {} } },
        { cols = 5, rows = 7 }))
    Add(HasDiag("PANEL_GRID_INVALID"), "panel-grid-diag",
        "PANEL_GRID_INVALID diagnostic missing")
    local gridRow, gridCol = C.RowColOf(36)
    Add(gridRow == 6 and gridCol == 6, "panel-grid-still-6x6",
        "RowColOf(36) must stay 6,6")
    -- 12) 翻页环绕索引：
    -- 下一页 = 末页 + 1 -> 1（WrapPage(4,3)）；上一页 = 第 1 页 - 1 -> 末页（WrapPage(0,3)）
    Add(C.WrapPage(0, 3) == 3 and C.WrapPage(4, 3) == 1
        and C.WrapPage(3, 3) == 3 and C.WrapPage(1, 1) == 1,
        "page-wrap", "wrap index calculation is wrong")
    Add(C.WrapPage(2, 5) == 2, "page-wrap-inside", "in-range index changed")
    -- 13) TeamVisible 语义
    Add(C.TeamVisible(nil, 1) == false, "team-visible-nil-sku",
        "nil sku must be invisible")
    Add(C.TeamVisible({ id = "x" }, nil) == true, "team-visible-no-team-arg",
        "nil team arg must not filter")
    Add(C.TeamVisible({ id = "x", team = nil }, 1) == true, "team-visible-unrestricted",
        "sku without team must be visible")
    Add(C.TeamVisible({ id = "x", team = 1 }, 1) == true
        and C.TeamVisible({ id = "x", team = 1 }, 2) == false,
        "team-visible-match", "team matching is wrong")
    -- 14) 派生 SKUs 结构与配置一致（grant / price / pos / page）
    SandboxCompile(NewCfg({
        { id = "pg", label = "Pg", items = {
            { id = "derive", item = "dirt", count = 7, price = 3, label_key = "no_such_key" },
        } },
    }, nil))
    local deriveCfg = Grid.BedWarsShopConfig
    local derived = deriveCfg.SKUs[1]
    Add(type(derived) == "table" and derived.id == "derive"
        and type(derived.grant) == "table"
        and derived.grant.item == "dirt" and derived.grant.count == 7
        and derived.price == 3 and derived.pos == 1 and derived.page == "pg",
        "skus-derived", "derived SKUs fields mismatch")
    Add(type(derived) == "table" and type(derived.label) == "string"
        and derived.label ~= "", "skus-derived-label", "derived label empty")
    -- 15) 段数上限 -> SLOT_FULL（防御分支可达且不崩）
    local savedMax = C.MAX_SEGMENTS
    C.MAX_SEGMENTS = 1
    SandboxCompile(NewCfg({ { id = "cap", label = "Cap", items = MakeItems(40, "cap_") } }, nil))
    Add(C.PageCount() == 1 and CountSlots(1) == 34, "max-segments-cap",
        string.format("pages=%d slots=%d", C.PageCount(), CountSlots(1)))
    Add(HasDiag("SLOT_FULL"), "slot-full-diag", "SLOT_FULL diagnostic missing")
    C.MAX_SEGMENTS = savedMax
end
-- SelfTest：合成配置自检，跑完完整恢复现场（含 SKUs / revision）。
-- 返回 { pass = boolean, lines = { "PASS <case>" | "FAIL <case> :: <detail>" } }
function C.SelfTest()
    local lines = {}
    local function Add(ok, name, detail)
        if ok then
            lines[#lines + 1] = "PASS " .. tostring(name)
        else
            lines[#lines + 1] = "FAIL " .. tostring(name) .. " :: " .. tostring(detail or "")
        end
    end
    local saved = CaptureState()
    local okRun, errRun = pcall(RunSelfTestCases, lines, Add)
    RestoreState(saved)
    if not okRun then
        lines[#lines + 1] = "FAIL selftest-crash :: " .. tostring(errRun)
    end
    local pass = true
    for i = 1, #lines do
        if string.sub(lines[i], 1, 5) ~= "PASS " then
            pass = false
            break
        end
    end
    return { pass = pass, lines = lines }
end
-- 13. 装载期立即编译（派生 SKUs 必须早于 04_tooltip 首次使用）
C.CompileStructure()