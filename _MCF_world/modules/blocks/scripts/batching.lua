-- modules/blocks/scripts/batching.lua —— 重复纹理合批：实心方块幂次图集合批 + 矿洞背景平铺合批
MCFBlocks = MCFBlocks or {}
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local R = MCFBlocks.Render
local B = {}
MCFBlocks.Batching = B
local SOLID_PREFIX = "mcfbt_" -- 实心方块合批控件名前缀
local solid = { live = {}, pool = {}, count = 0, reported = 0, gen = 0, seq = 0, covered = {},
    sig = nil, active = false, complete = false, tintKey = nil,
    hits = 0, created = 0, deleted = 0, returns = 0, drops = 0, frameWork = 0, cells = 0 } -- 合批诊断计数
local COLOUR_CACHE = {} -- 灰度着色对象缓存（按亮度字节复用）
B.solid = solid
local cave = { live = {}, pool = {}, count = 0, spawned = 0, moved = 0, sig = nil, retry = 0 }
B.cave = cave
-- 取合批配置
local function Config()
    return MCFBlocks.BatchConfig
end
-- 在控制帧内执行引擎调用
local function WithFrame(fn)
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(tonumber(R.controlFrame) or 1, fn)
    else
        fn()
    end
end
-- 同步 R.count 里的合批控件计数
local function AdjustCount(delta)
    if delta == 0 then return end
    R.count = math.max(0, (tonumber(R.count) or 0) + delta)
    solid.reported = solid.count
end
-- 取亮度字节对应的灰度着色对象
local function GreyColour(k)
    local v = math.floor(math.max(0, math.min(255, tonumber(k) or 255)) + 0.5)
    local col = COLOUR_CACHE[v]
    if col ~= nil then return col end
    if type(Colour) == "function" then
        local ok, made = MCF_Invoke(Colour, v, v, v, 255)
        if ok and made ~= nil then
            COLOUR_CACHE[v] = made
            return made
        end
    end
    col = { r = v, g = v, b = v, a = 255 }
    COLOUR_CACHE[v] = col
    return col
end
-- 给合批控件套上矿洞天光带所需的灰度（k=255 原色）
local function Paint(rec, k)
    local want = math.floor(math.max(0, math.min(255, tonumber(k) or 255)) + 0.5)
    if rec.k == want then return true end
    if want == 255 then
        if rec.k == nil then rec.k = 255; return true end
    end
    if type(SetControlColour) ~= "function" then return false end
    local ok = MCF_Invoke(SetControlColour, "", rec.name, GreyColour(want))
    if ok ~= false then rec.k = want; return true end
    return false
end
-- 当前该格合批方块应有的灰度：仅矿洞天光带内实心格在完整黑幕模式下需要压暗
local function BatchK(col, row, depth)
    if depth == nil or depth <= 0 then return 255 end
    local ZL = MCFBlocks.ZoomLod
    if type(ZL) == "table" and type(ZL.GetMaskMode) == "function" and ZL.GetMaskMode() ~= "full" then
        return 255
    end
    if type(R.NightCellKeep) == "function" then
        return tonumber(R.NightCellKeep(col, row)) or 255
    end
    return 255
end
-- 实心方块合批是否可用：配置开启且 db 批量精灵已注册
function B.SolidEnabled()
    local c = Config()
    return type(c) == "table" and c.Enabled == true and c.Solid ~= false
        and type(AddSpriteControl) == "function"
end
-- 矿洞背景合批是否可用：要求特效生成与移动接口可用
function B.CaveEnabled()
    local c = Config()
    return type(c) == "table" and c.Enabled == true and c.Cave ~= false
        and type(SpawnEffectEx) == "function" and type(SetEffectPosition) == "function"
end
-- 该合并边长是否允许（配置里的方形状）
local function SolidShape(size)
    local c = Config()
    local shapes = type(c) == "table" and c.SolidShapes or nil
    if type(shapes) ~= "table" then return size >= 2 and size <= 4 end
    return shapes[tostring(size) .. "x" .. tostring(size)] == true
