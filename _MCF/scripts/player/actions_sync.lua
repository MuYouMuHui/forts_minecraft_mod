local N = MCFNet  -- 共同事务入口
local P = MCFPlayers  -- 玩家记录接口
local V = P.Vitals  -- 生命系统
local A = MCFActors  -- 本地人物操控接口
local foodHeld = false  -- 本机是否持续按住食物使用键
local foodOwner = nil  -- 本次长按所属的人物
local foodSlot = nil  -- 本次长按锁定的快捷栏格
local foodItem = nil  -- 本次长按锁定的物品名（换格子 / 换物品都要重新蓄力）
-- [Codex 2026-11-20] Local movement queries the active eating hold.
function A.IsEating(actor)
    return foodHeld == true and type(actor) == "table" and actor.playerId == foodOwner
end
-- 喝药读条进行中（只认本机操控者的那份）。移动层用它豁免进食的减速口径：
-- 食物边吃边走要放慢，药水读条不锁速度也不锁奔跑。
function A.IsDrinking(actor)
    if type(actor) ~= "table" then return false end
    if type(MCFPotions) ~= "table" or type(MCFPotions.DrinkHoldState) ~= "function" then
        return false
    end
    local ok, hold = MCF_Invoke(MCFPotions.DrinkHoldState)
    if not ok or type(hold) ~= "table" then return false end
    local pid = tonumber(actor.playerId) or actor.playerId
    return hold.pid ~= nil and tonumber(hold.pid) == tonumber(pid)
end
local eatHoldFrame = nil  -- 本次长按开始蓄力的物理帧（满 EatHoldFrames 才吃）
local eatSequences = {}  -- 本机吃食物请求序号
local eatNext = {}  -- 本机发送节流 不用于共同生命结算
local hitSequences = {}  -- 每个攻击者独立的请求序号
local suicideSequences = {}  -- 自杀请求序号（按人物独立，不复用 hitSequences）
local pickupPlayerKeys = {}
local pickupSequences = {}  -- 本机拾取请求序号
-- 爆炸类命中来源的两种写法：TNT = "explosion"、火焰弹 = "explosion_fire"
-- （弹种变体由 scripts/explosion.lua 发出，接收端据它叠加击退倍率，
-- 见 02_survival 的 V.OnHit）。这里只用于调试日志判定，不参与任何结算。
local function IsExplosionSource(value)
    local text = tostring(value or "")
    return text == "explosion" or text == "explosion_fire"
end
local function PanelOpen()
    if P.UI and P.UI.visible then return true end
    if P.Workbench and P.Workbench.visible then return true end
    if type(MCF_CallScript) == "function" then return MCF_CallScript(MCF_Target("_mcf_functions"), -1, "mcf_functions_station_visible", {}, false) == true end
    return false
end
-- 加载界面 / 投票界面还开着时，本机人物通常还没生成（actor=nil）。
-- 这时的鼠标左键必须放行给 HUD 控件，否则投票卡片永远点不到；
local function LoadUIBlocksInput()
    if type(Grid) ~= "table" then return false end
    if Grid.Load ~= nil and Grid.Load.shown == true then return true end
    if Grid.VoteUI ~= nil and type(Grid.VoteUI.IsVisible) == "function"
        and Grid.VoteUI.IsVisible() == true then
        return true
    end
    return false
end
-- 弓排查辅助：记录这一层有没有把右键吞掉
local function BowTrace(evt, msg)
    if MCFActors ~= nil and type(MCFActors.Settings) == "table"
        and type(MCFActors.Settings.Ranged) == "table"
        and MCFActors.Settings.Ranged.Diag == false then
        return
    end
    local tail = ""
    if msg ~= nil and tostring(msg) ~= "" then tail = " | " .. tostring(msg) end
    local line = "[MCF.Ranged][bow] " .. tostring(evt) .. tail
-- 通道回退：MCFLog（有中文/宽串处理）→ LogToFile → Log
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok, ret = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok and ret ~= false then return end
    end
    if type(LogToFile) == "function" then
        local ok, ret = MCF_Invoke(LogToFile, line)
        if ok and ret ~= false then return end
    end
    if type(Log) == "function" then MCF_Invoke(Log, line) end
end
-- 进食蓄力（对齐《我的世界》：按住右键 1.6 秒才吃掉一个，中途松开取消）
local function EatHoldFrames()  -- 吃一个要按住的物理帧数（25 帧 = 1 秒）
    if type(V.EatHoldFrames) == "function" then
        local ok, value = MCF_Invoke(V.EatHoldFrames)
        if ok and tonumber(value) ~= nil then
            return math.max(1, math.floor(tonumber(value)))
        end
    end
    return 40  -- 兜底：1.6 秒 × 25 帧
end
local function EatWanted(pid)  -- 这一口吃下去有没有用（满饥饿 + 满血 + 满饱和 = 原版也不吃）
    local rec = N.Canonical(pid)  -- 共同人物记录
    local vitals = rec and rec.vitals  -- 共同三属性
    if type(vitals) ~= "table" then return true end  -- 记录还没建好就放行，交给结算那边判
    local s = V.settings or {}
    local hungerMax = tonumber(vitals.hungerMax) or tonumber(s.hungerMax) or 0
    local hpMax = tonumber(vitals.hpMax) or tonumber(s.healthMax) or 0
    local satMax = tonumber(s.saturationMax) or 0
    if hungerMax < 1 or hpMax < 1 then return true end  -- 上限没配好时不要拦
    local hunger = tonumber(vitals.hunger) or 0
    local hp = tonumber(vitals.hp) or 0
    local saturation = tonumber(vitals.saturation) or 0
    if hunger >= hungerMax and hp >= hpMax and saturation >= satMax then
        return false  -- 吃了也没用：别播咀嚼声，也别蓄力（和原版一样按了没反应）
    end
    return true
end
local function EatChew(pid, mode, frame)  -- 广播"开始咀嚼 / 取消咀嚼"（只影响声音，不碰背包和生命）
    pid = tonumber(pid)
    if pid == nil or type(SendScriptEvent) ~= "function" then return false end
    local packet = table.concat({
        tostring(math.floor(pid)),
        tostring(math.floor(tonumber(frame) or N.frame or 0)),
        tostring(mode or "start"),
    }, "|")
    SendScriptEvent("MCF_PlayerEatChew", string.format("%q", packet), MCF_Target("_mcf_players"), true)
    return true
end
function MCF_PlayerEatChew(params)  -- 咀嚼音效事件入口：各端本地播放，不参与任何结算
    if type(params) ~= "string" then return false end
    local ps, fs, mode = params:match("^(%d+)|(%d+)|(%a+)$")
    local pid, frame = N.Int(ps, 1, 159999), N.Int(fs, 0, 16000000)
    if pid == nil or frame == nil then return false end
    if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
        and type(MCFPlayers.SoundEvents.Fx) == "function" then
        MCF_Invoke(MCFPlayers.SoundEvents.Fx, (mode == "stop") and "eatstop" or "eat", pid, nil, frame)
    end
    return true
end
function MCF_PlayerDrinkChew(params)  -- 饮用音效事件入口：各端本地播放，不参与任何结算
    if type(params) ~= "string" then return false end
    local ps, fs, mode = params:match("^(%d+)|(%d+)|(%a+)$")
    local pid, frame = N.Int(ps, 1, 159999), N.Int(fs, 0, 16000000)
    if pid == nil or frame == nil then return false end
    if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
        and type(MCFPlayers.SoundEvents.Fx) == "function" then
        MCF_Invoke(MCFPlayers.SoundEvents.Fx, (mode == "stop") and "drinkstop" or "drink", pid, nil, frame)
    end
    return true
end
function MCF_PlayerEatHold(frame)  -- 外部输入入口：只是"开始蓄力"，满 EatHoldFrames 才会真的吃
    if foodHeld then return true end  -- 已经在蓄力了，重复按下直接当成已处理
    if PanelOpen() then return false end  -- 面板打开时右键归面板，不进食（原版开界面也不能吃）
    local actor = A.GetControlled()  -- 本机当前人物
    if not actor or not A.IsAlive(actor) or not N.Alive(actor.playerId) then return false end
    local slot = A.SelectedBagSlot(actor)  -- 当前手持格子
    local entry = slot and P.Slot(actor, slot) or nil  -- 本地手持内容
    if entry == nil or not P.FoodOf(entry.item) then return false end  -- 没拿食物：交还按键
    if not EatWanted(actor.playerId) then return false end  -- 满饥饿满血：吃了没用，照样交还按键
    foodHeld = true; foodOwner = actor.playerId; foodSlot = slot; foodItem = entry.item
    eatHoldFrame = tonumber(frame) or tonumber(data.mcfFrame) or N.frame or 0
    EatChew(foodOwner, "start", eatHoldFrame)  -- 咀嚼声从按下的这一刻开始
    return true
end
function mcf_player_input_state()  -- 提供本地输入意图 仅用于框架请求生成 不可作为共同状态来源
    local actor = A.GetControlled()  -- 本机当前人物
    if not actor then return { alive = false } end
    local pid = actor.playerId  -- 稳定人物编号
    local slot = A.SelectedBagSlot(actor)  -- 当前快捷栏对应的背包槽位
    local rec = N.Canonical(pid)  -- 最新共同记录
    local entry = slot and P.Slot(actor, slot) or nil  -- 本机当前手持物品
    local item = entry and entry.item or ""  -- 本机手持名称
    local tool = P.ToolOf and P.ToolOf(item) or nil  -- 手持采掘工具信息
    return { alive = A.IsAlive(actor) and N.Alive(pid), pid = pid, slot = slot, item = item, count = entry and (tonumber(entry.count) or 0) or 0, food = P.FoodOf(item) ~= nil, generation = rec and (rec.actionGeneration or 0) or 0, x = actor.x, y = actor.y, tool = tool, open = PanelOpen() }
