-- scripts/mode/mode.lua —— 模式调度层
-- 所有"这一局是什么玩法"的判断都收敛到这里，其它模块只问 Grid.Mode：
-- · Current() 本局模式 id（survival / hunger / bedwars）
-- · TerrainStyle() 本局该用哪套地形生成（交给 Terrain.Source.Activate）
-- · ApplyTerrain() 详情投票结算后记录地形风格
-- · PrepareMode() 模式专属准备（饥饿：阵营/收缩区；床战：床布点表）
-- · PostGenerate() 铺方块 + 撒矿完成后分帧布点
-- · Hostile() 敌我判定的唯一入口（替代散落的 SameSide 调用）
-- · SpawnPointFor() 出生点覆盖（床战 = 本岛中心，饥饿 = 环带，其余 nil）
-- · Evaluate() 模式自带的胜方判定（饥饿：最后存活的阵营）
-- 模式级的强制规则（不进投票）：
-- · 饥饿游戏：死亡必定掉落全部物品（data.mcfDeathDropMode = "all"），
-- 且不可复活（data.mcfNoRespawn = true），
-- 且**必须关闭空间遮罩**（data.mcfMaskEnabled = false，需求硬规则）；
-- · 其余模式：死亡掉落档位 / 空间遮罩开关由详情投票决定
-- 同步铁律：本文件的写操作全部发生在"共同帧"（投票帧 / 物理帧 Update），
-- 读取可以随时；不进 data 的东西一律只放本机局部表。
Grid = Grid or {}
Grid.Mode = Grid.Mode or {}
local M = Grid.Mode
M.ID_SURVIVAL = "survival"
M.ID_HUNGER = "hunger"
M.ID_BEDWARS = "bedwars"
M.ID_BLOODMOON = "bloodmoon"
local function Cfg()
    if type(Mode) == "table" and type(Mode.config) == "table" then return Mode.config end
    return nil
end
local function LogBoth(en, ...)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en, ...)
    end
end
local function ModeDef(id)  -- 按 id 取模式定义
    local cfg = Cfg()
    if cfg == nil or type(cfg.Modes) ~= "table" then return nil end
    for index = 1, #cfg.Modes do
        if cfg.Modes[index].id == id then return cfg.Modes[index] end
    end
    return nil
end
-- 基本查询
function M.Current()  -- 本局模式 id
    if type(data) == "table" and type(data.mcfMode) == "string" then
        local def = ModeDef(data.mcfMode)
        if def ~= nil then return data.mcfMode end
    end
    local cfg = Cfg()
    if cfg ~= nil and ModeDef(cfg.DefaultOption) ~= nil then return cfg.DefaultOption end
    return M.ID_SURVIVAL
end
function M.Is(id)  -- 本局是不是某个模式
    return M.Current() == id
end
function M.Detail()  -- 本局详情投票结果（地形/保护/复活/掉落/快速发育）
    if type(data) == "table" and type(data.mcfDetail) == "table" then return data.mcfDetail end
    return {}
end
function M.DetailGroups()  -- 当前模式的详情分组（界面用）
    local cfg = Cfg()
    if cfg == nil or type(cfg.Detail) ~= "table" then return {} end
    local groups = cfg.Detail[M.Current()]
    if type(groups) ~= "table" then return {} end
    return groups
end
-- 地形风格
function M.TerrainStyle()  -- 本局该用哪套地形生成
    local def = ModeDef(M.Current())
    if def ~= nil and type(def.terrain) == "string" and def.terrain ~= "detail" then
        return def.terrain
    end
    -- 生存对抗：由详情投票的地形组决定；没投就用本图地形
    local terrain = M.Detail().terrain
    if type(terrain) == "string" and terrain ~= "" then return terrain end
    return "map"
end
function M.ApplyTerrain(style, seed)  -- 记录地形风格（真正 Activate 在 commit 阶段）
    data = data or {}
    if type(style) ~= "string" or style == "" then style = nil end
    data.mcfModeTerrain = { style = style, seed = tonumber(seed) or 0 }
    return true
