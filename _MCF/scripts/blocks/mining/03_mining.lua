local __MCF_SCOPE = MCFModules.blocks_mining -- 本机模块上下文
-- 前置分片声明的共用依赖
local Config = __MCF_SCOPE.Config
local Util = __MCF_SCOPE.Util
local GridGrid = __MCF_SCOPE.GridGrid
local NextSoundInterval = __MCF_SCOPE.NextSoundInterval
local PlayMiningSound = __MCF_SCOPE.PlayMiningSound
local ClearRemoteOverlays = __MCF_SCOPE.ClearRemoteOverlays
local RemoteTick = __MCF_SCOPE.RemoteTick
local DeleteOverlay = __MCF_SCOPE.DeleteOverlay
local ShowOverlay = __MCF_SCOPE.ShowOverlay
local CellBlockedByActor = __MCF_SCOPE.CellBlockedByActor
local DistanceToCell = __MCF_SCOPE.DistanceToCell
local LogBlocked = __MCF_SCOPE.LogBlocked
-- 清空当前挖掘进度（不清 holding、不清目标格）
-- 进度按"从 startedAt 到现在的真实时间 × 当前速度"折算，换到更快的工具后
-- 切换前那段等待会被按新速度重算，方块一帧内被挖掉（用户反馈的瞬间挖掘）。
-- 有裂纹就删掉（非 silent：顺便通知别的端擦掉这一格的远程裂纹）。
function Blocks.Mining.ClearProgress()
    Blocks.Mining.progress = 0
    Blocks.Mining.startedAt = nil
    Blocks.Mining.mineType = nil
    Blocks.Mining.soundTimer = 0
    Blocks.Mining.soundInterval = NextSoundInterval()
    if Blocks.Mining.stage >= 0 or Blocks.Mining.control ~= nil then
        DeleteOverlay()
    end
end
-- 每渲染帧调一次
function Blocks.Mining.Frame(timeDelta)
-- 别人的裂纹每帧都要看有没有过期（本机没在挖时也要清）
    RemoteTick(timeDelta)
    if not Blocks.Mining.enabled then
        Blocks.Mining.holding = false
        Blocks.Mining.col = nil
        Blocks.Mining.row = nil
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        if Blocks.Mining.control ~= nil then DeleteOverlay() end
        return
    end
    if Blocks.Mining.combatHold == true then
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        Blocks.Mining.stage = -1
        if Blocks.Mining.control ~= nil then DeleteOverlay() end
        return
    end
-- 手持方块 / 工具 / 等级变了：作废当前进度。
-- 必须在算进度之前清，保证换工具后的第一个显示帧从 0 重新计时；
-- 否则旧进度会被新工具的倍率放大，表现为"切一下就瞬挖"。
    local effLv = 0
    if type(Blocks.Mining.heldEnch) == "table" then
        effLv = math.floor(tonumber(Blocks.Mining.heldEnch.efficiency) or 0)
        if effLv < 0 then effLv = 0 elseif effLv > 5 then effLv = 5 end
    end
    local toolSig = tostring(Blocks.Mining.heldBlock or "") .. "|"
        .. tostring(Blocks.Mining.heldTool or "") .. "|"
        .. tostring(math.floor(tonumber(Blocks.Mining.heldTier) or 0)) .. "|"
        .. tostring(effLv)
    if Blocks.Mining.toolSig ~= nil and Blocks.Mining.toolSig ~= toolSig then
        Blocks.Mining.ClearProgress()
    end
    Blocks.Mining.toolSig = toolSig
-- 时间步长归一化成"秒"：
-- OnUpdate 的 timeDelta 单位在不同分支/版本上可能是秒也可能是毫秒，
-- 大于 1 一律按毫秒处理。之前没做这一步，卡顿钳到 0.2 之后
-- 一帧就推进 0.2 * speed / hardness > 1，方块直接瞬间消失。
    local now = Util.SafeCall("GetRealTime")
    if not Util.IsFinite(now) then now = nil end
    local previous = Blocks.Mining.lastUpdate
    if now ~= nil then Blocks.Mining.lastUpdate = now end
    local dt
    if now ~= nil and previous ~= nil then
        dt = now - previous
    else
        dt = timeDelta
        if not Util.IsFinite(dt) or dt <= 0 then
            dt = 1 / 60
        elseif dt > 1 then
            dt = dt / 1000
        end
    end
    if not Util.IsFinite(dt) or dt < 0 then dt = 0 end
    if dt > 0.1 then dt = 0.1 end
    local col, row = GridGrid.MouseCell()
    local hardness = nil
    local targetType = nil
    if col ~= nil and row ~= nil then
