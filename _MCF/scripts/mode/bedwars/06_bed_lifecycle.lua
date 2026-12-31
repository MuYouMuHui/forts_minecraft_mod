local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
local SUBTITLE_NAME = __MCF_SCOPE.SUBTITLE_NAME
local SUBTITLE_FADE = __MCF_SCOPE.SUBTITLE_FADE
local WithScreenFrame = __MCF_SCOPE.WithScreenFrame
local function BedDownText(bedTeam, viewerTeam)
    bedTeam = tonumber(bedTeam)
    if bedTeam ~= nil and viewerTeam ~= nil and bedTeam == viewerTeam then
        return MCF_Lang("mcf_bw_bed_down_own",
            "床被破坏！死亡后将不会复活！",
            "Your bed was destroyed! You will not respawn after dying!")
    end
    if bedTeam == 1 then
        return MCF_Lang("mcf_bw_bed_down_enemy_1",
            "一队床被破坏！死亡后不会复活！",
            "Team 1's bed was destroyed! You will not respawn after dying!")
    end
    return MCF_Lang("mcf_bw_bed_down_enemy_2",
        "二队床被破坏！死亡后不会复活！",
        "Team 2's bed was destroyed! You will not respawn after dying!")
end
-- 某队的床是不是已经拆了（判负 / 禁复活读这一个判据）
-- ★ 这个字段有两种形态，都必须认：
-- · 数字 = 床被拆掉那一刻的**共同物理帧**（见 OnBedRemoved）；
-- · true = 只记了“拆了”、没记帧号（旧存档写下来的值）。
function BW.TeamBedDown(team)
    local t = tonumber(team)
    if t == nil then return false end
    if type(data) ~= "table" or type(data.mcfBWBedsDown) ~= "table" then return false end
    local rec = data.mcfBWBedsDown[t]
    if rec == true then return true end
    return (tonumber(rec) or 0) > 0
end
-- 某队的床是**哪一帧**被拆的；0 = 床还在 / 不知道帧号（旧存档只写了 true）
-- 用途：把"床先被拆、之后才倒地"和"人先倒地、床才被拆"分开 ——
-- 前者手上那次机会作废（该结算就结算），后者不收回（他还能起身一次）。
-- 只看共同数据里的帧号，各端结论必然一致。
function BW.TeamBedDownFrame(team)
    local t = tonumber(team)
    if t == nil then return 0 end
    if type(data) ~= "table" or type(data.mcfBWBedsDown) ~= "table" then return 0 end
    local rec = data.mcfBWBedsDown[t]
    if rec == true then return 0 end
    local f = math.floor(tonumber(rec) or 0)
    if f <= 0 then return 0 end
    return f
end
-- 手上这次复活机会还算不算数（本次倒地与拆床的先后关系）：
-- · 床没拆 / 不知道拆床帧 / 记录里没有倒地帧（旧档）→ 保留（宁可多给一次，
-- 也绝不误判"永久死亡"）；
-- · 床在倒地**之前**就被拆了 → 作废。新死亡本来就不该发机会，
-- 出现这种值说明某个端的发放判据跑偏了（例如拿本机队伍当兜底），
-- 这里用共同帧号把它纠回来，保证各端最终收敛到同一个结论。
-- · 同帧（拆床与倒地落在同一物理帧）按**保留**处理：帧内先后无法判定，
-- 宁可让那个人多起身一次，也不能把还能复活的人误判成永久阵亡。
function BW.ChanceRevoked(team, deathFrame)
    local bf = BW.TeamBedDownFrame(team)
    if bf <= 0 then return false end
    local df = math.floor(tonumber(deathFrame) or 0)
    if df <= 0 then return false end
    return bf < df
end
-- 本机所在队伍的床是否已拆
function BW.LocalTeamBedDown()
    local myTeam = BW.LocalTeam()
    if myTeam == nil then return false end
    return BW.TeamBedDown(myTeam)
end
-- 拆床回调：blocks/bed.lua 的 OnCellRemoved 在拆掉整张床之后调一次（两端各一次）。
-- 只认 data.mcfBeds 里登记过的床（开局铺地形时那些 silent 清理没有登记，不会误触发）。
function BW.OnBedRemoved(col, row, color, team)
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return false end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return false end
    local bedTeam = tonumber(team)
    if bedTeam == nil then return false end
    data = data or {}
    if type(data.mcfBWBedsDown) ~= "table" then data.mcfBWBedsDown = {} end
