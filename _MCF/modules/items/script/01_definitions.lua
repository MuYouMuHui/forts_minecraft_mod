-- definitions：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.items -- 本机模块上下文
-- items 模块（原 _MCF_items，已并入 _MCF_actors）
__MCF_SCOPE.SID = MCF_SID
MCFItems = MCFItems or {}
__MCF_SCOPE.Items = MCFItems
__MCF_SCOPE.Items.version = "0.4.1-v035a"  -- 新增掉落物合堆（MergeNearby）
-- 附魔三设备只在 _MCF_enchant 存在时可用：物品表、配方与图标都依赖该模组。
__MCF_SCOPE.Items.enchantOnly = {
    enchanting_table = true,
    anvil = true,
    bookshelf = true,
}
function __MCF_SCOPE.Items.EnchantAddonActive()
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
function __MCF_SCOPE.Items.IsAvailable(item)
    if __MCF_SCOPE.Items.enchantOnly[item] ~= true then return true end
    return __MCF_SCOPE.Items.EnchantAddonActive()
end
-- item -> { item, label, block, sprite, maxStack }
__MCF_SCOPE.Items.items = {}
__MCF_SCOPE.Items.itemOrder = {}
__MCF_SCOPE.Items.views = {}
__MCF_SCOPE.SID.Load("modules/items/config/config.lua")
__MCF_SCOPE.SID.Load("modules/items/config/config_en.lua")  -- 英文名/简介表（英文模式才用）
__MCF_SCOPE.SID.Load("modules/items/config/config_ru.lua")  -- 俄语名/简介表（俄语模式才用）
-- 药水与酿造材料：药水按瓶型生成，另加材料表，直接并进 Config.Items
__MCF_SCOPE.SID.Load("modules/items/config/config_potions.lua")
__MCF_SCOPE.Config = __MCF_SCOPE.Items.Config or {}
__MCF_SCOPE.FPS = 25
__MCF_SCOPE.EPS = 1e-6
-- 语言选择：物品名 / 简介按引擎语言取中 / 英 / 俄三套文案。
-- 判定与框架 MCF_Language 的降级一致：中文（含 "chin"）用中文表，
-- 俄语（含 "russ" 或 ru 开头）用俄语表，
-- 其它任何语言（含引擎还没就绪的 nil）都落英文。
__MCF_SCOPE.langRawSeen = "？"  -- 上次问 Language() 拿到的原始值（"？"=还没问过）
__MCF_SCOPE.langMode = "en"  -- 上次判定的文案语言："zh" / "en" / "ru"
function __MCF_SCOPE.ItemLang()  -- 当前物品文案用哪套表
    if type(Language) == "function" then
        local ok, raw = MCF_Invoke(Language)
        if ok and type(raw) == "string" then
            local key = string.lower(raw)
            if key ~= __MCF_SCOPE.langRawSeen then
                __MCF_SCOPE.langRawSeen = key
                if string.find(key, "chin", 1, true) ~= nil then
                    __MCF_SCOPE.langMode = "zh"
                elseif string.find(key, "russ", 1, true) ~= nil
                    or string.find(key, "ru", 1, true) == 1 then
                    __MCF_SCOPE.langMode = "ru"
                else
                    __MCF_SCOPE.langMode = "en"
                end
            end
        end
    end
    return __MCF_SCOPE.langMode
end
function __MCF_SCOPE.EnglishMode()  -- 是否用英文物品文案（中文 / 俄语模式都是 false）
    return __MCF_SCOPE.ItemLang() == "en"
end
-- 取某物品的英文定义（没有就 nil）
function __MCF_SCOPE.EnDef(item)
    local table_ = __MCF_SCOPE.Config.ItemsEn
    if type(table_) ~= "table" then return nil end
    return table_[item]
end
-- 取某物品当前语言的覆盖定义：俄语查俄语表（缺了就退回英文表），英文查英文表，中文返回 nil
function __MCF_SCOPE.LangDef(item)
    local mode = __MCF_SCOPE.ItemLang()
    if mode == "ru" then
        local ru = __MCF_SCOPE.Config.ItemsRu
        local def = nil
        if type(ru) == "table" then def = ru[item] end
        if def ~= nil then return def end
        local en = __MCF_SCOPE.Config.ItemsEn
        if type(en) == "table" then return en[item] end
        return nil
    end
    if mode == "en" then
        local en = __MCF_SCOPE.Config.ItemsEn
        if type(en) ~= "table" then return nil end
        return en[item]
    end
    return nil
end
-- 模式化名称 / 简介 ------------------------------------------------------------
-- 同一件物品在不同玩法模式里叫不同的名字。目前有两件：
--   knockback_stick —— 起床战争（data.mcfMode == "bedwars"）里它就是"击退棒"
--                      （命中把目标推开 3 格，是这个模式的核心玩法道具）；
--                      其它模式（生存对抗 / 饥饿游戏 / 还没投票）叫"烈焰棒"，
--                      因为外观本来就是烈焰棒，那些模式里没有击退棒这套玩法。
--   gunpowder       —— 起床战争里叫"回城火药"（右键读条 5 秒传回本队家岛）；
--                      其它模式仍是"火药"，只是普通合成材料。
-- ★ 为什么不在 config 里写死：config 在 RegisterItem 时就被**复制**进 Items.items，
--   而且模式是运行期才定下来的（投票结算时写 data.mcfMode）。
--   所以这里在"取名字的那一刻"按 data.mcfMode 现算，三个出口都走它：
--   · Items.ItemList()      —— 快捷栏 / JEI / 背包标签表（UI.itemLabels）的来源
--   · Items.LabelFor()      —— 掉落物名字 / mcf_items_label()
--   · mcf_items_define()    —— 提示框拿完整定义的那条路（见 02_simulation.lua）
--   静态名字仍然留在 config 里，写的是**非起床战争**的那一份。
-- ★ 新增条目后必须同步 scripts/mode/mode.lua 的 MODE_NAMED_ITEMS，
--   否则已经缓存住的旧名字刷不掉。
-- 语言：三套都要写，否则英文 / 俄语模式下会掉回中文。
local MODE_NAMES = {
    knockback_stick = {
        bedwars = {
            zh = {
                label = "击退棒",
                description = "命中把目标击退 3 格，伤害很低。",
            },
            en = {
                label = "Knockback Stick",
                description = "Hitting a target knocks it back 3 cells. Very low damage.",
            },
            ru = {
                label = "Отбрасывающая палка",
                description = "Попадание отбрасывает цель на 3 клетки. Урон очень мал.",
            },
        },
    },
-- 火药：起床战争里它被改造成回城道具（右键读条后传回本队家岛）
    gunpowder = {
        bedwars = {
            zh = {
                label = "回城火药",
                description = "右键使用：5 秒后回到主岛。读条期间移动或受击会中断，火药退回背包。",
            },
            en = {
                label = "Return Gunpowder",
                description = "Right-click: return to your home island after 5 s. Moving or taking a hit interrupts it and puts the powder back.",
            },
            ru = {
                label = "Порох возврата",
                description = "ПКМ: возврат на домашний остров через 5 с. Движение или удар прерывают и возвращают порох.",
            },
        },
    },
}
local function CurrentModeId()
    if type(data) == "table" and type(data.mcfMode) == "string" and data.mcfMode ~= "" then
        return data.mcfMode
    end
