local __MCF_SCOPE = MCFModules.blocks_mining -- 本机模块上下文
-- 前置分片声明的共用依赖
local Config = __MCF_SCOPE.Config
local Util = __MCF_SCOPE.Util
local GridGrid = __MCF_SCOPE.GridGrid
local DistanceToCell = __MCF_SCOPE.DistanceToCell
local BodySkyStep = __MCF_SCOPE.BodySkyStep
local EYE_HEIGHT_CELLS = __MCF_SCOPE.EYE_HEIGHT_CELLS
-- 攻击判定的瞄准高度（格）：瞄胸口而不是脚底，见 AttackBlocked 的注释
local TORSO_HEIGHT_CELLS = 1.0
-- 身体让位：脚底格 + 往上 1 格（人物 1.75 格高只占这两格）不算挡路。
local BODY_EXEMPT_ROWS = 2
-- 格点角判定带宽（格）：段从格点角附近穿过时按"穿角"处理
local CORNER_EPS_CELLS = 0.08
-- 允许擦边的实体厚度（格）：整条视线在实心格里累计穿过不到这么多，
-- 算"贴着方块表面擦过去"（贴地挖 / 台阶边缘 / 方块棱角），不算被挡住。
-- 真墙一穿就是 1 格以上，远大于这个值，所以不会放过隔墙挖 / 隔墙放。
local SIGHT_GRAZE_CELLS = 0.2
-- 格子体积内缩（格）：判相交时把格子收一圈，段正好压在方块表面上时不算穿进去
local SIGHT_SHRINK_CELLS = 0.02
-- 人物身体占着的格子集合（"col:row"），射线起点和中途都让开
local function BodyExemptCells()
    local ac, ar = Blocks.Mining.ActorCell()
    if ac == nil or ar == nil then return nil end
    local sky = BodySkyStep()
    local set = {}
    for k = 0, BODY_EXEMPT_ROWS - 1 do
        set[Util.FmtInt(ac) .. ":" .. Util.FmtInt(ar + sky * k)] = true
    end
    return set
end
-- 采样点是否真的落在这一格的碰撞体积里
-- 床这类半格方块只有下半格挡视线：点在床面以上时视线可以直接越过去，
-- 否则会被"看不见的整格"挡住，挖 / 放 / 近战 / 舀液体的判定和画面对不上。
local function CellBlocksAt(col, row, y)
    if Blocks.IsSolid(col, row) ~= true then return false end
    local height = Blocks.SolidHeight(col, row)
    if height >= 1 then return true end
    if height <= 0 then return false end
    local sky = BodySkyStep()
    local top = Blocks.SolidTopY(row, height, sky)
    if top == nil then return true end
    return (top - y) * sky >= 0
end
-- 这一格实心部分的世界 AABB；空格 / 树苗这类不实心的返回 nil。
-- 半格方块（床）只占贴着"重力方向"那一侧的一半，朝上那面用 SolidTopY 求。
local function SolidBoxAt(col, row)
    local height = Blocks.SolidHeight(col, row)
    if height <= 0 then return nil end
    local cell = GridGrid.cellSize
    if not Util.IsFinite(cell) or cell <= 0 then return nil end
    local top = Blocks.SolidTopY(row, height, BodySkyStep())
    if top == nil then return nil end
-- 实心体从"朝上那面"往重力方向长 height 格；先把两个 y 端点排好大小
    local yA = top
    local yB = top - BodySkyStep() * height * cell
    local y0, y1 = math.min(yA, yB), math.max(yA, yB)
    local x0 = GridGrid.originX + col * cell
    return x0, y0, x0 + cell, y1
end
-- 线段与一根坐标轴上的区间 [lo,hi] 相交的参数区间（Liang-Barsky 的单轴形式）
local function SlabSpan(p, d, lo, hi)
    if d == 0 then
        if p < lo or p > hi then return nil end
        return -math.huge, math.huge
    end
    local a, b = (lo - p) / d, (hi - p) / d
    if a > b then a, b = b, a end
    return a, b
end
-- 线段与轴对齐盒子是否相交；相交返回落在 [0,1] 内的参数区间
local function ClipSegment(ex, ey, tx, ty, x0, y0, x1, y1)
    local dx, dy = tx - ex, ty - ey
    local a0, a1 = SlabSpan(ex, dx, x0, x1)
    if a0 == nil then return nil end
    local b0, b1 = SlabSpan(ey, dy, y0, y1)
    if b0 == nil then return nil end
    local t0 = math.max(a0, b0, 0)
    local t1 = math.min(a1, b1, 1)
    if t1 - t0 <= 1e-9 then return nil end
    return t0, t1