end
function M.AppliedTerrain()  -- 取记录下来的地形风格（nil = 还没投完）
    local t = type(data) == "table" and data.mcfModeTerrain or nil
    if type(t) ~= "table" then return nil end
    return t.style
end
-- 自然生成倍率（结构 / 水囊 / 岩浆 / 树苗密度）：只有饥饿游戏减半，其它模式 1
-- 所有生成端（群系结构、液体囊、树苗）统一问这里，避免各处各写一份判断。
function M.NatureScale()
    local cfg = Cfg()
    local hunger = (cfg ~= nil and type(cfg.Hunger) == "table") and cfg.Hunger or nil
    local scale = 1
    if M.Is(M.ID_HUNGER) and hunger ~= nil then
        scale = tonumber(hunger.NatureScale) or 1
    end
    if scale < 0 then scale = 0 end
    if scale > 1 then scale = 1 end
    return scale
end
-- 地图方块总数上限：饥饿游戏硬限制 9000 格；其它模式 0 = 不封顶
function M.MapBlockLimit()
    if not M.Is(M.ID_HUNGER) then return 0 end
    local cfg = Cfg()
    local hunger = (cfg ~= nil and type(cfg.Hunger) == "table") and cfg.Hunger or nil
    local limit = (hunger ~= nil) and tonumber(hunger.MaxMapBlocks) or nil
    if limit == nil or limit <= 0 then return 0 end
    return math.floor(limit)
end
-- 地形可用的每列行数：方块预算 ÷ 列数 × 地形占比。
-- 结构 / 箱子需要留出余量，否则地形铺满预算后它们会被硬闸门整段截断。
function M.TerrainRowBudget(columns)
    local limit = M.MapBlockLimit()
    if limit <= 0 then return 0 end
    columns = math.floor(tonumber(columns) or 0)
    if columns < 1 then return 0 end
    local cfg = Cfg()
    local hunger = (cfg ~= nil and type(cfg.Hunger) == "table") and cfg.Hunger or nil
    local share = tonumber(hunger and hunger.TerrainBudgetShare) or 0.92
    if share <= 0 then share = 0.92 end
    if share > 1 then share = 1 end
    local rows = math.floor(limit * share / columns)
    if rows < 8 then rows = 8 end
    return rows
end
-- 敌我判定
function M.FactionOf(pid)  -- 饥饿游戏的阵营号（1..8）
    pid = tonumber(pid)
    if pid == nil then return 0 end
    local factions = type(data) == "table" and data.mcfFactions or nil
    if type(factions) == "table" then
        local client = math.floor(pid / 10000)
        local got = tonumber(factions[client])
        if got ~= nil and got > 0 then return math.floor(got) end
    end
    local cfg = Cfg()
    local count = 8
    if cfg ~= nil and type(cfg.Hunger) == "table" then
        count = math.floor(tonumber(cfg.Hunger.Factions) or 8)
    end
    if count < 2 then count = 2 end
    return (math.floor(pid) % count) + 1
end
-- 血月筑城当前对局形态（coop / versus）；读共同详情，缺省按默认合作
local function BloodmoonFormation()
    if type(Grid) == "table" and type(Grid.Bloodmoon) == "table"
        and type(Grid.Bloodmoon.Formation) == "function" then
        local ok, f = MCF_Invoke(Grid.Bloodmoon.Formation)
        if ok and type(f) == "string" and f ~= "" then return f end
    end
    local d = M.Detail()
    if type(d.formation) == "string" and d.formation ~= "" then return d.formation end
    return "coop"
