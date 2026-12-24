-- config/mob_spawn.lua —— 自然刷新权重（昼夜 / 血月筑城，纯数据）
-- 权重含义：每个补刷新间隔（GAP_FRAMES）累积一次权重，整数部分转化为本批尝试生成的个数；
-- 小数部分留到下一间隔继续累积，因此 0.5 = 两间隔一只、3 = 每间隔三只。
MCFMobSpawnConfig = {
    DayAnimalWeight = 1.0,       -- 白天动物刷新权重 / daytime animal weight
    DayMonsterWeight = 1.0,      -- 白天怪物刷新权重 / daytime monster weight
    NightAnimalWeight = 0.0,     -- 夜晚动物刷新权重（0 = 停止自然刷新）/ nighttime animal weight
    NightMonsterMul = 10.0,      -- 夜晚怪物权重 = 白天怪物权重 × 该倍率 / night monster multiplier
    NightSpawnAnywhere = true,   -- 夜晚怪物可在任意实心方块顶面刷新（白天仍只认岩石 / 矿物）/ night anywhere spawn
    NightThreshold = 0.5,        -- 黑夜程度达到该值算夜晚（0-1）/ darkness threshold for night
    BloodmoonNightWeight = 3.0,  -- 血月筑城夜晚权重公式里的"夜晚权重"/ bloodmoon formula night weight
    BloodmoonCoef = 0.1,         -- 血月筑城权重公式系数（×0.1）/ bloodmoon formula coefficient
    BloodmoonDifficultyOffset = { -- 血月筑城难度偏移（困难 = 3 倍）/ bloodmoon difficulty offsets
        easy = 1.0,
        normal = 2.0,
        hard = 3.0,
        extreme = 4.0,
        doom = 5.0,
    },
    MaxBatchPerTick = 10,        -- 单次补刷新最多尝试生成的怪物数 / max spawn attempts per interval
    MaxCredit = 10.0,            -- 小数权重的累积上限，避免长时间卡上限后一次爆发 / max stored credit
    BloodmoonSurvivalSpawn = false, -- 血月筑城是否叠加普通生存怪物的自然刷怪（false = 只刷血月导演刷的怪）/ survival spawner in bloodmoon
}
