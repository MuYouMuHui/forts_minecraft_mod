-- 床战岛屿资源按共同帧和岛屿配置生成，不重复广播。
Grid = Grid or {}
Grid.BedWarsDrops = Grid.BedWarsDrops or {}
local D = Grid.BedWarsDrops
-- 经验与掉落公共配置表
local function ExpCfg()
    return (type(Grid) == "table") and Grid.ExpConfig or nil
end
-- 起床战争模式配置表
local function BWCfg()
    if type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table" then
        return Mode.config.BedWars
    end
    return {}
end
-- 掉落抖动随机：只从共享随机池取数，避免重进端抽取引擎随机流分叉
local function RandUnit(desc)
    if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
        return MCFRandPool.Take()
    end
    return 0.5
end
-- 一类岛只出一种矿：取 profile.item
local function PickItem(profile)
    if type(profile) ~= "table" then return "iron_ingot" end
    local item = profile.item
    if type(item) ~= "string" or item == "" then return "iron_ingot" end
    return item
end
-- 统计当前在线参战人数（排除观察者、假人、已退役、已退出玩家）
function D.OnlinePlayerCount()
    local maxSides = tonumber(MAX_SIDES) or 100
    local roster = nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.Roster) == "function" then
        local ok, list = pcall(MCFPlayers.Roster)
        if ok and type(list) == "table" then roster = list end
    end
    local count = 0
    if roster ~= nil then
        for i = 1, #roster do
            local p = roster[i]
            if type(p) == "table" and p.isTestDummy ~= true and p.retired ~= true then
                local online = not (p.online == 0 or p.online == false or p.online == nil)
                local team = tonumber(p.teamId) or 0
                local side = team > 0 and (team % maxSides) or 0
                if online and (side == 1 or side == 2) then count = count + 1 end
            end
        end
        return count
    end
    local src = (type(data) == "table" and type(data.mcfPlayers) == "table")
        and data.mcfPlayers.byId or nil
    if type(src) ~= "table" then return 0 end
    for _, rec in pairs(src) do
        if type(rec) == "table" and rec.isTestDummy ~= true and rec.retired ~= true
            and rec.online ~= false and rec.online ~= 0 then
            local team = tonumber(rec.teamId) or 0
            local side = team > 0 and (team % maxSides) or 0
            if side == 1 or side == 2 then count = count + 1 end
        end
    end
    return count
end
-- 按在线人数查表得到全图产出频率倍率
function D.PlayerScale()
    local sc = BWCfg().DropPlayerScale
    if type(sc) ~= "table" or sc.Enabled == false then return 1 end
    local list = sc.Brackets
    if type(list) ~= "table" or #list == 0 then return 1 end
    local count = D.OnlinePlayerCount()
    local bestMin, bestMul = nil, 1
    for i = 1, #list do
        local b = list[i]
        if type(b) == "table" then
            local minP = math.max(1, math.floor(tonumber(b.MinPlayers) or 1))
            local mul = math.floor(tonumber(b.Multiplier) or 1)
            if mul >= 1 and count >= minP and (bestMin == nil or minP > bestMin) then
                bestMin, bestMul = minP, mul
            end
        end
    end
    return bestMul
end
-- 生成一颗岛屿矿掉落并维护记录表容量
local function SpawnIslandDrop(islands, id, v, profile, prefix, mult, ec)
    local seq = math.floor(tonumber(data.mcfBWDropSeq[id]) or 0)
    local item = PickItem(profile)
    local jx = (RandUnit("mcf bw drop x jitter") - 0.5) * 96
    local x = (tonumber(v.x) or 0) + jx
    local y = tonumber(v.y) or 0
    local key = prefix .. id .. "_" .. tostring(seq)
    if type(MCFItems) == "table" and type(MCFItems.Spawn) == "function" then
        local ok, spawned = MCF_Invoke(MCFItems.Spawn, item, 1, x, y,
            key, 0, 0, 0, nil, 0)
        if ok and spawned == true then
            data.mcfBWDrops[key] = { item = item, island = id, x = x, y = y }
            local cap = math.max(16, math.ceil((tonumber(ec.MaxDropsPerIsland) or 12)
                * mult) * #islands)
            local count = 0
            for _ in pairs(data.mcfBWDrops) do count = count + 1 end
            while count > cap do
                local oldest, oldestKey = nil, nil
                for k, rec in pairs(data.mcfBWDrops) do
                    if type(rec) == "table" then
                        local n = tonumber(tostring(k):match("_(%d+)$")) or 0
                        if oldest == nil or n < oldest then
                            oldest, oldestKey = n, k
                        end
                    end
                end
                if oldestKey == nil then break end
                data.mcfBWDrops[oldestKey] = nil
                count = count - 1
            end
        end
    end
    data.mcfBWDropSeq[id] = seq + 1
end
function D.Update(frame)
    local ec = ExpCfg()
    if type(ec) ~= "table" or ec.Enabled == false then return end
    if type(data) ~= "table" then return end
    -- 资源发生器挂在岛上，优先读岛屿列表
    local islands = data.mcfBWIslands
    if type(islands) ~= "table" or #islands == 0 then islands = data.mcfBWVillagers end
    if type(islands) ~= "table" or #islands == 0 then return end
    local f = math.floor(tonumber(frame) or 0)
    local first = math.floor(tonumber(ec.FirstDropFrame) or 25)
    if f < first then return end
    data.mcfBWDropSeq = data.mcfBWDropSeq or {}
    data.mcfBWNextDropFrame = data.mcfBWNextDropFrame or {}
    data.mcfBWDropCredit = data.mcfBWDropCredit or {}
    data.mcfBWDrops = data.mcfBWDrops or {}
    local bw = BWCfg()
    local profiles = (type(bw.DropProfiles) == "table") and bw.DropProfiles or {}
    local prefix = ec.DropKeyPrefix or "bw_"
    local mult = D.PlayerScale()
    data.mcfBWDropScale = mult
    for i = 1, #islands do
        local v = islands[i]
        if type(v) == "table" then
            local id = tostring(v.id or i)
            local profile = profiles[v.profile] or profiles.iron or {}
            local interval = math.max(1, math.floor(tonumber(profile.IntervalFrames) or 50))
            local seq = math.floor(tonumber(data.mcfBWDropSeq[id]) or 0)
            if seq == 0 then
                -- 首掉保持原版的错峰首帧立即出矿
                local firstDrop = math.floor(tonumber(data.mcfBWNextDropFrame[id])
                    or (first + (i - 1) * 5))
                if f >= firstDrop then
                    data.mcfBWDropCredit[id] = 0
                    SpawnIslandDrop(islands, id, v, profile, prefix, mult, ec)
                    data.mcfBWNextDropFrame[id] = f + math.ceil(interval / mult)
                end
            else
                -- 首掉后每帧累加 mult 点进度，满 interval 产 1 颗并保留余数
                local credit = math.floor(tonumber(data.mcfBWDropCredit[id]) or 0) + mult
                local dropsNow = 0
                while credit >= interval and dropsNow < mult do
                    credit = credit - interval
                    dropsNow = dropsNow + 1
                    SpawnIslandDrop(islands, id, v, profile, prefix, mult, ec)
                end
                data.mcfBWDropCredit[id] = credit
                data.mcfBWNextDropFrame[id] = f + math.ceil((interval - credit) / mult)
            end
        end
    end
end
