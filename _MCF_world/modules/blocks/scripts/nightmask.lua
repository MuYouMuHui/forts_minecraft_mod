-- modules/blocks/scripts/nightmask.lua —— 黑夜遮罩 + 方块光源（随方块渲染管线同帧绘制）
-- 与方块控件同处 _MCF_world 的 Lua 状态、同一个 OnUpdate 显示帧：
--   · 按当前相机可见范围覆盖固定 12 格世界分块，镜头移动时只增删跨格的分块控件；
--   · 整块半透明黑幕盖在方块与人物/生物（引擎特效层）上方，透明度由主脚本推送；
--   · 方块光源（以光源格为圆心的圆形光照，亮度按欧氏直线距离乘 Falloff 衰减；实心方块挡光但自身可被照亮）：光照格从黑幕镂空，
--     方块本体由 Render 按光照等级着色实现明暗过渡；
--   · 透明度仅变化时调 SetControlColour，稳态零引擎调用。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local NM = {}
MCFBlocks.NightMask = NM
NM.PREFIX = "mcfb_night_"
NM.HARD_MAX_RECTS = 256
NM.HARD_MAX_TILE_CELLS = 12
NM.MAX_LIGHTS = 8
NM.LEGACY_ACTOR_PREFIX = "mcf_night_actor_"
NM.LEGACY_ACTOR_MAX = 64
NM.LEGACY_MASK_MAX = 256
NM.legacyCleaned = false
NM.pool = {}
NM.retired = {}
NM.gen = 0
NM.lastCreated = nil
NM.lastRectSig = nil
NM.activeCount = 0
NM.lastAlpha = nil
NM.loggedKey = nil
NM.state = {
    alpha = 0,
    layerZ = -215,
    tileCells = 12,
    maxRects = 192,
    sprite = "MCF_GRID_TEX",
    lights = {},
    blockLight = nil,
}
-- 方块光源配置与全图光照图（col * rows + row 索引，值 0..MaxLevel）
local BL = {
    enabled = false,
    maxLevel = 15,
    falloff = 2.5,
    maxSources = 512,
    sources = {},
    transparent = {},
    dynamic = {},
    key = "",
    map = {},
    cols = 0,
    rows = 0,
    rev = nil,
    builtKey = nil,
    nameRef = nil,
    hiddenRev = nil,
}
NM.BlockLight = BL
-- 前向声明：色调节流在 HideAll 里也会调用
local ApplyTints = nil
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local function MakeBlack(alphaByte)
    local a = math.floor(Clamp(alphaByte, 0, 255) + 0.5)
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, 0, 0, 0, a)
        if ok and col ~= nil then return col end
    end
    return { r = 0, g = 0, b = 0, a = a }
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
        S.lights = lights
-- 方块光源配置：由 _MCF 的 config/night.lua 经 MaskState 下发
        local srcBL = st.blockLight
        S.blockLight = srcBL
        if type(srcBL) == "table" then
            BL.enabled = (srcBL.enabled ~= false)
            local ml = math.floor(tonumber(srcBL.maxLevel) or 15)
            if ml < 1 then ml = 1 elseif ml > 15 then ml = 15 end
            BL.maxLevel = ml
            local fo = tonumber(srcBL.falloff) or 2.5
            if fo < 1 then fo = 1 elseif fo > 15 then fo = 15 end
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
-- 删除一个池项；删不掉就隐藏后放进 retired 逐帧重试
local function RemoveOrRetire(r)
    if r == nil or r.exists ~= true then return false end
    HideRect(r)
    if type(DeleteControl) == "function" then
        local ok = MCF_Invoke(DeleteControl, "", r.name)
        if ok and not ControlStillExists(r.name) then
            r.exists = false
            r.x, r.y, r.w, r.h, r.z = nil, nil, nil, nil, nil
            return true
        end
    end
    NM.retired[#NM.retired + 1] = r
    return false
end
-- 重试删除 retired 里的旧控件；必须在 WithFrame 内或 outsideFrame=false 时自动开帧
local function CleanupRetired(insideFrame)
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
        CleanupRetired(true)
    end)
    NM.pool = {}
    NM.activeCount = 0
    NM.lastAlpha = nil
    NM.lastCreated = nil
    NM.lastRectSig = nil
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
        NM.lastCreated = nil
        NM.loggedKey = nil
    end
    if ApplyTints ~= nil then ApplyTints(0) end
