-- blocks/bed.lua —— 双格床：一件物品 = 两格方块（床头 + 床尾）
-- 需求要点：
-- · 床是**单个物品**（<color>_bed）。放下去按玩家放置时的朝向自动铺成两格：
-- - 床尾（<color>_bed_foot）压在鼠标指的那一格
-- - 床头（<color>_bed_head）落在朝向那一侧（col + facing）
-- 因此面朝东放置 = 床头在东、床尾在西；面朝西放置则相反。
-- · 床头 / 床尾各有**两套方块**，按朝向二选一（侧视贴图带方向，不能只有一套）：
-- 床头在东：<color>_bed_head 贴图 head_east（腿/枕头在东侧=外侧）
-- <color>_bed_foot 贴图 foot_east（腿在西侧=外侧）
-- 床头在西：<color>_bed_head_west 贴图 head_west（镜像）
-- <color>_bed_foot_west 贴图 foot_west（镜像）
-- 这样无论朝东还是朝西摆，两格拼起来都是"外侧有腿、枕头朝外"的完整床。
-- 贴图最近邻放大 8 倍成 128x128（见 docs/tools/gen_bed_textures.py）。
-- · 物品图标是另一套：ui/item/<color>_bed.png（一整张床，Wiki 的 Invicon 4 倍
-- 最近邻放大），快捷栏 / 背包 / 掉落物都用它。
-- · 拆掉任意一半，另一半跟着消失，且整张床只掉一件床物品。
-- 为什么配对关系要记进 data：
-- 两格相邻并不足以唯一确定配对 —— 同色的两张床并排放时，"左边那个床尾"
-- 和"右边那个床尾"对同一张床头来说都是合法候选。放置时各端跑的是同一个
-- 共同事件（MCF_BlockAction），所以在那里写下 data.mcfBedLinks 是全端一致的；
-- 老存档 / 起床战争布点（直接 Blocks.Place，没有配对记录）退回几何推断。
Blocks.Bed = Blocks.Bed or {}
local Bed = Blocks.Bed
local GridGrid = Grid.Grid
local Util = Grid.Utils
-- 16 色，顺序必须和 blocks/registry.lua、db/sprites.lua 的 BED_COLORS 一致
Bed.COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
-- 方块名 -> { color = 颜色, part = "head" / "foot", facing = ±1（床头在哪一侧） }
Bed.byName = {}
-- 物品名（<color>_bed）-> 颜色
Bed.itemColor = {}
-- 方向常量：+1 = 东（世界 x 增大、屏幕上向右），-1 = 西
Bed.EAST = 1
Bed.WEST = -1
-- 方块形态：{ 部件, 方块名后缀, facing }
-- 默认组不带后缀 = 床头在东；_west 组 = 床头在西（镜像贴图）
local SHAPES = {
    { part = "head", suffix = "", facing = 1 },
    { part = "foot", suffix = "", facing = 1 },
    { part = "head", suffix = "_west", facing = -1 },
    { part = "foot", suffix = "_west", facing = -1 },
}
local function Build()
    Bed.byName = {}
    Bed.itemColor = {}
    for i = 1, #Bed.COLORS do
        local color = Bed.COLORS[i]
        for k = 1, #SHAPES do
            local shape = SHAPES[k]
            Bed.byName[color .. "_bed_" .. shape.part .. shape.suffix] = {
                color = color,
                part = shape.part,
                facing = shape.facing,
            }
        end
        Bed.itemColor[color .. "_bed"] = color
    end
end
Build()
-- 按朝向取方块名：facing = -1（床头在西）时用 _west 那一套
function Bed.HeadName(color, facing)
    if type(color) ~= "string" or color == "" then return nil end
    if facing == Bed.WEST then return color .. "_bed_head_west" end
    return color .. "_bed_head"
end
function Bed.FootName(color, facing)
    if type(color) ~= "string" or color == "" then return nil end
    if facing == Bed.WEST then return color .. "_bed_foot_west" end
    return color .. "_bed_foot"
