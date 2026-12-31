-- scripts/mode/bloodmoon/09_revive_hud.lua —— 日出全队复活 + 顶部 HUD 推条
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
-- 强制复活单个阵亡玩家（绕过 NoRespawn/MayRevive 的常规入口，由共同事件在各端落地）
function B.RevivePlayer(pid)
    if not B.IsAuthority() then return false end
    local pidN = tonumber(pid)
    if pidN == nil or pidN <= 0 then return false end
    local rec = B.PlayerRecord(pidN)
    local v = type(rec) == "table" and type(rec.vitals) == "table" and rec.vitals or nil
    if v == nil or v.dead ~= true then return false end
    local seq = (tonumber(v.reviveSeq) or 0) + 1
    local payload = string.format("%d|%d", pidN, seq)
    return B.SendActorEvent("MCF_BmDawnRevive", payload)
end
-- 日出全队复活：结算端按玩家编号升序逐个发强制复活共同事件。
-- 载荷 "pid|seq"，seq 必须大于记录里的 reviveSeq（V.OnBloodmoonRevive 靠它去重）。
function B.BroadcastReviveAll()
    if not B.IsAuthority() then return 0 end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 0 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 0 end
    local ids = {}
    for pid, rec in pairs(byId) do
        if type(rec) == "table" and type(rec.vitals) == "table" and rec.vitals.dead == true
            and rec.retired ~= true and rec.online ~= false and rec.isTestDummy ~= true then
            ids[#ids + 1] = { key = pid, num = tonumber(rec.id) or tonumber(pid) or 0 }
        end
    end
    table.sort(ids, function(a, b)
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.key) < tostring(b.key)
    end)
    local revived = 0
    for i = 1, #ids do
        if B.RevivePlayer(ids[i].num) then revived = revived + 1 end
    end
    if revived > 0 then B.Log("dawn revive requested n=" .. tostring(revived)) end
    return revived
end
-- 血月右上角紧凑面板（对齐右上角时钟正下方，与商店同风格细描边小背板）
local PANEL_BG = "mcf_bm_hud_panel_bg"
local PANEL_L1 = "mcf_bm_hud_panel_l1"
local PANEL_L2 = "mcf_bm_hud_panel_l2"
local PANEL_L3 = "mcf_bm_hud_panel_l3" -- 底部商店快捷键提示行
local BORDER_NAMES = { "mcf_bm_hud_panel_b1", "mcf_bm_hud_panel_b2", "mcf_bm_hud_panel_b3", "mcf_bm_hud_panel_b4" }
local panelBuilt = false
local lastL1, lastL2, lastL1Wide, lastL2Wide = nil, nil, nil, nil
local lastL3, lastL3Wide = nil, nil -- 上次写入第三行的文本缓存
local lastToastPhase = nil
local PHASE_EN = {
    prep = "Prep", dusk = "Dusk", night = "Night", bloodmoon = "Bloodmoon",
    dawn = "Dawn", victory = "Victory", defeat = "Defeat",
}
local function DuiWide(key)
    if type(MCF_DuiTipText) ~= "function" then return nil end
    local ok, text, isWide = MCF_Invoke(MCF_DuiTipText, key, nil)
    if ok and isWide == true and text ~= nil then return text end
    return nil
end
local function WideAscii(text)
    local s = tostring(text)
    if s:find("[^\32-\126]") then return nil end -- 非 ASCII 严禁走 towstring，防中文乱码
    if type(towstring) ~= "function" then return nil end
    local ok, wide = MCF_Invoke(towstring, s)
    if ok and wide ~= nil then return wide end
    return nil
