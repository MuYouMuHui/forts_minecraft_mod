-- pose：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.actor_rig -- 本机模块上下文
function __MCF_SCOPE.ActorMT:SolvePose(dt)  -- cx, cy 贴图中心（格，人物局部）
    dt = tonumber(dt) or 0
    local skin = self.skin
    local parts = skin.parts
    local order = skin.order or __MCF_SCOPE.Skin.DefaultPartNames()
    local C = self.comp
    local pose = self.pose
    for i = 1, #order do
        local name = order[i]
        local def = parts[name]
        if def ~= nil then
            local slot = pose[name]
            if slot == nil then
                slot = { rot = 0, ox = 0, oy = 0, ax = 0, ay = 0,
                    ux = 0, uy = 1, axisX = 0, axisY = -1, cx = 0, cy = 0 }
                pose[name] = slot
            end
-- 1) 动画采样：角度(度) + 挂点偏移(格)
            local rot, ox, oy = 0, 0, 0
-- 叠加层（poseAs）：部件名不在动画表里（SamplePart 拿不到关键帧），
-- 静止不动就会和身体错位。所以角度直接沿用宿主，位置仍按自己的父/挂点算。
            local as = def.poseAs
            local host = (as ~= nil) and pose[as] or nil
            if host ~= nil then
                -- host.rot 已经是宿主乘过 swing 的最终角，这里不能再乘一次；
                -- poseAsBias 是绕自己挂点的额外偏角（手里的剑斜着拿 vs 顺着胳膊）
                rot = host.rot + (tonumber(def.poseAsBias) or 0)
            else
                if C ~= nil then
                    local sampleT = self.t
                    if (name == "armR" or name == "armL") and self.mineArmT ~= nil
                        and type(self.animName) == "string" and self.animName:find("mine", 1, true) ~= nil then
                        sampleT = self.mineArmT
                    end
                    rot, ox, oy = __MCF_SCOPE.Anim.SamplePart(C, name, sampleT)
                end
                rot = (tonumber(rot) or 0) * (def.swing or 1)
            end
            slot.rot = rot
            slot.ox = ox
            slot.oy = oy
-- 2) 挂点
            local ax, ay
            if def.parent == nil then
                local pv = def.pivot
                ax = ((pv and pv.x) or 0) + ox
                ay = ((pv and pv.y) or 0) + oy
            else
                local ps = pose[def.parent]
                local pd = parts[def.parent]
                local at = def.attach
                if ps == nil or pd == nil or at == nil then
                    ax, ay = ox, oy
                else
-- 父部件的轴线方向（父"上"方向按 up 取正负）
                    local pux, puy = ps.axisX, ps.axisY
-- 父部件的"右"方向：把 (0,1) 转 -90 度得 (1,0)，再跟着父转
                    local prx, pry = ps.uy, -ps.ux
-- 基准点：父部件的远端（默认）还是挂点
                    local bx, by
                    if at.ref == "pivot" then
                        bx, by = ps.ax, ps.ay
                    else
                        bx = ps.ax + pux * (pd.len or 0)
                        by = ps.ay + puy * (pd.len or 0)
                    end
                    ax = bx + pux * (at.along or 0) + prx * (at.lateral or 0) + ox
                    ay = by + puy * (at.along or 0) + pry * (at.lateral or 0) + oy
                end
            end
            slot.ax, slot.ay = ax, ay
-- 头追鼠标：把动画里的头部角度换成"看向鼠标"的角度
            local headAnimatedByDeath = (self.vitalsDown == true)
                or (self.animName == "die")
            if name == "head" and headAnimatedByDeath then
-- 保持动画采样的头部角度（rot 已在上面按 swing 算好），不做任何覆盖
            elseif name == "head" and self.aimActive
                and self.aimX ~= nil and self.aimY ~= nil