end
function mcf_players_action_record(pid)  -- 从共同记录提供可校验的游戏操作上下文
    local rec = N.Canonical(pid)  -- 共同人物记录
    if not rec then return nil end
    -- facing：人物左右朝向（±1，共同记录里由姿态广播维护）。
    -- 双格床这类"按面朝方向展开"的放置要用它；±1 之外的值一律按 +1（东）处理。
    -- ★ worldIndex 必须回带：共同事件的动作闸门要拿它比对请求包里的维度。
    -- 旧写法漏了这个字段，闸门读到的恒是 nil → 按 0（主世界）处理，
    -- 于是下界 / 末地里的挖放操作全部被判 dim_mismatch 拒绝
    -- （日志：reject action reason=dim_mismatch col=16 row=36 name=netherrack）。
    return { alive = N.Alive(pid), id = rec.id, x = rec.x, y = rec.y, teamId = rec.teamId, facing = (tonumber(rec.facing) == -1) and -1 or 1, worldIndex = math.floor(tonumber(rec.worldIndex) or 0), generation = rec.actionGeneration or 0, revision = rec.inventoryRevision or 0, slots = N.Copy(rec.slots or {}), held = rec.held or "", pending = false }
end
function mcf_players_shared_consume(pid, slot, item, generation)  -- 共同放置事件原子扣除一个物品
    local rec = N.Canonical(pid)  -- 共同人物记录
    if not N.Alive(pid) or (rec.actionGeneration or 0) ~= generation then return false end
    local entry = rec.slots and rec.slots[slot]  -- 共同背包槽位
    if not entry or entry.item ~= item or (tonumber(entry.count) or 0) < 1 then return false end
    N.SharedCall(P.SetSlot, pid, slot, item, entry.count - 1)
    MCFNet.BumpInventory(rec)
    return true
end
-- 物品断裂音（表现层）：读 config/sound.lua 的 C.Player.itemBreak，
-- 空表 / 未配置 = 静默。各端在同一个共同事件里各自播，位置取共同记录。
-- 词条统一解包：共同记录里 ench 可能是 table 或 sid.lua 的打包字符串。
local function SharedEnch(entry)
    local e = entry and entry.ench
    if type(e) == "string" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        e = MCF_ENCH.Unpack(e)
    end
    return type(e) == "table" and e or nil
end
local function SharedUnbreakingLoss(entry, amount)
    local ench = SharedEnch(entry)
    local lv = math.floor(tonumber(ench and ench.unbreaking) or 0)
    if lv <= 0 then return amount end
    if lv > 3 then lv = 3 end
    local out = 0
    for i = 1, amount do
        local skip = false
        if type(MCFRandPool) == "table" and type(MCFRandPool.TakeInt) == "function" then
            skip = MCFRandPool.TakeInt(1, lv + 1) > 1
        end
        if not skip then out = out + 1 end
    end
    return out
end
local function PlayItemBreakSound(rec)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table"
        or type(Grid.Sound.PlayAt) ~= "function" then return false end
    local conf = Grid.SoundConfig
    local player = (type(conf) == "table") and conf.Player or nil
    local entry = (type(player) == "table") and player.itemBreak or nil
    if type(entry) ~= "table" then return false end
    local x = tonumber(rec.x)
    local y = tonumber(rec.y)
    if x == nil or y == nil then return false end
    return MCF_Invoke(Grid.Sound.PlayAt, entry, x, y) == true
end
-- 共同结算扣一件背包槽位物品的耐久：归零销毁（清槽 + 断裂音）。
-- 只在共同事件里调（与 mcf_players_shared_consume 同一上下文要求）；
-- amount 至少扣 1。generation 校验与放置链路对齐（nil = 不校验代数）。
function mcf_players_shared_damage_item(pid, slot, item, generation, amount)
-- 起床战争局禁用耐久系统：床战里物品不消耗，直接跳过（挖掘 / 近战 / 盾牌全走这里）
    if P.DurabilityDisabled() == true then return false end
    local rec = N.Canonical(pid)  -- 共同人物记录
    if type(rec) ~= "table" or not N.Alive(pid) then return false end
    if generation ~= nil and (rec.actionGeneration or 0) ~= generation then return false end
    local entry = rec.slots and rec.slots[slot]  -- 共同背包槽位
    if type(entry) ~= "table" or entry.item ~= item then return false end
    local maxDur = P.MaxDurOf(item)  -- 耐久上限（无耐久定义的物品不扣）
    if (maxDur or 0) <= 0 then return false end
    local dur = math.floor(tonumber(entry.dur) or maxDur)  -- 当前耐久（没写按满算）
-- 耐久：共同事件内全端按同一 MCFRandPool 流抽取，避免各端扣出不同耐久。
    amount = SharedUnbreakingLoss(entry, math.max(1, math.floor(tonumber(amount) or 1)))
    if amount <= 0 then return true end
    dur = dur - amount
    if dur <= 0 then
        N.SharedCall(P.SetSlot, pid, slot, nil, 0)  -- 归零销毁：整格清空
        PlayItemBreakSound(rec)
    else
        N.SharedCall(P.SetSlotDur, pid, slot, dur)
    end
    MCFNet.BumpInventory(rec)
    return true
end
-- 共同结算扣一件穿在身上的护具耐久：归零脱下（遮罩由事务泵自动刷新）。
-- worn 本体是纯字符串，耐久存并行表 rec.wornDur（NormalizeRecord 兜底规整）。
function mcf_players_shared_damage_worn(pid, slot, amount)
-- 起床战争局禁用耐久系统：护甲不消耗、永不脱落，直接跳过
    if P.DurabilityDisabled() == true then return false end
    local rec = N.Canonical(pid)  -- 共同人物记录
    if type(rec) ~= "table" or not N.Alive(pid) then return false end
    local item = rec.worn and rec.worn[slot]  -- 身上这件护具的物品名
    if type(item) ~= "string" or item == "" then return false end
    local maxDur = P.MaxDurOf(item)  -- 耐久上限（无耐久定义的护具不扣）
    if (maxDur or 0) <= 0 then return false end
    local dur = math.floor(tonumber(rec.wornDur and rec.wornDur[slot]) or maxDur)
-- 护具耐久同样吃耐久词条（共同记录 wornEnch 是表或打包串）。
    local wornEntry = { ench = rec.wornEnch and rec.wornEnch[slot] or nil }
    amount = SharedUnbreakingLoss(wornEntry, math.max(1, math.floor(tonumber(amount) or 1)))
    if amount <= 0 then return true end
    dur = dur - amount
    if dur <= 0 then
        N.SharedCall(P.SetWorn, pid, slot, nil)  -- 归零脱下
        PlayItemBreakSound(rec)
    else
        N.SharedCall(P.SetWornDur, pid, slot, dur)
    end
    MCFNet.BumpInventory(rec)
    return true
end
function V.Eat(actor, frame)  -- 本地食用仅发送请求 不提前扣除物品或增加生命值
    if not actor or not N.Alive(actor.playerId) or type(SendScriptEvent) ~= "function" then return false end
    local pid = actor.playerId  -- 操作者稳定编号
    local key = tostring(pid)  -- 本地请求缓存键
    frame = tonumber(frame) or N.frame
    if frame < (eatNext[key] or 0) then return false end
    N.Pump(frame)
    if N.pending[key] then return false end
    local slot = A.SelectedBagSlot(actor)  -- 共同背包中对应的格子
    local rec = N.Canonical(pid)  -- 共同玩家记录
    local entry = slot and rec.slots and rec.slots[slot] or nil  -- 共同食物堆叠
    local info = entry and P.FoodOf(entry.item) or nil  -- 食物定义
    if not info or (tonumber(entry.count) or 0) < 1 then return false end
    local vitals = rec.vitals  -- 当前共同生命值
    if vitals and vitals.hunger >= vitals.hungerMax and vitals.hp >= vitals.hpMax and (vitals.saturation or 0) >= V.settings.saturationMax
        and type(V.FoodEffect) == "function" and V.FoodEffect(entry.item) == nil then return false end
    local seq = math.max(eatSequences[key] or 0, vitals and vitals.eatSeq or 0) + 1  -- 单调食用请求序号
    local packet = table.concat({ tostring(pid), tostring(seq), tostring(slot), entry.item, tostring(rec.actionGeneration or 0) }, "|")  -- 仅发送身份和目标槽位 不发送自称的收益值
    if #packet > 120 then return false end
    eatSequences[key] = seq
    eatNext[key] = frame + EatHoldFrames()  -- 下一次请求至少再等一个完整进食时长（1.6 秒）
    SendScriptEvent("MCF_PlayerVitalsEat", string.format("%q", packet), MCF_Target("_mcf_players"), true)
    return true
end
function V.OnEat(params)  -- 共同验证存活 食物 槽位 冷却后一起扣物品和结算收益
    if type(params) ~= "string" then return false end
    local ps, ss, slotText, item, lifeText = params:match("^(%d+)|(%d+)|(%d+)|([%w_]+)|(%d+)$")  -- 食用请求字段
    local pid = N.Int(ps, 1, 159999)  -- 操作者编号
    local seq = N.Int(ss, 1, 16000000)  -- 食用序号
    local slot = N.Int(slotText, 1, P.SLOT_COUNT or 36)  -- 食物格子
    local generation = N.Int(lifeText, 0, 16000000)  -- 请求时的生命代数
    if not pid or not seq or not slot or not generation or not N.Alive(pid) then return false end
    local rec = N.Canonical(pid)  -- 共同玩家记录
    local vitals = V.Normalize(rec)  -- 已保存的共同生命数据
    local frame = data.mcfFrame or 0  -- 共同物理帧
    if generation ~= (rec.actionGeneration or 0) or seq <= (vitals.eatSeq or 0) or frame < (vitals.eatUntil or 0) then return false end
    local entry = rec.slots and rec.slots[slot]  -- 当前实际持有的食物
    if not entry or entry.item ~= item or entry.count < 1 then return false end
    local info = P.FoodOf(item)  -- 所有端从同一物品定义计算收益
    if not info then return false end
