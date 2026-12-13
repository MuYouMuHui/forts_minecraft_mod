local __MCF_SCOPE = MCFModules.actor_rig -- 本机模块上下文
-- 前置分片声明的共用依赖
local __MCF_SCOPE = __MCF_SCOPE.__MCF_SCOPE
local __MCF_LZ = __MCF_SCOPE.__MCF_LZ
-- 方块类不生成镜像
-- "矿石原木木板树苗工作台熔炉箱子之类的的不用镜像吧，直接用
-- ui/block/icon 小图标即可，不需要这么多重复的"
function __MCF_SCOPE.HoldSkipsMirror(kind, item)
-- 护甲手持同样**不镜像**。
-- 贴图来自 ui/item/<护甲名>.png，没有 _flip 版本；armor 的镜像侧会直接
-- 沿用同一张图（03_animation 对 mirrorEffect == nil 会跳过镜像分支）。
    if kind == "armor" then return true end
-- 方块 / 矿石 / 锭 / 材料（kind = "block"）一律不镜像：等距小图标翻转没有
-- 信息量，这批 _flip 文件此前已按需求删除。
    if kind == "block" then return true end
-- 铁锭 / 食物 / 矿石 / 不死图腾 / 铁粒这类**单个物品**不镜像。
-- 锭 / 图腾 / 铁粒 / 箭矢 / 原矿本来就落进 "block" 分派，上面一条已覆盖；
-- 这里补上 "food"——食物贴图翻过来还是那张图，白多一套 _flip 资源，
-- 对应的 tool_<食物名>_flip.lua / .png 已随本需求删除。
-- 保留镜像的只剩：剑 / 弓（含拉弓阶段）/ 工具 / 盾牌——贴图侧视带方向。
    if kind == "food" then return true end
    return false
end
-- 剑类 / 工具类手持贴图开关
function __MCF_SCOPE.HoldVisible(kind, tool)
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.Components
    end
-- 配置表缺失（老包）：保持原来的显示行为
    if type(cfg) ~= "table" then return true end
    if type(tool) == "string" and tool ~= "" then
        return cfg.HoldTools == true
    end
-- 防御性：万一将来有人直接把 kind="tool" 传进来（KINDS 白名单会拦掉，
-- 但这里也认，免得"工具类不显示"的开关漏掉这条路径）。
    if kind == "tool" then
        return cfg.HoldTools == true
    end
    if kind == "sword" then
        return cfg.HoldSword == true
    end
    return true
end
-- 弓**不跟随鼠标**
-- 用户反馈"弓不要跟随鼠标转动"后已移除 —— 弓现在始终用
-- config/components.lua 的 HoldAngleBow 固定角，姿态稳定。
-- 射箭方向由 player/vitals/07_ranged.lua 的 BowFire 自己算（走 MouseWorld），
-- 与这里无关，删掉不影响弹道。
-- 设置 / 移除一个组件槽；spec = nil 表示移除
-- 握持规格（kind -> 握点 / 角度 / 长度 / 特效），左右手共用
-- 返回 spec 表（不含 bone / effect），或 nil 表示这个物品拿不出来。
function __MCF_SCOPE.HoldSpecFor(kind, item, tool, mirror)
    if kind ~= nil then
        if type(item) ~= "string" or item == "" then return nil end
    elseif tool == nil then
        return nil
    end
    local S = __MCF_SCOPE.ComponentSetting
-- 手的位置：骨骼末端(0.675) - 手臂贴图长度(0.5) = 0.175
-- （挂点 "far" 用骨骼末端，但玩家看到的"手"在贴图末端）
    local boneLen = 0.675
    local armTexLen = 0.5
    local handAlong = -(boneLen - armTexLen)
    local gripX, gripY
    if __MCF_SCOPE.IsTridentItem(item) then
-- 三叉戟：竖版整戟贴图，握点取柄上一点（剑那套是方格对角，手会落在戟柄外）
        gripX = S("HoldGripTridentX")
        gripY = S("HoldGripTridentY")
    elseif kind == "sword" then
        gripX = S("HoldGripSwordX")
        gripY = S("HoldGripSwordY")
    elseif kind == "bow" then
        gripX = S("HoldGripBowX")
        gripY = S("HoldGripBowY")
    elseif kind == "food" then
        gripX = S("HoldGripFoodX")
        gripY = S("HoldGripFoodY")
    elseif kind == "block" then
        gripX = S("HoldGripBlockX")
        gripY = S("HoldGripBlockY")
    elseif kind == "armor" then
        gripX = S("HoldGripArmorX")
        gripY = S("HoldGripArmorY")
    elseif kind == "shield" then
-- 盾牌：握点默认 0/0 —— 贴图本身已经把盾面画在掌心外侧
        gripX = S("HoldGripShieldX")
        gripY = S("HoldGripShieldY")
    elseif __MCF_SCOPE.IsSpearItem(item) then
