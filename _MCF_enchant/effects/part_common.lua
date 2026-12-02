local PX_WORLD = 0.375  -- 世界单位 / 像素（View.PixelWorldSize）
local CELL_WORLD = 128  -- 世界单位 / 格（Grid.config.CellSize）
local CANVAS_PX = 128  -- 叠层画布高度（像素）
LifeSpan = 0
Sprites = {}
Effects = {}
-- 当前模组根目录：引擎加载特效时注入的 path，统一反斜杠并去掉结尾分隔符
local function GlintRoot()
    local root = (type(path) == "string" and path ~= "") and path or "."
    root = string.gsub(root, "\\", "/")
    if string.sub(root, -4) == ".lua" then root = string.gsub(root, "/[^/]+$", "") end
    root = string.gsub(root, "/+$", "")
    return root
end
-- 世界模型附魔叠层：30 帧、单帧 0.1667 秒，一圈约 5 秒
-- prefix 对应 effects/media/glint_world 下的 <prefix>_F01.png ... <prefix>_F30.png
-- additive=false 时走普通混合：深紫遮罩压在护甲上（颜色会"加深"而不是只发亮），
-- 护甲用它做出原版的深紫观感；手持工具仍用加法，保持发光不压暗贴图。
-- 帧序列只在表里放一圈，靠 Normal / Loop 两个状态互指无限循环；
-- 寿命取部件级的长寿命，配合外部的 AddToEffectLifeSpan 续期，
-- 不靠预先把帧表重复几十遍来撑时长。
local GLINT_LIFE = 3600
function MCF_GlintEffect(name, prefix, length, z, canvas, frameDuration, additive)
    local count = 30
    local duration = tonumber(frameDuration) or 0.1667
    local root = GlintRoot()  -- 当前特效所在模组根目录，本地 / 工坊编号都按 path 走
    local frames, loopFrames = {}, {}
    local sample = root .. "/effects/media/glint_world/" .. tostring(prefix) .. "_F01.png"
    local logKey = root .. "|" .. tostring(prefix)
    _G.__MCF_GLINT_PATH_LOGGED = _G.__MCF_GLINT_PATH_LOGGED or {}
    if _G.__MCF_GLINT_PATH_LOGGED[logKey] ~= true then
        _G.__MCF_GLINT_PATH_LOGGED[logKey] = true
        local text = "[MCF.Glint] path=" .. root .. " sample=" .. sample
        if type(Log) == "function" then pcall(Log, text)
        elseif type(LogToFile) == "function" then pcall(LogToFile, text) end
    end
    -- 两个状态各建一份帧表，避免引擎改动状态表时互相影响
    for i = 1, count do
        local texture = root .. "/effects/media/glint_world/" .. tostring(prefix)
            .. string.format("_F%02d.png", i)  -- 只用 path 拼，不写绝对目录
        frames[#frames + 1] = { texture = texture }
        loopFrames[#loopFrames + 1] = { texture = texture }
    end
    frames.duration, frames.mipmap = duration, true
    loopFrames.duration, loopFrames.mipmap = duration, true
    LifeSpan = GLINT_LIFE + 1
    local cells = tonumber(length) or 0.45
    local canvasPx = tonumber(canvas) or CANVAS_PX
    local initial = (cells * CELL_WORLD) / (canvasPx * PX_WORLD)
    local zz = (tonumber(z) or -0.45) - 1000
    Sprites =
    {
        {
            Name = name,
            States = {
                Normal = { Frames = frames, NextState = "Loop" },
                Loop = { Frames = loopFrames, NextState = "Normal" },
            },
        },
    }
    Effects =
    {
        {
            Type = "sprite",
            TimeToTrigger = 0,
            LocalPosition = { x = 0, y = 0, z = zz },
            LocalVelocity = { x = 0, y = 0, z = 0 },
            Acceleration = { x = 0, y = 0, z = 0 },
            Drag = 0,
            Sprite = name,
            Additive = additive ~= false,
            TimeToLive = GLINT_LIFE,
            Angle = 0,
            InitialSize = initial,
            ExpansionRate = 0,
            AngularVelocity = 0,
            RandomAngularVelocityMagnitude = 0,
            Colour1 = { 255, 255, 255, 255 },
            Colour2 = { 255, 255, 255, 255 },
            KillParticleOnEffectCancel = true,
        },
    }
end