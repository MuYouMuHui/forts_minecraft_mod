-- potions/06_brew.lua —— 已停用的旧合成表配方登记
-- 历史：药水原本走 _MCF_world 的 mcf_craft_register 注册成"合成表配方"，
-- 于是它们会在工作台的 3x3 里直接合成出来。
-- 现在药水必须在酿造台里酿（07_brew_station.lua），工作台不再出药水，
-- 所以这里只保留一个空实现，避免旧调用点报 nil。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
-- 保留函数名：外部若还有调用点，返回零计数而不是报错
function PT.RegisterBrewRecipes()
    return { ok = 0, skip = 0 }
end
