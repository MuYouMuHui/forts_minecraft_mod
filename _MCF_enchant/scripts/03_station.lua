-- scripts/03_station.lua —— 附魔台 / 铁砧的共同状态机。
-- 所有状态写在**本脚本自己的 data** 里：data.mcfEnchant.table / .anvil；
-- 面板只读它，改动一律走"共同事件"（本机先按预测写一次，再由事件在各端
-- 同一物理帧幂等覆盖），与酿造台格子同步同一套口径。
local B = MCFE.Bridge
local St = {}
MCFE.Station = St
-- 事件名（根 script.lua 里的同名全局函数接收）
St.EV_TABLE_SET = "MCF_EnchantTableSet"
St.EV_TABLE_LAPIS = "MCF_EnchantTableLapis"
St.EV_TABLE_OPEN = "MCF_EnchantTableOpen"
St.EV_TABLE_APPLY = "MCF_EnchantTableApply"
St.EV_TABLE_CLOSE = "MCF_EnchantTableClose"
St.EV_ANVIL_SET = "MCF_EnchantAnvilSet"
St.EV_ANVIL_OPEN = "MCF_EnchantAnvilOpen"
St.EV_ANVIL_TAKE = "MCF_EnchantAnvilTake"
St.EV_ANVIL_CLOSE = "MCF_EnchantAnvilClose"
-- 破坏归还走 CallScript 直调（破坏发生在共同事件内部，事件通道会被丢弃），
-- 这里只留常量给校验脚本对照，不作为事件名使用。
St.EV_BROKEN = "mcf_enchant_block_broken"
St.EV_TRIDENT_RETURN = "MCF_EnchantTridentReturn"
-- 同步结构是否已初始化：只有 update 首帧允许建立（其余时机只读）
local SyncReady = false
local MAX_OFFERS = 3
-- 记录上限：设备被大量摆放时不能无限增长
local MAX_RECORDS = 256
local Cfg = nil
local function Config()
    if Cfg ~= nil then return Cfg end
    Cfg = MCFE.Register.Config()
    return Cfg
end
-- 设备格键：col:row（字符串键，避免存档反序列化把数字键变成浮点）。
-- 网格坐标含负数与 0，只有解析失败才算非法。
local function KeyOf(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return nil end
    c, r = math.floor(c), math.floor(r)
    return tostring(c) .. ":" .. tostring(r), c, r
end
-- 记录根：只在 update 首帧创建；之后一律按需读
local function Root(create)
    if type(data) ~= "table" then return nil end
    local root = data.mcfEnchant
    if type(root) ~= "table" then
        if create ~= true or SyncReady ~= true then return nil end
        root = { table = {}, anvil = {}, seq = 0 }
        data.mcfEnchant = root
    end
    if type(root.table) ~= "table" then root.table = {} end
    if type(root.anvil) ~= "table" then root.anvil = {} end
    if type(root.seq) ~= "number" then root.seq = 0 end
    return root
end
-- 记录计数（超上限时拒绝新建）
local function CountOf(root, field)
    local n = 0
    for _ in pairs(root[field]) do n = n + 1 end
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
-- 词条包：数字等级表 <-> 载荷串
local function PackEnch(ench)
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Pack) ~= "function" then return "" end
    return MCF_ENCH.Pack(ench) or ""
end
local function UnpackEnch(text)
    if type(MCF_ENCH) ~= "table" then return nil end
    -- 同一份数据有两副面孔：事务 / 事件里是包串，本机背包读取是数字等级表
    if type(text) == "table" then
        if next(text) == nil then return nil end
        return MCF_ENCH.Clone(text)
    end
    if type(MCF_ENCH.Unpack) ~= "function" then return nil end
    if type(text) ~= "string" or text == "" then return nil end
    return MCF_ENCH.Unpack(text)