end
-- 视线穿过实心格的累计厚度（世界单位），同时回传穿得最深的一格（日志 by=...）。
-- 精确求"线 × 方块体积"的相交长度，不做逐点采样：采样会在格点边界上
-- 采进旁边的实心格，贴地挖 / 台阶边缘就被误判成隔墙挖 —— 旧实现的老毛病。
local function SightMaterial(ex, ey, tx, ty, exempt)
    local cell = GridGrid.cellSize
    local originX, originY = GridGrid.originX, GridGrid.originY
    local ddx, ddy = tx - ex, ty - ey
    local len = math.sqrt(ddx * ddx + ddy * ddy)
    if len < cell * 0.0001 then return 0, nil, nil end
    local shrink = cell * SIGHT_SHRINK_CELLS
    local total, worst, worstCol, worstRow = 0, 0, nil, nil
    local c0 = math.floor((math.min(ex, tx) - originX) / cell) - 1
    local c1 = math.floor((math.max(ex, tx) - originX) / cell) + 1
    local r0 = math.floor((math.min(ey, ty) - originY) / cell) - 1
    local r1 = math.floor((math.max(ey, ty) - originY) / cell) + 1
    for c = c0, c1 do
        for r = r0, r1 do
            local key = Util.FmtInt(c) .. ":" .. Util.FmtInt(r)
            if exempt[key] ~= true then
                local bx0, by0, bx1, by1 = SolidBoxAt(c, r)
                if bx0 ~= nil then
                    local t0, t1 = ClipSegment(ex, ey, tx, ty,
                        bx0 + shrink, by0 + shrink, bx1 - shrink, by1 - shrink)
                    if t0 ~= nil then
                        local thickness = (t1 - t0) * len
                        total = total + thickness
                        if thickness > worst then
                            worst, worstCol, worstRow = thickness, c, r
                        end
                    end
                end
            end
        end
    end
    return total, worstCol, worstRow
end
-- 对角针孔：线段恰好从两格对角相接的角点（不经过任何格心）穿过时，
-- 被它夹住的两个对角格**都**实心才算挡。
-- 专治"对角线穿角"——两块方块对角摆着，视线恰好从它们相接的角点挤过去，
-- 逐点采样永远采不进这两格内部。只看段内部（0<t<1）穿过的角点：
-- 起点终点所在的角不算，否则瞄着目标格边角挖地面会被自己脚边误挡。
-- 返回挡路的 col,row；没挡返回 nil。
local function CornerCutBlocked(ex, ey, tx, ty, cell, exempt)
    local dx, dy = tx - ex, ty - ey
    if dx == 0 or dy == 0 or cell <= 0 or exempt == nil then return nil end
    local eps = cell * CORNER_EPS_CELLS
    local x0, x1 = math.min(ex, tx), math.max(ex, tx)
    local kFirst = math.ceil((x0 - GridGrid.originX) / cell)
    local kLast = math.floor((x1 - GridGrid.originX) / cell)
    for k = kFirst, kLast do
        local lineX = GridGrid.originX + k * cell
        local t = (lineX - ex) / dx
        if t > 0 and t < 1 then
            local yAt = ey + dy * t
            local h = math.floor((yAt - GridGrid.originY) / cell + 0.5)
            if math.abs(yAt - (GridGrid.originY + h * cell)) < eps then
-- 角点 (k,h)：段沿对角方向穿过时，夹在"来向格 -> 去向格"
-- 之间的就是另外两个对角格，任一实心且未豁免即判挡
                local sameSign = (dx > 0) == (dy > 0)
                local pair = nil
                if sameSign then
                    pair = { { k - 1, h }, { k, h - 1 } }
                else
                    pair = { { k - 1, h - 1 }, { k, h } }
                end
-- 两个对角格都实心才算被夹住：只有一边实心时视线只擦到一个角点，
-- 实际看得见（旧实现"任一实心即判挡"会把台阶拐角也判成隔墙挖）。
                local solids, firstCol, firstRow = 0, nil, nil
                for i = 1, 2 do
                    local cc, cr = pair[i][1], pair[i][2]
                    local key = Util.FmtInt(cc) .. ":" .. Util.FmtInt(cr)
                    if exempt[key] ~= true and CellBlocksAt(cc, cr, yAt) then
                        solids = solids + 1
                        if firstCol == nil then firstCol, firstRow = cc, cr end
                    end
                end
                if solids >= 2 then return firstCol, firstRow end
            end
        end
    end
    return nil
