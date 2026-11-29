-- scripts/explosion.lua —— 爆炸系统
-- 火焰弹 / TNT 共用一套爆炸：范围伤害（按距离衰减）+ 360° 径向击退
-- （方向 = 爆心 → 玩家身体中心，"x:y" 向量走 SendHit 管线）+ 按爆炸等级破坏方块。
-- 是否破坏方块、爆炸等级、半径全部可配（config/explosion.lua）。
-- ★ 执行模型（与射弹同一条确定性链）：
-- · 射弹命中 / 引信到点时，每个客户端在自己的模拟里走到同一点、各自调用
-- Explode —— 视觉与音效本地播；
-- · **破坏方块改走一条共同事件**（与玩家挖掘/放置完全同一条通道）：
-- 权威端（爆炸主人的客户端）只发一条 MCF_ExplosionDestruct（载荷带爆心格子），
-- 全端在同一帧、对同一份权威方块表跑同一段扫描（E.OnDestructShared），
-- 删除结果与 data.mcfBlockEdits 各端完全一致。
-- ★ 旧实现只让权威端删方块，再**逐格**广播 MCF_BlockSet 给其余端：每条消息
-- 没有 ACK、没有发送端重试、没有对账，丢一条就在那台客户端永久留下一块幽灵
-- 方块（表现 = "别人能穿过去，我这里还显示 / 还挡着"）。而且权威端自己的
-- data 记录还要等事件回环才补上（一个中继往返的窗口）。逐格广播已整体移除；
-- 玩家伤害仍然只在权威端结算，走 V.SendHit（接收端权威结算）；
-- 掉落物只在权威端生成，走 MCFItems.SpawnBroadcast（本机生成 + 广播同一个 key，
-- 其余端按 key 幂等生成，见 RemoveExploded 的说明）；
-- · 连锁 TNT：爆炸半径里遇到的 tnt 方块被 Prime（静默移除本体 + 闪烁特效
-- + 短引信后再爆）。Prime 从同一条共同事件里发起，所以各端的连锁集合、
-- 引信时长、本体移除与 data 记录完全一致。
-- ★ 引爆已放置 TNT 的三个入口（都落在全端共同的确定性路径上，无需额外广播）：
-- · 放置即燃：actions_sync.ApplyBlockAction 的放置分支（共同事件，各端同帧）
-- · 打火石点燃：flint_and_steel 的 item.use 右键绑定（2026-11 从左键挖改右键；
--   旧的 ApplyBlockAction 破坏分支改判已删）
-- · 扔出（饥饿游戏）：scripts/throwables.lua 的 item.use + 射弹引信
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
    if ownerClient < 0 then return true end  -- 无主爆炸（调试）：谁算都行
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
local FX_BY_KIND = {
    tnt = "effects/fx_explosion.lua",
    fire_charge = "effects/fx_explosion_small.lua",
    wind_charge = "effects/fx_explosion_small.lua",  -- 风爆沿用小爆炸特效（复用，不做专用粒子）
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
-- 方块破坏（权威端）
-- 每格掉落概率骰（项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）：
-- ★ 只有权威端的判定会真正生效 —— 掉落物由权威端经 MCFItems.SpawnBroadcast
--   本机生成 + 广播（其余端按 key 幂等生成），非权威端掷不掷都改变不了结果。
--   所以只在权威端掷，用引擎**本地**随机 GetRandomFloatLocal（非确定性、
--   不进共享确定性流），全端不会因此多抽或少抽共享随机，也不会分叉。
--   "摘掉内置掉落"改按 CanOwnDrop() 确定性判定（能力检查与哪端执行无关），
--   全端同结论 —— 不再依赖每格随机值跨端一致。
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
-- 爆炸掉落：本机生成 + 广播（任何端都能代发）
-- ★ 为什么不用 Blocks.Remove 内置的掉落队列（这就是"客户端炸的方块全端都不
-- 掉、只有主机端炸才出掉落物"的根因）：
-- · 内置队列对**非玩家来源**标了 authorityOnly = true
-- （blocks/map.lua 的 Grid.ItemsBridge.Queue 调用：source ~= "player"）；
-- · 物品模块的批量接口只让**房主**代发这种请求
-- （modules/items/script/02_simulation.lua 的 authority 门，
-- IsAuthority() = 本机客户端号 == 0），非房主端直接静默跳过；
-- · 而爆炸破坏的"权威端"是**爆炸主人的客户端**（E.IsAuthorityFor），
-- 不一定就是房主 —— 于是客户端点燃的 TNT 炸掉的方块：本机把掉落请求
-- 排进队列后被 authority 门丢掉，房主那边又根本没收到请求，
-- 结果全端一颗都不掉。房主（或爆炸主人正好是房主时）自己炸才会出。
-- ★ 改走与"箱子内容物"完全同一条路（DropChestContents / blocks/chest_break）：
-- MCFItems.SpawnBroadcast = 本机生成 + 广播同一个 key，
-- SendScriptEvent 由房主转发给所有实例，所以**任何端都能代发**，
-- 其余端按 key 幂等生成；key 里带世界号 + 格子，重放 / 二次爆炸不刷物品。
-- 广播走物品模块自己的发件箱（MCFItems.Update 里排空），
-- 不受"跨模组调用帧里 SendScriptEvent 被引擎丢弃"的影响。
-- 去重 key：世界号 + 格子 + 本机自增序号。
-- 序号是必要的：同一格"炸掉 → 又被放一块 → 再炸掉"如果 key 相同，
-- 各端的 byKey 会把第二颗当成重复而整颗丢掉（第一颗还躺在地上时就会撞）。
-- 只有权威端会生成 key（其余端直接用广播里带来的同一个），
-- 所以本机计数器就够，不必是全端共享的序号。
local boomSeq = 0
local function ExplosionDropKey(col, row)
    local serial = 0
    if type(Grid) == "table" and type(Grid.Api) == "table"
        and type(Grid.Api.WorldSerial) == "function" then
        local okS, v = MCF_Invoke(Grid.Api.WorldSerial)
        if okS then serial = math.floor(tonumber(v) or 0) end
    end
    boomSeq = boomSeq + 1
    return string.format("boom:%d:%d:%d:%d",
        math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0), serial, boomSeq)