-- HardnessAt 同时把方块 typeId 还回来：后面算工具倍率 / 掉落要用
        local h, tid = Blocks.Mining.HardnessAt(col, row)
        hardness = h
        targetType = tid
-- 破坏检查：距离 + 路径（和选框、HUD 共用同一条规则）。
-- 检查不过就当没有目标：进度清零、裂纹删掉、一个字节都不改。
        if hardness ~= nil then
            local okBreak, why = Blocks.Mining.CanBreakAt(col, row)
            if not okBreak then
                Blocks.Mining.lastBreakReason = why
                hardness = nil
                targetType = nil
                if why == "path_blocked" then
                    LogBlocked("break", why, col, row)
                end
            else
                Blocks.Mining.lastBreakReason = nil
            end
        end
    end
-- 换目标格（或者鼠标移出网格）：进度清零、裂纹删掉
    if col ~= Blocks.Mining.col or row ~= Blocks.Mining.row then
        Blocks.Mining.col = col
        Blocks.Mining.row = row
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        Blocks.Mining.soundTimer = 0
        Blocks.Mining.soundInterval = NextSoundInterval()
        DeleteOverlay()
    end
    if not Blocks.Mining.holding or hardness == nil then
        if Blocks.Mining.progress > 0 then Blocks.Mining.progress = 0 end
        Blocks.Mining.startedAt = nil
        Blocks.Mining.mineType = nil
        if Blocks.Mining.stage >= 0 then DeleteOverlay() end
        Blocks.Mining.soundTimer = 0
        Blocks.Mining.soundInterval = NextSoundInterval()
        return
    end
-- 破坏检查的第二种情况：挖到一半这一格被换成别的方块
-- （别的玩家放置 / 同步重放 / 树叶枯萎）。类型变了就作废，
-- 否则会按旧方块的硬度、旧方块的掉落把新方块"挖"掉。
    if Blocks.Mining.mineType ~= nil and targetType ~= nil
        and Blocks.Mining.mineType ~= targetType then
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        Blocks.Mining.mineType = nil
        Blocks.Mining.lastBreakReason = "target_changed"
        LogBlocked("break", "target_changed", col, row)
        DeleteOverlay()
        return
    end
-- 工具门槛只影响速度与 HUD 提示：不满足也能挖掉（方块永远可破坏），
-- 掉落由 config/blocks.lua 的 DropRequiresTier 决定，这里不再中断挖掘。
    Blocks.Mining.lastHarvestOk = (targetType == nil) or (type(Blocks.CanHarvest) ~= "function")
        or (Blocks.CanHarvest(targetType, Blocks.Mining.heldTool, Blocks.Mining.heldTier) == true)
-- 挖掘音效：按 [MiningSoundMinInterval, MiningSoundMaxInterval] 随机间隔循环
    Blocks.Mining.soundTimer = Blocks.Mining.soundTimer + dt
    if Blocks.Mining.soundTimer >= Blocks.Mining.soundInterval then
        Blocks.Mining.soundTimer = 0
        Blocks.Mining.soundInterval = NextSoundInterval()
        PlayMiningSound(col, row)
    end
    local speed = Config.MiningSpeed
    if not Util.IsFinite(speed) or speed <= 0 then speed = 1 end
-- 工具倍率：类型对 -> 按等级加速；类型不对 -> 慢很多；等级不够 -> 空手速度
    if targetType ~= nil and type(Blocks.SpeedMultiplier) == "function" then
        local mult = Blocks.SpeedMultiplier(targetType,
            Blocks.Mining.heldTool, Blocks.Mining.heldTier)
        if Util.IsFinite(mult) and mult > 0 then speed = speed * mult end
    end
