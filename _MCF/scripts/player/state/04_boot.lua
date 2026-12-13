-- state/04_boot.lua —— 首帧全量初始化（Update 第一次调用时跑）
local __MCF_SCOPE = MCFModules.player_records
local P = __MCF_SCOPE.P
local B = {}
__MCF_SCOPE.Boot = B
-- 幂等闸门：reason -> true
P.bootDone = P.bootDone or {}
-- 统计行只写 log.txt：每次读档 / 开局都打一行，是常规摘要而不是故障，
-- 走 ErrorRate 会被加上 "Error:" 前缀并强制上屏，玩家只能看到一条红字
local function BootLog(msg)
    local text = "[MCF.Boot] " .. tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", text, true)
        if okWrite and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
    end
end
-- 真正初始化失败才上屏（保留行首 Error: ，引擎据此标红）
local function BootErr(msg)
    local text = "[MCF.Boot] " .. tostring(msg)
    if Grid ~= nil and Grid.Utils ~= nil and type(Grid.Utils.Error) == "function" then
        Grid.Utils.Error(text)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, "Error: " .. text) end
end
B.Log = BootLog
-- §1 建齐所有运行时根表
local function EnsureRoot(name, default)
    if type(data) ~= "table" then return nil end
    local v = data[name]
    if type(v) ~= "table" then
        v = default
        data[name] = v
    end
    return v
end
function B.EnsureDataRoot()
    if type(data) ~= "table" then return false end
-- 玩家记录（背包 / 血量 / 身份）
    local players = EnsureRoot("mcfPlayers", {})
    if type(players.byId) ~= "table" then players.byId = {} end
    if tonumber(players.nextId) == nil then players.nextId = 1 end
-- 方块改动增量表（后加入玩家重放的唯一来源）
    EnsureRoot("mcfBlockEdits", {})
-- 掉落物（物品模块的共享状态；它自己有 EnsureShared，这里只保证表存在）
    EnsureRoot("mcfItems", {})
-- 弓箭射弹（共享层）
    local ranged = EnsureRoot("mcfRanged", {})
    if type(ranged.active) ~= "table" then ranged.active = {} end
    if type(ranged.liveIds) ~= "table" then ranged.liveIds = {} end
    if tonumber(ranged.nextId) == nil then ranged.nextId = 1 end
    if type(ranged.shots) ~= "table" then ranged.shots = {} end
-- 插住的地形箭 / 三叉戟随附字段：重进端靠这份共同 data 快照重建。
    if type(ranged.stuck) ~= "table" then ranged.stuck = {} end
    if type(ranged.tridentMeta) ~= "table" then ranged.tridentMeta = {} end
    return true
end
-- §2 + §3 规整所有玩家记录并补标记
-- 统计口径（日志里会用）：
-- records data 里的记录总数
-- initialized 走完规整的记录数
-- migrated slotsInitialized 之前不是 true（旧档 / 新记录）的数量
-- filled 真正补了开局物品的记录数（**应该恒为 0**，除非是新记录）
-- empty 有 id 但一格物品都没有的真人记录数（合法：玩家确实一无所有）
-- skipped 键与 rec.id 不一致 / 非表记录，被跳过的数量
local function HasAnyItem(rec)
    if type(rec) ~= "table" then return false end
-- 槽位表：任何一格有正数量就算有
    if type(rec.slots) == "table" then
        for _, entry in pairs(rec.slots) do
            if type(entry) == "table" and type(entry.item) == "string"
                and entry.item ~= "" and (tonumber(entry.count) or 0) > 0 then
                return true
            end
        end
    end
-- 合成格 / 工作台格 / 护具槽 同样算"有东西"
    local otherFields = { "craftSlots", "benchSlots", "worn", "cursors" }
    for i = 1, #otherFields do
        local field = otherFields[i]
        if type(rec[field]) == "table" then
            for _, entry in pairs(rec[field]) do
                if type(entry) == "table" and type(entry.item) == "string"
                    and entry.item ~= "" and (tonumber(entry.count) or 0) > 0 then
                    return true
                end
            end
        end
    end
    if type(rec.inventory) == "table" then
        for _, count in pairs(rec.inventory) do
            if (tonumber(count) or 0) > 0 then return true end
        end
    end
    return false
