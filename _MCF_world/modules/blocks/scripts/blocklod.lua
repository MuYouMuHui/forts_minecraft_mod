-- modules/blocks/scripts/blocklod.lua —— 缩放 LOD 粗块方块层（把多格合并成一个代表方块控件）
MCFBlocks = MCFBlocks or {}
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local Store = MCFBlocks.Store
local R = MCFBlocks.Render
local RK = MCFBlocks.Rock
local BL = {}
MCFBlocks.BlockLod = BL
BL.PREFIX = "mcfblod_" -- 粗块方块控件名前缀
BL.z = -211            -- 世界层深度：在逐格方块(-210)前、黑幕(-215)后
BL.anchor = 0          -- 控件锚点（左下角）
if type(ANCHOR_TOP_LEFT) == "number" then BL.anchor = ANCHOR_TOP_LEFT end
BL.gen = 0             -- 控件名代次
BL.seq = 0             -- 本代次控件序号
BL.live = {}           -- 粗块键 -> 当前在屏控件记录
BL.pool = {}           -- 隐藏备用控件池
BL.count = 0           -- 当前在屏粗块控件数
BL.active = false      -- 当前是否处于粗块方块模式
BL.cache = nil         -- 粗块缓存 { stride, chunks = { 键 -> 选择结果或 false } }
BL.specialSig = nil    -- 关键方块表对应的定义签名
BL.specialTypes = {}   -- 方块类型 -> 是否关键方块（矿石/液体/光源/特殊设施）
BL.watch = nil         -- Store 增量事件游标
BL.rangeKey = nil      -- 上次完整处理的视野 / stride 签名
BL.pending = false     -- 是否有未铺完的粗块（预算未用完）
BL.needSync = true     -- 是否需要重新对账视野内粗块
-- 在控制帧内执行引擎调用
local function WithFrame(fn)
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(R ~= nil and tonumber(R.controlFrame) or 1, fn)
    else
        fn()
    end
end
-- 建立/复用粗块控件：世界坐标与边长按最终值创建，藏在视野内的控件池优先复用
local function Name()
    BL.seq = BL.seq + 1
    return BL.PREFIX .. tostring(BL.gen) .. "_" .. tostring(BL.seq)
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
-- 建一个粗块控件；同名残影还在时先删后建
local function AddRec(name, sprite, x, y, w, h)
    local created = false
    WithFrame(function()
        if type(AddSpriteControl) ~= "function" then return end
        local ok, made = MCF_Invoke(AddSpriteControl, "", name, sprite, BL.anchor,
            { x = w, y = h, z = 0 }, { x = x, y = y, z = BL.z }, true)
        if ok and made ~= false then created = true end
        if not created and type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
            ok, made = MCF_Invoke(AddSpriteControl, "", name, sprite, BL.anchor,
                { x = w, y = h, z = 0 }, { x = x, y = y, z = BL.z }, true)
            if ok and made ~= false then created = true end
        end
    end)
    if not created then return nil end
    return { name = name, exists = true, shown = true, x = x, y = y, z = BL.z, w = w, h = h, sprite = sprite }
end
-- 显示 / 隐藏一个粗块控件
local function SetShown(rec, shown)
    if rec == nil or rec.exists ~= true then return end
    if rec.shown == shown then return end
    WithFrame(function()
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", rec.name, shown == true)
        end
    end)
    rec.shown = shown == true
end
-- 删除一个粗块控件（引擎没删掉也保持隐藏，不叠画）
local function DeleteRec(rec)
    if rec == nil or rec.exists ~= true then return end
    WithFrame(function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", rec.name)
        end
    end)
    rec.exists = false
    rec.shown = false
