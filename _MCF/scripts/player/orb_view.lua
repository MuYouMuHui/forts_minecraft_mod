-- 控件仅表示本机镜头内的经验球；插值端点来自最近一次共同移动。
local O = Grid.ExperienceOrbs
local cfg = Grid.ExpConfig.Orbs
local V = {}
O.View = V
local slots, byId, moving = {}, {}, {}
local lastDim, lastRefresh
local function world(fn) -- 恢复调用前的控件坐标系
    local previous = GetControlFrame()
    if previous == 1 then return fn() end
    SetControlFrame(1)
    local ok, err = pcall(fn)
    SetControlFrame(previous)
    if not ok then error(err) end
end
local function place(slot, x, y) -- 仅在坐标变化时刷新引擎控件
    if slot.x == x and slot.y == y then return end
    slot.x, slot.y = x, y
    SetControlAbsolutePos("", slot.name, { x = x, y = y, z = cfg.Z })
end
function V.Load() -- 开局建立有界世界控件池
    if type(AddSpriteControl) ~= "function" or type(GetControlFrame) ~= "function" then return end
    world(function()
        for i = 1, cfg.ViewLimit do
            local name = "MCF_XP_ORB_" .. i
            if not ControlExists("", name) then
                AddSpriteControl("", name, "MCF_XP_ORB", ANCHOR_CENTER_CENTER or 0,
                    { x = cfg.Size, y = cfg.Size, z = 0 }, { x = 0, y = 0, z = cfg.Z }, true)
            end
            ShowControl("", name, false)
            slots[i] = { name = name }
        end
    end)
    byId, moving, lastDim, lastRefresh = {}, {}, nil, nil
end
function V.Remove(id) -- 回收已消失或离开视口的控件
    local s = byId[id]
    if not s then return end
    if GetControlFrame() == 1 then ShowControl("", s.name, false)
    else world(function() ShowControl("", s.name, false) end) end
    moving[id], byId[id], s.id = nil, nil, nil
end
function V.Reset() -- 定位或换局后废弃插值端点
    for id in pairs(byId) do V.Remove(id) end
    lastDim, lastRefresh = nil, nil
end
function V.Cleanup() -- 离局释放本机控件
    if #slots > 0 then world(function()
        for i = 1, #slots do DeleteControl("", slots[i].name) end
    end) end
    slots, byId, moving, lastDim, lastRefresh = {}, {}, {}, nil, nil
end
function V.Move(id, x, y) -- 从屏幕当前坐标向最新物理坐标插值
    local s = byId[id]
    if not s then return end
    s.startX, s.startY, s.endX, s.endY, s.elapsed = s.x, s.y, x, y, 0
    moving[id] = s
end
function V.Refresh(frame) -- 低频绑定可见区域，远处球保留共同状态
    if #slots == 0 or type(GetCamera) ~= "function" then return end
    local state = data.mcfExperienceOrbs
    if state and state.count == 0 and not next(byId) then return end
    local dim = tonumber(Blocks and Blocks.viewDim) or 0
    if lastDim == dim and lastRefresh and frame >= lastRefresh and frame - lastRefresh < cfg.ViewFrames then return end
    lastDim, lastRefresh = dim, frame
    local camera = GetCamera()
    if not camera or not camera.MinX then return end
    local seen, visible = {}, {}
    O.VisitView(dim, camera, function(orb, x, y)
        seen[orb.id] = true
        visible[#visible + 1] = { id = orb.id, x = x, y = y }
        return #visible < #slots
    end)
    world(function()
        for id in pairs(byId) do if not seen[id] then V.Remove(id) end end
        local free = 1
        for i = 1, #visible do
            local p = visible[i]
            if not byId[p.id] then
                while slots[free].id do free = free + 1 end
                local s = slots[free]
                s.id, byId[p.id] = p.id, s
                place(s, p.x, p.y)
                ShowControl("", s.name, true)
                free = free + 1
            end
        end
    end)
end
function V.Draw(delta) -- 显示帧只处理正在插值的本机控件
    if not next(moving) then return end
    world(function()
        for id, s in pairs(moving) do
            s.elapsed = s.elapsed + math.max(0, tonumber(delta) or 0)
            local t = math.min(1, s.elapsed * 25 / math.max(1, cfg.StepFrames))
            place(s, s.startX + (s.endX - s.startX) * t, s.startY + (s.endY - s.startY) * t)
            if t == 1 then moving[id] = nil end
        end
    end)
end
