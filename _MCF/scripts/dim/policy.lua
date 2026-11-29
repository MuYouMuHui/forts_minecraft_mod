-- dim/policy.lua —— 其他维度启用策略：模式规则 + 手动禁用
-- 只回答"这个维度现在能不能用"，不负责生成、不写 data。
Dim.Policy = {}
local P = Dim.Policy
-- 读配置表：缺失时返回 nil，由下面的硬兜底规则接管
local function Cfg()
    if type(Grid) == "table" and type(Grid.config) == "table"
        and type(Grid.config.Dim) == "table" then
        return Grid.config.Dim
    end
    return nil
end
-- 当前模式 id：模式层优先，其次读共同 data，最后按生存模式
local function ModeId()
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and type(mode) == "string" and mode ~= "" then return mode end
    end
    if type(data) == "table" and type(data.mcfMode) == "string" then
        return data.mcfMode
    end
    return "survival"
end
P.ModeId = ModeId
-- 其他维度是否整体禁用（true = 下界 / 末地全部不可用）
function P.Disabled()
    local cfg = Cfg()
    if cfg == nil then
-- 缺配置：按需求固定饥饿游戏与起床战争禁用
        local mode = ModeId()
        return mode == "hunger" or mode == "bedwars"
    end
    if cfg.ManualDisable == true then return true end
    local modes = cfg.DisabledModes
    if type(modes) ~= "table" then return false end
    return modes[ModeId()] == true
end
-- 指定维度是否禁用：主世界恒可用
function P.Blocked(index)
    local value = math.floor(tonumber(index) or 0)
    if value <= 0 then return false end
    return P.Disabled()
end
-- 指定维度是否允许使用 / 是否允许初始化地形
function P.Allowed(index)
    return not P.Blocked(index)
end
-- 蓝图连线目标是否被禁用：sourceDim == 目标是回程门，不算禁用
function P.LinkBlocked(sourceDim, def)
    if type(def) ~= "table" then return false end
    local linkKey = def.linkKey
    if type(linkKey) ~= "string" or linkKey == "" then return false end
    if type(Dim) ~= "table" or type(Dim.Def) ~= "function" then return false end
    local targetDef = Dim.Def(linkKey)
    if type(targetDef) ~= "table" then return false end
    local target = math.floor(tonumber(targetDef.index) or 0)
    if target <= 0 then return false end
    if math.floor(tonumber(sourceDim) or 0) == target then return false end
    return P.Blocked(target)
end
return P