end
-- 敌我判定（唯一入口）
-- teamA / teamB 是引擎 teamId（可能为 nil）；pidA / pidB 是玩家编号。
-- 饥饿游戏：只看阵营（同阵营 = 友好）；
-- 血月筑城合作模式：所有队伍互为友军（仅对抗模式区分敌我）；
-- 其它模式：沿用引擎的"同一边 = 友好"（teamId % MAX_SIDES 相同）。
function M.Hostile(pidA, teamA, pidB, teamB)
    if M.Is(M.ID_HUNGER) then
        if pidA == nil or pidB == nil then return true end
        return M.FactionOf(pidA) ~= M.FactionOf(pidB)
    end
    if M.Is(M.ID_BLOODMOON) and BloodmoonFormation() ~= "versus" then
        return false
    end
    local a, b = tonumber(teamA), tonumber(teamB)
    if a == nil or b == nil or a <= 0 or b <= 0 then return false end
    local sides = tonumber(MAX_SIDES) or 100
    return (a % sides) ~= (b % sides)
end
function M.SameTeam(pidA, teamA, pidB, teamB)  -- Hostile 的反义（读起来更清楚的地方用）
    return not M.Hostile(pidA, teamA, pidB, teamB)
end
-- 死亡后能否复活（唯一入口）
-- 需求：饥饿游戏"死亡后不可复活"，最后存活的玩家获胜。
-- 判定顺序很重要：
-- 1) 模式是饥饿游戏 -> 一律禁止。这条**不依赖** data.mcfNoRespawn 是否已经写好：
-- Prepare 只在投票结算后跑，若投票链路没结算（单机 / 非房主 / 通道异常），
-- data.mcfNoRespawn 就是 nil，旧代码只看这个字段，于是照样复活。
-- 2) 其余模式 -> 看共同 data.mcfNoRespawn（床战会显式置 nil = 允许复活）。
-- 这是个只读判定，不写 data，任何端任何时刻调用结果一致。
function M.NoRespawn()
    if M.Is(M.ID_HUNGER) then return true end
    return data ~= nil and type(data) == "table" and data.mcfNoRespawn == true
end
-- 把"禁复活"跨脚本推给 _MCF_actors（复活计时与复活入口都在那边）
-- ★ 为什么必须跨脚本推：引擎给每个脚本各存一份 data（官方文档
-- "all state must be stored within the data table ... for each script"），
-- 本文件写的 data.mcfNoRespawn 在 _MCF_actors 里**永远读不到** ——
-- 这正是"饥饿游戏死亡后还能复活"的根因。
-- 推送对所有模式都做（饥饿 = 1 禁止，其余 = 0 允许），
-- 这样上一局留下的"禁复活"不会漏掉撤销。
function M.PushNoRespawn(banned)
    data = data or {}
    local flag = 1
    if banned ~= true then flag = 0 end
    -- 本脚本自己的共同字段也同步维护（供 M.NoRespawn 与重进恢复用）
    if flag == 1 then
        data.mcfNoRespawn = true
    else
        data.mcfNoRespawn = nil
    end
    if type(MCF_CallScript) ~= "function" then return false end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_actors"), -1,
        "mcf_players_set_no_respawn", { flag }, nil)
    if not ok then return false end
-- 必须要求对方**明确回执**：CallScript 在"脚本没装载 / 函数不存在"时返回
-- def（这里是 nil），而 nil ~= false 会被误判成成功 —— 那样会漏掉整条规则。
    if type(ret) == "table" then
        if ret.ok == false then return false end
        return true
    end
    return ret == 1 or ret == 0 or ret == true
