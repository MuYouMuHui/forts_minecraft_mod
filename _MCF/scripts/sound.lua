-- scripts/sound.lua —— MCF 音效系统核心
Grid.Sound = Grid.Sound or {}
local S = Grid.Sound
local Conf = Grid.SoundConfig or {}
local Settings = Conf.Settings or {}
local BlockConf = (Blocks and Blocks.config) or {}
local GridGrid = Grid.Grid
-- 内部状态
local states = {}       -- pid -> { lastSeen, lastStepAt, lastJumpAt, lastLandAt, wasMoving, ... }
local oneShotAt = {}    -- "kind:pid" -> 上次播放时间（秒）
-- 事件先进队列，由本模块自己的 Update 帧统一消费：
-- MCF_CallScript 是在别人的帧里执行的，SpawnEffect 尽量放在本脚本自己的物理帧里做，
-- 顺带把同一帧的多条事件压缩成一次处理。
local pending = {}
local PENDING_LIMIT = 512
local clock = 0         -- 本机累计时间（由 Update 按物理帧推进）
local lastFrame = nil
local frameCounter = 0
local subscribed = false
local subRetryAt = 0
-- 配置表里的静默占位：不加载任何音频文件，PickPath 视作“没有路径”
local SILENT_PATH = "NULL"
-- 本机随机（项目规则：不允许用哈希/LCG 获取随机数，随机值必须来自 API 文档内的
-- 随机函数）。音频是纯本机表现：用引擎**本地**随机 GetRandomFloatLocal，
-- 不进共享确定性流，各端抽各自的值也不会分叉。
local function Rand()
    if type(GetRandomFloatLocal) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            return v
        end
    end
    return 0.5
end
local function Num(value)
    local n = tonumber(value)
    if n == nil or n ~= n then return nil end
    return n
end
-- 一格的世界尺寸：人物的 x/y、SpawnEffect 位置都是世界坐标，
-- 配置里的“格”单位（ChestHeight）要乘这个数才是世界单位。
local function Unit()
    if GridGrid ~= nil then
        local size = Num(GridGrid.cellSize)
        if size ~= nil and size > 0 then return size end
    end
    return 128
end
-- 播放位置：优先用引擎的 Vec3；拿不到就退回 { x, y, z } 表
local function MakePos(x, y, z)
    if type(Vec3) == "function" then
        local ok, pos = pcall(Vec3, x, y, z)
        if ok and pos ~= nil then return pos end
    end
    return { x = x, y = y, z = z }
end
-- 从配置项里随机挑一条路径
-- 支持：字符串 / 字符串数组 / { paths = 数组 }
local function PickPath(entry)
    if type(entry) == "string" then
        if entry ~= "" and entry ~= SILENT_PATH then return entry end
        return nil
    end
    if type(entry) ~= "table" then return nil end
    local list = entry
    if type(entry.paths) == "table" then list = entry.paths end
    local count = #list
    if count <= 0 then return nil end
    local index = 1 + math.floor(Rand() * count)
    if index < 1 then index = 1 end
    if index > count then index = count end
    local path = list[index]
    if type(path) == "string" and path ~= "" and path ~= SILENT_PATH then
        return path
    end
    -- 稀疏数组兜底（同时跳过静默占位）
    local i
    for i = 1, count do
        local item = list[i]
        if type(item) == "string" and item ~= "" and item ~= SILENT_PATH then
            return item
        end
    end
    return nil
end
-- 对外时间（秒）：只在本模块 Update 里推进，保证事件与计时的先后稳定
function S.Clock()
    return clock
end
-- 播放
-- 在指定世界坐标播一条音效（entry 是配置项，可以是字符串或数组）
-- ★★★ 开发铁律：本函数是【全模组唯一发声点】★★★
-- 所有音效一律经这里 → SpawnEffect(路径, 世界坐标) 播放，禁止任何代码
-- 直接调 SpawnEffect / SpawnEffectEx / StartStream / StartMusic 发声。
-- 汇入方一览：
-- · 方块 S.Block / S.BlockAt / S.BlockEdit（挖掘/破坏/放置/桶/浇灭）
-- · 人物 HandleMotion（脚步/落地/进出水/坠落进水）、HandleOneShot
-- （攻击/受伤/盾挡/进食/打嗝/on_fire/fire_out、弩 crossbow_*、长矛 spear_*）
-- · 弓 S.PlayBow / S.BowStage
-- · 环境 PlayLava（岩浆迸裂，经 Fluid.RandomLavaCell 取位）
-- · 外部 mcf_sound_play（02_world_api 根全局）、Blocks.Sound.PlayAt（旧兼容层）
-- 新增音效三步：config/sound.lua 加条目 → 产生事件的代码发事件
-- （SoundEvents.Fx/Point）或调 Grid.Sound.* → 本函数统一播放。
-- （SpawnEffectEx 在 combat_fx / ranged / rig 里只用于视觉特效，不发声。）
function S.PlayAt(entry, x, y, z)
    if Settings.Enabled == false then return false end
    if type(SpawnEffect) ~= "function" then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    local path = PickPath(entry)
    if path == nil then return false end
    local depth = Num(z) or Num(Settings.Z) or 0
    local ok, effectId = MCF_Invoke(SpawnEffect, path, MakePos(x, y, depth))
    if not ok then return false end
    if Settings.Debug == true and type(Log) == "function" then
        MCF_Invoke(Log, string.format("[MCF.Sound] %s @ %.1f,%.1f", path, x, y))
    end
    return effectId ~= nil and effectId ~= 0
end
-- 可投掷物品音效（末影珍珠 / 火焰弹 / TNT）
-- 用法：S.Throwable("tnt", "ignite", x, y)。条目在 config/sound.lua 的
-- C.Throwable，空表 / 未配置 = 静默。与爆炸音效同一条 S.PlayAt 通路。
-- 已接线的调用点：
-- throw scripts/throwables.lua 出手成功
-- hit scripts/explosion.lua 火焰弹命中（E.Explode 里按 kind 选）
-- scripts/throwables.lua 末影珍珠命中落点
-- place scripts/explosion.lua E.OnPlacedShared（TNT 放下）
-- destroy scripts/explosion.lua block.break 钩子（TNT 被挖）
-- ignite scripts/explosion.lua E.Prime（点燃）
function S.Throwable(item, event, x, y)
    local section = Conf.Throwable
    if type(section) ~= "table" then return false end
    local entry = section[item]
    if type(entry) ~= "table" then return false end
    entry = entry[event]
    if entry == nil then return false end
    return S.PlayAt(entry, x, y)
end
-- 床被破坏音效（起床战争拆床）：C.Bed.break_，空表 / 未配置 = 静默。
-- 调用点：mode/bedwars.lua 的 BW.OnBedRemoved（由 blocks/bed.lua 的
-- OnCellRemoved 在整张床拆完后通知，两格一起没，只播一遍）。
function S.BedBreak(x, y)
    local section = Conf.Bed
    if type(section) ~= "table" then return false end
    return S.PlayAt(section.break_, x, y)
end
-- 箱子打开音效：kind = "normal"（普通箱子）/ "ender"（末影箱）。
-- C.World 里两张表目前都是空的（bank 无对应事件）= 静默，填路径即生效。
-- 关闭音效不配，这里也就没有开关面板音效的接口。
function S.ChestOpen(kind, col, row)
    local world = Conf.World
    if type(world) ~= "table" then return false end
    local entry = (kind == "ender") and world.enderChestOpen or world.chestOpen
    if type(entry) ~= "table" or #entry == 0 then return false end
    local nn = Num(col)
    local rr = Num(row)
    if nn == nil or rr == nil then return false end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then return false end
    local x, y = GridGrid.WorldFromCell(nn, rr)
    if x == nil or y == nil then return false end
-- 抬高到人耳高度再播：贴在方块中心会闷在方块里（与方块音效同一档）
    return S.PlayAt(entry, x, y + Unit() * (Num(Settings.ChestHeight) or 0.5))
end
-- 方块 -> 音效类型（先定义表，再用哈希表登记 id）
local function TypeOfDef(def)
    local defaultType = Conf.DefaultType or "generic"
    if type(def) ~= "table" then return defaultType end
    local tables = Conf.Tables or {}
    -- 1) 显式登记：按键 = 方块注册名
    local byName = Conf.BlockTypes and def.name and Conf.BlockTypes[def.name] or nil
    if type(byName) == "string" and type(tables[byName]) == "table" then return byName end
    -- 2) 草方块组：category = grass / sapling 或注册时标了 grass 的全部复用 grass 表
    local category = def.category
    if def.grass == true or category == "grass" or category == "sapling" then
        if type(tables.grass) == "table" then return "grass" end
    end
    if category == "planks" or category == "log" then return "wood" end
    if category == "leaves" then return "leaves" end
    if category == "ore" then return "ore" end
    if category == "metal" then return "metal" end
    if category == "soil" then return "dirt" end
    if category == "rock" then
        if def.material == "deepslate" then return "deepslate" end
        return "stone"
    end
    -- 3) material 映射（深板岩优先于通用 rock）
    local byMaterial = Conf.MaterialTypes and Conf.MaterialTypes[def.material] or nil
    if type(byMaterial) == "string" and type(tables[byMaterial]) == "table" then return byMaterial end
    -- 4) category 映射
    local byCategory = Conf.CategoryTypes and category and Conf.CategoryTypes[category] or nil
    if type(byCategory) == "string" and type(tables[byCategory]) == "table" then return byCategory end
    return defaultType
end
-- 重建 id -> 类型 的哈希表（方块注册表变化后第一次查表会自动重建）
function S.RebuildTypes()
    local map = {}
    local count = 0
    local byId = (Blocks and Blocks.byId) or {}
    local id, def
    for id, def in pairs(byId) do
        if type(id) == "number" then
            map[id] = TypeOfDef(def)
            count = count + 1
        end
    end
    Conf.TypeById = map
    Conf.TypeCount = count
    return count
end
-- 查一个方块 id 的音效类型（懒解析：后来注册的方块第一次事件时补进表）
function S.TypeOf(id)
    id = Num(id)
    if id == nil or id <= 0 then return Conf.DefaultType or "generic" end
    local map = Conf.TypeById
    if type(map) ~= "table" then
        S.RebuildTypes()
        map = Conf.TypeById
    end
    local found = map[id]
    if found ~= nil then return found end
    local def = nil
    if Blocks ~= nil and type(Blocks.Get) == "function" then
        local ok, got = MCF_Invoke(Blocks.Get, id)
        if ok then def = got end
    end
    if type(def) == "table" then
        found = TypeOfDef(def)
    else
        found = Conf.DefaultType or "generic"
    end
    map[id] = found
    return found
