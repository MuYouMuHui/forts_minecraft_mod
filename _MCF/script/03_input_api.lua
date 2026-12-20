-- input_api：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.core_entry -- 本机模块上下文
-- 岩层白名单：cell[4] 只允许这两种值。
-- 群系模组在同一位上放的是"角色"（log / leaves），跨模组传过来必须先过滤，
-- 否则 "log" 会被当成岩层写进 Blocks.layer，导出时按未知岩层静默丢成 0。
local LAYER_OK = { stone = true, deepslate = true, dirt = true }
local function CleanLayer(layer)
    if type(layer) == "string" and LAYER_OK[layer] == true then return layer end
    return nil
end
function mcf_blocks_set(cells)
    if type(cells) ~= "table" then return { 0 } end
    local placed = 0
-- 运行期（开局生成完成之后）的批量放置需要广播给其他客户端；
-- 开局铺地形阶段各端各自生成，logPlacements=false，不广播。
    local changed = nil
    if Blocks.logPlacements == true then changed = {} end
    for i = 1, #cells do
        local cell = cells[i]
        if type(cell) == "table" then
            local col, row, blockType, layer = cell[1], cell[2], cell[3], cell[4]
            if col == nil then col = cell.col end
            if row == nil then row = cell.row end
            if blockType == nil then blockType = cell.type end
            if layer == nil then layer = cell.layer end
            layer = CleanLayer(layer)
            if col ~= nil and row ~= nil and blockType ~= nil
                and Blocks.Place(col, row, blockType, layer) then
                placed = placed + 1
                if changed ~= nil then
                    local def = Blocks.byId[blockType]
                    if def ~= nil and type(def.name) == "string" then
                        changed[#changed + 1] = { col, row, def.name }
                    end
                end
            end
        end
    end
    if changed ~= nil and #changed > 0 and Grid.BlockSync ~= nil
        and type(Grid.BlockSync.RecordBatch) == "function" then
        MCF_Invoke(Grid.BlockSync.RecordBatch, changed)
    end
    return { placed }
end
function mcf_blocks_remove(cells)
    if type(cells) ~= "table" then return { 0 } end
    local removed = 0
    local changed = nil
    if Blocks.logPlacements == true then changed = {} end
    for i = 1, #cells do
        local cell = cells[i]
        if type(cell) == "table" then
            local col = cell[1]
            local row = cell[2]
            if col == nil then col = cell.col end
            if row == nil then row = cell.row end
            if col ~= nil and row ~= nil and Blocks.Remove(col, row) then
                removed = removed + 1
                if changed ~= nil then changed[#changed + 1] = { col, row, "" } end
            end
        end
    end
    if changed ~= nil and #changed > 0 and Grid.BlockSync ~= nil
        and type(Grid.BlockSync.RecordBatch) == "function" then
        MCF_Invoke(Grid.BlockSync.RecordBatch, changed)
    end
    return { removed }
end
-- 静默批量移除：世界生成挖空专用，不掉落、不出音效，但照常记删除日志。
function mcf_blocks_remove_silent(cells)
    if type(cells) ~= "table" then return { 0 } end
    local shared = nil
    if type(Grid) == "table" and type(Grid.Actions) == "table" then
        shared = Grid.Actions.shared
        Grid.Actions.shared = true
    end
    local removed = 0
    for i = 1, #cells do
        local cell = cells[i]
        if type(cell) == "table" then
            local col = cell[1]
            local row = cell[2]
            if col == nil then col = cell.col end
            if row == nil then row = cell.row end
            if col ~= nil and row ~= nil and Blocks.Remove(col, row, true, "natural") then
                removed = removed + 1
            end
        end
    end
    if shared ~= nil then Grid.Actions.shared = shared end
    return { removed }
end
-- 批量读格子里的方块类型（0 = 空气）
-- cells = { { col, row }, ... }，返回等长数组 { 类型 id, ... }
-- 群系模组种树/种树苗前用它确认目标格是空的：一次调用读一整片，
-- 比每格一次 MCF_CallScript 省很多（跨模组调用一定是表序列化，能省就省）
function mcf_blocks_cells(cells)
    local out = {}
    if type(cells) ~= "table" then return out end
    for i = 1, #cells do
        local cell = cells[i]
        local col, row = 0, 0
        if type(cell) == "table" then
            col = tonumber(cell[1] or cell.col) or 0
            row = tonumber(cell[2] or cell.row) or 0
        end
        out[i] = tonumber(Blocks.At(col, row)) or 0
    end
    return out
end
-- 指定维度的批量读写（下界生长逻辑用）：用 Blocks.WithViewDim 临时切到目标
-- 维度，读写完立刻恢复。这样玩家在别的维度时也能安全地推进下界植被，
-- 不会把方块写到本机当前视角所在的维度里。
function mcf_blocks_surface_dim(dim, fromCol, count)
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        return mcf_blocks_surface(fromCol, count)
    end)
end
-- 指定维度的“站人地面”快照：从地图中间往下找第一块连续实心地面。
-- 与 surface_dim 的区别：surface_dim 取“最靠天空的非空气格”，下界有基岩天花板，
-- 会直接取到天花板；这里从中部出发，先退出实心区（若起点在岩体里），
-- 再向下找连续 minDepth 格实心的那一格 —— 也就是玩家真正能站的地面。
-- 返回 { { col, row, type }, ... }；找不到地面的列 row = -1。
function mcf_ground_rows_dim(dim, fromCol, count, minDepth)
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        local out = {}
        if Blocks.stride == nil or Blocks.stride < 1 then return out end
        local cols = Grid.Grid.columns or 0
        local rows = Grid.Grid.rows or 0
        if cols < 1 or rows < 5 then return out end
        local up = -1
        if type(Terrain) == "table" and type(Terrain.Sample) == "table" then
            local v = tonumber(Terrain.Sample.skyStep)
            if v == 1 or v == -1 then up = v end
        end
        local need = math.max(1, math.floor(tonumber(minDepth) or 3))
        local from = math.max(0, math.floor(tonumber(fromCol) or 0))
        local to = from + math.max(1, math.floor(tonumber(count) or 1)) - 1
        if to > cols - 1 then to = cols - 1 end
-- 起点放在硬顶里（1% 基岩 + 倒置岩层），先向下穿过硬顶、再穿过活动空间，
-- 落在活动空间与下方岩体的交界 —— 这一格就是玩家站的地面。
-- ★ 不能从地图中部起扫：地表最高可以到 22%（从天空侧量），中部可能已经
--   在岩体内部的噪声洞里，往下扫会取到洞底而不是地表。
        local startRow = math.floor(rows * 0.06)
        if startRow < 0 then startRow = 0 end
        if startRow > rows - 2 then startRow = rows - 2 end
        local col
        for col = from, to do
            local row = startRow
            local candidate = -1
            if up < 0 then
-- 天空在行号小的一头：向下（row 增大）穿过硬顶，再穿过空气，落到第一块实心
                while row < rows - 1 and Blocks.IsSolid(col, row) do row = row + 1 end
                while row < rows - 1 and not Blocks.IsSolid(col, row) do row = row + 1 end
                if Blocks.IsSolid(col, row) then candidate = row end
            else
                while row > 0 and Blocks.IsSolid(col, row) do row = row - 1 end
                while row > 0 and not Blocks.IsSolid(col, row) do row = row - 1 end
                if Blocks.IsSolid(col, row) then candidate = row end
            end
            if candidate >= 0 then
                local deep = true
                local k
                for k = 1, need do
                    local r = candidate - up * k
                    if r < 0 or r >= rows or not Blocks.IsSolid(col, r) then
                        deep = false
                        break
                    end
                end
                if not deep then candidate = -1 end
            end
            out[#out + 1] = {
                col = col,
                row = candidate,
                type = (candidate >= 0) and (tonumber(Blocks.At(col, candidate)) or 0) or 0,
            }
        end
        return out
    end)