-- aimActive 恒 false。现在为了让**手臂**也能跟随对方的瞄准方向，
-- ghost 的 aimActive 会被打开（见 remote.lua 的 ApplyGhostAim），
-- 于是这个分支会先命中 —— 头部就会从"广播来的世界角"改走
-- "按瞄准点反算"，两者的算法不同（这里是相对脖子求角，那边直接用
-- 世界角），远端看起来会有一点偏差，而且会跟 pose 包的更新节奏打架。
                and self.headOverride == nil then
                local unit = self.unit or __MCF_SCOPE.DefaultUnit()
                local sup = self.upSign
                if sup ~= 1 and sup ~= -1 then sup = 1 end
                local facing = self.facing or 1
                if facing < 0 then facing = -1 else facing = 1 end
-- 脖子（头挂点）的世界坐标
                local neckWX = self.x + ax * unit * facing
                local neckWY = self.y + sup * ay * unit
                local dx = self.aimX - neckWX
                local dy = (self.aimY - neckWY) * sup
-- 鼠标贴到脖子上时角度会乱跳：留 0.05 格的死区，保持上一帧角度
                local minDist = 0.05 * unit
                if dx * dx + dy * dy > minDist * minDist then
                    local alpha = math.deg(__MCF_SCOPE.Atan2(dy, dx))
                    local thetaRaw
                    if facing > 0 then
                        thetaRaw = __MCF_SCOPE.Wrap180(alpha)
                    else
                        thetaRaw = __MCF_SCOPE.Wrap180(180.0 - alpha)
                    end
                    local upMax = tonumber(self.lookUpMax) or 0
                    local downMax = tonumber(self.lookDownMax) or 0
                    if upMax < 0 then upMax = 0 end
                    if downMax < 0 then downMax = 0 end
-- 超过 90 度头会翻过去（头发朝下），夹在 90
                    if upMax > 90 then upMax = 90 end
                    if downMax > 90 then downMax = 90 end
                    local thetaClamped
                    if thetaRaw >= -downMax and thetaRaw <= upMax then
                        thetaClamped = thetaRaw
                    elseif thetaRaw > 90 or thetaRaw < -90 then
-- 目标在身后、但当前朝向不能翻（移动中 / 外部锁定朝向）：
-- 头够不到就"看向移动方向"或抬/低到极限，
-- 不要为了够身后把脖子拧成 180 度。
                        local adx, ady = math.abs(dx), math.abs(dy)
                        if ady < adx * 0.15 then
                            thetaClamped = 0
                        elseif dy >= 0 then
                            thetaClamped = upMax
                        else
                            thetaClamped = -downMax
                        end
                    else
                        thetaClamped = __MCF_SCOPE.Clamp(thetaRaw, -downMax, upMax)
                    end
-- 目标"世界朝向角"（0 右 / 90 上 / 180 左 / -90 下）
                    local betaTarget
                    if facing > 0 then
                        betaTarget = thetaClamped
                    else
                        betaTarget = __MCF_SCOPE.Wrap180(180.0 - thetaClamped)
                    end
                    if self.headWorld == nil or self.headSnap then
                        self.headWorld = betaTarget
                        self.headSnap = false
                    else
                        local speed = tonumber(self.headTurnSpeed) or 0
                        local k = 1 - math.exp(-speed * dt)
                        if k < 0 then k = 0 elseif k > 1 then k = 1 end
                        if k > 0 then
                            local delta = __MCF_SCOPE.Wrap180(betaTarget - self.headWorld)
                            self.headWorld = __MCF_SCOPE.Wrap180(self.headWorld + delta * k)
                        end
                    end
-- 回到局部角度：夹紧一次，保证永远不翻过头
                    local thetaFinal
                    if facing > 0 then
                        thetaFinal = self.headWorld
                    else
                        thetaFinal = __MCF_SCOPE.Wrap180(180.0 - self.headWorld)
                    end
                    thetaFinal = __MCF_SCOPE.Clamp(thetaFinal, -downMax, upMax)
                    rot = thetaFinal
                    slot.rot = rot
                end
            elseif name == "head" and self.headOverride ~= nil
                and headAnimatedByDeath ~= true then
