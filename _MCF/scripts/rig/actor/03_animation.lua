-- animation：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.actor_rig -- 本机模块上下文
-- 附件方向计算（提到模块级，避免每帧为每个附件建一个闭包）
-- 返回世界方向向量 (dirX, dirY)，语义是"贴图顶端朝哪边"（引擎的 dir）。
-- ux, uy 宿主部件贴图的"上"方向（局部坐标，y 向上）
-- sup 世界纵轴符号（+1 / -1）
-- angle 附件相对部件的旋转角（度，逆时针为正）
-- facing 人物朝向（+1 朝右 / -1 朝左）
-- mirrorDir 是否把方向按 facing 反射（= 镜像变换的"旋转"那一半）
local function AttachmentDir(ux, uy, sup, angle, facing, mirrorDir)
    local a = math.rad(angle)
    local c, s = math.cos(a), math.sin(a)
    local vx = ux * c - uy * s
    local vy = ux * s + uy * c
    local m = mirrorDir and facing or 1
    return vx * m, sup * vy
end
-- 躯干层兜底：部件/附件 z 缺失时的安全回落值（读 LayerZ 总表）。
-- 绝不能回落到 0 —— 0 没减地形层(-1000)，整块会掉到地形后面。
local function SafeBodyZ()
    local lz = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        lz = MCFActors.Settings.LayerZ
    end
    return (lz ~= nil and tonumber(lz.body)) or -0.44
end
-- 附件 z 兜底：spec.z 缺失时回落到躯干层 - 1000（地形层之上、人物层附近）
local function SafeAttZ(z)
    if type(z) == "number" then return z end
    return SafeBodyZ() - 1000
end
function __MCF_SCOPE.ActorMT:PlaceAttachments(nowSec, facing, sup, unit, ox, oy)
    local pose = self.pose
    local parts = self.skin.parts