-- 还没投票 / 单机：按"非起床战争"处理（= 用 config 里的静态名字）
    return "survival"
end
-- 返回 { label=, description= } 或 nil（nil = 这个模式下没有改名，用 config 的）
function __MCF_SCOPE.ModeNameOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local entry = MODE_NAMES[item]
    if type(entry) ~= "table" then return nil end
    local byMode = entry[CurrentModeId()]
    if type(byMode) ~= "table" then return nil end
    local text = byMode[__MCF_SCOPE.ItemLang()]
    if type(text) ~= "table" then text = byMode.zh end
    if type(text) ~= "table" then return nil end
    return text
end
-- 基础工具
-- 中英双语日志：实现和文案表都在框架里（各模组共用同一份）
-- 掉落物日志很密，仍然只写文件不刷控制台（LogToFileW）
__MCF_SCOPE.savedPath = path
__MCF_SCOPE.logOk, __MCF_SCOPE.logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = __MCF_SCOPE.savedPath
__MCF_SCOPE.Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    __MCF_SCOPE.Logger = MCFLog
elseif __MCF_SCOPE.logOk and type(__MCF_SCOPE.logMod) == "table" and type(__MCF_SCOPE.logMod.Write) == "function" then
    __MCF_SCOPE.Logger = __MCF_SCOPE.logMod
end
-- 把本环境的 Log / LogToFile 也换成双语单行日志（自动补 [MCF.Items] 前缀）
-- Log / LogToFile 的双语安装由合并后的根 script.lua 统一做（前缀 [MCF.Actors]）
__MCF_SCOPE.EngineLogRef = nil
if type(Log) == "function" then __MCF_SCOPE.EngineLogRef = Log end
-- 高频诊断日志（掉落物生成 / 拾取 / 同步 / 每 4 秒的状态行）只在调试开关打开时输出，
-- 正常对局里这些行会刷满 log.txt。错误与警告不受影响。
__MCF_SCOPE.DIAG_PREFIXES = {
    "spawn id=", "recv spawn #", "take id=", "sync-remove ", "sync-count ",
    "peek ", "remove id=", "drop lifted", "drop pulled", "state frame=",
    "merge ",
}
function __MCF_SCOPE.ItemsDebugOn()
    if __MCF_SCOPE.Logger ~= nil and type(__MCF_SCOPE.Logger.IsDebug) == "function" then
        return __MCF_SCOPE.Logger.IsDebug() == true
    end
    local cfg = __MCF_SCOPE.Items.Config or __MCF_SCOPE.Config
    return type(cfg) == "table" and cfg.Debug == true
end
function __MCF_SCOPE.IsDiagMessage(text)
    for i = 1, #__MCF_SCOPE.DIAG_PREFIXES do
        local p = __MCF_SCOPE.DIAG_PREFIXES[i]
        if text:sub(1, #p) == p then return true end
    end
    return false
end
function __MCF_SCOPE.ItemsLog(msg)
    local text = tostring(msg)
    if __MCF_SCOPE.IsDiagMessage(text) and not __MCF_SCOPE.ItemsDebugOn() then return false end
    if __MCF_SCOPE.Logger ~= nil and type(__MCF_SCOPE.Logger.Write) == "function" then
        __MCF_SCOPE.Logger.Write("[MCF.Items] ", text, true)
        return true
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Items] " .. text)
    elseif __MCF_SCOPE.EngineLogRef ~= nil then
        MCF_Invoke(__MCF_SCOPE.EngineLogRef, "[MCF.Items] " .. text)
    end
    return true
end
function __MCF_SCOPE.ReloadConfig()
    __MCF_SCOPE.ItemsLog("config: restart to apply changes")
