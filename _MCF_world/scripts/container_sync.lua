MCFContainerSync = {}  -- 容器本地预测与共同事务接口
local C = MCFContainerSync  -- 当前容器同步模块
local ST = MCFunctions.Stations  -- 原有容器面板
local B = MCFunctions.Bridge  -- 原有跨模组接口
if type(ST) ~= "table" or type(B) ~= "table" then
-- 面板 / 桥接模块没装上（典型原因：station.lua 编译失败，比如超出 200 个局部
-- 变量）。容器同步整体停用，只留一条明确日志，别让本文件逐行刷
-- "attempt to index local 'ST' (a nil value)" 掩盖真正的根因。
    if type(MCFLog) == "table" and type(MCFLog.Err) == "function" then
        MCFLog.Err("[MCF.CSync] ", "Stations/Bridge missing (station.lua failed to load?), container sync disabled")
    elseif type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.CSync] Stations/Bridge missing (station.lua failed to load?), container sync disabled")
    end
    return
end
C.localStates = {}  -- 本机未确认的容器副本
C.appliedSeq = {}  -- 每个玩家已提交到共同容器的最大事务号 同号重放直接跳过
C.undo = {}  -- 已落地容器写入的旧值 供事务后半段失败时回退
local furnaceFields = { "input", "fuel", "output" }  -- 固定顺序的熔炉槽位
local FURNACE_DEPOSIT_BOUNCE = false  -- 熔炉放入弹回开关 已关闭（曾开启导致放入必被拒） 要临时禁用熔炉收纳再改 true
local ROOTS = { H = "mcfChests", E = "mcfEnderChests", F = "mcfFurnace" } -- 稳定容器键
local function FrameTag()
-- _mcf_world 自己的 data 没有 mcfFrame（那在 _MCF_actors 的 data 里），
    local frame = nil  -- 帧号
    if type(data) == "table" then
        frame = tonumber(data.mcfFrame) or tonumber(data.gameFrame)
    end
    return tostring(frame or "?")
end
-- 界面文案语言选择：与 station.lua 的 LangPick 同一套判定
-- （引擎语言含 "chin" 用中文，含 "russ" 或以 "ru" 开头用俄语，其它英文；
-- 调用时取，按原始值缓存）。
local langRawSeenCs = "？"  -- 上次问到的原始语言名（"？"=还没问过）
local langModeCs = "en"  -- 当前界面文案语言：zh / ru / en
local function LangPickCs(zh, en)  -- 容器状态文案按语言三选一
    if type(Language) == "function" then
        local ok, raw = MCF_Invoke(Language)
        if ok and type(raw) == "string" then
            local key = string.lower(raw)
            if key ~= langRawSeenCs then
                langRawSeenCs = key
                if string.find(key, "chin", 1, true) ~= nil then
                    langModeCs = "zh"
                elseif string.find(key, "russ", 1, true) ~= nil
                    or string.find(key, "ru", 1, true) == 1 then
                    langModeCs = "ru"
                else
                    langModeCs = "en"
                end
            end
        end
    end
    if langModeCs == "zh" then return zh end
    if langModeCs == "ru" then
        if zh == "熔炉暂不接收放入 物品已退回" then
            return "Печь сейчас не принимает предметы, они возвращены"
        end
        if zh == "容器内容已变化 本次操作已回滚" then
            return "Содержимое контейнера изменилось, операция отменена"
        end
    end
    return en
end
local function CSLog(text) -- 容器诊断走现有 Debug 入口
    if MCFLog then MCFLog.Debug("Container", text) end
end
local function CSWarn(text) -- 拒绝原因必须落盘：Debug 默认关闭，丢在这里就再也查不到
    if type(MCFLog) == "table" and type(MCFLog.Warn) == "function" then MCFLog.Warn("Container", text) end
end
local function Copy(value)  -- 复制容器纯数据 防止本地界面写回共同表
    if type(value) ~= "table" then return value end
    local result = {}  -- 新建副本
    for key, child in pairs(value) do result[key] = Copy(child) end  -- 复制序列化字段
    return result
end
local function Stack(value)  -- 规范化容器格子
    if type(value) == "number" and value > 0 then return "lapis_lazuli", value end
    if type(value) ~= "table" or type(value.item) ~= "string" or (tonumber(value.count) or 0) <= 0 then return "", 0 end
    return value.item, math.floor(value.count)
end
local function Equal(a, b)  -- 比较两格中的实际物品
    local ai, ac = Stack(a)  -- 第一格物品
    local bi, bc = Stack(b)  -- 第二格物品
    return ai == bi and ac == bc
end
local function DurOf(value)  -- 提取格子耐久（0 / 缺失 = 无耐久）
    local d = tonumber(type(value) == "table" and value.dur or nil)
    if d == nil or d == 0 then return nil end
    return math.floor(d)
end
-- 提取格子词条并统一成包串：界面写进来可能是等级表（附魔台 / 光标带表），
-- 共同容器里存包串（字符串跨事务、跨脚本都稳定）。空表 / 空串 = 没有词条。
-- 需求 2026-12-01：放入箱子 / 末影箱后附魔消失 —— 容器事务原来只搬物品和耐久。
local function EnchOf(value)
    if type(value) ~= "table" then return nil end
    local ench = value.ench
    if type(ench) == "string" then
        if ench == "" then return nil end
        return ench
    end
    if type(ench) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        local pack = MCF_ENCH.Pack(ench)
        if type(pack) == "string" and pack ~= "" then return pack end
    end
    return nil
end
local function SameSlot(a, b)  -- 物品 + 数量 + 耐久 + 词条都一致才算没变化
-- 只看物品/数量时，"同物品工具互换（耐久不同）"不会进事务，各端耐久分叉。
-- 词条同理：同物品同耐久、只是一件有附魔另一件没有，也必须进事务。
    return Equal(a, b) and DurOf(a) == DurOf(b) and EnchOf(a) == EnchOf(b)
