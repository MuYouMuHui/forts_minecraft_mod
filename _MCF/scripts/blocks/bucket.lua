-- blocks/bucket.lua —— 桶：对着水/岩浆右键收集，装满的桶对着空格右键倾倒。
-- 方块增删走 BlockSync 的共同编辑通道（和玩家放方块同一条路，全端一致）；
-- 背包交换走玩家模块的同步背包接口。这里只做本地校验，绝不直接改共同状态。
Blocks.Bucket = {}
local Config = Blocks.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local B = Blocks.Bucket
-- 统计：排错时看这两位数就知道右键链路有没有走到
B.collects = 0
B.dumps = 0
B.lastFailReason = nil
-- 空桶 -> 装什么的桶
local function FillItemFor(liquid)
    if liquid == "water" then return "water_bucket" end
    if liquid == "lava" then return "lava_bucket" end
    return nil
end
-- 装满的桶 -> 倒出来是什么方块
local function LiquidBlockFor(item)
    if item == "water_bucket" then return "water" end
    if item == "lava_bucket" then return "lava" end
    return nil
end
-- 把选中格里的 fromItem 换成 toItem（玩家模块负责扣/给并广播）
local function SwapHeld(fromItem, toItem)
    if type(MCF_CallScript) ~= "function" then return false end
    local ok, swapped = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_players"), -1,
        "mcf_players_bucket_swap", { fromItem, toItem }, false)
    return ok and swapped == true
end
-- 记一次失败原因（排错用，只留最后一条）
local function Fail(reason)
    B.lastFailReason = reason
    return false
end
-- 视线检查：调 mining 模块的同一条射线判定（mining.lua 的 PathBlockedTo），
-- aimNear 与挖/放对齐：收集瞄"目标格最近点"（同挖掘），倾倒瞄格中心（同放置）。
-- 返回挡路的格子，没挡返回 nil；mining 模块不在时放行（fail-open）。
local function PathBlocked(col, row, aimNear)
    if type(Blocks.Mining.PathBlockedTo) ~= "function" then return nil end
    local bc, br = Blocks.Mining.PathBlockedTo(col, row, Config.BucketPathCheck, aimNear)
    return bc
end
-- 右键入口。返回 true = 这次右键被桶吃掉（input.lua 不再往下走）。
function B.RightClick()
    B.lastFailReason = nil
    local held = Blocks.Mining.heldBlock
    if type(held) ~= "string" or held == "" then
        return Fail("empty hand")
    end
    local col, row = GridGrid.MouseCell()
    if col == nil or row == nil then return Fail("no cell") end
    if not GridGrid.InRange(col, row) then return Fail("out of grid") end
    if type(Blocks.Mining.InReachAnyCell) ~= "function"
        or not Blocks.Mining.InReachAnyCell(col, row) then
        return Fail("too far")
    end
    if held == "bucket" then
-- 收集：只有【源头】能舀（原版规则）——流动中的 water_f*/water_fall 舀不走
        local typeId = Blocks.TypeAt(col, row)
        local def = (typeId ~= nil and typeId ~= 0) and Blocks.Get(typeId) or nil
        local fillItem = nil
        if def ~= nil and def.liquid ~= nil and def.name == def.liquid then
            fillItem = FillItemFor(def.liquid)
        end
        if fillItem == nil then return Fail("no liquid source") end
-- 视线检查：隔墙的液体舀不走；失败不换背包、不广播，世界不动
        if PathBlocked(col, row, true) ~= nil then return Fail("path_blocked") end
-- 先换背包（背包塞不下装满的桶就整体失败，世界不动），再同步删掉液体
        if not SwapHeld("bucket", fillItem) then return Fail("swap failed") end
        if type(Grid.BlockSync) == "table"
            and type(Grid.BlockSync.RecordEdit) == "function" then
            Grid.BlockSync.RecordEdit(col, row, "")
        end
        B.collects = B.collects + 1
-- 手臂挥一下，给个"操作生效"的反馈（和放置同款）
        Blocks.Mining.lastPlaceAt = Util.SafeCall("GetRealTime")
        Blocks.Mining.lastPlaceItem = fillItem
        return true
    end
    local liquidBlock = LiquidBlockFor(held)
    if liquidBlock ~= nil then
-- 倾倒：目标格是空气、同液体的流动格（倒成源头，原版行为）、
-- 或非固体植物格（对着树苗倒水 = 冲掉树苗并放水源）
        local typeId = Blocks.TypeAt(col, row)
        local replaceable = (typeId == nil or typeId == 0)
        if not replaceable then
            local def = Blocks.Get(typeId)
            if def ~= nil then
                if def.liquid == liquidBlock and def.name ~= liquidBlock then
                    replaceable = true
                elseif def.liquid == nil and def.solid == false then
                    replaceable = true
                end
            end
        end
        if not replaceable then return Fail("cell occupied") end
-- 模式放置规则（起床战争：出生点 / 物资生成点 / 村民位置的 3x3 内禁止放置）：
-- 倒液体也算"放置方块"，同样要拦。拦在 SwapHeld 之前 —— 世界不动、背包也不动。
-- 该限制已关闭：config/mode.lua 的 ProtectZoneEnabled = false。
        if type(Grid) == "table" and type(Grid.BedWars) == "table"
            and type(Grid.BedWars.PlaceBlocked) == "function" then
            local okRule, deny = MCF_Invoke(Grid.BedWars.PlaceBlocked, col, row, liquidBlock)
            if okRule and type(deny) == "string" then return Fail(deny) end
        end
-- 视线检查：隔墙倒不进；失败不换背包、不广播，世界不动
        if PathBlocked(col, row) ~= nil then return Fail("path_blocked") end
-- 先倒空桶（背包有地方放空桶），再同步放液体方块
        if not SwapHeld(held, "bucket") then return Fail("swap failed") end
        -- [Codex 2026-11-20] Water evaporates in the Nether, leaving an empty bucket.
        local dim = tonumber(Blocks.viewDim) or 0
        local def = type(Dim) == "table" and type(Dim.DefByIndex) == "function"
            and Dim.DefByIndex(dim) or nil
        local nether = type(def) == "table" and def.key == "nether"
        if liquidBlock == "water" and nether then
            B.dumps = B.dumps + 1
            Blocks.Mining.lastPlaceAt = Util.SafeCall("GetRealTime")
            Blocks.Mining.lastPlaceItem = "bucket"
            return true
        end
        if type(Grid.BlockSync) == "table"
            and type(Grid.BlockSync.RecordEdit) == "function" then
            Grid.BlockSync.RecordEdit(col, row, liquidBlock)
        end
        B.dumps = B.dumps + 1
        Blocks.Mining.lastPlaceAt = Util.SafeCall("GetRealTime")
        Blocks.Mining.lastPlaceItem = "bucket"
        return true
    end
    return Fail("held is not a bucket")
end
