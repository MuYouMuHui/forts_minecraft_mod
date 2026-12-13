local __MCF_SCOPE = MCFModules.blocks_mask -- 本机模块上下文
-- 前置分片声明的共用依赖
local Config = __MCF_SCOPE.Config
local Util = __MCF_SCOPE.Util
local GridGrid = __MCF_SCOPE.GridGrid
local Mask = __MCF_SCOPE.Mask
local SkyStep = __MCF_SCOPE.SkyStep
local Limit = __MCF_SCOPE.Limit
local Cap = __MCF_SCOPE.Cap
local BuildExemptTypes = __MCF_SCOPE.BuildExemptTypes
local BuildCategoryTypes = __MCF_SCOPE.BuildCategoryTypes
local HiddenOreSprite = __MCF_SCOPE.HiddenOreSprite
local ColRow = __MCF_SCOPE.ColRow
local RockOnlyTypes = __MCF_SCOPE.RockOnlyTypes
local RockBodyTypes = __MCF_SCOPE.RockBodyTypes
local WallPickableTypes = __MCF_SCOPE.WallPickableTypes
local SkinType = __MCF_SCOPE.SkinType
local DominantType = __MCF_SCOPE.DominantType
local LocalSpace = __MCF_SCOPE.LocalSpace
local Publish = __MCF_SCOPE.Publish
-- 重建整张遮罩表。返回 false = 这次算不出来（布局没好 / 地图太大）
local function Rebuild()
    local cols = GridGrid.columns
    local stride = Blocks.stride
    local rows = stride
    if not Util.IsFinite(cols) or not Util.IsFinite(rows) then return false end
    cols = math.floor(cols)
    rows = math.floor(rows)
    if cols < 3 or rows < 3 then return false end
-- 地图过大直接跳过：整表灌水太贵。打一行盘日志，免得"整图都没遮罩"查不出原因
    local scanCap = Limit("MaskMaxScanCells", 90000)
    if cols * rows > scanCap then
        if Mask.scanCapLogged ~= true then
            Mask.scanCapLogged = true
            Util.LogFile("sealed mask skipped: map " .. tostring(cols) .. "x" .. tostring(rows)
                .. " exceeds MaskMaxScanCells " .. tostring(scanCap))
        end
        return false
    end
    local types = Blocks.type
    if type(types) ~= "table" then return false end
    local layers = Blocks.layer
    -- 布局换了（方块表的 stride 和网格不一致）：先不算，等下一帧
    if Blocks.stride ~= GridGrid.rows then return false end
-- 液体（水 / 岩浆）**不参与空间遮罩**：
-- · 液体不是"能灌进去的格"—— 遮罩只认空气；
-- · 液体也不算"闭合墙"：一片空间的边界只要碰到液体，就当作透气（不遮），
-- 否则一池水/岩浆就会把整个洞天一起糊成岩层，玩家以为地图上没液体了；
-- · 液体格本身永远不盖（外接矩形 / 外扩环都会跳过它们）。
-- MaskLiquidOpen = false 时退回旧行为（液体当墙、可以把一块空间封死）。
    local liquidTypes = BuildCategoryTypes("liquid")
    local liquidOpen = (Config.MaskLiquidOpen ~= false)
    local function Passable(idx)
        return types[idx] == nil
    end
-- 1) 开放空气：从天空那一行灌下来（空气 = types[idx] == nil）
    local skyRow = 0
    if SkyStep() > 0 then skyRow = rows - 1 end
    local open = {}
    local queue = {}
    local head, tail = 1, 0
    for col = 0, cols - 1 do
        local idx = col * stride + skyRow + 1
        if Passable(idx) and open[idx] == nil then
            open[idx] = true
            tail = tail + 1
            queue[tail] = idx
        end
    end
    while head <= tail do
        local idx = queue[head]
        head = head + 1
        local col, row = ColRow(idx, stride)
        local n
        if col > 0 then
            n = idx - stride
            if Passable(n) and open[n] == nil then
                open[n] = true
                tail = tail + 1
                queue[tail] = n
            end
        end
        if col < cols - 1 then
            n = idx + stride
            if Passable(n) and open[n] == nil then
                open[n] = true
                tail = tail + 1
                queue[tail] = n
            end
        end
        if row > 0 then
            n = idx - 1
            if Passable(n) and open[n] == nil then
                open[n] = true
                tail = tail + 1
                queue[tail] = n
            end
        end
        if row < rows - 1 then
            n = idx + 1
            if Passable(n) and open[n] == nil then
                open[n] = true
                tail = tail + 1
                queue[tail] = n
            end
        end
    end