-- 长矛：长柄，握点沿用工具那套（握在柄中段），角度单独收紧
        gripX = S("HoldGripSpearX")
        gripY = S("HoldGripSpearY")
    elseif tool == "axe" then
        gripX = S("HoldGripAxeX")
        gripY = S("HoldGripAxeY")
    elseif kind == "tool" or (kind == nil and tool ~= nil) then
-- 工具握点：镐/斧/锹靠 tool 参数（kind 为 nil）走到这里；**锄头**没有 tool
-- 参数（ToolOf 只认镐/斧/锹），靠 HoldKindOf 给的 kind = "tool" 走到这里，
-- 两者握点/角度完全一致（借镐的，见 HoldKindOf ②b 注释）。
-- config 的 HoldGripToolX / HoldGripToolY **有值才用**，
-- 斧头不走这里（上面那条 HoldGripAxe 优先）。
        local tcfg = nil
        if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
            tcfg = MCFActors.Settings.Components
        end
        local tx = nil
        local ty = nil
        if type(tcfg) == "table" then
            tx = tonumber(tcfg.HoldGripToolX)
            ty = tonumber(tcfg.HoldGripToolY)
        end
        gripX = (tx ~= nil) and tx or S("HoldGripX")
        gripY = (ty ~= nil) and ty or S("HoldGripY")
    else
        gripX = S("HoldGripX")
        gripY = S("HoldGripY")
    end
-- 握持位置：0 = 握在手柄最末端，1 = 握到贴图中心
    local gripPull = tonumber(S("HoldGripPull")) or 0
    if gripPull < 0 then gripPull = 0 end
    if gripPull > 1 then gripPull = 1 end
    gripX = gripX * (1 - gripPull)
    gripY = gripY * (1 - gripPull)
-- 朝向：默认三种工具共用 HoldAngle，斧头 / 剑 / 食物 / 弓 / 方块各自可覆盖
    local cfgComponents = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfgComponents = MCFActors.Settings.Components
    end
    local function AngleOverride(key)
        if type(cfgComponents) ~= "table" then return nil end
        local v = cfgComponents[key]
        if v == nil then return nil end
        return tonumber(v)
    end
    local totalAngle = S("HoldAngle")
-- 朝左时的弓角度手动覆盖（nil = 走"镜像贴图 + 方向取反"的自动链路）
    local angleMirror = nil
    if __MCF_SCOPE.IsTridentItem(item) then
        local a = AngleOverride("HoldAngleTrident")
        if a ~= nil then totalAngle = a end
    elseif kind == "sword" then
        local a = AngleOverride("HoldAngleSword")
        if a ~= nil then totalAngle = a end
    elseif kind == "bow" then
        local a = AngleOverride("HoldAngleBow")
        if a ~= nil then totalAngle = a end
        angleMirror = AngleOverride("HoldAngleBowMirror")
    elseif kind == "food" then
        local a = AngleOverride("HoldAngleFood")
        if a ~= nil then totalAngle = a end
    elseif kind == "block" then
        local a = AngleOverride("HoldAngleBlock")
        if a ~= nil then totalAngle = a end
    elseif kind == "armor" then
        local a = AngleOverride("HoldAngleArmor")
        if a ~= nil then totalAngle = a end
    elseif kind == "shield" then
-- 盾牌：固定角度，不跟随鼠标（与弓同一条设计原则）
        local a = AngleOverride("HoldAngleShield")
        if a ~= nil then totalAngle = a end
    elseif __MCF_SCOPE.IsSpearItem(item) then
-- 长矛待机角：枪尖斜朝前（冲锋/突刺由姿态层按状态覆盖俯仰）
        local a = AngleOverride("HoldAngleSpear")
        if a ~= nil then totalAngle = a end
    elseif tool == "axe" then
        local a = AngleOverride("HoldAngleAxe")
        if a ~= nil then totalAngle = a end
    elseif kind == "tool" or (kind == nil and tool ~= nil) then
-- 工具专用角度（镐/锹的 tool 路径 + 锄头的 kind = "tool" 路径，同一套）：
-- HoldAngleTool 有值才用（默认 nil ⇒ 沿用 HoldAngle）。
-- 斧头已在上面那条分支里处理，不会走到这里。
        local a = AngleOverride("HoldAngleTool")
        if a ~= nil then totalAngle = a end
    end
    local ang = math.rad(totalAngle)
    local ca, sa = math.cos(ang), math.sin(ang)
-- 把"手柄末端偏移"按 angle 一起旋转
    local gx = gripX * ca - gripY * sa
    local gy = gripX * sa + gripY * ca
    local holdAlong = handAlong + gy + S("HoldAlongFine")
    local holdLateral = -gx + S("HoldLateralFine")
-- 左手镜像分支的额外补偿（镜像分支里是"取反之后再加减"，见下）
    local gripExtraAlong, gripExtraLateral = 0, 0
    if mirror then
        holdAlong = -holdAlong
        holdLateral = -holdLateral
        totalAngle = -totalAngle
