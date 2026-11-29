-- scripts/vote/chainvote.lua —— 连锁破坏：应用器 + 读取口（需求 2026-11-22）
-- 与 maskvote.lua 同构：投票逻辑在 scripts/vote/detail.lua，本文件只负责
-- "把结算出的开关真正生效"这条链路：
-- · Apply(value)：写 data.mcfChainMine（共同值）；只有生存对抗允许为 true；
-- · Mode()：本局生效开关的唯一读取口（显式判 true/false，避开 and/or 陷阱）；
-- · Reset()：新一局回到未结算状态。
-- 同步说明：data.mcfChainMine 是共同 data，本机触发端与共同结算端读同一份，
-- 各端结论一致；本文件不读任何本机输入 / 本地随机 / 实例本地数据。
Grid = Grid or {}
Grid.ChainVote = Grid.ChainVote or {}
local CV = Grid.ChainVote  -- 连锁破坏应用器
-- 取本局模式 id：优先走模式层（唯一入口），模块缺失时退回共同 data 的字段
local function CurrentMode()
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and type(mode) == "string" then return mode end
    end
    if type(data) == "table" and type(data.mcfMode) == "string" then return data.mcfMode end
    return nil
end
-- 统一的双方言日志出口：本文件比 utils.lua 晚装载，但仍然 type 兜底
local function LogBoth(en)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en)
    end
end
-- 投票没结算 / 模块缺失 / 详情轮被跳过时的兜底值：生存对抗默认开（用户确认），
-- 其它模式一律关（连锁破坏是生存对抗的详情投票组，别处不该生效）。
function CV.Default()
    return CurrentMode() == "survival"
end
-- 本局生效的开关（共同值；没有就回落到默认）。
-- ★ 这里**不能**写成 `type(data)=="table" and data.mcfChainMine or nil`：
-- Lua 的 and/or 惯用法在值为 false 时会掉进 or 分支，"投了关闭"会被读成 nil，
-- 再被当成"没投过"回落到默认开启。必须像 maskvote 一样显式判断。
function CV.Mode()
    if type(data) == "table" then
        local value = data.mcfChainMine
        if value == true then return true end
        if value == false then return false end
    end
    return CV.Default()
end
-- 应用器：把结算结果写成共同生效值（共同帧调用）。
-- value 为 true 才可能开；nil（其它模式没有这一组）或 false 都关。
-- ★ 非生存对抗强制 false：防止上一局生存对抗的投票残留在新局里复活。
function CV.Apply(value)
    data = data or {}
    local enabled = value == true and CurrentMode() == "survival"
    data.mcfChainMine = enabled
    if enabled then
        LogBoth("chain mining applied: on")
    else
        LogBoth("chain mining applied: off")
    end
    return true
end
-- 新一局 / 判图：清掉上一局的投票结果（下次 ApplyAll 重新落地）
function CV.Reset()
    data = data or {}
    data.mcfChainMine = nil
    return true
end
