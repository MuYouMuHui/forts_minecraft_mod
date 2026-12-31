-- scripts/mode/bloodmoon/14_defense.lua —— 血月自动防御陷阱与完美守夜墙检
-- 陷阱与墙检全部在共同物理帧按确定性规则推进，不使用随机数；伤害只作用于血月怪物。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local MOD_PATH = (type(MCF_SID) == "table" and MCF_SID.ModPath) or ""
-- 陷阱定义表：商品 id、参数分组与触发特效一一对应
local TRAP_LIST = {
    { id = "trap_spike", group = "Spike", fx = "effects/fx_sweep.lua", sound = "fire_charge" },
    { id = "trap_blast", group = "Blast", fx = "effects/fx_explosion.lua", sound = "tnt" },
    { id = "trap_launch", group = "Launch", fx = "effects/fx_explosion_small.lua", sound = "wind_charge" },
    { id = "trap_frost", group = "Frost", fx = "effects/fx_spell.lua", sound = "wind_charge" },
}
-- 读取当前等级下的线性档位数值（base + (lv-1)*step）
local function LevelVal(group, lv, baseKey, stepKey, fallback)
    local base = tonumber(group and group[baseKey]) or fallback or 0
    local step = tonumber(group and group[stepKey]) or 0
    return base + math.max(0, lv - 1) * step
end
-- 读取当前等级冷却（秒，不低于配置下限）
local function CooldownSec(group, lv)
    local base = tonumber(group and group.CooldownBase) or 5
    local step = tonumber(group and group.CooldownStep) or 0
    local cd = base - math.max(0, lv - 1) * step
    local minCd = tonumber(group and group.MinCooldown) or 1
    if cd < minCd then cd = minCd end
    return cd
end
-- 播放陷阱视觉与音效（仅本机表现，不写共享状态）
local function PlayTrapFx(fxRel, x, y, soundGroup)
    if type(SpawnEffectEx) == "function" and MOD_PATH ~= "" then
        local up = B.UpSign()
        MCF_Invoke(SpawnEffectEx, MOD_PATH .. "/" .. fxRel, { x = x, y = y, z = 0 }, { x = 0, y = up, z = 0 })
    end
    local S = (type(Grid) == "table") and Grid.Sound or nil
    local C = (type(Grid) == "table") and Grid.SoundConfig or nil
    if type(S) ~= "table" or type(S.PlayAt) ~= "function" or type(C) ~= "table" then return end
    local entry = nil
    if type(C.Throwable) == "table" and type(C.Throwable[soundGroup]) == "table" then
        entry = C.Throwable[soundGroup].explode or C.Throwable[soundGroup].hit
    end
    if entry == nil and type(C.World) == "table" then entry = C.World.explosion end
    if entry ~= nil then MCF_Invoke(S.PlayAt, entry, x, y) end
end
-- 计算各基地的陷阱作用区域（石墙外沿 outerLeft..outerRight 与地表高度）
local function BaseZones(st)
    if type(B.BaseLayout) ~= "function" then return {} end
    local layouts = B.BaseLayout(B.Cols())
    local unit, up = B.Unit(), B.UpSign()
    local out = {}
    for i = 1, #layouts do
        local lay = layouts[i]
        local base = nil
        for j = 1, #(st.bases or {}) do
            if type(st.bases[j]) == "table" and tonumber(st.bases[j].slot) == lay.slot then base = st.bases[j]; break end
        end
        local floorRow = tonumber(base and base.floorRow) or B.SurfaceRow(lay.col)
        local cx, cy = B.WorldOf(lay.col, floorRow)
        local lx = B.WorldOf(lay.outerLeft, floorRow)
        local rx = B.WorldOf(lay.outerRight, floorRow)
        if cx ~= nil and cy ~= nil and lx ~= nil and rx ~= nil then
            out[#out + 1] = {
                slot = lay.slot, centerX = cx, groundY = cy + up * unit * 0.5,
                minX = lx - unit * 0.5, maxX = rx + unit * 0.5,
            }
        end
    end
    return out