end
-- 外部登记：把某个方块 id 直接归到某个类型（不写进配置也能用）
function S.RegisterType(blockId, typeName)
    local id = Num(blockId)
    if id == nil or id <= 0 then return false end
    if type(typeName) ~= "string" or type((Conf.Tables or {})[typeName]) ~= "table" then
        return false
    end
    if type(Conf.TypeById) ~= "table" then S.RebuildTypes() end
    Conf.TypeById[id] = typeName
    return true
end
-- 外部登记（按方块名）：把一组草方块这种名字登记到同一类型
function S.RegisterTypeByName(blockName, typeName)
    if Blocks == nil or type(Blocks.IdOf) ~= "function" then return false end
    local ok, id = MCF_Invoke(Blocks.IdOf, blockName)
    if not ok or id == nil or id == 0 then return false end
    return S.RegisterType(id, typeName)
end
-- 方块音效：类型表 + 旧注册表兼容
-- 解析一个方块某个时机的播放项
-- 优先级：全局 SoundEffect 调试覆盖 > 类型播放表 > 方块自定义 mineSound/breakSound
-- > 旧 MaterialSounds 分组
function S.PathForBlock(id, kind)
    id = Num(id)
    if id == nil or id <= 0 then return nil end
    local override = BlockConf.SoundEffect
    if type(override) == "string" and override ~= "" then return override end
    local def = nil
    if Blocks ~= nil and type(Blocks.Get) == "function" then
        local ok, got = MCF_Invoke(Blocks.Get, id)
        if ok then def = got end
    end
    local typeName = S.TypeOf(id)
    local tableForType = (Conf.Tables or {})[typeName]
    local entry = tableForType and tableForType[kind] or nil
    if type(entry) == "table" and #entry == 0 then entry = nil end
    -- 类型表没配这个时机时，退到 generic 类型表（“所有方块的通用音”）
    if entry == nil and typeName ~= "generic" then
        local generic = (Conf.Tables or {}).generic
        entry = generic and generic[kind] or nil
        if type(entry) == "table" and #entry == 0 then entry = nil end
    end
    if entry ~= nil then return entry, typeName end
    -- 旧字段兼容：方块注册时的单块覆盖
    if type(def) == "table" then
        local custom = nil
        if kind == "break" then
            custom = def.breakSound
        elseif kind == "mine" then
            custom = def.mineSound
        end
        if type(custom) == "string" and custom ~= "" then return custom, typeName end
    end
    return nil, typeName
end
-- 按方块 id + 格子坐标播放一次方块音效
function S.Block(kind, id, col, row)
    if Settings.Enabled == false then return false end
    id = Num(id)
    if id == nil or id <= 0 then return false end
    local entry = S.PathForBlock(id, kind)
    if entry == nil then return false end
    col, row = Num(col), Num(row)
    if col == nil or row == nil then return false end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then return false end
    local x, y = GridGrid.WorldFromCell(col, row)
    if x == nil or y == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 按格子坐标查方块再播（供外部快捷调用）
function S.BlockAt(kind, col, row)
    if Blocks == nil or type(Blocks.At) ~= "function" then return false end
    local id = Blocks.At(col, row)
    return S.Block(kind, id, col, row)
end
-- 人物脚底那一格的方块 id（up = +1/-1，决定“下方”往哪边找）
local function BlockBelow(x, y, up)
    if GridGrid == nil or type(GridGrid.CellFromWorld) ~= "function" then return nil end
    local unit = Num(GridGrid.cellSize) or 128
    local probe = math.max(1, unit * 0.12)
    local col, row = GridGrid.CellFromWorld(x, y - up * probe)
    if col == nil then
        col, row = GridGrid.CellFromWorld(x, y)
    end
    if col == nil then return nil end
    local id = 0
    if Blocks ~= nil and type(Blocks.At) == "function" then
        id = Blocks.At(col, row) or 0
    end
    return id, col, row
end
-- 脚底音效：行走 / 着陆按“脚下方块类型”取表，取不到再用 C.Player 的兜底
function S.Foot(kind, x, y, up)
    local id = BlockBelow(x, y, up)
    local entry = nil
    if id ~= nil and id ~= 0 then
        local typeName = S.TypeOf(id)
        local tableForType = (Conf.Tables or {})[typeName]
        entry = tableForType and tableForType[kind] or nil
        if type(entry) == "table" and #entry == 0 then entry = nil end
        -- 该类型没配脚步/落地时，先退 generic 类型表，再退 C.Player 的全局兜底
        if entry == nil and typeName ~= "generic" then
            local generic = (Conf.Tables or {}).generic
            entry = generic and generic[kind] or nil
            if type(entry) == "table" and #entry == 0 then entry = nil end
        end
    end
    if entry == nil and Conf.Player ~= nil then
        entry = Conf.Player[kind]
        if type(entry) == "table" and #entry == 0 then entry = nil end
    end
    if entry == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 分工：
-- · 其它脚本（scripts/player/vitals/07_ranged.lua、scripts/ranged/06_damage.lua）
-- 只负责"把发生了什么"用 MCF_CallScript 报过来，**不再自己算路径、不再自己播**；
-- · 走哪个 FMOD 事件、从哪个高度发、冷却多长、哪一档没配就退回哪一档，
-- 全部是本文件 + config/sound.lua 的 C.Ranged 决定。
-- 入口两个：
-- 1) S.OnBowEvent(payload) —— 直接调用（同进程/调试）；
-- 2) 全局 mcf_sound_bow(args) —— 跨脚本经 MCF_CallScript 调用
-- （见 script/02_world_api.lua 的注册；本文件末尾会就地补一个，防装载顺序）。
-- 事件种类（kind）：
-- draw 开始拉弓 full 拉满
-- fire 放箭 noarrow 没有箭（空弦/无弹药）
-- hit_entity 命中玩家/生物 hit_terrain 命中地形/方块
-- 也接受同义别名：pull→draw、shoot/release→fire、empty/ammo/no_ammo→noarrow、
-- hit_player/hit_player_arrow→hit_entity、stuck→hit_terrain。
-- 报上来的字段（全部可选，缺了就用兜底）：
-- { kind=, pid=, x=, y=, up=, charge=0..1, stage=0..3, speed=格/秒,
-- crit=bool, target="player"/"terrain", path=显式路径(仅调试用) }
local BOW_KIND_ALIAS = {
    pull = "draw", drawstart = "draw", start = "draw",
    fulldraw = "full", full_draw = "full", ready = "full",
    shoot = "fire", release = "fire", shot = "fire",
    empty = "noarrow", ammo = "noarrow", no_ammo = "noarrow",
    outofarrows = "noarrow", no_arrow = "noarrow",
    hit_player = "hit_entity", hitplayer = "hit_entity",
    hit_mob = "hit_entity", hitentity = "hit_entity",
    stuck = "hit_terrain", hitterrain = "hit_terrain", hit_block = "hit_terrain",
    hitblock = "hit_terrain",
}
-- 弓音效的冷却键（Settings 里没配就落回这里的默认值，秒）
local BOW_COOLDOWN = {
    draw = "BowDrawCooldown",
    full = "BowFullCooldown",
    fire = "BowFireCooldown",
    noarrow = "BowNoArrowCooldown",
    hit_entity = "BowHitCooldown",
    hit_terrain = "BowHitCooldown",
}
local BOW_COOLDOWN_DEFAULT = {
    BowDrawCooldown = 0.08,
    BowFullCooldown = 0.15,
    BowFireCooldown = 0.05,
    BowNoArrowCooldown = 0.30,
    BowHitCooldown = 0.03,
}
-- 弓音效状态：pid -> { lastDrawAt, lastFullAt, lastFireAt, fullPlayed, lastStage }
local bowStates = {}
local bowOneShotAt = {}   -- "kind:pid" -> 上次播放时间（秒）
local BOW_PENDING_LIMIT = 256
-- 弓事件同样先进队列，在本模块自己的 Update 帧里播（和人物事件同一条纪律）
local bowPending = {}
local function BowConf()
    return Conf.Ranged or {}
end
-- 弓音效默认表：真的什么都没配时用它，保证"射箭一定有声音"
local BOW_DEFAULT_EVENTS = {
    draw = nil,                                   -- 库里没有拉弓声：默认静默
    full = nil,                                   -- 同上
    fire = { "Minecraft/Sounds/bow/Bow_shoot" },
    noarrow = { "Minecraft/Sounds/player/attack/Weak" },
    hit_entity = { "Minecraft/Sounds/bow/Succesfull_Hit" },
    hit_terrain = nil,                            -- 默认交给方块撞击表（ResolveBow 里按格查）
}
-- 拉弓音效的"按阶段挑路径"表：C.Ranged.drawStages[stage] 优先于 C.Ranged.draw
local function BowStageEntry(kind, stage)
    local r = BowConf()
    if kind ~= "draw" then return nil end
    local stages = r.drawStages
    if type(stages) ~= "table" then return nil end
    local s = Num(stage)
    if s == nil then return nil end
    s = math.floor(s)
    local entry = stages[s]
    if type(entry) == "table" and #entry == 0 then return nil end
    return entry
end
-- 解析一次弓事件该播哪条路径
-- 顺序：事件里显式 path（调试用）> 按阶段挑（drawStages）> C.Ranged[kind]
-- > 默认表 BOW_DEFAULT_EVENTS[kind] > hit_terrain 退回脚下方块撞击声
function S.ResolveBow(kind, e)
    if type(kind) ~= "string" or kind == "" then return nil end
    if type(e) == "table" then
        local explicit = e.path
        if type(explicit) == "string" and explicit ~= "" then return explicit end
        if type(explicit) == "table" and PickPath(explicit) ~= nil then return explicit end
    end
    local staged = BowStageEntry(kind, (type(e) == "table") and e.stage or nil)
    if PickPath(staged) ~= nil then return staged end
    local r = BowConf()
    local entry = r[kind]
    if PickPath(entry) ~= nil then return entry end
    -- hit_terrain 的兜底：命中点脚下方块类型的 break 撞击声（草/石/木各不相同）
    if kind == "hit_terrain" and type(e) == "table" then
        local col, row = Num(e.col), Num(e.row)
        if col ~= nil and row ~= nil and Blocks ~= nil and type(Blocks.At) == "function" then
            local id = Blocks.At(col, row)
            if id ~= nil and id ~= 0 then
                local blockEntry = S.PathForBlock(id, "break")
                if PickPath(blockEntry) ~= nil then return blockEntry end
            end
        end
    end
    return BOW_DEFAULT_EVENTS[kind]
