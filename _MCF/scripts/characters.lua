-- _MCF_players / characters.lua —— 人物 / 皮肤配置（唯一入口）
MCFActors = MCFActors or {}
local MOD_PATH = MCF_SID.ModPath
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Models = MCFActors.Settings.Models or {}
-- 皮肤面板里的顺序；第一个注册的会成为默认皮肤
MCFActors.Settings.ModelOrder = { "steve" }
-- 渲染层深总表（★ 动画器重写的唯一层深来源）
-- -0.2……），同 z 只能靠"创建顺序"裁决；联机时引擎会重建粒子特效，重建后
-- 创建顺序漂移 => 层序时对时错（护甲盖手臂 / Z 值遮罩乱跳）。
-- 现在所有槽位全序、互不相等，PlacePart 每帧显式把 z 传给引擎，
-- 完全不再依赖创建顺序。后 -> 前排列；数值越小（越负）= 越靠近镜头。
-- 改这里的值必须同步改 effects/ 下对应特效文件里 MCF_Effect 的 z（两处一致）。
MCFActors.Settings.LayerZ = {
    armL = -0.10,        -- 后侧手臂（最后）
    armorArmL = -0.12,   -- 胸甲-后臂袖套
    armbandL = -0.14,    -- 臂章-后臂（袖套外面，队色）
    head = -0.26,        -- 头（含镜像头，同值）
    legL = -0.30,        -- 后侧腿
    leggingL = -0.32,    -- 护腿-后
    bootL = -0.34,       -- 靴子-后
    legR = -0.36,        -- 前侧腿
    leggingR = -0.38,    -- 护腿-前
    bootR = -0.40,       -- 靴子-前
    body = -0.44,        -- 躯干
    chest = -0.46,       -- 胸甲-躯干
    helmet = -0.50,
    hold = -0.54,        -- 手持工具/武器/食物/弓/盾（tool_*.lua 统一值）
    armR = -0.60,        -- 前侧手臂
    armorArmR = -0.62,
    armbandR = -0.64,    -- 臂章-前臂（最外层，穿甲也可见）
}
-- Steve（Minecraft 风格，侧身 2D）
MCFActors.Settings.Models.steve = {
    id = "steve",
    name = "Steve",
-- 模组根路径与特效目录（基本不用改）
    path = MOD_PATH,
    effectsDir = "effects",
-- 特效文件：部件名 -> effects 目录下的文件名
    effect = {
        legL = "actor_legL.lua",
        legR = "actor_legR.lua",
        body = "actor_body.lua",
        armL = "actor_armL.lua",
        armR = "actor_armR.lua",
        head = "actor_head.lua",
    },
-- 面朝左时用的镜像特效（只有头需要；特效不支持负宽度，只能换贴图）
-- 不想镜像：把 head 的 mirrorEffect 删掉，并把 Settings.headMirror 设 false
    mirrorEffect = {
        head = "actor_head_flip.lua",
    },
-- 受伤泛红：受击后短时替换成这几份"同贴图 + 泛色"的特效（apply 逻辑见 rig/actor）
-- 只写与 effect 同名的部件，缺项就沿用原色贴图
    hurtEffect = {
        legL = "actor_hurt_legL.lua",
        legR = "actor_hurt_legR.lua",
        body = "actor_hurt_body.lua",
        armL = "actor_hurt_armL.lua",
        armR = "actor_hurt_armR.lua",
        head = "actor_hurt_head.lua",
    },
    hurtMirrorEffect = {
        head = "actor_hurt_head_flip.lua",
    },
    height = 1.9,
-- 部件贴图画布高度（像素）。部件 PNG 都是 128 高，一般别动。
    canvasPx = 128,
-- 皮肤面板预览头像（只写文件名；目录由调用方拼：面板用 ui/skin64/ 的 64x64 版）
    preview = "steve_preview.png",
    parts = {
-- z 字段 = 生成层深（相对差值，PlacePart 会统一减 1000 再传给引擎）。
-- 单人时引擎按特效文件里的 LocalPosition.z 排序也能得到同样的层级；
-- 但联机时那条路径带不上特效文件的 z，全部特效会退化成同层、
-- 只按创建顺序叠放 —— 护甲遮罩（最后创建）就会盖住手臂。
-- 所以这里必须显式给 z，PlacePart 每帧都把它传给 Rig.Spawn / Rig.Follow。
-- 数值必须与 effects/actor_*.lua 里 MCF_Effect 的 z 一致（两处同步改）；
-- drawOrder 仍保留：同 z 时（如 legL/legR）创建顺序仍是裁决依据。
-- 后侧腿
-- 挂在躯干的胯部（ref="pivot"），躯干下沉时腿跟着沉，脚不会插进地里。
        legL = {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = 0 },
            up = false,  -- 往下长
            swing = 1,  -- 正角度朝 facing 摆（迈腿）
            len = 0.675,  -- 腿长（格）= 胯高，脚底正好落在 0
            w = 0.225,  -- 腿宽（格），仅文档/校验
            texW = 43,
            z = -0.30,  -- LayerZ.legL（与 effects/actor_legL.lua 一致，改一处要同步另一处）
        },
-- 前侧腿
        legR = {
            parent = "body",
            attach = { ref = "pivot", along = 0, lateral = 0 },
            up = false,
            swing = 1,
            len = 0.675,
            w = 0.225,
            texW = 43,
            z = -0.36,  -- LayerZ.legR（与 effects/actor_legR.lua 一致）
        },
        body = {
            parent = nil,  -- 根部件
            pivot = { x = 0, y = 0.675 },  -- 胯部高度 = 腿长；改腿长这里要跟
            up = true,  -- 从胯往上长（顶端 = 肩膀/脖子）
            swing = -1,  -- 躯干/头前倾用负号
            len = 0.775,  -- 0.675 + 0.1 脖子缝
            w = 0.225,
            texW = 43,
            z = -0.44,  -- LayerZ.body（与 effects/actor_body.lua 一致）
        },
        armL = {
            parent = "body",
            attach = { ref = "top", along = 0, lateral = 0 },
            up = false,
            swing = 1,
            len = 0.675,
            w = 0.148,  -- 手臂比躯干窄
            texW = 28,
            z = -0.10,  -- LayerZ.armL（与 effects/actor_armL.lua 一致）
        },
-- 前侧手臂
-- 和 armL 一样；想错开就加大 lateral
        armR = {
            parent = "body",
            attach = { ref = "top", along = 0, lateral = 0 },
            up = false,
            swing = 1,
            len = 0.675,
            w = 0.148,
            texW = 28,
            z = -0.60,  -- LayerZ.armR（与 effects/actor_armR.lua 一致）
        },
-- 头（挂在躯干顶端 = 脖子）
        head = {
            parent = "body",
            attach = { ref = "top", along = 0, lateral = 0 },
            up = true,  -- 往上长
            swing = -1,  -- 随躯干前倾，用负号
            len = 0.45,  -- 头大小（格）；改它要从 body/leg 让出同样的量
            w = 0.45,
            texW = 128,
            z = -0.26,  -- 与 effects/actor_head.lua / actor_head_flip.lua 一致
        },
    },
