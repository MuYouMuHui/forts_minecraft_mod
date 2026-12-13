-- scripts/mobs/animals.lua —— 环境动物：牛 / 猪 / 羊 / 鸡
-- 皮肤由 MC 实体展开图切出的侧视部件拼成（躯干 / 头 / 腿）：
-- 牛猪羊四足（前后各一对，远侧压暗），鸡两条腿。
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
-- 远侧两条腿：排在躯干和近侧腿之后（z 越大越靠后），并向躯干中线收进一点，
-- 贴图另存一份压暗 20% 的，四条腿才分得清谁在远侧。
local Z_LEG_FAR_BACK = -0.24
local Z_LEG_FAR_FRONT = -0.28
local FAR_INSET = 2.5 -- 远侧腿横向收进的 MC 像素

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
-- 腿：h 同时是贴图高度；tuck = 腿顶埋进躯干的高度（MC 像素），
-- 腿绕胯转 30° 时腿顶内侧角会比胯低 w/2*sin30° ≈ 1 像素，不埋进去
-- 就会在躯干下缘露一道三角缝。恒等式：h = bottom + tuck（脚底才在 0）。
-- ★ hp 口径（2026-12-13 按实际每刀伤害复核，见 config/monsters.lua 文件头那张表）：
--   近战实际伤害 = 物品 damage × swordDamageScale(0.55) 取整 → 木剑 2 / 铁剑 3 / 钻石 4，
--   满蓄力弓 5、弩 6、投掷三叉戟 8。据此给被动动物定的带是：
--   **木剑 ≤ 4 刀、铁剑 ≤ 3 刀、满弓 ≤ 2 箭** —— 杀肉不能比打一只僵尸还费劲。
--   鸡 4（2/2/1）、猪 6（3/2/1）、羊 7（4/3/2）、牛 8（4/3/2）现值全部在带内，
--   所以本轮没有改数；要调就动这里，harness/check_mob_hp_budget.py 会一起校验。
local SPECS = {
    cow = {
        name = "Cow", height = 21.5, speed = 0.5, roam = 10, hp = 8,
        body = { cx = -1, bottom = 8.5, w = 18, h = 10 },
        head = { cx = 11, bottom = 12.5, w = 6, h = 9 },
        -- quad = 四条腿（前后各一对，远侧一对更靠后、更暗）
        leg = { cx = 5, backCx = -7, w = 4, h = 10.5, tuck = 2, quad = true },
        -- 掉落（原版口径）：生牛肉 1-3。本模组物品库没有皮革，所以不掉皮革
        loot = { { item = "beef", min = 1, max = 3 } },
    },
    pig = {
        name = "Pig", height = 13, speed = 0.6, roam = 8, hp = 6,
        body = { cx = 0, bottom = 3, w = 16, h = 8 },
        head = { cx = 10.5, bottom = 5, w = 9, h = 8 },
        leg = { cx = 5, backCx = -7, w = 4, h = 5, tuck = 2, quad = true },
        -- 掉落：生猪排 1-3
        loot = { { item = "porkchop", min = 1, max = 3 } },
    },
    sheep = {
        name = "Sheep", height = 18.75, speed = 0.6, roam = 8, hp = 7,
        body = { cx = 0, bottom = 7, w = 19.5, h = 9.5 },
        head = { cx = 10, bottom = 12.75, w = 8, h = 6 },
        -- 腿只画羊毛盖不住的那一段（上半截在羊毛躯干里面）
        leg = { cx = 5, backCx = -7, w = 5, h = 9, tuck = 2, quad = true },
        -- 掉落：生羊肉 1-2 + 白色羊毛 1（羊毛按原版"没剪过毛"的口径必掉一块）
        loot = {
            { item = "mutton", min = 1, max = 2 },
            { item = "white_wool", min = 1, max = 1 },
        },
    },
    chicken = {
        name = "Chicken", height = 16, speed = 0.9, roam = 6, hp = 4,
        body = { cx = 0, bottom = 5, w = 8, h = 6 },
        head = { cx = 5.5, bottom = 9, w = 5, h = 7 },
        leg = { cx = 0.5, backCx = -0.5, w = 1, h = 5, quad = false },
        -- 掉落：生鸡肉 1。物品库没有羽毛（feather 没登记图标），不擅自加新物品
        loot = { { item = "chicken", min = 1, max = 1 } },
    },
}
-- 自然生成时的抽取顺序（固定，各端一致）
A.kinds = { "chicken", "pig", "sheep", "cow" }

