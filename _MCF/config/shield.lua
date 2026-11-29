-- config/shield.lua —— 盾牌 / 持盾
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Shield = MCFActors.Settings.Shield or {}
do
    local S = MCFActors.Settings.Shield
-- 总开关：false = 盾牌只是普通物品（能拿在手上，但右键不举盾）
-- master switch for the shield system
    S.Enabled = true
-- 举盾诊断日志：排查"长按没反应"时打开；默认关闭（每次按键都打，量很大）。
-- diagnostics for raise / break / lock
    S.Diag = false
-- 举盾
-- right click TOGGLES the guard instead of holding it
    S.ToggleMode = true
-- 右键按住多少秒才算"展开盾牌"（切换模式只作用于**抬盾**这一下，收盾是即时的）。
-- seconds the right button must be held before the shield is raised
    S.RaiseDelaySec = 0.10
-- 举盾时是否把移动**速度**锁到蹲速
-- force the crouch SPEED while blocking
    S.MoveLockToCrouch = true
-- 举盾时是否连**姿势**也变成蹲姿（默认 false）
-- force the crouch POSE (bent-over look) too while blocking
    S.ForceCrouchPose = false
-- 举盾时的移动速度倍率，乘在"下蹲速度"上（1 = 就是正常蹲速）
-- movement multiplier applied on top of crouch speed while blocking
    S.BlockMoveScale = 1.0
-- 破盾
-- 斧头能不能破盾
-- axes can break the guard
    S.AxeBreaksShield = true
-- 被斧头破盾时是否还吃这次斧头的伤害
-- still take the axe damage on the breaking hit
    S.BreakHitDamage = true
-- 格挡减伤
-- 举盾时受到的伤害倍率：0.2 = 挡掉 80%。
-- damage multiplier while blocking (1 = off, 0 = fully immune)
    S.DamageScale = 0.2
-- 举盾时受到的击退倍率：0.35 = 只被推 35%。
-- knockback multiplier while blocking
    S.KnockbackScale = 0.35
-- 哪些伤害来源算"可格挡"。表里没有的来源（fall / squeeze 等环境伤害）不受影响。
-- damage sources the guard can reduce
    S.BlockSources = { melee = true, sweep = true, arrow = true }
-- 表现
-- 手持盾牌的世界长度（格）。★ 与 components.lua 的 HoldLengthShield 同值，
-- 但那个是"挂件长度"，这个是盾牌系统自己的视觉参数（以后做格挡闪光会用到）。
-- hold length in cells
    S.Length = 1.15
-- 破盾时是否让人物抖一下（复用 04_shake 的强度通道，不新增通道）
-- shake the rig when the guard breaks
    S.ShakeOnBreak = true
-- 举盾时的动画名（config/anim.lua 里的名字）
-- animation base names used while blocking
    S.AnimIdle = "block"
-- 破盾瞬间播放的动画名（留空 = 不切动画，只做抖动）
-- animation played for one moment when the guard breaks ("" = none)
    S.AnimBreak = ""
-- 诊断
-- 日志前缀（与 [MCF.Ranged][bow] 区分，方便 grep）
-- log prefix
    S.LogTag = "[MCF.Shield]"
end
