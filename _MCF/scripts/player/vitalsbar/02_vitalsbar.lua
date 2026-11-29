local __MCF_SCOPE = MCFModules.player_vitalsbar -- 本机模块上下文
-- 前置分片声明的共用依赖
local P = __MCF_SCOPE.P
local Bar = __MCF_SCOPE.Bar
local ROOT = __MCF_SCOPE.ROOT
local ROW = __MCF_SCOPE.ROW
local DEFAULTS = __MCF_SCOPE.DEFAULTS
local SAT_BG = __MCF_SCOPE.SAT_BG
local SAT_FILL = __MCF_SCOPE.SAT_FILL
local SubLog = __MCF_SCOPE.SubLog
local Num = __MCF_SCOPE.Num
local Int = __MCF_SCOPE.Int
local WithScreen = __MCF_SCOPE.WithScreen
local ExistsControl = __MCF_SCOPE.ExistsControl
local SetSprite = __MCF_SCOPE.SetSprite
local BedWarsXpReserve = __MCF_SCOPE.BedWarsXpReserve
local ReadValues = __MCF_SCOPE.ReadValues
local IconState = __MCF_SCOPE.IconState
local AirIconSprite = __MCF_SCOPE.AirIconSprite
-- 刷新：逐图标对该显示哪张三态贴图
function Bar.Refresh(actor, force)  -- 3 组 × 10 个图标 = 30 次比较，比 30 次引擎调用便宜得多。
    local s = Bar.settings
    if s.enabled == false or not Bar.built then return false end
    if not ExistsControl("", ROOT) then
        Bar.built = false
        return false
    end
    local values = ReadValues(actor)
    Bar.lastValues = values
-- 气泡破裂动画需要逐帧看：进入刷新前先归零，AirIconSprite 见到动画窗口会置 true
    Bar.airBursting = false
    local count = Int(s.icons, 10, 1, 40)
