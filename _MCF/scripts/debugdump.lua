--  grid/debugdump.lua —— 全图方块 ASCII 快照（Ctrl+P 输出到日志）
Grid.DebugDump = Grid.DebugDump or {}
local DebugDump = Grid.DebugDump
local Util = Grid.Utils
local GridGrid = Grid.Grid
-- 触发键（配合 Ctrl；引擎把修饰键单独送进来，见 OnKey 的 "left control"）
DebugDump.Key = "p"
-- 一次快照最多输出多少行（防止超大图把日志刷爆）
DebugDump.MaxRows = 200
-- 一次快照最多输出多少列
DebugDump.MaxCols = 400
-- 同一帧/相邻帧的去重，避免 Ctrl+P 被两个模组各转发一次时重复几百行
DebugDump.lastDumpFrame = -1000
--  符号
-- 这一格该画什么字符
--  基岩 -> '='；石头 -> 'o'；矿石 -> '#'；水 -> '-'；岩浆 -> '^'；
--  其他实体 -> '*'；空气 -> ' '
-- ★ 液体必须排在 bedrock/ore 之后、stone 之前判：水和岩浆都是 solid=false，
--   既不属于"岩体"也不属于"矿"，混进 '*' 里就看不出地形里哪里有液池。
-- ★★ 下界 / 末地矿必须按名字兜底：Ore.isOreId 只登记主世界那 9 种矿
--   （coal/copper/iron/gold/redstone/lapis/diamond/emerald/debris），
--   下界的 nether_quartz_ore / nether_gold_ore 完全不在表里，
--   于是它们在地图快照里被画成 '*'（other）、统计也不算进 ore ——
--   实机 dump 里 ore=3 就是这么来的，看起来"矿几乎没有"，
--   其实矿一直都在，只是这个调试工具自己没认出来。
local EXTRA_ORES = {
    nether_quartz_ore = true,
    nether_gold_ore = true,
    ancient_debris = true,
    gilded_blackstone = true,
}
local extraOreCache = {}
local function IsExtraOre(blockType, def)
    local cached = extraOreCache[blockType]
    if cached ~= nil then return cached == true end
    local hit = false
    if def ~= nil and type(def.name) == "string" and EXTRA_ORES[def.name] == true then
        hit = true
    end
    extraOreCache[blockType] = hit
    return hit
end
local function SymbolAt(blockType)
    if blockType == nil or blockType == 0 then return " " end
-- Blocks 表还没建起来时不去碰它：这是个调试工具，宁可直接报空气也不能抛错
    if type(Blocks) ~= "table" or type(Blocks.byId) ~= "table" then return "*" end
    local def = Blocks.byId[blockType]
    if def == nil then return "*" end
-- 基岩单独标出来，方便核对底层厚度/参差边缘
    if def.name == "bedrock" then return "=" end
-- 矿石优先判断：矿在登记表里带 isOreId 标记（Ore 没载入时跳过这一项）
    if type(Ore) == "table" and type(Ore.isOreId) == "table"
        and Ore.isOreId[blockType] == true then
        return "#"
    end
-- 下界 / 末地矿：不在 Ore.isOreId 里，按方块名兜底
    if IsExtraOre(blockType, def) then return "#" end
-- 液体：静态源块和流动变体都带 liquid 字段（water/lava），比按名字匹配稳
    local liquid = def.liquid
    if liquid == "water" then return "-" end
    if liquid == "lava" then return "^" end
    if def.name == "stone" then return "o" end
    return "*"
end
--  快照
-- 把整张图拼成 { "行字符串", ... }，索引 1 是最上面那一行
--  返回 lines, cols, rows, counts, rowNumbers；网格没就绪时返回 nil
function DebugDump.Build()
    if not GridGrid.IsReady() then return nil end
    local cols = math.min(math.floor(GridGrid.columns), DebugDump.MaxCols)
    local rows = math.min(math.floor(GridGrid.rows), DebugDump.MaxRows)
    if cols < 1 or rows < 1 then return nil end
