-- scripts/blocks/chain_mine.lua —— 连锁破坏：确定性 BFS 收集 + 共同结算（需求 2026-11-22 / 2026-11-23）
-- 链路：详情投票"连锁破坏"开启（data.mcfChainMine）→ 按住 F 显示白框预览
-- （本文件 CM.Draw，渲染帧调用）→ 按住 F 把指向的方块**真正挖碎**（03_mining 的
-- 完成帧在普通"B"破坏请求后紧跟一条"C"请求）→ scripts/actions_sync.lua 的
-- ApplyBlockAction 走 kind "C" 分支调本文件的 Execute，只连锁"剩余"方块。
-- ★ 触发条件（需求 2026-11-23）：指向的方块必须先被普通挖掘破坏（共同侧确认
-- 同一玩家刚用 B 破坏过这一格、序号紧邻，且起始格已空才连锁）；工具类型必须匹配：
-- 矿石要镐子，原木空手或斧头。
-- ★ 确定性：Collect 的 BFS 只读共同方块表（Blocks.At / Blocks.Get），邻居按
-- NEIGHBOURS 的固定顺序展开、FIFO 队列 + visited 集合去重 —— 所有实例都在同一个
-- 共同事件（盲视 + 载荷维度上下文）里同帧同算，结果必然一致；不消耗共享随机序列
-- （掉落数量仍走 Blocks.RollDropCount 的确定性种子，与普通破坏同一条路）。
-- ★ 每格消耗：耐久走 mcf_players_shared_damage_item（与普通破坏同口径，剑/重锤 2）；
-- 饥饿耗竭整链汇总一次走 MCF_HungerSprint（复用现有耗竭事件，先扣饱和度再扣饥饿）。
-- ★ 数值全部来自 config/blocks.lua 的 Blocks.config.ChainMine（可配置可扩展）。
Grid = Grid or {}
Blocks = Blocks or {}
Blocks.Chain = Blocks.Chain or {}
local CM = Blocks.Chain  -- 连锁破坏模块
-- 四周八格的固定展开顺序：数组下标即 BFS 出队后的邻居检查顺序，全端一致
local NEIGHBOURS = { { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }
-- 格子键（visited 集合用）：整数的字符串拼接天然唯一且确定
local function CellKey(col, row)
    return tostring(col) .. ":" .. tostring(row)
end
-- 数值表读取：config/blocks.lua 的 Blocks.config.ChainMine 缺表/缺字段时按默认兜底
local function ChainConfig()
    local cfg = {}
    if type(Blocks) == "table" and type(Blocks.config) == "table"
        and type(Blocks.config.ChainMine) == "table" then
        cfg = Blocks.config.ChainMine
    end
    return {
        MaxBlocks = math.max(1, math.floor(tonumber(cfg.MaxBlocks) or 64)),  -- 单次连锁总上限（含起点）
        CategoryCaps = type(cfg.CategoryCaps) == "table" and cfg.CategoryCaps or { ore = 64, log = 64 },  -- 类别 -> 上限
        ExhaustionPerBlock = math.max(0, tonumber(cfg.ExhaustionPerBlock) or 5),  -- 每格耗竭（百分之一）
        DurabilityPerBlock = math.max(1, math.floor(tonumber(cfg.DurabilityPerBlock) or 1)),  -- 每格耐久
        SwordDurabilityPerBlock = math.max(1, math.floor(tonumber(cfg.SwordDurabilityPerBlock) or 2)),  -- 剑/重锤每格
    }
end
-- 双方言日志出口（本文件比 utils.lua 晚装载，type 兜底）
local function LogBoth(en)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en)
    end
end
-- 与 scripts/actions_sync.lua 的 Remember 同款：破坏落账进 data.mcfBlockEdits（重连还原用）
local function RememberEdit(col, row)
    Grid.BlockSync.Remember(Blocks.viewDim or 0, col, row, "")
