-- scripts/mobs/villager.lua —— 自然村民：实体注册 / 结构生成 / 固定交易表 / 跨端交易结算
-- 共享状态只写 data（data.mcfMobs 里的 rec.trades + data.mcfVillagerOpen），
-- 面板与命中测试都在本机做，成交由跨端事件在共同物理帧统一结算。
MCFVillagers = MCFVillagers or {}
local V = MCFVillagers
V.pending = {}   -- 结构回调早于网格就绪时的本机待生成队列
V.logTicks = {}  -- 高频日志限流表
-- 配置：config/villagers.lua（缺失时用最小兜底）
local function Cfg()
    if type(MCFVillagerConfig) ~= "table" then return {} end
    return MCFVillagerConfig
end
local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end
local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = tonumber(Grid.Grid.cellSize)
        if n ~= nil and n > 0 then return n end
    end
    return 128
end
-- 天空方向：+1 / -1；世界纵轴由共同地形决定
local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil and tonumber(sign) ~= 0 then return tonumber(sign) end
    end
    return -1
end
-- 只写 log.txt 的 ASCII 日志（Log 内不允许中文）
local function LogLine(text)
    local msg = "[MCF.Villager] " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, msg)
    end
end
-- 同一 key 首次 + 每 25 次留一行，避免购买连点刷屏
local function LogLimited(key, text)
    local k = tostring(key or "")
    local n = (V.logTicks[k] or 0) + 1
    V.logTicks[k] = n
    if n == 1 or (n % 25) == 0 then
        LogLine(text .. ((n > 1) and (" x" .. tostring(n)) or ""))
    end
end
-- 购买明细日志：开关打开时每笔成交写一行，**只落盘不刷控制台**。
-- 控制台刷屏时玩家看不清战况，而排查交易问题恰恰需要逐笔记录。
-- 落盘去处：优先写独立的 villager_buy.log；引擎沙箱没有 io 时退回 log.txt
--（两处内容一致，只是分开还是混在一起）。
local function BuyFilePath()
    local custom = Cfg().PurchaseLogFile
    if type(custom) == "string" and custom ~= "" then return custom end
    if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then
        local ok, p = pcall(MCF_SID.Join, "villager_buy.log")
        if ok and type(p) == "string" and p ~= "" then return p end
    end
    return nil
end
local function PurchaseLog(text)
    if Cfg().PurchaseDebugLog ~= true then return false end
    local msg = "[MCF.Villager.Buy] " .. tostring(text)
    local wrote = false
    -- 独立文件：每笔开关一次，句柄不留到下一帧（避免跨帧持有文件句柄）
    if type(io) == "table" and type(io.open) == "function" then
        local p = BuyFilePath()
        if p ~= nil then
            local ok, file = pcall(io.open, p, "a")
            if ok and file ~= nil then
                local okW = pcall(function()
                    file:write(msg .. "\n")
                    file:close()
                end)
                wrote = okW == true
            end
        end
    end
    if wrote then return true end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
        return true
    end
    if type(Log) == "function" then
        MCF_Invoke(Log, msg)
        return true
    end
    return false
end
-- 注册村民实体：分段皮肤按 (衣服样式, 职业) 现拼，见 scripts/mobs/villager_skin.lua
if type(MCFMob) == "table" and type(MCFMob.Register) == "function" then
    MCFMob.Register("villager", {
        name = "Villager",
        skin = "villager",
        style = "plains",
        hp = 20,
        team = nil,
        hostile = false,
        behavior = "villager",
        tradeable = true,
        speed = 0.8,
        aggroRange = 4,
        -- 活动范围：出生点左右各 20 格，能在村庄附近自由走动又不会走丢
        roamRange = 20,
        -- 下坡上限 5 格：4 格以内的落差照常走下（跳台阶 / 沟坎），
        -- 前方是 5 格以上的深洞就换向，避免摔进矿洞或掉出岛面
        stepDownCells = 5,
        -- villager_idle：待机时手臂仍朝面朝方向（通用 idle 是垂直下垂，
        -- 站定时看不出村民朝哪边）
        anims = { idle = "villager_idle", walk = "villager_walk", die = "die" },
    })
