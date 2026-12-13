-- records：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_records -- 本机模块上下文
-- 词条包串 -> 数字等级表（附魔模块不可用时退回配置里的原值）
local function EnchValueOf(pack, fallback)
    if pack == nil then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function" then
        local ok, value = pcall(MCF_ENCH.Unpack, pack)
        if ok and type(value) == "table" then return value end
    end
    return (type(fallback) == "table") and fallback or nil
end
function __MCF_SCOPE.FillItemList(rec, items)  -- 把规范化后的物品列表按槽位填进记录
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return end
    if type(items) ~= "table" or #items == 0 then return end
    local hFirst, hLast = __MCF_SCOPE.P.HotbarRange()
    local mFirst, mLast = __MCF_SCOPE.P.MainRange()
-- 两段槽位：快捷栏在前，背包主体在后
    local ranges = { { hFirst, hLast }, { mFirst, mLast } }
    for k = 1, #items do
        local spec = items[k]
        local remaining = spec.count
        local maxStack = __MCF_SCOPE.P.MaxStackOf(spec.item)
-- 带词条 / 指定耐久的条目只与同词条同耐久的堆合并，不会并进白板堆
        local pack = __MCF_SCOPE.P.EnchPackOf(spec.ench)
        local specDur = tonumber(spec.dur)
-- 需求 2026-11-22（修复"捡东西不堆叠"）：先**全背包合并**同类未满堆（快捷栏→主体），
-- 再按**快捷栏→主体**的顺序开新堆。旧写法"逐段混合空槽与合并"会让快捷栏的
-- 空槽先抢走物品，背包主体里已有的半堆永远合不上去，观感就是"单独放在一边"。
-- 第一趟：只合并，不开新堆
        for r = 1, #ranges do
            if remaining <= 0 then break end
            local from, to = ranges[r][1], ranges[r][2]
            for i = from, to do
                if remaining <= 0 then break end
                local entry = rec.slots[i]
                if type(entry) == "table" and entry.item == spec.item then
                    local same = true
                    if pack ~= nil then
                        same = (__MCF_SCOPE.P.EnchPackOf(entry.ench) == pack)
                    end
                    if specDur ~= nil then
                        same = same and (tonumber(entry.dur) == specDur)
                    end
                    if same then
                        local cur = math.floor(tonumber(entry.count) or 0)
                        local space = maxStack - cur
                        if space > 0 then
                            local put = math.min(space, remaining)
                            entry.count = cur + put
                            remaining = remaining - put
                        end
                    end
                end
            end
        end
-- 第二趟：只补空槽（快捷栏优先）
        for r = 1, #ranges do
            if remaining <= 0 then break end
            local from, to = ranges[r][1], ranges[r][2]
            for i = from, to do
                if remaining <= 0 then break end
                if rec.slots[i] == nil then
                    local put = math.min(maxStack, remaining)
                    local entry = { item = spec.item, count = put }
                    if specDur ~= nil then entry.dur = specDur end
                    entry.ench = EnchValueOf(pack, spec.ench)
                    rec.slots[i] = entry
                    remaining = remaining - put
                end
            end
        end
    end
end
-- 本局是否起床战争：床战禁用默认物品给予（需求）。
-- 与 scripts/bedwars/deathexp.lua 同款判定 —— 玩家/物品/世界在同一个
-- data 中运行（见 modules/integration.lua 头注），直接读 data.mcfMode。
local function BedwarsActive()
    return type(data) == "table" and tostring(data.mcfMode) == "bedwars"
end
-- 本局是否生存对抗：生存对抗的专属开局物品（黑曜石）按模式给（需求 2026-11-22）。
-- 与 BedwarsActive 同款判定 —— 模式层唯一入口是 data.mcfMode，直接读共同值。
local function SurvivalActive()
    return type(data) == "table" and tostring(data.mcfMode) == "survival"
end
function __MCF_SCOPE.FillStartItems(rec)  -- 记录刚建出来时更直接地按槽位填最稳。
-- 起床战争（需求）：不发开局物品（5 木头 + 60 面包），空手开局走商店。
    if BedwarsActive() then return end
    __MCF_SCOPE.FillItemList(rec, __MCF_SCOPE.ConfiguredStartItems())
-- 生存对抗（需求 2026-11-22）：额外发 SurvivalStartItems（当前配置 = 5 块黑曜石）。
-- 仅开局这一次，复活补发（FillRespawnItems）刻意不带这批 —— 用户要求"初始给"。
    if SurvivalActive() then
        local inv = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            inv = MCFActors.Settings.Inventory
        end
        if type(inv) == "table" and type(inv.SurvivalStartItems) == "table" then
            __MCF_SCOPE.FillItemList(rec, __MCF_SCOPE.NormalizeItemList(inv.SurvivalStartItems))
        end
    end
