-- 插在命中点的箭（持久表现，60 秒后自行销毁）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
-- 存活秒数：需求"60 秒后销毁"
local LIFESPAN = 60
-- 箭的世界长度（格）。比飞行中的 0.85 略小一点，插在地上的箭看起来更"入土"。
local LENGTH = 0.7
-- 层深：与人物部件同一层（z 统一为 -0.45 的前景层，part_common 会再减 1000 压到地形之上）
local Z = -0.45
-- 直接展开 part_common 的 MCF_Actors_DefinePart，但把 TimeToLive 换成 60，
-- 而不是照 lifeSpan 默认的 3600 秒。
MCF_Actors_DefinePart {
    name = "mcf-ranged-arrow-pinned",
    texture = "proj_arrow.png",
    length = LENGTH,
    z = Z,
    lifeSpan = LIFESPAN,
    -- 贴图换成 64x20 横向箭后必须给 canvas=64：part_common 用 canvas 换算
    -- InitialSize（canvas px <-> length 格），不填默认 128 会把 64 宽的箭拉长一倍
    canvas = 64,
}
