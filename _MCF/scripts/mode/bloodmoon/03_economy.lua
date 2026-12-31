-- scripts/mode/bloodmoon/03_economy.lua —— 夜烬货币 / 击杀结算 / 补给站购买 / 增益下发
-- 货币、等级只写 data.mcfBloodmoon（确定性同步）；购买/回血/复活都走共同事件，
-- 发起者与房主都不本地直改，保证各端在同一事件里写入同一结果。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local function Text(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local got = MCF_Language.GetOr(key, nil)
        if type(got) == "string" and got ~= "" then return got end
    end
    return fallback or key
end
B.Text = Text
function B.NotifyRaw(text, toastKey)
    if type(MCF_DuiToast) == "function" then
        pcall(MCF_DuiToast, toastKey or "mcf_bm_msg", "mcf_bm_msg", tostring(text), 1.6)
    elseif type(Toast) == "function" then
        pcall(Toast, toastKey or "mcf_bm_msg", tostring(text))
    end
end
function B.NotifyText(key, fallback, toastKey)
    B.NotifyRaw(Text(key, fallback), toastKey or key)
end
function B.GetGold()
    local st = B.Shared(false)
    return (st ~= nil and tonumber(st.gold)) or 0
end
function B.AddGold(n)
    local st = B.Shared(false)
    if st == nil then return 0 end
    local cfg = B.Config()
    local maxG = tonumber((cfg.Economy or {}).MaxGold) or 9999
    local v = (tonumber(st.gold) or 0) + math.floor(tonumber(n) or 0)
    if v < 0 then v = 0 end
    if v > maxG then v = maxG end
    st.gold = v
    return v
end
-- 商品配置查找
function B.ShopItem(shopId)
    local cfg = B.Config()
    for i = 1, #(cfg.Shop or {}) do
        if cfg.Shop[i].id == shopId then return cfg.Shop[i], i end
    end
    return nil
end
-- 某商品的当前等级 / 是否已拥有（一次性物品只能买一次）
function B.ShopLevel(st, def)
    if st == nil or def == nil or not def.max_level then return 0 end
    local levels = st.levels or {}
    return tonumber(levels[def.id]) or 0
end
-- 某商品的下一档价格（按配置递增）
function B.ShopPrice(st, def)
    if def == nil then return 0 end
    local lv = B.ShopLevel(st, def)
    local base = tonumber(def.cost) or 0
    local price = base * (1 + lv * B.Config().Economy.PriceStep) -- 当前档位价格
    return math.floor(price + 0.5)
end
-- 团队强化累计值：effect 名 → 总加成（血月局内共用一份等级）
-- 商品引用的物品是否真实存在（方块 / 已注册物品 / 物品配置表）
local function ItemExists(item)
    if type(item) ~= "string" or item == "" then return false end
    if type(Blocks) == "table" and type(Blocks.byName) == "table" and Blocks.byName[item] ~= nil then return true end
    if type(MCFItems) == "table" then
        if type(MCFItems.items) == "table" and MCFItems.items[item] ~= nil then return true end
        local cfg = MCFItems.Config
        if type(cfg) == "table" and type(cfg.Items) == "table" and cfg.Items[item] ~= nil then return true end
    end
    return false
end
B.ItemExists = ItemExists
-- 商品一次性入包条目清单：普通物品商品 = { { item, count } }；套装商品返回包内清单
local function ArmorSlotOf(item)
    local def = (type(MCFItems) == "table" and type(MCFItems.items) == "table") and MCFItems.items[item] or nil
    local a = type(def) == "table" and def.armor or nil
    if a == nil and type(MCFItems) == "table" and type(MCFItems.Config) == "table" and type(MCFItems.Config.Items) == "table" then
        local c = MCFItems.Config.Items[item]
        if type(c) == "table" then a = c.armor end
    end
    if a == "head" or a == "chest" or a == "legs" or a == "feet" then return a end
    local names = { iron_helmet = "head", diamond_helmet = "head", golden_helmet = "head",
        iron_chestplate = "chest", diamond_chestplate = "chest",
        iron_leggings = "legs", diamond_leggings = "legs",
        iron_boots = "feet", diamond_boots = "feet" }
    return names[item]
end
local function PackItemsOf(def)
    if type(def) ~= "table" then return nil end
    if type(def.gear_pack) == "table" then
        local out = {}
        for i = 1, #def.gear_pack do
            local name = def.gear_pack[i]
            if ItemExists(name) then out[#out + 1] = { item = name, count = 1 } end
        end
        return #out > 0 and out or nil
    end
    if type(def.item) == "string" and def.item ~= "" then
        if not ItemExists(def.item) then return nil end
        return { { item = def.item, count = math.max(1, math.floor(tonumber(def.count) or 1)) } }
    end
    return nil
end
B.PackItemsOf = PackItemsOf
function B.BuffValue(effect)
    local st = B.Shared(false)
    if st == nil then return 0 end
    local cfg = B.Config()
    local total = 0
    for i = 1, #(cfg.Shop or {}) do
        local def = cfg.Shop[i]
        if def.effect == effect then
            total = total + (B.ShopLevel(st, def) * (tonumber(def.value) or 0))
        end
    end
    return total
end
-- 把近战/移速/等待黎明标记推给人物脚本（_MCF_actors 与 _MCF 的 data 隔离）
function B.PushBuffs(clear)
    local melee, speed, hold, armor, tough = 0, 0, 0, 0, 0
    local regen, dmgRes, blastRes, kbRes, arrowDmg = 0, 0, 0, 0, 0
    local st = B.Shared(false)
    if clear ~= true and st ~= nil then
        melee = B.BuffValue("melee_dmg")
        speed = B.BuffValue("move_speed")
        armor = B.BuffValue("armor")
        tough = B.BuffValue("toughness")
        regen = B.BuffValue("regen_hp")
        dmgRes = B.BuffValue("damage_resist")
        blastRes = B.BuffValue("blast_resist")
        kbRes = B.BuffValue("kb_resist")
        arrowDmg = B.BuffValue("arrow_dmg")
        if st.finished ~= true then hold = 1 end
    end
    if type(MCF_CallScript) ~= "function" then return false end
    local ok = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_bloodmoon_buffs", { melee, speed, hold, armor, tough, regen, dmgRes, blastRes, kbRes, arrowDmg }, nil)
    return ok == true
end
-- 同队阵亡队友：按玩家 id 升序取第一个（保证所有端选到同一人）
function B.FirstDeadAlly(buyerPid)
    local players = (type(data) == "table") and data.mcfPlayers or nil
    local byId = players and players.byId or nil
    if type(byId) ~= "table" then return nil end
    local buyer = B.PlayerRecord(buyerPid)
    local buyerTeam = buyer and tonumber(buyer.teamId) or nil
    local st = B.Shared(false)
    local versus = st ~= nil and st.formation == "versus"
    local ids = {}
    for key, rec in pairs(byId) do
        if type(rec) == "table" then
            local id = tonumber(rec.id) or tonumber(key) or 0
            ids[#ids + 1] = { id = id, rec = rec }
        end
    end
    table.sort(ids, function(a, b) return a.id < b.id end)
    for i = 1, #ids do
        local rec = ids[i].rec
        local v = type(rec.vitals) == "table" and rec.vitals or nil
        local dead = v ~= nil and v.dead == true
        if dead and rec.isTestDummy ~= true and rec.retired ~= true and rec.online ~= false then
            local teamOk = true
            if versus then teamOk = buyerTeam ~= nil and tonumber(rec.teamId) == buyerTeam end
            if teamOk then return ids[i].id end
        end
    end
    return nil
end
-- 购买前置检查：nil = 可购买；否则返回原因键（UI 与事件结算共用同一套规则）
function B.PurchaseBlockReason(shopId, buyerPid)
    local st = B.Shared(false)
    if st == nil or st.finished == true then return "finished" end
    local def = B.ShopItem(shopId)
    if def == nil then return "item" end
    local buyer=B.PlayerRecord(buyerPid) -- 共同玩家记录
    if not buyer or buyer.online~=true or buyer.retired or buyer.isTestDummy or (TEAM_OBS and buyer.teamId==TEAM_OBS) then return "no_player" end
    local v=buyer.vitals -- 当前生命
    if buyer.dead or (v and (v.dead or (v.hp or 1)<=0)) then return "dead" end
    if def.effect=="heal_full" and (not v or (v.hp or 0)>=(v.hpMax or 20)) then return "healthy" end
    if (st.cooldowns and st.cooldowns[shopId] or 0)>(data.mcfFrame or 0) then return "cooldown" end
    local packItems = PackItemsOf(def)
    if packItems ~= nil then
        local capacity = (type(mcf_bw_free_capacity) == "function")
        for i = 1, #packItems do
            local p = packItems[i]
            if capacity and def.gear_pack == nil then
                local okCap, free = pcall(mcf_bw_free_capacity, buyer, p.item)
                if okCap and tonumber(free) ~= nil and tonumber(free) < p.count then return "full" end
            end
        end
        if def.gear_pack ~= nil and capacity then
            -- 套装直接穿戴到身上空位 / 替换同槽护具；需要退回旧护具的槽数不能超过背包空位
            local emptySlots, needSwap = 0, 0
            if capacity ~= nil then
                for s = 1, 36 do
                    local recSlots = buyer.slots
                    if type(recSlots) == "table" and recSlots[s] == nil then emptySlots = emptySlots + 1 end
                end
            end
            local worn = type(buyer.worn) == "table" and buyer.worn or {}
            for i = 1, #packItems do
                local slot = ArmorSlotOf(packItems[i].item)
                if slot ~= nil and type(worn[slot]) == "string" and worn[slot] ~= "" and worn[slot] ~= packItems[i].item then
                    needSwap = needSwap + 1
                end
            end
            if needSwap > emptySlots then return "full" end
        end
    end
    local lv = B.ShopLevel(st, def)
    local maxLv = tonumber(def.max_level) or 1
    if lv >= maxLv then return "max" end
    local price = B.ShopPrice(st, def)
    if (tonumber(st.gold) or 0) < price then return "gold" end
    if def.effect == "revive_ally" and B.FirstDeadAlly(buyerPid) == nil then return "no_ally" end
    return nil
end
local function NotifyBlock(reason)
    local map = {
        full={"bm_full","Bag full"},healthy={"bm_healthy","Full health"},cooldown={"bm_cooldown","Cooling down"},
        no_player={"bm_msg_no_player","Unavailable"},dead={"bm_msg_dead","Down"},empty={"bm_empty","No targets"},
        finished = { "bm_msg_finished", "The match has ended" },
        max = { "bm_msg_max_level", "Already at max level" },
        gold = { "bm_msg_no_gold", "Not enough Embers" },
        no_ally = { "bm_msg_no_ally", "No fallen teammate to revive" },
        item = { "bm_shop_bad_item", "商品不可用" },
    }
    local m = map[reason] or map.item
    B.NotifyText(m[1], m[2], "bm_msg_buy_fail")
end
B.NotifyBlock = NotifyBlock
-- 余烬爆弹：以购买者为中心，在交易内依次结算同维度的近敌伤害
local function ApplyEmberStrike(buyerPid, def)
    local buyer = B.PlayerRecord(buyerPid)
    local bx, by = buyer and tonumber(buyer.x), buyer and tonumber(buyer.y)
    if bx == nil or by == nil then return 0 end
    local list = data.mcfMobs and data.mcfMobs.list
    if type(list) ~= "table" or type(MCFMob) ~= "table"
        or type(MCFMob.ApplyHit) ~= "function" then return 0 end
    local cfg = B.Config()
    local ecfg = cfg.EmberStrike or {}
    local radius = math.max(1, tonumber(ecfg.Radius) or 12) * B.Unit()
    local maxN = math.max(1, math.floor(tonumber(ecfg.MaxTargets) or 8))
    local dmg = math.max(1, math.floor(tonumber(def.value) or 40))
    local hits = {}
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.alive ~= false and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_" and (rec.dim or 0)==(buyer.worldIndex or 0) then
            local mx, my = tonumber(rec.x), tonumber(rec.y)
            if mx ~= nil and my ~= nil then
                local dx, dy = mx - bx, my - by
                local d2 = dx * dx + dy * dy
                if d2 <= radius * radius then
                    hits[#hits + 1] = {
                        id = id, num = tonumber(id) or 0,
                        d2 = d2, dir = (dx >= 0) and 1 or -1,
                    }
                end
            end
        end
    end
    table.sort(hits, function(a, b)
        if a.d2 ~= b.d2 then return a.d2 < b.d2 end
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.id) < tostring(b.id)
    end)
    local n = 0
    for i = 1, math.min(#hits, maxN) do
        if MCFMob.ApplyHit(hits[i].id, dmg, hits[i].dir, false) == true then n = n + 1 end
    end
    return n
end
-- 统一的购买结算（确定性：所有端都会收到同一事件并执行）
-- 发放全包后递增共同背包修订号，交由既有投影逻辑刷新快捷栏。
local function MaxDurOfItem(item)
    if type(MCFPlayers) == "table" and type(MCFPlayers.MaxDurOf) == "function" then
        local ok, d = pcall(MCFPlayers.MaxDurOf, item)
        if ok and tonumber(d) ~= nil then return tonumber(d) end
    end
    return 0
end
-- 单件入包并写满耐久（与现有 Supply 同样走共同 SharedCall 原子入账）
local function GiveOne(pid, item, count, rec)
    local function Accept(n) return n == count and n or 0 end
    local n, changed
    if type(MCFNet) == "table" and type(MCFNet.SharedCall) == "function" then
        n, changed = MCFNet.SharedCall(MCFPlayers.AddItem, pid, item, count, nil, nil, Accept)
    else
        n, changed = MCFPlayers.AddItem(pid, item, count, nil, nil, Accept)
    end
    n = tonumber(n) or 0
    if n ~= count then return false end
    local maxDur = MaxDurOfItem(item)
    if maxDur > 0 and type(MCFPlayers.SetSlotDur) == "function" and type(changed) == "table" then
        for i = 1, #changed do
            MCF_Invoke(MCFPlayers.SetSlotDur, pid, changed[i], maxDur)
        end
    end
    return true
end
local function Supply(pid, def)
    if not MCFPlayers or not MCFPlayers.AddItem then return false end
    local rec = B.PlayerRecord(pid)
    if type(rec) ~= "table" then return false end
    local items = PackItemsOf(def)
    if items == nil then return false end
    if type(def.gear_pack) ~= "table" then
        for i = 1, #items do
            if not GiveOne(pid, items[i].item, items[i].count, rec) then return false end
        end
    else
        -- 护具套装：直接穿到对应护具槽，换下的旧护具放回背包（容量已在预检确认）
        local wornBefore = {}
        if type(rec.worn) == "table" then
            for k, v in pairs(rec.worn) do wornBefore[k] = v end
        end
        for i = 1, #items do
            local slot = ArmorSlotOf(items[i].item)
            if slot ~= nil and type(MCFPlayers.SetWorn) == "function" then
                local old = wornBefore[slot]
                if type(old) ~= "string" or old == items[i].item then
                    MCF_Invoke(MCFPlayers.SetWorn, pid, slot, items[i].item, MaxDurOfItem(items[i].item), nil)
                else
                    -- 先腾出旧护具再写入新护具：旧护具进包，失败回滚不吞件
                    local placed = GiveOne(pid, old, 1, rec)
                    if placed then
                        MCF_Invoke(MCFPlayers.SetWorn, pid, slot, items[i].item, MaxDurOfItem(items[i].item), nil)
                    end
                end
            else
                GiveOne(pid, items[i].item, items[i].count, rec)
            end
        end
    end
    if type(rec.slots) == "table" and type(MCFPlayers) == "table" and type(MCFPlayers.Aggregate) == "function" then
        pcall(MCFPlayers.Aggregate, rec)
    end
    if type(MCFNet) == "table" and type(MCFNet.BumpInventory) == "function" then
        MCFNet.BumpInventory(rec)
    end
    return true
end
-- 在 buyer 周围对血月怪物执行范围伤害（供 ember_strike / mega_strike 共用）
local function ApplyRadiusDamage(buyerPid, def, radiusCells, maxTargets, dmg)
    local buyer = B.PlayerRecord(buyerPid)
    local bx, by = buyer and tonumber(buyer.x), buyer and tonumber(buyer.y)
    if bx == nil or by == nil then return 0 end
    local list = data.mcfMobs and data.mcfMobs.list
    if type(list) ~= "table" or type(MCFMob) ~= "table"
        or type(MCFMob.ApplyHit) ~= "function" then return 0 end
    local radius = math.max(1, tonumber(radiusCells) or 10) * B.Unit()
    local maxN = math.max(1, math.floor(tonumber(maxTargets) or 6))
    local hits = {}
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.alive ~= false and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_" and (rec.dim or 0) == (buyer.worldIndex or 0) then
            local mx, my = tonumber(rec.x), tonumber(rec.y)
            if mx ~= nil and my ~= nil then
                local dx, dy = mx - bx, my - by
                local d2 = dx * dx + dy * dy
                if d2 <= radius * radius then
                    hits[#hits + 1] = { id = id, num = tonumber(id) or 0, d2 = d2, dir = (dx >= 0) and 1 or -1 }
                end
            end
        end
    end
    table.sort(hits, function(a, b)
        if a.d2 ~= b.d2 then return a.d2 < b.d2 end
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.id) < tostring(b.id)
    end)
    local n = 0
    for i = 1, math.min(#hits, maxN) do
        if MCFMob.ApplyHit(hits[i].id, math.floor(tonumber(dmg) or 40), hits[i].dir, false) == true then n = n + 1 end
    end
    return n
end
-- 寒霜冻结：范围内血月怪物减速一段时间（共享字段 bmSlowUntil / bmSlowMul，各端确定性一致）
local function ApplyFrostSlow(buyerPid, def)
    local buyer = B.PlayerRecord(buyerPid)
    local bx, by = buyer and tonumber(buyer.x), buyer and tonumber(buyer.y)
    if bx == nil or by == nil then return 0 end
    local list = data.mcfMobs and data.mcfMobs.list
    if type(list) ~= "table" then return 0 end
    local cfg = B.Config()
    local fc = type(cfg.FrostNova) == "table" and cfg.FrostNova or {}
    local radius = math.max(1, tonumber(fc.Radius) or 14) * B.Unit()
    local sec = math.max(1, tonumber(def.seconds) or tonumber(def.value) or 5)
    local untilFrame = (tonumber(data.mcfFrame) or 0) + math.floor(sec * B.FPS)
    local n = 0
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.alive ~= false and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_" and (rec.dim or 0) == (buyer.worldIndex or 0) then
            local mx, my = tonumber(rec.x), tonumber(rec.y)
            if mx ~= nil and my ~= nil then
                local dx, dy = mx - bx, my - by
                if dx * dx + dy * dy <= radius * radius then
                    rec.bmSlowUntil = math.max(tonumber(rec.bmSlowUntil) or 0, untilFrame)
                    n = n + 1
                end
            end
        end
    end
    return n
end
-- 全队治疗：对所有在线未死亡玩家执行与 heal_full 相同的 MCF_BmHeal 共同治疗
local function ApplyTeamHeal(buyerPid)
    local players = type(data) == "table" and data.mcfPlayers or nil
    local byId = players and players.byId or nil
    local ids = {}
    for key, rec in pairs(byId or {}) do
        if type(rec) == "table" and rec.isTestDummy ~= true and rec.retired ~= true and rec.online ~= false then
            local v = rec.vitals
            if not (v and v.dead == true) then ids[#ids + 1] = tonumber(rec.id) or tonumber(key) end
        end
    end
    table.sort(ids, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
    local n = 0
    for i = 1, #ids do
        local pid = ids[i]
        if type(MCF_BmHeal) == "function" and MCF_BmHeal(tostring(pid)) then n = n + 1 end
    end
    return n
end
-- 共同购买事件先交付再扣款。
function B.ApplyBuy(shopId, buyerPid)
    local buyer = tonumber(buyerPid) or 0
    local reason = B.PurchaseBlockReason(shopId, buyer)
    if reason ~= nil then
        if buyer == B.LocalPid() then NotifyBlock(reason) end
        return false
    end
    local st = B.Shared(false)
    local def = B.ShopItem(shopId)
    local lv = B.ShopLevel(st, def)
    local price = B.ShopPrice(st, def)
    local fail=nil -- 本次交易的拒绝理由
    if PackItemsOf(def) ~= nil then
        if not Supply(buyer,def) then fail="full" end
    elseif def.effect=="heal_full" then
        if not MCF_BmHeal or not MCF_BmHeal(tostring(buyer)) then fail="healthy" end
    elseif def.effect=="revive_ally" then
        local pid=B.FirstDeadAlly(buyer) -- 顺序确定的阵亡队友
        local v=pid and B.PlayerRecord(pid).vitals -- 当前复活序号
        if not v or not MCF_BmDawnRevive or not MCF_BmDawnRevive(string.format("%d|%d",pid,(v.reviveSeq or 0)+1)) then fail="no_ally" end
    elseif def.effect=="ember_strike" then
        if ApplyEmberStrike(buyer,def)==0 then fail="empty" end
    elseif def.effect=="mega_strike" then
        local mc = type(B.Config().MegaStrike) == "table" and B.Config().MegaStrike or {}
        if ApplyRadiusDamage(buyer, def, mc.Radius, mc.MaxTargets, def.value or 90) == 0 then fail="empty" end
    elseif def.effect=="frost_slow" then
        if ApplyFrostSlow(buyer, def) == 0 then fail="empty" end
    elseif def.effect=="team_heal" then
        if ApplyTeamHeal(buyer) == 0 then fail="empty" end
    end
    if fail then
        if buyer==B.LocalPid() then NotifyBlock(fail) end
        return false
    end
    st.gold=st.gold-price
    st.levels=st.levels or {}
    if def.max_level then st.levels[def.id]=lv+1 end
    if def.cooldown then
        st.cooldowns=st.cooldowns or {}
        st.cooldowns[shopId]=(data.mcfFrame or 0)+math.floor(def.cooldown*B.FPS)
    end
    st.lastBuyPid=buyer
    if def.kind == "buff" then B.PushBuffs() end
    if buyer == B.LocalPid() then
        local name = Text(def.name_key, def.id)
        local fmt = Text("bm_msg_buy_ok", "Purchased: %s")
        B.NotifyRaw(string.format(fmt, name), "bm_msg_buy_ok")
    end
    B.Log("buy " .. tostring(shopId) .. " lv=" .. tostring(lv + 1) .. " left gold=" .. tostring(st.gold))
    return true
end
-- 本机请求购买：先做本地预检，再发共同事件（房主也走事件，不能本地直改）
function B.RequestBuy(shopId)
    local buyerPid = B.LocalPid()
    local reason = B.PurchaseBlockReason(shopId, buyerPid)
    if reason ~= nil then
        NotifyBlock(reason)
        return false
    end
    local packet = tostring(shopId) .. "|" .. tostring(buyerPid)
    return B.SendCommon("MCF_BmBuy", packet)
end
-- 共同事件入口（根 script.lua 的 MCF_BmBuy 转发到这里）
function B.OnBuyEvent(params)
    local shopId, pid = string.match(tostring(params or ""), "^([^|]+)|?(%d*)$")
    if shopId == nil or shopId == "" then return false end
    return B.ApplyBuy(shopId, tonumber(pid) or 0)
end
-- 夜烬综合收益倍率：难度收益倍率叠加夜烬猎手团队增益
function B.EconomyGoldMul()
    local reward = tonumber(B.DiffMul().reward) or 1
    local gain = tonumber(B.BuffValue("ember_gain")) or 0
    local mul = reward * (1 + gain)
    return mul > 0 and mul or 0
end
-- 击杀扫描：各端按 id 排序做同一份确定性结算，不再只由主机加钱
function B.ScanKills(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true then return end
    local box = type(data) == "table" and data.mcfMobs or nil
    local list = type(box) == "table" and box.list or nil
    if type(list) ~= "table" then return end
    local ids = {}
    for id, rec in pairs(list) do
        if type(rec) == "table" and
            (rec.bmWaveMob == true or (type(rec.tag) == "string" and string.sub(rec.tag, 1, 3) == "bm_"))
            and rec.alive == false and rec.poof ~= true and rec.bmScored ~= true then
            ids[#ids + 1] = { id = id, num = tonumber(id) or 0 }
        end
    end
    if #ids == 0 then return end
    table.sort(ids, function(a, b)
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.id) < tostring(b.id)
    end)
    local cfg = B.Config()
    local zc = cfg.Zombie or {}
    local bc = cfg.Boss or {}
    local rewardMul = B.EconomyGoldMul()
    for i = 1, #ids do
        local rec = list[ids[i].id]
        if type(rec) == "table" and rec.alive == false and rec.bmScored ~= true then
            rec.bmScored = true
            local gold = tonumber(zc.goldDrop) or 2
            local vSpec = rec.bmWaveMob == true and type(cfg.VanillaMobMap) == "table" and cfg.VanillaMobMap[rec.bmWaveKind] or nil
            local spec = vSpec or cfg[cfg.Roster[rec.bmTag or rec.tag] or "Zombie"] or {}
            gold=spec.goldDrop or gold
            if rec.tag == "bm_boss" then gold = tonumber(bc.goldDrop) or 60 end
            gold = math.floor(gold * rewardMul + 0.5)
            st.kills = (tonumber(st.kills) or 0) + 1
            st.nightKills = (tonumber(st.nightKills) or 0) + 1
            B.AddGold(gold)
            if rec.tag == "bm_boss" then
                st.boss = nil
                st.bossId = nil
                B.Log("boss defeated")
            end
        end
    end
    local milestones = (type(cfg.Economy) == "table") and cfg.Economy.KillMilestones or nil
    if type(milestones) == "table" then
        st.milestoneDone = type(st.milestoneDone) == "table" and st.milestoneDone or {}
        local nightKills = tonumber(st.nightKills) or 0
        for i = 1, #milestones do
            local m = milestones[i]
            local need = type(m) == "table" and math.floor(tonumber(m.kills) or 0) or 0
            if need > 0 and st.milestoneDone[i] ~= true and nightKills >= need then
                st.milestoneDone[i] = true
                local bonusG = math.floor((tonumber(m.bonus) or 0) * rewardMul + 0.5)
                if bonusG > 0 then
                    B.AddGold(bonusG)
                    local mFmt = Text("bm_milestone_toast", "Night hunt milestone: %d kills! Team Embers +%d")
                    B.NotifyRaw(string.format(mFmt, need, bonusG), "bm_milestone_toast")
                    B.Log("kill milestone nightKills=" .. tostring(need) .. " gold=" .. tostring(bonusG))
                end
            end
        end
    end
end
-- 商店 UI 数据（本机面板读取）
function B.ShopOptions()
    local st = B.Shared(false)
    local cfg = B.Config()
    local out = {}
    local buyer = B.LocalPid()
    for i = 1, #(cfg.Shop or {}) do
        local def = cfg.Shop[i]
        local lv = B.ShopLevel(st, def)
        local maxLv = tonumber(def.max_level) or 1
        local reason = B.PurchaseBlockReason(def.id, buyer)
        out[i] = {
            id = def.id, name_key = def.name_key, desc_key = def.desc_key,
            effect=def.effect,kind=def.kind,count=def.count,item=def.item,icon=def.icon,
            cooldown=math.max(0,math.ceil(((st.cooldowns and st.cooldowns[def.id] or 0)-(data.mcfFrame or 0))/B.FPS)),
            level = lv, max_level = maxLv, price = B.ShopPrice(st, def),
            sold_out = def.max_level~=nil and lv>=maxLv,
            affordable = (tonumber(st and st.gold) or 0) >= B.ShopPrice(st, def),
            blocked = reason ~= nil,
            reason = reason,
        }
    end
    return out
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_economy"] = true
return B
