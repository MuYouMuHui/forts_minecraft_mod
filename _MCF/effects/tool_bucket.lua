-- 手持物品：bucket（配件组件）
--  桶落 "block" 手持分派、不镜像，所以只有本体贴图，没有 _flip 版。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-bucket", "tool_bucket.png", 0.55, -0.54)
