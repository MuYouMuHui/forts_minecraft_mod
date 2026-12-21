-- modules/blocks/scripts/rock.lua —— 主世界生成岩层的列数据
-- 从镜像方块的岩层标记（石头 / 深板岩 / 泥土，随地形快照持久化）算出每一列的岩层顶格、深板岩顶格与泥土顶格：
-- 岩层顶格往下的所有格子属于"矿洞范围"（岩石背景 + 矿洞黑暗度），按离岩层顶的距离分深度档。
-- 顶格只上不下：挖掉顶格不会让岩层范围缩小（挖开的洞仍在岩层里，背景照画）。
-- 生成期岩层快照（RK.base）：框架在自然结构挖空之前录下的原始地层顶格，镜像里被挖空 / 替换掉的格子由它兜底。
MCFBlocks = MCFBlocks or {}
local Grid = MCFBlocks.Grid
local Store = MCFBlocks.Store
local RK = {}
MCFBlocks.Rock = RK
RK.on = false            -- 当前镜像是否主世界（岩层背景只在主世界生效）
RK.overworldSet = false  -- 是否已经拿到过主世界标记
RK.ready = false         -- 列数据是否已按当前镜像算出
RK.sign = 1              -- 行号增大的方向是不是"下"（与 Render.downSign 同义）
RK.cells = 5             -- 天光延伸格数：岩层内第 1..cells 格各成一档，更深合并成一档
RK.top = {}              -- 列号 -> 岩层顶格行号（nil = 该列没有岩层）
RK.deep = {}             -- 列号 -> 深板岩层顶格行号（nil = 该列没有深板岩）
RK.dirt = {}             -- 列号 -> 泥土层顶格行号（nil = 该列没有泥土）
RK.base = { top = {}, deep = {}, dirt = {} } -- 生成期岩层快照：列号 -> 自然结构挖空前的原始顶格行号
RK.seenColRev = {}      -- 上次扫描时每列的方块修订号（未变列直接跳过）
RK.rev = nil             -- 上次计算时的方块数据修订号
RK.version = 0           -- 岩层数据版本号：变化时夜幕几何与岩石背景要重算
-- 取更靠天空一侧的行号（行号增大 = 下的地图取小值，反之取大值）
local function CloserToSky(a, b)
    if a == nil then return b end
    if b == nil then return a end
    if RK.sign >= 0 then
        if a < b then return a end
        return b
    end
    if a > b then return a end
    return b
end
-- 把框架下发的 "col,row;col,row;" 岩层快照文本解析进 out（列号 -> 行号）
local function ParseStrata(text, out)
    if type(text) ~= "string" or text == "" then return end
    local col, row -- 当前解析出的列号 / 行号
    for c, r in string.gmatch(text, "(%d+),(%d+);") do
        col, row = tonumber(c), tonumber(r)
        if col ~= nil and row ~= nil then out[col] = row end
    end
end
-- 记录生成期岩层快照（自然结构挖空之前录下的原始地层）：矿洞背景 / 深度档按它兜底，挖空后顶格不消失
function RK.SetStrata(rockText, deepText, dirtText)
    local base = { top = {}, deep = {}, dirt = {} }
    ParseStrata(rockText, base.top)
    ParseStrata(deepText, base.deep)
    ParseStrata(dirtText, base.dirt)
    RK.base = base
    RK.ready = false
    RK.rev = nil
    RK.seenColRev = {}
    RK.version = RK.version + 1
end
-- 设定当前镜像是否主世界；变化时清空列数据（生成期快照保留，换维度时由 SetStrata 整份替换）
function RK.SetOverworld(flag)
    local want = (flag == true)
    if RK.on == want and RK.overworldSet == true then return false end
    RK.overworldSet = true
    RK.on = want
    RK.Reset()
    return true
end
-- 换图 / 换维度：列数据整份作废
function RK.Reset()
    RK.top = {}
    RK.deep = {}
    RK.dirt = {}
    RK.seenColRev = {}
    RK.ready = false
    RK.rev = nil
    RK.version = RK.version + 1
end
-- 行号增大的方向（布局 skyStep 推出，和 Render.SetDownSign 同一个值）
function RK.SetDownSign(sign)
    local s = (tonumber(sign) == -1) and -1 or 1
    if s == RK.sign then return false end
    RK.sign = s
    RK.Reset()
    return true
