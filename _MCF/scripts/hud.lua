-- grid/hud.lua —— 左上角世界读数面板（多行版）
-- 每行一个文本控件、固定行距；行内容变了才 SetControlText（每次改文本都会
-- 重新排版，比较贵），所以鼠标不动、方块数不变时每帧零开销。
-- 纯本机表现：不写任何共享状态，不会 desync。
Grid.Hud = {}
local Config = Grid.config
local Util = Grid.Utils
-- GridGrid / Input / Draw / Nearby 在后面才 dofile，
-- 这里不能提前绑成 local（会拿到 nil），改成运行期再取。
Grid.Hud.FRAME_SCREEN = 0
Grid.Hud.LastText = nil
-- 最近一次构建出来的行（BottomY / 热键按钮定位用）
Grid.Hud.LastLines = nil
local function MaxLines()
    local n = math.floor(tonumber(Config.HudMaxLines) or 0)
    if n < 4 then n = 14 end
    return n
end
local function LineHeight()
    local h = tonumber(Config.HudLineHeight) or 0
    if h < 6 then h = 12 end
    return h
end
local function DimRows()
    local n = math.floor(tonumber(Config.HudDimRows) or 0)
    if n < 1 then n = 4 end
    return n
end
-- 控件名：<HudControlName>_l<i>（第 i 行）
local function LineName(index)
    return Config.HudControlName .. "_l" .. tostring(index)
end
-- 语言：中文用中文标签，其它语言退回英文
local function IsChinese()
    return type(MCF_Language) == "table" and MCF_Language.current == "Chinese"
end
local function T(zh, en)
    if IsChinese() then return zh end
    return en
end
-- 维度显示名：主世界按语言取词，其它维度用注册表里的 name
local function DimLabel(index)
    local value = math.floor(tonumber(index) or 0)
    local overworld = (Dim ~= nil and tonumber(Dim.OVERWORLD)) or 0
    if value == overworld then return T("主世界", "overworld") end
    if Dim ~= nil and type(Dim.DefByIndex) == "function" then
        local def = Dim.DefByIndex(value)
        if type(def) == "table" then
            local key = def.key
            if key == "nether" then return T("下界", "nether") end
            if key == "end" then return T("末地", "the end") end
            if type(def.name) == "string" and def.name ~= "" then return def.name end
        end
    end
    return "dim" .. Util.FmtInt(value)
end
-- 当前模式显示名（中文短名 / 英文 id）
local function ModeLabel()
    local mode = nil
    if type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local ok, value = MCF_Invoke(Grid.Mode.Current)
        if ok and type(value) == "string" then mode = value end
    end
    if mode == nil or mode == "" then return "-" end
    if IsChinese() then
        if mode == "hunger" then return "饥饿游戏" end
        if mode == "bedwars" then return "起床战争" end
        if mode == "survival" then return "生存对抗" end
    end
    return mode
end
-- 建读数控件（进战局时建一次）：先删旧控件，避免换局残留
function Grid.Hud.Load()
    if not Config.HudShow then return end
    if type(AddTextControl) ~= "function" then return end
    Grid.Hud.Unload()
    local x = tonumber(Config.HudX) or 8
    local y = tonumber(Config.HudY) or 8
    local step = LineHeight()
    Util.WithControlFrame(Grid.Hud.FRAME_SCREEN, function()
        for i = 1, MaxLines() do
            local pos = { x = x, y = y + (i - 1) * step, z = 0 }
            MCF_Invoke(AddTextControl, "", LineName(i), "",
                ANCHOR_TOP_LEFT or 0, pos, false, Config.HudStyle or "Readout")
-- 部分引擎版本 AddTextControl 的 pos 会被锚点覆盖，补一次相对位置更稳
            if type(SetControlRelativePos) == "function" then
                MCF_Invoke(SetControlRelativePos, "", LineName(i), pos)
            end
        end
    end)
    Grid.Hud.LastLines = nil
    Grid.Hud.LastText = nil
