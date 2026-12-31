-- parts：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.actor_rig -- 本机模块上下文
-- rig/actor.lua —— 一个人物实例：状态机 + 正向运动学 + 特效摆位
MCFActors = MCFActors or {}
MCFActors.Actor = {}
__MCF_SCOPE.Actor = MCFActors.Actor
__MCF_SCOPE.Rig = MCFActors.Rig
__MCF_SCOPE.Skin = MCFActors.Skin
__MCF_SCOPE.Anim = MCFActors.Anim
-- 动画表的帧率：defs.lua 里的 length / t 都是 60fps 的显示帧
__MCF_SCOPE.DEFAULT = {
    ANIM_FPS = 60,
    UNIT = 128,  -- 1 格 = 多少世界单位（拿不到网格时兜底）
    IDLE_SPEED = 0.35,  -- 待机 -> 走路 的速度阈值（格/秒）
    RUN_SPEED = 2.2,  -- 走路 -> 奔跑 的速度阈值（格/秒）
    MOVE_EPS = 0.1,  -- 判定"在移动"的速度阈值（格/秒）
    WALK_ANIM_SCALE = 1.2,  -- walk 动画速度 = 实际速度 / 它
    RUN_ANIM_SCALE = 2.6,  -- run 动画速度 = 实际速度 / 它
    CROUCH_ANIM_SCALE = 1.2,  -- crouch_walk 动画速度 = 实际速度 / 它
    ANIM_SPEED_MIN_WALK = 0.6,
    ANIM_SPEED_MAX_WALK = 1.8,
    ANIM_SPEED_MIN_RUN = 1.0,
    ANIM_SPEED_MAX_RUN = 2.2,
-- 挥砍动画播放倍速（见 config.lua 的同名项注释）
    ANIM_SWING_SPEED = 1.35,
-- 液体（水/岩浆）里不播游泳动作，改播"放慢的普通行走"，
-- 这个系数乘在算好的动画播放速度上（0.55 = 慢一半多一点）。
    LIQUID_ANIM_SCALE = 0.55,
}
MCFActors.ActorSettings = MCFActors.ActorSettings or {}
for k, v in pairs(__MCF_SCOPE.DEFAULT) do
    if MCFActors.ActorSettings[k] == nil then MCFActors.ActorSettings[k] = v end
end
-- 从 config.lua（MCFActors.Settings.Actor）读一次，可缺省
function MCFActors.Actor.ApplySettings(t)
    t = t or {}
    local S = MCFActors.ActorSettings
    for k in pairs(__MCF_SCOPE.DEFAULT) do
        local v = tonumber(t[k])
        if v ~= nil then S[k] = v end
    end
    if S.ANIM_FPS <= 0 then S.ANIM_FPS = __MCF_SCOPE.DEFAULT.ANIM_FPS end
    if S.UNIT <= 0 then S.UNIT = __MCF_SCOPE.DEFAULT.UNIT end
    return S
end
function __MCF_SCOPE.Setting(k)
    local v = MCFActors.ActorSettings[k]
    if type(v) ~= "number" then return __MCF_SCOPE.DEFAULT[k] end
    return v
end
-- 当前生效值（config.lua 的 Settings.Actor 段改过之后，这里读到的就是新值）
function __MCF_SCOPE.AnimFps() return __MCF_SCOPE.Setting("ANIM_FPS") end
-- 1 格 = 多少世界单位（兜底值，和 Grid.config.CellSize 一致）——每次现取，
-- 这样 config.lua 改了 UNIT 也能生效
function __MCF_SCOPE.DefaultUnit() return __MCF_SCOPE.Setting("UNIT") end
-- 小工具
-- 夹紧到 [lo, hi]
function __MCF_SCOPE.Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
-- 把角度折算到 (-180, 180]，用于头部朝向的插值（避免 179 -> -179 时绕大圈）
function __MCF_SCOPE.Wrap180(a)
    if a ~= a then return 0 end
    while a > 180 do a = a - 360 end
    while a <= -180 do a = a + 360 end
    return a
end
-- atan2 兜底：Lua 5.1 标准库有 math.atan2，但个别沙盒会裁掉；裁掉时自己算
function __MCF_SCOPE.Atan2(y, x)
    if type(math.atan2) == "function" then
        return math.atan2(y, x)
    end
    if x > 0 then return math.atan(y / x) end
    if x < 0 then
        if y >= 0 then return math.atan(y / x) + math.pi end
        return math.atan(y / x) - math.pi
    end
    if y > 0 then return math.pi * 0.5 end
    if y < 0 then return -math.pi * 0.5 end
    return 0
