-- 毒圈条纹墙：饥饿游戏的左右两侧收缩墙。
-- 贴图是白底斜条纹（effects/media/particles/zone_stripes.png），
-- 这里用 Colour1 把它染成淡蓝色；实际位置由 Grid.Hunger 每帧
-- 用 SetEffectPosition 跟着收缩边界移动。
local FX_NAME = "mcf_zone_stripes"
local TEXTURE = path .. "/effects/media/particles/zone_stripes.png"
local frames = {
    { texture = TEXTURE },
}
frames.duration = 1
frames.blendColour = false
frames.blendCoordinates = false
frames.mipmap = false
-- 整局常驻：饥饿游戏一局最长 5 分钟，3600 秒足够覆盖加载 / 重开
LifeSpan = 3600
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = frames,
            },
        },
    },
}
Effects = {
    {
        Type = "sprite",
        TimeToTrigger = 0,
        LocalPosition = { x = 0, y = 0, z = -1000.45 },
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = true,
        TimeToLive = LifeSpan,
        Angle = 0,
        InitialSize = 5.4,   -- ≈ 2 格（InitialSize × 48 = 259），上下两块拼成一整面墙
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        -- 贴图本身已经染成淡蓝色，这里只控制透明度（再乘一次色会变深）
        Colour1 = { 255, 255, 255, 235 },
        Colour2 = { 255, 255, 255, 235 },
        KillParticleOnEffectCancel = true,
    },
}