end
local function Key(col, row, dim, pid)  -- 生成不依赖本地身份的容器坐标键
    local plain = tostring(col) .. ":" .. tostring(row)
-- 附魔台 / 铁砧按玩家分桶：同一方块上每名玩家各一份，键必须带 owner
    if pid ~= nil then
        plain = tostring(math.floor(tonumber(pid) or 0)) .. ":" .. plain
    end
    return dim and dim > 0 and (dim .. ":" .. plain) or plain
end
-- 末影箱的"容器键"：它按玩家区分（每人一份仓库），所以用 pid 而不是坐标。
-- pid 是共同数据里就有的稳定编号，各端算出来一致。
local function EnderKey(pid)
    return tostring(math.floor(tonumber(pid) or 0))
end
local function Store(kind)  -- 取得共同容器集合 不创建本地独有记录
    if type(data) ~= "table" then return nil end
    if kind == "T" or kind == "V" then
        local r = data.mcfEnchStation
        return r and r[kind == "T" and "table" or "anvil"]
    end
    return data[ROOTS[kind]]
end
local function Blank(kind, col, row)  -- 创建用于预测或共同提交的空容器值
    if kind == "H" or kind == "E" then return { col = col, row = row, slots = {} } end
    if kind == "T" or kind == "V" then return {col = col, row = row, revision = 0} end
    return { col = col, row = row, burn = 0, burnMax = 0, cook = 0, lit = false }
end
local function Each(kind, callback)  -- 按固定次序处理容器槽位
    if kind == "H" or kind == "E" then
        for index = 1, 27 do callback(index) end
    elseif kind == "T" then callback("item"); callback("lapis")
    elseif kind == "V" then callback("left"); callback("right")
    else
        for index = 1, #furnaceFields do callback(furnaceFields[index]) end  -- 熔炉固定槽位名称
    end
end
local function Slots(kind, state)  -- 取得某容器的物品槽位表
    if kind == "H" or kind == "E" then return state and state.slots or {} end
    return state or {}
end
local function LocalPlayer()  -- 取得本地操控人物的稳定编号 仅用于预测归属
-- ST.pid 是光标机制记下的"谁开的界面"，比再次跨模组查询更可靠：
-- 关界面时才需要它（那时人物可能已经脱离操控），库里已经有就直接用。
    local pid = tonumber(ST.pid)
    if pid ~= nil and pid > 0 then return math.floor(pid) end
    if type(CallScript) ~= "function" then return nil end
    return CallScript(MCF_Target("_mcf_players"), -1, "mcf_player_local_id", {}, nil)
end
function C.Local(kind, col, row, create)  -- UI 只能拿到预测副本 永远不能得到共同容器引用
-- 末影箱按玩家分桶：同一玩家所有末影箱共用一份仓库，所以缓存键用 pid
-- 附魔台 / 铁砧同样按玩家分桶，但键仍带方块坐标，避免不同方块互相串台
    local owner = LocalPlayer()
    local dim = (kind == "T" or kind == "V") and (ST.enchDim or 0) or 0
    if (kind == "T" or kind == "V") and owner == nil then return nil end
    local key = (kind == "E") and EnderKey(owner)
        or ((kind == "T" or kind == "V") and Key(col, row, dim, owner) or Key(col, row, dim))  -- 共同表里的容器键
    local id = kind .. ":" .. key  -- 本地缓存键
    local all = Store(kind)  -- 共同容器集合
    local common = all and all[key]  -- 当前共同容器状态
-- 旧存档的附魔台 / 铁砧没有 owner 键：只读借给第一个打开的人，事务确认后由 apply 收编
    if not common and (kind == "T" or kind == "V") then
        local legacy = all and all[Key(col, row, 0)]
        if type(legacy) == "table" and legacy.owner == nil then common = legacy end
    end
    local cached = C.localStates[id]  -- 本地预测缓存
    if not cached then
        if not common and not create then return nil end
        local state = Copy(common or Blank(kind, col, row))  -- 初始预测容器
        cached = { kind = kind, col = col, row = row, dim = dim, state = state, base = Copy(state), owner = owner }
        C.localStates[id] = cached
    end
    if cached.owner == nil then cached.owner = owner end  -- 引擎接口绑定前建的缓存要补回归属
    local sharedSlots = Slots(kind, common)  -- 共同物品槽位
    local localSlots = Slots(kind, cached.state)  -- 本地预测槽位
    local oldSlots = Slots(kind, cached.base)  -- 上一次已确认槽位
    Each(kind, function(index)  -- 没有本地编辑的格子可以立即跟随共同熔炼更新
        if SameSlot(localSlots[index], oldSlots[index]) then
            localSlots[index] = Copy(sharedSlots[index])
            oldSlots[index] = Copy(sharedSlots[index])
        end
    end)
    if kind == "F" and common then
        cached.state.burn = common.burn
        cached.state.burnMax = common.burnMax
        cached.state.cook = common.cook
        cached.state.lit = common.lit
    end
    if common and (kind == "T" or kind == "V") then
        cached.state.revision = common.revision
        cached.state.team, cached.state.shelves = common.team, common.shelves
        cached.state.offers = SameSlot(cached.state.item, common.item) and common.offers or nil
    end
    return cached.state
end
-- 物理帧里固定面板归属：UI 回调里跨脚本取 pid 不可靠，缓存建早了会没有 owner，
-- 那种缓存里的本地编辑永远进不了事务（背包扣了、容器没扣）。
function C.PinOwner(pid)
    pid = tonumber(pid)
    if pid == nil or pid < 1 then return false end
    local known = tonumber(ST.pid)
    if known == nil or known < 1 then
        ST.pid = pid
        known = pid
    end
    if known ~= pid then return false end  -- 面板正被另一名玩家使用，不认领
    for _, cached in pairs(C.localStates) do
        if cached.owner == nil then cached.owner = pid end
    end
    return true
