-- part_common 的皮肤专用版：唯一差异是贴图目录 = effects/skins/（正身用 effects/media/）。
-- 特效文件必须在 effects/ 根（引擎只预加载根目录），所以这份变体也放根目录。
local PX_WORLD = 0.375  -- 世界单位 / 像素（View.PixelWorldSize）
local CELL_WORLD = 128  -- 世界单位 / 格（Grid.config.CellSize）
local CANVAS_PX = 128  -- 本模组部件的画布高度（像素）
LifeSpan = 0
Sprites = {}
Effects = {}
-- 特效声明：name, texture, length(格), z, canvas(可选，默认128), colour(可选，默认纯白)
function MCF_Effect(name, texture, length, z, canvas, colour)
    MCF_Actors_DefinePart {
        name = name,
        texture = texture,
        length = length,
        canvas = canvas,
        z = z,
        colour = colour,
    }
end
-- 颜色参数归一：必须是 4 个 0~255 的数字，非法直接回落到纯白
local function ColourOrWhite(colour)
    if type(colour) ~= "table" then return { 255, 255, 255, 255 } end
    local out = {}
    for i = 1, 4 do
        local v = tonumber(colour[i])
        if v == nil or v ~= v then return { 255, 255, 255, 255 } end
        v = math.floor(v)
        if v < 0 then v = 0 elseif v > 255 then v = 255 end
        out[i] = v
    end
    return out
end
function MCF_Actors_DefinePart(spec)
    local canvas = tonumber(spec.canvas) or CANVAS_PX
    local cells = tonumber(spec.length) or 0.45
    local initial = (cells * CELL_WORLD) / (canvas * PX_WORLD)
    local lifetime = tonumber(spec.lifeSpan) or 3600
    LifeSpan = lifetime + 1
-- 每次新建一份颜色表：Colour1 / Colour2 不能共享同一张表，否则引擎改一处会连累另一处
    local tint = ColourOrWhite(spec.colour)
-- 强制在地形上方
    spec.z = spec.z - 1000
    Sprites =
    {
        {
            Name = spec.name,
            States =
            {
                Normal =
                {
                    Frames =
                    {
                        { texture = path .. "/effects/skins/" .. tostring(spec.texture or (tostring(file) .. ".png")) },
                        mipmap = true,
                    },
                },
            },
        },
    }
    Effects =
    {
        {
            Type = "sprite",
            TimeToTrigger = 0,
            LocalPosition = { x = 0, y = 0, z = tonumber(spec.z) or -0.45 },
            LocalVelocity = { x = 0, y = 0, z = tonumber(spec.z) or -0.45 },
            Acceleration = { x = 0, y = 0, z = tonumber(spec.z) or -0.45 },
            Drag = 0,
            Sprite = spec.name or "mcf-actor-part",
            Additive = spec.additive == true,
            TimeToLive = lifetime,
            Angle = 0,
            InitialSize = initial,
            ExpansionRate = 0,
            AngularVelocity = 0,
            RandomAngularVelocityMagnitude = 0,
            Colour1 = { tint[1], tint[2], tint[3], tint[4] },
            Colour2 = { tint[1], tint[2], tint[3], tint[4] },
            KillParticleOnEffectCancel = true,
        },
    }
end
