-- potions/script.lua —— 药水与酿造模块装配
-- 装载顺序：注册层 → 饮用结算 → 投掷 → 专属通道 → 模块外壳。
-- 依赖：MCFItems（物品表）、MCFPlayers.Buffs（效果注册表）、MCFNet（共同事务）。
MCFModules = MCFModules or {}
MCFModules.potions = {} -- 本机模块上下文
local SID = MCF_SID -- 当前主包路径
MCFModules.potions.Potions = {}
-- 配置表在 bootstrap 里以 MCFPotions.Config 落地；这里拷进模块上下文后
-- 把全局名让给 05_module 的对外表。重复装载时配置已留在 MCF_PotionsConfig，不会被清掉。
if type(MCF_PotionsConfig) ~= "table" then
    MCF_PotionsConfig = (type(MCFPotions) == "table" and type(MCFPotions.Config) == "table")
        and MCFPotions.Config or {}
end
MCFModules.potions.Config = MCF_PotionsConfig
MCFPotions = nil -- 全局名留给模块外壳重新赋值
SID.Load("modules/potions/01_registry.lua")
SID.Load("modules/potions/02_drink.lua")
-- 长按读条：必须在 02_drink 之后（要调它的 UsePotionNow）
SID.Load("modules/potions/02b_drink_hold.lua")
SID.Load("modules/potions/03_throw.lua")
SID.Load("modules/potions/04_channels.lua")
SID.Load("modules/potions/05_module.lua")
SID.Load("modules/potions/06_brew.lua")
SID.Load("modules/potions/07_brew_station.lua")
SID.Load("modules/potions/08_brew_ui.lua")
SID.Load("modules/potions/09_colour.lua")
SID.Load("modules/potions/10_fx.lua")
