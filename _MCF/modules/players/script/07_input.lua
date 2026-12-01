-- input：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
function mcf_players_hotkey_state()  -- 快捷键面板用：返回当前角色操控状态
    local controlled = (__MCF_SCOPE.State.controlled ~= nil)
    local debugKeys = false
    if type(__MCF_SCOPE.DebugKeysOn) == "function" then
        local ok, value = MCF_Invoke(__MCF_SCOPE.DebugKeysOn)
        if ok then debugKeys = (value == true) end
    end
    local anyOpen = false
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.AnyOpen) == "function" then
        anyOpen = (MCFPlayers.UIState.AnyOpen() == true)
    end
    return {
        controlled = controlled,
        debugKeys = debugKeys,
        anyOpen = anyOpen,
    }
end
function MCFActors.OnControlActivated(name, code, doubleClick)
    if type(name) ~= "string" then return false end
-- 快捷栏：每格的透明按钮 + 右侧“滚轮·缩放/选格”按钮
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
        and type(MCFPlayers.UI.Hotbar) == "table"
        and type(MCFPlayers.UI.Hotbar.OnControlActivated) == "function" then
        local okHot, handled = MCF_Invoke(MCFPlayers.UI.Hotbar.OnControlActivated, name)
        if okHot and handled == true then return true end
    end
-- 工作台界面按钮
    if MCFPlayers ~= nil and MCFPlayers.Workbench ~= nil
        and type(MCFPlayers.Workbench.OnControlActivated) == "function" then
        local ok, handled = MCF_Invoke(MCFPlayers.Workbench.OnControlActivated, name)
        if ok and handled == true then return true end
    end
-- 酿造台界面按钮（modules/potions/08_brew_ui.lua）
-- 关闭钮是 AddTextButtonControl 建的，点击由引擎吞掉后只走控件回调；
-- actors_entry 的 Dispatch 也会派发到 MCFPotions，这里补一次是为了不依赖
-- 派发顺序（重复调用是幂等的：第二次 UI.visible 已为 false，直接返回）。
    if type(MCFPotions) == "table"
        and type(MCFPotions.OnControlActivated) == "function" then
        local okBrew, brewHandled = MCF_Invoke(MCFPotions.OnControlActivated, name)
        if okBrew and brewHandled == true then return true end
    end
-- 皮肤面板翻页按钮
    if name == __MCF_SCOPE.SKIN_PG_PREV then
        __MCF_SCOPE.Actors.SkinPage(-1)
        return true
    end
    if name == __MCF_SCOPE.SKIN_PG_NEXT then
        __MCF_SCOPE.Actors.SkinPage(1)
        return true
    end
    local skinId = __MCF_SCOPE.State.skinPanel.buttons[name]
    if skinId ~= nil then
        __MCF_SCOPE.Actors.SetSkin(skinId)
        return true
    end
-- 点面板背景不要穿透到游戏
    if name == __MCF_SCOPE.SKIN_PANEL_NAME then return true end
    return false
end
-- 放置方块：物品消耗
-- 当前选中快捷栏格对应的背包槽号；没有人物/没有快捷栏时返回 nil
function __MCF_SCOPE.Actors.SelectedBagSlot(actor)
    if not __MCF_SCOPE.Actors.IsAlive(actor) then return nil end
    local hotbar = nil
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
        hotbar = MCFPlayers.UI.Hotbar
    end
    if type(hotbar) ~= "table" or type(hotbar.SelectedBagSlot) ~= "function" then
        return nil
    end
    return hotbar.SelectedBagSlot(actor)
