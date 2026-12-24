local __MCF_SCOPE = MCFModules.player_sync -- 本机模块上下文
-- 前置分片声明的共用依赖
local N = __MCF_SCOPE.N
local P = __MCF_SCOPE.P
local SID = __MCF_SCOPE.SID
local TxLog = __MCF_SCOPE.TxLog
-- 兜底：01_sync 未装载完 / 旧版本缓存时也不能让日志把整帧打断
if type(TxLog) ~= "function" then TxLog = function() end end
local Split = __MCF_SCOPE.Split
local ActorOf = __MCF_SCOPE.ActorOf
-- 消失诅咒：死亡时直接销毁，不进入掉落 / 保留池。
local function HasVanishingCurse(ench)
    local e = ench
    if type(e) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        e = MCF_ENCH.Unpack(e)
    end
    return type(e) == "table" and math.floor(tonumber(e.vanishing_curse) or 0) > 0 or false
end
-- 死亡掉落设为"不掉落（none）"时，普通物品保留，但消失诅咒必须仍然销毁。
-- 只清带诅咒的格子；床战护甲栏按 keepArmor 规则保持原样。
local function ClearVanishingCurse(rec)
    if type(rec) ~= "table" or type(N.Fields) ~= "function" then return 0 end
    local keepArmor = (type(data) == "table" and tostring(data.mcfMode) == "bedwars")
    local removed = 0
    local ok = pcall(N.Fields, rec, function(kind, field, index)
        if kind == "O" then return end
        if keepArmor and kind == "A" then return end
        local item, ench
        if field == "worn" then
            item = rec.worn and rec.worn[index] or nil
            ench = rec.wornEnch and rec.wornEnch[index] or nil
        else
            local entry = rec[field] and rec[field][index] or nil
            item = type(entry) == "table" and entry.item or nil
            ench = type(entry) == "table" and entry.ench or nil
        end
        if type(item) == "string" and item ~= "" and HasVanishingCurse(ench) then
            rec[field][index] = nil
            if field == "worn" then
                if type(rec.wornDur) == "table" then rec.wornDur[index] = nil end
                if type(rec.wornEnch) == "table" then rec.wornEnch[index] = nil end
            end
            removed = removed + 1
        end
    end)
    if ok and removed > 0 then
        N.Aggregate(rec)
        N.BumpInventory(rec)
    end
    return removed
end
function N.DropDeath(rec, frame)  -- 在共同死亡入口清空背包 合成格 护甲和鼠标缓存并生成一次掉落（起床战争例外：护甲栏保留）
    if type(rec) ~= "table" then return end
    local f = math.floor(tonumber(frame) or 0) -- 死亡事件的共同时间
    local done = tonumber(rec.deathDropFrame) -- 已结算的死亡水位
    if done ~= nil and f <= done then return end
    -- 只读共同配置：all/half 掉落，none 保留，clear 不生成掉落。
    local mode = "all"
    do
        local sharedMode = type(data) == "table" and data.mcfDeathDropMode or nil  -- 共同 data 里的投票结果
        if type(sharedMode) == "string" then sharedMode = string.lower(sharedMode) end
        if sharedMode == "all" or sharedMode == "half" or sharedMode == "none"
            or sharedMode == "clear" then
            mode = sharedMode
        elseif P.Vitals ~= nil and type(P.Vitals.settings) == "table"
            and type(P.Vitals.settings.deathDropMode) == "string" then
