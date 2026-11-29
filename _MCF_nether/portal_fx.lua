-- portal_fx.lua —— 站入传送门后的全屏旋转贴图（纯本机显示帧表现）
-- 只在显示帧建删控件；只读共享数据，不改任何权威状态。
MCFNetherPortalFx = MCFNetherPortalFx or {}
local Fx = MCFNetherPortalFx
local CONTROL = "MCFN_PORTAL_FX"
local FRAME_SCREEN = 0
local ANCHOR_CC = ANCHOR_CENTER_CENTER or 8
local function Cfg()
    if type(MCF_NETHER_PORTAL_FX) == "table" then return MCF_NETHER_PORTAL_FX end
    return {}
end
local function Call(target, name, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return nil
    end
    local resolved = MCF_Target(target)
    if type(resolved) ~= "string" or resolved == "" then return nil end
    local result = MCF_CallScript(resolved, -1, name, args or {}, nil)
    if type(result) == "table" then return result end
    return nil
end
-- 控件坐标系是全局状态：进出都要还原
local function WithScreenFrame(fn)
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, FRAME_SCREEN) end
    local ok, result = MCF_Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return ok and result == true
end
local function Exists(name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, "", name)
    return ok and exists == true
end
local function SetSprite(name, sprite)
    if type(SetControlSprite) == "function" then
        local ok, done = MCF_Invoke(SetControlSprite, name, sprite)
        if ok and done ~= false then return true end
    end
    if type(SetControlSpriteByParent) == "function" then
        local ok, done = MCF_Invoke(SetControlSpriteByParent, "", name, sprite)
        if ok and done ~= false then return true end
    end
    return false
end
-- 屏幕尺寸缓存：窗口大小很少变，不必每帧跨脚本查询
function Fx.ScreenSize(force)
    Fx.screenTick = (Fx.screenTick or 0) + 1
    if not force and Fx.screenW ~= nil and Fx.screenH ~= nil
        and Fx.screenTick % 120 ~= 0 then
        return Fx.screenW, Fx.screenH
    end
    local got = Call("_mcf", "mcf_ui_screen_size", {})
    local w = got and tonumber(got[1]) or nil
    local h = got and tonumber(got[2]) or nil
    if w == nil or w <= 0 or h == nil or h <= 0 then
        w, h = 1600, 900
    end
    Fx.screenW, Fx.screenH = w, h
    return w, h
end
-- 每几个显示帧查一次：本机玩家坐标 + 他身体覆盖的格子是否为传送门填充格
function Fx.Query()
    local pos = Call("_mcf_players", "mcf_player_pos", {})
    if pos == nil or pos.ok ~= true then
        return { inside = false }
    end
    local x, y = tonumber(pos.x), tonumber(pos.y)
    if x == nil or y == nil then return { inside = false } end
    local dimInfo = Call("_mcf", "mcf_dim_local_index", {})
    local dim = dimInfo and tonumber(dimInfo.index) or nil
    local hit = Call("_mcf", "mcf_blueprint_fill_body", { x, y })
    local inside = (hit ~= nil and hit.ok == true and type(hit.recordKey) == "string")
    return {
        inside = inside,
        recordKey = inside and hit.recordKey or nil,
        dim = dim,
    }
end
local function DestroyControl()
    WithScreenFrame(function()
        if Exists(CONTROL) and type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", CONTROL)
        end
        return true
    end)
end
-- 渐隐到 0 或换维度：本轮结束，等玩家离开传送门后再重新武装
function Fx.ResetRun()
    Fx.heat = 0
    Fx.requestAt = nil
    Fx.recordKey = nil
    Fx.disarmed = true
-- 传送到目标维度时玩家正站在对面的门里：特效必须保持关闭，
-- 直到他离开门一次，否则全屏贴图会在落点重新淡入。
    Fx.suppressed = true
    Fx.suppressCleaned = true
    Fx.sprite = nil
    Fx.lastQuarter = -1
    DestroyControl()
end
function Fx.Reset()
    Fx.heat = 0
    Fx.requestAt = nil
    Fx.requestDim = nil
    Fx.recordKey = nil
    Fx.disarmed = false
    Fx.suppressed = false
    Fx.suppressCleaned = false
    Fx.lastDim = nil
    Fx.lastInfo = nil
    Fx.tick = 0
    Fx.lastNow = nil
    Fx.sprite = nil
    Fx.lastQuarter = -1
    Fx.screenW, Fx.screenH, Fx.screenTick = nil, nil, 0
    DestroyControl()
