-- world_api：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.core_entry -- 本机模块上下文
function mcf_api_GetMiningState()
    if Blocks.Mining == nil then return nil end
    local M = Blocks.Mining
-- hasTarget 必须要求目标格现在真的有方块：progress 是上一格留下的残值，
-- 只看 progress > 0 会让玩家模块一直以为在挖矿，挥击动画被挖矿动画顶掉。
-- ★ 但换工具那一帧 progress 刚被 ClearProgress 归零（防"切一下就瞬挖"），
-- 若只看 progress > 0，mineActive 会闪断一帧 —— 动画 mine→idle→mine，
-- 表现就是"切换物品时挖掘动画顿一下"。还在按着鼠标（holding）且目标格
-- 真有方块时就认定 hasTarget：col/row 在按住期间每帧由输入刷新，不会有残格。
    local hasTarget = false
    if M.col ~= nil and M.row ~= nil and type(Blocks.TypeAt) == "function" then
        local targetType = Blocks.TypeAt(M.col, M.row)
        hasTarget = (targetType ~= nil and targetType ~= 0)
            and ((tonumber(M.progress) or 0) > 0 or M.holding == true)
    end
    return {
        holding = M.holding == true,
        hasTarget = hasTarget,
        lastPlaceAt = tonumber(M.lastPlaceAt),
        lastBreakAt = tonumber(M.lastBreakAt),
        enabled = M.enabled == true,
-- 手上物品 / 工具（玩家模块用来同步手持模型与 HUD 提示）
        heldBlock = M.heldBlock or "",
        heldTool = M.heldTool,
        heldTier = tonumber(M.heldTier) or 0,
-- 当前目标格能不能掉落（工具等级不够时为 false）
        canHarvest = M.lastHarvestOk ~= false,
-- 破坏 / 放置检查的结果（HUD、提示用）
-- breakReason: nil / "too_far" / "path_blocked" / "target_changed" ...
-- placeReason: nil / "occupied" / "path_blocked" / "no_item" ...
        breakReason = M.lastBreakReason,
        placeReason = M.lastPlaceReason,
        blockedPathCol = M.blockedPathCol,
        blockedPathRow = M.blockedPathRow,
        blockedPath = tonumber(M.blockedPath) or 0,
    }
end
-- 设置矿物透视模式：1 = 只有暴露的矿 / 2 = 鼠标附近 / 3 = 全图
function mcf_api_SetOreXrayMode(mode)
    return Grid.Api.SetOreXrayMode(mode)
end
-- 读矿物透视模式
function mcf_api_GetOreXrayMode()
    return Grid.Api.GetOreXrayMode()
end
-- 方块选框模式：1 = 黑色 / 2 = 彩色（默认）。Ctrl+R 是同一套切换，改过会记进存档。
function mcf_api_SetSelectionMode(mode)
    return Grid.Api.SetSelectionMode(mode)
end
-- 读方块选框模式
function mcf_api_GetSelectionMode()
    return Grid.Api.GetSelectionMode()
end
-- 当前鼠标选框：{ active, col, row, mode, name }
function mcf_api_GetSelection()
    return Grid.Api.GetSelection()
end
-- 在黑色 / 彩色之间切一次，返回切换后的模式
function mcf_api_ToggleSelectionMode()
    return Grid.Api.ToggleSelectionMode()
end
-- 规则接口：队伍全灭判胜（由规则模组 _MCF_rules 实现，本模组 Include 了它）
function __MCF_SCOPE.CallOther(scriptPath, fnName, value)
    if type(MCF_CallScript) ~= "function" then return nil end
    local args = {}
    if value ~= nil then
-- 布尔参数转成 1 / 0 再送：跨模组参数走序列化，数字最稳
        if type(value) == "boolean" then
            args[1] = value and 1 or 0
        else
            args[1] = value
        end
    end
    local ok, ret = MCF_Invoke(MCF_CallScript, scriptPath, -1, fnName, args, nil)
    if not ok then return nil end
    if type(ret) == "table" then
        if ret.ok == false then return nil end
        if ret.data ~= nil then return ret.data end
        return ret
    end
    return ret
end
function mcf_api_SetEliminationRule(flag)
    local got = mcf_rules_set_enabled(flag)
    if got == nil then return { ok = false, enabled = false } end
    return { ok = true, enabled = (got == true or got == 1) }
end
function mcf_api_GetEliminationRule()
    local got = mcf_rules_is_enabled()
    if got == nil then return { ok = false, enabled = false } end
    return { ok = true, enabled = (got == true or got == 1) }
end
-- 复活等待时间接口（转发给玩家模组）
-- mcf_api_SetRespawnSeconds(seconds) 死亡后多少秒复活（默认 300 = 5 分钟）
-- 返回 { ok = bool, seconds = number }
function mcf_api_SetRespawnSeconds(seconds)  -- mcf_api_GetRespawnSeconds() 读当前值 { ok = bool, seconds = number }
    local got = __MCF_SCOPE.CallOther(MCF_Target("_mcf_actors"), "mcf_players_set_respawn_seconds", seconds)
    if got == nil then return { ok = false, seconds = 0 } end
    return { ok = true, seconds = tonumber(got) or 0 }
end
function mcf_api_GetRespawnSeconds()
    local got = __MCF_SCOPE.CallOther(MCF_Target("_mcf_actors"), "mcf_players_respawn_seconds")
    if got == nil then return { ok = false, seconds = 0 } end
    return { ok = true, seconds = tonumber(got) or 0 }
end
-- 单个物品的最大堆叠数（权威来源，_MCF_items 定义的唯一出口）。
-- 给 _MCF_world 这类"另一个脚本、读不到本模组 data"的模组查询用：
-- 箱子灌内容时必须按它收敛数量，否则 maxStack=1 的瓶子会堆到 2~3 个。
-- 查不到定义时按物品系统口径退回 DefaultMaxStack（64）。
-- ★ 先判定义存在再问：mcf_items_max_stack 对未知物品会**自动登记**一条定义，
--   查询不该有副作用（同问题见 scripts/bedwars/shop_catalog.lua 的注释）。
function mcf_api_MaxStackOf(item)
    if type(item) ~= "string" or item == "" then return { ok = false, maxStack = 0 } end
    local known = false
    if type(MCFItems) == "table" and type(MCFItems.items) == "table" then
        known = MCFItems.items[item] ~= nil
    end
    local maxStack = 0
    if known and type(mcf_items_max_stack) == "function" then
        local ok, got = MCF_Invoke(mcf_items_max_stack, item)
        if ok and tonumber(got) ~= nil then maxStack = math.floor(tonumber(got)) end
    end
    if maxStack < 1 then
        local fallback = 64
        if type(MCFItems) == "table" and type(MCFItems.Config) == "table" then
            fallback = tonumber(MCFItems.Config.DefaultMaxStack) or fallback
        end
        maxStack = math.max(1, math.floor(fallback))
    end
    return { ok = true, maxStack = maxStack }
