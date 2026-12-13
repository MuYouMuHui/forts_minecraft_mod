-- restore：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.player_runtime -- 本机模块上下文
function __MCF_SCOPE.Actors.SyncFromData()  -- 从 data 表重建一次人物
    if __MCF_SCOPE.Actors.IsObserver() then return false end
    __MCF_SCOPE.State.rejoinMine = 0
    __MCF_SCOPE.State.rejoinRecords = 0
    __MCF_SCOPE.State.rejoinOwners = ""
    if not __MCF_SCOPE.Actors.IsReady() then return false end
    if MCFPlayers == nil or type(MCFPlayers.OwnedByClient) ~= "function" then
        return false
    end
    local okAll, list = MCF_Invoke(MCFPlayers.All)
    if not okAll or type(list) ~= "table" then return false end
    local myClient = 0
    if type(MCFPlayers.LocalClientIndex) == "function" then
        local okC, v = MCF_Invoke(MCFPlayers.LocalClientIndex)
        if okC then myClient = math.floor(tonumber(v) or 0) end
    end
    -- 共同物理帧已确认唯一身份；恢复端不能另选或退役其他人物。
    local LC = MCFPlayers.Lifecycle -- 本机生命周期模块
    local myPrimaryPid = nil
    if type(LC) == "table" and type(LC.Primary) == "function" then
        myPrimaryPid = LC.Primary(myClient) -- 原人物稳定编号
    end
-- 每局最多恢复几个人物（Settings.PlayerSync.restoreLimit，兜底 8）
    local limit = 8
    local syncCfg = nil
    if type(MCFActors.Settings) == "table" then
        syncCfg = MCFActors.Settings.PlayerSync
    end
    if type(syncCfg) == "table" then
        limit = math.floor(tonumber(syncCfg.restoreLimit) or limit)
    end
    if limit < 1 then limit = 1 end
    local mine, remote = 0, 0
    for i = 1, #list do
        local rec = list[i]
        local owner = tonumber(rec.owner)
        if owner == nil then
            local id = tonumber(rec.id)
            owner = (id ~= nil) and math.floor(id / 10000) or nil
        end
        if owner == myClient and rec.isTestDummy ~= true then
            local recId = math.floor(tonumber(rec.id) or 0)
            local x, y = tonumber(rec.x), tonumber(rec.y) -- 原人物最后位置
            if x == nil or y == nil or not __MCF_SCOPE.Actors.InWorldBounds(x, y) then
                x, y = __MCF_SCOPE.Actors.RespawnPoint({ playerId = recId, teamId = rec.teamId }, __MCF_SCOPE.State.engineFrame or 0)
            end
            if myPrimaryPid == nil or recId ~= myPrimaryPid or rec.retired == true
                or (type(LC) == "table" and type(LC.Current) == "function" and not LC.Current(rec)) then
                -- 非主记录只跳过，身份由共同生命周期统一维护。
            elseif #__MCF_SCOPE.State.actors < limit and x ~= nil and y ~= nil
                and __MCF_SCOPE.Actors.InWorldBounds(x, y) then
-- rec.id 是 playerId（clientIndex*10000 + actorId），
-- 必须拆出本机 actor id 才能复用同一个编号；
-- playerId 原样传回去，保证 Register 用的还是 data 里那个 key。
                local recPid = math.floor(tonumber(rec.id) or 0)
                local actorId = recPid - myClient * 10000
                if actorId < 1 or actorId > 9999 then actorId = nil end
-- 记录位置"埋"在实心方块里（退出前在地下挖矿 / 退出后地形塌了）：
-- 就地生成会把人埋在石头深处，看不见也动不了（重进
-- 日志实锤：rebuild 在 264,-404 地下 30 多格处建人）。改用出生
-- 分区点 —— RespawnPoint 是全端确定性公式，各端算出同一个坐标。
                local spawnX, spawnY = x, y
                do
                    local cell = __MCF_SCOPE.CallFramework("mcf_api_CellFromWorld", x, y)
                    if type(cell) == "table" and cell.col ~= nil then
                        local col = math.floor(tonumber(cell.col) or -1)
                        local row = math.floor(tonumber(cell.row) or -1)
                        local up = __MCF_SCOPE.Actors.UpSign()
                        local headRow = math.floor((tonumber(cell.row) or 0) + up * 1.5)
                        if __MCF_SCOPE.Actors.IsSolidCell(col, row) or __MCF_SCOPE.Actors.IsSolidCell(col, headRow) then