end
-- 收集主世界存活血月怪物并按数值 id 升序排列（保证遍历顺序确定）
local function ActiveMobs()
    local list = (type(data) == "table" and type(data.mcfMobs) == "table") and data.mcfMobs.list or nil
    local out = {}
    if type(list) ~= "table" then return out end
    for id, rec in pairs(list) do
        if type(rec) == "table" and rec.alive == true and (tonumber(rec.dim) or 0) == 0
            and (rec.bmWaveMob == true or (type(rec.tag) == "string" and string.sub(rec.tag, 1, 3) == "bm_"))
            and tonumber(rec.x) ~= nil and tonumber(rec.y) ~= nil then
            out[#out + 1] = { key = id, num = tonumber(id) or 0, rec = rec }
        end
    end
    table.sort(out, function(a, b)
        if a.num ~= b.num then return a.num < b.num end
        return tostring(a.key) < tostring(b.key)
    end)
    return out
end
-- 每帧推进自动防御陷阱：按基地独立冷却，对作用范围内怪物生效
function B.UpdateDefenses(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true then return end
    frame = math.floor(tonumber(frame) or tonumber(data and data.mcfFrame) or 0)
    local cfg = B.Config()
    local dcfg = type(cfg.Defense) == "table" and cfg.Defense or {}
    local zones = BaseZones(st)
    if #zones == 0 then return end
    local mobs = ActiveMobs()
    if #mobs == 0 then return end
    local unit, up = B.Unit(), B.UpSign()
    local aboveMax = tonumber(dcfg.VerticalAboveCells) or 24
    local belowMax = tonumber(dcfg.VerticalBelowCells) or 18
    local canHit = type(MCFMob) == "table" and type(MCFMob.ApplyHit) == "function"
    st.trapNext = type(st.trapNext) == "table" and st.trapNext or {}
    for tIdx = 1, #TRAP_LIST do
        local t = TRAP_LIST[tIdx]
        local lv = math.floor(tonumber(st.levels and st.levels[t.id]) or 0)
        if lv >= 1 then
            local group = dcfg[t.group] or {}
            local cdFrames = math.max(1, math.floor(CooldownSec(group, lv) * B.FPS + 0.5))
            local radius = math.max(1, LevelVal(group, lv, "RadiusBase", "RadiusStep", 5)) * unit
            local r2 = radius * radius
            for zIdx = 1, #zones do
                local z = zones[zIdx]
                local key = t.id .. "|" .. tostring(z.slot)
                if frame >= (tonumber(st.trapNext[key]) or 0) then
                    local anchor, bestD = nil, nil
                    for i = 1, #mobs do
                        local rec = mobs[i].rec
                        local mx, my = tonumber(rec.x), tonumber(rec.y)
                        if mx >= z.minX and mx <= z.maxX then
                            local hCells = (my - z.groundY) * up / unit
                            if hCells >= -belowMax and hCells <= aboveMax then
                                local dCenter = math.abs(mx - z.centerX)
                                if bestD == nil or dCenter < bestD then anchor, bestD = mobs[i], dCenter end
                            end
                        end
                    end
                    if anchor ~= nil then
                        st.trapNext[key] = frame + cdFrames
                        local ax, ay = tonumber(anchor.rec.x), tonumber(anchor.rec.y)
                        if t.id == "trap_spike" then
                            local dmg = math.max(0, math.floor(LevelVal(group, lv, "DamageBase", "DamageStep", 12) + 0.5))
                            local kbVXCells = tonumber(group.KbSpeedCells) or 7
                            local kbUpCells = tonumber(group.KbUpCells) or 5
                            if canHit then
                                for i = 1, #mobs do
                                    local m = mobs[i]
                                    local dx, dy = m.rec.x - ax, m.rec.y - ay
                                    if dx * dx + dy * dy <= r2 then
                                        local dir = (dx >= 0) and 1 or -1
                                        if MCFMob.ApplyHit(m.key, dmg, dir, false) == true then
                                            m.rec.kbVX = dir * kbVXCells * unit
                                            m.rec.kbUp = kbUpCells
                                        end
                                    end
                                end
                            end
                        elseif t.id == "trap_blast" then
                            local dmg = math.max(0, math.floor(LevelVal(group, lv, "DamageBase", "DamageStep", 24) + 0.5))
                            if canHit then
                                for i = 1, #mobs do
                                    local m = mobs[i]
                                    local dx, dy = m.rec.x - ax, m.rec.y - ay
                                    if dx * dx + dy * dy <= r2 then
                                        MCFMob.ApplyHit(m.key, dmg, (dx >= 0) and 1 or -1, false)
                                    end
                                end
                            end
                        elseif t.id == "trap_launch" then
                            local dmg = math.max(0, math.floor(LevelVal(group, lv, "DamageBase", "DamageStep", 6) + 0.5))
                            local upSpeed = math.max(1, LevelVal(group, lv, "UpSpeedBase", "UpSpeedStep", 30))
                            local pushSpeed = LevelVal(group, lv, "PushSpeedBase", "PushSpeedStep", 6)
                            local stunSec = math.max(0.2, LevelVal(group, lv, "StunSecondsBase", "StunSecondsStep", 2.2))
                            local stunFrames = math.floor(stunSec * B.FPS + 0.5)
                            for i = 1, #mobs do
                                local m = mobs[i]
                                local rec = m.rec
                                local dx, dy = rec.x - ax, rec.y - ay
                                if dx * dx + dy * dy <= r2 then
                                    local pushDir = (rec.x >= z.centerX) and 1 or -1
                                    if canHit then MCFMob.ApplyHit(m.key, dmg, pushDir, false) end
                                    rec.kbVX = pushDir * pushSpeed * unit
                                    rec.kbUp = upSpeed
                                    rec.vy = up * upSpeed * unit
                                    rec.bmLaunchUntil = frame + stunFrames
                                    rec.bmFlying = false
                                    rec.bmFlyExpVy = nil
                                    rec.fuseStart = nil
                                    rec.drawStart, rec.drawProgress = nil, 0
                                    rec.grounded = false
                                    rec.wantX = rec.x
                                    rec.target, rec.targetMob = nil, nil
                                    rec.idleUntil = math.max(tonumber(rec.idleUntil) or 0, rec.bmLaunchUntil)
                                end
                            end
                        elseif t.id == "trap_frost" then
                            local slowBase = tonumber(group.SlowMulBase) or 0.35
                            local slowStep = tonumber(group.SlowMulStep) or 0
                            local slowMul = math.max(tonumber(group.MinSlowMul) or 0.15,
                                slowBase - math.max(0, lv - 1) * slowStep)
                            local sec = math.max(0.5, LevelVal(group, lv, "SecondsBase", "SecondsStep", 6))
                            local untilF = frame + math.floor(sec * B.FPS + 0.5)
                            for i = 1, #mobs do
                                local m = mobs[i]
                                local dx, dy = m.rec.x - ax, m.rec.y - ay
                                if dx * dx + dy * dy <= r2 then
                                    local prevUntil = tonumber(m.rec.bmSlowUntil) or 0
                                    if prevUntil > frame then
                                        m.rec.bmSlowMul = math.min(tonumber(m.rec.bmSlowMul) or 0.2, slowMul)
                                    else
                                        m.rec.bmSlowMul = slowMul
                                    end
                                    m.rec.bmSlowUntil = math.max(prevUntil, untilF)
                                end
                            end
                        end
                        PlayTrapFx(t.fx, ax, ay, t.sound)
                        B.Log("trap trigger id=" .. tostring(t.id) .. " slot=" .. tostring(z.slot) .. " lv=" .. tostring(lv))
                    end
                end
            end
        end
    end
end
-- 被超级冲击弹飞的怪物控制锁：僵直期间清空动作目标并保持原地水平意图，竖直抛体交给物理层
function B.LaunchControl(rec, f, unit)
    local untilF = tonumber(rec and rec.bmLaunchUntil)
    if untilF == nil then return false end
    if f >= untilF then
        rec.bmLaunchUntil = nil
        return false
    end
    rec.bmFlying = false
    rec.bmFlyExpVy = nil
    rec.fuseStart = nil
    rec.drawStart, rec.drawProgress = nil, 0
    rec.target, rec.targetMob = nil, nil
    rec.wantX = rec.x
    rec.bmBlockFrames = 0
    return true
end
-- 完美守夜墙完整性巡检：夜间每秒检查一次各基地石墙列带，出现破口即失去本夜完美奖励
function B.CheckWallIntegrity(frame)
    local st = B.Shared(false)
    if st == nil or st.finished == true or st.wallBreached == true then return end
    if st.phase ~= "night" and st.phase ~= "bloodmoon" then return end
    frame = math.floor(tonumber(frame) or 0)
    if frame % (B.FPS or 25) ~= 0 then return end
    if type(B.BaseLayout) ~= "function" or type(B.SolidAt) ~= "function" then return end
    local sb = (type(B.Config().StarterBase) == "table") and B.Config().StarterBase or {}
    local wallHDefault = math.max(1, math.floor(tonumber(sb.WallHeight) or 8))
    local layouts = B.BaseLayout(B.Cols())
    local up = B.UpSign()
    for i = 1, #layouts do
        local lay = layouts[i]
        local base = nil
        for j = 1, #(st.bases or {}) do
            if type(st.bases[j]) == "table" and tonumber(st.bases[j].slot) == lay.slot then base = st.bases[j]; break end
        end
        local floorRow = tonumber(base and base.floorRow) or B.SurfaceRow(lay.col)
        local wallH = math.max(1, math.floor(tonumber(base and base.wallHeight) or wallHDefault))
        if floorRow ~= nil then
            for col = lay.wallL, lay.innerLeft do
                if not lay.buildL then break end
                for h = 1, wallH do
                    if not B.SolidAt(col, floorRow + up * h) then
                        st.wallBreached = true
                        B.Log("starter wall breached col=" .. tostring(col) .. " row=" .. tostring(floorRow + up * h))
                        return
                    end
                end
            end
            for col = lay.innerRight, lay.wallR do
                if not lay.buildR then break end
                for h = 1, wallH do
                    if not B.SolidAt(col, floorRow + up * h) then
                        st.wallBreached = true
                        B.Log("starter wall breached col=" .. tostring(col) .. " row=" .. tostring(floorRow + up * h))
                        return
                    end
                end
            end
        end
    end
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_defense"] = true
return B
