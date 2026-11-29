-- 长矛戳刺特效：8 帧水平前伸的枪尖光效，贴图已用最近邻放大到 128x128
-- 由 _MCF/scripts/player/combat_fx.lua 通过 SpawnEffectEx 沿水平朝向播放
local FX_NAME = "mcf_fx_spear_thrust"
local FRAME_DURATION = 0.030
local FRAME_COUNT = 8
local frames = {}
for i = 0, FRAME_COUNT - 1 do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/particles/spear_thrust_" .. tostring(i) .. ".png",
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
        InitialSize = 2.8,   -- ≈ 1 格（InitialSize × 48）
        ExpansionRate = 0.6,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 245, 215, 255 },
        Colour2 = { 255, 170, 70, 0 },
        KillParticleOnEffectCancel = true,
    },
}