end
local function JoinWide(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v == nil then return nil end
        parts[#parts + 1] = v
    end
    local ok, joined = MCF_Invoke(function()
        local out = parts[1]
        for i = 2, #parts do out = out .. parts[i] end
        return out
    end)
    if ok and joined ~= nil then return joined end
    return nil
end
local function CurrentLang()
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        return MCF_Language.current
    end
    return "English"
end
local function LocalText(key, default)
    if type(MCF_Language) == "table" and type(MCF_Language.Get) == "function" then
        local ok, v = MCF_Invoke(MCF_Language.Get, key)
        if ok and type(v) == "string" and v ~= "" then return v end
    end
    if type(MCF_Language) == "table" and type(MCF_Language.strings) == "table" then
        local cur = MCF_Language.strings[CurrentLang()] or MCF_Language.strings.English
        if type(cur) == "table" and type(cur[key]) == "string" and cur[key] ~= "" then return cur[key] end
    end
    return default
end
local function PanelCfg()
    return B.Config().HudPanel or {}
end
local function MakeCol(rgb, fallback)
    if type(Colour) == "function" then
        local c = type(rgb) == "table" and rgb or fallback
        local ok, v = pcall(Colour, c[1] or 255, c[2] or 255, c[3] or 255, c[4] or 255)
        if ok then return v end
    end
    return nil
end
local function WithScreenFrame(fn)
    if type(GetControlFrame) == "function" and type(SetControlFrame) == "function" then
        local ok, prev = MCF_Invoke(GetControlFrame)
        local frameScreen = (type(FRAME_SCREEN) == "number") and FRAME_SCREEN or 0
        MCF_Invoke(SetControlFrame, frameScreen)
        local r = { MCF_Invoke(fn) }
        if ok and prev ~= nil then MCF_Invoke(SetControlFrame, prev) end
        return r[1], r[2]
    end
    return MCF_Invoke(fn)
end
local function KillLegacyHud()
    if type(MCF_DynamicUI_Kill) == "function" then pcall(MCF_DynamicUI_Kill, "mcf_bm_hud") end
end
local function PanelGeom()
    local pc = PanelCfg()
    local sw = 1600
    if type(MCF_ScreenSize) == "function" then
        local ok, first, second = MCF_Invoke(MCF_ScreenSize)
        if ok and type(first) == "table" and tonumber(first.x) ~= nil then sw = tonumber(first.x)
        elseif ok and tonumber(first) ~= nil then sw = tonumber(first)
        elseif ok and tonumber(second) ~= nil then sw = tonumber(second) end
    end
    local w = math.max(160, math.floor(tonumber(pc.Width) or 236))
    local h = math.max(30, math.floor(tonumber(pc.Height) or 44))
    -- 贴右上角时钟下方：x 为左上角屏幕坐标（锚点左上），也可换 ANCHOR_TOP_RIGHT
    local x = math.floor(sw - w - (tonumber(pc.RightMargin) or 22))
    local y = math.max(4, math.floor(tonumber(pc.Y) or 54))
    return x, y, w, h
end
local function DelChild(parent, name)
    if type(DeleteControl) ~= "function" then return end
    if type(ControlExists) == "function" then
        local ok, ex = MCF_Invoke(ControlExists, parent, name)
        if not (ok and ex == true) then return end
    end
    MCF_Invoke(DeleteControl, parent, name)
end
function B.DestroyHudPanel()
    panelBuilt = false
    lastL1, lastL2, lastL1Wide, lastL2Wide = nil, nil, nil, nil
    lastL3, lastL3Wide = nil, nil
    WithScreenFrame(function()
        for i = 1, #BORDER_NAMES do DelChild(PANEL_BG, BORDER_NAMES[i]) end
        DelChild(PANEL_BG, PANEL_L1)
        DelChild(PANEL_BG, PANEL_L2)
        DelChild(PANEL_BG, PANEL_L3)
        DelChild("", PANEL_BG)
        -- 旧版本误挂在根节点下的同名子控件一并清理
        DelChild("", PANEL_L1)
        DelChild("", PANEL_L2)
        DelChild("", PANEL_L3)
        DelChild("", "mcf_bm_hud_panel_txt")
    end)
end
function B.BuildHudPanel()
    local pc = PanelCfg()
    KillLegacyHud()
    if pc.Enabled == false or type(AddSpriteControl) ~= "function" or type(AddTextControl) ~= "function" then
        B.DestroyHudPanel()
        return false
    end
    local x, y, w, h = PanelGeom()
    B.DestroyHudPanel()
    WithScreenFrame(function()
        local anchor = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
        local zBase = 14
        MCF_Invoke(AddSpriteControl, "", PANEL_BG, "MCFP_TIP_SOLID", anchor,
            { x = w, y = h, z = zBase }, { x = x, y = y, z = zBase }, false)
        local col = MakeCol(pc.Backdrop, { 20, 22, 28, 238 })
        if col ~= nil and type(SetControlColour) == "function" then MCF_Invoke(SetControlColour, "", PANEL_BG, col) end
        local bcol = MakeCol(pc.Border, { 108, 66, 76, 230 })
        local bsize = {
            { -1, -1, w + 2, 1 }, { -1, h, w + 2, 1 }, { -1, 0, 1, h }, { w, 0, 1, h },
        }
        for i = 1, 4 do
            local b = bsize[i]
            MCF_Invoke(AddSpriteControl, PANEL_BG, BORDER_NAMES[i], "MCFP_TIP_SOLID", anchor,
                { x = b[3], y = b[4], z = zBase + 1 }, { x = b[1], y = b[2], z = zBase + 1 }, false)
            if bcol ~= nil and type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, PANEL_BG, BORDER_NAMES[i], bcol)
            end
        end
        local style = tostring(pc.Style or "Fine")
        local px = math.floor(tonumber(pc.PadX) or 10)
        local tz = zBase + 2
        MCF_Invoke(AddTextControl, PANEL_BG, PANEL_L1, "", anchor,
            { x = px, y = 5, z = tz }, false, style)
        MCF_Invoke(AddTextControl, PANEL_BG, PANEL_L2, "", anchor,
            { x = px, y = 21, z = tz }, false, style)
        MCF_Invoke(AddTextControl, PANEL_BG, PANEL_L3, "", anchor,
            { x = px, y = 37, z = tz }, false, style)
        if type(SetControlColour) == "function" then
            local c1 = MakeCol(pc.Line1Colour, { 242, 226, 206, 255 })
            local c2 = MakeCol(pc.Line2Colour, { 214, 182, 116, 255 })
            local c3 = MakeCol(pc.Line3Colour, { 186, 206, 226, 255 })
            if c1 ~= nil then MCF_Invoke(SetControlColour, PANEL_BG, PANEL_L1, c1) end
            if c2 ~= nil then MCF_Invoke(SetControlColour, PANEL_BG, PANEL_L2, c2) end
            if c3 ~= nil then MCF_Invoke(SetControlColour, PANEL_BG, PANEL_L3, c3) end
        end
        if type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", PANEL_BG, true)
        end
    end)
    panelBuilt = true
    return true
end
local function ShortPhaseWide(key, fallback)
    local w = DuiWide(key)
    if w ~= nil then return w end
    return WideAscii(fallback)
end
-- 组装第三行商店快捷键提示（纯本机 HUD，商店开关状态与改键即时刷新）
local function BuildShopHint()
    local shop = type(B.ShopUI) == "table" and B.ShopUI or nil
    local isOpen = (shop ~= nil and type(shop.IsVisible) == "function" and shop.IsVisible()) == true
    local keyText = "B"
    if shop ~= nil and type(shop.ShopKeyLabel) == "function" then
        local ok, label = pcall(shop.ShopKeyLabel)
        if ok and type(label) == "string" and label ~= "" then keyText = label end
    end
    local lang = CurrentLang()
    local l3 = nil
    local l3w = nil
    if lang == "Chinese" or lang == "Russian" then
        local pre = DuiWide("bm_hud_w_shop_pre")
        local post = DuiWide(isOpen and "bm_hud_w_shop_close" or "bm_hud_w_shop_open")
        l3w = JoinWide(pre, WideAscii(keyText), post)
    end
    if l3w == nil then
        local fmt = LocalText(isOpen and "bm_hud_shop_close" or "bm_hud_shop_open", "[ %s ] Open shop")
        local ok, text = pcall(string.format, fmt, keyText)
        l3 = ok and text or ("[" .. keyText .. "] Shop")
    end
    if l3 == nil then l3 = "[" .. keyText .. "]" end
    return l3, l3w
end
local function BuildLines(st, sec)
    local lang = CurrentLang()
    local dayNo = math.max(1, math.floor(tonumber(st.night) or 1))
    local alive = B.CountAlive()
    local bossOn = (type(st.boss) == "table") or (tonumber(B.BossPercent and B.BossPercent() or 0) or 0) > 0
    local bossPct = B.BossPercent or 0
    if type(B.BossPercent) == "function" then bossPct = B.BossPercent() or 0 end
    local gold = math.floor(tonumber(st.gold) or 0)
    local phKey = B.PhaseKey(st)
    local phEn = PHASE_EN[st.phase] or tostring(st.phase or "?")
    local phZh = (lang == "Russian") and phEn or ({ bloodmoon = "血月", prep = "备战", dusk = "黄昏", night = "夜晚", dawn = "日出" })[st.phase]
    local phaseLabel = (lang == "English") and phEn or (phZh or phEn)
    local l1 = string.format("%s%d · %s %ds", (lang == "English" and "Day " or "第"), dayNo, phaseLabel, sec)
    if lang == "English" then
        l1 = string.format("Day %d · %s %ds", dayNo, phEn, sec)
    end
    local l2, l1w, l2w
    if st.phase == "night" or st.phase == "bloodmoon" then
        if bossOn then
            l2 = string.format("%s%d · %s%d%%", (lang == "English" and "Foes " or "敌 "), alive,
                (lang == "English" and "Boss " or "首领"), math.floor(tonumber(bossPct) or 0))
        else
            l2 = string.format("%s%d · %s%d", (lang == "English" and "Foes " or "敌 "), alive,
                (lang == "English" and "Ember " or "夜烬"), gold)
        end
    else
        l2 = string.format("%s%d", (lang == "English" and "Ember " or "夜烬 "), gold)
    end
    if lang == "Chinese" or lang == "Russian" then
        local sep = DuiWide("bm_hud_w_compact_sep") or WideAscii(" | ")
        local shortKeyMap = { bloodmoon = "bm_hud_w_s_blood", prep = "bm_hud_w_s_prep", night = "bm_hud_w_s_night",
            dusk = "bm_hud_w_s_dusk", dawn = "bm_hud_w_s_dawn" }
        local pW = DuiWide(shortKeyMap[st.phase] or "bm_hud_w_s_night") or DuiWide(phKey) or WideAscii(phEn)
        if lang == "Russian" then
            l1w = JoinWide(DuiWide("bm_hud_w_night_pre"), WideAscii(dayNo), sep, pW, WideAscii(" " .. sec .. "s"))
        else
            local midW = JoinWide(DuiWide("bm_hud_w_day_mid"), DuiWide("bm_hud_w_compact_sep"))
            l1w = JoinWide(DuiWide("bm_hud_w_night_pre"), WideAscii(dayNo), midW, pW, WideAscii(" " .. sec .. "s"))
        end
        if st.phase == "night" or st.phase == "bloodmoon" then
            if bossOn then
                l2w = JoinWide(DuiWide("bm_hud_w_enemies"), WideAscii(alive), sep,
                    DuiWide("bm_hud_w_boss_short"), WideAscii(tostring(math.floor(tonumber(bossPct) or 0)) .. "%"))
            else
                l2w = JoinWide(DuiWide("bm_hud_w_enemies"), WideAscii(alive), sep,
                    DuiWide("bm_hud_w_gold_short"), WideAscii(gold))
            end
        else
            l2w = JoinWide(DuiWide("bm_hud_w_gold_short"), WideAscii(gold))
        end
    end
    return l1, l2, l1w, l2w
end
local function SetTextSmart(name, text, wide)
    if wide ~= nil and type(SetControlTextW) == "function" then
        local ok = MCF_Invoke(SetControlTextW, PANEL_BG, name, wide)
        if ok then return end
    end
    if type(SetControlText) == "function" then
        MCF_Invoke(SetControlText, PANEL_BG, name, text)
    end
end
function B.UpdateHud(frame)
    local st = B.Shared(false)
    if st == nil then return end
    KillLegacyHud()
    if st.phase == "victory" or st.phase == "defeat" then
        if panelBuilt then B.DestroyHudPanel() end
        return
    end
    local f = tonumber(frame) or 0
    local pc = PanelCfg()
    local l3, l3w = BuildShopHint()
    local l3Changed = (l3 ~= lastL3) or (l3w ~= lastL3Wide)
    local step = math.max(1, math.floor(tonumber(pc.RefreshFrames) or 25))
    if f % step ~= 0 and not l3Changed then return end
    if not panelBuilt and not B.BuildHudPanel() then return end
    local sec = math.max(0, math.ceil((tonumber(st.phaseLeft) or 0) / (B.FPS or 25)))
    local l1, l2, l1w, l2w = BuildLines(st, sec)
    WithScreenFrame(function()
        if l1 ~= lastL1 or l1w ~= lastL1Wide then
            lastL1, lastL1Wide = l1, l1w
            SetTextSmart(PANEL_L1, l1, l1w)
        end
        if l2 ~= lastL2 or l2w ~= lastL2Wide then
            lastL2, lastL2Wide = l2, l2w
            SetTextSmart(PANEL_L2, l2, l2w)
        end
        if l3 ~= lastL3 or l3w ~= lastL3Wide then
            lastL3, lastL3Wide = l3, l3w
            SetTextSmart(PANEL_L3, l3, l3w)
        end
    end)
end
-- 阶段切换提示（toast）
function B.PhaseToast()
    local st = B.Shared(false)
    if st == nil then return end
    if st.phase == lastToastPhase then return end
    lastToastPhase = st.phase
    if type(MCF_DuiToast) == "function" then
        local key = B.PhaseKey(st)
        local name = EnText(key, PHASE_EN[st.phase] or tostring(st.phase or "?"))
        local fallback = string.format(EnText("bm_hud_stage", "Night %d · %s"), tonumber(st.night) or 1, name)
        pcall(MCF_DuiToast, key, "mcf_bm_phase", fallback, 2.5)
    end
end
function B.ResetHud()
    B.DestroyHudPanel()
    lastToastPhase = nil
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_revive_hud"] = true
return B