-- 共同 data 还没同步到本端时，用已经推过来的设置兜底（各端接的是同一份广播）
            local settingsMode = string.lower(P.Vitals.settings.deathDropMode)
            if settingsMode == "all" or settingsMode == "half" or settingsMode == "none"
                or settingsMode == "clear" then
                mode = settingsMode
            end
        elseif P.Vitals ~= nil and type(P.Vitals.settings) == "table"
            and P.Vitals.settings.deathDropAll == false then
            mode = "none"
        end
    end
    rec.deathDropFrame = f
    rec.actionGeneration = (tonumber(rec.actionGeneration) or 0) + 1
    if mode == "none" then
        ClearVanishingCurse(rec)
        return
    end
    local px, py = tonumber(rec.x), tonumber(rec.y) -- 只从共同姿态选择死亡点
    if tonumber(rec.deathPointFrame) == f then
        px, py = tonumber(rec.deathX) or px, tonumber(rec.deathY) or py
    else
        rec.deathX, rec.deathY, rec.deathPointFrame = px, py, f
    end
    local spawned, failed, slotCount = 0, 0, 0  -- 掉落统计（诊断用）
    local x = tonumber(px) or tonumber(rec.x) or 0  -- 共同记录的人物横坐标（兜底）
    local y = tonumber(py) or tonumber(rec.y) or 0  -- 共同记录的人物纵坐标（兜底）
    local keepArmor = (type(data) == "table" and tostring(data.mcfMode) == "bedwars")
    local okFields, errFields = pcall(N.Fields, rec, function(kind, field, index)  -- 固定顺序收集死亡物品
        if keepArmor and kind == "A" then return end  -- 床战：护甲槽不掉不清 rec.worn 原样保留
        if kind == "O" then return end  -- 副手是装备槽：死亡不清，复活后原样保留
        local item, count = N.Stack(rec[field] and rec[field][index])  -- 当前槽位内容
-- 掉落保留耐久：整格掉出（count == 槽位数）时带上这一格的耐久
-- （护具走 rec.wornDur 并行表，其余槽位读 entry.dur；部分掉出的堆叠不带）
        local dropDur = nil  -- 掉落物携带的耐久（nil = 满耐久）
-- 掉落保留附魔：和耐久同一口径（整格掉出才带；护具走 rec.wornEnch 并行表）
        local dropEnch = nil  -- 掉落物携带的附魔（nil = 无词条）
        if count > 0 then
            if field == "worn" then
                dropDur = (type(rec.wornDur) == "table") and tonumber(rec.wornDur[index]) or nil
                dropEnch = (type(rec.wornEnch) == "table") and rec.wornEnch[index] or nil
            else
                local entry = rec[field] and rec[field][index]
                dropDur = (type(entry) == "table") and tonumber(entry.dur) or nil
                dropEnch = (type(entry) == "table") and entry.ench or nil
            end
        end
        slotCount = slotCount + 1
        local dropCount = count  -- 本次掉出去的数量
        local stored = false -- 掉落已进入共同账本
        if mode == "clear" then dropCount = 0 end
        local keepCount = 0  -- 留在背包里的数量（只有半掉档才有）
        local vanishing = (count > 0) and HasVanishingCurse(dropEnch) or false
        if count > 0 and mode == "half" then
-- 半掉：每格先掉一半（向下取整）；奇数多出来的那一个用引擎**确定性**随机
-- GetRandomInteger 掷硬币决定掉不掉 —— 本函数跑在共同死亡入口，
-- 全端按同一顺序消费同一条共享流 → 各端同结论，
-- 单件物品（工具 / 护甲）也不会因为"1/2 取整 = 0"永远掉不出去。
-- （项目规则：不允许用哈希/奇偶混合获取随机数，随机值必须来自 API 文档内的随机函数）
            dropCount = math.floor(count * 0.5)
            if count - dropCount * 2 == 1 then
                -- 硬币走共享随机池（重进端从 data 恢复池与游标，与各端一致）
                if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
                    if MCFRandPool.TakeInt(0, 1) == 1 then dropCount = dropCount + 1 end
                end
            end
            keepCount = count - dropCount
        end
-- 消失诅咒：无论 all / half / clear，带诅咒的整格直接消失（不复制、不掉落）。
        if vanishing then
            dropCount = 0
            keepCount = 0
        end
        if dropCount > 0 then
            local key = "death:" .. tostring(rec.id) .. ":" .. tostring(f) .. ":" .. tostring(slotCount) -- 共同死亡与槽位身份
            local okSpawn = MCFItems ~= nil and type(MCFItems.Spawn) == "function" -- 共同事件直接入账
            if okSpawn then
-- 掉落物从尸体往上弹：反重力地图（up=+1）要把偏移和初速度一起翻过来。
-- 旧实现写死 y-24 / vy=-60 —— 反重力图上掉落物直接从脚底往地里钻。
                local up = 1
                if MCFActors ~= nil and type(MCFActors.UpSign) == "function" then
                    local okUp, v = MCF_Invoke(MCFActors.UpSign)
                    if okUp and (v == 1 or v == -1) then up = v end
                end
-- 死亡掉落物改成"小型喷泉"——
-- 以正上方为中心的一个扇形（半角 FanDeg 度）朝上抛，力度在
-- [MinSpeed, MaxSpeed] 之间取随机值，物品自然散成一圈。
-- ★ 必须是确定性随机：锁步仿真下各端要算出同一颗掉落物，
-- 所以不能用 math.random（引擎也禁止非特效脚本调用）。
-- 本函数跑在共同死亡入口，全端按同一顺序取**共享随机池**（开局阶段从引擎
-- GetRandomFloat 抽满存 data，按游标取用），各端同值；
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
                local dd = (MCFActors ~= nil and type(MCFActors.Settings) == "table"
                    and type(MCFActors.Settings.DeathDrop) == "table")
                    and MCFActors.Settings.DeathDrop or nil
                local fanDeg = (dd and tonumber(dd.FanDeg)) or 70
                local minSpeed = (dd and tonumber(dd.MinSpeed)) or 60
                local maxSpeed = (dd and tonumber(dd.MaxSpeed)) or 130
                local delay = (dd and tonumber(dd.PickupDelayFrames)) or 3
                local drag = (dd and tonumber(dd.Drag)) or 0.94
                if maxSpeed < minSpeed then maxSpeed = minSpeed end
                -- 扇形角度/力度走共享随机池（重进端从 data 恢复，与各端一致）
                local h1 = 0.5
                local h2 = 0.5
                if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
                    h1 = MCFRandPool.Take()
                    h2 = MCFRandPool.Take()
                end
                local rad = (h1 * 2 - 1) * fanDeg * math.pi / 180  -- 扇形内左右偏
                local speed = minSpeed + (maxSpeed - minSpeed) * h2  -- 力度随机
                local dropVx = math.sin(rad) * speed
                local dropVy = up * math.cos(rad) * speed
                local dropX = x
                local dropY = y + up * 24
                local ok, spawnedOk = pcall(MCFItems.Spawn, item, dropCount, dropX, dropY, key,
                    dropVx, dropVy, delay, drag, tonumber(rec.worldIndex) or 0,
                    (dropCount >= count) and dropDur or nil,
                    (dropCount >= count) and dropEnch or nil) -- 不回播共同结算
                if ok and spawnedOk == true then spawned = spawned + 1; stored = true
                else failed = failed + 1 end
            else
                failed = failed + 1
            end
        end
        if dropCount > 0 and not stored then keepCount = count end
        if rec[field] then
            if keepCount <= 0 then
                rec[field][index] = nil
-- 护具的耐久 / 附魔是并行表：整件掉出去后必须一起清，
-- 否则下一件同款护甲穿上来会"继承"死掉那件的词条（凭空多一份附魔）
                if field == "worn" then
                    if rec.wornDur then rec.wornDur[index] = nil end
                    if type(rec.wornEnch) == "table" then rec.wornEnch[index] = nil end
                end
            elseif keepCount ~= count then
-- 半掉档剩在原格：耐久 / 附魔跟着留下的那一份（堆叠类本来就没有词条）
                rec[field][index] = { item = item, count = keepCount, dur = dropDur,
                    ench = (field ~= "worn") and dropEnch or nil }
                if field == "worn" then
                    rec.wornEnch = rec.wornEnch or {}
                    rec.wornEnch[index] = dropEnch
                end
            end
        end
    end)
    if not okFields then
        TxLog("[MCF.Death] drop loop aborted pid=" .. tostring(rec.id)
            .. " frame=" .. tostring(frame)
            .. " err=" .. tostring(errFields))
    end
