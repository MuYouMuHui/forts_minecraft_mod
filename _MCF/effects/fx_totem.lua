-- 不死图腾复活特效：8 帧金色爆闪，粒子贴图复用 spells 序列
-- 由 scripts/player/vitals/10_totem.lua 在人物胸口生成
local FX_NAME = "mcf_fx_totem"
local FRAME_DURATION = 0.055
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
        InitialSize = 3.0,   -- ≈ 1.1 格（InitialSize × 48）
        ExpansionRate = 1.5,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 235, 140, 255 },
        Colour2 = { 120, 255, 170, 0 },
        KillParticleOnEffectCancel = true,
    },
}
