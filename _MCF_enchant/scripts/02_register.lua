-- scripts/02_register.lua —— 向核心模组注册本模组的物品与方块。
-- 注册目标（_MCF 的物品系统 / 方块系统）比本脚本晚就绪，所以按"有界重试"推进：
-- 每物理帧试一次，成功即停，超过上限只记一行日志，绝不每帧刷屏。
local B = MCFE.Bridge
local R = {}
MCFE.Register = R
-- 每类注册的重试上限
local MAX_TRIES = 120
-- 注册进度：只活在本脚本里，换局重置
local State = {
    items = { done = false, gaveUp = false, tries = 0 },
    blocks = { done = false, gaveUp = false, tries = 0 },
    books = {},
    blockIds = {},
}
R.State = State
-- 配置表：由根 script.lua 在顶层 dofile 后挂到全局（那里是唯一合法的初始化时机）。
-- 这里只读全局，不再 dofile —— 本文件比根脚本深层，dofile 会被引擎拒绝。
local Cfg = _G.MCF_ENCHANT_CONFIG
if type(Cfg) ~= "table" and type(_G.MCF_ENCHANT_BOOK_IDS) == "table" then
-- 兜底：只有词条清单可用时，其余参数全部走默认值
    Cfg = { Books = {} }
    local ids = _G.MCF_ENCHANT_BOOK_IDS
    local i
    for i = 1, #ids do Cfg.Books[i] = { id = ids[i] } end
end
if type(Cfg) ~= "table" then
    B.Log("config unavailable, registration disabled")
end
function R.Config()
    return Cfg
end
-- 词条三语名：直接取 sid.lua 里现成的表，注册表不用再抄一遍
local function LabelOf(id)
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Label) ~= "function" then
        return tostring(id), tostring(id), tostring(id)
    end
    return MCF_ENCH.Label(id, "zh") or tostring(id),
        MCF_ENCH.Label(id, "en") or tostring(id),
        MCF_ENCH.Label(id, "ru") or tostring(id)
end
-- 附魔书简介：说明"这本书能附什么、最高几级"，三语各一份（LabelFor 已经处理名字）
local function BookDesc(zh, en, ru, maxLevel)
    return string.format("附魔书：可在铁砧上把「%s」附加到装备（最高 %s 级）。",
            zh, MCF_ENCH.ToRoman(maxLevel) or tostring(maxLevel)),
        string.format("Enchanted Book: apply %s to gear at an anvil (max level %s).",
            en, MCF_ENCH.ToRoman(maxLevel) or tostring(maxLevel)),
        string.format("Зачарованная книга: %s на наковальне (макс. %s).",
            ru, MCF_ENCH.ToRoman(maxLevel) or tostring(maxLevel))
end
-- 等级版简介：JEI 要把每个等级各列一本书，简介必须写明"这是几级"
local function BookDescLevel(zh, en, ru, level, maxLevel)
    local roman = MCF_ENCH.ToRoman(level) or tostring(level)
    local maxRoman = MCF_ENCH.ToRoman(maxLevel) or tostring(maxLevel)
    return string.format("附魔书·%s级：在铁砧上把「%s %s」附加到装备（该词条最高 %s 级）。",
            roman, zh, roman, maxRoman),
        string.format("Enchanted Book (%s): apply %s %s to gear at an anvil (max %s).",
            roman, en, roman, maxRoman),
        string.format("Зачарованная книга (%s): %s %s на наковальне (макс. %s).",
            roman, ru, roman, maxRoman)
end
-- 附魔书物品 id
local function BookItem(id)
    local cfg = R.Config()
    local prefix = (type(cfg) == "table" and type(cfg.BookItemPrefix) == "string")
        and cfg.BookItemPrefix or "ench_book_"
    return prefix .. id