-- 注册器钩子：外部模组可以改这一口的收益，也可以借"吃下去"做别的事。
-- mcf_effect_bind("mymod:golden_carrot", "item.eat", function(ctx)
-- ctx.heal = ctx.heal + 4
-- end)
-- ctx.cancelled = true 就是"这一口不算"，物品也不扣。
    if type(MCFRegistry) == "table" and type(MCFRegistry.Emit) == "function" then
        local ctx = {
            item = item, actor = pid, owner = item, frame = frame,
            food = tonumber(info.food) or 0,
            sat = tonumber(info.sat) or ((tonumber(info.food) or 0) * 1.2),
            heal = tonumber(info.heal) or 0,
        }
        MCF_Invoke(MCFRegistry.Emit, "item.eat", ctx)
        if ctx.cancelled == true then return false end
        info = { food = ctx.food, sat = ctx.sat, heal = ctx.heal }
    end
    if vitals.hunger >= vitals.hungerMax and vitals.hp >= vitals.hpMax and (vitals.saturation or 0) >= V.settings.saturationMax
        and type(V.FoodEffect) == "function" and V.FoodEffect(item) == nil then
        return false
    end
    N.SharedCall(P.SetSlot, pid, slot, item, entry.count - 1)
    vitals.eatSeq = seq
    vitals.eatUntil = frame + EatHoldFrames()  -- 共同冷却 = 一个完整进食时长（对齐原版 1.6 秒一口）
    vitals.hunger = math.min(vitals.hungerMax, vitals.hunger + math.max(0, math.floor(tonumber(info.food) or 0)))
    vitals.saturation = math.min(V.settings.saturationMax, (vitals.saturation or 0) + math.max(0, tonumber(info.sat) or ((tonumber(info.food) or 0) * 1.2)))
    vitals.hp = math.min(vitals.hpMax, vitals.hp + math.max(0, math.floor(tonumber(info.heal) or 0)))
-- 金苹果 / 附魔金苹果：食物附带效果（吸收 / 再生 / 抗性 / 抗火）全端同帧写入
    local fx = nil
    if type(V.FoodEffect) == "function" then fx = V.FoodEffect(item) end
    if type(fx) == "table" then
        local sV = V.settings
        if (tonumber(fx.absorbLevel) or 0) > 0 and (tonumber(fx.absorbSeconds) or 0) > 0 then
            local cap = math.max(0, (tonumber(sV.absorbPerLevel) or 4)
                * (tonumber(fx.absorbLevel) or 0))
            vitals.absorbMax = cap
-- 原版口径：同类效果取更强的那个，直接顶满
            vitals.absorbHp = cap
            vitals.absorbUntil = frame + math.floor((tonumber(fx.absorbSeconds) or 0) * 25 + 0.5)
        end
        if (tonumber(fx.regenLevel) or 0) > 0 and (tonumber(fx.regenSeconds) or 0) > 0 then
            local lvl = math.floor(tonumber(fx.regenLevel) or 0)
            if lvl > 4 then lvl = 4 end
            vitals.regenLevel = lvl
            vitals.regenUntil = frame + math.floor((tonumber(fx.regenSeconds) or 0) * 25 + 0.5)
            vitals.regenCarry = 0
        end
        if (tonumber(fx.resistLevel) or 0) > 0 and (tonumber(fx.resistSeconds) or 0) > 0 then
            vitals.resistLevel = math.min(4, math.floor(tonumber(fx.resistLevel) or 0))
            vitals.resistUntil = frame + math.floor((tonumber(fx.resistSeconds) or 0) * 25 + 0.5)
        end
        if (tonumber(fx.fireResistSeconds) or 0) > 0 then
            local untilFrame = frame + math.floor((tonumber(fx.fireResistSeconds) or 0) * 25 + 0.5)
            if untilFrame > (tonumber(vitals.fireResistUntil) or 0) then
                vitals.fireResistUntil = untilFrame
            end
        end
    end
    MCFNet.BumpInventory(rec)
-- 进食音效：共同结算成功才发打嗝（咀嚼声在蓄力开始时由 MCF_PlayerEatChew 发出，
-- 算下来整段咀嚼正好铺满 1.6 秒的蓄力，吃完这一口时才补一声 burp）
    if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
        and type(MCFPlayers.SoundEvents.Fx) == "function" then
        MCF_Invoke(MCFPlayers.SoundEvents.Fx, "burp", pid, nil, data.mcfFrame or frame)
    end
    return true
end
function N.SendHit(pid, damage, source, frame, kb, igniteSeconds, mobDef)  -- 将攻击者身份和生命代数与命中输入一起发送
    local actor = A.GetControlled()  -- 当前本地操作者
    if not actor or type(SendScriptEvent) ~= "function" then
        if MCF_KB_DEBUG == true and IsExplosionSource(source) and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] SEND FAIL no-actor pid=" .. tostring(pid))
        end
        return false
    end
    local attacker = tonumber(actor.playerId)  -- 事件声明的攻击者（稳定人物编号）
    if attacker == nil then
        if MCF_KB_DEBUG == true and IsExplosionSource(source) and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] SEND FAIL no-attacker pid=" .. tostring(pid))
        end
        return false
    end
    local key = tostring(attacker)  -- 发送序号缓存键
-- 自杀（Ctrl+K）：自己打自己，**不走**下面那套"攻击者 -> 受击者"校验。
-- 两个原因：
-- ① 重进接管 / 刚出生时共同记录可能还没建好（N.Canonical 返回 nil），
-- 原来的 `tonumber(rec.hitRequestSequence)` 会直接 nil 索引抛错，
-- 被 MCF_Invoke 吞成一行日志 —— 玩家看到的就是"按了没反应"；
-- ② attacker == pid 时 hitRequests 的去重键是自指的，语义不成立。
-- generation 段固定写 0：接收端的自杀分支不校验生命代数。
    if tostring(source) == "suicide" then
        local target = tonumber(pid)
        if target == nil then return false end
        local sequence = (suicideSequences[key] or 0) + 1  -- 自杀独立序号，不和普通命中抢
        suicideSequences[key] = sequence
        local packet = table.concat({ tostring(attacker), "0", tostring(target), tostring(sequence),
            tostring(math.floor(tonumber(damage) or 0)), "suicide", "0" }, "|")
        if #packet > 120 then return false end
        SendScriptEvent("MCF_PlayerVitalsHit", string.format("%q", packet), MCF_Target("_mcf_players"), true)
        return true
    end
    if not N.Alive(actor.playerId) then
        if MCF_KB_DEBUG == true and IsExplosionSource(source) and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] SEND FAIL not-alive pid=" .. tostring(pid))
        end
        return false
    end
    local rec = N.Canonical(attacker)  -- 攻击者共同记录
    local sequence = math.max(hitSequences[key] or 0, tonumber(rec and rec.hitRequestSequence) or 0) + 1  -- 攻击者独立请求序号
    hitSequences[key] = sequence
-- kb 两种口径：数字（±1 水平，近战 / 弓照旧）或 "x:y" 小数向量（360° 击退，
-- 爆炸系统已序列化好，原样入包）。分量范围由消费端归一兜底。
    local kbText
    if type(kb) == "string" and kb:match("^%-?%d+%.%d+:%-?%d+%.%d+$") ~= nil then
        kbText = kb
    else
        kbText = tostring(math.floor(tonumber(kb) or 0))
    end
    local packet = table.concat({ tostring(attacker), tostring(rec and rec.actionGeneration or 0), tostring(pid), tostring(sequence), tostring(math.floor(tonumber(damage) or 0)), tostring(source or ""), kbText, tostring(math.floor(tonumber(A.SelectedBagSlot(actor)) or 0)) }, "|")  -- 完整共同命中输入（第8段=攻击者手持背包槽，扣武器耐久用）
    local burn = tonumber(igniteSeconds)
    local burnText = nil  -- 第9段可选：命中后传递的燃烧秒数
    if burn ~= nil and burn == burn and burn > 0 then
        if burn > 60 then burn = 60 end
        burnText = string.format("%.2f", burn)
    end
    local mobToken = nil  -- 第10段可选：生物箭发射者图鉴 id
    if type(mobDef) == "string" and #mobDef <= 40 and mobDef:match("^[%w_]+$") ~= nil then
        mobToken = mobDef
    end
    if burnText ~= nil then
        packet = packet .. "|" .. burnText
    end
    if mobToken ~= nil then
        if burnText == nil then packet = packet .. "|0" end
        packet = packet .. "|" .. mobToken
    end
    if #packet > 120 then
        if MCF_KB_DEBUG == true and IsExplosionSource(source) and type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] SEND FAIL packet-too-long len=" .. tostring(#packet))
        end
        return false
    end
    SendScriptEvent("MCF_PlayerVitalsHit", string.format("%q", packet), MCF_Target("_mcf_players"), true)
    return true
