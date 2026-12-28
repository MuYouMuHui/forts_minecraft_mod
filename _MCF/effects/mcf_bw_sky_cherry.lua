-- 起床战争主题 cherry 的固定天空底色（固定色 200,216,255，由 gen_bedwars_theme_sky.py 按 config/bedwars_themes.lua 烘焙）
local FX_NAME = "mcf_bw_sky_cherry"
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
        Colour1 = { 200, 216, 255, 255 },
        Colour2 = { 200, 216, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}
