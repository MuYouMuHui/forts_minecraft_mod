--  scripts/vote/protection.lua —— 发育保护：应用器 + HUD 倒计时
--
--  第二轮详情投票已经接管"投票"这件事（scripts/vote/detail.lua），本文件只保留
--  两件事：
--    1) Apply(minutes, frame)：把结算出的保护时长写成 data.mcfProtect 窗口；
--    2) 保护期 HUD：金色倒计时 + 一行规则说明，以及每 5 秒一次的自愈镜像
--       （_MCF_actors 的伤害门读的是它自己那份 data，见下面的说明）。
--
--  同步约定：
--    · data.mcfProtect = { endFrame, minutes } 是共同值，各端同帧可读；
--    · 真正的伤害门在 _mcf_actors（每个脚本的 data 互不可见），所以每个物理帧
--      用 MCF_CallScript 把窗口推过去，由它写进自己的 data.mcfProtect。
Grid = Grid or {}
Grid.ProtectVote = Grid.ProtectVote or {}
local PV = Grid.ProtectVote  -- 发育保护应用器
local FPS = 25  -- 物理帧率（秒 → 帧换算）
local DUI_ID_TOAST = "MCF_PROTECT_RESULT"  -- 结算提示行 id（自动过期）
local HUD_PARENT = "HUD"
local function DuiColour(r, g, b, a)  -- 引擎 Colour 对象（缺失时返回 nil）
    if type(Colour) ~= "function" then return nil end
    local ok, color = pcall(Colour, r, g, b, a or 255)
    if ok then return color end
    return nil
end
local COLOR_PROTECT = DuiColour(255, 199, 74, 255)  -- 倒计时：金色
local COLOR_HINT = DuiColour(150, 214, 255, 230)  -- 说明：淡青
local COLOR_TOAST = DuiColour(255, 236, 170, 255)  -- 结算：暖白
--  应用器
function PV.Minutes()  -- 本局保护时长（分钟，0 = 不保护）
    local pf = type(data) == "table" and data.mcfProtect or nil
    if type(pf) ~= "table" then return 0 end
    return math.max(0, math.floor(tonumber(pf.minutes) or 0))
end
function PV.Apply(minutes, frame)  -- 把投票结果写成保护窗口（共同帧调用）
    minutes = math.max(0, math.floor(tonumber(minutes) or 0))
    frame = math.floor(tonumber(frame) or 0)
    data = data or {}
    if minutes <= 0 then
        data.mcfProtect = nil
        if type(Util) == "table" and type(Util.LogBoth) == "function" then
            Util.LogBoth("protection applied: off", L"[MCF] 发育保护: 本局不保护")
        end
        return true
    end
    local endFrame = frame + minutes * 60 * FPS
    data.mcfProtect = { endFrame = endFrame, minutes = minutes }
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("protection applied: " .. tostring(minutes) .. " min, endFrame=" .. tostring(endFrame),
            L"[MCF] 发育保护: 本局 ", tostring(minutes), L" 分钟")
    end
    return true
end
--  保护期 HUD
local HUD_MAIN = "MCF_PROTECT_HUD"       -- 主行：倒计时
local HUD_HINT = "MCF_PROTECT_HUD_HINT"  -- 次行：规则说明
local HUD_ANCHOR = 0                     -- ANCHOR_TOP_LEFT
local HUD_POS_MAIN = { x = 20, y = 96, z = 0 }
local HUD_POS_HINT = { x = 20, y = 118, z = 0 }
--  控件位置必须是引擎的 Vector3D：直接塞 {x=,y=,z=} 时部分引擎版本会当作
--  (0,0,0)，控件贴在屏幕左上角、锚点也不生效（历史上出现过）。
local function HudPos(table3)
    if type(Vec3) == "function" then
        local ok, value = pcall(Vec3, table3.x or 0, table3.y or 0, table3.z or 0)
        if ok and value ~= nil then return value end
    end
    return { table3.x or 0, table3.y or 0, table3.z or 0 }
end
local hudBuilt = false
local hudMainText, hudHintText = nil, nil
local function HudScreenFrame(fn)  -- 控件操作统一切到屏幕帧
    local U = Grid.Utils
    if U ~= nil and type(U.WithControlFrame) == "function" then
        U.WithControlFrame(0, fn)
    else
        fn()
    end
end
local function HudBuild()  -- 建主行 + 说明行（先删后建，幂等）
    if type(AddTextControl) ~= "function" then return false end
    HudScreenFrame(function()
        if type(DeleteControl) == "function" then
            MCF_Invoke(DeleteControl, "", HUD_MAIN)
            MCF_Invoke(DeleteControl, "", HUD_HINT)
        end
        MCF_Invoke(AddTextControl, "", HUD_MAIN, " ",
            HUD_ANCHOR, HudPos(HUD_POS_MAIN), false, "Normal")
        MCF_Invoke(AddTextControl, "", HUD_HINT, " ",
            HUD_ANCHOR, HudPos(HUD_POS_HINT), false, "Normal")
        if type(SetControlColour) == "function" then
            if COLOR_PROTECT ~= nil then MCF_Invoke(SetControlColour, "", HUD_MAIN, COLOR_PROTECT) end
            if COLOR_HINT ~= nil then MCF_Invoke(SetControlColour, "", HUD_HINT, COLOR_HINT) end
        end
    end)
    hudBuilt = true
    hudMainText, hudHintText = nil, nil
    return true