end
-- 当前玩法模式（"survival" / "hunger" / "bedwars"）
-- 给 _MCF_world 这类"另一个脚本、读不到本模组 data"的模组查询用：
-- 比如群系要在起床战争里关掉树木自然生成。
function mcf_api_GameMode()
    local mode = "survival"
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, got = MCF_Invoke(Grid.Mode.Current)
        if ok and got ~= nil then mode = tostring(got) end
    end
    return { ok = true, mode = mode }
end
-- 游戏模式闸门（需求）
-- · Editor —— 从入口直接禁用全部脚本功能
-- （不初始化 / 不更新 / 不渲染 / 不吃键 / 不写 data）
-- · Skirmish / Sandbox —— 调试快捷键放开
-- · Multiplayer —— 只有装了调试解锁模组（工坊 ID 3776674378）才放开
-- · 其余模式 —— 调试快捷键关闭
__MCF_SCOPE.DEBUG_UNLOCK_MOD_ID = "3776674378"
__MCF_SCOPE.modeDisabled = nil
function __MCF_SCOPE.CurrentGameMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
-- 调试快捷键是否可用（input.lua 也调这个）
-- ★ 用户要求（2026-12-03）：调试条件要看得见、可关。
--   config/grid.lua 的 DebugKeys：
--     "auto"   = 下面的模式判定（默认，行为与旧版一致）
--     "always" = 一律放行（自己调试，不需要 #Debug 解锁模组）
--     "never"  = 一律不放行（发布前收紧）
function McfDebugKeysAllowed()
    local cfg = (type(Grid) == "table") and Grid.config or nil
    local policy = (type(cfg) == "table") and cfg.DebugKeys or nil
    if policy == "always" then return true end
    if policy == "never" then return false end
    local mode = __MCF_SCOPE.CurrentGameMode()
    if mode == "Skirmish" or mode == "Sandbox" then return true end
    if mode == "Multiplayer" then
        if type(ModActive) ~= "function" then return false end
        local ok, active = MCF_Invoke(ModActive, __MCF_SCOPE.DEBUG_UNLOCK_MOD_ID)
        return ok and active == true
    end
    return false
end
-- Editor 里整套脚本停摆（结果缓存，Load 时重算）
function McfScriptDisabled()
    if __MCF_SCOPE.modeDisabled == nil then
        __MCF_SCOPE.modeDisabled = (__MCF_SCOPE.CurrentGameMode() == "Editor")
    end
    return __MCF_SCOPE.modeDisabled == true
end
-- 控制台 / 聊天输入框正在收字时，所有快捷键都必须让路
function MCF_ConsoleActive()  -- 控制台 / 聊天输入框是否正在收字
    if type(IsConsoleActive) ~= "function" then return false end
    local ok, active = pcall(IsConsoleActive)
    return ok and active == true
end
-- 引擎回调：全部一行转发
-- 签名严格照 API 文档
-- 进战局 / 读档
-- entryFrame：首个物理帧号（由 modules/integration.lua 的 Update 传进来）。
-- gameStart 在引擎侧已弃用、恒为 true，判断"是否全新一局"只能用 entryFrame。
function Load(gameStart, entryFrame)
-- ⛔ 此位置不允许任何形式的改动：以下 6 行是 MCF 的固定前置，
-- 不得删除、不得移动、不得包裹条件或 pcall、不得改写参数。
-- 全部装置 / 武器 / 材料在进入战局时对双方一律禁用。
    EnableDevice("*", false, 1)
    EnableDevice("*", false, 2)
    EnableWeapon("*", false, 1)
    EnableWeapon("*", false, 2)
    EnableMaterial("*", false, 1)
    EnableMaterial("*", false, 2)
    __MCF_SCOPE.modeDisabled = nil  -- 每局重算（Editor <-> 正常对局可能来回切）
-- 开局标题：每局重置，等世界就绪后由 OnUpdate 显示一次
    MCF.titleShown = false
    MCF.titleTryFrame = nil
    MCF.sprintHintShown = false
    MCF.lastFrame = nil
    MCF.expJoinDone = nil  -- 经验账本恢复标记：新的一局 / 重进都要重跑一次
    if McfScriptDisabled() then return end
-- 共享随机池：**挪到第一次物理 Update 初始化**（见下面的 Update 分支）。
-- ★ 为什么不能在 Load 里做：data 这时还没被引擎赋值，池子写进去不算数；
--   而"允不允许抽池"又只能看 data 里的本局标记 —— 两件事都只能在 Update 里成立。
--   Load 只登记待办，一个字都不碰 data。
    MCF.randPoolPending = true
    if Grid.DebugPanelConfig and Grid.DebugPanelConfig.OpenOnLoad and Grid.config then
        Grid.config.HudShow = true
    end
    if Grid.Graphics and Grid.Graphics.Reset then Grid.Graphics.Reset("load") end
    Grid.Api.OnLoad(gameStart, entryFrame)
-- 音效系统：每局清空脚步节拍 / 冷却，并（重新）注册到 _MCF_actors 的事件广播
    if Grid.Sound ~= nil then
        MCF_Invoke(Grid.Sound.Reset)
        MCF_Invoke(Grid.Sound.EnsureSubscribed, true)
    end
-- 日志总控开关：每次载入把当前状态广播给所有子模组
-- （子模组可能比框架晚载入，只靠 SetDebugLog 那一次广播会漏）
    if type(McfApplyDebugLog) == "function" then
        MCF_Invoke(McfApplyDebugLog, mcfDebugLogOn == true)
    end
-- 规则模块（原 _MCF_rules）已并进框架：顺序在框架自己初始化之后
    if MCFRules ~= nil and type(MCFRules.Load) == "function" then
        MCF_Invoke(MCFRules.Load, gameStart)
    end
end
-- 物理帧：唯一能推进共享状态的地方
function Update(frame)
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.BeginLoop("update", frame) end
    MCF_TargetRewarm(frame)
    if McfScriptDisabled() then
        if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("update") end
        return
    end
    if type(frame) == "number" then MCF.lastFrame = frame end
-- 日志缓存：登记当前物理帧，多人游戏下按周期整批输出
    if type(MCFLog) == "table" and type(MCFLog.Tick) == "function" then
        MCF_Invoke(MCFLog.Tick, frame)
    end
-- 每局第 1 帧：把 JEI 作弊开关重置回配置默认（需求：不是默认开启——上一局
-- 开过，这一局进来也是关的）。JEI 未启用 / 还没装载时拿不到，静默跳过：
-- cheatOn 未初始化本来就等于"关"。
    if type(frame) == "number" and frame == 1 then
        if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table"
            and type(MCFPlayers.UI.JEI) == "table"
            and type(MCFPlayers.UI.JEI.ResetCheat) == "function" then
            MCF_Invoke(MCFPlayers.UI.JEI.ResetCheat)
        end
    end
