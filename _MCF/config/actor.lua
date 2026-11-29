--  二、人物状态机 / 动画播放（rig/actor.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Actor = MCFActors.Settings.Actor or {}
do
    local A = MCFActors.Settings.Actor
-- 动画表（Settings.Anim）的 t/length 按多少"显示帧/秒"解释。
    A.ANIM_FPS = 30
end