end
local function EnsureControl(now)
    local cfg = Cfg()
    local frames = math.max(1, math.floor(tonumber(cfg.frames) or 32))
    local frameIndex = math.floor(now / math.max(0.02, tonumber(cfg.frameTime) or 0.08))
        % frames
    local sprite = string.format("%s%02d", cfg.spritePrefix or "MCFN_FX_PORTAL_",
        frameIndex)
    local sw, sh = Fx.ScreenSize(false)
    local size = math.ceil(math.sqrt(sw * sw + sh * sh)) + 32
    local quarter = math.floor(now / math.max(0.1, tonumber(cfg.rotateEvery) or 0.6)) % 4
    local alpha = math.max(0, math.min(1, Fx.heat * (tonumber(cfg.alphaMax) or 0.9)))
    WithScreenFrame(function()
        if type(AddSpriteControl) ~= "function" then return false end
        if not Exists(CONTROL) then
            local ok, made = MCF_Invoke(AddSpriteControl, "", CONTROL, sprite, ANCHOR_CC,
                { x = size, y = size, z = 0 },
                { x = sw * 0.5, y = sh * 0.5, z = 0 }, false)
            if not ok or made ~= true then return false end
            Fx.lastQuarter = 0
        else
            SetSprite(CONTROL, sprite)
        end
        if type(SetControlAlpha) == "function" then
            MCF_Invoke(SetControlAlpha, "", CONTROL, alpha)
        end
        if Fx.lastQuarter ~= quarter and type(RotateSpriteControl) == "function" then
            local okR = MCF_Invoke(RotateSpriteControl, "", CONTROL, quarter)
            if okR then Fx.lastQuarter = quarter end
        end
        return true
    end)
    Fx.sprite = sprite
end
-- 显示帧入口：由根脚本 OnUpdate 调用；只读 data / 只改本机控件
function Fx.Frame(now)
    local cfg = Cfg()
    local dt = Fx.lastNow ~= nil and (now - Fx.lastNow) or 0
    if dt < 0 or dt > 0.5 then dt = 0 end
    Fx.lastNow = now
    Fx.tick = (Fx.tick or 0) + 1
    local every = math.max(1, math.floor(tonumber(cfg.queryEvery) or 3))
    if Fx.tick % every == 1 or Fx.lastInfo == nil then
        Fx.lastInfo = Fx.Query()
    end
    local info = Fx.lastInfo or { inside = false }
-- 维度已经切换：本轮传送结束，重置淡入进度；玩家离开门后才重新武装
    if Fx.lastDim ~= nil and info.dim ~= nil and info.dim ~= Fx.lastDim then
        Fx.lastDim = info.dim
        Fx.ResetRun()
        Fx.lastInfo = Fx.Query()
        info = Fx.lastInfo or { inside = false }
    end
    if info.dim ~= nil then Fx.lastDim = info.dim end
    local inside = info.inside == true
-- 传送刚完成、人还站在目标门里：保持无特效，离开一次后才重新武装
    if Fx.suppressed == true then
        Fx.heat = 0
        Fx.requestAt = nil
        Fx.recordKey = nil
        if Fx.suppressCleaned ~= true then
            Fx.suppressCleaned = true
            Fx.sprite = nil
            Fx.lastQuarter = -1
            DestroyControl()
        end
        if not inside then
            Fx.suppressed = false
            Fx.suppressCleaned = false
            Fx.disarmed = false
        end
        return
    end
    if inside then
        Fx.recordKey = info.recordKey or Fx.recordKey
        local fadeIn = math.max(0.05, tonumber(cfg.fadeIn) or 1)
        Fx.heat = math.min(1, (Fx.heat or 0) + dt / fadeIn)
    else
        local fadeOut = math.max(0.05, tonumber(cfg.fadeOut) or 0.3)
        Fx.heat = math.max(0, (Fx.heat or 0) - dt / fadeOut)
    end
    if not inside and Fx.heat <= 0 then
        Fx.recordKey = nil
        Fx.requestAt = nil
        Fx.disarmed = false
        Fx.sprite = nil
        Fx.lastQuarter = -1
        DestroyControl()
        return
    end
    if Fx.heat > 0 then EnsureControl(now) end
-- 全屏完全出现后等待 teleportDelay 再请求传送；目标维度没生成时按 retryEvery 重发
    if inside and Fx.heat >= 1 and Fx.disarmed ~= true and Fx.recordKey ~= nil then
        local delay = math.max(0, tonumber(cfg.teleportDelay) or 0.5)
        local retry = math.max(delay + 0.5, tonumber(cfg.retryEvery) or 2.0)
        if Fx.requestAt == nil or (now - Fx.requestAt) >= retry then
            Fx.requestAt = now
            Fx.requestDim = info.dim
            Call("_mcf", "mcf_portal_request", { Fx.recordKey })
        end
    end
end
return Fx