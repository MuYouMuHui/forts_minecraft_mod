-- blocks/fluid.lua —— 液体模拟 v3：8 邻域判定 + 下优先 + 断源倒序消退
-- 规则（对应"和我的世界一样"的那套行为）：
-- · 节拍：水每 10 物理帧 tick 一次，岩浆每 15 物理帧（25fps → 0.4s / 0.6s，
-- 比原版 MC 的水 5 / 岩浆 10 整体放慢），节拍来自 config 的 WaterTickFrames / LavaTickFrames；
-- 特定维度可用 config 的 FluidDimOverride 覆盖节拍 / 射程（下界岩浆用原版下界数值）。
-- · 按维度模拟：每个维度各一份液体状态（DimStates），与该维度的方块表在
-- WithViewDim 里对齐成同一个 dim；有液体的维度各自步进，没液体的整段跳过。
-- · 权威状态只有"源头"格（water / lava 本体：桶倒的 + 地形生成的）。
-- 每个 tick 从全部源头做一次 0/1 BFS 重算"可达集"= 应该存在液体的格子，
-- 再和现状做差量应用（补 / 删）。流动格不是独立状态，所以重算是自愈的：
-- · 8 邻域：每个格都按周围 8 个邻居找"空间"（上、下、左、右、上左、上右、
-- 下左、下右）。真正能流进去的只有 5 个方向——下、下左、下右、左、右：
-- 上三格没有"向上的边"，液体永远爬不上去（否则水面会自己往上长）。
-- · 下优先：正下方是空，就只垂直向下淌，此时绝不横铺；撞到方块（下方被挡）
-- 才向左右 / 下斜铺开，铺到射程上限为止（水 5 格、岩浆 3 格）。
-- · 射程从源头那一列算起：横铺、下斜每走一格消耗 1 格；垂直下落不消耗、
-- 且**重置**为满射程（对齐原版 MC：瀑布落地后按整条射程铺开，
-- 一整片连通液体的水平跨度 = 2*spread+1，水 11 格 / 岩浆 7 格）。
-- · 生长节拍：每 tick 只让"离源头层数 ≤ grow"的格出现在世界上，grow 每 tick
-- +1 —— 也就是每 10 / 15 物理帧只前进一格：这一 tick 检查源头下方那格，下
-- 一 tick 再检查下面那格，一格格往下渗、一格格往外铺，不是一 tick 灌满整列。
-- · 消退：源头没了（桶舀走 / 挖掉 / 被替换），不可达的格不再"瞬间全撤"，
-- 而是每 tick 按"离源头的层数"撤 FluidDrainPerTick 个：默认从源头那一片
-- 开始往外退干净（FluidDrainMode = "reverse" 则远端先没，收回到源头附近）。
-- · 主机权威：只有 GetLocalClientIndex()==0 跑模拟，编辑走
-- Grid.BlockSync.RecordEdit 广播（全端应用 + 落中途加入日志）。
-- · 伪装岩石（地下遮罩，见 _MCF_world render.lua 的 RockFamily）对液体是实心；
-- 非固体植物可以被冲掉（水掉落植物本体，岩浆烧掉）。
Grid.Fluid = Grid.Fluid or {}
local Fluid = Grid.Fluid
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
-- 左右两个方向（横铺和下斜都用它）
local SIDE_X = { -1, 1 }
-- 液体静态定义：每维度在 NewDimState 里各克隆一份运行时参数。
-- tickKey / spreadKey 指向 config 键（每 tick 现读，改完配置下一帧生效），
-- defaultTick / defaultSpread 是 config 缺失时的兜底值。
-- tickFrames = 多少物理帧 tick 一次；spread = 水平射程（从源头列算起，
-- 垂直下落不消耗也不重置）
local LIQUIDS = {
    { liquid = "water", tickKey = "WaterTickFrames", defaultTick = 10,
      spreadKey = "WaterSpread", defaultSpread = 5 },
    { liquid = "lava", tickKey = "LavaTickFrames", defaultTick = 15,
      spreadKey = "LavaSpread", defaultSpread = 3 },
}
local function Num(key, fallback)
    local v = tonumber(Config[key])
    if not Util.IsFinite(v) or v < 1 then return fallback end
    return math.floor(v)
end
-- 每维度液体参数刷新：默认读全局 config；维度覆盖表 FluidDimOverride
-- （dim -> { 参数键 = 值 }）里的值优先 —— 下界岩浆用原版下界节拍 / 射程，
-- 主世界维持原有手感，其余维度沿用全局值。
local function RefreshLiquid(liq, dim)
    liq.tickFrames = Num(liq.tickKey, liq.defaultTick)
    liq.spread = Num(liq.spreadKey, liq.defaultSpread)
    local overrides = Config.FluidDimOverride
    if type(overrides) == "table" and dim ~= nil then
        local ov = overrides[math.floor(dim)]
        if type(ov) == "table" then
            local t = tonumber(ov[liq.tickKey])
            if Util.IsFinite(t) and t >= 1 then liq.tickFrames = math.floor(t) end
            local s = tonumber(ov[liq.spreadKey])
            if Util.IsFinite(s) and s >= 0 then liq.spread = math.floor(s) end
        end
    end
