-- 点燃中的 TNT：方块贴图与白闪交替，**每 1 秒短闪一次**
-- 白色一闪即回，不是“白 1 秒 / 正常 1 秒”对半分
-- 由 scripts/explosion.lua 在点燃位置生成（射弹系统不可用时的兜底路径，
-- 正常路径走 proj_tnt_primed.lua 跟随物理实体）；引信结束由调用方 CancelEffect
local FX_NAME = "mcf_fx_tnt_blink"
local FRAME_DURATION = 0.1
local FLASH_EVERY = 10  -- 每 10 帧（1 秒）的第 0 帧白闪，其余 9 帧是正常贴图
local TOTAL = 300       -- 30s = 引信上限；实际引信到点时由调用方 CancelEffect
local frames = {}
for i = 0, TOTAL - 1 do
    if i % FLASH_EVERY == 0 then
        frames[#frames + 1] = { texture = path .. "/effects/media/fx_tnt_flash.png" }
    else
        frames[#frames + 1] = { texture = path .. "/effects/media/proj_tnt.png" }
    end
end
frames.duration = FRAME_DURATION
frames.blendColour = false
frames.blendCoordinates = false
frames.mipmap = false
LifeSpan = TOTAL * FRAME_DURATION + 0.05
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
        Additive = false,
        TimeToLive = LifeSpan,
        Angle = 0,
        InitialSize = 2.667,   -- 1 格（InitialSize × 48 = 128 世界单位）
        ExpansionRate = 0,
        AngularVelocity = 0,
        RandomAngularVelocityMagnitude = 0,
        Colour1 = { 255, 255, 255, 255 },
        Colour2 = { 255, 255, 255, 255 },
        KillParticleOnEffectCancel = true,
    },
}