end
-- 模式准备
function M.PrepareMode(detail)  -- 详情结算后调用：模式专属的共同数据准备
    data = data or {}
    local mode = M.Current()
    if mode == M.ID_HUNGER then
        -- 饥饿游戏：死亡必定全掉（需求），不走投票，所以在这里强制覆盖 ——
        -- 放在 Hunger.Prepare 之前，Prepare 里再写其它字段也不会把它盖掉。
        data.mcfDeathDropMode = "all"
        if type(Grid.DeathDropVote) == "table"
            and type(Grid.DeathDropVote.PushMode) == "function" then
            MCF_Invoke(Grid.DeathDropVote.PushMode, "all")
        end
        -- 死亡不可复活：由模式层统一跨脚本下发（饥饿 = 禁止）
        M.PushNoRespawn(true)
        -- 空间遮罩：需求「饥饿游戏必须关闭」—— 无视投票结果强制关闭。
        -- 放在 Hunger.Prepare 之前，Prepare 里不会再改这个字段。
        -- 注意这是"共同 data"，各端执行同一段逻辑，结论必然一致。
        local cfgH = Cfg()
        local hungerCfg = (cfgH ~= nil) and cfgH.Hunger or nil
        local maskAllowed = (type(hungerCfg) == "table") and hungerCfg.SpaceMask == true
        if type(Grid.MaskVote) == "table" and type(Grid.MaskVote.Apply) == "function" then
            MCF_Invoke(Grid.MaskVote.Apply, maskAllowed)
        else
            data.mcfMaskEnabled = maskAllowed
        end
        if maskAllowed then
            LogBoth("hunger: space mask forced OFF is disabled by config SpaceMask=true",
                L"[MCF] 饥饿游戏: 配置 SpaceMask=true，允许空间遮罩（与需求不符）")
        end
        if type(Grid.Hunger) == "table" and type(Grid.Hunger.Prepare) == "function" then
            MCF_Invoke(Grid.Hunger.Prepare, detail)
        end
    elseif mode == M.ID_BEDWARS then
        -- 床战允许复活：显式下发"允许"，
        -- 否则上一局饥饿模式推过去的"禁复活"会留在对方 State 里不撤销。
        M.PushNoRespawn(false)
        -- ★ 需求：起床战争死亡后**清空背包且不产生掉落物**（"clear" 档）。
        -- 放在这里（而不是等详情投票）是因为 detail.drop 在床战是 nil，
        -- 第 4 步的 Apply(nil) 会把它归一到 "all" —— 必须由模式硬规则覆盖。
        -- Apply 会同时写 data.mcfDeathDropMode 并把档位推给玩家模块。
        if type(Grid.BedWars) == "table"
            and type(Grid.BedWars.ApplyDeathClear) == "function" then
            MCF_Invoke(Grid.BedWars.ApplyDeathClear)
        end
        if type(Grid.BedWars) == "table" and type(Grid.BedWars.Prepare) == "function" then
            MCF_Invoke(Grid.BedWars.Prepare, detail)
        end
        -- ★ 需求：起床战争死亡后**固定 15 秒**复活，不走详情投票。
        -- 这里必须放在 ApplyAll 的第 3 步（复活时间）之后 —— PrepareMode 是最后一步，
        -- 否则会被"本模式没有 respawn 组 -> Apply(0) 清空"覆盖掉。
        if type(Grid.RespawnVote) == "table" and type(Grid.RespawnVote.Apply) == "function" then
            local cfgBw = Cfg()
            local bwCfg = (cfgBw ~= nil and type(cfgBw.BedWars) == "table")
                and cfgBw.BedWars or {}
            local sec = math.floor(tonumber(bwCfg.RespawnSeconds) or 15)
            if sec < 1 then sec = 15 end
            MCF_Invoke(Grid.RespawnVote.Apply, sec)
        end
    elseif mode == M.ID_BLOODMOON then
        -- 血月筑城：夜晚阵亡后不进自动复活计时，统一由日出强制复活事件拉起
        M.PushNoRespawn(true)
        if type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.Prepare) == "function" then
            MCF_Invoke(Grid.Bloodmoon.Prepare, detail)
        end
    else
        -- 生存对抗等其它模式：同样要显式撤销"禁复活"
        M.PushNoRespawn(false)
    end
    return true
