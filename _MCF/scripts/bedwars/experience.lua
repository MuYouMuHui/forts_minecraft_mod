-- scripts/bedwars/experience.lua —— 经验 / 等级 / 经验条 UI
-- · data.mcfXP 经验点（击杀转移用；商店不再扣它）
-- · data.mcfTotalXP 累计经验（只增，用于等级阈值 / 统计）
-- · data.mcfLevel 等级；**商店货币**，购买时按整数 Lv 扣
-- · data.mcfLevelFlashFrame 升级帧（升级音效用的记录）
-- ★ 等级重算与升级音效写在 Update(frame) 的共同物理帧里；
-- 经验条控件只在 OnDraw 里做本机表现（只读 data）。
-- ★ 布局需求：《我的世界》同款 —— 经验条紧贴快捷栏正上方、宽度等于快捷栏，
-- 条正上方居中只显示等级数字（不再画"经验 / 累计"那一长行）。
-- 所以位置不写死屏幕像素，全部由快捷栏几何（scale / bottomMargin）推出来，
-- 改快捷栏缩放或换分辨率都不会错位。
Grid = Grid or {}
Grid.BedWarsExp = Grid.BedWarsExp or {}
local E = Grid.BedWarsExp
E.built = false
E.geomKey = nil
E.labelText = nil
E.labelW = nil
E.labelScript = nil
E.fillW = nil
E.logged = false
-- 控件名：全局唯一，Destroy 要逐个删
local TRACK = "MCFBW_XP_TRACK"
local FILL = "MCFBW_XP_FILL"
local LABEL = "MCFBW_XP_LABEL"
-- 快捷栏图集尺寸：与 config/hotbar.lua / player/hotbar/01_layout.lua 的 182x22 一致。
-- 经验条宽度 = 182 * scale，默认 scale = 2 → 364。
local HOTBAR_ATLAS_W = 182
local HOTBAR_ATLAS_H = 22
-- 经验条源图宽：xp_track.png 是 102x5 素材重采样来的，左右各 1 源像素是端帽
local XP_SRC_W = 102
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local function Cfg()
    return (type(Grid) == "table") and Grid.ExpConfig or nil
end
local function Thresholds()
    local cfg = Cfg()
    if type(cfg) == "table" and type(cfg.Thresholds) == "table"
        and #cfg.Thresholds >= 2 then
        return cfg.Thresholds
    end
    return { 0, 50, 150, 350, 700, 1200, 2000 }
end
function E.LevelFor(total)
    local th = Thresholds()
    local level = 1
    for i = 2, #th do
        if (tonumber(total) or 0) >= (tonumber(th[i]) or math.huge) then
            level = i
        else
            break
        end
    end
    return level
end
-- 升级音效坐标取第一座岛的村民（共享数据，各端一致）
local function SharedSoundPos()
    if type(data) == "table" and type(data.mcfBWVillagers) == "table"
        and type(data.mcfBWVillagers[1]) == "table" then
        local v = data.mcfBWVillagers[1]
        return tonumber(v.x) or 0, tonumber(v.y) or 0
    end
    return 0, 0