end
St.UnpackEnch = UnpackEnch
-- 条目序列化：item|count|dur|ench（空格返回空串）
local function PackStack(stack)
    if type(stack) ~= "table" or type(stack.item) ~= "string" or stack.item == "" then
        return ""
    end
    return table.concat({ stack.item, tostring(math.floor(tonumber(stack.count) or 1)),
        tostring(math.floor(tonumber(stack.dur) or 0)), PackEnch(stack.ench) }, "|")
end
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
St.UnpackStack = UnpackStack
-- 该物品能接受哪些词条（已排除同组互斥与已有词条）
local function Candidates(item, ench)
    local out = {}
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Defs) ~= "table" then return out end
    local id
    for id in MCF_SortedPairs(MCF_ENCH.Defs) do
        if type(ench) ~= "table" or ench[id] == nil then
            local probe = {}
            probe[id] = 1
            if MCF_ENCH.Validate(item, probe) == true then out[#out + 1] = id end
        end
    end
    return out
end
-- 书架计数：切比雪夫半径内的 bookshelf 数（不含台子自身格），上限按配置
local function CountShelves(col, row)
    local cfg = Config()
    local t = (type(cfg) == "table" and type(cfg.Table) == "table") and cfg.Table or {}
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
St.CountShelves = CountShelves
-- 三档可选词条：全部由 (物品, 已有词条, 书架数, serial) 确定性推出。
-- 每档给 1 条候选（原版 GUI 就是三档各一条成品），选中的是"这一档能给的词条"。
local function BuildOffers(rec)
    local out = {}
    local cfg = Config()
    local t = (type(cfg) == "table" and type(cfg.Table) == "table") and cfg.Table or {}
    local options = type(t.Options) == "table" and t.Options or {}
    local stack = rec.item
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return out end
    local list = Candidates(stack.item, stack.ench)
    if #list == 0 then return out end
    local shelves = math.floor(tonumber(rec.shelves) or 0)
    local serial = math.floor(tonumber(rec.serial) or 0)
    local taken = {}
    local i
    for i = 1, MAX_OFFERS do
        local opt = options[i]
        if type(opt) == "table" then
            local base = Hash(stack.item .. "|" .. tostring(shelves) .. "|" .. i, serial)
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
-- 书架加成：档位权重 × 书架数 / 上限，最高到该词条上限（原版"书架越多出得越好"）
                local level = 1 + math.floor(shelves * scale * maxLevel / 15)
                if level > maxLevel then level = maxLevel end
                if level < 1 then level = 1 end
                out[#out + 1] = {
                    id = id, level = level,
                    levels = math.floor(tonumber(opt.levels) or 1),
                    lapis = math.floor(tonumber(opt.lapis) or 1),
                }
            end
        end
    end
    return out
end
St.BuildOffers = BuildOffers
-- 台面记录：取（create 时新建）
function St.TableState(col, row, create)
    local key, c, r = KeyOf(col, row)
    if key == nil then return nil end
    local root = Root(create)
    if root == nil then return nil end
    local rec = root.table[key]
    if type(rec) == "table" then return rec end
    if create ~= true then return nil end
    if CountOf(root, "table") >= MAX_RECORDS then return nil end
    rec = { col = c, row = r, serial = 0, lapis = 0, shelves = CountShelves(c, r) }
    root.table[key] = rec
    return rec
end
function St.AnvilState(col, row, create)
    local key, c, r = KeyOf(col, row)
    if key == nil then return nil end
    local root = Root(create)
    if root == nil then return nil end
    local rec = root.anvil[key]
    if type(rec) == "table" then return rec end
    if create ~= true then return nil end
    if CountOf(root, "anvil") >= MAX_RECORDS then return nil end
    rec = { col = c, row = r }
    root.anvil[key] = rec
    return rec
end
-- 统一的自增号：共同事件内推进，各端结果一致
local function NextSeq()
    local root = Root(true)
    if root == nil then return 0 end
    root.seq = math.floor(tonumber(root.seq) or 0) + 1
    return root.seq
end
-- 本机客户端号（事件回环过滤用；拿不到返回 -1）
local function LocalClient()
    if type(GetLocalClientIndex) ~= "function" then return -1 end
    local ok, v = MCF_Invoke(GetLocalClientIndex)
    if not ok or tonumber(v) == nil then return -1 end
    return math.floor(tonumber(v))
end
-- 事件发送：入本脚本发件箱，由物理帧统一发出
local function Emit(name, payload)
    return B.QueueEvent(name, payload)
end
-- 台面格子写入：只发共同事件，由各端（含本机）在同一物理帧幂等落笔。
-- 本机不预写 data —— 按键回调里改共享状态就是不同步的源头。
function St.SetTableStack(col, row, stack)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    local payload = table.concat({ tostring(c), tostring(r), PackStack(stack) }, "|")
    return Emit(St.EV_TABLE_SET, payload)
end
-- 青金石格写入（数量绝对值）
function St.SetLapis(col, row, count)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    local payload = table.concat({ tostring(c), tostring(r),
        tostring(math.max(0, math.floor(tonumber(count) or 0))) }, "|")
    return Emit(St.EV_TABLE_LAPIS, payload)
end
-- 铁砧格子写入（side = "left" / "right"）
function St.SetAnvilStack(col, row, side, stack)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    local payload = table.concat({ tostring(c), tostring(r), tostring(side),
        PackStack(stack) }, "|")
    return Emit(St.EV_ANVIL_SET, payload)
end
-- 请求：开台面 / 确认附魔 / 取铁砧结果（都是共同事件，参数里带 pid）
function St.RequestOpen(kind, col, row, pid)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    if kind == "anvil" then
        return Emit(St.EV_ANVIL_OPEN, string.format("%d|%d|%d", c, r, math.floor(tonumber(pid) or 0)))
    end
    return Emit(St.EV_TABLE_OPEN, string.format("%d|%d|%d", c, r, math.floor(tonumber(pid) or 0)))
end
function St.RequestApply(col, row, pid, option)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    return Emit(St.EV_TABLE_APPLY, string.format("%d|%d|%d|%d", c, r,
        math.floor(tonumber(pid) or 0), math.floor(tonumber(option) or 0)))
end
function St.RequestTake(col, row, pid)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    return Emit(St.EV_ANVIL_TAKE, string.format("%d|%d|%d", c, r, math.floor(tonumber(pid) or 0)))
end
function St.RequestClear(kind, col, row)
    local key, c, r = KeyOf(col, row)
    if key == nil then return false end
    local payload = string.format("%d|%d", c, r)
    if kind == "anvil" then return Emit(St.EV_ANVIL_CLOSE, payload) end
    return Emit(St.EV_TABLE_CLOSE, payload)
end
-- 打开附魔台：建记录 / 记主人 / 算一次书架与档位（共同事件）
function St.OpenTable(col, row, pid)
    local rec = St.TableState(col, row, true)
    if rec == nil then return false end
    rec.owner = math.floor(tonumber(pid) or 0)
    rec.shelves = CountShelves(rec.col, rec.row)
    if type(rec.item) == "table" then rec.offers = BuildOffers(rec) end
    return true
end
function St.OpenAnvil(col, row, pid)
    local rec = St.AnvilState(col, row, true)
    if rec == nil then return false end
    rec.owner = math.floor(tonumber(pid) or 0)
    return true
end
-- 结果合并：同 id 取高者（封上限）；互斥组冲突时按等级取高、平级按 id 定序
-- （定序规则必须确定，否则两端合并出的词条可能不同）。
local function MergeEnch(base, add, item)
    local merged = {}
    local id, level
    for id, level in pairs(base or {}) do merged[id] = level end
    for id, level in pairs(add or {}) do
        local cur = merged[id]
        if cur == nil or level > cur then merged[id] = level end
    end
    local defs = (type(MCF_ENCH) == "table" and type(MCF_ENCH.Defs) == "table")
        and MCF_ENCH.Defs or {}
-- 互斥组只保留最强的一条；同级时按词条 id 升序留第一个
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
-- 词条数上限（注册表约定 8 条）：超出按等级降序截断，保证两端截断结果一致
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
-- 铁砧结果：{ item=, count=, dur=, ench=, levels= } 或 nil
function St.AnvilResult(rec)
    if type(rec) ~= "table" then return nil end
    local left, right = rec.left, rec.right
    if type(left) ~= "table" or type(left.item) ~= "string" then return nil end
    local cfg = Config()
    local a = (type(cfg) == "table" and type(cfg.Anvil) == "table") and cfg.Anvil or {}
    local lvPerEnch = math.floor(tonumber(a.LevelsPerEnchantLevel) or 1)
    local lvPerBook = math.floor(tonumber(a.LevelsPerBook) or 1)
    local lvPerRepair = math.floor(tonumber(a.LevelsPerRepair) or 2)
    local maxLevels = math.floor(tonumber(a.MaxLevels) or 39)
    if type(right) ~= "table" or type(right.item) ~= "string" then
-- 只有左格：原版允许"仅改名 / 仅修复"以外的操作不成立，这里什么都不产出
        return nil
    end
    local result = { item = left.item, count = left.count or 1, dur = left.dur }
    local levels = 0
    local bookId, bookLv = string.match(right.item, "^ench_book_(.+)_(%d+)$")
    if bookId == nil then
        bookId = string.match(right.item, "^ench_book_(.+)$")
        bookLv = nil
    end
    if bookId ~= nil then
-- 右格是附魔书：把词条并到左格（等级 +1，异 id 走 Validate 合并）
-- ★ 等级版附魔书（ench_book_<id>_<n>）自带等级，优先用它；
--   满级版（ench_book_<id>）没有等级段，按实例词条 / 1 级兜底。
        local bookEnch = right.ench
        local bookLevel = 1
        if bookLv ~= nil then
            bookLevel = math.floor(tonumber(bookLv) or 1)
        end
        if type(bookEnch) == "table" and tonumber(bookEnch[bookId]) ~= nil then
            bookLevel = math.max(bookLevel, math.floor(tonumber(bookEnch[bookId])))
        end
        local apply = {}
        local cur = (type(left.ench) == "table" and tonumber(left.ench[bookId])) or 0
        local target = math.min(MCF_ENCH.MaxLevel(bookId) or 1, math.max(cur, bookLevel) + 1)
        apply[bookId] = target
        result.ench = MergeEnch(left.ench, apply, left.item)
        levels = lvPerBook + target * lvPerEnch
    elseif right.item == left.item then
-- 同物品：词条并集 + 耐久相加（超出上限按上限），再给一次修复加成
        result.ench = MergeEnch(left.ench, right.ench, left.item)
        local maxDur = 0
        local def = B.ItemDef(left.item)
        if type(def) == "table" then maxDur = math.floor(tonumber(def.durability) or 0) end
        if maxDur > 0 then
            local dl = math.floor(tonumber(left.dur) or maxDur)
            local dr = math.floor(tonumber(right.dur) or maxDur)
            local per = tonumber(a.RepairPerMaterial) or 0.25
            local dur = math.min(maxDur, dl + math.floor(maxDur * per) + math.floor(dr * 0.12))
            result.dur = dur
        end
        levels = lvPerRepair
        local id
        for id in pairs(result.ench or {}) do levels = levels + lvPerEnch end
    else
        return nil
    end
    if levels > maxLevels then levels = maxLevels end
    if levels < 1 then levels = 1 end
    result.levels = levels
    return result
end
-- 该 pid 的背包写入是否由本机负责：pid 编码了客户端号（客户端号*10000+人物号），
-- 每个端算出的结论一致，整套背包写入只会落在一个端上 —— 物品不会被重复发放。
local function OwnsPid(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return false end
    return math.floor(n / 10000) == LocalClient()
end
-- 取出铁砧结果：共同事件内所有端都会跑到，各自职责分开 ——
-- 经验扣减是共享数据（每端各扣一次，token 保证各端只扣一次，结果全端一致）；
-- 背包写入只由 pid 的归属端做（多端各写一遍会按不同空槽重复发放）。
function St.TakeAnvil(col, row, pid)
    local rec = St.AnvilState(col, row, false)
    if rec == nil then return false end
    local result = St.AnvilResult(rec)
    if result == nil then return false end
    local token = string.format("avl_%d_%d", math.floor(tonumber(pid) or 0), NextSeq())
    if B.XpSpend(pid, result.levels, token) ~= true then return false end
    if OwnsPid(pid) then
        if B.GiveEnchanted(pid, result.item, result.count, result.dur, result.ench) ~= true then
            return false
        end
    end
    rec.left, rec.right = nil, nil
    return true
end
-- 台面附魔：扣级 + 扣青金石 → 词条写进台面物品 → 重算档位（共同事件）
function St.ApplyTable(col, row, pid, option)
    local rec = St.TableState(col, row, false)
    if rec == nil then return false end
    if type(rec.item) ~= "table" then return false end
    local offers = rec.offers
    if type(offers) ~= "table" then return false end
    local pick = offers[math.floor(tonumber(option) or 0)]
    if type(pick) ~= "table" then return false end
    if math.floor(tonumber(rec.lapis) or 0) < math.floor(tonumber(pick.lapis) or 0) then
        return false
    end
    local token = string.format("enc_%d_%d", math.floor(tonumber(pid) or 0), NextSeq())
    if B.XpSpend(pid, pick.levels, token) ~= true then return false end
    local ench = {}
    local id, level
    for id, level in pairs(rec.item.ench or {}) do ench[id] = level end
    local cur = tonumber(ench[pick.id]) or 0
    local target = math.min(MCF_ENCH.MaxLevel(pick.id) or 1, math.max(cur, pick.level))
    if target <= cur then target = math.min(MCF_ENCH.MaxLevel(pick.id) or 1, cur + 1) end
    ench[pick.id] = target
    if MCF_ENCH.Validate(rec.item.item, ench) ~= true then return false end
    rec.item.ench = ench
    rec.lapis = math.max(0, math.floor(tonumber(rec.lapis) or 0) - math.floor(pick.lapis or 0))
    rec.serial = math.floor(tonumber(rec.serial) or 0) + 1
    rec.shelves = CountShelves(rec.col, rec.row)
    rec.offers = BuildOffers(rec)
    return true
end
-- 关闭 / 破坏归还：把格内物品交回主人背包，然后清记录。
-- 清记录是所有端都要做的（共享数据），发放只在主人所属端做一次。
-- 发放失败就原地散落：清记录必须无条件执行，否则各端的记录会分叉。
local function ReturnStack(rec, stack, tag)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return end
    local pid = math.floor(tonumber(rec.owner) or 0)
    if pid <= 0 then return end
    if B.GiveEnchanted(pid, stack.item, stack.count or 1, stack.dur, stack.ench) == true then
        return
    end
    local wx, wy = B.WorldFromCell(rec.col, rec.row)
    if wx == nil then return end
    B.SpawnShared(stack.item, stack.count or 1, wx, wy,
        string.format("enchret_%d_%d_%s", rec.col, rec.row, tag),
        0, 0, 0.2, 0.94, B.Dim(), stack.dur, stack.ench)
end
local function ReturnAndClear(rec, kind)
    if type(rec) ~= "table" then return false end
    local pid = math.floor(tonumber(rec.owner) or 0)
    if pid > 0 and OwnsPid(pid) then
        if kind == "anvil" then
            ReturnStack(rec, rec.left, "L")
            ReturnStack(rec, rec.right, "R")
        else
            ReturnStack(rec, rec.item, "I")
            local lapis = math.floor(tonumber(rec.lapis) or 0)
            if lapis > 0 then
                ReturnStack(rec, { item = "lapis_lazuli", count = lapis }, "P")
            end
        end
    end
    local root = Root(false)
    if root ~= nil then
        local key = KeyOf(rec.col, rec.row)
        if key ~= nil then root[kind == "anvil" and "anvil" or "table"][key] = nil end
    end
    return true
end
St.ReturnAndClear = ReturnAndClear
-- 方块被挖掉：把格内物品记成"待散落"，由本脚本的物理帧统一生成掉落物。
-- ★ 为什么不在回调里直接生成：这个入口是 _MCF 在共同事件里经 CallScript 调进来的
--   （已在嵌套调用中），再往下调物品系统的生成会被引擎丢掉。记成待处理项后，
--   下一次 Update 是干净的上下文，生成才可靠。
-- ★ 掉落 key 由 dropSeed（引擎给的确定性种子）派生，各端算出同一个 key，
--   同 key 生成在物品系统里天然幂等 —— 各端都跑一遍也不会多出一颗。
local function QueueDrop(rec, stack, tag)
    if type(stack) ~= "table" or type(stack.item) ~= "string" then return end
    local root = Root(true)
    if root == nil then return end
    local list = root.pending
    if type(list) ~= "table" then
        list = {}
        root.pending = list
    end
    if #list >= 64 then return end
    list[#list + 1] = {
        item = stack.item,
        count = math.max(1, math.floor(tonumber(stack.count) or 1)),
        dur = tonumber(stack.dur),
        ench = (type(stack.ench) == "table") and PackEnch(stack.ench) or nil,
        col = rec.col, row = rec.row, tag = tostring(tag),
    }
end
function St.BlockBroken(name, col, row, dropSeed)
    local kind = (name == "anvil") and "anvil" or "table"
    local rec = (kind == "anvil") and St.AnvilState(col, row, false) or St.TableState(col, row, false)
    if rec == nil then return false end
    local seed = tostring(dropSeed or "")
    if kind == "anvil" then
        QueueDrop(rec, rec.left, seed .. "_L")
        QueueDrop(rec, rec.right, seed .. "_R")
    else
        QueueDrop(rec, rec.item, seed .. "_I")
        local lapis = math.floor(tonumber(rec.lapis) or 0)
        if lapis > 0 then
            QueueDrop(rec, { item = "lapis_lazuli", count = lapis }, seed .. "_P")
        end
    end
    local root = Root(false)
    if root ~= nil then
        local key = KeyOf(col, row)
        if key ~= nil then root[kind == "anvil" and "anvil" or "table"][key] = nil end
    end
    return true
end
-- 物理帧：把待散落的物品真正生成出来。
-- 各端都跑同一份待处理列表（记录本身写在共同 data 里），生成 key 一致 → 幂等。
function St.FlushPending()
    local root = Root(false)
    if root == nil then return 0 end
    local list = root.pending
    if type(list) ~= "table" or #list == 0 then return 0 end
    local dim = B.Dim()
    local sent = 0
    local i
    for i = 1, #list do
        local entry = list[i]
        local wx, wy = B.WorldFromCell(entry.col, entry.row)
        if wx ~= nil then
            local ench = UnpackEnch(entry.ench)
            B.SpawnShared(entry.item, entry.count, wx, wy,
                "enchbrk_" .. tostring(entry.tag), 0, 0, 0.2, 0.94, dim,
                entry.dur, ench)
            sent = sent + 1
        end
    end
    root.pending = {}
    return sent
end
-- 生命周期：update 首帧建立同步结构（唯一合法时机）
function St.OnFirstUpdate()
    if SyncReady == true then return end
    SyncReady = true
    Root(true)
end
function St.Ready()
    return SyncReady == true
end
function St.ResetLocal()
    SyncReady = false
end
