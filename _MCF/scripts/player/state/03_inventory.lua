-- inventory：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_records -- 本机模块上下文
-- 附魔规范值（包串 / 数字等级表 -> 新的数字等级表）：复用 02_records 的实现，
-- 拿不到时退回"表就浅拷一份"的兜底，保证搬运过程不会把源槽位的表引用带进新槽位。
local function EnchValue(ench)
    if type(__MCF_SCOPE.EnchValue) == "function" then return __MCF_SCOPE.EnchValue(ench) end
    if type(ench) == "string" then
        if ench == "" or type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Unpack) ~= "function" then return nil end
        return MCF_ENCH.Unpack(ench)
    end
    if type(ench) ~= "table" or next(ench) == nil then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Clone) == "function" then return MCF_ENCH.Clone(ench) end
    local out = {}
    for id, level in pairs(ench) do out[id] = level end
    return next(out) ~= nil and out or nil
end
function __MCF_SCOPE.P.HotbarIndex(actorOrId)  -- 只是"这个人不在了也能记住"的本地缓存，最终以 data 为准。
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if type(rec) == "table" then
        local n = math.floor(tonumber(rec.hotbarIndex) or 0)
        if n >= 1 then return n end
    end
    if type(actorOrId) == "table" then
        local n = math.floor(tonumber(actorOrId.hotbarIndex) or 0)
        if n >= 1 then return n end
    end
    return 1
end
function __MCF_SCOPE.P.SetHotbarIndex(actorOrId, index)
    local n = math.floor(tonumber(index) or 0)
    if n < 1 then return false end
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if type(rec) ~= "table" then
        rec = __MCF_SCOPE.P.Record(actorOrId)
    end
    if type(rec) ~= "table" then return false end
    rec.hotbarIndex = n
    if type(actorOrId) == "table" then actorOrId.hotbarIndex = n end
    return true
end
-- 护具槽
-- 存的是物品名（护具 maxStack = 1，不需要数量）：
-- data.mcfPlayers.byId["<id>"].worn = { head=, chest=, legs=, feet= }
-- 穿在身上的护具：{ head=物品名, chest=, legs=, feet= }
function __MCF_SCOPE.P.Worn(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return {} end
    if type(rec.worn) ~= "table" then rec.worn = {} end
    return rec.worn
end
-- 某个槽里穿着什么；没穿返回 nil
function __MCF_SCOPE.P.WornSlot(actorOrId, slot)
    if __MCF_SCOPE.P.ARMOR_SLOT_INDEX[slot] == nil then return nil end
    local worn = __MCF_SCOPE.P.Worn(actorOrId)
    local item = worn[slot]
    if type(item) ~= "string" or item == "" then return nil end
    return item
end
-- 穿戴和事务提交共用物品注册的部位，空物品用于脱下。
function __MCF_SCOPE.P.CanWearInSlot(item, slot)
    if item == nil or item == "" then return true end
    local def = __MCF_SCOPE.P.ArmorOf(item)
    return def ~= nil and def.armor == slot
end
function __MCF_SCOPE.P.SetWorn(actorOrId, slot, item, dur, ench)
    if __MCF_SCOPE.P.ARMOR_SLOT_INDEX[slot] == nil or not __MCF_SCOPE.P.CanWearInSlot(item, slot) then return false end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if rec == nil then return false end
    if type(rec.worn) ~= "table" then rec.worn = {} end
    if type(rec.wornDur) ~= "table" then rec.wornDur = {} end
    if type(rec.wornEnch) ~= "table" then rec.wornEnch = {} end
    local prevItem = rec.worn[slot]
    local keepEnch = EnchValue(ench)
    if type(item) ~= "string" or item == "" then
        rec.worn[slot] = nil
        rec.wornDur[slot] = nil
        rec.wornEnch[slot] = nil
    else
        rec.worn[slot] = item
        local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
        if maxDur > 0 then
            local d = math.floor(tonumber(dur) or maxDur)
            if d < 1 then d = 1 end
            if d > maxDur then d = maxDur end
            rec.wornDur[slot] = d
        else
            rec.wornDur[slot] = nil
        end
-- 附魔：显式携带优先；同一件护具且调用方没带时沿用旧值
        if keepEnch ~= nil then
            rec.wornEnch[slot] = keepEnch
        elseif prevItem ~= item then
            rec.wornEnch[slot] = nil
        end
        if rec.wornEnch[slot] ~= nil and next(rec.wornEnch[slot]) == nil then
            rec.wornEnch[slot] = nil
        end
    end
    return true
end
-- 读身上某件护具的附魔：返回数字等级表（活表引用）或 nil
function __MCF_SCOPE.P.WornEnch(actorOrId, slot)
    if __MCF_SCOPE.P.ARMOR_SLOT_INDEX[slot] == nil then return nil end
    if __MCF_SCOPE.P.WornSlot(actorOrId, slot) == nil then return nil end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) ~= "table" or type(rec.wornEnch) ~= "table" then return nil end
    local ench = rec.wornEnch[slot]
    if type(ench) ~= "table" then return nil end
    return ench