-- ★ 记下"床被拆掉的那一帧"（共同物理帧），而不是简单的 true：
-- vitals 要拿它和玩家的"倒地帧"比大小，才能区分
-- · 床先拆、之后才倒地 → 这次不倒计时，死了就是真死（该结算就结算）；
-- · 人先倒地、床才被拆 → 倒计时早就发出去了，不收回（他还能起身一次）。
-- 帧号取不到时退回 true（只表示"拆了"，不参与先后比较），
-- 宁可少纠一次偏，也不能把 TeamBedDown 写成"没拆"而让全队又能复活。
    local downFrame = 0
    if type(Grid.Utils) == "table" then
        downFrame = math.floor(tonumber(Grid.Utils.frame) or 0)
    end
    data.mcfBWBedsDown[bedTeam] = (downFrame > 0) and downFrame or true
    -- ① 音效：拆床（config/sound.lua 的 C.Bed.break_，空表 = 静默）
    if type(Grid.Sound) == "table" and type(Grid.Sound.BedBreak) == "function" then
        local gx, gy = nil, nil
        local grid = GridGrid()
        if type(grid) == "table" and type(grid.WorldFromCell) == "function" then
            local okW, wx, wy = MCF_Invoke(grid.WorldFromCell, col, row)
            if okW then gx, gy = wx, wy end
        end
        MCF_Invoke(Grid.Sound.BedBreak, gx, gy)
    end
    -- ② 屏幕居中字幕：按"看的人属于哪队"选文案（纯本机表现，不写共同状态）
    BW.ShowSubtitle(BedDownText(bedTeam, BW.LocalTeam()))
    LogBoth("bed destroyed: team=" .. tostring(bedTeam) .. " color=" .. tostring(color)
        .. " frame=" .. tostring(data.mcfBWBedsDown[bedTeam]))
    return true
end
-- ③ 拆床的队伍"死亡后不再发放复活机会"：vitals 的 CanRespawn 会问这里
-- （见 player/vitals/02_survival.lua）。
-- 拆床**只影响之后的新死亡** ——
-- · 床被拆之前就已经倒地、复活倒计时已经发出的玩家：这次机会照样有效，
-- 必须等这条命也死掉才算真正死亡（床的拆除帧 > 倒地帧）；
-- · 床被拆之后才倒地的玩家：不发倒计时，当场就是真正死亡，
-- 对方全队都这样且床已拆 → 立刻结算（床的拆除帧 < 倒地帧）。
-- 两条判据都只读共同数据：data.mcfBWBedsDown[team] 的帧号 + 记录的
-- vitals.deathFrame（见 BW.ChanceRevoked），各端算出来完全一致。
-- ④ 床不掉落：Blocks.Remove 的掉落过滤钩子（见 blocks/map.lua）
-- 返回 false 表示这一格不掉东西；起床战争里所有床都不掉（拆对方床也一样）。
function BW.DropAllowed(name, col, row, source, def)
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return true end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return true end
    if BW.IsBedBlockName(name) then return false end
    return true
