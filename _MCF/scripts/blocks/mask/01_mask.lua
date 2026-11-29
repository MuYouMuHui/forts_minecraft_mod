local __MCF_SCOPE = MCFModules.blocks_mask -- 本机模块上下文
-- 闭合空间自动遮罩（"外面看不见里面"）
-- 需求：一个空间被方块围死之后，站在外面的玩家看不见里面的东西 —— 整片
-- 空间用"假方块"盖住，看起来还是一整块岩层；只有把闭合的那个方块
-- 挖开，空间才露出来。
-- 做法：
-- 1) 每次方块表变化（Blocks.revision 变了）后重算一次：
-- 先从"天空那一行"开始把能连到的空气全灌一遍（open），剩下的空气
-- 格就一定被方块围在里面了；
-- 2) 对这些"剩下的空气"再灌一次水，水量有上限。灌水过程中如果碰到地图
-- 边界 / 碰到 open / 水量超上限，就说明这根本不是个小房间（大洞、
-- 露天矿坑），放弃；
-- 3) 确认是密闭空间的，把这片空间的外接矩形整块记成假方块（MaskCoverBox）：
-- 房间里的箱子、炉子、贴地的摆件如果只盖空气格，会从假遮罩旁边漏出来，
-- 外面看到的是"岩石里嵌着一块箱子"；整块矩形盖掉才是一整片岩层。
-- 矩形里还露天的空气格跳过（不能糊掉玩家本来能看见的地方）。
-- 假方块用围住它的那种方块贴图顶上（自动取边界上出现最多的方块）；
-- 4) 挖开一格以后，空间里的空气和外面的空气连通了，下一次重建它就不在
-- "剩下的空气"里了，假方块自动消失 —— 这就是"只有破坏闭合方块后
-- 才展现该空间"。
-- 成本：一次重建 = 整表扫一遍（cols*rows，通常一两千格），按
-- MaskRebuildFrames 节流（要求方块表安静 N 帧，默认 4 帧）。
-- 注意：mask 的快照是"整表替换"发布的，渲染的另一半（OnDraw 线程）只读，
-- 重建时绝不去改已经发布出去的那几张表。
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
Blocks.Mask = {}
local Mask = Blocks.Mask
-- 当前发布的快照（nil = 没有需要遮的空间）
-- tiles[idx] = 假方块类型 id
-- sprites[idx] = 假方块贴图名（重建时算好，渲染线程不再查表）
-- region[idx] = 空间编号（1..spaces）
-- exempt = 本机人物所在的空间编号：这个空间对本机不遮
Mask.snapshot = nil
Mask.revision = nil   -- 上次重建时的 Blocks.revision
Mask.stride = 0       -- 上次重建时的方块表 stride
Mask.frame = 0
Mask.lastBuildFrame = -1000
Mask.builds = 0
Mask.spaces = 0
Mask.cells = 0
Mask.dropped = 0      -- 因为太大 / 超总上限被放弃的空间数
Mask.logged = false
Mask.reveal = false   -- 矿透全透时整体揭示遮罩（Resolve 直接返回 nil）
Mask.drawDirty = false -- 绘制层下一帧强制重算（矿透切换用）
Mask.scanCapLogged = false -- 大地图跳过遮罩的日志只打一次
-- 运行期开关（本局生效值）：由详情投票 / 模式强制规则经 Mask.SetEnabled 写入。
-- 它是**纯本机表现层**状态：遮罩只影响本机的假方块贴图，不参与任何共享战斗状态。
Mask.enabled = true
-- 合并静态总开关之后的最终状态：Resolve 是每帧几百次的热路径，
-- 不能在那里连查两个字段，所以由 SetEnabled / Update 预先算好。
Mask.live = true
-- 合并"静态总开关"与"运行期开关"：任一处为关就不遮
function Mask.Enabled()
    return Config.MaskEnabled == true and Mask.enabled ~= false