-- 整表清空只在全掉档 / 清空档做：半掉档的剩余物品就在原槽位里，清表会把它们抹掉。
    N.Aggregate(rec)
    N.BumpInventory(rec)
    if failed > 0 then
        TxLog("[MCF.Death] retained failed drops pid=" .. tostring(rec.id) .. " ok=" .. spawned .. " fail=" .. failed)
    elseif mode == "clear" then
        TxLog("[MCF.Death] cleared no-drop pid=" .. tostring(rec.id) .. " slots=" .. slotCount)
    end
end
function N.Load()  -- 每次进入及重连都从 data 重建本地副本 保留共同事务和计时器
    data = data or {}
    N.SharedCall(P.Ensure)
    data.mcfInventoryTransactions = nil
    data.mcfPlayerStateSync = nil
    data.mcfInvFragments = data.mcfInvFragments or {}
    N.txRx = data.mcfInvFragments
    N.localData = nil
    N.bootReason = N.bootReason or "first-frame"
    N.baselines = {}
    N.pending = {}
    N.drops = {}
    N.killNotes = {}
    N.sequences = {}
    N.cursorOwners = {}
    N.downSince = {}
    N.InvReset()
    N.Refresh()
end
function N.Prune(frame)  -- 在物理帧清理未完成的过期分片并保存共同帧号
    data.mcfFrame = frame
    if frame % 25 ~= 0 then return end
    if MCFItems and MCFItems.PruneSpawnKeys then MCFItems.PruneSpawnKeys(frame) end
    for key, buffer in pairs(N.txRx) do
        if frame - buffer.frame > 250 then N.txRx[key] = nil end
    end