-- 叠层排到最后再摆：部件重建后引擎按创建先后决定同层深度，
-- 叠层晚于护具创建才能稳定压在护具上面
    local order, glintOrder = {}, {}
    for slot in pairs(self.attachments) do
        if string.sub(slot, 1, 6) == "glint_" then
            glintOrder[#glintOrder + 1] = slot
        else
            order[#order + 1] = slot
        end
    end
    for i = 1, #glintOrder do order[#order + 1] = glintOrder[i] end
    for oi = 1, #order do
        local slot = order[oi]
        local spec = self.attachments[slot]
        local bone = spec.bone
        local ps = pose[bone]
        local def = parts[bone]
        if ps ~= nil and def ~= nil then
-- 锚点：部件中心 或 部件远端（手 / 脚）
            local bx, by
            if spec.anchor == "far" then
                local len = tonumber(def.len) or 0
                bx = ps.ax + ps.axisX * len
                by = ps.ay + ps.axisY * len
            else
                bx = ps.cx
                by = ps.cy
            end
-- 在部件坐标系里做 along / lateral 偏移
            local ux, uy = ps.ux, ps.uy
            local rx, ry = uy, -ux
            local along = tonumber(spec.along) or 0
            local lateral = tonumber(spec.lateral) or 0
            local px = bx + along * ps.axisX + lateral * rx
            local py = by + along * ps.axisY + lateral * ry
-- 旋转：把部件的“上”方向再转 angle 度
-- 弓的特效名是在 RefreshAttachments 里按**登记那一刻**的 holdStage 定下来的；
-- 蓄力推进时 holdStage 变了，04_movement 会调 SetHold 重建附件 —— 那是对的，
-- 这里额外按 self.holdStage 再解析一次，保证同一帧内不会用到上一段的贴图。
-- isBowCard 由 02_pose 的 RefreshAttachments 打在 spec 上；这里**只读**它，
-- 真正重建仍然靠 SetHold -> RefreshAttachments，不会每帧建特效。
            local effMain, effMirror = spec.effect, spec.mirrorEffect
            if spec.isBowCard == true and spec.isGlint ~= true
                and type(MCFActors) == "table"
                and type(MCFActors.Settings) == "table"
                and type(MCFActors.Settings.Components) == "table"
                and MCFActors.Settings.Components.BowCardFollowStage ~= false then
                local item = self.holdItem
                local stage = math.floor(tonumber(self.holdStage) or 0)
                if type(__MCF_SCOPE.HoldEffectFor) == "function" then
                    effMain = __MCF_SCOPE.HoldEffectFor("bow", item, false, stage)
                    if __MCF_SCOPE.HoldSkipsMirror("bow", item) then
                        effMirror = nil
                    else
                        effMirror = __MCF_SCOPE.HoldEffectFor("bow", item, true, stage)
                    end
                end
            end
-- 钓鱼竿：鱼饵在飞 / 已勾中 → 手持贴图换抛竿态（fishing_rod_cast）。
-- 与弓同机制：登记只认收竿贴图，这里每帧按实际状态重解析，
-- 名字变了 PlacePart 自然换贴图（scripts/fishing_rod.lua 的 HoldItemFor）。
            if spec.isRodCard == true and type(Grid) == "table"
                and type(Grid.Rod) == "table"
                and type(Grid.Rod.HoldItemFor) == "function" then
                local okR, rodItem = MCF_Invoke(Grid.Rod.HoldItemFor,
                    self.playerId or self.id, self.holdItem)
                if okR and type(rodItem) == "string" and rodItem ~= ""
                    and rodItem ~= self.holdItem
                    and type(__MCF_SCOPE.HoldEffectFor) == "function" then
                    effMain = __MCF_SCOPE.HoldEffectFor("tool", rodItem, false, 0)
                    if __MCF_SCOPE.HoldSkipsMirror("tool", rodItem) then
                        effMirror = nil
                    else
                        effMirror = __MCF_SCOPE.HoldEffectFor("tool", rodItem, true, 0)
                    end
                end
            end
            local baseAngle = tonumber(spec.angle) or 0
-- 长矛：枪尖仰角按当前长矛动作锁定（待机锁 SpearIdlePitch = 45 度斜持，
-- 冲锋三段 / 突刺各自锁定；走路 / 跑 / 跳不锁 —— 手臂在摆，矛跟手走）。
-- 贴图主轴在贴图坐标里是 45°（枪尖朝右上），世界仰角 = 45 + 部件角 + 附件角，
-- 所以要把仰角定成 pitch，附件角 = pitch − 45 − 手臂当前角。
-- 朝左时贴图换 _flip 且方向 x 取反，仰角不变，左右严格对称。
            if (slot == "tool" or slot == "glint_tool") and spec.isSpearCard == true then
                local name = self.animName
                local pitchKey = nil
                if name == "spear_thrust" then
                    pitchKey = "SpearThrustPitch"
                elseif name == "spear_idle" then
-- 需求：手持长矛时枪尖恒定 45 度斜朝前（此前沿用 HoldAngleSpear 的
-- 相对手臂角，实际仰角只有 ~28-30 度且随手臂呼吸浮动）。
                    pitchKey = "SpearIdlePitch"
                else
-- 冲锋三段：spear_charge_N / spear_charge_walk_N / _run_N / _jump_N
-- 以前这里逐个 elseif 列名字，新增奔跑 / 跳跃变体时漏一个就等于那套动作
-- 不锁俯仰（枪尖跟着手臂乱翘）。改成按名字解析段号，以后再加变体不用动这里。
                    local stage = tonumber(string.match(tostring(name),
                        "^spear_charge_%a*_?(%d)$"))
                    if stage ~= nil and stage >= 1 and stage <= 3 then
                        pitchKey = "SpearChargePitch" .. tostring(stage)
                    end
                end
                -- spearPitchOverride 允许指定武器的生物锁定枪尖仰角，玩家不设置该字段
                if pitchKey ~= nil or tonumber(self.spearPitchOverride) ~= nil then
                    local pitch = tonumber(self.spearPitchOverride) or (pitchKey ~= nil and tonumber(__MCF_SCOPE.ComponentSetting(pitchKey)) or nil)
                    if pitch ~= nil then
                        local armRot = tonumber(ps.rot) or 0
                        baseAngle = pitch - 45 - armRot
-- 角度被覆盖了，握点补偿必须跟着重算：
-- 贴图绕自身中心旋转，握点能落在手上靠的是"中心 = 手 − R(角)·握点"。
-- spec.along / spec.lateral 是 HoldSpecFor 按 spec.angle（待机 -9°）算的，
-- 这里渲染角换成了 pitch − 45 − 手臂角（冲锋 0°/5°/12°，突刺 −2°），
-- 差 45° 上下 —— 不重算的话握点会绕着手掌画一段半径 ≈ 0.25 格的圆弧，
-- 枪杆顺着小臂前后滑半条胳膊，就是"冲锋时长矛握在胳膊中间"。
-- 待机（spear_idle，pitch = 45）时 baseAngle 与 spec.angle 几乎相同，
-- 重算结果与旧值一致，待机外观不变。
                        if type(__MCF_SCOPE.HoldOffsetsFor) == "function" then
                            local oa, ol = __MCF_SCOPE.HoldOffsetsFor(spec, baseAngle)
                            px = bx + oa * ps.axisX + ol * rx
                            py = by + oa * ps.axisY + ol * ry
                        end
                    end
                end
            end
-- 副手：待机轻摆 + 浮沉；相位取当前显示时钟，与主手（不摆）自然错开
            if slot == "offhand" then
                local sway = tonumber(__MCF_SCOPE.ComponentSetting("OffhandSway")) or 4
                local bob = tonumber(__MCF_SCOPE.ComponentSetting("OffhandBob")) or 0.012
                local phase = (tonumber(nowSec) or 0) * 3.2
                baseAngle = baseAngle + math.sin(phase) * sway
                py = py + math.sin(phase + math.pi * 0.5) * bob
            end
-- 引擎的 SetEffectDirection 只负责**旋转**（贴图顶端朝 dir），不负责翻转，
-- 所以"关于竖直轴镜像"必须由两件事**成对**完成：
-- ① 贴图换成 _flip 镜像图（翻转那一半）
-- ② 世界方向向量的 x 分量乘 facing（旋转那一半）
-- 推导（θ = 局部角度，原图 dir = (−sinθ, cosθ)）：
-- 镜像变换 M(x,y) = (−x, y) → 期望镜像图朝向 (sinθ, cosθ)。
-- 代码给的是 wux = −sinθ、wuy = cosθ，正好等于 M(原图 dir)。✓
            local mirrorDir = true
            if (slot == "tool" or slot == "offhand"
                or slot == "glint_tool" or slot == "glint_offhand")
                and type(effMirror) ~= "string" then
                mirrorDir = false
            end
            local mirrorAngle = tonumber(spec.angleMirror)
            if facing < 0 and mirrorDir and mirrorAngle ~= nil then baseAngle = mirrorAngle end
-- 弓挂在 armR 远端，spec.angle 本来是**相对手臂**的固定角
-- （config/components.lua 的 HoldAngleBow = 135°）。手臂朝哪、弓就跟着转多少，
-- 再叠一个常数，于是鼠标一抬一低，弓身倾角与真实弹道对不上 —— 看起来就是
-- "弓偏下、箭却往上飞"。
-- 这里用 02_pose 在 SolvePose 里存下的 bowAimLocalDeg
-- （"出手点 → 鼠标"的局部角，与 07_ranged.BowFire 的弹道同源）反算：
-- 目标局部角 = bowAimLocalDeg + HoldAngleBowPerp（90 = 弓身垂直弹道）
-- 相对手臂 = 目标局部角 − 手臂当前局部角 ps.rot
-- 公式：弓身轴角 = 贴图x轴角 − tilt（tilt = 弓身在贴图里相对 x 轴的角度）
-- 要弓身轴垂直于弹道，就得让贴图 x 轴再多转 45°，即 baseAngle 里减去 tilt。
-- ⇒ HoldAngleBowTilt = −45 时，实际等效于 HoldAngleBowPerp = 135。
            if (slot == "tool" or slot == "glint_tool") and spec.isBowCard == true
                and (self.drawActive == true or self.raisedPose == true)
                and type(self.bowAimLocalDeg) == "number" then
                local bowMode = "align"
                if type(__MCF_SCOPE.ComponentString) == "function" then
                    local m = __MCF_SCOPE.ComponentString("HoldAngleBowMode", "align")
                    if type(m) == "string" and m ~= "" then bowMode = m end
                end
                if bowMode == "align" then
                    local perp = 90
                    if type(__MCF_SCOPE.ComponentSetting) == "function" then
                        local vPerp = __MCF_SCOPE.ComponentSetting("HoldAngleBowPerp")
                        if vPerp ~= nil then perp = vPerp end
                    end
                    local tilt = -45
                    if type(__MCF_SCOPE.ComponentSetting) == "function" then
                        local vTilt = __MCF_SCOPE.ComponentSetting("HoldAngleBowTilt")
                        if vTilt ~= nil then tilt = vTilt end
                    end
                    local armRot = tonumber(ps.rot) or 0
                    baseAngle = self.bowAimLocalDeg + perp - tilt - armRot
                end
            end
-- spec.angle 本来是**相对手臂**的固定角（旧值 HoldAngleShield = 20°）：
-- 手臂一抬一放，盾就跟着转同样的角度，画面上就是"斜挂在小臂上的木牌"。
-- 这里改按**世界方向**摆：
-- 贴图上方向 = UpVector(手臂局部角 ps.rot + baseAngle)
-- 要它等于世界向上（UpVector(0) = (0,1)），取 baseAngle = −ps.rot 即可。
-- ⇒ 盾面正立、正对前方；贴图 x 轴变成世界水平，盾的左右边也不歪。
-- HoldAngleShieldBias 是留给手感的微调角（正 = 逆时针偏一点），默认 0 = 完全竖直。
-- 朝左时照旧走 mirrorDir（_flip 贴图 + 方向 x 取反），因此左右严格对称。
            if (slot == "tool" or slot == "glint_tool") and spec.isShieldCard == true then
                local shieldMode = "world"
                if type(__MCF_SCOPE.ComponentString) == "function" then
                    local m = __MCF_SCOPE.ComponentString("HoldAngleShieldMode", "world")
                    if type(m) == "string" and m ~= "" then shieldMode = m end
                end
                if shieldMode == "world" then
                    local bias = 0
                    if type(__MCF_SCOPE.ComponentSetting) == "function" then
                        local vBias = __MCF_SCOPE.ComponentSetting("HoldAngleShieldBias")
                        if vBias ~= nil then bias = vBias end
                    end
                    local armRot = tonumber(ps.rot) or 0
                    baseAngle = bias - armRot
                end
            end
            local wux, wuy = AttachmentDir(ux, uy, sup, baseAngle, facing, mirrorDir)
-- 局部（格，y 向上）-> 世界（位置恒按 facing 镜像）
            local wx = ox + px * unit * facing
            local wy = oy + sup * py * unit
-- 层深（z）：spec.z 由 02_pose 的 RefreshAttachments / ArmorPiece 写入
-- （Components.HoldZ / ArmorZ* 统一减 1000 后的最终值）。
-- 必须显式传给引擎：联机时特效文件里的 LocalPosition.z 会被网络路径
-- 丢掉，只靠"附件最后创建"会把手臂压到护甲遮罩下面（手臂像被吞掉）。
-- 头盔左右两张贴图 z 不同，z 跟随当前生效的那张（zMirror 缺省回落 z）。
-- 选图：只有"朝左 且 镜像方向成立 且 镜像特效存在且建得出来"才换 _flip 图
            local effect = effMain
            if facing < 0 and mirrorDir and type(effMirror) == "string"
                and not self.mirrorMissing[effMirror] then
                effect = effMirror
            end
            local attZ = SafeAttZ(spec.z)
            if effect == effMirror and type(spec.zMirror) == "number" then
                attZ = spec.zMirror
            end
            if type(effect) == "string" and effect ~= "" then
                local slotKey = "att:" .. slot
                local forceRespawn = (self.bornNow ~= nil and self.bornNow[bone] == true)
-- 叠层只在所挂部件换过特效（id 变了）时重建一次：
-- 用 id 而不是 born，续命会刷新 born，但不会换 id；
-- 部件重建后不重建叠层，又会被引擎按创建先后压到护具下面。
                local isGlint = (string.sub(slot, 1, 6) == "glint_")
                local partId = nil
                local partEntry = self.slots[bone]
                if partEntry ~= nil then partId = partEntry.id end
                if isGlint then
                    self.glintPart = self.glintPart or {}
                    forceRespawn = (partId ~= nil and self.glintPart[slot] ~= partId)
                end
-- 手持件的世界锚点（贴图中心，含镜像/朝向修正后的最终位置）：
-- 外部表现层直接读它对准手持物（scripts/fishing_rod.lua 的鱼线起点），
-- 不用在层外再猜一遍手臂几何。
                if slot == "tool" then
                    self.holdWorldX, self.holdWorldY = wx, wy
-- 贴图"顶端朝哪边"的世界向量(引擎 SetEffectDirection 同口径):
-- 外部表现层用它 + 朝向换算竿尖等贴图空间锚点
                    self.holdWorldUX, self.holdWorldUY = wux, wuy
-- ★ 模块级注册表(键 = rig 人物 id):不依赖"外部模块拿到的 actor 对象 ==
-- rig 内部 self"这一层假设——两层万一不是同一张表,锚点照样可达
-- (scripts/fishing_rod.lua 的鱼线起点读取链:actor 字段 → 本注册表 → 几何估算)
-- ★ 键不允许是 nil：ghost（远端玩家）没有 rig id（Actor.New 不分配，只有
-- playerId），用 nil 做键会抛 "table index is nil"，把整次 ApplyPose 打断
-- —— 表现就是远端玩家手持物品的贴图永远渲染不出来（现场日志抓到的坑）。
-- ghost 回落用 playerId 做键，读取侧（fishing_rod 的 ResolveAnchor）同口径。
                    __MCF_SCOPE.HoldAnchorById = __MCF_SCOPE.HoldAnchorById or {}
                    local anchorKey = tonumber(self.id) or tonumber(self.playerId)
                    if anchorKey ~= nil then
                        __MCF_SCOPE.HoldAnchorById[anchorKey] =
                            { x = wx, y = wy, ux = wux, uy = wuy, item = self.holdItem }
                    end
                end
                local ok = self:PlacePart(slotKey, nil, effect,
                    wx, wy, wux, wuy, nowSec, forceRespawn, attZ)
                if ok and isGlint then self.glintPart[slot] = partId end
                if not ok and effect ~= effMain then
                    self.mirrorMissing[effect] = true
-- mirrorDir = false：退回原图时方向也不能取反（见 AttachmentDir 的说明）
                    local mx, my = AttachmentDir(ux, uy, sup, baseAngle, false)
-- 退回原图，层深也跟着退回主贴图的 z
                    self:PlacePart(slotKey, nil, effMain,
                        wx, wy, mx, my, nowSec, false, SafeAttZ(spec.z))
                end
            end
        end
    end
end
-- 每物理帧调用：算姿态 + 写特效（显示帧不重复写，避免引擎按新原点重算粒子）
function __MCF_SCOPE.ActorMT:ApplyPose(nowSec, dt)
    local skin = self.skin
    local parts = skin.parts
-- 绘制顺序（从后往前）：决定第一次生成特效的先后，也就是层序
    local draw = skin.drawOrder or skin.order or __MCF_SCOPE.Skin.DefaultPartNames()
    local pose = self.pose
    local unit = self.unit
    if type(unit) ~= "number" or unit <= 0 then unit = __MCF_SCOPE.DefaultUnit() end
    local sup = self.upSign
    if sup ~= 1 and sup ~= -1 then sup = 1 end
    local facing = self.facing or 1
    if facing < 0 then facing = -1 else facing = 1 end
    local ox, oy = self.x or 0, self.y or 0
    if self.dead then return end
-- 注入点选在 ox/oy 上：ApplyPose 下面既用它摆所有身体部件
-- （wx = ox + slot.cx * unit * facing），也把它传给 PlaceAttachments ——
-- 所以改这一处 = 身体 + 手持物 + 护具整体一起抖，不需要改任何部件代码。
-- 没有触发时 ShakeOffset 返回 0,0，不产生额外分支成本。
    if type(self.ShakeOffset) == "function" then
        local sx, sy = self:ShakeOffset()
        if sx ~= 0 or sy ~= 0 then
            ox, oy = ox + sx, oy + sy
        end
    end
    self:SolvePose(dt)
-- 副手渲染：每 5 个显示帧对一次账（物品/数量/变更帧变化才重建附件）。
-- 放在 PlaceAttachments 之前，同一帧就能按新规格摆位。
    if type(self.RefreshOffhand) == "function" then
        local tick = (tonumber(self.offhandTick) or 0) + 1
        if tick >= 5 then
            tick = 0
            MCF_Invoke(self.RefreshOffhand, self)
        end
        self.offhandTick = tick
    end
-- 受伤泛红：受击后短时把每个部件换成"同贴图 + 泛色"的特效
    local hurtUntil = tonumber(self.hurtFlashUntil)
    local hurtNow = (hurtUntil ~= nil) and (hurtUntil > (tonumber(nowSec) or 0))
    if hurtUntil ~= nil and not hurtNow then self.hurtFlashUntil = nil end
-- 记录本帧哪些身体部件是"新建/重建"的特效（用于让附件跟着重建）
    self.bornNow = {}
    for i = 1, #draw do
        local name = draw[i]
        local def = parts[name]
        local slot = pose[name]
        if def ~= nil and slot ~= nil then
-- 局部(格, y 向上) -> 世界：面朝左时镜像 x，纵轴按 sup 换算
            local wx = ox + slot.cx * unit * facing
            local wy = oy + sup * slot.cy * unit
-- 贴图"上"方向的世界向量（同样镜像 x、按 sup 换算 y）
            local ux = slot.ux * facing
            local uy = sup * slot.uy
-- 生成层深：部件 z（characters.lua 的 LayerZ，与 effects/actor_*.lua 一致）
-- 统一减 1000（地形层）。联机必须显式带 z，否则护甲遮罩会盖住手臂。
-- def.z 缺失回落躯干层（绝不能落到 0 —— 那会掉到地形后面）。
            local pz = (tonumber(def.z) or SafeBodyZ()) - 1000
-- 有 mirrorEffect 的部件（头 / 躯干 / 腿 / 腿遮罩 / 手臂 / 头饰）：
-- 面朝左时换成镜像贴图版本。两层同位置同层深就会双重绘制：贴图左右对称
-- 或全不透明时看不出来，但只要左右不对称（透明边、单侧的鼻子 / 头发 /
-- 裙摆褶边），底层原图就会从上层镜像的透明边缘漏出来。
-- 正确做法是用 PlacePart 自带的换贴图能力（02_pose.lua:301-303：同一个
-- 槽位换 effect 文件，先建新的再删旧的，同一帧不会闪空白），槽位名不变，
-- 附件 / bornNow 等簿记全部照旧。
            local mirrored = (facing < 0)
                and (def.mirrorEffect ~= nil)
                and (self.mirrorHead ~= false)
                and (self.mirrorMissing[def.mirrorEffect] ~= true)
-- 本帧要用的贴图：受伤期间优先泛红版，缺项逐级回落到原色
            local mainEffect = def.effect
            local mirrorEffect = def.mirrorEffect
            if hurtNow then
                if def.hurtEffect ~= nil then mainEffect = def.hurtEffect end
                if def.hurtMirrorEffect ~= nil then
                    mirrorEffect = def.hurtMirrorEffect
                elseif def.hurtEffect ~= nil then
                    mirrorEffect = def.hurtEffect
                end
            end
            if mirrored then
                local ok = self:PlacePart(name, def, mirrorEffect,
                    wx, wy, ux, uy, nowSec, nil, pz)
                if not ok then
                    -- 这一件的镜像贴图建不出来：先回落原图，按特效路径记账，
                    -- 其它部件照常镜像（不因为一件缺图就全身体都不翻）。
                    self:PlacePart(name, def, mainEffect,
                        wx, wy, ux, uy, nowSec, nil, pz)
                    self.mirrorMissing[mirrorEffect] = true
                    if not self.mirrorWarned then
                        self.mirrorWarned = true
                        if type(Log) == "function" then
                            Log("[MCF.Actors] mirror effect unavailable: "
                                .. tostring(mirrorEffect)
                                .. ", falling back to the unmirrored part")
                        end
                    end
                end
-- 清掉 #mirror 叠加层，避免双重绘制（升级热重载时尤其重要）
                self:ParkPart(name .. "#mirror")
            else
                self:PlacePart(name, def, mainEffect, wx, wy, ux, uy, nowSec, nil, pz)
                self:ParkPart(name .. "#mirror")
            end
-- 这个部件的特效是本帧刚创建/重建的（born == nowSec）：
-- 附件（工具/护甲）挂在它上面时也要跟着重建，
-- 否则部件被引擎重建后层序会顶到附件前面。
            local entry = self.slots[name]
            if entry ~= nil and entry.id ~= nil and entry.born == nowSec then
                self.bornNow[name] = true
            end
        end
    end
    self:PlaceAttachments(nowSec, facing, sup, unit, ox, oy)
    self.poseValid = true
end
-- 销毁
function __MCF_SCOPE.ActorMT:Destroy()
    for partName, entry in pairs(self.slots) do
        if entry ~= nil and entry.id ~= nil then
            __MCF_SCOPE.Rig.Cancel(entry.id)
        end
    end
    self.slots = {}
    self.dead = true
    self.alive = false
end
-- 对外写入接口
function __MCF_SCOPE.ActorMT:SetPosition(x, y)
    self.x = tonumber(x) or self.x
    self.y = tonumber(y) or self.y
end
function __MCF_SCOPE.ActorMT:GetPosition()
    return self.x, self.y
end
-- 世界坐标 -> 人物脚下的"格"坐标（排错用）
function __MCF_SCOPE.ActorMT:GetCellPosition()
    local u = self.unit
    if u == nil or u <= 0 then return nil end
    return self.x / u, self.y / u
end
function __MCF_SCOPE.ActorMT:SetVelocity(vx, vy)
    self.speedX = tonumber(vx) or 0
end
function __MCF_SCOPE.ActorMT:SetGrounded(on)
    self.grounded = on == true
end
function __MCF_SCOPE.ActorMT:SetInWater(on)
    self.inWater = on == true
end
function __MCF_SCOPE.ActorMT:SetCrouching(on)
    self.crouching = on == true
end
function __MCF_SCOPE.ActorMT:SetFacing(dir)
    if dir == nil then return end
    self.facing = (dir < 0) and -1 or 1
    self.facingManual = true
-- 朝向变了，头部世界目标角要重新对齐（否则会先朝旧方向再慢慢转）
    self.headSnap = true
end
-- 受伤泛红：从 nowSec 起让全身部件换用泛色贴图，持续 seconds 秒。
-- 只是本机表现（各端在命中结算后各自调用），不参与任何共同状态。
function __MCF_SCOPE.ActorMT:FlashHurt(nowSec, seconds)
    local now = tonumber(nowSec) or 0
    local span = tonumber(seconds)
    if span == nil or span <= 0 then return false end
    self.hurtFlashUntil = now + span
    return true
end
function __MCF_SCOPE.ActorMT:ClearFacing()
    self.facingManual = false
end
-- 切换皮肤 / 模型：销毁旧特效槽，按新模型的部件名重建姿态槽。
-- 调用方负责重新落地（SettleOnGround）和 ApplyPose。
function __MCF_SCOPE.ActorMT:SetSkin(skinId)
    local def = __MCF_SCOPE.Skin.Get(skinId)
    if def == nil then return false end
    self.skinId = skinId
    self.skin = def
-- 旧特效全部作废，下一帧 ApplyPose 会按新模型重新生成
    for _, entry in pairs(self.slots) do
        if entry ~= nil and entry.id ~= nil then __MCF_SCOPE.Rig.Cancel(entry.id) end
    end
    self.slots = {}
-- 姿态槽按新模型的部件名重建
    self.pose = {}
    local order = def.order or __MCF_SCOPE.Skin.DefaultPartNames()
    for i = 1, #order do
        self.pose[order[i]] = {
            rot = 0, ox = 0, oy = 0,
            ax = 0, ay = 0,
            ux = 0, uy = 1,
            axisX = 0, axisY = -1,
            cx = 0, cy = 0,
        }
    end
    self.mirrorMissing = {}
    self.mirrorWarned = false
    self.glintPart = {}
    self.poseValid = false
    self.headWorld = nil
    self.headSnap = true
    self.hurtFlashUntil = nil
-- ★ 播放动画途中换肤：姿态槽是新建的空表，但动画簿记（comp / t / finished）
-- 还是旧模型播到一半的状态 —— 一次性动作（挥剑 / 挖掘单发）的 finished 可能
-- 已经置位，姿态永远停在旧模型的末帧，和重建后的身体对不上，表现就是
-- "换完皮肤人卡在动作中间不动 / 部件错位"。同名 Play 又会因 comp 相同早退，
-- 状态机（state == target）也不会再调 Play —— 必须在这里强制重播一次。
-- comp 置 nil 让 Play 走完整初始化（t = 0 / finished = false / 事件游标归位）：
-- 循环动作回相位 0 只顿一瞬，一次性动作从头播完比卡死好。
    local cur = self.animName
    if cur ~= nil then
        self.comp = nil
        self:Play(cur)
    end
    return true
end
function __MCF_SCOPE.ActorMT:PlayAction(name, restart)
    return self:Play(name, { restart = restart })
end
function __MCF_SCOPE.ActorMT:GetState()
    return self.state, self.animName
end
-- 自检：整只人的包围盒（格）
-- 用来抓"单位算错"这类 bug：人应该只有 1.8 格高，单位写错会变成几十格。
-- 注意算的是**贴图范围**（中心 ± 半长），不是部件中心之间的距离。
function __MCF_SCOPE.ActorMT:Span()
    local pose = self.pose
    local order = (self.skin.drawOrder) or (self.skin.order) or __MCF_SCOPE.Skin.DefaultPartNames()
    local parts = self.skin.parts
    local unit = self.unit
    if unit == nil or unit <= 0 then return nil end
    local minX, maxX, minY, maxY
    for i = 1, #order do
        local name = order[i]
        local s = pose[name]
        local d = parts[name]
        if s ~= nil and d ~= nil then
            local half = (d.len or 0) * 0.5
            local x0 = (s.cx - half) * unit
            local x1 = (s.cx + half) * unit
            local y0 = (s.cy - half) * unit
            local y1 = (s.cy + half) * unit
            if minX == nil or x0 < minX then minX = x0 end
            if maxX == nil or x1 > maxX then maxX = x1 end
            if minY == nil or y0 < minY then minY = y0 end
            if maxY == nil or y1 > maxY then maxY = y1 end
        end
    end
    if minX == nil then return nil end
    return maxX - minX, maxY - minY
end