end
-- 控件坐标系是全局状态：掉落物全是 worldRelative，进出必须还原。
function __MCF_SCOPE.WithControlFrame(frame, fn, ...)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, frame) end
    local results = { MCF_Invoke(fn, ...) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then
        __MCF_SCOPE.ItemsLog("control frame call failed: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
function __MCF_SCOPE.CallFramework(fnName, ...)
    if type(MCF_CallScript) ~= "function" then return nil end
    local args = { ... }
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf"), -1, fnName, args, nil)
    if not ok then return nil end
    if type(ret) == "table" and ret.ok == false then return nil end
    if type(ret) == "table" and ret.data ~= nil then return ret.data end
    return ret
end
function __MCF_SCOPE.IsAuthority()
    if type(GetLocalClientIndex) ~= "function" then return true end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok then return true end
    value = tonumber(value)
    if value == nil then return true end
    return value == 0
end
function __MCF_SCOPE.EnsureShared()
    if type(data) ~= "table" then data = {} end
    local state = data.mcfItems
    if type(state) ~= "table" then
        state = { nextId = 1, items = {}, byKey = {} }
        data.mcfItems = state
    end
    if type(state.items) ~= "table" then state.items = {} end
    if type(state.byKey) ~= "table" then state.byKey = {} end
-- 严格拾取账本（需求：同一掉落物只允许被一名玩家拾取且仅生效一次）。
-- 三张表都放在共同 data 里，各端在同一物理帧读写同一份数据，
-- 所以"谁先认领"在各端是同一个答案，不需要额外的确认广播。
--   taken[id]    = true  → 这条掉落记录本局已经彻底结算（消失 / 被捡空 / 被销毁）
--   consumed[id] = n     → 这条记录累计已经发放出去的数量
--   capacity[id] = n     → 这条记录历史出现过的最大数量（合堆 / 数量同步会变大）
-- 判定"还能发多少"只读 consumed / capacity：即使某个已被捡空的 id 因为
-- 晚到的生成包又出现一条记录，consumed >= capacity 也会直接拒绝，绝不再发第二份。
    if type(state.taken) ~= "table" then state.taken = {} end
    if type(state.consumed) ~= "table" then state.consumed = {} end
    if type(state.capacity) ~= "table" then state.capacity = {} end
    state.nextId = math.max(1, math.floor(tonumber(state.nextId) or 1))
    local maxId = 0
    for i = 1, #state.items do
        local it = state.items[i]
        if type(it) == "table" then
            local id = math.floor(tonumber(it.id) or 0)
            if id > maxId then maxId = id end
            local key = it.key
            if type(key) == "string" and key ~= "" and state.byKey[key] == nil then
                state.byKey[key] = id
            end
        end
    end
    if maxId >= state.nextId then state.nextId = maxId + 1 end
    return state
end
function __MCF_SCOPE.GridInfo()
    local info = __MCF_SCOPE.CallFramework("mcf_api_GetGridInfo")
    if type(info) ~= "table" then return nil end
    local cell = tonumber(info.cell_size or info.cellSize)
    if cell == nil or cell <= 0 then return nil end
    return {
        columns = tonumber(info.columns) or 0,
        rows = tonumber(info.rows) or 0,
        cell = cell,
        originX = tonumber(info.origin_x or info.originX) or 0,
        originY = tonumber(info.origin_y or info.originY) or 0,
    }
end
__MCF_SCOPE.cachedUpSign = nil
function __MCF_SCOPE.UpSign()
    if __MCF_SCOPE.cachedUpSign == 1 or __MCF_SCOPE.cachedUpSign == -1 then return __MCF_SCOPE.cachedUpSign end
    local s = __MCF_SCOPE.CallFramework("mcf_api_GetUpSign")
    s = tonumber(s)
    if s == 1 or s == -1 then
        __MCF_SCOPE.cachedUpSign = s
        return s
    end
    return 1
end
-- 物品定义（本模块是唯一权威来源）
function __MCF_SCOPE.MaxStackOf(item)
    local def = __MCF_SCOPE.Items.items[item]
    if def ~= nil and (def.category == "tool" or def.category == "armor") then
        return 1
    end
    if def ~= nil and type(def.maxStack) == "number" and def.maxStack >= 1 then
        return math.floor(def.maxStack)
    end
    local fallback = tonumber(__MCF_SCOPE.Config.DefaultMaxStack) or 64
    if fallback < 1 then fallback = 64 end
    return math.floor(fallback)
end
-- 耐久度上限查询（带缓存）：定义了 durability 的物品返回正整数，
-- 没有的返回 nil（无耐久概念，挖 / 打 / 穿都不扣）。
-- tooltip 每帧悬停会查，缓存避免反复翻定义表（同 MaxStackOf 的廉价原则）。
local maxDurCache = {}
function __MCF_SCOPE.MaxDurOf(item)
    local cached = maxDurCache[item]
    if cached ~= nil then
        if cached > 0 then return cached end
        return nil
    end
    local def = __MCF_SCOPE.Items.items[item]
    local maxDur = (def ~= nil) and tonumber(def.durability) or nil
    if maxDur ~= nil and maxDur >= 1 then
        maxDur = math.floor(maxDur)
        maxDurCache[item] = maxDur
        return maxDur
    end
    maxDurCache[item] = 0  -- 0 = 查过、没有耐久
    return nil
end
-- 装备遮罩按物品类型归并，所有材质共用同一套纹理
local function GearGlintSeries(item)
    if type(item) ~= "string" or item == "" then return nil end
-- 命名空间物品（"3850058325:sword"）先剥前缀再匹配，规则同 HeldGlintKey
    if type(MCF_ItemBase) == "function" then
        item = MCF_ItemBase(item)
        if item == "" then return nil end
    end
    if string.find(item, "^ench_book_", 1) ~= nil then return "MCF_GLINT_BOOK" end
    if item == "bow" or string.sub(item, -4) == "_bow" then return "MCF_GLINT_BOW" end
    if item == "crossbow" or item == "crossbow_loaded"
        or string.find(item, "crossbow", 1, true) ~= nil then
        return "MCF_GLINT_CROSSBOW"
    end
    if item == "trident" or string.sub(item, -8) == "_trident" then return "MCF_GLINT_TRIDENT" end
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
-- 注册/补全一条物品定义。
-- spec = { item=, label=, block=, sprite=, maxStack=, category=, blockIcon= }
-- 配置表里的 label / maxStack / description / blockIcon / category
-- 优先于调用方传进来的值：物品信息归物品系统管，方块模组不能覆盖。
function __MCF_SCOPE.Items.RegisterItem(spec)
    if type(spec) ~= "table" then return false end
    local item = spec.item or spec.name or spec.block
    if type(item) ~= "string" or item == "" then return false end
    local cfg = nil
-- override = true：调用方压过配置表。
-- 内置物品的信息归物品系统管（配置表优先），但外部模组想改一件内置物品
-- （比如把木剑攻击力调高）时必须能压过去，否则"可扩展"就是空话。
    if spec.override ~= true and type(__MCF_SCOPE.Config.Items) == "table" then
        cfg = __MCF_SCOPE.Config.Items[item]
    end
    local existed = __MCF_SCOPE.Items.items[item] ~= nil
    local def = __MCF_SCOPE.Items.items[item]
    if def == nil then
        def = { item = item }
        __MCF_SCOPE.Items.items[item] = def
    end
-- 图标 / 对应方块：配置表 > 调用方（方块系统）> 已有值
    def.block = spec.block or def.block or item
    if type(cfg) == "table" and type(cfg.sprite) == "string" and cfg.sprite ~= "" then
        def.sprite = cfg.sprite
    elseif type(spec.sprite) == "string" and spec.sprite ~= "" then
        def.sprite = spec.sprite
    elseif type(def.sprite) ~= "string" or def.sprite == "" then
        def.sprite = "MCF_GRID_TEX"
    end
-- 显示名：配置表优先
    if type(cfg) == "table" and type(cfg.label) == "string" and cfg.label ~= "" then
        def.label = cfg.label
    elseif type(spec.label) == "string" and spec.label ~= "" then
        def.label = spec.label
    elseif type(def.label) ~= "string" or def.label == "" then
        def.label = def.block
    end
-- 外语名：外部模组自带三语时直接写进定义（LabelFor 按当前语言取）。
-- 不写就不生成字段，LabelFor 照旧回落 def.label / 语言表。
    if type(spec.labelEn) == "string" and spec.labelEn ~= "" then
        def.labelEn = spec.labelEn
    end
    if type(spec.labelRu) == "string" and spec.labelRu ~= "" then
        def.labelRu = spec.labelRu
    end
-- 外语简介：与外语名同一套回退链（mcf_items_define 的 LangDef 覆盖走语言表，
-- 语言表没有这条物品时才用定义自带的 descriptionEn / descriptionRu）。
-- ★ 外部模组的方块与附魔书都不在语言表里，这里是它们唯一能带外语简介的地方。
    if type(spec.descriptionEn) == "string" and spec.descriptionEn ~= "" then
        def.descriptionEn = spec.descriptionEn
    end
    if type(spec.descriptionRu) == "string" and spec.descriptionRu ~= "" then
        def.descriptionRu = spec.descriptionRu
    end
-- 附魔书的等级标记：注册时每个等级都会写入；满级版 id 不带 _<n> 后缀，仍带该字段。
-- 铁砧应用与 JEI 排序都要读它，缺失时再按词条上限兜底。
    local enchLevel = tonumber(spec.enchLevel)
    if enchLevel ~= nil and enchLevel >= 1 then
        def.enchLevel = math.floor(enchLevel)
    end
-- 堆叠上限：配置表优先
    if type(cfg) == "table" and type(cfg.maxStack) == "number" then
        def.maxStack = math.max(1, math.floor(cfg.maxStack))
    elseif type(spec.maxStack) == "number" then
        def.maxStack = math.max(1, math.floor(spec.maxStack))
    elseif type(def.maxStack) ~= "number" then
        def.maxStack = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.DefaultMaxStack) or 64))
    end
