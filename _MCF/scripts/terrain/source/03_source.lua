local __MCF_SCOPE = MCFModules.terrain_source -- 本机模块上下文
-- 前置分片声明的共用依赖
local S = __MCF_SCOPE.S
local LNum = __MCF_SCOPE.LNum
local LClamp = __MCF_SCOPE.LClamp
local SKY_NATURE_PRESETS = __MCF_SCOPE.SKY_NATURE_PRESETS
-- 解析自然化参数：显式值 > Level 预设 > medium 预设
local function SkyNature(cfg)
    local raw = (type(cfg) == "table" and type(cfg.Nature) == "table") and cfg.Nature or {}
    local preset = SKY_NATURE_PRESETS[tostring(raw.Level or "medium")] or SKY_NATURE_PRESETS.medium
    local out = { Level = tostring(raw.Level or "medium") }
    for key, value in pairs(preset) do
        out[key] = LNum(raw, key, value)
    end
    out.PlateauMinCols = math.max(3, math.floor(LNum(raw, "PlateauMinCols", 5)))
    out.Trees = (type(raw.Trees) == "table") and raw.Trees or nil
    return out
end
-- ★ 投票档位（空岛大小 / 波动高度）：取"本局生效"的那张档位表。
-- 优先级：data.mcfBW*（ApplyAll 写入）→ data.mcfDetail.*（结算原文）
-- → 配置默认档 → 档位表里排序后的第一个键。纯查询，不写任何状态。
local function SkyTierOf(cfg, tiersKey, defaultKey, dataKey, detailKey)
    local tiers = (type(cfg) == "table" and type(cfg[tiersKey]) == "table") and cfg[tiersKey] or {}
    local picked = nil
    if type(cfg) == "table" and cfg[defaultKey] ~= nil then picked = tostring(cfg[defaultKey]) end
    if type(data) == "table" then
        local v = data[dataKey]
        if v == nil and type(data.mcfDetail) == "table" then v = data.mcfDetail[detailKey] end
        if v ~= nil then picked = tostring(v) end
    end
    if picked == nil or type(tiers[picked]) ~= "table" then
        picked = nil
        local keys = {}
        for k in pairs(tiers) do keys[#keys + 1] = k end
        table.sort(keys)
        local def = (type(cfg) == "table") and tostring(cfg[defaultKey] or "") or ""
        for i = 1, #keys do
            if keys[i] == def then picked = def end
        end
        if picked == nil then picked = keys[1] end
    end
    if picked == nil then return {} end
    return tiers[picked]
end
-- ★ 生效配置：浅拷贝 cfg 后合入两档投票（大小档 = 宽度/间隙四字段直覆盖；
-- 高度档 = BedYJitter 覆盖顶层 + HeightSpread/EdgeDropMax 写进 Nature 副本，
-- 显式值在 SkyNature 里天然压过 Level 预设）。绝不改写全局 Mode.config 本体
-- —— 那张表跨局共享，写脏了会影响到后面所有局。
local function SkyEffCfg(cfg, sizeTier, heightTier)
    local eff = {}
    if type(cfg) == "table" then
        for k, v in pairs(cfg) do eff[k] = v end
    end
    if type(sizeTier) == "table" then
        for k, v in pairs(sizeTier) do eff[k] = v end
    end
    if type(heightTier) == "table" then
        if heightTier.BedYJitter ~= nil then eff.BedYJitter = heightTier.BedYJitter end
        local nat = {}
        if type(cfg) == "table" and type(cfg.Nature) == "table" then
            for k, v in pairs(cfg.Nature) do nat[k] = v end
        end
        if heightTier.HeightSpread ~= nil then nat.HeightSpread = heightTier.HeightSpread end
        if heightTier.EdgeDropMax ~= nil then nat.EdgeDropMax = heightTier.EdgeDropMax end
        eff.Nature = nat
    end
    return eff
end
-- ★ 引擎确定性随机（各端消耗顺序必须一致，禁止 math.random / 自造哈希）：
-- GetRandomInteger 缺失时退回 GetRandomFloat 取整，两端行为仍一致。
local function SkyRandInt(lo, hi, desc)
    lo = math.floor(tonumber(lo) or 0)
    hi = math.floor(tonumber(hi) or lo)
    if hi < lo then hi = lo end
    if type(GetRandomInteger) == "function" then
        local ok, v = MCF_Invoke(GetRandomInteger, lo, hi, desc)
        if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    end
    local ok, v = MCF_Invoke(GetRandomFloat, lo, hi + 1, desc)
    if ok and tonumber(v) ~= nil then return math.floor(tonumber(v)) end
    return lo
end
local function SkyRandFloat(lo, hi, desc)
    if type(GetRandomFloat) == "function" then
        local ok, v = MCF_Invoke(GetRandomFloat, lo, hi, desc)
        if ok and tonumber(v) ~= nil then return tonumber(v) end
    end
    return lo
end
-- 由地图列数与配置推出三个基础尺度：
-- gap = 岛与岛之间的最小虚空宽度（格）
-- edge = 家岛距地图左右边界各留多少格（★ 需求：尽量靠近最小/最大 X，
-- 读 HomeEdgeMargin，默认 0 = 贴边。旧 IslandEdgeMargin/Ratio 已废弃）
-- maxW = 单座岛的宽度上限（地图再宽也不会变成大陆）
function S.IslandMetrics(columns, cfg)
    local cols = math.floor(tonumber(columns) or 0)
    if cols <= 0 then return 0, 0, 0 end
    local gapMin = math.max(1, math.floor(LNum(cfg, "IslandGapMin", 2)))
    local gap = math.max(gapMin, math.floor(cols * LNum(cfg, "IslandGapRatio", 0.012)))
    local edge = math.max(0, math.floor(LNum(cfg, "HomeEdgeMargin", 0)))
    local maxW = math.max(4, math.floor(LNum(cfg, "IslandWidthMax", 18)))
    return gap, edge, maxW
end
-- 给定地图列数与本局岛屿数，算每座岛的宽度与岛心间距。
-- 放不下（宽度低于 IslandWidthMin）时返回 0 —— 投票端的档位过滤直接看这个返回值。
-- ★ 容量要扣掉两端家岛的加宽（各 + HomeWidthBonus）与中央岛的加宽
-- （CenterWidthBonus）：不扣的话过滤端会高估容量，投票里能选 15 岛、
-- 实际生成时又悄悄降档 —— 两边必须同一份账。
-- 返回：w（岛宽）, gap（间隙）, pitch（相邻岛心间距）
function S.IslandWidthFor(columns, n, cfg)
    local cols = math.floor(tonumber(columns) or 0)
    local count = math.floor(tonumber(n) or 0)
    if cols <= 0 or count <= 1 then return 0, 0, 0 end
    local gap, edge, maxW = S.IslandMetrics(cols, cfg)
    if gap <= 0 then return 0, 0, 0 end
    local minW = math.max(3, math.floor(LNum(cfg, "IslandWidthMin", 6)))
    -- 两端家岛各加宽 HomeWidthBonus，可用宽度整体扣掉这两份
    local bonus2 = 2 * math.max(0, math.floor(LNum(cfg, "HomeWidthBonus", 3)))
    -- 中央岛要比其它所有岛都大 —— 它的宽度加成同样要扣掉，
    -- 否则过滤端会高估容量（投票里能选 N 岛、生成时又放不下中央岛）。
    -- 只扣"宽度加成"：中央岛两侧那点额外虚空由下面的 centerReserve 预留
    -- （只在"按偏好间隙放不下"时才扣，宽松地图不为它白白缩小一轮）。
    local centerBonus = math.max(0, math.floor(LNum(cfg, "CenterWidthBonus", 5)))
    -- 中央岛两侧按 CenterGapWeight 加宽，那部分虚空也得真的留出来
    local centerReserve = math.max(0, math.ceil(LNum(cfg, "CenterGapWeight", 1.5)))
    -- 按某个岛间虚空反推单岛骨架宽（可用宽度 / 岛数）
    local function FitWidth(gapUse, reserve)
        local usable = cols - 2 * edge - (count - 1) * gapUse
            - bonus2 - centerBonus - reserve
        return math.floor(usable / count)
    end
    -- 先按配置里的 gap 算（宽松地图完全不受下面那段影响）
    local w = FitWidth(gap, 0)
    -- 家岛（出生岛）加大之后，临界地图上按配置 gap 反推的宽度
    -- 会低于 IslandWidthMin，投票端就把整档岛数禁掉了 —— 而生成端其实铺得下：
    -- 真实布局（GenerateSkyIslands）本来就是用**剩余空间**反推实际虚空
    -- （下限 1 格），配置 gap 只是"尽量宽"的偏好值。
    -- 所以这里退一步：按物理最小虚空 1 格 + 中央岛加宽再算一次。
    -- 只影响"按偏好间隙放不下"的地图：加大优先占用岛间虚空，而不是禁档位。
    if w < minW then
        local tight = FitWidth(1, centerReserve)
        if tight > w then w = tight end
    end
    if w > maxW then w = maxW end
    if w < minW then return 0, 0, 0 end
    -- 地图很宽时允许把间隙放宽到 3 倍，避免 5 座岛稀稀拉拉铺在整张图上
    local pitchMax = math.floor((cols - 2 * edge - bonus2 - centerBonus - w) / (count - 1))
    local pitch = w + gap * 3
    if pitch > pitchMax then pitch = pitchMax end
    if pitch < w + 1 then return 0, 0, 0 end
    return w, gap, pitch
end
-- 这个档位在当前地图宽度下放不放得下（投票端调它）
function S.IslandFits(columns, n, cfg)
    local w = S.IslandWidthFor(columns, n, cfg)
    return (tonumber(w) or 0) > 0
end
-- 极窄地图的破例宽度：不做 IslandWidthMin 检查，只保证不小于 3 格。
-- ★ 只有生成端在"连最小档位都放不下"时才会调用；投票端一律走 IslandWidthFor。
function S.IslandForceWidth(columns, n, cfg)
    local cols = math.floor(tonumber(columns) or 0)
    local count = math.floor(tonumber(n) or 0)
    if cols <= 0 or count <= 0 then return 0 end
    local gap, edge = S.IslandMetrics(cols, cfg)
    local bonus2 = 2 * math.max(0, math.floor(LNum(cfg, "HomeWidthBonus", 3)))
    local usable = cols - 2 * edge - (count - 1) * gap - bonus2
    local w = math.floor(usable / count)
    if w < 3 then w = 3 end
    return w
end
-- 每座岛的左边列号（0 起，自左向右）。
-- ★ 奇数岛时先钉住正中央那座，再向两侧按 pitch 展开 —— 保证"1-2-3-2-1"严格对称。
function S.IslandLeftEdges(columns, n, w, pitch, cfg)
    local cols = math.floor(tonumber(columns) or 0)
    local count = math.floor(tonumber(n) or 0)
    local iw = math.floor(tonumber(w) or 0)
    local p = math.floor(tonumber(pitch) or 0)
    local out = {}
    if cols <= 0 or count <= 0 or iw <= 0 or p <= 0 then return out end
    local _, edge = S.IslandMetrics(cols, cfg)
    local centerLeft = math.floor((cols - iw) * 0.5)
    if count % 2 == 1 then
        local mid = math.floor(count * 0.5) + 1
        for k = 0, mid - 1 do
            out[mid - k] = centerLeft - k * p
            out[mid + k] = centerLeft + k * p
        end
    else
        -- 偶数岛（当前档位全是奇数，这里只做兜底）：中间两座分列中线两侧
        local mid = math.floor(count * 0.5)
        for k = 0, mid - 1 do
            out[mid - k] = centerLeft - math.floor(p * 0.5) - k * p
            out[mid + 1 + k] = centerLeft + math.floor(p * 0.5) + k * p
        end
    end
    -- 整体平移：左边不越界、右边不超出地图（平移量对整组一致，对称性不变）
    local minLeft, maxRight = nil, nil
    for i = 1, count do
        local left = out[i]
        if left == nil then return {} end
        if minLeft == nil or left < minLeft then minLeft = left end
        if maxRight == nil or left + iw > maxRight then maxRight = left + iw end
    end
    local shift = 0
    if minLeft < edge then shift = edge - minLeft end
    if maxRight + shift > cols then shift = cols - maxRight end
    if minLeft + shift < 0 then shift = -minLeft end
    for i = 1, count do out[i] = out[i] + shift end
    return out
end
-- 岛体深度：宽岛厚一点、窄岛薄一点，整体宽高比保持在 2:1 上下（不再是高柱）
function S.IslandDepthFor(w, cfg)
    local lo = math.max(3, math.floor(LNum(cfg, "IslandDepthMin", 5)))
    local hi = math.max(lo, math.floor(LNum(cfg, "IslandDepthMax", 8)))
    local width = math.floor(tonumber(w) or 0)
    local d = math.floor(width * LNum(cfg, "IslandDepthRatio", 0.55) + 0.5)
    return LClamp(d, lo, hi)
end
-- 某一列的岛体厚度：岛心最深、越靠边越薄（锥形底），最薄不少于 3 格。
function S.IslandLenFor(d, col, colMin, colMax, cfg)
    local depth = math.max(3, math.floor(tonumber(d) or 3))
    local lo = math.max(3, math.floor(LNum(cfg, "IslandEdgeDepthMin", 3)))
    if lo > depth then lo = depth end
    local mid = (colMin + colMax) * 0.5
    local half = (colMax - colMin) * 0.5
    local t = 0
    if half > 0 then t = math.abs((tonumber(col) or mid) - mid) / half end
    if t > 1 then t = 1 end
    local taper = 1 - t ^ 1.4
    local len = math.floor(lo + (depth - lo) * taper + 0.5)
    if len < 3 then len = 3 end
    if len > depth then len = depth end
    return len
end
-- 第 i 座岛的资源类型：四级资源环 1铁-2金-3钻-4绿（由外向内递进）。
-- · 两端家岛 = 铁；正中央 = 绿宝石（岛数 ≤ 5 时是钻石，5 岛仍是 1-2-3-2-1）
-- · 家岛与中央岛之间的副岛对半分带：靠外一半 = 金，靠内一半 = 钻
-- （s = 每侧副岛数，金带 = ceil(s/2)，钻带 = floor(s/2)）
-- · 7 岛 = 1-2-3-4-3-2-1；9 岛 = 1-2-2-3-4-3-2-2-1；
-- 11 岛 = 1-2-2-3-3-4-3-3-2-2-1（金带靠外略宽，自然过渡）
function S.IslandResourceFor(i, n)
    local idx = math.floor(tonumber(i) or 0)
    local count = math.floor(tonumber(n) or 0)
    if idx <= 0 or count <= 0 then return "iron" end
    if idx == 1 or idx == count then return "iron" end
    local mid = math.floor(count * 0.5) + 1
    if idx == mid then
        if count > 5 then return "emerald" end
        return "diamond"
    end
    -- 副岛：k = 离最近一端的距离（1 起）；外带（金）宽度 = ceil(s/2)
    local k = math.min(idx - 1, count - idx)
    local s = math.floor((count - 3) * 0.5)
    local goldBand = math.floor((s + 1) * 0.5)
    if k <= goldBand then return "gold" end
    return "diamond"
end
-- 第 i 座岛的岛屿类型：两端是带床的家岛，正中是中央岛，其余是资源岛
function S.IslandKindFor(i, n)
    local idx = math.floor(tonumber(i) or 0)
    local count = math.floor(tonumber(n) or 0)
    if idx <= 0 or count <= 0 then return "resource" end
    if idx == 1 or idx == count then return "home" end
    if idx == math.floor(count * 0.5) + 1 then return "center" end
    return "resource"
end
-- 空岛地形（起床战争）：先定床，再在地表下方铺岛体。
-- ★ 骨架不在这里算：岛宽 / 间隙 / 岛心位置由 S.IslandWidthFor /
-- S.IslandLeftEdges 给出，投票端（vote/detail.lua）用同一份，
-- 这样不会出现"投票里能选 15 岛、开局只铺出 11 座"。
-- · 岛屿按"左 → 右"排，两端是带床的家岛（左蓝右红：1 队在左、2 队在右），
-- 正中是中央岛。
-- · 资源环四级 1铁-2金-3钻-4绿：两端家岛出铁、副岛外带出金内带出钻、
-- 中央岛出绿宝石（岛数 ≤ 5 时是钻石）。7 岛 = 1-2-3-4-3-2-1，
-- 9 岛 = 1-2-2-3-4-3-2-2-1（详见 S.IslandResourceFor）。
-- · up = mcf_api_GetUpSign()；bedRow = topRow + up（床坐在地表上方那一格）。
-- · 每座岛（含两座家岛）都有 1 个村民 + 1 个掉落发生器，由 BW.PostGenerate 派生。
-- ★ 自然化（Mode.config.BedWars.Nature，Level 三档预设）：
-- · 只为左半（含中央岛）掷引擎确定性随机，右半镜像复用 —— 蓝红地形严格对称，
-- 随机消耗也减半；中央岛轮廓自镜像（左半翻到右半）。
-- · 岛宽 ±WidthJitter；顶面 = 岛心平坦区（盖住床/村民/出生点/发生器）
-- + 两侧随机台阶下沉（只降不升）；底部 = 随机指数的不对称锥形
-- + 平滑噪声 + 中段钟乳尖刺；资源岛高度比家岛更散（HeightSpread）。
-- · 岛底挂悬浮碎石、间隙放迷你踏脚岛 —— 都作为所在列的额外段，
-- S.Inside / 铺方块（每段顶部自动铺草皮）天然支持多段，无需改铺块端。
function S.IslandRecipe(n)  -- 按岛屿总数生成"岛屿配方"（纯数据，无随机）
    local out = {}
    local count = math.floor(tonumber(n) or 0)
    for i = 1, count do
        local kind = S.IslandKindFor(i, count)
        local profile = S.IslandResourceFor(i, count)
        -- home：1 = 左家岛（蓝床，1 队在空岛左侧），2 = 右家岛（红床，2 队在右侧），0 = 无床
        local home = 0
        if kind == "home" then home = (i == 1) and 1 or 2 end
        out[i] = { kind = kind, profile = profile, home = home }
    end
    return out
end
-- 给某列追加一段地面（空岛自然化共用入口）：主岛体 / 岛底悬浮碎石 /
-- 间隙迷你踏脚岛都走这里，统一维护 cellCount 与四项扫描范围统计。
-- 方向约定与 GenerateSkyIslands 一致：段从 startRow 向 -up 方向延伸 len 格。
function S.AddRun(col, startRow, len, up)
    if S.runs[col] == nil then S.runs[col] = {} end
    local runs = S.runs[col]
    runs[#runs + 1] = { startRow = startRow, len = len }
    S.cellCount = S.cellCount + len
    if S.topMin == nil or startRow < S.topMin then S.topMin = startRow end
    if S.topMax == nil or startRow > S.topMax then S.topMax = startRow end
    local bottomRow = startRow - up * (len - 1)
    local lo = math.min(startRow, bottomRow)
    local hi = math.max(startRow, bottomRow)
    if S.boundTop == nil or lo < S.boundTop then S.boundTop = lo end
    if S.boundBottom == nil or hi > S.boundBottom then S.boundBottom = hi end
    return runs[#runs]
end
-- 引擎确定性随机包装（公开版）：床战端种树等装饰复用同一套规则，
-- 保证各端随机消耗顺序一致。参数与实现见上面的 SkyRandInt / SkyRandFloat。
function S.SkyRandInt(lo, hi, desc)
    return SkyRandInt(lo, hi, desc)
end
function S.SkyRandFloat(lo, hi, desc)
    return SkyRandFloat(lo, hi, desc)
end
-- 当前是不是空岛（起床战争）地形：洞穴 / 水囊 / 矿脉 / 补底 都要按它关掉。
-- ★ 只看 S.mode：Activate 每局都会重写它（skyisland / wave / map），
-- 所以"上一局是床战、这一局是生存"时它会自动变回 false，不会串档。
function S.IsSky()
    return S.mode == S.MODE_SKY
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.SkyNature = SkyNature
__MCF_SCOPE.SkyTierOf = SkyTierOf
__MCF_SCOPE.SkyEffCfg = SkyEffCfg
__MCF_SCOPE.SkyRandInt = SkyRandInt
__MCF_SCOPE.SkyRandFloat = SkyRandFloat
