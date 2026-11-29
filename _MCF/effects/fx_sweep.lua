-- 横扫之刃特效：8 帧弧形斩击，贴图已用最近邻放大到 128x128
-- 由 _MCF_actors/scripts/player/combat_fx.lua 通过 SpawnEffectEx 播放在攻击方向
local FX_NAME = "mcf_fx_sweep"
local FRAME_DURATION = 0.035
local FRAME_COUNT = 8
local frames = {}
for i = 0, FRAME_COUNT - 1 do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/particles/sweep_" .. tostring(i) .. ".png",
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
        InitialSize = 4.0,   -- 128px 画布下世界尺寸 = InitialSize × 48 ≈ 1.5 格宽
        ExpansionRate = 0.5,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 190, 225, 255, 255 },
        Colour2 = { 120, 175, 255, 0 },
        KillParticleOnEffectCancel = true,
    },
}