-- 左手补偿偏移：LeftHandAlong / LeftHandLateral / LeftHandAngle
        local lha = tonumber(S("LeftHandAlong"))
        local lhl = tonumber(S("LeftHandLateral"))
        local lhg = tonumber(S("LeftHandAngle"))
        if lha ~= nil and lha ~= 0 then
            holdAlong = holdAlong + lha
            gripExtraAlong = lha
        end
        if lhl ~= nil and lhl ~= 0 then
            holdLateral = holdLateral + lhl
            gripExtraLateral = lhl
        end
        if lhg ~= nil and lhg ~= 0 then totalAngle = totalAngle + lhg end
    end
-- 握点补偿的**原始输入**，给渲染层按"最终渲染角"重算用（见 HoldOffsetsFor）。
-- 为什么必须存：贴图是绕自身中心旋转的，握点能落在手上靠的是
-- "中心 = 手 − R(渲染角)·握点"这份补偿，而这里算的是 R(spec.angle)·握点。
-- 长矛的俯仰锁（03_animation）会把渲染角改成 pitch − 45 − 手臂角，
-- 角度一变这份补偿就过期 —— 握点绕着手掌画一段圆弧（≈0.2 格），
-- 表现就是"冲锋时长矛握在小臂中间而不是手上"。
    local gripRaw = {
        x = gripX,
        y = gripY,
        along = handAlong,
        fineAlong = S("HoldAlongFine"),
        fineLateral = S("HoldLateralFine"),
        mirror = (mirror == true),
        extraAlong = gripExtraAlong,
        extraLateral = gripExtraLateral,
    }
    local spec = {
        anchor = "far",
        along = holdAlong,
        lateral = holdLateral,
        gripRaw = gripRaw,
        length = (__MCF_SCOPE.IsTridentItem(item)) and S("HoldLengthTrident")
            or (kind == "sword") and S("HoldLengthSword")
            or (kind == "bow") and S("HoldLengthBow")
            or (kind == "food") and S("HoldLengthFood")
            or (kind == "block") and S("HoldLengthBlock")
            or (kind == "armor") and S("HoldLengthArmor")
            or (kind == "shield") and S("HoldLengthShield")
            or (__MCF_SCOPE.IsSpearItem(item)) and S("HoldLengthSpear")
            or S("HoldLength"),
        angle = totalAngle,
        isSpearCard = __MCF_SCOPE.IsSpearItem(item),
-- 03_animation.PlaceAttachments 里读它：
-- · nil -> 方向向量照旧乘 facing（配合 _flip 镜像贴图 = 正确镜像）
-- · 数字 -> 用它当角度，且方向向量**不再**乘 facing（避免双重镜像）
        angleMirror = angleMirror,
        effect = __MCF_SCOPE.HoldEffectFor(kind, item, mirror, 0),
-- 对方块类返回 nil：见 HoldSkipsMirror 的说明（等距小方块镜像无意义，
-- 省掉 64 项 × 2 份重复资源）。03_animation 对 mirrorEffect == nil
-- 会直接跳过镜像分支，朝左时用原图，不会报错、不会消失。
        mirrorEffect = nil,
    }
-- 那是 Lua 里 `a and b or c` 的三目替身，而 b 恰好是 nil 时结果会
-- 退化成 c —— 方块类（HoldSkipsMirror 返回 true）照样会拿到
-- effects/tool_<name>_flip.lua 这条路。那批文件已按需求删除，
-- 于是每帧建特效失败 + 方向仍按 facing 取反 = "镜像的手持"。
-- 必须写成显式 if。
    if not __MCF_SCOPE.HoldSkipsMirror(kind, item) then
        spec.mirrorEffect = __MCF_SCOPE.HoldEffectFor(kind, item, not mirror, 0)
    end
    return spec
end
-- 按**最终渲染角**重算握点补偿（手臂局部坐标里的 along / lateral）。
-- 推导（与 HoldSpecFor 同一套）：
-- 贴图是绕自身中心旋转的，要让"贴图上的握点"落在手上，
-- 贴图中心必须 = 手 − R(角)·握点；HoldSpecFor 算的正是 R(spec.angle)·握点。
-- 所以只要渲染角 ≠ spec.angle（长矛的俯仰锁、将来别的"角度覆盖"），
-- 就必须用实际渲染角重算这两个偏移，否则握点会绕着手掌画一段圆弧
-- （长矛冲锋时偏移 ≈ 0.2 格 = 小臂的一半，看着就是"握在小臂中段"）。
-- 返回：along（沿手臂延伸方向，正 = 往外）、lateral（手臂局部右方向，正 = 往右）
function __MCF_SCOPE.HoldOffsetsFor(spec, angleDeg)
    if type(spec) ~= "table" then return 0, 0 end
    local raw = spec.gripRaw
-- 老 spec（没有 gripRaw）：退回 HoldSpecFor 那一刻算好的固定值
    if type(raw) ~= "table" then
        return tonumber(spec.along) or 0, tonumber(spec.lateral) or 0
    end
    local a = math.rad(tonumber(angleDeg) or 0)
    local ca, sa = math.cos(a), math.sin(a)
    local gx = raw.x * ca - raw.y * sa
    local gy = raw.x * sa + raw.y * ca
    local along = raw.along + gy + raw.fineAlong
    local lateral = -gx + raw.fineLateral
