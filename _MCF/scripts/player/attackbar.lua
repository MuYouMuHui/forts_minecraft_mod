-- player/attackbar.lua —— 鼠标跟随的攻击蓄力条
-- 用户需求（m01455）：
-- · 增加一条「白色的」攻击蓄力条；
-- · 跟随鼠标显示；
-- · 鼠标指向方块时隐藏；
-- · 让玩家能看见自己蓄了多少力。
-- 设计：
-- · 画法和头顶血条一致：世界坐标 + 两块纯白精灵（轨道 / 填充），
-- 靠 SetControlColour 染色；控件只建一次，之后每帧改位置和宽度。
-- · 蓄力值由 Vitals.AttackCharge(actor, frame) 给出：
-- 0 = 刚出完刀，1 = 冷却走满（可以打满伤害）。
-- 和真实伤害倍率一一对应（0.2 + 0.8 × p²），所以条就是伤害。
-- · 隐藏条件：没操控对象 / 界面开着 / 鼠标指着方块（选框 active）。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local B = {}
P.AttackBar = B
-- 配置（config/attackbar.lua -> Settings.AttackBar 逐项覆盖）
local DEFAULTS = {
    enabled = true,
    width = 86,
    height = 8,
    offsetY = 22,
    z = -520,
    sprite = "MCF_GRID_TEX",
    prefix = "MCFP_AB_",
    trackSuffix = "_T",
    fillSuffix = "_F",
    trackColour = { 0, 0, 0, 150 },
    fillColour = { 255, 255, 255, 235 },
    fullColour = { 255, 255, 255, 255 },
    hideOnBlock = true,
    hideWhenUIOpen = true,
    showEmpty = true,
}
B.settings = DEFAULTS
-- 本机缓存：控件名 / 位置 / 尺寸 / 蓄力 / 可见
B.cache = nil
B.built = 0
B.frames = 0
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
local function SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.AttackBar] " .. tostring(msg))
    end
end
local function SubLogFile(msg)
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.AttackBar] " .. tostring(msg))
    else
        SubLog(msg)
    end
end
local function CopyColour(entry, fallback)
    if type(entry) ~= "table" then return fallback end
    return {
        Num(entry[1], 255, 0, 255), Num(entry[2], 255, 0, 255),
        Num(entry[3], 255, 0, 255), Num(entry[4], 255, 0, 255),
    }
end
function B.ApplySettings(cfg)
    local s = {}
    for k, v in pairs(DEFAULTS) do s[k] = v end
    if type(cfg) == "table" then
        s.enabled = (cfg.enabled ~= false)
        s.hideOnBlock = (cfg.hideOnBlock ~= false)
        s.hideWhenUIOpen = (cfg.hideWhenUIOpen ~= false)
        s.showEmpty = (cfg.showEmpty ~= false)
        s.width = Num(cfg.width, s.width, 8, 4096)
        s.height = Num(cfg.height, s.height, 1, 1024)
        s.offsetY = Num(cfg.offsetY, s.offsetY, -4096, 4096)
        s.z = Num(cfg.z, s.z, -100000, 100000)
        if type(cfg.prefix) == "string" and cfg.prefix ~= "" then s.prefix = cfg.prefix end
        if type(cfg.trackSuffix) == "string" then s.trackSuffix = cfg.trackSuffix end
        if type(cfg.fillSuffix) == "string" then s.fillSuffix = cfg.fillSuffix end
        if type(cfg.sprite) == "string" and cfg.sprite ~= "" then s.sprite = cfg.sprite end
        s.trackColour = CopyColour(cfg.trackColour, s.trackColour)
        s.fillColour = CopyColour(cfg.fillColour, s.fillColour)
        if cfg.fullColour == nil then
            s.fullColour = nil
        else
            s.fullColour = CopyColour(cfg.fullColour, s.fillColour)
        end
    end
    B.settings = s
-- 配置变了：清缓存，下一帧按新尺寸重建
    B.Clear()
    return s