end
function M.PostGenerate()  -- 铺方块 + 撒矿完成后分帧布点（返回 true = 全部完成）
    local mode = M.Current()
    if mode == M.ID_HUNGER then
        if type(Grid.Hunger) == "table" and type(Grid.Hunger.PostGenerate) == "function" then
            -- MCF_Invoke 的第一个返回值只是“调用是否成功”，不是 PostGenerate 的完成标记。
            -- 必须取第二个返回值，否则第一批箱子放完就会被误判为全部完成。
            local ok, done = MCF_Invoke(Grid.Hunger.PostGenerate)
            if not ok then return true end  -- 出错时交给外层结束本阶段，避免每帧重复报错
            return done == true
        end
    elseif mode == M.ID_BEDWARS then
        if type(Grid.BedWars) == "table" and type(Grid.BedWars.PostGenerate) == "function" then
            return MCF_Invoke(Grid.BedWars.PostGenerate) == true
        end
    elseif mode == M.ID_BLOODMOON then
        if type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.PostGenerate) == "function" then
            local ok, done = MCF_Invoke(Grid.Bloodmoon.PostGenerate)
            if not ok then return true end
            return done == true
        end
    end
    return true
end
-- 出生点覆盖
function M.SpawnPointFor(clientIndex, teamId, lane, lanes)  -- 返回 x, y（世界坐标）或 nil
    local mode = M.Current()
    if mode == M.ID_BEDWARS then
        if type(Grid.BedWars) == "table" and type(Grid.BedWars.SpawnPointFor) == "function" then
            local ok, x, y = MCF_Invoke(Grid.BedWars.SpawnPointFor, clientIndex, teamId, lane, lanes)
            if ok and x ~= nil and y ~= nil then return x, y end
        end
    elseif mode == M.ID_HUNGER then
        if type(Grid.Hunger) == "table" and type(Grid.Hunger.SpawnPointFor) == "function" then
            local ok, x, y = MCF_Invoke(Grid.Hunger.SpawnPointFor, clientIndex, teamId, lane, lanes)
            if ok and x ~= nil and y ~= nil then return x, y end
        end
    elseif mode == M.ID_BLOODMOON then
        if type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.SpawnPointFor) == "function" then
            local ok, x, y = MCF_Invoke(Grid.Bloodmoon.SpawnPointFor, clientIndex, teamId, lane, lanes)
            if ok and x ~= nil and y ~= nil then return x, y end
        end
    end
    return nil
end
-- 复活点向上偏移（格）：起床战争 = config/mode.lua 的 BedWars.RespawnLiftCells
-- （默认 3）。需求：复活在床 / 基岩里时整体抬高，玩家从空中落回地面复活。
-- ★ 偏移只由 vitals/05_actor_sync.lua 的 SettleRespawn 消费，绝不能并进
-- M.SpawnPointFor —— 那张表还被出生点登记表 / 保护区 3x3 几何复用。
-- 其它模式一律返回 0（不动任何模式的复活点）。
function M.RespawnLiftCells()
    if M.Current() ~= M.ID_BEDWARS then return 0 end
    if type(Grid.BedWars) == "table"
        and type(Grid.BedWars.RespawnLiftCells) == "function" then
        local ok, n = MCF_Invoke(Grid.BedWars.RespawnLiftCells)
        if ok and tonumber(n) ~= nil then
            local v = math.floor(tonumber(n))
            if v < 0 then v = 0 end
            return v
        end
    end
    return 0
end
-- 胜利判定
function M.Evaluate(roster)  -- 返回胜方 teamId（0 = 本模式不判定，走原规则）
    if M.Is(M.ID_HUNGER) then
        if type(Grid.Hunger) == "table" and type(Grid.Hunger.Evaluate) == "function" then
            local ok, winner = MCF_Invoke(Grid.Hunger.Evaluate, roster)
            if ok and type(winner) == "number" then return winner end
        end
    end
-- 起床战争：对方队伍全部玩家死亡、且对方床已拆 → 结算（详细规则见 mode/bedwars.lua）
    if M.Is(M.ID_BEDWARS) then
        if type(Grid.BedWars) == "table" and type(Grid.BedWars.Evaluate) == "function" then
            local ok, winner = MCF_Invoke(Grid.BedWars.Evaluate, roster)
            if ok and type(winner) == "number" then return winner end
        end
    end