end
-- 复活补给：复活时补发与开局生成一样的 5 木头 + 60 面包。
-- 注意：这是“补到开局数量”，不是“再发一份”。死亡不掉落 / 半掉档下背包
-- 里本来就有物品，直接 FillItemList 会在原有堆叠上继续加，死几次就刷出
-- 几倍面包 / 木头。TopUpItemList 会先扣掉已有数量，只补差额。
local TopUpItemList
function __MCF_SCOPE.P.FillRespawnItems(rec)  -- 复活时补发开局物品（不含条件包）
-- 起床战争（需求）：复活也不补发默认物品；返回 false 时调用方不会误增
-- inventoryRevision（见 02_survival.lua 的 Revive）。
    if BedwarsActive() then return false end
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return false end
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    if type(inv) ~= "table" then return false end
    TopUpItemList(rec, __MCF_SCOPE.NormalizeItemList(inv.startItems))
    return true
end
-- 条件开局包幂等补发
function __MCF_SCOPE.StartBonusSignature(items)
    if type(items) ~= "table" or #items == 0 then return "" end
    local parts = {}
    for i = 1, #items do
        local spec = items[i]
        if type(spec) == "table" and type(spec.item) == "string" then
            parts[#parts + 1] = spec.item .. ":" .. tostring(math.floor(tonumber(spec.count) or 0))
                .. ":" .. tostring(__MCF_SCOPE.P.EnchPackOf(spec.ench) or "")
        end
    end
    return table.concat(parts, ",")
end
-- 统计某条记录里某物品的总数量（只数背包槽位；护甲/快捷栏都在 slots 里）
-- pack 非空时只数同词条的堆，白板件不算已发
local function CountInSlots(rec, item, pack)
    local total = 0
    if type(rec.slots) ~= "table" then return 0 end
    local n = tonumber(__MCF_SCOPE.P.SLOT_COUNT) or 0
    for i = 1, n do
        local entry = rec.slots[i]
        if type(entry) == "table" and entry.item == item then
            local same = true
            if pack ~= nil then
                same = (__MCF_SCOPE.P.EnchPackOf(entry.ench) == pack)
            end
            if same then total = total + (tonumber(entry.count) or 0) end
        end
    end
    return total
end
-- 按"配置数量 - 已有数量"补齐一批物品；返回实际补了多少件
TopUpItemList = function(rec, items)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    if type(items) ~= "table" or #items == 0 then return 0 end
    local added = 0
    for i = 1, #items do
        local spec = items[i]
        if type(spec) == "table" and type(spec.item) == "string" then
            local want = math.floor(tonumber(spec.count) or 0)
            local pack = __MCF_SCOPE.P.EnchPackOf(spec.ench)
            local have = CountInSlots(rec, spec.item, pack)
            local missing = want - have
            if missing > 0 then
-- 复用 FillItemList 的填槽规则（先快捷栏、再背包主体、按 MaxStackOf 堆叠）
                local before = have
                __MCF_SCOPE.FillItemList(rec, { {
                    item = spec.item, count = missing, dur = spec.dur, ench = spec.ench } })
                added = added + (CountInSlots(rec, spec.item, pack) - before)
            end
        end
    end
    return added
end
function __MCF_SCOPE.EnsureStartBonus(rec)
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return false end
    local inv = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        inv = MCFActors.Settings.Inventory
    end
    if type(inv) ~= "table" then return false end
-- 条件包判定（模式 / 解锁模组）不满足：什么都不发，签名也不写
    local bonus = __MCF_SCOPE.BonusStartItems(inv)
    if type(bonus) ~= "table" or #bonus == 0 then return false end
-- 只补"配置里有、但这条记录还没发过"的那部分：
-- 条件包里每一项都先扣掉记录里已有的数量（见 TopUpItemList）
    local signature = __MCF_SCOPE.StartBonusSignature(bonus)
    if rec.startBonusSignature == signature then return false end
    local added = TopUpItemList(rec, bonus)
    rec.startBonusSignature = signature
    return added > 0
end
function __MCF_SCOPE.EnsureRecord(id)
    if id == nil then return nil end
    local s = __MCF_SCOPE.Shared()
    local key = __MCF_SCOPE.KeyOf(id)
    local rec = s.byId[key]
    if type(rec) ~= "table" then
        rec = {
            id = id,
            inventory = {},
            slots = {},
            slotsInitialized = true,
            hotbar = {},
            online = false,
            updated = 0,
        }
-- 新玩家：发一次开局物品
        MCF_Invoke(__MCF_SCOPE.FillStartItems, rec)
        MCF_Invoke(__MCF_SCOPE.EnsureStartBonus, rec)
        rec.startItemsGiven = true
        s.byId[key] = rec
    elseif __MCF_SCOPE.StartItemsOnce() == false and rec.startItemsGiven ~= true then
        MCF_Invoke(__MCF_SCOPE.FillStartItems, rec)
        MCF_Invoke(__MCF_SCOPE.EnsureStartBonus, rec)
        rec.startItemsGiven = true
    elseif rec.startItemsGiven == nil then
        rec.startItemsGiven = true
    else
-- 记录是**先建后补**的：EnsureRecord 的"新建记录"分支只走一次，而条件包
-- （BonusStartItems）的启用判定是实时问引擎的（ModActive / GetGameMode）。
-- 于是有两条真实路径会让多人局玩家开局只有木头面包：
-- · 记录在本局更早就建出来了（例：别的模组先 EnsureRemoteRecord 过），
-- 那时模式/模组条件还没成立，条件包被跳过；
-- · 存档里本来就带着这条记录（退出重进），startItemsGiven 已是 true，
-- 新建分支再也不会走。
-- EnsureStartBonus **幂等**：按 rec.startBonusSignature 判"这份配置对这条
-- 记录发过没有"，发过就直接返回，只补差额（TopUpItemList 见文件上方）。
-- 所以放在这个 else 分支里对每条已存在的记录也安全 —— 不会复制物品。
        local okTop, topped = MCF_Invoke(__MCF_SCOPE.EnsureStartBonus, rec)
-- 真的补进去了才递增 inventoryRevision：本机预测副本按版本差自动 Rebase，
-- 否则"共同记录里有弓、本机屏幕上还拿着木头面包"（与 FillRespawnItems 同一套）
        if okTop and topped == true then
            MCFNet.BumpInventory(rec)
        end
    end
    return __MCF_SCOPE.NormalizeRecord(rec)
end
-- 取一条玩家记录；actor 或数字 id 都行
function __MCF_SCOPE.P.Record(actorOrId)
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return nil end
    local rec = __MCF_SCOPE.Shared().byId[key]
    if rec == nil then return nil end
    return __MCF_SCOPE.NormalizeRecord(rec)
end
-- 原始记录：不做 NormalizeRecord（不重建聚合、不遍历槽位）。
function __MCF_SCOPE.P.RawRecord(actorOrId)
    if actorOrId == nil then return nil end
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return nil end
    local rec = __MCF_SCOPE.Shared().byId[key]
    if type(rec) ~= "table" then return nil end
    return rec
end
-- 共享编号 / 局号（全部落在 data 里，规则见 API/Forts Lua 同步系统分析与实现规则）
-- 世界序号：data.mcfWorld.serial（由 _MCF 框架的 EnsureWorldSerial 维护）
function __MCF_SCOPE.P.WorldSerial()  -- 向框架读取唯一世界号 不读取人物脚本中不存在的字段
    if type(MCF_CallScript) ~= "function" then return 0 end
    local result = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_api_GetWorldSerial", {}, 0)  -- 框架的共同世界编号
    if type(result) == "table" then result = result.data end
    return math.max(0, math.floor(tonumber(result) or 0))
end
-- 分配人物编号：用共享计数器 data.mcfPlayers.nextId。
function __MCF_SCOPE.P.NextActorId()
    local s = __MCF_SCOPE.Shared()
    local id = math.floor(tonumber(s.nextId) or 1)
    if id < 1 or id > 9999 then id = 1 end
    local client = __MCF_SCOPE.ClientIndex()
    local guard = 0
    while guard < 10000 do
        local key = __MCF_SCOPE.KeyOf(client * 10000 + id)
        if type(s.byId[key]) ~= "table" then break end
        id = id + 1
        if id > 9999 then id = 1 end
        guard = guard + 1
    end
    s.nextId = id + 1
    if s.nextId > 9999 then s.nextId = 1 end
    return id
end
-- 本机客户端是否"本局已经生成过人物"（按 data 判定）。
-- 记录条件：属于本客户端号段、online、且 spawnedSerial == 当前世界序号。
function __MCF_SCOPE.P.HasSpawnedThisMatch()
    local s = __MCF_SCOPE.Shared()
    local serial = __MCF_SCOPE.P.WorldSerial()
    local myClient = __MCF_SCOPE.ClientIndex()
    for _, rec in pairs(s.byId) do
        if type(rec) == "table" then
            local id = tonumber(rec.id)
            local recClient = (id ~= nil) and math.floor(id / 10000) or nil
            if rec.isTestDummy ~= true
                and recClient == myClient and rec.online == true
                and tonumber(rec.spawnedSerial) == serial then
                return true
            end
        end
    end
    return false
end
-- 绝对 teamId（玩家身份）
__MCF_SCOPE.reservedAbs = {}
-- 号段步长（config.lua 的 Settings.PlayerSync.absTeamIdStride）
function __MCF_SCOPE.AbsStride()
    local st = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        st = MCFActors.Settings.PlayerSync
    end
    local raw = nil
    if type(st) == "table" then raw = st.absTeamIdStride end
    local n = math.floor(tonumber(raw) or 1000)
    if n < 10 then n = 10 end
    if n > 100000 then n = 100000 end
    return n
end
__MCF_SCOPE.P.AbsStride = __MCF_SCOPE.AbsStride
-- 某个绝对 teamId 是否已被占用
-- except 排除某条记录（检查自己时传自己）
-- ignoreReserved 忽略本机预占表（把预占号认领进记录时用）
function __MCF_SCOPE.AbsTeamIdTaken(id, except, ignoreReserved)
    id = math.floor(tonumber(id) or 0)
    if id < 1 then return true end
    if ignoreReserved ~= true and __MCF_SCOPE.reservedAbs[id] == true then return true end
    for _, rec in pairs(__MCF_SCOPE.Shared().byId) do
        if type(rec) == "table" and rec ~= except
            and math.floor(tonumber(rec.absTeamId) or 0) == id then
            return true
        end
    end
    return false
end
-- 取 / 分配一个绝对 teamId
-- wanted：调用方指定的号（别的端广播的号 / 记录里已有的号），能用就沿用
function __MCF_SCOPE.P.NextAbsTeamId(wanted)
    local s = __MCF_SCOPE.Shared()
    local id = math.floor(tonumber(wanted) or 0)
    if id >= 1 and not __MCF_SCOPE.AbsTeamIdTaken(id, nil, false) then
        if s.nextTeamId <= id then s.nextTeamId = id + 1 end
        return id
    end
-- 本机号段：[client*stride+1, client*stride+stride-1]
    local stride = __MCF_SCOPE.AbsStride()
    local base = __MCF_SCOPE.ClientIndex() * stride
    for n = 1, stride - 1 do
        local candidate = base + n
        if not __MCF_SCOPE.AbsTeamIdTaken(candidate, nil, false) then
            if s.nextTeamId <= candidate then s.nextTeamId = candidate + 1 end
            return candidate
        end
    end
-- 号段用满（极端情况）：退回全局扫描（只增不减）
    id = math.max(1, math.floor(tonumber(s.nextTeamId) or 1))
    local guard = 0
    while __MCF_SCOPE.AbsTeamIdTaken(id, nil, false) and guard < 1000000 do
        id = id + 1
        guard = guard + 1
    end
    s.nextTeamId = id + 1
    return id
end
-- Ctrl+B：先预占一个号（广播要用），随后由 Register / ClaimAbsTeamId 认领
function __MCF_SCOPE.P.ReserveAbsTeamId(wanted)
    local id = __MCF_SCOPE.P.NextAbsTeamId(wanted)
    __MCF_SCOPE.reservedAbs[id] = true
    return id
end
-- 放弃一个预占号（生成失败 / 广播被丢弃时用）
function __MCF_SCOPE.P.ReleaseAbsTeamId(id)
    id = math.floor(tonumber(id) or 0)
    if id >= 1 then __MCF_SCOPE.reservedAbs[id] = nil end
end
-- 认领一个绝对 teamId 并写进记录
-- wanted：预占号 / 别的端广播的号 / 记录里已有的号
-- except：本记录（唯一性检查时排除自己）
function __MCF_SCOPE.P.ClaimAbsTeamId(wanted, except)
    local id = math.floor(tonumber(wanted) or 0)
    if id >= 1 then
        __MCF_SCOPE.reservedAbs[id] = nil
        if not __MCF_SCOPE.AbsTeamIdTaken(id, except, true) then
            local s = __MCF_SCOPE.Shared()
            if s.nextTeamId <= id then s.nextTeamId = id + 1 end
            return id
        end
    end
    return __MCF_SCOPE.P.NextAbsTeamId()
end
-- 由本机 actor id 推出稳定玩家键：playerId = clientIndex * 10000 + actorId
function __MCF_SCOPE.P.PlayerIdFor(actorId)
    local n = math.floor(tonumber(actorId) or 0)
    if n < 1 or n > 9999 then return nil end
    return __MCF_SCOPE.ClientIndex() * 10000 + n
end
-- Ctrl+B 用：一次性规划"这一次生成"的完整身份
-- 返回 playerId, actorId, absTeamId；任何一个失败返回 nil
function __MCF_SCOPE.P.PlanSpawn()
    local actorId = __MCF_SCOPE.P.NextActorId()
    local playerId = __MCF_SCOPE.P.PlayerIdFor(actorId)
    if playerId == nil then return nil end
    local absTeamId = __MCF_SCOPE.P.ReserveAbsTeamId(nil)
    return playerId, actorId, absTeamId
end
-- 某个玩家记录 / 人物对象的绝对 teamId；没有返回 0
function __MCF_SCOPE.P.AbsTeamIdOf(actorOrId)
    local rec = nil
    if type(actorOrId) == "table" then
        rec = actorOrId.playerRecord or __MCF_SCOPE.P.RawRecord(actorOrId)
        if rec == nil and actorOrId.absTeamId ~= nil then
            return math.floor(tonumber(actorOrId.absTeamId) or 0)
        end
    else
        rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    end
    if type(rec) ~= "table" then return 0 end
    return math.floor(tonumber(rec.absTeamId) or 0)
end
-- 换局：把整张玩家表作废（新一局所有人重新分配身份 / 背包）
function __MCF_SCOPE.P.ResetWorld()
    if type(data) ~= "table" then return false end
    data.mcfPlayers = { nextId = 1, nextTeamId = 1, byId = {}, recentPickup = {} }
-- 预占号是本机内存：换局后旧号全部作废
    __MCF_SCOPE.reservedAbs = {}
    return true
end
-- 本机名下的全部玩家记录（中途加入 / 重进时用来重建人物）
-- 判定：rec.owner == 本机客户端号；老存档没有 owner 时退回 playerId 号段。
function __MCF_SCOPE.P.OwnedByClient()
    local s = __MCF_SCOPE.Shared()
    local myClient = __MCF_SCOPE.ClientIndex()
    local out = {}
    for _, rec in pairs(s.byId) do
        if type(rec) == "table" then
            if rec.isTestDummy ~= true and rec.retired ~= true
                and (type(MCFPlayers.Lifecycle) ~= "table" or type(MCFPlayers.Lifecycle.Current) ~= "function"
                     or MCFPlayers.Lifecycle.Current(rec)) then
                local id = tonumber(rec.id)
                local owner = tonumber(rec.owner)
                if owner == nil and id ~= nil then
                    owner = math.floor(id / 10000)
                end
                if owner == myClient then
                    out[#out + 1] = rec
                end
            end
        end
    end
    table.sort(out, function(a, b)
        return (tonumber(a.absTeamId) or 0) < (tonumber(b.absTeamId) or 0)
    end)
    return out
end
-- 收到别人的生成广播：在 data 里补一条"远端玩家"记录。
-- skin：生成广播带来的初始模型 id（可省略）。别的端建 ghost 时直接用对的样子，
-- 不用等第一条 pose 广播才把默认模型纠正成对方选的皮肤。
function __MCF_SCOPE.P.EnsureRemoteRecord(id, absTeamId, x, y, teamId, skin)
    id = math.floor(tonumber(id) or 0)
    if id < 1 then return nil end
    local s = __MCF_SCOPE.Shared()
    local key = __MCF_SCOPE.KeyOf(id)
    local rec = __MCF_SCOPE.EnsureRecord(id)  -- 所有实例采用同一套开局物品与槽位初始化
    rec.id = id
    rec.owner = math.floor(id / 10000)
    local abs = math.floor(tonumber(absTeamId) or 0)
    if abs >= 1 then rec.absTeamId = abs end
    local nx, ny = tonumber(x), tonumber(y)
    if nx ~= nil and nx == nx then rec.x = nx end
    if ny ~= nil and ny == ny then rec.y = ny end
    local tid = tonumber(teamId)
    if tid ~= nil then rec.teamId = math.floor(tid) end
-- 皮肤：只收登记过的模型 id，坏包 / 未知 id 不写进 data（各端都会回落默认模型）
    if type(skin) == "string" and skin ~= ""
        and MCFActors ~= nil and type(MCFActors.Skin) == "table"
        and type(MCFActors.Skin.Get) == "function"
        and MCFActors.Skin.Get(skin) ~= nil then
        rec.skin = skin
    end
    rec.online = true
    rec.parked = false
    rec.spawnedSerial = __MCF_SCOPE.P.WorldSerial()
    return rec
end
-- 生成人物时登记；同一个 actor id 重复登记保留原背包
function __MCF_SCOPE.P.Register(actor, absTeamId)
    if type(actor) ~= "table" then return nil end
    local id = actor.playerId or __MCF_SCOPE.StablePlayerId(actor)
    if id == nil or id == 0 then return nil end
    actor.playerId = id
    local rec = __MCF_SCOPE.EnsureRecord(id)
    if rec == nil then return nil end
    rec.id = id
-- 身份：绝对 teamId（唯一不重复）+ 属于哪台客户端（重建时判定"是不是我的"）
    rec.absTeamId = __MCF_SCOPE.P.ClaimAbsTeamId(absTeamId or rec.absTeamId or actor.absTeamId, rec)
    rec.owner = math.floor(id / 10000)
    actor.absTeamId = rec.absTeamId
    rec.skin = actor.skinId or rec.skin
    rec.x = actor.x
    rec.y = actor.y
    rec.facing = actor.facing or rec.facing or 1
    rec.hotbar = type(rec.hotbar) == "table" and rec.hotbar or {}
-- 当前手持的工具栏索引（1..slots），重进时要恢复
    rec.hotbarIndex = math.max(1, math.floor(tonumber(rec.hotbarIndex)
        or tonumber(actor.hotbarIndex) or 1))
    actor.hotbarIndex = rec.hotbarIndex
-- 队伍：属于稳定身份的一部分（敌我判定 / 跨端表现都要用），进 data
    rec.teamId = tonumber(actor.teamId) or rec.teamId
-- 本局生成标记：HasSpawnedThisMatch 用它判断"这一局是否已经生成过"
    rec.spawnedSerial = __MCF_SCOPE.P.WorldSerial()
    rec.online = true
-- 人物已经在场：解除"停放"标记（编号可能被 1..9999 循环复用）
    rec.parked = false
    actor.playerRecord = rec
    return rec
end
-- 位置/皮肤/朝向落盘；不必每帧写，调用方按间隔调
function __MCF_SCOPE.P.Save(actor, frame)
    if type(actor) ~= "table" then return false end
    local rec = actor.playerRecord or __MCF_SCOPE.P.Record(actor)
    if rec == nil then rec = __MCF_SCOPE.P.Register(actor) end
    if rec == nil then return false end
    rec.skin = actor.skinId or rec.skin
-- 位置同步必须用**瞬时坐标**：safeX/safeY 是"上一次落地位置"，只在
-- script.lua 的"落地且活着"分支里刷新。生成瞬间或长时间未 grounded 时
-- 它会停在出生点的初值（实测 rec.x=0 / rec.y=-3051），写进共同记录后
-- 共同事件的 reach 校验会把正常挖/放判成 44 格超距 → 什么都做不了。
-- safeX/safeY 仍保留给"退出对局"的存档点用途，这里只在瞬时值无效时兜底。
    local sx, sy = tonumber(actor.x), tonumber(actor.y)
    if sx == nil or sy == nil or sx ~= sx or sy ~= sy then
        sx, sy = tonumber(actor.safeX), tonumber(actor.safeY)
    end
-- 姿态包刚写过坐标时不要再写本机精确值：所有端必须拿同一个量化坐标做怪物索敌，
-- 只有本机每隔 10 帧写一次精确值，会让同一只怪在两端选中不同目标 / 出刀帧错开。
-- 姿态中断超过 6 帧才回退到本机坐标，避免网络停了以后记录永远停在旧位置。
    local nowF = tonumber(type(data) == "table" and data.mcfFrame or nil)
    local poseF = tonumber(rec.poseFrame)
    local poseFresh = actor.isTestDummy ~= true and nowF ~= nil and poseF ~= nil
        and nowF >= poseF and (nowF - poseF) <= 6
    if not poseFresh and sx ~= nil and sy ~= nil and sx == sx and sy == sy then
        rec.x, rec.y = sx, sy
    end
    rec.facing = actor.facing or rec.facing or 1
    rec.anim = tostring(actor.animName or rec.anim or "idle")
    rec.held = tostring(actor.holdItem or rec.held or "")
    if actor.hotbarIndex ~= nil then
        rec.hotbarIndex = math.max(1, math.floor(tonumber(actor.hotbarIndex) or 1))
    end
    rec.updated = tonumber(frame) or rec.updated or 0
    rec.online = true
    return true
end
-- 人物状态的落盘 / 恢复辅助
function __MCF_SCOPE.P.Unpark(actorOrId)
    local rec = __MCF_SCOPE.P.RawRecord(actorOrId)
    if type(rec) ~= "table" then return false end
    rec.parked = false
    rec.online = true
    rec.spawnedSerial = __MCF_SCOPE.P.WorldSerial()
    return true
end
-- 背包加物品：先**全背包合并**同类未满堆（快捷栏→主体），再按快捷栏→主体开新堆。
-- 返回：实际加进去的数量, 发生变化的槽号数组（UI 用它广播同步）。
-- 需求 2026-11-22（修复"捡东西/容器取物不堆叠"）：旧顺序"快捷栏合并→快捷栏空槽→
-- 主体合并→主体空槽"在"主体有半堆 + 快捷栏有空槽"时会把新物品单独开堆放进
-- 快捷栏，主体的半堆合不上去。现在改成两趟全背包扫描：第一趟只合并、第二趟
-- 只补空槽，与原版"先叠堆后开堆"口径一致。工具/护具单格上限 1，天然不参与合并。
function __MCF_SCOPE.P.AddItem(actorOrId, item, count, dur, ench, commit)
    if type(item) ~= "string" or item == "" then return 0, nil end
    count = math.floor(tonumber(count) or 1)
    if count <= 0 then return 0, nil end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if rec == nil then return 0, nil end
    local maxStack = math.max(1, math.floor(tonumber(__MCF_SCOPE.P.MaxStackOf(item)) or 64))
    if item == "experience_orb" then return 0, nil end
    local pack = MCF_ENCH.Pack(ench)
    dur = tonumber(dur)
    if dur and dur <= 0 then dur = nil end
    local remaining, plan, changed = count, {}, {}
    -- 先查能容纳的格子，再认领，最后只写实际获准的数量。
    local function reserve(slot, capacity)
        local add = math.min(capacity, remaining)
        if add <= 0 then return end
        plan[#plan + 1] = { slot = slot, count = add }
        remaining = remaining - add
    end
    local first, last = __MCF_SCOPE.P.HotbarRange()
    local mFirst, mLast = __MCF_SCOPE.P.MainRange()
    -- 先合入完全相同的物品实例，再分配空槽。
    local function scan(from, to, empty)
        for i = from, to do
            if remaining == 0 then break end
            local entry = rec.slots[i]
            if empty then
                if entry == nil then reserve(i, maxStack) end
            elseif entry and entry.item == item and tonumber(entry.dur) == dur and MCF_ENCH.Pack(entry.ench) == pack then
                reserve(i, maxStack - math.max(0, math.floor(tonumber(entry.count) or 0)))
            end
        end
    end
    scan(first, last, false)
    scan(mFirst, mLast, false)
    scan(first, last, true)
    scan(mFirst, mLast, true)
    local grant = count - remaining
    if grant > 0 and commit then grant = math.min(grant, math.max(0, tonumber(commit(grant)) or 0)) end
    local left = grant
    for i = 1, #plan do
        if left <= 0 then break end
        local op = plan[i]
        local entry = rec.slots[op.slot]
        if not entry then
            entry = { item = item, count = 0, dur = dur, ench = MCF_ENCH.Unpack(pack) }
            rec.slots[op.slot] = entry
        end
        local n = math.min(left, op.count)
        entry.count = math.max(0, tonumber(entry.count) or 0) + n
        left = left - n
        changed[#changed + 1] = op.slot
    end
    if grant > 0 then __MCF_SCOPE.SyncAggregate(rec) end
    return grant, changed
end
-- 背包移除物品；数量不够时整次失败，不做部分扣除
function __MCF_SCOPE.P.RemoveItem(actorOrId, item, count)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil or type(rec.inventory) ~= "table" then return false end
    local have = tonumber(rec.inventory[item]) or 0
    count = math.floor(tonumber(count) or 1)
    if count <= 0 or have < count then return false end
    local remaining = count
    for i = 1, __MCF_SCOPE.P.SLOT_COUNT do
        if remaining <= 0 then break end
        local entry = rec.slots[i]
        if type(entry) == "table" and entry.item == item then
            local take = math.min(entry.count, remaining)
            entry.count = entry.count - take
            remaining = remaining - take
            if entry.count <= 0 then rec.slots[i] = nil end
        end
    end
    __MCF_SCOPE.SyncAggregate(rec)
    return remaining == 0
end
function __MCF_SCOPE.P.Count(actorOrId, item)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil or type(rec.inventory) ~= "table" then return 0 end
    return math.floor(tonumber(rec.inventory[item]) or 0)
end
-- 背包列表（聚合）：{ { item=, count= }, ... }，按物品名排序。
-- UI 已经改成直接读 slots；这个接口保留给外部模组。
function __MCF_SCOPE.P.Inventory(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil or type(rec.inventory) ~= "table" then return {} end
    local names = {}
    for item, count in pairs(rec.inventory) do
        if type(item) == "string" and type(count) == "number" and count > 0 then
            names[#names + 1] = item
        end
    end
    table.sort(names)
    local out = {}
    for i = 1, #names do
        out[#out + 1] = { item = names[i], count = rec.inventory[names[i]] }
    end
    return out
end
-- 背包槽位数组（真实数据）：[1] = { item=, count= } 或 nil。
function __MCF_SCOPE.P.Slots(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return {} end
    return rec.slots
end
-- 读单格；不触发整表重建（悬停提示每帧都会读，不能太贵）。
function __MCF_SCOPE.P.Slot(actorOrId, index)
    local id = actorOrId
    if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
    local key = __MCF_SCOPE.KeyOf(id)
    if key == nil then return nil end
    local rec = __MCF_SCOPE.Shared().byId[key]
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return nil end
    local slot = tonumber(index)
    if slot == nil then return nil end
    slot = math.floor(slot)
    if slot < 1 or slot > __MCF_SCOPE.P.SLOT_COUNT then return nil end
    return rec.slots[slot]
end
-- 写单格（UI 本地操作 + 远端同步事件共用）。
-- 附魔数据规范值：包串 / 表 -> 数字等级表；空与非法输入归一成 nil
local function EnchValue(ench)
    if ench == nil then return nil end
    if type(ench) == "string" then
        if ench == "" then return nil end
        if type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function" then
            return MCF_ENCH.Unpack(ench)
        end
        return nil
    end
    if type(ench) ~= "table" or next(ench) == nil then return nil end
    if type(MCF_ENCH) == "table" and type(MCF_ENCH.Clone) == "function" then
        return MCF_ENCH.Clone(ench)
    end
    return ench
end
-- 同组脚本（03_inventory 的护具 / 合成格 / 工作台 / 副手写入口）共用同一份规范值转换：
-- 包串解包、表克隆，保证"搬运过来的附魔表"不会和源槽位共享引用。
__MCF_SCOPE.EnchValue = EnchValue
-- dur 可选：写带耐久的物品时把当前耐久一起带上（弩装填换 id 等整格重写
-- 路径必须显式搬运，不传 = 满耐久，由惰性初始化兜底）。
-- ench 可选：附魔数据（数字等级表或包串）。调用方没带且物品没换时保留旧附魔，
-- 整格换物品 / 清空才清掉，防止通用的整格重写路径把附魔洗掉。
function __MCF_SCOPE.P.SetSlot(actorOrId, index, item, count, dur, ench)
    local slot = tonumber(index)
    if slot == nil then return false end
    slot = math.floor(slot)
    if slot < 1 or slot > __MCF_SCOPE.P.SLOT_COUNT then return false end
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then
        local id = actorOrId
        if type(actorOrId) == "table" then id = actorOrId.playerId or actorOrId.id end
        rec = __MCF_SCOPE.EnsureRecord(id)
    end
    if rec == nil then return false end
    local prev = rec.slots[slot]  -- 重建前先留旧条目：同物品重写要沿用旧附魔
    if type(item) ~= "string" or item == "" or (tonumber(count) or 0) <= 0 then
        rec.slots[slot] = nil
    else
        local maxStack = __MCF_SCOPE.P.MaxStackOf(item)
        rec.slots[slot] = {
            item = item,
            count = math.min(maxStack, math.max(1, math.floor(tonumber(count) or 1))),
        }
-- 耐久：只对定义了耐久的物品记录；越界值夹回合法区间
        local maxDur = __MCF_SCOPE.P.MaxDurOf(item)
        if maxDur > 0 then
            local d = tonumber(dur)
            if d == nil then
                rec.slots[slot].dur = maxDur
            else
                d = math.floor(d)
                if d < 1 then d = 1 end
                if d > maxDur then d = maxDur end
                rec.slots[slot].dur = d
            end
        end
-- 附魔：显式携带优先；同一件物品且调用方没带时沿用旧值
        local keep = EnchValue(ench)
        if keep ~= nil then
            rec.slots[slot].ench = keep
        elseif ench == nil and type(prev) == "table" and prev.item == item
            and type(prev.ench) == "table" then
            rec.slots[slot].ench = prev.ench
        end
    end
    __MCF_SCOPE.SyncAggregate(rec)
    return true
end
-- 读单格耐久（惰性初始化）：entry.dur 没写就按满耐久补上并写回。
-- 之后所有创建路径（合成 / 商店 / 拾取 / 开局物品）都不用单独发耐久。
-- 返回 剩余耐久, 上限；无耐久定义的物品返回 0, 0。
function __MCF_SCOPE.P.SlotDur(actorOrId, index)
    local entry = __MCF_SCOPE.P.Slot(actorOrId, index)
    if type(entry) ~= "table" then return 0, 0 end
    local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
    if maxDur <= 0 then return 0, 0 end
    local dur = tonumber(entry.dur)
    if dur == nil then
        entry.dur = maxDur
        return maxDur, maxDur
    end
    dur = math.floor(dur)
    if dur < 1 then return 0, maxDur end
    if dur > maxDur then
        entry.dur = maxDur
        return maxDur, maxDur
    end
    return dur, maxDur
end
-- 写单格耐久（只改字段不重建格）：entry 必须已存在；返回是否生效。
function __MCF_SCOPE.P.SetSlotDur(actorOrId, index, dur)
    local entry = __MCF_SCOPE.P.Slot(actorOrId, index)
    if type(entry) ~= "table" then return false end
    local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
    if maxDur <= 0 then return false end
    local d = math.floor(tonumber(dur) or 0)
    entry.dur = d
    return true
end
-- 写单格附魔（只改字段不重建格）：ench 为数字等级表或包串，nil 清空。
-- 拾取带附魔掉落 / 铁砧写结果用；随物品事务同步到各端。
function __MCF_SCOPE.P.SetSlotEnch(actorOrId, index, ench)
    local entry = __MCF_SCOPE.P.Slot(actorOrId, index)
    if type(entry) ~= "table" then return false end
    local e = EnchValue(ench)
    if e == nil then
        entry.ench = nil
        return true
    end
    entry.ench = e
    return true
end
-- 扣一件背包槽物品的耐久（本机预测写 / 共同事件都可用，随物品事务同步到各端）：
-- amount 至少扣 1，归零清槽；无耐久定义的物品不动。返回是否生效。
-- 耐久（unbreaking）：本地预测链也按概率跳过耐久损失。
-- 这里只影响本机预测；最终共同记录仍由 shared_damage_item 的统一结算覆盖。
local function __MCF_UnbreakingLoss(entry, amount)
    local ench = EnchValue(entry and entry.ench)
    local lv = math.floor(tonumber(ench and ench.unbreaking) or 0)
    if lv <= 0 then return amount end
    if lv > 3 then lv = 3 end
    local out = 0
    for i = 1, amount do
        local r = 1
        if type(GetRandomFloatLocal) == "function" then
            local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
            if ok and type(v) == "number" and v == v then r = v end
        end
        if r >= (1 / (lv + 1)) then out = out + 1 end
    end
    return out
end
function __MCF_SCOPE.P.DamageSlotDur(actorOrId, index, amount)
-- 起床战争局禁用耐久系统：本机预测路径（弓 / 弩 / 钓鱼竿 / 打火石）一并跳过
    if __MCF_SCOPE.P.DurabilityDisabled() == true then return false end
    local entry = __MCF_SCOPE.P.Slot(actorOrId, index)
    if type(entry) ~= "table" then return false end
    local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
    if (maxDur or 0) <= 0 then return false end
    local dur = math.floor(tonumber(entry.dur) or maxDur)
    amount = math.max(1, math.floor(tonumber(amount) or 1))
    amount = __MCF_UnbreakingLoss(entry, amount)
    if amount <= 0 then return true end
    dur = dur - amount
    if dur <= 0 then
        return __MCF_SCOPE.P.SetSlot(actorOrId, index, nil, 0)
    end
    return __MCF_SCOPE.P.SetSlotDur(actorOrId, index, dur)
end
-- 设置快捷栏（1..9）对应的物品名；nil = 清空
function __MCF_SCOPE.P.SetHotbar(actorOrId, slot, item)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return false end
    slot = math.floor(tonumber(slot) or 0)
    if slot < 1 or slot > 9 then return false end
    rec.hotbar = type(rec.hotbar) == "table" and rec.hotbar or {}
    rec.hotbar[slot] = item
    return true
end
function __MCF_SCOPE.P.Hotbar(actorOrId)
    local rec = __MCF_SCOPE.P.Record(actorOrId)
    if rec == nil then return {} end
    return rec.hotbar or {}
end
-- 当前手持的工具栏索引（1..slots）