-- 效率：每级 +25% 挖掘速度（5 级约 2.25 倍），与工具类型倍率相乘。
    if effLv > 0 then speed = speed * (1 + 0.25 * effLv) end
    -- 起床战争挖掘疲劳陷阱：读共享记录到期帧（各端共同帧号），只影响本机挖掘速度表现
    local trapsMod = (type(Grid) == "table") and Grid.BedWarsTraps or nil
    if trapsMod and type(trapsMod.LocalMineSpeedMul) == "function" then
        local okM, mul = pcall(trapsMod.LocalMineSpeedMul)
        if okM and tonumber(mul) ~= nil and mul > 0 and mul < 1 then speed = speed * mul end
    end
if now ~= nil and Blocks.Mining.startedAt == nil then
        Blocks.Mining.startedAt = now
-- 记下开始挖的是什么方块：中途被换掉就作废（见上面的 target_changed）
        Blocks.Mining.mineType = targetType
    end
    local elapsed = nil
    if now ~= nil and Blocks.Mining.startedAt ~= nil then
        elapsed = now - Blocks.Mining.startedAt
        if elapsed < 0 then elapsed = 0 end
-- 直接按真实经过时间算，不累加每帧 delta：帧率/卡顿不会改变挖速
        Blocks.Mining.progress = elapsed * speed / hardness
    else
        local delta = dt * speed / hardness
        if delta > 0.5 then delta = 0.5 end
        Blocks.Mining.progress = Blocks.Mining.progress + delta
    end
    if Blocks.Mining.progress >= 1 then
        local target = Blocks.Get(Blocks.At(col, row))  -- 完成进度时的目标方块定义
        if target and Grid.Actions then
            local sent = Grid.Actions.Request("B", col, row, target.name)
            if sent ~= true then
-- 落下失败以前完全无痕迹：进度已清零、方块还在，表现就是"挖了没反应、不掉东西"。
-- 这里只留一行现场，方便区分本地预检 / 共同校验 / 维度闸哪一道拒的。
                Util.LogBoth("[MCF][DIAG] break request rejected col=" .. tostring(col)
                    .. " row=" .. tostring(row) .. " name=" .. tostring(target.name)
                    .. " reason=" .. tostring(Blocks.Mining.lastBreakReason))
            end
-- 连锁破坏（需求 2026-11-23）：按住 F 且工具规则通过时，紧随"破坏"请求再发一条
-- follow-up 连锁请求。共同侧只有确认起始格已被上面这条 B 真正挖掉后才连锁剩余
-- 方块（B 被拒时起始格还在，C 会被共同侧直接拒绝）；工具不对（矿石非镐 /
-- 原木非"空手或斧"）不发请求，白框预览也不会亮。
            if sent == true and type(Grid.Input) == "table"
                and Grid.Input.chainHeld == true
                and type(Blocks.Chain) == "table"
                and type(Blocks.Chain.RequestReady) == "function"
                and Blocks.Chain.RequestReady(target, Blocks.Mining.heldBlock,
                    Blocks.Mining.heldTool) == true then
                Grid.Actions.Request("C", col, row, target.name)
            end
        end
-- 手臂动画：通知玩家模块播一次挖掘动作
        Blocks.Mining.lastBreakAt = Util.SafeCall("GetRealTime")
        Blocks.Mining.broken = Blocks.Mining.broken + 1
        Blocks.Mining.progress = 0
        Blocks.Mining.startedAt = nil
        DeleteOverlay()
        return
    end
    local stages = math.max(1, math.floor(Config.DestroyStages))
    local stage = math.floor(Blocks.Mining.progress * stages)
    if stage < 0 then stage = 0 end
    if stage >= stages then stage = stages - 1 end
    if stage ~= Blocks.Mining.stage then
        ShowOverlay(col, row, stage)
    end
end
-- 天空方向（+1 / -1）：树苗要种在"下方"，也就是 -skyStep 那一格
local function SkyStep()
    local step = -1
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then step = v end
    end
    return step
end
-- 跨模组钩子：放置前问玩家模块"背包里有没有这个物品"，
-- 放置成功后通知它扣掉一个。拿不到玩家模块时按"允许、不扣"处理。
-- 功能方块（工作台 / 熔炉）的 GUI 在功能模块里
local function CanPlaceHook(name)
    if type(MCF_CallScript) ~= "function" then return true end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_can_place", { name }, nil)
    if not ok then return true end
