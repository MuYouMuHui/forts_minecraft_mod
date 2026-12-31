-- scripts/bedwars/traps.lua —— 起床战争基地防御陷阱（村民商店「陷阱」页）
-- 购买一次永久布防在本队家岛，敌方进入区域触发后进入冷却，冷却结束可再次自动触发（不消耗陷阱）。
-- 推进：在引擎同步物理帧 T.Update 里只读共同 data 的位置与冷却帧，各端同一帧判定、同一帧写入冷却，确定一致。
-- 纯本机表现（音效 / 特效 / 提示）不写共享 data，也不依赖异步 Outbox 延迟包，风暴吹飞同帧立即生效。
Grid = Grid or {}
Grid.BedWarsTraps = {}
local T = Grid.BedWarsTraps
local FPS = 25
local KIND_ORDER = { "fatigue", "storm", "weakness", "slowness" } -- 固定遍历次序，禁用 pairs
local EFFECT_KEYS = {
    weakness = "potion_weakness",
    slowness = "potion_slowness_iv",
}
-- 冷却秒数默认值（配置在 config/bedwars_shop.lua 的 team_trap.cooldown 覆盖）
local DEFAULT_COOLDOWN = { fatigue = 12, storm = 8, weakness = 12, slowness = 10 }
local ZONE_KEYS = { verticalBelow = 12, verticalAbove = 30, extraMargin = 4 }
-- 队伍边统一 1 / 2（与 BW.TeamSlot 同口径）：奇数引擎队伍 -> 1（home=1 蓝岛），偶数 -> 2（home=2 红岛）
local function SideOf(teamId)
    local t = tonumber(teamId)
    if t == nil or t ~= t or t <= 0 then return nil end
    t = math.floor(t)
    return (t % 2 == 1) and 1 or 2
end
T.SideOf = SideOf
local function CfgOf()
    local cfg = Grid.BedWarsShopConfig
    return type(cfg) == "table" and cfg.Traps or {}
end
local function SideBucket(side, create)
    if type(side) ~= "number" or type(data) ~= "table" then return nil end
    if type(data.mcfBWTraps) ~= "table" then
        if not create then return nil end
        data.mcfBWTraps = {}
    end
    local k = tostring(side)
    local b = data.mcfBWTraps[k]
    if type(b) ~= "table" and create then
        b = {}
        data.mcfBWTraps[k] = b
    end
    return b
end
local function NowFrame()
    return math.floor(tonumber(type(data) == "table" and data.mcfFrame) or 0)
end
local function CooldownFramesOf(kind, entry)
    local sec = tonumber(entry and entry.cooldown)
    if sec == nil then sec = DEFAULT_COOLDOWN[kind] or 10 end
    if sec < 1 then sec = 1 end
    return math.floor(sec * FPS + 0.5)
end
-- 查询某边某陷阱是否已购买布防（永久布防，冷却期间也算已布防）
function T.IsActive(side, kind)
    local b = SideBucket(side, false)
    return (b ~= nil and type(b[kind]) == "table") == true
end
-- 剩余冷却帧（未布防或已就绪返回 0；商店 tooltip 和限购提示共用）
function T.CooldownLeft(side, kind)
    local b = SideBucket(side, false)
    local entry = (b ~= nil) and b[kind] or nil
    if type(entry) ~= "table" then return 0 end
    local left = (tonumber(entry.cooldownUntil) or 0) - NowFrame()
    return (left > 0) and math.floor(left) or 0
end
-- 取某边家岛：side 1 -> home=1（蓝队），side 2 -> home=2（红队）
local function IslandForSide(side)
    side = tonumber(side)
    if side ~= 1 and side ~= 2 then return nil end
    local BW = Grid.BedWars
    if type(BW) ~= "table" or type(BW.Islands) ~= "function" then return nil end
    local list = BW.Islands()
    for i = 1, #list do
        if type(list[i]) == "table" and tonumber(list[i].home) == side then return list[i] end
    end
    return nil