end
-- 切换遮罩（幂等）：关闭时立即作废快照，开启时等下一次 Update 全量重建
-- 为什么关闭要当场清快照：Resolve 靠快照回答"这格要不要盖"，
-- 只改标志位不清快照的话，已经建好的假方块控件会一直留在屏幕上。
function Mask.SetEnabled(value)
    local want = (value ~= false)
    Mask.live = Mask.Enabled()
    if Mask.enabled == want then
-- 值没变也要保证 live 与配置一致（配置可能被外部改过），但不做额外重建
        if Mask.live ~= true and Mask.snapshot ~= nil then
            Mask.snapshot = nil
            Mask.publishRev = (Mask.publishRev or 0) + 1
            Mask.drawDirty = true
        end
        return true
    end
    Mask.enabled = want
    Mask.live = Mask.Enabled()
    if Mask.live ~= true then
-- 关闭：作废快照 + 递增发布序号（让 _MCF_world 缓存的"被遮空气格"失效）
        Mask.snapshot = nil
        Mask.revision = nil
        Mask.stride = 0
        Mask.spaces, Mask.cells, Mask.dropped = 0, 0, 0
        Mask.publishRev = (Mask.publishRev or 0) + 1
        Mask.dirtyFrame, Mask.quietFrames = nil, 0
        Mask.drawDirty = true
    else
-- 开启：清掉"上次重建用的 revision"，逼下一次 Update 全量重建。
-- 发布序号也要递增：关闭期间发出去的是"没有遮罩"的快照，_MCF_world 那边
-- 已经按旧序号缓存了空数据；不递增的话它会以为"没变"，贴墙的矿点要等
-- 下一次快照变化才画回来。
        Mask.revision = nil
        Mask.stride = 0
        Mask.publishRev = (Mask.publishRev or 0) + 1
        Mask.dirtyFrame, Mask.quietFrames = nil, 0
        Mask.drawDirty = true
    end
    return true
end
-- 天空在哪一头（Terrain.Sample.skyStep：-1 = 天空在上面）
local function SkyStep()
    if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
        local v = tonumber(Terrain.Sample.skyStep)
        if v == 1 or v == -1 then return v end
    end
    return -1
end
-- 读一个正整数配置，坏值用兜底
local function Limit(key, fallback)
    local v = tonumber(Config[key])
    if v == nil or v ~= v or v < 1 then return fallback end
    return math.floor(v)
end
-- 读一个"上限"配置：0 = 不限制（返回 nil）。新规则要求任何密闭空间都遮，
-- 所以两个上限默认就是 0；真要限制再填数字。
local function Cap(key, fallback)
    local v = tonumber(Config[key])
    if v == nil or v ~= v then return fallback end
    if v == 0 then return nil end
    if v < 0 then return fallback end
    return math.floor(v)
end
-- 豁免方块类型：原木 / 草块（按方块注册表的 category 自动收集）。
-- 这些方块即使被围在密闭空间里也保持原样可见 —— 外面看到的假遮罩在这些格
-- 上留"窗口"，方便找树、看草地；其余方块（石头 / 泥土 / 箱子 / **矿石**…）全被盖住。
-- 矿石是"例外中的例外"：它不被豁免，但也不是简单地变成墙的贴图 —— 见下面的
-- HiddenOreSprite（未揭示状态 = 看起来就是它所在的那层岩石）。
local function BuildExemptTypes()
    local set = {}
    local cats = Config.MaskExemptCategories
    local byId = Blocks.byId
    if type(cats) ~= "table" or type(byId) ~= "table" then return set end
    for id, def in pairs(byId) do
        if type(def) == "table" and type(def.category) == "string"
            and cats[def.category] == true then
            set[id] = true
        end
    end
    return set
