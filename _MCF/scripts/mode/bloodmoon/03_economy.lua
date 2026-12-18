-- scripts/mode/bloodmoon/03_economy.lua —— 夜烬货币 / 击杀结算 / 补给站购买
-- 货币只写 data.mcfBloodmoon.gold（确定性同步）；购买动作走事件（房主结算）：
--   非房主点购买 → SendEventLater("MCF_BmBuy", "shopId|pid") → 各端 OnBuyEvent 写同一份 data。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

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
    if st == nil or def == nil then return 0 end
    local levels = st.levels or {}
    return tonumber(levels[def.id]) or 0
end

-- 某商品的下一档价格（每级涨价 25%）
function B.ShopPrice(st, def)
    if def == nil then return 0 end
    local lv = B.ShopLevel(st, def)
    local base = tonumber(def.cost) or 0
    local price = base * (1 + lv * 0.25)
    return math.floor(price + 0.5)
end

-- 团队强化累计值：effect 名 → 总加成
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

-- 统一的购买结算（确定性：所有端都会收到同一事件并执行）
function B.ApplyBuy(shopId, buyerPid)
    local st = B.Shared(false)
    if st == nil or st.finished then return false end
    local def = B.ShopItem(shopId)
    if def == nil then return false end
    local lv = B.ShopLevel(st, def)
    local maxLv = tonumber(def.max_level) or 1
    if lv >= maxLv then return false end
    local price = B.ShopPrice(st, def)
    if (tonumber(st.gold) or 0) < price then return false end
    st.gold = (tonumber(st.gold) or 0) - price
    st.levels = st.levels or {}
    st.levels[def.id] = lv + 1
    st.lastBuyPid = buyerPid
    B.Log("buy " .. tostring(shopId) .. " lv=" .. tostring(lv + 1) .. " left gold=" .. tostring(st.gold))
    return true
end

-- 本机请求购买：房主直接结算，其他人发共同事件
function B.RequestBuy(shopId)
    local def = B.ShopItem(shopId)
    if def == nil then return false end
    local st = B.Shared(false)
    if st == nil or st.finished then return false end
    local pid = 0
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok and type(v) == "number" then pid = math.floor(v) end
    end
    if B.IsAuthority() then
        return B.ApplyBuy(shopId, pid)
    end
    local packet = tostring(shopId) .. "|" .. tostring(pid)
    if type(Grid.Api) == "table" and type(Grid.Api.SendEventLater) == "function" then
        Grid.Api.SendEventLater("MCF_BmBuy", packet, MCF_Target("_mcf"))
    end
    return true
end

-- 共同事件入口（根 script.lua 的 MCF_BmBuy 转发到这里）
function B.OnBuyEvent(params)
    local shopId, pid = string.match(tostring(params or ""), "^([^|]+)|?(%d*)$")
    if shopId == nil or shopId == "" then return false end
    return B.ApplyBuy(shopId, tonumber(pid) or 0)
end

-- 击杀扫描：把 bm_ 怪物死亡转成夜烬奖励（只在结算端写，避免各端重复加钱）
function B.ScanKills(frame)
    if not B.IsAuthority() then return end
    local st = B.Shared(false)
    if st == nil then return end
    if type(MCFMob) ~= "table" or type(MCFMob.ListAlive) ~= "function" then return end
    local ok, all = pcall(function()
        local box = data.mcfMobs
        if type(box) ~= "table" or type(box.list) ~= "table" then return {} end
        local out = {}
        for _, rec in pairs(box.list) do out[#out + 1] = rec end
        return out
    end)
    if not ok or type(all) ~= "table" then return end
    local cfg = B.Config()
    local zc = cfg.Zombie or {}
    local gc = cfg.Golem or {}
    local bc = cfg.Boss or {}
    local rewardMul = tonumber(B.DiffMul().reward) or 1
    for i = 1, #all do
        local rec = all[i]
        if type(rec) == "table" and type(rec.tag) == "string"
            and string.sub(rec.tag, 1, 3) == "bm_"
            and rec.alive == false and rec.bmScored ~= true then
            rec.bmScored = true
            local gold = tonumber(zc.goldDrop) or 2
            if rec.tag == "bm_golem" then gold = tonumber(gc.goldDrop) or 8 end
            if rec.tag == "bm_boss" then gold = tonumber(bc.goldDrop) or 60 end
            gold = math.floor(gold * rewardMul + 0.5)
            st.kills = (tonumber(st.kills) or 0) + 1
            B.AddGold(gold)
            if rec.tag == "bm_boss" then
                st.boss = nil
                st.bossId = nil
                B.Log("boss defeated")
            end
        end
    end
end

-- 商店 UI 数据（本机面板读取）
function B.ShopOptions()
    local st = B.Shared(false)
    local cfg = B.Config()
    local out = {}
    for i = 1, #(cfg.Shop or {}) do
        local def = cfg.Shop[i]
        local lv = B.ShopLevel(st, def)
        local maxLv = tonumber(def.max_level) or 1
        out[i] = {
            id = def.id, name_key = def.name_key, desc_key = def.desc_key,
            level = lv, max_level = maxLv, price = B.ShopPrice(st, def),
            sold_out = lv >= maxLv, affordable = (tonumber(st and st.gold) or 0) >= B.ShopPrice(st, def),
        }
    end
    return out
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_economy"] = true
return B