-- 向上找第一个"脚 + 头"都空的行，在原地头顶把人放出来 ——
-- 需求是"重进继续操控同一个人"，直接送去出生
-- 分区等于"旧人物被删掉、出生点重新生成一个"。
-- 行 -> 世界坐标用已知 (y, row) 差值换算（y + Δrow*格宽），
-- 不依赖网格原点 / 纵轴方向的实现细节。
-- 整列都找不到空位才退回 RespawnPoint（全端确定性出生点）。
                            local cs = __MCF_SCOPE.Actors.CellSize()
                            local foundRow = nil
                            if (tonumber(cs) or 0) > 0 then
                                local curRow = row
                                for _ = 1, 48 do
                                    curRow = curRow + up
                                    local tHead = math.floor(curRow + up * 1.5)
                                    if not __MCF_SCOPE.Actors.IsSolidCell(col, curRow)
                                        and not __MCF_SCOPE.Actors.IsSolidCell(col, tHead) then
                                        foundRow = curRow
                                        break
                                    end
                                end
                            end
                            if foundRow ~= nil then
                                spawnX, spawnY = x, y + (foundRow - row) * cs
                                __MCF_SCOPE.Emit(string.format(
                                    "rebuild position buried (pid=%s at %.0f,%.0f cell %d,%d), unbury upward to row %d (%.0f,%.0f)",
                                    tostring(recPid), x, y, col, row, foundRow, spawnX, spawnY))
                            else
                                local rx, ry = nil, nil
                                if type(__MCF_SCOPE.Actors.RespawnPoint) == "function" then
                                    local okR, rpx, rpy = MCF_Invoke(__MCF_SCOPE.Actors.RespawnPoint,
                                        { playerId = recPid, teamId = rec.teamId },
                                        __MCF_SCOPE.State.sharedFrame or 0)
                                    if okR then rx, ry = tonumber(rpx), tonumber(rpy) end
                                end
                                if rx ~= nil and ry ~= nil then
                                    spawnX, spawnY = rx, ry
                                    __MCF_SCOPE.Emit(string.format(
                                        "rebuild position buried (pid=%s at %.0f,%.0f cell %d,%d), no room above, respawn at %.0f,%.0f",
                                        tostring(recPid), x, y, col, row, rx, ry))
                                end
                            end
                        end
                    end
                end
                local actor = __MCF_SCOPE.Actors.Spawn(spawnX, spawnY, {
                    id = actorId,  -- 本机 actor id（复用 => 位置/物理一致）
                    playerId = recPid,  -- 稳定玩家键（data 的 key，不能变）
                    skin = rec.skin,
                    teamId = rec.teamId,
                    absTeamId = rec.absTeamId,
                    hotbarIndex = rec.hotbarIndex,
                })
                if actor ~= nil then
                    __MCF_SCOPE.Emit(string.format("rebuild spawn pid=%s at %.0f,%.0f",
                        tostring(recPid), spawnX, spawnY))
                    if rec.teamId ~= nil then
                        actor.teamId = math.floor(tonumber(rec.teamId) or 0)
                    end
                    if type(rec.facing) == "number" and rec.facing ~= 0 then
                        actor.facing = (rec.facing < 0) and -1 or 1
                    end
                    MCF_Invoke(MCFPlayers.Unpark, rec)  -- 本机预测副本
                    if MCFPlayers.Vitals ~= nil then
                        local V = MCFPlayers.Vitals
                        if type(V.ReviveOnRestore) == "function" then
                            MCF_Invoke(V.ReviveOnRestore, actor, __MCF_SCOPE.State.sharedFrame or 0)
                        end