end
-- 方块名 -> { color, part, facing }；不是床方块返回 nil
function Bed.InfoOfBlock(name)
    if type(name) ~= "string" then return nil end
    return Bed.byName[name]
end
-- 物品名 -> 颜色；不是床物品返回 nil
function Bed.ColorOfItem(item)
    if type(item) ~= "string" then return nil end
    return Bed.itemColor[item]
end
-- 这个物品是不是床（放置时要按双格处理）
function Bed.IsBedItem(item)
    return Bed.ColorOfItem(item) ~= nil
end
-- 这一格上是不是床的一部分
function Bed.IsBedCell(col, row)
    local def = Blocks.Get(Blocks.At(col, row))
    if def == nil then return false end
    return Bed.byName[def.name] ~= nil
end
local function Key(col, row)
    return tostring(col) .. ":" .. tostring(row)
end
-- 共同配对表：格子键 -> { col, row, name }（另一半的坐标与方块名）
local function Links(create)
    if type(data) ~= "table" then return nil end
    if type(data.mcfBedLinks) ~= "table" then
        if create ~= true then return nil end
        data.mcfBedLinks = {}
    end
    return data.mcfBedLinks
end
-- 写两格配对记录（两格互为对方的另一半）
-- headName / footName 由调用方按朝向算好传进来（east / _west 两套方块名）
function Bed.Link(headCol, headRow, footCol, footRow, headName, footName)
    local links = Links(true)
    if links == nil then return false end
    links[Key(headCol, headRow)] = {
        col = footCol, row = footRow, name = footName,
    }
    links[Key(footCol, footRow)] = {
        col = headCol, row = headRow, name = headName,
    }
    return true
end
function Bed.Unlink(col, row)
    local links = Links(false)
    if links == nil then return false end
    links[Key(col, row)] = nil
    return true
end
-- 取配对记录里的另一半，并校验"那格现在真的还是配对的那一半"
-- （跨局残留 / 手工改图之后不会指到错误的格子）
local function LinkedMate(col, row, selfName)
    local links = Links(false)
    if links == nil then return nil end
    local entry = links[Key(col, row)]
    if type(entry) ~= "table" then return nil end
    local mc, mr = tonumber(entry.col), tonumber(entry.row)
    if mc == nil or mr == nil then return nil end
    local expect = entry.name
    if type(expect) ~= "string" or expect == "" then
        -- 记录里没写另一半的名字：按本格是头还是脚 + 朝向推一个
        local info = Bed.byName[selfName]
        if info == nil then return nil end
        expect = (info.part == "head")
            and Bed.FootName(info.color, info.facing)
            or Bed.HeadName(info.color, info.facing)
    end
    local mateDef = Blocks.Get(Blocks.At(mc, mr))
    if mateDef == nil or mateDef.name ~= expect then return nil end
    return mc, mr
end
-- 几何推断：同色 + 同朝向 + 异部件 + 左右相邻（左优先，顺序固定 -> 各端一致）
-- 朝向必须一致：朝东那张床的床头不该和朝西那张床的床尾连成一对
local function ScanMate(col, row, info)
    if info == nil then return nil end
    local want = (info.part == "head") and "foot" or "head"
    local steps = { -1, 1 }
    for i = 1, #steps do
        local c = col + steps[i]
        local mateDef = Blocks.Get(Blocks.At(c, row))
        if mateDef ~= nil then
            local other = Bed.byName[mateDef.name]
            if other ~= nil and other.color == info.color and other.part == want
                and other.facing == info.facing then
                return c, row
            end
        end
    end
    return nil
end
-- 某一格的另一半：先查配对表，查不到再按几何推断
-- 返回 mateCol, mateRow, info（info = { color, part }，本格的部件信息）
function Bed.MateOf(col, row)
    local def = Blocks.Get(Blocks.At(col, row))
    if def == nil then return nil end
    local info = Bed.byName[def.name]
    if info == nil then return nil end
    local mc, mr = LinkedMate(col, row, def.name)
    if mc == nil then mc, mr = ScanMate(col, row, info) end
    if mc == nil then return nil end
    return mc, mr, info
