-- scripts/mode/bloodmoon/11_shop_ui.lua —— 血月筑城补给站本机面板 + 输入路由
-- 本文件只做本机表现：按钮点击转调 B.RequestBuy；不直接写共享 data。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local S = {}
Grid.BloodmoonShop = S
B.ShopUI = S

local PFX = "mcf_bm_shop_"
local ROOT = PFX .. "root"
local CLOSE = PFX .. "close"
local BUY_PFX = PFX .. "buy_"
local TITLE = PFX .. "title"
local GOLD = PFX .. "gold"
local HINT = PFX .. "hint"
local ROW_NAME = PFX .. "name_"
local ROW_DESC = PFX .. "desc_"
local ROW_LV = PFX .. "lv_"
local FRAME = 0
local PANEL_W = 760
local ROW_H = 42
local HEAD_H = 44
local FOOT_H = 34

local Util = Grid.Utils
local Lines = Grid.Lines
local names = {}
S.visible = false
S.built = false
S.openFrame = 0

local function Text(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local got = MCF_Language.GetOr(key, nil)
        if type(got) == "string" and got ~= "" then return got end
    end
    return fallback or key
end

local function MakeColour(r, g, b, a)
    if type(Lines) == "table" and type(Lines.MakeColour) == "function" then
        return Lines.MakeColour({ r = r, g = g, b = b, a = a })
    end
    if type(Colour) == "function" then
        local ok, col = pcall(Colour, r, g, b, a)
        if ok then return col end
    end
    return nil
end

local function ScreenSize()
    if type(MCF_ScreenSize) == "function" then
        local ok, sw, sh = pcall(MCF_ScreenSize)
        if ok and tonumber(sw) ~= nil and tonumber(sh) ~= nil then
            return math.floor(sw), math.floor(sh)
        end
    end
    return 1600, 900
end

local function Remember(name)
    names[#names + 1] = name
    return name
end

local function AddText(name, text, x, y, style, colour, parent)
    if type(AddTextControl) ~= "function" then return nil end
    local par = parent or ROOT
    local ok = MCF_Invoke(AddTextControl, par, name, tostring(text or ""),
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 3 }, false, style or "Fine")
    if ok == false then return nil end
    if colour ~= nil and type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, par, name, colour)
    end
    Remember(name)
    return name
end

local function AddButton(name, text, x, y, w, h, colour, parent)
    if type(AddTextButtonControl) ~= "function" then return nil end
    local par = parent or ROOT
    local ok = MCF_Invoke(AddTextButtonControl, par, name, tostring(text or ""),
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 4 }, false, "Fine")
    if ok == false then return nil end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, par, name, { x = w, y = h, z = 0 })
    end
    if colour ~= nil and type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, par, name, colour)
    end
    Remember(name)
    return name
end

local function DestroyUi()
    if type(DeleteControl) == "function" then
        local function RemoveAll()
            for i = #names, 1, -1 do
                pcall(DeleteControl, ROOT, names[i])
            end
            pcall(DeleteControl, "", ROOT)
        end
        if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
            pcall(Util.WithControlFrame, FRAME, RemoveAll)
        else
            RemoveAll()
        end
    end
    names = {}
    S.visible = false
    S.built = false
end

local function ModeActive()
    if type(Mode) == "table" and type(Mode.Is) == "function" and Mode.ID_BLOODMOON ~= nil then
        return Mode.Is(Mode.ID_BLOODMOON) == true
    end
    return B.Shared(false) ~= nil
end

local function LocalAlive()
    local rec = B.PlayerRecord(B.LocalPid())
    if type(rec) ~= "table" then return false, "no_player" end
    local v = type(rec.vitals) == "table" and rec.vitals or nil
    if v == nil then return true end
    if v.dead == true or (tonumber(v.hp) ~= nil and tonumber(v.hp) <= 0) then
        return false, "dead"
    end
    return true
end

local function CanOpen()
    if not ModeActive() then return false, "finished" end
    local st = B.Shared(false)
    if st == nil or st.finished == true then return false, "finished" end
    local alive, why = LocalAlive()
    if not alive then return false, why end
    return true
end

function S.Close(instant)
    DestroyUi()
    return true
end