end
B.HasAnyItem = HasAnyItem
function B.NormalizeAllRecords(stats)
    local players = (type(data) == "table") and data.mcfPlayers or nil
    if type(players) ~= "table" or type(players.byId) ~= "table" then return end
    local keys = {}
    for key in pairs(players.byId) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    for i = 1, #keys do
        local key = keys[i]
        local rec = players.byId[key]
        stats.records = stats.records + 1
        if type(rec) ~= "table" then
            stats.skipped = stats.skipped + 1
        else
-- 键与 rec.id 必须一致；不一致说明是被人塞进来的脏数据，跳过不猜
            local idNum = tonumber(rec.id)
            if idNum == nil then
                idNum = tonumber(key)
                if idNum ~= nil then rec.id = idNum end
            end
            if idNum == nil or tostring(idNum) ~= key then
                stats.skipped = stats.skipped + 1
            else
                local wasInitialized = (rec.slotsInitialized == true)
                local hadItems = HasAnyItem(rec)
                if not wasInitialized then stats.migrated = stats.migrated + 1 end
-- ① 规整（迁移旧聚合表 / 拆溢出 / 重建聚合 / 清理非法值）
                __MCF_SCOPE.NormalizeRecord(rec)
-- ② 补标记
                rec.slotsInitialized = true
                if tonumber(rec.inventoryRevision) == nil then
                    rec.inventoryRevision = 0
                end
-- ③ startItemsGiven：绝不补发开局物品
                if rec.startItemsGiven ~= true then
                    if hadItems or rec.isTestDummy == true then
-- 已有物品 / 假人 → 视为已发过
                        rec.startItemsGiven = true
                    else
-- 空记录：可能真是"一无所有"的玩家，也可能是旧档。
                        rec.startItemsGiven = true
                        stats.empty = stats.empty + 1
                    end
                end
                stats.initialized = stats.initialized + 1
            end
        end
    end
end
-- §4 方块改动 → 置 pendingReplay
function B.SeedBlockEdits(stats)
    local edits = (type(data) == "table") and data.mcfBlockEdits or nil
    local n = 0
    if type(edits) == "table" then
        for _ in pairs(edits) do n = n + 1 end
    end
    stats.edits = n
    if n > 0 and type(Grid) == "table" and type(Grid.BlockSync) == "table" then
        Grid.BlockSync.pendingReplay = true
    end
end
-- 主入口：首帧全量初始化
-- reason: "first-frame" / "rejoin" / "restart" / "seek"
-- 返回统计表
function P.BootAll(reason)
    reason = tostring(reason or "first-frame")
    if P.bootDone[reason] == true then
-- 已经跑过：返回上一次的统计，保持调用方拿到的形状一致
        return P.bootStats and P.bootStats[reason] or { done = true }
    end
    P.bootDone[reason] = true
    local stats = {
        reason = reason, records = 0, initialized = 0, migrated = 0,
        filled = 0, empty = 0, skipped = 0, edits = 0,
    }
    if type(data) ~= "table" then
-- 极端情况：引擎还没给 data（不该发生，首帧之后 data 一定可用）
        BootErr(reason .. " aborted: data is not a table")
        stats.aborted = true
        return stats
    end
    local ok, err = pcall(function()
        B.EnsureDataRoot()
        B.NormalizeAllRecords(stats)
        B.SeedBlockEdits(stats)
    end)
    if not ok then
        stats.failed = tostring(err)
        BootErr(reason .. " failed: " .. tostring(err))
        return stats
    end
    P.bootStats = P.bootStats or {}
    P.bootStats[reason] = stats
    BootLog(string.format(
        "reason=%s records=%d initialized=%d migrated=%d empty=%d skipped=%d edits=%d",
        reason, stats.records, stats.initialized, stats.migrated,
        stats.empty, stats.skipped, stats.edits))
    return stats
end
-- 清闸门（Load / OnSeek / OnRestart 调用）
function P.BootReset()
    P.bootDone = {}
    P.bootStats = nil
    return true
end