-- 饱食度那一行（饱腹条要跟着它的方向走）
    local hungerRow = nil
    for i = 1, #ROW do
        if ROW[i].key == "hunger" then hungerRow = ROW[i] end
    end
    if values.health <= 0 and values.hunger <= 0 and values.armor <= 0 then
        Bar.blankFrames = (Bar.blankFrames or 0) + 1
        if Bar.blankFrames == 50 then
            SubLog("all three vitals read 0 -- check Vitals.Get / P.RawRecord")
        end
    else
        Bar.blankFrames = 0
    end
    WithScreen(function()
        for i = 1, #ROW do
            local r = ROW[i]
            local cur, max
            if r.key == "armor" then
                cur, max = values.armor, values.armorMax
            elseif r.key == "hunger" then
                cur, max = values.hunger, values.hungerMax
            elseif r.key == "air" then
                cur, max = values.air, values.airMax
            elseif r.key == "absorb" then
                cur, max = values.absorb, values.absorbMax
            else
                cur, max = values.health, values.healthMax
            end
            -- [Codex 2026-11-20] Hide both armor layers when armor is zero.
            if r.key == "armor" then
                local showArmor = (tonumber(cur) or 0) > 0
                if force or Bar.lastArmorVisible ~= showArmor then
                    if type(ShowControl) == "function" then
                        for k = 1, count do
                            MCF_Invoke(ShowControl, ROOT, r.prefix .. "BG_" .. k, showArmor)
                            MCF_Invoke(ShowControl, ROOT, r.prefix .. k, showArmor)
                        end
                        Bar.lastArmorVisible = showArmor
                    end
                end
            end
-- 金心：还有剩余吸收点数才画这一排（扣完就整排收起，OnFrame 会因此重建一次）
            if r.key == "absorb" and (cur or 0) <= 0 then max = 0 end
            if max > 0 then
-- 满气时整排隐藏（原版只有开始缺氧才出现气泡条）
            if r.hideWhenFull == true then
                local showRow = true
                if s.airHideWhenFull ~= false then showRow = (cur < max - 1e-6) end
                if force or Bar.lastAirVisible ~= showRow then
                    if type(ShowControl) == "function" then
                        for k = 1, count do
                            MCF_Invoke(ShowControl, ROOT, r.prefix .. "BG_" .. k, showRow)
                            MCF_Invoke(ShowControl, ROOT, r.prefix .. k, showRow)
                        end
                    end
                    Bar.lastAirVisible = showRow
                end
            end
            for k = 1, count do
                local want
                if r.key == "air" then
-- 气泡走"满 → 破裂中 → 空"的三段动画（见 AirIconSprite）
                    want = AirIconSprite(r, k, cur, max, count, Bar.frame or 0, Bar.rowReverse(r))
                else
                    want = IconState(r, k, cur, max, count, Bar.rowReverse(r))
                end
                local cacheKey = i * 100 + k
                if force or Bar.lastSprite[cacheKey] ~= want then
                    local name = r.prefix .. k
                    if SetSprite(ROOT, name, want) then
                        Bar.lastSprite[cacheKey] = want
                    end
                end
-- 金心底衬逐格遮罩：还剩几颗金心就亮几格底衬；这一格的心被扣掉后
-- 底衬跟着一起销毁，不会在原地留下空心壳
                if r.maskBg == true and type(ShowControl) == "function" then
                    local shown = false
                    if r.iconHp ~= nil and r.iconHp > 0 then
                        shown = (k <= math.ceil(((cur or 0) / r.iconHp) - 1e-6))
                    end
                    if type(Bar.bgShown) ~= "table" then Bar.bgShown = {} end
                    if force or Bar.bgShown[cacheKey] ~= shown then
                        MCF_Invoke(ShowControl, ROOT, r.prefix .. "BG_" .. k, shown)
                        Bar.bgShown[cacheKey] = shown
                    end
                end
            end
            end
        end
-- 饱腹条：按 saturation / satMax 缩放金条（变化时才调引擎）
        if s.saturationBar ~= false then
            local rowW = (count - 1) * s.iconPitch + s.iconSize
            local satW = rowW
            local ratio = 0
            if values.satMax > 0 then ratio = values.saturation / values.satMax end
            if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
            local fillW = satW * ratio
            local visible = fillW > 0.5
            if not visible then fillW = 1 end
            local satRev = Bar.rowReverse(hungerRow)
            if force or Bar.lastSatW ~= fillW or Bar.lastSatRev ~= satRev then
                if type(SetControlSize) == "function" and type(Vec3) == "function" then
                    MCF_Invoke(SetControlSize, ROOT, SAT_FILL,
                        Vec3(fillW, math.max(1, s.satBarHeight), 0))
                end
                if type(SetControlRelativePos) == "function" and type(Vec3) == "function"
                    and type(Bar.satBase) == "table" then
                    local fx = Bar.satBase.x
                    if satRev then fx = fx + (Bar.satBase.w - fillW) end
                    MCF_Invoke(SetControlRelativePos, ROOT, SAT_FILL,
                        Vec3(fx, Bar.satBase.y, Bar.satBase.z))
                end
                Bar.lastSatW = fillW
                Bar.lastSatRev = satRev
            end
            if force or Bar.lastSatVisible ~= visible then
                if type(ShowControl) == "function" then
                    MCF_Invoke(ShowControl, ROOT, SAT_FILL, visible)
                end
                Bar.lastSatVisible = visible
            end
        end
-- 倒地：整组图标压暗，一眼看出"这个人倒了"
        if type(SetControlAlpha) == "function" then
            local alpha = values.dead and s.deadAlpha or 1.0
            if force or Bar.lastAlpha ~= alpha then
                for i = 1, #ROW do
                    local r = ROW[i]
                    for k = 1, count do
                        MCF_Invoke(SetControlAlpha, ROOT, r.prefix .. k, alpha)
                    end
                end
                if s.saturationBar ~= false then
                    MCF_Invoke(SetControlAlpha, ROOT, SAT_BG, alpha)
                    MCF_Invoke(SetControlAlpha, ROOT, SAT_FILL, alpha)
                end
                Bar.lastAlpha = alpha
            end
        end
    end)
    return true
end
function Bar.IsVisible()
    return Bar.built and ExistsControl("", ROOT)
end
-- 显示帧调用：人物换了 / 控件被引擎清掉就重建，否则按拍刷新。
function Bar.OnFrame(actor, timeDelta)
    local s = Bar.settings
    local rawDt = tonumber(timeDelta)
    if rawDt == nil or rawDt ~= rawDt or rawDt <= 0 or rawDt > 1 then
        rawDt = 1 / 60
    end
    Bar.lastDt = rawDt
    if s.enabled == false then
        if Bar.built then Bar.Destroy() end
        return
    end
    if actor == nil then
        if Bar.built then Bar.Destroy() end
        return
    end
    if not Bar.built or not ExistsControl("", ROOT) or Bar.actorId ~= actor.id then
        Bar.Build(actor)
        return
    end
    -- 模式切换 / 经验条出现或消失：整块要让位的高度变了，重建一次（只在真的变了时）
    if Bar.buildReserve ~= BedWarsXpReserve() then
        Bar.Build(actor)
        return
    end
