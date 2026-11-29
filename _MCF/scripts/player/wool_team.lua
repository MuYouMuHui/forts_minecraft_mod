-- scripts/player/wool_team.lua —— 起床战争羊毛归队（纯逻辑，无引擎依赖）
-- 需求：每 25 帧（1 秒）检查一次背包，把**白色 / 其它颜色**羊毛改成当前队伍
-- 所属羊毛：1 队 = blue_wool，2 队 = red_wool。
-- ★ 只改物品名，不改数量；只认后缀 "_wool"（16 色全部覆盖）。
-- ★ 队伍号缺失 / <= 0 时保持原色（与 actions_sync.lua 的 ApplyPickup 同口径）。
-- ★ 本文件不直接读写背包：调用方传入 slots 与写槽回调，便于离线断言。
-- ★ 语义边界：这是"背包兜底"—— 覆盖商店购买、合成、容器取出等
-- 不经过 ApplyPickup 的来源；拾取路径仍由 ApplyPickup 当场转换。
Grid = Grid or {}
Grid.WoolTeam = Grid.WoolTeam or {}
local W = Grid.WoolTeam
W.SUFFIX = "_wool"
W.BLUE = "blue_wool"
W.RED = "red_wool"
-- 队伍号 -> 队伍色羊毛；1 队（奇）/ 2 队（偶），与 actions_sync 的 team % 2 一致
function W.TargetFor(team)
    local t = math.floor(tonumber(team) or 0)
    if t <= 0 then return nil end
    return (t % 2 == 1) and W.BLUE or W.RED
end
function W.IsWool(item)
    if type(item) ~= "string" then return false end
    return #item >= #W.SUFFIX and string.sub(item, -#W.SUFFIX) == W.SUFFIX
end
-- slots : array<{ item=, count= }>（1..slotCount）
-- team : 当前队伍号
-- slotCount : 扫描上限（默认 36）
-- setSlot : function(index, item, count) -> true 表示写入成功
-- 返回：实际改写的槽数
function W.NormalizeSlots(slots, team, slotCount, setSlot)
    if type(slots) ~= "table" or type(setSlot) ~= "function" then return 0 end
    local target = W.TargetFor(team)
    if target == nil then return 0 end
    local limit = math.floor(tonumber(slotCount) or 0)
    if limit <= 0 then limit = 36 end
    local changed = 0
    for index = 1, limit do
        local entry = slots[index]
        if type(entry) == "table" and W.IsWool(entry.item) and entry.item ~= target then
            local count = math.max(1, math.floor(tonumber(entry.count) or 0))
            if setSlot(index, target, count) == true then changed = changed + 1 end
        end
    end
    return changed
end