end
-- 起床战争羊毛归队：每 25 帧（1 秒）检查一次本机背包，把白色 / 其它颜色羊毛
-- 改写为当前队伍色（1 队 blue_wool / 2 队 red_wool）。
-- ★ 只改本地预测副本（P.SetSlot 非 shared 上下文），由本帧 N.Pump 的物品事务
-- 统一提交；多端在事务确认后收敛，不会出现"各端各改一份共同 data"。
-- ★ 覆盖商店购买 / 合成 / 容器取出等不经过 ApplyPickup 的来源；
-- 队伍号缺失时 Grid.WoolTeam.TargetFor 返回 nil，保持原色。
function N.NormalizeWool(frame)
    frame = math.floor(tonumber(frame) or 0)
    if frame % 25 ~= 0 then return 0 end
    if type(data) ~= "table" or tostring(data.mcfMode) ~= "bedwars" then return 0 end
    local wool = (type(Grid) == "table") and Grid.WoolTeam or nil
    if type(wool) ~= "table" or type(wool.NormalizeSlots) ~= "function" then return 0 end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local okA, got = MCF_Invoke(MCFActors.GetControlled)
        if okA then actor = got end
    end
    local pid = actor and tonumber(actor.playerId or actor.id) or nil
    if pid == nil and type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        pid = tonumber(MCFActors.State.localPlayerId)
    end
    if pid == nil or pid <= 0 then return 0 end
    local rec = N.LocalRoot().mcfPlayers.byId[tostring(pid)]
    if type(rec) ~= "table" or type(rec.slots) ~= "table" then return 0 end
    local changed = wool.NormalizeSlots(rec.slots, rec.teamId,
        tonumber(P.SLOT_COUNT) or 36,
        function(index, item, count)
            return P.SetSlot(pid, index, item, count)
        end)
    if changed > 0 then
        TxLog("[MCF.Wool] normalize pid=" .. tostring(pid)
            .. " team=" .. tostring(rec.teamId) .. " slots=" .. tostring(changed))
    end
    return changed
end
-- 生命周期模块的统一取用口
-- 为什么需要：`MCFPlayers.Lifecycle` 是 integration.lua 在主包装载末尾才发布的
-- 可选依赖，而本文件（以及 03_restore / 02_records）在它之前就可能被调用。
-- 之前所有调用点直接 `P.Lifecycle.Xxx(...)`，一旦这个表还是空的，每次物理帧、
-- 每次重进恢复都会抛 "attempt to call field 'Xxx' (a nil value)"，整帧脚本被
-- 打断（日志里就是 Connected / Playable / Primary 三条）。
-- 这里统一解析：正常用 MCFPlayers.Lifecycle；被覆盖时退到稳定别名 MCFLifecycle；
-- 都没有就就地补装载一次 lifecycle.lua；仍未就绪才返回 nil，由调用方降级。
local function Lifecycle()  -- 返回完整的生命周期模块，未就绪返回 nil
    local owner = MCFPlayers  -- 玩家存储表（可能被重新赋值过）
    local module = owner and owner.Lifecycle  -- 首先用正常发布位置
    if type(module) == "table" and type(module.Step) == "function" then return module end
    module = MCFLifecycle  -- 稳定别名：装载成功时由 lifecycle.lua 无条件写入
    if type(module) == "table" and type(module.Step) == "function" then
        if owner then owner.Lifecycle = module end
        return module
    end
    if type(SID) == "table" and type(SID.Load) == "function" then
        pcall(SID.Load, "scripts/player/lifecycle.lua")  -- 补装载：装载即重建并发布
    end
    module = MCFLifecycle or (owner and owner.Lifecycle)
    if type(module) == "table" and type(module.Step) == "function" then
        if owner then owner.Lifecycle = module end
        return module
    end
    return nil