-- 构建标记：所有模组都 Load 完之后，第一帧打一次，确认游戏里跑的是新代码、
-- 以及每个模组实际解析到了哪份目录（本地文件夹或工坊数字 id）。
    if MCF.buildLogged ~= true and type(frame) == "number" and frame >= 1 then
        MCF.buildLogged = true
        if type(Log) == "function" then
            local links = {}
            local i
            local buildTokens = {
                "_mcf", "_mcf_world", "_mcf_actors",
            }
            for i = 1, #buildTokens do
                local token = buildTokens[i]
-- 带上解析来源（ping=探针通了 / static=没有探针的静态表 /
-- fallback=三种写法都没探通，先按本地文件夹形态猜一个，跟 V0.2.5 一致）
                links[#links + 1] = token .. "=" .. tostring(MCF_Target(token))
                    .. "(" .. tostring(MCF_TargetHow(token)) .. ")"
            end
            MCF_Invoke(Log, "[MCF] build actors-integrated-20261028d callpath self=" .. tostring(__MCF_SCOPE.SID.Folder)
                .. " " .. table.concat(links, " "))
        end
    end
-- 共享随机池：本局初始化（**必须在任何生成步骤之前**，所以放在 OnUpdate 之前）。
-- ★ 只允许"本局是新确立的新局"时抽池：重进 / 中途加入 / 无标记旧档一律不抽，
--   池子从 data 恢复；旧存档没有池就按 Ensure 的降级口径跑，绝不补抽共享流
--   （补抽会让各端随机流位置错开，之后所有共享随机值全部对不上）。
    if MCF.randPoolPending == true and type(data) == "table"
        and type(frame) == "number" and type(MCFRandPool) == "table"
        and type(MCFRandPool.Ensure) == "function" then
        MCF.randPoolPending = false
        MCF_Invoke(Grid.Api.EnsureBattle, frame)
        local poolFresh = (Grid.Api.IsNewBattle() == true)
        MCF_Invoke(MCFRandPool.Ensure, "mcf rand pool init", poolFresh)
        if type(Log) == "function" then
            MCF_Invoke(Log, "[MCF] rand pool init fresh=" .. tostring(poolFresh)
                .. " frame=" .. tostring(frame))
        end
    end
    Grid.Api.OnUpdate(frame)
-- 黑夜机制：物理帧确立 / 缓存本局昼夜锚点（共同 data，只写一次）
    if MCFNight ~= nil and type(MCFNight.Update) == "function" then MCF_Invoke(MCFNight.Update, frame) end
-- 画质档位：首次应用默认档位（高），并重试同步世界画质开关 / 血条跟踪间隔
    if Grid.Graphics ~= nil and type(Grid.Graphics.Update) == "function" then MCF_Invoke(Grid.Graphics.Update, frame) end
-- 经验账本（重）进对局恢复：每次脚本装载后跑一次（重进 = 重新装载 => 天然一次）。
-- 做三件事：建齐 data.mcfXP/mcfTotalXP/mcfLevel/mcfLevelFlashFrame、把键规整成
-- 字符串形式（旧存档的数字键就地迁移）、按共同人物记录的镜像补水。
-- 必须走物理帧：会写 data，各端同一份数据 => 同一结果，不会分叉。
    if MCF.expJoinDone ~= true and type(frame) == "number" and type(data) == "table"
        and (Grid.Api.battleReady == true or frame >= 300) then
-- ★ 只在共同标记落定之后才动账本，且必须等玩家记录到位才认"恢复完成"：
--   重进的 data 是异步恢复的，首帧抢先建表会和主机送来的真实账本打架。
        if type(Grid.BedWarsExp) == "table"
            and type(Grid.BedWarsExp.OnJoinFrame) == "function" then
            local okJoin, joined = MCF_Invoke(Grid.BedWarsExp.OnJoinFrame, frame)
            if okJoin and joined == true then MCF.expJoinDone = true end
        else
            MCF.expJoinDone = true
        end
    end
-- 酿造台格子同步的补投：事件分发帧里那一跳可能被引擎丢掉，这里逐帧重试
    if type(MCF_BrewPump) == "function" then
        MCF_Invoke(MCF_BrewPump, frame)
    end
-- 熔炉槽位同步的补投（同一条理由）
    if type(MCF_FurnacePump) == "function" then
        MCF_Invoke(MCF_FurnacePump, frame)
    end
-- 音效系统：推进本机计时（脚步间隔 / 一次性冷却），并定期重试注册事件
    if Grid.Sound ~= nil then
        MCF_Invoke(Grid.Sound.Update, frame)
    end
-- 语言名定期回写：其它模组的日志器用 GetScriptValue 读 mcfLangName，
-- 加载期那个值可能还是空的（引擎语言表没就绪）。每 250 帧补一次，
-- 晚加入 / 中途加入的客户端也能拿到，不至于整局英文日志。
-- 改成每 25 帧（1 秒）一次：模块脚本可能比框架晚加载，
-- 每 250 帧要等 10 秒，那段时间的日志全是英文。
    if type(frame) == "number" and frame % 25 == 0
        and type(mcf_api_UpdateLanguageVar) == "function" then
        MCF_Invoke(mcf_api_UpdateLanguageVar)
    end
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("update") end
end
-- 渲染帧：纯本机表现
function OnUpdate(timeDelta)
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.BeginLoop("onupdate") end
    if McfScriptDisabled() then
        if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("onupdate") end
        return
    end
    if Grid.Graphics and Grid.Graphics.auto then MCF_Invoke(Grid.Graphics.SampleDisplay) end
-- 方块加载界面：由显示帧驱动，每个显示帧重画一次方块生成进度。
-- 传最后物理帧号，超时 / 自动隐藏仍按物理帧计时；
-- lastFrame 为 nil 表示物理循环还没跑过（菜单 / 开局首帧前），不驱动。
    if MCF.lastFrame ~= nil and Grid.Load ~= nil
        and type(Grid.Load.Update) == "function" then
        MCF_Invoke(Grid.Load.Update, MCF.lastFrame)
    end
    Grid.Api.OnDrawFrame(timeDelta)
-- 黑夜机制：屏幕黑幕 + 调试光镂空（纯本机渲染）
    if MCFNight ~= nil and type(MCFNight.OnDrawFrame) == "function" then MCF_Invoke(MCFNight.OnDrawFrame, timeDelta) end
-- 快捷键面板：开着时定期刷新"启用状态"列（只读状态，不碰共享数据）
    if Grid.Hotkeys ~= nil and type(Grid.Hotkeys.OnUpdate) == "function" then
        MCF_Invoke(Grid.Hotkeys.OnUpdate, MCF.lastFrame or 0)
    end
-- 血月筑城补给站：显示帧刷新价格/余额，阵亡或终局自动收起
    if type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.OnUpdateDisplay) == "function" then
        MCF_Invoke(Grid.BloodmoonShop.OnUpdateDisplay)
    end
