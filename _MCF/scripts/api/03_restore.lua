-- restore：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.world_runtime -- 本机模块上下文
function Grid.Api.OnUpdate(frame)
-- ★ 本局身份 + 新局初始化：必须排在一切读 data 的步骤之前（同步规范 §5.2）。
--   data.mcfFrame 也要先写：下面每个模块都按它取"当前帧"。
--   ApplyBattleInit 内部先 EnsureBattle 再决定要不要清共同表 / 复位投票，
--   两者都只在第一次物理 Update 生效 —— Load 阶段 data 还没被引擎恢复，
--   在那里做的判断和写入都不算数。
    if type(data) == "table" and type(frame) == "number" then
        data.mcfFrame = frame
        MCF_Invoke(Grid.Api.ApplyBattleInit, frame)
    end
    MCF_Invoke(Grid.Api.FlushOutbox)
-- 快捷键绑定从存档恢复：以前没有任何地方调用 KB.EnsureLoaded，
-- 玩家在面板里改过的键每局都被默认值盖回去（KB.bindings 恒空）。
    local KBBind = Grid.Keybinds
    if type(KBBind) == "table" and type(KBBind.EnsureLoaded) == "function" then
        MCF_Invoke(KBBind.EnsureLoaded)
    end
-- MSF 设置框架：驱动 SDK 重试队列，尚未注册时定期重探（与面板值保持同步）
    if type(MCF_MSF) == "table" and type(MCF_MSF.Pump) == "function" then
        MCF_Invoke(MCF_MSF.Pump, frame)
    end
-- 方块 -> 物品的入队掉落：只有共同挖掘上下文（Actions.shared）会直接生成，
-- 其余的 Queue（树叶、液体冲刷、群系广播删除等）以前永远没人排空 ——
-- 这里补一次每帧排空（空队列立即返回，零成本）。
    if type(Grid.ItemsBridge) == "table" and type(Grid.ItemsBridge.Flush) == "function" then
        MCF_Invoke(Grid.ItemsBridge.Flush)
    end
    __MCF_SCOPE.Util.frame = frame
-- 加载界面改由引擎 OnUpdate（显示帧）驱动，物理帧这里不再调用 Grid.Load.Update
-- 共同帧号写进 data：模式层（饥饿游戏收缩区 / 床战虚空）与其它模块
-- 都靠 data.mcfFrame 判断"现在第几帧"，而不是各端各自的本地帧。
    if type(data) == "table" then data.mcfFrame = frame end
-- 帧号幂等门：同一帧不重复算
    if Grid.Api.lastFrame ~= nil and frame <= Grid.Api.lastFrame then return end
    Grid.Api.lastFrame = frame
-- TNT 延迟点火 / 兜底引信：共同表里的到期条目在这里复核并点火
-- （按"维度 + 格子放置版本 + 到期帧"三项比对，点错目标的旧路径已删除）
    if type(Grid.Explosion) == "table" and type(Grid.Explosion.Step) == "function" then
        MCF_Invoke(Grid.Explosion.Step, frame)
    end
-- 重进广播的重删请求：已随原版地形删除逻辑整体移除。
    __MCF_SCOPE.GridGrid.TryBuild()
-- 维度注册：把本端新登记的声明在本帧写进 data，索引在此刻冻结。
-- 必须早于地形还原与生成：拓展模组拿到的索引是它们注册方块 / 地形的前提。
    if Dim ~= nil and type(Dim.Materialise) == "function" then
        MCF_Invoke(Dim.Materialise)
    end
-- 结构注册：与维度同理，定义物化进 data 之后各端才有一致的结构表
    if Structure ~= nil and type(Structure.Materialise) == "function" then
        MCF_Invoke(Structure.Materialise)
    end
-- 蓝图定义同理：物化后各端才能对同一份图案做成形 / 拆除判定
    if Blueprint ~= nil and type(Blueprint.Materialise) == "function" then
        MCF_Invoke(Blueprint.Materialise)
    end
-- 维度视图切换：事件只排标记，真正清控件 / 换表在这里做
    if Dim ~= nil and Dim.Switch ~= nil then
        MCF_Invoke(Dim.Switch.Frame)
    end
-- 第一帧判定（用户规则）：
    if Grid.Api.firstSeenFrame == nil then
        Grid.Api.firstSeenFrame = tonumber(frame) or 0
    end
    if not Grid.Api.terrainRestored and __MCF_SCOPE.GridGrid.IsReady() then
        if Grid.Api.RestoreTerrain() then
            Grid.Api.terrainRestored = true
-- 恢复成功：中途加入的"首帧缓存地形"流程也没必要跑了
            Grid.Api.lateJoinPending = false
            Grid.Api.lateJoinDone = true
-- 主世界好了再补扩展维度：各自独立成败，失败的那一维留给生成器重建
            if type(Grid.Api.RestoreDims) == "function" then
                MCF_Invoke(Grid.Api.RestoreDims)
            end
-- 原版地形删除逻辑已整体移除，重进只还原、不再删任何方块。
        elseif Grid.Api.IsGameStarted() then
-- ★ 共同快照可能还在路上（重进 / 中途加入是异步恢复）：等待窗口内不落"已还原"，
--   下一帧继续试。以前第一次读不到就永久放弃还原，快照一迟到整张地图就被
--   重建成新地形（连带经验账本从零开始）。
            if (tonumber(Grid.Api.battleWaitLeft) or 0) > 0 then
                Grid.Api.terrainRestored = false
            else
                Grid.Api.terrainRestored = true
                __MCF_SCOPE.Util.LogBoth("no terrain for this match in data, generating a new one", L"[MCF] data 里没有本局地形，按新局生成")
            end
        end
    end
-- 重进视图自愈：地形落定后按共同记录把本机视图切回离开时的维度
    if Dim ~= nil and type(Grid.Api.RestoreLocalDim) == "function" then
        MCF_Invoke(Grid.Api.RestoreLocalDim, frame)
    end
-- 维度地形按需初始化：会话存在时才推地形，没有会话时本调用立即返回
    if Dim ~= nil and Dim.Init ~= nil then
        MCF_Invoke(Dim.Init.Frame, frame)
    end
-- 方块系统登记的物品事件：每个物理帧批量送给物品系统
    if Grid.ItemsBridge ~= nil and type(Grid.ItemsBridge.Flush) == "function" then
        Grid.ItemsBridge.Flush()
    end
-- 重进 / 中途加入：按共同 data 把模式层的本机效果补齐（幂等）。
-- 只在第一次看到"地形来自 data"时做一次，避免每帧重复乘挖掘倍率。
    if Grid.Api.terrainFromData == true and Grid.Api.modeRestored ~= true then
        Grid.Api.modeRestored = true
        if Grid.Mode ~= nil and type(Grid.Mode.Restore) == "function" then
            MCF_Invoke(Grid.Mode.Restore)
        end
    end
-- 玩家挖/放方块的 data 记录：网格就绪后补做一次重放（中途加入用）
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.Step) == "function" then
        Grid.BlockSync.Step(frame)  -- F1: 传物理帧号，重试队列的超时计时要用
    end
-- 蓝图缓存：data 恢复 / 方块重放后重建 NoCollide 与 fill 查询表
    if Blueprint ~= nil and type(Blueprint.Tick) == "function" then
        MCF_Invoke(Blueprint.Tick, frame)
    end
-- 液体流动模拟：主机权威，按液体各自节奏 tick（blocks/fluid.lua）。
-- 放在 BlockSync.Step 之后：本帧刚应用的编辑先完成调度，同一帧就能 tick 到。
    if Grid.Fluid ~= nil and type(Grid.Fluid.Update) == "function" then
        MCF_Invoke(Grid.Fluid.Update, frame)
    end
-- 沙子 / 铁砧下落：液体之后推进，方块刚被放置 / 挖空的那一帧就能开始掉
    if Grid.Gravity ~= nil and type(Grid.Gravity.Update) == "function" then
        MCF_Invoke(Grid.Gravity.Update, frame)
    end
-- 世界重同步：重进/中途加入的端就绪后向房主要一份全量补发（自愈兜底）
    Grid.Api.ResyncStep(frame)
-- 发育保护：保护窗口镜像给 _MCF_actors + 保护期倒计时 HUD
    if Grid.ProtectVote ~= nil and type(Grid.ProtectVote.Update) == "function" then
        MCF_Invoke(Grid.ProtectVote.Update, frame)
    end
-- 复活时间 / 死亡掉落：把已结算的值自愈重推给 _MCF_actors
    if Grid.RespawnVote ~= nil and type(Grid.RespawnVote.Update) == "function" then
        MCF_Invoke(Grid.RespawnVote.Update, frame)
    end
    if Grid.DeathDropVote ~= nil and type(Grid.DeathDropVote.Update) == "function" then
        MCF_Invoke(Grid.DeathDropVote.Update, frame)
    end