end
-- 按 category 收集方块类型 id（现在用于液体：water / lava）。
-- 液体参与灌水（见 Rebuild 里的 Passable）：被岩石围死的水窝 / 岩浆池本身算
-- 一个密闭空间，要挖开才揭示；贴着露天水塘则随开放空气一起放行。
-- 液体**不能**被选成假方块的贴图：整间房画成一片水，等于没遮。
local function BuildCategoryTypes(catName)
    local set = {}
    local byId = Blocks.byId
    if type(catName) ~= "string" or type(byId) ~= "table" then return set end
    for id, def in pairs(byId) do
        if type(def) == "table" and def.category == catName then
            set[id] = true
        end
    end
    return set
end
-- 矿的"未揭示"贴图：被闭合空间盖住的矿不能露出矿点（那等于白遮），
-- 但也不该变成"墙"的贴图 —— 正确形态是它自己那层岩石：
-- deepslate 层里的矿 → deepslate 贴图；其余 → stone 贴图。
-- 岩层取自 Blocks.layer[idx]（和矿物透视 Ore.Xray.CoverSprite 是同一套字段）。
-- 返回 nil = 这格不是矿 / 取不到岩石贴图，交给调用方用空间统一的假方块。
local HiddenOreSpriteCache = {}
local function HiddenOreSprite(typeId, idx, layers)
    if typeId == nil then return nil end
    if Config.MaskOreHiddenByRock == false then return nil end
    if type(Ore) ~= "table" or type(Ore.isOreId) ~= "table" then return nil end
    if Ore.isOreId[typeId] ~= true then return nil end
    if type(Blocks.IdOf) ~= "function" or type(Blocks.SpriteOf) ~= "function" then return nil end
-- 维度优先：非主世界没有石头 / 深板岩分层，未揭示的矿要盖成该维度主岩
-- （下界 = 下界岩 / 末地 = 末地石），否则一片下界岩里会冒出一块灰石头。
    local name = nil
    local viewDim = tonumber(Blocks.viewDim) or 0
    if viewDim ~= 0 and type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
        local def = Dim.DefByIndex(viewDim)
        local terrain = def and def.terrain
        if type(terrain) == "table" then
            if type(terrain.base) == "string" then
                name = terrain.base
            elseif type(terrain.inverted) == "table"
                and type(terrain.inverted.block) == "string" then
                name = terrain.inverted.block
            end
        end
    end
    if name == nil then
        name = "stone"
        if layers ~= nil and layers[idx] == "deepslate" then name = "deepslate" end
    end
    local id = HiddenOreSpriteCache[name]
    if id == nil then
        id = math.floor(tonumber(Blocks.IdOf(name)) or 0)
        HiddenOreSpriteCache[name] = id
    end
    if id <= 0 then return nil end
    return Blocks.SpriteOf(id)
end
-- idx -> col,row
local function ColRow(idx, stride)
    local zero = idx - 1
    local col = math.floor(zero / stride)
    return col, zero - col * stride
end
-- 岩石判定：什么算"能围死空间的材料"。
-- 空间遮罩**只在石头和深板岩层里用**，其它材料不用空间遮罩。
-- 圆石 / 深板岩圆石 / 基岩 / 泥土 / 草方块都可以当闭合墙，
-- 但遮罩贴图只认石头 / 深板岩（见 WallPickableTypes / SkinType）。
-- 一支表搞定：岩石本体 + 岩石里的矿（矿是"岩石层里的东西"，必须算岩石，
-- 否则任何露出矿点的洞都会因为"墙不是岩石"被否掉，等于遮罩全废）。
local rockAllowedCache = nil
local rockBodyCache = nil   -- 纯岩石墙（不含泥土 / 草方块），判断空间"是不是真的在岩层里"
local function RockOnlyTypes()
    if rockAllowedCache ~= nil then return rockAllowedCache end
    local out = {}
    if type(Blocks.IdOf) == "function" then
        -- 可以围出密闭空间的岩石：圆石是石头被采掘 / 流体淬火后的形态，
        -- 深板岩圆石同理；基岩也算岩石（世界底部的空腔必然有一面是基岩，
        -- 不算岩石的话整片空间会被丢掉）。这些只决定"能不能遮"，
        -- 贴图仍只会是 stone / deepslate（见 WallPickableTypes / SkinType）。
        local names = {
            "stone", "deepslate", "deepslate_top",
            "cobblestone", "cobbled_deepslate", "bedrock",
        }
        for i = 1, #names do
            local id = math.floor(tonumber(Blocks.IdOf(names[i])) or 0)
            if id > 0 then out[id] = true end
        end
    end
    -- 石头/深板岩里的矿：算岩石层（但不参与贴图挑选 —— 见 WallPickable）
    if type(Ore) == "table" and type(Ore.isOreId) == "table" then
        for id in pairs(Ore.isOreId) do
            if type(id) == "number" and id > 0 then out[id] = true end
        end
    end