-- 远端头部（ghost）：直接用广播来的"世界朝向角"
                local facing = self.facing or 1
                if facing < 0 then facing = -1 else facing = 1 end
                local upMax = tonumber(self.lookUpMax) or 0
                local downMax = tonumber(self.lookDownMax) or 0
                if upMax < 0 then upMax = 0 end
                if downMax < 0 then downMax = 0 end
                if upMax > 90 then upMax = 90 end
                if downMax > 90 then downMax = 90 end
                local beta = __MCF_SCOPE.Wrap180(tonumber(self.headOverride) or 0)
                local theta
                if facing > 0 then
                    theta = beta
                else
                    theta = __MCF_SCOPE.Wrap180(180.0 - beta)
                end
                theta = __MCF_SCOPE.Clamp(theta, -downMax, upMax)
                rot = theta
                slot.rot = rot
            end
-- 拉弓时：双臂都指向鼠标
-- 拉弓时两臂的跟随
-- armR（持弓手）—— 永远跟随鼠标（受 DrawArmFollow 总开关约束）。
-- armL（空手） —— 由 DrawLeftArmFollow 控制，**默认 true**。
            local armFollow = (name == "armR")
            if name == "armL" then
                armFollow = (__MCF_SCOPE.ComponentFlag("DrawLeftArmFollow", true) == true)
            end
            if armFollow and (self.drawActive == true or self.raisedPose == true)
                and self.aimActive and self.aimX ~= nil and self.aimY ~= nil
                and self.vitalsDown ~= true and self.animName ~= "die"
                and __MCF_SCOPE.ComponentFlag("DrawArmFollow", true) ~= false then
                local unit = self.unit or __MCF_SCOPE.DefaultUnit()
                local sup = self.upSign
                if sup ~= 1 and sup ~= -1 then sup = 1 end
                local facing = self.facing or 1
                if facing < 0 then facing = -1 else facing = 1 end
-- 肩关节（手臂挂点）的世界坐标
                local shWX = self.x + ax * unit * facing
                local shWY = self.y + sup * ay * unit
                local dx = self.aimX - shWX
                local dy = self.aimY - shWY
-- 鼠标压在肩上时角度会乱跳：留 0.05 格死区，保持动画角度
                local minDist = 0.05 * unit
                if dx * dx + dy * dy > minDist * minDist then
                    local theta = math.deg(__MCF_SCOPE.Atan2(facing * dx, -sup * dy))
                    theta = __MCF_SCOPE.Wrap180(theta)
-- 历史坑（务必别单独看某一个键）：
-- 合计 −20°。截图里手臂明显低于鼠标方向（红线比鼠标低一截），
-- 手臂轴线严格指向鼠标。
-- 想再抬一点：把 DrawArmAngleOffset 调正（+5 / +10），不要动 DrawArmDrop。
                    theta = theta + (tonumber(__MCF_SCOPE.ComponentSetting("DrawArmAngleOffset")) or 0)
-- 目标在身后（θ<0）：夹到"正上 / 正下"里更近的一侧，
-- 不让手臂反关节翻到背后去
                    if theta < 0 then
                        theta = (theta < -90) and 180 or 0
                    elseif theta > 180 then
                        theta = 180
                    end
-- 第二层下压（DrawArmDrop）：默认 0 = 不压。
-- 保留这段是为了"略低于鼠标"的观感可调（给 3~5），压完再夹一次防反关节。
                    local drop = tonumber(__MCF_SCOPE.ComponentSetting("DrawArmDrop")) or 0
                    if drop ~= 0 then
                        theta = theta - drop
                        if theta < -90 then theta = -90 end
                        if theta > 180 then theta = 180 end
                    end
                    rot = theta
                    slot.rot = rot
