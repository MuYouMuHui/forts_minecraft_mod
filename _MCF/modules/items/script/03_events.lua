-- events：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.items -- 本机模块上下文
function __MCF_SCOPE.HasSupport(it, up, half, cell)
    local surface = __MCF_SCOPE.CallFramework("mcf_api_SurfaceAtWorld", it.x, it.y, 1)
    if type(surface) ~= "number" then return false end
    local supportedY = surface + up * half
    local tolerance = math.max(1, (tonumber(cell) or 128) * 0.05)
    return math.abs(supportedY - it.y) <= tolerance
end
-- 物品中心所在的格被方块占了，而且下面也是实心（方块直接压在身上，
-- 卡在方块内部。现在把它挤到相邻的空格里去：
-- 依次试 上 → 左 → 右，找到空格就把中心挪过去，剩下的交给重力。
-- 先试「上」是因为压住它的方块多半是玩家刚放下的，弹到那块顶上才看得见、
-- 也捡得到（和原版把掉落物顶出去的行为一致）。
-- 三面都封死（被方块堵在缝里）才原地不动，等方块被挖掉再处理。
function __MCF_SCOPE.EjectFromSolid(it, up, cell)
    local dirs = { { 0, up }, { -1, 0 }, { 1, 0 } }
    for i = 1, #dirs do
        local nx = it.x + dirs[i][1] * cell
        local ny = it.y + dirs[i][2] * cell
        if __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld", nx, ny) ~= true then
            it.x = nx
            it.y = ny
            return true
        end
    end
    return false
end
-- 四周全被方块堵死时的兜底：沿本列往上找到"最上面那块方块的顶面"
function __MCF_SCOPE.Items.LiftToTop(it, up, cell, grid)
    if type(it) ~= "table" then return false end
    cell = tonumber(cell) or 128
    if cell <= 0 then return false end
    up = (tonumber(up) == -1) and -1 or 1
    local limit = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.SqueezeLiftCells) or 64))
    local nx = tonumber(it.x) or 0
    local ny = tonumber(it.y) or 0
    local yMin, yMax = nil, nil
    if type(grid) == "table" then
        local gy = tonumber(grid.originY)
        local gr = tonumber(grid.rows)
        local gc = tonumber(grid.cell)
        if gy ~= nil and gr ~= nil and gc ~= nil then
            if up >= 0 then
                yMin, yMax = gy, gy + gr * gc
            else
                yMin, yMax = gy + gr * gc, gy
            end
        end
    end
    for step = 1, limit do
        ny = ny + up * cell
-- 走出一列能容纳的范围就停手（掉出地图不该无限往上飞）
        if yMax ~= nil and (ny - yMax) * up > 0 then return false end
        if yMin ~= nil and (yMin - ny) * up > 0 then return false end
        if __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld", nx, ny) ~= true then
            local ox, oy = it.x, it.y
            it.x, it.y = nx, ny
            it.vx, it.vy = 0, 0
            it.settled = false
            if __MCF_SCOPE.Items.viewPositions then __MCF_SCOPE.Items.viewPositions[it.id] = nil end
            __MCF_SCOPE.Items.liftCount = (__MCF_SCOPE.Items.liftCount or 0) + 1
-- 前 10 次 + 之后每 50 次记一行：死亡掉落被方块卡住时能直接在 log 里看到
            if __MCF_SCOPE.Items.liftCount <= 10 or __MCF_SCOPE.Items.liftCount % 50 == 0 then
                __MCF_SCOPE.ItemsLog(string.format(
                    "drop lifted to top id=%s item=%s x%d from=%.0f,%.0f to=%.0f,%.0f steps=%d total=%d",
                    tostring(it.id), tostring(it.item),
                    math.floor(tonumber(it.count) or 1),
                    ox, oy, nx, ny, step, __MCF_SCOPE.Items.liftCount))
            end
            return true
        end
    end
    return false
