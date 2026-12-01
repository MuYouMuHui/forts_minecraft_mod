-- 物理帧持有经验球真值；空间索引可从存档重建。
local O = {}
Grid.ExperienceOrbs = O
local cfg = Grid.ExpConfig.Orbs
local root, columns, liveKeys, cell, deadlines, lastSweep
local floor, sqrt = math.floor, math.sqrt
local function finite(n) -- 有限世界坐标
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end
local function cellOf(value) -- 固定点坐标转空间桶
    return floor(value / cell)
end
local function bucket(dim, cx, cy, create) -- 只为有球的位置分配索引
    local plane = columns[dim]
    if not plane and create then plane = {}; columns[dim] = plane end
    local col = plane and plane[cx]
    if not col and create then col = {}; plane[cx] = col end
    local list = col and col[cy]
    if not list and create then list = {}; col[cy] = list end
    return list
end
local function unlink(orb, cx, cy) -- 回收空桶并避免索引随路线增长
    local plane = columns[orb.dim]
    local col = plane[cx]
    local list = col[cy]
    list[orb.id] = nil
    if next(list) == nil then col[cy] = nil end
    if next(col) == nil then plane[cx] = nil end
    if next(plane) == nil then columns[orb.dim] = nil end
end
local function insert(orb) -- 加入派生空间索引
    bucket(orb.dim, cellOf(orb.x), cellOf(orb.y), true)[orb.id] = orb
    if orb.key then liveKeys[orb.key] = orb.id end
end
-- 到期帧随实体存档，按帧分桶的索引可在恢复时重建。
local function trackExpiry(orb)
    local due = orb.expires
    local batch = deadlines[due] or {}
    batch[orb.id], deadlines[due] = true, batch
end
-- ★ 实体编号换代（同步规范 §7.8 长局）：nextId 只增不减，一局打几十万帧后
--   id 会飘到浮点整数不可精确表示的区间（2^53 之后相邻 id 相等），
--   于是两颗球撞成同一个 id、生成 / 销毁互相顶掉。这里封顶回卷，
--   回卷后跳过仍在地面上的 id，保证不撞号。
local function nextOrbId()
    local cap = 16000000
    local id = math.floor(tonumber(root.nextId) or 1)
    if id < 1 then id = 1 end
    if id > cap then id = 1 end
    local guard = 0
    while root.live[id] and guard < 4096 do
        id = id + 1
        if id > cap then id = 1 end
        guard = guard + 1
    end
    if root.live[id] then return nil end -- 满号：本次放弃生成，等有位置再说
    root.nextId = id + 1
    return id
end
function O.Spawn(amount, x, y, dim, key, owner) -- 共同事件生成，旧物品入口也转入这里
    amount, x, y, dim = tonumber(amount), tonumber(x), tonumber(y), tonumber(dim) or 0
    if not root or Grid.ExpConfig.Enabled == false or not finite(amount) or amount < 1
        or not finite(x) or not finite(y) or not finite(dim) then return false end
    if key == "" then key = nil end
    if key and (liveKeys[key] or root.retired[key]) then return false end
    local id = nextOrbId()
    if not id then return false end
    local now = floor(tonumber(data.mcfFrame) or lastSweep or 0)
    local orb = { id = id, amount = floor(amount), dim = floor(dim), key = key, owner = owner,
        expires = now + cfg.LifetimeFrames,
        x = floor(x * cfg.Precision + 0.5), y = floor(y * cfg.Precision + 0.5) }
    root.live[id] = orb
    root.count = root.count + 1
    insert(orb)
    trackExpiry(orb)
    return true, orb
end
local function migrate() -- 只迁移地上尚可认领的余额，退役旧认领编号
    local old = data.mcfItems
    if root.migrated then return end
    if type(old) == "table" and type(old.items) == "table" then
        old.taken = old.taken or {}
        for i = #old.items, 1, -1 do
            local it = old.items[i]
            if it.item == "experience_orb" then
                local amount = math.max(0, floor(tonumber(it.count) or 0))
                local cap = old.capacity and old.capacity[it.id]
                if cap then amount = math.min(amount, cap - (old.consumed and old.consumed[it.id] or 0)) end
                if not old.taken[it.id] and amount > 0 then
                    local key = it.key or ("legacy_orb_" .. it.id)
                    if not liveKeys[key] and not O.Spawn(amount, it.x, it.y, it.dim, key) then return end
                end
                old.taken[it.id] = true
                if it.key and old.byKey then old.byKey[it.key] = nil end
                if MCFModules.items and MCFModules.items.DeleteView then MCFModules.items.DeleteView(it.id) end
                table.remove(old.items, i)
            end
        end
    end
    root.migrated = true
