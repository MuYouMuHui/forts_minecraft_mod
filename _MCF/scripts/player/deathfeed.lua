-- player/deathfeed.lua —— 玩家死亡全端播报（走 DUI 多行提示通道）
-- 死亡结算（vitals/02_survival 的 MarkDead）把死因 / 凶手 / 凶器写进共同记录，
-- 这里每帧读共同 data 在本端弹 DUI 提示，不写任何网络事件（与拆床字幕同款范式）。
-- 播报格式（名称行统一走 MCF_DynamicUI_ShowClientName 传客户端 ClientId）：
--   被玩家击杀（四行）：被击杀玩家名称 / 被 / 击杀者名称 / 使用了<武器>击杀
--   非玩家击杀（两行）：死亡玩家名称 / 被生物射杀等完整死因句（意外死亡、药水等同理）
-- 按死者编号 + 行号命名弹条，不同玩家各自成组堆叠，同一玩家重复死亡覆盖自己的旧行。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local DF = {}
P.DeathFeed = DF
local ROW_SECONDS = 5.0  -- 每行提示停留秒数
local FEED_PREFIX = "MCF_DeathFeed_"  -- DUI 行名统一前缀
local MAX_ROWS = 4  -- 一次播报最多占用的行数（他杀四行 / 意外两行）
-- 只播"新鲜"死亡：重进对局 / 中途加入时不回放旧账（2 秒窗口）
local FRESH_FRAMES = 50
local watermarks = {}  -- [tostring(pid)] = 已播报过的 deathFrame
local STRINGS_ROOT = "MCFDeathFeedStrings"  -- 字符串表里的命名空间
local STRINGS_REF = { Chinese = "$" .. STRINGS_ROOT .. ".Chinese.", Russian = "$" .. STRINGS_ROOT .. ".Russian.", English = "$" .. STRINGS_ROOT .. ".English." }  -- 各语言 $ 前缀
local stringsReady = false  -- AddStrings 是否已成功载入宽词条表
-- 当前语言：Chinese / Russian / English（actions_sync 的 DeathLang 同款判定）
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
-- 三语选词：zh / en / ru 按当前语言返回一条文本
local function PickLang(lang, zh, en, ru)
    if lang == "Chinese" then return zh end
    if lang == "Russian" then return ru end
    return en
end
-- 玩家编号标签：房主 = P1，第二台机器 = P2…（名称行接口失败时的兜底文本）
local function OwnerLabel(pid)
    local n = tonumber(pid)
    if n == nil then return "?" end
    return "P" .. tostring(math.floor(n / 10000) + 1)
end
-- 取玩家记录所属的 0 基客户端槽位：优先 rec.owner，缺失时按编号规则 floor(pid / 10000)
local function PlayerOwner(pid, rec)
    local owner = (type(rec) == "table") and tonumber(rec.owner) or nil
    if owner == nil or owner < 0 then
        owner = math.floor((tonumber(pid) or 0) / 10000)
    end
    if owner < 0 then owner = 0 end
    return math.floor(owner)
end
-- 槽位 -> 稳定 ClientId；统一走 player/clientmap 的客户端表映射
local function ClientIdOf(pid, rec)
    local owner = PlayerOwner(pid, rec)
    local M = type(MCFPlayers) == "table" and MCFPlayers.ClientMap or nil
    if type(M) == "table" and type(M.Resolve) == "function" then
        local ok, cid = MCF_Invoke(M.Resolve, owner, true)
        if ok then
            cid = tonumber(cid)
            if cid ~= nil and cid > 0 and cid == math.floor(cid) then return math.floor(cid) end
        end
    end
    local WB = type(MCFPlayers) == "table" and MCFPlayers.WorldBar or nil
    if type(WB) == "table" and type(WB.ResolveClientId) == "function" then
        local ok, cid = MCF_Invoke(WB.ResolveClientId, owner)
        if ok then
            cid = tonumber(cid)
            if cid ~= nil and cid > 0 and cid == math.floor(cid) then return math.floor(cid) end
        end
    end
    return nil
