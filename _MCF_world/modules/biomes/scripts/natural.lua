--  natural.lua —— 主世界自然结构：计划、破损、落地、奖励箱
--  随机全部在建计划阶段按固定顺序预热到共享池，放置阶段只读缓存值，
--  这样各端即使落地帧不同也不会消耗出不同的随机流。
MCFBiomes = MCFBiomes or {}
local N = {}
MCFBiomes.Natural = N

local deps = nil
local byName = nil
local warned = {}
local paletteCache = {}
local roleCache = {}

local function U()
    return deps ~= nil and deps.Util or nil
end

local function St()
    return deps ~= nil and deps.State() or nil
end

local function Call(name, args)
    if deps == nil or type(deps.Call) ~= "function" then return nil end
    return deps.Call(name, args or {})
end

local function Log(text)
    local u = U()
    if u ~= nil and type(u.LogBothFile) == "function" then
        u.LogBothFile("[MCF.Natural] " .. tostring(text))
    end
end

local function WarnOnce(key, text)
    if warned[key] == true then return end
    warned[key] = true
    Log(text)
end

local function Cfg()
    return MCFBiomes.NaturalConfig
end

-- 自然生成倍率：框架按玩法模式给出（饥饿游戏 = 0.5 = 所有自然结构数量与概率砍半）。
-- 本模组读不到框架 data，只能跨脚本问；每局建计划前问一次并缓存，不逐段调用。
local natureScaleCache = nil
local function NatureScale()
    if natureScaleCache ~= nil then return natureScaleCache end
    natureScaleCache = 1
    local ret = Call("mcf_api_NatureScale", {})
    if type(ret) == "table" and ret.ok == true then
        local v = tonumber(ret.scale)
        if v ~= nil then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            natureScaleCache = v
        end
    end
    return natureScaleCache
end
N.NatureScale = NatureScale
-- 换局必须重问：上一局是生存对抗、这一局是饥饿游戏时倍率不同
function N.ResetNatureScale()
    natureScaleCache = nil
end
-- 末地拓展是否已加载：主世界末地传送门只有在添加了 _MCF_end 时才允许生成。
-- 不能只看方块注册表（共享方块已挪到核心），直接 ping 拓展脚本的 mcf_ping 探针。
local function EndExpansionLoaded()
    if type(MCF_Target) ~= "function" or type(MCF_CallScript) ~= "function" then return false end
    local target = MCF_Target("_mcf_end")
    if type(target) ~= "string" or target == "" then return false end
    local ok, ret = pcall(MCF_CallScript, target, -1, "mcf_ping", {}, false)
    return ok and ret == true
end
-- 基地禁建区：血月筑城把基地占用的列区间交给框架，本模组建计划时先问一次。
-- 计划在基地铺好之前就定列，所以框架只给几何；计划阶段把这些段整段当成已占用，
-- 村庄 / 遗迹 / 矿井就不会落在房子和围墙上（实测 village_house 会把基地顶掉）。
local keepOutCache = nil
-- 返回 ranges, disable。disable = 本模式整局不刷自然结构（血月默认）。
-- 带 mode 调用时会校验缓存里的模式，换模式（生存→血月）必须重问，
-- 否则会把上一局"没有禁建区"的结论带进新局 —— 这正是基地又被村庄压掉的原因之一。
local function NatureKeepOut(mode)
    if keepOutCache ~= nil and (mode == nil or keepOutCache.mode == mode) then
        return keepOutCache.ranges, keepOutCache.disable
    end
    keepOutCache = { ranges = {}, disable = false, mode = mode }
    local ret = Call("mcf_api_NaturalKeepOut", {})
    if type(ret) ~= "table" or ret.ok ~= true then
        return keepOutCache.ranges, keepOutCache.disable
    end
    keepOutCache.disable = (ret.disable == true)
    if type(ret.ranges) ~= "table" then
        return keepOutCache.ranges, keepOutCache.disable
    end