-- 2) 剩下的空气 = 被围住的候选。逐个灌水确认
    local tiles, sprites, region = {}, {}, {}
-- insetAll：所有空间合起来的"房间内部"标记（站在里面时该揭示的格）。
-- 内壁那一圈和外扩环（矿 / 岩石）故意不进去，见下面 Resolve 的注释。
    local insetAll = {}
    local seen = {}
    local roomCells = {}
    local cap = Cap("MaskMaxCells", 2048)
    local maxTiles = Cap("MaskMaxTiles", 4000)
    local function UnderCap(n)
        if cap == nil then return true end
        return n <= cap
    end
-- 豁免类型（原木 / 草块）：盖格子时跳过它们，保留原样
    local exemptType = BuildExemptTypes()
-- 矿石类型集合：贴在密闭空间内壁上的矿要从外面看是"未揭示"（和岩石一样），
-- 见下面 shellOre 的收集。这个表由 ore/registry.lua 维护，没有就用空表。
    local oreTypes = nil
    if type(Ore) == "table" and type(Ore.isOreId) == "table" then oreTypes = Ore.isOreId end
-- 液体类型集合（水 / 岩浆）已经在上面的 Passable 里建好并参与了灌水：
-- · 液体是"能灌进去的格"，所以被岩石围死的水窝 / 岩浆池本身就是一个密闭空间；
-- · 同时液体不能被选成假方块的贴图（否则整间房画成一片水），这里并进 fakeSkip。
-- 注：MaskLiquidOpen = false 时 liquidTypes 仍留着（只是不再让空间透气）。
    local fakeSkip = {}
    local id2
    for id2 in pairs(liquidTypes) do fakeSkip[id2] = true end
    if oreTypes ~= nil then
        for id2 in pairs(oreTypes) do fakeSkip[id2] = true end
    end
-- 墙的"能不能封住"判定：岩石（stone / deepslate / deepslate_top / 圆石 /
-- 深板岩圆石 / 矿）以及泥土 / 草方块。
-- 泥土和草方块也能作为遮罩的闭合墙（矿洞顶部常被土层封住），
-- 但它们不参与遮罩贴图 —— 遮罩上只会出现石头或深板岩
-- （见 SkinType / WallPickableTypes）。
-- 木板、原木、树叶等其它材料围出来的空间仍然不遮。
    local rockAllowed = RockOnlyTypes()
-- 墙里必须至少有一块岩石本体（纯土层的小空腔不遮，避免地表出现灰斑）
    local rockBody = RockBodyTypes()
-- 围合材料折算表（圆石/泥土/草方块→石头、深板岩圆石/深板岩顶面→深板岩），只用于挑遮罩贴图
    local skin = SkinType()
-- 圆石按"所在格的岩层"归属：深板岩层里的圆石盖深板岩，石头层里的盖石头。
-- 这样圆石围出的洞不会在深板岩层里补出一块突兀的石头。
    local stoneId = math.floor(tonumber(type(Blocks.IdOf) == "function" and Blocks.IdOf("stone") or 0) or 0)
    local deepslateId = math.floor(tonumber(type(Blocks.IdOf) == "function" and Blocks.IdOf("deepslate") or 0) or 0)
-- 强制遮罩方块（可选）：MaskForceBlock = "stone" 之类
    local forceType = 0
    if type(Config.MaskForceBlock) == "string" and Config.MaskForceBlock ~= ""
        and type(Blocks.IdOf) == "function" then
        forceType = math.floor(tonumber(Blocks.IdOf(Config.MaskForceBlock)) or 0)
    end
