-- inventory：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
function __MCF_SCOPE.DropOverflowToGround(item, count, key, actor)
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    if type(MCFActors) ~= "table" or type(MCFActors.BroadcastDrop) ~= "function" then
        __MCF_SCOPE.EmitFile("take-to-bag: 没有 BroadcastDrop，装不下的物品留在容器里")
        return 0
    end
    if actor == nil then
        actor = MCFActors.GetControlled and MCFActors.GetControlled() or nil
    end
    if actor == nil then
        __MCF_SCOPE.EmitFile("take-to-bag: 找不到人物（已脱离操控），装不下的物品留在容器里")
        return 0
    end
    local unit = tonumber(actor.unit) or 128
    local up = 1
    if type(MCFActors.Control) == "table" then
        local v = MCFActors.Control.UpSign
        if v == 1 or v == -1 then up = v end
    end
    local x, y = tonumber(actor.x), tonumber(actor.y)
    if x == nil or y == nil then
        __MCF_SCOPE.EmitFile("take-to-bag: 人物没有坐标，装不下的物品留在容器里")
        return 0
    end
-- 丢在人物脚底上方、朝面向方向抛出去（和工作台 / Q 键丢物品同一套参数）
    local vx = (tonumber(actor.facing) or 1) * unit * 4.2
    local vy = up * unit * 1.2
    __MCF_SCOPE.State.dropKeySeq = (__MCF_SCOPE.State.dropKeySeq or 0) + 1
    local dropKey = string.format("st:%s:%s:%s", tostring(key), tostring(__MCF_SCOPE.State.dropKeySeq), tostring(item))
    local ok, ret = MCF_Invoke(MCFActors.BroadcastDrop, item, count, x, y + up * unit * 1.45,
        dropKey, vx, vy)
    if not ok or ret ~= true then
        __MCF_SCOPE.EmitFile("take-to-bag: 掉落排队失败 item=" .. tostring(item) .. " n=" .. tostring(count)
            .. " ok=" .. tostring(ok) .. " ret=" .. tostring(ret))
        return 0
    end
    return count
end
-- 跨模组"关面板退款"幂等缓存
-- station 在按键回调里调 mcf_players_take_to_bag 时，跨脚本编组偶发返回 nil
-- （见函数注释），station 会把这摞物品记进 closeBag 逐帧重试 —— 可东西
-- 其实已经进背包了，重试就是第二份。调用方给一个稳定 refundKey，同一批
-- 物品只真正入账一次；没入账（added+dropped==0）不缓存，允许下次重试。
__MCF_SCOPE.REFUND_CACHE_MAX = 64
function __MCF_SCOPE.RefundCacheStore()  -- 懒建缓存与 FIFO 顺序表
    __MCF_SCOPE.State.refundCache = __MCF_SCOPE.State.refundCache or {}
    __MCF_SCOPE.State.refundOrder = __MCF_SCOPE.State.refundOrder or {}
    return __MCF_SCOPE.State.refundCache, __MCF_SCOPE.State.refundOrder
end
function __MCF_SCOPE.RefundCacheGet(refundKey, item, count)
    if type(refundKey) ~= "string" or refundKey == "" then return nil end
    local cache = __MCF_SCOPE.RefundCacheStore()
    local hit = cache[refundKey]
-- 数量也要对上：部分成功之后调用方会带着更小的剩余量重试，那一批必须真加。
    if type(hit) ~= "table" or hit.item ~= item or (tonumber(hit.count) or 0) ~= count then return nil end
    return { added = tonumber(hit.added) or 0, dropped = tonumber(hit.dropped) or 0,
        key = hit.key, cached = true }
