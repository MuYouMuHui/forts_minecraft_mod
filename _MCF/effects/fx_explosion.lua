-- 爆炸特效：16 帧爆炸云（MC particle/explosion_0..15），加色混合
-- 由 scripts/explosion.lua 在爆心生成；帧图已用最近邻 4 倍放大到 128x128
local FX_NAME = "mcf_fx_explosion"
local FRAME_DURATION = 0.045
local FRAME_COUNT = 16
local frames = {}
for i = 0, FRAME_COUNT - 1 do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/particles/explosion_"
            .. tostring(i) .. ".png",
    }
end
frames.duration = FRAME_DURATION
frames.blendColour = false
frames.blendCoordinates = false
frames.mipmap = false
LifeSpan = FRAME_COUNT * FRAME_DURATION + 0.05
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
        InitialSize = 14.0,   -- ≈ 5.25 格（InitialSize × 48）满功率 TNT 的火球观感
        ExpansionRate = 2.0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 230, 170, 255 },
        Colour2 = { 255, 120, 30, 0 },
        KillParticleOnEffectCancel = true,
    },
}
