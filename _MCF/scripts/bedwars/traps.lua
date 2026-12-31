-- scripts/bedwars/traps.lua —— 起床战争基地防御陷阱（村民商店「陷阱」页）
-- 购买链路：script/04_bedwars_api.lua 的 BuyTeamTrap 写 data.mcfBWTraps[side][kind]（不入背包）。
-- 推进：BW.Update 共同物理帧调用 Update，所有端读同一份共享记录与共同帧号，结论确定一致。
-- 纯本机表现：范围提示线/触发音效只在本机读取，绝不写共享 data。
Grid = Grid or {}
Grid.BedWarsTraps = {}
local T = Grid.BedWarsTraps
local FPS = 25
local KIND_ORDER = { "fatigue", "storm", "weakness", "slowness" } -- 固定遍历次序，禁用 pairs
local EFFECT_KEYS = {
    weakness = "potion_weakness",
    slowness = "potion_slowness_iv",
} -- 缓慢陷阱用 IV 档（speed=0.40），与商店药水配置口径一致
-- 队伍边：teamId % MAX_SIDES（与 04_bedwars_api.lua 的 TeamSideOf 一致）
local function SideOf(teamId)
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    local sides = tonumber(MAX_SIDES) or 2
    if sides < 1 then sides = 2 end
    return math.floor(t) % sides
end
local function CfgOf()
    local cfg = Grid.BedWarsShopConfig
    return type(cfg) == "table" and cfg.Traps or {}
end
local function SideBucket(side, create)
    if type(side) ~= "number" or type(data) ~= "table" then return nil end
    if type(data.mcfBWTraps) ~= "table" then
        if not create then return nil end
        data.mcfBWTraps = {}
    end
    local k = tostring(side)
    local b = data.mcfBWTraps[k]
    if type(b) ~= "table" and create then
        b = {}
        data.mcfBWTraps[k] = b
    end
    return b
end
-- 查询某边某陷阱是否处于已激活状态（商店限购与显示共用）
function T.IsActive(side, kind)
    local b = SideBucket(side, false)
    return (b ~= nil and type(b[kind]) == "table") == true
end
-- 取某边家岛（匹配 side 对应的 home 编号；TeamSlot 口径：side 1 -> home 1，side 0 -> home 2）
local function IslandForSide(side)
    local BW = Grid.BedWars
    if type(BW) ~= "table" or type(BW.Islands) ~= "function" then return nil end
    local sides = tonumber(MAX_SIDES) or 2
    local homeWant = (side == 1 and 1) or 2
    if sides ~= 2 then homeWant = ((side == 0) and 2 or 1) end
    local list = BW.Islands()
    for i = 1, #list do
        if type(list[i]) == "table" and tonumber(list[i].home) == homeWant then return list[i] end
    end
    return nil
end
-- 陷阱圆心与半径（世界坐标）：以家岛中心列地表为圆心
local function ZoneOfSide(side)
    local island = IslandForSide(side)
    if island == nil then return nil end
    local BW = Grid.BedWars
    local gg = Grid.Grid
    local unit = (gg and tonumber(gg.cellSize)) or 128
    local originX = (gg and tonumber(gg.originX)) or 0
    local originY = (gg and tonumber(gg.originY)) or 0
    local colMin = math.floor(tonumber(island.colMin) or 0)
    local colMax = math.floor(tonumber(island.colMax) or colMin)
    local midCol = (type(BW) == "table" and type(BW.CenterCol) == "function") and BW.CenterCol(island)
        or math.floor((colMin + colMax) * 0.5)
    local cx = originX + (midCol + 0.5) * unit
    local topRow = tonumber(island.topRow)
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, s = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(s) ~= nil and tonumber(s) ~= 0 then up = tonumber(s) end
    end
    local cy = (topRow ~= nil) and (up > 0 and (originY + (topRow + 1) * unit) or (originY + topRow * unit)) or 0
    return { cx = cx, cy = cy, colMin = colMin, colMax = colMax, topRow = topRow }
