-- generation：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.world_runtime -- 本机模块上下文
function Grid.Api.OnLoad(gameStart, entryFrame)
-- 进入帧号必须先记：下面的 isNewBattle 完全靠它判定。
-- gameStart 只在"回放恢复"这一条路径上还有意义（见下面的 replay），
-- 它恒为 true，不能用来区分"新局 / 重进"。
    Grid.Api.SetEntryFrame(entryFrame)
    Grid.Api.ResetSyncQueues()
-- 回放恢复也走 Load(false)，但它不是中途加入，不能抢删地形
    local replay = false
    if type(InReplay) == "function" then
        local ok, value = MCF_Invoke(InReplay)
        if ok then replay = (value == true) end
    end
    Grid.Api.lateJoin = (gameStart == false) and not replay
    Grid.Api.lateJoinPending = Grid.Api.lateJoin
    Grid.Api.lateJoinDone = false
    Grid.Api.lateJoinShowLoad = false
    Grid.Api.resyncTries, Grid.Api.resyncNextFrame, Grid.Api.resyncDone = 0, nil, false
-- 群系种子回推状态每局重置（见 OnUpdate 的推回逻辑）
    Grid.Api.biomeSeedPushed = false
-- 是否"全新一局"：**不再看进入帧号**（帧号是本机发散值，见 01_state.lua
-- 的 Grid.Api.EnsureBattle 注释）。Load 阶段 data 还没被引擎恢复，任何
-- "清共同 data"的决定都会在下一次 Update 被覆盖 —— 所以这里只挂一个待办，
-- 真正的判定与执行都放到第一次物理 Update（Grid.Api.ApplyBattleInit）。
    Grid.Api.battleInitPending = true
    Grid.Api.battleInitReplay = replay
    Grid.Api.battleFresh = nil
-- 世界序号：这里只补建，**不递增**。
    Grid.Api.EnsureWorldSerial(false)
    __MCF_SCOPE.Util.frame = 0
    __MCF_SCOPE.Util.ClearRate()
    Grid.Api.lastFrame = nil
-- 首帧判定：进入战局后重新观测第一个 frame（frame==1 = 游戏刚开始）
    Grid.Api.firstSeenFrame = nil
    Grid.Api.terrainRestored = false
    Grid.Api.terrainFromData = false
    Grid.Api.localDimRestored = false
    Grid.Api.terrainExported = false
-- 地形相关的一次性标记：换局 / 重进都要清，避免上一局的"已跳过采样"
-- 状态把这一局的流水线挡住。
    Grid.Api.sampleSkippedLogged = nil
    __MCF_SCOPE.GridGrid.Rebuild()
    __MCF_SCOPE.Cells.Clear()
    __MCF_SCOPE.Marks.Clear()
    __MCF_SCOPE.TerrainSample.Reset()
    Ore.Generate.Reset()
    Ore.Xray.Reset()
-- MSF 设置框架：每局重新登记（幂等），并把面板现值重新落到透视模块
    if type(MCF_MSF) == "table" and type(MCF_MSF.Init) == "function" then
        MCF_Invoke(MCF_MSF.Init)
    end
    Blocks.Clear()
    Blocks.Render.Clear()
-- 新一局解除"渲染已交给 _mcf_blocks"的标记，否则这一局框架永远不会再画方块
    if Blocks.Render.ResetHandover ~= nil then Blocks.Render.ResetHandover() end
-- 生成阶段关掉渲染闸门：方块多的时候一边生成一边建控件会把 Lua 堆打爆
    if Blocks.Render.SetGate ~= nil then Blocks.Render.SetGate(false) end
    Blocks.Mining.Reset()
-- 鼠标方块选框：只清本帧状态，模式（黑/彩）保留
    if Grid.Selection ~= nil and type(Grid.Selection.Reset) == "function" then
        Grid.Selection.Reset()
    end
-- 玩家挖/放方块同步：复位本局状态。
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.Reset) == "function" then
        Grid.BlockSync.Reset()
    end
-- 液体模拟：源头集 / 可达集 / 消退队列全部作废，下一 tick 从新地形重扫
    if Grid.Fluid ~= nil and type(Grid.Fluid.Reset) == "function" then
        Grid.Fluid.Reset()
    end