end
R.BookItem = BookItem
-- 注册一本附魔书：item id / 图标 / glint 系列 / 三语名与简介
-- level == nil 时注册"满级版"（原行为，id = ench_book_<id>）；
-- level 给数字时注册该等级的独立物品（id = ench_book_<id>_<level>），
-- 供 JEI 把每个等级各列一本（需求：图鉴要能看到所有附魔等级的附魔书）。
-- 两个版本的图标 / glint 完全一致，靠 label 与简介区分等级。
local function RegisterBook(id, level)
    if type(id) ~= "string" or id == "" then return false end
    local maxLevel = (type(MCF_ENCH) == "table" and type(MCF_ENCH.MaxLevel) == "function")
        and MCF_ENCH.MaxLevel(id) or 1
    local zh, en, ru = LabelOf(id)
    local dz, de, dr = BookDesc(zh, en, ru, maxLevel)
    local itemId = BookItem(id)
    local label, labelEn, labelRu = "附魔书·" .. zh,
        "Enchanted Book (" .. en .. ")", "Зачарованная книга (" .. ru .. ")"
    if level ~= nil then
        local lv = math.floor(tonumber(level) or 0)
        if lv < 1 or lv > maxLevel then return false end
        if lv == maxLevel then
-- 满级版与原来的 id 完全一致，不另造一份
            local dlz, dle, dlr = BookDescLevel(zh, en, ru, lv, maxLevel)
            dz, de, dr = dlz, dle, dlr
        else
            itemId = BookItem(id) .. "_" .. tostring(lv)
            dz, de, dr = BookDescLevel(zh, en, ru, lv, maxLevel)
            local roman = MCF_ENCH.ToRoman(lv) or tostring(lv)
            label = "附魔书·" .. zh .. " " .. roman
            labelEn = "Enchanted Book (" .. en .. " " .. roman .. ")"
            labelRu = "Зачарованная книга (" .. ru .. " " .. roman .. ")"
        end
    end
    local spec = {
        id = itemId,
        label = label,
        labelEn = labelEn,
        labelRu = labelRu,
        description = dz,
        descriptionEn = de,
        descriptionRu = dr,
        maxStack = 1,
        category = "item",
        sprite = "MCF_ICON_BOOK_" .. string.upper(id),
        blockIcon = "MCF_ICON_BOOK_" .. string.upper(id),
        glint = "MCF_GLINT_BOOK",
        tags = "ench_book",
    }
-- 等级版额外带一个字段，铁砧 / 图鉴都能读出"这本书是几级"
    if level ~= nil then spec.enchLevel = math.floor(tonumber(level) or 0) end
    local ret = B.CallRaw("_mcf", "mcf_register_item", { spec })
    if type(ret) == "table" and ret.ok == true then
        State.books[itemId] = true
        return true
    end
    if type(ret) == "table" and type(ret.err) == "string" then
        B.Log("book register refused: " .. tostring(itemId) .. " " .. ret.err)
    end
    return false
end
-- 三叉戟：weapon="sword" 让它复用剑的近战 / 耐久链路；投掷在核心模组里单独绑定
local function RegisterTrident()
    local cfg = R.Config()
    local t = (type(cfg) == "table" and type(cfg.Trident) == "table") and cfg.Trident or {}
    local spec = {
        id = "trident",
        label = "三叉戟",
        labelEn = "Trident",
        labelRu = "Трезубец",
        description = "近战伤害 8，右键投掷（命中造成伤害并落地，忠诚附魔会自动飞回）。",
        maxStack = 1,
        category = "weapon",
        weapon = "sword",
        damage = tonumber(t.damage) or 8,
        durability = tonumber(t.durability) or 250,
        sprite = "MCF_ICON_TRIDENT",
        blockIcon = "MCF_ICON_TRIDENT",
        glint = "MCF_GLINT_TRIDENT",
        tags = "trident",
    }
    local ret = B.CallRaw("_mcf", "mcf_register_item", { spec })
    return type(ret) == "table" and ret.ok == true