end
-- 广播一格背包：所有端幂等覆盖（和 UI 里的 BroadcastSlot 同一协议）
-- 需求 2026-11-22：payload 追加第 5 段耐久（空串 = 无耐久定义）——
-- 修复"容器面板挪一下工具耐久就回满"：其它端覆盖同一格时不再丢耐久。
function __MCF_SCOPE.Actors.BroadcastSlot(playerId, slot)
    if type(SendScriptEvent) ~= "function" or playerId == nil then return end
    local entry = MCFPlayers ~= nil and MCFPlayers.Slot(playerId, slot) or nil
    local item = ""
    local count = 0
    local dur = ""  -- 第 5 段：当前耐久（空串 = 不带耐久，惰性回满）
    if type(entry) == "table" then
        item = tostring(entry.item or "")
        count = math.floor(tonumber(entry.count) or 0)
        local d = tonumber(entry.dur)
        if d ~= nil then dur = tostring(math.floor(d)) end
    end
    local payload = tostring(playerId) .. "|" .. tostring(slot) .. "|"
        .. item .. "|" .. tostring(count) .. "|" .. dur
    MCF_Invoke(SendScriptEvent, "MCF_PlayerInventorySet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
end
-- 护具槽广播：params = "playerId|slot|item"（item 为空 = 脱下）
function __MCF_SCOPE.Actors.BroadcastArmor(playerId, slot)
    if type(SendScriptEvent) ~= "function" or playerId == nil then return end
    local item = ""
    if MCFPlayers ~= nil and type(MCFPlayers.WornSlot) == "function" then
        item = tostring(MCFPlayers.WornSlot(playerId, slot) or "")
    end
    local payload = tostring(playerId) .. "|" .. tostring(slot) .. "|" .. item
    MCF_Invoke(SendScriptEvent, "MCF_PlayerArmorSet",
        string.format("%q", payload), MCF_Target("_mcf_players"), true)
end
-- 背包脏格同步：把本机背包里"变过的格"逐格广播出去
function __MCF_SCOPE.Actors.SyncInventorySlots(force)
    local ctl = __MCF_SCOPE.State.controlled
    if ctl == nil then return 0 end
    if MCFPlayers == nil or type(MCFPlayers.Slot) ~= "function" then return 0 end
    local pid = ctl.playerId or ctl.id
    if pid == nil then return 0 end
    local total = math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 36)
    if total <= 0 or total > 64 then total = 36 end
    local sig = __MCF_SCOPE.State.invSig
    if type(sig) ~= "table" or __MCF_SCOPE.State.invSigPid ~= pid then
        sig = {}
        __MCF_SCOPE.State.invSig = sig
        __MCF_SCOPE.State.invSigPid = pid
        force = true
    end
    local pending = __MCF_SCOPE.State.invPending
    if type(pending) ~= "table" then
        pending = {}
        __MCF_SCOPE.State.invPending = pending
    end
    for i = 1, total do
        local entry = MCFPlayers.Slot(pid, i)
        local s = ""
        if type(entry) == "table" and entry.item ~= nil and entry.item ~= "" then
            s = tostring(entry.item) .. ":"
                .. tostring(math.floor(tonumber(entry.count) or 0))
        end
        if sig[i] ~= s then
            sig[i] = s
            pending[i] = true
        end
    end
    if force then
        for i = 1, total do pending[i] = true end
    end
    local sent = 0
    for i = 1, total do
        if sent >= 8 then break end
        if pending[i] == true then
            pending[i] = nil
            MCF_Invoke(__MCF_SCOPE.Actors.BroadcastSlot, pid, i)
            sent = sent + 1
        end
    end
    return sent
end
-- 掉落全部物品（死亡掉落，也可以被别的模组当工具函数调）
function __MCF_SCOPE.Actors.DropAll(actor, keyPrefix)
    if type(actor) ~= "table" then return 0 end
    if MCFPlayers == nil or type(MCFPlayers.Slot) ~= "function"
        or type(MCFPlayers.SetSlot) ~= "function" then
        return 0
    end
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return 0 end
    local unit = tonumber(actor.unit) or 128
    if unit <= 0 then unit = 128 end
    local up = 1
    if type(__MCF_SCOPE.Actors.UpSign) == "function" then
        up = tonumber(__MCF_SCOPE.Actors.UpSign()) or 1
        if up >= 0 then up = 1 else up = -1 end
    end
    local prefix = type(keyPrefix) == "string" and keyPrefix or "death:"
    local total = math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 36)
    local pid = actor.playerId or actor.id
    local dropped = 0
    for i = 1, total do
        local entry = MCFPlayers.Slot(actor, i)
        if type(entry) == "table" then
            local item = tostring(entry.item or "")
            local count = math.floor(tonumber(entry.count) or 0)
            if item ~= "" and count > 0 then
                local j = ((i * 37) % 11) / 10 - 0.5
                local x = ax + j * unit * 1.2
                local y = ay + up * unit * 0.35
-- 死亡掉落传 0：不额外加延迟（统一由 config 的 PickupDelaySeconds = 1 秒兜底，
-- 也就是"任何掉落生成后 1 秒内谁都捡不起"，见 02_simulation 的 EffectivePickupDelay）
-- 耐久跟着掉落走：整格丢出带上这一格的耐久；附魔同样随掉落保留
                if __MCF_SCOPE.Actors.BroadcastDrop(item, count, x, y,
                    prefix .. tostring(i) .. ":", j * unit * 5.0, up * unit * 1.4, 0, entry.dur, entry.ench) then
                    MCFPlayers.SetSlot(actor, i, "", 0)
                    if pid ~= nil then MCF_Invoke(__MCF_SCOPE.Actors.BroadcastSlot, pid, i) end
                    dropped = dropped + 1
                end
            end
        end
    end
-- 护具：穿在身上的不在背包里，单独丢一遍（否则死亡只会掉空背包）
    if MCFPlayers ~= nil and type(MCFPlayers.ARMOR_SLOT_ORDER) == "table"
        and type(MCFPlayers.WornSlot) == "function"
        and type(MCFPlayers.SetWorn) == "function" then
        local armorCleared = false
        for i = 1, #MCFPlayers.ARMOR_SLOT_ORDER do
            local slot = MCFPlayers.ARMOR_SLOT_ORDER[i]
            local item = MCFPlayers.WornSlot(actor, slot)
            if type(item) == "string" and item ~= "" then
                local j = ((i * 29) % 11) / 10 - 0.5
                local x = ax + j * unit * 1.2
                local y = ay + up * unit * 0.35