-- 空间遮罩：饥饿游戏强制关闭（需求硬规则）+ 本机开关自愈重推。
-- 必须在 Grid.Mode.Update 之前：模式层那边每帧推进收缩区，遮罩开关不该等它。
    if Grid.MaskVote ~= nil and type(Grid.MaskVote.Update) == "function" then
        MCF_Invoke(Grid.MaskVote.Update, frame)
    end
-- 模式专属逻辑：饥饿游戏的收缩区掉血 / 起床战争的虚空判死
    if Grid.Mode ~= nil and type(Grid.Mode.Update) == "function" then
        MCF_Invoke(Grid.Mode.Update, frame)
    end
-- 生物：起床战争在 BW.Update 里推进；其它模式统一在这里推进（村民巡逻 / 交易补货）
    if type(MCFMob) == "table" and type(MCFMob.Update) == "function" then
        local modeId = (Grid.Mode ~= nil and type(Grid.Mode.Current) == "function")
            and Grid.Mode.Current() or "survival"
        if frame == 250 and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Mobs] gate mode=" .. tostring(modeId)
                .. " animals=" .. tostring(type(MCFAnimals) == "table")
                .. " monsters=" .. tostring(type(MCFMonsters) == "table")
                .. " mob=" .. tostring(type(MCFMob) == "table"))
        end
        if modeId ~= "bedwars" then
            -- 动物与生物同帧推进：先补生成，再让 MCFMob 统一走行为与物理
            if type(MCFAnimals) == "table" and type(MCFAnimals.Update) == "function" then
                MCF_Invoke(MCFAnimals.Update, frame)
            end
            -- 怪物补生成要在 MCFMob.Update 之前：本帧撒下的怪同一帧就能走行为
            if type(MCFMonsters) == "table" and type(MCFMonsters.Update) == "function" then
                MCF_Invoke(MCFMonsters.Update, frame)
            end
            if type(MCFGolem) == "table" and type(MCFGolem.Update) == "function" then
                MCF_Invoke(MCFGolem.Update, frame)
            end
            if type(MCFMelonPumpkin) == "table" and type(MCFMelonPumpkin.Update) == "function" then
                MCF_Invoke(MCFMelonPumpkin.Update, frame)
            end
            MCF_Invoke(MCFMob.Update, frame)
        end
    end
-- 自然村民：待生成队列 + 清理失效的交易打开记录（全端确定性写 data）
    if type(MCFVillagers) == "table" and type(MCFVillagers.Update) == "function" then
        MCF_Invoke(MCFVillagers.Update, frame)
    end
-- 本局群系种子重新喂给群系模组（grassmap 通道，幂等）。模组没就绪就
-- 下一帧再试；没装模组 / 旧存档没这个字段就直接标记完成不再空转。
    if Grid.Api.terrainFromData == true and Grid.Api.biomeSeedPushed ~= true then
        local w = type(data) == "table" and data.mcfWorld or nil
        local persisted = (type(w) == "table") and tonumber(w.biomeSeed) or nil
        if persisted == nil then
            Grid.Api.biomeSeedPushed = true
        elseif Grid.BiomeBridge ~= nil and type(Grid.BiomeBridge.Probe) == "function" then
            local present = Grid.BiomeBridge.Probe()
            if present == false then
                Grid.Api.biomeSeedPushed = true
            elseif present == true
                and Grid.BiomeBridge.RefreshGrass(persisted) then
                Grid.Api.biomeSeedPushed = true
                __MCF_SCOPE.Util.LogBoth("biome seed restored from data: " .. tostring(persisted),
                    L"[MCF] 群系种子已按存档恢复: ", tostring(persisted))
            end
        end
    end
-- 种子自愈：重进端可能在本局种子恢复之前就已经按 0 摇过一次分带
-- （grassReady=true），之后才把存档种子推过来。这里每 50 帧核对一次
-- "当前分带是按哪颗种子算的"，不一致就让群系模组重算——否则树种、树形
-- 仍会和房主端分叉（用户反馈 3：客户端树木明显不一致）。
    if type(data) == "table" and type(data.mcfWorld) == "table"
        and Grid.BiomeBridge ~= nil and Grid.BiomeBridge.grassReady == true then
        local wantSeed = tonumber(data.mcfWorld.biomeSeed) or 0
        if wantSeed ~= 0 and Grid.BiomeBridge.appliedSeed ~= wantSeed
            and (tonumber(frame) or 0) % 50 == 0 then
            Grid.BiomeBridge.RefreshGrass(wantSeed)
        end
    end
    if Grid.Api.lateJoinPending and __MCF_SCOPE.GridGrid.IsReady() then
        Grid.Api.lateJoinPending = false
        local ok, err = MCF_Invoke(Grid.Api.RejoinTerrain, frame)
        if not ok then
            __MCF_SCOPE.Util.LogBoth("late join first-frame handling failed: " .. tostring(err), L"[MCF] 中途加入首帧处理失败 ", tostring(err))
            Grid.Api.lateJoinDone = true
            if Grid.Api.lateJoinShowLoad then
                MCF_Invoke(Grid.Load.Show)
                Grid.Api.lateJoinShowLoad = false
            end
        end
        return
    end
-- 原版地形快照（Terrain.Clear.Cache）已随删除逻辑整体移除。
-- 地形取样（TerrainSample）仍然直接读本机引擎地形，不受影响。
-- 投票计时：投票期间生成流水线停在这一步，倒计时/结算必须每帧走
    if Vote ~= nil and Vote.Update ~= nil then
        MCF_Invoke(Vote.Update, frame)
    end
-- 详情投票：到点兜底结算 / 房主全员投完提前结算
    if Grid.DetailVote ~= nil and type(Grid.DetailVote.Update) == "function" then
        MCF_Invoke(Grid.DetailVote.Update, frame)
    end
-- 开局地形流水线：扫描 → 缓存地面段 → 两段投票 → 铺方块
    if __MCF_SCOPE.GridGrid.IsReady() and not __MCF_SCOPE.TerrainSample.done then
        Grid.Api.StepGeneration(frame)
    end
-- 非延迟路径的"生成完成后补删"已随删除逻辑整体移除。
-- 方块铺完再分帧撒矿
    if __MCF_SCOPE.GridGrid.IsReady() and __MCF_SCOPE.TerrainSample.done and not Ore.Generate.done then
        Ore.Generate.Start()
        local ok, err = MCF_Invoke(Ore.Generate.Step, __MCF_SCOPE.Config.OreSeedsPerFrame)
        if not ok then
            if not Grid.Api.oreErrorLogged then
                Grid.Api.oreErrorLogged = true
                __MCF_SCOPE.Util.LogBoth("ore generation failed: " .. tostring(err), L"[MCF] 矿物生成失败: ", tostring(err))
            end
            __MCF_SCOPE.Util.ErrorRate("ore", "ore generate failed: " .. tostring(err))
        end
    end
-- 地形 + 矿都好了：分帧做模式专属布点（饥饿箱子 / 床战床）
    if __MCF_SCOPE.GridGrid.IsReady() then
        Grid.Api.StepModePost(frame)
    end
    if Blocks ~= nil then
-- 生成完成：打开渲染闸门，开始建方块控件（加载界面第 4 段）
-- 渲染已经交给 _mcf_blocks 模块时别再开，否则框架会重建一套控件，
-- 和模块画在同一格上（两套贴图叠着闪）
        if __MCF_SCOPE.TerrainSample.done and Ore.Generate.done
            and Blocks.Render ~= nil and Blocks.Render.handedOver ~= true
            and Blocks.Render.gate ~= true then
            Blocks.Render.SetGate(true)
            __MCF_SCOPE.Util.LogBoth("block render gate opened: blocks=" .. tostring(Blocks.Total()), L"[MCF] 方块渲染闸门打开: 方块数 ", Blocks.Total())
        end
-- 地形和矿都生成完，开始记"之后新放的方块"（群系模组的草皮变化/树苗/树）。
-- 之前不记是因为铺地形那几万格已经包含在方块模块启动时的全量拉取里了。
        if __MCF_SCOPE.TerrainSample.done and Ore.Generate.done and Blocks.logPlacements ~= true then
            Blocks.logPlacements = true
            Blocks.placeLogForced = true
            __MCF_SCOPE.Util.LogBoth("started recording newly placed blocks", L"[MCF] 已开始记录新放置的方块")
        end
-- 地形 + 矿都完成：把**整张方块表**写进 data（重进游戏时首帧还原）
        if __MCF_SCOPE.TerrainSample.done and Ore.Generate.done then
-- 世界已经完整（自己铺的 / 快照还原的）：从现在起本机快照可信
            Grid.Api.worldTrusted = true
-- 还原时"还没注册"的方块类型（群系模组要晚一帧才注册）在这里补上：
-- 注册一到就把格子认领回来，别让草皮一直空着
            if Blocks.ResolvePendingTypes ~= nil then
                MCF_Invoke(Blocks.ResolvePendingTypes, frame)
            end
            Grid.Api.MaybeSnapshot(frame)
        end