-- 左手镜像：HoldSpecFor 那边是"先整体取反，再加 LeftHand 补偿"，这里照抄
    if raw.mirror == true then
        along = -along + raw.extraAlong
        lateral = -lateral + raw.extraLateral
    end
    return along, lateral
end
function __MCF_SCOPE.ActorMT:SetAttachment(slot, spec)
    if type(slot) ~= "string" or slot == "" then return false end
    if spec == nil then
        if self.attachments[slot] == nil then return false end
        self.attachments[slot] = nil
        self:ParkPart("att:" .. slot)
        return true
    end
    if type(spec) ~= "table" then return false end
    if type(spec.effect) ~= "string" or spec.effect == "" then return false end
-- InitialSize 由 part_common.lua 按 (cells*128)/(canvas*0.375) 算出
-- （与参考基线 _MCF_world 逐字一致）。这里**不参与任何尺寸换算**。
-- 每次挂附件前 dofile 一遍特效脚本，把 (InitialSize, canvas) 塞进 spec
-- 方块 ×64、护甲 ×128、弓 ×2，也就是"全都变得这么大"。
    self.attachments[slot] = spec
    return true
end
function __MCF_SCOPE.ActorMT:ClearAttachments()
    local names = {}
    for slot in pairs(self.attachments) do names[#names + 1] = slot end
    for i = 1, #names do self:SetAttachment(names[i], nil) end
-- 副手对账签名一并清空，下一帧按共同记录重建
    self.offhandSig = nil
end
-- 副手规格：读共同记录的副手槽，返回 (spec, 签名)；空槽 spec = nil
-- 签名 = 物品名|数量|变更帧，物品或数量变化时才重建附件
function __MCF_SCOPE.ActorMT:OffhandSpec()
    if type(MCFPlayers) ~= "table" or type(MCFPlayers.Offhand) ~= "function" then
        return nil, nil
    end
    local ok, info = MCF_Invoke(MCFPlayers.Offhand, self.playerId or self.id)
    if not ok or type(info) ~= "table" then return nil, nil end
    local item = info.item
    local count = math.floor(tonumber(info.count) or 0)
    local sig = tostring(type(item) == "string" and item or "")
        .. "|" .. tostring(count) .. "|" .. tostring(math.floor(tonumber(info.frame) or 0))
    if type(item) ~= "string" or item == "" or count <= 0 then return nil, sig end
-- 分类与主手同一入口：护具 / 方块开关与手持可见性沿用主手配置
    local kind = nil
    if type(MCFPlayers.HoldKindOf) == "function" then
        local okK, got = MCF_Invoke(MCFPlayers.HoldKindOf, item)
        if okK and type(got) == "string" then kind = got end
    end
    local cfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        cfg = MCFActors.Settings.Components
    end
    if kind == "armor" and (cfg == nil or cfg.HoldArmor ~= true) then return nil, sig end
    if kind == "block" and cfg ~= nil and cfg.HoldBlocks == false then return nil, sig end
    if not __MCF_SCOPE.HoldVisible(kind, nil) then return nil, sig end
-- mirror = false：左手用与右手同一套朝向，镜像由 03_animation 按 facing 统一处理
    local spec = __MCF_SCOPE.HoldSpecFor(kind, item, nil, false)
    if spec == nil then return nil, sig end
    spec.bone = __MCF_SCOPE.ComponentString("HoldBoneLeft", "armL")
    local z = tonumber(__MCF_SCOPE.ComponentSetting("OffhandZ"))
    if z == nil then z = -0.56 end
    spec.z = z - 1000
    return spec, sig
end
-- 副手附件对账：签名变化才重建，空槽清掉附件（不渲染）
function __MCF_SCOPE.ActorMT:RefreshOffhand()
    if __MCF_SCOPE.ComponentFlag("OffhandHold", true) ~= true then
        if self.offhandSig ~= nil then
            self.offhandSig = nil
            self:SetAttachment("offhand", nil)
            return true
        end
        return false
    end
    local spec, sig = self:OffhandSpec()
    if sig == nil then return false end
    if sig == self.offhandSig then return false end
    self.offhandSig = sig
    self:SetAttachment("offhand", spec)
    return true
end
-- 按当前手持物品 / 护具重新生成组件表。
-- 附魔叠层：复制底座挂件的几何，换效果文件并向前 0.01 层（z 越小越靠前）
-- （同一位置、同一 bone/anchor，保证叠在物品/护甲正上方）
local function GlintSpecFor(base, key, mirrorKey)
    if base == nil or type(key) ~= "string" then return nil end
    local spec = {}
    for k, v in pairs(base) do spec[k] = v end
    spec.effect = __MCF_SCOPE.GlintEffect(key, false)
    spec.mirrorEffect = mirrorKey and __MCF_SCOPE.GlintEffect(mirrorKey, false) or nil
    spec.z = (tonumber(base.z) or -1000.45) - 0.01
    spec.zMirror = base.zMirror and ((tonumber(base.zMirror) or 0) - 0.01) or nil
-- 保留弓 / 盾 / 长矛的姿态标记，让叠层跟底座同一角度；
-- isGlint 阻止 03_animation 把弓的阶段贴图套到叠层上
    spec.isGlint = true
    spec.isRodCard = nil
    return spec
end
-- 对外挂载接口：把叠层特效挂到任意附件槽，几何从 baseSlot（默认 tool）复制，层深向前 0.01
-- 用法：actor:MountGlint("glint_tool", effectPath, "tool")
function __MCF_SCOPE.ActorMT:MountGlint(slot, effectFile, baseSlot)
    if type(slot) ~= "string" or slot == "" then return false end
    if type(effectFile) ~= "string" or effectFile == "" then return false end
    local base = self.attachments[baseSlot or "tool"]
    if type(base) ~= "table" then return false end
    local spec = {}
    for k, v in pairs(base) do spec[k] = v end
    spec.effect = effectFile
    spec.mirrorEffect = nil
    spec.z = (tonumber(base.z) or -1000.45) - 0.01
    spec.zMirror = base.zMirror and ((tonumber(base.zMirror) or 0) - 0.01) or nil
    spec.isGlint = true
    spec.isRodCard = nil
    self:SetAttachment(slot, spec)
    return true
end
-- 全局入口：给其它模组留一个不用拿 ActorMT 的挂载函数
function MCF_GlintMount(actor, slot, effectFile, baseSlot)
    if type(actor) ~= "table" or type(actor.MountGlint) ~= "function" then return false end
    return actor:MountGlint(slot, effectFile, baseSlot)
end
function __MCF_SCOPE.ActorMT:RefreshAttachments()
-- 1) 手持工具 / 武器 / 食物 / 弓 / 方块
    local item = self.holdItem