end
-- 控件对账（需求 m00003）：掉落物本身存在共同数据里，但地上那块贴图控件是
-- 本机的。被别人捡走 / 被岩浆烧掉 / 超时消失时，只有"动手的那台机器"会走
-- DeleteView，其它客户端的数据里已经没有这颗了、控件却还留在画面上 ——
-- 看起来就是"我捡起来了，别人那边还显示在地上"。这里每 10 个物理帧按共同
-- 数据对一次账，多出来的控件直接删掉（本机自己删过的不会重复删）。
local function SweepViews(state)
    local views = __MCF_SCOPE.Items.views
    if type(views) ~= "table" then return 0 end
-- 只在"这一局确实见过掉落物"之后才对账：刚重开 / data 还没同步到本机时
-- state.items 是空的，这时候扫一遍会把好好的控件全删掉。
    if __MCF_SCOPE.Items.sweepArmed ~= true then
        if #state.items > 0 then __MCF_SCOPE.Items.sweepArmed = true else return 0 end
    end
    local alive = nil
    for i = 1, #state.items do
        alive = alive or {}
        alive[state.items[i].id] = true
    end
    local stale = nil
    for id in pairs(views) do
        if alive == nil or alive[id] ~= true then
            stale = stale or {}
            stale[#stale + 1] = id
        end
    end
    if stale == nil then return 0 end
    for i = 1, #stale do __MCF_SCOPE.DeleteView(stale[i]) end
    __MCF_SCOPE.ItemsLog("sweep stale views: " .. tostring(#stale)
        .. " (common items=" .. tostring(#state.items) .. ")")
    return #stale
end
-- 掉落物合堆（需求：掉落物合并最近的同类掉落物）：
-- · 判定只用共同数据（位置 / 数量 / item / age / pickupDelay / settled），
-- 各端在同一物理帧算出同一结果 —— 和岩浆烧毁同一个确定性套路，
-- 不需要再发任何同步事件；被吞掉的那颗各端自己 DeleteView。
-- · 规则对齐原版：只合同类物品；新的（id 更大）把数量交给最近的旧的
-- （id 更小的）那一堆，同距离多候选选 id 最小；合并后的总量不超过
-- maxStack，超出部分留在新堆上（部分合并，下一轮继续收敛）；
-- 工具 / 护具（maxStack=1）永远不合堆。
-- · 还在拾取延迟里（pickupDelay 没过完）或没落定的不掉进别的堆：
-- Q 键扔出去的东西、死亡掉落要先落地，才并进地面上的堆。
-- · 由 Step 按 Config.MergeIntervalFrames 节流调用；state.items 按插入序
-- 就是 id 升序（Spawn 只追加），倒序遍历 + 只找"更小 id"的候选，
-- 保证每一对只判一次、移除时也不会跳行。
function __MCF_SCOPE.Items.MergeNearby(state, grid)
    local cfg = __MCF_SCOPE.Config
    if cfg.MergeEnabled == false then return 0 end
    local radius = (tonumber(cfg.MergeRadius) or 0.5) * (tonumber(grid.cell) or 128)
    if radius <= 0 then return 0 end
    local r2 = radius * radius
    local minAge = math.max(0, tonumber(cfg.MergeDelaySeconds) or 0)
    local settledOnly = cfg.MergeSettledOnly ~= false
    local merged = 0
    for i = #state.items, 1, -1 do
        local b = state.items[i]  -- 移交方：id 更大的那一颗
        if type(b) == "table" then
            local bDelay = tonumber(b.pickupDelay) or 0
            if (tonumber(b.age) or 0) >= math.max(minAge, bDelay)
                and (not settledOnly or b.settled == true) then
                local maxStack = __MCF_SCOPE.MaxStackOf(b.item)
                local best, bestD2 = nil, nil
                for j = 1, i - 1 do
                    local a = state.items[j]  -- 接收方候选：id 更小、更早落地的
                    if type(a) == "table" and a.item == b.item
                        and (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
-- 维度必须相同（需求：掉落物增加不同维度的生成渲染拾取检查）：
-- 两个维度共用同一份共同账本，坐标空间也重叠（都从地图原点算），
-- 不加这一条，主世界某一堆会把下界同坐标附近的同类掉落"吸"过来融合。
                        and __MCF_SCOPE.ItemDimOf(a) == __MCF_SCOPE.ItemDimOf(b) then
                        local aDelay = tonumber(a.pickupDelay) or 0
                        if (tonumber(a.age) or 0) >= math.max(minAge, aDelay)
                            and (not settledOnly or a.settled == true) then
                            local aCount = math.max(1, math.floor(tonumber(a.count) or 1))
                            if aCount < maxStack then
                                local dx = (tonumber(a.x) or 0) - (tonumber(b.x) or 0)
                                local dy = (tonumber(a.y) or 0) - (tonumber(b.y) or 0)
                                local d2 = dx * dx + dy * dy
                                if d2 <= r2 and (best == nil or d2 < bestD2) then
                                    best, bestD2 = a, d2
                                end
                            end
                        end
                    end
                end
                if best ~= nil then
                    local bCount = math.max(1, math.floor(tonumber(b.count) or 1))
                    local aCount = math.max(1, math.floor(tonumber(best.count) or 1))
                    local moved = math.min(bCount, maxStack - aCount)
                    if moved > 0 then
                        best.count = aCount + moved
                        b.count = bCount - moved
-- 合堆把两颗的额度并到接收堆上：capacity 必须跟着抬高，
-- 否则接下来正常捡这颗会被"超过总供给"误判成重复拾取。
                        __MCF_SCOPE.Items.SyncCapacity(state, best)
                        __MCF_SCOPE.Items.SyncCapacity(state, b)
                        merged = merged + 1
                        if b.count <= 0 then
-- 整堆被吞：删共同数据（RemoveAt 一并清 byKey）+ 删本机贴图，各端同帧同果
                            __MCF_SCOPE.RemoveAt(state, i, b, "merge")
                            __MCF_SCOPE.ItemsLog(string.format(
                                "merge id=%s x%d -> id=%s item=%s target=%d total=%d",
                                tostring(b.id), bCount, tostring(best.id),
                                tostring(b.item), best.count, #state.items))
                        else
-- 部分合并：接收堆满了，剩下的留在原堆上，下一轮再找别的目标
                            __MCF_SCOPE.ItemsLog(string.format(
                                "merge id=%s x%d -> id=%s item=%s moved=%d left=%d total=%d",
                                tostring(b.id), bCount, tostring(best.id),
                                tostring(b.item), moved, b.count, #state.items))
                        end
                    end
                end
            end
        end
    end
    return merged
end
function __MCF_SCOPE.Items.Step(frame)
    return __MCF_SCOPE.WithControlFrame(1, function()
        if __MCF_SCOPE.Config.Enabled == false then return end
        local state = __MCF_SCOPE.EnsureShared()  -- 共同掉落物物理状态
        if state.lastPhysicsFrame == frame then return end
        state.lastPhysicsFrame = frame
        local frameNow = math.floor(tonumber(frame) or 0)
        __MCF_SCOPE.Items.frameNo = frameNow
        if frameNow % 10 == 0 then SweepViews(state) end
        if #state.items == 0 then return end
        local grid = __MCF_SCOPE.GridInfo()
        if grid == nil then return end
    local up = __MCF_SCOPE.UpSign()
    local dt = 1 / __MCF_SCOPE.FPS
    local gravity = tonumber(__MCF_SCOPE.Config.Gravity) or 46
    local maxFall = tonumber(__MCF_SCOPE.Config.MaxFallSpeed) or 260
    local bounce = tonumber(__MCF_SCOPE.Config.Bounce) or 0.28
    local drag = tonumber(__MCF_SCOPE.Config.Drag) or 0.82
    local size = tonumber(__MCF_SCOPE.Config.ItemSize) or 32
    local half = size * 0.5
    local lifetime = tonumber(__MCF_SCOPE.Config.LifetimeSeconds) or 0
    local frameNo = frameNow
    local checkSettled = (frameNo % 10 == 0)
-- 静止检查仅由共同物理帧决定 本地网格重建次数不能改变检查时机
-- 掉落物合堆：按 MergeIntervalFrames 节流；判定只用共同数据，各端在同一
-- 物理帧得到同一结果（确定性），移除发生在物理循环之前，不影响本轮遍历。
    local mergeEvery = math.max(1, math.floor(tonumber(__MCF_SCOPE.Config.MergeIntervalFrames) or 10))
    if frameNo % mergeEvery == 0 then
        __MCF_SCOPE.Items.MergeNearby(state, grid)
    end
-- 本机当前视图维度（需求：掉落物增加不同维度的生成渲染拾取检查）。
-- 物理判定读的是 mcf_api_IsSolidWorld / mcf_api_SurfaceAtWorld，而这两个
-- 接口查的就是 Blocks 的当前视图维度：不按维度分流，站在主世界的端会拿
-- 主世界的地形去算下界那颗掉落物的下落，直接把它推进岩体或虚空。
-- 注意到 age 仍然对所有条目累加（各端同一帧同一结果，寿命不会因为
-- "没人在那个维度"而冻结），只有地形相关的那一段按维度跳过。
    local viewDim = __MCF_SCOPE.CurrentViewDim()
    for i = #state.items, 1, -1 do
        local it = state.items[i]
        it.age = (it.age or 0) + dt
        if lifetime > 0 and it.age > lifetime then
            __MCF_SCOPE.RemoveAt(state, i, it, "expire")
        elseif __MCF_SCOPE.ItemDimOf(it) ~= viewDim then
-- 别的维度的条目：只顺手收掉可能残留的控件（切维度前画出来的那些），
-- 其余一律不碰 —— 那边地形的实心/液体判定在本机是错的。
            __MCF_SCOPE.Items.PositionView(it)
        else
            local cell = tonumber(grid.cell) or 128
            local buried = false
-- 岩浆烧毁掉落物：泡进岩浆格直接销毁（每 10 物理帧查一次，原版行为；
-- 方块数据全端一致 -> 各端同一帧得出同一结果，倒序循环中移除安全）
            local burned = false
            if frameNo % 10 == 0
                and __MCF_SCOPE.CallFramework("mcf_api_LiquidAtWorld", it.x, it.y) == "lava" then
-- 需求 m00003：物品被岩浆销毁时播"和浇灭岩浆一样"的那一声。
-- 音效系统（scripts/sound.lua）对水和岩浆是分开的，浇灭声就是
-- Conf.World.lavaQuench；S.ItemBurned 复用它并共用同一个冷却键，
-- 所以一池岩浆同时烧掉一堆东西只会嘶一声。各端在同一物理帧得出同一
-- 结论，联机时每个客户端都听得到。
                do
                    local Sound = (type(Grid) == "table") and Grid.Sound or nil
                    if type(Sound) == "table" and type(Sound.ItemBurned) == "function" then
                        MCF_Invoke(Sound.ItemBurned, it.x, it.y)
                    end
                end
                __MCF_SCOPE.RemoveAt(state, i, it, "lava")
                burned = true
            end
-- 固定每十个物理帧复核一次 避免重连端缓存重建触发独有检查
            if ((not it.settled) or checkSettled)
                and __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld", it.x, it.y) == true then
                it.vx = 0
                it.vy = 0
                local belowSolid = __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld",
                    it.x, it.y + (-up) * cell) == true
                if not belowSolid then
                    it.settled = false
                elseif __MCF_SCOPE.EjectFromSolid(it, up, cell) then
                    it.settled = false
                elseif __MCF_SCOPE.Items.LiftToTop(it, up, cell, grid) then
                    it.settled = false
                else
                    buried = true
                    it.settled = true
                end
            end
            if not buried and it.settled and checkSettled
                and not __MCF_SCOPE.HasSupport(it, up, half, grid.cell) then
                it.settled = false
                it.vy = 0
                it.vx = 0
            end
            if not burned and not it.settled then
                it.vy = (it.vy or 0) - up * gravity * dt
                local fall = -it.vy * up
                if fall > maxFall then it.vy = -up * maxFall end
                it.vx = (it.vx or 0) * (tonumber(it.drag) or drag)
                local nx = it.x + (it.vx or 0) * dt
                local solid = __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld", nx, it.y)
                if solid == true then
                    it.vx = -(it.vx or 0) * 0.25
                else
                    it.x = nx
                end
                local prevY = it.y
                local newY = it.y + (it.vy or 0) * dt
                if (newY - it.y) * up > 0
                    and __MCF_SCOPE.CallFramework("mcf_api_IsSolidWorld", it.x, newY) == true then
                    it.vy = 0
                    newY = it.y
                end
                it.y = newY
                local cellSize = tonumber(grid.cell) or 128
                local minX = grid.originX + cellSize * 0.5
                local maxX = grid.originX + (grid.columns or 1) * cellSize - cellSize * 0.5
                local minY = grid.originY + cellSize * 0.5
                local maxY = grid.originY + (grid.rows or 1) * cellSize - cellSize * 0.5
                if it.x < minX or it.x > maxX or it.y < minY or it.y > maxY then
                    it.x = math.max(minX, math.min(maxX, it.x))
                    it.y = math.max(minY, math.min(maxY, it.y))
                    it.vx = 0
                    it.vy = 0
                    it.settled = false
                    __MCF_SCOPE.Items.clampCount = (__MCF_SCOPE.Items.clampCount or 0) + 1
                    if __MCF_SCOPE.Items.clampCount <= 10 or __MCF_SCOPE.Items.clampCount % 50 == 0 then
                        __MCF_SCOPE.ItemsLog(string.format(
                            "drop pulled back inside map id=%s item=%s at=%.0f,%.0f total=%d",
                            tostring(it.id), tostring(it.item), it.x, it.y,
                            __MCF_SCOPE.Items.clampCount))
                    end
                end
                do
                    local surface = __MCF_SCOPE.CallFramework("mcf_api_SurfaceAtWorld", it.x, it.y, 1)
                    if type(surface) ~= "number" then surface = nil end
                    if surface ~= nil then
                        local landY = surface + up * half
                        local tol = math.max(1, (tonumber(grid.cell) or 128) * 0.02)
                        local wasAbove = (prevY - landY) * up >= -tol
                        local nowBelow = (landY - it.y) * up >= 0
                        if wasAbove and nowBelow then
                            it.y = landY
                            if math.abs(it.vy) > 55 then
                                it.vy = -it.vy * bounce
                            else
                                it.vy = 0
                                it.vx = 0
                                it.settled = true
                            end
                        end
                    end
                end
            end
            __MCF_SCOPE.Items.PositionView(it)
        end
    end
    end)
end
-- 生命周期
-- 游戏模式闸门：Editor 里整套脚本停摆（不初始化 / 不更新 / 不渲染 / 不吃键）
-- Skirmish / Sandbox、或多人局装了调试解锁模组时，调试快捷键才可用。
__MCF_SCOPE.MCF_MODE_DISABLED = nil
function __MCF_SCOPE.MCFCurrentMode()
    if type(GetGameMode) ~= "function" then return nil end
    local ok, mode = MCF_Invoke(GetGameMode)
    if not ok or type(mode) ~= "string" then return nil end
    return mode
end
function __MCF_SCOPE.MCFScriptDisabled()
    if __MCF_SCOPE.MCF_MODE_DISABLED == nil then
        __MCF_SCOPE.MCF_MODE_DISABLED = (__MCF_SCOPE.MCFCurrentMode() == "Editor")
    end
    return __MCF_SCOPE.MCF_MODE_DISABLED == true
end
function MCFItems.Load(gameStart)
    __MCF_SCOPE.MCF_MODE_DISABLED = nil
    if __MCF_SCOPE.MCFScriptDisabled() then return end
    __MCF_SCOPE.cachedUpSign = nil
    __MCF_SCOPE.Items.blockRevision = nil
    __MCF_SCOPE.ReloadConfig()
-- 兑换箱等床战限定物品：按本局模式挂载（重进端 data.mcfMode 已恢复；
-- 全新一局此刻 mcfMode 未定 = nil，等投票结算后由 Update 轮询挂载）。
-- 必须在 RegisterConfigured 之前应用，Load 的注册才与模式一致。
    local loadMode = (type(data) == "table") and data.mcfMode or nil
    if type(__MCF_SCOPE.Items.ApplyModeItems) == "function" then
        MCF_Invoke(__MCF_SCOPE.Items.ApplyModeItems, loadMode)
    end
    __MCF_SCOPE.Items.modeItemsApplied = loadMode
    __MCF_SCOPE.ItemsLog(string.format(
        "physics gravity=%.1f maxFall=%.1f pop=%.1f bounce=%.2f drag=%.2f itemSize=%.1f",
        tonumber(__MCF_SCOPE.Config.Gravity) or 0, tonumber(__MCF_SCOPE.Config.MaxFallSpeed) or 0,
        tonumber(__MCF_SCOPE.Config.SpawnPopSpeed) or 0, tonumber(__MCF_SCOPE.Config.Bounce) or 0,
        tonumber(__MCF_SCOPE.Config.Drag) or 0, tonumber(__MCF_SCOPE.Config.ItemSize) or 0))
    if gameStart == true then
        __MCF_SCOPE.WithControlFrame(1, function()
            for _, name in pairs(__MCF_SCOPE.Items.views) do
                if type(DeleteControl) == "function" then MCF_Invoke(DeleteControl, "", name) end
            end
        end)
        __MCF_SCOPE.Items.views = {}
-- id 从 1 重新开始，补建计数也要清零，否则上一局试满 120 次的 id 会挡住这一局
        __MCF_SCOPE.Items.repairTries = {}
-- 贴图账本同样按 id 记，新一局必须清空（否则新控件会拿上一局的账继续比对）
        __MCF_SCOPE.Items.viewSprites = {}
-- 上一局排队的"待补删控件名"必须清掉：id 从 1 重来，名字会重复，
-- 不清就可能把这一局刚建好的同名控件又删掉（画面上一颗都不剩）。
        __MCF_SCOPE.Items.pendingDel = {}
    end
    __MCF_SCOPE.EnsureShared()
    local state = __MCF_SCOPE.EnsureShared()
-- ★ 顺序（现场问题 m00003）：**先注册物品，再建掉落物控件**。
-- 这一段原来在下面 RegisterConfigured/SyncItems 之前，重进 / 中途加入时
-- Items.items 还是空的 → SpriteFor() 只能返回兜底贴图 MCF_GRID_TEX，
-- 地上那颗掉落物就变成一块白色方块，而且之后再也不会自己修回来。
-- 控件建好以后靠 Items.viewSprites 记账，PositionView 每帧核对一次贴图。
-- 先注册配置表里显式列出的物品（纯物品 / 掉落物不是方块的物品），
-- 再从方块系统同步一遍掉落物定义，两边都是幂等的。
-- 维度拓展的方块可能已经在本进程的前一局注册过（方块表进程级常驻），
-- 这里先补一次维度物品，再统一注册；第一局则由 Update 的轮询补挂。
    if type(__MCF_SCOPE.Items.ApplyDimItems) == "function" then
        MCF_Invoke(__MCF_SCOPE.Items.ApplyDimItems)
    end
    local configured = __MCF_SCOPE.Items.RegisterConfigured()
    local n = __MCF_SCOPE.Items.SyncItems()
    for i = 1, #state.items do
        local it = state.items[i]  -- 已恢复的共同掉落状态 Load 只重建本机显示
        if __MCF_SCOPE.Items.views[it.id] == nil then __MCF_SCOPE.CreateView(it) end
    end
-- 把内置物品登记进统一注册器：外部模组查 mcf_registry_list("item") 就能看到
-- 全部条目；要改某件内置物品就 mcf_register_item{ id="wooden_sword",
-- override=true, damage=9 }。这里只登记不重放，避免二次注册。
    if type(MCFRegistry) == "table" and type(MCFRegistry.Internal) == "table"
        and type(MCFRegistry.Internal.ImportMany) == "function" then
        local list = {}
        local i
        for i = 1, #__MCF_SCOPE.Items.itemOrder do
            local def = __MCF_SCOPE.Items.items[__MCF_SCOPE.Items.itemOrder[i]]
            if type(def) == "table" then list[#list + 1] = def end
        end
        local stats = MCF_Invoke(MCFRegistry.Internal.ImportMany, "item", list, "builtin")
        if type(stats) == "table" then
            __MCF_SCOPE.ItemsLog(string.format("registry import items ok=%d failed=%d",
                tonumber(stats.added) or 0, tonumber(stats.failed) or 0))
        end
    end
    __MCF_SCOPE.ItemsLog("event target=" .. MCF_Target("_mcf_items") .. " path=" .. __MCF_SCOPE.SID.Join("modules/items"))
    __MCF_SCOPE.ItemsLog("loaded v" .. __MCF_SCOPE.Items.version .. " merged=" .. tostring(n)
        .. " configured=" .. tostring(configured)
        .. " defined=" .. tostring(#__MCF_SCOPE.Items.itemOrder))
end
function MCFItems.Update(frame)
    if __MCF_SCOPE.MCFScriptDisabled() then return end
-- 维度物品延迟挂载：_MCF_nether / _MCF_end 在自己的物理帧里注册方块，
-- 晚于本模块 Load。每 25 帧探一次，拓展就绪就把对应物品补进配置表并注册；
-- 没装拓展就永远不挂载（JEI / 背包不会出现贴着缺失贴图的条目）。
    if frame % 25 == 0 and type(__MCF_SCOPE.Items.ApplyDimItems) == "function" then
        local okDim, added, names = MCF_Invoke(__MCF_SCOPE.Items.ApplyDimItems)
        if okDim and (tonumber(added) or 0) > 0 then
            if type(__MCF_SCOPE.Items.RegisterConfigured) == "function" then
                MCF_Invoke(__MCF_SCOPE.Items.RegisterConfigured)
            end
-- 新挂载的物品补进统一注册器（外部模组查 mcf_registry_list("item") 用）
            if type(MCFRegistry) == "table" and type(MCFRegistry.Internal) == "table"
                and type(MCFRegistry.Internal.ImportMany) == "function"
                and type(names) == "table" then
                local list = {}
                for i = 1, #names do
                    local def = __MCF_SCOPE.Items.items[names[i]]
                    if type(def) == "table" then list[#list + 1] = def end
                end
                if #list > 0 then
                    MCF_Invoke(MCFRegistry.Internal.ImportMany, "item", list, "builtin")
                end
            end
            __MCF_SCOPE.ItemsLog("dimension items attached: " .. tostring(added))
        end
    end
-- 兑换箱等床战限定物品：模式结算（开局投票）晚于物品模块加载——
-- data.mcfMode 变更时重挂载并补注册（RegisterConfigured 幂等）；非床战局摘除。
-- modeItemsApplied 只做本机去重（同一值不重复应用），不写 data。
    local modeNow = (type(data) == "table") and data.mcfMode or nil
    if modeNow ~= __MCF_SCOPE.Items.modeItemsApplied then
        __MCF_SCOPE.Items.modeItemsApplied = modeNow
        if type(__MCF_SCOPE.Items.ApplyModeItems) == "function" then
            MCF_Invoke(__MCF_SCOPE.Items.ApplyModeItems, modeNow)
        end
        if modeNow == "bedwars" then
            if type(__MCF_SCOPE.Items.RegisterConfigured) == "function" then
                MCF_Invoke(__MCF_SCOPE.Items.RegisterConfigured)
            end
-- 把新挂载的兑换箱补进统一注册器（外部模组查 mcf_registry_list("item") 用）
            if type(MCFRegistry) == "table" and type(MCFRegistry.Internal) == "table"
                and type(MCFRegistry.Internal.ImportMany) == "function" then
                local list = {}
                for name in pairs(__MCF_SCOPE.Config.BedwarsItems) do
                    local def = __MCF_SCOPE.Items.items[name]
                    if type(def) == "table" then list[#list + 1] = def end
                end
                if #list > 0 then
                    MCF_Invoke(MCFRegistry.Internal.ImportMany, "item", list, "builtin")
                end
            end
        end
    end
    MCF_Invoke(__MCF_SCOPE.Items.FlushOutbox)
    local ok, err = MCF_Invoke(__MCF_SCOPE.Items.Step, frame)
    if not ok then __MCF_SCOPE.ItemsLog("step failed: " .. tostring(err)) end
    if frame % 100 == 0 then
-- 诊断：每 4 秒一行，数据里还剩几颗 / 画面上有几个控件 / 排队待删几个
        local st = __MCF_SCOPE.EnsureShared()
        local nv = 0
        for _ in pairs(__MCF_SCOPE.Items.views) do nv = nv + 1 end
        local np = 0
        if type(__MCF_SCOPE.Items.pendingDel) == "table" then np = #__MCF_SCOPE.Items.pendingDel end
        __MCF_SCOPE.ItemsLog(string.format("state frame=%d items=%d views=%d pendingDel=%d",
            frame, #st.items, nv, np))
        __MCF_SCOPE.Items.SyncItems()
    end
end
function MCFItems.OnRestart()
    if __MCF_SCOPE.MCFScriptDisabled() then return end
    __MCF_SCOPE.Items.Clear()
end
-- 显示帧补建（V0.1.5 原版没有这一节，逻辑上只是"补"，不改生成/物理）
function __MCF_SCOPE.RepairViews(budget)
    if type(AddSpriteControl) ~= "function" then return 0 end
-- ① 先把物理帧里"删过但可能没删掉"的控件补删一遍（每帧最多 16 个）
    local q = __MCF_SCOPE.Items.pendingDel
    if type(q) == "table" and #q > 0 then
        local live = nil
        local drained = 0
        while #q > 0 and drained < 16 do
            local name = table.remove(q, 1)
            drained = drained + 1
            if name ~= nil then
                if live == nil then
                    live = {}
                    for _, n in pairs(__MCF_SCOPE.Items.views) do live[n] = true end
                end
                if not live[name] and type(DeleteControl) == "function" then
                    __MCF_SCOPE.WithControlFrame(1, function() MCF_Invoke(DeleteControl, "", name) end)
                end
            end
        end
    end
-- ①-b 待确认删除：每帧复核这些控件是否真没了，没没就再删一次
    local stale = __MCF_SCOPE.Items.stale
    if type(stale) == "table" then
        local budgetDel = 24
        for name, tries in pairs(stale) do
            if budgetDel <= 0 then break end
            budgetDel = budgetDel - 1
            local exists = true
            if type(ControlExists) == "function" then
                local okE, resE = MCF_Invoke(ControlExists, "", name)
                exists = (okE and resE == true)
            end
            if (not exists) or (tonumber(tries) or 0) >= 600 then
                stale[name] = nil
            else
                stale[name] = (tonumber(tries) or 0) + 1
                __MCF_SCOPE.WithControlFrame(1, function() MCF_Invoke(DeleteControl, "", name) end)
            end
        end
    end
    if type(data) ~= "table" or type(data.mcfItems) ~= "table" then return 0 end
    local state = data.mcfItems
    if type(state.items) ~= "table" then return 0 end
    local tries = __MCF_SCOPE.Items.repairTries
    if type(tries) ~= "table" then tries = {}; __MCF_SCOPE.Items.repairTries = tries end
    local n = 0
    for i = 1, #state.items do
        if n >= budget then break end
        local it = state.items[i]
        if type(it) == "table" and it.id ~= nil and __MCF_SCOPE.Items.views[it.id] == nil then
            local name = __MCF_SCOPE.ViewName(it.id)
-- ① 先确认引擎里到底有没有：创建时返回 false 但控件其实建成了，
-- 就把名字补进 Items.views，绝不重复删/建（否则会闪、会看着像"删了上一颗"）。
            local exists = false
            if type(ControlExists) == "function" then
                local okE, resE = MCF_Invoke(ControlExists, "", name)
                if okE and resE then exists = true end
            end
            if exists then
                __MCF_SCOPE.Items.views[it.id] = name
                __MCF_SCOPE.Items.PositionView(it, true)
            else
-- ② 真的没有才补建；同一颗最多试 120 次（约 2 秒），之后放弃，
-- 避免引擎始终拒绝时每帧狂删狂建。
                local t = tonumber(tries[it.id]) or 0
                if t < 120 then
                    tries[it.id] = t + 1
                    __MCF_SCOPE.CreateView(it)
                    n = n + 1
                end
            end
        end
    end
    return n
end
-- 模组自己的显示帧回调（引擎若派发就直接生效）
function MCFItems.OnDraw(timeDelta)
    if __MCF_SCOPE.MCFScriptDisabled() then return end
    MCF_Invoke(__MCF_SCOPE.RepairViews, 4)
end
-- 框架入口：_MCF 的 OnDraw 也会调这个，两条通道走同一份补建逻辑
function mcf_items_on_draw()
    return __MCF_SCOPE.RepairViews(4)
end
