local __MCF_SCOPE = MCFModules.player_sync -- 本机模块上下文
MCFNet = {}  -- 玩家共享事务与本地预测隔离层
local N = MCFNet  -- 当前同步模块
local P = MCFPlayers  -- 玩家存储接口
local txBytes, txParts = 56, 320 -- 单片字节与事务上界
local function WorldCall(name, ...) -- 跨脚本调用不是网络传输
    if type(MCF_CallScript) ~= "function" then return nil end
    return MCF_CallScript(MCF_Target("_mcf_functions"), -1, name, { ... }, nil)
end
-- 附魔段只做结构校验：各端词条表可能随模组版本不同，不能据此拒绝整笔事务。
local function ValidEnchText(text)
    if text == nil or text == "" then return true end
    if #text > 240 or text:find("[^%w_%+:%%]") then return false end
    for pair in text:gmatch("[^%+]+") do
        local id, level = pair:match("^([%w_]+):(%d+)$")
        if not id or #id > 40 then return false end
        local n = tonumber(level)
        if not n or n < 1 or n > 255 then return false end
    end
    return true
end
local SID = MCF_SID  -- 主包加载器（装载期捕获，其他模组再次引导不会改写）
N.shared = false  -- 当前是否处于共同事件内
N.localData = nil  -- 本地预测副本 不参与引擎 data 序列化
N.baselines = {}  -- 本地预测对应的已确认背包基线
N.pending = {}  -- 每个玩家最多一个在途事务
N.txRx = {} -- 首个物理帧绑定到共同分片缓冲
N.drops = {}  -- 与背包扣除一起提交的本地掉落请求
N.killNotes = {}  -- 待广播的击杀死亡确认（事件帧里不直接发 攒到 N.Pump 统一发）
N.sequences = {}  -- 本地事务发送序号
N.cursorOwners = {}  -- 本地鼠标缓存对应的玩家编号
N.downSince = {}  -- 每个玩家"已回滚过一次"的标记：死亡/离线只在跳变帧回滚，不逐帧重复
N.frame = 0  -- 本机最近一次物理帧 仅用于发包节流
local groups = { { "S", "slots", 36 }, { "C", "craftSlots", 4 }, { "B", "benchSlots", 9 }, { "O", "offhand", 1 } }  -- 可交易槽位类别（O = 副手单格）
local armor = { "head", "chest", "legs", "feet" }  -- 固定顺序的护甲槽
local cursors = { "ui", "wb", "ch" }  -- 三种本地鼠标缓存名称
-- 共同背包变更水位用于比较快照采样时点。
function N.BumpInventory(rec)
    rec.inventoryRevision = (tonumber(rec.inventoryRevision) or 0) + 1
    rec.inventoryChangeFrame = tonumber(data.mcfFrame) or 0
end
-- 物品聚合表由快捷栏和背包主体的真实槽位派生。
function N.Aggregate(rec)
    local totals = {} -- 按物品名累计的数量
    for i = 1, P.SLOT_COUNT do
        local item, count = N.Stack(rec.slots[i]) -- 共同槽位内容
        if count > 0 then totals[item] = (totals[item] or 0) + count end
    end
    rec.inventory = totals
end
local function TxReject(reason)
    if MCFLog then MCFLog.Count(reason, 1, "Warn") end
end
function N.Copy(value)  -- 复制纯数据 避免本地与共同状态共享可变表引用
    if type(value) ~= "table" then return value end
    local out = {}  -- 数据副本
    for key, child in pairs(value) do  -- 复制普通序列化字段
        if type(child) ~= "function" and type(child) ~= "userdata" and type(child) ~= "thread" then out[key] = N.Copy(child) end
    end
    return out
end
function N.Int(value, low, high)  -- 检查有界整数并拒绝非法网络数值
    local number = tonumber(value)  -- 待检查数值
    if number == nil or number ~= number or number < low or number > high or number ~= math.floor(number) then return nil end
    return number
end
function N.Stack(value)  -- 把空格和堆叠转换为标准比较值
    if type(value) == "string" and value ~= "" then return value, 1 end
    if type(value) ~= "table" or type(value.item) ~= "string" or value.item == "" or (tonumber(value.count) or 0) <= 0 then return "", 0 end
    return value.item, math.floor(value.count)
end
function N.Equal(a, b)  -- 比较槽位实际物品 不依赖 Lua 表地址
    local ai, ac = N.Stack(a)  -- 第一份槽位值
    local bi, bc = N.Stack(b)  -- 第二份槽位值
    return ai == bi and ac == bc
end
function N.Value(item, count)  -- 将网络物品值恢复为普通槽位表
    if item == "" or count <= 0 then return nil end
    return { item = item, count = count }
end
-- 槽位实例耐久的规范值：item 无耐久定义 = nil；没写 dur = 满耐久。
-- worn（护具）的耐久存在并行表 rec.wornDur，其余槽位存在 entry.dur。
-- 弓 / 弩 / 钓鱼竿这类"本机使用"的耐久消耗没有共同事件可挂，
-- 就靠事务泵按这个规范值比对差异、随槽位事务一起同步到各端。
function N.SlotDurValue(rec, field, index)
    local item = nil  -- 槽位上的物品名
    if field == "worn" then
        item = rec.worn and rec.worn[index] or nil
        if type(item) ~= "string" or item == "" then return nil end
    else
        local entry = rec[field] and rec[field][index]  -- 普通槽位的堆叠表
        if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then return nil end
        item = entry.item
    end
    local maxDur = P.MaxDurOf(item)  -- 耐久上限（无耐久定义的物品不进事务）
    if (maxDur or 0) <= 0 then return nil end
    local dur = nil  -- 槽位记录的当前耐久
    if field == "worn" then
        dur = rec.wornDur and rec.wornDur[index] or nil
    else
        local entry = rec[field] and rec[field][index]
        dur = entry.dur
    end
    dur = math.floor(tonumber(dur) or maxDur)
    if dur < 1 then dur = 1 end
    if dur > maxDur then dur = maxDur end
    return dur
end
-- 槽位附魔的规范值（包串；空槽 / 无词条 = nil）：
-- 与耐久同一套口径，事务泵按规范值比对差异、随槽位事务一起同步到各端。
-- worn（护具）的附魔存在并行表 rec.wornEnch[slot]，和 wornDur 同款：
-- 否则"穿上附魔护甲再脱下"词条就没了（背包 -> 身上 -> 背包装一趟必须带得走）。
function N.SlotEnchValue(rec, field, index)
    if type(MCF_ENCH) ~= "table" or type(MCF_ENCH.Pack) ~= "function" then return nil end
    if field == "worn" then
        local item = rec.worn and rec.worn[index] or nil
        if type(item) ~= "string" or item == "" then return nil end
        local ench = rec.wornEnch and rec.wornEnch[index] or nil
        if type(ench) ~= "table" then return nil end
        return MCF_ENCH.Pack(ench)
    end
    local entry = rec[field] and rec[field][index]
    if type(entry) ~= "table" or type(entry.item) ~= "string" or entry.item == "" then return nil end
    return MCF_ENCH.Pack(entry.ench)
end
function N.Fields(rec, callback)  -- 按固定顺序遍历所有受事务保护的物品槽位
    for groupIndex = 1, #groups do  -- 背包和合成格类别索引
        local group = groups[groupIndex]  -- 当前槽位类别
        local total = group[1] == "S" and (P.SLOT_COUNT or group[3]) or group[3]  -- 当前配置对应的槽位数
        for index = 1, total do callback(group[1], group[2], index) end  -- 固定数字顺序
    end
    for index = 1, #armor do callback("A", "worn", armor[index]) end  -- 固定护甲顺序
    for index = 1, #cursors do callback("U", "cursors", cursors[index]) end  -- 固定鼠标缓存顺序
end
function N.Snapshot(rec)  -- 提取事务涉及的字段 不包含位置动画和生命计时器
    local result = { slots = {}, craftSlots = {}, benchSlots = {}, worn = {}, cursors = {}, offhand = {} }  -- 最小物品快照
    N.Fields(rec, function(kind, field, index)  -- 复制一格受保护的物品
        result[field][index] = N.Copy(rec[field] and rec[field][index])
    end)
    result.wornDur = N.Copy(rec.wornDur or {})
    result.wornEnch = N.Copy(rec.wornEnch or {})
    result.inventoryRevision = tonumber(rec.inventoryRevision) or 0
    result.offhandFrame = tonumber(rec.offhandFrame) or 0
    return result