end
-- 放置朝向：优先用共同记录里的 facing（人物左右朝向 ±1），
-- 没有记录时用"人物 -> 目标格"的水平方向兜底。
function Bed.Facing(record, col, row)
    local face = tonumber(record and record.facing)
    if face == 1 or face == -1 then return face end
    local px = tonumber(record and record.x)
    if px ~= nil and col ~= nil and row ~= nil then
        local tx = GridGrid.WorldFromCell(col, row)
        if tx ~= nil then
            if tx >= px then
                return Bed.EAST
            end
            return Bed.WEST
        end
    end
    return Bed.EAST
end
-- 本机放置朝向（本地预检用，不写任何共同状态）
function Bed.LocalFacing(col, row)
    if type(Blocks) == "table" and type(Blocks.Mining) == "table" then
        return Bed.Facing({ x = Blocks.Mining.actorX }, col, row)
    end
    return Bed.EAST
end
-- 目标格 + 朝向 -> 两格落点
-- 床头在朝向那一侧，床尾压在目标格上
function Bed.Cells(col, row, dir)
    if dir ~= Bed.WEST then dir = Bed.EAST end
    return col + dir, row, col, row
end
-- 这一格能不能落床：空格，或者可被顶掉的水 / 岩浆
local function CellFree(col, row)
    if not GridGrid.InRange(col, row) then return false end
    local blockType = Blocks.At(col, row)
    if blockType == 0 then return true end
    local def = Blocks.byId[blockType]
    if def == nil then return false end
    return def.liquid ~= nil or def.category == "liquid"
end
-- 两格都能落才算能放；返回 ok, reason
function Bed.CanPlaceAt(col, row, dir)
    if col == nil or row == nil then return false, "outside_grid" end
    local headCol, headRow, footCol, footRow = Bed.Cells(col, row, dir)
    if not GridGrid.InRange(footCol, footRow) then return false, "outside_grid" end
    if not GridGrid.InRange(headCol, headRow) then return false, "outside_grid" end
    if not CellFree(footCol, footRow) then return false, "occupied" end
    if not CellFree(headCol, headRow) then return false, "occupied" end
-- 模式放置规则（起床战争：出生点 / 物资生成点 / 村民位置的 3x3 内禁止放置；
-- 见 config/mode.lua 的 ProtectZoneEnabled = false）。
-- 床占两格，**两格都要**过检查：只查鼠标那一格的话，玩家可以把另一半塞进
-- 别人出生点的保护区里（床也是方块）。
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.PlaceBlocked) == "function" then
        local okFoot, denyFoot = MCF_Invoke(Grid.BedWars.PlaceBlocked, footCol, footRow, "bed")
        if okFoot and type(denyFoot) == "string" then return false, denyFoot end
        local okHead, denyHead = MCF_Invoke(Grid.BedWars.PlaceBlocked, headCol, headRow, "bed")
        if okHead and type(denyHead) == "string" then return false, denyHead end
    end
    return true, nil
end
-- 记一格共同改动：中途加入 / 重进时重放 data.mcfBlockEdits 要能把两半都还原
local function RememberCell(col, row, name)
    if Grid.BlockSync then Grid.BlockSync.Remember(Blocks.viewDim or 0, col, row, name) end
end
-- 共同落床：两格一起放 + 写配对 + 写共同改动表。
-- 调用方保证方向与两格空闲（Bed.CanPlaceAt 已校验）。
-- 返回 true, headCol, headRow, footCol, footRow
function Bed.PlacePair(color, col, row, dir)
    -- 按朝向选方块组：dir = -1（床头在西）用 _west 那一套镜像贴图
    local headName, footName = Bed.HeadName(color, dir), Bed.FootName(color, dir)
    if headName == nil or footName == nil then return false end
    local headId, footId = Blocks.IdOf(headName), Blocks.IdOf(footName)
    if headId == 0 or footId == 0 then return false end
    local headCol, headRow, footCol, footRow = Bed.Cells(col, row, dir)
    -- 先铺床尾再铺床头：任何一格落不下就整体回滚，不会留半张床
    if not Blocks.Place(footCol, footRow, footId) then return false end
    if not Blocks.Place(headCol, headRow, headId) then
        MCF_Invoke(Blocks.Remove, footCol, footRow, true)
        return false
    end
    Bed.Link(headCol, headRow, footCol, footRow, headName, footName)
    RememberCell(headCol, headRow, headName)
    RememberCell(footCol, footRow, footName)
    if Grid.Sound ~= nil and type(Grid.Sound.Block) == "function" then
        MCF_Invoke(Grid.Sound.Block, "place", footId, footCol, footRow)
        MCF_Invoke(Grid.Sound.Block, "place", headId, headCol, headRow)
    end
    return true, headCol, headRow, footCol, footRow
