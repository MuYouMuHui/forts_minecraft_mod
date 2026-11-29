--  scripts/vote/respawn.lua —— 复活时间：应用器 + 自愈重推
--
--  与 protection.lua 同构：投票逻辑已经搬到 scripts/vote/detail.lua，
--  本文件只保留"把结算出的秒数真正生效"这条链路：
--    · Apply(seconds)：写 data.mcfRespawnSeconds（共同值，重进 / 中途加入靠它恢复）；
--    · PushRespawn：跨脚本推给 _MCF_actors（复活计时在那边）；
--    · Update：把已结算的秒数补推一次（晚加入的端 / 中途重载本模组时会漏掉广播）。
Grid = Grid or {}
Grid.RespawnVote = Grid.RespawnVote or {}
local RV = Grid.RespawnVote  -- 复活时间应用器
local DUI_ID_TOAST = "MCF_RESPAWN_RESULT"  -- 结算提示行 id（自动过期）
local pushedSeconds = nil  -- 已经成功推给 _MCF_actors 的秒数（用于自愈重推）
function RV.Seconds()  -- 本局复活等待时间（秒）；0 / nil = 用配置默认
    local n = tonumber(type(data) == "table" and data.mcfRespawnSeconds or nil)
    if n == nil or n <= 0 then return nil end
    return n
end
function RV.PushRespawn(seconds)  -- 把秒数推给 _MCF_actors
    if type(MCF_CallScript) ~= "function" then return false end
    seconds = math.floor(tonumber(seconds) or 0)
    if seconds <= 0 then return false end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_respawn_seconds", { seconds }, nil)
    if not ok then return false end
    -- 跨脚本返回值只认表：数字可能被编组成 nil，不能拿 ret 判断失败
    return ret ~= false
end
function RV.Apply(seconds)  -- 把投票结果写成共同生效值（共同帧调用）
    seconds = math.floor(tonumber(seconds) or 0)
    data = data or {}
    if seconds <= 0 then
        data.mcfRespawnSeconds = nil
        return false
    end
    data.mcfRespawnSeconds = seconds
    if RV.PushRespawn(seconds) then pushedSeconds = seconds end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("respawn applied: " .. tostring(seconds) .. "s",
            L"[MCF] 复活时间: 本局 ", tostring(seconds), L" 秒")
    end
    return true
end
function RV.Update(frame)  -- 物理帧：自愈重推已结算的复活秒数
    local saved = tonumber(type(data) == "table" and data.mcfRespawnSeconds or nil)
    if saved == nil or saved <= 0 or pushedSeconds == saved then return end
    if RV.PushRespawn(saved) then pushedSeconds = saved end
end
function RV.Reset()  -- 新一局：清空
    data = data or {}
    data.mcfRespawnSeconds = nil
    pushedSeconds = nil
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, DUI_ID_TOAST)
    end
end