-- 快照节流状态：本局重新计（terrainExported 在上面已复位）
    Grid.Api.snapshotRevision = nil
    Grid.Api.snapshotFrame = nil
    Grid.Api.worldTrusted = false
-- 原版地面段缓存 / 随机波形地形：本局状态复位
    if Terrain.Source ~= nil then Terrain.Source.Reset() end
-- 开局投票 / 模式 / 保护期 / 复活 / 掉落 / 遮罩：**新局才清**，且必须等
-- data 被引擎恢复之后再做（见 Grid.Api.ApplyBattleInit 的说明）。
-- 这里只登记"待办"，一个字都不碰 data。
    Grid.Api.battleInitPending = true
    Grid.Api.voteWaitFrames = 0
    Grid.Api.voteModuleLogged = false
    Grid.Api.detailVoteLogged = false
    Grid.Api.modePostDone = false
    Grid.Api.modePostErrorLogged = false
    Grid.Api.modeRestored = false
    Grid.Api.commitDone = false
    Grid.Api.biomeSeed = nil
-- 群系：草皮表每局都要重新问群系模组；放置日志本局重新开
    if Grid.BiomeBridge ~= nil and Grid.BiomeBridge.Reset ~= nil then
        Grid.BiomeBridge.Reset()
    end
    Blocks.logPlacements = false
    Blocks.placeLogForced = false
    Grid.Api.grassWaitFrames = 0
    Grid.Api.grassFallbackLogged = false
    Grid.Api.grassGaveUp = false
-- 矿石哈希盐：回到地图自带的固定种子
    if Ore.SetSalt ~= nil then Ore.SetSalt(0) end
    Grid.Draw.LineCount = 0
    Grid.Nearby.LineCount = 0
    Grid.Nearby.lastCount = 0
    Grid.Nearby.frameTick = 1
    Terrain.Draw.Count = 0
    __MCF_SCOPE.Input.lastCell = nil
    __MCF_SCOPE.Hud.Load()
-- 快捷键一览按钮（屏幕 100,100）：每局重新建，控件可能被引擎清掉
    if Grid.Hotkeys ~= nil and type(Grid.Hotkeys.Load) == "function" then
        MCF_Invoke(Grid.Hotkeys.Load)
    end
-- 进战局时重新识别一次语言：dofile 阶段引擎可能还没准备好，
-- 那一刻 Language() 返回 nil 就会一直落到英文。
-- 日志带上 ready / tables / raw，加载界面没中文时可以直接对日志：
-- language: Chinese ready=true tables=2 raw=Chinese → 应该显示中文
-- language: English ready=false tables=0 raw=nil → 引擎没给语言
-- 语言识别日志（中文走 LogW + L"..." 宽字面量，见 grid/utils.lua 顶部说明）
    if MCF_Language ~= nil and MCF_Language.Refresh ~= nil then
        local lang = MCF_Language.Refresh()
-- 同时刷新日志器自己的语言状态与跨模组共享的语言名：
-- 别的模组通过 MCF_CallScript / GetScriptValue 读这里的值，
-- 这一步不做的话它们会一直停在"没认出语言"。
        if MCFLog ~= nil and type(MCFLog.Refresh) == "function" then
            MCF_Invoke(MCFLog.Refresh)
        end
        if type(mcf_api_UpdateLanguageVar) == "function" then
            MCF_Invoke(mcf_api_UpdateLanguageVar)
        end
        __MCF_SCOPE.Util.LogBoth("language=" .. tostring(lang)
            .. " ready=" .. tostring(MCF_Language.ready)
            .. " tables=" .. tostring(MCF_Language.loadedCount)
            .. " raw=" .. tostring(MCF_Language.rawLanguage), L"[MCF] 语言: ", tostring(lang),
            L"  就绪=", tostring(MCF_Language.ready),
            L"  词表=", tostring(MCF_Language.loadedCount),
            L"  原始=", tostring(MCF_Language.rawLanguage))
    end
    Grid.Load.Reset()
    if Grid.Api.lateJoin then
-- 中途加入：先不显示加载界面，等第一帧把地形缓存/删除做完再显示
        Grid.Api.lateJoinShowLoad = true
    else
-- ★ 改为 MCF_Invoke 调用：Show 内部即使抛错也不会中断 OnLoad 后面的初始化
        MCF_Invoke(Grid.Load.Show)
