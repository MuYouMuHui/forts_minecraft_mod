-- 一、操控 / 按键 / 镜头 / 头部
-- 这些值由 script.lua 合并进 Config 表（操控/镜头/头部全部从那里读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
do
    local S = MCFActors.Settings
-- 基础
-- 拾取半径（格）：只捡脚边一小圈；1 格 = 128 世界单位
    S.pickupRadius = 2
-- WASD 操控（只控制"当前被操控的那个人物"，本地表现，不进 data 同步）
-- 移动速度（格/秒）
    S.walkSpeed = 2
    S.runSpeed = 4
-- 重力加速度（格/秒²）
    S.gravity = 40  -- 25*3.92
-- 起跳初速度（格/秒）；跳高 h = v²/(2g)
    S.jumpSpeed = 15
-- 液体（水/岩浆）物理：
-- 下沉速度（格/秒）：液体里重力被浮力抵消，稳定后以这个速度缓慢下沉
    -- 水里什么都不按时缓慢下沉（格/秒）；1.2 明显慢于行走，是"缓缓沉底"的手感
S.liquidSinkSpeed = 1.2
-- 按 S 时的下潜速度（格/秒）
    S.liquidSinkFast = 3.5
-- 液体里按住 W / 空格 的上浮速度（格/秒）
    S.liquidRiseSpeed = 2.4
-- 梯子：身体盒压在 ladder 格上时，按住跳跃键上爬 / 按住蹲键下滑的速度（格/秒）
    S.ladderClimbUpSpeed = 2.4
    S.ladderClimbDownSpeed = 3.2
-- 液体里水平移动速度倍率
    S.liquidMoveScale = 0.5
-- 空格也当跳跃键用（液体里是上浮键）
    S.keyJumpAlt = "space"
-- [Codex 2026-11-20] 默认按住 Shift / Ctrl 奔跑，模式切换键保持不变。
    S.sprintMode = "hold"
-- 奔跑惯性的时间常数（秒）：目标速度按这些 τ 指数逼近，0 = 退回瞬时变速
-- 加速：起步用；转向：反向时先刹到 0 再加速；滑行：松手后靠它停住。
-- τ 越大越"滑"：松手后的滑行距离 ≈ 跑速 × 滑行 τ，即 0.08 时约 0.3 格。
    S.sprintAccelTau = 0.05
    S.sprintTurnTau = 0.10
    S.sprintCoastTau = 0.08
-- 碰撞盒：半宽、高度（格）。人的实际高度 ≈ 1.9 格。
    S.bodyHalfWidth = 0.2
-- 出生点分区（按地图 X 轴的百分比）
-- 投票结束、地形铺好后，双方玩家分别在自己的区间里随机取一个 X 出生：
-- 1 队 -> [Team1MinSpawnX, Team1MaxSpawnX]
-- 2 队 -> [Team2MinSpawnX, Team2MaxSpawnX]
-- 想让两队换个区域 / 换个宽度，改这四个数就行（单位 %，0~100）。
    S.SpawnZone = {
        Team1MinSpawnX = 10,
        Team1MaxSpawnX = 30,
        Team2MinSpawnX = 70,
        Team2MaxSpawnX = 90,
    }
end
