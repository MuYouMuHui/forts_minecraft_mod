-- 手持钓鱼竿(抛竿态):鱼饵在飞 / 已勾中时替换收竿贴图
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-flip-fishing-rod-cast", "tool_fishing_rod_cast_flip.png", 0.75, -0.54)