-- 兜底贴图：自动选出的方块没有贴图时用它
    local fallbackSprite = nil
    if type(Config.MaskFallbackBlock) == "string" and Config.MaskFallbackBlock ~= ""
        and type(Blocks.IdOf) == "function" then
        local fid = math.floor(tonumber(Blocks.IdOf(Config.MaskFallbackBlock)) or 0)
        if fid > 0 and type(Blocks.SpriteOf) == "function" then
            fallbackSprite = Blocks.SpriteOf(fid)
        end
    end
    local spaces, mapped, dropped = 0, 0, 0
    for col = 0, cols - 1 do
        for row = 0, rows - 1 do
            local startIdx = col * stride + row + 1
            if Passable(startIdx) and open[startIdx] == nil and seen[startIdx] == nil then
-- 从这个空气格开始灌，看它能不能跑出去
                local qh, qt = 1, 0
                local nCells = 0
                local closed = true
                local counts, order = {}, {}
-- 这片空间的外接矩形：假遮罩要把矩形里的东西一起盖掉（见下面第 3 步）
                local bMinC, bMaxC, bMinR, bMaxR = cols, -1, rows, -1
-- 贴在这片空间内壁上的"会自己露出来"的方块：矿（透视会把贴着空气的矿当成
-- 已暴露，照样画矿点）和液体（水色会透出来，等于在假岩层上开了个窗）。
-- 确认这间确实封闭之后，把它们一起盖成岩石 —— 也就是"液体也要挖开才揭示"。
                local shellOre, shellSeen = {}, {}
-- 这片空间的墙有没有不能封住的材料：有就不遮
-- （允许岩石 / 矿 / 圆石 / 泥土 / 草方块，见 RockOnlyTypes）
                local nonRockWall = false
-- 墙里有没有真正的岩石：纯土 / 纯草围出来的小空腔不遮（见 RockBodyTypes）
                local hasRockWall = false
                seen[startIdx] = true
                qt = qt + 1
                queue[qt] = startIdx
                while qh <= qt do
                    local idx = queue[qh]
                    qh = qh + 1
                    nCells = nCells + 1
                    local c0, r0 = ColRow(idx, stride)
                    if UnderCap(nCells) then
                        roomCells[nCells] = idx
                        if c0 < bMinC then bMinC = c0 end
                        if c0 > bMaxC then bMaxC = c0 end
                        if r0 < bMinR then bMinR = r0 end
                        if r0 > bMaxR then bMaxR = r0 end
                    else
-- 超过上限：太大，不是"被围死的小空间"，别遮（也省掉几千个控件）。
-- 但灌水不能就此停手 —— 停在这里的话，这个连通块剩下的格子没进 seen，
-- 它们会在外层循环里被当成"另一个小房间"重新灌一遍，然后被遮掉一半。
-- 所以继续灌到灌完为止，只标 seen 不记格子（整块最多也就整张图那么大）。
                        closed = false
                    end
-- ★ 地图边界当"墙"（需求 2026-12-13："矿物在地图边界时会被主动揭示"）：
--   旧写法在这里判断"贴到边界就置 closed = false"（外面是虚空、不算密闭），
--   于是贴着边界的封闭矿洞永远不遮 —— 洞内的矿和墙上的矿全露在外面，
--   看上去就是"边界上的矿被主动揭示了"。地图边界外侧本来就是过不去的硬边
--   （玩家会被 Control.Bounds 夹住），按墙处理才和玩法一致：不再因为"贴着边界"否定密闭。
-- 邻居必须夹在地图内：types[] 是整表读取，越界的 n 会读到 nil，
-- 被当成"空气"继续灌 —— 一灌就是无限往外扩，直接把游戏卡死。
                    for k = 1, 4 do
                        local n = nil
                        if k == 1 then
                            if c0 > 0 then n = idx - stride end
                        elseif k == 2 then
                            if c0 < cols - 1 then n = idx + stride end
                        elseif k == 3 then
                            if r0 > 0 then n = idx - 1 end
                        else
                            if r0 < rows - 1 then n = idx + 1 end
                        end
                        if n ~= nil then
                            local t = types[n]
                            if Passable(n) then
                                if open[n] ~= nil then
-- 和外面的空气连通：不是密闭空间（不 break：要灌完整块，见上）
                                    closed = false
                                elseif seen[n] == nil then
                                    seen[n] = true
                                    qt = qt + 1
                                    queue[qt] = n
                                end
                            elseif liquidOpen and liquidTypes[t] == true then
