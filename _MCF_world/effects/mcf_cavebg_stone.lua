-- 矿洞岩石背景精灵：石头层压暗贴图，每格 1 个（cavebg.lua 按格生成 / 挪位置复用）
local FX_NAME = "mcf_cavebg_stone"
local frames = {
    { texture = path .. "/ui/block/cave_bg_stone.png" },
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
        LocalPosition = { x = 0, y = 0, z = -980 },
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = false,
        TimeToLive = 86400,
        Angle = 0,
        InitialSize = 2.666667,
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}
