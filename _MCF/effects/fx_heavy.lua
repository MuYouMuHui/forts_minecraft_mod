-- 重击特效：单帧 X 形冲击，贴图已用最近邻放大到 128x128
-- 由 _MCF_actors/scripts/player/combat_fx.lua 在命中点上方生成
local FX_NAME = "mcf_fx_heavy"
LifeSpan = 0.30
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = {
                    {
                        texture = path .. "/effects/media/particles/heavy.png",
                        duration = 0.30,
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
        Additive = true,
        TimeToLive = LifeSpan,
        Angle = 0,
        InitialSize = 2.6,   -- ≈ 0.98 格（InitialSize × 48）
        ExpansionRate = 1.4,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 200, 140, 255 },
        Colour2 = { 255, 110, 40, 0 },
        KillParticleOnEffectCancel = true,
    },
}
