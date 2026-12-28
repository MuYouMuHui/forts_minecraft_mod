-- scripts/terrain/source/06_sky_themes.lua —— 空岛地图主题：抽取 / 调色板 / 布局公式 / 双层平台
local __MCF_SCOPE = MCFModules.terrain_source -- 本机模块上下文
local S = Terrain.Source -- 地形源模块表
local SkyRandInt = __MCF_SCOPE.SkyRandInt -- 引擎确定性整数随机（各端消耗顺序一致）
local SKY_PALETTE_ROLES = { "Surface", "Soil", "Rock", "RockDeep" } -- 调色板四个角色的键名（固定顺序）
-- 起床战争配置表（Mode.config.BedWars）；拿不到返回空表
local function BedWarsCfg()
    if type(Mode) ~= "table" or type(Mode.config) ~= "table"
        or type(Mode.config.BedWars) ~= "table" then return {} end
    return Mode.config.BedWars
end
-- 主题表（Mode.config.BedWars.Themes）
local function ThemeCfg()
    local bw = BedWarsCfg()
    return (type(bw.Themes) == "table") and bw.Themes or {}
end
-- 本局是不是起床战争（只读共享数据，各端结论一致）
local function IsBedwars()
    if type(data) == "table" and tostring(data.mcfMode) == "bedwars" then return true end
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and tostring(mode) == "bedwars" then return true end
    end
    return false
end
-- 候选名数组里第一个已注册的方块 id；都没有返回 0
local function CandidateId(list)
    if type(list) ~= "table" or type(Blocks) ~= "table"
        or type(Blocks.IdOf) ~= "function" then return 0 end
    for i = 1, #list do
        local id = tonumber(Blocks.IdOf(tostring(list[i]))) or 0
        if id > 0 then return id end
    end
    return 0
end
-- 主题是否还能用：调色板至少要有一个角色拿得到方块。
-- 单个角色缺失时铺块端本来就会退回默认材质（Pick），不该整组剔除 ——
-- 整组剔除会让主题池缩成一两套，抽取结果长期不变。
local function ThemeAvailable(def)
    if type(def) ~= "table" or type(def.Palette) ~= "table" then return true end
    local any = false
    for i = 1, #SKY_PALETTE_ROLES do
        local list = def.Palette[SKY_PALETTE_ROLES[i]]
        if type(list) == "table" and CandidateId(list) > 0 then any = true end
    end
    return any