end
-- 共同物理帧：按累计经验重算等级，升级时写共享状态并播升级音效
function E.Update(frame)
    local cfg = Cfg()
    if type(cfg) ~= "table" or cfg.Enabled == false then return end
    if type(data) ~= "table" or type(data.mcfTotalXP) ~= "table" then return end
    data.mcfLevel = data.mcfLevel or {}
    data.mcfLevelFlashFrame = data.mcfLevelFlashFrame or {}
    local f = math.floor(tonumber(frame) or 0)
    local x, y = SharedSoundPos()
    -- ★ 等级直加模式（config/experience.lua 的 LevelGain = true）：
    -- 等级已经由根全局 MCF_BW_AddExp 按 LevelValues 加好（铁 +1 / 金 +10 /
    -- 钻 +100 / 绿 +200），这里**不再用阈值推导**，只负责升级音效 ——
    -- 看共享的 mcfLevelFlashFrame 有没有变（变了 = 刚有人升级）。
    -- 老算法（LevelGain = false）仍按 Thresholds 从累计经验推导等级。
    local direct = (cfg.LevelGain ~= false)
    E.seenFlash = E.seenFlash or {}
    for pid, total in pairs(data.mcfTotalXP) do
        local have = math.floor(tonumber(data.mcfLevel[pid]) or 1)
        if direct then
            local flash = math.floor(tonumber(data.mcfLevelFlashFrame[pid]) or 0)
            if flash > 0 and E.seenFlash[pid] ~= flash then
                E.seenFlash[pid] = flash
                if type(Grid.Sound) == "table" and type(Grid.Sound.World) == "function" then
                    MCF_Invoke(Grid.Sound.World, "levelUp", x, y, 0)
                end
            end
        else
            local want = E.LevelFor(tonumber(total) or 0)
            if want > have then
                data.mcfLevel[pid] = want
                data.mcfLevelFlashFrame[pid] = f
                if type(Grid.Sound) == "table" and type(Grid.Sound.World) == "function" then
                    MCF_Invoke(Grid.Sound.World, "levelUp", x, y, 0)
                end
            end
        end
    end
    -- 生存 / 饥饿：等级按 MC 公式从 mcfXP 推导，跨级时在人物位置播升级音效
    local mode = nil
    if type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local okMode, value = MCF_Invoke(Grid.Mode.Current)
        if okMode and value ~= nil then mode = tostring(value) end
    end
    if (mode == "survival" or mode == "hunger") and type(data.mcfXP) == "table"
        and type(Grid.ExpLevelFromTotal) == "function" then
        E.seenSurvLevel = E.seenSurvLevel or {}
        for pid, pool in pairs(data.mcfXP) do
            local level = Grid.ExpLevelFromTotal(pool)
            if E.seenSurvLevel[pid] ~= nil and level > E.seenSurvLevel[pid]
                and type(Grid.Sound) == "table" and type(Grid.Sound.PlayerPos) == "function"
                and type(Grid.Sound.World) == "function" then
                local px, py = Grid.Sound.PlayerPos(pid)
                MCF_Invoke(Grid.Sound.World, "levelUp", px, py, 0)
            end
            E.seenSurvLevel[pid] = level
        end
    end
end
-- 屏幕坐标系进出还原（和 player/vitalsbar.lua 的 WithScreen 同款）：
-- 所有控件都必须按"屏幕空间"建，否则会被当成世界坐标画到地图上。
local function WithScreen(fn)
    if type(fn) ~= "function" then return false end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local ok, ret = MCF_Invoke(fn)
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    return ok and ret
end
-- 布局脚本：交给引擎在真实分辨率下求值（ScreenW / ScreenH / W / H）
-- 只传一个方向时另一个保持原样（等级数字只需要改 X）
local function ApplyLayout(name, xScript, yScript)
    if type(name) ~= "string" or name == "" then return end
    if xScript ~= nil and type(SetControlLayoutX) == "function" then
        MCF_Invoke(SetControlLayoutX, "", name, xScript)
    end
    if yScript ~= nil and type(SetControlLayoutY) == "function" then
        MCF_Invoke(SetControlLayoutY, "", name, yScript)
    end
    if type(EvaluateLayoutScript) == "function" then
        MCF_Invoke(EvaluateLayoutScript, "", name, true)
    end
end
-- 快捷栏几何：经验条的所有位置都以它为基准（读不到就用默认 2 / 18）
local function HotbarGeom()
    local out = { scale = 2, bottomMargin = 18, x = nil, y = nil }
    local players = _G.MCFPlayers
    if type(players) == "table" and type(players.UI) == "table"
        and type(players.UI.Hotbar) == "table"
        and type(players.UI.Hotbar.settings) == "table" then
        local s = players.UI.Hotbar.settings
        local scale = tonumber(s.scale)
        if scale ~= nil and scale >= 1 then out.scale = math.floor(scale + 0.5) end
        local margin = tonumber(s.bottomMargin)
        if margin ~= nil and margin >= 0 then out.bottomMargin = margin end
        out.x = tonumber(s.x)
        out.y = tonumber(s.y)
    end
    out.width = HOTBAR_ATLAS_W * out.scale
    out.height = HOTBAR_ATLAS_H * out.scale
    return out
end
-- 读取模式与详情投票的活动状态。
local function VotingNow()
    return (Vote and type(Vote.IsActive) == "function" and Vote.IsActive())
        or (Grid.DetailVote and type(Grid.DetailVote.IsActive) == "function" and Grid.DetailVote.IsActive())