-- 血月筑城：终局（合作到点随机一队 / 合作全灭 / 对抗仅剩一队）由血月状态给出胜方
    if M.Is(M.ID_BLOODMOON) then
        if type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.Evaluate) == "function" then
            local ok, winner = MCF_Invoke(Grid.Bloodmoon.Evaluate, roster)
            if ok and type(winner) == "number" then return winner end
        end
    end
    return 0
end
-- 本模式的胜负判定是否"独占"（true = 返回 0 也表示"还没结束"，
-- 不许退回引擎的"队伍全灭"通用判定）。
-- 起床战争必须独占：一队暂时全死但床还在 → 他们会复活，不能判负。
-- 血月筑城必须独占：合作模式不同队伍互为友军，不能按单队团灭提前结算。
function M.Authoritative()
    return M.Is(M.ID_BEDWARS) or M.Is(M.ID_BLOODMOON)
end
-- ===== 模式化物品名 / 简介 =================================================
-- 需求：同一件物品在不同玩法模式下叫不同的名字。
--   knockback_stick：起床战争 = "击退棒"（命中把目标推开 3 格），
--                    其它模式 = "烈焰棒"（外观本来就是烈焰棒）。
-- 名字与简介的真源在 modules/items/script/01_definitions.lua 的 MODE_NAMES，
-- 物品系统的三个出口（ItemList / LabelFor / mcf_items_define）都按
-- data.mcfMode 现算。这里只补一件事：**把已经缓存住的旧名字刷掉** ——
-- 提示框取名字时"缓存优先于物品系统"（见 scripts/player/ui/04_tooltip/01_tooltip.lua
-- 的 ItemLabel：settings.itemLabels → UI.itemLabels → 物品系统），
-- 而 UI.itemLabels 只在面板重建时从 ItemList 灌一次（SyncItemSprites）。
-- 不刷的表现：投票前开过一次背包，整局都显示上一局 / 投票前的名字。
local MODE_NAMED_ITEMS = { "knockback_stick", "gunpowder" }
function M.SyncItemNames(force)
    local mode = M.Current()
    if force ~= true and M.itemNameMode == mode then return false end
    if type(mcf_items_label) ~= "function" or type(mcf_items_define) ~= "function" then
-- 物品系统还没装载：不写 itemNameMode，下一帧再试
        return false
    end
    local ui = (type(MCFPlayers) == "table") and MCFPlayers.UI or nil
    local labels = (type(ui) == "table") and ui.itemLabels or nil
    local descs = (type(ui) == "table") and ui.itemDescriptions or nil
    if type(labels) ~= "table" then
-- 界面还没建好：同样不算"已经同步过"，建好后的第一帧再来一遍
        return false
    end
    M.itemNameMode = mode
    for i = 1, #MODE_NAMED_ITEMS do
        local item = MODE_NAMED_ITEMS[i]
        local okL, text = MCF_Invoke(mcf_items_label, item)
        if okL and type(text) == "string" and text ~= "" then
            labels[item] = text
        end
        local okD, def = MCF_Invoke(mcf_items_define, item)
        if okD and type(def) == "table" and type(def.description) == "string"
            and def.description ~= "" and type(descs) == "table" then
            descs[item] = def.description
        end
-- 世界侧（_MCF_world 的 Bridge.labelCache）还有一份跨局常驻的显示名缓存，
-- 配方书 / 站点界面的原料名走的就是它；不清的话先打床战再打生存对抗，
-- 那边还会显示"击退棒"。失败无所谓（世界模组没装 / 还没就绪）。
        if type(MCF_CallScript) == "function" and type(MCF_Target) == "function" then
            MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
                "mcf_functions_label_cache_clear", { item }, nil)
        end
    end
    return true
