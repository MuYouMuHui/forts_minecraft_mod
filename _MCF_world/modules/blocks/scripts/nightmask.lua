-- modules/blocks/scripts/nightmask.lua —— 黑夜遮罩 + 方块光源（整合渲染：全视野大矩形 + 受光格精确镂空）
-- 与方块控件同处 _MCF_world 的 Lua 状态、同一个 OnUpdate 显示帧：
--   · 先按方块光照图逐格提取受光格矩形（每行连续亮格合并、相同宽度上下行纵向合并）+ 调试光矩形，再对视野框求补集并合并成跨格大矩形；
--   · 无光照区域时整个视野框就是一个大矩形，按引擎单控件安全上限（TileCells，默认 12 格 = 1536 世界单位）均分成最少大块；
--   · 受光格从黑幕精确镂空（圆形光斑只露出真正受光的格子，未受光格 / 天空 / 人物都在黑幕下），受光方块由 Render 逐格着色提亮；
--   · 黑幕控件必须排在当前在屏方块之后，方块新建（Render.created 变化）或几何变化时整批重建；透明度仅变化时只刷颜色，稳态零调用。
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
    holeRects = {},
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
    if ApplyTints ~= nil then ApplyTints(0, BL.holeRects) end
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
-- 精确按受光格生成镂空矩形：只让 Level>0 的格子露出黑幕，未受光格 / 天空 / 人物都被黑幕压暗
    BL.holeRects = BuildLightHoleRects(cols, rows)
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
ApplyTints = function(alphaByte, holes)
    if type(R) == "table" and type(R.UpdateNightTint) == "function" then
        R.UpdateNightTint(alphaByte, NM.state.lights, holes or BL.holeRects or {}, LevelAt, BL.maxLevel, NightLightKey())
    end
end
-- 显示帧预处理：Render.Frame 新建方块前先更新光照图与方块着色状态
function NM.Prepare()
    local S = NM.state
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
-- 把大矩形按安全上限均分：每块宽高都不超过 maxEdge；达到上限返回 true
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
            out[#out + 1] = { x = q.x + ix * tw, y = q.y + iy * th, w = tw, h = th }
        end
    end
    return false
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
        ApplyTints(0, BL.holeRects)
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
    local tileCells = Clamp(math.floor(tonumber(S.tileCells) or 12), 1, NM.HARD_MAX_TILE_CELLS)
    local maxEdge = tileCells * cell
    if maxEdge <= 0 then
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
    local holes = CollectHoles(vx1, vy1, vx2, vy2)
    local raw = {} -- 补集大矩形
    BuildComplement(vx1, vy1, vx2, vy2, holes, raw)
    table.sort(raw, function(a, b)
        local aa, bb = a.w * a.h, b.w * b.h
        if aa ~= bb then return aa > bb end
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    local maxRects = Clamp(math.floor(tonumber(S.maxRects) or 192), 1, NM.HARD_MAX_RECTS)
    local rects = {} -- 按安全上限切块后的最终黑幕矩形
    local i -- 大矩形索引
    for i = 1, #raw do
        if SplitBlock(raw[i], maxEdge, rects, maxRects) then break end
    end
    local used = #rects
    if used == 0 then
        NM.HideAll()
        ApplyTints(alpha, BL.holeRects)
        return 0
    end
    local sigParts = {}
    local si
    for si = 1, used do
        local q = rects[si]
        sigParts[si] = string.format("%.3f,%.3f,%.3f,%.3f", q.x, q.y, q.w, q.h)
    end
    local rectSig = tostring(S.layerZ) .. "|" .. table.concat(sigParts, ";")
    local createdNow = tonumber(R.created) or 0
-- 黑幕控件必须比当前在屏方块更新（后创建才压得住新方块）：
-- Render.Frame 每帧新建的方块 / 视口变化后整批重建黑幕控件；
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
            local k -- 最终矩形索引
            for k = 1, used do
                local q = rects[k]
                local r = EnsureRect(k, q.x, q.y, q.w, q.h)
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
    ApplyTints(alpha, BL.holeRects)
    local key = tostring(used) .. "|" .. tostring(#holes) .. "|" .. tostring(S.layerZ) .. "|" .. tostring(alpha) .. "|g" .. tostring(NM.gen)
    if key ~= NM.loggedKey and type(Util) == "table" and type(Util.Log) == "function" then
        NM.loggedKey = key
        Util.Log(string.format("night mask blocks=%d holes=%d alpha=%d z=%.0f gen=%d", used, #holes, alpha, S.layerZ, NM.gen))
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