end
local function BowState(pid)
    local st = bowStates[pid]
    if type(st) ~= "table" then
        st = { lastDrawAt = -1000, lastFullAt = -1000, lastFireAt = -1000, fullPlayed = false }
        bowStates[pid] = st
    end
    return st
end
-- 弓音效从胸口/举弓高度发出（不像脚步那样贴地）
local function BowLift(kind, e)
    local r = BowConf()
    local h = Num(r.height)
    if h == nil then h = Num(Settings.ChestHeight) or 0.9 end
    if kind == "hit_entity" or kind == "hit_terrain" then
        local hh = Num(r.hitHeight)
        if hh ~= nil then h = hh end
    end
    return h * Unit()
end
local function BowCooldownOf(kind)
    local key = BOW_COOLDOWN[kind]
    if key == nil then return 0.05 end
    local v = Num(Settings[key])
    if v == nil then v = BOW_COOLDOWN_DEFAULT[key] end
    if v == nil then v = 0.05 end
    return v
end
-- 弩音效：kind = load_start / load_middle / load_end / shoot / hit
-- 配置在 config/sound.lua 的 C.Crossbow；空表 = 静音，enabled = false = 全关。
local CB_COOLDOWN = {
    load_start = "CrossbowLoadCooldown",
    load_middle = "CrossbowLoadCooldown",
    load_end = "CrossbowLoadCooldown",
    shoot = "CrossbowShootCooldown",
    hit = "CrossbowHitCooldown",
}
local cbOneShotAt = {}
local function CrossbowConf()
    return Conf.Crossbow or {}
end
local function PlayCrossbow(kind, pid, x, y, up)
    if Settings.Enabled == false then return false end
    local c = CrossbowConf()
    if c.enabled == false then return false end
    local entry = c[kind]
    if PickPath(entry) == nil then return false end
    local now = clock
    local key = "cb:" .. tostring(kind) .. ":" .. tostring(pid or 0)
    local cdKey = CB_COOLDOWN[kind]
    local cd = (cdKey ~= nil and Num(Settings[cdKey])) or 0.08
    local last = cbOneShotAt[key]
    if last ~= nil and now - last < cd then return false end
    cbOneShotAt[key] = now
    local h = Num(kind == "hit" and c.hitHeight or c.height)
    if h == nil then h = Num(Settings.ChestHeight) or 0.9 end
    return S.PlayAt(entry, x, y + (up or 1) * h * Unit(), Settings.Z)
end
-- 长矛音效：kind = use / attack / hit / miss
-- 配置在 config/sound.lua 的 C.Spear；空表 = 静音，enabled = false = 全关。
-- 事件带 item（手持物品名），经 materialClass 映射到 classes[类] 覆盖表
-- （木矛走 wood），没映射 / 没配的时机退回默认组。
local SP_COOLDOWN = {
    use = "SpearUseCooldown",
    attack = "SpearAttackCooldown",
    hit = "SpearHitCooldown",
    miss = "SpearMissCooldown",
}
local spearOneShotAt = {}
local function SpearConf()
    return Conf.Spear or {}
end
local function PlaySpear(kind, pid, x, y, up, item)
    if Settings.Enabled == false then return false end
    local c = SpearConf()
    if c.enabled == false then return false end
    local entry = nil
    local cls = (type(item) == "string" and type(c.materialClass) == "table")
        and c.materialClass[item] or nil
    if type(cls) == "string" and type(c.classes) == "table"
        and type(c.classes[cls]) == "table" then
        entry = c.classes[cls][kind]
    end
    if PickPath(entry) == nil then entry = c[kind] end
    if PickPath(entry) == nil then return false end
    local now = clock
    local key = "sp:" .. tostring(kind) .. ":" .. tostring(pid or 0)
    local cdKey = SP_COOLDOWN[kind]
    local cd = (cdKey ~= nil and Num(Settings[cdKey])) or 0.08
    local last = spearOneShotAt[key]
    if last ~= nil and now - last < cd then return false end
    spearOneShotAt[key] = now
    local h = Num(c.height)
    if h == nil then h = Num(Settings.ChestHeight) or 0.9 end
    return S.PlayAt(entry, x, y + (up or 1) * h * Unit(), Settings.Z)
end
-- 重锤击中音效：kind = ground / ground_heavy / air
-- 配置在 config/sound.lua 的 C.Mace；空表 = 静音，enabled = false = 全关。
-- 事件由 04_combat.lua 的重击命中结算发出（mace_ground / mace_ground_heavy /
-- mace_air），经 combat_fx 的 KIND_CODE 复刻到各端后进这里。
local MACE_COOLDOWN = {
    ground = "MaceHitCooldown",
    ground_heavy = "MaceHitCooldown",
    air = "MaceHitCooldown",
}
local maceOneShotAt = {}
local function MaceConf()
    return Conf.Mace or {}
end
local function PlayMace(kind, pid, x, y, up)
    if Settings.Enabled == false then return false end
    local c = MaceConf()
    if c.enabled == false then return false end
    local entry = c[kind]
    if PickPath(entry) == nil then return false end
    local now = clock
    local key = "mc:" .. tostring(kind) .. ":" .. tostring(pid or 0)
    local cdKey = MACE_COOLDOWN[kind]
    local cd = (cdKey ~= nil and Num(Settings[cdKey])) or 0.05
    local last = maceOneShotAt[key]
    if last ~= nil and now - last < cd then return false end
    maceOneShotAt[key] = now
    local h = Num(c.height)
    if h == nil then h = Num(Settings.ChestHeight) or 0.9 end
    return S.PlayAt(entry, x, y + (up or 1) * h * Unit(), Settings.Z)
end
-- 真正播放一条弓音效（一次性事件）。返回是否播成功。
function S.PlayBow(kind, pid, x, y, up, stage, e)
    if Settings.Enabled == false then return false end
    local entry = S.ResolveBow(kind, e or { stage = stage })
    if PickPath(entry) == nil then return false end
    local now = clock
    local key = kind .. ":" .. tostring(pid or 0)
    local last = bowOneShotAt[key]
    if last ~= nil and now - last < BowCooldownOf(kind) then return false end
    bowOneShotAt[key] = now
    local lift = BowLift(kind, e)
    return S.PlayAt(entry, x, y + up * lift, Settings.Z)
end
-- 拉弓阶段音：按 stage 变化触发（stage 0→1→2→3），同一阶段重复上报不重复播。
function S.BowStage(pid, x, y, up, stage)
    local st = BowState(pid)
    local s = math.floor(Num(stage) or 0)
    local prev = st.lastStage
    st.lastStage = s
-- 阶段没变：不播（这条判断就是弓阶段音的节流，本身不需要再配冷却）
    if s == prev and s > 0 then return 0 end
-- 收到 stage<=0 = 收弓/放完：只复位"拉满已播"标记，等下一轮重新来过
    if s <= 0 then
        st.fullPlayed = false
        return 0
    end
    local played = 0
    if S.PlayBow("draw", pid, x, y, up, s, { stage = s }) then played = played + 1 end
    -- 拉满（stage 到顶）= full 一次，去重靠 st.fullPlayed
    local r = BowConf()
    local fullStage = math.floor(Num(r.fullStage) or 3)
    if s >= fullStage and st.fullPlayed ~= true then
        st.fullPlayed = true
        if S.PlayBow("full", pid, x, y, up, s, { stage = s }) then played = played + 1 end
    end
    return played
end
-- 一次性弓事件（draw / fire / noarrow / full 的显式上报）
local function HandleBowOneShot(e)
    local kind = tostring(e.kind or "")
    local alias = BOW_KIND_ALIAS[kind]
    if alias ~= nil then kind = alias end
    local pid = Num(e.pid) or 0
    -- "drawstage" / "stage"：只推进阶段，不当作普通一次性音效
    if kind == "stage" or kind == "drawstage" then
        local x, y = Num(e.x), Num(e.y)
        if x == nil or y == nil then
            -- 没给坐标就按 pid 找一次（人物事件源那边有 Locate 的同款逻辑）
            return false
        end
        return S.BowStage(pid, x, y, Num(e.up) or 1, e.stage) > 0
    end
    if kind ~= "draw" and kind ~= "full" and kind ~= "fire" and kind ~= "noarrow"
        and kind ~= "hit_entity" and kind ~= "hit_terrain" then
        return false
    end
    local x, y = Num(e.x), Num(e.y)
    if x == nil or y == nil then return false end
    local up = Num(e.up) or 1
    if up ~= 1 and up ~= -1 then up = 1 end
    local st = BowState(pid)
    if kind == "draw" then
        st.fullPlayed = false
        st.lastStage = 0
        return S.PlayBow("draw", pid, x, y, up, e.stage, e)
    elseif kind == "full" then
        if st.fullPlayed == true then return false end
        st.fullPlayed = true
        return S.PlayBow("full", pid, x, y, up, e.stage, e)
    elseif kind == "fire" then
        st.fullPlayed = false
        st.lastStage = 0
        return S.PlayBow("fire", pid, x, y, up, e.stage, e)
    end
    return S.PlayBow(kind, pid, x, y, up, e.stage, e)