end
function N.Canonical(pid)  -- 只读取得共同玩家记录
-- byId 也必须防护：data.mcfPlayers 在某些时机（首帧 / 重连 / 外部模组清表）
-- 可能只有半截结构，这里直接索引 byId 会抛错 —— 而调用方（如 CrossbowStage）
-- 是被 MCF_Invoke 包着调的，错误会被静默吞掉，表现为"弩蓄力阶段永远不变"。
    local root = type(data) == "table" and data.mcfPlayers or nil
    if type(root) ~= "table" or type(root.byId) ~= "table" then return nil end
    return root.byId[tostring(pid)] or nil
end
function N.LocalRoot()  -- 返回本地预测根表 本地输入永远不能写入共同 data
    if N.shared then return data end
    if N.localData == nil then
        N.localData = { mcfPlayers = N.Copy(type(data) == "table" and data.mcfPlayers or { nextId = 1, byId = {} }) }
        N.localData.mcfPlayers = N.localData.mcfPlayers or { nextId = 1, byId = {} }
        N.localData.mcfPlayers.byId = N.localData.mcfPlayers.byId or {}
    end
    return N.localData
end
function N.SharedCall(fn, ...) -- 共同调用结束或报错后均恢复存储上下文
    local previous = N.shared -- 调用前的上下文
    N.shared = true
    local function Pack(...) return { n = select("#", ...), ... } end -- 保存全部返回值
    local result = Pack(pcall(fn, ...)) -- 捕获时保留原始错误
    N.shared = previous
    if not result[1] then error(result[2]) end
    return unpack(result, 2, result.n)
end
function N.Alive(pid)  -- 从共同生命记录判断操作资格
    local rec = N.Canonical(pid)  -- 共同玩家状态
    if type(rec) ~= "table" or rec.online == false or rec.retired == true or rec.teamId == TEAM_OBS then return false end
    local vitals = rec.vitals  -- 共同生命值
    return type(vitals) ~= "table" or (vitals.dead ~= true and (tonumber(vitals.hp) or 1) > 0)
end
function N.CaptureCursors()  -- 将本地手持缓存纳入背包事务 防止退出后丢失或复制
    local panels = { P.UI, P.Workbench, P.StationCursor }  -- 本地交互面板（第三个是容器光标代理表）
    for index = 1, #cursors do  -- 三种鼠标缓存都要纳入事务（"ch" = 箱子/熔炉面板光标）
        local panel = panels[index]  -- 当前面板
        local name = cursors[index]  -- 当前缓存键
        local pid = panel and panel.playerKey  -- 当前面板对应的稳定人物编号
        local old = N.cursorOwners[name]  -- 上一个缓存对应的编号
        if old and tostring(old) ~= tostring(pid) then
            local rec = N.LocalRoot().mcfPlayers.byId[tostring(old)]  -- 上一个人物的预测记录
            if rec then rec.cursors = rec.cursors or {}; rec.cursors[name] = nil end
        end
        if pid and panel and panel.visible then
            local rec = N.LocalRoot().mcfPlayers.byId[tostring(pid)]  -- 当前人物的预测记录
            if rec then rec.cursors = rec.cursors or {}; rec.cursors[name] = N.Copy(panel.cursor) end
            N.cursorOwners[name] = pid
        else
            local owner = N.cursorOwners[name]  -- 上一次登记的人物编号
            if owner then
                local rec = N.LocalRoot().mcfPlayers.byId[tostring(owner)]  -- 上一个人物的预测记录
                if rec and rec.cursors then rec.cursors[name] = nil end
            end
            N.cursorOwners[name] = nil
        end
    end
end
function N.ClearCursor(name, pid)  -- 关面板时立刻清掉共同记录里的手持缓存（不等下一物理帧）
    if name ~= "ui" and name ~= "wb" and name ~= "ch" then return false end
    local owner = pid or N.cursorOwners[name]  -- 目标人物编号
    if owner == nil then return false end
    local rec = N.LocalRoot().mcfPlayers.byId[tostring(owner)]  -- 该人物的预测记录
    if rec == nil then return false end
    rec.cursors = rec.cursors or {}
    rec.cursors[name] = nil
    N.cursorOwners[name] = nil
    return true
end
-- 将投影刷新到独立的界面缓存；冲突时同时结束旧拖动会话。
function N.RestorePanels(pid, rec, reset)
    local panels = { P.UI, P.Workbench, P.StationCursor } -- 按固定键访问，允许界面缺席
    for index = 1, #cursors do
        local panel = panels[index] -- 目标界面
        if panel and tostring(panel.playerKey) == tostring(pid) then
            local value = rec.cursors and rec.cursors[cursors[index]] -- 当前投影手持
            local changed = not N.Equal(panel.cursor, value)
                or (panel.cursor and panel.cursor.dur) ~= (value and value.dur) -- 耐久变化也需回写
                or MCF_ENCH.Pack(panel.cursor and panel.cursor.ench) ~= MCF_ENCH.Pack(value and value.ench)
            panel.cursor = N.Copy(value)
            if reset then
                panel.paintDone, panel.paintCellDone, panel.splitSession = nil, nil, nil
                panel.rightHeld, panel.leftHeld = false, false
                panel.leftPending, panel.leftDrag, panel.rightMode = nil, nil, nil
            end
            if index == 1 then panel.craftCells = N.Copy(rec.craftSlots or {})
            elseif index == 2 then panel.cells = N.Copy(rec.benchSlots or {})
            elseif (reset or changed) and panel.visible == true then
                MCF_Invoke(WorldCall, "mcf_functions_station_cursor_sync",
                    value and value.item or "", value and tonumber(value.count) or 0,
                    value and tonumber(value.dur) or nil, value and value.ench or nil)
            end
        end
    end
end
-- 三方合并以完整背包为单位；冲突不拆开物品移动的两个端点。
function N.Rebase(pid, base, accepted)
    local common = N.Canonical(pid) -- 最新共同记录
    if not common then return end
    local key = tostring(pid) -- 最近一次投影的玩家键
    local records = N.LocalRoot().mcfPlayers.byId -- 本机记录集合
    local rec = records[key] or N.Copy(common) -- 预测记录引用
    local nextState = N.Snapshot(common) -- 先以已确认背包为准
    local conflict = accepted ~= true or not N.Alive(pid) -- 完整预测是否仍有效
    if not conflict and base then
        N.Fields(rec, function(_, field, index)
            local before, current, actual = base[field][index], rec[field] and rec[field][index],
                common[field] and common[field][index] -- 同一格的基线、预测与共同值
            local bd, ld, cd = N.SlotDurValue(base, field, index), N.SlotDurValue(rec, field, index),
                N.SlotDurValue(common, field, index) -- 同物品同数量仍可能有不同耐久
-- 附魔也算槽位状态：只改词条（铁砧 / 附魔台 / 穿脱护具）同样要能把预测带过来
            local be, le, ce = N.SlotEnchValue(base, field, index), N.SlotEnchValue(rec, field, index),
                N.SlotEnchValue(common, field, index)
            if not N.Equal(before, current) or bd ~= ld or be ~= le then
                if N.Equal(before, actual) and bd == cd and be == ce then
                    nextState[field][index] = N.Copy(current)
                    if field == "worn" then
                        nextState.wornDur[index] = rec.wornDur and rec.wornDur[index]
                        nextState.wornEnch[index] = rec.wornEnch and rec.wornEnch[index]
                    end
                else
                    -- 相同目标值也可能源于另一笔发货，不能只保留移动的一端。
                    conflict = true
                end
            end
        end)
    end
    if conflict then
        nextState, N.drops[key] = N.Snapshot(common), nil
        MCF_Invoke(WorldCall, "mcf_container_rollback", tonumber(pid))
    end
    for field, values in pairs(nextState) do rec[field] = values end
    N.Aggregate(rec)
    rec.vitals = N.Copy(common.vitals)
    records[key], N.baselines[key] = rec, N.Snapshot(common)
    N.RestorePanels(pid, rec, conflict or base == nil)
    if MCFActors and type(MCFActors.GetControlled) == "function" then
        local actor = MCFActors.GetControlled() -- 本机人物保持指向当前投影
        if actor and tostring(actor.playerId) == key then actor.playerRecord = rec end
    end