-- 看门狗：渲染交给模块之后，模块每 30 帧会报一次自己画了多少控件
-- （mcf_blocks_module_live）。如果接管了却一直没画出东西，
-- 说明模块那边卡住/报错了，这里把渲染接回来，别让整张地图永久空白。
        if Blocks.Render ~= nil and Blocks.Render.handedOver == true then
            local live = Blocks.Render.moduleLive or 0
            local at = Blocks.Render.moduleLiveFrame or 0
            if live < 1 and (frame - at) > 240 then
                Blocks.Render.handedOver = false
                Blocks.Render.moduleLive = nil
                Blocks.Render.moduleLiveFrame = nil
                Blocks.Render.SetGate(true)
                __MCF_SCOPE.Util.LogBoth("blocks module drew no controls for 240 frames, framework takes rendering back", L"[MCF] 方块模块 240 帧没有画出控件，框架把渲染接回来")
            end
        end
    end
-- 鼠标当前位置（只读本机，不写共享状态）
    local mcol, mrow = __MCF_SCOPE.GridGrid.MouseCell()
    if mcol ~= nil then
        __MCF_SCOPE.Input.lastCell = { col = mcol, row = mrow }
    end
    __MCF_SCOPE.Hud.Update()
-- 切维度回执的收尾：目标维度生成完再补一条"真实方块数"（见文件下方 DimHudStep）
    if type(Grid.Api.DimHudStep) == "function" then
        local okHud, hudErr = MCF_Invoke(Grid.Api.DimHudStep, frame)
        if not okHud then
            __MCF_SCOPE.Util.ErrorRate("dimhud", "dim hud step failed: " .. tostring(hudErr))
        end
    end
end
-- 调试面板开启时取本机时间，用于方块渲染段计时
local function DebugNow()
    local M = Grid.DebugMetrics
    if M == nil or M.active ~= true then return nil end
    return M.Now and M.Now() or nil
end
-- 渲染帧：网格线、地形轮廓、方块贴图（一半）都在这里处理
-- 方块分两半：halfA 在这里画，halfB 交给 OnDraw 那个渲染线程画
function Grid.Api.OnDrawFrame(timeDelta)
    if not __MCF_SCOPE.GridGrid.IsReady() then return end
-- 先把鼠标格同步一份给透视模块（它在渲染线程里也要读）
    Ore.Xray.UpdateMouse()
    local tRender = DebugNow()
    local cRender, dRender = 0, 0
    if tRender ~= nil then
        cRender = (Blocks.Render ~= nil and Blocks.Render.createdTotal) or 0
        dRender = (Blocks.Render ~= nil and Blocks.Render.deletedTotal) or 0
    end
    local ok, err = MCF_Invoke(Blocks.Render.FrameOnUpdate, timeDelta)
    if tRender ~= nil then
        local tEnd = DebugNow()
        if tEnd ~= nil then
            local nc = (Blocks.Render ~= nil and Blocks.Render.createdTotal) or 0
            local nd = (Blocks.Render ~= nil and Blocks.Render.deletedTotal) or 0
            Grid.DebugMetrics.RecordCoreRender("onupdate", tRender, tEnd, (nc - cRender) + (nd - dRender))
        end
    end
    if not ok then __MCF_SCOPE.Util.ErrorRate("blocks", "block render failed: " .. tostring(err)) end
-- 闭合空间遮罩：渲染交接给模块后框架管线是关的，这一层自己建控件画（见 blocks/mask_draw.lua）
    if Blocks.MaskDraw ~= nil then
        ok, err = MCF_Invoke(Blocks.MaskDraw.Frame)
        if not ok then __MCF_SCOPE.Util.ErrorRate("maskdraw", "mask overlay failed: " .. tostring(err)) end
    end
-- 挖掘：推进度 + 盖裂纹遮罩（纯本机）
    ok, err = MCF_Invoke(Blocks.Mining.Frame, timeDelta)
    if not ok then __MCF_SCOPE.Util.ErrorRate("mining", "mining frame failed: " .. tostring(err)) end
-- 沙子 / 铁砧下落：渲染帧只挪跟随贴图（连续插值），格子数据在共同物理帧里结算
    if Grid.Gravity ~= nil and type(Grid.Gravity.Frame) == "function" then
        ok, err = MCF_Invoke(Grid.Gravity.Frame, timeDelta)
        if not ok then __MCF_SCOPE.Util.ErrorRate("gravity", "gravity frame failed: " .. tostring(err)) end
    end
-- 鼠标方块选框：先算好 active，附近网格线才知道要不要让出鼠标格高亮
    if Grid.Selection ~= nil then
        ok, err = MCF_Invoke(Grid.Selection.Draw)
        if not ok then __MCF_SCOPE.Util.ErrorRate("selection", "selection draw failed: " .. tostring(err)) end
    end
-- 连锁破坏预览（需求 2026-11-23）：按住 F 时给可连锁方块画白框。
-- 纯本机只读渲染，和选框一样放在渲染帧里做（控件建在世界帧）。
    if Blocks.Chain ~= nil and type(Blocks.Chain.Draw) == "function" then
        ok, err = MCF_Invoke(Blocks.Chain.Draw)
        if not ok then __MCF_SCOPE.Util.ErrorRate("chainpreview", "chain preview draw failed: " .. tostring(err)) end
    end
-- 鱼线：钓鱼竿鱼饵 → 竿手（scripts/fishing_rod.lua；放在 DrawEnabled 门之前，
-- 关掉网格线显示时鱼线仍然要画）
    if Grid.Rod ~= nil and type(Grid.Rod.Draw) == "function" then
        ok, err = MCF_Invoke(Grid.Rod.Draw, timeDelta)
        if not ok then __MCF_SCOPE.Util.ErrorRate("roddraw", "rod line draw failed: " .. tostring(err)) end
    end
    if not __MCF_SCOPE.Config.DrawEnabled then return end
    ok, err = MCF_Invoke(Grid.Draw.Draw, timeDelta)
    if not ok then __MCF_SCOPE.Util.ErrorRate("draw", "draw frame: " .. tostring(err)) end
    ok, err = MCF_Invoke(Grid.Nearby.Draw, timeDelta)
    if not ok then __MCF_SCOPE.Util.ErrorRate("nearby", "nearby frame: " .. tostring(err)) end
    ok, err = MCF_Invoke(Grid.Marks.Draw, timeDelta)
    if not ok then __MCF_SCOPE.Util.ErrorRate("marks", "marks frame: " .. tostring(err)) end
-- 地形调试描线：默认是关的，关着的时候连函数调用与计数器复位都省掉
    if Terrain.Draw ~= nil and Terrain.config ~= nil and Terrain.config.DebugDraw then
        ok, err = MCF_Invoke(Terrain.Draw.Frame, timeDelta)
        if not ok then __MCF_SCOPE.Util.ErrorRate("terrain", "terrain draw frame: " .. tostring(err)) end
    end
-- 矿物透视模式 2：鼠标附近的矿石方框
    ok, err = MCF_Invoke(Ore.Xray.Draw, timeDelta)
    if not ok then __MCF_SCOPE.Util.ErrorRate("xray", "xray draw failed: " .. tostring(err)) end
end
-- 渲染线程：引擎未公开的 OnDraw 回调，和 OnUpdate 同为渲染时机但另一个线程。
-- 这里负责画另一半方块（棋盘格分区的 halfB），并顺带剔除这一半视野外的控件。
-- 两半各写各的表，共享的只有只读的 Blocks.map 和一份视野矩形快照。
function Grid.Api.OnDraw(timeDelta)
    if not __MCF_SCOPE.GridGrid.IsReady() then return end
    local tDraw = DebugNow()
    local cDraw, dDraw = 0, 0
    if tDraw ~= nil then
        cDraw = (Blocks.Render ~= nil and Blocks.Render.createdTotal) or 0
        dDraw = (Blocks.Render ~= nil and Blocks.Render.deletedTotal) or 0
    end
    local ok, err = MCF_Invoke(Blocks.Render.FrameOnDraw, timeDelta)
    if tDraw ~= nil then
        local tEnd = DebugNow()
        if tEnd ~= nil then
            local nc = (Blocks.Render ~= nil and Blocks.Render.createdTotal) or 0
            local nd = (Blocks.Render ~= nil and Blocks.Render.deletedTotal) or 0
            Grid.DebugMetrics.RecordCoreRender("ondraw", tDraw, tEnd, (nc - cDraw) + (nd - dDraw))
        end
    end
    if not ok then __MCF_SCOPE.Util.ErrorRate("draw2", "onDraw half failed: " .. tostring(err)) end
end
-- 离开对局回菜单：先把**当前世界**写成快照，再清本地表。
function Grid.Api.OnCleanup()  -- 离开只清本地对象 共同快照只允许物理帧更新
    Grid.Api.Reset()
end
-- 新一局：让物品模组把上一局留在地上的掉落物清空，并由它广播给所有端。
function Grid.Api.ResetItemsForNewMatch()
    if type(MCF_CallScript) ~= "function" then return end
    local ok, err = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_items_reset_match", { false }, nil)
    if not ok and type(__MCF_SCOPE.Util.Log) == "function" then
        __MCF_SCOPE.Util.Log("items reset failed: " .. tostring(err))
    end
