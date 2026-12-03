-- 拾取时序由玩家动作模块装配，外部调用继续使用同一入口。
MCFPlayers = MCFPlayers or {}
local pickup = MCFPlayers.Pickup or {}
MCFPlayers.Pickup = pickup
function pickup.Tick(actor, frame) -- 转交共同操作所需的近处掉落意图
    if pickup.RequestNearby then return pickup.RequestNearby(actor, frame) end
    return 0
end