end
local inventoryGroups = { "slots", "craftSlots", "benchSlots", "offhand", "cursors" }
local function migrateInventory()
    if root.bagsMigrated or Grid.ExpConfig.Enabled == false then return end
    local players = data.mcfPlayers and data.mcfPlayers.byId
    if not players then return end
    local complete = true
    for pid, rec in MCF_SortedPairs(players) do
        local changed = false
        for i = 1, #inventoryGroups do
            local group = rec[inventoryGroups[i]]
            if type(group) == "table" then
                for slot, entry in MCF_SortedPairs(group) do
                    if type(entry) == "table" and entry.item == "experience_orb" then
                        local count = math.floor(tonumber(entry.count) or 0)
                        local key = "legacy_bag_" .. pid .. "_" .. i .. "_" .. slot
                        if count <= 0 or liveKeys[key] or root.retired[key]
                            or O.Spawn(count, rec.x, rec.y, rec.worldIndex or 0, key, tonumber(pid)) then
                            group[slot] = nil
                            changed = true
                        else
                            complete = false
                        end
                    end
                end
            end
        end
        if changed then MCFNet.Aggregate(rec); MCFNet.BumpInventory(rec) end
    end
    root.bagsMigrated = complete
end
function O.Bind(frame) -- 首个物理帧绑定恢复的基线
    local unit = math.max(1, tonumber(Grid.config.CellSize) or 128)
    cell = math.max(1, floor(cfg.Radius * unit * cfg.Precision + 0.5))
    frame = floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    root = data.mcfExperienceOrbs or { live = {}, nextId = 1, retired = {}, expiry = {} }
    data.mcfExperienceOrbs = root
    columns, liveKeys, deadlines, lastSweep = {}, {}, {}, nil
    root.count = 0
    for _, orb in pairs(root.live) do
        orb.expires = orb.expires or (frame + cfg.LifetimeFrames)
        trackExpiry(orb)
        insert(orb)
        root.count = root.count + 1
    end
    migrate()
    migrateInventory()
end
function O.Detach() -- 离局或回放定位时释放本机引用
    root, columns, liveKeys, deadlines, lastSweep = nil, nil, nil, nil, nil
end
function O.VisitView(dim, camera, visit) -- 相机只决定绘制候选
    local plane = columns and columns[dim]
    if not plane then return end
    local x0, x1 = cellOf(camera.MinX * cfg.Precision), cellOf(camera.MaxX * cfg.Precision)
    local y0, y1 = cellOf(camera.MinY * cfg.Precision), cellOf(camera.MaxY * cfg.Precision)
    for cx, col in pairs(plane) do
        if cx >= x0 and cx <= x1 then
            for cy, list in pairs(col) do
                if cy >= y0 and cy <= y1 then
                    for _, orb in pairs(list) do
                        local x, y = orb.x / cfg.Precision, orb.y / cfg.Precision
                        if x >= camera.MinX and x <= camera.MaxX and y >= camera.MinY and y <= camera.MaxY
                            and visit(orb, x, y) == false then return end
                    end
                end
            end
        end
    end