-- 复活只改了 data，把状态推回对象（health / vitalsDown），
-- 否则下面的 SetControlled 会被 IsAlive 里的
-- "vitalsDown == true / health <= 0" 挡掉。
                        if type(V.SyncActor) == "function" then
                            MCF_Invoke(V.SyncActor, actor, __MCF_SCOPE.State.sharedFrame or 0)
                        end
                    end
                    __MCF_SCOPE.State.localPlayerId = recPid
                    MCF_Invoke(__MCF_SCOPE.Actors.SetControlled, actor)
                    if __MCF_SCOPE.State.controlled == nil and actor.vitalsDown == true then
                        __MCF_SCOPE.State.controlled = actor
                        if type(__MCF_SCOPE.Control) == "table"
                            and type(__MCF_SCOPE.Control.Clear) == "function" then
                            MCF_Invoke(__MCF_SCOPE.Control.Clear)
                        end
                    end
                    if type(__MCF_SCOPE.Actors.SetupControl) == "function" then
                        MCF_Invoke(__MCF_SCOPE.Actors.SetupControl)
                    end
                    if type(__MCF_SCOPE.Control) == "table"
                        and type(__MCF_SCOPE.Control.SettleOnGround) == "function" then
                        MCF_Invoke(__MCF_SCOPE.Control.SettleOnGround, actor, __MCF_SCOPE.Config)
                    end
-- 立刻广播位置：其他端的 ghost 直接吸附到恢复点
                    if MCFPlayers.Remote ~= nil
                        and type(MCFPlayers.Remote.SendPose) == "function" then
                        MCF_Invoke(MCFPlayers.Remote.SendPose, actor,
                            __MCF_SCOPE.Actors.IsAlive(actor))
                    end
                    MCF_Invoke(__MCF_SCOPE.Actors.BroadcastIdentity, recPid,
                        actor.absTeamId, actor.teamId, spawnX, spawnY)
                    -- 背包以引擎恢复的共同快照为准，恢复端不反向广播绝对值。
                    __MCF_SCOPE.State.spawnedFromRecord = true
                    mine = mine + 1
                end
            else