-- ★ 显示结果自检：没显示出来就把守卫输入写进日志，下一次实机直接定位
        if Grid.Load.shown ~= true then
            __MCF_SCOPE.Util.LogBoth("load screen NOT shown after Show(): shown="
                .. tostring(Grid.Load.shown)
                .. " hidden=" .. tostring(Grid.Load.hidden)
                .. " NAME_ROOT=" .. tostring(Grid.Load.NAME_ROOT)
                .. " LoadScreen=" .. tostring(Grid.config ~= nil and Grid.config.LoadScreen)
                .. " AddTextControl=" .. type(AddTextControl),
                L"[MCF] 加载界面未显示")
        end
    end
    Grid.Api.sampleErrorLogged = false
    Grid.Api.fillErrorLogged = false
    Grid.Api.oreErrorLogged = false
    Grid.Api.captureErrorLogged = false
-- 开局提示（tips 表在 lang/tips.lua，是 UTF-16 源文件，L"..." 是真宽字符）
    if type(MCFTips) == "table" and type(MCF_Language) == "table" then
        local langTable = MCFTips[MCF_Language.current or "English"] or MCFTips.English
        if type(langTable) == "table" then
-- 尽量不碰 tostring / #：真宽串两者都会抛错。
            local function IsWide(value)
                if type(value) == "wstring" then return true end
                if type(value) ~= "string" then return false end
-- log.lua 同款判定：窄接口撑不住的字符串就是宽串
                if MCF_Invoke(string.len, value) == false then return true end
-- 再认一种：UTF-16LE 字节串（低字节 ASCII、高字节 0）
                local n = #value
                if n < 2 or (n % 2) ~= 0 then return false end
                local scan = math.min(n, 64)
                for i = 2, scan, 2 do
                    if string.byte(value, i) ~= 0 then return false end
                end
                return true
            end
            local function Say(value)
                if value == nil then return false end
                local wide = IsWide(value)
                if wide and type(LogW) == "function" then
                    local okW, retW = MCF_Invoke(LogW, value)
                    if okW and retW ~= false then return true end
                end
-- 窄串兜底：只有确定是窄串才能进 Log
                if type(value) == "string" and MCF_Invoke(string.len, value) then
                    local text = (value:gsub("[^\32-\126\t]", "?"))
                    if text ~= "" and text ~= "?" and type(Log) == "function" then
                        local okN, retN = MCF_Invoke(Log, text)
                        if okN and retN ~= false then return true end
                    end
                end
                return false
            end
            Say(langTable.tip)
            Say(langTable.module_loaded)
-- 开局配方提示：临时配方，正式小麦来源做好后移除
            Say(langTable.bread_hint)
        end
    end
    __MCF_SCOPE.Util.LogBoth("grid module loaded: frame=" .. tostring(entryFrame)
        .. " newBattle=pending"
        .. " lateJoin=" .. tostring(Grid.Api.lateJoin)
        .. " replay=" .. tostring(replay), L"[MCF] 网格模块已载入 (进入帧 ", tostring(entryFrame),
        L" 新局=", "待定", L" lateJoin=", tostring(Grid.Api.lateJoin), L")")
-- 原因（实锤 bug）：这一段原来写在这里读 data.mcfBlockEdits，但引擎在
-- Load 阶段**还没有给 data 赋值**，所以 `type(data) == "table"` 恒为 false，
-- `hasEdits` 永远是 false → `Grid.BlockSync.pendingReplay` 永远不置位
-- → `Sync.Step` 第一行就 return → **后加入的玩家永远不重放方块改动**。
-- 表现就是"后加入玩家看不到别人挖/放的方块"。
-- 现在：首个物理帧的 P.BootAll 读 data（此时 data 已可用）并置标记，
-- Sync.Step 仍然等 Terrain.Sample.done 才真正重放（往空表上重放会被
end
-- 中途加入的“最高优先级”预步骤
function Grid.Api.RejoinTerrain(frame)  -- 中途加入 / 退出重进：不采样，地形完全按 data 还原
-- 地形采样只在"游戏统一开始"那一局做（进入战局的第一帧）。重进 / 中途
-- 加入**绝不采样**：采样读的是本机引擎里的地形（GetBlockCount /
-- GetBlockVertexCount）。重进时这份地形是引擎按地图重新加载出来的，
-- 它和"这一局该有的地形"并不保证一致；各端各自采一遍，谁后采谁就把
-- 别人的结果覆盖掉，表现就是"重进之后地形被删掉 / 变回原版"。
    Grid.Api.lateJoinDone = true
    __MCF_SCOPE.Util.LogBoth("rejoin: terrain restored from data frame=" .. tostring(frame),
        L"[MCF] 重进: 地形按存档还原 帧 ", tostring(frame))