end
-- 重开战局：引擎会清控件，本地表也要清
function Grid.Api.OnRestart()
    Grid.Api.Reset()
-- ★ 明确的新局事件：只置空 + 打旗标，**不建表**（同步规范 §5.2 的 OnRestart 口径）。
--   标记留给第一次物理 Update 的 EnsureBattle 去补建，那时 data 已经清过一遍；
--   这里补建只会留下一张"没经过引擎清洗"的旧形状。
    if type(data) == "table" then
        data.mcfBattle = nil
        data.mcfBattleNew = true
-- 黑夜机制：上一局的昼夜锚点、调试光开关与调试时间偏移作废（新局从完整白天重新计时）
        data.mcfNightAnchor = nil
        data.mcfNightLights = nil
        data.mcfNightDebugOffset = nil
    end
    Grid.Api.battleFresh = nil
    Grid.Api.battleReady = false
-- 旁观者维度面板：换局连控件带状态一起拆（引擎也会清控件，这里先拆一次更干净）
    if Dim ~= nil and type(Dim.Observer) == "table"
        and type(Dim.Observer.Reset) == "function" then
        MCF_Invoke(Dim.Observer.Reset)
    end
-- 真正重开一局：世界序号 +1，旧地形作废（必须重新生成）
    Grid.Api.EnsureWorldSerial(true)
    Grid.Api.EnsureWorldSerial(false).terrain = nil
    Grid.Api.EnsureWorldSerial(false).terrainSerial = nil
    Grid.Api.EnsureWorldSerial(false).terrainRevision = nil
    Grid.Api.EnsureWorldSerial(false).terrainCount = nil
-- 扩展维度地形与世代号一起作废：新局的维度世界必须重新生成
    Grid.Api.EnsureWorldSerial(false).dims = nil
    Grid.Api.EnsureWorldSerial(false).dimsSerial = nil
    Grid.Api.dimSnapshotRevision = nil
    Grid.Api.snapshotDimCursor = nil
    Grid.Api.terrainRestored = false
    Grid.Api.terrainFromData = false
    Grid.Api.terrainExported = false
    Grid.Api.snapshotRevision = nil
    Grid.Api.snapshotFrame = nil
-- 换局：本端的维度声明与失败记录一起作废（data.mcfDim 由引擎按局清理）
    if Dim ~= nil and type(Dim.Reset) == "function" then
        MCF_Invoke(Dim.Reset)
    end
    if Structure ~= nil and type(Structure.Reset) == "function" then
        MCF_Invoke(Structure.Reset)
    end
    if Blueprint ~= nil and type(Blueprint.Reset) == "function" then
        MCF_Invoke(Blueprint.Reset)
    end
    if Dim ~= nil and Dim.Gen ~= nil and type(Dim.Gen.Reset) == "function" then
        MCF_Invoke(Dim.Gen.Reset)
    end
-- 新的一局：上一局的掉落物全部作废（本地清 + 广播清），
-- 必须在 OnLoad 之前做，免得 OnLoad 之后重建视图时又把旧掉落物画出来。
    Grid.Api.ResetItemsForNewMatch()
-- 新的一局：上一局登记的临时复活点全部作废（重进 / 中途加入不清，靠 data 还原）
    if Blocks ~= nil and Blocks.BedSpawn ~= nil
        and type(Blocks.BedSpawn.Reset) == "function" then
        MCF_Invoke(Blocks.BedSpawn.Reset)
    end
-- 重开战局是新的一局，不是中途加入；传 true 防止走 lateJoin 快速路径。
-- 第二个参数是新局帧号：引擎重开后会从 0 重新计数，这里显式传 1，
-- 让 Grid.Api.IsNewBattle() 一定判成新局（不能依赖重开瞬间的 frame 值）。
    Grid.Api.OnLoad(true, 1)
-- OnLoad 会把 firstSeenFrame 清空；这里显式标记"新局"，
-- 避免重开后的第一帧（frame 早已 >1）被误判成中途加入。
    Grid.Api.firstSeenFrame = 1
end
-- 回放定位 / 切图后重算
function Grid.Api.OnSeek()
    Grid.Api.ResetSyncQueues()
    Grid.BlockSync.Reset()
    Grid.Api.lateJoinPending = false
    Grid.Api.lateJoinShowLoad = false
-- 旁观者维度面板：回放定位等于换了一张图，面板与状态一并作废
    if Dim ~= nil and type(Dim.Observer) == "table"
        and type(Dim.Observer.Reset) == "function" then
        MCF_Invoke(Dim.Observer.Reset)
    end
    __MCF_SCOPE.GridGrid.Rebuild()
    __MCF_SCOPE.Cells.Clear()
    __MCF_SCOPE.Marks.Clear()
    __MCF_SCOPE.TerrainSample.Reset()
    Ore.Generate.Reset()
    Ore.Xray.Reset()
    Blocks.Clear()
    Blocks.Render.Clear()
-- 黑夜机制：黑幕控件池 / 锚点缓存 / 按键保持标记全部作废
    if MCFNight ~= nil and type(MCFNight.ResetLocal) == "function" then MCF_Invoke(MCFNight.ResetLocal) end
-- 遮罩：控件和快照都要清，不然下一局的遮罩会对不上新地图
    if Blocks.MaskDraw ~= nil and type(Blocks.MaskDraw.Clear) == "function" then
        Blocks.MaskDraw.Clear()
    end
    if Blocks.Mask ~= nil and type(Blocks.Mask.Reset) == "function" then
        Blocks.Mask.Reset()
    end
    Blocks.Mining.Reset()
    if Grid.Selection ~= nil and type(Grid.Selection.Reset) == "function" then
        Grid.Selection.Reset()
    end
-- 判图 / 回放定位：液体模拟状态整份丢掉，下一 tick 从当前地形重建
    if Grid.Fluid ~= nil and type(Grid.Fluid.Reset) == "function" then
        Grid.Fluid.Reset()
    end
    __MCF_SCOPE.Input.lastCell = nil
    Grid.Draw.LineCount = 0
    Grid.Nearby.LineCount = 0
    Grid.Nearby.lastCount = 0
    Grid.Nearby.frameTick = 1
    Terrain.Draw.Count = 0
    __MCF_SCOPE.Hud.LastText = nil
    Grid.Load.Reset()
end
function Grid.Api.Reset()
    Grid.Api.lateJoinPending = false
    Grid.Api.lateJoinShowLoad = false
    __MCF_SCOPE.Cells.Clear()
    __MCF_SCOPE.Marks.Clear()
    __MCF_SCOPE.TerrainSample.Reset()
    Ore.Generate.Reset()
    Ore.Xray.Reset()
    Blocks.Clear()
-- 换局维度复位：视图先回主世界，再把所有拓展维度的内容清空，
-- 否则下一局会带着上一局的非 0 视图维度和残留维度地形开局。
    Blocks.SetViewDim(0)
    if type(Blocks.ClearAllDims) == "function" then Blocks.ClearAllDims() end
-- 换局：上一局的初始化会话与进度文本一起作废
    if Dim ~= nil and Dim.Init ~= nil and type(Dim.Init.Reset) == "function" then
        MCF_Invoke(Dim.Init.Reset)
    end
-- 旁观者维度面板：离开对局 / 换局时状态与控件一起作废（控件已被引擎清掉时只清状态）
    if Dim ~= nil and type(Dim.Observer) == "table"
        and type(Dim.Observer.Reset) == "function" then
        MCF_Invoke(Dim.Observer.Reset)
    end
    Blocks.Render.Clear()
-- 遮罩：控件和快照都要清，不然下一局的遮罩会对不上新地图
    if Blocks.MaskDraw ~= nil and type(Blocks.MaskDraw.Clear) == "function" then
        Blocks.MaskDraw.Clear()
    end
    if Blocks.Mask ~= nil and type(Blocks.Mask.Reset) == "function" then
        Blocks.Mask.Reset()
    end
    Blocks.Mining.Reset()
    if Grid.Selection ~= nil and type(Grid.Selection.Reset) == "function" then
        Grid.Selection.Reset()
    end
-- 换局：液体模拟状态整份丢掉（源头集 / 可达集 / 消退队列 / 生长进度）
    if Grid.Fluid ~= nil and type(Grid.Fluid.Reset) == "function" then
        Grid.Fluid.Reset()
    end
    __MCF_SCOPE.Input.lastCell = nil
    Grid.Draw.LineCount = 0
    Grid.Nearby.LineCount = 0
    Grid.Nearby.lastCount = 0
    Grid.Nearby.frameTick = 1
    Terrain.Draw.Count = 0
-- 黑夜机制：换局清本机黑幕控件池 / 锚点缓存
    if MCFNight ~= nil and type(MCFNight.ResetLocal) == "function" then MCF_Invoke(MCFNight.ResetLocal) end
    __MCF_SCOPE.Hud.Unload()
    if Grid.Hotkeys ~= nil and type(Grid.Hotkeys.Unload) == "function" then
        MCF_Invoke(Grid.Hotkeys.Unload)
    end
    Grid.Load.Reset()
