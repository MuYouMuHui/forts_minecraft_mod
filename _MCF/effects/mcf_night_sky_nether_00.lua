-- 下界固定天空底色（固定色 92,20,16，由 gen_night_sky_effects.py 按 config/night.lua 烘焙）
local FX_NAME = "mcf_night_sky_nether_00"
local frames = {
    { texture = path .. "/ui/night_sky.png" },
}
frames.duration = 1
frames.blendColour = false
frames.blendCoordinates = false
frames.mipmap = false
LifeSpan = 86405
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = frames,
                NextState = "Normal",
            },
        },
    },
}
Effects = {
    {
        Type = "sprite",
        TimeToTrigger = 0,
        LocalPosition = { x = 0, y = 0, z = -900 },
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = false,
        TimeToLive = 86400,
        Angle = 0,
        InitialSize = 1024.000000,
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 92, 20, 16, 255 },
        Colour2 = { 92, 20, 16, 255 },
        KillParticleOnEffectCancel = true,
    },
}