-- 边界是液体（水 / 岩浆）：这一片不算"密闭"（液体不参与遮罩，见文件头），
-- 不 break —— 要灌完整块，见上面超上限那条注释。
                                closed = false
                            elseif UnderCap(nCells) then
-- 墙：记下它是什么方块，后面拿来当假遮罩。
-- 先折算成"石头 / 深板岩"两族（skin）：遮罩只允许这两种贴图，
-- 圆石围出的洞也算石头（深板岩圆石算深板岩），不会漏掉整间。
                                local ct = skin[t] or t
-- 圆石按所在格岩层折算：深板岩层 → 深板岩，其余 → 石头
                                if ct == stoneId and deepslateId > 0
                                    and layers ~= nil and layers[n] == "deepslate" then
                                    ct = deepslateId
                                end
                                local c2 = counts[ct]
                                if c2 == nil then
                                    counts[ct] = 1
                                    order[#order + 1] = ct
                                else
                                    counts[ct] = c2 + 1
                                end
-- 墙体门槛：围住空间的墙必须是岩石 / 泥土 / 草方块。
-- 只要有一面墙是木板、原木、树叶、玩家自建方块…，这片空间就不遮。
-- 另外整间墙里至少要有**一块岩石**：纯土层的小空腔（地表草皮下）不盖，
-- 否则近地表会冒出灰色石块。真正的矿洞贴着岩层，不受影响。
-- 不用 break：要灌完整块。
                                if rockAllowed[t] ~= true then
                                    nonRockWall = true
                                end
                                if rockBody[t] == true then
                                    hasRockWall = true
                                end
-- 这面墙是矿（贴着里面的空气）：先记下格子，等确认这间确实封闭后一起盖上。
-- 液体不在收集范围里：液体格永远不盖。
                                if shellSeen[n] == nil and oreTypes ~= nil and oreTypes[t] == true then
                                    shellSeen[n] = true
                                    shellOre[#shellOre + 1] = n
                                end
                            end
                        end
                    end
                end
                if closed and nCells > 0 then
                    local wallType = 0
                    if forceType > 0 then
                        wallType = forceType
                    else
-- 遮罩贴图只有两种：石头 / 深板岩（allow = WallPickableTypes）。
-- 木板 / 泥土 / 矿石即使数量再多也不会被选成假方块；
-- 圆石 / 深板岩圆石已在统计时折算进这两族（见 skin）。
                        wallType = DominantType(counts, order, fakeSkip, WallPickableTypes()) or 0
                    end
-- 边界上没有石头也没有深板岩（例如整间被基岩 / 纯圆石围死）：
-- 按这片空间所在的岩层补一种，避免整间被丢掉，也不会冒出第三种材质。
                    if wallType == 0 and type(Blocks.IdOf) == "function" then
                        local want = "stone"
                        if layers ~= nil and layers[startIdx] == "deepslate" then want = "deepslate" end
                        wallType = math.floor(tonumber(Blocks.IdOf(want)) or 0)
                    end
                    local sprite = nil
                    if wallType > 0 and type(Blocks.SpriteOf) == "function" then
                        sprite = Blocks.SpriteOf(wallType)
                    end
                    if sprite == nil then
                        sprite = fallbackSprite
                        if sprite ~= nil and wallType == 0 and type(Blocks.IdOf) == "function" then
                            wallType = math.floor(tonumber(Blocks.IdOf(Config.MaskFallbackBlock)) or 0)
                        end
                    end
-- 不能封住的墙 / 定不出方块：这间不遮。
-- · nonRockWall = 墙里混了木板 / 原木 / 树叶等不能当闭合墙的材料；
-- 泥土和草方块已经不在此列（它们可以封住矿洞，但只折算成石头贴图）；
-- · hasRockWall 为假 = 整间只有土 / 草，没有岩石 —— 地表小土坑不盖，
-- 免得草皮下面出现灰斑；
-- · sprite == nil / wallType <= 0 = 连"用哪种方块盖"都定不下来，宁可这间不遮，
-- 也不能用类型 0 去建控件（类型 0 会让渲染每帧都判成"贴图不符"→ 删了重建）。
                    if nonRockWall or not hasRockWall or sprite == nil or wallType <= 0 then
                        dropped = dropped + 1
                    else
-- 3) 要盖的格子：空间里的空气，加上（可选的）这片空间外接矩形里的所有
-- 格子。只盖空气的话，房间里摆的方块（贴地/贴墙那些）会从假遮罩旁
-- 漏出来 —— 外面看到的是"岩石里嵌着一块箱子"。整块矩形都盖掉以后，
-- 外面看到的是一整片岩层，正好是需求要的"假遮罩"。
-- 矩形里要是还有另一处露天的空气（别的洞天的口子），跳过它：
-- 不能把玩家本来能看见的空气糊上。
                        local cellList = {}
                        local cellCount = 0
                        local picked = {}
-- 哪些格算"房间内部"：站在屋里时只揭示这些（见 Resolve）。
-- 内壁那一圈和外扩环（矿 / 岩石）不算内部 —— 站在屋里也仍旧盖着，
-- 否则顺着墙就能看见矿点，"未揭示"白做。
                        local inset = {}
                        local i
                        for i = 1, nCells do
                            local idx = roomCells[i]
                            cellCount = cellCount + 1
                            cellList[cellCount] = idx
                            picked[idx] = true
                            inset[idx] = true
                        end
                        if Config.MaskCoverBox == true then
                            for c = bMinC, bMaxC do
                                local base = c * stride
                                for r = bMinR, bMaxR do
                                    local idx = base + r + 1
                                    local t = types[idx]
-- 只盖"实心格"：矩形里的空气要么是这间房自己的（已经 picked），要么是别的
-- 洞天的口子 —— 后者绝不能糊上，否则玩家本来能看见的地方被盖成石头。
                                    if picked[idx] == nil and open[idx] == nil and tiles[idx] == nil
                                        and t ~= nil and exemptType[t] ~= true
                                        and liquidTypes[t] ~= true then
                                        cellCount = cellCount + 1
                                        cellList[cellCount] = idx
                                        picked[idx] = true
                                        inset[idx] = true
                                    end
                                end
                            end
                        end
-- 外接矩形之外再糊几圈岩壁（MaskCoverMargin）：
-- 房间内壁后面那一层常常嵌着矿，只盖到矩形边界时，外面正好看得见贴墙的矿点。
-- 这一圈不算"房间内部"，站在屋里也继续盖着（不然靠矿点就能读出房间轮廓）。
                        local margin = 0
                        if Config.MaskCoverMargin ~= nil then
                            local m = math.floor(tonumber(Config.MaskCoverMargin) or 0)
                            if m > 0 then margin = math.min(m, 4) end
                        end
                        if margin > 0 then
                            local outerMinC, outerMaxC = bMinC - margin, bMaxC + margin
                            local outerMinR, outerMaxR = bMinR - margin, bMaxR + margin
                            for c = outerMinC, outerMaxC do
                                if c >= 0 and c <= cols - 1 then
                                    local base = c * stride
                                    for r = outerMinR, outerMaxR do
                                        if r >= 0 and r <= rows - 1 then
                                            local idx = base + r + 1
                                            local t = types[idx]
                                            if t ~= nil and picked[idx] == nil and open[idx] == nil
                                                and tiles[idx] == nil and exemptType[t] ~= true
                                                and liquidTypes[t] ~= true then
                                                cellCount = cellCount + 1
                                                cellList[cellCount] = idx
                                                picked[idx] = true
                                            end
                                        end
                                    end
                                end
                            end
                        end
-- 内壁上的矿 / 液体：矩形覆盖管不到它们（它们在矩形外一圈，属于"墙"），
-- 但外面正好能看见它们，所以单独补进来，按"未揭示"贴图盖。
                        for i = 1, #shellOre do
                            local idx = shellOre[i]
                            if picked[idx] == nil and tiles[idx] == nil then
                                cellCount = cellCount + 1
                                cellList[cellCount] = idx
                                picked[idx] = true
                            end
                        end
                        if maxTiles ~= nil and mapped + cellCount > maxTiles then
                            dropped = dropped + 1
                        else
                            spaces = spaces + 1
                            for i = 1, cellCount do
                                local idx = cellList[i]
                                local wantSprite = sprite
                                local t = types[idx]
                                if t ~= nil then
                                    local hidden = HiddenOreSprite(t, idx, layers)
                                    if hidden ~= nil then wantSprite = hidden end
                                end
                                tiles[idx] = wallType
                                sprites[idx] = wantSprite
                                region[idx] = spaces
                                if inset[idx] == true then insetAll[idx] = true end
                            end
                            mapped = mapped + cellCount
                        end
                    end
                end
            end
        end
    end
    Mask.builds = Mask.builds + 1
    Mask.spaces = spaces
    Mask.cells = mapped
    Mask.dropped = dropped
    Publish(tiles, sprites, region, spaces, mapped, LocalSpace(region), insetAll)
    if not Mask.logged then
        Mask.logged = true
        Util.LogBoth("sealed mask: spaces=" .. tostring(spaces) .. " cells=" .. tostring(mapped),
            L"[MCF] 闭合空间遮罩: ", tostring(spaces), L" 个空间 / ", tostring(mapped), L" 格")
    end
    return true
end
-- 人物在动，但他没改变方块表：只需要把"本机所在空间"的豁免重算一下，
-- 不用重建整张表（这是每帧都跑的，必须便宜）
local function RefreshExempt()
    local snap = Mask.snapshot
    if snap == nil then return end
    local exempt = LocalSpace(snap.region)
    if exempt == snap.exempt then return end
    Publish(snap.tiles, snap.sprites, snap.region, snap.spaces, snap.cells, exempt, snap.inset)
end
-- 矿透是否到了"揭示遮罩"的档位：默认 3（全透）；0 = 永不揭示
local function XrayRevealMode()
    local want = tonumber(Config.MaskRevealXrayMode)
    if want == nil or want <= 0 then return false end
    if type(Ore) ~= "table" or type(Ore.Xray) ~= "table" then return false end
    return (tonumber(Ore.Xray.mode) or 0) >= want
end
-- 矿透切换后让绘制层强制重算一次（快照没变，等不到 snapChanged）
function Mask.RequestRefresh()
    Mask.drawDirty = true
end
-- 每渲染帧调一次（blocks/render.lua 的 FrameOnUpdate）。方块表没变时几乎零成本。
function Mask.Update()
    Mask.frame = Mask.frame + 1
-- 揭示开关每帧刷新：Resolve 是热路径，不能在那里现查 Ore 表
    Mask.reveal = XrayRevealMode()
-- 运行期开关每帧同步一次：静态配置可能被外部改，SetEnabled 也可能还没人调过
    Mask.live = Mask.Enabled()
    if Mask.live ~= true then
        if Mask.snapshot ~= nil then
            Mask.snapshot = nil
            Mask.revision = nil
            Mask.stride = 0
            Mask.spaces, Mask.cells, Mask.dropped = 0, 0, 0
-- 发布序号递增：_MCF_world 靠它识别新旧，"被遮空气格"缓存必须跟着作废，
-- 否则遮罩关掉之后贴墙的矿点还要等模块下次同步才会画回来。
            Mask.publishRev = (Mask.publishRev or 0) + 1
            Mask.drawDirty = true
        end
        return
    end
    if not GridGrid.IsReady() then return end
    if Blocks.stride < 1 then return end
    local rev = Blocks.revision
    if rev == nil then return end
-- 空图快路径：一个方块都没有 → 一定是全开放，不必灌一遍整张图
    if (Blocks.count or 0) == 0 then
        if Mask.revision ~= rev or Mask.stride ~= Blocks.stride then
            Mask.revision = rev
            Mask.stride = Blocks.stride
            Mask.spaces, Mask.cells, Mask.dropped = 0, 0, 0
            Publish({}, {}, {}, 0, 0, nil, {})
        end
        return
    end
    local dirty = (Mask.revision ~= rev) or (Mask.stride ~= Blocks.stride)
    if dirty then
-- 合并抖动（性能）：灌水 / 挖矿会在很短的几帧里连续改动方块表，每次改动都重建
-- 一遍遮罩是纯浪费。这里要求"方块表安静了 N 帧"再重建；另有硬上限
-- MaskForceRebuildFrames —— 一直在流动的液体也不会让遮罩永久过期。
-- 注意判据不能写"距上次重建多久"：连续流动时那个条件永远等不到。
        if Mask.dirtyFrame == nil then Mask.dirtyFrame = Mask.frame end
        if Mask.seenRev == rev and Mask.seenStride == Blocks.stride then
            Mask.quietFrames = (Mask.quietFrames or 0) + 1
        else
            Mask.quietFrames = 0
        end
        Mask.seenRev, Mask.seenStride = rev, Blocks.stride
        local wait = Limit("MaskRebuildFrames", 4)
        local maxAge = Limit("MaskForceRebuildFrames", 30)
        local quiet = (Mask.quietFrames or 0) >= wait
        local tooOld = (Mask.frame - Mask.dirtyFrame) >= maxAge
        if quiet or tooOld then
            Mask.lastBuildFrame = Mask.frame
            Mask.dirtyFrame, Mask.quietFrames = nil, 0
            if Rebuild() then
                Mask.revision = rev
                Mask.stride = Blocks.stride
            else
-- 算不出来（布局还没同步 / 地图太大）：清掉旧遮罩，别拿着过期数据乱盖
                if Mask.snapshot ~= nil then Mask.snapshot = nil end
                Mask.dirtyFrame = Mask.frame  -- 过一会儿再试
            end
        end
    else
        Mask.dirtyFrame, Mask.quietFrames = nil, 0
        Mask.seenRev, Mask.seenStride = rev, Blocks.stride
    end
    RefreshExempt()
end
-- 渲染查询：这一格该不该被遮。返回 假方块类型 id, 贴图名；nil = 不遮。
-- 必须便宜：每帧要按 ScanBudget 调几百次。
function Mask.Resolve(col, row)
-- 运行期开关（详情投票 / 饥饿强制关闭）：关掉就一律不遮
-- 只读一个预计算好的布尔，比连查两个配置字段便宜，热路径上也安全。
    if Mask.live ~= true then return nil, nil end
-- 矿透全透：整片遮罩让位，洞穴和矿石直接可见
    if Mask.reveal == true then return nil, nil end
    local snap = Mask.snapshot
    if snap == nil then return nil, nil end
    local idx = Blocks.IndexSafe(col, row)
    if idx == nil then return nil, nil end
    local typeId = snap.tiles[idx]
    if typeId == nil or typeId <= 0 then return nil, nil end
-- 本机人物站的这个空间对本机不遮 —— 但只豁免"房间内部"（空气 + 屋里摆的
-- 液体）。内壁那一圈和外扩环（矿 / 岩石）仍旧盖着：否则站在屋里顺着墙就能
-- 看见矿点，等于把"这里有矿"透给了外面。
    if snap.exempt ~= nil and snap.region[idx] == snap.exempt
        and (snap.inset == nil or snap.inset[idx] == true) then
        return nil, nil
    end
    local sprite = snap.sprites[idx]
    if sprite == nil then return nil, nil end
    return typeId, sprite
end
-- 清空（换图 / 重开一局时用）
-- ★ 刻意**不**重置 Mask.enabled：那是本局的配置态（投票结果），
-- 重开 / 判图不该把玩家投出来的"关闭"又悄悄打开。
function Mask.Reset()
    Mask.snapshot = nil
    Mask.revision = nil
    Mask.stride = 0
    Mask.spaces = 0
    Mask.cells = 0
    Mask.dropped = 0
    Mask.logged = false
    Mask.dirtyFrame, Mask.quietFrames = nil, 0
    Mask.seenRev, Mask.seenStride = nil, nil
    Mask.lastBuildFrame = -1000
    Mask.live = Mask.Enabled()
    Mask.drawDirty = true
end
-- 调试/状态栏用
function Mask.Stats()
    local snap = Mask.snapshot
    return {
        enabled = Mask.Enabled(),
        spaces = snap ~= nil and (snap.spaces or 0) or 0,
        cells = snap ~= nil and (snap.cells or 0) or 0,
        dropped = Mask.dropped or 0,
        builds = Mask.builds or 0,
        exempt = snap ~= nil and snap.exempt or nil,
        runtime = Mask.enabled ~= false,
    }
end