-- 开局标题：世界就绪后冒一次
    local worldReady = __MCF_SCOPE.McfTitleWorldReady()
    if not MCF.titleShown and worldReady then
        local f = MCF.lastFrame or 0
        if f >= 25 and f % 25 == 0 and MCF.titleTryFrame ~= f then
            MCF.titleTryFrame = f
            MCF_Invoke(MCF.ShowTitle)
        end
    end
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("onupdate") end
end
-- 渲染线程（引擎未公开回调，与 OnUpdate 同时机但不同线程）
-- 只用来提前挑出视野外方块，不碰引擎控件接口
function OnDraw(timeDelta)
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.BeginLoop("ondraw") end
    if McfScriptDisabled() then
        if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("ondraw") end
        return
    end
Grid.Api.OnDraw(timeDelta)
-- 起床战争：生物（村民 / 守卫）的分段角色全部是本机表现，只读共同 data.mcfMobs。
    if type(MCFMob) == "table" and type(MCFMob.Draw) == "function" then
        local now = 0
        if type(GetRealTime) == "function" then
            local okTime, t = MCF_Invoke(GetRealTime)
            if okTime and tonumber(t) ~= nil then now = tonumber(t) end
        end
        MCF_Invoke(MCFMob.Draw, now, tonumber(timeDelta) or 0)
    end
-- 自然村民：交易面板显示 / 刷新（只读共同 data，控件全在本机）
    if type(MCFVillagers) == "table" and type(MCFVillagers.OnDraw) == "function" then
        MCF_Invoke(MCFVillagers.OnDraw)
    end
-- 起床战争：购买面板 / 经验条全是本机表现，只读共同 data。
    if type(Grid.BedWarsVillagers) == "table"
        and type(Grid.BedWarsVillagers.OnDraw) == "function" then
        MCF_Invoke(Grid.BedWarsVillagers.OnDraw)
    end
    if type(Grid.BedWarsShop) == "table"
        and type(Grid.BedWarsShop.OnDraw) == "function" then
        MCF_Invoke(Grid.BedWarsShop.OnDraw)
    end
    if type(Grid.BedWarsExp) == "table"
        and type(Grid.BedWarsExp.OnDraw) == "function" then
        MCF_Invoke(Grid.BedWarsExp.OnDraw)
    end
    if Grid.DebugMetrics ~= nil and Grid.DebugMetrics.active == true then Grid.DebugMetrics.EndLoop("ondraw") end
end
-- 重开战局
function OnRestart()
    if type(MCFLog) == "table" and type(MCFLog.CacheFlush) == "function" then
        MCF_Invoke(MCFLog.CacheFlush)
    end
    if McfScriptDisabled() then return end
    MCF.titleShown = false
    MCF.titleTryFrame = nil
    MCF.sprintHintShown = false
-- 画质档位：换局清掉本局应用标记，下一帧按当前档位重新应用
    if Grid.Graphics ~= nil and type(Grid.Graphics.Reset) == "function" then MCF_Invoke(Grid.Graphics.Reset, "restart") end
    Grid.Api.OnRestart()
-- 黑夜机制：换局清掉本机黑幕控件状态与锚点缓存
    if MCFNight ~= nil and type(MCFNight.ResetLocal) == "function" then MCF_Invoke(MCFNight.ResetLocal) end
-- 音效系统：新的一局不要沿用上一局的脚步节拍和冷却
    if Grid.Sound ~= nil then
        MCF_Invoke(Grid.Sound.Reset)
    end
    if MCFRules ~= nil and type(MCFRules.OnRestart) == "function" then
        MCF_Invoke(MCFRules.OnRestart)
    end
end
-- 回放定位：定位前
function OnPreSeek()
    if McfScriptDisabled() then return end
    Grid.Api.OnSeek()
end
-- 回放定位：开始
function OnSeekStart()
    if McfScriptDisabled() then return end
    Grid.Api.OnSeek()
end
-- 回放定位：结束
function OnSeek()
    if type(MCFLog) == "table" and type(MCFLog.CacheFlush) == "function" then
        MCF_Invoke(MCFLog.CacheFlush)
    end
    if McfScriptDisabled() then return end
    Grid.Api.OnSeek()
-- 回放定位后帧号可能跳变：清掉人物节拍，避免定位后补一声脚步
    if Grid.Sound ~= nil then
        MCF_Invoke(Grid.Sound.ResetMotion)
    end
end
-- 离开战局回菜单：先把当前世界存成 data 快照（重进不丢方块改动），再清本地表
function Cleanup()
    if type(MCFLog) == "table" and type(MCFLog.CacheFlush) == "function" then
        MCF_Invoke(MCFLog.CacheFlush)
    end
    if McfScriptDisabled() then return end
    if type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.Cleanup) == "function" then
        pcall(Grid.BloodmoonShop.Cleanup)
    end
-- 画质档位：离开战局清掉本局应用标记
    if Grid.Graphics ~= nil and type(Grid.Graphics.Reset) == "function" then MCF_Invoke(Grid.Graphics.Reset, "cleanup") end
-- 物理帧号作废：OnUpdate 侧的加载界面驱动靠它判断"在对局内"
    MCF.lastFrame = nil
-- 音效系统：离开战局清掉本机节拍状态（事件注册留到下一局 Load 重新做）
    if Grid.Sound ~= nil then
        MCF_Invoke(Grid.Sound.Reset)
    end
    if Grid.Api ~= nil and type(Grid.Api.OnCleanup) == "function" then
        Grid.Api.OnCleanup()
    else
        Grid.Api.Reset()
    end
    if MCFRules ~= nil and type(MCFRules.Cleanup) == "function" then
        MCF_Invoke(MCFRules.Cleanup)
    end
end
-- 返回 true = 吃掉这个键
function OnKey(key, down)
    if McfScriptDisabled() then return false end
-- 控制台 / 聊天输入中：不处理任何快捷键（需求 ）
    if MCF_ConsoleActive() then
-- 顺手松开挖掘状态：避免"按住左键时打开控制台打字"导致关掉控制台后还在挖
        if Blocks ~= nil and Blocks.Mining ~= nil
            and type(Blocks.Mining.SetHolding) == "function" then
            MCF_Invoke(Blocks.Mining.SetHolding, false)
        end
        return false
    end
