-- config/experience.lua —— 起床战争经验系统（纯数据，无逻辑依赖）
-- 闭环：岛屿持续生成铁锭 / 金锭 / 钻石 / 绿宝石掉落物 → 拾取加经验并**直接加等级** →
-- 村民商店用**等级（Lv）**结算（购买时从 data.mcfLevel 扣，整数等级）→ 经验条 UI + 收集 / 升级音效。
-- ★ data.mcfLevel 是商店货币（铁 +1 / 金 +10 / 钻石 +100 / 绿宝石 +200）；
-- data.mcfXP 仍记录"可被击杀转移"的经验点，但商店不再扣它。
-- LevelGain = false 时才回到"累计经验 mcfTotalXP 按 Thresholds 推导等级"的老算法。
Grid = Grid or {}
Grid.ExpConfig = {
-- 总开关：false = 整套经验 / 商店 / 掉落发生器静默
    Enabled = true,
    -- 半径单位为格，速度单位为格/秒；显示预算不限制共同实体数。
    Orbs = { Radius = 3, ContactRadius = 0.4, MinSpeed = 0.65, MaxSpeed = 2.25,
        MaxStepCells = 0.08, LifetimeFrames = 3000, StepFrames = 1, Precision = 16, ReplayWindow = 252,
        ViewFrames = 4, ViewLimit = 160, Size = 32, Z = -165,
-- 下落物理：重力（格/秒²）、终端速度（格/秒）、落地后球心离方块表面的高度（格）。
-- 与掉落物（981 世界单位/秒² ≈ 7.7 格/秒²，终端 350 单位 ≈ 2.7 格/秒）同量级，
-- 球落地看得见过程又不至于在空中飘。RestOffsetCells = Size 的一半 / 128。
        Gravity = 8, MaxFallCells = 3, RestOffsetCells = 0.125 },
-- 掉落物物品名 -> 经验价值（只用于 mcfXP / 累计经验与死亡转移，商店按等级结算）
-- 绿宝石只在"岛屿数 > 5"的局里由中央岛产出（见 Terrain.Source.IslandResourceFor）
    Values = {
        iron_ingot = 1,
        gold_ingot = 10,
        diamond = 100,
        emerald = 200,
    },
-- 这四种矿**直接提升经验等级**，不再等累计经验慢慢爬阈值。
-- LevelGain = true ⇒ 每拾取一颗就按 LevelValues 直接加等级；
-- LevelGain = false ⇒ 回到老算法（等级由 Thresholds 按累计经验推导）。
    LevelGain = true,
    LevelValues = {
        iron_ingot = 1,
        gold_ingot = 10,
        diamond = 100,
        emerald = 200,
    },
-- 只有空岛发生器产出的掉落物才兑换经验（key 前缀）
    DropKeyPrefix = "bw_",
-- 兑换箱（用户需求）：只能**手持右键**兑换成自己的对应经验；
-- 不再支持"丢在地上由队友拾取"的经验转移通道。
-- 岛屿掉落物（bw_ 前缀）的兑换结算在 actions_sync 的 ApplyPickup：
-- 必须和"从地上认领那颗掉落物"在同一个共同帧里完成，否则就是刷物品的口子。
-- exp = 经验点（mcfXP / 死亡转移用），level = 直加等级（商店货币）。
-- 铁箱 = 10 级（等价 10 铁）· 金箱 = 50（5 金）· 钻箱 = 100（1 钻）· 绿箱 = 200（1 绿）
-- 右键结算在 scripts/throwables.lua
-- （token 幂等去重，一组 N 个箱子 = N 倍；只在床战 data.mcfMode == "bedwars" 生效）。
    ChestExchange = {
        chest_iron    = { exp = 10,  level = 10  },
        chest_gold    = { exp = 50,  level = 50  },
        chest_diamond = { exp = 100, level = 100 },
        chest_emerald = { exp = 200, level = 200 },
    },
-- 升级阈值：累计经验 >= Thresholds[i] 时等级 = i；表越长等级上限越高
-- ★ 只在 LevelGain = false（老算法）时用；LevelGain = true 时等级是拾取直加。
    Thresholds = { 0, 50, 150, 350, 700, 1200, 2000 },
-- 首次生成掉落物的帧号（Forts 固定 25 帧 / 秒）
    FirstDropFrame = 25,
-- 掉落物最长保留帧数，超时由物品系统自行回收
    MaxDropsPerIsland = 12,
-- 经验条：需求「与《我的世界》相同的布局」——
-- 紧贴快捷栏正上方、宽度等于快捷栏、条上只居中显示等级数字。
-- 所以这里不再写死屏幕坐标，宽 / 位置全部由快捷栏几何推出
-- （见 scripts/bedwars/experience.lua 的 HotbarGeom）。
    Bar = {
-- 条高（像素）：原版经验条 5px，快捷栏 scale=2 时 10px 正好是 2 倍观感
        height = 10,
-- 条底边距快捷栏顶边多少像素（原版是紧贴着快捷栏上沿）
        gapAboveHotbar = 2,
-- LevelGain 模式下的条填充口径：每多少级走满一圈（level 1 → 0%，
-- level 1+levelsPerLoop → 又回到 0%）。等级是直加的，没有"本级经验"可画，
-- 用这个"每 10 级一轮"的刻度让条至少一直在动。
        levelsPerLoop = 10,
-- 等级数字底边距条顶边多少像素
        levelTextGap = 4,
-- 等级数字样式 / 颜色（原版是亮绿色）
        levelTextStyle = "Normal",
        levelTextColour = { r = 130, g = 255, b = 70, a = 255 },
-- 控件 z：同一层里 **数值越大越靠前**（和 HUD 图标同一个坐标系，
-- 图标在 z=2）。所以 条底 < 条填充 < 等级数字 必须逐级加 1 ——
        z = -90,
    },
-- 矿物经验：破坏这些方块时按种子随机掉经验球（数量 = [min,max] 点，原版口径）。
-- 铁 / 金 / 铜挖取不给经验（原版也是冶炼才给）；经验球 = xp_ 前缀掉落。
    OreXP = {
        coal_ore = { 0, 2 }, deepslate_coal_ore = { 0, 2 },
        diamond_ore = { 3, 7 }, deepslate_diamond_ore = { 3, 7 },
        emerald_ore = { 3, 7 }, deepslate_emerald_ore = { 3, 7 },
        lapis_ore = { 2, 5 }, deepslate_lapis_ore = { 2, 5 },
        redstone_ore = { 1, 5 }, deepslate_redstone_ore = { 1, 5 },
        nether_quartz_ore = { 2, 5 },
        nether_gold_ore = { 0, 1 },
    },
-- 击杀经验（用户需求）：打死生物 / 动物掉经验球，key 是实体 id（def.id），值是点数区间。
-- 点数由 mobs.LootStep 用确定性哈希取（各端同一只掉同样的点），不写这项就不掉。
    KillXP = {
        monster_zombie = { 2, 4 },
        monster_skeleton = { 2, 4 },
        monster_creeper = { 2, 4 },
        monster_spider = { 2, 4 },
        monster_piglin = { 3, 6 },
        monster_zombified_piglin = { 4, 6 },
        iron_golem = { 3, 5 },
        animal_cow = { 1, 3 },
        animal_pig = { 1, 3 },
        animal_sheep = { 1, 3 },
        animal_chicken = { 1, 2 },
    },
-- 生存 / 饥饿经验条开关：等级由《我的世界》公式从 data.mcfXP 推导（下方函数）。
-- 床战局保持"等级直加 / 商店货币 mcfLevel"口径，两者互不影响。
    SurvivalBar = true,
}
-- 《我的世界》经验公式：升级所需点数（0-15 级 2L+7；16-30 级 5L²-51L+161；
-- 31 级起 9L²-158L+222）。LevelFromTotal / TotalForLevel 互为正反算，纯函数无状态。
local function ExpStepCost(level)
    if level < 15 then return 2 * level + 7 end
    if level < 30 then return 5 * level * level - 51 * level + 161 end
    return 9 * level * level - 158 * level + 222
end
function Grid.ExpLevelFromTotal(total)
    local pool = math.max(0, math.floor(tonumber(total) or 0))
    local level, rest = 0, pool
    while rest >= ExpStepCost(level) and level < 1000 do
        rest = rest - ExpStepCost(level)
        level = level + 1
    end
    return level, rest
end
function Grid.ExpTotalForLevel(level)
    local target = math.max(0, math.floor(tonumber(level) or 0))
    local total = 0
    for step = 0, target - 1 do total = total + ExpStepCost(step) end
    return total
end