end
-- 物理帧
function M.Update(frame)  -- 物理帧：模式专属逻辑（饥饿收缩区掉血 / 床战虚空判死）
-- 模式可能在这一帧之前刚结算出来（投票结果写进 data.mcfMode），
-- 所以每帧先过一遍物品改名；模式没变时它是一次字符串比较就返回。
    MCF_Invoke(M.SyncItemNames)
    local mode = M.Current()
    if mode == M.ID_HUNGER then
        if type(Grid.Hunger) == "table" and type(Grid.Hunger.Update) == "function" then
            MCF_Invoke(Grid.Hunger.Update, frame)
        end
    elseif mode == M.ID_BEDWARS then
        if type(Grid.BedWars) == "table" and type(Grid.BedWars.Update) == "function" then
            MCF_Invoke(Grid.BedWars.Update, frame)
        end
    elseif mode == M.ID_BLOODMOON then
        if type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.Tick) == "function" then
            MCF_Invoke(Grid.Bloodmoon.Tick, frame)
        end
    end
end
-- 重进 / 中途加入：按共同 data 把本机侧的效果补齐（幂等）
-- 目前只有"死亡掉落档位"需要在本机补一次（复活秒数 / 保护窗口由各自的
-- applier 自己的 Update 负责；快速发育已按需求移除）。
-- ★ 这里只做"字段缺失时的重建"，绝不覆盖已有值：重进时 data 是权威，
-- 重建只是给"派生字段比 data.mcfDetail 少活了一轮"的旧存档兜底。
function M.Restore()  -- 把已结算的共享结果重新应用到本机
    if type(data) ~= "table" then return false end
    local detail = type(data.mcfDetail) == "table" and data.mcfDetail or nil
-- 模式 id：万一只剩投票状态，从结算结果补回来（都在共同 data 里，各端一致）
    if type(data.mcfMode) ~= "string" and type(data.mcfModeVote) == "table"
        and type(data.mcfModeVote.result) == "string" then
        data.mcfMode = data.mcfModeVote.result
    end
-- 复活秒数：detail.respawn 是绝对值，重放幂等；已有值时不动（它更权威）
    if tonumber(data.mcfRespawnSeconds) == nil and detail ~= nil
        and type(Grid.RespawnVote) == "table"
        and type(Grid.RespawnVote.Apply) == "function" then
        MCF_Invoke(Grid.RespawnVote.Apply, tonumber(detail.respawn) or 0)
    end
-- 死亡掉落档位：同上。饥饿游戏没有掉落组（detail.drop 为 nil），
-- Apply 会把它归一到 "all" —— 与 PrepareMode 的强制规则一致。
    if type(data.mcfDeathDropMode) ~= "string" and detail ~= nil
        and type(Grid.DeathDropVote) == "table"
        and type(Grid.DeathDropVote.Apply) == "function" then
        MCF_Invoke(Grid.DeathDropVote.Apply, detail.drop)
    end
    if data.mcfDeathDropMode ~= nil
        and type(Grid.DeathDropVote) == "table"
        and type(Grid.DeathDropVote.SyncMode) == "function" then
        MCF_Invoke(Grid.DeathDropVote.SyncMode)
    end
-- 中途加入 / 重进：上面已经把 data.mcfMode 补回来了，顺手把物品名同步一遍
-- （force=true：错过第一帧时也要刷，因为缓存里可能还是上一局的名字）
    MCF_Invoke(M.SyncItemNames, true)
    if M.Current()==M.ID_BLOODMOON and data.mcfBloodmoon and Grid.Bloodmoon then
        MCF_Invoke(Grid.Bloodmoon.Restore)
    end
-- 空间遮罩：重进 / 中途加入时 data.mcfMaskEnabled 跟着 data 一起回来，
-- 这里的兜底只处理"派生字段缺失"的旧存档（例如升级前开的局）：
-- 有 detail.mask 就按它重放一次（幂等），没有就交给 MaskVote.Update 的默认值。
    if type(data.mcfMaskEnabled) ~= "boolean" and detail ~= nil
        and detail.mask ~= nil
        and type(Grid.MaskVote) == "table"
        and type(Grid.MaskVote.Apply) == "function" then
        MCF_Invoke(Grid.MaskVote.Apply, detail.mask)
    end
