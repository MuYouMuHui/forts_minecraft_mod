-- 玩家世界操作只在共同事件中落地 本地挖掘进度和鼠标选择不写共享世界
Grid.Actions = {}  -- 方块操作请求与共同验证接口
local Actions = Grid.Actions  -- 方块操作模块引用
local Mining = Blocks.Mining  -- 原有挖掘交互模块
local pending = {}  -- 仅本机使用的等待回执格子集合
local requestSequence = {}  -- 仅本机使用的操作请求序号
local oldInput = Grid.Input.OnKey  -- 原有键鼠分发入口
local oldCanBreak = Mining.CanBreakAt  -- 原有本地挖掘范围与视线检查
local oldCanInteract = Mining.CanInteract  -- 原有功能方块距离检查
local oldPlace = Mining.CanPlaceAt  -- 原有本地放置检查
local Predictions = Grid.Predictions  -- 方块放置预测登记表（block_predict.lua 先于本文件加载）
local rightDown = false  -- 世界右键按下状态 不依赖系统重复按键
local rightNext = 0  -- 下一次连续放置的物理帧
local function ActorCall(name, arguments, fallback)  -- 调用人物模块并在缺少依赖时拒绝共享操作
    if type(MCF_CallScript) ~= "function" then return fallback end
    return MCF_CallScript(MCF_Target("_mcf_players"), -1, name, arguments or {}, fallback)
end
local function InputState()  -- 读取本机输入意图 仅用于生成请求和决定界面操作
    return ActorCall("mcf_player_input_state", {}, { alive = false })
end
local function Integer(value, minimum, maximum)  -- 验证协议整数并排除非数和无穷值
    local number = tonumber(value)  -- 待检查的数值
    if not number or number ~= number or number < minimum or number > maximum or number ~= math.floor(number) then return nil end
    return number
end
-- 实时编辑与重进对账共用维度格键。
local function Remember(col, row, name, playerLeaf)
    Grid.BlockSync.Remember(Blocks.viewDim or 0, col, row, name, playerLeaf)
end
-- [Codex 2026-11-20] Shared edit metadata persists player-placed leaves across rejoin.
function mcf_api_PlayerPlacedLeaf(dim, col, row)
    local edits = type(data) == "table" and data.mcfBlockEdits or nil
    local entry = type(edits) == "table" and edits[Blocks.EditKey(tonumber(dim) or 0, col, row)] or nil
    return { placed = type(entry) == "table" and entry.playerLeaf == true }
end
function Actions.Request(kind, col, row, name)  -- 本地仅提交意图 不提前修改地图 背包或掉落物
    local state = InputState()  -- 本机操作者及选中格子
    if type(state) ~= "table" or state.alive ~= true or state.open == true then return false end
    if kind ~= "B" and kind ~= "P" and kind ~= "C" then return false end  -- C = 连锁破坏（需求 2026-11-22）
    if not Grid.Grid.InRange(col, row) then return false end
    local key = tostring(kind) .. ":" .. tostring(col) .. ":" .. tostring(row)  -- 本地待处理目标（按操作类别区分：B 与 follow-up C 同格不互相节流）
    local frame = tonumber(Grid.Utils.frame) or 0  -- 本地请求节流所用物理帧
    if pending[key] and frame < pending[key].expires then return false end
    local playerKey = tostring(state.pid)  -- 稳定人物记录键
    local known = data.mcfBlockActions and data.mcfBlockActions[playerKey] or 0  -- 已共同确认的请求序号
    local sequence = math.max(requestSequence[playerKey] or 0, known) + 1  -- 新请求的独立序号
    local packet = table.concat({ Grid.Api.WorldSerial(), Dim.LocalIndex(), state.pid, state.generation or 0, sequence, kind, col, row, name or "", state.slot or 1 }, "|")  -- 带世界号 维度 生命代数 的完整操作参数
    if not Grid.Api.IsSyncPacket(packet) or type(SendScriptEvent) ~= "function"
        or not Grid.Api.SendEventLater("MCF_BlockAction", packet, MCF_Target("_mcf")) then return false end
    requestSequence[playerKey] = sequence
    pending[key] = { sequence = sequence, pid = state.pid, expires = frame + 250 }
    return true, sequence  -- 第二个返回值给放置预测登记用
end
-- 距离门 / 路径门的诊断行：每个 kind 每进程只打一行，方便 grep "[MCF.Reach]"。
-- 本文件上下文的局部 Util 恒为 nil（见 01_bootstrap.lua 说明），兜底走 Grid.Utils.LogBoth。
local reachLogged = {}  -- kind("dist"/"path") -> true
local function LogReach(line)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, line)
    elseif type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, line)
    end
end
local function SharedReach(record, col, row, placing)  -- 只用已广播的人物位置和共同方块表检查距离及视线
    local cell = tonumber(Grid.Grid.cellSize) or 128  -- 共同网格尺寸
    local x, y = Grid.Grid.WorldFromCell(col, row)  -- 目标格中心世界坐标
    if not x or type(record.x) ~= "number" or type(record.y) ~= "number" then return false end
