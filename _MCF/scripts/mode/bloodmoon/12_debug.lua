-- scripts/mode/bloodmoon/12_debug.lua —— 血月筑城调试快捷键（全端共同事件，仅调试权限可用）
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
-- 支持的调试命令集合
local DEBUG_CMDS = {
    gold = true,
    phase = true,
    bloodmoon = true,
    clear = true,
    boss = true,
    max = true,
    speed = true,  -- Ctrl+Alt+J：时间流速 5 倍开关
    daydec = true, -- Ctrl+Alt+7：天数 -1
    dayinc = true, -- Ctrl+Alt+8：天数 +1
}
-- 本机发起调试命令：只发共同事件，所有端在 OnDebugEvent 里写同一份共享状态
function B.DebugRequest(cmd, allowed)
    if type(cmd) ~= "string" or DEBUG_CMDS[cmd] ~= true then return false end
    if allowed ~= true then
        B.NotifyText("bm_debug_denied", "Debug keys ignored (debug permission required)", "bm_debug")
        return false
    end
    local st = B.Shared(false)
    if st == nil then
        B.NotifyText("bm_debug_inactive", "Debug keys only work during a Bloodmoon match", "bm_debug")
        return false
    end
    if st.finished == true then
        B.NotifyText("bm_debug_finished", "Match finished: debug keys disabled", "bm_debug")
        return false
    end
    B.Log("debug request " .. cmd)
    local sent = B.SendCommon("MCF_BmDebug", cmd)
    if sent ~= true then return false end
-- 强制进入血月夜时同步把昼夜时钟跳到 21:00（与 Alt+C 黑夜目标一致），避免血月夜仍停在白天
    if cmd == "bloodmoon" and type(Grid) == "table" and type(Grid.Night) == "table"
        and type(Grid.Night.SetDebugHour) == "function" then
        MCF_Invoke(Grid.Night.SetDebugHour, 21, true)
    end
    return true
end
-- 共同事件落地：各端按相同顺序修改共享状态并弹出本机提示
function B.OnDebugEvent(params)
    local cmd = tostring(params or "")
    if DEBUG_CMDS[cmd] ~= true then return false end
    local st = B.Shared(false)
    if st == nil or st.finished == true then return false end
    local cfg = B.Config()
    if cmd == "gold" then
        local add = math.floor(tonumber((cfg.Debug or {}).GoldAdd) or 100)
        local total = B.AddGold(add)
        B.NotifyRaw(string.format(B.Text("bm_debug_gold", "Debug: embers +%d"), add), "bm_debug")
        B.Log("debug gold +" .. tostring(add) .. " total=" .. tostring(total))
    elseif cmd == "phase" then
        -- 夜晚阶段先清怪并置加时标记，下一物理帧倒计时归零即可直接切到下一阶段
        if B.IsNightPhase(st.phase) then
            B.CleanupMobs()
            st.batchesLeft = 0
            st.overtime = true
        end
        st.phaseLeft = 1
        B.NotifyText("bm_debug_phase", "Debug: skip current phase", "bm_debug")
        B.Log("debug skip phase=" .. tostring(st.phase))
    elseif cmd == "bloodmoon" then
        B.DebugStartBloodmoon()
        B.NotifyText("bm_debug_bloodmoon", "Debug: forcing Bloodmoon night", "bm_debug")
        B.Log("debug force bloodmoon night=" .. tostring(st.night))
    elseif cmd == "clear" then
        local n = B.CleanupMobs()
        st.batchesLeft = 0
        st.bmRefillTimer = 2147483647
        B.NotifyText("bm_debug_clear", "Debug: cleared this night's enemies", "bm_debug")
        B.Log("debug clear mobs=" .. tostring(n))
    elseif cmd == "boss" then
        if B.IsAuthority() then
            local vent = nil
            if type(B.SpawnVentFor) == "function" then
                vent = B.SpawnVentFor((tonumber(st.night) or 1) * 131 + 23)
            end
            if vent == nil then
                local col = math.max(1, B.Cols() - 6)
                vent = { col = col, row = B.SurfaceRow(col) }
            end
            B.RequestSpawn("bm_boss", vent, 1, tonumber(st.night) or 1,true)
            B.Log("debug boss requested")
        end
        B.NotifyText("bm_debug_boss", "Debug: Bloodmoon Commander summoned", "bm_debug")
    elseif cmd == "max" then
        st.levels = st.levels or {}
        local shop = cfg.Shop or {}
        -- 只升满永久强化类商品，保留一次性消耗品可继续购买测试
        for i = 1, #shop do
            local def = shop[i]
            if type(def) == "table" and def.id ~= nil and def.kind == "buff" then
                st.levels[def.id] = math.max(1, math.floor(tonumber(def.max_level) or 1))
            end
        end
        if type(B.PushBuffs) == "function" then B.PushBuffs() end
        B.NotifyText("bm_debug_max", "Debug: all shop upgrades maxed", "bm_debug")
        B.Log("debug shop max")
    elseif cmd == "speed" then
        local mul = math.floor(tonumber((cfg.Debug or {}).SpeedMul) or 5)
        if mul < 2 then mul = 5 end
        if (tonumber(st.bmSpeedMul) or 1) > 1 then
            st.bmSpeedMul = 1
            B.NotifyText("bm_debug_speed_off", "Debug: time speed x1", "bm_debug")
            B.Log("debug speed x1")
        else
            st.bmSpeedMul = mul
            B.NotifyRaw(string.format(B.Text("bm_debug_speed_on", "Debug: time speed x%d"), mul), "bm_debug")
            B.Log("debug speed x" .. tostring(mul))
        end
    elseif cmd == "daydec" or cmd == "dayinc" then
        local cur = math.floor(tonumber(st.night) or 1)
        local nxt = cur + ((cmd == "dayinc") and 1 or -1)
        if nxt < 1 then nxt = 1 end
        st.night = nxt
        local key = (cmd == "dayinc") and "bm_debug_day_inc" or "bm_debug_day_dec"
        local fmt = B.Text(key, "Debug: Day %d")
        B.NotifyRaw(string.format(fmt, nxt), "bm_debug")
        B.Log("debug day=" .. tostring(nxt))
    else
        return false
    end
    return true
end
return B
