-- player/uistate.lua —— 界面打开时的镜头 / HUD 状态
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local S = {}
P.UIState = S
-- 当前开着界面的标记集合：key -> true
S.holders = S.holders or {}
-- 相机跟随层是否正在独占镜头（true = 脚本要自己写相机）
S.cameraHold = S.cameraHold or false
-- 上一次写给引擎的镜头状态（nil = 还没写过，下一次一定会写）
S.cameraLocked = nil
-- HUD 是否已经被隐藏过（开局只隐藏一次）
S.hudHidden = false
-- 这是**第三个**让镜头保持关闭的理由，与 holders / cameraHold 并列 ——
-- 前两个都为空时（静止不动）引擎会把镜头改回 true，
-- 表现就是“站着不动镜头就失控”，所以默认锁定为 true。
local function SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.UIState] " .. tostring(msg))
    end
end
-- 现在有没有界面开着
function S.AnyOpen()
    return next(S.holders) ~= nil
end
-- 把"锁/不锁镜头"同步给引擎。
function S.Apply(force)
    local want = S.AnyOpen() or S.cameraHold == true or S.IsUserLocked()
    if force ~= true and S.cameraLocked == want then return false end
    S.cameraLocked = want
    if type(EnableCameraControls) ~= "function" then return false end
-- 要锁（界面开着 / 相机独占）-> 关掉玩家镜头控制；否则还给他
    MCF_Invoke(EnableCameraControls, not want)
    return true
end
-- 玩家手动锁（Ctrl+L）
-- 读一个布尔配置（Config 在 player_runtime 里，拿不到就用兜底值）
local function CfgBool(key, fallback)
    local cfg = nil
    if type(MCFPlayers) == "table" then cfg = MCFPlayers.Config end
    if type(cfg) ~= "table" and type(MCFModules) == "table" then
        local rt = MCFModules.player_runtime
        if type(rt) == "table" then cfg = rt.Config end
    end
    if type(cfg) == "table" and type(cfg[key]) == "boolean" then return cfg[key] end
    return fallback
end
-- 配置里的"默认锁定"状态（默认 true）
function S.UserLockDefault()
    return CfgBool("cameraLockedByDefault", true) == true
end
-- 当前是否处于用户锁定态（首次查询会按配置初始化）
function S.IsUserLocked()
    if type(S.userLock) ~= "boolean" then S.userLock = S.UserLockDefault() end
    return S.userLock == true
end
-- 直接设定（force = true 时无视缓存写一次引擎）
function S.SetUserLock(locked, force)
    local want = (locked == true)
    local changed = (S.userLock ~= want)
    S.userLock = want
    S.Apply(force == true)
    return changed
end
-- Ctrl+L 用：切换并返回切换后的状态（true = 现在锁定）
function S.ToggleUserLock()
    local now = not S.IsUserLocked()
    S.SetUserLock(now, true)
    return now
end
-- 相机跟随层的独占登记（rig/camera.lua 调用）
-- AcquireCameraHold() 相机开始自己写镜头 -> 关掉玩家控制
-- ReleaseCameraHold() 相机不再写镜头 -> 交还给玩家（界面开着则继续锁）
-- 两者都幂等：重复调用不会重复写引擎。
function S.AcquireCameraHold()
    if S.cameraHold == true then return false end
    S.cameraHold = true
    S.Apply(false)
    return true
end
function S.ReleaseCameraHold()
    if S.cameraHold ~= true then return false end
    S.cameraHold = false
    S.Apply(false)
    return true
end
-- 给相机跟随层用的查询（保留旧接口，语义不变）
-- 返回 true = 有界面开着，相机层不该把镜头交还给玩家
-- 现在的实现里相机层已经不用它了（改走 Acquire/ReleaseCameraHold），
-- 留着是为了兼容可能存在的旧调用点。
function S.BlocksCameraReturn()
    return S.AnyOpen()
end
-- 登记"某个界面打开了"；key 用 "inventory" / "workbench" / "station" 之类
function S.Acquire(key, force)
    if type(key) ~= "string" or key == "" then return false end
    if type(S.holders) ~= "table" then S.holders = {} end
    local changed = (S.holders[key] ~= true)
    S.holders[key] = true
    if changed then S.Apply(force) end
    return changed
end
-- 登记"某个界面关闭了"
function S.Release(key, force)
    if type(key) ~= "string" or key == "" then return false end
    if type(S.holders) ~= "table" then S.holders = {} end
    local changed = (S.holders[key] == true)
    S.holders[key] = nil
    if changed then S.Apply(force) end
    return changed
end
-- 全部清空（换局 / 离开对局）。镜头无条件还给玩家。
function S.Reset()
    S.holders = {}
    S.userLock = S.UserLockDefault()
    S.cameraLocked = nil
    S.Apply(true)
end
-- 开局：隐藏原版 HUD
function S.HideHUD()
    if S.hudHidden then return false end
    if type(ShowHUD) ~= "function" then
        return false
    end
    local ok = MCF_Invoke(ShowHUD, false, false)
    if ok then
        S.hudHidden = true
        SubLog("HUD hidden for this match")
    end
    return ok
end
-- 需要时把 HUD 显示回来（提供给外部 / 调试用）
function S.ShowHUDAgain(instant)
    if type(ShowHUD) ~= "function" then return false end
    local ok = MCF_Invoke(ShowHUD, true, instant == true)
    if ok then S.hudHidden = false end
    return ok
end
-- 换局时把"已隐藏"标记清掉，让新一局重新隐藏一次
function S.ResetHUD()
    S.hudHidden = false
end
SubLog("ui state module loaded")
