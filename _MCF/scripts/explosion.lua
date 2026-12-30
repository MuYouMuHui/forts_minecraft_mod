-- 爆炸表现就地播放。所属端发送请求，共同事件按维度结算方块和箱子。
Grid = Grid or {}
Grid.Explosion = Grid.Explosion or {}
local E = Grid.Explosion
local GridGrid = Grid.Grid
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
-- 击退调试日志（MCF_KB_DEBUG 见 config/explosion.lua；落盘 users/<id>/log.txt）
local function KBLog(text)
    if MCF_KB_DEBUG ~= true then return end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF:KB] " .. tostring(text))
    elseif type(Log) == "function" then
        MCF_Invoke(Log, "[MCF:KB] " .. tostring(text))
    end
end
-- 配置读取（热改友好：每次现读 + 兜底钳制，照 config/vitals.lua 的消费模式）
local function Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
function E.Cfg()
    local c = (type(MCFExplosion) == "table" and type(MCFExplosion.config) == "table")
        and MCFExplosion.config or {}
    local cfg = {}
    cfg.Enabled = c.Enabled ~= false
    cfg.RadiusPerPower = Num(c.RadiusPerPower, 0.6, 0.2, 8)
    cfg.MaxRadiusCells = Num(c.MaxRadiusCells, 9, 1, 32)
    cfg.BreakThresholdPerPower = Num(c.BreakThresholdPerPower, 3.0, 0.1, 10000)
    cfg.BedwarsMaxDamage = Num(c.BedwarsMaxDamage, 12, 1, 1000)
    cfg.DropChance = Num(c.DropChance, 0.5, 0, 1)
    cfg.ChainFuseMin = Num(c.ChainFuseMin, 0.8, 0.05, 10)
    cfg.ChainFuseMax = Num(c.ChainFuseMax, 1.5, cfg.ChainFuseMin, 10)
    cfg.FireCharge = type(c.FireCharge) == "table" and c.FireCharge or {}
-- ★ 漏了这一段就整段失效：E.Explode 按 params = cfg.WindCharge 取值，
-- 取回 nil 就退回默认 len(params)==0，风弹按 dmgMax=4 / r=0.6 / kbScale=1.0 结算 ——
-- 表现就是"旋风弹伤害跟吃了力量 buff 一样"，而配置里的 1 / 2.4 / 2.0 全没生效。
    cfg.WindCharge = type(c.WindCharge) == "table" and c.WindCharge or {}
    cfg.TNT = type(c.TNT) == "table" and c.TNT or {}
    cfg.Pearl = type(c.Pearl) == "table" and c.Pearl or {}
    cfg.Ignite = type(c.Ignite) == "table" and c.Ignite or {}
    cfg.PlaceBlock = type(c.PlaceBlock) == "table" and c.PlaceBlock or {}
    cfg.ProjectileImpulse = type(c.ProjectileImpulse) == "table" and c.ProjectileImpulse or {}
    --  苦力怕自爆的参数（幂 2.6 / 半径 2.6）：漏了这一段 E.Explode 就取不到
    --  params，会退回默认的小爆炸口径（伤害只有个位数、还不破方块）
    cfg.Creeper = type(c.Creeper) == "table" and c.Creeper or {}
    cfg.BMTNT = type(c.BMTNT) == "table" and c.BMTNT or {}
    cfg.BMTNTShot = type(c.BMTNTShot) == "table" and c.BMTNTShot or {}
    cfg.BMCreeper = type(c.BMCreeper) == "table" and c.BMCreeper or {}
    return cfg
end
-- 当前玩法模式（读 Grid.Mode.Current；拿不到回落 survival）
function E.CurrentMode()
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, m = MCF_Invoke(Grid.Mode.Current)
        if ok and type(m) == "string" and m ~= "" then return m end
    end
    return "survival"
end
-- 某玩法模式的 TNT 引爆开关（place / flint / throw）
function E.IgniteAllowed(kind)
    if kind ~= "place" and kind ~= "flint" and kind ~= "throw" then return false end
    local cfg = E.Cfg()
    local mapping = cfg.Ignite[kind]
    if type(mapping) ~= "table" then return false end
    return mapping[E.CurrentMode()] == true
end
-- 放置后延迟自动激活的秒数（0 = 放下不自动点燃）。
-- 需求：生存对抗里 TNT 放下不立即激活，过 6 秒自动激活（2026-11：3 → 6）。
-- 读 config/explosion.lua 的 Ignite.PlaceFuse[模式]；越界值按 0 处理。
function E.PlaceFuseSeconds()
    local cfg = E.Cfg()
    local mapping = cfg.Ignite.PlaceFuse
    if type(mapping) ~= "table" then return 0 end
    local n = tonumber(mapping[E.CurrentMode()]) or 0
    if n ~= n or n < 0 then n = 0 end
    if n > 30 then n = 30 end
    return n
end
-- TNT 在当前模式能不能作为方块放置（false = 只能扔出去 —— 饥饿游戏口径）。
-- 配置里没写的模式一律允许放置。
function E.PlaceBlockAllowed()
    local cfg = E.Cfg()
    local mapping = cfg.PlaceBlock
    if type(mapping) ~= "table" then return true end
    return mapping[E.CurrentMode()] ~= false
end
-- 权威端判定（与 scripts/ranged/06_damage.lua 的 IsAuthority 同一口径）
local function LocalClientIndex()
    if type(GetLocalClientIndex) == "function" then
        local ok, v = MCF_Invoke(GetLocalClientIndex)
        if ok then return tonumber(v) or 0 end
    end
    return 0
end
local function OwnerClient(pid)
    local n = math.floor(tonumber(pid) or 0)
    if n <= 0 then return -1 end
    return math.floor(n / 10000)
end
function E.IsAuthorityFor(ownerPid)
    local ownerClient = OwnerClient(ownerPid)
    if ownerClient < 0 then return LocalClientIndex() == 0 end
    return ownerClient == LocalClientIndex()
end
-- 坐标工具
local function CellSize()
    local cell = 128
    if type(GridGrid) == "table" then
        cell = tonumber(GridGrid.cellSize) or 128
    end
    if cell <= 0 then cell = 128 end
    return cell
end
local function CellOf(x, y)
    if type(GridGrid) ~= "table" or type(GridGrid.CellFromWorld) ~= "function" then
        return nil, nil
    end
    local ok, c, r = MCF_Invoke(GridGrid.CellFromWorld, x, y)
    if ok then return tonumber(c), tonumber(r) end
    return nil, nil
end
local function InRange(col, row)
    if type(GridGrid) ~= "table" or type(GridGrid.InRange) ~= "function" then
        return false
    end
    return GridGrid.InRange(col, row) == true
end
-- 击退方向 / 判定几何（360° 径向）
-- 世界纵轴符号（+1 = 世界 +y 朝上）：方向向量的"上"分量要按它换算
local function UpSign()
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table"
        and type(MCFActors.Control.Up) == "function" then
        local ok, u = MCF_Invoke(MCFActors.Control.Up)
        if ok and (tonumber(u) == 1 or tonumber(u) == -1) then return tonumber(u) end
    end
    return 1
end
-- 身体盒（格）：半宽 0.16 × 高 bodyHeight；与 ranged/04_collision 的
-- CO.BodyHalfWidth / CO.BodyHeight、rig/control 默认值同源。
-- 名册 y 是脚底：距离判定要用**身体盒最近点**、方向要指向**身体中心** ——
-- 按脚底一点算会得出"炸在头旁边 = 超距""贴地爆炸 = 纯水平"这些怪判定。
local function BodyBox()
    local halfW, height = 0.16, 1.75
    if type(MCFActors) == "table" and type(MCFActors.Config) == "table" then
        local w = tonumber(MCFActors.Config.bodyHalfWidth)
        if w ~= nil and w == w and w > 0 then halfW = w end
        local h = tonumber(MCFActors.Config.bodyHeight)
        if h ~= nil and h == h and h > 0 then height = h end
    end
    return halfW, height
end
-- 表现
-- 爆炸类型归一：保留血月 TNT / 血月苦力怕独立参数档，未知类型退回 tnt
local function NormKind(kind)
    if kind == "fire_charge" or kind == "wind_charge" or kind == "creeper"
        or kind == "bm_tnt" or kind == "bm_creeper" or kind == "bm_tnt_shot" then return kind end
    return "tnt"