end
-- 建（或复用）第 i 个黑幕控件；必须在 WithFrame 内调用
local function EnsureRect(i, x, y, w, h)
    local S = NM.state
    local r = NM.pool[i]
    if r == nil then
        r = { name = NM.PREFIX .. tostring(NM.gen) .. "_" .. tostring(i), exists = false, shown = false, alpha = nil }
        NM.pool[i] = r
    end
    if r.exists == true then return r end
    r.exists = false
    r.shown = false
    r.alpha = nil
    r.x, r.y, r.w, r.h, r.z = nil, nil, nil, nil, nil
    if type(ControlExists) == "function" then
        local okE, ex = MCF_Invoke(ControlExists, "", r.name)
        if okE and ex == true and type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", r.name)
        end
    end
    if type(AddSpriteControl) ~= "function" then return nil end
    local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
    local ok, made = MCF_Invoke(AddSpriteControl, "", r.name, S.sprite, anchor,
        { x = w, y = h, z = 0 }, { x = x, y = y, z = S.layerZ }, true)
    local created = ok and made ~= false
    if created and type(ControlExists) == "function" then
        local okC, ex = MCF_Invoke(ControlExists, "", r.name)
        if okC then created = (ex == true) end
    end
    if not created then
        if not NM.warnedCreate then
            NM.warnedCreate = true
            if type(Util) == "table" and type(Util.Log) == "function" then
                Util.Log("night mask create failed name=" .. tostring(r.name) .. " sprite=" .. tostring(S.sprite))
            end
        end
        return nil
    end
    r.exists = true
    r.shown = true
    r.x, r.y, r.w, r.h, r.z = x, y, w, h, S.layerZ
    return r
end
local function ApplyRect(r, x, y, w, h)
    local S = NM.state
    if r.shown ~= true then
        if type(ShowControl) == "function" then MCF_Invoke(ShowControl, "", r.name, true) end
        r.shown = true
    end
    if r.x ~= x or r.y ~= y or r.z ~= S.layerZ then
        if type(SetControlAbsolutePos) == "function" then
            local ok = MCF_Invoke(SetControlAbsolutePos, "", r.name, { x = x, y = y, z = S.layerZ })
            if ok then
                r.x, r.y, r.z = x, y, S.layerZ
            end
        end
    end
    if r.w ~= w or r.h ~= h then
        if type(SetControlSize) == "function" then
            local ok = MCF_Invoke(SetControlSize, "", r.name, { x = w, y = h, z = 0 })
            if ok then r.w, r.h = w, h end
        end
    end
end
local function ApplyAlpha(alphaByte, used)
    NM.lastAlpha = alphaByte
    if type(SetControlColour) ~= "function" then return end
    local colour = nil
    local i
    for i = 1, used do
        local r = NM.pool[i]
        if r ~= nil and r.exists == true and r.shown == true and r.alpha ~= alphaByte then
            if colour == nil then colour = MakeBlack(alphaByte) end
            local ok = MCF_Invoke(SetControlColour, "", r.name, colour)
            if ok then r.alpha = alphaByte end
        end
    end
end
local function HideExcess(used)
    if type(SetControlColour) ~= "function" then return end
    local colour = nil
    local i
    for i = used + 1, #NM.pool do
        local r = NM.pool[i]
        if r ~= nil and r.exists == true and r.shown == true and r.alpha ~= 0 then
            if colour == nil then colour = MakeBlack(0) end
            local ok = MCF_Invoke(SetControlColour, "", r.name, colour)
            if ok then r.alpha = 0 end
        end
    end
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
-- 重算全图方块光照图：亮度源参考 MC 0-15，逐格衰减，实心方块挡光但自身赋值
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
    if not BL.enabled or cols < 1 or rows < 1 then return end
    if type(Store) ~= "table" or type(Store.At) ~= "function" then return end
    local names = (type(nameRef) == "table") and nameRef or {}
    local sources = BL.sources
    if type(sources) ~= "table" then return end
    local maxL = BL.maxLevel
    local falloff = BL.falloff
    if falloff == nil or falloff < 1 then falloff = 1 end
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
end
ApplyTints = function(alphaByte)
    if type(R) == "table" and type(R.UpdateNightTint) == "function" then
        R.UpdateNightTint(alphaByte, NM.state.lights, LevelAt, BL.maxLevel, NightLightKey())
    end