-- 血月筑城补给站：B 开关 / Esc 关闭（在普通按键翻译之前认领）
    if type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.OnKey) == "function" then
        local okShopKey, claimedKey = MCF_Invoke(Grid.BloodmoonShop.OnKey, key, down)
        if okShopKey and claimedKey == true then return true end
    end
    return Grid.Api.OnKey(key, down)
end
-- 控件被点击（加载界面的隐藏按钮 / 投票卡片 / 翻页按钮都走这里）
function OnControlActivated(name, code, doubleClick)
    if McfScriptDisabled() then return false end
    if MCFVillagers and MCFVillagers.ActivatePanelClose and MCFVillagers.ActivatePanelClose(name) then
        return true
    end
-- 血月筑城补给站：购买 / 关闭按钮
    if type(Grid.BloodmoonShop) == "table"
        and type(Grid.BloodmoonShop.OnControlActivated) == "function" then
        local okBmShop, claimedBmShop = MCF_Invoke(Grid.BloodmoonShop.OnControlActivated, name)
        if okBmShop and claimedBmShop == true then return true end
    end
-- 起床战争村民商店：购买 / 关闭按钮先认领（按钮只发跨端事件）
    if type(Grid.BedWarsShop) == "table"
        and type(Grid.BedWarsShop.OnControlActivated) == "function" then
        local okShop, claimedShop = MCF_Invoke(Grid.BedWarsShop.OnControlActivated, name)
        if okShop and claimedShop == true then return true end
    end
    if Grid.Hotkeys ~= nil and type(Grid.Hotkeys.OnControlActivated) == "function" then
        local okHotkey, claimed = MCF_Invoke(Grid.Hotkeys.OnControlActivated, name, code, doubleClick)
        if okHotkey and claimed == true then return true end
    end
-- 投票界面先认领自己的卡片 / 翻页按钮，认领不到再交给加载界面骨架
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.OnControlActivated) == "function" then
        local okVote, claimed = MCF_Invoke(Grid.VoteUI.OnControlActivated, name)
        if okVote and claimed == true then return true end
    end
    return Grid.Load.OnControlActivated(name, code, doubleClick)
end
-- 跨模组探测入口
-- 模块模组 _MCF_blocks 加载后会 MCF_CallScript 到这里；
-- MCF_CallScript 只认根 script.lua 里的全局函数，所以这个函数不能放进子文件。
function mcf_probe_pong(args)
    local from = "unknown"
    local version = "?"
    if type(args) == "table" then
        from = tostring(args.from)
        version = tostring(args.version)
    end
    if Grid.Probe ~= nil and type(Grid.Probe.Record) == "function" then
        Grid.Probe.Record(from, version)
    end
    return "pong"
end
-- 音效系统入口（必须是根 script.lua 的全局函数）
function mcf_sound_on_events(params)
    if Grid.Sound == nil or type(Grid.Sound.OnPlayerEvents) ~= "function" then return 0 end
    local ok, count = MCF_Invoke(Grid.Sound.OnPlayerEvents, params)
    if not ok then return 0 end
    return tonumber(count) or 0
end
-- 外部登记某个方块用哪张音效表（MCF_CallScript 入口）
-- 参数：{ id = 方块类型 id } 或 { name = 方块注册名 }，再加 { type = "grass"/"wood"/... }
function mcf_sound_register_block(args)
    if type(args) ~= "table" then return { ok = false } end
    if Grid.Sound == nil then return { ok = false } end
    local typeName = tostring(args.type or "")
    local accepted = false
    local id = tonumber(args.id)
    if id ~= nil and id > 0 and type(Grid.Sound.RegisterType) == "function" then
        accepted = Grid.Sound.RegisterType(id, typeName) == true
    elseif type(args.name) == "string" and args.name ~= ""
        and type(Grid.Sound.RegisterTypeByName) == "function" then
        accepted = Grid.Sound.RegisterTypeByName(args.name, typeName) == true
    end
    return { ok = accepted, type = typeName }
end
-- 外部模组播一条 3D 音效（MCF_CallScript 入口）
function mcf_sound_play(args)
    if type(args) ~= "table" or Grid.Sound == nil then return false end
    if type(Grid.Sound.PlayAt) ~= "function" then return false end
    local entry = args.path or args.paths or args.sound or args.entry
    if entry == nil then return false end
    local x, y = tonumber(args.x), tonumber(args.y)
    if x == nil or y == nil then return false end
    local ok, played = MCF_Invoke(Grid.Sound.PlayAt, entry, x, y,
        tonumber(args.z) or 0)
    return ok and played == true
end
-- 酿造台格子同步的中转入口（MCF_CallScript 入口）
-- 改动产生在玩家面板的嵌套调用里，直接 SendScriptEvent 会被丢弃，先入发件箱由物理帧发出。
-- 收件脚本必须是发起方自己：toSelf 只对调用方自己的脚本生效，写别的脚本名整条被丢弃。
function mcf_brew_broadcast(payload)
    if type(payload) ~= "string" or payload == "" then return false end
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table" then return false end
    if type(Grid.Api.SendEventLater) ~= "function" then return false end
