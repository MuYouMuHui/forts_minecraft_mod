-- rig/camera.lua —— 镜头跟随 + 滚轮缩放
MCFActors = MCFActors or {}
MCFActors.Camera = {}
local Camera = MCFActors.Camera
-- 缩放参数（数值统一在模组根目录 config.lua 的 Camera 段里配）
-- 默认值只做兜底：config.lua 没写或写错时才用
local DEFAULT = {
    ZOOM_STEP = 1.2,  -- 滚轮每格缩放倍率
    ZOOM_MIN = 1,  -- 兜底下限（引擎 GetMinZoom 优先）
    ZOOM_MAX = 25,  -- 兜底上限（引擎 GetMaxZoom 优先）
    ZOOM_RESTORE_DURATION = 0.2,  -- 写镜头的动画时长（秒）
    ZOOM_RESTORE_EASE = 0.1,  -- 写镜头的缓动
    START_ZOOM = 0,  -- 开局缩放到人物：0 = 自动（按 START_ZOOM_FACTOR 拉近当前视野）
    START_ZOOM_FACTOR = 4,  -- 自动档的拉近倍数（4 = 视野缩到 1/4，人物放大）
    START_ZOOM_MAX = false,  -- false = 开局按 START_ZOOM / START_ZOOM_FACTOR 拉近到人物；true = 开局最远全览（优先于 START_ZOOM）
    FOLLOW_EPS = 0.5,  -- 跟随死区（世界单位）
    FOLLOW_EASE = 0.15,  -- 每次重写镜头的缓动（引擎文档：0 = 顿挫）
    FOLLOW_NAME = "MCF_ACTOR_FOLLOW",
    PREV_NAME = "MCF_ACTOR_PREVIOUS",
}
-- 从 config.lua（MCFActors.Settings.Camera）读一次，可缺省
function Camera.ApplySettings(t)
    t = t or {}
    local function num(k)
        local v = tonumber(t[k])
        if v == nil then return DEFAULT[k] end
        return v
    end
    Camera.ZOOM_STEP = num("ZOOM_STEP")
    Camera.ZOOM_MIN = num("ZOOM_MIN")
    Camera.ZOOM_MAX = num("ZOOM_MAX")
    Camera.START_ZOOM = num("START_ZOOM")
    Camera.START_ZOOM_FACTOR = num("START_ZOOM_FACTOR")
    Camera.START_ZOOM_MAX = (t.START_ZOOM_MAX == true)
    Camera.ZOOM_RESTORE_DURATION = num("ZOOM_RESTORE_DURATION")
    Camera.ZOOM_RESTORE_EASE = num("ZOOM_RESTORE_EASE")
    Camera.FOLLOW_EPS = num("FOLLOW_EPS")
    Camera.FOLLOW_EASE = num("FOLLOW_EASE")
    if type(t.FOLLOW_NAME) == "string" and t.FOLLOW_NAME ~= "" then
        Camera.FOLLOW_NAME = t.FOLLOW_NAME
    end
    if type(t.PREV_NAME) == "string" and t.PREV_NAME ~= "" then
        Camera.PREV_NAME = t.PREV_NAME
    end
    return Camera
end
Camera.ZOOM_STEP = DEFAULT.ZOOM_STEP
Camera.ZOOM_MIN = DEFAULT.ZOOM_MIN
Camera.ZOOM_MAX = DEFAULT.ZOOM_MAX
Camera.START_ZOOM = DEFAULT.START_ZOOM
Camera.START_ZOOM_FACTOR = DEFAULT.START_ZOOM_FACTOR
Camera.START_ZOOM_MAX = DEFAULT.START_ZOOM_MAX
Camera.ZOOM_RESTORE_DURATION = DEFAULT.ZOOM_RESTORE_DURATION
Camera.ZOOM_RESTORE_EASE = DEFAULT.ZOOM_RESTORE_EASE
Camera.FOLLOW_EPS = DEFAULT.FOLLOW_EPS
Camera.FOLLOW_EASE = DEFAULT.FOLLOW_EASE
Camera.FOLLOW_NAME = DEFAULT.FOLLOW_NAME
Camera.PREV_NAME = DEFAULT.PREV_NAME
-- 兼容旧字段（早期版本把名字暴露成 LOAD / FOLLOW）
-- 状态
Camera.active = false  -- 是否正在跟随
Camera.locked = false  -- 是否已经关掉玩家的镜头控制
Camera.savedFocus = nil  -- 进入跟随时保存的镜头中心
Camera.savedZoom = nil  -- 进入跟随时保存的缩放
Camera.zoom = nil  -- 当前缩放（跟随/滚轮共用）
Camera.zoomDirty = false  -- 滚轮改过缩放但还没写进镜头
Camera.startZoomDone = false  -- 本局是否已经做过"开局缩放到人物"
Camera.lastX = nil  -- 上次真正写进镜头的目标（省掉重复写入）
Camera.lastY = nil
-- 引擎接口是否齐全
function Camera.Available()
    return type(SetNamedScreenByZoom) == "function"
        and type(RestoreScreen) == "function"
        and type(GetCameraFocus) == "function"
