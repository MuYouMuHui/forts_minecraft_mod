-- scripts/bedwars/shop.lua —— 起床战争村民商店：**会话层**（C-SHOP-SESSION@1）
-- ★ 货币是等级（Lv）：price 即"要扣的等级数"，同时也是最低交易等级门槛（R4.2）。
-- ★ 分工（plan.md P1 契约）：
-- · 界面 : MCFPlayers.Shop（scripts/player/ui/09_bw_shop*.lua，C-SHOP-PANEL@1）
-- · 商品目录 : Grid.BedWarsShopCatalog（scripts/bedwars/shop_catalog.lua，C-SHOP-CATALOG@1）
-- · 结算 : MCF_BW_Buy（script/04_bedwars_api.lua 的共同帧事件，C-BW-BUY-STOCK@1）
-- 本文件只做"会话"：
-- 1) 按 data.mcfBWShopOpen[pid] 驱动面板开合（本机 UI 状态的唯一真源是共享 data）；
-- 2) 把面板的手势转成购买 / 关闭请求（MCF_BW_Send，3 段载荷 pid|skuId|island）；
-- 3) 本机预检（**提示性**，权威判定只在共同帧的 MCF_BW_Buy）；
-- 4) 物理帧里推进目录编译（Grid.BedWarsShopCatalog.Ensure）。
-- ★ 不建控件、不判命中、不写 data.mcfLevel（共享状态修改只能走 SendScriptEvent）。
-- ★ 回滚开关（R6.2）：`Grid.BedWarsShopConfig.UseLegacyChestPanel == true` 时
-- 回到旧实现 —— 复用 _MCF_world 的箱子界面（mcf_functions_open_shop /
-- mcf_functions_shop_wallet / mcf_functions_close）。旧路径逻辑原样保留在
-- legacy 分支里；默认走 6×6 自绘面板，不再跨模组调用。
-- ★ 热重载限制（R5.2，必须写清）：引擎禁止运行期 dofile（08_ui_parts.lua 有实证
-- 注释），所以改 config/bedwars_shop.lua 之后**不会**自动生效，必须重载模组 /
-- 重进对局。唯一的调试路径是 Grid.BedWarsShopCatalog.Rebuild()（只对内存里
-- 已装载的配置表重编译）。本文件不声称支持文件级热重载。
-- ★ 状态行对接（面板已实现 MCFPlayers.Shop.SetStatus(text, colour, holdFrames)）：
-- 本会话层写状态时**两处都写**，保证面板能显示、调试也能核对：
-- · MCFPlayers.Shop.SetStatus(最终文案, 颜色, nil) —— 面板直接渲染（T2 文件不改）
-- · Grid.BedWarsShop.Status : string —— 已本地化 + 已格式化的最终文案
-- Grid.BedWarsShop.StatusArgs : table —— 原始格式化参数（按顺序）
-- Grid.BedWarsShop.StatusFrame : number —— 最近一次写入的显示帧号
-- Grid.BedWarsShop.StatusKey : string —— 语言 key（扩展字段）
-- Grid.BedWarsShop.StatusKind : string —— "ok" | "error" | ""（扩展字段）
Grid = Grid or {}
Grid.BedWarsShop = Grid.BedWarsShop or {}
local S = Grid.BedWarsShop
-- 面板未就绪 / 构建失败时的重试间隔（显示帧）。建控件是重活，不能每帧试；
-- 30 帧对齐 08_jei.lua 的 RETRY_GAP。
local RETRY_GAP = 30
-- 关闭请求发出后到共同帧清掉 data.mcfBWShopOpen 之间的等待上限（显示帧）。
-- 这段窗口里 OnDraw 不重开面板，否则 E 键 / 右键关闭会在事件到达前被重开
-- 1~3 个显示帧，表现为"关不掉"。超时兜底（事件丢失 / 物理帧停摆）后放行。
local CLOSE_WAIT_FRAMES = 90
S.frame = S.frame or 0        -- 显示帧计数（OnDraw 自增；限频重试用）
S.built = S.built or false    -- 兼容旧字段（外部只读）：新路径 = 面板是否已建
S.Status = S.Status or ""
S.StatusArgs = S.StatusArgs or {}
S.StatusFrame = S.StatusFrame or 0
S.StatusKey = S.StatusKey or ""
S.StatusKind = S.StatusKind or ""
-- 统一的安全调用：项目内优先走 MCF_Invoke（保留多返回值并暴露真实错误），
-- 极端情况下（其它模块还没装载）退回 pcall（只保留第一返回值）。
local function Invoke(fn, ...)
    if type(fn) ~= "function" then return false, nil end
    if type(MCF_Invoke) == "function" then return MCF_Invoke(fn, ...) end
    local ok, res = pcall(fn, ...)
    if ok then return true, res end
    return false, res
end
local function Cfg()
    if type(Grid) ~= "table" then return nil end
    local cfg = Grid.BedWarsShopConfig
    if type(cfg) ~= "table" then return nil end
    return cfg
end
-- 6×6 自绘面板（T2）。未落地时返回 nil，调用方一律降级而不是崩。
local function Panel()
    if type(MCFPlayers) == "table" and type(MCFPlayers.Shop) == "table" then
        return MCFPlayers.Shop
    end
    return nil