-- 此刻才显示加载界面；此前不建任何加载逻辑控件
    if Grid.Api.lateJoinShowLoad then
        Grid.Load.Show()
        Grid.Api.lateJoinShowLoad = false
    end
    return true
end
-- 开局地形流水线（每个物理帧推进一步）
function Grid.Api.StepGeneration(frame)
-- 采样闸门：地形采样只在"游戏统一开始"那一局做。
-- · 新局：data 里没有本局地形 → terrainFromData 仍是 false、lateJoin 也是
-- false → 允许走完扫描 / 缓存 / 铺方块整条流水线；
-- · 退出重进 / 中途加入 / 读档：terrainFromData == true 或 lateJoin == true
-- → 这里直接返回，绝不采样。地形完全来自 data（还原），
-- 因为各端各自采样的结果并不一致，重采会把别人的地形覆盖掉。
    if Grid.Api.terrainFromData == true or Grid.Api.lateJoin == true then
        if Grid.Api.sampleSkippedLogged ~= true then
            Grid.Api.sampleSkippedLogged = true
            __MCF_SCOPE.Util.LogBoth("terrain sampling skipped: not a fresh match (fromData="
                .. tostring(Grid.Api.terrainFromData) .. " lateJoin=" .. tostring(Grid.Api.lateJoin) .. ")",
                L"[MCF] 不是新开的一局，跳过地形采样（只用 data 里的地形）")
        end
        return
    end
    local source = Terrain.Source
-- 1) 扫描地形轮廓
    if not __MCF_SCOPE.TerrainSample.scanned then
        local ok, err = MCF_Invoke(__MCF_SCOPE.TerrainSample.Run)
        if not ok then
-- 失败要用 LogForce 打出来，ErrorRate 会限流容易看不到
            if not Grid.Api.sampleErrorLogged then
                Grid.Api.sampleErrorLogged = true
                __MCF_SCOPE.Util.LogBoth("terrain scan failed: " .. tostring(err), L"[MCF] 地形扫描失败: ", tostring(err))
            end
            __MCF_SCOPE.Util.ErrorRate("sample", "terrain sample failed: " .. tostring(err))
        end
-- Run 里可能已经进到缓存阶段（DeferFill），下一帧再推进
        return
    end
-- 2) 缓存原版地面段（这时原版地形还在，IsPointInGround 还能问）
    if source ~= nil and source.Pending() then
        local ok, err = MCF_Invoke(source.CaptureStep, Terrain.config.CaptureColumnsPerFrame)
        if not ok then
            if not Grid.Api.captureErrorLogged then
                Grid.Api.captureErrorLogged = true
                __MCF_SCOPE.Util.LogBoth("terrain capture failed: " .. tostring(err), L"[MCF] 缓存地形失败: ", tostring(err))
            end
            __MCF_SCOPE.Util.ErrorRate("capture", "terrain capture failed: " .. tostring(err))
        end
        return
    end
-- 3~5) 投票 -> 选地形 -> 开始铺方块
    if __MCF_SCOPE.TerrainSample.deferred and not __MCF_SCOPE.TerrainSample.fillStarted then
-- 3~4.5) 两段投票 / 种子：整局只做一次，之后只是分帧铺方块
        if not Grid.Api.commitDone then
-- 3) 第一段：模式投票（经典生存对抗 / 饥饿游戏 / 起床战争）
-- 模式投票模块是否齐全要一项一项查：只要缺一个函数就退回「默认模式 + 默认详情」，
-- 绝不能让加载流水线卡在等结果上（卡住的症状是界面停在 16%、没按钮）。
        local modeReady = Vote ~= nil
            and Vote.State ~= nil and Vote.Begin ~= nil
            and Vote.Update ~= nil and Vote.Result ~= nil and Vote.IsDone ~= nil
        if modeReady then
            local state = Vote.State()