end
local oldHit = V.OnHit  -- 原来的护甲和击退结算实现
-- 发育保护**不挡**的环境伤害来源：这些伤害不是玩家之间打架，
-- 毒圈 / 摔落 / 岩浆 等必须照样生效，否则"出圈不掉血""摔不死"。
-- 与 01_settings.lua 的 V.ARMOR_BYPASS_SOURCES 同源（那边是免护甲，这边是免保护）。
local PROTECT_IGNORE_SOURCES = {
    zone = true, fall = true, squeeze = true, drown = true,
    fire = true, lava = true, void = true, starve = true,
-- suicide = 自己按 Ctrl+K 求死。发育保护挡的是"别人打你"，不能挡自己，
-- 否则保护期（详情投票 protect 组）内连按三次 Ctrl+K 只出提示、人不死。
    suicide = true,
}
-- 死因提示（纯表现，各端各自弹）：本机操控玩家死亡时右上角弹一条。
-- 文案走 MCF_DynamicUI_Show 的 UTF-8 普通字符串，不转宽字符；
-- 引擎侧拿不到玩家名，玩家击杀统一写"对手"，武器名经 mcf_items_label 本地化。
local DEATH_SOURCE_TEXT = {
    Chinese = {
        fall = "摔落", lava = "岩浆", magma = "岩浆", fire = "火焰",
        void = "虚空", zone = "毒圈", drown = "窒息", squeeze = "挤压",
        starve = "饥饿", explosion = "爆炸", anvil_fall = "坠落的铁砧", sand_fall = "坠落的沙子",
-- 药水致死：自己喝下 / 被喷溅药水波及
        potion_damage = "瞬间伤害药水", potion_poison = "中毒",
        potion = "药水",
-- 生物攻击 / 状态效果持续伤害（着火兜底 "buff"）
        mob = "生物", buff = "状态效果",
-- 远程 / 近战等战斗来源（怪物射出的箭也是 arrow，不能把英文源名直接露给玩家）
        arrow = "箭", arrow_punch1 = "箭", arrow_punch2 = "箭",
        melee = "近战", breach = "破甲攻击", knockback = "击退攻击",
        melee_kb1 = "近战", melee_kb2 = "近战",
        explosion_fire = "爆炸火焰", explosion_wind = "爆炸气浪", explosion_creeper = "苦力怕爆炸",
        rod = "鱼竿拉拽",
    },
    English = {
        fall = "fall damage", lava = "lava", magma = "lava", fire = "fire",
        void = "the void", zone = "the border", drown = "suffocation",
        squeeze = "suffocation", starve = "starvation", explosion = "an explosion",
        anvil_fall = "a falling anvil", sand_fall = "falling sand",
        potion_damage = "a potion of harming", potion_poison = "poison",
        potion = "a potion",
        mob = "a mob", buff = "a status effect",
        arrow = "an arrow", arrow_punch1 = "an arrow", arrow_punch2 = "an arrow",
        melee = "melee", breach = "an armor-piercing blow", knockback = "a knockback blow",
        melee_kb1 = "melee", melee_kb2 = "melee",
        explosion_fire = "a fiery explosion", explosion_wind = "a blast wave", explosion_creeper = "a creeper explosion",
        rod = "a fishing rod",
    },
    Russian = {
        fall = "падение с высоты", lava = "лава", magma = "лава", fire = "огонь",
        void = "пустота", zone = "граница", drown = "удушье", squeeze = "удушье",
        starve = "голод", explosion = "взрыв", anvil_fall = "падающая наковальня", sand_fall = "падающий песок",
        potion_damage = "зелье урона", potion_poison = "отравление",
        potion = "зелье",
        mob = "существо", buff = "эффект",
        arrow = "стрела", arrow_punch1 = "стрела", arrow_punch2 = "стрела",
        melee = "ближний бой", breach = "бронебойный удар", knockback = "удар с отталкиванием",
        melee_kb1 = "ближний бой", melee_kb2 = "ближний бой",
        explosion_fire = "огненный взрыв", explosion_wind = "взрывная волна", explosion_creeper = "взрыв крипера",
        rod = "удочка",
    },
}
-- 生物死因：伤害源写成 mob:<def>，死亡提示显示具体生物名而不是“生物”
local MOB_SOURCE_TEXT = {
    Chinese = {
        zombie = "僵尸", skeleton = "骷髅", creeper = "苦力怕",
        spider = "蜘蛛", piglin = "猪灵", zombified_piglin = "僵尸猪灵", spider_boss = "蜘蛛Boss",
    },
    English = {
        zombie = "a zombie", skeleton = "a skeleton", creeper = "a creeper",
        spider = "a spider", piglin = "a piglin", zombified_piglin = "a zombified piglin", spider_boss = "a spider boss",
    },
    Russian = {
        zombie = "зомби", skeleton = "скелет", creeper = "крипер",
        spider = "паук", piglin = "пиглин", zombified_piglin = "зомбифицированный пиглин", spider_boss = "паук-босс",
    },
}
local function SourceLabel(source, lang)
    local key = tostring(source or "")
    if key:sub(1, 4) == "mob:" then
        local mob = key:sub(5)
        -- 注册名是 monster_<key>（见 monsters.RegisterMob），死因表按短名登记
        mob = mob:gsub("^monster_", "")
        local map = MOB_SOURCE_TEXT[lang] or MOB_SOURCE_TEXT.English
        if map[mob] ~= nil then return map[mob] end
        if lang == "Chinese" then return "生物" end
        if lang == "Russian" then return "существо" end
        return "a mob"
    end
    local map = DEATH_SOURCE_TEXT[lang] or DEATH_SOURCE_TEXT.English
    if (type(map) == "table") and map[key] ~= nil then return map[key] end
-- 兼容带等级的来源名（未来新增等级也不至于把英文源名直接显示给玩家）
    local arrowLv = key:match("^arrow_punch%d+$")
    if arrowLv ~= nil and map.arrow ~= nil then return map.arrow end
    local meleeLv = key:match("^melee_kb%d+$")
    if meleeLv ~= nil and map.melee ~= nil then return map.melee end
    return nil
end
local function DeathLang()
    if type(MCF_Language) == "table" then
        local cur = MCF_Language.current
        if cur == "Russian" or cur == "Chinese" or cur == "English" then return cur end
    end
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.IsChinese) == "function"
        and Grid.Utils.IsChinese() ~= true then
        return "English"
    end
    return "Chinese"
end
-- 死因短标签（死亡播报用）：zh / en 按 IsChinese 判定，认不出的原样返回
function V.DeathCauseLabel(source)
    local what = SourceLabel(source, DeathLang())
    if what == nil or what == "" then what = tostring(source or "") end
    return what
end
local function ApplyHitIgnite(pid, seconds)
    seconds = tonumber(seconds)
    if seconds == nil or seconds <= 0 then return false end
    if seconds > 60 then seconds = 60 end
    if type(V.IsFireImmune) == "function" then
        local okI, immune = MCF_Invoke(V.IsFireImmune, pid)
        if okI and immune == true then return false end
    end
    local rec = N.Canonical(pid)
    if type(rec) == "table" and type(rec.vitals) == "table" and rec.vitals.dead == true then
        return false
    end
    local Buffs = P.Buffs
    if type(Buffs) ~= "table" or type(Buffs.Apply) ~= "function" then return false end
    local actor = A.GetControlled()
    local localPid = (type(actor) == "table") and tonumber(actor.playerId) or nil
    if actor ~= nil and localPid ~= pid then actor = nil end
    if actor == nil and type(P.Remote) == "table" and type(P.Remote.ghosts) == "table" then
        local g = P.Remote.ghosts[pid]
        if type(g) == "table" and type(g.actor) == "table" then actor = g.actor end
    end
    if actor == nil and type(P.ActorOf) == "function" then
        local okA, got = MCF_Invoke(P.ActorOf, pid)
        if okA and type(got) == "table" then actor = got end
    end
    if type(actor) ~= "table" then return false end
    if localPid ~= pid then actor.mcfNoBroadcastFx = true end
    local okB, applied = MCF_Invoke(Buffs.Apply, actor, "fire", seconds, "mob")
    return okB and applied == true
end
function V.OnHit(params, frame)  -- 在共同结算前阻止死亡攻击和不同攻击者的序号冲突
    if type(params) ~= "string" then return false end
-- ★ 击退调试：所有命中包落盘（MCF_KB_DEBUG 见 config/explosion.lua）
    if MCF_KB_DEBUG == true then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] PKT frame=" .. tostring(frame) .. " " .. params)
        end
    end
-- kb 段两种口径：整数（±1 水平）或 "x:y" 小数向量（360° 击退，爆炸系统）
-- 第8段可选 = 攻击者手持背包槽（扣武器耐久用）；第9段可选 = 命中传递的燃烧秒数；第10段可选 = 生物箭发射者
    local as, gs, ps, ss, ds, source, ks, slotText, burnText, mobText =
        params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|([%-%.%d:]+)|(%d+)|([%d%.]+)|([%w_]+)$")  -- 新命中协议字段
    if slotText == nil then
        as, gs, ps, ss, ds, source, ks, slotText, burnText =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|([%-%.%d:]+)|(%d+)|([%d%.]+)$")
    end
    if slotText == nil then
        as, gs, ps, ss, ds, source, ks, slotText =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|([%-%.%d:]+)|(%d+)$")
    end
    if slotText == nil then
        as, gs, ps, ss, ds, source, ks =
            params:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|([%-%.%d:]+)$")  -- 7 段旧格式
    end
    local mobDef = nil  -- 生物箭发射者图鉴 id，非生物箭为空
    if type(mobText) == "string" and #mobText <= 40 and mobText:match("^[%w_]+$") ~= nil then
        mobDef = mobText
    end
    local igniteSeconds = tonumber(burnText)
    if igniteSeconds == nil or igniteSeconds ~= igniteSeconds or igniteSeconds <= 0 or igniteSeconds > 60 then
        igniteSeconds = nil
    end
-- ★ 保护门必须在解析出 source **之后**再判：旧代码在解析前就 return false，
-- 把"毒圈伤害"这类环境伤害也一起挡了 —— 表现就是"玩家在毒圈外不掉血"。
    local pf = type(data) == "table" and data.mcfProtect or nil
    if type(pf) == "table"
        and (tonumber(pf.endFrame) or 0) > (tonumber(data.mcfFrame) or frame or 0) then
        local src = tostring(source or "")
        if PROTECT_IGNORE_SOURCES[src] ~= true then return false end
    end
    local attacker, pid = N.Int(as, 1, 159999), N.Int(ps, 1, 159999)  -- 攻击者和受击者
    local generation, sequence = N.Int(gs, 0, 16000000), N.Int(ss, 1, 16000000)  -- 生命代数与独立请求号
    local damage = N.Int(ds, 0, 1000)
-- kb 向量口径（"x:y"）：不走整数校验，原样透传给护甲结算（02_survival）解析；
-- 分量范围 / 长度由消费端（Control.ApplyKnockback）归一兜底
    local kbVec = (type(ks) == "string" and ks:match("^%-?%d+%.%d+:%-?%d+%.%d+$") ~= nil) and ks or nil
    local knockback = kbVec or N.Int(ks, -100000, 100000)  -- 已广播的命中数值
    if MCF_KB_DEBUG == true and knockback == nil
        and (IsExplosionSource(source) or kbVec ~= nil) then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF:KB] PKT DROP kbparse ks=" .. tostring(ks))
        end
    end