end
if type(Blocks) == "table" then Blocks.DropAllowed = BW.DropAllowed end
-- 胜负判定（起床战争）：返回获胜 teamId，0 = 还没结束。
-- · 只剩一支队伍还有在线玩家 → 那队赢（另一队全退了 = 主动退出剔除检查条件）
-- · 两队都还有人：对方**所有玩家都真正死亡**且对方的床已经拆了 → 结算
-- · "真正死亡"按人逐个查（不只看某一个人）：这队**每一个在线玩家**都
-- 既不活着、手上也没有还有效的复活机会；
-- · "有效的机会" = respawnAt > 0，且床**不是**在这次倒地之前就被拆的
-- （先后关系见 BW.ChanceRevoked：先拆床 → 机会作废；人先倒 → 机会保留）。
-- 床没拆的人只是暂时死着，等下会复活，不能判负；
-- 床拆之前倒下的那次机会也不能判负 —— 必须等这条命也死掉。
-- · 退出对局的玩家（online = 0）按既有口径整队剔除，既不算活人也不算机会；
-- 如果一支队一个人都不在线了，由上面"只剩一支在线队伍"那条直接判胜。
-- 与生存对抗（rules/init.lua 的 TeamCounts）口径一致：
-- retired / isTestDummy 不算，online = 退出即不计，alive = 在线且活着。
function BW.Evaluate(roster)
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return 0 end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return 0 end
    if type(roster) ~= "table" then return 0 end
    local maxSides = 100
    if type(MAX_SIDES) == "number" and MAX_SIDES > 0 then maxSides = MAX_SIDES end
    local teams, order = {}, {}
    local i
    for i = 1, #roster do
        local p = roster[i]
        if type(p) == "table" and p.isTestDummy ~= true and p.retired ~= true then
            -- 花名册给的是引擎队伍编号（p.teamId），与 rules/init.lua 的 TeamCounts 同款归一
            local t = tonumber(p.teamId) or tonumber(p.team) or 0
            if t > 0 then
                local side = t % maxSides
                local c = teams[side]
                if c == nil then
                    -- gone = 在线但已经**真正死亡**（永久，不会再起身）的人数
                    -- alive + pending + gone = online，逐个玩家都算到了，
                    -- 这正是"检查该队所有玩家是否存活且在线"的落点。
                    c = { team = side, total = 0, online = 0, alive = 0, pending = 0, gone = 0 }
                    teams[side] = c
                    order[#order + 1] = side
                end
                c.total = c.total + 1
                local online = not (p.online == 0 or p.online == false)
                if online then
                    c.online = c.online + 1
                    if p.alive == 1 or p.alive == true then
                        c.alive = c.alive + 1
                    elseif (tonumber(p.respawnAt) or 0) > 0
                        and not BW.ChanceRevoked(side, tonumber(p.deathFrame) or 0) then
                        -- 床被拆掉之前就已经"倒计时中"的玩家，
                        -- 不能拿他判负（否则人还没起身就被判输了）。
                        -- 反过来"床先拆、之后才倒地"的机会一律作废：
                        -- 这种死亡本来就该永久阵亡，直接进 gone 参与判负。
                        c.pending = c.pending + 1
                    else
                        c.gone = c.gone + 1
                    end
                end
            end
        end
    end
    table.sort(order)
    if #order < 2 then return 0 end
-- 只剩一支队伍有在线玩家：另一队全员退出（或没进过人）→ 由剩下这队获胜
    local onlineTeams = {}
    for i = 1, #order do
        if teams[order[i]].online > 0 then onlineTeams[#onlineTeams + 1] = order[i] end
    end
    if #onlineTeams == 1 then return onlineTeams[1] end
-- 两队都还有在线玩家：看谁把对方打没了（对方全灭 + 对方床已拆）
    for i = 1, #order do
        local side = order[i]
        if teams[side].online > 0 then
            local enemies, beaten = 0, 0
            local j
            for j = 1, #order do
                local other = order[j]
                if other ~= side and teams[other].online > 0 then
                    enemies = enemies + 1
                    -- 这条必须同时成立才算"打没了"：
                    -- ① 这队一个活人都没有了（全灭）
                    -- ② 这队没有人还握着"有效的复活机会"（倒计时中 = 还没真正死亡，
                    -- 见上面 pending 的说明）；
                    -- 也就是说"在线玩家数 == 已永久阵亡数"都行，
                    -- 只要没有活人、没有机会，就是全队真死
                    -- ③ 这队的床已经拆了（否则他们还会复活，不能判负）
                    -- ④ 逐人核对：**每个在线玩家**都归档到了 alive / pending / gone
                    -- 三者之一（gone == online 等价于"活人 0 + 机会 0"，这里显式写出来，
                    -- 以后万一加了新的计数分支也不会被漏掉当成"打没了"）
                    local t2 = teams[other]
                    local online2 = tonumber(t2.online) or 0
                    local gone2 = tonumber(t2.gone) or 0
                    if t2.alive == 0
                        and (tonumber(t2.pending) or 0) == 0
                        and online2 > 0 and gone2 == online2
                        and BW.TeamBedDown(other) then
                        beaten = beaten + 1
                    end
                end
            end
            if enemies > 0 and beaten == enemies then return side end
        end
    end
    return 0
end
-- 物理帧：掉进虚空即死
function BW.Update(frame)
    if type(data) ~= "table" then return end
    local f = math.floor(tonumber(frame) or 0)
    -- 拆床字幕：到点消失；末尾 SUBTITLE_FADE 帧用 SetControlAlpha 逐帧淡出
    -- （放在最前面，别被下面的 return 跳过）
    local subLeft = tonumber(BW.subtitleLeft) or 0
    if subLeft > 0 then
        BW.FitSubtitleX()
        local fadeFrames = tonumber(BW.subtitleFade) or SUBTITLE_FADE
        if fadeFrames < 1 then fadeFrames = 1 end
        local alpha = 1
        if subLeft <= fadeFrames then
            alpha = subLeft / fadeFrames
            if alpha < 0 then alpha = 0 end
        end
        local prevAlpha = tonumber(BW.subtitleAlpha)
        if prevAlpha == nil or math.abs(prevAlpha - alpha) > 0.001 then
            BW.subtitleAlpha = alpha
            if type(SetControlAlpha) == "function" then
                WithScreenFrame(function()
                    MCF_Invoke(SetControlAlpha, "", SUBTITLE_NAME, alpha)
                end)
            end
        end
        BW.subtitleLeft = subLeft - 1
        if BW.subtitleLeft <= 0 then BW.HideSubtitle() end
    end
    -- 起床战争子系统：在共同物理帧里确定性推进（帧号计时器，禁止 ScheduleCall）。
    -- 本函数只在 bedwars 模式被 Grid.Mode.Update 调用，无需再判模式。
    if type(Grid.BedWarsDrops) == "table" and type(Grid.BedWarsDrops.Update) == "function" then
        MCF_Invoke(Grid.BedWarsDrops.Update, f)
    end
    if type(Grid.BedWarsExp) == "table" and type(Grid.BedWarsExp.Update) == "function" then
        MCF_Invoke(Grid.BedWarsExp.Update, f)
    end
    -- 商店会话层：目录编译 / 物品校验（首个物理帧完成一次，R5.1）
    if type(Grid.BedWarsShop) == "table" and type(Grid.BedWarsShop.Update) == "function" then
        MCF_Invoke(Grid.BedWarsShop.Update, f)
    end
    -- 死亡经验：击中句柄 10 秒到期清理 + 投票档位自愈
    if type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.Update) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.Update, f)
    end
    -- 回城火药：读条倒计时 / 到点传送 / 移动或受击打断
    if type(Grid.BedWarsReturn) == "table"
        and type(Grid.BedWarsReturn.Update) == "function" then
        MCF_Invoke(Grid.BedWarsReturn.Update, f)
    end
    if type(Grid.BedWarsTraps) == "table" and type(Grid.BedWarsTraps.Update) == "function" then
        MCF_Invoke(Grid.BedWarsTraps.Update, f)
    end
    -- 生物：索敌 / 追击 / 攻击都在这里推进（每帧都要跑，别放到下面的限频段）
    if type(MCFMob) == "table" and type(MCFMob.Update) == "function" then
        MCF_Invoke(MCFMob.Update, f)
    end
    -- 旧需求：出生点 / 物资生成点 / 村民位置的 3x3 内禁止放置（本期已关闭）。
    -- 区域表缺失（旧存档、重进时字段没带回来）就地按共同坐标重建一次，
    -- 代价只是几个 table 判断，建好了就一直只是"有没有表"的检查。
    -- ProtectZoneEnabled = false 时整段跳过，每帧连一次函数调用都不花。
    if BW.ProtectEnabled() then
        MCF_Invoke(BW.EnsureProtect)
    end
    -- 需求：死亡后清空背包且不产生掉落物。死亡结算读的是 data.mcfDeathDropMode，
    -- 重进 / 旧存档 / 投票残值都可能把它写回 all，这里每帧自愈一次（结论恒定，
    -- 所以各端在同一帧做同一件事，不会分叉）。
    if BW.DeathClearEnabled()
        and (type(data.mcfDeathDropMode) ~= "string"
            or data.mcfDeathDropMode ~= "clear") then
        MCF_Invoke(BW.ApplyDeathClear)
    end
    local zone = type(data) == "table" and data.mcfZone or nil  -- 饥饿游戏用，床战没有
    if zone ~= nil then return end
    local every = 5
    if f <= 0 or f % every ~= 0 then return end
    local cfg = Cfg()
    local gg = GridGrid()
    if gg == nil then return end
    local unit = tonumber(gg.cellSize) or 128
    local rows = tonumber(gg.rows) or 0
    local originY = tonumber(gg.originY) or 0
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local ok, sign = MCF_Invoke(mcf_api_GetUpSign)
        if ok and tonumber(sign) ~= nil then up = tonumber(sign) end
    end
    -- ★ 触底即死：网格外的格子是实心碰撞（rig/control.lua 的 SolidHeight），
    -- 人物理上掉不出网格，只会停在网格底边的"虚拟地板"上 —— 旧判定
    -- （底边下方 VoidMarginCells 格）永远触发不了，掉虚空的人全堆在底部。
    -- 现在改成：脚底离网格底边不足 VoidTouchCells 格 = 站在虚拟地板上
    -- 直接判虚空死亡（空岛地形在 ~55% 高度且床战禁拆地形，合法位置
    -- 不可能到底边，无误杀）。底边公式与 vitals 的 CheckVoid 同款。
    local touch = tonumber(cfg.VoidTouchCells)
    if touch == nil then touch = 0.25 end
    local bottomEdge
    if up > 0 then
        bottomEdge = originY
    else
        bottomEdge = originY + rows * unit
    end
    local actor = nil
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local ok, got = MCF_Invoke(MCFActors.GetControlled)
        if ok then actor = got end
    end
    if type(actor) ~= "table" then return end
    local y = tonumber(actor.y)
    if y == nil then return end
    -- above = 脚底在底边上方多少（世界单位，up 两种符号都成立）
    local above = (y - bottomEdge) * up
    local falling = above <= unit * touch
    if not falling then
        BW.voidWarned = false
        return
    end
    if BW.voidWarned then return end
    BW.voidWarned = true
    local vitals = (type(MCFPlayers) == "table") and MCFPlayers.Vitals or nil
    if type(vitals) == "table" and type(vitals.HurtLocal) == "function" then
        MCF_Invoke(vitals.HurtLocal, actor, 1000, "void", f)
    end