-- 距离门：放置走 Mining.PlaceReachCells()（基础 MaxPlaceCells + 当前模式的加成，
-- 加成表见 config/blocks.lua 的 PlaceReachBonus —— 与本地预检 blocks/mining 的
-- CanPlaceAt **同一个函数**，两边不会各算一套）；
-- 破坏仍用 MaxReachCells（加成只针对放置）。
-- 共享函数拿不到（模块未装载）时按老口径兜底，行为与改动前一致。
    local reach = tonumber(Blocks.config.MaxReachCells) or 4  -- 对应操作的距离限制
    if placing then
        if type(Mining.PlaceReachCells) == "function" then
            reach = Mining.PlaceReachCells()
        else
            reach = tonumber(Blocks.config.MaxPlaceCells) or 4
        end
    end
    local slack = math.max(0, tonumber(Blocks.config.ActionReachSlackCells) or 0.75)  -- 已同步姿态包的距离容差
    local dx, dy = x - record.x, y - record.y  -- 共同世界坐标差
    local dist = math.sqrt(dx * dx + dy * dy) / cell  -- 诊断用的格数距离
    if reach > 0 and dx * dx + dy * dy > ((reach + slack) * cell) ^ 2 then
        if not reachLogged.dist then
            reachLogged.dist = true
            LogReach("[MCF.Reach] kind=dist col=" .. tostring(col) .. " row=" .. tostring(row)
                .. " ax=" .. tostring(record.x) .. " ay=" .. tostring(record.y)
                .. " dist=" .. string.format("%.2f", dist) .. " reach=" .. tostring(reach))
        end
        return false
    end
    local previousX, previousY = Mining.actorX, Mining.actorY  -- 仅用于恢复本机界面查询上下文
    Mining.actorX, Mining.actorY = record.x, record.y
-- ★ 不能写 "placing and PlacePathCheck or MiningPathCheck"：PlacePathCheck 为 false 时
-- and/or 会退化成 MiningPathCheck，放置会按挖掘的开关走（老 bug）。
    local pathEnabled = Blocks.config.MiningPathCheck
    if placing then pathEnabled = Blocks.config.PlacePathCheck end
-- 放置也按"最近点"瞄准：玩家瞄的是方块表面，格心射线在贴地处容易误判
    local blocked, blockedRow = Mining.PathBlockedTo(col, row, pathEnabled, true)  -- 按共同位置执行同一射线检查
    Mining.actorX, Mining.actorY = previousX, previousY
    if blocked ~= nil and not reachLogged.path then
        reachLogged.path = true
        LogReach("[MCF.Reach] kind=path col=" .. tostring(col) .. " row=" .. tostring(row)
            .. " ax=" .. tostring(record.x) .. " ay=" .. tostring(record.y)
            .. " blocked=" .. tostring(blocked) .. "," .. tostring(blockedRow))
    end
    return blocked == nil
end
-- 模式放置规则（起床战争：玩家初始点 / 物资生成点 / 村民位置的 3x3 内禁止放置；
-- PlaceBlocked 恒
-- 返回 nil，这里恒放行；代码保留，改回 true 即恢复）
-- 本地预检（blocks/mining.lua）已经拦过一道，这里是**共同落地**的最终裁决：
-- 两边读同一份 data.mcfBWProtect，任何端算出来的结论都一样，
-- 不会出现"我这放了、别人那边没有"。
local function PlaceAllowed(col, row, name)
    if type(Grid) ~= "table" or type(Grid.BedWars) ~= "table" then return true end
    if type(Grid.BedWars.PlaceBlocked) ~= "function" then return true end
    local ok, deny = MCF_Invoke(Grid.BedWars.PlaceBlocked, col, row, name)
    if not ok then return true end
    return type(deny) ~= "string"
end
-- 共同事件拒绝点：每个 (kind:reason) 组合只留一行，方便 grep "reject"。
local rejectLogged = {}  -- 已打印过的拒绝组合
local function RejectAction(kind, reason, col, row, name, pid, slot)  -- 仅记录拒绝现场 不改变判定与返回值
    local key = tostring(kind) .. ":" .. tostring(reason)
    if rejectLogged[key] == true then return end
    rejectLogged[key] = true
    local line = "[MCF.BlockAction] reject " .. tostring(kind) .. " reason=" .. tostring(reason)
        .. " col=" .. tostring(col) .. " row=" .. tostring(row) .. " name=" .. tostring(name)
        .. " pid=" .. tostring(pid) .. " slot=" .. tostring(slot)
-- 本文件上下文的局部 Util 恒为 nil（见 01_bootstrap.lua 说明），兜底走 Grid.Utils.LogBoth
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, line)
    elseif type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, line)
    end