end
-- 附魔叠层所在模组根：优先用 _MCF_enchant 装载时上报的真实根（工坊编号 / 本地
-- 目录都对得上），没有上报再按路径层解析 _MCF_enchant，拿不到才按同级目录兜底。
-- ★ 不缓存"本地目录"形态：工坊订阅版第一次解析时目标可能还没激活，一旦把
--   "mods/_MCF_enchant" 锁进局部变量，纯净工坊安装（没有这个本地文件夹）
--   整局都 spawn 不出叠层特效 —— 玩家实体上永远看不到附魔遮罩。
function __MCF_SCOPE.GlintRoot()
-- 附魔模组自报的根路径是实际文件系统目录（工坊是 ../../../workshop/...），
-- 优先用它，路径最直接。
    if type(mcf_glint_root) == "function" then
        local ok, root = pcall(mcf_glint_root)
        if ok and type(root) == "string" and root ~= "" then
            return root
        end
    end
    local script = nil
    if type(MCF_Target) == "function" then script = MCF_Target("_mcf_enchant") end
    local root = nil
    if type(script) == "string" and script ~= "" then
        root = string.gsub(script, "/script%.lua$", "")
        local id = string.match(script, "mods/(%d+)/script%.lua$")
            or string.match(script, "^(%d+)/script%.lua$")
        if id ~= nil then
-- 编号形态：取 _MCF 所在父目录拼真实同级目录（工坊是
-- ../../../workshop/content/410900/<id>），不要直接拿 mods/<id> 当特效根。
            local sid = __MCF_SCOPE.sidInstance or MCF_SID
            local base = sid and sid.ModPath or ""
            local parent = string.gsub(base, "/[^/]+$", "")
            if parent ~= "" then root = parent .. "/" .. id end
        end
    end
-- 还没探通时返回临时兜底但不缓存，下一帧拿到自报根 / 编号路径后自动换回。
    if root == nil or root == script or root == "" then
        local sid = __MCF_SCOPE.sidInstance or MCF_SID
        local base = sid and sid.ModPath or ""
        root = string.gsub(base, "/[^/]+$", "") .. "/_MCF_enchant"
    end
    return root
end
-- 附魔叠层特效路径：特效与贴图都在 _MCF_enchant 的 effects/ 下，用模组根拼接
function __MCF_SCOPE.GlintEffect(key, mirror)
    if type(key) ~= "string" or key == "" then return nil end
    local file = "effects/glint_" .. key .. (mirror and "_flip" or "") .. ".lua"  -- 目标模组内相对路径
    return __MCF_SCOPE.GlintRoot() .. "/" .. file
end
-- 手持物 -> 世界模型叠层类型；只列真正有独立手持模型的类型
__MCF_SCOPE.heldGlintKeyCache = {}
function __MCF_SCOPE.HeldGlintKey(item)
    item = type(item) == "string" and item or ""
    if item == "" then return nil end
    local cache = __MCF_SCOPE.heldGlintKeyCache
    local hit = cache[item]
    if hit ~= nil then
        if hit == false then return nil end
        return hit
    end
-- 工坊编号 / 外部模组常用 "命名空间:物品名" 注册（"3850058325:sword"）。
-- 遮罩按类型后缀判定，必须用去命名空间后的基础名，否则整类物品都不叠遮罩。
    local base = item
    if type(MCF_ItemBase) == "function" then base = MCF_ItemBase(item) end
    if base == "" then base = item end
    local key = nil
    if string.find(base, "^ench_book_", 1) ~= nil then key = "book" end
    if key == nil and (base == "bow" or string.sub(base, -4) == "_bow") then key = "bow" end
    if key == nil and (base == "crossbow" or base == "crossbow_loaded"
        or string.find(base, "crossbow", 1, true) ~= nil) then
        key = "crossbow"
    end
-- 三叉戟借用长矛的叠层贴图（两件都是长柄武器，形状最接近）；核心模组
-- 没有单独的 glint_tool_trident.lua，不映射就会每帧 spawn 失败、手上永远不亮。
    if key == nil and (base == "trident" or string.sub(base, -8) == "_trident") then
        key = "spear"
    end
    if key == nil and base == "shield" then key = "shield" end
    if key == nil and base == "mace" then key = "mace" end
    if key == nil and base == "fishing_rod" then key = "fishing_rod" end
    if key == nil and base == "shears" then key = "shears" end
    if key == nil then
        local suffixes = {
            { "_pickaxe", "pickaxe" }, { "_axe", "axe" }, { "_shovel", "shovel" },
            { "_hoe", "hoe" }, { "_sword", "sword" }, { "_spear", "spear" },
        }
        for i = 1, #suffixes do
            local suffix = suffixes[i][1]
            if #base >= #suffix and string.sub(base, -#suffix) == suffix then
                key = suffixes[i][2]
                break
            end
        end
    end
-- 兜底：物品定义里已经声明了图标遮罩系列（spec.glint，外部模组常用），
-- 就按系列名映射到手部遮罩 —— 保证"图标会闪的手持物，人物身上也一定叠"。
    if key == nil and type(mcf_items_define) == "function" then
        local ok, def = pcall(mcf_items_define, item)
        if ok and type(def) == "table" and type(def.glint) == "string" then
            local series = string.gsub(def.glint, "^MCF_GLINT_", "")
            local map = {
                SWORD = "sword", PICKAXE = "pickaxe", AXE = "axe",
                SHOVEL = "shovel", HOE = "hoe", SPEAR = "spear",
                TRIDENT = "spear", BOOK = "book", BOW = "bow",
                CROSSBOW = "crossbow", SHIELD = "shield",
                MACE = "mace", SHEARS = "shears",
            }
            key = map[series]
        end
    end
