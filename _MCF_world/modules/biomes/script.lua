-- biomes 模块（原 _MCF_biomes，已并入 _MCF_world）
local SID = MCF_SID
-- 配置先于逻辑：scripts/ 下的模块只读 config/ 里的值
SID.Load("modules/biomes/config/config.lua")
SID.Load("modules/biomes/scripts/util.lua")
SID.Load("modules/biomes/scripts/biome/registry.lua")
SID.Load("modules/biomes/scripts/biome/oak.lua")
SID.Load("modules/biomes/scripts/biome/biomes.lua")
SID.Load("modules/biomes/scripts/blueprints.lua")
SID.Load("modules/biomes/config/natural.lua")
SID.Load("modules/biomes/scripts/natural.lua")
local U = MCFBiomes.Util
local B = MCFBiomes.Biome
local CFG = MCFBiomes.Config or {}
-- 群系数据 -> 方块表
-- 数据文件（biome/oak.lua、biome/biomes.lua）只放表，不自己注册：
-- 注册统一走根脚本，外部模组也只能调到这里（子文件里的函数跨模组够不到，
-- 见 _MCF/API/ModPrompt.md）。
local function RegisterBiomeData(spec)
    if type(spec) ~= "table" then return false end
    if type(spec.id) ~= "string" or spec.id == "" then return false end
-- 同一个进程里重开一局时可能已经注册过，直接当成功
    if B.Get(spec.id) ~= nil then return true end
    return B.Register(spec)
end
local biomeCount = 0
if RegisterBiomeData(MCFBiomes.Oak) then biomeCount = biomeCount + 1 end
local EXTRA = MCFBiomes.ExtraBiomes or {}
for i = 1, #EXTRA do
    if RegisterBiomeData(EXTRA[i]) then biomeCount = biomeCount + 1 end
end
U.Log("biome data loaded: " .. tostring(biomeCount) .. " biomes")
local FPS = 25
local SURFACE_STEP_FRAMES = 3
local SURFACE_COLUMNS = 16
local RETRY_FRAMES = 15
local MAX_FAILURES = 300
-- F3/G2: 重进路径注册重试的预算（次数）：每 RETRY_FRAMES(15) 帧试一次，
-- 200 次 = 3000 帧，与框架世界重同步握手的预算窗口（20 次 × 150 帧）同量级
local REJOIN_REGISTER_MAX = 200
-- F3/G2: 重进注册重试的本机标记（纯本机变量，禁止写进 data）：
-- rejoin 路径的 RegisterBlocks 只有一次机会，框架脚本晚一帧就绪就永远缺 id。
-- 元素 = { tries, lastTry }；nil = 不在重试中
local rejoinRegister = nil
local GRASS_CHUNK = 24  -- columns examined per grass tick
local GRASS_TICK_FRAMES = 4  -- how often the grass chunk advances
local State = {
    version = "0.4.0",
    phase = "register",  -- register -> layout -> waitgen -> runtime
    failures = 0,
    frames = 0,
    lastTry = -1000,
    reported = false,
    columns = 0,
    rows = 0,
    skyStep = -1,
    seed = 0,
-- 每局再摇一次的"字符串种子"：seedInt 是随机整数，seedText 是它的
-- 字符串形式，genSeed 是用这段字符串算出来的种子（分带和挑群系都用它）
    seedInt = 0,
    seedText = "",
    genSeed = nil,
    genSeedFrom = nil,
    spans = {},  -- { { colFrom, count, biome }, ... }
    bandSeed = nil,  -- 划分群系用的种子（种子变了要重划）
    bandFrom = 0,  -- 群系区最左列（含）
    bandTo = -1,  -- 群系区最右列（含）；区间外一律默认草皮
    biomeByCol = {},  -- col -> biome def (用来查这一列该长哪种草)
    grassByCol = {},  -- col -> grass block id
    defaultGrassId = 0,
    dirtId = 0,
    surface = {},  -- col -> surface row
    surfaceType = {},  -- col -> block type
    scanCol = 0,
    lastScan = 0,
    grassCol = 0,
    lastGrass = 0,
    dirtDue = {},  -- col -> frame when dirt turns into grass
    saplings = {},  -- { { col, row, due, biome }, ... }
    saplingCool = {},  -- col -> frame，树苗冷却（挖掉后不会马上原地再长）
    saplingSet = {},  -- col -> true，当前这一列还站着树苗（不用再种）
    saplingAt = {},  -- col -> row，生长队列里的树苗在哪一格（收养去重用）
    saplingDone = {},  -- col -> row，这一格的树苗已经处理完（长成/放弃），别再收养
    saplingBiome = {},  -- 树苗方块 id -> 群系 def（玩家种下的树苗靠它反查群系）
    saplingByName = {},  -- 树苗方块名 -> 群系 def（框架放方块事件按名字查）
    lastRespawn = 0,
    lastGrowCheck = 0,
    trees = {},
    lastLeafCheck = 0,
-- 自然结构：计划 / 进度随 data.mcfBiomes 持久化
    natural = {
        started = false, done = false, plan = {}, cursor = 1,
        busy = false, placed = 0, cells = 0, chests = 0,
    },
}
MCFBiomes.State = State
-- Load 阶段引擎尚未恢复 data：本机标记，共同数据等首个物理帧再读
local bootPending = true
-- CallScript helpers
local CALLSCRIPT_MISSING_LOGGED = false
local function CallFramework(fnName, args)
    if type(CallScript) ~= "function" then
        if not CALLSCRIPT_MISSING_LOGGED then
            CALLSCRIPT_MISSING_LOGGED = true
            U.Log("CallScript unavailable, cannot call framework: " .. tostring(fnName))
        end
        return nil
    end
    if type(args) ~= "table" then args = {} end
    local ok, result = MCF_Invoke(CallScript, MCF_Target("_mcf"), -1, fnName, args, nil)
    if not ok then
        U.LogBoth("cross-mod call failed: " .. tostring(fnName) .. " :: " .. tostring(result), L"[MCF] 跨模组调用失败: ", tostring(fnName), L" :: ", tostring(result))
        return nil
    end
    return result
end
local function Num(value)
    local n = tonumber(value)
    if n == nil then return 0 end
    return n
end
-- 自然结构引擎：State 每局会被替换，所以传 getter 而不是表本身
if type(MCFBiomes.Natural) == "table" and type(MCFBiomes.Natural.Init) == "function" then
    MCFBiomes.Natural.Init({
        State = function() return State end,
        Util = U,
        Call = CallFramework,
        FPS = FPS,
    })
end
-- 当前玩法模式（缓存 1 秒 = 25 帧）
-- 本模组读不到框架的 data，只能跨脚本问；每帧问一次太浪费，所以缓存。
-- 调用失败时沿用上一次的结果（不要退化成 survival，否则一次抖动就把树全放出来）。
local function CurrentGameMode(frame)
    local f = Num(frame)
    if State.gameMode ~= nil and f - Num(State.gameModeAt) < 25 then
        return State.gameMode
    end
    State.gameModeAt = f
    local ret = CallFramework("mcf_api_GameMode", {})
    if type(ret) == "table" and ret.ok == true and type(ret.mode) == "string" then
        State.gameMode = ret.mode
    end
    return State.gameMode or "survival"
end
-- 框架 "blocks set" returns { placed } (array) to stay table-only
-- ★ 维度：本模块的树苗 / 树 / 树叶记录都带 world_index（dim），所有读写必须
--   落在记录指定的维度。自然生成（地表扫描、撒树苗、长草）只属于主世界
--   BIOME_DIM；玩家在别的维度种下的树苗按放置事件带来的维度生长。
--   读写一律走框架的 mcf_blocks_*_dim 接口，绝不依赖"本机当前视图维度"——
--   否则切到下界时主世界的树会长在下界、落叶会把下界同坐标的方块删掉。
local BIOME_DIM = 0
local function DimOf(value)
    local n = tonumber(value)
    if n == nil then return BIOME_DIM end
    return math.floor(n)
end
local function ColKey(dim, col)
    return tostring(DimOf(dim)) .. ":" .. tostring(col)
end
local function BlocksSet(cells, dim)
    local result = CallFramework("mcf_blocks_set_dim", { DimOf(dim), cells })
    if type(result) ~= "table" then return 0 end
    return Num(result[1] or result.placed)
end
-- 树苗长成专用：走广播版（mcf_blocks_grow_dim）。
local function BlocksGrow(cells, dim)
-- 本模块的 cell[4] 是角色（log / leaves），框架那边只认岩层（stone / deepslate）。
-- 跨模组传出去之前必须裁成 3 段，否则 "log" 会被当成岩层写进方块表。
    local out = {}
    local i
    for i = 1, #cells do
        local cell = cells[i]
        out[i] = { cell[1], cell[2], cell[3] }
    end
    local result = CallFramework("mcf_blocks_grow_dim", { DimOf(dim), out })
    if type(result) ~= "table" then return 0 end
    return Num(result[1] or result.placed)
end
-- 批量读格子类型（0 = 空气）。cells = { { col, row }, ... }，
-- 返回等长数组；调用失败返回 nil（调用方要当成"不知道"处理，不能当成全空）。
-- 会把树叶/土块顶掉，看着就像"树苗长在树叶上"。现在先查空再放。
local function CellsAt(dim, cells)
    if type(cells) ~= "table" or #cells == 0 then return nil end
    local result = CallFramework("mcf_blocks_cells_dim", { DimOf(dim), cells })
    if type(result) ~= "table" then return nil end
    return result
end
-- 批量删方块（树叶自然凋落用）。返回真正删掉的格数。
-- ★ 必须走广播版（mcf_blocks_remove_broadcast），不能用确定性版（mcf_blocks_remove）：
--   凋落的判定依据各端不对称——树记录（logs/leaves 表）只在"长出这棵树的一端"，
--   对端只有同步来的方块、没有记录；确定性版只写本端 data 不广播，
--   结果就是一端树叶掉光、另一端悬空树冠永远挂着（与 mcf_blocks_grow
--   "各端以先长成的一端为准" 同一套语义：谁先判定凋落谁广播，
--   对端按 MCF_BlockBatch 逐格静默应用，删空格幂等，不会双份掉苹果）。
local function BlocksRemove(cells, dim)
    if type(cells) ~= "table" or #cells == 0 then return 0 end
    local result = CallFramework("mcf_blocks_remove_broadcast_dim", { DimOf(dim), cells })
    if type(result) ~= "table" then return 0 end
    return Num(result[1] or result.removed)
end
-- Step 1: register blocks with the framework
local function LearnBaseIds()
    local defs = CallFramework("mcf_blocks_defs", {})
    if type(defs) ~= "table" then return false end
    local foundDirt = false
    for i = 1, #defs do
        local def = defs[i]
        if type(def) == "table" then
            local name = tostring(def.name or def[2] or "")
            local id = Num(def.id or def[1])
            if name == "dirt" and id ~= 0 then
                State.dirtId = id
                foundDirt = true
            end
        end
    end
    return foundDirt
