-- 手持物品：torch（配件组件；贴图取自 ui/item/torch.png，居中上移对齐掌心握点）
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-torch", "tool_torch.png", 0.65, -0.54)