end
N.Lifecycle = Lifecycle  -- 其他模块可复用同一个兜底入口
function N.Install()
-- ★ MCF_PlayerInventorySet / MCF_PlayerArmorSet 不再禁：原子事务仍是主路径，
--   这两条广播只做**兜底补空**（接收端在 modules/players/events.lua 里已加
--   "本端已有值就不覆盖"的保护）。禁掉它们会让"事务包丢了 / 晚加入没收到"
--   的客户端一直显示没穿护甲、手持为空 —— 用户实测就是这个现象。
    local ignored = { "MCF_PlayerCraftSet", "MCF_PlayerBenchSet", "MCF_PlayerDropCount", "MCF_PlayerPickup", "MCF_PlayerDrop" }  -- 已由原子事务替代的旧事件
    for index = 1, #ignored do _G[ignored[index]] = function() return false end end  -- 拒绝旧格式写入
    MCFActors.BroadcastSlot = function(playerId, slot)  -- 背包格兜底广播（接收端只补空）
        if type(SendScriptEvent) ~= "function" or playerId == nil then return false end
        local entry = nil
        if MCFPlayers ~= nil and type(MCFPlayers.Slot) == "function" then
            local okS, gotS = MCF_Invoke(MCFPlayers.Slot, playerId, slot)
            if okS then entry = gotS end
        end
        local item, count, dur = "", 0, ""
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
        return true
    end
    MCFActors.BroadcastArmor = function(playerId, slot)  -- 护具槽兜底广播（接收端只补空）
        if type(SendScriptEvent) ~= "function" or playerId == nil then return false end
        local item = ""
        if MCFPlayers ~= nil and type(MCFPlayers.WornSlot) == "function" then
            local okW, gotW = MCF_Invoke(MCFPlayers.WornSlot, playerId, slot)
            if okW and type(gotW) == "string" then item = gotW end
        end
        local payload = tostring(playerId) .. "|" .. tostring(slot) .. "|" .. item
        MCF_Invoke(SendScriptEvent, "MCF_PlayerArmorSet",
            string.format("%q", payload), MCF_Target("_mcf_players"), true)
        return true
    end
-- 公开口径与物品模块 / 死亡掉落 / 各面板一致：(…, pickupDelay, dur, ench)。
-- N.QueueDrop 里 drag 是内部参数（默认 0.94），不能直接暴露在公开签名上，
-- 否则调用方按公开口径传的第 10 参（附魔）会落进 drag 位被当成非法值丢掉。
-- 第 11 参 slot（可选）：来源槽位，用于把丢弃事务收敛到单格。
-- 丢弃不再走背包事务：旧值校验失败会整单回滚，物品就彻底消失了
-- 每次丢弃直接生成并广播一次，本机先落地，其它端按 key 去重
    MCFActors.BroadcastDrop = function(item, count, x, y, key, vx, vy, pickupDelay, dur, ench, slot)
        if type(MCFItems) == "table" and type(MCFItems.SpawnBroadcast) == "function" then
            return MCFItems.SpawnBroadcast(item, count, x, y, key, vx, vy, pickupDelay, 0.94, nil, dur, ench) == true
        end
        return N.QueueDrop(item, count, x, y, key, vx, vy, pickupDelay, dur, nil, ench, slot)
    end
