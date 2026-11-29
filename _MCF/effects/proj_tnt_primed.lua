-- 点燃中的 TNT（射弹跟随特效）：本体贴图与白闪交替，**每 1 秒短闪一次**
-- 白色一闪即回，贴齐 MC 的点燃闪烁。
-- 与 fx_tnt_blink.lua（原地闪烁兜底）不同：本特效挂在 tnt_primed 射弹上，
-- 由射弹绘制层（05_draw MoveEffect）每帧跟随物理位置 —— 点燃后小跳 / 下落
-- 时闪烁跟着走，销毁时由射弹系统一并回收。
-- 帧表一次铺满 30s（config 引信上限），不依赖引擎的帧循环。
local FX_NAME = "mcf_fx_tnt_primed"
local FRAME_DURATION = 0.1
local FLASH_EVERY = 10  -- 每 10 帧（1 秒）的第 0 帧白闪，其余 9 帧是正常贴图
local TOTAL = 300       -- 30s = 引信上限（config/explosion.lua 的 Fuse 钳制 0.1..30）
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
