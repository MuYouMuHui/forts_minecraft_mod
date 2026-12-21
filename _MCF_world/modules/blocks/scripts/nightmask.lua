-- modules/blocks/scripts/nightmask.lua —— 黑夜遮罩 + 方块光源 + 矿洞加深层（整合渲染：全视野大矩形 + 受光格精确镂空）
-- 与方块控件同处 _MCF_world 的 Lua 状态、同一个 OnUpdate 显示帧：
--   · 先按方块光照图逐格提取受光格矩形（每行连续亮格合并、相同宽度上下行纵向合并）+ 调试光矩形，再对视野框求补集并合并成跨格大矩形；
--   · 无光照区域时整个视野框就是一个大矩形，按引擎单控件安全上限（TileCells，默认 12 格 = 1536 世界单位）均分成最少大块；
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
NM.HARD_MAX_TILE_CELLS = 12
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
NM.lastAlpha = nil
NM.loggedKey = nil
NM.geo = nil              -- 上次算出的黑幕几何（视野 / 光照 / 岩层都没变就直接复用）
NM.state = {
    alpha = 0,
    layerZ = -215,
    tileCells = 12,
    maxRects = 192,
    sprite = "MCF_GRID_TEX",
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
-- 前向声明：ApplyTints 在 HideAll 里也会调用；CellAlpha / CleanupRetired 定义在文件后段
local ApplyTints = nil
local CellAlpha = nil
local CleanupRetired
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local BLACK_CACHE = {} -- 纯黑色对象缓存（按透明度字节复用，刷色不再逐个新建）
local function MakeBlack(alphaByte)
    local a = math.floor(Clamp(alphaByte, 0, 255) + 0.5)
    local cached = BLACK_CACHE[a]
    if cached ~= nil then return cached end
    local col = nil -- 新建的黑色对象
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, 0, 0, 0, a)
        if ok and made ~= nil then col = made end
    end
    if col == nil then col = { r = 0, g = 0, b = 0, a = a } end
    BLACK_CACHE[a] = col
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
        local tc = math.floor(tonumber(st.tileCells) or 12)
        S.tileCells = Clamp(tc, 1, NM.HARD_MAX_TILE_CELLS)
        local mr = math.floor(tonumber(st.maxRects) or 192)
        S.maxRects = Clamp(mr, 1, NM.HARD_MAX_RECTS)
        if type(st.sprite) == "string" and st.sprite ~= "" then
            S.sprite = st.sprite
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
            BL.sources = (type(srcBL.sources) == "table") and srcBL.sources or {}
            BL.transparent = (type(srcBL.transparent) == "table") and srcBL.transparent or {}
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
        MCF_Invoke(SetControlColour, "", r.name, MakeBlack(0))
    end
    r.shown = false
    r.alpha = 0
end
-- 删除一个池项；引擎没删掉就隐藏后放进 retired 逐帧重试（隐藏与删除在同一帧内完成，不会出现双倍黑幕）
local function RemoveOrRetire(r)
    if r == nil or r.exists ~= true then return false end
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
            if r ~= nil and r.exists == true then touched = touched + 1 end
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
    NM.loggedKey = nil
    if touched > 0 and type(Util) == "table" and type(Util.Log) == "function" then
        Util.Log("night mask cleared controls=" .. tostring(touched))
    end
end
-- 隐藏当前池内所有黑幕（alpha=0 时只上一遍 0 透明度，不删控件）
function NM.HideAll()
    if NM.lastAlpha ~= 0 then
        if #NM.pool > 0 and type(SetControlColour) == "function" then
            local colour = MakeBlack(0)
            WithFrame(function()
                local i
                for i = 1, #NM.pool do
                    local r = NM.pool[i]
                    if r ~= nil and r.exists == true and r.shown == true and r.alpha ~= 0 then
                        MCF_Invoke(SetControlColour, "", r.name, colour)
                        r.alpha = 0
                    end
                end
            end)
        end
        NM.activeCount = 0
        NM.lastAlpha = 0
        NM.lastRectSig = nil
        NM.geo = nil
        NM.lastCreated = nil
        NM.loggedKey = nil
    end
    if ApplyTints ~= nil then ApplyTints(0, BL.holeRects) end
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
    local need = false -- 是否有控件的透明度需要刷新
    local i -- 池项索引
    for i = 1, #pool do
        local r = pool[i]
        local item = items[i]
        if r ~= nil and r ~= false and r.exists == true and r.shown == true and item ~= nil
            and r.alpha ~= ItemAlpha(item, S.alpha, S.cave) then
            need = true
            break
        end
    end
    if not need then return 0 end
    local changed = 0
    WithFrame(function()
        for i = 1, #pool do
            local r = pool[i]
            local item = items[i]
            if r ~= nil and r ~= false and r.exists == true and r.shown == true and item ~= nil then
                local want = ItemAlpha(item, S.alpha, S.cave)
                if r.alpha ~= want then
                    local colour = MakeBlack(want)
                    if MCF_Invoke(SetControlColour, "", r.name, colour) then
                        r.alpha = want
                        changed = changed + 1
                    end
                end
            end
        end
    end)
    return changed