-- 耐久跟装备走：掉身上的护具带上 wornDur 里的耐久
                local wornDurValue = nil
                if type(MCFPlayers.WornDur) == "function" then
                    local okDur, gotDur = MCF_Invoke(MCFPlayers.WornDur, actor, slot)
                    if okDur and type(gotDur) == "number" and gotDur > 0 then
                        wornDurValue = math.floor(gotDur)
                    end
                end
-- 附魔跟装备走：掉身上的护具带上 wornEnch 里的词条（否则死亡掉落的附魔护甲变成白板）
                local wornEnchValue = nil
                if type(MCFPlayers.WornEnch) == "function" then
                    wornEnchValue = MCFPlayers.WornEnch(actor, slot)
                end
                if __MCF_SCOPE.Actors.BroadcastDrop(item, 1, x, y,
                    prefix .. slot .. ":", j * unit * 5.0, up * unit * 1.4, 0, wornDurValue,
                    wornEnchValue) then
                    MCFPlayers.SetWorn(actor, slot, nil)
                    if pid ~= nil then MCF_Invoke(__MCF_SCOPE.Actors.BroadcastArmor, pid, slot) end
                    armorCleared = true
                    dropped = dropped + 1
                end
            end
        end
-- 外观：本机这具人物立刻脱掉护具遮罩，别让尸体还穿着
        if armorCleared and type(actor.SetArmor) == "function"
            and type(MCFPlayers.WornArmor) == "function" then
            local okA, worn = MCF_Invoke(MCFPlayers.WornArmor, actor)
            if okA and type(worn) == "table" then
                MCF_Invoke(actor.SetArmor, actor, worn)
            end
        end
    end
    if dropped > 0 then
        __MCF_SCOPE.Emit(string.format("death drop: pid=%s slots=%d", tostring(pid), dropped))
    end
    return dropped
end
-- 丢出物品的生成 + 广播（唯一的跨端入口）
-- pickupDelay：这颗掉落物的拾取延迟秒数（可省略）。省略 = 0 —— Q 键丢弃
-- 与死亡掉落一致：这里不额外加延迟，统一由 config 的 PickupDelaySeconds
-- （1 秒全局拾取时间限制）兜底。
function __MCF_SCOPE.Actors.BroadcastDrop(item, count, x, y, key, vx, vy, pickupDelay, dur, ench)
    if type(item) ~= "string" or item == "" then return false end
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil then return false end
    count = math.max(1, math.floor(tonumber(count) or 1))
    vx, vy = tonumber(vx) or 0, tonumber(vy) or 0
    pickupDelay = tonumber(pickupDelay)
    if pickupDelay == nil then pickupDelay = 0 end
    if pickupDelay < 0 then pickupDelay = 0 end
    local durValue = tonumber(dur)  -- 掉落保留的耐久（nil / <=0 = 满耐久）
    if durValue ~= nil and durValue <= 0 then durValue = nil end
-- 只走**同步事件**这一条通道：MCF_DropSpawn 由引擎投递给所有实例
-- （包括发送端自己 —— 日志里 "spawned from event" 就是本机收到自己事件）。
    local prefix = "drop:"
    local dropKey = nil
    if type(key) == "string" and #key > 3 and key:sub(-1) ~= ":" then
-- 调用方给了完整 key（本地生成与广播共用同一个，避免生成两颗）
        dropKey = key
        prefix = key:match("^(%w+:)") or "drop:"
    else
        if type(key) == "string" and key:sub(1, 3) == "wb:" then prefix = "wb:" end
        __MCF_SCOPE.State.dropKeySeq = (__MCF_SCOPE.State.dropKeySeq or 0) + 1
        dropKey = string.format("%s%s:%s:%s", prefix,
            tostring(__MCF_SCOPE.Actors.LocalClientIndex() or 0),
            tostring(__MCF_SCOPE.State.sharedFrame or 0), tostring(__MCF_SCOPE.State.dropKeySeq))
    end
-- 1) 本地立即生成（画面马上出现）。返回值只用来**报错**，不决定成败：
-- 真正的保证是下面那条同步事件（同一 key，本机回环会被去重）。
    local localOk = false
    if type(MCF_CallScript) == "function" then
        local okC, ret = MCF_Invoke(mcf_items_drop_from_player, item, count, x, y, dropKey, vx, vy, pickupDelay, 0.94, nil, durValue, ench)
        localOk = okC
        if not okC then
            __MCF_SCOPE.Emit("drop spawn call failed: " .. tostring(ret))
        elseif ret == false then
            __MCF_SCOPE.Emit("drop spawn skipped (dedupe or bad args)")
        end
    end
-- 2) 同步事件：所有实例（含本机）按同一个 key 生成同一颗
-- 载荷对齐物品模块的 MCF_DropSpawn 分段（收端同一个解析器）：
-- item|count|x|y|key|vx|vy|dim|pickupDelay|drag[|dur]
    if type(SendScriptEvent) == "function" then
        local payload = table.concat({
            item, tostring(count),
            string.format("%d", math.floor(x + 0.5)),
            string.format("%d", math.floor(y + 0.5)),
            dropKey,
            string.format("%d", math.floor(vx + 0.5)),
            string.format("%d", math.floor(vy + 0.5)),
            tostring(math.floor(tonumber(Blocks and Blocks.viewDim or 0) or 0)),
            tostring(pickupDelay), "0.94",
        }, "|")
        if durValue ~= nil then
            payload = payload .. "|" .. tostring(math.floor(durValue))
        end
        local ok = MCF_Invoke(SendScriptEvent, "MCF_PlayerDrop",
            string.format("%q", payload), MCF_Target("_mcf_players"), true)
        if ok then return true end
    end
    if localOk then return true end
    __MCF_SCOPE.Emit("drop: no sync channel available")
    return false