-- 清掉 Ctrl 的按下状态，免得换局后还"卡着"，一按 P 就误触
    if Grid.DebugDump ~= nil and Grid.DebugDump.Reset ~= nil then
        Grid.DebugDump.Reset()
    end
-- 输入模块自己也存了一份 Ctrl（Ctrl+W 用的那份），换局时一起清：
-- 否则上一局按着 Ctrl 直接结束，新局第一次按 W 就会误切胜利检查。
    if __MCF_SCOPE.Input ~= nil then
        __MCF_SCOPE.Input.ctrlDown = false
    end
end
-- 引擎入口：OnKey，返回 true = 吃掉这个键
function Grid.Api.OnKey(key, down)
-- 维度切换键先认领：只发共享事件，本机视图由物理帧切（按键里不写共享状态）
    if Grid.Api.DimKey(key, down) then return true end
    return __MCF_SCOPE.Input.OnKey(key, down)
end
-- 维度切换快捷键：返回 true = 吃掉这个键
-- 绑的是 ctrl / alt 组合；修饰键状态由 Grid.Keybinds 统一维护
-- 为什么走 CallScript：本文件在 scripts（SID）作用域里，mcf_dim_request 定义在
-- 模组根脚本（script/05_dim_api.lua）。直接取全局，在部分加载顺序下会拿到 nil，
-- 于是按键什么都不发生、也不留日志——看起来就像"快捷键坏了"。
local function DimRequest(dim)
    local target = math.floor(tonumber(dim) or -1)
    if target < 0 then return nil, "dim_nil" end
    if type(MCF_CallScript) == "function" then
        local result = MCF_CallScript(MCF_Target("_mcf"), -1, "mcf_dim_request", { target }, nil)
        if type(result) == "table" then return result, nil end
        return nil, "no_result"
    end
    if type(mcf_dim_request) == "function" then
        local ok, result = pcall(mcf_dim_request, target)
        if ok and type(result) == "table" then return result, nil end
        return nil, "call_failed"
    end
    return nil, "no_driver"