end
-- 缩放上下限
-- 优先问引擎（GetMinZoom / GetMaxZoom），拿不到再用兜底值
function Camera.ZoomLimits()
    local min, max = Camera.ZOOM_MIN, Camera.ZOOM_MAX
    if type(GetMinZoom) == "function" then
        local ok, v = MCF_Invoke(GetMinZoom)
        if ok and tonumber(v) ~= nil then min = tonumber(v) end
    end
    if type(GetMaxZoom) == "function" then
        local ok, v = MCF_Invoke(GetMaxZoom)
        if ok and tonumber(v) ~= nil then max = tonumber(v) end
    end
    if not (min > 0) then min = DEFAULT.ZOOM_MIN end
    if not (max > 0) then max = DEFAULT.ZOOM_MAX end
    if max < min then max = min end
    return min, max
end
-- 当前缩放（读不到就按 1 算）
function Camera.GetZoom()
    if Camera.zoom ~= nil and Camera.zoom > 0 then return Camera.zoom end
    local z = nil
    if type(GetCameraZoom) == "function" then
        local ok, v = MCF_Invoke(GetCameraZoom)
        if ok then z = tonumber(v) end
    end
    if z == nil or z <= 0 then z = 1 end
    Camera.zoom = z
    return z
end
-- 开局"缩放到人物"：把镜头中心对准本机操控的人物，并拉近到能看清人物的距离。
-- · START_ZOOM = 0（默认）→ 自动档：把"当前视野"拉近 START_ZOOM_FACTOR 倍
-- （默认 4），这样在任意分辨率 / 地图尺寸下都是同一个观感；
-- · START_ZOOM > 0 → 直接按这个缩放值写镜头（引擎单位，越大视野越广）；
-- · 每局只做一次（startZoomDone）：之后玩家自己滚轮缩放 / 拖镜头不会被抢回来。
function Camera.FocusOnActor(x, y)
    if Camera.startZoomDone == true then return false end
    if not Camera.Available() then return false end
    local minZoom, maxZoom = Camera.ZoomLimits()
    local zoom = tonumber(Camera.START_ZOOM) or 0
-- 只有显式开启 START_ZOOM_MAX 才用最远全览；默认走自动拉近到人物
    if Camera.START_ZOOM_MAX == true then
        zoom = maxZoom
    elseif zoom <= 0 then
        local base = nil
        if type(GetCameraZoom) == "function" then
            local ok, value = MCF_Invoke(GetCameraZoom)
            if ok then base = tonumber(value) end
        end
        if base == nil or base <= 0 then base = Camera.GetZoom() end
        local factor = tonumber(Camera.START_ZOOM_FACTOR)
        if factor == nil or factor < 1.05 then factor = 4 end
        zoom = base / factor
    end
    if zoom < minZoom then zoom = minZoom end
    if zoom > maxZoom then zoom = maxZoom end
    local pos = nil
    if x ~= nil and y ~= nil then
        pos = { x = x, y = y, z = 0 }
    elseif type(GetCameraFocus) == "function" then
        local ok, focus = MCF_Invoke(GetCameraFocus)
        if ok and type(focus) == "table" then
            pos = { x = focus.x, y = focus.y, z = focus.z or 0 }
        end
    end
    if pos == nil then return false end
    local ok = MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, pos, zoom)
    if not ok then return false end