end
local function ApplyBlockAction(params)  -- 所有实例共同验证生命代数与目标后一次性修改方块和背包
    if type(params) ~= "string" then
        RejectAction("action", "bad_payload")
        return false
    end
    local ws, ds, ps, gs, ss, kind, cs, rs, name, slotText = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([BPC])|(%d+)|(%d+)|([%w_]+)|(%d+)$")  -- 严格解析方块操作协议（C = 连锁破坏）
    local serial, pid = Integer(ws, 1, 16000000), Integer(ps, 1, 159999)  -- 世界号及稳定人物编号
    local dim = Integer(ds, 0, 255)  -- 目标维度下标
    local generation, sequence = Integer(gs, 0, 16000000), Integer(ss, 1, 16000000)  -- 生命代数及去重序号
    local col, row = Integer(cs, 0, 1000000), Integer(rs, 0, 1000000)  -- 目标网格坐标
    local slot = Integer(slotText, 1, 36)  -- 请求所用背包槽位
    if not serial or not pid or dim == nil or not generation or not sequence or not col or not row or not slot then
        RejectAction("action", "bad_packet", col, row, name, pid, slot)
        return false
    end
    local key = tostring(kind) .. ":" .. tostring(col) .. ":" .. tostring(row)  -- 本机回执对应的格子键（与 Actions.Request 同一口径，带操作类别）
    if pending[key] and pending[key].pid == pid and pending[key].sequence == sequence then pending[key] = nil end
    if serial ~= Grid.Api.WorldSerial() then
        RejectAction("action", "stale_world", col, row, name, pid, slot)
        return false
    end
    if not Grid.Grid.InRange(col, row) then
        RejectAction("action", "out_of_range", col, row, name, pid, slot)
        return false
    end
    data.mcfBlockActions = data.mcfBlockActions or {}
    local playerKey = tostring(pid)  -- 共同请求去重键
    if sequence <= (data.mcfBlockActions[playerKey] or 0) then
        RejectAction("action", "stale_seq", col, row, name, pid, slot)
        return false
    end
    data.mcfBlockActions[playerKey] = sequence
    local record = ActorCall("mcf_players_action_record", { pid }, nil)  -- 共同人物数据 不能读取本地控制人物
    if type(record) ~= "table" or record.alive ~= true then
        RejectAction("action", "no_record", col, row, name, pid, slot)
        return false
    end
    if record.generation ~= generation then
        RejectAction("action", "generation", col, row, name, pid, slot)
        return false
    end
-- 维度闸：请求声明的维度必须等于该玩家记录里的维度，否则视为伪造
    if math.floor(tonumber(record.worldIndex) or 0) ~= dim then
        RejectAction("action", "dim_mismatch", col, row, name, pid, slot)
        return false
    end
    local placing = kind == "P"  -- 当前请求是否为放置
    local actionKind = placing and "place" or "break"  -- 拒绝日志用的操作类别
    if not SharedReach(record, col, row, placing) then
        RejectAction(actionKind, "reach", col, row, name, pid, slot)
        return false
    end
    local current = Blocks.Get(Blocks.At(col, row))  -- 接收事件时的真实目标方块
    local entry = record.slots and record.slots[slot]  -- 接收事件时的真实手持堆叠
-- 连锁破坏（需求 2026-11-22 / 2026-11-23）：C 只接受"刚刚用 B 真正破坏过同一格"
-- 的 follow-up（防隔空连锁：对着空气格发 C 不能把旁边矿脉带走）。
-- 校验项：同一玩家、同一格、同一方块名、序号紧邻（B 的下一号）。
    if kind == "C" then
        local lastBreak = type(Actions.Breaks) == "table" and Actions.Breaks[playerKey] or nil
        if type(lastBreak) ~= "table" or lastBreak.col ~= col or lastBreak.row ~= row
            or lastBreak.name ~= name
            or (tonumber(lastBreak.sequence) or -1) + 1 ~= sequence then
            RejectAction(actionKind, "chain_without_break", col, row, name, pid, slot)
            return false
        end
        Actions.Breaks[playerKey] = nil  -- 一次破坏只允许一条 follow-up 连锁
        if Blocks.Chain == nil or type(Blocks.Chain.Execute) ~= "function" then
            RejectAction(actionKind, "chain_missing", col, row, name, pid, slot)
            return false
        end
        if Blocks.Chain.Execute(record, pid, slot, col, row, name, generation, sequence) ~= true then
            RejectAction(actionKind, "chain_rejected", col, row, name, pid, slot)
            return false
        end
        if Grid.Selection and Grid.Selection.Invalidate then Grid.Selection.Invalidate() end
        return true
    end
    if placing then
-- 起床战争：受保护区域（出生点 / 物资生成点 / 村民位置的 3x3）内禁止放置。
-- 床的两格由下面的 Blocks.Bed.CanPlaceAt 一起校验（它内部也问同一个规则）。
        if not PlaceAllowed(col, row, name) then
            RejectAction(actionKind, "protected", col, row, name, pid, slot)
            return false
        end