-- 明确的 false 才算拒绝；nil / 其它都放行
    if ret == false then return false end
    if type(ret) == "table" and ret.ok == false then return false end
    if type(ret) == "table" and ret.data == false then return false end
    return true
end
local function OnPlacedHook(name, col, row)
    if type(MCF_CallScript) ~= "function" then return end
    MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_on_placed", { name, col, row }, nil)
-- 群系模组：玩家种下的树苗要立刻进生长队列。
-- 只把 sapling 转过去（桥里自己判断），别的方块不多花跨模组调用。
    if Grid.BiomeBridge ~= nil
        and type(Grid.BiomeBridge.NotifyBlockPlaced) == "function" then
        MCF_Invoke(Grid.BiomeBridge.NotifyBlockPlaced, col, row, name, Blocks.viewDim)
    end
end
-- 放置距离（格）= 基础 MaxPlaceCells + 当前模式的额外加成
-- （config/blocks.lua 的 PlaceReachBonus 表，按模式取值；表里没写的模式 = 不加成）。
-- ★ 唯一的读取口。本地预检（本文件的 CanPlaceAt）与共同落地裁决
-- （scripts/actions_sync.lua 的 SharedReach）**必须**读同一个函数：
-- 只改一处、两边同时生效；两边不一致就会出现"手上放了、方块没出现"
-- （本地放行、共同裁决判超距），而且各端结论还可能不同。
-- ★ 模式取 Grid.Mode.Current()（读共同 data.mcfMode）：模式是共同值、配置是
-- 同一份文件，所以各端算出来的距离恒等，不会分叉。
-- ★ 基础距离为 0 时保持"0 = 不限制"的原语义（加成本身没有意义）。
function Blocks.Mining.PlaceReachCells()
    local base = tonumber(Config.MaxPlaceCells)
    if base == nil then base = 2 end
    if base <= 0 then return 0 end
    local bonusTable = Config.PlaceReachBonus
    if type(bonusTable) ~= "table" then return base end
    local mode = "survival"
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, current = MCF_Invoke(Grid.Mode.Current)
        if ok and type(current) == "string" and current ~= "" then mode = current end
    end
    local bonus = tonumber(bonusTable[mode]) or 0
    if bonus ~= bonus or bonus < 0 then bonus = 0 end
    if bonus > 16 then bonus = 16 end
    return base + bonus
end
-- 检查这一格能不能放这种方块；返回 ok, reason
-- reason: "occupied" / "too_far" / "blocked_by_actor" / "unknown_block"
-- / "no_item" / "sapling_needs_soil"
function Blocks.Mining.CanPlaceAt(col, row, name)  -- 检查这一格能不能放这种方块；返回 ok, reason
    if type(name) ~= "string" or name == "" then return false, "unknown_block" end
    if col == nil or row == nil then return false, "outside_grid" end
    if not GridGrid.InRange(col, row) then return false, "outside_grid" end
-- 模式放置规则钩子（起床战争：玩家初始点 / 物资生成点 / 村民位置的 3x3 内禁止放置）。
-- config/mode.lua 的 ProtectZoneEnabled = false，
-- PlaceBlocked 恒返回 nil —— 这里等于不拦（代码保留，改回 true 即恢复）。
-- 由 mode/bedwars.lua 的 PlaceBlocked 决定；其它模式返回 nil，完全不干预。
-- 放在最前面：床 / 树苗 / 流体替换 / 背包校验等所有分支都要先过这一关。
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.PlaceBlocked) == "function" then
        local okRule, deny = MCF_Invoke(Grid.BedWars.PlaceBlocked, col, row, name)
        if okRule and type(deny) == "string" then return false, deny end
    end
-- 已经有方块就不覆盖（避免误操作把地形糊掉）
-- 水 / 岩浆是流体不是方块 —— 对着它们放方块就是直接替换掉，
-- 不再当成 "occupied" 拦下来。
    local existing = Blocks.At(col, row)
    if existing ~= 0 then
        local existingDef = Blocks.byId[existing]
        local replaceable = (existingDef ~= nil)
            and (existingDef.liquid ~= nil or existingDef.category == "liquid")
        if not replaceable then return false, "occupied" end
    end
