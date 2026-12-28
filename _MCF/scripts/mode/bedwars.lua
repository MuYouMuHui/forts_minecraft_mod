-- 起床战争：岛屿几何 / 保护区域 / 生成装饰 / 破坏规则 / 提示字幕 / 生命周期（按依赖顺序装配）
MCFModules = MCFModules or {}
MCFModules.mode_bedwars = MCFModules.mode_bedwars or {}
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/mode/bedwars/01_islands.lua")          -- 岛屿 / 出生点几何
SID.Load("scripts/mode/bedwars/02_protect.lua")          -- 出生点与物资点保护区域
SID.Load("scripts/mode/bedwars/03_generate.lua")         -- 开局生成（Prepare / PostGenerate）
SID.Load("scripts/mode/bedwars/04_decorate_rules.lua")   -- 装饰、守卫、方块破坏规则
SID.Load("scripts/mode/bedwars/05_notify_subtitle.lua")  -- 破坏提示与屏幕字幕
SID.Load("scripts/mode/bedwars/06_bed_lifecycle.lua")    -- 拆床判负 / 虚空判死 / 帧循环
SID.Load("scripts/mode/bedwars/07_theme_decor.lua")      -- 地图主题装饰 / 岛体坐标保护
