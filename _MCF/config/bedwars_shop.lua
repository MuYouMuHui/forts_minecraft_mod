-- config/bedwars_shop.lua —— 起床战争村民商店配置（schema v2，纯数据）
-- ★ 本文件只在装载期执行一次（script/01_bootstrap.lua 的 SID.Load）。
-- 因此：**只能写字面量数据**，不得调用任何运行期 API、不得读 data。
-- 引擎禁止运行期 dofile，改本文件必须「重载模组 / 重进对局」才生效；
-- 调试时可用 Grid.BedWarsShopCatalog.Rebuild() 对「内存里已装载的表」重编译。
-- ★ 货币是等级（Lv）：price = 购买时从 data.mcfLevel 扣除的等级数，
-- 同时就是最低交易等级门槛。铁 / 金 / 钻石 / 绿宝石拾取时加的都是整数 Lv。
-- ★ 数据流（唯一真源在 scripts/bedwars/shop_catalog.lua）：
-- 本文件只写 Pages / Panel / Version / UseLegacyChestPanel / ControlPrefix；
-- Grid.BedWarsShopConfig.SKUs 由 ShopCatalog 在装载期派生（CompileStructure），
-- 并在首个床战物理帧被 Validate() 重建（剔除未注册物品）。
-- **不要在本文件手写 SKUs** —— 手写会被编译器覆盖。
-- ★ 槽位规则（6×6 = 36 格，行优先 1..36）：
-- 商品槽 = {1..30, 32..35}，共 34 个；
-- 31 = 第 6 行第 1 列 = 「上一页」（绿色羊毛，固定，禁止放商品）；
-- 36 = 第 6 行第 6 列 = 「下一页」（绿色羊毛，固定，禁止放商品）。
-- 商品不写 pos 时按 1..30 -> 32..35 的顺序自动占最小空闲槽；
-- 写 pos = 31 / 36 或越界会被改判为自动分配（诊断 SLOT_RANGE），不会崩。
-- ★ 商品 id 在**全部页面范围内唯一**，是购买结算的唯一键。
-- label_key 缺翻译时，显示名按 label -> label_key -> 物品名 -> id 兜底，
-- 所以本文件对没有既有文案 key 的商品只写 label_key（缺 key 时自动显示物品名，
-- 并且物品名会跟随玩家语言）。
-- ★ armor_set（可选，防护用品专用）：写字面量材质名（如 "copper"）。
-- 购买这类商品**不生成掉落物**，由 script/04_bedwars_api.lua 的 MCF_BW_Buy
-- 直接把 <材质>_helmet / _chestplate / _leggings / _boots 全套写进 4 个护甲槽
-- （旧护甲直接覆盖不返还）。展示用 item 指向该材质的胸甲：图标和缺省名都按
-- 胸甲显示，角标显示一次购买的数量 4（见 09_bw_shop.lua 的 EffectiveCount）。
-- 编译器会在首个床战帧用 ItemExists 校验四件套是否都注册，缺件整条下架。
-- ★ 不限购：本配置不再写 stock 字段（任何商品都能重复购买）。
-- ★ 队伍限定：team = 1 / 2 只出现在对应队伍玩家的商店里（本配置暂未使用）。
-- 羊毛不卖：对局中拾取到的任何羊毛都会在 scripts/player/actions_sync.lua
-- 的 ApplyPickup 里按拾取者队伍自动转换成队伍色（1 队蓝 / 2 队红）。
-- ★ 回滚开关：UseLegacyChestPanel = true 时商店回到旧 _MCF_world 箱子界面
-- （旧 station 实现保持原样，不删除）。
Grid = Grid or {}
Grid.BedWarsShopConfig = {
    Version = 27,
-- true = 回到旧 station 箱子界面（回滚路径，见 R6.2）
    UseLegacyChestPanel = false,
-- 页面定义（作者视角）
-- id : 必填，^[%w_]+$，全配置唯一
-- label_key : 页面名语言 key（优先；缺翻译时用 label）
-- label : 页面名字面兜底
-- items : 商品数组（可空）
    Pages = {
-- 页 1：武器装备（30 件）—— 剑 / 斧 / 长矛 各自成行；行 1 第六格放方块类
-- （白色羊毛，拾取时自动转队伍色）。锄头 7 档已整体下架（2026-12-04 需求：
-- 商店不再出售任何锄头，合成路径保留），空出的格子由后面的商品前移补齐：
-- 行 2 末格剪刀，行 3 金苹果 / 弓 / 箭矢 / 盾牌 / TNT / 末影珍珠，
-- 行 4 火焰弹 / 击退棒 / 附魔金苹果 / 弩 / 钓鱼竿 / 回城火药，
-- 行 5 长矛 6 档（2026-12-04 需求：原「长矛」页整体并入本页，pos 25-30）。
-- ★ 定价基准（对齐四级资源环的产出节奏，见 config/mode.lua DropProfiles）：
-- 家岛 铁 +1 级 / 5 秒 ≈ 12 级每分钟
-- 金岛 金 +10 级 / 10 秒 ≈ 60 级每分钟
-- 钻岛 钻 +100 级 / 20 秒 ≈ 300 级每分钟
-- 中央岛 绿 +200 级 / 30 秒 ≈ 400 级每分钟（7 岛以上）
-- 木/石 = 开局家岛就能买；铁 = 家岛挖几分钟；钻 = 跑钻石岛一趟；
-- 合金 = 中央岛绿宝石堆出来 —— 每一档装备都对应一次向外的资源推进。
-- ★ 铁/钻/合金三档与锁链甲价格由用户逐项指定（2024 口径），木/石/铜/金档
-- 与其他商品沿用资源环推算。白色羊毛保持用户口诀「1 经验买 8 个」不动。
        {
            id = "weapons",
            label_key = "mcf_shop_page_weapons",
            label = "武器装备",
            items = {
-- 行 1（pos 1-6）：剑 5 档 + 白色羊毛（本页唯一的方块类商品）
                { id = "wooden_sword", label_key = "mcf_shop_item_wooden_sword",
                  item = "wooden_sword", count = 1, price = 4, pos = 1 },
                { id = "stone_sword", label_key = "mcf_shop_item_stone_sword",
                  item = "stone_sword", count = 1, price = 16, pos = 2 },
                { id = "iron_sword", label_key = "mcf_shop_iron_sword", item = "iron_sword",
                  count = 1, price = 200, pos = 3 },
                { id = "diamond_sword", label_key = "mcf_shop_diamond_sword",
                  item = "diamond_sword", count = 1, price = 500, pos = 4 },
                { id = "netherite_sword", label_key = "mcf_shop_item_netherite_sword",
                  item = "netherite_sword", count = 1, price = 1000, pos = 5 },
                { id = "wool_white", label_key = "mcf_shop_wool_white",
                  item = "white_wool", count = 8, price = 1, pos = 6,
                  desc_key = "mcf_shop_wool_white_desc" },
-- 行 2（pos 7-12）：斧 5 档（与剑同价：近战收益相当）+ 剪刀收尾
                { id = "wooden_axe", label_key = "mcf_shop_item_wooden_axe",
                  item = "wooden_axe", count = 1, price = 4, pos = 7 },
                { id = "stone_axe", label_key = "mcf_shop_item_stone_axe",
                  item = "stone_axe", count = 1, price = 16, pos = 8 },
                { id = "iron_axe", label_key = "mcf_shop_item_iron_axe",
                  item = "iron_axe", count = 1, price = 500, pos = 9 },
                { id = "diamond_axe", label_key = "mcf_shop_item_diamond_axe",
                  item = "diamond_axe", count = 1, price = 1000, pos = 10 },
                { id = "netherite_axe", label_key = "mcf_shop_item_netherite_axe",
                  item = "netherite_axe", count = 1, price = 2000, pos = 11 },
-- 剪刀 5 级：只比木档（4 级）高一档，与"羊毛 1 级 8 块"配套 —— 拆羊毛的
-- 工具不该比它要拆的方块贵太多。price 同时是最低交易等级门槛。
-- 2026-12-04：锄头 7 档下架后剪刀前移到斧这一行末格（原 pos 20）。
                { id = "shears", label_key = "mcf_shop_shears", item = "shears",
                  count = 1, price = 5, pos = 12 },
-- 行 3（pos 13-18）：金苹果 / 弓 / 箭矢 / 盾牌 / TNT / 末影珍珠
                { id = "golden_apple", label_key = "mcf_shop_golden_apple",
                  item = "golden_apple", count = 1, price = 100, pos = 13 },
                { id = "bow", label_key = "mcf_shop_item_bow", item = "bow",
                  count = 1, price = 60, pos = 14 },
                { id = "arrow", label_key = "mcf_shop_item_arrow", item = "arrow",
-- 需求：一次只卖 4 支（原来 16 支）。价格保持 20 不变 —— 只改包装不改总价，
-- 于是每支箭的实际成本从 1.25 变成 5：弓想打得久就得多买几次。
-- 注意合成表那边一次出 8 支（_MCF_world 的 craft_arrow），两条路互不影响。
                  count = 4, price = 20, pos = 15 },
                { id = "shield", label_key = "mcf_shop_item_shield", item = "shield",
                  count = 1, price = 40, pos = 16 },
-- 爆炸与投掷物：TNT 放置即点燃（床战口径）；末影珍珠命中传送。
-- maxHold = 1：TNT 最多同时持有 1 个，
-- 买满后再买直接拒绝；背包里被塞到超过 1 个的部分由
-- scripts/bedwars/limits.lua 每 25 帧（1 秒）清扫销毁一次。
                { id = "tnt", label_key = "mcf_shop_item_tnt", item = "tnt",
                  count = 1, price = 200, pos = 17, maxHold = 1,
                  desc_key = "mcf_shop_item_tnt_desc" },
                { id = "ender_pearl", label_key = "mcf_shop_item_ender_pearl",
                  item = "ender_pearl", count = 1, price = 400, pos = 18,
                  desc_key = "mcf_shop_item_ender_pearl_desc" },
-- 行 4（pos 19-24）：火焰弹 / 击退棒 / 附魔金苹果 / 弩 / 钓鱼竿 / 回城火药
-- 火焰弹命中爆炸；击退棒命中把目标推开 3 格（上限，见 config/vitals.lua 的
-- maxCells；伤害很低，靠推人）。
                { id = "fire_charge", label_key = "mcf_shop_item_fire_charge",
                  item = "fire_charge", count = 1, price = 50, pos = 19,
                  desc_key = "mcf_shop_item_fire_charge_desc" },
                { id = "knockback_stick", label_key = "mcf_shop_item_knockback_stick",
                  item = "knockback_stick", count = 1, price = 300, pos = 20,
                  desc_key = "mcf_shop_item_knockback_stick_desc" },
-- 附魔金苹果：原版只能开箱 / 合成，这里同时上架（原价未定，暂取 800 级）。
-- 效果：伤害吸收 IV + 再生 II + 抗性 I + 抗火 I，详见 config/vitals.lua 的 foodEffects。
                { id = "enchanted_golden_apple",
                  label_key = "mcf_shop_item_enchanted_golden_apple",
                  item = "enchanted_golden_apple", count = 1, price = 800, pos = 21,
                  desc_key = "mcf_shop_item_enchanted_golden_apple_desc" },
-- 弩：250 级。行 4 第 4 格（pos 22），与"弓 60 / 箭 20 / 盾 40"同一行收尾；
-- 装填 1.25 秒、固定 6 点伤害，见 config/ranged.lua 的 R.Crossbow。
                { id = "crossbow", label_key = "mcf_shop_item_crossbow",
                  item = "crossbow", count = 1, price = 250, pos = 22,
                  desc_key = "mcf_shop_item_crossbow_desc" },
-- 钓鱼竿：150 级（用户指定）。行 4 第 5 格（pos 23）：右键抛鱼饵，
-- 勾中玩家或射弹后再右键拉拽 —— 零伤害纯位移的抓人工具，详见 scripts/fishing_rod.lua。
                { id = "fishing_rod", label_key = "mcf_shop_item_fishing_rod",
                  item = "fishing_rod", count = 1, price = 150, pos = 23,
                  desc_key = "mcf_shop_item_fishing_rod_desc" },
-- 回城火药：100 级 / 一次 1 份。右键起 5 秒读条，到点传回本队家岛；
-- 读条期间移动或受击会中断，火药退回背包（见 scripts/bedwars/return_charge.lua）。
                { id = "gunpowder_return",
                  label_key = "mcf_shop_item_gunpowder_return",
                  desc_key = "mcf_shop_item_gunpowder_return_desc",
                  item = "gunpowder", count = 1, price = 100, pos = 24 },
-- 行 5（pos 25-30）：长矛 6 档（7 种材质里的 6 档；金矛数值低，不上架，仍走合成）
-- 价格由用户逐项指定：木 5 / 石 15 / 铜 50 / 铁 250 / 钻石 600 / 下界合金 1000。
-- 长矛是"远距离低伤害"武器（木矛只 1 点），档位差价按攻击距离与突刺伤害递增。
                { id = "wooden_spear", label_key = "mcf_shop_item_wooden_spear",
                  item = "wooden_spear", count = 1, price = 5, pos = 25 },
                { id = "stone_spear", label_key = "mcf_shop_item_stone_spear",
                  item = "stone_spear", count = 1, price = 15, pos = 26 },
                { id = "copper_spear", label_key = "mcf_shop_item_copper_spear",
                  item = "copper_spear", count = 1, price = 50, pos = 27 },
                { id = "iron_spear", label_key = "mcf_shop_item_iron_spear",
                  item = "iron_spear", count = 1, price = 250, pos = 28 },
                { id = "diamond_spear", label_key = "mcf_shop_item_diamond_spear",
                  item = "diamond_spear", count = 1, price = 600, pos = 29 },
                { id = "netherite_spear", label_key = "mcf_shop_item_netherite_spear",
                  item = "netherite_spear", count = 1, price = 1000, pos = 30 },
            },
        },
-- 页 2：方块（10 件，村民商店「单开一页方块页」）
-- 行 1（pos 1-4）：建筑方块四件套 —— 木板 / 深板岩 / 黑曜石 / 末地石，价目由用户指定：
-- 木板 10 级 / 深板岩 30 级 / 黑曜石 100 级。
-- ★ **每次购买只给 1 块**（count = 1，用户需求）：与"羊毛 8 块 / 1 级"
-- 分开计价，买多少块就点多少次，不再一次性塞 16 块（黑曜石 8 块）。
-- 于是"便宜但脆 → 贵但硬"的阶梯变成：羊毛 8 块/1 级（最快铺路）→
-- 木板 1 块/10 级 → 深板岩 1 块/30 级 → 黑曜石 1 块/100 级（最硬）。
-- ★ pos 2 由「石头」改成「深板岩」（用户需求）：物品从 stone 换成 deepslate，
-- 价格不变（30 级），仍然是"比木板硬、比黑曜石便宜"的中间档。
-- 深板岩硬度 3.0（石头只有 1.5，见 blocks/registry.lua），挖起来更费劲；
-- 抗炸都是 6.0，和石头同级。
-- ★ 深板岩 / 黑曜石**已从"石头类保护"里放行**（用户需求：只放这两个，
-- 石头照样不能挖、也不能炸）：买来放下之后可以自己挖回来、敌人也能拆。
-- 豁免名单在 mode/bedwars/04_decorate_rules.lua 的 STONE_PROTECT_EXEMPT
-- （石头 / 圆石 / 基岩 / 各种矿石仍受保护）。
-- ★ 爆破口径要注意：放行只解掉"政策门"，爆炸还有一道独立的**抗性门**
-- （explosion.lua：抗性 < power × BreakThresholdPerPower，TNT=4 →阈值 12）。
--   深板岩 / 深板岩圆石 抗性 6.0 → 现在 TNT 也炸得掉；
--   黑曜石 抗性 1200.0 → **TNT 依旧炸不动**（和放不放行无关）。
-- ★ 挖得动 = 一定掉：Blocks.config.DropRequiresTier = false，工具只影响速度，
-- 工具等级不再限制掉落（空手也能挖到石头）。这里的镐子阶梯体现的是**速度**：
-- 木镐 1 级即可快挖石头类，黑曜石要 5 级（只有钻石镐）才快。
-- 行 2（pos 7-10）：镐子四档（用户指定定价：木镐 100 / 石镐 200 / 铁镐 300 / 钻石镐 500）。
-- ★ 单独换行摆放：让"方块"和"挖方块的镐"在面板上分列两排，一眼能分清。
-- ★ 不写 maxHold：工具 maxStack = 1，本来就不会在同一个格子里叠起来；
-- 限购口径与其它商品一致（配置不写 stock = 不限购）。
        {
            id = "blocks",
            label_key = "mcf_shop_page_blocks",
            label = "方块",
            items = {
-- 行 1（pos 1-6）：建筑方块 + 储物方块，全部 count = 1
                { id = "oak_planks", item = "oak_planks",
                  label_key = "mcf_shop_item_oak_planks",
                  desc_key = "mcf_shop_item_oak_planks_desc",
                  count = 1, price = 10, pos = 1 },
                { id = "deepslate", item = "deepslate",
                  label_key = "mcf_shop_item_deepslate",
                  desc_key = "mcf_shop_item_deepslate_desc",
                  count = 1, price = 30, pos = 2 },
                { id = "obsidian", item = "obsidian",
                  label_key = "mcf_shop_item_obsidian",
                  desc_key = "mcf_shop_item_obsidian_desc",
                  count = 1, price = 100, pos = 3 },
-- 末地石：40 级 / 块。硬度 3、爆炸抗性 9，
-- 是"比深板岩硬一点、比黑曜石便宜很多"的中间档，且不受床战石头保护限制。
                { id = "end_stone", item = "end_stone",
                  label_key = "mcf_shop_item_end_stone",
                  desc_key = "mcf_shop_item_end_stone_desc",
                  count = 1, price = 40, pos = 4 },
-- ★ 普通箱子 / 末影箱（用户需求：从「箱子」页挪进方块页）：二者都是
--   「放下就能用」的方块，和建筑方块排同一行。定价不变、只换页面：
--   箱子 30 级（摆放后 27 格储物），末影箱 200 级（个人仓库，所有末影箱共用）。
--   商品 id 仍是全局唯一的 chest / ender_chest，购买结算路径不受影响。
                { id = "chest", item = "chest",
                  count = 1, price = 30, pos = 5 },
                { id = "ender_chest", item = "ender_chest",
                  label_key = "mcf_shop_item_ender_chest",
                  desc_key = "mcf_shop_item_ender_chest_desc",
                  count = 1, price = 200, pos = 6 },
-- 行 2（pos 7-10）：四档镐，按采掘等级从低到高排一行 ——
-- 木镐 100（tier 1）/ 石镐 200（tier 2）/ 铁镐 300（tier 3）/ 钻石镐 500（tier 5）。
-- 木·石两档是用户指定的价格（100 / 200），补齐"从零到黑曜石"的完整阶梯：
-- 木镐 1 级能挖石头类，石镐 2 级更快，铁镐 3 级才是深板岩的主力，
-- 黑曜石的**速度**要 5 级（只有钻石镐快；掉落不受等级限制）。
                { id = "wooden_pickaxe", item = "wooden_pickaxe",
                  label_key = "mcf_shop_item_wooden_pickaxe",
                  desc_key = "mcf_shop_item_wooden_pickaxe_desc",
                  count = 1, price = 100, pos = 7 },
                { id = "stone_pickaxe", item = "stone_pickaxe",
                  label_key = "mcf_shop_item_stone_pickaxe",
                  desc_key = "mcf_shop_item_stone_pickaxe_desc",
                  count = 1, price = 200, pos = 8 },
                { id = "iron_pickaxe", item = "iron_pickaxe",
                  label_key = "mcf_shop_item_iron_pickaxe",
                  desc_key = "mcf_shop_item_iron_pickaxe_desc",
                  count = 1, price = 300, pos = 9 },
                { id = "diamond_pickaxe", item = "diamond_pickaxe",
                  label_key = "mcf_shop_item_diamond_pickaxe",
                  desc_key = "mcf_shop_item_diamond_pickaxe_desc",
                  count = 1, price = 500, pos = 10 },
            },
        },
-- 页 3：防护用品（5 件，固定第一列自上而下：铜 / 锁链 / 铁 / 钻 / 下界合金）
-- 购买即自动穿戴全套（armor_set，见文件头说明），图标按对应材质胸甲显示。
-- 全套价：铜 = 家岛开局几分钟；锁链 / 铁 = 金岛一趟；
-- 钻 = 钻石岛 6 颗；下界合金 = 中央岛 9 颗绿宝石。
        {
            id = "armor",
            label_key = "mcf_shop_page_armor",
            label = "防护用品",
            items = {
                { id = "armor_copper", label_key = "mcf_shop_armor_copper",
                  item = "copper_chestplate", armor_set = "copper",
                  count = 1, price = 40, pos = 1 },
                { id = "armor_chainmail", label_key = "mcf_shop_armor_chainmail",
                  item = "chainmail_chestplate", armor_set = "chainmail",
                  count = 1, price = 500, pos = 7 },
                { id = "armor_iron", label_key = "mcf_shop_armor_iron",
                  item = "iron_chestplate", armor_set = "iron",
                  count = 1, price = 1000, pos = 13 },
                { id = "armor_diamond", label_key = "mcf_shop_armor_diamond",
                  item = "diamond_chestplate", armor_set = "diamond",
                  count = 1, price = 3000, pos = 19 },
                { id = "armor_netherite", label_key = "mcf_shop_armor_netherite",
                  item = "netherite_chestplate", armor_set = "netherite",
                  count = 1, price = 8000, pos = 25 },
            },
        },
-- 页 4：兑换箱（4 件）
-- ★ 普通箱子 / 末影箱已挪到「方块」页（pos 5 / pos 6，和建筑方块同一行），
--   本页只剩四种兑换箱（铁 / 金 / 钻 / 绿宝石），排满第 1 行。
-- 兑换箱：只能手持右键 = 兑换成自己的对应经验（不再支持丢给队友）。
-- 定价 = 箱内资源等值：铁箱 10（=10 铁）/ 金箱 50（=5 金）/ 钻箱 100（=1 钻）/ 绿箱 200（=1 绿）。
-- 经验结算见 config/experience.lua 的 ChestExchange +
-- scripts/throwables.lua（右键兑换）。
        {
            id = "chests",
            label_key = "mcf_shop_page_chests",
            label = "箱子",
            items = {
                { id = "chest_iron", item = "chest_iron",
                  count = 1, price = 10, pos = 1 },
                { id = "chest_gold", item = "chest_gold",
                  count = 1, price = 50, pos = 2 },
                { id = "chest_diamond", item = "chest_diamond",
                  count = 1, price = 100, pos = 3 },
                { id = "chest_emerald", item = "chest_emerald",
                  count = 1, price = 200, pos = 4 },
            },
        },
-- 页 5：药水 + 团队附魔增效（15 件，原「团队附魔」页并入本页 pos 10-15）
-- 药水 9 件，价格逐项指定：力量 500 / 力量 II 1100 / 疾跑 300 /
-- 疾跑 II 800 / 跳跃 400 / 跳跃 II 950 / 生命恢复 200 / 神龟 1000 /
-- 喷溅虚弱 500。
-- 效果与时长见 config/potions.lua 的 Effects；药水显示名 / 简介走物品自带三语文案
-- （不写 label_key / desc_key，与 chest 条目同款最小写法）。
-- ★ 团队附魔 6 件（pos 10-15）的专属字段：
--   team_enchant = { kind = "protection"|"sharpness", level = 1..3 }
--   购买不发货，由 script/04_bedwars_api.lua 的 BuyTeamEnchant 写 data.mcfBWTeamEnch
--   [队伍边]，一键给全边玩家已穿护具 / 背包里的剑斧矛补词条；同一档买过就永久锁死，
--   只能 1 -> 2 -> 3 顺序升。
-- ★ 图标用 buff 栏的增益贴图（保护 = 抗性提升，锋利 = 力量）：附魔书是
--   _MCF_enchant 追加包的物品，不加载时 item 查不到注册，写了 icon 后目录校验
--   就不再要求 item 存在（见 shop_catalog 的 Validate）。
        {
            id = "potions",
            label_key = "mcf_shop_page_potions",
            label = "药水",
            items = {
                { id = "potion_strength", item = "potion_strength",
                  count = 1, price = 500, pos = 1 },
                { id = "potion_strength_ii", item = "potion_strength_ii",
                  count = 1, price = 1100, pos = 2 },
                { id = "potion_swiftness", item = "potion_swiftness",
                  count = 1, price = 300, pos = 3 },
                { id = "potion_swiftness_ii", item = "potion_swiftness_ii",
                  count = 1, price = 800, pos = 4 },
                { id = "potion_jump_boost", item = "potion_jump_boost",
                  count = 1, price = 400, pos = 5 },
                { id = "potion_jump_boost_ii", item = "potion_jump_boost_ii",
                  count = 1, price = 950, pos = 6 },
                { id = "potion_regeneration", item = "potion_regeneration",
                  count = 1, price = 200, pos = 7 },
                { id = "potion_turtle_i", item = "potion_turtle_i",
                  count = 1, price = 1000, pos = 8 },
                { id = "splash_potion_weakness", item = "splash_potion_weakness",
                  count = 1, price = 500, pos = 9 },
                { id = "team_prot_1", label_key = "mcf_shop_team_prot_1",
                  item = "ench_book_protection", count = 1, price = 300, pos = 10,
                  icon = "MCFP_BUFF_RESISTANCE",
                  desc_key = "mcf_shop_team_prot_desc",
                  team_enchant = { kind = "protection", level = 1 } },
                { id = "team_prot_2", label_key = "mcf_shop_team_prot_2",
                  item = "ench_book_protection", count = 1, price = 800, pos = 11,
                  icon = "MCFP_BUFF_RESISTANCE",
                  desc_key = "mcf_shop_team_prot_desc",
                  team_enchant = { kind = "protection", level = 2 } },
                { id = "team_prot_3", label_key = "mcf_shop_team_prot_3",
                  item = "ench_book_protection", count = 1, price = 1500, pos = 12,
                  icon = "MCFP_BUFF_RESISTANCE",
                  desc_key = "mcf_shop_team_prot_desc",
                  team_enchant = { kind = "protection", level = 3 } },
                { id = "team_sharp_1", label_key = "mcf_shop_team_sharp_1",
                  item = "ench_book_sharpness", count = 1, price = 500, pos = 13,
                  icon = "MCFP_BUFF_STRENGTH",
                  desc_key = "mcf_shop_team_sharp_desc",
                  team_enchant = { kind = "sharpness", level = 1 } },
                { id = "team_sharp_2", label_key = "mcf_shop_team_sharp_2",
                  item = "ench_book_sharpness", count = 1, price = 1200, pos = 14,
                  icon = "MCFP_BUFF_STRENGTH",
                  desc_key = "mcf_shop_team_sharp_desc",
                  team_enchant = { kind = "sharpness", level = 2 } },
                { id = "team_sharp_3", label_key = "mcf_shop_team_sharp_3",
                  item = "ench_book_sharpness", count = 1, price = 1800, pos = 15,
                  icon = "MCFP_BUFF_STRENGTH",
                  desc_key = "mcf_shop_team_sharp_desc",
                  team_enchant = { kind = "sharpness", level = 3 } },
            },
        },
        {
            id = "traps",
            label_key = "mcf_shop_page_traps",
            label = "陷阱",
            items = {
                { id = "trap_fatigue", label_key = "mcf_bw_trap_fatigue",
                  item = "iron_pickaxe", icon = "MCFP_BUFF_FATIGUE",
                  count = 1, price = 400, pos = 1,
                  desc_key = "mcf_bw_trap_fatigue_desc",
                  team_trap = { kind = "fatigue", seconds = 15, cooldown = 12, radiusCells = 18, speedMul = 0.20 } },
                { id = "trap_storm", label_key = "mcf_bw_trap_storm",
                  item = "tnt", icon = "MCF_ICON_WIND_CHARGE",
                  count = 1, price = 600, pos = 2,
                  desc_key = "mcf_bw_trap_storm_desc",
                  team_trap = { kind = "storm", cooldown = 8, radiusCells = 18, speedCells = 16, liftCells = 6 } },
                { id = "trap_weakness", label_key = "mcf_bw_trap_weakness",
                  item = "tnt", icon = "MCF_ICON_POTION_WEAKNESS",
                  count = 1, price = 300, pos = 3,
                  desc_key = "mcf_bw_trap_weakness_desc",
                  team_trap = { kind = "weakness", seconds = 15, cooldown = 12, radiusCells = 18 } },
                { id = "trap_slowness", label_key = "mcf_bw_trap_slowness",
                  item = "tnt", icon = "MCF_ICON_POTION_SLOWNESS",
                  count = 1, price = 300, pos = 4,
                  desc_key = "mcf_bw_trap_slowness_desc",
                  team_trap = { kind = "slowness", seconds = 12, cooldown = 10, radiusCells = 18 } },
            },
        },
    },
-- 面板几何（全部为屏幕像素；默认值即最终取值，ShopPanel 只读）
-- cols / rows 固定 6×6；配成其它值会报 PANEL_GRID_INVALID 并按 6×6 处理。
-- 屏幕矩形公式（与 shop_catalog.SlotRect 同源）：
-- sx = x + padX + (col - 1) * cell
-- sy = y + padY + titleH + (row - 1) * cell
    Traps = {
        Storm = { speedCells = 18, liftCells = 7 }, -- 风暴陷阱吹飞速度与抬升
    },
    Panel = {
        x = 350, y = 75,          -- 背包坐标不可用时的兜底绝对坐标
        scale = 2,                -- 只用于文档标注，不参与像素换算
        cell = 48,                -- 单格边长（含边框；36 -> 48 得到 316x380 的面板）
        icon = 44,                -- 图标边长（格内居中）
        cols = 6, rows = 6,       -- 固定 6×6
        padX = 14, padY = 14,     -- 面板内边距
        titleH = 34,              -- 标题条高（页面名 + 页码）
        footerH = 30,             -- 底部信息条高（余额 + 操作提示）
        -- 打开商店时会同时打开背包，面板默认跟着背包摆位：
        -- true = 优先放在背包**左侧**（屏幕最左）；左侧贴边放不下时改放右侧
        -- false = 直接用上面的 x / y
        followInventory = true,
        inventoryGap = 16,        -- 与背包面板的间隙（屏幕像素）
        screenMargin = 12,        -- 面板离屏幕边缘的最小留白
        bgColour = { 20, 22, 28, 238 },
        borderColour = { 72, 72, 84, 255 },
        slotSprite = "MCFP_JEI_SLOT",
        slotTint = { 176, 180, 192, 255 },
        hoverSprite = "MCFP_HOTBAR_SEL",  -- 悬停白框：与背包同款（Build 时换算 MCFP_HOVER_<scale>）
        disabledTint = { 96, 96, 104, 255 },
        titleStyle = "Normal",    -- 中文必须 Normal（Fine 无中文字形）
        textStyle = "Normal",
        -- zBase 取 14：派生最高层 14+6=20，对齐引擎 z 值上限 0..20
        zBase = 14,
        tipPrefix = "MCFBW_SHP_TIP_",
    },
-- 控件名前缀：本面板所有控件都归到这个名下（关闭时逐个 DeleteControl）
    ControlPrefix = "MCFBW_SHP_",
}