end
-- 等待本局投票提交，也兼容恢复对局与直接铺块。
local function VotesSettled()
    local api = Grid.Api -- 当前世界的生命周期状态。
    if type(api) ~= "table" or api.lastFrame == nil then return false end
    if api.commitDone == true then return true end
    local sample = type(Terrain) == "table" and Terrain.Sample or nil -- 地形采样阶段。
    if type(sample) == "table" and sample.scanned == true and sample.deferred ~= true then return true end
    if api.terrainFromData ~= true and api.lateJoin ~= true then return false end
    if data.mcfModeDone == true then return true end
    return Vote and type(Vote.IsDone) == "function" and Vote.IsDone() == true
        and Grid.DetailVote and type(Grid.DetailVote.IsDone) == "function"
        and Grid.DetailVote.IsDone() == true
end
-- 加载界面还挂着：经验条必须等它收起之后再初始化。
-- 判据取 Grid.Load 的三态（shown / userHidden / timeoutHidden）：
-- · hidden 才是"已经收起了"，shown 期间一个控件都不建；
-- · 开局按 H 主动隐藏（userHidden）也算收起，否则玩家永远看不到经验条。
local function LoadingScreenUp()
    local load = (type(Grid) == "table") and Grid.Load or nil
    if type(load) ~= "table" then return false end
    if load.shown ~= true then return false end
    if load.userHidden == true or load.timeoutHidden == true then return false end
    return true
end
-- 显示与占位共用同一条件。
function E.ShouldShow()
    if type(data) ~= "table" then return false end
    if LoadingScreenUp() then return false end
    if VotingNow() then return false end
    local mode = nil
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, value = MCF_Invoke(Grid.Mode.Current)
        if ok and value ~= nil then mode = tostring(value) end
    end
    if mode == "bedwars" then
        return type(data.mcfBWVillagers) == "table" and #data.mcfBWVillagers > 0
    end
    if mode == "survival" or mode == "hunger" then
        local cfg = Cfg()
        return cfg == nil or cfg.SurvivalBar ~= false
    end
    return false
end
-- 经验条占掉多高（像素）：条高 + 条底间隙 + 与状态行之间 2px 呼吸位。
-- 状态条（生命 / 护甲 / 饱食度）必须整体上移这么多才不会压在经验条上，
-- 所以这个数只在这里算一份 —— 所有模式共用，改配置不会两边各改一遍。
-- 必须在"经验条真的会画"时才返回非 0：不画却上移会留出一块空洞。
function E.Reserve()
    local cfg = Cfg()
    if type(cfg) ~= "table" or cfg.Enabled == false then return 0 end
    if not E.ShouldShow() or not VotesSettled() then return 0 end
    local bar = (type(cfg.Bar) == "table") and cfg.Bar or {}
-- 条高口径必须与 OnDraw 完全一致，否则状态条与经验条之间会差几个像素
    local barH = math.max(4, tonumber(bar.height) or 12)
    local gap = math.max(0, tonumber(bar.gapAboveHotbar) or 2)
    return barH + gap + 2
