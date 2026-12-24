-- 血月红日光晕特效（径向红色泛光 blood_glow.png，中档，加法混合）（由 gen_night_celestial.py 按 config/night.lua 烘焙）
local FX_NAME = "mcf_night_bloodglow_m"
local frames = {
    { texture = path .. "/ui/blood_glow.png" },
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
            },
        },
    },
}
Effects = {
    {
        Type = "sprite",
        TimeToTrigger = 0,
        LocalPosition = { x = 0, y = 0, z = -958 },
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = true,
        TimeToLive = 86400,
        Angle = 0,
        InitialSize = 27.733334,
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}