end
function BW.Reset()
    BW.bedPlaced = false
    BW.voidWarned = false
-- 拆床字幕：新一局不许带着上一局的字幕（控件也要真的删掉，否则残留在屏幕上）
    BW.HideSubtitle()
-- 保护区域的自愈重试标记（本机局部）：新一局必须重新试一次
    BW.protectKey = nil
    if type(Grid.BedWarsVillagers) == "table" and type(Grid.BedWarsVillagers.Reset) == "function" then
        MCF_Invoke(Grid.BedWarsVillagers.Reset)
    end
    if type(Grid.BedWarsExp) == "table" and type(Grid.BedWarsExp.Reset) == "function" then
        MCF_Invoke(Grid.BedWarsExp.Reset)
    end
    -- 商店会话层：销毁面板 + 页码归 1 + 清本机状态
    -- ★ 当前 BW.Reset() 全仓无调用方；真实重置入口是 Grid.Mode.Reset()（mode.lua）。
    -- 这里保留调用（无害），将来若恢复 BW.Reset 仍然生效。
    if type(Grid.BedWarsShop) == "table" and type(Grid.BedWarsShop.Reset) == "function" then
        MCF_Invoke(Grid.BedWarsShop.Reset)
    end
    -- 死亡经验：清句柄 + 清档位（新一局重新投票）
    if type(Grid.BedWarsDeathExp) == "table"
        and type(Grid.BedWarsDeathExp.Reset) == "function" then
        MCF_Invoke(Grid.BedWarsDeathExp.Reset)
    end
    -- 生物清场：表现层 + 共享记录一起清（新一局不该带着上一局的村民）
    if type(MCFMob) == "table" and type(MCFMob.Reset) == "function" then
        MCF_Invoke(MCFMob.Reset)
    end
