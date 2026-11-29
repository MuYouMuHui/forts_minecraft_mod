-- scripts/bedwars/limits.lua —— 起床战争：持有量上限的定期兜底清扫
-- · 起床战争里村民商店买 TNT，**最多只能持有 1 个**；
-- · 每 25 帧（1 秒）检查一次玩家背包，发现 TNT 数量超过 1 就把多出来的销毁。
-- 为什么"买"那一刀不写在这里：
-- 商店结算是权威端逻辑（script/04_bedwars_api.lua 的 MCF_BW_Buy 读
-- sku.maxHold，见 config/bedwars_shop.lua 的 TNT 条目），
-- 买满之后再买会直接拒绝、等级一分不扣 —— 那是第一道闸。
-- 这里管的是"绕过商店进来的 TNT"：地上捡的、队友丢的、箱子开出来的、
-- 上一局残留的 —— 这些都不走 MCF_BW_Buy，只能在背包层削回上限。
-- ★ 只在起床战争局生效（data.mcfBWVillagers 已布 + Grid.Mode.Current == "bedwars"），
-- 与 scripts/bedwars/experience.lua 的 TickInventory 用同一套判据。
-- ★ 只扫"本机被操控人物"的背包：玩家模块的原子事务泵（sync.lua）每物理帧
-- 对比"本机预测 vs 共同记录"，会把这里的清格 / 改数量提交上去 ——
-- 不需要另外发事件（与 TickInventory 清矿石格同口径）。
-- ★ 间隔 25 帧 = 1 秒（config/mode.lua 的 BedWars.TntLimitFrames）。
Grid = Grid or {}
Grid.BedWarsLimits = Grid.BedWarsLimits or {}
local L = Grid.BedWarsLimits
-- 提示用的自增序号（只进日志，方便对账）
L.destroyed = L.destroyed or 0
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
-- 起床战争局判定：必须是床战局，且村民表已经布好。
-- ★ 只判 data.mcfBWVillagers 不够：那张表会从上一局床战留到下一局，
-- 不判模式的话打生存对抗时这套逻辑还会继续跑。
local function InBedwars()
    if type(data) ~= "table" then return false end
    if type(data.mcfBWVillagers) ~= "table" or #data.mcfBWVillagers == 0 then
        return false
    end
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and mode ~= nil then return tostring(mode) == "bedwars" end
    end
    return true
end
-- 持有上限 / 扫描间隔都从 scripts/mode/bedwars.lua 取（那边读 config/mode.lua）
local function TntLimit()
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.TntLimit) == "function" then
        local ok, n = MCF_Invoke(Grid.BedWars.TntLimit)
        if ok then return math.max(1, math.floor(tonumber(n) or 1)) end
    end
    return 1
end
local function SweepEvery()
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.TntLimitFrames) == "function" then
        local ok, n = MCF_Invoke(Grid.BedWars.TntLimitFrames)
        if ok then return math.max(1, math.floor(tonumber(n) or 25)) end
    end
    return 25
end
-- HUD 提示（3 秒自动消失）。文案走语言表 mcf_bw_tnt_over_limit，
-- 两个 %d 分别是"上限"和"销毁数量"。
local function Notify(limit, destroyed)
    if type(Grid) ~= "table" or type(Grid.BedWars) ~= "table"
        or type(Grid.BedWars.ToastText) ~= "function" then
        return
    end
    local pattern = nil
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local got = MCF_Language.GetOr("mcf_bw_tnt_over_limit", nil)
        if type(got) == "string" and got ~= "" then pattern = got end
    end
    if pattern == nil then
        pattern = "背包里的 TNT 超过上限（%d 个），已销毁 %d 个"
    end
    local okFmt, text = MCF_Invoke(string.format, pattern, limit, destroyed)
    if not okFmt or type(text) ~= "string" then return end
    MCF_Invoke(Grid.BedWars.ToastText, text)
end
-- TNT 物品名：商店 / 方块注册表 / 投掷物都用 "tnt"（见 config/bedwars_shop.lua
-- 的 TNT 条目和 scripts/blocks/registry.lua 的 AutoRegister）。
local TNT_ITEM = "tnt"
-- 扫一次背包，削回上限；返回销毁的数量（0 = 没动过）。
-- ★ 只动"整格数量"，不做跨格搬运：先按背包顺序保留前 limit 个，
-- 剩下的整格清掉 / 只留一部分，避免把别的槽位挤动。
function L.EnforceTntLimit(actor, frame)
    if not InBedwars() then return 0 end
    if type(actor) ~= "table" then return 0 end
    local every = SweepEvery()
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 or (f % every) ~= 0 then return 0 end
    local P = MCFPlayers
    if type(P) ~= "table" or type(P.Slots) ~= "function"
        or type(P.SetSlot) ~= "function" then
        return 0
    end
    local pid = math.floor(tonumber(actor.playerId or actor.id) or 0)
    if pid <= 0 then return 0 end
    local slots = P.Slots(actor)
    if type(slots) ~= "table" then return 0 end
    local limit = TntLimit()
    local slotCount = math.floor(tonumber(P.SLOT_COUNT) or 36)
-- ① 先数总数：不超过上限就一个字节都不动
    local total = 0
    for i = 1, slotCount do
        local entry = slots[i]
        if type(entry) == "table" and tostring(entry.item) == TNT_ITEM then
            local n = math.floor(tonumber(entry.count) or 0)
            if n > 0 then total = total + n end
        end
    end
    if total <= limit then return 0 end
-- ② 再削：前 limit 个留着，其余销毁
    local keep = limit
    local destroyed = 0
    for i = 1, slotCount do
        local entry = slots[i]
        if type(entry) == "table" and tostring(entry.item) == TNT_ITEM then
            local n = math.floor(tonumber(entry.count) or 0)
            if n > 0 then
                if keep >= n then
                    keep = keep - n
                elseif keep > 0 then
                    destroyed = destroyed + (n - keep)
                    P.SetSlot(actor, i, TNT_ITEM, keep)
                    keep = 0
                else
                    destroyed = destroyed + n
                    P.SetSlot(actor, i, nil, 0)
                end
            end
        end
    end
    if destroyed > 0 then
        L.destroyed = (L.destroyed or 0) + destroyed
        LogBoth("bedwars: tnt-over-limit pid=%d total=%d limit=%d destroyed=%d frame=%d",
            pid, total, limit, destroyed, f)
        -- 提示只给本机（这条路径只跑在"背包主人"自己的客户端上）
        Notify(limit, destroyed)
    end
    return destroyed
end
