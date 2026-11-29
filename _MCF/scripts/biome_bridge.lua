-- grid/biome_bridge.lua —— 框架 <-> 群系模组（_MCF_biomes）的桥
Grid.BiomeBridge = {}
local Bridge = Grid.BiomeBridge
local Util = Grid.Utils
-- 注意：这个文件在 terrain/sample.lua 之前被 dofile，加载时 Terrain.Sample 还不存在，
-- 所以不能在这里 local 一份缓存，用到的时候现取。
local function TerrainSample()
    return Terrain and Terrain.Sample or nil
end
-- 群系模组的根脚本（引擎注册的 id 是小写）
Bridge.MODULE_SCRIPT = MCF_Target("_mcf_biomes")
function Bridge.ModuleScript()
    if Bridge.MODULE_SCRIPT == nil then
        Bridge.MODULE_SCRIPT = MCF_Target("_mcf_biomes")
    end
    return Bridge.MODULE_SCRIPT
end
-- 草皮表是否已经拿到（每局 OnLoad 清一次）
Bridge.grassReady = false
Bridge.grassRequested = false
Bridge.appliedSeed = nil  -- 当前草皮表/分带是按哪颗种子算的（重进时种子变了要重算）
Bridge.lastError = nil
-- 群系模组装没装：nil = 还不知道（继续探），true = 在，false = 不在。
-- 框架在铺地表之前要根据它决定"等草皮表"还是"直接用土当地表"。
Bridge.modulePresent = nil
Bridge.probeTries = 0
Bridge.PROBE_TRIES = 120
-- 诊断快照（加载界面 / 日志用）：最近一次草皮表的原始返回长什么样
Bridge.lastResultType = "nil"
Bridge.lastDefault = 0
Bridge.lastSpans = 0
Bridge.lastColumns = 0
Bridge.lastCount = 0
Bridge.lastDiag = ""
-- 一行 ASCII 诊断（Log 只吃 ASCII，不能塞中文）
function Bridge.DiagText()
    local present = "nil"
    if Bridge.modulePresent == true then present = "1"
    elseif Bridge.modulePresent == false then present = "0" end
    return "present=" .. present
        .. " ready=" .. (Bridge.grassReady and "1" or "0")
        .. " result=" .. tostring(Bridge.lastResultType)
        .. " default=" .. tostring(Bridge.lastDefault)
        .. " spans=" .. tostring(Bridge.lastSpans)
        .. " columns=" .. tostring(Bridge.lastColumns)
        .. " cols=" .. tostring(Bridge.lastCount)
        .. " err=" .. tostring(Bridge.lastError)
end
-- 调群系模组的导出函数；参数必须是数组
local function CallModule(fnName, args)
    if type(MCF_CallScript) ~= "function" then return nil end
    if type(args) ~= "table" then args = {} end
    local script = Bridge.ModuleScript()
    if script == nil then return nil end
    local ok, result = MCF_Invoke(MCF_CallScript, script, -1, fnName, args, nil)
    if not ok then
        Bridge.lastError = tostring(result)
        return nil
    end
    return result
end
-- 群系模组在不在
-- 为什么要探：群系模组是独立的模组，玩家可能没装/没启用。
-- · 装了：铺地表前必须等它给出草皮表，否则地表会铺成土；
-- · 没装：不能傻等，直接按土铺。
-- 探的是模组根脚本里的 mcf_biomes_count（模块一定定义了它）：
-- 拿到数字 = 在；连续 PROBE_TRIES 次拿不到 = 不在；其余 = 还不知道。
function Bridge.Probe()
    if Bridge.modulePresent ~= nil then return Bridge.modulePresent end
    Bridge.probeTries = Bridge.probeTries + 1
-- 每次探之前让 MCF_Target 再看一眼：加载期定下的路径可能只是个兜底值
-- （那时群系模组还没加载完，探针打不通），这里每 16 次强制重探一次。
    if Bridge.probeTries > 1 and Bridge.probeTries % 16 == 0 then
        MCF_ForgetTarget("_mcf_biomes")
        Bridge.MODULE_SCRIPT = nil
    end
    local result = CallModule("mcf_biomes_count")
    if type(result) == "number" or type(result) == "table" then
        Bridge.modulePresent = true
        Util.LogBoth("biome module ready", L"[MCF] 群系模块已就绪")
        return true
    end
    if Bridge.probeTries >= Bridge.PROBE_TRIES then
        Bridge.modulePresent = false
        Util.LogBoth("biome module not found, surface filled with dirt", L"[MCF] 没找到群系模块，地表按土铺")
        return false
    end
    return nil
end
-- 草皮表
-- 群系模组返回：
-- { default = <方块 id>, spans = { { colFrom = 数字, count = 数字, id = 方块 id }, ... } }
-- 框架把它们摊成 Terrain.Sample.grassByCol[col] = id，铺方块时按列查。
-- 返回 true = 拿到了并写好了；false = 模块还没准备好（调用方下一帧重试）
function Bridge.RefreshGrass(seed)
    local wanted = tonumber(seed) or 0
    if Bridge.grassReady and Bridge.appliedSeed == wanted then return true end
    local result = CallModule("mcf_biomes_grassmap", { wanted })
    Bridge.lastResultType = type(result)
    if type(result) ~= "table" then return false end
    local default = tonumber(result.default) or 0
    local spans = result.spans
    Bridge.lastDefault = default
    Bridge.lastSpans = (type(spans) == "table") and #spans or -1
    if type(spans) ~= "table" then return false end