end
function N.Refresh()  -- 物理帧开始刷新共同生命值 同时保留尚未提交的预测槽位
    local state = type(data) == "table" and data.mcfPlayers or nil  -- 共同玩家集合
    if type(state) ~= "table" then return end
    local localState = N.LocalRoot().mcfPlayers  -- 本机预测集合
    for key, common in pairs(state.byId or {}) do  -- 仅刷新本地副本 不决定共享 API 调用顺序
        local rec = localState.byId[key]  -- 该人物的预测记录
        if not rec then
            localState.byId[key] = N.Copy(common)
            N.baselines[key] = N.Snapshot(common)
        else
            rec.vitals = N.Copy(common.vitals)
            -- 在线与身份字段也来自共同记录，不能保留旧预测里的停放或退役状态。
            rec.online = common.online
            rec.parked = common.parked
            rec.retired = common.retired
            rec.owner = common.owner
            rec.teamId = common.teamId
            rec.spawnedSerial = common.spawnedSerial
            -- ★ 维度归属必须跟着共同记录走：R.Heal 遍历的是这份预测副本，
            -- 而 R.Update 的残影清退比对的是共同记录（data.mcfPlayers）。
            -- 不回填的话副本里的 worldIndex 停在复制那一刻的值 —— 对方切了维度
            -- 之后，Heal 按旧维度每秒补建残影、Update 又按新维度立刻清退，
            -- 表现就是别的玩家的残影周期性"闪现又消失"（log 里成对的
            -- ghost from record / ghost removed (dim)）。
            rec.worldIndex = common.worldIndex
            local oldGen = tonumber(rec.actionGeneration) or 0 -- 投影所属生命代数
            rec.actionGeneration = tonumber(common.actionGeneration) or 0
            rec.offhandFrame = tonumber(common.offhandFrame) or 0
            if not N.Alive(key) or oldGen ~= rec.actionGeneration then
                if N.downSince[key] ~= true or oldGen ~= rec.actionGeneration then
                    N.downSince[key] = true
                    N.pending[key] = nil
                    N.Rebase(key, nil, false)
                end
            else
                N.downSince[key] = nil
                if N.pending[key] == nil then
                    local base = N.baselines[key]  -- 上一次确认的物品基线
                    if base == nil then N.baselines[key] = N.Snapshot(common)
-- 有待提交的丢弃时不回滚预测：丢弃事务会按接收端当前值单独校验来源格，
-- 这里若按旧基线 Rebase，会把已经预扣的丢弃预测判成冲突并清空队列。
                    elseif (tonumber(common.inventoryRevision) or 0) ~= base.inventoryRevision
                        and N.drops[key] == nil then N.Rebase(key, base, true) end
                end
            end
        end
    end