end
-- 丢出当前选中快捷栏格里的物品（Q 键）
-- all = true 时整叠丢出（Ctrl+Q）
-- 返回 true = 真的丢出去了（空格 / 没人物 / 物品名非法都返回 false）
function __MCF_SCOPE.Actors.DropSelected(all)
-- 重写（第九批）：先找到"这一格" → 先生成 → 再扣背包。
-- · 选中格读不到时退到快捷栏第一个非空格（不再默默 return false）
-- · 生成只走同步事件（MCF_DropSpawn），不会因为嵌套 MCF_CallScript 失败而丢物品
-- · 每一步都留一行 [MCF.Actors] drop: ... 日志，出问题能直接看到停在哪
    local actor = __MCF_SCOPE.State.controlled
    if not __MCF_SCOPE.Actors.IsAlive(actor) then
        __MCF_SCOPE.Emit("drop: no alive controlled actor")
        return false
    end
-- 1) 选中格
    local slot, entry = nil, nil
    local selected = __MCF_SCOPE.Actors.SelectedBagSlot(actor)
    if selected ~= nil then
        local e = MCFPlayers.Slot(actor, selected)
        if type(e) == "table" and type(e.item) == "string" and e.item ~= ""
            and math.floor(tonumber(e.count) or 0) > 0 then
            slot, entry = selected, e
        end
    end
-- 1b) 退路：快捷栏里第一个有东西的格子
    if entry == nil and MCFPlayers ~= nil
        and type(MCFPlayers.HotbarRange) == "function" then
        local first, last = MCFPlayers.HotbarRange()
        if first ~= nil and last ~= nil then
            for i = first, last do
                local e = MCFPlayers.Slot(actor, i)
                if type(e) == "table" and type(e.item) == "string" and e.item ~= ""
                    and math.floor(tonumber(e.count) or 0) > 0 then
                    slot, entry = i, e
                    break
                end
            end
        end
    end
-- 1c) 退路二：整个背包里第一个有东西的格子（快捷栏全空时）
    if entry == nil and MCFPlayers ~= nil
        and tonumber(MCFPlayers.SLOT_COUNT) ~= nil then
        local total = math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 0)
        for i = 1, total do
            local e = MCFPlayers.Slot(actor, i)
            if type(e) == "table" and type(e.item) == "string" and e.item ~= ""
                and math.floor(tonumber(e.count) or 0) > 0 then
                slot, entry = i, e
                break
            end
        end
        if entry ~= nil then
            __MCF_SCOPE.Emit(string.format("drop: hotbar empty, fallback to slot %s", tostring(slot)))
        end
    end
    if entry == nil then
        __MCF_SCOPE.Emit(string.format("drop: nothing to drop (selected=%s)", tostring(selected)))
        return false
    end
    local have = math.floor(tonumber(entry.count) or 0)
    local count = (all == true) and have or 1
    if count > have then count = have end
    if count < 1 then
        __MCF_SCOPE.Emit("drop: item count is zero")
        return false
    end
-- 单格上限：剩余量超过 maxStack 时 SetSlot 会静默截断，多出来的必须一起丢
    local maxStack = 64
    if type(MCFPlayers.MaxStackOf) == "function" then
        local okm, v = MCF_Invoke(MCFPlayers.MaxStackOf, entry.item)
        v = tonumber(v)
        if okm and v ~= nil and v >= 1 then maxStack = math.floor(v) end
    end
    if have - count > maxStack then
        count = have - maxStack
    end
-- ★ 丢出的是什么物品就落什么物品：已装填的弩丢出去是 "crossbow_loaded"，
--   捡回来还是它 —— 装填状态跟着掉落物自动保留，这里无需任何特殊处理。
-- 2) 生成（先于扣背包：宁可极端情况下多一颗，也绝不出现"扣了没掉"）
    local unit = tonumber(actor.unit) or 128
    local up = __MCF_SCOPE.Actors.UpSign()
    local facing = tonumber(actor.facing) or 1
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then
        __MCF_SCOPE.Emit("drop: actor position unavailable")
        return false
    end
-- 朝鼠标方向扔；拿不到鼠标就朝面向
    local speed = unit * 6.6
    local vx, vy = facing * speed, up * unit * 0.84
    if type(__MCF_SCOPE.Actors.MouseWorldRaw) == "function" then
        local okm, mx, my = MCF_Invoke(__MCF_SCOPE.Actors.MouseWorldRaw)
        if okm and mx ~= nil and my ~= nil then
            local dx, dy = mx - ax, my - ay
            local len = math.sqrt(dx * dx + dy * dy)
            if len >= unit * 0.35 then
                vx = dx / len * speed
                vy = dy / len * speed + up * unit * 0.54
            end
        end
    end
    __MCF_SCOPE.State.dropScatter = (__MCF_SCOPE.State.dropScatter or 0) + 1
    local j = ((__MCF_SCOPE.State.dropScatter * 37) % 11) / 10 - 0.5  -- -0.5 .. 0.5
    vx = vx * (0.80 + math.abs(j) * 0.5)
    vy = vy + up * unit * (0.15 + math.abs(j) * 0.45)