-- 食物（holdKind == "food"），注释还写着"其它物品不挂 —— 往手上贴一张
-- 方块贴图很难看"。现在改成：只要拿得到分类（holdKind 非 nil）就挂，
-- 方块/矿物/锭/材料走 "block" 分派，护具走 "armor" 分派（默认关，见配置）。
    local kind = self.holdKind
    local holdCfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        holdCfg = MCFActors.Settings.Components
    end
-- 护具是否允许挂手持模型（默认 false：护具穿在身上，拿在手里很怪）
    if kind == "armor" and (holdCfg == nil or holdCfg.HoldArmor ~= true) then
        kind = nil
    end
    if kind == "block" and holdCfg ~= nil and holdCfg.HoldBlocks == false then
        kind = nil
    end
-- 剑类 / 工具类开关（config/components.lua 的 HoldSword / HoldTools）
-- 命中则把 kind 置 nil；工具本来就没有 kind，真正决定它挂不挂的是
-- 下面的 hasToolModel。
    if not __MCF_SCOPE.HoldVisible(kind, self.holdTool) then
        kind = nil
    end
-- SetHold 的 KINDS 白名单不含 "tool"，04_movement 又在 heldTool ~= nil 时
-- 跳过 HoldKindOf ⇒ self.holdKind 恒为 nil。老代码只认 kind ~= nil，
-- 结果工具从建 Mod 起**从未**挂过贴图。
-- 这里把 tool 也算作准入条件：HoldSpecFor 在 kind == nil 且 tool 非空时
-- 本来就会返回合法 spec（握点走 HoldGripAxe* / HoldGrip*）。
    local hasToolModel = (type(self.holdTool) == "string" and self.holdTool ~= "")
    local hasHoldModel = (type(item) == "string" and item ~= "")
        and (kind ~= nil or (hasToolModel and __MCF_SCOPE.HoldVisible(kind, self.holdTool)))
-- 只在真正要挂手持模型时才做一次配置自检（空手不刷日志）
    if hasHoldModel then
        MCF_Invoke(__MCF_SCOPE.HoldConfigWarn)
    end
    if hasHoldModel then
-- 右手（握弓/握剑的手）—— 规格来自 HoldSpecFor，这里只补 bone 与拉弓阶段
        local boneR = __MCF_SCOPE.ComponentString("HoldBone", "armR")
        local specR = __MCF_SCOPE.HoldSpecFor(kind, item, self.holdTool, false)
        if specR ~= nil then
            specR.bone = boneR
-- 层深：手持件统一用 Components.HoldZ（= tool_*.lua 特效文件的 z）；
-- 镜像贴图共用同一 z（03_animation 里 zMirror 缺省回落到 z）
            local holdZ = tonumber(__MCF_SCOPE.ComponentSetting("HoldZ"))
            if holdZ == nil then holdZ = -0.45 end
            specR.z = holdZ - 1000
            specR.isBowCard = (kind == "bow")
-- 盾牌标记：03_animation 的 PlaceAttachments 用它决定"世界竖直"分支
            specR.isShieldCard = (kind == "shield")
-- 长矛标记：03_animation 按冲锋阶段/突刺把枪尖俯仰锁到接近水平
            specR.isSpearCard = __MCF_SCOPE.IsSpearItem(item)
