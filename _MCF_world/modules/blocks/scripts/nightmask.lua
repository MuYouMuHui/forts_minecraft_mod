-- modules/blocks/scripts/nightmask.lua —— 黑夜遮罩随方块渲染管线同帧绘制
-- 与方块控件同处 _MCF_world 的 Lua 状态、同一个 OnUpdate 显示帧：
--   · 按当前相机可见范围覆盖固定 12 格世界分块，镜头移动时只增删跨格的分块控件；
--   · 整块半透明黑幕盖在方块与人物/生物（引擎特效层）上方，透明度由主脚本推送；
--   · 每块内按调试光亮区做矩形镂空，矩形池按需复用；
--   · 透明度仅变化时调 SetControlColour，稳态零引擎调用。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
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
}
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
    else
        S.lights = {}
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
-- 删除全部池内黑幕控件；换图 / 换维度 / 离开战局时调用
function NM.Clear()
    local removed = 0
    if #NM.pool > 0 then
        WithFrame(function()
            local i
            for i = 1, #NM.pool do
                local r = NM.pool[i]
                if r ~= nil then
                    if r.exists == true and type(DeleteControl) == "function" then
                        MCF_Invoke(DeleteControl, "", r.name)
                        removed = removed + 1
                    end
                    r.exists = false
                    r.shown = false
                    r.alpha = nil
                    r.x, r.y, r.w, r.h, r.z = nil, nil, nil, nil, nil
                end
            end
        end)
    end
    NM.pool = {}
    NM.activeCount = 0
    NM.lastAlpha = nil
    NM.lastCreated = nil
    NM.lastRectSig = nil
    NM.loggedKey = nil
    if removed > 0 and type(Util) == "table" and type(Util.Log) == "function" then
        Util.Log("night mask cleared controls=" .. tostring(removed))
    end
end
-- 隐藏当前池内所有黑幕（alpha=0 时只上一遍 0 透明度，不删控件）
function NM.HideAll()
    if NM.lastAlpha == 0 then return end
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
local function SubtractLight(pieces, lt)
    local out = {}
    local i
    for i = 1, #pieces do
        local p = pieces[i]
        local ix1 = p.x1 > lt.x1 and p.x1 or lt.x1
        local iy1 = p.y1 > lt.y1 and p.y1 or lt.y1
        local ix2 = p.x2 < lt.x2 and p.x2 or lt.x2
        local iy2 = p.y2 < lt.y2 and p.y2 or lt.y2
        if ix1 < ix2 and iy1 < iy2 then
            if p.y1 < iy1 then
                out[#out + 1] = { x1 = p.x1, y1 = p.y1, x2 = p.x2, y2 = iy1 }
            end
            if iy2 < p.y2 then
                out[#out + 1] = { x1 = p.x1, y1 = iy2, x2 = p.x2, y2 = p.y2 }
            end
            if p.x1 < ix1 then
                out[#out + 1] = { x1 = p.x1, y1 = iy1, x2 = ix1, y2 = iy2 }
            end
            if ix2 < p.x2 then
                out[#out + 1] = { x1 = ix2, y1 = iy1, x2 = p.x2, y2 = iy2 }
            end
        else
            out[#out + 1] = p
        end
    end
    return out
end
-- 显示帧：由 MCFBlocks.OnUpdate 在 Render.Frame 之后立刻调用
function NM.Frame()
    NM.CleanupLegacy()
    local S = NM.state
    local alpha = S.alpha
    if alpha <= 0 then
        NM.HideAll()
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
    local tileW = S.tileCells * cell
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
    local maxRects = S.maxRects
    local rects = {}
    local tiles = 0
    local lights = S.lights
    local tx
    for tx = tx0, tx1 do
        local rx1 = ox + tx * tileW
        local rx2 = rx1 + tileW
        local ty
        for ty = ty0, ty1 do
            tiles = tiles + 1
            local ry1 = oy + ty * tileW
            local ry2 = ry1 + tileW
            local pieces = { { x1 = rx1, y1 = ry1, x2 = rx2, y2 = ry2 } }
            local li
            for li = 1, #lights do
                if #pieces == 0 then break end
                pieces = SubtractLight(pieces, lights[li])
            end
            local pi
            for pi = 1, #pieces do
                if #rects >= maxRects then break end
                local p = pieces[pi]
                local w, h = p.x2 - p.x1, p.y2 - p.y1
                if w > 0.5 and h > 0.5 then
                    rects[#rects + 1] = { x = p.x1, y = p.y1, w = w, h = h }
                end
            end
        end
    end
    local used = #rects
    if used == 0 then
        NM.HideAll()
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
-- 先删旧代次控件，再升代次用全新名字创建（避免同名删除指令被吞后 Add 失败）
            local oi
            if type(DeleteControl) == "function" then
                for oi = 1, #NM.pool do
                    local old = NM.pool[oi]
                    if old ~= nil and old.exists == true then
                        MCF_Invoke(DeleteControl, "", old.name)
                    end
                end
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