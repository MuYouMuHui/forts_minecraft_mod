-- [[MCF_nether]] 下界维度内容模组入口：只向 _MCF 注册声明，方块存储 / 渲染 / 同步全归框架。
dofile("scripts/forts.lua")
-- 路径层：模组内文件路径与跨模组脚本定位的唯一入口（与 _MCF 的 sid.lua 逐字一致）
dofile(path .. "/sid.lua")
local SID = MCF_SID
-- 日志：优先写 log.txt；编辑器 / 离线环境没有日志接口时静默，绝不抛错
local function Diag(text)
    local line = "[MCF.Nether] " .. tostring(text)
    if type(LogToFile) == "function" then
        pcall(LogToFile, line)
        return
    end
    if type(Log) == "function" then pcall(Log, line) end
end
-- 载入一份配置：优先用 dofile 的返回值，拿不到就退回配置文件写下的同名全局
local function LoadConfig(relPath, globalName)
    local ok, value = MCF_Invoke(dofile, SID.Join(relPath))
    if ok and type(value) == "table" then return value end
    local fallback = _G[globalName]
    if type(fallback) == "table" then return fallback end
    Diag("config missing: " .. tostring(relPath))
    return nil
end
-- 每类注册的重试上限：超过就只记一行日志并停手，绝不每帧刷屏
local MAX_TRIES = 120
-- 方块声明：注册成功后把框架分配的 id 写回各自条目（load 期只有声明、没有 id）
local BlocksSpecs = LoadConfig("config/blocks.lua", "MCF_NETHER_BLOCKS")
-- 维度声明：fixed = 1 是下界在本框架里的固定索引，key 只允许小写字母 / 数字 / 下划线
local DimSpec = LoadConfig("config/dim.lua", "MCF_NETHER_DIM")
-- 结构声明：字符画 + 调色板，salt 全表唯一且都由框架键控
local StructSpecs = LoadConfig("config/structures.lua", "MCF_NETHER_STRUCTURES")
-- 蓝图声明：自动成形的字符画（下界传送门）
local BlueprintSpecs = LoadConfig("config/blueprints.lua", "MCF_NETHER_BLUEPRINTS")
-- 全屏传送门特效参数（本机显示帧）
local FxConfig = LoadConfig("config/portalfx.lua", "MCF_NETHER_PORTAL_FX")
-- 特效实现：只在显示帧建删控件
MCF_Invoke(dofile, SID.Join("portal_fx.lua"))
-- 菌类自然生长 / 巨型菌蓝图：配置 + 实现
local GrowthSpec = LoadConfig("config/growth.lua", "MCF_NETHER_GROWTH")
MCF_Invoke(dofile, SID.Join("growth.lua"))
if type(MCFNetherGrowth) == "table" and type(MCFNetherGrowth.Init) == "function" then
    MCF_Invoke(MCFNetherGrowth.Init, GrowthSpec)
