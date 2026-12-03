-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.inventory_ui = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
SID.Load("scripts/player/ui/01_layout.lua")
SID.Load("scripts/player/ui/02_controls.lua")
SID.Load("scripts/player/ui/03_crafting.lua")
--  提示框渲染封装（唯一实现）：背包与 JEI 都只准备数据表，建/删/挪全走这里。
SID.Load("scripts/player/ui/04_tooltip_render.lua")
SID.Load("scripts/player/ui/04_tooltip.lua")
SID.Load("scripts/player/ui/05_equipment.lua")
SID.Load("scripts/player/ui/06_interaction.lua")
--  Shift+右键拖动"平均分配"：把手里的一摞平分到划过的每一格（挂在 UI 命名空间上）
SID.Load("scripts/player/ui/06b_drag_split.lua")
--  附魔闪光遮罩层：槽位图标子控件 + 换帧（10_glint 依赖 ANCHORS/SetSprite，先于面板建池装载）
SID.Load("scripts/player/ui/10_glint.lua")
SID.Load("scripts/player/ui/07_panel_api.lua")
--  九宫格拼装库：引擎没有 nine-slice，可变尺寸面板只能靠 9 个控件拼（08_jei 依赖它）
SID.Load("scripts/player/ui/08_ui_parts.lua")
--  NEI：背包 / 箱子 / 熔炉界面开着时，屏幕右侧的"配方书 + 所有物品"双栏
SID.Load("scripts/player/ui/08_jei.lua")
--  起床战争脚本化村民商店：6x6 自绘网格 + 2 个绿色羊毛翻页槽（C-SHOP-PANEL@1）。
--  顺序固定：装配/状态 -> 渲染 -> 输入（后两个从 MCF_BWSHOP_ENV 取同一份上下文）。
SID.Load("scripts/player/ui/09_bw_shop.lua")
SID.Load("scripts/player/ui/09_bw_shop_view.lua")
SID.Load("scripts/player/ui/09_bw_shop_input.lua")
