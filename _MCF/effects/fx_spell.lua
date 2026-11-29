-- 暴击特效：8 帧十字/菱形爆闪，贴图已用最近邻放大到 128x128
-- 由 _MCF_actors/scripts/player/combat_fx.lua 在命中点上方生成
local FX_NAME = "mcf_fx_spell"
local FRAME_DURATION = 0.040
local FRAME_COUNT = 8
local frames = {}
for i = 0, FRAME_COUNT - 1 do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/particles/spell_" .. tostring(i) .. ".png",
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
        InitialSize = 2.4,   -- ≈ 0.9 格（InitialSize × 48）
        ExpansionRate = 1.2,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 150, 235, 255, 255 },
        Colour2 = { 80, 180, 255, 0 },
        KillParticleOnEffectCancel = true,
    },
}