-- 只有真的写进去了才记"本局已做"：写失败（镜头接口还没就绪）下一帧还能再来一次
    Camera.zoom = zoom
    Camera.zoomDirty = true
    Camera.startZoomDone = true
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Camera] start zoom -> " .. tostring(zoom)
            .. " (min " .. tostring(minZoom) .. ")")
    end
    MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0.6, 0.3, true)
    return true
end
-- 关掉 / 交还玩家的镜头按键
function Camera.Lock()
    if Camera.locked then return end
    Camera.locked = true
-- 关掉玩家的镜头按键后，他们自己动的镜头也没了：原来的"视角"要重记，
    if Camera.active and type(GetCameraFocus) == "function" then
        local ok, focus = MCF_Invoke(GetCameraFocus)
        if ok and type(focus) == "table" then
            Camera.savedFocus = { x = focus.x, y = focus.y, z = focus.z or 0 }
        end
    end
    if type(CancelCameraMove) == "function" then
        MCF_Invoke(CancelCameraMove)
    end
-- 镜头控制权交给 UIState 统一结算（它是唯一写入者）。
-- 相机层想独占时登记一个持有者，UIState 会算出最终开关值。
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.AcquireCameraHold) == "function" then
        MCF_Invoke(MCFPlayers.UIState.AcquireCameraHold)
    elseif type(EnableCameraControls) == "function" then
-- 界面层没加载（单独装本模组）时的兜底
        MCF_Invoke(EnableCameraControls, false)
    end
end
function Camera.Unlock()
    if not Camera.locked then return end
    if type(SetNamedScreenByZoom) == "function"
        and type(RestoreScreen) == "function"
        and type(GetCameraFocus) == "function" then
        local ok, focus = MCF_Invoke(GetCameraFocus)
        if ok and type(focus) == "table" then
            MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME,
                { x = focus.x, y = focus.y, z = focus.z or 0 },
                Camera.GetZoom())
            MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0, 0, true)
        end
    end
    Camera.locked = false
-- UIState 是镜头控制权的**唯一写入者**（引用计数在 player/uistate.lua）。
-- 这里只通知它"相机层不再独占"，由它统一算最终的开关值，
-- 绝不直接调 EnableCameraControls —— 两个写入者互不知情时
-- 会每帧下发相反指令，镜头就会左右抽搐。
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.ReleaseCameraHold) == "function" then
        MCF_Invoke(MCFPlayers.UIState.ReleaseCameraHold)
    elseif type(EnableCameraControls) == "function" then
-- 界面层没加载（单独装本模组）时的兜底
        MCF_Invoke(EnableCameraControls, true)
    end
    if type(CancelCameraMove) == "function" then
        MCF_Invoke(CancelCameraMove)
    end
end
-- 写镜头：把命名镜头的中心/缩放更新成当前值，然后切过去
local function WriteScreen(name, x, y, zoom)  -- 不删命名镜头！删了以后 RestoreScreen 的动画会中断，缩放会跳。
    if not Camera.Available() then return false end
    local pos = { x = x, y = y, z = 0 }
    local ok = MCF_Invoke(SetNamedScreenByZoom, name, pos, zoom)
    if not ok then return false end
    MCF_Invoke(RestoreScreen, name, Camera.ZOOM_RESTORE_DURATION,
        Camera.ZOOM_RESTORE_EASE, true)
    return true
end
-- 滚轮缩放
-- 返回 true 表示事件已处理（调用方应该吞掉这个按键，别让引擎再缩放一次）
function Camera.WheelZoom(down)
    if type(SetNamedScreenByZoom) ~= "function" then return false end
    local step = Camera.ZOOM_STEP
    if not (step > 0) then step = DEFAULT.ZOOM_STEP end
    local min, max = Camera.ZoomLimits()
    local zoom = Camera.GetZoom()
    if down then
-- 向后滚：拉远（zoom 变大）
        zoom = zoom * step
    else
-- 向前滚：拉近（zoom 变小）
        zoom = zoom / step
    end
    if zoom < min then zoom = min end
    if zoom > max then zoom = max end
    Camera.zoom = zoom
    Camera.zoomDirty = true