end
-- 整批重建黑幕控件：删掉旧代次 + 隐藏备用，升代次后按最终几何新建，使黑幕排在同一显示帧里最新建出的方块之上
local function RebuildPool(items)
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
-- 路径中间格是否透光：空气（非隐藏）或透明方块可通过
local function LightPassable(col, row, cols, rows, names, transparent, hidden)
    if col < 0 or row < 0 or col >= cols or row >= rows then return false end
    local bt = Store.At(col, row)
    if bt == 0 then
        local hc = (hidden ~= nil) and hidden[col] or nil
        return not (type(hc) == "table" and hc[row] == true)
    end
    local nm = names[bt]
    return nm ~= nil and transparent[nm] == true
end
-- 两格中心连线的中间格遮挡检查（Bresenham，不含起点与终点，终点自身允许受光）
local function LightRayClear(c0, r0, c1, r1, cols, rows, names, transparent, hidden)
    local dc = c1 - c0
    local dr = r1 - r0
    local adc = (dc >= 0) and dc or -dc
    local adr = (dr >= 0) and dr or -dr
    local sc = (dc >= 0) and 1 or -1
    local sr = (dr >= 0) and 1 or -1
    local err = adc - adr
    local c, r = c0, r0
    while true do
        local e2 = err * 2
        if e2 > -adr then err = err - adr; c = c + sc end
        if e2 < adc then err = err + adc; r = r + sr end
        if c == c1 and r == r1 then return true end
        if not LightPassable(c, r, cols, rows, names, transparent, hidden) then return false end
    end
end
-- 单个光源按欧氏直线距离向外圆形扩散：level 随距离每格降低 falloff，多源同格取最大值
local function StampCircularLight(map, c0, r0, level, cols, rows, names, transparent, hidden, maxL, falloff)
    local reach = math.ceil(level / falloff)
    local c1 = c0 - reach
    local c2 = c0 + reach
    if c1 < 0 then c1 = 0 end
    if c2 >= cols then c2 = cols - 1 end
    local r1 = r0 - reach
    local r2 = r0 + reach
    if r1 < 0 then r1 = 0 end
    if r2 >= rows then r2 = rows - 1 end
    local c
    for c = c1, c2 do
        local dc = c - c0
        local dc2 = dc * dc
        local base = c * rows
        local r
        for r = r1, r2 do
            if c ~= c0 or r ~= r0 then
                local dr = r - r0
                local d = math.sqrt(dc2 + dr * dr)
                local lv = math.ceil(level - d * falloff - 1e-6)
                if lv > 0 then
                    if lv > maxL then lv = maxL end
                    local idx = base + r
                    if (map[idx] or 0) < lv then
                        if LightRayClear(c0, r0, c, r, cols, rows, names, transparent, hidden) then
                            map[idx] = lv
                        end
                    end
                end
            end
        end
    end
