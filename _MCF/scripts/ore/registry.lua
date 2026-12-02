-- ore/registry.lua —— 矿物登记表（重写）
Ore.registry = {}  -- 每种矿一条（浅层/深层两个方块都记在这一条里）
Ore.byName = {}  -- 方块名 -> { id, name, kind, deep }
Ore.isOreId = {}  -- 方块 id -> true（透视模块每帧要问，别翻表）
-- 登记表：8 种矿 × 2 个方块 + 远古残骸（补全下界合金链）
local ORES = {
    {
        kind = "coal", tier = 1,
-- 煤/铜/铁大幅提升；钻石/远古残骸概率+最少脉数大幅提升
        share = 10.0, veinMin = 21, veinMax = 46, bias = 0.25, depthPref = "shallow", minVeins = 6,
        shallow = { id = 10, name = "coal_ore", sprite = "MCF_ORE_COAL", hardness = 3.0, resistance = 3.0,
            drop = { item = "coal", count = {1, 2} } },
        deep    = { id = 20, name = "deepslate_coal_ore", sprite = "MCF_ORE_DEEPSLATE_COAL", hardness = 4.5, resistance = 3.0,
            drop = { item = "coal", count = {1, 2} } },
    },
    {
        kind = "copper", tier = 1,
        share = 8.5, veinMin = 17, veinMax = 38, bias = 0.30, depthPref = "shallow", minVeins = 6,
        shallow = { id = 11, name = "copper_ore", sprite = "MCF_ORE_COPPER", hardness = 3.0, resistance = 3.0,
            drop = { item = "raw_copper", count = {2, 5} } },
        deep    = { id = 21, name = "deepslate_copper_ore", sprite = "MCF_ORE_DEEPSLATE_COPPER", hardness = 4.5, resistance = 3.0,
            drop = { item = "raw_copper", count = {2, 5} } },
    },
    {
        kind = "iron", tier = 2,
        share = 10.5, veinMin = 16, veinMax = 36, bias = 0.15, depthPref = "shallow", minVeins = 8,
        shallow = { id = 12, name = "iron_ore", sprite = "MCF_ORE_IRON", hardness = 3.0, resistance = 3.0,
            drop = { item = "raw_iron", count = {1, 2} } },
        deep    = { id = 22, name = "deepslate_iron_ore", sprite = "MCF_ORE_DEEPSLATE_IRON", hardness = 4.5, resistance = 3.0,
            drop = { item = "raw_iron", count = {1, 2} } },
    },
-- 改前这一条的数值：share 0.45 / veinMin 5 / veinMax 12 / 没写 minVeins（吃全局 3）
-- 对比同表的稀有矿：钻石 share 2.2 + minVeins 12、远古残骸 share 1.0 + minVeins 8
-- ⇒ 按"share 占岩层体积的百分比"算，钻石的配额是黄金的 4.9 倍、
-- 残骸是 2.2 倍，连脉数下限都比黄金高（12/8 vs 3）。
-- 玩家感受完全对得上，不是错觉。
-- 标定口径：黄金在原版里本来就比钻石、远古残骸常见得多（钻石是"稀有"档），
-- 所以让它落在"稀有矿里最富"的位置：
-- share 0.45 → 2.60（仍远低于煤 10 / 铜 8.5 / 铁 10.5，不会盖过常见矿）
-- veinMin/veinMax 5~12 → 6~14（脉稍大一点，挖到一条更有收获）
-- minVeins = 10（新增；小图上不会再被压成"只有 3 条"）
-- 推演（岩层 2 万格、scale=1 时）：黄金约 58 条脉 / 520 格，
-- 钻石约 38 条 / 320 格，远古残骸约 30 条 / 80 格 ⇒ 黄金 > 钻石 > 残骸。
-- bias 0.70 保持（越靠近基岩越密，和原版一致的"深层更富"手感）。
    {
        kind = "gold", tier = 3,
        share = 2.60, veinMin = 6, veinMax = 14, bias = 0.70, minVeins = 10,
        shallow = { id = 13, name = "gold_ore", sprite = "MCF_ORE_GOLD", hardness = 3.0, resistance = 3.0,
            drop = { item = "raw_gold", count = {1, 2} } },
        deep    = { id = 23, name = "deepslate_gold_ore", sprite = "MCF_ORE_DEEPSLATE_GOLD", hardness = 4.5, resistance = 3.0,
            drop = { item = "raw_gold", count = {1, 2} } },
    },
    {
-- 红石：2026-11 需求"数量增多"（TNT 配方一个 8 红石，消耗大）：
-- share 0.95 → 2.5（≈2.6 倍），脉 6-14 → 8-18，最少脉数 4（原来吃全局 3）。
-- 2026-12 需求"再翻两倍"：share 2.5 → 5.0、最少脉数 4 → 8。
-- 只抬配额不抬脉长 —— 多出来的量体现在"脉更多"，单条脉大小不变。
-- 总 share 相应超了 config/ore.lua 的旧上限 36，MaxFillPercent 同步 40。
        kind = "redstone", tier = 3,
        share = 5.00, veinMin = 8, veinMax = 18, bias = 0.85, minVeins = 8,
        shallow = { id = 14, name = "redstone_ore", sprite = "MCF_ORE_REDSTONE", hardness = 3.0, resistance = 3.0,
            drop = { item = "redstone", count = {4, 5} } },
        deep    = { id = 24, name = "deepslate_redstone_ore", sprite = "MCF_ORE_DEEPSLATE_REDSTONE", hardness = 4.5, resistance = 3.0,
            drop = { item = "redstone", count = {4, 5} } },
    },
    {
        kind = "lapis", tier = 3,
        share = 0.45, veinMin = 5, veinMax = 12, bias = 0.90,
        shallow = { id = 15, name = "lapis_ore", sprite = "MCF_ORE_LAPIS", hardness = 3.0, resistance = 3.0,
            drop = { item = "lapis_lazuli", count = {4, 9} } },
        deep    = { id = 25, name = "deepslate_lapis_ore", sprite = "MCF_ORE_DEEPSLATE_LAPIS", hardness = 4.5, resistance = 3.0,
            drop = { item = "lapis_lazuli", count = {4, 9} } },
    },
    {
-- 钻石：深板岩整层都有（bias 0.1），离基岩顶留 5 格
        kind = "diamond", tier = 3,
        share = 1.60, veinMin = 6, veinMax = 12, bias = 0.10, clearance = 5, deepOnly = true, minVeins = 8,
        shallow = { id = 16, name = "diamond_ore", sprite = "MCF_ORE_DIAMOND", hardness = 3.0, resistance = 3.0,
            drop = { item = "diamond", count = {1, 1} } },
        deep    = { id = 26, name = "deepslate_diamond_ore", sprite = "MCF_ORE_DEEPSLATE_DIAMOND", hardness = 4.5, resistance = 3.0,
            drop = { item = "diamond", count = {1, 1} } },
    },
    {
        kind = "emerald", tier = 3,
        share = 0.24, veinMin = 4, veinMax = 8, bias = 0.55, clearance = 3,
        shallow = { id = 17, name = "emerald_ore", sprite = "MCF_ORE_EMERALD", hardness = 3.0, resistance = 3.0,
            drop = { item = "emerald", count = {1, 1} } },
        deep    = { id = 27, name = "deepslate_emerald_ore", sprite = "MCF_ORE_DEEPSLATE_EMERALD", hardness = 4.5, resistance = 3.0,
            drop = { item = "emerald", count = {1, 1} } },
    },
-- 远古残骸（需求 2026-11-22）：主世界不再生成下界合金链，整条目移除。
-- 方块本体仍由 _MCF_nether/config/blocks.lua 经 mcf_blocks_register -> Blocks.AutoRegister
-- 注册（同名幂等，数值与本文件旧值一致：硬度 30 / 抗性 1200 / 镐 / tier 5）；
-- 下界维度照常在 _MCF_nether/config/dim.lua 的 blobs 里按名字撒 ancient_debris。
}
local failedLogged = {}  -- kind -> true（注册失败日志每进程只打一次）
-- 把矿物登记成方块；每种矿一条 entry 进 Ore.registry
function Ore.Setup()
    for _, k in ipairs(ORES) do
        local entry = {
            kind = k.kind,
            share = tonumber(k.share) or 0,
-- 每种矿自己的最少脉数（nil = 用全局 Config.MinVeins）
            minVeins = tonumber(k.minVeins),
            veinMin = math.max(1, math.floor(tonumber(k.veinMin) or 2)),
            veinMax = math.max(1, math.floor(tonumber(k.veinMax) or 3)),
            bias = tonumber(k.bias) or 0,
            clearance = math.max(0, math.floor(tonumber(k.clearance) or 0)),
            deepOnly = k.deepOnly == true,
-- 偏好哪一层：nil = 两层均分，"shallow" = 偏石头层，"deep" = 偏深板岩
            depthPref = (k.depthPref == "shallow" or k.depthPref == "deep") and k.depthPref or nil,
            shallow = k.shallow,
            deep = k.deep,
        }
        if entry.veinMax < entry.veinMin then entry.veinMax = entry.veinMin end
        local registered = 0
        for _, spec in ipairs({ k.shallow, k.deep }) do
            local isDeep = (spec == k.deep)
