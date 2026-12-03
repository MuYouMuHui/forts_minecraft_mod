local __MCF_SCOPE = MCFModules.mode_hunger -- 本机模块上下文
-- 前置分片声明的共用依赖
local H = __MCF_SCOPE.H
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local GridGrid = __MCF_SCOPE.GridGrid
local RandomInt = __MCF_SCOPE.RandomInt
-- 阶段性缩圈：整段收缩均分成 phases 段，每段「先静止 → 再线性收缩」。
-- 静止段就是"发完提示、圈还没动"的窗口。
-- 返回本局收缩总进度 0..1（0 = 尚未开始，1 = 已收到最终边界），
-- 纯函数：同一帧在任何端都得到同一个值。
function H.ShrinkProgress(zone, frame)
    if type(zone) ~= "table" then return 0 end
    local startFrame = tonumber(zone.startFrame) or 0
    local endFrame = tonumber(zone.endFrame) or 0
    local now = tonumber(frame) or 0
    if now <= startFrame then return 0 end
    if endFrame <= startFrame then return 1 end
    if now >= endFrame then return 1 end
    local phases = math.max(1, math.floor(tonumber(zone.phases) or 1))
    local segFrames = (endFrame - startFrame) / phases
    if segFrames <= 0 then return 1 end
    local pauseFrames = math.max(0, tonumber(zone.phasePauseFrames) or 0)
    if pauseFrames > segFrames then pauseFrames = segFrames end
    local moveFrames = segFrames - pauseFrames
    local elapsed = now - startFrame
    local index = math.floor(elapsed / segFrames)
    if index >= phases then return 1 end
    local within = elapsed - index * segFrames
    local t = 0
    if moveFrames > 0 and within > pauseFrames then
        t = (within - pauseFrames) / moveFrames
        if t > 1 then t = 1 end
    end
    return (index + t) / phases
end
-- 当前处在第几阶段（1 起）；还没开始返回 0，已结束返回 phases + 1
function H.PhaseIndex(zone, frame)
    if type(zone) ~= "table" then return 0 end
    local startFrame = tonumber(zone.startFrame) or 0
    local endFrame = tonumber(zone.endFrame) or 0
    local now = tonumber(frame) or 0
    local phases = math.max(1, math.floor(tonumber(zone.phases) or 1))
    if now < startFrame then return 0 end
    if now >= endFrame then return phases + 1 end
    local segFrames = (endFrame - startFrame) / phases
    if segFrames <= 0 then return phases + 1 end
    return math.floor((now - startFrame) / segFrames) + 1
end
-- 收缩区半径（世界单位）：收缩开始前恒为 r0，之后按阶段收到 r1
function H.RadiusAt(frame)  -- 纯函数，全端同帧同值
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" then return nil end
    local r0 = tonumber(zone.r0) or 0
    local r1 = tonumber(zone.r1) or 0
    return r0 + (r1 - r0) * H.ShrinkProgress(zone, frame)
end
-- 条纹墙模式下左右墙的世界 X（全端同帧同值）。
-- 返回 left, right；非条纹模式返回 nil。
function H.WallsAt(frame)
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" or zone.style ~= "stripes" then return nil end
    local l0 = tonumber(zone.left0)
    local r0 = tonumber(zone.right0)
    local l1 = tonumber(zone.left1)
    local r1 = tonumber(zone.right1)
    if l0 == nil or r0 == nil or l1 == nil or r1 == nil then return nil end
    local t = H.ShrinkProgress(zone, frame)
    return l0 + (l1 - l0) * t, r0 + (r1 - r0) * t
end
function H.InsideZone(x, y, frame)  -- 某个世界坐标是否还在圈内
    local zone = type(data) == "table" and data.mcfZone or nil
    if type(zone) ~= "table" then return true end
-- 条纹墙模式：只看左右边界，上下不限（墙从地图两侧往中间夹）
    if zone.style == "stripes" then
        local left, right = H.WallsAt(frame)
        if left == nil then return true end
        local px = tonumber(x) or 0
        return px >= left and px <= right
    end
    local r = H.RadiusAt(frame)
    if r == nil then return true end
    local dx = (tonumber(x) or 0) - (tonumber(zone.cx) or 0)
    local dy = (tonumber(y) or 0) - (tonumber(zone.cy) or 0)
    return (dx * dx + dy * dy) <= (r * r)