-- 距离门：基础 MaxPlaceCells + 模式加成，见 PlaceReachCells 的说明。
-- 这里的距离用**本机**人物位置算（预检），共同裁决用的是已广播的共同位置
-- （actions_sync 的 SharedReach 还额外留了 ActionReachSlackCells 的容差）。
    local reach = Blocks.Mining.PlaceReachCells()
    if reach > 0 and DistanceToCell(col, row) > reach then return false, "too_far" end
-- 不能往自己身体占着的格子放
    if CellBlockedByActor(col, row) then return false, "blocked_by_actor" end
-- 视线被别的方块挡住（隔墙）-> 不能放
    local bc, br = Blocks.Mining.PathBlockedTo(col, row, Config.PlacePathCheck)
    if bc ~= nil then
        Blocks.Mining.blockedPathCol = bc
        Blocks.Mining.blockedPathRow = br
        return false, "path_blocked"
    end
-- 双格床：一件物品要占两格（床头 + 床尾），两格都得能落。
-- 朝向在这里只做本地预判（用本机人物位置推），真正的落点在共同事件
-- （MCF_BlockAction）里按共同朝向重算，所以这里判错也不会放歪。
    if type(Blocks.Bed) == "table" and Blocks.Bed.IsBedItem(name) then
        local okBed, whyBed = Blocks.Bed.CanPlaceAt(col, row,
            Blocks.Bed.LocalFacing(col, row))
        if not okBed then return false, whyBed or "occupied" end
        if not CanPlaceHook(name) then return false, "no_item" end
        return true, nil
    end
    local id = Blocks.IdOf(name)
    if id == 0 then return false, "unknown_block" end
-- 树苗必须种在泥土 / 任意草方块上
    local def = Blocks.byId[id]
    if def ~= nil and def.category == "sapling" then
        local belowRow = row - SkyStep()
        local belowType = 0
        if GridGrid.InRange(col, belowRow) then
            belowType = Blocks.At(col, belowRow) or 0
        end
        if not Blocks.CanPlantSapling(belowType) then
            return false, "sapling_needs_soil"
        end
    end
-- 火把等依赖下方实心支撑的方块：悬空、下方是液体/树苗/火把时不允许放置。
    if def ~= nil and def.restsOnSolid == true then
        if type(Blocks.HasSolidSupport) ~= "function" or not Blocks.HasSolidSupport(col, row) then
            return false, "needs_support"
        end
    end
-- 背包里得真的有这个物品（由玩家模块判定）
    if not CanPlaceHook(name) then return false, "no_item" end
    return true, nil
end
-- 右键功能方块：先问 _MCF_functions 这是什么类型的交互方块。
-- 返回 true = 已经打开了界面（工作台走玩家模块的格子界面，
-- 熔炉走功能模块的熔炉面板），调用方要吞掉这次右键。
function Blocks.Mining.UseAtMouse()
    local function Dbg(reason)
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            MCF_Invoke(Util.LogBoth, "[MCF][DIAG] rmb " .. tostring(reason))
        end
    end
    local col, row = GridGrid.MouseCell()
    if Blocks.Mining.__rmbSeen ~= true then
        Blocks.Mining.__rmbSeen = true
        local t0 = nil
        if col ~= nil and row ~= nil and type(Blocks.TypeAt) == "function" then
            t0 = Blocks.TypeAt(col, row)
        end
        local d0 = nil
        if t0 ~= nil and t0 ~= 0 and type(Blocks.Get) == "function" then d0 = Blocks.Get(t0) end
        Dbg("enter col=" .. tostring(col) .. " row=" .. tostring(row)
            .. " type=" .. tostring(t0) .. " name=" .. tostring(d0 ~= nil and d0.name))
    end
    if col == nil or row == nil then return false end
    if not GridGrid.InRange(col, row) then return false end
