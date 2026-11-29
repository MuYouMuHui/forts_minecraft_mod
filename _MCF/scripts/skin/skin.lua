-- skin/skin.lua —— 皮肤**框架**（注册表 + 校验 + 换算）
MCFActors = MCFActors or {}
MCFActors.Skin = {}
local Skin = MCFActors.Skin
-- 引擎常量（一般不用改）
-- 世界单位 / 像素（引擎的 View.PixelWorldSize）
Skin.PX_WORLD = 0.375
-- 世界单位 / 格（Grid.config.CellSize）
Skin.CELL_WORLD = 128
-- 模型默认画布高度（像素）
Skin.CANVAS_PX = 128
-- 默认身高（格）
Skin.HEIGHT = 1.8
-- 注册表
Skin.models = {}  -- id -> def
Skin.ids = {}  -- 注册顺序
Skin.DEFAULT = nil  -- 默认模型 id（第一个注册的自动成为默认）
-- 前向声明：把 "id" / def 表 / nil 统一解析成 def 表
-- 这样 Validate / RestPose / EffectSizes / PartNames 既能传 id 也能传表
local Resolve
-- 注册
local PART_DEFAULTS = {
    swing = 1,
    up = false,
}
-- 自动推导 order：根部件在前，然后按父链深度排序
local function DeriveOrder(parts)
    local depth = {}
    local function depthOf(name, guard)
        if depth[name] ~= nil then return depth[name] end
        guard = guard or {}
        if guard[name] then return 0 end
        guard[name] = true
        local d = parts[name]
        local v = 0
        if d ~= nil and d.parent ~= nil and parts[d.parent] ~= nil then
            v = depthOf(d.parent, guard) + 1
        end
        depth[name] = v
        return v
    end
    local names = {}
    for name in pairs(parts) do
        depthOf(name)
        names[#names + 1] = name
    end
    table.sort(names, function(a, b)
        if depth[a] ~= depth[b] then return depth[a] < depth[b] end
        return a < b
    end)
    return names
end
-- 注册一个模型；返回 def（失败返回 nil, 原因）
function Skin.Register(def)
    if type(def) ~= "table" then return nil, "def must be a table" end
    local id = def.id
    if type(id) ~= "string" or id == "" then return nil, "missing id" end
    if type(def.parts) ~= "table" then return nil, "missing parts" end
-- 补默认值（不改调用方的表，复制一份）
    local out = {}
    for k, v in pairs(def) do out[k] = v end
    out.id = id
    out.name = def.name or id
    out.height = tonumber(def.height) or Skin.HEIGHT
    out.canvasPx = tonumber(def.canvasPx) or Skin.CANVAS_PX
-- 部件补默认
    local parts = {}
    local count = 0
    for name, src in pairs(def.parts) do
        if type(src) == "table" then
            local p = {}
            for k, v in pairs(PART_DEFAULTS) do p[k] = v end
            for k, v in pairs(src) do p[k] = v end
            p.name = name
            p.len = tonumber(p.len) or 0.5
            p.w = tonumber(p.w) or p.len
            parts[name] = p
            count = count + 1
        end
    end
    if count == 0 then return nil, "parts is empty" end
    out.parts = parts
-- 顺序
    out.order = def.order or DeriveOrder(parts)
    out.drawOrder = def.drawOrder or out.order
    out.partNames = def.partNames or out.order
-- 保存
    if Skin.models[id] == nil then
        Skin.ids[#Skin.ids + 1] = id
    end
    Skin.models[id] = out
-- 默认皮肤只从"面板可见"的模型里产生：村民等 NPC（panelHidden）注册得更早时
-- 不能顶掉玩家的默认外观，否则新玩家会直接变成一只村民
    if Skin.DEFAULT == nil and out.panelHidden ~= true then Skin.DEFAULT = id end
    return out
end
-- 查询
-- 按 id 取模型；id 为 nil 时返回默认模型
function Skin.Get(id)
    if id == nil then return Skin.Default() end
    return Skin.models[id]
end
-- 默认模型
function Skin.Default()
    local id = Skin.DEFAULT
    if id == nil then return nil end
    return Skin.models[id]
end
-- 解析器实现（声明在上面，这里赋值）
Resolve = function(def)
    if def == nil then return Skin.Default() end
    if type(def) == "string" then return Skin.models[def] end
    if type(def) == "table" then return def end
    return nil
end
-- 已注册的模型 id 列表（副本）
function Skin.Names()
    local out = {}
    for i = 1, #Skin.ids do out[i] = Skin.ids[i] end
    return out
end
function Skin.Count()
    return #Skin.ids
end
-- 某个模型的部件名列表
function Skin.PartNames(def)
    def = Resolve(def)
    if def == nil then return {} end
    return def.partNames or def.order or {}
end
-- 设为默认模型
function Skin.SetDefault(id)
    if Skin.models[id] == nil then return false end
    Skin.DEFAULT = id
    return true
end
-- 几何自检
-- 改模型的数值最容易犯的错是"脚底 / 胯 / 肩 / 头顶"对不上，
-- 表现成部件之间裂缝或者互相插进去。这里按静止姿态把挂点链算一遍，
-- 用的公式和 rig/actor.lua 的 SolvePose 完全一致。
-- 返回 ok, 消息
local function RestPose(def)
    local p, order = def.parts, def.order
    local pose = {}
    for i = 1, #order do
        local name = order[i]
        local d = p[name]
        if d ~= nil then
-- 静止：rot = 0 -> 上方向 (0,1)，肢体轴向 (0,-1)，头/躯干轴向 (0,1)
            local ux, uy = 0, 1
            local axx, axy
            if d.up then axx, axy = ux, uy else axx, axy = -ux, -uy end
            local ax, ay
            if d.parent == nil then
                ax = (d.pivot and d.pivot.x) or 0
                ay = (d.pivot and d.pivot.y) or 0
            else
                local ps = pose[d.parent]
                local pd = p[d.parent]
                if ps == nil or pd == nil then return nil, "bad parent of " .. name end
                local at = d.attach or {}
-- 父部件的"右"方向 = (parentUy, -parentUx)
                local prx, pry = ps.uy, -ps.ux
                local bx, by
                if at.ref == "pivot" then
                    bx, by = ps.ax, ps.ay
                else
                    bx = ps.ax + ps.axisX * pd.len
                    by = ps.ay + ps.axisY * pd.len
                end
                ax = bx + ps.axisX * (at.along or 0) + prx * (at.lateral or 0)
                ay = by + ps.axisY * (at.along or 0) + pry * (at.lateral or 0)
            end
            pose[name] = {
                ax = ax, ay = ay, ux = ux, uy = uy,
                axisX = axx, axisY = axy,
                farX = ax + axx * d.len, farY = ay + axy * d.len,
            }
        end
    end
    return pose
end
function Skin.RestPose(def)
    def = Resolve(def)
    if def == nil then return nil, "model not found" end
    return RestPose(def)
end
-- 校验：脚底在 0、胯对齐、脖子对齐、头顶 = height、肩膀对齐
function Skin.Validate(def)
    def = Resolve(def)
    if def == nil then return false, "no model registered" end
    local eps = 1e-6
    local pose, why = RestPose(def)
    if pose == nil then return false, tostring(why) end
    local function near(a, b) return math.abs(a - b) <= eps end
    if pose.legL ~= nil and not near(pose.legL.farY, 0) then
        return false, string.format("legL bottom %.4f ~= 0", pose.legL.farY)
    end
    if pose.legR ~= nil and not near(pose.legR.farY, 0) then
        return false, string.format("legR bottom %.4f ~= 0", pose.legR.farY)
    end
    if pose.body ~= nil and pose.legL ~= nil and not near(pose.body.ay, pose.legL.ay) then
        return false, string.format("hip mismatch body %.4f legs %.4f",
            pose.body.ay, pose.legL.ay)
    end
    if pose.body ~= nil and pose.head ~= nil then
        if not near(pose.body.farY, pose.head.ay) then
            return false, string.format("neck mismatch body top %.4f head %.4f",
                pose.body.farY, pose.head.ay)
        end
        if not near(pose.head.farY, def.height) then
            return false, string.format("head top %.4f ~= height %.4f",
                pose.head.farY, def.height)
        end
    end
    for _, arm in ipairs({ "armL", "armR" }) do
        if pose[arm] ~= nil and pose.body ~= nil then
            if not near(pose[arm].ay, pose.body.farY) then
                return false, string.format("%s shoulder %.4f ~= body top %.4f",
                    arm, pose[arm].ay, pose.body.farY)
            end
        end
    end
    return true, "ok"
end
-- 每个部件的 InitialSize（跟 effects/part_common.lua 的公式一致）
-- 只用来排错：运行时打印出来和特效文件里的值对一下
function Skin.EffectSizes(def)
    def = Resolve(def)
    if def == nil then return {} end
    local canvas = def.canvasPx or Skin.CANVAS_PX
    local out = {}
    for _, name in ipairs(def.order) do
        local d = def.parts[name]
        if d ~= nil then
            out[name] = d.len * Skin.CELL_WORLD / (canvas * Skin.PX_WORLD)
        end
    end
    return out
end
-- 兼容旧接口：默认模型的部件名
function Skin.DefaultPartNames()
    local def = Skin.Default()
    if def == nil then return {} end
    return def.partNames or def.order or {}
end