end
-- 出生点：地图 X 轴 8 分区，每名参战者落在自己那一区（需求核心）
-- 1) 优先读共同 data.mcfHungerSpawn（H.Prepare 写入，含分区号与区内偏移比例）；
-- 2) 表缺失时（旧存档 / 重进 / 投票链路未结算）用 H.ParticipantSlot 现场推导
-- 分区号，偏移比例取 0.5（区内中心）—— 纯几何，各端必然一致；
-- 3) y 从地图顶端往下吸附真实地表（跳过浮空平台 / 树冠）。
-- 没有任何随机与哈希：同一个 clientIndex 在任何端、任何帧都算出同一个 X。
function H.SpawnPointFor(clientIndex, teamId, lane, lanes)
    local gg = GridGrid()
    if gg == nil then return nil end
    local cfg = Cfg()
    local unit = tonumber(gg.cellSize) or 128
    local columns = tonumber(gg.columns) or 0
    local rows = tonumber(gg.rows) or 0
    local originX = tonumber(gg.originX) or 0
    local originY = tonumber(gg.originY) or 0
    local width = columns * unit
    if width <= 0 or rows <= 0 then return nil end
    -- 1) 查共同出生表；顺带取出分区总数与内缩比例
    local spawnTable = type(data) == "table" and data.mcfHungerSpawn or nil
    local zones = H.ZoneCount()
    local insetRatio = tonumber(cfg.SpawnZoneInsetRatio) or 0.12
    local slot = nil
    if type(spawnTable) == "table" then
        zones = math.floor(tonumber(spawnTable.zones) or zones)
        if zones < 1 then zones = H.ZoneCount() end
        insetRatio = tonumber(spawnTable.insetRatio) or insetRatio
        if type(spawnTable.slots) == "table" then
            slot = spawnTable.slots[tostring(math.floor(tonumber(clientIndex) or 0))]
        end
    end
    -- 2) 兜底：按参战排名现场推导分区号（与 data.mcfFactions 同一套规则）
    local zoneIndex = nil
    local roll = 0.5
    if type(slot) == "table" then
        zoneIndex = tonumber(slot.zone)
        roll = tonumber(slot.roll) or 0.5
    else
        zoneIndex = H.ParticipantSlot(clientIndex, zones)
    end
    if zoneIndex == nil then
        -- 该客户端不参战（观战 / 队号还没同步）：不做分区，交给上层继续等
        return nil
    end
    if roll < 0 then roll = 0 end
    if roll > 1 then roll = 1 end
    -- 3) 区内线性插值得到 X
    local left, right = H.ZoneInnerBounds(zoneIndex, zones, originX, width, insetRatio, unit)
    if left == nil then return nil end
    -- 同一分区里挤了多人（人数 > 分区数，或阵营号取模撞车）时，
    -- 按"参战客户端升序"的序位把区内再等分，避免完全重叠在同一个像素。
    -- 序位来自共同 data.mcfFactions，全端一致；单人独占一区时 subCount = 1、
    -- subIndex = 0，下面这段等于没做，仍按 roll 在整段内插值。
    local subIndex, subCount = H.ZoneSubIndex(zoneIndex, clientIndex, zones)
    local x
    if subCount > 1 then
        local segW = (right - left) / subCount
        local segLo = left + segW * subIndex
        -- 细分后仍保留 roll 在段内的小幅波动，但幅度压到段宽的 40%
        x = segLo + segW * (0.5 + (roll - 0.5) * 0.4)
    else
        x = left + (right - left) * roll
    end
    -- 夹回地图内一格，避免贴边出生掉出地图
    if x < originX + unit then x = originX + unit end
    if x > originX + width - unit then x = originX + width - unit end
    -- 吸附到真正的地表：从地图上方往下找连续 N 格实心的那一面
    local upSign = 1
    if type(mcf_api_GetUpSign) == "function" then
        local okSign, sign = MCF_Invoke(mcf_api_GetUpSign)
        if okSign and tonumber(sign) ~= nil then upSign = tonumber(sign) end
    end
    local mapTopY = originY + rows * unit
    if upSign < 0 then mapTopY = originY end
    local minDepth = math.max(1, math.floor(tonumber(cfg.SpawnGroundMinDepth) or 3))
    local y = originY + rows * 0.5 * unit  -- 兜底：整列全空气时退回地图中线
    local okGround, surface = MCF_Invoke(mcf_api_GroundSurfaceAtWorld, x, mapTopY, rows, minDepth)
    if okGround and type(surface) == "number" then
        y = surface
    else
        local okFlat, flat = MCF_Invoke(mcf_api_SurfaceAtWorld, x, mapTopY, rows)
        if okFlat and type(flat) == "number" then y = flat end
    end
    return x, y