end
-- 给玩家共享记录写入药水效果到期帧（与 PT.Grant 同口径：同类取更晚值）
local function GrantPotion(v, regId, untilFrame)
    if type(v) ~= "table" or type(regId) ~= "string" or untilFrame <= 0 then return false end
    local fx = v.potionEffects
    if type(fx) ~= "table" then fx = {}; v.potionEffects = fx end
    if (tonumber(fx[regId]) or 0) < untilFrame then
        fx[regId] = untilFrame
        return true
    end
    return false
end
-- 本机玩家处于挖掘疲劳时的速度倍率（03_mining 本机查询，不写共享 data）
function T.LocalMineSpeedMul()
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 1 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 1 end
    local f = math.floor(tonumber(data.mcfFrame) or 0)
    local mul = 1
    for _, rec in pairs(byId) do
        if type(rec) == "table" and tonumber(rec.bwFatigueUntil) ~= nil
            and f < tonumber(rec.bwFatigueUntil) then
            local m = tonumber(rec.bwFatigueMul) or 0.20
            if m < mul then mul = m end
        end
    end
    return mul
end
-- 风暴陷阱吹飞共同事件回调（全端在同一共同帧执行）：只对本机模拟的人物 actor 施击退（与 V.OnHit 一致）
function T.OnBlowEvent(params)
    local pidS, kxS, kyS, spS, lfS = tostring(params or ""):match("^(%d+)|([%-%.%d]+)|([%-%.%d]+)|([%d%.]+)|([%d%.]+)$")
    local pid, kx, ky = tonumber(pidS), tonumber(kxS), tonumber(kyS)
    local speed, lift = tonumber(spS), tonumber(lfS)
    if not pid or not kx or not ky or not speed or not lift then return false end
    if type(MCFPlayers) == "table" and type(MCFPlayers.Vitals) == "table"
        and type(MCFPlayers.Vitals.ApplyKnockback) == "function" then
        MCF_Invoke(MCFPlayers.Vitals.ApplyKnockback, pid, { x = kx, y = ky }, 0, data and data.mcfFrame or 0, lift, speed, 5)
    end
    return true
end
-- 风暴陷阱发共同吹飞事件（仅在权威端发送一次；各端收事件统一施加击退）
local function RequestBlow(pid, cx, cy, tx, ty, cfg, unit)
    local dx = tx - cx
    local dir = (dx >= 0) and 1 or -1
    local away = dir
    if math.abs(tx - cx) < unit * 0.5 then away = (dir >= 0) and 1 or -1 end
    local kx = string.format("%.3f", away * 0.86)
    local ky = string.format("%.3f", 0.50)
    local speed = tonumber(cfg.speedCells) or 16
    local lift = tonumber(cfg.liftCells) or 6
    local payload = string.format("%d|%s|%s|%.2f|%.2f", math.floor(tonumber(pid) or 0), kx, ky, speed, lift)
    if type(Grid.Api) == "table" and type(Grid.Api.SendEventLater) == "function" then
        MCF_Invoke(Grid.Api.SendEventLater, "MCF_BW_TrapBlow", payload, MCF_Target("_mcf"))
    end