end
-- 陷阱区域（世界坐标）：以家岛列范围 [colMin, colMax] 为基础矩形，外加边缘扩展与竖直容差
-- 用平台矩形而不是单点圆，避免岛上台阶高差或岛边房间因离圆心略远而漏触发。
local function ZoneOfSide(side)
    local island = IslandForSide(side)
    if island == nil then return nil end
    local gg = Grid.Grid
    local unit = (gg and tonumber(gg.cellSize)) or 128
    local originX = (gg and tonumber(gg.originX)) or 0
    local originY = (gg and tonumber(gg.originY)) or 0
    local colMin = math.floor(tonumber(island.colMin) or 0)
    local colMax = math.floor(tonumber(island.colMax) or colMin)
    local minX = originX + (colMin - ZONE_KEYS.extraMargin) * unit
    local maxX = originX + (colMax + 1 + ZONE_KEYS.extraMargin) * unit
    local topRow = tonumber(island.topRow) or 0
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, s = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(s) ~= nil and tonumber(s) ~= 0 then up = tonumber(s) end
    end
    local surfaceY = (up > 0) and (originY + (topRow + 1) * unit) or (originY + topRow * unit)
    local lowY = surfaceY - up * ZONE_KEYS.verticalBelow * unit
    local highY = surfaceY + up * ZONE_KEYS.verticalAbove * unit
    local minY, maxY = math.min(lowY, highY), math.max(lowY, highY)
    local cx = originX + ((colMin + colMax) * 0.5 + 0.5) * unit
    return { cx = cx, cy = surfaceY, minX = minX, maxX = maxX, minY = minY, maxY = maxY }
end
-- 给玩家共享记录写入药水效果到期帧（同类取更晚值）
local function GrantPotion(v, regId, untilFrame)
    if type(v) ~= "table" or type(regId) ~= "string" or untilFrame <= 0 then return false end
    local fx = v.potionEffects
    if type(fx) ~= "table" then fx = {}; v.potionEffects = fx end
    if (tonumber(fx[regId]) or 0) < untilFrame then
        fx[regId] = untilFrame
        return true
    end
    return false
end
local FATIGUE_REG_ID = "potion_mining_fatigue"
-- 本机 pid：本函数在 _MCF 主脚本环境执行，mcf_player_self_pid 属于玩家子脚本，须经 mcf_dim_self_pid 或 MCF_CallScript 跨环境取
local function SelfPid()
    if type(mcf_dim_self_pid) == "function" then
        local ok, pid = MCF_Invoke(mcf_dim_self_pid)
        if ok and tonumber(pid) ~= nil and tonumber(pid) > 0 then return math.floor(tonumber(pid)) end
    end
    if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
        local res = MCF_CallScript(MCF_Target("_mcf_players"), -1, "mcf_player_self_pid", {}, nil)
        if type(res) == "table" and tonumber(res.pid) ~= nil and tonumber(res.pid) > 0 then
            return math.floor(tonumber(res.pid))
        end
    end
    if type(mcf_player_self_pid) == "function" then
        local ok, res = MCF_Invoke(mcf_player_self_pid)
        if ok and type(res) == "table" and tonumber(res.pid) ~= nil then
            return math.floor(tonumber(res.pid))
        end
    end
    return nil
end
-- 本机玩家挖掘疲劳速度倍率：统一读标准挖掘疲劳 BUFF（potion_mining_fatigue），并兼容旧计时字段
function T.LocalMineSpeedMul()
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return 1 end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return 1 end
    local pid = SelfPid()
    if pid == nil then return 1 end
    local selfRec = byId[tostring(pid)]
    if selfRec == nil and type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local ok, r = MCF_Invoke(MCFPlayers.RawRecord, pid)
        if ok and type(r) == "table" then selfRec = r end
    end
    if type(selfRec) ~= "table" then return 1 end
    local f = math.floor(tonumber(data.mcfFrame) or 0)
    if tonumber(selfRec.bwFatigueUntil) ~= nil and f < tonumber(selfRec.bwFatigueUntil) then
        return tonumber(selfRec.bwFatigueMul) or 0.20
    end
    local v = (type(selfRec.vitals) == "table") and selfRec.vitals or nil
    local fx = (v ~= nil) and v.potionEffects or nil
    if type(fx) == "table" and f < (tonumber(fx[FATIGUE_REG_ID]) or 0) then
        local mul = tonumber(v.bwFatigueMul) or tonumber(selfRec.bwFatigueMul) or 0.20
        return mul
    end
    return 1
end
-- 对单个人物施加风暴吹飞（只对本机模拟的 actor 有效；各端在同一物理帧调用，不经过异步事件队列）
local function ApplyBlowToPid(pid, cx, tx, cfg, unit)
    local selfPid = SelfPid()
    if selfPid ~= nil and tonumber(pid) ~= selfPid then return end
    local dx = (tonumber(tx) or cx) - cx
    local away = (dx >= 0) and 1 or -1
    local speed = tonumber(cfg.speedCells) or 16
    local lift = tonumber(cfg.liftCells) or 6
    if type(MCFPlayers) == "table" and type(MCFPlayers.Vitals) == "table"
        and type(MCFPlayers.Vitals.ApplyKnockback) == "function" then
        MCF_Invoke(MCFPlayers.Vitals.ApplyKnockback, pid, away, 0, NowFrame(), lift, speed, 5)
    end
