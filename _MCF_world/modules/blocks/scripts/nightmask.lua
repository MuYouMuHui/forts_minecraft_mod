-- modules/blocks/scripts/nightmask.lua —— 黑夜遮罩 + 方块光源 + 矿洞加深层（整合渲染：全视野大矩形 + 受光格精确镂空）
-- 与方块控件同处 _MCF_world 的 Lua 状态、同一个 OnUpdate 显示帧：
--   · 视野按 TileCells×TileCells 大瓦片（默认 64 格）分类合并：同外观相邻格拼成大片黑幕矩形，镜头平移时世界对齐的瓦片几何保持不变；
--   · 光照由稀疏分块光照（lightgrid.lua）按 16×16 格瓦片增量维护，方块 / 动态光源变化只重算附近瓦片与受影响的可见分类瓦片；
--   · 受光格矩形只按当前视野生成，避免大地图上全图生成与全图遍历；
--   · 受光格从黑幕精确镂空（圆形光斑只露出真正受光的格子，未受光格 / 天空 / 人物都在黑幕下），受光方块由 Render 逐格着色提亮；
--   · 主世界岩层范围内叠一层矿洞加深黑幕（Rock.DepthClass 分深度档），与基础黑幕叠加后达到该深度档的目标透明度；
--   · 黑幕控件必须排在当前在屏方块之后，方块新建（Render.created 变化）或几何变化时整批重建；透明度仅变化时只刷颜色，稳态零调用。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local RK = MCFBlocks.Rock
local NM = {}
MCFBlocks.NightMask = NM
NM.PREFIX = "mcfb_night_"
NM.HARD_MAX_RECTS = 256
NM.HARD_MAX_TILE_CELLS = 256
NM.MAX_LIGHTS = 8
NM.LEGACY_ACTOR_PREFIX = "mcf_night_actor_"
NM.LEGACY_ACTOR_MAX = 64
NM.LEGACY_MASK_MAX = 256
NM.GEN_WRAP = 9000        -- 控件名代次号回绕周期（回绕后同名残影可能还在，建之前先查一遍）
NM.MAX_CAVE_CLASSES = 13  -- 矿洞深度档上限（天光延伸格数 + 深处一档）
NM.legacyCleaned = false
NM.pool = {}
NM.retired = {}
NM.spare = {}             -- 隐藏备用控件池（同一代次内几何变化时挪位置复用，避免整批删建）
NM.nameSeq = 0            -- 本代次内控件名序号（新建控件时递增）
NM.genVerified = false    -- 本代次首块是否已核实建成
NM.tileCache = nil        -- 瓦片分类缓存（{ key = 输入版本键, tiles = { "tx:ty" -> 缓存项 } }）
NM.gen = 0                -- 当前控件名代次号
NM.genTotal = 0           -- 累计重建次数
NM.genReused = false      -- 代次号是否已经回绕过
NM.lastCreated = nil
NM.lastRectSig = nil
NM.activeCount = 0
NM.maskEnabled = true      -- 画质档位开关：false 时隐藏全部黑幕并跳过后续绘制
NM.retryFrames = 15 -- 创建黑幕失败后重新补齐的显示帧间隔
NM.lastAlpha = nil
NM.geo = nil              -- 上次算出的黑幕几何（视野 / 光照 / 岩层都没变就直接复用）
NM.state = {
    alpha = 0,
    layerZ = -215,
    tileCells = 64,
    maxRects = 192,
    sprite = "MCF_GRID_TEX",
    tint = nil,               -- 黑幕颜色（nil = 纯黑）
    skyTop = nil,             -- 血月红色夜空占视野顶部的比例（nil = 不露出天空）
    lights = {},
    blockLight = nil,
    cave = nil,
}
-- 方块光源配置与全图光照图（col * rows + row 索引，值 0..MaxLevel，亮度 0-255）
local BL = {
    enabled = false,
    maxLevel = 255,
    falloff = 50,
    maxSources = 512,
    sources = {},
    transparent = {},
    dynamic = {},
    key = "",
    map = {},
    holeRects = {},
    cols = 0,
    rows = 0,
    rev = nil,
    builtKey = nil,
    nameRef = nil,
    hiddenRev = nil,
    version = 0,
}
NM.BlockLight = BL
-- 绑定稀疏光照模块（模块加载顺序：lightgrid.lua 在 nightmask.lua 之前）
if type(MCFBlocks.LightGrid) == "table" and type(MCFBlocks.LightGrid.Attach) == "function" then
    MCFBlocks.LightGrid.Attach(BL)
end
-- 前向声明：ApplyTints 在 HideAll 里也会调用；CellAlpha / CleanupRetired 定义在文件后段
local ApplyTints = nil
local CellAlpha = nil
local CleanupRetired
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local MASK_CACHE = {} -- 黑幕颜色对象缓存（按 tint + 透明度字节复用，刷色不再逐个新建）
-- 生成黑幕颜色：默认纯黑，血月阶段按 NM.state.tint 生成暗红遮罩
local function MaskColour(alphaByte)
    local a = math.floor(Clamp(alphaByte, 0, 255) + 0.5)
    local tint = NM.state.tint -- 当前黑幕色调（nil = 纯黑）
    local r, g, b = 0, 0, 0 -- 颜色分量
    if type(tint) == "table" then
        r = math.floor(Clamp(tonumber(tint.r) or 0, 0, 255))
        g = math.floor(Clamp(tonumber(tint.g) or 0, 0, 255))
        b = math.floor(Clamp(tonumber(tint.b) or 0, 0, 255))
    end
    local key = r .. "," .. g .. "," .. b .. "," .. a -- 缓存键
    local cached = MASK_CACHE[key]
    if cached ~= nil then return cached end
    local col = nil -- 新建的颜色对象
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, r, g, b, a)
        if ok and made ~= nil then col = made end
    end
    if col == nil then col = { r = r, g = g, b = b, a = a } end
    MASK_CACHE[key] = col
    return col