end
-- 按方块名把 0 补回来。
-- 为什么需要：方块注册表是进程级常驻的（框架脚本只加载一次），而本模块可能每局
-- 重开都会重建方块表再注册一遍同名方块；框架对重复注册回 0，模块这边就会误以为
-- "一个都没注册上"，`B.IsReady()` 永远为假，草皮表永远交不出来 —— 实机表现就是
-- 第一局正常、后面每局都卡在「创建地形」，日志里 `grassmap: blocks not ready`
-- 每帧刷一条。这里用一次 mcf_blocks_defs 按名字把真 id 找回来。
local function FillIdsByName(specs, ids)
    local missing = 0
    for i = 1, #specs do
        if Num(ids[i]) == 0 then missing = missing + 1 end
    end
    if missing == 0 then return 0 end
    local defs = CallFramework("mcf_blocks_defs", {})
    if type(defs) ~= "table" then return missing end
    local byName = {}
    for i = 1, #defs do
        local d = defs[i]
        if type(d) == "table" and type(d.name) == "string" then
            byName[d.name] = Num(d.id)
        end
    end
    local fixed = 0
    for i = 1, #specs do
        local spec = specs[i]
        if Num(ids[i]) == 0 and type(spec) == "table"
            and type(spec.name) == "string" then
            local id = byName[spec.name]
            if id ~= nil and id ~= 0 then
                ids[i] = id
                fixed = fixed + 1
            end
        end
    end
    return missing - fixed
end
-- 建"树苗方块 id / 名字 -> 群系"反查表。
-- 为什么需要：玩家通过物品系统种下的树苗只是一个方块 id / 名字，本模块要按它
-- 找回是哪个群系的树苗（蓝图 / 原木 / 树叶 id / 生长时间都挂在群系上）。
local function RebuildSaplingIndex()
    local byId, byName = {}, {}
    for _, def in ipairs(B.All()) do
        local id = Num(def.saplingId)
        if id ~= 0 then byId[id] = def end
        local spec = def.saplingSpec
        if type(spec) == "table" and type(spec.name) == "string" then
            byName[spec.name] = def
        end
    end
    State.saplingBiome = byId
    State.saplingByName = byName
-- 原木 / 树叶反查表：判断"这格是不是原木、是不是树叶"用。
    local logsByName, logsById, leavesByName, leafIdSet = {}, {}, {}, {}
    for _, def in ipairs(B.All()) do
        if type(def.logSpec) == "table" and type(def.logSpec.name) == "string" then
            logsByName[def.logSpec.name] = def
            if Num(def.logId) ~= 0 then logsById[Num(def.logId)] = def end
        end
        if type(def.leavesSpec) == "table"
            and type(def.leavesSpec.name) == "string" then
            leavesByName[def.leavesSpec.name] = def
        end
        if Num(def.leavesId) ~= 0 then leafIdSet[Num(def.leavesId)] = true end
    end
    State.logByName = logsByName
    State.logById = logsById
    State.leafByName = leavesByName
    State.leafIdSet = leafIdSet
-- ASCII 诊断：两个索引里有几条，玩家种树苗时反查能不能命中就看这个
    local nId, nName = 0, 0
    for _ in pairs(byId) do nId = nId + 1 end
    for _ in pairs(byName) do nName = nName + 1 end
    U.Log("sapling index: byId=" .. nId .. " byName=" .. nName)
