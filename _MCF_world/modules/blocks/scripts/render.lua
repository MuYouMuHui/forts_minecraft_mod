-- MCF Blocks module: block rendering.
-- One sprite control per visible block. The module runs in its own Lua state,
-- so it builds its own controls and does its own culling with the camera.
-- Control names use the "mcfb_" prefix so they never collide with the
-- framework sprites.
MCFBlocks = MCFBlocks or {}
local R = {}
MCFBlocks.Render = R
local Util = MCFBlocks.Util
local Grid = MCFBlocks.Grid
local Store = MCFBlocks.Store
R.PREFIX = "mcfb_"
R.enabled = false
-- 和框架保持一致：世界坐标是 y 向上，所以控件锚点用左下角、z 压在地形下面
R.depth = -210
R.anchor = ANCHOR_TOP_LEFT
R.controlFrame = 1
R.budgetPerFrame = 400
R.deletePerFrame = 400
R.defs = {}  -- block type id -> sprite name
R.ore = {}  -- block type id -> true (ore blocks that can be masked)
R.sprite = {}  -- control name -> sprite currently on screen
R.rockStone = nil  -- sprite used to cover ores that sit in stone
R.rockDeep = nil  -- sprite used to cover ores that sit in deepslate
-- 非主世界的矿遮罩：框架在布局里下发该维度的主岩名（下界 = 下界岩），
-- 遮罩时用它代替石头 / 深板岩，避免下界岩里嵌一块灰石头
R.maskRockName = nil
R.rockDim = nil
-- 当前渲染的维度（由 script.lua 在拉布局时同步）：非主世界没有"石头 / 深板岩"
-- 分层，遮罩一律用该维度主岩；解析不出来时绝不能回退石头贴图。
R.viewDim = 0
-- 主岩名已知但 defs 里还没有对应贴图：请求 script.lua 立刻补拉一次 defs
R.needDefs = false
R.dimRockWarned = false
R.spriteByName = {}  -- 方块名 -> 贴图名（SetDefs 时重建）
-- 由 script.lua 在每次拉布局后调用；名字 / 维度不变就不动
function R.SetMaskRock(name, dim)
    local d = tonumber(dim)
    if d ~= nil then R.viewDim = math.floor(d) end
    if type(name) ~= "string" or name == "" then name = nil end
    if name == R.maskRockName then return false end
    R.maskRockName = name
    R.rockDim = nil
    R.dimRockWarned = false
    R.scanDirty = true
    return true
end
local function DimRock()
    if R.maskRockName == nil then return nil end
    if R.rockDim == nil then
        R.rockDim = R.spriteByName[R.maskRockName]
    end
    return R.rockDim
end
-- 透视状态，由 script.lua 每帧/每十几帧从框架同步过来。
-- mode 1 = 只露贴着空气的矿（其余盖回岩石）
-- mode 2 = 只露鼠标附近的矿
-- mode 3 = 全图透视
R.xray = { mode = 1, radius = 6, lava = 1, col = nil, row = nil }
R.count = 0
R.list = {}
R.set = {}
-- 待复核删除的控件名：name -> 重试次数。
-- 维度切换 / 换表时控件是在物理帧被要求删除的，删除指令有一定概率被引擎
-- 吞掉（表里已清空、屏幕上还在）；这些"孤儿控件"不会再被 Cull / Build
-- 处理，只能靠这里在显示帧用 ControlExists 复核后补删。
R.stale = {}
R.cursor = 0
R.scanCol = 0
R.scanRow = 0
R.created = 0
R.deleted = 0
R.updated = 0  -- 原地换贴图 / 换遮罩的累计次数（调试面板单块延迟用）
R.viewRect = { 0, 0, 0, 0 }
-- 扫描门控：视野 / 方块数据 / 透视 / 定义等真的变了才重扫，静止时整帧零扫描
R.viewValid = false     -- viewRect 是否已经是真实视野
R.scanDirty = true      -- true = 需要把视野整遍复核一次
R.scanLeft = 0          -- 本次整遍还剩多少格没扫（>0 = 一遍没扫完，下帧接着扫）
R.scanMax = 600         -- 单显示帧最多扫描格数：整遍摊到多帧，避免一次卡顿
R.scanRev = nil         -- 上次扫描时的方块数据修订号
R.retryIn = 0           -- 有控件没建出来时的重试倒计时（显示帧）
R.scanFail = false      -- 本次整遍里是否有控件没建出来
R.cullLeft = 0          -- 还要跑几帧剔除扫描（视口变了之后清掉离开视野的控件）
R.lodActive = false     -- 缩放 LOD 激活：暂停逐格方块绘制并分帧清掉旧控件
R.lodDeletePerFrame = 1200 -- LOD 激活时单帧最多清理的逐格控件数
-- 黑夜方块着色状态：alpha 来自 NightMask（0..255），k = 255 - alpha 为方块亮度系数（255 原色）
R.night = R.night or { alpha = 0, k = 255, lights = {}, lightsKey = "", holes = {}, holesKey = "", applied = {}, colours = {},
    levelAt = nil, maxLevel = 255, sourceKey = "", lit = nil, litSet = {}, alphaAt = nil }
R.night.maxLevel = R.night.maxLevel or 255
R.night.sourceKey = R.night.sourceKey or ""
R.night.holes = R.night.holes or {}
R.night.holesKey = R.night.holesKey or ""
R.night.lit = nil            -- 受光格在屏控件列表（{ name, col, row }），nil = 待重建
R.night.litSet = {}          -- 已在受光列表里的控件名
R.night.alphaAt = nil        -- 逐格透明度函数（NightMask 提供，nil = 全屏同一个透明度）
-- 黑夜人物 / 生物暗影控件状态（控件名 mcf_night_actor_N，不参与方块账本）
R.actorNight = R.actorNight or { controls = {}, colours = {} }
-- 地下遮罩：被岩石（石头/深板岩，含按岩层归类的矿与基岩）围住的封闭空腔
-- 整片用岩石贴图填成"实心"（战争迷雾）；挖开通道后整片揭示；本机玩家
-- 身处该区域时本端揭示。按 4 连通空气区域泛洪分区，规则见 FillRegion。
-- 注意：这里关掉了。遮罩改由框架侧统一处理（_MCF/scripts/blocks/mask_draw.lua）：
-- 模块这套只认"岩石墙 + 只盖空气格"，既盖不住房间里摆的箱子/木板，
-- 也挡不住木头/泥土/玻璃等材料围出来的密闭空间。框架侧按"只要密闭就遮、
-- 矿石/原木/草块豁免"的规则整体覆盖，避免两边各画一层打架。
R.maskEnabled = false
R.name = {}  -- block type id -> 方块名（遮罩邻居分类用）
R.anim = {}  -- block type id -> { frames, step }（帧动画；step = 每帧物理帧数）
R.animated = {}  -- control name -> block type id（当前在屏的动画方块）
R.cellCol, R.cellRow = {}, {} -- 在屏控件对应的列和行
R.animationFrame = nil -- 上次完成换帧的物理帧
R.frame = 0  -- 最近一次从 script.lua Update 同步的共享物理帧号
R.downSign = 1       -- 行号增大的方向是不是"下"（由布局的 skyStep 推）
R.liquid = {}        -- block type id -> "water" / "lava"
R.still = {}         -- "water" / "lava" -> 静态贴图名
R.isSource = {}      -- block type id -> true（液体源头本体，流向判定的起点）
-- 厚度档数（与 db/sprites.lua 的 FLOW_THICK、生成器的档位一致）
local THICK_LEVELS = 8
-- 区域账本：regionOf[key] = 区域 id（0 = 溢出桶：天空等超大开放区域共用，
-- 免得每颗空气格都重算）；regions[id] = 封闭区域（带每格贴图）或开放区域。
R.regionOf = {}
R.regions = { [0] = { open = true } }
R.regionSeq = 1
R.seedQueue = {}   -- 强种子：方块变更（挖/放）触发的重算，优先消化
R.lazyQueue = {}   -- 懒种子：扫描遇到还没算过区域的空气格，渐进覆盖
R.seedQueued = {}  -- key -> "force" / "lazy"（同格只排一次，force 顶掉 lazy）
R.seedHead = 1
R.seedHeadL = 1
R.playerKey = nil       -- 本机玩家所在格（script.lua 轮询 mcf_player_pos 推下来）
R.revealedRegion = nil  -- 玩家所在的封闭区域 id（本端揭示，不遮）
R.maskBudget = 4096     -- 单区域泛洪格数上限：超过按开放处理（天空靠这条兜住）
R.maskSeedsPerFrame = 6  -- 每帧最多处理几个种子
R.maskVisitsPerFrame = 6000  -- 每帧泛洪访问格数上限（防卡帧）
if type(R.anchor) ~= "number" then R.anchor = 0 end
local function ControlName(col, row)
    return R.PREFIX .. col .. "_" .. row
end
local MASK_PREFIX = "mcfbm_"  -- 地下遮罩控件名前缀，与方块控件共用一套控件池
local function MaskName(col, row)
    return MASK_PREFIX .. col .. "_" .. row