-- mcf_items_drop_from_player 保留物品模块文档口径 (…, pickupDelay, drag, dim, dur)：
-- 不能直接 = N.QueueDrop —— 11 参与 10 参错一位，dim 会落进 dur 位（下界掉落
-- 会变成"耐久=1"的残品），真实耐久反而被丢掉。这里显式重排后再进事务。
    mcf_items_drop_from_player = function(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench, slot)
        if type(MCFItems) == "table" and type(MCFItems.SpawnBroadcast) == "function" then
            return MCFItems.SpawnBroadcast(item, count, x, y, key, vx, vy, pickupDelay, drag, dim, dur, ench) == true
        end
        return N.QueueDrop(item, count, x, y, key, vx, vy, pickupDelay, dur, drag, ench, slot)
    end
    local oldStep = P.Vitals.Step  -- 原始生命物理帧推进函数
    P.Vitals.Step = function(frame) return N.SharedCall(oldStep, frame) end  -- 保证生命计时只读取共同状态
    P.Vitals.DropAllOnDeath = function() return 0 end  -- 死亡掉落已在共同 MarkDead 内处理
    local oldLoad = Load -- 本地装配入口，实际由统一入口推迟到首个物理帧
    Load = function(gameStart) oldLoad(gameStart) end
    local oldUpdate = Update -- 原人物物理帧入口
    Update = function(frame)
        if not N.ready then N.Load(); N.ready = true; N.BootPending = true end
        N.Prune(frame)
        -- 不能把异常抛回引擎（那会打断整帧脚本，并且没有任何降级）。
        local lifecycle = Lifecycle() -- 本机生命周期模块
        if type(lifecycle) == "table" and type(lifecycle.Step) == "function" then
            lifecycle.Step(frame)
        elseif N.lifecycleWarned ~= true then
            N.lifecycleWarned = true
            if type(Log) == "function" then pcall(Log, "[MCF][ERR] Lifecycle.Step 缺失 actors=" .. tostring(type(MCFActors))
                .. " lifecycle=" .. tostring(type(P.Lifecycle)) .. " alias=" .. tostring(type(MCFLifecycle))
                .. " sid=" .. tostring(type(MCF_SID) == "table" and MCF_SID.ModPath or MCF_SID)) end
        end
-- 顺序三条都不能颠倒：
-- ① 在 lifecycle.Step 之后：它先写 online/parked/retired，定完身份再补物品，
-- 避免"刚补齐就被判 retired"。
-- ② 在 N.Refresh() 之前：Refresh 用 N.Copy(common) 把共同记录复制进本机
-- 预测副本；补齐必须在复制前，否则预测副本拿到补齐前的空快照。
-- ③ 在本帧 oldUpdate 之前：复活跳变、死亡掉落、动画都在 oldUpdate 里，
-- 它们读 slots / vitalsDown，必须先有数据。
        if N.BootPending then
            N.BootPending = false
            if type(P) == "table" and type(P.BootAll) == "function" then
                local okB, bootStats = MCF_Invoke(P.BootAll, N.bootReason or "first-frame")
                if not okB then
                    TxLog("[MCF.Boot] failed: " .. tostring(bootStats))
                end
            end
        end
        N.CaptureCursors()
        N.Refresh()
        oldUpdate(frame)
        N.NormalizeWool(frame)  -- 每 25 帧：本机背包非队伍色羊毛 -> 队伍色（随 Pump 提交）
        N.Pump(frame)
    end
    local handlers = { "MCF_PlayerVitalsHit", "MCF_PlayerVitalsEat", "MCF_PlayerVitalsRevive", "MCF_BmDawnRevive", "MCF_BmHeal", "MCF_PlayerAnnounce", "MCF_PlayerPark", "MCF_PlayerGone", "MCF_PlayerRetire" }  -- 需要共同玩家存储的同步事件
    for index = 1, #handlers do  -- 为每个既有同步事件建立独立闭包
        local name = handlers[index]  -- 当前事件名称
        local original = _G[name]  -- 当前事件的原实现
        if type(original) == "function" then
            _G[name] = function(...) return N.SharedCall(original, ...) end  -- 在共同事件内选择共同存储
        end
    end
    local oldSpawn = MCF_PlayerSpawn  -- 生成事件的原始本地表现实现
    MCF_PlayerSpawn = function(params)  -- 先共同登记完整人物 再让原实现生成本地表现
        if type(params) ~= "string" then return false end
        local xs, ys, ts, cs, abs, ps, sk =
            params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")  -- 稳定身份参数 + 皮肤
        if xs == nil then  -- 兼容无皮肤段的旧 6 段格式
            xs, ys, ts, cs, abs, ps =
                params:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
            sk = nil
        end
        local pid = N.Int(ps, 1, 159999)  -- 人物稳定编号
        local client = N.Int(cs, 0, 15)  -- 请求声明的客户端号
        if not pid or not client or math.floor(pid / 10000) ~= client then return false end
        local lifecycle = Lifecycle() -- 本机生命周期模块（未就绪时降级为放行）
        if lifecycle and not lifecycle.Playable(tonumber(ts)) then return false end
        local primary = lifecycle and lifecycle.Primary(client) or nil -- 同一客户端本局唯一真人
        if primary and primary ~= pid then return false end
