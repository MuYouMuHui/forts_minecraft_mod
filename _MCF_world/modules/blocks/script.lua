-- blocks 模块（原 _MCF_blocks，已并入 _MCF_world）
local SID = MCF_SID
SID.Load("modules/blocks/scripts/util.lua")
SID.Load("modules/blocks/scripts/gridmath.lua")
SID.Load("modules/blocks/scripts/store.lua")
SID.Load("modules/blocks/scripts/lightgrid.lua")
SID.Load("modules/blocks/scripts/zoomlod.lua")
SID.Load("modules/blocks/scripts/rock.lua")
SID.Load("modules/blocks/scripts/tileplan.lua")
SID.Load("modules/blocks/scripts/batchconfig.lua")
SID.Load("modules/blocks/scripts/render.lua")
SID.Load("modules/blocks/scripts/batching.lua")
SID.Load("modules/blocks/scripts/nightmask.lua")
SID.Load("modules/blocks/scripts/cavebg.lua")
MCFBlocks = MCFBlocks or {}
local Util = MCFBlocks.Util
local Grid = MCFBlocks.Grid
local Store = MCFBlocks.Store
local Render = MCFBlocks.Render
local NightMask = MCFBlocks.NightMask
local Rock = MCFBlocks.Rock
local CaveBg = MCFBlocks.CaveBg
local ZoomLod = MCFBlocks.ZoomLod
-- 画质档位开关（由框架通过 mcf_blocks_set_quality 同步）
MCFBlocks.Quality = { caveBg = true, nightMask = true, lod = true }
local function QualityFlag(v, default)
    if v == nil then return default end
    return not (v == false or v == 0 or v == "0" or v == "false" or v == "off")
end
-- 应用画质开关：方块背景 / 夜晚黑幕 / 缩放 LOD；返回当前三开关状态
function MCFBlocks.SetQuality(caveBg, nightMask, lod)
    local cave = QualityFlag(caveBg, true)
    local night = QualityFlag(nightMask, true)
    local useLod = QualityFlag(lod, true)
    MCFBlocks.Quality = { caveBg = cave, nightMask = night, lod = useLod }
    if type(CaveBg) == "table" then CaveBg.enabled = cave end
    if type(NightMask) == "table" then NightMask.maskEnabled = night end
    if type(ZoomLod) == "table" then
        if type(ZoomLod.Config) == "table" then ZoomLod.Config.Enabled = useLod end
        if not useLod and type(ZoomLod.Reset) == "function" then ZoomLod.Reset() end
    end
    return MCFBlocks.Quality
end
local REFRESH_EVERY = 60  -- frames between two data refresh batches
local RETRY_FRAMES = 15  -- frames between two failed framework calls
local MAX_FAILURES = 200
local State = {
    version = "0.1.2",
    phase = "layout",  -- layout -> defs -> segments -> live
    dim = 0,  -- 当前镜像的维度；框架切维度时会通知本模块清空重拉
    dimSynced = false,  -- 是否已经向框架确认过"当前视图维度"（Load 时对齐一次）
    batch = 1,
    batches = 0,
    columnsPerBatch = 64,
    failures = 0,
    lastTry = -1000,
    frames = 0,
    refreshBatch = 1,
    lastRefresh = 0,
    total = 0,
    segments = 0,
    pass = 1,
    expected = 0,
    catchupBatch = 1,
    lastCatchup = 0,
    lastReport = 0,
    renderOn = true,
    removedSeq = 0,
    placedSeq = 0,
-- 增量日志纪元：框架侧序号归零时会前进一格，本端靠它发现旧游标已失效
-- （见 ResetCursorOnEpoch）。-1 = 还没拉过，第一次拉取必然对齐一次。
    placedEpoch = -1,
    removedEpoch = -1,
    lastRemoved = 0,
-- 镜像自愈（对账框架格数）：lastCount = 上次对账的帧；countFrame/countDone/
-- countBlocks/countPredicted = 同一帧只问框架一次的状态缓存；
-- extraChecks = 连续不符次数；rebuildPending/Batch/Tries/LastRebuildStep =
-- 整批重建的进度；lastRebuild = 上次重建的帧（冷却，防抖）
    lastCount = 0,
    countFrame = -1,
    countDone = false,
    countBlocks = 0,
    countPredicted = 0,
    countLogging = nil,
    extraChecks = 0,
-- missingChecks = "镜像少"方向的连续确认次数；pausedLogged = 放置日志关闭提示的
-- 一次性标记（每局最多打一行）
    missingChecks = 0,
    pausedLogged = false,
    rebuildPending = false,
    rebuildBatch = 1,
    rebuildTries = 0,
    rebuildGaveUp = false,
    lastRebuild = -1000,
    lastRebuildStep = 0,
}
MCFBlocks.State = State
local function TeamAny()
    if type(TEAM_ANY) == "number" then return TEAM_ANY end
    return -1
end
local CALLSCRIPT_MISSING_LOGGED = false
local function CallFramework(fnName, args)
    if type(CallScript) ~= "function" then
        if not CALLSCRIPT_MISSING_LOGGED then
            CALLSCRIPT_MISSING_LOGGED = true
            Util.Log("CallScript unavailable, cannot call framework: " .. tostring(fnName))
        end
        return nil
    end
-- 引擎把参数包成 fn(unpack(__arg))，传 nil 会在对端直接报
-- "bad argument #1 to 'unpack' (table expected, got nil)"，所以永远传表
    if type(args) ~= "table" then args = {} end
    local ok, result = MCF_Invoke(CallScript, MCF_Target("_mcf"), TeamAny(), fnName, args, nil)
    if not ok then
        Util.LogFile("framework call failed: " .. tostring(fnName) .. " :: " .. tostring(result))
        return nil
    end
    return result
end
local function LoadLayout()
-- 第一次问布局前先对齐维度：重进 / 中途加入时玩家可能已经站在下界或末地，
-- 模块还按维度 0 拉数据就会画成主世界镜像（"半套世界"的另一个入口）。
-- 不传维度 = 问框架"当前视图维度"，框架那边回带 dim。
    if State.dimSynced ~= true then
        local probe = CallFramework("mcf_blocks_layout", {})
        if type(probe) == "table" and probe.dim ~= nil then
            State.dim = math.floor(tonumber(probe.dim) or 0)
        end
        State.dimSynced = true
    end
    local layout = CallFramework("mcf_blocks_layout", { State.dim })
    if type(layout) ~= "table" then return false end
-- 矿被遮住时用哪种岩石贴图：框架按维度给出主岩名（下界 = 下界岩）
    if type(Render.SetMaskRock) == "function" then
        local changed = Render.SetMaskRock(layout.maskRock, State.dim)
        if changed then
            Util.Log("layout maskRock=" .. tostring(layout.maskRock)
                .. " dim=" .. tostring(State.dim))
        end
    end
-- 矿洞岩石背景 / 加深黑幕只在主世界：主世界标记由框架按维度注册表给出（旧框架没带时按维度 0 兜底）
    if type(Rock) == "table" and type(Rock.SetOverworld) == "function" then
        Rock.SetOverworld(layout.overworld == true or (layout.overworld == nil and State.dim == 0))
    end
-- 方块背景生成开关：起床战争由布局下发 false 禁用矿洞岩石背景精灵（旧框架没带字段按允许处理）
    if type(CaveBg) == "table" and type(CaveBg.SetAllowed) == "function" then
        CaveBg.SetAllowed(layout.caveBg ~= false)
    end
    local hadRows = Grid.rows or 0
    if not Grid.SetLayout(layout) then return false end
-- 生成期岩层快照（自然结构挖空之前录下的原始地层顶格）：矿洞背景 / 深度档按它兜底
    if type(Rock) == "table" and type(Rock.SetStrata) == "function" then
        Rock.SetStrata(layout.strataRock, layout.strataDeep, layout.strataDirt)
    end
