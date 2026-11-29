-- config/dim.lua —— 其他维度（下界 / 末地）启用策略（纯数据）
-- 这里只放"能不能用其他维度"的规则，具体维度由拓展模组自己注册。
-- 关闭后：传送门不会成形，维度地形也不会生成；主世界始终可用。
Grid = Grid or {}
Grid.config = Grid.config or {}
Grid.config.Dim = {
-- 手动禁用：true = 不论什么模式都禁用其他维度 / manual switch, disables every dimension
    ManualDisable = false,
-- 按模式禁用：模式 id 为键，值为 true 表示该模式禁用其他维度
-- disable non-overworld dimensions in these modes
    DisabledModes = {
        hunger = true,   -- 饥饿游戏 / hunger games
        bedwars = true,  -- 起床战争 / bed wars
    },
-- 旁观者（观察者）本机视图：只改自己的画面，不写共享状态
-- 前后循环键只在"已生成且可用"的维度之间走 / walk generated dimensions
    ObserverKeyPrev = "alt+[",
    ObserverKeyNext = "alt+]",
-- 切换面板开关（仅旁观者）/ panel toggle, observers only
    ObserverKeyPanel = "alt+o",
-- 面板总闸：false = 旁观者只能用快捷键切 / master switch for the panel
    ObserverPanel = true,
}
return Grid.config.Dim