-- phase 不是 active/done 的都算「没开始」：可能是别的代码建的空表，
-- 也可能是上一局残留的残表，清掉重新 Begin。
            if type(state) ~= "table"
                or (state.phase ~= Vote.PHASE_ACTIVE and state.phase ~= Vote.PHASE_DONE) then
                if state ~= nil and state.phase ~= Vote.PHASE_IDLE and Vote.Reset ~= nil then Vote.Reset() end
                Vote.Begin(frame)
            end
            if Vote.Result() == nil then
                Vote.Update(frame)
            end
            if Vote.Result() == nil then
                return  -- 必须等待共同投票结果，不得按本机等待次数独立生成地形
            end
        else
            if not Grid.Api.voteModuleLogged then
                Grid.Api.voteModuleLogged = true
                __MCF_SCOPE.Util.LogBoth("mode vote module incomplete, using the default mode",
                    L"[MCF] 模式投票模块不完整，直接用默认模式")
            end
        end
-- 3.5) 第二段：详情投票（地形 / 保护 / 复活 / 掉落 / 快速发育，多组同屏）
        local detailReady = Grid.DetailVote ~= nil
            and type(Grid.DetailVote.State) == "function"
            and type(Grid.DetailVote.Begin) == "function"
            and type(Grid.DetailVote.Update) == "function"
            and type(Grid.DetailVote.IsDone) == "function"
        if detailReady then
            local dstate = Grid.DetailVote.State()
            if type(dstate) ~= "table"
                or (dstate.phase ~= Grid.DetailVote.PHASE_ACTIVE
                    and dstate.phase ~= Grid.DetailVote.PHASE_DONE) then
                Grid.DetailVote.Begin(frame)
            end
            if not Grid.DetailVote.IsDone() then
                Grid.DetailVote.Update(frame)
            end
            if not Grid.DetailVote.IsDone() then
                return  -- 等详情投票结算
            end
        else
            if not Grid.Api.detailVoteLogged then
                Grid.Api.detailVoteLogged = true
                __MCF_SCOPE.Util.LogBoth("detail vote module incomplete, using the defaults",
                    L"[MCF] 详情投票模块不完整，直接用默认值")
            end
            -- 详情投票模块不可用时，空岛生成仍要拿到确定的岛屿数量（投票结算
            -- 正常早于 source.Activate，本分支只是兜底，不参与正常路径）。
            data = data or {}
            if data.mcfBWIslandCount == nil then
                local bw = (type(Mode) == "table" and type(Mode.config) == "table"
                    and type(Mode.config.BedWars) == "table") and Mode.config.BedWars or {}
                data.mcfBWIslandCount = math.floor(tonumber(bw.DefaultIslandCount) or 5)
            end
        end
        Grid.Api.voteWaitFrames = 0
        if Grid.Load ~= nil and Grid.Load.HideVote ~= nil then
            Grid.Load.HideVote()
        end
-- 4) 选地形：风格来自模式层（生存对抗取详情组，饥饿/床战各自固定）
        local style, seed = nil, 0
        if type(Grid.Mode) == "table" and type(Grid.Mode.TerrainStyle) == "function" then
            style = Grid.Mode.TerrainStyle()
        end        local seedInfo = nil
        if Vote ~= nil and Vote.SeedInfo ~= nil then
            local info = Vote.SeedInfo()
            if type(info) == "table" then seedInfo = info end
        end
        -- 地形种子：重新生成地形时用；"map"（用本图地形）时为 0
        if seedInfo ~= nil then
            if style ~= nil and style ~= "map" then seed = tonumber(seedInfo.terrain) or 0 end
        end
        if source ~= nil then source.Activate(style or "map", seed or 0) end
-- 方块预算：地形 Activate 之后再设（此时模式已结算），
-- 生成期的每一次 Blocks.Place 都会走这个闸门。
        if type(Blocks) == "table" and type(Blocks.SetBlockLimit) == "function" then
            local limit = 0
            if type(Grid.Mode) == "table" and type(Grid.Mode.MapBlockLimit) == "function" then
                local okLimit, got = MCF_Invoke(Grid.Mode.MapBlockLimit)
                if okLimit then limit = tonumber(got) or 0 end
            end
            Blocks.SetBlockLimit(limit)
            if limit > 0 then
                __MCF_SCOPE.Util.LogBoth("map block limit: " .. tostring(limit),
                    L"[MCF] 地图方块上限: ", tostring(limit))
            end
        end
