-- 手持附魔金苹果(配件组件):静态首帧
-- 帧贴图 effects/media/enchanted_golden_apple_0.png(64 画布)
-- 背包图标(db/sprites.lua)也指向同一份文件;food 类持握,不镜像
-- 尺寸沿用 part_common.lua 口径:InitialSize = cells × 128 / (canvas × 0.375)
local FX_NAME = "mcf-actor-tool-enchanted_golden_apple"
local FRAME_COUNT = 1
local FRAME_DURATION = 0.2
local PART_Z = -0.54          -- 与原 MCF_Effect(..., -0.54) 同值
local frames = {}
for i = 0, FRAME_COUNT - 1 do
    frames[#frames + 1] = {
        texture = path .. "/effects/media/enchanted_golden_apple_" .. tostring(i) .. ".png",
    }
end
frames.duration = FRAME_DURATION
frames.mipmap = true
frames.blendColour = false
frames.blendCoordinates = false
LifeSpan = 3600  -- 循环动画;寿命由附件系统管理
Sprites = {
    {
        Name = FX_NAME,
        States = {
            Normal = {
                Frames = frames,
                NextState = "Normal",  -- 手持期间循环播放
            },
        },
    },
}
Effects = {
    {
        Type = "sprite",
        TimeToTrigger = 0,
        LocalPosition = { x = 0, y = 0, z = PART_Z - 1000 },  -- part_common:z 统一减 1000
        LocalVelocity = { x = 0, y = 0, z = 0 },
        Acceleration = { x = 0, y = 0, z = 0 },
        Drag = 0,
        Sprite = FX_NAME,
        Additive = false,
        TimeToLive = 10000,
        Angle = 0,
        InitialSize = (0.48 * 128) / (64 * 0.375),  -- 0.48 格(HoldLengthFood)
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}