local function Num(v, fallback)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    return n
end

-- 前向声明：RandInt 的实现在自然生成那一节，本文件前半段也要用。
local RandInt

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
-- 受伤泛红版：引擎没有运行时染色，只能备一份"同贴图 + 泛色"的特效，
-- 受击后由 rig 的 FlashHurt 短暂换上去（与玩家 hurtEffect 同一套机制）。
local function HurtEffectOf(key, part, flip)
    return MOD_PATH .. "/effects/mob_" .. key .. "_" .. part
        .. (flip and "_flip" or "") .. "_hurt.lua"
end

-- 一份动物皮肤：躯干为根（挂点 = 胯），头挂在躯干顶端，
-- 四足动物前后各两条腿（近 / 远），鸡只有两条。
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
        hurtEffect = HurtEffectOf(key, "body", false),
        hurtMirrorEffect = HurtEffectOf(key, "body", true),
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
        hurtEffect = HurtEffectOf(key, "head", false),
        hurtMirrorEffect = HurtEffectOf(key, "head", true),
    }
    -- far = 远侧腿：换压暗过的贴图，层深更靠后。
    -- 挂点比躯干下缘高 tuck：腿根藏在躯干后面，摆腿时不会从下缘露缝。
    local function LegPart(cx, z, far)
        local part = far and "leg_far" or "leg"
        return {
            parent = "body",
            attach = { ref = "pivot", along = (leg.tuck or 0) * PX,
                lateral = (cx - body.cx) * PX },
            up = false,
            swing = 1,
            len = leg.h * PX,
            w = leg.w * PX,
            z = z,
            effect = EffectOf(key, part, false),
            mirrorEffect = EffectOf(key, part, true),
            hurtEffect = HurtEffectOf(key, part, false),
            hurtMirrorEffect = HurtEffectOf(key, part, true),
        }
    end
    parts.legL = LegPart(leg.backCx, Z_LEG_BACK, false)
    parts.legR = LegPart(leg.cx, Z_LEG_FRONT, false)
    local order = { "body", "legL", "legR", "head" }
    local drawOrder = { "legL", "legR", "body", "head" }
    if leg.quad then
        parts.legLFar = LegPart(leg.backCx + FAR_INSET, Z_LEG_FAR_BACK, true)
        parts.legRFar = LegPart(leg.cx - FAR_INSET, Z_LEG_FAR_FRONT, true)
        order = { "body", "legL", "legR", "legLFar", "legRFar", "head" }
        drawOrder = { "legLFar", "legRFar", "legL", "legR", "body", "head" }
    end
    return {
        id = "animal_" .. key,
        name = s.name,
        height = s.height * PX,
        canvasPx = 128,
        -- 动物不进皮肤面板，也不能顶掉玩家的默认外观
        panelHidden = true,
        parts = parts,
        order = order,
        drawOrder = drawOrder,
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
        { t = 6.5, p = "legL", r = 30, e = "in_out" },
        { t = 13, p = "legL", r = 0, e = "in_out" },
        { t = 19.5, p = "legL", r = -30, e = "in_out" },
        { t = 26, p = "legL", r = 0, e = "in_out" },
        { t = 0, p = "legR", r = 0 },
        { t = 6.5, p = "legR", r = -30, e = "in_out" },
        { t = 13, p = "legR", r = 0, e = "in_out" },
        { t = 19.5, p = "legR", r = 30, e = "in_out" },
        { t = 26, p = "legR", r = 0, e = "in_out" },
        -- 远侧两条腿走对角步：后近 + 前远同相，前近 + 后远同相
        { t = 0, p = "legLFar", r = 0 },
        { t = 6.5, p = "legLFar", r = -30, e = "in_out" },
        { t = 13, p = "legLFar", r = 0, e = "in_out" },
        { t = 19.5, p = "legLFar", r = 30, e = "in_out" },
        { t = 26, p = "legLFar", r = 0, e = "in_out" },
        { t = 0, p = "legRFar", r = 0 },
        { t = 6.5, p = "legRFar", r = 30, e = "in_out" },
        { t = 13, p = "legRFar", r = 0, e = "in_out" },
        { t = 19.5, p = "legRFar", r = -30, e = "in_out" },
        { t = 26, p = "legRFar", r = 0, e = "in_out" },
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
    local keys = {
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
    }
    if s.leg.quad then
        -- 远侧腿跟着同侧近腿一起折，免得倒地后还有两条腿站着
        local far = {
            { "legLFar", 88, 90 },
            { "legRFar", -88, -90 },
        }
        for i = 1, #far do
            keys[#keys + 1] = { t = 0, p = far[i][1], r = 0 }
            keys[#keys + 1] = { t = 14, p = far[i][1], r = far[i][2], e = "out" }
            keys[#keys + 1] = { t = 30, p = far[i][1], r = far[i][3] }
        end
    end
    RegAnim("animal_die_" .. key, 30, false, keys)
end

local function RegisterMob(key, s)
    if type(MCFMob) ~= "table" or type(MCFMob.Register) ~= "function" then return nil end
    return MCFMob.Register("animal_" .. key, {
        name = s.name,
        skin = "animal_" .. key,
-- 血量按种类给（2026-12-08 用户反馈"动物血太厚"）：原来统一 10 点，
-- 玩家空手一下 1 点要打十下。现在牛 8 / 羊 7 / 猪 6 / 鸡 4，
-- 空手大约 4~8 下、铁剑 1~2 下，与原版"随手打两只带肉走"的手感一致。
        hp = s.hp or 8,
        team = nil,
        hostile = false,
        behavior = "animal",
        wander = true,
        speed = s.speed,
        attackDamage = 0,
        -- 活动范围 = 自己出生点附近的一片草地；下坡上限比村民小，免得集体跳崖
        roamRange = s.roam or 8,
        stepDownCells = 3,
        -- 掉落表：{ { item=, min=, max= } }，由 mobs.Update 末尾的掉落轮确定性结算
        -- （数量从 rec.seq 推导，绝不用 math.random，各端必须掉一样的东西）
        loot = s.loot,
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

-- = 手动生成（T 键） =========================================================
-- 发起点只算落点、发共同事件；抽签放进事件里做 —— 各端事件次序与共享随机池游标
-- 都相同，取值必然相同，所以不需要房主独占，也不会各生一只。
A.MANUAL_CAP = 40 -- 手动生成上限（自然生成只到 CAP）
A.MANUAL_GAP = 4 -- 两次手动生成的最小间隔（共同帧）

-- 某一格的实心顶面（世界 y）：半格方块（床 / 台阶）按真实碰撞面上沿算
-- 这一列最上面的实心顶面（世界 y）：从世界顶端往下扫第一块实心方块，
-- 也就是玩家在屏幕上看到的那层地面（浮空平台 / 树冠也算）。
-- 复用世界层现成的地表查询：行号是从**顶部**往下数的，手写扫描很容易扫反，
-- 扫反了会落到这一列最底下的实心块上（动物被埋进地里，屏幕上什么都没有）。
local function SurfaceYAtWorld(x)
    local rows, top = 0, 0
    if type(Grid) == "table" and type(Grid.Grid) == "table" then
        rows = math.floor(tonumber(Grid.Grid.rows) or 0)
        top = (tonumber(Grid.Grid.originY) or 0) + 1
    end
    local span = rows + 2
    if type(mcf_api_SurfaceAtWorld) == "function" then
        local ok, y = MCF_Invoke(mcf_api_SurfaceAtWorld, x, top, span)
        if ok and tonumber(y) ~= nil then return tonumber(y) end
    end
    if type(mcf_api_GroundSurfaceAtWorld) == "function" then
        local ok, y = MCF_Invoke(mcf_api_GroundSurfaceAtWorld, x, top, span, 3)
        if ok and tonumber(y) ~= nil then return tonumber(y) end
    end
    return nil
end

-- T 键发起点：X 取鼠标（格中心，免得贴边生成），Y 取这一列的地表。
-- 只发最终落点、收端不重算地形 —— 各端方块表万一差半帧，重算就会落在不同高度。
function A.ManualSpawnFromMouse()
    if type(Grid) ~= "table" or type(Grid.Grid) ~= "table" then return false end
    local gg = Grid.Grid
    if type(gg.MouseWorld) ~= "function" or type(gg.CellFromWorld) ~= "function" then
        return false
    end
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    local wx, wy = gg.MouseWorld()
    if wx == nil then return false end
    local col, row = gg.CellFromWorld(wx, wy or 0)
    if col == nil then return false end
    -- 镜头拉到世界外时夹回有效列：仍然按"这一列的 X"生成，不因为差半格就什么都不做
    if type(gg.InRange) == "function" and gg.InRange(col, tonumber(row) or 0) ~= true
        and type(gg.ClampCol) == "function" then
        col = gg.ClampCol(col)
    end
    local unit = CellSize()
    local originX = tonumber(gg.originX) or 0
    local x = originX + (col + 0.5) * unit
    local topY = nil
    if dim ~= 0 and type(Blocks) == "table" and type(Blocks.WithViewDim) == "function" then
        local ok, out = pcall(Blocks.WithViewDim, dim, function() return SurfaceYAtWorld(x) end)
        if ok then topY = out end
    else
        topY = SurfaceYAtWorld(x)
    end
    if topY == nil then
        LogLine("manual spawn refused: no solid block in column " .. tostring(col))
        return false
    end
    local packet = tostring(dim) .. "|" .. tostring(math.floor(x))
        .. "|" .. tostring(math.floor(topY))
    if type(Grid.Api) ~= "table" or type(Grid.Api.SendEventLater) ~= "function" then
        LogLine("manual spawn refused: sync layer missing")
        return false
    end
    if Grid.Api.SendEventLater("MCF_SpawnAnimal", packet, MCF_Target("_mcf")) ~= true then
        LogLine("manual spawn refused: event queue full")
        return false
    end
    return true
end

-- 共同事件入口（根 script.lua 的 MCF_SpawnAnimal 转进来）：params = "dim|x|y"
-- 各端同帧执行，抽签走共享随机池，写同一份 data。
function A.OnSpawnEvent(packet)
    if type(data) ~= "table" then return false end
    local ds, xs, ys = tostring(packet or ""):match("^(%d+)|(%-?%d+)|(%-?%d+)$")
    if ds == nil or xs == nil or ys == nil then return false end
    local dim = math.floor(tonumber(ds) or 0)
    local x = math.floor(tonumber(xs) or 0)
    local y = math.floor(tonumber(ys) or 0)
    local box = data.mcfAnimals
    if type(box) ~= "table" then
        box = { nextFrame = 0 }
        data.mcfAnimals = box
    end
    -- 节流挂在共同帧上：连按 T 不会一按一串，两端读的是同一个帧号
    local f = math.floor(tonumber(data.mcfFrame) or 0)
    if box.manualFrame ~= nil
        and (f - math.floor(tonumber(box.manualFrame) or 0)) < A.MANUAL_GAP then
        return false
    end
    if A.Count() >= A.MANUAL_CAP then
        LogLine("manual spawn refused: cap " .. tostring(A.MANUAL_CAP))
        return false
    end
    box.manualFrame = f
    local kind = A.kinds[RandInt(1, #A.kinds)] or "cow"
    local dir = (RandInt(1, 2) == 1) and 1 or -1
    local rec = A.SpawnAt(kind, x, y, { facing = dir, dim = dim })
    if rec == nil then return false end
    rec.dir = dir
    LogLine("manual spawn " .. tostring(kind) .. " id=" .. tostring(rec.id)
        .. " dim=" .. tostring(dim)
        .. " x=" .. string.format("%.0f", x) .. " y=" .. string.format("%.0f", y))
    return true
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

--  这一格算不算草皮：交给方块系统的正规接口（群系草块只写 grass = true，
--  名字各不相同，按名字硬比会漏掉大半）；接口不在时退回字段判定。
local function IsGrassBlock(id)
    if type(Blocks) ~= "table" then return false end
    if type(Blocks.IsGrassType) == "function" then
        local ok, yes = pcall(Blocks.IsGrassType, id)
        if ok and yes ~= nil then return yes == true end
    end
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    if type(def) ~= "table" then return false end
    return def.grass == true or def.name == "grass" or def.category == "grass"
end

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
        --  行号从顶部往下数：从 row 0 开始找第一块实心才是"这一列的地表"。
        --  反过来扫（rows-1 -> 0）会先撞到最底下的实心块，草皮判定永远不成立。
        for row = 0, rows - 1 do
            if Blocks.IsSolid(col, row) then
                top = row
                break
            end
        end
        if top ~= nil and IsGrassBlock(Blocks.At(col, top)) then
            local y = Blocks.SolidTopY(top, Blocks.SolidHeight(col, top), up)
            if y ~= nil then
                list[#list + 1] = {
                    x = originX + (col + 0.5) * unit,
                    y = y,
                }
            end
        end
    end
    return list
end

--  调试 / 离线测试入口：直接取这张图的草地落点（不走 TTL 缓存）
function A.ScanGrass()
    local ok, list = pcall(function() return WithDim0(ScanGrass) end)
    return (ok and type(list) == "table") and list or {}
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

function RandInt(lo, hi)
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