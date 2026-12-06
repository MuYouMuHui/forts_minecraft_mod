-- scripts/mobs/animals.lua —— 环境动物：牛 / 猪 / 羊 / 鸡
-- 皮肤由 MC 实体展开图切出的侧视部件拼成（躯干 / 头 / 两条腿）：
-- 贴图 19 倍最近邻，特效 length = 部件高度（格），1 MC 像素 = 1/16 格。
-- 生成 / 物理 / 渲染全部复用 MCFMob，本文件只做皮肤、动画、属性与自然生成。
MCFAnimals = MCFAnimals or {}
local A = MCFAnimals

local MOD_PATH = MCF_SID.ModPath
local PX = 1 / 16 -- 1 MC 模型像素 = 1/16 格
-- 层深：数值越小越靠前。头在躯干前面（低头时不会插进躯干），
-- 腿在躯干后面（迈步时腿根被躯干盖住）。
local Z_BODY = -0.44
local Z_HEAD = -0.54
local Z_LEG_BACK = -0.30
local Z_LEG_FRONT = -0.36

-- 自然生成参数：全图上限 / 开局先撒几只 / 补生成间隔（帧）/
-- 两只之间至少隔几格 / 草方块落点表多久重扫一次（帧）
A.CAP = 12
A.INITIAL = 4
A.GAP_FRAMES = 250
A.MIN_GAP = 3
A.SCAN_TTL = 400

-- 部件几何，全部按 MC 模型像素写：
-- cx = 侧视图里的水平中心（屏幕 x = -Z），bottom = 部件下边缘的 y，
-- h / w = 部件高度 / 宽度。数值与切图脚本输出的 bbox 一致。
local SPECS = {
    cow = {
        name = "Cow", height = 25, speed = 0.5, roam = 10,
        body = { cx = -1, bottom = 12, w = 18, h = 10 },
        head = { cx = 11, bottom = 16, w = 6, h = 9 },
        leg = { cx = 5, backCx = -7, w = 4, h = 12 },
    },
    pig = {
        name = "Pig", height = 16, speed = 0.6, roam = 8,
        body = { cx = 0, bottom = 6, w = 16, h = 8 },
        head = { cx = 10.5, bottom = 8, w = 9, h = 8 },
        leg = { cx = 5, backCx = -7, w = 4, h = 6 },
    },
    sheep = {
        name = "Sheep", height = 22, speed = 0.6, roam = 8,
        body = { cx = 0, bottom = 10.25, w = 19.5, h = 9.5 },
        head = { cx = 10, bottom = 16, w = 8, h = 6 },
        -- 腿只画羊毛盖不住的那一段（上半截在羊毛躯干里面）
        leg = { cx = 5, backCx = -7, w = 5, h = 10.25 },
    },
    chicken = {
        name = "Chicken", height = 16, speed = 0.9, roam = 6,
        body = { cx = 0, bottom = 5, w = 8, h = 6 },
        head = { cx = 5.5, bottom = 9, w = 5, h = 7 },
        leg = { cx = 0.5, backCx = -0.5, w = 1, h = 5 },
    },
}
-- 自然生成时的抽取顺序（固定，各端一致）
A.kinds = { "chicken", "pig", "sheep", "cow" }

local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end

local function CellSize()
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        local n = tonumber(Grid.Grid.cellSize)
        if n ~= nil and n > 0 then return n end
    end
    return 128
end

local function UpSign()
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil and tonumber(sign) ~= 0 then return tonumber(sign) end
    end
    return 1
end

-- 只写 log.txt 的 ASCII 日志（Log 不允许中文）
local function LogLine(text)
    local msg = "[MCF.Animals] " .. tostring(text)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, msg)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, msg)
    end
end

local function EffectOf(key, part, flip)
    return MOD_PATH .. "/effects/mob_" .. key .. "_" .. part
        .. (flip and "_flip" or "") .. ".lua"
end