end
-- 本机物品丢弃和对应的槽位变更共用一笔事务。
-- ench（可选）：丢弃带附魔物品时随掉落保留词条（包串或数字等级表）。
-- slot（可选）：来源槽位；给了就只提交该槽位，避免其它槽位冲突拖累整笔丢弃。
function N.QueueDrop(item, count, x, y, key, vx, vy, pickupDelay, dur, drag, ench, slot)
    local actor = MCFActors.GetControlled()
    if not actor or not N.Alive(actor.playerId) or type(item) ~= "string" or #item > 80
        or not item:match("^[%w_]+$") or not N.Int(count, 1, 65535) then return false end
    x, y = tonumber(x), tonumber(y)
    if not x or not y or x ~= x or y ~= y or math.abs(x) > 10000000 or math.abs(y) > 10000000 then return false end
    local pid = tostring(actor.playerId)
    local queue = N.drops[pid] or {}
    if #queue >= 64 then
        if MCFLog then MCFLog.Count("drop_queue_full", 1, "Warn") end
        return false
    end
    local line = { "D", item, math.floor(count), string.format("%.3f", x), string.format("%.3f", y),
        string.format("%.3f", tonumber(vx) or 0), string.format("%.3f", tonumber(vy) or 0),
        tonumber(pickupDelay) or 0, tonumber(drag) or 0.94 }
    local d = tonumber(dur)
    if d and d > 0 then line[#line + 1] = math.min(math.floor(d), 65535) end
-- 附魔段固定排在耐久段之后（没耐久就写 0 占位），与事务校验的位置约定一致
    local pack = (type(MCF_ENCH) == "table" and type(MCF_ENCH.Pack) == "function") and MCF_ENCH.Pack(ench) or nil
    if pack ~= nil then
        if not (d and d > 0) then line[#line + 1] = 0 end
        line[#line + 1] = pack
    end
    line.localKey = key
    slot = tonumber(slot)
    if slot ~= nil then
        slot = math.floor(slot)
        if slot < 1 or slot > (P.SLOT_COUNT or 36) then slot = nil end
    end
    line.localSlot = slot
    line.localItem = item
    line.localCount = math.floor(count)
    N.drops[pid], queue[#queue + 1] = queue, line
    return true
end
-- 容器本机操作回写失败时，撤销尚未入网的掉落。
function mcf_items_cancel_pending_drop(key)
    local actor = MCFActors.GetControlled()
    local queue = actor and N.drops[tostring(actor.playerId)]
    if type(key) ~= "string" or key == "" or not queue then return false end
    for i = #queue, 1, -1 do
        if queue[i].localKey == key then table.remove(queue, i); return true end
    end
    return false
end
function N.Build(pid, rec, common)  -- 构建具有旧值校验的原子物品事务
    local actualCommon = N.Canonical(pid) or common  -- 接收端当前值：丢弃以它为准，旧基线可能滞后
    local drops = N.drops[pid] or {}  -- 本机等待提交的掉落请求
-- 丢弃只提交来源槽位：疯狂丢弃时，别的槽位/容器的旧值冲突不该拖垮整笔丢弃。
    local dropOnly, dropSlots, dropCounts, dropItems = #drops > 0, {}, {}, {}
    for i = 1, #drops do
        local s = tonumber(drops[i].localSlot)
        if s ~= nil then
            dropSlots["S:" .. s] = true
            dropCounts[s] = (dropCounts[s] or 0) + (tonumber(drops[i].localCount) or 0)
            dropItems[s] = drops[i].localItem
        else dropOnly = false end
    end
    if dropOnly then
        local keep, restored = {}, false
        for i = 1, #drops do
            local line = drops[i]
            local s = tonumber(line.localSlot)
            local old = s and actualCommon.slots and actualCommon.slots[s]
            if s and old and old.item == line.localItem
                and (tonumber(old.count) or 0) >= (tonumber(line.localCount) or 0) then
                keep[#keep + 1] = line
            else
-- 来源格已经对不上：撤销本机预扣，避免后面变成一笔“只扣不生成”的普通事务。
                if s then rec.slots[s] = old and N.Copy(old) or nil; restored = true end
                if MCFLog then MCFLog.Count("drop_stale", 1, "Warn") end
            end
        end
        if restored then N.Aggregate(rec) end
        drops, dropSlots, dropCounts, dropItems = keep, {}, {}, {}
        for i = 1, #drops do
            local s = tonumber(drops[i].localSlot)
            dropSlots["S:" .. s] = true
            dropCounts[s] = (dropCounts[s] or 0) + (tonumber(drops[i].localCount) or 0)
            dropItems[s] = drops[i].localItem
        end
        N.drops[pid] = #drops > 0 and drops or nil
        if #drops == 0 then dropOnly = false end
    end
    local lines = { "R," .. tostring(tonumber(actualCommon.inventoryRevision) or 0) }  -- 事务版本头以接收端当前值为准
    local operations = 0  -- 有效修改数量
    local wrote = {}  -- 已写入的槽位
    N.Fields(rec, function(kind, field, index)  -- 固定顺序收集所有改变的槽位
        local sourceDrop = dropSlots[kind .. ":" .. index] == true
        if dropOnly and not sourceDrop then return end
        local old = common[field] and common[field][index]  -- 上一次确认的共同槽位
        local new = rec[field] and rec[field][index]  -- 本机目标槽位
-- 耐久也是槽位状态：弓 / 弩这类本机消耗要能进事务（0 段 = 无耐久）
-- 附魔同样按规范值比对（铁砧 / 附魔台只改附魔也要触发行写入）
        local oldDur = N.SlotDurValue(common, field, index)
        local newDur = N.SlotDurValue(rec, field, index)
        local oldEnch = N.SlotEnchValue(common, field, index) or ""
        local newEnch = N.SlotEnchValue(rec, field, index) or ""
        local actualEntry = actualCommon[field] and actualCommon[field][index]
        local actualDur = N.SlotDurValue(actualCommon, field, index)
        local actualEnch = N.SlotEnchValue(actualCommon, field, index) or ""
        local baseDur, baseEnch = oldDur, oldEnch  -- 基线里是否本来就带了耐久 / 附魔
-- 旧物品 / 数量仍以基线做并发校验；但耐久 / 附魔可能被共同结算单独改过，
-- 物品没变时用接收端当前值补旧段，避免 tx_slot_dur / tx_slot_ench 整笔拒绝。
        if N.Equal(old, actualEntry) then
            oldDur = actualDur
            oldEnch = actualEnch
        end
        local oi, oc = N.Stack(old)  -- 共同物品名及数量
        local ni, nc = N.Stack(new)  -- 目标物品名及数量
        if N.Equal(new, actualEntry) then
            if baseDur == nil and newDur == nil then newDur = actualDur end
            if baseEnch == "" and newEnch == "" then newEnch = actualEnch end
        end
        local forced = false
-- 丢弃来源格以接收端当前值为旧值：旧基线里的附魔 / 数量可能已经滞后，
-- 直接拿它去校验会被整笔拒绝。按当前堆叠减去本帧丢弃量，重算剩余格。
        if sourceDrop then
            local ai, ac = N.Stack(actualEntry)
            local expectItem = dropItems[index] or oi
            if ai ~= "" and (ai == oi or ai == expectItem) then
                local dropCount = math.floor(tonumber(dropCounts[index]) or 0)
                local remain = math.max(0, math.floor(tonumber(ac) or 0) - dropCount)
                forced = true
                old, oi, oc = actualEntry, ai, ac
                oldDur = N.SlotDurValue(actualCommon, field, index)
                oldEnch = N.SlotEnchValue(actualCommon, field, index) or ""
                if remain > 0 then
                    ni, nc = ai, remain
                    newDur, newEnch = oldDur, oldEnch
                else
                    ni, nc = "", 0
                    newDur, newEnch = nil, ""
                end
            end
        end
        if forced or not N.Equal(old, new) or oldDur ~= newDur or oldEnch ~= newEnch then
            local line = table.concat({ kind, tostring(index), oi, tostring(oc), ni, tostring(nc) }, ",")
-- 丢弃整格也要带旧附魔段：接收端按旧值校验，缺少这段会被 tx_slot_ench 拒绝。
-- 新附魔为空表示清空来源格；部分丢出则保留剩余堆叠的词条。
            local hasEnch = oldEnch ~= "" or newEnch ~= ""
            if oldDur ~= nil or newDur ~= nil or hasEnch then
                line = line .. "," .. tostring(oldDur or 0) .. "," .. tostring(newDur or 0)
                if hasEnch then
                    line = line .. "," .. oldEnch .. "," .. newEnch
                end
            end
            lines[#lines + 1] = line
            wrote[kind .. ":" .. index] = true
            operations = operations + 1
        end
    end)
    local container = nil
    if not dropOnly then
        container = WorldCall("mcf_container_pending", tonumber(pid))  -- 本地容器预测变化
        if type(container) == "table" then
            for index = 1, #container do  -- 记录需要一同提交的箱子或熔炉修改
                lines[#lines + 1] = container[index]
                operations = operations + 1
            end
        end
    end
    for index = 1, #drops do  -- 固定队列顺序
        local line = drops[index]
        local s = tonumber(line.localSlot)
        if s == nil or wrote["S:" .. s] then
            lines[#lines + 1] = table.concat(line, ",")
            operations = operations + 1
        elseif MCFLog then
            MCFLog.Count("drop_stale", 1, "Warn")
        end
    end
    if operations == 0 then
        N.drops[pid] = nil
        return nil
    end
    local body = table.concat(lines, ";")  -- 事务正文
-- 日志精简：不再逐事务打 build 全文（一局几千行），
-- 排查回滚/拒绝时看 REJECT 行里自带的槽位对照就够。
    return body, container
end
function N.Pump(frame)  -- 仅在物理帧发送有界事务片段
    N.frame = frame
    if N.shared then return end
    N.CaptureCursors()
    N.Refresh()
    if type(SendScriptEvent) ~= "function" then return end
-- 本端有掉落生成失败时，向房主请求一次全量重发（限频 5 秒）。
    if (N.dropSpawnFail or 0) > 0 and (tonumber(frame) or N.frame or 0) - (N.dropResyncFrame or -9999) >= 125 then
        N.dropSpawnFail = 0
        N.dropResyncFrame = tonumber(frame) or N.frame or 0
        SendScriptEvent("MCF_DropResyncRequest", "", MCF_Target("_mcf_items"), true)
    end
-- 击杀死亡确认广播（防不同步）：命中事件帧里排队的绝对死亡
-- 确认在这里统一发出（本模组自己的物理帧是干净的发送时机）。
-- 接收端 MCF_PlayerVitalsKilled 按死亡帧幂等强制死亡，漏掉命中事件的
-- 端（含被杀玩家自己）由此补齐死亡状态。
    if #N.killNotes > 0 then
        for index = 1, #N.killNotes do
            SendScriptEvent("MCF_PlayerVitalsKilled",
                string.format("%q", tostring(N.killNotes[index])),
                MCF_Target("_mcf_players"), true)
        end
        N.killNotes = {}
    end
    local client = type(GetLocalClientIndex) == "function" and GetLocalClientIndex() or 0  -- 本机输入来源索引
    local state = N.LocalRoot().mcfPlayers  -- 本机预测记录集合
    local keys = {}  -- 本机拥有的玩家键
    for key, rec in pairs(state.byId) do  -- 收集本地记录 只影响发包顺序
        if math.floor((tonumber(rec.id) or -10000) / 10000) == client and N.Alive(key) then keys[#keys + 1] = key end
    end
    table.sort(keys)
    local budget = 8 -- 每物理帧事务片段预算
    for index = 1, #keys do  -- 按稳定编号发送事务
        local pid = keys[index]  -- 当前玩家键
        local common = N.Canonical(pid)  -- 最新共同记录
        local pending = N.pending[pid]  -- 该玩家的在途事务
        if not pending and common then
            local body, container = N.Build(pid, state.byId[pid], N.baselines[pid] or common)  -- 待发送的事务内容及容器变化
            if body and #body > txBytes * txParts then
                TxReject("tx_local_size")
                N.Rebase(pid, nil, false)
            elseif body then
                local seq = math.max(tonumber(common.inventorySequence) or 0, N.sequences[pid] or 0) + 1  -- 单调事务号
                N.sequences[pid] = seq
                pending = { sequence = seq, body = body, snapshot = N.Snapshot(state.byId[pid]), nextPart = 1,
                    total = math.ceil(#body / txBytes), hash = Grid.Api.SyncHash(body), sentAt = frame, started = frame,
                    world = Grid.Api.WorldSerial(), generation = tonumber(common.actionGeneration) or 0,
                    container = N.Copy(container) }
                N.pending[pid] = pending
                N.drops[pid] = nil
                if MCFLog then MCFLog.Count("tx_send") end
            end
        end
        if pending then
            if frame - pending.started >= 500 then
                N.Acknowledge(pid, pending.sequence, false)
                pending = nil
            elseif frame - pending.sentAt >= 125 then
                pending.nextPart, pending.sentAt = 1, frame
            end
        end
        if pending then
            while pending.nextPart <= pending.total and budget > 0 do
                local part = pending.nextPart  -- 当前片段序号
                local text = pending.body:sub((part - 1) * txBytes + 1, part * txBytes)  -- 当前片段内容
                local packet = table.concat({ pending.world, pending.generation, pid,
                    pending.sequence, part, pending.total, pending.hash, text }, "|") -- 生命与世界隔离旧输入
                if not Grid.Api.SendSyncPacket("MCF_InventoryTransaction", packet, MCF_Target("_mcf_players")) then break end
                pending.nextPart = part + 1
                budget = budget - 1
            end
        end
    end
end
local function Split(text, separator)  -- 保留空物品字段的纯字符串解码
    local result = {}  -- 分割结果
    for value in (text .. separator):gmatch("(.-)" .. separator) do result[#result + 1] = value end  -- 顺序读取字段
    return result
end
local function PlayerField(kind, text)  -- 验证事务中的玩家槽位索引
    if kind == "S" then return "slots", N.Int(text, 1, P.SLOT_COUNT or 36) end
    if kind == "C" then return "craftSlots", N.Int(text, 1, 4) end
    if kind == "B" then return "benchSlots", N.Int(text, 1, 9) end
    if kind == "O" then return "offhand", N.Int(text, 1, 1) end
    if kind == "A" then
        for index = 1, #armor do if text == armor[index] then return "worn", text end end  -- 护甲槽白名单
    end
    if kind == "U" and (text == "ui" or text == "wb" or text == "ch") then return "cursors", text end
    return nil, nil
end
function N.ValidStack(item, count)  -- 检查物品名 数量和堆叠上限
    if type(item) ~= "string" or #item > 80 or item:find("[^%w_]") then return false end
    count = N.Int(count, 0, 65535)
    if count == nil then return false end
    if item == "" then return count == 0 end
    if count < 1 or count > P.MaxStackOf(item) then return false end
    return true
end
-- 旧档错位词条可以原样搬运；同一事务各处的新增量不能超过经旧值校验的移出量。
local function accountLegacy(balance, item, pack, delta)
    if not pack or pack == "" then return end
    local ench = MCF_ENCH.Unpack(pack)
    if not ench then return end
    for id in pairs(ench) do
        local def = MCF_ENCH.Defs[id]
        if def and def.slot and not MCF_ENCH.SlotAllows(def, item) then
            local key = item .. "|" .. MCF_ENCH.Pack(ench)
            balance[key] = (balance[key] or 0) + delta
            return
        end
    end
end
function N.Apply(pid, body, seq)  -- 在共同事件内先验证全部操作 再一次性提交
    local rec = N.Canonical(pid)  -- 共同玩家记录
    if not rec or not N.Alive(pid) then TxReject("tx_no_record_or_dead"); return false end
    local lines = Split(body, ";")  -- 按原顺序解析事务
    local revision = lines[1] and N.Int(lines[1]:match("^R,(%d+)$"), 0, 999999999) -- 发送基线用于诊断
    if not revision or #lines < 2 then return false end
    -- 只校验实际涉及的槽位；独立的共同拾取或购买不使整单失效。
    local writes = {}  -- 已验证的玩家槽位修改
    local containers = {}  -- 等待共同容器验证的修改
    local drops = {}  -- 等待一起生成的掉落物
    local seen, legacy = {}, {}  -- 重复槽位与旧物品搬运差额
    for lineIndex = 2, #lines do  -- 按载荷顺序验证操作
        local values = Split(lines[lineIndex], ",")  -- 当前操作字段
        local kind = values[1]  -- 操作类别
-- E = 末影箱（按玩家分桶的个人仓库）。这里必须一起放行：
-- 漏了 E 会被下面的 else 当成玩家背包槽位行，PlayerField 认不出 E 直接整单拒绝
-- （日志表现为 "REJECT bad-slot-line E,1,0,1,,0,iron_axe,1" + 每笔放入都回滚）。
        if kind == "H" or kind == "F" or kind == "E" or kind == "T" or kind == "V" then
            containers[#containers + 1] = lines[lineIndex]
        elseif kind == "D" then
            local count = N.Int(values[3], 1, 65535)  -- 掉落数量
            if (#values ~= 9 and #values ~= 10 and #values ~= 11) or not count or not N.ValidStack(values[2], math.min(count, P.MaxStackOf(values[2]))) then return false end
            for valueIndex = 4, 9 do  -- 检查位置速度和时间参数
                local number = tonumber(values[valueIndex])  -- 当前位置参数
                if number == nil or number ~= number or math.abs(number) > 10000000 then return false end
            end
            if #values == 10 and not N.Int(values[10], 1, math.min(65535, P.MaxDurOf(values[2]))) then return false end
-- 第 11 段可选 = 附魔包串（附魔掉落保留词条）；第 10 段耐久可以写 0 占位
            if #values == 11 then
                if not N.Int(values[10], 0, math.max(1, math.min(65535, P.MaxDurOf(values[2])))) then return false end
                if not ValidEnchText(values[11]) then return false end
            end
            drops[#drops + 1] = values
        else
            local field, index = PlayerField(kind, values[2])  -- 目标玩家槽位
            local oldCount = tonumber(values[4])  -- 预期旧数量
            local newCount = tonumber(values[6])  -- 目标数量
-- 第 7 / 8 段可选 = 旧 / 新耐久（0 = 无耐久；6 段旧格式行没有这两段）
-- 第 9 / 10 段可选 = 旧 / 新附魔包串（10 段行必然同时带耐久段占位）
            local oldDur = nil  -- 期望的旧耐久（nil = 行里没带）
            local newDur = nil  -- 目标耐久（nil = 行里没带）
            local oldEnch, newEnch = "", ""
            if #values == 8 then
                oldDur = N.Int(values[7], 0, 65535)
                newDur = N.Int(values[8], 0, 65535)
            elseif #values == 10 then
                oldDur = N.Int(values[7], 0, 65535)
                newDur = N.Int(values[8], 0, 65535)
                oldEnch, newEnch = values[9], values[10]
            end
            if (#values ~= 6 and #values ~= 8 and #values ~= 10) or not field or index == nil or (#values ~= 6 and (oldDur == nil or newDur == nil))
                or not N.ValidStack(values[3], oldCount) or not N.ValidStack(values[5], newCount) then TxReject("tx_bad_slot_line"); return false end
-- 附魔段合法性：只做结构校验（各端词条表可能不同，不能据此拒绝整笔事务）
            if #values == 10 and (not ValidEnchText(oldEnch) or not ValidEnchText(newEnch)) then
                TxReject("tx_slot_ench_pack")
                return false
            end
            local key = kind .. ":" .. tostring(index)  -- 当前槽位的去重键
            if seen[key] then TxReject("tx_dup_slot"); return false end
            seen[key] = true
            local old = rec[field] and rec[field][index]  -- 当前共同槽位值
            if not N.Equal(old, N.Value(values[3], oldCount)) then
                local oi, oc = N.Stack(old)  -- 共同槽位实际值
                TxReject("tx_slot_old")
                return false
            end
-- 带耐久段的行还要校验旧耐久：共同槽位当前规范值必须和事务期望一致，
-- 否则（期间被共同事件扣过耐久）整单拒绝，由本机按新基线重建事务重发
            if (N.SlotDurValue(rec, field, index) or 0) ~= (oldDur or 0)
                or (newDur or 0) > P.MaxDurOf(values[5]) then
                TxReject("tx_slot_dur")
                return false
            end
-- 带附魔段的行同样校验旧附魔（附魔台 / 铁砧结算期间被共同事件改过就整单拒绝）
            if (N.SlotEnchValue(rec, field, index) or "") ~= oldEnch then
                TxReject("tx_slot_ench")
                return false
            end
            if kind == "A" and (newCount > 1 or not P.CanWearInSlot(values[5], index)) then
                TxReject("tx_armor_slot")
                return false
            end
            accountLegacy(legacy, values[3], oldEnch, -oldCount)
            accountLegacy(legacy, values[5], newEnch, newCount)
            writes[#writes + 1] = { field = field, index = index, item = values[5], count = newCount, newDur = newDur, newEnch = newEnch }
        end
    end
    local frame = tonumber(data.mcfFrame) or 0 -- 提交帧由主包提供
    local caps = {} -- 容器新旧物品的共同堆叠上限
    if #containers > 0 then
        -- 容器存储以主世界坐标为键；在跨脚本调用前校验真实格。
        for i = 1, #containers do
            local op = Split(containers[i], ",") -- 解析共同容器槽预检所需字段
-- 需求 2026-12-01：容器行也带词条段（8 / 10 / 12 段；11、12 = 旧 / 新附魔包串）
            if #op ~= 8 and #op ~= 10 and #op ~= 12 then return false end
            local k = op[1]
            local dimText, cx = op[2]:match("^(%d+):(%d+)$")
            if dimText and k ~= "T" and k ~= "V" then return false end
            local dim = N.Int(dimText or 0, 0, 255)
            local c, r = N.Int(cx or op[2], 0, 1000000), N.Int(op[3], 0, 1000000)
            if not c or not r or not N.ValidStack(op[5], tonumber(op[6])) or not N.ValidStack(op[7], tonumber(op[8])) then return false end
            if k ~= "E" then
                if not Blocks or not Grid.BlockSync or dim == nil or tonumber(rec.worldIndex or 0) ~= dim then return false end
                local kind = Grid.BlockSync.NameAt(dim, c, r) -- 绕开本机预测
                if (k == "H" and kind ~= "chest") or (k == "F" and kind ~= "furnace" and kind ~= "furnace_lit")
                    or (k == "T" and kind ~= "enchanting_table") or (k == "V" and kind ~= "anvil") then
                    return false
                end
            end
            for _, field in ipairs({5, 7}) do
-- 耐久段固定在第 9 / 10 段（旧值 / 新值），别按 field+4 推：那样新物品会读到附魔段
                local durIndex = (field == 5) and 9 or 10
                local item, dur = op[field], tonumber(op[durIndex]) or 0
                if dur > P.MaxDurOf(item) then return false end
                if item ~= "" then caps[item] = P.MaxStackOf(item) end
            end
-- 附魔段合法性：新词条必须过词条注册表（等级上限 / 分组 / 互斥），字符集与长度先筛
            if #op == 12 then
                local oe, ne = op[11] or "", op[12] or ""
                accountLegacy(legacy, op[5], oe, -tonumber(op[6]))
                accountLegacy(legacy, op[7], ne, tonumber(op[8]))
                if (oe ~= "" and (#oe > 240 or oe:find("[^%w_%+:%%]")))
                    or (ne ~= "" and (#ne > 240 or ne:find("[^%w_%+:%%]"))) then return false end
                if ne ~= "" and (type(MCF_ENCH) ~= "table" or type(MCF_ENCH.ValidPack) ~= "function"
                    or not MCF_ENCH.ValidPack(op[7], ne)) then return false end
            end
        end
    end
    for _, delta in pairs(legacy) do
        if delta > 0 then TxReject("tx_ench_slot"); return false end
    end
    local prefix = "tx:" .. pid .. ":" .. seq .. ":" -- 此世界内稳定的掉落身份
    local dropSkip = nil
    if #drops > 0 then
        if type(MCFItems) ~= "table" or type(MCFItems.CanSpawn) ~= "function" or type(MCFItems.Spawn) ~= "function" then return false end
        local st = type(data) == "table" and data.mcfItems or nil
        for i = 1, #drops do
            local drop = drops[i] -- 全部掉落先预检，随后无中断地提交
            if not MCFItems.CanSpawn(drop[2], tonumber(drop[4]), tonumber(drop[5]), prefix .. i) then
-- 重发/重复事务：这颗已经在账本里就不再生一次，也不因此废掉整笔背包扣减。
                if st and type(st.byKey) == "table" and st.byKey[prefix .. i] ~= nil then
                    dropSkip = dropSkip or {}
                    dropSkip[i] = true
                else
                    return false
                end
            end
        end
    end
    if #containers > 0 and WorldCall("mcf_container_apply", containers, tonumber(pid), seq, frame, Grid.Api.WorldSerial(), caps, rec.teamId) ~= true then
        TxReject("tx_container")
        return false
    end
    local offhandChanged = false -- 副手刷新帧只随实际写入改变
    for index = 1, #writes do  -- 验证全部通过后提交背包变化
        local change = writes[index]  -- 当前槽位变更
        rec[change.field] = rec[change.field] or {}
        if change.field == "worn" then
            rec.worn[change.index] = change.item ~= "" and change.item or nil
-- 护具耐久走并行表：带了耐久段就落表，没带（旧格式 / 无耐久物品）清掉等惰性补满
            rec.wornDur = rec.wornDur or {}
            if change.item ~= "" and (change.newDur or 0) > 0 then
                rec.wornDur[change.index] = change.newDur
            else
                rec.wornDur[change.index] = nil
            end
-- 护具附魔同样走并行表（worn 本体是纯物品名，挂不了字段）
            rec.wornEnch = rec.wornEnch or {}
            if change.item ~= "" and change.newEnch ~= nil and change.newEnch ~= "" then
                rec.wornEnch[change.index] = MCF_ENCH.Unpack(change.newEnch)
            else
                rec.wornEnch[change.index] = nil
            end
        else
            local entry = N.Value(change.item, change.count)  -- 目标槽位堆叠表
            if entry ~= nil then
                if (change.newDur or 0) > 0 then
                    entry.dur = change.newDur  -- 耐久随事务一起落表
                end
                if change.newEnch ~= nil and change.newEnch ~= "" then
                    entry.ench = MCF_ENCH.Unpack(change.newEnch)  -- 附魔随事务一起落表
                end
            end
            rec[change.field][change.index] = entry
        end
        if change.field == "offhand" then offhandChanged = true end
    end
    if offhandChanged then
        rec.offhandFrame = tonumber(type(data) == "table" and data.mcfFrame or nil) or 0
    end
    for index = 1, #drops do  -- 固定顺序生成与扣除绑定的掉落
        if dropSkip == nil or not dropSkip[index] then
            local drop = drops[index]  -- 当前掉落参数
            local spawned = MCFItems.Spawn(drop[2], tonumber(drop[3]), tonumber(drop[4]), tonumber(drop[5]), prefix .. index, tonumber(drop[6]), tonumber(drop[7]), tonumber(drop[8]), tonumber(drop[9]), tonumber(rec.worldIndex) or 0, tonumber(drop[10]), drop[11])
-- 生成失败（控件被拒 / 本端账本异常）时留痕，并向房主请求一次全量重发。
            if not spawned then
                N.dropSpawnFail = (N.dropSpawnFail or 0) + 1
                if MCFLog then MCFLog.Count("drop_spawn_fail", 1, "Warn") end
            end
        end
    end
    N.BumpInventory(rec)
    N.Aggregate(rec)
    return true
end
function N.Acknowledge(pid, seq, accepted)  -- 本地确认只更新预测界面 不修改共同结果
    local pending = N.pending[tostring(pid)]  -- 本机相应的在途事务
    if not pending or pending.sequence ~= seq then return end
    if MCFLog then MCFLog.Count("tx_ack") end
    N.pending[tostring(pid)] = nil
    local previous = N.shared -- 本机界面投影不写共同记录
    N.shared = false
    local ok = MCF_Invoke(function()
        N.CaptureCursors()
        if pending.container and #pending.container > 0
            and WorldCall("mcf_container_ack", pending.container, accepted, tonumber(pid)) ~= true then
            accepted = false
        end
        N.Rebase(pid, pending.snapshot, accepted)
    end)
    N.shared = previous
    return ok
end
-- 每名角色只保留一笔尚未收齐的事务，重连从同一片段继续。
function MCF_InventoryTransaction(packet)
    if not data or N.txRx ~= data.mcfInvFragments or not Grid.Api.IsSyncPacket(packet) then return false end
    local w, g, p, s, i, n, h, text = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(.*)$") -- 事务头
    local pid, seq, gen = N.Int(p, 1, 159999), N.Int(s, 1, 16000000), N.Int(g, 0, 16000000) -- 人物与事务身份
    local part, total, hash = N.Int(i, 1, txParts), N.Int(n, 1, txParts), N.Int(h, 0, 2147483646) -- 分片边界
    if tonumber(w) ~= Grid.Api.WorldSerial() or not pid or not seq or not gen or not part or not total or not hash
        or part > total or #text == 0 or #text > txBytes or (part < total and #text ~= txBytes) then return false end
    local rec = N.Canonical(pid) -- 共同角色记录
    if not rec or gen ~= (tonumber(rec.actionGeneration) or 0) then return false end
    if seq <= (tonumber(rec.inventorySequence) or 0) then
        if seq == rec.inventorySequence then N.Acknowledge(pid, seq, rec.inventoryAccepted == true) end
        return false
    end
    local b = N.txRx[pid] -- 此人物唯一在途的共同事务
    if b and b.world == w and b.generation == gen and b.seq > seq then return false end
    if not b or b.world ~= w or b.generation ~= gen or b.seq ~= seq then
        b = { world = w, generation = gen, seq = seq, total = total, hash = hash, parts = {}, got = 0, frame = N.frame }
        N.txRx[pid] = b
    end
    if b.total ~= total or b.hash ~= hash then return false end
    if b.parts[part] then return b.parts[part] == text end
    b.parts[part], b.got = text, b.got + 1
    if b.got ~= total then return true end
    N.txRx[pid] = nil
    local body = table.concat(b.parts) -- 发送端完整正文
    if Grid.Api.SyncHash(body) ~= hash then return false end
    rec.inventorySequence = seq
    local ok, accepted = pcall(N.SharedCall, N.Apply, pid, body, seq) -- 共同事务结果
    if not ok then MCFLog.Err("Tx", function() return "  APPLY error seq=" .. seq .. " " .. tostring(accepted) end); accepted = false end
    rec.inventoryAccepted = accepted == true
    N.Acknowledge(pid, seq, accepted)
    -- 房主拒绝后立即排一份权威快照，避免发送端继续带着分叉状态跑
    if accepted ~= true and Grid.Api.IsSyncHost() and type(N.inv) == "table" then
        local s = N.inv
        s.requests = s.requests or {}
        if not s.requests[pid] then s.requests[pid] = (N.frame or 0) + s.ttl end
        MCFLog.Info("Inv", "host rejected seq=" .. tostring(seq) .. " pid=" .. tostring(pid) .. " queue snapshot")
    end
    return accepted
end
-- 本端实体查找：只返回"本端真的在模拟"的那个人物。
local function ActorOf(rec)
    if type(rec) ~= "table" then return nil end
    local actors = MCFActors
    if type(actors) ~= "table" then return nil end
    local pid = tonumber(rec.id)
    if pid ~= nil and type(actors.ByPlayerId) == "function" then
        local ok, actor = pcall(actors.ByPlayerId, pid)
        if ok and type(actor) == "table" then return actor end
    end
-- 兜底：把 rec.id 当 actor.id 再试一次（老存档 / 测试假人记录只有 actor id）
    if pid ~= nil and type(actors.Get) == "function" then
        local ok, actor = pcall(actors.Get, pid)
        if ok and type(actor) == "table" then return actor end
    end
    return nil
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.N = N
__MCF_SCOPE.P = P
__MCF_SCOPE.SID = SID
__MCF_SCOPE.TxLog = TxLog
__MCF_SCOPE.Split = Split
__MCF_SCOPE.ActorOf = ActorOf
-- 房主轮询所有背包；摘要相同的端沿用本地共同记录。
N.inv = { interval = 75, requestInterval = 125, ttl = 250, maxParts = 512,
    bodyBytes = 56, sendPerFrame = 3, maxRequests = 32 }
-- 网络缓冲只保存在本机，重进从当前世界重新开始。
function N.InvReset()
    local s = N.inv -- 本机收发状态
    s.recv, s.last, s.need, s.requests, s.asked, s.seen = {}, {}, {}, {}, {}, {}
    s.beacons, s.nextBeacon, s.out = {}, 0, nil
    s.bootAsked, s.hostLogged = nil, nil
end
-- 世界号与主包方块同步采用同一世代。
function N.InvSerial()
    return Grid.Api.WorldSerial()
end
-- 发送发生在物理帧，所有新载荷按引擎参数实际字节数限长。
local function InvSend(name, packet)
    return Grid.Api.SendSyncPacket(name, packet, MCF_Target("_mcf_players"))
end
-- 完整正文使用显式空行槽位编码，耐久使用规范值。
function N.InvPack(rec)
    if rec.slotsInitialized ~= true then return nil end
    local rows = { table.concat({ "R", tonumber(rec.inventoryRevision) or 0,
        tonumber(rec.actionGeneration) or 0, tonumber(rec.inventorySequence) or 0,
        tonumber(rec.offhandFrame) or 0, rec.inventoryAccepted == true and 1 or 0 }, ",") } -- 共同背包元数据
    N.Fields(rec, function(kind, field, index)
        local item, count = N.Stack(rec[field] and rec[field][index]) -- 槽位规范值
-- 附魔列：修复快照也要带词条，否则掉线修复一次附魔就没了
        rows[#rows + 1] = table.concat({ kind, index, item, count,
            N.SlotDurValue(rec, field, index) or 0,
            N.SlotEnchValue(rec, field, index) or "" }, ",")
    end)
    return table.concat(rows, ";")
end
-- 整条记录先解码到临时表，缺行、重行、截断或正在进行的新生命不写任何槽位。
function N.InvApplyChunk(pid, body, stamp)
    local rec = N.Canonical(pid) -- 要对账的共同记录
    if not rec or type(body) ~= "string" or (tonumber(rec.inventoryChangeFrame) or 0) >= stamp then return false end
    local rows = Split(body, ";") -- 定序且包含空槽
    local r, g, q, f, accepted = rows[1]:match("^R,(%d+),(%d+),(%d+),(%d+),([01])$") -- 快照头
    local rev, gen, seq, offFrame = N.Int(r, 0, 999999999), N.Int(g, 0, 16000000),
        N.Int(q, 0, 16000000), N.Int(f, 0, 999999999) -- 有界状态值
    if not rev or not gen or not seq or not offFrame or gen ~= (tonumber(rec.actionGeneration) or 0)
        or offFrame > stamp then return false end
    local nextBag = { slots = {}, craftSlots = {}, benchSlots = {}, offhand = {},
        worn = {}, wornDur = {}, wornEnch = {}, cursors = {}, inventory = {} } -- 完整槽位及聚合视图
    local cursor, valid = 1, true -- 顺序校验游标
    N.Fields(rec, function(kind, field, index)
        cursor = cursor + 1
        if not valid or not rows[cursor] then valid = false; return end
-- 行格式：K,index,item,count,dur[,ench]（附魔列可缺省 = 老格式 / 无词条）
        local k, i, item, n, d, ech = rows[cursor]:match("^([A-Z]),([%w_]+),([%w_]*),(%d+),(%d+),([%w_%+]*)$")
        if k == nil then
            k, i, item, n, d = rows[cursor]:match("^([A-Z]),([%w_]+),([%w_]*),(%d+),(%d+)$")
            ech = ""
        end
        local count, dur = N.Int(n, 0, 65535), N.Int(d, 0, 65535) -- 数量与耐久
        if ech == nil then ech = "" end
        if k ~= kind or i ~= tostring(index) or not N.ValidStack(item, count)
            or not dur or (kind == "A" and count > 1) then valid = false; return end
        if count == 0 then if dur ~= 0 or ech ~= "" then valid = false end; return end
        if dur > 0 and dur > P.MaxDurOf(item) then valid = false; return end
        if ech ~= "" and (type(MCF_ENCH) ~= "table" or type(MCF_ENCH.ValidPack) ~= "function"
            or not MCF_ENCH.ValidPack(item, ech)) then valid = false; return end
        local ench = (ech ~= "" and type(MCF_ENCH) == "table" and type(MCF_ENCH.Unpack) == "function")
            and MCF_ENCH.Unpack(ech) or nil
        if kind == "A" then
            nextBag.worn[index] = item
            if dur > 0 then nextBag.wornDur[index] = dur end
            if ench ~= nil then nextBag.wornEnch[index] = ench end
        else
            nextBag[field][index] = { item = item, count = count, dur = dur > 0 and dur or nil, ench = ench }
            if kind == "S" then nextBag.inventory[item] = (nextBag.inventory[item] or 0) + count end
        end
    end)
    if not valid or cursor ~= #rows then return false end
    rec.slots, rec.craftSlots, rec.benchSlots, rec.offhand, rec.worn, rec.wornDur, rec.wornEnch, rec.cursors, rec.inventory =
        nextBag.slots, nextBag.craftSlots, nextBag.benchSlots, nextBag.offhand, nextBag.worn,
        nextBag.wornDur, nextBag.wornEnch, nextBag.cursors, nextBag.inventory
    rec.slotsInitialized, rec.inventoryRevision, rec.offhandFrame = true, rev, offFrame
    -- 快照不重放容器与掉落；保留去重水位，已纳入快照的旧事务不得再动槽位。
    local localSeq = tonumber(rec.inventorySequence) or 0
    if seq > localSeq then MCFLog.Info("Tx", function() return "[MCF.Inv] repair sequence gap pid=" .. pid .. " local=" .. localSeq .. " host=" .. seq end) end
    if seq >= localSeq then rec.inventorySequence, rec.inventoryAccepted = seq, accepted == "1" end
    local key = tostring(pid) -- 本机在途事务键
    local pending = N.pending[key] -- 仅已被本次采样涵盖的事务可提前结束
    if pending and pending.sequence <= seq then
        N.Acknowledge(pid, pending.sequence, pending.sequence == seq and accepted == "1")
    elseif not pending then
        N.CaptureCursors()
        N.Rebase(pid, N.baselines[key], true)
    end
    MCFLog.Info("Tx", function() return "[MCF.Inv] repaired pid=" .. pid .. " rev=" .. rev end)
    return true
end
-- 摘要只比较槽位与副手帧，局部计数漂移不等于物品分叉。
local function InvDigestValue(body)
    local packed = body:gsub("^R,%d+,%d+,%d+,(%d+),[01];", "%1;") -- 排除事务与修订计数
    return Grid.Api.SyncHash(packed)
end
-- 摘要匹配不启动快照传输。
function MCF_InvDigest(packet)
    local s = N.inv -- 本机对账缓存
    if not N.ready or not Grid.Api.IsSyncPacket(packet) or Grid.Api.IsSyncHost() then return false end
    local w, t, p, g, h = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$") -- 世界、采样帧与摘要
    local pid, gen, hash = N.Int(p, 1, 159999), N.Int(g, 0, 16000000), N.Int(h, 0, 2147483646)
    local stamp = N.Int(t, 0, 999999999)
    if tonumber(w) ~= N.InvSerial() or not pid or not gen or not hash or not stamp or stamp > N.frame + 1
        or N.frame - stamp > s.ttl or stamp <= (s.seen[pid] or -1) then return false end
    local rec = N.Canonical(pid) -- 比较共同背包，不读预测
    if not rec or gen ~= (tonumber(rec.actionGeneration) or 0) then return false end
    s.seen[pid] = stamp
    local body = N.InvPack(rec) -- 当前完整背包
    if body and InvDigestValue(body) == hash then s.need[pid] = nil; return true end
    if (s.asked[pid] or 0) <= N.frame then s.need[pid] = N.frame + s.ttl end
    return true
end
-- 多个客户端请求同一玩家时，房主合并为一份广播快照。
function MCF_InvPlayerResyncRequest(packet)
    local s = N.inv -- 房主待发送集合
    if not N.ready or not Grid.Api.IsSyncPacket(packet) or not Grid.Api.IsSyncHost() then return false end
    local w, p = packet:match("^(%d+)|(%d+)$") -- 世界号与目标玩家
    local pid = N.Int(p, 1, 159999) -- 请求修复的稳定编号
    if tonumber(w) ~= N.InvSerial() or not pid or not N.Canonical(pid)
        or (s.out and s.out.pid == pid) then return false end
    if s.requests[pid] then return true end -- 合并请求，不改变原排队时点
    local n = 0
    for _ in pairs(s.requests) do n = n + 1 end
    if n >= s.maxRequests then return false end
    s.requests[pid] = N.frame + s.ttl
    return true
end
-- 分片正文是同一个字节串的切片，按顺序拼接并验证全串校验值。
function MCF_InvPlayerStateChunk(packet)
    if not N.ready or not Grid.Api.IsSyncPacket(packet) or Grid.Api.IsSyncHost() then return false end
    local s = N.inv -- 每名玩家仅保留一份在途快照
    local w, t, p, i, n, h, text = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(.*)$") -- 分片头
    local stamp, pid, part, total, hash = N.Int(t, 1, 999999999), N.Int(p, 1, 159999),
        N.Int(i, 1, s.maxParts), N.Int(n, 1, s.maxParts), N.Int(h, 0, 2147483646) -- 有界分片元数据
    if tonumber(w) ~= N.InvSerial() or not stamp or not pid or not part or not total or part > total
        or not hash or #text < 1 or #text > s.bodyBytes or (part < total and #text ~= s.bodyBytes)
        or stamp <= (s.last[pid] or 0) or N.frame - stamp > s.ttl or stamp > N.frame + 1
        or not N.Canonical(pid) then return false end
    local b = s.recv[pid] -- 该玩家最新收到的轮次
    if b and stamp < b.stamp then return false end
    if not b or stamp > b.stamp then
        b = { stamp = stamp, total = total, hash = hash, parts = {}, got = 0 }
        s.recv[pid] = b
    end
    if b.total ~= total or b.hash ~= hash then return false end
    if b.parts[part] then return b.parts[part] == text end
    b.parts[part], b.got = text, b.got + 1
    if b.got < total then return true end
    s.recv[pid] = nil
    local body = table.concat(b.parts) -- 原始快照正文
    if Grid.Api.SyncHash(body) ~= hash then return false end
    local current = N.InvPack(N.Canonical(pid)) -- 已经一致时不碰预测层
    if current == body or N.InvApplyChunk(pid, body, stamp) then
        s.need[pid], s.last[pid] = nil, stamp
        return true
    end
    return false
end
-- 每个物理帧固定发送预算，快照和轮询互不饥饿。
function N.InvResyncStep(frame)
    local serial, s = N.InvSerial(), N.inv -- 当前世界与本机传输状态
    if serial < 1 or not Grid.Api.SyncMultiplayer() then return end
    if s.serial ~= serial or (s.frame and frame < s.frame) then N.InvReset(); s.serial = serial end
    s.frame = frame
    for pid, b in pairs(s.recv) do if frame - b.stamp > s.ttl then s.recv[pid] = nil end end
    if not Grid.Api.IsSyncHost() then
        -- 首次进入世界先主动拉一遍所有玩家快照，避免只等同摘要触发
        if not s.bootAsked then
            s.bootAsked = true
            local n = 0
            local root = type(data) == "table" and data.mcfPlayers or nil
            for k, rec in pairs(root and root.byId or {}) do
                local pid = N.Int(k, 1, 159999)
                if pid and type(rec) == "table" and rec.retired ~= true then
                    s.need[pid] = frame + s.ttl
                    n = n + 1
                end
            end
            if n > 0 then MCFLog.Info("Inv", "client boot full resync players=" .. n) end
        end
        local selected = nil -- 本帧优先发送编号最小的修复请求
        for pid, expires in pairs(s.need) do
            if expires < frame then s.need[pid] = nil
            elseif (not selected or pid < selected) and (s.asked[pid] or 0) <= frame then selected = pid end
        end
        if selected and InvSend("MCF_InvPlayerResyncRequest", serial .. "|" .. selected) then
            s.need[selected], s.asked[selected] = nil, frame + s.requestInterval
        end
        return
    end
    if frame >= s.nextBeacon and #s.beacons == 0 then
        local root = data.mcfPlayers -- 玩家共同记录根
        for k, rec in pairs(root and root.byId or {}) do
            local pid = N.Int(k, 1, 159999) -- 已登记的有效玩家
            if pid and type(rec) == "table" and rec.retired ~= true then s.beacons[#s.beacons + 1] = pid end
        end
        table.sort(s.beacons, function(a, b) return a > b end)
        s.nextBeacon = frame + s.interval
        if #s.beacons > 0 and not s.hostLogged then
            s.hostLogged = true
            MCFLog.Info("Inv", "host digest active players=" .. #s.beacons)
        end
    end
    local pid = s.beacons[#s.beacons] -- 每帧最多一个玩家摘要
    if pid then
        s.beacons[#s.beacons] = nil
        local rec = N.Canonical(pid) -- 房主共同记录
        local body = rec and N.InvPack(rec) -- 固定顺序快照
        if body then
            InvSend("MCF_InvDigest", table.concat({ serial, frame, pid, rec.actionGeneration or 0, InvDigestValue(body) }, "|"))
        end
    end
    if not s.out then
        local target = nil -- 有界等待队列中最早到期的玩家
        for p, expires in pairs(s.requests) do
            if expires < frame then s.requests[p] = nil
            elseif not target or expires < s.requests[target] or (expires == s.requests[target] and p < target) then target = p end
        end
        if target then
            s.requests[target] = nil
            local rec = N.Canonical(target) -- 最新权威记录
            local body = rec and N.InvPack(rec) -- 冻结本次修复正文
            if body and #body <= s.bodyBytes * s.maxParts then
                s.out = { pid = target, stamp = frame, body = body, hash = Grid.Api.SyncHash(body),
                    part = 1, total = math.ceil(#body / s.bodyBytes) }
            end
        end
    end
    local out = s.out -- 当前待发送快照
    if not out then return end
    if frame - out.stamp > s.ttl then s.out = nil; return end
    for _ = 1, s.sendPerFrame do
        local chunk = out.body:sub((out.part - 1) * s.bodyBytes + 1, out.part * s.bodyBytes) -- 定长字节片
        local packet = table.concat({ serial, out.stamp, out.pid, out.part, out.total, out.hash, chunk }, "|") -- 带轮次与校验值
        if not InvSend("MCF_InvPlayerStateChunk", packet) then break end
        out.part = out.part + 1
        if out.part > out.total then s.out = nil; break end
    end
end