end
local KIND_CFG_KEY = {
    tnt = "TNT", fire_charge = "FireCharge", wind_charge = "WindCharge", creeper = "Creeper",
    bm_tnt = "BMTNT", bm_creeper = "BMCreeper", bm_tnt_shot = "BMTNTShot",
}
-- 按爆炸类型取参数表
local function KindParams(cfg, kind)
    local p = cfg[KIND_CFG_KEY[NormKind(kind)] or "TNT"]
    return (type(p) == "table") and p or {}
end
local FX_BY_KIND = {
    tnt = "effects/fx_explosion.lua",
    fire_charge = "effects/fx_explosion_small.lua",
    wind_charge = "effects/fx_explosion_small.lua",  -- 风爆沿用小爆炸特效（复用，不做专用粒子）
    --  苦力怕自爆：威力接近 TNT，表现直接复用 TNT 那套爆炸特效，
    --  只有伤害 / 半径 / 破坏阈值走 config/explosion.lua 的 Creeper 段
    creeper = "effects/fx_explosion.lua",
    bm_tnt = "effects/fx_explosion.lua",
    bm_tnt_shot = "effects/fx_explosion.lua",
    bm_creeper = "effects/fx_explosion.lua",
}
local function SpawnFx(file, x, y)
    if type(file) ~= "string" or type(SpawnEffectEx) ~= "function" then return 0 end
-- 方向按世界纵轴传（否则 TNT 点燃后贴图倒置）：引擎把第二个向量解释为
-- "贴图顶端朝哪边"。旧实现硬编码 {0,1,0} —— 在 world +y 朝屏幕**下**的世界
-- （up=-1，如天空群岛）等于顶端朝下，TNT 这类有方向的贴图整张倒置；
-- 爆炸烟雾 / 火球是对称贴图所以一直没暴露。up 由 UpSign() 现取。
    local up = UpSign()
    local ok, id = MCF_Invoke(SpawnEffectEx, file,
        { x = x, y = y, z = 0 }, { x = 0, y = up, z = 0 })
    if ok and id ~= nil then return id end
    return 0
end
local function PlaySound(x, y, kind)
    local S = Grid.Sound
    if type(S) ~= "table" or type(S.PlayAt) ~= "function" then return end
    local C = Grid.SoundConfig
    if type(C) ~= "table" then return end
    local entry = nil
    -- 火焰弹命中用 C.Throwable.fire_charge.hit（命中即炸，与 TNT 爆炸区分开）；
    -- TNT（含连锁 / 引信到点）优先用 C.Throwable.tnt.explode，没配就退回
    -- C.World.explosion —— 两条都空 = 静默，不报错。
    local t = type(C.Throwable) == "table" and C.Throwable or nil
    if tostring(kind) == "fire_charge" then
        local fc = type(t) == "table" and t.fire_charge or nil
        entry = type(fc) == "table" and fc.hit or nil
    elseif tostring(kind) == "wind_charge" then
        local wc = type(t) == "table" and t.wind_charge or nil
        entry = type(wc) == "table" and wc.hit or nil
    else
        local tnt = type(t) == "table" and t.tnt or nil
        entry = type(tnt) == "table" and tnt.explode or nil
    end
    if entry == nil and type(C.World) == "table" then entry = C.World.explosion end
    if entry == nil then return end  -- 空表 / 未配置 = 静默（不报错）
    MCF_Invoke(S.PlayAt, entry, x, y)
end
-- 可投掷物品音效转发（TNT 放置 / 摧毁 / 点燃）：统一走 Grid.Sound.Throwable，
-- 条目仍然只在 config/sound.lua 里配 —— 本文件不硬编码任何音效路径。
local function ThrowableSound(item, event, x, y)
    local S = Grid.Sound
    if type(S) ~= "table" or type(S.Throwable) ~= "function" then return end
    MCF_Invoke(S.Throwable, item, event, x, y)
end
-- 普通物品的单端提议使用本机概率，生成参数随事件发送。
local function ExplosionDropRoll(dropChance)
    local chance = tonumber(dropChance) or 0
    if chance <= 0 then return false end
    if type(GetRandomFloatLocal) ~= "function" then return false end
    local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
    if not ok or type(v) ~= "number" or v ~= v then return false end
    if v < 0 then v = 0 end
    if v > 1 then v = 1 end
    return v < chance
end
local function CanOwnDrop()
    if type(MCFItems) ~= "table" or type(MCFItems.SpawnBroadcast) ~= "function" then
        return false
    end
    if type(Blocks.drops) ~= "table" or type(Blocks.RollDropCount) ~= "function" then
        return false
    end
    if type(GridGrid) ~= "table" or type(GridGrid.WorldFromCell) ~= "function" then
        return false
    end
    return true
end
local function SpawnExplosionDrop(col, row, def, eventKey)
    if not CanOwnDrop() then return false end
    local drop = Blocks.drops[def.name]
    if type(drop) ~= "table" or type(drop.item) ~= "string" or drop.item == "" then
        return false
    end
-- 掉落过滤钩子（起床战争：床不掉床）—— 与 blocks/map.lua 同一口径，两种挂法都认
    local filter = Blocks.DropAllowed
    if type(filter) ~= "function" and type(Grid) == "table"
        and type(Grid.BedWars) == "table" then
        filter = Grid.BedWars.DropAllowed
    end
    if type(filter) == "function" then
        local okA, allowed = MCF_Invoke(filter, def.name, col, row, "explosion", def)
        if okA and allowed == false then return false end
    end
    -- 本函数只在权威端执行：数量骰走**本地**随机（true），结果随广播同步
    local count = Blocks.RollDropCount(drop.count, def.name, col, row, true)
    if count <= 0 then return false end
    local x, y = nil, nil
    if type(GridGrid) == "table" and type(GridGrid.WorldFromCell) == "function" then
        local okW, wx, wy = MCF_Invoke(GridGrid.WorldFromCell, col, row)
        if okW then x, y = tonumber(wx), tonumber(wy) end
    end
    if x == nil or y == nil then return false end
    local key = eventKey .. "_" .. tostring(col) .. "_" .. tostring(row)
    local okS, queued = MCF_Invoke(MCFItems.SpawnBroadcast, drop.item, count, x, y, key,
        nil, nil, nil, nil, Blocks.viewDim or 0)
    if not okS or queued ~= true then return false end
    KBLog(string.format("DROP cell=%d,%d item=%s x%d key=%s",
        col, row, tostring(drop.item), count, key))
    return true
end
-- 起床战争"炸不动"名单（需求：TNT 不允许破坏石头方块）。
-- 石头判据与玩家手动挖共用 scripts/mode/bedwars.lua 的 BW.StoneProtected
-- （= 石头类 且 不在豁免名单里；深板岩系 / 黑曜石已豁免，不再走这一门），
-- 也不能让 TNT 把岛面炸穿。只依赖 def，各端同一份方块表 → 同一批结论。
-- ★ 这里只是**政策门**；ApplyDestruct 里 `(tonumber(def.resistance) or 0) < threshold`
-- 那一行还有一道独立的**抗性门**（阈值 = power × BreakThresholdPerPower，
-- TNT → 12）。黑曜石抗性 1200.0 仍被抗性门挡住，所以放行 ≠ 炸得动。
-- ★ 原来是 E.Explode 里的局部函数；破坏扫描搬进共同事件后提到文件级，
-- 让"谁能炸"这条判据只有一处（各端结果一致）。
local function BedwarsProtected(def, col, row)
    if def.name == "dirt" or def.grass == true or def.name == "grass" then
        return true
    end
    if string.find(tostring(def.name), "_bed_", 1, true) ~= nil then
        return true
    end
    local bw = (type(Grid) == "table") and Grid.BedWars or nil
-- 岛体坐标判定：地面段内的格子不论材质都炸不动（各端同一份段表 → 同一批结论）
    if col ~= nil and row ~= nil and type(bw) == "table"
        and type(bw.IsMapBodyCell) == "function" then
        local okBody, inBody = MCF_Invoke(bw.IsMapBodyCell, col, row)
        if okBody and inBody == true then return true end
    end
    if type(bw) == "table" and type(bw.StoneProtectEnabled) == "function" then
        local okSw, on = MCF_Invoke(bw.StoneProtectEnabled)
        if okSw and on == false then return false end
    end
    if type(bw) == "table" and type(bw.StoneProtected) == "function" then
        local okStone, isStone = MCF_Invoke(bw.StoneProtected, def)
        if okStone then return isStone == true end
    end
    local cat = tostring(def.category)
    return cat == "rock" or cat == "ore"
end
-- 普通物品经发件箱生成；内置路径按共同骰点保留或抑制掉落。
local fallbackWarned = false
local function RemoveExploded(col, row, drop, isAuthority, eventKey)
    local def = Blocks.byId[Blocks.At(col, row)]
    if def == nil then return false end
    local own = (drop == true) and CanOwnDrop()
    if drop == true and own ~= true and fallbackWarned ~= true then
