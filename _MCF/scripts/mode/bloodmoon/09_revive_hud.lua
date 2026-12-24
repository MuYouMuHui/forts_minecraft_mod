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
-- 顶部 HUD：DynamicUI 常驻条（时长 600s，每秒用 Update 改文本）
local hudId = nil
local hudSig = nil
local hudWide = false
local PHASE_EN = {
    prep = "Prep", dusk = "Dusk", night = "Night", bloodmoon = "BLOODMOON",
    dawn = "Dawn", victory = "VICTORY", defeat = "DEFEAT",
}
-- 当前界面语言名
local function CurrentLang()
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        return MCF_Language.current
    end
    return "English"
end
-- 取英语语言表文本（窄接口兜底）
local function EnText(key, default)
    if type(MCF_Language) == "table" and type(MCF_Language.strings) == "table" then
        local tbl = MCF_Language.strings.English
        if type(tbl) == "table" and type(tbl[key]) == "string" and tbl[key] ~= "" then
            return tbl[key]
        end
    end
    return default
end
-- 取 DUI 宽字符词条
local function DuiWide(key)
    if type(MCF_DuiTipText) ~= "function" then return nil end
    local ok, text, isWide = MCF_Invoke(MCF_DuiTipText, key, "")
    if ok and isWide == true and text ~= nil then return text end
    return nil
end
-- ASCII 片段转宽串（仅数字和符号）
local function WideAscii(text)
    if type(towstring) ~= "function" then return nil end
    local ok, wide = MCF_Invoke(towstring, tostring(text))
    if ok and type(wide) == "wstring" then return wide end
    return nil