end
-- 商品目录（T1）。未落地时返回 nil。
local function Catalog()
    if type(Grid) ~= "table" then return nil end
    if type(Grid.BedWarsShopCatalog) == "table" then return Grid.BedWarsShopCatalog end
    return nil
end
-- 回滚开关：true = 旧 _MCF_world 箱子界面（R6.2）。缺省 / 非布尔一律按新面板。
local function UseLegacy()
    local cfg = Cfg()
    return type(cfg) == "table" and cfg.UseLegacyChestPanel == true
end
local function ShopLog(message)
-- 商店日志只落文件：连点购买时 deny-buy 一行一发，走 Log 会把控制台刷满。
    local line = "[MCF.BWShop] " .. tostring(message)
    if type(LogToFile) == "function" then
        local ok = Invoke(LogToFile, line)
        if ok then return end
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok = Invoke(MCFLog.Write, "", line, true)
        if ok then return end
    end
    if type(Log) == "function" then
        Invoke(Log, line)
    end
end
-- 预检拒绝：广播一声 no（与成交 / 打开界面同一条村民音效路）
local function PlayDeny(pid)
    if pid == nil or type(MCF_BW_Send) ~= "function" then return false end
    local ok, sent = Invoke(MCF_BW_Send, "MCF_VillagerSound", string.format("%d|no", pid))
    return ok and sent == true
end
local function LogOnce(tag, message)
    S.logged = type(S.logged) == "table" and S.logged or {}
    if S.logged[tag] == true then return end
    S.logged[tag] = true
    ShopLog(message)
end
-- 高频例行日志限频：同一 key 首次写一行，之后每 25 次补一行（行尾带累计次数）。
-- 购买会连点几十次，每单一行会把日志刷满；拒绝 / 失败分支不受影响，照常全写。
local logHits = {}
local function LogLimited(key, text)
    local k = tostring(key or "")
    local n = (logHits[k] or 0) + 1
    logHits[k] = n
    if n == 1 then ShopLog(text)
    elseif (n % 25) == 0 then ShopLog(text .. " x" .. tostring(n)) end
end
-- 语言兜底：MCF_Language.GetOr(当前语言 -> 英文)；缺 key 时用调用方兜底。
local function LangOr(key, fallback)
    if type(key) ~= "string" or key == "" then return fallback end
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local ok, text = Invoke(MCF_Language.GetOr, key, nil)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return fallback
end
-- 状态行文案的兜底模板（T5 未落地时用它，避免空白行；英文是降级基准）
local STATUS_FALLBACK = {
    mcf_shop_invalid_item = { zh = "商品未上架（物品未注册）", en = "Item unavailable (not registered)" },
    mcf_shop_deny_level   = { zh = "等级不足：需要 %d 级，当前 %d 级", en = "Not enough levels: need %d, have %d" },
    mcf_shop_deny_stock   = { zh = "本店该商品已售完（上限 %d）", en = "Sold out at this shop (limit %d)" },
    mcf_shop_deny_maxhold = { zh = "%s 最多持有 %d 个", en = "Can hold at most %d × %s" },
    mcf_shop_deny_full    = { zh = "背包已满，购买失败", en = "Inventory full, purchase failed" },
    mcf_shop_buy_denied   = { zh = "本次购买未成交", en = "Purchase declined" },
    mcf_shop_deny_trap_active = { zh = "该陷阱已在本队基地永久布防，无需重复购买", en = "This trap is already permanently armed at your base" },
    mcf_shop_buy_ok       = { zh = "已购买 %s x%d（-%d 级）", en = "Bought %s x%d (-%d Lv)" },
}
-- 取"已格式化的最终文案"给面板直接显示（格式化在调用方，符合 C-SHOP-LANG@1）。
local function FormatLang(key, args)
    local fb = STATUS_FALLBACK[key]
    local zh = type(fb) == "table" and fb.zh or nil
    local en = type(fb) == "table" and fb.en or nil
    local text = nil
    if type(MCF_Lang) == "function" then
        local ok, got = Invoke(MCF_Lang, key, zh, en)
        if ok and type(got) == "string" and got ~= "" then text = got end
    end
    if text == nil then text = LangOr(key, en or zh) end
    if text == nil or text == "" then return "" end
    if type(args) == "table" and #args > 0 then
        local unpackFn = table.unpack or unpack
        local okFmt, out = pcall(string.format, text, unpackFn(args))
        if okFmt and type(out) == "string" then return out end
    end
    return text