-- align 模式：记下"出手点 → 鼠标"的**局部角**，供 03_animation 摆正弓身
                    if name == "armR" then
                        local rcfg = nil
                        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
                            rcfg = MCFActors.Settings.Ranged
                        end
                        local mFwd, mUp = 0.7, 1.25
                        if type(rcfg) == "table" then
                            local vFwd = tonumber(rcfg.MuzzleForward)
                            if vFwd ~= nil then mFwd = vFwd end
                            local vUp = tonumber(rcfg.MuzzleUp)
                            if vUp ~= nil then mUp = math.abs(vUp) end
                        end
                        local mSign = facing
                        local aimWorldDx = self.aimX - self.x
                        if aimWorldDx < -1e-6 then
                            mSign = -1
                        elseif aimWorldDx > 1e-6 then
                            mSign = 1
                        end
                        local mfx = self.x + mSign * unit * mFwd
                        local mfy = self.y + sup * unit * mUp
                        local adx = self.aimX - mfx
                        local ady = self.aimY - mfy
                        if adx * adx + ady * ady > minDist * minDist then
                            self.bowAimLocalDeg = __MCF_SCOPE.Wrap180(
                                math.deg(__MCF_SCOPE.Atan2(facing * adx, -sup * ady)))
                        else
-- 鼠标压在出手点上：放弃对齐，回落 fixed 角，避免角度乱跳
                            self.bowAimLocalDeg = nil
                        end
                    end
                end
            end
-- DrawPullArmAngle（-42°，往后下方收 = 拉弦姿势）。用户看图后明确
-- "不需要拉弦"，所以整段删除 —— 现在 armL 与 armR 共用上面那套
-- "指向鼠标"的计算，两臂朝向完全一致。
-- 3) 贴图上方向：绕 z 轴逆时针转 rot 度
            local ux, uy = __MCF_SCOPE.Rig.UpVector(rot)
            slot.ux, slot.uy = ux, uy
-- 4) 部件延伸方向
            local axx, axy
            if def.up then
                axx, axy = ux, uy
            else
                axx, axy = -ux, -uy
            end
            slot.axisX, slot.axisY = axx, axy
-- 5) 贴图中心 = 挂点 + 延伸方向 * 半长
            local half = (def.len or 0.5) * 0.5
            slot.cx = ax + axx * half
            slot.cy = ay + axy * half
        end
    end
end
-- 摆特效
function __MCF_SCOPE.ActorMT:PlacePart(slotKey, def, effectFile, wx, wy, ux, uy, nowSec, forceRespawn, z)
-- z = 本精灵的生成层深（可选，nil/省略 = 0，即老行为）。
-- 曾经把 z 参数整条删掉、只靠"创建顺序"分层 —— 单人没问题，
-- 但联机时引擎的网络特效路径带不上特效文件里的 LocalPosition.z，
-- 所有部件退化成同层，护甲遮罩（最后创建）就会把手臂盖住。
-- 所以现在每个部件 / 附件都必须显式带 z（数值来自 characters.lua 的
-- 部件 z 字段和 Components 的 HoldZ / ArmorZ*，已统一减 1000）。
-- Spawn 和 Follow 都要传：Follow 若不传，引擎在联机下可能把 z 重置回 0。
    local entry = self.slots[slotKey]
    if forceRespawn and entry ~= nil and entry.id ~= nil then
-- 附件也跟着重建一次，让附件重新变成"更新"的那个。
-- 先建新的再删旧的，同一帧不会闪空白。
        local id = __MCF_SCOPE.Rig.Spawn(effectFile, wx, wy, ux, uy, z)
        if id ~= nil then
            __MCF_SCOPE.Rig.Cancel(entry.id)
            self.slots[slotKey] = { id = id, born = nowSec, effect = effectFile }
            return true
        end
-- 新特效建不出来：旧的还能用就先用旧的
        if __MCF_SCOPE.Rig.Follow(entry.id, wx, wy, ux, uy, z) then
            entry.born = __MCF_SCOPE.Rig.KeepAlive(entry.id, entry.born, nowSec)
            return true
        end
        self.slots[slotKey] = nil
        entry = nil
    end
    if entry ~= nil and entry.id ~= nil then
-- 换贴图（例如面朝左时切到镜像头部）：先建新的，再删旧的，
-- 同一帧里只会剩下新特效，不会闪一帧空白。
        if entry.effect == nil then entry.effect = effectFile end
        if entry.effect == effectFile then
            if __MCF_SCOPE.Rig.Follow(entry.id, wx, wy, ux, uy, z) then
                entry.born = __MCF_SCOPE.Rig.KeepAlive(entry.id, entry.born, nowSec)
                return true
            end
            self.slots[slotKey] = nil
        else
            local id = __MCF_SCOPE.Rig.Spawn(effectFile, wx, wy, ux, uy, z)
            if id ~= nil then
                __MCF_SCOPE.Rig.Cancel(entry.id)
                self.slots[slotKey] = { id = id, born = nowSec, effect = effectFile }
                return true
            end