end
-- 返回 nil 表示不限速。
local function DrainRate()
    local v = tonumber(Config.FluidDrainPerTick)
    if not Util.IsFinite(v) or v < 0 then return 2 end
    v = math.floor(v)
    if v <= 0 then return nil end
    return v
end
-- 是否允许顺坡淌（下左 / 下右两个斜角）。false = 只认上下左右（纯原版四方向）。
local function DiagonalDown()
    return Config.FluidDiagonalDown ~= false
end
local downStepCache = nil
local downStepTryAt = -1e9
-- 行号往哪边算"下"：从方块数据自证——草块永远长在地表，草块朝地的一侧
-- 必然紧挨土/石。方块数据就是画面本身，不会判反。
local function ProbeDownFromData()
    local grassId = nil
    if type(Blocks.DefaultGrassId) == "function" then grassId = Blocks.DefaultGrassId() end
    local dirtId = Blocks.IdOf("dirt")
    local stoneId = Blocks.IdOf("stone")
    local deepId = Blocks.IdOf("deepslate")
    if dirtId == 0 and stoneId == 0 and deepId == 0 then return nil end
    local cols = GridGrid.columns or 0
    local rows = GridGrid.rows or 0
    if cols < 1 or rows < 2 then return nil end
    for col = 0, cols - 1 do
        for row = 0, rows - 1 do
            local id = Blocks.At(col, row)
            if id ~= nil and id ~= 0 then
                local isGrass = false
                if grassId ~= nil and grassId ~= 0 and id == grassId then
                    isGrass = true
                elseif type(Blocks.IsGrassType) == "function"
                    and Blocks.IsGrassType(id) then
                    isGrass = true
                end
                if isGrass then
                    for _, d in ipairs({ 1, -1 }) do
                        local nid = Blocks.At(col, row + d)
                        if nid == dirtId or nid == stoneId or nid == deepId then
                            return d
                        end
                    end
                end
            end
        end
    end
    return nil
end
local function DownStep()
    local forced = tonumber(Config.FluidDownStep) or 0
    if forced == 1 or forced == -1 then return forced end
    local now = tonumber(Util.SafeCall("GetRealTime")) or 0
    if now - downStepTryAt >= 10 then
        downStepTryAt = now
        local probed = ProbeDownFromData()
        if probed ~= nil then
            if probed ~= downStepCache and type(Util.LogBoth) == "function" then
                Util.LogBoth("fluid down step = " .. tostring(probed)
                    .. " (probed from grass blocks)")
            end
            downStepCache = probed
        end
    end
    if downStepCache ~= nil then return downStepCache end
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return -v end
    end
    return 1
end
local function DefAt(col, row)
    local t = Blocks.At(col, row)
    if t == nil or t == 0 then return nil end
    return Blocks.Get(t)
end
local function ParseKey(key)
    local c, r = key:match("^(%-?%d+):(%-?%d+)$")
    if c == nil then return nil, nil end
    return tonumber(c), tonumber(r)
end
-- 伪装岩石判定（逐格近似）：贴着岩石、又没贴到非岩石方块的空气格，液体
-- 当成实心岩石不进入。世界模块 render.lua 的地下遮罩现在是"连通区域"级
-- （整片封闭空腔才遮，挖开即揭示），与本处的逐格规则有意不同：
-- · 封闭空腔液体本来就进不去（四邻岩石挡着），逐格近似够用；
-- · 挖通隧道后区域已开放（不遮），液体顺隧道流进洞里，
-- 洞内格一旦贴到水（非岩石）MaskedAir 即为 false，继续蔓延。
-- 所以两边不需要逐格一致，只需都满足"封闭=不进、开放=能进"。
local function MaskedAir(col, row)
    local rock = 0
    for i = 1, 4 do
        local dx, dy = 0, 0
        if i == 1 then dx = 1
        elseif i == 2 then dx = -1
        elseif i == 3 then dy = 1
        else dy = -1 end
        local def = DefAt(col + dx, row + dy)
        if def ~= nil then
            local name = def.name
            local fam = nil
            if name == "stone" then
                fam = "stone"
            elseif name == "deepslate" or name == "deepslate_top" then
                fam = "deepslate"
            elseif name == "bedrock" then
                fam = "deepslate"
            elseif Ore.isOreId ~= nil and Ore.isOreId[def.id] == true then
                if name:sub(1, 9) == "deepslate" or name == "ancient_debris" then
                    fam = "deepslate"
                else
                    fam = "stone"
                end
            end
            if fam == nil then return false end
            rock = rock + 1
        end
    end
    return rock > 0
end
-- 可被液体冲掉的格子：非固体、非液体、非传送门的方块（树苗/花草等装饰）
local function Washable(def)
    return def ~= nil and def.liquid == nil and def.solid == false
        and def.category ~= "portal" and def.name ~= "ladder"
end
-- 液体可以流经/流入的格子：空气（非伪装岩石）、同液体、可冲掉的植物
local function Open(liq, col, row)
    local def = DefAt(col, row)
    if def == nil then return not MaskedAir(col, row) end
    if def.liquid == liq.liquid then return true end
    return Washable(def)