-- 自杀（Ctrl+K）：自己按的求死键，单独出口，**不套**"攻击者打受击者"那套校验：
-- · 不校验生命代数（发包时 generation 固定写 0）：重进接管期间代数可能还没对齐，
-- 走普通分支会被 `generation ~= sender.actionGeneration` 静默丢掉；
-- · 不用 target.hitRequests[attacker] 去重 —— attacker == pid 时这个键是自指的，
-- 还会污染"别人打我"的序号，改用 vitals.suicideSeq 自己的单调号；
-- · 保护门在上面已经放行了 suicide（见 PROTECT_IGNORE_SOURCES）。
    if source == "suicide" then
        if not attacker or not pid or not sequence or not damage then return false end
        if attacker ~= pid then return false end  -- 自杀只允许打自己
        local selfTarget = N.Canonical(pid)  -- 共同受击者记录（＝自己）
        if type(selfTarget) ~= "table" then
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, "[MCF.Vitals] suicide drop no-shared-record pid="
                    .. tostring(pid))
            end
            return false
        end
        local sv = V.Normalize(selfTarget)  -- 自己的共同生命数据
        if type(sv) ~= "table" or sv.dead == true then return false end
        if sequence <= (tonumber(sv.suicideSeq) or 0) then return false end  -- 幂等：重发只算一次
        sv.suicideSeq = sequence
-- 至少扣 1 点，保证一定能打死（suicide 已在 ARMOR_BYPASS_SOURCES 里免护甲）
        V.ApplyDamage(pid, math.max(1, damage), frame, nil, "suicide")
        return true
    end
    if not attacker or not pid or not generation or not sequence or not damage or not knockback or not N.Alive(attacker) then return false end
    local sender = N.Canonical(attacker)  -- 共同攻击者记录
    local target = N.Canonical(pid)  -- 共同受击者记录
    if type(sender) ~= "table" or type(target) ~= "table" then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Vitals] hit drop no-shared-record target="
                .. tostring(pid) .. " sender=" .. tostring(attacker)
                .. " targetRec=" .. tostring(type(target))
                .. " senderRec=" .. tostring(type(sender)))
        end
        return false
    end
    local tvitals = target.vitals  -- 受击者共同生命值
    if type(tvitals) == "table" then
        if tvitals.dead == true then return false end
        local thp = tonumber(tvitals.hp)  -- 受击者当前血量
        if thp ~= nil and thp <= 0 then return false end
    end
    if generation ~= (sender.actionGeneration or 0) then return false end
    local meleeEnch = (type(source) == "string" and source:match("^melee_kb(%d+)$") ~= nil)
    local melee = source == "melee" or source == "sweep" or source == "knockback" or meleeEnch
    if melee and (tonumber(sender.worldIndex) or 0) ~= (tonumber(target.worldIndex) or 0) then return false end
    target.hitRequests = target.hitRequests or {}
    local key = tostring(attacker)  -- 当前攻击者的独立去重键
    if sequence <= (target.hitRequests[key] or 0) then return false end
-- 同一攻击者同一物理帧的第二次命中：近战攻速不可能做到，多半是异常包。
-- ★ 只记日志不丢弃：丢不丢取决于"包在本端落在哪一帧"，各端结论会不同，
-- 血量从此分叉（误判死亡 → 击杀确认强杀活人的根源）。
-- 防重放由上面的序号幂等兜底；各端收到即同算，最终血量收敛一致。
    local frameNow = math.floor(tonumber(data.mcfFrame) or tonumber(frame) or 0)
    target.lastHitFrameByAttacker = target.lastHitFrameByAttacker or {}
    if target.lastHitFrameByAttacker[key] == frameNow then
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Combat] duplicate-hit same-frame attacker=%s pid=%s frame=%d seq=%d",
                tostring(attacker), tostring(pid), frameNow, sequence))
        end
    end
    target.lastHitFrameByAttacker[key] = frameNow
    target.hitRequests[key] = sequence
    sender.hitRequestSequence = math.max(sender.hitRequestSequence or 0, sequence)
-- 近战命中扣攻击者武器耐久（原版口径）：每次命中目标扣一次 —— 剑 / 锄 / 矛 /
-- 重锤 / 击退棒扣 1，其它工具扣 2。槽位取发包时攻击者的手持格（第 8 段），
-- 被盾牌挡下也照扣（命中实体即消耗）；空手 / 无耐久物品不扣。
    if slotText ~= nil and melee then
        local heldSlot = N.Int(slotText, 1, P.SLOT_COUNT or 36)
        local heldEntry = (heldSlot ~= nil) and sender.slots and sender.slots[heldSlot] or nil
        if heldSlot ~= nil and type(heldEntry) == "table" and heldEntry.item ~= nil
            and heldEntry.item ~= "" then
            local heldName = tostring(heldEntry.item)
            local durabilityCost = 2  -- 工具命中扣 2（原版口径）
            local wkind = P.WeaponKindOf and P.WeaponKindOf(heldName) or nil
            if wkind == "sword" or wkind == "hoe" or wkind == "spear"
                or wkind == "mace" or wkind == "knockback" then
                durabilityCost = 1  -- 武器类命中扣 1
            end
            mcf_players_shared_damage_item(attacker, heldSlot, heldName, nil, durabilityCost)
        end
    end
    local vitals = V.Normalize(target)  -- 受击者共同生命数据
    local shieldCfg = nil
    if type(MCFActors) == "table" and type(MCFActors.Settings) == "table" then
        shieldCfg = MCFActors.Settings.Shield
    end
    local targetBlocking = false
    if type(shieldCfg) == "table" and shieldCfg.Enabled ~= false then
-- 只有"可格挡来源"才谈得上格挡成功（摔伤/窒息不该砸出盾牌声、也不该减击退）
        local src = tostring(source or "")
-- 击退附魔把来源写成 melee_kbN；盾牌白名单按基类 melee 查，
-- 否则这一下会绕过格挡音 / 击退削减。
        if src:match("^melee_kb%d+$") ~= nil then src = "melee" end
-- ★ 火焰弹的来源变体（"explosion_fire"，见 explosion.lua）在盾牌表里按基类查：
-- 表里哪天写上 explosion = true，火焰弹与 TNT 一起被挡，
-- 不会因为多了个后缀就悄悄绕过盾牌。
        if src == "explosion_fire" then src = "explosion" end
        local list = shieldCfg.BlockSources
        if type(list) ~= "table" or list[src] == true then
            if type(V.IsBlockingShared) == "function" then
                local okB, blocking = MCF_Invoke(V.IsBlockingShared, pid)
                targetBlocking = (okB == true and blocking == true)
            elseif type(V.IsBlockingPid) == "function" then
                local okB, blocking = MCF_Invoke(V.IsBlockingPid, pid)
                targetBlocking = (okB == true and blocking == true)
            end
        end
    end
    if targetBlocking then
-- 格挡音效（纯表现，各端各播一次）
        if MCFPlayers ~= nil and MCFPlayers.SoundEvents ~= nil
            and type(MCFPlayers.SoundEvents.Fx) == "function" then
            MCF_Invoke(MCFPlayers.SoundEvents.Fx, "shield_block", pid, nil,
                data.mcfFrame or frame or 0)
        end
-- 击退按比例削减（伤害的缩减在 02_survival 的 V.BlockDamage 里做）
        local kbScale = tonumber(shieldCfg.KnockbackScale)
        if kbScale ~= nil and kbScale >= 0 and kbScale < 1 then
-- 向量口径（"x:y"）：两个分量一起缩，方向不变、只有强度打折
            if type(knockback) == "string" then
                local kbx, kby = knockback:match("^(.-):(.-)$")
                kbx, kby = tonumber(kbx), tonumber(kby)
                if kbx ~= nil and kby ~= nil then
                    knockback = string.format("%.3f:%.3f", kbx * kbScale, kby * kbScale)
                end
            else
                knockback = math.floor((tonumber(knockback) or 0) * kbScale + 0.5)
            end
        end
    end
-- 起床战争：记下"这个玩家刚被哪个玩家打过"的击中句柄（10 秒有效）。
-- ★ 攻击者身份只有这里还在作用域里 —— oldHit 走的是 5 段旧协议，
-- 到了 02_survival 的 ApplyDamage / MarkDead 时 attacker 已经丢了。
-- ★ 环境伤害（虚空 / 岩浆 / 摔伤）的 attacker 就是自己，attacker == pid，不记。
    if attacker ~= pid and mobDef == nil and type(Grid) == "table"
        and type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.Note) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.Note, attacker, pid,
            tonumber(data.mcfFrame) or frame or 0)
    end
    local hitAttacker = (mobDef == nil) and attacker or nil  -- 生物击杀不把发包端玩家算作凶手
-- 致命一击展示武器：近战取发包槽位的共同背包物品（空手为 nil），弓/弩取发射武器标识
    local function HitWeaponFromSource(src, sText)
        if src == "crossbow_arrow" then return "crossbow" end
        if src == "arrow" or src == "arrow_punch1" or src == "arrow_punch2"
            or (type(src) == "string" and src:match("^arrow_punch%d+$") ~= nil) then
            return "bow"
        end
        local isMeleeHit = melee or src == "breach" or src == "sweep"
        if isMeleeHit and mobDef == nil then
            local fs = N.Int(sText, 1, P.SLOT_COUNT or 36)
            local fe = (fs ~= nil and sender.slots ~= nil) and sender.slots[fs] or nil
            if type(fe) == "table" and type(fe.item) == "string"
                and fe.item ~= "" and fe.item ~= "air" then
                return fe.item
            end
            return ""
        end
        return nil
    end
    local hitWeapon = HitWeaponFromSource(source, slotText)
    local legacy = table.concat({ tostring(pid), tostring((vitals.hitSeq or 0) + 1), tostring(damage), source, tostring(knockback) }, "|")  -- 交给既有护甲结算的内部参数
    if mobDef ~= nil then
        oldHit(legacy, data.mcfFrame or frame or 0, 0, mobDef, hitWeapon)
    else
        oldHit(legacy, data.mcfFrame or frame or 0, attacker, nil, hitWeapon)
    end
    if igniteSeconds ~= nil then
        local tv = (type(target) == "table" and type(target.vitals) == "table") and target.vitals or nil
        local deadNow = (tv ~= nil and tv.dead == true)
        local hpNow = tv ~= nil and tonumber(tv.hp) or nil
        if not deadNow and (hpNow == nil or hpNow > 0) then
            ApplyHitIgnite(pid, igniteSeconds)
        end
    end
    if type(target.vitals) == "table" and target.vitals.dead == true then
        local client = 0  -- 本机客户端号（拿不到按 0 = 房主）
        if type(GetLocalClientIndex) == "function" then
            client = tonumber(GetLocalClientIndex()) or 0
        end