end
function __MCF_SCOPE.RefundCachePut(refundKey, item, count, result)
    if type(refundKey) ~= "string" or refundKey == "" or type(result) ~= "table" then return end
    if (tonumber(result.added) or 0) + (tonumber(result.dropped) or 0) <= 0 then return end
    local cache, order = __MCF_SCOPE.RefundCacheStore()
    if cache[refundKey] == nil then
        order[#order + 1] = refundKey
    end
    cache[refundKey] = { item = item, count = count, added = result.added, dropped = result.dropped, key = result.key }
    while #order > __MCF_SCOPE.REFUND_CACHE_MAX do
        local old = table.remove(order, 1)
        if old ~= nil then cache[old] = nil end
    end
end
-- 从容器（箱子/熔炉）拿起物品：**先进背包，装不下的立刻丢到地上**。
-- dur（可选）：这摞物品的耐久（需求 2026-11-22：容器里的工具搬回背包时带上，
-- 广播前写到第一个进包槽位，其它端经格子广播拿到同一份耐久）。
-- 返回 { added = 进背包数量, dropped = 掉在地上数量, key = 玩家键 }
function mcf_players_take_to_bag(item, count, id, refundKey, dur)
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then return { added = 0, dropped = 0 } end
    local cached = __MCF_SCOPE.RefundCacheGet(refundKey, item, count)
    if cached ~= nil then
        __MCF_SCOPE.EmitFile(string.format("take-to-bag cached refund=%s item=%s added=%d dropped=%d",
            tostring(refundKey), tostring(item), cached.added, cached.dropped))
        return cached
    end
    if MCFPlayers == nil or MCFPlayers.AddItem == nil then return { added = 0, dropped = 0 } end
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if key == nil then
        actor = __MCF_SCOPE.ResolvePlayer(nil)
        key = actor ~= nil and (actor.playerId or actor.id) or nil
    end
    if key == nil then
        __MCF_SCOPE.EmitFile("take-to-bag: 解析不到玩家键 id=" .. tostring(id))
        return { added = 0, dropped = 0 }
    end
    if type(MCFPlayers.Record) == "function" then
        local okRec, rec = pcall(MCFPlayers.Record, key)
        if not okRec or type(rec) ~= "table" then
            __MCF_SCOPE.EmitFile("take-to-bag: 玩家记录不存在 key=" .. tostring(key) .. " item=" .. tostring(item))
            return { added = 0, dropped = 0, key = tostring(key) }
        end
    end
    local added, changed = MCFPlayers.AddItem(key, item, count)
    added = math.floor(tonumber(added) or 0)
    if added < 0 then added = 0 end
    if added > count then added = count end
-- 需求 2026-11-22：耐久写到第一个真正进包的槽位（必须在 BroadcastSlots 之前，
-- 否则其它端经格子广播收到的是满耐久）；工具单格堆叠，首槽即它。
    if added > 0 and dur ~= nil and type(MCFPlayers.SetSlotDur) == "function" then
        local slots = type(MCFPlayers.Slots) == "function" and MCFPlayers.Slots(key) or nil
        if type(slots) == "table" and type(changed) == "table" then
            for i = 1, #changed do
                local entry = slots[changed[i]]
                if type(entry) == "table" and entry.item == item then
                    MCF_Invoke(MCFPlayers.SetSlotDur, key, changed[i], dur)
                    break
                end
            end
        end
    end
    if added > 0 then __MCF_SCOPE.BroadcastSlots(key, changed) end
    local dropped = 0
    local unplaced = count - added
    if unplaced > 0 then
        dropped = __MCF_SCOPE.DropOverflowToGround(item, unplaced, key, actor)
    end
    __MCF_SCOPE.EmitFile(string.format("take-to-bag item=%s want=%d added=%d dropped=%d unplaced=%d key=%s refund=%s",
        tostring(item), count, added, dropped, count - added - dropped, tostring(key),
        tostring(refundKey)))
    local result = { added = added, dropped = dropped, key = tostring(key) }
    __MCF_SCOPE.RefundCachePut(refundKey, item, count, result)
    return result
end
-- 调用方专用：跨脚本返回值被编组吞成 nil 时，按退款编号取回“真正入账了多少”。
-- 返回 nil = 这批根本没送到（可以安全重试）；返回表 = 已经入账这么多，别再搬第二次。
function mcf_players_take_result(refundKey, item, count)
    local key = refundKey
    if type(key) ~= "string" or key == "" then return nil end
    return __MCF_SCOPE.RefundCacheGet(key, item, math.floor(tonumber(count) or 0))
end
function actors_inventory_remove(id, item, count)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.RemoveItem == nil then return false end
    local touched = {}
    local slots = MCFPlayers.Slots(key)
    local slotCount = tonumber(MCFPlayers.SLOT_COUNT) or 36
    if type(slots) == "table" then
        for i = 1, slotCount do
            local e = slots[i]
            if type(e) == "table" and e.item == item then touched[#touched + 1] = i end
        end
    end
    local before = {}
    for i = 1, #touched do
        local e = slots[touched[i]]
        before[touched[i]] = type(e) == "table" and (tonumber(e.count) or 0) or 0
    end
    local ok = MCFPlayers.RemoveItem(key, item, count)
    if ok then
        local changed = {}
        for i = 1, #touched do
            local slot = touched[i]
            local e = slots[slot]
            local nowCount = type(e) == "table" and (tonumber(e.count) or 0) or 0
            if nowCount ~= (before[slot] or 0) then changed[#changed + 1] = slot end
        end
        __MCF_SCOPE.BroadcastSlots(key, changed)
    end
    if ok and MCFPlayers.UI ~= nil then MCF_Invoke(MCFPlayers.UI.Refresh, actor) end
    return ok
end
-- 打开/关闭背包
-- show 省略 = 切换；id 省略 = 当前操控人物。
function actors_inventory_panel(show, id)
    if MCFPlayers == nil or MCFPlayers.UI == nil then return false end
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if show == false then
        MCF_Invoke(MCFPlayers.UI.Show, actor, false)
        return true
    end
    if not __MCF_SCOPE.Actors.IsAlive(actor) then
        MCF_Invoke(MCFPlayers.UI.Close)
        return false
    end
    local ok, result = MCF_Invoke(MCFPlayers.UI.Show, actor, show)
    return ok and result == true
end
function actors_inventory_visible()
    return MCFPlayers ~= nil and MCFPlayers.UI ~= nil and MCFPlayers.UI.visible == true
end
-- 背包总格数（其它模组算"快捷栏第 n 格"时要用真实值）
function actors_inventory_slot_count()
    if MCFPlayers == nil then return 36 end
    local n = tonumber(MCFPlayers.SLOT_COUNT)
    if n == nil or n < 1 then n = 36 end
    return math.floor(n)
end
-- 手动触发一次附近拾取（调试/外部脚本用）
function actors_pickup_now(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil or MCFPlayers == nil or MCFPlayers.Pickup == nil then
        return 0
    end
    return MCFPlayers.Pickup.Tick(actor, 0)
end
function actors_drop_selected(all)
    return __MCF_SCOPE.Actors.DropSelected(all == true)
end
-- 三属性接口（生命 / 饱食度 / 护甲）
-- 三条属性的当前值：{ health, healthMax, hunger, hungerMax, armor, armorMax, dead }
-- id 省略 = 当前操控人物；查不到返回 false
function actors_vitals(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if MCFPlayers == nil or MCFPlayers.Vitals == nil then return false end
    local V = MCFPlayers.Vitals
    if actor == nil then return false end
    local v = V.Get(actor)
    if type(v) ~= "table" then return false end
    local s = V.settings or {}
    return {
        health = v.hp,
        healthMax = v.hpMax,
        hunger = v.hunger,
        hungerMax = v.hungerMax,
        armor = V.Armor(actor),
        armorMax = s.armorMax or 20,
        dead = v.dead == true,
    }
end
-- 单条属性；key = "health" / "hunger" / "armor"（也接受 hp / food / defense）
-- 查不到返回 false
function actors_vitals_get(id, key)
    local info = actors_vitals(id)
    if info == false then return false end
    if key == "hp" then key = "health" end
    if key == "food" then key = "hunger" end
    if key == "defense" then key = "armor" end
    local value = info[key]
    if value == nil then return false end
    return value
end
-- 扣血（护甲会减免）；返回 true = 消息已发出
function actors_vitals_damage(id, amount, source)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    return MCFPlayers.Vitals.HurtLocal(actor, tonumber(amount) or 0,
        tostring(source or "script"), __MCF_SCOPE.State.sharedFrame or 0) == true
end
-- 回血 / 加饱食度：直接写共享 data
function actors_vitals_heal(id, amount)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    local pid = actor.playerId or actor.id
    return MCFPlayers.Vitals.ApplyHeal(pid, tonumber(amount) or 0) > 0
end
function actors_vitals_feed(id, amount)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    local pid = actor.playerId or actor.id
    return MCFPlayers.Vitals.ApplyFood(pid, tonumber(amount) or 0) > 0
end
-- 手上物品的近战伤害（空手返回 fistDamage）
function actors_held_damage(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    return MCFPlayers.Vitals.HeldDamage(actor)
end
-- 手动挥一次（和鼠标左键同款）；返回 true = 已执行攻击判定
function actors_attack()
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    return MCFPlayers.Vitals.Attack(actor, __MCF_SCOPE.State.sharedFrame or 0,
        __MCF_SCOPE.State.nowSec) == true
end
-- 手动吃一个（和 F 键同款）；返回 true = 真的吃掉了一个
function actors_eat()
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) or MCFPlayers == nil or MCFPlayers.Vitals == nil then
        return false
    end
    return MCFPlayers.Vitals.Eat(actor, __MCF_SCOPE.State.sharedFrame or 0) == true
end
-- 命中同步事件入口已统一到 scripts/player/actions_sync.lua 的 MCF_PlayerVitalsHit
-- （带幂等 / generation / 保护门校验；本模块先装载，同名全局会被那边覆盖，
-- 这里不再定义裸入口，避免留下一条绕过校验的旧路径）。
function MCF_PlayerVitalsEat(params)
    if MCFPlayers == nil or MCFPlayers.Vitals == nil then return end
    MCF_Invoke(MCFPlayers.Vitals.OnEat, params)
end
-- [Codex 2026-11-20] Shared sprint exhaustion event.
function MCF_HungerSprint(params)
    if MCFPlayers == nil or MCFPlayers.Vitals == nil then return end
    MCF_Invoke(MCFPlayers.Vitals.OnHungerSprint, params)
end
-- 手动复活（Ctrl+B）：所有端收到同一条 "playerId|seq"，同帧把人救起来。
function MCF_PlayerVitalsRevive(params)
    if MCFPlayers == nil or MCFPlayers.Vitals == nil then return end
    MCF_Invoke(MCFPlayers.Vitals.OnRevive, params, __MCF_SCOPE.State.sharedFrame or 0)
end
-- 弓箭同步事件入口
function MCF_ArrowShot(params)
    local R = (MCFModules ~= nil) and MCFModules.ranged or nil
    if R == nil or type(R.Sync) ~= "table" then return end
    if type(R.Sync.OnShot) ~= "function" then return end
    MCF_Invoke(R.Sync.OnShot, params)
end
function MCF_ArrowGone(params)
    local R = (MCFModules ~= nil) and MCFModules.ranged or nil
    if R == nil or type(R.Sync) ~= "table" then return end
    if type(R.Sync.OnGone) ~= "function" then return end
    MCF_Invoke(R.Sync.OnGone, params)
end
-- 三叉戟随附字段（耐久 / 附魔）同步事件入口。
-- params = "发射键|耐久|附魔包"；各端写共同表，重进端靠 data 快照恢复。
function MCF_TridentMeta(params)
    local R = (MCFModules ~= nil) and MCFModules.ranged or nil
    if R == nil or type(R.Sync) ~= "table" then return end
    if type(R.Sync.OnTridentMeta) ~= "function" then return end
    MCF_Invoke(R.Sync.OnTridentMeta, params)
end
MCFPlayers.Internal = {
    Actors = __MCF_SCOPE.Actors, State = __MCF_SCOPE.State, Anim = __MCF_SCOPE.Anim, Control = __MCF_SCOPE.Control, Emit = __MCF_SCOPE.Emit,
    Settings = __MCF_SCOPE.Settings, Config = __MCF_SCOPE.Config, Actor = __MCF_SCOPE.Actor, CallFramework = __MCF_SCOPE.CallFramework,
    DummyKeysAllowed = __MCF_SCOPE.DummyKeysAllowed, DebugKeysOn = __MCF_SCOPE.DebugKeysOn,
    WorldSerialNumber = __MCF_SCOPE.WorldSerialNumber,
}