-- 钓鱼竿标记：03_animation 每帧按"该玩家有没有活性鱼饵"换收竿 / 抛竿贴图
            specR.isRodCard = (kind == "tool" and item == "fishing_rod") and true or nil
            if kind == "bow" then
                specR.effect = __MCF_SCOPE.HoldEffectFor(kind, item, false, self.holdStage)
-- 同 HoldSpecFor 里的坑：`a and nil or b` 会退化成 b，这里显式写
                if __MCF_SCOPE.HoldSkipsMirror(kind, item) then
                    specR.mirrorEffect = nil
                else
                    specR.mirrorEffect = __MCF_SCOPE.HoldEffectFor(kind, item, true, self.holdStage)
                end
            end
            self:SetAttachment("tool", specR)
-- 附魔叠层：只换效果文件，几何从手持件复制，确保跟手转动
            local gkey = self.holdGlint and __MCF_SCOPE.HeldGlintKey(item) or nil
            if gkey ~= nil then
                self:SetAttachment("glint_tool", GlintSpecFor(specR,
                    "tool_" .. gkey, "tool_" .. gkey .. "_flip"))
            else
                self:SetAttachment("glint_tool", nil)
            end
        else
            self:SetAttachment("tool", nil)
            self:SetAttachment("glint_tool", nil)
        end
-- 历程留档，避免又被加回来：
-- ① 只有右手有东西（最初）；
-- ② "左手也持弓" = 完整弓镜像挂到 armL（截图里两只手各一把弓）；
-- ③ 左手改拿握把 tool_bow_hand（配"一手托弓一手拉弦"）；
-- ④ 左手改回完整弓（"左臂跟右臂一样"）；
-- ⑤ **现在：左手什么都不挂** —— 用户看图后明确"怎么左手还是持弓，
-- 把左手的弓删掉"。
        self:SetAttachment("toolL", nil)
    else
        self:SetAttachment("tool", nil)
        self:SetAttachment("toolL", nil)
        self:SetAttachment("glint_tool", nil)
    end
-- 2) 护具遮罩
-- 头盔 -> head（左右两张，按 facing 选）
-- 胸甲 -> body + 两条手臂（★ 左右各一套，同层靠创建顺序叠）
-- 护腿 -> 两条腿，用 armor_<mat>_leggings（从 leg 贴图拆出来的上半段）
-- 靴子 -> 两条腿，用 armor_<mat>_boots（拆出来的下半段）
    local set = self.armor
    if type(set) ~= "table" then set = nil end
-- 层深取值：Components 的 ArmorZ*（默认值 = 特效文件里的 z），统一减 1000
-- （与 part_common.lua 的地形层偏移一致），最终作为生成/跟随的显式 z。
-- 先查"材质专属键"（通用键 .. "_" .. 材质名，个别材质单独调过），
-- 没有再回落到通用键。
    local function ArmorZ(key, material)
        local v = nil
        if type(material) == "string" and material ~= "" then
            v = tonumber(__MCF_SCOPE.ComponentSetting(key .. "_" .. material))
        end
        if v == nil then v = tonumber(__MCF_SCOPE.ComponentSetting(key)) end
-- 兜底不再用 0（0 未减地形层会掉到地形后面）：回落到躯干层
        if v == nil then v = __MCF_LZ.body or -0.44 end
        return v - 1000
    end
-- 护腿 / 靴子的镜像特效路径。腿遮罩本身左右不对称（花纹、绑带），
-- 面朝左时要跟着腿一起翻，否则遮罩压在镜像后的腿上会错开。
-- 只对显式打开的 actor 生效（mobs 的村民 / 守卫）：玩家沿用原图。
    local function ArmorFlipEffect(material, suffix)
        if self.mirrorArmor ~= true then return nil end
        return __MCF_SCOPE.ComponentEffect("armor", material .. "_" .. suffix .. "_flip")
    end
    local function ArmorPiece(slot, bone, material, kind, glintKey, glintMirror, glintFlag)
        local gslot = "glint_" .. slot
        if type(material) ~= "string" or material == "" then
            self:SetAttachment(slot, nil)
            self:SetAttachment(gslot, nil)
            return
        end
        local spec = {
            bone = bone,
            anchor = "center",
            along = 0,
            lateral = 0,
            length = __MCF_SCOPE.ComponentSetting("ArmorLength"),
            angle = 0,
        }
        local suffix = kind or ""
        if bone == "head" then
            spec.effect = __MCF_SCOPE.ComponentEffect("armor", material .. "_helmetL")
            spec.mirrorEffect = __MCF_SCOPE.ComponentEffect("armor", material .. "_helmetR")
-- 左右头盔贴图的 z 不同：z 跟随当前生效的那张（03_animation 按 facing 选）
            spec.z = ArmorZ("ArmorZHelmetL", material)
            spec.zMirror = ArmorZ("ArmorZHelmetR", material)
        elseif bone == "armL" then
            spec.effect = __MCF_SCOPE.ComponentEffect("armor", material .. "_armL")
            spec.z = ArmorZ("ArmorZArmL", material)
        elseif bone == "armR" then
            spec.effect = __MCF_SCOPE.ComponentEffect("armor", material .. "_armR")
            spec.z = ArmorZ("ArmorZArmR", material)
        elseif bone == "legL" or bone == "legR" then
            spec.effect = __MCF_SCOPE.ComponentEffect("armor", material .. "_" .. suffix)
