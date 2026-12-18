-- scripts/mobs/spawn_rules.lua —— 自然刷新权重规则（昼夜 / 血月筑城）
-- 只做纯查询：不写 data、不调随机、不改共享状态，房主与客机都可安全调用。
MCFMobSpawnRules = MCFMobSpawnRules or {}
local R = MCFMobSpawnRules
-- 配置缺项时的兜底值（与 config/mob_spawn.lua 保持一致）
local DEFAULTS = {
    DayAnimalWeight = 1.0,
    DayMonsterWeight = 1.0,
    NightAnimalWeight = 0.0,
    NightMonsterMul = 10.0,
    NightSpawnAnywhere = true,
    NightThreshold = 0.5,
    BloodmoonNightWeight = 3.0,
    BloodmoonCoef = 0.1,
    MaxBatchPerTick = 10,
    MaxCredit = 10.0,
}
-- 血月筑城难度偏移兜底（困难 3 倍）
local DEFAULT_DIFFICULTY_OFFSET = { easy = 1.0, normal = 2.0, hard = 3.0, extreme = 4.0, doom = 5.0 }
-- 读配置表（每次现读，方便热改配置）
local function Cfg()
    if type(MCFMobSpawnConfig) == "table" then return MCFMobSpawnConfig end
    return DEFAULTS
end
-- 读数值配置项
local function Num(key, fallback)
    local v = tonumber(Cfg()[key])
    if v == nil then v = tonumber(DEFAULTS[key]) or 0 end
    if v == nil then v = fallback or 0 end
    return v
end
-- 安全调用本模组接口
local function Invoke(fn, ...)
    if type(MCF_Invoke) == "function" then return MCF_Invoke(fn, ...) end
    if type(fn) ~= "function" then return false, nil end
    local ok, a, b = pcall(fn, ...)
    return ok, a, b
end
-- 当前模式 id（读不到时按生存模式）
function R.ModeId()
    if type(Grid) == "table" and type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local ok, mode = Invoke(Grid.Mode.Current)
        if ok and type(mode) == "string" and mode ~= "" then return mode end
    end
    return "survival"
end
-- 血月筑城共享状态（不创建表）
function R.BloodmoonState()
    if type(data) == "table" and type(data.mcfBloodmoon) == "table" then return data.mcfBloodmoon end
    return nil
end
-- 当前是否夜晚：血月筑城按自身阶段，其它模式按黑夜机制的黑夜程度
function R.IsNight(frame)
    local mode = R.ModeId()
    if mode == "bloodmoon" then
        local st = R.BloodmoonState()
        local phase = (type(st) == "table") and st.phase or nil
        return (phase == "night" or phase == "bloodmoon"), mode, st
    end
    local threshold = Num("NightThreshold", 0.5)
    local d = 0
    if type(MCFNight) == "table" and type(MCFNight.DarknessFor) == "function" then
        local ok, got = Invoke(MCFNight.DarknessFor, frame)
        if ok and tonumber(got) ~= nil then d = tonumber(got) end
    end
    return d >= threshold, mode, nil
end
-- 血月筑城当前难度（状态里没有时退回详情投票 / 默认值）
function R.BloodmoonDifficulty(st)
    if type(st) == "table" and type(st.difficulty) == "string" and st.difficulty ~= "" then return st.difficulty end
    if type(data) == "table" and type(data.mcfDetail) == "table" then
        local d = data.mcfDetail.difficulty
        if type(d) == "string" and d ~= "" then return d end
    end
    return "normal"
end
-- 难度偏移（困难 = 3 倍）
function R.DifficultyOffset(diff)
    local key = tostring(diff or "normal")
    local cfg = Cfg()
    local tbl = (type(cfg.BloodmoonDifficultyOffset) == "table") and cfg.BloodmoonDifficultyOffset or DEFAULT_DIFFICULTY_OFFSET
    local v = tonumber(tbl[key])
    if v == nil then v = tonumber(DEFAULT_DIFFICULTY_OFFSET[key]) end
    if v == nil then v = tonumber(DEFAULT_DIFFICULTY_OFFSET.normal) or 2.0 end
    return v
end
-- 血月筑城夜晚权重：当前天数 × 夜晚权重 × 难度偏移 × 系数
function R.BloodmoonWeight(st)
    local day = (type(st) == "table") and tonumber(st.night) or 1
    day = math.max(1, math.floor(day or 1))
    local diff = R.BloodmoonDifficulty(st)
    local offset = R.DifficultyOffset(diff)
    local w = day * Num("BloodmoonNightWeight", 3.0) * offset * Num("BloodmoonCoef", 0.1)
    return w, { day = day, difficulty = diff, offset = offset }
end
-- 怪物刷新权重：白天正常；夜晚普通模式按 NightMonsterMul（默认 10 倍）；血月筑城夜晚按天数公式
function R.MonsterWeight(frame)
    local night, mode, st = R.IsNight(frame)
    local base = Num("DayMonsterWeight", 1.0)
    if not night then return base, false, mode, "day" end
    if mode == "bloodmoon" then
        local w, info = R.BloodmoonWeight(st)
        return w, true, mode, "bloodmoon", info
    end
    return base * Num("NightMonsterMul", 10.0), true, mode, "night"
end
-- 动物刷新权重：白天正常；夜晚为 0（停止自然刷新）
function R.AnimalWeight(frame)
    local night, mode = R.IsNight(frame)
    if night then return Num("NightAnimalWeight", 0.0), true, mode end
    return Num("DayAnimalWeight", 1.0), false, mode
end
-- 夜晚怪物是否允许任意实心方块顶面刷新
function R.SpawnAnywhere(frame)
    local night = R.IsNight(frame)
    if not night then return false end
    local cfg = Cfg()
    if cfg.NightSpawnAnywhere == false then return false end
    return true
end
-- 单次补刷新最多尝试数
function R.MaxBatch()
    local n = math.floor(Num("MaxBatchPerTick", 10))
    if n < 1 then n = 1 end
    return n
end
-- 小数权重累积上限
function R.MaxCredit()
    local n = Num("MaxCredit", 10.0)
    if n < 1 then n = 1 end
    return n
end
return R
