-- ore/xray.lua —— 矿物透视（三种模式）
Ore.Xray = {}
local Config = Ore.config
local Util = Grid.Utils
local GridGrid = Grid.Grid
local Lines = Grid.Lines
-- 当前模式 1 / 2 / 3
Ore.Xray.mode = 1
-- 下界岩浆剔除：0 = 关闭 / 1 = 随透视 / 2 = 始终遮挡（见 SetLavaMode）
Ore.Xray.lavaMode = 1
-- 模式名字（日志和 API 用）
Ore.Xray.MODE_NAMES = { "exposed", "nearby", "all" }
Ore.Xray.LAVA_MODE_NAMES = { "off", "follow", "always" }
-- 模式 2 的半径（格）
Ore.Xray.radius = 6
-- 鼠标所在格缓存：模式 2 判定要在渲染线程里跑，
-- 不能每次去调引擎的 GetMouseWorld，主线程更新这两个值就够了
Ore.Xray.mouseCol = nil
Ore.Xray.mouseRow = nil
-- 模式 2 每帧最多画多少个方框
Ore.Xray.boxCount = 0
-- 四邻方向
local NEIGHBOURS = { { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }
-- 下界矿：这三块由 _MCF_nether 自己注册（quartz / gold）或由 ore/registry 注册
-- （ancient_debris），它们**不在** Ore.isOreId 里 —— 那张表只装主世界 9 种矿。
-- 不补这份名单，下界的矿永远不会被"盖回岩石"，透视模式 1/2 对下界完全失效
-- （需求 7：跟主世界同款的矿石遮罩层）。
local NETHER_ORES = {
    nether_quartz_ore = true,
    nether_gold_ore = true,
    ancient_debris = true,
}
-- 方块 id -> 是不是矿（两种来源合并判定；渲染热循环每帧每格都会问，必须缓存）
local oreIdCache = {}
local function IsOreBlock(blockType)
    if blockType == nil or blockType == 0 then return false end
    if Ore.isOreId ~= nil and Ore.isOreId[blockType] == true then return true end
    local cached = oreIdCache[blockType]
    if cached ~= nil then return cached end
    local ok = false
    if type(Blocks.Get) == "function" then
        local def = Blocks.Get(blockType)
        if type(def) == "table" and NETHER_ORES[def.name] == true then ok = true end
    end
    oreIdCache[blockType] = ok
    return ok
end
Ore.Xray.IsOreBlock = IsOreBlock
-- 下界岩浆：和矿同款遮盖（用户需求：下界的熔岩也用矿物遮罩遮起来）。
-- ★ 只在非主世界生效：主世界的水塘 / 地下岩浆湖保持原样，别把水面糊成岩石。
-- ★ 按方块定义的 liquid 字段判定（源头 lava 与流动 lava_flow / lava_f* 全算），
--   结果按类型 id 缓存：渲染热循环每帧每格都会问。
local lavaTypeCache = {}
local function IsNetherLavaBlock(blockType)
    if blockType == nil or blockType == 0 then return false end
    local viewDim = tonumber(Blocks.viewDim) or 0
    if viewDim == 0 then return false end
-- 缓存键必须带维度：主世界渲染期会把 lava 判成 false 缓存下来，
-- 切到下界后同 id 继续命中旧缓存，岩浆遮罩就整片失效（实机"切维度后岩浆全露"）。
    local cacheKey = tostring(viewDim) .. "#" .. tostring(blockType)
    local cached = lavaTypeCache[cacheKey]
    if cached ~= nil then return cached end
    local okFlag = false
    if type(Blocks.Get) == "function" then
        local okGet, def = MCF_Invoke(Blocks.Get, blockType)
        if okGet and type(def) == "table" and def.liquid == "lava" then okFlag = true end
    end
    lavaTypeCache[cacheKey] = okFlag
    return okFlag
end
Ore.Xray.IsLavaBlock = IsNetherLavaBlock
-- 岩石贴图名缓存：按 (维度, layer) 缓存，避免渲染热循环里反复查 id
local rockCache = {}
-- 一种矿生成时所在的岩层 -> 盖上去的岩石贴图名
-- ★ 下界没有"浅层石头 / 深层深板岩"的分层，矿都长在下界岩里。
--   旧实现除 deepslate 外一律返回 stone，于是下界矿被遮罩成**石头贴图** ——
--   一片下界岩里嵌着一块圆石头，看着比不遮还奇怪（需求 7 的另一半）。
local function RockSprite(layer)
    local viewDim = tonumber(Blocks.viewDim) or 0
    local key = tostring(viewDim) .. "#" .. tostring(layer)
    local cached = rockCache[key]
    if cached ~= nil then return cached end
    local sprite = nil
-- ★ 维度优先：下界矿不按 layer 区分岩石变体（下界只有下界岩），
--   若按 layer 走会把下界岩里的矿遮成深板岩 / 石头方块 —— 一样是异物感。
--   所以只要当前不是主世界，统一用该维度的主岩（下界 = 下界岩）。
    if viewDim ~= 0 then
-- 非主世界：用该维度地形声明里的主岩（下界 = 下界岩 / 末地 = 末地石），
-- 不再硬编码 netherrack —— 末地矿被遮成下界岩同样是异物。
        local rockName = "netherrack"
        if type(Dim) == "table" and type(Dim.DefByIndex) == "function" then
            local def = Dim.DefByIndex(viewDim)
            local terrain = def and def.terrain
            if type(terrain) == "table" then
                if type(terrain.base) == "string" then
                    rockName = terrain.base
                elseif type(terrain.inverted) == "table"
                    and type(terrain.inverted.block) == "string" then
                    rockName = terrain.inverted.block
                end
            end
        end
        local rockId = Blocks.IdOf(rockName)
        if rockId ~= nil and rockId > 0 then
            sprite = Blocks.SpriteOf(rockId)
        end
    elseif layer == "deepslate" then
        sprite = Blocks.SpriteOf(Blocks.IdOf("deepslate"))
    end
    if sprite == nil then
        sprite = Blocks.SpriteOf(Blocks.IdOf("stone"))
    end
    rockCache[key] = sprite
    return sprite
end
-- 这格空气是不是被闭合空间遮罩盖着（洞还没挖开）：
-- 盖着的时候对外看到的是一整块岩石，旁边的矿不能算"暴露"
local function AirHidden(col, row)
    local mask = Blocks.Mask
    if type(mask) ~= "table" or type(mask.Resolve) ~= "function" then return false end
    local _, sprite = mask.Resolve(col, row)
    return sprite ~= nil
end
-- 这一格四面有没有露天空气（矿贴图露在外面）
-- ★ 地图外的格子**不是空气**（需求 2026-12-13："矿物在地图边界时会被主动揭示"）：
--   Blocks.At 对越界格返回 0（内部走 IndexSafe -> nil -> 0），
--   直接当"露天"用会让贴在最后一列 / 最底行的矿永远算暴露 —— 透视模式 1
--   于是永远不把它盖回岩层，看上去就是"边界上的矿被主动揭示"。
--   越界当实心，边界矿和别的埋矿一样被盖住。
local function InMap(col, row)
    if type(GridGrid) ~= "table" then return true end
    local cols = tonumber(GridGrid.columns)
    local rows = tonumber(GridGrid.rows)
    if cols == nil or rows == nil then return true end
    if col < 0 or row < 0 or col >= cols or row >= rows then return false end
    return true
end
local function IsExposed(col, row)
    for i = 1, 4 do
        local dir = NEIGHBOURS[i]
        local c, r = col + dir[1], row + dir[2]
        if InMap(c, r) and Blocks.At(c, r) == 0 and not AirHidden(c, r) then
            return true
        end
    end
    return false
end
-- 模式名
function Ore.Xray.ModeName(mode)
    return Ore.Xray.MODE_NAMES[mode] or "?"
end
-- 岩浆剔除模式名（日志 / 诊断用）
function Ore.Xray.LavaModeName(mode)
    return Ore.Xray.LAVA_MODE_NAMES[(tonumber(mode) or 0) + 1] or "?"
end
-- 透视属于调试功能：判定口径与 N 键一致（Skirmish / Sandbox，或多人局启用调试模组）。
-- 脚本引导期判定函数还没装载时按"不允许"处理：默认模式本来就是 1，
-- 不影响正常对局；运行期每次调用都会重新问。
local function DebugAllowed()
    if type(McfDebugKeysAllowed) == "function" then
        local ok, allowed = MCF_Invoke(McfDebugKeysAllowed)
        return ok and allowed == true
    end
    return false
end
Ore.Xray.DebugAllowed = DebugAllowed
-- 设置模式（1/2/3）；变了就强制重画方块，贴图才会跟着换
function Ore.Xray.SetMode(mode)
    local target = math.floor(mode)
    if target < 1 then target = 1 end
    if target > 3 then target = 3 end
-- 无调试权限时永远只能停在 1：挡住设置面板存量值 / 外部 API 等一切旁路
    if not DebugAllowed() then target = 1 end
    if target == Ore.Xray.mode then return Ore.Xray.mode end
    Ore.Xray.mode = target
-- 切换维度后主岩贴图会变，缓存必须作废（Key 里带了 viewDim，但仍要清一次
-- 防止 Dim 换了而 Blocks.viewDim 还没刷新时的旧条目）
    rockCache = {}
-- 清掉所有方块控件，下一帧按新规则重建
-- 走 RequestClear：真正删控件在渲染帧做，别在这个回调里跨线程删
    if Blocks.Render ~= nil and Blocks.Render.RequestClear ~= nil then
        Blocks.Render.RequestClear()
    end
-- 全透模式会整体揭示遮罩：通知遮罩层下一帧重算，否则旧控件会留在屏幕上
    if Blocks.Mask ~= nil and type(Blocks.Mask.RequestRefresh) == "function" then
        MCF_Invoke(Blocks.Mask.RequestRefresh)
    end
    Util.LogBoth("ore xray mode " .. tostring(target) .. " (" .. tostring(Ore.Xray.ModeName(target)) .. ")", L"[MCF] 矿物透视模式 ", tostring(target),
        L" (", tostring(Ore.Xray.ModeName(target)), L")")
-- _MSF 面板同步：N 键改模式时把新值写回设置项（只写本机偏好，不碰战斗状态）
    if type(MCF_MSF) == "table" and type(MCF_MSF.PushXrayMode) == "function" then
        MCF_Invoke(MCF_MSF.PushXrayMode, target)
    end
    return target
end
-- 设置下界岩浆剔除强度（0/1/2）；变了就重画方块，贴图才会跟着换
function Ore.Xray.SetLavaMode(mode)
    local target = math.floor(tonumber(mode) or 1)
    if target < 0 then target = 0 end
    if target > 2 then target = 2 end
    if target == Ore.Xray.lavaMode then return Ore.Xray.lavaMode end
    Ore.Xray.lavaMode = target
-- 和 SetMode 同理：删控件与遮罩重算都排到渲染帧，不在回调里跨线程操作
    if Blocks.Render ~= nil and Blocks.Render.RequestClear ~= nil then
        Blocks.Render.RequestClear()
    end
    if Blocks.Mask ~= nil and type(Blocks.Mask.RequestRefresh) == "function" then
        MCF_Invoke(Blocks.Mask.RequestRefresh)
    end
    Util.LogBoth("nether lava cull " .. tostring(target) .. " (" .. tostring(Ore.Xray.LavaModeName(target)) .. ")",
        L"[MCF] 下界岩浆剔除 ", tostring(target), L" (", tostring(Ore.Xray.LavaModeName(target)), L")")
    return target
end
-- 三种模式循环（N 键）
function Ore.Xray.Cycle()
    local nextMode = Ore.Xray.mode + 1
    if nextMode > 3 then nextMode = 1 end
    return Ore.Xray.SetMode(nextMode)
end
-- 换局重置：回到配置里的默认模式（不强制重画，方块本来就清空了）
function Ore.Xray.Reset()
    local mode = Config.XrayMode
    if not Util.IsFinite(mode) then mode = 1 end
    Ore.Xray.mode = math.floor(mode)
    if Ore.Xray.mode < 1 then Ore.Xray.mode = 1 end
    if Ore.Xray.mode > 3 then Ore.Xray.mode = 3 end
-- 无调试权限：配置里写了 2/3 也不放行（多人局 / 编辑器）
    if not DebugAllowed() then Ore.Xray.mode = 1 end
    local radius = Config.XrayRadius
    if Util.IsFinite(radius) and radius > 0 then Ore.Xray.radius = math.floor(radius) end
    Ore.Xray.boxCount = 0
-- 岩浆剔除同样回配置默认；_MSF 面板里存着的值会在开局后由桥接层重新覆盖
    local lavaMode = Config.XrayLavaMode
    if not Util.IsFinite(lavaMode) then lavaMode = 1 end
    lavaMode = math.floor(lavaMode)
    if lavaMode < 0 then lavaMode = 0 end
    if lavaMode > 2 then lavaMode = 2 end
    Ore.Xray.lavaMode = lavaMode
end
-- 主线程每帧更新鼠标格（渲染线程只读）
function Ore.Xray.UpdateMouse()
    local col, row = GridGrid.MouseCell()
    Ore.Xray.mouseCol = col
    Ore.Xray.mouseRow = row
end
-- 渲染层问：这块矿要不要盖回岩石贴图？
-- 参数是格子 + 类型 + 岩层（渲染热循环里不建 record 表）
-- 返回 nil = 显示矿贴图；返回贴图名 = 盖成这个岩石
function Ore.Xray.CoverSprite(col, row, blockType, layer)
    if blockType == nil or blockType == 0 then return nil end
-- 主世界矿走 Ore.isOreId，下界矿（石英/金/远古残骸）走 NETHER_ORES 白名单；
-- 下界岩浆走同一套规则（埋在岩层里就盖成下界岩，贴着空气才露出来）。
    local isLava = IsNetherLavaBlock(blockType)
    if not isLava and not IsOreBlock(blockType) then return nil end
-- 下界岩浆单独一档：关闭 = 永不遮挡，始终遮挡 = 无视透视模式与暴露判定
    if isLava then
        local lavaMode = Ore.Xray.lavaMode or 1
        if lavaMode == 0 then return nil end
        if lavaMode == 2 then return RockSprite(layer) end
    end
    local mode = Ore.Xray.mode
    if mode == 3 then return nil end
    if mode == 1 then
        if IsExposed(col, row) then return nil end
        return RockSprite(layer)
    end
-- 模式 2：鼠标附近才露出来
    local mouseCol, mouseRow = Ore.Xray.mouseCol, Ore.Xray.mouseRow
    if mouseCol == nil then return RockSprite(layer) end
    local dx = col - mouseCol
    local dy = row - mouseRow
    local radius = Ore.Xray.radius
    if dx * dx + dy * dy <= radius * radius then return nil end
    return RockSprite(layer)
end
-- 模式 2 的方框颜色（按距离渐隐，做成缓存避免每帧建表）
local colourCache = {}
local colourSteps = 8
local function ColourAt(alphaStep)
    local cached = colourCache[alphaStep]
    if cached ~= nil then return cached end
    local base = Config.XrayColour
    local r, g, b, a = 255, 90, 220, 220
    if type(base) == "table" then
        r = base.r or r
        g = base.g or g
        b = base.b or b
        a = base.a or a
    end
    local t = alphaStep / colourSteps
    local colour = Lines.MakeColour({ r = r, g = g, b = b, a = a }, a * t)
    colourCache[alphaStep] = colour
    return colour
end
-- 模式 2 绘制：鼠标附近的矿石格画方框（和附近网格一样的渐隐感）
function Ore.Xray.Draw(timeDelta)
    Ore.Xray.boxCount = 0
    if Ore.Xray.mode ~= 2 then return end
    if not GridGrid.IsReady() then return end
    local mouseCol, mouseRow = Ore.Xray.mouseCol, Ore.Xray.mouseRow
    if mouseCol == nil then return end
    local radius = Ore.Xray.radius
    local size = GridGrid.cellSize
    if not Util.IsFinite(size) or size <= 0 then return end
    local budget = Config.XrayMaxBoxes
    if not Util.IsFinite(budget) or budget <= 0 then budget = 400 end
    local z = Config.XrayZ
    if not Util.IsFinite(z) then z = -200 end
    local duration = 0.25
-- 闭合空间遮罩盖住的格子不画方框：方框是"这里一定有矿"的标记，画在假岩层上
-- 等于把矿的位置透给外面，"未揭示状态"就白做了（见 blocks/mask.lua）。
    local maskResolve = nil
    if type(Blocks) == "table" and type(Blocks.Mask) == "table"
        and type(Blocks.Mask.Resolve) == "function" then
        maskResolve = Blocks.Mask.Resolve
    end
    Lines.Begin(budget)
    for row = mouseRow - radius, mouseRow + radius do
        for col = mouseCol - radius, mouseCol + radius do
            local blockType = Blocks.At(col, row)
            local hidden = (maskResolve ~= nil) and (maskResolve(col, row) ~= nil) or false
            if blockType ~= 0 and IsOreBlock(blockType) and not hidden then
                local dx = col - mouseCol
                local dy = row - mouseRow
                local dist2 = dx * dx + dy * dy
                if dist2 <= radius * radius then
                    local step = math.floor((1 - math.sqrt(dist2) / radius) * colourSteps)
                    if step < 1 then step = 1 end
                    if step > colourSteps then step = colourSteps end
                    local colour = ColourAt(step)
                    if colour ~= nil then
                        local left, bottom = GridGrid.WorldCellCorner(col, row)
                        local right, top = left + size, bottom + size
                        local ok = Lines.Spawn(left, bottom, right, bottom, colour, z, duration)
                            and Lines.Spawn(right, bottom, right, top, colour, z, duration)
                            and Lines.Spawn(right, top, left, top, colour, z, duration)
                            and Lines.Spawn(left, top, left, bottom, colour, z, duration)
                        Ore.Xray.boxCount = Ore.Xray.boxCount + 1
                        if not ok then return end
                    end
                end
            end
        end
    end
end
-- 鼠标下这一格的矿物名（HUD / 排错用），不是矿返回 nil
function Ore.Xray.OreAt(col, row)
    if col == nil or row == nil then return nil end
    local blockType = Blocks.At(col, row)
    if blockType == 0 then return nil end
    local def = Blocks.Get(blockType)
    if def == nil then return nil end
-- 主世界矿查 Ore.byName；下界矿没有 entry，用同一份白名单兜底
    if Ore.byName[def.name] == nil and NETHER_ORES[def.name] ~= true then return nil end
    return def.name
end
Ore.Xray.Reset()
