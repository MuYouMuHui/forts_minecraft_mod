local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
-- 准备：清空床记录（真正的布点要等地形铺完）
function BW.Prepare(detail)
    data = data or {}
    data.mcfBeds = {}
    data.mcfBWBedShell = {}
    data.mcfNoRespawn = nil   -- 床战允许复活（拆了床才禁复活，见 BW.OnBedRemoved / TeamBedDown）
-- 新一局：所有队伍的床都还是好的（拆床状态由 bed.lua 在拆掉整张床后重新写入）
    data.mcfBWBedsDown = {}
    BW.bedPlaced = false
-- 保护区域：新一局先清掉（真正的中心格要等地形铺完、岛与村民都落位后才能算）
    data.mcfBWProtect = nil
    data.mcfBWSpawns = nil
-- 地图主题：新一局先清掉上一局的抽取结果（真正的值在地形生成时抽出来写回）
    data.mcfBWTheme = nil
-- 出生点坐标的算法版本号：跟着坐标一起清（真正的值在 PostGenerate 写）
    data.mcfBWSpawnVer = nil
-- 自愈重试标记也一起清：新一局的输入可能和上一局一模一样，
-- 留着它会让 EnsureProtect 以为"这个输入已经试过"而不重建。
    BW.protectKey = nil
    -- 起床战争新增共享状态：只在字段缺失时初始化，重进 / 中途加入不清空主机数据。
    if type(data.mcfBWVillagers) ~= "table" then data.mcfBWVillagers = {} end
    if type(data.mcfBWIslands) ~= "table" then data.mcfBWIslands = {} end
    if type(data.mcfBWDropSeq) ~= "table" then data.mcfBWDropSeq = {} end
    if type(data.mcfBWNextDropFrame) ~= "table" then data.mcfBWNextDropFrame = {} end
    if type(data.mcfBWDrops) ~= "table" then data.mcfBWDrops = {} end
    if type(data.mcfXP) ~= "table" then data.mcfXP = {} end
    if type(data.mcfTotalXP) ~= "table" then data.mcfTotalXP = {} end
    if type(data.mcfLevel) ~= "table" then data.mcfLevel = {} end
    if type(data.mcfLevelFlashFrame) ~= "table" then data.mcfLevelFlashFrame = {} end
    if type(data.mcfBWShopOpen) ~= "table" then data.mcfBWShopOpen = {} end
    local islands = BW.Islands()
