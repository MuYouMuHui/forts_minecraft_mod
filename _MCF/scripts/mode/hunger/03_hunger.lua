local __MCF_SCOPE = MCFModules.mode_hunger -- 本机模块上下文
-- 前置分片声明的共用依赖
local H = __MCF_SCOPE.H
local FPS = __MCF_SCOPE.FPS
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local CanReplaceWithChest = __MCF_SCOPE.CanReplaceWithChest
local RollOneChest = __MCF_SCOPE.RollOneChest
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
-- 第 index 个箱子该装什么。
-- 每次生成都新建槽位表和本箱去重表，不与其它箱子共享可变状态。
-- 只按坐标缓存已生成结果，保证同一箱重复查询时内容稳定，不会重复消耗随机流。
function H.LootFor(index, col, row)
    local pool = H.LootPool()
    if #pool == 0 then return {} end
    -- 缓存键：优先坐标（同一格稳定）；没有坐标时退回 index
    local cacheKey = nil
    if col ~= nil and row ~= nil then
        cacheKey = "c:" .. tostring(math.floor(tonumber(col) or 0))
            .. ":" .. tostring(math.floor(tonumber(row) or 0))
    elseif index ~= nil then
        cacheKey = "i:" .. tostring(math.floor(tonumber(index) or 0))
    end
    H.lootCache = H.lootCache or {}
    if cacheKey ~= nil and H.lootCache[cacheKey] ~= nil then
        return H.lootCache[cacheKey]
    end
    local cfg = Cfg()
    local capacity = math.floor(tonumber(cfg.ChestSlots) or 27)
    if capacity > 27 then capacity = 27 end
    if capacity < 1 then capacity = 1 end
    -- 物品数量档位（详情投票 chestitemcount）：覆盖每箱物品数与堆叠区间。
    -- tier 是 Prepare 写进共同 data 的键；取不到就用全局默认值。
    local tierKey = type(data) == "table" and data.mcfChestItemTier or nil
    local tiers = type(cfg.ChestItemTier) == "table" and cfg.ChestItemTier or nil
    local tier = (tiers ~= nil and tierKey ~= nil) and tiers[tierKey] or nil
    if type(tier) ~= "table" then tier = {} end
    local function TierNum(key, fallback)
        local v = tonumber(tier[key])
        if v == nil then v = tonumber(fallback) end
        return v
    end
    local loCount = math.max(1, math.floor(TierNum("ChestItemCountMin",
        tonumber(cfg.ChestItemCountMin) or 3)))
    local hiCount = math.max(loCount, math.floor(TierNum("ChestItemCountMax",
        tonumber(cfg.ChestItemCountMax) or 8)))
    if hiCount > capacity then hiCount = capacity end
    if loCount > hiCount then loCount = hiCount end
    -- 堆叠区间：档位越高单格堆得越满
    local loStack = math.max(1, math.floor(TierNum("ChestStackMin",
        tonumber(cfg.ChestStackMin) or 1)))
    local hiStack = math.max(loStack, math.floor(TierNum("ChestStackMax",
        tonumber(cfg.ChestStackMax) or 4)))
    -- 每次生成新箱子都直接展开一整轮 API 随机调用。
    -- 不再先抽一个种子交给本地 LCG：那种写法在 LuaPlus 数值精度下会让
    -- 低位退化，所有箱子得到相同的物品序列（只长度不同）。
    local out = RollOneChest(pool, loCount, hiCount, loStack, hiStack)
    if cacheKey ~= nil then H.lootCache[cacheKey] = out end
    return out