end
-- 按玩家编号在共同记录里找玩家记录（键可能是字符串或数字）
local function FindRecord(byId, pid)
    if type(byId) ~= "table" or pid == nil then return nil end
    local rec = byId[tostring(pid)]
    if rec == nil then rec = byId[pid] end
    return rec
end
-- 生物图鉴键名规范化：去掉 monster_ 前缀，特殊 Boss 名归一
local function MobKeyOf(mobDef)
    local raw = tostring(mobDef or "")
    local def = raw:gsub("^monster_", "")
    if def == "spiderboss" or def == "spiderBoss" then return "spider_boss" end
    if def == "zombified_piglin" or def == "pig_zombie" then return "zombified_piglin" end
    return def
end
-- 生物名称窄串（仅英文兜底用）：走死因映射把 monster_skeleton 转成当前语言的骷髅
local function MobName(mobDef, lang)
    local raw = tostring(mobDef or "")
    local def = MobKeyOf(raw)
    if type(P.Vitals) == "table" and type(P.Vitals.DeathCauseLabel) == "function" then
        local candidates = { raw, def }
        for i = 1, #candidates do
            local candidate = candidates[i]
            if candidate ~= "" and (i == 1 or candidate ~= raw) then
                local source = "mob:" .. candidate
                local ok, label = MCF_Invoke(P.Vitals.DeathCauseLabel, source)
                if ok and type(label) == "string" and label ~= "" and label ~= source
                    and label ~= candidate and label ~= ("monster_" .. candidate) then
                    return label
                end
            end
        end
    end
    return PickLang(lang, "生物", "a mob", "существо")
end
-- 意外死亡第二行：完整死因句（不再只显示"火焰"这类短标签）
local DEATH_REASON_SENTENCE = {
    Chinese = {
        suicide = "选择了自尽",
        fall = "从高处摔落摔死",
        lava = "掉进岩浆被烫死", magma = "掉进岩浆被烫死",
        fire = "被火焰烧死",
        void = "掉进虚空而死",
        zone = "被毒圈吞噬而死",
        drown = "在水中窒息而死",
        squeeze = "被挤死",
        starve = "被活活饿死",
        explosion = "被爆炸炸死",
        explosion_fire = "被爆炸火焰烧死",
        explosion_wind = "被爆炸气浪震死",
        explosion_creeper = "被苦力怕炸死",
        anvil_fall = "被坠落的铁砧砸死",
        sand_fall = "被坠落的沙子压死",
        potion_damage = "被瞬间伤害药水夺去性命",
        potion_poison = "中毒身亡", poison = "中毒身亡",
        potion = "因药水效果身亡",
        buff = "被状态效果夺去性命",
        mob = "被生物杀死",
        arrow = "被箭射死",
        melee = "被近战攻击打死",
        breach = "被破甲攻击打死",
        knockback = "被击退攻击打死",
        rod = "被鱼竿拉拽致死",
        thorns = "被荆棘反伤震死",
        unknown = "意外死亡",
    },
    English = {
        suicide = "took their own life",
        fall = "fell to their death",
        lava = "was burned to death in lava", magma = "was burned to death in lava",
        fire = "was burned to death by fire",
        void = "fell into the void",
        zone = "was killed by the border",
        drown = "drowned in water",
        squeeze = "was crushed to death",
        starve = "starved to death",
        explosion = "was killed in an explosion",
        explosion_fire = "was killed by a fiery explosion",
        explosion_wind = "was killed by a blast wave",
        explosion_creeper = "was killed by a creeper explosion",
        anvil_fall = "was crushed by a falling anvil",
        sand_fall = "was buried by falling sand",
        potion_damage = "was killed by a potion of harming",
        potion_poison = "died from poison", poison = "died from poison",
        potion = "was killed by a potion",
        buff = "died from a status effect",
        mob = "was killed by a mob",
        arrow = "was killed by an arrow",
        melee = "was killed in melee",
        breach = "was killed by an armor-piercing blow",
        knockback = "was killed by a knockback blow",
        rod = "was killed by a fishing rod",
        thorns = "was killed by thorns",
        unknown = "died unexpectedly",
    },
    Russian = {
        suicide = "покончил с собой",
        fall = "разбился при падении",
        lava = "сгорел в лаве", magma = "сгорел в лаве",
        fire = "сгорел в огне",
        void = "провалился в пустоту",
        zone = "погиб от границы",
        drown = "задохнулся в воде",
        squeeze = "погиб от сдавления",
        starve = "умер от голода",
        explosion = "погиб при взрыве",
        explosion_fire = "погиб при огненном взрыве",
        explosion_wind = "погиб от взрывной волны",
        explosion_creeper = "погиб при взрыве крипера",
        anvil_fall = "был раздавлен падающей наковальней",
        sand_fall = "был засыпан падающим песком",
        potion_damage = "погиб от зелья урона",
        potion_poison = "умер от отравления", poison = "умер от отравления",
        potion = "погиб от зелья",
        buff = "погиб от эффекта",
        mob = "погиб от существа",
        arrow = "погиб от стрелы",
        melee = "погиб в ближнем бою",
        breach = "погиб от бронебойного удара",
        knockback = "погиб от удара с отталкиванием",
        rod = "погиб от удочки",
        thorns = "погиб от шипов",
        unknown = "погиб от несчастного случая",
    },
}
-- 把带等级 / 变体的来源名归到同一句死因
local function DeathReasonKey(cause)
    local key = tostring(cause or "")
    if key == "" then return nil end
    if key:match("^arrow_punch%d+$") ~= nil then return "arrow" end
    if key:match("^melee_kb%d+$") ~= nil then return "melee" end
    return key