-- 掉落过滤钩子：运行期再挂一次（加载顺序不确定时，文件尾那次可能还没 Blocks）
    if type(Blocks) == "table" then Blocks.DropAllowed = BW.DropAllowed end
    LogBoth("bedwars prepared: islands=" .. tostring(#islands),
        L"[MCF] 起床战争准备: 队伍岛 ", #islands)
    return true
end
-- 布床：只在两座家岛放蓝(1 队) / 红(2 队)两张床，并派生每岛的村民与掉落点。
-- data.mcfBeds[key] = { col, row, color, team, part } —— 拆床判负直接读这张表。
function BW.PostGenerate()
    if data == nil then return true end
    if BW.bedPlaced then return true end
    BW.bedPlaced = true
-- 布点端读到的主题：和生成端 / 铺块端两条日志能对齐，装饰没换主题时直接看这里
    local themeId = "?"
    local src = Source()
    if type(src) == "table" and type(src.SkyTheme) == "function" then
        local okTheme, theme = MCF_Invoke(src.SkyTheme)
        if okTheme and type(theme) == "table" then themeId = tostring(theme.id) end
    end
    LogBoth("bedwars post-generate: theme=" .. themeId, L"[MCF] 起床战争布点: 主题 ", themeId)
    data.mcfBeds = data.mcfBeds or {}
    if type(data.mcfBWBedShell) ~= "table" then data.mcfBWBedShell = {} end
    local islands = BW.Islands()
    if #islands == 0 then
        LogBoth("bedwars: no island layout, beds skipped", L"[MCF] 起床战争: 没有空岛布局，跳过布床")
        return true
    end
    local cfg = Cfg()
    -- ★ 需求：起床战争仅保留蓝色床（1 队）与红色床（2 队），其它颜色队伍不生成。
    -- 16 色床物品 / 方块仍然保留，玩家在其它模式可自行放置。
    local colors = (type(cfg.HomeBedColors) == "table") and cfg.HomeBedColors or { "blue", "red" }
    local bedApi = (type(Blocks) == "table") and Blocks.Bed or nil
    local placed = 0
    for i = 1, math.min(#islands, 2) do
        local island = islands[i]
        -- ★ 床色跟岛上的队伍（island.home）走，不再按"第几座岛"排：
        -- 1 队（蓝）在空岛左侧家岛、2 队（红）在右侧（见 IslandRecipe）。
        local team = math.floor(tonumber(island.home) or i)
        local color = colors[team] or "blue"
        -- ★ 布局（用户需求：床再向后移一格）：床占基地后方"岛心退 2~3 格"两格，
        -- 床头在更靠后的那格 —— 1 队床头在西（_west 镜像贴图），
        -- 2 队床头在东（默认贴图），左右严格镜像。列号统一走 BW.BedCells，
        -- 出生点（SpawnPointFor）读同一份，永不脱节。
        -- 家岛平台已随床后移加宽 1 格（terrain/source.lua，pad 2→3），
        -- 床头那格仍是平地。
        local colHead, colFoot = BW.BedCells(island)
        -- ★ bedRow 由空岛生成阶段定好 = 岛面（topRow）上方那一格。
        -- 床贴图把床体画在格子下半部，所以这一格正好"坐在"草地上。
        local row = math.floor(tonumber(island.bedRow) or (island.topRow or 0))
        -- 床贴图带方向：床头在西用 _west 那一组，床头在东用默认组 ——
        -- 两格拼起来才是"床腿在外侧、枕头朝后"的完整床（见 blocks/bed.lua 的 SHAPES）。
        local headName, footName
        if colHead < colFoot then
            headName = color .. "_bed_head_west"
            footName = color .. "_bed_foot_west"
        else
            headName = color .. "_bed_head"
            footName = color .. "_bed_foot"
        end
        local hId = Blocks.IdOf(headName) or 0
        local fId = Blocks.IdOf(footName) or 0
        if hId == 0 or fId == 0 then
            LogBoth("bedwars: bed block missing for " .. tostring(color),
                L"[MCF] 起床战争: 缺少床方块 ", tostring(color))
        else
            -- 落床前清空两格：洞穴入口 / 上一局残留 / 装饰都可能压在这里，
            -- 不清就会出现"床只露出半截"的观感。
            if type(Blocks.Remove) == "function" then
                MCF_Invoke(Blocks.Remove, colHead, row, true)
                MCF_Invoke(Blocks.Remove, colFoot, row, true)
            end
            -- 直接摆两块再补配对记录：
            -- · 不用 Blocks.Bed.PlacePair 是因为它会顺带播放"放床"音效，
            -- 开局生成阶段凭空响两下很怪；
            -- · 但要手工补 Bed.Link —— 不写配对的话拆掉一半另一半会留在原地。
            local okPair = false
            if Blocks.Place(colHead, row, hId) then
                okPair = Blocks.Place(colFoot, row, fId)
                if not okPair then
                    MCF_Invoke(Blocks.Remove, colHead, row, true)
                end
            end
            if okPair then
                if bedApi ~= nil and type(bedApi.Link) == "function" then
                    MCF_Invoke(bedApi.Link, colHead, row, colFoot, row,
                        headName, footName)
                end
                data.mcfBeds[tostring(colHead) .. "," .. tostring(row)] = {
                    col = colHead, row = row, color = color, team = team,
                    part = "head",
                }
                data.mcfBeds[tostring(colFoot) .. "," .. tostring(row)] = {
                    col = colFoot, row = row, color = color, team = team,
                    part = "foot",
                }
                -- ★ 需求：床的下方两格换成基岩 —— 床底防爆（基岩抗性 3600000，
                -- TNT 阈值 12 远远炸不动），也无法从床正下方挖穿偷床。
                -- 床坐岛面上方一格（bedRow = topRow + up），"床下方" = row - up，
                -- 正好是岛面那两格（床头下 / 床脚下）。生成期各端同算，无需 BlockSync。
                local up = 1
                if type(mcf_api_GetUpSign) == "function" then
                    local okU, u = MCF_Invoke(mcf_api_GetUpSign)
                    if okU and (u == 1 or u == -1) then up = u end
                end
                local rowBelow = row - up
                local bedrockId = Blocks.IdOf("bedrock") or 0
                if bedrockId ~= 0 and type(Blocks.Place) == "function" then
                    MCF_Invoke(Blocks.Remove, colHead, rowBelow, true)
                    MCF_Invoke(Blocks.Place, colHead, rowBelow, bedrockId)
                    MCF_Invoke(Blocks.Remove, colFoot, rowBelow, true)
                    MCF_Invoke(Blocks.Place, colFoot, rowBelow, bedrockId)
                end
                -- 床外围包一圈深板岩：床占两格，外围 4 列 x 3 行的外框去掉
                -- 床自身、床下基岩，还剩 8 格就是这一圈。
                -- 只填空格 —— 台阶列的地面、已有的方块、床下基岩一律不动，
                -- 环形自然贴着地形（外侧台阶低一格时那格就是空的，正好补上）。
                -- 主题用床楼 / 石洞接管掩体时不包这一圈
                local shellId = Blocks.IdOf("deepslate") or 0
                if BW.BedShellEnabled() and shellId ~= 0 and type(Blocks.Place) == "function"
                    and type(Blocks.At) == "function" then
                    local lo = math.min(colHead, colFoot)
                    local hi = math.max(colHead, colFoot)
                    for c = lo - 1, hi + 1 do
                        for r = row - up, row + up, up do
                            local onBed = (r == row)
                                and (c == colHead or c == colFoot)
                            local onBedrock = (r == rowBelow)
                                and (c == colHead or c == colFoot)
                            local edge = (c == lo - 1) or (c == hi + 1)
                                or (r == row + up)
                            if edge and not onBed and not onBedrock
                                and (Blocks.At(c, r) or 0) == 0 then
-- 记住围壳格：破坏功能关闭时按旧羊毛口径放行（见 04_decorate_rules）
                                if Blocks.Place(c, r, shellId) then
                                    data.mcfBWBedShell[tostring(c) .. "," .. tostring(r)] = true
                                end
                            end
                        end
                    end
                end
                placed = placed + 2
            end
        end
    end
    -- 主题掩体（床楼 / 石洞）：先于发生器 / 村民 / 末影箱落位，后者的空格选址会避开墙体
    BW.BuildBedCovers(islands)
    -- 两件事要分开记：
    -- · data.mcfBWIslands —— 每座岛一份资源发生器数据（和有没有村民无关）
    -- · data.mcfBWVillagers —— 只有家岛才有的"商店村民"（每队 1 个）
    -- 以前一个数组既当发生器又当店铺，结果"少放几个村民"会导致整座岛不再产矿。
    local gens, shops = {}, {}
    local src = Source()
    if src ~= nil and type(src.islands) == "table" then
        local all = src.islands
        for i = 1, #all do
            local island = all[i]
            local x, y = BW.IslandWorld(island)
            if x ~= nil and y ~= nil then
                -- ★ 家岛朝向：前 = 朝地图中央。1 队（左家岛）前 = 东(+1)，
                -- 2 队（右家岛）前 = 西(-1)；野岛 home=0，用不到偏移。
                local isHome = (island.kind == "home")
                local dir = (math.floor(tonumber(island.home) or 0) == 2) and -1 or 1
                local midCol = BW.CenterCol(island)
                if midCol == nil then midCol = math.floor((island.colMin + island.colMax) * 0.5) end
                -- ★ 家岛：铁发生器顶到"平台前缘"，村民在它后方 1 格（面朝基地）。
                -- 位置一律按 **平坦顶面** 取（BW.FlatRange = 地表与岛面同高、
                -- 且不含最外那圈崖边列），而不是"岛心往前固定 6 格"。
                -- ★ 用户实机反馈"铁生成的位置太离谱了"：小地图上家岛只有 9 格宽、
                -- 平台只到岛心 ±3 格，旧公式的"岛心前 6 格"直接越过平台落在
                -- 台阶 / 岛缘上 —— 铁锭掉在崖边，站位还比平台低 1~2 格。
                -- 现在落点一定在平地上，且离岛缘至少 1 格。
                -- 先定列、再反推坐标（BW.ColCenterX / BW.ColTopY）：偶数宽度岛
                -- 的岛心在格边界上，用岛心加偏移会差半格、抖动还会跨格。
                local ironCol, vilCol = midCol, midCol
                if isHome then
                    local flatL, flatR = BW.FlatRange(island)
                    if flatL ~= nil then
                        local front = (dir > 0) and flatR or flatL  -- 朝地图中央那一侧的边缘
                        local back = (dir > 0) and flatL or flatR
                        ironCol = front
                        -- 出生点最多占"岛心往前 SPAWN_MAX_STEP 格"，
                        -- 村民至少再往前 1 格（别和复活落点抢同一格）
                        local minVil = midCol + dir * (BW.SPAWN_MAX_STEP + 1)
                        if dir > 0 then
                            if ironCol < minVil then ironCol = minVil end
                            if ironCol > flatR then ironCol = flatR end
                        else
                            if ironCol > minVil then ironCol = minVil end
                            if ironCol < flatL then ironCol = flatL end
                        end
                        vilCol = ironCol - dir
                        if dir > 0 then
                            if vilCol < back then vilCol = back end
                        else
                            if vilCol > back then vilCol = back end
                        end
                        if vilCol == ironCol then vilCol = ironCol - dir end
                    end
                    -- 最终夹取：不越岛、也不落到最外那圈崖边列（窄岛留 1 格余量）
                    local lo, hi = island.colMin, island.colMax
                    if hi - lo >= 3 then lo, hi = lo + 1, hi - 1 end
                    if ironCol < lo then ironCol = lo end
                    if ironCol > hi then ironCol = hi end
                    if vilCol < lo then vilCol = lo end
                    if vilCol > hi then vilCol = hi end
                    if vilCol == ironCol then
                        vilCol = ironCol - dir
                        if vilCol < lo or vilCol > hi then vilCol = ironCol end
                    end
                end
                local ironX, ironY = x, y
                if isHome then
                    ironX = BW.ColCenterX(ironCol)
                    ironY = BW.ColTopY(island, ironCol) or y
                end
                gens[#gens + 1] = {
                    id = "bw_g_" .. tostring(i), island = i,
                    x = ironX, y = ironY,
                    profile = island.profile, kind = island.kind,
                    col = isHome and ironCol or midCol,
                    row = island.bedRow,
                }
                -- 需求：不是每座岛都摆村民 —— 只在两端家岛各放 1 个商店村民。
                -- ★ 村民站在铁发生器后方一格、面朝基地 —— 与出生点 / 床相望。
                if island.kind == "home" then
                    local teamIdx = math.floor(tonumber(island.home) or (#shops + 1))
                    if teamIdx < 1 or teamIdx > 2 then teamIdx = (#shops % 2) + 1 end
                    local vx = BW.ColCenterX(vilCol)
                    local vy = BW.ColTopY(island, vilCol) or y
                    shops[#shops + 1] = {
                        id = "bw_shop_" .. tostring(#shops + 1),
                        island = #shops + 1,
                        x = vx, y = vy, team = teamIdx,
                        col = vilCol,
                        row = island.bedRow,
                    }
                    if type(MCFMob) == "table" and type(MCFMob.Spawn) == "function" then
                        -- 外观随机（衣服款式 + 职业），seed 取共同世界序号：
                        -- 各端各挑各的会分叉，按共同 seed 走确定性取模才一致。
                        local seed = 0
                        if type(Grid.Api) == "table" and type(Grid.Api.WorldSerial) == "function" then
                            local okS, serial = MCF_Invoke(Grid.Api.WorldSerial)
                            if okS then seed = math.floor(tonumber(serial) or 0) end
                        end
                        seed = seed * 31 + #shops * 7 + teamIdx
                        local style, work
                        if type(MCFVillagers) == "table" and type(MCFVillagers.RandomLook) == "function" then
                            local okL, s, w = MCF_Invoke(MCFVillagers.RandomLook, seed, true)
                            if okL then style, work = s, w end
                        end
                        MCF_Invoke(MCFMob.Spawn, "villager_shop", vx, vy, {
                            team = teamIdx,
                            tag = #shops,
                            style = style,
                            work = work,
                            facing = -dir,  -- 面朝基地（与"前"相反的一侧）
                        })
                    end
                end
            end
        end
    end
    data.mcfBWIslands = gens
    data.mcfBWVillagers = shops
-- 出生岛末影箱：每座家岛放 1 个，落在"平顶平台上、还没被铁发生器 / 村民占用"的列。
-- 从上往下取第一个空格（bedRow 是岛面上方那一格），找不到就只记日志、不阻塞生成。
    data.mcfBWEnderChests = BW.PlaceEnderChests(islands, gens, shops)
-- 玩家初始点：家岛的出生坐标（保护区域要用，重进自愈也要靠它重建）
    local spawnPts = {}
    for i = 1, #islands do
        local island = islands[i]
        if type(island) == "table" and island.kind == "home" then
            local team = math.floor(tonumber(island.home) or 0)
            if team > 0 then
                local okS, sx, sy = MCF_Invoke(BW.SpawnPointFor, nil, team, 0, 1)
                if okS and sx ~= nil and sy ~= nil then
                    spawnPts[#spawnPts + 1] = { x = sx, y = sy, team = team }
                end
            end
        end
    end
    data.mcfBWSpawns = spawnPts
-- 给这份坐标打上算法版本（出生点从"床上"改到"岛心"）：旧存档里同名字段存的
-- 是床位坐标，读完版本号对不上就只当最后兜底用（见 BW.HomeSpawnFallback）。
    data.mcfBWSpawnVer = BW.SPAWN_VERSION
-- 日志里带上实际坐标：复活点从"床上"改到"岛心"之后，这是唯一能在 log.txt
-- 里直接核对"人到底站在哪一格"的地方（联机时按各端同一份共同数据算出来）。
    do
        local parts = {}
        for i = 1, #spawnPts do
            local s = spawnPts[i]
            parts[#parts + 1] = "team" .. tostring(s.team) .. "="
                .. string.format("%.0f,%.0f", tonumber(s.x) or 0, tonumber(s.y) or 0)
        end
        LogBoth("bedwars: home spawn points (island centre) " .. table.concat(parts, " "),
            L"[MCF] 起床战争: 出生点(岛心) ", table.concat(parts, " "))
    end
-- 家岛体检日志：宽度 / 平顶列区间 / 村民与铁发生器的落列 —— 用户反馈过
-- "出生岛太小""铁生成的位置太离谱"，这两个值改完后一眼就能在 log.txt 里核对。
-- gens 是按"全部岛（含野岛 / 中央岛）"的顺序写的，这里先挑出家岛那几条，
-- 顺序与 BW.Islands() 一致（都是从左到右），所以第 i 座家岛配第 i 条。
    do
        local homeGens = {}
        for k = 1, #gens do
            if type(gens[k]) == "table" and gens[k].kind == "home" then
                homeGens[#homeGens + 1] = gens[k]
            end
        end
        local parts = {}
        for i = 1, #islands do
            local isl = islands[i]
            if type(isl) == "table" and isl.kind == "home" then
                local team = math.floor(tonumber(isl.home) or 0)
                local w = math.floor((tonumber(isl.colMax) or 0)
                    - (tonumber(isl.colMin) or 0)) + 1
                local flatL, flatR = BW.FlatRange(isl)
                local shopCol, genCol = nil, nil
                for k = 1, #shops do
                    if type(shops[k]) == "table"
                        and math.floor(tonumber(shops[k].team) or 0) == team then
                        shopCol = shops[k].col
                    end
                end
                local g = homeGens[i]
                if type(g) == "table" then genCol = g.col end
                parts[#parts + 1] = "team" .. tostring(team)
                    .. " w=" .. tostring(w)
                    .. " flat=" .. tostring(flatL or -1) .. ".." .. tostring(flatR or -1)
                    .. " shop_col=" .. tostring(shopCol or -1)
                    .. " gen_col=" .. tostring(genCol or -1)
            end
        end
        LogBoth("bedwars: home islands " .. table.concat(parts, " | "),
            L"[MCF] 起床战争: 家岛 ", table.concat(parts, " | "))
    end
-- ★ 需求：出生点 / 物资生成点 / 村民位置各自的 3x3 内禁止放置方块。
-- 这里在三张表都写好之后一次算完（共同帧，各端同输入同输出）。
    BW.BuildProtectZones()
-- ★ 需求：死亡后清空背包且不产生掉落物（"clear" 档）。
-- 放在布点收尾：此时本局模式已经是 bedwars，死亡结算还没发生过。
    BW.ApplyDeathClear()
    -- 可选：在非家岛放守卫（生物模块的"主动攻击"能力，默认关闭）
    BW.SpawnGuards()
    BW.DecorateIslands()
    BW.DecorateTheme()
    LogBoth("bedwars: beds placed " .. tostring(placed)
        .. " islands=" .. tostring(#gens) .. " shops=" .. tostring(#shops),
        L"[MCF] 起床战争: 床已布置 ", tostring(placed), L" 块，资源岛 ",
        #gens, L"，商店村民 ", #shops)
    return true
end