-- 新特效建不出来：旧特效还能用就先用旧的（宁可贴图旧也别消失）
            if __MCF_SCOPE.Rig.Follow(entry.id, wx, wy, ux, uy, z) then
                entry.born = __MCF_SCOPE.Rig.KeepAlive(entry.id, entry.born, nowSec)
                return true
            end
            self.slots[slotKey] = nil
        end
    end
    local id = __MCF_SCOPE.Rig.Spawn(effectFile, wx, wy, ux, uy, z)
    if id ~= nil then
        self.slots[slotKey] = { id = id, born = nowSec, effect = effectFile }
        return true
    end
    return false
end
-- 取消并移除一个特效槽（例如面朝右时不再需要镜像头）
function __MCF_SCOPE.ActorMT:ParkPart(slotKey)
    local entry = self.slots[slotKey]
    if entry ~= nil then
        if entry.id ~= nil then __MCF_SCOPE.Rig.Cancel(entry.id) end
        self.slots[slotKey] = nil
    end
end
-- 组件：手持工具 / 护具遮罩
-- ★ 层深数值全部引用 characters.lua 的 LayerZ 总表（唯一层深来源，
-- 与 effects/ 下对应特效文件的 MCF_Effect z 同步）。PlacePart 会统一
-- 再减 1000（地形层）。不再有任何两个槽位共用同一 z。
local __MCF_LZ = (type(MCFActors) == "table" and type(MCFActors.Settings) == "table"
    and MCFActors.Settings.LayerZ) or {}