-- 只缓存命中：物品定义可能在运行期才由别的模组注册（首次判定为 nil 时
-- 若也缓存成 false，后续真注册出 glint 也永远不叠遮罩）。
    if key ~= nil then cache[item] = key end
    return key
end
-- 实例
__MCF_SCOPE.ActorMT = {}
__MCF_SCOPE.ActorMT.__index = __MCF_SCOPE.ActorMT
function __MCF_SCOPE.Actor.New(opts)
    opts = opts or {}
    local self = setmetatable({}, __MCF_SCOPE.ActorMT)
    self.skinId = opts.skin or __MCF_SCOPE.Skin.DEFAULT
    self.skin = __MCF_SCOPE.Skin.Get(self.skinId) or __MCF_SCOPE.Skin.Default()
-- 世界坐标（脚底中心），单位 = 世界单位
    self.x = tonumber(opts.x) or 0
    self.y = tonumber(opts.y) or 0
-- 1 格 = unit 个世界单位
    self.unit = tonumber(opts.unit) or __MCF_SCOPE.DefaultUnit()
    if self.unit <= 0 then self.unit = __MCF_SCOPE.DefaultUnit() end
-- 世界 +y 在屏幕上朝哪边（+1 朝上 / -1 朝下），由 script.lua 探测后传入
    self.upSign = (opts.upSign == -1) and -1 or 1
-- 朝向：1 = 面朝右，-1 = 面朝左
    self.facing = 1
    self.facingManual = false
-- 生成时绑定的队伍 id（GetLocalTeamId）；nil = 未绑定
    self.teamId = tonumber(opts.teamId)
-- 头部追鼠标（由 script.lua 每帧通过 SetAim 写入；没有鼠标时自动退回动画）
-- 是否正在追鼠标（被操控 + 鼠标世界坐标有效）
    self.aimActive = false
    self.aimX = nil  -- 鼠标世界 x
    self.aimY = nil  -- 鼠标世界 y
    self.aimEnabled = true  -- 总开关（Config.headFollow）
    self.lookUpMax = nil  -- 头部最大仰角（度）——由 script.lua 从 config.lua 写入
    self.lookDownMax = nil  -- 头部最小俯角（度，正数）——同上
    self.headTurnSpeed = nil  -- 转头速度（越大越快，指数收敛）——同上
    self.headWorld = nil  -- 当前“世界朝向角”（度，0 = 向右，90 = 向上）
    self.headSnap = true  -- 下一帧直接对齐目标（生成 / 换朝向时）
-- 远端头部朝向覆盖
-- ghost（远端玩家）没有本机鼠标，但需要显示对方的头部视角。
-- MCF_PlayerPose 会广播对方的 headWorld，ghost 把它写进这里，
-- SolvePose 在"没有瞄准"时优先用这个角度，而不是动画里的固定头角。
-- 本机人物永远不设置它（nil = 走原来的动画/瞄准逻辑）。
    self.headOverride = nil  -- 世界朝向角（度）；nil = 不覆盖
-- 静止时鼠标跑到身后多久后整体翻转
    self.flipDeadzone = nil  -- 身后死区（格），防止正上方时来回翻——同上
    self.flipDelay = nil  -- 连续在身后多少秒后才翻——同上
    self.flipTimer = 0
-- 头部 / 身体 / 腿部镜像：面朝左时换成镜像贴图（负数 x 宽度不可用于特效，改用 UV 翻转）
    self.mirrorHead = true
    self.mirrorWarned = false
-- 动画状态
    self.animName = "idle"
    self.comp = nil
    self.t = 0
    self.mineArmT = 0
    self.speed = 1
    self.finished = false
    self.evCursor = 1
-- 姿态缓存：每个部件一个槽，复用，避免每帧建表
    self.pose = {}
    local order = self.skin.order or __MCF_SCOPE.Skin.DefaultPartNames()
    for i = 1, #order do
        self.pose[order[i]] = {
            rot = 0, ox = 0, oy = 0,  -- 动画采样结果
            ax = 0, ay = 0,  -- 挂点（格，人物局部）
            ux = 0, uy = 1,  -- 贴图"上"方向（单位向量）
            axisX = 0, axisY = -1,  -- 部件延伸方向
            cx = 0, cy = 0,  -- 贴图中心（格，人物局部）
        }
    end
-- 特效槽位：partName -> { id, born, sig }
    self.slots = {}
-- 组件槽：挂在某个部件上的额外精灵
-- 一个组件 = 一张跟部件一起转、一起动的贴图。目前两类：
-- tool 手持工具：挂在 armR 远端（手），跟着挖掘/走路动作摆
-- armor 护具遮罩：贴在 body / arm / leg / head 上，同一姿态叠一层
-- slot -> { bone, anchor, along, lateral, length, angle,
-- effect, mirrorEffect }
    self.attachments = {}
-- 镜像特效建不出来（文件还没做）：按效果文件路径记下来，不再每帧重试
    self.mirrorMissing = {}
-- 当前手持物品 / 工具信息（由玩家模块 SetHold 写入）
    self.holdItem = nil
    self.holdTool = nil
    self.holdTier = 0
