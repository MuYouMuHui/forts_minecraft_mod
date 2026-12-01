-- 物理帧持有经验球真值；空间索引可从存档重建。
local O = {}
Grid.ExperienceOrbs = O
local cfg = Grid.ExpConfig.Orbs
local root, columns, liveKeys, cell, stepFrames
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
function O.Spawn(amount, x, y, dim, key, owner) -- 共同事件生成，旧物品入口也转入这里
    amount, x, y, dim = tonumber(amount), tonumber(x), tonumber(y), tonumber(dim) or 0
    if not root or Grid.ExpConfig.Enabled == false or not finite(amount) or amount < 1
        or not finite(x) or not finite(y) or not finite(dim) then return false end
    if key == "" then key = nil end
    if key and (liveKeys[key] or root.retired[key]) then return false end
    local id = root.nextId
    local orb = { id = id, amount = floor(amount), dim = floor(dim), key = key, owner = owner,
        x = floor(x * cfg.Precision + 0.5), y = floor(y * cfg.Precision + 0.5) }
    root.nextId = id + 1
    root.live[id] = orb
    root.count = root.count + 1
    insert(orb)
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
function O.Bind() -- 首个物理帧绑定恢复的基线
    local unit = math.max(1, tonumber(Grid.config.CellSize) or 128)
    cell = math.max(1, floor(cfg.Radius * unit * cfg.Precision + 0.5))
    stepFrames = math.max(1, floor(cfg.StepFrames))
    root = data.mcfExperienceOrbs or { live = {}, nextId = 1, retired = {}, expiry = {} }
    data.mcfExperienceOrbs = root
    columns, liveKeys = {}, {}
    root.count = 0
    for _, orb in pairs(root.live) do insert(orb); root.count = root.count + 1 end
    migrate()
    migrateInventory()
end
function O.Detach() -- 离局或回放定位时释放本机引用
    root, columns, liveKeys = nil, nil, nil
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
    if O.View then O.View.Remove(orb.id) end
end
function O.Update(frame) -- 限频吸附；每个玩家每个接触帧只入账一次
    if not root or root ~= data.mcfExperienceOrbs then O.Bind() end
    if (not root.bagsMigrated or not root.migrated) and frame % 25 == 0 then migrate(); migrateInventory() end
    local expired = root.expiry[frame]
    if expired then
        for i = 1, #expired do root.retired[expired[i]] = nil end
        root.expiry[frame] = nil
    end
    if frame % stepFrames ~= 0 or root.lastFrame == frame or root.count == 0
        or Grid.ExpConfig.Enabled == false then return end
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
        local proximity = 1 - distance / cell
        local speed = cfg.MinSpeed + (cfg.MaxSpeed - cfg.MinSpeed) * proximity * proximity
        local step = speed * unit * stepFrames / 25
        if distance <= contact + step then
            local batch = batches[pid] or { amount = 0, ids = {} }
            batch.amount = batch.amount + orb.amount
            batch.ids[#batch.ids + 1] = id
            batches[pid] = batch
        else
            local cx, cy = cellOf(orb.x), cellOf(orb.y)
            local px, py = floor(rec.x * cfg.Precision + 0.5), floor(rec.y * cfg.Precision + 0.5)
            orb.x = floor(orb.x + (px - orb.x) * step / distance + 0.5)
            orb.y = floor(orb.y + (py - orb.y) * step / distance + 0.5)
            if cx ~= cellOf(orb.x) or cy ~= cellOf(orb.y) then unlink(orb, cx, cy); insert(orb) end
            if O.View then O.View.Move(id, orb.x / cfg.Precision, orb.y / cfg.Precision) end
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
