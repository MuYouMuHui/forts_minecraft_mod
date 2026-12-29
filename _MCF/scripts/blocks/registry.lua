-- blocks/registry.lua —— 方块类型登记表
Blocks.registry = {}
-- id -> 定义
Blocks.byId = {}
-- name -> 定义
Blocks.byName = {}
-- name -> 掉落物定义 { item = "...", count = 1 }
-- 由方块系统统一登记，掉落物模块启动后通过 mcf_api_GetBlockDrops() 同步。
Blocks.drops = {}
Blocks.dropRevision = 0
-- 注册拒绝日志去重表：name -> true，每进程每种名字只打一条
local registerRejectLogged = {}
-- 注册一种方块，返回 true / false
function Blocks.Register(spec)
    if type(spec) ~= "table" then return false end
    local id = spec.id
    local name = spec.name
    if type(id) ~= "number" or type(name) ~= "string" then return false end
    if name == "" then return false end
    local hasById = Blocks.byId[id] ~= nil
    local hasByName = Blocks.byName[name] ~= nil
    if hasById or hasByName then
-- 注册被拒是隐性失效（缺失方块只会表现为"渲染不出来"），日志按 name 去重后打一条
        if registerRejectLogged[name] ~= true then
            registerRejectLogged[name] = true
            if type(Util) == "table" and type(Util.LogBoth) == "function" then
                MCF_Invoke(Util.LogBoth, "[MCF.Block] register reject id=" .. tostring(id)
                    .. " name=" .. tostring(name)
                    .. " byId=" .. tostring(hasById)
                    .. " byName=" .. tostring(hasByName))
            end
        end
        return false
    end
    local drop = nil
    local isGrass = spec.grass == true or name == "grass"
    local isSapling = spec.sapling == true or name:match("_sapling$") ~= nil
    local isSolid = spec.solid
    if type(isSolid) ~= "boolean" then isSolid = not isSapling end
-- 碰撞体高度（格）：1 = 整格实心，0.5 = 半格（床），0 = 不挡人。
-- spec.solidHeight 缺省就是整格；solid = false 的方块恒为 0。
    local solidHeight = 1
    if not isSolid then
        solidHeight = 0
    else
-- 只认数字（字符串形态也接）：别的类型一律当整格，别让 tonumber 抛错
        local rawHeight = nil
        if type(spec.solidHeight) == "number" then
            rawHeight = spec.solidHeight
        elseif type(spec.solidHeight) == "string" then
            rawHeight = tonumber(spec.solidHeight)
        end
        if rawHeight ~= nil and rawHeight == rawHeight then
            if rawHeight <= 0 then
                solidHeight = 0
            elseif rawHeight < 1 then
                solidHeight = rawHeight
            end
        end
    end
-- 方块类型（category）
    local category = spec.category
    if type(category) ~= "string" or category == "" then
        if isGrass then
            category = "grass"
        elseif isSapling then
            category = "sapling"
        elseif name == "dirt" then
            category = "soil"
        elseif name:match("_log$") ~= nil then
            category = "log"
        elseif name:match("_leaves$") ~= nil then
            category = "leaves"
        elseif name:match("_ore$") ~= nil then
            category = "ore"
        elseif name == "stone" or name == "bedrock"
            or name:match("^deepslate") ~= nil then
            category = "rock"
        else
            category = "block"
        end
    end
-- 挖掘类型 / 工具等级
-- tool：这块要什么工具（"pickaxe" / "axe" / "shovel"；nil = 不限）
-- tier：最低工具等级，0 = 空手就能采并且一定掉落
-- 优先级：spec.tool / spec.tier > 按 category + 名字推导 > 空手/0
    local tool = spec.tool
    if type(tool) ~= "string" or tool == "" then tool = nil end
    if tool == nil then
        if category == "ore" or category == "rock" or category == "metal" then
            tool = "pickaxe"
        elseif category == "log" or category == "planks" or category == "functional" then
            tool = "axe"
        elseif category == "soil" or category == "grass" then
            tool = "shovel"
        end
    end
    local tier = tonumber(spec.tier)
    if tier == nil then
        if name == "bedrock" then
            tier = 99  -- 基岩：任何工具都挖不动
        elseif category == "ore" or category == "rock" then
            tier = 1  -- 石头 / 深板岩 / 矿石：至少木镐
        elseif category == "metal" then
            tier = 2  -- 金属压缩块：至少铜镐
        else
            tier = 0  -- 泥土 / 原木 / 树叶 / 木板 …：空手可采
        end
    end
    tier = math.floor(tier)
    if tier < 0 then tier = 0 end
    if spec.drop ~= false then
        local item, count = name, 1
        local explicitItem = false
        if type(spec.drop) == "table" then
            if type(spec.drop.item) == "string" and spec.drop.item ~= "" then
                item = spec.drop.item
                explicitItem = true
            elseif type(spec.drop.name) == "string" and spec.drop.name ~= "" then
                item = spec.drop.name
                explicitItem = true
            end
-- count 支持两种写法：
-- 数字 -> 固定数量
-- {min, max} -> 随机区间（矿石用，原版行为）
            local rawCount = spec.drop.count
            if type(rawCount) == "table" then
                local lo = math.floor(tonumber(rawCount[1]) or tonumber(rawCount.min) or 1)
                local hi = math.floor(tonumber(rawCount[2]) or tonumber(rawCount.max) or lo)
                if lo < 1 then lo = 1 end
                if hi < lo then hi = lo end
                count = { lo, hi }  -- 保留成表，真正的取值在 Blocks.Remove 里
            else
                local n = tonumber(rawCount) or 1
                count = math.max(1, math.floor(n))
            end
        elseif type(spec.drop) == "string" and spec.drop ~= "" then
            item = spec.drop
            explicitItem = true
        end
