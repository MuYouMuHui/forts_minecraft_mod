-- grid/selection.lua —— 鼠标方块选框（可挖掘目标高亮）
Grid.Selection = Grid.Selection or {}
local S = Grid.Selection
local Config = Grid.config
local Util = Grid.Utils
local Lines = Grid.Lines
S.mode = 1
-- 本帧有没有选中目标（附近网格线用它决定要不要让出鼠标格高亮）
S.active = false
-- 当前选中的格子
S.col = nil
S.row = nil
-- Ctrl 是否按下（引擎把修饰键当独立按键送进来）
S.ctrlDown = false
local function ModeFromConfig()
    local mode = Config.SelectionMode
    if not Util.IsFinite(mode) then return 1 end
    if math.floor(mode) == 2 then return 2 end
    return 1
end
-- 持久化读取：Ctrl+R 切过的模式记在 data.mcfSelection.mode
-- （data 由引擎随存档自动保存 / 恢复，联机时随进房数据下发）。
-- 没有记录或值不合法时返回 nil，调用方落回配置默认。
-- 选区只是本地显示偏好，多端各记各的也不影响玩法。
local function ModeFromData()
    if type(data) ~= "table" then return nil end
    local saved = data.mcfSelection
    if type(saved) ~= "table" then return nil end
    local mode = math.floor(tonumber(saved.mode) or 0)
    if mode == 1 or mode == 2 then return mode end
    return nil
end
S.mode = ModeFromConfig()
local persisted = ModeFromData()
if persisted ~= nil then S.mode = persisted end
-- 模式名（日志 / API 用）
function S.ModeName(mode)
    if (mode or S.mode) == 2 then return "colour" end
    return "black"
end
-- 把当前模式写进 data（引擎随存档保存）：下次进这张图还是玩家选的模式。
-- 写不进（data 还没就绪等）只影响"记住选择"，不影响本局显示。
function S.SaveMode()
    if type(data) ~= "table" then return false end
    data.mcfSelection = data.mcfSelection or {}
    data.mcfSelection.mode = S.mode
    return true
end
-- 设置模式：1 = 黑色，2 = 彩色；返回实际生效的模式
function S.SetMode(mode)
    local target = 1
    if Util.IsFinite(mode) and math.floor(mode) == 2 then target = 2 end
    if target == S.mode then return S.mode end
    S.mode = target
-- 配置同步 + 持久化：API 改模式也走这里，两条路记的都是同一个值
    Config.SelectionMode = target
    S.SaveMode()
    if target == 2 then
        Util.LogBoth("block selection box: coloured", L"[MCF] 方块选框: 彩色")
    else
        Util.LogBoth("block selection box: black", L"[MCF] 方块选框: 黑色")
    end
    return S.mode
end
-- 两种模式来回切
function S.ToggleMode()
    if S.mode == 2 then
        return S.SetMode(1)
    end
    return S.SetMode(2)
end
-- 按键：Ctrl+R
-- Forts 的 OnKey 不提供 ctrlKey 标记，修饰键是单独的 "left control" /
-- "right control" 事件，所以自己记按下状态（和 debugdump 的做法一致）。
function S.OnKey(key, down)
    local KB = Grid.Keybinds
    if KB ~= nil and type(KB.TrackModifiers) == "function" then
        KB.TrackModifiers(key, down)
    end
    if key == "left control" or key == "right control" then
        S.ctrlDown = down == true
        return false
    end
    if Config.SelectionEnabled == false then return false end
    if KB ~= nil and type(KB.Match) == "function" then
        -- 绑定表优先：改过键就按改过的组合触发
        if KB.Match("select", key, down) then
            S.ToggleMode()
            return true
        end
        return false
    end
    if key ~= Config.SelectionKey then return false end
    if down ~= true then return false end
    if not S.ctrlDown then return false end
    S.ToggleMode()
    return true
end
-- 颜色
-- HSV -> 引擎 Colour；h = 0~1
local function HsvColour(h, s, v, a)
    h = h % 1
    if h < 0 then h = h + 1 end
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p = v * (1 - s)
    local q = v * (1 - f * s)
    local t = v * (1 - (1 - f) * s)
    local r, g, b
    i = i % 6
    if i == 0 then
        r, g, b = v, t, p
    elseif i == 1 then
        r, g, b = q, v, p
    elseif i == 2 then
        r, g, b = p, v, t
    elseif i == 3 then
        r, g, b = p, q, v
    elseif i == 4 then
        r, g, b = t, p, v
    else
        r, g, b = v, p, q
    end
    return Lines.MakeColour({ r = r * 255, g = g * 255, b = b * 255, a = a }, a)
end
-- 彩色模式下某条边的颜色：四条边错开 1/4 色相，并随时间缓慢流动
local function EdgeColour(now, index)
    local speed = Config.SelectionCycleSpeed
    if not Util.IsFinite(speed) then speed = 0.18 end
    local hue = now * speed + (index - 1) * 0.25
    return HsvColour(hue, 0.9, 1.0, 255)