end
-- 目标格能不能够到；够不到时返回挡住视线的那个格子（日志里写 by=...）
-- enabled 显式传 false 时跳过；传 nil 时视为允许。
-- aimNear：瞄准点用"目标格 AABB 上离眼睛最近的点"而不是格中心。
function Blocks.Mining.PathBlockedTo(col, row, enabled, aimNear)
    if col == nil or row == nil then return nil end
    if enabled == false then return nil end
    local ax, ay = Blocks.Mining.actorX, Blocks.Mining.actorY
    if ax == nil or ay == nil then return nil end
    local cell = GridGrid.cellSize
    if not Util.IsFinite(cell) or cell <= 0 then return nil end
    local cx, cy = GridGrid.WorldCellCorner(col, row)
    if cx == nil or cy == nil then return nil end
    local ex = ax
    local ey = ay + BodySkyStep() * cell * EYE_HEIGHT_CELLS
-- 贴身豁免：目标格与身体格（脚底格 / 头格）切比雪夫距离 <= 1 时，
-- 两者之间塞不下一整格方块，手臂直接够得到（贴地跨一步挖 / 贴墙挖身侧）。
-- 旧实现不做豁免，这类操作会被自己脚边的方块判成"被阻挡"。
    local ac, ar = Blocks.Mining.ActorCell()
    if ac ~= nil and ar ~= nil
        and math.abs(col - ac) <= 1 and math.abs(row - ar) <= 1 then
        return nil
    end
    local exempt = BodyExemptCells()
    if exempt == nil then return nil end
-- 目标格自己不算挡路
    exempt[Util.FmtInt(col) .. ":" .. Util.FmtInt(row)] = true
-- 两个瞄准点都试：AABB 上离眼最近的点、格中心。
-- 玩家瞄的是方块的某一面 / 棱角而不是格心，任一条视线通畅就算够得到；
-- aimNear 只决定先试哪个点（true = 先试最近点）。
    local nearX = math.max(cx, math.min(ex, cx + cell))
    local nearY = math.max(cy, math.min(ey, cy + cell))
    local midX, midY = GridGrid.WorldFromCell(col, row)
    local firstX, firstY, secondX, secondY = nearX, nearY, midX, midY
    if aimNear ~= true then
        firstX, firstY, secondX, secondY = midX, midY, nearX, nearY
    end
    local lastCol, lastRow = nil, nil
    for i = 1, 2 do
        local targetX, targetY
        if i == 1 then targetX, targetY = firstX, firstY
        else targetX, targetY = secondX, secondY end
        if targetX ~= nil and targetY ~= nil then
            local thickness, worstCol, worstRow = SightMaterial(ex, ey, targetX, targetY, exempt)
            if thickness <= cell * SIGHT_GRAZE_CELLS then
-- 擦边不算挡：再补一刀"对角针孔"——两块实心块对角夹着，线从缝里挤过去
                local cc, cr = CornerCutBlocked(ex, ey, targetX, targetY, cell, exempt)
                if cc == nil then return nil end
                lastCol, lastRow = cc, cr
            else
                lastCol, lastRow = worstCol, worstRow
            end
        end
    end
    return lastCol, lastRow
end
-- 攻击视线检查：和挖 / 放完全同一套规则，只是两端都是人物。
-- 从攻击者眼睛到目标胸口连一条线，中间夹着"不属于任何一方身体"的实心格
-- 就返回那个格子；视线通畅返回 nil。
function Blocks.Mining.AttackBlocked(fromX, fromY, toX, toY)
    if Config.AttackPathCheck == false then return nil end
    local fx, fy = tonumber(fromX), tonumber(fromY)
    local tx, ty = tonumber(toX), tonumber(toY)
    if fx == nil or fy == nil or tx == nil or ty == nil then return nil end
    local cell = GridGrid.cellSize
    if not Util.IsFinite(cell) or cell <= 0 then return nil end
    local sky = BodySkyStep()
    local ex = fx
    local ey = fy + sky * cell * EYE_HEIGHT_CELLS
    local gx = tx
    local gy = ty + sky * cell * TORSO_HEIGHT_CELLS