-- 用 AutoRegister 自动排号：固定号会被运行期注册占掉（实机出现 id=48 撞车导致
-- ancient_debris 注册失败）。同名幂等，返回既有 id；返回 0 才算注册失败。
            local newId = Blocks.AutoRegister({
                name = spec.name,
                sprite = spec.sprite,
                hardness = spec.hardness,
                resistance = spec.resistance,
-- 音效分组：浅层矿跟石头一样，深层矿跟深板岩一样
                material = isDeep and "deepslate" or "stone",
-- 掉落物：矿石 -> 物品（方块系统登记，物品系统同步）
-- 挖掘：矿一律用镐，不同矿种要求的最低镐等级不同
                tool = "pickaxe",
                tier = tonumber(k.tier) or 1,
                drop = spec.drop,
            })
            -- ★ 回写运行时 id：generate.lua 的 GrowBlob / 统计表直接读 kind.shallow.id /
            --   kind.deep.id。只登记进 Ore.byName 不改这里，生成器会拿 ORE 表里的旧固定号
            --   （10..27 / 48）去 Place —— AutoRegister 早已把这些号换成新段，结果是
            --   byId 查不到（placeFail 上千），48 还会撞上 water_f1 把矿写错成水。
            spec.id = newId
            if newId ~= 0 then
                Ore.byName[spec.name] = {
                    id = newId, name = spec.name, kind = k.kind, deep = isDeep,
                }
                Ore.isOreId[newId] = true
                registered = registered + 1
            end
        end
        if registered > 0 then
            Ore.registry[#Ore.registry + 1] = entry
        elseif not failedLogged[k.kind] then
            failedLogged[k.kind] = true
            Util.LogBoth("[MCF.Ore] register failed kind=" .. tostring(k.kind),
                L"[MCF] 矿物注册失败 kind=", tostring(k.kind))
        end
    end
    return #Ore.registry
end
-- 已注册矿种数量（不是方块数：一种矿算一条）
function Ore.Count()
    return #Ore.registry
end
-- 按 name 找矿种参数（脚本/调试用）
function Ore.KindOf(name)
    local block = Ore.byName[name]
    if block == nil then return nil end
    for _, entry in ipairs(Ore.registry) do
        if entry.kind == block.kind then return entry end
    end
    return nil
end
Ore.Setup()
