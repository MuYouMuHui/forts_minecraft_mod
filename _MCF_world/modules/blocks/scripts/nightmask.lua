-- modules/blocks/scripts/nightmask.lua —— 黑夜方块着色（不再创建全屏世界控件遮罩）
-- 世界层控件永远盖在引擎特效（人物 / 生物 / 太阳 / 月亮 / 星星）上面，所以黑夜不用半透明黑幕控件，
-- 而是在方块渲染层把每个在屏方块 / 地下遮罩控件按当前 alpha 自身压暗（k = 255 - alpha）：
--   · 与方块同处于 _MCF_world 的 OnUpdate，同帧生效，镜头移动 / 重置视野都不会穿帮或闪缺；
--   · 人物 / 生物另由 render.lua 的 actor 暗影控件跟随压暗（调试光内保持原亮）；天体、HUD 不受影响；
--   · 调试光世界矩形内的格子保持满亮（k = 255）；
--   · 透明度与调试光区由 _MCF 主脚本通过 mcf_night_mask_state 推送。
MCFBlocks = MCFBlocks or {}
local R = MCFBlocks.Render
local Util = MCFBlocks.Util
local NM = {}
MCFBlocks.NightMask = NM
NM.PREFIX = "mcfb_night_"          -- 旧版黑幕控件名前缀，仅用于清理残留
NM.LEGACY_MAX = 256
NM.MAX_LIGHTS = 8
NM.MAX_ACTORS = 64
NM.legacyCleaned = false
NM.lastLogKey = nil
NM.state = {
    alpha = 0,
    layerZ = -204,
    tileCells = 12,
    maxRects = 192,
    sprite = "MCF_GRID_TEX",
    lights = {},
    actors = {},
}
local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local function ReadRect(src)
    if type(src) ~= "table" then return nil end
    local x1 = tonumber(src.x1 or src[1])
    local y1 = tonumber(src.y1 or src[2])
    local x2 = tonumber(src.x2 or src[3])
    local y2 = tonumber(src.y2 or src[4])
    if x1 == nil or y1 == nil or x2 == nil or y2 == nil then return nil end
    if x2 < x1 then x1, x2 = x2, x1 end
    if y2 < y1 then y1, y2 = y2, y1 end
    if x2 - x1 < 0.5 or y2 - y1 < 0.5 then return nil end
    return { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
end
local function ReadActor(src)
    if type(src) ~= "table" then return nil end
    local x = tonumber(src.x)
    local y = tonumber(src.y)
    local w = tonumber(src.w)
    local h = tonumber(src.h)
    if x == nil or y == nil or w == nil or h == nil then return nil end
    if w <= 0.5 or h <= 0.5 then return nil end
    return { x = x, y = y, w = w, h = h }
end
-- 主脚本推送状态：alpha=0 表示白天 / 加载 / 关闭黑夜，方块恢复原色
function NM.SetState(st)
    local S = NM.state
    local okState = (type(st) == "table" and st.ok == true)
    local alpha = 0
    if okState then
        alpha = math.floor(Clamp(tonumber(st.alpha) or 0, 0, 255))
    end
    S.alpha = alpha
    if okState then
        S.layerZ = tonumber(st.layerZ) or -204
        local tc = math.floor(tonumber(st.tileCells) or 12)
        S.tileCells = Clamp(tc, 1, 64)
        local mr = math.floor(tonumber(st.maxRects) or 192)
        S.maxRects = Clamp(mr, 1, 256)
        if type(st.sprite) == "string" and st.sprite ~= "" then
            S.sprite = st.sprite
        end
        local lights = {}
        if type(st.lights) == "table" then
            local i
            for i = 1, #st.lights do
                local rect = ReadRect(st.lights[i])
                if rect ~= nil then
                    lights[#lights + 1] = rect
                    if #lights >= NM.MAX_LIGHTS then break end
                end
            end
        end
        S.lights = lights
        local actors = {}
        if type(st.actors) == "table" then
            local j
            for j = 1, #st.actors do
                local box = ReadActor(st.actors[j])
                if box ~= nil then
                    actors[#actors + 1] = box
                    if #actors >= NM.MAX_ACTORS then break end
                end
            end
        end
        S.actors = actors
    else
        S.lights = {}
        S.actors = {}
    end
    return alpha
end
local function WithFrame(fn)
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        Util.WithControlFrame(R.controlFrame or 1, fn)
    else
        fn()
    end
end
-- 首帧清理旧版本 mcfb_night_1..256 黑幕控件残留（只做一次，不生成任何新控件）
function NM.CleanupLegacy()
    if NM.legacyCleaned then return end
    NM.legacyCleaned = true
    if type(DeleteControl) == "function" then
        WithFrame(function()
            local i
            for i = 1, NM.LEGACY_MAX do
                MCF_Invoke(DeleteControl, "", NM.PREFIX .. tostring(i))
            end
        end)
    end
end
-- 换图 / 换维度 / 离开战局：重置着色状态（方块控件本身由 Render.Clear 删除）
function NM.Clear()
    local S = NM.state
    S.alpha = 0
    S.lights = {}
    S.actors = {}
    NM.lastLogKey = nil
    if type(R) == "table" and type(R.ResetNightTint) == "function" then
        R.ResetNightTint()
    end
    if type(R) == "table" and type(R.ResetNightActors) == "function" then
        R.ResetNightActors()
    end
end
-- 脚本禁用 / 未就绪：把所有方块恢复原色（透明度归零），人物夜影全部隐藏
function NM.HideAll()
    local S = NM.state
    if S.alpha == 0 and #S.lights == 0 and #S.actors == 0 then return end
    S.alpha = 0
    S.lights = {}
    S.actors = {}
    NM.lastLogKey = nil
    if type(R) == "table" and type(R.UpdateNightTint) == "function" then
        R.UpdateNightTint(0, {})
    end
    if type(R) == "table" and type(R.UpdateNightActors) == "function" then
        R.UpdateNightActors(0, {}, {})
    end
end
-- 显示帧：Render.Frame 之后调用，把最新 alpha / 调试光区同步给方块渲染层（仅变化时改控件颜色）
function NM.Frame()
    NM.CleanupLegacy()
    if type(R) ~= "table" or type(R.UpdateNightTint) ~= "function" then return end
    local S = NM.state
    local changed = R.UpdateNightTint(S.alpha, S.lights)
    if type(R.UpdateNightActors) == "function" then
        R.UpdateNightActors(S.alpha, S.lights, S.actors)
    end
    local key = tostring(S.alpha) .. "|" .. tostring(#S.lights)
    if key ~= NM.lastLogKey then
        NM.lastLogKey = key
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth(string.format("night tint alpha=%d keep=%d lights=%d actors=%d changed=%s",
                S.alpha, 255 - S.alpha, #S.lights, #S.actors, tostring(changed or 0)))
        elseif type(Util) == "table" and type(Util.Log) == "function" then
            Util.Log(string.format("night tint alpha=%d keep=%d lights=%d actors=%d",
                S.alpha, 255 - S.alpha, #S.lights, #S.actors))
        end
    end
end
-- 换图 / 换维度 / 离开战局时顺带清空着色状态与旧黑幕状态
if type(R) == "table" and type(R.Clear) == "function" then
    local baseClear = R.Clear
    function R.Clear()
        if type(R.ResetNightTint) == "function" then R.ResetNightTint() end
        if type(R.ResetNightActors) == "function" then R.ResetNightActors() end
        NM.state.alpha = 0
        NM.state.lights = {}
        NM.state.actors = {}
        NM.lastLogKey = nil
        return baseClear()
    end
end