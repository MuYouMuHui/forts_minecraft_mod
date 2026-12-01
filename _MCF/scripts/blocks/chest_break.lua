-- 主包处理箱子掉落，容器脚本仅交出槽位内容。
Grid = Grid or {}
Grid.ChestBreak = Grid.ChestBreak or {}
local CB = Grid.ChestBreak
-- 格子中心世界坐标：用网格本体接口（同环境直调，非嵌套）。
-- 口径对齐 scripts/blocks/bed_spawn.lua:195：
-- MCF_Invoke(GridGrid.WorldFromCell, col, row) -> ok, x, y。
local function WorldFromCell(col, row)
    local g = nil
    if type(GridGrid) == "table" then
        g = GridGrid
    elseif type(Grid) == "table" and type(Grid.Grid) == "table" then
        g = Grid.Grid
    end
    if g == nil or type(g.WorldFromCell) ~= "function" then return nil, nil end
    local okPos, x, y = MCF_Invoke(g.WorldFromCell, col, row)
    if not okPos or x == nil then return nil, nil end
    return tonumber(x), tonumber(y)
end
local function LogBoth(text)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, text)
    elseif type(Log) == "function" then
        MCF_Invoke(Log, text)
    end
end
-- 箱子被破坏时，里面的物品也用"玩家死亡掉落同款"的喷泉扇形
-- 喷洒出去，力度取死亡掉落的**一半**（DeathDrop.ChestSpeedScale）。
-- 参数全部复用 MCFActors.Settings.DeathDrop（config/playersync.lua），
-- 这里只兜一份默认值 —— 以后调死亡掉落，箱子会跟着一起变。
local FAN_DEFAULTS = {
    FanDeg = 70,            -- 扇形半角（度）：向上方向左右各偏这么多
    MinSpeed = 600,         -- 抛出初速度下限（像素/秒）
    MaxSpeed = 1300,        -- 抛出初速度上限（像素/秒）
    PickupDelayFrames = 3,  -- 落地后多少物理帧才能被捡起
    Drag = 0.94,            -- 空气阻力
    ChestSpeedScale = 0.5,  -- 箱子的力度倍率（0.5 = 砍一半）
}
local function FanTuning()
    local src = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        src = MCFActors.Settings.DeathDrop
    end
    local t = {}
    for k, v in pairs(FAN_DEFAULTS) do
        local n = nil
        if type(src) == "table" then n = tonumber(src[k]) end
        if n == nil then n = v end
        t[k] = n
    end
    if t.FanDeg < 0 then t.FanDeg = 0 elseif t.FanDeg > 180 then t.FanDeg = 180 end
    if t.MinSpeed < 0 then t.MinSpeed = 0 end
    if t.MaxSpeed < t.MinSpeed then t.MaxSpeed = t.MinSpeed end
    if t.ChestSpeedScale < 0 then t.ChestSpeedScale = 0 end
    if t.PickupDelayFrames < 0 then t.PickupDelayFrames = 0 end
    if t.Drag <= 0 or t.Drag > 1 then t.Drag = FAN_DEFAULTS.Drag end
    return t
end
-- 重力方向：世界可能是上下翻转的（空岛），必须跟着 up 走。
local function UpSign()
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local okUp, v = MCF_Invoke(MCFActors.UpSign)
        if okUp and (tonumber(v) == 1 or tonumber(v) == -1) then
            return tonumber(v)
        end
    end
    if type(mcf_api_GetUpSign) == "function" then
        local okUp, v = MCF_Invoke(mcf_api_GetUpSign)
        if okUp and tonumber(v) == -1 then return -1 end
    end
    return 1