end
-- 本机能不能自己把掉落发出去（能 → 摘掉内置掉落，避免两份）。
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
local function SpawnExplosionDrop(col, row, def)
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
    local key = ExplosionDropKey(col, row)
    local okS = MCF_Invoke(MCFItems.SpawnBroadcast, drop.item, count, x, y, key)
    if okS ~= true then return false end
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
local function BedwarsProtected(def)
    if def.name == "dirt" or def.grass == true or def.name == "grass" then
        return true
    end
    if string.find(tostring(def.name), "_bed_", 1, true) ~= nil then
        return true
    end
    local bw = (type(Grid) == "table") and Grid.BedWars or nil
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
-- 按概率决定这格炸掉后掉不掉物品（drop = 这一格掉不掉，骰子见 ExplosionDropRoll）。
-- ★ 能自己代发时（CanOwnDrop）**永远先摘掉内置掉落**，再由本函数发一份广播 ——
-- 内置那份是 authorityOnly，非房主端会被静默丢掉（见上面的说明）。
-- ★ 本函数现在在**全端**执行（共同事件里的一次扫描），所以"要不要摘掉内置掉落"
-- 必须全端同结论：判据只有 CanOwnDrop() 这个能力检查（与"哪一端在执行"无关，
-- 天然一致）+ 非权威端恒按"掉"处理（它掷不掷都改变不了结果，掉落物以
-- 权威端广播的那份为准）—— 不再用每格随机值做跨端一致的判定。
-- ★ 掉落物只在权威端生成（isAuthority）：SpawnBroadcast 是本机生成 + 广播
-- 同一个 key，其余端按 key 幂等生成；非权威端如果也发，会各用各的本机序号
-- 生成不同的 key，变成一颗方块掉好几份。
local fallbackWarned = false
local function RemoveExploded(col, row, drop, isAuthority)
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
    if ok and own and isAuthority then SpawnExplosionDrop(col, row, def) end
    return ok == true