end
-- 宽串拼接，任一片段缺失则返回 nil
local function JoinWide(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v == nil then return nil end
        parts[#parts + 1] = v
    end
    if #parts == 0 then return nil end
    local ok, joined = MCF_Invoke(function()
        local out = parts[1]
        for i = 2, #parts do out = out .. parts[i] end
        return out
    end)
    if ok and type(joined) == "wstring" then return joined end
    return nil
end
-- 窄串 HUD（英文 / 接口兜底）
local function BuildHudText(st)
    local sec = math.max(0, math.ceil((tonumber(st.phaseLeft) or 0) / (B.FPS or 25)))
    local phaseName = EnText(B.PhaseKey(st), PHASE_EN[st.phase] or tostring(st.phase or "?"))
    local parts = {}
    parts[#parts + 1] = string.format(EnText("bm_hud_stage", "Night %d · %s"),
        tonumber(st.night) or 1, phaseName)
    parts[#parts + 1] = string.format(EnText("bm_hud_timer", "%d s left"), sec)
    parts[#parts + 1] = string.format(EnText("bm_hud_gold", "Embers %d"), tonumber(st.gold) or 0)
    if st.phase == "night" or st.phase == "bloodmoon" then
        parts[#parts + 1] = string.format(EnText("bm_hud_wave", "Wave %d/%d · enemies left %d"),
            tonumber(st.wave) or 0, tonumber(st.nightTotal) or 0, B.CountAlive())
    end
    if type(st.boss) == "table" then
        parts[#parts + 1] = string.format(EnText("bm_hud_boss", "Bloodmoon Commander %d%%"),
            B.BossPercent() or 0)
    end
    if tonumber(st.winnerTeam) ~= nil then
        parts[#parts + 1] = string.format(EnText("bm_hud_winner", "Team %d wins"),
            tonumber(st.winnerTeam))
    end
    return table.concat(parts, "  |  ")
end
-- 宽串 HUD（中文 / 俄文），片段来自 lang/dui.lua
local function BuildWideHud(st, sec)
    local sep = DuiWide("bm_hud_w_sep")
    local stage = JoinWide(
        DuiWide("bm_hud_w_night_pre"), WideAscii(tonumber(st.night) or 1),
        DuiWide("bm_hud_w_night_mid"), DuiWide(B.PhaseKey(st)))
    local timer = JoinWide(
        DuiWide("bm_hud_w_time_pre"), WideAscii(sec),
        DuiWide("bm_hud_w_time_suf"))
    local gold = JoinWide(DuiWide("bm_hud_w_gold"), WideAscii(tonumber(st.gold) or 0))
    if sep == nil or stage == nil or timer == nil or gold == nil then return nil end
    local parts = { stage, timer, gold }
    if st.phase == "night" or st.phase == "bloodmoon" then
        local wave = JoinWide(
            DuiWide("bm_hud_w_wave"), WideAscii(tonumber(st.wave) or 0),
            DuiWide("bm_hud_w_wave_mid"), WideAscii(tonumber(st.nightTotal) or 0),
            DuiWide("bm_hud_w_wave_end"), WideAscii(B.CountAlive()))
        if wave == nil then return nil end
        parts[#parts + 1] = wave
    end
    if type(st.boss) == "table" then
        local boss = JoinWide(DuiWide("bm_hud_w_boss"), WideAscii(B.BossPercent() or 0), DuiWide("bm_hud_w_pct"))
        if boss == nil then return nil end
        parts[#parts + 1] = boss
    end
    if tonumber(st.winnerTeam) ~= nil then
        local winner = JoinWide(DuiWide("bm_hud_w_winner"), WideAscii(tonumber(st.winnerTeam)))
        if winner == nil then return nil end
        parts[#parts + 1] = winner
    end
    local out = parts[1]
    for i = 2, #parts do
        out = JoinWide(out, sep, parts[i])
        if out == nil then return nil end
    end
    return out
end
-- 显示或刷新 HUD；宽窄接口切换时重建
local function ShowHud(text, wide)
    if type(MCF_DynamicUI_Show) ~= "function" then return end
    if hudId ~= nil and hudWide ~= wide then
        if type(MCF_DynamicUI_Kill) == "function" then MCF_Invoke(MCF_DynamicUI_Kill, hudId) end
        hudId = nil
    end
    if hudId == nil then
        local id
        if wide and type(MCF_DynamicUI_ShowW) == "function" then
            id = MCF_DynamicUI_ShowW("HUD", "mcf_bm_hud", text, 600)
            hudWide = true
        else
            id = MCF_DynamicUI_Show("HUD", "mcf_bm_hud", text, 600)
            hudWide = false
        end
        hudId = tonumber(id) or nil
    elseif wide and hudWide then
        if type(MCF_DynamicUI_UpdateW) == "function" then MCF_DynamicUI_UpdateW(hudId, text) end
    elseif type(MCF_DynamicUI_Update) == "function" then
        MCF_DynamicUI_Update(hudId, text)
    end
end
function B.UpdateHud(frame)
    local st = B.Shared(false)
    if st == nil then return end
    local f = tonumber(frame) or 0
    if f % 25 ~= 0 then return end   -- 每秒更新一次就够
    local sec = math.max(0, math.ceil((tonumber(st.phaseLeft) or 0) / (B.FPS or 25)))
    local lang = CurrentLang()
    local text = nil
    local wide = false
    if lang == "Chinese" or lang == "Russian" then
        text = BuildWideHud(st, sec)
        if text ~= nil then wide = true end
    end
    if text == nil then text = BuildHudText(st) end
    local sig = lang .. (wide and "|W|" or "|N|") .. BuildHudText(st)
    if sig == hudSig then return end
    hudSig = sig
    ShowHud(text, wide)
end
-- 阶段切换提示（toast）
local lastToastPhase = nil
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
    if st.phase == "dawn" and st.finished ~= true then
        B.BroadcastReviveAll()
    end
end
function B.ResetHud()
    if hudId ~= nil and type(MCF_DynamicUI_Kill) == "function" then
        pcall(MCF_DynamicUI_Kill, hudId)
    end
    hudId = nil
    hudSig = nil
    hudWide = false
    lastToastPhase = nil
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_revive_hud"] = true
return B