end
-- 窄串兜底句（字符串表未注册成功时使用英文，避免 ANSI 中文显示成问号）
local function DeathReasonFallback(v)
    local key = DeathReasonKey(type(v) == "table" and v.deathCause or nil) or "unknown"
    local map = DEATH_REASON_SENTENCE.English or {}
    return map[key] or map.unknown or "died unexpectedly"
end
local refExistsCache = {}  -- 字符串表键是否存在的查询缓存
local function RefExists(key)
    if stringsReady ~= true then return false end
    if refExistsCache[key] ~= nil then return refExistsCache[key] end
    if type(StringExists) ~= "function" then
        refExistsCache[key] = true
        return true
    end
    local full = STRINGS_ROOT .. ".English." .. key
    local ok, exists = MCF_Invoke(StringExists, full)
    local okVal = (ok and exists == true)
    refExistsCache[key] = okVal
    return okVal
end
-- 生成宽词条引用行：stringsReady 且词条存在时用 $ 字符串表键（纯 ASCII），否则回退英文窄串
local function TextLine(key, fallbackText)
    if type(key) == "string" and key ~= "" and RefExists(key) then
        return { kind = "text", refKey = key, text = fallbackText }
    end
    return { kind = "text", text = fallbackText }
end
local function ByLine(lang)
    return TextLine("by", "by")
end
local function ReasonLine(v, lang)
    local key = DeathReasonKey(v.deathCause) or "unknown"
    return TextLine("r_" .. key, DeathReasonFallback(v))
end
local function WeaponOrReasonLine(v)
    local w = tostring(v.deathWeapon or "")
    if w ~= "" and w ~= "air" then
        if w == "bare_hands" then
            return TextLine("bare_kill", "killed with bare hands")
        end
        local fbW = w
        if type(mcf_items_label) == "function" then
            local ok, label = MCF_Invoke(mcf_items_label, w)
            if ok and type(label) == "string" and label ~= "" then fbW = label end
        end
        return TextLine("w_" .. w, "killed with " .. fbW)
    end
    if DeathReasonKey(v.deathCause) ~= nil and v.deathCause ~= "melee" then
        return ReasonLine(v, "English")
    end
    return TextLine("bare_kill", "killed with bare hands")
end
-- 生物特殊武器短名（窄串英文兜底用）
local function MobWeaponName(weapon)
    local cause = tostring(weapon or "")
    if cause ~= "" and type(P.Vitals) == "table"
        and type(P.Vitals.DeathCauseLabel) == "function" then
        local ok, label = MCF_Invoke(P.Vitals.DeathCauseLabel, cause)
        if ok and type(label) == "string" and label ~= "" and label ~= cause
            and label ~= ("mob:" .. cause) then
            return label
        end
    end
    local item = cause
    if type(mcf_items_label) == "function" and cause ~= "" then
        local ok, label = MCF_Invoke(mcf_items_label, cause)
        if ok and type(label) == "string" and label ~= "" then item = label end
    end
    if item ~= cause and item ~= "" then return item end
    return "a mysterious weapon"
