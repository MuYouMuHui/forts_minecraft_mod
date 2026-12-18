-- scripts/mode/bloodmoon/08_tick.lua —— 血月筑城每帧总入口（由 mode.lua 调用）
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

-- 每帧推进：阶段状态机 → 怪物注册兜底/寻路缓存 → Boss 技能 → 击杀结算
function B.Tick(frame)
    if type(B.Update) == "function" then B.Update(frame) end
    if type(B.UpdateMobs) == "function" then B.UpdateMobs(frame) end
    if type(B.UpdateBoss) == "function" then B.UpdateBoss(frame) end
    if type(B.ScanKills) == "function" then B.ScanKills(frame) end
    if type(B.PhaseToast) == "function" then B.PhaseToast() end
    if type(B.UpdateHud) == "function" then B.UpdateHud(frame) end
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_tick"] = true
return B