-- 先留一份"岩石本体"的副本：泥土 / 草方块虽然能当闭合墙，但纯土层里的小空腔
-- 不该被盖成石头（否则地表草皮下面会出现灰斑）。遮罩要求墙里至少有一块岩石，
-- 真正的矿洞一定贴着岩层，不受影响。
    local body = {}
    for id in pairs(out) do body[id] = true end
    rockBodyCache = body
-- 泥土 / 草方块也算闭合墙：矿洞顶部常被土层封住，不认土层的话
-- 这类洞穴永远遮不上。它们**不参与遮罩贴图**（统一折算成石头）。
-- 草方块由群系模组注册（grass = true / category = "grass"），不能只按名字找。
    if type(Blocks.byId) == "table" then
        for id, def in pairs(Blocks.byId) do
            if type(def) == "table" then
                local cat = def.category
                if cat == "soil" or cat == "grass" or def.grass == true
                    or def.name == "dirt" or def.name == "grass" then
                    out[id] = true
                end
            end
        end
    end
    rockAllowedCache = out
    return out
end
-- 纯岩石墙集合（圆石 / 深板岩圆石 / 基岩 / 矿都算）：遮罩要求墙面里至少有一块
local function RockBodyTypes()
    if rockBodyCache == nil then RockOnlyTypes() end
    return rockBodyCache
end
-- 能不能拿来当"假岩壁"的贴图：**只允许石头和深板岩两种**。
-- 圆石 / 深板岩圆石 / 基岩可以围出密闭空间，但不会直接拿来当贴图：
-- 它们按下面的 SkinType 折算到石头或深板岩，遮罩上永远只出现这两种材质。
local wallPickableCache = nil
local function WallPickableTypes()
    if wallPickableCache ~= nil then return wallPickableCache end
    local out = {}
    if type(Blocks.IdOf) == "function" then
        local names = { "stone", "deepslate" }
        for i = 1, #names do
            local id = math.floor(tonumber(Blocks.IdOf(names[i])) or 0)
            if id > 0 then out[id] = true end
        end
    end
    wallPickableCache = out
    return out
end
-- 围合材料 → 遮罩贴图的归属：圆石 / 泥土 / 草方块算石头，
-- 深板岩圆石 / 深板岩顶面算深板岩。
-- （见 Build：深板岩层里的圆石算深板岩）。所以：
-- · 石头层里圆石 / 土层围出的洞 → 盖石头；
-- · 深板岩层里圆石 / 深板岩圆石围出的洞 → 盖深板岩；
-- · 泥土 / 草方块只当墙，永远不出现在遮罩贴图里。
local skinCache = nil
local function SkinType()
    if skinCache ~= nil then return skinCache end
    local map = {}
    if type(Blocks.IdOf) == "function" then
        local function link(name, target)
            local a = math.floor(tonumber(Blocks.IdOf(name)) or 0)
            local b = math.floor(tonumber(Blocks.IdOf(target)) or 0)
            if a > 0 and b > 0 then map[a] = b end
        end
        link("cobblestone", "stone")
        link("cobbled_deepslate", "deepslate")
        link("deepslate_top", "deepslate")
        link("stone", "stone")
        link("deepslate", "deepslate")
    end
