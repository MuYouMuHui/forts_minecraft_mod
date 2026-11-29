-- 飞行中的风弹(射弹绘制用):30 帧循环动画
-- 帧贴图 effects/media/wind_charge/frame_001 .. _030.png(128x128)
-- 尺寸沿用 part_common.lua 口径:InitialSize = cells × 128 / (canvas × 0.375)
local FX_NAME = "mcf-ranged-proj-wind-charge"
local FRAME_COUNT = 30
local FRAME_DURATION = 0.04   -- 源 50fps 每 2 帧取 1,循环时长与 60 帧版一致
local PART_Z = -0.45          -- 与 part_common 的 MCF_Effect(..., -0.45) 同值
local frames = {}
for i = 1, FRAME_COUNT do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/wind_charge/frame_" .. string.format("%03d", i) .. ".png",
    }
end
frames.duration = FRAME_DURATION
frames.mipmap = true
frames.blendColour = false
frames.blendCoordinates = false
LifeSpan = 3600  -- 特效本体寿命(秒级);循环动画,销毁由 ranged 绘制层管理
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = frames,
                NextState = "Normal",  -- 射弹是持续飞行的实体,动画循环播放
            },
        },
    },
}
Effects = {
    {
        Type = "sprite",
        TimeToTrigger = 0,
        LocalPosition = { x = 0, y = 0, z = PART_Z - 1000 },  -- part_common:z 统一减 1000(地形层之上)
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = false,
        TimeToLive = 10000,
        Angle = 0,
        InitialSize = (1.2 * 128) / (128 * 0.375),  -- 1.2 格宽(需求:0.8 太小,×1.5)
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}