-- 饥饿游戏：TNT 只能扔不能放（右键已在 input.lua 改道 item.use 投掷）。
-- 这里再兜一道硬闸 —— 投掷消耗失败时右键会掉到放置分支，本地预检也各有
-- 时序差异，只有"共同放置动作"这一层能保证任何入口都放不下。
-- ★ MCF_Invoke 的第二个返回值才是函数返回值（第一个是 pcall 标志）。
        if name == "tnt" and type(Grid) == "table"
            and type(Grid.Explosion) == "table"
            and type(Grid.Explosion.PlaceBlockAllowed) == "function" then
            local okTnt, tntAllowed = MCF_Invoke(Grid.Explosion.PlaceBlockAllowed)
            if okTnt and tntAllowed == false then
                RejectAction(actionKind, "tnt_blocked", col, row, name, pid, slot)
                return false
            end
        end
-- 双格床：一件物品铺两格（床头 + 床尾）。这里只扣**一件**，两格一起落。
-- 朝向取共同记录里的 facing（面朝东 = 床头在东侧，床尾压在目标格），
-- 拿不到朝向记录时用"人物 -> 目标格"的水平方向兜底（见 Blocks.Bed.Facing）。
        if type(Blocks.Bed) == "table" and Blocks.Bed.IsBedItem(name) then
            local color = Blocks.Bed.ColorOfItem(name)
            if color == nil then
                RejectAction(actionKind, "bed_color", col, row, name, pid, slot)
                return false
            end
            if not entry or entry.item ~= name then
                RejectAction(actionKind, "item_mismatch", col, row, name, pid, slot)
                return false
            end
            if (entry.count or 0) < 1 then
                RejectAction(actionKind, "no_item", col, row, name, pid, slot)
                return false
            end
            local dir = Blocks.Bed.Facing(record, col, row)  -- 本次放置的左右朝向
            if not Blocks.Bed.CanPlaceAt(col, row, dir) then
                RejectAction(actionKind, "bed_occupied", col, row, name, pid, slot)
                return false
            end
            local headCol, headRow = Blocks.Bed.Cells(col, row, dir)  -- 床头落在朝向那一侧
            local skyBed = Terrain.Sample.skyStep or -1  -- 共同地形的天空方向
            local bodyColBed, bodyRowBed = Grid.Grid.CellFromWorld(record.x, record.y)  -- 操作者脚底格
            if bodyColBed ~= nil then
-- 人物的身体格不能压床：床头 / 床尾两格都查一遍
                local blockedFoot = (bodyColBed == col) and (row == bodyRowBed or row == bodyRowBed + skyBed)
                local blockedHead = (bodyColBed == headCol) and (headRow == bodyRowBed or headRow == bodyRowBed + skyBed)
                if blockedFoot or blockedHead then
                    RejectAction(actionKind, "body_overlap", col, row, name, pid, slot)
                    return false
                end
            end
            if not ActorCall("mcf_players_shared_consume", { pid, slot, name, generation }, false) then
                RejectAction(actionKind, "consume", col, row, name, pid, slot)
                return false
            end
            if not Blocks.Bed.PlacePair(color, col, row, dir) then
                ActorCall("mcf_players_shared_refund", { pid, slot, name }, false)
                RejectAction(actionKind, "place_failed", col, row, name, pid, slot)
                return false
            end
            if Grid.Selection and Grid.Selection.Invalidate then Grid.Selection.Invalidate() end
            return true
        end
        local id = Blocks.IdOf(name)  -- 要放置的共同方块类型
        local definition = Blocks.byId[id]  -- 方块注册定义
        local existing = Blocks.At(col, row)  -- 目标格现在的方块
-- 水 / 岩浆是可替换的流体：往水里放方块直接顶掉它（和原版一样），
-- 其它方块仍然要目标格为空才能放。
        local existingDef = (existing ~= nil and existing ~= 0) and Blocks.byId[existing] or nil
        local replaceable = existingDef ~= nil
            and (existingDef.liquid ~= nil or existingDef.category == "liquid")
        if existing ~= 0 and not replaceable then
            RejectAction(actionKind, "cell_occupied", col, row, name, pid, slot)
            return false
        end
        if id == 0 then
            RejectAction(actionKind, "no_block", col, row, name, pid, slot)
            return false
        end
        if not entry then
            RejectAction(actionKind, "no_entry", col, row, name, pid, slot)
            return false
        end
        if entry.item ~= name then
            RejectAction(actionKind, "item_mismatch", col, row, name, pid, slot)
            return false
        end
        if (entry.count or 0) < 1 then
            RejectAction(actionKind, "no_item", col, row, name, pid, slot)
            return false
        end
        local sky = Terrain.Sample.skyStep or -1  -- 共同地形的天空方向
        if definition and definition.category == "sapling" and not Blocks.CanPlantSapling(Blocks.At(col, row - sky)) then
            RejectAction(actionKind, "sapling_support", col, row, name, pid, slot)
            return false
        end
        local bodyCol, bodyRow = Grid.Grid.CellFromWorld(record.x, record.y)  -- 操作者所在的共同脚底格
        if bodyCol == col and (row == bodyRow or row == bodyRow + sky) then
            RejectAction(actionKind, "body_overlap", col, row, name, pid, slot)
            return false
        end
        if not ActorCall("mcf_players_shared_consume", { pid, slot, name, generation }, false) then
            RejectAction(actionKind, "consume", col, row, name, pid, slot)
            return false
        end
        if not Blocks.Place(col, row, id) then
            ActorCall("mcf_players_shared_refund", { pid, slot, name }, false)
            RejectAction(actionKind, "place_failed", col, row, name, pid, slot)
            return false
        end
        local placedDef = Blocks.byId[id] -- [Codex 2026-11-20]
        Remember(col, row, name, type(placedDef) == "table" and placedDef.category == "leaves")
