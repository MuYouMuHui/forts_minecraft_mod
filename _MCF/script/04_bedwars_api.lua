-- 两种村民交易共享出站节流和入站序号水位。
Grid.ShopTrade = { cooldown = 2, lifetime = 125 }
local Trade = Grid.ShopTrade -- 共同交易校验接口
-- 本机发出的点击不修改背包，序号沿共同水位续接。
function Trade.Send(event, pid, target, choice, session)
    local rec = MCFNet.Canonical(pid) -- 共同操作者
    local actor = MCFActors.GetControlled() -- 本地输入归属
    if not rec or not actor or tonumber(actor.playerId) ~= pid or not MCFNet.Alive(pid)
        or not MCFNet.Int(session, 1, 16000000) then return false end
    local frame, world = tonumber(data.mcfFrame) or 0, Grid.Api.WorldSerial() -- 当前局与物理帧
    local seq = math.max(tonumber(rec.shopSeq) or 0, Trade.localSeq or 0) + 1 -- 跨商店共用请求号
    if Trade.localWorld ~= world or frame < (Trade.localFrame or 0) then
        Trade.localWorld, Trade.localFrame, Trade.localSeq = world, nil, nil
        seq = (tonumber(rec.shopSeq) or 0) + 1
    end
    if Trade.localFrame and frame - Trade.localFrame < Trade.cooldown then return false end
    local packet = table.concat({ world, pid, rec.actionGeneration or 0, seq, frame, session, target, choice }, "|") -- 交易请求
    if not Grid.Api.SendEventLater(event, packet, MCF_Target("_mcf")) then return false end
    Trade.localFrame, Trade.localSeq = frame, seq
    return true
end
-- 只用共同记录验证家族身份、局号、生命、时效与去重。
function Trade.Decode(packet)
    if not Grid.Api.IsSyncPacket(packet) then return nil end
    local w, p, g, s, f, opened, target, choice = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([%w_]+)|([%w_]+)$") -- 完整交易字段
    local pid, seq, sent = tonumber(p), tonumber(s), tonumber(f) -- 身份、单调请求号、点击帧
    local frame = tonumber(data.mcfFrame) or 0 -- 共同结算帧
    if tonumber(w) ~= Grid.Api.WorldSerial() or not pid or pid < 1 or pid > 159999
        or not seq or seq < 1 or seq > 16000000 or not sent or sent > frame or frame - sent > Trade.lifetime
        or #target > 64 or #choice > 64 or not MCFNet.Alive(pid) then return nil end
    local rec = MCFNet.Canonical(pid) -- 不从预测包扣款
    if rec.online ~= true or tonumber(g) ~= (tonumber(rec.actionGeneration) or 0)
        or seq <= (tonumber(rec.shopSeq) or 0) then return nil end
    rec.shopSeq = seq
    if rec.shopFrame and frame - rec.shopFrame < Trade.cooldown then return nil end
    rec.shopFrame = frame
    return rec, target, choice, tonumber(opened)
end
-- 只在已注册的物品或方块上构建购买计划。
function Trade.Known(item)
    if type(item) ~= "string" or item == "" then return false end
    local items = MCFItems and MCFItems.items -- 物品注册表
    local config = MCFItems and MCFItems.Config -- 原生物品定义
    return (items and items[item] ~= nil) or (Blocks and Blocks.byName and Blocks.byName[item] ~= nil)
        or (config and config.Items and config.Items[item] ~= nil)
