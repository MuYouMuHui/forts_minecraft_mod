-- scripts/bedwars/villagers.lua —— 商店村民的"交互层"
-- 渲染已经交给 scripts/mobs/mobs.lua（分段拼接 2D 角色 + 动画），
-- 本文件只保留三件事：
-- · 本机玩家 id（商店 / 经验条都要用）
-- · 右键命中测试：把一个世界坐标折算成"离我最近的商店村民"
-- · 重置钩子（保持为空，生物由生物模块统一重置）
-- ★ 村民的位置 / 朝向 / 存在与否都在共享 data.mcfMobs 里，本文件不写任何状态。
Grid = Grid or {}
Grid.BedWarsVillagers = Grid.BedWarsVillagers or {}
local V = Grid.BedWarsVillagers
-- 本机玩家 id（与 blocks/bed_spawn.lua 的 LocalPid 同款）
function V.LocalPid()
    if type(MCFActors) ~= "table" or type(MCFActors.State) ~= "table" then return nil end
    local state = MCFActors.State
    local pid = tonumber(state.localPlayerId)
    if pid ~= nil then return math.floor(pid) end
    if type(state.controlled) == "table" then
        pid = tonumber(state.controlled.playerId)
        if pid ~= nil then return math.floor(pid) end
    end
    return nil
end
-- 商店交互距离（格）：玩家本人必须在村民身边。0 = 不限制。
-- 与 Blocks.config.InteractReachCells（工作台/熔炉）分开一个键，
-- 便于单独收紧 —— 原版村民交互距离就是 3 格。
local function ShopReachCells()
    if type(Blocks) == "table" and type(Blocks.config) == "table" then
        local v = tonumber(Blocks.config.ShopReachCells)
        if v ~= nil then return v end
    end
    return 3
end
-- 玩家世界坐标附近有没有"商店村民"
-- 返回 { island = 第几个商店, x, y, mob = 生物记录 } 或 nil
function V.HitTest(x, y)
    if type(MCFMob) ~= "table" or type(MCFMob.HitTest) ~= "function" then return nil end
    local cell = 128
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        cell = tonumber(Grid.Grid.cellSize) or 128
    end
    local rec = MCFMob.HitTest(x, y, ShopReachCells() * cell)
    if type(rec) ~= "table" then return nil end
    -- 只认挂了商店标记的生物（守卫之类不算）
    local shop = tonumber(rec.tag)
    if shop == nil then return nil end
    return { island = math.floor(shop), x = rec.x, y = rec.y, mob = rec }
end
-- 新增：按"鼠标点到的那个村民"来判定
-- 所以必须走到村民身边 4.5 格内才能开商店；实机里玩家站着根本点不开。
-- 新版按鼠标世界坐标命中。
-- ★ 窗口收紧（用户反馈：没点村民也开商店）：
-- · 横向 ±0.7 格（村民本体宽度）—— 点旁边一格的铁锭 / 地面不再算点中；
-- · 纵向贴合身体：脚下 0.35 格 ~ 头顶 0.2 格（村民高 1.9 格），方向随
-- 村民站在台阶下时，点它上下的地面都会被误判成点中村民。
local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        return tonumber(Grid.Grid.cellSize) or 128
    end
    return 128
end
-- 遍历共享生物表，找出"被世界坐标点到"的商店村民
-- 返回 { island, x, y, mob } 或 nil
function V.HitTestWorld(wx, wy)
    if type(MCFMob) ~= "table" or type(MCFMob.Sorted) ~= "function" then return nil end
    local px, py = tonumber(wx), tonumber(wy)
    if px == nil or py == nil then return nil end
    local cell = CellSize()
    local halfW = 0.7 * cell
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil and tonumber(sign) ~= 0 then
            up = tonumber(sign)
        end
    end
    local ids = MCFMob.Sorted()
    local best, bestD = nil, nil
    for i = 1, #ids do
        local rec = MCFMob.Get(ids[i])
        if type(rec) == "table" and rec.alive == true then
            local shop = tonumber(rec.tag)
            if shop ~= nil then
                local dx = math.abs(rec.x - px)
                local dy = (py - rec.y) * up  -- 沿"天空方向"量：0 = 脚底，正 = 身体一侧
                if dx <= halfW and dy >= -0.35 * cell and dy <= 2.1 * cell then
                    -- 同一横向距离时取纵向上更近的（更贴合"点身体"的手感）
                    local d = dx * 2 + math.abs(dy)
                    if bestD == nil or d < bestD then best, bestD = rec, d end
                end
            end
        end
    end
    if best == nil then return nil end
-- ★ 距离门：光标命中之外，**玩家本人**也必须站在村民身边。
-- 命中"后漏掉了这道校验 —— 隔几格用鼠标指着村民也能把商店打开。
-- 这里补上 Blocks.config.ShopReachCells（默认 3 格）的距离门；
-- 本机没有受控人物（死亡 / 观战）时一律不开。
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.State) == "table" then
        actor = MCFActors.State.controlled
    end
    if type(actor) ~= "table" or actor.x == nil or actor.y == nil then return nil end
    local reach = ShopReachCells()
    if reach > 0 then
        local ddx = (best.x - actor.x) / cell
        local ddy = (best.y - actor.y) / cell
        if ddx * ddx + ddy * ddy > reach * reach then return nil end
    end
    return { island = math.floor(tonumber(best.tag)), x = best.x, y = best.y, mob = best }
end
-- 按格命中：col/row 是网格坐标（鼠标所在格）
function V.HitTestCell(col, row)
    if col == nil or row == nil then return nil end
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return nil end
    local wx, wy = Grid.Grid.WorldFromCell(col, row)
    if wx == nil or wy == nil then return nil end
    return V.HitTestWorld(wx, wy)
end
-- 鼠标命中：优先用鼠标的世界坐标，失败再退回鼠标所在格
function V.HitTestMouse()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local mx, my = Grid.Grid.MouseWorld()
        if mx ~= nil and my ~= nil then
            local hit = V.HitTestWorld(mx, my)
            if hit ~= nil then return hit end
        end
        local col, row = Grid.Grid.MouseCell()
        if col ~= nil and row ~= nil then
            local hit = V.HitTestCell(col, row)
            if hit ~= nil then return hit end
        end
    end
    return nil
end
-- 渲染已经由生物模块统一处理，这里保持空实现（旧调用点不用改）
function V.OnDraw()
end
function V.Reset()
end