end
function mcf_blocks_cells_dim(dim, cells)
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        return mcf_blocks_cells(cells)
    end)
end
function mcf_blocks_grow_dim(dim, cells)
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        if type(mcf_blocks_grow) ~= "function" then return { 0 } end
        return mcf_blocks_grow(cells)
    end)
end
-- 指定维度的批量放置 / 批量移除（群系模组的树苗、草皮、树叶用）。
-- 树/叶的记录带 world_index 之后，这些写入必须落在记录指定的维度，
-- 而不是玩家当前视角所在维度 —— 否则切到下界时主世界的树会长到下界、
-- 主世界树叶凋落会把下界同坐标的方块删掉。
-- 参数同样支持 (dim, cells) 两个位置参数或 { dim, cells } 打包表。
function mcf_blocks_set_dim(dim, cells)
    if type(dim) == "table" then
        local bag = dim
        dim = bag[1]
        if cells == nil then cells = bag[2] end
    end
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        if type(mcf_blocks_set) ~= "function" then return { 0 } end
        return mcf_blocks_set(cells)
    end)
end
-- 剩余方块预算：饥饿游戏上限 9000，超过就不再放新格。
-- 跨模组入口：群系结构 / 树苗在放置前先问，装不下就整座跳过，
-- 而不是被 Blocks.Place 的闸门截成半个结构。
-- 返回 { ok = 1, limit = 总数上限, used = 已用, room = 还能放几格 }
function mcf_blocks_budget(dim)
    local d = math.floor(tonumber(dim) or 0)
    local limit = 0
    if type(Blocks) == "table" and type(Blocks.BlockLimit) == "function" then
        limit = tonumber(Blocks.BlockLimit()) or 0
    end
    local used = 0
    if type(Blocks) == "table" and type(Blocks.TotalOf) == "function" then
        used = tonumber(Blocks.TotalOf(d)) or 0
    end
    local room = 0
    if limit > 0 then room = math.max(0, limit - used) end
    return { ok = 1, limit = limit, used = used, room = room }