end
local function RecordEdit(col, row, name)
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.RecordEdit) == "function" then
        return Grid.BlockSync.RecordEdit(col, row, name) == true
    end
    return false
end
-- 液体流进植物格：冲掉植物、液体占位。水会把植物本体掉落成物品，
-- 岩浆直接烧掉不掉落。掉落走 ItemsBridge 队列（host 权威广播）。
local washSeq = 0
local function FlowInto(liq, col, row, flowName)
    local def = DefAt(col, row)
    if def ~= nil and Washable(def) and liq.liquid == "water"
        and type(Blocks.drops) == "table" and type(Blocks.drops[def.name]) == "table"
        and Grid.ItemsBridge ~= nil and type(Grid.ItemsBridge.Queue) == "function" then
        local drop = Blocks.drops[def.name]
        if type(drop) == "table" and type(drop.item) == "string" and drop.item ~= "" then
            local wx, wy = GridGrid.WorldFromCell(col, row)
            if wx ~= nil then
                washSeq = washSeq + 1
                Grid.ItemsBridge.Queue({
                    item = drop.item,
                    count = 1,
                    x = wx,
                    y = wy,
                    key = string.format("wash:%d:%d:%d", col, row, washSeq),
                    authorityOnly = true,
                })
            end
        end
    end
    return RecordEdit(col, row, flowName)
end
-- 每维度一份液体状态（DimStates）：方块表按维度分表（Blocks.Dims），液体
-- 状态也按维度各一份，两者在 WithViewDim 里对齐到同一个 dim —— 状态与
-- 方块表共用同一个 dim 键，维度错位在结构上不可能复发。
local DimStates = {}   -- dim -> 维度状态
-- 新建一份维度状态：集合按 LIQUIDS 全量建好，运行时字段归零。
-- 源头集维护：OnCellChanged 增量（倒 / 舀即时生效）+ 脏了才全图重扫
--（地形生成期的源头同样走写入事件，顺带收进来）。
local function NewDimState()
    local st = {
        sources = {},            -- liquid -> { [key] = {col,row} }（权威源头格）
        appliedByLiquid = {},    -- liquid -> { [key] = true }（已铺开的流动格）
        orderOf = {},            -- liquid -> { [key] = 层数 }（消退按它倒序）
        liq = {},                -- liquid -> 运行时参数（grow / next / 节拍等）
        quenchSent = {},         -- 已发浇灭请求的格：记录帧号，60 帧内不重复发
        quenchQueue = {},        -- 待浇灭的岩浆格（由方块写入事件填）
        sourcesDirty = true,     -- 源头集脏标记（true = 下一 tick 全图重扫）
        sourcesScanRev = -1,     -- 上次全扫时的本维度方块版本
        sourcesScanFrame = -1e9, -- 上次全扫的帧号（保底重扫用）
        structRev = 0,           -- 本维度结构版本（撞它才重算可达集）
        quenchRev = -1,          -- 上次浇灭扫描时的结构版本（事件驱动用）
    }
    for i = 1, #LIQUIDS do
        local def = LIQUIDS[i]
        st.sources[def.liquid] = {}
        st.appliedByLiquid[def.liquid] = {}
        st.orderOf[def.liquid] = {}
        st.liq[def.liquid] = {
            liquid = def.liquid, tickKey = def.tickKey, defaultTick = def.defaultTick,
            spreadKey = def.spreadKey, defaultSpread = def.defaultSpread,
            tickFrames = def.defaultTick, spread = def.defaultSpread,
            grow = 0, next = 0,
        }
    end
    return st
end
-- 取（或建）某个维度的液体状态
local function StateFor(dim)
    local d = math.floor(tonumber(dim) or 0)
    local st = DimStates[d]
    if st == nil then
        st = NewDimState()
        DimStates[d] = st
    end
    return st
end
-- 当前视图维度的方块表版本（按维度脏追踪：别的维度写入不再惊动本维度）
local function ViewRevision()
    return tonumber(Blocks.dimRevision) or tonumber(Blocks.revision) or 0
end
-- 维度是否完全没有液体可跑（无源头、无已铺格、无待浇灭）：Update 整段跳过，
-- 纯主世界对局的每帧开销轮廓与"只有主世界"时一致。
-- 开了保底重扫时永不停摆：外部模组绕开 Place/Remove 注入的液体也要能被发现。
local function DimIdle(st)
    if next(st.quenchQueue) ~= nil then return false end
    if (tonumber(Config.FluidSourceRescanFrames) or 0) >= 1 then return false end
    for i = 1, #LIQUIDS do
        local name = LIQUIDS[i].liquid
        if next(st.sources[name]) ~= nil then return false end
        if next(st.appliedByLiquid[name]) ~= nil then return false end
    end
    return true
end
local NoteQuenchAround                          -- 前向声明：OnCellChanged 要用，实现在 IsWaterAt 之后
local function SourceCount(set)
    local n = 0
    for _ in pairs(set) do n = n + 1 end
    return n