end
function mcf_container_pending(pid)  -- 返回本机容器变化 供背包事务一起提交
    local lines = {}  -- 固定顺序的容器变更记录
    local keys = {}  -- 本地容器缓存键
    for key in pairs(C.localStates) do keys[#keys + 1] = key end  -- 收集缓存键
    table.sort(keys)
    for keyIndex = 1, #keys do  -- 稳定次序遍历本地容器
        local cached = C.localStates[keys[keyIndex]]  -- 当前容器缓存
-- 打开的正是这个容器且 pid 就是本机面板归属：把归属不明的缓存收编，
-- 否则它上面的编辑会被静默丢弃（旧值不匹配的整笔事务回滚）。
        if cached.owner == nil and ST.cell ~= nil and tonumber(ST.pid) == tonumber(pid)
            and tonumber(ST.cell.col) == tonumber(cached.col) and tonumber(ST.cell.row) == tonumber(cached.row) then
            cached.owner = tonumber(pid)
        end
        if tonumber(cached.owner) == tonumber(pid) then
            local before = Slots(cached.kind, cached.base)  -- 本地编辑前的共同值
            local after = Slots(cached.kind, cached.state)  -- 本地目标值
            Each(cached.kind, function(index)  -- 只发送发生变化的格子
                if not SameSlot(before[index], after[index]) then
                    local oi, oc = Stack(before[index])  -- 预期共同值
                    local ni, nc = Stack(after[index])  -- 新值
-- 末影箱：col 段写"仓库归属玩家编号"，row 段固定 0（仓库与格子无关）
                    local colField = tostring(cached.col)
                    if cached.dim and cached.dim > 0 then colField = cached.dim .. ":" .. colField end
                    local rowField = tostring(cached.row)
                    if cached.kind == "E" then
                        colField = tostring(math.floor(tonumber(cached.owner) or 0))
                        rowField = "0"
                    end
-- 需求 2026-11-22：耐久随事务走（第 9/10 段可选，空 = 无耐久；0 视为无耐久）
-- 需求 2026-12-01：词条同理（第 11/12 段可选，空 = 无词条）。
-- 段位不够时不补尾段：老格式（8 / 10 段）继续有效，只有真的有词条变化才写 12 段。
                    local od = tonumber(type(before[index]) == "table" and before[index].dur or nil)
                    local nd = tonumber(type(after[index]) == "table" and after[index].dur or nil)
                    local oe = EnchOf(before[index])
                    local ne = EnchOf(after[index])
                    local line = table.concat({ cached.kind, colField, rowField, tostring(index), oi, tostring(oc), ni, tostring(nc) }, ",")
                    if od ~= nil or nd ~= nil or oe ~= nil or ne ~= nil then
                        line = line .. "," .. (od ~= nil and tostring(math.floor(od)) or "")
                            .. "," .. (nd ~= nil and tostring(math.floor(nd)) or "")
                        if oe ~= nil or ne ~= nil then
                            line = line .. "," .. (oe or "") .. "," .. (ne or "")
                        end
                    end
                    lines[#lines + 1] = line
                end
            end)
        elseif cached.owner == nil then
-- 归属不明：本地有编辑也发不出去，记一条告警便于定位（正常路径由 PinOwner 收编）
            local before, after = Slots(cached.kind, cached.base), Slots(cached.kind, cached.state)
            Each(cached.kind, function(index)
                if not SameSlot(before[index], after[index]) then
                    CSWarn("orphan edit kind=" .. tostring(cached.kind) .. " cell=" .. tostring(cached.col) .. ":" .. tostring(cached.row)
                        .. " slot=" .. tostring(index) .. " pid=" .. tostring(pid))
                end
            end)
        end
    end
    if #lines > 0 then
        if MCFLog then MCFLog.Count("container_pending", #lines) end
    end
    return lines
end
local function Decode(line)  -- 解析一个容器操作 不执行载荷代码
    local values = {}  -- 操作字段数组
    for value in (tostring(line) .. ","):gmatch("(.-),") do values[#values + 1] = value end  -- 保留空物品名称
-- 需求 2026-11-22：8 段 = 基础格式；10 段 = 追加耐久（第 9 段旧耐久 / 第 10 段新耐久，空 = 无）
-- 需求 2026-12-01：12 段 = 再追加词条（第 11 段旧词条 / 第 12 段新词条，包串，空 = 无）
    if (#values ~= 8 and #values ~= 10 and #values ~= 12)
        or (values[1] ~= "H" and values[1] ~= "F" and values[1] ~= "E" and values[1] ~= "T" and values[1] ~= "V") then return nil end
    local dimText, colText = values[2]:match("^(%d+):(%d+)$")
    if dimText and values[1] ~= "T" and values[1] ~= "V" then return nil end
    local dim = tonumber(dimText) or 0
    if dim > 255 then return nil end
    local col, row = tonumber(colText or values[2]), tonumber(values[3])  -- 共同格子坐标
    local oldCount, newCount = tonumber(values[6]), tonumber(values[8])  -- 预期数量和目标数量
-- 末影箱不看坐标：col 段在这里承载的是"仓库归属玩家编号"
    if values[1] == "E" then
        if not col or col ~= math.floor(col) or col < 1 or col > 159999 then return nil end
        row = 0
    elseif not col or not row or col ~= math.floor(col) or row ~= math.floor(row) or math.abs(col) > 1000000 or math.abs(row) > 1000000 then
        return nil
    end
    if not oldCount or not newCount or oldCount < 0 or newCount < 0 or oldCount > 65535 or newCount > 65535 or oldCount ~= math.floor(oldCount) or newCount ~= math.floor(newCount) then return nil end
    if #values[5] > 80 or #values[7] > 80 or values[5]:find("[^%w_]") or values[7]:find("[^%w_]") then return nil end
    if (values[5] == "") ~= (oldCount == 0) or (values[7] == "") ~= (newCount == 0) then return nil end
    local index = values[4]  -- 容器中的格子编号或名称
    if values[1] == "H" or values[1] == "E" then
        index = tonumber(index)
        if not index or index < 1 or index > 27 or index ~= math.floor(index) then return nil end
    elseif values[1] == "T" then
        if index ~= "item" and index ~= "lapis" then return nil end
        if index == "lapis" and newCount > 0 and values[7] ~= "lapis_lazuli" then return nil end
        if index == "item" and newCount > 0 and not ST.EnchSlotAccepts("item", values[7]) then return nil end
    elseif values[1] == "V" then
        if index ~= "left" and index ~= "right" then return nil end
    elseif index ~= "input" and index ~= "fuel" and index ~= "output" then return nil end
-- 需求 2026-11-22：耐久段（可选）：空串 = 无耐久；0 也视为无耐久（与事务通道口径一致）
    local oldDur, newDur = nil, nil
    if #values == 10 or #values == 12 then
        if not values[9]:match("^%d*$") or not values[10]:match("^%d*$") then return nil end
        oldDur = tonumber(values[9])
        newDur = tonumber(values[10])
        if oldDur ~= nil and (oldDur < 0 or oldDur > 999999 or oldDur ~= math.floor(oldDur)) then return nil end
        if newDur ~= nil and (newDur < 0 or newDur > 999999 or newDur ~= math.floor(newDur)) then return nil end
        if oldDur == 0 then oldDur = nil end
        if newDur == 0 then newDur = nil end
    end
-- 需求 2026-12-01：词条段（可选）：空串 = 无词条。字符集与 MCF_ENCH 包串一致（id:等级+…），
-- 逐段校验，避免把任意文本灌进共同容器数据。
    local oldEnch, newEnch = nil, nil
    if #values == 12 then
        if values[11] ~= "" then
            if #values[11] > 240 or values[11]:find("[^%w_%+:%%]") then return nil end
            oldEnch = values[11]
        end
        if values[12] ~= "" then
            if #values[12] > 240 or values[12]:find("[^%w_%+:%%]") then return nil end
            newEnch = values[12]
        end
    end
    if (oldCount == 0 and (oldDur or oldEnch)) or (newCount == 0 and (newDur or newEnch))
        or (values[5] == "" and oldEnch) or (values[7] == "" and newEnch) then return nil end
    return { kind = values[1], col = col, row = row, dim = dim, index = index, oldItem = values[5], oldCount = oldCount, item = values[7], count = newCount, oldDur = oldDur, newDur = newDur, oldEnch = oldEnch, newEnch = newEnch }
end
local function IsDepositOp(op)  -- 判断容器操作是否属于放入类 只有变少且物品名不变或清空才算取走
    return not (op.count < op.oldCount and (op.item == op.oldItem or op.item == ""))
end
local roots = ROOTS
-- 先验证并计划全部槽，溢出或竞争均不部分提交。
local function Plan(lines, pid, caps)
    if type(lines) ~= "table" or #lines > 128 or type(caps) ~= "table" then return nil end
    local writes, seen = {}, {} -- 有序写集与重复检查
    for i = 1, #lines do
        local op = Decode(lines[i])
        if not op or (op.kind == "E" and tonumber(op.col) ~= tonumber(pid))
            or (FURNACE_DEPOSIT_BOUNCE and op.kind == "F" and IsDepositOp(op)) then return nil end
        local key
        if op.kind == "E" then
            key = EnderKey(op.col)
        elseif op.kind == "T" or op.kind == "V" then
            key = Key(op.col, op.row, op.dim, pid)
        else
            key = Key(op.col, op.row, op.dim)
        end
        local field = op.kind .. ":" .. key .. ":" .. op.index
        if seen[field] then return nil end
        seen[field] = true
        local all = Store(op.kind) -- 当前共同槽；附魔台首次写入时允许空根
        local state = all and all[key]
-- 旧存档的台面记录没有 owner：让第一条事务把它收编到该玩家名下
        if not state and (op.kind == "T" or op.kind == "V") then
            local legacy = all and all[Key(op.col, op.row, 0)]
            if type(legacy) == "table" and legacy.owner == nil then state = legacy end
        end
        local old = Slots(op.kind, state)[op.index]
        local item, count = Stack(old)
        local nextItem, nextCount, dur, ench = op.item, op.count, op.newDur, op.newEnch
-- 需求 2026-12-04：熔炉槽位现在有两条腿（背包事务 + 槽位广播）。广播可能先把
-- 目标值落进共同容器，事务随后到达时"旧值"已经对不上 —— 只要当前值就是目标值，
-- 这一条就算已应用，直接跳过写入。绝不能让它走旧值不匹配的分支整笔拒绝：
-- 那会把同一笔事务里的背包段一起回滚，表现就是"拿什么消失什么"。
        local alreadyApplied = item == op.item and count == op.count
            and DurOf(old) == op.newDur and EnchOf(old) == op.newEnch
        if not alreadyApplied then
-- 需求 2026-12-01：词条也是格子状态，旧值必须精确对上才允许写（否则各端会分歧）
        if item ~= op.oldItem or count ~= op.oldCount or DurOf(old) ~= op.oldDur
            or EnchOf(old) ~= op.oldEnch then
            -- 只在熔炉同物品数量推进时保留独立差量；交换 / 耐久 / 词条改写一律走精确旧值。
            if op.kind ~= "F" or op.oldDur or op.newDur or DurOf(old)
                or op.oldEnch or op.newEnch or EnchOf(old)
                or (op.oldItem ~= "" and op.item ~= "" and op.oldItem ~= op.item) then return nil end
            local expected = op.oldItem ~= "" and op.oldItem or op.item
            if item ~= "" and item ~= expected then return nil end
            local delta = op.count - op.oldCount
            if delta == 0 or (delta < 0 and count < op.oldCount) then return nil end
            nextItem, nextCount = expected, count + delta
        end
        local limit = caps[nextItem] -- 堆叠定义由主包在进入跨脚本调用前解析
        if nextCount < 0 or (nextCount > 0 and (type(limit) ~= "number" or nextCount > limit)) then return nil end
        local value = nextCount > 0 and { item = nextItem, count = nextCount, dur = dur, ench = ench } or nil
        writes[#writes + 1] = { op = op, key = key, value = value }
        end
    end
    return writes
end
-- 提交 / 回退之后把熔炉三格的"真值"再广播一遍（需求 2026-12-04）：
-- 放料时的槽位广播可能先于背包事务到达别的端，事务若被回退，那一端还停在
-- 中间值上 —— 这里补发一次就能拉回来。各端都会发，允许重复（收端幂等）。
local function BroadcastFurnaceKeys(keys)
    if type(keys) ~= "table" or #keys == 0 then return 0 end
    if type(ST.BroadcastState) ~= "function" then return 0 end
    local done, sent = {}, 0
    for index = 1, #keys do
        local key = keys[index]
        if not done[key] then
            done[key] = true
            local all = Store("F")
            local state = all and all[key]
            if type(state) == "table" then MCF_Invoke(ST.BroadcastState, state) end
            sent = sent + 1
        end
    end
    return sent
end
-- 在容器自己所属脚本内预检并一次提交。
function mcf_container_apply(lines, pid, seq, frame, world, caps, team)
    if type(frame) ~= "number" or type(world) ~= "number" then return false end
    if C.world ~= world or frame < (C.frame or 0) then
        C.world, C.appliedSeq = world, {}
    end
    C.frame = frame
    local key = tostring(pid) -- 玩家事务去重水位
    local number = tonumber(seq)
    if not number or number <= (C.appliedSeq[key] or 0) then
        CSWarn("apply skip dup pid=" .. key .. " seq=" .. tostring(seq) .. " applied=" .. tostring(C.appliedSeq[key]))
        return false
    end
    local writes = Plan(lines, pid, caps)
    if not writes then
        CSWarn("apply rejected by plan pid=" .. key .. " seq=" .. tostring(seq) .. " lines=" .. table.concat(lines, ";"))
        return false
    end
    local furnaceKeys = {}  -- 本次事务碰到的熔炉，提交后统一补发
-- 先记住每格的旧值：背包段或掉落段出错时按这份回退，避免只落地了容器那一半
    local undo = {}
    for i = 1, #writes do
        local change = writes[i]
        local op, root = change.op, roots[change.op.kind]
        if op.kind == "F" then furnaceKeys[#furnaceKeys + 1] = change.key end
        local all = Store(op.kind)
        if not all then
            if op.kind == "T" or op.kind == "V" then
                local r = type(data) == "table" and data.mcfEnchStation or nil
                if type(r) ~= "table" then
                    r = { table = {}, anvil = {}, seq = 0, seeds = {} }
                    data.mcfEnchStation = r
                end
                r.table, r.anvil = r.table or {}, r.anvil or {}
                all = r[op.kind == "T" and "table" or "anvil"]
            elseif root then
                data[root] = {}
                all = data[root]
            else
                CSWarn("apply root missing kind=" .. tostring(op.kind) .. " pid=" .. key)
                return false
            end
        end
        local state = all[change.key]
        if not state and (op.kind == "T" or op.kind == "V") then
            local legacyKey = Key(op.col, op.row, 0)
            local legacy = all[legacyKey]
            if type(legacy) == "table" and legacy.owner == nil then
                all[legacyKey] = nil
                state = legacy
            end
        end
        if not state then state = Blank(op.kind, op.col, op.row) end
        all[change.key] = state
        undo[#undo + 1] = { kind = op.kind, key = change.key, index = op.index,
            value = Copy(Slots(op.kind, state)[op.index]), existed = type(state[op.index]) == "table" }
        if op.kind == "T" or op.kind == "V" then
            local value = change.value
            if value and type(value.ench) == "string" then value.ench = MCF_ENCH.Unpack(value.ench) end
            state[op.index] = value
            state.dim, state.team = op.dim, tonumber(team) or state.team
            state.owner, state.col, state.row = tonumber(pid), op.col, op.row
            if op.index == "lapis" then state.lapis = value and value.count or 0 end
            if op.kind == "T" and op.index == "item" then ST.EnchDirty(state) end
            ST.EnchBump(state)
        else
            Slots(op.kind, state)[op.index] = change.value
        end
        state.writeFrame = frame
    end
    C.appliedSeq[key] = number
    C.undo[number] = undo
    local pendingUndo, oldest = 0, nil
    for s in pairs(C.undo) do
        pendingUndo = pendingUndo + 1
        if oldest == nil or s < oldest then oldest = s end
    end
    if pendingUndo > 8 and oldest ~= nil and oldest ~= number then C.undo[oldest] = nil end
-- 提交完把熔炉真值再喊一遍（多发无所谓，漏发才是问题）
    BroadcastFurnaceKeys(furnaceKeys)
    return true
end
-- 事务后半段失败时撤销已落地的容器写入（容器先于背包提交，不能只留一半）。
function mcf_container_undo(pid, seq)
    local number = tonumber(seq)
    if number == nil then return false end
    local undo = C.undo and C.undo[number]
    if type(undo) ~= "table" then return false end
    C.undo[number] = nil
    local furnaceKeys = {}
    for i = #undo, 1, -1 do
        local entry = undo[i]
        local all = Store(entry.kind)
        local state = all and all[entry.key]
        if entry.kind == "F" then furnaceKeys[#furnaceKeys + 1] = entry.key end
        if state ~= nil then
            local slots = Slots(entry.kind, state)
            slots[entry.index] = entry.existed and Copy(entry.value) or nil
        end
    end
    local key = tostring(pid)
    if C.appliedSeq[key] == number then C.appliedSeq[key] = number - 1 end
-- 回退后的真值也要喊一遍：别的端可能已经吃过先发的槽位广播
    BroadcastFurnaceKeys(furnaceKeys)
    CSWarn("container undo pid=" .. key .. " seq=" .. tostring(number))
    return true
end
-- 整笔预测回滚时容器与背包要恢复到同一个共同基线。
function mcf_container_rollback(pid)
    for key, cached in pairs(C.localStates) do
        if tonumber(cached.owner) == tonumber(pid) then C.localStates[key] = nil end
    end
    if tonumber(ST.pid) == tonumber(pid) then
        ST.rightHeld, ST.leftHeld, ST.invLeftHeld = false, false, false
        ST.leftDrag, ST.splitSession, ST.splitFallback = nil, nil, nil
    end
    return true
end
function mcf_container_ack(lines, accepted, pid, seq)  -- 收到共同结果后只重建本地预测 容器本身不在这里修改
    local number = tonumber(seq)
    if number ~= nil and C.undo ~= nil then C.undo[number] = nil end
    if accepted ~= true then
        CSWarn("reject pid=" .. tostring(pid) .. " seq=" .. tostring(seq) .. " ops=" .. table.concat(lines, ";"))
    end
    local merged = true -- 后续手势是否仍可完整保留
    local sawOp = false  -- 本次事务是否真的包含容器操作
    local onlyDeposit = true
    for lineIndex = 1, #lines do  -- 查找这次事务涉及的本地容器
        local op = Decode(lines[lineIndex])  -- 已发送的容器操作
        if op then
            sawOp = true
            if op.kind ~= "F" or not IsDepositOp(op) then onlyDeposit = false end
            local containerKey
            if op.kind == "E" then
                containerKey = EnderKey(op.col)
            elseif op.kind == "T" or op.kind == "V" then
                containerKey = Key(op.col, op.row, op.dim, pid)
            else
                containerKey = Key(op.col, op.row, op.dim)
            end
            local key = op.kind .. ":" .. containerKey  -- 对应本地缓存
            local cached = C.localStates[key]  -- 本机预测记录
            if cached and tonumber(cached.owner) == tonumber(pid) then
                local all = Store(op.kind)  -- 最新共同容器集合
                local state = all and all[containerKey] or Blank(op.kind, op.col, op.row)  -- 最新共同容器
                local oldSlots = Slots(op.kind, cached.base)  -- 原预测基线
                local localSlots = Slots(op.kind, cached.state)  -- 当前本地预测
                local sharedSlots = Slots(op.kind, state)  -- 最新共同槽位
-- sent 要还原成"这条操作想写成的样子"：耐久 / 词条都算格子状态，
-- 少了词条时一笔"只改附魔"的写入会被误判成"共同值已分叉"
                local sent = op.count > 0 and { item = op.item, count = op.count,
                    dur = op.newDur, ench = op.newEnch } or nil
                if accepted ~= true or SameSlot(localSlots[op.index], sent) then
                    localSlots[op.index] = Copy(sharedSlots[op.index])
                elseif not SameSlot(sharedSlots[op.index], sent) then
                    merged = false
                end
                oldSlots[op.index] = Copy(sharedSlots[op.index])
            end
        end
    end
    if accepted ~= true then
        if sawOp and onlyDeposit and FURNACE_DEPOSIT_BOUNCE == true then
-- 仅弹回开关开启时才可能出现这种整批放入被拒
            ST.status = LangPickCs("熔炉暂不接收放入 物品已退回",
                "Furnace is not accepting deposits, items returned")
        else
            ST.status = LangPickCs("容器内容已变化 本次操作已回滚",
                "Container changed, this operation was rolled back")
        end
        CSLog("  rollback status set")
    end
    return merged
end
ST.FurnaceState = function(create)  -- 熔炉 UI 读取只返回本地副本
    if not ST.cell then return nil end
    return C.Local("F", ST.cell.col, ST.cell.row, create)
end
ST.ChestState = function(create)  -- 箱子 UI 读取只返回本地副本
-- 末影箱复用的是 chest 面板，必须在这里保留分派：
-- 本文件在 _MCF_world/script.lua 里最后加载，会把
-- modules/functions/scripts/station/30_inventory.lua 里的同名函数整体覆盖；
-- 少了这一行，末影箱会去读坐标对应的普通箱子（通常是空的），
-- 在里面放东西等于往一个不存在的箱子写，面板随即被自愈逻辑关掉。
-- 末影箱与格子坐标无关，所以分派要放在 ST.cell 判空之前。
    if ST.ender == true then return ST.EnderState(create) end
    if not ST.cell then return nil end
    return C.Local("H", ST.cell.col, ST.cell.row, create)
end
ST.EnchRecord = function(create) -- 面板只读写预测副本
    if not ST.cell then return nil end
    return C.Local(ST.enchKind == "anvil" and "V" or "T", ST.cell.col, ST.cell.row, create)
end
ST.EnderState = function(create)  -- 末影箱 UI：按玩家取自己那份仓库（与格子坐标无关）
    return C.Local("E", 0, 0, create)
end
-- 熔炉槽位同步交回 40_furnace.lua 的广播实现（需求 2026-12-04：放料 / 熔炼 /
-- 取出统一广播；这里再覆盖成 no-op 的话，容器改动只剩背包事务一条腿）。
-- 箱子 / 附魔台仍然只走物品事务，保持 no-op。
ST.BroadcastChestSlot = function() return true end  -- 箱子变化由物品事务统一提交
ST.ApplyChestSlot = function() return false end
local oldTick = ST.TickFurnaces  -- 原始同步熔炼推进函数
ST.TickFurnaces = function(frame)  -- 用共同帧号防止重连或重复更新时重复燃烧
    data = data or {}
    if data.mcfFurnaceFrame == frame then return end
    data.mcfFurnaceFrame = frame
-- 面板开着时每帧固定归属：右键开面板那一帧取不到 pid 的话，之后的编辑会变成无主缓存
    if ST.cell ~= nil and type(B.PlayerId) == "function" then C.PinOwner(B.PlayerId()) end
    local done = oldTick(frame)
-- 面板开着时定期补发一次当前三格（需求 2026-12-04：可以多发，不能少发）。
-- 丢包 / 乱序 / 中途加入造成的偏差，最迟 5 秒后由这条补发拉回来。
    local tickFrame = tonumber(frame) or 0
    if ST.cell ~= nil and tickFrame % 125 == 0 and type(ST.BroadcastState) == "function" then
        local open = ST.FurnaceState(false)
        if type(open) == "table" then MCF_Invoke(ST.BroadcastState, open) end
    end
    return done
end
local oldLoad = Load  -- 根脚本原始加载入口
Load = function(gameStart)  -- 进入和重连时仅重建本地容器缓存
    C.localStates, C.appliedSeq, C.undo, C.repair, C.world, C.frame = {}, {}, {}, nil, nil, nil
    return oldLoad(gameStart)
end
local oldRestart = OnRestart
OnRestart = function(...)
    C.localStates, C.appliedSeq, C.undo, C.repair, C.world, C.frame = {}, {}, {}, nil, nil, nil
    return oldRestart(...)
end
-- 容器只从完整校验过的字节流恢复，各对象原子应用。
local MaxParts, PartBytes, Timeout = 1024, 56, 3000 -- 每轮分片上界、字节与等待帧
-- 与主包短包校验采用同一整数运算。
local function Checksum(text)
    local sum = 0.0 -- 正文校验值
    for i = 1, #text do sum = (sum * 131 + text:byte(i)) % 2147483647 end
    return math.floor(sum)
end
-- 固定顺序输出完整对象，包括空箱和熔炉进度。
function mcf_container_resync_packets(world, stamp)
    if type(data) ~= "table" or type(world) ~= "number" or type(stamp) ~= "number" then return {} end
    local output = {} -- 供主包批量出站的载荷
    local rows = {} -- 先保留完整行边界，再按原始字节切片
    local kinds = { "H", "F" } -- 仅恢复箱子和熔炉
    for i = 1, #kinds do
        local kind = kinds[i] -- 当前容器类
        for _, state in MCF_SortedPairs(Store(kind)) do
            if type(state) == "table" and type(state.col) == "number" and type(state.row) == "number" then
                local prefix = table.concat({ kind, state.col, state.row }, ",") -- 对象标识
                rows[#rows + 1] = prefix .. ",@," .. table.concat({ tonumber(state.burn) or 0,
                    tonumber(state.burnMax) or 0, tonumber(state.cook) or 0, state.lit and 1 or 0 }, ",")
                local slots = Slots(kind, state) -- 定序序列化物品槽
                Each(kind, function(index)
                    local item, count = Stack(slots[index]) -- 共用空槽语义
                    -- 需求 2026-12-01：词条一起进修复快照，掉线修复后箱子里的附魔剑不能变干净剑
                    if count > 0 then rows[#rows + 1] = prefix .. "," .. table.concat({ index, item, count, DurOf(slots[index]) or 0, EnchOf(slots[index]) or "" }, ",") end
                end)
            end
        end
    end
    local body = table.concat(rows, ";") -- 整轮对象数据
    local n, h = math.ceil(#body / PartBytes), Checksum(body) -- 分片数量与全量校验值
    if n > MaxParts then
        if type(LogToFile) == "function" then MCF_Invoke(LogToFile, "[MCF.CSync] repair exceeds part budget parts=" .. n) end
        return output
    end
    for i = 1, n do
        output[i] = table.concat({ world, stamp, i, n, h, body:sub((i - 1) * PartBytes + 1, i * PartBytes) }, "|")
        if #string.format("%q", output[i]) > 112 then return {} end
    end
    return output
end
-- 对象头与槽位全部校验后才写数据。
local function DecodeRepair(body)
    local objects, byKey = {}, {} -- 校验中的有序对象数组与索引
    for line in (body .. ";"):gmatch("(.-);") do
        local k, c, r, kindIndex, tail = line:match("^([HF]),(%d+),(%d+),([^,]+),(.+)$") -- 对象或槽位行
        if not k then return nil end
        local col, row = tonumber(c), tonumber(r) -- 对象格坐标
        if col > 1000000 or row > 1000000 then return nil end
        local key = k .. ":" .. Key(col, row) -- 修复对象的唯一键
        local e = byKey[key] -- 对象头记录
        if kindIndex == "@" then
            local a, b, d, lit = tail:match("^(%d+),(%d+),(%d+),([01])$") -- 熔炼进度及外观
            if e or not a or tonumber(a) > 100000000 or tonumber(b) > 100000000 or tonumber(d) > 100000000 then return nil end
            e = { kind = k, key = Key(col, row), state = Blank(k, col, row) }
            if k == "F" then e.state.burn, e.state.burnMax, e.state.cook, e.state.lit = tonumber(a), tonumber(b), tonumber(d), lit == "1" end
            objects[#objects + 1], byKey[key] = e, e
        else
            if not e then return nil end
            -- 槽位行：老格式 3 段（物品,数量,耐久），2026-12-01 起 4 段（追加词条包串，可空）
            local item, n, dur, ench = tail:match("^([%w_]+),(%d+),(%d+),(.*)$") -- 绝对槽位内容
            if not item then item, n, dur = tail:match("^([%w_]+),(%d+),(%d+)$") end
            n, dur = tonumber(n), tonumber(dur)
            if not item or #item > 80 or not n or n < 1 or n > 65535 or not dur or dur > 65535 then return nil end
            if ench ~= nil and ench ~= "" and (#ench > 240 or ench:find("[^%w_%+:%%]")) then return nil end
            local index = k == "H" and tonumber(kindIndex) or kindIndex -- 箱子与熔炉使用不同索引
            if k == "H" then
                if type(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > 27 then return nil end
            elseif index ~= "input" and index ~= "fuel" and index ~= "output" then return nil end
            local slots = Slots(k, e.state) -- 暂存对象的槽位
            if slots[index] then return nil end
            slots[index] = { item = item, count = n, dur = dur > 0 and dur or nil,
                ench = (ench ~= nil and ench ~= "") and ench or nil }
        end
    end
    return objects
end
-- 主包读取坐标并在自己的共同方块表验证，无需二层 CallScript。
function mcf_container_repair_candidates(world, stamp, count)
    local recv = C.repair
    if not recv or recv.world ~= world or recv.stamp ~= stamp or recv.total ~= count or not recv.objects then return nil end
    local cells = {} -- 候选格与对象种类
    for i = 1, #recv.objects do
        local e = recv.objects[i]
        cells[i] = { e.kind, e.state.col, e.state.row }
    end
    return cells
end
-- 整轮校验完成后，逐对象提交仍然匹配世界的状态。
function mcf_container_repair_commit(world, stamp, count, allowed)
    local recv = C.repair
    if not recv or recv.world ~= world or recv.stamp ~= stamp or recv.total ~= count
        or not recv.objects or type(allowed) ~= "table" then return false end
    for i = 1, #recv.objects do
        local e = recv.objects[i]
        local name = roots[e.kind]
        local all = data[name]
        local old = all and all[e.key]
        -- 活跃熔炉不被旧烹饪进度覆盖；新交互使用对象写入水位判定。
        if allowed[tostring(i)] == true and (not old or (stamp > (tonumber(old.writeFrame) or -1)
            and (e.kind ~= "F" or ((tonumber(old.burn) or 0) == 0 and old.brokenSeed == nil)))) then
            if not all then all = {}; data[name] = all end
            e.state.writeFrame = stamp
            all[e.key] = e.state
        end
    end
    recv.objects = nil
    return true
end
-- 收片缓冲只保留新一轮；旧轮和缺片不会触碰容器。
function MCF_ContainerSync(packet, frame)
    if type(packet) ~= "string" or #string.format("%q", packet) > 112 or type(frame) ~= "number" then return false end
    local w, t, p, n, h, body = packet:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(.*)$") -- 分片头
    local world, stamp, part, total, hash = tonumber(w), tonumber(t), tonumber(p), tonumber(n), tonumber(h) -- 轮次与边界
    if not world or not stamp or stamp > frame + 1 or frame - stamp > Timeout or not part or not total or not hash
        or part < 1 or part > total or total > MaxParts or #body < 1 or #body > PartBytes
        or (part < total and #body ~= PartBytes) then return false end
    local recv = C.repair -- 本机分片缓存
    if not recv or recv.world ~= world or frame < recv.frame or stamp > recv.stamp then
        recv = { world = world, stamp = stamp, frame = frame, total = total, hash = hash, parts = {}, got = 0 }
        C.repair = recv
    end
    if stamp ~= recv.stamp or recv.total ~= total or recv.hash ~= hash or recv.done then return false end
    if recv.parts[part] then return recv.parts[part] == body end
    recv.parts[part], recv.got = body, recv.got + 1
    if recv.got < recv.total then return true end
    local full = table.concat(recv.parts) -- 自原始字节片重组
    if Checksum(full) ~= hash then C.repair = nil; return false end
    local objects = DecodeRepair(full) -- 在完整解码前不写容器
    if not objects then C.repair = nil; return false end
    recv.done, recv.parts, recv.objects = true, nil, objects
    return true
end

local migrationKinds = { "H", "E", "F", "T", "V" }
function C.RestoreExperienceOrbs(frame) -- 只在旧存档扫描一次，未就绪的容器延后释放。
    local migration = data.mcfStoredOrbMigration
    if not migration then
        migration = { queue = {} }
        data.mcfStoredOrbMigration = migration
        for i = 1, #migrationKinds do
            local kind = migrationKinds[i]
            for key, state in MCF_SortedPairs(Store(kind) or {}) do
                local slots = Slots(kind, state)
                Each(kind, function(slot)
                    local value = slots[slot]
                    if type(value) == "table" and value.item == "experience_orb" then
                        migration.queue[#migration.queue + 1] = { kind = kind, key = key, slot = slot }
                    end
                end)
            end
        end
    end
    local q = migration.queue
    if not q or #q == 0 then migration.queue = nil; return end
    if frame % 25 ~= 0 then return end
    local i = math.min(migration.cursor or 1, #q)
    for n = 1, math.min(#q, 8) do
        local job = q[i]
        local all = Store(job.kind)
        local state = all and all[job.key]
        local slots = Slots(job.kind, state)
        local stack = slots[job.slot]
        local done = type(stack) ~= "table" or stack.item ~= "experience_orb"
        if not done then
            local c, row = tostring(job.key):match("(%-?%d+):(%-?%d+)$")
            local count = math.floor(tonumber(stack.count) or 0)
            done = count <= 0 or MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_xp_migrate_container",
                { job, count, state.col or tonumber(c) or 0, state.row or tonumber(row) or 0, state.dim or 0 }, false) == true
            if done then
                slots[job.slot] = nil
                if job.kind == "T" or job.kind == "V" then ST.EnchBump(state) end
            end
        end
        if done then table.remove(q, i) else i = i + 1 end
        if #q == 0 then migration.queue = nil; return end
        if i > #q then i = 1 end
    end
    migration.cursor = i
end