-- 伤害吸收（金心）还有剩余点数才占一行；扣完 / 到期 → 少一行（护甲排落回原位）
-- 判定看"剩余点数"而不是"吸收上限"：上限还在但点数已扣完时不显示空心排
    local absorbValues = ReadValues(actor)
    local wantAbsorb = (absorbValues.absorb or 0) > 0
    if wantAbsorb ~= (Bar.absorbActive == true) then
        Bar.SetAbsorbActive(wantAbsorb)
        Bar.Build(actor)
        return
    end
    Bar.frame = (Bar.frame or 0) + 1
-- 图标状态变化不频繁，每 2 个显示帧对一次账已经跟手；
-- 气泡正在破裂时改逐帧（5 帧满 → 10 帧破 → 空 的节奏要精准）
    if Bar.frame % 2 == 0 or Bar.airBursting == true then Bar.Refresh(actor) end
-- 低血量 / 低饱食度：状态图标抖动（逐图标各自跳，不整条跳）
    Bar.ShakeApply(actor)
-- 氧气见底：气泡也跳（和血量/饱食度抖动同一套观感）
    Bar.AirShake(Bar.lastValues)
end
-- 抖动的 HUD 侧应用
-- 需求："低血量时饱食度和血量条应由多个图标分别进行小幅跳动而非整体跳动"。
-- 三种模式（config/shake.lua 的 HudJitterMode）：
-- "perIcon" 默认：每个图标各自上下跳，幅度与相位逐格不同；
-- 只有"非空"格参与 —— 空格不跳，看起来是"被点亮那几格在抖"
-- "whole" 旧行为：整条平移根控件 ROOT
-- "off" HUD 完全不动
-- 引擎调用一律"值变了才写"：SetControlRelativePos 每帧调很贵。
local function ShakeCfgTable()
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        return MCFActors.Settings.Shake
    end
    return nil
end
local function ShakeModule()
    if type(_G) == "table" and type(_G.MCFShake) == "table" then return _G.MCFShake end
    if type(MCFModules) == "table" then
        local rig = MCFModules.actor_rig
        if type(rig) == "table" and type(rig.Shake) == "table" then return rig.Shake end
    end
    local VB = (type(P) == "table") and P.VitalsBar or nil
    if type(VB) == "table" and type(VB.Shake) == "table" then return VB.Shake end
    return nil
end
-- SetControlRelativePos 的统一封装（Vec3 缺失时退回表字面量）
local function SetRelPos(parent, name, x, y, z)
    if type(SetControlRelativePos) ~= "function" then return false end
    if type(Vec3) == "function" then
        return MCF_Invoke(SetControlRelativePos, parent, name, Vec3(x, y, z))
    end
    return MCF_Invoke(SetControlRelativePos, parent, name, { x = x, y = y, z = z })
end
-- 单个图标的竖直偏移：off 像素（正 = 向下），只写"和上一帧不同"的
function Bar.SetIconOffset(name, off)
    if type(name) ~= "string" then return false end
    local base = (type(Bar.iconBase) == "table") and Bar.iconBase[name] or nil
    if type(base) ~= "table" then return false end
    if type(Bar.iconOff) ~= "table" then Bar.iconOff = {} end
    if Bar.iconOff[name] == off then return false end
    Bar.iconOff[name] = off
    return SetRelPos(ROOT, name, base.x, base.y + off, base.z)
end
-- 所有图标回到基准位置（模式切换 / 抖动结束时调用）
function Bar.RestoreIcons()
    if type(Bar.iconBase) ~= "table" then return false end
    if type(Bar.iconOff) ~= "table" or next(Bar.iconOff) == nil then return false end