-- 一份动物皮肤：躯干为根（挂点 = 胯），头挂在躯干顶端，两条腿挂在胯上。
-- 头与躯干都带镜像贴图：侧视图本身左右不对称，面朝左必须换图。
local function BuildSkin(key, s)
    local body, head, leg = s.body, s.head, s.leg
    local parts = {}
    parts.body = {
        parent = nil,
        pivot = { x = body.cx * PX, y = body.bottom * PX },
        up = true,
        len = body.h * PX,
        w = body.w * PX,
        z = Z_BODY,
        effect = EffectOf(key, "body", false),
        mirrorEffect = EffectOf(key, "body", true),
    }
    parts.head = {
        parent = "body",
        attach = {
            ref = "top",
            -- 头的下边缘相对躯干顶端的高度差（负 = 往下压，脖子不必留缝）
            along = (head.bottom - (body.bottom + body.h)) * PX,
            -- 头中心相对躯干中心的前后偏移（正 = 朝脸的方向）
            lateral = (head.cx - body.cx) * PX,
        },
        up = true,
        len = head.h * PX,
        w = head.w * PX,
        z = Z_HEAD,
        effect = EffectOf(key, "head", false),
        mirrorEffect = EffectOf(key, "head", true),
    }
    local function LegPart(cx, z)
        return {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = (cx - body.cx) * PX },
            up = false,
            swing = 1,
            len = leg.h * PX,
            w = leg.w * PX,
            z = z,
            effect = EffectOf(key, "leg", false),
            mirrorEffect = EffectOf(key, "leg", true),
        }
    end
    parts.legL = LegPart(leg.backCx, Z_LEG_BACK)
    parts.legR = LegPart(leg.cx, Z_LEG_FRONT)
    return {
        id = "animal_" .. key,
        name = s.name,
        height = s.height * PX,
        canvasPx = 128,
        -- 动物不进皮肤面板，也不能顶掉玩家的默认外观
        panelHidden = true,
        parts = parts,
        order = { "body", "legL", "legR", "head" },
        drawOrder = { "legL", "legR", "body", "head" },
    }
end

-- 动画：待机呼吸 / 四条腿交替走 / 侧倒死亡。角度单位是度，正 = 迈向前方。
local function RegAnim(name, T, lp, keys)
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterAnim) ~= "function" then return end
    MCFMob.RegisterAnim(name, { n = name, T = T, lp = lp == true, keys = keys })
end

local function BuildAnims()
    RegAnim("animal_idle", 110, true, {
        { t = 0, p = "body", y = 0 },
        { t = 26, p = "body", y = 0.006, e = "in_out" },
        { t = 55, p = "body", y = 0.011, e = "in_out" },
        { t = 82, p = "body", y = 0.005, e = "in_out" },
        { t = 110, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 34, p = "head", r = 1.6, e = "in_out" },
        { t = 72, p = "head", r = -1.2, e = "in_out" },
        { t = 110, p = "head", r = 0, e = "in_out" },
    })
    RegAnim("animal_walk", 26, true, {
        { t = 0, p = "legL", r = 0 },
        { t = 6.5, p = "legL", r = 24, e = "in_out" },
        { t = 13, p = "legL", r = 0, e = "in_out" },
        { t = 19.5, p = "legL", r = -24, e = "in_out" },
        { t = 26, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 6.5, p = "legR", r = -24, e = "in_out" },
        { t = 13, p = "legR", r = 0, e = "in_out" },
        { t = 19.5, p = "legR", r = 24, e = "in_out" },
        { t = 26, p = "legR", r = 0, e = "in_out" },
        -- 每一步一次下沉，重心低一点才像四足动物
        { t = 0, p = "body", y = 0 },
        { t = 6.5, p = "body", y = -0.012, e = "in_out" },
        { t = 13, p = "body", y = 0, e = "in_out" },
        { t = 19.5, p = "body", y = -0.012, e = "in_out" },
        { t = 26, p = "body", y = 0, e = "in_out" },
        { t = 0, p = "head", r = 0 },
        { t = 6.5, p = "head", r = 1.4, e = "in_out" },
        { t = 13, p = "head", r = 0, e = "in_out" },
        { t = 19.5, p = "head", r = 1.4, e = "in_out" },
        { t = 26, p = "head", r = 0, e = "in_out" },
    })
end

