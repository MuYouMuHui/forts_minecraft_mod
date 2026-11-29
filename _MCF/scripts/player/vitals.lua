-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.vitals = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/vitals/01_settings.lua")
SID.Load("scripts/player/vitals/02_survival.lua")
SID.Load("scripts/player/vitals/03_revive.lua")
SID.Load("scripts/player/vitals/04_combat.lua")
SID.Load("scripts/player/vitals/05_actor_sync.lua")
-- ⑦弓箭：拉弓状态机 + 发射。
SID.Load("scripts/player/vitals/07_ranged.lua")
-- ⑧盾牌 / 持盾：抬盾延迟、举盾状态。
SID.Load("scripts/player/vitals/08_shield.lua")
-- ⑨长矛：刺击 + 冲锋（检测到目标即突刺一次）
SID.Load("scripts/player/vitals/09_spear.lua")
-- ⑩不死图腾：致命伤害免死（消耗副手 / 快捷栏 / 背包里的图腾）
SID.Load("scripts/player/vitals/10_totem.lua")