-- 简介：配置表 > 调用方 spec > 空串
-- ★ spec.description 必须接住：外部模组（附魔拓展 / 维度拓展）注册的方块与附魔书
--   没有配置表条目，唯一能带简介的地方就是注册 spec。以前这里只认配置表，
--   spec.description 被整条丢掉 —— 表现就是「附魔台 / 铁砧 / 书架 / 附魔书全都没简介」，
--   提示框里只剩标题一行。
    if type(cfg) == "table" and type(cfg.description) == "string" then
        def.description = cfg.description
    elseif type(spec.description) == "string" and spec.description ~= "" then
        def.description = spec.description
    elseif def.description == nil then
        def.description = ""
    end
-- 物品类型：配置表 > 方块系统同步
    if type(cfg) == "table" and type(cfg.category) == "string" and cfg.category ~= "" then
        def.category = cfg.category
    elseif type(spec.category) == "string" and spec.category ~= "" then
        def.category = spec.category
    elseif type(def.category) ~= "string" or def.category == "" then
        def.category = "block"
    end
-- 附魔闪光遮罩层系列（槽位图标叠加，10_glint.lua 消费）：
-- spec/config 显式指定优先（附魔书写 "MCF_GLINT_BOOK"）；其余按物品类型归并，
-- 同类型的木/石/铜/铁/金/钻石/下界合金共用一套遮罩。
    if type(cfg) == "table" and type(cfg.glint) == "string" and cfg.glint ~= "" then
        def.glint = cfg.glint
    elseif type(spec.glint) == "string" and spec.glint ~= "" then
        def.glint = spec.glint
    elseif def.glint == nil then
        local series = GearGlintSeries(item)
        if series ~= nil then def.glint = series end
    end
-- 工具 / 护具 / 武器 / 食物字段：只有配置表能给（方块系统没有这个概念）
-- tool / tier 工具类型与等级（挖掘判定用，见 _MCF/blocks/registry.lua）
-- armor 护具槽：head / chest / legs / feet
-- defense 防御值（护甲条把它加起来当护甲值）
-- armorMask 人物遮罩贴图用的目录名（am 文件夹里的目录）
-- weapon 武器类型（目前只有 "sword"）
-- damage 武器伤害（近战扣血的原始值，护甲减免前）
-- food / heal 食物：回复的饱食度 / 生命
    if type(cfg) == "table" then
        if type(cfg.tool) == "string" and cfg.tool ~= "" then
            def.tool = cfg.tool
        end
        local tier = tonumber(cfg.tier)
        if tier ~= nil then
            def.tier = math.max(0, math.floor(tier))
        end
        if type(cfg.armor) == "string" and cfg.armor ~= "" then
            def.armor = cfg.armor
        end
        local defense = tonumber(cfg.defense)
        if defense ~= nil then
            def.defense = math.max(0, math.floor(defense))
        end
        if type(cfg.armorMask) == "string" and cfg.armorMask ~= "" then
            def.armorMask = cfg.armorMask
        end
        if type(cfg.weapon) == "string" and cfg.weapon ~= "" then
            def.weapon = cfg.weapon
        end
        local damage = tonumber(cfg.damage)
        if damage ~= nil then
            def.damage = math.max(0, math.floor(damage))
        end