__MCF_SCOPE.COMPONENT_DEFAULT = {
    HoldBone = "armR",
    HoldAlongGrip = 0.34,
-- 垂直方向：手柄末端在局部 x=-0.32，取反 => 中心往 facing 反方向挪
    HoldLateralGrip = -0.32,
-- 手柄末端相对贴图中心的偏移（格，贴图局部坐标：y 向上）
    HoldGripX = -0.2486,
    HoldGripY = -0.2893,
-- 斧头单独一组：手柄在左上
    HoldGripAxeX = -0.2561,
    HoldGripAxeY = 0.3096,
-- 握持位置：0 = 握在手柄最末端，1 = 握到贴图中心
    HoldGripPull = 0.35,
    HoldAlongFine = -0.02,
    HoldLateralFine = 0.02,
    HoldLength = 0.75,  -- 工具贴图的世界长度（必须 = effects/tool_*.lua 的 length）
    HoldAngle = -45,
-- 层深（z）参数：联机时引擎网络特效路径带不上特效文件里的 LocalPosition.z，
-- 只靠"附件最后创建"会把手臂压到护甲遮罩下面（看起来像被吞掉）。
-- 所以生成/跟随都要显式带 z；数值来自 LayerZ（两边已同步）。
    HoldZ = __MCF_LZ.hold or -0.54,  -- 手持工具/武器/食物/弓/盾（tool_*.lua 统一值）
    ArmorZHelmetL = __MCF_LZ.helmet or -0.50,
    ArmorZHelmetR = __MCF_LZ.helmet or -0.50,  -- 头盔-面朝左（与右侧同层深）
    ArmorZBody = __MCF_LZ.chest or -0.46,  -- 胸甲躯干（armor_*_body.lua）
    ArmorZArmL = __MCF_LZ.armorArmL or -0.12,  -- 胸甲-后臂袖套（armor_*_armL.lua）
    ArmorZArmR = __MCF_LZ.armorArmR or -0.62,  -- 胸甲-前臂袖套（armor_*_armR.lua）
    ArmorZLeggingsL = __MCF_LZ.leggingL or -0.32,  -- 护腿-后（分侧，不再与腿同 z）
    ArmorZLeggingsR = __MCF_LZ.leggingR or -0.38,  -- 护腿-前
    ArmorZBootsL = __MCF_LZ.bootL or -0.34,  -- 靴子-后
    ArmorZBootsR = __MCF_LZ.bootR or -0.40,  -- 靴子-前
    ArmbandLength = 0.5,  -- 臂章贴图长度（= 手臂贴图 length，保证逐行对齐）
    ArmorLength = 0.5,  -- 护具遮罩长度：必须和 part_common 的 length 一致
-- 剑 / 食物（武器与食物系统）
    HoldGripSwordX = -0.6019,
    HoldGripSwordY = -0.6009,
    HoldGripFoodX = 0,
    HoldGripFoodY = 0,
-- 剑的朝向：贴图自带刃头 +45°，转 -45° => 刃头水平朝前（约 +8°）
-- （和镐 -50 得到 +15° 的"接近水平"是同一个思路）
    HoldAngleSword = -45,
-- 食物朝向：竖着拿（0 = 贴图和手臂同向）
    HoldAngleFood = 0,
-- 剑取 1.05：刃尖离手约 1.31 格（镐约 0.71 格），
-- 配 1.9 格高的人物正好到胸口以上，不会像匕首。
    HoldLengthSword = 1.05,
-- 三叉戟：竖版整戟（28x124，戟尖朝上）。剑那套握点是 1.05 方格的对角，
-- 套到只有 0.3 格宽的戟上会让手悬在戟柄外面，所以单独给一套。
-- 握点 = 贴图中心到"手要握的那一点"的位移（格），长度变了要同步缩放。
    HoldGripTridentX = 0,
    HoldGripTridentY = -0.50,
    HoldAngleTrident = -45,
    HoldLengthTrident = 1.80,
    HoldLengthFood = 0.48,
-- 长矛：长柄斜持，握点借工具那套；枪尖俯仰由姿态层按状态锁定
    HoldGripSpearX = -0.2486,
    HoldGripSpearY = -0.2893,
    HoldLengthSpear = 1.35,
-- 待机枪尖俯仰（度，正 = 枪尖朝上斜）
-- 只影响握点补偿（grip 旋转角）与"未锁俯仰时"的渲染角；站立待机已被
-- SpearIdlePitch 锁成 45 度（见 03_animation），这里取 45 − 45 − 手臂角(≈9)
-- 让握点补偿与锁定角一致，手臂握在杆上的位置不漂。
    HoldAngleSpear = -9,
-- 冲锋三阶段枪尖俯仰（度，0 = 水平；压制段最平，脱力段上抬）
    SpearChargePitch1 = 0,
    SpearChargePitch2 = 5,
    SpearChargePitch3 = 12,
-- 待机枪尖世界仰角（度）：需求"手持长矛保持 45 度"，仅 spear_idle 动画时锁定
    SpearIdlePitch = 45,
-- 突刺时枪尖俯仰（度，略向下 = 水平前刺）
    SpearThrustPitch = -2,
-- 副手：层深 / 待机摆幅 / 呼吸浮沉（主手在 armR、副手在 armL，相位错开）
    OffhandZ = -0.56,
    OffhandSway = 4,
    OffhandBob = 0.012,
    OffhandHold = true,
-- 盾牌：握点在掌心，长度对齐 effects/tool_shield.lua 的 1.15
    HoldGripShieldX = 0,
    HoldGripShieldY = 0,
    HoldAngleShield = 20,
    HoldAngleShieldBias = 0,
    HoldAngleShieldMode = "world",
    HoldLengthShield = 1.15,
-- 弓的对齐模式（字符串/数字混在同一个表里：ComponentSetting 只取 tonumber，
-- 所以字符串键必须用 ComponentString 读，这里给的是"未配置时的兜底值"）
    HoldAngleBowMode = "align",
    HoldAngleBowPerp = 90,
    HoldAngleBowTilt = -45,
}
function __MCF_SCOPE.ComponentSetting(key)
    local cfg = nil
    if type(MCFActors.Settings) == "table" then cfg = MCFActors.Settings.Components end
    if type(cfg) == "table" then
        local v = tonumber(cfg[key])
        if v ~= nil then return v end
    end
    return __MCF_SCOPE.COMPONENT_DEFAULT[key]