-- 要走近才能开：用独立交互距离，不是挖掘距离
    if not Blocks.Mining.CanInteract(col, row) then
        local nearType = Blocks.TypeAt(col, row)
        local nearDef = nearType ~= nil and Blocks.Get(nearType) or nil
        if nearDef ~= nil and nearDef.name ~= nil then
            Dbg("too far name=" .. tostring(nearDef.name)
                .. " cell=" .. tostring(col) .. "," .. tostring(row)
                .. " actorX=" .. tostring(Blocks.Mining.actorX)
                .. " actorY=" .. tostring(Blocks.Mining.actorY))
        end
        return false
    end
    local typeId = Blocks.TypeAt(col, row)
    if typeId == nil or typeId == 0 then return false end
    local def = Blocks.Get(typeId)
    if def == nil then Dbg("def nil type=" .. tostring(typeId)) return false end
-- 方块交互钩子：外部模组先看一眼，handled=true 就吃掉这次右键
    if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local ictx = {
            block = def.name, blockId = typeId, col = col, row = row,
            x = Blocks.Mining.actorX, y = Blocks.Mining.actorY, handled = false,
        }
        MCF_Invoke(MCFRegistry.Emit, "block.interact", ictx)
        if ictx.cancelled == true then return true end
        if ictx.handled == true then return true end
    end
    if type(MCF_CallScript) ~= "function" then Dbg("no MCF_CallScript") return false end
    local ok, kind = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        "mcf_functions_station_kind", { def.name }, nil)
    if not ok then Dbg("station_kind failed name=" .. tostring(def.name)) return false end
    if type(kind) ~= "string" or kind == "" then
-- 附魔拓展设备：world 不认识的方块再问拓展模组（附魔台 / 铁砧；书架无界面）
        local okEnch, kindEnch = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_enchant"), -1,
            "mcf_enchant_station_kind", { def.name }, nil)
        kind = (okEnch and type(kindEnch) == "string" and kindEnch ~= "") and kindEnch or nil
        if kind == nil then return false end
    end
    Dbg("kind=" .. kind .. " name=" .. tostring(def.name) .. " cell=" .. tostring(col) .. "," .. tostring(row))
    if kind == "furnace" then
        local ok2, opened = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
            "mcf_functions_open_furnace", { col, row }, nil)
        if not ok2 or opened ~= true then
            Dbg("furnace open failed ok=" .. tostring(ok2) .. " opened=" .. tostring(opened))
        end
        return ok2 and opened == true
    end
    if kind == "chest" then
-- 箱子也走功能模块自己的面板（27 格存储）
        local ok2, opened = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
            "mcf_functions_open_chest", { col, row }, nil)
        if not ok2 or opened ~= true then
            Dbg("chest open failed ok=" .. tostring(ok2) .. " opened=" .. tostring(opened))
        end
        if ok2 and opened == true and type(Grid.Sound) == "table"
            and type(Grid.Sound.ChestOpen) == "function" then
            MCF_Invoke(Grid.Sound.ChestOpen, "normal", col, row)
        end
        return ok2 and opened == true
    end
    if kind == "enderchest" then
-- 末影箱：同一个 27 格面板，数据换成当前玩家自己的仓库（每人一份）
        local ok2, opened = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
            "mcf_functions_open_ender_chest", { col, row }, nil)
        if not ok2 or opened ~= true then
            Dbg("ender chest open failed ok=" .. tostring(ok2) .. " opened=" .. tostring(opened))
        end
        if ok2 and opened == true and type(Grid.Sound) == "table"
            and type(Grid.Sound.ChestOpen) == "function" then
            MCF_Invoke(Grid.Sound.ChestOpen, "ender", col, row)
        end
        return ok2 and opened == true
    end
    if kind == "enchant_table" or kind == "anvil" then
-- 附魔台 / 铁砧：面板与交互都在 _MCF_world 的功能站框架里（与箱子 / 熔炉同一份）
        local ok2, opened = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
            "mcf_functions_open_at", { col, row, def.name }, nil)
        if not ok2 or opened ~= true then
            Dbg("ench open failed ok=" .. tostring(ok2) .. " opened=" .. tostring(opened))
        end
        return ok2 and opened == true
    end
-- 工作台：交给玩家模块的 3x3 格子界面（它自己管格子数据和同步）
    local ok3, opened = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_open_workbench", { col, row }, nil)
    if not ok3 then Dbg("workbench call failed") return false end
    if opened ~= true then Dbg("workbench open failed opened=" .. tostring(opened)) end
    return opened == true