-- 起床战争的硬规则同样要在恢复路径上过一遍：
-- 死亡必须"清空背包 + 零掉落"，旧存档 / 投票残值写回来的 all 一律覆盖。
    if M.Current() == M.ID_BEDWARS
        and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.ApplyDeathClear) == "function" then
        MCF_Invoke(Grid.BedWars.ApplyDeathClear)
    end
-- 饥饿游戏的硬规则同样要在恢复路径上过一遍：旧存档可能带着 true
    if M.Current() == M.ID_HUNGER
        and type(Grid.MaskVote) == "table"
        and type(Grid.MaskVote.Update) == "function" then
        MCF_Invoke(Grid.MaskVote.Update, 0)
    end
    return true
end
function M.Reset()  -- 新一局：清空模式相关的全部共同字段
    data = data or {}
    data.mcfMode = nil
    data.mcfModeTerrain = nil
    data.mcfDetail = nil
    data.mcfFactions = nil
    data.mcfHungerSpawn = nil  -- 饥饿游戏的出生分区表（含区内偏移比例）
    data.mcfZone = nil
    data.mcfNoRespawn = nil
-- 方块上限：模式还没结算，先解除限制。
-- 全局块闸门跨局常驻，不清掉上一局饥饿游戏的 9000 会让这一局（可能是生存对抗）
-- 连建造都被拒；等模式结算 / 地形 Activate 时再按新模式重新下发。
    if type(Blocks) == "table" and type(Blocks.SetBlockLimit) == "function" then
        Blocks.SetBlockLimit(0)
    end
    data.mcfMaskEnabled = nil  -- 空间遮罩开关（下次由投票 / 模式强制规则重新写）
    data.mcfBeds = nil
-- 拆床状态（哪几队的床已经没了）：新一局全部恢复
    data.mcfBWBedsDown = nil
-- 起床战争：屏幕居中的拆床字幕也跟着撤掉（控件不清会留在屏幕上）
    if Grid and type(Grid.BedWars) == "table" and type(Grid.BedWars.HideSubtitle) == "function" then
        MCF_Invoke(Grid.BedWars.HideSubtitle)
    end
-- 起床战争：回城火药的读条行同样要撤（上一局残留会停在新局屏幕上）
    if Grid and type(Grid.BedWarsReturn) == "table"
        and type(Grid.BedWarsReturn.HudKill) == "function" then
        MCF_Invoke(Grid.BedWarsReturn.HudKill)
    end
-- 起床战争：保护区域与出生点坐标（下一局按新地形重新算）
    data.mcfBWProtect = nil
    data.mcfBWSpawns = nil
    data.mcfModeDone = nil
    -- 血月筑城：清空本局共同状态并收起 HUD
    data.mcfBloodmoon = nil
    if Grid and type(Grid.Bloodmoon) == "table" and type(Grid.Bloodmoon.Reset) == "function" then
        MCF_Invoke(Grid.Bloodmoon.Reset)
    end
    -- 起床战争商店：新一局清掉面板状态（页码归 1 / 销毁控件 / 释放镜头）
    if Grid and type(Grid.BedWarsShop) == "table" and type(Grid.BedWarsShop.Reset) == "function" then
        MCF_Invoke(Grid.BedWarsShop.Reset)
    end
    -- 生物清场：野生村民 / 商店村民都从空场开始，新地图重新生成
    if type(MCFMob) == "table" and type(MCFMob.Reset) == "function" then
        MCF_Invoke(MCFMob.Reset)
    end
    if type(MCFVillagers) == "table" and type(MCFVillagers.ResetUI) == "function" then
        MCF_Invoke(MCFVillagers.ResetUI)
    end
    M.postDone = false
-- 物品名同步标记也清掉：下一局模式可能不同（生存 → 起床战争），必须重新刷一遍
    M.itemNameMode = nil
    return true
end