-- 致命一击的"原武器槽位 / 原武器名 / 受击者生命代数"：只有这里还在作用域里，
-- 死亡补算必须靠它们，不能等接收端再去读攻击者"现在"的手持格。
        local fatalSlot, fatalItem = 0, ""
        if hitWeapon ~= nil and hitWeapon ~= "" and hitWeapon ~= "bow" and hitWeapon ~= "crossbow" then
            local fs = N.Int(slotText, 1, P.SLOT_COUNT or 36)
            if fs ~= nil then fatalSlot, fatalItem = fs, hitWeapon end
        end
        local victimGen = math.floor(tonumber(target.actionGeneration) or 0)
        if math.floor(attacker / 10000) == client then
-- 载荷带上致命一击的序号、伤害与来源：接收端若没应用过这一击，
-- 先按同一来源补算而不是直接置死（来源影响免护甲 / 抗性那套判定）。
-- ★ 第 7~9 段（本版新增）= 致命一击时的**手持格 / 受击者生命代数 / 武器物品名**。
--   为什么必须带上：漏包端补算时要扣武器耐久，而"补算那一刻"攻击者手里
--   早就可能换成别的东西了 —— 旧实现在接收端读 P.HeldSlotOf(attacker)，
--   扣的是当时的手持格，要么扣错物品、要么压根没扣。
--   生命代数用来拒绝"上一轮的死亡确认"把刚复活的人再判死一次。
            local killNote = table.concat({
                tostring(attacker), tostring(pid),
                tostring(math.floor(tonumber(data.mcfFrame) or frame or 0)),
                tostring(sequence), tostring(damage), tostring(source),
                tostring(fatalSlot), tostring(victimGen), tostring(fatalItem) }, "|")
            if mobDef ~= nil then killNote = killNote .. "|" .. mobDef end
            N.killNotes[#N.killNotes + 1] = killNote
        end
    end
    return true
end
-- 死亡确认广播接收端：按死亡帧幂等；能补算就把"漏掉的那一击"按正常伤害管线补上，
-- 只有补算后确实死亡（或本地已死）才置死，避免把还活着的人直接判死。
function V.OnKilled(params, frame)  -- 死亡确认广播接收端 按死亡帧幂等强制死亡
    if type(params) ~= "string" then return false end
-- 按段解析（不是一条大 pattern）：本版第 7~9 段是可选的"致命槽位 / 生命代数 /
-- 武器名"，旧载荷没有这三段，分段解析才不会因为段数变化整条解析失败。
    local seg = {}
    for part in (params .. "|"):gmatch("(.-)|") do seg[#seg + 1] = part end
    local as, ps, fs, ss, ds, srcS = seg[1], seg[2], seg[3], seg[4], seg[5], seg[6]
    local slotS, genS, itemS = seg[7], seg[8], seg[9]
    local mobS = seg[10]  -- 第10段可选：生物箭发射者图鉴 id
    if as == nil then return false end
    local attacker, pid = N.Int(as, 1, 159999), N.Int(ps, 1, 159999)  -- 攻击者与受击者编号
    local noteFrame = N.Int(fs, 0, 16000000)  -- 击杀者结算死亡时的共同帧
    local fatalSeq = N.Int(ss, 0, 16000000)  -- 致命一击的请求序号（旧载荷为 nil）
    local fatalDamage = N.Int(ds, 0, 1000)  -- 致命一击的请求伤害（旧载荷为 nil）
    local fatalSource = (type(srcS) == "string" and srcS ~= "" and srcS:match("^[%w_]+$")) and srcS or "melee"
    local fatalSlot = N.Int(slotS, 0, P.SLOT_COUNT or 36)  -- 致命一击时的武器槽（0 / nil = 旧载荷）
    local fatalGen = N.Int(genS, 0, 16000000)  -- 受击者生命代数（旧载荷为 nil）
    local fatalItem = (type(itemS) == "string" and itemS:match("^[%w_]+$")) and itemS or ""
    local mobDef = nil  -- 生物箭发射者图鉴 id，非生物击杀为空
    if type(mobS) == "string" and #mobS <= 40 and mobS:match("^[%w_]+$") ~= nil then
        mobDef = mobS
    end
    if not attacker or not pid or not noteFrame then return false end
    local target = N.Canonical(pid)  -- 共同受击者记录（不要求攻击者在线：绝对死亡确认）
    if type(target) ~= "table" then return false end
-- ★ 生命代数不符 = 这条确认属于"上一条命"，受击者已经复活：直接丢。
--   不带代数（旧载荷）时放行，保持旧口径。
    if fatalGen ~= nil and fatalGen > 0 then
        local nowGen = math.floor(tonumber(target.actionGeneration) or 0)
        if nowGen > 0 and nowGen ~= fatalGen then
            if type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Combat] kill-confirm dropped: generation %d ~= %d (pid=%s)",
                    fatalGen, nowGen, tostring(pid)))
            end
            return false
        end
    end
    local noted = tonumber(target.deathDropFrame)  -- 本端已处理过的死亡所在共同帧
    if noted ~= nil and noted >= noteFrame then return false end
-- 起床战争：死亡经验转移用的击中句柄。
-- ★ 这条广播是"漏掉命中事件的端"唯一还能拿到攻击者的地方：
-- 在这里补写一次句柄，等下面 ForceDeath → MarkDead 结算时就能找到击杀者，
-- 否则那种端会只扣受害者经验、不给击杀者加 —— 各端经验值就分叉了。
    if attacker ~= pid and mobDef == nil and type(Grid) == "table"
        and type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.Note) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.Note, attacker, pid, noteFrame)
    end
    local v = V.Normalize(target)  -- 受击者当前生命数据
    if v.dead then return true end
-- 补算丢失的致命一击：本地没应用过这一击（序号更高）就把伤害重新走一遍护甲结算。
-- 这样"命中包丢了"的端看到的是一刀正常伤害，而不是血量瞬间归零。
    target.hitRequests = target.hitRequests or {}
    local key = tostring(attacker)
    if fatalSeq ~= nil and fatalDamage ~= nil and fatalDamage > 0
        and fatalSeq > (tonumber(target.hitRequests[key]) or 0) then
        target.hitRequests[key] = fatalSeq
        local legacy = table.concat({ tostring(pid),
            tostring((tonumber(v.hitSeq) or 0) + 1), tostring(fatalDamage),
            fatalSource, "0" }, "|")
-- 补算这一击的武器耐久：漏包端没走过命中包装器的扣耐久分支，这里补扣一次。
-- ★ 必须扣**致命一击当时**的那一格（载荷第 7 段），不能读攻击者"现在"的手持格：
--   补算发生在几百毫秒之后，人早就换过手了 —— 旧写法会扣在错误的物品上，
--   而"正确的那件武器"一点损耗都没有（同步规范 §7.4 的耐久分叉）。
--   物品名也对一遍：格子里的东西已经不是那件武器就整段跳过（宁可少扣，
--   也不能扣到无关物品上 —— 少扣是各端一致的"保守结论"）。
        if attacker ~= pid and fatalSlot ~= nil and fatalSlot > 0 and fatalItem ~= "" then
            local killerRec = N.Canonical(attacker)  -- 攻击者共同记录（读共同背包快照）
            local heldEntry = (killerRec ~= nil)
                and killerRec.slots and killerRec.slots[fatalSlot] or nil
            if type(heldEntry) == "table" and heldEntry.item == fatalItem then
                mcf_players_shared_damage_item(attacker, fatalSlot, fatalItem, nil, 1)
            elseif type(LogToFile) == "function" then
                MCF_Invoke(LogToFile, string.format(
                    "[MCF.Combat] kill-confirm durability skipped: slot=%s item=%s (current=%s)",
                    tostring(fatalSlot), tostring(fatalItem),
                    tostring(type(heldEntry) == "table" and heldEntry.item or "nil")))
            end
        end
        -- ★ 补算绝不重问图腾（kill 确认语义 = 别端已判死，同 ForceDeath 的 skipTotem）：
        -- 漏包端手里未消耗的图腾若被补算触发，会把已判死的人再救活并 REJECT 纠偏，
        -- 造成"血条清空却不倒地、本机假活"的假死分叉（见 02_survival 的开关注释）。
        V.SetTotemSuppress(true)
        local okReplay  -- 补算命中是否成功
        local replayWeapon = fatalItem
        if replayWeapon == "" and fatalSource == "crossbow_arrow" then replayWeapon = "crossbow" end
        if mobDef ~= nil then
            okReplay = MCF_Invoke(oldHit, legacy, noteFrame, 0, mobDef, replayWeapon)
        else
            okReplay = MCF_Invoke(oldHit, legacy, noteFrame, attacker, nil, replayWeapon)
        end
        V.SetTotemSuppress(false)
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Combat] kill-confirm replay attacker=%s pid=%s seq=%d dmg=%d hp=%s ok=%s",
                tostring(attacker), tostring(pid), fatalSeq, fatalDamage,
                tostring(v.hp), tostring(okReplay)))
        end
        v = V.Normalize(target)
        if v.dead then return true end
-- 补算完还活着 = 各端数据已经分叉：拒绝强制死亡，只留一行诊断
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, string.format(
                "[MCF.Combat] FORCE-DEATH REJECT attacker=%s pid=%s hp=%s noteFrame=%d",
                tostring(attacker), tostring(pid), tostring(v.hp), noteFrame))
        end
        return false
    end
