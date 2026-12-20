-- modules/blocks/scripts/rock.lua —— 主世界生成岩层的列数据
-- 从镜像方块的岩层标记（石头 / 深板岩，随地形快照持久化）算出每一列的岩层顶格与深板岩顶格：
-- 岩层顶格往下的所有格子属于"矿洞范围"（岩石背景 + 矿洞黑暗度），按离岩层顶的距离分深度档。
-- 顶格只上不下：挖掉顶格不会让岩层范围缩小（挖开的洞仍在岩层里，背景照画）。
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
-- 设定当前镜像是否主世界；变化时清空列数据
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
    local cols = tonumber(Grid.columns) or 0
    local rows = tonumber(Grid.rows) or 0
    local stride = Store.stride
    local layers = Store.layer
    local startRow, step = 0, 1 -- 从天空一侧往下的扫描起点与步长
    if RK.sign < 0 then startRow, step = rows - 1, -1 end
    local col, row, top, deep -- 当前列 / 行 / 岩层顶 / 深板岩顶
    for col = 0, cols - 1 do
        local base = col * stride
        top, deep = nil, nil
        row = startRow
        while row >= 0 and row < rows do
            local layer = layers[base + row + 1]
            if layer ~= nil then
                if top == nil and (layer == "stone" or layer == "deepslate") then top = row end
                if deep == nil and layer == "deepslate" then deep = row end
                if top ~= nil and deep ~= nil then break end
            end
            row = row + step
        end
        RK.top[col] = CloserToSky(RK.top[col], top)
        RK.deep[col] = CloserToSky(RK.deep[col], deep)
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
-- 某格的岩石背景贴图族："stone" / "deep"（深板岩顶格起为 deep）；岩层范围之外返回 nil
function RK.Family(col, row)
    if RK.DepthClass(col, row) <= 0 then return nil end
    local deep = RK.deep[col]
    if deep ~= nil and (row - deep) * RK.sign >= 0 then return "deep" end
    return "stone"
end