-- reach 近战攻击距离（格）；锄头这类长柄武器靠它比普通近战远。
-- 不写 = 用 vitals 里的全局 attackReachCells（默认 3.0）。
        local reach = tonumber(cfg.reach)
        if reach ~= nil and reach > 0 then
            def.reach = reach
        end
-- knockbackCells 命中后把目标水平推开的距离（格）；击退棒这类"推人"武器用。
-- 只声明意图，真正换算成速度在 player/vitals 里做（各端同一份配置，结果一致）。
        local knockbackCells = tonumber(cfg.knockbackCells)
        if knockbackCells ~= nil and knockbackCells > 0 then
            def.knockbackCells = knockbackCells
        end
-- durability 耐久度上限（原版数值）：> 0 的物品有耐久概念，实例存 entry.dur
        local durability = tonumber(cfg.durability)
        if durability ~= nil and durability > 0 then
            def.durability = math.max(1, math.floor(durability))
        end
-- 长矛专用字段（原版口径）：
-- minReach 最短攻击距离（格），attackSpeed 每次攻击冷却（次/秒），
-- spearMult 冲锋倍率（保留字段，当前不参与突刺伤害）；spearDelay 冲锋生效延迟（秒），
-- spearStages 三段时长；冲锋突刺：水平前方检测到目标即突刺一次，伤害=物品 damage
        local minReach = tonumber(cfg.minReach)
        if minReach ~= nil and minReach > 0 then
            def.minReach = minReach
        end
        local attackSpeed = tonumber(cfg.attackSpeed)
        if attackSpeed ~= nil and attackSpeed > 0 then
            def.attackSpeed = attackSpeed
        end
        local spearMult = tonumber(cfg.spearMult)
        if spearMult ~= nil and spearMult > 0 then
            def.spearMult = spearMult
        end
        local spearDelay = tonumber(cfg.spearDelay)
        if spearDelay ~= nil and spearDelay > 0 then
            def.spearDelay = spearDelay
        end
        if type(cfg.spearStages) == "table" then
            local stages = {}
            for i = 1, 3 do
                stages[i] = math.max(0, tonumber(cfg.spearStages[i]) or 0)
            end
            def.spearStages = stages
        end
        local food = tonumber(cfg.food)
        if food ~= nil then
            def.food = math.max(0, math.floor(food))
        end
        local heal = tonumber(cfg.heal)
        if heal ~= nil then
            def.heal = math.max(0, math.floor(heal))
        end
-- 饱和度：食物附带的一层缓冲（vitals 的饱腹条用它）
        local sat = tonumber(cfg.sat)
        if sat ~= nil then
            def.sat = math.max(0, sat)
        end
-- 药水字段：potionBase（色表短 id）/ potionKind（potion / splash）/
-- potionTier（ii / long，升级与延长版才有的档位）。
-- ★ 必须在这里显式搬运：本函数的字段是白名单，不写就丢。
--   mcf_items_list() 输出的是 Items.items 里的定义，丢了这两个字段之后
--   所有走列表的消费者（JEI 分组 / 排序 / 隐藏、提示框上色）都把药水
--   当成普通物品 —— 表现就是"药水没被正确分组、散落在杂项里"。
        if type(cfg.potionBase) == "string" and cfg.potionBase ~= "" then
            def.potionBase = cfg.potionBase
        end
        if type(cfg.potionKind) == "string" and cfg.potionKind ~= "" then
            def.potionKind = cfg.potionKind
        end
-- 档位丢了下游只能按 I 档算：丢的是时长与强度，物品图标与名字看不出来
        if cfg.potionTier == "ii" or cfg.potionTier == "long" then
            def.potionTier = cfg.potionTier
        end
    end
-- 外部模组注册的新物品没有配置表条目：武器 / 耐久 / 堆叠这类字段只能从 spec 取。
-- 走的是与配置表同一组字段名，避免两套写法；配置表存在的物品仍以配置为准。
    if type(cfg) ~= "table" then
        if type(spec.weapon) == "string" and spec.weapon ~= "" then
            def.weapon = spec.weapon
        end
        local damage = tonumber(spec.damage)
        if damage ~= nil then
            def.damage = math.max(0, math.floor(damage))
        end
        local durability = tonumber(spec.durability)
        if durability ~= nil and durability > 0 then
            def.durability = math.max(1, math.floor(durability))
        end
        local reach = tonumber(spec.reach)
        if reach ~= nil and reach > 0 then
            def.reach = reach
        end
        local tool = spec.tool
        if type(tool) == "string" and tool ~= "" then
            def.tool = tool
        end
        local tier = tonumber(spec.tier)
        if tier ~= nil then
            def.tier = math.max(0, math.floor(tier))
        end
    end