-- 落点再拉开一点：物品贴图约 0.4 格，偏移小于它就会看起来"只有一颗"
    local dropX = ax + j * unit * 0.6
    local dropY = ay + up * unit * 1.45
-- key 在这里就定下来：本地生成与跨端广播共用同一个，不会生成两颗
    __MCF_SCOPE.State.dropKeySeq = (__MCF_SCOPE.State.dropKeySeq or 0) + 1
    local dropKey = string.format("drop:%s:%s:%s",
        tostring(__MCF_SCOPE.Actors.LocalClientIndex() or 0),
        tostring(__MCF_SCOPE.State.sharedFrame or 0), tostring(__MCF_SCOPE.State.dropKeySeq))
    __MCF_SCOPE.State.pendingDrops = __MCF_SCOPE.State.pendingDrops or {}
    __MCF_SCOPE.State.pendingDrops[#__MCF_SCOPE.State.pendingDrops + 1] = {
        item = entry.item, count = count,
        x = dropX, y = dropY, vx = vx, vy = vy, key = dropKey,
-- 整格丢出时耐久 / 附魔跟着掉落走（部分丢出只剩堆叠类，耐久物品单件不会走这）
        dur = (count >= have) and entry.dur or nil,
        ench = (count >= have) and entry.ench or nil,
    }
    __MCF_SCOPE.Emit(string.format("drop: slot=%s item=%s count=%d have=%d key=%s",
        tostring(slot), tostring(entry.item), count, have, tostring(dropKey)))
-- 3) 扣背包 + 广播槽位（生成已经排进队列，这里只同步背包）
    local left = have - count
    if left > 0 then
        MCFPlayers.SetSlot(actor, slot, entry.item, left, entry.dur)
    else
        MCFPlayers.SetSlot(actor, slot, "", 0)
    end
    __MCF_SCOPE.Actors.BroadcastSlot(actor.playerId or actor.id, slot)
-- 4) 本机界面立刻刷新（其它端由广播覆盖）
    if MCFPlayers.UI ~= nil then
        if type(MCFPlayers.UI.Hotbar) == "table"
            and type(MCFPlayers.UI.Hotbar.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Hotbar.Refresh, actor, true)
        end
        if type(MCFPlayers.UI.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Refresh, actor)
        end
    end
    return true
end
-- 玩家数据 / 背包接口
-- 解析“人物 id”或“稳定玩家编号”：
-- GetLocalClientIndex()*10000 + actor.id。两种都认，找不到返回 nil。
function __MCF_SCOPE.ResolvePlayer(id)
    if id == nil then return __MCF_SCOPE.State.controlled end
    local numeric = tonumber(id)
    if numeric == nil then return nil end
    local byPlayer
    local byId = __MCF_SCOPE.Actors.Get(numeric)
    if byId ~= nil and (byId.playerId == nil or byId.playerId == numeric) then
        byPlayer = byId
    end
    if byPlayer ~= nil then return byPlayer end
    for i = 1, #__MCF_SCOPE.State.actors do
        local candidate = __MCF_SCOPE.State.actors[i]
        if candidate.playerId == numeric then return candidate end
    end
    return byId
end
-- 指定玩家 / 当前操控人物是否存活；id 省略 = 当前操控人物
function actors_is_alive(id)
    return __MCF_SCOPE.Actors.IsAlive(__MCF_SCOPE.ResolvePlayer(id))
end
-- 所有玩家记录（含离线/已删除人物留下的背包）
function actors_players()
    if MCFPlayers == nil or MCFPlayers.All == nil then return {} end
    return MCFPlayers.All()
