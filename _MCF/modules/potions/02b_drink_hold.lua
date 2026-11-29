-- potions/02b_drink_hold.lua —— 喝药长按读条：按住右键满 2 秒才生效
-- 计时挂在共享帧号上（data.mcfFrame，25 帧 = 1 秒），与本模块其它结算同一条时钟。
-- 读条状态只存本机（纯表现 + 本机输入），不写共同 data：
--   每个客户端只给"自己操控的那个人"记读条，别人的读条由各自的客户端算。
-- 松手 / 移动 / 受击 / 死亡 / 换格 / 面板打开 -> 中断，进度清零。
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local Cfg = __MCF_SCOPE.Config
local FPS = 25
-- 读条配置：秒数走配置表，缺省 2 秒
local function HoldSeconds()
    local n = tonumber(Cfg and (Cfg.DrinkHoldSeconds or Cfg.PotionDrinkSeconds))
    if n == nil or n ~= n or n <= 0 then return 2 end
    if n > 10 then n = 10 end
    return n
end
-- 本机读条状态：nil = 没在读条
-- { item = 物品名, slot = 槽号, start = 起始帧, stepped = 上一次推进的帧 }
local hold = nil
PT.DrinkHold = hold
function PT.DrinkHoldState()
    return hold
end
-- 本机玩家 id（与 02_drink 的 LocalActor 同口径）
local function LocalPid()
    if type(MCFActors) ~= "table" then return nil end
    local actor = nil
    if type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok and type(got) == "table" then actor = got end
    end
    if actor == nil and type(MCFActors.State) == "table" then
        actor = MCFActors.State.controlled
    end
    if type(actor) ~= "table" then return nil end
    local pid = tonumber(actor.playerId or actor.id)
    if pid == nil then return nil end
    return math.floor(pid)
end
local function FrameNow()
    if type(data) == "table" then
        return math.floor(tonumber(data.mcfFrame) or 0)
    end
    return 0
end
-- 饮用音效广播：与咀嚼声同一条事件路径（各端本地循环播，不参与任何结算）。
-- mode = start：按下右键开始读条，循环从这一刻响；stop：读条结束 / 中断即停。
local function DrinkChew(pid, mode, frame)
    pid = tonumber(pid)
    if pid == nil or type(SendScriptEvent) ~= "function"
        or type(MCF_Target) ~= "function" then return false end
    local packet = table.concat({
        tostring(math.floor(pid)),
        tostring(math.floor(tonumber(frame) or FrameNow())),
        tostring(mode or "start"),
    }, "|")
    SendScriptEvent("MCF_PlayerDrinkChew", string.format("%q", packet),
        MCF_Target("_mcf_players"), true)
    return true
end
-- 中断：清状态 + 停饮用声（可重复调用）
function PT.DrinkHoldCancel()
    if hold == nil then return false end
    local pid = hold.pid
    hold = nil
    PT.DrinkHold = nil
    DrinkChew(pid, "stop", FrameNow())
    return true
end
-- 开始读条：item / slot 是本机手中那一件；返回是否真的开始
function PT.DrinkHoldStart(item, slot)
    if type(item) ~= "string" or item == "" then return false end
    local pid = LocalPid()
    if pid == nil then return false end
    local now = FrameNow()
    hold = { item = item, slot = slot, start = now, stepped = nil, pid = pid }
    PT.DrinkHold = hold
    DrinkChew(pid, "start", now)
    return true