end
local function HudHide()  -- 撤掉两行（保护结束 / 重开）
    if hudBuilt then
        HudScreenFrame(function()
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", HUD_MAIN)
                MCF_Invoke(DeleteControl, "", HUD_HINT)
            end
        end)
    end
    hudBuilt = false
    hudMainText, hudHintText = nil, nil
end
local function ProtectText(frame)  -- 保护期倒计时文本
    local pf = type(data) == "table" and data.mcfProtect or nil
    local now = tonumber(frame) or 0
    local remain = math.max(0, math.floor(((tonumber(pf and pf.endFrame) or 0) - now) / FPS))
    local fmt = "发育保护  %02d:%02d"
    if type(MCF_Lang) == "function" then fmt = MCF_Lang("protect_hud_title", fmt, "Protection  %02d:%02d") end
    return string.format(fmt, math.floor(remain / 60), remain % 60)
end
local function ProtectHintText()  -- 第二行说明（整段时间只显示一次）
-- 推离逻辑已按需求删除，说明行不再提"会被推开"
    local zh = "保护期内不会受到敌方伤害"
    if type(MCF_Lang) == "function" then
        return MCF_Lang("protect_hud_hint", zh, "no damage from enemies during protection")
    end
    return zh
end
local function HudUpdate(frame)  -- 每物理帧：保护期内刷新文本
    local pf = type(data) == "table" and data.mcfProtect or nil
    if type(pf) ~= "table" or (tonumber(pf.endFrame) or 0) <= frame then
        HudHide()
        return
    end
--  加载界面还盖着的时候先不动控件：避免倒计时压在投票面板上
    if Grid.Load ~= nil and Grid.Load.shown == true then return end
    if not hudBuilt and not HudBuild() then return end
    if type(SetControlText) ~= "function" then return end
    local text = ProtectText(frame)
    if text ~= hudMainText then
        hudMainText = text
        MCF_Invoke(SetControlText, "", HUD_MAIN, text)
    end
    local hint = ProtectHintText()
    if hint ~= hudHintText then
        hudHintText = hint
        MCF_Invoke(SetControlText, "", HUD_HINT, hint)
    end
end
--  保护窗口镜像
--  真正的伤害门在 _MCF_actors 的 V.OnHit，它读的是
--  **那个脚本自己的 data**（引擎的 data 每个脚本各一份，互不可见）。只在 _MCF
--  里写 data.mcfProtect，伤害门永远看不到 —— 这就是"加载里显示倒计时、实际
--  一点不保护"的根因。所以每个物理帧把窗口推过去。
local mirroredEndFrame = nil
local mirrorLastFrame = nil
local function PushProtect()  -- 把本脚本 data 里的保护窗口推给 _MCF_actors
    if type(MCF_CallScript) ~= "function" then return false end
    local pf = type(data) == "table" and data.mcfProtect or nil
    local endFrame, minutes = 0, 0
    if type(pf) == "table" then
        endFrame = math.floor(tonumber(pf.endFrame) or 0)
        minutes = math.floor(tonumber(pf.minutes) or 0)
    end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_protect", { endFrame, minutes }, nil)
    if not ok or ret == false then return false end
    return true
end
function PV.SyncProtect(frame)  -- 窗口变化立推，另外每 5 秒自愈重推一次
    frame = math.floor(tonumber(frame) or 0)
    local pf = type(data) == "table" and data.mcfProtect or nil
    local endFrame = 0
    if type(pf) == "table" then endFrame = math.floor(tonumber(pf.endFrame) or 0) end
    local unchanged = (mirroredEndFrame ~= nil and mirroredEndFrame == endFrame)
    if unchanged and mirrorLastFrame ~= nil and frame - mirrorLastFrame < FPS * 5 then return end
    if PushProtect() then
        mirroredEndFrame = endFrame
        mirrorLastFrame = frame
    else
        mirrorLastFrame = frame  -- 失败也记帧，防止每帧刷 MCF_CallScript
    end
end
function PV.Update(frame)  -- 物理帧：镜像保护窗口 + 刷新倒计时 HUD
    frame = math.floor(tonumber(frame) or 0)
    PV.SyncProtect(frame)
    local pf = type(data) == "table" and data.mcfProtect or nil
    if type(pf) == "table" and (tonumber(pf.endFrame) or 0) > frame then
        HudUpdate(frame)
    else
        HudHide()
    end
end
function PV.Reset()  -- 新一局：清空保护状态
    data = data or {}
    data.mcfProtect = nil
    mirroredEndFrame = nil
    mirrorLastFrame = nil
    HudHide()
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, DUI_ID_TOAST)
    end
end
