-- potions/04_channels.lua —— 药水专属通道的对外查询
-- 有些效果无法用属性乘子表达（氧气 / 摔落 / 夜视 / 隐身），
-- 这里给它们提供查询口，由 vitals 与渲染层现查。
-- 判定一律读共同记录里的到期帧，各端结论一致。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
-- MCFPlayers 装载期可能还没赋值，运行期现查
local function P()
    if type(MCFPlayers) == "table" then return MCFPlayers end
    return nil
end
local function FrameOf(frame)
    local f = tonumber(frame)
    if f ~= nil then return f end
    if type(data) == "table" then return math.floor(tonumber(data.mcfFrame) or 0) end
    return 0
end
-- 按 playerId 查通道：vitals 的氧气 / 摔落环节手里只有 actor，没有共同记录
local function ChannelOnPid(pid, channel, frame)
    if pid == nil then return false end
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return false end
    return PT.HasChannel(byId[tostring(pid)], channel, FrameOf(frame))
end
-- 水下呼吸：有它就不扣氧
function PT.HasWaterBreathing(actor, frame)
    if type(actor) ~= "table" then return false end
    return ChannelOnPid(actor.playerId or actor.id, "water_breathing", frame)
end
-- 缓降：有它就不结算摔落伤害
function PT.HasSlowFalling(actor, frame)
    if type(actor) ~= "table" then return false end
    return ChannelOnPid(actor.playerId or actor.id, "slow_falling", frame)
end
-- 夜视：给渲染层降低视野暗度（纯表现）
function PT.HasNightVision(actor, frame)
    if type(actor) ~= "table" then return false end
    return ChannelOnPid(actor.playerId or actor.id, "night_vision", frame)
end
-- 隐身：渲染层把人物部件调半透明（纯表现）
function PT.HasInvisibility(actor, frame)
    if type(actor) ~= "table" then return false end
    return ChannelOnPid(actor.playerId or actor.id, "invisibility", frame)
end
-- 缓降的下落速度倍率：给下落封顶用（1 = 原值）
function PT.FallSpeedScale(actor, frame)
    if PT.HasSlowFalling(actor, frame) then return 0.35 end
    return 1
end
-- 隐身的人物不透明度：给渲染层用（1 = 完全不透明）
function PT.AlphaFor(actor, frame)
    if PT.HasInvisibility(actor, frame) then return 0.25 end
    return 1
end
-- HUD 汇总：把共同表里所有还在生效的条目整理成 buffbar 认识的形状
-- 入参可以是玩家记录（有 .vitals）也可以是 actor（buffbar 传的是 actor）
-- 返回 { { id=, rec=, remaining= }, ... }，remaining 单位秒
function PT.HudEntries(recOrActor, frame)
    local out = {}
    if type(recOrActor) ~= "table" then return out end
    local vitals = nil
    if type(recOrActor.vitals) == "table" then
        vitals = recOrActor.vitals
    else
-- actor：按 playerId 回查共同记录
        local pid = recOrActor.playerId or recOrActor.id
        if pid ~= nil and type(data) == "table" and type(data.mcfPlayers) == "table"
            and type(data.mcfPlayers.byId) == "table" then
            local rec = data.mcfPlayers.byId[tostring(pid)]
            if type(rec) == "table" then vitals = rec.vitals end
        end
    end
    if type(vitals) ~= "table" then return out end
    local effects = vitals.potionEffects
    if type(effects) ~= "table" then return out end
    local players = P()
    if players == nil or type(players.Buffs) ~= "table" then return out end
    local Buffs = players.Buffs
    if type(Buffs.registry) ~= "table" then return out end
    local f = FrameOf(frame)
-- 已经在 actor.buffs 里的条目（带属性乘子的那批）由 Buffs.Active 的主循环列出，
-- 这里跳过它们，避免同一条效果在 HUD 上出现两行。
    local book = (type(recOrActor.buffs) == "table") and recOrActor.buffs or nil
    local regId, untilFrame
    for regId, untilFrame in pairs(effects) do
        local at = tonumber(untilFrame) or 0
        local left = (at - f) / 25
        local buff = Buffs.registry[regId]
        local dup = (book ~= nil and (tonumber(book[regId]) or 0) > 0)
        if left > 0 and type(buff) == "table" and not dup then
            local secMap = (type(vitals) == "table" and type(vitals.potionEffectSeconds) == "table") and vitals.potionEffectSeconds or nil
            local total = (secMap ~= nil) and tonumber(secMap[regId]) or tonumber(buff.defaultSeconds)
            local entry = { id = regId, rec = buff, remaining = left, total = (total > 0 and total or nil) }
            out[#out + 1] = entry
        end
    end
-- 按键名排序，保证列表顺序在各端一致（不受 pairs 顺序影响）
    table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return out
end