-- 腿遮罩朝向：护腿 / 靴子贴图本身左右不对称（花纹、绑带），
-- 只翻转腿会让遮罩压在镜像后的腿上错位，所以两者成套换镜像贴图。
-- 没有镜像图的材质（旧存档 / 新加材质）走 nil，03_animation 会回落到原图。
            spec.mirrorEffect = ArmorFlipEffect(material, suffix)
-- 靠创建顺序裁决，引擎重建特效后顺序漂移就是"时对时错"的根源之一
            local side = (bone == "legL") and "L" or "R"
            spec.z = ArmorZ((suffix == "boots") and ("ArmorZBoots" .. side)
                or ("ArmorZLeggings" .. side), material)
        else
            spec.effect = __MCF_SCOPE.ComponentEffect("armor", material .. "_body")
            spec.z = ArmorZ("ArmorZBody", material)
        end
        self:SetAttachment(slot, spec)
-- 护具附魔叠层：跟底座同一 bone/几何，只换效果并抬高 0.01 层
-- 锁链甲的镂空轮廓和其他材质不同，切到单独的锁链甲遮罩
        local gk, gm = glintKey, glintMirror
        if material == "chainmail" and gk ~= nil then
            gk = gk .. "_chainmail"
            if gm ~= nil then gm = gm .. "_chainmail" end
        end
        if gk ~= nil and glintFlag ~= nil and self.mirrorArmor ~= true
            and self.armorGlint and self.armorGlint[glintFlag] == true then
            self:SetAttachment(gslot, GlintSpecFor(spec, gk, gm))
        else
            self:SetAttachment(gslot, nil)
        end
    end
    local headMat = set and set.head or nil
    local chestMat = set and set.chest or nil
    local legMat = set and set.legs or nil
    local footMat = set and set.feet or nil
    ArmorPiece("armor_head", "head", headMat, nil,
        "armor_helmetL", "armor_helmetR", "head")
    ArmorPiece("armor_body", "body", chestMat, nil,
        "armor_body", nil, "chest")
-- 左右手臂各一份（层级由 ArmorZArmL / ArmorZArmR 决定：前臂袖套在最上层）
-- 叠层同样分左右：右臂的层深和左臂差 0.5，共用一份特效文件时
-- 一旦显式 z 丢失（联机同步路径）右臂会落回左臂层深，被身体盖住
    ArmorPiece("armor_armL", "armL", chestMat, nil,
        "armor_arm", nil, "chest")
    ArmorPiece("armor_armR", "armR", chestMat, nil,
        "armor_armR", nil, "chest")
    ArmorPiece("armor_legL", "legL", legMat, "leggings",
        "armor_leggings", nil, "legs")
    ArmorPiece("armor_legR", "legR", legMat, "leggings",
        "armor_leggings", nil, "legs")
-- 鞋子：z 分侧且各不相同（bootL/bootR），不再依赖创建顺序 —— 靴子压在护腿上
-- （同一条腿两张贴图不会打架）
    ArmorPiece("armor_bootL", "legL", footMat, "boots",
        "armor_boots", nil, "feet")
    ArmorPiece("armor_bootR", "legR", footMat, "boots",
        "armor_boots", nil, "feet")
-- 3) 臂章（队色，戴在护甲袖套外面）
-- 和起床战争村民的袖口同款样式：1 队蓝 / 2 队红（TEAM_1=1 / TEAM_2=2）。
-- 队伍由 SetTeam 写入（本地人物走 04_movement，远程幽灵走 player/remote.lua；
-- 村民/守卫不用这条 —— 它们已经有烘焙队色的整套模型）。
-- 贴图与手臂贴图同画布同 length，内容行逐行对应 => 与手臂像素级贴合；
-- z 取 LayerZ.armbandL / armbandR（袖套外面，穿甲也始终可见）。
    local bandTeam = tonumber(self.team)
    if bandTeam ~= 1 and bandTeam ~= 2 then bandTeam = nil end
    if bandTeam ~= nil then
        local colour = (bandTeam == 1) and "blue" or "red"
        local bandLength = tonumber(__MCF_SCOPE.ComponentSetting("ArmbandLength")) or 0.5
        local function BandSpec(bone, zKey)
            return {
                bone = bone,
                anchor = "center",
                along = 0,
                lateral = 0,
                length = bandLength,
                angle = 0,
                effect = __MCF_SCOPE.ComponentEffect("armband",
                    colour .. "_" .. string.sub(bone, -1)),
                z = (__MCF_LZ[zKey] or -0.44) - 1000,
            }
        end
        self:SetAttachment("bandL", BandSpec("armL", "armbandL"))
        self:SetAttachment("bandR", BandSpec("armR", "armbandR"))
    else
        self:SetAttachment("bandL", nil)
        self:SetAttachment("bandR", nil)
    end