end
function Blocks.Mining.PlaceAtMouse(name)
    local col, row = GridGrid.MouseCell()
    local ok, reason = Blocks.Mining.CanPlaceAt(col, row, name)
    if not ok then
        Blocks.Mining.lastPlaceReason = reason
        if reason == "sapling_needs_soil" then
            Blocks.Mining.blockedSapling = (Blocks.Mining.blockedSapling or 0) + 1
        elseif reason == "needs_support" then
            Blocks.Mining.blockedSupport = (Blocks.Mining.blockedSupport or 0) + 1
        elseif reason == "blocked_by_actor" then
            Blocks.Mining.blockedPlace = (Blocks.Mining.blockedPlace or 0) + 1
        elseif reason == "no_item" then
            Blocks.Mining.blockedNoItem = (Blocks.Mining.blockedNoItem or 0) + 1
        elseif reason == "path_blocked" then
            Blocks.Mining.blockedPath = (Blocks.Mining.blockedPath or 0) + 1
            LogBlocked("place", reason, col, row)
        elseif reason == "occupied" then
            Blocks.Mining.blockedOccupied = (Blocks.Mining.blockedOccupied or 0) + 1
        end
        return false
    end
    Blocks.Mining.lastPlaceReason = nil
    local id = Blocks.IdOf(name)
    local placed = Blocks.Place(col, row, id)
    if placed and Grid.BlockSync ~= nil
        and type(Grid.BlockSync.RecordEdit) == "function" then
        Grid.BlockSync.RecordEdit(col, row, name)
    end
    if Grid.Selection ~= nil and type(Grid.Selection.Invalidate) == "function" then
        MCF_Invoke(Grid.Selection.Invalidate)
    end
-- 扣掉背包/快捷栏里的一个（玩家模块负责，所有端同步）
    OnPlacedHook(name, col, row)
-- 手臂动画：通知玩家模块播一次放置动作
    Blocks.Mining.lastPlaceAt = Util.SafeCall("GetRealTime")
    Blocks.Mining.lastPlaceItem = name
    return true
end
-- 换局 / 重置：清掉进度和裂纹，开关状态回到配置
function Blocks.Mining.Reset()
    Blocks.Mining.col = nil
    Blocks.Mining.row = nil
    Blocks.Mining.progress = 0
    Blocks.Mining.startedAt = nil
    Blocks.Mining.lastUpdate = nil
    Blocks.Mining.holding = false
    Blocks.Mining.broken = 0
    Blocks.Mining.soundTimer = 0
    Blocks.Mining.soundInterval = NextSoundInterval()
    Blocks.Mining.enabled = Config.MiningEnabled == true
    Blocks.Mining.actorX = nil
    Blocks.Mining.actorY = nil
    Blocks.Mining.heldBlock = ""
    Blocks.Mining.heldTool = nil
    Blocks.Mining.heldTier = 0
    Blocks.Mining.lastHarvestOk = true
    Blocks.Mining.lastPlaceAt = nil
    Blocks.Mining.lastBreakAt = nil
    Blocks.Mining.lastPlaceItem = nil
    Blocks.Mining.blockedPlace = 0
    Blocks.Mining.blockedSapling = 0
    Blocks.Mining.blockedSupport = 0
    Blocks.Mining.blockedNoItem = 0
-- 破坏 / 放置检查的状态
    Blocks.Mining.blockedPath = 0
    Blocks.Mining.blockedOccupied = 0
    Blocks.Mining.blockedPathCol = nil
    Blocks.Mining.blockedPathRow = nil
    Blocks.Mining.lastBreakReason = nil
    Blocks.Mining.lastPlaceReason = nil
    Blocks.Mining.lastBlockLogAt = nil
    Blocks.Mining.mineType = nil
-- 手持签名：换局后第一帧重新建立，不把上一局的值带进来
    Blocks.Mining.toolSig = nil
    Blocks.Mining.heldEnch = nil
    DeleteOverlay()
-- 换局时把别人留下的裂纹也清干净（控件不跨局残留）
    ClearRemoteOverlays()
    Blocks.Mining.overlayCol = nil
    Blocks.Mining.overlayRow = nil
end