end
-- 玩家记录：共享 data.mcfPlayers.byId（键可能是数字或字符串）
local function PlayerRecord(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    return byId[pid] or byId[tostring(pid)] or byId[tonumber(pid)]
end
-- 本机玩家 id（与床 / 商店同一口径）
function V.LocalPid()
    if type(MCFActors) ~= "table" or type(MCFActors.State) ~= "table" then return nil end
    local state = MCFActors.State
    local pid = tonumber(state.localPlayerId)
    if pid ~= nil then return math.floor(pid) end
    if type(state.controlled) == "table" then
        pid = tonumber(state.controlled.playerId)
        if pid ~= nil then return math.floor(pid) end
    end
    return nil
end
-- 村民音效：在共同帧调用，各端按同一份玩家坐标播放（广播）
local function PlaySound(kind, pid)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    local fn = Grid.Sound.VillagerAtPid
    if type(fn) ~= "function" then return false end
    local ok, played = MCF_Invoke(fn, kind, pid)
    return ok and played == true
end
-- 交易打开表：data.mcfVillagerOpen[pid] = mobId（共同 data）
local function OpenMap(create)
    if type(data) ~= "table" then return nil end
    local map = data.mcfVillagerOpen
    if type(map) ~= "table" then
        if create ~= true then return nil end
        map = {}
        data.mcfVillagerOpen = map
    end
    return map
end
function V.OpenMobId(pid)
    local map = OpenMap(false)
    if map == nil or pid == nil then return nil end
    return map[tonumber(pid) or pid] or map[tostring(pid)]
end
-- 职业：按固定顺序取；seed 是结构生成时算好的确定性整数
local function Professions()
    local list = Cfg().Professions
    if type(list) ~= "table" then return {} end
    return list
end
-- 职业：按共享随机池抽一个；池不可用时退回按 seed 取模（各端仍一致，不会分叉）
local function ProfessionByIndex(index)
    local list = Professions()
    if #list == 0 then return nil end
    local pick = 0
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        local okCall, got = pcall(MCFRandPool.TakeInt, 1, #list)
        if okCall then pick = math.floor(Num(got, 1)) end
    end
    if pick < 1 or pick > #list then pick = (math.floor(Num(index, 0)) % #list) + 1 end
    return list[pick]
end
function V.ProfessionById(id)
    local list = Professions()
    for i = 1, #list do
        if list[i].id == id then return list[i] end
    end
    return nil
end
-- 固定交易表：生成时复制一份，之后只改 stock / refillFrame，不重新随机
-- 物品是否真的注册过：交易池里写了没注册的名字（拼错 / 该物品已被移除）
-- 会渲染成空格子，所以入池前必须先过这一关。
-- 只查字典，不用 mcf_items_max_stack / mcf_items_define —— 它们对未知物品会
-- 自动补一条默认定义，拿它们判存在等于永远为真。
local function ItemExists(item)
    if type(item) ~= "string" or item == "" then return false end
    if type(MCFItems) == "table" then
        local items = MCFItems.items
        if type(items) == "table" and items[item] ~= nil then return true end
        local cfg = MCFItems.Config
        local list = (type(cfg) == "table") and cfg.Items or nil
        if type(list) == "table" and list[item] ~= nil then return true end
    end
    if type(Blocks) == "table" then
        local blocks = Blocks.byName
        if type(blocks) == "table" and blocks[item] ~= nil then return true end
    end
    return false
end
-- 固定交易表：条目名未注册（拼错 / 物品没装）时整条丢弃，
-- 否则面板会画出一格空图标（买不走、看不着）。
-- 和随机表的 CleanNames / CleanSells 用同一个 ItemExists 判据。
local function BuildTrades(prof)
    local out = {}
    local trades = (type(prof) == "table") and prof.trades or nil
    if type(trades) ~= "table" then return out end
    for i = 1, #trades do
        local t = trades[i]
        if type(t) == "table" and type(t.cost) == "table" and type(t.give) == "table" then
            local costItem = tostring(t.cost.item or "")
            local giveItem = tostring(t.give.item or "")
            if ItemExists(costItem) and ItemExists(giveItem) then
                local stock = math.max(1, math.floor(Num(t.stock, 1)))
                out[#out + 1] = {
                    cost = { item = costItem, count = math.max(1, math.floor(Num(t.cost.count, 1))) },
                    give = { item = giveItem, count = math.max(1, math.floor(Num(t.give.count, 1))) },
                    stock = stock,
                    maxStock = stock,
                }
            end
        end
    end
    return out
end
-- 确定性线性同余：state * 16807 不超过 2^46，double 的整数精度（2^53）装得下，
-- 所以不同平台、不同存档重放抽出的序列逐位相同。
local function NextRand(state)
    local n = math.floor(Num(state, 1)) % 2147483647
    if n <= 0 then n = 1 end
    return (n * 16807) % 2147483647
end
-- 确定性洗牌：整副牌堆由 seed 决定。用洗牌而不是取模轮转，
-- 是因为轮转在池子小于条数时会让第二页原样重复第一页。
local function ShuffleDeck(list, seed)
    local out = {}
    local n = type(list) == "table" and #list or 0
    for i = 1, n do out[i] = list[i] end
    local st = math.floor(Num(seed, 1)) % 2147483647
    if st <= 0 then st = 1 end
    for i = n, 2, -1 do
        st = NextRand(st)
        local j = (st % i) + 1
        out[i], out[j] = out[j], out[i]
    end
    return out
end
-- 池子清洗：只留形状正确的条目。
-- 配置里漏写 item、或把裸字符串塞进 sells，都会在这里被丢掉 ——
-- 不丢的话 tostring(entry.item) 会得到字符串 "nil"，
-- 其结果就是面板上真出现一行叫 "nil" 的物品，且点下去永远买不到。
local function CleanNames(list)
    local out = {}
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local e = list[i]
        if type(e) == "string" then
            if e ~= "" and ItemExists(e) then out[#out + 1] = e end
        elseif type(e) == "table" then
            local name = e.item
            if type(name) == "string" and name ~= "" and ItemExists(name) then
                out[#out + 1] = name
            end
        end
    end
    return out
end
local function CleanSells(list)
    local out = {}
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        local e = list[i]
        local name, count
        if type(e) == "string" then
            name, count = e, 1
        elseif type(e) == "table" then
            name, count = e.item, e.count
        end
        if type(name) == "string" and name ~= "" and ItemExists(name) then
            out[#out + 1] = { item = name, count = math.max(1, math.floor(Num(count, 1))) }
        end
    end
    return out
end
local function RangeRoll(range, fallbackMin, fallbackMax, roll)
    local lo = math.max(1, math.floor(Num(type(range) == "table" and range.min, fallbackMin)))
    local hi = math.max(lo, math.floor(Num(type(range) == "table" and range.max, fallbackMax)))
    return lo + math.floor(Num(roll, 0)) % (hi - lo + 1)
end
-- 某件成品的收购价区间：先查价格分档，查不到退回 BuyCostRange
local function PriceRangeFor(item)
    local tiers = Cfg().SellPrice
    if type(tiers) == "table" then
        for i = 1, #tiers do
            local tier = tiers[i]
            if type(tier) == "table" and type(tier.items) == "table" then
                for k = 1, #tier.items do
                    if tostring(tier.items[k]) == item then return tier end
                end
            end
        end
    end
    return Cfg().BuyCostRange or {}
end
-- 随机交易表：卖 / 卖 / 收 三连循环 —— 每三条里两条卖货、一条收购。
-- 卖货按洗好的牌堆**一张一张发**，池子发完才回到开头，同页不会撞同一件货。
-- 前两条固定是稀有品（不死图腾 / 金苹果 / 末影珍珠 / 钻石…），第一页就能看见，
-- 这也是"第二页不要和第一页一样"的直接解法：稀有品只发一次，普通货紧接其后。
local function RandomTrades(prof, seed, count)
    local cfg = Cfg().RandomTrades
    local out = {}
    if type(prof) ~= "table" then return out end
    local pays = CleanNames(prof.pays)
    local sells = CleanSells(prof.sells)
    if #pays == 0 or #sells == 0 then return out end
    local want = math.max(1, math.floor(Num(count, 1)))
    local base = math.floor(Num(seed, 0))
    local sellDeck = ShuffleDeck(sells, base * 3 + 1)
    local payDeck = ShuffleDeck(pays, base * 5 + 7)
    local rareDeck = ShuffleDeck(CleanSells(Cfg().RareSells), base * 11 + 13)
    local rareMin = math.max(0, math.floor(Num(cfg.rareMin, 1)))
    local rareMax = math.max(rareMin, math.floor(Num(cfg.rareMax, 2)))
    local rareLeft = math.min(#rareDeck,
        rareMin + math.floor(Num(base, 0)) % (rareMax - rareMin + 1))
    local stockRange = { min = Num(cfg.minStock, 2), max = Num(cfg.maxStock, 12) }
    local sellIdx, payIdx, rareIdx = 0, 0, 0
    for i = 1, want do
        local trade
        if (i % 3) == 0 then
            -- 收购：材料换绿宝石
            payIdx = payIdx + 1
            trade = {
                cost = { item = tostring(payDeck[(payIdx - 1) % #payDeck + 1]),
                    count = RangeRoll(Cfg().SellCostRange, 4, 16, base + i * 31) },
                give = { item = "emerald", count = 1 },
            }
            trade.stock = RangeRoll(stockRange, 2, 12, base + i * 13)
        else
            -- 售卖：绿宝石买成品，稀有品优先占前几个售卖位。
            -- 牌堆可能被配置过滤成空（条目名拼错 / 池子被清空），
            -- 那时 entry 为 nil —— 直接跳过这一条，不要让整张交易表崩掉
            local entry, isRare
            if rareLeft > 0 then
                rareIdx = rareIdx + 1
                rareLeft = rareLeft - 1
                entry, isRare = rareDeck[rareIdx], true
            end
            if entry == nil then
                sellIdx = sellIdx + 1
                entry = sellDeck[(sellIdx - 1) % #sellDeck + 1]
            end
            if type(entry) == "table" then
                local name = tostring(entry.item)
                trade = {
                    cost = { item = "emerald",
                        count = RangeRoll(PriceRangeFor(name), 1, 5, base + i * 17) },
                    give = { item = name,
                        count = math.max(1, math.floor(Num(entry.count, 1))) },
                }
                trade.stock = isRare and RangeRoll(Cfg().RareStockRange, 1, 2, base + i * 13)
                    or RangeRoll(stockRange, 2, 12, base + i * 13)
            end
        end
        if trade ~= nil then
            trade.maxStock = trade.stock
            out[#out + 1] = trade
        end
    end
    return out
end
-- 交易条数：在 [min, max] 内按 seed 确定性取，并对齐到每页卡片数
-- （7 条会排成"6 + 1"两页，末页只一条很难看；对齐后只剩整页）
local function RandomTradeCount(seed)
    local cfg = Cfg().RandomTrades
    if type(cfg) ~= "table" then return 6 end
    local lo = math.max(1, math.floor(Num(cfg.min, 6)))
    local hi = math.max(lo, math.floor(Num(cfg.max, 15)))
    local panel = Cfg().Panel
    local page = math.max(1, math.floor(Num(type(panel) == "table" and panel.pageSize, 6)))
    local mid = math.max(lo, math.floor(Num(cfg.alignMin, 6)))
    local mah = math.max(mid, math.floor(Num(cfg.alignMax, 12)))
    -- 在 [mid, mah] 里按页对齐取一个整页数，再用 seed 决定取第几档
    local a = math.max(1, math.ceil(mid / page))
    local b = math.max(a, math.floor(mah / page))
    local steps = b - a + 1
    return (a + (math.floor(Num(seed, 0)) % steps)) * page
end
-- 这只村民的交易表：随机模式按 seed 抽 6-15 条，否则用职业固定表
-- 随机生成整段包 pcall：配置写错 / 某个池子被改坏时退化到固定表，
-- 而不是让异常穿过 mcf_villagers_house 把整栋屋的村民一起弄没。
local function TradesFor(prof, seed)
    local cfg = Cfg().RandomTrades
    if type(cfg) == "table" and cfg.Enabled ~= false then
        local ok, rolled = pcall(function()
            return RandomTrades(prof, seed, RandomTradeCount(seed))
        end)
        if ok and type(rolled) == "table" and #rolled > 0 then return rolled end
        if not ok then
            LogLimited("trades:" .. tostring(type(prof) == "table" and prof.id or "?"),
                "random trades failed prof=" .. tostring(type(prof) == "table" and prof.id)
                .. " err=" .. tostring(rolled))
        end
    end
    return BuildTrades(prof)
end
-- 抽查口：自检脚本据此直连生产逻辑，
-- 避免测试里抄一份算法副本（副本一漂移，测试就变成自证）。
V.RollTrades = TradesFor
V.RollCount = RandomTradeCount
-- 一条交易是否画得出来：缺 item 字段会让面板留一张空白卡片。
-- ★ item 缺失时旧存档里存的是字符串 "nil"（tostring(nil) 的产物），不是真物品。
--   只判空串不够，"nil" 会漏过去，在卡片中间留一个画不出来的空洞。
local function ValidTrade(t)
    if type(t) ~= "table" or type(t.cost) ~= "table" or type(t.give) ~= "table" then
        return false
    end
    local costItem, giveItem = tostring(t.cost.item or ""), tostring(t.give.item or "")
    if costItem == "" or giveItem == "" then return false end
    if costItem == "nil" or giveItem == "nil" then return false end
    return true
end
-- 交易表整形：挤掉空洞与残条，保证 trades 是连续数组。
-- 数组中间的 nil 会让 # 不可靠、索引整体错位，面板就会空出一格。
-- 各端读到同一份共同 data 并按同一规则收缩，结果一致，索引仍对得上。
-- 返回 true 时 dropped 带上被丢掉的条目（给日志用），否则返回 false。
function V.CompactTrades(rec)
    if type(rec) ~= "table" or type(rec.trades) ~= "table" then return false end
    local src = rec.trades
    local max = 0
    for k in pairs(src) do
        if type(k) == "number" and k > max then max = math.floor(k) end
    end
    local out, changed, dropped = {}, false, nil
    for i = 1, max do
        local t = src[i]
        if ValidTrade(t) then
            out[#out + 1] = t
        else
            changed = true
            -- 记下第一条坏条目的样子：日志里能直接看出是"物品名 nil"还是"结构缺失"
            if dropped == nil then
                local costItem, giveItem = "?", "?"
                if type(t) == "table" then
                    if type(t.cost) == "table" then costItem = tostring(t.cost.item) end
                    if type(t.give) == "table" then giveItem = tostring(t.give.item) end
                end
                dropped = "idx=" .. tostring(i) .. " cost=" .. costItem
                    .. " give=" .. giveItem
            end
        end
    end
    if not changed and #out == #src then return false end
    rec.trades = out
    if dropped ~= nil then V.lastDroppedTrade = dropped end
    return true
end
-- 某件成品是不是稀有池里的（面板 / 提示框要按稀有品换配色时也问这里）
function V.IsRareItem(item)
    local name = tostring(item or "")
    local list = Cfg().RareSells
    if type(list) ~= "table" then return false end
    for i = 1, #list do
        if type(list[i]) == "table" and tostring(list[i].item) == name then return true end
    end
    return false
end
-- 判断这只村民是否已经生成过（结构回调可能重复送达）
local function FindBySrcKey(srcKey)
    if type(MCFMob) ~= "table" or type(MCFMob.Sorted) ~= "function" then return nil end
    local ids = MCFMob.Sorted()
    for i = 1, #ids do
        local rec = MCFMob.Get(ids[i])
        if type(rec) == "table" and rec.srcKey == srcKey then return rec end
    end
    return nil
end
-- 网格坐标 -> 世界坐标：x 取列中心，y 取该格顶面（脚底）
local function WorldAt(col, row)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local gg = Grid.Grid
    local unit = CellSize()
    local originX = tonumber(gg.originX) or 0
    local originY = tonumber(gg.originY) or 0
    local x = originX + (math.floor(col) + 0.5) * unit
    local y
    if UpSign() > 0 then
        y = originY + (math.floor(row) + 1) * unit
    else
        y = originY + math.floor(row) * unit
    end
    return x, y
end
-- 衣服样式：在全部样式里按 seed 确定性随机挑一个。
-- 同一个 seed 各端抽出同一款，所以联机看到的外观一致；不同村民 seed 不同，
-- 一个村子里就是五颜六色的。想全场统一就写 config/villagers.lua 的 Style。
-- deterministicOnly = true 时不碰共享随机池，只按 seed 取模 ——
-- 商店村民在生成回调里装配皮肤，抽池会让各端随机流错位。
local function StyleAt(spec, house, seed, deterministicOnly)
    -- 配置里强制统一时优先（写错了就当没写，不阻塞生成）
    local fixed = Cfg().Style
    if type(fixed) == "string" and fixed ~= "" then
        local ok = true
        if type(MCFVillagerSkin) == "table" and type(MCFVillagerSkin.HasStyle) == "function" then
            local okCall, has = pcall(MCFVillagerSkin.HasStyle, fixed)
            if okCall and has ~= true then ok = false end
        end
        if ok then return fixed end
    end
    local list = {}
    if type(MCFVillagerSkin) == "table" and type(MCFVillagerSkin.Styles) == "function" then
        local okCall, got = pcall(MCFVillagerSkin.Styles)
        if okCall and type(got) == "table" then list = got end
    end
    if #list == 0 then return "plains" end
    -- 随机来源必须是 API 随机流：直接抽 GetRandom* 会在玩家重进时与各端分叉
    -- （引擎重进不恢复流状态，见 scripts/rand_pool.lua 的说明），
    -- 所以统一按共享随机池取一个下标；池缺失时退化为确定性取值，各端仍一致。
    local pick = 0
    if deterministicOnly ~= true
        and type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        local okCall, got = pcall(MCFRandPool.TakeInt, 1, #list)
        if okCall then pick = math.floor(Num(got, 1)) end
    end
    pick = math.floor(Num(pick, 0))
    if pick < 1 or pick > #list then pick = (math.floor(Num(seed, 0)) % #list) + 1 end
    return list[pick]
end
-- 职业外观（衣服款式之外的职业叠加层）按 seed 确定性随机挑一个。
-- 与 StyleAt 同理：只有按 seed 取模，各端才一定挑到同一个。
function V.WorkAt(seed, deterministicOnly)
    local list = {}
    if type(MCFVillagerSkin) == "table" and type(MCFVillagerSkin.Works) == "function" then
        local okCall, got = pcall(MCFVillagerSkin.Works)
        if okCall and type(got) == "table" then list = got end
    end
    if #list == 0 then return nil end
    local pick = 0
    if deterministicOnly ~= true
        and type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        local okCall, got = pcall(MCFRandPool.TakeInt, 1, #list)
        if okCall then pick = math.floor(Num(got, 1)) end
    end
    pick = math.floor(Num(pick, 0))
    if pick < 1 or pick > #list then pick = (math.floor(Num(seed, 0)) % #list) + 1 end
    return list[pick]
end
-- 床战商店村民的皮肤搭配：随机衣服款式 + 随机职业外观。
-- 各端各挑各的会分叉，所以这里按共同 seed 走确定性取模。
function V.RandomLook(seed, deterministicOnly)
    local style = StyleAt(nil, nil, seed, deterministicOnly)
    local work = V.WorkAt(seed, deterministicOnly)
    return style, work
end
-- 生成一栋屋的村民（网格就绪后调用）
local function SpawnHouse(spec, house, index)
    if type(MCFMob) ~= "table" or type(MCFMob.Def) ~= "function" or type(MCFMob.Spawn) ~= "function" then
        return true
    end
    if MCFMob.Def("villager") == nil then return true end
    local srcKey = tostring(spec.key or "house") .. ":" .. tostring(house.col) .. ":" .. tostring(house.row)
    if FindBySrcKey(srcKey) ~= nil then return true end
    local x, y = WorldAt(house.col, house.row)
    if x == nil or y == nil then return false end
    local seed = math.floor(Num(house.seed, 0) + Num(spec.seed, 0) + index * 17)
    local prof = ProfessionByIndex(seed)
    if prof == nil then return true end
    local trades = TradesFor(prof, seed)
    if #trades == 0 then return true end
    -- 村民不设游荡范围：可以走到任何站得住的地方，边界由碰撞兜住
    -- 皮肤由 (衣服样式, 职业) 现拼：样式按生成点的群系选，职业按 seed 抽
    local style = StyleAt(spec, house, seed)
    local skin = "villager_" .. tostring(style) .. "_" .. tostring(prof.id)
    local ok, rec = MCF_Invoke(MCFMob.Spawn, "villager", x, y, {
        team = nil,
        behavior = "villager",
        skin = skin,
        style = style,
        work = prof.id,
        tag = "villager",
        dim = math.floor(Num(spec.dim, 0)),
        profession = prof.id,
        trades = trades,
        srcKey = srcKey,
        facing = ((seed % 2) == 0) and 1 or -1,
    })
    if not ok or type(rec) ~= "table" then return false end
    LogLine("spawn villager key=" .. tostring(spec.key) .. " prof=" .. tostring(prof.id)
        .. " style=" .. tostring(style)
        .. " col=" .. tostring(house.col) .. " row=" .. tostring(house.row)
        .. " mob=" .. tostring(rec.id))
    return true
end
-- 逐栋生成一批屋的村民：返回 true = 全部处理完。
-- 逐栋隔离：某一栋抛错只让它自己回队列重试，不连累同一批的其它房子。
local function SpawnBatch(spec)
    local done = true
    for i = 1, #spec.houses do
        local house = spec.houses[i]
        if type(house) == "table" then
            local ok, spawned = pcall(SpawnHouse, spec, house, i)
            if not ok then
                done = false
                LogLimited("house:" .. tostring(spec.key) .. ":" .. tostring(house.col),
                    "spawn house failed key=" .. tostring(spec.key)
                    .. " col=" .. tostring(house.col) .. " err=" .. tostring(spawned))
            elseif spawned ~= true then
                done = false
            end
        end
    end
    return done
end
-- 处理一份结构回调：houses = { { col, row, seed }, ... }
function V.OnHouseSpec(spec)
    if type(spec) ~= "table" or type(spec.houses) ~= "table" then return false end
    if Cfg().Enabled == false then return true end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or Grid.Grid.ready ~= true then
        V.pending[#V.pending + 1] = spec
        return true
    end
    if not SpawnBatch(spec) then V.pending[#V.pending + 1] = spec end
    return true
end
-- 距离判定：玩家本人必须在村民身边（格）
local function InReach(pid, rec, extraCells)
    local p = MCFNet.Canonical(pid)
    if not p or p.online ~= true or not MCFNet.Alive(pid) then return false end
    if (tonumber(p.worldIndex) or 0) ~= MCFMob.DimOf(rec) then return false end
    local px, py = tonumber(p.x), tonumber(p.y)
    if px == nil or py == nil then return false end
    local reach = math.max(0, Num(Cfg().TradeReachCells, 3) + Num(extraCells, 0))
    if reach <= 0 then return true end
    local unit = CellSize()
    local dx = (px - rec.x) / unit
    local dy = (py - rec.y) / unit
    return dx * dx + dy * dy <= reach * reach
end
V.InReach = InReach
-- 组合查找：pid 当前打不开的村民
-- 只有"和本机视图同一维度"的村民才可能被打开：切维度后旧面板必须立刻失效
function V.OpenMob(pid)
    local mobId = V.OpenMobId(pid)
    if mobId == nil or type(MCFMob) ~= "table" or type(MCFMob.Get) ~= "function" then return nil end
    local rec = MCFMob.Get(mobId)
    if type(rec) ~= "table" or rec.alive ~= true then return nil end
    if type(MCFMob.DimOf) == "function" and type(MCFMob.ViewDim) == "function"
        and MCFMob.DimOf(rec) ~= MCFMob.ViewDim() then return nil end
    return rec, mobId
end
-- 跨端事件发送：统一走发件箱，在下一个共同帧同帧执行
local function Send(name, payload)
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.SendEventLater) == "function" then
        return Grid.Api.SendEventLater(name, payload, MCF_Target("_mcf"))
    end
    if type(SendScriptEvent) == "function" then
        MCF_Invoke(SendScriptEvent, name, string.format("%q", payload), MCF_Target("_mcf"), true)
        return true
    end
    return false
end
-- 请求打开 / 关闭 / 购买（本机输入专用）
function V.RequestOpen(pid, mobId)
    if pid == nil or mobId == nil then return false end
    return Send("MCF_VillagerOpen", string.format("%d|%s", math.floor(tonumber(pid) or 0), tostring(mobId)))
end
function V.RequestClose(pid)
    if pid == nil then return false end
    return Send("MCF_VillagerClose", string.format("%d", math.floor(tonumber(pid) or 0)))
end
-- 自然交易沿用统一的物理帧节流。
function V.RequestBuy(pid, mobId, index)
    if type(mobId) ~= "string" or not mobId:match("^[%w_]+$")
        or not MCFNet.Int(index, 1, 65535) then return false end
    local rec, map = MCFNet.Canonical(pid), OpenMap(false)
    if not rec or not map or map[tonumber(pid)] ~= mobId then return false end
    return Grid.ShopTrade.Send("MCF_VillagerBuy", tonumber(pid), mobId, index, rec.villagerSession)
end
-- 本机预检就失败时（材料不足 / 背包满 / 售罄）广播一声 no：
-- 这类点击不会走 MCF_VillagerBuy，所以单独发一条事件让全端都听到。
function V.RequestSound(pid, kind)
    if pid == nil or kind == nil then return false end
    return Send("MCF_VillagerSound", string.format("%d|%s",
        math.floor(tonumber(pid) or 0), tostring(kind)))
end
-- 事件：params = "pid|mobId"；只写共同 data
function V.OnOpen(params)
    local pidS, mobS = tostring(params or ""):match("^(%d+)|([%w_]+)$")
    local pid, mobId = tonumber(pidS), mobS
    if pid == nil or pid <= 0 or mobId == nil then return false end
    local rec = MCFMob.Get(mobId)
    if type(rec) ~= "table" or rec.alive ~= true or type(rec.trades) ~= "table" then return false end
    if not InReach(pid, rec, 0) then return false end
    local map = OpenMap(true)
    if map == nil then return false end
    map[pid] = mobId
    local buyer = MCFNet.Canonical(pid)
    buyer.villagerSession = (tonumber(buyer.villagerSession) or 0) + 1
    PlaySound("trade", pid)
    LogLimited("open:" .. tostring(pid), "open pid=" .. tostring(pid) .. " mob=" .. tostring(mobId))
    return true
end
-- 事件：params = "pid|kind"；交易音效广播（kind = trade / yes / no）
function V.OnSound(params)
    local pidS, kind = tostring(params or ""):match("^(%d+)|([%a]+)$")
    local pid = tonumber(pidS)
    if pid == nil or pid <= 0 or kind == nil then return false end
    if kind ~= "trade" and kind ~= "yes" and kind ~= "no" then return false end
    return PlaySound(kind, pid)
end
-- 事件：params = "pid"
function V.OnClose(params)
    local pid = tonumber(tostring(params or ""):match("^(%d+)$"))
    if pid == nil or pid <= 0 then return false end
    local map = OpenMap(false)
    if map ~= nil then map[pid] = nil end
    return true
end
-- 交易先在独立背包计划中完成换货，再扣除村民库存。
local function BuyApply(p, mobId, index, session)
    local pid = p.id -- 共同买家编号
    local map = OpenMap(false) -- 已确认的交易会话
    if not index or not map or map[pid] ~= mobId or session ~= p.villagerSession then return false end
    local rec = MCFMob.Get(mobId) -- 共同村民记录
    if not rec or rec.alive ~= true or not InReach(pid, rec, 0) then return false end
    local trade = type(rec.trades) == "table" and rec.trades[index] -- 真实交易条目
    if type(trade) ~= "table" or type(trade.cost) ~= "table" or type(trade.give) ~= "table" then return false end
    local stock = MCFNet.Int(trade.stock, 1, 65535) -- 剩余库存
    if not stock then return false end
    local cost, give = trade.cost, trade.give -- 支付与产出定义
    local slots = Grid.ShopTrade.Plan(p, give.item, give.count, cost.item, cost.count) -- 完整换货计划
    if type(cost.item) ~= "string" or not slots then return false end
    p.slots = slots
    MCFNet.Aggregate(p)
    trade.stock = stock - 1
    if trade.stock == 0 then
        trade.refillFrame = math.floor(Num(data.mcfFrame, 0)) + math.max(1, math.floor(Num(Cfg().RestockFrames, 7500)))
    end
    MCFNet.BumpInventory(p)
    PurchaseLog(string.format("buy pid=%d mob=%s idx=%d cost=%s x%d give=%s x%d stock=%d",
        pid, mobId, index, cost.item, cost.count, give.item, give.count, trade.stock))
    return true
end
-- 音效只反馈通过信封校验且实际结算的请求。
function V.OnBuy(packet)
    local p, mobId, index, session = Grid.ShopTrade.Decode(packet) -- 共同购买请求
    if not p then return false end
    local applied = BuyApply(p, mobId, MCFNet.Int(index, 1, 65535), session) -- 共同结算结果
    PlaySound(applied and "yes" or "no", p.id)
    return applied
end
-- 村民行为：交易中 -> 强制面向玩家且不移动；其余照常巡逻
local function VillagerBehavior(rec, def, env)
    local map = OpenMap(false)
    if type(map) == "table" then
        local keys = {}
        for key in pairs(map) do keys[#keys + 1] = key end
        table.sort(keys)
        for i = 1, #keys do
            local pidKey = keys[i]
            if map[pidKey] == rec.id then
                local p = PlayerRecord(pidKey)
                if type(p) == "table" and p.online == true and p.dead ~= true
                    and (tonumber(p.worldIndex) or 0) == MCFMob.DimOf(rec) then
                    local px = tonumber(p.x)
                    if px ~= nil then
                        rec.facing = (px >= rec.x) and 1 or -1
                        rec.tradePid = tonumber(pidKey) or pidKey
                        rec.target = rec.tradePid
                        rec.anim = def.anims.idle
                        return
                    end
                end
            end
        end
    end
    rec.tradePid = nil
    if type(MCFMob.WanderBehavior) == "function" then
        MCFMob.WanderBehavior(rec, def, env)
    else
        rec.anim = def.anims.idle
    end
end
if type(MCFMob) == "table" and type(MCFMob.RegisterBehavior) == "function" then
    MCFMob.RegisterBehavior("villager", VillagerBehavior)
end
-- 物理帧：补生成待队列 + 清理失效的打开记录（全端确定性）
function V.Update(frame)
    if type(Grid) == "table" and type(Grid.Grid) == "table" and Grid.Grid.ready == true
        and #V.pending > 0 then
        local pending = V.pending
        V.pending = {}
        for i = 1, #pending do
            local spec = pending[i]
            if type(spec) == "table" and type(spec.houses) == "table" then
                if not SpawnBatch(spec) then V.pending[#V.pending + 1] = spec end
            end
        end
    end
    -- 交易表自愈：缺货但没有补货时间戳（旧存档 / 异常）时按配置补上
    if type(data) == "table" and type(data.mcfMobs) == "table"
        and type(data.mcfMobs.list) == "table" then
        local restock = math.max(1, math.floor(Num(Cfg().RestockFrames, 7500)))
        local f = math.floor(Num(frame, 0))
        local mobIds = {}
        for id in pairs(data.mcfMobs.list) do mobIds[#mobIds + 1] = id end
        table.sort(mobIds)
        for i = 1, #mobIds do
            local rec = data.mcfMobs.list[mobIds[i]]
            if type(rec) == "table" and type(rec.trades) == "table" then
                if V.CompactTrades(rec) then
                    LogLimited("compact:" .. tostring(mobIds[i]),
                        "trades compacted mob=" .. tostring(mobIds[i])
                        .. " dropped=" .. tostring(V.lastDroppedTrade or "?"))
                end
                for k = 1, #rec.trades do
                    local t = rec.trades[k]
                    if type(t) == "table" and (tonumber(t.stock) or 0) <= 0
                        and t.refillFrame == nil then
                        t.refillFrame = f + restock
                    end
                end
            end
        end
    end
    local map = OpenMap(false)
    if type(map) ~= "table" then return end
    local keys = {}
    for key in pairs(map) do keys[#keys + 1] = key end
    table.sort(keys)
    for i = 1, #keys do
        local pid = keys[i]
        local mobId = map[pid]
        local rec = type(MCFMob) == "table" and MCFMob.Get(mobId) or nil
        local valid = type(rec) == "table" and rec.alive == true
        if valid and not InReach(pid, rec, Num(Cfg().CloseExtraCells, 2)) then valid = false end
        if valid then
            local p = PlayerRecord(pid)
            if type(p) ~= "table" or p.online ~= true or p.dead == true then valid = false end
        end
        if not valid then map[pid] = nil end
    end
end
-- 右键命中：鼠标世界坐标点中的自然村民（只认 tag = "villager"）
-- 只认本机视图维度里的村民：别处维度的村民不在画面上，也不该被点中
function V.HitTestWorld(wx, wy)
    if type(MCFMob) ~= "table" or type(MCFMob.Sorted) ~= "function" then return nil end
    local px, py = tonumber(wx), tonumber(wy)
    if px == nil or py == nil then return nil end
    local unit = CellSize()
    local up = UpSign()
    local myDim = MCFMob.ViewDim()
    local ids = MCFMob.Sorted()
    local best, bestD = nil, nil
    for i = 1, #ids do
        local rec = MCFMob.Get(ids[i])
        if type(rec) == "table" and rec.alive == true and rec.tag == "villager"
            and type(rec.trades) == "table" and MCFMob.DimOf(rec) == myDim then
            local dx = math.abs(rec.x - px)
            local dy = (py - rec.y) * up
            if dx <= 0.7 * unit and dy >= -0.35 * unit and dy <= 2.1 * unit then
                local d = dx * 2 + math.abs(dy)
                if bestD == nil or d < bestD then best, bestD = rec, d end
            end
        end
    end
    if best == nil then return nil end
    local pid = V.LocalPid()
    if pid == nil then return nil end
    if not InReach(pid, best, 0) then return nil end
    return { mob = best, x = best.x, y = best.y }
end
function V.HitTestCell(col, row)
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local wx, wy = Grid.Grid.WorldFromCell(col, row)
    if wx == nil then return nil end
    return V.HitTestWorld(wx, wy)
end
function V.HitTestMouse()
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local mx, my = Grid.Grid.MouseWorld()
    if mx ~= nil then
        local hit = V.HitTestWorld(mx, my)
        if hit ~= nil then return hit end
    end
    local col, row = Grid.Grid.MouseCell()
    if col ~= nil then return V.HitTestCell(col, row) end
    return nil
end
-- 当前面板要展示的村民（本机 pid 视角）
function V.PanelTarget()
    local pid = V.LocalPid()
    if pid == nil then return nil end
    local rec = V.OpenMob(pid)
    if rec == nil then return nil end
    return rec, pid
end
-- 交易倒计时文本用的剩余秒数
function V.RestockSeconds(trade, frame)
    if type(trade) ~= "table" then return nil end
    local due = tonumber(trade.refillFrame)
    if due == nil then return nil end
    local left = math.max(0, due - math.floor(Num(frame, 0)))
    return math.ceil(left / 25)
end
LogLine("module loaded professions=" .. tostring(#Professions())
    .. " restockFrames=" .. tostring(Cfg().RestockFrames)
    .. " reach=" .. tostring(Cfg().TradeReachCells))