-- 兜底路径只写文件不刷控制台：走到这里说明 MCFItems 不可用，掉落只能退回
-- 内置队列。共同上下文里内置队列走的是**共同生成**分支（Actions.shared），
-- 不再是"只有房主能代发"，所以这条只是留痕，不再是"非房主端炸的方块不掉"。
        fallbackWarned = true
        if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
            MCFLog.Write("[MCF.Explosion] ", "drop fallback: MCFItems.SpawnBroadcast "
                .. "unavailable (or blocks deps missing) -> shared built-in drop queue",
                true)
        end
    end
    local saved = Blocks.drops[def.name]
    if (drop ~= true or own) and saved ~= nil then
        Blocks.drops[def.name] = nil  -- 临时摘掉掉落表：这一格炸掉但不掉物品
    end
-- ★ 调用方已经打开 Actions.shared（共同事件上下文）：
-- · Blocks.Remove 会把这次移除记进 data.mcfBlockEdits（全端一致），
--   所以这里不再调 BlockSync.RecordEdit 逐格广播（那是丢失幽灵方块的来源）；
-- · 内置掉落队列也会走共同生成分支，各端确定性生成同一颗。
    local ok = Blocks.Remove(col, row, false, "explosion")
    if saved ~= nil then Blocks.drops[def.name] = saved end
    if ok and own and isAuthority then SpawnExplosionDrop(col, row, def, eventKey) end
    return ok == true
end
-- 普通箱子的槽位在共同事件里一次取清。
local function DropChestContents(col, row, seed)
    if type(Grid) ~= "table" or type(Grid.ChestBreak) ~= "table"
        or type(Grid.ChestBreak.Drop) ~= "function" then
        return 0
    end
    local ok, dropped = MCF_Invoke(Grid.ChestBreak.Drop, col, row, seed, false)
    if not ok then return 0 end
    return tonumber(dropped) or 0
end
-- 引燃已放置的 TNT（所有端都会走到，见文件头说明）
-- 本体立刻静默移除（不掉物品、不触发 block.break），原地起一张"闪烁 TNT"
-- 特效顶着，引信到点后由 Explode 接手。
-- ★ 各端都会 Prime（放置即燃 / 打火石 / 连锁 / 延迟自激活都在共同路径上），所以：
-- · 本体移除各端各自做（同一格同一结果，不需要事件同步）；
-- · 这一次移除自带共同上下文（Actions.shared），各端一致地记进
--   data.mcfBlockEdits —— 中途加入的重放靠它还原，重放路径的移除在已移除的
--   格上是幂等 no-op。原先"只有权威端补一条 RecordEdit 逐格广播"已删除。
-- ★ 引信时长必须各端一致：连锁 TNT 的引信在**共同事件**里决定（allowChain=true
-- 的那条路径全端都走），取值走**共享随机池**（开局阶段从引擎 GetRandomFloat
-- 抽满存进 data，游戏中按 data 游标取用）。★ world dump 实证：引擎在玩家
-- 重进时不恢复共享随机流，重进端直接抽流必然分叉并被判 desync；池随 data
-- 恢复，重进端与各端一致，且不产生任何共享流抽取。绝不碰 math.random
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）。
local blinkIds = {}   -- 本机：cellKey -> 特效 id（引信到点时取消，防闪烁残留）
local function ChainFuse(minValue, span)
    local lo = tonumber(minValue) or 0
    local sp = tonumber(span) or 0
    if sp <= 0 then return lo end
    if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
        return lo + sp * MCFRandPool.Take()
    end
    return lo
end
-- 引信回调（★ 必须是**全局具名函数**：引擎的 ScheduleCall 按名回调，传闭包会
-- 直接报 "attempt to concatenate a function value"，引信永远排不上 —— TNT 放了
-- 就永远不炸。参数也只能走可序列化的字符串：x|y|kind|ownerPid|blinkId）
function MCF_ExplosionFuse(payload)
    local xs, ys, kindS, pidS, blinkS = tostring(payload):match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    local x = tonumber(xs)
    local y = tonumber(ys)
    local blinkId = tonumber(blinkS) or 0
    if blinkId ~= 0 and type(CancelEffect) == "function" then
        MCF_Invoke(CancelEffect, blinkId)
    end
    if x ~= nil and y ~= nil then
        E.Explode({
            x = x, y = y,
            kind = (kindS == "fire_charge") and "fire_charge" or "tnt",
            ownerPid = tonumber(pidS),
        })
    end
end
-- 延迟自动激活（需求：生存对抗里 TNT 放下不立即点燃，过 6 秒自动激活）。
-- ★ 本版改为**共同状态 + Update 复核**（同步规范 §7.5）：
--   旧写法用 ScheduleCall 排一个"到点就按 (col,row) 点火"的定时器，只认格子坐标：
--   等待期间这一格被挖掉、或者被换成**另一颗** TNT，定时器到点照样点 ——
--   点的是新放下的那颗，谁放的、哪一刻放的全都丢了；维度也不在载荷里，
--   切维度后甚至可能点在下界/主世界同名格上。
--   现在写进 data.mcfTNTFuse：{ dim, col, row, ver, due, owner, kind }，
--   ver 是"这一格的放置版本"（每次放 TNT +1），Update 里逐帧比对版本与实块。
local function TntCellKey(dim, col, row)
    return tostring(math.floor(tonumber(dim) or 0)) .. ":"
        .. tostring(math.floor(tonumber(col) or 0)) .. ":"
        .. tostring(math.floor(tonumber(row) or 0))
end
E.TntCellKey = TntCellKey
-- 放一颗 TNT：把这一格的放置版本 +1，返回新版本号（各端在同一共同事件里各算一次，
-- 结果必然相同 —— 调用点是"放置"这条共同上下文）
local function BumpTntVersion(dim, col, row)
    if type(data) ~= "table" then return 0 end
    local map = data.mcfTNTVer
    if type(map) ~= "table" then
        map = {}
        data.mcfTNTVer = map
    end
    local key = TntCellKey(dim, col, row)
    local nextVer = (math.floor(tonumber(data.mcfTNTVerSeq) or 0)) + 1
    data.mcfTNTVerSeq = nextVer
    map[key] = nextVer
-- ★ 长局封顶：这张版本表一格一条、只增不减，打几千颗 TNT 后会把共同 data 撑大。
--   超过上限整表清空 —— 清空只会让"还在等的引信"因版本对不上而放弃（fail-closed），
--   绝不会让旧引信点着新放的 TNT。
    local count = (math.floor(tonumber(data.mcfTNTVerCount) or 0)) + 1
    if count > 4096 then
        data.mcfTNTVer, data.mcfTNTVerCount = { [key] = nextVer }, 1
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Explosion] tnt version table reset")
        end
    else
        data.mcfTNTVerCount = count
    end
    return nextVer
end
local function TntVersionOf(dim, col, row)
    if type(data) ~= "table" or type(data.mcfTNTVer) ~= "table" then return nil end
    return tonumber(data.mcfTNTVer[TntCellKey(dim, col, row)])
end
-- 待点火表（共同状态）：条目到期后由 E.Step 复核，再决定点不点
local function FuseList()
    if type(data) ~= "table" then return nil end
    local list = data.mcfTNTFuse
    if type(list) ~= "table" then
        list = {}
        data.mcfTNTFuse = list
    end
    return list
end
function E.ScheduleFuse(dim, col, row, ownerPid, seconds, kind, x, y, ver)
    local list = FuseList()
    if list == nil then return false end
    local frame = math.floor(tonumber(data.mcfFrame) or 0)
    local due = frame + math.max(1, math.floor((tonumber(seconds) or 0) * 25 + 0.5))
    if #list >= 64 then return false end
    list[#list + 1] = {
        kind = (kind == "fuse") and "fuse" or "prime",
        dim = math.floor(tonumber(dim) or 0),
        col = math.floor(tonumber(col) or 0),
        row = math.floor(tonumber(row) or 0),
        x = x, y = y,
        owner = math.floor(tonumber(ownerPid) or 0),
        due = due,
        ver = tonumber(ver) or 0,
    }
    return true
end
-- 本机闪烁特效句柄（只有本机知道，绝不进 data）：cellKey -> fxId
local blinkByCell = {}
-- 物理帧：复核到期条目。三条都要过才点火：
--   ① 版本仍等于放置时的版本（这一格没有被重放 TNT / 没有换过方块）
--   ② 这一格现在确实是 tnt（被挖掉 / 被炸掉 → 放弃）
--   ③ 读的是条目自己声明的维度（不是本机视图维度）
function E.Step(frame)
    frame = math.floor(tonumber(frame) or 0)