-- 两端身体占着的格子，射线经过时放行
    local exempt = {}
    local function ExemptBody(bx, by)
        local c, r = GridGrid.CellFromWorld(bx, by)
        if c == nil or r == nil then return end
        for k = 0, BODY_EXEMPT_ROWS - 1 do
            exempt[Util.FmtInt(c) .. ":" .. Util.FmtInt(r + sky * k)] = true
        end
    end
    ExemptBody(fx, fy)
    ExemptBody(tx, ty)
    local dx, dy = gx - ex, gy - ey
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist < cell * 0.05 then return nil end
-- 贴脸（1 格内）不可能隔墙：一个格子就占满一整格，两者之间塞不进实心块。
-- 这个距离直接放行，免得楼梯拐角、台阶边缘的残角被误判成挡路。
    if dist <= cell * 1.0 then return nil end
    local thickness, worstCol, worstRow = SightMaterial(ex, ey, gx, gy, exempt)
    if thickness <= cell * SIGHT_GRAZE_CELLS then
-- 擦边不算挡：再补一刀"对角针孔"——两块实心块对角夹着，线从缝里挤过去
        local cc, cr = CornerCutBlocked(ex, ey, gx, gy, cell, exempt)
        if cc == nil then return nil end
        return cc, cr
    end
    return worstCol, worstRow
end
-- 破坏检查：这一格现在能不能挖；返回 ok, reason
-- reason: "outside_grid" / "no_block" / "no_actor" / "too_far" / "path_blocked"
function Blocks.Mining.CanBreakAt(col, row)  -- 破坏检查：这一格现在能不能挖；返回 ok, reason
    if col == nil or row == nil then return false, "outside_grid" end
    if not GridGrid.InRange(col, row) then return false, "outside_grid" end
    local typeId = Blocks.At(col, row)
    if typeId == nil or typeId == 0 then return false, "no_block" end
-- 水 / 岩浆按流体处理，不参与"挖方块"（要取液体请用桶右键）
    local breakDef = Blocks.byId[typeId]
    if breakDef ~= nil and (breakDef.liquid ~= nil or breakDef.category == "liquid") then
        return false, "liquid"
    end
-- 传送门方块：只随蓝图拆除，玩家挖不动
    if breakDef ~= nil and breakDef.category == "portal" then
        return false, "portal"
    end
-- 模式规则钩子（起床战争：启用方块破坏，但泥土 / 草方块 / 床不许破坏；
-- 自家床另有更明确的拒绝理由）。
-- 由 mode/bedwars.lua 的 BreakRule 决定；其它模式返回 nil，完全不干预。
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.BreakRule) == "function" then
        local okRule, deny = MCF_Invoke(Grid.BedWars.BreakRule, col, row, breakDef)
        if okRule and type(deny) == "string" then
-- 记进既有的 lastBreakReason（mcf_api 的 mining 状态里的 breakReason 读它，
-- 选框 / HUD 据此显示"为什么挖不动"），玩家也能立刻明白。
            Blocks.Mining.lastBreakReason = deny
-- ★ 提示只在**真的按着左键挖**的时候弹：CanBreakAt 是"这一格现在能不能挖"的
--   纯查询，每帧都会被 03_mining 的 Frame（以及 mcf_api_CanMineAtMouse 等）
--   调用；光标只是悬停在草 / 泥土 / 石头上、根本没按挖掘时也走这里，
--   从查询里弹提示就会变成"指着方块不动也一直刷'起床战争里不能破坏…'"
--   （用户反馈的 bug）。按下左键后 holding 为真，才弹屏幕提示。
            if type(Grid.BedWars.NotifyBreakDenied) == "function"
                and Blocks.Mining.holding == true then
                MCF_Invoke(Grid.BedWars.NotifyBreakDenied, deny)
            end
            return false, deny
        end
    end
    if Blocks.Mining.actorX == nil or Blocks.Mining.actorY == nil then
        return false, "no_actor"
    end
    local reach = tonumber(Config.MaxReachCells) or 4
    if reach > 0 and DistanceToCell(col, row) > reach then return false, "too_far" end
    local bc, br = Blocks.Mining.PathBlockedTo(col, row, Config.MiningPathCheck, true)
    if bc ~= nil then
        Blocks.Mining.blockedPathCol = bc
        Blocks.Mining.blockedPathRow = br
        return false, "path_blocked"
    end
    return true, nil