-- 矿物分布种子：地形选"地图种子"时矿也照样每局换一批。
-- 不要只依赖 Vote.SeedInfo：某些兜底路径（投票超时/模块不完整）下
-- SeedInfo 可能还是 nil，但 Vote.State() 里已经算好了 oreSeed。
        if Ore.SetSalt ~= nil then
            local state = nil
            if Vote ~= nil and Vote.State ~= nil then
                local s = Vote.State()
                if type(s) == "table" then state = s end
            end
            local oreSeed = seedInfo and seedInfo.ore or nil
            if oreSeed == nil and state ~= nil then oreSeed = state.oreSeed end
            if oreSeed == nil then oreSeed = seed end
            if oreSeed == nil or oreSeed == 0 then
-- 最后兜底：用当前帧号生成一个非零盐，保证不是"零盐"
                oreSeed = 1 + ((math.floor(tonumber(frame) or 0) * 104729 + 12345) % 2147483000)
            end
            Ore.SetSalt(oreSeed)
            if Grid.Utils.Log ~= nil then
                MCF_Invoke(Grid.Utils.Log, "ore salt: " .. tostring(oreSeed)
                    .. " source=" .. (seedInfo and "seedinfo" or (state and "vote_state" or "fallback")))
            end
        end
-- 群系分带种子：没换地形（地图种子）时用全局种子，这样群系每局照样不一样
        local biomeSeed = seed or 0
        if biomeSeed == 0 and seedInfo ~= nil then biomeSeed = seedInfo.global or 0 end
        if biomeSeed == 0 and Vote ~= nil and Vote.State ~= nil then
            local s = Vote.State()
            if type(s) == "table" then biomeSeed = s.globalSeed or 0 end
        end
        Grid.Api.biomeSeed = biomeSeed
        Grid.Api.EnsureWorldSerial(false).biomeSeed = biomeSeed
-- 4) （原版地形删除逻辑已整体移除，原版地形永远保留）
-- 两段投票结算后直接进入铺方块阶段。
        Grid.Api.commitDone = true
        end
        local biomeSeed = tonumber(Grid.Api.biomeSeed) or 0
-- 4.5) 群系：铺方块之前先问群系模组要"每列该用哪种草皮"
-- 草方块已经挪进群系模组注册，框架里没有 grass 方块了，所以这里必须先拿到草皮表，
-- 否则地表只能铺土。群系模组是另一个脚本环境、加载时机不确定，所以：
-- · 探不到模组（没装/没启用）-> 直接按土铺地表，不能等；
-- · 探到了但草皮表还没来 -> 最多等 GRASS_WAIT_FRAMES 帧，等不到就退回默认草皮。
-- 这里同时把第 1 帧和之后每 25 帧的诊断打进日志。
        if Grid.BiomeBridge ~= nil and Grid.BiomeBridge.Probe ~= nil then
            local present = Grid.BiomeBridge.Probe()
            if not Grid.BiomeBridge.grassReady and not Grid.Api.grassGaveUp then
                if present == true then
                    if not Grid.BiomeBridge.RefreshGrass(biomeSeed) then
                        Grid.Api.grassWaitFrames = (Grid.Api.grassWaitFrames or 0) + 1
                        if Grid.Api.grassWaitFrames == 1
                            or Grid.Api.grassWaitFrames % 25 == 0 then
                            local diag = "?"
                            if Grid.BiomeBridge.DiagText ~= nil then
                                diag = Grid.BiomeBridge.DiagText()
                            end
                            __MCF_SCOPE.Util.Log("biome wait " .. Grid.Api.grassWaitFrames .. "/"
                                .. tostring(Grid.Api.GRASS_WAIT_FRAMES) .. "  " .. diag)
                        end
                        if Grid.Api.grassWaitFrames < (Grid.Api.GRASS_WAIT_FRAMES or 300) then
                            return
                        end
                        if not Grid.Api.grassFallbackLogged then
                            Grid.Api.grassFallbackLogged = true
                            Grid.Api.grassGaveUp = true
                            local diag = "?"
                            if Grid.BiomeBridge.DiagText ~= nil then
                                diag = Grid.BiomeBridge.DiagText()
                            end
                            __MCF_SCOPE.Util.Log("biome grass table gave up after "
                                .. tostring(Grid.Api.grassWaitFrames) .. " frames  " .. diag)
                            __MCF_SCOPE.Util.LogBoth("biome grass table not ready, surface falls back to default grass", L"[MCF] 群系草皮表未就绪，地表改用默认草皮")
                        end
                    else
                        Grid.Api.grassWaitFrames = 0
                    end
                elseif present == nil then