end
-- 已注册维度索引（升序、含主世界 0）：轮转顺序在所有端都一样
local function DimIndexList()
    local list = {}
    local root = Dim.Root()
    if root ~= nil then
        local order = root.order or {}
        local i
        for i = 1, #order do
            local def = root.defs[order[i]]
            if def ~= nil then list[#list + 1] = tonumber(def.index) or 0 end
        end
    end
    list[#list + 1] = Dim.OVERWORLD
    table.sort(list)
    return list
end
-- 维度名（日志 / HUD 专用）：引擎日志与 DUI 窄接口只吃 ANSI，
-- 中文名（下界 / 末地）会被写成 '?' —— 实测日志与屏幕回执都是 "??????" 这种乱码。
-- 优先用 ASCII 的 def.key（nether / end / overworld）；没有 key 时只接受纯 ASCII 的
-- name，再不行退化成 dimN。中文名只留给宽接口（LogW / DUI 宽接口）用。
local function DimAsciiName(index, def)
    if type(def) == "table" then
        local key = def.key
        if type(key) == "string" and key ~= "" and key:match("^[%w_%-]+$") ~= nil then
            return key
        end
        local raw = def.name
        if type(raw) == "string" and raw ~= "" and raw:match("^[%w_%-%s]+$") ~= nil then
            return raw
        end
    end
    return "dim" .. tostring(math.floor(tonumber(index) or 0))
end
-- 维度信息：名字 / 已铺方块数 / 地形生成状态（none|static|pending|done）
-- 只在切维度时读一遍：方块表按维度分开存（Blocks.Dims），不是当前视图也能数
local function DimInfo(index)
    local def = Dim.DefByIndex(index)
    local name = DimAsciiName(index, def)
    local blocks = 0
    if Blocks ~= nil and type(Blocks.Dims) == "table" then
        local entry = Blocks.Dims[tonumber(index) or -1]
        if entry ~= nil then blocks = tonumber(entry.count) or 0 end
    end
    local gen = "static"
    if def ~= nil and type(def.terrain) == "table" then
        gen = "pending"
        if Dim.Gen ~= nil and type(Dim.Gen.Done) == "function" then
            local ok, done = pcall(Dim.Gen.Done, index)
            if ok and done == true then gen = "done" end
        end
    end
    return name, blocks, gen
end
-- 切维度：发共享事件 + 落一行日志 + HUD 播一行（"到底切没切、有没有地形"全靠这两处现场）
-- Dimension log: one copy in log.txt AND one on the console.
-- Grid.Utils.LogBoth only writes the file (and drops the Chinese argument), so
-- the console never showed any answer to "did it switch?".
local function DimEmit(text, screen)
    if type(text) ~= "string" then text = tostring(text) end
    local wrote = false
    if type(MCFLog) == "table" then
        if type(MCFLog.Write) == "function" then
            local ok, ret = MCF_Invoke(MCFLog.Write, "", text, true)
            wrote = wrote or (ok and ret ~= false)
        end
        if screen == true and type(MCFLog.WriteKey) == "function" then
            local ok, ret = MCF_Invoke(MCFLog.WriteKey, "", text)
            wrote = wrote or (ok and ret ~= false)
        end
    end
    if wrote == false and type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
    end
    return wrote
end
-- 切维度 HUD 回执的公共出口（ASCII 窄接口，原因见 DimSwitch 里的长注释）
local function DimHudToast(ascii, seconds)
    if type(MCF_DynamicUI_Show) ~= "function" or type(MCF_Invoke) ~= "function" then
        return false
    end
    local color = nil
    if type(Colour) == "function" then
        local cok, value = pcall(Colour, 255, 236, 170, 255)
        if cok and value ~= nil then color = value end
    end
-- 中文环境：显示宽字符"已切换维度"；英文 / 俄文环境显示 ascii 明细
    if type(MCF_DuiToast) == "function" then
        local okCall, okShown = MCF_Invoke(MCF_DuiToast, "hud_dim_switched", "MCF_DIM_SWITCH",
            ascii, tonumber(seconds) or 3, color)
        return okCall == true and okShown == true
    end
    local ok, ret = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DIM_SWITCH", ascii,
        tonumber(seconds) or 3, color)
    return ok == true and ret ~= false
end
-- ★ 切维度那一刻"blocks 0 - pending"是必然的：目标维度第一次去时地形还没铺，
--   数字确实是 0，但打在屏幕上就像"切换坏了"。所以：
--   · 挂起时只播 "generating..."，不报那个 0；
--   · 等 Dim.Gen.Done(dim) 变 true 再补一条带真实方块数的回执；
--   · 超时（生成失败 / 维度没地形）就按当前状态收尾，不会永远挂着。
Grid.Api.dimHud = nil
local DIM_HUD_TIMEOUT = 2400  -- 96 秒 @25Hz
function Grid.Api.DimHudStep(frame)
-- 旁观者维度面板每帧的建 / 拆 / 刷新挂在这里：物理帧里只剩这一处会被每帧调用
    if Dim ~= nil and type(Dim.Observer) == "table"
        and type(Dim.Observer.Frame) == "function" then
        local okObs, obsErr = MCF_Invoke(Dim.Observer.Frame, frame)
        if not okObs then
            __MCF_SCOPE.Util.ErrorRate("dimobs", "observer dim frame failed: " .. tostring(obsErr))
        end
    end
    local job = Grid.Api.dimHud
    if type(job) ~= "table" then return false end
    frame = math.floor(tonumber(frame) or 0)
    local done = false
    if Dim.Gen ~= nil and type(Dim.Gen.Done) == "function" then
        local ok, value = pcall(Dim.Gen.Done, job.dim)
        done = (ok and value == true)
    end
-- 只有"有地形、会生成"的维度才值得等：没有地形规格 / 已注销的维度不存在
-- 生成完的那一刻，必须立刻按当前状态收尾，不能挂着 96 秒
    local genDef = Dim.DefByIndex(job.dim)
    local canGenerate = (genDef ~= nil and type(genDef.terrain) == "table")
    if canGenerate and not done and (frame - (tonumber(job.frame) or frame)) < DIM_HUD_TIMEOUT then
        return false
    end
    Grid.Api.dimHud = nil
    local name, blocks, gen = DimInfo(job.dim)
    local text = "dim " .. tostring(job.dim) .. " " .. tostring(name)
        .. " - blocks " .. tostring(blocks) .. " - " .. tostring(gen)
    DimHudToast(text, 4)
    DimEmit("[MCF.Dim] " .. tostring(job.source or "cycle") .. " settled: " .. text, false)
    return true
end
-- 多人局拒绝回执：中文走 lang/dui.lua 的宽词条，英文 / 俄文用下面的兜底
local function DimDeniedToast()
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local color = nil
    if type(Colour) == "function" then
        local ok, value = pcall(Colour, 255, 120, 110, 255)
        if ok and value ~= nil then color = value end
    end
    local fallback = "[MCF] Dimension switching is disabled in multiplayer"
    if type(MCF_DuiToast) == "function" then
        MCF_DuiToast("dim_mp_denied", "MCF_DIM_DENIED", fallback, 3, color)
        return true
    end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DIM_DENIED", fallback, 3, color)
    return true
end
local function DimSwitch(dim, source)
-- 旁观者：只切本机视图，不经过共享事件（没有 pid，也不该改别人的画面）。
-- 生成态 / 注册 / 禁用策略的校验在 Dim.Observer 里，未生成就拒绝且不挂回执任务。
    if Dim ~= nil and type(Dim.Observer) == "table" then
        local obs = Dim.Observer
        if type(obs.IsObserver) == "function" then
            local okObs, isObs = MCF_Invoke(obs.IsObserver)
            if okObs and isObs == true then
                local okRun, result
                if source == "cycle" and type(obs.Cycle) == "function" then
-- 轮转键在旁观者身上只走"已生成且可用"的维度，未生成的不会来打断
                    okRun, result = MCF_Invoke(obs.Cycle, 1)
                elseif type(obs.Switch) == "function" then
                    okRun, result = MCF_Invoke(obs.Switch, dim, source)
                end
                if okRun then return result end
                DimEmit("[MCF.Dim] " .. tostring(source) .. " observer path failed", true)
                return nil
            end
        end
    end
-- 多人局禁用维度切换快捷键（Ctrl+A / Alt+0/1/2）：切换发的是共享事件，
-- 所有端都会跟着切视图。传送门（I.Portal）不经过这里，不受影响。
    if type(GetGameMode) == "function" then
        local okMode, mode = MCF_Invoke(GetGameMode)
        if okMode and mode == "Multiplayer" then
            DimEmit("[MCF.Dim] " .. tostring(source) .. " denied in multiplayer", true)
            DimDeniedToast()
            return nil
        end
    end
    local from = Dim.LocalIndex()
    local result, err = DimRequest(dim)
    local ok = (result ~= nil and result.ok == true)
    local list = DimIndexList()
    local parts = {}
    local i
    for i = 1, #list do
        local name, blocks, gen = DimInfo(list[i])
        parts[#parts + 1] = tostring(list[i]) .. "=" .. name .. "/blocks" .. tostring(blocks) .. "/" .. gen
    end
    local targetName, targetBlocks, targetGen = DimInfo(dim)
    local text
    if ok then
        text = "[MCF.Dim] " .. tostring(source) .. ": " .. tostring(from) .. " -> " .. tostring(dim)
            .. " (" .. tostring(targetName) .. ") dims={" .. table.concat(parts, ",") .. "}"
    else
        text = "[MCF.Dim] " .. tostring(source) .. " failed: " .. tostring(from) .. " -> " .. tostring(dim)
            .. " err=" .. tostring(err or (result ~= nil and result.err) or "?")
            .. " dims={" .. table.concat(parts, ",") .. "}"
    end
    DimEmit(text, true)
-- HUD 回执：切完屏幕上能看到"第几维 / 多少方块 / 生成到没到"
    if (type(MCF_DynamicUI_Show) == "function" or type(MCF_DynamicUI_ShowW) == "function")
        and type(MCF_Invoke) == "function" then
        local hudAscii
        if ok and targetGen == "pending" then
-- 第一次进这个维度：地形还没铺，报 0 没有意义 —— 先播"生成中"，
-- 生成完由 Grid.Api.DimHudStep 补一条真实方块数（见上面那段说明）。
            Grid.Api.dimHud = {
                dim = dim,
                frame = math.floor(tonumber(__MCF_SCOPE.Util.frame) or 0),
                source = source,
            }
            hudAscii = "dim " .. tostring(dim) .. " " .. tostring(targetName) .. " - generating..."
        elseif ok then
            hudAscii = "dim " .. tostring(dim) .. " " .. tostring(targetName)
                .. " - blocks " .. tostring(targetBlocks) .. " - " .. tostring(targetGen)
        else
            hudAscii = "dim switch failed: " .. tostring(dim) .. " " .. tostring(targetName)
        end
        local color = nil
        if type(Colour) == "function" then
            local cok, value = pcall(Colour, 255, 236, 170, 255)
            if cok and value ~= nil then color = value end
        end
        -- ★ 中文优先：MCF_DuiToast 取 lang/dui.lua 的宽字符词条
        --   （正在生成 / 已切换 / 失败）；方块数等明细保留在日志与左上角读数里。
        --   英文 / 俄文环境继续显示 hudAscii 明细。
        if type(MCF_DuiToast) == "function" then
            local key = "hud_dim_failed"
            if ok and targetGen == "pending" then
                key = "hud_dim_generating"
            elseif ok then
                key = "hud_dim_switched"
            end
            MCF_DuiToast(key, "MCF_DIM_SWITCH", hudAscii, 3, color)
        elseif type(MCF_DynamicUI_Show) == "function" then
            MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DIM_SWITCH", hudAscii, 3, color)
        end
        -- 控制台中文回执
        --   ★ 这里同样不能用 U.ToWide + LogW：ToWide 产出的是 UTF-16LE 字节串，
        --   不是引擎的 lua_WChar*，LogW 会拒收，而 MCFLog.WriteWide 内部原先
        --   还会把这条失败记成 "[MCF.Invoke] bad argument #1"（日志里的另一条报错）。
        --   现在 WriteWide 会自己降级成 ASCII，所以这里只要把内容交给它即可；
        --   同时保留一条纯英文回执，保证任何情况下都有可读的记录。
        local cnLang = false
        if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
            cnLang = (MCF_Language.current == "Chinese")
        end
        if cnLang == true and ok == true then
            local cnAscii = "[MCF] dimension switched: " .. tostring(targetName)
                .. " (index " .. tostring(dim) .. ")"
            local done = false
            if type(MCFLog) == "table" and type(MCFLog.WriteKey) == "function" then
                -- WriteKey 强制上屏（打过补丁的全局 Log 会再加一次模块前缀）
                local okK, retK = MCF_Invoke(MCFLog.WriteKey, "", cnAscii)
                done = (okK == true) and retK ~= false
            end
            if done ~= true and type(MCFLog) == "table"
                and type(MCFLog.Write) == "function" then
                MCF_Invoke(MCFLog.Write, "", cnAscii)
            end
        end
    end
    return result
end
-- 维度键诊断：按键没反应时日志里必须留下"收到的键 / 修饰键状态 / 绑定串"，
-- 否则按下去毫无痕迹，只能靠猜。每种组合只记一行，避免移动键刷屏。
local DimKeySeen = {}
local function DimKeyLog(text)
    DimEmit(text, true)
end
local function DimKeyTrace(tag, text)
-- 键位诊断默认关闭：每次按键 / 每个修饰键组合都会写一行，控制台会被
-- [MCF.Dim] key=... 刷满。需要排查维度快捷键时把 MCF_DIM_DEBUG 设为 true。
    if MCF_DIM_DEBUG ~= true then return end
    if DimKeySeen[tag] == true then return end
    DimKeySeen[tag] = true
    DimKeyLog(text)
end
local function DimBindingText(KB)
    local ids = { "dim_cycle", "dim_overworld", "dim_nether", "dim_end",
        "dim_obs_prev", "dim_obs_next", "dim_obs_panel" }
    local parts = {}
    local i
    for i = 1, #ids do
        local text = "?"
        if type(KB.BindingOf) == "function" then text = tostring(KB.BindingOf(ids[i])) end
        parts[#parts + 1] = ids[i] .. "=" .. text
    end
    return table.concat(parts, " ")
end
-- 维度轮转：按索引升序取下一个维度（同一套顺序在所有端都一样）
local function DimCycle()
-- 本次已经触发：清掉"刚刚按下的主键"记录，
-- 否则补判路径会把同一次按键再触发一遍。
    local KBCycle = Grid.Keybinds
    if type(KBCycle) == "table" then
        if type(KBCycle.ClearPending) == "function" then
            MCF_Invoke(KBCycle.ClearPending)
        else
            KBCycle.pendingKey = nil
        end
    end
    local list = DimIndexList()
    local current = Dim.LocalIndex()
    local nextIndex = Dim.OVERWORLD
    local i
    for i = 1, #list do
        if list[i] == current then nextIndex = list[(i % #list) + 1]; break end
    end
    DimSwitch(nextIndex, "cycle")
end
-- 跳过投票预设：只排一个共享事件，真正的写入由 MCF_PresetSkip 在所有端同帧完成
local function PresetGo(key)
    if type(Grid.Preset) == "table" and type(Grid.Preset.Request) == "function" then
        MCF_Invoke(Grid.Preset.Request, key)
    end
end
-- 读数面板开关（纯本机表现）：DimKey 在 actors 之前，
-- 默认键 Ctrl+F 必须在这里吃掉 —— 否则按键会被玩家模块先处理掉，
-- core 那一路（scripts/input.lua）根本收不到这个键。
local function ToggleHudPanel()
    if type(Grid.config) ~= "table" or type(Grid.Hud) ~= "table" then return false end
    Grid.config.HudShow = not Grid.config.HudShow
    if Grid.config.HudShow then
        if type(Grid.Hud.Load) == "function" then MCF_Invoke(Grid.Hud.Load) end
        if type(Grid.Hud.Update) == "function" then MCF_Invoke(Grid.Hud.Update) end
    elseif type(Grid.Hud.Unload) == "function" then
        MCF_Invoke(Grid.Hud.Unload)
    end
    if type(__MCF_SCOPE.Util) == "table"
        and type(__MCF_SCOPE.Util.LogBoth) == "function" then
        if Grid.config.HudShow then
            MCF_Invoke(__MCF_SCOPE.Util.LogBoth, "readout panel: on", L"[MCF] 读数面板: 开")
        else
            MCF_Invoke(__MCF_SCOPE.Util.LogBoth, "readout panel: off", L"[MCF] 读数面板: 关")
        end
    end
    return true
end
function Grid.Api.DimKey(key, down)
    if type(key) ~= "string" then return false end
    if Dim == nil then return false end
    local KB = Grid.Keybinds
    if type(KB) ~= "table" or type(KB.Match) ~= "function" then return false end
-- 诊断一：第一次进这里时把生效绑定串和修饰键状态落一行（确认面板里到底绑成了什么）
    DimKeyTrace("bindings", "[MCF.Dim] bindings " .. DimBindingText(KB)
        .. " ctrl=" .. tostring(KB.ctrlDown == true)
        .. " shift=" .. tostring(KB.shiftDown == true)
        .. " alt=" .. tostring(KB.altDown == true))
-- 诊断二：修饰键事件本身（证明引擎把左右 Ctrl 当独立事件送进来了）
    local token = nil
    if type(KB.ModifierToken) == "function" then token = KB.ModifierToken(key) end
    if token ~= nil then
        DimKeyTrace("mod:" .. tostring(key) .. ":" .. tostring(down == true),
            "[MCF.Dim] modifier " .. tostring(key) .. " down=" .. tostring(down == true)
            .. " -> ctrl=" .. tostring(KB.ctrlDown == true)
            .. " shift=" .. tostring(KB.shiftDown == true)
            .. " alt=" .. tostring(KB.altDown == true))
    end
    if down ~= true then
-- 读数面板的按住锁：主键抬起先在这里解开（D 的抬起会被玩家模块吞掉）
        if type(Grid.Input) == "table" and Grid.Input.hudHeld == true
            and type(Grid.Input.hudHeldKey) == "string"
            and string.lower(key) == string.lower(Grid.Input.hudHeldKey) then
            Grid.Input.hudHeld = false
            Grid.Input.hudHeldKey = nil
            return true
        end
        return false
    end
-- 读数面板（默认 Ctrl+F）：按下沿开关，返回 true 阻止按键继续流向其它模块
    if KB.Match("hud", key, down) then
        if type(Grid.Input) ~= "table" or Grid.Input.hudHeld ~= true then
            if type(Grid.Input) == "table" then
                Grid.Input.hudHeld = true
                Grid.Input.hudHeldKey = key
            end
            ToggleHudPanel()
        end
        return true
    end
-- 旁观者维度视图（Alt+[ / Alt+] / Alt+O + 面板里的选择键）：由 Dim.Observer 自己判定。
-- 非旁观者时 PanelKey 一律返回 false，按键继续按老规则往下走。
    if Dim ~= nil and type(Dim.Observer) == "table"
        and type(Dim.Observer.OnKey) == "function" then
        local okObs, handled = MCF_Invoke(Dim.Observer.OnKey, key, down)
        if okObs and handled == true then return true end
    end
-- 组合键补判：引擎不保证修饰键的 down 事件先于功能键到达
-- （data/mods/GridSystem/grid/input.lua 的实测注释：功能键先到时第一次会被漏掉）。
-- 功能键先到的那一次因为修饰键状态还没置位而匹配失败；
-- 修饰键到位后必须拿"刚刚按下的主键"再判一次，否则 Ctrl+A 会静默失灵。
-- 维度键 / 投票预设 / 读数面板都走这条补判（Alt+0/1/2、Alt+A/S/W/D 同样受事件顺序影响）。
    if token ~= nil and type(KB.PendingMatch) == "function" then
        local retryIds = { "dim_cycle", "dim_overworld", "dim_nether", "dim_end",
            "dim_obs_prev", "dim_obs_next", "dim_obs_panel",
            "preset_survival", "preset_hunger", "preset_bedwars", "preset_bloodmoon", "hud" }
        local ri
        for ri = 1, #retryIds do
            local pending = KB.PendingMatch(retryIds[ri])
            if pending ~= nil then
                DimKeyTrace("pending:" .. tostring(pending),
                    "[MCF.Dim] combo retry key=" .. tostring(pending)
                    .. " id=" .. tostring(retryIds[ri])
                    .. " ctrl=" .. tostring(KB.ctrlDown == true))
                if retryIds[ri] == "dim_cycle" then
                    DimCycle()
                elseif retryIds[ri] == "dim_overworld" then
                    DimSwitch(Dim.OVERWORLD, "overworld")
                elseif retryIds[ri] == "dim_nether" then
                    local defN = Dim.Def("nether")
                    DimSwitch(defN ~= nil and defN.index or nil, "nether")
                elseif retryIds[ri] == "dim_end" then
                    local defE = Dim.Def("end")
                    DimSwitch(defE ~= nil and defE.index or nil, "end")
                elseif retryIds[ri] == "dim_obs_prev" or retryIds[ri] == "dim_obs_next"
                    or retryIds[ri] == "dim_obs_panel" then
-- 旁观者视图键（Alt+[ / Alt+] / Alt+O）：补判只转给观察者那一路
                    if Dim ~= nil and type(Dim.Observer) == "table"
                        and type(Dim.Observer.Action) == "function" then
                        MCF_Invoke(Dim.Observer.Action, retryIds[ri])
                    end
                elseif retryIds[ri] == "preset_survival" then
                    PresetGo("survival")
                elseif retryIds[ri] == "preset_hunger" then
                    PresetGo("hunger")
                elseif retryIds[ri] == "preset_bedwars" then
                    PresetGo("bedwars")
                elseif retryIds[ri] == "preset_bloodmoon" then
                    PresetGo("bloodmoon")
                elseif retryIds[ri] == "hud" then
-- 读数面板（Alt+D）：修饰键比主键晚到时补判；记 hudHeld 防止重复 down 再切一次
                    if type(Grid.Input) == "table" then
                        Grid.Input.hudHeld = true
                        Grid.Input.hudHeldKey = pending
                    end
                    ToggleHudPanel()
                end
-- 这里返回 false：补判是"修饰键事件"触发的，但这一下修饰键还要继续往下走
-- （人物模块要靠它记 State.ctrlDown，输入模块要靠它记 Grid.Input.ctrlDown）。
-- 只有主键本身命中时才吞键（否则 Ctrl+A 会顺带让人物往左走）。
                return false
            end
        end
    end
-- 诊断三：键名对上了但修饰键状态不对时记一行（最常见的"按了没反应"）
    local normalized = nil
    if type(KB.NormalizeKey) == "function" then normalized = KB.NormalizeKey(key) end
    if token == nil and normalized ~= nil and type(KB.Parse) == "function" then
        local ids = { "dim_cycle", "dim_overworld", "dim_nether", "dim_end",
            "dim_obs_prev", "dim_obs_next", "dim_obs_panel" }
        local i
        for i = 1, #ids do
            local text = KB.BindingOf(ids[i])
            local bind = KB.Parse(text)
            if bind ~= nil and bind.key == normalized then
                DimKeyTrace("key:" .. tostring(key) .. ":" .. tostring(text)
                    .. ":" .. tostring(KB.ctrlDown == true) .. tostring(KB.shiftDown == true) .. tostring(KB.altDown == true),
                    "[MCF.Dim] key=" .. tostring(key) .. " bound=" .. tostring(text)
                    .. " ctrl=" .. tostring(KB.ctrlDown == true)
                    .. " shift=" .. tostring(KB.shiftDown == true)
                    .. " alt=" .. tostring(KB.altDown == true)
                    .. " matcher=" .. tostring(KB.Match(ids[i], key, down) == true))
            end
        end
    end
    if KB.Match("dim_cycle", key, down) then
        DimCycle()
        return true
    end
    if KB.Match("dim_overworld", key, down) then
        DimSwitch(Dim.OVERWORLD, "overworld")
        return true
    end
    if KB.Match("dim_nether", key, down) then
        local def = Dim.Def("nether")
        DimSwitch(def ~= nil and def.index or nil, "nether")
        return true
    end
    if KB.Match("dim_end", key, down) then
        local def = Dim.Def("end")
        DimSwitch(def ~= nil and def.index or nil, "end")
        return true
    end
    if KB.Match("preset_survival", key, down) then
        PresetGo("survival")
        return true
    end
    if KB.Match("preset_hunger", key, down) then
        PresetGo("hunger")
        return true
    end
    if KB.Match("preset_bedwars", key, down) then
        PresetGo("bedwars")
        return true
    end
    if KB.Match("preset_bloodmoon", key, down) then
        PresetGo("bloodmoon")
        return true
    end
    return false
end
-- 对外接口（给其它模组用，统一返回 { ok, data, err_msg }）
-- 世界坐标 -> 网格坐标
function Grid.Api.CellFromWorld(x, y)
    if not __MCF_SCOPE.Util.IsFinite(x) or not __MCF_SCOPE.Util.IsFinite(y) then
        return __MCF_SCOPE.Fail("x and y must be finite numbers")
    end
    local col, row = __MCF_SCOPE.GridGrid.CellFromWorld(x, y)
    if col == nil then return __MCF_SCOPE.Fail("point is outside the grid") end
    return __MCF_SCOPE.Ok({ col = col, row = row })
end
-- 网格坐标 -> 格子中心世界坐标
function Grid.Api.WorldFromCell(col, row)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    local x, y = __MCF_SCOPE.GridGrid.WorldFromCell(col, row)
    return __MCF_SCOPE.Ok({ x = x, y = y })
end
-- 某一格是否有记录
function Grid.Api.HasCell(col, row)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    return __MCF_SCOPE.Ok(__MCF_SCOPE.Cells.Has(col, row))
end
-- 某一格的记录
function Grid.Api.GetCell(col, row)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    return __MCF_SCOPE.Ok(__MCF_SCOPE.Cells.Get(col, row))
end
-- 占格 / 释放格
function Grid.Api.PutCell(col, row, payload)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    if not __MCF_SCOPE.Cells.Put(col, row, payload) then return __MCF_SCOPE.Fail("put cell failed") end
    return __MCF_SCOPE.Ok(nil)
end
function Grid.Api.ReleaseCell(col, row)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    if not __MCF_SCOPE.Cells.Release(col, row) then return __MCF_SCOPE.Fail("cell was not occupied") end
    return __MCF_SCOPE.Ok(nil)
end
-- 一格上的方块类型名，没有方块返回 ""
function Grid.Api.GetBlockAt(col, row)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    local blockType = Blocks.At(col, row)
    if blockType == 0 then return __MCF_SCOPE.Ok("") end
    local def = Blocks.Get(blockType)
    if def == nil then return __MCF_SCOPE.Ok("") end
    return __MCF_SCOPE.Ok(def.name)
end
-- 在格子上放一种方块（按名字），返回放上的类型名
function Grid.Api.SetBlock(col, row, blockName)
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return __MCF_SCOPE.Fail("cell is outside the grid") end
    local id = Blocks.IdOf(blockName)
    if id == 0 then return __MCF_SCOPE.Fail("unknown block name") end
    Blocks.Place(col, row, id)
    return __MCF_SCOPE.Ok(blockName)
end
-- 改一格方块并广播（功能方块换外观：熔炉点燃/熄灭）。
-- 和 SetBlock 的区别：这个走 BlockSync，所有端都会跟着换。
function Grid.Api.SetBlockSync(col, row, blockName)  -- 外部非共同请求只能排队 不提前换块
    if not __MCF_SCOPE.GridGrid.InRange(col, row) then return false end
    return Grid.BlockSync.RecordEdit(col, row, blockName)
end
-- 已注册的方块类型列表（含硬度）
function Grid.Api.GetBlockList()
    local list = {}
    for _, def in ipairs(Blocks.registry) do
        list[#list + 1] = { id = def.id, name = def.name, hardness = def.hardness }
    end
    return __MCF_SCOPE.Ok(list)
end
-- 开关地形调试描线（顶点叉 + 地表线），返回切换后的状态
function Grid.Api.SetTerrainDebug(on, vertices, edges)
    Terrain.config.DebugDraw = on == true
    if vertices ~= nil then Terrain.config.DebugVertices = vertices == true end
    if edges ~= nil then Terrain.config.DebugEdges = edges == true end
    return __MCF_SCOPE.Ok({
        debug = Terrain.config.DebugDraw,
        vertices = Terrain.config.DebugVertices,
        edges = Terrain.config.DebugEdges,
    })
end
-- 读当前地形调试描线开关
function Grid.Api.GetTerrainDebug()
    return __MCF_SCOPE.Ok({
        debug = Terrain.config.DebugDraw,
        vertices = Terrain.config.DebugVertices,
        edges = Terrain.config.DebugEdges,
    })
end
-- 设置矿物透视模式：1 暴露 / 2 鼠标附近 / 3 全图
function Grid.Api.SetOreXrayMode(mode)
    if not __MCF_SCOPE.Util.IsFinite(mode) then return __MCF_SCOPE.Fail("mode must be a number (1/2/3)") end
    if mode < 1 or mode > 3 then return __MCF_SCOPE.Fail("mode must be 1, 2 or 3") end
    local applied = Ore.Xray.SetMode(mode)
    return __MCF_SCOPE.Ok({ mode = applied, name = Ore.Xray.ModeName(applied) })
end
-- 读矿物透视模式
function Grid.Api.GetOreXrayMode()
    return __MCF_SCOPE.Ok({
        mode = Ore.Xray.mode,
        name = Ore.Xray.ModeName(Ore.Xray.mode),
        radius = Ore.Xray.radius,
    })
end
-- 方块选框模式：1 = 黑色 / 2 = 彩色
function Grid.Api.SetSelectionMode(mode)
    if Grid.Selection == nil then return __MCF_SCOPE.Fail("selection module is not loaded") end
    if not __MCF_SCOPE.Util.IsFinite(mode) then return __MCF_SCOPE.Fail("mode must be 1 or 2") end
    local target = math.floor(mode)
    if target ~= 1 and target ~= 2 then return __MCF_SCOPE.Fail("mode must be 1 or 2") end
    local applied = Grid.Selection.SetMode(target)
    return __MCF_SCOPE.Ok({ mode = applied, name = Grid.Selection.ModeName(applied) })
end
-- 读方块选框模式
function Grid.Api.GetSelectionMode()
    if Grid.Selection == nil then return __MCF_SCOPE.Fail("selection module is not loaded") end
    return __MCF_SCOPE.Ok({
        mode = Grid.Selection.mode,
        name = Grid.Selection.ModeName(),
    })
end
-- 当前鼠标选框状态（active = 鼠标下面有可挖方块）
function Grid.Api.GetSelection()
    if Grid.Selection == nil then return __MCF_SCOPE.Fail("selection module is not loaded") end
    return __MCF_SCOPE.Ok({
        active = Grid.Selection.active == true,
        col = Grid.Selection.col,
        row = Grid.Selection.row,
        mode = Grid.Selection.mode,
        name = Grid.Selection.ModeName(),
    })
end
-- 黑色 / 彩色切换一次
function Grid.Api.ToggleSelectionMode()
    if Grid.Selection == nil then return __MCF_SCOPE.Fail("selection module is not loaded") end
    local mode = Grid.Selection.ToggleMode()
    return __MCF_SCOPE.Ok({ mode = mode, name = Grid.Selection.ModeName(mode) })
end
-- 网格整体信息
function Grid.Api.GetInfo()
    if not __MCF_SCOPE.GridGrid.IsReady() then return __MCF_SCOPE.Fail("grid is not ready yet") end
    return __MCF_SCOPE.Ok({
        columns = __MCF_SCOPE.GridGrid.columns,
        rows = __MCF_SCOPE.GridGrid.rows,
        cell_size = __MCF_SCOPE.GridGrid.cellSize,
        origin_x = __MCF_SCOPE.GridGrid.originX,
        origin_y = __MCF_SCOPE.GridGrid.originY,
        cell_count = __MCF_SCOPE.Cells.Count(),
        mark_count = __MCF_SCOPE.Marks.Count(),
        mark_user = __MCF_SCOPE.Marks.CountUser(),
        draw_lines = Grid.Draw.LineCount,
        nearby_lines = Grid.Nearby.LineCount,
        mark_lines = Grid.Marks.DrawCount,
        terrain_lines = Terrain.Draw.Count,
        terrain_vertices = #__MCF_SCOPE.TerrainSample.vertexList,
        terrain_dashes = #__MCF_SCOPE.TerrainSample.dashList,
        terrain_cells = __MCF_SCOPE.TerrainSample.CellCount(),
        block_total = Blocks.Total(),
        block_grass = Blocks.CountGrass(),
        block_dirt = Blocks.CountType(Blocks.IdOf("dirt")),
        block_stone = Blocks.CountType(Blocks.IdOf("stone")),
        block_deepslate = Blocks.CountType(Blocks.IdOf("deepslate"))
            + Blocks.CountType(Blocks.IdOf("deepslate_top")),
        block_sprites = Blocks.Render.LiveCount(),
        sprites_onupdate = Blocks.Render.HalfCount(Blocks.Render.halfA),
        sprites_ondraw = Blocks.Render.HalfCount(Blocks.Render.halfB),
        sprites_created = Blocks.Render.createdTotal,
        sprites_failed = __MCF_SCOPE.Util.CountKeys(Blocks.Render.failedSprites),
        ore_types = Ore.Count(),
        ore_veins = Ore.Generate.stats.veins or 0,
        ore_blocks = Ore.Generate.stats.blocks or 0,
    })
end