-- 放置音效：所有端都会走到这里，按“新方块类型”播一次
        if Grid.Sound ~= nil and type(Grid.Sound.Block) == "function" then
            MCF_Invoke(Grid.Sound.Block, "place", id, col, row)
        end
        if Grid.BiomeBridge and Grid.BiomeBridge.NotifyBlockPlaced then Grid.BiomeBridge.NotifyBlockPlaced(col, row, name, Blocks.viewDim) end
-- 放置即点燃：放的是 TNT 且当前模式开了 place 引爆 → 各端在同一共同事件里
-- 各自 Prime（本体移除 + 闪烁 + 引信），时序天然一致，不需要额外广播。
-- ★ E.Prime 里那次本体移除自带共同上下文（Actions.shared），所以移除结果会
-- 全端一致地记进 data.mcfBlockEdits —— 原先"只有权威端补一条 RecordEdit
-- 逐格广播"的写法已删除（那是丢失幽灵方块的来源，见 explosion.lua 文件头）。
-- 模式开关读 config/explosion.lua 的 Ignite.place（起床战争 true；生存暂开；饥饿 false）。
        if name == "tnt" and type(Grid.Explosion) == "table"
            and type(Grid.Explosion.OnPlacedShared) == "function" then
            MCF_Invoke(Grid.Explosion.OnPlacedShared, col, row, pid)
        end
    else
        if not current or current.name ~= name then
            RejectAction(actionKind, "target_mismatch", col, row, name, pid, slot)
            return false
        end
-- 打火石点燃已改到**右键**（2026-11）：explosion.lua 的 item.use 绑定
-- （MCFRegistry.Bind("flint_and_steel", "item.use", ...)），模式开关仍是
-- Ignite.flint。这里不再改判 —— 左键照常走下面的破坏分支（挖掉 TNT 掉物品）。
        local definition = entry and ActorCall("mcf_items_define", { entry.item }, nil) or nil  -- 由实际持有物品查询工具类型
        local tool = definition and definition.tool or nil  -- 共同工具类型（只影响速度与掉落过滤，不拦破坏）
        local dropSeed = tostring(pid) .. ":" .. tostring(sequence)
        Actions.dropSeed = dropSeed
        Actions.shared = true
        -- tool = 挖矿者的共享工具类型（由共同事件参数 entry.item 解析，全端一致），
        -- 透传给树叶苹果的剪刀过滤，避免别的端读本机手持物造成口径偏差
        local removed = Blocks.Remove(col, row, false, "player", tool)  -- 同一共同事件修改方块并生成掉落
        Actions.shared = false
        Actions.dropSeed = nil
        if not removed then
            RejectAction(actionKind, "remove_failed", col, row, name, pid, slot)
            return false
        end
-- 记下"这个玩家刚刚真正破坏了这一格"：紧跟的 follow-up 连锁（kind C）用它做
-- "必须先破坏指向方块"的共同侧终审，见上面的 C 分支。
        Actions.Breaks = Actions.Breaks or {}
        Actions.Breaks[playerKey] = { col = col, row = row, name = name, sequence = sequence }
-- 挖掘扣耐久：剑 / 重锤挖方块扣 2，其它有耐久的物品扣 1（原版口径）。
-- entry / definition 都来自共同记录，全端同一结论；空手 / 无耐久物品不扣。
        local durabilityCost = 1
        if definition ~= nil and (definition.weapon == "sword" or definition.weapon == "mace") then
            durabilityCost = 2
        end
        if entry ~= nil then
            ActorCall("mcf_players_shared_damage_item", { pid, slot, entry.item, generation, durabilityCost }, false)
        end
        Remember(col, row, "")
        if name == "chest" and type(Grid) == "table" and type(Grid.ChestBreak) == "table"
            and type(Grid.ChestBreak.Drop) == "function" then