-- 死亡：躯干整体下落，四条腿折平贴地，头低垂。
-- 落点让折平的腿等于"贴图厚度的一半"，腿就不会扎进地面。
local function RegDie(key, s)
    local drop = -(s.leg.h - s.leg.w * 0.5) * PX
    RegAnim("animal_die_" .. key, 30, false, {
        { t = 0, p = "body", y = 0 },
        { t = 4, p = "body", y = 0.012, e = "out" },
        { t = 14, p = "body", y = drop, e = "in" },
        { t = 30, p = "body", y = drop },
        { t = 0, p = "head", r = 0 },
        { t = 14, p = "head", r = -13, e = "out" },
        { t = 30, p = "head", r = -15 },
        { t = 0, p = "legL", r = 0 },
        { t = 14, p = "legL", r = 88, e = "out" },
        { t = 30, p = "legL", r = 90 },
        { t = 0, p = "legR", r = 0 },
        { t = 14, p = "legR", r = -88, e = "out" },
        { t = 30, p = "legR", r = -90 },
    })
end

local function RegisterMob(key, s)
    if type(MCFMob) ~= "table" or type(MCFMob.Register) ~= "function" then return nil end
    return MCFMob.Register("animal_" .. key, {
        name = s.name,
        skin = "animal_" .. key,
        hp = 10,
        team = nil,
        hostile = false,
        behavior = "animal",
        wander = true,
        speed = s.speed,
        attackDamage = 0,
        -- 活动范围 = 自己出生点附近的一片草地；下坡上限比村民小，免得集体跳崖
        roamRange = s.roam or 8,
        stepDownCells = 3,
        anims = {
            idle = "animal_idle",
            walk = "animal_walk",
            die = "animal_die_" .. key,
        },
    })
end