-- 超时条目清理：掉线 / 延后太久的不再点火（避免共同表越滚越大）
    local list = (type(data) == "table") and data.mcfTNTFuse or nil
    if type(list) ~= "table" or #list == 0 then return 0 end
    local fired = 0
    local i = 1
    while i <= #list do
        local e = list[i]
        if type(e) ~= "table" then
            table.remove(list, i)
        else
            local due = tonumber(e.due) or 0
            if frame - due > 250 then
                table.remove(list, i)      -- 过期：放弃点火
            elseif frame >= due then
                table.remove(list, i)
                local ver = TntVersionOf(e.dim, e.col, e.row)
                local sameVer = (ver ~= nil) and (ver == (tonumber(e.ver) or 0))
                local blockName = ""
                if sameVer and type(Blocks) == "table"
                    and type(Blocks.WithViewDim) == "function" then
                    blockName = Blocks.WithViewDim(e.dim, function()
                        local def = Blocks.byId[Blocks.At(e.col, e.row)]
                        return (type(def) == "table" and def.name) or ""
                    end) or ""
                end
                if sameVer and blockName == "tnt" then
                    if e.kind == "fuse" then
-- 兜底路径（射弹系统不可用）：在记录的坐标上直接爆
                        E.Explode({ x = e.x, y = e.y, kind = "tnt", ownerPid = e.owner })
                    else
                        E.Prime(e.col, e.row, e.owner, nil, nil, e.dim)
                    end
                    fired = fired + 1
                    KBLog(string.format("FUSE fire kind=%s dim=%d cell=%d,%d ver=%s",
                        tostring(e.kind), e.dim, e.col, e.row, tostring(e.ver)))
                else
-- 版本 / 实块不符 = 这颗 TNT 已经不在了：不点火，只留一行诊断
                    KBLog(string.format("FUSE drop kind=%s dim=%d cell=%d,%d ver=%s now=%s block=%s",
                        tostring(e.kind), e.dim, e.col, e.row, tostring(e.ver),
                        tostring(ver), tostring(blockName)))
                end
-- 本机闪烁特效：点没点都要撤句柄（否则引信白闪永远留在屏幕上）
                local key = TntCellKey(e.dim, e.col, e.row)
                local fx = blinkByCell[key]
                if fx ~= nil then
                    if type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, fx) end
                    blinkByCell[key] = nil
                end
            else
                i = i + 1
            end
        end
    end
    return fired
end
-- 登记本机闪烁句柄（只在本机建，绝不进 data）
function E.SetBlink(dim, col, row, fxId)
    if fxId == nil then return end
    blinkByCell[TntCellKey(dim, col, row)] = fxId
end
-- dim 可选：这次点火属于哪个维度。不传 = 本机视图维度（放置 / 打火石都在该维度发生）。
-- ★ 延迟点火（E.Step）必须显式传进来：玩家此刻可能正在别的维度观战，
--   用视图维度会点错世界。
-- arrowId 可选：默认 tnt_primed；血月放置点燃 TNT 传 bm_tnt_primed 使用独立爆炸档
function E.Prime(col, row, ownerPid, fuseSeconds, soundEvent, dim, arrowId)
    local cfg = E.Cfg()
    if cfg.Enabled ~= true then return false end
    col = math.floor(tonumber(col) or 0)
    row = math.floor(tonumber(row) or 0)
    if not InRange(col, row) then return false end
    local useDim = math.floor(tonumber(dim) or tonumber(Blocks.viewDim) or 0)
    local blockName = ""
    if type(Blocks.WithViewDim) == "function" then
        blockName = Blocks.WithViewDim(useDim, function()
            local d = Blocks.byId[Blocks.At(col, row)]
            return (type(d) == "table" and d.name) or ""
        end) or ""
    end
    if blockName ~= "tnt" then return false end
    local fuse = Num(fuseSeconds, Num(cfg.TNT.Fuse, 2.0, 0.1, 30), 0.05, 30)
    -- 本体移除（静默：不掉落、不触发保护钩子——TNT 是被消耗，不是被破坏）
    -- ★ 共同上下文：Prime 在全端都会走到（放置即燃 / 打火石 / 连锁 / 延迟自激活），
    -- 所以这一步的删除要在全端按同一份权威表记进 data.mcfBlockEdits（Actions.shared），
    -- 不再逐格广播 MCF_BlockSet —— 原来那条"只有权威端补 RecordEdit"既多一份流量，
    -- 又给权威端留了一个"data 记录要等事件回环"的空窗（收尾重进会看到已被消耗的 TNT）。
    -- pcall 包住保证共同上下文必然恢复：卡在 shared=true 会让 Blocks.At 一直盲视。
    if type(Grid.Actions) ~= "table" then Grid.Actions = {} end
    local prevShared = Grid.Actions.shared
    Grid.Actions.shared = true
-- 删除也必须发生在 useDim 这张表上（延迟点火时本机视图可能停在别的维度）
    local okSelf, errSelf
    if type(Blocks.WithViewDim) == "function" then
        okSelf, errSelf = pcall(function()
            return Blocks.WithViewDim(useDim, function()
                return Blocks.Remove(col, row, true, "explosion")
            end)
        end)
    else
        okSelf, errSelf = pcall(Blocks.Remove, col, row, true, "explosion")
    end
    Grid.Actions.shared = prevShared
    if not okSelf then error(errSelf) end
    -- 闪烁特效 + 引信（本机表现；引信时长各端一致）
    local x, y = nil, nil
    if type(GridGrid) == "table" and type(GridGrid.WorldFromCell) == "function" then
-- 格坐标 -> 世界坐标也按 useDim 换算（各维度的列数 / 步长不同）
        local function FromCell()
            local okI, ix, iy = MCF_Invoke(GridGrid.WorldFromCell, col, row)
            if okI then return tonumber(ix), tonumber(iy) end
            return nil, nil
        end
        if type(Blocks.WithViewDim) == "function" then
            x, y = Blocks.WithViewDim(useDim, FromCell)
        else
            x, y = FromCell()
        end
    end
    if x == nil then return false end
    local frame = 0
    if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
    local up = UpSign()
-- ① 物理实体（否则点燃后没有物理效果）：生成 tnt_primed 射弹，
-- 初速 = 小跳（MC 口径：点燃后跳一下再落下），带重力，落地停留；
-- 引信到点由射弹 onExpire 在**真实位置**（含下落后的停留点）爆炸 ——
-- 下方方块被炸掉时它会跟着掉下去。特效（本体/白闪每秒短闪）挂在射弹上，
-- 由绘制层跟随物理位置，销毁时一并回收。
-- ★ 各端在 Prime 里各自本地创建同一初态（位置 = 格中心、同一跳速、同一引信
-- 时长），射弹模拟是确定性链 —— 不广播，广播反而 N 端出 N 份。
-- 已引燃的 TNT 穿过人物不提前爆（tnt_primed 定义：pierce + 空碰撞钩子）。
    local spawned = false
    local R = MCFModules and MCFModules.ranged or nil
    local PJ = R and R.Projectile or nil
    if type(PJ) == "table" and type(PJ.CreateProjectile) == "function"
        and type(PJ.Enabled) == "function" then
        local okE, enabled = MCF_Invoke(PJ.Enabled)
        if okE and enabled == true then
-- 跳起初速 2.2 格/秒（上正）：g = ThrowGravity(10) → 跳高 ~0.24 格，与 MC 相当
            local hop = 2.2
            local vyHop = up * hop * CellSize()
            local okP, rec = MCF_Invoke(PJ.CreateProjectile, tostring(arrowId or "tnt_primed"),
                x, y, 0, vyHop, tonumber(ownerPid) or 0, 0, frame, nil, useDim)
            if okP and type(rec) == "table" then
-- 每颗自己的引信（打火石 = config Fuse；连锁 = 格子哈希短引信）：
-- def.life 只是 30s 上限兜底，这里按真实引信改帧数
                rec.lifeFrames = math.max(1, math.floor(fuse * 25 + 0.5))
                spawned = true
            end
        end
    end