-- ★ 用 pairs 而不是 #：跨脚本返回的数组可能被序列化成字符串键，`#ranges` 会是 0，
--   禁建区会静默失效（曾经就是这样把基地让给村庄的）。这里两种键都认。
    local out = keepOutCache.ranges
    local _, r
    for _, r in pairs(ret.ranges) do
        if type(r) == "table" then
            local lo = tonumber(r.lo or r[1])
            local hi = tonumber(r.hi or r[2])
            if lo ~= nil and hi ~= nil and hi >= lo then
                out[#out + 1] = { lo, hi }
            end
        end
    end
    table.sort(out, function(a, b) return a[1] < b[1] end)
    if #out == 0 and tonumber(ret.count) ~= nil and tonumber(ret.count) > 0 then
        WarnOnce("keepout-parse", "keep-out ranges lost in table bridge (count="
            .. tostring(ret.count) .. ")")
    end
    return keepOutCache.ranges, keepOutCache.disable
end
N.KeepOut = NatureKeepOut
-- 换局 / 换地图要重问（列数变了区间也跟着变）
function N.ResetKeepOut()
    keepOutCache = nil
end

local function NatState(create)
    local st = St()
    if type(st) ~= "table" then return nil end
    local nat = st.natural
    if type(nat) ~= "table" then
        if create ~= true then return nil end
        nat = {
            started = false, done = false, plan = {}, cursor = 1,
            busy = false, placed = 0, cells = 0, chests = 0,
        }
        st.natural = nat
    end
    if type(nat.plan) ~= "table" then nat.plan = {} end
    if type(nat.cursor) ~= "number" then nat.cursor = 1 end
    return nat
end

local function VariantWidth(variant)
    local width = 0
    local rows = variant.rows
    local i
    for i = 1, #rows do
        local n = #tostring(rows[i])
        if n > width then width = n end
    end
    return width
end

--  字符画的相对格：x = 相对锚点列，row = 1..高度
local function VariantCells(variant, mirrored)
    local rows = variant.rows
    local count = #rows
    local width = VariantWidth(variant)
    local anchor = math.floor(width / 2) + 1
    local anchorCol = width - anchor + 1
    local cells = {}
    local r, i
    for r = 1, count do
        local line = tostring(rows[r])
        for i = 1, #line do
            local ch = string.sub(line, i, i)
            if ch ~= " " then
                local ci, ax = i, anchor
                if mirrored == true then
                    ci = width - i + 1
                    ax = anchorCol
                end
                cells[#cells + 1] = { x = ci - ax, row = r, ch = ch }
            end
        end
    end
    return cells, width, count
end

local function EnsureDefs()
    if byName ~= nil then return byName end
    local defs = Call("mcf_blocks_defs", {})
    if type(defs) ~= "table" then return nil end
    local map = {}
    local i
    for i = 1, #defs do
        local d = defs[i]
        if type(d) == "table" and type(d.name) == "string" then
            local id = tonumber(d.id) or 0
            if id > 0 then map[d.name] = id end
        end
    end
    byName = map
    return map
end

--  调色板归一：字符 -> { air = true } / { id, name }，候选数组取第一个已注册项
local function ResolvePalette(def)
    local cached = paletteCache[def]
    if cached ~= nil then return cached end
    local map = EnsureDefs()
    if map == nil then return nil end
    local out = {}
    local palette = def.palette
    if type(palette) == "table" then
        local ch, value
        for ch, value in pairs(palette) do
            if type(ch) == "string" and #ch == 1 then
                local names = nil
                if type(value) == "string" then
                    names = { value }
                elseif type(value) == "table" then
                    names = value
                end
                local picked = nil
                if names ~= nil then
                    local i
                    for i = 1, #names do
                        local name = names[i]
                        if name == "air" then
                            picked = { air = true }
                            break
                        elseif name == "bed" then
                            picked = { bed = true }
                            break
                        end
                        local id = map[name] or 0
                        if id > 0 then
                            picked = {
                                id = id, name = name,
                                liquid = (name == "lava" or name == "water"),
                            }
                            break
                        end
                    end
                end
                out[ch] = picked
            end
        end
    end
    paletteCache[def] = out
    return out
end

--  角色只由配置文本判断，不依赖方块注册；建计划阶段可以在所有拓展方块注册前完成
local function PaletteRoles(def)
    local cached = roleCache[def]
    if cached ~= nil then return cached end
    local out = {}
    local palette = def.palette
    if type(palette) == "table" then
        local ch, value
        for ch, value in pairs(palette) do
            if type(ch) == "string" and #ch == 1 then
                local role = "solid"
                if type(value) == "string" then
                    if value == "air" then
                        role = "air"
                    elseif value == "chest" then
                        role = "chest"
                    elseif value == "bed" then
                        role = "bed"
                    elseif value == "lava" or value == "water" then
                        role = "liquid"
                    end
                elseif type(value) == "table" then
                    local hasAir, hasChest, hasOther = false, false, false
                    local i
                    for i = 1, #value do
                        local name = value[i]
                        if name == "air" then
                            hasAir = true
                        elseif name == "chest" then
                            hasChest = true
                        else
                            hasOther = true
                        end
                    end
                    if hasAir then
                        role = "air"
                    elseif hasChest and not hasOther then
                        role = "chest"
                    end
                end
                out[ch] = role
            end
        end
    end
    -- L 恒为岩浆：落地阶段有兜底，角色表必须一致，否则建计划阶段会逐格报缺字符
    if out["L"] == nil then out["L"] = "liquid" end
    roleCache[def] = out
    return out
end

--  村庄木料：每座结构（一栋房子 / 一条村庄）随机抽一种木头，整座统一
--  （屋顶 / 地板 = 该木种的木板，两侧墙 = 该木种的原木）。
--  木种在建计划阶段由坐标算定并写进 entry.wood，不消耗共享随机池；
--  放置阶段只读，各端不会因为落地帧不同而抽出不同木种。
--  返回 { planks = "...", log = "..." } 与该结构的 woodRoles，取不到返回 nil。
local function HouseWoodOf(entry)
    local def = (Cfg().structures or {})[entry.key]
    local roles = (type(def) == "table") and def.woodRoles or nil
    if type(roles) ~= "table" then return nil end
    local pool = Cfg().HouseWoods
    if type(pool) ~= "table" or #pool == 0 then return nil end
    local map = EnsureDefs()
    if map == nil then return nil end
    local function Usable(wood)
        if type(wood) ~= "table" then return false end
        local planks = (type(wood.planks) == "string")
            and (tonumber(map[wood.planks]) or 0) or 0
        local log = (type(wood.log) == "string") and (tonumber(map[wood.log]) or 0) or 0
        return planks > 0 and log > 0
    end
    local start = math.max(1, math.floor(tonumber(entry.wood) or 1))
-- 木种缺注册就沿池子往后找下一个可用的（仍是确定性结果）
    local i
    for i = 0, #pool - 1 do
        local cand = pool[((start - 1 + i) % #pool) + 1]
        if Usable(cand) then return cand, roles end
    end
    return nil
end

local function ValidateStructure(key, def)
    if type(def) ~= "table" then return false, "not_table" end
    local variants = def.variants
    if type(variants) ~= "table" or #variants == 0 then return false, "no_variants" end
    local cfg = Cfg()
    local maxW = math.max(1, math.floor(tonumber(cfg.MaxWidth) or 15))
    local maxH = math.max(1, math.floor(tonumber(cfg.MaxHeight) or 12))
    local palette = def.palette
    if type(palette) ~= "table" then return false, "bad_palette" end
    local vi, ri, ci
    for vi = 1, #variants do
        local v = variants[vi]
        local rows = (type(v) == "table") and v.rows or nil
        if type(rows) ~= "table" or #rows == 0 then return false, "bad_rows" end
        if #rows > maxH then return false, "too_tall" end
        for ri = 1, #rows do
            local line = rows[ri]
            if type(line) ~= "string" then return false, "bad_row" end
            if #line > maxW then return false, "too_wide" end
            for ci = 1, #line do
                local ch = string.sub(line, ci, ci)
                -- L 在落地阶段恒按岩浆兜底（见 PatchLavaGlyph），校验不必再报缺字符
                if ch ~= " " and ch ~= "L" and palette[ch] == nil then
-- 调色板缺字符只告警，不整座丢弃：该格会空出来，但结构其它部分照常生成。
                    WarnOnce("glyph:" .. tostring(key) .. tostring(ch),
                        "structure " .. tostring(key) .. " glyph not in palette: "
                        .. tostring(ch))
                end
            end
        end
    end
    local mode = ((def.placement or {}).mode) or "surface"
    if mode ~= "surface" and mode ~= "underground" then return false, "bad_mode" end
    return true
end

local function MatchesBiome(rule, biomeId)
    local list = rule.biomes
    if type(list) ~= "table" or #list == 0 then return true end
    local i
    for i = 1, #list do
        if list[i] == "*" then return true end
        if biomeId ~= nil and list[i] == biomeId then return true end
    end
    return false
end

--  破损噪声：三次取值全部预热（建计划时调用一次，放置时直接命中缓存）
local function DecayRoll(entry, cellCol, relRow)
    local u = U()
    local salt = (tonumber(entry.salt) or 0) + (tonumber(entry.inst) or 0) * 131
    local r0 = u.Noise01(cellCol, relRow, salt)
    local r2 = u.Noise01(cellCol, relRow, salt + 7)
    local r3 = u.Noise01(cellCol, relRow, salt + 13)
    return r0, r2, r3
end

--  床：单个 B 字符占两格（床尾 + 右一格床头），颜色按坐标确定性地随机
local BED_COLORS = {
    "white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray",
    "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
local function BedColorOf(entry, cellCol, relRow)
    local salt = (tonumber(entry.salt) or 0) + (tonumber(entry.inst) or 0) * 197 + 811
    local t = U().Noise01(cellCol, relRow, salt)
    local i = 1 + math.floor(t * #BED_COLORS)
    if i > #BED_COLORS then i = #BED_COLORS end
    if i < 1 then i = 1 end
    return BED_COLORS[i]
end

local function DecayAction(entry, r0, r2, r3)
    local decay = tonumber(entry.decay) or 0
    if decay <= 0 then return "keep" end
    local cfg = Cfg()
    local br = tonumber(cfg.DecayBreak) or 0.65
    local sh = tonumber(cfg.DecayShift) or 0.95
    if r0 < decay * br then return "break" end
    if r0 < decay * sh then
        local maxShift = math.max(1, math.floor(tonumber(cfg.DecayMaxShift) or 3))
        local mag = 1 + math.floor(decay * maxShift * r2)
        if mag > maxShift + 1 then mag = maxShift + 1 end
        local dx = 0
        if r3 < 0.34 then
            dx = -1
        elseif r3 > 0.66 then
            dx = 1
        end
        return "shift", mag, dx
    end
    return "keep"
end

--  物品堆叠上限：框架里物品系统是唯一权威，本模组读不到，只能跨脚本问。
--  每件物品查一次后缓存：一局几千次 RollLoot，不能每次都过引擎通道。
--  查询失败按 64 处理（= 不收紧），与 NatureScale 的"失败即中性"同口径。
local stackCapCache = nil
local function StackCapOf(item)
    if type(item) ~= "string" or item == "" then return 64 end
    if stackCapCache ~= nil then
        local cached = stackCapCache[item]
        if cached ~= nil then return cached end
    end
    local cap = 64
    local ret = Call("mcf_api_MaxStackOf", { item })
    if type(ret) == "table" and ret.ok == true then
        local n = tonumber(ret.maxStack)
        if n ~= nil and n >= 1 then cap = math.floor(n) end
    end
    if stackCapCache == nil then stackCapCache = {} end
    stackCapCache[item] = cap
    return cap
end
-- 换局必须重查：不同模式可能改写物品定义（如床战禁用耐久）
function N.ResetStackCaps()
    stackCapCache = nil
end
--  摇一箱内容：只依赖坐标 + 实例盐，全部在建计划阶段完成
local function RollLoot(entry, chestIndex)
    local cfg = Cfg()
    local def = (cfg.structures or {})[entry.key]
    local tableName = (type(def) == "table") and def.loot or nil
    local tableDef = (type(tableName) == "string") and (cfg.loot or {})[tableName] or nil
    if type(tableDef) ~= "table" then return {} end
    local entries = tableDef.entries
    local guaranteed = tableDef.guaranteed
    local hasEntries = type(entries) == "table" and #entries > 0
    local hasGuaranteed = type(guaranteed) == "table" and #guaranteed > 0
    if not hasEntries and not hasGuaranteed then return {} end
    local u = U()
    local rowKey = (tonumber(entry.inst) or 0) * 1000 + chestIndex
    local baseSalt = (tonumber(entry.salt) or 0) + (tonumber(entry.inst) or 0) * 173 + chestIndex * 37
    local rollsMin = tonumber(tableDef.rolls and tableDef.rolls[1]) or 3
    local rollsMax = tonumber(tableDef.rolls and tableDef.rolls[2]) or rollsMin
    if rollsMax < rollsMin then rollsMax = rollsMin end
    local rolls = u.IntRange(entry.col, rowKey, baseSalt + 11, rollsMin, rollsMax)
    if rolls > 27 then rolls = 27 end
    local totalWeight = 0
    local i
    if hasEntries then
        for i = 1, #entries do
            totalWeight = totalWeight + math.max(0, tonumber(entries[i].weight) or 1)
        end
    end
    local used = {}
    local slots = {}
-- 保底件（例如绿宝石）先占格，数量 / 格位同样走确定性随机
    if hasGuaranteed then
        for i = 1, #guaranteed do
            local g = guaranteed[i]
            if type(g) == "table" and type(g.item) == "string" and g.item ~= "" then
                local mn = math.max(1, math.floor(tonumber(g.min) or 1))
                local mx = math.max(mn, math.floor(tonumber(g.max) or mn))
-- ★ 必须先按物品堆叠上限收敛再取随机：
--   maxStack=1 的瓶子（水瓶 / 药水）被摇出 2~3 个时，
--   容器事务的堆叠校验会整笔拒绝，玩家看到的就是"本次操作已回滚"。
                local gCap = StackCapOf(g.item)
                if mx > gCap then mx = gCap end
                if mn > mx then mn = mx end
                local count = u.IntRange(entry.col, rowKey * 10 + 900 + i, baseSalt + 41, mn, mx)
                local slot = u.IntRange(entry.col, rowKey * 10 + 900 + i, baseSalt + 43, 1, 27)
                local guard = 0
                while used[slot] and guard < 27 do
                    slot = (slot % 27) + 1
                    guard = guard + 1
                end
                if not used[slot] then
                    used[slot] = true
                    slots[#slots + 1] = { slot = slot, item = g.item, count = count }
                end
            end
        end
    end
    if totalWeight > 0 and rolls > 0 then
        for i = 1, rolls do
            local pick = u.Noise01(entry.col, rowKey * 10 + i, baseSalt + 23) * totalWeight
            local acc = 0
            local chosen = entries[#entries]
            local k
            for k = 1, #entries do
                acc = acc + math.max(0, tonumber(entries[k].weight) or 1)
                if pick <= acc then
                    chosen = entries[k]
                    break
                end
            end
            if type(chosen.item) == "string" and chosen.item ~= "" then
                local mn = math.max(1, math.floor(tonumber(chosen.min) or 1))
                local mx = math.max(mn, math.floor(tonumber(chosen.max) or mn))
-- ★ 同保底件：数量不得超过该物品的堆叠上限，否则整笔容器事务被拒
                local cCap = StackCapOf(chosen.item)
                if mx > cCap then mx = cCap end
                if mn > mx then mn = mx end
                local count = u.IntRange(entry.col, rowKey * 10 + i, baseSalt + 29, mn, mx)
                local slot = u.IntRange(entry.col, rowKey * 10 + i, baseSalt + 31, 1, 27)
                local guard = 0
                while used[slot] and guard < 27 do
                    slot = (slot % 27) + 1
                    guard = guard + 1
                end
                if not used[slot] then
                    used[slot] = true
                    slots[#slots + 1] = { slot = slot, item = chosen.item, count = count }
                end
            end
        end
    end
    return slots
end

local function BuildPlan(nat)
    local st = St()
    local cfg = Cfg()
    if type(cfg) ~= "table" or cfg.Enabled == false then
        nat.started = true
        nat.done = true
        nat.busy = false
        return
    end
    local spans = st.spans
    if type(spans) ~= "table" or #spans == 0 then
        nat.started = true
        nat.done = true
        nat.busy = false
        Log("plan skipped: no biome spans")
        return
    end
    local structures = cfg.structures or {}
    local rules = cfg.rules or {}
    local margin = math.max(0, math.floor(tonumber(cfg.EdgeMargin) or 4))
    local gap = math.max(0, math.floor(tonumber(cfg.Gap) or 2))
-- 模式级禁用（血月筑城默认）：这一局压根不刷自然结构，连计划都不建。
-- 计划在基地之前、落地在基地之后，光靠禁建区还可能在某个重排环节漏掉，
-- 这里是硬闸：只要 disable 为真，一格都不会铺。
    local _, noNatural = NatureKeepOut()
    if noNatural then
        nat.plan = {}
        nat.started = true
        nat.cursor = 1
        nat.busy = false
        nat.done = true
        Log("natural structures disabled by mode")
        return
    end
    local occupied = { surface = {}, underground = {} }
-- 基地禁建区先占位：地表与地下两种模式都挡，候选列的"是否空闲"检查会自动跳过。
-- 放在建计划最前面，后面的村庄 / 遗迹 / 矿井都按同一份占位表找列。
    local keepOut = NatureKeepOut()
    local ki
    for ki = 1, #keepOut do
        occupied.surface[#occupied.surface + 1] = { keepOut[ki][1], keepOut[ki][2] }
        occupied.underground[#occupied.underground + 1] = { keepOut[ki][1], keepOut[ki][2] }
    end
    local plan = {}
-- 规则级全图上限：maxTotal 表示同一种结构在整张地图（跨所有群系分段）最多出多少座。
-- 例：末地传送门配置 maxTotal=1，保证每局最多只刷一座。
    local plannedByKey = {}
    local endExpansion = EndExpansionLoaded()
    local skipped = 0
    local gated = 0
    local maxStructures = math.max(1, math.floor(tonumber(cfg.MaxStructures) or 256))
    local si, ri
    for si = 1, #spans do
        local span = spans[si]
        if type(span) ~= "table" then span = {} end
        local biome = span.biome or nil
        local biomeId = (type(biome) == "table") and biome.id or nil
        local spanFrom = tonumber(span.colFrom) or 0
        local spanCount = tonumber(span.count) or 0
        for ri = 1, #rules do
            if #plan >= maxStructures then break end
            local rule = rules[ri]
            local key = (type(rule) == "table") and rule.structure or nil
            local def = (type(key) == "string") and structures[key] or nil
            local capTotal = (type(rule) == "table") and tonumber(rule.maxTotal) or nil
            local plannedSoFar = (type(key) == "string") and (plannedByKey[key] or 0) or 0
-- 末地传送门绑定末地拓展：未加载 _MCF_end 时整条规则跳过，不生成任何主世界传送门
            local structureAllowed = (key ~= "end_portal") or endExpansion
            if structureAllowed and def ~= nil and not (capTotal ~= nil and plannedSoFar >= capTotal) then
                local ok, err = ValidateStructure(key, def)
                if not ok then
                    WarnOnce("bad:" .. tostring(key), "invalid structure " .. tostring(key)
                        .. ": " .. tostring(err))
                elseif MatchesBiome(rule, biomeId) then
                    local salt = math.floor(tonumber(rule.salt) or (9400 + ri))
                    local mn = math.max(0, math.floor(tonumber(rule.min) or 0))
                    local mx = math.max(mn, math.floor(tonumber(rule.max) or mn))
-- 自然生成倍率：饥饿游戏把结构数量按配置缩小（默认砍半）。
-- 数量与概率同源：先按倍率收窄 count 区间，再乘 chance —— 两者都缩，
-- 保证"生成概率和数量同时减半"。
                    local scale = NatureScale()
                    if scale < 1 then
                        mn = math.floor(mn * scale + 0.5)
                        mx = math.floor(mx * scale + 0.5)
                        if mx < mn then mx = mn end
                    end
-- 稀有度闸门：先按段掷一次 chance，中了才掷 min..max。
-- 没写 chance 的规则保持原行为（每段都参与）；各端按同一顺序消耗随机值。
                    local chance = tonumber(rule.chance)
                    local go = true
                    if chance ~= nil then
                        chance = math.max(0, math.min(1, chance))
                        if scale < 1 then chance = chance * scale end
                        go = U().Noise01(si * 307 + ri, ri, salt + 601) < chance
                    end
                    local count = 0
                    if go then
                        count = U().IntRange(si, ri, salt, mn, mx)
                        local remain = maxStructures - #plan
                        if count > remain then count = remain end
                    else
                        gated = gated + 1
                    end
                    local inst
                    for inst = 1, count do
                        if capTotal ~= nil and (plannedByKey[key] or 0) >= capTotal then
                            break
                        end
                        local variants = def.variants
                        local vi = 1 + math.floor(
                            U().Noise01(si * 131 + inst, ri, salt + 101) * #variants)
                        if vi > #variants then vi = #variants end
                        if vi < 1 then vi = 1 end
                        local variant = variants[vi]
                        local mirror = false
                        if def.mirror ~= false then
                            mirror = U().Noise01(si * 137 + inst, ri, salt + 509) < 0.5
                        end
                        local cells, width, height = VariantCells(variant, mirror)
                        local half = math.floor(width / 2)
-- 同模式结构的最小水平间隔：规则可用 placement.spacing 单独放宽（地牢）
                        local spacing = gap
                        local sp = tonumber((def.placement or {}).spacing)
                        if sp ~= nil then
                            sp = math.floor(sp)
                            if sp > spacing then spacing = sp end
                        end
                        local mode = ((def.placement or {}).mode) or "surface"
                        local used = occupied[mode]
                        if used == nil then
                            used = {}
                            occupied[mode] = used
                        end
                        local mapCols = tonumber(st.columns) or 0
                        local col = nil
                        local ranges = {
                            { spanFrom + half + margin,
                              spanFrom + spanCount - 1 - half - margin },
                            { spanFrom, spanFrom + spanCount - 1 },
                        }
                        local rangeIndex
                        for rangeIndex = 1, #ranges do
                            local rlo = ranges[rangeIndex][1]
                            local rhi = ranges[rangeIndex][2]
                            if rlo < half + margin then rlo = half + margin end
                            if rhi > mapCols - 1 - half - margin then
                                rhi = mapCols - 1 - half - margin
                            end
                            if rhi >= rlo then
                                local start = U().IntRange(si * 211 + inst, ri,
                                    salt + 211 + rangeIndex * 17, rlo, rhi)
                                local total = rhi - rlo + 1
                                local step
                                for step = 0, total - 1 do
                                    local cand = rlo + ((start - rlo + step) % total)
                                    local a = cand - half - spacing
                                    local b = cand + half + spacing
                                    local free = true
                                    local ui
                                    for ui = 1, #used do
                                        if not (b < used[ui][1] or a > used[ui][2]) then
                                            free = false
                                            break
                                        end
                                    end
                                    if free then
                                        col = cand
                                        break
                                    end
                                end
                            end
                            if col ~= nil then break end
                        end
-- 群系段比结构还窄时从段中心向外找空位（允许压到相邻段）；
-- 宽村庄也能在保持不重叠的前提下找到位置，找不到就跳过。
                        if col == nil and mapCols > width + margin * 2 then
                            local center = spanFrom + math.floor((spanCount - 1) / 2)
                            local lo = half + margin
                            local hi = mapCols - 1 - half - margin
                            if center < lo then center = lo end
                            if center > hi then center = hi end
                            local total = hi - lo + 1
                            if total > 0 then
                                local step
                                for step = 0, total - 1 do
                                    local cand = lo + ((center - lo + step) % total)
                                    local a = cand - half - spacing
                                    local b = cand + half + spacing
                                    local free = true
                                    local ui
                                    for ui = 1, #used do
                                        if not (b < used[ui][1] or a > used[ui][2]) then
                                            free = false
                                            break
                                        end
                                    end
                                    if free then
                                        col = cand
                                        break
                                    end
                                end
                            end
                        end
                        if col ~= nil then
                            used[#used + 1] = { col - half, col + half }
                            local placement = def.placement or {}
                            local dmin = tonumber(placement.decay and placement.decay[1]) or 0
                            local dmax = tonumber(placement.decay and placement.decay[2]) or dmin
                            if dmax < dmin then dmax = dmin end
                            local decay = dmin + (dmax - dmin)
                                * U().Noise01(si * 149 + inst, ri, salt + 307)
                            if decay < 0 then decay = 0 elseif decay > 1 then decay = 1 end
                            local depth = 0
                            if mode == "underground" then
                                local pmin = math.floor(
                                    tonumber(placement.depth and placement.depth[1]) or 10)
                                local pmax = math.floor(
                                    tonumber(placement.depth and placement.depth[2]) or pmin)
                                if pmax < pmin then pmax = pmin end
                                depth = U().IntRange(si * 163 + inst, ri, salt + 401, pmin, pmax)
                            end
                            local entry = {
                                key = key, biome = biomeId or "", span = si, rule = ri,
                                inst = inst, col = col, variant = vi, mirror = mirror,
                                decay = decay, depth = depth, salt = salt, chestLoot = {},
                            }
-- 房屋木料：放置阶段按"房子序号 + 坐标"算出来，
-- 不消耗共享随机池（多取一个随机值会整体错开后续所有噪声，把旧图重排一遍）。
                            if type(def.woodRoles) == "table" then
                                local pool = Cfg().HouseWoods
                                local size = (type(pool) == "table") and #pool or 0
                                if size > 0 then
                                    local h = (col * 7919 + inst * 104729 + salt * 31
                                        + si * 1297) % size
                                    entry.wood = h + 1
                                end
                            end
                            local roles = PaletteRoles(def)
                            local chests = 0
                            local ci
                            for ci = 1, #cells do
                                local cell = cells[ci]
                                local role = roles[cell.ch]
                                if role == nil then
                                    WarnOnce("pal:" .. tostring(key) .. tostring(cell.ch),
                                        "glyph missing from palette: " .. tostring(key)
                                        .. " " .. tostring(cell.ch))
                                elseif role == "chest" then
                                    chests = chests + 1
                                elseif role == "bed" then
                                    BedColorOf(entry, col + cell.x, cell.row)
                                elseif role ~= "air" then
                                    DecayRoll(entry, col + cell.x, cell.row)
                                end
                            end
-- 竖直矿道：长度、井口列、支架样式全部在计划阶段预热，
-- 放置阶段只读这些值，各端不会因为落地帧不同消耗出不同的随机流。
                            local shaftCfg = placement.shaft
                            if mode == "underground" and type(shaftCfg) == "table" then
                                local sMin = math.max(2, math.floor(
                                    tonumber(shaftCfg.length and shaftCfg.length[1]) or 8))
                                local sMax = math.max(sMin, math.floor(
                                    tonumber(shaftCfg.length and shaftCfg.length[2]) or sMin))
                                entry.shaftLen = U().IntRange(si * 167 + inst, ri,
                                    salt + 421, sMin, sMax)
-- 井口取底行的空气格（镜像已展开），井道才能和房间连通
                                entry.shaftX = 0
                                local cands = {}
                                for ci = 1, #cells do
                                    local cell = cells[ci]
                                    if cell.row == height and roles[cell.ch] == "air" then
                                        cands[#cands + 1] = cell.x
                                    end
                                end
                                if #cands > 0 then
                                    entry.shaftX = cands[U().IntRange(si * 173 + inst, ri,
                                        salt + 423, 1, #cands)]
                                end
                                local every = math.max(2, math.floor(
                                    tonumber(shaftCfg.supportEvery) or 4))
-- 支架样式：0 木架 / 1 碎岩 / 2 塌毁跳过
                                entry.shaftStyle = {}
                                local slot
                                for slot = 1, math.ceil(sMax / every) + 2 do
                                    local t = U().Noise01(si * 181 + inst, slot, salt + 911)
                                    entry.shaftStyle[slot] = (t < 0.35) and 1
                                        or ((t > 0.86) and 2 or 0)
                                end
                                entry.shaftSide =
                                    U().Noise01(si * 191 + inst, 0, salt + 917) < 0.5
                                        and -1 or 1
-- 地表入口会占住井口列上方几格：在表面占位表里预约，
-- 避免后置的村落 / 传送门正好压出入口
                                local ec = col + entry.shaftX
                                local surfUsed = occupied.surface
                                if surfUsed == nil then
                                    surfUsed = {}
                                    occupied.surface = surfUsed
                                end
                                surfUsed[#surfUsed + 1] = { ec - 4, ec + 4 }
-- 水平主巷道：两侧长度 / 支架样式 / 地板补丁 / 箱子与竖井位置全部预热
                                local tun = placement.tunnels
                                if type(tun) == "table" then
                                    local tMin = math.max(6, math.floor(
                                        tonumber(tun.length and tun.length[1]) or 18))
                                    local tMax = math.max(tMin, math.floor(
                                        tonumber(tun.length and tun.length[2]) or tMin))
                                    entry.tunL = U().IntRange(si * 211 + inst, ri,
                                        salt + 961, tMin, tMax)
                                    entry.tunR = U().IntRange(si * 223 + inst, ri,
                                        salt + 963, tMin, tMax)
                                    entry.frameEvery = math.max(3, math.floor(
                                        tonumber(tun.frameEvery) or 5))
                                    local maxLen = math.max(entry.tunL, entry.tunR)
                                    local maxFrames = math.ceil(maxLen / entry.frameEvery) + 2
                                    entry.frameStyle = {}
                                    local fi
                                    for fi = 1, maxFrames do
                                        local t = U().Noise01(si * 227 + inst, fi, salt + 967)
                                        entry.frameStyle[fi] = (t < 0.18) and 2
                                            or ((t > 0.88) and 1 or 0)
                                    end
                                    entry.tunDirtL = {}
                                    entry.tunDirtR = {}
                                    local di
                                    for di = 1, maxLen do
                                        entry.tunDirtL[di] = U().Noise01(si * 229 + inst, di,
                                            salt + 971) < 0.28
                                        entry.tunDirtR[di] = U().Noise01(si * 233 + inst, di,
                                            salt + 973) < 0.28
                                    end
-- 巷道中段的箱子：两侧各一个，避开房间墙体
                                    local minOff = half + 5
                                    local offL = math.floor(entry.tunL * 0.62)
                                    if offL < minOff then offL = minOff end
                                    if offL > entry.tunL - 3 then offL = entry.tunL - 3 end
                                    local offR = math.floor(entry.tunR * 0.48)
                                    if offR < minOff then offR = minOff end
                                    if offR > entry.tunR - 3 then offR = entry.tunR - 3 end
                                    entry.tunChests = {
                                        { side = -1, off = offL },
                                        { side = 1, off = offR },
                                    }
-- 一条向下竖井：选在较长一侧的中段，避开箱子列
                                    local shaftSide = (entry.tunL >= entry.tunR) and -1 or 1
                                    local sideLen = (shaftSide < 0) and entry.tunL or entry.tunR
                                    local tlen = U().IntRange(si * 239 + inst, ri,
                                        salt + 977, 8, 16)
                                    local loOff = minOff + 3
                                    local hiOff = sideLen - 4
                                    local toff = math.floor(sideLen * 0.35)
                                    if toff < loOff then toff = loOff end
                                    if toff > hiOff then toff = hiOff end
-- 井口不能和同侧箱子叠在同一列（否则箱子会被井道挖掉）
                                    local avoid = (shaftSide < 0) and offL or offR
                                    if math.abs(toff - avoid) < 3 then
                                        local alt = avoid + 3
                                        if alt > hiOff then alt = avoid - 3 end
                                        if alt >= loOff and alt <= hiOff then toff = alt end
                                    end
                                    entry.tunShaft = { side = shaftSide, off = toff, len = tlen }
                                end
                            end
                            local lootName = def.loot
                            if chests > 0 and (type(lootName) ~= "string"
                                or type((cfg.loot or {})[lootName]) ~= "table") then
                                WarnOnce("loot:" .. tostring(key),
                                    "loot table missing for " .. tostring(key))
                            end
                            for ci = 1, chests do
                                entry.chestLoot[ci] = RollLoot(entry, ci)
                            end
-- 井底小屋 / 巷道 / 巷道竖井的箱子排在蓝图箱子之后，战利品同样在这里摇完
                            local lootIdx = chests
                            if entry.shaftLen ~= nil then
                                lootIdx = lootIdx + 1
                                entry.shaftChestLoot = RollLoot(entry, lootIdx)
                                entry.chestLoot[lootIdx] = entry.shaftChestLoot
                            end
                            if type(entry.tunChests) == "table" then
                                local ti
                                for ti = 1, #entry.tunChests do
                                    lootIdx = lootIdx + 1
                                    entry.tunChests[ti].loot = RollLoot(entry, lootIdx)
                                end
                            end
                            if entry.tunShaft ~= nil then
                                lootIdx = lootIdx + 1
                                entry.tunShaftChestLoot = RollLoot(entry, lootIdx)
                            end
                            plan[#plan + 1] = entry
                            plannedByKey[key] = (plannedByKey[key] or 0) + 1
                            if mode == "surface" and type(st.surfaceType) == "table" then
                                local c
                                for c = col - half, col + half do
                                    if c >= 0 and c <= mapCols - 1 then
                                        st.surfaceType[c] = 0
                                    end
                                end
                            end
                        else
                            skipped = skipped + 1
                        end
                    end
                end
            end
        end
    end
    nat.plan = plan
    nat.started = true
    nat.cursor = 1
    nat.busy = #plan > 0
    nat.done = #plan == 0
    nat.placed = 0
    nat.cells = 0
    nat.chests = 0
    nat.genSeed = st.genSeed
    local names = {}
    local key
    for key in pairs(structures) do
        local n = 0
        local i
        for i = 1, #plan do
            if plan[i].key == key then n = n + 1 end
        end
        if n > 0 then names[#names + 1] = tostring(key) .. "=" .. tostring(n) end
    end
    table.sort(names)
    Log("plan done: structures=" .. tostring(#plan) .. " skipped=" .. tostring(skipped)
        .. " gated=" .. tostring(gated) .. " " .. table.concat(names, " "))
end

--  村民点位：按地板连续段分屋，每栋取 1 个（或配置个数）安全地板格
--  返回 { key, col, inst, seed, houses = { { col, row, seed } } } 或 nil
local function VillagerSpec(entry, def, cells, height, baseRow, cellBase, floorOk)
    local placement = def.placement or {}
    local vcfg = placement.villagers
    if type(vcfg) ~= "table" then return nil end
    local perHouse = math.max(0, math.floor(tonumber(vcfg.perHouse) or 1))
    if perHouse <= 0 then return nil end
    local inst = tonumber(entry.inst) or 0
    local salt = tonumber(entry.salt) or 0
    local chance = tonumber(vcfg.chance)
    if chance ~= nil then
        local roll = U().Noise01(entry.col + 517, inst * 29 + 5, salt + 733)
        if roll > chance then return nil end
    end
    local floorCols, aboveCh = {}, {}
    local i
    for i = 1, #cells do
        local cell = cells[i]
        local c = entry.col + cell.x
        if cell.row == height and cell.ch == "P" then
            floorCols[c] = true
        elseif cell.row == height - 1 then
            aboveCh[c] = cell.ch
        end
    end
    local cols = {}
    for c in pairs(floorCols) do cols[#cols + 1] = c end
    table.sort(cols)
    local groups, cur = {}, nil
    for i = 1, #cols do
        local c = cols[i]
        if cur ~= nil and c == cur[#cur] + 1 then
            cur[#cur + 1] = c
        else
            cur = { c }
            groups[#groups + 1] = cur
        end
    end
    local houses = {}
    local gi
    for gi = 1, #groups do
        local g = groups[gi]
        local cands = {}
        local k
        for k = 1, #g do
            local c = g[k]
            local ch = aboveCh[c]
            if ch == "." or ch == nil then cands[#cands + 1] = c end
        end
-- 破损可能把地板挖空 / 把碎块落进站位格：只保留地板还在、头上是空的列
        if #cands > 0 and type(floorOk) == "function" then
            local valid = {}
            for k = 1, #cands do
                local c = cands[k]
                local row = (cellBase ~= nil and cellBase[c]) or baseRow
                if floorOk(c, row) then valid[#valid + 1] = c end
            end
            cands = valid
        end
        if #cands > 0 then
            local used = {}
            local n
            for n = 1, math.min(perHouse, #cands) do
                local t = U().Noise01(entry.col + 61 + gi * 17 + n * 7, inst * 13 + gi, salt + 991)
                local idx = 1 + math.floor(t * #cands)
                if idx > #cands then idx = #cands end
                local guard = 0
                while used[idx] and guard < #cands do
                    idx = idx % #cands + 1
                    guard = guard + 1
                end
                if not used[idx] then
                    used[idx] = true
                    local c = cands[idx]
                    local row = (cellBase ~= nil and cellBase[c]) or baseRow
                    houses[#houses + 1] = {
                        col = c, row = row,
                        seed = salt + gi * 131 + n * 37 + inst * 17,
                    }
                end
            end
        end
    end
    if #houses == 0 then return nil end
    return {
        key = tostring(entry.key), col = entry.col, inst = inst,
        seed = salt + inst * 7, houses = houses,
    }
end

local function PlaceOne(nat, entry)
    local st = St()
    local cfg = Cfg()
    if type(cfg) ~= "table" then return true end
    local def = (cfg.structures or {})[entry.key]
    if type(def) ~= "table" then return true end
    local variant = def.variants[entry.variant]
    if type(variant) ~= "table" then return true end
    local cells, width, height = VariantCells(variant, entry.mirror == true)
    local half = math.floor(width / 2)
    local from = entry.col - half
    local columns = tonumber(st.columns) or 0
    local rows = tonumber(st.rows) or 0
    if from < 0 or from + width - 1 >= columns or rows < 2 then
        WarnOnce("bounds:" .. tostring(entry.key),
            "structure " .. tostring(entry.key) .. " out of map bounds")
        return true
    end
-- 硬保险：要铺的横向范围只要压到基地禁建区就整条放弃（不管计划是哪个环节排出来的）
    local keepOut = NatureKeepOut()
    local ko
    for ko = 1, #keepOut do
        if not (from + width - 1 < keepOut[ko][1] or from > keepOut[ko][2]) then
            Log("skip " .. tostring(entry.key) .. " col=" .. tostring(entry.col) .. " (base keep-out)")
            return true
        end
    end
    local snap = Call("mcf_blocks_surface_dim", { 0, from, width })
    if type(snap) ~= "table" then
        entry.tries = (tonumber(entry.tries) or 0) + 1
        if entry.tries < 50 then return "retry" end
        WarnOnce("surface:" .. tostring(entry.key),
            "surface query failed for " .. tostring(entry.key))
        return true
    end
    local skyStep = tonumber(st.skyStep) or -1
    if skyStep ~= 1 then skyStep = -1 end
    local down = -skyStep
    local deepest = nil
    local i
    for i = 1, #snap do
        local e = snap[i]
        local r = tonumber(type(e) == "table" and e.row) or -1
        if r >= 0 then
            if deepest == nil then
                deepest = r
            elseif down > 0 then
                if r > deepest then deepest = r end
            else
                if r < deepest then deepest = r end
            end
        end
    end
    if deepest == nil then
-- 地表快照整列为空 = 方块表还没铺好（本机镜像落后 / 世界刚重建）。
-- 这时把条目一次性丢弃，整张计划会被逐条丢光，表现就是"这一局一颗结构都没有"；
-- 先原地重试，超预算才放弃。
        local tries = (tonumber(entry.noSurf) or 0) + 1
        entry.noSurf = tries
        if tries < 90 then return "retry" end
        WarnOnce("nosurface:" .. tostring(entry.key),
            "no surface for " .. tostring(entry.key))
        return true
    end
-- 宽结构（村庄）改用中心列地表对齐，避免整座按最低点埋进山坡
    if (((def.placement or {}).mode) or "surface") == "surface"
        and (def.placement or {}).anchorSurface == "center" then
        local i2
        for i2 = 1, #snap do
            local e2 = snap[i2]
            if tonumber(type(e2) == "table" and e2.col) == entry.col then
                local sr2 = tonumber(type(e2) == "table" and e2.row) or -1
                if sr2 >= 0 then deepest = sr2 end
                break
            end
        end
    end
    local surfaceAt = {}
    for i = 1, #snap do
        local e = snap[i]
        local sc = tonumber(type(e) == "table" and e.col)
        local sr = tonumber(type(e) == "table" and e.row) or -1
        if sc ~= nil and sr >= 0 then surfaceAt[sc] = sr end
    end
    local mode = ((def.placement or {}).mode) or "surface"
    local baseRow
    local placedDepth = 0
    if mode == "underground" then
        local depthCfg = (def.placement or {}).depth
        local minDepth = 2
        if type(depthCfg) == "table" then
            minDepth = math.max(2, math.floor(tonumber(depthCfg[1]) or minDepth))
        end
        local depth = math.max(minDepth, math.floor(tonumber(entry.depth) or 12))
-- 地表离世界底部太近时按可用空间收
        local maxDepth
        if down > 0 then
            maxDepth = rows - 4 - deepest - height + 1
        else
            maxDepth = deepest - height - 2
        end
        if maxDepth < 2 then maxDepth = 2 end
        if depth > maxDepth then depth = maxDepth end
-- 配置的深度下限是按高图写的（地牢 28 / 矿井 24）。矮图或地表很低时可用层数
-- 根本不够，照旧直接跳过会让这一类结构在整张图上彻底消失；这里退到可用空间的
-- 六成（至少 3 格）贴着深层放，实在放不下才跳过。
        if depth < minDepth then
            local fallback = math.floor(maxDepth * 0.6)
            if fallback > maxDepth then fallback = maxDepth end
            if fallback >= 3 then
                depth = fallback
                WarnOnce("shallow:" .. tostring(entry.key),
                    "shallow map for " .. tostring(entry.key)
                    .. " -> depth=" .. tostring(depth) .. " (room=" .. tostring(maxDepth) .. ")")
            else
                Log("skip " .. tostring(entry.key)
                    .. " deepslate depth=" .. tostring(depth)
                    .. " room=" .. tostring(maxDepth))
                return true
            end
        end
        placedDepth = depth
        baseRow = deepest + down * (height - 1 + depth)
    else
        baseRow = deepest + skyStep
    end
    if baseRow < 0 or baseRow >= rows then
        WarnOnce("row:" .. tostring(entry.key),
            "structure " .. tostring(entry.key) .. " base row out of range")
        return true
    end
-- 离世界底面留几格，避免地牢顶到基岩层
    if (down > 0 and baseRow > rows - 4) or (down < 0 and baseRow < 3) then
        WarnOnce("bottom:" .. tostring(entry.key),
            "structure " .. tostring(entry.key) .. " too close to world bottom")
        return true
    end
    local resolved = ResolvePalette(def)
    if type(resolved) ~= "table" then
        entry.tries = (tonumber(entry.tries) or 0) + 1
        if entry.tries < 50 then return "retry" end
        WarnOnce("nodefs:" .. tostring(entry.key),
            "block defs unavailable for " .. tostring(entry.key))
        return true
    end
    if next(resolved) == nil then
        WarnOnce("emptypal:" .. tostring(entry.key),
            "empty palette for " .. tostring(entry.key) .. " (blocks not registered?)")
        return true
    end
    local final = {}
    local chests = {}
-- 与 chests 同步的掉落表：蓝图 / 井底 / 巷道箱子各自带自己的战利品
    local placedLoot = {}
    local bpChest = 0
    local protected = {}
    local function Key(c, r)
        return tostring(c) .. ":" .. tostring(r)
    end
    local function Put(c, r, kind, id)
        if c < 0 or c >= columns or r < 0 or r >= rows then return end
        local k = Key(c, r)
        local cur = final[k]
        local pri = (kind == "chest" and 3) or (kind == "block" and 2) or 1
        if cur ~= nil and (cur.pri or 0) > pri then return end
        final[k] = { col = c, row = r, kind = kind, id = id, pri = pri }
    end
    --  底行实体格所在列：地表结构按这些列找地面 / 分组贴地
    local footCols = {}
    if mode == "surface" then
        local fi
        for fi = 1, #cells do
            local cell = cells[fi]
            if cell.row == height then
                local pick = resolved[cell.ch]
                if pick ~= nil and pick.air ~= true and pick.name ~= "chest"
                    and pick.bed ~= true and pick.liquid ~= true then
                    footCols[#footCols + 1] = entry.col + cell.x
                end
            end
        end
        table.sort(footCols)
    end
--  村庄按每栋房子各自的地面找平：底行连续段算一栋；
--  落差超过 foundationMax 就让整栋下沉，低侧补石基、高侧略埋进山体
    local cellBase = nil
    local placement = def.placement or {}
    if mode == "surface" and placement.perHouse == true and #footCols > 0 then
        local groups = {}
        local cur = nil
        local fi
        for fi = 1, #footCols do
            local c = footCols[fi]
            if cur ~= nil and c == cur[#cur] + 1 then
                cur[#cur + 1] = c
            else
                cur = { c }
                groups[#groups + 1] = cur
            end
        end
        local cap = tonumber(placement.foundationMax) or 12
        local gi
        for gi = 1, #groups do
            local g = groups[gi]
            local mid = g[math.max(1, math.ceil(#g / 2))]
            local gBase = (surfaceAt[mid] or deepest) + skyStep
            local maxSurf, minSurf = nil, nil
            local ci
            for ci = 1, #g do
                local surf = surfaceAt[g[ci]]
                if surf ~= nil then
                    if maxSurf == nil or surf > maxSurf then maxSurf = surf end
                    if minSurf == nil or surf < minSurf then minSurf = surf end
                end
            end
            if down > 0 and maxSurf ~= nil then
                local limit = maxSurf - down - cap
                if gBase < limit then gBase = limit end
            elseif down < 0 and minSurf ~= nil then
                local limit = minSurf - down + cap
                if gBase > limit then gBase = limit end
            end
            if gBase < 0 or gBase >= rows then gBase = baseRow end
            for ci = 1, #g do
                cellBase = cellBase or {}
                cellBase[g[ci]] = gBase
            end
        end
    end
    local function RowAt(c, r)
        if cellBase ~= nil then
            local gb = cellBase[c]
            if gb ~= nil then return r + gb - baseRow end
        end
        return r
    end
--  传送门箱子不再固定在最左/最右角：从底行有落地的下界岩列里确定性地挑一列
    local chestSpot, chestSpotUsed = nil, false
    if mode == "surface" and placement.randomChest == true then
        local lavaX = {}
        local frameAt = {}
        local fi
        for fi = 1, #cells do
            local cell = cells[fi]
            if cell.row == height and cell.ch == "L" then
                lavaX[cell.x] = true
            end
-- 框架 / 装饰格不能被箱子顶掉
            local pick = resolved[cell.ch]
            if pick ~= nil and pick.air ~= true and pick.name ~= "chest"
                and pick.bed ~= true and pick.liquid ~= true and cell.ch ~= "b" then
                frameAt[Key(entry.col + cell.x,
                    baseRow + skyStep * (height - cell.row))] = true
            end
        end
        local cands, safe = {}, {}
        for fi = 1, #cells do
            local cell = cells[fi]
            if cell.row == height and cell.ch == "b" then
                local c = entry.col + cell.x
                local surf = surfaceAt[c]
-- 箱子贴在该列地面上；只限制不要比结构底部高太多
                if surf ~= nil and surf >= deepest - 6 then
                    local cr = surf + skyStep
                    if frameAt[Key(c, cr)] ~= true then
                        local spot = { col = c, row = cr }
-- 底行下界岩基本都挨着岩浆：先找不挨岩浆的，实在没有就允许邻岩浆
                        if lavaX[cell.x - 1] or lavaX[cell.x + 1] then
                            cands[#cands + 1] = spot
                        else
                            safe[#safe + 1] = spot
                        end
                    end
                end
            end
        end
        local pool = safe
        if #pool == 0 then pool = cands end
        if #pool > 0 then
            local salt = (tonumber(entry.salt) or 0) + (tonumber(entry.inst) or 0) * 53
            local t = U().Noise01(entry.col + 907,
                (tonumber(entry.inst) or 0) * 17 + 3, salt + 733)
            local idx = 1 + math.floor(t * #pool)
            if idx > #pool then idx = #pool end
            if idx < 1 then idx = 1 end
            chestSpot = pool[idx]
        end
    end
    local cellInfo = {}
    local lavaCells = {}
    local beds = {}
    local lavaFallback = nil
--  村庄木料：整座结构统一用抽到的那一种木头，
--  其余字符（床 / 箱 / 空气）照旧走 palette。
    local woodDefs = EnsureDefs()
    local wood, woodRoles = HouseWoodOf(entry)
    local woodCache = {}
    local function WoodPick(char)
        local role = (type(woodRoles) == "table") and woodRoles[char] or nil
        if role == nil or type(wood) ~= "table" then return nil end
        local cached = woodCache[role]
        if cached == nil then
            local name = (role == "planks") and wood.planks or wood.log
            local id = (type(woodDefs) == "table") and (tonumber(woodDefs[name]) or 0) or 0
            cached = (id > 0) and { id = id, name = name } or false
            woodCache[role] = cached
        end
        if cached == false then return nil end
        return cached
    end
    for i = 1, #cells do
        local cell = cells[i]
        -- 木料格优先用这栋房子抽到的木种，palette 只作兜底
        local pick = WoodPick(cell.ch) or resolved[cell.ch]
        if pick == nil and cell.ch == "L" then
            if lavaFallback == nil then
                local defs = EnsureDefs()
                local id = (type(defs) == "table") and (tonumber(defs["lava"]) or 0) or 0
                lavaFallback = id > 0 and { id = id, name = "lava", liquid = true } or false
            end
            if lavaFallback ~= false then pick = lavaFallback end
        end
        cellInfo[i] = pick
        if pick ~= nil then
            local c = entry.col + cell.x
            local r = RowAt(c, baseRow + skyStep * (height - cell.row))
            if pick.air == true then
                Put(c, r, "air")
            elseif pick.name == "chest" then
                bpChest = bpChest + 1
                local loot = entry.chestLoot and entry.chestLoot[bpChest] or nil
                local cc, cr = c, r
                if chestSpot ~= nil and chestSpotUsed ~= true then
                    cc = chestSpot.col
                    cr = chestSpot.row
                    chestSpotUsed = true
                end
                if cc >= 0 and cc < columns and cr >= 0 and cr < rows then
                    Put(cc, cr, "chest", pick.id)
                    chests[#chests + 1] = { col = cc, row = cr, id = pick.id }
                    placedLoot[#chests] = loot
                    protected[Key(cc, cr)] = true
                    protected[Key(cc, cr + skyStep)] = true
                    protected[Key(cc, cr + down)] = true
                end
            elseif pick.bed == true then
-- 床占两格：本格是床尾，右一格是床头（默认朝东的一套贴图）。
                if c >= 0 and c + 1 < columns and r >= 0 and r < rows then
                    local color = BedColorOf(entry, c, cell.row)
                    local defs = EnsureDefs()
                    local footId = (type(defs) == "table")
                        and (tonumber(defs[color .. "_bed_foot"]) or 0) or 0
                    local headId = (type(defs) == "table")
                        and (tonumber(defs[color .. "_bed_head"]) or 0) or 0
                    if footId > 0 and headId > 0 then
                        Put(c, r, "block", footId)
                        Put(c + 1, r, "block", headId)
                        beds[#beds + 1] = { col = c, row = r, foot = footId, head = headId }
                        protected[Key(c, r)] = true
                        protected[Key(c + 1, r)] = true
                        protected[Key(c, r + down)] = true
                        protected[Key(c + 1, r + down)] = true
                    end
                end
            elseif pick.liquid == true then
-- 地表岩浆嵌进本列地表那一格（比原先浮在地表上深一层）。
-- 只有本列地表和结构基准高度接近时才贴地；山峰 / 高台上方的列保持原高度，
-- 不能把岩浆抬到结构上方的方块顶上。
                local lr = r
                if mode == "surface" then
                    local surf = surfaceAt[c]
                    if surf ~= nil and math.abs(surf - baseRow) <= 2 then lr = surf end
                end
                if c >= 0 and c < columns and lr >= 0 and lr < rows then
                    Put(c, lr, "block", pick.id)
                    lavaCells[#lavaCells + 1] = { col = c, row = lr, id = pick.id }
                    protected[Key(c, lr)] = true
                    protected[Key(c, lr + down)] = true
                    local bPick = resolved["b"]
                    local d
                    for d = -1, 1, 2 do
                        local nc = c + d
                        protected[Key(nc, lr)] = true
                        if bPick ~= nil and bPick.id ~= nil and bPick.air ~= true
                            and nc >= 0 and nc < columns then
                            local cur = final[Key(nc, lr)]
                            if cur == nil or cur.kind == "air" then
                                Put(nc, lr, "block", bPick.id)
                            end
                        end
                    end
                end
            end
        end
    end
    for i = 1, #cells do
        local cell = cells[i]
        local pick = cellInfo[i]
        if pick ~= nil and pick.air ~= true and pick.name ~= "chest"
            and pick.bed ~= true and pick.liquid ~= true then
            local c = entry.col + cell.x
            local r = RowAt(c, baseRow + skyStep * (height - cell.row))
            if protected[Key(c, r)] == true then
-- 岩浆 / 箱子脚下的支撑格：不挖空、不位移，避免岩浆直接悬空落走。
                Put(c, r, "block", pick.id)
            else
                local r0, r2, r3 = DecayRoll(entry, c, cell.row)
                local action, mag, dx = DecayAction(entry, r0, r2, r3)
                if action == "break" then
                    Put(c, r, "air")
                elseif action == "shift" then
                    Put(c, r, "air")
                    local nc = c + (dx or 0)
                    local nr = r + down * (mag or 1)
                    if not protected[Key(nc, nr)] then
                        Put(nc, nr, "block", pick.id)
                    end
                else
                    Put(c, r, "block", pick.id)
                end
            end
        end
    end
-- 竖直矿道：从井口列笔直向下挖，隔几格打两格高的木支架，井底留小屋和箱子
    local shaftCfg = placement.shaft
    if mode == "underground" and type(shaftCfg) == "table" and entry.shaftLen ~= nil then
        local len = math.max(0, math.floor(tonumber(entry.shaftLen) or 0))
-- 井底离世界底部留 8 格：避开基岩附近的岩浆囊，箱子也不会压在基岩上
        local limit = (down > 0) and ((rows - 8) - baseRow) or (baseRow - 8)
        if len > limit then len = limit end
        if len >= 2 then
            local sc = entry.col + (tonumber(entry.shaftX) or 0)
            local wood = resolved["S"] or resolved["W"]
            local rubble = resolved["R"] or resolved["M"]
            local floorPick = resolved["F"] or wood
            local every = math.max(2, math.floor(tonumber(shaftCfg.supportEvery) or 4))
-- 井道先整列挖空，破损算法搬进井里的碎块也会被覆盖掉
            local k
            for k = 1, len do
                local r = baseRow + down * k
                if r >= 0 and r < rows then
                    final[Key(sc, r)] = { col = sc, row = r, kind = "air", pri = 4 }
                end
            end
-- 支架贴井壁两格高；样式在计划阶段已定，塌毁段直接跳过
            for k = every, len - 3, every do
                local slot = math.floor(k / every)
                local style = (entry.shaftStyle ~= nil and entry.shaftStyle[slot]) or 0
                local r = baseRow + down * k
                local pick = (style == 1) and (rubble or wood) or wood
                if style ~= 2 and type(pick) == "table" and (tonumber(pick.id) or 0) > 0 then
                    local d
                    for d = -1, 1, 2 do
                        local c = sc + d
                        if c >= 0 and c < columns then
                            final[Key(c, r)] = { col = c, row = r,
                                kind = "block", id = pick.id, pri = 5 }
                            local r2 = r + down
                            if r2 >= 0 and r2 < rows then
                                final[Key(c, r2)] = { col = c, row = r2,
                                    kind = "block", id = pick.id, pri = 5 }
                            end
                        end
                    end
                end
            end
-- 井底小屋：三格宽两格高，地板铺木板，箱子固定放一侧
            local rTop = baseRow + down * (len - 1)
            local rBot = baseRow + down * len
            local fr = baseRow + down * (len + 1)
            local c
            for c = sc - 1, sc + 1 do
                if c >= 0 and c < columns then
                    final[Key(c, rTop)] = { col = c, row = rTop, kind = "air", pri = 4 }
                    final[Key(c, rBot)] = { col = c, row = rBot, kind = "air", pri = 4 }
                end
            end
            if type(floorPick) == "table" and (tonumber(floorPick.id) or 0) > 0
                and fr >= 0 and fr < rows then
                for c = sc - 1, sc + 1 do
                    if c >= 0 and c < columns then
                        final[Key(c, fr)] = { col = c, row = fr,
                            kind = "block", id = floorPick.id, pri = 4 }
                    end
                end
            end
            local defs = EnsureDefs()
            local chestId = (type(defs) == "table")
                and (tonumber(defs["chest"]) or 0) or 0
            local cc = sc + (tonumber(entry.shaftSide) or 1)
            if chestId > 0 and cc >= 0 and cc < columns then
                final[Key(cc, rBot)] = { col = cc, row = rBot,
                    kind = "chest", id = chestId, pri = 5 }
                chests[#chests + 1] = { col = cc, row = rBot, id = chestId }
                placedLoot[#chests] = entry.shaftChestLoot
                    or (entry.chestLoot and entry.chestLoot[#chests]) or nil
                protected[Key(cc, rBot)] = true
                protected[Key(cc, fr)] = true
            end
            entry.shaftPlaced = len
        end
    end
-- 水平主巷道：左右各挖一条 3 格高长廊，隔几格打一圈木支架，尽头放箱子
    local tunCfg = placement.tunnels
    if mode == "underground" and type(tunCfg) == "table" and entry.tunL ~= nil then
        local wood2 = resolved["S"] or resolved["W"]
        local rubble2 = resolved["R"] or resolved["M"]
        local floorF = resolved["F"] or wood2
        local defs = EnsureDefs()
        local dirtId = (type(defs) == "table") and (tonumber(defs["dirt"]) or 0) or 0
        local chestIdAll = (type(defs) == "table")
            and (tonumber(defs["chest"]) or 0) or 0
        local every = math.max(3, math.floor(
            tonumber(tunCfg.frameEvery) or entry.frameEvery or 5))
        local halfW = math.floor(width / 2)
        local topBeam = baseRow - down * 3
-- 一侧巷道：先整体挖空，再在支架列放顶梁与地板；尽头强制一圈支架
        local function Arm(side, length, dirtTable)
            local edge = entry.col + side * halfW
            local far = entry.col + side * length
            local lo = math.min(edge, far)
            local hi = math.max(edge, far)
            if hi < 0 or lo > columns - 1 then return end
            if lo < 0 then lo = 0 end
            if hi > columns - 1 then hi = columns - 1 end
            local x, k
            for x = lo, hi do
                for k = 1, 3 do
                    local r = baseRow - down * k
                    if r >= 0 and r < rows then
                        final[Key(x, r)] = { col = x, row = r, kind = "air", pri = 7 }
                    end
                end
            end
            for x = lo, hi do
                local dist = math.abs(x - entry.col)
                if dist > halfW then
                    local slot = math.floor(dist / every)
                    local style = (entry.frameStyle and entry.frameStyle[slot]) or 0
                    local isFrame = (dist % every == 0) or (x == far)
                    if isFrame and style ~= 1 then
                        local pick = (style == 2) and (rubble2 or wood2) or wood2
                        if type(pick) == "table" and (tonumber(pick.id) or 0) > 0 then
                            if topBeam >= 0 and topBeam < rows then
                                final[Key(x, topBeam)] = { col = x, row = topBeam,
                                    kind = "block", id = pick.id, pri = 8 }
                            end
                            if baseRow >= 0 and baseRow < rows then
                                final[Key(x, baseRow)] = { col = x, row = baseRow,
                                    kind = "block", id = pick.id, pri = 8 }
                            end
                        end
                    elseif dirtTable ~= nil and dirtTable[dist] == true
                        and dirtId > 0 and baseRow >= 0 and baseRow < rows then
                        final[Key(x, baseRow)] = { col = x, row = baseRow,
                            kind = "block", id = dirtId, pri = 8 }
                    end
                end
            end
        end
        Arm(-1, entry.tunL, entry.tunDirtL)
        Arm(1, entry.tunR, entry.tunDirtR)
-- 巷道箱子：嵌在地板格里，走上去不挡路
        if type(entry.tunChests) == "table" and chestIdAll > 0 then
            local ti
            for ti = 1, #entry.tunChests do
                local c = entry.tunChests[ti]
                local sideLen = (c.side < 0) and entry.tunL or entry.tunR
                local x = entry.col + c.side * c.off
                if c.off <= sideLen and x >= 0 and x < columns
                    and baseRow >= 0 and baseRow < rows then
                    final[Key(x, baseRow)] = { col = x, row = baseRow,
                        kind = "chest", id = chestIdAll, pri = 9 }
                    chests[#chests + 1] = { col = x, row = baseRow, id = chestIdAll }
                    placedLoot[#chests] = c.loot
                end
            end
        end
-- 巷道中段的竖井：向下直挖，井口打一圈木架，井底留小屋和箱子
        local ts = entry.tunShaft
        if type(ts) == "table" then
            local sideLen = (ts.side < 0) and entry.tunL or entry.tunR
            local x = entry.col + ts.side * ts.off
            local tlen = math.max(0, math.floor(tonumber(ts.len) or 0))
            local limit = (down > 0) and ((rows - 8) - baseRow) or (baseRow - 8)
            if tlen > limit then tlen = limit end
            if ts.off <= sideLen and x >= 1 and x < columns - 1
                and tlen >= 2 and baseRow >= 0 and baseRow < rows then
                local k
                for k = 0, tlen do
                    local r = baseRow + down * k
                    if r >= 0 and r < rows then
                        final[Key(x, r)] = { col = x, row = r, kind = "air", pri = 9 }
                    end
                end
                local post = (type(wood2) == "table"
                    and (tonumber(wood2.id) or 0) > 0) and wood2 or nil
                if post ~= nil then
                    local a, b = x - 1, x + 1
                    final[Key(a, baseRow)] = { col = a, row = baseRow,
                        kind = "block", id = post.id, pri = 9 }
                    final[Key(b, baseRow)] = { col = b, row = baseRow,
                        kind = "block", id = post.id, pri = 9 }
                    if topBeam >= 0 and topBeam < rows then
                        final[Key(x, topBeam)] = { col = x, row = topBeam,
                            kind = "block", id = post.id, pri = 9 }
                    end
                end
                local styleEvery = math.max(2, math.floor(
                    tonumber((placement.shaft or {}).supportEvery) or 4))
                for k = styleEvery, tlen - 3, styleEvery do
                    local slot = math.floor(k / styleEvery)
                    local style = (entry.shaftStyle and entry.shaftStyle[slot]) or 0
                    local r = baseRow + down * k
                    local pick = (style == 1) and (rubble2 or wood2) or wood2
                    if style ~= 2 and type(pick) == "table"
                        and (tonumber(pick.id) or 0) > 0 then
                        local d
                        for d = -1, 1, 2 do
                            local c2 = x + d
                            if c2 >= 0 and c2 < columns then
                                final[Key(c2, r)] = { col = c2, row = r,
                                    kind = "block", id = pick.id, pri = 9 }
                                local r2 = r + down
                                if r2 >= 0 and r2 < rows then
                                    final[Key(c2, r2)] = { col = c2, row = r2,
                                        kind = "block", id = pick.id, pri = 9 }
                                end
                            end
                        end
                    end
                end
                local rTop = baseRow + down * (tlen - 1)
                local rBot = baseRow + down * tlen
                local fr = baseRow + down * (tlen + 1)
                local c2
                for c2 = x - 1, x + 1 do
                    if c2 >= 0 and c2 < columns then
                        final[Key(c2, rTop)] = { col = c2, row = rTop,
                            kind = "air", pri = 9 }
                        final[Key(c2, rBot)] = { col = c2, row = rBot,
                            kind = "air", pri = 9 }
                    end
                end
                if type(floorF) == "table" and (tonumber(floorF.id) or 0) > 0
                    and fr >= 0 and fr < rows then
                    for c2 = x - 1, x + 1 do
                        if c2 >= 0 and c2 < columns then
                            final[Key(c2, fr)] = { col = c2, row = fr,
                                kind = "block", id = floorF.id, pri = 9 }
                        end
                    end
                end
                local cc = x + (tonumber(entry.shaftSide) or 1)
                if chestIdAll > 0 and cc >= 0 and cc < columns then
                    final[Key(cc, rBot)] = { col = cc, row = rBot,
                        kind = "chest", id = chestIdAll, pri = 10 }
                    chests[#chests + 1] = { col = cc, row = rBot, id = chestIdAll }
                    placedLoot[#chests] = entry.tunShaftChestLoot
                    protected[Key(cc, rBot)] = true
                    protected[Key(cc, fr)] = true
                end
                entry.tunShaftPlaced = tlen
            end
        end
    end
-- 地表入口：从井口列的地表往下直通巷道顶，地表留一圈木井架
    if mode == "underground" and entry.shaftLen ~= nil
        and type(shaftCfg) == "table" and shaftCfg.entrance ~= false then
        local sc = entry.col + (tonumber(entry.shaftX) or 0)
        local surf = surfaceAt[sc]
-- 巷道顶行在 baseRow 的天空侧：蓝图第 1 行映射为 baseRow + skyStep*(height-1)
        local ceilRow = baseRow - down * (height - 1)
        if surf ~= nil and surf >= 0 and surf < rows
            and ((down > 0 and surf < ceilRow) or (down < 0 and surf > ceilRow)) then
            local r = surf
            while r >= 0 and r < rows do
                final[Key(sc, r)] = { col = sc, row = r, kind = "air", pri = 6 }
                if r == ceilRow then break end
                r = r + down
            end
            local frame = resolved["S"] or resolved["W"]
                or resolved["R"] or resolved["M"]
            if type(frame) == "table" and (tonumber(frame.id) or 0) > 0 then
                local posts = { sc - 2, sc + 2 }
                local i
                for i = 1, 2 do
                    local c = posts[i]
                    local k
                    for k = 0, 1 do
                        local rr = surf - down * k
                        if c >= 0 and c < columns and rr >= 0 and rr < rows then
                            final[Key(c, rr)] = { col = c, row = rr,
                                kind = "block", id = frame.id, pri = 6 }
                        end
                    end
                end
                local rr = surf - down * 2
                if rr >= 0 and rr < rows then
                    local c
                    for c = sc - 2, sc + 2 do
                        if c >= 0 and c < columns then
                            final[Key(c, rr)] = { col = c, row = rr,
                                kind = "block", id = frame.id, pri = 6 }
                        end
                    end
                end
            end
            entry.entrancePlaced = surf
            if type(st.surfaceType) == "table" then
                local c
                for c = sc - 2, sc + 2 do
                    if c >= 0 and c < columns then st.surfaceType[c] = 0 end
                end
            end
        end
    end
-- 通用地下石室：placement.chamber = { halfWidth=3, height=4, wall={...}, floor={...} }。
-- 以蓝图底行为地面基准，在四周掏出一间封闭小石室（内净空 2*halfWidth+1 宽、height 高），
-- 四周/顶/底用指定方块包边，蓝图本身（例如末地传送门 "-***-"）保持原样嵌在室内地面行。
-- 只用于地下结构；地牢自带蓝图墙壁，不用它。
    local chamber = placement.chamber
    if mode == "underground" and type(chamber) == "table" then
        local half = math.max(2, math.floor(tonumber(chamber.halfWidth) or 3))
        local hgt = math.max(2, math.floor(tonumber(chamber.height) or 4))
        local defsC = EnsureDefs()
        local function PickChamberBlock(names, fallback)
            local id = 0
            if type(names) == "string" then names = { names } end
            if type(names) == "table" then
                local i
                for i = 1, #names do
                    local v = (type(defsC) == "table")
                        and (tonumber(defsC[names[i]]) or 0) or 0
                    if v > 0 then id = v break end
                end
            end
            if id == 0 and fallback ~= nil then
                if type(fallback) == "string" then
                    id = (type(defsC) == "table")
                        and (tonumber(defsC[fallback]) or 0) or 0
                else
                    id = tonumber(fallback) or 0
                end
            end
            return id
        end
        local wallId = PickChamberBlock(chamber.wall, 0)
        if wallId == 0 then
            wallId = PickChamberBlock({ "cobbled_deepslate", "cobblestone" }, 0)
        end
        local floorId = PickChamberBlock(chamber.floor, wallId)
        local ceilId = PickChamberBlock(chamber.ceiling, wallId)
        if wallId > 0 and floorId > 0 and ceilId > 0 then
            local topRow = baseRow - down * (hgt - 1)
            local ceilRow = baseRow - down * hgt
            local floorRow = baseRow + down
            local halfOut = half + 1
            local c, k
-- 室内净空：除底行（蓝图所在行）中央留给 "-***-" 以外，其余全部清成空气
            for k = 0, hgt - 1 do
                local rr = baseRow - down * k
                if rr >= 0 and rr < rows then
                    for c = entry.col - half, entry.col + half do
                        local clearThis = true
                        if k == 0 and math.abs(c - entry.col) <= 2 then
                            clearThis = false
                        end
                        if clearThis and c >= 0 and c < columns then
                            final[Key(c, rr)] = { col = c, row = rr,
                                kind = "air", pri = 8 }
                        end
                    end
                end
            end
-- 顶 / 底 / 两侧墙，1 格厚封闭石室
            if ceilRow >= 0 and ceilRow < rows then
                for c = entry.col - halfOut, entry.col + halfOut do
                    if c >= 0 and c < columns then
                        final[Key(c, ceilRow)] = { col = c, row = ceilRow,
                            kind = "block", id = ceilId, pri = 8 }
                    end
                end
            end
            if floorRow >= 0 and floorRow < rows then
                for c = entry.col - halfOut, entry.col + halfOut do
                    if c >= 0 and c < columns then
                        final[Key(c, floorRow)] = { col = c, row = floorRow,
                            kind = "block", id = floorId, pri = 8 }
                    end
                end
            end
            local sideCols = { entry.col - halfOut, entry.col + halfOut }
            local si2
            for si2 = 1, 2 do
                local c = sideCols[si2]
                if c >= 0 and c < columns then
                    local r0 = ceilRow
                    local r1 = floorRow
                    if r0 > r1 then r0, r1 = r1, r0 end
                    local rr
                    for rr = r0, r1 do
                        if rr >= 0 and rr < rows then
                            final[Key(c, rr)] = { col = c, row = rr,
                                kind = "block", id = wallId, pri = 8 }
                        end
                    end
                end
            end
-- 石室底部的竖井坑：中间 width 宽往下空心 depth 格，最底层铺 bottomWidth 宽 magma。
            local pit = chamber.pit
            if type(pit) == "table" then
                local pw = math.max(1, math.floor(tonumber(pit.width) or 3))
                local pHalf = math.floor(pw / 2)
                if pHalf > half then pHalf = half end
                local bWidth = math.max(pw, math.floor(tonumber(pit.bottomWidth) or pw))
                local bHalf = math.floor(bWidth / 2)
                if bHalf > half then bHalf = half end
                local pDepth = math.max(1, math.floor(tonumber(pit.depth) or 2))
                local bottomName = pit.bottom or "lava"
                local bottomId = PickChamberBlock(bottomName, 0)
                if bottomId == 0 then
                    bottomId = PickChamberBlock("lava", 0)
                end
                local pk, pc, off
-- 上部空心井壁：中间 3 格清空气，两侧到最底层岩浆宽度外沿都补石壁
                for pk = 1, pDepth do
                    local rr = baseRow + down * pk
                    if rr >= 0 and rr < rows then
                        for pc = entry.col - pHalf, entry.col + pHalf do
                            if pc >= 0 and pc < columns then
                                final[Key(pc, rr)] = { col = pc, row = rr,
                                    kind = "air", pri = 9 }
                            end
                        end
                        for off = pHalf + 1, bHalf + 1 do
                            local cL = entry.col - off
                            local cR = entry.col + off
                            if cL >= 0 and cL < columns then
                                final[Key(cL, rr)] = { col = cL, row = rr,
                                    kind = "block", id = floorId, pri = 9 }
                            end
                            if cR >= 0 and cR < columns then
                                final[Key(cR, rr)] = { col = cR, row = rr,
                                    kind = "block", id = floorId, pri = 9 }
                            end
                        end
                    end
                end
-- 最底层：bottomWidth 宽（默认 5 格）铺岩浆，左右各 1 格石壁封边
                local lavaRow = baseRow + down * (pDepth + 1)
                if bottomId > 0 and lavaRow >= 0 and lavaRow < rows then
                    for pc = entry.col - bHalf, entry.col + bHalf do
                        if pc >= 0 and pc < columns then
                            final[Key(pc, lavaRow)] = { col = pc, row = lavaRow,
                                kind = "block", id = bottomId, pri = 10 }
                        end
                    end
                end
                local cLWall = entry.col - bHalf - 1
                local cRWall = entry.col + bHalf + 1
                if cLWall >= 0 and cLWall < columns then
                    final[Key(cLWall, lavaRow)] = { col = cLWall, row = lavaRow,
                        kind = "block", id = floorId, pri = 9 }
                end
                if cRWall >= 0 and cRWall < columns then
                    final[Key(cRWall, lavaRow)] = { col = cRWall, row = lavaRow,
                        kind = "block", id = floorId, pri = 9 }
                end
            end
        end
    end
-- 通用地下结构入口：placement.entrance = { x=1, frame="mossy_cobblestone",
--   ladder=true, frameSpan=1 }。从指定蓝图列 x 的地表往下直挖到蓝图顶行（打通屋顶），
--   沿井壁铺梯子到室内地面上一格，地表留一个小井架作为可发现入口。
--   dungeon 用它：地牢本体仍在地表以下，玩家从地表井口沿梯子下去进入石室。
    local entranceCfg = placement.entrance
    if mode == "underground" and type(entranceCfg) == "table"
        and entranceCfg.enabled ~= false then
        local sc = entry.col + (tonumber(entranceCfg.x) or 0)
        local surf = surfaceAt[sc]
        local ceilRow = baseRow - down * (height - 1)
        if sc >= 0 and sc < columns and surf ~= nil and surf >= 0 and surf < rows
            and ((down > 0 and surf < ceilRow) or (down < 0 and surf > ceilRow)) then
-- 先整体打通竖井：地表一行到蓝图顶行全部变空气（顶行是屋顶，打通后直接进室内）
            local r = surf
            while r >= 0 and r < rows do
                final[Key(sc, r)] = { col = sc, row = r, kind = "air", pri = 9 }
                if r == ceilRow then break end
                r = r + down
            end
-- 梯子：从井口一直铺到室内地面上一格，保证玩家能下去也能爬回来。
-- bottomOffset 默认 1（蓝图底行是地板，梯子停在地板上一格）；
-- 带 chamber 的蓝图（末地传送门）底行是室内站立行，配 bottomOffset=0 停在底行。
            local defsL = EnsureDefs()
            local ladderId = (type(defsL) == "table")
                and (tonumber(defsL["ladder"]) or 0) or 0
            if entranceCfg.ladder ~= false and ladderId > 0 then
                local bo = tonumber(entranceCfg.bottomOffset)
                if bo == nil then bo = 1 end
                if bo < 0 then bo = 0 end
                local bottomLadder = baseRow - down * bo
                local rr = surf
                local guard = 0
                while rr >= 0 and rr < rows and guard < rows do
                    guard = guard + 1
                    final[Key(sc, rr)] = { col = sc, row = rr,
                        kind = "block", id = ladderId, pri = 10 }
                    if rr == bottomLadder then break end
                    rr = rr + down
                    if (down > 0 and rr > bottomLadder)
                        or (down < 0 and rr < bottomLadder) then break end
                end
            end
-- 地表井架：默认 3 格宽（两柱 + 顶梁），比矿井的 5 格木架小，不抢眼
            local frame = nil
            if type(entranceCfg.frame) == "string" and entranceCfg.frame ~= "" then
                local defsF = EnsureDefs()
                local fid = (type(defsF) == "table")
                    and (tonumber(defsF[entranceCfg.frame]) or 0) or 0
                if fid > 0 then frame = { id = fid } end
            end
            if frame == nil then
                frame = resolved["M"] or resolved["#"] or resolved["S"]
            end
            if type(frame) == "table" and (tonumber(frame.id) or 0) > 0 then
                local span = math.max(1, math.floor(
                    tonumber(entranceCfg.frameSpan) or 1))
                local posts = { sc - span, sc + span }
                local pi, k
                for pi = 1, #posts do
                    local c = posts[pi]
                    for k = 0, 1 do
                        local rr = surf - down * k
                        if c >= 0 and c < columns and rr >= 0 and rr < rows then
                            final[Key(c, rr)] = { col = c, row = rr,
                                kind = "block", id = frame.id, pri = 9 }
                        end
                    end
                end
                local beamRow = surf - down * 2
                if beamRow >= 0 and beamRow < rows then
                    local c
                    for c = sc - span, sc + span do
                        if c >= 0 and c < columns then
                            final[Key(c, beamRow)] = { col = c, row = beamRow,
                                kind = "block", id = frame.id, pri = 9 }
                        end
                    end
                end
            end
            entry.customEntrancePlaced = surf
            entry.customEntranceCol = sc
            if type(st.surfaceType) == "table" then
                local span = math.max(1, math.floor(
                    tonumber(entranceCfg.frameSpan) or 1))
                local c
                for c = sc - span, sc + span do
                    if c >= 0 and c < columns then st.surfaceType[c] = 0 end
                end
            end
        end
    end
    -- 下界岩向地下延伸：底行碎块把本列地表往下 1~2 格也换成下界岩
    if mode == "surface" then
        local rubble = resolved["b"]
        if rubble ~= nil and rubble.id ~= nil and rubble.air ~= true then
            local ci
            for ci = 1, #cells do
                local cell = cells[ci]
                if cell.row >= height - 1 and cell.ch == "b" then
                    local c = entry.col + cell.x
                    local surf = surfaceAt[c]
                    if surf ~= nil and math.abs(surf - baseRow) <= 2 then
                        local r0, r2, r3 = DecayRoll(entry, c, cell.row)
                        local depth = 0
                        if r2 < 0.55 then depth = 1 end
                        if r3 < 0.30 then depth = 2 end
                        local k
                        for k = 0, depth - 1 do
                            local rr = surf + down * k
                            if rr >= 0 and rr < rows then
                                local cur = final[Key(c, rr)]
                                if cur == nil or cur.kind == "air" then
                                    final[Key(c, rr)] = {
                                        col = c, row = rr, kind = "block",
                                        id = rubble.id, pri = 1,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end
    end
-- 基础落地：每列从各自那栋房子的地板向下补石基到真实地表
-- ★ 必须留空档（foundationGap，默认 2 格）：地基若一路顶到地表，玩家出生点 /
-- 复活点向下找地的落点会变成"被抬高的石柱顶端"或被直接塞进石柱里挤出地形。
-- 留空档后石基看起来仍是悬空支撑，但地面保持原样，落脚点不会被抬走。
    local fdef = placement.foundation
    if mode == "surface" and fdef ~= nil and #footCols > 0 then
        local names = type(fdef) == "table" and fdef or { fdef }
        local defs = EnsureDefs()
        local fid = 0
        local fi
        for fi = 1, #names do
            local id = (type(defs) == "table") and (tonumber(defs[names[fi]]) or 0) or 0
            if id > 0 then
                fid = id
                break
            end
        end
        if fid > 0 then
            local cap = tonumber(placement.foundationMax) or 12
            local keep = math.max(0, math.floor(tonumber(placement.foundationGap) or 2))
            local perHouse = placement.perHouse == true
            local maxGap = 0
            local ci
            for ci = 1, #footCols do
                local c = footCols[ci]
                local gb = (cellBase ~= nil and cellBase[c]) or baseRow
                local surf = surfaceAt[c]
                if surf ~= nil then
                    local below = gb + down
                    local gap = down > 0 and (surf - below) or (below - surf)
                    if gap > maxGap then maxGap = gap end
                end
            end
            if maxGap > cap and not perHouse then
                Log("skip " .. tostring(entry.key) .. " foundation gap=" .. tostring(maxGap))
                return true
            end
            for ci = 1, #footCols do
                local c = footCols[ci]
                local gb = (cellBase ~= nil and cellBase[c]) or baseRow
                local surf = surfaceAt[c]
                if surf ~= nil then
                    local below = gb + down
                    local gap = down > 0 and (surf - below) or (below - surf)
-- 离地表 keep 格就停：这一段是给玩家落脚留的，不能被石基吃掉
                    gap = math.max(0, math.min(gap, cap) - keep)
                    local k
                    for k = 1, gap do
                        local rr = gb + down * k
                        if rr >= 0 and rr < rows then
                            local cur = final[Key(c, rr)]
                            if cur == nil or cur.kind == "air" then
                                final[Key(c, rr)] = {
                                    col = c, row = rr, kind = "block", id = fid, pri = 1,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
-- 床最后覆盖，保证随机颜色的床头 / 床尾都完整落地
    for i = 1, #beds do
        local bd = beds[i]
        final[Key(bd.col, bd.row)] = {
            col = bd.col, row = bd.row, kind = "block", id = bd.foot, pri = 3,
        }
        final[Key(bd.col + 1, bd.row)] = {
            col = bd.col + 1, row = bd.row, kind = "block", id = bd.head, pri = 3,
        }
    end
-- 岩浆最后覆盖，避免同坐标的下界岩把岩浆写掉
    for i = 1, #lavaCells do
        local lc = lavaCells[i]
        final[Key(lc.col, lc.row)] = {
            col = lc.col, row = lc.row, kind = "block", id = lc.id, pri = 3,
        }
    end
    for i = 1, #chests do
        local ch = chests[i]
        final[Key(ch.col, ch.row)] = {
            col = ch.col, row = ch.row, kind = "chest", id = ch.id, pri = 3,
        }
    end
    local sets, removes = {}, {}
    local k, v
    for k, v in pairs(final) do
        if v.kind == "air" then
            removes[#removes + 1] = { v.col, v.row }
        elseif (v.id or 0) > 0 then
            sets[#sets + 1] = { v.col, v.row, v.id }
        end
    end
    table.sort(removes, function(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end)
    table.sort(sets, function(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end)
-- 方块预算闸门：整座结构一次性判断，装不下就整座跳过。
-- 先挖空再放方块，避免只放下一半的结构卡在地里。
    local budget = Call("mcf_blocks_budget", { 0 })
    if type(budget) == "table" then
        local limit = tonumber(budget.limit) or 0
        local room = tonumber(budget.room) or 0
        if limit > 0 and #sets > room then
            Log("skip " .. tostring(entry.key) .. " budget used="
                .. tostring(budget.used) .. "/" .. tostring(limit)
                .. " need=" .. tostring(#sets))
            return true
        end
    end
    local removed = 0
    if #removes > 0 then
        local res = Call("mcf_blocks_remove_silent_dim", { 0, removes })
        if type(res) == "table" then
            removed = tonumber(res[1] or res.removed) or 0
        end
    end
    local placed = 0
    if #sets > 0 then
        local res = Call("mcf_blocks_set_dim", { 0, sets })
        if type(res) == "table" then
            placed = tonumber(res[1] or res.placed) or 0
        end
    end
    local seeded = 0
    for i = 1, #chests do
        local ch = chests[i]
        local slots = placedLoot[i]
            or (entry.chestLoot and entry.chestLoot[i]) or nil
        if type(slots) == "table" and #slots > 0
            and type(mcf_functions_seed_chest) == "function" then
            local ok, filled = pcall(mcf_functions_seed_chest, ch.col, ch.row, slots)
            if ok then seeded = seeded + (tonumber(filled) or 0) end
        end
    end
    if mode == "surface" and type(st.surfaceType) == "table" then
        local c
        for c = from, from + width - 1 do
            if c >= 0 and c < columns then st.surfaceType[c] = 0 end
        end
    end
    nat.placed = (tonumber(nat.placed) or 0) + 1
    nat.cells = (tonumber(nat.cells) or 0) + placed
    nat.chests = (tonumber(nat.chests) or 0) + #chests
    local shaftNote = ""
    if entry.shaftLen ~= nil then
        shaftNote = " shaft=" .. tostring(entry.shaftPlaced or 0)
        if entry.entrancePlaced ~= nil then
            shaftNote = shaftNote .. " entrance="
                .. tostring(entry.col + (tonumber(entry.shaftX) or 0))
                .. "," .. tostring(entry.entrancePlaced)
        end
    end
    if entry.customEntrancePlaced ~= nil then
        shaftNote = shaftNote .. " entrance=" .. tostring(entry.customEntranceCol)
            .. "," .. tostring(entry.customEntrancePlaced)
    end
    if entry.tunL ~= nil then
        shaftNote = shaftNote .. " tunnels=" .. tostring(entry.tunL)
            .. "," .. tostring(entry.tunR)
            .. " tshaft=" .. tostring(entry.tunShaftPlaced or 0)
    end
    Log("placed " .. tostring(entry.key) .. " biome=" .. tostring(entry.biome)
        .. " col=" .. tostring(entry.col) .. " row=" .. tostring(baseRow)
        .. " depth=" .. tostring(placedDepth)
        .. " decay=" .. string.format("%.2f", tonumber(entry.decay) or 0)
        .. " cells=" .. tostring(placed) .. " removed=" .. tostring(removed)
        .. " chests=" .. tostring(#chests) .. " seeded=" .. tostring(seeded)
        .. shaftNote)
-- 村庄 / 单屋：把每栋屋的村民点位交给主包生成（主包不在 / 网格未就绪会自己排队）
    local function FloorOk(c, r)
        local cell = final[Key(c, r)]
        if cell == nil or cell.kind ~= "block" then return false end
        local above = final[Key(c, r + skyStep)]
        if above ~= nil and above.kind ~= "air" then return false end
        return true
    end
    local vspec = VillagerSpec(entry, def, cells, height, baseRow, cellBase, FloorOk)
    if vspec ~= nil then Call("mcf_villagers_house", { vspec }) end
    return true
end

-- 旧存档 / 热更新残留的配置可能缺岩浆调色板项：L 固定按 lava 处理，
-- 否则这一格会被整格跳过（日志表现：glyph missing from palette: L）。
local function PatchLavaGlyph()
    local cfg = MCFBiomes.NaturalConfig
    local structures = type(cfg) == "table" and cfg.structures or nil
    if type(structures) ~= "table" then return end
    local key, def
    for key, def in pairs(structures) do
        if type(def) == "table" and type(def.palette) == "table"
            and def.palette.L == nil then
            local usesL = false
            local variants = def.variants
            local vi, ri
            for vi = 1, (type(variants) == "table" and #variants or 0) do
                local rows = type(variants[vi]) == "table" and variants[vi].rows or nil
                for ri = 1, (type(rows) == "table" and #rows or 0) do
                    if string.find(tostring(rows[ri]), "L", 1, true) then
                        usesL = true
                        break
                    end
                end
                if usesL then break end
            end
            if usesL then
                def.palette.L = "lava"
                Log("palette patched: " .. tostring(key) .. " L=lava")
            end
        end
    end
end

function N.Init(opts)
    if type(opts) ~= "table" or type(opts.State) ~= "function" then return false end
    deps = {
        State = opts.State,
        Util = opts.Util,
        Call = opts.Call,
        FPS = tonumber(opts.FPS) or 25,
    }
    PatchLavaGlyph()
    byName = nil
    warned = {}
    paletteCache = {}
    roleCache = {}
    natureScaleCache = nil
    keepOutCache = nil
    return true
end

--  提前建计划：在群系分带完成后调用，所有端在同一个随机池位置完成预热
function N.Prepare()
    local nat = NatState(true)
    if nat == nil or nat.done == true then return end
    local gen = St().genSeed
    if nat.started == true then
        if nat.genSeed == gen then return end
-- 种子变了要重排；已经铺过方块就不再回退（避免重复生成）
        if (tonumber(nat.placed) or 0) > 0 then return end
        nat.started = false
        nat.plan = {}
        nat.cursor = 1
    end
-- 新一局重新问倍率：上一局是生存对抗、这一局是饥饿游戏时结论不同
    N.ResetNatureScale()
    N.ResetStackCaps()
-- 新一局也要重问基地禁建区：列数 / 编成可能都换了
    N.ResetKeepOut()
    BuildPlan(nat)
end

function N.Skip()
    local nat = NatState(true)
    if nat == nil then return end
    nat.started = true
    nat.done = true
    nat.busy = false
end

function N.Busy()
    local nat = NatState(false)
    return nat ~= nil and nat.started == true and nat.done ~= true
end

function N.Update(frame, mode)
    if deps == nil then return end
    local nat = NatState(true)
    if nat == nil or nat.done == true then return end
    if mode == "bedwars" then
        N.Skip()
        return
    end
-- 模式级禁用：血月局整局不铺自然结构；缓存按 mode 失效，换模式会重新问
    local _, noNatural = NatureKeepOut(mode)
    if noNatural then
        N.Skip()
        return
    end
    if nat.started ~= true then BuildPlan(nat) end
    if nat.done == true then return end
    local cfg = Cfg()
    local budget = math.max(1, math.floor(tonumber(cfg and cfg.PerFrame) or 1))
    local done = 0
    while done < budget and nat.cursor <= #nat.plan do
        local entry = nat.plan[nat.cursor]
        if type(entry) ~= "table" then
            nat.cursor = nat.cursor + 1
        else
            local ok = PlaceOne(nat, entry)
            if ok == "retry" then return end
            nat.cursor = nat.cursor + 1
            done = done + 1
        end
    end
    if nat.cursor > #nat.plan then
        nat.done = true
        nat.busy = false
        Log("done: placed=" .. tostring(nat.placed) .. " cells=" .. tostring(nat.cells)
            .. " chests=" .. tostring(nat.chests))
    end
end

return N