end
-- 读身上某件护具的耐久（惰性补满）：返回 剩余, 上限；没穿 / 无耐久定义返回 0, 0
function __MCF_SCOPE.P.WornDur(actorOrId, slot)
    local item = __MCF_SCOPE.P.WornSlot(actorOrId, slot)
    if item == nil then return 0, 0 end
    local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
    if maxDur <= 0 then return 0, 0 end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) ~= "table" then return maxDur, maxDur end
    if type(rec.wornDur) ~= "table" then rec.wornDur = {} end
    local dur = tonumber(rec.wornDur[slot])
    if dur == nil then
        rec.wornDur[slot] = maxDur
        return maxDur, maxDur
    end
    dur = math.floor(dur)
    if dur < 1 then return 0, maxDur end
    if dur > maxDur then
        rec.wornDur[slot] = maxDur
        return maxDur, maxDur
    end
    return dur, maxDur
end
-- 写身上某件护具的耐久（只改字段）：返回是否生效
function __MCF_SCOPE.P.SetWornDur(actorOrId, slot, dur)
    if __MCF_SCOPE.P.ARMOR_SLOT_INDEX[slot] == nil then return false end
    local item = __MCF_SCOPE.P.WornSlot(actorOrId, slot)
    if item == nil then return false end
    local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
    if maxDur <= 0 then return false end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if type(rec) ~= "table" then return false end
    if type(rec.wornDur) ~= "table" then rec.wornDur = {} end
    rec.wornDur[slot] = math.floor(tonumber(dur) or 0)
    return true
end
-- 当前帧号：共同上下文读 data.mcfFrame，本机预测写读最近一次物理帧
local function OffhandFrameNow()
    if type(MCFNet) == "table" and MCFNet.shared == true then
        return math.floor(tonumber(type(data) == "table" and data.mcfFrame or nil) or 0)
    end
    if type(MCFNet) == "table" then
        return math.floor(tonumber(MCFNet.frame) or 0)
    end
    return math.floor(tonumber(type(data) == "table" and data.mcfFrame or nil) or 0)
end
-- 副手槽（单格）：data.mcfPlayers.byId[key].offhand[1] = { item=, count=, dur=, ench= }
-- 只读快照：{ item=, count=, frame=, dur=, ench= }；空槽返回 item="" count=0 frame=0
function __MCF_SCOPE.P.Offhand(actorOrId)
    if __MCF_SCOPE.P.OffhandDisabled() then return { item = "", count = 0, frame = 0 } end
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if type(rec) ~= "table" then return { item = "", count = 0, frame = 0 } end
    local entry = type(rec.offhand) == "table" and rec.offhand[1] or nil
    local item, count = "", 0
    local dur, ench = nil, nil
    if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
        local have = math.floor(tonumber(entry.count) or 0)
        if have > 0 then
            item, count = entry.item, have
            dur = tonumber(entry.dur)
            if type(entry.ench) == "table" and next(entry.ench) ~= nil then ench = entry.ench end
        end
    end
    if item == "" then return { item = "", count = 0, frame = 0 } end
    return { item = item, count = count, frame = math.floor(tonumber(rec.offhandFrame) or 0),
        dur = dur, ench = ench }