end
local ShouldShow = E.ShouldShow
-- 背包矿石自动兑换
-- 需求：每 25 帧检查一次玩家背包，里面只要有铁 / 金 / 钻石 / 绿宝石就自动换成经验。
-- 为什么不能只靠"掉落物 key 前缀"：商店 / 箱子 / 队友丢过来的矿石都不带 bw_ 前缀，
-- 那种矿石进了背包就永远换不了，玩家会觉得"背包里明明有铁锭，经验却不涨"。
-- 做法：读本机预测背包 -> 清格（P.SetSlot）-> 汇总价值 -> MCF_BW_AddExp 走共同帧结算。
-- ★ 清格不需要另外发事件：玩家模块的原子事务泵（sync.lua）每物理帧对比
-- "本机预测 vs 共同记录"，会自己把这几个槽位的改动提交上去。
-- ★ token 幂等：只有背包的主人会扫自己的背包，token 里带 pid + 帧号 + 自增序号，
-- 多端同时结算同一批物品的概率为零。
local CONVERT_ITEMS = {
    iron_ingot = true,
    gold_ingot = true,
    diamond = true,
    emerald = true,
}
E.convertSeq = 0
function E.TickInventory(actor, frame)
    local cfg = Cfg()
    if type(cfg) ~= "table" or cfg.Enabled == false then return 0 end
    if type(cfg.Values) ~= "table" then return 0 end
    -- 只在床战局生效（这条判断同时管着"这一局真的布了商店村民"）
    if not ShouldShow() then return 0 end
    -- 间隔取自 config/mode.lua 的 BedWars.InventoryConvertFrames（默认 25 帧 = 1 秒）
    local every = 25
    if type(Mode) == "table" and type(Mode.config) == "table"
        and type(Mode.config.BedWars) == "table" then
        every = math.max(1, math.floor(tonumber(Mode.config.BedWars.InventoryConvertFrames) or 25))
    end
    local f = math.floor(tonumber(frame) or 0)
    if f <= 0 or (f % every) ~= 0 then return 0 end
    if type(actor) ~= "table" then return 0 end
    local P = MCFPlayers
    if type(P) ~= "table" or type(P.Slots) ~= "function"
        or type(P.SetSlot) ~= "function" then
        return 0
    end
    local pid = math.floor(tonumber(actor.playerId or actor.id) or 0)
    if pid <= 0 then return 0 end
    local slots = P.Slots(actor)
    if type(slots) ~= "table" then return 0 end
    local total = 0
    local levelTotal = 0
    local gainMode = (cfg.LevelGain ~= false) and type(cfg.LevelValues) == "table"
    local slotCount = math.floor(tonumber(P.SLOT_COUNT) or 36)
    for i = 1, slotCount do
        local entry = slots[i]
        if type(entry) == "table" and type(entry.item) == "string"
            and CONVERT_ITEMS[entry.item] == true then
            local n = math.floor(tonumber(entry.count) or 0)
            local value = math.floor(tonumber(cfg.Values[entry.item]) or 0)
            if n > 0 and value > 0 then
                P.SetSlot(actor, i, nil, 0)
                total = total + n * value
                -- 等级直加口径：铁 +1 / 金 +10 / 钻 +100 / 绿 +200
                if gainMode then
                    levelTotal = levelTotal
                        + n * math.max(0, math.floor(tonumber(cfg.LevelValues[entry.item]) or 0))
                end
            end
        end
    end
    if total <= 0 then return 0 end
    E.convertSeq = math.floor(tonumber(E.convertSeq) or 0) + 1
    local token = string.format("inv_%d_%d_%d", pid, f, E.convertSeq)
    local x = math.floor(tonumber(actor.x) or 0)
    local y = math.floor(tonumber(actor.y) or 0)
    if type(MCF_BW_Send) == "function" then
        MCF_BW_Send("MCF_BW_AddExp",
            string.format("%d|%d|%d|%d|%d|%s", pid, total, levelTotal, x, y, token))
    end
    return total