end
-- 状态行颜色：与 T2（scripts/player/ui/09_bw_shop.lua）的 GREEN_COLOUR / RED_COLOUR
-- 同值。T2 只导出了 RED_COLOUR，绿色用同值兜底（契约只规定文案，不规定颜色）。
local STATUS_COLOUR_OK = { 130, 220, 150, 255 }
local STATUS_COLOUR_ERROR = { 255, 96, 96, 255 }
-- 把会话结果推给面板状态行（T2 的 MCFPlayers.Shop.SetStatus 直接显示）。
-- ★ 对接约定（T2 源码注释已预留该入口）：
-- MCFPlayers.Shop.SetStatus(text, colour, holdFrames) -> boolean
-- 本会话层同时维护 Grid.BedWarsShop.Status / StatusArgs / StatusFrame，
-- 供 T7 与将来的只读消费方核对（面板仍以自己的 status 字段渲染）。
local function PushPanelStatus(kind, text)
    if type(text) ~= "string" or text == "" then return false end
    local shop = Panel()
    if shop == nil or type(shop.SetStatus) ~= "function" then return false end
    local colour = nil
    if kind == "ok" then
        if type(shop.GREEN_COLOUR) == "table" then
            colour = shop.GREEN_COLOUR
        elseif type(shop.GREEN) == "table" then
            colour = shop.GREEN
        else
            colour = STATUS_COLOUR_OK
        end
    else
        if type(shop.RED_COLOUR) == "table" then
            colour = shop.RED_COLOUR
        else
            colour = STATUS_COLOUR_ERROR
        end
    end
    local okCall = Invoke(shop.SetStatus, text, colour, nil)
    return okCall == true
end
-- 写状态行（面板只读 Status / StatusArgs / StatusFrame）
local function SetStatus(kind, key, args)
    local list = type(args) == "table" and args or {}
    S.StatusKey = key
    S.StatusKind = kind or ""
    S.StatusArgs = list
    S.Status = FormatLang(key, list)
    S.StatusFrame = S.frame or 0
    PushPanelStatus(kind, S.Status)
end
local function ClearStatus()
    S.Status = ""
    S.StatusKey = ""
    S.StatusKind = ""
    S.StatusArgs = {}
    S.StatusFrame = S.frame or 0
    local shop = Panel()
    if shop ~= nil and type(shop.SetStatus) == "function" then
        Invoke(shop.SetStatus, "", nil, 0)
    end
end
-- 本机 pid：村民模块已经封装了"本机控制的是哪个玩家"。
local function Pid()
    if type(Grid) == "table" and type(Grid.BedWarsVillagers) == "table"
        and type(Grid.BedWarsVillagers.LocalPid) == "function" then
        local ok, pid = Invoke(Grid.BedWarsVillagers.LocalPid)
        if ok and tonumber(pid) ~= nil then
            return math.floor(tonumber(pid))
        end
    end
    return nil
end
-- 本机当前商店的岛号：data.mcfBWShopOpen[pid] = island（共同帧写入）
local function ShopIsland(pid)
    if pid == nil or type(data) ~= "table" or type(data.mcfBWShopOpen) ~= "table" then
        return nil
    end
    local island = math.floor(tonumber(data.mcfBWShopOpen[pid]) or 0)
    if island <= 0 then return nil end
    return island
end
local function IsOpen()
    local pid = Pid()
    if pid == nil then return false, nil, nil end
    local island = ShopIsland(pid)
    return island ~= nil, pid, island
end
-- 本机是否已死亡（清单 10：死亡后必须自动关商店）。
-- 真源（不新造判定）：
-- ① scripts/player/sync.lua:95 的 MCFNet.Alive(pid) —— 共同生命记录，全端一致；
-- 只有 Canonical(pid) 记录真的存在时才采信它的 false（记录缺失 = 判不出来）。
-- ② scripts/player/actions_sync.lua:627 把 MCFActors.IsAlive 包成了
-- oldAlive(actor) and N.Alive(pid) —— 共同记录缺失时会把活人判成死人，
-- 所以兜底只看本机受控 actor 自带的明确死亡标记（actor.dead / actor.alive）。
-- 两套都拿不到确定结论时返回 false（fail-open：绝不因判不出来而误关面板）。
local function LocalDead(pid)
    if pid == nil then return false end
    if type(MCFNet) == "table" and type(MCFNet.Canonical) == "function"
        and type(MCFNet.Alive) == "function" then
        local okRec, rec = Invoke(MCFNet.Canonical, pid)
        if okRec and type(rec) == "table" then
            local okAlive, alive = Invoke(MCFNet.Alive, pid)
            if okAlive then return alive ~= true end
        end
    end
    if type(MCFActors) == "table" and type(MCFActors.GetControlled) == "function" then
        local okActor, actor = Invoke(MCFActors.GetControlled)
        if okActor and type(actor) == "table" then
            if actor.dead == true or actor.alive == false then return true end
        end
    end
    return false
end
-- 本机玩家队伍（1 = 蓝 / 2 = 红）：包装 scripts/mode/bedwars.lua 的 BW.LocalTeam()。
-- 读不到（非床战局 / 模组没就绪）返回 nil，调用方据此兜底为"不过滤"。
function S.LocalTeam()
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.LocalTeam) == "function" then
        local ok, team = Invoke(Grid.BedWars.LocalTeam)
        if ok and tonumber(team) ~= nil then
            return math.floor(tonumber(team))
        end
    end
    return nil
end
-- 本机等级：data 表是**每个脚本独立**的，_MCF_world 的面板读不到这张表；
-- 新面板与结算同环境，直接读同一份 data（旧路径仍需要推给 station）。
function S.LocalLevel(pid)
    if pid == nil or type(data) ~= "table" or type(data.mcfLevel) ~= "table" then
        return 1
    end