end
-- 生物注册：商店村民 + 守卫
-- 商店村民的外观（衣服款式 + 职业）在生成时按共同 seed 随机挑，各端一致；
-- 皮肤 id 由 MCFVillagerSkin.Ensure(style, work) 现算，不在这里写死。
if type(MCFMob) == "table" and type(MCFMob.Register) == "function" then
    MCFMob.Register("villager_shop", {
        name = "Villager (Shop)",
        skin = "villager",
        hp = 20,
        hostile = false,          -- 商店 NPC：只转头发呆，不主动打人
        behavior = "idle",
        speed = 0,
        -- 索敌半径只用来决定"转头看谁"：给大一点，玩家靠近就朝向最近的玩家
        aggroRange = 24,
        -- 与自然村民同一套待机 / 走路动作
        anims = { idle = "villager_idle", walk = "villager_walk", die = "die" },
    })
    -- 守卫：生物模块"自动锁定并攻击玩家 + 穿护甲"的示例配置。
    -- 默认不生成（config/mode.lua 的 BedWars.Guard.Enabled = false），
    -- 把那个开关打开就会在每座副岛 / 中央岛站一只。
    MCFMob.Register("guard", {
        name = "Guard",
        skin = "villager",
        hp = 40,
        team = nil,               -- 中立：谁都打
        hostile = true,
        speed = 2.0,              -- 格 / 秒
        aggroRange = 9,           -- 索敌半径（格）
        attackRange = 1.4,        -- 贴身距离（格）
        attackDamage = 4,
        attackCooldown = 30,      -- 帧（25 帧 = 1 秒）
        armor = { head = "iron", chest = "iron", legs = "iron", feet = "iron" },
        style = "plains",
        work = "armorer",
    })
end