-- ★ 需求：箱子被挖掉要掉落里面的物品。箱子数据在 _MCF_world，
-- 但取世界坐标 + 生成掉落物必须在 _MCF 自己的脚本上下文里做
-- （_MCF_world 再回调 _MCF 是二层嵌套 CallScript，拿不到返回值）。
-- 详见 scripts/blocks/chest_break.lua 的文件头说明。
            MCF_Invoke(Grid.ChestBreak.Drop, col, row, dropSeed, false)
        elseif type(MCF_CallScript) == "function" then
            MCF_CallScript(MCF_Target("_mcf_functions"), -1, "mcf_functions_on_block_broken", { name, col, row, dropSeed }, nil)
        end
-- 附魔拓展：附魔台 / 铁砧被挖掉时由拓展模组归还台内物品（书架无状态不用管）
        if (name == "enchanting_table" or name == "anvil") and type(MCF_CallScript) == "function" then
            MCF_CallScript(MCF_Target("_mcf_enchant"), -1, "mcf_enchant_block_broken", { name, col, row, dropSeed }, nil)
        end
-- 矿物经验：《我的世界》口径 —— 含经验矿物被玩家挖掉时按种子随机生成经验球。
-- 经验球 = xp_ 前缀掉落（count 段 = 经验点数），拾取转经验见 player/actions_sync.lua。
        local oreExp = (type(Grid) == "table" and type(Grid.ExpConfig) == "table")
            and Grid.ExpConfig.OreXP or nil
        if type(oreExp) == "table" and type(oreExp[name]) == "table"
            and type(mcf_items_spawn_shared) == "function" then
            local lo = math.max(0, math.floor(tonumber(oreExp[name][1]) or 0))
            local hi = math.max(lo, math.floor(tonumber(oreExp[name][2]) or lo))
            local seed = 0
            for seedByte = 1, #dropSeed do
                seed = (seed * 131 + string.byte(dropSeed, seedByte)) % 2147483647
            end
            local amount = (hi > lo) and (lo + seed % (hi - lo + 1)) or lo
            if amount > 0 then
                local wx, wy = Grid.Grid.WorldFromCell(col, row)
                if wx ~= nil and wy ~= nil then
                    mcf_items_spawn_shared("experience_orb", amount, wx, wy,
                        "xp_" .. dropSeed .. ":" .. name, 0, 0, 0, 0.94, Blocks.viewDim)
                end
            end
        end
-- 破坏后音效：按“被破坏方块类型”播一次（统一的类型播放表）
        if Grid.Sound ~= nil and type(Grid.Sound.Block) == "function" then
            MCF_Invoke(Grid.Sound.Block, "break", current.id or Blocks.IdOf(name), col, row)
        else
            Blocks.Sound.PlayAt(current.id or Blocks.IdOf(name), "break", col, row)
        end
    end
    if Grid.Selection and Grid.Selection.Invalidate then Grid.Selection.Invalidate() end
    return true
end
function MCF_BlockAction(params)  -- 共同事件入口：盲视验证 + 本机放置预测调和
-- 盲视验证：处理共同事件期间 Blocks.At 只认权威方块表，本机尚未确认的预测
-- 叠加不会影响校验结果，各端在"同一份世界"上得出同一结论（确定性不破）。
    local previous = Blocks.SetPredictBlind(true)  -- 进入盲视前的旧状态
-- 视图维度必须取载荷里的值：读本机维度会让各端在不同方块表上验证，必然分叉
    local targetDim = 0
    if type(params) == "string" then
        targetDim = Integer(params:match("^%d+|(%d+)|"), 0, 255) or 0
    end
    local ok, outcome = pcall(function()  -- 捕获异常以保证两种上下文状态必然恢复
        return Blocks.WithViewDim(targetDim, function() return ApplyBlockAction(params) end)
    end)
    Blocks.SetPredictBlind(previous)  -- 无论成败都恢复盲视状态
    if not ok then error(outcome) end
-- 放置预测调和：只有本机自己发出的请求才有登记记录，别人的请求取不到即跳过。
-- 确认 -> 清叠加遮罩（权威方块已在本机落格，控件同名无需重建）；
-- 拒绝（目标格被占 / 校验失败）-> 回滚：撤叠加 + 当场拆控件 + 释放在途扣减，
-- 此时该格不会消耗物品（消耗在共同事件里发生在校验之后）。
-- 重复 / 重放事件因登记已摘除而天然幂等。
    if type(params) == "string" then
-- 解析必须与 ApplyBlockAction 完全一致：方块名用 [%w_]+。旧写法 %w+ 不含下划线，
-- 所有方块名（biomes_oak_log 这类）都匹配失败 -> pid/sequence 取不到 -> Take 永远
-- 取不到登记 -> 预测只能等 250 帧超时回滚（方块凭空消失 + 在途扣减不回、放到一定
-- 数量后被放置闸门卡死）。
        local ws, ds, ps, gs, ss = params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|[BP]|%d+|%d+|([%w_]+)|%d+$")  -- 与共同验证同一套协议解析
        local pid = Integer(ps, 1, 159999)  -- 操作者稳定编号
        local sequence = Integer(ss, 1, 16000000)  -- 请求序号
        local entry = nil  -- 本机登记的预测（别人的请求 / 缺依赖时为 nil，天然跳过）
        if Predictions ~= nil and type(Predictions.Take) == "function"
            and pid ~= nil and sequence ~= nil then
            entry = Predictions.Take(sequence, pid)
        end
        if entry ~= nil then
            if outcome == true then
                Predictions.Commit(entry)
            else
                Predictions.Rollback(entry)
            end
        end
    end
    return outcome