end
local function RegisterBlocks()
    local specs = B.BlockSpecs()
    if #specs == 0 then return true end
    local ids = CallFramework("mcf_blocks_register", { specs })
    if type(ids) ~= "table" then
        U.Log("register: framework returned " .. type(ids)
            .. "  specs=" .. #specs)
        return false
    end
-- 同进程里方块注册表是常驻的：第二次开局同名方块会被框架拒绝（回 0）。
-- 这时 AssignIds 会保留上一次拿到的 id，因此“这次一个没分到”不等于失败，
-- 返回 false，会让模块卡在 register 阶段、永远长不出树。
    local stillMissing = FillIdsByName(specs, ids)
    local assigned = B.AssignIds(ids)
    State.defaultGrassId = B.All()[1] and B.All()[1].grassId or 0
    RebuildSaplingIndex()
    LearnBaseIds()
-- ASCII 诊断（Log 只吃 ASCII，日志里能直接 grep）：
-- assigned 是这一轮真正写回 def 的个数，missing 是补齐后还是 0 的个数。
    U.Log("register: specs=" .. #specs
        .. " assigned=" .. assigned
        .. " missing=" .. stillMissing
        .. " ready=" .. tostring(B.IsReady())
        .. " defaultGrass=" .. tostring(State.defaultGrassId))
    U.LogBoth("biome blocks registered: " .. tostring(assigned) .. "/" .. tostring(#specs) .. " default grass " .. tostring(State.defaultGrassId) .. " dirt " .. tostring(State.dirtId), L"[MCF] 群系方块已注册: ", assigned, L"/", #specs,
        L" 默认草皮 ", tostring(State.defaultGrassId),
        L" 土 ", tostring(State.dirtId))
    return B.IsReady()
end
-- Step 2: biome bands along X
local function ResolveX(value, columns, fallback)
    local x = fallback
    if type(value) == "number" and U.IsFinite(value) then
        if value >= 1 then
            x = math.floor(value)
        else
            x = math.floor(columns * value + 0.5)
        end
    end
    if x < 0 then x = 0 end
    if x > columns - 1 then x = columns - 1 end
    return x
end
-- 每局的群系分配再摇一次：
-- 1. 先取一个随机整数（用本局投票种子当盐，联机各端算出来一样）；
-- 2. 把这个整数转成字符串，当"字符串种子"；
-- 3. 再用这个种子去算分带、挑群系。
-- 这样即使投票选出同一个种子，每局的群系排布也会不一样。
local function EnsureGenSeed()
    local base = State.seed or 0
-- 本模块自己的 data 里也存一份本局种子 / 摇出来的生成种子：
-- 框架那份（_MCF 的 data.mcfWorld.biomeSeed）走的是跨脚本查询，
-- 旧存档、加载顺序变化或框架没记录时可能拿不到；本脚本的 data 由游戏
-- 直接写盘，重进时一定还在，树木/树苗/分带就能长出和离开时一样的布局。
    local function PersistedField(name)
        if type(data) ~= "table" then return nil end
        local value = tonumber(data[name])
        if value == nil or value <= 0 then return nil end
        return math.floor(value)
    end
    local function PersistField(name, value)
        if type(data) ~= "table" then return end
        local n = math.floor(tonumber(value) or 0)
        if n <= 0 then return end
        data[name] = n
    end
    local persistedBase = PersistedField("mcfBiomeSeed")
    if base == 0 and persistedBase ~= nil then
        base = persistedBase
        State.seed = persistedBase
    end
    if State.genSeed ~= nil and State.genSeedFrom == base then
        return State.genSeed
    end
-- 重进：上一轮摇出来的生成种子已经存在 data 里，直接复用（不再重新摇），
-- 这样分带、树种、树形、生长时机与离开时逐格一致。
    local persistedGen = PersistedField("mcfBiomeGenSeed")
    if base ~= 0 and persistedGen ~= nil and State.genSeed == nil then
        State.seedInt = persistedGen
        State.seedText = tostring(persistedGen)
        State.genSeed = persistedGen
        State.genSeedFrom = base
        -- allowDraw = 开局 setup 窗口（State.frames 镜像引擎帧号，重进端为大值）
        U.PoolReset(State.genSeed, (tonumber(State.frames) or 0) <= FPS * 10)
        U.Log("biome seed (persisted): vote=" .. tostring(base)
            .. " rolled=" .. tostring(persistedGen))
        return State.genSeed
    end
    if State.seed == nil or base == 0 then
        local result = CallFramework("mcf_api_BiomeSeed", {})
        local got = type(result) == "table" and tonumber(result.seed) or nil
        if got ~= nil and (got ~= 0 or State.seed == nil) then
            State.seed = got
            base = got
        elseif base == 0 and State.seed == nil then
            State.seed = 0
        end
    end
    -- ★ 开局判据（同步规则：Update frame==1 为开局、>1 为游戏已开始）：
    -- State.frames 随 data 持久化，重进端恢复为主机帧号（大值）。
    -- 重进端若三重守卫全未命中（极端旧档），绝不摇号——摇号会从共享流抽取，
    -- 重进必分叉；降级沿用已持久化的种子或 0，视觉退化但不分叉。
    local n = 0
    if (tonumber(State.frames) or 0) > FPS * 10 then
        State.genSeed = State.genSeed or persistedGen or 0
        State.genSeedFrom = base
        U.PoolReset(State.genSeed, false)
        U.Log("biome seed degraded (rejoin without persisted seed): gen="
            .. tostring(State.genSeed))
        return State.genSeed
    end
    -- 生成种子摇号：引擎**确定性**随机（全端在同一共同帧按同一顺序抽取 → 同值），
    -- 摇一次后写进 data（见下面 PersistField），重进端直接复用不再重摇。
    -- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
    if type(GetRandomInteger) == "function" then
        local okS, vS = MCF_Invoke(GetRandomInteger, 100000000, 2147483646,
            "mcf biome gen seed")
        if okS and tonumber(vS) ~= nil then n = math.floor(tonumber(vS)) end
    end
    if n < 100000000 then n = 100000000 end
    State.seedInt = n
    State.seedText = tostring(n)
    State.genSeed = n
    State.genSeedFrom = base
-- 写回本模块 data：本局种子 + 摇出来的生成种子（重进直接复用，见函数开头）
    PersistField("mcfBiomeSeed", base)
    PersistField("mcfBiomeGenSeed", n)
    U.PoolReset(State.genSeed, (tonumber(State.frames) or 0) <= FPS * 10)  -- 开局阶段（全端共享同一条流）把池抽满存 data
    U.Log("biome seed: vote=" .. tostring(base)
        .. " rolled=" .. tostring(n)
        .. " gen=" .. tostring(State.genSeed))
    return State.genSeed
end
-- 随机挑一个群系；exclude 是上一段用掉的群系（避免两段同色连成一条）
local function PickBiome(col, exclude)
    local all = B.All()
    local skipDefault = (CFG.bandAllowDefault == false)
    local function usable(def)
        if def == exclude then return false end
        if (def.grassId or 0) == 0 then return false end
        if skipDefault and def.grassId == State.defaultGrassId then return false end
        return true
    end
    local total = 0
    for _, def in ipairs(all) do
        if usable(def) then total = total + (def.weight or 1) end
    end
    if total <= 0 then return exclude or all[1] end
    local pick = U.Noise01(col, 0, 7717 + (State.genSeed or State.seed)) * total
    local acc = 0
    for _, def in ipairs(all) do
        if usable(def) then
            acc = acc + (def.weight or 1)
            if pick <= acc then return def end
        end
    end
    return all[#all]
end
local function BuildBands()
    local columns = State.columns
    if columns < 1 then return false end
    EnsureGenSeed()
    local wMin = tonumber(CFG.bandWidthMin) or 8
    local wMax = tonumber(CFG.bandWidthMax) or 26
    if wMin < 1 then wMin = 1 end
    if wMax < wMin then wMax = wMin end
    local from = ResolveX(CFG.bandMinX, columns, math.floor(columns * 0.10))
    local to = ResolveX(CFG.bandMaxX, columns, math.floor(columns * 0.90))
-- 配置写坏（区间比一段还窄、或者 min > max）：退回铺满整张图，
-- 至少不会因为配置错就让整张地图没有草皮
    if to - from < wMin then
        from, to = 0, columns - 1
    end
-- 区间外一律默认草皮：这就是"最小群系 X 轴 / 最大群系 X 轴"的效果
    for col = 0, columns - 1 do
        State.grassByCol[col] = State.defaultGrassId
        State.biomeByCol[col] = nil
    end
    local allowSame = CFG.bandAllowSameNeighbour == true
    local bands = {}
    local col = from
    local guard = 0
    local last = nil
    while col <= to and guard < 4096 do
        guard = guard + 1
        local rest = to - col + 1
        local width
        if rest <= wMax then
-- 最后一段：剩下多少就多宽，正好落在 [wMin, wMax] 里
            width = rest
        else
-- 留够至少一段最小宽度给后面，免得末尾出现 1 列的碎片
            local hi = rest - wMin
            if hi > wMax then hi = wMax end
            if hi < wMin then hi = wMax end
            width = U.IntRange(col, 1, 991 + (State.genSeed or State.seed), wMin, hi)
            if width < 1 then width = 1 end
            if width > rest then width = rest end
            local left = rest - width
            if left > 0 and left < wMin then width = rest - wMin end
        end
        if width < 1 then width = 1 end
        local def = PickBiome(col, allowSame and nil or last)
        last = def
        bands[#bands + 1] = { colFrom = col, count = width, biome = def }
        for c = col, col + width - 1 do
            State.grassByCol[c] = def.grassId or 0
            State.biomeByCol[c] = def
        end
        col = col + width
    end
    State.spans = bands
    State.bandFrom = from
    State.bandTo = to
    return #bands > 0
end
-- contiguous spans of the same grass id (shape the framework expects)
-- 返回用数组 { colFrom, count, id }：跨脚本的表会被序列化，
-- 数组最稳（哈希字段能省就省），框架那边两种写法都读。
local function GrassSpans()
    local out = {}
    local columns = State.columns
    local col = 0
    while col < columns do
        local id = State.grassByCol[col] or State.defaultGrassId
        local start = col
        while col < columns and (State.grassByCol[col] or State.defaultGrassId) == id do
            col = col + 1
        end
        out[#out + 1] = { start, col - start, id }
    end
    return out
end
-- Step 3: surface snapshot
-- 只扫主世界：群系模块的自然生成（草皮 / 树苗 / 树）归属 BIOME_DIM，
-- 与玩家当前视角无关，切到下界时也要继续按主世界地表判断。
local function RefreshSurface(fromCol, count)
    if State.columns < 1 then return false end
    local snapshot = CallFramework("mcf_blocks_surface_dim", { BIOME_DIM, fromCol, count })
    if type(snapshot) ~= "table" then return false end
    for i = 1, #snapshot do
        local cell = snapshot[i]
        if type(cell) == "table" then
            local col = tonumber(cell.col) or -1
            if col >= 0 then
                State.surface[col] = tonumber(cell.row) or -1
                State.surfaceType[col] = tonumber(cell.type) or 0
            end
        end
    end
    return true
end
-- 树苗入队（玩家种下的 / 地表扫描收养的 都走这里）
-- dim = 这株树苗所在维度；长大时所有查格 / 写方块都落在这个维度。
local function QueueSapling(col, row, def, frame, source, dim)
    col = tonumber(col)
    row = tonumber(row)
    if col == nil or row == nil or def == nil then return false end
    if State.columns < 1 then return false end
    if col < 0 or col > State.columns - 1 then return false end
    if row < 0 then return false end
    if State.rows > 0 and row > State.rows - 1 then return false end
    dim = DimOf(dim)
    local key = ColKey(dim, col)
-- 这一格已经在队列里：不重复入队（事件和地表扫描会撞同一棵）
    if State.saplingAt[key] == row then return false end
    local grow = U.IntRange(col, row, 19 + (State.genSeed or State.seed),
        def.growMin * FPS, def.growMax * FPS)
    if CurrentGameMode(frame) == "bloodmoon" then grow = grow * 2 end
    local due = frame + grow
    State.saplings[#State.saplings + 1] = {
        col = col,
        row = row,
        dim = dim,
        due = due,
        biome = def,
        src = source,
    }
    State.saplingAt[key] = row
    State.saplingDone[key] = nil
-- 诊断：frame / due 必须写进日志。重进端收养（src=scan）时 due 是按
-- 加入帧重算的，和房主端对不上就是"树苗对齐、树长得不同步"的直接证据。
    U.LogFile("sapling queued src=" .. tostring(source)
        .. " dim=" .. tostring(dim)
        .. " col=" .. col .. " row=" .. row
        .. " def=" .. tostring(def.id) .. " grow=" .. tostring(grow)
        .. " frame=" .. tostring(frame) .. " due=" .. tostring(due))
    return true
end
-- 作废一棵树苗的队列记录（被挖掉 / 被远程长成的树顶替 / 放弃）。
-- why 写进日志，"remote" = 别的端先长成了这棵树。
local function ForgetSapling(col, row, dim, why)
    col = tonumber(col)
    row = tonumber(row)
    if col == nil or row == nil then return false end
    dim = DimOf(dim)
    local removed = false
    for i = #State.saplings, 1, -1 do
        local sapling = State.saplings[i]
        if sapling ~= nil and sapling.col == col and sapling.row == row
            and DimOf(sapling.dim) == dim then
            table.remove(State.saplings, i)
            removed = true
        end
    end
    local key = ColKey(dim, col)
    if State.saplingAt[key] == row then State.saplingAt[key] = nil end
-- 记"这一格已经处理过"：否则地表扫描下一轮又会把它收养回来，
-- 重新等一遍 due，远端已经长成的地方就会一直挂一条没用的队列。
    State.saplingDone[key] = row
    if removed then
        local set = {}
        for i = 1, #State.saplings do
            set[ColKey(State.saplings[i].dim, State.saplings[i].col)] = true
        end
        State.saplingSet = set
    end
    U.LogFile("sapling forgotten why=" .. tostring(why)
        .. " dim=" .. tostring(dim)
        .. " col=" .. tostring(col) .. " row=" .. tostring(row)
        .. " removed=" .. tostring(removed))
    return removed
end
-- 地表扫描：每列最上面那块如果是某个群系的树苗，而且没在队列里，就收养。
-- fromCol/count = 这一轮刚刷新的列范围（和 RefreshSurface 用的是同一批）
local function AdoptSaplings(fromCol, count, frame)
    if next(State.saplingBiome) == nil then return end
    local last = fromCol + count - 1
    if last > State.columns - 1 then last = State.columns - 1 end
    for col = fromCol, last do
        local row = State.surface[col]
        local id = State.surfaceType[col] or 0
        local def = State.saplingBiome[id]
        local key = ColKey(BIOME_DIM, col)
        if def == nil or row == nil or row < 0 then
-- 这一列现在没树苗：清掉"已处理"标记，玩家重新种下时还能被收养
-- （不在这里清的话，挖掉再种在同一格就永远不长）
            State.saplingDone[key] = nil
        elseif State.saplingDone[key] ~= row then
            QueueSapling(col, row, def, frame, "scan", BIOME_DIM)
        end
    end
end
local function ScanSurface(frame)
    if frame - State.lastScan < SURFACE_STEP_FRAMES then return end
    State.lastScan = frame
    if State.scanCol >= State.columns then State.scanCol = 0 end
    RefreshSurface(State.scanCol, SURFACE_COLUMNS)
    AdoptSaplings(State.scanCol, SURFACE_COLUMNS, frame)
    State.scanCol = State.scanCol + SURFACE_COLUMNS
end
-- Step 4: runtime world simulation
local function CellAbove(row)
    return row + State.skyStep
end
-- exposed dirt (nothing above) becomes the biome grass after a random wait
local function TickGrass(frame)
    if frame - State.lastGrass < GRASS_TICK_FRAMES then return end
    State.lastGrass = frame
    if State.dirtId == 0 then return end
    local from = State.grassCol
    local to = from + GRASS_CHUNK - 1
    if from >= State.columns then
        State.grassCol = 0
        return
    end
    if to > State.columns - 1 then to = State.columns - 1 end
    State.grassCol = to + 1
    for col = from, to do
-- 这一列归属哪个群系，就长那个群系的草皮
        local biome = State.biomeByCol[col]
        local grassId = State.defaultGrassId
        if biome ~= nil and biome.grassId ~= 0 then grassId = biome.grassId end
        if grassId ~= 0 then
            local row = State.surface[col]
            if row ~= nil and row >= 0 and State.surfaceType[col] == State.dirtId then
                local due = State.dirtDue[col]
                if due == nil then
                    local wait = U.IntRange(col, 3, 3313 + (State.genSeed or State.seed), FPS, 6 * FPS)
                    State.dirtDue[col] = frame + wait
                elseif frame >= due then
                    local placed = BlocksSet({ { col, row, grassId } }, BIOME_DIM)
                    if placed > 0 then
                        State.surfaceType[col] = grassId
                    end
                    State.dirtDue[col] = nil
                end
            end
        end
    end
end
local function SaplingCount()
    return #State.saplings
end
-- 树形蓝图
local BP = MCFBiomes.Blueprints or {}
-- 蓝图缺失时的兜底：一根 3 格高的杆子，至少树苗不会永远不长
local FALLBACK_BLUEPRINT = {
    rows = {
        "   #   ",
        "   #   ",
        "   #   ",
    },
}
local function BlueprintVariants(def)
    local set = BP[def and def.id]
    if type(set) ~= "table" then return nil end
    if type(set.rows) == "table" then return { set } end  -- 只写了一张
    local variants = set.variants
    if type(variants) ~= "table" or #variants == 0 then return nil end
    return variants
end
-- 挑一张蓝图：同一格、同一个种子永远挑到同一张（联机各端一致）
local function PickBlueprint(def, baseCol, baseRow, seed)
    local variants = BlueprintVariants(def) or { FALLBACK_BLUEPRINT }
    local idx = 1 + math.floor(U.Noise01(baseCol, baseRow, 311 + seed) * #variants)
    if idx > #variants then idx = #variants end
    if idx < 1 then idx = 1 end
    return variants[idx], idx
end
local function StampBlueprint(bp, def, baseCol, baseRow, dir, seed)
    if type(bp) ~= "table" or type(bp.rows) ~= "table" then return nil end
    local rows = bp.rows
    local nRows = #rows
    if nRows == 0 then return nil end
-- 锚点：最后一行（树干底）第一个 '#' 的列
    local bottom = tostring(rows[nRows] or "")
    local anchor = string.find(bottom, "#", 1, true)
    if anchor == nil then return nil end
-- 各行宽度可能不一样（右边没补空格），按最宽的那行算镜像坐标
    local width = 0
    for r = 1, nRows do
        local n = #tostring(rows[r])
        if n > width then width = n end
    end
    local mirror = U.Noise01(baseCol, baseRow, 317 + seed) < 0.5
    local anchorCol = width - anchor + 1
    local cells = {}
    for r = 1, nRows do
        local line = tostring(rows[r])
        local y = baseRow + dir * (nRows - r)
        for i = 1, #line do
            local ch = string.sub(line, i, i)
            local id, kind = nil, nil
            if ch == "#" then
                id, kind = def.logId, "log"
            elseif ch == "o" then
                id, kind = def.leavesId, "leaves"
            end
            if id ~= nil and id ~= 0 then
                local ci = i
                local ax = anchor
                if mirror then
                    ci = width - i + 1
                    ax = anchorCol
                end
                cells[#cells + 1] = { baseCol + (ci - ax), y, id, kind }
            end
        end
    end
    if #cells == 0 then return nil end
    return cells, mirror
end
-- put saplings on grass blocks, capped per biome
-- 每波只做预算数量的随机列探测（全图合计，不再每个群系各跑一遍）；
-- 预算按地图列数相对参考列数缩放，小图降频、大图保持树木密度。
local SAPLING_WAVE_FRAMES = math.max(1, math.floor((tonumber(CFG.saplingWaveSeconds) or 2) * FPS))  -- 波次间隔由 config 的 saplingWaveSeconds 决定
local SAPLING_PROBES = math.max(1, math.floor(tonumber(CFG.saplingProbes) or 8))  -- 参考地图每波总探测数
local SAPLING_REF_COLUMNS = math.max(1, tonumber(CFG.saplingReferenceColumns) or 161)  -- 参考地图列数（标准图 161 列）
local SAPLING_MIN_MAP_SCALE = math.max(0.1, tonumber(CFG.saplingMinMapScale) or 0.40)  -- 小图缩放下限
local SAPLING_MAX_MAP_SCALE = math.max(SAPLING_MIN_MAP_SCALE, tonumber(CFG.saplingMaxMapScale) or 1.75)  -- 大图缩放上限
local SAPLING_PROBE_CHANCE = tonumber(CFG.saplingProbeChance) or 0.25  -- 被探到的格子成为树苗的概率
local SAPLING_CAP_SCALE = math.max(0.1, tonumber(CFG.saplingCapScale) or 1.4)  -- 各群系树苗上限的倍率
local SAPLING_COOLDOWN_MIN = math.max(1, math.floor((tonumber(CFG.saplingCooldownMinSeconds) or 30) * FPS))  -- 种过之后这一列多久内不再种（最短）
local SAPLING_COOLDOWN_MAX = math.max(1, math.floor((tonumber(CFG.saplingCooldownMaxSeconds) or 90) * FPS))
-- 地图大小缩放系数：按列数 / 参考列数，夹在 [min, max] 之间
local function SaplingMapScale(columns)
    local cols = tonumber(columns) or 0
    if cols <= 0 then return 1 end
    local s = cols / SAPLING_REF_COLUMNS
    if s < SAPLING_MIN_MAP_SCALE then s = SAPLING_MIN_MAP_SCALE end
    if s > SAPLING_MAX_MAP_SCALE then s = SAPLING_MAX_MAP_SCALE end
    return s
end
-- 每波总探测预算：至少 1 次，随地图宽度单调缩放
local function SaplingProbeBudget(columns)
    local budget = math.floor(SAPLING_PROBES * SaplingMapScale(columns) + 0.5)
    if budget < 1 then budget = 1 end
    return budget
end
MCFBiomes.SaplingMapScale = SaplingMapScale
MCFBiomes.SaplingProbeBudget = SaplingProbeBudget
-- 自然生成倍率：框架按玩法模式给出（饥饿游戏 = 0.5 = 所有自然生成砍半）。
-- 与模式缓存同一节奏刷新：改倍率只在换局时发生，换局时模式也会变。
local function NatureScale()
    local mode = State.gameMode or "survival"
    if State.natureScaleMode == mode and tonumber(State.natureScale) ~= nil then
        return tonumber(State.natureScale)
    end
    local scale = 1
    local ret = CallFramework("mcf_api_NatureScale", {})
    if type(ret) == "table" and ret.ok == true then
        local v = tonumber(ret.scale)
        if v ~= nil then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            scale = v
        end
    end
    State.natureScale = scale
    State.natureScaleMode = mode
    return scale
end
local function SaplingCap(def)  -- 该群系的树苗上限（自然树密度可调）
    local base = (tonumber(def.saplingMax) or 48) * SAPLING_CAP_SCALE
    return math.max(1, math.floor(base * NatureScale()))
end
-- 树苗刷新骰已改走共享随机池（U.Rand，data 持久化游标），不再需要独立的
-- "树苗种子"：旧实现摇一支种子当盐（内存态 + 流抽取），池化后盐已无消费方，
-- 连同它的流抽一起删除（少一条可中期触发的共享流抽取路径）。
local function TickSaplingSpawn(frame)
    if frame % SAPLING_WAVE_FRAMES ~= 0 then return end
    State.lastRespawn = frame
    local cols = math.floor(tonumber(State.columns) or 0)
    if cols < 1 then return end
-- 当帧索引：草皮方块 id -> 该群系定义（只收会出树苗的群系）
    local byGrass = {}
    local defs = B.All()
    local di
    for di = 1, #defs do
        local def = defs[di]
        if (tonumber(def.saplingId) or 0) ~= 0 and def.grassId ~= nil then
            byGrass[def.grassId] = def
        end
    end
    local budget = SaplingProbeBudget(cols)
    State.saplingBudget = budget
    local total = SaplingCount()
    local n
    for n = 1, budget do
-- 探测列：一次性骰（每波全新抽取，全端同帧取池 → 同值），不进键控映射
        local h = U.Rand()
        local col = math.floor(h * cols)
        if col < 0 then col = 0 end
        if col > cols - 1 then col = cols - 1 end
        local def = byGrass[State.surfaceType[col]]
        if def ~= nil and total < SaplingCap(def) then
            local key = ColKey(BIOME_DIM, col)
            local cool = State.saplingCool[key]
            local occupied = State.saplingSet[key] == true
            if not occupied and (cool == nil or frame >= cool) then
                local row = State.surface[col]
                if row ~= nil and row >= 0 then
                    local roll = U.Rand()
                    if roll < SAPLING_PROBE_CHANCE then
                        local saplingRow = CellAbove(row)
-- 目标格必须真的是空的：地表缓存可能已经过期
-- （树冠盖过来、玩家放方块），直接放会顶掉别人的方块。
                        local live = CellsAt(BIOME_DIM, { { col, saplingRow } })
                        local blocked = false
                        if live ~= nil then
                            if Num(live[1]) ~= 0 then blocked = true end
                        end
                        local placed = 0
                        if not blocked then
                            placed = BlocksSet({ { col, saplingRow, def.saplingId } }, BIOME_DIM)
                        else
-- 缓存过期了，稍后重新量这一列，别立刻反复试同一格
                            State.surfaceType[col] = 0
                            State.saplingCool[key] = frame + 2 * FPS
                        end
                        if placed > 0 then
                            total = total + 1
                            local grow = U.RandRange(
                                def.growMin * FPS, def.growMax * FPS)
                            if CurrentGameMode(frame) == "bloodmoon" then grow = grow * 2 end
                            State.saplings[#State.saplings + 1] = {
                                col = col,
                                row = saplingRow,
                                dim = BIOME_DIM,
                                due = frame + grow,
                                biome = def,
                                src = "spawn",
                            }
-- 种下后这一列进冷却：挖掉也不会马上原地再长（一次性骰，取池）
                            State.saplingCool[key] = frame + U.RandRange(
                                SAPLING_COOLDOWN_MIN, SAPLING_COOLDOWN_MAX)
                            State.saplingSet[key] = true
                            State.saplingAt[key] = saplingRow
                        end
                    end
                end
            end
        end
    end
end
-- grow one due sapling into an oak tree
local TrackLeaf
local function TickGrow(frame)
    if #State.saplings == 0 then return end
    local growInterval = (CurrentGameMode(frame) == "bloodmoon") and 10 or 5
    if frame - State.lastGrowCheck < growInterval then return end
    State.lastGrowCheck = frame
    local keep = {}
    local grownOne = false
    for i = 1, #State.saplings do
        local sapling = State.saplings[i]
        local def = sapling.biome
        local dim = DimOf(sapling.dim)
        local grown = false
        if not grownOne and frame >= sapling.due then
-- 直接查树苗那一格，不要用"这一列最上面那块"判断：
-- 地表缓存是整列最高的方块，树冠 / 屋顶挡在上面时，
-- 下面种的树苗会被判成"没了"，树也就永远不长。
            local alive = CellsAt(dim, { { sapling.col, sapling.row } })
            local stillSapling
            if alive ~= nil then
                stillSapling = (Num(alive[1]) == def.saplingId)
            elseif dim == BIOME_DIM then
-- 跨模组调用失败：退回地表缓存（旧口径；地表缓存只有主世界有）
                RefreshSurface(sapling.col, 1)
                stillSapling = (State.surface[sapling.col] == sapling.row
                    and (State.surfaceType[sapling.col] or 0) == def.saplingId)
            else
                stillSapling = false
            end
-- 树苗那一格还是树苗才长；被挖掉 / 被替换就丢掉这条记录
            if stillSapling then
                local dir = State.skyStep or -1
                local genSeed = State.genSeed or State.seed
-- 照蓝图盖章：一张表描述树干 + 树冠，长的时候原样抄一遍
                local bp, variant = PickBlueprint(def, sapling.col, sapling.row, genSeed)
                local cells, mirrored = StampBlueprint(bp, def, sapling.col, sapling.row,
                    dir, genSeed)
-- 蓝图缺失或写坏：退化成一根 3 格高的杆子，至少树苗不会永远不长
                if cells == nil then
                    variant, mirrored = 0, false
                    cells = {}
                    for k = 0, 2 do
                        cells[#cells + 1] = { sapling.col, sapling.row + dir * k,
                            def.logId, "log" }
                    end
                end
-- 长之前先查这些格子现在是什么：
-- 原木格必须是空的（否则会穿过地形 / 别人的建筑），
-- 树叶格只补空的（被别的树叶 / 方块占了就跳过，不硬顶）。
-- 看着就像"树苗长在树叶上"。
                local probe = {}
                for i = 1, #cells do
                    probe[i] = { cells[i][1], cells[i][2] }
                end
                local live = CellsAt(dim, probe)
                local blocked = (live == nil)
                local final = {}
                if live ~= nil then
                    for i = 1, #cells do
                        local cell = cells[i]
                        local cur = Num(live[i])
                        if cell[4] == "log" then
-- 树苗自己那一格本来就占着，允许它是自己
                            local own = (cell[1] == sapling.col
                                and cell[2] == sapling.row
                                and cur == def.saplingId)
                            if cur ~= 0 and not own then
                                blocked = true
                                break
                            end
                            final[#final + 1] = cell
                        elseif cur == 0 then
                            final[#final + 1] = cell
                        end
                    end
                end
                if not blocked then
                    cells = final
                end
-- 只有真的放下去才算长成；一帧最多长一棵，避免一帧塞几百个方块
                local placedCells = 0
                if not blocked and #cells > 0 then
                    placedCells = BlocksGrow(cells, dim)
                end
                if not blocked and placedCells > 0 then
                    grown = true
                    grownOne = true
-- 这一格已经处理完（长成）：收养逻辑别把它再收一遍
                    State.saplingDone[ColKey(dim, sapling.col)] = sapling.row
-- 记下这棵树的原木格和树叶格：
-- 树叶凋落时要靠这张表判断"这棵树还有没有原木"。
                    local logs = {}
                    local leaves = {}
                    for i = 1, #cells do
                        local cell = cells[i]
                        if cell[4] == "log" then
                            logs[#logs + 1] = { cell[1], cell[2] }
                        else
                            leaves[#leaves + 1] = { cell[1], cell[2] }
                        end
                    end
                    if #leaves > 0 then
                        for i = 1, #leaves do
                            TrackLeaf(leaves[i][1], leaves[i][2], dim)
                        end
                        State.trees[#State.trees + 1] = {
                            col = sapling.col,  -- 树干底列：树被砍光后这一列要进冷却
                            dim = dim,  -- 这棵树的原木/树叶都在这个维度
                            logs = logs,
                            leaves = leaves,
                            logId = def.logId,
                            leavesId = def.leavesId,
                            decaying = false,
                            nextCheck = frame + 40,
                            leafDue = nil,
                        }
-- 防表无限增长：超过 400 棵树就丢掉最早的记录
-- （只影响凋落判定，已经长出来的树本身不受影响）
                        while #State.trees > 400 do
                            table.remove(State.trees, 1)
                        end
                    end
                    U.LogBothFile("tree grown: col " .. tostring(sapling.col) .. " row " .. tostring(sapling.row) .. " blueprint " .. tostring(def.id) .. "#" .. tostring(variant) .. " mirrored " .. tostring(mirrored) .. " logs " .. tostring(#logs) .. " leaves " .. tostring(#leaves), L"[MCF] 树已长成: 列 ", sapling.col, L" 行 ", sapling.row,
                        L" 蓝图 ", tostring(def.id), L"#", variant,
                        L" 镜像 ", tostring(mirrored),
                        L" 原木 ", #logs, L" 树叶 ", #leaves)
-- ASCII 版：LogW 在这个版本不可用，中文日志进不了 log.txt，
-- 排查"树苗到底长没长"只能靠这一条
-- frame / due / cells 一起打：判断两台机是不是同帧长成、广播了几格
                    U.LogFile("tree grown src=" .. tostring(sapling.src)
                        .. " dim=" .. tostring(dim)
                        .. " col=" .. sapling.col .. " row=" .. sapling.row
                        .. " def=" .. tostring(def.id)
                        .. " logs=" .. #logs .. " leaves=" .. #leaves
                        .. " frame=" .. tostring(frame)
                        .. " due=" .. tostring(sapling.due)
                        .. " cells=" .. tostring(placedCells))
                elseif blocked then
-- 被地形/建筑挡住：重试几次还不行就放弃，免得每 5 帧白调一次跨模组接口。
-- 放弃的树苗就永远停在树苗状态，玩家挖掉即可。
                    sapling.fails = (sapling.fails or 0) + 1
                    if sapling.fails >= 8 then
                        grown = true
-- 记下"这一格已经放弃"：否则收养逻辑每一轮扫描都会把
-- 同一棵树苗收回来，重新等 25~70 秒再失败，日志刷个不停。
                        State.saplingDone[ColKey(dim, sapling.col)] = sapling.row
                        U.LogBoth("sapling blocked, giving up: dim " .. tostring(dim) .. " col " .. tostring(sapling.col) .. " row " .. tostring(sapling.row), L"[MCF] 树苗被挡住，放弃: 列 ", sapling.col,
                            L" 行 ", sapling.row)
                    end
                end
            else
-- 树苗被挖掉 / 被别的方块替换：丢掉记录，
-- 同时清掉"已处理"标记，玩家重新种在同一格还能再被收养。
                local doneKey = ColKey(dim, sapling.col)
                if State.saplingDone[doneKey] == sapling.row then
                    State.saplingDone[doneKey] = nil
                end
            end
        end
        if not grown then keep[#keep + 1] = sapling end
    end
    State.saplings = keep
-- 重建"哪些列站着树苗"的集合：长成/被挖掉/放弃的记录都清出去了
    local set, at = {}, {}
    for i = 1, #keep do
        local key = ColKey(keep[i].dim, keep[i].col)
        set[key] = true
        at[key] = keep[i].row
    end
    State.saplingSet = set
    State.saplingAt = at
end
-- 树叶凋落（Minecraft 风格）
local LEAF_ORPHAN_FRAMES = 10  -- 多久查一批树叶
local LEAF_ORPHAN_PER_CHECK = 6  -- 一批查几片
-- 记一片树叶，等它变成孤儿时掉下来（去重）
-- dim = 这片树叶所在维度；后续探格 / 删除都落在该维度。
TrackLeaf = function(col, row, dim)
    if col == nil or row == nil then return end
    dim = DimOf(dim)
    if type(State.leafList) ~= "table" then State.leafList = {} end
    if type(State.leafSet) ~= "table" then State.leafSet = {} end
    local key = tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)
    if State.leafSet[key] then return end
    State.leafSet[key] = true
    State.leafList[#State.leafList + 1] = { col, row, dim }
-- 防表无限增长（整局正常也就几百片叶子）
    while #State.leafList > 4000 do
        local old = table.remove(State.leafList, 1)
        if type(old) == "table" then
            State.leafSet[tostring(DimOf(old[3])) .. ":" .. tostring(old[1]) .. ":" .. tostring(old[2])] = nil
        end
    end
end
local LEAF_CHECK_FRAMES = 10  -- 多久看一次"这棵树的原木还在不在"
local LEAF_TREES_PER_CHECK = 12  -- 每次最多查几棵树（分批轮转，避免一次查满 400 棵）
local LEAF_REMOVE_PER_TICK = 6  -- 每帧最多删几片叶子，散开成动画
-- [Codex 2026-11-20] Search connected leaves, at most six steps from a log.
local function LeafSupported(dim, col, row)
    local probe, indices = {}, {}
    for dx = -6, 6 do
        for dy = -6, 6 do
            if math.abs(dx) + math.abs(dy) <= 6 then
                probe[#probe + 1] = { col + dx, row + dy }
                indices[dx .. ':' .. dy] = #probe
            end
        end
    end
    local live = CellsAt(dim, probe)
    if live == nil then return nil end
    local queue, head, seen = { {0, 0, 0} }, 1, { ['0:0'] = true }
    local dirs = { {1,0}, {-1,0}, {0,1}, {0,-1} }
    while head <= #queue do
        local node = queue[head]; head = head + 1
        for _, dir in ipairs(dirs) do
            local dx, dy, distance = node[1] + dir[1], node[2] + dir[2], node[3] + 1
            local key = dx .. ':' .. dy
            local idx = indices[key]
            if idx and distance <= 6 and not seen[key] then
                local id = Num(live[idx])
                if State.logById[id] ~= nil then return true end
                if distance < 6 and State.leafIdSet[id] == true then
                    seen[key] = true
                    queue[#queue + 1] = {dx, dy, distance}
                end
            end
        end
    end
    return false
end
local function IsPlayerLeaf(dim, col, row)
    local info = CallFramework("mcf_api_PlayerPlacedLeaf", {dim, col, row})
    if type(info) ~= "table" or type(info.placed) ~= "boolean" then return nil end
    return info.placed
end
-- 开始让一棵树的树叶凋落：给每片叶子一个随机的到期帧
local function StartLeafDecay(tree, frame)
    tree.decaying = true
    tree.leafDue = {}
    local dim = DimOf(tree.dim)
    for i = 1, #tree.leaves do
        local leaf = tree.leaves[i]
        tree.leafDue[#tree.leafDue + 1] = {
            leaf[1], leaf[2],
            frame + U.IntRange(leaf[1], leaf[2], 71 + (State.genSeed or State.seed), 0, 50),
            dim,
        }
    end
-- 刚被砍光的这一列先冷却很久：玩家砍完树，脚下那块草地不要马上又冒树苗，
-- 否则看起来就像"挖完原木马上又长回来了"。
    if tree.col ~= nil then
        State.saplingCool[ColKey(dim, tree.col)] = frame + U.RandRange(90 * FPS, 240 * FPS)
    end
    U.LogBoth("tree gone, leaves start decaying: dim=" .. tostring(dim) .. " cells=" .. tostring(#tree.leaves), L"[MCF] 树已消失，树叶开始凋落: 格 ", #tree.leaves)
end
-- 轮转检查孤儿树叶：每批查几片，发现周围没有原木就立刻开始凋落
local function TickOrphanLeaves(frame)
    if type(State.leafList) ~= "table" or #State.leafList == 0 then return end
    if type(State.logById) ~= "table" or next(State.logById) == nil then return end
    if frame - (State.lastOrphanCheck or 0) < LEAF_ORPHAN_FRAMES then return end
    State.lastOrphanCheck = frame
    local checked = 0
    while checked < LEAF_ORPHAN_PER_CHECK do
        local cursor = State.orphanCursor or 1
        if cursor > #State.leafList then cursor = 1 end
        State.orphanCursor = cursor + 1
        checked = checked + 1
        local cell = State.leafList[cursor]
        if type(cell) == "table" then
            local col, row = cell[1], cell[2]
            local dim = DimOf(cell[3])
            local probe = { { col, row } } -- [Codex 2026-11-20] Support search is performed separately.
            local centerIdx = 1
            local live = CellsAt(dim, probe)
            if live ~= nil then
                local center = Num(live[centerIdx])
                local stillLeaf = (State.leafIdSet ~= nil
                    and State.leafIdSet[center] == true)
                if not stillLeaf then
-- 已经不再是树叶（被别人挖掉 / 早就掉过）：从队列里摘掉
                    table.remove(State.leafList, cursor)
                    State.leafSet[tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)] = nil
-- 删完停在原位：下一片已经移进 cursor 这格，原地续扫。
-- 置 nil 会回到表头重扫，删除一多后面真正的孤儿就被饿死（表现是
-- 悬空的树叶几分钟后才掉、甚至一直不掉）。
                    State.orphanCursor = cursor
                else
                    local playerLeaf = IsPlayerLeaf(dim, col, row) -- [Codex 2026-11-20]
                    local hasLog = nil
                    if playerLeaf == false then hasLog = LeafSupported(dim, col, row) end
                    if playerLeaf == true then
                        table.remove(State.leafList, cursor)
                        State.leafSet[tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)] = nil
                        State.orphanCursor = cursor
                    elseif playerLeaf == false and hasLog == false then
-- 孤儿：走和"整棵树掉叶"同一套动画（随机到期帧，一片片掉）
                        local tree = {
-- col 留空：孤儿叶不等于"树被砍光"，不该让那一列进树苗冷却
                            col = nil,
                            dim = dim,
                            logs = {},
                            leaves = { { col, row } },
                            decaying = false,
                            leafDue = nil,
                        }
                        StartLeafDecay(tree, frame)
                        table.remove(State.leafList, cursor)
                        State.leafSet[tostring(dim) .. ":" .. tostring(col) .. ":" .. tostring(row)] = nil
-- 同上：原地续扫，不回表头（回表头会饿死后段孤儿叶）。
                        State.orphanCursor = cursor
                        State.orphanTrees = State.orphanTrees or {}
                        State.orphanTrees[#State.orphanTrees + 1] = tree
                    end
                end
            end
        else
            table.remove(State.leafList, cursor)
-- 同上：坏条目删完原地续扫，不回表头。
            State.orphanCursor = cursor
        end
    end
-- 孤儿树的到期帧也要有人推进：挂进 State.trees 复用那套删除循环
    if type(State.orphanTrees) == "table" and #State.orphanTrees > 0 then
        if type(State.trees) ~= "table" then State.trees = {} end
        for i = 1, #State.orphanTrees do
            State.trees[#State.trees + 1] = State.orphanTrees[i]
        end
        State.orphanTrees = {}
    end
end
-- 删除前复核：只删"当前仍然是树叶"的格子。
-- 树叶凋落是延迟动画，期间的树叶可能被玩家挖掉 / 换成别的方块；
-- 不复查就会把那一格后来放的东西一起删掉。返回 nil = 读不到（本轮先不删）。
local function FilterLeaves(dim, cells)
    if type(State.leafIdSet) ~= "table" or next(State.leafIdSet) == nil then return nil end
    local live = CellsAt(dim, cells)
    if live == nil then return nil end
    local out = {}
    for i = 1, #cells do
        if State.leafIdSet[Num(live[i])] == true then
            local col, row = cells[i][1], cells[i][2]
            local placed = IsPlayerLeaf(dim, col, row) -- [Codex 2026-11-20]
            if placed == nil then return nil end
            if not placed then
                local supported = LeafSupported(dim, col, row)
                if supported == nil then return nil end
                if supported then TrackLeaf(col, row, dim) else out[#out + 1] = cells[i] end
            end
        end
    end
    return out
end
local function TickLeaves(frame)
    if #State.trees == 0 then return end
-- 1) 轮转检查：读这一批树的原木格，一格原木都不剩就开始凋落
--    树来自不同维度：按维度分组，每组用一次 cells_dim 查询。
    if frame - State.lastLeafCheck >= LEAF_CHECK_FRAMES then
        State.lastLeafCheck = frame
        local groups = {}  -- dim -> { probe = {...}, owners = {...} }
        local cursor = State.leafCursor or 1
        local visited = 0
        local index = cursor
        while visited < LEAF_TREES_PER_CHECK and #State.trees > 0 do
            if index > #State.trees then index = 1 end
            local tree = State.trees[index]
            if not tree.decaying and type(tree.logs) == "table" then
                local d = DimOf(tree.dim)
                local g = groups[d]
                if g == nil then
                    g = { probe = {}, owners = {} }
                    groups[d] = g
                end
                for i = 1, #tree.logs do
                    g.probe[#g.probe + 1] = { tree.logs[i][1], tree.logs[i][2] }
                    g.owners[#g.owners + 1] = index
                end
            end
            visited = visited + 1
            index = index + 1
        end
        State.leafCursor = index
        for d, g in pairs(groups) do
            local live = CellsAt(d, g.probe)
            if live ~= nil then
-- 先假设这一批树的原木全没了；读到任意一格还是原木就撤销
-- 注意：owners 的下标是"探测格"，不是"树"，必须先按树索引
-- owners[ti] 当树编号，会把没被本轮查到的树误判成"原木没了"，
-- 整片森林的树叶就莫名其妙地掉光。
                local hasLog = {}
                local probed = {}
                for i = 1, #g.probe do
                    local ti = g.owners[i]
                    if ti ~= nil then
                        probed[ti] = true
                        local tree = State.trees[ti]
                        if tree ~= nil and Num(live[i]) == tree.logId then
                            hasLog[ti] = true
                        end
                    end
                end
                for ti = 1, #State.trees do
                    local tree = State.trees[ti]
                    if probed[ti] and tree ~= nil and not tree.decaying and not hasLog[ti] then
                        StartLeafDecay(tree, frame)
                    end
                end
            end
        end
    end
-- 2) 删掉到期的叶子（每帧限量，像 Minecraft 一样慢慢掉）
    local removed = 0
    for ti = #State.trees, 1, -1 do
        local tree = State.trees[ti]
        if tree.decaying and type(tree.leafDue) == "table" then
            local dim = DimOf(tree.dim)
            local batch = {}
            local remain = {}
            for i = 1, #tree.leafDue do
                local item = tree.leafDue[i]
                if removed < LEAF_REMOVE_PER_TICK and frame >= item[3] then
                    batch[#batch + 1] = { item[1], item[2] }
                    removed = removed + 1
                else
                    remain[#remain + 1] = item
                end
            end
            tree.leafDue = remain
            if #batch > 0 then
                local filtered = FilterLeaves(dim, batch)
                if filtered == nil then
-- 读不到当前方块表：这批到期叶先留着重试，不能盲删
                    for i = 1, #batch do
                        tree.leafDue[#tree.leafDue + 1] = {
                            batch[i][1], batch[i][2], frame, dim,
                        }
                    end
                elseif #filtered > 0 then
                    BlocksRemove(filtered, dim)
                end
            end
            if #remain == 0 and #tree.leafDue == 0 then
                table.remove(State.trees, ti)
                if #State.trees == 0 then State.leafCursor = 1 end
            end
        end
    end
end
-- Framework entry points (must live in the root script.lua)
-- framework asks for the grass block of every column before filling terrain
function mcf_biomes_grassmap(seed)
    if bootPending == true then MCFBiomes.Boot(State.frames) end
    if type(seed) == "table" then seed = seed[1] end
    local n = Num(seed)
    if n == 0 and (tonumber(State.seed) or 0) ~= 0 then
        n = tonumber(State.seed)
    end
    State.seed = n
    local genSeed = EnsureGenSeed()
    if State.columns < 1 then
        local layout = CallFramework("mcf_blocks_layout", {})
        if type(layout) ~= "table" then
            U.Log("grassmap: blocks_layout returned nil")
            return nil
        end
        State.columns = Num(layout.columns)
        State.rows = Num(layout.rows)
        State.skyStep = Num(layout.skyStep)
        if State.skyStep == 0 then State.skyStep = -1 end
    end
    if State.columns < 1 then
        U.Log("grassmap: no layout yet")
        return nil
    end
    if not B.IsReady() then
        if not RegisterBlocks() then
-- ASCII 诊断（每 50 帧一条，别把日志刷满）
            local stamp = State.frames - (State.lastNotReadyLog or -100000)
            if stamp >= 50 or stamp < 0 then
                State.lastNotReadyLog = State.frames
                U.LogFile("grassmap: blocks not ready  biomes=" .. B.Count()
                    .. " specs=" .. #B.BlockSpecs()
                    .. " grassId0=" .. tostring(B.All()[1] and B.All()[1].grassId or -1))
            end
            return nil
        end
    end
-- 种子变了要重划群系（投票选出的种子必须先于分带生效）
    if State.bandSeed ~= genSeed then
        State.spans = {}
        State.biomeByCol = {}
        State.grassByCol = {}
    end
    if #State.spans == 0 then
        if not BuildBands() then
            U.Log("grassmap: build bands failed  columns=" .. State.columns)
            return nil
        end
        State.bandSeed = genSeed
        if type(MCFBiomes.Natural) == "table"
            and type(MCFBiomes.Natural.Prepare) == "function" then
            MCFBiomes.Natural.Prepare()
        end
        U.LogBoth("biome bands: spans " .. tostring(#State.spans) .. " band X " .. tostring(State.bandFrom) .. ".." .. tostring(State.bandTo) .. " columns " .. tostring(State.columns) .. " seed " .. tostring(State.seed), L"[MCF] 群系分带: 片段 ", #State.spans,
            L" 群系区 X ", State.bandFrom, L"..", State.bandTo,
            L" 列 ", tostring(State.columns),
            L" 种子 ", tostring(State.seed),
            L"/", tostring(State.seedText or ""))
    end
    local spans = GrassSpans()
    U.Log("grassmap ok: default=" .. tostring(State.defaultGrassId)
        .. " bands=" .. #State.spans
        .. " spans=" .. #spans
        .. " bandX=" .. tostring(State.bandFrom) .. ".." .. tostring(State.bandTo)
        .. " columns=" .. tostring(State.columns)
        .. " seed=" .. tostring(State.seed))
    return {
        default = State.defaultGrassId,
        spans = spans,
    }
end
-- 框架放方块事件（_MCF/scripts/biome_bridge.lua 的 Bridge.NotifyBlockPlaced）
-- dim = 这次放置发生的维度（框架按放置时的视图维度传来）。
function mcf_biomes_block_placed(col, row, name, dim)
    if type(col) == "table" then
        local args = col
        col, row, name, dim = args[1], args[2], args[3], args[4]
    end
    if type(name) ~= "string" or name == "" then return false end
    dim = DimOf(dim)
    local colKey = ColKey(dim, col)
-- 远程/重放过来的方块落在了本端队列里某棵树苗的格子上（典型：别的端先长成了）：
-- 立刻作废本地那条树苗记录。不做的话重进端会一直等自己那条 due，
-- 等到了还会因为格子被原木占住而失败 8 次 —— 就是"树长得不同步"的另一半。
    if type(State.saplingAt) == "table" and State.saplingAt[colKey] == row
        and State.saplingByName[name] == nil then
        ForgetSapling(col, row, dim, "remote")
    end
-- 同步进来的树叶方块：记下来，等它的原木被挖掉时让它掉
    if type(State.leafByName) == "table" and State.leafByName[name] ~= nil then
        TrackLeaf(col, row, dim)
        return true
    end
    local def = State.saplingByName[name]
    if def == nil then return false end
-- 战局还没进入运行期（地形在铺）：交给运行期后的地表扫描兜底
    if State.phase ~= "runtime" then
        U.LogFile("block placed but not runtime yet: " .. name)
        return false
    end
    return QueueSapling(col, row, def, State.frames or 0, "place", dim)
end
-- 对外 API：用一个群系 spec 注册整套方块（草皮 / 树苗 / 原木 / 树叶）
local function RegisterBiomeCore(spec)
    if type(spec) ~= "table" then return false end
    if not B.Register(spec) then return false end
    local def = B.Get(spec.id)
    if def == nil then return false end
    local slots = { "grassSpec", "saplingSpec", "logSpec", "leavesSpec" }
    local keys = { "grassId", "saplingId", "logId", "leavesId" }
    local specs = {}
    local used = {}
    for i = 1, #slots do
        if type(def[slots[i]]) == "table" then
            specs[#specs + 1] = def[slots[i]]
            used[#used + 1] = keys[i]
        end
    end
    if #specs == 0 then return false end
    local ids = CallFramework("mcf_blocks_register", { specs })
-- 按顺序取 id；0 表示“框架没注册上”。最常见的原因是方块名已经注册过
-- （重复调用 / 模块自己先注册过），这时去框架的定义表里按名字把 id 找回来，
-- 不能把 0 写回 def —— 写回去会让 B.IsReady() 永远为假，
-- 草皮表就永远拿不到（加载界面卡在“创建地形”的根因之一）。
    local assigned = {}
    for i = 1, #specs do
        assigned[i] = 0
        if type(ids) == "table" then assigned[i] = Num(ids[i]) end
    end
    local needLookup = false
    for i = 1, #specs do
        if assigned[i] == 0 then needLookup = true break end
    end
    if needLookup then
        local defs = CallFramework("mcf_blocks_defs", {})
        if type(defs) == "table" then
            local byName = {}
            for i = 1, #defs do
                local d = defs[i]
                if type(d) == "table" and type(d.name) == "string" then
                    byName[d.name] = Num(d.id)
                end
            end
            for i = 1, #specs do
                if assigned[i] == 0 and type(specs[i].name) == "string" then
                    assigned[i] = byName[specs[i].name] or 0
                end
            end
        end
    end
    local missing = 0
    for i = 1, #specs do
        local id = assigned[i]
        if id == 0 then
            missing = missing + 1
        else
            def[used[i]] = id
        end
    end
-- 新群系必须出现在下一次分带里：把已经算好的分带作废，
-- 下一帧 grassmap 会按同一个种子重算（种子不变也要重算）。
    if missing < #specs then
        State.spans = {}
        State.bandSeed = nil
-- 新群系的树苗也可以被收养（玩家种下的那个 id 要能反查回群系）
        RebuildSaplingIndex()
    end
    U.LogBoth("biome added: " .. tostring(def.id) .. " blocks " .. tostring(#specs - missing) .. "/" .. tostring(#specs) .. " grass " .. tostring(def.grassId) .. " log " .. tostring(def.logId) .. " leaves " .. tostring(def.leavesId) .. " sapling " .. tostring(def.saplingId), L"[MCF] 已添加群系: ", tostring(def.id),
        L"  方块 ", tostring(#specs - missing), L"/", tostring(#specs),
        L"  草皮 ", tostring(def.grassId),
        L"  原木 ", tostring(def.logId),
        L"  树叶 ", tostring(def.leavesId),
        L"  树苗 ", tostring(def.saplingId))
    return missing == 0
end
-- 对外接口总览（跨模组只能用 CallScript 调本文件里的全局函数）
function mcf_biomes_register_biome(spec)
    return RegisterBiomeCore(spec)
end
-- 旧名字，框架侧和测试脚本还在用，保留
function mcf_biomes_register(spec)
    return RegisterBiomeCore(spec)
end
-- 这个模组提供的 API 版本（以后加字段时好判断）
function mcf_biomes_api_version()
    return 2
end
-- 查一个已注册群系的方块 id（别的模组想按群系摆方块时用）
function mcf_biomes_biome(id)
    if type(id) == "table" then id = id[1] end
    local def = B.Get(tostring(id))
    if def == nil then return nil end
    return {
        id = def.id,
        name = def.name,
        grassId = def.grassId or 0,
        saplingId = def.saplingId or 0,
        logId = def.logId or 0,
        leavesId = def.leavesId or 0,
    }
end
-- 调试 / 预览用：把某个群系的蓝图按 (col, row) 展开成方块格列表。
-- 返回 { { col, row, id, kind }, ... }；nil 表示这个群系没有蓝图。
-- 以后做"结构预览"或者设计新蓝图时，用它先看一眼摆出来是什么样。
function mcf_biomes_blueprint(id, col, row)
    if type(id) == "table" then id = id[1] end
    local def = B.Get(tostring(id))
    if def == nil then return nil end
    local baseCol = tonumber(col) or 0
    local baseRow = tonumber(row) or 0
    local seed = State.genSeed or State.seed
    local bp = PickBlueprint(def, baseCol, baseRow, seed)
    return StampBlueprint(bp, def, baseCol, baseRow, State.skyStep or -1, seed)
end
function mcf_biomes_count()
    return B.Count()
end
-- 方块 id 是否真的全部写回（1=就绪，0=没就绪）
-- 「框架定义表里能看到方块名」不等于「群系 def 已经拿到 id」，
-- B.IsReady() 才是准的；加载界面的群系注入进度用它。
function mcf_biomes_ready()
    if B.IsReady() then return 1 end
    return 0
end
-- 自然结构（村庄 / 房屋 / 矿井 / 传送门遗迹）是否已经铺完。
-- 框架靠它决定"能不能开始检查玩家出生点" —— 结构没铺完时
-- 地表还会变（草皮、树苗随后才放），此时算出来的出生点可能是空地。
-- 返回 1 = 已铺完（或本局不生成结构），0 = 还在铺。
function mcf_biomes_natural_done()
    if type(MCFBiomes.Natural) ~= "table" then return 1 end
    if type(MCFBiomes.Natural.Busy) ~= "function" then return 1 end
    if MCFBiomes.Natural.Busy() == true then return 0 end
    return 1
end
-- 还差几个方块 id 没写回（诊断用：正常应为 0）
function mcf_biomes_missing()
    local missing = 0
    for _, def in ipairs(B.order) do
        if def.grassId == 0 then missing = missing + 1 end
        if def.saplingId == 0 then missing = missing + 1 end
        if def.logId == 0 then missing = missing + 1 end
        if def.leavesId == 0 then missing = missing + 1 end
    end
    return missing
end
-- 补充接口：外部常问的只读查询
-- mcf_biomes_list() 全部群系 id 列表
-- mcf_biomes_id_at(col) 某一列属于哪个群系（群系分带结果）
-- mcf_biomes_band() 分带概况：段数 / 段宽范围 / 是否就绪
-- mcf_biomes_grass_of(col) 某一列该铺哪种草皮 id（0=未就绪）
-- 全部已注册群系的 id（顺序稳定，来自 B.order）
function mcf_biomes_list()
    local out = {}
    for i, def in ipairs(B.order) do out[i] = def.id end
    return out
end
-- 某一列属于哪个群系 id；群系还没分带时返回 nil
-- col 支持 number，也支持 { number }（CallScript 的数组包装）
function mcf_biomes_id_at(col)
    if type(col) == "table" then col = col[1] end
    col = tonumber(col)
    if col == nil then return nil end
    local def = State.biomeByCol and State.biomeByCol[col]
    if def == nil then return nil end
    return def.id
end
-- 分带概况：外部做小地图 / 诊断时用，避免多次跨模组调用
-- 真实字段：State.spans（每段 colFrom / count / biome）、State.bandFrom / bandTo
function mcf_biomes_band()
    local spans = State.spans
    local n = (type(spans) == "table") and #spans or 0
    if n == 0 then return { ok = false, ready = 0, count = 0 } end
    local segs = {}
    for i = 1, n do
        local s = spans[i]
        if s ~= nil then
            segs[#segs + 1] = {
                colFrom = s.colFrom,
                count = s.count,
                biome = (s.biome ~= nil) and s.biome.id or nil,
            }
        end
    end
    return {
        ok = true,
        ready = mcf_biomes_ready(),
        count = n,
        fromCol = State.bandFrom,
        toCol = State.bandTo,
        seed = State.bandSeed or State.genSeed,
        segments = segs,
    }
end
-- 某一列该铺的草皮方块 id，没就绪返回 0
function mcf_biomes_grass_of(col)
    if type(col) == "table" then col = col[1] end
    col = tonumber(col)
    if col == nil then return 0 end
    return tonumber(State.grassByCol and State.grassByCol[col]) or 0
end
-- 游戏模式闸门：Editor 里整套脚本停摆（不初始化 / 不更新 / 不渲染 / 不吃键）
-- Skirmish / Sandbox、或多人局装了调试解锁模组时，调试快捷键才可用。
local MCF_MODE_DISABLED = nil
local function MCFCurrentMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
local function MCFScriptDisabled()
    if MCF_MODE_DISABLED == nil then
        MCF_MODE_DISABLED = (MCFCurrentMode() == "Editor")
    end
    return MCF_MODE_DISABLED == true
end
-- 0.4.0 之前的树苗/树/叶记录没有 world_index（dim）。旧记录无法判断属于
-- 哪个维度，继续沿用会把主世界的树叶在下界删掉、或把下界树苗种回主世界。
-- 载入旧存档时只清这些"生长记录"，草皮 / 分带 / 地表缓存保留并会自动重扫。
local STATE_VERSION = "0.4.0"
local function MigrateState(st)
    if type(st) ~= "table" then return st end
    if tostring(st.version or "") == STATE_VERSION then return st end
    st.saplings = {}
    st.saplingCool = {}
    st.saplingSet = {}
    st.saplingAt = {}
    st.saplingDone = {}
    st.trees = {}
    st.orphanTrees = {}
    st.leafList = {}
    st.leafSet = {}
    st.leafCursor = 1
    st.lastLeafCheck = 0
    st.version = STATE_VERSION
    U.Log("state migrated to " .. STATE_VERSION .. ": growth records cleared (no dim in old data)")
    return st
end
function MCFBiomes.Load(gameStart)  -- 只登记本机运行态，共同数据留到首帧读取
    MCF_MODE_DISABLED = nil
    rejoinRegister = nil
    bootPending = true
end
local function UseState(st)  -- 用存档状态接管本机 State
    State = MigrateState(st)
    MCFBiomes.State = State
    State.lastPhysicsFrame = nil
    return State
end
-- 本局世界序号：换局 +1，用来区分"同一局重进"和"新的一局"
local function WorldSerialNow()
    local ret = CallFramework("mcf_api_GetWorldSerial", {})
    return math.floor(tonumber(ret) or 0)
end
-- 结构计划与已铺方块都在存档里：只补完成标志，绝不重建计划
-- settled / serial：这份"跳过"标记只对当前这一局有效，换局后必须失效并重排
local function MarkNaturalSettled()
    if type(State.natural) ~= "table" then
        State.natural = { plan = {}, cursor = 1, legacy = true }
    end
    State.natural.started = true
    State.natural.done = true
    State.natural.busy = false
    State.natural.settled = true
    State.natural.serial = WorldSerialNow()
end
-- 本局是否已经"真的计划过结构"：有计划的按完成处理，换局才重排
local function NaturalPlanned(nat)
    if type(nat) ~= "table" then return false end
    if type(nat.plan) == "table" and #nat.plan > 0 then return true end
    return (tonumber(nat.placed) or 0) > 0
end
-- 无存档却已是重进：世界早跑过一段时间，不补生成结构。
-- ★ 判据**不再是帧号**（同步规范 §5.2 / §7.7）：帧号是本机发散值，中途加入的
--   客户端首个物理帧可能是 0/1，全新一局也可能是 2。改问框架的本局标记
--   （CallFramework("mcf_battle_state")）：框架还没给出结论就保持 bootPending，
--   下一物理帧再来问 —— 绝不自己猜，猜错一次就是"整片树林铺到已有世界上"。
local battleProbeTries = 0
local function BattleExisting()
    battleProbeTries = battleProbeTries + 1
    local st = CallFramework("mcf_battle_state", {})
    if type(st) == "table" and st.settled == true then
        return st.fresh ~= true, true
    end
-- 框架迟迟不给结论（子模组单独装载 / 框架被禁用）：超预算后按"已有世界"处理
    if battleProbeTries > 100 then
        U.Log("battle state probe timed out, assuming existing world")
        return true, true
    end
    return false, false
end
-- 首个物理帧：data 此时才可用，据此判定新局 / 重进
function MCFBiomes.Boot(frame)
    if bootPending ~= true then return false end
    if MCFScriptDisabled() then return false end
-- 先问框架要本局身份：拿不到结论就**不写任何 data**，下一帧重来
    local existing, settled = BattleExisting()
    if settled ~= true then return false end
    bootPending = false
    battleProbeTries = 0
    if type(data) ~= "table" then data = {} end
    if type(data.mcfBiomes) == "table" then
        UseState(data.mcfBiomes)
-- 结构进度：只有"老档完全没有记录"才当作已铺完；记录还在但计划没开始的要让它继续排
        local nat = State.natural
        if type(nat) ~= "table" then
            MarkNaturalSettled()
        else
            local planned = NaturalPlanned(nat)
            local armed = false
-- ① 旧的强制完成标记：没有计划、没有落地、也没记住地形世代 —— 本局其实一颗结构都没铺
            if nat.settled ~= true and nat.started == true
                and not planned and nat.genSeed == nil then
                armed = true
            end
-- ② 跳过标记属于上一局（世界序号已变）：本局地形里没有结构，必须重排
            if nat.settled == true then
                local savedSerial = tonumber(nat.serial) or 0
                local serialNow = WorldSerialNow()
                if savedSerial > 0 and serialNow > 0 and savedSerial ~= serialNow then
                    armed = true
                end
            end
            if armed then
-- 起床战争按需求本来就不长结构：直接记成已铺完，免得白排一遍计划
                local gm = CallFramework("mcf_api_GameMode", {})
                if type(gm) == "table" and gm.mode == "bedwars" then
                    MarkNaturalSettled()
                else
                    State.natural = {
                        started = false, done = false, plan = {}, cursor = 1,
                        busy = false, placed = 0, cells = 0, chests = 0,
                    }
                    U.LogBoth("natural plan re-armed for this world (settled without placing)",
                        L"[MCF] 本局结构需要重新规划")
                end
            end
        end
        if RegisterBlocks() then
            rejoinRegister = nil
        else
            rejoinRegister = { tries = 0, lastTry = -1000 }  -- 本机重试状态：已试次数 / 上次尝试帧
            U.Log("rejoin register failed, will retry")
        end
        return true
    end
    data.mcfBiomes = State
    State.frames = 0
    State.lastPhysicsFrame = nil
    State.phase = "register"
    State.failures = 0
    State.lastTry = -1000
    State.scanCol = 0
    State.lastScan = 0
    State.grassCol = 0
    State.lastGrass = 0
    State.lastRespawn = 0
    State.lastGrowCheck = 0
    State.saplings = {}
    State.saplingCool = {}
    State.saplingSet = {}
    State.saplingAt = {}
    State.saplingDone = {}
    State.trees = {}
    State.leafCursor = 1
    State.lastLeafCheck = 0
    State.dirtDue = {}
    State.lastNotReadyLog = nil
    State.spans = {}
    State.bandSeed = nil
    State.seedInt = 0
    State.seedText = ""
    State.genSeed = nil
    State.genSeedFrom = nil
    State.bandFrom = 0
    State.bandTo = -1
    State.biomeByCol = {}
    State.grassByCol = {}
    State.surface = {}
    State.surfaceType = {}
    State.natural = {
        started = false, done = false, plan = {}, cursor = 1,
        busy = false, placed = 0, cells = 0, chests = 0,
    }
-- 无存档但框架说"已有对局"：本模块这一局从没跑过，世界里不可能有它铺的结构。
-- 不跳过：地形树林由框架负责，结构照常按本局地形规划（生成种子不变，重排结果一致）。
    if existing == true then
        U.LogBoth("world already running without biome save: natural plan starts empty",
            L"[MCF] 已有对局且无群系存档：结构从零开始规划")
    end
    U.LogBoth("biome module " .. tostring(State.version) .. " loaded", L"[MCF] 群系模块 ", State.version, L" 已加载")
-- ASCII 构建标记：log.txt 里能直接确认这一局加载的是不是新脚本
-- （LogW 在本版本不可用，中文那行不会出现在日志里）
    U.Log("module load build=v42-2026-12-04-natural-rearm")
    return true
end
function MCFBiomes.OnRestart()  -- 新战局清掉本局存档，下一物理帧按新局重读
    bootPending = true
    battleProbeTries = 0
    if type(data) == "table" then data.mcfBiomes = nil end
end
function MCFBiomes.Update(frame)
    if MCFScriptDisabled() then return end
    if type(frame) ~= "number" then return end
    if bootPending == true then MCFBiomes.Boot(frame) end
    if State.lastPhysicsFrame == frame then return end
    State.lastPhysicsFrame = frame
    State.frames = frame
-- F3/G2: 重进注册重试：每 RETRY_FRAMES 帧试一次，成功（或到预算）清标记。
-- 放在 phase 状态机之前，任何 phase 下都要能补注册；成功后 RebuildSaplingIndex
-- 会重建树叶/原木反查表，重进端同步来的 biomes_*_leaves 就能被认领。
    if rejoinRegister ~= nil then
        if frame - rejoinRegister.lastTry >= RETRY_FRAMES then
            rejoinRegister.lastTry = frame
            rejoinRegister.tries = rejoinRegister.tries + 1
            if RegisterBlocks() then
                U.LogBoth("biome blocks registered on rejoin retry (tries="
                    .. tostring(rejoinRegister.tries) .. ")",
                    L"[MCF] 重进补注册成功（第 ", rejoinRegister.tries, L" 次尝试）")
                rejoinRegister = nil
            elseif rejoinRegister.tries >= REJOIN_REGISTER_MAX then
                U.LogBoth("biome rejoin register gave up after "
                    .. tostring(rejoinRegister.tries) .. " tries",
                    L"[MCF] 重进补注册放弃（已试 ", rejoinRegister.tries, L" 次）")
                rejoinRegister = nil
            end
        end
    end
    if State.phase == "register" then
        if frame - State.lastTry < RETRY_FRAMES then return end
        State.lastTry = frame
        if RegisterBlocks() then
            State.phase = "layout"
        else
            State.failures = State.failures + 1
            if State.failures == MAX_FAILURES then
                U.LogBoth("biome blocks could not be registered, giving up", L"[MCF] 群系方块注册不上，放弃")
            end
        end
        return
    end
    if State.phase == "layout" then
        if frame - State.lastTry < RETRY_FRAMES then return end
        State.lastTry = frame
        local layout = CallFramework("mcf_blocks_layout", {})
        if type(layout) == "table" and Num(layout.columns) > 0 then
            State.columns = Num(layout.columns)
            State.rows = Num(layout.rows)
            State.skyStep = Num(layout.skyStep)
            if State.skyStep == 0 then State.skyStep = -1 end
            if #State.spans == 0 and not BuildBands() then return end
            if #State.spans > 0 then
                State.phase = "waitgen"
                U.LogBoth("grid layout: cols " .. tostring(State.columns) .. " rows " .. tostring(State.rows) .. " spans " .. tostring(#State.spans) .. " band X " .. tostring(State.bandFrom) .. ".." .. tostring(State.bandTo), L"[MCF] 网格布局: 列 ", State.columns,
                    L" 行 ", State.rows,
                    L" 分带 ", #State.spans,
                    L" 群系区 X ", State.bandFrom, L"..", State.bandTo)
            end
        end
        return
    end
    if State.phase == "waitgen" then
        if frame - State.lastTry < RETRY_FRAMES then return end
        State.lastTry = frame
-- 群系模块只服务主世界地形：按 BIOME_DIM 问状态，重进端站在下界也能正常开跑
        local status = CallFramework("mcf_blocks_status", { BIOME_DIM })
        local done = (type(status) == "table" and status.done == true)
        if not done then
            local ready = CallFramework("mcf_api_IsWorldReady", {})
            if type(ready) == "table" and ready.ok == true
                and Num(ready.ready) == 1 then
                done = true
                U.Log("biomes: blocks_status not done, world ready -> runtime")
            end
        end
        if done then
            State.phase = "runtime"
            State.scanCol = 0
            U.LogBoth("framework terrain generation done, biomes start running", L"[MCF] 框架地形生成完成，群系开始运行")
        end
        return
    end
    if State.columns < 1 then return end
    -- 需求：起床战争里禁用树苗与树木的自然生成（空岛是战斗场地，不该长树）。
    -- 本模组是另一个脚本、读不到框架的 data，所以按"每隔一段时间问一次模式"来判定，
    -- 避免每帧都跨脚本调用。
    local mode = CurrentGameMode(frame)
-- 自然结构先铺：它会把地表结构的列占住，树苗/树随后就不会长进去
    if type(MCFBiomes.Natural) == "table"
        and type(MCFBiomes.Natural.Update) == "function" then
        MCFBiomes.Natural.Update(frame, mode)
    end
    local naturalBusy = type(MCFBiomes.Natural) == "table"
        and type(MCFBiomes.Natural.Busy) == "function"
        and MCFBiomes.Natural.Busy() == true
-- 自然结构没铺完前不动地表 / 不种树，避免结构被草皮或树苗覆盖
    if not naturalBusy then
        ScanSurface(frame)
        TickGrass(frame)
    end
    if mode ~= "bedwars" and not naturalBusy then
        TickSaplingSpawn(frame)
        TickGrow(frame)
    end
    TickLeaves(frame)
    TickOrphanLeaves(frame)
end
function MCFBiomes.OnUpdate(timeDelta)
    if MCFScriptDisabled() then return end
end
function MCFBiomes.OnDraw()
    if MCFScriptDisabled() then return end
end
function MCFBiomes.Cleanup()  -- 离开仅解除本机运行入口 不清理共同生长存档
    MCF_MODE_DISABLED = nil
end
