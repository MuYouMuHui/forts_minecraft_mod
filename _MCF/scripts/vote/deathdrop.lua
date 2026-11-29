--  scripts/vote/deathdrop.lua —— 死亡掉落：应用器 + 自愈重推
--
--  与 protection.lua / respawn.lua 同构：投票逻辑在 scripts/vote/detail.lua，
--  本文件只保留"把结算出的档位真正生效"这条链路：
--    · Apply(mode)：写 data.mcfDeathDropMode（"all"/"half"/"none"/"clear"）；
--    · PushMode：跨脚本推给 _MCF_actors（那边 settings.deathDropMode 决定怎么掉）；
--    · Update：把已结算的档位补推一次（晚加入 / 中途重载会漏掉广播）。
Grid = Grid or {}
Grid.DeathDropVote = Grid.DeathDropVote or {}
local DV = Grid.DeathDropVote  -- 死亡掉落应用器
local DUI_ID_TOAST = "MCF_DEATHDROP_RESULT"  -- 结算提示行 id（自动过期）
local pushedMode = nil  -- 已经成功推给 _MCF_actors 的档位（用于自愈重推）
--  "clear" 是起床战争的模式硬规则（不投票）：清空背包但**不产生任何掉落物**。
--    必须在白名单里，否则 Apply 会把它归一到 "all"（掉一地），
--    SyncMode 也不会再把已经结算的档位推给玩家模块。
local MODES = { all = true, half = true, none = true, clear = true }
local function ModeValid(mode)  -- 档位是否合法
    return type(mode) == "string" and MODES[mode] == true
end
function DV.Mode()  -- 本局生效的掉落档位（没有结果时退回 all）
    local mode = type(data) == "table" and data.mcfDeathDropMode or nil
    if ModeValid(mode) then return mode end
    return "all"
end
function DV.PushMode(mode)  -- 把档位推给 _MCF_actors
    if type(MCF_CallScript) ~= "function" then return false end
    if not ModeValid(mode) then return false end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_death_drop_mode", { mode }, nil)
    if not ok then return false end
    -- 跨脚本返回值只认表：布尔可能被编组成 nil，不能拿 ret 判断失败
    return ret ~= false
end
function DV.Apply(mode)  -- 把投票结果写成共同生效值（共同帧调用）
    data = data or {}
    if not ModeValid(mode) then mode = "all" end
    data.mcfDeathDropMode = mode
    if DV.PushMode(mode) then pushedMode = mode end
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        Util.LogBoth("death drop applied: " .. tostring(mode),
            L"[MCF] 死亡掉落: 本局 ", tostring(mode))
    end
    return true
end
function DV.SyncMode()  -- 自愈重推已结算的档位
    local saved = type(data) == "table" and data.mcfDeathDropMode or nil
    if not ModeValid(saved) or pushedMode == saved then return false end
    if DV.PushMode(saved) then
        pushedMode = saved
        return true
    end
    return false
end
function DV.Update(frame)  -- 物理帧：自愈重推
    DV.SyncMode()
end
function DV.Reset()  -- 新一局：清空
    data = data or {}
    data.mcfDeathDropMode = nil
    pushedMode = nil
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, DUI_ID_TOAST)
    end
end