end
-- 弓音效总入口（直接调用版）
-- payload = 单个事件表 / 事件数组 / { events = { ... }, frame = n }
function S.OnBowEvent(payload)
    if Settings.Enabled == false then return 0 end
    local list = nil
    if type(payload) == "table" then
        if type(payload.events) == "table" then
            list = payload.events
        elseif payload.kind ~= nil then
            list = { payload }
        elseif #payload > 0 then
            list = payload
        end
    end
    if type(list) ~= "table" then return 0 end
    local queued = 0
    local limit = #list
    if limit > 32 then limit = 32 end
    local i
    for i = 1, limit do
        local e = list[i]
        if type(e) == "table" then
            if #bowPending >= BOW_PENDING_LIMIT then break end
            bowPending[#bowPending + 1] = e
            queued = queued + 1
        end
    end
    return queued
end
-- 每帧消费弓事件队列
local function ProcessBowPending()
    if #bowPending == 0 then return 0 end
    local batch = bowPending
    bowPending = {}
    local handled = 0
    local i
    for i = 1, #batch do
        local e = batch[i]
        if type(e) == "table" and HandleBowOneShot(e) then handled = handled + 1 end
    end
    return handled
end
-- 调试/自检：弓音效的解析结果（不播）
function S.BowDebug(kind, stage, pid)
    local entry = S.ResolveBow(kind, { stage = stage })
    return {
        kind = kind,
        stage = stage,
        path = PickPath(entry),
        cooldown = BowCooldownOf(kind),
        lift = BowLift(kind, nil) / Unit(),
    }
end
-- 人物一次性事件的冷却键表：kind -> Settings 里的键名。
-- 必须声明在 PlayWet（运动事件的湿身边沿）之前 —— Lua 局部变量要先声明
-- 才能被上面的函数闭包捕获，放后面 PlayWet 里拿到的就是全局 nil。
local ONE_SHOT_COOLDOWN = {
    attack = "AttackCooldown",
    attack_light = "AttackCooldown",
    attack_heavy = "AttackCooldown",
    attack_crit = "AttackCooldown",
    attack_sweep = "AttackCooldown",
    hurt = "HurtCooldown",
    shield_block = "ShieldBlockCooldown",
    eat = "EatCooldown",
    burp = "EatCooldown",
    drink = "DrinkCooldown",
    drink_end = "DrinkCooldown",
    jump = "JumpCooldown",
    land = "LandCooldown",
    enter_water = "EnterWaterCooldown",
    exit_water = "ExitWaterCooldown",
    fall_water = "FallWaterCooldown",
    on_fire = "OnFireCooldown",
    fire_out = "FireOutCooldown",
    fill_water = "BucketCooldown",
    empty_water = "BucketCooldown",
    fill_lava = "BucketCooldown",
    empty_lava = "BucketCooldown",
    lavaQuench = "BlockEditCooldown",
    -- 岩浆浸入 / 离开（默认静音，见 config/sound.lua 的 LavaWetSilent）
    lava_enter = "LavaWetCooldown",
    lava_exit = "LavaWetCooldown",
}
-- 人物运动事件（每帧广播）
local function StateOf(pid, grounded, jumping, now)
    local st = states[pid]
    if st == nil then
        st = {
            lastSeen = now,
            lastStepAt = now,
            lastJumpAt = -1000,
            lastLandAt = -1000,
            wasMoving = false,
            wasJumping = false,
            airborne = not grounded,
            wet = nil,       -- 上一条运动事件的泡水状态（nil = 还没建立基线）
            wetFresh = true, -- 第一条事件只建基线不发声（中途加入 / 重置防误播）
        }
        states[pid] = st
    end
    return st
end
-- 湿身一次性音效（进水 / 出水 / 坠落进水）：走 oneShotAt 冷却表，键位和
-- HandleOneShot 的同 kind 事件一致，两条路谁先播另一条就被冷却挡住。
-- ★ 事件 kind 是蛇形（enter_water），配置键是驼峰（enterWater），要映射；
-- 直接 player[kind] 恒为 nil，进/出水就永远没声音（现场踩过的坑）。
local WET_KEY = {
    enter_water = "enterWater",
    exit_water = "exitWater",
    fall_water = "fallWater",
    -- 岩浆单独两条：配置表里默认没有 enterLava / exitLava 条目，
    -- PickPath 拿到 nil 就直接返回 false —— 所以岩浆天然是"无音效"的，
    -- 而它绝不会再借用上面三条"水"的音效（需求 m00003）。
    lava_enter = "enterLava",
    lava_exit = "exitLava",
}
local function PlayWet(kind, pid, x, y, up, now)
    local player = Conf.Player or {}
    local entry = player[WET_KEY[kind] or kind]
    if PickPath(entry) == nil then return false end
    local cooldownKey = ONE_SHOT_COOLDOWN[kind]
    local cooldown = cooldownKey and (Num(Settings[cooldownKey]) or 0.3) or 0.3
    local key = kind .. ":" .. tostring(pid)
    local last = oneShotAt[key]
    if last ~= nil and now - last < cooldown then return false end
    oneShotAt[key] = now
    local chest = (Num(Settings.ChestHeight) or 0.9) * Unit()
    local played = S.PlayAt(entry, x, y + up * chest, Settings.Z)
    if Settings.Debug == true and type(Log) == "function" then
        MCF_Invoke(Log, string.format("[MCF.Sound] wet %s pid=%s played=%s",
            tostring(kind), tostring(pid), tostring(played)))
    end
    return played
end
local function PlayJump(st, x, y, up, now)
    if now - st.lastJumpAt < (Num(Settings.JumpCooldown) or 0.25) then return false end
    st.lastJumpAt = now
    local entry = Conf.Player and Conf.Player.jump or nil
    -- ChestHeight 配的是“格”，换成世界坐标
    local chest = (Num(Settings.ChestHeight) or 0.9) * Unit()
    return S.PlayAt(entry, x, y + up * chest, Settings.Z)
end
local function HandleMotion(e)
    local pid = Num(e.pid)
    local x, y = Num(e.x), Num(e.y)
    if pid == nil or x == nil or y == nil then return false end
    local up = Num(e.up) or 1
    if up ~= 1 and up ~= -1 then up = 1 end
    local grounded = Num(e.grounded) == 1
    local jumping = Num(e.jumping) == 1
    local moving = Num(e.moving) == 1
    local speed = math.abs(Num(e.speed) or 0)
    local state = tostring(e.state or "")
    local now = clock
    local st = StateOf(pid, grounded, jumping, now)
    st.lastSeen = now
    -- 落地：上一帧在空中，这一帧踩到地
    if grounded and st.airborne then
        if now - st.lastLandAt >= (Num(Settings.LandCooldown) or 0.12) then
            st.lastLandAt = now
            S.Foot("land", x, y, up)
        end
        -- 落地后重新起拍：等一个整拍再出脚步，避免“落地 + 脚步”同一帧叠响
        -- 这里把 wasMoving 先置成 true，否则下面“刚开始走立即第一声”的分支
        -- 会把 lastStepAt 回拨，导致落地当帧又叠一声脚步。
        st.lastStepAt = now
        st.wasMoving = true
    end
    -- 起跳：jumping 从 0 变 1
    if jumping and not st.wasJumping then
        PlayJump(st, x, y, up, now)
    end
    -- 行走循环：着地 + 在移动 + 不在跳跃中，按间隔重触发脚步
    -- 游泳（swim）不给脚步声，避免贴着水底走时一直响
    local swimming = state == "swim"
    local walking = grounded and moving and not jumping and not swimming and speed > 0.01
    if walking then
        local interval = Num(Settings.StepInterval) or 0.42
        -- state 可能是 walk_mine / run_swing / crouch_walk_place 这类变体
        if state:find("run", 1, true) ~= nil then
            interval = interval * (Num(Settings.StepRunScale) or 0.72)
        elseif state:find("crouch", 1, true) ~= nil then
            interval = interval * (Num(Settings.StepCrouchScale) or 1.35)
        end
        local minimum = Num(Settings.MinStepInterval) or 0.16
        if interval < minimum then interval = minimum end
        if not st.wasMoving then
            -- 刚开始走：立即出第一声
            st.lastStepAt = now - interval
        end
        if now - st.lastStepAt >= interval then
            st.lastStepAt = now
            S.Foot("step", x, y, up)
        end
    end
    -- 湿身边沿：inWater 字段由各端维护泡水状态的人物随运动事件带上来
    -- （rig 的 DetectLiquid 每帧先算，同帧后段 SoundEvents.Frame 打包）。
    -- 此刻 st.airborne 还是上一条事件的落地状态：空中入水 = 坠落进水。
    -- ★ 需求 m00003：岩浆和水必须分开算。DetectLiquid 对水/岩浆都置
    -- actor.inWater=true（摔伤、游泳物理都要它），只有 inLava 能区分两者；
    -- 所以这里用 inLava 把"泡岩浆"从"泡水"里剥出来：
    -- · 泡岩浆期间不播 enter_water / exit_water / fall_water 三条水声；
    -- · 进 / 出岩浆本身按 Settings.LavaWetSilent（默认 true）静音；
    -- · 水 <-> 岩浆 的边界也算"岩浆边沿"，因此从水里走进岩浆不会
    -- 叠一声出水音，反之亦然。
    local wet = Num(e.inWater) == 1
    local lava = Num(e.inLava) == 1
    local waterNow = wet and not lava
    local lavaNow = lava
    local wasLava = (st.lava == true)
    if st.wetFresh == true then
        st.wetFresh = nil
        st.wet = waterNow
        st.lava = lavaNow
    elseif lavaNow ~= wasLava then
        st.lava = lavaNow
        st.wet = waterNow
        if Settings.LavaWetSilent ~= false then
            -- 静音：只换状态（给 Debug 留一行，方便确认边沿真的走到了）
            if Settings.Debug == true and type(Log) == "function" then
                MCF_Invoke(Log, string.format("[MCF.Sound] lava wet edge silent pid=%s in=%s",
                    tostring(pid), tostring(lavaNow)))
            end
        else
            PlayWet(lavaNow and "lava_enter" or "lava_exit", pid, x, y, up, now)
        end
    elseif waterNow ~= (st.wet == true) then
        local kind
        if waterNow then
            kind = st.airborne and "fall_water" or "enter_water"
        else
            kind = "exit_water"
        end
        PlayWet(kind, pid, x, y, up, now)
        st.wet = waterNow
    end
    st.wasJumping = jumping
    st.wasMoving = walking
    st.airborne = not grounded
    return true
end
-- 方块编辑音效（桶收集/倾倒、岩浆浇灭）：block_sync.lua 的 Sync.Apply 在
-- 全端应用编辑后调用，所以联机时每个客户端都能听到。
-- oldId 应用前的方块 id（0 = 原本空气）
-- newName 应用后的方块注册名（"" = 被挖掉/清空）
-- col/row 格子坐标（世界坐标从格子中心取）
-- 判定规则：
-- · 浇灭：旧格 liquid=="lava"（源/流动都算）且新格是浇灭产物
-- · 收集：旧格是【源头】水/岩浆（def.name == def.liquid，流动格不算——
-- 只有桶能舀走源头，流体消退只撤流动格）且新格为空
-- · 倾倒：新格是源头水/岩浆（流体铺开用的是 water_flow/lava_flow，天然区分）
function S.BlockEdit(oldId, newName, col, row)
    if Settings.Enabled == false then return false end
    col, row = Num(col), Num(row)
    if col == nil or row == nil then return false end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then return false end
    local x, y = GridGrid.WorldFromCell(col, row)
    if x == nil or y == nil then return false end
    local oldDef = nil
    oldId = Num(oldId)
    if oldId ~= nil and oldId > 0 and Blocks ~= nil and type(Blocks.Get) == "function" then
        local ok, got = MCF_Invoke(Blocks.Get, oldId)
        if ok then oldDef = got end
    end
    local name = (type(newName) == "string") and newName or ""
    local world = Conf.World or {}
    local bucket = Conf.Bucket or {}
    local bconf = (Blocks and Blocks.config) or {}
    local kind, entry = nil, nil
    if oldDef ~= nil and oldDef.liquid == "lava"
        and ((name ~= "" and name == bconf.FluidQuenchSourceBlock)
            or (name ~= "" and name == bconf.FluidQuenchFlowBlock)) then
        kind, entry = "lavaQuench", world.lavaQuench
    elseif name == "" and oldDef ~= nil and oldDef.name == oldDef.liquid then
        if oldDef.liquid == "water" then
            kind, entry = "fill_water", bucket.fillWater
        elseif oldDef.liquid == "lava" then
            kind, entry = "fill_lava", bucket.fillLava
        end
    elseif name == "water" then
        kind, entry = "empty_water", bucket.emptyWater
    elseif name == "lava" then
        kind, entry = "empty_lava", bucket.emptyLava
    end
    if kind == nil or PickPath(entry) == nil then return false end
    local cooldownKey = ONE_SHOT_COOLDOWN[kind]
    local cooldown = cooldownKey and (Num(Settings[cooldownKey]) or 0.15) or 0.15
    local key = kind .. ":world"
    local now = clock
    local last = oneShotAt[key]
    if last ~= nil and now - last < cooldown then return false end
    oneShotAt[key] = now
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 玻璃瓶装水：和"空桶舀水"同一段音效（config/sound.lua 的 C.Bucket.fillWater）。
-- 水方块不变，走不到 S.BlockEdit 那条"全端方块编辑"通路，所以位置按共同记录取，
-- 由根脚本的 MCF_BottleFill 事件在各端各播一次，听感和桶一致。
-- dedupe = 去抖键（通常传 pid），同一玩家连点只响一声。
function S.BottleFill(x, y, dedupe)
    if Settings.Enabled == false then return false end
    local bucket = Conf.Bucket or {}
    local entry = bucket.fillWater
    if PickPath(entry) == nil then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    local key = "fill_water:bottle:" .. tostring(dedupe or "?")
    local cooldown = Num(Settings.BucketCooldown) or 0.15
    if dedupe ~= nil then
        local last = oneShotAt[key]
        if last ~= nil and clock - last < cooldown then return false end
        oneShotAt[key] = clock
    end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 掉落物被岩浆烧掉：播"和浇灭岩浆一样"的那一声（需求 m00003）。
-- 和 S.BlockEdit 的 lavaQuench 共用同一个配置项（Conf.World.lavaQuench）
-- 与同一个冷却键，所以同一池岩浆连烧一堆东西只会嘶一声，不会叠成一团。
-- 调用方是 items 模块（modules/items/script/03_events.lua），各端在同一物理帧
-- 判定出同一结果，所以联机时每个客户端都能听到。
-- x/y：掉落物的世界坐标（不是格子中心，直接用它更贴近视觉位置）
function S.ItemBurned(x, y, z)
    if Settings.Enabled == false then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    local world = Conf.World or {}
    local entry = world.lavaQuench
    if PickPath(entry) == nil then return false end
    local kind = "lavaQuench"
    local cooldownKey = ONE_SHOT_COOLDOWN[kind]
    local cooldown = cooldownKey and (Num(Settings[cooldownKey]) or 0.05) or 0.05
    local key = kind .. ":item"
    local now = clock
    local last = oneShotAt[key]
    if last ~= nil and now - last < cooldown then return false end
    oneShotAt[key] = now
    return S.PlayAt(entry, x, y, Num(z) or Settings.Z)
end
-- 人物一次性事件：攻击 / 受伤 / 摔伤 / 进食（也接受显式的 jump / land）
local function IsAttackKind(kind)
    return kind == "attack" or kind == "attack_light" or kind == "attack_heavy"
        or kind == "attack_crit" or kind == "attack_sweep"
end
local eatLoops = {}
local function EatLift()
    return (Num(Settings.ChestHeight) or 0.9) * Unit()
end
local function PlayEatFrame(x, y, up)
    local player = Conf.Player or {}
    return S.PlayAt(player.eat, x, y + up * EatLift(), Settings.Z)
end
local function BurpDelay()
    local delay = Num(Settings.EatBurpDelay)
    if delay == nil then delay = 0.20 end
    if delay < 0 then delay = 0 end
    return delay
end
local function SetLoopBurp(loop)
    local delay = BurpDelay()
    if delay > 0 then
        loop.burpAt = clock + delay
        return
    end
    loop.burpAt = nil
    eatLoops[loop.pid] = nil   -- 不排打嗝：这一段到此结束，别在表里留垃圾
end
local function StartEatLoop(pid, x, y, up)
    local count = math.floor(Num(Settings.EatLoopCount) or 5)
    if count <= 0 then
        -- 兼容旧配置：只播一声
        return PlayEatFrame(x, y, up)
    end
    local interval = Num(Settings.EatLoopInterval) or 0.18
    if interval < 0.05 then interval = 0.05 end
    local loop = eatLoops[pid]
    if type(loop) ~= "table" then
        loop = { pid = pid }
        eatLoops[pid] = loop
    end
    loop.x, loop.y, loop.up = x, y, up
    loop.remaining = count - 1   -- 第一口立即播，剩下的按间隔补
    loop.interval = interval
    loop.nextAt = clock + interval
    loop.burpAt = nil
    PlayEatFrame(x, y, up)  -- 第一口立即响
    if loop.remaining <= 0 then
        SetLoopBurp(loop)
    end
    return true
end
-- 结束一段咀嚼：显式取消（松开右键 / 换物品 / 人物死亡）时立刻掐掉没播完的
local function StopEatLoop(pid)
    local loop = eatLoops[pid]
    if type(loop) ~= "table" then return false end
    eatLoops[pid] = nil
    return true
end
local function StepEatLoops()
    local pid, loop
    for pid, loop in pairs(eatLoops) do
        if type(loop) ~= "table" then
            eatLoops[pid] = nil
        elseif loop.burpAt ~= nil then
            if clock >= loop.burpAt then
                local player = Conf.Player or {}
                S.PlayAt(player.burp, loop.x, loop.y + loop.up * EatLift(), Settings.Z)
                eatLoops[pid] = nil
            end
        elseif loop.remaining > 0 and clock >= loop.nextAt then
            loop.remaining = loop.remaining - 1
            loop.nextAt = clock + loop.interval
            PlayEatFrame(loop.x, loop.y, loop.up)
            if loop.remaining <= 0 then
                SetLoopBurp(loop)
            end
        end
    end
end
-- 饮用读条循环：和咀嚼同构，但不排打嗝；播到 drinkstop（读条完成 / 中断）为止。
-- stop 事件丢了也得能自己收尾，所以留一个兜底超时（比读条上限 10 秒多留余量）。
local DRINK_LOOP_MAX = 12
local drinkLoops = {}
local function DrinkLoopInterval()
    local interval = Num(Settings.DrinkLoopInterval)
    if interval == nil then interval = 0.25 end
    if interval < 0.05 then interval = 0.05 end
    return interval
end
local function PlayDrinkFrame(x, y, up)
    local player = Conf.Player or {}
    return S.PlayAt(player.drink, x, y + up * EatLift(), Settings.Z)
end
local function StartDrinkLoop(pid, x, y, up)
    local loop = drinkLoops[pid]
    if type(loop) ~= "table" then
        loop = { pid = pid }
        drinkLoops[pid] = loop
    end
    loop.x, loop.y, loop.up = x, y, up
    loop.nextAt = clock + DrinkLoopInterval()
    loop.deadAt = clock + DRINK_LOOP_MAX
    return PlayDrinkFrame(x, y, up)  -- 第一口立即响
end
local function StopDrinkLoop(pid)
    local loop = drinkLoops[pid]
    if type(loop) ~= "table" then return false end
    drinkLoops[pid] = nil
    return true
end
local function StepDrinkLoops()
    local pid, loop
    for pid, loop in pairs(drinkLoops) do
        if type(loop) ~= "table" or clock >= loop.deadAt then
            drinkLoops[pid] = nil
        elseif clock >= loop.nextAt then
            loop.nextAt = clock + DrinkLoopInterval()
            PlayDrinkFrame(loop.x, loop.y, loop.up)
        end
    end
end
local function HandleOneShot(e)
    local kind = tostring(e.kind or "")
-- 取消蓄力：立刻掐掉还没播完的咀嚼声。这条不依赖坐标（人物死了 / 位置取不到
-- 也要能把声音停掉），也不进一次性冷却节流，否则连按时会被吞掉。
    if kind == "eatstop" then
        return StopEatLoop(Num(e.pid) or 0)
    end
-- 停饮用循环：同样不依赖坐标，也不进一次性冷却节流
    if kind == "drinkstop" then
        return StopDrinkLoop(Num(e.pid) or 0)
    end
    if string.sub(kind, 1, 4) == "bow_" then
        local sub, k, v = {}, nil, nil
        for k, v in pairs(e) do sub[k] = v end
        sub.kind = string.sub(kind, 5)
        return HandleBowOneShot(sub)
    end
    local x, y = Num(e.x), Num(e.y)
    if x == nil or y == nil then return false end
    local now = clock
    local pid = Num(e.pid) or 0
    local cooldownKey = ONE_SHOT_COOLDOWN[kind]
    local cooldown = cooldownKey and (Num(Settings[cooldownKey]) or 0.12) or 0.08
-- 四档攻击共用同一个冷却键，同一帧/同一刀不会叠两遍
    local keyKind = kind
    if IsAttackKind(kind) then keyKind = "attack" end
    local key = keyKind .. ":" .. tostring(pid)
    local last = oneShotAt[key]
    if last ~= nil and now - last < cooldown then return false end
    local up = Num(e.up) or 1
    if up ~= 1 and up ~= -1 then up = 1 end
-- 弩音效：crossbow_load_start / crossbow_shoot / ...
    if string.sub(kind, 1, 9) == "crossbow_" then
        return PlayCrossbow(string.sub(kind, 10), pid, x, y, up)
    end
-- 长矛音效：spear_use / spear_attack / spear_hit / spear_miss
    if string.sub(kind, 1, 6) == "spear_" then
        return PlaySpear(string.sub(kind, 7), pid, x, y, up, e.item)
    end
-- 重锤击中音效：mace_ground / mace_ground_heavy / mace_air
    if string.sub(kind, 1, 5) == "mace_" then
        return PlayMace(string.sub(kind, 6), pid, x, y, up)
    end
-- 进食不是单声：启动咀嚼循环（第一口立即播，后续按 StepEatLoops 补）
    if kind == "eat" then
        oneShotAt[key] = now
        return StartEatLoop(pid, x, y, up)
    end
-- 饮用读条也是循环：第一口立即响，后续按 StepDrinkLoops 补，drinkstop 掐掉
    if kind == "drink" then
        oneShotAt[key] = now
        return StartDrinkLoop(pid, x, y, up)
    end
    local player = Conf.Player or {}
    local entry = nil
    if kind == "hurt" then
        local source = tostring(e.source or "")
        local damage = Num(e.damage) or 0
        if source == "fall" and damage >= (Num(Settings.FallHurtMinDamage) or 1)
            and PickPath(player.fallHurt) ~= nil then
            entry = player.fallHurt
        elseif source == "fire" and PickPath(player.fireHurt) ~= nil then
            -- 着火 BUFF 的持续伤害（buffDotSource = "fire"）：MC 式的燃烧痛呼
            entry = player.fireHurt
        else
            entry = player.hurt
        end
    elseif IsAttackKind(kind) then
        entry = player[kind]
        -- 该档没配路径时退回通用 attack；四档都不配就静音
        if PickPath(entry) == nil then entry = player.attack end
    elseif kind == "burp" then
        entry = player.burp
    elseif kind == "drink_end" then
        entry = player.drink
    elseif kind == "shield_block" then
        entry = player.shieldBlock
        if PickPath(entry) == nil then entry = player.attack_heavy end
    elseif kind == "jump" then
        entry = player.jump
    elseif kind == "land" then
        entry = player.land
    elseif kind == "enter_water" then
        entry = player.enterWater
    elseif kind == "exit_water" then
        entry = player.exitWater
    elseif kind == "fall_water" then
        entry = player.fallWater
    elseif kind == "on_fire" then
        entry = player.onFire
    elseif kind == "fire_out" then
        entry = player.fireOut
    elseif kind == "totem" then
        entry = player.totem
    else
        return false
    end
    if entry == nil then return false end
    local lift = (kind == "land") and 0 or EatLift()
    oneShotAt[key] = now
    local played = S.PlayAt(entry, x, y + up * lift, Settings.Z)
    if played ~= true and kind == "shield_block" and entry ~= player.attack_heavy then
        played = S.PlayAt(player.attack_heavy, x, y + up * lift, Settings.Z)
    end
    return played
end
-- _MCF_actors 通过 MCF_CallScript 调用这里（见 _MCF/script.lua 的 mcf_sound_on_events）
-- payload = { frame = number, events = { { kind = "motion", ... }, ... } }
-- 也接受单个事件表 / 直接传事件数组
function S.OnPlayerEvents(payload)
    if Settings.Enabled == false then return 0 end
    local list = nil
    if type(payload) == "table" then
        if type(payload.events) == "table" then
            list = payload.events
        elseif payload.kind ~= nil then
            list = { payload }
        elseif #payload > 0 then
            list = payload
        end
    end
    if type(list) ~= "table" then return 0 end
    local queued = 0
    local limit = #list
    if limit > 64 then limit = 64 end
    local i
    for i = 1, limit do
        local e = list[i]
        if type(e) == "table" then
            if #pending >= PENDING_LIMIT then break end
            pending[#pending + 1] = e
            queued = queued + 1
        end
    end
    return queued
end
-- 注册到事件广播端（_MCF_actors）
function S.EnsureSubscribed(force)
    if subscribed == true and force ~= true then return true end
    if type(MCF_CallScript) ~= "function" then return false end
    local now = clock
    if force ~= true and now < subRetryAt then return false end
    subRetryAt = now + 1.0
    local target = MCF_Target("_mcf_actors")
    local selfPath = MCF_Target("_mcf")
    if target == nil or selfPath == nil then return false end
    local ok, ret = MCF_Invoke(MCF_CallScript, target, -1, "mcf_actors_event_register", {
        {  -- ★ 外面这层数组不能省：MCF_CallScript 会把 argument 解包成位置参数
            token = "mcf_sound",
            path = selfPath,
            ["function"] = "mcf_sound_on_events",
        },
    }, nil)
    if not ok then return false end
    if ret == true or (type(ret) == "table" and ret.ok == true) then
        subscribed = true
        if Settings.Debug == true and type(Log) == "function" then
            MCF_Invoke(Log, "[MCF.Sound] 已注册到 _MCF_actors 事件广播")
        end
        return true
    end
    return false
end
-- 每帧维护：推进时钟、定期重试注册、清理超时状态
local function Prune()
    local ttl = Num(Settings.StateTimeout) or 2.5
    local cutoff = clock - ttl
    local pid, st
    for pid, st in pairs(states) do
        if type(st) ~= "table" or (Num(st.lastSeen) or 0) < cutoff then
            states[pid] = nil
        end
    end
end
function S.Prune()
    Prune()
end
-- 消费本帧排队的运动 / 一次性事件（在音效模块自己的 Update 里播放）
local function ProcessPending()
    if #pending == 0 then return 0 end
    local batch = pending
    pending = {}
    local handled = 0
    local i
    for i = 1, #batch do
        local e = batch[i]
        if type(e) == "table" then
            local kind = e.kind
            local okPlay = false
            if kind == "motion" then
                okPlay = HandleMotion(e)
            elseif kind ~= nil then
                okPlay = HandleOneShot(e)
            end
            if okPlay then handled = handled + 1 end
        end
    end
    return handled
end
-- 岩浆环境音（表现层）：迸裂计时，到期随机挑一格岩浆播。
-- 各端各自随机（Rand 走引擎本地随机，不进共同状态），位置不同步也无所谓——
-- 环境音要的就是"附近岩浆在响"，不需要全端一致。
local lavaAmbientAt = 0
-- 间隔抖动：配置值 × 0.6~1.4，避免所有岩浆同拍响
local function Jittered(interval)
    local v = Num(interval) or 1
    if v <= 0 then return v end
    return v * (0.6 + Rand() * 0.8)
end
local function PlayLava(entry)
    if PickPath(entry) == nil then return false end
    if Grid.Fluid == nil or type(Grid.Fluid.RandomLavaCell) ~= "function" then
        return false
    end
    local ok, x, y = pcall(Grid.Fluid.RandomLavaCell)
    if not ok or x == nil or y == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
local function StepLavaAmbient()
    local world = Conf.World or {}
    if clock >= lavaAmbientAt then
        lavaAmbientAt = clock + Jittered(Settings.LavaAmbientInterval or 6.0)
        PlayLava(world.lavaAmbient)
    end
end
-- 地狱传送门音效（表现层，本机驱动）：
-- · ambient 环境循环：本机玩家在当前维度、距激活传送门 PortalAmbientRadius 格内
--   时按间隔在门上重触发；各端各自计时，不进共享状态（与岩浆环境音同款）。
-- · inside 站入门内：身体进入传送门填充格的瞬间播一声，仅此一声；
--   进门冷却只挡门口边缘进 / 出抖动的连响（传送落地前后人都站在门里，
--   没有进门边沿，不会和 travel 叠成两声）。
-- · travel 传送落地：Blueprint.ApplyUse 结算成功时调 S.PortalTravel（全端共同路径，
--   各端各自在落点发声，联机时每个客户端都能听到）。
local portalAmbientAt = 0     -- 下一次环境音检查的时间（秒，本模块时钟）
local portalInsideAt = -1000  -- 上一次进门音的时间（防抖冷却用）
local portalInside = false    -- 本机玩家上一帧是否站在门内
-- 激活传送门里离本机玩家最近的一条（只认当前视野维度，别的维度的门听不见）
local function NearestPortal(x, y)
    if type(Blueprint) ~= "table" or type(Blueprint.Def) ~= "function" then return nil end
    local root = nil
    if type(data) == "table" then root = data.mcfPortalActive end
    if type(root) ~= "table" or type(root.records) ~= "table" then return nil end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then return nil end
    local dim = math.floor(Num(Blocks ~= nil and Blocks.viewDim or nil) or 0)
    local cell = Num(GridGrid.cellSize) or 128
    local radius = (Num(Settings.PortalAmbientRadius) or 7.0) * cell
    local best, bestD = nil, nil
    local key, rec
    for key, rec in pairs(root.records) do
        if type(rec) == "table" and math.floor(Num(rec.dim) or 0) == dim then
            local okD, def = MCF_Invoke(Blueprint.Def, rec.key)
            if okD and type(def) == "table" then
                local col = math.floor(Num(rec.col) or 0)
                    + math.floor(math.max(1, Num(def.width) or 1) / 2)
                local row = math.floor(Num(rec.row) or 0)
                    + math.floor(math.max(1, Num(def.height) or 1) / 2)
                local px, py = GridGrid.WorldFromCell(col, row)
                if px ~= nil and py ~= nil then
                    local dx, dy = px - x, py - y
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d <= radius and (bestD == nil or d < bestD) then
                        best, bestD = { x = px, y = py }, d
                    end
                end
            end
        end
    end
    return best
end
-- 传送落地音效（Blueprint.ApplyUse 在全端结算成功时调用）
function S.PortalTravel(x, y)
    if Settings.Enabled == false then return false end
    local portal = Conf.Portal
    if type(portal) ~= "table" then return false end
    local entry = portal.travel
    if PickPath(entry) == nil then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    local now = clock
    local key = "portalTravel:world"
    local last = oneShotAt[key]
-- 同帧多个传送门结算 / 重放补做时只响一声
    if last ~= nil and now - last < 0.15 then return false end
    oneShotAt[key] = now
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 每帧推进：门内音（进门边沿，单次进门一声）与环境循环
local function StepPortal()
    if Settings.Enabled == false then return false end
    if type(mcf_player_pos) ~= "function" then return false end
    local okP, pos = MCF_Invoke(mcf_player_pos)
    if not okP or type(pos) ~= "table" or pos.ok ~= true then
        portalInside = false
        return false
    end
    local x, y = Num(pos.x), Num(pos.y)
    if x == nil or y == nil then return false end
    local portal = Conf.Portal
    if type(portal) ~= "table" then return false end
    -- 门内判定：脚 / 头两格任一落在传送门填充格（与全屏特效的查询同一入口）
    local inside = false
    if type(Blueprint) == "table" and type(Blueprint.BodyRecordAt) == "function" then
        local okB, body = MCF_Invoke(Blueprint.BodyRecordAt, x, y)
        if okB and body ~= nil then inside = true end
    end
    -- 进门边沿：进门那一瞬播一声，门内期间不补播。
    -- 冷却挡"站在门口边缘反复进出"的抖动：一次进门拆成几次边沿也只响一声
    if inside then
        if portalInside ~= true and clock - portalInsideAt
            >= math.max(0.2, Num(Settings.PortalInsideCooldown) or 3.0) then
            portalInsideAt = clock
            if PickPath(portal.inside) ~= nil then
                S.PlayAt(portal.inside, x, y, Settings.Z)
            end
        end
        portalInside = true
        return true
    end
    portalInside = false
    -- 环境循环：到点检查一次最近的激活传送门（没查到也照样推进节拍，
    -- 下一拍再试，不因附近没门而提前重扫）
    if clock < portalAmbientAt then return false end
    portalAmbientAt = clock + math.max(0.5, Num(Settings.PortalAmbientInterval) or 5.0)
    local near = NearestPortal(x, y)
    if near ~= nil and PickPath(portal.ambient) ~= nil then
        S.PlayAt(portal.ambient, near.x, near.y, Settings.Z)
    end
    return true
end
-- 村民音效（表现层）：
-- · ambient 待机：靠近村民时按间隔重触发，各端各自计时（与传送门环境音同款）
-- · death 死亡：共享记录 alive 变 false 时各端在村民位置播一次
-- · hurt 受击 / trade 打开界面 / yes 成交 / no 无法成交：由村民逻辑在共同路径调用
local villagerAmbientAt = 0     -- 下一次待机环境音检查的时间（秒）
local function VillagerEntry(kind)
    local section = Conf.Villager
    if type(section) ~= "table" then return nil end
    return section[tostring(kind or "")]
end
-- 在指定世界坐标播一条村民音效（kind = ambient / hurt / death / trade / yes / no）
-- dedupeKey = 可选去抖键：同一键在冷却窗口内只响一次。
-- 交易音效由玩家点击驱动、事件经发件箱重试，连点 / 重发会各响一遍，
-- 所以 trade / yes / no 都带键（与 S.PortalTravel 的 oneShotAt 同一套路）。
-- death 不在这里去抖：它由生物模块按 mobId 自己保证每只只响一次。
local VILLAGER_DEDUPE = { trade = 0.30, yes = 0.12, no = 0.12 }
function S.VillagerAt(kind, x, y, dedupeKey)
    if Settings.Enabled == false then return false end
    local entry = VillagerEntry(kind)
    if entry == nil then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    local span = VILLAGER_DEDUPE[tostring(kind or "")]
    if span ~= nil and dedupeKey ~= nil then
        local key = "villager:" .. tostring(kind) .. ":" .. tostring(dedupeKey)
        local last = oneShotAt[key]
        if last ~= nil and clock - last < span then return false end
        oneShotAt[key] = clock
    end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 共同 data 里的玩家坐标（byId 的键可能是数字或字符串）
-- 只认在线且未死亡的人：死亡 / 离线记录的 x/y 是旧位置，
-- 拿它当播放点会让交易音效响在没人（或已换维度）的地方。
-- 死亡状态在 rec.vitals.dead（共同记录上没有顶层 dead 字段）。
local function PlayerPos(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return nil end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return nil end
    local p = byId[pid] or byId[tostring(pid)] or byId[tonumber(pid)]
    if type(p) ~= "table" or p.online ~= true or p.dead == true then return nil end
    local vitals = p.vitals
    if type(vitals) == "table" and (vitals.dead == true or (tonumber(vitals.hp) or 1) <= 0) then
        return nil
    end
    local x, y = Num(p.x), Num(p.y)
    if x == nil or y == nil then return nil end
    return x, y
end
-- 在玩家位置播村民音效：交易相关的事件在共同帧执行，各端读到同一坐标，
-- 所以每个客户端都在同一个位置听到（广播语义）。
-- 去抖键带上 pid：不同玩家同时交易各响各的，同一玩家连点只响一次。
function S.VillagerAtPid(kind, pid)
    local norm = tonumber(pid) or pid
    local x, y = PlayerPos(norm)
    if x == nil then return false end
    return S.VillagerAt(kind, x, y, tostring(norm))
end
-- 玻璃瓶装水声（按玩家 id 定位）：各端在共同帧读到同一份坐标，听感一致。
-- 共用 C.Bucket.fillWater，所以"舀水"和"装瓶"是同一段音效。
function S.BottleFillAtPid(pid)
    local norm = tonumber(pid) or pid
    local x, y = PlayerPos(norm)
    if x == nil then return false end
    return S.BottleFill(x, y, tostring(norm))
end
-- 起床战争商店购买成功音效（按玩家 id 定位）：事件在共同帧执行，
-- 各端读到同一份坐标，听感一致。读取方是 script/04_bedwars_api.lua 的 MCF_BW_Buy；
-- 失败音效不走这里（复用 S.VillagerAtPid 的 "no"）。
function S.ShopBuyAtPid(pid)
    local norm = tonumber(pid) or pid
    local x, y = PlayerPos(norm)
    if x == nil then return false end
    local section = Conf.BedWarsShop
    local entry = (type(section) == "table") and section.buy or nil
    if entry == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 附魔台成功音效：按玩家 id 定位，共同结算帧各端读同一份坐标。
function S.EnchantAtPid(pid)
    local section = Conf.Enchant
    local entry = (type(section) == "table") and section.success or nil
    if entry == nil then return false end
    local norm = tonumber(pid) or pid
    local x, y = PlayerPos(norm)
    if x == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 铁砧成功音效：在铁砧方块所在格播放；本机视野不在该维度时跳过。
function S.AnvilUseAt(dim, col, row)
    local section = Conf.Enchant
    local entry = (type(section) == "table") and section.anvilUse or nil
    if entry == nil then return false end
    local d, c, r = Num(dim), Num(col), Num(row)
    if d == nil or c == nil or r == nil then return false end
    local view = math.floor(Num(Blocks ~= nil and Blocks.viewDim or nil) or 0)
    if math.floor(d) ~= view then return false end
    if GridGrid == nil or type(GridGrid.WorldFromCell) ~= "function" then return false end
    local x, y = GridGrid.WorldFromCell(c, r)
    if x == nil or y == nil then return false end
    return S.PlayAt(entry, x, y, Settings.Z)
end
-- 村民生物 = 自然村民 / 商店村民（守卫虽然共用皮肤，但不是村民）
local function IsVillagerMob(defId)
    local name = tostring(defId or "")
    return name == "villager" or name == "villager_shop"
end
-- 当前视野维度里离本机玩家最近的村民（世界坐标）
-- 维度口径与 MCFMob.DimOf 一致：rec.dim 缺失时回退 worldIndex。
local function MobDimOf(rec)
    if type(MCFMob) == "table" and type(MCFMob.DimOf) == "function" then
        local ok, dim = MCF_Invoke(MCFMob.DimOf, rec)
        if ok and Num(dim) ~= nil then return math.floor(Num(dim)) end
    end
    local dim = Num(rec.dim)
    if dim == nil then dim = Num(rec.worldIndex) end
    return math.floor(dim or 0)
end
-- ===== 环境动物 / 怪物音效 =====
-- 共享记录里已有的字段直接转成声音，不再额外发网络事件：
-- hurtFrame 变化 = 受击，alive true→false = 死亡，fuseStart 新值 = 引燃。
-- 每个客户端各自记一次，避免同一帧事件回环造成双响。
local entitySeen = {}       -- 每只实体上一次受击 / 存活 / 引信 / 是否在半径内
local entitySoundAt = {}    -- 一次性音效 token -> 播放时刻，用于回环去重
local entityAmbientAt = {}  -- 实体 id -> 下一次待机音时刻（秒）
-- 实体 id -> 音效配置键；animal_cow -> cow，spider_boss -> spider。
local function EntityKeyOf(defId)
    local section = Conf.Entity
    if type(section) ~= "table" then return nil end
    local key = tostring(defId or "")
    if key:sub(1, 7) == "animal_" then key = key:sub(8) end
    if key:sub(1, 8) == "monster_" then key = key:sub(9) end
    if key == "spider_boss" then key = "spider" end
    if type(section[key]) == "table" then return key end
    return nil
end
-- 实体 id -> animal / monster，供距离筛选
local function EntityKindOf(defId)
    local key = EntityKeyOf(defId)
    if key == nil then return nil end
    local def = Conf.Entity[key]
    return (type(def) == "table") and def.kind or nil
end
-- 在指定实体位置播一条事件音效；token 用于本机去重（本地先播 + 网络回环）
function S.EntityAt(key, event, x, y, token)
    if Settings.Enabled == false then return false end
    local section = Conf.Entity
    if type(section) ~= "table" or type(key) ~= "string" then return false end
    local def = section[key]
    if type(def) ~= "table" then return false end
    local entry = def[event]
    if entry == nil then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    if token ~= nil then
        token = tostring(token)
        if entitySoundAt[token] ~= nil then return false end
        entitySoundAt[token] = clock
    end
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and Num(sign) == -1 then up = -1 end
    end
    local h = (Num(Settings.EntityVoiceHeight) or 0.7) * Unit()
    return S.PlayAt(entry, x, y + up * h, Settings.Z)
end
-- 本机先播，再发共同事件给其它端。token 相同 → 回环/双通道只响一次。
-- 双通道与自然生成同一口径：目标路径 + 空 filename 广播；两条都失败再直发。
function S.BroadcastEntity(key, event, x, y, token)
    if type(key) ~= "string" or type(event) ~= "string" then return false end
    x, y = Num(x), Num(y)
    if x == nil or y == nil then return false end
    if token == nil then
        token = string.format("%s:%s:%.1f:%.1f:%d", key, event, x, y, math.floor(clock * 1000))
    end
    local played = S.EntityAt(key, event, x, y, token)
    if type(Grid) ~= "table" or type(Grid.Api) ~= "table" then return played end
    local payload = string.format("%s|%s|%.2f|%.2f|%s", key, event, x, y, token)
    local target = (type(MCF_Target) == "function") and MCF_Target("_mcf") or nil
    local sent = false
    if type(Grid.Api.SendEventLater) == "function" then
        local ok, ret = pcall(Grid.Api.SendEventLater, "MCF_EntitySound", payload, target)
        if ok and ret == true then sent = true end
        -- 目标路径入队成功也不代表一定送达（本地文件夹 / 工坊编号路径可能分叉），
        -- 与自然生成同口径：始终再走一次空 filename 广播，收端 token 去重。
        local ok2, ret2 = pcall(Grid.Api.SendEventLater, "MCF_EntitySound", payload, "")
        if ok2 and ret2 == true then sent = true end
    end
    if not sent and type(Grid.Api.SendSyncPacket) == "function" then
        local ok3, ret3 = pcall(Grid.Api.SendSyncPacket, "MCF_EntitySound", payload, "")
        sent = ok3 and ret3 == true
    end
    return played or sent
end
-- 根 script.lua 的 MCF_EntitySound 转进来：params = key|event|x|y|token
function S.OnEntitySound(params)
    local text = tostring(params or "")
    local key, event, xs, ys, token =
        text:match("^([%w_]+)|([%w_]+)|([^|]+)|([^|]+)|([%w_:%-]+)$")
    if key == nil then
        key, event, xs, ys = text:match("^([%w_]+)|([%w_]+)|([^|]+)|([^|]+)$")
        token = nil
    end
    if key == nil then return false end
    return S.EntityAt(key, event, tonumber(xs), tonumber(ys), token)
end
-- 每帧：受击 / 死亡 / 引燃；每只实体到点、且玩家在对应半径内时抽一条待机 say。
local function StepEntityAudio()
    if Settings.Enabled == false then return end
    local list = nil
    if type(data) == "table" and type(data.mcfMobs) == "table" then
        list = data.mcfMobs.list
    end
    if type(list) == "table" then
        local base = math.max(2.0, Num(Settings.EntityAmbientInterval) or 7.0) -- 待机音基础间隔
        local cell = Num(GridGrid ~= nil and GridGrid.cellSize or nil) or 128 -- 一格尺寸
        local viewDim = math.floor(Num(Blocks ~= nil and Blocks.viewDim or nil) or 0) -- 当前视图维度
        local px, py = nil, nil -- 本机人物位置
        if type(mcf_player_pos) == "function" then
            local okP, pos = MCF_Invoke(mcf_player_pos)
            if okP and type(pos) == "table" and pos.ok == true then
                px, py = Num(pos.x), Num(pos.y)
            end
        end
        local id, rec
        for id, rec in pairs(list) do
            if type(rec) == "table" then
                local key = EntityKeyOf(rec.def)
                if key ~= nil then
                    local st = entitySeen[id]
                    if st == nil then
                        st = {
                            hurtFrame = tonumber(rec.hurtFrame),
                            wasAlive = rec.alive == true,
                            fuseStart = tonumber(rec.fuseStart),
                            near = true,
                        }
                        entitySeen[id] = st
                    else
                        local hf = tonumber(rec.hurtFrame)
                        if hf ~= nil and hf ~= st.hurtFrame then
                            st.hurtFrame = hf
                            if rec.alive == true then
                                S.EntityAt(key, "hurt", rec.x, rec.y)
                            end
                        end
                        if rec.alive == true then
                            st.wasAlive = true
                        elseif st.wasAlive == true then
                            st.wasAlive = false
                            S.EntityAt(key, "death", rec.x, rec.y)
                        end
                        local fs = tonumber(rec.fuseStart)
                        if fs ~= st.fuseStart then
                            st.fuseStart = fs
                            if fs ~= nil then S.EntityAt(key, "fuse", rec.x, rec.y) end
                        end
                    end
-- 待机音：每只实体独立计时，进入半径的第一帧先叫一声，之后随机间隔重复
                    if rec.alive == true and px ~= nil and py ~= nil then
                        local kind = EntityKindOf(rec.def)
                        local rx, ry = Num(rec.x), Num(rec.y)
                        if kind ~= nil and rx ~= nil and ry ~= nil
                            and MobDimOf(rec) == viewDim then
                            local radius = (kind == "animal")
                                and (Num(Settings.EntityAnimalRadius) or 2.0)
                                or (Num(Settings.EntityMonsterRadius) or 6.0)
                            radius = radius * cell
                            local dx, dy = rx - px, ry - py
                            local near = (dx * dx + dy * dy) <= radius * radius
                            local due = entityAmbientAt[id]
                            local said = false
                            if due == nil then
                                entityAmbientAt[id] = clock + base * (0.4 + Rand() * 0.7)
                            elseif clock >= due then
                                entityAmbientAt[id] = clock + base * (0.75 + Rand() * 0.5)
                                if near then
                                    S.EntityAt(key, "ambient", rx, ry)
                                    said = true
                                end
                            end
                            if near and st.near ~= true and not said then
                                S.EntityAt(key, "ambient", rx, ry)
                            end
                            st.near = near
                        end
                    else
                        st.near = false
                    end
                end
            end
        end
    end
-- 实体记录删掉后清掉表现记账；token 去重表保留 30 秒足够覆盖回环延迟
    if frameCounter % 250 == 0 then
        local id
        for id in pairs(entitySeen) do
            if type(list) ~= "table" or list[id] == nil then entitySeen[id] = nil end
        end
        local token, at
        for token, at in pairs(entitySoundAt) do
            if clock - (tonumber(at) or 0) > 30 then entitySoundAt[token] = nil end
        end
        local id2
        for id2 in pairs(entityAmbientAt) do
            if type(list) ~= "table" or list[id2] == nil then entityAmbientAt[id2] = nil end
        end
    end
end

local function NearestVillager(x, y)
    if type(data) ~= "table" or type(data.mcfMobs) ~= "table" then return nil end
    if type(list) ~= "table" then return nil end
    local dim = math.floor(Num(Blocks ~= nil and Blocks.viewDim or nil) or 0)
    local cell = Num(GridGrid ~= nil and GridGrid.cellSize or nil) or 128
    local radius = (Num(Settings.VillagerAmbientRadius) or 7.0) * cell
    local best, bestD = nil, nil
    local _, rec
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.alive == true and IsVillagerMob(rec.def)
            and MobDimOf(rec) == dim then
            local rx, ry = Num(rec.x), Num(rec.y)
            if rx ~= nil and ry ~= nil then
                local dx, dy = rx - x, ry - y
                local d = dx * dx + dy * dy
                if d <= radius * radius and (bestD == nil or d < bestD) then
                    best, bestD = { x = rx, y = ry }, d
                end
            end
        end
    end
    return best
end
-- 每帧推进：到点检查一次最近的村民，靠近才播（没有村民也照样推进节拍）
local function StepVillager()
    if Settings.Enabled == false then return false end
    if type(mcf_player_pos) ~= "function" then return false end
    local okP, pos = MCF_Invoke(mcf_player_pos)
    if not okP or type(pos) ~= "table" or pos.ok ~= true then return false end
    local x, y = Num(pos.x), Num(pos.y)
    if x == nil or y == nil then return false end
    if clock < villagerAmbientAt then return false end
    villagerAmbientAt = clock + math.max(0.5, Num(Settings.VillagerAmbientInterval) or 6.0)
    local near = NearestVillager(x, y)
    if near ~= nil and PickPath((Conf.Villager or {}).ambient) ~= nil then
        S.VillagerAt("ambient", near.x, near.y)
    end
    return true
end
function S.Update(frame)
    frameCounter = frameCounter + 1
    local dt = 0.04
    local f = Num(frame)
    if f ~= nil then
        if lastFrame ~= nil then
            if f > lastFrame then
                dt = (f - lastFrame) * 0.04
                if dt > 0.2 then dt = 0.2 end
            elseif f < lastFrame then
                -- 回放定位 / 重进：帧号倒退，不推进计时
                dt = 0
            end
        end
        lastFrame = f
    end
    clock = clock + dt
    ProcessPending()
    ProcessBowPending()
    StepEatLoops()
    StepDrinkLoops()
    StepLavaAmbient()
    StepPortal()
    StepVillager()
    StepEntityAudio()
    if frameCounter % 25 == 0 then
        S.EnsureSubscribed()
        Prune()
    end
end
-- 每局重开 / 清理：运动节拍和一次性冷却全部作废，重新注册事件
function S.Reset()
    states = {}
    oneShotAt = {}
    pending = {}
    eatLoops = {}
    drinkLoops = {}
    bowStates = {}
    bowOneShotAt = {}
    bowPending = {}
    spearOneShotAt = {}
    maceOneShotAt = {}
    lavaAmbientAt = 0
    portalAmbientAt = 0
    portalInsideAt = -1000
    portalInside = false
    villagerAmbientAt = 0
    entitySeen = {}
    entitySoundAt = {}
    entityAmbientAt = {}
    clock = 0
    frameCounter = 0
    lastFrame = nil
    subscribed = false
    subRetryAt = 0
end
-- 只清人物节拍（回放定位时用，不动注册）
function S.ResetMotion()
    states = {}
    oneShotAt = {}
    pending = {}
    eatLoops = {}
    drinkLoops = {}
    bowStates = {}
    bowOneShotAt = {}
    bowPending = {}
    spearOneShotAt = {}
    maceOneShotAt = {}
    lavaAmbientAt = 0
    portalAmbientAt = 0
    portalInsideAt = -1000
    portalInside = false
    villagerAmbientAt = 0
    entitySeen = {}
    entitySoundAt = {}
    entityAmbientAt = {}
end
-- 调试/自检：注册状态、类型表大小、当前跟踪人数
function S.Status()
    local tracked = 0
    local pid
    for pid in pairs(states) do tracked = tracked + 1 end
    local loops = 0
    for _ in pairs(eatLoops) do loops = loops + 1 end
    local drinking = 0
    for _ in pairs(drinkLoops) do drinking = drinking + 1 end
    local bow = 0
    for _ in pairs(bowStates) do bow = bow + 1 end
    return {
        subscribed = subscribed,
        clock = clock,
        tracked = tracked,
        pending = #pending,
        eatLoops = loops,
        drinkLoops = drinking,
        bowStates = bow,
        bowPending = #bowPending,
        bowFirePath = PickPath(S.ResolveBow("fire", nil)),
        typeCount = Conf.TypeCount or 0,
        enabled = Settings.Enabled ~= false,
    }
end
-- 正常情况由 script/02_world_api.lua 注册 mcf_sound_bow / mcf_sound_bow_debug；
-- 但那些文件在 scripts/sound.lua **之后**才装载，而弓事件可能在第一帧就来。
-- 这里就地补一份（02_world_api 那边如果也定义了，会覆盖成同一实现，无害）。
function mcf_sound_bow(args)
    return S.OnBowEvent(args)
end
function mcf_sound_bow_debug(args)
    if type(args) ~= "table" then args = {} end
    return S.BowDebug(args.kind or "fire", args.stage, args.pid)
end