end
-- 设置手持物品（物品名 / 工具类型 / 等级 / 武器或食物种类）；不变就返回 false
function __MCF_SCOPE.ActorMT:SetHold(item, tool, tier, kind, stage)
    item = (type(item) == "string" and item ~= "") and item or nil
-- 剪刀也按工具持握（借镐的握点/角度）：ToolOf 已认 shears，
-- 这里漏掉会让剪刀拿在手里没有手持模型。
    if tool ~= "pickaxe" and tool ~= "axe" and tool ~= "shovel"
        and tool ~= "shears" then
        tool = nil
    end
-- 类别白名单
-- 只有剑和食物能挂手持模型。现在放开到七类：
-- tool 镐/斧/锹（由 tool 参数隐式表达，kind 可为 nil）
-- sword 剑
-- bow 弓
-- food 食物
-- block 方块/矿石/锭/材料
-- armor 护具
-- shield 盾牌
-- "tool" 也在白名单里：**锄头**走这条路——ToolOf 只认镐/斧/锹，锄头
-- （weapon = "hoe"）的 heldTool 是 nil，全靠 HoldKindOf 给的 kind = "tool"
-- 进来（借镐的握点/角度）。此前白名单漏了它，表现为"锄头没有手持贴图"。
    local KINDS = {
        sword = true, bow = true, food = true, block = true, armor = true,
        shield = true, tool = true,
    }
    if type(kind) ~= "string" or KINDS[kind] ~= true then kind = nil end
    if item == nil then kind = nil end
    tier = math.floor(tonumber(tier) or 0)
    if tier < 0 then tier = 0 end
    stage = math.floor(tonumber(stage) or 0)
    if stage < 0 then stage = 0 end
-- 弩的"已装填"用阶段 4 表达（贴图 crossbow_arrow），所以上限放到 4
    if stage > 4 then stage = 4 end
    if self.holdItem == item and self.holdTool == tool and self.holdTier == tier
        and self.holdKind == kind and (self.holdStage or 0) == stage then
        return false
    end
    self:ParkPart("att:tool")
    self:ParkPart("att:glint_tool")
    self.holdItem, self.holdTool, self.holdTier = item, tool, tier
    self.holdKind = kind
    self.holdStage = (kind == "bow") and stage or 0
    self:RefreshAttachments()
    return true
end
-- 设置护具槽（材质目录名）：{ head=, chest=, legs=, feet= }；nil = 脱光
function __MCF_SCOPE.ActorMT:SetArmor(set)
    if type(set) ~= "table" then set = nil end
    local cur = self.armor
    local same = (cur == nil and set == nil)
    if not same then
        if cur == nil or set == nil then
            same = false
        else
            same = (cur.head == set.head) and (cur.chest == set.chest)
                and (cur.legs == set.legs) and (cur.feet == set.feet)
        end
    end
    if same then return false end
-- 同理：换护甲也先删掉所有护甲附件特效，下一帧全新创建
-- （护甲槽位名以 "armor_" 开头，见 RefreshAttachments）
    local toPark = {}
    for slot in pairs(self.attachments) do
        if slot:sub(1, 6) == "armor_" or slot:sub(1, 12) == "glint_armor_" then
            toPark[#toPark + 1] = slot
        end
    end
    for i = 1, #toPark do
        self:ParkPart("att:" .. toPark[i])
    end
    self.armor = set
    self:RefreshAttachments()
    return true
end
-- 设置附魔叠层开关（手持物 / 四件护具）；变化才重建附件
function __MCF_SCOPE.ActorMT:SetGlint(holdOn, armorOn)
    local a = type(armorOn) == "table" and armorOn or {}
    local h = (holdOn == true)
    local function bit(v) return (v == true) and "1" or "0" end
    local key = bit(h) .. bit(a.head) .. bit(a.chest) .. bit(a.legs) .. bit(a.feet)
    if key == self.glintKey then return false end
    self.glintKey = key
    self.holdGlint = h
    self.armorGlint = {
        head = (a.head == true),
        chest = (a.chest == true),
        legs = (a.legs == true),
        feet = (a.feet == true),
    }
    self:RefreshAttachments()
    return true
end
-- 设置队伍（1 = 蓝队臂章 / 2 = 红队臂章 / nil = 不显示）；变化才重建。
-- 调用方：04_movement（本地人物，teamId 来自引擎 GetClientTeamId 体系）
-- 与 player/remote.lua（远程幽灵，出生广播里带的 teamId）。
function __MCF_SCOPE.ActorMT:SetTeam(team)
    local t = tonumber(team)
    if t ~= 1 and t ~= 2 then t = nil end
    if t == self.team then return false end
-- 先拆旧臂章特效再换队伍，下一帧 ApplyPose 全新创建（不闪旧色）
    self:ParkPart("att:bandL")
    self:ParkPart("att:bandR")
    self.team = t
    self:RefreshAttachments()
    return true
end
-- 每显示帧：把已登记的组件按宿主部件姿态摆到世界上
