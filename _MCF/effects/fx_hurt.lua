-- 玩家受伤特效：单帧红色伤害块，贴图已用最近邻放大到 128x128
-- 由 _MCF_actors/scripts/player/combat_fx.lua 在受伤者胸口生成
local FX_NAME = "mcf_fx_hurt"
LifeSpan = 3
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = {
                    {
                        texture = path .. "/effects/media/particles/hurt.png",
                        duration = 0.28,
                    },
                    mipmap = false,
                },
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
        Additive = false,
        TimeToLive = LifeSpan,
        Angle = 0,
        InitialSize = 1.1,   -- ≈ 0.67 格（InitialSize × 48）
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 120, 120, 255 },
        Colour2 = { 255, 40, 40, 0 },
        KillParticleOnEffectCancel = true,
    },
}