end
-- 工具
-- 控件坐标系是全局状态，进出必须还原（和 worldbar.lua 的 WithWorldFrame 同理）
local function WithWorldFrame(fn)
    if type(fn) ~= "function" then return end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, (FRAME_WORLD ~= nil) and FRAME_WORLD or 1)
    end
    local ok, err = MCF_Invoke(fn)
    if not ok then SubLogFile("world frame call failed: " .. tostring(err)) end
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
end
-- 引擎的 Colour(r,g,b,a) 是构造器；某些上下文里是 nil，退回 {r,g,b,a} 表
local warnedColour = false
local function MakeColour(entry)
    if type(entry) ~= "table" then entry = {} end
    local r = entry[1] or 255
    local g = entry[2] or 255
    local b = entry[3] or 255
    local a = entry[4] or 255
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
        if not warnedColour then
            warnedColour = true
            SubLog("Colour() failed, falling back to plain table")
        end
    elseif not warnedColour then
        warnedColour = true
        SubLog("Colour is not a function here; using plain {r,g,b,a} table")
    end
    return { r, g, b, a }
end
local function TrackName()
    local s = B.settings
    return s.prefix .. "0" .. s.trackSuffix
end
local function FillName()
    local s = B.settings
    return s.prefix .. "0" .. s.fillSuffix
end
-- 删掉控件（关掉蓄力条 / 换局 / 配置变更）
function B.Clear()
    local cache = B.cache
    B.cache = nil
    if cache == nil then return end
    WithWorldFrame(function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", cache.track)
            MCF_Invoke(DeleteControl, "", cache.fill)
        end
    end)
end
-- 取数
-- 鼠标世界坐标；拿不到（面板外 / 无鼠标）返回 nil
local function GetMouse()
    local A = MCFActors
    if type(A) ~= "table" or type(A.MouseWorldRaw) ~= "function" then return nil end
    local ok, mx, my = pcall(A.MouseWorldRaw)
    if not ok then return nil end
    mx, my = tonumber(mx), tonumber(my)
    if mx == nil or my == nil then return nil end
    return mx, my
end
-- 当前操控的人物
local function GetControlled()
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, actor = MCF_Invoke(MCFActors.GetControlled)
        if ok then return actor end
    end
    return nil
end
local function CurrentFrame()
    local internal = P.Internal
    local state = (type(internal) == "table") and internal.State or nil
    if type(state) ~= "table" then return 0 end
    return tonumber(state.sharedFrame) or tonumber(state.engineFrame) or 0
end
-- 蓄力进度：0 = 刚出刀，1 = 冷却走满；拿不到就按满格画
local function FrameFraction()
    local internal = P.Internal
    local state = (type(internal) == "table") and internal.State or nil
    if type(state) ~= "table" then return 0 end
    local nowSec = tonumber(state.nowSec)
    if nowSec == nil or type(GetRealTime) ~= "function" then return 0 end
    local real = tonumber(GetRealTime())
    if real == nil or real ~= real then return 0 end
    local frac = (real - nowSec) * 25   -- 25 = 物理帧率，一帧 = 0.04s
    if frac ~= frac or frac < 0 then return 0 end
    if frac > 1 then frac = 1 end
    return frac
end
local function ChargeOf(actor, frame)
    local V = P.Vitals
-- 原实现的蓄力值永远来自 V.AttackCharge（近战冷却进度）。拿弓时那条进度
-- 还在走，但和拉弓毫无关系 —— 表现就是"举着弓，条却在按近战节奏涨"。
-- 现在按手持类型分流：
-- · 手持是弩   → 用 V.CrossbowCharge（装填进度 0..1，已装填 = 1）
-- · 手持是弓   → 用 V.BowCharge 的 charge（0 = 没拉，1 = 拉满）
-- · 其它武器 → 维持原来的 V.AttackCharge
-- 弩必须排在弓前面：弩在 HoldKindOf 里也报 kind = "bow"，
-- 先判弓的话 CrossbowStage/BowCharge 会被当成"没在拉弓"而恒返回 0
-- （这就是"弩蓄力时蓄力条不充能"的成因）。
    if type(V) == "table" and type(V.IsCrossbow) == "function"
        and type(V.CrossbowCharge) == "function" then
        local okCb, isCrossbow = MCF_Invoke(V.IsCrossbow, actor)
        if okCb and isCrossbow == true then
            local okc, c = MCF_Invoke(V.CrossbowCharge, actor, tonumber(frame) or 0)
            if okc then
                local n = tonumber(c)
                if n ~= nil and n == n then
                    if n < 0 then n = 0 elseif n > 1 then n = 1 end
                    return n
                end
            end
            return 0
        end
    end
    if type(V) == "table" and type(V.IsBowHeld) == "function" then
        local okBow, isBow = MCF_Invoke(V.IsBowHeld, actor)
        if okBow and isBow == true then
            if type(V.BowCharge) == "function" then
                local okC, c = MCF_Invoke(V.BowCharge, actor, tonumber(frame) or 0)
                if okC then
                    local n = tonumber(c)
                    if n ~= nil and n == n then
                        if n < 0 then n = 0 elseif n > 1 then n = 1 end
                        return n
                    end
                end
            end
            return 0
        end
    end
    if type(V) == "table" and type(V.AttackCharge) == "function" then
        local ok, charge = MCF_Invoke(V.AttackCharge, actor, (tonumber(frame) or 0) + FrameFraction())
        if ok then
            local n = tonumber(charge)
            if n ~= nil and n == n then
                if n < 0 then n = 0 elseif n > 1 then n = 1 end
                return n
            end
        end
    end
    return 1