end
-- 随机源（项目规则：不允许用哈希函数获取随机数，必须用 API 文档内的随机函数）：
-- · 共同事件路径（玩家挖箱子，全端在同一事件里按同一顺序走到）：用引擎
--   **确定性**随机 GetRandomFloat —— 各端消费同一条共享流，同槽位同角度 / 力度；
-- · 单端路径（爆炸炸箱子，只有权威端调本函数，速度经 SpawnBroadcast 广播
--   给其余端）：用引擎**本地**随机 GetRandomFloatLocal，不碰共享流，
--   其余端不做本次抽取也不会分叉。
local function Rand01(desc, localRoll)
    if localRoll == true then
        if type(GetRandomFloatLocal) ~= "function" then return 0.5 end
        local okL, vL = MCF_Invoke(GetRandomFloatLocal, 0, 1)
        if okL and type(vL) == "number" and vL == vL then
            if vL < 0 then vL = 0 end
            if vL > 1 then vL = 1 end
            return vL
        end
        return 0.5
    end
    -- 共同事件路径（玩家挖箱子，全端在同一事件里按同一顺序走到）：走**共享随机池**
    -- （开局阶段从引擎 GetRandomFloat 抽满存进 data，游戏中按 data 游标取用）。
    -- ★ world dump 实证：引擎在玩家重进时不恢复共享随机流，重进端直接抽流
    -- 必然分叉并被判 desync；池随 data 恢复，重进端与各端一致。
    if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
        return MCFRandPool.Take()
    end
    return 0.5
end
-- 方块被破坏时调用：把箱子里的东西吐出来，返回实际生成的物品总数。
-- seed 用确定性字符串（玩家挖 = "pid:序号"，爆炸 = "boom_列_行"）。
-- localRoll = true 表示本函数只在单一端执行（爆炸权威端），随机走本地随机。
function CB.Drop(col, row, seed, localRoll)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return 0 end
    c, r = math.floor(c), math.floor(r)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return 0
    end
-- 取件：_MCF_world 只回字符串。MCF_CallScript 直通底层返回值
-- （sid.lua:336 起：同环境直取 / 引擎通道都是直接 return 回调结果），
-- 不同通道下可能是第 1 个或第 2 个返回值，这里两种都认。
    local wx, wy = WorldFromCell(c, r)
    if not wx or not wy or not MCFItems or type(MCFItems.Spawn) ~= "function"
        or (MCFItems.Config and MCFItems.Config.Enabled == false) then return 0 end
    local r1, r2 = MCF_CallScript(MCF_Target("_mcf_functions"), -1,
        "mcf_functions_take_chest", { c, r }, nil)
    local text = nil
    if type(r1) == "string" then
        text = r1
    elseif type(r2) == "string" then
        text = r2
    end
    if text == nil or text == "" then return 0 end
    local tag = tostring(seed)
    local fan = FanTuning()
    local up = UpSign()
    local spawned = 0
    for one in string.gmatch(text, "[^|]+") do
-- 段位：槽位:物品:数量:耐久[:词条]（2026-12-01 起第 5 段可选，老格式 4 段继续认）
        local sidx, item, scount, sd, se = string.match(one, "^(%d+):([%w_]+):(%d+):(%d+):([%w_%+]*)")
        if sidx == nil then
            sidx, item, scount, sd = string.match(one, "^(%d+):([%w_]+):(%d+):(%d+)$")
        end
        if sidx ~= nil then
            local n = tonumber(scount) or 0
            if n > 0 then
                local key = "chest_" .. tostring(c) .. "_" .. tostring(r)
                    .. "_" .. tag .. "_" .. sidx
                -- 死亡掉落同款扇形：以"正上方"为中心左右各 fanDeg，
                -- 初速度在 [MinSpeed, MaxSpeed] 之间按引擎随机取值，再乘力度倍率。
                local h1 = Rand01("mcf chest drop fan angle", localRoll)
                local h2 = Rand01("mcf chest drop speed", localRoll)
                local rad = (h1 * 2 - 1) * fan.FanDeg * math.pi / 180
                local speed = (fan.MinSpeed + (fan.MaxSpeed - fan.MinSpeed) * h2)
                    * fan.ChestSpeedScale
                local vx = math.sin(rad) * speed
                local vy = up * math.cos(rad) * speed
                local spawn = localRoll == true and MCFItems.SpawnBroadcast or MCFItems.Spawn
                local okS, ret = MCF_Invoke(spawn, item, n, wx, wy, key, vx, vy,
                    fan.PickupDelayFrames, fan.Drag, 0, tonumber(sd),
                    (type(se) == "string" and se ~= "") and se or nil)
                if okS and ret == true then
                    spawned = spawned + n
                else
                    LogBoth("chest drop failed: item=" .. tostring(item)
                        .. " count=" .. tostring(n))
                end
            end
        end
    end
    return spawned
end