end
local function MobKillSentence(mobDef, weapon, lang)
    local mkey = MobKeyOf(mobDef)
    local w = tostring(weapon or "")
    local arrow = (w == "arrow" or w == "crossbow_arrow" or w:match("^arrow_punch%d+$") ~= nil)
    local isMelee = (w == "" or w == "melee" or w == "mob" or w:match("^melee_kb%d+$") ~= nil)
    if not arrow and not isMelee then
        local wname = MobWeaponName(w)
        return TextLine(nil, "was killed by " .. MobName(mobDef, lang) .. " with " .. wname)
    end
    local field = "m_" .. mkey .. "_" .. (arrow and "arrow" or "melee")
    local fb = MobName(mobDef, "English")
    if arrow then
        fb = "was shot by " .. fb
    else
        fb = "was killed by " .. fb
    end
    return TextLine(field, fb)
end
-- 组装某个死亡事件要显示的若干行：
--   返回 { {kind="client", clientId, pid}, {kind="text", text}, ... }
--   kind="client" 的行必须走 MCF_DynamicUI_ShowClientName；kind="text" 行走普通 Show
local function FeedLines(rec, v, byId)
    local lang = DeathLang()
    local victimPid = (type(rec) == "table") and rec.id or nil
    local lines = {}
    lines[#lines + 1] = {
        kind = "client", pid = victimPid,
        clientId = ClientIdOf(victimPid, rec),
    }
    local cause = tostring(v.deathCause or "")
    local killer = tonumber(v.deathKiller)
    local victimNum = tonumber(victimPid)
    local mobDef = (type(v.deathMob) == "string" and v.deathMob ~= "") and v.deathMob or nil
    local mobWeapon = nil
-- 生物近战来源是 mob:<def>，统一按生物击杀三行播报
    if cause ~= "suicide" and mobDef == nil then
        if cause == "mob" then
            mobDef = "mob"
            mobWeapon = "melee"
        elseif cause:sub(1, 4) == "mob:" then
            mobDef = cause:sub(5)
            mobWeapon = "melee"
        end
    end
