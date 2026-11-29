-- scripts/mobs/villager_skin.lua —— 村民合成皮肤：基础层 + 衣服样式 + 职业叠加
-- 三段各自独立，按 (style, work) 组合惰性注册成一份 Skin 模型并按 id 缓存，
-- 所以 9 种衣服 × 13 种职业不需要预先铺 117 份配置。
MCFVillagerSkin = MCFVillagerSkin or {}
local S = MCFVillagerSkin

local MOD_PATH = MCF_SID.ModPath
local EFFECTS_DIR = "effects"
local HEIGHT = 1.904
local cache = {}
local failed = {}

-- 诊断日志：村民皮肤装配出问题时写 log.txt（Log 里不允许中文，走 LogToFile）
function S.Diag(text)
    local msg = "[MCF.VillagerSkin] " .. tostring(text)
    if type(LogToFile) == "function" then
        pcall(LogToFile, msg)
    elseif type(Log) == "function" then
        pcall(Log, msg)
    end
end

-- 部件几何：与 rig 的骨长口径一一对应（腿 0.672 + 躯干 0.672 + 头 0.56）
-- 层深：z 越小越靠前。手臂要在身体之上，取值与玩家原型一致
-- （躯干 -1.22+0.88 的间距 0.34），只建前侧手臂，后臂在侧视角必然被躯干挡住。
local ARM_FINAL_R = -1.22
local ARM_FINAL_TOP_R = -1.23
-- 部件贴图像素对应的世界长度：texH 像素铺 len 格高
local function PxOf(entry)
    local h = tonumber(entry.texH) or 240
    if h <= 0 then h = 240 end
    return (tonumber(entry.len) or 0.56) / h
end
-- 像素级微调（按各自贴图的像素计，与贴图分辨率线性对应）
local NOSE_DOWN_PX = 10   -- 鼻子沿头轴向下
local NOSE_OUT_PX = 10    -- 鼻子朝脸外
-- 矮条状帽（只有帽檐那几行）沿头轴向上的偏移，按职业分别给（单位：格）
local HAT_UP_CELLS = {
    farmer = 0.05,
    fisherman = 0.2,
}
-- 某个职业的帽子偏移量；没列出的职业不做偏移
local function HatUp(work)
    local n = tonumber(HAT_UP_CELLS[tostring(work or "")])
    if n == nil then return 0 end
    return n
end
-- 由"最终层深"反推要传给引擎的 z
local function LayerZ(final, entryZ)
    return final - (tonumber(entryZ) or 0)
end
local function LegPart(z)
    return { parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
        up = false, swing = 1, len = 0.672, w = 0.225, z = z }
end
-- 手臂沿躯干外缘让开一小段：抬臂绕肩旋转时，内缘才不会从躯干上脱离
-- 露出一块背景三角（待机 38~42°、走路 38~50° 都必须贴住）。
local ARM_LATERAL = 0.055
local function ArmPart(z)
    return { parent = "body", attach = { ref = "top", along = 0, lateral = ARM_LATERAL },
        up = false, swing = 1, len = 0.448, w = 0.148, z = z }
end

-- 叠加部件：只有层深不同。
-- ★ poseAs 只让 SolvePose 沿用宿主的**角度**，挂点仍按本件自己的
-- parent / attach 算 —— 所以这里必须传和宿主一模一样的挂点参数
-- （袖子传 "top" + ARM_LATERAL），否则叠加层会挂到别的地方去。
local function Overlay(parent, ref, lateral, len, w, z, poseAs)
    return { parent = parent, attach = { ref = ref, along = 0, lateral = lateral },
        up = false, swing = 1, len = len, w = w, z = z, poseAs = poseAs }
end

local function Parts()
    return type(MCFVillagerParts) == "table" and MCFVillagerParts or nil
end

local function EffectPath(file)
    if type(file) ~= "string" or file == "" then return nil end
    return MOD_PATH .. "/" .. EFFECTS_DIR .. "/" .. file
end

-- 取一层里某个部件的条目；层不存在或缺这件部件都返回 nil（靠"有没有"决定画不画）
local function EntryOf(layer, part)
    if type(layer) ~= "table" then return nil end
    local e = layer[part]
    if type(e) ~= "table" then return nil end
    if EffectPath(e.effect) == nil then return nil end
    return e
end