end
-- 删读数控件
function Grid.Hud.Unload()
    if type(DeleteControl) == "function" then
        Util.WithControlFrame(Grid.Hud.FRAME_SCREEN, function()
            for i = 1, MaxLines() do
                MCF_Invoke(DeleteControl, "", LineName(i))
            end
        end)
    end
    Grid.Hud.LastLines = nil
    Grid.Hud.LastText = nil
end
-- 面板底部（屏幕像素）：热键按钮贴在这里下面。
-- 行数取最近一次构建的结果；还没构建过时按固定行 + 维度行上限估算。
function Grid.Hud.BottomY()
    local lines = Grid.Hud.LastLines
    local count = nil
    if type(lines) == "table" and #lines > 0 then count = #lines end
    if count == nil then count = 7 + DimRows() end
    return (tonumber(Config.HudY) or 8) + count * LineHeight()
end
-- 维度列表：主世界 + 已建表维度 + 已注册维度，升序去重
local function DimList()
    local list, seen = {}, {}
    local function push(value)
        local dim = math.floor(tonumber(value) or 0)
        if dim < 0 then dim = 0 end
        if seen[dim] == nil then
            seen[dim] = true
            list[#list + 1] = dim
        end
    end
    push((Dim ~= nil and Dim.OVERWORLD) or 0)
    if Blocks ~= nil and type(Blocks.DimList) == "function" then
        local ok, dims = MCF_Invoke(Blocks.DimList)
        if ok and type(dims) == "table" then
            for i = 1, #dims do push(dims[i]) end
        end
    end
    if Dim ~= nil and type(Dim.Root) == "function" then
        local root = Dim.Root()
        if type(root) == "table" and type(root.order) == "table"
            and type(root.defs) == "table" then
            for i = 1, #root.order do
                local def = root.defs[root.order[i]]
                if type(def) == "table" then push(def.index) end
            end
        end
    end
    table.sort(list)
    return list
end
-- 组装面板的每一行（纯 ASCII 数字 + 当前语言的标签）
function Grid.Hud.BuildLines()
    local GridGrid = Grid.Grid
    local Input = Grid.Input
    local lines = {}
    local function push(text)
        if type(text) == "string" and text ~= "" then
            lines[#lines + 1] = text
        end
    end
    local cell = Input.GetLastCell()
    local mouseText = T("鼠标:-", "mouse:-")
    if cell ~= nil then
        mouseText = T("鼠标:", "mouse:") .. GridGrid.CellKey(cell.col, cell.row)
    end
    push(T("MCF 世界读数", "MCF world readout"))
    if not GridGrid.IsReady() then
        push(mouseText .. T("  等待网格就绪", "  waiting for grid"))
        return lines
    end
-- 本机玩家所在维度 / 所在格
    local dimIndex = 0
    if Dim ~= nil and type(Dim.LocalIndex) == "function" then
        dimIndex = math.floor(tonumber(Dim.LocalIndex()) or 0)
    end
    local pc, pr = nil, nil
    if Blocks ~= nil and Blocks.Mining ~= nil
        and type(Blocks.Mining.ActorCell) == "function" then
        local ok, col, row = MCF_Invoke(Blocks.Mining.ActorCell)
        if ok then pc, pr = col, row end
    end
    local playerText = "-"
    if pc ~= nil and pr ~= nil then playerText = GridGrid.CellKey(pc, pr) end
-- 手持物品 / 工具等级
    local heldItem, heldTool, heldTier = "", nil, 0
    if Blocks ~= nil and Blocks.Mining ~= nil then
        if type(Blocks.Mining.heldBlock) == "string" then heldItem = Blocks.Mining.heldBlock end
        heldTool = Blocks.Mining.heldTool
        heldTier = math.floor(tonumber(Blocks.Mining.heldTier) or 0)
    end
    local heldText = heldItem ~= "" and heldItem or "-"
    if type(heldTool) == "string" and heldTool ~= "" then
        heldText = heldTool .. " T" .. Util.FmtInt(heldTier) .. " (" .. heldText .. ")"
    end
    push(T("维度: ", "dim: ") .. DimLabel(dimIndex) .. "(#"
        .. Util.FmtInt(dimIndex) .. ")" .. T("  模式: ", "  mode: ") .. ModeLabel())
    push(mouseText .. T("  玩家: ", "  player: ") .. playerText
        .. T("  手持: ", "  held: ") .. heldText)
-- 方块数：各维度分别统计，视图维度用 > 标出来
    local dims = DimList()
    local total = 0
    local viewCount = 0
    local viewDim = (Blocks ~= nil and tonumber(Blocks.viewDim)) or 0
    if Blocks ~= nil then
        if type(Blocks.TotalOf) == "function" then
            for i = 1, #dims do
                total = total + (tonumber(Blocks.TotalOf(dims[i])) or 0)
            end
        end
        if type(Blocks.Total) == "function" then
            viewCount = tonumber(Blocks.Total()) or 0
        end
        if total <= 0 then total = viewCount end
    end
    push(T("方块总数: ", "blocks: ") .. Util.FmtInt(total)
        .. T("  本维: ", "  view: ") .. Util.FmtInt(viewCount))
    local rows = DimRows()
    local shown = 0
    for i = 1, #dims do
        if shown >= rows then
            if IsChinese() then
                push("  ... 还有 " .. Util.FmtInt(#dims - shown) .. " 个维度")
            else
                push("  ... " .. Util.FmtInt(#dims - shown) .. " more dimensions")
            end
            break
        end
        local dim = dims[i]
        local count = 0
        if Blocks ~= nil and type(Blocks.TotalOf) == "function" then
            count = tonumber(Blocks.TotalOf(dim)) or 0
        end
        local mark = (dim == viewDim) and "> " or "  "
        push(mark .. DimLabel(dim) .. T(": ", ": ") .. Util.FmtInt(count) .. T(" 块", " blocks"))
        shown = shown + 1
    end
-- 地形 / 深板岩 / 矿物统计
    local terrainText = "-"
    if Terrain ~= nil and Terrain.Sample ~= nil then
        terrainText = Util.FmtInt(Terrain.Sample.CellCount())
    end
    local deepText = "-"
    if Terrain ~= nil and Terrain.Sample ~= nil and Terrain.Sample.stats ~= nil
        and Util.IsFinite(Terrain.Sample.stats.deepslate) then
        deepText = Util.FmtInt(Terrain.Sample.stats.deepslate)
    end
    local oreText = "-"
    if Ore ~= nil and Ore.Generate ~= nil and Ore.Generate.stats ~= nil
        and Util.IsFinite(Ore.Generate.stats.veins) then
        oreText = Util.FmtInt(Ore.Generate.stats.blocks)
            .. "/" .. Util.FmtInt(Ore.Generate.stats.veins)
        local boost = Ore.Generate.stats.boost
        if Util.IsFinite(boost) and boost > 1 then
            oreText = oreText .. "x" .. Util.FmtInt(boost)
        end
    end
    push(T("地形: ", "terrain: ") .. terrainText .. T(" 格", "")
        .. T("  深板岩: ", "  deepslate: ") .. deepText
        .. T("  矿: ", "  ore: ") .. oreText)
-- 挖掘进度 / 在线玩家 / 引擎帧号
    local mineText = T("关", "off")
    if Blocks ~= nil and Blocks.Mining ~= nil and Blocks.Mining.enabled then
        local pct = math.floor((tonumber(Blocks.Mining.progress) or 0) * 100)
        mineText = Util.FmtInt(pct) .. "%"
        local mineType = Blocks.Mining.mineType
        if mineType ~= nil and type(Blocks.Get) == "function" then
            local def = Blocks.Get(mineType)
            if type(def) == "table" and type(def.name) == "string" then
                mineText = mineText .. " " .. def.name
            end
        end
    end
    local playerCount = 0
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        for _ in pairs(data.mcfPlayers.byId) do playerCount = playerCount + 1 end
    end
    local frame = 0
    if type(MCF) == "table" and Util.IsFinite(MCF.lastFrame) then
        frame = MCF.lastFrame
    end
    push(T("挖掘: ", "mine: ") .. mineText
        .. T("  在线: ", "  players: ") .. Util.FmtInt(playerCount)
        .. T("  帧: ", "  frame: ") .. Util.FmtInt(frame))
-- 全套诊断（Config.HudVerbose = true 时才加一行）
    if Config.HudVerbose == true then
        local drawLines = 0
        local nearbyLines = 0
        local markLines = 0
        local terrainLines = 0
        if Grid.Draw ~= nil and Grid.Draw.LineCount ~= nil then drawLines = Grid.Draw.LineCount end
        if Grid.Nearby ~= nil and Grid.Nearby.LineCount ~= nil then nearbyLines = Grid.Nearby.LineCount end
        if Grid.Marks ~= nil and Grid.Marks.DrawCount ~= nil then markLines = Grid.Marks.DrawCount end
        if Terrain ~= nil and Terrain.Draw ~= nil then terrainLines = Terrain.Draw.Count or 0 end
        local maskText = "-"
        if Blocks ~= nil and Blocks.Mask ~= nil and type(Blocks.Mask.Stats) == "function" then
            local ok, stats = MCF_Invoke(Blocks.Mask.Stats)
            if ok and type(stats) == "table" and (tonumber(stats.cells) or 0) > 0 then
                maskText = Util.FmtInt(stats.cells) .. "/" .. Util.FmtInt(stats.spaces or 0)
            end
        end
        local failText = "0"
        if Blocks ~= nil and Blocks.Render ~= nil and Blocks.Render.failedSprites ~= nil then
            failText = Util.FmtInt(Util.CountKeys(Blocks.Render.failedSprites))
        end
        local xrayText = "-"
        if Ore ~= nil and Ore.Xray ~= nil then
            xrayText = Util.FmtInt(Ore.Xray.mode)
        end
        push("grid " .. Util.FmtInt(GridGrid.columns) .. "x" .. Util.FmtInt(GridGrid.rows)
            .. " @" .. Util.FmtInt(GridGrid.cellSize)
            .. "  masks:" .. maskText
            .. "  fail:" .. failText
            .. "  xray:" .. xrayText
            .. "  lines:" .. Util.FmtInt(drawLines + nearbyLines + markLines + terrainLines))
    end
    return lines
end
-- 兼容旧接口：把各行拼成一条文本（日志 / 调试用）
function Grid.Hud.BuildText()
    return table.concat(Grid.Hud.BuildLines(), "  ")
end
-- 每物理帧刷新一次：只下发内容真正变化的行
function Grid.Hud.Update()
    if not Config.HudShow then return end
    if type(SetControlText) ~= "function" then return end
    local lines = Grid.Hud.BuildLines()
    local previous = Grid.Hud.LastLines
    local count = #lines
    if previous ~= nil and #previous > count then count = #previous end
    local changed = nil
    for i = 1, count do
        local text = lines[i] or ""
        if previous == nil or previous[i] ~= text then
            changed = changed or {}
            changed[#changed + 1] = i
        end
    end
    if changed == nil then return end
    local texts = {}
    for i = 1, count do texts[i] = lines[i] or "" end
    Grid.Hud.LastLines = lines
    Util.WithControlFrame(Grid.Hud.FRAME_SCREEN, function()
        for k = 1, #changed do
            local i = changed[k]
            MCF_Invoke(SetControlText, "", LineName(i), texts[i] or "")
        end
    end)
    Grid.Hud.LastText = table.concat(texts, "\n")
end