end
function Mining.CanBreakAt(col, row)  -- 本地进度入口也屏蔽死亡操作
    local state = InputState()  -- 当前本机生命状态
    if type(state) ~= "table" or state.alive ~= true or state.open == true then return false, "dead_or_busy" end
    return oldCanBreak(col, row)
end
function Mining.CanInteract(col, row)  -- 死亡后不可打开或操作世界容器
    local state = InputState()  -- 当前本机生命状态
    if type(state) ~= "table" or state.alive ~= true then return false end
    return oldCanInteract(col, row)
end
function Mining.PlaceAtMouse(name)  -- 放置检查通过后只发送共同操作请求
    local col, row = Grid.Grid.MouseCell()  -- 当前鼠标目标
    local state = InputState()  -- 当前本机手持状态
    if type(state) ~= "table" or state.alive ~= true or state.food == true or state.open == true then return false end
    local allowed, reason = oldPlace(col, row, name)  -- 本地预检结果 不修改共同数据
    Mining.lastPlaceReason = reason
    if not allowed then return false end
-- 放置闸门：本机真实持有数必须大于该槽位的"在途扣减数"（已发出还没确认的放置）。
-- 扣物只在共同事件里发生（显示不提前扣），延迟窗口内若不拦，
-- 玩家能用最后几个方块连发超额请求，确认时整批被拒再回滚，观感是方块闪现又消失。
    local slot = tonumber(state.slot)  -- 当前手持槽位
    local holdCount = (Predictions ~= nil and type(Predictions.HoldCount) == "function")
        and Predictions.HoldCount(slot) or 0  -- 该槽位在途扣减数（缺依赖按 0 放行）
    if slot ~= nil and (tonumber(state.count) or 0) <= holdCount then
        Mining.lastPlaceReason = "no_item"
        return false
    end
    local sent, sequence = Actions.Request("P", col, row, name)  -- 本次是否成功进入发送队列
    if sent then
        Mining.lastPlaceAt = Grid.Utils.SafeCall("GetRealTime"); Mining.lastPlaceItem = name
-- 客户端预测：请求已入队，本机立刻把方块显示出来（叠加表 + 渲染 + 碰撞）。
-- 共同事件回来时由 MCF_BlockAction 调和：确认清叠加 / 拒绝回滚拆控件。
        if Predictions ~= nil and type(Predictions.Create) == "function" then
            Predictions.Create(col, row, name, state, sequence)
        end
    end
    return sent
end
function Grid.Input.OnKey(key, down)  -- 本地世界输入与背包 食物及死亡状态互斥
    local left = key == Grid.config.SpritePlaceKey  -- 当前是否为挖掘键
    local right = key == Grid.config.SpriteRemoveKey  -- 当前是否为使用键
    if left or right then
        local state = InputState()  -- 输入生成所用本机上下文
        if right and not down then rightDown = false end
        if type(state) ~= "table" or state.alive ~= true or state.open == true then
            Mining.SetHolding(false)
            rightDown = false
            return false
        end
        if right and state.food == true then
            Mining.SetHolding(false); rightDown = false
            return false
        end
        if right and down then
            if rightDown then return true end
            rightDown = true
            rightNext = (tonumber(Grid.Utils.frame) or 0) + 8
        end
    end
    return oldInput(key, down)
end
local oldCoreUpdate = Update  -- 原有框架物理更新
function Update(frame)  -- 在物理帧按固定间隔产生连续放置请求 松开或死亡后立即停止
    oldCoreUpdate(frame)
    if type(Predictions) == "table" and type(Predictions.Sweep) == "function" then
        Predictions.Sweep(frame)  -- 未确认预测的超时清理（事件丢失时兜底回滚）
    end
    local state = InputState()  -- 本地输入门禁 不作为共同操作的最终验证
    if type(state) ~= "table" or state.alive ~= true or state.open == true then
        Mining.SetHolding(false)
        rightDown = false
        return
    end
    if rightDown and state.food ~= true and frame >= rightNext then
        rightNext = frame + math.max(1, tonumber(Blocks.config.PlaceRepeatFrames) or 8)
        -- [Codex 2026-11-20] Repeat interaction before placement, after the target is authoritative.
        local col, row = Grid.Grid.MouseCell()
        if col ~= nil and row ~= nil and type(Blocks.TypeAt) == "function"
            and type(Blocks.SetPredictBlind) == "function" and type(Mining.UseAtMouse) == "function" then
            local visible = Blocks.TypeAt(col, row)
            local previous = Blocks.SetPredictBlind(true)
            local ok, actual = pcall(Blocks.TypeAt, col, row)
            Blocks.SetPredictBlind(previous)
            if ok and actual ~= nil and actual ~= 0 and visible == actual and Mining.UseAtMouse() then
                rightDown = false
                return
            end
        end
        if type(state.item) == "string" and state.item ~= "" then Mining.PlaceAtMouse(state.item) end
    end