end
-- 被检查挡下来时打一条日志：同一条原因按 BlockLogInterval 限频
local function LogBlocked(what, reason, col, row)
    local interval = tonumber(Config.BlockLogInterval) or 2
    local now = Util.SafeCall("GetRealTime")
    if not Util.IsFinite(now) then now = 0 end
    local last = Blocks.Mining.lastBlockLogAt
    if interval > 0 and last ~= nil and now - last < interval then return end
    Blocks.Mining.lastBlockLogAt = now
    local where = "?"
    if col ~= nil and row ~= nil then
        where = string.format("%d:%d", math.floor(col), math.floor(row))
    end
-- 一起把"是谁、被哪一格挡住"写进日志：下一轮排查不用再猜
    local ac, ar = Blocks.Mining.ActorCell()
    local who = "actor=?"
    if ac ~= nil and ar ~= nil then
        who = string.format("actor=%d:%d", math.floor(ac), math.floor(ar))
    end
    local by = ""
    if Blocks.Mining.blockedPathCol ~= nil and Blocks.Mining.blockedPathRow ~= nil then
        by = string.format(" by=%d:%d",
            math.floor(Blocks.Mining.blockedPathCol),
            math.floor(Blocks.Mining.blockedPathRow))
    end
    Util.LogBoth(string.format("%s blocked: %s at %s (%s%s)",
        tostring(what), tostring(reason), where, who, by))
end
-- 这一格现在能不能右键交互（打开工作台 / 熔炉界面）：
-- 有方块 + 人物在 InteractReachCells 内。距离比挖掘更短，要走近才开。
-- 没有人物坐标时返回 false（没人生成时不响应右键）。
function Blocks.Mining.CanInteract(col, row)
    if col == nil or row == nil then return false end
    if Blocks.Mining.actorX == nil or Blocks.Mining.actorY == nil then return false end
    local typeId = Blocks.TypeAt(col, row)
    if typeId == nil or typeId == 0 then return false end
    local reach = tonumber(Config.InteractReachCells) or 2.5
    if reach <= 0 then return true end
    return DistanceToCell(col, row) <= reach
end
-- 纯距离判定（不管格上有没有方块）：桶的收集/倾倒用——
-- 收集目标格有液体方块，倾倒目标格是空气，CanInteract 的"必须有方块"都不合适。
function Blocks.Mining.InReachAnyCell(col, row)
    if col == nil or row == nil then return false end
    if Blocks.Mining.actorX == nil or Blocks.Mining.actorY == nil then return false end
    local reach = tonumber(Config.InteractReachCells) or 2.5
    if reach <= 0 then return true end
    return DistanceToCell(col, row) <= reach
end
-- 这一格现在能不能挖：有方块 + 人物在 MaxReachCells 内。
-- 鼠标选框（grid/selection.lua）用它，保证“亮框”和“真能挖”是同一套规则。
-- 没有人物坐标时返回 false（没人生成时不该出现选框）。
function Blocks.Mining.InReach(col, row)
    if col == nil or row == nil then return false end
    if Blocks.Mining.actorX == nil or Blocks.Mining.actorY == nil then return false end
    local typeId = Blocks.TypeAt(col, row)
    local hasBlock = (typeId ~= nil and typeId ~= 0)
-- 水 / 岩浆按流体算 —— 对"选框"来说等于空格子。
-- 手里有方块时走放置判定（所以往水里放方块照样能亮框），
-- 空着手时什么也不亮（液体不用镐挖，取液体用桶）。
    if hasBlock then
        local cellDef = Blocks.Get(typeId)
        if cellDef ~= nil and (cellDef.liquid ~= nil or cellDef.category == "liquid") then
            hasBlock = false
        end
    end
    if not hasBlock then
        local held = Blocks.Mining.heldBlock
        if type(held) == "string" and held ~= "" then
            local ok = Blocks.Mining.CanPlaceAt(col, row, held)
            return ok == true
        end
        return false
    end
-- 有方块：和真挖走同一条检查（距离 + 路径），否则"框亮着却挖不动"
    local ok = Blocks.Mining.CanBreakAt(col, row)
    return ok == true
end
-- 某一格方块的硬度（没定义就退回下限）
function Blocks.Mining.HardnessAt(col, row)
    local typeId = Blocks.TypeAt(col, row)
    if typeId == nil or typeId == 0 then return nil end
    local def = Blocks.Get(typeId)
    local hardness = Config.MinHardness
    if def ~= nil and Util.IsFinite(def.hardness) and def.hardness > 0 then
        hardness = def.hardness
    end
    return hardness, typeId
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.LogBlocked = LogBlocked