-- 天空在哪一头：和 terrain 模块同一套约定（skyStep > 0 = 行号大的那头是天空）。
--  蓝图是"从上往下"写的，所以天空一律排在最上面，不然地图会上下颠倒。
    local skyStep = -1
    if Terrain ~= nil and Terrain.Sample ~= nil then
        local v = Terrain.Sample.skyStep
        if Util.IsFinite(v) and v ~= 0 then skyStep = v end
    end
-- 先把整张图读进一张按行组织的缓冲，再逐行拼字符串。
--  直接对每行做字符串累加会产生 O(n²) 的中间串，200 列也会明显卡。
    local lines = {}
    local rowNumbers = {}
    for i = 0, rows - 1 do
-- 输出顺序 i（0 = 最上面）换算成地图行号
        local r
        if skyStep > 0 then
-- 天空在行号大的一头：最上面那行是 rows-1，往下递减
            r = rows - 1 - i
        else
            r = i
        end
        rowNumbers[i + 1] = r
        local line = {}
        for c = 0, cols - 1 do
            line[c + 1] = SymbolAt(Blocks.At(c, r))
        end
        lines[i + 1] = table.concat(line)
    end
-- 统计，日志头里要带上，方便一眼核对
    local counts = { stone = 0, ore = 0, bedrock = 0, other = 0, empty = 0, water = 0, lava = 0 }
    for r = 1, rows do
        local line = lines[r]
        for i = 1, #line do
            local ch = line:sub(i, i)
            if ch == "o" then counts.stone = counts.stone + 1
            elseif ch == "#" then counts.ore = counts.ore + 1
            elseif ch == "=" then counts.bedrock = counts.bedrock + 1
            elseif ch == "-" then counts.water = counts.water + 1
            elseif ch == "^" then counts.lava = counts.lava + 1
            elseif ch == "*" then counts.other = counts.other + 1
            else counts.empty = counts.empty + 1 end
        end
    end
    return lines, cols, rows, counts, rowNumbers
end
-- 维度名：优先用 def.key（ASCII，如 overworld/nether/end）——
--   name 是中文字面量，经日志出口会变成 "??"，对着日志根本认不出来。
--   两者都拿不到时才退化成 "dim<index>"。
function DebugDump.DimLabel(index)
    if type(Dim) ~= "table" then return "dim" .. tostring(index) end
    local def = nil
    if type(Dim.DefByIndex) == "function" then
        local ok, value = MCF_Invoke(Dim.DefByIndex, index)
        if ok and type(value) == "table" then def = value end
    end
    if type(def) == "table" then
        if type(def.key) == "string" and def.key ~= "" then return def.key end
        if type(def.name) == "string" and def.name ~= "" then
-- 名字是纯 ASCII 才用（英文环境）；带中文就退回 key/索引，免得打出一堆问号
            if string.find(def.name, "[^\32-\126]") == nil then return def.name end
        end
    end
    return "dim" .. tostring(index)
end
--  维度信息
-- 当前视图维度 + 它的名字 + 该维度的实心格总数
--  为什么单独做一个函数：Blocks.At / Blocks.Total 读的都是"当前视图维度"
--  （Blocks.viewDim），所以快照本来就是某一维度的；日志里不写清楚是第几维，
--  拿到一份 83x50 的字符画根本没法判断它属于主世界还是下界。
--  返回值一律英文：日志出口只吃 ANSI，中文会变 '?'。
function DebugDump.DimInfo()
    local dim = 0
    if type(Blocks) == "table" then
        local v = tonumber(Blocks.viewDim)
        if v ~= nil then dim = math.floor(v) end
    end
    local name = DebugDump.DimLabel(dim)
-- 实心格总数：优先 TotalOf(dim)（不动视图取任意维度），拿不到再用 Total()
    local blocks = 0
    if type(Blocks) == "table" then
        if type(Blocks.TotalOf) == "function" then
            local ok, total = MCF_Invoke(Blocks.TotalOf, dim)
            if ok and type(total) == "number" then blocks = math.floor(total) end
        elseif type(Blocks.Total) == "function" then
            local ok, total = MCF_Invoke(Blocks.Total)
            if ok and type(total) == "number" then blocks = math.floor(total) end
        end
    end
