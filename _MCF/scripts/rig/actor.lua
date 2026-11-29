-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.actor_rig = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/rig/actor/01_parts.lua")
SID.Load("scripts/rig/actor/02_pose.lua")
SID.Load("scripts/rig/actor/03_animation.lua")
--  ④抖动（低血量 / 低饱食度上下跳）：纯本机表现层，必须在 03_animation 之后装载
--     ——它给 ActorMT 挂 ShakeOffset / ShakeUpdate，而 ApplyPose 里已经
--     用 type(self.ShakeOffset) 做了"没装载就跳过"的兜底，顺序反了也不会炸，
--     只是会静默不抖。放在这里保证一定生效。
SID.Load("scripts/rig/actor/04_shake.lua")