-- ② 兜底：射弹系统没就绪（未装载 / 超上限）→ 原地闪烁 + 定时引爆。
-- ★ 定时器改成共同表里的到期条目（E.Step 复核版本与实块），
--   不再用 ScheduleCall 排一个只认坐标的回调 —— 那样等待期间同格换了
--   另一颗 TNT，到点炸的是新那颗。
    local blinkId = 0
    if spawned ~= true then
        blinkId = SpawnFx(SID.Join("effects/fx_tnt_blink.lua"), x, y)
        if blinkId ~= 0 then E.SetBlink(useDim, col, row, blinkId) end
        E.ScheduleFuse(useDim, col, row, ownerPid, fuse, "fuse", x, y,
            TntVersionOf(useDim, col, row) or 0)
    end
    KBLog(string.format("PRIME cell=%d,%d fuse=%.2fs x=%.2f y=%.2f hop=%.1f path=%s",
        col, row, fuse, x, y, up * 2.2, spawned and "projectile" or "fallback"))
    -- 点燃 / 放置音效（config/sound.lua 的 C.Throwable.tnt.ignite / .place，空表 = 静默）
    -- 点燃一律走 "ignite"（引信嘶嘶声）；只有"只放不点"的路径才播 "place"。
    ThrowableSound("tnt", tostring(soundEvent or "ignite"), x, y)
    local key = tostring(col) .. ":" .. tostring(row)
    if blinkId ~= 0 then blinkIds[key] = blinkId end
    return true, spawned
end
-- 爆炸破坏：候选扫描 + 删除 —— **全端共同执行**的一段。
-- ★ 与 MCF_BlockAction（玩家挖掘 / 放置）同一条可靠通道：事件本身就是请求，
-- 全端在同一帧、对同一份权威方块表、从**同一个爆心格子**跑同一段扫描，
-- 所以"炸掉哪几格"各端必然一致，不需要任何后续消息。
-- 爆心格子由事件带来（不是各端自己算的），配置参数各端现场从同一份 config 推。
-- allowChain：是否在这一遍里 Prime 连锁 TNT。权威端的本机快路径传 false，
-- 让连锁引信只在共同事件里起算（各端起点同一帧）。
-- 返回：本遍实际删掉的格数
local function ApplyDestruct(col, row, power, radius, kind, ownerPid, isAuthority, allowChain, eventKey)
    if col == nil or row == nil then return 0 end