-- 维度总数与全部维度索引，方便核对"这台机器到底注册了几维"
    local dimCount = 0
    local dimList = ""
    if type(Dim) == "table" and type(Dim.Count) == "function" then
        local ok, count = MCF_Invoke(Dim.Count)
        if ok and type(count) == "number" then dimCount = math.floor(count) end
    end
    if type(Blocks) == "table" and type(Blocks.DimList) == "function" then
        local ok, list = MCF_Invoke(Blocks.DimList)
        if ok and type(list) == "table" then
            local parts = {}
            local i
            for i = 1, #list do parts[#parts + 1] = tostring(list[i]) end
            dimList = table.concat(parts, ",")
        end
    end
    return dim, name, blocks, dimCount, dimList
end
--  输出
-- 写一行到 log.txt
--  优先 LogFile：它只进文件、不刷控制台，几百行地图不会把屏幕糊死；
--  引擎没有这个接口时退回 LogToFile / Log。
--  两种接口都只吃 ANSI，中文会变 '?'，所以这里一律输出英文。
-- ★ 返回值现在有意义：Utils.LogFile 会在框架出口失败时返回 false，
--   这里必须继续往下一级退，否则整份快照会静默消失（历史 bug：
--   Ctrl+P 按了没反应、日志里一行都没有）。
local function WriteLine(text)
-- 走框架的双语出口（只写文件，不刷控制台）
    if type(Util.LogFile) == "function" then
        local ok, written = MCF_Invoke(Util.LogFile, text)
        if ok and written == true then return true end
    end
    if type(LogToFile) == "function" then
        local ok, ret = MCF_Invoke(LogToFile, Util.PREFIX .. text)
        return ok and ret ~= false
    end
    if type(Log) == "function" then
        local ok, ret = MCF_Invoke(Log, Util.PREFIX .. text)
        return ok and ret ~= false
    end
    return false
end
-- 把快照写进日志。返回是否成功
function DebugDump.Dump()
    local frame = tonumber(Util.frame) or 0
    if frame - (DebugDump.lastDumpFrame or -1000) < 5 then return false end
    DebugDump.lastDumpFrame = frame
-- 给控制台/日志一个立刻可见的回执；地图正文仍只进 log.txt，避免刷屏。
    Util.LogForce("debugdump: Ctrl+P pressed, writing block map to log")
    local lines, cols, rows, counts, rowNumbers = DebugDump.Build()
-- 维度信息每次都算：即使 Build 失败也要把"当前在哪一维"写进日志，
-- 否则玩家报"Ctrl+P 没反应"时完全无法判断当时在哪个维度。
    local dimIndex, dimName, dimBlocks, dimTotal, dimList = DebugDump.DimInfo()
    if lines == nil then
        WriteLine(string.format(
            "debugdump: grid not ready, nothing dumped  dim=%d (%s) blocks=%d dims=%d[%s]",
            dimIndex, dimName, dimBlocks, dimTotal, dimList))
-- 网格没就绪是唯一的"真失败"：用 force 出口再补一条，保证日志里一定留痕
        Util.LogForce(string.format(
            "debugdump: nothing dumped, grid not ready (dim=%d %s)", dimIndex, dimName))
        return false
    end
-- 表头第一行写清维度：同一份字符画在主世界和下界里意思完全不同
    WriteLine(string.format(
        "===== BLOCK MAP DUMP  dim=%d (%s) blocks=%d dims=%d[%s] =====",
        dimIndex, dimName, dimBlocks, dimTotal, dimList))
    WriteLine(string.format(
        "===== map  cols=%d rows=%d  o=stone #=ore ==bedrock -=water ^=lava *=other blank=air =====",
        cols, rows))
    WriteLine(string.format(
        "===== counts  stone=%d ore=%d bedrock=%d water=%d lava=%d other=%d air=%d =====",
        counts.stone, counts.ore, counts.bedrock, counts.water, counts.lava,
        counts.other, counts.empty))
