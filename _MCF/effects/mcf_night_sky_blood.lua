-- 血月红色夜空叠层：复用 night_sky.png 的白色底，乘血红；画在天空底色(-900)之前、星星(-950)之后
local FX_NAME = "mcf_night_sky_blood"
local frames = {
    { texture = path .. "/ui/night_sky.png", duration = 1.0, colour = { 0.721569, 0.070588, 0.070588, 1.0 } },
}
frames.duration = 1.0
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
        LocalPosition = { x = 0, y = 0, z = -901 },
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
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}