end
-- 三个设备方块：附魔台 / 铁砧 / 书架（掉落自身）
-- material / tool / tier 逐块声明：附魔台与铁砧走镐子口径，书架仍是斧头口径
-- description 必须写在 spec 里：这几件没有物品配置表条目，只认这一处来源
local BLOCK_SPECS = {
    { name = "enchanting_table", label = "附魔台", labelEn = "Enchanting Table",
      labelRu = "Стол зачарований", hardness = 5.0, resistance = 1200.0,
      material = "stone", tool = "pickaxe", tier = 1, background = true,
      sprite = "MCFE_BLOCK_ENCHANTING_TABLE",
      description = "右键放入装备与青金石，消耗经验等级随机附魔。"
          .. "周围 2 格内的书架越多，可选的词条等级越高（上限 15 个）。",
      descriptionEn = "Right-click to place gear and lapis, then spend XP levels on random"
          .. " enchantments. More bookshelves within 2 cells means higher-level offers (max 15).",
      descriptionRu = "ПКМ: положите предмет и лазурит, затем потратьте уровни опыта"
          .. " на случайные чары. Чем больше книжных полок в радиусе 2 клеток, тем выше уровень (до 15)." },
    { name = "anvil", label = "铁砧", labelEn = "Anvil", labelRu = "Наковальня",
      hardness = 5.0, resistance = 1200.0,
      material = "stone", tool = "pickaxe", tier = 1, background = true,
      sprite = "MCFE_BLOCK_ANVIL",
      description = "左格放装备、右格放附魔书或同类装备：附魔书添加词条，"
          .. "同类装备合并词条并修复耐久。每次消耗经验等级。",
      descriptionEn = "Gear on the left, an enchanted book or a matching item on the right:"
          .. " books add enchantments, matching items merge enchantments and repair durability."
          .. " Each use costs XP levels.",
      descriptionRu = "Слева предмет, справа зачарованная книга или такой же предмет:"
          .. " книга добавляет чары, такой же предмет объединяет чары и чинит прочность."
          .. " Каждое использование стоит уровней опыта." },
    { name = "bookshelf", label = "书架", labelEn = "Bookshelf", labelRu = "Книжная полка",
      hardness = 1.5, resistance = 1.5,
      material = "wood", tool = "axe", tier = 0,
      sprite = "MCFE_BLOCK_BOOKSHELF",
      description = "摆在附魔台周围可提升附魔等级，半径 2 格内最多计入 15 个。",
      descriptionEn = "Place around an enchanting table to raise enchantment levels;"
          .. " up to 15 count within a 2-cell radius.",
      descriptionRu = "Ставьте вокруг стола зачарований, чтобы повысить уровень чар;"
          .. " в радиусе 2 клеток учитывается до 15 полок." },
}
-- 方块物品栏图标：等距小方块（与方块贴图分开登记，避免平铺图盖掉图标）
local BLOCK_ICONS = {
    enchanting_table = "MCFE_ICON_ENCHANTING_TABLE",
    anvil = "MCFE_ICON_ANVIL",
    bookshelf = "MCFE_ICON_BOOKSHELF",
}
local function RegisterBlocks()
    local pending = 0
    local i
    for i = 1, #BLOCK_SPECS do
        local spec = BLOCK_SPECS[i]
        if State.blockIds[spec.name] == nil then
            local ret = B.CallRaw("_mcf", "mcf_register_block", { {
                name = spec.name,
                label = spec.label,
                labelEn = spec.labelEn,
                labelRu = spec.labelRu,
                sprite = spec.sprite,
                hardness = spec.hardness,
                resistance = spec.resistance,
                material = spec.material,
                tool = spec.tool,
                tier = spec.tier,
                solid = true,
                background = spec.background,
                drop = spec.name,
            } })
            if type(ret) == "table" and ret.ok == true then