end
-- 共同物理帧主循环：扫描所有已激活陷阱，命中敌方存活玩家即结算效果并消耗该陷阱（可在商店重新购买）
function T.Update(frame)
    if type(data) ~= "table" or tostring(data.mcfMode) ~= "bedwars" then return end
    local buckets = type(data.mcfBWTraps) == "table" and data.mcfBWTraps or nil
    if type(buckets) ~= "table" then return end
    local f = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    local byId = (type(data.mcfPlayers) == "table") and data.mcfPlayers.byId or nil
    if type(byId) ~= "table" then return end
    local unit = (Grid.Grid and tonumber(Grid.Grid.cellSize)) or 128
    local cfgAll = Grid.BedWarsShopConfig or {}
    local tcfg = type(cfgAll.Traps) == "table" and cfgAll.Traps or {}
    -- 清理到期挖掘疲劳字段（读取端已按帧判断，清字段只为避免脏数据堆积）
    for _, rec in pairs(byId) do
        if type(rec) == "table" and tonumber(rec.bwFatigueUntil) ~= nil and f >= tonumber(rec.bwFatigueUntil) then
            rec.bwFatigueUntil = nil
            rec.bwFatigueMul = nil
        end
    end
    for sideKey, bucket in pairs(buckets) do
        local side = tonumber(sideKey)
        if side ~= nil and type(bucket) == "table" then
            local zone = ZoneOfSide(side)
            for i = 1, #KIND_ORDER do
                local kind = KIND_ORDER[i]
                local entry = bucket[kind]
                if type(entry) == "table" and zone ~= nil then
                    local radius = (tonumber(entry.radiusCells) or 18) * unit
                    local hitRec = nil
                    for _, rec in pairs(byId) do
                        if type(rec) == "table" and rec.online ~= false and rec.retired ~= true
                            and rec.isTestDummy ~= true and SideOf(rec.teamId) ~= side then
                            local v = type(rec.vitals) == "table" and rec.vitals or nil
                            local dead = (v and (v.dead == true or (tonumber(v.hp) or 1) <= 0)) or false
                            local tx, ty = tonumber(rec.x), tonumber(rec.y)
                            if not dead and tx ~= nil and ty ~= nil
                                and (tx - zone.cx) ^ 2 + (ty - zone.cy) ^ 2 <= radius * radius then
                                hitRec = true
                                break
                            end
                        end
                    end
                    -- 注意：同侧多敌同时在圈内的检查放在上面的 pairs 循环里会因遍历顺序不同而选不同玩家，
                    -- 只用于“效果施加到共享记录”的目标选择！必须按 pid 排序保证全端选中同一个敌人。
                    if hitRec ~= nil then
                        -- 收集所有圈内敌人按 pid 升序逐个施加（效果可命中全部圈内敌人，无顺序分歧）
                        local victims = {}
                        for _, rec in pairs(byId) do
                            if type(rec) == "table" and rec.online ~= false and rec.retired ~= true
                                and rec.isTestDummy ~= true and SideOf(rec.teamId) ~= side then
                                local v = type(rec.vitals) == "table" and rec.vitals or nil
                                local dead = (v and (v.dead == true or (tonumber(v.hp) or 1) <= 0)) or false
                                local tx, ty = tonumber(rec.x), tonumber(rec.y)
                                if not dead and tx ~= nil and ty ~= nil
                                    and (tx - zone.cx) ^ 2 + (ty - zone.cy) ^ 2 <= radius * radius then
                                    victims[#victims + 1] = rec
                                end
                            end
                        end
                        table.sort(victims, function(a, b)
                            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
                        end)
                        local sec = math.max(1, tonumber(entry.seconds) or 12)
                        local untilF = f + math.floor(sec * FPS + 0.5)
                        for j = 1, #victims do
                            local rec = victims[j]
                            local v = rec.vitals
                            if kind == "fatigue" then
                                rec.bwFatigueUntil = untilF
                                rec.bwFatigueMul = tonumber(entry.speedMul) or 0.20
                            elseif kind == "weakness" then
                                GrantPotion(v, EFFECT_KEYS.weakness, untilF)
                            elseif kind == "slowness" then
                                GrantPotion(v, EFFECT_KEYS.slowness, untilF)
                            elseif kind == "storm" then
                                local dcfg = (type(tcfg.Storm) == "table") and tcfg.Storm or entry
                                RequestBlow(rec.id, zone.cx, zone.cy, tonumber(rec.x), tonumber(rec.y), dcfg, unit)
                            end
                        end
                        -- 触发后消耗陷阱，解除已激活，商店中恢复可再次购买
                        bucket[kind] = nil
                    end
                end
            end
        end
    end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bedwars_traps"] = true
return T
