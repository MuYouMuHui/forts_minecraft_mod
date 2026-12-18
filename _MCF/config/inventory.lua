-- 一（续）、背包界面布局（Settings.Inventory）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Inventory = MCFActors.Settings.Inventory or {}
do
    local I = MCFActors.Settings.Inventory
    if type(I) ~= "table" then
        I = {}
        MCFActors.Settings.Inventory = I
    end
-- 面板在屏幕上的位置（可选覆盖）。
-- 不写这两行 = 用 scripts/player/ui/01_layout.lua 里 DEFAULTS.x / DEFAULTS.y 的值。
-- 想调背包位置，二选一：改 01_layout.lua 的 x/y，或者取消下面两行的注释改成你要的值。
-- I.x = 500 -- 面板左上角屏幕 x，加大往右
-- I.y = 50 -- 面板左上角屏幕 y，加大往下
-- 注意：单位是屏幕像素，窗口越窄越容易把面板顶到屏幕外，换分辨率要跟着调。
-- 工作台（crafting table）的 3x3 合成面板是另一套 UI（scripts/player/workbench/）。
-- 它的位置按这个顺序取：
-- 1) 本文件的 workbenchX / workbenchY（写了就用，最优先）
-- 2) 没写 → 跟 _MCF_world 的 StationX / StationY 走
-- （modules/functions/config/config.lua，工作台 / 熔炉 / 箱子共用同一份）
-- 3) 都取不到 → 内置兜底 250 / 70
-- I.workbenchX = 250 -- 工作台面板左上角屏幕 x（写了就盖过 StationX）
-- I.workbenchY = 70 -- 工作台面板左上角屏幕 y
-- 护具槽（4 个）：头盔 / 胸甲 / 护腿 / 靴子，竖排
    I.armorOriginX = 8
-- 副手槽（1 个）：背包贴图里玩家模型右下角那格（图标左上角，原版像素）
    I.offhandOriginX = 77
    I.offhandOriginY = 62
-- 副手总开关：true = 禁用玩家副手（不显示槽位，不参与写入 / 消耗 / 渲染）
    I.offhandDisabled = true
    I.craftCells = {
        { x = 98,  y = 18 },
        { x = 116, y = 18 },
        { x = 98,  y = 36 },
        { x = 116, y = 36 },
    }
    I.craftResult = { x = 154, y = 28 }
-- 空槽 / 未知物品
    if type(I.slotTweaks) ~= "table" then I.slotTweaks = {} end
-- 提示框配色：{ R, G, B, A }
-- 照原版做成"黑色信息栏"：近黑底 + 深灰 1px 描边，
-- 文字靠颜色分层，不再用大白框 + 白字。
    I.tooltipBgColour = { 8, 8, 10, 235 }  -- 底板
    I.tooltipBorderColour = { 72, 72, 84, 255 }  -- 1px 描边
    I.tooltipTitleColour = { 255, 255, 255, 255 }  -- 标题（物品名）
    I.tooltipSubColour = { 150, 150, 158, 255 }  -- 物品 id / 数量
    I.tooltipTextColour = { 205, 205, 210, 255 }  -- 简介正文
    I.tooltipAttrColour = { 150, 200, 255, 255 }  -- 工具/护具属性行（淡蓝）
    I.tooltipWornColour = { 130, 220, 150, 255 }  -- "已穿戴"
    I.tooltipHintColour = { 140, 140, 148, 255 }  -- 底部操作提示
-- 贴边处理：true（默认）= 右侧放不下时翻到鼠标左侧，并把锚点换成右上角对齐
-- （往左展开）；false = 永远左上角对齐。
-- 引擎没有"运行期改锚点"的接口，翻转靠整块重建实现，所以鼠标跨过屏幕中线时
-- 会重建一次提示框（内容不变，尺寸也不变）。
    I.tooltipRightAnchor = true
    if type(I.itemLabels) ~= "table" then I.itemLabels = {} end
-- 右键拖动"平均分配"（实现见 scripts/player/ui/06b_drag_split.lua）
-- 手势：**按住 Shift + 长按右键**拖过几个格子 = 把手里那一摞平分到这几个格子里
-- （一格都没划到 = 普通右键：空手取一半 / 手上有东西放 1 个）
-- 不按 Shift 的长按右键拖动 = 逐格放 1 个（原版行为，和这个开关无关）。
-- true = 开启 Shift+右键拖动平分
-- false = 关掉这条快捷操作，Shift+右键拖动也恢复成"每格放 1 个"
    I.dragSplit = true
-- 新玩家开局物品
    I.startItems = {
        { "biomes_oak_log", 5 },  -- 木头（5 个）
        { "bread", 60 },
        { "torch", 4 },  -- 火把（4 个）
    }
-- 生存对抗专属开局物品（需求 2026-11-22）：仅模式为生存对抗时发，且只在
-- 玩家第一次进入对局时给一次（不走复活补发）。物品名 = { 物品id, 数量 }。
    I.SurvivalStartItems = {
        { "obsidian", 5 },  -- 黑曜石（5 块）
    }
-- 条件开局包：装了 BonusStartItemsMod 指定的模组
-- 且当前模式在 BonusStartItemsModes 里时，额外追加这批物品；
-- 条件不满足（没装模组 / 编辑器 / 多人局）就什么都不发，普通对局不受影响。
    I.BonusStartItems = {
        { "bow", 1 },  -- 弓
        { "arrow", 64 },  -- 箭矢一组
        { "shield", 1 },  -- 盾牌
        { "chainmail_helmet", 1 },  -- 锁链头盔
        { "chainmail_chestplate", 1 },  -- 锁链胸甲
        { "chainmail_leggings", 1 },  -- 锁链护腿
        { "chainmail_boots", 1 },  -- 锁链靴子
        { "biomes_oak_log", 64 },  -- 木头一组
        { "iron_block", 64 },  -- 铁块一组
        { "diamond_block", 64 },  -- 钻石块一组
        { "netherite_block", 64 },  -- 下界合金块一组
        { "iron_axe", 1 },  -- 铁斧
        { "netherite_pickaxe", 1 },  -- 下界合金镐
        { "iron_sword", 1 },  -- 铁剑
        { "diamond_shovel", 1 },  -- 钻石锹
        { "furnace", 1 },  -- 熔炉
        { "coal", 64 },  -- 煤炭一组
        { "bucket", 1 },  -- 空桶
        { "water_bucket", 1 },  -- 水桶
        { "lava_bucket", 1 },  -- 岩浆桶
        { "anvil", 1 },  -- 铁砧（方块本体由附魔拓展注册；没装拓展会被自动剔掉）
        { "enchanting_table", 1 },  -- 附魔台（同上，条件见 scripts/player/state/01_items.lua 的 BonusStartItems）
        { "lapis_lazuli", 64 },  -- 青金石一组（附魔台耗材）
-- 带词条的护具：ench 为 { 词条 id = 等级 }，耐久按物品定义取满值；
-- 未装附魔拓展时这组整条不发（见 scripts/player/state/01_items.lua 的 BonusStartItems）
        { item = "golden_helmet", count = 1, ench = { protection = 4 } },  -- 金头盔
        { item = "iron_chestplate", count = 1, ench = { protection = 4 } },  -- 铁胸甲
        { item = "netherite_leggings", count = 1, ench = { protection = 4 } },  -- 下界合金护腿
        { item = "diamond_boots", count = 1, ench = { protection = 4 } },  -- 钻石靴子
    }
    I.BonusStartItemsMod = "3776674378"
    I.BonusStartItemsModes = { "Skirmish", "Sandbox", "Multiplayer" }
    I.startItemsOnce = true
end