end
-- 兼容旧吹飞回调入口（新逻辑在 T.Update 同帧直接施加，不再走延迟事件包）
function T.OnBlowEvent(params)
    local pidS, kxS, _, spS, lfS = tostring(params or ""):match("^(%d+)|([%-%.%d]+)|([%-%.%d]+)|([%d%.]+)|([%d%.]+)$")
    local pid, kx = tonumber(pidS), tonumber(kxS)
    if pid == nil or kx == nil then return false end
    local cx = 0
    ApplyBlowToPid(pid, cx, (kx >= 0) and 10 or -10, { speedCells = tonumber(spS), liftCells = tonumber(lfS) }, 128)
    return true
end
-- 本机表现：陷阱触发音效与特效（不写共享 data）
local function PlayTriggerFx(zone, kind)
    local cx, cy = zone.cx, zone.cy
    local unit = (Grid.Grid and tonumber(Grid.Grid.cellSize)) or 128
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local okU, u = MCF_Invoke(mcf_api_GetUpSign)
        if okU and tonumber(u) ~= nil then up = tonumber(u) end
    end
    local fy = cy + up * unit * 0.8
    if type(SpawnEffectEx) == "function" and type(MCF_SID) == "table" and MCF_SID.ModPath ~= "" then
        local fx = (kind == "storm") and "effects/fx_explosion_small.lua" or "effects/fx_spell.lua"
        local up = 1
        if type(mcf_api_GetUpSign) == "function" then
            local okU, u = MCF_Invoke(mcf_api_GetUpSign)
            if okU and tonumber(u) ~= nil then up = tonumber(u) end
        end
        MCF_Invoke(SpawnEffectEx, MCF_SID.ModPath .. "/" .. fx, { x = cx, y = fy, z = 0 }, { x = 0, y = up, z = 0 })
    end
    local S = (type(Grid) == "table") and Grid.Sound or nil
    if type(S) == "table" then
        if type(S.Throwable) == "function" then
            MCF_Invoke(S.Throwable, (kind == "storm" or kind == "slowness") and "wind_charge" or "splash_potion", "hit", cx, cy)
        elseif type(S.PlayAt) == "function" then
            local C = Grid.SoundConfig
            local entry = type(C) == "table" and type(C.Throwable) == "table"
                and type(C.Throwable.wind_charge) == "table" and C.Throwable.wind_charge.explode
            if entry ~= nil then MCF_Invoke(S.PlayAt, entry, cx, cy) end
        end
    end