end
-- 手持是否是弓（按帧缓存，显示帧比物理帧密）
local bowCache = { frame = nil, value = false }
local function BowHeld(frame)
    if bowCache.frame == frame then return bowCache.value end
    bowCache.frame = frame
    bowCache.value = false
    local V = P.Vitals
    if type(V) ~= "table" or type(V.IsBowHeld) ~= "function" then return false end
    local actor = GetControlled()
    if actor == nil then return false end
    local ok, isBow = MCF_Invoke(V.IsBowHeld, actor)
    bowCache.value = (ok and isBow == true) or false
    return bowCache.value
end
-- 这一下左键会不会去挖方块（= 蓄力条该藏起来）
local blockCache = { frame = nil, value = false }
local function BlockAimed(frame)
    if blockCache.frame == frame then return blockCache.value end
    blockCache.frame = frame
    blockCache.value = false
    local internal = P.Internal
    local call = (type(internal) == "table") and internal.CallFramework or nil
    if type(call) ~= "function" then return false end
    local ok, name = MCF_Invoke(call, "mcf_api_BlockAtMouse")
    if not ok or type(name) ~= "string" or name == "" then return false end
    blockCache.value = true
-- 身前有人可打 → 这一下是攻击，不是挖掘，条要留着
    local V = P.Vitals
    if type(V) == "table" and type(V.MeleeTarget) == "function" then
        local actor = GetControlled()
        if actor ~= nil then
            local okT, target = MCF_Invoke(V.MeleeTarget, actor)
            if okT and target ~= nil then blockCache.value = false end
        end
    end
    return blockCache.value
end
-- 是否有界面开着（背包 / 工作台 / 箱子……）
local function UIOpen()
    local state = P.UIState
    if type(state) ~= "table" or type(state.AnyOpen) ~= "function" then return false end
    local ok, open = MCF_Invoke(state.AnyOpen)
    return (ok and open == true)