-- 物品栏图标：等距小方块预览。
-- 配置表可显式指定；否则用 "MCF_ICON_" .. 物品名大写。
    if type(cfg) == "table" and type(cfg.blockIcon) == "string" and cfg.blockIcon ~= "" then
        def.blockIcon = cfg.blockIcon
    elseif type(spec.blockIcon) == "string" and spec.blockIcon ~= "" then
        def.blockIcon = spec.blockIcon
    elseif type(def.blockIcon) ~= "string" or def.blockIcon == "" then
        def.blockIcon = "MCF_ICON_" .. string.upper(item)
    end
    if not existed then
        __MCF_SCOPE.Items.itemOrder[#__MCF_SCOPE.Items.itemOrder + 1] = item
-- 新物品入表 = 物品表变了：推一次版本号，让 JEI 这类"只取一次快照"的
-- 消费者能在下一个显示帧重取（否则运行期注册的附魔书 / 维度物品永远不进图鉴）。
        if type(__MCF_SCOPE.Items.BumpRevision) == "function" then
            MCF_Invoke(__MCF_SCOPE.Items.BumpRevision)
        end
    end
    return true
end
function __MCF_SCOPE.Items.SyncItems()
    local list = __MCF_SCOPE.CallFramework("mcf_api_GetBlockDrops")
    if type(list) ~= "table" then return 0 end
    local n = 0
    for i = 1, #list do
        if __MCF_SCOPE.Items.RegisterItem(list[i]) then n = n + 1 end
    end
    return n
end
-- 把 config.lua 里显式登记的物品全部注册一遍。
-- 为什么要单独做：煤/铁锭/钻石这类物品不是任何方块的“方块本身”，
-- 如果只等 mcf_api_GetBlockDrops 同步，它们会一直不存在；
-- 纯物品（不死图腾、下界合金碎片、木炭…）更是永远不会被同步到。
-- 顺序按名字排序，保证各端 ItemList 的次序一致。
function __MCF_SCOPE.Items.RegisterConfigured()
    if type(__MCF_SCOPE.Config.Items) ~= "table" then return 0 end
    local names = {}
    for name, cfg in pairs(__MCF_SCOPE.Config.Items) do
        if type(name) == "string" and name ~= "" and type(cfg) == "table" then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    local n = 0
    for i = 1, #names do
        if __MCF_SCOPE.Items.RegisterItem({ item = names[i] }) then n = n + 1 end
    end
    return n
end
-- 维度物品延迟挂载：_MCF_nether / _MCF_end 在自己的物理帧里注册方块，
-- 晚于本模块的 Load。这里用"探针方块"判断拓展是否就绪，就绪才把该组物品
-- 登记进配置表；没装拓展就一直不登记（JEI / 背包不会出现加载失败的图标）。
-- 返回：本次新加入的数量 + 名字数组（统一注册器补登记用）
function __MCF_SCOPE.Items.ApplyDimItems()
    local Config = __MCF_SCOPE.Config
    if type(Config) ~= "table" then return 0, {} end
    local groups = Config.DimItemGroups
    if type(groups) ~= "table" then return 0, {} end
    local items = Config.Items
    if type(items) ~= "table" then return 0, {} end
    local applied = Config.DimItemApplied
    if type(applied) ~= "table" then
        applied = {}
        Config.DimItemApplied = applied
    end
    local added, names = 0, {}
    for gi = 1, #groups do
        local group = groups[gi]
        if type(group) == "table" and type(group.key) == "string"
            and applied[group.key] ~= true then
            local probeId = 0
            if type(group.probe) == "string" then
                local ret = __MCF_SCOPE.CallFramework("mcf_api_GetBlockId", group.probe)
                if type(ret) == "table" then probeId = tonumber(ret.id) or 0 end
            end
            if probeId > 0 then
                applied[group.key] = true
                local list = group.items
                for i = 1, #(list or {}) do
                    local row = list[i]
                    local name = row[1]
                    if type(name) == "string" and items[name] == nil then
                        items[name] = {
                            label = row[2],
                            maxStack = 64,
-- 第 4 项：类别（省略 = block）；第 5 项：图标（纯物品用 MCF_ICON_*）
                            category = row[4] or "block",
                            description = row[3],
                            sprite = row[5],
                        }
                        added = added + 1
                        names[#names + 1] = name
                    end
                end
            end
        end
    end
    if added > 0 then
-- JEI 只在自己的 Load 取一次物品表：版本号变了它才重取（见 08_jei_frame.lua）
        Config.dimItemRevision = (tonumber(Config.dimItemRevision) or 0) + 1
    end
    return added, names
end
-- 对外：完整物品定义列表
-- 返回 { { item=, label=, sprite=, block=, maxStack= }, ... }
function __MCF_SCOPE.Items.ItemList()
    local out = {}
    for i = 1, #__MCF_SCOPE.Items.itemOrder do
        local def = __MCF_SCOPE.Items.items[__MCF_SCOPE.Items.itemOrder[i]]
        if def ~= nil and __MCF_SCOPE.Items.IsAvailable(def.item) then
-- 对应语言的覆盖表（中文模式是 nil，直接用原定义）
            local en = __MCF_SCOPE.LangDef(def.item)
            local langLabelSet = false
            if type(en) == "table"
                and ((type(en.label) == "string" and en.label ~= "")
                    or (type(en.description) == "string" and en.description ~= "")) then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                if type(en.label) == "string" and en.label ~= "" then
                    copy.label = en.label
                    langLabelSet = true
                end
                if type(en.description) == "string" and en.description ~= "" then
                    copy.description = en.description
                end
                def = copy
            end
-- 语言表里没有这条物品时退到定义自带的外语简介（与 mcf_items_define 同口径）
            local mode = __MCF_SCOPE.ItemLang()
            if mode == "en" and type(def.descriptionEn) == "string"
                and def.descriptionEn ~= "" then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                copy.description = def.descriptionEn
                def = copy
            elseif mode == "ru" and type(def.descriptionRu) == "string"
                and def.descriptionRu ~= "" then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                copy.description = def.descriptionRu
                def = copy
            end
-- 名称同样要落到 labelEn / labelRu：附魔书（_MCF_enchant 运行期注册，
-- 语言表里没有这条）之前只换简介不换名字，英文 / 俄文客户端里一直显示
-- "附魔书·节肢杀手 I" 这种中文标题 —— 与 LabelFor 的取词顺序保持一致。
            if langLabelSet ~= true and mode == "en"
                and type(def.labelEn) == "string" and def.labelEn ~= "" then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                copy.label = def.labelEn
                def = copy
            elseif langLabelSet ~= true and mode == "ru"
                and type(def.labelRu) == "string" and def.labelRu ~= "" then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                copy.label = def.labelRu
                def = copy
            end
-- 模式化名称：命中就再复制一份再改（绝不改注册表里的 def）
-- 顺序在语言覆盖**之后**：模式名比语言名更具体（同一件物品在起床战争里
-- 连名字带简介都换掉），所以它最后落地、压过语言表。
            local modeName = __MCF_SCOPE.ModeNameOf(def.item)
            if type(modeName) == "table" then
                local copy = {}
                for key, value in pairs(def) do copy[key] = value end
                if type(modeName.label) == "string" and modeName.label ~= "" then
                    copy.label = modeName.label
                end
                if type(modeName.description) == "string" and modeName.description ~= "" then
                    copy.description = modeName.description
                end
                def = copy
            end
            out[#out + 1] = def
        end
    end
    return out
end
-- 掉落物 / 界面上显示用哪个精灵。
function __MCF_SCOPE.Items.SpriteFor(item)
    if not __MCF_SCOPE.Items.IsAvailable(item) then return "MCF_GRID_TEX" end
    local def = __MCF_SCOPE.Items.items[item]
    if def ~= nil then
        if type(def.blockIcon) == "string" and def.blockIcon ~= "" then
            return def.blockIcon
        end
        if type(def.sprite) == "string" and def.sprite ~= ""
            and def.sprite ~= "MCF_GRID_TEX" then
            return def.sprite
        end
    end
    return "MCF_GRID_TEX"
end
function __MCF_SCOPE.Items.LabelFor(item)
-- 模式化名称优先（起床战争里的"击退棒"）：压过语言表与 config
    local modeName = __MCF_SCOPE.ModeNameOf(item)
    if type(modeName) == "table" and type(modeName.label) == "string"
        and modeName.label ~= "" then
        return modeName.label
    end
    local def = __MCF_SCOPE.Items.items[item]
    if def ~= nil and type(def.label) == "string" and def.label ~= "" then
-- 对应语言表有这条就用覆盖名（俄语 / 英文）
        local en = __MCF_SCOPE.LangDef(item)
        if type(en) == "table" and type(en.label) == "string" and en.label ~= "" then
            return en.label
        end
-- 语言表没有该物品时用定义自带的外语名（外部模组注册时写死）
        local mode = __MCF_SCOPE.ItemLang()
        if mode == "en" and type(def.labelEn) == "string" and def.labelEn ~= "" then
            return def.labelEn
        end
        if mode == "ru" and type(def.labelRu) == "string" and def.labelRu ~= "" then
            return def.labelRu
        end
        return def.label
    end
    return tostring(item)
end
-- 视图
function __MCF_SCOPE.ViewName(id)
    return "MCFI_ITEM_" .. tostring(id)
end
-- 当前视图维度。掉落物是"按维度隔离"的：每个维度有自己的方块表（Blocks.Dims）
-- 和地表高度，所以同一份共同账本里的每一条记录都必须写明它属于哪个维度，
-- 否则在下界会看得见、也捡得到主世界掉的东西（需求：掉落物增加不同维度的
-- 生成/渲染/拾取检查）。
-- 为什么直接读全局 Blocks：items 模块与 Blocks 同属 MCF_TARGET_CORE 进程
-- （见 sid.lua 的目标表），引擎里的 Lua 全局表本来就是共享的，不需要再跨脚本传参。
function __MCF_SCOPE.CurrentViewDim()
    if type(Blocks) ~= "table" then return 0 end
    local dim = tonumber(Blocks.viewDim)
    if dim == nil then return 0 end
    return math.floor(dim)
end
-- 一条掉落记录的维度。老存档 / 老版本广播里没有 dim 字段，这里按 0（主世界）
-- 兜底，避免升级当帧所有旧掉落物集体"消失"。
function __MCF_SCOPE.ItemDimOf(it)
    if type(it) ~= "table" then return 0 end
    local dim = tonumber(it.dim)
    if dim == nil then return 0 end
    return math.floor(dim)
end
function __MCF_SCOPE.DeleteView(id)
    local name = __MCF_SCOPE.Items.views[id] or __MCF_SCOPE.ViewName(id)
    __MCF_SCOPE.WithControlFrame(1, function()
        if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", name) end
    end)
    __MCF_SCOPE.Items.views[id] = nil
    if __MCF_SCOPE.Items.viewPositions then __MCF_SCOPE.Items.viewPositions[id] = nil end
    if __MCF_SCOPE.Items.viewSprites then __MCF_SCOPE.Items.viewSprites[id] = nil end
    local q = __MCF_SCOPE.Items.pendingDel
    if type(q) ~= "table" then q = {}; __MCF_SCOPE.Items.pendingDel = q end
    q[#q + 1] = name
    local stale = __MCF_SCOPE.Items.stale
    if type(stale) ~= "table" then stale = {}; __MCF_SCOPE.Items.stale = stale end
    stale[name] = 0
end
-- 每显示帧的控件创建预算：批量进出维度时避免一次塞给引擎过多请求。
local function TakeViewBudget()
    local items = __MCF_SCOPE.Items
    local frame = tonumber(items.frameNo) or 0
    if items.viewBudgetFrame ~= frame then
        items.viewBudgetFrame = frame
        items.viewBudgetUsed = 0
    end
    local cap = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.MaxViewCreatesPerFrame) or 8))
    if (items.viewBudgetUsed or 0) >= cap then return false end
    items.viewBudgetUsed = (items.viewBudgetUsed or 0) + 1
    return true
end
function __MCF_SCOPE.CreateView(it)
    if type(AddSpriteControl) ~= "function" then return end
-- 维度闸门：只在"这颗掉落物所属维度 == 本机当前视图维度"时才建控件。
-- 不加这一道，主世界掉的东西会在下界视口里按同一套世界坐标画出来，
-- 表现为"地图上飘着几颗捡不到的东西"。
    if __MCF_SCOPE.ItemDimOf(it) ~= __MCF_SCOPE.CurrentViewDim() then return end
    if not TakeViewBudget() then return end
    local name = __MCF_SCOPE.ViewName(it.id)
    __MCF_SCOPE.WithControlFrame(1, function()
        MCF_Invoke(DeleteControl, "", name)
        local size = tonumber(__MCF_SCOPE.Config.ItemSize) or 32
        local z = tonumber(__MCF_SCOPE.Config.ItemZ) or -165
        local want = __MCF_SCOPE.Items.SpriteFor(it.item)
        local used = want
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, want,
            (ANCHOR_CENTER_CENTER or 0), { x = size, y = size, z = 0 },
            { x = it.x, y = it.y, z = z }, true)
        if not ok or res == false then
            used = "MCF_GRID_TEX"
            ok, res = MCF_Invoke(AddSpriteControl, "", name, used,
                (ANCHOR_CENTER_CENTER or 0), { x = size, y = size, z = 0 },
                { x = it.x, y = it.y, z = z }, true)
        end
        if ok and res ~= false then
            __MCF_SCOPE.Items.views[it.id] = name
-- 记账：这张控件现在显示的是哪个贴图。物品表还没注册完时会是兜底的白方块，
-- PositionView 每帧按这个账本核对，一旦真正贴图有了就 SetSprite 换回来。
            local sprites = __MCF_SCOPE.Items.viewSprites
            if type(sprites) ~= "table" then sprites = {}; __MCF_SCOPE.Items.viewSprites = sprites end
            sprites[it.id] = used
            __MCF_SCOPE.Items.PositionView(it, true)
        else
-- 诊断用（不改任何逻辑）：引擎拒绝建控件时留一行痕迹，
-- 前 5 次全打，之后每 500 次打一行（旧注释写的 50，与代码不符）。
            __MCF_SCOPE.Items.viewFail = (__MCF_SCOPE.Items.viewFail or 0) + 1
            if __MCF_SCOPE.Items.viewFail <= 5 or __MCF_SCOPE.Items.viewFail % 500 == 0 then
                __MCF_SCOPE.ItemsLog("view create rejected id=" .. tostring(it.id)
                    .. " sprite=" .. tostring(__MCF_SCOPE.Items.SpriteFor(it.item))
                    .. " total=" .. tostring(__MCF_SCOPE.Items.viewFail))
            end
        end
    end)