local built = false
-- 皮肤与实体注册。皮肤注册表由人物模块在更晚的装载阶段建好，
-- 所以这里只做幂等重试，由物理帧调用，不在装载期强依赖。
function A.Ensure()
    if type(MCFMob) ~= "table" or type(MCFMob.RegisterSkin) ~= "function" then return false end
    if type(MCFActors) ~= "table" or type(MCFActors.Skin) ~= "table"
        or type(MCFActors.Anim) ~= "table" then
        return false
    end
    -- 注册表被脚本重载重建过就整批补回来
    if built and MCFActors.Skin.Get("animal_cow") ~= nil then return true end
    built = true
    BuildAnims()
    if type(MCFMob.RegisterBehavior) == "function" then
        MCFMob.RegisterBehavior("animal", A.Behavior)
    end
    for key, s in pairs(SPECS) do
        local skin = MCFMob.RegisterSkin("animal_" .. key, BuildSkin(key, s))
        if skin == nil then
            LogLine("skin register failed key=" .. tostring(key))
        end
        RegDie(key, s)
        RegisterMob(key, s)
    end
    LogLine("registered animals=" .. tostring(#A.kinds))
    return true
end

-- = 生成 =====================================================================

-- 生成一只动物：kind 认 "cow" / "pig" / "sheep" / "chicken"，也认完整实体 id。
-- x / y 是世界坐标（脚底中心），opts 原样转给 MCFMob.Spawn。
function A.SpawnAt(kind, x, y, opts)
    if type(MCFMob) ~= "table" or type(MCFMob.Spawn) ~= "function" then return nil end
    local name = tostring(kind or "")
    local key = string.gsub(name, "^animal_", "")
    if SPECS[key] == nil then return nil end
    A.Ensure()
    local call = {}
    if type(opts) == "table" then
        for k, v in pairs(opts) do call[k] = v end
    end
    if call.tag == nil then call.tag = "animal" end
    if call.dim == nil then call.dim = 0 end
    local ok, rec = MCF_Invoke(MCFMob.Spawn, "animal_" .. key, x, y, call)
    if not ok or type(rec) ~= "table" then return nil end
    return rec
end

-- = 游荡 =====================================================================

-- 动物行为：低头吃草（静止）与慢走交替，走到活动范围边缘就掉头，
-- 被墙挡住 / 前面落差太大也掉头并停一会儿。只写"想走到哪"，
-- 台阶、重力、卡模纠正全部交给 MCFMob 的物理。
function A.Behavior(rec, def, env)
    local unit = tonumber(env.unit) or CellSize()
    local f = tonumber(env.frame) or 0
    local seq = tonumber(rec.seq) or 0
    if (tonumber(def.speed) or 0) <= 0 then
        rec.anim = def.anims.idle
        return
    end
    -- 物理这一帧没推进（撞墙 / 台阶太高 / 前方是深坑）：掉头 + 歇一下
    if (tonumber(rec.stuck) or 0) >= 2 then
        rec.stuck = 0
        rec.dir = -(tonumber(rec.dir) or 1)
        rec.idleUntil = f + 24 + seq % 24
    end
    if rec.idleUntil ~= nil and f < rec.idleUntil then
        rec.anim = def.anims.idle
        return
    end
    rec.idleUntil = nil
    -- 走和停各占一半：周期按 seq 错开，一群动物不会整齐划一地走
    local period = 240
    local phase = math.floor((f + seq * 53) % period)
    if phase >= 120 then
        rec.anim = def.anims.idle
        return
    end
    -- 每个周期开头有机会换个方向，免得永远在两点之间来回
    if phase == 0 then
        local cycle = math.floor((f + seq * 53) / period)
        if (cycle + seq) % 3 == 0 then
            rec.dir = -(tonumber(rec.dir) or 1)
        end
    end
    local dir = tonumber(rec.dir) or 1
    local step = def.speed * unit / 25
    local nx = rec.x + dir * step
    -- 到活动范围边缘先转向再走，避免被 ClampHome 夹在原地反复磨
    local roam = tonumber(def.roamRange) or 0
    if roam > 0 then
        local lim = roam * unit
        if nx > rec.homeX + lim then
            dir = -1
            nx = rec.x - step
        elseif nx < rec.homeX - lim then
            dir = 1
            nx = rec.x + step
        end
    end
    rec.dir = dir
    rec.facing = dir
    rec.wantX = nx
    rec.anim = def.anims.walk
end

-- 存活的动物数量（含各维度）
function A.Count()
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return 0 end
    local n = 0
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.tag == "animal" and rec.alive == true then
            n = n + 1
        end
    end
    return n
end

-- = 自然生成 =================================================================

-- 地形探针一律在主世界跑：客户端可能正看着别的维度
local function WithDim0(fn)
    if type(Blocks) ~= "table" or type(Blocks.SetViewDim) ~= "function" then return fn() end
    if Blocks.viewDim == 0 then return fn() end
    if type(Blocks.WithViewDim) ~= "function" then return nil end
    local ok, out = pcall(Blocks.WithViewDim, 0, fn)
    if not ok then return nil end
    return out
end

-- 草方块落点表：每一列从顶往下找第一块实心，是草块就记一个落点。
-- 和树苗落在草地上的判定一致：只看这一列最上面那块实心方块。
-- 挖填方块后按 TTL 重扫，不是每帧算。
local grassCache = { frame = -1e12, list = {} }

local function ScanGrass()
    if type(Blocks) ~= "table" or type(Blocks.IsSolid) ~= "function"
        or type(Blocks.At) ~= "function" or type(Blocks.SolidTopY) ~= "function" then
        return {}
    end
    local gg = Grid.Grid
    local cols = tonumber(gg.columns) or 0
    local rows = tonumber(gg.rows) or 0
    local unit = CellSize()
    local up = UpSign()
    local originX = tonumber(gg.originX) or 0
    local list = {}
    for col = 0, cols - 1 do
        local top = nil
        for row = rows - 1, 0, -1 do
            if Blocks.IsSolid(col, row) then
                top = row
                break
            end
        end
        if top ~= nil then
            local id = Blocks.At(col, top)
            local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
            local name = def and def.name
            if def ~= nil and (def.category == "grass" or def.grass == true
                or name == "grass") then
                local y = Blocks.SolidTopY(top, Blocks.SolidHeight(col, top), up)
                if y ~= nil then
                    list[#list + 1] = {
                        x = originX + (col + 0.5) * unit,
                        y = y,
                    }
                end
            end
        end
    end
    return list
end

local function GrassCells(frame)
    local f = math.floor(Num(frame, 0))
    if f - grassCache.frame >= A.SCAN_TTL then
        grassCache.frame = f
        local ok, list = pcall(function() return WithDim0(ScanGrass) end)
        grassCache.list = (ok and type(list) == "table") and list or {}
    end
    return grassCache.list
end

-- 离已有动物太近就不选，避免几只叠在同一块草上
local function FarFromAnimals(x, unit)
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return true end
    local minGap = A.MIN_GAP * unit
    for _, rec in pairs(list) do
        if type(rec) == "table" and rec.tag == "animal" and rec.alive == true then
            local rx = tonumber(rec.x)
            if rx ~= nil and math.abs(rx - x) < minGap then return false end
        end
    end
    return true
end

-- 只有房主抽签与生成：data 由引擎同步给各端，避免多端各生一只
local function IsHost()
    if type(GetLocalClientIndex) ~= "function" then return true end
    local ok, value = MCF_Invoke(GetLocalClientIndex)
    if not ok or tonumber(value) == nil then return true end
    return math.floor(tonumber(value)) == 0
end

local function RandInt(lo, hi)
    if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
        local ok, got = pcall(MCFRandPool.TakeInt, lo, hi)
        if ok and tonumber(got) ~= nil then return math.floor(tonumber(got)) end
    end
    return math.floor((lo + hi) * 0.5)
end

-- 在草方块上放一只；没有合适落点返回 nil
local function SpawnOnGrass(frame)
    local cells = GrassCells(frame)
    local n = #cells
    if n == 0 then return nil end
    local unit = CellSize()
    for _ = 1, 8 do
        local cell = cells[RandInt(1, n)]
        if cell ~= nil and FarFromAnimals(cell.x, unit) then
            local kind = A.kinds[RandInt(1, #A.kinds)] or "cow"
            local dir = (RandInt(1, 2) == 1) and 1 or -1
            local rec = A.SpawnAt(kind, cell.x, cell.y, { facing = dir })
            if rec ~= nil then
                rec.dir = dir
                LogLine("spawn " .. tostring(kind) .. " id=" .. tostring(rec.id)
                    .. " x=" .. string.format("%.0f", cell.x)
                    .. " y=" .. string.format("%.0f", cell.y))
                return rec
            end
        end
    end
    return nil
end

-- 物理帧：全图任意草方块上补生成，数量到上限就停。
-- 只有房主抽签与生成，data 由引擎同步给各端，避免多端各生一只。
function A.Update(frame)
    if not A.Ensure() then return end
    if type(data) ~= "table" then return end
    local box = data.mcfAnimals
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfAnimals = box
    end
    local f = math.floor(Num(frame, 0))
    local host = IsHost()
    if host and f % 100 == 0 then A.Sweep(f) end
    if f < Num(box.nextFrame, 0) then return end
    if not host then return end
    -- 地形还没就绪就下一帧再看：计时不为空等买单
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" or Grid.Grid.ready ~= true then return end
    -- 排下一帧，之后任何一步不成立都不会每帧重试
    box.nextFrame = f + A.GAP_FRAMES
    local alive = A.Count()
    if alive >= A.CAP then return end
    -- 开局先把一批撒到全图草地上，之后每次按间隔补一只
    local want = 1
    if box.seeded ~= true then
        box.seeded = true
        want = A.INITIAL
    end
    if want > A.CAP - alive then want = A.CAP - alive end
    for _ = 1, want do
        if SpawnOnGrass(f) == nil then break end
    end
end

-- 死亡记录回收：表现层播完倒地位移后删掉，避免共享表里越积越多
function A.Sweep(frame)
    local list = (type(data) == "table" and type(data.mcfMobs) == "table")
        and data.mcfMobs.list or nil
    if type(list) ~= "table" then return end
    local f = math.floor(Num(frame, 0))
    local drop = nil
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.tag == "animal" and rec.alive ~= true then
            if rec.diedFrame == nil then
                rec.diedFrame = f
            elseif f - rec.diedFrame > 200 then
                drop = drop or {}
                drop[#drop + 1] = id
            end
        end
    end
    if drop == nil then return end
    for i = 1, #drop do
        if type(MCFMob) == "table" and type(MCFMob.Despawn) == "function" then
            MCF_Invoke(MCFMob.Despawn, drop[i])
        end
    end
end

LogLine("module loaded kinds=" .. tostring(#A.kinds) .. " cap=" .. tostring(A.CAP))