-- 本端已应用过致命序号却还活着 = 数据分叉：按击杀确认置死（既有语义）。
-- 落盘置死瞬间的血量与序号，事后可直接核对分叉幅度。
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, string.format(
            "[MCF.Combat] kill-confirm FORCE attacker=%s pid=%s hp=%s noteFrame=%d seq=%s",
            tostring(attacker), tostring(pid), tostring(v.hp), noteFrame,
            tostring(fatalSeq)))
    end
    if mobDef ~= nil then
        return V.ForceDeath(pid, noteFrame, fatalSource, nil, mobDef, fatalItem) == true
    end
    local forcedWeapon = fatalItem
    if forcedWeapon == "" and (fatalSource == "arrow" or fatalSource:match("^arrow_punch%d+$") ~= nil) then
        forcedWeapon = "bow"
    elseif forcedWeapon == "" and fatalSource == "crossbow_arrow" then
        forcedWeapon = "crossbow"
    end
    return V.ForceDeath(pid, noteFrame, fatalSource, attacker, nil, forcedWeapon) == true
end
function MCF_PlayerVitalsKilled(params)  -- 死亡确认同步事件入口（共同存储上下文）
    return N.SharedCall(V.OnKilled, params, data.mcfFrame or 0)
end
function MCF_PlayerVitalsHit(params)  -- 从共同物理时钟进入命中结算
    return N.SharedCall(V.OnHit, params, data.mcfFrame or 0)
end
-- 破盾事件入口
function MCF_PlayerShieldBreak(params)
    if type(params) ~= "string" then return false end
    if type(V) ~= "table" or type(V.OnShieldBreak) ~= "function" then return false end
    return MCF_Invoke(V.OnShieldBreak, params, data.mcfFrame or 0)
end
function MCF_PlayerVitalsEat(params)  -- 共同食用事件入口
    return N.SharedCall(V.OnEat, params)
end
function MCF_PlayerVitalsRevive(params)  -- 共同复活事件入口 不读取本地 actor 的时钟
    return N.SharedCall(V.OnRevive, params, data.mcfFrame or 0)
end
-- 血月筑城：强制复活 / 战地口粮回血都用共同存储事务写入
function MCF_BmDawnRevive(params)
    return N.SharedCall(V.OnBloodmoonRevive, params, data.mcfFrame or 0)
end
function MCF_BmHeal(params)
    return N.SharedCall(V.OnBloodmoonHeal, params, data.mcfFrame or 0)
end
-- 弩装填状态共同事件（已废弃 只做兼容兜底）。
-- ★ 装填状态现在写在物品本身上：装填完成把格子里的 "crossbow" 换成
--   "crossbow_loaded"，发射换回 "crossbow"（见 vitals/07_ranged.lua）。
--   状态随槽位内容走物品事务，各端天然一致 —— 旧的 rec.crossbow[slot]
--   标记表与这条广播通道一并退役；入口保留只为吃掉旧版可能还发来的消息。
function V.OnCrossbow(params)
    return false
end
function MCF_PlayerCrossbow(params)  -- 弩装填状态共同事件入口（已废弃）
    return V.OnCrossbow(params)
end
-- 拾取间隔（物理帧）= 1 秒：25 Hz 物理 → 25 帧。
-- 直接读物品模块的配置；读不到就按 25 兜底，保证这条规则不依赖加载顺序。
local function PickupIntervalFrames()
    local cfg = (type(MCFItems) == "table") and MCFItems.Config or nil
    local n = math.floor(tonumber(cfg and cfg.PickupIntervalFrames) or 25)
    if n < 1 then n = 1 end
    return n
end
-- 当前共同物理帧：优先 data.mcfFrame（引擎按物理帧推进），退到本次调用给的帧。
local function SharedFrame(fallback)
    local frame = tonumber(type(data) == "table" and data.mcfFrame or nil)
    if frame == nil then frame = tonumber(fallback) end
    if frame == nil then frame = tonumber(N.frame) end
    return math.floor(frame or 0)
end
-- 同一名玩家的拾取闸门（权威口径，所有端读写同一份 rec）：
-- · 距上一次成功拾取不足 PickupIntervalFrames 的请求一律拒绝；
-- · 同一动作拆成的多个包会落在同一帧（最多 2 帧分发抖动），按一次动作放行，
--   这样"脚边一堆"仍然能一次捡完，但捡完必须等满 1 秒才允许下一次。
local function PickupWindowOpen(rec, frame)
    local untilFrame = math.floor(tonumber(rec.pickupUntilFrame) or 0)
    if frame >= untilFrame then return true end
    local burstFrame = math.floor(tonumber(rec.pickupBurstFrame) or -1000)
    return frame <= burstFrame + 2
end
-- 共同拾取（唯一结算点）：先过幂等 / 1 秒间隔 / 距离 / 冷却，再走物品模块的
-- 严格认领（TakeStrict）。所有端在同一帧读同一份 data，算出的结果必然一致；
-- 同一颗掉落只有一个玩家能认领成功，且只生效一次。
local function ApplyPickup(ps, gs, ss, ds) -- 单球认领和背包提交的唯一实现
    local pid, generation = N.Int(ps, 1, 159999), N.Int(gs, 0, 16000000)  -- 人物编号及生命代数
    local sequence, dropId = N.Int(ss, 1, 16000000), N.Int(ds, 1, 16000000)  -- 请求号及共同掉落编号
    if not pid or not generation or not sequence or not dropId or not N.Alive(pid) then return false end
    local rec = N.Canonical(pid)  -- 共同玩家记录
    if type(rec) ~= "table" then return false end
-- ① 幂等闸门：同一请求号 / 重放包只算一次（各端同值，不会重复加包）
    if generation ~= (rec.actionGeneration or 0) or sequence <= (rec.pickupSequence or 0) then return false end
    rec.pickupSequence = sequence
-- ② 1 秒拾取间隔（权威）：客户端把节流改掉也绕不过这一关
    local frame = SharedFrame(N.frame)  -- 当前共同物理帧
    if not PickupWindowOpen(rec, frame) then return false end
    local state = data.mcfItems  -- 与玩家处于同一根脚本的共同掉落集合
    if type(state) ~= "table" then return false end
-- ③ 只读取这颗掉落的快照：后面所有闸门都基于共同数据判定
    local info = nil
-- ★ 只读快照入口叫 mcf_items_get：mcf_items_drop 是"替玩家丢物品"的老接口，
--   两者同名会让拾取拿到错函数（详见 items 模块 02_simulation.lua 的注释）。
    if type(mcf_items_get) == "function" then info = mcf_items_get(dropId) end
    if type(info) ~= "table" then
        return false  -- 已经被别人捡走 / 被销毁 / 已进 taken 账本
    end
    local count = math.max(0, math.floor(tonumber(info.count) or 0))  -- 地面上真实剩余数量
    if count <= 0 then return false end