-- 泥土 / 草方块：只作为闭合墙，贴图统一折算成石头
-- （它们只出现在近地表的石头层，按石头盖才不会在周围岩石里突兀）
    if type(Blocks.byId) == "table" then
        local stone = math.floor(tonumber(Blocks.IdOf and Blocks.IdOf("stone") or 0) or 0)
        if stone > 0 then
            for id, def in pairs(Blocks.byId) do
                if type(def) == "table" then
                    local cat = def.category
                    if cat == "soil" or cat == "grass" or def.grass == true
                        or def.name == "dirt" or def.name == "grass" then
                        map[id] = stone
                    end
                end
            end
        end
    end
    skinCache = map
    return map
end
-- 边界上出现最多的那种方块（围住空间的墙用什么，假遮罩就用什么）
-- skip：不许被选中的类型（液体 / 矿石）—— 用水的贴图当岩壁、用矿的贴图当
-- 岩壁，都等于把"里面有东西"写在假遮罩上。
-- allow：只允许选中的类型（岩石本体）：不在表里的（木板 / 泥土…）一律跳过。
local function DominantType(counts, order, skip, allow)
    local best, bestN = nil, 0
    for i = 1, #order do
        local t = order[i]
        if (skip == nil or skip[t] ~= true) and (allow == nil or allow[t] == true) then
            local n = counts[t] or 0
            if n > bestN then
                best = t
                bestN = n
            end
        end
    end
    return best
end
-- 本机人物所在的空间编号（站在密闭空间里就看得见那个空间）
local function LocalSpace(region)
    if Config.MaskLetInsideSee ~= true then return nil end
    if type(Blocks.Mining) ~= "table" or type(Blocks.Mining.ActorCell) ~= "function" then
        return nil
    end
    local col, row = Blocks.Mining.ActorCell()
    if col == nil or row == nil then return nil end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return nil end
    local space = region[idx]
    if space ~= nil then return space end
-- 脚底踩在方块上（人物格和方块格错开一格）时，再看身体那一格
    local step = SkyStep()
    idx = Blocks.IndexSafe(col, row - step)
    if idx == nil then return nil end
    return region[idx]
end
-- 发布一份快照（整表替换：另一边只会看到完整的旧表或完整的新表）
-- inset[idx] = true：这一格属于"房间内部"（空气 / 液体 / 房间外接矩形里的摆件）。
-- 站在房间里时只豁免这些格 —— 内壁那一圈和外扩环（矿 / 岩石）仍旧盖着，
-- 否则站在屋里就能顺着墙看见矿点，"未揭示"就白做了。
local function Publish(tiles, sprites, region, spaces, cells, exempt, inset)
-- 发布序号：跨模组同步（_MCF_world 判断"这格空气是不是被遮住"）靠它识别新旧
    Mask.publishRev = (Mask.publishRev or 0) + 1
    Mask.snapshot = {
        tiles = tiles,
        sprites = sprites,
        region = region,
        inset = inset,
        exempt = exempt,
        spaces = spaces or 0,
        cells = cells or 0,
    }
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.Config = Config
__MCF_SCOPE.Util = Util
__MCF_SCOPE.GridGrid = GridGrid
__MCF_SCOPE.Mask = Mask
__MCF_SCOPE.SkyStep = SkyStep
__MCF_SCOPE.Limit = Limit
__MCF_SCOPE.Cap = Cap
__MCF_SCOPE.BuildExemptTypes = BuildExemptTypes
__MCF_SCOPE.BuildCategoryTypes = BuildCategoryTypes
__MCF_SCOPE.HiddenOreSprite = HiddenOreSprite
__MCF_SCOPE.ColRow = ColRow
__MCF_SCOPE.RockOnlyTypes = RockOnlyTypes
__MCF_SCOPE.RockBodyTypes = RockBodyTypes
__MCF_SCOPE.WallPickableTypes = WallPickableTypes
__MCF_SCOPE.SkinType = SkinType
__MCF_SCOPE.DominantType = DominantType
__MCF_SCOPE.LocalSpace = LocalSpace
__MCF_SCOPE.Publish = Publish