end
local function ReadRect(src)
    if type(src) ~= "table" then return nil end
    local x1 = tonumber(src.x1 or src[1])
    local y1 = tonumber(src.y1 or src[2])
    local x2 = tonumber(src.x2 or src[3])
    local y2 = tonumber(src.y2 or src[4])
    if x1 == nil or y1 == nil or x2 == nil or y2 == nil then return nil end
    if x2 < x1 then x1, x2 = x2, x1 end
    if y2 < y1 then y1, y2 = y2, y1 end
    if x2 - x1 < 0.5 or y2 - y1 < 0.5 then return nil end
    return { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
end
-- 两组矩形数值是否完全一致（内容没变就让调用方保留旧表，按表引用判断"没变"）
local function SameRects(a, b)
    if #a ~= #b then return false end
    local i
    for i = 1, #b do
        local p, q = a[i], b[i]
        if p == nil or p.x1 ~= q.x1 or p.y1 ~= q.y1 or p.x2 ~= q.x2 or p.y2 ~= q.y2 then return false end
    end
    return true
end
-- 作废与格子矩形相交的分类瓦片缓存项（缓存结构 = { T, tiles }）
local function InvalidateTileCellRange(col1, row1, col2, row2)
    local cache = NM.tileCache
    if cache == nil or cache.tiles == nil then return end
    local T = tonumber(cache.T) or 1
    if T < 1 then T = 1 end
    local tx1, tx2 = math.floor(col1 / T), math.floor(col2 / T)
    local ty1, ty2 = math.floor(row1 / T), math.floor(row2 / T)
    local ty
    for ty = ty1, ty2 do
        local tx
        for tx = tx1, tx2 do
            if cache.tiles[tx .. ":" .. ty] ~= nil then NM.geo = nil end
            cache.tiles[tx .. ":" .. ty] = nil
        end
    end
end
-- 跨脚本传递的平面配置按内容比较，只有实际改变才替换光照索引。
local function StableMap(old, incoming)
    local src = type(incoming) == "table" and incoming or {} -- 本轮的光源或透光配置
    local key, value -- 配置键与标量值
    for key, value in pairs(src) do if old[key] ~= value then return src end end
    for key in pairs(old) do if src[key] == nil then return src end end
    return old
end
-- 主脚本推送状态：alpha=0 表示白天 / 加载 / 关闭黑夜，不绘制
function NM.SetState(st)
    local S = NM.state
    local okState = (type(st) == "table" and st.ok == true)
    local alpha = 0
    if okState then
        alpha = math.floor(Clamp(tonumber(st.alpha) or 0, 0, 255))
    end
    S.alpha = alpha
    if okState then
        S.layerZ = tonumber(st.layerZ) or -215
        local tc = math.floor(tonumber(st.tileCells) or 64)
        S.tileCells = Clamp(tc, 1, NM.HARD_MAX_TILE_CELLS)
        local mr = math.floor(tonumber(st.maxRects) or 192)
        S.maxRects = Clamp(mr, 1, NM.HARD_MAX_RECTS)
        if type(st.sprite) == "string" and st.sprite ~= "" then
            S.sprite = st.sprite
        end
        -- 黑幕色调：主脚本只在血月阶段下发；默认 0,0,0 时不染色（纯黑）
        local tint = nil -- 新色调
        if type(st.tint) == "table" then
            local tr = math.floor(Clamp(tonumber(st.tint.r or st.tint[1]) or 0, 0, 255))
            local tg = math.floor(Clamp(tonumber(st.tint.g or st.tint[2]) or 0, 0, 255))
            local tb = math.floor(Clamp(tonumber(st.tint.b or st.tint[3]) or 0, 0, 255))
            if tr > 0 or tg > 0 or tb > 0 then tint = { r = tr, g = tg, b = tb } end
        end
        local oldTint = S.tint -- 上一帧色调
        if tint == nil then
            S.tint = nil
        elseif oldTint == nil or oldTint.r ~= tint.r or oldTint.g ~= tint.g or oldTint.b ~= tint.b then
            S.tint = tint
        end
        local lights = {}
        if type(st.lights) == "table" then
            local i
            for i = 1, #st.lights do
                local lt = ReadRect(st.lights[i])
                if lt ~= nil then
                    lights[#lights + 1] = lt
                    if #lights >= NM.MAX_LIGHTS then break end
                end
            end
        end
        S.lights = SameRects(S.lights, lights) and S.lights or lights
-- 血月红色夜空：视野顶部这条比例带不盖黑幕，让红色夜空透出来
        local skyTop = nil
        if st.skyTop ~= nil then
            local sv = tonumber(st.skyTop) or 0
            if sv > 0 then skyTop = Clamp(sv, 0, 1) end
        end
        S.skyTop = skyTop
-- 矿洞加深层参数：alpha = 岩层深处目标透明度，step = 每档递增量，cells = 天光延伸格数，
-- ref = 递增比例的基准透明度
        local cv = st.cave
        if type(cv) == "table" and cv.enabled ~= false and tonumber(cv.alpha) ~= nil then
            S.cave = {
                alpha = math.floor(Clamp(tonumber(cv.alpha), 0, 255)),
                step = Clamp(tonumber(cv.step) or 30, 0, 255),
                cells = math.floor(Clamp(tonumber(cv.cells) or 5, 0, NM.MAX_CAVE_CLASSES - 1)),
                ref = math.max(1, tonumber(cv.ref) or 200),
            }
        else
            S.cave = nil
        end
        if RK ~= nil and type(RK.SetCells) == "function" then
            RK.SetCells((S.cave ~= nil) and S.cave.cells or 5)
        end
-- 方块光源配置：由 _MCF 的 config/night.lua 经 MaskState 下发
        local srcBL = st.blockLight
        S.blockLight = srcBL
        if type(srcBL) == "table" then
            BL.enabled = (srcBL.enabled ~= false)
            local ml = math.floor(tonumber(srcBL.maxLevel) or 255)
            if ml < 1 then ml = 1 elseif ml > 255 then ml = 255 end
            BL.maxLevel = ml
            local fo = tonumber(srcBL.falloff) or 50
            if fo < 1 then fo = 1 elseif fo > 255 then fo = 255 end
            BL.falloff = fo
            local ms = math.floor(tonumber(srcBL.maxSources) or 512)
            if ms < 1 then ms = 1 end
            BL.maxSources = ms
            BL.sources = StableMap(BL.sources, srcBL.sources)
            BL.transparent = StableMap(BL.transparent, srcBL.transparent)
            BL.names = (type(R) == "table" and type(R.name) == "table") and R.name or {}
            local dyn = {} -- 动态光源列表
            if type(srcBL.dynamic) == "table" then
                local di -- 动态光源索引
                for di = 1, #srcBL.dynamic do
                    local e = srcBL.dynamic[di] -- 当前动态光源项
                    if type(e) == "table" then
                        local dc, dr, dl = tonumber(e.col), tonumber(e.row), tonumber(e.level)
                        if dc ~= nil and dr ~= nil and dl ~= nil and dl > 0 then
                            dyn[#dyn + 1] = { col = math.floor(dc), row = math.floor(dr), level = math.floor(dl) }
                        end
                    end
                end
            end
            BL.dynamic = dyn
            BL.key = tostring(srcBL.key or "")
        else
            BL.enabled = false
            BL.dynamic = {}
            BL.key = ""
            BL.builtKey = nil
        end
    else
        S.lights = {}
        S.skyTop = nil
        S.tint = nil
        S.blockLight = nil
        S.cave = nil
        BL.enabled = false
        BL.dynamic = {}
        BL.key = ""
        BL.builtKey = nil
    end
    return alpha
end
local function WithFrame(fn)
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(R.controlFrame or 1, fn)
    else
        fn()
    end
end
-- 首帧清理旧版人物矩形暗影控件残留（只做一次）
function NM.CleanupLegacy()
    if NM.legacyCleaned then return end
    NM.legacyCleaned = true
    if type(DeleteControl) ~= "function" then return end
    WithFrame(function()
        local i
        for i = 1, NM.LEGACY_ACTOR_MAX do
            MCF_Invoke(DeleteControl, "", NM.LEGACY_ACTOR_PREFIX .. tostring(i))
        end
-- 旧版固定名黑幕控件（mcfb_night_1..256）与新版带代次名互不冲突，首帧清一次
        for i = 1, NM.LEGACY_MASK_MAX do
            MCF_Invoke(DeleteControl, "", NM.PREFIX .. tostring(i))
        end
    end)
end
-- 控件是否仍存在：没有 ControlExists 时按删除指令成功视为已删
local function ControlStillExists(name)
    if type(ControlExists) ~= "function" then return false end
    local ok, ex = MCF_Invoke(ControlExists, "", name)
    return ok and ex == true
end
-- 隐藏并置零透明度：即使引擎删除延迟/失败，旧代次黑幕也不会叠在新黑幕上
local function HideRect(r)
    if r == nil or r.exists ~= true then return end
    if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", r.name, false) end
    if type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, "", r.name, MaskColour(0))
    end
    r.shown = false
    r.alpha = 0
    r.colKey = nil
end
-- 删除一个池项；引擎没删掉就隐藏后放进 retired 逐帧重试（隐藏与删除在同一帧内完成，不会出现双倍黑幕）
local function RemoveOrRetire(r)
    if not r or r.exists ~= true then return false end
    r.shown = false
    r.alpha = 0
    if type(DeleteControl) == "function" then
        local ok = MCF_Invoke(DeleteControl, "", r.name)
        if ok and not ControlStillExists(r.name) then
            r.exists = false
            r.x, r.y, r.w, r.h, r.z = nil, nil, nil, nil, nil
            return true
        end
    end
    HideRect(r)
    NM.retired[#NM.retired + 1] = r
    return false
end
-- 重试删除 retired 里的旧控件；必须在 WithFrame 内或 outsideFrame=false 时自动开帧
CleanupRetired = function(insideFrame)
    if #NM.retired <= 0 then return end
    local function run()
        local left = {}
        local i
        for i = 1, #NM.retired do
            local r = NM.retired[i]
            if r ~= nil and r.exists == true then
                local gone = false
                if type(DeleteControl) == "function" then
                    local ok = MCF_Invoke(DeleteControl, "", r.name)
                    gone = ok and not ControlStillExists(r.name)
                end
                if gone then
                    r.exists = false
                    r.shown = false
                    r.x, r.y, r.w, r.h, r.z = nil, nil, nil, nil, nil
                else
                    HideRect(r)
                    left[#left + 1] = r
                end
            end
        end
        NM.retired = left
    end
    if insideFrame == true then run() else WithFrame(run) end
end
NM.CleanupRetired = CleanupRetired
-- 删除全部池内黑幕控件；换图 / 换维度 / 离开战局时调用
function NM.Clear()
    local touched = 0
    WithFrame(function()
        local i
        for i = 1, #NM.pool do
            local r = NM.pool[i]
            if r and r.exists == true then touched = touched + 1 end
            RemoveOrRetire(r)
        end
        local spare = NM.spare -- 隐藏备用控件一并删掉
        NM.spare = {}
        for i = 1, #spare do
            local r = spare[i]
            if r ~= nil and r.exists == true then touched = touched + 1 end
            RemoveOrRetire(r)
        end
        CleanupRetired(true)
    end)
    NM.pool = {}
    NM.nameSeq = 0
    NM.tileCache = nil -- 换图 / 换维度：瓦片分类缓存一并作废
    NM.activeCount = 0
    NM.lastAlpha = nil
    NM.lastCreated = nil
    NM.lastRectSig = nil
    NM.geo = nil
    NM.retryIn, NM.colourState = nil, nil
    NM.lastSprite, NM.lastLayer = nil, nil
    if touched > 0 and type(Util) == "table" and type(Util.Log) == "function" then
        Util.Log("night mask cleared controls=" .. tostring(touched))
    end
end
-- 隐藏当前池内所有黑幕（alpha=0 时只上一遍 0 透明度，不删控件）
function NM.HideAll(skipTint)
    if NM.lastAlpha ~= 0 or NM.activeCount > 0 then
        if #NM.pool > 0 and type(SetControlColour) == "function" then
            local colour = MaskColour(0)
            WithFrame(function()
                local i
                for i = 1, #NM.pool do
                    local r = NM.pool[i]
                    if r and r.exists == true and r.shown == true and r.alpha ~= 0 then
                        MCF_Invoke(SetControlColour, "", r.name, colour)
                        r.alpha = 0
                        r.colKey = nil
                    end
                end
            end)
        end
        NM.activeCount = 0
        NM.lastAlpha = 0
        NM.lastRectSig = nil
        NM.geo = nil
        NM.lastCreated = nil
        NM.colourState = nil
    end
    if ApplyTints ~= nil and skipTint ~= true then ApplyTints(0, BL.holeRects) end
end
-- 下一代控件名：代次号 + 本代内递增序号（池里挪动 / 追加新建也保证名字唯一）；必须在 WithFrame 内调用
local function NextName()
    NM.nameSeq = NM.nameSeq + 1
    return NM.PREFIX .. tostring(NM.gen) .. "_" .. tostring(NM.nameSeq)
end
-- 建一个黑幕控件（带最终位置 / 尺寸，建成即可见）；必须在 WithFrame 内调用。
-- 只核实本代第一块是否真的建成：贴图名 / 引擎接口有问题时第一块就会失败，不必每块都查一遍
local function EnsureRect(name, x, y, w, h)
    local S = NM.state
    if NM.genReused and ControlStillExists(name) then
        MCF_Invoke(DeleteControl, "", name)
    end
    if type(AddSpriteControl) ~= "function" then return nil end
    local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
    local ok, made = MCF_Invoke(AddSpriteControl, "", name, S.sprite, anchor,
        { x = w, y = h, z = 0 }, { x = x, y = y, z = S.layerZ }, true)
    local created = ok and made ~= false
    if created and not NM.genVerified and type(ControlExists) == "function" then
        created = ControlStillExists(name)
        if created then NM.genVerified = true end
    end
    if not created then
        NM.retryIn = NM.retryFrames
        if not NM.warnedCreate then
            NM.warnedCreate = true
            if type(Util) == "table" and type(Util.Log) == "function" then
                Util.Log("night mask create failed name=" .. tostring(name) .. " sprite=" .. tostring(S.sprite))
            end
        end
        return nil
    end
    return { name = name, exists = true, shown = true, alpha = nil, x = x, y = y, w = w, h = h, z = S.layerZ }
end
-- 把一个已有黑幕控件挪到新几何（只发确实变了的属性；隐藏的顺手显示回来）；必须在 WithFrame 内调用
local function MoveRect(r, q)
    local S = NM.state
    if r.x ~= q.x or r.y ~= q.y or r.z ~= S.layerZ then
        if MCF_Invoke(SetControlAbsolutePos, "", r.name, { x = q.x, y = q.y, z = S.layerZ }) ~= false then
            r.x, r.y, r.z = q.x, q.y, S.layerZ
        end
    end
    if r.w ~= q.w or r.h ~= q.h then
        if MCF_Invoke(SetControlSize, "", r.name, { x = q.w, y = q.h }) ~= false then
            r.w, r.h = q.w, q.h
        end
    end
    if r.shown ~= true then
        if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", r.name, true) end
        r.shown = true
    end
end
-- 某一深度档的目标透明度：第 k 档 = 深处值 × min(1, step × k / ref)；超过天光延伸格数的档位直接取深处值
local function CaveTarget(cls, cave)
    local deep = cave.alpha
    if cls > cave.cells then return deep end
    local ratio = cave.step * cls / cave.ref
    if ratio > 1 then ratio = 1 end
    return math.floor(deep * ratio + 0.5)
end
-- 某个黑幕矩形当前应有的透明度：地表档 = 全屏透明度；
-- 矿洞深度档（cls）= 该档的目标透明度（不低于全屏透明度；划分互不重叠，矩形下面没有别的黑幕）
local function ItemAlpha(item, baseAlpha, cave)
    if item.cls == nil or cave == nil then return baseAlpha end
    local target = CaveTarget(item.cls, cave)
    if target <= baseAlpha then return baseAlpha end
    return target
end
-- 把池内每个控件的透明度刷到当前应有值：只有真的变了的才进控制帧调 SetControlColour。返回刷新的控件数
local function ApplyAlphas(items)
    if type(SetControlColour) ~= "function" then return 0 end
    local S = NM.state
    local pool = NM.pool
    local cave = S.cave -- 矿洞透明度的全部数值输入
    local state = NM.colourState -- 上轮成功写入的参数
    local tint = S.tint -- 当前黑幕色调
    local tintKey = "0,0,0" -- 色调签名
    if type(tint) == "table" then
        tintKey = tostring(tint.r) .. "," .. tostring(tint.g) .. "," .. tostring(tint.b)
    end
    if state and state.items == items and state.alpha == S.alpha and state.tint == tintKey and state.deep == (cave and cave.alpha)
        and state.step == (cave and cave.step) and state.cells == (cave and cave.cells)
        and state.ref == (cave and cave.ref) then return 0 end
    local complete = true -- 引擎拒绝写色则保留重试机会
    local i -- 池项索引
    local changed = 0
    WithFrame(function()
        for i = 1, #pool do
            local r = pool[i]
            local item = items[i]
            if r ~= nil and r ~= false and r.exists == true and r.shown == true and item ~= nil then
                local want = ItemAlpha(item, S.alpha, S.cave)
                local wantKey = tintKey .. ":" .. tostring(want) -- 颜色与透明度的完整签名
                if r.alpha ~= want or r.colKey ~= wantKey then
                    local colour = MaskColour(want)
                    if MCF_Invoke(SetControlColour, "", r.name, colour) then
                        r.alpha = want
                        r.colKey = wantKey
                        changed = changed + 1
                    else
                        complete = false
                    end
                end
            end
        end
    end)
    NM.colourState = complete and { items = items, alpha = S.alpha, tint = tintKey, deep = cave and cave.alpha,
        step = cave and cave.step, cells = cave and cave.cells, ref = cave and cave.ref } or nil
    return changed
end
-- 整批重建黑幕控件：删掉旧代次 + 隐藏备用，升代次后按最终几何新建，使黑幕排在同一显示帧里最新建出的方块之上
local function RebuildPool(items)
    NM.colourState, NM.retryIn = nil, nil
    WithFrame(function()
        CleanupRetired(true)
        local old = NM.pool
        local i -- 池项索引
        for i = 1, #old do
            RemoveOrRetire(old[i])
        end
        local spare = NM.spare -- 上一代次的隐藏备用一并清掉
        NM.spare = {}
        for i = 1, #spare do
            RemoveOrRetire(spare[i])
        end
        NM.pool = {}
        NM.gen = (NM.gen % NM.GEN_WRAP) + 1
        NM.genTotal = NM.genTotal + 1
        if NM.genTotal > NM.GEN_WRAP then NM.genReused = true end
        NM.nameSeq = 0
        NM.genVerified = false
        for i = 1, #items do
            local q = items[i]
            local r = EnsureRect(NextName(), q.x, q.y, q.w, q.h)
            if r ~= nil then
                NM.pool[i] = r
            else
                NM.pool[i] = false
            end
        end
        NM.activeCount = #items
    end)
    NM.lastAlpha = nil
end
-- 几何变化（镜头平移 / 缩放 / 光照洞变化）但方块没新建时复用控件池：几何完全相同的原地保留（零引擎调用），
-- 其余按「未保留的旧控件 → 隐藏备用 → 新建」的顺序挪到新矩形，多出来的藏进备用池（上限 = maxRects），不再整批删建
local function ApplyGeometry(items)
    NM.colourState, NM.retryIn = nil, nil
    local S = NM.state
    local maxSpare = Clamp(math.floor(tonumber(S.maxRects) or 192), 1, NM.HARD_MAX_RECTS) -- 备用控件上限
    WithFrame(function()
        CleanupRetired(true)
        local old = NM.pool
        local oldN = #old
        local byKey = {} -- 几何签名 -> 旧控件下标列表
        local i, j, k -- 旧控件 / 新矩形 / 备用候选索引
        for i = 1, oldN do
            local r = old[i]
            if r ~= nil and r ~= false and r.exists == true and r.shown == true then
                local key = string.format("%.0f,%.0f,%.0f,%.0f", r.x, r.y, r.w, r.h)
                local lst = byKey[key]
                if lst == nil then
                    lst = {}
                    byKey[key] = lst
                end
                lst[#lst + 1] = i
            end
        end
        local keep = {} -- 新池（与 items 下标对齐）
        local taken = {} -- 旧池下标是否已分配
        for j = 1, #items do
            local q = items[j]
            local lst = byKey[string.format("%.0f,%.0f,%.0f,%.0f", q.x, q.y, q.w, q.h)]
            if lst ~= nil and #lst > 0 then
                local idx = lst[#lst]
                lst[#lst] = nil
                taken[idx] = true
                keep[j] = old[idx]
            end
        end
        local free = {} -- 可挪动的候选控件（未保留的旧控件在前，隐藏备用在后）
        for i = 1, oldN do
            if not taken[i] and old[i] ~= nil and old[i] ~= false and old[i].exists == true then
                free[#free + 1] = old[i]
            end
        end
        local spare = NM.spare
        NM.spare = {}
        for i = 1, #spare do
            if spare[i] ~= nil and spare[i].exists == true then free[#free + 1] = spare[i] end
        end
        local fp = 1 -- 下一个可用候选下标
        for j = 1, #items do
            if keep[j] == nil then
                local q = items[j]
                local r = free[fp]
                if r ~= nil then
                    fp = fp + 1
                    MoveRect(r, q)
                    keep[j] = r
                else
                    local made = EnsureRect(NextName(), q.x, q.y, q.w, q.h)
                    keep[j] = made or false
                end
            end
        end
        for k = fp, #free do
            local r = free[k]
            if r ~= nil and r.exists == true then
                if #NM.spare < maxSpare then
                    HideRect(r)
                    NM.spare[#NM.spare + 1] = r
                else
                    RemoveOrRetire(r)
                end
            end
        end
        NM.pool = keep
        NM.activeCount = #items
    end)
    NM.lastAlpha = nil
end
-- 相机可见矩形（不裁剪到网格：地图外也要铺黑，避免屏幕边缘露白）
local function CameraRect()
    local minX, maxX, minY, maxY
    if type(GetCamera) == "function" then
        local ok, cam = MCF_Invoke(GetCamera)
        if ok and type(cam) == "table"
            and Util.IsFinite(cam.MinX) and Util.IsFinite(cam.MaxX)
            and Util.IsFinite(cam.MinY) and Util.IsFinite(cam.MaxY) then
            minX, maxX = cam.MinX, cam.MaxX
            minY, maxY = cam.MinY, cam.MaxY
            if maxX < minX then minX, maxX = maxX, minX end
            if maxY < minY then minY, maxY = maxY, minY end
        end
    end
    if minX == nil then
        local size = Grid.cellSize
        minX = Grid.originX
        minY = Grid.originY
        maxX = Grid.originX + Grid.columns * size
        maxY = Grid.originY + Grid.rows * size
    end
    return minX, maxX, minY, maxY
end
-- 视野框：相机矩形吸附到格边界并向四周扩 2 格（Prepare 的可见镂空与 Frame 的几何共用）
local function ViewBounds(minX, maxX, minY, maxY)
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    if cell <= 0 then return 0, 0, 0, 0 end
    local pad = cell * 2 -- 视野外扩距离
    local ox, oy = Grid.originX, Grid.originY -- 网格原点
    local vx1 = ox + math.floor((minX - pad - ox) / cell) * cell -- 视野左边界
    local vx2 = ox + math.ceil((maxX + pad - ox) / cell) * cell -- 视野右边界
    local vy1 = oy + math.floor((minY - pad - oy) / cell) * cell -- 视野上边界（minY 较小一侧）
    local vy2 = oy + math.ceil((maxY + pad - oy) / cell) * cell -- 视野下边界（maxY 较大一侧）
    return vx1, vy1, vx2, vy2
end
-- 按当前相机跨度选有效瓦片边长（2 的幂，受配置 TileCells 上限约束）：小视野用小块少画屏外区域，大视野用大块少控件
local function EffectiveTileCells(cell, span)
    local S = NM.state
    local maxAllowed = Clamp(math.floor(tonumber(S.tileCells) or 64), 1, NM.HARD_MAX_TILE_CELLS)
    if cell <= 0 then return maxAllowed end
    if span <= 0 then return maxAllowed end
    local spanCells = math.ceil(span / cell / 16) * 16 -- 16 格量化，小幅平移不改瓦片尺寸
    local want = math.max(8, math.ceil(spanCells / 2)) -- 期望边长约为视野跨度一半
    local p = 8 -- 选不小于 want 的最小 2 的幂
    while p < want and p < maxAllowed do p = p * 2 end
    if p > maxAllowed then p = maxAllowed end
    if p > NM.HARD_MAX_TILE_CELLS then p = NM.HARD_MAX_TILE_CELLS end
    if p < 1 then p = 1 end
    return p
end
-- 当前视野内的镂空矩形（表引用保持稳定，避免几何每帧误判变化）
local holeTable = {} -- 当前视野内的受光镂空矩形
local holeView = {} -- 可见光洞最近一次使用的版本和边界
-- 两组受光格矩形内容是否一致
local function SameHoleRects(a, b)
    if #a ~= #b then return false end
    local i
    for i = 1, #b do
        local p, q = a[i], b[i]
        if p.x1 ~= q.x1 or p.y1 ~= q.y1 or p.x2 ~= q.x2 or p.y2 ~= q.y2 then return false end
    end
    return true
end
-- 由稀疏光照表刷新当前视野的受光格矩形
local function UpdateVisibleHoles(vx1, vy1, vx2, vy2)
    local LG = MCFBlocks.LightGrid
    if type(LG) ~= "table" or type(LG.HoleRects) ~= "function" or BL.enabled ~= true then
        if #holeTable > 0 then
            holeTable = {}
            BL.holeRects = holeTable
        end
        holeView.rev = nil
        return
    end
    if holeView.rev == BL.version and holeView[1] == vx1 and holeView[2] == vy1
        and holeView[3] == vx2 and holeView[4] == vy2 then return end
    holeView.rev = BL.version
    holeView[1], holeView[2], holeView[3], holeView[4] = vx1, vy1, vx2, vy2
    local fresh = LG.HoleRects(vx1, vy1, vx2, vy2)
    if not SameHoleRects(holeTable, fresh) then
        holeTable = fresh
        BL.holeRects = holeTable
    end
end
-- 刷新稀疏光照图，并按变化区域作废分类瓦片缓存
local function RefreshLightMap()
    local LG = MCFBlocks.LightGrid
    if type(LG) ~= "table" or type(LG.Refresh) ~= "function" then return end
    local changed = LG.Refresh()
    if type(R) == "table" then R.lightRefreshDirty = changed end
    BL.map = LG.map
    if LG.resetCount ~= NM.lightResetSeen then
        NM.lightResetSeen = LG.resetCount
        NM.tileCache = nil
        NM.geo = nil
    end
    local cache = NM.tileCache -- 当前分类瓦片缓存
    if cache ~= nil and type(LG.changedTiles) == "table" then
        local LT = tonumber(LG.T) or 16 -- 光照瓦片边长
        local i
        for i = 1, #LG.changedTiles do
            local ct = LG.changedTiles[i]
            InvalidateTileCellRange(ct.tx * LT, ct.ty * LT, ct.tx * LT + LT - 1, ct.ty * LT + LT - 1)
        end
    end
    if NM.storeWatch == nil and type(Store) == "table" and type(Store.Watch) == "function" then
        if MCFBlocks.nightStoreWatch == nil then MCFBlocks.nightStoreWatch = Store.Watch() end
        NM.storeWatch = MCFBlocks.nightStoreWatch
    end
    if NM.storeWatch ~= nil and type(Store) == "table" and type(Store.Drain) == "function" then
        local evs = Store.Drain(NM.storeWatch)
        if evs == nil then
            NM.tileCache = nil
            NM.geo = nil
        else
            local i
            for i = 1, #evs do
                local ev = evs[i]
                local col, row = tonumber(ev.col), tonumber(ev.row)
                if col ~= nil and row ~= nil then
                    local count = tonumber(ev.count) or 1
                    InvalidateTileCellRange(col, row, col, row + count - 1)
                end
            end
        end
    end
-- 影响格子分类的配置变化：整体作废分类瓦片缓存
    local S = NM.state
    local caveCells = (S.cave ~= nil) and S.cave.cells or -1 -- 当前天光延伸格数
    local rkReady = (RK ~= nil and RK.ready == true) -- 岩层数据是否就绪
    local rkVer = (RK ~= nil and RK.version) or 0 -- 岩层版本
    local rkSign = (RK ~= nil and RK.sign) or 1 -- 行号方向
    local rkCells = (RK ~= nil and RK.cells) or 0 -- 岩层深度档上限
    local opaqueRef = (type(R) == "table") and R.opaque or nil -- 方块不透明表
    local nameRef = (type(R) == "table") and R.name or nil -- 方块名表
    local hiddenRev = (type(R) == "table") and R.hiddenRev or nil -- 隐藏空气版本
    if NM.tileRKVer ~= rkVer or NM.tileRkReady ~= rkReady or NM.tileRkSign ~= rkSign or NM.tileRkCells ~= rkCells
        or NM.tileCaveCells ~= caveCells or NM.tileLights ~= S.lights or NM.tileOpaque ~= opaqueRef
        or NM.tileHiddenRev ~= hiddenRev or NM.tileBlEnabled ~= BL.enabled or NM.tileName ~= nameRef then
        NM.tileRKVer = rkVer
        NM.tileRkReady = rkReady
        NM.tileRkSign = rkSign
        NM.tileRkCells = rkCells
        NM.tileCaveCells = caveCells
        NM.tileLights = S.lights
        NM.tileOpaque = opaqueRef
        NM.tileHiddenRev = hiddenRev
        NM.tileBlEnabled = BL.enabled
        NM.tileName = nameRef
        NM.tileCache = nil
        NM.geo = nil
    end
end
-- 取某格方块光照等级（0 = 无光）
local function LevelAt(col, row)
    local LG = MCFBlocks.LightGrid
    if type(LG) == "table" and type(LG.LevelAt) == "function" then return LG.LevelAt(col, row) end
    return 0
end
NM.LevelAt = LevelAt
-- 光照状态键：光照图重算 / 配置变化时让 Render 刷新方块着色
local function NightLightKey()
    local cave = NM.state.cave -- 洞穴深度的换算参数
    local stamp = NM.lightStamp -- 最近一次方块着色所用的光照输入
    if not stamp or stamp.rev ~= BL.version or stamp.enabled ~= BL.enabled or stamp.max ~= BL.maxLevel
        or stamp.step ~= (cave and cave.step) or stamp.ref ~= (cave and cave.ref)
        or stamp.cells ~= (cave and cave.cells) or stamp.rock ~= RK.version
        or stamp.opaque ~= R.opaque or stamp.hidden ~= R.hiddenRev then
        NM.lightEpoch = (NM.lightEpoch or 0) + 1
        stamp = { rev = BL.version, enabled = BL.enabled, max = BL.maxLevel, step = cave and cave.step,
            ref = cave and cave.ref, cells = cave and cave.cells, rock = RK.version,
            opaque = R.opaque, hidden = R.hiddenRev, key = tostring(NM.lightEpoch) }
        NM.lightStamp = stamp
    end
    return stamp.key
end
-- 空镂空 / 空光源表：LOD 简化与关闭黑幕时复用同一张表，避免每帧误判为变化
local EMPTY_RECTS = {}
-- 当前黑幕 LOD 模式：full / coarse / off（模块缺失时按 full）
local function MaskModeNow()
    local ZL = MCFBlocks.ZoomLod
    if type(ZL) == "table" and type(ZL.GetMaskMode) == "function" then
        return ZL.GetMaskMode()
    end
    return "full"
end
-- plain = true：忽略镂空与逐格矿洞透明度，并把方块夜色着色复位为原色
-- flat = true：粗黑幕模式用——保留光镂空与方块提亮，但不叠矿洞逐格深度透明度
ApplyTints = function(alphaByte, holes, plain, flat)
    NM.cellAlphaFlat = (flat == true)
    if type(R) == "table" and type(R.UpdateNightTint) == "function" then
        local alphaFn = CellAlpha
        local lightList = NM.state.lights
        local baseHoles = holes or BL.holeRects
        local holeList = baseHoles
        local caveAlpha = (NM.state.cave ~= nil) and NM.state.cave.alpha or 0
        local key = plain and "off" or NightLightKey() -- 着色依赖版本
        if plain == true then
            alphaFn = nil
            lightList = EMPTY_RECTS
            holeList = EMPTY_RECTS
            caveAlpha = 0
        elseif flat == true then
            caveAlpha = 0
            key = key .. "|lodflat"
        end
        if not plain and NM.skyHoleY1 ~= nil and type(baseHoles) == "table" then
            local skyBox = { x1 = NM.skyHoleX1, y1 = NM.skyHoleY1, x2 = NM.skyHoleX2, y2 = NM.skyHoleY2 }
            local hk = string.format("%.0f:%.0f:%.0f:%.0f", skyBox.x1, skyBox.y1, skyBox.x2, skyBox.y2)
            if NM.tintHolesSrc ~= baseHoles or NM.tintHolesKey ~= hk then
                local merged = {}
                for i = 1, #baseHoles do merged[#merged + 1] = baseHoles[i] end
                merged[#merged + 1] = skyBox
                NM.tintHolesCache, NM.tintHolesSrc, NM.tintHolesKey = merged, baseHoles, hk
            end
            holeList = NM.tintHolesCache
            key = key .. "|sky" .. hk
        end
        R.UpdateNightTint(alphaByte, lightList, holeList, LevelAt, BL.maxLevel, key, alphaFn, caveAlpha)
    end
end
-- 显示帧预处理：Render.Frame 新建方块前先更新光照图与方块着色状态
function NM.Prepare()
    local S = NM.state
    local mode = MaskModeNow()
    if RK ~= nil then RK.Sync() end
    if NM.maskEnabled ~= true or mode == "off" then
        if BL.watcher then Store.Drain(BL.watcher) end
        if NM.storeWatch then Store.Drain(NM.storeWatch) end
        BL.forceReset = true
        NM.tileCache, NM.geo = nil, nil
        NM.skyRect, NM.skyHoleY1, NM.skyHoleY2, NM.skyHoleX1, NM.skyHoleX2 = nil, nil, nil, nil, nil
        ApplyTints(0, nil, true)
        return "off"
    end
    RefreshLightMap()
    local x1, x2, y1, y2 = CameraRect() -- 同一显示帧的相机范围
    local vx1, vy1, vx2, vy2 = ViewBounds(x1, x2, y1, y2) -- 扩边后的格对齐范围
    NM.skyRect = nil
    NM.skyHoleY1, NM.skyHoleY2, NM.skyHoleX1, NM.skyHoleX2 = nil, nil, nil, nil
    local skyRatio = S.skyTop
    if type(skyRatio) == "number" and skyRatio > 0 and (tonumber(S.alpha) or 0) > 0 then
        local h = (vy2 - vy1) * skyRatio
        if h > 0.5 then
            NM.skyHoleY1, NM.skyHoleY2, NM.skyHoleX1, NM.skyHoleX2 = vy1, vy1 + h, vx1, vx2
            NM.skyRect = { x1 = vx1, y1 = vy1, x2 = vx2, y2 = vy1 + h }
        end
    end
    UpdateVisibleHoles(vx1, vy1, vx2, vy2)
    ApplyTints(S.alpha, BL.holeRects, nil, mode == "coarse")
    return mode, vx1, vy1, vx2, vy2, math.max(x2 - x1, y2 - y1)
end
-- 收集裁剪到视野框内的光照矩形（调试光 + 方块光照区域）
local function CollectHoles(vx1, vy1, vx2, vy2)
    local out = {} -- 裁剪后的光照矩形
    local function add(lt)
        local x1 = math.max(lt.x1, vx1)
        local y1 = math.max(lt.y1, vy1)
        local x2 = math.min(lt.x2, vx2)
        local y2 = math.min(lt.y2, vy2)
        if x2 - x1 > 0.5 and y2 - y1 > 0.5 then
            out[#out + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
        end
    end
    local i -- 矩形索引
    local lights = NM.state.lights
    for i = 1, #lights do add(lights[i]) end
-- 血月红天开洞：按相机视野顶部比例挖黑幕，洞带内方块由 CellAlpha 补差
    local top = NM.state.skyTop
    if type(top) == "number" and top > 0 and (tonumber(NM.state.alpha) or 0) > 0 then
        local h = (vy2 - vy1) * top
        if h > 0.5 then add({ x1 = vx1, y1 = vy1, x2 = vx2, y2 = vy1 + h }) end
    end
    if BL.enabled then
        local br = BL.holeRects or {}
        for i = 1, #br do add(br[i]) end
    end
    return out
end
-- 全视野框减去光照矩形后的大矩形补集：x 边界切竖带，带内合并光照 y 区间；相邻竖带空隙相同则横向合并
local function BuildComplement(vx1, vy1, vx2, vy2, holes, out)
    local n = #holes
    if n <= 0 then
        out[#out + 1] = { x = vx1, y = vy1, w = vx2 - vx1, h = vy2 - vy1 }
        return
    end
    local xs = { vx1, vx2 } -- x 切分边界
    local i -- 光照矩形索引
    for i = 1, n do
        local h = holes[i]
        xs[#xs + 1] = h.x1
        xs[#xs + 1] = h.x2
    end
    local m = 0 -- 去重后的边界数
    for i = 1, #xs do
        local v = xs[i]
        local dup = false -- 是否重复
        local j = 1
        while j <= m do
            if xs[j] == v then dup = true; break end
            j = j + 1
        end
        if not dup then m = m + 1; xs[m] = v end
    end
    for i = 2, m do
        local v = xs[i]
        local j = i - 1
        while j >= 1 and xs[j] > v do
            xs[j + 1] = xs[j]
            j = j - 1
        end
        xs[j + 1] = v
    end
    local prevGaps = nil -- 上一竖带的空隙列表
    local prevItems = nil -- 上一竖带在 out 里对应矩形索引
    local s -- 竖带索引
    for s = 1, m - 1 do
        local xa, xb = xs[s], xs[s + 1]
        local w = xb - xa
        if w > 0.01 then
            local ivs = {} -- 覆盖本竖带的光照 y 区间
            for i = 1, n do
                local h = holes[i]
                if h.x1 < xb - 0.01 and h.x2 > xa + 0.01 then
                    ivs[#ivs + 1] = { h.y1, h.y2 }
                end
            end
            for i = 2, #ivs do
                local cur = ivs[i]
                local j = i - 1
                while j >= 1 and ivs[j][1] > cur[1] do
                    ivs[j + 1] = ivs[j]
                    j = j - 1
                end
                ivs[j + 1] = cur
            end
            local gaps = {} -- 本竖带的黑幕空隙
            local ycur = vy1
            for i = 1, #ivs do
                local iv = ivs[i]
                local y1, y2 = iv[1], iv[2]
                if y1 > ycur + 0.01 then
                    gaps[#gaps + 1] = { ycur, math.min(y1, vy2) }
                end
                if y2 > ycur then ycur = y2 end
            end
            if ycur < vy2 - 0.01 then
                gaps[#gaps + 1] = { ycur, vy2 }
            end
            local same = (prevGaps ~= nil and #gaps == #prevGaps)
            if same then
                for i = 1, #gaps do
                    local a, b = gaps[i], prevGaps[i]
                    if a[1] ~= b[1] or a[2] ~= b[2] then same = false; break end
                end
            end
            if same then
                for i = 1, #gaps do
                    local q = prevItems[i]
                    q.w = xb - q.x
                end
            else
                prevItems = {}
                for i = 1, #gaps do
                    local g = gaps[i]
                    out[#out + 1] = { x = xa, y = g[1], w = w, h = g[2] - g[1] }
                    prevItems[i] = out[#out]
                end
            end
            prevGaps = gaps
        end
    end
end
-- 把大矩形按安全上限均分：每块宽高都不超过 maxEdge（cls = 矿洞深度档，基础层为 nil）；达到上限返回 true
local function SplitBlock(q, maxEdge, out, limit)
    local nx, ny = 1, 1
    if maxEdge > 0 then
        if q.w > maxEdge + 0.01 then nx = math.ceil(q.w / maxEdge) end
        if q.h > maxEdge + 0.01 then ny = math.ceil(q.h / maxEdge) end
    end
    local tw, th = q.w / nx, q.h / ny
    local iy
    for iy = 0, ny - 1 do
        local ix
        for ix = 0, nx - 1 do
            if #out >= limit then return true end
            out[#out + 1] = { x = q.x + ix * tw, y = q.y + iy * th, w = tw, h = th, cls = q.cls }
        end
    end
    return false
end
-- 矿洞加深层是否参与：主脚本下发了参数（深处透明度 > 0）、岩层数据可用、且当前镜像为主世界
local function CaveOn()
    local cave = NM.state.cave
    if cave == nil or cave.alpha <= 0 or RK == nil or RK.on ~= true then return false end
    RK.Sync()
    return RK.ready == true
end
-- 某格是否整格不透明（实心方块 / 液体）：不透明格由方块自身着色补暗，不占黑幕矩形
local function CellOpaque(col, row)
    local t = Store.At(col, row)
    if t == 0 then return false end
    local opaque = R.opaque
    if opaque == nil then return true end
    return opaque[t] ~= false
end
-- 某格的目标黑幕透明度与实际盖在它上面的黑幕透明度。
-- 岩层带内的不透明格目标更深但黑幕只盖地表档，差额由方块自身着色补（见 Render.NightCellKeep）；其余格两者相同
CellAlpha = function(col, row)
    local base = NM.state.alpha
    local target, masked = base, base
    local cave = NM.state.cave
    if not NM.cellAlphaFlat and cave ~= nil and RK ~= nil then
        local depth = RK.DepthClass(col, row)
        if depth > 0 then
            local t = CaveTarget(depth, cave)
            if t > base then
                target = t
                if depth <= cave.cells and CellOpaque(col, row) then masked = base else masked = t end
            end
        end
    end
    local holeY1 = NM.skyHoleY1
    if holeY1 ~= nil and target > 0 then
        local cell = tonumber(Grid.cellSize) or 0
        local y0 = (tonumber(Grid.originY) or 0) + row * cell
        if y0 + cell > holeY1 and y0 < (NM.skyHoleY2 or holeY1) then
            return target, 0
        end
    end
    return target, masked
end
NM.CellAlpha = CellAlpha
-- 瓦片内按分类码表合并矩形：逐行游程、上下行相同游程纵向合并（codes = 局部 T×T 分类码表）
local function TileBoxes(codes, T, c0, r0)
    local boxes = {} -- 合并后的矩形（格坐标 + 分类 cls）
    local active = {} -- 上一行仍可向下延展的游程
    local ri, c, code, key, box -- 局部行 / 局部列 / 分类 / 游程键 / 矩形
    for ri = 0, T - 1 do
        local nextActive = {} -- 本行产生的游程
        c = 0
        while c < T do
            code = codes[ri * T + c + 1]
            if code ~= 0 then
                local startC = c -- 游程起点（局部列）
                c = c + 1
                while c < T and codes[ri * T + c + 1] == code do c = c + 1 end
                key = (code * T + startC) * T + c - 1
                box = active[key]
                if box == nil then
                    box = { c1 = c0 + startC, c2 = c0 + c - 1, r1 = r0 + ri, r2 = r0 + ri, cls = code }
                    boxes[#boxes + 1] = box
                else
                    box.r2 = r0 + ri
                end
                nextActive[key] = box
            else
                c = c + 1
            end
        end
        active = nextActive
    end
    return boxes
end
-- 粗划分（矩形数超上限时的兜底，替代直接截断）：洞（0 类）只按整块外接矩形留空，其余格统一用瓦片主类，最多 4 块
-- entry = 瓦片缓存项（mode 主类 / h 洞格外接矩形）
local function CoarseBoxes(entry, T, c0, r0)
    local boxes = {} -- 粗划分矩形（格坐标 + 分类 cls）
    local cls = entry.mode -- 非洞格统一用主类
    local h = entry.h -- 洞格外接矩形（局部坐标）
    if h == nil then
        boxes[1] = { c1 = c0, c2 = c0 + T - 1, r1 = r0, r2 = r0 + T - 1, cls = cls }
        return boxes
    end
    -- 上带 / 下带（整宽）与左带 / 右带（只在洞的纵向范围内），互不重叠
    if h[3] > 0 then boxes[#boxes + 1] = { c1 = c0, c2 = c0 + T - 1, r1 = r0, r2 = r0 + h[3] - 1, cls = cls } end
    if h[4] < T - 1 then boxes[#boxes + 1] = { c1 = c0, c2 = c0 + T - 1, r1 = r0 + h[4] + 1, r2 = r0 + T - 1, cls = cls } end
    if h[1] > 0 then boxes[#boxes + 1] = { c1 = c0, c2 = c0 + h[1] - 1, r1 = r0 + h[3], r2 = r0 + h[4], cls = cls } end
    if h[2] < T - 1 then boxes[#boxes + 1] = { c1 = c0 + h[2] + 1, c2 = c0 + T - 1, r1 = r0 + h[3], r2 = r0 + h[4], cls = cls } end
    return boxes
end
-- 带矿洞分类的黑幕划分（瓦片对齐）：视野按 tileCells×tileCells 格切成对齐的大瓦片（边长 = 单控件安全上限），
-- 瓦片内逐格分类后按行游程、上下行相同游程纵向合并成互不重叠的矩形（瓦片之间不重叠、天然不超边长）；
-- 每个瓦片的分类结果按（光照图 / 岩层 / 方块 / 调试光 / 深度档）版本缓存，镜头平移时没变的瓦片直接复用；
-- 总矩形数超过 limit 时把矩形最多的瓦片逐个降级成粗划分（洞保持留空、其余格取主类，最多 4 块）直到不超上限。返回矩形数
local function BuildCavePartition(c1, c2, r1, r2, out, limit, maxEdge)
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    if cell <= 0 or c2 < c1 or r2 < r1 then return 0 end
    local T = math.floor(maxEdge / cell + 0.5) -- 瓦片边长（格）= 单控件安全上限格数
    if T < 1 then T = 1 end
    local ox, oy = Grid.originX, Grid.originY -- 网格原点
    local lights = NM.state.lights -- 调试光矩形
    local lightCells = {} -- 调试光矩形的格坐标范围
    local i -- 矩形索引
    for i = 1, #lights do
        local lt = lights[i]
        local lc = {
            math.floor((lt.x1 - ox) / cell + 0.01), math.floor((lt.y1 - oy) / cell + 0.01),
            math.ceil((lt.x2 - ox) / cell - 0.01) - 1, math.ceil((lt.y2 - oy) / cell - 0.01) - 1,
        }
        lightCells[#lightCells + 1] = lc
    end
    -- 逐格分类用到的常量提到循环外（白天 / 夜晚平移时这段每帧要跑整个视野，避开函数调用开销）
    local blEnabled = BL.enabled -- 方块光照是否启用
    local LG = MCFBlocks.LightGrid -- 稀疏光照模块
    local levelAt = (type(LG) == "table" and LG.LevelAt) or nil -- 光照等级查询
    local blRows, blCols = BL.rows, BL.cols -- 光照图行数 / 列数
    local rkReady = (RK ~= nil and RK.ready == true) -- 岩层数据是否就绪
    local rkTop, rkSign, rkCells = RK.top, RK.sign, RK.cells -- 岩层顶表 / 行号方向 / 天光延伸格数
    local caveCells = (NM.state.cave ~= nil) and NM.state.cave.cells or 0 -- 深度档上限（天光延伸格数）
    local opaque = R.opaque -- 方块是否整格不透明
    local storeAt = Store.At -- 取格子方块类型
    local nLightCells = #lightCells -- 调试光矩形数
    -- 分类瓦片缓存：仅由 RefreshLightMap 的局部作废机制维护，镜头平移不失效
    local cache = NM.tileCache -- 当前瓦片缓存
    if cache == nil or cache.T ~= T then
        cache = { T = T, tiles = {} }
        NM.tileCache = cache
    end
    local ctiles = cache.tiles -- 瓦片缓存表（"tx:ty" -> 缓存项）
    local tx1, tx2 = math.floor(c1 / T), math.floor(c2 / T) -- 瓦片列范围
    local ty1, ty2 = math.floor(r1 / T), math.floor(r2 / T) -- 瓦片行范围
    local tiles = {} -- 本帧视野内的瓦片（entry = 缓存项 / boxes = 当前矩形 / n = 矩形数 / coarse = 是否已降级）
    local total = 0 -- 当前总矩形数
    local tx, ty, ri, c, li, code -- 瓦片列 / 瓦片行 / 局部行 / 局部列 / 调试光矩形索引 / 分类
    for ty = ty1, ty2 do
        for tx = tx1, tx2 do
            local tkey = tx .. ":" .. ty -- 瓦片位置键
            local entry = ctiles[tkey] -- 瓦片缓存项
            if entry == nil then
                local c0, r0 = tx * T, ty * T -- 瓦片左上角（格坐标）
                local codes = {} -- 瓦片内分类码表（局部 T×T）
                local counts = {} -- 瓦片内各类格数（挑主类用）
                local hc1, hc2, hr1, hr2 = nil, nil, nil, nil -- 洞格（0 类）外接矩形（局部坐标）
                for c = 0, T - 1 do
                    local gc = c0 + c -- 当前格全局列号
                    local top = rkTop[gc] -- 该列岩层顶行（nil = 非岩层）
                    for ri = 0, T - 1 do
                        local gr = r0 + ri -- 当前格全局行号
                        local lv = 0 -- 方块光照等级
                        if blEnabled and levelAt ~= nil and gc >= 0 and gc < blCols and gr >= 0 and gr < blRows then
                            lv = tonumber(levelAt(gc, gr)) or 0
                        end
                        code = nil
                        if lv > 0 then
                            code = 0 -- 受光格：从黑幕镂空
                        elseif nLightCells > 0 then
                            for li = 1, nLightCells do
                                local lc = lightCells[li]
                                if gc >= lc[1] and gc <= lc[3] and gr >= lc[2] and gr <= lc[4] then
                                    code = 0 -- 调试光矩形内：留空
                                    break
                                end
                            end
                        end
                        if code == nil then
-- 格分类：-1 = 地表档（全屏透明度），1..caveCells = 岩层带内空气格（按深度档），caveCells + 1 = 岩层深处；
-- 受光 / 调试光先判：地表和岩层里的受光格都要从黑幕镂空（方块着色公式按“不受黑幕覆盖”设计，
-- 地表受光格若还盖着全屏黑幕，会被着色再压一次 → 手持火把周围比不拿火把还黑）；岩层带内实心格盖地表档、差额由方块自身着色补
                            local depth = 0 -- 深度档
                            if rkReady and top ~= nil then
                                depth = (gr - top) * rkSign + 1
                                if depth <= 0 then
                                    depth = 0
                                elseif depth > rkCells then
                                    depth = rkCells + 1
                                end
                            end
                            if depth <= 0 then
                                code = -1
                            elseif depth > caveCells then
                                code = caveCells + 1
                            else
                                local bt = storeAt(gc, gr) -- 该格方块类型
                                if bt ~= 0 and (opaque == nil or opaque[bt] ~= false) then
                                    code = -1
                                else
                                    code = depth
                                end
                            end
                        end
                        codes[ri * T + c + 1] = code
                        if code ~= 0 then
                            counts[code] = (counts[code] or 0) + 1
                        else
                            if hc1 == nil then
                                hc1, hc2, hr1, hr2 = c, c, ri, ri
                            else
                                if c < hc1 then hc1 = c end
                                if c > hc2 then hc2 = c end
                                if ri < hr1 then hr1 = ri end
                                if ri > hr2 then hr2 = ri end
                            end
                        end
                    end
                end
                local best = -1 -- 主类的格数
                local mode = nil -- 瓦片主类（非洞格里格数最多的类，格数相同取更深的一档）
                for cls, cnt in pairs(counts) do
                    if cnt > best or (cnt == best and mode ~= nil and cls > mode) then
                        best = cnt
                        mode = cls
                    end
                end
                local detail = TileBoxes(codes, T, c0, r0) -- 详细划分矩形
                entry = { c0 = c0, r0 = r0, detail = detail, mode = mode, n = #detail, coarseList = nil,
                    h = (hc1 ~= nil and { hc1, hc2, hr1, hr2 }) or nil }
                ctiles[tkey] = entry
            end
            tiles[#tiles + 1] = { entry = entry, boxes = entry.detail, n = entry.n, coarse = false }
            total = total + entry.n
        end
    end
    if total > limit then
        local order = {} -- 瓦片序号（按矩形数从多到少依次降级）
        for i = 1, #tiles do order[i] = i end
        table.sort(order, function(a, b)
            local na, nb = tiles[a].n, tiles[b].n
            if na ~= nb then return na > nb end
            return a < b
        end)
        local k -- 降级顺序下标
        for k = 1, #order do
            if total <= limit then break end
            local tw = tiles[order[k]]
            if tw.n > 1 and not tw.coarse then
                local entry = tw.entry
                if entry.coarseList == nil then entry.coarseList = CoarseBoxes(entry, T, entry.c0, entry.r0) end
                local cn = #entry.coarseList -- 粗划分矩形数
                if cn < tw.n then
                    total = total - tw.n + cn
                    tw.boxes = entry.coarseList
                    tw.n = cn
                    tw.coarse = true
                end
            end
        end
    end
    local list = {} -- 最终输出的矩形（格坐标 + cls）
    for i = 1, #tiles do
        local boxes = tiles[i].boxes
        for j = 1, #boxes do list[#list + 1] = boxes[j] end
    end
    if #list > limit then
        -- 上限比整屏最少块数还小（配置异常）：按面积从大到小保留，尽力覆盖
        table.sort(list, function(a, b)
            local aa = (a.c2 - a.c1 + 1) * (a.r2 - a.r1 + 1)
            local bb = (b.c2 - b.c1 + 1) * (b.r2 - b.r1 + 1)
            if aa ~= bb then return aa > bb end
            if a.r1 ~= b.r1 then return a.r1 < b.r1 end
            return a.c1 < b.c1
        end)
        for i = #list, limit + 1, -1 do list[i] = nil end
    end
    local made = 0 -- 已写入的矩形数
    for i = 1, #list do
        local box = list[i]
        out[#out + 1] = { x = ox + box.c1 * cell, y = oy + box.r1 * cell,
            w = (box.c2 - box.c1 + 1) * cell, h = (box.r2 - box.r1 + 1) * cell,
            cls = (box.cls >= 1) and box.cls or nil }
        made = made + 1
    end
    return made
end-- 关闭黑幕时彻底删除全部黑幕控件（主池 / 备用 / 待重试）；没有控件时不重复开帧
local function DeleteAllMaskControls()
    if #NM.pool > 0 or #NM.spare > 0 or #NM.retired > 0 then
        NM.Clear()
    end
end
-- 显示帧：由 MCFBlocks.OnUpdate 在 Render.Frame 之后立刻调用。返回当前黑幕矩形数
function NM.Frame(mode, vx1, vy1, vx2, vy2, span)
    NM.CleanupLegacy()
    if #NM.retired > 0 then CleanupRetired(false) end
    if mode == nil then mode, vx1, vy1, vx2, vy2, span = NM.Prepare() end
    if mode == "off" or NM.maskEnabled ~= true then
        DeleteAllMaskControls()
        NM.geo = nil
        return 0
    end
    local S = NM.state -- 当前夜幕配置
    local alpha = S.alpha -- 全屏透明度
    local lodCoarse = (mode == "coarse")
    local holesTable = BL.holeRects
    local caveOn = (not lodCoarse) and CaveOn()
    if alpha <= 0 and not caveOn then
        NM.HideAll(true)
        return 0
    end
    if not Grid.IsReady() or type(AddSpriteControl) ~= "function" then
        NM.HideAll()
        return 0
    end
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    local tileCells = EffectiveTileCells(cell, span)
    local maxEdge = tileCells * cell -- 单个黑幕控件的最大边长
    if cell <= 0 or maxEdge <= 0 then
        NM.HideAll()
        return 0
    end
    local ox, oy = Grid.originX, Grid.originY
    if vx2 <= vx1 or vy2 <= vy1 then
        NM.HideAll()
        return 0
    end
    local caveCells = (S.cave ~= nil) and S.cave.cells or 0 -- 天光延伸格数（决定带内深度档数）
-- 几何缓存：视野框 / 贴图 / 分块参数 / 上限 / 调试光 / 光照镂空 / 矿洞开关都没变就不重算
    local geo = NM.geo
    local same = (geo ~= nil and geo.vx1 == vx1 and geo.vy1 == vy1 and geo.vx2 == vx2 and geo.vy2 == vy2
        and geo.sprite == S.sprite and geo.z == S.layerZ and geo.tile == tileCells and geo.max == S.maxRects
        and geo.lights == S.lights and geo.holes == holesTable and geo.skyTop == S.skyTop
        and geo.caveOn == caveOn and geo.caveCells == caveCells
        and geo.mode == mode)
    if not same then
        local holes = CollectHoles(vx1, vy1, vx2, vy2)
        local maxRects = Clamp(math.floor(tonumber(S.maxRects) or 192), 1, NM.HARD_MAX_RECTS)
        local rects = {} -- 切块后的最终黑幕矩形（cls = nil 地表档，数字 = 矿洞深度档）
        local caveRects = 0 -- 矿洞深度档矩形数
        if caveOn then
            caveRects = BuildCavePartition(
                math.floor((vx1 - ox) / cell + 0.01), math.ceil((vx2 - ox) / cell - 0.01) - 1,
                math.floor((vy1 - oy) / cell + 0.01), math.ceil((vy2 - oy) / cell - 0.01) - 1,
                rects, maxRects, maxEdge)
        else
            local raw = {} -- 地表档补集大矩形
            BuildComplement(vx1, vy1, vx2, vy2, holes, raw)
            table.sort(raw, function(a, b)
                local aa, bb = a.w * a.h, b.w * b.h
                if aa ~= bb then return aa > bb end
                if a.y ~= b.y then return a.y < b.y end
                return a.x < b.x
            end)
            local i -- 大矩形索引
            local truncated = false -- 矩形数顶到上限（还有大矩形没切完）
            for i = 1, #raw do
                if SplitBlock(raw[i], maxEdge, rects, maxRects) then truncated = true; break end
            end
-- 光洞太多顶到上限：退回整屏粗黑幕（忽略光洞），宁可光暗一点也不能让黑幕缺一块
            if truncated and #holes > 0 then
                local full = {} -- 整屏补集
                BuildComplement(vx1, vy1, vx2, vy2, EMPTY_RECTS, full)
                rects = {}
                local j
                for j = 1, #full do
                    if SplitBlock(full[j], maxEdge, rects, maxRects) then break end
                end
            end
        end
        local parts = {} -- 几何签名片段
        local i -- 矩形索引
        for i = 1, #rects do
            local q = rects[i]
            parts[i] = string.format("%.0f,%.0f,%.0f,%.0f,%s", q.x, q.y, q.w, q.h, tostring(q.cls))
        end
        geo = { vx1 = vx1, vy1 = vy1, vx2 = vx2, vy2 = vy2, sprite = S.sprite, z = S.layerZ,
            tile = tileCells, max = S.maxRects, lights = S.lights, holes = holesTable, skyTop = S.skyTop, caveOn = caveOn,
            mode = mode, caveCells = caveCells, holesInView = #holes, rects = rects, caveRects = caveRects,
            sig = tostring(S.layerZ) .. "|" .. table.concat(parts, ";") }
        NM.geo = geo
    end
    local rects = geo.rects
    local used = #rects
    local createdNow = tonumber(R.created) or 0
-- 黑幕控件必须比当前在屏方块更新（后创建才压得住新方块）：本帧有新方块 / 首次 / 从隐藏恢复 → 整批重建；
-- 只是几何或光照洞变了（方块没新建）→ 复用控件池挪位置，省掉整批删建
    if NM.retryIn then NM.retryIn = NM.retryIn - 1 end
    if NM.lastCreated ~= createdNow or NM.lastAlpha == nil or NM.lastRectSig == nil
        or NM.lastSprite ~= S.sprite or NM.lastLayer ~= S.layerZ then
        RebuildPool(rects)
        NM.lastSprite, NM.lastLayer = S.sprite, S.layerZ
        NM.lastRectSig = geo.sig
        NM.lastCreated = createdNow
    elseif NM.lastRectSig ~= geo.sig or (NM.retryIn and NM.retryIn <= 0) then
        ApplyGeometry(rects)
        NM.lastRectSig = geo.sig
    end
    if used > 0 then
        ApplyAlphas(rects)
        NM.activeCount = used
    else
        NM.HideAll()
        used = 0
    end
    NM.lastAlpha = alpha
    return used
end
-- Render.Clear 时一并清掉黑幕控件（换图 / 换维度 / 关闭渲染 / 离开战局）
if type(R) == "table" and type(R.Clear) == "function" then
    local baseClear = R.Clear
    function R.Clear()
        baseClear()
        NM.Clear()
    end
elseif type(R) == "table" then
    function R.Clear()
        NM.Clear()
    end
end