local function BuildUi()
    if type(AddSpriteControl) ~= "function" or type(AddTextControl) ~= "function" then return false end
    DestroyUi()
    local options = B.ShopOptions()
    local n = #options
    local W = PANEL_W
    local H = HEAD_H + n * ROW_H + FOOT_H + 10
    local sw, sh = ScreenSize()
    local px = math.max(8, math.floor((sw - W) / 2))
    local py = math.max(8, math.floor((sh - H) / 2))
    local built = false
    local function DoBuild()
        if type(AddSpriteControl) == "function" then
            MCF_Invoke(AddSpriteControl, "", ROOT, "MCF_GRID_TEX",
                ANCHOR_TOP_LEFT or 0, { x = W, y = H, z = 2 }, { x = px, y = py, z = 2 }, false)
            if type(SetControlColour) == "function" then
                local bg = MakeColour(18, 20, 26, 238)
                if bg ~= nil then MCF_Invoke(SetControlColour, "", ROOT, bg) end
            end
            Remember(ROOT)
        end
        local goldCol = MakeColour(255, 228, 150, 255)
        local textCol = MakeColour(232, 234, 240, 255)
        local dimCol = MakeColour(170, 176, 190, 255)
        local okCol = MakeColour(130, 220, 150, 255)
        local badCol = MakeColour(105, 108, 120, 255)
        AddText(TITLE, Text("bm_shop_title", "Supply Post"), 18, 12, "Normal", goldCol)
        AddText(GOLD, "", W - 210, 14, "Fine", goldCol)
        AddButton(CLOSE, Text("bm_shop_close", "Close"), W - 72, 9, 58, 22,
            MakeColour(60, 64, 78, 255))
        for i = 1, #options do
            local it = options[i]
            local y = HEAD_H + (i - 1) * ROW_H
            AddText(ROW_NAME .. tostring(i), Text(it.name_key, it.id), 18, y + 2, "Normal", textCol)
            AddText(ROW_DESC .. tostring(i), Text(it.desc_key, ""), 18, y + 20, "Fine", dimCol)
            AddText(ROW_LV .. tostring(i), "", W - 302, y + 7, "Fine", dimCol)
            AddButton(BUY_PFX .. it.id, "", W - 170, y + 3, 150, 26, okCol)
        end
        AddText(HINT, Text("bm_shop_hint", "Click a button to buy · B / Close to hide"),
            18, H - 24, "Fine", dimCol)
        built = true
    end
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        local ok = pcall(Util.WithControlFrame, FRAME, DoBuild)
        if not ok then built = false end
    else
        DoBuild()
    end
    if not built then
        DestroyUi()
        return false
    end
    S.visible = true
    S.built = true
    S.openFrame = tonumber(data and data.mcfFrame) or 0
    return true
end

function S.Refresh()
    if not S.visible or not S.built then return end
    local st = B.Shared(false)
    if st == nil then return end
    if type(SetControlText) ~= "function" then return end
    local function DoRefresh()
        local options = B.ShopOptions()
        local goldFmt = Text("bm_shop_gold_fmt", "Embers %d")
        MCF_Invoke(SetControlText, ROOT, GOLD, string.format(goldFmt, tonumber(st.gold) or 0))
        local okCol = MakeColour(130, 220, 150, 255)
        local badCol = MakeColour(105, 108, 120, 255)
        local sellingFmt = Text("bm_shop_buy_fmt", "Buy %d")
        local maxText = Text("bm_shop_sold_out", "Maxed")
        for i = 1, #options do
            local it = options[i]
            local lvFmt = Text("bm_shop_level_fmt", "Level %d/%d")
            local lvText = string.format(lvFmt, it.level, it.max_level)
            if it.effect == "heal_full" or it.effect == "ember_strike" or it.effect == "revive_ally" then
                lvText = it.sold_out and "1/1" or ""
            end
            MCF_Invoke(SetControlText, ROOT, ROW_LV .. tostring(i), lvText)
            local btnText
            if it.sold_out then btnText = maxText
            else btnText = string.format(sellingFmt, it.price) end
            MCF_Invoke(SetControlText, ROOT, BUY_PFX .. it.id, btnText)
            if type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, ROOT, BUY_PFX .. it.id,
                    it.blocked and badCol or okCol)
            end
        end
    end
    if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
        pcall(Util.WithControlFrame, FRAME, DoRefresh)
    else
        DoRefresh()
    end
end

function S.Open()
    local can, reason = CanOpen()
    if not can then
        if reason == "dead" then
            B.NotifyText("bm_msg_dead", "Waiting for dawn revive")
        elseif reason == "finished" then
            B.NotifyText("bm_msg_finished", "The match has ended")
        else
            B.NotifyText("bm_msg_no_player", "Local player not found")
        end
        return false
    end
    if S.visible then return true end
    if not BuildUi() then return false end
    S.Refresh()
    return true
end

function S.Toggle()
    if S.visible then
        S.Close(true)
        return true
    end
    return S.Open()
end

-- 输入回调（根 OnKey 先于人物快捷键调用）：返回 true = 已认领
function S.OnKey(key, down)
    local k = type(key) == "string" and string.lower(key) or ""
    if S.visible and down and (k == "escape" or k == "esc") then
        S.Close(true)
        return true
    end
    local KB = type(Grid) == "table" and Grid.Keybinds or nil
    if type(KB) == "table" and type(KB.EdgeDown) == "function"
        and KB.EdgeDown("bloodmoon_shop", key, down) then
        if S.visible then
            S.Close(true)
            return true
        end
        if not ModeActive() then return false end
        S.Open()
        return true
    end
    return false
end

function S.OnControlActivated(name)
    if type(name) ~= "string" or string.sub(name, 1, #PFX) ~= PFX then return false end
    if name == CLOSE then
        S.Close(true)
        return true
    end
    if string.sub(name, 1, #BUY_PFX) == BUY_PFX then
        local shopId = string.sub(name, #BUY_PFX + 1)
        if shopId ~= "" then B.RequestBuy(shopId) end
        return true
    end
    return name == ROOT or string.sub(name, 1, #ROW_NAME) == ROW_NAME
        or string.sub(name, 1, #ROW_DESC) == ROW_DESC
        or string.sub(name, 1, #ROW_LV) == ROW_LV
end

-- 显示帧刷新（根 OnUpdate 调用）：自动关闭条件 + 文案/价格刷新
function S.OnUpdateDisplay()
    if not S.visible then return end
    local can = CanOpen()
    if not can then
        S.Close(true)
        return
    end
    local frame = tonumber(data and data.mcfFrame) or 0
    if S.lastRefreshFrame == frame then return end
    S.lastRefreshFrame = frame
    S.Refresh()
end

-- 销毁遗留控件（离开战局 / 换局兜底）
function S.Cleanup()
    DestroyUi()
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_shop_ui"] = true
return S