-- 读口径与经验条一致：字符串键 + 整数四舍五入（见 experience.lua 的 E.Get/E.Int）
    local exp = (type(Grid) == "table") and Grid.BedWarsExp or nil
    if type(exp) == "table" and type(exp.Get) == "function" and type(exp.Int) == "function" then
        return math.max(0, exp.Int(exp.Get(data.mcfLevel, pid), 1))
    end
    return math.max(0, math.floor(tonumber(data.mcfLevel[pid]) or 1))
end
-- 本机库存快照（C-BW-BUY-STOCK@1）：data.mcfBWShopStock[islandKey][skuId] = 已购数量。
-- 返回 nil = 读不到（视为不限购 / 尚未就绪）；0 = 这家店还没买过该商品。
function S.LocalStock(skuId)
    if type(skuId) ~= "string" or skuId == "" then return nil end
    local pid = Pid()
    if pid == nil then return nil end
    local island = ShopIsland(pid)
    if island == nil then return nil end
    if type(data) ~= "table" or type(data.mcfBWShopStock) ~= "table" then return nil end
    local bucket = data.mcfBWShopStock[string.format("%d", island)]
    if type(bucket) ~= "table" then return 0 end
    return math.max(0, math.floor(tonumber(bucket[skuId]) or 0))
end
-- SKU → 旧箱子格内容（**只给回滚路径** UseLegacyChestPanel == true 用）
-- id : 购买时回传的 sku id
-- item : 格子里的物品（决定图标）
-- count : 一次买到的数量（右下角数字，>1 才显示）
-- price : 花费等级（Lv，整数；购买时从 data.mcfLevel 扣）
-- ★ 队伍限定商品（team = 1/2）：只卖给对应队伍的玩家；队伍号读不到时不过滤
-- （与旧实现同语义）。结算 MCF_BW_Buy 仍按完整 SKU 表解析，不受"展示列表"影响。
function S.Items()
    local items = {}
    local team = S.LocalTeam()
    local catalog = Catalog()
    if catalog ~= nil and type(catalog.Pages) == "function"
        and type(catalog.TeamVisible) == "function" then
        local okPages, pages = Invoke(catalog.Pages)
        if okPages and type(pages) == "table" then
            for i = 1, #pages do
                local page = pages[i]
                local slots = type(page) == "table" and page.slots or nil
                if type(slots) == "table" then
                    -- slots 是稀疏表：collected + sort 才能按格子顺序排（# 不可靠）
                    local posList = {}
                    for pos in pairs(slots) do
                        if type(pos) == "number" then posList[#posList + 1] = pos end
                    end
                    table.sort(posList)
                    for j = 1, #posList do
                        local sku = slots[posList[j]]
                        -- 无效商品（物品未注册）在目录里置灰但仍占槽位：
                        -- 旧箱子界面没有"置灰"能力，回滚时直接跳过（R4.6）
                        if type(sku) == "table" and sku.invalid ~= true then
                            local okVis, visible = Invoke(catalog.TeamVisible, sku, team)
                            if okVis and visible == true then
                                items[#items + 1] = {
                                    id = tostring(sku.id or ""),
                                    item = tostring(sku.item or ""),
                                    count = math.max(1, math.floor(tonumber(sku.count) or 1)),
                                    price = math.max(1, math.floor(tonumber(sku.price) or 1)),
                                    label = (type(sku.label) == "string" and sku.label ~= ""
                                        and sku.label) or tostring(sku.id or ""),
                                }
                            end
                        end
                    end
                end
            end
            return items
        end
    end
    -- 目录未就绪（T1 未落地 / 装载失败）：退回旧 SKUs 结构，保证回滚路径可用
    local cfg = Cfg()
    local skus = (type(cfg) == "table" and type(cfg.SKUs) == "table") and cfg.SKUs or {}
    for i = 1, #skus do
        local sku = skus[i]
        if type(sku) == "table" then
            local skuTeam = tonumber(sku.team)
            if skuTeam == nil or team == nil or skuTeam == team then
                local grant = type(sku.grant) == "table" and sku.grant or {}
                local label = type(sku.label) == "string" and sku.label or ""
                if label == "" then
                    label = LangOr(sku.label_key, tostring(sku.id or ("sku_" .. tostring(i))))
                end
                items[#items + 1] = {
                    id = tostring(sku.id or ("sku_" .. tostring(i))),
                    item = tostring(grant.item or ""),
                    count = math.max(1, math.floor(tonumber(grant.count) or 1)),
                    price = math.max(1, math.floor(tonumber(sku.price) or 1)),
                    label = label,
                }
            end
        end
    end
    return items
end
-- 旧箱子界面（回滚路径，R6.2）
-- 跨模块调用 _mcf_functions（工作台 / 熔炉 / 箱子都走这条路）
local function CallFunctions(fnName, args)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return nil
    end
    local ok, res = Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        fnName, args or {}, nil)
    if not ok then return nil end
    return res
end
local function OpenLegacy(pid)
    local items = S.Items()
    S.legacyItemCount = #items
    if #items == 0 then return false end
    local res = CallFunctions("mcf_functions_open_shop", {
        math.floor(tonumber(pid) or 0), items,
        LangOr("mcf_shop_title", "Villager Shop"), S.LocalLevel(pid) })
    return res == true