-- 整表替换：一局只写一次，别在旧表上叠加
    local byCol = {}
    local columns = Grid.Grid.columns or 0
    Bridge.lastColumns = columns
    local count = 0
    for i = 1, #spans do
        local span = spans[i]
        if type(span) == "table" then
            local colFrom = tonumber(span.colFrom) or tonumber(span[1])
            local width = tonumber(span.count) or tonumber(span[2])
            local id = tonumber(span.id) or tonumber(span[3]) or default
            if colFrom ~= nil and width ~= nil and id ~= nil and id ~= 0 then
                for col = colFrom, colFrom + width - 1 do
                    if col >= 0 and col < columns then
                        byCol[col] = id
                        count = count + 1
                    end
                end
            end
        end
    end
    Bridge.lastCount = count
-- 列数还是 0：网格没建好，这时候摊出来的表必然是空的，等下一帧再问
    if columns <= 0 then
        Bridge.lastDiag = "grid not ready"
        return false
    end
    if count == 0 and default == 0 then
        Bridge.lastDiag = "no columns and no default grass"
        return false
    end
    local sample = TerrainSample()
    if sample == nil then return false end
    sample.grassByCol = byCol
    sample.defaultGrassId = default
    Bridge.grassReady = true
    Bridge.appliedSeed = wanted
    Bridge.lastDiag = ""
-- 中文环境打中文行，其它语言打英文行（一条日志只出一行）
    Util.LogBoth("biome grass table ok: default=" .. default
        .. " cols=" .. count .. " spans=" .. #spans .. " columns=" .. columns,
        L"[MCF] 群系草皮表: 默认草皮 ", default,
        L" 覆盖列 ", count,
        L" 片段 ", #spans)
    return true
end
-- 新的一局：草皮表要重新拉
function Bridge.Reset()
    Bridge.grassReady = false
    Bridge.grassRequested = false
    Bridge.lastError = nil
    Bridge.modulePresent = nil
    Bridge.probeTries = 0
    Bridge.lastResultType = "nil"
    Bridge.lastDefault = 0
    Bridge.lastSpans = 0
    Bridge.lastColumns = 0
    Bridge.lastCount = 0
    Bridge.lastDiag = ""
-- 群系表可能被拓展模组改过（新群系是开局后才注册进来的），
-- 上一局的分带缓存必须作废，否则新群系永远进不了地图。
    Bridge.RequestRegrass()
    local sample = TerrainSample()
    if sample ~= nil then
        sample.grassByCol = {}
        sample.defaultGrassId = 0
    end
end
-- 让群系模块下一帧按当前种子重算分带。
-- 调用时机：群系模块报告自己新增了群系（mcf_biomes_register 成功）之后。
-- （群系模块自己也会作废分带，这里再显式要一次，保证框架这边不会用到旧表。）
function Bridge.RequestRegrass()
    Bridge.grassReady = false
    Bridge.appliedSeed = nil
    Bridge.lastDiag = ""
end
-- 群系注册（对外接口 mcf_register_biome 的实现）
-- spec 由调用方给出，例如：
-- { id = "oak", name = "Oak", grass = { sprite = "MCF_BIOME_OAK_GRASS" }, ... }
-- 这里的桥只负责转发，具体字段由群系模组解释。
function Bridge.RegisterBiome(spec)
    if type(spec) ~= "table" then return false end
    local result = CallModule("mcf_biomes_register", { spec })
    if result == true then
-- 新群系进了方块表，上一份草皮表就过期了（里面没有它的草皮）。
-- 作废后，4.5 步会重新向群系模块要一份带新群系的分带表。
        Bridge.RequestRegrass()
        Util.LogBoth("biome registered: " .. tostring(spec.id or spec.name or "?"), L"[MCF] 群系已注册: ", tostring(spec.id or spec.name or "?"))
        return true
    end
    Util.LogBoth("biome registration failed: " .. tostring(spec.id or spec.name or "?") .. " (" .. tostring(Bridge.lastError) .. ")", L"[MCF] 群系注册失败: ",
        tostring(spec.id or spec.name or "?"),
        L" (", tostring(Bridge.lastError), L")")
    return false
end
-- 当前注册了多少群系（诊断用；模块没就绪返回 0）
function Bridge.BiomeCount()
    local result = CallModule("mcf_biomes_count", {})
    if type(result) == "number" then return result end
    return 0
end
-- 自然结构（村庄 / 房屋 / 矿井 / 遗迹）是否已经铺完。
-- 框架在"检查玩家出生点"之前问它：结构没铺完时地表还会变，
-- 那时算出来的出生点可能落在半成品地面上。
-- 群系模组不在 / 问不到时一律当成"已完成"——不能因为别的模组没装就卡住开局。
function Bridge.NaturalDone()
    local result = CallModule("mcf_biomes_natural_done", {})
    if type(result) == "number" then return result == 1 end
    return true
end
-- 放方块通知：把「玩家种下的树苗」告诉群系模组
-- dim = 这次放置发生的维度（调用方都在 WithViewDim / 本机视图上下文里，
-- 传 Blocks.viewDim 即可）。群系模组按这个维度决定树苗长大时写哪张方块表。
function Bridge.NotifyBlockPlaced(col, row, name, dim)
    if col == nil or row == nil then return false end
    if type(name) ~= "string" or name == "" then return false end
    local def = Blocks.Find(name)
    if def == nil then return false end
    local cat = def.category
    if def.sapling ~= true and cat ~= "log" and cat ~= "leaves" then
        return false
    end
    if type(MCF_CallScript) ~= "function" then return false end
    local script = Bridge.ModuleScript()
    if script == nil then return false end
    local ok, err = MCF_Invoke(MCF_CallScript, script, -1,
        "mcf_biomes_block_placed", { col, row, name, math.floor(tonumber(dim) or 0) }, nil)
    if not ok then
        Bridge.lastError = tostring(err)
        return false
    end
    return true
end