end
-- 手持配置的运行时自检
__MCF_SCOPE.holdConfigWarned = false
function __MCF_SCOPE.HoldConfigState()
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.Components
    end
    if type(cfg) ~= "table" then return "missing" end
-- 这几项是 config/components.lua 一定会写的数字项；一个都没有 = 没读到
    local probes = { "HoldAngle", "HoldAngleBow", "HoldGripBowX", "HoldGripBlockX" }
    local seen = 0
    for i = 1, #probes do
        if type(cfg[probes[i]]) == "number" then seen = seen + 1 end
    end
    if seen == 0 then return "empty" end
    return "ok"
end
-- 把自检结论写进日志（幂等：同一个进程只写一次）
function __MCF_SCOPE.HoldConfigWarn()
    if __MCF_SCOPE.holdConfigWarned then return end
    local state = __MCF_SCOPE.HoldConfigState()
    if state == "ok" then
        __MCF_SCOPE.holdConfigWarned = true
        return
    end
    __MCF_SCOPE.holdConfigWarned = true
    local msg = "[MCF.Rig] hold config " .. state
        .. "（手持握点/角度全部回落到脚本默认值 —— 手上会看不见物品）"
        .. " HoldAngle=" .. tostring(__MCF_SCOPE.ComponentSetting("HoldAngle"))
        .. " HoldAngleBow=" .. tostring(__MCF_SCOPE.ComponentSetting("HoldAngleBow"))
    if type(LogToFile) == "function" then MCF_Invoke(LogToFile, msg) end
end
-- 布尔型组件参数（目前只有 DrawArmFollow 这类开关）
function __MCF_SCOPE.ComponentFlag(key, fallback)
    local cfg = nil
    if type(MCFActors.Settings) == "table" then cfg = MCFActors.Settings.Components end
    if type(cfg) == "table" then
        local v = cfg[key]
        if type(v) == "boolean" then return v end
    end
    local def = __MCF_SCOPE.COMPONENT_DEFAULT[key]
    if type(def) == "boolean" then return def end
    return fallback
end
-- 字符串型组件参数（目前只有 HoldBone）
function __MCF_SCOPE.ComponentString(key, fallback)
    local cfg = nil
    if type(MCFActors.Settings) == "table" then cfg = MCFActors.Settings.Components end
    if type(cfg) == "table" then
        local v = cfg[key]
        if type(v) == "string" and v ~= "" then return v end
    end
    return fallback
end
-- 组件特效文件路径：<模组根>/effects/<kind>_<name>.lua（根由路径层提供）
__MCF_SCOPE.sidInstance = MCF_SID -- 装载期捕获 actors 实例（运行期全局可能被其它模组的引导改指）
function __MCF_SCOPE.ComponentEffect(kind, name)
    return __MCF_SCOPE.sidInstance.Join("effects/" .. tostring(kind) .. "_" .. tostring(name) .. ".lua")
end
MCFActors.ComponentEffect = __MCF_SCOPE.ComponentEffect
-- 手持特效名解析（含"拉弓阶段"与"缺图回退"）
-- 参数：
-- kind 物品类别（"tool" / "sword" / "bow" / "food" / "block" / "armor"）
-- item 物品名（与 effects/tool_<item>.lua 的文件名一一对应）
-- mirror true = 要 _flip 镜像版
function __MCF_SCOPE.HoldEffectFor(kind, item, mirror, stage)
    if type(item) ~= "string" or item == "" then return nil end
-- 工坊编号 / 外部模组常用 "命名空间:物品名" 注册（"3850058325:flame_sword"）。
-- 手持贴图清单与 effects/tool_<name>.lua 都按基础名建文件，前缀不剥掉就会
-- 整类物品回退成通用方块贴图（顺带也就没有可挂遮罩的手持模型）。
    local name = item
    if type(MCF_ItemBase) == "function" then
        local base = MCF_ItemBase(item)
        if base ~= "" then name = base end
    end
