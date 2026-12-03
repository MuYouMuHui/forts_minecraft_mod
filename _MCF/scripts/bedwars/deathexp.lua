-- scripts/bedwars/deathexp.lua —— 起床战争：死亡经验处理（投票：保留 / 一半 / 全部）
-- 需求（改版：扣等级 Lv，不扣 mcfXP）：
-- · 详情投票「死亡经验」三个档位：保留 / 一半 / 全部；
-- · 扣的是**可见等级 data.mcfLevel**（经验条 / 商店货币）：
-- keep = 死亡后等级一分不少；half = 等级减半（至少保 1 级）；
-- all = 等级归 0（需求改版：丢失全部，不再保底 1 级）；
-- · **不再动 data.mcfXP / mcfTotalXP** —— 那两个是击杀转移与统计口径，
-- 动了会让统计不准（用户明确要求）；
-- · 选「一半」或「全部」时维护一个"击中句柄"——
-- 记录该玩家**上一次受到玩家攻击**的来源者（attack pid），
-- 句柄存活 10 秒（Forts 固定 25 帧/秒 ⇒ 250 帧），到期自动清除；
-- 玩家被击杀 / 被击退进虚空时，按档位扣掉的等级**全部转移给句柄里的击杀者**，
-- 击杀者到手时用 DynamicUI 提示一次「击杀 +N 等级」；
-- 主动自杀（Ctrl+K / 跳虚空）同样扣等级 —— 句柄为空时等级直接消失。
-- · 只在起床战争局结算（data.mcfMode == "bedwars"）：
-- 上一局床战的档位不会泄漏到生存 / 饥饿局继续扣。
-- 数据（都在共同 data 里，各端同帧算出同一个结果）：
-- data.mcfBWDeathExp = "keep" | "half" | "all" 本局档位（投票结算写入）
-- data.mcfBWHit[pid] = { by = 攻击者pid, frame = 命中帧 } 击中句柄（10 秒 TTL）
-- 挂钩点（都在共同帧里执行，天然一致）：
-- · scripts/player/actions_sync.lua 的 V.OnHit：攻击者已知时写句柄（attacker ~= 受害者）
-- · scripts/player/vitals/02_survival.lua 的 MarkDead：玩家死亡的唯一出口，在这里结算
-- · scripts/mode/bedwars.lua 的 BW.Update / BW.Reset：清理过期句柄 / 换局清零
-- · scripts/vote/detail.lua 的 DV.ApplyAll：把投票结果写进 data.mcfBWDeathExp
-- ★ 为什么不用跨端事件：MarkDead 本来就在"各端同帧、同输入、同结果"的共同帧里跑，
-- 直接写共同 data 与现有 MCFNet.DropDeath / 掉落结算同一条范式；
-- 事件反而会因为"谁先广播"引入时序差（击杀广播本身就晚一帧）。
Grid = Grid or {}
Grid.BedWarsDeathExp = Grid.BedWarsDeathExp or {}
local DE = Grid.BedWarsDeathExp
-- 经验账本访问口径统一走 experience.lua（字符串键 + 整数四舍五入），
-- 这里按需取，避免装载顺序耦合。
local function XPGet(tbl, pid)
    local e = (type(Grid) == "table") and Grid.BedWarsExp or nil
    if type(e) == "table" and type(e.Get) == "function" then return e.Get(tbl, pid) end
    if type(tbl) ~= "table" then return nil end
    local k = tostring(math.floor(tonumber(pid) or 0))
    local v = tbl[k]
    if v ~= nil then return v end
    return tbl[tonumber(k)]
end
local function XPSet(tbl, pid, value)
    local e = (type(Grid) == "table") and Grid.BedWarsExp or nil
    if type(e) == "table" and type(e.Set) == "function" then return e.Set(tbl, pid, value) end
    if type(tbl) ~= "table" then return end
    local k = tostring(math.floor(tonumber(pid) or 0))
    tbl[k] = value
    local n = tonumber(k)
    if tbl[n] ~= nil then tbl[n] = nil end
end
local function XPInt(value, default)
    local e = (type(Grid) == "table") and Grid.BedWarsExp or nil
    if type(e) == "table" and type(e.Int) == "function" then return e.Int(value, default) end
    local n = tonumber(value)
    if n == nil then return default end
    return math.floor(n + 0.5)
