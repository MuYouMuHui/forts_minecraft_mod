-- scripts/mode/bloodmoon/08_tick.lua —— 血月筑城每帧总入口（由 mode.lua 调用）
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
-- 每帧推进：阶段状态机 → 胜负判定 → 怪物注册兜底 → Boss 技能 → 击杀结算
function B.Tick(frame)
    if type(B.Update) == "function" then B.Update(frame) end
    if type(B.EvaluateOutcome) == "function" then B.EvaluateOutcome() end
    if type(B.UpdateMobs) == "function" then B.UpdateMobs(frame) end
    local st = B.Shared(false)
    if st ~= nil and st.finished ~= true then
        if type(B.UpdateBoss) == "function" then B.UpdateBoss(frame) end
        if type(B.UpdateDefenses) == "function" then B.UpdateDefenses(frame) end
        if type(B.CheckWallIntegrity) == "function" then B.CheckWallIntegrity(frame) end
        if type(B.ScanKills) == "function" then B.ScanKills(frame) end
    end
    if type(B.PhaseToast) == "function" then B.PhaseToast() end
    -- 拆墙裂纹：每帧扫一次停手/死亡重置并擦残影；每秒仅给活跃墙格续 TTL（纯本机表现）
    if type(B.SweepIdleCracks) == "function" then B.SweepIdleCracks(frame) end
    if type(B.RefreshCracks) == "function" then B.RefreshCracks(frame) end
    if type(B.UpdateHud) == "function" then B.UpdateHud(frame) end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_tick"] = true
return B