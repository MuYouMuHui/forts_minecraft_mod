-- config/portalfx.lua —— 站入传送门后的全屏旋转贴图（纯本机表现）
MCF_NETHER_PORTAL_FX = {
    spritePrefix = "MCFN_FX_PORTAL_",
    frames = 32,
-- 每帧显示时间（秒）：32 帧约 2.56 秒一轮
    frameTime = 0.08,
-- 淡入 / 淡出时间（秒）
-- 渐入 4 秒，遮满那一刻就传送：传送总时长 4 秒，动画与计时同一条线
    fadeIn = 4.0,
    fadeOut = 2.0,
-- 全屏透出强度：留一点视野，不至于完全看不见
    alphaMax = 0.9,
-- 每多少秒把贴图旋转 90 度
    rotateEvery = 0.6,
-- 完全淡入后等待多久发起传送（秒）
-- 想在全屏遮满后再多等一会儿就调大这个值（总时长 = fadeIn + teleportDelay）
    teleportDelay = 0.0,
-- 目标维度未就绪时的重试间隔（秒）
    retryEvery = 2.0,
-- 每隔几个显示帧查询一次玩家位置
    queryEvery = 3,
}
return MCF_NETHER_PORTAL_FX