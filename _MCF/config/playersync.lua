-- 一（续）、玩家数据跨对局同步（Settings.PlayerSync）
-- data.mcfPlayers 是玩家实体的唯一权威表：
-- 背包 slots / 工具栏 hotbar / 位置 x,y,facing / 血量 vitals.hp /
-- 护甲 vitals.armor / 饱食度 vitals.hunger / 手持索引 hotbarIndex /
-- 绝对 teamId absTeamId。玩家退出对局时不回收这张表，
-- 重进 / 中途加入由 Update 第一次调用逐个重建（见 player/state.lua）。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.PlayerSync = MCFActors.Settings.PlayerSync or {}
do
    local Y = MCFActors.Settings.PlayerSync
-- 绝对 teamId 号段步长：第 n 个客户端只在自己那一段
-- [n*stride+1 .. n*stride+stride-1] 里分配。
    Y.absTeamIdStride = 1000
-- 位置 / 动作 / 手持 / 快捷栏索引落盘间隔（物理帧，25 帧 = 1 秒）
    Y.saveFrames = 10
-- Ctrl+B 是否广播身份消息（所有端都会在日志里看到同一条）
    Y.broadcastMessage = true
-- 每局最多从 data 里恢复的本机人物数（防御值，正常一局一人）
    Y.restoreLimit = 8
end
-- 一（续）、死亡掉落物的"小型喷泉"散布（Settings.DeathDrop）
-- 玩家死亡后的掉落物要像小喷泉一样散开 ——
-- 以"正上方"为中心的一个扇形，力度随机。
-- FanDeg 扇形半角（度）：向上方向左右各偏这么多（70 ≈ 总张角 140°）。
-- MinSpeed 抛出初速度下限（像素/秒）。
-- MaxSpeed 抛出初速度上限（像素/秒）。
-- 用户觉得力度太小，**整体 ×10**（60/130 → 600/1300）。
-- ChestSpeedScale 箱子被破坏时物品的喷洒力度倍率（相对本表速度）。
-- 默认 0.5 = "和死亡掉落一样的效果，力度砍一半"。
-- PickupDelayFrames 落地后多少物理帧才能被捡起（沿用旧值 3）。
-- Drag 空气阻力（沿用旧值 0.94）。
-- ★ 联机是锁步仿真：这里**不能用 math.random**（引擎禁止非特效脚本调用，
-- 而且各端随机数不同会导致位置不一致）。散布角度 / 力度用
-- (玩家 id, 死亡帧, 掉落序号, 源槽位) 的确定性哈希算出来，各端完全一致。
MCFActors.Settings.DeathDrop = MCFActors.Settings.DeathDrop or {}
do
    local D = MCFActors.Settings.DeathDrop
    D.FanDeg = 70
    D.MinSpeed = 600           -- ×10（原 60）
    D.MaxSpeed = 1300          -- ×10（原 130）
    D.PickupDelayFrames = 3
    D.Drag = 0.94
    -- 箱子被破坏时，里面的物品喷洒力度的倍率（相对上面的 MinSpeed / MaxSpeed）。
    -- 0.5 = "和玩家死亡掉落一样的效果，力度砍一半"。
    D.ChestSpeedScale = 0.5
end