-- 生成事件各端同帧执行：先清掉落点附近的岩浆池/方块，再登记记录和创建本地人物，避免出生瞬间泡在岩浆里
        if type(Grid) == "table" and type(Grid.SpawnClear) == "table"
            and type(Grid.SpawnClear.OnSpawn) == "function" then
            MCF_Invoke(Grid.SpawnClear.OnSpawn, tonumber(xs), tonumber(ys), 0)
        end
        N.SharedCall(P.EnsureRemoteRecord, pid, tonumber(abs), tonumber(xs), tonumber(ys), tonumber(ts), sk)
        N.Refresh()
-- 重进基线：本机 Lua 重载后，GiveSeq 从 0 开始，而其它端还保留旧序号。
-- 本机人物第一次生成时广播一次清零，之后死亡复活不再触发。
        if type(MCFPlayers) == "table" and MCFPlayers.GiveResetSent ~= true then
            local localClient = 0
            if type(GetLocalClientIndex) == "function" then
                local okC, c = MCF_Invoke(GetLocalClientIndex)
                if okC then localClient = math.floor(tonumber(c) or 0) end
            end
            if client == localClient then
                MCFPlayers.GiveResetSent = true
                if type(MCFPlayers.ResetGiveSeq) == "function" then
-- 0 = 全清：重进后无论把箭/三叉戟交给哪个 pid，都从 seq=1 重新对齐，
-- 不只清自己；否则交给队友时会被队友端的旧序号当成重复包。
                    MCF_Invoke(MCFPlayers.ResetGiveSeq, 0, true)
                end
            end
        end
        return oldSpawn(params)
    end
    local oldPose = MCF_PlayerPose  -- 原来的远端显示更新函数
    MCF_PlayerPose = function(params)  -- 所有端共同保存姿态 再更新各端自己的视觉对象
        if type(params) ~= "string" then return false end
        local values = Split(params, "|")  -- 网络姿态字段
        local pid = tonumber(values[1])  -- 人物稳定编号
        local rec = N.Canonical(pid)  -- 共同人物记录
-- 字段顺序必须和发送端 scripts/player/remote/02_remote.lua 的 R.SendPose 一致：
--   新格式 pid|dim|x|y|facing|anim|skin|held|alive|head|stage|heldGlint|armorMask（13 段）
--   前 11 段的含义不变；末尾附魔开关只给远端表现层用，这里按位置取值不受影响
--   旧格式 pid|x|y|facing|anim|skin|held|alive[|head]（8/9 段，没有 dim）
-- 这里以前按旧格式从第 2 段取 x：dim(0) 被当成 x、真实 x 被当成 y，
-- 共同记录坐标恒错位（日志 ax=0 ay=-3175.2 dist=45.49），
-- 于是所有共同放置/破坏都在 SharedReach 距离门被拒：放置闪现后消失、破坏挖了不掉块。
        local x, y, facing, anim, skin, held
        local poseDim = 0  -- 发送端所在的维度（旧格式没有这一段，按主世界处理）
        if #values >= 10 then  -- 带 dim 的新格式
            poseDim = math.floor(tonumber(values[2]) or 0)
            x, y = tonumber(values[3]), tonumber(values[4])
            facing, anim, skin, held = tonumber(values[5]), values[6], values[7], values[8]
        else  -- 兼容旧 8/9 段广播（没有 dim）
            x, y = tonumber(values[2]), tonumber(values[3])
            facing, anim, skin, held = tonumber(values[4]), values[5], values[6], values[7]
        end
        if poseDim < 0 then poseDim = 0 elseif poseDim > 255 then poseDim = 255 end
        local lifecycle = Lifecycle() -- 本机生命周期模块（未就绪时按旧行为丢弃远端姿态）
        if rec and lifecycle and rec.retired == true then return false end
        if rec and lifecycle and not lifecycle.Connected(rec) then return false end
        if rec and lifecycle and lifecycle.Current(rec) and x and y and x == x and y == y and math.abs(x) < 10000000 and math.abs(y) < 10000000 then
            rec.x = x; rec.y = y
            rec.facing = (facing == -1) and -1 or 1  -- 只认 ±1（旧代码把 y 坐标塞进 facing）
            rec.anim = anim; rec.skin = skin; rec.held = held