-- 当前穿在身上的护具材质：{ head=, chest=, legs=, feet= }，nil = 裸体
    self.armor = nil
-- 附魔叠层开关：手持物是否带附魔、四件护具是否带附魔
-- 由玩家模块每帧对账；变化时才重建挂件，避免每帧刷特效
    self.holdGlint = false
    self.armorGlint = {}
    self.glintKey = nil
-- 运动状态
    self.state = "idle"  -- idle / walk / run / crouch / crouch_walk / jump / swim
-- / mine / place / crouch_mine / crouch_place
    self.speedX = 0  -- 水平速度（格/秒），由外部或 control.lua 写入
-- 挖掘 / 放置方块的手臂动作（由 script.lua 每帧按框架状态写入）
    self.mineActive = false  -- true = 正在挖掘，循环播 mine
-- 拉弓：true = 正在拉弓，循环播 draw
    self.drawActive = false
-- 端弩：true = 手里那把弩已经上膛（不用按键也保持举起，见 04_movement）
    self.raisedPose = false
    self.placeUntil = nil  -- 放置动作播到哪个时刻（秒）为止
-- 挥剑动作
    self.swingUntil = nil  -- 挥剑动作播到哪个时刻（秒）为止
    self.grounded = true
    self.inWater = false
    self.crouching = false
    self.dead = false
    self.alive = true  -- 背包 / 操控只认 alive 人物；Destroy 里置 false
-- 生命值（三属性系统）
    self.health = nil  -- nil = 还没有 vitals 记录（生成时由 Register 补齐）
    self.vitalsDown = false
    self.spawnX = opts.x  -- 复活点（死亡后回到这里）
    self.spawnY = opts.y
-- 事件回调（外部可覆盖）
    self.onEvent = opts.onEvent
    self.bornSec = nil
    return self
end
-- 状态机
function __MCF_SCOPE.ActorMT:Swing(nowSec, duration)
    nowSec = tonumber(nowSec)
    duration = tonumber(duration)
    if nowSec == nil or duration == nil or duration <= 0 then return false end
    if duration > 2 then duration = 2 end
    if self.swingUntil ~= nil and nowSec < self.swingUntil then
        return false
    end
    self.swingUntil = nowSec + duration
    return true
end
-- 动作变体选择：挖掘 / 放置 在"站着 / 走着 / 跑着 / 蹲走"下各有一套
function __MCF_SCOPE.ActorMT:PickAction(base, crouched, moveKind)
    local Anim = MCFActors.Anim
    local candidates
    if moveKind == "crouch_walk" then
        candidates = { "crouch_walk_" .. base, "crouch_" .. base,
            "walk_" .. base, base }
    elseif moveKind == "run" then
        candidates = { "run_" .. base, "walk_" .. base, base }
    elseif moveKind == "walk" then
        candidates = { "walk_" .. base, base }
    elseif moveKind == "jump" then
-- 空中：先找 jump_ 变体（挥剑 jump_swing、落地前收刀），
-- 没有就退回基础动作（挖掘/放置没有 jump_ 版，照旧）
        candidates = { "jump_" .. base, base }
    elseif crouched then
        candidates = { "crouch_" .. base, base }
    else
        candidates = { base }
    end
    for i = 1, #candidates do
        if Anim.Get(candidates[i]) ~= nil then return candidates[i] end
    end
    return nil
end
-- 长矛动作覆盖：持矛时按冲锋阶段 / 突刺时间窗选专用动作。
-- 返回动作名或 nil（非持矛 / 不在冲锋突刺直接返回 nil，调用方走原逻辑）。
function __MCF_SCOPE.ActorMT:SpearAction(nowSec, moveKind)
    if self.vitalsDown == true then return nil end
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.Vitals) ~= "table" then return nil end
    local V = MCFPlayers.Vitals
    local item = self.holdItem
    if type(item) ~= "string" or item == "" then return nil end
    if __MCF_SCOPE.IsSpearItem(item) ~= true then return nil end
    local Anim = MCFActors.Anim
-- 左键刺击：09_spear 的 SpearJab 走 ActorMT:Swing 起一段挥动窗口，
-- 持矛时这个窗口统一当水平前刺播（不做剑的斜劈）。
-- 用窗口起点识别"新的一次刺击"：只播一次单次动作，播完就回待机，
-- 不按 comp 判断（播完后 comp 已换走，会反复重播）。
    local now = tonumber(nowSec) or 0
    local swingUntil = tonumber(self.swingUntil)
    if swingUntil ~= nil and now < swingUntil then
        if swingUntil ~= self.jabSeen then
            self.jabSeen = swingUntil
            local C = Anim.Get("spear_thrust")
            local fps = __MCF_SCOPE.AnimFps()
            if C ~= nil and fps > 0 then
                self.jabAnimUntil = now + C.T / (fps * 1.6)
            end
        end
        if self.jabAnimUntil ~= nil and now < self.jabAnimUntil then
            return "spear_thrust"
        end
    end