-- 注册器回的 id 是方块名；数字 id 由方块系统自己分配，这里只记"已登记"
                local item = B.CallRaw("_mcf", "mcf_register_item", { {
                    id = spec.name,
                    label = spec.label,
                    labelEn = spec.labelEn,
                    labelRu = spec.labelRu,
                    maxStack = 64,
                    category = "block",
                    block = spec.name,
                    sprite = BLOCK_ICONS[spec.name],
                    blockIcon = BLOCK_ICONS[spec.name],
                    description = spec.description,
                    descriptionEn = spec.descriptionEn,
                    descriptionRu = spec.descriptionRu,
                } })
                if type(item) == "table" and item.ok == true then
                    State.blockIds[spec.name] = 1
                else
                    pending = pending + 1
                end
            else
                pending = pending + 1
            end
        end
    end
    return pending
end
-- 物品注册：附魔书逐本（每个等级各一本）+ 三叉戟；全部成功才算 done
local function TryItems()
    if State.items.done or State.items.gaveUp then return end
    local cfg = R.Config()
    local books = (type(cfg) == "table" and type(cfg.Books) == "table") and cfg.Books or {}
    if #books == 0 then
        State.items.gaveUp = true
        B.Log("book list empty, registration skipped")
        return
    end
    State.items.tries = State.items.tries + 1
    local okCount, wantCount = 0, 0
    local i, lv
    for i = 1, #books do
        local id = type(books[i]) == "table" and books[i].id or nil
        if type(id) == "string" and id ~= "" then
            local maxLevel = MCF_ENCH.MaxLevel(id) or 1
-- 每个等级各注册一本：1..maxLevel。最后一本（满级）沿用原 id，其余带 _<level> 后缀。
            for lv = 1, maxLevel do
                wantCount = wantCount + 1
                local itemId = (lv == maxLevel) and BookItem(id)
                    or (BookItem(id) .. "_" .. tostring(lv))
                if State.books[itemId] == true then
                    okCount = okCount + 1
                elseif RegisterBook(id, lv) then
                    okCount = okCount + 1
                end
            end
        end
    end
    local tridentOk = RegisterTrident()
    if tridentOk then okCount = okCount + 1 end
    wantCount = wantCount + 1
    if okCount >= wantCount then
        State.items.done = true
-- 文案只报"书"的件数：wantCount 含三叉戟，单列成 books=<词条数> levels=<书件数>
        B.Log("items registered: books=" .. #books
            .. " levels=" .. tostring(wantCount - 1)
            .. " trident=" .. tostring(tridentOk))
        return
    end
    if State.items.tries >= MAX_TRIES then
        State.items.gaveUp = true
        B.Log("items gave up after " .. State.items.tries .. " tries: "
            .. okCount .. "/" .. wantCount)
    end
end
local function TryBlocks()
    if State.blocks.done or State.blocks.gaveUp then return end
    State.blocks.tries = State.blocks.tries + 1
    local pending = RegisterBlocks()
    if pending == 0 then
        State.blocks.done = true
        B.Log("blocks registered: " .. #BLOCK_SPECS)
        return
    end
    if State.blocks.tries >= MAX_TRIES then
        State.blocks.gaveUp = true
        B.Log("blocks gave up after " .. State.blocks.tries .. " tries: pending=" .. pending)
    end
end
-- 物理帧：推进两类注册；data 未就绪（加载 / 换局窗口）时什么都不做
function R.Step(frame)
    if type(data) ~= "table" then return end
    TryItems()
    TryBlocks()
end
-- 换局：进度归零重新登记（方块表进程级常驻，同名幂等）
function R.Reset()
    State.items.done, State.items.gaveUp, State.items.tries = false, false, 0
    State.blocks.done, State.blocks.gaveUp, State.blocks.tries = false, false, 0
    State.books = {}
    State.blockIds = {}
end
-- 注册结果查询（面板 / 调试用）
function R.Ready()
    return State.items.done == true and State.blocks.done == true
end