end
-- 取一个可显示在指定格子 / 尺寸 / 贴图的粗块控件（优先复用隐藏池）
local function Acquire(sprite, x, y, w, h)
    local rec = nil
    while #BL.pool > 0 and rec == nil do
        local cand = BL.pool[#BL.pool]
        BL.pool[#BL.pool] = nil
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
        rec = AddRec(Name(), sprite, x, y, w, h)
        if rec == nil then return nil end
        return rec
    end
    if rec.x ~= x or rec.y ~= y or rec.z ~= BL.z then
        WithFrame(function()
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", rec.name, { x = x, y = y, z = BL.z })
            end
        end)
        rec.x, rec.y, rec.z = x, y, BL.z
    end
    if rec.w ~= w or rec.h ~= h then
        WithFrame(function()
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", rec.name, { x = w, y = h })
            end
        end)
        rec.w, rec.h = w, h
    end
    SetShown(rec, true)
    return rec
end
-- 把一个在屏粗块控件收回隐藏池
local function Release(key)
    local rec = BL.live[key]
    if rec == nil then return end
    BL.live[key] = nil
    BL.count = BL.count - 1
    if rec.exists ~= true then return end
    SetShown(rec, false)
    if #BL.pool < 4096 then
        BL.pool[#BL.pool + 1] = rec
    else
        DeleteRec(rec)
    end
end
-- 收回当前全部在屏粗块控件（切 stride / 换图 / 关闭 LOD）
local function ReleaseAll()
    local key
    for key in pairs(BL.live) do
        Release(key)
    end
end
-- 清空全部粗块控件（换图 / 换维度 / Render.Clear）
function BL.Clear()
    local key, rec
    for key in pairs(BL.live) do
        rec = BL.live[key]
        BL.live[key] = nil
        if rec ~= nil and rec.exists == true then DeleteRec(rec) end
    end
    local i
    for i = 1, #BL.pool do
        rec = BL.pool[i]
        if rec ~= nil and rec.exists == true then DeleteRec(rec) end
    end
    BL.pool = {}
    BL.gen = BL.gen + 1
    BL.seq = 0
    BL.count = 0
    BL.cache = nil
    BL.active = false
end
-- 根据当前方块定义刷新"关键方块"表（矿石/液体/光源/特殊设施）
local function RefreshSpecial()
    local sig = (type(R) == "table" and type(R.defsSig) == "string") and R.defsSig or ""
    if BL.specialSig == sig and BL.specialTypes ~= nil then return false end
    BL.specialSig = sig
    local sp = {}
    local C = MCFBlocks.ZoomLod ~= nil and MCFBlocks.ZoomLod.Config or {}
    local names = (type(C.SpecialBlockNames) == "table") and C.SpecialBlockNames or {}
    local LG = MCFBlocks.LightGrid
    local sources = (type(LG) == "table" and type(LG.BL) == "table" and type(LG.BL.sources) == "table") and LG.BL.sources or {}
    if type(R) == "table" and type(R.name) == "table" then
        local id, nm
        for id, nm in pairs(R.name) do
            if names[nm] == true or (type(R.ore) == "table" and R.ore[id] == true)
                or (type(R.liquid) == "table" and R.liquid[id] ~= nil)
                or (type(R.anim) == "table" and R.anim[id] ~= nil)
                or (tonumber(sources[nm]) or 0) > 0 then
                sp[id] = true
            end
        end
    end
    BL.specialTypes = sp
    if BL.cache ~= nil then BL.cache.chunks = {} end
    return true
end
-- 作废与格子范围相交的粗块缓存项
local function InvalidateRange(col1, row1, col2, row2)
    local cache = BL.cache
    if cache == nil or cache.chunks == nil then return false end
    local stride = tonumber(cache.stride) or 1
    if stride < 1 then stride = 1 end
    local tx1, tx2 = math.floor(col1 / stride), math.floor(col2 / stride)
    local ty1, ty2 = math.floor(row1 / stride), math.floor(row2 / stride)
    local changed = false -- 是否有需要重扫的粗块
    local ty, tx
    for ty = ty1, ty2 do
        for tx = tx1, tx2 do
            local key = tx .. ":" .. ty
            if cache.chunks[key] ~= nil or BL.live[key] ~= nil then changed = true end
            cache.chunks[key] = nil
            if BL.live[key] ~= nil then Release(key) end
        end
    end
    if changed then BL.needSync = true end
    return changed
end
-- 消化 Store 增量事件，只作废受影响粗块
local function DrainStore()
    if BL.watch == nil then
        if type(Store) == "table" and type(Store.Watch) == "function" then
            if MCFBlocks.blockLodWatch == nil then MCFBlocks.blockLodWatch = Store.Watch() end
            BL.watch = MCFBlocks.blockLodWatch
        end
        if BL.watch == nil then return false end
    end
    if type(Store) ~= "table" or type(Store.Drain) ~= "function" then return false end
    local evs = Store.Drain(BL.watch)
    if evs == nil then
        BL.cache = nil
        BL.needSync = true
        return true
    end
    local changed = false -- 是否有受影响粗块
    local i
    for i = 1, #evs do
        local ev = evs[i]
        local col, row = tonumber(ev.col), tonumber(ev.row)
        if col ~= nil and row ~= nil then
            local count = tonumber(ev.count) or 1
            if InvalidateRange(col, row, col, row + count - 1) then changed = true end
        end
    end
    return changed
end
-- 扫描一个粗块，挑代表方块：优先关键方块（矿石/液体/光源/设施），否则取最靠天空的方块，
-- 全空但位于岩层内时用岩石贴图填充，避免缩放全览时露出空洞
local function BuildChunk(tx, ty, stride)
    local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0
    local cell = tonumber(Grid.cellSize) or 0
    if cols < 1 or rows < 1 or cell <= 0 or type(Store) ~= "table" or type(Store.At) ~= "function" then
        return false
    end
    local c0, r0 = tx * stride, ty * stride
    local c1, r1 = c0 + stride - 1, r0 + stride - 1
    if c1 < 0 or r1 < 0 or c0 > cols - 1 or r0 > rows - 1 then return false end
    if c0 < 0 then c0 = 0 end
    if r0 < 0 then r0 = 0 end
    if c1 > cols - 1 then c1 = cols - 1 end
    if r1 > rows - 1 then r1 = rows - 1 end
    local down = (type(R) == "table" and tonumber(R.downSign)) or 1
    local sp = BL.specialTypes or {}
    local bestSp, bestCnt = nil, 0 -- 出现最多的关键方块
    local topType, topRow = nil, nil -- 最靠天空的方块
    local rockSprite = nil -- 空岩层块的填充贴图
    local counts = nil -- 关键方块计数（仅遇关键方块时建表）
    local col, row
    for col = c0, c1 do
        for row = r0, r1 do
            local bt = Store.At(col, row)
            if bt ~= 0 then
                if sp[bt] == true then
                    if counts == nil then counts = {} end
                    local cnt = (counts[bt] or 0) + 1
                    counts[bt] = cnt
                    if cnt > bestCnt or (cnt == bestCnt and (bestSp == nil or bt < bestSp)) then
                        bestSp, bestCnt = bt, cnt
                    end
                end
                if topType == nil or (down >= 0 and row < topRow) or (down < 0 and row > topRow) then
                    topType, topRow = bt, row
                end
            elseif rockSprite == nil and RK ~= nil and RK.ready == true and type(RK.Family) == "function" then
                local fam = RK.Family(col, row)
                if fam ~= nil then
                    rockSprite = (fam == "deep" and R.rockDeep) or R.rockStone or R.rockDeep
                end
            end
        end
    end
    local bt = topType
    if bestSp ~= nil then bt = bestSp end
    local sprite = nil
    if bt ~= nil and type(R) == "table" and type(R.defs) == "table" then sprite = R.defs[bt] end
    if sprite == nil and topType ~= nil and type(R) == "table" and type(R.defs) == "table" then
        sprite = R.defs[topType]
    end
    if sprite == nil then sprite = rockSprite end
    if sprite == nil then return false end
    return { sprite = sprite, type = bt or 0 }
end
-- 非粗块模式：分帧隐藏残留粗块控件
local function HideInactiveStep()
    if BL.count <= 0 and next(BL.live) == nil then return 0 end
    local C = MCFBlocks.ZoomLod ~= nil and MCFBlocks.ZoomLod.Config or {}
    local budget = math.floor(tonumber(C.ControlHidePerFrame) or 400)
    local hidden = 0
    local key
    for key in pairs(BL.live) do
        if hidden >= budget then break end
        Release(key)
        hidden = hidden + 1
    end
    return hidden
end
-- 每显示帧调用：按缩放 LOD 档位维护粗块方块层
function BL.Frame(colFrom, colTo, rowFrom, rowTo, stride)
    local ZL = MCFBlocks.ZoomLod
    local on = (ZL ~= nil and ZL.blockLodOn == true and tonumber(stride) ~= nil and stride > 1)
    if not on then
        BL.active = false
        BL.rangeKey = nil
        BL.pending = false
        BL.needSync = true
        return HideInactiveStep()
    end
    if BL.active ~= true then
        BL.active = true
        BL.needSync = true
    end
    local cell = tonumber(Grid.cellSize) or 0
    if cell <= 0 then return 0 end
    local specialChanged = RefreshSpecial()
    local storeChanged = DrainStore()
    if BL.cache == nil or BL.cache.stride ~= stride or specialChanged then
        ReleaseAll()
        BL.cache = { stride = stride, chunks = {} }
        BL.needSync = true
    end
    local rangeKey = tostring(colFrom) .. ":" .. tostring(colTo) .. ":" .. tostring(rowFrom) .. ":"
        .. tostring(rowTo) .. ":" .. tostring(stride)
    if BL.rangeKey == rangeKey and BL.pending ~= true and storeChanged ~= true then
        return BL.count
    end
    local cache = BL.cache
    local ox, oy = tonumber(Grid.originX) or 0, tonumber(Grid.originY) or 0
    local tx1, tx2 = math.floor(colFrom / stride), math.floor(colTo / stride)
    local ty1, ty2 = math.floor(rowFrom / stride), math.floor(rowTo / stride)
    local key, rec
-- 先收回离开视野的粗块（用记录里的 tx/ty，避免每帧解析字符串）
    for key in pairs(BL.live) do
        rec = BL.live[key]
        local tx, ty = nil, nil
        if rec ~= nil then tx, ty = rec.tx, rec.ty end
        if tx == nil or tx < tx1 or tx > tx2 or ty < ty1 or ty > ty2 then
            Release(key)
        end
    end
    local C = ZL.Config or {}
    local budget = math.floor(tonumber(C.ChunkBuildsPerFrame) or 64)
    local size = stride * cell
    local tx, ty
    local stopped = false -- 本帧预算用完，下一帧继续
    for ty = ty1, ty2 do
        for tx = tx1, tx2 do
            key = tx .. ":" .. ty
            if BL.live[key] == nil then
                local entry = cache.chunks[key]
                if entry == nil then
                    if budget <= 0 then
                        stopped = true
                        break
                    end
                    budget = budget - 1
                    entry = BuildChunk(tx, ty, stride)
                    cache.chunks[key] = entry
                end
                if entry ~= false and entry ~= nil then
                    rec = Acquire(entry.sprite, ox + tx * size, oy + ty * size, size, size)
                    if rec ~= nil then
                        rec.tx, rec.ty = tx, ty
                        BL.live[key] = rec
                        BL.count = BL.count + 1
                    end
                end
            end
        end
        if stopped then break end
    end
    BL.pending = stopped
    if not stopped then
        BL.rangeKey = rangeKey
        BL.needSync = false
    end
    return BL.count
end
-- Render.Clear 时一并清掉粗块控件
if type(R) == "table" and type(R.Clear) == "function" then
    local baseClear = R.Clear
    function R.Clear()
        baseClear()
        BL.Clear()
    end
elseif type(R) == "table" then
    function R.Clear()
        BL.Clear()
    end
end
return BL