-- ★ 风弹永不破坏方块(原版口径,config 里 BreaksBlocks = false 的硬兜底):
-- 即使上游配置漂移把破坏扫描放了进来,wind_charge 也直接跳过。
    if kind == "wind_charge" then return 0 end
    if not InRange(col, row) then return 0 end
    local cfg = E.Cfg()
    local params = KindParams(cfg, kind)
    if params.BreaksBlocks == false then return 0 end
    local rInt = math.floor(radius)
    local threshold = power * cfg.BreakThresholdPerPower
    local r2 = radius * radius
    local protectBeds = (E.CurrentMode() == "bedwars")
    local useBroadcast = CanOwnDrop()
    local destroyed = 0
    local chain = {}
    for dc = -rInt, rInt do
        for dr = -rInt, rInt do
            if dc * dc + dr * dr <= r2 then
                local c, r = col + dc, row + dr
                if InRange(c, r) then
                    local def = Blocks.byId[Blocks.At(c, r)]
                    if def ~= nil then
                        if def.name == "tnt" then
                            chain[#chain + 1] = { col = c, row = r }
                        elseif (def.liquid == nil and def.category ~= "liquid")
                            and def.explosionProof ~= true
                            and (tonumber(def.resistance) or 0) < threshold
                            and not (protectBeds and BedwarsProtected(def, c, r)) then
                                local doDrop = true
                                if useBroadcast then
                                    if isAuthority then doDrop = ExplosionDropRoll(cfg.DropChance) end
                                elseif cfg.DropChance < 1 then
                                    doDrop = cfg.DropChance > 0 and MCFRandPool.Take() < cfg.DropChance
                                end
                                if RemoveExploded(c, r, doDrop, isAuthority, eventKey) then
                                    if def.name == "chest" then DropChestContents(c, r, eventKey) end
                                    destroyed = destroyed + 1
                                end
                        end
                    end
                end
            end
        end
    end
    if allowChain == true then
-- 连锁点燃：引信由引擎确定性随机在 [min, max] 内取值（共同事件里全端同序消费）；
-- 全端在同一条共同事件里 Prime，所以连锁集合、引信时长、本体移除完全同步。
        local fuseMin = cfg.ChainFuseMin
        local fuseSpan = math.max(0, cfg.ChainFuseMax - fuseMin)
        local i
        for i = 1, #chain do
            E.Prime(chain[i].col, chain[i].row, ownerPid,
                ChainFuse(fuseMin, fuseSpan))
        end
    end
    return destroyed
end
-- 旧入口只提交请求，实际删除数量要到共同事件才确定。
function E.ApplyDestructLocal(col, row, kind, ownerPid, power, radius)
    if E.IsAuthorityFor(ownerPid) then E.QueueDestruct(col, row, ownerPid, kind) end
    return 0
end
local DESTRUCT_MAX_BYTES = 120
local BOOM_WINDOW = 256
local ledger, sentCells, sentFrame, serials
function E.Bind()
    data.mcfExplosionLedger = data.mcfExplosionLedger or {}
    ledger, sentCells, sentFrame, serials = data.mcfExplosionLedger, {}, nil, {}
end
local function BoomFrame()
    return math.floor(tonumber(data.mcfFrame) or 0)
end
local function MarkBoom(pid, serial)
    if not ledger or ledger ~= data.mcfExplosionLedger then return false end
    local id = tostring(pid)
    local row = ledger[id]
    if not row then
        row = { last = 0, recent = {} }
        ledger[id] = row
    end
    local slot = 1 + serial % BOOM_WINDOW
    if serial <= row.last - BOOM_WINDOW or row.recent[slot] == serial then return false end
    row.last = math.max(row.last, serial)
    row.recent[slot] = serial
    return true
end
-- 每个发起者从已恢复的序号继续。短窗口允许同一发起者的不同请求乱序到达。
function E.QueueDestruct(col, row, ownerPid, kind)
    if type(SendScriptEvent) ~= "function" then return false end
    if not ledger or ledger ~= data.mcfExplosionLedger then return false end
    local frame = BoomFrame()
    if frame ~= sentFrame then sentCells, sentFrame = {}, frame end
    local owner = tostring(math.floor(tonumber(ownerPid) or 0))
    local cellKey = owner .. ":" .. tostring(Blocks.viewDim or 0) .. ":" .. tostring(col) .. ":" .. tostring(row)
    if sentCells[cellKey] then return false end
    local prior = ledger[owner]
    local boomSerial = math.max(serials[owner] or 0, prior and prior.last or 0) + 1
    if boomSerial > 16000000 then return false end
    local payload = tostring(boomSerial) .. "|"
        .. tostring(math.floor(tonumber(ownerPid) or 0)) .. "|"
        .. tostring(Blocks.viewDim or 0) .. "|"
        .. tostring(math.floor(col)) .. "|" .. tostring(math.floor(row)) .. "|"
        .. NormKind(kind)
    if #payload > DESTRUCT_MAX_BYTES then
        KBLog("DESTRUCT FAIL payload too long len=" .. tostring(#payload))
        return false
    end
    if not Grid.Api.SendEventLater("MCF_ExplosionDestruct", payload, MCF_Target("_mcf")) then return false end
    sentCells[cellKey], serials[owner] = true, boomSerial
    return true
end
-- 共同事件按载荷维度删除方块、散出箱内物品；普通爆炸掉落由所属端提出。
function E.OnDestructShared(params)
    if type(params) ~= "string" then return false end
    local serialS, pidS, dimS, colS, rowS, kindS = params:match(
        "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if serialS == nil then
-- 旧格式 "serial|ownerPid|col|row|kind"：没有维度，按主世界处理
        serialS, pidS, colS, rowS, kindS = params:match(
            "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
        dimS = "0"
    end
    local serial = tonumber(serialS)
    local ownerPid = tonumber(pidS)
    local col = tonumber(colS)
    local row = tonumber(rowS)
    local dim = math.floor(tonumber(dimS) or 0)
    if not serial or serial % 1 ~= 0 or serial < 1 or serial > 16000000
        or not ownerPid or ownerPid % 1 ~= 0 or ownerPid < 0 or ownerPid > 1600000
        or not tonumber(dimS) or dim ~= tonumber(dimS) or dim < 0 or dim > (Dim and Dim.INDEX_MAX or 16)
        or not col or not row or col % 1 ~= 0 or row % 1 ~= 0
        or (kindS ~= "tnt" and kindS ~= "fire_charge" and kindS ~= "wind_charge"
            and kindS ~= "creeper" and kindS ~= "bm_tnt" and kindS ~= "bm_creeper" and kindS ~= "bm_tnt_shot") then return false end
    local cfg = E.Cfg()
    if cfg.Enabled ~= true then return false end
    if not MarkBoom(ownerPid, serial) or kindS == "wind_charge" then return true end
    local kind = kindS
    local key = table.concat({ "boom", Grid.Api.WorldSerial(), dim, ownerPid, serial }, "_")
    local params2 = KindParams(cfg, kind)
    local power = Num(params2.Power, (kind == "fire_charge" or kind == "wind_charge") and 1 or 4, 0.5, 16)
    local radius = Num(params2.Radius,
        math.min(power * cfg.RadiusPerPower, cfg.MaxRadiusCells), 0.2, cfg.MaxRadiusCells)
    local isAuthority = E.IsAuthorityFor(ownerPid)
-- 盲视 + 共同上下文：读的是权威方块表，删的动作各端一致地记进 data.mcfBlockEdits
-- （与 MCF_BlockAction 完全同一套约定）；pcall 保证两个状态在所有出口恢复。
    local prevBlind = Blocks.SetPredictBlind(true)
    if type(Grid.Actions) ~= "table" then Grid.Actions = {} end
    local prevShared = Grid.Actions.shared
    Grid.Actions.shared = true
-- 破坏必须发生在载荷声明的那个维度里：读本机维度会让各端在不同方块表上算，必然分叉
    local okD, resD = pcall(function()
        return Blocks.WithViewDim(dim, function()
            return ApplyDestruct(col, row, power, radius, kind, ownerPid, isAuthority, true, key)
        end)
    end)
    Grid.Actions.shared = prevShared
    Blocks.SetPredictBlind(prevBlind)
    if not okD then
        KBLog("DESTRUCT FAIL shared: " .. tostring(resD))
        error(resD)
    end
    KBLog(string.format("DESTRUCT APPLY serial=%s cell=%d,%d kind=%s auth=%s cells=%s",
        tostring(serial), col, row, kind, tostring(isAuthority), tostring(resD)))
    return true
end
-- 放置 TNT（actions_sync.ApplyBlockAction 放置分支调用；共同事件 → 各端同帧）
-- 三种表现，由 config/explosion.lua 的 Ignite / PlaceFuse 决定：
-- · Ignite.place[模式] == true → 放下即点燃（起床战争）
-- · Ignite.PlaceFuse[模式] > 0 → 先当普通方块摆着，过 N 秒自动激活
-- · 都不是 → 只放置，等打火石点
function E.OnPlacedShared(col, row, ownerPid)
    local x, y = nil, nil
    if type(GridGrid) == "table" and type(GridGrid.WorldFromCell) == "function" then
        local okW, wx, wy = MCF_Invoke(GridGrid.WorldFromCell, col, row)
        if okW then x, y = tonumber(wx), tonumber(wy) end
    end
    if E.IgniteAllowed("place") == true then
        -- 放置即燃（起床战争）：播点燃音效 C.Throwable.tnt.ignite（引信嘶嘶声）。
        -- ★ 以前这里传 "place"，起床战争放下 TNT 只听到石头落地声、听不到点燃声
        -- （用户反馈）。仍然只响一声，不叠"放置"那一声。
        return E.Prime(col, row, ownerPid, nil, "ignite")
    end
    -- 只放不点：先播一次"放置"（点燃那一声留给 Prime 的 "ignite"）
    ThrowableSound("tnt", "place", x, y)
    -- 延迟自动激活：到期条目写进共同表，由 E.Step 复核后点火
    -- ★ 记录里带**维度 + 这一格的放置版本**：等待期间同格换了一颗新 TNT、
    --   或者整格被挖掉，版本对不上就不点 —— 绝不会点错目标。
    local delay = E.PlaceFuseSeconds()
    if delay > 0 then
        local dim = math.floor(tonumber(Blocks.viewDim) or 0)
        local ver = BumpTntVersion(dim, col, row)
        if E.ScheduleFuse(dim, col, row, ownerPid, delay, "prime", nil, nil, ver) then
            return true
        end
    end
    return false
end
-- 打火石点燃（2026-11 需求：改为**右键**点燃，不再左键挖）。
-- 手持 flint_and_steel 按下沿右键 + 鼠标指着 TNT → OnFlintShared（模式开关
-- Ignite.flint 在里面把关，只有生存对抗默认开）。item.use 是一次性动作，
-- 按住不连发；旧"左键挖 = 改点燃"的分支已从 actions_sync.lua 移除，
-- 左键现在照常破坏 TNT（掉 TNT 物品）。
function E.OnFlintShared(col, row, ownerPid)
    if E.IgniteAllowed("flint") ~= true then return false end
    return E.Prime(col, row, ownerPid)
end
-- item.use 入口（input.lua 的右键 fallthrough 发出，ctx.col/row = 鼠标所在格）
local function OnFlintUse(ctx)
    if type(ctx) ~= "table" or ctx.item ~= "flint_and_steel" then return false end
    if Blocks == nil or type(Blocks.At) ~= "function"
        or type(Blocks.IdOf) ~= "function" then return false end
    local col = tonumber(ctx.col)
    local row = tonumber(ctx.row)
    if col == nil or row == nil then return false end
    col, row = math.floor(col), math.floor(row)
    if Blocks.At(col, row) ~= Blocks.IdOf("tnt") then return false end
    local pid = nil
    if type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        pid = tonumber(MCFActors.State.localPlayerId)
        if pid == nil and type(MCFActors.State.controlled) == "table" then
            pid = tonumber(MCFActors.State.controlled.playerId)
        end
    end
    if MCF_Invoke(E.OnFlintShared, col, row, math.floor(pid or 0)) == true then
        if Grid.Selection ~= nil and type(Grid.Selection.Invalidate) == "function" then
            MCF_Invoke(Grid.Selection.Invalidate)
        end
        ctx.handled = true
-- 打火石耐久：每次成功点燃扣 1（原版口径）。写本机预测、随物品事务同步各端。
        if type(MCFPlayers) == "table" and type(MCFPlayers.DamageSlotDur) == "function"
            and type(MCFActors) == "table"
            and type(MCFActors.SelectedBagSlot) == "function" then
            local flintActor = (type(MCFActors.GetControlled) == "function")
                and MCF_Invoke(MCFActors.GetControlled) or nil
            local okS, flintSlot = MCF_Invoke(MCFActors.SelectedBagSlot, flintActor)
            if okS and type(flintSlot) == "number" then
                MCF_Invoke(MCFPlayers.DamageSlotDur, flintActor, math.floor(flintSlot), 1)
            end
        end
        return true
    end
    return false
end
-- 玩家把还没点燃的 TNT 方块挖掉：播"摧毁"音效（config/sound.lua 的 tnt.destroy）。
-- 点燃那一次也会移除本体，但走的是 source="explosion" 的静默移除，这里排除掉，
-- 否则每颗 TNT 点燃时都会多响一声"摧毁"。
local function OnTntBlockBreak(ctx)
    if type(ctx) ~= "table" then return ctx end
    if tostring(ctx.block) ~= "tnt" then return ctx end
    if ctx.cancelled == true then return ctx end
    if ctx.silent == true or tostring(ctx.source) == "explosion" then return ctx end
    local x, y = nil, nil
    if type(GridGrid) == "table" and type(GridGrid.WorldFromCell) == "function" then
        local okW, wx, wy = MCF_Invoke(GridGrid.WorldFromCell,
            tonumber(ctx.col) or 0, tonumber(ctx.row) or 0)
        if okW then x, y = tonumber(wx), tonumber(wy) end
    end
    ThrowableSound("tnt", "destroy", x, y)
    return ctx
end
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function" then
    MCFRegistry.Bind("tnt", "block.break", OnTntBlockBreak)
    MCFRegistry.Bind("flint_and_steel", "item.use", OnFlintUse)
end
-- 爆炸主流程
-- opts = { x=, y=, kind="tnt"|"fire_charge", ownerPid= }
function E.Explode(opts)
    if type(opts) ~= "table" then return false end
    local cfg = E.Cfg()
    if cfg.Enabled ~= true then return false end
    local x = tonumber(opts.x)
    local y = tonumber(opts.y)
    if x == nil or y == nil or x ~= x or y ~= y then return false end
    local kind = NormKind(opts.kind)
    local params = KindParams(cfg, kind)
    local defPower = (kind == "fire_charge" or kind == "wind_charge") and 1 or 4
    local defDmg = (kind == "fire_charge" or kind == "wind_charge") and 4 or 30
    local power = Num(params.Power, defPower, 0.5, 16)
    local maxDamage = Num(params.MaxDamage, defDmg, 0, 1000)
    local breaksBlocks = params.BreaksBlocks ~= false
-- 击退倍率（config/explosion.lua 里按弹种配，火焰弹 = 1.3）：这里只用来
-- 打日志对账 —— 真正的乘法在**接收端** V.OnHit 里做（那里从同一份 config 现读，
-- 各端算出来的一致）。缺省 / 非法值 = 1.0，与改动前完全一致。
    local kbScale = Num(params.KnockbackScale, 1.0, 0, 10)
-- ★ 半径：默认 = power × RadiusPerPower；各弹种可用 Radius 覆盖 ——
-- 火焰弹观感 ~2.4 格宽而公式只给 0.6 格，"看着炸到了却没伤害"，
-- 见 config/explosion.lua 的 FireCharge.Radius。
    local radius = Num(params.Radius,
        math.min(power * cfg.RadiusPerPower, cfg.MaxRadiusCells), 0.2, cfg.MaxRadiusCells)
    -- 1) 表现：每个客户端本地播（特效文件按爆炸等级换尺寸）
    SpawnFx(SID.Join(FX_BY_KIND[kind] or FX_BY_KIND.tnt), x, y)
    PlaySound(x, y, kind)
    -- 世界写入统一经共同事件，音效与闪光可立即播放。
    local cell = CellSize()
    local cc, cr = CellOf(x, y)
    local isAuthority = E.IsAuthorityFor(opts.ownerPid)
    KBLog(string.format("EXPL ver=%s kind=%s x=%.2f y=%.2f r=%.2f power=%.1f dmgMax=%d kbScale=%.2f auth=%s",
        tostring(MCF_KB_VER), kind, x, y, radius, power, maxDamage, kbScale, tostring(isAuthority)))
-- 起床战争：爆炸不拆床、不炸泥土 / 草方块 / 石头类方块（岛面），伤害封顶。
-- 床方块名一律含 "_bed_"；草方块 = def.grass 或名字 "grass"，泥土 = "dirt"。
-- 模式是共享状态，所有端在同一帧得出同一批结论，不会分叉。
-- （"炸不动"名单的判据 BedwarsProtected 已提到文件级，扫描与判定只有一处。）
    local mode = E.CurrentMode()
    local protectBeds = (mode == "bedwars")
    if protectBeds then
        maxDamage = math.min(maxDamage, cfg.BedwarsMaxDamage)
    end
    if breaksBlocks and kind ~= "wind_charge" and cc ~= nil and InRange(cc, cr) and isAuthority then
        E.QueueDestruct(cc, cr, opts.ownerPid, kind)
    end
    -- 3) 玩家伤害 + 击退（原版口径：爆心全额，向边缘衰减；不分敌我；权威端结算）
-- ★ 名册必须走 MCFPlayers.Roster()：共享记录（data.mcfPlayers.byId）上没有
-- alive 字段（死亡状态在 rec.vitals.dead 里），Roster 条目才有 alive(1/0)。
    if isAuthority ~= true then
        KBLog("  damage skip: not authority")
    elseif maxDamage <= 0 then
        KBLog("  damage skip: maxDamage<=0")
    elseif type(MCFPlayers) ~= "table" or type(MCFPlayers.Roster) ~= "function" then
        KBLog("  damage skip: MCFPlayers.Roster missing")
    end
    if isAuthority and maxDamage > 0 and type(MCFPlayers) == "table"
        and type(MCFPlayers.Roster) == "function" then
        local okAll, records = MCF_Invoke(MCFPlayers.Roster)
        if okAll and type(records) == "table" then
            -- 玩家投掷的 TNT / 火焰弹不伤队友（仍可伤自己；僵尸 TNT 不在此列）
            local ownerPid = math.floor(tonumber(opts.ownerPid) or 0)
            local noFriendlyFire = (kind == "tnt" or kind == "fire_charge") and ownerPid > 0
            local ownerTeam = 0
            if noFriendlyFire then
                for i = 1, #records do
                    local rr = records[i]
                    if type(rr) == "table" and tonumber(rr.playerId) == ownerPid then
                        ownerTeam = tonumber(rr.teamId) or 0
                        break
                    end
                end
            end
            local V = MCFPlayers.Vitals
            local sender = (type(V) == "table" and type(V.SendHit) == "function") and V.SendHit or nil
            local frame = 0
            if type(data) == "table" then frame = math.floor(tonumber(data.mcfFrame) or 0) end
            local up = UpSign()
            local bodyHalfW, bodyH = BodyBox()
            local bodyLift = bodyH * 0.5
            KBLog(string.format("  roster n=%d up=%d body=%.2fx%.2f sender=%s",
                #records, up, bodyHalfW, bodyH, tostring(sender ~= nil)))
            for i = 1, #records do                local rec = records[i]
                if type(rec) == "table" and rec.alive == 1 and rec.online ~= 0 then
                    local pid = tonumber(rec.playerId)
                    local px, py = tonumber(rec.x), tonumber(rec.y)
                    local src = "rec"
-- 优先用本端模拟的人物实体坐标（否则跳跃浮空收不到爆炸击退）：
-- 共同记录坐标走 pose 广播（每 2 物理帧一次 + 字符串量化），跳跃中最多滞后
-- ~0.4 格 —— 贴身 / 擦边爆炸会被误判成超距，表现就是"跳起来炸不到"。
-- 命中结算只在权威端跑，这里用本端实时坐标不影响跨端一致性（伤害与方向
-- 都随命中包广播，别的端照包回放）。远程人物 ActorOf 拿不到 → 走共同记录。
                    if pid ~= nil and pid > 0 and type(MCFPlayers.ActorOf) == "function" then
                        local okA, actor = MCF_Invoke(MCFPlayers.ActorOf, pid)
                        if okA and type(actor) == "table" then
                            local ax, ay = tonumber(actor.x), tonumber(actor.y)
                            if ax ~= nil and ay ~= nil and ax == ax and ay == ay then
                                px, py = ax, ay
                                src = "live"
                            end
                        end
                    end
                    if pid ~= nil and pid > 0 and px ~= nil and py ~= nil then
-- 距离判定用身体盒最近点（否则爆炸范围与伤害异常）：名册 y 是脚底，
-- 垂直差 = 爆心高度落到 [脚底, 头顶] 区间外的那一段；水平差 = 离身体中轴
-- 超出半宽的那一段。距离只会比旧口径更近（盒包含脚底点），伤害范围只增不减。
                        local dx = (px - x) / cell
                        local dyUp = ((py - y) * up) / cell
                        local headUp = dyUp + bodyH
                        local dyBox
                        if dyUp > 0 then
                            dyBox = dyUp          -- 爆心在脚底以下
                        elseif headUp < 0 then
                            dyBox = -headUp       -- 爆心在头顶以上
                        else
                            dyBox = 0             -- 爆心高度落在身体范围内
                        end
                        local dxBox = math.max(0, math.abs(dx) - bodyHalfW)
                        local dist = math.sqrt(dxBox * dxBox + dyBox * dyBox)
                        if dist <= radius then
                            local targetTeam = tonumber(rec.teamId) or 0
                            local sameSide = false
                            if ownerTeam > 0 and targetTeam > 0 then
                                if targetTeam == ownerTeam then
                                    sameSide = true
                                elseif type(Grid) == "table" and type(Grid.Mode) == "table"
                                    and type(Grid.Mode.SameTeam) == "function" then
                                    local okSame, same = MCF_Invoke(Grid.Mode.SameTeam, ownerPid, ownerTeam, pid, targetTeam)
                                    if okSame and same == true then sameSide = true end
                                end
                            end
                            if noFriendlyFire and pid ~= ownerPid and sameSide then
                                KBLog("  p" .. tostring(pid) .. " FRIENDLY SKIP")
                            else
                            local falloff = 1 - 0.7 * (dist / radius)
                            local dmg = math.floor(maxDamage * falloff + 0.5)
                            if dmg < 1 then dmg = 1 end
-- 360° 径向击退：方向 = 爆心 → 玩家身体中心（脚底 + 半身高），
-- "上"为正的归一化向量，kb 走 "x:y" 小数段（管线见 02_survival / actions_sync）。
-- 往左右推；火焰弹贴脚底炸只会平推、弹不起来。爆心正好在身体中心时（退化）
-- 直接向上弹。
                            local dirX = dx
                            local dirY = dyUp + bodyLift
                            local dLen = math.sqrt(dirX * dirX + dirY * dirY)
                            if dLen < 1e-4 then dirX, dirY, dLen = 0, 1, 1 end
                            local kbText = string.format("%.3f:%.3f", dirX / dLen, dirY / dLen)
                            KBLog(string.format(
                                "  p%d src=%s px=%.2f py=%.2f dx=%.2f dyUp=%.2f dist=%.2f r=%.2f HIT dmg=%d kb=%s",
                                pid, src, px, py, dx, dyUp, dist, radius, dmg, kbText))
-- ★ 命中来源按弹种分流：火焰弹 = "explosion_fire"，风弹 = "explosion_wind"，
-- TNT = "explosion"。接收端（scripts/player/vitals/02_survival.lua 的 V.OnHit）
-- 用前者叠加 config/explosion.lua 的对应 KnockbackScale（火焰弹 ×1.3 /
-- 风弹 ×2.0），随后**立刻**把来源归一成 "explosion" 再走护甲 / 盾牌 / 抗性 /
-- 保护 / 死亡提示 —— 爆炸以外的判定一点不变。
                            local hitSource = "explosion"
                            if kind == "fire_charge" then
                                hitSource = "explosion_fire"
                            elseif kind == "wind_charge" then
                                hitSource = "explosion_wind"
                            elseif kind == "creeper" or kind == "bm_creeper" then
                                hitSource = "explosion_creeper"
                            end
                            if sender ~= nil then
                                MCF_Invoke(sender, pid, dmg, hitSource, frame, kbText)
                            else
                                KBLog("  p" .. tostring(pid) .. " NO SENDER, hit dropped")
                            end
                            end
                        else
                            KBLog(string.format(
                                "  p%d src=%s px=%.2f py=%.2f dx=%.2f dyUp=%.2f dist=%.2f r=%.2f MISS",
                                pid, src, px, py, dx, dyUp, dist, radius))
                        end
                    end
                end
            end
        else
            KBLog("  roster call failed okAll=" .. tostring(okAll))
        end
    end
    -- 3.5) 生物伤害（怪物 / 动物）：苦力怕爆炸要能炸到"周围生物"，不只是玩家。
    --   口径与玩家完全同一套：身体盒最近点 + 1−0.7×dist/radius 衰减；
    --   差别只有三处 ——
    --   ① 盒尺寸按怪的 def.height（读不到就按 1.5 格），半宽统一 0.25；
    --   ② 结算走 MCFMob.RequestHit 的共同事件（各端扣同一次血、照样走掉落轮）；
    --   ③ 只结算"爆心所在维度"的生物（别的维度的怪不该被这一炸波及）。
    --   ★ 排除引爆者自己（opts.srcMob）：苦力怕站在爆心，不排除的话会被自己
    --     炸死一次，多走一遍死亡流程。
    local MB = MCFMob   -- 运行期懒取：mobs.lua 可能比本文件晚装载
    if isAuthority and maxDamage > 0 and type(MB) == "table"
        and type(MB.ListAlive) == "function" and type(MB.RequestHit) == "function" then
        local okM, mobs = MCF_Invoke(MB.ListAlive)
        if okM and type(mobs) == "table" then
            local mobDim = math.floor(tonumber(opts.dim) or tonumber(Blocks.viewDim) or 0)
            local srcMob = opts.srcMob
            local upM = UpSign()
            local hits = 0
            for i = 1, #mobs do
                local m = mobs[i]
                if type(m) == "table" and m.alive == true and m.id ~= nil
                    and m.id ~= srcMob
                    and math.floor(tonumber(m.dim) or 0) == mobDim then
                    local mx, my = tonumber(m.x), tonumber(m.y)
                    if mx ~= nil and my ~= nil then
                        local mdef = nil
                        if type(MB.Def) == "function" then
                            local okDef, d = MCF_Invoke(MB.Def, m.def)
                            if okDef then mdef = d end
                        end
                        local mh = tonumber(mdef and mdef.height) or 1.5
                        if mh < 0.4 then mh = 0.4 end
                        local mdx = (mx - x) / cell
                        local mdyUp = ((my - y) * upM) / cell
                        local mHead = mdyUp + mh
                        local mdyBox
                        if mdyUp > 0 then
                            mdyBox = mdyUp
                        elseif mHead < 0 then
                            mdyBox = -mHead
                        else
                            mdyBox = 0
                        end
                        local mdxBox = math.max(0, math.abs(mdx) - 0.25)
                        local mdist = math.sqrt(mdxBox * mdxBox + mdyBox * mdyBox)
                        if mdist <= radius then
                            local falloff = 1 - 0.7 * (mdist / radius)
                            local dmg = math.floor(maxDamage * falloff + 0.5)
                            if dmg < 1 then dmg = 1 end
                            local dirSign = (mdx >= 0) and 1 or -1
                            if kind == "wind_charge" then
                                -- 风弹吹怪：与玩家同一套爆心径向向量与衰减，经 RequestHit 共同事件分发各端
                                local wcy = mdyUp + mh * 0.5
                                local wl = math.sqrt(mdx * mdx + wcy * wcy)
                                local wx, wy = mdx, wcy
                                if wl < 1e-4 then wx, wy, wl = 0, 1, 1 end
                                local nx, ny = wx / wl, wy / wl
                                local wh = math.floor((tonumber(params.MobPushSpeedCells) or 65) * math.abs(nx) * falloff + 0.5)
                                local wu = math.floor((tonumber(params.MobLiftCells) or 26) * ny * falloff + 0.5)
                                dirSign = (nx >= 0) and 1 or -1
                                MCF_Invoke(MB.RequestHit, m.id, dmg, dirSign, false, false, -1, wh, wu)
                            else
                                MCF_Invoke(MB.RequestHit, m.id, dmg, dirSign, false, false, -1)
                            end
                            hits = hits + 1
                            KBLog(string.format(
                                "  mob %s dx=%.2f dyUp=%.2f dist=%.2f HIT dmg=%d dir=%d",
                                tostring(m.id), mdx, mdyUp, mdist, dmg, dirSign))
                        end
                    end
                end
            end
            KBLog(string.format("  mob damage r=%.2f hits=%d dim=%d", radius, hits, mobDim))
        else
            KBLog("  mob list call failed okM=" .. tostring(okM))
        end
    end
    -- 4) 冲击波推动附近射弹（需求：爆炸对箭矢 / 火焰弹 / 其他点燃 TNT 造成冲击）：
    -- ★ 全端确定性：射弹记录是共享数据，各端在同一帧对同一爆心同算同一冲量，
    -- 直接写 rec.vx/vy（ApplyImpulse），不走事件。排除引爆的射弹本体
    -- （opts.projId，throwables.lua 传入）与勾在玩家身上的鱼饵；
    -- 被冲到的静止射弹（落地的 TNT / 鱼饵）同时苏醒（resting 解除）。
    do
        local pImp = cfg.ProjectileImpulse or {}
        local pRadius = Num(pImp.Radius, 3.5, 0.5, 16)
        local pSpeed = Num(pImp.Speed, 14, 0, 100)
        local RMod = MCFModules and MCFModules.ranged or nil
        local PJMod = RMod and RMod.Projectile or nil
        if pSpeed > 0 and type(PJMod) == "table"
            and type(PJMod.LiveIds) == "function"
            and type(PJMod.Get) == "function"
            and type(PJMod.ApplyImpulse) == "function" then
            local srcId = math.floor(tonumber(opts.projId) or 0)
            local ids = PJMod.LiveIds()
            local hits = 0
            for i = 1, #ids do
                local rec = PJMod.Get(ids[i])
                if type(rec) == "table" and (srcId <= 0 or tonumber(rec.id) ~= srcId)
                    and rec.hookedPid == nil then
                    local px, py = tonumber(rec.x), tonumber(rec.y)
                    if px ~= nil and py ~= nil then
                        local dx = px - x
                        local dy = py - y
                        local dLen = math.sqrt(dx * dx + dy * dy)
                        if dLen <= pRadius * cell then
                            local falloff = 1 - 0.7 * (dLen / (pRadius * cell))
                            local imp = pSpeed * falloff * cell  -- 世界单位/秒
                            if dLen < 1e-4 then dx, dy, dLen = 0, UpSign(), 1 end
                            PJMod.ApplyImpulse(rec.id, dx / dLen * imp, dy / dLen * imp)
                            if rec.resting == true then rec.resting = false end
                            hits = hits + 1
                        end
                    end
                end
            end
            KBLog(string.format("  PROJ impulse n=%d r=%.2f speed=%.1f srcId=%s hits=%d",
                #ids, pRadius, pSpeed, tostring(srcId), hits))
        end
    end
    return true
end