end
-- 本机表现：track + fill 双精灵 + 居中等级数字
function E.OnDraw()
    local cfg = Cfg()
    if type(cfg) ~= "table" or cfg.Enabled == false then
        if E.built then E.Destroy() end
        return
    end
    if not ShouldShow() or not VotesSettled() then
        if E.built then E.Destroy() end
        return
    end
    if type(AddSpriteControl) ~= "function" then return end
    local bar = (type(cfg.Bar) == "table") and cfg.Bar or {}
    local barH = math.max(4, tonumber(bar.height) or 12)
    local gapHotbar = tonumber(bar.gapAboveHotbar) or 2
    local gapText = tonumber(bar.levelTextGap) or 6
    local z = tonumber(bar.z) or -90
    local g = HotbarGeom()
    local barW = math.max(32, math.floor(g.width))
    -- 快捷栏几何变化（改缩放 / 改底边距）时整组重建，避免条和快捷栏错位
    local key = table.concat({ tostring(barW), tostring(barH), tostring(gapHotbar),
        tostring(gapText), tostring(g.bottomMargin), tostring(g.y) }, ":")
    if E.built and E.geomKey ~= key then E.Destroy() end
    local mode = nil
    if type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
        local okMode, value = MCF_Invoke(Grid.Mode.Current)
        if okMode and value ~= nil then mode = tostring(value) end
    end
    local pid = nil
    if type(Grid.BedWarsVillagers) == "table"
        and type(Grid.BedWarsVillagers.LocalPid) == "function" then
        pid = Grid.BedWarsVillagers.LocalPid()
    end
    if pid == nil and type(MCFActors) == "table"
        and type(MCFActors.GetControlled) == "function" then
        local actor = MCFActors.GetControlled()
        pid = actor and actor.playerId or nil
    end
    local total, level = 0, 1
    if pid ~= nil then
        total = math.floor(tonumber((type(data.mcfTotalXP) == "table")
            and data.mcfTotalXP[pid] or 0) or 0)
        level = math.floor(tonumber((type(data.mcfLevel) == "table")
            and data.mcfLevel[pid] or 1) or 1)
    end
    -- 生存 / 饥饿覆盖：等级 = MC 公式从 mcfXP 推导（床战保持原口径）
    local survPool = nil
    if mode ~= nil and mode ~= "bedwars" and pid ~= nil
        and type(Grid.ExpLevelFromTotal) == "function" then
        survPool = math.floor(tonumber((type(data.mcfXP) == "table")
            and data.mcfXP[pid] or 0) or 0)
        level = Grid.ExpLevelFromTotal(survPool)
    end
    local frac = 1
    if cfg.LevelGain ~= false then
        -- 等级直加：没有"本级经验"可画，条按"每 levelsPerLoop 级走满一圈"跑
        -- （铁一颗 +1 级 ⇒ 条立刻走 1/10，金一颗 +10 级 ⇒ 走满一圈）
        local loop = math.max(1, math.floor(tonumber(bar.levelsPerLoop) or 10))
        frac = ((math.max(1, level) - 1) % loop) / loop
    else
        local th = Thresholds()
        local lo = tonumber(th[level]) or 0
        local hi = tonumber(th[level + 1]) or (lo + 50)
        if hi > lo then
            frac = math.max(0, math.min(1, (total - lo) / (hi - lo)))
        end
    end
    -- 生存 / 饥饿：条 = 本级进度（覆盖床战口径的 frac）
    if survPool ~= nil then
        local lo = Grid.ExpTotalForLevel(level)
        local hi = Grid.ExpTotalForLevel(level + 1)
        frac = (hi > lo) and math.max(0, math.min(1, (survPool - lo) / (hi - lo))) or 1
    end
    -- 三条定位脚本（以屏幕为基准）：
    -- 条底边 = 快捷栏顶边 - gapHotbar；等级数字底边 = 条顶边 - gapText
    local offBar = g.bottomMargin + g.height + gapHotbar
    local offText = offBar + barH + gapText
    local yBar = string.format("ScreenH-H-%.1f", offBar)
    local yText = string.format("ScreenH-H-%.1f", offText)
    -- 快捷栏被配置成固定 y 时跟着它走（默认配置下 y 为 nil，走上面的屏幕底部锚定）
    if g.y ~= nil then
        yBar = string.format("%.1f", g.y - gapHotbar - barH)
        yText = string.format("%.1f", g.y - gapHotbar - barH - gapText - 14)
    end
    -- 条的横向定位必须用**常量宽度**：fill 的控件宽会随进度变化，
    -- 用 "(ScreenW-W)/2" 会让填充条的左端跟着进度左右漂。
    local xConst = string.format("(ScreenW-%.1f)/2", barW)
    -- 端帽宽：源图 102 列里的 1 列，按当前条宽换算
    local insetPx = math.max(1, math.floor(barW / XP_SRC_W + 0.5))
    if not E.built then
        local okBuild = WithScreen(function()
            -- ★ 层序：控件 z **越大越靠前**（和 HUD 图标同一套坐标系）。
            -- 表现出来就是"经验条永远是一条黑底、看不到绿色"。
            MCF_Invoke(AddSpriteControl, "", TRACK, "MCF_UI_XP_TRACK", ANCHOR_TL,
                { x = barW, y = barH, z = 0 }, { x = 0, y = 0, z = z }, false)
            MCF_Invoke(AddSpriteControl, "", FILL, "MCF_UI_XP_FILL", ANCHOR_TL,
                { x = barW - 2 * insetPx, y = barH, z = 0 }, { x = 0, y = 0, z = z + 1 }, false)
            if type(AddTextControl) == "function" then
                -- 等级数字压在条之上（原版是条正上方的亮绿色数字）
                MCF_Invoke(AddTextControl, "", LABEL, tostring(level), ANCHOR_TL,
                    { x = 0, y = 0, z = z + 2 }, false, bar.levelTextStyle or "Normal")
            end
            ApplyLayout(TRACK, "(ScreenW-W)/2", yBar)
            ApplyLayout(FILL, string.format("(ScreenW-%.1f)/2+%d", barW, insetPx), yBar)
            ApplyLayout(LABEL, xConst, yText)
            return true
        end)
        if okBuild ~= true then return end
        E.built = true
        E.geomKey = key
        E.labelText = nil
        E.labelW = nil
        E.labelScript = nil
        E.fillW = nil
        E.fillShown = nil
        if not E.logged then
            E.logged = true
            if type(Log) == "function" then
                MCF_Invoke(Log, string.format(
                    "[MCF.BedWarsExp] bar w=%d h=%d off=%.1f textOff=%.1f",
                    barW, barH, offBar, offText))
            end
        end
    end
    -- 进度：填充条按内芯宽缩宽，左端固定让开一个端帽。
    -- 贴图是单色带，横向压缩不会产生脏斑；端帽因此永远由底槽提供。
    local innerW = math.max(1, barW - insetPx * 2)
    local wantW = math.max(1, math.floor(innerW * frac + 0.5))
    if E.fillW ~= wantW then
        E.fillW = wantW
        if type(SetControlSize) == "function" then
            MCF_Invoke(SetControlSize, "", FILL, { x = wantW, y = barH, z = 0 })
        end
    end
    -- 0% 时宽度压到 1 会留下一条绿边，直接隐藏比画一条假进度干净
    if type(ShowControl) == "function" then
        local visible = frac > 0
        if E.fillShown ~= visible then
            E.fillShown = visible
            MCF_Invoke(ShowControl, "", FILL, visible)
        end
    end
    -- 等级数字：内容 = 纯数字（原版样式），变了才写一次
    local text = tostring(level)
    if E.labelText ~= text then
        E.labelText = text
        E.labelW = nil
        if type(SetControlText) == "function" then
            MCF_Invoke(SetControlText, "", LABEL, text)
        end
    end
    -- 居中：引擎没有"文本水平对齐"接口，只能量出文字宽度再算 X。
    -- 量不到（控件还没排版完）时按 7px/字符估一个，下一帧再修。
    local textW = 0
    if type(GetControlSize) == "function" then
        local okSize, size = MCF_Invoke(GetControlSize, "", LABEL)
        if okSize and type(size) == "table" then textW = tonumber(size.x) or 0 end
    end
    if textW <= 0 then textW = 7 * #text end
    if E.labelW == nil or math.abs(E.labelW - textW) > 0.5 then
        E.labelW = textW
        local script = string.format("(ScreenW-%.1f)/2", textW)
        if E.labelScript ~= script then
            E.labelScript = script
            ApplyLayout(LABEL, script, nil)
        end
    end
    -- 等级数字颜色（原版亮绿）；数值不变就不重复调引擎
    local want = bar.levelTextColour
    if type(want) == "table" and type(SetControlColour) == "function"
        and type(Colour) == "function" then
        local cr, cg, cb, ca = tonumber(want.r) or 130, tonumber(want.g) or 255,
            tonumber(want.b) or 70, tonumber(want.a) or 255
        local colKey = string.format("%d,%d,%d,%d", cr, cg, cb, ca)
        if E.colourKey ~= colKey then
            E.colourKey = colKey
            local okCol, col = pcall(Colour, cr, cg, cb, ca)
            if okCol and col ~= nil then
                MCF_Invoke(SetControlColour, "", LABEL, col)
            end
        end
    end