end
-- 当前手里还是不是那件药水、还是不是同一格（换格就中断，别把别的物品喝掉）
local function StillHolding(item, slot)
    if type(MCFActors) ~= "table" then return false end
    if type(MCFActors.SelectedBagSlot) == "function" then
        local actor = nil
        if type(MCFActors.GetControlled) == "function" then
            local ok, got = MCF_Invoke(MCFActors.GetControlled)
            if ok and type(got) == "table" then actor = got end
        end
        if type(actor) == "table" then
            local okS, got = MCF_Invoke(MCFActors.SelectedBagSlot, actor)
            if okS and type(got) == "number" then
                if slot ~= nil and math.floor(got) ~= math.floor(slot) then return false end
            end
        end
    end
    -- 手持物品名：与 input.lua / 02_drink 同一来源
    if type(MCFPlayers) == "table" and type(MCFPlayers.UI) == "table" then
        local hb = MCFPlayers.UI.Hotbar
        if type(hb) == "table" then
            local held = hb.heldBlock
            if type(held) == "string" and held ~= "" then
                return held == item
            end
        end
    end
    return true
end
-- 面板开着时不该读条（右键属于面板）
local function AnyPanelOpen()
    if type(MCFPlayers) ~= "table" then return false end
    if type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.AnyOpen) == "function" then
        local ok, opened = MCF_Invoke(MCFPlayers.UIState.AnyOpen)
        if ok and opened == true then return true end
    end
    if type(PT.BrewIsOpen) == "function" then
        local okB, openB = MCF_Invoke(PT.BrewIsOpen)
        if okB and openB == true then return true end
    end
    return false
end
-- 受击 / 死亡打断：读共同记录里的人物状态
local function IsHurtOrDead(pid)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return false end
    local rec = byId[tostring(pid)]
    if type(rec) ~= "table" then return false end
    if rec.online == false or rec.retired == true then return true end
    local v = rec.vitals
    if type(v) == "table" then
        if v.dead == true then return true end
        -- regenPauseUntil 只在 ApplyDamage 里推后：比读条起手帧大就是刚挨过打
        local hurtAt = tonumber(v.regenPauseUntil) or 0
        if hold ~= nil and hurtAt > (tonumber(hold.start) or 0) then return true end
    end
    return false
end
-- 让 02_drink 的 UsePotion 判断：正在读条时不要重复发起
function PT.DrinkHolding()
    return hold ~= nil
end
-- 每物理帧推进本机读条；返回 1 = 本帧完成了一次饮用
function PT.DrinkHoldStep(frame)
    if hold == nil then return 0 end
    if AnyPanelOpen() then
        PT.DrinkHoldCancel()
        return 0
    end
    if not StillHolding(hold.item, hold.slot) then
        PT.DrinkHoldCancel()
        return 0
    end
    if IsHurtOrDead(hold.pid) then
        PT.DrinkHoldCancel()
        return 0
    end
    local total = math.floor(HoldSeconds() * FPS)
    local now = math.floor(tonumber(frame) or FrameNow())
    local start = tonumber(hold.start) or now
    local stepped = tonumber(hold.stepped) or start
-- 跳帧守卫：读条只在连续物理帧里有效。跨局重进 / 回放定位会让帧号跳变，
-- 残留的旧读条若照常结算就等于没按键也喝掉一瓶 —— 所以跳变帧只作废不补结算。
    if now < start or now < stepped or now - stepped > FPS then
        PT.DrinkHoldCancel()
        return 0
    end
    hold.stepped = now
    local left = total - (now - start)
    if left <= 0 then
        local item, slot = hold.item, hold.slot
        PT.DrinkHoldCancel()
    -- 结算耗时落日志：右键按下到喝下到底走了多少帧，一目了然
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Potions] drink settled item=" .. tostring(item)
                .. " frames=" .. tostring(now - (tonumber(start) or now))
                .. " cfg=" .. tostring(HoldSeconds()) .. "s")
        end
    -- 读条走完：交给 02_drink 的真正结算入口（那里的校验 / 扣物 / 广播一条都不少）
        if type(PT.UsePotionNow) == "function" then
            local ok, done = MCF_Invoke(PT.UsePotionNow, item, slot)
            if ok and done == true then return 1 end
        end
        return 0
    end
    return 0
end
-- 换局 / 退出：清掉本机读条
function PT.ResetDrinkHold()
    hold = nil
    PT.DrinkHold = nil
    return true
end