end
-- 等级变化（买东西扣级 / 捡矿物升级）时把最新值推给旧面板。
-- 跨模组返回值不可靠：只要调过就记下，失败也由面板的默认值兜底。
local function PushLegacyWallet(pid)
    local level = S.LocalLevel(pid)
    if S.walletLevel == level then return end
    CallFunctions("mcf_functions_shop_wallet", { level })
    S.walletLevel = level
end
-- 6×6 自绘面板（默认路径）
-- 打开（幂等）：同一个 pid 只真正调一次 Shop.Open；面板被外部关掉才会重开。
-- 失败时限频重试（RETRY_GAP），不每帧建。
local function OpenPanel(pid, island)
    local shop = Panel()
    if shop == nil or type(shop.Open) ~= "function" then
        LogOnce("panel-missing", "MCFPlayers.Shop not ready; defer panel open")
        return false
    end
    if S.openedFor == pid then
        -- 面板没实现 IsVisible 时信任本机记录，避免每帧重建
        if type(shop.IsVisible) ~= "function" then return true end
        local okVis, value = Invoke(shop.IsVisible)
        if okVis and value == true then return true end
        S.openedFor = nil
    end
    if S.nextTryFrame ~= nil and (S.frame or 0) < S.nextTryFrame then return false end
    S.nextTryFrame = (S.frame or 0) + RETRY_GAP
    S.openCalls = (S.openCalls or 0) + 1
    local ok, opened = Invoke(shop.Open, pid, island)
    if ok and opened == true then
        S.openedFor = pid
        S.built = true
        S.nextTryFrame = nil   -- 成功即解除限频：关闭后可以立刻重新打开
        ClearStatus()
        -- 验收②：日志带 calls=，可统计"同一 pid 不重复 Open"
        ShopLog(string.format("open pid=%d island=%s calls=%d",
            pid, tostring(island), S.openCalls))
        return true
    end
    return false
end
local function ClosePanelInternal(reason, pid)
    local shop = Panel()
    local had = (S.openedFor ~= nil)
    S.openedFor = nil
    S.walletLevel = nil
    S.built = false
    if shop ~= nil then
        local ok, closed = false, false
        if type(shop.Close) == "function" then
            ok, closed = Invoke(shop.Close, reason or "session")
        elseif type(shop.Destroy) == "function" then
            ok, closed = Invoke(shop.Destroy)
        end
        if had then
            -- 关闭后不留下上一场的状态文案（T2 的 Close 也会清自己的 status）
            S.Status = ""
            S.StatusKey = ""
            S.StatusKind = ""
            S.StatusArgs = {}
            S.StatusFrame = S.frame or 0
            ShopLog(string.format("close reason=%s pid=%s ok=%s",
                tostring(reason or "session"), tostring(pid or "?"),
                tostring(ok and closed == true)))
        end
        return ok and closed == true
    end
    return had
end
-- 打开（幂等）：legacy = 旧箱子界面；否则 = 6×6 自绘面板。
-- island 省略时读 data.mcfBWShopOpen[pid]（面板 Open 需要 island 定位商店）。
function S.Open(pid, island)
    pid = tonumber(pid) or Pid()
    if pid == nil or pid <= 0 then return false end
    pid = math.floor(pid)
    island = tonumber(island) or ShopIsland(pid)
    if island ~= nil then island = math.floor(island) end
    if UseLegacy() then return OpenLegacy(pid) end
    return OpenPanel(pid, island)
end
-- 关掉（既有语义保留）：新路径销毁面板；旧路径顺带通知 station。
function S.ClosePanel()
    local had = (S.openedFor ~= nil)
    local closed = ClosePanelInternal("session", Pid())
    if had and UseLegacy() then
        CallFunctions("mcf_functions_close", {})
    end
    return closed
end
function S.Destroy()
    return S.ClosePanel()
end
-- 本机预检只影响提示，成交结果由共同事件回写。
local function TeamSideOfLocal(teamId)
    local trapsMod = type(Grid) == "table" and Grid.BedWarsTraps or nil
    if trapsMod ~= nil and type(trapsMod.SideOf) == "function" then
        return trapsMod.SideOf(teamId)
    end
    local t = tonumber(teamId)
    if t == nil or t <= 0 then return nil end
    return (math.floor(t) % 2 == 1) and 1 or 2