end
function E.Destroy()
    if type(DeleteControl) == "function" then
        MCF_Invoke(DeleteControl, "", LABEL)
        MCF_Invoke(DeleteControl, "", FILL)
        MCF_Invoke(DeleteControl, "", TRACK)
    end
    E.built = false
    E.geomKey = nil
    E.labelText = nil
    E.labelW = nil
    E.labelScript = nil
    E.fillW = nil
    E.fillShown = nil
    E.colourKey = nil
end
function E.Reset()
    E.Destroy()
    E.logged = false
    E.seenFlash = {}
    E.seenSurvLevel = {}
end
-- 附魔扣级（拓展模组在共同事件内跨脚本调用）：payload "pid|levels|token"。
-- 只扣 data.mcfXP 经验点（床战商店货币 mcfLevel 不动）；token 幂等防重放；
-- 等级不足返回 false，由调用方保持原状（先验后扣由本函数一次完成）。
function MCF_XP_Spend(params)
    local text = tostring(params or "")
    local pidS, levelsS, token = text:match("^(%d+)|(%d+)|([%w_]+)$")
    local pid, levels = tonumber(pidS), tonumber(levelsS)
    if pid == nil or pid <= 0 or levels == nil or levels < 1 or levels > 1000
        or token == nil or type(data) ~= "table" or type(Grid) ~= "table"
        or type(Grid.ExpLevelFromTotal) ~= "function"
        or type(Grid.ExpTotalForLevel) ~= "function" then return false end
    if type(data.mcfXP) ~= "table" then return false end
    data.mcfXPSpendTokens = data.mcfXPSpendTokens or {}
    if data.mcfXPSpendTokens[token] == true then return false end
    local pool = math.floor(tonumber(data.mcfXP[pid]) or 0)
    local level = Grid.ExpLevelFromTotal(pool)
    if level < levels then return false end
    local cost = Grid.ExpTotalForLevel(level) - Grid.ExpTotalForLevel(level - levels)
    if cost <= 0 or pool < cost then return false end
    data.mcfXPSpendTokens[token] = true
    data.mcfXP[pid] = pool - cost
    return true