-- 冷却：全局 1 秒 + 单颗自带延迟 + 丢出者自拾延迟（与 peek 同一套口径）
    local gate = 0
    if type(mcf_items_pickup_delay) == "function" then
        gate = tonumber(mcf_items_pickup_delay(info, pid)) or 0
    end
    if (tonumber(info.age) or 0) < gate then return false end
    local dx, dy = (tonumber(rec.x) or 0) - (tonumber(info.x) or 0),
        (tonumber(rec.y) or 0) - (tonumber(info.y) or 0)  -- 共同位置差
    local radius = ((tonumber(A.Config and A.Config.pickupRadius) or 0.9) + 0.75) * 128  -- 包含一个姿态包延迟余量的共同拾取范围
    if (tonumber(info.dim) or 0) ~= (tonumber(rec.worldIndex) or 0)
        or dx * dx + dy * dy > radius * radius then return false end
    -- 旧经验物品由首帧迁移；普通拾取不得抢占未迁移的记录。
    if info.item == "experience_orb" then return false end
    local ec = (type(Grid) == "table") and Grid.ExpConfig or nil
    if type(ec) == "table" and ec.Enabled ~= false
        and type(info.key) == "string" and type(ec.Values) == "table" then
        local prefix = ec.DropKeyPrefix or "bw_"
        if string.sub(info.key, 1, #prefix) == prefix then
            local value = tonumber(ec.Values[info.item])
-- 发不出经验就先别消耗这颗掉落：宁可留在地上，也不能"扣了没给"
            if value ~= nil and value > 0 and type(Grid.BedWarsExp.Credit) == "function" then
                local lv = 0
                if ec.LevelGain ~= false and type(ec.LevelValues) == "table" then
                    lv = math.max(0, math.floor(tonumber(ec.LevelValues[info.item]) or 0))
                end
                local claimed = nil
                if type(mcf_items_claim) == "function" then
                    claimed = mcf_items_claim(dropId, count, pid, frame, sequence)
                end
                if type(claimed) == "table" and claimed.ok == true then
                    Grid.BedWarsExp.Credit(pid, math.floor(value), lv, info.x, info.y, info.key)
                    rec.pickupUntilFrame = frame + PickupIntervalFrames()
                    rec.pickupBurstFrame = frame
                    return true
                end
                return false
            end
        end
    end
    -- 起床战争：拾取到的任何羊毛都按拾取者队伍转换（1 队=蓝 / 2 队=红），
    -- 与 BW.TeamSlot 的奇偶归边、HomeBedColors {blue, red} 同一口径。
    -- 覆盖挖方块 / 死亡掉落 / 丢弃捡回等一切掉落来源；
    -- 队伍号读不到时保持原色兜底，其它模式不受影响。
    local add = info.item  -- 拾取的物品名（羊毛会被按队伍改写）
    if type(data) == "table" and tostring(data.mcfMode) == "bedwars"
        and type(add) == "string" and string.sub(add, -5) == "_wool" then
        local team = tonumber(rec.teamId)
        if team ~= nil and team > 0 then
            add = (team % 2 == 1) and "blue_wool" or "red_wool"
        end
    end
    local function claim(capacity) -- 同一笔掉落只写回实际获准的数量
        local result = mcf_items_claim(dropId, capacity, pid, frame, sequence)
        return type(result) == "table" and result.ok and result.granted or 0
    end
    if type(mcf_items_claim) ~= "function" or P.AddItem(pid, add, count, info.dur, info.ench, claim) <= 0 then return false end
    MCFNet.BumpInventory(rec)
-- ⑤ 记下这次拾取的窗口：1 秒内同一名玩家不再接受新的拾取请求
    rec.pickupUntilFrame = frame + PickupIntervalFrames()
    rec.pickupBurstFrame = frame
    return true
end
local PICKUP_BATCH = "MCF_PickupBatch"
local PICKUP_LIMIT = 8
function MCF_PickupRequest(params) -- 兼容旧单条拾取包
    if type(params) ~= "string" then return false end
    return N.SharedCall(ApplyPickup, params:match("^(%d+)|(%d+)|(%d+)|(%d+)$"))
end
local function applyBatch(params) -- 先完整验证，再按包内顺序认领
    if not Grid.Api.IsSyncPacket(params) then return false end
    local pid, gen, seq, list = params:match("^(%d+)|(%d+)|(%d+)|([%d,]+)$")
    if not list or not N.Int(pid, 1, 159999) or not N.Int(gen, 0, 16000000)
        or not N.Int(seq, 1, 16000000) then return false end
    local ids = {}
    for field in (list .. ","):gmatch("(.-),") do
        local id = N.Int(field, 1, 16000000)
        if not id or #ids >= PICKUP_LIMIT then return false end
        ids[#ids + 1] = id
    end
    seq = tonumber(seq)
    if seq + #ids - 1 > 16000000 then return false end
    local taken = false
    for i = 1, #ids do
        if ApplyPickup(pid, gen, seq + i - 1, ids[i]) then taken = true end
    end
    return taken
end
function MCF_PickupBatch(params) -- 一次共同事件处理同一玩家的近处掉落
    return N.SharedCall(applyBatch, params)
end
function P.Pickup.RequestNearby(actor, frame) -- 本地只提交有界差量
    if not actor or not N.Alive(actor.playerId) or type(SendScriptEvent) ~= "function" then return 0 end
    frame = math.floor(tonumber(frame) or 0)
    local pid = actor.playerId  -- 本机操作人物
    local key = pickupPlayerKeys[pid]
    if not key then key = tostring(pid); pickupPlayerKeys[pid] = key end
-- 本地节流：1 秒一个批次。这里只是"少发包"，真正的裁决在 ApplyPickup。
-- 帧号大幅回退（换局 / 中途加入从第 1 帧重新计数）时不沿用上一局的节流值。
    local nextFrame = tonumber(P.Pickup.nextFrame and P.Pickup.nextFrame[key]) or 0
    if nextFrame > frame + 2500 then nextFrame = 0 end
    if frame < nextFrame then return 0 end
    if N.pending[key] then return 0 end
    local rec = N.Canonical(pid)  -- 当前共同记录
    if type(rec) ~= "table" then return 0 end
    local predicted = N.LocalRoot().mcfPlayers.byId[key]  -- 当前预测记录
    if predicted and N.Build(key, predicted, rec) ~= nil then return 0 end
    local radius = (tonumber(A.Config and A.Config.pickupRadius) or 0.9) * (tonumber(actor.unit) or 128)  -- 本地拾取查询半径
    local items = mcf_items_peek_near(actor.x, actor.y, radius, pid)  -- 只读附近掉落查询
    P.Pickup.nextFrame = P.Pickup.nextFrame or {}
    if type(items) ~= "table" or #items == 0 then
-- 脚边没货：按 10 帧（0.4 秒）扫一次就够，不必每帧都遍历共同账本
        P.Pickup.nextFrame[key] = frame + 10
        return 0
    end
    local first = math.max(pickupSequences[key] or 0, rec.pickupSequence or 0) + 1
    local ids = {}
    for i = 1, math.min(#items, PICKUP_LIMIT) do ids[i] = items[i].id end
    local packet = table.concat({ pid, rec.actionGeneration or 0, first, table.concat(ids, ",") }, "|")
    if Grid.Api.SendSyncPacket(PICKUP_BATCH, packet, MCF_Target("_mcf_players")) then
        pickupSequences[key] = first + #ids - 1
    end
    P.Pickup.nextFrame[key] = frame + PickupIntervalFrames()
    return 0
end
local oldKey = A.OnKey  -- 原有操控和面板输入分发
A.OnKey = function(key, down)  -- 右键食物：按下开始蓄力 松开取消 面板操作仍用面板自己的右键
    local actor = A.GetControlled()  -- 本机当前人物
    if key == "mouse right" and down ~= true then
        if foodHeld then EatChew(foodOwner, "stop", data.mcfFrame or N.frame) end  -- 松开：本次蓄力作废
        foodHeld = false; foodOwner = nil; foodSlot = nil; foodItem = nil; eatHoldFrame = nil
    end
    if key == "mouse left" or key == "mouse right" then
        if not actor or not A.IsAlive(actor) or not N.Alive(actor.playerId) then
            if LoadUIBlocksInput() then return false end
            if foodHeld then EatChew(foodOwner, "stop", data.mcfFrame or N.frame) end
            foodHeld = false; foodItem = nil; eatHoldFrame = nil
            BowTrace("key.swallowed", string.format(
                "by=actions_sync(no-actor or dead) key=%s down=%s actor=%s",
                tostring(key), tostring(down),
                tostring(actor ~= nil)))
            return true
        end
        if key == "mouse right" and not PanelOpen() then
            local slot = A.SelectedBagSlot(actor)  -- 当前手持格子
            local entry = slot and P.Slot(actor, slot) or nil  -- 本地手持内容
            if entry and P.FoodOf(entry.item) then
                if down == true and not foodHeld and EatWanted(actor.playerId) then
                    local now = tonumber(data.mcfFrame) or N.frame or 0
                    foodHeld = true; foodOwner = actor.playerId; foodSlot = slot; foodItem = entry.item
                    eatHoldFrame = now  -- ★ 从按下的这一帧开始蓄力，满时长才真的吃
                    EatChew(foodOwner, "start", now)  -- 咀嚼声从蓄力开始就响（和原版一样）
                end
                BowTrace("key.swallowed", string.format(
                    "by=actions_sync(eating) key=%s down=%s item=%s",
                    tostring(key), tostring(down), tostring(entry.item)))
                return true
            end
        end
    end
    return oldKey(key, down)
end
-- 发育保护窗口（由 _MCF 的 PV.SyncProtect 按物理帧 MCF_CallScript 镜像进来）。
-- ★ 用户需求：只保留"保护期内不受伤害"这一条，**推离逻辑已整体删除**。
-- 这里原先有一份 ProtectRepel：保护期内把"主动靠近敌人"的本机人物沿远离方向
-- 用击退通道推出 4 格圈（配套 repelLastX/Y/Pid 上一帧位置表 + config/vitals.lua
-- 的 protectRepelCells / Speed / Damping 三个参数）。现在贴近敌人不再产生任何
-- 位移，发育保护的判定只剩 V.OnHit 的伤害门。
function mcf_players_set_protect(endFrame, minutes)  -- 写本脚本的发育保护窗口
    endFrame = math.floor(tonumber(endFrame) or 0)
    minutes = math.floor(tonumber(minutes) or 0)
    if endFrame <= 0 then
        if type(data) == "table" then data.mcfProtect = nil end  -- 0 分钟 / 新一局 = 无保护
        return true
    end
    data = data or {}
    data.mcfProtect = { endFrame = endFrame, minutes = minutes }
    return true
end
local oldActorUpdate = A.Update  -- 原有物理帧人物逻辑
A.Update = function(frame)  -- 右键长按：按住满 EatHoldFrames（1.6 秒）才请求食用，不靠按键连发
    oldActorUpdate(frame)
    if not foodHeld then return end
    local now = tonumber(frame) or tonumber(data.mcfFrame) or N.frame or 0
    local actor = A.GetControlled()  -- 本机当前人物
    local stop = (not actor) or actor.playerId ~= foodOwner or not N.Alive(foodOwner) or PanelOpen()
    local slot = (not stop) and A.SelectedBagSlot(actor) or nil
    local entry = slot and P.Slot(actor, slot) or nil  -- 当前手持内容
    -- 换格子 / 换物品 / 这组吃光了 / 面板打开 / 人物死亡：本次蓄力全部作废
    if stop or slot ~= foodSlot or entry == nil or entry.item ~= foodItem then
        EatChew(foodOwner, "stop", now)  -- 取消蓄力：把还没播的咀嚼声掐掉
        foodHeld = false; foodOwner = nil; foodSlot = nil; foodItem = nil; eatHoldFrame = nil
        return
    end
    -- 帧号回退（回放定位 / 重进）时不能把蓄力越攒越多，直接以当前帧为起点
    if eatHoldFrame == nil or now < eatHoldFrame then eatHoldFrame = now end
    if now - eatHoldFrame < EatHoldFrames() then return end  -- 还没按满：继续蓄力
    -- 按满了：吃一个。只有请求真的发出去才重新计时；被本地节流挡住就保持满蓄力
    -- 等下一帧补发，这样"刚按满就松手"的那一下不会白蓄一轮。
    if V.Eat(actor, now) then
        eatHoldFrame = now  -- 下一口要再按满一个完整时长（和原版按住连吃一致）
        EatChew(foodOwner, "start", now)  -- 下一口的咀嚼声从这一刻重新铺满 1.6 秒
    end
end
local oldAlive = A.IsAlive  -- 原有本地人物有效性检查
A.IsAlive = function(actor)  -- 本地外观尚未切到死亡动画时也立即阻止操作
    return oldAlive(actor) and N.Alive(actor.playerId)
end
function mcf_players_shared_refund(pid, slot, item)  -- 共同放置失败时返还刚扣除的物品
    local record = N.Canonical(pid)  -- 共同玩家记录
    if not record then return false end
    local entry = record.slots[slot]  -- 刚参与扣除的槽位
    if entry and entry.item ~= item then return false end
    N.SharedCall(P.SetSlot, pid, slot, item, (entry and entry.count or 0) + 1)
    MCFNet.BumpInventory(record)
    return true
end