end
function __MCF_SCOPE.Items.PositionView(it, force)
    local name = __MCF_SCOPE.Items.views[it.id]
-- 维度闸门（需求：掉落物增加不同维度的生成渲染拾取检查）：
-- 切维度之后本机还留着另一维度的控件，必须当场删掉；反向则按低频补建
-- （repairAt 那条路本来就负责"共同数据里有、本机没控件"的修复）。
-- 放在最前面，后面的贴图/坐标对账都只处理"本维度"的控件。
    if __MCF_SCOPE.ItemDimOf(it) ~= __MCF_SCOPE.CurrentViewDim() then
        if name ~= nil then __MCF_SCOPE.DeleteView(it.id) end
        return
    end
    if name == nil then
        if force then __MCF_SCOPE.CreateView(it) return end
-- 控件对账（需求 m00003）把这张贴图删掉之后，物品本身可能还在共同数据里
-- （掉帧 / data 短暂不同步）。以前这里只有当帧 force 才补建，于是会出现
-- "地上有这颗东西但看不见、也点不到"。这里低频补建一次即可。
        local repair = __MCF_SCOPE.Items.repairAt
        if type(repair) ~= "table" then repair = {}; __MCF_SCOPE.Items.repairAt = repair end
        local now = tonumber(__MCF_SCOPE.Items.frameNo) or 0
        local last = tonumber(repair[it.id]) or -1000
        if now - last >= 25 then
            repair[it.id] = now
            __MCF_SCOPE.CreateView(it)
        end
        return
    end
    if type(SetControlAbsolutePos) ~= "function" then return end