end
-- 进包顺序与普通拾取一致。
function Trade.SlotOrder()
    local p, order = MCFPlayers, {}
    local limit = p.SLOT_COUNT
    if type(p.HotbarRange) == "function" and type(p.MainRange) == "function" then
        local first, last = p.HotbarRange()
        local mainFirst, mainLast = p.MainRange()
        for i = first, last do order[#order + 1] = i end
        for i = mainFirst, mainLast do order[#order + 1] = i end
    else
        for i = 1, limit do order[#order + 1] = i end
    end
    return order
end
-- 在独立槽位表先扣材料、再计算容量。
function Trade.Plan(rec, give, quantity, cost, price)
    if not Trade.Known(give) or not MCFNet.Int(quantity, 1, 65535)
        or (cost and (not Trade.Known(cost) or not MCFNet.Int(price, 1, 65535))) then return nil end
    local slots = MCFNet.Copy(rec.slots or {}) -- 只在计划层写物品
    local limit = MCFPlayers.SLOT_COUNT -- 快捷栏与主体的线性上界
    local unpaid = price or 0 -- 剩余材料数量
    if cost then
        for i = 1, limit do
            local slot = slots[i] -- 材料候选槽位
            if unpaid > 0 and slot and slot.item == cost then
                local n = math.min(slot.count, unpaid) -- 当前槽位支付数量
                unpaid, slot.count = unpaid - n, slot.count - n
                if slot.count == 0 then slots[i] = nil end
            end
        end
    end
    if unpaid ~= 0 then return nil end
    local left, max = quantity, MCFPlayers.MaxStackOf(give)
    local order = Trade.SlotOrder() -- 与拾取使用相同的快捷栏优先顺序
    for i = 1, #order do
        local slot = slots[order[i]]
        if left > 0 and slot and slot.item == give and slot.count < max then
            local n = math.min(left, max - slot.count)
            slot.count, left = slot.count + n, left - n
        end
    end
    for i = 1, #order do
        if left <= 0 then break end
        local index = order[i]
        if not slots[index] then
            local n = math.min(left, max)
            slots[index], left = { item = give, count = n }, left - n
        end
    end
    return left == 0 and slots or nil
end
-- 距离从共同位置验证，床战商人只在主世界。
local function BedShopNear(pid, island)
    local rec = MCFNet.Canonical(pid) -- 共同玩家位置
    local shop = data.mcfBWVillagers and data.mcfBWVillagers[island] -- 共同商店锚点
    if data.mcfMode ~= "bedwars" or not rec or not MCFNet.Alive(pid) or rec.online ~= true
        or (tonumber(rec.worldIndex) or 0) ~= 0 or type(shop) ~= "table" then return false end
    if not MCFMob or not MCFMob.Sorted or not MCFMob.Get then return false end
    local ids = MCFMob.Sorted() -- 村民实时共同位置，便于移动中的商人操作
    for i = 1, #ids do
        local mob = MCFMob.Get(ids[i]) -- 当前商人候选
        if mob and mob.def == "villager_shop" and mob.alive == true
            and tonumber(mob.tag) == island and MCFMob.DimOf(mob) == 0 then
            local reach = tonumber(Blocks.config and Blocks.config.ShopReachCells) or 3 -- 格距配置
            local size = tonumber(Grid.Grid.cellSize) or 128 -- 世界单位每格
            local x, y = tonumber(rec.x), tonumber(rec.y) -- 已确认脚底坐标
            local mx, my = tonumber(mob.x), tonumber(mob.y)
            if not x or not y or not mx or not my then return false end
            local dx, dy = mx - x, my - y -- 相对商人的距离
            return reach <= 0 or dx * dx + dy * dy <= (reach * size) ^ 2
        end
    end
    return false
end
-- script/04_bedwars_api.lua —— 起床战争跨端事件入口（根全局函数）
-- SendScriptEvent 只能调到根 script.lua 环境里的全局函数，所以这四个入口
-- 必须定义成全局；载荷统一是 "a|b|c" 字符串，与 MCF_BedSpawn / 投票同款。
-- ★ 每个入口只写共同 data，绝不改本机 UI 状态；显隐由 OnDraw 读 data 决定。
-- 发事件：本机输入 -> Grid.Api.SendEventLater -> 下一共同帧全端同帧执行。
function MCF_BW_Send(name, payload)
    return Grid.Api.SendEventLater(name, payload, MCF_Target("_mcf"))
end
-- 村民交易音效：全端在玩家位置播放（kind = trade / yes / no）
local function PlayVillagerSound(kind, pid)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    local fn = Grid.Sound.VillagerAtPid
    if type(fn) ~= "function" then return false end
    local ok, played = MCF_Invoke(fn, kind, pid)
    return ok and played == true
end
-- 商店购买成功音效（bed_pling，config/sound.lua 的 C.BedWarsShop.buy）：
-- 全端在玩家位置播放；拒绝音不走这里，仍用上面的村民 no。
local function PlayShopBuySound(pid)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    local fn = Grid.Sound.ShopBuyAtPid
    if type(fn) ~= "function" then return false end
    local ok, played = MCF_Invoke(fn, pid)
    return ok and played == true
end
-- 跨模组请求入口（_MCF_world 的商店面板经 MCF_CallScript 调）：
-- 购买 / 关闭都交给本模块自己的广播通道（SendEventLater -> SendScriptEvent）。
-- ★ 直接在 _MCF_world 里 SendScriptEvent 到 _mcf 不可靠（toSelf 只对调用方
-- 自己的脚本生效，事件到不了目标脚本），所以必须由本模块转一次。
-- 旧面板的本机入口统一升格为带局号、生命代数和序号的请求。
function mcf_bw_buy_request(payload)
    if type(payload) ~= "string" then return false end
    local p, sku, island = payload:match("^(%d+)|([%w_]+)|(%d+)$") -- 新面板附带商岛编号
    if not p then p, sku = payload:match("^(%d+)|([%w_]+)$") end
    local pid = tonumber(p) -- 请求面板的使用者
    if not pid then return false end
    local open = data.mcfBWShopOpen and data.mcfBWShopOpen[pid] -- 已确认的商店会话
    if not open or (island and tonumber(island) ~= open) then return false end
    local rec = MCFNet.Canonical(pid)
    return rec ~= nil and Trade.Send("MCF_BW_Buy", pid, open, sku, rec.bwShopSession)
end
function mcf_bw_close_request(pid)
    local text = tostring(math.floor(tonumber(pid) or 0))
    if text == "0" then return false end
    return MCF_BW_Send("MCF_BW_CloseShop", text)
end
-- ===== 经验账本（data.mcfXP / mcfTotalXP / mcfLevel / mcfLevelFlashFrame）=====
-- 口径只有一份：scripts/bedwars/experience.lua 的 E.Get / E.Set / E.Int。
-- 那边统一用字符串键（data 反复保存 / 中途加入往返后键类型不保证是 number，
-- 重进对局查不到自己的经验就是这个问题），并且整数按四舍五入读回。
-- 本文件比它晚装载（bootstrap 143 / 176），这里做成"按需取"，装载顺序无关。
local function Exp()
    local e = (type(Grid) == "table") and Grid.BedWarsExp or nil
    if type(e) == "table" and type(e.Get) == "function" then return e end
    return nil
end
local function XPGet(tbl, pid) -- 读经验账本（兼容旧数字键）
    local e = Exp()
    if e ~= nil then return e.Get(tbl, pid) end
    if type(tbl) ~= "table" then return nil end
    local k = tostring(math.floor(tonumber(pid) or 0))
    local v = tbl[k]
    if v ~= nil then return v end
    return tbl[tonumber(k)]
end
local function XPSet(tbl, pid, value) -- 写经验账本（只写字符串键）
    local e = Exp()
    if e ~= nil then return e.Set(tbl, pid, value) end
    if type(tbl) ~= "table" then return end
    local k = tostring(math.floor(tonumber(pid) or 0))
    tbl[k] = value
    local n = tonumber(k)
    if tbl[n] ~= nil then tbl[n] = nil end
end
local function XPInt(value, default) -- 整数读（浮点往返后四舍五入，别把等级读少一级）
    local e = Exp()
    if e ~= nil then return e.Int(value, default) end
    local n = tonumber(value)
    if n == nil then return default end
    return math.floor(n + 0.5)
end
local function EnsureTables()
    data = data or {}
    if type(data.mcfXP) ~= "table" then data.mcfXP = {} end
    if type(data.mcfTotalXP) ~= "table" then data.mcfTotalXP = {} end
    if type(data.mcfLevel) ~= "table" then data.mcfLevel = {} end
    if type(data.mcfLevelFlashFrame) ~= "table" then data.mcfLevelFlashFrame = {} end
    if type(data.mcfBWShopOpen) ~= "table" then data.mcfBWShopOpen = {} end
    if type(data.mcfBWExpTokens) ~= "table" then data.mcfBWExpTokens = {} end
-- 兑换箱右键序号（scripts/throwables.lua 生成 token 用）：
-- 持久单调递增，避免重进对局后新 token 与上一局的撞车（撞车 = 经验被幂等拒绝）。
    if type(data.mcfBWExpSeq) ~= "number" then data.mcfBWExpSeq = 0 end
-- 商店限购计数（C-BW-BUY-STOCK@1）：data.mcfBWShopStock[islandKey] = { [skuId] = count }
-- islandKey 用字符串（见 MCF_BW_Buy 的 string.format("%d", island)），
-- 避免与数组部分混用；两级桶都在 MCF_BW_Buy 里按需懒建。
    if type(data.mcfBWShopStock) ~= "table" then data.mcfBWShopStock = {} end
-- 团队附魔增效（2026-12-04）：data.mcfBWTeamEnch[队伍边] = { protection=档, sharpness=档 }
-- 键是 teamId % MAX_SIDES 的字符串形式；换局 data 重建，档位自然清零。
    if type(data.mcfBWTeamEnch) ~= "table" then data.mcfBWTeamEnch = {} end
    if type(data.mcfBWTraps) ~= "table" then data.mcfBWTraps = {} end
    return data
end
-- params = "pid|islandIndex"：右键村民打开购买 UI
function MCF_BW_OpenShop(params)
    local pidS, islandS = tostring(params or ""):match("^(%d+)|(%d+)$")
    local pid, island = tonumber(pidS), tonumber(islandS)
    if pid == nil or pid <= 0 or island == nil or island <= 0 then return false end
    local d = EnsureTables()
    if not BedShopNear(pid, island) then return false end
    d.mcfBWShopOpen[pid] = island
    local rec = MCFNet.Canonical(pid)
    rec.bwShopSession = (tonumber(rec.bwShopSession) or 0) + 1
    PlayVillagerSound("trade", pid)
    return true
end
-- params = "pid"：关闭购买 UI
function MCF_BW_CloseShop(params)
    local pid = tonumber(tostring(params or ""):match("^(%d+)$"))
    if pid == nil or pid <= 0 then return false end
    local d = EnsureTables()
    d.mcfBWShopOpen[pid] = nil
    return true
end
local function BuyLog(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.BWBuy] " .. tostring(text))
    elseif type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.BWBuy] " .. tostring(text))
    end
end
-- 高频例行日志限频：同一 key 首次写一行，之后每 25 次补一行（行尾带累计次数）。
-- 羊毛这类 8 块一单、一局连点几十次的商品不再把日志刷满；
-- 拒绝 / 失败 / 兜底分支不受影响，照常每次全写。
local buyLogHits = {}
local function BuyLogLimited(key, text)
    local k = tostring(key or "")
    local n = (buyLogHits[k] or 0) + 1
    buyLogHits[k] = n
    if n == 1 then BuyLog(text)
    elseif (n % 25) == 0 then BuyLog(text .. " x" .. tostring(n)) end
end
-- 背包统计助手（全局函数：shop.lua 的本地预检与这里共用同一套判定）。
-- 槽位区间与 P.AddItem 同源（先快捷栏后背包主体），只数/算 rec.slots。
local function InvRanges()
    local first, last, mFirst, mLast = 1, 9, 10, 36
    if type(MCFPlayers) == "table" then
        if type(MCFPlayers.HotbarRange) == "function" then
            local okA, a, b = MCF_Invoke(MCFPlayers.HotbarRange)
            if okA and tonumber(a) ~= nil and tonumber(b) ~= nil then
                first, last = math.floor(a), math.floor(b)
            end
        end
        if type(MCFPlayers.MainRange) == "function" then
            local okM, a, b = MCF_Invoke(MCFPlayers.MainRange)
            if okM and tonumber(a) ~= nil and tonumber(b) ~= nil then
                mFirst, mLast = math.floor(a), math.floor(b)
            end
        end
    end
    return first, last, mFirst, mLast
end
-- 某物品当前持有量（快捷栏 + 背包主体）
function mcf_bw_count_held(rec, item)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    item = tostring(item or "")
    local total = 0
    local first, last, mFirst, mLast = InvRanges()
    for i = first, last do
        local e = rec.slots[i]
        if type(e) == "table" and e.item == item then
            total = total + math.max(0, math.floor(tonumber(e.count) or 0))
        end
    end
    for i = mFirst, mLast do
        local e = rec.slots[i]
        if type(e) == "table" and e.item == item then
            total = total + math.max(0, math.floor(tonumber(e.count) or 0))
        end
    end
    return total
end
-- 还能再塞多少个该物品（同类未满堆叠的余量 + 空槽 × 单格上限）
function mcf_bw_free_capacity(rec, item)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    item = tostring(item or "")
    local maxStack = 64
    if type(MCFPlayers) == "table" and type(MCFPlayers.MaxStackOf) == "function" then
        local okM, ms = MCF_Invoke(MCFPlayers.MaxStackOf, item)
        if okM and tonumber(ms) ~= nil then maxStack = math.max(1, math.floor(tonumber(ms))) end
    end
    local free = 0
    local first, last, mFirst, mLast = InvRanges()
    for i = first, last do
        local e = rec.slots[i]
        if type(e) == "table" and e.item == item then
            local cur = math.max(0, math.floor(tonumber(e.count) or 0))
            if cur < maxStack then free = free + (maxStack - cur) end
        elseif e == nil then
            free = free + maxStack
        end
    end
    for i = mFirst, mLast do
        local e = rec.slots[i]
        if type(e) == "table" and e.item == item then
            local cur = math.max(0, math.floor(tonumber(e.count) or 0))
            if cur < maxStack then free = free + (maxStack - cur) end
        elseif e == nil then
            free = free + maxStack
        end
    end
    return free
end
-- ===== 团队附魔增效（起床战争村民商店，2026-12-04 需求）=====
-- 价位写在 config/bedwars_shop.lua 的 6 条 team_enchant 商品里
-- （保护 I/II/III = 300/800/1500，锋利 I/II/III = 500/1200/1800，单位是经验等级）。
-- 共享口径：**按队伍边**（teamId % MAX_SIDES，用户指定）——
--   · data.mcfBWTeamEnch[边] = { protection = 档, sharpness = 档 }
--   · 同一档买过就永久锁死，只能 1 -> 2 -> 3 顺序升（买 2 之前必须先有 1）。
-- 作用面：
--   保护 -> 已穿护具四件 rec.wornEnch[slot]（买新护甲时自动补上）
--   锋利 -> 背包里所有 剑 / 斧 / 锄 / 矛 的词条（买新剑斧锄矛时自动补上）
-- ★ 互斥：protection / sharpness 各自有 excl 家族（protect / edged），
--   写入前必须先把同家族词条清掉，否则 MCF_ENCH.Valid 会判整份背包非法，
--   同步层直接丢包（新护甲看起来"没穿上"的经典原因）。
local TEAM_ENCH_KIND = { protection = true, sharpness = true }
local TEAM_ENCH_ROMAN = { [1] = "I", [2] = "II", [3] = "III" }
local TEAM_ENCH_ZH = { protection = "保护", sharpness = "锋利" }
local TEAM_ENCH_EN = { protection = "Protection", sharpness = "Sharpness" }
local TEAM_ENCH_DUI_KEY = {
    protection = { "mcf_bw_team_ench_prot_1", "mcf_bw_team_ench_prot_2", "mcf_bw_team_ench_prot_3" },
    sharpness = { "mcf_bw_team_ench_sharp_1", "mcf_bw_team_ench_sharp_2", "mcf_bw_team_ench_sharp_3" },
}
-- 队伍边：teamId % MAX_SIDES（1..MAX_SIDES 的游戏队伍号 -> 0..MAX_SIDES-1 的边）
local function TeamSideOf(teamId)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    local sides = tonumber(MAX_SIDES) or 2
    if sides < 1 then sides = 2 end
    return math.floor(t) % sides
end
local function TeamEnchBucket(d, side, create)
    if type(d) ~= "table" or side == nil then return nil end
    if type(d.mcfBWTeamEnch) ~= "table" then
        if create ~= true then return nil end
        d.mcfBWTeamEnch = {}
    end
    local key = tostring(math.floor(side))
    local bucket = d.mcfBWTeamEnch[key]
    if type(bucket) ~= "table" then
        if create ~= true then return nil end
        bucket = {}
        d.mcfBWTeamEnch[key] = bucket
    end
    return bucket
end
local function TeamEnchLevel(d, side, kind)
    local bucket = TeamEnchBucket(d, side, false)
    if bucket == nil then return 0 end
    return math.max(0, math.floor(tonumber(bucket[kind]) or 0))
end
-- 物品是不是"剑 / 斧 / 锄 / 矛"（锋利的作用面）
local function IsEdgedItem(item)
    if type(item) ~= "string" or item == "" then return false end
    local raw = nil
    if type(MCFItems) == "table" and type(MCFItems.Config) == "table"
        and type(MCFItems.Config.Items) == "table" then
        raw = MCFItems.Config.Items[item]
    end
    if type(raw) == "table" then
        local w, t = tostring(raw.weapon or ""), tostring(raw.tool or "")
        if w == "sword" or w == "spear" or w == "axe" or w == "hoe" then return true end
        if t == "spear" or t == "axe" or t == "hoe" then return true end
    end
    return item:match("_sword$") ~= nil or item:match("_spear$") ~= nil
        or item:match("_axe$") ~= nil or item:match("_hoe$") ~= nil
end
-- 槽位附魔可能是表，也可能是同步往返后的打包字符串
local function EnchOf(value)
    local e = value
    if type(e) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        e = MCF_ENCH.Unpack(e)
    end
    return type(e) == "table" and e or {}
end
-- 写词条前清掉同互斥家族的其它词条（protect / edged），再覆盖自己
local function PutEnchant(ench, id, level)
    if type(ench) ~= "table" then return false end
    local defs = (type(MCF_ENCH) == "table") and MCF_ENCH.Defs or nil
    local tag = nil
    if type(defs) == "table" and type(defs[id]) == "table" then
        tag = defs[id].excl
    end
    if type(tag) == "string" and tag ~= "" and type(defs) == "table" then
        for other, otherDef in pairs(defs) do
            if other ~= id and type(otherDef) == "table" and otherDef.excl == tag then
                ench[other] = nil
            end
        end
    end
    ench[id] = math.max(1, math.floor(tonumber(level) or 1))
    return true
end
-- 给已穿的四件护具补保护（没有护具的部位跳过）
local function ApplyTeamProtection(rec, level)
    if type(rec) ~= "table" or type(level) ~= "number" or level < 1 then return false end
    local order = MCFPlayers and MCFPlayers.ARMOR_SLOT_ORDER or nil
    if type(order) ~= "table" or #order == 0 then return false end
    if type(rec.wornEnch) ~= "table" then rec.wornEnch = {} end
    local changed = false
    for i = 1, #order do
        local slot = order[i]
        local item = type(rec.worn) == "table" and rec.worn[slot] or nil
        if type(item) == "string" and item ~= "" then
            local ench = EnchOf(rec.wornEnch[slot])
            PutEnchant(ench, "protection", level)
            rec.wornEnch[slot] = ench
            changed = true
        end
    end
    return changed
end
-- 给背包里所有剑 / 斧 / 锄 / 矛补锋利
local function ApplyTeamSharpness(rec, level)
    if type(rec) ~= "table" or type(level) ~= "number" or level < 1 then return false end
    local total = math.floor(tonumber(MCFPlayers and MCFPlayers.SLOT_COUNT) or 36)
    if type(rec.slots) ~= "table" then return false end
    local changed = false
    for slot = 1, total do
        local entry = rec.slots[slot]
        if type(entry) == "table" and IsEdgedItem(entry.item) then
            local ench = EnchOf(entry.ench)
            PutEnchant(ench, "sharpness", level)
            entry.ench = ench
            changed = true
        end
    end
    return changed
end
-- 给一名玩家套上本边已解锁的两种词条（买新装备后也调用它）
local function ApplyTeamEnchants(rec, d, side)
    if type(rec) ~= "table" then return false end
    local changed = false
    local prot = TeamEnchLevel(d, side, "protection")
    if prot > 0 and ApplyTeamProtection(rec, prot) then changed = true end
    local sharp = TeamEnchLevel(d, side, "sharpness")
    if sharp > 0 and ApplyTeamSharpness(rec, sharp) then changed = true end
    return changed
end
-- 一键给同边所有在线玩家补词条（有人买新档时调用）
local function ApplyTeamEnchantsToSide(d, side)
    if type(d) ~= "table" or side == nil then return 0 end
    local root = type(data) == "table" and data.mcfPlayers or nil
    local byId = type(root) == "table" and root.byId or nil
    if type(byId) ~= "table" then return 0 end
    local count = 0
    for _, rec in pairs(byId) do
        if type(rec) == "table" and rec.online == true
            and TeamSideOf(rec.teamId) == side then
            local changed = ApplyTeamEnchants(rec, d, side)
            if changed then
                if type(MCFNet) == "table" and type(MCFNet.BumpInventory) == "function" then
                    MCF_Invoke(MCFNet.BumpInventory, rec)
                end
                count = count + 1
            end
        end
    end
    return count
end
-- DUI 提示：谁买了什么（只在本边玩家的客户端显示，见 MCF_BW_TeamEnch）
-- ★ 前缀 / 中缀必须取 lang/dui.lua 的宽字面量：
--   towstring 按 ANSI(GBK) 解释入参，UTF-8 中文会被转成"璐拱浜?"这类乱码；
--   只有纯 ASCII 的数字才适合交给它。
local function WideAscii(text)
    if type(text) ~= "string" or type(towstring) ~= "function" then return nil end
    local ok, wide = MCF_Invoke(towstring, text)
    if ok and type(wide) == "wstring" then return wide end
    return nil
end
local function DuiTeamEnchant(pid, kind, level)
    if type(MCF_DuiToast) ~= "function" then return false end
    local keys = TEAM_ENCH_DUI_KEY[kind]
    if keys == nil or type(level) ~= "number" or level < 1 or level > 3 then return false end
    local key = keys[level]
    local fallback = string.format("Player %d bought team %s %s",
        pid, TEAM_ENCH_EN[kind] or kind, TEAM_ENCH_ROMAN[level])
-- 中文 / 俄文：宽前缀 + ASCII 数字 + 宽中缀 + 宽词条，拼成完整一句；
-- 英文环境没有宽词条，直接走 MCF_DuiToast 的英文兜底。
    if type(MCF_DuiTipText) == "function" then
        local okTip, tipText, tipWide = MCF_Invoke(MCF_DuiTipText, key, fallback)
        if okTip and tipWide == true and tipText ~= nil then
            local okPre, prefix, preWide = MCF_Invoke(MCF_DuiTipText, "mcf_bw_buy_prefix", "")
            local okMid, mid, midWide = MCF_Invoke(MCF_DuiTipText, "mcf_bw_buy_mid", "")
            if okPre and okMid and preWide == true and midWide == true
                and type(prefix) == "wstring" and type(mid) == "wstring" then
                local num = WideAscii(tostring(math.floor(tonumber(pid) or 0)))
                if num ~= nil then
                    local okJoin, joined = pcall(function()
                        return prefix .. num .. mid .. tipText
                    end)
                    if okJoin and type(joined) == "wstring" then
                        local okShow, id = MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", "mcf_bw_team_ench",
                            joined, 6, nil)
                        local code = okShow and tonumber(id) or nil
                        if code ~= nil and code > 0 then return true end
                    end
                end
            end
        end
    end
    local ok = MCF_DuiToast(key, "mcf_bw_team_ench", fallback, 6, nil)
    return ok == true
end
-- params = "side|kindCode|level|pid"（0 = 保护 / 1 = 锋利）
-- 各端收到后取本地队伍边比对，通过才弹 DUI（用户指定的过滤方式）
function MCF_BW_TeamEnch(packet)
    local s, k, l, p = tostring(packet or ""):match("^(%d+)|(%d+)|(%d+)|(%d+)$")
    local side, kindCode, level, pid = tonumber(s), tonumber(k), tonumber(l), tonumber(p)
    if side == nil or kindCode == nil or level == nil or pid == nil then return false end
    local kind = (kindCode == 0) and "protection" or "sharpness"
    if TEAM_ENCH_KIND[kind] ~= true or level < 1 or level > 3 then return false end
    local localTeam = nil
    if type(GetLocalTeamId) == "function" then
        local okT, team = MCF_Invoke(GetLocalTeamId)
        if okT then localTeam = tonumber(team) end
    end
    local localSide = TeamSideOf(localTeam)
    if localSide == nil or localSide ~= side then return true end -- 别的边：静默丢弃
    DuiTeamEnchant(pid, kind, level)
    return true
end
-- 成交：按边写档 + 给全边补词条 + 广播锁定/提示
local function BuyTeamEnchant(rec, d, sku, price)
    local info = sku.teamEnchant
    if type(info) ~= "table" then return false end
-- 缺附魔拓展时不可购买：目录侧已下架，这里再兜一次权威判定（防旧订单 / 事件重放）
    if type(MCFItems) == "table" and type(MCFItems.EnchantAddonActive) == "function" then
        local okAddon, addon = MCF_Invoke(MCFItems.EnchantAddonActive)
        if okAddon and addon == false then return false end
    end
    local kind, level = info.kind, math.floor(tonumber(info.level) or 0)
    if TEAM_ENCH_KIND[kind] ~= true or level < 1 or level > 3 then return false end
    local side = TeamSideOf(rec.teamId)
    if side == nil then return false end
    local current = TeamEnchLevel(d, side, kind)
    if current >= 3 or level ~= current + 1 then return false end -- 顺序解锁，已买档永久锁死
    local wallet = math.max(0, XPInt(XPGet(d.mcfLevel, rec.id), 1))
    if wallet < price then return false end
    XPSet(d.mcfLevel, rec.id, wallet - price)
    local bucket = TeamEnchBucket(d, side, true)
    if bucket == nil then return false end
    bucket[kind] = level
    ApplyTeamEnchantsToSide(d, side)
    if type(MCFNet) == "table" and type(MCFNet.BumpInventory) == "function" then
        MCF_Invoke(MCFNet.BumpInventory, rec)
    end
    MCF_BW_Send("MCF_BW_TeamEnch", string.format("%d|%d|%d|%d",
        side, (kind == "protection") and 0 or 1, level, rec.id))
    BuyLogLimited("team:" .. tostring(side) .. ":" .. kind,
        string.format("team enchant side=%d kind=%s level=%d by pid=%d level=%d->%d",
            side, kind, level, rec.id, wallet, wallet - price))
    return true
end

-- 团队防御陷阱成交：不发货，按边写入已激活状态，触发消耗后才可再次购买
local TRAP_KIND_OK = { fatigue = true, storm = true, weakness = true, slowness = true }
local function BuyTeamTrap(rec, d, sku, price)
    local info = sku.teamTrap
    if type(info) ~= "table" or TRAP_KIND_OK[info.kind] ~= true then return false end
    local trapsMod = type(Grid) == "table" and Grid.BedWarsTraps or nil
    local side = (trapsMod and type(trapsMod.SideOf) == "function") and trapsMod.SideOf(rec.teamId)
        or ((tonumber(rec.teamId) % 2 == 1) and 1 or 2)
    if side == nil then return false end
    if type(d.mcfBWTraps) ~= "table" then d.mcfBWTraps = {} end
    local key = tostring(side)
    local bucket = d.mcfBWTraps[key]
    if bucket == nil then bucket = {}; d.mcfBWTraps[key] = bucket end
    if type(bucket[info.kind]) == "table" then return false end -- 已激活不可重复购买
    local wallet = math.max(0, XPInt(XPGet(d.mcfLevel, rec.id), 1))
    if wallet < price then return false end
    XPSet(d.mcfLevel, rec.id, wallet - price)
    local frame = math.floor(tonumber(data.mcfFrame) or 0)
    bucket[info.kind] = {
        armedFrame = frame,
        byPid = math.floor(tonumber(rec.id) or 0),
        seconds = tonumber(info.seconds) or 12,
        cooldown = tonumber(info.cooldown) or nil,
        radiusCells = tonumber(info.radiusCells) or 18,
        speedMul = tonumber(info.speedMul) or 0.20,
        speedCells = tonumber(info.speedCells) or 16,
        liftCells = tonumber(info.liftCells) or 6,
    }
    if type(MCFNet) == "table" and type(MCFNet.BumpInventory) == "function" then
        MCF_Invoke(MCFNet.BumpInventory, rec)
    end
    PlayShopBuySound(rec.id)
    return true
end
-- 交易物品、等级和库存一次提交；发货计划全量可行才收费。
local function BuyApply(rec, island, skuId, session)
    local pid = rec.id -- 共同买家身份
    local d = EnsureTables() -- 交易账本与会话
    if not island or d.mcfBWShopOpen[pid] ~= island or session ~= rec.bwShopSession
        or not BedShopNear(pid, island) then return false end
    local cfg = Grid.BedWarsShopConfig -- 共同商品定义
    if type(cfg) ~= "table" or type(cfg.SKUs) ~= "table" then return false end
    local sku = nil -- 原始目录条目
    for i = 1, #cfg.SKUs do
        if cfg.SKUs[i].id == skuId then sku = cfg.SKUs[i]; break end
    end
    if not sku or sku.invalid == true or type(sku.grant) ~= "table" then return false end
    if sku.team and (not tonumber(rec.teamId) or ((tonumber(rec.teamId) - 1) % 2 + 1) ~= sku.team) then return false end
    local price, qty = MCFNet.Int(sku.price, 1, 65535), MCFNet.Int(sku.grant.count or 1, 1, 65535) -- 价格与货量
    local level = math.max(0, XPInt(XPGet(d.mcfLevel, pid), 1)) -- 共同钱包余额
    if not price or not qty or level < price then return false end
-- 团队附魔增效：不发货、不占本店库存，只写"队伍边"状态并给全边补词条
    if type(sku.teamEnchant) == "table" then
        return BuyTeamEnchant(rec, d, sku, price)
    end
    if type(sku.teamTrap) == "table" then
        return BuyTeamTrap(rec, d, sku, price)
    end
    local islandKey = tostring(island) -- 每座岛独立限购
    local stockLimit = MCFNet.Int(sku.stock, 1, 65535) -- 空值表示不限购
    local bucket = d.mcfBWShopStock[islandKey] -- 共同限购记录
    local purchased = (bucket and tonumber(bucket[skuId])) or 0 -- 已售数量
    if stockLimit and purchased >= stockLimit then return false end
    local slots, worn, wornDur -- 经验证的交货计划
    if type(sku.armorSet) == "string" and sku.armorSet ~= "" then
        local parts, names = { "helmet", "chestplate", "leggings", "boots" }, { "head", "chest", "legs", "feet" } -- 固定护具顺序
        worn, wornDur = {}, {}
        for i = 1, #parts do
            local item = sku.armorSet .. "_" .. parts[i] -- 套装单件物品
            if not Trade.Known(item) then return false end
            local dmax = MCFPlayers.MaxDurOf(item) -- 新护具的满耐久
            worn[names[i]], wornDur[names[i]] = item, dmax > 0 and dmax or nil
        end
    else
        local item = sku.grant.item -- 真实交付物品
        local hold = MCFNet.Int(sku.maxHold, 1, 65535) -- 持有上限
        if hold and mcf_bw_count_held(rec, item) + qty > hold then return false end
        slots = Trade.Plan(rec, item, qty)
        if not slots then return false end
    end
    if worn then
-- 买的是一整套新护具：护具附魔并行表必须一起重置（旧套装的词条不能挂到新护具上）
        rec.worn, rec.wornDur, rec.wornEnch = worn, wornDur, {}
    else
        rec.slots = slots
        MCFNet.Aggregate(rec)
    end
    XPSet(d.mcfLevel, pid, level - price)
    if stockLimit then
        if not bucket then bucket = {}; d.mcfBWShopStock[islandKey] = bucket end
        bucket[skuId] = purchased + 1
    end
-- 团队附魔增效：新买的护甲 / 剑斧锄矛自动继承本边已解锁的保护、锋利
-- （买新护甲那条分支刚把 wornEnch 清空，这里必须补回来，否则本队加成"丢了"）
    local teamSide = TeamSideOf(rec.teamId)
    if teamSide ~= nil then ApplyTeamEnchants(rec, d, teamSide) end
    MCFNet.BumpInventory(rec)
    BuyLogLimited("ok:" .. pid .. ":" .. skuId, string.format("ok pid=%d sku=%s price=%d level=%d->%d",
        pid, skuId, price, level, XPInt(XPGet(d.mcfLevel, pid), 0)))
    return true
end
-- 界面提示只跟随共同结算结果。
function MCF_BW_Buy(packet)
    local rec, islandText, skuId, session = Trade.Decode(packet) -- 经校验的请求
    if not rec then return false end
    local island = MCFNet.Int(islandText, 1, 65535) -- 商店编号
    local applied = BuyApply(rec, island, skuId, session) -- 共同成交结果
    if applied then PlayShopBuySound(rec.id) else PlayVillagerSound("no", rec.id) end
    if Grid.BedWarsShop and Grid.BedWarsShop.OnBuyResult then
        MCF_Invoke(Grid.BedWarsShop.OnBuyResult, rec.id, island, skuId, applied)
    end
    return applied
end
-- params = "pid|amount|level|x|y|token"：拾取岛屿掉落物
-- -> 兑换经验（货币 mcfXP / 累计 mcfTotalXP）
-- -> **直接加等级**（level = 发送端按 config/experience.lua 的 LevelValues 算好的增量）
-- -> 收集音效
-- ★ token 幂等：多台客户端各自拾到同一颗掉落物时只会结算一次经验。
-- ★ 兼容旧 5 段载荷 "pid|amount|x|y|token"：此时 level 段按 amount 处理。
function MCF_BW_AddExp(params)
    local text = tostring(params or "")
    local pidS, amountS, levelS, xS, yS, token =
        text:match("^(%d+)|(%-?%d+%.?%d*)|(%-?%d+%.?%d*)|(%-?%d+%.?%d*)|(%-?%d+%.?%d*)|([%w_]+)$")
    if pidS == nil then
        local pid2, amt2, x2, y2, tok2 =
            text:match("^(%d+)|(%-?%d+%.?%d*)|(%-?%d+%.?%d*)|(%-?%d+%.?%d*)|([%w_]+)$")
        pidS, amountS, xS, yS, token = pid2, amt2, x2, y2, tok2
        levelS = nil
    end
    return Grid.BedWarsExp.Credit(tonumber(pidS), tonumber(amountS), tonumber(levelS),
        tonumber(xS) or 0, tonumber(yS) or 0, token)
end
-- 经验修补：拿到经验后，用经验池修复带 mending 的背包 / 护具。
-- 原版口径 1 点经验修 2 点耐久；这里只消耗 d.mcfXP 的经验点，不动等级。
local function MCF_MendingRepair(pid, amount)
    if type(MCFPlayers) ~= "table"
        or type(MCFPlayers.MaxDurOf) ~= "function"
        or type(MCFPlayers.Slot) ~= "function"
        or type(MCFPlayers.SetSlotDur) ~= "function" then return end
    if type(MCFPlayers.DurabilityDisabled) == "function"
        and MCFPlayers.DurabilityDisabled() == true then return end
    local rec = MCFNet.Canonical(pid)
    if type(rec) ~= "table" then return end
    local d = EnsureTables()
    local pool = XPInt(XPGet(d.mcfXP, pid), 0)
    if pool <= 0 then return end
    local remaining = pool
    local changed = false
    local function EnchOf(value)
        local e = value
        if type(e) == "string" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Unpack) == "function" then
            e = MCF_ENCH.Unpack(e)
        end
        return type(e) == "table" and e or nil
    end
    local total = math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 36)
    for slot = 1, total do
        local entry = MCFPlayers.Slot(pid, slot)
        if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
            local ench = EnchOf(entry.ench)
            if ench and math.floor(tonumber(ench.mending) or 0) > 0 then
                local maxDur = math.floor(tonumber(MCFPlayers.MaxDurOf(entry.item)) or 0)
                local dur = math.floor(tonumber(entry.dur) or maxDur)
                local deficit = maxDur - dur
                if maxDur > 0 and deficit > 0 and remaining > 0 then
                    local repair = math.min(deficit, remaining * 2)
                    local cost = math.ceil(repair / 2)
                    remaining = math.max(0, remaining - cost)
                    MCFPlayers.SetSlotDur(pid, slot, dur + repair)
                    changed = true
                end
            end
        end
    end
