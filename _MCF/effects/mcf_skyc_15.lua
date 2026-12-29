-- sky colour slot 15 rgb 171 150 183
local FX_NAME = "mcf_skyc_15"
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
        Colour1 = { 171, 150, 183, 255 },
        Colour2 = { 171, 150, 183, 255 },
        KillParticleOnEffectCancel = true,
    },
}