end
-- 一格床被拆掉：把另一半也拆掉（静默，不掉落）
-- 挂在 Blocks.Remove 的钩子上，所以玩家挖 / 同步回放 / 外部 API 都走同一条规则。
Bed.breaking = false
function Bed.OnCellRemoved(col, row, oldType, silent)
    if Bed.breaking then return end
    local def = Blocks.byId[oldType]
    if def == nil then return end
    local info = Bed.byName[def.name]
    if info == nil then return end
    local mateCol, mateRow = LinkedMate(col, row, def.name)
    if mateCol == nil then mateCol, mateRow = ScanMate(col, row, info) end
    -- 配对记录随手清掉：两格都不在了，留着只会变成跨局的脏记录
    Bed.Unlink(col, row)
-- 临时复活点：这张床被拆了，登记在它上面的复活点立即失效（两格都要清）
-- 必须放在下面 "mateCol == nil 就 return" 之前：只剩半张床时同样要失效。
    if type(Blocks.BedSpawn) == "table"
        and type(Blocks.BedSpawn.Invalidate) == "function" then
        MCF_Invoke(Blocks.BedSpawn.Invalidate, col, row, silent)
        if mateCol ~= nil then
            MCF_Invoke(Blocks.BedSpawn.Invalidate, mateCol, mateRow, silent)
        end
    end
    if mateCol == nil then return end
    Bed.Unlink(mateCol, mateRow)
    RememberCell(col, row, "")
    RememberCell(mateCol, mateRow, "")
    -- 拆床之前先把这张床的归属记下来（下面清表之后就查不到了）
    local bedRec = nil
    if type(data) == "table" and type(data.mcfBeds) == "table" then
        local beds = data.mcfBeds
        bedRec = beds[tostring(col) .. "," .. tostring(row)]
            or beds[tostring(mateCol) .. "," .. tostring(mateRow)]
        beds[Key(col, row)] = nil
        beds[Key(mateCol, mateRow)] = nil
        beds[tostring(col) .. "," .. tostring(row)] = nil
        beds[tostring(mateCol) .. "," .. tostring(mateRow)] = nil
    end
    Bed.breaking = true
    MCF_Invoke(Blocks.Remove, mateCol, mateRow, true)
    Bed.breaking = false
    -- 整张床拆完了：通知模式层（禁复活 / 屏幕字幕 / 判负都由它接管）
    -- 只在拆掉真正的床时触发；开局摆地形那种静默清理走的是同一钩子，
    -- 但那时候 data.mcfBeds 里还没登记，bedRec 为空，不会误报。
    if bedRec ~= nil and type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.OnBedRemoved) == "function" then
        MCF_Invoke(Grid.BedWars.OnBedRemoved, col, row, bedRec.color, bedRec.team)
    end
    if type(Util) == "table" and type(Util.Log) == "function" then
        MCF_Invoke(Util.Log, "bed removed: " .. tostring(def.name) .. " "
            .. tostring(col) .. "," .. tostring(row) .. " -> mate "
            .. tostring(mateCol) .. "," .. tostring(mateRow))
    end
end
-- 接线到方块数据层的"移除后"钩子（见 blocks/map.lua 的 Blocks.SetCellRemoveHook）
if type(Blocks.SetCellRemoveHook) == "function" then
    Blocks.SetCellRemoveHook(Bed.OnCellRemoved)
end