end
local function candidatesFor(rec, pid, targets, distances, ids) -- 同维度九宫格，等距按稳定玩家号裁决
    local px, py = floor(rec.x * cfg.Precision + 0.5), floor(rec.y * cfg.Precision + 0.5)
    local cx, cy, dim = cellOf(px), cellOf(py), tonumber(rec.worldIndex) or 0
    for x = cx - 1, cx + 1 do
        for y = cy - 1, cy + 1 do
            local list = bucket(dim, x, y, false)
            if list then
                for id, orb in pairs(list) do
                    local dx, dy = px - orb.x, py - orb.y
                    local d2 = dx * dx + dy * dy
                    if (not orb.owner or orb.owner == pid) and d2 <= cell * cell and (not targets[id] or d2 < distances[id]
                        or (d2 == distances[id] and pid < targets[id])) then
                        if not targets[id] then ids[#ids + 1] = id end
                        targets[id], distances[id] = pid, d2
                    end
                end
            end
        end
    end
end
local function remove(orb, frame) -- 保留覆盖旧生成协议有效期的去重键
    unlink(orb, cellOf(orb.x), cellOf(orb.y))
    local batch = deadlines[orb.expires]
    if batch then
        batch[orb.id] = nil
        if next(batch) == nil then deadlines[orb.expires] = nil end
    end
    root.live[orb.id] = nil
    root.count = root.count - 1
    if orb.key then
        liveKeys[orb.key] = nil
        local expires = frame + cfg.ReplayWindow
        root.retired[orb.key] = expires
        local queue = root.expiry[expires] or {}
        queue[#queue + 1] = orb.key
        root.expiry[expires] = queue
    end
    if O.View then pcall(O.View.Remove, orb.id) end
end
local function drain(due, frame)
    local keys = root.expiry[due]
    if keys then
        for i = 1, #keys do
            if root.retired[keys[i]] == due then root.retired[keys[i]] = nil end
        end
        root.expiry[due] = nil
    end
    local ids = deadlines[due]
    if ids then
        deadlines[due] = nil
        for id in MCF_SortedPairs(ids) do remove(root.live[id], frame) end
    end
end
-- 连续物理帧直接查桶，恢复时补收越过的到期桶。
local function sweep(frame)
    if lastSweep and frame == lastSweep + 1 then
        drain(frame, frame)
    else
        local dueFrames = {}
        for due in pairs(deadlines) do if due <= frame then dueFrames[due] = true end end
        for due in pairs(root.expiry) do if due <= frame then dueFrames[due] = true end end
        for due in MCF_SortedPairs(dueFrames) do drain(due, frame) end
    end
    lastSweep = frame
end
function O.Update(frame) -- 每个玩家在同一接触帧只结算一次
    if not root or root ~= data.mcfExperienceOrbs then O.Bind(frame) end
    if lastSweep == frame or (root.lastFrame and frame < root.lastFrame) then return end
    sweep(frame)
    if root.lastFrame == frame then return end
    if (not root.bagsMigrated or not root.migrated) and frame % 25 == 0 then migrate(); migrateInventory() end
    if root.count == 0 or Grid.ExpConfig.Enabled == false then return end
    local players = data.mcfPlayers and data.mcfPlayers.byId
    if not players then return end
    root.lastFrame = frame
    local targets, distances, ids = {}, {}, {}
    for key, rec in pairs(players) do
        local pid = tonumber(key)
        if pid and finite(rec.x) and finite(rec.y) and not rec.parked and MCFNet.Alive(pid) then
            candidatesFor(rec, pid, targets, distances, ids)
        end
    end
    table.sort(ids)
    local batches = {}
    local unit = cfg.Precision * Grid.config.CellSize
    local contact = cfg.ContactRadius * unit
    for i = 1, #ids do
        local id = ids[i]
        local orb, pid = root.live[id], targets[id]
        local rec = MCFNet.Canonical(pid)
        local distance = sqrt(distances[id])
        if distance > contact then
            local px, py = floor(rec.x * cfg.Precision + 0.5), floor(rec.y * cfg.Precision + 0.5)
            local near = math.max(0, math.min(1, (cell - distance) / math.max(1, cell - contact)))
            local blend = near * near * (3 - 2 * near)
            local speed = cfg.MinSpeed + (cfg.MaxSpeed - cfg.MinSpeed) * blend
            -- 给两个坐标的取整留一个固定点单位，斜向步长也受同一上限约束。
            local step = math.min(distance, speed * unit / 25, math.max(0, cfg.MaxStepCells * unit - 1))
            local cx, cy = cellOf(orb.x), cellOf(orb.y)
            orb.x = floor(orb.x + (px - orb.x) * step / distance + 0.5)
            orb.y = floor(orb.y + (py - orb.y) * step / distance + 0.5)
            if cx ~= cellOf(orb.x) or cy ~= cellOf(orb.y) then unlink(orb, cx, cy); insert(orb) end
            if O.View then O.View.Move(id, orb.x / cfg.Precision, orb.y / cfg.Precision) end
            local dx, dy = px - orb.x, py - orb.y
            distances[id] = dx * dx + dy * dy
        end
        if distances[id] <= contact * contact then
            local batch = batches[pid] or { amount = 0, ids = {} }
            batch.amount = batch.amount + orb.amount
            batch.ids[#batch.ids + 1] = id
            batches[pid] = batch
        end
    end
    for pid, batch in MCF_SortedPairs(batches) do
        local rec = MCFNet.Canonical(pid)
        local token = "orb_" .. batch.ids[1] .. "_" .. frame .. "_" .. pid
        if Grid.BedWarsExp.Credit(pid, batch.amount, 0, rec.x, rec.y, token) then
            for i = 1, #batch.ids do remove(root.live[batch.ids[i]], frame) end
            -- 拾取幂等由实体退役和帧水位保证，无需将每次内部批次永久留档。
            data.mcfBWExpTokens[token] = nil
        end
    end
end

-- 旧末影箱按拥有者恢复，公共容器在箱体所在格释放余额。
function mcf_xp_migrate_container(job, count, col, row, dim)
    if not root or not Grid.ExpConfig.Enabled then return false end
    local key = "legacy_container_" .. job.kind .. "_" .. job.key .. "_" .. job.slot
    if liveKeys[key] or root.retired[key] then return true end
    local x, y, owner
    if job.kind == "E" then
        owner = tonumber(job.key)
        local rec = owner and MCFNet.Canonical(owner)
        if not rec or not MCFNet.Alive(owner) or rec.parked then return false end
        x, y, dim = rec.x, rec.y, rec.worldIndex or 0
    else
        if not Grid.Grid or not Grid.Grid.WorldFromCell or col == nil or row == nil then return false end
        x, y = Grid.Grid.WorldFromCell(col, row)
    end
    return O.Spawn(count, x, y, dim, key, owner) == true
end