end
function S.RequestBuy(skuId)
    skuId = tostring(skuId or "")
    local pid = Pid()
    if pid == nil then
        ShopLog("deny-buy reason=no-local-pid sku=" .. skuId)
        return false
    end
    -- 1) 商品必须存在（R4.6：invalid 的商品在目录里查不到）
    local catalog = Catalog()
    local sku = nil
    if catalog ~= nil and type(catalog.Sku) == "function" then
        local okSku, got = Invoke(catalog.Sku, skuId)
        if okSku then sku = got end
    end
    if type(sku) ~= "table" or sku.invalid == true then
        SetStatus("error", "mcf_shop_invalid_item", nil)
        ShopLog("deny-buy pid=" .. tostring(pid) .. " sku=" .. skuId .. " reason=unknown-sku")
        PlayDeny(pid)
        return false
    end
    local price = math.max(1, math.floor(tonumber(sku.price) or 1))
    local count = math.max(1, math.floor(tonumber(sku.count) or 1))
    local label = (type(sku.label) == "string" and sku.label ~= "") and sku.label or skuId
    -- 2) 等级：price 同时是购买门槛（R4.2）
    local level = S.LocalLevel(pid)
    if level < price then
        SetStatus("error", "mcf_shop_deny_level", { price, level })
        ShopLog(string.format("deny-buy pid=%d sku=%s reason=denied-level level=%d price=%d",
            pid, skuId, level, price))
        PlayDeny(pid)
        return false
    end
    -- 3) 库存：只拦声明了 stock 的商品（nil = 不限购，R4.5）
    local stock = tonumber(sku.stock)
    if stock ~= nil and stock > 0 then
        stock = math.floor(stock)
        local bought = S.LocalStock(skuId)
        if bought ~= nil and bought >= stock then
            SetStatus("error", "mcf_shop_deny_stock", { stock })
            ShopLog(string.format(
                "deny-buy pid=%d sku=%s reason=denied-stock bought=%d stock=%d",
                pid, skuId, bought, stock))
            PlayDeny(pid)
            return false
        end
    end
    -- 3b) 持有上限 / 背包容量（直加背包口径，与权威端 ⑥c/⑥d 同一套判定；
    -- 判定助手 mcf_bw_count_held / mcf_bw_free_capacity 在 04_bedwars_api.lua）。
    -- 拿不到共同记录直接按"背包满"拒（宁可误拒也不发请求再被权威端拒）。
    local inv = nil
    if type(MCFPlayers) == "table" and type(MCFPlayers.RawRecord) == "function" then
        local okR, got = Invoke(MCFPlayers.RawRecord, pid)
        if okR and type(got) == "table" then inv = got end
    end
    local grantItem = nil
    if type(sku.grant) == "table" then grantItem = tostring(sku.grant.item or "") end
    local isArmor = type(sku.armorSet) == "string" and sku.armorSet ~= ""
-- 团队附魔增效不发货：不占背包格、也没有持有上限，跳过 3b 的两道判定
    local isTeamTrap = type(sku.teamTrap) == "table"
    if isTeamTrap then
        local side = TeamSideOfLocal(inv and inv.teamId)
        local trapsMod = Grid.BedWarsTraps
        local active = (trapsMod and type(trapsMod.IsActive) == "function" and side ~= nil)
            and trapsMod.IsActive(side, sku.teamTrap.kind) == true
        if active then
            SetStatus("error", "mcf_shop_deny_trap_active", nil)
            PlayDeny(pid)
            return false
        end
    end
    local noGrant = isArmor or (type(sku.teamEnchant) == "table") or isTeamTrap
    if inv == nil and not isTeamTrap then
        SetStatus("error", "mcf_shop_deny_full", nil)
        ShopLog("deny-buy pid=" .. tostring(pid) .. " sku=" .. skuId .. " reason=no-record")
        PlayDeny(pid)
        return false
    end
    if not noGrant and sku.maxHold ~= nil and grantItem ~= "" then
        local limit = math.floor(tonumber(sku.maxHold) or 0)
        if limit >= 1 then
            local held = 0
            if type(mcf_bw_count_held) == "function" then
                local okC, got = Invoke(mcf_bw_count_held, inv, grantItem)
                if okC then held = tonumber(got) or 0 end
            end
            if held + count > limit then
                SetStatus("error", "mcf_shop_deny_maxhold", { label, limit })
                ShopLog(string.format(
                    "deny-buy pid=%d sku=%s reason=denied-maxhold held=%d count=%d limit=%d",
                    pid, skuId, held, count, limit))
                PlayDeny(pid)
                return false
            end
        end
    end
    if not noGrant and grantItem ~= "" then
        local free = nil
        if type(mcf_bw_free_capacity) == "function" then
            local okF, got = Invoke(mcf_bw_free_capacity, inv, grantItem)
            if okF then free = tonumber(got) or 0 end
        end
        if free ~= nil and free < count then
            SetStatus("error", "mcf_shop_deny_full", nil)
            ShopLog(string.format(
                "deny-buy pid=%d sku=%s reason=denied-full free=%d count=%d",
                pid, skuId, free, count))
            PlayDeny(pid)
            return false
        end
    end
    local island = ShopIsland(pid) -- 已确认的商店编号
    if not island then return false end
    local payload = string.format("%d|%s|%d", pid, skuId, island) -- 本机购买意图
    local okSend, sent = Invoke(mcf_bw_buy_request, payload)
    if not (okSend and sent == true) then
        ShopLog("buy-send-failed pid=" .. tostring(pid) .. " payload=" .. payload)
        return false
    end
    ClearStatus()
    LogLimited("buy:" .. tostring(pid) .. ":" .. skuId,
        "buy-request pid=" .. tostring(pid) .. " payload=" .. payload)
    return true
end
-- 只有买家仍在同一商店时才显示权威成交结果。
function S.OnBuyResult(pid, island, skuId, applied)
    if Pid() ~= pid or not island or ShopIsland(pid) ~= island then return end
    if not applied then SetStatus("error", "mcf_shop_buy_denied", nil); return end
    local catalog = Catalog() -- 商品显示定义
    local sku = catalog and catalog.Sku(skuId) -- 回执对应商品
    if sku then SetStatus("ok", "mcf_shop_buy_ok", { sku.label or skuId, sku.count or 1, sku.price or 1 }) end