end
-- 副手槽变更帧：只读，空槽返回 0
function __MCF_SCOPE.P.OffhandChangedFrame(actorOrId)
    if __MCF_SCOPE.P.OffhandDisabled() then return 0 end
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if type(rec) ~= "table" then return 0 end
    return math.floor(tonumber(rec.offhandFrame) or 0)
end
-- 写副手槽：空 item / 数量 <= 0 = 清槽；数量夹到物品堆叠上限
-- 共享上下文写共同记录，本机写预测副本（和 P.SetSlot 同一套存储选择）
-- dur / ench 可选：副手也是"能拿工具"的槽位，拿起 / 放下必须把耐久与附魔一起搬，
-- 否则副手来回放一下工具附魔就被清掉（同物品且没带 = 沿用旧值）。
function __MCF_SCOPE.P.SetOffhand(actorOrId, item, count, dur, ench)
    if __MCF_SCOPE.P.OffhandDisabled() then return false end
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if type(rec) ~= "table" then return false end
    if type(rec.offhand) ~= "table" then rec.offhand = {} end
    local prev = rec.offhand[1]
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then
        rec.offhand[1] = nil
    else
        local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
        local entry = { item = item, count = math.min(maxStack, math.max(1, count)) }
-- 耐久：带着就落表，没带且同物品时沿用旧值（残量回写不洗满）
        local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
        if maxDur > 0 then
            local d = tonumber(dur)
            if d == nil and type(prev) == "table" and prev.item == item then d = tonumber(prev.dur) end
            if d == nil then
                entry.dur = maxDur
            else
                d = math.floor(d)
                if d < 1 then d = 1 end
                if d > maxDur then d = maxDur end
                entry.dur = d
            end
        end
-- 附魔：显式携带优先；同物品且没带时沿用旧词条
        local keep = EnchValue(ench)
        if keep ~= nil then
            entry.ench = keep
        elseif ench == nil and type(prev) == "table" and prev.item == item and type(prev.ench) == "table" then
            entry.ench = prev.ench
        end
        rec.offhand[1] = entry
    end
    rec.offhandFrame = OffhandFrameNow()
    return true
end
-- 共同上下文消耗物品：顺序固定 = 指定槽 -> 副手槽 -> 快捷栏 -> 背包主体
-- 返回实际消耗数量；每次成功扣减都递增 inventoryRevision 并重建聚合
-- ★ preferredSlot：优先从这一格扣。喝药 / 投掷这类"对着一件具体的物品做动作"
--   必须传它，否则会出现"手里拿着的没动、背包另一格同款少了一瓶"——
--   因为药水 maxStack = 1，同种药水在背包里可能散在好几格，
--   按槽号顺序扫会扣到第一格而不是手里的那格。
function __MCF_SCOPE.P.ConsumeItem(playerId, item, count, preferredSlot)
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then return 0 end
    local rec = __MCF_SCOPE.P.RawRecord(playerId)
    if type(rec) ~= "table" then return 0 end
    local need = count
    local function Commit(holder, key, left)
-- 残量就改在原条目上：耐久 / 附魔字段跟着那一份走（重建表会把词条洗掉）
        if left > 0 then
            local keep = holder[key]
            if type(keep) == "table" then
                keep.item, keep.count = item, left
            else
                holder[key] = { item = item, count = left }
            end
        else
            holder[key] = nil
        end
        MCFNet.BumpInventory(rec)
        __MCF_SCOPE.SyncAggregate(rec)
    end
