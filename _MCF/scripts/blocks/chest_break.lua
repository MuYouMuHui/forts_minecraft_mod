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
-- 共同路径按槽号取存档随机池，旧的单端广播调用走本机随机。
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
    -- 共同事件按槽号顺序从存档随机池取样。
    if type(MCFRandPool) == "table" and type(MCFRandPool.Take) == "function" then
        return MCFRandPool.Take()
    end
    return 0.5
end
-- 方块被破坏时调用：把箱子里的东西吐出来，返回实际生成的物品总数。
-- seed 用确定性字符串（玩家挖 = "pid:序号"，爆炸 = "boom_列_行"）。
-- localRoll 只用于旧的单端广播调用。
function CB.Drop(col, row, seed, localRoll)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return 0 end
    c, r = math.floor(c), math.floor(r)
    -- 普通箱子的共同存储按主世界坐标索引。
    if Blocks and (tonumber(Blocks.viewDim) or 0) ~= 0 then return 0 end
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
        local sidx, item, scount, sd, se = one:match("^(%d+):([%w_]+):(%d+):(%d+):([%w_+:]+)$")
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