end
-- 关闭请求：只发事件，**不回写**本机可见性缓存 —— 显隐仍由 data 驱动。
function S.RequestClose()
    local pid = Pid()
    if pid == nil then return false end
    if type(MCF_BW_Send) ~= "function" then return false end
    local ok, sent = Invoke(MCF_BW_Send, "MCF_BW_CloseShop", tostring(pid))
    if not (ok and sent == true) then return false end
    -- 本机进入"等共同帧清 flag"的窗口（不回写可见性缓存，只抑制重开）
    S.closePendingPid = pid
    S.closePendingFrame = S.frame or 0
    ShopLog("close-request pid=" .. tostring(pid))
    return true
end
-- 每显示帧：面板显隐完全跟着 data.mcfBWShopOpen 走
-- 判定顺序（C-SHOP-SESSION@1 行为约定 1）：
-- flag 存在 → Shop.Open(pid, island)（失败限频重试；同一 pid 不重复建）
-- flag 不存在且面板可见 → Shop.Close()
-- ★ 新路径不再调用 mcf_functions_open_shop（除非 UseLegacyChestPanel == true）。
function S.OnDraw()
    S.frame = (S.frame or 0) + 1
    local open, pid, island = IsOpen()
    local legacy = UseLegacy()
    -- 面板当前是否可见：新路径问 MCFPlayers.Shop.IsVisible；旧路径看本机已打开记录。
    local panelVisible = false
    if pid ~= nil then
        if legacy then
            panelVisible = (S.openedFor ~= nil)
        else
            local shop = Panel()
            if shop ~= nil and type(shop.IsVisible) == "function" then
                local okVis, visible = Invoke(shop.IsVisible)
                panelVisible = okVis and visible == true
            end
        end
    end
    -- 本机死亡：面板必须关，并让共同帧清掉 data.mcfBWShopOpen（清单 10）。
    -- 判据见 LocalDead()；判不出来时不动（fail-open）。
    -- ★ 限频：LocalDead 每次走 MCFNet.Canonical + Alive 两次跨界调用，商店开着
    -- 时没必要每帧问 —— 每 15 帧问一次（死后 ~0.25s 内关面板，观感无差）；
    -- 已处于死亡封锁（deadClosePid 在位）期间保持每帧问，复活解锁要跟手。
    if pid ~= nil and (panelVisible or S.deadClosePid ~= nil) then
        local dead = nil
        if S.deadClosePid ~= nil or ((S.frame or 0) % 15) == 0 then
            dead = LocalDead(pid)
        end
        if dead ~= nil then
            if S.deadClosePid ~= nil and (S.deadClosePid ~= pid or not dead) then
                S.deadClosePid = nil   -- 复活 / 换了人物：解除死亡封锁
            end
            if panelVisible and S.deadClosePid == nil and dead then
                S.deadClosePid = pid
                ClosePanelInternal("dead", pid)
                if legacy then CallFunctions("mcf_functions_close", {}) end
                -- 关闭事件只在没发过时补一次（closePendingPid 已在位说明事件在途）
                if S.closePendingPid ~= pid then S.RequestClose() end
                -- 固定日志：T7 按 "close reason=dead pid=" 检索
                ShopLog("close reason=dead pid=" .. tostring(pid))
                return true
            end
        end
    end
    -- 关闭请求刚发出、共同帧还没清 data：这段窗口里不重开面板（见 CLOSE_WAIT_FRAMES）
    if S.closePendingPid ~= nil then
        if open and pid ~= nil and S.closePendingPid == pid
            and ((S.frame or 0) - (S.closePendingFrame or 0)) < CLOSE_WAIT_FRAMES then
            return true
        end
        S.closePendingPid = nil
        S.closePendingFrame = nil
    end
    if open and pid ~= nil then
        -- 本机已死亡：data flag 还开着也不显示（等共同帧清 flag / 玩家复活）
        if S.deadClosePid == pid then return true end
        if legacy then
            -- 旧路径：跨模组打开，按 10 帧限频重试（保持改动前行为）
            if S.openedFor ~= pid then
                if S.nextTryFrame == nil or S.frame >= S.nextTryFrame then
                    S.nextTryFrame = S.frame + 10
                    if OpenLegacy(pid) then
                        S.openedFor = pid
                        S.built = true
                        S.walletLevel = S.LocalLevel(pid)
                        S.logged = nil
                        LogOnce("legacy-opened", "opened chest shop for pid="
                            .. tostring(pid)
                            .. " items=" .. tostring(S.legacyItemCount or 0)
                            .. " level=" .. tostring(S.walletLevel))
                    end
                end
            end
            if S.openedFor == pid then PushLegacyWallet(pid) end
        else
            -- 新面板：每个 pid 只真正 Open 一次；打开/已可见时再驱动它的显示帧
            -- （刷新余额/悬停/状态行过期/控件被引擎清掉后的重建，见 C-SHOP-PANEL@1）
            local visible = OpenPanel(pid, island)
            if visible then
                local shop = Panel()
                if shop ~= nil and type(shop.OnDraw) == "function" then
                    Invoke(shop.OnDraw)
                end
            end
        end
    else
        if legacy then
            if S.openedFor ~= nil then S.ClosePanel() end
        else
            local shop = Panel()
            if shop ~= nil and type(shop.IsVisible) == "function" then
                local okVis, visible = Invoke(shop.IsVisible)
                if okVis and visible == true then
                    ClosePanelInternal("data-cleared", pid)
                end
            else
                -- 面板还没落地：没有可见状态要清（不刷日志，避免每帧输出）
                S.openedFor = nil
                S.built = false
            end
        end
    end
    return true