-- ① 指定槽（手持格）：先扣它，扣完才往下扫
    local want = tonumber(preferredSlot)
    if want ~= nil and type(rec.slots) == "table" then
        want = math.floor(want)
        if want >= 1 and want <= __MCF_SCOPE.P.SLOT_COUNT then
            local entry = rec.slots[want]
            if type(entry) == "table" and entry.item == item then
                local have = math.floor(tonumber(entry.count) or 0)
                local take = math.min(need, have)
                if take > 0 then
                    need = need - take
                    -- 耐久 / 附魔一起留：SetSlot 式的整格重写不能丢记录（残量就走原条目）
                    if have - take > 0 then
                        entry.count = have - take
                    else
                        rec.slots[want] = nil
                    end
                    MCFNet.BumpInventory(rec)
                    __MCF_SCOPE.SyncAggregate(rec)
                end
            end
        end
    end
    if need <= 0 then return count end
    if not __MCF_SCOPE.P.OffhandDisabled() and type(rec.offhand) == "table" then
        local entry = rec.offhand[1]
        if type(entry) == "table" and entry.item == item then
            local have = math.floor(tonumber(entry.count) or 0)
            local take = math.min(need, have)
            if take > 0 then
                need = need - take
                Commit(rec.offhand, 1, have - take)
                rec.offhandFrame = OffhandFrameNow()
            end
        end
    end
    local ranges = {}
    local hFirst, hLast = __MCF_SCOPE.P.HotbarRange()
    local mFirst, mLast = __MCF_SCOPE.P.MainRange()
    ranges[1] = { hFirst, hLast }
    ranges[2] = { mFirst, mLast }
    if need > 0 and type(rec.slots) == "table" then
        for r = 1, #ranges do
            local from, to = ranges[r][1], ranges[r][2]
            for slot = from, to do
                if need <= 0 then break end
                local entry = rec.slots[slot]
                if type(entry) == "table" and entry.item == item then
                    local have = math.floor(tonumber(entry.count) or 0)
                    local take = math.min(need, have)
                    if take > 0 then
                        need = need - take
                        Commit(rec.slots, slot, have - take)
                    end
                end
            end
            if need <= 0 then break end
        end
    end
    return count - need
end
-- 彻底删掉一条玩家记录（测试假人清理 / 手动清档用）。
function __MCF_SCOPE.P.ForgetPlayer(actorOrId)
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return false end
    local s = __MCF_SCOPE.Shared()
    if s.byId[key] == nil then return false end
    s.byId[key] = nil
    return true
end
-- 按 playerId 找本机的**人物实体**（不是 data 记录）。
function __MCF_SCOPE.P.ActorOf(playerId)
    local pid = tonumber(playerId)
    if pid == nil then return nil end
    if type(MCFActors) ~= "table" or type(MCFActors.List) ~= "function" then
        return nil
    end
    local ok, list = MCF_Invoke(MCFActors.List)
    if not ok or type(list) ~= "table" then return nil end
    for i = 1, #list do
        local snap = list[i]
        if type(snap) == "table" and tonumber(snap.playerId) == pid then
            if type(MCFActors.Get) == "function" then
                local real = MCFActors.Get(snap.id)
                if type(real) == "table" then return real end
            end
            return nil
        end
    end
    return nil