-- 还在判断有没有群系模组：先别铺，下一帧再探
                    return
                end
            end
        end
-- 5) 开始铺方块；之后的分帧推进交给 Terrain.Sample.Step
        __MCF_SCOPE.TerrainSample.BeginFill(__MCF_SCOPE.TerrainSample.cells)
        return
    end
-- 6) 分帧铺方块
    local ok, err = MCF_Invoke(__MCF_SCOPE.TerrainSample.Step, __MCF_SCOPE.Config.FillColumnsPerFrame)
    if not ok then
        if not Grid.Api.fillErrorLogged then
            Grid.Api.fillErrorLogged = true
            __MCF_SCOPE.Util.LogBoth("block placement failed: " .. tostring(err), L"[MCF] 铺方块失败: ", tostring(err))
        end
        __MCF_SCOPE.Util.ErrorRate("fill", "terrain fill failed: " .. tostring(err))
    end
end
-- 模式专属布点（饥饿游戏的箱子 / 起床战争的床）
-- 必须等"地形铺完 + 矿撒完"才能落点：箱子要判断某一格已经是空气，
-- 床要落在真正的岛面上。所以单独一个入口，由 03_restore 每帧推进一步，
-- PostGenerate 返回 true 才置位（分帧，不会卡住一帧）。
function Grid.Api.StepModePost(frame)
    if __MCF_SCOPE.TerrainSample.done ~= true or Ore.Generate.done ~= true then return end
    if Grid.Mode == nil or type(Grid.Mode.PostGenerate) ~= "function" then return end
    if Grid.Api.modePostDone == true then return end
-- 重进 / 中途加入的幂等闸门：modePostDone 是**本机局部**标记（每次进入都置 false），
-- 而地形还原会把 TerrainSample.done / Ore.Generate.done 直接置 true，于是这里会在
-- 重进后再跑一遍 PostGenerate —— 饥饿游戏会重新布箱子并重灌内容（开过的箱子"复活"），
-- 床战会重复放床。data.mcfModeDone 是共同值，真正的新局由 Grid.Mode.Reset() 清掉。
    if type(data) == "table" and data.mcfModeDone == true then
        Grid.Api.modePostDone = true
        return
    end
    local ok, done = MCF_Invoke(Grid.Mode.PostGenerate)
    if not ok then
        if not Grid.Api.modePostErrorLogged then
            Grid.Api.modePostErrorLogged = true
            __MCF_SCOPE.Util.LogBoth("mode post-generation failed: " .. tostring(done),
                L"[MCF] 模式布点失败: ", tostring(done))
        end
        Grid.Api.modePostDone = true  -- 失败不重试，别每帧刷同一条错误
        return
    end
    if done == true then
        Grid.Api.modePostDone = true
        if type(data) == "table" then data.mcfModeDone = true end
        __MCF_SCOPE.Util.LogBoth("mode post-generation done: " .. tostring(Grid.Mode.Current()),
            L"[MCF] 模式布点完成: ", tostring(Grid.Mode.Current()))
    end
end
-- 本局初始化：**只跑一次**，位置在第一次物理 Update（data 已被引擎恢复）。
-- 返回值 = 本局是不是全新一局（其余步骤据此决定要不要抽随机池 / 跑生成）。
-- ★ 为什么必须挪到这里：Load 阶段 data 还没赋值，任何"清共同表 / 抽共享随机池"
--   的写操作要么落空、要么在下一次 Update 被引擎恢复覆盖 —— 而"是不是新局"
--   又只能看 data 里的标记。两件事必须同时成立，只能在 Update 里做。
function Grid.Api.ApplyBattleInit(frame)
    Grid.Api.battleDeferred = nil
    local fresh = Grid.Api.EnsureBattle(frame) == true