end
-- 爆炸拆掉箱子：把箱子里的东西吐到世界上。
-- ★ 需求：箱子被 TNT / 火焰弹炸掉后必须掉落其中的物品。
-- 而 _MCF_world 侧取坐标（B.WorldFromCell）和生成掉落物（B.DropItem）
-- 都是"回调 _MCF"的跨模组 CallScript；爆炸钩子本身又是 _MCF 调过去的，
-- 二层嵌套调用拿不到返回值 → wx = nil → 每格被清空但一颗掉落物都没有，
-- 随后 ValidateChests 还会把残留数据静默删掉。
-- ★ 现在改走 Grid.ChestBreak.Drop：_MCF_world 只返回内容物字符串，
-- 坐标换算 + 掉落物生成都回到 _MCF 自己的脚本上下文里做（非嵌套）。
-- 详见 scripts/blocks/chest_break.lua 的文件头说明。
local function DropChestContents(col, row, seed)
    if type(Grid) ~= "table" or type(Grid.ChestBreak) ~= "table"
        or type(Grid.ChestBreak.Drop) ~= "function" then
        return 0
    end
    -- 爆炸路径只有权威端调本函数：传 localRoll=true，箱子掉落扇形走**本地**随机
    local ok, dropped = MCF_Invoke(Grid.ChestBreak.Drop, col, row, seed, true)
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
-- 延迟自动激活回调（需求：生存对抗里 TNT 放下不立即点燃，过 6 秒自动激活）。
-- ★ 与 MCF_ExplosionFuse 同理：必须是**全局具名函数**（ScheduleCall 按名回调，
-- 传闭包会直接报错），参数只能走可序列化字符串："col|row|ownerPid"。
function MCF_ExplosionAutoPrime(payload)
    local cs, rs, ps = tostring(payload):match("^([^|]*)|([^|]*)|([^|]*)$")
    local col = tonumber(cs)
    local row = tonumber(rs)
    if col == nil or row == nil then return false end
    -- 到点时方块还在（还是 TNT）才点燃；被挖掉 / 已被炸掉 → Prime 自己 no-op
    return E.Prime(col, row, tonumber(ps) or 0)
end
function E.Prime(col, row, ownerPid, fuseSeconds, soundEvent)
    local cfg = E.Cfg()
    if cfg.Enabled ~= true then return false end
    col = math.floor(tonumber(col) or 0)
    row = math.floor(tonumber(row) or 0)
    if not InRange(col, row) then return false end
    local def = Blocks.byId[Blocks.At(col, row)]
    if def == nil or def.name ~= "tnt" then return false end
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
    local okSelf, errSelf = pcall(Blocks.Remove, col, row, true, "explosion")
    Grid.Actions.shared = prevShared
    if not okSelf then error(errSelf) end
    -- 闪烁特效 + 引信（本机表现；引信时长各端一致）
    local x, y = nil, nil
    if type(GridGrid) == "table" and type(GridGrid.WorldFromCell) == "function" then
        local okW, wx, wy = MCF_Invoke(GridGrid.WorldFromCell, col, row)
        if okW then x, y = tonumber(wx), tonumber(wy) end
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
            local okP, rec = MCF_Invoke(PJ.CreateProjectile, "tnt_primed",
                x, y, 0, vyHop, tonumber(ownerPid) or 0, 0, frame)
            if okP and type(rec) == "table" then
-- 每颗自己的引信（打火石 = config Fuse；连锁 = 格子哈希短引信）：
-- def.life 只是 30s 上限兜底，这里按真实引信改帧数
                rec.lifeFrames = math.max(1, math.floor(fuse * 25 + 0.5))
                spawned = true
            end
        end
    end
-- ② 兜底：射弹系统没就绪（未装载 / 超上限）→ 旧路径：原地闪烁 + 定时引爆
    local blinkId = 0
    if spawned ~= true then
        blinkId = SpawnFx(SID.Join("effects/fx_tnt_blink.lua"), x, y)
        if type(ScheduleCall) == "function" and type(MCF_ExplosionFuse) == "function" then
            local payload = string.format("%.1f|%.1f|%s|%d|%d",
                x, y, "tnt", math.floor(tonumber(ownerPid) or 0), blinkId)
            MCF_Invoke(ScheduleCall, fuse, MCF_ExplosionFuse, payload)
        end
    end
    KBLog(string.format("PRIME cell=%d,%d fuse=%.2fs x=%.2f y=%.2f hop=%.1f path=%s",
        col, row, fuse, x, y, up * 2.2, spawned and "projectile" or "fallback"))
    -- 点燃 / 放置音效（config/sound.lua 的 C.Throwable.tnt.ignite / .place，空表 = 静默）
    -- 点燃一律走 "ignite"（引信嘶嘶声）；只有"只放不点"的路径才播 "place"。
    ThrowableSound("tnt", tostring(soundEvent or "ignite"), x, y)
    local key = tostring(col) .. ":" .. tostring(row)
    if blinkId ~= 0 then blinkIds[key] = blinkId end
    return true