end
-- 本面板不建按钮控件：点击由 MCFPlayers.Shop.HandleMouse 处理，
-- 旧箱子回滚路径的按钮回调直接进 _MCF_world。因此这里固定不认领。
function S.OnControlActivated(name)
    return false
end
-- 物理帧：目录编译 / 校验（R5.1、R5.2）
-- 只在床战模式被 BW.Update 调用。内部：
-- · catalog.Ensure()（幂等：结构未编译则编译、未校验则校验）
-- · revision 变化时 Log 一行摘要（页数 / 商品数 / 诊断数）
-- · SelfTest() 只在 config 的 Panel.DebugSelfTest == true 时执行（默认 false）
function S.Update(frame)
    S.physFrame = math.floor(tonumber(frame) or 0)
    local catalog = Catalog()
    if catalog == nil then
        LogOnce("catalog-missing", "catalog module not loaded; using fallback SKUs")
        return
    end
    local okEnsure, ensured = false, false
    if type(catalog.Ensure) == "function" then
        okEnsure, ensured = Invoke(catalog.Ensure)
    end
    -- Ready() 是首选判据；缺失时退回 Ensure() 的返回值
    local ready = false
    if type(catalog.Ready) == "function" then
        local okReady, value = Invoke(catalog.Ready)
        ready = okReady and value == true
    else
        ready = okEnsure and ensured == true
    end
    if not ready then return end
    -- revision 不变就不重复写摘要（Rebuild 后 revision +1 → 再写一行）
    local revision = 0
    if type(catalog.Revision) == "function" then
        local okRev, value = Invoke(catalog.Revision)
        if okRev and tonumber(value) ~= nil then
            revision = math.floor(tonumber(value))
        end
    end
    if S.loggedRevision == revision and S.validated == true then return end
    S.loggedRevision = revision
    S.validated = true
    local pages, skuCount, diagCount = 0, 0, 0
    if type(catalog.Pages) == "function" then
        local okPages, list = Invoke(catalog.Pages)
        if okPages and type(list) == "table" then
            pages = #list
            for i = 1, #list do
                local slots = type(list[i]) == "table" and list[i].slots or nil
                if type(slots) == "table" then
                    for _ in pairs(slots) do skuCount = skuCount + 1 end
                end
            end
        end
    elseif type(catalog.PageCount) == "function" then
        local okCount, value = Invoke(catalog.PageCount)
        if okCount and tonumber(value) ~= nil then pages = math.floor(tonumber(value)) end
    end
    if type(catalog.Diagnostics) == "function" then
        local okDiag, list = Invoke(catalog.Diagnostics)
        if okDiag and type(list) == "table" then diagCount = #list end
    end
    ShopLog(string.format("catalog ready revision=%d pages=%d items=%d diagnostics=%d",
        revision, pages, skuCount, diagCount))
    -- 自检：仅调试开关打开时执行（默认关闭，避免每局刷日志）
    local cfg = Cfg()
    local debugSelfTest = type(cfg) == "table" and type(cfg.Panel) == "table"
        and cfg.Panel.DebugSelfTest == true
    if debugSelfTest and type(catalog.SelfTest) == "function" then
        local okTest, result = Invoke(catalog.SelfTest)
        if okTest and type(result) == "table" then
            local lines = type(result.lines) == "table" and result.lines or {}
            for i = 1, #lines do
                ShopLog("selftest " .. tostring(lines[i]))
            end
            ShopLog("selftest pass=" .. tostring(result.pass == true))
        else
            ShopLog("selftest error: " .. tostring(result))
        end
    end
end
-- 换局 / 离开对局
-- 新一局不带上局的页码 / 控件 / 状态：面板自己 Reset（销毁控件 + 页码归 1），
-- 本会话层清掉本机缓存。共享 data 由引擎在换局时清空，这里不碰。
function S.Reset()
    local had = (S.openedFor ~= nil)
    local shop = Panel()
    S.openedFor = nil
    S.logged = nil
    logHits = {}
    S.frame = 0
    S.physFrame = 0
    S.nextTryFrame = nil
    S.walletLevel = nil
    S.built = false
    S.openCalls = 0
    S.legacyItemCount = nil
    S.loggedRevision = nil
    S.closePendingPid = nil
    S.closePendingFrame = nil
    S.deadClosePid = nil
    ClearStatus()
    if shop ~= nil then
        if type(shop.Reset) == "function" then
            Invoke(shop.Reset)
        elseif type(shop.Destroy) == "function" then
            Invoke(shop.Destroy)
        end
    end
    if had and UseLegacy() then
        CallFunctions("mcf_functions_close", {})
    end
    return true
end