end
-- 单个玩家记录；id 省略 = 当前操控人物
function actors_player_data(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.Record == nil then return false end
    return MCFPlayers.Record(key) or false
end
-- 背包列表：{ { item=, count= }, ... }
function actors_inventory(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.Inventory == nil then return {} end
    return MCFPlayers.Inventory(key)
end
-- 背包槽位数组（真实数据）：[1..N] = { item=, count= } 或 nil
function actors_inventory_slots(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.Slots == nil then return {} end
    return MCFPlayers.Slots(key)
end
-- 读一格：返回 { item=, count= } 或 false
function actors_inventory_slot_get(id, slot)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.Slot == nil then return false end
    local entry = MCFPlayers.Slot(key, tonumber(slot))
    if type(entry) ~= "table" then return false end
-- 返回拷贝：跨脚本不要把活表 / 嵌套词条表直接递出去；词条统一打包串
    local ench = entry.ench
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        ench = MCF_ENCH.Pack(ench)
    end
    return { item = entry.item, count = entry.count, dur = entry.dur, ench = ench }
end
-- 读整片背包槽位：成功返回 { ok = true, items = { {slot=1,item=,count=}, ... } }。
-- 和 actors_inventory_slot_get 的区别（很关键）：
-- · 一次跨模组调用拿完整片，界面不用再逐格问 36 次；
-- · 拿不到玩家时返回 **nil**（失败），背包确实是空的返回 **{ ok=true, items={} }**——
-- 界面靠这个区分"这一帧没读到"和"玩家背包真空了"，避免整片背包闪一下。
-- items 只放有东西的格子（稀疏表）：
-- · 不带 nil 洞：引擎跨脚本传表对连续数组最稳；
-- · ok 字段是成功标记：CallScript 失败时拿到的东西分不出是不是"空背包"。
function actors_inventory_slot_map(id)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
-- 人还没解析出来 = 这一帧读不到（不是"背包空"），返回 nil 让界面保留上一帧
    if actor == nil then return nil end
    local key = actor.playerId or actor.id
    if key == nil then return nil end
    if MCFPlayers == nil or MCFPlayers.Slots == nil then return nil end
    local slots = MCFPlayers.Slots(key)
    if type(slots) ~= "table" then return nil end
    local list = {}
-- slots 是稀疏表（空槽是 nil），必须用 pairs 遍历，不能 #slots
    for slot, entry in pairs(slots) do
        local index = math.floor(tonumber(slot) or 0)
        if index > 0 and type(entry) == "table" then
            local item = entry.item
            local count = math.floor(tonumber(entry.count) or 0)
            if type(item) == "string" and item ~= "" and count > 0 then
-- 需求 2026-11-22：dur 一并带出（工具/护具在容器面板里的 tooltip 与回写要用）
-- 附魔随条目带出（包串形式，面板 tooltip / glint 显示用）
                local enchPack = nil
                if type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function" then
                    enchPack = MCF_ENCH.Pack(entry.ench)
                end
                list[#list + 1] = { slot = index, item = item, count = count,
                    dur = tonumber(entry.dur), ench = enchPack }
            end
        end
    end
    return { ok = true, items = list }
end
-- 写一格（会广播，其它端同步）：item 为空 = 清空
-- dur（可选）：显式指定耐久。需求 2026-11-22 修复"容器面板挪一下工具耐久回满"：
-- 调用方没带 dur 且目标格还是**同一件物品**时，保留旧耐久 —— 面板的残量回写
-- （部分转移 / 拖拽平分 / 丢出一半）不再把工具洗成满耐久；换物品 / 清空照常走惰性回满。
-- ench（可选）：附魔数据（数字等级表或包串）；同物品残量回写时由 SetSlot 沿用旧值。
function actors_inventory_slot_set(id, slot, item, count, dur, ench)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if MCFPlayers == nil or MCFPlayers.SetSlot == nil then return false end
    slot = tonumber(slot)
    if slot == nil then return false end
    if dur == nil and type(item) == "string" and item ~= "" then
        local prev = MCFPlayers.Slot(key, slot)
-- 只在"数量变少"的残量回写时沿用旧耐久；整格换入（同数量 / 空→满）按满耐久
        if type(prev) == "table" and prev.item == item
            and (tonumber(count) or 0) < (tonumber(prev.count) or 0)
            and tonumber(prev.dur) ~= nil then
            dur = math.floor(tonumber(prev.dur))
        end
    end
    local ok = MCFPlayers.SetSlot(key, slot, item, tonumber(count) or 0, dur, ench)
    if not ok then return false end
-- 广播这一格（其它端由 MCF_PlayerInventorySet 覆盖；payload 含耐久段）
    __MCF_SCOPE.Actors.BroadcastSlot(key, slot)
    if MCFPlayers.UI ~= nil then MCF_Invoke(MCFPlayers.UI.Refresh, actor) end
    return true
end
-- 写一格附魔（只改词条字段，不动物品 / 数量 / 耐久）：
-- 世界面板把带附魔的物品搬到**另一个槽位**时用。slot_set 的第 6 参要求前面
-- 耐久段存在，跨脚本表里有空洞会被吞掉，所以词条单独走一次这个入口。
function actors_inventory_slot_ench_set(id, slot, ench)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if key == nil then return false end
    slot = tonumber(slot)
    if slot == nil then return false end
    if MCFPlayers == nil or type(MCFPlayers.SetSlotEnch) ~= "function" then return false end
    local ok = MCFPlayers.SetSlotEnch(key, math.floor(slot), ench) == true
    if ok and MCFPlayers.UI ~= nil then MCF_Invoke(MCFPlayers.UI.Refresh, actor) end
    return ok
end
-- 背包批量写接口：加 / 扣物品
function __MCF_SCOPE.BroadcastSlots(playerKey, changed)
    if type(changed) ~= "table" or #changed == 0 then return 0 end
    local n = 0
    for i = 1, #changed do
        local slot = tonumber(changed[i])
        if slot ~= nil then
            MCF_Invoke(__MCF_SCOPE.Actors.BroadcastSlot, playerKey, math.floor(slot))
            n = n + 1
        end
    end
    return n
end
function actors_inventory_add(id, item, count)
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if key == nil then return false end
-- 统一走 mcf_players_give：它会在本机加货**并广播给全部玩家**
-- （需求 m00003：给"指定玩家"加物品时不能只在本机生效）。
-- 以前这里直接调 MCFPlayers.AddItem + BroadcastSlots，而格子广播在
-- sync.lua 的 Install 里已经变成空桩，别的端根本收不到。
    local res = mcf_players_give(item, count, key)
    return (tonumber(res and res.added) or 0) > 0
end
-- 带附魔的发放：找第一个能盛下这种物品的格子整格写入（同物品未满优先，其次空格）。
-- 不走 mcf_players_give —— 那条路只按物品名加货，附魔与耐久在写入后无处安放。
-- 返回是否写入成功；同物品未满而附魔不同时不合并（合并会丢掉其中一份词条）。
function actors_inventory_give_enchanted(id, item, count, dur, ench)
    if type(item) ~= "string" or item == "" then return false end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return false end
    local actor = __MCF_SCOPE.ResolvePlayer(id)
    if actor == nil and id ~= nil then return false end
    local key = id
    if actor ~= nil then key = actor.playerId or actor.id end
    if key == nil then return false end
    if MCFPlayers == nil or type(MCFPlayers.Slots) ~= "function" then return false end
    local maxStack = math.max(1, math.floor(tonumber(MCFPlayers.MaxStackOf(item)) or 64))
    local total = math.max(9, math.floor(tonumber(MCFPlayers.SLOT_COUNT) or 36))
    local slots = MCFPlayers.Slots(key)
    if type(slots) ~= "table" then return false end
    local empty, partial = nil, nil
    local i
    for i = 1, total do
        local entry = slots[i]
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then
            if empty == nil then empty = i end
        elseif entry.item == item and ench == nil then
            local cur = math.floor(tonumber(entry.count) or 0)
            if cur > 0 and cur < maxStack and partial == nil then partial = i end
        end
    end
    local slot = partial or empty
    if slot == nil then return false end
    if partial ~= nil then
        local cur = math.floor(tonumber(slots[partial].count) or 0)
        local put = math.min(maxStack - cur, count)
        return actors_inventory_slot_set(key, partial, item, cur + put, nil, nil) == true
    end
    return actors_inventory_slot_set(key, slot, item, math.min(maxStack, count), dur, ench) == true
end
-- 作弊发放的跨端广播（需求 m00003）
-- 症状：JEI 作弊模式给"指定玩家"（不是自己）加物品时，只有动手的那台机器
-- 看到背包变化，被给的那个人和其它端都看不到。
-- 原因两条：
-- · 背包格子广播 MCF_PlayerInventorySet 已经在 sync.lua 的 Install 里被换成
-- 空桩（记录改由事务通道统一对账），所以 BroadcastSlots 实际只在本机生效；
-- · 事务通道只同步"玩家自己对自己背包的预测改动" —— 别人替他加的东西
-- 不在他的预测里，永远不会被发出去。
-- 补一条独立的发放事件：本机先按预测加进去（点一下立刻有反馈），再用递增
-- 序号广播；收到的端按序号幂等补同一次加法，于是各端最终一致。
MCFPlayers.GiveSeq = MCFPlayers.GiveSeq or {}  -- pid -> 本机已应用的最大发放序号
-- 一发放动作的唯一落地点：本机预测和跨端补账都走这里（序号幂等）
-- dur（可选）：本次发放带的耐久（需求 2026-11-22：面板光标归还工具时带上）；
-- 加货后写到第一个真正进包的槽位，再广播 —— 顺序保证其它端收到的格子带耐久。
local function ApplyGiveOnce(key, item, count, seq, dur)
    if key == nil then return 0 end
    if type(item) ~= "string" or item == "" then return 0 end
    count = math.floor(tonumber(count) or 0)
    if count <= 0 then return 0 end
    if MCFPlayers == nil or type(MCFPlayers.AddItem) ~= "function" then return 0 end
    if seq ~= nil then
        local applied = tonumber(MCFPlayers.GiveSeq[key]) or 0
        if seq <= applied then return 0 end
    end
    local added, changed = MCFPlayers.AddItem(key, item, count)
    added = math.floor(tonumber(added) or 0)
    if seq ~= nil then MCFPlayers.GiveSeq[key] = seq end
-- 需求 2026-11-22：带耐久的发放写到第一个变化槽（工具单格堆叠，首槽即它）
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
    if added > 0 then
        __MCF_SCOPE.BroadcastSlots(key, changed)
        if MCFPlayers.UI ~= nil then MCF_Invoke(MCFPlayers.UI.Refresh, nil) end
    end
    return added
end
-- 数据层加货（返回真正加进去的数量，可能少于 count）。
-- dur（可选）：本次发放的耐久（空 = 按满耐久兜底）。
function mcf_players_give(item, count, id, dur)
    count = math.floor(tonumber(count) or 0)
    if type(item) ~= "string" or item == "" or count <= 0 then return { added = 0 } end
    if MCFPlayers == nil or MCFPlayers.AddItem == nil then return { added = 0 } end
    local key = id
    if key == nil then
        local actor = __MCF_SCOPE.ResolvePlayer(nil)
        key = actor ~= nil and (actor.playerId or actor.id) or nil
    end
    if key == nil then return { added = 0 } end
    if type(MCFPlayers.Record) == "function" then
        local okRec, rec = pcall(MCFPlayers.Record, key)
        if not okRec or type(rec) ~= "table" then return { added = 0 } end
    end
    local seq = (tonumber(MCFPlayers.GiveSeq[key]) or 0) + 1
    local added = ApplyGiveOnce(key, item, count, seq, dur)
-- 广播这一次发放（含序号 + 可选耐久）：其它端按 key + 序号幂等补同一个加法。
-- 自己也会收到这份回环包，但序号已经记账，ApplyGiveOnce 会直接返回 0。
    if added > 0 and type(SendScriptEvent) == "function" then
        local payload = string.format("%s|%s|%d|%d|%s", tostring(key), tostring(item), count, seq,
            (tonumber(dur) ~= nil) and tostring(math.floor(tonumber(dur))) or "")
        MCF_Invoke(SendScriptEvent, "MCF_PlayerGiveSync", string.format("%q", payload),
            MCF_Target("_mcf_players"), true)
    end
    return { added = added }
end
-- 引擎事件转发：MCF_PlayerGiveSync "<pid>|<item>|<count>|<seq>|<dur>"
-- 收到别人的发放：按同一个 key / 序号把这次加法补进本机记录（幂等）。
-- dur 段为空 = 不带耐久（旧格式 4 段也认，按无耐久处理）。
function MCF_PlayerGiveSync(params)
    if type(params) ~= "string" then return end
    local keyS, item, countS, seqS, durS = params:match("^(.-)|(.-)|(%-?%d+)|(%-?%d+)|(%-?%d*)$")
    if durS == nil then
        keyS, item, countS, seqS = params:match("^(.-)|(.-)|(%-?%d+)|(%-?%d+)$")
        durS = ""
    end
    if keyS == nil or item == nil then return end
    local key = tonumber(keyS)
    if key == nil or key ~= key then key = keyS end
    local dur = tonumber(durS)
    if dur ~= nil then dur = math.floor(dur) end
    local ok, added = pcall(ApplyGiveOnce, key, item, tonumber(countS), tonumber(seqS), dur)
    if not ok then
        if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
            MCFLog.Write("[MCF.Give] sync failed " .. tostring(added), true)
        end
    end
end
-- 桶的收集/倾倒（_MCF blocks/bucket.lua 右键时调）：把选中格的一只
-- fromItem 换成 toItem，一次一只。堆叠多只时 toItem 走背包入包
-- （水桶/岩浆桶 maxStack=1，背包满就整体失败）；失败不动任何格子。
-- 成功后各端靠 BroadcastSlot / BroadcastSlots 幂等对账，和放置同款。
function mcf_players_bucket_swap(fromItem, toItem)
    if type(fromItem) ~= "string" or fromItem == "" then return false end
    if type(toItem) ~= "string" or toItem == "" then return false end
    if MCFPlayers == nil or MCFPlayers.SetSlot == nil
        or MCFPlayers.AddItem == nil then return false end
    local actor = __MCF_SCOPE.ResolvePlayer(nil)
    if actor == nil or not __MCF_SCOPE.Actors.IsAlive(actor) then return false end
    local slot = __MCF_SCOPE.Actors.SelectedBagSlot(actor)
    if slot == nil then return false end
    local entry = MCFPlayers.Slot(actor, slot)
    if type(entry) ~= "table" or entry.item ~= fromItem then return false end
    local count = math.floor(tonumber(entry.count) or 0)
    if count < 1 then return false end
    local key = actor.playerId or actor.id
    if count == 1 then
-- 选中格就这一只：整格换成 toItem
        MCFPlayers.SetSlot(actor, slot, toItem, 1)
        __MCF_SCOPE.Actors.BroadcastSlot(key, slot)
    else
-- 先把 toItem 塞进背包（可能失败：满），成功后才扣选中格的一只
        local added, changed = MCFPlayers.AddItem(key, toItem, 1)
        if math.floor(tonumber(added) or 0) < 1 then return false end
        MCFPlayers.SetSlot(actor, slot, fromItem, count - 1)
        __MCF_SCOPE.Actors.BroadcastSlot(key, slot)
        __MCF_SCOPE.BroadcastSlots(key, changed)
    end
-- 快捷栏/背包立刻刷新显示
    if MCFPlayers.UI ~= nil then
        if type(MCFPlayers.UI.Hotbar) == "table"
            and type(MCFPlayers.UI.Hotbar.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Hotbar.Refresh, actor, true)
        end
        if type(MCFPlayers.UI.Refresh) == "function" then
            MCF_Invoke(MCFPlayers.UI.Refresh, actor)
        end
    end
    return true
end
-- 把"装不下"的物品丢到地上（走同一份背包事务：D 行，各端同时生成同一颗）。
-- 返回成功排进事务的数量（0 = 没排进去，调用方必须把物品留在容器里）。