end
-- 方块定义内容签名：框架每 60 帧重下发同一份定义时不重复重建表与全屏重扫
local function DefsSignature(defs)
    local parts = {}
    local i
    for i = 1, #defs do
        local def = defs[i]
        if type(def) == "table" and def.id ~= nil and type(def.sprite) == "string" then
            local anim = type(def.anim) == "table" and def.anim or nil
            parts[#parts + 1] = tostring(def.id) .. "," .. def.sprite .. "," .. tostring(def.opaque ~= false)
                .. "," .. tostring(def.ore == true) .. "," .. tostring(def.name or "") .. "," .. tostring(def.liquid or "")
                .. "," .. tostring(anim ~= nil and anim.frames or 0) .. "," .. tostring(anim ~= nil and anim.frametime or 0)
        end
    end
    return table.concat(parts, "|")
end
function R.SetDefs(defs)
    if type(defs) ~= "table" then return false end
    local sig = DefsSignature(defs)
    if R.defsSig == sig and R.defs ~= nil then return true end
    R.defsSig = sig
    R.defs = {}
    R.animationFrame = nil
    R.rockStone, R.rockDeep = nil, nil
    R.sideCache, R.sideCount = {}, 0
    R.ore = {}
    R.oreCount = 0
    R.name = {}
    R.anim = {}
    R.liquid = {}
    R.still = {}
    R.isSource = {}
    R.spriteByName = {}
    R.opaque = {}
    R.rockDim = nil
    for i = 1, #defs do
        local def = defs[i]
        if type(def) == "table" and def.id ~= nil and type(def.sprite) == "string" then
            R.defs[def.id] = def.sprite
            R.opaque[def.id] = (def.opaque ~= false)
            if def.ore == true then
                R.ore[def.id] = true
                R.oreCount = R.oreCount + 1
            end
            if type(def.name) == "string" then
                R.name[def.id] = def.name
                R.spriteByName[def.name] = def.sprite
            end
-- 帧动画方块（下界传送门）：记录帧数和换帧步长（MC tick 20/秒 -> 物理 25 帧/秒）
            if type(def.anim) == "table" and type(def.anim.frames) == "number"
                and def.anim.frames > 0 then
                R.anim[def.id] = {
                    frames = math.max(1, math.floor(def.anim.frames)),
                    step = math.max(1, (tonumber(def.anim.frametime) or 2) * 25 / 20),
                    sprites = {}, -- 当前贴图定义下各动画帧的名称
                }
            end
-- 液体：源头格（水/岩浆本体）记下静态贴图
            if type(def.liquid) == "string" then
                R.liquid[def.id] = def.liquid
                if def.name == def.liquid then
                    R.still[def.liquid] = def.sprite
                    R.isSource[def.id] = true
                end
            end
-- 盖矿石用的两种岩石贴图：按方块名找，找不到就退化成深板岩/石头里的第一个
            if def.name == "stone" then R.rockStone = def.sprite end
            if def.name == "deepslate" then R.rockDeep = def.sprite end
        end
    end
    if R.rockStone == nil then
-- 没有石头定义（不该发生）：干脆不盖，宁可露出矿也别画成空白
        R.rockStone = R.rockDeep
    end
    R.scanDirty = true
    return true
end
-- 厚度档：平淌距离每多 1 格降一档（框架下发 FluidThicknessPerCell）
function R.SetThickMode(perCell)
    local want = (perCell ~= false)
    if R.thickPerCell == want then return false end
    R.thickPerCell = want
    R.sideCache = {}
    R.sideCount = 0
    R.scanCol = 0
    R.scanRow = 0
    R.scanDirty = true
    return true
end
-- 这一格是否需要逐帧换贴图：液体是静态贴图，只有带 anim 的方块（传送门）参与
local function IsAnimated(blockType)
    return R.anim[blockType] ~= nil
end
-- 行号往哪个方向算"下"（与液体模拟同一个下向：-skyStep）
function R.SetDownSign(down)
    R.downSign = (tonumber(down) == -1) and -1 or 1
    R.sideCache = {}
    R.sideCount = 0
    R.scanDirty = true
    return R.downSign
end
function R.SpriteOf(blockType)
    return R.defs[blockType]
end
-- 框架把当前透视模式/半径/鼠标格推下来（script.lua 每十几帧调一次）
function R.SetXray(t)
    if type(t) ~= "table" then return false end
    local x = R.xray
    local changed = false
    local mode = tonumber(t.mode)
    if mode ~= nil and mode ~= x.mode then
        x.mode = mode
        changed = true
    end
    local radius = tonumber(t.radius)
    if radius ~= nil and radius >= 0 and radius ~= x.radius then
        x.radius = radius
        changed = true
    end
-- 下界岩浆剔除档位：0 / 1 / 2，和框架 Ore.Xray.lavaMode 同义
    local lava = tonumber(t.lava)
    if lava ~= nil and lava ~= x.lava then
        x.lava = lava
        changed = true
    end
    if changed then
-- 变化后从头扫一遍视野：已画出来的格子也要按新规则复核贴图
        R.scanCol = 0
        R.scanRow = 0
        R.scanDirty = true
        Util.Log("xray sync: mode=" .. tostring(x.mode) .. " lava=" .. tostring(x.lava)
            .. " radius=" .. tostring(x.radius) .. " ores=" .. tostring(R.oreCount or 0))
-- 诊断：抽一格视野内的矿，报告当前规则下是否被盖住（模式切换无效时一眼定位）
        local rect = R.viewRect
        if type(rect) == "table" and type(R.Masked) == "function" then
            local oresInView, sampleCol, sampleRow, sampleType = 0, nil, nil, nil
            local row
            for row = rect[3], rect[4] do
                local col
                for col = rect[1], rect[2] do
                    local t = Store.At(col, row)
                    if R.ore[t] == true then
                        oresInView = oresInView + 1
                        if sampleCol == nil then
                            sampleCol, sampleRow, sampleType = col, row, t
                        end
                    end
                end
            end
            if sampleCol ~= nil then
                Util.Log("xray sample: ore=" .. tostring(R.name[sampleType])
                    .. " at " .. tostring(sampleCol) .. ":" .. tostring(sampleRow)
                    .. " covered=" .. tostring(R.Masked(sampleCol, sampleRow, sampleType))
                    .. " oresInView=" .. tostring(oresInView))
            else
                Util.Log("xray sample: no ore in view rect (ores=" .. tostring(R.oreCount or 0) .. ")")
            end
        end
    end
    return true
end
-- 鼠标格每帧变，单独一个入口，省得整张 xray 表都重建
function R.SetMouseCell(col, row)
    local x = R.xray
    if x.mode == 2 and (x.col ~= col or x.row ~= row) then R.scanDirty = true end
    x.col = col
    x.row = row
end
-- 兜底鼠标格：模块自己算不出（引擎接口不同/坐标没准备好）时，
-- 用框架同步过来的格子。SetMouseCell 优先，这里只在它为 nil 时生效。
function R.SetRemoteMouse(col, row)
    if R.xray.mode == 2 and R.xray.col == nil
        and (R.remoteCol ~= col or R.remoteRow ~= row) then
        R.scanDirty = true
    end
    R.remoteCol = col
    R.remoteRow = row
end
local NEIGHBOURS = { { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }
-- 被闭合空间遮罩盖住的空气格：框架定期下发（见 _MCF 的 blocks_bridge.Hidden）。
-- 只用来判断"矿是不是真的露在外面"：洞还没挖开时，贴墙的矿对外应该还是岩石，
-- 否则矿点会直接印在假岩壁上，等于把"这里有矿"告诉了玩家。
R.hidden = {}
R.hiddenRev = nil
function R.SetHidden(rev, data)
    if rev ~= nil and rev == R.hiddenRev then return false end
    if type(data) == "string" and data == R.hiddenData then
        R.hiddenRev = rev
        return false
    end
    R.hiddenRev = rev
    R.hiddenData = data
    R.scanDirty = true
    local out = {}
    if type(data) == "string" and data ~= "" then
        for pair in string.gmatch(data, "[^;]+") do
            local c, r = string.match(pair, "^(%-?%d+),(%-?%d+)$")
            if c ~= nil then
                c, r = tonumber(c), tonumber(r)
                local colSet = out[c]
                if colSet == nil then
                    colSet = {}
                    out[c] = colSet
                end
                colSet[r] = true
            end
        end
    end
    R.hidden = out
    return true
end
local function AirHidden(col, row)
    local colSet = R.hidden[col]
    return colSet ~= nil and colSet[row] == true
end
-- 下界岩浆方块的判定（源头 lava + 流动 lava_flow / lava_f1..f3 / lava_fall）
local function IsLavaName(blockType)
    local name = R.name[blockType]
    if type(name) ~= "string" then return false end
    return name == "lava" or string.sub(name, 1, 5) == "lava_"
end
-- 这一格矿要不要盖回岩石：返回 true = 盖住
local function Masked(col, row, blockType)
    local x = R.xray
-- 下界岩浆单独一档，独立于透视模式：
--   0 = 关闭（岩浆始终可见）/ 1 = 随透视（走下面的模式规则）/ 2 = 始终遮挡
-- 只在非主世界生效（maskRockName 是框架按维度下发的主岩名）
    if R.maskRockName ~= nil and IsLavaName(blockType) then
        local lava = tonumber(x.lava) or 1
        if lava == 0 then return false end
        if lava == 2 then return true end
    end
    local mode = x.mode
    if mode == 3 then return false end
    if mode == 2 then
-- 鼠标格：本地每帧算的优先，算不出来就用框架同步过来的兜底格
        local mc, mr = x.col, x.row
        if mc == nil or mr == nil then
            mc, mr = R.remoteCol, R.remoteRow
        end
        if mc == nil or mr == nil then return true end
        local dx = col - mc
        local dy = row - mr
        local radius = x.radius or 6
        return dx * dx + dy * dy > radius * radius
    end
-- 模式 1：四面有没有"露天"空气（和框架 ore/xray.lua 的 IsExposed 一致）
-- 被遮罩盖住的洞内空气不算露天：那格画的是岩石，矿点不能从假岩壁上透出来
-- ★ 地图外的格子**不算露天**（需求 2026-12-13"矿物在地图边界时会被主动揭示"）：
--   Store.At 对越界返回 0（store.lua 里先查 Grid.InRange，越界直接 0），
--   直接当空气用会让最后一列 / 最底行的矿永远算暴露 —— 模式 1 于是永远不盖它，
--   看上去就是地图边界一整条矿被主动揭示。越界当实心岩层。
    for i = 1, 4 do
        local dir = NEIGHBOURS[i]
        local nc, nr = col + dir[1], row + dir[2]
        if Grid.InRange(nc, nr) and Store.At(nc, nr) == 0 and not AirHidden(nc, nr) then
            return false
        end
    end
    return true
end
-- 诊断入口（SetXray 里的抽样日志用；定义点在文件下方，运行时才取）
R.Masked = Masked
-- 这一格最终该用哪张贴图：矿被盖住时换成所在岩层的岩石贴图。
-- ★ 下界 / 末地的岩浆走同一套遮盖（用户需求：熔岩也用矿物遮罩遮起来）：
--   maskRockName 只在非主世界有值，所以主世界的水 / 岩浆湖不受影响。
-- 返回 sprite, cover：cover = true 表示这张不是方块本身的贴图，
-- 调用方**不能**再套帧动画（否则会拼出 netherrack_00 这种不存在的贴图名）。
local function IsDimLava(blockType)
    if R.maskRockName == nil then return false end
    return IsLavaName(blockType)
end
local function SpriteFor(col, row, blockType)
    local sprite = R.defs[blockType]
    if sprite == nil then return nil end
    local coverable = (R.ore[blockType] == true) or IsDimLava(blockType)
    if not coverable then return sprite, false end
    if not Masked(col, row, blockType) then return sprite, false end
-- 维度优先：下界 / 末地没有石头 / 深板岩分层，遮罩统一用该维度主岩
    local dimRock = DimRock()
    if dimRock ~= nil then return dimRock, true end
-- 主岩名已知但贴图还没进 defs（典型：刚切维度、defs 还是上一份）：
-- 绝不能退到 R.rockStone —— 那会在下界岩里画出一块灰石头（用户反馈的
-- "矿石遮罩错误显示为石头"）。先显示矿石本体，并让 script.lua 立刻补拉 defs。
    if R.maskRockName ~= nil then
        R.needDefs = true
        if R.dimRockWarned ~= true then
            R.dimRockWarned = true
            Util.LogFile("dim mask rock unresolved: " .. tostring(R.maskRockName)
                .. " dim=" .. tostring(R.viewDim))
        end
        return sprite, false
    end
-- 非主世界却没拿到主岩名（布局尚未下发）：同样不画石头
    if (tonumber(R.viewDim) or 0) ~= 0 then
        return sprite, false
    end
    local layer = nil
    if type(Store.LayerAt) == "function" then layer = Store.LayerAt(col, row) end
    if layer == "deepslate" then
        return R.rockDeep or sprite, true
    end
    return R.rockStone or sprite, true
end
-- 地下遮罩：判定一个空气格该用哪张岩石贴图填底（nil = 不遮）
-- 邻居归类（从宽）：石头→stone；深板岩/顶面→deepslate；基岩→deepslate；
-- 矿石按岩层归（deepslate_ 前缀与远古残骸→deepslate，其余→stone）；
-- 其余方块都是"异类"——四邻里出现一块就不遮罩。
local function RockFamily(blockType)
    local name = R.name[blockType]
    if name == nil then return nil end
    if name == "stone" then return "stone" end
    if name == "deepslate" or name == "deepslate_top" then return "deepslate" end
    if name == "bedrock" then return "deepslate" end
    if R.ore[blockType] == true then
        if name:sub(1, 9) == "deepslate" or name == "ancient_debris" then
            return "deepslate"
        end
        return "stone"
    end
    return nil
end
-- 平局（2 石 2 深）随机取一种，但同一格必须固定 —— 否则逐帧重算会闪。
-- 每格用引擎**本地**随机抽一次后缓存（表现层，不决定共享游戏状态）：
-- · 同格之后每帧命中缓存 → 逐帧固定不闪；
-- · 本地随机每局各端各抽各的 → "哪一格偏哪边"每次进游戏都不一样。
-- （项目规则：不允许用哈希函数获取随机数，随机值必须来自 API 文档内的随机函数）
local tieCache = {}
local function PickTie(col, row)
    local key = tostring(col) .. ":" .. tostring(row)
    local v = tieCache[key]
    if v ~= nil then return v end
    local pick = false
    if type(GetRandomFloatLocal) == "function" then
        local ok, r = pcall(GetRandomFloatLocal, 0, 1)
        if ok and type(r) == "number" and r == r then pick = r < 0.5 end
    end
    tieCache[key] = pick
    return pick
end
-- 地下遮罩：区域引擎
-- 一个空气格遮不遮，取决于它所在的 4 连通空气区域封不封闭：
-- · 泛洪从种子空气格沿空气扩展；边界邻格是岩石（RockFamily）→ 合法边界，
-- 并累计 stone/deepslate 计数；邻格是其它方块（水/木头/……）或越出网格
-- → 区域"开放"；访问格数超过预算（天空必然如此）→ 也按开放处理。
-- · 封闭区域整片遮罩，开放区域不遮。挖通隧道 = 区域合并到开放空间 → 揭示；
-- 把口子封回去 = 重新封闭 → 复遮。全部由方块变更种子触发重算。
-- 账本：regionOf[key] 记每格所属区域（refcount），regions[id] 记区域结果。
local function RegionRelease(id)
    if id == nil or id == 0 then return end
    local reg = R.regions[id]
    if type(reg) ~= "table" then return end
    reg.refs = (reg.refs or 1) - 1
    if reg.refs <= 0 then R.regions[id] = nil end
end
local function RegionAssign(key, id)
    local old = R.regionOf[key]
    if old ~= nil then RegionRelease(old) end
    R.regionOf[key] = id
    if id ~= 0 then
        local reg = R.regions[id]
        if type(reg) == "table" then reg.refs = (reg.refs or 0) + 1 end
    end
end
-- 玩家揭示：本机玩家所在的封闭区域本端不遮（离开自动复遮）。
-- 纯表现层状态，各端只算自己的操控人物，不进共同 data。
local function RefreshReveal()
    R.revealedRegion = nil
    local key = R.playerKey
    if key == nil then return end
    local id = R.regionOf[key]
    if id == nil or id == 0 then return end
    local reg = R.regions[id]
    if type(reg) == "table" and reg.enclosed == true then
        R.revealedRegion = id
    end
end
-- 一格的遮罩贴图：按四邻岩石多数取（3 石 1 深 → 石头；3 深 1 石 → 深板岩），
-- 2-2 平局用稳定哈希随机（同一格每帧一致）；四邻没有岩石的内格继承区域级
-- 多数岩层，避免大片空洞内部花成噪点。
local function SpriteForCell(stoneN, deepN, col, row, regionStone, regionDeep)
    if stoneN + deepN <= 0 then
        stoneN, deepN = regionStone, regionDeep
    end
    if deepN > stoneN then return R.rockDeep or R.rockStone end
    if stoneN > deepN then return R.rockStone or R.rockDeep end
    if PickTie(col, row) then return R.rockStone or R.rockDeep end
    return R.rockDeep or R.rockStone
end
-- 从一个空气格泛洪出整个连通区域。
-- 返回：open（是否开放）、cells（访问到的空气格，带四邻岩石计数）、
-- 区域级 stone/deepslate 计数、触碰过的旧区域 id 集、开放原因。
-- open 为 true 时 cells 可能只是区域的一部分（预算截断）。
-- ★ 不要对"碰到溢出桶格子"提前中止：那格只是"曾经被判开放"，世界是会变
-- 的（把挖开的口子封回去区域就重新封闭了），必须走完真实边界重新定性，
-- 否则挖开过的区域永远无法复遮（现场踩过的坑）。
local function FillRegion(col, row, batchFilled)
    local cells = {}
    local seen = {}
    local touchedOld = {}
    local queue = { { col, row } }
    local head = 1
    local open = false
    local reason = nil
    local regionStone, regionDeep = 0, 0
    while head <= #queue do
        local cur = queue[head]
        head = head + 1
        local c, r = cur[1], cur[2]
        if not Grid.InRange(c, r) then
            open = true  -- 出界（网格边沿）= 开放，别把界外当空气
            reason = "out-of-grid@" .. tostring(c) .. ":" .. tostring(r)
        else
            local key = c .. ":" .. r
            if seen[key] ~= true then
                seen[key] = true
                batchFilled[key] = true
                cur.key = key  -- 落账要用（贴图表 / regionOf 都按 key 索引）
                cells[#cells + 1] = cur
                local old = R.regionOf[key]
                if old ~= nil and old ~= 0 then touchedOld[old] = true end
                local stoneN, deepN = 0, 0
                for i = 1, 4 do
                    local dir = NEIGHBOURS[i]
                    local nc, nr = c + dir[1], r + dir[2]
                    local t
                    if Grid.InRange(nc, nr) then t = Store.At(nc, nr) end
                    if not Grid.InRange(nc, nr) then
                        open = true
                        reason = "out-of-grid@" .. tostring(nc) .. ":" .. tostring(nr)
                    elseif t == nil or t == 0 then
                        queue[#queue + 1] = { nc, nr }  -- 空气邻居：继续扩展
                    else
                        local fam = RockFamily(t)
                        if fam == nil then
                            open = true  -- 非岩石边界（水/木头/岩浆……）= 开放
                            reason = "block:" .. tostring(R.name[t] or t)
                                .. "@" .. tostring(nc) .. ":" .. tostring(nr)
                        elseif fam == "stone" then
                            stoneN = stoneN + 1
                        else
                            deepN = deepN + 1
                        end
                    end
                end
                cur.stoneN = stoneN
                cur.deepN = deepN
                regionStone = regionStone + stoneN
                regionDeep = regionDeep + deepN
                if #cells > R.maskBudget then
                    open = true  -- 超预算：当开放处理（天空就靠这条兜住）
                    reason = "budget:" .. tostring(#cells)
                end
            end
        end
        if open then break end
    end
    return open, cells, regionStone, regionDeep, touchedOld, reason
end
-- 把一次泛洪的结果落账：
-- · 封闭 → 建新区域记录，每格算好贴图；旧区域引用随格子改挂新 id 而释放。
-- · 开放 → 触碰过的旧封闭区域整体降级为 open（这轮没访问到的尾巴也不能
-- 再遮，否则挖通后残留半截遮罩），访问过的格子并入溢出桶 0。
local maskLogAt = -1e9  -- 诊断日志限频（按共享物理帧，50 帧 ≈ 2 秒一条）
local function ApplyRegion(open, cells, regionStone, regionDeep, touchedOld, reason)
    if open then
-- 诊断：为什么这片空间不遮罩（贴了水/岩浆/木头、通到地图边沿、还是太大）。
-- 只记大一点的区域（>12 格，小口袋不刷屏），限频防挖掘时连刷。
        if cells ~= nil and #cells > 12 and R.frame - maskLogAt >= 50 then
            maskLogAt = R.frame
            Util.LogFile("mask region open: cells=" .. tostring(#cells)
                .. " reason=" .. tostring(reason))
        end
        if touchedOld ~= nil then
            for id in pairs(touchedOld) do
                local reg = R.regions[id]
                if type(reg) == "table" and reg.enclosed == true then
                    R.regions[id] = { open = true, refs = reg.refs or 0 }
                end
            end
        end
        for i = 1, #cells do
            RegionAssign(cells[i].key, 0)
        end
    else
        local id = R.regionSeq
        R.regionSeq = R.regionSeq + 1
        local sprite = {}
        for i = 1, #cells do
            local cell = cells[i]
            sprite[cell.key] = SpriteForCell(cell.stoneN, cell.deepN,
                cell[1], cell[2], regionStone, regionDeep)
        end
        R.regions[id] = { enclosed = true, refs = 0, sprite = sprite }
        for i = 1, #cells do
            RegionAssign(cells[i].key, id)
        end
    end
    RefreshReveal()
end
-- 种子入队。force = 方块变了，算过也要重算（分裂 / 合并）；懒种子只排还没
-- 算过区域的空气格（开局渐进覆盖，算完不再重排）。
local function MaskSeed(col, row, force)
    if R.maskEnabled ~= true or not Grid.IsReady() then return end
    if not Grid.InRange(col, row) then return end
    local key = col .. ":" .. row
    local cur = R.seedQueued[key]
    if cur == "force" then return end
    if force == true then
        if cur == nil then R.seedQueue[#R.seedQueue + 1] = key end
        R.seedQueued[key] = "force"
        return
    end
    if cur ~= nil or R.regionOf[key] ~= nil then return end
    R.seedQueued[key] = "lazy"
    R.lazyQueue[#R.lazyQueue + 1] = key
end
-- 方块变更入口（挖/放都会走到）：这一格排强种子。实心格在消化时只展开
-- 空气邻居，不会沿岩石链式扩散；空气格直接泛洪。
function R.NoteCellChange(col, row)
    MaskSeed(col, row, true)
end
-- script.lua 轮询本机玩家位置后推格子进来：玩家身处封闭区域 → 本端揭示。
function R.SetPlayerCell(col, row)
    R.playerKey = (col ~= nil and row ~= nil) and (col .. ":" .. row) or nil
    RefreshReveal()
end
-- 消化种子队列（预算内）。强种子优先——方块变更量小但不能被懒种子压住。
-- 同一批里已经泛洪过的格子（batchFilled）直接跳过：挖开一格会同时排起
-- 好几颗落在同一区域的种子，第一颗就把整个合并区域算完了。
local function ProcessSeeds()
    if R.seedHead > #R.seedQueue and R.seedHeadL > #R.lazyQueue then
        return
    end
    local batchFilled = {}
    local visits = R.maskVisitsPerFrame
    local processed = 0
    local function ProcessOne(key, isForce)
        local c, r = key:match("^(-?%d+):(-?%d+)$")
        if c == nil then return end
        c, r = tonumber(c), tonumber(r)
        local t = Store.At(c, r)
        if t ~= nil and t ~= 0 then
            -- 实心格（刚放回方块）：空气邻居重算（分裂 / 复遮）
            for i = 1, 4 do
                local dir = NEIGHBOURS[i]
                local nc, nr = c + dir[1], r + dir[2]
                if Grid.InRange(nc, nr) then
                    local nt = Store.At(nc, nr)
                    if nt == nil or nt == 0 then
                        MaskSeed(nc, nr, true)
                    end
                end
            end
            return
        end
        local open, cells, regionStone, regionDeep, touchedOld, reason =
            FillRegion(c, r, batchFilled)
        ApplyRegion(open, cells, regionStone, regionDeep, touchedOld, reason)
        visits = visits - #cells
        processed = processed + 1
    end
    local queue = R.seedQueue
    while R.seedHead <= #queue and visits > 0 do
        local key = queue[R.seedHead]
        queue[R.seedHead] = false
        R.seedHead = R.seedHead + 1
        local flag = R.seedQueued[key]
        if flag ~= nil then R.seedQueued[key] = nil end
        if flag ~= nil and batchFilled[key] ~= true then
            ProcessOne(key, true)
        end
        if processed >= R.maskSeedsPerFrame then break end
    end
    if R.seedHead > #queue then
        R.seedQueue = {}
        R.seedHead = 1
    end
    queue = R.lazyQueue
    while R.seedHeadL <= #queue and visits > 0 do
        local key = queue[R.seedHeadL]
        queue[R.seedHeadL] = false
        R.seedHeadL = R.seedHeadL + 1
        local flag = R.seedQueued[key]
        if flag == "lazy" then R.seedQueued[key] = nil end
        if flag == "lazy" and batchFilled[key] ~= true
            and R.regionOf[key] == nil then
            ProcessOne(key, false)
        end
        if processed >= R.maskSeedsPerFrame then break end
    end
    if R.seedHeadL > #queue then
        R.lazyQueue = {}
        R.seedHeadL = 1
    end
end
-- 这一格空气当前该不该遮 / 用哪张贴图：直接查区域账本（nil = 不遮）。
-- 区域还没算到的格子先不遮，种子消化完下一轮扫描自然补上。
local function MaskSpriteFor(col, row)
    if R.rockStone == nil and R.rockDeep == nil then return nil end
    local key = col .. ":" .. row
    local id = R.regionOf[key]
    if id == nil or id == 0 then return nil end
    local reg = R.regions[id]
    if type(reg) ~= "table" or reg.enclosed ~= true then return nil end
    if id == R.revealedRegion then return nil end
    return reg.sprite[key]
end
-- 这一格的流向与平淌距离：沿液体连贯段朝两侧找最近的供水点。
-- 供水点 = 液体源头本体，或上方还有同种液体的那一格（水从上面灌下来）。
-- 正下方还能流（空或同液体）就是垂直下落，朝下且不满格偏移。
-- 返回 side（down / left / right）与到水源的累计步数。
-- 横向与下落共用同一套累计：下落承接上游继续加一，不重置成满格。
local FLOW_SCAN = 12
local function IsLiquid(col, row, liquid)
    local t = Store.At(col, row)
    return t ~= 0 and R.liquid[t] == liquid
end
-- 供水点：液体源头本体，或上方还有同种液体的格（水从上面灌下来）
local function IsFeed(col, row, liquid)
    local t = Store.At(col, row)
    if t == 0 or R.liquid[t] ~= liquid then return false end
    if R.isSource[t] == true then return true end
    return IsLiquid(col, row - R.downSign, liquid)
end
-- 上游一格：正上方仍是同种液体就取它（下落承接），否则取本行的供水侧。
-- 返回 col, row；没有上游返回 nil。
local function UpstreamOf(col, row, liquid)
    local upRow = row - R.downSign
    if IsLiquid(col, upRow, liquid) then return col, upRow end
    local leftDist, rightDist
    for i = 1, FLOW_SCAN do
        if leftDist == nil then
            local t = Store.At(col - i, row)
            if t == 0 or R.liquid[t] ~= liquid then
                leftDist = false
            elseif IsFeed(col - i, row, liquid) then
                leftDist = i
            end
        end
        if rightDist == nil then
            local t = Store.At(col + i, row)
            if t == 0 or R.liquid[t] ~= liquid then
                rightDist = false
            elseif IsFeed(col + i, row, liquid) then
                rightDist = i
            end
        end
        if leftDist ~= nil and rightDist ~= nil then break end
    end
    local hasL = (type(leftDist) == "number")
    local hasR = (type(rightDist) == "number")
-- 供水侧在本行左侧：水流从左边过来，上游就是左边那一格
    if hasL and hasR then
        if leftDist <= rightDist then return col - 1, row end
        return col + 1, row
    end
    if hasL then return col - 1, row end
    if hasR then return col + 1, row end
    return nil
end
local function FlowInfo(col, row, blockType)
    local liquid = R.liquid[blockType]
    if liquid == nil then return "down", 0 end
-- 沿上游回溯到水源，步数即累计格数；上限 FLOW_SCAN 防止长水面反复扫
    local run, curCol, curRow = 0, col, row
    local firstCol, firstRow -- 首次找到的上游格
    for _ = 1, FLOW_SCAN do
        local uc, ur = UpstreamOf(curCol, curRow, liquid)
        if run == 0 then firstCol, firstRow = uc, ur end
        if uc == nil then break end
        if R.isSource[Store.At(uc, ur)] == true then
            run = run + 1
            break
        end
        run = run + 1
        curCol, curRow = uc, ur
    end
-- 方向：上游在正上方 = 下落；在上游同侧 = 朝那一侧的反方向淌
    local uc, ur = firstCol, firstRow
    if uc == nil then return "down", run end
    if ur ~= row then return "down", run end
    if uc < col then return "right", run end
    if uc > col then return "left", run end
    return "down", run
end
-- 厚度档：平淌距离每多 1 格降一档（0 = 满格）。上限由可用贴图档数封顶。
local function ThickLevel(run)
    if R.thickPerCell ~= true then return 0 end
    local n = tonumber(run) or 0
    if n < 1 then return 0 end
    if n > THICK_LEVELS then n = THICK_LEVELS end
    return math.floor(n)
end
-- 流向缓存：格名 -> { side, run, bucket }。流向只在周围方块变化时才变，
-- 按帧段复用，避免每帧把整片水面重扫一遍。
R.sideCache = {}
R.sideBuckets = 15
local function FlowInfoFor(name, col, row, blockType)
    local bucket = math.floor(R.frame / R.sideBuckets)
    local rec = R.sideCache[name]
    if rec ~= nil and rec.bucket == bucket and rec.rev == Store.rev and rec.bt == blockType then return rec.side, rec.run end
    local side, run = FlowInfo(col, row, blockType)
-- 缓存按格名存：超过上限整份丢掉重建，避免长时间游玩后无限增长
    if R.sideCount == nil then R.sideCount = 0 end
    if rec == nil then R.sideCount = R.sideCount + 1 end
    if R.sideCount > 4096 then
        R.sideCache = {}
        R.sideCount = 1
    end
    R.sideCache[name] = { side = side, run = run, bucket = bucket, rev = Store.rev, bt = blockType }
    return side, run
end
-- 方块当前该用的贴图名。
-- 液体一律静态：横向铺开按厚度档取变薄贴图（垂直下落恒为满格）。
-- 带 anim 的方块（下界传送门）按共享帧号换帧。
local function AnimSprite(col, row, blockType, base, cellName)
    local liquid = R.liquid[blockType]
    if liquid ~= nil then
        local side, run = FlowInfoFor(cellName or ControlName(col, row), col, row, blockType)
-- 下落格不参与厚度分档：竖直方向没有"铺开距离"这回事
        local level = 0
        if side ~= "down" then level = ThickLevel(run) end
        local name = R.still[liquid] or base
        if level >= 1 then name = string.format("%s_T%d", name, level) end
        return name
    end
    local anim = R.anim[blockType]
    if anim == nil then return base end
    local idx = math.floor(R.frame / anim.step) % anim.frames
    local sprite = anim.sprites[idx] -- 同类型同一帧共享贴图名
    if sprite == nil then
        sprite = string.format("%s_%02d", base, idx)
        anim.sprites[idx] = sprite
    end
    return sprite
end
-- 读取一格用于合批的最终外观，不改写数据：返回 最终贴图名, 是否遮罩封面, 方块类型
R.DescribeCell = function(col, row)
    if R.enabled ~= true or not Grid.IsReady() then return nil end
    local bt = Store.At(col, row)
    if bt == nil or bt == 0 then return nil end
    local sprite, cover = SpriteFor(col, row, bt)
    if sprite == nil then return nil end
    if cover ~= true then
        if R.liquid[bt] ~= nil or IsAnimated(bt) then return nil end
        sprite = AnimSprite(col, row, bt, sprite)
    end
    return sprite, cover == true, bt
end
-- 登记一张批量平铺贴图：原始贴图名 -> 形状(cols x rows) -> 批量贴图名
R.RegisterBatch = function(original, name, cols, rows)
    local c = MCFBlocks.BatchConfig
    if type(c) ~= "table" or type(original) ~= "string" or type(name) ~= "string"
        or type(cols) ~= "number" or type(rows) ~= "number" then return false end
    R.atlasByOriginal = R.atlasByOriginal or {}
    R.atlasByOriginal[original] = R.atlasByOriginal[original] or {}
    R.atlasByOriginal[original][tostring(cols) .. "x" .. tostring(rows)] = name
    R.spriteToOriginal = R.spriteToOriginal or {}
    R.spriteToOriginal[name] = original
    return true
end
-- 删除一个世界层方块控件。
local function DeleteName(name)
    if type(name) ~= "string" then return false end
    Util.WithControlFrame(R.controlFrame, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
    end)
    local existed = R.set[name] ~= nil
    R.set[name] = nil
    R.cellCol[name], R.cellRow[name] = nil, nil
    R.sprite[name] = nil
    R.animated[name] = nil
    if type(R.night) == "table" and type(R.night.applied) == "table" then
        R.night.applied[name] = nil
        R.night.litSet[name] = nil
    end
    if type(R.stale) == "table" then R.stale[name] = nil end
    if existed then
        R.count = R.count - 1
        R.deleted = R.deleted + 1
    end
    return existed
end
-- 某一格的方块没了（玩家挖掉）：立刻删掉对应控件，不等剔除扫描
function R.RemoveCell(col, row)
    local name = ControlName(col, row)
    local existed = R.set[name] ~= nil
-- 即使 set 里已经没有它，也按名字删一次：可能是上一次删除没成功留下的残影
    DeleteName(name)
-- 这一格若画过地下遮罩也一并清掉：放回方块 / 下一轮扫描按新数据重算
    DeleteName(MaskName(col, row))
-- 周围的液体流向依赖这一格，缓存整份作废（下次扫描按新邻居重算）
    R.sideCache = {}
    R.sideCount = 0
-- 方块变了：排强种子重算所在区域（挖开 = 合并揭示；放回 = 分裂复遮）。
-- script.lua 的挖掉 / 放回两条路都会走到这里，一处挂钩全覆盖。
    MaskSeed(col, row, true)
    return existed
end
function R.Clear()
-- 区域账本整个作废：换图 / 重开后的世界是另一片格子
    R.regionOf = {}
    R.regions = {}
    R.regions[0] = { open = true }
    R.regionSeq = 1
    R.seedQueue = {}
    R.lazyQueue = {}
    R.seedQueued = {}
    R.seedHead = 1
    R.seedHeadL = 1
    R.revealedRegion = nil
    R.playerKey = nil
-- 遮罩盖住的空气格也作废：换图后格子编号全变，留着上一局的会把矿误盖成岩石
    R.hidden = {}
    R.hiddenRev = nil
-- ★ 以 R.set（真正存活的控件名）为准，再并上 R.list 的残影：
--   R.list 是扫描数组，可能有空洞 / 与 set 失步；只按 list 清理会漏掉
--   控件，而 set 被清空后空气格分支也不会再删它们 —— 屏幕上就永远残留。
-- 合批层（实心方块 / 矿洞背景）先交出仍存活控件名与特效，由 Render.Clear 统一清理
    local batched = MCFBlocks.Batching
    local batchNames = nil
    if type(batched) == "table" then
        if type(batched.CollectSolidNames) == "function" then batchNames = batched.CollectSolidNames() end
        if type(batched.ClearCave) == "function" then batched.ClearCave() end
    end
    local names, seen = {}, {}
    if type(batchNames) == "table" then
        local i
        for i = 1, #batchNames do
            local bn = batchNames[i]
            if type(bn) == "string" and seen[bn] ~= true then
                seen[bn] = true
                names[#names + 1] = bn
            end
        end
    end
    for name in pairs(R.set) do
        if type(name) == "string" and seen[name] ~= true then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    for i = 1, #R.list do
        local name = R.list[i]
        if type(name) == "string" and seen[name] ~= true then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    local removed = 0
    if type(DeleteControl) == "function" then
        for i = 1, #names do
            DeleteName(names[i])
            removed = removed + 1
        end
    end
-- 删除指令可能在物理帧被吞掉：把所有名字挂进 stale，由显示帧复核补删。
-- CreateOne / CreateMask 建出同名控件时会主动摘掉，不会误删新控件。
    if type(R.stale) ~= "table" then R.stale = {} end
    for i = 1, #names do R.stale[names[i]] = 0 end
    R.count = 0
    R.list = {}
    R.set = {}
    R.sprite = {}
    R.animated = {}
    R.cellCol, R.cellRow = {}, {}
    R.animationFrame = nil
    if type(R.ResetNightTint) == "function" then R.ResetNightTint() end
    if type(R.ResetNightActors) == "function" then R.ResetNightActors() end
-- 流向缓存与格子坐标绑定：换图 / 换维度后整份作废
    R.sideCache = {}
    R.sideCount = 0
    R.cursor = 0
-- 扫描游标一起归零（切维度 / 换图整层重建）：否则重建的头几帧会先扫旧游标
-- 那一段，画面看起来像"只画了一半"，要等游标绕回来才补齐
    R.scanCol = 0
    R.scanRow = 0
-- 扫描状态归零：换图后第一帧按全新视野整遍重扫
    R.viewValid = false
    R.scanDirty = true
    R.scanLeft = 0
    R.scanRev = nil
    R.retryIn = 0
    R.scanFail = false
    R.cullLeft = 0
    R.lodActive = false
    R.batchActive = nil
    return removed
end
-- 显示帧兜底：复核并补删"删除指令被吞掉"的控件。
-- 每帧小预算；名字已重新建出来（R.set 命中）则直接放过。
function R.SweepStale()
    local stale = R.stale
    if type(stale) ~= "table" then return 0 end
    local budget = 24
    local retried = 0
    for name, tries in pairs(stale) do
        if budget <= 0 then break end
        budget = budget - 1
        if type(name) ~= "string" or R.set[name] ~= nil then
            stale[name] = nil
        else
            local exists = false
            if type(ControlExists) == "function" then
                local okE, resE = MCF_Invoke(ControlExists, "", name)
                exists = (okE and resE == true)
            end
            if not exists or (tonumber(tries) or 0) >= 600 then
                stale[name] = nil
            else
                stale[name] = (tonumber(tries) or 0) + 1
                Util.WithControlFrame(R.controlFrame, function()
                    if type(DeleteControl) == "function" then
                        MCF_Invoke(DeleteControl, "", name)
                    end
                end)
                retried = retried + 1
            end
        end
    end
    return retried
end
local function DeleteAt(pos)
    local name = R.list[pos]
    if type(name) ~= "string" then return false end
    DeleteName(name)
    R.list[pos] = false  -- keep slots stable, compact later
    return true
end
-- LOD 激活时按预算清理逐格方块 / 遮罩控件（从列表尾端弹出，删除后置空）
local function LodSuppressStep()
    local budget = math.floor(tonumber(R.lodDeletePerFrame) or 1200)
    if budget < 1 then budget = 1 end
    local deleted = 0
    local list = R.list
    while #list > 0 and deleted < budget do
        local pos = #list
        local name = list[pos]
        list[pos] = nil
        if type(name) == "string" then
            DeleteName(name)
            deleted = deleted + 1
        end
    end
    if #list == 0 then R.cursor = 0 end
    return deleted
end
R.LodSuppressStep = LodSuppressStep
-- 切换缩放 LOD 的逐格方块开关；关闭时下一次 Frame 会按新视野整遍重扫
function R.SetLodActive(on)
    local want = (on == true)
    if R.lodActive == want then return false end
    R.lodActive = want
    R.scanLeft = 0
    R.cullLeft = 0
    R.viewValid = false
    if want then
        R.scanDirty = false
    else
        R.scanDirty = true
        R.scanRev = nil
    end
    return true
end
local function Compact()
    local list = R.list
    local n = #list
    if n < 64 or R.count > n * 0.7 then return end
    local out = {}
    for i = 1, n do
        local name = list[i]
        if name ~= nil and name ~= false then out[#out + 1] = name end
    end
    R.list = out
    R.cursor = 0
end
-- 在世界坐标系里真正建一个 sprite 控件：先试一次，同名残影还在时
-- 删掉旧控件再试一次。返回是否真的建出来了。
local function AddControl(name, sprite, x, y)
    local size = Grid.cellSize
    local pos = { x = x, y = y, z = R.depth }
    local sizeVec = { x = size, y = size, z = 0 }
    local created = false
    Util.WithControlFrame(R.controlFrame, function()
        local ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite, R.anchor, sizeVec, pos, true)
        if ok and res ~= false then created = true end
-- 同名残影还在时 Add 会失败：先删掉旧控件再试一次。
-- （正常路径只多一次失败判断，不会每块都多调一次删除。）
        if not created and type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
            ok, res = MCF_Invoke(AddSpriteControl, "", name, sprite, R.anchor, sizeVec, pos, true)
            if ok and res ~= false then created = true end
        end
    end)
    return created
end
-- 只换控件贴图不删建（动画帧推进走这条，比重建控件便宜得多）。
-- 注意 API 签名：SetControlSprite(name, sprite) 的第一个参数是【控件名】，
-- 不是 parent——传 ("", name, sprite) 会去找名为 "" 的控件，调用不报错但
-- 什么都没换，贴图就永远停在创建那一帧。station.lua 的 SetSprite 同款套路：
-- 先走 2 参的全局查找，失败再退到带 parent 的版本。
local function SetSpriteOnControl(name, sprite)
    local done = false
    Util.WithControlFrame(R.controlFrame, function()
        if type(SetControlSprite) == "function" then
            done = MCF_Invoke(SetControlSprite, name, sprite) == true
        end
        if not done and type(SetControlSpriteByParent) == "function" then
            done = MCF_Invoke(SetControlSpriteByParent, "", name, sprite) == true
        end
    end)
    if done then
        R.sprite[name] = sprite
    end
    return done
end
-- ===== 黑夜方块自身着色（替代全屏世界控件遮罩）=====
local function NightColourFor(k)
    local cache = R.night.colours
    local col = cache[k]
    if col ~= nil then return col end
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, k, k, k, 255)
        if ok and made ~= nil then
            cache[k] = made
            return made
        end
    end
    col = { r = k, g = k, b = k, a = 255 }
    cache[k] = col
    return col
end
-- 这一格当前该用的方块着色亮度（0-255 乘色）：
--   · 调试光矩形内保持原色 255；
--   · 受光格（已从黑幕镂空）直接取光照强度（0-255，已按每格衰减），不低于黑夜底色；
--   · 未受光格只在该格"目标透明度 > 实际盖着的黑幕透明度"时补差（矿洞带内的实心格由方块自己补暗）：
--     k = 255 × (255 - 目标) / (255 - 黑幕)；其余保持原色 255，不双重压暗。
-- 目标 / 黑幕透明度由 NightMask 的 alphaAt 给出，没有就都用全屏透明度
local function NightCellKeep(col, row)
    local n = R.night
    local base = tonumber(n.alpha) or 0
    local target, masked = base, base -- 该格目标透明度 / 实际盖着的黑幕透明度
    local alphaAt = n.alphaAt
    if type(alphaAt) == "function" then
        local t, m = alphaAt(col, row)
        if t ~= nil then target = t end
        if m ~= nil then masked = m end
    end
    if target <= 0 then return 255 end
    local x, y = Grid.WorldCellCorner(col, row)
    if x == nil or y == nil then return 255 end
    local size = Grid.cellSize or 0
    local lights = n.lights
    local i -- 调试光矩形索引
    if type(lights) == "table" and #lights > 0 then
        for i = 1, #lights do
            local lt = lights[i]
            if type(lt) == "table" and x < lt.x2 and x + size > lt.x1
                and y < lt.y2 and y + size > lt.y1 then
                return 255
            end
        end
    end
    local lv = 0 -- 方块光照等级
    local levelAt = n.levelAt
    if type(levelAt) == "function" then lv = tonumber(levelAt(col, row)) or 0 end
    if lv <= 0 then
        if target <= masked or masked >= 255 then return 255 end
        local k = 255 * (255 - target) / (255 - masked)
        if k < 0 then k = 0 elseif k > 255 then k = 255 end
        return math.floor(k + 0.5)
    end
    local maxL = tonumber(n.maxLevel) or 255
    if maxL < 1 then maxL = 255 end
    if lv >= maxL then return 255 end
-- 受光格亮度直接取光照强度（0-255），不低于黑夜底色（255 - 目标透明度）
    local v = lv
    local base = 255 - target
    if v < base then v = base end
    if v > 255 then v = 255 end
    return math.floor(v + 0.5)
end
-- 供 CaveBg 按同一公式给矿洞背景分档（返回 0-255 保留亮度）
R.NightCellKeep = NightCellKeep
-- 给一个方块 / 地下遮罩控件套夜间色；insideFrame = true 表示调用方已经在 WithControlFrame 内
local function ApplyNightColour(name, insideFrame)
    if type(SetControlColour) ~= "function" then return false end
    if type(name) ~= "string" or R.set[name] == nil then return false end
    local col, row = R.cellCol[name], R.cellRow[name] -- 已登记的格坐标
    if col == nil or row == nil then return false end
    local k = NightCellKeep(col, row)
    local applied = R.night.applied
    if applied[name] == k then return false end
-- 新建控件默认就是白色原色：白天 / 光区首次不用多调一次 SetControlColour
    if applied[name] == nil and k == 255 then
        applied[name] = 255
        return false
    end
    local colour = NightColourFor(k)
    local done = false
    if insideFrame then
        local ok = MCF_Invoke(SetControlColour, "", name, colour)
        done = (ok ~= false)
    else
        Util.WithControlFrame(R.controlFrame, function()
            local ok = MCF_Invoke(SetControlColour, "", name, colour)
            done = (ok ~= false)
        end)
    end
    if done then
        applied[name] = k
        return true
    end
    return false
end
-- 清空着色缓存（控件本身即将被删或已不存在，不需要调引擎）
function R.ApplyNightTintTo(name)
    return ApplyNightColour(name, false)
end
function R.ResetNightTint()
    local n = R.night
    n.alpha = 0
    n.k = 255
    n.lights = {}
    n.lightsKey = ""
    n.holes = {}
    n.holesKey = ""
    n.applied = {}
    n.levelAt = nil
    n.maxLevel = 255
    n.sourceKey = ""
    n.lit = nil
    n.litSet = {}
    n.alphaAt = nil
    n.caveAlpha = 0
end
-- 重建受光格在屏控件列表：光照镂空矩形与调试光矩形覆盖的格子里已画出的控件全部记入，
-- 外加之前着过色、现在已不受光的控件（它们要复位成原色）
local function BuildLitList()
    local n = R.night
    local list = {}   -- 受光列表：{ name, col, row }
    local seen = {}   -- 已进列表的控件名
    local ox = tonumber(Grid.originX) or 0 -- 网格原点 x
    local oy = tonumber(Grid.originY) or 0 -- 网格原点 y
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    local cols = tonumber(Grid.columns) or 0 -- 网格列数
    local rows = tonumber(Grid.rows) or 0 -- 网格行数
    local function addRects(rects)
        if type(rects) ~= "table" or cell <= 0 then return end
        local i, c, r, name
        for i = 1, #rects do
            local q = rects[i]
            if type(q) == "table" then
                local c1 = math.floor(((tonumber(q.x1) or ox) - ox) / cell + 0.01)
                local c2 = math.ceil(((tonumber(q.x2) or ox) - ox) / cell - 0.01) - 1
                local r1 = math.floor(((tonumber(q.y1) or oy) - oy) / cell + 0.01)
                local r2 = math.ceil(((tonumber(q.y2) or oy) - oy) / cell - 0.01) - 1
                if c1 < 0 then c1 = 0 end
                if r1 < 0 then r1 = 0 end
                if c2 > cols - 1 then c2 = cols - 1 end
                if r2 > rows - 1 then r2 = rows - 1 end
                for c = c1, c2 do
                    for r = r1, r2 do
                        name = R.PREFIX .. c .. "_" .. r
                        if R.set[name] ~= nil and seen[name] == nil then
                            seen[name] = true
                            list[#list + 1] = { name, c, r }
                        end
                        name = MASK_PREFIX .. c .. "_" .. r
                        if R.set[name] ~= nil and seen[name] == nil then
                            seen[name] = true
                            list[#list + 1] = { name, c, r }
                        end
                    end
                end
            end
        end
    end
    addRects(n.holes)
    addRects(n.lights)
-- 岩层带内的不透明格：黑幕只盖地表档，差额由方块自己补，必须进着色列表
    local RK = MCFBlocks.Rock
    if RK ~= nil and RK.on == true and RK.ready == true and RK.cells > 0 then
        local rect = R.viewRect -- 当前视野
        local cols = tonumber(Grid.columns) or 0 -- 网格列数
        local sign = ((tonumber(RK.sign) or 1) < 0) and -1 or 1 -- 行号增大的方向是不是"下"
        local opaque = R.opaque -- 方块是否整格不透明
        local c1, c2 = rect[1], rect[2] -- 视野列范围（夹到网格内）
        if c1 < 0 then c1 = 0 end
        if c2 > cols - 1 then c2 = cols - 1 end
        local c, d, r, top, t, bname -- 列 / 带内序号 / 行 / 岩层顶 / 方块类型 / 控件名
        for c = c1, c2 do
            top = RK.top[c]
            if top ~= nil then
                for d = 0, RK.cells - 1 do
                    r = top + d * sign
                    t = Store.At(c, r)
                    if t ~= 0 and (opaque == nil or opaque[t] ~= false) then
                        bname = R.PREFIX .. c .. "_" .. r
                        if R.set[bname] ~= nil and seen[bname] == nil then
                            seen[bname] = true
                            list[#list + 1] = { bname, c, r }
                        end
                    end
                end
            end
        end
    end
    local name, k -- 控件名与其已着色亮度
    for name, k in pairs(n.applied) do
        if k ~= 255 and seen[name] == nil then
            local cs, rs = R.cellCol[name], R.cellRow[name] -- 在屏控件的格坐标
            if cs ~= nil then
                seen[name] = true
                list[#list + 1] = { name, cs, rs }
            end
        end
    end
    n.lit = list
    n.litSet = seen
end
-- 新建控件的格子受光：登记进受光列表，之后透明度变化才会跟着刷新
local function RegisterLit(name, col, row)
    local n = R.night
    if n.lit == nil or n.litSet[name] ~= nil then return end
    local k = n.applied[name]
    if k ~= nil and k < 255 then
        n.litSet[name] = true
        n.lit[#n.lit + 1] = { name, col, row }
    end
end
-- NightMask 在每帧 Render.Frame 前调用：透明度 / 矿洞深处透明度 / 调试光区 / 光照图变化时只刷新着色列表里的在屏方块控件；
-- 什么都没变时直接返回（稳态零开销）。lights / holes 按表引用比较，调用方内容没变就不要换新表；
-- alphaAt(col, row) 返回该格的 目标透明度, 实际盖着的黑幕透明度
function R.UpdateNightTint(alpha, lights, holes, levelAt, maxLevel, sourceKey, alphaAt, caveAlpha)
    local n = R.night
    local a = tonumber(alpha) or 0
    if a < 0 then a = 0 elseif a > 255 then a = 255 end
    a = math.floor(a + 0.5)
    local list = (type(lights) == "table") and lights or {}
    local holeList = (type(holes) == "table") and holes or {}
    local ml = tonumber(maxLevel) or 255
    if ml < 1 then ml = 255 end
    local fn = (type(levelAt) == "function") and levelAt or nil
    local sk = tostring(sourceKey or "")
    local aa = (type(alphaAt) == "function") and alphaAt or nil
    local ca = math.floor((tonumber(caveAlpha) or 0) + 0.5) -- 矿洞深处目标透明度
    local alphaChanged = (n.alpha ~= a or n.caveAlpha ~= ca) -- 全屏 / 矿洞透明度是否变了
    local lightChanged = (n.lights ~= list or n.holes ~= holeList or n.levelAt ~= fn
        or n.maxLevel ~= ml or n.sourceKey ~= sk or n.alphaAt ~= aa) -- 光照 / 调试光是否变了
    if not alphaChanged and not lightChanged and n.lit ~= nil then return 0 end
    n.alpha = a
    n.k = 255 - a
    n.caveAlpha = ca
    n.lights = list
    n.holes = holeList
    n.levelAt = fn
    n.maxLevel = ml
    n.sourceKey = sk
    n.alphaAt = aa
    if type(SetControlColour) ~= "function" then return 0 end
    if lightChanged or n.lit == nil then BuildLitList() end
    local changed = 0
    local lit = n.lit
    local keep = {} -- 压缩后的受光列表（控件已删除的条目丢掉）
    local i -- 受光列表索引
    Util.WithControlFrame(R.controlFrame, function()
        for i = 1, #lit do
            local item = lit[i]
            local name = item[1]
            if R.set[name] == nil then
                n.litSet[name] = nil
            else
                keep[#keep + 1] = item
                if ApplyNightColour(name, true) then changed = changed + 1 end
            end
        end
    end)
    n.lit = keep
    return changed
end
-- ===== 黑夜人物 / 生物遮罩（纯白矩形贴图染黑，alpha 与方块压暗一致，不再用椭圆渐变）=====
local ACTOR_SHADE_SPRITE = "MCFF_BAR_WHITE"
local ACTOR_SHADE_FALLBACK = "MCFF_BAR_WHITE"
local ACTOR_SHADE_Z = -202
local ACTOR_SHADE_MAX = 64
local function ActorInLights(box, lights)
    if type(lights) ~= "table" or #lights <= 0 then return false end
    local cx = box.x + box.w * 0.5
    local cy = box.y + box.h * 0.5
    local i
    for i = 1, #lights do
        local lt = lights[i]
        if type(lt) == "table" and cx >= lt.x1 and cx <= lt.x2 and cy >= lt.y1 and cy <= lt.y2 then
            return true
        end
    end
    return false
end
local function ActorShadeColour(alpha)
    local an = R.actorNight
    local col = an.colours[alpha]
    if col ~= nil then return col end
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, 0, 0, 0, alpha)
        if ok and made ~= nil then
            an.colours[alpha] = made
            return made
        end
    end
    col = { r = 0, g = 0, b = 0, a = alpha }
    an.colours[alpha] = col
    return col
end
local function CreateActorShade(name, box)
    if type(AddSpriteControl) ~= "function" then return nil end
    local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
    local made = false
    local ok, res = MCF_Invoke(AddSpriteControl, "", name, ACTOR_SHADE_SPRITE, anchor,
        { x = box.w, y = box.h, z = 0 }, { x = box.x, y = box.y, z = ACTOR_SHADE_Z }, true)
    if ok and res ~= false then made = true end
    if not made then
        ok, res = MCF_Invoke(AddSpriteControl, "", name, ACTOR_SHADE_FALLBACK, anchor,
            { x = box.w, y = box.h, z = 0 }, { x = box.x, y = box.y, z = ACTOR_SHADE_Z }, true)
        if ok and res ~= false then made = true end
    end
    if not made then return nil end
    return { name = name, exists = true, x = box.x, y = box.y, w = box.w, h = box.h, alpha = -1 }
end
function R.ResetNightActors()
    local an = R.actorNight
    if type(DeleteControl) == "function" then
        local i
        Util.WithControlFrame(R.controlFrame, function()
            for i = 1, #an.controls do
                local c = an.controls[i]
                if c ~= nil and c.exists == true then
                    MCF_Invoke(DeleteControl, "", c.name)
                end
            end
        end)
    end
    an.controls = {}
end
local function HideActorControl(c)
    if c == nil or c.exists ~= true or c.alpha == 0 then return false end
    local okC = MCF_Invoke(SetControlColour, "", c.name, ActorShadeColour(0))
    if okC ~= false then
        c.alpha = 0
        return true
    end
    return false
end
-- NightMask 每帧调用：alpha / 调试光 / 人物矩形变化时更新暗影控件；调试光矩形内的 actor 透明度为 0
function R.UpdateNightActors(alpha, lights, actors)
    local an = R.actorNight
    local a = tonumber(alpha) or 0
    if a < 0 then a = 0 elseif a > 255 then a = 255 end
    a = math.floor(a + 0.5)
    if type(SetControlColour) ~= "function" then return 0 end
    local list = (type(actors) == "table") and actors or {}
    local use = #list
    if use > ACTOR_SHADE_MAX then use = ACTOR_SHADE_MAX end
    local lightList = (type(lights) == "table") and lights or {}
    local changed = 0
    Util.WithControlFrame(R.controlFrame, function()
        local i
        for i = 1, use do
            local box = list[i]
            local valid = false
            if type(box) == "table" then
                local x = tonumber(box.x)
                local y = tonumber(box.y)
                local w = tonumber(box.w)
                local h = tonumber(box.h)
                if x ~= nil and y ~= nil and w ~= nil and h ~= nil and w > 0.5 and h > 0.5 then
                    valid = true
                    local c = an.controls[i]
                    if c == nil or c.exists ~= true then
                        c = CreateActorShade("mcf_night_actor_" .. tostring(i), { x = x, y = y, w = w, h = h })
                        an.controls[i] = c
                    end
                    if c ~= nil then
                        if c.w ~= w or c.h ~= h then
                            if type(SetControlSize) == "function" then
                                local okS = MCF_Invoke(SetControlSize, "", c.name, { x = w, y = h })
                                if okS then c.w, c.h = w, h end
                            end
                        end
                        if c.x == nil or c.y == nil or math.abs(c.x - x) > 0.2 or math.abs(c.y - y) > 0.2 then
                            if type(SetControlAbsolutePos) == "function" then
                                local okP = MCF_Invoke(SetControlAbsolutePos, "", c.name, { x = x, y = y, z = ACTOR_SHADE_Z })
                                if okP then c.x, c.y = x, y end
                            end
                        end
                        local wantA = a
                        if wantA > 0 and ActorInLights({ x = x, y = y, w = w, h = h }, lightList) then wantA = 0 end
                        if c.alpha ~= wantA then
                            local okC = MCF_Invoke(SetControlColour, "", c.name, ActorShadeColour(wantA))
                            if okC ~= false then
                                c.alpha = wantA
                                changed = changed + 1
                            end
                        end
                    end
                end
            end
            if not valid then
                if HideActorControl(an.controls[i]) then changed = changed + 1 end
            end
        end
-- 多余槽位隐藏为透明（控件保留复用，白天不删建）
        for i = use + 1, #an.controls do
            if HideActorControl(an.controls[i]) then changed = changed + 1 end
        end
    end)
    return changed
end
local function CreateOne(col, row, blockType, sprite, cover)
    if sprite == nil then sprite = R.defs[blockType] end
    if sprite == nil then return false end
    local x, y = Grid.WorldCellCorner(col, row)
    if x == nil then return false end
    local name = ControlName(col, row)
-- 只有真的建出来才算数：贴图名不存在时 AddSpriteControl 会失败，
-- 旧写法先加计数再建，失败也当成"已画出"，预热阶段就会误判成功、
-- 让框架交接并删掉它自己的方块，屏幕上就什么都不剩了。
    if not AddControl(name, sprite, x, y) then
        R.failed = (R.failed or 0) + 1
        R.scanFail = true
        if R.failedName ~= sprite then
            R.failedName = sprite
            Util.Log("sprite create failed: " .. tostring(sprite)
                .. " type=" .. tostring(blockType))
        end
        return false
    end
    R.set[name] = true
    R.cellCol[name], R.cellRow[name] = col, row
    R.sprite[name] = sprite
    ApplyNightColour(name, false)
    RegisterLit(name, col, row)
-- 同名控件刚重建出来：把它从"待复核删除"里摘掉，别让 sweep 删掉新控件
    if type(R.stale) == "table" then R.stale[name] = nil end
-- 被遮罩盖住的贴图不是方块本体：登记进动画表的话，TickAnimation 下一帧
-- 就会把盖层换回本体帧，"未挖开不显示"当场失效。
    if not cover and IsAnimated(blockType) then
        R.animated[name] = blockType
        R.animationFrame = nil
    else
        R.animated[name] = nil
    end
    R.list[#R.list + 1] = name
    R.count = R.count + 1
    R.created = R.created + 1
    return true
end
-- 建一个地下遮罩控件（和方块控件同一套账本，剔除/清理一起走）
local function CreateMask(col, row, sprite)
    if sprite == nil then return false end
    local x, y = Grid.WorldCellCorner(col, row)
    if x == nil then return false end
    local name = MaskName(col, row)
    if not AddControl(name, sprite, x, y) then
        R.failed = (R.failed or 0) + 1
        R.scanFail = true
        if R.failedName ~= sprite then
            R.failedName = sprite
            Util.Log("mask create failed: " .. tostring(sprite))
        end
        return false
    end
    R.set[name] = true
    R.cellCol[name], R.cellRow[name] = col, row
    R.sprite[name] = sprite
    ApplyNightColour(name, false)
    RegisterLit(name, col, row)
    if type(R.stale) == "table" then R.stale[name] = nil end
    R.list[#R.list + 1] = name
    R.count = R.count + 1
    R.created = R.created + 1
    return true
end
-- 空气格的遮罩维护：该遮则建/换贴图，不该遮则删。返回是否新建了控件
local function UpdateMask(col, row)
    local name = MaskName(col, row)
    local sprite = MaskSpriteFor(col, row)
    if sprite == nil then
        if R.set[name] ~= nil then DeleteName(name) end
        return false
    end
    if R.set[name] == nil then
        return CreateMask(col, row, sprite)
    end
    if R.sprite[name] ~= sprite then
        if SetSpriteOnControl(name, sprite) then
            if MCFBlocks.DebugActive == true then R.updated = R.updated + 1 end
        else
            DeleteName(name)  -- 换贴图失败（引擎接口缺失等）：删掉下轮重建
        end
    end
    return false
end
-- delete sprites that left the view rect
local function Cull(rect)
    if #R.list == 0 then return 0 end
    local deleted = 0
    local steps = 0
    local maxSteps = math.min(#R.list, R.deletePerFrame * 2)
    local pos = R.cursor + 1
    while steps < maxSteps do
        if pos > #R.list then
            Compact()
            pos = 1
            if #R.list == 0 then break end
        end
        local name = R.list[pos]
        if name == nil or name == false then
            pos = pos + 1
        else
            local col, row = R.cellCol[name], R.cellRow[name] -- 账本内的控件坐标
            if col == nil then
                DeleteAt(pos)
                deleted = deleted + 1
            else
                local outside = col < rect[1] or col > rect[2] or row < rect[3] or row > rect[4]
-- set 里没有它 = 这一格已经被 R.RemoveCell 删过了，列表里只是残影
                if outside or R.set[name] == nil then
                    DeleteAt(pos)
                    deleted = deleted + 1
                end
            end
            pos = pos + 1
        end
        steps = steps + 1
        if deleted >= R.deletePerFrame then break end
    end
    if pos > #R.list then pos = 1 end
    R.cursor = pos - 1
    return deleted
end
-- 处理视野内的一格：实心格按当前规则定贴图并建 / 换 / 删控件，空气格清掉残留的方块控件。返回是否新建了控件
local function BuildCell(col, row)
    local batching = MCFBlocks.Batching
    if type(batching) == "table" and type(batching.CellCovered) == "function" and batching.CellCovered(col, row) then
        local bname = ControlName(col, row)
        if R.set[bname] ~= nil then DeleteName(bname) end
        local mname = MaskName(col, row)
        if R.set[mname] ~= nil then DeleteName(mname) end
        return 0
    end
    local blockType = Store.At(col, row)
    if blockType ~= 0 then
-- 每格都算一次"最终贴图"：矿被石头盖住时贴图会随透视模式、
-- 鼠标位置、旁边有没有被挖开而变化，所以已经画过的格子也要复核。
-- 动画方块（下界传送门）的贴图名还叠加当前帧号。
        local sprite, cover = SpriteFor(col, row, blockType)
        if sprite ~= nil then
-- 遮罩贴图不是方块本体：套帧动画只会拼出不存在的贴图名（本体被盖成岩石时）
            local name = ControlName(col, row)
            if cover ~= true then sprite = AnimSprite(col, row, blockType, sprite, name) end
-- 这一格若有残留的地下遮罩，先清掉：现在这里是实心方块
            local mname = MaskName(col, row)
            if R.set[mname] ~= nil then DeleteName(mname) end
            if R.set[name] ~= nil and R.sprite[name] ~= sprite then
                if IsAnimated(blockType) then
-- 动画方块换帧很频繁，只换贴图不删建；失败（接口缺失等）退回重建
                    if SetSpriteOnControl(name, sprite) then if MCFBlocks.DebugActive == true then R.updated = R.updated + 1 end end
                else
                    DeleteName(name)
                end
            end
            if R.set[name] == nil then
                if CreateOne(col, row, blockType, sprite, cover) then return 1 end
            else
-- 贴图没变也要同步"这格现在是不是遮罩封面"：
-- 本体从被盖住变成暴露（旁边挖开）要让动画重新接管，反过来要退出动画表，
-- 否则 TickAnimation 会把盖好的岩石又换回本体帧。
                if cover == true or not IsAnimated(blockType) then
                    R.animated[name] = nil
                elseif R.animated[name] ~= blockType then
                    R.animated[name] = blockType
                    R.animationFrame = nil
                end
            end
        end
    else
-- 空气格：先兜底删掉可能残留的方块控件（删除事件丢了 / 上一局残影），
-- 否则被洞穴挖掉的矿会一直留在屏幕上
        local name = ControlName(col, row)
        if R.set[name] ~= nil then DeleteName(name) end
-- 所在封闭区域用岩石贴图填底（地下遮罩）；区域还没算到的格子顺手排懒种子，
-- 预算内渐进算，算完下一轮扫描自然补上
        if R.maskEnabled then
            if UpdateMask(col, row) then return 1 end
            MaskSeed(col, row, false)
        end
    end
    return 0
end
-- 整遍复核的一个切片：从上次游标处扫视野，单帧最多扫 scanMax 格、新建 budgetPerFrame 个控件，
-- 没扫完的留给下一帧（R.scanLeft 记剩余格数）。返回本次新建的控件数
local function ScanPass(rect)
    local colFrom, colTo, rowFrom, rowTo = rect[1], rect[2], rect[3], rect[4]
    local width = colTo - colFrom + 1
    local height = rowTo - rowFrom + 1
    if width < 1 or height < 1 then
        R.scanLeft = 0
        return 0
    end
    local total = width * height
    local budget = R.budgetPerFrame
    if budget > total then budget = total end
    local limit = R.scanMax
    if limit > R.scanLeft then limit = R.scanLeft end
    if limit > total then limit = total end
    local built = 0
    local scanned = 0
    while scanned < limit and built < budget do
        built = built + BuildCell(colFrom + R.scanCol, rowFrom + R.scanRow)
        R.scanCol = R.scanCol + 1
        if R.scanCol >= width then
            R.scanCol = 0
            R.scanRow = R.scanRow + 1
            if R.scanRow >= height then R.scanRow = 0 end
        end
        scanned = scanned + 1
    end
    R.scanLeft = R.scanLeft - scanned
    if R.scanLeft <= 0 then
        R.scanLeft = 0
        R.scanCol = 0
        R.scanRow = 0
    end
    return built
end
-- 视口平移 / 缩放的增量处理：只画新进入视野的条带，离开视野的交给 Cull。
-- o1..o4 = 旧视野，其余为新视野。返回新建立的控件数；
-- 条带太大（例如大幅拉远）或两块视野不相交时返回 nil，改走整遍扫描
local function ShiftView(o1, o2, o3, o4, colFrom, colTo, rowFrom, rowTo)
    local built = 0
    if not R.viewValid or colTo < o1 or colFrom > o2 or rowTo < o3 or rowFrom > o4 then
        return nil
    end
    local l1 = colFrom
    local l2 = (o1 - 1 < colTo) and (o1 - 1) or colTo
    local r1 = (o2 + 1 > colFrom) and (o2 + 1) or colFrom
    local r2 = colTo
    local t1 = (o1 > colFrom) and o1 or colFrom
    local t2 = (o2 < colTo) and o2 or colTo
    local t3 = rowFrom
    local t4 = (o3 - 1 < rowTo) and (o3 - 1) or rowTo
    local b3 = (o4 + 1 > rowFrom) and (o4 + 1) or rowFrom
    local b4 = rowTo
    local cells = 0
    if l2 >= l1 then cells = cells + (l2 - l1 + 1) * (rowTo - rowFrom + 1) end
    if r2 >= r1 then cells = cells + (r2 - r1 + 1) * (rowTo - rowFrom + 1) end
    if t4 >= t3 then cells = cells + (t2 - t1 + 1) * (t4 - t3 + 1) end
    if b4 >= b3 then cells = cells + (t2 - t1 + 1) * (b4 - b3 + 1) end
    if cells > R.scanMax then return nil end
    if l2 >= l1 then
        for col = l1, l2 do
            for row = rowFrom, rowTo do built = built + BuildCell(col, row) end
        end
    end
    if r2 >= r1 then
        for col = r1, r2 do
            for row = rowFrom, rowTo do built = built + BuildCell(col, row) end
        end
    end
    if t4 >= t3 then
        for row = t3, t4 do
            for col = t1, t2 do built = built + BuildCell(col, row) end
        end
    end
    if b4 >= b3 then
        for row = b3, b4 do
            for col = t1, t2 do built = built + BuildCell(col, row) end
        end
    end
    return built
end
function R.Frame(colFrom, colTo, rowFrom, rowTo)
    if R.enabled ~= true then return 0 end
    if not Grid.IsReady() then return 0 end
    if type(AddSpriteControl) ~= "function" then return 0 end
-- 重复纹理合批：相同最终贴图的相邻实心格合并成幂次图集控件，其余方块走逐格路径
    local batching = MCFBlocks.Batching
    if type(batching) == "table" and type(batching.FrameSolid) == "function" then
        local batched = batching.FrameSolid(colFrom, colTo, rowFrom, rowTo)
        R.batchActive = (batched ~= nil) or nil
    end
-- 先消化遮罩区域种子（预算内），再按新账本画
    ProcessSeeds()
    local rect = R.viewRect
    local moved = (rect[1] ~= colFrom or rect[2] ~= colTo or rect[3] ~= rowFrom or rect[4] ~= rowTo)
    local rev = Store.rev
    if rev ~= R.scanRev then
        R.scanRev = rev
        R.scanDirty = true
    end
    local built = 0
    if moved then
        local grown = ShiftView(rect[1], rect[2], rect[3], rect[4], colFrom, colTo, rowFrom, rowTo)
        if grown ~= nil and R.scanLeft > 0 and not R.scanDirty then
            local oldWidth = rect[2] - rect[1] + 1 -- 上次扫描的行宽
            local width = colTo - colFrom + 1 -- 新视口行宽
            local height = rowTo - rowFrom + 1 -- 新视口行数
            if R.scanLeft == (rect[4] - rect[3] + 1 - R.scanRow) * oldWidth - R.scanCol then
                -- 新条带已绘制，把尚未复核的第一个世界坐标换算到新视口。
                local row = rect[3] + R.scanRow - rowFrom -- 遗留行的相对位置
                local col = rect[1] + R.scanCol - colFrom -- 遗留列的相对位置
                R.scanRow = math.max(0, row)
                R.scanCol = row < 0 and 0 or math.max(0, math.min(width - 1, col))
                R.scanLeft = math.max(0, (height - R.scanRow) * width - R.scanCol)
                if R.scanLeft == 0 then R.scanCol, R.scanRow = 0, 0 end
            else
                R.scanCol, R.scanRow, R.scanDirty = 0, 0, true
            end
        elseif grown == nil then
            R.scanCol, R.scanRow = 0, 0
        end
        rect[1], rect[2], rect[3], rect[4] = colFrom, colTo, rowFrom, rowTo
        if grown == nil then
            R.scanDirty = true
        else
            built = grown
        end
        R.viewValid = true
        R.cullLeft = 1 + math.ceil(#R.list / (R.deletePerFrame * 2))
    end
    if R.retryIn > 0 then
        R.retryIn = R.retryIn - 1
        if R.retryIn == 0 then R.scanDirty = true end
    end
    if R.scanDirty then
        R.scanDirty = false
        R.scanLeft = (colTo - colFrom + 1) * (rowTo - rowFrom + 1)
        if R.scanCol > colTo - colFrom or R.scanRow > rowTo - rowFrom then
            R.scanCol, R.scanRow = 0, 0
        end
        R.scanFail = false
    end
    if R.cullLeft > 0 then
        R.cullLeft = R.cullLeft - 1
-- 这一帧删满了：离开视野的控件还没清完，下一帧接着剔除
        if Cull(rect) >= R.deletePerFrame then R.cullLeft = R.cullLeft + 1 end
    end
    if R.scanLeft > 0 then
        built = built + ScanPass(rect)
        if R.scanLeft <= 0 then
-- 一遍扫完：顺手跑一次剔除，把扫描数组里已删控件的残影压实
            R.cullLeft = 1
            if R.scanFail == true then
-- 这一整遍有控件没建出来（贴图名暂时对不上等）：隔一会儿再整遍重试
                R.retryIn = 30
            end
        end
    end
    return built
end
-- script.lua 的 Update 每物理帧同步共享帧号：动画帧号从这里推，全端一致
function R.SetFrame(frame)
    local f = tonumber(frame)
    if f ~= nil then R.frame = f end
end
-- 推进水/岩浆等动画方块的帧：只在帧号真的变了时换贴图。
-- OnUpdate 每显示帧调用；只遍历在屏动画格，没动画时零开销。
function R.TickAnimation()
    if R.enabled ~= true or next(R.animated) == nil then return 0 end
    if R.animationFrame == R.frame and R.animationRev == Store.rev then return 0 end
    R.animationFrame, R.animationRev = R.frame, Store.rev
    local swapped = 0
    for name, blockType in pairs(R.animated) do
        local base = R.defs[blockType]
        if base == nil or R.set[name] == nil then
            R.animated[name] = nil
        else
            local col, row = R.cellCol[name], R.cellRow[name] -- 动画格坐标
            local sprite = AnimSprite(col, row, blockType, base, name) -- 当前应显示的贴图
            if R.sprite[name] ~= sprite then
                if SetSpriteOnControl(name, sprite) then
                    swapped = swapped + 1
                else
                    R.animationFrame = nil
                end
            end
        end
    end
    if swapped > 0 and MCFBlocks.DebugActive == true then R.updated = R.updated + swapped end
    return swapped
end
-- 统计各类定义 / 贴图 / 着色 / 复核缓存条目数（只读，供调试面板）
R.CacheStats = function()
    local function Count(t)
        local n = 0
        if type(t) ~= "table" then return 0 end
        local k
        for k in pairs(t) do if k ~= nil then n = n + 1 end end
        return n
    end
    return {
        defs = Count(R.defs),
        sprites = Count(R.spriteByName),
        atlas = Count(R.atlasByOriginal),
        colours = Count(type(R.night) == "table" and R.night.colours or nil),
        side = Count(R.sideCache),
        stale = Count(R.stale),
        ties = Count(tieCache),
        failed = tonumber(R.failed) or 0,
    }
end
