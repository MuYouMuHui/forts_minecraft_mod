-- scripts/vote/preset.lua —— 跳过投票预设（沙盒 / Skirmish 调试用）
-- 链路：本机按键 -> Grid.Preset.Request -> SendEventLater("MCF_PresetSkip")
--       -> 根 script.lua 的 MCF_PresetSkip -> Grid.Preset.Apply
-- 只在共同事件里写 data：全端同帧落地，种子按 round 推导，不碰共享随机池。
Grid = Grid or {}
Grid.Preset = Grid.Preset or {}
local P = Grid.Preset
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
local function ToInt(value)
    local n = math.floor(tonumber(value) or 0)
    if n < 0 then n = 0 end
    return n
end
-- 预设表：detail 的键与值直接沿用详情投票选项的 value，喂给 Grid.DetailVote.ApplyAll。
P.DEFS = {
    survival = {
        mode = "survival",
        title = "生存对抗",
        titleEn = "Survival",
-- chain = true（需求 2026-11-22）：alt+a 预设加载默认把连锁破坏投票落为开。
-- terrain = "wave_extreme"（需求 2026-11-23）：alt+a 预设改为高起伏地形（丘陵·极端，落差 34%）。
        detail = { terrain = "wave_extreme", protect = 0, respawn = 5, drop = "all", mask = false, chain = true },
    },
    hunger = {
        mode = "hunger",
        title = "饥饿游戏",
        titleEn = "Hunger Games",
        detail = { terrain = "hunger_hills", protect = 0, zone = 1, chestitemcount = "ultra" },
    },
    bedwars = {
        mode = "bedwars",
        title = "起床战争",
        titleEn = "Bed Wars",
        detail = { terrain = "skyisland", islandcount = 5, deathexp = "all", islandsize = "large" },
    },
-- 血月筑城预设（Alt+F）：对抗形态 / 10 波 / 每 5 波血月 / 180 秒备战 / 普通难度
-- 群系组已整组移除：detail 里不再写 world，地形按模式默认值走
    bloodmoon = {
        mode = "bloodmoon",
        title = "血月筑城",
        titleEn = "Bloodmoon Siege",
        detail = { formation = "versus", waves = 10, bloodmoon = 5, prep = 180,
            difficulty = "normal" },
    },
}
-- 种子只跟 round 走：同一局在任何机器上算出同一组值
local function SeedOf(round)
    return 1 + (round * 251 + 7) % 65520
end
local function PhaseDone(owner, fallback)
    if type(owner) == "table" and type(owner.PHASE_DONE) == "string" then
        return owner.PHASE_DONE
    end
    return fallback
end
local function Toast(text)
    local colour = nil
    if type(Colour) == "function" then
        local okC, c = MCF_Invoke(Colour, 255, 236, 170, 255)
        if okC then colour = c end
    end
    -- ★ 只走窄接口：Util.ToWide 产出的是 UTF-16LE 的普通 Lua 字符串，
    --   不是引擎的 lua_WChar*，喂给 DynamicUI_ShowW 会让 DUI 的
    --   SetControlTextW 报 bad argument #3（日志里的动态 UI 报错就是这条）。
    --   MCF_DynamicUI_ShowW 内部现在也做了降级，但这里直接走窄路更省事。
    if type(MCF_DynamicUI_Show) == "function" then
        local body = tostring(text or "")
        if type(Util) == "table" and type(Util.Ascii) == "function" then
            local okA, ascii = MCF_Invoke(Util.Ascii, body)
            if okA and type(ascii) == "string" then body = ascii end
        end
        MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_PRESET", body, 3, colour)
        return
    end
    if type(MCF_DynamicUI_ShowW) ~= "function" then return end
    local body = text
    if type(Util) == "table" and type(Util.ToWide) == "function" then
        local ok, wide = MCF_Invoke(Util.ToWide, text)
        if ok and type(wide) == "string" then body = wide end
    end
    MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", "MCF_PRESET", body, 3, colour)
end
-- 该模式是否已被配置临时禁用
local function ModeDisabled(id)
    if type(Vote) == "table" and type(Vote.OptionDisabled) == "function" then
        local ok, off = MCF_Invoke(Vote.OptionDisabled, id)
        return ok and off == true
    end
    return false
end
-- 落地：把两轮投票都写成已结算，再走同一条 ApplyAll 应用链
function P.Apply(id)
    data = data or {}
    local key = tostring(id or "")
    local def = P.DEFS[key]
    if def == nil then return false end
    if ModeDisabled(def.mode) then
        LogBoth("preset rejected: mode disabled: " .. tostring(def.mode))
        return false
    end
    local frame = ToInt(data.mcfFrame)
    -- 预设也占一局：局号不前进的话种子永远不变，地形 / 主题每局都抽到同一份
    local round = ToInt(data.mcfWorldCount) + 1
    data.mcfWorldCount = round
    local seed = SeedOf(round)
    local terrainSeed, oreSeed = seed, seed
    if type(Vote) == "table" and type(Vote.DeriveSeeds) == "function" then
        local ok, t, o = MCF_Invoke(Vote.DeriveSeeds, seed)
        if ok and tonumber(t) ~= nil then terrainSeed = t end
        if ok and tonumber(o) ~= nil then oreSeed = o end
    end
    data.mcfModeVote = {
        phase = PhaseDone(Vote, "done"), round = round, votes = {}, eligible = {},
        startFrame = frame, endFrame = frame, result = def.mode,
        globalSeed = seed, terrainSeed = terrainSeed, oreSeed = oreSeed,
    }
    data.mcfMode = def.mode
    local detail = {}
    local k, v
    for k, v in pairs(def.detail) do detail[k] = v end
    data.mcfDetail = detail
    data.mcfDetailVote = {
        phase = PhaseDone(Grid.DetailVote, "done"), round = round, votes = {}, eligible = {},
        startFrame = frame, endFrame = frame, results = {}, counts = {},
    }
    -- 与详情投票结算同一条应用链；模式硬规则在最后覆盖（饥饿关遮罩、床战固定复活）
    if type(Grid.DetailVote) == "table" and type(Grid.DetailVote.ApplyAll) == "function" then
        MCF_Invoke(Grid.DetailVote.ApplyAll, detail, frame)
    end
    LogBoth("preset applied: " .. key .. " mode=" .. def.mode .. " seed=" .. seed)
    -- 上屏：中文取整句宽字符（toast_preset_<id>），其它语言保留英文
    local fallback = "preset applied: " .. tostring(def.titleEn or def.mode)
    if type(MCF_DuiToast) == "function" then
        MCF_DuiToast("toast_preset_" .. key, "MCF_PRESET", fallback, 3, nil)
    else
        Toast(fallback)
    end
    return true
end
-- 本机触发：只做闸门检查与事件排队，真正的写入在 MCF_PresetSkip 里
function P.Request(id)
    local key = tostring(id or "")
    if P.DEFS[key] == nil then return false end
    if ModeDisabled(P.DEFS[key].mode) then
        LogBoth("preset rejected: mode disabled: " .. tostring(P.DEFS[key].mode))
        return false
    end
    if type(McfDebugKeysAllowed) == "function" then
        local ok, allowed = MCF_Invoke(McfDebugKeysAllowed)
        if not ok or allowed ~= true then return false end
    end
    if type(Grid.Api) ~= "table" or type(Grid.Api.SendEventLater) ~= "function" then
        return false
    end
    Grid.Api.SendEventLater("MCF_PresetSkip", key, MCF_Target("_mcf"))
    LogBoth("preset requested: " .. key)
    return true
end
return P