end
-- 箱子布点：全图可替换方块候选池
-- 逐格检查主地形 / 地下矿层 / 洞穴壁，凡是能替换的格子都进入候选池；
-- 目标数量由地图尺寸和实际方块密度计算，再确定性洗牌抽样。
-- 地表 / 地下只作为统计标签，不再有人为配额。
local function SkyStep()
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return v end
    end
    return -1
end
-- 从天空指向地心的行号方向：天空在 row 0 时 down = +1
local function DownStep()
    return -SkyStep()
end
local function BlockDefAt(col, row)
    local t = Blocks.At(col, row)
    if t == 0 then return nil, 0 end
    return Blocks.byId[t], t
end
-- 这一格能不能被箱子替换：必须有方块、不是基岩、不是液体。
-- （液体换成箱子会变成“泡在水里的箱子”，直接跳过更稳。）
local function CanReplaceWithChest(col, row)
    local def = BlockDefAt(col, row)
    if def == nil then return false end
    if def.name == "bedrock" then return false end
    if def.liquid ~= nil then return false end
    return true
end
-- 这一格是不是“主地形”：排除树冠 / 原木 / 树苗 / 液体 / 基岩，
-- 这样地表扫描不会把箱子放进树冠里。
local function IsGroundType(def)
    if def == nil then return false end
    if def.liquid ~= nil then return false end
    local cat = def.category
    if cat == "leaves" or cat == "log" or cat == "sapling" then return false end
    if def.name == "bedrock" then return false end
    return def.solid ~= false
end
-- 找一列的主地形表面行：从天空一侧往下扫，要求表面块往下连续 3 格
-- 都是主地形（排除 1~3 格厚的浮空平台 / 树冠）。
local function FindSurfaceRow(col, rows, down)
    for i = 0, rows - 1 do
        local row
        if down > 0 then row = i else row = rows - 1 - i end
        local def = BlockDefAt(col, row)
        if IsGroundType(def) then
            local deep = true
            for d = 1, 3 do
                local below = BlockDefAt(col, row + down * d)
                if not IsGroundType(below) then deep = false; break end
            end
            if deep then return row end
        end
    end
    return nil
end
-- 纯数量计算：总格数 × 方块密度 × 配置比例 = 目标箱子数。
-- 返回值同时给出密度，供日志与测试核对；没有任何固定总数或投票档位。
function H.ChestCountForMap(totalCells, blockCount, ratio)
    totalCells = math.floor(tonumber(totalCells) or 0)
    blockCount = math.floor(tonumber(blockCount) or 0)
    ratio = tonumber(ratio) or 0.02
    if totalCells <= 0 or blockCount <= 0 or ratio <= 0 then return 0, 0 end
    if blockCount > totalCells then blockCount = totalCells end
    if ratio > 1 then ratio = 1 end
    local density = blockCount / totalCells
    local target = math.floor(totalCells * density * ratio + 0.5)
    if target < 1 then target = 1 end
    if target > blockCount then target = blockCount end
    return target, density