end
-- 与 scripts/actions_sync.lua 的 ActorCall 同款：调人物模块根全局，缺依赖时返回兜底
local function ActorCall(callName, arguments, fallback)
    if type(MCF_CallScript) ~= "function" then return fallback end
    return MCF_CallScript(MCF_Target("_mcf_players"), -1, callName, arguments or {}, fallback)
end
-- 方块定义是否可连锁：类别在 CategoryCaps 里才可连锁，返回最终上限（含起点那格）。
-- 上限 = min(类别上限, 单次总上限)；不可连锁返回 nil。
function CM.CapFor(def)
    if type(def) ~= "table" or def.category == nil then return nil end
    local cfg = ChainConfig()
    local cap = cfg.CategoryCaps[def.category]
    if type(cap) ~= "number" or cap < 1 then return nil end
    return math.min(math.floor(cap), cfg.MaxBlocks)
end
-- 工具规则（需求 2026-11-23）：按方块类别 + 手持工具判断能不能连锁。
--   ore（矿石）：必须手持镐子（tool == "pickaxe"）；
--   log（原木）：空手，或手持斧头（tool == "axe"）。
-- itemName = 手持物品名（"" / nil = 空手）；tool = 物品定义的工具类型。
-- 返回 true = 允许连锁。本函数是本机预览与共同结算的同一份口径。
function CM.ToolAllowed(def, itemName, tool)
    if type(def) ~= "table" then return false end
    if def.category == "ore" then
        return tool == "pickaxe"
    end
    if def.category == "log" then
        local emptyHand = type(itemName) ~= "string" or itemName == ""
        return emptyHand or tool == "axe"
    end
    return false
end
-- 本机请求前置检查（03_mining 在挖碎目标后调用）：投票开 + 类别可连锁 + 工具规则。
-- 真正的落地仍由共同侧 Execute 重新终审（起始格已空 / 工具 / 类别上限）。
function CM.RequestReady(def, itemName, tool)
    if type(def) ~= "table" then return false end
    if type(Grid) ~= "table" or type(Grid.ChainVote) ~= "table"
        or type(Grid.ChainVote.Mode) ~= "function" or Grid.ChainVote.Mode() ~= true then
        return false
    end
    if CM.CapFor(def) == nil then return false end
    return CM.ToolAllowed(def, itemName, tool)