end
-- 当前可用的主题池（ThemePool 顺序，方块缺失的主题剔除；池空退回默认主题）
function S.SkyThemePool()
    local bw = BedWarsCfg()
    local themes = ThemeCfg()
    local pool = (type(bw.ThemePool) == "table") and bw.ThemePool or {}
    local out = {}
    for i = 1, #pool do
        local id = tostring(pool[i])
        if type(themes[id]) == "table" and ThemeAvailable(themes[id]) then
            out[#out + 1] = id
        end
    end
    if #out == 0 then
        local def = tostring(bw.ThemeDefault or "classic")
        if type(themes[def]) == "table" then out[1] = def end
    end
    return out
end
-- 共同局号：投票轮次（各端一致），没有就用世界计数
local function ThemeRound()
    local round = 0
    if type(data) == "table" then
        local vote = data.mcfModeVote
        if type(vote) == "table" then round = math.floor(tonumber(vote.round) or 0) end
        if round <= 0 then round = math.floor(tonumber(data.mcfWorldCount) or 0) end
    end
    if round < 0 then round = 0 end
    return round
end
-- 本局主题抽取：只在起床战争空岛上抽一次引擎随机，结果写共享数据供重进端读取。
-- 抽到的下标再按共同局号旋转，保证相邻两局不会停在同一套主题上。
-- 非床战空岛不抽随机数，并清掉上一局残留的主题字段。
-- 返回 主题 id, 主题定义表（定义缺失返回空表）
function S.SkyThemePick()
    local bw = BedWarsCfg()
    local picked = nil
    local draw, round, poolSize = 0, 0, 0
    if IsBedwars() then
        local pool = S.SkyThemePool()
        poolSize = #pool
        if poolSize > 1 then
            draw = SkyRandInt(1, poolSize, "mcf bw theme pick")
            round = (bw.ThemeRotate == false) and 0 or ThemeRound()
            picked = pool[((draw - 1 + round) % poolSize) + 1]
        elseif poolSize == 1 then
            picked = pool[1]
        end
    end
    if picked == nil then
        picked = tostring(bw.ThemeDefault or "classic")
    end
    if type(data) == "table" then
        data.mcfBWTheme = (IsBedwars() and picked) or nil
    end
    local Logger = __MCF_SCOPE.Util
    if type(Logger) == "table" and type(Logger.LogBoth) == "function" then
        MCF_Invoke(Logger.LogBoth, "bedwars theme pick: round=" .. tostring(round)
            .. " pool=" .. tostring(poolSize) .. " draw=" .. tostring(draw)
            .. " picked=" .. tostring(picked),
            L"[MCF] 空岛主题抽取: 第 ", round, L" 局, 池 ", poolSize,
            L" 抽 ", draw, L" 落 ", tostring(picked))
    end
    local themes = ThemeCfg()
    return picked, (type(themes[picked]) == "table") and themes[picked] or {}
end
-- 当前主题 { id, def }：以共享数据 data.mcfBWTheme 为唯一真源（重进 / 换局都读得到），
-- 非床战或字段缺失用默认主题
function S.SkyTheme()
    local themes = ThemeCfg()
    local id = nil
    if IsBedwars() and type(data) == "table" and type(data.mcfBWTheme) == "string" then
        id = data.mcfBWTheme
    end
    if id == nil or themes[id] == nil then
        id = tostring(BedWarsCfg().ThemeDefault or "classic")
    end
    return { id = id, def = (type(themes[id]) == "table") and themes[id] or {} }
end
-- 主题调色板（数字 id 表：Surface / Soil / Rock / RockDeep，0 = 用默认材质）。
-- 按主题 id 缓存：同一局内反复调用只解析一次
function S.SkyPalette()
    local theme = S.SkyTheme()
    if type(S.themeIds) == "table" and S.themeIds.id == theme.id then return S.themeIds end
    local pal = (type(theme.def) == "table") and theme.def.Palette or nil
    local out = { id = theme.id }
    for i = 1, #SKY_PALETTE_ROLES do
        local role = SKY_PALETTE_ROLES[i]
        out[role] = (type(pal) == "table") and CandidateId(pal[role]) or 0
    end
    S.themeIds = out
    return out
end
-- 主题天空色 { r, g, b }（0-255）；主题没配返回 nil
function S.SkyThemeSky()
    local theme = S.SkyTheme()
    local sky = (type(theme.def) == "table") and theme.def.Sky or nil
    if type(sky) ~= "table" then return nil end
    local r, g, b = tonumber(sky[1]), tonumber(sky[2]), tonumber(sky[3])
    if r == nil or g == nil or b == nil then return nil end
    return { r, g, b }
end
-- 把主题的 Nature 覆盖合进自然化参数表（只收数值字段），返回同一张表
function S.SkyThemeNature(themeDef, nat)
    if type(themeDef) ~= "table" or type(themeDef.Nature) ~= "table"
        or type(nat) ~= "table" then return nat end
    for key, value in pairs(themeDef.Nature) do
        if type(value) == "number" then nat[key] = value end
    end
    return nat
end
-- 布局高度偏移（格）：第 i 座岛（1 起，共 n 座）相对基准床行抬高多少。
-- k = 离最近一端的岛距（家岛 0、中央岛最大），左右镜像伙伴同值。
function S.SkyLayoutOffset(themeDef, i, n, up)
    local lay = (type(themeDef) == "table") and themeDef.Layout or nil
    if type(lay) ~= "table" then return 0 end
    local mode = tostring(lay.Heights or "flat")
    local amp = math.floor(tonumber(lay.Amplitude) or 0)
    local count = math.floor(tonumber(n) or 0)
    local idx = math.floor(tonumber(i) or 0)
    if amp <= 0 or count < 3 or idx < 1 or mode == "flat" then return 0 end
    local mid = math.floor(count * 0.5) + 1
    local k = math.min(idx - 1, count - idx)
    local span = mid - 1
    local off = 0
    if mode == "arch" or mode == "valley" then
        if span > 0 then
            off = amp * (k / span)
            if mode == "valley" then off = -off end
        end
    elseif mode == "stagger" then
        if k > 0 then
            off = (k % 2 == 1) and amp or -amp
        end
    end
    if up < 0 then off = -off end
    return off
end
-- 尖底主题在锥形底之外再加长的中央尖刺格数（床行下限要给它留位）；其它底型返回 0
function S.SkySpikeExtra(themeDef)
    local lay = (type(themeDef) == "table") and themeDef.Layout or nil
    if type(lay) ~= "table" or tostring(lay.Bottom or "cone") ~= "spike" then return 0 end
    local extra = math.floor(tonumber(lay.SpikeExtra) or 3)
    if extra < 0 then extra = 0 end
    return extra
end
-- 轮廓改写：在原有随机轮廓（台阶 drop / 厚度 len，列 0..w-1）上套主题的底型与顶型。
-- 随机消耗已在原轮廓里完成，这里只做纯算术。
function S.SkyShapeProfile(themeDef, drop, len, w, d, maxLen)
    local lay = (type(themeDef) == "table") and themeDef.Layout or nil
    if type(lay) ~= "table" or type(drop) ~= "table" or type(len) ~= "table" then return end
    if tostring(lay.Surface or "terrace") == "flat" then
        for j = 0, w - 1 do drop[j] = 0 end
    end
    local bottom = tostring(lay.Bottom or "cone")
    if bottom == "slab" then
        for j = 0, w - 1 do len[j] = d end
    elseif bottom == "spike" then
        local extra = S.SkySpikeExtra(themeDef)
        local midF = (w - 1) * 0.5
        local halfBase = math.max(0.5, (w - 1) * 0.5)
        for j = 0, w - 1 do
            local t = math.abs(j - midF) / halfBase
            if t > 1 then t = 1 end
            local add = math.floor(extra * (1 - t) * (1 - t) + 0.5)
            local l = len[j] + add
            if l > maxLen + extra then l = maxLen + extra end
            len[j] = l
        end
    end
end
-- 双层平台：在岛的平坦区上方 gap 格再挂一条 thick 厚的段（该列所有段之后追加并打 deck 标记）。
-- mirror = true 时按岛内相对列镜像（右半岛与左半伙伴严格对称）。
-- 该列已有段与平台重叠、或平台越出地图时跳过该列。返回铺上的列数
function S.SkyAddDeck(island, shape, rows, up, deck, mirror)
    if type(island) ~= "table" or type(shape) ~= "table"
        or type(deck) ~= "table" then return 0 end
    local hw = math.floor(tonumber(deck.HalfWidth) or 3)
    local gap = math.floor(tonumber(deck.Gap) or 6)
    local thick = math.max(1, math.floor(tonumber(deck.Thick) or 2))
    if hw < 1 or gap < 4 then return 0 end
    local w = shape.w
    local relMid = math.floor((w - 1) * 0.5)
    local lo = math.max(tonumber(shape.platL) or 0, relMid - hw)
    local hi = math.min(tonumber(shape.platR) or (w - 1), relMid + hw)
    if hi - lo + 1 < 3 then return 0 end
    local deckTop = math.floor(tonumber(island.topRow) or 0) + up * gap
    local deckBot = deckTop - up * (thick - 1)
    local loRow = math.min(deckTop, deckBot)
    local hiRow = math.max(deckTop, deckBot)
    if loRow < 1 or hiRow > rows - 2 then return 0 end
    local made = 0 -- 铺上的列数
    for j = lo, hi do
        if mirror == true then j = w - 1 - j end
        local col = math.floor(tonumber(island.colMin) or 0) + j -- 目标列
        if col >= 0 and col <= (tonumber(S.maxCol) or col) then
            local runs = S.runs[col]
            local clash = false
            if type(runs) == "table" then
                for r = 1, #runs do
                    local run = runs[r]
                    local rb = run.startRow - up * (run.len - 1)
                    if math.max(math.min(run.startRow, rb), loRow)
                        <= math.min(math.max(run.startRow, rb), hiRow) then
                        clash = true
                    end
                end
            end
            if not clash then
                local run = S.AddRun(col, deckTop, thick, up)
                if type(run) == "table" then run.deck = true end
                made = made + 1
            end
        end
    end
    return made
end