local function Names(set)
    local out = {}
    for name in pairs(set) do out[#out + 1] = name end
    table.sort(out)
    return out
end

-- 组装一份完整 Skin def。style / work 都可以是 nil：没有衣服层就只剩基础头，
-- 没有职业层就没有叠加。
function S.Build(style, work)
    local P = Parts()
    if P == nil then return nil, "config/villager_parts.lua missing" end
    local base = type(P.Base) == "table" and P.Base or {}
    local styleLayer = (style ~= nil) and P.Styles and P.Styles[style] or nil
    local workLayer = (work ~= nil) and P.Works and P.Works[work] or nil
    if style ~= nil and type(styleLayer) ~= "table" then
        return nil, "unknown style " .. tostring(style)
    end
    if work ~= nil and type(workLayer) ~= "table" then
        return nil, "unknown work " .. tostring(work)
    end

    local parts = {}
    local order, drawOrder = {}, {}

    -- 特效路径直接挂在部件上：rig 读的是 part.effect，不是 def.effect[name]
    -- entryZ 只用于记录条目原本的层深：引擎会把生成 z 与特效文件里的 z 相加，
    -- 所以这里的 def.z 已经扣过它，排序时不能再加一遍。
    local function Add(name, def, eff, flip, entryZ)
        if def == nil then return end
        def.effect = EffectPath(eff)
        def.entryZ = tonumber(entryZ) or 0
        if flip ~= nil then def.mirrorEffect = EffectPath(flip) end
        parts[name] = def
        order[#order + 1] = name
    end

    -- 躯干：衣服样式的 body 是本体；样式没有 body 时用一个纯色兜底会破坏叠加关系，
    -- 所以直接不建躯干（只剩裙摆/头饰也能看成"没穿衣服的村民"，不会崩）
    local bodyE = EntryOf(styleLayer, "body")
    local legE = EntryOf(styleLayer, "leg")
    local armE = EntryOf(styleLayer, "arm")
    local skirtE = EntryOf(styleLayer, "skirt")
    local hatE = EntryOf(styleLayer, "head_outer")
    local headE = type(base.head) == "table" and base.head or nil
    local noseE = type(base.nose) == "table" and base.nose or nil

    if bodyE ~= nil then
        Add("body", { parent = nil, pivot = { x = 0, y = 0.672 }, up = true, swing = -1,
            len = bodyE.len, w = 0.225, z = bodyE.z }, bodyE.effect, bodyE.flip, bodyE.z)
        if legE ~= nil then
            Add("legL", LegPart(-0.30), legE.effect, legE.flip, legE.z)
            Add("legR", LegPart(-0.36), legE.effect, legE.flip, legE.z)
        end
        if armE ~= nil then
            -- 村民只画前侧手臂（armR）：2D 侧视角下后臂永远被躯干挡住，
            -- 多建一只只会和身体互相穿插。层深仍取最终值，抬臂时不被吃掉。
            Add("armR", ArmPart(LayerZ(ARM_FINAL_R, armE.z)), armE.effect, armE.flip, armE.z)
        end
    end
    if headE ~= nil then
        Add("head", { parent = "body", attach = { ref = "top", along = 0, lateral = 0 },
            up = true, swing = -1, len = headE.len, w = 0.45, z = headE.z },
            headE.effect, headE.flip, headE.z)
        if noseE ~= nil then
            -- 鼻子贴着面部外缘：lateral = 脸半宽 + 鼻半宽 - 0.03，内缘压进脸颊，
            -- 任何分辨率下都不留缝。再叠加下面两个像素级的微调。
            local headHalf = (headE.len * 0.5) * 8 / 10   -- 头贴图宽高比 8:10
            local noseHalf = noseE.len * 0.25             -- 鼻贴图宽高比 2:4
            local lateral = headHalf + noseHalf - 0.03 + NOSE_OUT_PX * PxOf(noseE)
            Add("nose", { parent = "head",
                attach = { ref = "pivot", along = 0.37 - NOSE_DOWN_PX * PxOf(noseE), lateral = lateral },
                up = false, swing = -1, len = noseE.len, w = noseE.len * 0.5, z = noseE.z,
                poseAs = "head" }, noseE.effect, nil, noseE.z)
        end
    end
    if skirtE ~= nil then
        -- 裤外层是独立的一件：挂在胯部、不参与腿部动画。
        -- 挂成左右两片会让一条腿变成两条裤腿，走路时两片各自张开。
        Add("skirt", { parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
            up = false, swing = 1, len = skirtE.len, w = 0.225, z = skirtE.z, poseAs = "body" },
            skirtE.effect, skirtE.flip, skirtE.z)
    end
    if hatE ~= nil then
        -- 普通头饰是整头大小的贴图，直接盖在头上；
        -- 农夫 / 渔夫是矮条状裁切（只有帽檐那几行），锚在头的下缘往上长，
        -- 帽檐才会落在额头而不是飘在头顶上方。
        -- 样式层自己就带帽子的那几款（沙漠 / 雪原…）按同一抬升量处理。
        local special = (tonumber(hatE.texH) or 240) < 240
        local ref = special and "pivot" or "top"
        local along = special and (0.18 + HatUp(work)) or 0
        Add("head_outer", { parent = "head", attach = { ref = ref, along = along, lateral = 0 },
            up = special, swing = -1, len = hatE.len, w = 0.45, z = hatE.z },
            hatE.effect, hatE.flip, hatE.z)
    end

    -- 职业层：只画该职业真的提供的部位，全部是叠加层
    local wBody = EntryOf(workLayer, "body")
    local wArm = EntryOf(workLayer, "arm")
    local wSkirt = EntryOf(workLayer, "skirt")
    local wHat = EntryOf(workLayer, "head_outer")
    if bodyE ~= nil then
        if wBody ~= nil then
            Add("body_top", { parent = nil, pivot = { x = 0, y = 0.672 }, up = true, swing = -1,
                len = wBody.len, w = 0.225, z = wBody.z, poseAs = "body" }, wBody.effect, wBody.flip, wBody.z)
        end
        if wArm ~= nil and armE ~= nil then
            -- 袖套跟着手臂走：挂点必须和 ArmPart 完全一致（肩部 + ARM_LATERAL），
            -- 只复制角度会让袖子挂到躯干根部、下垂到腿旁
            Add("armR_top", Overlay("body", "top", ARM_LATERAL, wArm.len, 0.148,
                LayerZ(ARM_FINAL_TOP_R, wArm.z), "armR"), wArm.effect, wArm.flip, wArm.z)
        end
    end
    if wSkirt ~= nil then
        -- 与样式层同一口径：单件裤外层挂在胯部，不跟腿摆
        Add("skirt_top", { parent = "body", attach = { ref = "pivot", along = 0, lateral = 0 },
            up = false, swing = 1, len = wSkirt.len, w = 0.225, z = wSkirt.z, poseAs = "body" },
            wSkirt.effect, wSkirt.flip, wSkirt.z)
    end
    if wHat ~= nil and headE ~= nil then
        -- 与样式层同一口径：矮条状头饰要从头上缘往下让一段再往上长，
        -- along 若留 0，帽檐会从下颌起往上长、压住整张脸
        local special = (tonumber(wHat.texH) or 240) < 240
        local ref = special and "pivot" or "top"
        local along = special and (0.18 + HatUp(work)) or 0
        Add("head_top", { parent = "head", attach = { ref = ref, along = along, lateral = 0 },
            up = special, swing = -1, len = wHat.len, w = 0.45, z = wHat.z, poseAs = "head" },
            wHat.effect, wHat.flip, wHat.z)
    end

    -- 绘制顺序 = 层深从后往前（z 越负越靠前），顺序只裁决同层深
    local zOf = {}
    for name, d in pairs(parts) do zOf[name] = tonumber(d.z) or -0.44 end
    for i = 1, #order do drawOrder[i] = order[i] end
    table.sort(drawOrder, function(a, b)
        if zOf[a] ~= zOf[b] then return zOf[a] > zOf[b] end
        return a < b
    end)

    local id = "villager"
    if style ~= nil then id = id .. "_" .. style end
    if work ~= nil then id = id .. "_" .. tostring(work) end
    return {
        id = id,
        name = id,
        path = MOD_PATH,
        effectsDir = EFFECTS_DIR,
        height = HEIGHT,
        canvasPx = 128,
        panelHidden = true,
        parts = parts,
        order = order,
        drawOrder = drawOrder,
        partNames = order,
    }
end

-- 惰性注册 + 缓存；同一个 (style, work) 只装配一次
-- 失败时返回 nil + 原因：调用方按 def.skin 保底，且**不要**缓存这个失败
function S.Ensure(style, work)
    local P = Parts()
    if P == nil then
        -- 部件表没载入是配置装载问题，不是本例的个别失败：响亮报一次
        if not failed.__noTable then
            failed.__noTable = true
            S.Diag("config/villager_parts.lua 未载入，村民皮肤将全部回落到默认模型")
        end
        return nil, "parts table missing"
    end
--  style / work 全空 = 基础村民模型（无衣服无职业），key 单独一支
    local key
    if style == nil and work == nil then
        key = "__base"
    else
        if style == nil then style = "plains" end
        key = tostring(style) .. "|" .. tostring(work or "")
    end
    if cache[key] ~= nil then return cache[key] end
    if failed[key] ~= nil then return nil, failed[key] end
    local def, why = S.Build(style, work)
    if def == nil then
        failed[key] = why
        S.Diag("装配失败 " .. key .. ": " .. tostring(why))
        return nil, why
    end
    local out, err = MCFActors.Skin.Register(def)
    if out == nil then
        failed[key] = err
        S.Diag("注册失败 " .. key .. ": " .. tostring(err))
        return nil, err
    end
    cache[key] = out.id
    return out.id
end

-- 基础村民模型（无衣服 / 无职业）：个体装配失败时的真实兜底
function S.EnsureBase()
    local id = S.Ensure(nil, nil)
    if type(id) == "string" then return id end
    return nil
end
-- 可用清单：逻辑层据此抽样式 / 校验配置里写的 id 是否存在
-- 自然村民可用的衣服样式（群系样式）
function S.Styles()
    local P = Parts()
    if P == nil or type(P.Styles) ~= "table" then return {} end
    local out = {}
    for name in pairs(P.Styles) do out[#out + 1] = name end
    table.sort(out)
    return out
end

function S.Works()
    local P = Parts()
    if P == nil or type(P.Works) ~= "table" then return {} end
    return Names(P.Works)
end

function S.HasStyle(id)
    local P = Parts()
    return P ~= nil and type(P.Styles) == "table" and type(P.Styles[tostring(id or "")]) == "table"
end

function S.HasWork(id)
    local P = Parts()
    return P ~= nil and type(P.Works) == "table" and type(P.Works[tostring(id or "")]) == "table"
end