-- 草方块统一掉泥土：群系模组注册草皮时只写 grass = true，
-- 不用每个群系自己记得写 drop = "dirt"。
        if isGrass and not explicitItem then
            item = "dirt"
        end
        if type(item) == "string" and item ~= "" then
            drop = { item = item, count = count }
        end
    end
    local def = {
        id = id,
        name = name,
        sprite = spec.sprite,
        hardness = spec.hardness,
-- 爆炸抗性（原版《我的世界》口径）：爆炸系统按它判断能不能炸掉这一格。
-- 没填就退回 hardness（原版里大多数方块抗性 == 硬度），负值一律当 0。
        resistance = (tonumber(spec.resistance) ~= nil and tonumber(spec.resistance) >= 0)
            and tonumber(spec.resistance)
            or math.max(0, tonumber(spec.hardness) or 0),
-- 爆炸免疫硬闸：true = 任何爆炸都不破坏这一格（抗性数值再低也炸不掉）
        explosionProof = spec.explosionProof == true,
-- 音效分组：没填就用配置里的默认值（dirt / stone / deepslate）
-- material drives both the mining and the breaking sound
        material = (type(spec.material) == "string" and spec.material ~= "")
            and spec.material
            or Blocks.config.DefaultMaterial,
-- 单个方块可以覆盖分组默认音效；nil = 用 material 的默认值
-- per-block sound override; nil = fall back to material defaults
        mineSound = (type(spec.mineSound) == "string" and spec.mineSound ~= "")
            and spec.mineSound or nil,
        breakSound = (type(spec.breakSound) == "string" and spec.breakSound ~= "")
            and spec.breakSound or nil,
        grass = isGrass,
-- 树苗等装饰方块：默认不参与人物/掉落物碰撞
        sapling = isSapling,
        solid = isSolid,
-- 碰撞体高度（格）：1 = 整格；0.5 = 半格方块（床）；0 = 不挡人
        solidHeight = solidHeight,
-- 透明贴图需要后方矿洞背景垫底：true 时渲染层仍会在这一格后面画背景方块
        background = spec.background == true,
-- 方块类型：见上面的 category 说明（grass / soil / sapling / log / ...）
        category = category,
-- 方块介绍：语言表里的 key（新增方块用；nil = 沿用物品配置表的 description）
        description_key = (type(spec.description_key) == "string" and spec.description_key ~= "")
            and spec.description_key or nil,
-- 支撑白名单：植物类方块（菌 / 菌索 / 苗 / 藤）写在下面这些方块上才存在。
-- Blocks.Remove / Place 在改动支撑格时会把上方不再受支撑的植物一起移除。
        support = (type(spec.support) == "table") and spec.support or nil,
-- 悬挂植物（垂泪藤 / 缠怨藤）：靠上方那一格支撑。上方方块被挖 / 被替换时，
-- 它和它下面挂着的整串藤一起移除。
        hangs = spec.hangs == true,
-- 必须放在实心方块上方：下方格失去实心支撑（拆除或换成非实心）时一并移除。
        restsOnSolid = spec.restsOnSolid == true,
-- 挖掘类型 + 最低工具等级（0 = 空手可采）
        tool = tool,
        tier = tier,
-- 掉落物：方块系统统一登记，掉落物模块不直接认识方块
        drop = drop,
-- 液体标记："water" / "lava"；nil = 普通方块
        liquid = (type(spec.liquid) == "string" and spec.liquid ~= "")
            and spec.liquid or nil,
-- 帧动画：{ frames = 帧数, frametime = 每帧 MC tick 数 }；nil = 静态贴图
        anim = (type(spec.anim) == "table" and type(spec.anim.frames) == "number")
            and {
                frames = math.floor(spec.anim.frames),
                frametime = tonumber(spec.anim.frametime) or 2,
            }
            or nil,
    }
    Blocks.registry[#Blocks.registry + 1] = def
    Blocks.byId[id] = def
    Blocks.byName[name] = def
    if drop ~= nil then
        local dc = drop.count
        Blocks.drops[name] = { item = drop.item, count = type(dc) == "table" and { dc[1], dc[2] } or dc }
        Blocks.dropRevision = (Blocks.dropRevision or 0) + 1
    end
    return true
end
-- 按 id 取定义，没有返回 nil
function Blocks.Get(id)
    return Blocks.byId[id]
end
-- 按名字取定义，没有返回 nil
function Blocks.Find(name)
    return Blocks.byName[name]
end
-- 按名字取 id，没有返回 0
function Blocks.IdOf(name)
    local def = Blocks.byName[name]
    if def == nil then return 0 end
    return def.id
end
-- 贴图名，没有返回 nil
function Blocks.SpriteOf(id)
    local def = Blocks.byId[id]
    if def == nil then return nil end
    return def.sprite
end
-- 方块类型（category）：id / 定义表 / 名字都行，取不到返回 nil
function Blocks.Category(ref)
    local def = nil
    if type(ref) == "table" then
        def = ref
    elseif type(ref) == "number" then
        def = Blocks.byId[ref]
    elseif type(ref) == "string" then
        def = Blocks.byName[ref]
    end
    if def == nil then return nil end
    return def.category
end
-- 挖掘类型 / 工具等级查询
-- ref 可以是方块定义表 / 数字 id / 方块名，内部统一解析成定义表。
local function ResolveDef(ref)
    if type(ref) == "table" then return ref end
    if type(ref) == "number" then return Blocks.byId[ref] end
    if type(ref) == "string" then return Blocks.byName[ref] end
    return nil
end
Blocks.ResolveDef = ResolveDef
-- 羊毛类型方块（16 色）：剪刀快速破坏与音效分组都靠它识别
function Blocks.IsWool(ref)
    local def = ResolveDef(ref)
    if def == nil then return false end
    return def.category == "wool" or def.material == "wool"
end
-- 这一块要什么工具挖（nil = 不限工具）
function Blocks.ToolOf(ref)
    local def = ResolveDef(ref)
    if def == nil then return nil end
    return def.tool
end
-- 这一块需要的最低工具等级（0 = 空手可采）
function Blocks.TierOf(ref)
    local def = ResolveDef(ref)
    if def == nil then return 0 end
    return math.floor(tonumber(def.tier) or 0)
end
function Blocks.CanHarvest(ref, tool, tier)
    local def = ResolveDef(ref)
    if def == nil then return true end
    local need = math.floor(tonumber(def.tier) or 0)
    if need <= 0 then return true end
    local needTool = def.tool
    if type(needTool) == "string" and needTool ~= "" then
        if tool ~= needTool then return false end
    end
    local have = math.floor(tonumber(tier) or 0)
    return have >= need
end
-- 挖掘速度倍率
-- 类型对 -> config.TierSpeed[tier]；类型不对 -> config.WrongToolSpeed；
-- 剑 -> config.SwordSpeed（剑能挖，但不是正确工具）；
-- 等级不够 = 挖不动（方块不删除，落格由 actions_sync.lua 拒绝，见 C-DROP@1）。
function Blocks.SpeedMultiplier(ref, tool, tier)
    local def = ResolveDef(ref)
    local isWool = Blocks.IsWool(ref)
    local mult = 1
    -- 剪刀快速破坏羊毛：倍率取 config/blocks.lua 的 Shears.WoolMultiplier。
    -- 羊毛 tier = 0（空手可采），剪刀直接给高速，不再走 CanHarvest 的等级判定。
    if isWool and tool == "shears" then
        local sc = (type(Blocks.config) == "table") and Blocks.config.Shears or nil
        mult = tonumber(sc and sc.WoolMultiplier) or 34
        if mult < 1 then mult = 1 end
    else
        local isSword = (tool == "sword")
        if isSword then
            local ss = tonumber(Blocks.config.SwordSpeed)
            if ss ~= nil and ss > 0 then mult = ss end
        elseif def ~= nil and type(def.tool) == "string" and def.tool ~= "" then
            if tool == def.tool then
                local speeds = Blocks.config.TierSpeed or {}
                local t = math.floor(tonumber(tier) or 0)
                local m = tonumber(speeds[t])
                if m ~= nil and m > 0 then mult = m end
            else
                mult = tonumber(Blocks.config.WrongToolSpeed) or 0.35
            end
        end
        if mult > 1 and not isSword and not Blocks.CanHarvest(def, tool, tier) then
            mult = 1
        end
    end
    -- 羊毛整体加速（config/blocks.lua 的 WoolSpeedBonus）：剪刀与空手等所有
    -- 工具口径最后统一乘一次，倍率对"挖羊毛要多久"线性生效。
    if isWool then
        local bonus = tonumber((type(Blocks.config) == "table")
            and Blocks.config.WoolSpeedBonus)
        if bonus ~= nil and bonus > 0 then mult = mult * bonus end
    end
    return mult
end
function Blocks.CanPlantSapling(belowType)  -- 方块集合判断是否允许PlantSapling 用于registry
    local below = nil
    if type(belowType) == "number" and belowType ~= 0 then
        below = Blocks.byId[belowType]
    end
    if below == nil then return false end
    local cat = below.category
    if cat == "grass" then return true end
    if cat == "soil" then return true end
-- 兜底：草皮标记 / 名字严格叫 dirt 也算
    if below.grass == true then return true end
    if below.name == "dirt" then return true end
    return false
end
-- 下一个可用的方块 id（群系模组注册方块时用，从当前最大 id + 1 开始）
function Blocks.NextId()
    local maxId = 0
    for id in pairs(Blocks.byId) do
        if id > maxId then maxId = id end
    end
    return maxId + 1
end
-- 自动分配 id 注册（给跨模组注册用：模块不需要知道框架的 id 规划）
-- spec 不带 id 时自动取 Blocks.NextId()
-- 同名方块重复注册要返回「原来那个 id」，不能返回 0：
-- 方块表是进程级常驻的（模组脚本只加载一次），但别的模组可能每局重开都会
-- 「全是 0 的 id 数组」，`B.IsReady()` 永远为假 —— 第一局正常，第二局开始
-- 草皮表就交不出来，加载界面停在「创建地形」（这就是实机日志里
-- `grassmap: blocks not ready biomes=7 specs=28` 刷屏的原因）。
function Blocks.AutoRegister(spec)
    if type(spec) ~= "table" then return 0 end
    local name = spec.name
    if type(name) == "string" and name ~= "" then
        local existing = Blocks.byName[name]
        if existing ~= nil then return existing.id end
    end
    local copy = {}
    for key, value in pairs(spec) do copy[key] = value end
    if type(copy.id) ~= "number" then copy.id = Blocks.NextId() end
    if Blocks.Register(copy) then return copy.id end
-- 同名但 byName 里没有（id 撞车）：再按名字查一次，尽量不丢
    local again = Blocks.byName[name]
    if again ~= nil then return again.id end
    return 0
end
-- 已注册方块数量
function Blocks.Count()
    return #Blocks.registry
end
-- 已注册方块名字拼成的字符串（日志用）
function Blocks.Names()
    local parts = {}
    for _, def in ipairs(Blocks.registry) do
        parts[#parts + 1] = def.name
    end
    return table.concat(parts, ",")
end
-- 草皮（草方块由群系模组注册，框架只认"草皮标记"）
-- 现在草皮的贴图归群系模组：每个群系注册自己的草方块（带 grass = true），
-- 框架铺地表时按列问 Terrain.Sample.GrassFor(col) 要这一列该用哪种草。
-- 这种方块算不算草皮
function Blocks.IsGrassType(id)
    local def = Blocks.byId[id]
    if def == nil then return false end
    return def.grass == true or def.name == "grass"
end
-- 默认草皮 id：取第一个带 grass 标记的方块；一个都没注册返回 0
function Blocks.DefaultGrassId()
    for _, def in ipairs(Blocks.registry) do
        if def.grass == true or def.name == "grass" then return def.id end
    end
    return 0
end
-- 一共有几种草皮（群系模组注册了几种草）
function Blocks.GrassTypeCount()
    local count = 0
    for _, def in ipairs(Blocks.registry) do
        if def.grass == true or def.name == "grass" then count = count + 1 end
    end
    return count
end
-- 所有草皮方块加起来的格子数（HUD 用）
function Blocks.CountGrass()
    local total = 0
    for _, def in ipairs(Blocks.registry) do
        if def.grass == true or def.name == "grass" then
            total = total + Blocks.CountType(def.id)
        end
    end
    return total
end
-- 基础方块登记
Blocks.Register({
    id = 2,
    name = "dirt",
    sprite = "MCF_BLOCK_DIRT",
    hardness = 0.5,
    material = "dirt",
})
-- 石头：泥土层下面的岩石层 / stone, the rock layer under the soil
Blocks.Register({
    id = 3,
    name = "stone",
    sprite = "MCF_BLOCK_STONE",
    hardness = 1.5,
    resistance = 6.0,
    material = "stone",
    drop = "cobblestone",
})
-- 深板岩顶面：和石头穿插带里，一块深板岩朝上的那一格用它
-- 深板岩块上面压着石头时换成这一张，看起来像矿层断面
-- top face of a deepslate patch, used when the cell above is not deepslate
Blocks.Register({
    id = 4,
    name = "deepslate_top",
    sprite = "MCF_BLOCK_DEEPSLATE_TOP",
    hardness = 3.0,
    resistance = 6.0,
    material = "deepslate",
    drop = "cobbled_deepslate",
})
-- 深板岩：岩石层深处的整块深板岩 / deepslate, the deep rock layer
Blocks.Register({
    id = 5,
    name = "deepslate",
    sprite = "MCF_BLOCK_DEEPSLATE",
    hardness = 3.0,
    resistance = 6.0,
    material = "deepslate",
    drop = "cobbled_deepslate",
})
-- 基岩：世界最底层，厚度 2~3 格、边缘参差
-- 但仍然是普通方块，能渲染、能被透视看到，不会在引擎里变成特殊实体
Blocks.Register({
    id = 6,
    name = "bedrock",
    sprite = "MCF_BLOCK_BEDROCK",
    hardness = 36000.0,
    resistance = 3600000.0,
    material = "stone",
})
-- 补齐的方块：原石 / 木板 / 矿物压缩块
local EXTRA_BLOCKS = {
-- 原石：岩石挖掉后的掉落物，也能再放回去当建材
    { id = 7, name = "cobblestone", sprite = "MCF_BLOCK_COBBLESTONE",
      hardness = 2.0, resistance = 6.0, material = "stone", category = "rock" },
    { id = 8, name = "cobbled_deepslate", sprite = "MCF_BLOCK_COBBLED_DEEPSLATE",
      hardness = 3.5, resistance = 6.0, material = "deepslate", category = "rock" },
-- 木板：7 个群系各一种（名字和群系前缀对应，合成模块按原木 -> 木板配对）
    { id = 9, name = "oak_planks", sprite = "MCF_BLOCK_OAK_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 18, name = "spruce_planks", sprite = "MCF_BLOCK_SPRUCE_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 19, name = "birch_planks", sprite = "MCF_BLOCK_BIRCH_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 28, name = "jungle_planks", sprite = "MCF_BLOCK_JUNGLE_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 29, name = "acacia_planks", sprite = "MCF_BLOCK_ACACIA_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 30, name = "dark_oak_planks", sprite = "MCF_BLOCK_DARK_OAK_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
    { id = 31, name = "cherry_planks", sprite = "MCF_BLOCK_CHERRY_PLANKS",
      hardness = 2.0, resistance = 3.0, material = "dirt", category = "planks" },
-- 矿物压缩块：合成模块的“9 合 1 / 1 拆 9”配方产物
    { id = 32, name = "iron_block", sprite = "MCF_BLOCK_IRON_BLOCK", tier = 2,
      hardness = 5.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 33, name = "gold_block", sprite = "MCF_BLOCK_GOLD_BLOCK", tier = 3,
      hardness = 3.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 34, name = "copper_block", sprite = "MCF_BLOCK_COPPER_BLOCK", tier = 2,
      hardness = 3.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 35, name = "coal_block", sprite = "MCF_BLOCK_COAL_BLOCK", tier = 1,
      hardness = 5.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 36, name = "diamond_block", sprite = "MCF_BLOCK_DIAMOND_BLOCK", tier = 3,
      hardness = 5.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 37, name = "emerald_block", sprite = "MCF_BLOCK_EMERALD_BLOCK", tier = 3,
      hardness = 5.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 38, name = "lapis_block", sprite = "MCF_BLOCK_LAPIS_BLOCK", tier = 3,
      hardness = 3.0, resistance = 3.0, material = "stone", category = "metal" },
    { id = 39, name = "redstone_block", sprite = "MCF_BLOCK_REDSTONE_BLOCK", tier = 3,
      hardness = 5.0, resistance = 6.0, material = "stone", category = "metal" },
    { id = 45, name = "netherite_block", sprite = "MCF_BLOCK_NETHERITE_BLOCK", tier = 5,
      hardness = 50.0, resistance = 1200.0, material = "stone", category = "metal" },
-- 功能方块：右键打开对应 GUI（注册在 _MCF_functions 的功能方块表里）
    { id = 40, name = "crafting_table", sprite = "MCF_BLOCK_CRAFTING_TABLE",
      hardness = 2.5, material = "dirt", category = "functional" },
    { id = 41, name = "furnace", sprite = "MCF_BLOCK_FURNACE",
      hardness = 3.5, resistance = 6.0, material = "stone", category = "functional",
      tool = "pickaxe", tier = 1 },
-- 燃烧中的熔炉：和 furnace 是同一种方块的两个外观状态。
-- 挖掉掉 furnace（物品），不单独出现在物品表里。
    { id = 42, name = "furnace_lit", sprite = "MCF_BLOCK_FURNACE_LIT",
      hardness = 3.5, resistance = 6.0, material = "stone", category = "functional",
      tool = "pickaxe", tier = 1, drop = "furnace" },
-- 普通箱子：单格，不会像原版那样和旁边的箱子拼成大箱子。
-- 木制 -> 默认工具是斧；右键打开 27 格存储界面。
    { id = 43, name = "chest", sprite = "MCF_BLOCK_CHEST",
      hardness = 2.5, material = "dirt", category = "functional", tool = "axe" },
-- 末影箱：外观是石头质感，内容按玩家各自独立的一份仓库（不随方块放置位置变化）。
-- 掉落方块本身；拆掉不会清空仓库（仓库存在玩家一侧，见 _MCF_world 的 EnderState）。
-- 爆炸抗性 22.5 为原版数值：TNT（阈值 12）与火焰弹（阈值 3）都炸不掉。
    { id = 44, name = "ender_chest", sprite = "MCF_BLOCK_ENDER_CHEST",
      hardness = 2.5, resistance = 22.5, explosionProof = true,
      material = "stone", category = "functional",
      tool = "pickaxe", tier = 1 },
-- 水 / 岩浆：静态液体方块（不会流动扩散）。
-- solid=false：人物和掉落物直接穿过；不可挖、无掉落。
    { id = 46, name = "water", sprite = "MCF_BLOCK_WATER",
      hardness = 360000.0, resistance = 100.0, material = "stone", category = "liquid",
      tool = "pickaxe", tier = 99, solid = false, liquid = "water",
      drop = false },
    { id = 47, name = "lava", sprite = "MCF_BLOCK_LAVA",
      hardness = 360000.0, resistance = 100.0, material = "stone", category = "liquid",
      tool = "pickaxe", tier = 99, solid = false, liquid = "lava",
      drop = false },
-- 黑曜石：水浇到岩浆源时生成；流动岩浆被水浇到则变成圆石（规则在 fluid.lua）。
-- 50 硬度 + tier 5 = 和原版一致，钻石镐及以上才挖得下（否则不给掉落）。
    { id = 62, name = "obsidian", sprite = "MCF_BLOCK_OBSIDIAN",
      hardness = 50.0, resistance = 1200.0, material = "stone", category = "rock",
      tool = "pickaxe", tier = 5, drop = "obsidian" },
}
for i = 1, #EXTRA_BLOCKS do
    Blocks.Register(EXTRA_BLOCKS[i])
end
-- id 62 万一被别的模组先占了，就顺延到下一个空号，黑曜石必须存在
if Blocks.byName["obsidian"] == nil then
    Blocks.AutoRegister({
        name = "obsidian",
        sprite = "MCF_BLOCK_OBSIDIAN",
        hardness = 50.0,
        resistance = 1200.0,
        material = "stone",
        category = "rock",
        tool = "pickaxe",
        tier = 5,
        drop = "obsidian",
    })
end
-- 末地石：起床战争商店方块，原版数值（硬度 3.0 / 爆炸抗性 9.0 / 任意镐）。
-- 用 AutoRegister 自动排号，避免和床 / 羊毛的自动段相撞。
if Blocks.byName["end_stone"] == nil then
    Blocks.AutoRegister({
        name = "end_stone",
        sprite = "MCF_BLOCK_END_STONE",
        hardness = 3.0,
        resistance = 9.0,
        material = "stone",
        category = "rock",
        tool = "pickaxe",
        tier = 1,
        drop = "end_stone",
    })
end
-- 沙子 / 玻璃：药水瓶的原料，同时也是可放置方块
-- 沙子原版硬度 0.5、不受重力（Forts 是 2D 侧视，不做坠落方块）
Blocks.AutoRegister({
    name = "sand",
    sprite = "MCF_BLOCK_SAND",
    hardness = 0.5,
    resistance = 0.5,
    material = "sand",
    category = "block",
    tier = 0,
})
-- 玻璃：原版硬度 0.3、抗性 0.3，空手可采，砸碎不掉落自身
Blocks.AutoRegister({
    name = "glass",
    sprite = "MCF_BLOCK_GLASS",
    hardness = 0.3,
    resistance = 0.3,
    material = "glass",
    category = "block",
    tier = 0,
})
-- 冰：可放置方块（这样物品栏里能显示等距立方体图标）
-- 原版硬度 0.5、空手可采，光滑易滑（这里不做滑行，只保证可放可挖）
Blocks.AutoRegister({
    name = "ice",
    sprite = "MCF_BLOCK_ICE",
    hardness = 0.5,
    resistance = 0.5,
    material = "glass",
    category = "block",
    tier = 0,
    drop = "ice",
})
-- 酿造相关方块：蜘蛛网 / 黏液块 / 酿造台
-- 全部走 AutoRegister（同名幂等、自动排号），不与床 / 羊毛的自动段相撞。
-- 蜘蛛网：碰上去减速，空手可拆（原版 4 / 4）；solid = false 不挡人只挡视线。
Blocks.AutoRegister({
    name = "cobweb",
    sprite = "MCF_BLOCK_COBWEB",
    hardness = 4.0,
    resistance = 4.0,
    material = "wool",
    category = "block",
    solid = false,
    tier = 0,
})
-- 黏液块：踩上去弹跳，硬度 0（原版一碰就碎）
Blocks.AutoRegister({
    name = "slime_block",
    sprite = "MCF_BLOCK_SLIME_BLOCK",
    hardness = 0.0,
    resistance = 0.0,
    material = "wool",
    category = "block",
    tier = 0,
})
-- 酿造台：功能方块，右键开酿造界面（见 modules/potions）
Blocks.AutoRegister({
    name = "brewing_stand",
    sprite = "MCF_BLOCK_BREWING_STAND",
    hardness = 0.5,
    resistance = 0.5,
    material = "stone",
    category = "functional",
    tool = "pickaxe",
    tier = 0,
    drop = "brewing_stand",
})
-- 床：16 色 × 头/脚 × 2 个朝向 = 64 种方块
-- 一张床是**两格**（床头 + 床尾），但玩家手上只有一件物品 <color>_bed：
-- · 放置 / 拆除 / 两格联动在 scripts/blocks/bed.lua（Blocks.Bed）
-- · 这里只负责方块本身（贴图 / 挖掘 / 掉落）
-- 为什么要按朝向拆成两种方块：Forts 是侧面视角，床的侧视贴图带方向
-- （床腿/枕头画在某一侧）。只注册一种的话，朝左摆时腿部会跑到两格交界处、
-- 另一端悬空。所以 <color>_bed_head / <color>_bed_foot 是"床头在东"的一组，
-- <color>_bed_head_west / <color>_bed_foot_west 是"床头在西"的镜像组，
-- 放置时按玩家朝向选一组，两个朝向看起来都是完整的床。
-- · 硬度 0.2、空手可采（tool = nil, tier = 0）：床是软质家具，比泥土（0.5）
-- 还软得多，空手约 0.33 秒拆掉（0.2 / MiningSpeed 0.6），也不该要工具
-- · 碰撞体只有**下半格**（solidHeight = 0.5）：床贴图画在格子下方，人和掉落物
-- 站/压在床面上，上半格可以正常穿过（弓箭不再被看不见的整格拦下）
-- · drop 指向**床物品**（<color>_bed）而不是方块名：拆掉任意一半都只掉一件床，
-- 另一半由 Blocks.Bed 静默移除，不会一次掉两件
-- · 用 AutoRegister：同名幂等、自动分配 id（当前最大 id 是 62，从 63 起顺延）
local BED_COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
-- 形态：{ 部件, 方块名后缀, 精灵名后缀 }
-- 默认组（不带后缀）= 床头在东，名字保持原样，旧存档 / 起床战争布点都还认
local BED_SHAPES = {
    { "head", "", "" },
    { "foot", "", "" },
    { "head", "_west", "_WEST" },
    { "foot", "_west", "_WEST" },
}
local bedMade = 0
for i = 1, #BED_COLORS do
    local color = BED_COLORS[i]
    for _, shape in ipairs(BED_SHAPES) do
        local kind, nameSuffix, spriteSuffix = shape[1], shape[2], shape[3]
        local name = color .. "_bed_" .. kind .. nameSuffix
        local sprite = "MCF_BLOCK_BED_" .. string.upper(color) .. "_"
            .. string.upper(kind) .. spriteSuffix
        local existed = Blocks.byName[name] ~= nil
        if Blocks.AutoRegister({
            name = name,
            sprite = sprite,
            hardness = 0.2,
-- 床是木制家具：material 决定踩踏 / 挖掘 / 破坏的音效分组（config/sound.lua 的
-- C.MaterialTypes）。写成 dirt 会让床沿用泥土的沙砾声。
            material = "wood",
            category = "functional",
            tool = nil,
            tier = 0,
            solidHeight = 0.5,
            drop = color .. "_bed",
        }) ~= 0 and not existed then
            bedMade = bedMade + 1
        end
    end
end
if type(Util) == "table" and type(Util.Log) == "function" then
    MCF_Invoke(Util.Log, "beds registered: " .. tostring(bedMade) .. " / 32")
end
-- 羊毛：16 色（需求：注册羊毛方块 / 剪刀快速破坏 / 方块介绍）
-- · material = category = "wool"：音效由 config/sound.lua 的 C.BlockTypes 映射到
-- wool 组，place / break / mine 复用既有 Grid.Sound.Block 通路，调用方零改动。
-- · tier = 0 空手也能挖；tool = "shears" 是"正确工具"标记，
-- 真正的高速由 Blocks.SpeedMultiplier 的剪刀分支给出。
-- · drop 指向自身物品名，mcf_api_GetBlockDrops 自动取 MCF_ICON_<NAME> 贴图。
-- · description_key 指向语言表；tooltip 在没有物品介绍时回退显示方块介绍。
-- · 一律 AutoRegister：同名幂等、自动分配 id，不与 64 种床方块撞段。
local WOOL_COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
local woolMade = 0
for i = 1, #WOOL_COLORS do
    local color = WOOL_COLORS[i]
    local name = color .. "_wool"
    local existed = Blocks.byName[name] ~= nil
    if Blocks.AutoRegister({
        name = name,
        sprite = "MCF_BLOCK_" .. string.upper(color) .. "_WOOL",
        hardness = 0.8,
        material = "wool",
        category = "wool",
        tool = "shears",
        tier = 0,
        solid = true,
        solidHeight = 1,
        drop = name,
        description_key = "mcf_block_wool_" .. color,
    }) ~= 0 and not existed then
        woolMade = woolMade + 1
    end
end
if type(Util) == "table" and type(Util.Log) == "function" then
    MCF_Invoke(Util.Log, "wool registered: " .. tostring(woolMade) .. " / 16")
end
-- TNT：爆炸方块
-- · 硬度 0（原版口径：几乎瞬挖）；爆炸抗性 0 = 任何爆炸都能炸掉它；
-- 爆炸半径里的 TNT 会被点燃连锁（引爆逻辑在 scripts/explosion.lua）。
-- · 引爆方式按模式配置（config/explosion.lua）：放置即燃 / 打火石左键点燃 /
-- 饥饿游戏右键扔出。
-- · 用 AutoRegister：同名幂等、自动分配 id，与床 / 羊毛的自动段不撞。
if Blocks.byName["tnt"] == nil then
    Blocks.AutoRegister({
        name = "tnt",
        sprite = "MCF_BLOCK_TNT",
        hardness = 0.0,
        resistance = 0.0,
        material = "dirt",
        tool = nil,
        tier = 0,
    })
end
-- 苔石：地牢墙体用的圆石苔藓变种。原版 2.0 / 6.0，木镐起，掉落自身。
-- 放在床 / 羊毛 / TNT 之后 AutoRegister：不挤动这些既有方块的 id。
if Blocks.byName["mossy_cobblestone"] == nil then
    Blocks.AutoRegister({
        name = "mossy_cobblestone",
        sprite = "MCF_BLOCK_MOSSY_COBBLESTONE",
        hardness = 2.0,
        resistance = 6.0,
        material = "stone",
        category = "rock",
        tool = "pickaxe",
        tier = 1,
        drop = "mossy_cobblestone",
    })
end
-- 流动液体变体：扩散等级直接编码成方块类型（water_f7..f1 / water_fall）——
-- 等级数据跟着方块同步/日志/渲染管线走，中途加入重放、跨端广播、帧动画全免费。
-- 命名约定：<liquid>_f<N>（N = 剩余扩散功率，越大离源头越近）、<liquid>_fall（下落，全功率）。
-- 流动中的液体和源头一样用静态贴图（渲染层按 liquid 标记统一选图）。
-- 模拟规则在 scripts/blocks/fluid.lua；源头 = 上面注册的 water / lava 本体。
local function RegisterFluidVariants(liquid, spread, sprite, startId)
    local function RegisterOne(id, name)
        Blocks.Register({
            id = id,
            name = name,
            sprite = sprite,
            hardness = 360000.0, resistance = 100.0, material = "stone", category = "liquid",
            tool = "pickaxe", tier = 99, solid = false, liquid = liquid,
            drop = false,
        })
    end
    for i = 1, spread do
        RegisterOne(startId + i - 1, liquid .. "_f" .. tostring(i))
    end
    RegisterOne(startId + spread, liquid .. "_fall")
end
-- water_f1..f7 = 48..54，water_fall = 55；lava_f1..f3 = 56..58，lava_fall = 59
-- 保留注册只为旧存档/编辑日志兼容（世界里残留的旧格能正常渲染/被撤除）。
RegisterFluidVariants("water", 7, "MCF_BLOCK_WATER_FLOW", 48)
RegisterFluidVariants("lava", 3, "MCF_BLOCK_LAVA_FLOW", 56)
-- v2 流动液体：单一流动类型（可达范围由 fluid.lua 的 BFS 重算决定）
Blocks.Register({
    id = 60, name = "water_flow", sprite = "MCF_BLOCK_WATER_FLOW",
    hardness = 360000.0, resistance = 100.0, material = "stone", category = "liquid",
    tool = "pickaxe", tier = 99, solid = false, liquid = "water",
    drop = false,
})
Blocks.Register({
    id = 61, name = "lava_flow", sprite = "MCF_BLOCK_LAVA_FLOW",
    hardness = 360000.0, resistance = 100.0, material = "stone", category = "liquid",
    tool = "pickaxe", tier = 99, solid = false, liquid = "lava",
    drop = false,
})
-- 火把：非实心照明方块，空手可挖并掉落自身
if Blocks.byName["torch"] == nil then
    Blocks.AutoRegister({
        name = "torch",
        sprite = "MCF_BLOCK_TORCH",
        hardness = 0.05,
        resistance = 0.0,
        material = "wood",
        category = "block",
        tool = nil,
        tier = 0,
        solid = false,
        restsOnSolid = true,
        drop = "torch",
    })
end
-- 梯子：可穿透的攀爬方块。solid = false 不挡路，玩家脚本按方块名识别后允许向上爬
-- （scripts/rig/control.lua 的梯子段）；原版硬度 0.4、斧类最快、掉自身
-- ★ 放在注册表末尾：AutoRegister 按调用顺序排号，插在中间会让后面所有自动分配的
--   方块 id 整体后移，旧存档里的方块会被读成别的方块。
if Blocks.byName["ladder"] == nil then
    Blocks.AutoRegister({
        name = "ladder",
        sprite = "MCF_BLOCK_LADDER",
        hardness = 0.4,
        resistance = 0.4,
        material = "wood",
        category = "functional",
        tool = "axe",
        tier = 0,
        solid = false,
        drop = "ladder",
    })
end
if Blocks.byName["pumpkin"] == nil then
    Blocks.AutoRegister({
        name = "pumpkin",
        sprite = "MCF_BLOCK_PUMPKIN",
        hardness = 1.0,
        resistance = 1.0,
        material = "wood",
        category = "block",
        tool = "axe",
        tier = 0,
        solid = true,
        solidHeight = 1,
        drop = "pumpkin",
    })
end
if Blocks.byName["melon"] == nil then
    Blocks.AutoRegister({
        name = "melon",
        sprite = "MCF_BLOCK_MELON",
        hardness = 1.0,
        resistance = 1.0,
        material = "wood",
        category = "block",
        tool = "axe",
        tier = 0,
        solid = true,
        solidHeight = 1,
        drop = { item = "melon_slice", count = { 3, 7 } },
    })
end
-- 16 色混凝土：城市主题的建材，按固定顺序追加在末尾（顺序即自动 id 顺序）
do
    local colors = { "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
        "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black" }
    for i = 1, #colors do
        local colorName = colors[i] -- 当前颜色名
        if Blocks.byName[colorName .. "_concrete"] == nil then
            Blocks.AutoRegister({
                name = colorName .. "_concrete",
                sprite = "MCF_BLOCK_" .. string.upper(colorName) .. "_CONCRETE",
                hardness = 1.8,
                resistance = 1.8,
                material = "stone",
                category = "block",
                tool = "pickaxe",
                tier = 0,
                solid = true,
                solidHeight = 1,
                drop = colorName .. "_concrete",
            })
        end
    end
end
if Blocks.byName["jack_o_lantern"] == nil then
    Blocks.AutoRegister({
        name = "jack_o_lantern",
        sprite = "MCF_BLOCK_JACK_O_LANTERN",
        hardness = 1.0,
        resistance = 1.0,
        material = "wood",
        category = "block",
        tool = "axe",
        tier = 0,
        solid = true,
        solidHeight = 1,
        drop = "jack_o_lantern",
    })
end
-- 主世界自然结构依赖的方块：末地传送门框架（带眼） / 龙蛋。
-- 以前放在可选拓展 _MCF_end 里，玩家没启用末地拓展时主世界结构会全部回退成
-- 黑曜石 / 深板岩原石；挪到核心并在表尾追加，保证总是注册且不打乱旧存档 id。
-- 末地拓展启用后仍会按同名幂等注册（AutoRegister 直接返回已有 id）。
if Blocks.byName["dragon_egg"] == nil then
    Blocks.AutoRegister({
        name = "dragon_egg",
        sprite = "MCF_BLOCK_DRAGON_EGG",
        hardness = 3.0,
        resistance = 9.0,
        material = "stone",
        category = "block",
        tool = "pickaxe",
        tier = 1,
        solid = true,
        solidHeight = 1,
        drop = "dragon_egg",
    })
end
if Blocks.byName["end_portal_frame"] == nil then
    Blocks.AutoRegister({
        name = "end_portal_frame",
        sprite = "MCF_BLOCK_END_PORTAL_FRAME",
        hardness = 50.0,
        resistance = 1200.0,
        material = "stone",
        category = "block",
        tool = "pickaxe",
        tier = 5,
        solid = true,
        solidHeight = 1,
        background = true,
        explosionProof = true,
        drop = "end_portal_frame",
    })
end
if Blocks.byName["end_portal_frame_eye"] == nil then
    Blocks.AutoRegister({
        name = "end_portal_frame_eye",
        sprite = "MCF_BLOCK_END_PORTAL_FRAME_EYE",
        hardness = 50.0,
        resistance = 1200.0,
        material = "stone",
        category = "block",
        tool = "pickaxe",
        tier = 5,
        solid = true,
        solidHeight = 1,
        background = true,
        explosionProof = true,
        drop = "end_portal_frame_eye",
    })
end
-- 接线到统一注册器 ----------------------------------------------------------
-- 外部模组写 mcf_register_block{ id="mymod:marble", hardness=2.5 } 之后，
-- 内容落到这里，变成一个真正的方块类型（自动分配数字 id，同名幂等）。
-- 注册器可能比本文件晚载入，所以两边都试：现在有就现在接，没有就等
-- MCFRegistry 载入后由它重放 PENDING。
local function BlockSink(rec)
    if type(rec) ~= "table" then return false, "记录不是表" end
    local name = rec.id
    if type(name) ~= "string" or name == "" then return false, "缺 id" end
    local id = Blocks.AutoRegister({
        name = name,
        sprite = rec.sprite,
        hardness = rec.hardness,
        resistance = rec.resistance,
        explosionProof = rec.explosionProof,
        material = rec.material,
        tool = rec.tool,
        tier = rec.tier,
        solid = rec.solid,
-- 碰撞体高度（1 = 整格；0.5 = 半格）；外部模组不写就是整格
        solidHeight = rec.solidHeight,
        category = rec.category,
        drop = rec.drop,
        grass = rec.grass,
        sapling = rec.sapling,
        mineSound = rec.mineSound,
        breakSound = rec.breakSound,
    })
    if id == 0 then return false, "Blocks.AutoRegister 拒绝了 " .. name end
    rec.blockId = id -- 回填数字 id，别的系统要用
    return true
end
Blocks.RegistrySink = BlockSink
if type(MCFRegistry) == "table" and type(MCFRegistry.AddSink) == "function" then
    MCFRegistry.AddSink("block", BlockSink)
end
-- 把内置方块登记进统一注册器（只登记，不重放，避免二次注册）。
-- 外部模组查 mcf_registry_list("block") 能看到全部条目和自己的那些。
if type(MCFRegistry) == "table" and type(MCFRegistry.Internal) == "table"
    and type(MCFRegistry.Internal.ImportMany) == "function" then
    local builtin = {}
    local i
    for i = 1, #Blocks.registry do
        local def = Blocks.registry[i]
        local dc = def.drop and def.drop.count
        local dropCopy = def.drop and { item = def.drop.item, count = type(dc) == "table" and { dc[1], dc[2] } or dc } or def.drop
        builtin[#builtin + 1] = {
            id = def.name, -- 注册器用名字当 id，数字 id 放在 blockId 里
            sprite = def.sprite,
            hardness = def.hardness,
            resistance = def.resistance,
            explosionProof = def.explosionProof,
            material = def.material,
            mineSound = def.mineSound,
            breakSound = def.breakSound,
            grass = def.grass,
            sapling = def.sapling,
            solid = def.solid,
            solidHeight = def.solidHeight,
            category = def.category,
            tool = def.tool,
            tier = def.tier,
            drop = dropCopy,
            blockId = def.id,
        }
    end
    MCF_Invoke(MCFRegistry.Internal.ImportMany, "block", builtin, "builtin")
end