end
local MODES = { keep = true, half = true, all = true }
local DEFAULT_MODE = "keep"     -- 没人投票 / 该组被跳过时的默认档位
DE.HoldFrames = 250            -- 击中句柄存活帧数（25 帧/秒 ⇒ 10 秒）
DE.TOAST_ID = "MCF_BW_KILLXP"  -- 击杀提示的 DynamicUI 控件名
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
-- 本局生效档位（没结算过就是默认档）
function DE.Mode()
    if type(data) == "table" and MODES[data.mcfBWDeathExp] == true then
        return data.mcfBWDeathExp
    end
    return DEFAULT_MODE
end
-- 投票结果落地：写共同生效值。value 非法（组被跳过 / 其它模式）时回到默认档。
function DE.Apply(value)
    data = data or {}
    local mode = MODES[value] and value or nil
    if mode == nil then
        mode = MODES[data.mcfBWDeathExp] and data.mcfBWDeathExp or DEFAULT_MODE
    end
    data.mcfBWDeathExp = mode
    if type(data.mcfBWHit) ~= "table" then data.mcfBWHit = {} end
    LogBoth("death exp applied: " .. tostring(mode),
        L"[MCF] 死亡经验: 本局 ", tostring(mode))
    return true
end
-- 击中句柄
-- 记下"某人刚被谁打过"。只有玩家打玩家才记（环境伤害的 attacker 是自己）。
function DE.Note(attacker, victim, frame)
    if type(data) ~= "table" then return false end
    local by = math.floor(tonumber(attacker) or 0)
    local pid = math.floor(tonumber(victim) or 0)
    if by <= 0 or pid <= 0 or by == pid then return false end
    -- 保留档不需要句柄：经验不转移，记了也用不上
    if DE.Mode() == "keep" then return false end
    if type(data.mcfBWHit) ~= "table" then data.mcfBWHit = {} end
    local f = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    data.mcfBWHit[pid] = { by = by, frame = f }
    return true
end
-- 取有效的击杀者（句柄过期 / 自伤 / 没记过都返回 nil）
function DE.KillerOf(pid, frame)
    if type(data) ~= "table" or type(data.mcfBWHit) ~= "table" then return nil end
    local key = math.floor(tonumber(pid) or 0)
    local h = data.mcfBWHit[key]
    if type(h) ~= "table" then return nil end
    local by = math.floor(tonumber(h.by) or 0)
    local at = math.floor(tonumber(h.frame) or 0)
    if by <= 0 or by == key then return nil end
    local f = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    if f > 0 and at > 0 and (f - at) > DE.HoldFrames then return nil end
    return by
end
-- 10 秒到期自动清除（挂在床战物理帧上）
function DE.Expire(frame)
    if type(data) ~= "table" or type(data.mcfBWHit) ~= "table" then return 0 end
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 then return 0 end
    local removed = 0
    for pid, h in pairs(data.mcfBWHit) do
        local at = (type(h) == "table") and math.floor(tonumber(h.frame) or 0) or 0
        if at <= 0 or (f - at) > DE.HoldFrames then
            data.mcfBWHit[pid] = nil
            removed = removed + 1
        end
    end
    return removed
