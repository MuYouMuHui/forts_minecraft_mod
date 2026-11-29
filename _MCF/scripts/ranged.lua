-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
-- 自研射弹系统（弓箭远程武器）。
MCFModules = MCFModules or {}
MCFModules.ranged = MCFModules.ranged or {}
local SID = MCF_SID
SID.Load("scripts/ranged/01_defs.lua")
SID.Load("scripts/ranged/02_projectile.lua")
SID.Load("scripts/ranged/03_physics.lua")
SID.Load("scripts/ranged/04_collision.lua")
SID.Load("scripts/ranged/05_draw.lua")
SID.Load("scripts/ranged/06_damage.lua")
SID.Load("scripts/ranged/07_sync.lua")
SID.Load("scripts/ranged/08_stuck.lua")
