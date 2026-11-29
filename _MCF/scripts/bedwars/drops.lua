-- 床战岛屿资源按共同帧和岛屿配置生成，不重复广播。
Grid = Grid or {}
Grid.BedWarsDrops = Grid.BedWarsDrops or {}
local D = Grid.BedWarsDrops
local function ExpCfg()
    return (type(Grid) == "table") and Grid.ExpConfig or nil
end
local function BWCfg()
    if type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table" then
        return Mode.config.BedWars
    end
    return {}
end
-- 掉落抖动随机：改走**共享随机池**（开局阶段从引擎 GetRandomFloat 抽满存进
-- data，游戏中按 data 游标取用）。★ world dump 实证：引擎在玩家重进时不恢复
-- 共享随机流，重进端直接抽流必然与各端分叉并被判 desync；池随 data 恢复，
-- 重进端读池与游标，与各端一致，且不产生任何共享流抽取。
-- 池值来源仍是 API 文档内的随机函数（项目规则：不允许哈希获取随机数）。
local function RandUnit(desc)
    if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
        return MCFRandPool.Take()
    end
    return 0.5
end
-- ★ 纯产出：一类岛只出一种矿（profile.item），不做任何权重抽取。
-- 资源类型由 Terrain.Source.IslandResourceFor 按「1-2-3-2-1」分配：
-- 两端主岛 = iron、副岛 = gold、中央岛 = diamond（岛屿数 > 5 时换 emerald）。
-- BW.PostGenerate 把结果写进 data.mcfBWVillagers[i].profile，这里只照着发。
local function PickItem(profile)
    if type(profile) ~= "table" then return "iron_ingot" end
    local item = profile.item
    if type(item) ~= "string" or item == "" then return "iron_ingot" end
    return item
end
function D.Update(frame)
    local ec = ExpCfg()
    if type(ec) ~= "table" or ec.Enabled == false then return end
    if type(data) ~= "table" then return end
    -- 资源发生器挂在"岛"上，不挂在村民上：村民只有家岛才有，
    -- 用它当发生器列表会让副岛 / 中央岛不再产矿。
    local islands = data.mcfBWIslands
    if type(islands) ~= "table" or #islands == 0 then islands = data.mcfBWVillagers end
    if type(islands) ~= "table" or #islands == 0 then return end
    local f = math.floor(tonumber(frame) or 0)
    local first = math.floor(tonumber(ec.FirstDropFrame) or 25)
    if f < first then return end
    data.mcfBWDropSeq = data.mcfBWDropSeq or {}
    data.mcfBWNextDropFrame = data.mcfBWNextDropFrame or {}
    data.mcfBWDrops = data.mcfBWDrops or {}
    local bw = BWCfg()
    local profiles = (type(bw.DropProfiles) == "table") and bw.DropProfiles or {}
    local prefix = ec.DropKeyPrefix or "bw_"
    for i = 1, #islands do
        local v = islands[i]
        if type(v) == "table" then
            local id = tostring(v.id or i)
            -- profile 现在就是资源名（iron / gold / diamond / emerald）：
            -- 一张表里查不到时退回铁，保证旧存档 / 中途加入也能正常出矿
            local profile = profiles[v.profile] or profiles.iron or {}
            local interval = math.max(1, math.floor(tonumber(profile.IntervalFrames) or 50))
            local nextFrame = math.floor(tonumber(data.mcfBWNextDropFrame[id])
                or (first + (i - 1) * 5))
            if f >= nextFrame then
                local seq = math.floor(tonumber(data.mcfBWDropSeq[id]) or 0)
                local item = PickItem(profile)
                -- 落点横向抖动：引擎确定性随机，[-48, 48]，全端同帧同序 → 同值
                local jx = (RandUnit("mcf bw drop x jitter") - 0.5) * 96
                local x = (tonumber(v.x) or 0) + jx
                local y = tonumber(v.y) or 0
                local key = prefix .. id .. "_" .. tostring(seq)
                if type(MCFItems) == "table" and type(MCFItems.Spawn) == "function" then
                    local ok, spawned = MCF_Invoke(MCFItems.Spawn, item, 1, x, y,
                        key, 0, 0, 0, nil, 0)
                    if ok and spawned == true then
                        data.mcfBWDrops[key] = { item = item, island = id, x = x, y = y }
                        -- 只保留最近的记录，避免共享表无限增长
                        local cap = math.max(16, (tonumber(ec.MaxDropsPerIsland) or 12) * #islands)
                        local count = 0
                        for _ in pairs(data.mcfBWDrops) do count = count + 1 end
                        if count > cap then
                            local oldest, oldestKey = nil, nil
                            for k, rec in pairs(data.mcfBWDrops) do
                                if type(rec) == "table" then
                                    local n = tonumber(k:match("_(%d+)$")) or 0
                                    if oldest == nil or n < oldest then
                                        oldest, oldestKey = n, k
                                    end
                                end
                            end
                            if oldestKey ~= nil then data.mcfBWDrops[oldestKey] = nil end
                        end
                    end
                end
                data.mcfBWDropSeq[id] = seq + 1
                data.mcfBWNextDropFrame[id] = f + interval
            end
        end
    end
end
