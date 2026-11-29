-- player/deathfeed.lua —— 玩家死亡全端播报（走 DUI 提示通道）
-- 死亡结算（vitals/02_survival 的 MarkDead）把死因 / 凶手 / 凶器写进共同记录，
-- 这里每帧读共同 data 在本端弹 DUI 提示，不写任何网络事件（与拆床字幕同款范式）。
-- 入口与死者本机的死因提示同款（MCF_DynamicUI_Show，UTF-8 直传）：
-- 按死者编号命名弹条，不同玩家的死亡各占一行堆叠，同一玩家重复死亡覆盖旧行。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local DF = {}
P.DeathFeed = DF
local ROW_SECONDS = 5.0
local FEED_PREFIX = "MCF_DeathFeed_"
-- 只播"新鲜"死亡：重进对局 / 中途加入时不回放旧账（2 秒窗口）
local FRESH_FRAMES = 50
local watermarks = {}  -- [tostring(pid)] = 已播报过的 deathFrame

local function DeathLang()  -- Chinese / Russian / English（actions_sync 的 DeathLang 同款判定）
    if type(MCF_Language) == "table" then
        local cur = MCF_Language.current
        if cur == "Russian" or cur == "Chinese" or cur == "English" then return cur end
    end
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.IsChinese) == "function"
        and Grid.Utils.IsChinese() ~= true then
        return "English"
    end
    return "Chinese"
end
-- 玩家编号标签：房主 = P1，第二台机器 = P2…（spectate.lua OwnerLabel 同款）
local function OwnerLabel(pid)
    local n = tonumber(pid)
    if n == nil then return "?" end
    return "P" .. tostring(math.floor(n / 10000) + 1)
end
local function WeaponLabel(itemId)
    if type(itemId) ~= "string" or itemId == "" then return "" end
    if type(mcf_items_label) ~= "function" then return itemId end
    local ok, label = MCF_Invoke(mcf_items_label, itemId)
    if ok and type(label) == "string" and label ~= "" then return label end
    return itemId
end
local function FeedText(rec, v)
    local lang = DeathLang()
    local victim = OwnerLabel(rec and rec.id)
    local cause = tostring(v.deathCause or "")
    if cause == "suicide" then
        if lang == "Chinese" then return victim .. " 自尽了" end
        if lang == "Russian" then return victim .. " покончил с собой" end
        return victim .. " killed themselves"
    end
    local killer = tonumber(v.deathKiller)
    if killer ~= nil and killer > 0 then
        local knifer = OwnerLabel(killer)
        local weapon = WeaponLabel(v.deathWeapon)
        if weapon ~= "" then
            if lang == "Chinese" then
                return knifer .. " 用" .. weapon .. "击杀了 " .. victim
            end
            if lang == "Russian" then
                return knifer .. " убил " .. victim .. " (" .. weapon .. ")"
            end
            return knifer .. " killed " .. victim .. " (" .. weapon .. ")"
        end
        if lang == "Chinese" then
            return knifer .. " 击杀了 " .. victim
        end
        if lang == "Russian" then
            return knifer .. " убил " .. victim
        end
        return knifer .. " killed " .. victim
    end
    if cause ~= "" and type(P.Vitals) == "table"
        and type(P.Vitals.DeathCauseLabel) == "function" then
        local ok, label = MCF_Invoke(P.Vitals.DeathCauseLabel, cause)
        if ok and type(label) == "string" and label ~= "" then
            if lang == "Chinese" then
                return victim .. " 死于" .. label
            end
            if lang == "Russian" then
                return victim .. " погиб: " .. label
            end
            return victim .. " died to " .. label
        end
    end
    if lang == "Chinese" then return victim .. " 死亡了" end
    if lang == "Russian" then return victim .. " погиб" end
    return victim .. " died"
end
-- 每物理帧（04_movement 在 V.Step 之后调）：扫共同记录的新死亡并弹 DUI 提示
function DF.Update(frame)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return false end
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local now = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    if now <= 0 then return false end
    local ids = {}
    for k in pairs(byId) do ids[#ids + 1] = k end
    table.sort(ids, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na ~= nil and nb ~= nil then return na < nb end
        return tostring(a) < tostring(b)
    end)
    for i = 1, #ids do
        local rec = byId[ids[i]]
        local v = (type(rec) == "table") and rec.vitals or nil
        if type(v) == "table" and v.dead == true then
            local deathFrame = math.floor(tonumber(v.deathFrame) or 0)
            local key = tostring(ids[i])
            if deathFrame > 0 and deathFrame > (watermarks[key] or 0) then
                watermarks[key] = deathFrame
                if now - deathFrame <= FRESH_FRAMES then
                    local text = FeedText(rec, v)
                    if text ~= nil and text ~= "" then
                        MCF_Invoke(MCF_DynamicUI_Show, "HUD",
                            FEED_PREFIX .. key, text, ROW_SECONDS, nil)
                    end
                end
            end
        end
    end
    return true
end
-- 换局 / 离开对局：水印清掉（DUI 弹条有自己的寿命，无需清理）
function DF.Reset()
    watermarks = {}
end