end
-- 把槽位表压成字符串：slot|item|count;...
-- 跨模组 CallScript 要穿过引擎通道，嵌套表在部分版本上会丢掉；
-- 纯字符串最稳，世界侧再拆回槽位表。
local function EncodeSlots(slots)
    local lines = {}
    if type(slots) ~= "table" then return "" end
    for i = 1, #slots do
        local s = slots[i]
        if type(s) == "table" then
            lines[#lines + 1] = tostring(math.floor(tonumber(s.slot) or 0))
                .. "|" .. tostring(s.item or "")
                .. "|" .. tostring(math.floor(tonumber(s.count) or 0))
        end
    end
    return table.concat(lines, ";")
end
-- 战利品索引：由箱子坐标派生。
-- 现在内容随机走引擎 API（GetRandomInteger），索引只作为日志标识与
-- 缓存未命中时的兜底键，不再决定内容。保留坐标派生是为了同一格在
-- 没有坐标上下文时也能得到稳定值。
local function LootIndexFor(col, row)
    return (math.floor(tonumber(col) or 0) * 73856093
        + math.floor(tonumber(row) or 0) * 19349663) % 1000003
end
H.LootIndexFor = LootIndexFor
-- 分帧布点：每帧最多放几个箱子（返回 true = 全部完成）
H.PER_FRAME = 4
function H.PostGenerate()
    if data == nil then return true end
    local cfg = Cfg()
    if cfg.ChestEnabled == false then return true end
    if type(data.mcfSeed) ~= "number" then
        -- 种子：优先用投票结算出来的地形种子，保证各端同一批箱子
        local seed = 0
        if type(Vote) == "table" and type(Vote.SeedInfo) == "function" then
            local info = Vote.SeedInfo()
            if type(info) == "table" then seed = tonumber(info.global) or 0 end
        end
        if seed == 0 and type(data.mcfWorld) == "table" then
            seed = tonumber(data.mcfWorld.biomeSeed) or 0
        end
        data.mcfSeed = seed
    end
    if H.spots == nil then
        -- 新一局：先丢掉上一局残留的箱子数据和种子备份。
        -- 即使世界侧以后调整了灌箱实现，这里也保证不同局之间不会串内容。
        -- 只在建点阶段清一次，避免每帧重算。
        if type(data.mcfChests) == "table" then
            data.mcfChests = nil
        end
        if type(data.mcfChestSeeds) == "table" then
            data.mcfChestSeeds = nil
        end
        H.lootCache = nil  -- 新一局不复用上一局任何箱子的随机结果
        H.BuildSpots()
        H.seeded = false
        data.mcfHungerChests = 0
        if #H.spots == 0 then
            LogBoth("hunger: no chest spot found", L"[MCF] 饥饿游戏: 没找到可以放箱子的位置")
            return true
        end
    end
    local chestId = Blocks.IdOf("chest")
    if chestId == 0 then
        LogBoth("hunger: chest block not registered", L"[MCF] 饥饿游戏: 箱子方块未注册")
        return true
    end
    local made = 0
    local list = {}
    local placedSurface, placedUnderground = 0, 0
-- 箱子是“替换已有方块”，必须进放置日志，_MCF_world 的渲染模块才会增量补画。
-- 地形 + 矿都已完成（StepModePost 的前置条件），这时打开日志是安全的。
    if Blocks.logPlacements ~= true then Blocks.logPlacements = true end
    while H.spotIndex < #H.spots and made < H.PER_FRAME do
        H.spotIndex = H.spotIndex + 1
        local spot = H.spots[H.spotIndex]
        -- 目标格必须本来就有方块、且不是基岩：直接替换该方块
        if CanReplaceWithChest(spot.col, spot.row) then
            if Blocks.Place(spot.col, spot.row, chestId) then
                list[#list + 1] = {
                    col = spot.col, row = spot.row,
                    -- 用坐标派生的索引，不用顺序游标（见 LootIndexFor 注释）
                    index = LootIndexFor(spot.col, spot.row), kind = spot.kind,
                }
                if spot.kind == "surface" then
                    placedSurface = placedSurface + 1
                else
                    placedUnderground = placedUnderground + 1
                end
                made = made + 1
            end
        end
    end
    -- 内容：走 _mcf_functions 的共同容器入口（那边负责 data.mcfChests + 广播）
    local firstSlots = nil
    if #list > 0 and type(MCF_CallScript) == "function" then
        for i = 1, #list do
            local item = list[i]
            -- 传坐标：同一格永远拿到同一批物品（按坐标缓存，不再消耗随机流）
            local slots = H.LootFor(item.index, item.col, item.row)
            if firstSlots == nil then firstSlots = slots end
            -- MCF_CallScript 会把外层数组 unpack 成位置参数：目标函数按
            -- (col, row, slots) 收。slots 用字符串传：引擎通道对嵌套表支持
            local payload = EncodeSlots(slots)
            -- 诊断：这一箱到底生成了哪些物品（排查“开出来都一样”时看这一行）
            H.lastPayload = payload
            -- 每箱一行：坐标 + 派生索引 + 实际内容。下次再遇到“所有箱子一样”，
            -- 直接看 idx 是否重复、内容是否相同即可定位。
            local shown = {}
            for s = 1, math.min(#slots, 6) do
                shown[#shown + 1] = slots[s].item .. "x" .. tostring(slots[s].count)
            end
            LogBoth("hunger: chest col=" .. tostring(item.col)
                .. " row=" .. tostring(item.row)
                .. " idx=" .. tostring(item.index)
                .. " n=" .. tostring(#slots)
                .. " [" .. table.concat(shown, ",") .. "]",
                L"[MCF] 饥饿游戏: 箱子 ", tostring(item.col), L",", tostring(item.row),
                L" 内容 ", tostring(#slots), L" 格: ", table.concat(shown, ","))
            local okSeed, filled = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
                "mcf_functions_seed_chest", { item.col, item.row, payload }, nil)
            if okSeed then
                H.seedCalls = (H.seedCalls or 0) + 1
                local n = tonumber(filled)
                if n ~= nil then H.seedFilled = (H.seedFilled or 0) + n end
            end
        end
        -- 一行汇总：池子大小 + 第一箱的实际内容，下次排查不用再翻代码
        -- （直接用上面已生成的那一箱，绝对不能再调一次 LootFor —— 那会
        -- 重新走一遍随机流，日志里的内容和真正灌进去的就对不上了）
        local sample = {}
        local shownSlots = firstSlots or {}
        for i = 1, math.min(#shownSlots, 6) do
            sample[#sample + 1] = shownSlots[i].item .. "x" .. tostring(shownSlots[i].count)
        end
        LogBoth("hunger: loot pool=" .. tostring(#H.LootPool())
            .. " seed=" .. tostring(type(data) == "table" and data.mcfSeed or "?")
            .. " first chest=[" .. table.concat(sample, ",") .. "]",
            L"[MCF] 饥饿游戏: 战利品池 ", tostring(#H.LootPool()),
            L" 个物品，种子 ", tostring(type(data) == "table" and data.mcfSeed or "?"),
            L"，首箱内容 ", table.concat(sample, ","))
    end
    data.mcfHungerChests = (tonumber(data.mcfHungerChests) or 0) + #list
    H.placedSurface = (H.placedSurface or 0) + placedSurface
    H.placedUnderground = (H.placedUnderground or 0) + placedUnderground
    if H.spotIndex >= #H.spots then
        LogBoth("hunger: chests seeded " .. tostring(data.mcfHungerChests)
            .. " (surface=" .. tostring(H.placedSurface or 0)
            .. " underground=" .. tostring(H.placedUnderground or 0)
            .. " calls=" .. tostring(H.seedCalls or 0)
            .. " filled=" .. tostring(H.seedFilled or 0) .. ")",
            L"[MCF] 饥饿游戏: 箱子已布置 ", tostring(data.mcfHungerChests), L" 个（地表 ",
            tostring(H.placedSurface or 0), L" / 地下 ", tostring(H.placedUnderground or 0), L"）")
        return true
    end
    return false
end
-- 毒圈条纹墙
-- 左右两墙从地图边缘向中心夹：每条纹理占 1 格，沿地图全高铺满；
-- 边界移动时用 SetEffectPosition 把纹理挪到新的 X。
-- 分帧生成（一帧最多 ZONE_FX_PER_FRAME 条），避免开局一帧建几百个特效。
H.zoneFx = nil
local ZONE_FX_PATH = nil
local ZONE_FX_PER_FRAME = 8
local function ZoneFxFile()
    if ZONE_FX_PATH ~= nil then return ZONE_FX_PATH end
    if type(SID) == "table" and type(SID.Join) == "function" then
        ZONE_FX_PATH = SID.Join("effects/mcf_zone_stripes.lua")
    end
    return ZONE_FX_PATH
end
local function ZoneFxCancel(fx)
    if type(fx) ~= "table" or type(fx.ids) ~= "table" then return end
    if type(CancelEffect) == "function" then
        for i = 1, #fx.ids do
            MCF_Invoke(CancelEffect, fx.ids[i].id)
        end
    end
    fx.ids = {}
end
function H.ClearZoneFx()
    if H.zoneFx ~= nil then ZoneFxCancel(H.zoneFx) end
    H.zoneFx = nil
end
local function ZoneFxBuild(zone)
    local fx = { ids = {}, pending = {}, tick = 0 }
    local cell = tonumber(zone.cell) or 128
    local step = math.max(1, tonumber(zone.stripeRows) or 1) * cell
    local top = tonumber(zone.top) or 0
    local bottom = tonumber(zone.bottom) or top
    local y = top + cell * 0.5
    while y <= bottom do
-- 左右各一条，同一行一起生成，墙看起来是同步长出来的
        fx.pending[#fx.pending + 1] = { side = 1, y = y }
        fx.pending[#fx.pending + 1] = { side = 2, y = y }
        y = y + step
    end
    return fx
end
function H.UpdateZoneFx(frame)
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" or zone.style ~= "stripes" then return end
    if type(SpawnEffect) ~= "function" then return end
    local left, right = H.WallsAt(frame)
    if left == nil then return end
    local fx = H.zoneFx
    if fx == nil then
        fx = ZoneFxBuild(zone)
        H.zoneFx = fx
    end
-- 补齐还没生成的条纹
    local made = 0
    while #fx.pending > 0 and made < ZONE_FX_PER_FRAME do
        local item = table.remove(fx.pending)
        local x = (item.side == 1) and left or right
        local ok, id = MCF_Invoke(SpawnEffect, ZoneFxFile(), { x = x, y = item.y, z = 0 })
        if ok and tonumber(id) ~= nil and tonumber(id) ~= 0 then
            fx.ids[#fx.ids + 1] = { id = tonumber(id), side = item.side, y = item.y }
        else
-- 失败把这条放回队尾，下一帧再试；只报一次日志
            fx.pending[#fx.pending + 1] = item
            if fx.warned ~= true then
                fx.warned = true
                LogBoth("hunger: stripe effect spawn failed: " .. tostring(id),
                    L"[MCF] 饥饿游戏: 毒圈条纹生成失败: ", tostring(id))
            end
        end
        made = made + 1
    end
-- 边界移动了才挪纹理（没移就每 10 帧对一次位置，防回放/重连偏差）
    fx.tick = (fx.tick or 0) + 1
    local cell = tonumber(zone.cell) or 128
    local moved = math.abs((fx.lastLeft or -1e9) - left)
        + math.abs((fx.lastRight or -1e9) - right)
    if #fx.pending == 0 and (moved >= cell * 0.25 or fx.tick % 10 == 0) then
        fx.lastLeft, fx.lastRight = left, right
        if type(SetEffectPosition) == "function" then
            local alive = {}
            for i = 1, #fx.ids do
                local rec = fx.ids[i]
                local x = (rec.side == 1) and left or right
                local okMove, found = MCF_Invoke(SetEffectPosition, rec.id, { x = x, y = rec.y, z = 0 })
                if okMove and found == false then
-- 特效到期了（引擎自己回收）：重新排回生成队列，下一帧补一条
                    fx.pending[#fx.pending + 1] = { side = rec.side, y = rec.y }
                else
                    alive[#alive + 1] = rec
                end
            end
            fx.ids = alive
        end
    end
end
-- 收缩区自愈：详情投票链路没结算时的兜底建区。
-- 正常链路是 详情投票结算 -> DV.ApplyAll -> Grid.Mode.PrepareMode -> H.Prepare。
-- 但投票需要房主开票 + 事件通道，单机 / 非房主 / 通道异常时永远不结算，
-- data.mcfZone 就一直是 nil，玩家看到的是"圈不缩、也不掉血"。
-- 这里在开局 AutoPrepareSeconds 秒后仍未建区时，直接用默认参数建一次。
-- 纯确定性（只依赖 data.mcfSeed），各端算出的收缩区完全一致。
function H.TryAutoPrepare(frame)
    local cfg = Cfg()
    if cfg.ChestEnabled == nil and next(cfg) == nil then return false end
    if H.autoPrepared == true then return false end
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 then return false end
    local seconds = tonumber(cfg.AutoPrepareSeconds) or 30
    if seconds < 0 then seconds = 0 end
    if f < math.floor(seconds * FPS) then return false end
    H.autoPrepared = true
    local minutes = tonumber(cfg.DefaultZoneMinutes) or 10
    LogBoth("hunger: detail vote never settled, auto-preparing zone ("
        .. tostring(minutes) .. " min fallback) frame=" .. tostring(f),
        L"[MCF] 饥饿游戏: 详情投票未结算，按默认 ", tostring(minutes),
        L" 分钟自动建立收缩区（第 ", tostring(f), L" 帧）")
    local ok, err = MCF_Invoke(H.Prepare, { zone = minutes })
    if not ok then
        LogBoth("hunger: auto-prepare failed: " .. tostring(err),
            L"[MCF] 饥饿游戏: 自动建立收缩区失败: ", tostring(err))
        return false
    end
    return true
end
-- 阶段提示：每个阶段的静止窗口开始时向所有玩家广播一次。
-- 中文走 MCF_DuiToast 的宽字符词条（lang/dui.lua 的 mcf_hunger_zone_phase_N，
-- 窄接口会把中文变成 '?'），英文 / 俄文走语言表的格式化词条。
local PHASE_TOAST_ID = "MCF_HUNGER_ZONE_PHASE"
local function PhaseText(zone, index)
    local phases = math.max(1, math.floor(tonumber(zone and zone.phases) or 1))
    local zh = string.format("毒圈收缩 第 %d/%d 阶段", index, phases)
    local en = string.format("Zone shrinking: phase %d/%d", index, phases)
    if type(MCF_Lang) == "function" then
        local ok, pattern = MCF_Invoke(MCF_Lang, "mcf_hunger_zone_phase", zh, en)
        if ok and type(pattern) == "string" and pattern ~= "" then
            local okFmt, text = MCF_Invoke(string.format, pattern, index, phases)
            if okFmt and type(text) == "string" and text ~= "" then return text end
        end
    end
    return zh
end
-- 屏幕居中字幕：每个客户端各弹一条本机提示，不写共同状态
function H.AnnouncePhase(index)
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" then return false end
    H.phaseAnnounced = index
    LogBoth("hunger zone phase " .. tostring(index) .. "/" .. tostring(zone.phases),
        L"[MCF] 饥饿游戏: 毒圈阶段 ", tostring(index), L"/", tostring(zone.phases))
    local seconds = math.max(2, math.floor((tonumber(zone.phasePauseFrames) or 0) / FPS))
    if seconds > 8 then seconds = 8 end
-- 中文：取宽字符词条（每个阶段一条静态词条，%d 在宽接口里无法格式化）
    if type(MCF_Language) == "table" and MCF_Language.current == "Chinese"
        and type(MCF_DuiToast) == "function" then
        local key = "mcf_hunger_zone_phase_" .. tostring(index)
        local okToast = MCF_DuiToast(key, PHASE_TOAST_ID, PhaseText(zone, index), seconds, nil)
        if okToast then return true end
    end
    local text = PhaseText(zone, index)
    if type(MCF_DuiToast) == "function" then
        return MCF_DuiToast("mcf_hunger_zone_phase", PHASE_TOAST_ID, text, seconds, nil) == true
    end
    if type(MCF_DynamicUI_Show) == "function" then
        local okShow = MCF_Invoke(MCF_DynamicUI_Show, "HUD", PHASE_TOAST_ID, text, seconds, nil)
        return okShow == true
    end
    return false
end
-- 阶段提示的收尾：重开一局时把上一条弹条撤掉
function H.ClearPhaseAnnounce()
    H.phaseAnnounced = nil
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, PHASE_TOAST_ID)
    end
end
-- 物理帧：收缩区掉血 + 边界表现
function H.Update(frame)
-- 禁复活自愈：不等投票结算，开局起每帧尝试一次直到推成功。
-- 放在最前面：收缩区还没建时 H.Update 会 early return，
-- 但"死亡不可复活"这条规则必须从第一帧就成立。
    H.SyncNoRespawn()
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" then
        -- 没建区：先尝试自愈（投票链路失效时的兜底），建好就本帧继续往下跑。
        if H.TryAutoPrepare(frame) then
            zone = type(data) == "table" and data.mcfZone or nil
        end
        if type(zone) ~= "table" then
            -- 仍未建区：每秒一行诊断，方便看出是"没结算"而不是"伤害逻辑坏了"。
            local f = math.floor(tonumber(frame) or 0)
            if f > 0 and f % FPS == 0 and H.noZoneLogged ~= true then
                H.noZoneLogged = true
                LogBoth("hunger: zone not prepared yet (detail vote pending?)",
                    L"[MCF] 饥饿游戏: 收缩区尚未建立（详情投票可能还没结算）")
            end
            return
        end
    end
    H.noZoneLogged = nil
    frame = math.floor(tonumber(frame) or 0)
    if frame <= 0 then return end
    -- 阶段提示：每个阶段的静止窗口第一帧广播一次（圈还没动之前先告诉玩家）
    local phase = H.PhaseIndex(zone, frame)
    if phase >= 1 and phase <= (tonumber(zone.phases) or 1) and H.phaseAnnounced ~= phase then
        H.AnnouncePhase(phase)
    end
    local every = math.max(1, math.floor(tonumber(zone.damageFrames) or (FPS * 2)))
    local damage = math.max(0, math.floor(tonumber(zone.damage) or 1))
    -- 掉血：只对本机被操控人物算（HurtLocal 走共同命中通道，各端结果一致）
    if damage > 0 and frame % every == 0 and H.lastDamageFrame ~= frame then
        H.lastDamageFrame = frame
        local actor = nil
        if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
            local ok, got = MCF_Invoke(MCFActors.GetControlled)
            if ok then actor = got end
        end
        if type(actor) == "table" then
            local x, y = tonumber(actor.x), tonumber(actor.y)
            if x ~= nil and y ~= nil and not H.InsideZone(x, y, frame) then
                local vitals = (type(MCFPlayers) == "table") and MCFPlayers.Vitals or nil
                if type(vitals) == "table" and type(vitals.HurtLocal) == "function" then
                    MCF_Invoke(vitals.HurtLocal, actor, damage, "zone", frame)
                end
            end
        end
    end
    -- 条纹墙模式：用贴图墙代替旧的红色圆圈
    if zone.style == "stripes" then
        H.UpdateZoneFx(frame)
        return
    end
    -- 旧圆圈：每 5 格一段虚线，每 10 帧重画一次（半径变化才重画）
    if type(SpawnLine) ~= "function" then return end
    local r = H.RadiusAt(frame)
    if r == nil then return end
    if math.abs(r - (H.zoneDrawn or 0)) < 2 and frame % 10 ~= 0 then return end
    H.zoneDrawn = r
    local zoneCx, zoneCy = tonumber(zone.cx) or 0, tonumber(zone.cy) or 0
    local segments = 48
    local step = math.pi * 2 / segments
    local lastX, lastY = nil, nil
    local colour = nil
    if type(Colour) == "function" then
        local okC, c = pcall(Colour, 255, 90, 90, 220)
        if okC then colour = c end
    end
    for i = 0, segments do
        local angle = i * step
        local x = zoneCx + math.cos(angle) * r
        local y = zoneCy + math.sin(angle) * r
        if lastX ~= nil then
            local args = { lastX, lastY, 0, x, y, 0 }
            if colour ~= nil then
                pcall(SpawnLine, lastX, lastY, 0, x, y, 0, colour)
            else
                pcall(SpawnLine, lastX, lastY, 0, x, y, 0)
            end
        end
        lastX, lastY = x, y
    end
end
-- 胜利判定：最后一个存活玩家所属阵营
function H.Evaluate(roster)  -- 返回胜方 teamId（0 = 不判定）
    if type(roster) ~= "table" then return 0 end
    local aliveFaction, aliveTeam, aliveCount, total = {}, nil, 0, 0
    for i = 1, #roster do
        local p = roster[i]
        if type(p) == "table" and p.isTestDummy ~= true and p.retired ~= true then
            total = total + 1
            local alive = (p.alive == 1 or p.alive == true)
            local online = not (p.online == 0 or p.online == false)
            if alive and online then
                local pid = tonumber(p.playerId) or 0
                local faction = Grid.Mode.FactionOf(pid)
                if aliveFaction[faction] == nil then
                    aliveFaction[faction] = true
                    aliveCount = aliveCount + 1
                    aliveTeam = tonumber(p.teamId) or 0
                end
            end
        end
    end
    -- 至少要有两名参战者才谈得上"最后存活"
    if total < 2 then return 0 end
    if aliveCount == 1 and aliveTeam ~= nil and aliveTeam > 0 then
        return aliveTeam
    end
    return 0
end
function H.Reset()  -- 新一局：清空
    H.ClearZoneFx()
    -- 出生分区表属于上一局：清掉后 SpawnPointFor 会走纯几何兜底，
    -- 等下一次 H.Prepare 重新用引擎随机生成
    if type(data) == "table" then data.mcfHungerSpawn = nil end
    -- 禁复活推送标记复位：新一局要重新推一次（下一局可能不再是饥饿模式）
    H.noRespawnPushed = nil
    H.spots = nil
    H.spotIndex = 0
    H.seeded = false
    H.zoneDrawn = 0
    H.lastDamageFrame = nil
-- 阶段提示：控件与已播标记一起复位，下一局从第 1 阶段重新开始
    H.ClearPhaseAnnounce()
-- 自愈标记也要复位：下一局若投票仍未结算，还要能再自动建区
    H.autoPrepared = nil
    H.noZoneLogged = nil
    -- 战利品缓存必须清：新一局的箱子内容要重新独立随机
    H.lootCache = nil
-- 战利品池缓存 / 密度统计 / 落点统计也跟着新一局归零
    H.poolCache = nil
    H.surfaceSpots = 0
    H.undergroundSpots = 0
    H.mapCells = nil
    H.mapBlocks = nil
    H.mapBlockDensity = nil
    H.chestTarget = nil
    H.placedSurface = 0
    H.placedUnderground = 0
    H.seedCalls = 0
    H.seedFilled = 0
end