end
-- 本机表现：根据本机队伍角色（防守方 / 触发方）弹宽词条提示，中文不变问号
local TRAP_TIP_TEXT = {
    fatigue = { zh = "挖掘疲劳陷阱", en = "Mining Fatigue Trap" },
    storm = { zh = "风暴陷阱", en = "Storm Trap" },
    weakness = { zh = "虚弱陷阱", en = "Weakness Trap" },
    slowness = { zh = "缓慢陷阱", en = "Slowness Trap" },
}
local lastTipFrame = {}
local function sideKeyStr(side) return tostring(math.floor(tonumber(side) or 0)) end
local function ShowTriggerTip(side, kind, victims, f)
    local pid = SelfPid()
    if pid == nil then return end
    local key = sideKeyStr(side) .. ":" .. kind
    local by = lastTipFrame[key]
    if by ~= nil and (f - by) < 25 then return end
    lastTipFrame[key] = f
    local rec = (type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table") and data.mcfPlayers.byId[tostring(pid)] or nil
    local mySide = (rec ~= nil) and SideOf(rec.teamId) or nil
    local isVictim = false
    for i = 1, #victims do
        if tonumber(victims[i].id) == pid then isVictim = true; break end
    end
    local isDefender = (mySide == side)
    if not isVictim and not isDefender then return end
    local info = TRAP_TIP_TEXT[kind] or TRAP_TIP_TEXT.storm
    if type(MCF_DuiTipText) == "function" then
        local wKey = isDefender and ("mcf_bw_trap_fire_def_" .. kind) or ("mcf_bw_trap_fire_hit_" .. kind)
        local fb = isDefender and (info.en .. " triggered on an intruder!")
            or ("You triggered an enemy " .. info.en .. "!")
        local okT, text, wide = MCF_Invoke(MCF_DuiTipText, wKey, fb)
        if okT and wide == true and type(MCF_DynamicUI_ShowW) == "function" then
            MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", "mcf_bw_trap_fire_tip", text, 4, nil)
            return
        end
    end
    if type(MCF_DynamicUI_Show) == "function" then
        local fb = isDefender and ("Enemy triggered your " .. info.en .. "!")
            or ("Triggered enemy " .. info.en .. "!")
        MCF_Invoke(MCF_DynamicUI_Show, "HUD", "mcf_bw_trap_fire_tip", fb, 4, nil)
    end
end
local function InsideZone(rec, zone)
    local tx, ty = tonumber(rec.x), tonumber(rec.y)
    if tx == nil or ty == nil then return false end
    return tx >= zone.minX and tx <= zone.maxX and ty >= zone.minY and ty <= zone.maxY
end
-- 同步物理帧主循环：所有端在同一帧读共同 data 的位置与冷却，结论一致，陷阱永久布防只写冷却到期帧
function T.Update(frame)
    if type(data) ~= "table" or tostring(data.mcfMode) ~= "bedwars" then return end
    local buckets = type(data.mcfBWTraps) == "table" and data.mcfBWTraps or nil
    if type(buckets) ~= "table" then return end
    local f = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    local byId = (type(data.mcfPlayers) == "table") and data.mcfPlayers.byId or nil
    if type(byId) ~= "table" then return end
    local unit = (Grid.Grid and tonumber(Grid.Grid.cellSize)) or 128
    local cfgAll = Grid.BedWarsShopConfig or {}
    local tcfg = type(cfgAll.Traps) == "table" and cfgAll.Traps or {}
    for _, rec in pairs(byId) do
        if type(rec) == "table" and tonumber(rec.bwFatigueUntil) ~= nil and f >= tonumber(rec.bwFatigueUntil) then
            rec.bwFatigueUntil = nil
            rec.bwFatigueMul = nil
        end
    end
    for sideKey, bucket in pairs(buckets) do
        local side = tonumber(sideKey)
        if (side == 1 or side == 2) and type(bucket) == "table" then
            local zone = ZoneOfSide(side)
            for i = 1, #KIND_ORDER do
                local kind = KIND_ORDER[i]
                local entry = bucket[kind]
                if type(entry) == "table" and zone ~= nil then
                    if f < (tonumber(entry.cooldownUntil) or 0) then
                        -- 冷却中：不触发
                    else
                        local victims = {}
                        for _, rec in pairs(byId) do
                            if type(rec) == "table" and rec.online ~= false and rec.retired ~= true
                                and rec.isTestDummy ~= true and SideOf(rec.teamId) ~= side
                                and InsideZone(rec, zone) then
                                local v = type(rec.vitals) == "table" and rec.vitals or nil
                                local dead = (v and (v.dead == true or (tonumber(v.hp) or 0) <= 0)) or false
                                if not dead then victims[#victims + 1] = rec end
                            end
                        end
                        if #victims > 0 then
                            table.sort(victims, function(a, b)
                                return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
                            end)
                            local sec = math.max(1, tonumber(entry.seconds) or 12)
                            local untilF = f + math.floor(sec * FPS + 0.5)
                            for j = 1, #victims do
                                local rec = victims[j]
                                local v = rec.vitals
                                if kind == "fatigue" then
                                    local mul = tonumber(entry.speedMul) or 0.20
                                    rec.bwFatigueUntil = untilF
                                    rec.bwFatigueMul = mul
                                    if type(v) == "table" then
                                        GrantPotion(v, FATIGUE_REG_ID, untilF)
                                        v.bwFatigueMul = mul
                                        local secBucket = v.potionEffectSeconds
                                        if type(secBucket) ~= "table" then secBucket = {}; v.potionEffectSeconds = secBucket end
                                        secBucket[FATIGUE_REG_ID] = math.max(tonumber(secBucket[FATIGUE_REG_ID]) or 0, sec)
                                    end
                                elseif kind == "weakness" then
                                    GrantPotion(v, EFFECT_KEYS.weakness, untilF)
                                elseif kind == "slowness" then
                                    GrantPotion(v, EFFECT_KEYS.slowness, untilF)
                                elseif kind == "storm" then
                                    local dcfg = (type(tcfg.Storm) == "table") and tcfg.Storm or entry
                                    ApplyBlowToPid(rec.id, zone.cx, tonumber(rec.x), dcfg, unit)
                                end
                            end
                            entry.cooldownUntil = f + CooldownFramesOf(kind, entry)
                            entry.lastTriggerFrame = f
                            PlayTriggerFx(zone, kind)
                            ShowTriggerTip(side, kind, victims, f)
                        end
                    end
                end
            end
        end
    end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bedwars_traps"] = true
return T
