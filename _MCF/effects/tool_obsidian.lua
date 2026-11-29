-- 手持方块：obsidian（配件组件）
-- 贴图：ui/block/icon/obsidian.png，最近邻居 2 倍放大到 128x128（不镜像）
-- 方块类走专用贴图，缺条目才会回退 block_generic。
-- 方块类不生成 _flip 镜像（见 02_pose.HoldSkipsMirror）。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-obsidian", "tool_obsidian.png", 0.55, -0.54)