-- 立刻写一次：即使人物静止（没在跟随）也能看到缩放生效
    local focus = nil
    if Camera.active and Camera.lastX ~= nil then
        focus = { x = Camera.lastX, y = Camera.lastY }
    elseif type(GetCameraFocus) == "function" then
        local ok, f = MCF_Invoke(GetCameraFocus)
        if ok and type(f) == "table" then
            focus = { x = f.x, y = f.y }
            Camera.savedFocus = { x = f.x, y = f.y, z = f.z or 0 }
        end
    end
    if focus ~= nil then
        WriteScreen(Camera.active and Camera.FOLLOW_NAME or Camera.PREV_NAME,
            focus.x, focus.y, zoom)
    end
    return true
end
-- 按住缩放（"缩放"那一行改键后的追加键用）
-- 按住 = 拉到最近，松开 = 还原到按住前的缩放。
-- 没有等价的单个原生键可翻译（缩放本来就是滚轮），所以单独实现。
-- on == true 记下当前缩放并拉近；on == false 还原。
function Camera.HoldZoom(on)
    if type(SetNamedScreenByZoom) ~= "function" then return false end
    local min, max = Camera.ZoomLimits()
    local current = Camera.GetZoom()
    if on == true then
-- 已经在按住态：重复按下（引擎按住会连发 down）不重记基准，
-- 否则基准会被覆盖成"已经拉近的值"，松开就还原不回去了。
        if Camera.holdSaved ~= nil then return true end
        Camera.holdSaved = current
        local target = min
        if not (target > 0) then target = current end
        local focus = nil
        if Camera.active and Camera.lastX ~= nil then
            focus = { x = Camera.lastX, y = Camera.lastY }
        elseif type(GetCameraFocus) == "function" then
            local ok, f = MCF_Invoke(GetCameraFocus)
            if ok and type(f) == "table" then
                focus = { x = f.x, y = f.y }
                Camera.savedFocus = { x = f.x, y = f.y, z = f.z or 0 }
            end
        end
        Camera.zoom = target
        Camera.zoomDirty = true
        if focus ~= nil then
            WriteScreen(Camera.active and Camera.FOLLOW_NAME or Camera.PREV_NAME,
                focus.x, focus.y, target)
        end
        return true
    end
    local saved = Camera.holdSaved
    if saved == nil then return false end
    Camera.holdSaved = nil
    local target = saved
    if target < min then target = min end
    if target > max then target = max end
    local focus = nil
    if Camera.active and Camera.lastX ~= nil then
        focus = { x = Camera.lastX, y = Camera.lastY }
    elseif type(GetCameraFocus) == "function" then
        local ok, f = MCF_Invoke(GetCameraFocus)
        if ok and type(f) == "table" then focus = { x = f.x, y = f.y } end
    end
    Camera.zoom = target
    Camera.zoomDirty = true
    if focus ~= nil then
        WriteScreen(Camera.active and Camera.FOLLOW_NAME or Camera.PREV_NAME,
            focus.x, focus.y, target)
    end
    return true
end
-- 开始跟随：记下当前镜头，然后独占
function Camera.Begin()
    if Camera.active then return end
    Camera.active = true
    Camera.lastX = nil
    Camera.lastY = nil
    if type(GetCameraFocus) == "function" then
        local ok, focus = MCF_Invoke(GetCameraFocus)
        if ok and type(focus) == "table" then
            Camera.savedFocus = { x = focus.x, y = focus.y, z = focus.z or 0 }
-- 顺手刷新缩放：玩家静止期间可能自己滚过滚轮，沿用旧值会突然变焦
            local zOk, z = MCF_Invoke(GetCameraZoom)
            if zOk and tonumber(z) ~= nil and tonumber(z) > 0 then
                Camera.zoom = tonumber(z)
            end
        end
    end
-- 缩放沿用当前值（滚轮可能已经改过，不要覆盖）
    if Camera.zoom == nil then Camera.GetZoom() end
    Camera.savedZoom = Camera.zoom