-- 氧气排的位移归 Bar.AirShake 管，这里不要抹掉，否则每帧都要重写一遍
    local airPrefix = nil
    for i = 1, #ROW do
        if ROW[i].key == "air" then airPrefix = ROW[i].prefix end
    end
    WithScreen(function()
        for name, base in pairs(Bar.iconBase) do
            if type(base) == "table" then
                local isAir = (airPrefix ~= nil and type(name) == "string"
                    and name:sub(1, #airPrefix) == airPrefix)
                if not isAir then
                    SetRelPos(ROOT, name, base.x, base.y, base.z)
                end
            end
        end
    end)
    local kept = nil
    if airPrefix ~= nil then
        for name, off in pairs(Bar.iconOff) do
            if type(name) == "string" and name:sub(1, #airPrefix) == airPrefix then
                kept = kept or {}
                kept[name] = off
            end
        end
    end
    Bar.iconOff = kept or {}
    return true
end
function Bar.ShakeApply(actor)
    local settings = ShakeCfgTable()
    local SR = ShakeModule()
    local mode = "perIcon"
    if type(settings) == "table" and type(settings.HudJitterMode) == "string" then
        mode = settings.HudJitterMode
    end
    local active = (type(settings) == "table")
        and settings.Enabled == true and settings.HudEnabled == true
        and type(SR) == "table"
        and ((mode == "whole" and type(SR.HudOffset) == "function")
            or (mode == "perIcon" and type(SR.HudStep) == "function"
                and type(SR.HudIconOffset) == "function"))
-- 模块没装载 / 配置关掉 / mode == "off"：把上一帧的位移全部复原，然后不再碰引擎
    if not active then
        if Bar.lastShakeY ~= nil and Bar.lastShakeY ~= 0 then
            WithScreen(function() SetRelPos("", ROOT, 0, 0, 0) end)
        end
        Bar.lastShakeY = 0
        Bar.RestoreIcons()
        return
    end
    local values = ReadValues(actor)
    local hpRatio, hungerRatio = 1, 1
    if values.healthMax > 0 then hpRatio = values.health / values.healthMax end
    if values.hungerMax > 0 then hungerRatio = values.hunger / values.hungerMax end
    local dt = Bar.lastDt or (1 / 60)
    if mode == "whole" then
-- 旧行为：整条一起上下平移（逐图标偏移先归零，免得两套位移叠加）
        Bar.RestoreIcons()
        local offY = SR.HudOffset(dt, hpRatio, hungerRatio)
-- 量化到 0.5 像素：视觉连续，但避免每帧都写引擎
        local q = math.floor(offY * 2 + 0.5) * 0.5
        if Bar.lastShakeY == q then return end
        Bar.lastShakeY = q
        WithScreen(function() SetRelPos("", ROOT, 0, q, 0) end)
        return
    end
-- perIcon：逐格算偏移
    if Bar.lastShakeY ~= nil and Bar.lastShakeY ~= 0 then
        WithScreen(function() SetRelPos("", ROOT, 0, 0, 0) end)
        Bar.lastShakeY = 0
    end
    local count = Int(Bar.settings.icons, 10, 1, 40)
    local running = SR.HudStep(dt, hpRatio, hungerRatio, count)
    if not running then
        Bar.RestoreIcons()
        return
    end
    WithScreen(function()
        for i = 1, #ROW do
            local r = ROW[i]
            for k = 1, count do
                local want = Bar.lastSprite[i * 100 + k]
                local off = 0
-- 空格子不抖：keep 空图标静止，跳动只出现在还有血/还有饱食的那几格
                if want ~= nil and want ~= "MCFP_EMPTY" then
                    off = math.floor(SR.HudIconOffset(r.key, k, count) + 0.5)
                end
-- 上层（满/半）与底层（空心）一起挪，否则两者会错位
-- 氧气那一排交给 Bar.AirShake 单独处理（见文件末尾），这里跳过免得打架
                if r.key ~= "air" then
                    Bar.SetIconOffset(r.prefix .. k, off)
                    Bar.SetIconOffset(r.prefix .. "BG_" .. k, off)
                end
            end
        end
    end)
end
-- 氧气条抖动：水憋到底（0 气）时整排气泡像血量/饱食度那样上下跳。
-- 读血量/饱食度用的是 rig 的 HudIconOffset（跟着整体抖动开关走），氧气这条
-- 没有对应的"比率"，所以直接用显示帧推正弦相位：每格相位错开，幅度 0~3px。
local AIR_SHAKE_EPS = 1e-6
local AIR_SHAKE_AMP = 3
local AIR_SHAKE_RATE = 0.55
function Bar.AirShake(values)
    local s = Bar.settings
    if s == nil or s.enabled == false or not Bar.built then return false end
    if not ExistsControl("", ROOT) then return false end
    local airRow = nil
    for i = 1, #ROW do
        if ROW[i].key == "air" then airRow = ROW[i] end
    end
    if airRow == nil then return false end
    local air = tonumber(values and values.air) or 0
    local max = tonumber(values and values.airMax) or 0
-- 只有"一条气泡都不剩"才跳；还有气时保持静止，避免整排一直晃
    local empty = (max > 0) and (air <= AIR_SHAKE_EPS)
    if Bar.lastAirShake == empty and not empty then return false end
    Bar.lastAirShake = empty
    local count = Int(s.icons, 10, 1, 40)
    local frame = Bar.frame or 0
    WithScreen(function()
        for k = 1, count do
            local off = 0
            if empty then
                local phase = frame * AIR_SHAKE_RATE + k * 1.7
                off = -math.floor((math.sin(phase) * 0.5 + 0.5) * AIR_SHAKE_AMP + 0.5)
            end
            Bar.SetIconOffset(airRow.prefix .. k, off)
            Bar.SetIconOffset(airRow.prefix .. "BG_" .. k, off)
        end
    end)
    return empty
end
local ALIGNS = { left = true, center = true, right = true }local function ToAlign(value, fallback)
    if type(value) == "string" then
        local key = value:lower()
        if ALIGNS[key] then return key end
    end
    return fallback
end
function Bar.ApplySettings(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    if Bar.built then Bar.Destroy() end
    local s = {}
    s.enabled = (type(cfg.enabled) == "boolean") and cfg.enabled or DEFAULTS.enabled
    s.icons = Int(cfg.icons, DEFAULTS.icons, 1, 40)
    s.iconSize = Int(cfg.iconSize, DEFAULTS.iconSize, 8, 128)
    s.iconPitch = Int(cfg.iconPitch, DEFAULTS.iconPitch, 4, 256)
    s.rowPitch = Int(cfg.rowPitch, DEFAULTS.rowPitch, 8, 256)
    s.gapAboveHotbar = Int(cfg.gapAboveHotbar, DEFAULTS.gapAboveHotbar, 0, 500)
-- 底排（生命 + 饱食度）往下挪多少像素（正数 = 下移），用来贴住快捷栏顶边
    s.row1Drop = Int(cfg.row1Drop, DEFAULTS.row1Drop, -64, 64)
    -- 起床战争经验条占位：0 = 自动（按条高算），>0 = 手动
    s.xpBarReserve = Int(cfg.xpBarReserve, DEFAULTS.xpBarReserve, 0, 200)
    s.edgeInset = Int(cfg.edgeInset, DEFAULTS.edgeInset, 0, 500)
-- 左移量可正（左移）可负（右移），像素级微调用
    s.leftShift = Int(cfg.leftShift, DEFAULTS.leftShift, -16, 16)
    s.armorAlign = ToAlign(cfg.armorAlign, DEFAULTS.armorAlign)
    s.healthAlign = ToAlign(cfg.healthAlign, DEFAULTS.healthAlign)
    s.hungerAlign = ToAlign(cfg.hungerAlign, DEFAULTS.hungerAlign)
-- 金心排也要走同一套对齐（缺了它就会漏掉 leftShift，整排往右偏几像素）
    s.absorbAlign = ToAlign(cfg.absorbAlign, DEFAULTS.absorbAlign)
-- 氧气条（最上面一排）的对齐方式与"满气隐藏"
    s.airAlign = ToAlign(cfg.airAlign, DEFAULTS.airAlign)
    s.airHideWhenFull = (type(cfg.airHideWhenFull) == "boolean") and cfg.airHideWhenFull
    -- 氧气泡消耗方向：显式给 false 才从右往左关；缺省按原版（从右往左）
    if type(cfg.airReverse) == "boolean" then
        s.airReverse = cfg.airReverse
    else
        s.airReverse = DEFAULTS.airReverse
    end
    s.x = Num(cfg.x, nil, -100000, 100000)
    s.y = Num(cfg.y, nil, -100000, 100000)
    s.iconZ = Num(cfg.iconZ, DEFAULTS.iconZ, -100000, 100000)
    s.deadAlpha = Num(cfg.deadAlpha, DEFAULTS.deadAlpha, 0, 1)
-- 饱腹条（饱和度）
    s.saturationBar = (type(cfg.saturationBar) == "boolean") and cfg.saturationBar
        or DEFAULTS.saturationBar
    s.satBarHeight = Int(cfg.satBarHeight, DEFAULTS.satBarHeight, 1, 16)
    s.satBarGap = Int(cfg.satBarGap, DEFAULTS.satBarGap, 0, 32)
-- 饱食度填充方向（true = 从右往左，原版口径）
    s.hungerReverse = (type(cfg.hungerReverse) == "boolean") and cfg.hungerReverse
        or DEFAULTS.hungerReverse
-- 诊断日志总开关（false = 只写 log.txt，且同一条只写一次）
    s.verbose = (cfg.verbose == true)
    Bar.settings = s
    SubLog(string.format("settings: %d icons x %dpx, pitch=%d, row=%d, align=%s/%s/%s/%s, hungerRev=%s, row1Drop=%d",
        s.icons, s.iconSize, s.iconPitch, s.rowPitch,
        s.armorAlign, s.healthAlign, s.hungerAlign, s.airAlign,
        tostring(s.hungerReverse), s.row1Drop))
end