-- 行号增大的方向是不是"下"：液体流向要按它判断下方那一格
    if layout.skyStep ~= nil then
        Render.SetDownSign(-(tonumber(layout.skyStep) or -1))
        if type(Rock) == "table" and type(Rock.SetDownSign) == "function" then
            Rock.SetDownSign(-(tonumber(layout.skyStep) or -1))
        end
    end
-- 布局没变就不要清库：拉数据的阶段会重新问一次布局（拿最新的批次数），
-- 这里若每次都 Store.Reset，已经拉到的方块会被清空，永远拉不完。
    if hadRows ~= Grid.rows or Store.stride < 1 then
        Store.Reset(Grid.rows)
    end
    State.batches = layout.batches or 0
    State.total = layout.blocks or 0
    State.columnsPerBatch = layout.batchColumns or 64
    Util.Log("layout: cols=" .. tostring(Grid.columns) .. " rows=" .. tostring(Grid.rows)
        .. " cell=" .. tostring(Grid.cellSize)
        .. " batches=" .. tostring(State.batches)
        .. " blocks=" .. tostring(State.total))
    return true
end
local function LoadDefs(silent)
    local defs = CallFramework("mcf_blocks_defs", nil)
    if type(defs) ~= "table" then return false end
    if not Render.SetDefs(defs) then return false end
    if silent ~= true then
        Util.Log("block defs synced: " .. tostring(#defs))
    end
    State.defCount = #defs
    return true
end
local function LoadBatch(batch)
-- 参数必须用数组形式传：引擎把 CallScript 的参数包成 fn(unpack(__arg))，
-- 传 { batch = 2 } 这种哈希表，unpack 一个值都拿不到，对端收到的是 nil，
    local segments = CallFramework("mcf_blocks_segments", { batch, State.dim })
    if type(segments) ~= "table" then return false, 0, 0 end
-- 维度自检：桥回带的 dim 必须就是本模块当前渲染的维度。
-- 对不上说明维度在跨模组调用里丢了（例如对端只收一个参数、把数组 unpack 掉的
-- 第二个值扔了），这时候宁可这批不写也不能把别的维度的方块灌进镜像——
-- 那会让画面一半是旧维度地形、一半是新维度地形。
    if segments.dim ~= nil and tonumber(segments.dim) ~= State.dim then
        if (State.lastDimWarn or 0) + 60 <= (State.frames or 0) then
            State.lastDimWarn = State.frames or 0
            Util.Log("batch dim mismatch: got " .. tostring(segments.dim)
                .. " want " .. tostring(State.dim) .. ", batch rejected")
        end
        return false, 0, 0
    end
    local added = 0
    for i = 1, #segments do
        local s = segments[i]
        if type(s) == "table" then
            added = added + Store.LoadSegment(s.col, s.row, s.count, s.type, s.layer)
        end
    end
    State.segments = State.segments + #segments
-- 每批都打一行：段数 / 新写入格数 / 当前总数，
    Util.Log("pull batch " .. tostring(batch) .. "/" .. tostring(State.batches)
        .. " segments=" .. tostring(#segments)
        .. " added=" .. tostring(added)
        .. " total=" .. tostring(Store.Total()))
    return true, #segments, added
end
-- Drop one column so a refresh batch does not duplicate old blocks
-- 清掉一整列的镜像数据 + 对应控件（整批重建用）。
-- ★ 必须连控件一起删：只清数据的话，渲染层的 Build 扫描要等自己的预算轮到这一格
-- 才会发现"这里已经没方块了"，画面会拖上一段时间才干净。
-- 返回清掉的格数（空气格不动控件，也不算）。
local function ClearColumn(col)
    if not Grid.IsReady() then return 0 end
    local live = (Render.enabled == true)  -- 本模块正在渲染时才动控件
    local removed = 0
    for row = 0, Grid.rows - 1 do
        if Store.Remove(col, row) then
            if live then Render.RemoveCell(col, row) end
            removed = removed + 1
        end
    end
    return removed
end
-- 按某个维度重建镜像：清控件 + 清数据 + 回到 layout 重新拉一遍。
-- 维度切换（框架主动通知）和维度漂移自愈（FrameworkStatus 发现）共用这一段，
-- 两条入口的清库 / 清游标动作必须完全一致，否则会残留上一维度的格子。
local function ResetMirrorForDim(index, logText)
    State.dim = index
-- 框架已经明确告知维度：不要再让 LoadLayout 去探一次
    State.dimSynced = true
    Render.Clear()
    if type(Rock) == "table" and type(Rock.Reset) == "function" then Rock.Reset() end
-- 必须用 Store.Clear()：Store.Reset(0) 在 rows<1 时是空操作，
-- 旧维度的格子会留下来把新维度的 LoadSegment 全部挡掉。
    if type(Store.Clear) == "function" then
        Store.Clear()
    else
        Store.Reset(0)
    end
    State.phase = "layout"
    State.batch = 1
    State.batches = 0
    State.segments = 0
    State.total = 0
    State.pass = 1
    State.failures = 0
    State.lastTry = -1000
    State.expected = 0
-- 换维度后旧的增量游标就失去意义：日志是全局序号、按维度过滤，
-- 不清零会把新维度从头的事件当成已消费，镜像永远少格。
    State.placedSeq = 0
    State.removedSeq = 0
    State.missingChecks = 0
    State.extraChecks = 0
-- 重建 / 对账都是针对旧维度算出来的，换维度必须一并作废
    State.rebuildPending = false
    State.rebuildGaveUp = false
    State.countFrame = -1
    State.pausedLogged = false
    if logText ~= nil then Util.Log(logText) end
end
-- 显示帧执行维度切换：清控件 / 清 Store 必须和渲染在同一帧里做。
-- mcf_blocks_dim_switch 来自框架物理帧，跨帧直接清表有概率让删除指令丢失，
-- 留下永远无人认领的旧维度控件（石头遮罩 / 旧方块贴图）。
local function ApplyPendingDim()
    local index = State.pendingDim
    if index == nil then return false end
    State.pendingDim = nil
    ResetMirrorForDim(index, "dimension switched to " .. tostring(index) .. ", reloading mirror")
    return true
end
local function FrameworkStatus()
-- 不带维度问：让框架用**它自己的视图维度**回答（blocks / dim / done 都是那个维度的）。
-- 这里传 State.dim 的话，框架只会把它原样回带，维度漂移就永远发现不了。
    local status = CallFramework("mcf_blocks_status", {})
    if type(status) ~= "table" then return false, 0, 0, nil end
-- 维度自愈：框架的视图维度是本机真源。发现它和镜像的维度不一致
-- （切换调用在跨模组通道里丢了 / 模块比切换晚一步载入 / 玩家刚在这端换了维度），
-- 就按新维度重建镜像 —— 但同样交给显示帧执行，不在这里跨帧删控件。
    if status.dim ~= nil then
        local fdim = math.floor(tonumber(status.dim) or 0)
        if fdim ~= State.dim and State.pendingDim ~= fdim then
            State.pendingDim = fdim
            State.phase = "waitdim"
            Render.enabled = false
            Util.Log("dimension drift queued on display frame: " .. tostring(State.dim)
                .. " -> " .. tostring(fdim))
            return false, 0, 0, nil
        end
    end
-- 第三个返回值 = 本机放置预测格数：镜像会同步这些"还没确认的方块"，
-- 所以镜像应有的格数 = blocks + predicted（对账用，见 Update 里的镜像自愈）。
-- 第四个返回值 = 框架是否还在记放置日志：关着时增量同步拿不到新格，
-- 只能靠整批补拉收敛，对账里要打一行提示。
    return status.done == true, tonumber(status.blocks) or 0, tonumber(status.predicted) or 0,
        status.logging == true
end
-- 透视状态：模式（1 露暴露 / 2 鼠标附近 / 3 全图）和半径都在框架那边，
-- N 键切换只改框架自己，所以这边定期同步一份。
-- 鼠标格不在这里传：它每帧都在动，走 CallScript 太浪费，
-- OnUpdate 里用 GetMouseWorld 自己算（和框架同一个坐标系）。
local function SyncXray()
    local info = CallFramework("mcf_blocks_xray", nil)
    if type(info) == "table" then
        Render.SetXray({ mode = info.mode, radius = info.radius })
-- 鼠标格只在框架那边算得出来时兜底（本地每帧会覆盖它）
        if info.col ~= nil and info.row ~= nil then
            Render.SetRemoteMouse(info.col, info.row)
        end
    end
end
-- 被闭合空间遮罩盖住的空气格：框架每重建一次遮罩换一个序号，
-- 模块靠它把"洞内贴墙的矿"盖成岩石；不画矿点才不会把未揭示的洞透出去。
-- 数据量很小（只含空气格），60 帧同步一次足够。
local function SyncHidden()
    local info = CallFramework("mcf_blocks_hidden", nil)
    if type(info) == "table" then
        Render.SetHidden(info.rev, info.data)
    end
end
-- 厚度档开关：设置面板改动后由框架下发
local function SyncThick()
    local info = CallFramework("mcf_blocks_flow", nil)
    if type(info) == "table" then
        Render.SetThickMode(info.perCell)
    end
end
-- 数据拉完 -> 进入预热：先自己开画，框架继续画自己的，谁都不会黑屏。
-- 等这边真的建出控件（Render.count > 0）再让框架交接，
-- 否则一旦模块这边画不出来（网格没就绪、数据为空），
-- 框架已经把控件删了、闸门锁死，整张地图就永远是空的。
local function BeginRender(expected)
    State.phase = "warm"
    State.warmStart = State.frames
    State.expected = expected or 0
    Render.enabled = true
    Util.Log("block data ready: " .. tostring(Store.Total()) .. "/" .. tostring(expected or 0)
        .. " segments=" .. tostring(State.segments) .. " -> warmup")
end
-- 预热成功：让框架清掉它自己的方块控件并关闸
local function FinishTakeover()
    State.phase = "live"
    if not State.renderOn then return end
    local ok = CallFramework("mcf_blocks_takeover", nil)
    if ok == true then
        Util.Log("render handover ok: controls=" .. tostring(Render.count))
    else
        Util.Log("framework refused handover, keep framework render")
    end
end
-- 对外接口（跨模组只能用 CallScript 调这里）
local function ApiOk(v) return { ok = true, data = v } end
local function ApiFail(m) return { ok = false, msg = m or "unavailable" } end
function mcf_blocks_api_version()
    return ApiOk("0.1.2")
end
-- 数据是否已就绪：live = 已接管渲染，warm = 正在预热
function mcf_blocks_ready()
    return ApiOk(State.phase == "live" or State.phase == "warm")
end
function mcf_blocks_phase()
    return ApiOk(State.phase)
end
-- 模块运行统计，外部做健康检查 / 日志用
function mcf_blocks_stat()
    return ApiOk({
        phase = State.phase,
        blocks = Store.Total(),
        segments = State.segments,
        controls = Render.count or 0,
        batches = State.batches,
        batch = State.batch,
        expected = State.expected,
        failures = State.failures,
        renderOn = State.renderOn and true or false,
    })
end
-- 取一格方块：返回 { type = 方块类型, layer = 图层 }；空格返回 nil
function mcf_blocks_get(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return ApiFail("col/row must be numbers") end
    if not Grid.IsReady() or not Grid.InRange(c, r) then
        return ApiFail("grid not ready or out of range")
    end
    local t = Store.At(c, r)
    if t == nil then return ApiOk(nil) end
    return ApiOk({ type = t, layer = Store.LayerAt(c, r) })
end
function mcf_blocks_layer(col, row)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return ApiFail("col/row must be numbers") end
    if not Grid.IsReady() then return ApiFail("grid not ready") end
    return ApiOk(Store.LayerAt(c, r))
end
function mcf_blocks_count()
    return ApiOk(Store.Total())
end
-- 开关本模块绘制；关掉后框架会接回自己的渲染
function mcf_blocks_render_on(on)
    State.renderOn = (on == true)
    Render.enabled = State.renderOn and (State.phase == "live" or State.phase == "warm")
    if not State.renderOn then Render.Clear() end
    return ApiOk(State.renderOn)
end
function mcf_blocks_xray_mode()
    local x = Render.xray
    return ApiOk(x and x.mode or 0)
end
-- 强制回到拉数据阶段重来一轮（调试 / 外部数据错乱时用）
function mcf_blocks_refresh()
    State.phase = "layout"
    State.batch = 1
    State.batches = 0
    State.segments = 0
    State.pass = 1
    State.failures = 0
    State.lastTry = -1000
-- 整批重拉期间镜像会短暂缺格，两条增量游标必须归零重扫：
-- 留着旧游标就会把重拉期间的新事件当成"已处理过"跳过。
    State.placedSeq = 0
    State.removedSeq = 0
    State.missingChecks = 0
    Render.Clear()
    if type(Rock) == "table" and type(Rock.Reset) == "function" then Rock.Reset() end
    return ApiOk(true)
end
-- 维度切换：清掉镜像与控件，按新维度从第一批重新拉一遍
-- 框架在本机视图换表之后调用；镜像只保存"当前渲染的那一个维度"
function mcf_blocks_dim_switch(args)
    local dim = type(args) == "table" and args[1] or args
    if dim == nil and type(args) == "table" then dim = args.dim end
    local index = math.floor(tonumber(dim) or 0)
-- ★ 这里来自框架物理帧，不能直接清表 / 删控件：控件是显示帧创建删除的，
--   跨帧删除有概率被引擎吞掉，屏幕会残留下上一维度的方块贴图与石头遮罩。
--   只登记待切换维度并立刻停画，真正的清理在 OnUpdate（显示帧）里做。
    if index == State.dim and State.pendingDim == nil then
        return ApiOk(index)
    end
    State.pendingDim = index
    State.phase = "waitdim"
    Render.enabled = false
    Util.Log("dimension switch queued on display frame: "
        .. tostring(State.dim) .. " -> " .. tostring(index))
    return ApiOk(index)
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
-- 合批直接复用原始方块贴图，不再需要 db 阶段生成图集精灵；只激活合批模块
local function RegisterBatchAssets()
    if type(MCFBlocks.Batching) == "table" and type(MCFBlocks.Batching.Activate) == "function" then
        MCFBlocks.Batching.Activate()
    end
    return true
end
function MCFBlocks.Load(data)
    RegisterBatchAssets()
    MCF_MODE_DISABLED = nil
    if MCFScriptDisabled() then return end
    Util.Log("module loaded v" .. tostring(State.version))
    State.pendingDim = nil
    Render.needDefs = false
    Render.dimRockWarned = false
    if type(Rock) == "table" and type(Rock.Reset) == "function" then Rock.Reset() end
    State.phase = "layout"
    State.failures = 0
    State.lastTry = -1000
    State.batch = 1
    State.batches = 0
    State.segments = 0
    State.pass = 1
    State.expected = 0
    State.catchupBatch = 1
    State.lastCatchup = 0
    State.lastReport = 0
    State.lastXray = 0
    State.lastHidden = 0
    State.lastFlow = 0
    State.lastNight = -1000
    State.nightOff = nil
-- 引擎的 frame 在新一局会从 0 重新数：上一局的"下次轮询帧"如果留着，
-- frame - lastXxx 会一直是负数，增量同步就永远不跑，方块表停在上一局的状态。
    State.lastRemoved = 0
    State.lastPlaced = 0
    State.lastDefs = 0
-- 两条增量队列的序号也要跟着新一局归零：框架侧 Blocks.Clear() 会把
-- removedSeq / placedSeq 清 0，这边留着上一局的大序号就再也收不到新事件。
    State.removedSeq = 0
    State.placedSeq = 0
-- 镜像自愈状态也归零：新一局格子编号全变，上一局的"连续不符次数 / 重建进度"
-- 留着会让新局第一次对账就带着旧计数
    State.lastCount = 0
    State.countFrame = -1
    State.countDone = false
    State.countBlocks = 0
    State.countPredicted = 0
    State.countLogging = nil
    State.extraChecks = 0
    State.missingChecks = 0
    State.pausedLogged = false
    State.rebuildPending = false
    State.rebuildBatch = 1
    State.rebuildTries = 0
    State.rebuildGaveUp = false
    State.lastRebuild = -1000
    State.lastRebuildStep = 0
-- 新一局先问框架当前视图维度：中途加入的玩家可能已经在别的维度里
    State.dimSynced = false
    if LoadLayout() then
        State.phase = "defs"
        if LoadDefs() then
            State.phase = "segments"
        end
    end
end
-- 框架侧日志序号归零（epoch 前进）= 本端旧游标失效：回退游标、记下新纪元，
-- 并把 expected 顶高一点触发一次兜底补拉，把归零期间漏掉的格子补回来。
-- 返回 true 表示本条响应是按旧纪元/旧游标算出来的，其 seq 不可采用。
local function ResetCursorOnEpoch(resp, isPlaced)
    if type(resp) ~= "table" or resp.epoch == nil then return false end
    if isPlaced then
        if resp.epoch == State.placedEpoch then return false end
        State.placedSeq = 0
        State.placedEpoch = resp.epoch
    else
        if resp.epoch == State.removedEpoch then return false end
        State.removedSeq = 0
        State.removedEpoch = resp.epoch
    end
    local want = (tonumber(State.countBlocks) or 0) + (tonumber(State.countPredicted) or 0)
    if want < Store.Total() then want = Store.Total() end
    State.expected = want + 1
    return true
end
-- 挖掉的格子：拉一次增量，立刻删数据 + 删控件。
-- 桥那边只回"当前仍然是空气"的格：同一格被重新放回方块时，旧删除事件
-- 会被过滤，不会把新方块从本地数据里误删。
-- 平时由 Update 每 10 帧轮询；传送门等框架侧整批写方块后也会被同步调用。
-- 同样用数组形式（见 LoadBatch 的注释）：{ State.removedSeq, State.dim }。
-- 维度必须带上：框架按 (dim, seq) 过滤日志，缺省会按它当前视图维度归错格。
local function PullRemovedNow()
    local removed = CallFramework("mcf_blocks_removed", { State.removedSeq, State.dim })
-- 维度对不上就整条丢弃：别的维度的删除会把这个维度同坐标的方块从镜像里挖掉
    if type(removed) ~= "table"
        or (removed.dim ~= nil and tonumber(removed.dim) ~= State.dim) then
        return false
    end
    local got = false
    local epochMoved = ResetCursorOnEpoch(removed, false)
    local cells = removed.cells
    if type(cells) == "table" and #cells > 0 then
        for i = 1, #cells do
            local cell = cells[i]
            if type(cell) == "table" then
                Store.Remove(cell.col, cell.row)
                Render.RemoveCell(cell.col, cell.row)
                got = true
            end
        end
    end
-- 处理完才推进序号：中途报错时下一轮会拿同一个 seq 重试，
-- 而框架那边的日志是非破坏性的，事件不会丢。
-- 纪元刚变的这一条响应是按旧游标算的，它的 seq 会把游标推回旧纪元，跳过。
    if epochMoved ~= true and type(removed.seq) == "number" then
        State.removedSeq = removed.seq
    end
    return got
end
-- 群系模组加的格子：草皮变化、树苗、长成的树，以及传送门成形补的方块。
-- 取到的格先写数据再删控件，下次 OnUpdate 按新数据重建，所以视觉上最多慢一帧。
-- 桥那边只回"当前仍然是这个类型"的格：如果这一格在放置之后又被挖掉，
-- 旧 placement 事件会被丢弃，不会把已经删掉的方块重新写回本地数据。
local function PullPlacedNow()
    local placed = CallFramework("mcf_blocks_placed", { State.placedSeq or 0, State.dim })
-- 维度对不上就整条丢弃：别的维度的放置会把方块写进这个维度的镜像
    if type(placed) ~= "table"
        or (placed.dim ~= nil and tonumber(placed.dim) ~= State.dim) then
        return false
    end
    local got = false
    local epochMoved = ResetCursorOnEpoch(placed, true)
    local cells = placed.cells
    if type(cells) == "table" and #cells > 0 then
        for i = 1, #cells do
            local cell = cells[i]
            if type(cell) == "table" then
                Store.SetCell(cell.col, cell.row, cell.type, cell.layer)
-- 删掉旧控件，让它按新方块重建（类型变了要换贴图）
                Render.RemoveCell(cell.col, cell.row)
                got = true
            end
        end
    end
-- 同删除：处理完再推进序号，出错时下一轮重试同一批；纪元刚变时跳过
    if epochMoved ~= true and type(placed.seq) == "number" then
        State.placedSeq = placed.seq
    end
    return got
end
-- ★ 框架侧整批写方块（传送门成形 / 拆除、结构注入等）后立即拉一次增量：
-- 平时每 10 物理帧才轮询一次，传送门这种一次十几个格子的整批写入
-- 会先看到半成品画面。框架 MCF_CallScript 进来同步拉一次，本帧生效。
-- 只在 live（已接管渲染）做：warm 期间显示仍由框架自己画，无需增量。
function mcf_blocks_sync_now()
    if MCFScriptDisabled() then return ApiOk(false) end
    if State.pendingDim ~= nil then return ApiOk(false) end
    if State.phase ~= "live" then return ApiOk(false) end
    if not Grid.IsReady() then return ApiOk(false) end
    PullRemovedNow()
    PullPlacedNow()
    return ApiOk(true)
end
function MCFBlocks.Update(frame)
    if MCFScriptDisabled() then return end
    if type(frame) ~= "number" then return end
    State.frames = frame
-- 维度切换待显示帧执行：在真正清库之前不要拉取 / 同步任何数据，
-- 否则会把新维度的格子写进旧维度的镜像与控件表里。
    if State.pendingDim ~= nil then return end
-- 共享物理帧号喂给渲染层：水/岩浆的动画帧号从这里推，全端一致
    Render.SetFrame(frame)
-- 黑夜遮罩状态：每物理帧向框架拉一次透明度 / 分层 / 调试光亮区（本地显示表现，及时响应缩放与光源）
    if State.phase == "warm" or State.phase == "live" then
        State.nightOff = false
        if frame - (State.lastNight or -1000) >= 1 then
            State.lastNight = frame
            local st = CallFramework("mcf_night_mask_state", {})
            if type(NightMask) == "table" and type(NightMask.SetState) == "function" then
                if type(st) == "table" then
                    NightMask.SetState(st)
                else
                    NightMask.SetState({ ok = false })
                end
            end
        end
    elseif State.nightOff ~= true then
        State.nightOff = true
        State.lastNight = -1000
        if type(NightMask) == "table" and type(NightMask.SetState) == "function" then
            NightMask.SetState({ ok = false })
        end
    end
-- 主岩贴图解析失败时（刚切维度、defs 还是上一份）：立刻补拉一次定义，
-- 别等 60 帧轮询；这期间矿石会暂时显示本体而不是错误的石头贴图。
    if Render.needDefs == true then
        Render.needDefs = false
        if State.phase == "live" or State.phase == "warm" then
            LoadDefs(true)
        end
    end
-- 每 30 帧报一次自己画了多少控件：框架那边靠这个数字看门狗，
-- 模块卡死/画不出来时框架会把渲染接回去，不至于整张地图空白。
    if (State.phase == "warm" or State.phase == "live")
        and frame - State.lastReport >= 30 then
        State.lastReport = frame
        CallFramework("mcf_blocks_module_live", { Render.count })
    end
-- 透视模式/半径：每 15 帧同步一次，N 键切换后最多慢 15 帧
    if (State.phase == "warm" or State.phase == "live")
        and frame - (State.lastXray or 0) >= 15 then
        State.lastXray = frame
        SyncXray()
    end
-- 遮罩盖住的空气格：60 帧同步一次，矿的"暴露"判定要用（洞没挖开就不画矿点）
    if (State.phase == "warm" or State.phase == "live")
        and frame - (State.lastHidden or 0) >= 60 then
        State.lastHidden = frame
        SyncHidden()
    end
-- 厚度档开关：15 帧同步一次，面板切换后最多慢 15 帧
    if (State.phase == "warm" or State.phase == "live")
        and frame - (State.lastThick or 0) >= 15 then
        State.lastThick = frame
        SyncThick()
    end
-- 方块定义：每 60 帧重取一次。
-- 群系模组是在开局之后才把它的草皮/树苗/原木/树叶注册进框架的，
-- 模块启动时那份 defs 里没有这些方块，不重取就只能画出空气。
    if State.phase == "live" and frame - (State.lastDefs or 0) >= 60 then
        State.lastDefs = frame
        LoadDefs(true)
    end
-- 预热阶段：自己已经开画，框架也在画；这边建出控件后再接管。
    if State.phase == "warm" then
        if Render.count > 0 then
            FinishTakeover()
        elseif frame - (State.warmStart or 0) > 120 then
-- 120 帧还没画出任何控件，说明模块这边有问题：
-- 打一行现场日志，但不接管（框架继续画，画面不会黑）
            State.warmStart = frame
            Util.LogFile("warmup no controls yet: cells=" .. tostring(Store.Total())
                .. " gridready=" .. tostring(Grid.IsReady())
                .. " view=" .. tostring(Render.viewRect[1]) .. ".."
                .. tostring(Render.viewRect[2]))
        end
        return
    end
-- 拉数据阶段：每 60 帧报一次进度，卡住了能一眼看出来卡在哪一步
    if State.phase ~= "live" and frame % 60 == 0 then
        Util.LogFile("phase=" .. tostring(State.phase)
            .. " cells=" .. tostring(Store.Total())
            .. " batch=" .. tostring(State.batch) .. "/" .. tostring(State.batches)
            .. " gridready=" .. tostring(Grid.IsReady()))
    end
-- pull pipeline: one step per frame, small retry delay on failure
    if State.phase ~= "live" then
        if frame - State.lastTry < 3 then return end
        State.lastTry = frame
        if State.phase == "layout" then
            if LoadLayout() then
                State.phase = "defs"
            else
                State.failures = State.failures + 1
            end
        elseif State.phase == "defs" then
            if LoadDefs() then
                State.phase = "segments"
            else
                State.failures = State.failures + 1
            end
        elseif State.phase == "segments" then
-- 框架可能还在生成（开局投票 / 分帧铺方块 / 撒矿）：
-- 这时拉到的数据是空的或半成品，接管渲染会满屏没有方块，
-- 所以先问状态，没生成完就等下一轮重试。
            local done, blocks = FrameworkStatus()
            if State.pendingDim ~= nil then return end
            if not done then
                State.batch = 1
                State.pass = 1
                State.segments = 0
                State.lastTry = frame + RETRY_FRAMES
                return
            end
            if blocks < 1 then
-- 框架没有方块（比如关了地形铺块）：接管空渲染，保持状态一致
                BeginRender(0)
                return
            end
            if Store.Total() >= blocks then
                BeginRender(blocks)
                return
            end
-- 每轮开始前重新问一次布局：生成过程中列数可能变大，
-- 批次数也会跟着变。LoadLayout 只在行数变化时清库，
-- 所以不会把已经拉到的方块冲掉。
            if State.batch <= 1 then
                LoadLayout()
            end
            if State.batches < 1 then
                BeginRender(blocks)
                return
            end
            if State.batch <= State.batches then
                local ok = LoadBatch(State.batch)
                if not ok then
                    State.failures = State.failures + 1
                    State.lastTry = frame + RETRY_FRAMES
                    return
                end
                State.batch = State.batch + 1
                return
            end
-- 所有批次都拉完了但数量还不够：整轮再来一遍。
-- LoadSegment 幂等（已有格不覆盖），重复拉不会写坏数据。
            State.pass = (State.pass or 1) + 1
            Util.Log("pass " .. tostring(State.pass) .. " data incomplete: "
                .. tostring(Store.Total()) .. "/" .. tostring(blocks))
            State.batch = 1
            if State.pass > 3 then
                BeginRender(blocks)
            end
        end
        return
    end
-- 进入 live 后只做三件事：同步挖掉的格子、兜底补数据、自己画。
-- 注意这里不能因为 batches<1 就直接 return：布局可能还没问到，
-- 那会把自己锁死在这个判断上，永远不画。
    if not Grid.IsReady() then return end
    if State.batches < 1 then
        LoadLayout()
        if State.batches < 1 then return end
    end
-- 接管后如果长时间一个控件都没有，说明贴图名对不上或者视野算错：
-- 每 120 帧打一行现场（视野矩形 / 数据量 / 定义数），别整张地图空着还查不到原因。
    if Render.count < 1 then
        if frame - (State.emptySince or 0) >= 120 then
            State.emptySince = frame
            Util.LogFile("drawing but no controls: cells=" .. tostring(Store.Total())
                .. " defs=" .. tostring(Util.CountKeys(Render.defs))
                .. " cols=" .. tostring(Render.viewRect[1]) .. ".."
                .. tostring(Render.viewRect[2])
                .. " rows=" .. tostring(Render.viewRect[3]) .. ".."
                .. tostring(Render.viewRect[4])
                .. " failed=" .. tostring(Render.failed or 0))
        end
    else
        State.emptySince = frame
    end
-- 挖掉的格子：每 10 帧取一次增量，立刻删数据 + 删控件
    if frame - State.lastRemoved >= 10 then
        State.lastRemoved = frame
        PullRemovedNow()
    end
-- 群系模组加的格子 / 传送门等框架侧补的方块：同样每 10 帧取一次增量
    if frame - (State.lastPlaced or 0) >= 10 then
        State.lastPlaced = frame
        PullPlacedNow()
    end
-- 本机玩家位置：每 10 帧取一次，推给遮罩做"玩家身处封闭空间就揭示该区域"。
-- 只关心本机操控人物（mcf_player_pos 返回 { ok, x, y }），纯表现层，
-- 各端各算各的，不广播。
    if State.phase == "live" and frame - (State.lastPlayerPos or 0) >= 10 then
        State.lastPlayerPos = frame
        local pos = CallFramework("mcf_player_pos", {})
        if type(pos) == "table" and pos.ok == true then
            local col, row = Grid.CellAtWorld(tonumber(pos.x), tonumber(pos.y))
            Render.SetPlayerCell(col, row)
        else
            Render.SetPlayerCell(nil, nil)
        end
    end
-- 兜底补齐：接管时框架报的方块数比本地少（数据还在变、或者只拉到了前几批），
-- 接管后每 30 帧补拉一批，直到本地数量和框架一致。
-- 正常情况下不会触发，触发时也不会卡帧（一次只拉一批）。
    if State.expected > Store.Total() and frame - State.lastCatchup >= 30 then
        State.lastCatchup = frame
        local done, blocks, predicted, logging = FrameworkStatus()
        if State.pendingDim ~= nil then return end
-- 同一帧只问框架一次：下面的镜像自愈对账复用这份结果
        State.countFrame, State.countDone, State.countBlocks, State.countPredicted = frame, done, blocks, predicted
        State.countLogging = logging
        if done and blocks > Store.Total() then
            State.expected = blocks
            if State.catchupBatch > State.batches then State.catchupBatch = 1 end
            LoadBatch(State.catchupBatch)
            State.catchupBatch = State.catchupBatch + 1
        elseif done then
            State.expected = blocks
        end
    end
-- 镜像自愈（幽灵方块兜底）：镜像格数比框架**应有格数**多 = 有删除没进到画面。
-- 应有格数 = 框架方块数 + 本机放置预测格数（预测方块也会同步进镜像，
-- 不加上就会把预测期误判成幽灵）。删除本身有 10 帧的增量延迟，所以：
-- 连续 3 次（约 90 帧）确认不符才动手，且距上次重建至少 250 帧。
-- 重建 = 逐列"清数据 + 删控件"再重拉该批（本局只有两个批次，代价几毫秒）。
-- 重建两轮仍对不上就打一行现场日志后停手，绝不无限重建。
    if frame - (State.lastCount or 0) >= 30 then
        State.lastCount = frame
        local done, blocks, predicted, logging = State.countDone, State.countBlocks, State.countPredicted, State.countLogging
        if State.countFrame ~= frame then
            done, blocks, predicted, logging = FrameworkStatus()
            if State.pendingDim ~= nil then return end
            State.countFrame, State.countDone, State.countBlocks, State.countPredicted = frame, done, blocks, predicted
            State.countLogging = logging
        end
        if logging == false and State.pausedLogged ~= true then
            State.pausedLogged = true
            Util.Log("framework placement log disabled, mirror incremental paused")
        end
        if done and State.rebuildPending ~= true then
            local want = (tonumber(blocks) or 0) + (tonumber(predicted) or 0)  -- 镜像应有格数
            local mine = Store.Total()
            if mine > want then
-- "镜像多"方向：有删除没进画面，整批重建（代价高，见上面的注释）
                State.missingChecks = 0
                State.extraChecks = (State.extraChecks or 0) + 1
                if State.extraChecks >= 3 and State.rebuildGaveUp ~= true
                    and frame - (State.lastRebuild or -1000) >= 250 then
                    State.rebuildPending = true
                    State.rebuildBatch = 1
                    State.rebuildTries = (State.rebuildTries or 0) + 1
                    State.lastRebuild = frame
                    Util.Log("mirror rebuild start: mine=" .. tostring(mine)
                        .. " want=" .. tostring(want)
                        .. " tries=" .. tostring(State.rebuildTries))
                end
            elseif mine < want and (tonumber(State.expected) or 0) >= want then
-- "镜像少"方向上 expected 已经和 want 齐平（补拉跑完了还是少）：说明有事件
-- 漏了。这里不动本地数据，只把 expected 顶高 1，让上面 30 帧一轮的兜底
-- 补拉去拉——那条路径一次只拉一批，不会像整批重建那样掉帧。
                State.extraChecks = 0
                State.missingChecks = (State.missingChecks or 0) + 1
                if State.missingChecks >= 3 then
                    State.missingChecks = 0
                    State.expected = want + 1
                end
            else
                State.extraChecks = 0
                State.missingChecks = 0
            end
        end
    end
-- 重建推进：3 帧一批（清了再拉，LoadSegment 只补不覆盖，所以必须先清）
    if State.rebuildPending == true and frame - (State.lastRebuildStep or 0) >= 3 then
        State.lastRebuildStep = frame
        local batch = tonumber(State.rebuildBatch) or 1
        local per = tonumber(State.columnsPerBatch) or 64
        local from = (batch - 1) * per
        local to = from + per - 1
        if to > Grid.columns - 1 then to = Grid.columns - 1 end
        local col
        for col = from, to do ClearColumn(col) end
        local ok = LoadBatch(batch)
-- 一个批次拉完（失败也算这一轮结束）：收尾并对账，对上了就清零计数
        if ok ~= true or batch >= (State.batches or 1) then
            State.rebuildPending = false
            State.extraChecks = 0
            State.expected = Store.Total()
            local want = (tonumber(State.countBlocks) or 0) + (tonumber(State.countPredicted) or 0)
            if Store.Total() <= want then
                State.rebuildTries = 0
            elseif (tonumber(State.rebuildTries) or 0) >= 2 then
-- 重建两轮仍对不上：说明不是"漏了删除"这一类问题。置粘性放弃标记后不再重建
-- （否则每 ~13 秒重建一轮，整批方块反复闪烁），只在下一局 Load 时清掉。
                State.rebuildGaveUp = true
                Util.LogFile("mirror rebuild gave up: mine=" .. tostring(Store.Total())
                    .. " want=" .. tostring(want))
            end
        else
            State.rebuildBatch = batch + 1
        end
    end
-- 不再定时整批重拉：接管时数据已经是最终版，之后只有"挖掉"会变，
-- 那些走上面的增量删除。整批重拉一次要深拷贝几十列的数据，
-- 每 60 帧来一次会稳定掉帧，没必要。
end
-- 读当前时间（秒）；引擎接口不可用时返回 nil
local function Now()
    if type(GetRealTime) == "function" then
        local ok, t = MCF_Invoke(GetRealTime)
        if ok and type(t) == "number" then return t end
    end
    return nil
end
-- 模块侧调试统计：回调耗时、方块渲染段与全部缓存明细（只读，不写共享数据）
local dbgWindowCap = 500
local dbgMaxGapMs = 2000
local function DbgNewWin(cap)
    return { cap = cap, count = 0, head = 0, sum = 0, cur = nil, minv = nil, maxv = nil, values = {} }
end
local function DbgResetWin(w)
    w.count, w.head, w.sum, w.cur, w.minv, w.maxv, w.values = 0, 0, 0, nil, nil, nil, {}
end
-- 极值队列只保存环形数组下标。旧样本出窗时最多移除一个队首。
local function AdvanceExtreme(q, values, pos, cap, minimum)
    local head, size = q.first, q.size -- 环形队首和有效长度
    if size > 0 and q[head] == pos then
        head, size = head % cap + 1, size - 1
    end
    local value = values[pos] -- 新样本
    while size > 0 do
        local last = values[q[(head + size - 2) % cap + 1]] -- 当前队尾样本
        if (minimum and last < value) or (not minimum and last > value) then break end
        size = size - 1
    end
    q[(head + size - 1) % cap + 1] = pos
    q.first, q.size = head, size + 1
    return values[q[head]]
end
-- 写入有效计时值，均摊常数时间更新极值与总和。
local function DbgPush(w, v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return end
    if v < 0 then v = 0 end
    if w.count == 0 then
        w.low = { first = 1, size = 0 }
        w.high = { first = 1, size = 0 }
    end
    local pos = w.head % w.cap + 1 -- 下一次写入位置
    local old = w.values[pos] or 0 -- 即将移出窗口的值
    if w.count < w.cap then w.count = w.count + 1 end
    w.values[pos], w.cur, w.head = v, v, pos
    w.sum = w.sum + v - old
    w.minv = AdvanceExtreme(w.low, w.values, pos, w.cap, true)
    w.maxv = AdvanceExtreme(w.high, w.values, pos, w.cap, false)
end
local function DbgWinStats(w)
    local avg
    if w.count > 0 then avg = w.sum / w.count end
    return { cur = w.cur, min = w.minv, max = w.maxv, avg = avg, n = w.count, cap = w.cap }
end
local function DbgExportWindow(out, prefix, stats)
    out[prefix .. "_cur"] = stats.cur
    out[prefix .. "_min"] = stats.min
    out[prefix .. "_max"] = stats.max
    out[prefix .. "_avg"] = stats.avg
    out[prefix .. "_n"] = stats.n
    out[prefix .. "_cap"] = stats.cap
end
local dbg = { active = false, loops = {}, render = {} }
-- 模块侧采样开关镜像：与框架 Grid.DebugMetrics.active 保持同一值
MCFBlocks.DebugActive = false
local dbgNames = { "update", "onupdate", "ondraw" }
local stages = { "light", "mask", "animation", "background", "total" } -- 世界模块显示帧分段
dbg.stages = {}
-- 仅在面板开启时记录同一显示帧各段毫秒耗时。
local function RecordStage(key, startTime, finishTime)
    if not startTime or not finishTime then return end
    local ms = (finishTime - startTime) * 1000 -- 本段毫秒数
    if ms >= 0 and ms <= dbgMaxGapMs then DbgPush(dbg.stages[key], ms) end
end
local iDbg
for iDbg = 1, #dbgNames do
    dbg.loops[dbgNames[iDbg]] = { interval = DbgNewWin(dbgWindowCap), cost = DbgNewWin(dbgWindowCap), last = nil, start = nil }
    dbg.render[dbgNames[iDbg]] = { dur = DbgNewWin(dbgWindowCap), lat = DbgNewWin(dbgWindowCap), work = 0, rate = nil }
end
-- 回调计时入口：面板关闭时第一行直接返回，不取时间、不写窗口
function dbg.LoopBegin(name)
    if dbg.active ~= true then return end
    local loopRec = dbg.loops[name]
    if loopRec == nil then return end
    local t = Now()
    if t == nil then return end
    loopRec.last = t
    loopRec.start = t
    if loopRec.prev == nil then loopRec.prev = t; return end
    local ms = (t - loopRec.prev) * 1000
    loopRec.prev = t
    if ms >= 0 and ms <= dbgMaxGapMs then DbgPush(loopRec.interval, ms) end
end
function dbg.LoopEnd(name)
    if dbg.active ~= true then return end
    local loopRec = dbg.loops[name]
    if loopRec == nil or loopRec.start == nil then return end
    local t = Now()
    local t0 = loopRec.start
    loopRec.start = nil
    if t == nil then return end
    local ms = (t - t0) * 1000
    if ms >= 0 and ms <= dbgMaxGapMs then DbgPush(loopRec.cost, ms) end
end
function MCFBlocks.DebugBegin(name)
    if dbg.active ~= true then return end
    dbg.LoopBegin(name)
end
function MCFBlocks.DebugEnd(name)
    if dbg.active ~= true then return end
    dbg.LoopEnd(name)
end
-- 方块渲染段开始：记录累计删除 / 新建 / 原地换图计数
function MCFBlocks.DebugRenderBegin()
    if dbg.active ~= true then return end
    dbg.renderStart = Now()
    dbg.created0 = tonumber(Render.created) or 0
    dbg.deleted0 = tonumber(Render.deleted) or 0
    dbg.updated0 = tonumber(Render.updated) or 0
    return dbg.renderStart
end
-- 方块渲染段结束：写入 OnUpdate 耗时窗口与单方块延迟窗口
function MCFBlocks.DebugRenderEnd()
    if dbg.active ~= true then
        dbg.renderStart = nil
        return
    end
    local t1 = Now()
    local t0 = dbg.renderStart
    dbg.renderStart = nil
    if t0 == nil or t1 == nil then return end
    local ms = (t1 - t0) * 1000
    if ms < 0 then ms = 0 end
    local created = (tonumber(Render.created) or 0) - (dbg.created0 or 0)
    local deleted = (tonumber(Render.deleted) or 0) - (dbg.deleted0 or 0)
    local updated = (tonumber(Render.updated) or 0) - (dbg.updated0 or 0)
    local B = MCFBlocks.Batching
    local solidWork = 0
    if type(B) == "table" and type(B.solid) == "table" then solidWork = tonumber(B.solid.frameWork) or 0 end
    local work = created + deleted + updated + solidWork
    if work < 0 then work = 0 end
    local wr = dbg.render.onupdate
    wr.work = math.floor(work + 0.5)
    DbgPush(wr.dur, ms / 1000)
    if work > 0 then DbgPush(wr.lat, ms / work) end
    if ms > 0 then wr.rate = work / (ms / 1000) else wr.rate = 0 end
    return t1
end
-- 清空采样窗口（换局 / 换维度时调用，不影响累计对象池统计）
function MCFBlocks.DebugReset()
    local n
    for n = 1, #dbgNames do
        local loopRec = dbg.loops[dbgNames[n]]
        DbgResetWin(loopRec.interval)
        DbgResetWin(loopRec.cost)
        loopRec.last, loopRec.prev, loopRec.start = nil, nil, nil
        local winRec = dbg.render[dbgNames[n]]
        DbgResetWin(winRec.dur)
        DbgResetWin(winRec.lat)
        winRec.work, winRec.rate = 0, nil
    end
    for n = 1, #stages do dbg.stages[stages[n]] = DbgNewWin(dbgWindowCap) end
    dbg.renderStart = nil
end
MCFBlocks.DebugReset()
-- 设置模块侧采样总开关：仅当值为 true 时才允许回调计时与渲染段采样
function MCFBlocks.DebugSetActive(on)
    on = (on == true or on == 1 or on == "1")
    if dbg.active == on then return dbg.active end
    dbg.active = on
    MCFBlocks.DebugActive = on
    MCFBlocks.DebugReset()
    return dbg.active
end
local function DbgCount(t)
    local n = 0
    if type(t) ~= "table" then return 0 end
    local k
    for k in pairs(t) do if k ~= nil then n = n + 1 end end
    return n
end
-- 导出扁平遥测表给核心调试面板（跨脚本只传数字 / 字符串 / 布尔）
function MCFBlocks.DebugStats()
    local out = { alive = true }
    local stageIndex -- 耗时分段序号
    for stageIndex = 1, #stages do
        local key = stages[stageIndex] -- 分段名称
        local samples = dbg.stages[key] -- 毫秒采样窗口
        if samples.count > 0 then
            out[key .. "_ms"] = samples.sum / samples.count
            out[key .. "_peak"] = samples.maxv
        end
    end
    out.bg_pending = math.max(0, #CaveBg.queue - CaveBg.head + 1)
    out.bg_retry = CaveBg.retryIn
    out.bg_replans = CaveBg.stat.replan
    out.mask_rebuilds = NightMask.genTotal
    out.light_resets = MCFBlocks.LightGrid.resetCount
    out.phase = tostring(State.phase or "idle")
    out.dim = tonumber(State.dim) or 0
    out.store_total = tonumber(Store.count) or 0
    out.store_segments = tonumber(Store.segments or State.segments) or 0
    out.store_rev = tonumber(Store.rev) or 0
    out.batch = tonumber(State.batch) or 0
    out.batches = tonumber(State.batches) or 0
    if State.phase == "live" then
        out.progress_pct = 100
    elseif (tonumber(State.batches) or 0) > 0 then
        out.progress_pct = math.floor((tonumber(State.batch) or 0) * 100 / State.batches + 0.5)
    else
        out.progress_pct = 0
    end
    local B = MCFBlocks.Batching
    local solid = (type(B) == "table" and type(B.solid) == "table") and B.solid or {}
    out.render_controls = tonumber(Render.count) or 0
    out.solid_controls = tonumber(solid.count) or 0
    out.solid_cells = tonumber(solid.cells) or 0
    out.cell_controls = math.max(0, out.render_controls - out.solid_controls)
    out.rendered_cells = out.cell_controls + out.solid_cells
    out.pool_solid = type(solid.pool) == "table" and #solid.pool or 0
    out.pool_solid_cap = (type(B) == "table" and type(B.SolidPoolCap) == "function") and B.SolidPoolCap() or 0
    out.cache_reuse_solid = tonumber(solid.hits) or 0
    out.cache_created_solid = tonumber(solid.created) or 0
    out.cache_return_solid = tonumber(solid.returns) or 0
    out.cache_drop_solid = tonumber(solid.drops) or 0
    local caveLiveBatch = 0
    if type(B) == "table" and type(B.CavePoolStats) == "function" then
        local cp, cb, cc, cs, cm = B.CavePoolStats()
        out.pool_cave = cp or 0
        out.cave_buckets = cb or 0
        out.cave_controls = cc or 0
        out.cave_spawned = cs or 0
        out.cave_moved = cm or 0
        caveLiveBatch = cc or 0
    else
        out.pool_cave, out.cave_buckets, out.cave_controls, out.cave_spawned, out.cave_moved = 0, 0, 0, 0, 0
    end
    if type(CaveBg) == "table" then
        out.cave_bg_pool = tonumber(CaveBg.freeCount) or 0
        out.cave_bg_live = math.max(0, (tonumber(CaveBg.count) or 0) - out.cave_bg_pool)
        out.cave_bg_max = tonumber(CaveBg.MAX_EFFECTS) or 0
        local st = type(CaveBg.stat) == "table" and CaveBg.stat or {}
        out.cave_bg_spawned = tonumber(st.spawned) or 0
        out.cave_bg_moved = tonumber(st.moved) or 0
        out.cave_bg_failed = tonumber(st.failed) or 0
    end
    local npool = 0
    if type(NightMask) == "table" and type(NightMask.pool) == "table" then
        local _, rec
        for _, rec in ipairs(NightMask.pool) do if rec then npool = npool + 1 end end
    end
    out.pool_night = npool
    out.night_active = (type(NightMask) == "table" and tonumber(NightMask.activeCount)) or 0
    if type(ZoomLod) == "table" then
        out.lod_level = tonumber(ZoomLod.level) or 0
        out.lod_stride = tonumber(ZoomLod.stride) or 1
        out.mask_mode = tostring(ZoomLod.maskMode or "full")
        out.block_lod_on = ZoomLod.blockLodOn == true
    else
        out.lod_level, out.lod_stride, out.mask_mode, out.block_lod_on = 0, 1, "full", false
    end
    if type(NightMask) == "table" and type(NightMask.state) == "table" then
        local st = NightMask.state
        out.light_on = (st.blockLight ~= nil) or (type(st.lights) == "table" and #st.lights > 0)
        out.light_on = NightMask.maskEnabled and (NightMask.BlockLight.enabled or #st.lights > 0)
        out.light_on = false
    end
    local cs = {}
    if type(Render.CacheStats) == "function" then cs = Render.CacheStats() or {} end
    out.def_count = cs.defs or 0
    out.sprite_map = cs.sprites or 0
    out.atlas_count = cs.atlas or 0
    out.colour_cache = cs.colours or 0
    out.side_cache = cs.side or 0
    out.tie_cache = cs.ties or 0
    out.failed_sprites = cs.failed or 0
    out.module_stale = cs.stale or DbgCount(Render.stale)
    out.scan_left = tonumber(Render.scanLeft) or 0
    out.cull_left = tonumber(Render.cullLeft) or 0
    out.retry_in = tonumber(Render.retryIn) or 0
    out.scan_dirty = Render.scanDirty == true
    out.batch_active = Render.batchActive == true
    out.solid_active = solid.active == true
    out.cave_batch_active = caveLiveBatch > 0
    local vr = Render.viewRect
    if type(vr) == "table" then
        out.view_c1, out.view_c2, out.view_r1, out.view_r2 = vr[1], vr[2], vr[3], vr[4]
    end
    local n, loopRec, st
    for n = 1, #dbgNames do
        local key = dbgNames[n]
        loopRec = dbg.loops[key]
        st = DbgWinStats(loopRec.cost)
        out["cb_" .. key .. "_cur"] = st.cur
        out["cb_" .. key .. "_avg"] = st.avg
        out["cb_" .. key .. "_max"] = st.max
        local winRec = dbg.render[key]
        local rp = (key == "onupdate" and "upd") or (key == "ondraw" and "draw") or nil
        if rp ~= nil then
            DbgExportWindow(out, rp .. "_dur", DbgWinStats(winRec.dur))
            DbgExportWindow(out, rp .. "_lat", DbgWinStats(winRec.lat))
        end
    end
    local wr = dbg.render.onupdate
    out.upd_work_cur = wr.work
    out.upd_rate_cur = wr.rate
    out.draw_work_cur = 0
    out.draw_rate_cur = nil
    return out
end
function MCFBlocks.OnUpdate(timeDelta)
    if MCFScriptDisabled() then
        if type(NightMask) == "table" and type(NightMask.HideAll) == "function" then NightMask.HideAll() end
        return
    end
-- 维度切换的清理放在显示帧：和控件的创建 / 删除同一个上下文，删除不会丢。
    if State.pendingDim ~= nil then
        ApplyPendingDim()
        if type(Render.SweepStale) == "function" then Render.SweepStale() end
        return
    end
-- 每帧小预算复核：补删物理帧里可能没删掉的孤儿控件（换维度 / 换图残留）
    if type(Render.SweepStale) == "function" then Render.SweepStale() end
    if not State.renderOn then return end
-- warm 阶段也要画：先把控件建出来，框架看到这边真画出来了才交接，
-- 所以这里不能只认 live。
    if State.phase ~= "live" and State.phase ~= "warm" then return end
    if not Render.enabled then return end
    if not Grid.IsReady() then
        if type(NightMask) == "table" and type(NightMask.HideAll) == "function" then NightMask.HideAll() end
        return
    end
-- 鼠标格每帧算一次，透视模式 2 靠它决定哪些矿露出来
    local mcol, mrow = Grid.MouseCell()
    Render.SetMouseCell(mcol, mrow)
    local colFrom, colTo, rowFrom, rowTo = Grid.ViewExtents(1)
-- 缩放分级：按视野跨度判定黑幕粗化 / 关闭档位与背景合批档位
    if type(ZoomLod) == "table" and type(ZoomLod.Update) == "function" then ZoomLod.Update() end
    local sampling = dbg.active -- 分段统计仅随面板启用
    local t0, t1, t2, t3, t4, t5 -- 光照、方块、黑幕、动画、背景的计时边界
    if sampling then t0 = Now() end
    local mode, x1, y1, x2, y2, span = NightMask.Prepare() -- 本次回调共用的视野与遮罩模式
    if sampling then t1 = MCFBlocks.DebugRenderBegin() end
    Render.Frame(colFrom, colTo, rowFrom, rowTo)
    if sampling then t2 = MCFBlocks.DebugRenderEnd() end
    NightMask.Frame(mode, x1, y1, x2, y2, span)
    if sampling then t3 = Now() end
    Render.TickAnimation()
    if sampling then t4 = Now() end
    CaveBg.Frame(colFrom, colTo, rowFrom, rowTo)
    if sampling then
        t5 = Now()
        RecordStage("light", t0, t1)
        RecordStage("mask", t2, t3)
        RecordStage("animation", t3, t4)
        RecordStage("background", t4, t5)
        RecordStage("total", t0, t5)
    end
end
function MCFBlocks.OnDraw()
    if MCFScriptDisabled() then return end
end
-- 离开战局：删掉自己建的控件，状态归零，下一局 Load 重新拉一遍布局
function MCFBlocks.Cleanup()
    if MCFScriptDisabled() then return end
    if type(ZoomLod) == "table" and type(ZoomLod.Reset) == "function" then ZoomLod.Reset() end
    Render.Clear()
    if type(Rock) == "table" and type(Rock.Reset) == "function" then Rock.Reset() end
    Render.enabled = false
    Render.needDefs = false
    Render.dimRockWarned = false
    State.pendingDim = nil
    Store.type = {}
    Store.layer = {}
    Store.stride = 0
    Store.count = 0
    Store.segments = 0
    if type(MCFBlocks.DebugReset) == "function" then MCFBlocks.DebugReset() end
    State.phase = "layout"
    State.batch = 1
    State.batches = 0
    State.segments = 0
    State.pass = 1
    State.expected = 0
    State.catchupBatch = 1
    State.lastCatchup = 0
    State.removedSeq = 0
    State.placedSeq = 0
    State.lastRemoved = 0
    State.lastPlaced = 0
    State.lastDefs = 0
    State.lastRefresh = 0
    State.lastXray = 0
    State.lastHidden = 0
    State.lastFlow = 0
    State.lastTry = -1000
    State.lastNight = -1000
    State.nightOff = nil
-- 镜像自愈状态一并归零（同 Load：跨局的连续不符次数 / 重建进度没有意义）
    State.lastCount = 0
    State.countFrame = -1
    State.countDone = false
    State.countBlocks = 0
    State.countPredicted = 0
    State.countLogging = nil
    State.extraChecks = 0
    State.missingChecks = 0
    State.pausedLogged = false
    State.rebuildPending = false
    State.rebuildBatch = 1
    State.rebuildTries = 0
    State.rebuildGaveUp = false
    State.lastRebuild = -1000
    State.lastRebuildStep = 0
-- 新一局维度要重新对齐：玩家可能一进来就在下界/末地
    State.dimSynced = false
end