-- ★ 共同快照还没到（重进 / 中途加入的异步恢复）：本帧既不判新局也不初始化，
--   更不能消耗 battleInitPending —— 留着下一帧重新判定，否则"等数据"这一等
--   就再也没机会跑初始化了。
    if Grid.Api.battleDeferred == true then return false end
-- 读一次就落定：本帧之内所有步骤看到的是同一个结论
    if Grid.Api.battleFresh ~= nil then fresh = (Grid.Api.battleFresh == true) end
    local replay = (Grid.Api.battleInitReplay == true)
    Grid.Api.battleInitReplay = nil
    if Grid.Api.battleInitPending ~= true then return fresh end
    Grid.Api.battleInitPending = false
    if fresh and not replay then
-- ★ 守卫：快照还没落地时判出来的"新局"不可信（重进的 data 是异步恢复的，
--   实测到第 1098 帧才到），这时清一次共同表就会把主机的方块历史 / 投票 /
--   模式 / 地形全抹掉。确认 data 到位且真的没有任何痕迹，才允许清。
        local canClear = (type(Grid.Api.BattleDataArrived) == "function")
            and Grid.Api.BattleDataArrived() == true
            and not Grid.Api.HasBattleTraces()
        if canClear then
-- 新局：共同方块历史作废（上一局的改动不能带进这一局）
        data.mcfBlockEdits, data.mcfBlockActions = {}, {}
-- 黑夜机制：新局清掉上一局的昼夜锚点与调试光开关（从完整白天开始计时）
        data.mcfNightAnchor = nil
        data.mcfNightLights = nil
        data.mcfNightDebugOffset = nil
-- 开局投票：必须从「没投过」开始，否则上一局的结算结果会被直接复用
        if Vote ~= nil and type(Vote.Reset) == "function" then MCF_Invoke(Vote.Reset) end
        if Grid.DetailVote ~= nil and type(Grid.DetailVote.Reset) == "function" then
            MCF_Invoke(Grid.DetailVote.Reset)
        end
-- 模式层：清模式 / 地形风格 / 快速发育 / 阵营 / 收缩区 / 床
        if Grid.Mode ~= nil and type(Grid.Mode.Reset) == "function" then
            MCF_Invoke(Grid.Mode.Reset)
        end
-- 发育保护 / 复活时间 / 死亡掉落 / 空间遮罩：新局一律回到"没投过 / 配置默认"
        if Grid.ProtectVote ~= nil and type(Grid.ProtectVote.Reset) == "function" then
            MCF_Invoke(Grid.ProtectVote.Reset)
        end
        if Grid.RespawnVote ~= nil and type(Grid.RespawnVote.Reset) == "function" then
            MCF_Invoke(Grid.RespawnVote.Reset)
        end
        if Grid.DeathDropVote ~= nil and type(Grid.DeathDropVote.Reset) == "function" then
            MCF_Invoke(Grid.DeathDropVote.Reset)
        end
        if Grid.MaskVote ~= nil and type(Grid.MaskVote.Reset) == "function" then
            MCF_Invoke(Grid.MaskVote.Reset)
        end
        end  -- canClear
    else
-- 重进 / 中途加入 / 无标记旧档：模式与投票结果都由 data 还原，
-- 这里只补一次方块上限（新局模式还没结算，等 Activate 时再下发）
        if type(Blocks) == "table"
            and type(Blocks.SetBlockLimit) == "function"
            and type(Grid.Mode) == "table" and type(Grid.Mode.MapBlockLimit) == "function" then
            local okLimit, got = MCF_Invoke(Grid.Mode.MapBlockLimit)
            if okLimit then Blocks.SetBlockLimit(tonumber(got) or 0) end
        end
    end
    __MCF_SCOPE.Util.LogBoth("battle init: fresh=" .. tostring(fresh)
        .. " replay=" .. tostring(replay)
        .. " startedFrame=" .. tostring((Grid.Api.BattleMark() or {}).startedFrame),
        L"[MCF] 本局初始化: 新局=", tostring(fresh))
    return fresh
end
-- 物理帧：唯一能推进共享状态的地方