end
-- 爆炸破坏：候选扫描 + 删除 —— **全端共同执行**的一段。
-- ★ 与 MCF_BlockAction（玩家挖掘 / 放置）同一条可靠通道：事件本身就是请求，
-- 全端在同一帧、对同一份权威方块表、从**同一个爆心格子**跑同一段扫描，
-- 所以"炸掉哪几格"各端必然一致，不需要任何后续消息。
-- 爆心格子由事件带来（不是各端自己算的），配置参数各端现场从同一份 config 推。
-- allowChain：是否在这一遍里 Prime 连锁 TNT。权威端的本机快路径传 false，
-- 让连锁引信只在共同事件里起算（各端起点同一帧）。
-- 返回：本遍实际删掉的格数
local function ApplyDestruct(col, row, power, radius, kind, ownerPid, isAuthority, allowChain)
    if col == nil or row == nil then return 0 end
-- ★ 风弹永不破坏方块(原版口径,config 里 BreaksBlocks = false 的硬兜底):
-- 即使上游配置漂移把破坏扫描放了进来,wind_charge 也直接跳过。
    if kind == "wind_charge" then return 0 end
    if not InRange(col, row) then return 0 end
    local cfg = E.Cfg()
    local params = cfg[kind == "fire_charge" and "FireCharge" or "TNT"]
    if type(params) ~= "table" then params = {} end
    if params.BreaksBlocks == false then return 0 end
    local rInt = math.floor(radius)
    local threshold = power * cfg.BreakThresholdPerPower
    local r2 = radius * radius
    local protectBeds = (E.CurrentMode() == "bedwars")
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
                            and not (protectBeds and BedwarsProtected(def)) then
-- 箱子取件（mcf_functions_take_chest）会把 data.mcfChests 里的内容清空并返回，
-- 所以各端都调等于重复取件 —— 只在权威端调（isAuthority 由事件里的 ownerPid 推出，
-- 全端判定一致），_MCF 侧再用 MCFItems.SpawnBroadcast 生成掉落物（key 幂等）。
                                if isAuthority and type(def.name) == "string" and def.name == "chest" then
                                    DropChestContents(c, r, string.format("boom_%d_%d", c, r))
                                end
                                local doDrop = true
                                if isAuthority then doDrop = ExplosionDropRoll(cfg.DropChance) end
                                if RemoveExploded(c, r, doDrop, isAuthority) then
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
-- 权威端"当场结算"快路径（保持"炸完方块当场没了"的手感）。
-- ★ 为什么不把这一步也交给共同事件：共同事件要经房主中继，世界改动会晚一个往返
-- 才落地 —— 对扔弹的人来说"炸了但方块还在、自己还被挡着"是明显回退。
-- 所以权威端本机立刻删（与旧实现一致），共同事件负责让**其余端**在同一帧、
-- 用同一个爆心格子做同一件事。事件回环到权威端时那些格已经空了，第二遍扫描
-- 什么也不做（不掉落、不再 Prime），天然幂等。
-- ★ allowChain=false：连锁 TNT 一律只在共同事件里 Prime。本机提前 Prime 会让
-- 各端的连锁引信起点差一个中继往返，连锁链条因此错开（引信是共享随机序列）。
-- 盲视 + 共同上下文 + pcall：与 ApplyDestruct 的其他调用点同一套约定。
function E.ApplyDestructLocal(col, row, kind, ownerPid, power, radius)
    local prevBlind = Blocks.SetPredictBlind(true)
    if type(Grid.Actions) ~= "table" then Grid.Actions = {} end
    local prevShared = Grid.Actions.shared
    Grid.Actions.shared = true
    local okD, resD = pcall(ApplyDestruct, col, row, power, radius, kind, ownerPid, true, false)
    Grid.Actions.shared = prevShared
    Blocks.SetPredictBlind(prevBlind)
    if not okD then
        KBLog("DESTRUCT FAIL local: " .. tostring(resD))
        error(resD)
    end
    KBLog(string.format("DESTRUCT LOCAL cell=%s,%s cells=%s",
        tostring(col), tostring(row), tostring(resD)))
    return resD