end
function mcf_api_GetUpSign()  -- 世界纵轴由共同地形决定 禁止使用本地摄像机推导掉落物重力
    local direction = Terrain.Sample.skyStep  -- 已确定的共同天空方向
    return direction == 1 and 1 or -1
end
-- 箱子与炉子的共同账本只读取主世界，不依赖本机视图。
function mcf_api_ContainerBlockAt(col, row)
    if not Grid.Api.worldTrusted or Grid.BlockSync.pendingReplay then return nil end
    if Grid.Api.terrainFromData and not Grid.Api.resyncDone and Grid.Api.SyncMultiplayer() and not Grid.Api.IsSyncHost() then return nil end
    return Grid.BlockSync.NameAt(0, col, row)
end
-- 功能站炉子只允许替换原有外观。
function mcf_api_SetBlockShared(col, row, name)
    local current = Grid.BlockSync.NameAt(0, col, row)
    if (current ~= "furnace" and current ~= "furnace_lit")
        or (name ~= "furnace" and name ~= "furnace_lit") then return false end
    return Blocks.WithViewDim(0, function()
        local result = Grid.BlockSync.Apply(col, row, name, false, true)
        if result == true then Remember(col, row, name) end
        return result == true
    end)
end
local oldQueue = Grid.ItemsBridge.Queue  -- 原有外部请求队列
function Grid.ItemsBridge.Queue(event)  -- 共同挖掘直接生成同一掉落 避免本地先生成再广播
    if Actions.shared == true then
        return ActorCall("mcf_items_spawn_shared", { event.item, event.count, event.x, event.y, event.key, event.vx or 0,
             event.vy or 0, event.pickupDelay or "", event.drag or "", event.dim or Blocks.viewDim, event.dur }, false)
    end
    return oldQueue(event)
end
local oldSetCells = mcf_blocks_set  -- 原有群系批量放置实现
local oldRemoveCells = mcf_blocks_remove  -- 原有群系批量移除实现
function mcf_blocks_set(cells)  -- 供各端共同群系物理帧调用的确定性放置接口
    local previous = Actions.shared  -- 调用前的共同写入上下文
    Actions.shared = true
    local result = oldSetCells(cells)  -- 固定数组顺序应用并记录改动
    Actions.shared = previous
    return result
end
function mcf_blocks_remove(cells)  -- 供各端共同群系物理帧调用的确定性移除接口
    local previous = Actions.shared  -- 调用前的共同写入上下文
    Actions.shared = true
    local result = oldRemoveCells(cells)  -- 固定数组顺序移除并共同产生掉落
    Actions.shared = previous
    return result
end
function mcf_blocks_grow(cells)  -- 树苗长成：广播版批量放置（各端以先长成的一端为准）
    local previous = Actions.shared  -- 调用前的共同写入上下文
    Actions.shared = false  -- 关键：false 才会走广播分支
    local result = oldSetCells(cells)  -- 固定数组顺序应用并广播改动
    Actions.shared = previous
-- 调试日志：确认长成的树真的走了广播（而不是退化成"只写本端 data"）。
-- cells = 这棵树一共盖了几格，placed = 真正放成功的格数。
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local placed = 0
        if type(result) == "table" then placed = tonumber(result[1] or result.placed) or 0 end
        MCFLog.Write("[MCF.BlockSync] ", "grow batch cells=" .. tostring(#cells)
            .. " placed=" .. tostring(placed) .. " dim=" .. tostring(Blocks.viewDim)
            .. " broadcast=true", true)
    end
    return result
end
function mcf_blocks_remove_broadcast(cells)  -- 树叶凋落：广播版批量移除（各端以先判定凋落的一端为准）
    local previous = Actions.shared  -- 调用前的共同写入上下文
    Actions.shared = false  -- 关键：false 才会走广播分支
    local result = oldRemoveCells(cells)  -- 固定数组顺序移除并广播改动
    Actions.shared = previous
-- 调试日志：确认凋落删除真的走了广播（与 grow batch 同一套对账口径）。
-- cells = 这一批要删的格数，removed = 真正删掉的格数（删空格不算）。
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local removed = 0
        if type(result) == "table" then removed = tonumber(result[1] or result.removed) or 0 end
        MCFLog.Write("[MCF.BlockSync] ", "remove batch cells=" .. tostring(#cells)
            .. " removed=" .. tostring(removed) .. " dim=" .. tostring(Blocks.viewDim)
            .. " broadcast=true", true)
    end
    return result
end