end
-- 注册进度：三类各自有界重试；结构逐份记账（key -> true），换局只清这里
local State = {
    blocks = { done = false, gaveUp = false, tries = 0 },
    dim = { done = false, gaveUp = false, tries = 0, index = 0 },
    struct = { done = false, gaveUp = false, tries = 0 },
    blueprint = { done = false, gaveUp = false, tries = 0 },
}
local StructDone = {}
local BlueprintDone = {}
-- 方块 id 是否已经推给生长模块（注册完成后推一次，之后一直有效）
local IdsPushed = false
-- 跨模组调用：脚本名走 MCF_Target 解析，参数永远传数组（引擎在对端按 unpack 展开）
local function CallFramework(name, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then return nil end
    local target = MCF_Target("_mcf")
    if type(target) ~= "string" or target == "" then return nil end
    return MCF_CallScript(target, -1, name, args, nil)
end
-- 声明表的条目数（配置缺失时按 0 处理，调用方据此直接放弃而不是空转）
local function CountOf(list)
    if type(list) ~= "table" then return 0 end
    return #list
end
-- 方块注册：返回裸数组 ids（顺序与 specs 一致），逐个存回本地声明
local function TryBlocks()
    if State.blocks.done or State.blocks.gaveUp then return end
    local total = CountOf(BlocksSpecs)
    if total == 0 then
        State.blocks.gaveUp = true
        Diag("blocks config empty, registration skipped")
        return
    end
    State.blocks.tries = State.blocks.tries + 1
    local result = CallFramework("mcf_blocks_register", { BlocksSpecs })
    local assigned = 0
-- 解析失败时 MCF_CallScript 只会回 fallback（nil），所以每次都先判类型
    if type(result) == "table" then
        local i
        for i = 1, total do
            local id = tonumber(result[i]) or 0
            if id > 0 then
                BlocksSpecs[i].id = id
                assigned = assigned + 1
            end
        end
    end
    if assigned == total then
        State.blocks.done = true
        Diag("blocks registered: " .. assigned .. "/" .. total)
        return
    end
    if State.blocks.tries >= MAX_TRIES then
        State.blocks.gaveUp = true
        Diag("blocks gave up after " .. State.blocks.tries .. " tries: " .. assigned .. "/" .. total)
    end
end
-- 维度注册：pending = true 或 index <= 0 表示还没物化（索引在框架物理帧冻结）
local function TryDim()
    if State.dim.done or State.dim.gaveUp then return end
    if type(DimSpec) ~= "table" then
        State.dim.gaveUp = true
        Diag("dim config empty, registration skipped")
        return
    end
    State.dim.tries = State.dim.tries + 1
    local result = CallFramework("mcf_dim_register", { DimSpec })
    if type(result) == "table" and result.ok == true then
        local index = tonumber(result.index) or -1
        if result.pending ~= true and index > 0 then
            State.dim.done = true
            State.dim.index = index
            Diag("dim registered: " .. tostring(result.key) .. " index=" .. index)
            return
        end
    end
    if State.dim.tries >= MAX_TRIES then
        State.dim.gaveUp = true
        Diag("dim gave up after " .. State.dim.tries .. " tries: key=" .. tostring(DimSpec.key))
    end
end
-- 结构注册：每份单独调一次，ok 且 pending 落定才算这份成功
local function TryStructures()
    if State.struct.done or State.struct.gaveUp then return end
    local total = CountOf(StructSpecs)
    if total == 0 then
        State.struct.gaveUp = true
        Diag("structure config empty, registration skipped")
        return
    end
    State.struct.tries = State.struct.tries + 1
    local pending = 0
    local i
    for i = 1, total do
        local spec = StructSpecs[i]
        if type(spec) == "table" and StructDone[spec.key] ~= true then
            local result = CallFramework("mcf_structure_register", { spec })
            if type(result) == "table" and result.ok == true and result.pending ~= true then
                StructDone[spec.key] = true
            else
                pending = pending + 1
            end
        end
    end
    if pending == 0 then
        State.struct.done = true
        Diag("structures registered: " .. total)
        return
    end
    if State.struct.tries >= MAX_TRIES then
        State.struct.gaveUp = true
        Diag("structures gave up after " .. State.struct.tries .. " tries: pending=" .. pending)
    end
end
-- 蓝图注册：逐份登记，ok 且 pending 落定才算成功
local function TryBlueprints()
    if State.blueprint.done or State.blueprint.gaveUp then return end
    local total = CountOf(BlueprintSpecs)
    if total == 0 then
        State.blueprint.gaveUp = true
        Diag("blueprint config empty, registration skipped")
        return
    end
    State.blueprint.tries = State.blueprint.tries + 1
    local pending = 0
    local i
    for i = 1, total do
        local spec = BlueprintSpecs[i]
        if type(spec) == "table" and BlueprintDone[spec.key] ~= true then
            local result = CallFramework("mcf_blueprint_register", { spec })
            if type(result) == "table" and result.ok == true and result.pending ~= true then
                BlueprintDone[spec.key] = true
            else
                pending = pending + 1
            end
        end
    end
    if pending == 0 then
        State.blueprint.done = true
        Diag("blueprints registered: " .. total)
        return
    end
    if State.blueprint.tries >= MAX_TRIES then
        State.blueprint.gaveUp = true
        Diag("blueprints gave up after " .. State.blueprint.tries .. " tries: pending=" .. pending)
    end
end
-- 物理帧：挨个推进四类注册；data 未就绪（加载 / 换局窗口）时什么都不做
function Update(frame)
    if type(data) ~= "table" then return end
    TryBlocks()
    TryDim()
    TryStructures()
    TryBlueprints()
-- 注册成功后把本模组方块的 id 直接推给生长模块：它自己的方块用回写 id，
-- 不再依赖跨脚本按名字查询（上一版菌光体查询失败，伞盖中间会留洞）。
    if State.blocks.done and not IdsPushed then
        local map = {}
        local i
        for i = 1, CountOf(BlocksSpecs) do
            local spec = BlocksSpecs[i]
            local id = type(spec) == "table" and tonumber(spec.id) or 0
            if type(spec) == "table" and type(spec.name) == "string" and id > 0 then
                map[spec.name] = id
            end
        end
        if type(MCFNetherGrowth) == "table"
            and type(MCFNetherGrowth.SetBlockIds) == "function" then
            MCF_Invoke(MCFNetherGrowth.SetBlockIds, map)
        end
        IdsPushed = true
    end
-- 方块与维度都注册完毕后才推进菌类生长（它按名字查运行时 id，
-- 太早跑只会每列都查空）。生长逻辑自己会等世界就绪。
    if State.blocks.done and State.dim.done
        and type(MCFNetherGrowth) == "table"
        and type(MCFNetherGrowth.Update) == "function" then
        MCF_Invoke(MCFNetherGrowth.Update, frame)
    end
end
-- 换局：注册进度归零重新登记；方块 id 不清（方块表进程级常驻、按名字幂等）
function OnRestart()
    State.blocks.done = false
    State.blocks.gaveUp = false
    State.blocks.tries = 0
    State.dim.done = false
    State.dim.gaveUp = false
    State.dim.tries = 0
    State.dim.index = 0
    State.struct.done = false
    State.struct.gaveUp = false
    State.struct.tries = 0
    StructDone = {}
    State.blueprint.done = false
    State.blueprint.gaveUp = false
    State.blueprint.tries = 0
    BlueprintDone = {}
    IdsPushed = false
    FxClock = 0
    if type(MCFNetherPortalFx) == "table" and type(MCFNetherPortalFx.Reset) == "function" then
        MCF_Invoke(MCFNetherPortalFx.Reset)
    end
-- 生长队列属于本局：换局丢掉，别把上一局的到期时间带进新局
    if type(MCFNetherGrowth) == "table" and type(MCFNetherGrowth.Reset) == "function" then
        MCF_Invoke(MCFNetherGrowth.Reset)
    end
end

-- 显示帧：全屏传送门特效（纯本机；控件只在显示帧建删）
FxClock = 0
function OnUpdate(timeDelta)
    if type(data) ~= "table" then return end
    if type(MCFNetherPortalFx) ~= "table" or type(MCFNetherPortalFx.Frame) ~= "function" then
        return
    end
-- 优先用引擎真实秒表；取不到时按秒累计，timeDelta 大于 1 视为毫秒
    local now = nil
    if type(GetRealTime) == "function" then
        local ok, value = MCF_Invoke(GetRealTime)
        if ok then now = tonumber(value) end
    end
    if now == nil or now ~= now then
        local dt = tonumber(timeDelta) or 0
        if dt > 1 then dt = dt / 1000 end
        if dt < 0 then dt = 0 end
        FxClock = FxClock + dt
        now = FxClock
    end
    MCF_Invoke(MCFNetherPortalFx.Frame, now)
end
-- 离开战局：删掉本机特效控件
function Cleanup()
    FxClock = 0
    if type(MCFNetherPortalFx) == "table" and type(MCFNetherPortalFx.Reset) == "function" then
        MCF_Invoke(MCFNetherPortalFx.Reset)
    end
end
-- ===== 维度地形存档（本模组自己保管自己维度的世界数据）=====
-- 用户要求："其他维度存在对应的维度模组内，比如下届维度就存放在下届模组内"。
-- 框架（_MCF）每次快照本维度时把游程文本推过来，本模组存进自己的 data 表；
-- 开局还原时框架反过来向本模组要，拿不到才退回它自己的旧槽位。
-- ★ 为什么必须存在这里而不是 _MCF：引擎的 data 表是"每个脚本各自自动写入
--   并还原"的（见 API 文档 "automatically written and restored by the game
--   for each script"），只有存进本脚本的 data，本模组的存档才真的独立
--   —— 卸载 _MCF_nether 时下界世界数据不会残留在核心模组里。
-- ★ 数据形状：data.mcfNetherTerrain[tostring(index)] = { terrain, terrainCount, serial }
--   index 用字符串键，避免存档反序列化把整数键变成浮点。
local function TerrainRoot(create)
    if type(data) ~= "table" then return nil end
    local root = data.mcfNetherTerrain
    if type(root) ~= "table" then
        if create ~= true then return nil end
        root = {}
        data.mcfNetherTerrain = root
    end
    return root
end
-- 存一格：框架快照后调用；返回 { ok = true } 才算写成功
-- CallScript 会把参数表 unpack 成位置参数，所以这里按位置收；整表传法也兼容
function mcf_dim_store_terrain(index, text, serial, count)
    if type(index) == "table" then
        local pack = index
        index, text, serial, count = pack[1], pack[2], pack[3], pack[4]
    end
    local slot = math.floor(tonumber(index) or 0)
    if type(text) ~= "string" or text == "" then return { ok = false, why = "empty" } end
    local root = TerrainRoot(true)
    if root == nil then return { ok = false, why = "nodata" } end
    root[tostring(slot)] = {
        terrain = text,
        terrainCount = math.floor(tonumber(count) or 0),
        serial = tonumber(serial) or 0,
    }
    return { ok = true, index = slot }
end
-- 读全部：开局还原时框架调用一次，拿回本模组名下所有维度的地形
function mcf_dim_load_terrain()
    local root = TerrainRoot(false)
    if root == nil then return { ok = false, slots = {} } end
    local slots = {}
    local key
    for key in pairs(root) do
        local entry = root[key]
        local index = math.floor(tonumber(key) or 0)
        if index > 0 and type(entry) == "table" and type(entry.terrain) == "string"
            and entry.terrain ~= "" then
            slots[#slots + 1] = {
                index = index,
                terrain = entry.terrain,
                terrainCount = math.floor(tonumber(entry.terrainCount) or 0),
                serial = tonumber(entry.serial) or 0,
            }
        end
    end
    -- 固定按 index 升序：还原顺序必须各端一致，否则同一份存档在不同机器上
    -- 会以不同顺序建维度表，帧末的 revision 校验会抖。
    table.sort(slots, function(a, b) return a.index < b.index end)
    return { ok = true, slots = slots }
end
-- 框架探针：别的模组 CallScript 一下就知道本脚本已加载（必须回 true）
function mcf_ping()
    return true
end