end
function __MCF_SCOPE.P.All()
    local s = __MCF_SCOPE.Shared()
    local out = {}
    for _, rec in pairs(s.byId) do
        __MCF_SCOPE.NormalizeRecord(rec)
        out[#out + 1] = rec
    end
    table.sort(out, function(a, b) return (a.id or 0) < (b.id or 0) end)
    return out
end
-- 2x2 合成格（背包界面左上角那四格）
__MCF_SCOPE.P.CRAFT_SLOTS = 4
-- 工作台合成格（3x3，独立于背包里的 2x2）
-- 和 2x2 一样是共享数据：data.mcfPlayers.byId[key].benchSlots[1..9]
__MCF_SCOPE.P.BENCH_SLOTS = 9
function __MCF_SCOPE.P.BenchSlot(actorOrId, index)
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return nil end
    local rec = __MCF_SCOPE.Shared().byId[key]
    if type(rec) ~= "table" or type(rec.benchSlots) ~= "table" then return nil end
    local slot = math.floor(tonumber(index) or 0)
    if slot < 1 or slot > __MCF_SCOPE.P.BENCH_SLOTS then return nil end
    return rec.benchSlots[slot]
end
-- dur 可选 = 随格携带的耐久（损坏的工具放进工作台 3x3 再取回不回满）；
-- nil 且原格同物品**且数量变少**（残量回写）时保留旧耐久；其余按满耐久
-- （整格换入不带 dur = 新工具，不能继承同物品旧格的旧伤）。
-- ench 可选 = 随格携带的附魔；同上，整格搬工具时必须显式带上，同物品残量回写沿用旧词条。
function __MCF_SCOPE.P.SetBenchSlot(actorOrId, index, item, count, dur, ench)
    local slot = math.floor(tonumber(index) or 0)
    if slot < 1 or slot > __MCF_SCOPE.P.BENCH_SLOTS then return false end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if rec == nil then return false end
    if type(rec.benchSlots) ~= "table" then rec.benchSlots = {} end
    if type(item) ~= "string" or item == "" or (tonumber(count) or 0) <= 0 then
        rec.benchSlots[slot] = nil
    else
        local prev = rec.benchSlots[slot]
        local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
        rec.benchSlots[slot] = {
            item = item,
            count = math.min(maxStack, math.max(1, math.floor(tonumber(count) or 1))),
        }
-- 耐久：只对定义了耐久的物品记录；越界值夹回合法区间（与 SetSlot 同一口径）
        local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
        if maxDur > 0 then
            local d = tonumber(dur)
            if d == nil and type(prev) == "table" and prev.item == item
                and (tonumber(count) or 0) < (tonumber(prev.count) or 0) then
                d = tonumber(prev.dur)
            end
            if d == nil then
                rec.benchSlots[slot].dur = maxDur
            else
                d = math.floor(d)
                if d < 1 then d = 1 end
                if d > maxDur then d = maxDur end
                rec.benchSlots[slot].dur = d
            end
        end
-- 附魔：显式携带优先；同物品且没带时沿用旧词条（合成剩余物残量回写不清词条）
        local keep = EnchValue(ench)
        if keep ~= nil then
            rec.benchSlots[slot].ench = keep
        elseif ench == nil and type(prev) == "table" and prev.item == item and type(prev.ench) == "table" then
            rec.benchSlots[slot].ench = prev.ench
        end
    end
    return true
end
function __MCF_SCOPE.P.ClearBench(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return false end
    rec.benchSlots = {}
    return true
end
-- 工作台 3x3 -> 数组（空格是 false，直接封送给功能模块）
function __MCF_SCOPE.P.BenchGrid(actorOrId)
    local out = {}
    for i = 1, __MCF_SCOPE.P.BENCH_SLOTS do
        local entry = __MCF_SCOPE.P.BenchSlot(actorOrId, i)
        if type(entry) == "table" then
            out[i] = { item = entry.item, count = entry.count }
        else
            out[i] = false
        end
    end
    return out
end
-- 读一格合成格（1..4）；空格返回 nil
function __MCF_SCOPE.P.CraftSlot(actorOrId, index)
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return nil end
    local rec = __MCF_SCOPE.Shared().byId[key]
    if type(rec) ~= "table" or type(rec.craftSlots) ~= "table" then return nil end
    local slot = math.floor(tonumber(index) or 0)
    if slot < 1 or slot > __MCF_SCOPE.P.CRAFT_SLOTS then return nil end
    return rec.craftSlots[slot]
end
-- 写一格合成格；写会顺手清理非法值
-- dur 可选 = 随格携带的耐久（损坏的工具放进合成格再取回不回满）；nil = 按满算
-- ench 可选 = 随格携带的附魔；整格搬附魔物品时必须显式带上，
-- 同物品且没带（残量回写 / 同类合并）时沿用旧词条。
function __MCF_SCOPE.P.SetCraftSlot(actorOrId, index, item, count, dur, ench)
    local slot = math.floor(tonumber(index) or 0)
    if slot < 1 or slot > __MCF_SCOPE.P.CRAFT_SLOTS then return false end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if rec == nil then return false end
    if type(rec.craftSlots) ~= "table" then rec.craftSlots = {} end
    if type(item) ~= "string" or item == "" or (tonumber(count) or 0) <= 0 then
        rec.craftSlots[slot] = nil
    else
        local prev = rec.craftSlots[slot]
        local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
        rec.craftSlots[slot] = {
            item = item,
            count = math.min(maxStack, math.max(1, math.floor(tonumber(count) or 1))),
        }
-- 耐久：只对定义了耐久的物品记录；越界值夹回合法区间（与 SetSlot 同一口径）
        local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
        if maxDur > 0 then
            local d = tonumber(dur)
-- 只在"同物品残量回写"（数量变少）时沿用旧耐久；整格换入按满耐久
            if d == nil and type(prev) == "table" and prev.item == item
                and (tonumber(count) or 0) < (tonumber(prev.count) or 0) then
                d = tonumber(prev.dur)
            end
            if d == nil then
                rec.craftSlots[slot].dur = maxDur
            else
                d = math.floor(d)
                if d < 1 then d = 1 end
                if d > maxDur then d = maxDur end
                rec.craftSlots[slot].dur = d
            end
        end
-- 附魔：显式携带优先；同物品且没带时沿用旧词条
        local keep = EnchValue(ench)
        if keep ~= nil then
            rec.craftSlots[slot].ench = keep
        elseif ench == nil and type(prev) == "table" and prev.item == item and type(prev.ench) == "table" then
            rec.craftSlots[slot].ench = prev.ench
        end
    end
    return true
end
-- 清空一个玩家的合成格（人物被删 / 换局时用）
function __MCF_SCOPE.P.ClearCraft(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return false end
    rec.craftSlots = {}
    return true
end
-- 合成格 -> 数组（数组里空格是 false，方便直接封送给功能模块）
function __MCF_SCOPE.P.CraftGrid(actorOrId)
    local out = {}
    for i = 1, __MCF_SCOPE.P.CRAFT_SLOTS do
        local entry = __MCF_SCOPE.P.CraftSlot(actorOrId, i)
        if type(entry) == "table" then
            out[i] = { item = entry.item, count = entry.count }
        else
            out[i] = false
        end
    end
    return out
end
-- 拾取去重：本机先记，广播回本机时不再加一次；其它端收到后加并记。
function __MCF_SCOPE.P.RecentPickup(dropId)
    local s = __MCF_SCOPE.Shared()
    local t = s.recentPickup
    if type(t) ~= "table" then return false end
    return t[tostring(dropId)] == true
end
-- 新一局开始时清空拾取去重表。
function __MCF_SCOPE.P.ClearPickupLog()
    local s = __MCF_SCOPE.Shared()
    if type(s) ~= "table" then return false end
    s.recentPickup = {}
    return true
end
function __MCF_SCOPE.P.MarkPickup(dropId)
    if dropId == nil then return end
    local s = __MCF_SCOPE.Shared()
    local t = s.recentPickup
    if type(t) ~= "table" then t = {}; s.recentPickup = t end
    t[tostring(dropId)] = true
-- 不让去重表无限涨；超过 512 条直接清空（旧 drop 早已消失）
    local n = 0
    for _ in pairs(t) do n = n + 1; if n > 512 then s.recentPickup = {}; break end end
end