-- SendScriptEvent 的 params 有 128 字节硬限制。按格发包后最坏约 60 字节，
-- 加 %q 的引号与转义仍有一倍余量。超限留痕丢弃，不发注定被截断的包。
    if #payload > 120 then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Brew] payload too long, dropped: "
                .. tostring(#payload))
        end
        return false
    end
    local ok = MCF_Invoke(Grid.Api.SendEventLater, "MCF_BrewSet", payload,
        MCF_Target("_mcf"))
    return ok == true
end
-- 熔炉槽位同步的中转入口（MCF_CallScript 入口）
-- 与 mcf_brew_broadcast 同一条链路：改动产生在玩家面板的嵌套调用里，
-- 直接 SendScriptEvent 会被丢弃，先入发件箱由物理帧发出。
-- 需求 2026-12-04：放料 / 熔炼 / 取出统一广播；单格绝对值，重复覆盖幂等。
function mcf_furnace_broadcast(payload)
    if type(payload) ~= "string" or payload == "" then return false end
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table" then return false end
    if type(Grid.Api.SendEventLater) ~= "function" then return false end
    if #payload > 120 then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Furnace] payload too long, dropped: "
                .. tostring(#payload))
        end
        return false
    end
    local ok = MCF_Invoke(Grid.Api.SendEventLater, "MCF_FurnaceSlotSet", payload,
        MCF_Target("_mcf"))
    return ok == true
end
-- 弓音效入口（MCF_CallScript 入口）—— 弓箭的播放方式唯一决策处
function mcf_sound_bow(args)
    if Grid.Sound == nil or type(Grid.Sound.OnBowEvent) ~= "function" then return 0 end
    local ok, count = MCF_Invoke(Grid.Sound.OnBowEvent, args)
    if not ok then return 0 end
    return tonumber(count) or 0
end
-- 调试：弓音效现在会解析成哪条路径（不播）
-- 参数：{ kind = "fire", stage = 0..3, pid = 玩家 id }
function mcf_sound_bow_debug(args)
    if type(args) ~= "table" or Grid.Sound == nil then return nil end
    if type(Grid.Sound.BowDebug) ~= "function" then return nil end
    local ok, info = MCF_Invoke(Grid.Sound.BowDebug,
        tostring(args.kind or "fire"), args.stage, args.pid)
    if not ok then return nil end
    return info
end
-- 本局身份（给 _MCF_world 的群系 / 地形等子模组用，CallFramework("mcf_battle_state")）。
-- 返回 { fresh = true/false, settled = true, serial = n }：
--   fresh = 本局是"刚确立的全新一局"（可以铺自然结构 / 重跑生成）
--   settled = 框架已经给出结论（false / nil 时子模组应当下一帧再来问，别猜）
-- ★ 子模组各自有独立 data，读不到框架的 data.mcfBattle，只能走这条查询；
--   也绝不能让子模组自己按帧号判断 —— 那是本机发散值。
function mcf_battle_state()
    if type(Grid.Api) ~= "table" then return { settled = false } end
    local mark = Grid.Api.BattleMark()
    if type(mark) ~= "table" and Grid.Api.battleReady ~= true then
-- 框架自己还没跑到第一次物理 Update：不给结论，让子模组下一帧再问
        return { settled = false }
    end
    return {
        settled = true,
        fresh = Grid.Api.IsNewBattle() == true,
        startedFrame = mark ~= nil and tonumber(mark.startedFrame) or nil,
        serial = Grid.Api.WorldSerial(),
    }
end
-- 方块模块入口（_mcf_blocks 通过 MCF_CallScript 拉数据）
-- 布局：{ columns, rows, cellSize, originX, originY, blocks, dim, batches, batchColumns }
-- 参数是维度（引擎 unpack 数组后这里直接收到数字）。不传维度 = 问"当前视图维度"：
-- 刚进对局 / 重进时玩家可能就站在下界或末地，模块靠这条对齐到正确的维度。
function mcf_blocks_layout(dim)
    if type(dim) == "table" then
        local bag = dim
        dim = bag[1]
        if dim == nil then dim = bag.dim end
    end
    return Grid.BlocksBridge.Layout({ dim = dim })
end
-- 方块定义：[ { id, name, sprite }, ... ]
function mcf_blocks_defs()
    return Grid.BlocksBridge.Defs()
end
-- 一批方块段：参数是（批号, 维度）两个位置参数。
-- ★ 必须按两个位置参数收：引擎把 MCF_CallScript 的参数包成 fn(unpack(__arg))，
-- 模块传数组 { batch, dim } 时这里拿到的是两个值，不是一张表。
-- 只声明一个参数会让维度静默丢失 → 段批次退回默认维度，模块镜像永远画错维度
-- （下界/末地切过去只画主世界，日志表现：pass 2/3/4 data incomplete: 1455/3867）。
function mcf_blocks_segments(batch, dim)
    if type(batch) == "table" then
        local bag = batch
        batch = bag[1]
        if dim == nil then dim = bag[2] end
        if batch == nil then batch = bag.batch end
        if dim == nil then dim = bag.dim end
    end
    return Grid.BlocksBridge.Segments({ batch = batch, dim = dim })
end
-- 交接渲染：框架清掉自己画的方块并关闸，模块接管
function mcf_blocks_takeover()
    return Grid.BlocksBridge.Takeover()
end
-- 增量删除：参数是（已处理到的序号, 维度）两个位置参数。
-- 同 mcf_blocks_segments：引擎会 unpack 数组，维度必须是第二个位置参数，
-- 否则被当成缺省 → 取框架当前视图维度，把别的维度的删除事件灌进模块镜像。
function mcf_blocks_removed(seq, dim)
    if type(seq) == "table" then
        local bag = seq
        seq = bag[1]
        if dim == nil then dim = bag[2] end
        if seq == nil then seq = bag.seq end
        if dim == nil then dim = bag.dim end
    end
    return Grid.BlocksBridge.Removed({ seq = seq, dim = dim })
end
-- 生成状态：{ done = 地形+矿物是否都生成完, blocks = 当前方块数, dim = 维度 }
-- 参数是维度；不传 = 当前视图维度（同 mcf_blocks_layout）
function mcf_blocks_status(dim)
    if type(dim) == "table" then
        local bag = dim
        dim = bag[1]
        if dim == nil then dim = bag.dim end
    end
    return Grid.BlocksBridge.Status({ dim = dim })
end
-- 透视状态：模块接管渲染后自己算矿的遮罩，模式/半径从这里取
function mcf_blocks_xray()
    return Grid.BlocksBridge.Xray()
end
-- 被闭合空间遮罩盖住的空气格：模块靠它判断矿是不是真的露在外面
function mcf_blocks_hidden()
    return Grid.BlocksBridge.Hidden()
end
-- 流动效果开关：{ on = 是否逐帧流动, rotate = 横向是否用 RotateSpriteControl }
function mcf_blocks_flow()
    return Grid.BlocksBridge.Flow()
end
-- 模块回报：它那边现在画了多少方块控件（框架看门狗用）
-- 模块传的是数组 { count }，引擎 unpack 后这里第一个参数就是数字。
function mcf_blocks_module_live(args)
    if Blocks ~= nil and Blocks.Render ~= nil then
        local count = args
        if type(args) == "table" then
            count = args[1]
            if count == nil then
                count = args.count
            end
        end
        if type(count) ~= "number" then
            count = 0
        end
        Blocks.Render.moduleLive = math.floor(count)
-- 注意：这里不能用 Util 这个短名，它只是各文件里的 local 别名；
-- 本文件没有定义它，跨脚本调用时会报 "attempt to index global 'Util'"。
        Blocks.Render.moduleLiveFrame = Grid.Utils.frame or 0
    end
    return { ok = true }
end
-- 黑夜遮罩状态：_mcf_world 方块模块随方块渲染同帧拉取（透明度 / 层级 / 分块 / 调试光亮区）
function mcf_night_mask_state()
    if type(MCFNight) ~= "table" or type(MCFNight.MaskState) ~= "function" then
        return { ok = false, alpha = 0 }
    end
    local ok, state = MCF_Invoke(MCFNight.MaskState)
    if ok and type(state) == "table" then return state end
    return { ok = false, alpha = 0 }
end
-- 投票事件入口
-- 客户端点卡片 -> SendScriptEvent("MCF_ModeVoteCast"/"MCF_DetailVoteCast", ...)
-- 这些函数会在所有端的根脚本里同帧执行，再写 data 里的共享投票状态。
-- 和其它跨模组入口一样，必须是根 script.lua 的全局函数。
-- ★ 两段式：模式投票 3 个入口，详情投票 3 个入口，处理器本体在
-- scripts/vote/vote.lua（Vote.*）与 scripts/vote/detail.lua（Grid.DetailVote.*）。
function MCF_BlockBatch(params)
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.OnBatch) == "function" then
        local ok, err = MCF_Invoke(Grid.BlockSync.OnBatch, params)
        if not ok then
            Grid.Utils.ErrorRate("blockbatch", "block batch failed: " .. tostring(err))
        end
    end
end
-- 玩家挖/放方块的同步事件：params = "col|row|name"（name 为空 = 挖掉）
function MCF_BlockSet(params)
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.OnEvent) == "function" then
        local ok, err = MCF_Invoke(Grid.BlockSync.OnEvent, params)
        if not ok then
            Grid.Utils.ErrorRate("blocksync", "block set failed: " .. tostring(err))
        end
    end