-- 贴图对账（现场问题 m00003「重进后掉落物变成白色」）：物品表 / 贴图注册比
-- 控件创建晚一步时，CreateView 只能退到兜底贴图 MCF_GRID_TEX（白色方块），
-- 之后控件一直存在、再没人去改它。这里每帧比一次账本，需要就 SetSprite。
    do
        local want = __MCF_SCOPE.Items.SpriteFor(it.item)
        local sprites = __MCF_SCOPE.Items.viewSprites
        if type(sprites) ~= "table" then
            sprites = {}
            __MCF_SCOPE.Items.viewSprites = sprites
        end
        if type(want) == "string" and want ~= "" and sprites[it.id] ~= want
            and type(SetSprite) == "function" then
            local okS, resS = MCF_Invoke(SetSprite, "", name, want)
            if okS and resS ~= false then sprites[it.id] = want end
        end
    end
    __MCF_SCOPE.Items.viewPositions = __MCF_SCOPE.Items.viewPositions or {}  -- 本机控件坐标缓存 不进入共同掉落数据
    local position = __MCF_SCOPE.Items.viewPositions[it.id]  -- 该控件最后显示的坐标
    if force ~= true and position and position.x == it.x and position.y == it.y then return end
    MCF_Invoke(SetControlAbsolutePos, "", name,
        { x = it.x, y = it.y, z = tonumber(__MCF_SCOPE.Config.ItemZ) or -165 })
    __MCF_SCOPE.Items.viewPositions[it.id] = { x = it.x, y = it.y }
end
-- 生成 / 删除
-- 生成一个掉落物。
-- pickupDelay：多少秒后才允许被捡（Q 键丢出的东西要飞一会儿，
-- 不然松手就被自己吸回去）；nil = 用 Config.PickupDelaySeconds
-- drag：这一颗自己的水平阻尼；nil = 用 Config.Drag
-- 接线到统一注册器 ----------------------------------------------------------
-- 外部模组这么写就完事：
-- mcf_register_item{
-- id = "mymod:flame_sword", label = "烈焰剑",
-- weapon = "sword", damage = 12, sprite = "mymod/ui/flame_sword.png",
-- effects = { ["item.attack"] = function(ctx) ctx.damage = ctx.damage + 3 end },
-- }
-- 注册器规范化后把表原样送进这里，字段名与物品系统一致，不需要再翻译一遍。
local function ItemSink(rec)
    if type(rec) ~= "table" then return false, "记录不是表" end
    local def = __MCF_SCOPE.Items.RegisterItem(rec)
    if def == false or def == nil then
        return false, "物品注册被拒绝: " .. tostring(rec.id)
    end
    rec.def = def -- 回填，别处要读等级/护甲减伤
    return true
end
__MCF_SCOPE.Items.RegistrySink = ItemSink
if type(MCFRegistry) == "table" and type(MCFRegistry.AddSink) == "function" then
    MCFRegistry.AddSink("item", ItemSink)
end