end
-- 显示帧预处理：Render.Frame 新建方块前先更新光照图与方块着色状态
function NM.Prepare()
    local S = NM.state
    RefreshLightMap()
    ApplyTints(S.alpha)
end
-- 该格是否还需要盖黑幕：有方块光照或调试光照的格子镂空（由方块着色/原始亮度表现）
local function CellNeedsMask(col, row, ox, oy, cell, lights)
    local x = ox + col * cell
    local y = oy + row * cell
    local x2, y2 = x + cell, y + cell
-- 调试光亮区优先（可延伸到网格外，与旧版矩形镂空一致）
    local li
    for li = 1, #lights do
        local lt = lights[li]
        if x < lt.x2 and x2 > lt.x1 and y < lt.y2 and y2 > lt.y1 then
            return false
        end
    end
    if type(Grid.InRange) == "function" then
        if not Grid.InRange(col, row) then return true end
    elseif col < 0 or row < 0 or col >= Grid.columns or row >= Grid.rows then
        return true
    end
    if BL.enabled and LevelAt(col, row) > 0 then return false end
    return true
end
-- 单块（12x12 格）内按行游程 + 纵向合并生成不重叠的黑幕矩形
local function BuildTileRects(col0, row0, ox, oy, cell, cellCols, cellRows, lights, out, limit)
    local active = {}
    local j
    for j = 0, cellRows - 1 do
        local row = row0 + j
        local runs = {}
        local ci = 0
        while ci < cellCols do
            if CellNeedsMask(col0 + ci, row, ox, oy, cell, lights) then
                local s = ci
                ci = ci + 1
                while ci < cellCols and CellNeedsMask(col0 + ci, row, ox, oy, cell, lights) do
                    ci = ci + 1
                end
                runs[#runs + 1] = s
                runs[#runs + 1] = ci - 1
            else
                ci = ci + 1
            end
        end
        local used = {}
        local nextActive = {}
        local ri
        for ri = 1, #runs, 2 do
            local s, e = runs[ri], runs[ri + 1]
            local merged = false
            local ai
            for ai = 1, #active do
                local a = active[ai]
                if used[ai] ~= true and a.c1 == s and a.c2 == e then
                    a.count = a.count + 1
                    used[ai] = true
                    nextActive[#nextActive + 1] = a
                    merged = true
                    break
                end
            end
            if not merged then
                nextActive[#nextActive + 1] = { c1 = s, c2 = e, r0 = row, count = 1 }
            end
        end
        local ai
        for ai = 1, #active do
            if used[ai] ~= true then
                local a = active[ai]
                out[#out + 1] = {
                    x = ox + (col0 + a.c1) * cell,
                    y = oy + a.r0 * cell,
                    w = (a.c2 - a.c1 + 1) * cell,
                    h = a.count * cell,
                }
            end
        end
        active = nextActive
        if #out >= limit then return true end
    end
    local ai
    for ai = 1, #active do
        local a = active[ai]
        out[#out + 1] = {
            x = ox + (col0 + a.c1) * cell,
            y = oy + a.r0 * cell,
            w = (a.c2 - a.c1 + 1) * cell,
            h = a.count * cell,
        }
    end
    return #out >= limit
end
-- 显示帧：由 MCFBlocks.OnUpdate 在 Render.Frame 之后立刻调用
function NM.Frame()
    NM.CleanupLegacy()
    if #NM.retired > 0 then CleanupRetired(false) end
    local S = NM.state
    local alpha = S.alpha
    RefreshLightMap()
    if alpha <= 0 then
        NM.HideAll()
        ApplyTints(0)
        return 0
    end
    if not Grid.IsReady() then
        NM.HideAll()
        return 0
    end
    if type(AddSpriteControl) ~= "function" then
        NM.HideAll()
        return 0
    end
    local cell = tonumber(Grid.cellSize) or 0
    if cell <= 0 then
        NM.HideAll()
        return 0
    end
    local tileCells = math.floor(tonumber(S.tileCells) or 12)
    if tileCells < 1 then tileCells = 1 end
    local tileW = tileCells * cell
    if tileW <= 0 then
        NM.HideAll()
        return 0
    end
    local minX, maxX, minY, maxY = CameraRect()
    local pad = cell * 2
    local ox, oy = Grid.originX, Grid.originY
    local tx0 = math.floor((minX - pad - ox) / tileW)
    local tx1 = math.floor((maxX + pad - ox) / tileW)
    local ty0 = math.floor((minY - pad - oy) / tileW)
    local ty1 = math.floor((maxY + pad - oy) / tileW)
    if tx1 < tx0 or ty1 < ty0 then
        NM.HideAll()
        return 0
    end
    local maxRects = math.floor(tonumber(S.maxRects) or 192)
    if maxRects < 1 then maxRects = 1 end
    local rects = {}
    local tiles = 0
    local lights = S.lights
    local limitReached = false
    local tx
    for tx = tx0, tx1 do
        local col0 = tx * tileCells
        local ty
        for ty = ty0, ty1 do
            tiles = tiles + 1
            if not limitReached then
                if BuildTileRects(col0, ty * tileCells, ox, oy, cell, tileCells, tileCells, lights, rects, maxRects) then
                    limitReached = true
                end
            end
        end
    end
    local used = #rects
    if used > maxRects then used = maxRects end
    if used == 0 then
        NM.HideAll()
        ApplyTints(alpha)
        return 0
    end
    local sigParts = {}
    local si
    for si = 1, used do
        local q = rects[si]
        sigParts[si] = string.format("%.1f,%.1f,%.1f,%.1f", q.x, q.y, q.w, q.h)
    end
    local rectSig = tostring(S.layerZ) .. "|" .. table.concat(sigParts, ";")
    local createdNow = tonumber(R.created) or 0
-- 黑幕控件必须比当前在屏方块更新（后创建才压得住新方块）：
-- Render.Frame 每帧新建的方块 / 视口变化（缩放、平移）后整批重建黑幕控件；
-- 同一显示帧内紧跟 Render.Frame 之后再创建，保证排在所有方块之上。
    local needRebuild = (NM.lastRectSig ~= rectSig) or (NM.lastCreated ~= createdNow) or (NM.lastAlpha == nil)
    if needRebuild then
        WithFrame(function()
-- 先隐藏并删除旧代次控件，删不掉的进 retired 只保持隐藏透明；再升代次用全新名字创建
            CleanupRetired(true)
            local oi
            for oi = 1, #NM.pool do
                RemoveOrRetire(NM.pool[oi])
            end
            NM.pool = {}
            NM.gen = (NM.gen % 9000) + 1
            local i
            for i = 1, used do
                local q = rects[i]
                local r = EnsureRect(i, q.x, q.y, q.w, q.h)
                if r ~= nil then
                    ApplyRect(r, q.x, q.y, q.w, q.h)
                end
            end
            NM.activeCount = used
            NM.lastAlpha = nil
            ApplyAlpha(alpha, used)
        end)
        NM.lastRectSig = rectSig
        NM.lastCreated = createdNow
    elseif NM.lastAlpha ~= alpha then
        WithFrame(function()
            ApplyAlpha(alpha, used)
        end)
    end
    ApplyTints(alpha)
    local key = tostring(tiles) .. "|" .. tostring(used) .. "|" .. tostring(S.layerZ) .. "|" .. tostring(alpha) .. "|g" .. tostring(NM.gen)
    if key ~= NM.loggedKey and type(Util) == "table" and type(Util.Log) == "function" then
        NM.loggedKey = key
        Util.Log(string.format("night mask tiles=%d rects=%d alpha=%d z=%.0f gen=%d", tiles, used, alpha, S.layerZ, NM.gen))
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