end
-- 爆炸破坏方块的共同事件：params = "serial|ownerPid|col|row|kind"
-- 权威端（爆炸主人的客户端）一次爆炸只发一条，全端同帧、用同一个爆心格子跑
-- 同一段扫描 + 删除（处理器在 scripts/explosion.lua 的 E.OnDestructShared）。
-- ★ 这里取代了旧的"逐格 MCF_BlockSet 广播"：那条通道每条消息都没有 ACK、
-- 没有发送端重试、没有对账，丢一条就在那台客户端永久留一块幽灵方块。
function MCF_ExplosionDestruct(params)
    if Grid.Explosion ~= nil and type(Grid.Explosion.OnDestructShared) == "function" then
        local ok, err = MCF_Invoke(Grid.Explosion.OnDestructShared, params)
        if not ok then
            Grid.Utils.ErrorRate("boomdestruct", "explosion destruct failed: " .. tostring(err))
        end
    end
end
-- 钓鱼竿拉射弹的共同事件：params = "serial|pid|targetId|vx|vy"（格/秒）。
-- 发送端 scripts/fishing_rod.lua 的 PullHookedProj（勾住点燃 TNT / 火焰弹 /
-- 风弹后右键收杆），经 Outbox 在框架物理帧发出；全端（含发起端回环）在
-- 事件帧把目标射弹速度置位（处理器 T.OnPullShared 做 (pid, serial) 去重）。
function MCF_RodPull(params)
    if Grid.Rod ~= nil and type(Grid.Rod.OnPullShared) == "function" then
        local ok, err = MCF_Invoke(Grid.Rod.OnPullShared, params)
        if not ok then
            Grid.Utils.ErrorRate("rodpull", "rod pull failed: " .. tostring(err))
        end
    end
end
-- 挖掘裂纹同步事件：params = "col|row|stage|client"
-- stage >= 0 在那一格画对应阶段的裂纹；stage = -1 擦掉。
-- 发送端是 scripts/blocks/mining.lua 的 QueueOverlay（经 Outbox 排队，
-- 在框架自己的物理帧发出），收端只做纯视觉，不写任何权威数据。
function MCF_MiningOverlay(params)
    if Blocks ~= nil and Blocks.Mining ~= nil
        and type(Blocks.Mining.OnOverlayEvent) == "function" then
        local ok, err = MCF_Invoke(Blocks.Mining.OnOverlayEvent, params)
        if not ok then
            Grid.Utils.ErrorRate("miningsync", "mining overlay event failed: " .. tostring(err))
        end
        return ok
    end
    return false
end
-- 世界重同步握手事件（，见 scripts/api.lua 的 Resync* 三件套）：
-- 重进/中途加入端发 MCF_WorldResyncRequest，只有房主应答：
-- 重发方块改动全量 + 容器全量 + 掉落物兜底，最后广播 MCF_WorldResyncDone。
function MCF_WorldResyncRequest(params)  -- 重进/中途加入端请求房主重发世界状态
    if Grid.Api ~= nil and type(Grid.Api.ResyncRespond) == "function" then
        local ok, err = MCF_Invoke(Grid.Api.ResyncRespond, params)
        if not ok then
            Grid.Utils.ErrorRate("resync", "world resync respond failed: " .. tostring(err))
        end
        return ok
    end
    return false
end
function MCF_WorldResyncDone(params)  -- 收到房主的补发完成标记（请求端停止重试）
    if Grid.Api ~= nil and type(Grid.Api.ResyncMarkDone) == "function" then
        return MCF_Invoke(Grid.Api.ResyncMarkDone, params)
    end
    return false
end
-- F4: 重同步握手专用的带序号补发分片（"seq|total|格子..."），收端逐包
-- 计数用于到货确认（ResyncMarkDone 对账"应到/实到"）。与玩法批量的
-- MCF_BlockBatch 分开走，互不干扰。
function MCF_ResyncBatch(params)
    if Grid.BlockSync ~= nil and type(Grid.BlockSync.OnResyncBatch) == "function" then
        local ok, err = MCF_Invoke(Grid.BlockSync.OnResyncBatch, params)
        if not ok then
            Grid.Utils.ErrorRate("resyncbatch", "resync batch failed: " .. tostring(err))
        end
        return ok
    end
    return false
end
-- 群系模组 / 其它模组的公开接口
function mcf_blocks_register(specs)
    if type(specs) ~= "table" then return {} end
    local ids = {}
    for i = 1, #specs do
        local spec = specs[i]
        if type(spec) == "table" then
            ids[i] = Blocks.AutoRegister(spec)
        else
            ids[i] = 0
        end
    end
    return ids
