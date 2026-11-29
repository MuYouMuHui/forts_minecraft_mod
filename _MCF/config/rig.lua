--  四、特效续命（rig/rig.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Rig = MCFActors.Settings.Rig or {}
do
    local R = MCFActors.Settings.Rig
-- 每隔多少秒给部件特效续一次命（否则会中途消失）
    R.RENEW_EVERY = 60
-- 每次续多少秒
    R.RENEW_ADD = 300
-- 特效默认寿命（只作参考，实际以各特效文件里的 lifeSpan 为准）
    R.LIFESPAN = 3600
end