-- 大图会被 MaxRows/MaxCols 截断，必须写清楚，否则看到的是半张图还以为对了
    local fullRows = math.floor(GridGrid.rows)
    local fullCols = math.floor(GridGrid.columns)
    if rows < fullRows or cols < fullCols then
        WriteLine(string.format(
            "===== TRUNCATED  map is %dx%d, only %dx%d dumped (see MaxRows/MaxCols) =====",
            fullCols, fullRows, cols, rows))
    end
    local lost = 0
-- 群系分布：每列一个字母（c 绯红 / w 诡异 / s 灵魂沙 / b 玄武岩 / n 荒野）
-- 只有声明了 biomes 的维度才打印，方便按列核对群系分带与地貌参数
    do
        local def = (type(Dim) == "table" and type(Dim.DefByIndex) == "function")
            and Dim.DefByIndex(dimIndex) or nil
        local terrain = (type(def) == "table") and def.terrain or nil
        if type(terrain) == "table" and type(terrain.biomes) == "table"
            and Dim.Gen ~= nil and type(Dim.Gen.BiomeAt) == "function" then
            local letters = {}
            local c
            for c = 0, cols - 1 do
                local biome = Dim.Gen.BiomeAt(terrain, c, fullCols)
                local letter = "?"
                if type(biome) == "table" and type(biome.key) == "string" then
                    letter = string.sub(biome.key, 1, 1)
                end
                letters[#letters + 1] = letter
            end
            WriteLine("===== biomes " .. table.concat(letters) .. " =====")
        end
    end
    for i = 1, rows do
-- 行首补一个行号，方便在日志里定位/回帖引用
        local ok = WriteLine(string.format("MAP %3d |%s|", rowNumbers[i], lines[i]))
        if ok ~= true then lost = lost + 1 end
    end
    WriteLine(string.format(
        "===== END BLOCK MAP DUMP  (%d lines) =====", rows))
-- 收尾回执：走 force 出口（控制台 + 文件都试），确认"这次真的写了多少行"。
-- 一条都没写进去就明确报失败，而不是安静地返回 true。
    if lost > 0 then
        Util.LogForce(string.format(
            "debugdump: %d/%d map lines could not be written to log (dim=%d %s)",
            lost, rows, dimIndex, dimName))
        return false
    end
    Util.LogForce(string.format(
        "debugdump: block map written, %d lines, dim=%d (%s)", rows, dimIndex, dimName))
    return true
end
--  按键状态
--  Forts 的 OnKey 把修饰键当成独立按键送进来（"left control" / "right control"），
--  不像常见的 keydown 事件那样带 ctrlKey 标记。所以要自己记按下/松开，
--  收到 'p' 的按下事件时再看 Ctrl 是不是正按着。
DebugDump.ctrlDown = false
-- 修饰键是不是 Ctrl（左右都算）
function DebugDump.IsCtrlKey(key)
    return key == "left control" or key == "right control"
end
-- 记录修饰键状态；返回 true = 这个键被消费了
function DebugDump.TrackModifier(key, down)
    if DebugDump.IsCtrlKey(key) then
        DebugDump.ctrlDown = down == true
        return true
    end
    return false
end
-- 处理一次按键；命中 Ctrl+P 返回 true
function DebugDump.OnKey(key, down)
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.TrackModifiers) == "function" then
        KB.TrackModifiers(key, down)
    end
    if DebugDump.TrackModifier(key, down) then
-- 修饰键本身不吞掉：别的功能（比如原版快捷键）可能也要看它
        return false
    end
-- 绑定表优先：改了键就按改过的组合触发（fireOn 固定为按下沿）
    if KB ~= nil and type(KB.Match) == "function" then
        if not KB.Match("dump", key, down) then return false end
        WriteLine("debugdump: dump key pressed, dumping block map")
        DebugDump.Dump()
        return true
    end
    if key ~= DebugDump.Key then return false end
-- 只在按下的那一下触发，松开会再来一次同样的 key
    if down ~= true then return false end
    if not DebugDump.ctrlDown then return false end
    WriteLine("debugdump: Ctrl+P pressed, dumping block map")
    DebugDump.Dump()
    return true
end
-- 重置（换局时清掉按键状态，免得 Ctrl 卡在按下）
function DebugDump.Reset()
    DebugDump.ctrlDown = false
    DebugDump.lastDumpFrame = -1000
end