-- 冲锋突刺：突刺帧一变就按本机时钟播一次单次动作，播完回到冲锋/待机。
-- 只认发起冲锋的本人（ghost 也持矛，但本机 V.spear 只记本人的冲锋）。
    local S = V.spear
    local selfPid = tonumber(self.playerId)
-- 新一次冲锋（起始帧变化）：清掉上一次的突刺播放记录，避免沿用旧时间窗
    if type(V.SpearStartFrame) == "function" then
        local okStart, startFrame = MCF_Invoke(V.SpearStartFrame)
        if okStart then
            local startNum = tonumber(startFrame)
            if startNum ~= self.spearChargeStart then
                self.spearChargeStart = startNum
                self.thrustSeenFrame = nil
                self.thrustAnimUntil = nil
            end
        end
    end
-- 突刺的"播放窗口"读 thrustOwner 而不是 owner：戳中之后 09_spear 会**立刻
-- 取消冲锋状态**（按需求），owner 当场变 nil；如果这里还认 owner，
-- 那一次贯穿的突刺动作会被一起取消（人瞬间站直，看不出戳中了）。
    if type(S) == "table" and type(S.thrustFrame) == "number"
        and selfPid ~= nil then
        local thrustOwner = tonumber(S.thrustOwner) or tonumber(S.owner)
        if thrustOwner ~= nil and selfPid == thrustOwner then
            if S.thrustFrame ~= self.thrustSeenFrame then
                self.thrustSeenFrame = S.thrustFrame
                local C = Anim.Get("spear_thrust")
                local fps = __MCF_SCOPE.AnimFps()
-- 时间窗与下面 UpdateState 里设定的播放速度一致，动画播完即回冲锋姿态
                if C ~= nil and fps > 0 then
                    self.thrustAnimUntil = now + C.T / (fps * 1.6)
                end
            end
            if self.thrustAnimUntil ~= nil and now < self.thrustAnimUntil then
                return "spear_thrust"
            end
        end
    end