end
function mcf_blocks_remove_broadcast_dim(dim, cells)
    if type(dim) == "table" then
        local bag = dim
        dim = bag[1]
        if cells == nil then cells = bag[2] end
    end
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        if type(mcf_blocks_remove_broadcast) ~= "function" then return { 0 } end
        return mcf_blocks_remove_broadcast(cells)
    end)
end
-- 指定维度的静默批量移除（自然结构挖空用）。
function mcf_blocks_remove_silent_dim(dim, cells)
    if type(dim) == "table" then
        local bag = dim
        dim = bag[1]
        if cells == nil then cells = bag[2] end
    end
    local d = math.floor(tonumber(dim) or 0)
    return Blocks.WithViewDim(d, function()
        if type(mcf_blocks_remove_silent) ~= "function" then return { 0 } end
        return mcf_blocks_remove_silent(cells)
    end)
end
-- 增量放置（群系模组加完方块后，方块模块来补画）：参数是（已处理到的序号, 维度）两个位置参数。
-- ★ 引擎把参数包成 fn(unpack(__arg))，模块传 { seq, dim } 时这里是两个值；
-- 只声明一个参数会让维度静默丢失（缺省取框架当前视图维度），
-- 别的维度的放置会被写进模块镜像 → 画面上半套旧维度、半套新维度。
function mcf_blocks_placed(seq, dim)
    if type(seq) == "table" then
        local bag = seq
        seq = bag[1]
        if dim == nil then dim = bag[2] end
        if seq == nil then seq = bag.seq end
        if dim == nil then dim = bag.dim end
    end
    return Grid.BlocksBridge.Placed({ seq = seq, dim = dim })
end
-- 地表快照（群系模组用）：每列最上面那块方块
-- 引擎会把参数 unpack 后当普通参数传进来，所以这里按两个参数收；
-- 兼容有人直接塞一张表。
function mcf_blocks_surface(fromCol, count)
    if type(fromCol) == "table" then
        return Grid.BlocksBridge.Surface(fromCol)
    end
    return Grid.BlocksBridge.Surface({ colFrom = fromCol, count = count })
end
-- 对外：给群系模组加一个新群系（转发给 _mcf_biomes）
-- spec 例如 { id = "oak", name = "Oak", ... }，字段由群系模组解释
function mcf_register_biome(spec)
    if type(spec) ~= "table" then return false end
    if Grid.BiomeBridge == nil then return false end
    return Grid.BiomeBridge.RegisterBiome(spec)
end
-- 日志总控开关（框架级）
-- true = 各模组输出调试级日志（MCFLog.Debug）
-- false = 只留 信息 / 警告 / 错误（默认）
-- 状态存在本环境全局 mcfDebugLogOn，并通过 MCF_LogDebug 事件广播给所有
-- 子模组；每次 Load 都会重新广播一次，晚载入 / 重进的模组也能对齐。
mcfDebugLogOn = mcfDebugLogOn == true
__MCF_SCOPE.DEBUG_LOG_TARGETS = {
    MCF_Target("_mcf_world"),
    MCF_Target("_mcf_actors"),
}
function __MCF_SCOPE.McfApplyDebugLog(on)
    local flag = (on == true or on == 1 or on == "1" or on == "on" or on == "true")
    mcfDebugLogOn = flag
    local D = _G and _G.data
    if type(D) == "table" then D.mcfDebugLog = flag end
    if MCFLog ~= nil and type(MCFLog.SetDebug) == "function" then
        MCF_Invoke(MCFLog.SetDebug, flag)
    end
    local payload = flag and "1" or "0"
    if type(SendScriptEvent) == "function" then
        for i = 1, #__MCF_SCOPE.DEBUG_LOG_TARGETS do
            MCF_Invoke(SendScriptEvent, "MCF_LogDebug", string.format("%q", payload),
                __MCF_SCOPE.DEBUG_LOG_TARGETS[i], true)
        end
    end
    return flag
end
__MCF_SCOPE.McfApplyDebugLog = __MCF_SCOPE.McfApplyDebugLog
-- 框架对外接口：设置 / 读取 / 翻转 调试日志总开关
function mcf_api_SetDebugLog(on)
    local flag = __MCF_SCOPE.McfApplyDebugLog(on)
    if MCFLog ~= nil and type(MCFLog.Info) == "function" then
        MCF_Invoke(MCFLog.Info, "Core", "debug log " .. (flag and "ON" or "OFF"))
    end
    return flag
end
function mcf_api_GetDebugLog()
    return mcfDebugLogOn == true
end
function mcf_api_ToggleDebugLog()
    return mcf_api_SetDebugLog(mcfDebugLogOn ~= true)
end
__MCF_SCOPE.SID.Load("scripts/block_predict.lua")  -- 方块放置本地预测登记表（先于 actions_sync 加载）
__MCF_SCOPE.SID.Load("scripts/actions_sync.lua")  -- 注册方块请求与共同落地入口
__MCF_SCOPE.SID.Load("scripts/player/spawn_clear.lua")  -- 玩家出生落点清岩浆
__MCF_SCOPE.SID.Load("scripts/generation_sync.lua")  -- 注册分阶段生成存档和重连恢复
__MCF_SCOPE.SID.Load("modules/integration.lua")