-- ★ 维度必须一起落库：动作闸门（actions_sync 的 dim_mismatch）比对的是
-- rec.worldIndex，攻击 / 挖掘 / 放置的视野隔离也读它。旧写法只在这里丢弃
-- dim 段，导致 rec.worldIndex 永远停在切换那一刻的值（或者干脆是 nil）。
            rec.worldIndex = poseDim
            rec.online = true
            rec.parked = false
            local nowFrame = tonumber(type(data) == "table" and data.mcfFrame or nil)  -- 共同物理帧
            if nowFrame ~= nil then
                rec.updated = nowFrame
                -- 记录"这一份坐标来自姿态包"：Save 看到它新鲜就不再写本机精确坐标，
                -- 否则自己端每 10 帧会把量化坐标覆盖成精确值，怪物索敌在两端看到不同位置。
                rec.poseFrame = nowFrame
            end
        end
        return oldPose(params)
    end
end
N.Install()
function mcf_player_local_id()  -- 向本地 UI 返回被操控人物的稳定编号
    local actor = MCFActors.GetControlled()  -- 本机当前人物
    return actor and actor.playerId or nil
end
-- 已在共同帧内执行的生成不再回播。
-- ench：附魔包串（可选）—— 容器 / 设备掉出的带词条物品靠它保留附魔。
function mcf_items_spawn_shared(item, count, x, y, key, vx, vy, delay, drag, dim, dur, ench)
    local world = tonumber(dim) or 0 -- 跨脚本功能站默认位于主世界
    return MCFItems.Spawn(item, count, x, y, key, vx, vy, delay, drag, world, dur, ench)
end
local oldShowInventory = P.UI.Show  -- 原有背包显示入口
P.UI.Show = function(actor, show)  -- 打开背包时恢复共同手持堆叠 重连不会把它覆盖为空
    local opened = P.UI.visible == true  -- 调用前是否已经打开
    local result = oldShowInventory(actor, show)  -- 原有控件构建结果
    if result and P.UI.visible and not opened and actor then
        local rec = N.LocalRoot().mcfPlayers.byId[tostring(actor.playerId or actor.id)]  -- 当前人物的预测存档
        P.UI.cursor = N.Copy(rec and rec.cursors and rec.cursors.ui)
    end
    return result
end
local oldOpenWorkbench = P.Workbench.Open  -- 原有工作台打开入口
P.Workbench.Open = function(actor, col, row)  -- 工作台恢复重连时仍在鼠标上的共同堆叠
    local opened = P.Workbench.visible == true  -- 调用前的面板状态
    local result = oldOpenWorkbench(actor, col, row)  -- 控件构建结果
    if result and not opened and actor then
        local rec = N.LocalRoot().mcfPlayers.byId[tostring(actor.playerId or actor.id)]  -- 当前人物的预测记录
        P.Workbench.cursor = N.Copy(rec and rec.cursors and rec.cursors.wb)
    end
    return result
end
-- 关闭面板时立刻清掉共同记录里的手持缓存
-- 为什么必须清：Close 会把鼠标上那一摞退回背包（东西已经进了格子），
-- 如果记录里还留着"仍在手上"，下一次打开面板的 Open/Show 又把它恢复成
-- 手持物，同一摞东西就凭空复制了一份。
-- 复现路径：打开工作台拿起物品 -> 按 E 打开背包（工作台关闭并退还）->
-- 再次打开工作台，物品既在背包里又在手上。
local oldCloseWorkbench = P.Workbench.Close  -- 原有工作台关闭入口
P.Workbench.Close = function(actor)  -- 原实现会把手上与 9 格材料一起退还
    local pid = nil  -- 关闭前的稳定编号
    if actor ~= nil then pid = actor.playerId or actor.id else pid = P.Workbench.playerKey end
    local result = oldCloseWorkbench(actor)
    N.ClearCursor("wb", pid)
    return result
end
local oldCloseInventory = P.UI.Close  -- 原有背包关闭入口
P.UI.Close = function(...)  -- 背包的 Close 不带参数 编号要在关闭前取
    local pid = P.UI.playerKey  -- 关闭前的稳定编号
    local result = oldCloseInventory(...)
    N.ClearCursor("ui", pid)
    return result
end