end
-- 批量放方块（群系铺草皮、长树、长草用）
-- cells = { { col, row, type, layer }, ... }
-- 返回数组 { 实际放下的格数 }
-- 为什么返回数组不返回数字：跨脚本的返回值走同一套序列化，数组最稳；
-- 群系模组那边读 result[1]。
-- 悬停提示：把"内容 + 行序 + 配色 + 折行 + 几何"整份交给 _MCF_world 的容器面板。
-- 唯一真源是 MCFModules.inventory_ui.TooltipLines —— 背包 / JEI 用的就是这一份。
-- 容器面板（箱子 / 熔炉 / 商店）是 _MCF_world 自己的控件，那边的提示框原本自己
-- 拼一份文案，结果标题和数量对得上、其余全缺：没有"工具 · 斧 · 等级 3"、
-- 没有"护具 · 头盔 · 防御 3"、没有方块简介、没有底部操作提示，颜色也不是同一套。
-- 用户看到的就是"箱子里悬停和背包里悬停显示的信息不一样"。
-- 现在只留一份内容生成器，容器面板通过本接口取走，三处必然逐字一致。
-- 参数（除 item 外都可选）：item, count, label, worn, showHint,
--   needPrice + level（商店格：等级不足时在"经验购买"行后补一行红字）
-- 返回：{ ok=true, rows={ {text,r,g,b,a,style,gap,px}, ... },
--         padX, padY, lineHeight, minWidth, maxWidth, offsetX, offsetY,
--         screenW, screenH, rightAnchor, bg={r,g,b,a}, border={r,g,b,a} }
-- ★ 只在**运行期**读 MCFModules.inventory_ui：本文件在启动早期由 script/01_bootstrap
-- 之后装载，那时 ui.lua 还没跑（MCFModules.inventory_ui 尚不存在）。
-- 跨脚本只传标量 / 数组：颜色拆成四个数，调用方用 MakeColour 重建。
function mcf_api_TooltipRows(args)
    if type(args) ~= "table" then return { ok = false } end
    local item = args.item
    if type(item) ~= "string" or item == "" then return { ok = false } end
    local ui = nil
    if type(MCFModules) == "table" then ui = MCFModules.inventory_ui end
    if type(ui) ~= "table" or type(ui.TooltipLines) ~= "function" then
        return { ok = false }
    end
    local s = {}
    if type(ui.UI) == "table" and type(ui.UI.settings) == "table" then
        s = ui.UI.settings
    end
    local entry = {
        item = item,
        showHint = (args.showHint ~= false),
        worn = (args.worn == true),
    }
    local count = tonumber(args.count)
    if count ~= nil and count > 0 then entry.count = math.floor(count) end
-- 容器面板（箱子 / 熔炉 / 末影箱）传入的当前耐久：显示"耐久 X / Y"用
    local dur = tonumber(args.dur)
    if dur ~= nil and dur > 0 then entry.dur = math.floor(dur) end
    if type(args.label) == "string" and args.label ~= "" then entry.label = args.label end
-- 附魔行：容器面板（附魔台 / 铁砧 / 箱子）把实例词条透传进来，
-- 由 TooltipLines 按全家族共用的等级配色生成"锋利 III"这样的行。
-- 接受包串或数字等级表；其它形态一律忽略（不猜、不崩）。
    local ench = args.ench
    if type(ench) == "string" and ench ~= "" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        ench = MCF_ENCH.Unpack(ench)
    end
    if type(ench) == "table" and next(ench) ~= nil then entry.ench = ench end
-- 商店专用：等级不足那一行也按同一套语言表生成，借助 TooltipLines 的扩展点
-- 紧跟"经验购买"行，避免容器面板那边再拼一段和背包不一致的文案。
    local opts = {}
    local needPrice = tonumber(args.needPrice)
    local level = tonumber(args.level)
    if needPrice ~= nil and needPrice >= 1 and level ~= nil and level < needPrice then
        local zh = string.format("需要 %d 级（当前 %d 级）",
            math.floor(needPrice), math.floor(level))
        local en = string.format("Requires Lv.%d (you have %d)",
            math.floor(needPrice), math.floor(level))
        local text = zh
        if type(MCFPlayers) == "table" and type(MCFPlayers.LangPick) == "function" then
            local okL, picked = MCF_Invoke(MCFPlayers.LangPick, zh, en)
            if okL and type(picked) == "string" and picked ~= "" then text = picked end
        end
        opts.extraAfterPrice = { { text = text, colour = { 235, 120, 120, 255 } } }
    end
    local okLines, lines = MCF_Invoke(ui.TooltipLines, entry, opts)
    if not okLines or type(lines) ~= "table" then return { ok = false } end
-- 跨脚本只传标量：颜色拆成 r/g/b/a 四个数，调用方用 MakeColour 重建
    local rows = {}
    for i = 1, #lines do
        local ln = lines[i]
        if type(ln) == "table" and type(ln.text) == "string" then
            local col = ln.colour
            local r, g, b, a = 255, 255, 255, 255
            if type(col) == "table" then
                r = tonumber(col[1]) or r
                g = tonumber(col[2]) or g
                b = tonumber(col[3]) or b
                a = tonumber(col[4]) or a
            end
            rows[#rows + 1] = {
                text = ln.text,
                r = math.floor(r), g = math.floor(g),
                b = math.floor(b), a = math.floor(a),
                style = tostring(ln.style or "Normal"),
                gap = tonumber(ln.gap) or 0,
-- 行宽用 TooltipLines 的 realPx（估算 × 实测校正比例），和背包定底板宽度同源
                px = tonumber(ln.realPx) or 0,
            }
        end
    end
    local function Pack(colour, fallback)
        if type(colour) == "table" then
            return {
                math.floor(tonumber(colour[1]) or 255),
                math.floor(tonumber(colour[2]) or 255),
                math.floor(tonumber(colour[3]) or 255),
                math.floor(tonumber(colour[4]) or 255),
            }
        end
        return fallback
    end
    local bg, border = nil, nil
    if type(ui.TooltipColour) == "function" then
        local okBg, colBg = MCF_Invoke(ui.TooltipColour, "tooltipBgColour", s.tooltipBgColour)
        if okBg then bg = Pack(colBg, nil) end
        local okBd, colBd = MCF_Invoke(ui.TooltipColour, "tooltipBorderColour", s.tooltipBorderColour)
        if okBd then border = Pack(colBd, nil) end
    end
-- 屏幕尺寸：和背包贴边翻转用同一个数（探针实测 > config 缺省）。
-- 整段 pcall：探针控件建不出来也必须是"退回 1920"，不能连累提示框消失。
    local sw, sh = nil, nil
    if type(ui.TipScreenBounds) == "function" then
        local okB, bw, bh = pcall(ui.TipScreenBounds)
        if okB and tonumber(bw) ~= nil and tonumber(bw) > 32 then
            sw, sh = tonumber(bw), tonumber(bh)
        end
    end
    if sw == nil then sw = tonumber(s.screenWidth) or 1920 end
    if sh == nil then sh = tonumber(s.screenHeight) or 1080 end
    local rightAnchor = true
    if type(ui.TipRightAllowed) == "function" then
        local okRa, ra = pcall(ui.TipRightAllowed)
        if okRa and ra == false then rightAnchor = false end
    end
    return {
        ok = true,
        rows = rows,
        padX = tonumber(s.tooltipPaddingX) or 9,
        padY = tonumber(s.tooltipPaddingY) or 7,
        lineHeight = tonumber(s.tooltipLineHeight) or 16,
        minWidth = tonumber(s.tooltipMinWidth) or 128,
        maxWidth = tonumber(s.tooltipWidth) or 300,
        offsetX = tonumber(s.tooltipOffsetX) or 16,
        offsetY = tonumber(s.tooltipOffsetY) or 16,
        screenW = sw,
        screenH = sh,
        rightAnchor = rightAnchor,
        bg = bg,
        border = border,
    }
end