end
-- 爆炸破坏事件的载荷上限（SendScriptEvent 参数 128 字节硬限制，留出 %q 转义余量）
local DESTRUCT_MAX_BYTES = 120
-- 本机爆炸事件序号：只用于日志与去重键，不进 data（各端各自的计数器，互不影响）
local boomSerial = 0
-- 同一帧同一格的重复排队防护：格子键 -> 物理帧（同一颗 TNT 被两条路径同时引爆时只发一条）
local boomSentAt = {}
-- 已应用过的事件去重环（只本机）：键数组 + 平行帧数组，帧单调 → 从头剪枝
local boomDoneKeys = {}
local boomDoneFrames = {}
-- 当前共同物理帧（data.mcfFrame 由框架每帧写入；拿不到按 0）
local function BoomFrame()
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
-- 事件去重键：操作者编号 + 序号（权威端各自的序号空间互不干扰）
local function BoomKey(ownerPid, serial)
    return tostring(math.floor(tonumber(ownerPid) or 0)) .. ":"
        .. tostring(math.floor(tonumber(serial) or 0))
end
-- 去重环查询：命中 = 这条事件已经应用过（引擎重发 / 自收回环），直接忽略。
-- 掉落与箱子取件都不是幂等的，所以去重不能只靠"扫描不到可破坏方块"。
local function BoomSeen(key, frame)
    local i = 1
    while i <= #boomDoneFrames and frame - boomDoneFrames[i] > 250 do i = i + 1 end
    if i > 1 then
        local keys, frames = {}, {}
        local j
        for j = i, #boomDoneFrames do
            keys[#keys + 1] = boomDoneKeys[j]
            frames[#frames + 1] = boomDoneFrames[j]
        end
        boomDoneKeys, boomDoneFrames = keys, frames
    end
    local j
    for j = 1, #boomDoneKeys do
        if boomDoneKeys[j] == key then return true end
    end
    return false
end
-- 登记一条已应用的事件（去重窗口 250 帧 = 10 秒，足够覆盖引擎重发与回环）
local function BoomRemember(key, frame)
    boomDoneKeys[#boomDoneKeys + 1] = key
    boomDoneFrames[#boomDoneFrames + 1] = frame
end
-- 权威端：一次爆炸只发**一条**共同事件。
-- payload = "serial|ownerPid|col|row|kind"，kind = "tnt" / "fire_charge"
-- 走框架发件箱（Grid.Api.SendEventLater）：SendScriptEvent 在别的模组
-- CallScript 进来的帧里会被引擎静默丢弃，发件箱由框架自己的物理帧排空 ——
-- 与玩家挖掘 / 放置完全同一条路。
function E.QueueDestruct(col, row, ownerPid, kind)
    if type(SendScriptEvent) ~= "function" then return false end
    local frame = BoomFrame()
    local cellKey = tostring(math.floor(col)) .. ":" .. tostring(math.floor(row))
    if boomSentAt[cellKey] == frame then return false end
    boomSerial = boomSerial + 1
    local payload = tostring(boomSerial) .. "|"
        .. tostring(math.floor(tonumber(ownerPid) or 0)) .. "|"
        .. tostring(Blocks.viewDim or 0) .. "|"
        .. tostring(math.floor(col)) .. "|" .. tostring(math.floor(row)) .. "|"
        .. ((kind == "fire_charge") and "fire_charge" or "tnt")
    if #payload > DESTRUCT_MAX_BYTES then
        KBLog("DESTRUCT FAIL payload too long len=" .. tostring(#payload))
        return false
    end
    boomSentAt[cellKey] = frame
    Grid.Api.SendEventLater("MCF_ExplosionDestruct", payload, MCF_Target("_mcf"))
    KBLog(string.format("DESTRUCT SEND serial=%d cell=%d,%d kind=%s",
        boomSerial, math.floor(col), math.floor(row), tostring(kind)))
    return true
end
-- 共同事件入口（根 script.lua 的 MCF_ExplosionDestruct 转进来）：
-- params = "serial|ownerPid|dim|col|row|kind"
-- 全端同帧执行：盲视读权威方块表 + 共同上下文写 data.mcfBlockEdits，
-- 掉落 / 箱子取件仍只在权威端。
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
    if serial == nil or ownerPid == nil or col == nil or row == nil then return false end
    col, row = math.floor(col), math.floor(row)
    local cfg = E.Cfg()
    if cfg.Enabled ~= true then return false end
-- ★ 风弹的共同破坏事件直接吞掉(风弹永不破坏方块,原版口径)。
-- 之前这里把未知弹种归一成 "tnt",配置漂移时风弹会按 TNT 的 power=4 炸方块
-- (实测日志:DESTRUCT APPLY kind=tnt cells=10)。现在按弹种硬兜底。
    if kindS == "wind_charge" then
        local frame0 = BoomFrame()
        local key0 = BoomKey(ownerPid, serial)
        if BoomSeen(key0, frame0) ~= true then BoomRemember(key0, frame0) end
        KBLog("DESTRUCT skip wind_charge " .. key0)
        return true
    end
    local kind = (kindS == "fire_charge") and "fire_charge" or "tnt"
    local frame = BoomFrame()
    local key = BoomKey(ownerPid, serial)
    if BoomSeen(key, frame) then
        KBLog("DESTRUCT skip duplicate " .. key)
        return true
    end
    BoomRemember(key, frame)
    local params2 = cfg[kind == "fire_charge" and "FireCharge" or "TNT"]
    if type(params2) ~= "table" then params2 = {} end
    local power = Num(params2.Power, kind == "tnt" and 4 or 1, 0.5, 16)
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
            return ApplyDestruct(col, row, power, radius, kind, ownerPid, isAuthority, true)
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
    -- 延迟自动激活：定时器到点再走 Prime（点燃音效 + 闪烁 + 引信 + 物理）
    local delay = E.PlaceFuseSeconds()
    if delay > 0 and type(ScheduleCall) == "function"
        and type(MCF_ExplosionAutoPrime) == "function" then
        local payload = string.format("%d|%d|%d",
            math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0),
            math.floor(tonumber(ownerPid) or 0))
        MCF_Invoke(ScheduleCall, delay, MCF_ExplosionAutoPrime, payload)
        return true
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
    local kind = (opts.kind == "fire_charge") and "fire_charge"
        or (opts.kind == "wind_charge") and "wind_charge" or "tnt"
-- ★ 配置键名是 FireCharge / WindCharge / TNT（大写开头），kind 是小写 —— 直取 cfg[kind] 会
-- 拿到 nil（火焰弹命中当场崩、特效伤害全无）。这里做一次键名映射。
    local params = cfg[kind == "fire_charge" and "FireCharge"
        or kind == "wind_charge" and "WindCharge" or "TNT"]
    if type(params) ~= "table" then params = {} end
    local power = Num(params.Power, kind == "tnt" and 4 or 1, 0.5, 16)
    local maxDamage = Num(params.MaxDamage, kind == "tnt" and 30 or 4, 0, 1000)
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
    -- 2) 世界结算（方块破坏）：
    -- · 权威端本机当场删一遍（保持"炸完当场没"的手感，见 ApplyDestructLocal）；
    -- · 权威端同时发出**一条**共同事件，其余端在同一帧、用同一个爆心格子做同一件事
    -- （见 ApplyDestruct / OnDestructShared）。旧实现是逐格广播 MCF_BlockSet ——
    -- 那条通道没有 ACK、没有发送端重试、没有对账，丢一条就是一块永久幽灵方块。
    -- · 连锁 TNT 只在共同事件里 Prime（各端引信起点同一帧）。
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
    if breaksBlocks and kind ~= "wind_charge" and cc ~= nil and InRange(cc, cr) then
        if isAuthority then
-- 先发事件、再本机结算：万一本机这一遍抛错（方块表异常 / 注册器钩子报错），
-- 事件已经出去了，回环到本机时会把这一遍没做完的删除补上，世界仍然收敛。
-- 反过来（先结算后发）一旦结算抛错，事件根本发不出去，其余端就永远收不到。
            E.QueueDestruct(cc, cr, opts.ownerPid, kind)
            E.ApplyDestructLocal(cc, cr, kind, opts.ownerPid, power, radius)
        end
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
                            end
                            if sender ~= nil then
                                MCF_Invoke(sender, pid, dmg, hitSource, frame, kbText)
                            else
                                KBLog("  p" .. tostring(pid) .. " NO SENDER, hit dropped")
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