end
local function ScanAllSources()
    local found = { water = {}, lava = {} }
    local cols = GridGrid.columns or 0
    local rows = GridGrid.rows or 0
    for col = 0, cols - 1 do
        for row = 0, rows - 1 do
            local id = Blocks.At(col, row)
            if id ~= nil and id ~= 0 then
                local def = Blocks.Get(id)
                if def ~= nil and (def.name == "water" or def.name == "lava") then
                    found[def.name][tostring(col) .. ":" .. tostring(row)] =
                        { col = col, row = row }
                end
            end
        end
    end
    return found
end
local function SameSourceSet(a, b)
    if SourceCount(a) ~= SourceCount(b) then return false end
    for key in pairs(a) do
        if b[key] == nil then return false end
    end
    return true
end
-- 源头集刷新（当前视图维度的状态）：只在"脏了"的时候扫一次全图。
-- 脏标记来自 Blocks.SetCellWriteHook（放置 / 破坏 / 地形生成 / 同步回放都会打进来）
-- 和 Fluid.Reset；不再按"每帧 / 每秒"轮询 —— 原来那套每秒一次的全图扫描
-- （cols*rows 次 Blocks.At + 名字比较）是液体最贵的一笔开销。
local function RefreshSources(st, f)
-- 网格没好之前绝不扫：此时 columns/rows 还是 0，扫出来是空集，
-- 会把源头集整份清掉（等于凭空把所有液体判成"断了源"）。
    if not GridGrid.IsReady() then return end
    local cols, rows = GridGrid.columns or 0, GridGrid.rows or 0
    if cols < 1 or rows < 1 then return end
    local rev = ViewRevision()
-- 保底重扫（默认关）：只有怀疑漏了事件（外部模组绕开 Place/Remove 直接改表）时才开，
-- 填 0 / 不填 = 永远不做周期性全图扫描。
    local rescanFrames = tonumber(Config.FluidSourceRescanFrames) or 0
    local nowFrame = tonumber(f) or 0
    local periodic = rescanFrames >= 1 and (nowFrame - st.sourcesScanFrame) >= rescanFrames
    if not (st.sourcesDirty or periodic) then
-- 本维度结构被别人动过（版本变了）也不必扫：源头集靠事件增量维护，
-- 这里只 bump 一次结构版本，让下一 tick 重算可达集就够了。
        if rev ~= st.sourcesScanRev then
            st.sourcesScanRev = rev
            st.structRev = st.structRev + 1
        end
        return
    end
    st.sourcesScanFrame = nowFrame
    st.sourcesScanRev = rev
    st.sourcesDirty = false
    local found = ScanAllSources()
    for i = 1, #LIQUIDS do
        local liq = st.liq[LIQUIDS[i].liquid]
        if not SameSourceSet(found[liq.liquid], st.sources[liq.liquid]) then
            st.sources[liq.liquid] = found[liq.liquid]
            liq.grow = 0        -- 源头集变了：从源头重新一圈圈铺
            st.structRev = st.structRev + 1
        end
    end
end
-- 格子改动（BlockSync.Apply 回来）：本维度版本 +1（下一 tick 重算），
-- 源头集增量维护（放 / 舀 / 挖水源都在这里即时生效）。
-- 自己的流动格写入也会回调进来：那不算"世界结构变化"，但重算本来就是自愈的，
-- 多算一遍没坏处，所以这里只做源头维护 + 版本 bump。
function Fluid.OnCellChanged(col, row)
-- ★ 状态按写入方所在维度各一份：这条钩子在方块写入的视图维度里回调
--（Blocks.Place / Remove 都发生在 WithViewDim 内），按 viewDim 取状态即可；
--   下界岩浆的写入从此进下界自己的源头集，主世界的集合不受打扰。
    local dim = (type(Blocks.viewDim) == "number") and Blocks.viewDim or 0
    local st = StateFor(dim)
    st.structRev = st.structRev + 1
-- 逐格维护很便宜（一次 DefAt + 两张集合查表 + 5 格邻域），地形生成那几万次写入
-- 直接在这里顺带维护掉，省掉"生成结束后再全图重扫"的那一次峰值。
-- 注意别用 Blocks.Render.gate 判断"是不是在生成"：交接渲染之后那扇闸门是永久关的。
    NoteQuenchAround(st, col, row)
    local def = DefAt(col, row)
    local key = tostring(col) .. ":" .. tostring(row)
-- 这一格已经落地了（转换成固体 / 被别人改回来）：解除"转换请求"的冷却
    st.quenchSent[key] = nil
    for i = 1, #LIQUIDS do
        local liq = st.liq[LIQUIDS[i].liquid]
        local set = st.sources[liq.liquid]
        local isSource = (def ~= nil and def.name == liq.liquid)
        if isSource then
            if set[key] == nil then
                set[key] = { col = col, row = row }
                liq.grow = 0
                st.sourcesDirty = true
            end
        elseif set[key] ~= nil then
            set[key] = nil          -- 源头没了：开始慢慢消退
            liq.grow = 0
            st.sourcesDirty = true
        end