-- 护具槽使用字符串键（head / chest / legs / feet），不是 1..4。
    local armorOrder = MCFPlayers.ARMOR_SLOT_ORDER
    if type(armorOrder) == "table" and type(MCFPlayers.SetWornDur) == "function" then
        for i = 1, #armorOrder do
            local slot = armorOrder[i]
            local item = rec.worn and rec.worn[slot] or nil
            if type(item) == "string" and item ~= "" then
                local ench = EnchOf(rec.wornEnch and rec.wornEnch[slot])
                if ench and math.floor(tonumber(ench.mending) or 0) > 0 then
                    local maxDur = math.floor(tonumber(MCFPlayers.MaxDurOf(item)) or 0)
                    local dur = math.floor(tonumber(rec.wornDur and rec.wornDur[slot]) or maxDur)
                    local deficit = maxDur - dur
                    if maxDur > 0 and deficit > 0 and remaining > 0 then
                        local repair = math.min(deficit, remaining * 2)
                        local cost = math.ceil(repair / 2)
                        remaining = math.max(0, remaining - cost)
                        MCFPlayers.SetWornDur(pid, slot, dur + repair)
                        changed = true
                    end
                end
            end
        end
    end
    if remaining ~= pool then XPSet(d.mcfXP, pid, remaining) end
    if changed then MCFNet.BumpInventory(rec) end