end
-- 世界 +y 在屏幕上的方向（±1）
local function UpSign()
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local ok, v = MCF_Invoke(MCFActors.UpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return -1
end
-- 简单显示 / 隐藏（控件还在，只切 ShowControl）
local function SetVisible(cache, visible)
    if cache == nil or cache.visible == visible then return end
    WithWorldFrame(function()
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", cache.track, visible)
            MCF_Invoke(ShowControl, "", cache.fill, visible)
        end
    end)
    cache.visible = visible
end
-- 每显示帧入口（由 players/script.lua 的 OnUpdate 调用）
function B.OnFrame(timeDelta)
    local s = B.settings
    if s.enabled ~= true then
        B.Clear()
        return
    end
    B.frames = B.frames + 1
    local actor = GetControlled()
    if type(actor) ~= "table" or actor.dead == true or actor.alive == false
        or actor.vitalsDown == true then
        B.Clear()
        return
    end
    local frame = CurrentFrame()
    local mx, my = GetMouse()
-- 先算可见性：不可见时只保留控件，不更新位置，省调用
    local visible = true
    if mx == nil then
        visible = false
    elseif s.hideWhenUIOpen == true and UIOpen() then
        visible = false
-- hideOnBlock 的本意是"这一下左键会去挖方块，近战条没意义"。
-- 但拿弓时左键根本不参与挖掘、拉弓走的是右键 —— 鼠标指着方块照样要看得见
-- 拉弓进度。不排除的话会出现"对着地面拉弓，度条突然消失"的怪现象。
    elseif s.hideOnBlock == true and not BowHeld(frame) and BlockAimed(frame) then
        visible = false
    end
    local charge = ChargeOf(actor, frame)
    -- [Codex 2026-11-20] Hide a fully charged bar until its progress drops again.
    if charge >= 1 then visible = false end
    if charge <= 0 and s.showEmpty ~= true then visible = false end
    local cache = B.cache
    if cache == nil then
        if not visible then return end
        local up = UpSign()
        local width, height = s.width, s.height
        local x = mx - width * 0.5
        local y = my + up * s.offsetY
        local z = s.z
        local trackName, fillName = TrackName(), FillName()
        local fillWidth = width * charge
        if fillWidth < 1 then fillWidth = 1 end
        local created = false
        WithWorldFrame(function()
-- 同名残留先删（上一局 / 控件被顶掉后重建）
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", trackName)
                MCF_Invoke(DeleteControl, "", fillName)
            end
            local okT = MCF_Invoke(AddSpriteControl, "", trackName, s.sprite,
                (ANCHOR_TOP_LEFT or 0),
                { x = width, y = height, z = 0 }, { x = x, y = y, z = z }, true)
            if not okT then return end
-- 填充后建立，所以盖在轨道上面
            local okF = MCF_Invoke(AddSpriteControl, "", fillName, s.sprite,
                (ANCHOR_TOP_LEFT or 0),
                { x = fillWidth, y = height, z = 0 }, { x = x, y = y, z = z }, true)
            if not okF then
                MCF_Invoke(DeleteControl, "", trackName)
                return
            end
            local trackCol = MakeColour(s.trackColour)
            local fillCol = MakeColour((charge >= 1 and s.fullColour) or s.fillColour)
            if type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, "", trackName, trackCol)
                MCF_Invoke(SetControlColour, "", fillName, fillCol)
            end
-- 建立后立刻按本帧可见状态显隐
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, "", trackName, true)
                MCF_Invoke(ShowControl, "", fillName, true)
            end
            created = true
        end)
        if not created then return end
        B.cache = {
            track = trackName, fill = fillName,
            x = x, y = y, z = z, width = width, height = height,
            charge = charge, visible = true,
        }
        B.built = B.built + 1
        return
    end
    if not visible then
        SetVisible(cache, false)
        return
    end
    local up = UpSign()
    local width, height = s.width, s.height
    local x = mx - width * 0.5
    local y = my + up * s.offsetY
    local z = s.z
    SetVisible(cache, true)
-- 位置 / 尺寸变化
    if cache.x ~= x or cache.y ~= y or cache.z ~= z
        or cache.width ~= width or cache.height ~= height then
        WithWorldFrame(function()
            local pos = { x = x, y = y, z = z }
            if type(SetControlAbsolutePos) == "function" then
                MCF_Invoke(SetControlAbsolutePos, "", cache.track, pos)
                MCF_Invoke(SetControlAbsolutePos, "", cache.fill, pos)
            end
            if (cache.width ~= width or cache.height ~= height)
                and type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", cache.track, { x = width, y = height, z = 0 })
                cache.charge = -1  -- 强制下面按新宽度重设填充
            end
        end)
        cache.x, cache.y, cache.z = x, y, z
        cache.width, cache.height = width, height
    end
-- 蓄力变化：缩放填充宽度 + 蓄满时换色
    if cache.charge ~= charge then
        local fillWidth = width * charge
        if fillWidth < 1 then fillWidth = 1 end
        WithWorldFrame(function()
            if type(SetControlSize) == "function" then
                MCF_Invoke(SetControlSize, "", cache.fill, { x = fillWidth, y = height, z = 0 })
            end
            if type(SetControlColour) == "function" then
                local fillCol = MakeColour((charge >= 1 and s.fullColour) or s.fillColour)
                MCF_Invoke(SetControlColour, "", cache.fill, fillCol)
            end
        end)
        cache.charge = charge
    end
end
-- 调试：当前是否已建控件
function B.Status()
    local cache = B.cache
    return {
        enabled = B.settings.enabled == true,
        built = B.built,
        frames = B.frames,
        visible = (cache ~= nil) and cache.visible == true or false,
        charge = (cache ~= nil) and tonumber(cache.charge) or nil,
    }
end
-- 兜底：正常由 players/script.lua 把 Settings.AttackBar 推过来；
-- 万一加载顺序变了 / 单独热载本文件，也不能让 OnFrame 索引 nil 配置。
if B.settings == nil then B.ApplySettings(nil) end
SubLog("attack bar module loaded")