end
-- 绘制（渲染帧）
local CONTROL = "MCF_SELECTION_BOX"
-- 删除选框控件（没有就什么都不做）
local function DeleteBox()
    if S.boxName == nil then return false end
    local name = S.boxName
    S.boxName = nil
    Util.WithControlFrame(1, function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", name)
        end
    end)
    return true
end
S.DeleteBox = DeleteBox
-- 建 / 挪 / 染色选框控件。返回 true = 这一帧已经画出来了。
local function ShowBox(left, bottom, size, z, colour)
    if type(AddSpriteControl) ~= "function" then return false end
    local name = CONTROL
    local created = false
    Util.WithControlFrame(1, function()
        if S.boxName == nil then
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", name)
            end
            local ok, res = MCF_Invoke(AddSpriteControl, "", name,
                "MCF_SELECTION_BORDER",
                (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0,
                { x = size, y = size, z = 0 },
                { x = left, y = bottom, z = z }, true)
            if ok and res ~= false then created = true end
        end
        if created or S.boxName == name then
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", name,
                    { x = left, y = bottom, z = z })
            elseif type(SetControlRelativePos) == "function" then
                MCF_Invoke(SetControlRelativePos, "", name,
                    { x = left, y = bottom, z = z })
            end
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", name, { x = size, y = size, z = 0 })
            end
            if colour ~= nil and type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", name, colour)
            end
        end
    end)
    if created then S.boxName = name end
    return created or S.boxName == name
end
function S.Draw()
    S.active = false
    if Config.SelectionEnabled == false then
        DeleteBox()
        return
    end
    local GridGrid = Grid.Grid
    if not GridGrid.IsReady() then
        DeleteBox()
        return
    end
    if Blocks == nil or Blocks.Mining == nil then
        DeleteBox()
        return
    end
    local col, row = GridGrid.MouseCell()
    if col == nil or row == nil then
        DeleteBox()
        return
    end
-- 和挖掘模块共用“这一格能不能挖”的判断（有方块 + 距离内）
    if not Blocks.Mining.InReach(col, row) then
        DeleteBox()
        return
    end
    local size = GridGrid.cellSize
    if not Util.IsFinite(size) or size <= 0 then
        DeleteBox()
        return
    end
    local left, bottom = GridGrid.WorldCellCorner(col, row)
    if left == nil then
        DeleteBox()
        return
    end
    local z = Config.SelectionZ
    if not Util.IsFinite(z) then z = -195 end
    local noDrop = false
    if type(Blocks.CanHarvest) == "function" then
        local typeId = Blocks.TypeAt(col, row)
        if typeId ~= nil and typeId ~= 0 then
            local def = (type(Blocks.byId) == "table") and Blocks.byId[typeId] or nil
-- 水 / 岩浆格是“放置目标”不是“挖掘目标”：不可挖、没有掉落，
-- 但它们能被方块直接替换，所以不该亮“挖了没掉落”的暗红框。
            local isLiquid = def ~= nil
                and (def.liquid ~= nil or def.category == "liquid")
            if not isLiquid then
                noDrop = not Blocks.CanHarvest(typeId,
                    Blocks.Mining.heldTool, Blocks.Mining.heldTier)
            end
        end
    end
    local colour
    if noDrop then
-- 暗红：和“黑色轮廓”对得上，不会抢方块贴图的颜色
        colour = Lines.MakeColour({ r = 200, g = 40, b = 40, a = 255 })
    elseif S.mode == 2 then
-- 彩色模式：整条边框按时间在彩虹里流动
        local now = Util.SafeCall("GetRealTime")
        if not Util.IsFinite(now) then now = 0 end
        colour = EdgeColour(now, 1)
        local speed = Config.SelectionCycleSpeed
        if not Util.IsFinite(speed) then speed = 0.18 end
-- 每帧换一点色相，看起来是“流动”的
        local hue = (now * speed) % 1
        colour = HsvColour(hue, 0.85, 1.0, 255)
    else
-- 黑色模式：贴图本身是白框，染成黑色就是黑框。
        colour = Lines.MakeColour({ r = 30, g = 30, b = 34, a = 255 })
    end
    if colour == nil then
        DeleteBox()
        return
    end
    if not ShowBox(left, bottom, size, z, colour) then
        DeleteBox()
        return
    end
    S.active = true
    S.col = col
    S.row = row
    S.lastCol = col
    S.lastRow = row
    S.lastSprite = "MCF_SELECTION_BORDER"
end
-- 外部通知"这一格变了"（放/挖方块）：立刻重画一次选框。
function S.Invalidate()
    DeleteBox()
    S.active = false
end
-- 换局 / 回放定位：清掉本帧状态。模式按存档里记的来（data.mcfSelection.mode），
-- 存档没记过就保留当前值（开局时 ModeFromData 已经套过一遍默认了）。
function S.Reset()
    S.active = false
    S.col = nil
    S.row = nil
    S.ctrlDown = false
    local persisted = ModeFromData()
    if persisted ~= nil then S.mode = persisted end
    DeleteBox()
end
