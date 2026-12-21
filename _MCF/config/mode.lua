-- config/mode.lua —— 玩法模式 + 详情投票分组（纯数据）
-- 这一份是"投票界面上能看到什么"的唯一真源：
-- · Modes 第一轮模式投票的 3 个选项（顺序 = 平票优先序）
-- · Detail 第二轮详情投票按模式分组；同一次界面里把所有组一起投
-- 生存对抗 6 组：地形 / 保护 / 复活 / 掉落 / 空间遮罩 / 连锁（地形组不含原图档，见 Survival）
-- 饥饿游戏 3 组：保护 / 毒圈 / 箱内物品数（箱子数量自动计算，不投票）
-- 起床战争 2 组：岛屿数量 / 死亡经验（保留 · 一半 · 全部）
-- · Hunger 饥饿游戏的收缩区 / 箱子 / 阵营参数
-- · BedWars 起床战争的空岛布局 / 床参数
-- 约定（全文件通用）：
-- · 所有 label/desc 只写 key，真正的文案在 scripts/Language/*.lua；
-- 这样中 / 英 / 俄文切换不用改数据表。
-- · thumb 是缩略图精灵名（_MCF/ui/vote/thumb/<id>.png，由
-- docs/plans/tools/gen_vote_ui_textures.py 生成并在 db/sprites.lua 登记）。
-- · value 是该组结算后写进 data.mcfDetail 的生效值；类型可以是数字或字符串，
-- 但必须能被 _MCF 与 _MCF_actors 两边的解析器接受。
-- 例外：mask 组（空间遮罩）的 value 是**布尔值**（true = 开启 / false = 关闭），
-- 只有 _MCF 自己消费（scripts/vote/maskvote.lua），不下发给 _MCF_actors。
Mode = Mode or {}
Mode.config = {
-- 模式投票时长（秒）：15 秒。
    VoteSeconds = 15,
-- 详情投票时长（秒）：模式结算之后再给 15 秒。
    DetailVoteSeconds = 15,
-- 通用开关：这些模式的第二轮详情投票暂时关闭（true = 跳过，直接采用默认值）。
-- 起床战争已启用：这里不再列 bedwars，且 BedWars.DetailVoteEnabled = true。
-- 保留这张表是为了以后其它模式也能一行禁用。
    DetailVoteDisabledModes = {
    },
-- 物理帧率：把秒换算成帧（Forts 固定 25 帧/秒）
    FramesPerSecond = 25,
-- 默认模式：无人投票 / 平票时用它。需求：默认地形生成模式 = 生存对抗。
    DefaultOption = "survival",
-- 第一轮：模式
-- terrain 字段是"这个模式固定用哪套地形生成"，nil / "detail" = 由详情投票的地形组决定。
-- 顺序 = 投票界面上卡片的从左到右顺序，也是平票时的优先序：
-- 起床战争 → 饥饿游戏 → 生存对抗 → 血月筑城。
    Modes = {
        {
            id = "bedwars",
            label_key = "mode_bedwars",
            desc_key = "mode_bedwars_desc",
            thumb = "MCFV_THUMB_MODE_BEDWARS",
            terrain = "skyisland",
            layout = "bedwars_loadout",
        },
        {
            id = "hunger",
            label_key = "mode_hunger",
            desc_key = "mode_hunger_desc",
            thumb = "MCFV_THUMB_MODE_HUNGER",
            terrain = "hunger_hills",
            layout = "hunger_arena",
        },
        {
            id = "survival",
            label_key = "mode_survival",
            desc_key = "mode_survival_desc",
            thumb = "MCFV_THUMB_MODE_SURVIVAL",
            terrain = "detail",
            layout = "survival_warroom",
        },
-- 血月筑城（守夜指挥台）：白天补给筑城 → 夜晚守城 → 血月高压波 → 夜烬买装备 / 加固。
        {
            id = "bloodmoon",
            label_key = "mode_bloodmoon",
            desc_key = "mode_bloodmoon_desc",
            thumb = "MCFV_THUMB_MODE_BLOODMOON",
            terrain = "siege",
            layout = "bloodmoon_command",
            disabled = true, -- 临时禁用：卡片置灰显示未完成；恢复时删除本行
        },
    },
-- 第二轮：详情分组
-- 每个组：id / label_key / hint_key / thumb / options
-- 每个选项：id / label_key / desc_key / thumb / value
-- ★ 组顺序 = 界面上从左到右、从上到下的排布顺序；也是"该组默认值"的取值顺序
-- （没人投那一组时取第一个选项）。
    Detail = {
        survival = {
            {
                id = "terrain",
                label_key = "detail_group_terrain",
                hint_key = "detail_group_terrain_hint",
                thumb = "MCFV_THUMB_GROUP_TERRAIN",
                options = {
                    { id = "map", label_key = "detail_opt_map", desc_key = "detail_opt_map_desc",
                      thumb = "MCFV_THUMB_OPT_MAP", value = "map" },
                    { id = "wave_small", label_key = "detail_opt_wave_small", desc_key = "detail_opt_wave_small_desc",
                      thumb = "MCFV_THUMB_OPT_WAVE_SMALL", value = "wave_small" },
                    { id = "wave_large", label_key = "detail_opt_wave_large", desc_key = "detail_opt_wave_large_desc",
                      thumb = "MCFV_THUMB_OPT_WAVE_LARGE", value = "wave_large" },
                    { id = "wave_extreme", label_key = "detail_opt_wave_extreme", desc_key = "detail_opt_wave_extreme_desc",
                      thumb = "MCFV_THUMB_OPT_WAVE_EXTREME", value = "wave_extreme" },
                },
            },
            {
                id = "protect",
                label_key = "detail_group_protect",
                hint_key = "detail_group_protect_hint",
                thumb = "MCFV_THUMB_GROUP_PROTECT",
                options = {
                    { id = "p0", label_key = "detail_opt_p0", desc_key = "detail_opt_p0_desc",
                      thumb = "MCFV_THUMB_OPT_P0", value = 0 },
                    { id = "p5", label_key = "detail_opt_p5", desc_key = "detail_opt_p5_desc",
                      thumb = "MCFV_THUMB_OPT_P5", value = 5 },
                    { id = "p10", label_key = "detail_opt_p10", desc_key = "detail_opt_p10_desc",
                      thumb = "MCFV_THUMB_OPT_P10", value = 10 },
                    { id = "p15", label_key = "detail_opt_p15", desc_key = "detail_opt_p15_desc",
                      thumb = "MCFV_THUMB_OPT_P15", value = 15 },
                    { id = "p30", label_key = "detail_opt_p30", desc_key = "detail_opt_p30_desc",
                      thumb = "MCFV_THUMB_OPT_P30", value = 30 },
                },
            },
            {
                id = "respawn",
                label_key = "detail_group_respawn",
                hint_key = "detail_group_respawn_hint",
                thumb = "MCFV_THUMB_GROUP_RESPAWN",
                options = {
                    { id = "r30", label_key = "detail_opt_r30", desc_key = "detail_opt_r30_desc",
                      thumb = "MCFV_THUMB_OPT_R30", value = 30 },
                    { id = "r60", label_key = "detail_opt_r60", desc_key = "detail_opt_r60_desc",
                      thumb = "MCFV_THUMB_OPT_R60", value = 60 },
                    { id = "r120", label_key = "detail_opt_r120", desc_key = "detail_opt_r120_desc",
                      thumb = "MCFV_THUMB_OPT_R120", value = 120 },
                    { id = "r180", label_key = "detail_opt_r180", desc_key = "detail_opt_r180_desc",
                      thumb = "MCFV_THUMB_OPT_R180", value = 180 },
                    { id = "r300", label_key = "detail_opt_r300", desc_key = "detail_opt_r300_desc",
                      thumb = "MCFV_THUMB_OPT_R300", value = 300 },
                    { id = "r600", label_key = "detail_opt_r600", desc_key = "detail_opt_r600_desc",
                      thumb = "MCFV_THUMB_OPT_R600", value = 600 },
                },
            },
            {
                id = "drop",
                label_key = "detail_group_drop",
                hint_key = "detail_group_drop_hint",
                thumb = "MCFV_THUMB_GROUP_DROP",
                options = {
                    { id = "drop_all", label_key = "detail_opt_drop_all", desc_key = "detail_opt_drop_all_desc",
                      thumb = "MCFV_THUMB_OPT_DROP_ALL", value = "all" },
                    { id = "drop_half", label_key = "detail_opt_drop_half", desc_key = "detail_opt_drop_half_desc",
                      thumb = "MCFV_THUMB_OPT_DROP_HALF", value = "half" },
                    { id = "drop_none", label_key = "detail_opt_drop_none", desc_key = "detail_opt_drop_none_desc",
                      thumb = "MCFV_THUMB_OPT_DROP_NONE", value = "none" },
                },
            },
-- 空间遮罩：闭合空间（scripts/blocks/mask.lua）是否盖成假岩层。
-- · 第一个选项 = 该组默认值（无人投票时取它）＝ 开启，保持原来的观感；
-- · value 是布尔值，由 scripts/vote/maskvote.lua 的 Grid.MaskVote.Apply 消费；
-- · 饥饿游戏没有这一组：那边由 Grid.Mode.PrepareMode 强制关闭（见下方 Hunger）。
            {
                id = "mask",
                label_key = "detail_group_mask",
                hint_key = "detail_group_mask_hint",
                thumb = "MCFV_THUMB_GROUP_MASK",
                options = {
                    { id = "mask_on", label_key = "detail_opt_mask_on", desc_key = "detail_opt_mask_on_desc",
                      thumb = "MCFV_THUMB_OPT_MASK_ON", value = true },
                    { id = "mask_off", label_key = "detail_opt_mask_off", desc_key = "detail_opt_mask_off_desc",
                      thumb = "MCFV_THUMB_OPT_MASK_OFF", value = false },
                },
            },
-- 连锁破坏（需求 2026-11-22 / 2026-11-23）：按住 F 白框预览，挖碎指向的矿石 /
-- 原木后连锁剩余同名方块（矿石要镐子，原木空手或斧头）。
-- · 第一个选项 = 该组默认值（无人投票时取它）＝ 开启（用户确认与遮罩组习惯一致）；
-- · value 是布尔值，由 scripts/vote/chainvote.lua 的 Grid.ChainVote.Apply 消费；
-- · 只有生存对抗有这一组：其它模式的 ApplyAll 不带 chain 键，应用器会强制写 false。
            {
                id = "chain",
                label_key = "detail_group_chain",
                hint_key = "detail_group_chain_hint",
                thumb = "MCFV_THUMB_GROUP_CHAIN",
                options = {
                    { id = "chain_on", label_key = "detail_opt_chain_on", desc_key = "detail_opt_chain_on_desc",
                      thumb = "MCFV_THUMB_OPT_CHAIN_ON", value = true },
                    { id = "chain_off", label_key = "detail_opt_chain_off", desc_key = "detail_opt_chain_off_desc",
                      thumb = "MCFV_THUMB_OPT_CHAIN_OFF", value = false },
                },
            },
        },
-- 饥饿游戏：死亡必定全掉（不投票），所以没有掉落组；
-- 地形固定丘陵、死亡不复活，也没有地形组和复活组。只留保护 + 毒圈 + 箱内物品数。
-- 同样没有空间遮罩组：需求要求饥饿游戏**必须关闭**空间遮罩，
-- 由 Grid.Mode.PrepareMode 每局强制下发 false（见下方 Hunger.SpaceMask）。
        hunger = {
            {
                id = "protect",
                label_key = "detail_group_protect",
                hint_key = "detail_group_protect_hint",
                thumb = "MCFV_THUMB_GROUP_PROTECT",
                options = {
                    { id = "p0", label_key = "detail_opt_p0", desc_key = "detail_opt_p0_desc",
                      thumb = "MCFV_THUMB_OPT_P0", value = 0 },
                    { id = "p5", label_key = "detail_opt_p5", desc_key = "detail_opt_p5_desc",
                      thumb = "MCFV_THUMB_OPT_P5", value = 5 },
                    { id = "p10", label_key = "detail_opt_p10", desc_key = "detail_opt_p10_desc",
                      thumb = "MCFV_THUMB_OPT_P10", value = 10 },
                    { id = "p15", label_key = "detail_opt_p15", desc_key = "detail_opt_p15_desc",
                      thumb = "MCFV_THUMB_OPT_P15", value = 15 },
                    { id = "p30", label_key = "detail_opt_p30", desc_key = "detail_opt_p30_desc",
                      thumb = "MCFV_THUMB_OPT_P30", value = 30 },
                },
            },
            {
                id = "zone",
                label_key = "detail_group_zone",
                hint_key = "detail_group_zone_hint",
                thumb = "MCFV_THUMB_GROUP_ZONE",
                options = {
-- ★ options[1] = 无人投票时的默认值（DV.Skip 取第一个）。阶段缩圈要把整段切成
-- 若干「静止 → 移动」，1 分钟根本放不下一个阶段，所以默认档放在 10 分钟。
                    { id = "zone_m10", label_key = "detail_opt_zone_m10", desc_key = "detail_opt_zone_m10_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M10", value = 10 },
                    { id = "zone_m1", label_key = "detail_opt_zone_m1", desc_key = "detail_opt_zone_m1_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M1", value = 1 },
                    { id = "zone_m5", label_key = "detail_opt_zone_m5", desc_key = "detail_opt_zone_m5_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M5", value = 5 },
                    { id = "zone_m15", label_key = "detail_opt_zone_m15", desc_key = "detail_opt_zone_m15_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M15", value = 15 },
                    { id = "zone_m20", label_key = "detail_opt_zone_m20", desc_key = "detail_opt_zone_m20_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M20", value = 20 },
                    { id = "zone_m25", label_key = "detail_opt_zone_m25", desc_key = "detail_opt_zone_m25_desc",
                      thumb = "MCFV_THUMB_OPT_ZONE_M25", value = 25 },
                },
            },
-- 箱子数量不再投票：由生成后的地图尺寸、可替换方块密度和 ChestDensityRatio 自动计算。
-- 箱子内物品数量：value 是档位键，参数在 Mode.config.Hunger.ChestItemTier[键]
-- （低 / 中 / 高 / 最高 / 极高）。组顺序：保护 / 毒圈 / 箱内物品数，共 3 组。
            {
                id = "chestitemcount",
                label_key = "detail_group_chestitemcount",
                hint_key = "detail_group_chestitemcount_hint",
                thumb = "MCFV_THUMB_GROUP_CHESTITEMCOUNT",
                options = {
                    { id = "ci_low", label_key = "detail_opt_ci_low", desc_key = "detail_opt_ci_low_desc",
                      thumb = "MCFV_THUMB_OPT_CI_LOW", value = "low" },
                    { id = "ci_mid", label_key = "detail_opt_ci_mid", desc_key = "detail_opt_ci_mid_desc",
                      thumb = "MCFV_THUMB_OPT_CI_MID", value = "mid" },
                    { id = "ci_high", label_key = "detail_opt_ci_high", desc_key = "detail_opt_ci_high_desc",
                      thumb = "MCFV_THUMB_OPT_CI_HIGH", value = "high" },
                    { id = "ci_max", label_key = "detail_opt_ci_max", desc_key = "detail_opt_ci_max_desc",
                      thumb = "MCFV_THUMB_OPT_CI_MAX", value = "max" },
                    { id = "ci_ultra", label_key = "detail_opt_ci_ultra", desc_key = "detail_opt_ci_ultra_desc",
                      thumb = "MCFV_THUMB_OPT_CI_ULTRA", value = "ultra" },
                },
            },
        },
-- 起床战争：详情轮 2 组 —— 岛屿数量 + 死亡经验处理。
-- 第 1 组 value = 本局生成的岛屿总数（含两端两座家岛）。
-- ★ 只列奇数档：奇数才有唯一一座"正中央岛"，资源环 1-2-3-2-1 才成立。
-- ★ 档位是否可用由 scripts/vote/detail.lua 的 DV.IslandCountOptions 调
-- Terrain.Source.IslandFits 按地图 X 轴宽度过滤，与生成端同一份公式。
-- ★ options[1].value 就是没人投票时的默认值（DV.Skip 取每组第一个选项）。
        bedwars = {
            {
                id = "islandcount",
                label_key = "mcf_vote_islandcount",
                hint_key = "mcf_vote_islandcount_hint",
                thumb = "MCFV_THUMB_GROUP_ISLANDS",
                options = {
                    { id = "islands_5", label_key = "mcf_vote_islands_5", desc_key = "mcf_vote_islands_5_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_5", value = 5 },
                    { id = "islands_7", label_key = "mcf_vote_islands_7", desc_key = "mcf_vote_islands_7_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_7", value = 7 },
                    { id = "islands_9", label_key = "mcf_vote_islands_9", desc_key = "mcf_vote_islands_9_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_9", value = 9 },
                    { id = "islands_11", label_key = "mcf_vote_islands_11", desc_key = "mcf_vote_islands_11_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_11", value = 11 },
                    { id = "islands_13", label_key = "mcf_vote_islands_13", desc_key = "mcf_vote_islands_13_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_13", value = 13 },
                    { id = "islands_15", label_key = "mcf_vote_islands_15", desc_key = "mcf_vote_islands_15_desc",
                      thumb = "MCFV_THUMB_OPT_ISLANDS_15", value = 15 },
                },
            },
-- 死亡经验处理（需求：保留 / 一半 / 全部）
-- value 直接写进 data.mcfBWDeathExp，由 scripts/bedwars/deathexp.lua 消费：
-- keep = 死亡后经验一分不少；
-- half = 死一半；all = 全掉 —— 掉的那部分**全部转移给击杀者**
-- （击杀者 = 死亡前 10 秒内最后一次打中他的玩家，见击中句柄）。
-- ★ 第一个选项 = 没人投票时的默认值（DV.Skip 取 options[1]）。
            {
                id = "deathexp",
                label_key = "mcf_vote_deathexp",
                hint_key = "mcf_vote_deathexp_hint",
                thumb = "MCFV_THUMB_GROUP_DEATHEXP",
                options = {
                    { id = "de_keep", label_key = "mcf_vote_de_keep",
                      desc_key = "mcf_vote_de_keep_desc",
                      thumb = "MCFV_THUMB_OPT_DE_KEEP", value = "keep" },
                    { id = "de_half", label_key = "mcf_vote_de_half",
                      desc_key = "mcf_vote_de_half_desc",
                      thumb = "MCFV_THUMB_OPT_DE_HALF", value = "half" },
                    { id = "de_all", label_key = "mcf_vote_de_all",
                      desc_key = "mcf_vote_de_all_desc",
                      thumb = "MCFV_THUMB_OPT_DE_ALL", value = "all" },
                },
            },
-- 空岛大小（详情轮第 3 组）：value = SizeTiers 的档位键。
-- ★ options[1] = 无人投票时的默认档。默认档 medium 排第一（保持现有手感），
-- 小 / 大 跟在后面 —— 顺序即展示顺序，也是平票时的优先级。
            {
                id = "islandsize",
                label_key = "mcf_vote_islandsize",
                hint_key = "mcf_vote_islandsize_hint",
                thumb = "MCFV_THUMB_GROUP_ISLANDSIZE",
                options = {
                    { id = "size_medium", label_key = "mcf_vote_size_medium",
                      desc_key = "mcf_vote_size_medium_desc",
                      thumb = "MCFV_THUMB_OPT_SIZE_MEDIUM", value = "medium" },
                    { id = "size_small", label_key = "mcf_vote_size_small",
                      desc_key = "mcf_vote_size_small_desc",
                      thumb = "MCFV_THUMB_OPT_SIZE_SMALL", value = "small" },
                    { id = "size_large", label_key = "mcf_vote_size_large",
                      desc_key = "mcf_vote_size_large_desc",
                      thumb = "MCFV_THUMB_OPT_SIZE_LARGE", value = "large" },
                },
            },
        },
-- 血月筑城：详情轮 6 组 —— 对局形态 / 目标波次 / 血月周期 / 备战时长 / 世界群系 / 难度。
-- options[1] 都是默认档（无人投票 / 平票时取第一个）。
        bloodmoon = {
            {
                id = "formation",
                label_key = "detail_group_formation",
                hint_key = "detail_group_formation_hint",
                thumb = "MCFV_THUMB_GROUP_FORMATION",
                options = {
                    { id = "coop", label_key = "detail_opt_coop", desc_key = "detail_opt_coop_desc",
                      thumb = "MCFV_THUMB_OPT_COOP", value = "coop" },
                    { id = "versus", label_key = "detail_opt_versus", desc_key = "detail_opt_versus_desc",
                      thumb = "MCFV_THUMB_OPT_VERSUS", value = "versus" },
                },
            },
            {
                id = "waves",
                label_key = "detail_group_waves",
                hint_key = "detail_group_waves_hint",
                thumb = "MCFV_THUMB_GROUP_WAVES",
                options = {
                    { id = "w10", label_key = "detail_opt_w10", desc_key = "detail_opt_w10_desc",
                      thumb = "MCFV_THUMB_OPT_W10", value = 10 },
                    { id = "w12", label_key = "detail_opt_w12", desc_key = "detail_opt_w12_desc",
                      thumb = "MCFV_THUMB_OPT_W12", value = 12 },
                    { id = "wendless", label_key = "detail_opt_wendless", desc_key = "detail_opt_wendless_desc",
                      thumb = "MCFV_THUMB_OPT_WENDLESS", value = 0 },
                },
            },
            {
                id = "bloodmoon",
                label_key = "detail_group_bloodmoon",
                hint_key = "detail_group_bloodmoon_hint",
                thumb = "MCFV_THUMB_GROUP_BLOODMOON",
                options = {
                    { id = "bm3", label_key = "detail_opt_bm3", desc_key = "detail_opt_bm3_desc",
                      thumb = "MCFV_THUMB_OPT_BM3", value = 3 },
                    { id = "bm5", label_key = "detail_opt_bm5", desc_key = "detail_opt_bm5_desc",
                      thumb = "MCFV_THUMB_OPT_BM5", value = 5 },
                    { id = "bm8", label_key = "detail_opt_bm8", desc_key = "detail_opt_bm8_desc",
                      thumb = "MCFV_THUMB_OPT_BM8", value = 8 },
                },
            },
            {
                id = "prep",
                label_key = "detail_group_prep",
                hint_key = "detail_group_prep_hint",
                thumb = "MCFV_THUMB_GROUP_PREP",
                options = {
                    { id = "prep2", label_key = "detail_opt_prep2", desc_key = "detail_opt_prep2_desc",
                      thumb = "MCFV_THUMB_OPT_PREP2", value = 120 },
                    { id = "prep3", label_key = "detail_opt_prep3", desc_key = "detail_opt_prep3_desc",
                      thumb = "MCFV_THUMB_OPT_PREP3", value = 180 },
                    { id = "prep5", label_key = "detail_opt_prep5", desc_key = "detail_opt_prep5_desc",
                      thumb = "MCFV_THUMB_OPT_PREP5", value = 300 },
                },
            },
            {
                id = "world",
                label_key = "detail_group_world",
                hint_key = "detail_group_world_hint",
                thumb = "MCFV_THUMB_GROUP_WORLD",
                options = {
                    { id = "world_random", label_key = "detail_opt_world_random", desc_key = "detail_opt_world_random_desc",
                      thumb = "MCFV_THUMB_OPT_WORLD_RANDOM", value = "random" },
                    { id = "world_classic", label_key = "detail_opt_world_classic", desc_key = "detail_opt_world_classic_desc",
                      thumb = "MCFV_THUMB_OPT_WORLD_CLASSIC", value = "classic" },
                    { id = "world_chaos", label_key = "detail_opt_world_chaos", desc_key = "detail_opt_world_chaos_desc",
                      thumb = "MCFV_THUMB_OPT_WORLD_CHAOS", value = "chaos" },
                },
            },
            {
                id = "difficulty",
                label_key = "detail_group_difficulty",
                hint_key = "detail_group_difficulty_hint",
                thumb = "MCFV_THUMB_GROUP_DIFFICULTY",
                options = {
                    { id = "easy", label_key = "detail_opt_diff_easy", desc_key = "detail_opt_diff_easy_desc",
                      thumb = "MCFV_THUMB_OPT_DIFF_EASY", value = "easy" },
                    { id = "normal", label_key = "detail_opt_diff_normal", desc_key = "detail_opt_diff_normal_desc",
                      thumb = "MCFV_THUMB_OPT_DIFF_NORMAL", value = "normal" },
                    { id = "hard", label_key = "detail_opt_diff_hard", desc_key = "detail_opt_diff_hard_desc",
                      thumb = "MCFV_THUMB_OPT_DIFF_HARD", value = "hard" },
                    { id = "extreme", label_key = "detail_opt_diff_extreme", desc_key = "detail_opt_diff_extreme_desc",
                      thumb = "MCFV_THUMB_OPT_DIFF_EXTREME", value = "extreme" },
                    { id = "doom", label_key = "detail_opt_diff_doom", desc_key = "detail_opt_diff_doom_desc",
                      thumb = "MCFV_THUMB_OPT_DIFF_DOOM", value = "doom" },
                },
            },
        },
    },
}
-- 血月筑城默认配置（详情未投 / 平票 / Alt+F 快速落地时使用）
Mode.config.Bloodmoon = {
    DefaultFormation = "coop",
    DefaultWaves = 10,
    DefaultBloodmoonEvery = 5,
    DefaultPrepSeconds = 180,
    DefaultWorld = "random",
    DefaultDifficulty = "normal",
}
-- 生存对抗配置
Mode.config.Survival = {
-- 地形组是否保留「地图地形」（原图，value = "map"）这一档。
-- false = 地形组只留丘陵三档（小 / 大 / 极端），本局一定按种子重新生成地形，
-- 默认档因此变成丘陵·小；改回 true 即恢复四档（含原图地形）。
    TerrainMapOption = false,
}
-- 饥饿游戏配置（收缩区 / 箱子 / 阵营）
Mode.config.Hunger = {
-- 阵营数：需求"玩家在地图随机分为 8 份"。实际按在线客户端分配，不足 8 人时
-- 仍按 8 方编号，多出来的方为空（无人）。
    Factions = 8,
-- 出生分区：需求"把地图分为 8 份，一共 8 个玩家分别复活在对应的 8 份区域"。
-- SpawnZones = 沿地图 X 轴把地图均分成几份（每名参战者占 1 份）
-- SpawnZoneInsetRatio = 区内可用区间相对"区宽"的内缩比例，避免贴边界出生
-- SpawnJitterRatio = 区内随机偏移幅度（占内缩后区宽的比例，0 = 区内固定中心）
-- 偏移比例由 H.Prepare 用引擎 GetRandomInteger 抽一次写进共同 data，
-- 全端后续只读这张表，不再各自摇随机（出生路径零哈希、零 RNG）。
    SpawnZones = 8,
    SpawnZoneInsetRatio = 0.12,
    SpawnJitterRatio = 0.60,
-- 出生点吸附地表时，判定"真地表"所需的最小连续实心格数（浮空平台 / 树冠会被跳过）
    SpawnGroundMinDepth = 3,
-- 空间遮罩（闭合空间盖成假岩层）在饥饿游戏里的开关。
-- ★ 需求原文："饥饿游戏必须关闭空间遮罩"。所以这里是 false，且**不是**投票项：
-- Grid.Mode.PrepareMode 每局强制下发关闭，Grid.MaskVote.Update 每物理帧自愈重推，
-- 任何残留的 data.mcfMaskEnabled / 赛季配置都盖不掉它。
-- 把它改成 true 就等于违反需求（保留这个键只是为了"万一以后需求变更"能一行撤销）。
    SpaceMask = false,
-- 收缩区：进入对局后多少秒开始缩、整体缩多久（分钟，来自 zone 组 value）
    StartDelaySeconds = 20,
    -- 结束半径占地图宽度的比例（0.08 = 只剩中间一小块）
    EndRadiusRatio = 0.08,
    -- 起始半径占地图宽度的比例
    StartRadiusRatio = 0.48,
-- 阶段性缩圈：整段收缩拆成 ZonePhases 个阶段，每阶段「先静止 → 再缓慢收缩」。
-- 阶段开始时发全体提示并停顿，之后边界才移动；一个阶段走完再进入下一阶段。
-- 全程总时长仍由 zone 组决定，三个约束共同决定手感：
-- · ZonePhasePauseSeconds    每阶段静止窗口的目标秒数（发提示、玩家读信息）
-- · ZonePhaseMoveMinSeconds  每阶段移动窗口的最小秒数（不够就把阶段数降下来）
-- · ZonePhasePauseMaxRatio   静止窗口最多占段长的比例（保证移动占大头）
-- 1 阶段 = 退化成旧的一直缩圈。
    ZonePhases = 5,
    ZonePhasePauseSeconds = 10,
    ZonePhaseMoveMinSeconds = 12,
    ZonePhasePauseMaxRatio = 0.40,
-- 收缩速度倍率：1 = 基准；0.5 = 边界移动速度减半（总行程不变，所以总时长翻倍）。
-- zone 组投票决定的是"基准时长"，这个倍率在它之上统一再放慢 / 加快，
-- 想整体更慢就调小，不用改投票档位。
    ZoneSpeedScale = 0.5,
-- 区外掉血：每两秒掉一血（25 帧 = 1 秒，所以 50 帧一次）
    DamageFrames = 50,
    Damage = 1,
-- 收缩中心随机：安全区中心 X 在允许范围内随机偏移（下限保证最小安全范围）
-- ZoneCenterJitter = 中心 X 可左右偏移的地图宽度比例（0 = 固定居中）
-- ZoneMinRadiusRatio = 最小安全范围（占地图宽度），最终半径不会小于它
    ZoneCenterJitter = 0.28,
    ZoneMinRadiusRatio = 0.06,
-- 兜底：详情投票链路没结算时，开局多少秒后自动建区、默认缩圈多少分钟。
-- （投票要房主开票 + 事件通道；单机 / 非房主 / 通道异常时永远不结算，
-- 没有这段兜底玩家看到的就是"圈不缩、也不掉血"。）
    AutoPrepareSeconds = 30,
    DefaultZoneMinutes = 10,
-- 毒圈外观：
-- stripes = 地图左右两边各一堵条纹墙，从边缘向中心收拢（默认）
-- circle = 旧的圆形收缩圈
    ZoneStyle = "stripes",
-- stripes 模式下，收缩结束时中间的安全走廊宽度（占地图宽度的比例）
    ZoneEndBandRatio = 0.10,
-- 条纹纹理：每条占 2 格，隔几格摆一条（2 = 上下相接的整面墙）
    ZoneStripeStepCells = 2,
-- 自然生成倍率：饥饿游戏里自然结构（村庄 / 地牢 / 矿井 / 遗迹）、
-- 水囊 / 岩浆池的生成概率与数量、树苗自然生成密度统一乘这个倍率。
-- 0.5 = 全部砍半；1 = 与其它模式一致。
    NatureScale = 0.5,
-- 地图方块总数硬上限：地形厚度先按「预算 / 列数」均分，
-- 结构 / 箱子等增量写入再由 Blocks 的预算闸门兜底，绝不超过这个数。
    MaxMapBlocks = 9000,
-- 地形本身可占的预算比例（余量留给自然结构 / 箱子，避免它们被闸门整段截断）
    TerrainBudgetShare = 0.92,
-- 箱子：从全图可替换方块中确定性随机抽样，数量随地图尺寸与实际方块密度变化。
    ChestEnabled = true,
-- 目标数 = 地图总格数 × 可替换方块密度 × ChestDensityRatio。
-- 因为“总格数 × 密度”就是可替换方块数，等价于每 1 / ChestDensityRatio 个方块约一个箱子。
-- 默认 0.02 = 约每 50 个可替换方块一个箱子；不设固定总数或地表/地下配额。
    ChestDensityRatio = 0.02,
-- 箱子容量（27 = 原版单箱）
    ChestSlots = 27,
-- 内容生成：先随机“物品种类数”（即占几个格子），再逐个随机物品、随机数量
    ChestItemCountMin = 3,
    ChestItemCountMax = 8,
-- 箱子内物品数量档位（详情投票 chestitemcount 组的 value 就是这里的键）。
-- 每档给"一箱里放几种物品"的随机区间 [ChestItemCountMin, ChestItemCountMax]，
-- 以及每种物品的堆叠区间 [ChestStackMin, ChestStackMax]。
-- 注意上限受箱子容量 ChestSlots（27）约束，超出的部分会被夹回 27。
    ChestItemTierDefault = "high",
    ChestItemTier = {
        low = {
            ChestItemCountMin = 2,
            ChestItemCountMax = 3,
            ChestStackMin = 1,
            ChestStackMax = 3,
        },
        mid = {
            ChestItemCountMin = 3,
            ChestItemCountMax = 5,
            ChestStackMin = 1,
            ChestStackMax = 5,
        },
        high = {
            ChestItemCountMin = 4,
            ChestItemCountMax = 8,
            ChestStackMin = 1,
            ChestStackMax = 8,
        },
        max = {
            ChestItemCountMin = 6,
            ChestItemCountMax = 14,
            ChestStackMin = 2,
            ChestStackMax = 16,
        },
        ultra = {
            ChestItemCountMin = 10,
            ChestItemCountMax = 27,
            ChestStackMin = 3,
            ChestStackMax = 64,
        },
    },
-- 没在 ChestLoot 里单独写数量区间时，用这个全局区间
    ChestStackMin = 1,
    ChestStackMax = 4,
-- 物品黑名单：随机选物品时永远跳过（名字 -> true；也兼容数组写法）。
-- 基岩必须在这里：箱子是直接替换目标方块生成的，若随机池里出现基岩，
-- 开出来的物品里就会带一块“挖不掉的基岩”，所以默认永远排除。
-- 例：即使把 { "bedrock", 1, 1 } 写进下面的 ChestLoot，也会在这里被过滤掉。
    ChestLootBlacklist = {
        bedrock = true,
    },
-- 箱子战利品池：{ "物品名", min, max } 或 { item = "物品名", min = , max = }。
-- 留空 = 使用物品注册表里的**全部物品**（需求：所有物品都能随机生成，
-- 只排除 ChestLootBlacklist 里的基岩）。池按物品名排序，全端同序 → 同步；
-- 堆叠区间取全局 ChestStackMin/Max，开箱时再按各物品自身堆叠上限收敛
-- （工具/护具 maxStack=1，每个箱子最多 1 件）。
-- 想改成手工精选池：往这张表里填条目即可，填了就不再走注册表全量。
-- 注册表不可用时退回代码里的内置池。
    ChestLoot = {},
}
-- 起床战争配置（空岛布局 + 床 + 岛屿数量投票 + 资源岛）
-- ★ X 轴一律只给"相对地图列数的最低保障"或"绝对格数"，具体布局由
-- scripts/bedwars/layout.lua 用同一份公式一次算完（投票端 / 生成端共用）。
-- 这样地图变宽变窄都不用改生成代码，也不会出现"投票能选、开局放不下"。
Mode.config.BedWars = {
-- 详情投票已启用：第一轮 bedwars 卡片可投，第二轮只投岛屿数量一组。
    DetailVoteEnabled = true,
-- 床所在行 = rows * BedYRatio + 确定性抖动（占 rows 的比例）
    BedYRatio = 0.55,
-- ★ 高度抖动：按比例掷出后再夹到 ±HeightJitterMaxBlocks 格内（用户反馈：
-- 大地图上比例抖动放大成十几格的上下起伏，受不了）。现在任何地图尺寸下
-- 岛与岛的高度差都有硬上限，典型地图只剩 ±1~2 格小幅起伏。
    BedYJitter = 0.015,
    HeightJitterMaxBlocks = 2,
-- ★ 床坐在地表上方的那一格：bedRow = topRow + up（up = mcf_api_GetUpSign()）。
-- 与旧代码「topRow = bedRow + up」方向相反 —— 旧写法会把床埋进土里。
    TerrainYOffsetFromBed = 1,
-- 岛宽：按「可用宽度 / 岛数」反推，再夹在 [Min, Max] 之间。
-- Min 是硬下限：地图太窄就把高岛数档位在投票里禁掉，不缩岛。
-- ★ 下面这四个字段 = "空岛大小"投票 medium 档的基准值；本局实际值由投票档位
-- （SizeTiers，见下）在生成端覆盖 —— 改这里等于改默认档。
-- ★ 这组字段只作用于野岛（资源岛）；家岛（初始岛屿）宽度用
-- "本文件基础值"独立拟合，大小投票不影响它（用户需求）。
-- 空岛整体加大 —— 旧上限 14 在实测地图（列数 71~172）上
-- 几乎总是生效的那一档，岛宽被死死压在 14 格；现在放到 18（大档 24）。
    IslandWidthMin = 6,
    IslandWidthMax = 18,
    IslandGapRatio = 0.03,
    IslandGapMin = 3,
-- **中央岛必须比其它所有岛都大**，而且"其它空岛离中岛太近"。
-- · CenterWidthBonus = 中央岛宽度加成（格）：中央岛 = 野岛骨架宽 + 本值，
-- 还会被家岛宽度上限兜住（家岛恒 ≤ 中央岛 - 1），所以它永远是全图最大的岛。
-- 这个加成在 Terrain.Source.IslandWidthFor 的容量账里已经扣掉 ——
-- 投票端显示的"可选岛数"与生成端严格一致，不会选了却铺不下。
-- 5 → 7：家岛一起加大后仍然严格比家岛大 2 格（家岛 ≤ 中央岛 - 1）。
-- · CenterGapWeight = 中央岛两侧虚空相对"普通岛间虚空"的倍率：
-- 1.0 = 一样宽；1.5 = 中央岛两侧比别处宽一半（当前需求）。
-- 生成端的左半定位按 ((总虚空) / (普通段数 + 本倍率)) 解出普通虚空 g，
-- 中央岛两侧就是 g × 本值 —— 余量全部落到中央岛两侧，它周围始终最空。
-- 地图太窄时会自动压缩普通虚空（下限 1 格），不会把岛挤在一起。
    CenterWidthBonus = 7,
    CenterGapWeight = 1.5,
-- "空岛大小"投票档位表：投票值是档位键，生成端把整组字段合进生效配置。
-- 小 = 窄岛 + 宽间隙，大 = 宽岛 + 窄间隙（可用宽度固定，两头一起动效果才明显）。
-- ★ medium 档必须与上面四个字段保持一致，别只改一边。
-- 三档一起上调（旧值 4/8、6/14、8/20 → 现在 4/10、6/18、8/24）。
    SizeTierDefault = "medium",
    SizeTiers = {
        small  = { IslandWidthMin = 4,  IslandWidthMax = 10, IslandGapRatio = 0.040, IslandGapMin = 4 },
        medium = { IslandWidthMin = 6,  IslandWidthMax = 18, IslandGapRatio = 0.030, IslandGapMin = 3 },
        large  = { IslandWidthMin = 8,  IslandWidthMax = 24, IslandGapRatio = 0.022, IslandGapMin = 2 },
    },
-- ★ 家岛（两端带床的初始空岛）宽度 = 基础配置拟合宽 + HomeWidthBonus，
-- 夹到 [IslandWidthMin+1, IslandWidthMax+HomeWidthBonus]，不随大小投票变化；
-- 另外恒 ≤ 中央岛宽 - 1（中央岛必须是最大的岛，见 CenterWidthBonus）。
-- 家岛（出生岛）再加大 —— 实测小地图（列数 71 / 7 岛）上
-- 基础拟合宽只有 6 格，加 3 = 9 格宽、平台只有 7 格，两个人加床 / 商店 /
-- 落矿点根本转不开身（用户反馈"活动空间太小"）。3 → 5 之后同一张图
-- 家岛 11 格宽（平台跟着 PlateauMinCols 一起变宽，见 Nature 段）。
-- ★ 家岛加大是从"岛间虚空"里匀出来的：容量账按物理最小虚空（1 格）兜一次底，
-- 见 terrain/source.lua 的 IslandWidthFor —— 否则投票端会把"其实铺得下"
-- 的岛数档位误禁掉（用户那张图正好卡在 7 岛的临界点上）。
-- ★ 野岛宽度抖动同时收到 ±1（Nature.WidthJitter）：家岛变宽后，左半区域
-- 在"两座野岛都抖到最宽"的极端情况下会正好顶到中央岛（0 格虚空、
-- 两岛连成一片）。抖动收窄 1 格就把这段余量换回来了，岛形依然有随机感。
    HomeWidthBonus = 5,
-- ★ 家岛贴边：距地图左右边界的格数（需求：尽量靠近地图最小/最大 X）。
-- 0 = 完全贴边。旧的 IslandEdgeMargin / IslandEdgeRatio 已废弃
-- （IslandMetrics 改读 HomeEdgeMargin），字段保留只为老配置兼容。
    HomeEdgeMargin = 0,
    IslandEdgeMargin = 3,
    IslandEdgeRatio = 0.02,
-- ★ 岛体厚度 = 岛宽 * IslandDepthRatio，夹在 [Min, Max]。
-- 厚度必须明显小于宽度，否则就是"高柱"而不是"空岛"。
    IslandDepthRatio = 0.55,
    IslandDepthMin = 5,
    IslandDepthMax = 8,
-- 锥形底：最外那一列只保留这么多格（草 + 土 + 1 层石），岛心最深
    IslandEdgeDepthMin = 3,
-- 默认岛屿总数（含两端家岛），也是岛屿数量投票首档
    DefaultIslandCount = 5,
-- 可选档位：全是奇数 —— 奇数才有唯一一座"正中央岛"，四级资源环才对称成立。
-- 实际可用档位由地图 X 轴宽度过滤（scripts/vote/detail.lua）。
    IslandCountOptions = { 5, 7, 9, 11, 13, 15 },
-- 需求：起床战争死亡后固定 15 秒复活（不走详情投票）
    RespawnSeconds = 15,
-- 复活点整体向上偏移 N 格，玩家从空中落回地面复活。
-- 背景：① 历史上家岛的出生点正好压在床上（床碰撞体只占下半格），贴地瞬移会
-- 把人塞进方块里被挤压致死；② 出生点现在已经改到**岛心**（不再挨着床 /
-- 床下那两格基岩，见 scripts/mode/bedwars.lua 的 SpawnPointFor），但玩家
-- 完全可以在岛心盖方块 —— 从空中落下仍然是"落点被占住"最稳的兜底。
-- 3 = 抬高 3 格；0 = 关闭，退回原来的贴地复活。
-- 只在"真正复活那一步"生效（vitals/05_actor_sync.lua 的 SettleRespawn，
-- 在 SettleOnGround 之后再加），**不写进 BW.SpawnPointFor** —— 那张表
-- 还被出生点登记表 / 保护区 3x3 几何复用。
    RespawnLiftCells = 3,
-- TNT 最多同时持有 N 个，超过的部分每 N 帧销毁一次。
-- 购买侧的硬上限在 config/bedwars_shop.lua 的 SKU.maxHold（同为 1），
-- 这里是"背包被别的途径塞爆"时的兜底清扫，见 scripts/bedwars/limits.lua。
-- TntLimitFrames：清扫间隔（帧），25 帧 = 1 秒。
    TntLimit = 1,
    TntLimitFrames = 25,
-- 需求：起床战争禁用合成（背包 2x2 / 工作台 3x3 / 右键工作台 全部禁止）。
-- 想放开的局把它改成 false 即可，判定只在 Grid.BedWars.CraftBlocked 一处。
    CraftDisabled = true,
-- 起床战争里**禁用床的临时复活点** —— 右键床不再登记出生点，
-- 死亡后一律回本队家岛的统一出生点（判定见 scripts/blocks/bed_spawn.lua 的 Enabled）。
-- 想恢复"右键床保存出生点"就把它改成 false。
    BedSpawnDisabled = true,
-- **取消**起床战争里"床 / 出生点 3x3 范围内不许放方块"的限制。
-- "删除起床战争模式中床 3x3 范围内不可放置方块的限制，
-- 不需要 3x3 范围内不能放置方块的判定。"
-- · false = 当前值：整条 3x3 判定不生效 —— 玩家可以贴着床、落矿点、
-- 商店村民盖防御（守着床位搭方块本来就是起床战争的核心玩法）。
-- 判定恒返回"允许"，连 data.mcfBWProtect 都不再建表，
-- 生成期与每帧都没有额外开销。
-- · true = 恢复旧行为：玩家初始点 / 物资生成点 / 村民位置，各自的 3x3
-- 区域内禁止放置方块与倒液体。半径 = ProtectZoneRadius
-- （1 → 3x3，2 → 5x5，依次类推，上限 8，防止一改就封岛）；
-- 中心格在 PostGenerate 的共同帧里按同一套几何公式算好写进
-- data.mcfBWProtect，放置判定统一走 Grid.BedWars.PlaceBlocked
-- （本地预检 / 共同落地 / 床两格 / 桶倾倒四处共用同一份表，
-- 各端结论必然一致）。判定与建表代码整段保留，改回 true 即复活。
    ProtectZoneEnabled = false,
    ProtectZoneRadius = 1,
-- 起床战争死亡后**清空背包且不产生掉落物**（护甲栏照旧保留）。
-- "clear" 是死亡掉落档位的第四个值：全清 + 零掉落，见 scripts/player/sync.lua 的
-- N.DropDeath 与 scripts/vote/deathdrop.lua 的 MODES。
-- false = 回到"死亡全掉"的旧行为。
    DeathClearNoDrop = true,
-- ★ 拆床字幕（屏幕中上方那行大字）的位置与时长 / 淡出：
-- · BedDownSubtitleYRatio = 控件顶边距屏幕顶部的比例（0.05~0.95）。
-- 0.30 = 屏幕上方 30% 处，落在血条 / 快捷栏之上，不会被挡住。
-- 想要更靠上就改小（0.20），更靠下就改大（0.40）。
-- · BedDownSubtitleLiftPixels = 在比例定位之上**再向上抬多少像素**。
-- 在比例定位之上再向上抬的像素数，默认 100。
-- 用绝对像素而不是改比例：任何分辨率下抬升量都是同一个值，不会漂。
-- 0 = 只按比例定位（退回旧行为）；夹在 0 ~ 2000 之间。
-- · BedDownSubtitleSeconds = 整条字幕显示多久（秒），默认 7。
-- · BedDownSubtitleFadeSeconds = 末尾淡出时长（秒），默认 1.8。
-- 淡出由 scripts/mode/bedwars.lua 的 SetControlAlpha 逐帧降 alpha 实现；
-- 写 0 = 不淡出（到点直接消失）。
-- · BedDownSubtitleStyle = 字幕字号样式："auto"（默认）| "Title" | "Heading" | "Normal"。
-- auto：先按文案估算宽度，超过"屏幕宽 × BedDownSubtitleMaxRatio"就用 Heading
-- （小一号），实测宽度发现还是超了会再降一次 —— 俄语那种长句子本来横跨整个
-- 屏幕，现在自动变小。写死成 "Title" 就是以前的大字行为。
-- · BedDownSubtitleMaxRatio = 自动换小样式的阈值（屏幕宽的比例），默认 0.78。
-- 数字越小越容易换小（0.6 更激进）；夹在 0.3 ~ 1.2 之间。
    BedDownSubtitleYRatio = 0.30,
    BedDownSubtitleLiftPixels = 100,
    BedDownSubtitleSeconds = 7,
    BedDownSubtitleFadeSeconds = 1.8,
    BedDownSubtitleStyle = "auto",
    BedDownSubtitleMaxRatio = 0.78,
-- 需求：每 25 帧检查一次背包，把铁 / 金 / 钻石 / 绿宝石自动换成经验。
-- 25 帧 = 1 秒（Forts 固定 25 帧/秒）；价值表见 config/experience.lua 的 Values。
    InventoryConvertFrames = 25,
-- 起床战争**启用方块破坏**，但泥土 / 草方块 / 床一律不许破坏。
-- true = 允许破坏任意方块，泥土 / 草方块 / 床除外（当前行为）
-- false = 退回旧行为：只允许破坏羊毛、床与床围深板岩（其它方块是地图骨架，拆掉就掉虚空）
-- 判据只有一处：Grid.BedWars.BreakRule；爆炸另走 Blocks.Remove 的
-- block.break 钩子（Grid.BedWars.OnBlockBreak），两条路共用同一份规则。
    BreakEnabled = true,
-- 起床战争里**石头类方块不许破坏**（玩家手动挖不动、
-- TNT / 火焰弹也炸不动）。覆盖范围 = category rock / ore **减去豁免名单**：
-- 石头 / 圆石 / 基岩 / 各种矿石（含深层矿石）继续保护；
-- ★ 深板岩系（deepslate / deepslate_top / cobbled_deepslate）与黑曜石
-- 已按需求**放行**：都能挖。名单只有一处：
-- scripts/mode/bedwars/04_decorate_rules.lua 的 STONE_PROTECT_EXEMPT。
-- （爆破是另一回事：放行只解掉这里的政策门，爆炸还有独立抗性门 ——
--  深板岩抗性 6.0 能被 TNT 炸掉，黑曜石抗性 1200.0 仍然炸不动。）
-- 判据只有一处：Grid.BedWars.StoneProtected（break 与 explosion 共用）。
-- false = 放开全部石头类，退回"只有泥土 / 草方块 / 床受保护"的旧行为。
    ProtectStone = true,
-- 床的破坏提示（挖不动时弹的 HUD 提示）颜色改为**可配置**，
-- 默认白色；改这里即可换色。
-- 格式 { R, G, B, A }，各 0..255；A = 不透明度（255 = 不透明）。
-- ★ 这张表同时管起床战争的所有 HUD 提示（拒绝破坏那一条走同一个弹窗）。
    ToastColor = { 255, 255, 255, 255 },
-- **床被打掉的居中大字提示**（AddTextControl 那条，
-- 不是上面的 HUD 弹窗）颜色 = **红色，但不要鲜红**。
-- "将床被破坏的提示改为红色而非鲜红色"。
-- · 现值 (200,0,0) = 正红：够醒目、和白字提示区分得开，又不刺眼；
-- 别写 (255,0,0) 那种鲜红 —— 那正是用户不要的。
-- 格式 { R, G, B, A }，各 0..255；A = 不透明度（255 = 不透明）。
    BedDownSubtitleColor = { 200, 0, 0, 255 },
-- 已废弃：旧开关（只允许破坏羊毛、床与床围深板岩）。保留只为老配置兼容，
-- 真正生效的是上面的 BreakEnabled（false 时才等价于旧行为）。
    BreakOnlyWoolAndBeds = true,
-- ★ 掉进虚空 = 触底即死：网格外的格子是实心碰撞（rig/control.lua 的
-- SolidHeight），人物理上掉不出网格、只会停在网格底边的"虚拟地板"上，
-- 旧 VoidMarginCells（底边下方 40 格）永远触发不了。
-- 现在的判定：脚底离网格底边不足 VoidTouchCells 格 = 站在虚拟地板上
-- 直接判虚空死亡（走 HurtLocal "void"，无视护甲/保护，接 15 秒复活）。
    VoidTouchCells = 0.25,
-- 已废弃：不再被读取，保留只为老配置兼容
    VoidMarginCells = 40,
-- ★ 初始只生成这两座带床的家岛（最左 / 最右各一座）；其它颜色床仍保留给玩家自己放
    HomeBedColors = { "blue", "red" },
-- 床颜色全表（16 色物品 / 方块注册表不动，这里仅作兼容保留）
    BedColors = {
        "red", "blue", "green", "yellow", "orange", "cyan", "purple", "pink",
        "white", "black", "brown", "gray", "light_blue", "light_gray",
        "lime", "magenta",
    },
-- 资源发生器：一类岛只出一种矿（纯产出），profile 名 == 资源名，
-- 由 Terrain.Source.IslandResourceFor 按四级环分配（1铁-2金-3钻-4绿）：
-- 两端家岛 = iron、副岛外带 = gold / 内带 = diamond、
-- 中央岛 = emerald（岛数 ≤ 5 时是 diamond）。7 岛 = 1-2-3-4-3-2-1，
-- 9 岛 = 1-2-2-3-4-3-2-2-1。
-- 守卫：生物模块"主动索敌 + 攻击 + 穿护甲"的开关。
-- false = 只有家岛的两个商店村民（默认）；true = 每座非家岛再站一只守卫。
    Guard = {
        Enabled = false,
        Def = "guard",
    },
-- ★ 产出节奏（用户反馈"铁金钻绿宝石生成太快了"）：
-- IntervalFrames 的单位是物理帧，Forts 固定 25 帧/秒，所以除以 25 就是秒。
-- 旧值 30/45/70/80 帧 = 1.2/1.8/2.8/3.2 秒一个 —— 开局半分钟就能把整套
-- 装备买满，完全没有"挖矿换装备"的节奏。现在按"越低级的矿越快"重排：
-- 铁 5 秒 → 铺路 / 买羊毛的主力，保持够用
-- 金 10 秒 → 中期装备的门槛
-- 钻 20 秒 → 高级装备，要等
-- 绿 30 秒 → 只有 7 岛以上的中央岛才产，压最慢
-- 想整体再快 / 再慢，只改这四个数字即可（其它代码全部读这里）。
    DropProfiles = {
        iron = { item = "iron_ingot", IntervalFrames = 125 },
        gold = { item = "gold_ingot", IntervalFrames = 250 },
        diamond = { item = "diamond", IntervalFrames = 500 },
        emerald = { item = "emerald", IntervalFrames = 750 },
    },
-- "波动高度"投票档位表：HeightSpread / EdgeDropMax 覆盖 Nature 的同名字段
-- （显式值压过 Level 预设），BedYJitter 覆盖顶层字段。家岛和它的镜像
-- 伙伴共用同一次掷骰，两队始终同高 —— 档位再高公平性也不受影响。
-- ★ 高度投票已移除，每局固定套 HeightTierDefault 档。所有比例都按"用户反馈
-- 起伏太大"整体下调，且生成端把换算后的偏移夹到 ±HeightJitterMaxBlocks
-- 格内 —— 比例只在小地图上拉开档位差距，大地图一律被上限兜住。
-- ★ medium 档 = Nature medium 预设 + BedYJitter 0.015 的现值。
    HeightTierDefault = "medium",
    HeightTiers = {
        light  = { HeightSpread = 0.01, BedYJitter = 0.01, EdgeDropMax = 1 },
        medium = { HeightSpread = 0.015, BedYJitter = 0.015, EdgeDropMax = 2 },
        strong = { HeightSpread = 0.04, BedYJitter = 0.03, EdgeDropMax = 3 },
    },
-- ★ 空岛自然化（需求：现在每座岛一模一样，要生成得自然一点、有混乱性）。
-- 左右两半严格镜像（蓝红公平）：岛对 (i, n+1-i) 只为左侧岛掷随机数，
-- 右侧岛复用镜像值，所以随机消耗减半且形状必然对称。
-- Level 是三档预设；下面任何一项只要显式写了数值就覆盖预设值。
-- light ≈ 各幅度减半，只打破"复制粘贴"感；
-- medium = 默认（下述数值即 medium 档基准值）；
-- strong ≈ 幅度 ×1.5，岛更崎岖、碎石迷你岛更多。
    Nature = {
        Level = "medium",
    -- 每岛宽度相对骨架宽的抖动（± 格，镜像伙伴同宽；仍夹在 [IslandWidthMin, Max]）
    -- 2 → 1。家岛加宽（HomeWidthBonus 3→5）之后，左半区域在
    -- "两座野岛都抖到最宽"时会正好顶满、中央岛两侧虚空归零；收窄 1 格
    -- 就把这段余量换回来（见 terrain/source.lua 左半定位的 g 计算）。
        WidthJitter = 1,
    -- 资源岛床行额外高度离散（占 rows 比例；家岛固定用 BedYJitter 保公平；
    -- 生成端还会夹到 ±HeightJitterMaxBlocks 格内，见 source.lua 床行计算）
        HeightSpread = 0.015,
    -- 岛心平坦区最少列数：家岛额外 +1（床在岛心后退 2~3 格，床头必须是平地）；
    -- 平台整体加宽（5 → 9）—— 出生岛 / 资源岛都要有能转身的
    -- 平地（用户反馈"活动空间太小"）。pad = max(2, floor((本值-1)/2))：
    -- 5 → pad 2（家岛 3）；9 → pad 4（家岛 5），家岛平顶因此 11 列宽。
    -- 村民 / 铁发生器现在按"平台前缘"落位（mode/bedwars.lua 的 FlatRange），
    -- 不再固定"岛心前 5/6 格"，平台变宽后它们自动跟着前移。
        PlateauMinCols = 9,
    -- 边缘台阶：两侧列相对平台最多下沉格数（只降不升，保证床/村民不进土）
        EdgeDropMax = 2,
    -- 底部锯齿：每列厚度噪声幅度（格）+ 平滑一遍，不会一格一格乱跳
        BottomJitter = 1,
    -- 钟乳尖刺：中段列概率长出 1..SpikeDepth 格的尖刺
        SpikeChance = 0.20,
        SpikeDepth = 2,
    -- 每岛随机锥形指数范围：小 = 胖墩圆润，大 = 尖锐收底
        AsymPowMin = 1.0,
        AsymPowMax = 2.2,
    -- 岛底悬浮碎石：每岛 DebrisMin..DebrisMax 块，宽 1-2 列、悬在岛底下方
        DebrisMin = 1,
        DebrisMax = 3,
    -- 间隙迷你踏脚岛：概率 + 间隙最少要多宽才放（两侧仍各留虚空）
        MiniIsleChance = 0.5,
        MiniIsleMinGap = 4,
    -- 树木装饰：原木柱 + 树叶团，只种在平台外的台阶列（不挡床/村民/出生点），
    -- 岛宽不足 MinIslandWidth 不种。床战只能拆羊毛和床，树是拆不掉的装饰。
        Trees = {
            Enabled = true,
            HomeCount = 1,      -- 每座家岛固定棵数（镜像位置）
            WildMin = 0,        -- 资源/中央岛随机棵数下限/上限（镜像对复用）
            WildMax = 2,
            TrunkMin = 3,       -- 树干高度范围（格）
            TrunkMax = 4,
            MinIslandWidth = 7,
        },
    },
}
-- 模式锁定模组表（哪些标记模组激活时锁定哪个模式的唯一真源）：
-- · key = 模式 id（必须出现在上面 Modes 表里且未被 disabled）；
-- · value = 候选名数组，开局投票阶段用 ModActive 逐个探测，命中即把本局
-- 锁定为该模式，跳过整段模式投票（直接进详情投票）。
-- · 候选名规则（引擎注册 id 全小写）：本地开发 = 模组文件夹名的小写形态
-- 优先，再补磁盘真实大小写兜底；上创意工坊后把工坊编号字符串追加进数组
-- （参考 config/inventory.lua 的 BonusStartItemsMod = "3776674378" 写法）。
-- · 多个锁定模组同时激活时按上面 Modes 表顺序取第一个命中的（确定性优先级）。
-- · 消费方：scripts/vote/vote.lua 的 Vote.LockedMode（在 MCF_ModeVoteOpen
-- 共同事件里探测，各端结论一致）。
Mode.config.LockMods = {
    bedwars = {
        "_mcf_lock_bedwars",   -- 本地开发文件夹（引擎小写注册 id）
        "_MCF_lock_bedwars",   -- 磁盘真实大小写兜底
        "3837201321",
    },
    -- hunger = { "_mcf_lock_hunger", "_MCF_lock_hunger" }, -- 以后新增锁定模组照抄这两行
    -- survival = { "_mcf_lock_survival", "_MCF_lock_survival" },
}