-- ① 弓：按拉弓阶段换贴图（这是"拉弓阶段驱动的手持特效文件"的落点）
    if kind == "bow" then
        stage = math.floor(tonumber(stage) or 0)
        local cfg = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            cfg = MCFActors.Settings.Ranged
        end
-- 弩：阶段贴图表不同，且阶段 4 = 已装填（含箭的贴图）
        local isCrossbow = false
        if type(MCFPlayers) == "table" and type(MCFPlayers.WeaponKindOf) == "function" then
            isCrossbow = (MCFPlayers.WeaponKindOf(item) == "crossbow")
        end
        local stageEffect = nil
        if type(cfg) == "table" then
            stageEffect = isCrossbow and cfg.crossbowStageEffect or cfg.bowStageEffect
        end
        if isCrossbow and stage >= 4 then
            name = "crossbow_arrow"
        elseif type(stageEffect) == "table" then
            local mapped = stageEffect[stage + 1]
            if type(mapped) == "string" and mapped ~= "" then name = mapped end
        else
-- 没有配置就用内置默认：0 段是收弓，1~3 段是拉弓的三张原版贴图
            local defaults = { "bow", "bow_pulling_0", "bow_pulling_1", "bow_pulling_2" }
            if stage < 0 then stage = 0 end
            if stage > 3 then stage = 3 end
            name = defaults[stage + 1]
        end
    end
-- ② 缺图回退：清单里没有这个物品 -> 用通用方块贴图
-- 清单值两种：true = 贴图名与物品名相同；字符串 = 改用这张贴图
-- （附魔书按词条共用一张：物品 id 带等级后缀，贴图只有一张）
    local assets = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        assets = MCFActors.Settings.HoldAssets
    end
    -- 各等级共用同一词条贴图；附魔书不需要镜像文件。
    if string.sub(name, 1, 10) == "ench_book_" then
        local base = string.gsub(name, "_%d+$", "") -- 去除等级后缀。
        if type(assets) ~= "table" or assets[base] ~= true then base = "enchanted_book" end
        return __MCF_SCOPE.ComponentEffect("tool", base)
    end
    if type(assets) == "table" then
        local entry = assets[name]
        if type(entry) == "string" and entry ~= "" then
-- 别名：一张贴图服务一批物品（附魔书按词条共用，物品 id 带等级后缀）
            name = entry
        elseif entry ~= true then
            local fallback = nil
            if type(MCFActors.Settings.Components) == "table" then
                fallback = MCFActors.Settings.Components.HoldFallbackEffect
            end
            if type(fallback) ~= "string" or fallback == "" then fallback = "block_generic" end
            name = fallback
        end
    end
    local file = mirror and (name .. "_flip") or name
    return __MCF_SCOPE.ComponentEffect("tool", file)
end
-- 长矛物品判定：握持/动画每帧都会问，按物品名缓存一次
__MCF_SCOPE.spearItemCache = {}
function __MCF_SCOPE.IsSpearItem(item)
    if type(item) ~= "string" or item == "" then return false end
    local cache = __MCF_SCOPE.spearItemCache
    local hit = cache[item]
    if hit ~= nil then return hit end
    local isSpear = false
    if type(MCFPlayers) == "table" and type(MCFPlayers.WeaponKindOf) == "function" then
        isSpear = (MCFPlayers.WeaponKindOf(item) == "spear")
    end
    cache[item] = isSpear
    return isSpear
end
-- 三叉戟物品判定：竖版贴图 + 独立握点，握持层每帧都会问，按物品名缓存一次
__MCF_SCOPE.tridentItemCache = {}
function __MCF_SCOPE.IsTridentItem(item)
    if type(item) ~= "string" or item == "" then return false end
    local cache = __MCF_SCOPE.tridentItemCache
    local hit = cache[item]
    if hit ~= nil then return hit end
    local isTrident = (item == "trident")
    cache[item] = isTrident
    return isTrident
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.__MCF_SCOPE = __MCF_SCOPE
__MCF_SCOPE.__MCF_LZ = __MCF_LZ