end
-- 合并块直接复用原始方块贴图（拉伸覆盖整个方框），不再使用单独生成的图集贴图
local function SolidSprite(original, size)
    if type(original) ~= "string" or original == "" then return nil end
    if not SolidShape(size) then return nil end
    return original
end
-- 生成唯一的合批控件名
local function SolidName()
    solid.seq = solid.seq + 1
    return SOLID_PREFIX .. tostring(solid.gen) .. "_" .. tostring(solid.seq)
end
-- 换控件贴图（先 2 参全局接口，再退到带 parent 版本）
local function SetSprite(name, sprite)
    local done = false
    WithFrame(function()
        if type(SetControlSprite) == "function" then
            done = MCF_Invoke(SetControlSprite, name, sprite) == true
        end
        if not done and type(SetControlSpriteByParent) == "function" then
            done = MCF_Invoke(SetControlSpriteByParent, "", name, sprite) == true
        end
    end)
    return done
end
-- 建一个合批方块控件；同名残影还在时先删后建
local function AddRec(name, sprite, x, y, w, h)
    local created = false
    WithFrame(function()
        if type(AddSpriteControl) ~= "function" then return end
        local ok, made = MCF_Invoke(AddSpriteControl, "", name, sprite, R.anchor,
            { x = w, y = h, z = 0 }, { x = x, y = y, z = R.depth }, true)
        if ok and made ~= false then created = true end
        if not created and type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
            ok, made = MCF_Invoke(AddSpriteControl, "", name, sprite, R.anchor,
                { x = w, y = h, z = 0 }, { x = x, y = y, z = R.depth }, true)
            if ok and made ~= false then created = true end
        end
    end)
    if not created then return nil end
    R.geomVersion = (tonumber(R.geomVersion) or 0) + 1
    if MCFBlocks.DebugActive == true then solid.created = solid.created + 1 end
    return { name = name, exists = true, shown = true, x = x, y = y, z = R.depth, w = w, h = h, sprite = sprite, k = nil }
end
-- 显示 / 隐藏一个合批方块控件
local function SetShown(rec, shown)
    if rec == nil or rec.exists ~= true then return end
    if rec.shown == shown then return end
    if shown == true then R.geomVersion = (tonumber(R.geomVersion) or 0) + 1 end
    WithFrame(function()
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", rec.name, shown == true)
        end
    end)
    rec.shown = shown == true
end
-- 删除一个合批方块控件
local function DeleteRec(rec)
    if rec == nil or rec.exists ~= true then return end
    WithFrame(function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", rec.name)
        end
    end)
    rec.exists = false
    rec.shown = false
    solid.deleted = solid.deleted + 1