end
-- 天光延伸格数（夜幕状态下发）：变化时深度档划分改变
function RK.SetCells(cells)
    local n = math.floor(tonumber(cells) or 5)
    if n < 0 then n = 0 elseif n > 64 then n = 64 end
    if n == RK.cells then return false end
    RK.cells = n
    RK.version = RK.version + 1
    return true
end
-- 按镜像重算每列岩层顶 / 深板岩顶。只在主世界且方块数据变了才有事做，返回是否重算
function RK.Sync()
    if RK.on ~= true then return false end
    local rev = Store.rev
    if RK.ready and rev == RK.rev then return false end
    RK.rev = rev
    local fullScan = (RK.ready ~= true) -- 未就绪时整图重扫
    local cols = tonumber(Grid.columns) or 0
    local rows = tonumber(Grid.rows) or 0
    local stride = Store.stride
    local layers = Store.layer
    local snap = RK.base -- 生成期岩层快照（自然结构挖空之前录下的原始顶格）
    local startRow, step = 0, 1 -- 从天空一侧往下的扫描起点与步长
    if RK.sign < 0 then startRow, step = rows - 1, -1 end
    local col, row, top, deep, dirt -- 当前列 / 行 / 岩层顶 / 深板岩顶 / 泥土顶
    local colRev = (type(Store) == "table") and Store.colRev or nil -- 每列修订号（增量扫描用）
    if RK.seenColRev == nil then RK.seenColRev = {} end
    for col = 0, cols - 1 do
        local needScan = true -- 本列是否需要重扫
        if colRev ~= nil and fullScan ~= true then
            local cr = colRev[col] or 0 -- 本列当前修订号
            if RK.seenColRev[col] == cr then needScan = false end
            RK.seenColRev[col] = cr
        elseif colRev ~= nil then
            RK.seenColRev[col] = colRev[col] or 0
        end
        if needScan then
            local rowBase = col * stride
            top, deep, dirt = nil, nil, nil
            row = startRow
            while row >= 0 and row < rows do
                local layer = layers[rowBase + row + 1]
                if layer ~= nil then
                    if dirt == nil and layer == "dirt" then dirt = row end
                    if top == nil and (layer == "stone" or layer == "deepslate") then top = row end
                    if deep == nil and layer == "deepslate" then deep = row end
                    if top ~= nil and deep ~= nil then break end
                end
                row = row + step
            end
-- 快照兜底：镜像里被自然结构挖空 / 替换掉的格子没有标记，顶格仍按快照算
            if snap ~= nil then
                top = CloserToSky(top, snap.top[col])
                deep = CloserToSky(deep, snap.deep[col])
                dirt = CloserToSky(dirt, snap.dirt[col])
            end
            RK.top[col] = CloserToSky(RK.top[col], top)
            RK.deep[col] = CloserToSky(RK.deep[col], deep)
            RK.dirt[col] = CloserToSky(RK.dirt[col], dirt)
        end
    end
    RK.ready = true
    RK.version = RK.version + 1
    return true
end
-- 某格的深度档：0 = 岩层范围之外；1..cells = 岩层内第几格；cells + 1 = 更深
function RK.DepthClass(col, row)
    if RK.ready ~= true then return 0 end
    local top = RK.top[col]
    if top == nil then return 0 end
    local depth = (row - top) * RK.sign + 1
    if depth <= 0 then return 0 end
    if depth > RK.cells then depth = RK.cells + 1 end
    return depth
end
-- 某格的背景贴图族：岩层内 "stone" / "deep"（深板岩顶格起为 deep）；
-- 岩层顶以上、泥土顶以下为 "dirt"；其余返回 nil
function RK.Family(col, row)
    if RK.ready ~= true then return nil end
    if RK.DepthClass(col, row) > 0 then
        local deep = RK.deep[col]
        if deep ~= nil and (row - deep) * RK.sign >= 0 then return "deep" end
        return "stone"
    end
    local dirt = RK.dirt[col]
    if dirt ~= nil and (row - dirt) * RK.sign >= 0 then return "dirt" end
    return nil
end
