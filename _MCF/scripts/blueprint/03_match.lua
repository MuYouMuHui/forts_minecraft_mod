-- blueprint/03_match.lua —— 图案检测、格子写入与编辑记账
local function BlockNameAt(col, row)
    local blockType = Blocks.At(col, row)
    if blockType == nil or blockType == 0 then return "" end
    local def = Blocks.byId[blockType]
    return def ~= nil and def.name or ""
end
Blueprint.BlockNameAt = BlockNameAt
-- 图案是否在当前世界成立：只校验调色板格（如 10 格黑曜石）。
-- fill / air 格允许是任意方块：成形时 fill 格会被清空并放上传送门方块。
function Blueprint.Test(def, baseCol, baseRow)
    local grid = Grid.Grid
    if baseCol < 0 or baseRow < 0 then return false end
    if baseCol + def.width > grid.columns or baseRow + def.height > grid.rows then
        return false
    end
    local i
    for i = 1, #def.cells do
        local cell = def.cells[i]
        if cell.kind == "palette" then
            local name = BlockNameAt(baseCol + cell.dc, baseRow + cell.dr)
            if name ~= def.palette[cell.ch] then return false end
        end
    end
    return true
end
-- 方块改动记进 data.mcfBlockEdits（重进 / 中途加入靠它重放）。
-- ★ 成形 / 拆除的方块改动必须广播：此前只写本机 data，完全依赖"各端独立
-- 确定性重算"——任何一端漏掉一次激活（初始化 busy / 事件窗口 / 注册时序），
-- 填充方块与门户记录就永久分叉：其他客户端看不到这扇门，
-- PortalUse 全部 no_rec 拒绝（log.txt 可见成串 reject）。现在走
-- Sync.RecordEdit 进 MCF_BlockSet 事件流：各端自收 + 应用幂等
-- （同类型覆盖早退 / 移除落空按成功），发送端自己的 data 记账由自收补上，
-- 与玩家放置路径同一机制。dim 显式传入，不依赖当前视图。
function Blueprint.RecordEdit(dim, col, row, name)
    local sync = nil
    if type(Grid) == "table" then sync = Grid.BlockSync end
    if sync ~= nil and type(sync.RecordEdit) == "function"
        and sync.applying ~= true then
        return sync.RecordEdit(col, row, name, dim)
    end
    if sync and not sync.applying then return sync.Remember(dim, col, row, name) end
end
-- 解析调色板 / 填充方块 id；任一未注册就整体不可用（等待注册后重试）
function Blueprint.Resolve(def)
    local fillId = Blocks.IdOf(def.fillBlock)
    local missing = (fillId == 0)
    local paletteIds = {}
    local ch, name
    for ch, name in pairs(def.palette) do
        local id = Blocks.IdOf(name)
        paletteIds[ch] = id
        if id == 0 then missing = true end
    end
    return fillId, paletteIds, missing
end
-- 按图案写方块；clear = true 时先清空整个字符画覆盖的格子（配对门生成用）
-- ★ 清格步骤只给"气角"（clear 后不会再被重放的格）记账：palette / fill 格
-- 清掉后马上会写回最终方块，中间态的"删除"编辑广播回各端（含本端自收）
-- 时，每一格删除都触发一次 OnCellWrite —— 记录在、图案却缺一格，校验立刻
-- 失败拆记录，随后的"放置"编辑又把它建回来，两端互相 break/form 打成死循环
-- （log 里成串的 pattern_broken / peer_sync），最后往往停在"方块还在、记录
-- 没了"的孤儿门上：无记录 = 无 NoCollide（碰撞实心）、挖掘也不触发拆除。
-- 只记最终状态：清除 + 重放的净效果 = 该格的最终方块，各端幂等应用即可。
function Blueprint.Stamp(def, dim, baseCol, baseRow, clear)
    local fillId, paletteIds, missing = Blueprint.Resolve(def)
    if missing then return false, "unregistered" end
    local i
    if clear then
        for i = 1, #def.cells do
            local cell = def.cells[i]
            local col, row = baseCol + cell.dc, baseRow + cell.dr
            if Blocks.At(col, row) ~= 0 then
                Blocks.Remove(col, row, true, "blueprint")
                if cell.kind == "air" then
                    Blueprint.RecordEdit(dim, col, row, "")
                end
            end
        end
    end
    local placed = 0
    for i = 1, #def.cells do
        local cell = def.cells[i]
        local col, row = baseCol + cell.dc, baseRow + cell.dr
        local id = nil
        if cell.kind == "palette" then id = paletteIds[cell.ch] end
        if cell.kind == "fill" then id = fillId end
        if id ~= nil and id > 0 and Blocks.At(col, row) ~= id then
            if Blocks.Place(col, row, id) then
                placed = placed + 1
                local placedDef = Blocks.byId[id]
                Blueprint.RecordEdit(dim, col, row, placedDef and placedDef.name or "")
            end
        end
    end
    return true, placed
end