-- 自己的流动格被别人改掉了（挖掉 / 覆盖成别的方块）：清掉记账，
-- 不然那一格会被永久当成"已经铺过"，留下一个填不上的空洞。
        local own = st.appliedByLiquid[liq.liquid]
        if own[key] ~= nil and (def == nil or def.liquid ~= liq.liquid) then
            own[key] = nil
            st.orderOf[liq.liquid][key] = nil
        end
    end
end
-- 事件驱动：方块被放置 / 破坏时才重算液体（不再每帧轮询全图）。
-- 这条钩子在 map.lua 的 Place / Remove 尾部调用，覆盖玩家、同步回放、地形生成三条路。
if type(Blocks.SetCellWriteHook) == "function" then
    Blocks.SetCellWriteHook(Fluid.OnCellChanged)
end
-- 0/1 BFS：从全部源头出发算可达集。
-- 垂直边（"下"方向）：代价 0（不消耗射程），并把 horiz 重置为满
-- （瀑布落地后按整条射程铺开，对齐原版 MC）。
-- 水平边 / 下斜边：代价 1（消耗 1 格射程），最多 spread 格。
-- 扩展规则（8 邻域，下优先）：
-- · 正下方是空 -> 只向下（不横铺），horiz 重置为满
-- · 下方被挡 -> 向左右横铺（horiz+1）；开了 FluidDiagonalDown 还会往
-- 下左 / 下右淌（顺坡，同样 horiz+1）
-- · 上 / 上左 / 上右 三个邻居不产生边（液体不会自己往上爬）
-- 松弛到不动点：horiz 只会变小、标记只会增加，必然收敛。
-- 返回 should：key -> horiz（源头 0；含所有可达格）、dist：key -> 离源头的
-- 层数（0 = 源头，每流一步 +1）。dist 同时用作生长节拍（grow 门）与消退顺序。
local function ComputeShould(liq, st)
    local spread = liq.spread
    local down = DownStep()
    local diag = DiagonalDown()
    local should = {}
    local dist = {}
    local queue = {}
    local qi = 1
    -- 一次重算内的"能不能进"缓存：8 邻域互相重叠，同一格会被问很多次
    local openCache = {}
    local function openAt(col, row)
        local key = tostring(col) .. ":" .. tostring(row)
        local v = openCache[key]
        if v == nil then
            v = Open(liq, col, row)
            openCache[key] = v
        end
        return v
    end
    local function Push(col, row)
        queue[#queue + 1] = col      -- 扁平队列（成对压栈，省一次分配）
        queue[#queue + 1] = row
    end
    local function Mark(col, row, horiz, depth)
        local key = tostring(col) .. ":" .. tostring(row)
        local cur = should[key]
        if cur == nil or cur > horiz then
            should[key] = horiz
            dist[key] = depth
            Push(col, row)
        end
    end
    local set = st.sources[liq.liquid]
    for key, pos in pairs(set) do
        if should[key] == nil then
            should[key] = 0
            dist[key] = 0
            Push(pos.col, pos.row)
        end
    end
    while qi + 1 <= #queue do
        local col, row = queue[qi], queue[qi + 1]
        qi = qi + 2
        local key = tostring(col) .. ":" .. tostring(row)
        local horiz = should[key]
        if horiz == nil then horiz = 0 end
        local depth = (dist[key] or 0) + 1
        local belowRow = row + down
        local belowOpen = GridGrid.InRange(col, belowRow) and openAt(col, belowRow)
        if belowOpen then
-- 8 邻域里的"正下"是空：垂直向下淌，不左右分叉。
-- 垂直下落重置射程（horiz = 0 满射程）：瀑布落地后按整条射程铺开。
            Mark(col, belowRow, 0, depth)
        elseif horiz < spread then
            local nextHoriz = horiz + 1
            if diag then
-- 8 邻域里的两个下斜：贴着坡淌下去。★ 侧面那格必须本身能通过——
-- 不然右/下都是方块时流体会"穿墙"出现在对角（九宫格漏液，现场踩过）。
-- 侧面开放时 BFS 也会经"侧格→下落"以 horiz=0 满射程到达同一格，
-- 这里保留 shortcut 只是把贴坡少花一拍。
                for i = 1, 2 do
                    local nc = col + SIDE_X[i]
                    if GridGrid.InRange(nc, row) and openAt(nc, row)
                        and GridGrid.InRange(nc, belowRow) and openAt(nc, belowRow) then
                        Mark(nc, belowRow, nextHoriz, depth)
                    end
                end
            end
-- 左右有空间就向左右流淌
            for i = 1, 2 do
                local nc = col + SIDE_X[i]
                if GridGrid.InRange(nc, row) and openAt(nc, row) then
                    Mark(nc, row, nextHoriz, depth)
                end
            end
        end
    end
    return should, dist
end
-- 补：可达集里"离源头层数 ≤ growLimit"的格材料化为流动液体。
-- growLimit 是 BFS 层数门（= liq.grow，每 tick +1）：所以不管往下还是往外，
-- 一个 tick 只前进一格，垂直方向绝不一 tick 灌满整列。
-- 返回 made（这次真正写了几个格）, more（还有该铺没铺的格 = true）。
local function Materialize(liq, st, should, dist, growLimit, budget)
    local applied = st.appliedByLiquid[liq.liquid]
    local order = st.orderOf[liq.liquid]
    local flowName = liq.liquid .. "_flow"
    local made, spent, more = 0, 0, false
    for key in pairs(should) do
        if applied[key] == nil then
            if (dist[key] or 0) > growLimit then
                more = true     -- 还没轮到它，等 grow 长上来
            else
                if spent >= budget then
                    more = true
                    break
                end
                local col, row = ParseKey(key)
                local done = false
                if col ~= nil then
                    local cur = DefAt(col, row)
                    if cur == nil then
                        done = RecordEdit(col, row, flowName)
                    elseif Washable(cur) then
                        done = FlowInto(liq, col, row, flowName)
                    elseif cur.liquid == liq.liquid then
                        done = true     -- 已经是同液体（源头 / 旧等级格 / 流动格）
                    end
                end
                -- 只记"真的成了"的格：写入失败（BlockSync 还没起来）下一 tick 会重试，
                -- 否则那一格被记成已铺过，会留下一个永远补不上的空洞。
                if done then
                    applied[key] = true
                    order[key] = dist[key] or 0     -- 离源头的层数：消退按它倒序
                    made = made + 1
                    spent = spent + 1
                end
            end
        end
    end
    return made, more
end
-- 撤：不可达（should 里没有）的已材料化格子，按离源头的层数每 tick 只撤
-- rate 个（rate = nil 表示一次撤干净）。
-- 默认（FluidDrainMode == "source"）：离源头近的先没，往外一层层退干净；
-- "reverse"：反过来，最远端先没，最后收回到源头附近。
-- 返回 removed（这次撤了几个）, pending（还有没有没撤完的）。
local function DrainStep(liq, st, should, rate)
    local applied = st.appliedByLiquid[liq.liquid]
    local order = st.orderOf[liq.liquid]
    local sourceFirst = (Config.FluidDrainMode == "source")
    local removed = 0
-- 不限速：一趟扫完（边扫边删是 Lua pairs 允许的写法），不做 O(n²) 的挑选
    if rate == nil then
        for key in pairs(applied) do
            if should[key] == nil then
                local col, row = ParseKey(key)
                if col ~= nil then
                    local cur = DefAt(col, row)
                    if cur ~= nil and cur.liquid == liq.liquid
                        and cur.name ~= liq.liquid then
                        RecordEdit(col, row, "")   -- 只撤流动格，源头本体不动
                        removed = removed + 1
                    end
                end
                applied[key] = nil
                order[key] = nil
            end
        end
        return removed, false
    end
    while removed < rate do
        local pick, pickOrder = nil, nil
        for key in pairs(applied) do
            if should[key] == nil then
                local ord = order[key] or 0
                if pick == nil
                    or (sourceFirst and ord < pickOrder)
                    or ((not sourceFirst) and ord > pickOrder) then
                    pick = key
                    pickOrder = ord
                end
            end
        end
        if pick == nil then break end
        local col, row = ParseKey(pick)
        if col ~= nil then
            local cur = DefAt(col, row)
            if cur ~= nil and cur.liquid == liq.liquid and cur.name ~= liq.liquid then
                RecordEdit(col, row, "")        -- 只撤流动格，源头本体不动
                removed = removed + 1
            end
        end
        applied[pick] = nil
        order[pick] = nil
    end
    for key in pairs(applied) do
        if should[key] == nil then return removed, true end
    end
    return removed, false
end
local function SweepLegacy(liq, should)
    local cols = GridGrid.columns or 0
    local rows = GridGrid.rows or 0
    for col = 0, cols - 1 do
        for row = 0, rows - 1 do
            local id = Blocks.At(col, row)
            if id ~= nil and id ~= 0 then
                local def = Blocks.Get(id)
                if def ~= nil and def.liquid == liq.liquid
                    and def.name ~= liq.liquid then
                    local key = tostring(col) .. ":" .. tostring(row)
                    if should[key] == nil then
                        RecordEdit(col, row, "")
                    end
                end
            end
        end
    end
end
-- 水火相遇：水流到岩浆旁边会把它浇灭 / water meeting lava turns it solid
-- · 流动岩浆（lava_flow / 旧 lava_fN / lava_fall）→ 圆石（cobblestone）
-- · 岩浆源（name == "lava" 本体） → 黑曜石（obsidian）
local QUENCH_FLOW = (type(Config.FluidQuenchFlowBlock) == "string"
    and Config.FluidQuenchFlowBlock ~= "") and Config.FluidQuenchFlowBlock or "cobblestone"
local QUENCH_SOURCE = (type(Config.FluidQuenchSourceBlock) == "string"
    and Config.FluidQuenchSourceBlock ~= "") and Config.FluidQuenchSourceBlock or "obsidian"
local quenchAt = -1e9
-- quenchSent 的声明在文件前部（sources 那组状态旁）：OnCellChanged 要用它。
local function IsWaterAt(col, row)
    local id = Blocks.At(col, row)
    if id == nil or id == 0 then return false end
    local def = Blocks.Get(id)
    return def ~= nil and def.liquid == "water"
end
-- 每 4 帧扫一遍岩浆格（源头 + 已铺开的流动格），上下左右贴到水就换成固体。
-- 只主机跑；写入走 RecordEdit 广播，玻璃端会自动重算液体。
-- 把"刚被写过的这一格 + 四邻里靠近水的岩浆格"记进浇灭待办。
-- 事件驱动：不再每 4 帧把全部岩浆格过一遍 —— 只有和"方块变化"有关的位置才进队。
-- 三种情况都覆盖：玩家挖开隔板、水铺过来、岩浆铺到水边（三种都要经过一次方块写入）。
function NoteQuenchAround(st, col, row)
    local cells = { col, row, col + 1, row, col - 1, row, col, row + 1, col, row - 1 }
    for i = 1, #cells, 2 do
        local c, r = cells[i], cells[i + 1]
        if GridGrid.InRange(c, r) then
            local def = DefAt(c, r)
            if def ~= nil and def.liquid == "lava" then
                if IsWaterAt(c + 1, r) or IsWaterAt(c - 1, r)
                    or IsWaterAt(c, r + 1) or IsWaterAt(c, r - 1) then
                    st.quenchQueue[tostring(c) .. ":" .. tostring(r)] = { col = c, row = r }
                end
            end
        end
    end
end
-- 浇灭（当前视图维度的状态）：水贴到岩浆就把它换成固体（源头黑曜石 / 流动圆石）
local function QuenchStep(st, frame)
    if Config.FluidQuench == false then return 0 end
    local f = tonumber(frame) or 0
    if next(st.quenchQueue) == nil then
        st.quenchRev = st.structRev
        return 0
    end
-- 节流：两帧内只处理一次，避免同一批事件在连续帧里反复转换（所有维度共用节流阀）
    if f - quenchAt < 2 then return 0 end
    quenchAt = f
    st.quenchRev = st.structRev
    local flowId = Blocks.IdOf(QUENCH_FLOW)
    local sourceId = Blocks.IdOf(QUENCH_SOURCE)
    if flowId == 0 then
        st.quenchQueue = {}
        return 0
    end
-- 先把待办转成数组再处理：RecordEdit 会回头清 sources / appliedByLiquid，
-- 边遍历边删同一张表是不可靠的。
    local candidates = {}
    local key
    for key in pairs(st.quenchQueue) do candidates[#candidates + 1] = key end
    st.quenchQueue = {}
    local quenched = 0
    for i = 1, #candidates do
        local col, row = ParseKey(candidates[i])
        if col ~= nil then
            local def = DefAt(col, row)
            local sentAt = tonumber(st.quenchSent[candidates[i]])
            local stillPending = (sentAt ~= nil) and ((f - sentAt) < 60)
            if def ~= nil and def.liquid == "lava" and not stillPending then
                if IsWaterAt(col + 1, row) or IsWaterAt(col - 1, row)
                    or IsWaterAt(col, row + 1) or IsWaterAt(col, row - 1) then
                    local name = QUENCH_FLOW
                    if def.name == "lava" and sourceId ~= 0 then name = QUENCH_SOURCE end
                    if RecordEdit(col, row, name) then
                        st.quenchSent[candidates[i]] = f
                        quenched = quenched + 1
                    end
                end
            end
        end
    end
    if quenched > 0 then
-- 结构变了：下一 tick 让本维度两种液体都重算可达集
        st.structRev = st.structRev + 1
        Fluid.stats.quenched = (Fluid.stats.quenched or 0) + quenched
    end
    return quenched
end
-- tick 一种液体（当前视图维度）：可达集重算 + 补（生长）+ 撤（消退）
local function TickLiquid(liq, st)
    local rate = DrainRate()
-- 静止跳过：本维度结构没变、没有待消退的、也没有"该铺还没铺"的格
    if liq.lastRev == st.structRev and liq.pending ~= true and liq.more ~= true then
        return
    end
    local should, dist = ComputeShould(liq, st)
    if liq.v3Init ~= true then
        liq.v3Init = true
        SweepLegacy(liq, should)
    end
    local budget = Num("FluidBudgetPerTick", 300)
    local made, more = Materialize(liq, st, should, dist, liq.grow, budget)
    local removed, pending = DrainStep(liq, st, should, rate)
    liq.more = more or nil
    liq.pending = pending or nil
-- 前进一格：下个 tick 才允许把更外层（离源头更远）的格放出来。
-- 不封顶——能铺多远由射程 spread 决定，grow 只是节流。
    liq.grow = liq.grow + 1
    liq.lastRev = st.structRev
    Fluid.stats.ticks = Fluid.stats.ticks + 1
    Fluid.stats.added = Fluid.stats.added + made
    Fluid.stats.removed = Fluid.stats.removed + removed
end
Fluid.stats = { ticks = 0, added = 0, removed = 0 }
-- 随机挑一格岩浆返回世界坐标（岩浆环境音用，表现层——用引擎本地随机，
-- 各端不一致无所谓）。源头 + 已铺开的流动格都算；没有岩浆返回 nil。
-- 注意别在遍历里删表：先收集候选再取。
function Fluid.RandomLavaCell()
-- 表现层：按当前视图维度挑岩浆（人在下界就听下界的岩浆，主世界听主世界的）
    local dim = (type(Blocks.viewDim) == "number") and Blocks.viewDim or 0
    local st = DimStates[dim]
    if st == nil then return nil end
    local candidates = {}
    local key
    for key in pairs(st.sources.lava) do candidates[#candidates + 1] = key end
    for key in pairs(st.appliedByLiquid.lava) do candidates[#candidates + 1] = key end
    local n = #candidates
    if n == 0 then return nil end
    local pick = 1
    if type(GetRandomIntegerLocal) == "function" then
        local ok, v = pcall(GetRandomIntegerLocal, 1, n)
        if ok and type(v) == "number" and v >= 1 and v <= n then pick = v end
    end
    local col, row = ParseKey(candidates[pick])
    if col == nil then return nil end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then
        return nil
    end
    return GridGrid.WorldFromCell(col, row)
end
-- 每物理帧（Grid.Api.OnUpdate -> BlockSync.Step 之后调用）
-- 单个维度的液体步进（盲视包裹的内核；调用方已把视图切到本维度）
local function FluidStep(st, f)
    RefreshSources(st, f)
    for i = 1, #LIQUIDS do
        local liq = st.liq[LIQUIDS[i].liquid]
        RefreshLiquid(liq, Blocks.viewDim)
        if f >= liq.next then
            liq.next = f + liq.tickFrames
            TickLiquid(liq, st)
        end
    end
-- 水火相遇（水 + 岩浆 → 圆石 / 黑曜石）：跑在液体 tick 之后，
-- 这样这一 tick 刚铺开的岩浆格当帧就会被浇掉，不会先闪一下岩浆再变固体。
    QuenchStep(st, f)
end
function Fluid.Update(frame)
    if Config.FluidEnabled == false then return end
    if not GridGrid.IsReady() then return end
    local f = tonumber(frame) or 0
-- 主机权威：只有房主跑模拟。每 300 帧复查一次（拿不到接口按房主算）
    if f - (Fluid.hostCheckAt or -1e9) >= 300 then
        Fluid.hostCheckAt = f
        local client = 0
        if type(GetLocalClientIndex) == "function" then
            local ok, v = MCF_Invoke(GetLocalClientIndex)
            if ok and tonumber(v) ~= nil then client = math.floor(tonumber(v)) end
        end
        Fluid.isHost = (client == 0)
    end
    if Fluid.isHost ~= true then return end
-- 盲视运行：液体模拟是主机权威的共同逻辑，只认权威方块表。
-- 本机还没确认的放置预测不参与水源 / 流动计算，避免预测回滚时
-- 广播出基于"幻影方块"推算的液体状态（方块确认落格后会自动重算补上）。
--
-- ★★ 逐维度步进：液体状态按维度各一份（DimStates），方块表也按维度一份，
--    每个维度在 WithViewDim / SetViewDim 里对齐到同一个 dim 再跑 ——
--    液体状态（sources / appliedByLiquid / orderOf / quenchQueue）与
--    Blocks.At / Blocks.Place / Blocks.Remove 永远作用于同一个方块表。
--    旧版把整套模拟锁死在主世界维度，下界的岩浆写入全被挡掉、永不流动；
--    现在有液体的维度各自模拟，没液体的维度整段跳过（DimIdle），
--    纯主世界对局的每帧开销轮廓与旧版一致。
    local previousBlind = Blocks.SetPredictBlind(true)  -- 进入盲视前的旧状态
    local previousDim = nil
    if type(Blocks.SetViewDim) == "function" then
        previousDim = Blocks.SetViewDim(0)  -- 先落回主世界兜底，循环里按维度切
    end
    local dims = { 0 }
    if type(Blocks.DimList) == "function" then dims = Blocks.DimList() end
    local stepErr = nil
    for i = 1, #dims do
        local st = DimStates[dims[i]]
        if st ~= nil and not DimIdle(st) then
            Blocks.SetViewDim(dims[i])  -- 状态与方块表对齐到同一维度
            local okFluid, errFluid = pcall(FluidStep, st, f)  -- 捕获异常保证视图可恢复
            if not okFluid then stepErr = errFluid end
        end
    end
    if type(Blocks.SetViewDim) == "function" and previousDim ~= nil then
        Blocks.SetViewDim(previousDim)
    end
    Blocks.SetPredictBlind(previousBlind)  -- 无论成败都恢复盲视状态
    if stepErr ~= nil then error(stepErr) end
end
-- 换局清状态（漏清也会被下一次重算自愈）：全维度液体状态整份清空，
-- 状态在首次写入 / 首次 tick 时按维度惰性重建
function Fluid.Reset()
    DimStates = {}
    downStepCache = nil
    quenchAt = -1e9
    Fluid.stats = { ticks = 0, added = 0, removed = 0 }
end