-- 记录存在但坐标不可用（旧存档 / 从没落过盘）：标成"本局未生成"，
-- 否则 HasSpawnedThisMatch 会一直返回 true，玩家按 Ctrl+B 也被拦住。
                __MCF_SCOPE.Emit(string.format(
                    "rebuild skip pid=%s owner=%s online=%s x=%s y=%s limit=%d actors=%d",
                    tostring(rec.id), tostring(owner), tostring(rec.online),
                    tostring(rec.x), tostring(rec.y), limit, #__MCF_SCOPE.State.actors))
                -- 原身份保留，下次重试继续恢复，不重新发放出生编号。
            end
        elseif MCFPlayers.Remote ~= nil
            and type(MCFPlayers.Remote.EnsureFromRecord) == "function" then
            if MCF_Invoke(MCFPlayers.Remote.EnsureFromRecord, rec) then
                remote = remote + 1
            end
        end
    end
    __MCF_SCOPE.State.rejoinMine = mine
    __MCF_SCOPE.State.rejoinRecords = #list
    if mine > 0 then
-- 已经恢复过人物：本局不再允许 Ctrl+B 重复生成
        __MCF_SCOPE.State.spawnedOnce = true
        __MCF_SCOPE.Emit(string.format("sync from data: mine=%d remote=%d records=%d",
            mine, remote, #list))
-- 重建出来了但操控没接上（记录是倒地状态被 SetControlled 拒掉等）：
-- 看门狗每帧会兜底，这里先试一次 —— 成功率最高的时机就是现在。
        __MCF_SCOPE.Actors.ReacquireControl()
    else
        local owners = ""
        for i = 1, #list do
            local recOwner = tonumber(list[i] and list[i].owner)
            if recOwner == nil then
                local recId = tonumber(list[i] and list[i].id)
                recOwner = (recId ~= nil) and math.floor(recId / 10000) or nil
            end
            owners = (owners == "") and tostring(recOwner)
                or (owners .. "," .. tostring(recOwner))
        end
        __MCF_SCOPE.State.rejoinOwners = owners
        __MCF_SCOPE.Emit(string.format(
            "sync from data REBUILT NOTHING: records=%d myClient=%d owners=[%s] (will retry)",
            #list, myClient, owners))
    end
    return (mine + remote) > 0
end
-- 主循环
-- 某格碰撞体高度（格）：0 = 不挡人；0.5 = 半格方块（床）；1 = 整格
-- 走缓存，避免每帧几十次 MCF_CallScript
function __MCF_SCOPE.Actors.SolidHeightCell(col, row)
    if col == nil or row == nil then return 0 end
    local key = tostring(col) .. ":" .. tostring(row)
    local cache = __MCF_SCOPE.State.solidCache
    local v = cache[key]
    if v ~= nil then return v end
-- 框架的碰撞高度接口会过滤树苗（0）并给出床这类半格方块的 0.5；
-- 旧框架没有这个接口时退回布尔实心判定（实心 = 整格），至少不会让人穿过地形。
    local got = __MCF_SCOPE.CallFramework("mcf_api_GetSolidHeightCell", col, row)
    local height = nil
    if type(got) == "number" then
        height = got
    elseif type(got) == "string" then
        height = tonumber(got)
    end
    if height == nil then
        local solidFlag = __MCF_SCOPE.CallFramework("mcf_api_IsSolidCell", col, row)
        if type(solidFlag) == "boolean" then
            height = solidFlag and 1 or 0
        else
            local blockName = __MCF_SCOPE.CallFramework("mcf_api_GetBlockAt", col, row)
            height = (type(blockName) == "string" and blockName ~= "") and 1 or 0
        end
    end
    if height ~= height then height = 0 end
    if height < 0 then
        height = 0
    elseif height > 1 then
        height = 1
    end
    cache[key] = height
    return height
end
-- 某格是否参与碰撞：半格方块也算实心，只是碰撞体矮了半格
function __MCF_SCOPE.Actors.IsSolidCell(col, row)
    return __MCF_SCOPE.Actors.SolidHeightCell(col, row) > 0
end
-- 世界某点脚下有没有方块（兼容旧接口）
function __MCF_SCOPE.Actors.SolidAt(x, y)
    if type(__MCF_SCOPE.State.grid) ~= "table" then
-- 拿不到网格：当作有地，免得人物一直往下掉
        return true
    end
    local cell = __MCF_SCOPE.CallFramework("mcf_api_CellFromWorld", x, y)
    if type(cell) ~= "table" or cell.col == nil then return false end
    return __MCF_SCOPE.Actors.IsSolidCell(cell.col, cell.row)
end
-- 世界某点的液体类型（"none"/"water"/"lava"）：不缓存 —— 每帧只查脚/腰两点，
-- 且液体格会被挖放改动，缓存失效逻辑不值得
function __MCF_SCOPE.Actors.LiquidAt(x, y)
    local liquid = __MCF_SCOPE.CallFramework("mcf_api_LiquidAtWorld", x, y)
    if liquid == "water" or liquid == "lava" then return liquid end
    return "none"
end
-- 把地形接口注入控制器
-- 用 Actors. 前缀（全局表字段）而不是 local：
-- Spawn 在上面就调用它，local 会拿到 nil。
function __MCF_SCOPE.Actors.SyncSolidCache()
    if type(__MCF_SCOPE.CallFramework) ~= "function" then return end
    local rev = __MCF_SCOPE.CallFramework("mcf_api_GetBlockRevision")
    if type(rev) == "string" then rev = tonumber(rev) end
    if type(rev) ~= "number" then return end
    if __MCF_SCOPE.State.solidCacheRev ~= rev then
        __MCF_SCOPE.State.solidCache = {}
        __MCF_SCOPE.State.solidCacheRev = rev
-- 方块变了（挖掉/放下）：物理这一步不要"贴地吸附"，
-- 脚下方块被挖掉时要交给重力自然下落，不能瞬移一格。
        if __MCF_SCOPE.Control ~= nil then __MCF_SCOPE.Control.TerrainChanged = true end
    end
end
function __MCF_SCOPE.Actors.SetupControl()
    local u = __MCF_SCOPE.Actors.Unit()
-- 网格没就绪就先刷一次
    if type(__MCF_SCOPE.State.grid) ~= "table" then __MCF_SCOPE.Actors.RefreshGrid() end
-- 纵轴方向：物理和摆位必须用同一个符号
    __MCF_SCOPE.Control.UpSign = __MCF_SCOPE.Actors.UpSign()
    local g = __MCF_SCOPE.State.grid
    if type(g) == "table" then
        __MCF_SCOPE.Control.Grid = {
            originX = g.originX,
            originY = g.originY,
            cellSize = g.cellSize,
            columns = g.columns,
            rows = g.rows,
        }
        __MCF_SCOPE.Control.SolidCell = __MCF_SCOPE.Actors.IsSolidCell
-- 碰撞体高度：人物物理按它算支撑面（床 = 半格），旧 Control 没有这个字段
        __MCF_SCOPE.Control.SolidHeightCell = __MCF_SCOPE.Actors.SolidHeightCell
        __MCF_SCOPE.Control.LiquidAt = __MCF_SCOPE.Actors.LiquidAt
-- 左右边界：给**地图真实范围**，别自己再往里让一格。
-- 需求 2026-12-13：玩家贴到地图边会被"额外的空气墙"挡住 —— 旧值 minX = originX + u、
-- maxX = originX + (columns-1)*u 是"中心"的夹紧范围，等于把最后一格也划到墙外，
-- 再叠上身体半宽就少走了将近一格。让 Control.StepBody 按身体半宽去缩（它知道 halfW），
-- 这里只描述地图边界本身。
        __MCF_SCOPE.Control.Bounds = {
            minX = g.originX,
            maxX = g.originX + g.columns * u,
        }
    else
        __MCF_SCOPE.Control.Grid = nil
        __MCF_SCOPE.Control.SolidCell = nil
        __MCF_SCOPE.Control.SolidHeightCell = nil
        __MCF_SCOPE.Control.LiquidAt = nil
        __MCF_SCOPE.Control.Bounds = nil
    end
end
-- 设置当前被操控的人物（nil = 不操控任何人）
function __MCF_SCOPE.Actors.SetControlled(actor)
    if __MCF_SCOPE.Actors.IsObserver() then actor = nil end
    if actor and actor.isTestDummy ~= true then
        local pid = tonumber(actor.playerId) -- 待接管人物的原始身份
        if pid == nil or math.floor(pid / 10000) ~= __MCF_SCOPE.Actors.LocalClientIndex() then return false end
    end
-- 死掉 / 已删除的人物不能再被接管；否则背包和 WASD 都会对着一个幽灵。
    if actor ~= nil and not __MCF_SCOPE.Actors.IsAlive(actor) then actor = nil end
    if actor ~= nil and type(actor) == "table" then
        __MCF_SCOPE.State.controlled = actor
-- 记住本机玩家自己的 playerId：死亡后人物被解绑，
-- 观战 / 复活倒计时还要靠它找到自己的记录（State.controlled 会是 nil）
        if actor.playerId ~= nil then __MCF_SCOPE.State.localPlayerId = actor.playerId end
-- 生成后先贴近地面：往下找最近的可站立点
        __MCF_SCOPE.Control.SettleOnGround(actor, __MCF_SCOPE.Config)
-- 新生成的默认由本地 WASD 接管
        actor.externalDriven = false
    else
        __MCF_SCOPE.State.controlled = nil
    end
    if __MCF_SCOPE.State.skinPanel.built then __MCF_SCOPE.Actors.SkinPanelRefresh() end
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
-- 背包正开着，但操控对象换人了：关掉，别让新人物看到旧人物的物品。
        if MCFPlayers.UI.visible and type(MCFPlayers.UI.IsShowing) == "function"
            and not MCFPlayers.UI.IsShowing(__MCF_SCOPE.State.controlled) then
            MCF_Invoke(MCFPlayers.UI.Close)
        end
        if MCFPlayers.UI.Refresh ~= nil then
            MCFPlayers.UI.Refresh(__MCF_SCOPE.State.controlled)
        end
    end
    return __MCF_SCOPE.State.controlled
end
-- 当前被操控的人物
function __MCF_SCOPE.Actors.GetControlled()
    return __MCF_SCOPE.State.controlled
end
-- 每个显示帧：推进动画、写姿态
-- dt 是秒；引擎的 Update 不带 delta，所以自己用 GetRealTime 算
-- 手持物品 / 护具 -> 人物组件
function __MCF_SCOPE.Actors.HeldItemName(actor)  -- 护具：每 10 帧从背包里推导一次“身上穿着什么”，不改背包数据。
    if actor == nil or MCFPlayers == nil then return "" end
    local hotbar = nil
    if MCFPlayers.UI ~= nil then hotbar = MCFPlayers.UI.Hotbar end
    if type(hotbar) ~= "table" or type(hotbar.SelectedBagSlot) ~= "function" then
        return ""
    end
    local ok, slot = MCF_Invoke(hotbar.SelectedBagSlot, actor)
    if not ok or slot == nil then return "" end
    local entry = nil
    if type(MCFPlayers.Slot) == "function" then
        local ok2, got = MCF_Invoke(MCFPlayers.Slot, actor, slot)
        if ok2 then entry = got end
    end
    if type(entry) == "table" and type(entry.item) == "string" then
        return entry.item
    end
    return ""
end
-- 处理 Q / 背包丢出的"待生成"队列（每个物理帧开头跑一次）