-- 冲锋：按阶段 1/2/3 选压制 / 疲劳 / 脱力；移动形态再分走路 / 奔跑 / 跳跃
-- （以前只有 walk 变体：奔跑时借用走路的腿，跳起来更惨 —— 直接落到站姿动作，
--  人在空中却摆着两脚踩地的冲锋姿势。现在三套变体齐全，缺哪套就逐级回退。）
    if type(V.IsSpearCharging) == "function" then
        local okC, charging = MCF_Invoke(V.IsSpearCharging, self)
        if okC and charging == true then
            local stage = 1
            if type(V.SpearStage) == "function" then
                local okS, got = MCF_Invoke(V.SpearStage)
                if okS then stage = math.floor(tonumber(got) or 1) end
            end
            if stage < 1 or stage > 3 then stage = 1 end
            local candidates = {}
            if moveKind == "jump" then
                candidates[#candidates + 1] = "spear_charge_jump_" .. tostring(stage)
            end
            if moveKind == "run" then
                candidates[#candidates + 1] = "spear_charge_run_" .. tostring(stage)
            end
            if moveKind == "walk" or moveKind == "run" or moveKind == "crouch_walk" then
                candidates[#candidates + 1] = "spear_charge_walk_" .. tostring(stage)
            end
            candidates[#candidates + 1] = "spear_charge_" .. tostring(stage)
            for i = 1, #candidates do
                if Anim.Get(candidates[i]) ~= nil then return candidates[i] end
            end
        end
    end
-- 持矛待机：站着不动时斜持枪尖朝前。
-- 走路 / 跑 / 跳 / 蹲沿用通用移动动作（脚步与位移对得上），不覆盖。
    if moveKind == nil and self.crouching ~= true and Anim.Get("spear_idle") ~= nil then
        return "spear_idle"
    end
    return nil
end
function __MCF_SCOPE.ActorMT:UpdateState(dt, nowSec)
    if self.dead then return end
    local nowNum = tonumber(nowSec)
    if nowNum ~= nil then
        local lastNow = tonumber(self.lastAnimNow)
        if lastNow ~= nil and nowNum < lastNow - 0.5 then
            self.swingUntil = nil
            self.placeUntil = nil
        end
        self.lastAnimNow = nowNum
        if self.swingUntil ~= nil and self.swingUntil - nowNum > 2.0 then
            self.swingUntil = nil
        end
        if self.placeUntil ~= nil and self.placeUntil - nowNum > 2.0 then
            self.placeUntil = nil
        end
    end
-- Vitals.SyncActor 在人物刚倒地时播 "die"（loop=false + hold=true，
-- 播完停在末帧躺平）。如果这里继续按速度选 idle/walk/run，
-- 下一帧就会把 die 顶掉 —— 表现就是"死了还站着"。
-- 所以倒地期间直接返回，只保留朝向更新（让尸体朝向来向，不僵直）。
-- 复活时 SyncActor 会播回 "idle" 并把 vitalsDown 清掉，状态机恢复工作。
    if self.vitalsDown == true then
        self:UpdateFacing(dt)
        return
    end
    local speed = math.abs(self.speedX)
    local inLiquid = (self.inWater == true)
    local target
    if self.inLadder == true then
        target = "idle"
    elseif inLiquid then
-- 水里 / 岩浆里不再播 swim —— 只区分"站着"和"慢慢走"，
-- 走的姿势用普通 walk（水平速度已由 Control.Step 按 liquidMoveScale 降过）。
-- 水里 / 岩浆里按住 S（下蹲）播 crouch / crouch_walk —— 下蹲标志在
-- Control.Step 里已置位（水中按 S 兼"快速下潜"）；swim 依旧不播。
        if self.crouching then
            if speed < __MCF_SCOPE.Setting("IDLE_SPEED") then
                target = "crouch"
            else
                target = "crouch_walk"
            end
        elseif speed < __MCF_SCOPE.Setting("IDLE_SPEED") then
            target = "idle"
        else
            target = "walk"
        end
    elseif not self.grounded then
        target = "jump"
    elseif self.crouching then
        if speed < __MCF_SCOPE.Setting("IDLE_SPEED") then
            target = "crouch"
        else
            target = "crouch_walk"
        end
    elseif speed < __MCF_SCOPE.Setting("IDLE_SPEED") then
        target = "idle"
    elseif speed < __MCF_SCOPE.Setting("RUN_SPEED") then
        target = "walk"
    else
        target = "run"
    end
-- 动作覆盖：挖掘 / 放置方块的手臂动画
    local actionTarget = nil
-- 蹲版动作变体不再排除液体；深水里不落地（grounded=false）时自然回退非蹲版。
    local crouched = self.crouching and self.grounded
-- 本帧的"移动形态"：决定用哪一套腿。移动变体（walk_mine / run_place …）
-- 的腿和对应移动动作完全一致，所以上半身叠动作时脚不会突然停住。
    local moveKind = nil
    if target == "walk" then
        moveKind = "walk"
    elseif target == "run" then
        moveKind = "run"
    elseif target == "crouch_walk" then
        moveKind = "crouch_walk"
    elseif target == "jump" then
        moveKind = "jump"
    end
    if self.mineActive then
        actionTarget = self:PickAction("mine", crouched, moveKind)
    elseif self.drawActive == true or self.raisedPose == true then
-- 拿弓按住左键时 drawActive = true（由 04_movement 按"手持是弓 + 正在拉弓"写）。
-- raisedPose = 端着**已上膛的弩**（不需要按住任何键）：同样走 draw 这一路，
-- 于是双臂抬起、手臂跟鼠标、弓身对齐弹道 —— 也就是"拉满后一直保持举起"。
-- 它刻意不参与 drawActive 的移速计算（见 04_movement 那段注释）。
        actionTarget = self:PickAction("draw", crouched, moveKind)
    elseif self.blockActive == true then
-- blockActive 由 04_movement 每帧按 Vitals.ShieldStep 的返回值写入
-- （和 drawActive 完全同一套模式：动画层只认这一个布尔量，不去问盾牌系统）。
        actionTarget = self:PickAction("block", crouched, moveKind)
    elseif self.swingUntil ~= nil and nowSec < self.swingUntil then
-- 挥剑：独立的动作，不再借用 place。
-- 持矛时这一路改用 SpearAction 的水平前刺，不播剑的斜劈 swing。
        actionTarget = nil
        if __MCF_SCOPE.IsSpearItem(self.holdItem) ~= true then
            actionTarget = self:PickAction("swing", crouched, moveKind)
        end
    elseif self.placeUntil ~= nil and nowSec < self.placeUntil then
        actionTarget = self:PickAction("place", crouched, moveKind)
    end
    if actionTarget ~= nil then
        target = actionTarget
    end
-- 长矛覆盖：持矛时用专用待机 / 冲锋 / 突刺动作，优先级高于通用移动动作
    local spearTarget = self:SpearAction(nowSec, moveKind)
    if spearTarget ~= nil then
        target = spearTarget
    end
    if target ~= self.state then
        self.state = target
        self:Play(target)
    end
-- 朝向 / 头部追鼠标（放在速度之后：判断"在移动"用的是本帧速度）
    self:UpdateFacing(dt)
    if target == "climb" then
        local unit = self.unit or 128
        local vy = math.abs(tonumber(self.ladderClimbVy) or 0) / unit
        self.speed = math.max(0.3, math.min(2.5, vy / 2.4))
    else
        self:ApplyAnimSpeed(moveKind, inLiquid, spearTarget, nowSec)
    end
end
-- 播放速度跟随移动速度（脚步和位移对上）。
-- 玩家状态机与外部驱动（NPC）共用这一段，保证两边脚步节奏出自同一套公式。
function __MCF_SCOPE.ActorMT:ApplyAnimSpeed(moveKind, inLiquid, spearTarget, nowSec)
    local speed = math.abs(self.speedX or 0)
    if moveKind == "walk" then
        self.speed = math.max(__MCF_SCOPE.Setting("ANIM_SPEED_MIN_WALK"),
            math.min(__MCF_SCOPE.Setting("ANIM_SPEED_MAX_WALK"),
                speed / math.max(0.01, __MCF_SCOPE.Setting("WALK_ANIM_SCALE"))))
    elseif moveKind == "crouch_walk" then
-- 蹲着走的速度慢，用独立的 SCALE / 夹紧区间，别让脚步快到像滑步
        self.speed = math.max(__MCF_SCOPE.Setting("ANIM_SPEED_MIN_WALK"),
            math.min(__MCF_SCOPE.Setting("ANIM_SPEED_MAX_WALK"),
                speed / math.max(0.01, __MCF_SCOPE.Setting("CROUCH_ANIM_SCALE"))))
    elseif moveKind == "run" then
        self.speed = math.max(__MCF_SCOPE.Setting("ANIM_SPEED_MIN_RUN"),
            math.min(__MCF_SCOPE.Setting("ANIM_SPEED_MAX_RUN"),
                speed / math.max(0.01, __MCF_SCOPE.Setting("RUN_ANIM_SCALE"))))
    else
        self.speed = 1
    end
-- 液体里"走路"的动作整体放慢（趟水感），但不是游泳。
-- 站着 / 挥动作不跟着降速，否则 idle 会变成慢动作定格。
    if inLiquid == true and moveKind == "walk" then
        local lq = __MCF_SCOPE.Setting("LIQUID_ANIM_SCALE")
        if type(lq) ~= "number" or lq <= 0 then lq = 0.55 end
        self.speed = math.max(0.15, self.speed * lq)
    end
-- 挥砍动画整体加速：出刀更干脆（1.35 倍下 swing 16 帧 ≈ 0.40 秒）
    local now = tonumber(nowSec) or 0
    if self.swingUntil ~= nil and now < self.swingUntil then
        self.speed = math.max(0.1, __MCF_SCOPE.Setting("ANIM_SWING_SPEED"))
    end
-- 长矛专用动作的播放速度：突刺略快，冲锋驻足段与待机按常速，
-- 移动变体（walk / run）沿用上面按移动速度算出的值 —— 脚步与位移对得上。
    if spearTarget == "spear_thrust" then
        self.speed = 1.6
    elseif spearTarget ~= nil then
        local isMoveVariant = (string.match(spearTarget, "^spear_charge_(walk|run)_%d$") ~= nil)
        if not isMoveVariant then self.speed = 1 end
    end
end
-- 外部驱动的动画推进（NPC / 生物）：与玩家状态机共用 Tick / 播放速度 / 姿态求解。
-- 调用方只负责给出"这一帧想播什么动作 + 水平速度（格/秒）"。
-- moving = true 时按 walk 口径算播放速度，脚步与位移对得上。
function __MCF_SCOPE.ActorMT:DriveAnim(name, dt, nowSec, moving)
    dt = tonumber(dt) or 0
    local speed = math.abs(tonumber(self.speedX) or 0)
    -- 与玩家 UpdateState 同一个"走动"阈值，两边脚步速度公式才会完全一致
    local eps = __MCF_SCOPE.Setting("IDLE_SPEED")
    local moveKind = (moving == true and speed > eps) and "walk" or nil
    if type(name) == "string" and name ~= "" and name ~= self.animName then
        self:Play(name)
    end
    self:ApplyAnimSpeed(moveKind, self.inWater == true, nil, nowSec)
    self:Tick(dt, nowSec)
end
-- 朝向
function __MCF_SCOPE.ActorMT:UpdateFacing(dt)
    dt = tonumber(dt) or 0
    if self.facingManual then return end
    local speed = math.abs(self.speedX or 0)
    if speed > __MCF_SCOPE.Setting("MOVE_EPS") and self.facingFromMouse ~= true then
        local newFacing = (self.speedX > 0) and 1 or -1
        if newFacing ~= self.facing then
            self.facing = newFacing
            self.headSnap = true
        end
        self.flipTimer = 0
        return
    end
-- 静止（或"朝向交鼠标"时的移动中）：没有鼠标目标就不翻
    if not self.aimActive or self.aimX == nil then
        self.flipTimer = 0
        return
    end
    local unit = self.unit or __MCF_SCOPE.DefaultUnit()
    local dx = self.aimX - self.x
    local dead = tonumber(self.flipDeadzone)
    if dead == nil then dead = 0 end
    dead = dead * unit
    if math.abs(dx) <= dead then
-- 鼠标几乎在正上方/正下方：不翻，靠头部仰俯角去够
        self.flipTimer = 0
        return
    end
    local side = (dx > 0) and 1 or -1
    if side == self.facing then
        self.flipTimer = 0
        return
    end
-- 鼠标在身后：连续 flipDelay 秒才翻，防止刚过中线时抖动
    self.flipTimer = (self.flipTimer or 0) + dt
    if self.flipTimer >= (tonumber(self.flipDelay) or 0) then
        self.facing = side
        self.flipTimer = 0
        self.headSnap = true
    end
end
-- 头部瞄准目标
-- mx, my ：鼠标世界坐标（脚底原点那套世界坐标）
-- active ：是否正在被本机操控；不操控 / 鼠标不可用时传 false
function __MCF_SCOPE.ActorMT:SetAim(mx, my, active)  -- 真正换算成"局部 y 向上"在 SolvePose 里做（那里才知道脖子的世界位置）。
    if active == true and self.aimEnabled ~= false then
        local nx, ny = tonumber(mx), tonumber(my)
        if nx ~= nil and ny ~= nil and nx == nx and ny == ny
            and nx > -1e9 and nx < 1e9 and ny > -1e9 and ny < 1e9 then
            if not self.aimActive then self.headSnap = true end
            self.aimActive = true
            self.aimX, self.aimY = nx, ny
            return true
        end
    end
-- 关掉瞄准：headWorld 清空，下一帧回退到动画里的头部角度
    if self.aimActive then self.headSnap = true end
    self.aimActive = false
    self.aimX, self.aimY = nil, nil
    self.headWorld = nil
    return false
end
function __MCF_SCOPE.ActorMT:Play(name, opts)
    local C = MCFActors.Anim.Get(name)
    if C == nil then return false end
    if self.comp == C and not (opts and opts.restart) then
        return true
    end
-- 同长度的循环动作之间保留播放相位：
-- walk <-> walk_mine / run <-> run_place 这类切换只是"上半身换动作"，
-- 腿的曲线完全一样，重置 t 会让脚步突然跳回第一帧（明显的一顿）。
    local prev = self.comp
    local keepPhase = prev ~= nil
        and C.lp == true
        and prev.T == C.T
        and not (opts and opts.restart)
    self.animName = name
    self.comp = C
    if not keepPhase then
        self.t = 0
        self.finished = false
        self.evCursor = 1
    else
        if self.t >= C.T then
            self.t = self.t % C.T
        end
-- 相位保留了，事件游标也要跳到"当前时刻之后"，
-- 否则新动作里早于 t 的事件会在下一帧集中补发（一次抖两下）。
        self.evCursor = 1
        if C.E ~= nil then
            while self.evCursor <= #C.E
                and C.E[self.evCursor].t <= self.t do
                self.evCursor = self.evCursor + 1
            end
        end
        self.finished = false
    end
    return true
end
-- 挖掘疲劳时的手臂挥动倍率：读本机共享记录里的挖掘疲劳 BUFF 与倍率，只作用于手臂采样时钟
function __MCF_SCOPE.ActorMT:MineArmSpeedMul()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.RawRecord) ~= "function" then return 1 end
    local ok, rec = MCF_Invoke(MCFPlayers.RawRecord, self)
    if not ok or type(rec) ~= "table" then return 1 end
    local v = (type(rec.vitals) == "table") and rec.vitals or nil
    local fx = (v ~= nil) and v.potionEffects or nil
    local f = 0
    if type(data) == "table" then f = math.floor(tonumber(data.mcfFrame) or 0) end
    local untilFrame = (type(fx) == "table") and (tonumber(fx.potion_mining_fatigue) or 0) or 0
    local legacyUntil = tonumber(rec.bwFatigueUntil) or 0
    if untilFrame <= f and legacyUntil <= f then return 1 end
    local mul = tonumber(v and v.bwFatigueMul) or tonumber(rec.bwFatigueMul) or 0.20
    if mul <= 0 or mul > 1 then mul = 0.20 end
    return mul
end
-- 时钟推进
function __MCF_SCOPE.ActorMT:Tick(dt, nowSec)
    local C = self.comp
    if C == nil then return end
    local fps = __MCF_SCOPE.AnimFps()
    local adv = dt * fps * self.speed
    local isMining = (type(self.animName) == "string" and self.animName:find("mine", 1, true) ~= nil)
    if isMining then
        local mul = self:MineArmSpeedMul()
        local armTrack = (C.P ~= nil) and C.P.armR or nil
        local armLen = (type(armTrack) == "table" and armTrack[#armTrack] ~= nil)
            and (tonumber(armTrack[#armTrack].t) or C.T) or C.T
        if armLen <= 0 then armLen = C.T end
        if type(self.mineArmT) ~= "number" then self.mineArmT = (tonumber(self.t) or 0) % armLen end
        self.mineArmT = self.mineArmT + dt * fps * self.speed * mul
        while self.mineArmT >= armLen do
            self.mineArmT = self.mineArmT - armLen
        end
    else
        self.mineArmT = tonumber(self.t) or 0
    end
    if C.lp then
        self.t = self.t + adv
        while self.t >= C.T do
            self.t = self.t - C.T
            self.evCursor = 1
        end
    elseif not self.finished then
        self.t = self.t + adv
        if self.t >= C.T then
            self.t = C.T
            self.finished = true
        end
    end
    self:DispatchEvents()
end
function __MCF_SCOPE.ActorMT:DispatchEvents()
    local C = self.comp
    if C == nil or C.E == nil then return end
    local ev = C.E
    while self.evCursor <= #ev and ev[self.evCursor].t <= self.t do
        local e = ev[self.evCursor]
        self.evCursor = self.evCursor + 1
        if type(self.onEvent) == "function" then
            MCF_Invoke(self.onEvent, self, e.n)
        end
    end
end
-- 正向运动学
-- 按 skin.order 顺序算（父在前、子在后），每个部件求出：
-- ax, ay 挂点（格，人物局部，canonical 面朝右）
-- ux, uy 贴图"上"方向单位向量
-- cx, cy 贴图中心（格，人物局部）
