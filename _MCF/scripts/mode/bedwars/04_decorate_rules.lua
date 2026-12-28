local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
-- 候选名数组里第一个已注册的方块 id（都没有返回 0）
local function CandidateId(list)
    if type(list) ~= "table" or type(Blocks) ~= "table"
        or type(Blocks.IdOf) ~= "function" then return 0 end
    for i = 1, #list do
        local id = tonumber(Blocks.IdOf(tostring(list[i]))) or 0 -- 当前候选的 id
        if id > 0 then return id end
    end
    return 0
end
-- ★ 空岛自然化装饰：在岛缘种树（原木柱 + 树叶团），地形生成的收尾。
-- · 只种在岛心平坦区之外的台阶列上 —— 家岛的树在基地后方（床在岛心后退
-- 2~3 格，树再往外），不碰前缘的村民（岛心 ±5）与铁发生器（±6）；
-- 树叶离地 3 格以上也不碰桥面。
-- · 随机与地形端同一套规则：只为左半（含中央岛）掷 Terrain.Source.SkyRand*，
-- 右半岛种到镜像列、同高树干 —— 左右严格对称，各端随机消耗一致。
-- · 树是拆不掉的装饰（床战只能拆羊毛和床），想要纯地形把 Nature.Trees.Enabled
-- 改成 false 即可；找不到原木/树叶方块时整段优雅跳过。
function BW.DecorateIslands()
    if data == nil then return true end
    local cfg = Cfg()
    local nat = (type(cfg.Nature) == "table") and cfg.Nature or {}
    local treeCfg = (type(nat.Trees) == "table") and nat.Trees or {}
    -- 主题的 Trees 表覆盖全局 Nature.Trees（树形 / 原木 / 树叶 / 棵数 / 树高）
    local themeDef = BW.Theme()
    if type(themeDef.Trees) == "table" then
        local merged = {} -- 合并后的树木参数
        for key, value in pairs(treeCfg) do merged[key] = value end
        for key, value in pairs(themeDef.Trees) do merged[key] = value end
        treeCfg = merged
    end
    if treeCfg.Enabled == false then return true end
    if type(Blocks) ~= "table" or type(Blocks.IdOf) ~= "function"
        or type(Blocks.Place) ~= "function" then
        return true
    end
    -- 原木 / 树叶方块：主题候选优先，其次橡木（生物群系模块注册名带 biomes_ 前缀），
    -- 找不到就按名字后缀扫一个出来，再没有就整体跳过（不影响地形）。
    local logId = CandidateId(treeCfg.Log)
    local leafId = CandidateId(treeCfg.Leaves)
    if logId == 0 then logId = tonumber(Blocks.IdOf("biomes_oak_log")) or 0 end
    if leafId == 0 then leafId = tonumber(Blocks.IdOf("biomes_oak_leaves")) or 0 end
    if (logId == 0 or leafId == 0) and type(Blocks.byName) == "table" then
        local names = {}
        for name in pairs(Blocks.byName) do names[#names + 1] = name end
        table.sort(names)
        for idx = 1, #names do
            local name = names[idx]
            if logId == 0 and name:match("_log$") ~= nil then
                logId = tonumber(Blocks.IdOf(name)) or 0
            elseif leafId == 0 and name:match("_leaves$") ~= nil then
                leafId = tonumber(Blocks.IdOf(name)) or 0
            end
        end
    end
    if logId == 0 or leafId == 0 then
        LogBoth("bedwars: tree blocks missing, decoration skipped",
            L"[MCF] 起床战争: 缺少原木/树叶方块，跳过种树")
        return true
    end
    local src = Source()
    if src == nil or type(src.islands) ~= "table" then return true end
    local gg = GridGrid()
    if gg == nil then return true end
    local rows = math.floor(tonumber(gg.rows) or 0)
    local columns = math.floor(tonumber(gg.columns) or 0)
    if rows < 8 or columns < 8 then return true end
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    if up == 0 then up = 1 end
    local randInt = (type(src.SkyRandInt) == "function") and src.SkyRandInt or nil
    if randInt == nil then return true end
    local trunkMin = math.max(2, math.floor(tonumber(treeCfg.TrunkMin) or 3))
    local trunkMax = math.max(trunkMin, math.floor(tonumber(treeCfg.TrunkMax) or 4))
    local minW = math.max(5, math.floor(tonumber(treeCfg.MinIslandWidth) or 7))
    -- 种一棵：relCol 是岛内相对列（0 起），返回是否种上。
    -- round = 树干 + 3 宽叶排 + 1 格叶顶；conical = 树干 + 自上而下 1 / 3 / 5 宽三层叶。
    -- 全部落点先验一遍：越界或已占用则整棵不要（不压双层平台 / 楼）
    local conical = tostring(treeCfg.Shape) == "conical" -- 是否锥形树
    local function PlantTree(island, relCol, trunkH)
        if type(island) ~= "table" or type(island.top) ~= "table" then return false end
        local col = island.colMin + relCol
        local surface = tonumber(island.top[col])
        if surface == nil then return false end
        local topRow = surface + up * trunkH
        local half = conical and 2 or 1 -- 树冠半宽
        if topRow < 0 or topRow > rows - 1 then return false end
        if col - half < 0 or col + half > columns - 1 then return false end
        local jobs = {} -- 待落格 { col, row, id }
        -- 树干（地表往上 trunkH-1 格；最顶那格留给树叶）
        for k = 1, trunkH - 1 do
            jobs[#jobs + 1] = { col = col, row = surface + up * k, id = logId }
        end
        if conical then
            for layer = 0, 2 do
                local r = topRow - up * layer -- 本层行号
                for dx = -layer, layer do
                    if not (dx == 0 and layer > 0) then
                        jobs[#jobs + 1] = { col = col + dx, row = r, id = leafId }
                    end
                end
            end
        else
            -- 树叶团：下排 3 宽（盖住树顶），上排 1 格收圆 —— 2D 侧视小树
            jobs[#jobs + 1] = { col = col - 1, row = topRow, id = leafId }
            jobs[#jobs + 1] = { col = col, row = topRow, id = leafId }
            jobs[#jobs + 1] = { col = col + 1, row = topRow, id = leafId }
            jobs[#jobs + 1] = { col = col, row = topRow + up, id = leafId }
        end
        for j = 1, #jobs do
            local job = jobs[j]
            if job.row < 0 or job.row > rows - 1
                or (Blocks.At(job.col, job.row) or 0) ~= 0 then return false end
        end
        for j = 1, #jobs do
            Blocks.Place(jobs[j].col, jobs[j].row, jobs[j].id)
        end
        return true
    end
    local islands = src.islands
    local n = #islands
    if n < 1 then return true end
    local mid = math.floor(n * 0.5) + 1
    local made = 0
    -- 只为左半（含中央岛）掷随机；右侧伙伴种到镜像列（岛中线翻转），同高树干
    for i = 1, math.min(n, mid) do
        local island = islands[i]
        if island ~= nil and type(island.top) == "table" then
            local w = island.colMax - island.colMin + 1
            if w >= minW then
                local platL = math.floor(tonumber(island.plateauL) or island.colMin) - island.colMin
                local platR = math.floor(tonumber(island.plateauR) or island.colMax) - island.colMin
                if platL < 0 then platL = 0 end
                if platR > w - 1 then platR = w - 1 end
                local isHome = island.kind == "home"
                -- 本岛要种的相对列（去重：两棵树至少隔 2 列，树叶才不打架）
                local jobs = {}
                local function AddJob(rel)
                    -- 家岛贴地图两端（1 队在西缘、2 队由镜像贴东缘），树冠左右
                    -- 各占一格，候选列必须给树叶留出界内位置（1..w-2）；
                    -- 野岛悬在地图中段，保持原范围 0..w-1。
                    local lo, hi = 0, w - 1
                    if isHome then lo, hi = 1, w - 2 end
                    if rel < lo or rel > hi then return false end
                    if rel >= platL and rel <= platR then return false end
                    for j = 1, #jobs do
                        if math.abs(jobs[j] - rel) < 2 then return false end
                    end
                    jobs[#jobs + 1] = rel
                    return true
                end
                local homeCount = math.max(1, math.floor(tonumber(treeCfg.HomeCount) or 1))
                local wildMin = math.max(0, math.floor(tonumber(treeCfg.WildMin) or 0))
                local wildMax = math.max(wildMin, math.floor(tonumber(treeCfg.WildMax) or 2))
                local count
                if isHome then
                    count = homeCount
                else
                    local okR, v = MCF_Invoke(randInt, wildMin, wildMax, "mcf sky tree count")
                    count = (okR and tonumber(v) ~= nil) and math.floor(tonumber(v)) or wildMin
                end
                -- ★ 家岛：树改种基地后方（床占岛心后 2~3 格、村民/铁在前缘
                -- 岛心 ±5/±6，平台前方已没有空位），从平台后缘往外依次找
                -- 第一块放得下的位置；2 队右岛由镜像逻辑落到他们自己的后方。
                -- 宽家岛的树其实一直没种上 —— 这里一次判定、命中即种。
                for t = 1, count do
                    local rel = nil
                    if isHome then
                        for _, cand in ipairs({ platL - 3, platL - 2, platL - 1 }) do
                            if AddJob(cand) then rel = cand break end
                        end
                    else
                        local okSide, side = MCF_Invoke(randInt, 0, 1, "mcf sky tree side")
                        side = (okSide and tonumber(side) == 1) and 1 or 0
                        local okOff, off = MCF_Invoke(randInt, 1, 2, "mcf sky tree offset")
                        off = (okOff and tonumber(off) ~= nil) and math.floor(tonumber(off)) or 1
                        rel = (side == 1) and (platR + off) or (platL - off)
                        if not AddJob(rel) then rel = nil end
                    end
                    if rel ~= nil then
                        local okH, h = MCF_Invoke(randInt, trunkMin, trunkMax, "mcf sky tree trunk")
                        local trunkH = (okH and tonumber(h) ~= nil) and math.floor(tonumber(h)) or trunkMin
                        if PlantTree(island, rel, trunkH) then made = made + 1 end
                        -- 镜像伙伴：同高树干种到镜像列；中央岛（自镜像）也补一份对称
                        local partner = (i == mid) and island or islands[n + 1 - i]
                        if partner ~= nil then
                            local relM = w - 1 - rel
                            if PlantTree(partner, relM, trunkH) then made = made + 1 end
                        end
                    end
                end
            end
        end
    end
    LogBoth("bedwars: trees placed " .. tostring(made),
        L"[MCF] 起床战争: 岛树已种 ", tostring(made), L" 棵")
    return true
end
-- 守卫：默认关闭。打开后会在"非家岛"上放一只主动攻击的守卫，
-- 用来验证生物模块的索敌 / 追击 / 攻击 / 护甲这一整套能力。
function BW.SpawnGuards()
    local cfg = Cfg()
    local guard = (type(cfg.Guard) == "table") and cfg.Guard or nil
    if guard == nil or guard.Enabled ~= true then return 0 end
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return 0 end
    if type(data.mcfBWIslands) ~= "table" then return 0 end
    local made = 0
    for i = 1, #data.mcfBWIslands do
        local island = data.mcfBWIslands[i]
        if island.kind ~= "home" then
            local ok = MCF_Invoke(MCFMob.Spawn, tostring(guard.Def or "guard"),
                island.x, island.y, { tag = nil })
            if ok then made = made + 1 end
        end
    end
    return made
end
-- 本机玩家属于哪一队（1 = 蓝 / 2 = 红）。
-- ★ 直接按引擎队伍号（GetClientTeamId，奇偶归边）判定 —— 与出生岛
-- 队伍"会让"我哪队"取决于进房顺序，臂章颜色和床颜色能对不上。
function BW.LocalTeam()
    local client = 0
    if type(GetLocalClientIndex) == "function" then
        local ok, idx = MCF_Invoke(GetLocalClientIndex)
        if ok and tonumber(idx) ~= nil then client = math.floor(tonumber(idx)) end
    end
    if type(GetClientTeamId) == "function" then
        local okT, t = MCF_Invoke(GetClientTeamId, client)
        if okT and tonumber(t) ~= nil and tonumber(t) > 0 then
            return ((math.floor(tonumber(t)) % 2) == 1) and 1 or 2
        end
    end
-- 引擎队伍拿不到（理论不该发生）：退回出生岛反推（老规则）
    local slot = BW.ClientSlot(client)
    if slot == nil then return nil end
    return slot + 1
end
-- 方块破坏规则（起床战争）
-- **启用方块破坏**，但泥土 / 草方块 / 床一律不允许破坏。
-- 生效范围（三处入口共用本文件的判据，谁也绕不过去）：
-- · 玩家手动挖 → blocks/mining.lua 的 CanBreakAt → BW.BreakRule
-- · 共同落地的破坏 → actions_sync.ApplyBlockAction 的破坏分支 → Blocks.Remove
-- · 爆炸（TNT / 火焰弹）→ explosion.lua 的 RemoveExploded → Blocks.Remove
-- 最后一条走的是 Blocks.Remove 的 block.break 注册器钩子，所以把规则也挂在那儿
-- （BW.OnBlockBreak），否则 TNT 照样能把岛面泥土炸掉。
-- 某方块是不是"草方块"：群系模组注册的草皮都带 grass = true，
-- 框架自带的叫 "grass"；两者都认，避免只改一半。
function BW.IsGrassBlock(def)
    if type(def) ~= "table" then return false end
    if def.grass == true then return true end
    return tostring(def.name) == "grass"
end
-- 某方块是不是"泥土"：注册名 dirt（框架自带），或 category = soil
-- （泥土 / 耕地这类都归到 soil，见 blocks/registry.lua 的类别推导）。
function BW.IsSoilBlock(def)
    if type(def) ~= "table" then return false end
    if tostring(def.name) == "dirt" then return true end
    return tostring(def.category) == "soil"
end
-- 某方块是不是"石头类"（需求：起床战争里 TNT 和玩家都不允许破坏石头方块）。
-- 注册表的类别推导（blocks/registry.lua）把 stone / bedrock / cobblestone /
-- deepslate* / obsidian 都归到 category = rock，各种矿归到 ore —— 两条都认，
-- 因为矿石本来就是石头的一部分（铁矿石也是石头方块）。
-- 名字兜底：别的模组 / 材质包注册时可能不带 category，按名字再判一次。
function BW.IsStoneBlock(def)
    if type(def) ~= "table" then return false end
    local cat = tostring(def.category)
    if cat == "rock" or cat == "ore" then return true end
    local name = tostring(def.name)
    if name == "stone" or name == "cobblestone" or name == "bedrock"
        or name == "obsidian" or name == "cobbled_deepslate" then
        return true
    end
    if string.sub(name, 1, 9) == "deepslate" then return true end
    if name == "ore" or string.sub(name, -4) == "_ore" then return true end
    return false
end
-- 「石头类保护」的豁免名单（用户需求：起床战争里**只放深板岩和黑曜石**，
-- 石头照样不能挖、也不能被 TNT / 火焰弹炸）。
-- ★ 只按注册名**精确匹配**，不用前缀：一用 ^deepslate 就会把
-- deepslate_*_ore（深层煤矿石 / 深层钻石矿…）一起放出去，
-- 等于让起床战争里能白挖矿。
-- ★ 深板岩三兄弟一起放，否则会出现"同一种材料换个形态就锁死"的怪现象：
--   deepslate         —— 整块深板岩（村民商店方块页卖的就是它）
--   deepslate_top     —— 深板岩层的顶面变体（地形生成用，同一层材料）
--   cobbled_deepslate —— 深板岩挖下来的掉落物；不放它的话，
--                        买来的深板岩挖碎成深板岩圆石后就再也挖不动了
-- 石头系（stone / cobblestone / bedrock）与各种矿石**不在名单里**，继续受保护。
local STONE_PROTECT_EXEMPT = {
    deepslate = true,
    deepslate_top = true,
    cobbled_deepslate = true,
    obsidian = true,
-- 商店买的末地石：允许买回来自拆 / 被敌人拆（与深板岩同一口径）
    end_stone = true,
}
-- 这块方块是不是"受保护的石头类"（= 石头类 且 不在豁免名单里）。
-- ★ 破坏判定的唯一入口：BW.BreakBlockedByKind / BW.BreakRule 与
-- explosion.lua 的 BedwarsProtected 全部调它；要增删放行对象只改上面那张表。
function BW.StoneProtected(def)
    if not BW.IsStoneBlock(def) then return false end
    return STONE_PROTECT_EXEMPT[tostring(def.name)] ~= true
end
-- 石头保护开关：config/mode.lua 的 BedWars.ProtectStone（默认 true = 保护）。
-- 想放开"石头也能挖 / 也能炸"的局把它改成 false 即可，判据只在这两处。
function BW.StoneProtectEnabled()
    local cfg = Cfg()
    return cfg.ProtectStone ~= false
end
-- 复活点向上偏移格数（需求：复活在床 / 基岩里 → 整体抬高，从空中落下复活）。
-- ★ 只在"真正复活那一步"读（vitals/05_actor_sync.lua 的 SettleRespawn），
-- 绝不能塞进 BW.SpawnPointFor —— 那张表还被出生点登记表和保护区的
-- 3x3 几何复用（本文件 PostGenerate 里两处调用），改了会把保护区一起抬高。
function BW.RespawnLiftCells()
    local cfg = Cfg()
    local n = math.floor(tonumber(cfg.RespawnLiftCells) or 0)
    if n < 0 then n = 0 end
    return n
end
-- TNT 持有上限（需求：商店买 TNT 最多只能带 1 个）。
-- ★ 购买那一刀在 script/04_bedwars_api.lua 的 MCF_BW_Buy（读 sku.maxHold，
-- 见 config/bedwars_shop.lua）；这里这一份是给"定期扫背包"兜底用的 ——
-- 掉落物、队友给、箱子开出来的 TNT 都会走这条路被削回上限。
function BW.TntLimit()
    local cfg = Cfg()
    local n = math.floor(tonumber(cfg.TntLimit) or 0)
    if n < 1 then n = 1 end
    return n
end
-- 扫背包的间隔帧数（config/mode.lua 的 BedWars.TntLimitFrames，默认 25 帧 = 1 秒）。
function BW.TntLimitFrames()
    local cfg = Cfg()
    local n = math.floor(tonumber(cfg.TntLimitFrames) or 0)
    if n < 1 then n = 25 end
    return n
end
-- 出生岛末影箱：每座家岛各放 1 个。
-- 选址优先级（都在平顶平台内，且必须是空格）：
--   ① 铁发生器靠后一格（背对地图中央，玩家出生时不会踩在上面）
--   ② 村民靠后一格
--   ③ FlatRange 里从后往前第一个既不是铁点也不是村民点的列
-- 落点格子与床同一行（bedRow = 岛面上方那一格）；放不下就跳过并记日志。
function BW.PlaceEnderChests(islands, gens, shops)
    local placedList = {}
    if type(Blocks) ~= "table" or type(Blocks.Place) ~= "function" then
        return placedList
    end
    local blockId = tonumber(Blocks.IdOf("ender_chest")) or 0
    if blockId == 0 then
        LogBoth("bedwars: ender_chest block missing, skipped",
            L"[MCF] 起床战争: 缺少末影箱方块，跳过放置")
        return placedList
    end
    if type(islands) ~= "table" then return placedList end
    gens = (type(gens) == "table") and gens or {}
    shops = (type(shops) == "table") and shops or {}
    for i = 1, #islands do
        local island = islands[i]
        if type(island) == "table" and island.kind == "home" then
            local team = math.floor(tonumber(island.home) or 0)
            local dir = (team == 2) and -1 or 1   -- 前 = 朝地图中央
            local row = math.floor(tonumber(island.bedRow) or 0)
            -- 铁发生器 / 村民的列（按队伍匹配）
            local ironCol, vilCol = nil, nil
            for k = 1, #gens do
                local g = gens[k]
                if type(g) == "table" and math.floor(tonumber(g.team) or -99) == team then
                    ironCol = tonumber(g.col)
                elseif type(g) == "table" and team > 0 and g.kind == "home"
                    and math.floor(tonumber(g.island) or 0) == i then
                    ironCol = tonumber(g.col)
                end
            end
            for k = 1, #shops do
                local s = shops[k]
                if type(s) == "table" and math.floor(tonumber(s.team) or -99) == team then
                    vilCol = tonumber(s.col)
                end
            end
            local flatL, flatR = BW.FlatRange(island)
            if flatL == nil then flatL, flatR = island.colMin, island.colMax end
            local function Free(col)
                if col == nil then return false end
                col = math.floor(col)
                if col < flatL or col > flatR then return false end
                if ironCol ~= nil and math.floor(ironCol) == col then return false end
                if vilCol ~= nil and math.floor(vilCol) == col then return false end
                if type(Blocks.At) == "function" then
                    local at = Blocks.At(col, row)
                    if at ~= nil and at ~= 0 then return false end
                end
                return true
            end
            local target = nil
            -- ① / ②：两个已知点的"后方"（背对地图中央）
            local candidates = {}
            if ironCol ~= nil then candidates[#candidates + 1] = ironCol - dir end
            if vilCol ~= nil then candidates[#candidates + 1] = vilCol - dir end
            for c = 1, #candidates do
                if target == nil and Free(candidates[c]) then target = candidates[c] end
            end
            -- ③ 平台内从后往前扫
            if target == nil then
                local step = (dir > 0) and -1 or 1      -- 从"后"往"前"扫
                local c = (dir > 0) and flatR or flatL
                local guard = 0
                while guard < 256 do
                    guard = guard + 1
                    if c < flatL or c > flatR then break end
                    if Free(c) then target = c; break end
                    c = c + step
                end
            end
            if target ~= nil then
                local ok = false
                MCF_Invoke(Blocks.Remove, math.floor(target), row, true)
                local okP, res = MCF_Invoke(Blocks.Place, math.floor(target), row, blockId)
                if okP and res ~= false then ok = true end
                if ok then
                    placedList[#placedList + 1] = {
                        team = team, island = i,
                        col = math.floor(target), row = row,
                    }
                else
                    LogBoth("bedwars: ender chest place failed team=" .. tostring(team)
                        .. " col=" .. tostring(target) .. " row=" .. tostring(row),
                        L"[MCF] 起床战争: 末影箱放置失败 队伍 ", team)
                end
            else
                LogBoth("bedwars: no free column for ender chest team=" .. tostring(team),
                    L"[MCF] 起床战争: 没有空列放末影箱 队伍 ", team)
            end
        end
    end
    if #placedList > 0 then
        local parts = {}
        for k = 1, #placedList do
            local p = placedList[k]
            parts[#parts + 1] = "team" .. tostring(p.team) .. "@" .. tostring(p.col)
        end
        LogBoth("bedwars: ender chests " .. table.concat(parts, " "),
            L"[MCF] 起床战争: 末影箱 ", table.concat(parts, " "))
    end
    return placedList
end
-- 某方块是不是"床"：所有床方块名都带 "_bed_"（<color>_bed_head / _foot / _west）
function BW.IsBedBlockName(name)
    if type(name) ~= "string" or name == "" then return false end
    return string.find(name, "_bed_", 1, true) ~= nil
end
-- 这一格现在允不允许破坏；返回 nil = 允许，字符串 = 拒绝原因。
-- 与 BW.BreakRule 的区别：这里只做"方块种类 / 所在格"这一层，
-- 不含"同队床不可拆"这类需要共同坐标表的判断 —— 那个留在 BreakRule 里。
-- 床不在这里判：只许拆对方的床，床的归属要查共同坐标表，
-- 交给 BW.BreakRule；这里再拦一刀会把对方床也一起拦死。
-- col / row 给出时再加一道岛体坐标判定（主题岛体不论材质都不许破坏）
function BW.BreakBlockedByKind(def, col, row)
    if not BW.BreakRuleEnabled() then return nil end
    if type(def) ~= "table" then return nil end
    if BW.IsGrassBlock(def) then return "bedwars_no_break_grass" end
    if BW.IsSoilBlock(def) then return "bedwars_no_break_soil" end
    if col ~= nil and row ~= nil and BW.IsMapBodyCell(col, row) then return "bedwars_protected" end
-- 石头类（需求）：手动挖 / 爆炸 / 外部模组 API 三条路都从这一个判据拦。
-- ★ 用 StoneProtected 而不是 IsStoneBlock：深板岩 / 黑曜石已在豁免名单里放行。
    if BW.StoneProtectEnabled() and BW.StoneProtected(def) then
        return "bedwars_no_break_stone"
    end
    return nil
end
-- 方块破坏开关：config/mode.lua 的 BedWars.BreakEnabled（默认 true = 允许破坏）
function BW.BreakRuleEnabled()
    local cfg = Cfg()
    return cfg.BreakEnabled ~= false
end
-- 方块破坏规则（起床战争）：返回 nil = 允许；返回字符串 = 拒绝原因。
-- · 默认**允许**破坏任意方块
-- · 例外一：泥土 / 草方块 —— 一律不允许破坏（不能挖、也不能炸）
-- · 例外二：床 —— **只允许拆对方队伍的床**（需求）：
-- 一队（蓝床）只能拆二队的红床，二队（红床）只能拆一队的蓝床；
-- 自家床任何情况下都拆不动（返回 own_bed，提示"这是自家床"）。
-- 床的归属读 data.mcfBeds（BW.PostGenerate 写的共同坐标表），
-- 表里查不到就退回按方块名的颜色前缀判（blue_* = 一队，red_* = 二队），
-- 两条都判不出来才放行 —— 宁可放行也不要把对方床误判成自家床。
function BW.BedTeamAt(col, row, def)
    local rec = type(data) == "table" and type(data.mcfBeds) == "table"
        and data.mcfBeds[tostring(col) .. "," .. tostring(row)] or nil
    local team = (type(rec) == "table") and tonumber(rec.team) or nil
    if team ~= nil then return team end
    -- 退路：方块名直接带颜色（<color>_bed_head / _foot / _head_west ...）
    local name = type(def) == "table" and tostring(def.name) or ""
    local cfg = Cfg()
    local colors = (type(cfg.HomeBedColors) == "table") and cfg.HomeBedColors or { "blue", "red" }
    local i
    for i = 1, #colors do
        local color = tostring(colors[i])
        if color ~= "" and string.sub(name, 1, #color + 1) == color .. "_" then
            return i
        end
    end
    return nil
end
function BW.BreakRule(col, row, def)
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return nil end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return nil end
    local cfg = Cfg()
-- ★ 破坏功能整个关掉时，退回旧行为：只有羊毛与床围深板岩可拆（地图骨架不许动）
    if cfg.BreakEnabled == false then
        if type(def) ~= "table" then return nil end
        local bedInfoOff = nil
        if type(Blocks) == "table" and type(Blocks.Bed) == "table"
            and type(Blocks.Bed.InfoOfBlock) == "function" then
            local okInfo, info = MCF_Invoke(Blocks.Bed.InfoOfBlock, def.name)
            if okInfo then bedInfoOff = info end
        end
        if bedInfoOff ~= nil then
            local rec = type(data) == "table" and type(data.mcfBeds) == "table"
                and data.mcfBeds[tostring(col) .. "," .. tostring(row)] or nil
            local bedTeam = (type(rec) == "table") and tonumber(rec.team) or nil
            local myTeam = BW.LocalTeam()
            if bedTeam ~= nil and myTeam ~= nil and bedTeam == myTeam then
                return "own_bed"
            end
            return nil
        end
        if tostring(def.category) == "wool" then return nil end
-- 床围深板岩：破坏开关关闭时仍要能拆，否则床会被永久封死
        local shell = type(data) == "table" and type(data.mcfBWBedShell) == "table"
            and data.mcfBWBedShell[tostring(col) .. "," .. tostring(row)] == true
        if shell then return nil end
        return "bedwars_protected"
    end
    if type(def) ~= "table" then return nil end
-- 1) 床：只许拆对方的（自家床给出更明确的理由）
    local bedInfo = nil
    if type(Blocks) == "table" and type(Blocks.Bed) == "table"
        and type(Blocks.Bed.InfoOfBlock) == "function" then
        local okInfo, info = MCF_Invoke(Blocks.Bed.InfoOfBlock, def.name)
        if okInfo then bedInfo = info end
    end
    if bedInfo ~= nil then
        local bedTeam = BW.BedTeamAt(col, row, def)
        local myTeam = BW.LocalTeam()
        if bedTeam ~= nil and myTeam ~= nil and bedTeam == myTeam then
            return "own_bed"
        end
-- ★ 需求：只允许破坏对方队伍的床 —— 走到这里说明不是自家床，放行
        return nil
    end
-- 2) 泥土 / 草方块：不允许破坏
    if BW.IsGrassBlock(def) then return "bedwars_no_break_grass" end
    if BW.IsSoilBlock(def) then return "bedwars_no_break_soil" end
-- 2.5) 岛体：生成出来的地面段内的格子不论材质都不许破坏（玩家自己放的同类方块不受影响）
    if BW.IsMapBodyCell(col, row) then return "bedwars_protected" end
-- 3) 石头类：不允许破坏（需求：TNT 和玩家都拆不动石头方块）
-- ★ 深板岩 / 黑曜石走豁免名单放行（StoneProtected），石头依旧拦死
    if BW.StoneProtectEnabled() and BW.StoneProtected(def) then
        return "bedwars_no_break_stone"
    end
-- 4) 其余方块：允许破坏（需求：起床战争启用方块破坏）
    return nil
end
-- Blocks.Remove 的 block.break 注册器钩子：把"泥土 / 草方块不许破坏"
-- 这条规则补到**所有**移除入口上（爆炸、外部模组 API、注册器 sink 都会走这里）。
-- 玩家手动挖已在 CanBreakAt 拦过一道；这里是第二道，专门兜住 TNT / 火焰弹。
-- ★ 必须放行 silent（地形生成 / 清理 / 重放）—— 那些不是"玩家在破坏"，
-- 拦下来会把开局铺地形和重连重放一起掐死。
-- ★ 床**不在这里拦**：这里拿不到"是谁在拆"，用本机队伍去判会误杀
-- （二队客户端会把一队拆红床的动作当成"拆自家床"拦掉，直接造成不同步）。
-- 床的归属判定放在 BW.BreakRule（玩家挖的唯一入口），爆炸本身也拆不动床
-- （见 scripts/explosion.lua 的"不拆 dirt / grass / _bed_"名单）。
function BW.OnBlockBreak(ctx)
    if type(ctx) ~= "table" then return end
    if ctx.silent == true then return end
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return end
    if not BW.BreakRuleEnabled() then return end
    local def = nil
    if type(ctx.blockId) == "number" and type(Blocks) == "table"
        and type(Blocks.byId) == "table" then
        def = Blocks.byId[ctx.blockId]
    end
    if def == nil and type(Blocks) == "table" and type(Blocks.Find) == "function"
        and type(ctx.block) == "string" then
        local okFind, found = MCF_Invoke(Blocks.Find, ctx.block)
        if okFind then def = found end
    end
    if type(def) == "table" and BW.IsBedBlockName(def.name) then return end
    if BW.BreakBlockedByKind(def, ctx.col, ctx.row) ~= nil then
        ctx.cancelled = true
    end
end
-- 把上面那条钩子挂到注册器上（只挂一次）。
-- owner 用 "*"：Blocks.Remove 传给 Emit 的 ctx.owner 是方块名，
-- 只有 "*" 这种全局监听才会被叫到所有方块上。
if type(MCFRegistry) == "table" and type(MCFRegistry.Bind) == "function"
    and BW.breakHookBound ~= true then
    BW.breakHookBound = true
    MCF_Invoke(MCFRegistry.Bind, "*", "block.break", BW.OnBlockBreak)
end
-- 合成规则（起床战争）：返回 true = 本局禁止合成。
-- 需求：「起床战争模式下禁用合成功能」——
-- 背包 2x2 的结果槽、工作台 3x3、以及右键工作台开界面，三处都走这一个判据，
-- 谁先被触发都拦得住（只拦一处的话换个入口就绕过去了）。
-- 开关在 config/mode.lua 的 BedWars.CraftDisabled（默认 true）。
function BW.CraftBlocked()
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return false end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return false end
    local cfg = Cfg()
    return cfg.CraftDisabled ~= false
end