-- 生物击杀两行：死者名 / 被骷髅射杀
    if cause ~= "suicide" and mobDef ~= nil and mobDef ~= "" then
        local weapon = mobWeapon or tostring(v.deathWeapon or v.deathCause or "")
        lines[#lines + 1] = MobKillSentence(mobDef, weapon, lang)
        return lines
    end
-- 必须排除"凶手就是自己"：怪物 / 岩浆等环境伤害可能带着自伤编号，不能算他杀
    if cause ~= "suicide" and killer ~= nil and killer > 0
        and (victimNum == nil or killer ~= victimNum) then
-- 他杀四行：死者名 / 被 / 凶手名 / 使用什么东西击杀
        local killerRec = FindRecord(byId, killer)
        lines[#lines + 1] = ByLine(lang)
        lines[#lines + 1] = {
            kind = "client", pid = killer,
            clientId = ClientIdOf(killer, killerRec),
        }
        lines[#lines + 1] = WeaponOrReasonLine(v)
        return lines
    end
-- 意外死亡（含自杀 / 环境 / 生物）：两行，死者名 / 死亡原因
    lines[#lines + 1] = ReasonLine(v, lang)
    return lines
end
-- 显示一行客户端名称；接口不可用或调用失败时退回普通标签，保证该行仍然可见
local function DuiSucceeded(okCall, ret)
    if okCall ~= true then return false end
    if type(ret) == "number" then return ret > 0 end
    return ret ~= false and ret ~= nil
end
local function ShowNameLine(name, line)
    if type(MCF_DynamicUI_ShowClientName) == "function"
        and type(line.clientId) == "number"
        and line.clientId > 0 and line.clientId <= 16000000
        and line.clientId == math.floor(line.clientId) then
        local ok, ret = MCF_Invoke(MCF_DynamicUI_ShowClientName, "HUD", name, line.clientId, ROW_SECONDS, nil)
        if DuiSucceeded(ok, ret) then return true end
    end
    MCF_Invoke(MCF_DynamicUI_Show, "HUD", name, OwnerLabel(line.pid), ROW_SECONDS, nil)
    return false
end
-- 文本行内容：优先当前语言的 $ 字符串表引用，再退回该行自带窄串
local function ResolveLineText(line)
    if line.refKey ~= nil and stringsReady then
        local prefix = STRINGS_REF[DeathLang()] or STRINGS_REF.English
        return prefix .. line.refKey
    end
    return line.text or ""
end
local function ShowTextLine(name, text)
    local ok, ret = MCF_Invoke(MCF_DynamicUI_Show, "HUD", name, text, ROW_SECONDS, nil)
    return DuiSucceeded(ok, ret)
end
-- 弹出一组播报行：按死者编号 + 行号命名；先清掉本次不需要的多余旧行（如上次四行、这次两行）
local function ShowFeed(key, lines)
    local i
    for i = MAX_ROWS, #lines + 1, -1 do
        if type(MCF_DynamicUI_Kill) == "function" then
            MCF_Invoke(MCF_DynamicUI_Kill, FEED_PREFIX .. key .. "_" .. i)
        end
    end
    for i = 1, #lines do
        local name = FEED_PREFIX .. key .. "_" .. i
        local line = lines[i]
        if line.kind == "client" then
            ShowNameLine(name, line)
        else
            ShowTextLine(name, ResolveLineText(line))
        end
    end
end
-- 每物理帧（04_movement 在 V.Step 之后调）：扫共同记录的新死亡并弹 DUI 提示
function DF.LoadStrings()
    stringsReady = false
    if type(AddStrings) ~= "function" then return false end
    local rel = nil
    if type(MCF_SID) == "table" and type(MCF_SID.ModPath) == "string" and MCF_SID.ModPath ~= "" then
        rel = MCF_SID.ModPath
    elseif type(path) == "string" and path ~= "" then
        rel = path:gsub("\\", "/"):gsub("/[^/]+%.lua$", ""):gsub("/+$", "")
    end
    if rel == nil then return false end
    local filePath = rel .. "/lang/deathfeed_strings.lua"
    local ok = MCF_Invoke(AddStrings, filePath)
    if ok then
        stringsReady = true
        if type(StringExists) == "function" then
            local okE, exists = MCF_Invoke(StringExists, STRINGS_ROOT .. ".English.by")
            if not (okE and exists == true) then stringsReady = false end
        end
    end
    return stringsReady
end
function DF.Update(frame)
    if type(data) ~= "table" or type(data.mcfPlayers) ~= "table" then return false end
    local byId = data.mcfPlayers.byId
    if type(byId) ~= "table" then return false end
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    if stringsReady ~= true then DF.LoadStrings() end
    local now = math.floor(tonumber(frame) or tonumber(data.mcfFrame) or 0)
    if now <= 0 then return false end
    local ids = {}
    for k in pairs(byId) do ids[#ids + 1] = k end
    table.sort(ids, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na ~= nil and nb ~= nil then return na < nb end
        return tostring(a) < tostring(b)
    end)
    for i = 1, #ids do
        local rec = byId[ids[i]]
        local v = (type(rec) == "table") and rec.vitals or nil
        if type(v) == "table" and v.dead == true then
            local deathFrame = math.floor(tonumber(v.deathFrame) or 0)
            local key = tostring(ids[i])
            if deathFrame > 0 and deathFrame > (watermarks[key] or 0) then
                watermarks[key] = deathFrame
                if now - deathFrame <= FRESH_FRAMES then
                    local lines = FeedLines(rec, v, byId)
                    if lines ~= nil and #lines > 0 then
                        ShowFeed(key, lines)
                    end
                end
            end
        end
    end
    return true
end
-- 换局 / 离开对局：水印清掉（DUI 弹条有自己的寿命，无需清理）
function DF.Reset()
    watermarks = {}
end