end
-- 逐格精确提取受光格的黑幕镂空矩形：每行连续亮格合并成横向长条，上下行宽完全相同的长条再纵向合并
local function BuildLightHoleRects(cols, rows)
    local map = BL.map
    local boxes = {} -- 受光格矩形（格坐标）
    local active = {} -- 上一行仍可向下延展的横向长条
    local row
    for row = 0, rows - 1 do
        local nextActive = {} -- 本行产生的横向长条
        local col = 0
        while col < cols do
            if (map[col * rows + row] or 0) > 0 then
                local c1 = col
                col = col + 1
                while col < cols and (map[col * rows + row] or 0) > 0 do col = col + 1 end
                local c2 = col - 1
                local key = tostring(c1) .. ":" .. tostring(c2)
                local box = active[key]
                if box ~= nil then
                    box.r2 = row
                else
                    box = { c1 = c1, c2 = c2, r1 = row, r2 = row }
                    boxes[#boxes + 1] = box
                end
                nextActive[key] = box
            else
                col = col + 1
            end
        end
        active = nextActive
    end
    local out = {} -- 世界坐标受光格矩形
    local ox = tonumber(Grid.originX) or 0 -- 网格原点 x
    local oy = tonumber(Grid.originY) or 0 -- 网格原点 y
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    if cell <= 0 then return out end
    local i
    for i = 1, #boxes do
        local b = boxes[i]
        if b ~= nil then
            out[#out + 1] = {
                x1 = ox + b.c1 * cell,
                y1 = oy + b.r1 * cell,
                x2 = ox + (b.c2 + 1) * cell,
                y2 = oy + (b.r2 + 1) * cell,
            }
        end
    end
    return out
end
local function RefreshLightMap()
    local cols = tonumber(Grid.columns) or 0
    local rows = tonumber(Grid.rows) or 0
    local rev = (type(Store) == "table" and tonumber(Store.rev)) or 0
    local nameRef = (type(R) == "table") and R.name or nil
    local hiddenRev = (type(R) == "table") and R.hiddenRev or nil
    if BL.rev == rev and BL.cols == cols and BL.rows == rows
        and BL.builtKey == BL.key and BL.nameRef == nameRef and BL.hiddenRev == hiddenRev then
        return
    end
    BL.rev = rev
    BL.cols = cols
    BL.rows = rows
    BL.builtKey = BL.key
    BL.nameRef = nameRef
    BL.hiddenRev = hiddenRev
    local map = {}
    BL.map = map
    BL.holeRects = {}
    if not BL.enabled or cols < 1 or rows < 1 then return end
    if type(Store) ~= "table" or type(Store.At) ~= "function" then return end
    local names = (type(nameRef) == "table") and nameRef or {}
    local sources = BL.sources
    if type(sources) ~= "table" then return end
    local maxL = BL.maxLevel
    local falloff = BL.falloff
    if falloff == nil or falloff < 1 then falloff = 50 end
-- 同格多源先取最高等级，仍受 maxSources 唯一光源格上限约束
    local cellSeed = {}
    local seedList = {}
    local seedCount = 0
    local function AddSeed(sc, sr, sl)
        if seedCount >= BL.maxSources then return end
        if sc < 0 or sr < 0 or sc >= cols or sr >= rows then return end
        local slv = math.floor(tonumber(sl) or 0)
        if slv < 1 then slv = 1 elseif slv > maxL then slv = maxL end
        local idx = sc * rows + sr
        local prev = cellSeed[idx]
        if prev == nil then
            cellSeed[idx] = slv
            seedList[#seedList + 1] = idx
            seedCount = seedCount + 1
        elseif slv > prev then
            cellSeed[idx] = slv
        end
    end
    local col
    for col = 0, cols - 1 do
        local row
        for row = 0, rows - 1 do
            local bt = Store.At(col, row)
            if bt ~= 0 then
                local nm = names[bt]
                local lvl = nil
                if nm ~= nil then lvl = tonumber(sources[nm]) end
                if lvl ~= nil and lvl > 0 then AddSeed(col, row, lvl) end
            end
        end
    end
    local dyn = BL.dynamic -- 手持火把等动态光源
    if type(dyn) == "table" then
        local di -- 动态光源索引
        for di = 1, #dyn do
            if seedCount >= BL.maxSources then break end
            local e = dyn[di] -- 当前动态光源项
            local dc = math.floor(tonumber(e.col) or -1)
            local dr = math.floor(tonumber(e.row) or -1)
            local dl = tonumber(e.level) or 0
            if dc >= 0 and dr >= 0 and dl > 0 then AddSeed(dc, dr, dl) end
        end
    end
    local hidden = (type(R) == "table" and type(R.hidden) == "table") and R.hidden or nil
    local transparent = BL.transparent
    local i -- 光源索引
    for i = 1, #seedList do
        local idx = seedList[i]
        local sc = math.floor(idx / rows)
        local sr = idx - sc * rows
        local lv = cellSeed[idx]
        if lv > 0 then
            if (map[idx] or 0) < lv then map[idx] = lv end
            StampCircularLight(map, sc, sr, lv, cols, rows, names, transparent, hidden, maxL, falloff)
        end
    end
-- 精确按受光格生成镂空矩形：只让 Level>0 的格子露出黑幕，未受光格 / 天空 / 人物都被黑幕压暗
    BL.holeRects = BuildLightHoleRects(cols, rows)
    BL.version = BL.version + 1
end
-- 取某格方块光照等级（0 = 无光）
local function LevelAt(col, row)
    if not BL.enabled then return 0 end
    if col < 0 or row < 0 or col >= BL.cols or row >= BL.rows then return 0 end
    return BL.map[col * BL.rows + row] or 0
end
NM.LevelAt = LevelAt
-- 光照状态键：光照图重算 / 配置变化时让 Render 刷新方块着色
local function NightLightKey()
    return tostring(BL.rev) .. "|" .. tostring(BL.builtKey) .. "|" .. tostring(BL.enabled) .. "|" .. tostring(BL.maxLevel)
        .. "|" .. tostring(NM.state.cave ~= nil)
end
ApplyTints = function(alphaByte, holes)
    if type(R) == "table" and type(R.UpdateNightTint) == "function" then
        R.UpdateNightTint(alphaByte, NM.state.lights, holes or BL.holeRects, LevelAt, BL.maxLevel,
            NightLightKey(), CellAlpha, (NM.state.cave ~= nil) and NM.state.cave.alpha or 0)
    end
end
-- 显示帧预处理：Render.Frame 新建方块前先更新光照图与方块着色状态
function NM.Prepare()
    local S = NM.state
    if RK ~= nil then RK.Sync() end
    RefreshLightMap()
    ApplyTints(S.alpha, BL.holeRects)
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
    local cave = NM.state.cave
    if cave == nil or RK == nil then return base, base end
    local depth = RK.DepthClass(col, row)
    if depth <= 0 then return base, base end
    local target = CaveTarget(depth, cave)
    if target <= base then return base, base end
    if depth <= cave.cells and CellOpaque(col, row) then return target, base end
    return target, target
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
                key = code .. ":" .. startC .. ":" .. (c - 1)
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
    local lk = {} -- 调试光格范围签名片段
    local i -- 矩形索引
    for i = 1, #lights do
        local lt = lights[i]
        local lc = {
            math.floor((lt.x1 - ox) / cell + 0.01), math.floor((lt.y1 - oy) / cell + 0.01),
            math.ceil((lt.x2 - ox) / cell - 0.01) - 1, math.ceil((lt.y2 - oy) / cell - 0.01) - 1,
        }
        lightCells[#lightCells + 1] = lc
        lk[#lk + 1] = lc[1] .. ":" .. lc[2] .. ":" .. lc[3] .. ":" .. lc[4]
    end
    -- 逐格分类用到的常量提到循环外（白天 / 夜晚平移时这段每帧要跑整个视野，避开函数调用开销）
    local blEnabled = BL.enabled -- 方块光照是否启用
    local blMap, blRows, blCols = BL.map, BL.rows, BL.cols -- 光照图 / 行数 / 列数
    local rkReady = (RK ~= nil and RK.ready == true) -- 岩层数据是否就绪
    local rkTop, rkSign, rkCells = RK.top, RK.sign, RK.cells -- 岩层顶表 / 行号方向 / 天光延伸格数
    local caveCells = (NM.state.cave ~= nil) and NM.state.cave.cells or 0 -- 深度档上限（天光延伸格数）
    local opaque = R.opaque -- 方块是否整格不透明
    local storeAt = Store.At -- 取格子方块类型
    local nLightCells = #lightCells -- 调试光矩形数
    -- 瓦片缓存键：分类结果依赖的全部输入版本（任一变化整份作废；镜头平移不影响 → 没变的瓦片直接命中）
    local tileKey = tostring(BL.version) .. "|" .. tostring(RK.version) .. "|" .. tostring(Store.rev) .. "|"
        .. tostring(caveCells) .. "|" .. table.concat(lk, ";") .. "|" .. tostring(blEnabled) .. "|"
        .. tostring(rkReady) .. "|" .. tostring(opaque)
    local cache = NM.tileCache -- 上一帧留下的瓦片缓存
    if cache == nil or cache.key ~= tileKey then
        cache = { key = tileKey, tiles = {} }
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
                        if blEnabled and gc >= 0 and gc < blCols and gr >= 0 and gr < blRows then
                            lv = blMap[gc * blRows + gr] or 0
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
end-- 显示帧：由 MCFBlocks.OnUpdate 在 Render.Frame 之后立刻调用。返回当前黑幕矩形数
function NM.Frame()
    NM.CleanupLegacy()
    if #NM.retired > 0 then CleanupRetired(false) end
    local S = NM.state
    local alpha = S.alpha
    RefreshLightMap()
    local caveOn = CaveOn()
    if alpha <= 0 and not caveOn then
        NM.HideAll()
        ApplyTints(0, BL.holeRects)
        return 0
    end
    if not Grid.IsReady() or type(AddSpriteControl) ~= "function" then
        NM.HideAll()
        return 0
    end
    local cell = tonumber(Grid.cellSize) or 0 -- 格边长
    local tileCells = Clamp(math.floor(tonumber(S.tileCells) or 12), 1, NM.HARD_MAX_TILE_CELLS)
    local maxEdge = tileCells * cell -- 单个黑幕控件的最大边长
    if cell <= 0 or maxEdge <= 0 then
        NM.HideAll()
        return 0
    end
    local minX, maxX, minY, maxY = CameraRect()
    local pad = cell * 2
    local ox, oy = Grid.originX, Grid.originY
-- 视野框吸附到格边界：镜头在同一格内小幅平移不改几何签名
    local vx1 = ox + math.floor((minX - pad - ox) / cell) * cell
    local vx2 = ox + math.ceil((maxX + pad - ox) / cell) * cell
    local vy1 = oy + math.floor((minY - pad - oy) / cell) * cell
    local vy2 = oy + math.ceil((maxY + pad - oy) / cell) * cell
    if vx2 <= vx1 or vy2 <= vy1 then
        NM.HideAll()
        return 0
    end
    local caveCells = (S.cave ~= nil) and S.cave.cells or 0 -- 天光延伸格数（决定带内深度档数）
-- 几何缓存：视野框 / 贴图 / 分块参数 / 上限 / 调试光 / 光照镂空 / 矿洞开关都没变就不重算
    local geo = NM.geo
    local same = (geo ~= nil and geo.vx1 == vx1 and geo.vy1 == vy1 and geo.vx2 == vx2 and geo.vy2 == vy2
        and geo.sprite == S.sprite and geo.z == S.layerZ and geo.tile == tileCells and geo.max == S.maxRects
        and geo.lights == S.lights and geo.holes == BL.holeRects and geo.caveOn == caveOn and geo.caveCells == caveCells)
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
            for i = 1, #raw do
                if SplitBlock(raw[i], maxEdge, rects, maxRects) then break end
            end
        end
        local parts = {} -- 几何签名片段
        local i -- 矩形索引
        for i = 1, #rects do
            local q = rects[i]
            parts[i] = string.format("%.0f,%.0f,%.0f,%.0f,%s", q.x, q.y, q.w, q.h, tostring(q.cls))
        end
        geo = { vx1 = vx1, vy1 = vy1, vx2 = vx2, vy2 = vy2, sprite = S.sprite, z = S.layerZ,
            tile = tileCells, max = S.maxRects, lights = S.lights, holes = BL.holeRects, caveOn = caveOn,
            caveCells = caveCells, holesInView = #holes, rects = rects, caveRects = caveRects,
            sig = tostring(S.layerZ) .. "|" .. table.concat(parts, ";") }
        NM.geo = geo
    end
    local rects = geo.rects
    local used = #rects
    local createdNow = tonumber(R.created) or 0
-- 黑幕控件必须比当前在屏方块更新（后创建才压得住新方块）：本帧有新方块 / 首次 / 从隐藏恢复 → 整批重建；
-- 只是几何或光照洞变了（方块没新建）→ 复用控件池挪位置，省掉整批删建
    if (NM.lastCreated ~= createdNow) or (NM.lastAlpha == nil) or (NM.lastRectSig == nil) then
        RebuildPool(rects)
        NM.lastRectSig = geo.sig
        NM.lastCreated = createdNow
    elseif NM.lastRectSig ~= geo.sig then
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
    ApplyTints(alpha, BL.holeRects)
    local caveAlpha = (S.cave ~= nil) and S.cave.alpha or 0 -- 岩层深处目标透明度
-- 诊断日志：只在矩形数 / 挖洞数 / 透明度档位变化时写一行（透明度按 8 一档，黄昏渐变不逐帧刷屏）
    local key = tostring(used) .. "|" .. tostring(geo.caveRects) .. "|" .. tostring(geo.holesInView) .. "|"
        .. tostring(math.floor(alpha / 8)) .. "|" .. tostring(math.floor(caveAlpha / 8)) .. "|" .. tostring(S.layerZ)
    if key ~= NM.loggedKey and type(Util) == "table" and type(Util.Log) == "function" then
        NM.loggedKey = key
        Util.Log(string.format("night mask blocks=%d cave=%d holes=%d alpha=%d caveAlpha=%d z=%.0f gen=%d",
            used, geo.caveRects, geo.holesInView, alpha, caveAlpha, S.layerZ, NM.gen))
    end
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