-- 正向运动学求解顺序：父部件必须排在子部件前面，不要乱动
    order = { "body", "legL", "legR", "armL", "armR", "head" },
-- 绘制/生成顺序（★ 层级首先由上面各部件的 z 决定（联机必需）；
-- 同 z 时按这里的创建先后裁决：数组越靠后 -> 后创建 -> 画在越上层。
-- 注意 z 顺序与这张表要保持一致：越靠后 z 应越小（越靠前）。）
    drawOrder = { "armL", "legL", "legR", "body", "armR", "head" },
-- 运行时遍历的部件名数组
    partNames = { "body", "legL", "legR", "armL", "armR", "head" },
}
-- 村民模型不在这里静态登记：衣服样式 × 职业的组合共 117 种，
-- 全部预注册既浪费启动时间又要手写上百条配置。
-- 唯一来源是 scripts/mobs/villager_skin.lua 的 MCFVillagerSkin.Ensure(style, work)：
-- 它按需装配一份 Skin def（基础头 + 衣服层 + 职业叠加层）并缓存，返回 skin id。
-- 玩家皮肤（原 _MCF_skins 皮肤包，已并入）：特效文件必须在 effects/ 根
-- （引擎只预加载根目录特效，子目录运行时加载会报 unknown effect），
-- 特效命名 actor_<id>_*.lua 与 steve 区分；部件贴图在 effects/skins/，
-- 由 effects/part_common_skins.lua 拼路径；头像在 ui/skin64/。
-- 骨架复用 steve 的 parts，部件 z 见上方 LayerZ 总表。
-- 新增皮肤：到 config/skins.lua 清单里加一行，并补齐 effects/ 的 14 件特效。
local Models = MCFActors.Settings.Models
local ModelOrder = MCFActors.Settings.ModelOrder
for _, skin in ipairs(MCF_SKINS or {}) do
    local id = tostring(skin.id)
    if id ~= "" and id ~= "steve" and Models[id] == nil then
        Models[id] = {
            id = id,
            name = skin.name or id,
            path = MOD_PATH,
            effectsDir = "effects",
            effect = {
                legL = "actor_" .. id .. "_legL.lua",
                legR = "actor_" .. id .. "_legR.lua",
                body = "actor_" .. id .. "_body.lua",
                armL = "actor_" .. id .. "_armL.lua",
                armR = "actor_" .. id .. "_armR.lua",
                head = "actor_" .. id .. "_head.lua",
            },
            mirrorEffect = {
                head = "actor_" .. id .. "_head_flip.lua",
            },
            hurtEffect = {
                legL = "actor_" .. id .. "_hurt_legL.lua",
                legR = "actor_" .. id .. "_hurt_legR.lua",
                body = "actor_" .. id .. "_hurt_body.lua",
                armL = "actor_" .. id .. "_hurt_armL.lua",
                armR = "actor_" .. id .. "_hurt_armR.lua",
                head = "actor_" .. id .. "_hurt_head.lua",
            },
            hurtMirrorEffect = {
                head = "actor_" .. id .. "_hurt_head_flip.lua",
            },
            height = 1.9,
            canvasPx = 128,
            preview = id .. "_preview.png",
            parts = Models.steve.parts,
            order = Models.steve.order,
            drawOrder = Models.steve.drawOrder,
            partNames = Models.steve.partNames,
        }
        table.insert(ModelOrder, id)
    end
end
return MCFActors.Settings