end
-- 直接加等级（调试 / 快进用）：payload "pid|levels"。
-- 与 MCF_BW_AddExp 的区别：那个按"点"加、走拾取路径；这个按"级"加，
-- 一次把总点顶到 ExpTotalForLevel(当前等级 + levels)，正好跨过整级边界。
-- 铁砧 / 附魔台结算要 level >= 消耗，这里给个整数级最省事。
function MCF_XP_GrantLevels(params)
    local pidS, levelsS = tostring(params or ""):match("^(%d+)|(%d+)$")
    local pid, levels = tonumber(pidS), tonumber(levelsS)
    if pid == nil or pid <= 0 or levels == nil or levels < 1 or levels > 1000
        or type(data) ~= "table" or type(Grid) ~= "table"
        or type(Grid.ExpLevelFromTotal) ~= "function"
        or type(Grid.ExpTotalForLevel) ~= "function" then return false end
    if type(data.mcfXP) ~= "table" then data.mcfXP = {} end
    local pool = math.floor(tonumber(data.mcfXP[pid]) or 0)
    local level = Grid.ExpLevelFromTotal(pool)
-- 目标总点用"新等级的下界"，进度条从 0 开始，看得见涨了整级
    local target = math.floor(tonumber(levels) or 0) + level
    data.mcfXP[pid] = Grid.ExpTotalForLevel(target)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        pcall(MCFLog.Write, "MCF.XP grant pid=" .. tostring(pid)
            .. " +" .. tostring(levels) .. "lv -> " .. tostring(target), "", true)
    end
    return true
end
-- 经验快照（本机表现查询，拓展模组面板用）：返回 "level|frac|pool" 扁平串。
function mcf_xp_snapshot(params)
    local pid = tonumber(tostring(params or ""):match("^(%d+)$") or "")
    if pid == nil or type(data) ~= "table" or type(Grid) ~= "table"
        or type(Grid.ExpLevelFromTotal) ~= "function"
        or type(Grid.ExpTotalForLevel) ~= "function"
        or type(data.mcfXP) ~= "table" then return "0|0|0" end
    local pool = math.floor(tonumber(data.mcfXP[pid]) or 0)
    local level = Grid.ExpLevelFromTotal(pool)
    local lo = Grid.ExpTotalForLevel(level)
    local hi = Grid.ExpTotalForLevel(level + 1)
    local frac = (hi > lo) and math.max(0, math.min(1, (pool - lo) / (hi - lo))) or 1
    return string.format("%d|%.3f|%d", level, frac, pool)
end