end
-- 死亡结算
-- 被 MarkDead 调用（唯一死亡出口：伤害 / 饿死 / 虚空 / Ctrl+K 自杀都走这里）。
-- 扣的是等级 data.mcfLevel（all 档归 0 / half 档至少保 1 级），
-- 扣掉的等级全部转给击杀者句柄。
-- ★ 只在起床战争局结算：非床战局直接返回（上一局的档位不外溢）。
-- ★ 不再触碰 data.mcfXP / mcfTotalXP（统计口径保持准确）。
function DE.OnDeath(rec, frame)
    if type(data) ~= "table" or type(rec) ~= "table" then return false end
    if tostring(data.mcfMode) ~= "bedwars" then return false end
    local pid = math.floor(tonumber(rec.playerId or rec.id) or 0)
    if pid <= 0 then return false end
    local f = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    local mode = DE.Mode()
    local killer = DE.KillerOf(pid, f)
    local lv = 0
    if type(data.mcfLevel) == "table" then
        lv = math.max(0, XPInt(XPGet(data.mcfLevel, pid), 0))
    end
    local loss = 0
    if mode == "all" then
        loss = lv      -- 需求改版：全部 = 等级归 0（不再保底 1 级）
    elseif mode == "half" then
        loss = lv - math.max(1, math.floor(lv * 0.5))
    end
    if loss < 0 then loss = 0 end
    if loss > 0 then
        if type(data.mcfLevel) ~= "table" then data.mcfLevel = {} end
        XPSet(data.mcfLevel, pid, lv - loss)
    end
    if loss > 0 and killer ~= nil then
        if type(data.mcfLevel) ~= "table" then data.mcfLevel = {} end
        XPSet(data.mcfLevel, killer, math.max(0, XPInt(XPGet(data.mcfLevel, killer), 0)) + loss)
        DE.NotifyKill(killer, loss)
        LogBoth(string.format("death exp transfer pid=%d killer=%d loss=%d lv=%d->%d mode=%s",
                pid, killer, loss, lv, lv - loss, tostring(mode)),
            L"[MCF] 死亡经验转移: ", pid, L" → ", killer, L"，", loss, L" 级（档位 ", tostring(mode), L"）")
    elseif loss > 0 then
        LogBoth(string.format("death exp lost pid=%d loss=%d lv=%d->%d mode=%s (no killer handle)",
                pid, loss, lv, lv - loss, tostring(mode)),
            L"[MCF] 死亡经验损失: ", pid, L"，", loss, L" 级（句柄已过期/主动自杀/无人击杀）")
    end
    if type(data.mcfBWHit) == "table" then data.mcfBWHit[pid] = nil end
    return true
end
-- 击杀提示：只有"击杀者本人这台客户端"弹一次（DynamicUI，3 秒自动消失）
function DE.NotifyKill(killer, amount)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local localPid = nil
    if type(Grid.BedWarsVillagers) == "table"
        and type(Grid.BedWarsVillagers.LocalPid) == "function" then
        localPid = Grid.BedWarsVillagers.LocalPid()
    end
    if localPid == nil then return false end
    if math.floor(tonumber(killer) or 0) ~= math.floor(tonumber(localPid) or -1) then
        return false
    end
    local amountText = math.floor(tonumber(amount) or 0)
    local fallback = "Kill +" .. tostring(amountText) .. " Lv"
-- 中文用整句宽字符（宽串不能 string.format，数字只在英文兜底里显示）
    if type(MCF_DuiToast) == "function" then
        local colour = nil
        if type(Colour) == "function" then
            local okC, c = MCF_Invoke(Colour, 130, 255, 150, 255)
            if okC then colour = c end
        end
        return MCF_DuiToast("mcf_bw_killxp_generic", DE.TOAST_ID, fallback, 3, colour) == true
    end
    local text = nil
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        text = MCF_Language.GetOr("mcf_bw_killxp", nil)
    end
    if type(text) ~= "string" or text == "" then text = "Kill +%d Lv" end
    local okFmt, formatted = pcall(string.format, text, amountText)
    if okFmt then text = formatted end
    local colour = nil
    if type(Colour) == "function" then
        local okC, c = MCF_Invoke(Colour, 130, 255, 150, 255)
        if okC then colour = c end
    end
    return MCF_Invoke(MCF_DynamicUI_Show, "HUD", DE.TOAST_ID, text, 3, colour) == true
end
-- 每帧 / 换局
function DE.Update(frame)
    if type(data) ~= "table" then return end
    DE.Expire(frame)
    -- 自愈：投票已结算（data.mcfDetail.deathexp）但生效值还没写（中途加入 / 重载）
    if data.mcfBWDeathExp == nil and type(data.mcfDetail) == "table" then
        local value = data.mcfDetail.deathexp
        if MODES[value] == true then
            data.mcfBWDeathExp = value
            LogBoth("death exp restored from vote: " .. tostring(value),
                L"[MCF] 死亡经验: 从投票结果恢复 ", tostring(value))
        end
    end
end
function DE.Reset()
    data = data or {}
    -- ★ 只清句柄与提示，**不清档位**：BW.Reset 的调用时机可能晚于详情投票结算
    -- （ApplyAll 已经写好了本局档位），清掉会让"投票选的档位"凭空丢失。
    -- 下一局的投票结算会自己重写 data.mcfBWDeathExp。
    data.mcfBWHit = {}
    if type(MCF_DynamicUI_Kill) == "function" then
        MCF_Invoke(MCF_DynamicUI_Kill, DE.TOAST_ID)
    end
end