end
-- 取一个合批方块控件：优先复用隐藏池，只更新真的变化的属性
local function Acquire(sprite, x, y, w, h, col, row, depth, k)
    local rec = nil
    while #solid.pool > 0 and rec == nil do
        local cand = solid.pool[#solid.pool]
        solid.pool[#solid.pool] = nil
        if cand ~= nil and cand.exists == true then
            if cand.sprite ~= sprite then
                if not SetSprite(cand.name, sprite) then
                    DeleteRec(cand)
                    cand = nil
                else
                    cand.sprite = sprite
                end
            end
            if cand ~= nil then rec = cand end
        end
    end
    if rec == nil then
        rec = AddRec(SolidName(), sprite, x, y, w, h)
        if rec == nil then return nil end
        rec.col, rec.row, rec.depth = col, row, depth or 0
        rec.k = 255
        if (tonumber(k) or 255) ~= 255 then Paint(rec, k) end
        return rec
    end
    if MCFBlocks.DebugActive == true then solid.hits = solid.hits + 1 end
    if rec.x ~= x or rec.y ~= y or rec.z ~= R.depth then
        WithFrame(function()
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", rec.name, { x = x, y = y, z = R.depth })
            end
        end)
        rec.x, rec.y, rec.z = x, y, R.depth
    end
    if rec.w ~= w or rec.h ~= h then
        WithFrame(function()
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", rec.name, { x = w, y = h })
            end
        end)
        rec.w, rec.h = w, h
    end
    rec.col, rec.row, rec.depth = col, row, depth or 0
    Paint(rec, k)
    SetShown(rec, true)
    return rec
end
-- 收回一个在屏合批控件到隐藏池
local function Release(key)
    local rec = solid.live[key]
    if rec == nil then return end
    solid.live[key] = nil
    solid.count = solid.count - 1
    if rec.exists ~= true then return end
    SetShown(rec, false)
    local c = Config()
    local maxPool = tonumber(type(c) == "table" and c.CacheMax or nil) or 4096
    if #solid.pool < maxPool then
        solid.pool[#solid.pool + 1] = rec
        if MCFBlocks.DebugActive == true then solid.returns = solid.returns + 1 end
    else
        DeleteRec(rec)
        if MCFBlocks.DebugActive == true then solid.drops = solid.drops + 1 end
    end
end
-- 清空实心方块合批状态（换图 / 关闭合批 / Render.Clear）
function B.ClearSolid()
    local key
    for key in pairs(solid.live) do Release(key) end
    local i
    for i = 1, #solid.pool do DeleteRec(solid.pool[i]) end
    solid.pool = {}
    solid.covered = {}
    solid.active = false
    solid.complete = false
    solid.sig = nil
    solid.tintKey = nil
    solid.gen = solid.gen + 1
    solid.seq = 0
    if solid.reported ~= 0 then AdjustCount(-solid.reported) end
    solid.count = 0
    solid.reported = 0
    solid.cells = 0
    solid.frameWork = 0
    return true
end
-- 是否某格已由合批控件覆盖（逐格方块绘制据此跳过 / 删除旧逐格控件）
function B.CellCovered(col, row)
    if solid.active ~= true then return false end
    local rows = tonumber(Grid.rows) or 0
    if rows < 1 then return false end
    return solid.covered[col * rows + row] == true
end
-- 判断方块是否动画方块（合批跳过动画，交给逐格路径）
local function IsAnimatedFor(bt)
    return type(R.anim) == "table" and R.anim[bt] ~= nil
end
-- 规划一个格子的最终外观键：只合批不透明且当前不需要逐格夜色着色的方块
local function PlanSolid(c1, c2, r1, r2)
    local rows = tonumber(Grid.rows) or 0
    local cache = {}
    local RK = MCFBlocks.Rock
    local rkReady = (RK ~= nil and RK.on == true and RK.ready == true and type(RK.DepthClass) == "function")
    local function KeyAt(col, row)
        local index = col * rows + row
        local v = cache[index]
        if v ~= nil then return v or nil end
        local original, cover, bt = R.DescribeCell(col, row)
        if original == nil or bt == nil then
            cache[index] = false
            return nil
        end
        local liquid = (type(R.liquid) == "table" and R.liquid[bt] ~= nil) or IsAnimatedFor(bt)
        local opaque = (type(R.opaque) == "table" and R.opaque[bt] == true) or cover == true
        if liquid or not opaque or not (SolidShape(2) or SolidShape(3) or SolidShape(4)) then
            cache[index] = false
            return nil
        end
-- 矿洞天光带内实心格按深度档分键合批，合批控件再按档位统一压暗
        if rkReady and (type(R.opaque) ~= "table" or R.opaque[bt] ~= false) then
            local depth = tonumber(RK.DepthClass(col, row)) or 0
            if depth > 0 and depth <= (tonumber(RK.cells) or 0) then
                local kd = original .. "#" .. tostring(depth)
                cache[index] = kd
                return kd
            end
        end
        cache[index] = original
        return original
    end
    return MCFBlocks.TilePlan.Build(c1, c2, r1, r2, KeyAt)
end
-- 实心方块合批签名：只依赖会改变择格 / 贴图 / 遮挡关系的输入（不含 alpha，稳态不重规划）
local function SolidSignature(c1, c2, r1, r2)
    local RK = MCFBlocks.Rock
    local xray = R.xray or {}
    return tostring(Store.rev) .. "|" .. tostring(R.hiddenRev) .. "|" .. tostring(R.defsSig)
        .. "|" .. tostring(RK ~= nil and RK.version or 0) .. "|" .. tostring(RK ~= nil and RK.ready or false)
        .. "|"
        .. tostring(c1) .. "," .. tostring(c2) .. "," .. tostring(r1) .. "," .. tostring(r2) .. "|"
        .. tostring(xray.mode) .. ":" .. tostring(xray.radius) .. ":" .. tostring(xray.col) .. ":" .. tostring(xray.row)
        .. "|" .. tostring(R.rockStone) .. "|" .. tostring(R.rockDeep) .. "|"
        .. tostring(R.maskRockName) .. "|" .. tostring(R.viewDim)
end
-- 实心方块合批显示帧：相同最终贴图的相邻格合成 2x2 方框，不同方块保持逐格原样
function B.FrameSolid(c1, c2, r1, r2)
    solid.frameWork = 0
    if not B.SolidEnabled() then
        if solid.count > 0 or #solid.pool > 0 or solid.active == true then B.ClearSolid() end
        return nil
    end
    if not Grid.IsReady() or R.enabled ~= true then
        if solid.count > 0 then B.ClearSolid() end
        return 0
    end
-- 视野缩放控制 LOD 合批：近景（0 级）不合批，逐格画原贴图；缩小到门槛后才开 2x2 合批
    local ZL = MCFBlocks.ZoomLod
    local minLevel = 0
    if type(ZL) == "table" and type(ZL.Config) == "table" then
        minLevel = tonumber(ZL.Config.SolidBatchMinLevel) or 0
    end
    if type(ZL) == "table" and (tonumber(ZL.level) or 0) < minLevel then
        if solid.count > 0 or #solid.pool > 0 or solid.active == true then B.ClearSolid() end
        return nil
    end
-- 夜色 / 矿洞透明度变化时，只刷新天光带合批控件的灰度
    local full = (type(ZL) ~= "table" or type(ZL.GetMaskMode) ~= "function" or ZL.GetMaskMode() == "full")
    local n = R.night or {}
    local tintKey = tostring(n.alpha) .. "|" .. tostring(n.caveAlpha) .. "|" .. tostring(full)
    if tintKey ~= solid.tintKey then
        solid.tintKey = tintKey
        local lk, lrec
        for lk, lrec in pairs(solid.live) do
            if lrec.depth ~= nil and lrec.depth > 0 then
                local want = 255
                if full then want = BatchK(lrec.col, lrec.row, lrec.depth) end
                Paint(lrec, want)
                if MCFBlocks.DebugActive == true then solid.frameWork = solid.frameWork + 1 end
            end
        end
    end
    local sig = SolidSignature(c1, c2, r1, r2)
    if sig == solid.sig and solid.complete == true then return solid.count end
    local plan = PlanSolid(c1, c2, r1, r2)
    local rows = tonumber(Grid.rows) or 0
    local cell = tonumber(Grid.cellSize) or 0
    local ox, oy = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0
    if rows < 1 or cell <= 0 then return nil end
    local desired = {}
    local covered = {}
    local cells = 0
    local i
    for i = 1, #plan do
        local q = plan[i]
        local original, depthTag = q.key:match("^(.-)#(%d+)$")
        local depth = tonumber(depthTag) or 0
        if original == nil then original = q.key end
        local size = q.s or q.w
        local sprite = SolidSprite(original, size)
        if sprite ~= nil then
            local key = original .. "#" .. tostring(depth) .. "|" .. q.x .. "," .. q.y .. "," .. size .. "," .. size
            desired[key] = { sprite = sprite, q = q, depth = depth, col = q.x, row = q.y, size = size }
            if MCFBlocks.DebugActive == true then solid.frameWork = solid.frameWork + size * size end
            cells = cells + size * size
            local x, y
            for x = q.x, q.x + size - 1 do
                for y = q.y, q.y + size - 1 do
                    covered[x * rows + y] = true
                end
            end
        end
    end
    solid.active = true
    solid.covered = covered
    solid.cells = cells
    local key
-- 收回不再需要的旧控件
    for key in pairs(solid.live) do
        if desired[key] == nil then Release(key) end
    end
-- 新建 / 挪动缺少的控件
    local complete = true
    for key, want in pairs(desired) do
        if solid.live[key] == nil then
            local q = want.q
            local k = BatchK(q.x, q.y, want.depth)
            local rec = Acquire(want.sprite, ox + q.x * cell, oy + q.y * cell, q.w * cell, q.h * cell,
                q.x, q.y, want.depth, k)
            if rec ~= nil then
                solid.live[key] = rec
                solid.count = solid.count + 1
            else
                complete = false
            end
        end
    end
    if solid.count ~= solid.reported then AdjustCount(solid.count - solid.reported) end
    solid.complete = complete
    solid.sig = complete and sig or nil
    return solid.count
end
-- 收集当前实心合批控件名（Render.Clear 统一删除并挂复核表）
function B.CollectSolidNames()
    local names = {}
    local key
    for key in pairs(solid.live) do
        local rec = solid.live[key]
        if rec ~= nil and type(rec.name) == "string" then names[#names + 1] = rec.name end
    end
    local i
    for i = 1, #solid.pool do
        local rec = solid.pool[i]
        if rec ~= nil and rec.exists == true and type(rec.name) == "string" then names[#names + 1] = rec.name end
    end
    solid.live = {}
    solid.pool = {}
    solid.count, solid.reported, solid.covered = 0, 0, {}
    solid.cells, solid.frameWork = 0, 0
    solid.sig = nil
    solid.active, solid.complete = false, false
    return names
end
-- 矿洞背景平铺特效路径：3 个贴图族 × 2x2/3x3/4x4 方框，特效文件复用原贴图（拉伸绘制）
local function CaveFile(family, w, h)
    local rel = "effects/mcf_cave_tile_" .. tostring(family) .. "_" .. tostring(w) .. "x" .. tostring(h) .. ".lua"
    if type(MCF_SID) == "table" and type(MCF_SID.Join) == "function" then return MCF_SID.Join(rel) end
    return rel
end
-- 取消一个矿洞背景特效
local function CancelCave(id)
    if id ~= nil and type(CancelEffect) == "function" then MCF_Invoke(CancelEffect, id) end
end
-- 清空矿洞背景合批（取消在用与空闲池特效）
function B.ClearCave()
    local key
    for key in pairs(cave.live) do
        CancelCave(cave.live[key].id)
        cave.live[key] = nil
    end
    local bucket, ids
    for bucket, ids in pairs(cave.pool) do
        local i
        for i = 1, #ids do CancelCave(ids[i]) end
        cave.pool[bucket] = nil
    end
    cave.count = 0
    cave.sig = nil
    cave.retry = 0
    local CG = MCFBlocks.CaveBg
    if CG ~= nil then CG.count = 0 end
    return true
end
-- 矿洞背景合批显示帧：同贴图族相邻洞穴背景按幂次矩形合并成单个平铺特效
function B.FrameCave(c1, c2, r1, r2)
    local CG = MCFBlocks.CaveBg
    local RK = MCFBlocks.Rock
    if not B.CaveEnabled() then
        if cave.count > 0 or next(cave.pool) ~= nil then B.ClearCave() end
        return nil
    end
    if CG == nil or CG.enabled ~= true or RK == nil or RK.on ~= true or R.enabled ~= true or not Grid.IsReady() then
        if cave.count > 0 or next(cave.pool) ~= nil then B.ClearCave() end
        return 0
    end
    RK.Sync()
    local margin = tonumber(CG.MARGIN) or 2
    local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0
    if cols < 1 or rows < 1 then return 0 end
    local vc1, vc2 = math.max(0, c1 - margin), math.min(cols - 1, c2 + margin)
    local vr1, vr2 = math.max(0, r1 - margin), math.min(rows - 1, r2 + margin)
    if vc2 < vc1 or vr2 < vr1 then
        if cave.count > 0 then B.ClearCave() end
        return 0
    end
    local sig = vc1 .. "," .. vc2 .. "," .. vr1 .. "," .. vr2 .. "|" .. tostring(Store.rev)
        .. "|" .. tostring(RK.version) .. "|" .. tostring(RK.cells) .. "|" .. tostring(RK.ready)
        .. "|" .. tostring(R.defsSig)
    if sig == cave.sig then return cave.count end
    local function KeyAt(col, row)
        local t = Store.At(col, row)
        if t ~= 0 and (type(R.opaque) ~= "table" or R.opaque[t] ~= false)
            and (type(R.liquid) ~= "table" or R.liquid[t] == nil) then return nil end
        return RK.Family(col, row)
    end
    local plan = MCFBlocks.TilePlan.Build(vc1, vc2, vr1, vr2, KeyAt)
    local desired = {}
    local i
    for i = 1, #plan do
        local q = plan[i]
        if q.key ~= nil then desired[q.key .. "|" .. q.x .. "," .. q.y .. "," .. q.w .. "," .. q.h] = q end
    end
    local key, c
    for key in pairs(cave.live) do
        if desired[key] == nil then
            c = cave.live[key]
            cave.live[key] = nil
            cave.count = cave.count - 1
            local bucket = c.family .. "_" .. c.w .. "x" .. c.h
            local ids = cave.pool[bucket]
            if ids == nil then
                ids = {}
                cave.pool[bucket] = ids
            end
            ids[#ids + 1] = c.id
        end
    end
    local cell = tonumber(Grid.cellSize) or 0
    local ox, oy = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0
    local maxEffects = tonumber(CG.MAX_EFFECTS) or 6000
    local failed = false
    local q
    for key, q2 in pairs(desired) do
        q = q2
        if cave.live[key] == nil then
            local cx, cy = ox + (q.x + q.w * 0.5) * cell, oy + (q.y + q.h * 0.5) * cell
            local bucket = q.key .. "_" .. q.w .. "x" .. q.h
            local ids = cave.pool[bucket]
            local id = nil
            while ids ~= nil and #ids > 0 and id == nil do
                local candidate = ids[#ids]
                ids[#ids] = nil
                if type(SetEffectPosition) == "function" then
                    local ok, found = MCF_Invoke(SetEffectPosition, candidate, { x = cx, y = cy, z = 0 })
                    if ok and found == true then
                        id = candidate
                        cave.moved = cave.moved + 1
                    end
                else
                    id = candidate
                end
            end
            if id == nil and cave.count < maxEffects then
                local ok, made = MCF_Invoke(SpawnEffectEx, CaveFile(q.key, q.w, q.h), { x = cx, y = cy, z = 0 }, { x = 0, y = 1, z = 0 })
                if ok and made ~= nil and made ~= 0 then
                    id = made
                    cave.spawned = cave.spawned + 1
                else
                    failed = true
                end
            elseif id == nil then
                failed = true
            end
            if id ~= nil then
                cave.live[key] = { id = id, family = q.key, w = q.w, h = q.h, x = cx, y = cy }
                cave.count = cave.count + 1
            end
        end
    end
    CG.count = cave.count
    cave.sig = sig
    if failed then
        cave.sig = nil
        cave.retry = tonumber(CG.RETRY_FRAMES) or 30
    end
    return cave.count
end
-- 真实 db 批量精灵注册完成后由模块 Load 显式开启
function B.Activate()
    local c = Config()
    if type(c) == "table" then c.Registered = true end
end
-- 统计矿洞背景特效池内待复用数量与桶数（只读）
function B.CavePoolStats()
    local total, buckets = 0, 0
    local bucket, list
    for bucket, list in pairs(cave.pool) do
        if type(list) == "table" and #list > 0 then
            total = total + #list
            buckets = buckets + 1
        end
    end
    return total, buckets, cave.count or 0, cave.spawned or 0, cave.moved or 0
end
-- 返回实心合批控件池上限（只读）
function B.SolidPoolCap()
    local c = Config()
    if type(c) ~= "table" then return 0 end
    return math.max(0, tonumber(c.PoolMax) or 0)
end
return B