end
-- 从 (startCol, startRow) 起的同名方块收集（确定性 BFS，含起点，最多 cap 格）。
-- 返回 { { col=, row= }, ... }；起点不是该方块 / 网格模块缺失返回 nil。
function CM.Collect(startCol, startRow, name, cap)
    local g = nil
    if type(GridGrid) == "table" then
        g = GridGrid
    elseif type(Grid) == "table" and type(Grid.Grid) == "table" then
        g = Grid.Grid
    end
    if g == nil or type(g.InRange) ~= "function" then return nil end
    cap = math.max(1, math.floor(tonumber(cap) or 1))
    local start = Blocks.Get(Blocks.At(startCol, startRow))
    if start == nil or start.name ~= name then return nil end
    local collected = { { col = startCol, row = startRow } }  -- 结果表（含起点）
    local visited = {}  -- "col:row" -> true，防重复入队
    visited[CellKey(startCol, startRow)] = true
    local queue = { { col = startCol, row = startRow } }  -- FIFO 队列
    local head = 1  -- 当前出队下标
    while head <= #queue do
        local cell = queue[head]
        head = head + 1
        for n = 1, #NEIGHBOURS do
            if #collected >= cap then return collected end  -- 达到上限即停（顺序固定，结果确定）
            local col = cell.col + NEIGHBOURS[n][1]
            local row = cell.row + NEIGHBOURS[n][2]
            local key = CellKey(col, row)
            if visited[key] ~= true and g.InRange(col, row) then
                local def = Blocks.Get(Blocks.At(col, row))
                if def ~= nil and def.name == name then
                    visited[key] = true
                    collected[#collected + 1] = { col = col, row = row }
                    queue[#queue + 1] = { col = col, row = row }
                end
            end
        end
    end
    return collected
end
-- 从"已经被破坏的起始格"继续收集：起始格视为已访问，只从它的八邻域展开。
-- 用于"先挖碎目标再连锁"的 follow-up 请求（需求 2026-11-23）：
-- 起始格此刻必须是空的（Execute 里已终审），剩余方块最多 cap 格。
function CM.CollectAround(startCol, startRow, name, cap)
    local g = nil
    if type(GridGrid) == "table" then
        g = GridGrid
    elseif type(Grid) == "table" and type(Grid.Grid) == "table" then
        g = Grid.Grid
    end
    if g == nil or type(g.InRange) ~= "function" then return nil end
    cap = math.max(0, math.floor(tonumber(cap) or 0))
    if cap < 1 then return {} end
    local collected = {}
    local visited = { [CellKey(startCol, startRow)] = true }  -- 起始格已经没了，不再入队
    local queue = {}
-- 第一圈：起始格的八邻域（顺序固定，结果确定）
    for n = 1, #NEIGHBOURS do
        if #collected >= cap then return collected end
        local col = startCol + NEIGHBOURS[n][1]
        local row = startRow + NEIGHBOURS[n][2]
        local key = CellKey(col, row)
        if visited[key] ~= true and g.InRange(col, row) then
            local def = Blocks.Get(Blocks.At(col, row))
            if def ~= nil and def.name == name then
                visited[key] = true
                collected[#collected + 1] = { col = col, row = row }
                queue[#queue + 1] = { col = col, row = row }
            end
        end
    end
    local head = 1
    while head <= #queue do
        local cell = queue[head]
        head = head + 1
        for n = 1, #NEIGHBOURS do
            if #collected >= cap then return collected end
            local col = cell.col + NEIGHBOURS[n][1]
            local row = cell.row + NEIGHBOURS[n][2]
            local key = CellKey(col, row)
            if visited[key] ~= true and g.InRange(col, row) then
                local def = Blocks.Get(Blocks.At(col, row))
                if def ~= nil and def.name == name then
                    visited[key] = true
                    collected[#collected + 1] = { col = col, row = row }
                    queue[#queue + 1] = { col = col, row = row }
                end
            end
        end
    end
    return collected
end
-- 共同结算：逐格破坏 + 全套落账。在 ApplyBlockAction 的 kind "C" 分支里调用
-- （已经过盲视 + 载荷维度 + SharedReach 起始格距离/视线校验）。
-- ★ 需求 2026-11-23：C 是"挖碎之后"的 follow-up —— 起始格必须已经被普通破坏
-- （B 请求先落地）清空，否则拒绝；连锁的只是从邻域可达的同名剩余方块。
-- record = 共同人物记录；pid/slot/generation/sequence = 协议参数；col/row/name = 起始格。
function CM.Execute(record, pid, slot, col, row, name, generation, sequence)
    if type(record) ~= "table" then return false end
-- 开关共同侧终审：请求与结算之间投票被改也以结算时的共同值为准（全端同一份 data）
    if type(Grid) ~= "table" or type(Grid.ChainVote) ~= "table"
        or type(Grid.ChainVote.Mode) ~= "function" or Grid.ChainVote.Mode() ~= true then
        return false
    end
-- 起始格不能还是同一个方块：原地块还在 = "指向的方块还没被破坏"，不能连锁。
-- 允许起始格是空的或已被别的方块占据（例如水下被水流回填），共同侧已用
-- "刚用 B 破坏过这一格"的紧邻记录保证这次连锁确实发生在真实破坏之后。
    local startNow = Blocks.Get(Blocks.At(col, row))
    if startNow ~= nil and startNow.name == name then return false end
    local targetDef = Blocks.Find(name)  -- 起始方块名 -> 注册定义（判类别 / 上限 / 工具规则）
    if targetDef == nil or targetDef.name ~= name then return false end
    local cap = CM.CapFor(targetDef)
    if cap == nil or cap <= 1 then return false end
    local cfg = ChainConfig()
    local entry = record.slots and record.slots[slot] or nil  -- 共同手持堆叠（空手 = nil；原木允许空手）
    local definition = nil
    if entry ~= nil then definition = ActorCall("mcf_items_define", { entry.item }, nil) end  -- 手持物品定义
    local tool = definition and definition.tool or nil  -- 与普通破坏同口径：只影响速度与掉落过滤
-- 连锁也复用玩家手持词条：时运 / 精准采集按同一份共同记录结算。
    local heldEnch = nil
    if type(entry) == "table" and entry.ench ~= nil then
        heldEnch = entry.ench
        if type(heldEnch) == "string" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Unpack) == "function" then
            heldEnch = MCF_ENCH.Unpack(heldEnch)
        end
    end
-- 工具规则终审：矿石必须镐子；原木空手或斧头（其它工具 / 物品一律不连锁）
    if not CM.ToolAllowed(targetDef, entry ~= nil and entry.item or "", tool) then return false end
-- 起始格已经破坏，剩余连锁上限 = 总上限 - 1（起点那格已由普通挖掘结算）
    local collected = CM.CollectAround(col, row, name, cap - 1)
    if collected == nil then return false end
-- 孤立方块（没有同名邻居）：这次连锁无事可做，按成功返回（不刷拒绝日志）
    if #collected < 1 then return true end
    local durabilityCost = cfg.DurabilityPerBlock  -- 每格耐久消耗
    if definition ~= nil and (definition.weapon == "sword" or definition.weapon == "mace") then
        durabilityCost = cfg.SwordDurabilityPerBlock
    end
    local exhaustionTotal = 0  -- 整链耗竭合计（百分之一单位），最后一次性结算
    local broken = 0  -- 实际破坏格数（被钩子否决 / 已消失的格不计）
    for i = 1, #collected do
        local cell = collected[i]
        local def = Blocks.Get(Blocks.At(cell.col, cell.row))
        if def ~= nil and def.name == name then
-- 掉落 key 种子：普通破坏是 pid:sequence，连锁追加格序号 —— 逐格互不重、重放一致
            local dropSeed = tostring(pid) .. ":" .. tostring(sequence) .. ":chain:" .. tostring(i)
            local sharedSaved = Grid.Actions and Grid.Actions.shared or nil  -- 恢复用：破坏上下文旧值
            local seedSaved = Grid.Actions and Grid.Actions.dropSeed or nil
            if Grid.Actions ~= nil then
                Grid.Actions.shared = true
                Grid.Actions.dropSeed = dropSeed
            end
            local removed = Blocks.Remove(cell.col, cell.row, false, "player", tool, heldEnch)  -- 掉落/植物连根/钩子全复用
            if Grid.Actions ~= nil then
                Grid.Actions.shared = sharedSaved
                Grid.Actions.dropSeed = seedSaved
            end
            if removed then
                RememberEdit(cell.col, cell.row)
-- 逐格经验球：与普通破坏同一口径，key 里的 dropSeed 已带格序号，逐格互不重复
                if type(Grid.ExperienceOrbs) == "table"
                    and type(Grid.ExperienceOrbs.SpawnOreXP) == "function" then
                    Grid.ExperienceOrbs.SpawnOreXP(name, cell.col, cell.row, Blocks.viewDim, dropSeed)
                end
                broken = broken + 1
                exhaustionTotal = exhaustionTotal + cfg.ExhaustionPerBlock
-- 每格按普通破坏同口径扣工具耐久；工具中途挖断后续格自动空手继续（空槽调用无副作用）
                if entry ~= nil then
                    ActorCall("mcf_players_shared_damage_item", { pid, slot, entry.item, generation, durabilityCost }, false)
                end
-- 破坏音效：与普通破坏同一套类型播放表
                if Grid.Sound ~= nil and type(Grid.Sound.Block) == "function" then
                    MCF_Invoke(Grid.Sound.Block, "break", def.id or Blocks.IdOf(name), cell.col, cell.row)
                else
                    Blocks.Sound.PlayAt(def.id or Blocks.IdOf(name), "break", cell.col, cell.row)
                end
-- 箱子掉落内容物 / 功能方块破坏通知：与普通破坏分支完全同款
                if name == "chest" and type(Grid.ChestBreak) == "table"
                    and type(Grid.ChestBreak.Drop) == "function" then
                    MCF_Invoke(Grid.ChestBreak.Drop, cell.col, cell.row, dropSeed, false)
                elseif type(MCF_CallScript) == "function" then
                    MCF_CallScript(MCF_Target("_mcf_functions"), -1, "mcf_functions_on_block_broken", { name, cell.col, cell.row, dropSeed }, nil)
                end
            end
        end
    end
-- 饥饿：整链汇总一次结算（耗竭先扣饱和度再扣饥饿；上限夹到 999 防 OnHungerSprint 校验拒绝）
    if exhaustionTotal > 0 then
        local total = exhaustionTotal
        if total > 999 then total = 999 end
        ActorCall("MCF_HungerSprint", { tostring(pid) .. "|" .. tostring(total) }, false)
    end
    if Grid.Selection and Grid.Selection.Invalidate then Grid.Selection.Invalidate() end
    LogBoth("chain mine follow-up: " .. tostring(broken) .. "/" .. tostring(#collected) .. " " .. tostring(name))
    return true
end
-- ===== 白框预览（需求 2026-11-23）=====
-- 按住 F 时，把"将被连锁破坏的方块"逐格画白色边框。只读共同方块表与本机输入，
-- 不写任何共享状态；按住 F 把指向的方块挖碎后，03_mining 会紧跟一条 kind "C"
-- 请求，由共同侧 CM.Execute 只破坏剩余的同名方块。预览同样套用工具规则
-- （矿石要镐子，原木空手或斧头）—— 工具不对时白框不亮，挖碎也不会连锁。
-- 控件名固定编号复用：块数变少只删多余的那几个，避免每帧重建。
local BORDER_SPRITE = "MCF_SELECTION_BORDER"  -- 与方块选框同一张白色边框贴图
local BORDER_PREFIX = "MCF_CHAIN_BORDER_"
CM.borderShown = 0  -- 当前已存在的白框控件数（连续编号 1..borderShown）
local function BorderName(index)
    return BORDER_PREFIX .. tostring(index)
end
local function DeleteBorder(index)
    local name = BorderName(index)
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, "", name)
    end
end
-- 控件在世界帧里建 / 挪（和选框同一套）；工具缺失时退化为直接调用
local function WithWorldFrame(fn)
    local utils = type(Grid) == "table" and Grid.Utils or nil
    if type(utils) == "table" and type(utils.WithControlFrame) == "function" then
        return MCF_Invoke(utils.WithControlFrame, 1, fn)
    end
    return MCF_Invoke(fn)
end
-- 预览参数（config/blocks.lua 的 ChainMine 表；缺表 / 缺字段按默认兜底）
local function PreviewLook()
    local cfg = {}
    if type(Blocks) == "table" and type(Blocks.config) == "table"
        and type(Blocks.config.ChainMine) == "table" then
        cfg = Blocks.config.ChainMine
    end
    local z = tonumber(cfg.PreviewZ)
    if z == nil then z = -194 end  -- 盖在选框（-195）上面
    local spec = type(cfg.PreviewColour) == "table" and cfg.PreviewColour
        or { r = 255, g = 255, b = 255, a = 255 }
    local colour = nil
    if type(Grid.Lines) == "table" and type(Grid.Lines.MakeColour) == "function" then
        colour = Grid.Lines.MakeColour(spec, spec.a)
    end
    return z, colour
end
-- 清掉本端所有预览白框（松开 F / 目标失效 / 预览条件不满足时调）
function CM.HidePreview()
    if CM.borderShown <= 0 then return end
    local shown = CM.borderShown
    CM.borderShown = 0
    WithWorldFrame(function()
        for i = 1, shown do DeleteBorder(i) end
    end)
end
-- 渲染帧：按住 F 且指向的方块可连锁时画白框；其余情况全部清掉。
-- 判定口径与 follow-up 触发（03_mining -> Blocks.Chain.RequestReady）一致：
-- 投票开 + 有方块 + 类别可连锁 + 工具规则 + 起始格能挖到（距离 / 视线）；
-- 收集表就是挖碎起点后真正会被连锁的那一批（含起点）。
function CM.Draw()
    if type(Grid.Input) ~= "table" or Grid.Input.chainHeld ~= true then
        CM.HidePreview()
        return
    end
    if type(Grid.ChainVote) ~= "table" or type(Grid.ChainVote.Mode) ~= "function"
        or Grid.ChainVote.Mode() ~= true then
        CM.HidePreview()
        return
    end
    local g = nil
    if type(GridGrid) == "table" then
        g = GridGrid
    elseif type(Grid) == "table" and type(Grid.Grid) == "table" then
        g = Grid.Grid
    end
    if g == nil or type(g.MouseCell) ~= "function" or type(g.WorldCellCorner) ~= "function"
        or (type(g.IsReady) == "function" and g.IsReady() ~= true) then
        CM.HidePreview()
        return
    end
    if type(Blocks.Mining) ~= "table" or type(Blocks.Mining.CanBreakAt) ~= "function" then
        CM.HidePreview()
        return
    end
    local col, row = g.MouseCell()
    if col == nil or row == nil then
        CM.HidePreview()
        return
    end
    local target = Blocks.Get(Blocks.At(col, row))
    if target == nil then
        CM.HidePreview()
        return
    end
    local cap = CM.CapFor(target)
    if cap == nil or Blocks.Mining.CanBreakAt(col, row) ~= true then
        CM.HidePreview()
        return
    end
-- 工具规则：矿石要镐子、原木空手或斧头；工具不对就不亮白框（挖碎也不会连锁）
    if not CM.ToolAllowed(target, Blocks.Mining.heldBlock, Blocks.Mining.heldTool) then
        CM.HidePreview()
        return
    end
    local collected = CM.Collect(col, row, target.name, cap)
    if collected == nil or #collected < 1 then
        CM.HidePreview()
        return
    end
    local size = tonumber(g.cellSize)
    if size == nil or size <= 0 then
        CM.HidePreview()
        return
    end
    local z, colour = PreviewLook()
    local shown = 0
    WithWorldFrame(function()
        if type(AddSpriteControl) ~= "function" then return end
        for i = 1, #collected do
            local cell = collected[i]
            local left, bottom = g.WorldCellCorner(cell.col, cell.row)
            if left == nil then break end
            local name = BorderName(i)
            local exists = false
            if type(ControlExists) == "function" then
                local ok, has = MCF_Invoke(ControlExists, "", name)
                if ok then exists = (has == true) end
            else
                exists = (i <= CM.borderShown)  -- 没有查询接口：按上一帧的连续编号推断
            end
            if not exists then
                local okAdd, res = MCF_Invoke(AddSpriteControl, "", name, BORDER_SPRITE,
                    (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0,
                    { x = size, y = size, z = 0 }, { x = left, y = bottom, z = z }, true)
                exists = (okAdd and res ~= false)
            end
            if not exists then break end  -- 建失败就停：多余编号统一在下面删掉
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", name, { x = left, y = bottom, z = z })
            elseif type(SetControlRelativePos) == "function" then
                MCF_Invoke(SetControlRelativePos, "", name, { x = left, y = bottom, z = z })
            end
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", name, { x = size, y = size, z = 0 })
            end
            if colour ~= nil and type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", name, colour)
            end
            shown = i
        end
-- 本帧只需要 shown 个：上一帧多出来的删掉（连锁块数变化不残留）
        for i = shown + 1, CM.borderShown do DeleteBorder(i) end
    end)
    CM.borderShown = shown
end