end
function H.BuildSpots()  -- 从全图实际方块中抽样（确定性，各端一致）
    local gg = GridGrid()
    if gg == nil then return {} end
    local columns = math.floor(tonumber(gg.columns) or 0)
    local rows = math.floor(tonumber(gg.rows) or 0)
    if columns < 6 or rows < 10 then return {} end
    local totalCells = columns * rows
    local down = DownStep()
    local candidates = {}
    -- 不再按固定列间隔、地表/地下配额或最终安全区筛选。
    -- 每个实心地块只进入候选池一次；树冠 / 原木 / 树苗 / 液体 / 基岩不参与，
    -- 避免箱子悬在树冠里。候选池保持列优先顺序，供后面的分层抽样使用。
    for col = 1, columns - 2 do
        local surfaceRow = FindSurfaceRow(col, rows, down)
        for row = 1, rows - 2 do
            local def = BlockDefAt(col, row)
            if IsGroundType(def) then
                candidates[#candidates + 1] = {
                    col = col, row = row,
                    kind = (row == surfaceRow) and "surface" or "underground",
                }
            end
        end
    end
    local ratio = tonumber(Cfg().ChestDensityRatio) or 0.02
    local target, density = H.ChestCountForMap(totalCells, #candidates, ratio)
    local spots = {}
    local surfaceMade, undergroundMade = 0, 0
    -- 分层抽样：把候选池按顺序切成 target 个互不重叠的连续区间，
    -- 每个区间用引擎 API 随机选一格。这样箱子必然铺满整张地图，
    -- 不会再因为哈希洗牌退化而全部挤在最左侧几列；每个区间仍由 API
    -- 随机决定具体格子，位置不是固定模板。
    if target > 0 then
        local count = #candidates
        for i = 1, target do
            local first = math.floor((i - 1) * count / target) + 1
            local last = math.floor(i * count / target)
            if last < first then last = first end
            local at = RandomInt(first, last, "MCF hunger chest spot")
            local spot = candidates[at]
            spots[i] = spot
            if spot.kind == "surface" then
                surfaceMade = surfaceMade + 1
            else
                undergroundMade = undergroundMade + 1
            end
        end
    end
    H.spots = spots
    H.spotIndex = 0
    H.surfaceSpots = surfaceMade
    H.undergroundSpots = undergroundMade
    H.mapCells = totalCells
    H.mapBlocks = #candidates
    H.mapBlockDensity = density
    H.chestTarget = target
    LogBoth("hunger chest density: cells=" .. tostring(totalCells)
        .. " blocks=" .. tostring(#candidates)
        .. " density=" .. string.format("%.4f", density)
        .. " ratio=" .. tostring(ratio)
        .. " target=" .. tostring(target)
        .. " surface=" .. tostring(surfaceMade)
        .. " underground=" .. tostring(undergroundMade),
        L"[MCF] 饥饿游戏箱子: 地图 ", tostring(totalCells), L" 格，可替换方块 ",
        tostring(#candidates), L" 个，密度 ", string.format("%.2f", density * 100),
        L"%，目标 ", tostring(target), L" 个（地表 ", tostring(surfaceMade),
        L" / 地下 ", tostring(undergroundMade), L"）")
    return spots
end
-- 内置兜底战利品池：物品注册表不可用时用它（仍然会过滤黑名单）
local FALLBACK_LOOT = {
    { "bread", 2, 5 }, { "apple", 1, 3 }, { "cooked_beef", 1, 3 },
    { "iron_ingot", 1, 4 }, { "gold_ingot", 1, 3 }, { "diamond", 1, 2 },
    { "coal", 2, 6 }, { "oak_planks", 4, 12 }, { "biomes_oak_log", 3, 8 },
    { "crafting_table", 1, 1 }, { "furnace", 1, 1 }, { "chest", 1, 1 },
    { "wooden_pickaxe", 1, 1 }, { "stone_sword", 1, 1 }, { "iron_sword", 1, 1 },
    { "iron_helmet", 1, 1 }, { "iron_chestplate", 1, 1 },
    { "iron_leggings", 1, 1 }, { "iron_boots", 1, 1 },
    { "chainmail_chestplate", 1, 1 }, { "chainmail_leggings", 1, 1 },
    { "bow", 1, 1 }, { "arrow", 4, 16 }, { "shield", 1, 1 },
    { "bucket", 1, 1 }, { "water_bucket", 1, 1 },
}
local function ItemConfig()
    if type(MCFItems) == "table" and type(MCFItems.Config) == "table"
        and type(MCFItems.Config.Items) == "table" then
        return MCFItems.Config.Items
    end
    return nil
end
-- 黑名单：同时支持 map（bedrock = true）和数组（{ "bedrock" }）两种写法
local function IsBlacklisted(name)
    local black = Cfg().ChestLootBlacklist
    if type(black) ~= "table" then return false end
    if black[name] == true then return true end
    for i = 1, #black do
        if black[i] == name then return true end
    end
    return false
end
local function AddPoolEntry(pool, seen, name, lo, hi)
    if type(name) ~= "string" or name == "" then return end
    if IsBlacklisted(name) then return end
    if seen[name] == true then return end
    seen[name] = true
    local cfg = Cfg()
    local loN = math.floor(tonumber(lo) or tonumber(cfg.ChestStackMin) or 1)
    local hiN = math.floor(tonumber(hi) or tonumber(cfg.ChestStackMax) or 4)
    if loN < 1 then loN = 1 end
    if hiN < loN then hiN = loN end
    pool[#pool + 1] = { name = name, min = loN, max = hiN }
end
-- 战利品池：ChestLoot 优先；留空时尝试物品注册表全部物品；再退回内置池。
-- 每一步都会过滤 ChestLootBlacklist（默认含基岩）。
function H.LootPool()
    if H.poolCache ~= nil then return H.poolCache end
    local cfg = Cfg()
    local pool, seen = {}, {}
    local list = cfg.ChestLoot
    if type(list) == "table" then
        for i = 1, #list do
            local entry = list[i]
            local name, lo, hi
            if type(entry) == "string" then
                name = entry
            elseif type(entry) == "table" then
                name = entry[1] or entry.item or entry.name
                lo = entry[2] or entry.min
                hi = entry[3] or entry.max
            end
            AddPoolEntry(pool, seen, name, lo, hi)
        end
    end
    local items = ItemConfig()
    if #pool == 0 and items ~= nil then
        local names = {}
        for name in pairs(items) do
            if type(name) == "string" and not IsBlacklisted(name) then
                names[#names + 1] = name
            end
        end
        table.sort(names)
        for i = 1, #names do
            AddPoolEntry(pool, seen, names[i], cfg.ChestStackMin, cfg.ChestStackMax)
        end
    end
    if #pool == 0 then
        for i = 1, #FALLBACK_LOOT do
            local e = FALLBACK_LOOT[i]
            AddPoolEntry(pool, seen, e[1], e[2], e[3])
        end
    end
    H.poolCache = pool
    return pool
end
-- 单个物品的最大堆叠数。
-- ★ 必须与容器事务校验用的是同一个来源（mcf_items_max_stack）：
--   配置表只写 maxStack，而权威函数还会把工具 / 护具强制压成 1。
--   两边口径不一致时，箱子里就会存下"数量超过上限"的格子，
--   玩家取物时整笔事务被拒，界面显示"本次操作已回滚"。
local function MaxStackOf(name)
    if type(name) ~= "string" or name == "" then return 1 end
    if type(mcf_items_max_stack) == "function" then
        local ok, value = MCF_Invoke(mcf_items_max_stack, name)
        if ok then
            local n = tonumber(value)
            if n ~= nil and n >= 1 then return math.floor(n) end
        end
    end
    local items = ItemConfig()
    local def = items ~= nil and items[name] or nil
    local n = def ~= nil and tonumber(def.maxStack) or 64
    n = math.floor(n)
    if n < 1 then n = 1 end
    return n
end
-- 摇一箱内容（不做缓存、不做跨箱共享状态）—— LootFor 的内部实现。
-- 每一次“种类数 / 物品种类 / 堆叠数量”都直接调用引擎 API
-- GetRandomInteger，不再用本地 LCG 或手写哈希展开。
-- 这样每开一个新箱子都会重新消耗随机流，不会所有箱子共享同一前缀。
-- 1) 先随机“这一箱有几种物品”（占用几个格子）；
-- 2) 按这个数量循环，每次随机挑一种物品；
-- 3) 对每个物品再随机生成数量（受该物品堆叠上限约束）。
local function RollOneChest(pool, loCount, hiCount, loStack, hiStack)
    -- 1) 先随机“物品种类数”
    local total = RandomInt(loCount, hiCount, "MCF hunger chest item count")
    if total > hiCount then total = hiCount end
    if total < 1 then total = 1 end
    local out = {}
-- 同一箱子里不重复物品种类：把池下标放进 available，每次用 API 随机抽一个位置，
-- 取走该项；池子小于目标格数时才重新灌满并允许重复。
    local available = {}
    for i = 1, #pool do available[i] = i end
    for slot = 1, total do
        -- 2) 每次重新调用 API 选择物品；同一箱内避免重复种类
        if #available == 0 then
            for i = 1, #pool do available[i] = i end
        end
        local at = RandomInt(1, #available, "MCF hunger chest item")
        local pi = table.remove(available, at)
        local entry = pool[pi]
        -- 3) 再给这个物品随机数量
        -- 档位区间是**上限**：低档要能压住原本 4~12 的木板/圆石，
        -- 所以取 min(物品自带上界, 档位上界)；下界也按档位收敛，
        -- 否则低档仍会出现一摞 14 个圆石。
        local itemLo = math.max(1, math.floor(tonumber(entry.min) or 1))
        local itemHi = math.max(itemLo, math.floor(tonumber(entry.max) or itemLo))
        local lo, hi = itemLo, itemHi
        if loStack ~= nil and hiStack ~= nil then
            -- 档位生效：下界不超过档位上界，上界不超过档位上界
            lo = math.min(itemLo, math.max(1, math.floor(loStack)))
            hi = math.min(itemHi, math.max(lo, math.floor(hiStack)))
            if hi < lo then hi = lo end
        end
        local maxStack = MaxStackOf(entry.name)
        if hi > maxStack then hi = maxStack end
        if lo > hi then lo = hi end
        local count = RandomInt(lo, hi, "MCF hunger chest stack")
        if count > hi then count = hi end
        if count < 1 then count = 1 end
        out[#out + 1] = { slot = slot, item = entry.name, count = count }
    end
    return out
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.CanReplaceWithChest = CanReplaceWithChest
__MCF_SCOPE.RollOneChest = RollOneChest