-- 记住"原来的视角"作为一个命名镜头，退出时切回来
    if Camera.savedFocus ~= nil then
        local ok = MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, Camera.savedFocus,
            Camera.savedZoom or 1)
        if not ok then Camera.savedFocus = nil end
    end
    Camera.Lock()
end
-- 每帧把镜头推到 (x, y)（世界坐标）
function Camera.Follow(x, y, force, direct)
    if not Camera.Available() then return false end
    if x == nil or y == nil then return false end
    if not Camera.active then Camera.Begin() end
    if not Camera.active then return false end
-- 目标几乎没动、缩放也没变就不写，省掉每帧两次跨引擎调用
    local eps = tonumber(Camera.FOLLOW_EPS) or DEFAULT.FOLLOW_EPS
    if direct then eps = 0.05 end
    local moved = force or Camera.lastX == nil
        or math.abs(x - Camera.lastX) >= eps or math.abs(y - Camera.lastY) >= eps
    if not moved and not Camera.zoomDirty then return true end
    Camera.lastX, Camera.lastY = x, y
    Camera.zoomDirty = false
    local zoom = Camera.GetZoom()
    local ok = MCF_Invoke(SetNamedScreenByZoom, Camera.FOLLOW_NAME, { x = x, y = y, z = 0 }, zoom)
    if not ok then return false end
-- 物理帧直连：镜头与人物 rig/血条使用同一物理坐标，不叠加额外的 25Hz 缓动
    local ease = 0
    if not direct then
        ease = tonumber(Camera.FOLLOW_EASE) or DEFAULT.FOLLOW_EASE
    end
    MCF_Invoke(RestoreScreen, Camera.FOLLOW_NAME, 0, ease, true)
    return true
end
-- 停止跟随并交还镜头（切回进来之前的视角）
function Camera.Release()
    if not Camera.active then
        Camera.Unlock()
        return
    end
    Camera.active = false
    Camera.lastX, Camera.lastY = nil, nil
    if Camera.savedFocus ~= nil and type(RestoreScreen) == "function" then
        MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, Camera.savedFocus,
            Camera.savedZoom or Camera.GetZoom())
        MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0, 0, true)
    end
    local restored = false
    if type(SetNamedScreenByZoom) == "function"
        and type(RestoreScreen) == "function"
        and type(GetCameraFocus) == "function" then
        local ok, focus = MCF_Invoke(GetCameraFocus)
        if ok and type(focus) == "table" then
            local pos = { x = focus.x, y = focus.y, z = focus.z or 0 }
            local zoom = Camera.GetZoom()
            MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, pos, zoom)
            MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0, 0, true)
            restored = true
            Camera.Unlock()
            MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, pos, zoom)
            MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0, 0, true)
        end
    end
    if not restored then
        if Camera.savedFocus ~= nil and type(RestoreScreen) == "function" then
            MCF_Invoke(SetNamedScreenByZoom, Camera.PREV_NAME, Camera.savedFocus,
                Camera.savedZoom or Camera.GetZoom())
            MCF_Invoke(RestoreScreen, Camera.PREV_NAME, 0, 0, true)
        end
        Camera.Unlock()
    end
    if type(DeleteNamedScreen) == "function" then
        MCF_Invoke(DeleteNamedScreen, Camera.FOLLOW_NAME)
        MCF_Invoke(DeleteNamedScreen, Camera.PREV_NAME)
    end
    Camera.savedFocus = nil
    Camera.savedZoom = nil
    Camera.zoomDirty = false
-- 缩放保留：退出操控后玩家继续用那个缩放看地图，更符合直觉
end
-- 换局/退出：保证镜头控制权一定回到玩家手里
function Camera.Reset()
    Camera.Release()
    Camera.active = false
    Camera.locked = false
-- 按住缩放的基准也要清：否则换局后第一次按"缩放"键会还原成上一局的缩放值
    Camera.holdSaved = nil
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.ReleaseCameraHold) == "function" then
        MCF_Invoke(MCFPlayers.UIState.ReleaseCameraHold)
    end
    Camera.savedFocus = nil
    Camera.savedZoom = nil
    Camera.zoomDirty = false
    Camera.startZoomDone = false
    Camera.lastX, Camera.lastY = nil, nil
end