end
-- 同一共同动作直接入账；旧事件格式由上面的接收器适配。
function Grid.BedWarsExp.Credit(pid, amount, level, x, y, token)
    if type(pid) ~= "number" or pid <= 0 or type(amount) ~= "number" or amount < 1
        or type(token) ~= "string" or token == "" then return false end
    local d = EnsureTables()
-- ★ token 幂等表要退役（同步规范 §7.8 长局）：旧实现只增不减，一局打久了
--   共同 data 里的 token 会无限膨胀（还会被整体写进存档 / 快照）。
--   现在用先进先出队列按数量封顶，淘汰最老的一批（512 个）。
    local tokens = d.mcfBWExpTokens
    if type(d.mcfBWExpTokenOrder) ~= "table" then d.mcfBWExpTokenOrder = {} end
    local order = d.mcfBWExpTokenOrder
    if tokens[token] == true then return false end
    tokens[token] = true
    order[#order + 1] = token
    if #order > 2048 then
        local keep, drop = {}, 0
        for i = 1, #order do
            if i <= 512 then
                tokens[order[i]] = nil -- 退役旧 token
                drop = drop + 1
            else
                keep[#keep + 1] = order[i]
            end
        end
        d.mcfBWExpTokenOrder = keep
        if drop > 0 and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.BedWars] exp token retired=" .. drop)
        end
    end
    XPSet(d.mcfXP, pid, XPInt(XPGet(d.mcfXP, pid), 0) + math.floor(amount))
    XPSet(d.mcfTotalXP, pid, XPInt(XPGet(d.mcfTotalXP, pid), 0) + math.floor(amount))
-- 经验修补：用刚入账的经验修一次带 mending 的装备。
    MCF_MendingRepair(pid, math.floor(amount))
    -- 等级直加：铁 +1 / 金 +10 / 钻石 +100 / 绿宝石 +200。
    -- 这里只按发送端给的 level 加，LevelGain=false 时退回"按阈值推导"的老算法。
    local cfg = (type(Grid) == "table") and Grid.ExpConfig or nil
    local directGain = (type(cfg) == "table" and cfg.LevelGain ~= false)
    local gain = math.floor(level or amount)
    if directGain and gain > 0 then
        local have = math.max(0, XPInt(XPGet(d.mcfLevel, pid), 1))
        XPSet(d.mcfLevel, pid, have + gain)
        -- 升级闪一下：E.Update 见到帧号变化就播升级音效（各端各播一次，不写本机状态）
        local f = math.floor(tonumber(d.mcfFrame) or 0)
        if f > 0 then XPSet(d.mcfLevelFlashFrame, pid, f) end
    end
-- ★ 冗余镜像：把经验同时挂到共同人物记录上（rec.expXP / expTotalXP / expLevel）。
--   data 的四张经验表按 pid 存，人物记录被重建、编号迁移或缺键时，
--   进对局的 E.OnJoinFrame -> E.Hydrate 会用这份镜像把表补回来，
--   "退出重进后经验条掉回 1 级" 因此不会再发生。
    local rec = (type(MCFNet) == "table" and type(MCFNet.Canonical) == "function")
        and MCFNet.Canonical(pid) or nil
    if type(rec) == "table" then
        rec.expXP = XPInt(XPGet(d.mcfXP, pid), 0)
        rec.expTotalXP = XPInt(XPGet(d.mcfTotalXP, pid), 0)
        rec.expLevel = XPInt(XPGet(d.mcfLevel, pid), 1)
    end
    -- 与羊毛 place / break 同一条音效通路：Grid.Sound.World -> S.PlayAt
    if type(Grid.Sound) == "table" and type(Grid.Sound.World) == "function" then
        MCF_Invoke(Grid.Sound.World, "xpCollect", x, y, 0)
    end
    return true
end
-- params = "pid|startFrame|token"：回城火药开始读条
function MCF_BW_ReturnStart(params)
    if type(Grid.BedWarsReturn) ~= "table"
        or type(Grid.BedWarsReturn.Begin) ~= "function" then
        return false
    end
    local ok, applied = MCF_Invoke(Grid.BedWarsReturn.Begin, params)
    return ok and applied == true
end
-- params = "pid|token"：回城火药被打断（退还物品）
function MCF_BW_ReturnCancel(params)
    if type(Grid.BedWarsReturn) ~= "table"
        or type(Grid.BedWarsReturn.Cancel) ~= "function" then
        return false
    end
    local ok, applied = MCF_Invoke(Grid.BedWarsReturn.Cancel, params)
    return ok and applied == true
end
-- 世界包在共同事件内按同一快照调用；购物和经验余额仍归核心包。
function mcf_enchant_draws() -- 每组档位使用已存档的 API 随机池
    local values = {}
    for i = 1, 10 do values[i] = MCFRandPool.TakeInt(1, 1000000) end
    return values
end
local function settleEnchantment(spec) -- 先验证余额和出货位置，再一次提交
    local pid, cost, token = spec.pid, spec.cost, spec.token
    local rec = MCFNet.Canonical(pid)
    if not rec or not MCFNet.Alive(pid) or tonumber(rec.worldIndex or 0) ~= (spec.dim or 0) then return false end
    local blockName = Grid.BlockSync.NameAt(spec.dim or 0, spec.col, spec.row)
    if spec.applyOnly then
-- 广播路径：收端方块视图可能慢一拍，nil = 尚未就绪，不当作不匹配
        if blockName ~= nil and blockName ~= "" and blockName ~= spec.block then return false end
    elseif blockName ~= spec.block then
        return false
    end
    local x, y = Grid.Grid.WorldFromCell(spec.col, spec.row)
    if not x or not y then return false end
    local receipts = data.mcfEnchantReceipts or {}
    data.mcfEnchantReceipts = receipts
    local applied = data.mcfEnchantDelivered
    if type(applied) ~= "table" then
        applied = {}
        data.mcfEnchantDelivered = applied
    end
    if receipts[pid] == token or applied[token] == true then return true end
    local pool = XPInt(XPGet(data.mcfXP, pid), 0)
    if cost > 0 and Grid.ExpLevelFromTotal(pool) < cost then return false end
    local function pay() -- 扣费仍使用原经验等级公式和幂等入口
        if cost == 0 then return true end
        return MCF_XP_Spend(string.format("%d|%d|%s", pid, cost, token))
    end
    local stack = spec.output
    if stack then
        local function accept(n)
            if n == stack.count and pay() then return n end
            return 0
        end
        if MCFPlayers.AddItem(pid, stack.item, stack.count, stack.dur, stack.ench, accept) == stack.count then
            MCFNet.BumpInventory(rec)
        else
            local key = "enchout_" .. token
            if not MCFItems.CanSpawn(stack.item, x, y, key, data.mcfItems) or not pay() then return false end
            if not mcf_items_spawn_shared(stack.item, stack.count, x, y, key, 0, 0, 0, 0.94, spec.dim or 0,
                stack.dur, stack.ench) then
                if cost > 0 then XPSet(data.mcfXP, pid, pool); data.mcfXPSpendTokens[token] = nil end
                return false
            end
        end
    elseif not pay() then return false end
    receipts[pid] = token
    applied[token] = true
-- token 只保留最近 256 个：旧回执退役后仍由 receipts[pid] 挡住最近一发
    local order = data.mcfEnchantDeliveredOrder
    if type(order) ~= "table" then order = {}; data.mcfEnchantDeliveredOrder = order end
    order[#order + 1] = token
    if #order > 256 then
        local drop = #order - 128
        local i
        for i = 1, drop do applied[order[i]] = nil end
        local keep = {}
        for i = drop + 1, #order do keep[#keep + 1] = order[i] end
        data.mcfEnchantDeliveredOrder = keep
    end
-- 附魔台成功音效在玩家位置；铁砧成功音效在铁砧方块所在格。
-- op 1..3 = 附魔台档位；op 0 = 铁砧合成 / 修复；其余（4..6）是取回材料，不播。
-- 音效请求发进共同事件队列，由根脚本在每个客户端各播一次。
    local op = tonumber(spec.op)
    if not spec.applyOnly and type(Grid.Api) == "table" and type(Grid.Api.SendEventLater) == "function" then
        if spec.block == "enchanting_table" and op ~= nil and op >= 1 and op <= 3 then
            MCF_Invoke(Grid.Api.SendEventLater, "MCF_EnchantSuccess",
                tostring(pid), MCF_Target("_mcf"))
        elseif spec.block == "anvil" and op == 0 then
            local packet = string.format("%d|%d|%d",
                math.floor(tonumber(spec.dim) or 0), spec.col, spec.row)
            MCF_Invoke(Grid.Api.SendEventLater, "MCF_AnvilSuccess",
                packet, MCF_Target("_mcf"))
        end
    end
    return true
end
function mcf_enchant_checkout(spec) -- 世界事务的核心侧入口
    if type(spec) ~= "table" or type(spec.token) ~= "string" or not spec.token:match("^[%w_]+$")
        or not MCFNet.Int(spec.pid, 1, 159999) or not MCFNet.Int(spec.cost, 0, 1000)
        or not MCFNet.Int(spec.col, 0, 1000000) or not MCFNet.Int(spec.row, 0, 1000000)
        or (spec.op ~= nil and not MCFNet.Int(spec.op, 0, 6))
        or (spec.block ~= "enchanting_table" and spec.block ~= "anvil") then return false end
    return MCFNet.SharedCall(settleEnchantment, spec)
end
-- 世界包广播的结算结果：各端按同一份绝对值写入共同 data
function mcf_enchant_deliver(spec)
    if type(spec) ~= "table" or not MCFNet.Int(spec.pid, 1, 159999)
        or not MCFNet.Int(spec.dim, 0, 255) or not MCFNet.Int(spec.cost, 0, 1000)
        or not MCFNet.Int(spec.col, 0, 1000000) or not MCFNet.Int(spec.row, 0, 1000000)
        or (spec.op ~= nil and not MCFNet.Int(spec.op, 0, 6))
        or (spec.block ~= "enchanting_table" and spec.block ~= "anvil") then return false end
    local token = spec.token
    if type(token) ~= "string" or #token < 1 or #token > 64 or not token:match("^[%w_]+$") then return false end
    local stack = spec.output
    if type(stack) ~= "table" or type(stack.item) ~= "string"
        or #stack.item < 1 or #stack.item > 64 or stack.item:find("[%c|]")
        or not MCFNet.Int(stack.count, 1, 999) then return false end
    if stack.dur ~= nil and not MCFNet.Int(stack.dur, 0, 1000000) then return false end
    if stack.ench ~= nil then
        if type(stack.ench) ~= "string" or #stack.ench > 240 or stack.ench:find("[^%w_+:]") then return false end
    end
    spec.applyOnly = true
    return MCFNet.SharedCall(settleEnchantment, spec)
end
-- 本机打开台面时采样已确认维度，仅写入将要发送的意图。
function mcf_enchant_player_dim(pid)
    local rec = MCFNet.Canonical(pid)
    return rec and rec.worldIndex or 0
end
-- 书架只查指定维度的共同方块，跳过本机视口和放置预测。
function mcf_enchant_shelves(dim, col, row, radius, cap)
    local n = 0
    for dc = -radius, radius do
        for dr = -radius, radius do
            if (dc ~= 0 or dr ~= 0) and Grid.BlockSync.NameAt(dim, col + dc, row + dr) == "bookshelf" then
                n = n + 1
                if n >= cap then return cap end
            end
        end
    end
    return n
end
-- 世界包脱离拆除回调栈后提交确定性掉落。
function mcf_enchant_drop_contents(job)
    local x, y = Grid.Grid.WorldFromCell(job.col, job.row)
    if not x or not y then return false end
    local stack = job.stack
    local state = data.mcfItems
    if state and ((state.byKey and state.byKey[job.token]) or (state.retiredKeys and state.retiredKeys[job.token])) then return true end
    return mcf_items_spawn_shared(stack.item, stack.count, x, y, job.token, 0, 0, 0, 0.94,
        job.dim, stack.dur, stack.ench) == true
end
