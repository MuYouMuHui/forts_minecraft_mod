-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.hotbar = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/hotbar/01_layout.lua")
SID.Load("scripts/player/hotbar/02_render.lua")
SID.Load("scripts/player/hotbar/03_interaction.lua")
-- 附魔闪光：实现挂在背包模块表上（10_glint.lua 先于本文件装载），
-- 本表是上面第 3 行新建的，所以要在装配末尾把三个函数搬进来。
local glintScope = MCFModules.inventory_ui
if type(glintScope) == "table" and type(glintScope.EnchGlintInstall) == "function" then
    glintScope.EnchGlintInstall(MCFModules.hotbar)
end
